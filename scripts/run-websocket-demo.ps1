$ErrorActionPreference = 'Stop'
Set-Location 'D:\VS projects\SCM-4223'
. (Join-Path $env:TEMP 'scm-helpers.ps1')

$admin = tok 'admin' 'admin-password'
$user = tok 'user' 'user-password'
if ($admin.Length -lt 50 -or $user.Length -lt 50) {
    throw 'Could not obtain runtime tokens.'
}

api POST /admin/reset $admin | Out-Null

$out = Join-Path $env:TEMP 'scm4223-ws-out.txt'
$err = Join-Path $env:TEMP 'scm4223-ws-err.txt'
Remove-Item $out, $err -Force -ErrorAction SilentlyContinue

$client = Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','scripts/ws-client.ps1','-BaseUrl','http://localhost:5126','-Token',$user,'-ResourceId','4223-R1' -RedirectStandardOutput $out -RedirectStandardError $err -WindowStyle Hidden -PassThru

Start-Sleep 8

$createOutput = (api POST /transactions $user '{"resourceId":"4223-R1","quantity":2,"days":3}') -join "`n"
if ($createOutput -notmatch 'HTTP/1\.1 201') { throw "Create failed: $createOutput" }
if ($createOutput -notmatch '"id":(\d+)') { throw "Create response did not contain a transaction ID: $createOutput" }
$transactionId = [int]$Matches[1]
Start-Sleep 2

$updateOutput = (api PUT "/transactions/$transactionId" $admin '{"resourceId":"4223-R1","quantity":3,"days":3}') -join "`n"
if ($updateOutput -notmatch 'HTTP/1\.1 200') { throw "Update failed: $updateOutput" }
Start-Sleep 2

$cancelOutput = (api DELETE "/transactions/$transactionId" $admin) -join "`n"
if ($cancelOutput -notmatch 'HTTP/1\.1 204') { throw "Cancel failed: $cancelOutput" }
Start-Sleep 3

api POST /admin/reset $admin | Out-Null

$lines = [Collections.Generic.List[string]]::new()
$lines.Add("=== 09 WebSocket demo | $((Get-Date).ToUniversalTime().ToString('yyyy-MM-dd HH:mm:ss'))Z | $((git rev-parse HEAD).Trim())")
$lines.Add('--- ws-client.ps1 output (one open connection) while REST create, update and cancel ran')
foreach ($file in @($out, $err)) {
    if (Test-Path $file) {
        foreach ($line in Get-Content $file) {
            if ($line -and $line.Trim()) { $lines.Add($line) }
        }
    }
}

if ($client -and -not $client.HasExited) {
    Stop-Process -Id $client.Id -Force -ErrorAction SilentlyContinue
}

[IO.File]::WriteAllLines('D:\VS projects\SCM-4223\evidence\logs\09-websocket-demo.log', $lines, [Text.UTF8Encoding]::new($false))
