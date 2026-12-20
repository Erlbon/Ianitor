<#
  Test-IanitorLiberNtSmoke.ps1 - Automated LiberNT live-CD VM smoke test (Task 4).
  Part of Ianitor. Licence: MIT (see LICENSE in the repo).

  Drives a booted LiberNT live-CD VM (with Options.DevAgent enabled) over COM1 via
  dev\Invoke-IanitorAgent.ps1 with zero manual clicks and prints a PASS/FAIL summary:
    1. Agent ping / readiness wait
    2. Test-IanitorWinLiveSystem returns True (MININT detection on LiberNT)
    3. Get-Disk works via IanitorStorageStandIn.ps1 without error
    4. Get-MemoryStatus (GlobalMemoryStatusEx) returns positive TotalMB and FreeMB
    5. Panel window / ianitor-menu.log check (no unhandled errors on startup)

  Usage:
    powershell -File dev\Test-IanitorLiberNtSmoke.ps1 [-Pipe ianitor-test-com1] [-TimeoutSec 300] [-LogDir <dir>]

  Exit code = number of failed checks (0 = all passed). ASCII only.
#>
[CmdletBinding()]
param(
    [string]$Pipe = '',
    [int]$TimeoutSec = 300,
    [string]$LogDir = ''
)

$ErrorActionPreference = 'Stop'
$agentScript = Join-Path $PSScriptRoot 'Invoke-IanitorAgent.ps1'
if (-not (Test-Path -LiteralPath $agentScript)) { throw ('Missing agent client: ' + $agentScript) }

$script:passed = 0
$script:failed = 0
function Record-Smoke([bool]$Ok, [string]$Name, [string]$Detail = '') {
    if ($Ok) {
        $script:passed++
        Write-Host ('PASS ' + $Name + $(if ($Detail) { '  (' + $Detail + ')' } else { '' }))
    } else {
        $script:failed++
        Write-Host ('FAIL ' + $Name + $(if ($Detail) { '  ' + $Detail } else { '' }))
    }
}

function Invoke-SmokeAgent {
    param([string[]]$AgentArgs)
    $all = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $agentScript) + $AgentArgs
    if ($Pipe) { $all += @('-Pipe', $Pipe) }
    $psExe = Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })
    $out = & $psExe @all 2>&1 | Out-String
    return [pscustomobject]@{ Code = $LASTEXITCODE; Out = $out.Trim() }
}

Write-Host 'Ianitor LiberNT VM Smoke Test'
Write-Host '-----------------------------'

# 1. Wait for DevAgent on COM1
$rWait = Invoke-SmokeAgent @('-Op', 'wait', '-TimeoutSec', ([string]$TimeoutSec))
Record-Smoke ($rWait.Code -eq 0) '1. DevAgent answers ping on COM1' $rWait.Out
if ($rWait.Code -ne 0) {
    Write-Host ('Summary: ' + $script:passed + ' passed, ' + $script:failed + ' failed (agent unreachable; stopping early)')
    exit $script:failed
}

# 2. Test-IanitorWinLiveSystem returns True
$cmdLive = ". (Join-Path `$env:SystemRoot 'Web\Ianitor\IanitorLive.ps1'); if (Test-IanitorWinLiveSystem) { 'LIVE_OK' } else { 'LIVE_FALSE' }"
$rLive = Invoke-SmokeAgent @('-Op', 'run', '-Shell', 'powershell', '-Command', $cmdLive, '-TimeoutSec', '60')
Record-Smoke ($rLive.Code -eq 0 -and $rLive.Out -match 'LIVE_OK') '2. Test-IanitorWinLiveSystem reports True on LiberNT' $rLive.Out

# 3. Get-Disk via IanitorStorageStandIn.ps1
$cmdDisk = ". (Join-Path `$env:SystemRoot 'Web\Ianitor\IanitorStorageStandIn.ps1'); `$d = @(Get-Disk); Write-Output ('DISKS=' + `$d.Count + ' STANDIN=' + (Test-IanitorStorageStandIn))"
$rDisk = Invoke-SmokeAgent @('-Op', 'run', '-Shell', 'powershell', '-Command', $cmdDisk, '-TimeoutSec', '60')
Record-Smoke ($rDisk.Code -eq 0 -and $rDisk.Out -match 'DISKS=[1-9]\d*') '3. Get-Disk returns disk(s) via IanitorStorageStandIn.ps1' $rDisk.Out

# 4. GlobalMemoryStatusEx via IanitorShellHost.ps1
$cmdMem = ". (Join-Path `$env:SystemRoot 'System32\IanitorShellHost.ps1'); `$Ui = @{ MemStat = `$null }; `$m = Get-MemoryStatus; if (`$m -and `$m.TotalMB -gt 0 -and `$m.FreeMB -gt 0) { Write-Output ('MEM_OK ' + [int]`$m.TotalMB + 'MB') } else { Write-Output 'MEM_FAIL' }"
$rMem = Invoke-SmokeAgent @('-Op', 'run', '-Shell', 'powershell', '-Command', $cmdMem, '-TimeoutSec', '60')
Record-Smoke ($rMem.Code -eq 0 -and $rMem.Out -match 'MEM_OK') '4. Get-MemoryStatus returns positive TotalMB/FreeMB' $rMem.Out

# 5. Panel windows & ianitor-menu.log check
$rWin = Invoke-SmokeAgent @('-Op', 'windows', '-TimeoutSec', '60')
Record-Smoke ($rWin.Code -eq 0) '5a. Agent windows query succeeds' ''

$cmdLog = "`$p = Join-Path `$env:SystemDrive 'ianitor-menu.log'; if (Test-Path -LiteralPath `$p) { `$t = Get-Content -LiteralPath `$p -Raw; if (`$t -match 'UnhandledException|Fatal|Exception:') { 'LOG_ERR' } else { 'LOG_OK' } } else { 'LOG_MISSING' }"
$rLog = Invoke-SmokeAgent @('-Op', 'run', '-Shell', 'powershell', '-Command', $cmdLog, '-TimeoutSec', '60')
Record-Smoke ($rLog.Code -eq 0 -and $rLog.Out -match 'LOG_OK') '5b. ianitor-menu.log exists with no unhandled errors' $rLog.Out

if ($LogDir) {
    try {
        [void](New-Item -ItemType Directory -Force -Path $LogDir)
        $logOut = Join-Path $LogDir 'ianitor-menu.log'
        [void](Invoke-SmokeAgent @('-Op', 'read', '-Path', 'X:\ianitor-menu.log', '-Out', $logOut, '-TimeoutSec', '60'))
    } catch { }
}

Write-Host ''
Write-Host ('Summary: ' + $script:passed + ' passed, ' + $script:failed + ' failed')
exit $script:failed
