$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$helper = Join-Path $env:TEMP 'scm-helpers.ps1'
if (-not (Test-Path $helper)) {
    throw "Missing helper file: $helper"
}

. $helper
Set-Location $repoRoot

Get-Process kubectl -ErrorAction SilentlyContinue | Stop-Process -Force
$portForward = Start-Process kubectl -ArgumentList 'port-forward', '-n', 'scm-4223', 'service/servicea', '5126:5126' -WindowStyle Hidden -PassThru
$webSocketProcess = $null
$wsOut = Join-Path $env:TEMP 'scm4223-ws-out.txt'
$wsErr = Join-Path $env:TEMP 'scm4223-ws-err.txt'

try {
    $ready = $false
    for ($i = 0; $i -lt 25 -and -not $ready; $i++) {
        Start-Sleep 1
        if ((curl.exe -s http://localhost:5126/health/ready) -match 'ready') {
            $ready = $true
        }
    }
    if (-not $ready) {
        throw 'ServiceA not reachable. Run: kubectl get pods -n scm-4223'
    }

    $admin = tok 'admin' 'admin-password'
    $user = tok 'user' 'user-password'
    if ($admin.Length -lt 50 -or $user.Length -lt 50) {
        throw 'Could not obtain runtime tokens.'
    }

    api POST /admin/reset $admin | Out-Null

    Remove-Item $wsOut, $wsErr -Force -ErrorAction SilentlyContinue
    $webSocketProcess = Start-Process powershell -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', 'scripts/ws-client.ps1', '-BaseUrl', 'http://localhost:5126', '-Token', $user, '-ResourceId', '4223-R1' -RedirectStandardOutput $wsOut -RedirectStandardError $wsErr -WindowStyle Hidden -PassThru

    Start-Sleep 8

    $create = api POST /transactions $user '{"resourceId":"4223-R1","quantity":2,"days":3}'
    if ($create.Status -ne '201') {
        throw "Create failed: $($create.Status) $($create.Body)"
    }
    $transaction = $create.Body | ConvertFrom-Json

    Start-Sleep 2
    $update = api PUT "/transactions/$($transaction.id)" $admin '{"resourceId":"4223-R1","quantity":3,"days":3}'
    if ($update.Status -ne '200') {
        throw "Update failed: $($update.Status) $($update.Body)"
    }

    Start-Sleep 2
    $cancel = api DELETE "/transactions/$($transaction.id)" $admin
    if ($cancel.Status -ne '204') {
        throw "Cancel failed: $($cancel.Status) $($cancel.Body)"
    }

    Start-Sleep 3

    $commit = (git rev-parse HEAD).Trim()
    $stamp = (Get-Date).ToUniversalTime().ToString('yyyy-MM-dd HH:mm:ss') + 'Z'
    $lines = [Collections.Generic.List[string]]::new()
    $lines.Add("=== 09 WebSocket demo | $stamp | $commit")
    $lines.Add('--- ws-client.ps1 output (one open connection) while REST create, update and cancel ran')

    foreach ($file in @($wsOut, $wsErr)) {
        if (Test-Path $file) {
            foreach ($line in Get-Content $file) {
                if ($line -and $line.Trim()) {
                    $lines.Add($line)
                }
            }
        }
    }

    $encoding = [Text.UTF8Encoding]::new($false)
    [IO.File]::WriteAllLines((Join-Path $repoRoot 'evidence/logs/09-websocket-demo.log'), $lines, $encoding)

    api POST /admin/reset $admin | Out-Null
}
finally {
    if ($webSocketProcess -and -not $webSocketProcess.HasExited) {
        Stop-Process -Id $webSocketProcess.Id -Force -ErrorAction SilentlyContinue
    }
    if ($portForward -and -not $portForward.HasExited) {
        Stop-Process -Id $portForward.Id -Force -ErrorAction SilentlyContinue
    }
}
