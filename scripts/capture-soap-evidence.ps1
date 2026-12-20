$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$logPath = Join-Path $repoRoot 'evidence/logs/08-soap-valid-and-fault.log'
$commit = (git -C $repoRoot rev-parse HEAD).Trim()
$date = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
$header = "title: SOAP Valid and Fault`nUTC date/time: $date`ngit commit hash: $commit`nexact command: REST create 4223-R1 quantity=2 days=3; curl.exe valid SOAP request; curl.exe invalid SOAP fault request`n"
Set-Content -LiteralPath $logPath -Value $header -Encoding UTF8

$rng = [Security.Cryptography.RandomNumberGenerator]::Create()
$bytes = [byte[]]::new(32)
$rng.GetBytes($bytes)
$rng.Dispose()
$jwtSecret = [Convert]::ToBase64String($bytes)
$suffix = [Guid]::NewGuid().ToString('N')
$adminPassword = "Admin-$suffix"
$userPassword = "User-$suffix"
$oldEnvironment = @{}
$processA = $null
$processB = $null

function Set-CaptureEnvironment([string]$Name, [string]$Value) {
    if (-not $oldEnvironment.ContainsKey($Name)) {
        $oldEnvironment[$Name] = [Environment]::GetEnvironmentVariable($Name, 'Process')
    }
    [Environment]::SetEnvironmentVariable($Name, $Value, 'Process')
}

function Wait-CapturePort([int]$Port, [System.Diagnostics.Process]$Process) {
    $deadline = [DateTime]::UtcNow.AddSeconds(30)
    while ([DateTime]::UtcNow -lt $deadline) {
        if ($Process.HasExited) { throw "Capture process exited during startup." }
        $tcp = [Net.Sockets.TcpClient]::new()
        try {
            if ($tcp.ConnectAsync('127.0.0.1', $Port).Wait(300)) { return }
        } catch { }
        finally { $tcp.Dispose() }
        Start-Sleep -Milliseconds 250
    }
    throw "Capture service did not listen on port $Port."
}

try {
    Set-CaptureEnvironment 'ASPNETCORE_URLS' 'http://127.0.0.1:15228'
    Set-CaptureEnvironment 'ASPNETCORE_Kestrel__EndpointDefaults__Protocols' 'Http2'
    $processB = Start-Process dotnet -ArgumentList 'ServiceB/bin/Release/net10.0/ServiceB.dll' -WorkingDirectory $repoRoot -WindowStyle Hidden -PassThru
    Wait-CapturePort 15228 $processB

    Set-CaptureEnvironment 'ASPNETCORE_URLS' 'http://127.0.0.1:15126'
    Set-CaptureEnvironment 'ASPNETCORE_Kestrel__EndpointDefaults__Protocols' 'Http1'
    Set-CaptureEnvironment 'Jwt__Secret' $jwtSecret
    Set-CaptureEnvironment 'Jwt__Issuer' 'SCM-4223-Capture'
    Set-CaptureEnvironment 'Jwt__Audience' 'SCM-4223-Capture-Clients'
    Set-CaptureEnvironment 'Admin__Username' 'admin'
    Set-CaptureEnvironment 'Admin__Password' $adminPassword
    Set-CaptureEnvironment 'User__Username' 'user'
    Set-CaptureEnvironment 'User__Password' $userPassword
    Set-CaptureEnvironment 'CapacityService__Address' 'http://127.0.0.1:15228'
    $processA = Start-Process dotnet -ArgumentList 'ServiceA/bin/Release/net10.0/ServiceA.dll' -WorkingDirectory $repoRoot -WindowStyle Hidden -PassThru
    Wait-CapturePort 15126 $processA

    $tokenResponse = Invoke-RestMethod 'http://127.0.0.1:15126/auth/token' -Method Post -ContentType 'application/json' -Body (@{ username = 'user'; password = $userPassword } | ConvertTo-Json -Compress)
    $headers = @{ Authorization = "Bearer $($tokenResponse.accessToken)" }
    $transaction = Invoke-RestMethod 'http://127.0.0.1:15126/transactions' -Method Post -Headers $headers -ContentType 'application/json' -Body (@{ resourceId = '4223-R1'; quantity = 2; days = 3 } | ConvertTo-Json -Compress)
    "REST created transaction id=$($transaction.id), remaining R1 credits=4237" 2>&1 | Tee-Object -FilePath $logPath -Append

    "VALID REQUEST: soap-valid-request.xml" 2>&1 | Tee-Object -FilePath $logPath -Append
    Get-Content (Join-Path $repoRoot 'soap-valid-request.xml') 2>&1 | Tee-Object -FilePath $logPath -Append
    "VALID RESPONSE:" 2>&1 | Tee-Object -FilePath $logPath -Append
    curl.exe -i -sS -H 'Content-Type: text/xml; charset=utf-8' -H 'SOAPAction: "http://tempuri.org/IAvailabilitySoapService/GetAvailability"' --data-binary '@soap-valid-request.xml' 'http://127.0.0.1:15126/AvailabilityService.svc' 2>&1 | Tee-Object -FilePath $logPath -Append

    "FAULT REQUEST: soap-fault-request.xml" 2>&1 | Tee-Object -FilePath $logPath -Append
    Get-Content (Join-Path $repoRoot 'soap-fault-request.xml') 2>&1 | Tee-Object -FilePath $logPath -Append
    "FAULT RESPONSE:" 2>&1 | Tee-Object -FilePath $logPath -Append
    curl.exe -i -sS -H 'Content-Type: text/xml; charset=utf-8' -H 'SOAPAction: "http://tempuri.org/IAvailabilitySoapService/GetAvailability"' --data-binary '@soap-fault-request.xml' 'http://127.0.0.1:15126/AvailabilityService.svc' 2>&1 | Tee-Object -FilePath $logPath -Append
}
finally {
    if ($processA -and -not $processA.HasExited) { Stop-Process -Id $processA.Id -Force }
    if ($processB -and -not $processB.HasExited) { Stop-Process -Id $processB.Id -Force }
    foreach ($name in $oldEnvironment.Keys) {
        [Environment]::SetEnvironmentVariable($name, $oldEnvironment[$name], 'Process')
    }
}
