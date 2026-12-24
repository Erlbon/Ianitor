<#
  Update-IanitorStick.ps1 - lies at the root of an IanitorPE stick (316). Run it on any Windows PC with internet to put
  fresh virus signatures on the stick, so Virus scan in IanitorPE works on a PC with no network.
  How: right-click this file, "Run with PowerShell". It runs the stick's own ClamAV freshclam
  (\ianitorpe\clamav\bin\freshclam.exe) into \ianitorpe\clamav\db. Nothing else on the stick is changed.
  Part of Ianitor. Licence: MIT. ASCII only.
#>
param([switch]$NoPause)
$ErrorActionPreference = 'Stop'

function Stop-Here([int]$Code) {
    if (-not $NoPause) { Write-Host ''; Write-Host 'Press Enter to close this window.'; [void](Read-Host) }
    exit $Code
}

$root = $PSScriptRoot
$fc = Join-Path $root 'ianitorpe\clamav\bin\freshclam.exe'
$conf = Join-Path $root 'ianitorpe\clamav\conf\freshclam.conf'
$db = Join-Path $root 'ianitorpe\clamav\db'
Write-Host 'Ianitor stick update: virus signatures'
Write-Host ('Stick: ' + $root)
Write-Host ''
if (-not (Test-Path -LiteralPath $fc)) {
    Write-Host 'This stick has no Virus scan (ClamAV is not on it). Nothing to update.' -ForegroundColor Yellow
    Stop-Here 1
}
if (-not (Test-Path -LiteralPath $conf)) {
    Write-Host ('The ClamAV settings file is missing: ' + $conf) -ForegroundColor Yellow
    Write-Host 'Make the stick again with the Ianitor builder.'
    Stop-Here 1
}
try { New-Item -ItemType Directory -Force -Path $db | Out-Null }
catch {
    Write-Host ('Could not write to the stick: ' + $_.Exception.Message) -ForegroundColor Red
    Write-Host 'Check that the stick is not write-protected (some sticks have a small switch) and that it has free space. Then run this again.'
    Stop-Here 1
}
Write-Host 'Downloading the virus signatures. The first time is about 250 MB. After that, only the changes. Do not remove the stick.'
Write-Host ''
# PowerShell 5.1: freshclam writes warnings to stderr; under 'Stop' a 2>&1 would end the script on the first one
$ErrorActionPreference = 'Continue'
& $fc ('--config-file=' + $conf) ('--datadir=' + $db) 2>&1 | ForEach-Object { Write-Host ('  ' + $_) }
$code = $LASTEXITCODE
$ErrorActionPreference = 'Stop'
Write-Host ''
$got = @(Get-ChildItem -LiteralPath $db -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.cvd', '.cld', '.cud' })
if ($code -eq 0 -and $got.Count) {
    $mb = ($got | Measure-Object Length -Sum).Sum / 1MB
    Write-Host ('Done. The stick has fresh virus signatures ({0:n0} MB). Virus scan can now work without a network.' -f $mb) -ForegroundColor Green
    Stop-Here 0
}
Write-Host ('Could not download the virus signatures (code ' + $code + '). Check that this PC is online, then try again. If it fails again, wait a few hours: the ClamAV servers limit how often one PC can download.') -ForegroundColor Red
Stop-Here 1
