$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
Push-Location $repoRoot

$envNames = @('JWT_SECRET', 'ADMIN_PASSWORD', 'USER_PASSWORD')
$composeProject = 'scm4223-smoke'
$oldEnv = @{}
$suffix = [Guid]::NewGuid().ToString('N')
$bytes = [byte[]]::new(32)
$rng = [Security.Cryptography.RandomNumberGenerator]::Create()
$rng.GetBytes($bytes)
$rng.Dispose()
$started = $false

try {
    foreach ($name in $envNames) {
        $oldEnv[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
    }
    $env:JWT_SECRET = [Convert]::ToBase64String($bytes)
    $env:ADMIN_PASSWORD = "ComposeAdmin-$suffix"
    $env:USER_PASSWORD = "ComposeUser-$suffix"

    $existingNames = @(docker ps -a --format '{{.Names}}')
    if ($LASTEXITCODE -ne 0) { throw 'Could not inspect Docker containers.' }
    foreach ($containerName in @("$composeProject-servicea-1", "$composeProject-serviceb-1")) {
        if ($existingNames -contains $containerName) {
            throw "Refusing to touch existing container '$containerName'. Stop it manually only after confirming its state."
        }
    }

    $started = $true
    & 'C:\Users\omar\.docker\cli-plugins\docker-compose.exe' -p $composeProject up -d --build
    if ($LASTEXITCODE -ne 0) { throw 'Docker Compose failed to build or start the services.' }

    $deadline = [DateTime]::UtcNow.AddSeconds(90)
    $adminToken = $null
    while ([DateTime]::UtcNow -lt $deadline -and -not $adminToken) {
        try {
            $tokenResponse = Invoke-RestMethod -Uri 'http://127.0.0.1:5126/auth/token' -Method Post -ContentType 'application/json' -Body (@{ username = 'admin'; password = $env:ADMIN_PASSWORD } | ConvertTo-Json -Compress) -TimeoutSec 3
            $adminToken = $tokenResponse.accessToken
        } catch {
            Start-Sleep -Seconds 2
        }
    }
    if (-not $adminToken) { throw 'ServiceA did not become ready within 90 seconds.' }
    Write-Host 'PASS ServiceA container became ready and issued an Admin token.'

    $userResponse = Invoke-RestMethod -Uri 'http://127.0.0.1:5126/auth/token' -Method Post -ContentType 'application/json' -Body (@{ username = 'user'; password = $env:USER_PASSWORD } | ConvertTo-Json -Compress)
    $adminHeaders = @{ Authorization = "Bearer $adminToken" }
    $userHeaders = @{ Authorization = "Bearer $($userResponse.accessToken)" }
    Invoke-RestMethod -Uri 'http://127.0.0.1:5126/admin/reset' -Method Post -Headers $adminHeaders | Out-Null

    $before = Invoke-RestMethod -Uri 'http://127.0.0.1:5126/availability/4223-R1' -Headers $userHeaders
    if ($before.remainingCapacity -ne 4243) { throw "Expected initial R1 capacity 4243; received $($before.remainingCapacity)." }
    $transaction = Invoke-RestMethod -Uri 'http://127.0.0.1:5126/transactions' -Method Post -Headers $userHeaders -ContentType 'application/json' -Body (@{ resourceId = '4223-R1'; quantity = 2; days = 3 } | ConvertTo-Json -Compress)
    if ($transaction.credits -ne 6) { throw "Expected a 6-credit transaction; received $($transaction.credits)." }

    $after = Invoke-RestMethod -Uri 'http://127.0.0.1:5126/availability/4223-R1' -Headers $userHeaders
    if ($after.remainingCapacity -ne 4237) { throw "Expected remaining R1 capacity 4237; received $($after.remainingCapacity)." }
    Write-Host 'PASS real REST reservation crossed Compose gRPC and reduced capacity by 6.'

    $runningContainers = @(& 'C:\Users\omar\.docker\cli-plugins\docker-compose.exe' -p $composeProject ps --status running -q)
    if ($LASTEXITCODE -ne 0 -or $runningContainers.Count -ne 2) {
        throw 'Both Compose containers were not running after the API operation.'
    }
    Write-Host 'PASS both Compose containers remained running.'

    $logs = & 'C:\Users\omar\.docker\cli-plugins\docker-compose.exe' -p $composeProject logs --no-color --tail 100
    if ($LASTEXITCODE -ne 0) { throw 'Could not read Compose logs.' }
    if (($logs -join "`n") -match 'Unhandled exception|Application startup exception') {
        throw 'Compose logs contain an application startup/runtime exception.'
    }
    Write-Host 'PASS Compose logs contain no unhandled service exception.'
}
finally {
    if ($started) {
        & 'C:\Users\omar\.docker\cli-plugins\docker-compose.exe' -p $composeProject down --remove-orphans
        if ($LASTEXITCODE -ne 0) { Write-Warning 'Compose cleanup did not complete; inspect docker compose ps.' }
    }
    foreach ($name in $envNames) {
        [Environment]::SetEnvironmentVariable($name, $oldEnv[$name], 'Process')
    }
    Pop-Location
}
