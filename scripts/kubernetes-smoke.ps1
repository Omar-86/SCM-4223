$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Net.Http

$namespace = 'scm-4223'
$localPort = 15128
$baseUrl = "http://127.0.0.1:$localPort"
$kubectl = (Get-Command kubectl).Source
$portLogOut = Join-Path $env:TEMP 'scm4223-k8s-smoke-port-forward.out.log'
$portLogErr = Join-Path $env:TEMP 'scm4223-k8s-smoke-port-forward.err.log'
$portForward = $null
$socket = $null
$http = [System.Net.Http.HttpClient]::new()
$createdTransactionId = $null
$adminHeaders = $null

function Invoke-Api([string]$Method, [string]$Path, [string]$Token = '', [object]$Body = $null) {
    $request = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::new($Method), "$baseUrl$Path")
    if ($Token) { $request.Headers.Authorization = [System.Net.Http.Headers.AuthenticationHeaderValue]::new('Bearer', $Token) }
    if ($null -ne $Body) {
        $request.Content = [System.Net.Http.StringContent]::new(($Body | ConvertTo-Json -Compress), [Text.Encoding]::UTF8, 'application/json')
    }
    $response = $http.SendAsync($request).GetAwaiter().GetResult()
    return [pscustomobject]@{
        Status = [int]$response.StatusCode
        Body = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
    }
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
    $timeout = [Threading.CancellationTokenSource]::new([TimeSpan]::FromSeconds(10))
    try {
        $result = $WebSocket.ReceiveAsync($segment, $timeout.Token).GetAwaiter().GetResult()
        return (ConvertFrom-Json ([Text.Encoding]::UTF8.GetString($buffer, 0, $result.Count)))
    } finally { $timeout.Dispose() }
}

try {
    $restartBaseline = @{}
    foreach ($deploymentName in @('servicea', 'serviceb')) {
        $deploymentJson = & $kubectl get deployment $deploymentName -n $namespace -o json
        if ($LASTEXITCODE -ne 0) { throw "Could not inspect deployment $deploymentName." }
        $deployment = ($deploymentJson -join "`n") | ConvertFrom-Json
        $image = $deployment.spec.template.spec.containers[0].image
        if ($image -ne "scm-4223-$deploymentName`:v1.4" -or $deployment.status.readyReplicas -ne 1) {
            throw "Deployment $deploymentName is not ready on the expected v1.4 image."
        }
        Write-Host "PASS deployment $deploymentName uses $image and is Ready."
    }

    foreach ($serviceName in @('servicea', 'serviceb')) {
        $podJson = & $kubectl get pods -n $namespace -l "app=$serviceName" -o json
        if ($LASTEXITCODE -ne 0) { throw "Could not record $serviceName Pod restart count before smoke tests." }
        $podList = (($podJson -join "`n") | ConvertFrom-Json).items
        if (@($podList).Count -ne 1) { throw "Expected one $serviceName Pod before smoke tests." }
        $restartBaseline[$serviceName] = [int]$podList[0].status.containerStatuses[0].restartCount
        Write-Host "Recorded $serviceName Pod restart count before smoke tests: $($restartBaseline[$serviceName])."
    }

    $secretJson = & $kubectl get secret scm-4223-secrets -n $namespace -o json
    if ($LASTEXITCODE -ne 0) { throw 'Could not read Kubernetes Secret.' }
    $secret = ($secretJson -join "`n") | ConvertFrom-Json
    $adminPassword = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($secret.data.'admin-password'))
    $userPassword = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($secret.data.'user-password'))

    $portForward = Start-Process -FilePath $kubectl -ArgumentList @('port-forward', '-n', $namespace, 'service/servicea', "$localPort`:5126") -WindowStyle Hidden -PassThru -RedirectStandardOutput $portLogOut -RedirectStandardError $portLogErr
    $deadline = [DateTime]::UtcNow.AddSeconds(30)
    $portReady = $false
    while ([DateTime]::UtcNow -lt $deadline -and -not $portReady) {
        if ($portForward.HasExited) { throw 'kubectl port-forward exited unexpectedly.' }
        $tcp = [Net.Sockets.TcpClient]::new()
        try {
            $connect = $tcp.ConnectAsync('127.0.0.1', $localPort)
            if ($connect.Wait(300)) { $portReady = $true }
        } catch { }
        finally { $tcp.Dispose() }
        if (-not $portReady) { Start-Sleep -Milliseconds 250 }
    }
    if (-not $portReady) { throw 'kubectl port-forward did not become ready.' }

    $health = $http.GetAsync("$baseUrl/health/ready").GetAwaiter().GetResult()
    if (-not $health.IsSuccessStatusCode) { throw 'Deployed ServiceA readiness endpoint failed.' }
    Write-Host 'PASS deployed readiness probe reports ready.'

    $adminLogin = Invoke-Api POST '/auth/token' '' @{ username = 'admin'; password = $adminPassword }
    Assert-Status $adminLogin 200 'Deployed Admin login'
    $userLogin = Invoke-Api POST '/auth/token' '' @{ username = 'user'; password = $userPassword }
    Assert-Status $userLogin 200 'Deployed User login'
    $adminToken = ($adminLogin.Body | ConvertFrom-Json).accessToken
    $userToken = ($userLogin.Body | ConvertFrom-Json).accessToken
    $adminHeaders = @{ Authorization = "Bearer $adminToken" }

    $beforeTransactionsResponse = Invoke-Api GET '/transactions' $userToken
    Assert-Status $beforeTransactionsResponse 200 'Deployed transaction list'
    $beforeTransactions = $beforeTransactionsResponse.Body | ConvertFrom-Json
    if ($null -ne $beforeTransactions -and @($beforeTransactions).Count -gt 0) {
        throw 'Refusing to run mutating Kubernetes smoke checks because live transactions already exist.'
    }
    $initial = Invoke-Api GET '/availability/4223-R1' $userToken
    Assert-Status $initial 200 'Deployed gRPC availability read'
    if (($initial.Body | ConvertFrom-Json).remainingCapacity -ne 4243) {
        throw 'R1 is not at its documented initial capacity; refusing to modify live cluster state.'
    }

    $socket = [System.Net.WebSockets.ClientWebSocket]::new()
    $socket.Options.SetRequestHeader('Authorization', "Bearer $userToken")
    $socket.ConnectAsync([Uri]"ws://127.0.0.1:$localPort/ws", [Threading.CancellationToken]::None).GetAwaiter().GetResult() | Out-Null
    Send-WebSocketJson $socket @{ type = 'subscribe'; resourceId = '4223-R1' }
    if ((Receive-WebSocketJson $socket).type -ne 'subscribed') { throw 'Deployed WebSocket subscription was not acknowledged.' }
    Write-Host 'PASS deployed authenticated WebSocket subscription.'

    $create = Invoke-Api POST '/transactions' $userToken @{ resourceId = '4223-R1'; quantity = 2; days = 3 }
    Assert-Status $create 201 'Deployed REST create through gRPC'
    $transaction = $create.Body | ConvertFrom-Json
    $createdTransactionId = $transaction.id
    $createdEvent = Receive-WebSocketJson $socket
    if ($createdEvent.eventType -ne 'created' -or $createdEvent.transactionId -ne $createdTransactionId -or $createdEvent.remainingCapacity -ne 4237) {
        throw 'Deployed create WebSocket event did not match the capacity change.'
    }

    $soapXml = [IO.File]::ReadAllText((Join-Path (Split-Path -Parent $PSScriptRoot) 'soap-valid-request.xml'))
    $soapRequest = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Post, "$baseUrl/AvailabilityService.svc")
    $soapRequest.Headers.TryAddWithoutValidation('SOAPAction', '"http://tempuri.org/IAvailabilitySoapService/GetAvailability"') | Out-Null
    $soapRequest.Content = [System.Net.Http.StringContent]::new($soapXml, [Text.Encoding]::UTF8, 'text/xml')
    $soapResponse = $http.SendAsync($soapRequest).GetAwaiter().GetResult()
    $soapText = $soapResponse.Content.ReadAsStringAsync().GetAwaiter().GetResult()
    if (-not $soapResponse.IsSuccessStatusCode -or $soapText -notmatch '4237') { throw 'Deployed SOAP response did not reflect current capacity.' }
    Write-Host 'PASS deployed SOAP availability reflects REST reservation.'

    $delete = Invoke-Api DELETE "/transactions/$createdTransactionId" $adminToken
    Assert-Status $delete 204 'Deployed Admin cancellation'
    $cancelledEvent = Receive-WebSocketJson $socket
    if ($cancelledEvent.eventType -ne 'cancelled' -or $cancelledEvent.transactionId -ne $createdTransactionId -or $cancelledEvent.remainingCapacity -ne 4243) {
        throw 'Deployed cancel WebSocket event did not match released capacity.'
    }
    $createdTransactionId = $null

    $afterTransactions = Invoke-Api GET '/transactions' $userToken
    Assert-Status $afterTransactions 200 'Deployed post-test transaction list'
    if ($afterTransactions.Body.Trim() -notmatch '^\[\s*\]$') {
        throw "Kubernetes smoke test left a transaction behind: $($afterTransactions.Body)"
    }
    $afterCapacity = Invoke-Api GET '/availability/4223-R1' $userToken
    if (($afterCapacity.Body | ConvertFrom-Json).remainingCapacity -ne 4243) { throw 'Kubernetes smoke test failed to restore initial capacity.' }
    Write-Host 'PASS deployed test restored zero transactions and initial R1 capacity.'

    foreach ($serviceName in @('servicea', 'serviceb')) {
        $podJson = & $kubectl get pods -n $namespace -l "app=$serviceName" -o json
        if ($LASTEXITCODE -ne 0) { throw "Could not inspect $serviceName Pod health." }
        $podList = (($podJson -join "`n") | ConvertFrom-Json).items
        if (@($podList).Count -ne 1) { throw "Expected one $serviceName Pod." }
        foreach ($pod in $podList) {
            $container = $pod.status.containerStatuses[0]
            if (-not $container.ready) { throw "$serviceName Pod is not Ready after smoke tests." }
            if ($container.restartCount -gt $restartBaseline[$serviceName]) {
                throw "$serviceName Pod restart count increased during smoke tests from $($restartBaseline[$serviceName]) to $($container.restartCount)."
            }
            Write-Host "$serviceName Pod restart count: $($restartBaseline[$serviceName]) before, $($container.restartCount) after smoke tests."
        }
        Write-Host "PASS $serviceName Pod is Ready and its restart count did not increase."
    }
}
finally {
    if ($createdTransactionId -and $adminHeaders) {
        try {
            $cleanup = Invoke-Api DELETE "/transactions/$createdTransactionId" $adminToken
            if ($cleanup.Status -ne 204) { Write-Warning "Could not clean up test transaction $createdTransactionId." }
        } catch { Write-Warning "Could not clean up test transaction $createdTransactionId." }
    }
    if ($socket -and $socket.State -eq [System.Net.WebSockets.WebSocketState]::Open) {
        try { $socket.CloseAsync([System.Net.WebSockets.WebSocketCloseStatus]::NormalClosure, 'done', [Threading.CancellationToken]::None).GetAwaiter().GetResult() | Out-Null } catch { }
    }
    if ($portForward -and -not $portForward.HasExited) { Stop-Process -Id $portForward.Id -Force }
    Remove-Item -LiteralPath $portLogOut, $portLogErr -Force -ErrorAction SilentlyContinue
    $http.Dispose()
}
