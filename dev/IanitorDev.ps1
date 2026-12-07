<#
  IanitorDev.ps1 - dot-sourced by the dev scripts (Run-Round2, Run-IanitorVm, Push-FeatureTests, Show-IanitorLogs and
  the feature pushes). Every local place they use comes from ONE file, dev\ianitor-dev-settings.json (decision 216A,
  1 Dec 2026); the repo's own parts come from the repo this file sits in. ASCII only.
#>
$PSDefaultParameterValues['ConvertFrom-Json:DateKind'] = 'String'   # PowerShell 7 turns ISO times in JSON into DateTime; keep them as text, as 5.1 does (5.1 ignores this)
$IdRepo = Split-Path -Parent $PSScriptRoot
$IdSettingsPath = Join-Path $PSScriptRoot 'ianitor-dev-settings.json'
if (-not (Test-Path -LiteralPath $IdSettingsPath)) {
    throw ('no ' + $IdSettingsPath + ' - copy ianitor-dev-settings.example.json beside it and fill in your own folders')
}
$IdSettings = Get-Content -LiteralPath $IdSettingsPath -Raw | ConvertFrom-Json
$IdDev = $IdSettings.Dev
if (-not $IdDev) { throw ($IdSettingsPath + ' has no Dev section') }
$IdEngine = Join-Path $IdRepo 'Build-Ianitor.ps1'
$IdPanel = Join-Path $IdRepo 'pe\panel'                     # what -Override pushes
$IdWork = [string]$IdSettings.WorkDir
$IdBuildLogs = Join-Path $IdWork 'logs'                     # the engine's ianitor-build-*.log
$IdPeWim = Join-Path $IdWork 'adkpe\media\sources\boot.wim' # the engine's boot.wim
$IdStage = Join-Path ([string]$IdSettings.OutputDir) 'stick' # the engine's staged stick parts (<stage>\ianitorpe\...)
$IdClamDbCache = Join-Path $IdWork 'cache\clamav-db'         # host copy of the signatures between rounds (diffs only)
$IdVmName = [string]$IdDev.VmName
$IdVmRoot = [string]$IdDev.VmRoot
$IdCom1Pipe = $IdVmName + '-com1'                           # 1837B: the VM's COM1 on \\.\pipe\<this> (Invoke-IanitorAgent.ps1)
$IdStickVhd = Join-Path $IdVmRoot 'stick.vhdx'
$IdLogRoot = [string]$IdDev.LogRoot
