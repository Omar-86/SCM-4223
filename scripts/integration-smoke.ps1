$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Net.Http

$repoRoot = Split-Path -Parent $PSScriptRoot
$serviceAPath = Join-Path $repoRoot 'ServiceA/bin/Release/net10.0/ServiceA.dll'
$serviceBPath = Join-Path $repoRoot 'ServiceB/bin/Release/net10.0/ServiceB.dll'
if (-not (Test-Path $serviceAPath) -or -not (Test-Path $serviceBPath)) {
    throw 'Build both services first: dotnet build ServiceA/ServiceA.csproj -c Release; dotnet build ServiceB/ServiceB.csproj -c Release'
}

$serviceAPort = 15126
$serviceBPort = 15228
$serviceAUrl = "http://127.0.0.1:$serviceAPort"
$serviceBUrl = "http://127.0.0.1:$serviceBPort"
$randomBytes = [byte[]]::new(32)
$randomGenerator = [Security.Cryptography.RandomNumberGenerator]::Create()
$randomGenerator.GetBytes($randomBytes)
$randomGenerator.Dispose()
$jwtSecret = [Convert]::ToBase64String($randomBytes)
$testSuffix = [Guid]::NewGuid().ToString('N').Substring(0, 8)
$adminPassword = "Admin-$testSuffix"
$userPassword = "User-$testSuffix"
$logA = Join-Path $env:TEMP "scm4223-servicea-$testSuffix.log"
$logAError = Join-Path $env:TEMP "scm4223-servicea-$testSuffix-error.log"
$logB = Join-Path $env:TEMP "scm4223-serviceb-$testSuffix.log"
$logBError = Join-Path $env:TEMP "scm4223-serviceb-$testSuffix-error.log"
$oldEnvironment = @{}
$processA = $null
$processB = $null
$socket = $null
$socket2 = $null
$http = [System.Net.Http.HttpClient]::new()

function Set-TestEnvironment([string]$Name, [string]$Value) {
    if (-not $oldEnvironment.ContainsKey($Name)) {
        $oldEnvironment[$Name] = [Environment]::GetEnvironmentVariable($Name, 'Process')
    }
    [Environment]::SetEnvironmentVariable($Name, $Value, 'Process')
}

function Wait-ForPort([int]$Port, [System.Diagnostics.Process]$Process) {
    $deadline = [DateTime]::UtcNow.AddSeconds(30)
    while ([DateTime]::UtcNow -lt $deadline) {
        if ($Process.HasExited) { throw "Service exited during startup; inspect its temporary log." }
        $tcp = [System.Net.Sockets.TcpClient]::new()
        try {
            $connect = $tcp.ConnectAsync('127.0.0.1', $Port)
            if ($connect.Wait(300)) { return }
        } catch { }
        finally { $tcp.Dispose() }
        Start-Sleep -Milliseconds 250
    }
    throw "Service did not listen on port $Port within 30 seconds."
}

function Invoke-Api([string]$Method, [string]$Path, [string]$Token = '', [object]$Body = $null) {
    $request = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::new($Method), "$serviceAUrl$Path")
    if ($Token) { $request.Headers.Authorization = [System.Net.Http.Headers.AuthenticationHeaderValue]::new('Bearer', $Token) }
    if ($null -ne $Body) {
        $json = ConvertTo-Json -InputObject $Body -Compress
        $request.Content = [System.Net.Http.StringContent]::new($json, [Text.Encoding]::UTF8, 'application/json')
    }
    $response = $http.SendAsync($request).GetAwaiter().GetResult()
    $content = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
    return [pscustomobject]@{ Status = [int]$response.StatusCode; Body = $content }
}

function Assert-Status($Response, [int]$Expected, [string]$Label) {
    if ($Response.Status -ne $Expected) { throw "$Label expected HTTP $Expected but received $($Response.Status): $($Response.Body)" }
    Write-Host "PASS $Label (HTTP $Expected)"
}

function Send-WebSocketJson($WebSocket, [object]$Message) {
    $bytes = [Text.Encoding]::UTF8.GetBytes(($Message | ConvertTo-Json -Compress))
    $segment = [ArraySegment[byte]]::new($bytes)
    $WebSocket.SendAsync($segment, [System.Net.WebSockets.WebSocketMessageType]::Text, $true, [Threading.CancellationToken]::None).GetAwaiter().GetResult() | Out-Null
}

function Receive-WebSocketJson($WebSocket) {
    $buffer = [byte[]]::new(4096)
    $segment = [ArraySegment[byte]]::new($buffer)
    $result = $WebSocket.ReceiveAsync($segment, [Threading.CancellationToken]::None).GetAwaiter().GetResult()
    return (ConvertFrom-Json ([Text.Encoding]::UTF8.GetString($buffer, 0, $result.Count)))
}

function ConvertTo-Base64Url([byte[]]$Bytes) {
    return [Convert]::ToBase64String($Bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_')
}

function New-TestJwt([string]$Issuer, [string]$Audience, [long]$ExpiresAt, [byte[]]$SigningKey) {
    $header = ConvertTo-Base64Url ([Text.Encoding]::UTF8.GetBytes('{"alg":"HS256","typ":"JWT"}'))
    $claims = @{ sub = 'jwt-test'; iss = $Issuer; aud = $Audience; exp = $ExpiresAt; role = 'User' } | ConvertTo-Json -Compress
    $payload = ConvertTo-Base64Url ([Text.Encoding]::UTF8.GetBytes($claims))
    $unsigned = "$header.$payload"
    $hmac = [System.Security.Cryptography.HMACSHA256]::new($SigningKey)
    try { $signature = ConvertTo-Base64Url ($hmac.ComputeHash([Text.Encoding]::UTF8.GetBytes($unsigned))) }
    finally { $hmac.Dispose() }
    return "$unsigned.$signature"
}

try {
    Set-TestEnvironment 'ASPNETCORE_URLS' $serviceBUrl
    Set-TestEnvironment 'ASPNETCORE_Kestrel__EndpointDefaults__Protocols' 'Http2'
    $processB = Start-Process dotnet -ArgumentList ('"{0}"' -f $serviceBPath) -WorkingDirectory $repoRoot -WindowStyle Hidden -PassThru -RedirectStandardOutput $logB -RedirectStandardError $logBError
    Wait-ForPort $serviceBPort $processB

    Set-TestEnvironment 'ASPNETCORE_URLS' $serviceAUrl
    Set-TestEnvironment 'ASPNETCORE_Kestrel__EndpointDefaults__Protocols' 'Http1'
    Set-TestEnvironment 'Jwt__Secret' $jwtSecret
    Set-TestEnvironment 'Jwt__Issuer' 'SCM-4223-Integration'
    Set-TestEnvironment 'Jwt__Audience' 'SCM-4223-Integration-Clients'
    Set-TestEnvironment 'Admin__Username' 'admin'
    Set-TestEnvironment 'Admin__Password' $adminPassword
    Set-TestEnvironment 'User__Username' 'user'
    Set-TestEnvironment 'User__Password' $userPassword
    Set-TestEnvironment 'CapacityService__Address' $serviceBUrl
    $processA = Start-Process dotnet -ArgumentList ('"{0}"' -f $serviceAPath) -WorkingDirectory $repoRoot -WindowStyle Hidden -PassThru -RedirectStandardOutput $logA -RedirectStandardError $logAError
    Wait-ForPort $serviceAPort $processA

    $openApi = $http.GetAsync("$serviceAUrl/openapi/v1.json").GetAwaiter().GetResult()
    if (-not $openApi.IsSuccessStatusCode) {
        $openApiBody = $openApi.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        throw "OpenAPI document was not available (HTTP $([int]$openApi.StatusCode)): $openApiBody"
    }
    Write-Host 'PASS OpenAPI document is available'

    Assert-Status (Invoke-Api GET '/transactions') 401 'Missing JWT rejected'
    Assert-Status (Invoke-Api GET '/transactions' 'not-a-jwt') 401 'Invalid JWT rejected'
    $keyBytes = [Convert]::FromBase64String($jwtSecret)
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $expiredJwt = New-TestJwt 'SCM-4223-Integration' 'SCM-4223-Integration-Clients' ($now - 600) $keyBytes
    Assert-Status (Invoke-Api GET '/transactions' $expiredJwt) 401 'Expired JWT rejected'
    $wrongIssuerJwt = New-TestJwt 'Wrong-Issuer' 'SCM-4223-Integration-Clients' ($now + 600) $keyBytes
    Assert-Status (Invoke-Api GET '/transactions' $wrongIssuerJwt) 401 'Wrong issuer rejected'
    $wrongAudienceJwt = New-TestJwt 'SCM-4223-Integration' 'Wrong-Audience' ($now + 600) $keyBytes
    Assert-Status (Invoke-Api GET '/transactions' $wrongAudienceJwt) 401 'Wrong audience rejected'
    $wrongKey = [byte[]]::new(32)
    $wrongSignatureJwt = New-TestJwt 'SCM-4223-Integration' 'SCM-4223-Integration-Clients' ($now + 600) $wrongKey
    Assert-Status (Invoke-Api GET '/transactions' $wrongSignatureJwt) 401 'Invalid signature rejected'
    $user = Invoke-Api POST '/auth/token' '' @{ username = 'user'; password = $userPassword }
    Assert-Status $user 200 'User token issued'
    $userToken = ($user.Body | ConvertFrom-Json).accessToken
    $admin = Invoke-Api POST '/auth/token' '' @{ username = 'admin'; password = $adminPassword }
    Assert-Status $admin 200 'Admin token issued'
    $adminToken = ($admin.Body | ConvertFrom-Json).accessToken
    Assert-Status (Invoke-Api PUT '/transactions/999' $userToken @{ resourceId = '4223-R1'; quantity = 1; days = 1 }) 403 'User role restriction'

    $reset = Invoke-Api POST '/admin/reset' $adminToken
    Assert-Status $reset 200 'Admin reset'

    $daysOne = Invoke-Api POST '/transactions' $userToken @{ resourceId = '4223-R1'; quantity = 1; days = 1 }
    Assert-Status $daysOne 201 'Days=1 boundary accepted'
    $daysOneTransaction = $daysOne.Body | ConvertFrom-Json
    Assert-Status (Invoke-Api DELETE "/transactions/$($daysOneTransaction.id)" $adminToken) 204 'Days=1 boundary transaction cancelled'

    $daysFour = Invoke-Api POST '/transactions' $userToken @{ resourceId = '4223-R1'; quantity = 1; days = 4 }
    Assert-Status $daysFour 201 'Days=4 boundary accepted'
    $daysFourTransaction = $daysFour.Body | ConvertFrom-Json
    Assert-Status (Invoke-Api DELETE "/transactions/$($daysFourTransaction.id)" $adminToken) 204 'Days=4 boundary transaction cancelled'

    $exactCapacity = Invoke-Api POST '/transactions' $userToken @{ resourceId = '4223-R1'; quantity = 4243; days = 1 }
    Assert-Status $exactCapacity 201 'Exact R1 capacity accepted'
    $exactTransaction = $exactCapacity.Body | ConvertFrom-Json
    $exactAvailability = Invoke-Api GET '/availability/4223-R1' $userToken
    if (($exactAvailability.Body | ConvertFrom-Json).remainingCapacity -ne 0) { throw 'Exact-capacity reservation did not consume all R1 credits.' }
    Assert-Status (Invoke-Api DELETE "/transactions/$($exactTransaction.id)" $adminToken) 204 'Exact-capacity transaction cancelled'
    $restoredAvailability = Invoke-Api GET '/availability/4223-R1' $userToken
    if (($restoredAvailability.Body | ConvertFrom-Json).remainingCapacity -ne 4243) { throw 'Exact-capacity cleanup did not restore R1.' }

    $socket = [System.Net.WebSockets.ClientWebSocket]::new()
    $socket.Options.SetRequestHeader('Authorization', "Bearer $userToken")
    $socket.ConnectAsync([Uri]"ws://127.0.0.1:$serviceAPort/ws", [Threading.CancellationToken]::None).GetAwaiter().GetResult() | Out-Null
    Send-WebSocketJson $socket @{ type = 'subscribe'; resourceId = 'INVALID-R9' } | Out-Null
    $subscriptionError = Receive-WebSocketJson $socket
    if ($subscriptionError.type -ne 'error') { throw 'Invalid WebSocket subscription was not rejected.' }
    Send-WebSocketJson $socket @{ type = 'subscribe'; resourceId = '4223-R1' }
    $ack = Receive-WebSocketJson $socket
    if ($ack.type -ne 'subscribed') { throw 'WebSocket subscription was not acknowledged.' }
    Write-Host 'PASS authenticated WebSocket subscription'

    $socket2 = [System.Net.WebSockets.ClientWebSocket]::new()
    $socket2.Options.SetRequestHeader('Authorization', "Bearer $userToken")
    $socket2.ConnectAsync([Uri]"ws://127.0.0.1:$serviceAPort/ws", [Threading.CancellationToken]::None).GetAwaiter().GetResult() | Out-Null
    Send-WebSocketJson $socket2 @{ type = 'subscribe'; resourceId = '4223-R1' } | Out-Null
    if ((Receive-WebSocketJson $socket2).type -ne 'subscribed') { throw 'Second WebSocket subscription was not acknowledged.' }

    $create = Invoke-Api POST '/transactions' $userToken @{ resourceId = '4223-R1'; quantity = 2; days = 3 }
    Assert-Status $create 201 'REST create'
    $transaction = $create.Body | ConvertFrom-Json
    $createdEvents = @((Receive-WebSocketJson $socket), (Receive-WebSocketJson $socket2))
    foreach ($createdEvent in $createdEvents) {
        if ($createdEvent.transactionId -ne $transaction.id -or $createdEvent.resourceId -ne '4223-R1' -or $createdEvent.remainingCapacity -ne 4237 -or $createdEvent.eventType -ne 'created') { throw 'Create WebSocket event was incorrect.' }
    }
    $read = Invoke-Api GET "/transactions/$($transaction.id)" $userToken
    Assert-Status $read 200 'REST get by ID'
    Assert-Status (Invoke-Api GET '/availability/4223-R1' $userToken) 200 'REST availability after reservation'

    $update = Invoke-Api PUT "/transactions/$($transaction.id)" $adminToken @{ resourceId = '4223-R1'; quantity = 3; days = 3 }
    Assert-Status $update 200 'Admin REST update'
    $updatedEvent = Receive-WebSocketJson $socket
    $updatedEvent2 = Receive-WebSocketJson $socket2
    if ($updatedEvent.eventType -ne 'updated' -or $updatedEvent.remainingCapacity -ne 4234 -or $updatedEvent2.eventType -ne 'updated' -or $updatedEvent2.remainingCapacity -ne 4234) { throw 'Update WebSocket event was incorrect.' }

    $putBeforeCapacity = Invoke-Api GET '/availability/4223-R1' $userToken
    $putBeforeRemaining = ($putBeforeCapacity.Body | ConvertFrom-Json).remainingCapacity
    Assert-Status (Invoke-Api PUT "/transactions/$($transaction.id)" $adminToken @{ resourceId = '4223-R1'; quantity = 1; days = 5 }) 400 'PUT days=5 rejected'
    $putAfterCapacity = Invoke-Api GET '/availability/4223-R1' $userToken
    if (($putAfterCapacity.Body | ConvertFrom-Json).remainingCapacity -ne $putBeforeRemaining) { throw 'Rejected PUT changed availability.' }

    $soapAction = '"http://tempuri.org/IAvailabilitySoapService/GetAvailability"'
    foreach ($case in @(@{ File = 'soap-valid-request.xml'; Valid = $true }, @{ File = 'soap-fault-request.xml'; Valid = $false })) {
        $soapBody = [IO.File]::ReadAllText((Join-Path $repoRoot $case.File))
        $soapRequest = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Post, "$serviceAUrl/AvailabilityService.svc")
        $soapRequest.Headers.TryAddWithoutValidation('SOAPAction', $soapAction) | Out-Null
        $soapRequest.Content = [System.Net.Http.StringContent]::new($soapBody, [Text.Encoding]::UTF8, 'text/xml')
        $soapResponse = $http.SendAsync($soapRequest).GetAwaiter().GetResult()
        $soapResponseBody = $soapResponse.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        if ($case.Valid) {
            if (-not $soapResponse.IsSuccessStatusCode -or $soapResponseBody -notmatch '4223-R1' -or $soapResponseBody -notmatch '4234') { throw 'Valid SOAP response did not report current capacity.' }
            Write-Host 'PASS SOAP response reflects REST reservation'
        } else {
            if ($soapResponse.IsSuccessStatusCode -or $soapResponseBody -notmatch 'Fault' -or $soapResponseBody -notmatch 'Invalid Resource ID') { throw "Invalid-resource SOAP response did not contain a SOAP Fault envelope: $soapResponseBody" }
            Write-Host 'PASS invalid SOAP resource returned a SOAP Fault envelope'
        }
    }

    $badCapacity = Invoke-Api POST '/transactions' $userToken @{ resourceId = '4223-R1'; quantity = 2000; days = 4 }
    Assert-Status $badCapacity 409 'Insufficient capacity rejected'
    Assert-Status (Invoke-Api POST '/transactions' $userToken @{ resourceId = 'INVALID-R9'; quantity = 1; days = 1 }) 400 'Unknown resource rejected'
    Assert-Status (Invoke-Api POST '/transactions' $userToken @{ resourceId = '4223-R1'; quantity = 1; days = 5 }) 400 'Days=5 rejected'
    Assert-Status (Invoke-Api POST '/transactions' $userToken @{ resourceId = '4223-R1'; quantity = 1; days = 0 }) 400 'Days=0 rejected'
    Assert-Status (Invoke-Api POST '/transactions' $userToken @{ resourceId = '4223-R1'; quantity = 0; days = 1 }) 400 'Quantity=0 rejected'
    $capacityAfterFailure = Invoke-Api GET '/availability/4223-R1' $userToken
    if (($capacityAfterFailure.Body | ConvertFrom-Json).remainingCapacity -ne 4234) { throw 'Rejected capacity operation changed availability.' }
    Write-Host 'PASS rejected reservation leaves capacity unchanged'

    Assert-Status (Invoke-Api DELETE "/transactions/$($transaction.id)" $adminToken) 204 'Admin REST cancellation'
    $cancelledEvent = Receive-WebSocketJson $socket
    $cancelledEvent2 = Receive-WebSocketJson $socket2
    if ($cancelledEvent.eventType -ne 'cancelled' -or $cancelledEvent.remainingCapacity -ne 4243 -or $cancelledEvent2.eventType -ne 'cancelled' -or $cancelledEvent2.remainingCapacity -ne 4243) { throw 'Cancellation WebSocket event was incorrect.' }
    Assert-Status (Invoke-Api GET "/transactions/$($transaction.id)" $userToken) 404 'Deleted transaction not found'
    Write-Host 'PASS WebSocket create/update/cancel lifecycle on one connection'

    Stop-Process -Id $processB.Id -Force
    $processB = $null
    Assert-Status (Invoke-Api POST '/transactions' $userToken @{ resourceId = '4223-R1'; quantity = 1; days = 1 }) 503 'gRPC outage prevents transaction creation'
    $transactionsAfterOutage = Invoke-Api GET '/transactions' $userToken
    if (@(($transactionsAfterOutage.Body | ConvertFrom-Json)).Count -ne 0) { throw 'gRPC failure left a transaction behind.' }
    Write-Host 'PASS gRPC outage leaves transaction state unchanged'
}
catch {
    foreach ($logPath in @($logA, $logAError, $logB, $logBError)) {
        if (Test-Path $logPath) {
            Write-Host "--- $logPath ---"
            Get-Content -LiteralPath $logPath -Tail 40 | Write-Host
        }
    }
    throw
}
finally {
    if ($socket -and $socket.State -eq [System.Net.WebSockets.WebSocketState]::Open) {
        try { $socket.CloseAsync([System.Net.WebSockets.WebSocketCloseStatus]::NormalClosure, 'done', [Threading.CancellationToken]::None).GetAwaiter().GetResult() } catch { }
    }
    if ($socket2 -and $socket2.State -eq [System.Net.WebSockets.WebSocketState]::Open) {
        try { $socket2.CloseAsync([System.Net.WebSockets.WebSocketCloseStatus]::NormalClosure, 'done', [Threading.CancellationToken]::None).GetAwaiter().GetResult() } catch { }
    }
    if ($processA -and -not $processA.HasExited) { Stop-Process -Id $processA.Id -Force }
    if ($processB -and -not $processB.HasExited) { Stop-Process -Id $processB.Id -Force }
    foreach ($name in $oldEnvironment.Keys) { [Environment]::SetEnvironmentVariable($name, $oldEnvironment[$name], 'Process') }
    $http.Dispose()
    Remove-Item -LiteralPath $logA, $logAError, $logB, $logBError -Force -ErrorAction SilentlyContinue
}
