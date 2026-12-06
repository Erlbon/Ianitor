# Run-Round2.ps1 - one VM test round behind ONE UAC prompt. Run ELEVATED.
# 1. build the PE   2. remove the old test VM and its stick (its logs are kept first, in the log folder)
# 3. build a new stick (with the engine's stick parts) and start the VM
# The build is this repo's engine, Build-Ianitor.ps1, with dev\ianitor-dev-settings.json (dogfood; 213A: no Sources
# overrides, the engine takes Ianitor's own parts from this repo). -Legacy builds with the old Build-TestPe.ps1
# (Dev.LegacyBuilder in the settings).
# Logs: engine <WorkDir>\logs\ianitor-build-*.log, VM <Dev.VmRoot>\run.log.
# -CairoShell: experiment build where Cairo runs as the PE shell. -NoWifi: build without the WLAN stack. -Aero: stock look.
# -Iso: the engine also makes IanitorPE.iso (off by default in a VM round: the VM boots the stick, not the ISO).
param([switch]$CairoShell, [switch]$Aero, [switch]$NoWifi, [switch]$Legacy, [switch]$Iso)
. (Join-Path $PSScriptRoot 'IanitorDev.ps1')
$started = Get-Date
Write-Host ('== round started {0} (engine {1})' -f $started.ToString('HH:mm:ss'), $IdEngine)
if ($CairoShell) { Write-Host '== (experiment: Cairo as the PE shell)' -ForegroundColor Cyan }
$ok = $false
if ($Legacy) {
    Write-Host '== 1/3 build the PE (legacy Build-TestPe.ps1)'
    $lb = [string]$IdDev.LegacyBuilder
    & $lb -Clean
    & $lb -NoPause -CairoShell:$CairoShell -Aero:$Aero -NoWifi:$NoWifi
    $log = Join-Path $IdWork 'adkpe-build.log'
    $ok = (Select-String -Path $log -Pattern 'Done:' -Quiet) -and -not ((Get-Content $log -Tail 1) -match 'FAILED')
} else {
    Write-Host '== 1/3 build the PE (Ianitor builder engine)'
    # the round's own copy of the dev settings, with this round's switches; the dev file itself is not changed
    $s = Get-Content -LiteralPath $IdSettingsPath -Raw | ConvertFrom-Json
    $s.Options.NoWifi = [bool]$NoWifi; $s.Options.Aero = [bool]$Aero; $s.Options.CairoShell = [bool]$CairoShell
    # 256: a VM round is a developer build: the boot overlay is baked in, so Run-IanitorVm.ps1 -Override works
    $s.Options | Add-Member -NotePropertyName DevOverride -NotePropertyValue $true -Force
    # 1838A/1840A: and the test agent on COM1, so Invoke-IanitorAgent.ps1 can talk to the PE (Run-IanitorVm.ps1 puts COM1 on a pipe)
    $s.Options | Add-Member -NotePropertyName DevAgent -NotePropertyValue $true -Force
    $s.Output.Iso = [bool]$Iso
    $s.PSObject.Properties.Remove('Dev')   # the dev scripts' section is not the engine's
    $round = [string]$IdDev.RoundSettings
    [IO.File]::WriteAllText($round, ($s | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding($false)))
    & $IdEngine -Settings $round
    $ok = ($LASTEXITCODE -eq 0)
    $log = @(Get-ChildItem $IdBuildLogs -Filter 'ianitor-build-*.log' | Where-Object { $_.LastWriteTime -ge $started } |
             Sort-Object LastWriteTime | Select-Object -Last 1 | ForEach-Object FullName)[0]
}
# the non-fatal steps say so in CAPITALS when they did not go in: list them here so nothing has to be dug out of the log
if ($log -and (Test-Path $log)) {
    $warn = @(Select-String -Path $log -CaseSensitive -Pattern 'NOT IN THIS BUILD|NOT ON THE STICK|NOT STAGED|NOT COPIED|NOT CLEARED|NOT DISABLED|NOT INSTALLED|NOT in this build|NOT written|MISSING|FAILED' | ForEach-Object { $_.Line })
    if ($warn.Count) { Write-Host 'Build notes to check:' -ForegroundColor Yellow; $warn | ForEach-Object { Write-Host ('  ' + $_) -ForegroundColor Yellow } }
    else { Write-Host 'Build: every optional step went in.' -ForegroundColor Green }
    Write-Host ('Build log: ' + $log)
}
if (-not $ok) {
    Write-Host ('The PE build failed at {0}: send Claude the build log above.' -f (Get-Date -Format 'HH:mm:ss')) -ForegroundColor Red
} else {
    Write-Host ('== 2/3 remove the old VM (its logs are kept)  {0}' -f (Get-Date -Format 'HH:mm:ss')); & (Join-Path $PSScriptRoot 'Run-IanitorVm.ps1') -Remove
    Write-Host ('== 3/3 new stick + VM  {0}' -f (Get-Date -Format 'HH:mm:ss'));                     & (Join-Path $PSScriptRoot 'Run-IanitorVm.ps1') -NoPause
    Write-Host ('Round started {0}, VM up at {1}.' -f $started.ToString('HH:mm'), (Get-Date -Format 'HH:mm'))
}
Write-Host 'Press Enter to close this window.'
[void](Read-Host)
