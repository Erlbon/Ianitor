<#
  Push-LhmTest.ps1 - copy the LibreHardwareMonitor driver test onto the VM's stick, no PE rebuild needed.
  Run ELEVATED on the host (Mount-VHD). Same pattern as Run-IanitorVm.ps1 -Override, but it touches only
  <data>\ianitorpe\lhm-test\ on the stick. Turns the VM off, copies, starts it again and opens vmconnect.
  Source: Dev.FeatureTests.Lhm in dev\ianitor-dev-settings.json (lib\, PawnIO_setup.exe) + lhm-driver-test.ps1 beside this.
  ASCII only.
#>
param([switch]$NoStart)
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'IanitorDev.ps1')   # places: dev\ianitor-dev-settings.json
$name = $IdVmName
$stick = $IdStickVhd
$src = [string]$IdDev.FeatureTests.Lhm   # lib\, PawnIO_setup.exe (and the feature thread's copy of lhm-driver-test.ps1)
# the test script itself comes from the repo (beside this file); it is copied over the folder's copy below

if (-not (Test-Path $stick)) { throw "no $stick - run a full build first (Run-Round2.ps1)" }
if (-not (Test-Path (Join-Path $src 'lib\LibreHardwareMonitorLib.dll'))) { throw "no $src\lib\LibreHardwareMonitorLib.dll" }
$perr = $null
[void][System.Management.Automation.Language.Parser]::ParseInput([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'lhm-driver-test.ps1')), [ref]$null, [ref]$perr)
if ($perr.Count) { throw ('lhm-driver-test.ps1 does not parse: ' + $perr[0].Message) }

$vm = Get-VM -Name $name -ErrorAction SilentlyContinue
if ($vm -and $vm.State -ne 'Off') { Write-Host 'Turning the VM off to update the stick ...'; Stop-VM -Name $name -TurnOff -Force }
$disk = Mount-VHD -Path $stick -Passthru | Get-Disk
try {
    $data = @(Get-Partition -DiskNumber $disk.Number | Where-Object { $_.DriveLetter } |
              ForEach-Object { "$($_.DriveLetter):\" } | Where-Object { Test-Path (Join-Path $_ 'w11ppi\stick.id') })[0]
    if (-not $data) { throw 'data partition (w11ppi\stick.id) not found on the stick' }
    $to = Join-Path $data 'ianitorpe\lhm-test'
    if (Test-Path $to) { Remove-Item $to -Recurse -Force }
    Copy-Item $src $to -Recurse -Force
    Copy-Item (Join-Path $PSScriptRoot 'lhm-driver-test.ps1') $to -Force
    Write-Host ('Copied to ' + $to + ':')
    Get-ChildItem $to -Recurse -File | ForEach-Object { Write-Host ('   ' + $_.FullName.Substring($to.Length) + '  ' + $_.Length) }
} finally { Dismount-VHD -Path $stick }
if (-not $NoStart -and (Get-VM -Name $name -ErrorAction SilentlyContinue)) {
    Start-VM -Name $name
    Start-Process vmconnect.exe -ArgumentList 'localhost', $name | Out-Null
    Write-Host "VM $name started."
}
