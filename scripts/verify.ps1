$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
Push-Location $repoRoot
try {
    dotnet test SCM-4223.Tests/SCM-4223.Tests.csproj -c Release --logger "trx;LogFileName=verification.trx"
    if ($LASTEXITCODE -ne 0) { throw 'Automated tests failed.' }

    dotnet build ServiceA/ServiceA.csproj -c Release --no-restore
    if ($LASTEXITCODE -ne 0) { throw 'ServiceA build failed.' }

    dotnet build ServiceB/ServiceB.csproj -c Release --no-restore
    if ($LASTEXITCODE -ne 0) { throw 'ServiceB build failed.' }

    & (Join-Path $PSScriptRoot 'integration-smoke.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'Integration smoke checks failed.' }

    & (Join-Path $PSScriptRoot 'compose-smoke.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'Docker Compose smoke checks failed.' }
}
finally {
    Pop-Location
}
