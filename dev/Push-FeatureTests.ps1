<#
  Push-FeatureTests.ps1 - the three feature prototypes onto the ianitor-test VM's stick in one go (1 Dec 2026, Erlend:
  "We want the peroxide and LHW also in on this"). Run ELEVATED. No PE rebuild.
  1. Run-IanitorVm.ps1 -Logs: the current round's logs are saved (vmlogs\) and checked; the VM is turned off
  2. Push-PeroxideTest, Push-ClamavTest, Push-LhmTest, each with -NoStart (they only write <data>\ianitorpe\*-test\)
  3. <data>\ianitorpe\run-tests.cmd: runs the three tests one after the other (PEroxide, ClamAV, then LibreHW last,
     because it installs the PawnIO driver), each writing its result to \ianitorpe\logs; plus the -Override push of
     the repo's pe\panel\*.ps1 / *.cmd (the newest panel)
  4. the stick first in the boot order, start the VM, open the console
  In the PE: Command Prompt, then  D:\ianitorpe\run-tests.cmd   (the drive that has \ianitor). Afterwards:
  dev\Run-IanitorVm.ps1 -Logs. Places: dev\ianitor-dev-settings.json (216A).
  ASCII only.
#>
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'IanitorDev.ps1')
$name = $IdVmName
$stick = $IdStickVhd
$t = $PSScriptRoot
if (-not (Test-Path $stick)) { Write-Host "no $stick - run a full round first" -ForegroundColor Red; Write-Host 'Press Enter to close this window.'; [void](Read-Host); return }

Write-Host '== 1/4 save and check the current logs (turns the VM off)' -ForegroundColor Cyan
& "$t\Run-IanitorVm.ps1" -Logs -NoPause
Stop-VM -Name $name -TurnOff -Force -ErrorAction SilentlyContinue

Write-Host '== 2/4 push the three tests' -ForegroundColor Cyan
& (Join-Path $t 'feature-tests\peroxide\Push-PeroxideTest.ps1') -NoStart -NoPause
& (Join-Path $t 'feature-tests\clamav\Push-ClamavTest.ps1') -NoStart -NoPause
& (Join-Path $t 'feature-tests\lhm\Push-LhmTest.ps1') -NoStart

Write-Host '== 3/4 write run-tests.cmd on the stick' -ForegroundColor Cyan
$cmd = @(
    '@echo off',
    'rem Ianitor feature tests (written by Push-FeatureTests.ps1, 1 Dec 2026): PEroxide, ClamAV, LibreHW. Results in \ianitorpe\logs.',
    'setlocal',
    'set "HERE=%~dp0"',
    'set "PS=X:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe"',
    'echo [1/3] PEroxide preview test (nothing is deleted) ...',
    'call "%HERE%peroxide-test\run.cmd"',
    'echo [2/3] ClamAV scan test (read only; the System32 timing scan takes a few minutes) ...',
    'call "%HERE%clamav-test\run.cmd"',
    'echo [3/3] LibreHW driver test (installs PawnIO into the RAM disk) ...',
    '"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%HERE%lhm-test\lhm-driver-test.ps1"',
    'echo.',
    'echo All three done. On the host: Run-IanitorVm.ps1 -Logs copies the results.',
    'pause'
)
$disk = Mount-VHD -Path $stick -Passthru | Get-Disk
try {
    $data = @(Get-Partition -DiskNumber $disk.Number | Where-Object { $_.DriveLetter } |
              ForEach-Object { "$($_.DriveLetter):\" } | Where-Object { Test-Path (Join-Path $_ 'w11ppi\stick.id') })[0]
    if (-not $data) { throw 'data partition (w11ppi\stick.id) not found on the stick' }
    foreach ($d in 'peroxide-test', 'clamav-test', 'lhm-test') {
        if (-not (Test-Path (Join-Path $data "ianitorpe\$d"))) { Write-Host "MISSING on the stick: \ianitorpe\$d" -ForegroundColor Yellow }
    }
    [IO.File]::WriteAllText((Join-Path $data 'ianitorpe\run-tests.cmd'), (($cmd -join "`r`n") + "`r`n"), [Text.Encoding]::ASCII)
    Write-Host ('Written: ' + (Join-Path $data 'ianitorpe\run-tests.cmd'))
    # the panel/boot scripts too, as Run-IanitorVm.ps1 -Override does, so one boot tests the newest panel as well
    $ov = Join-Path $data 'ianitorpe\override'
    New-Item -ItemType Directory -Force -Path $ov | Out-Null
    $pushed = @()
    foreach ($f in (Get-ChildItem $IdPanel -File |Where-Object { $_.Extension -in '.ps1', '.cmd' })) {
        if ($f.Extension -eq '.ps1') {
            $perr = $null
            [void][System.Management.Automation.Language.Parser]::ParseInput([IO.File]::ReadAllText($f.FullName), [ref]$null, [ref]$perr)
            if ($perr.Count) { Write-Host ("SKIP {0}: does not parse ({1})" -f $f.Name, $perr[0].Message) -ForegroundColor Yellow; continue }
        }
        Copy-Item $f.FullName (Join-Path $ov $f.Name) -Force
        $pushed += $f.Name
    }
    Write-Host ('Override pushed: ' + ($pushed -join ', '))
} finally { Dismount-VHD -Path $stick }

Write-Host '== 4/4 start the VM (stick first)' -ForegroundColor Cyan
try {
    $stickDrive = Get-VMHardDiskDrive -VMName $name | Where-Object Path -like '*stick.vhdx'
    if ($stickDrive) { Set-VMFirmware -VMName $name -FirstBootDevice $stickDrive; Write-Host 'Boot order: the stick first.' }
} catch { Write-Host ('Could not set the stick first: ' + $_.Exception.Message) -ForegroundColor Yellow }
Start-VM -Name $name
Start-Process vmconnect.exe -ArgumentList 'localhost', $name | Out-Null
Write-Host ('VM started {0}. In the PE: Command Prompt, then  D:\ianitorpe\run-tests.cmd' -f (Get-Date -Format 'HH:mm'))
Write-Host 'Press Enter to close this window.'; [void](Read-Host)
