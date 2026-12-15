$ErrorActionPreference = 'Stop'

$namespace = 'scm-4223'
$localPort = 15127
$baseUrl = "http://127.0.0.1:$localPort"
$logOut = Join-Path $env:TEMP 'scm4223-port-forward.out.log'
$logErr = Join-Path $env:TEMP 'scm4223-port-forward.err.log'
$kubectl = (Get-Command kubectl).Source
$portForward = $null

try {
    $secretJson = & $kubectl get secret scm-4223-secrets -n $namespace -o json
    if ($LASTEXITCODE -ne 0) { throw 'Could not read the configured Kubernetes Secret.' }
    $secret = ($secretJson -join "`n") | ConvertFrom-Json
    $adminPassword = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($secret.data.'admin-password'))

    $portForward = Start-Process -FilePath $kubectl -ArgumentList @('port-forward', '-n', $namespace, 'service/servicea', "$localPort`:5126") -WindowStyle Hidden -PassThru -RedirectStandardOutput $logOut -RedirectStandardError $logErr
    $deadline = [DateTime]::UtcNow.AddSeconds(30)
    $ready = $false
    while ([DateTime]::UtcNow -lt $deadline -and -not $ready) {
        if ($portForward.HasExited) { throw 'kubectl port-forward exited before opening the local port.' }
        $tcp = [Net.Sockets.TcpClient]::new()
        try {
            $task = $tcp.ConnectAsync('127.0.0.1', $localPort)
            if ($task.Wait(300)) { $ready = $true }
        } catch { }
        finally { $tcp.Dispose() }
        if (-not $ready) { Start-Sleep -Milliseconds 250 }
    }
    if (-not $ready) { throw 'kubectl port-forward did not become ready.' }

    $tokenResponse = Invoke-RestMethod -Uri "$baseUrl/auth/token" -Method Post -ContentType 'application/json' -Body (@{ username = 'admin'; password = $adminPassword } | ConvertTo-Json -Compress)
    $headers = @{ Authorization = "Bearer $($tokenResponse.accessToken)" }
    $transactionResponse = Invoke-RestMethod -Uri "$baseUrl/transactions" -Headers $headers
    $transactions = if ($null -eq $transactionResponse) { @() } else { @($transactionResponse) }
    $capacities = @{}
    foreach ($resourceId in @('4223-R1', '4223-R2', '4223-R3')) {
        $response = Invoke-RestMethod -Uri "$baseUrl/availability/$resourceId" -Headers $headers
        $capacities[$resourceId] = $response.remainingCapacity
    }

    Write-Host "Transaction count: $($transactions.Count)"
    foreach ($transaction in $transactions) {
        Write-Host "Transaction: $($transaction | ConvertTo-Json -Compress -Depth 3)"
    }
    foreach ($resourceId in $capacities.Keys) { Write-Host "$resourceId remaining capacity: $($capacities[$resourceId])" }
}
finally {
    if ($portForward -and -not $portForward.HasExited) { Stop-Process -Id $portForward.Id -Force }
    Remove-Item -LiteralPath $logOut, $logErr -Force -ErrorAction SilentlyContinue
}
