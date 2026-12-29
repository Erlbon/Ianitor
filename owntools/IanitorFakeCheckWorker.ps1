<#
  IanitorFakeCheckWorker.ps1 - the Fake drive check's worker: ONE job on ONE drive, in its own hidden PowerShell
  process, so the window stays responsive through a fill test of hours (Viper's pattern).

  Started by ianitor-fakecheck.ps1 with -Job <file.json>. Job: Mode (probe | fill | fix | restore), Drive (the card:
  Number, Serial, Size, UniqueId, Model, Bus, Letter), Fake (a test-file drive, or null), StatusPath, StopPath,
  ReportDir, JournalPath, Probe (the earlier probe result, for the report and for fix), FileBytes, WorkerLog (a log
  line per step; on the stick beside the journals), RunOn (the PC's maker and model, asked by the window).
  Talks back through StatusPath (JSON, rewritten about twice a second, and at once on every change of step: State
  running|done|failed|stopped, Phase, Pct, Done / Of (probe places), Message, WriteMBs, ReadMBs, Result, Report, Pid)
  and stops a fill test when StopPath appears. An error nobody caught still ends in State 'failed' (the trap).

  Safety again, right before anything is written (a real drive only): the disk with that number must still be the
  same drive (serial, size, unique id), must pass Viper's refusals (not the IanitorPE stick, not the running system,
  outside Ianitor only virtual test disks) and this tool's own (USB and SD only, not write-protected).
  The report goes to the stick by itself at the end of every job (807B).
  1426A (4 Dec 2026): every job writes to the drive, so the worker writes the disk suite's "in use" note
  (IanitorDiskShared.ps1) when it starts and removes it when it ends, also on a failure or a stop; a drive another tool
  is using gets nothing written (asked before the note is written and again after it, test drives too).
#>
param([Parameter(Mandatory = $true)][string]$Job)

$PSDefaultParameterValues['ConvertFrom-Json:DateKind'] = 'String'   # PowerShell 7 turns ISO times in JSON into DateTime; keep them as text, as 5.1 does (5.1 ignores this)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\IanitorFakeCheck.ps1"
$wipe = Join-Path $PSScriptRoot 'IanitorWipe.ps1'
if (-not (Test-Path -LiteralPath $wipe)) { $wipe = Join-Path (Split-Path -Parent $PSScriptRoot) 'footgun\IanitorWipe.ps1' }
. $wipe

# $script:Wj, never a bare $J: the engine's probe has a local $J (its journal), and a script block it calls back
# (Progress) would find THAT one first - status went to a file named ".tmp" in the current folder (3 Dec test)
$script:Wj = Get-Content -LiteralPath $Job -Raw | ConvertFrom-Json
$script:St = [ordered]@{ State = 'running'; Phase = 'Getting ready'; Pct = 0; Message = ''; WriteMBs = 0; ReadMBs = 0
                         Done = 0; Of = 0; Result = $null; Report = ''; Mode = [string]$script:Wj.Mode; Updated = ''; Pid = $PID }
$script:LastStatus = [DateTime]::MinValue

function Write-Log([string]$Text) {
    # finding 3 (3 Dec round): a log line per step, written at once, so a worker that hangs or dies says where
    if (-not $script:Wj.WorkerLog) { return }
    try { [System.IO.File]::AppendAllText([string]$script:Wj.WorkerLog, ((Get-Date -Format 'HH:mm:ss.fff') + '  ' + $Text + "`r`n"), [System.Text.Encoding]::ASCII) } catch { }
}

# any error nobody caught: say so in the status file (the window would otherwise wait for ever) and in the log
trap {
    Write-Log ('ERROR: ' + $_.Exception.Message + ' | ' + $_.InvocationInfo.PositionMessage + ' | ' + $_.ScriptStackTrace)
    $script:St.State = 'failed'; $script:St.Pct = 100
    $script:St.Message = ('The check stopped on an error: ' + $_.Exception.Message)
    if ($script:Wj.WorkerLog) { $script:St.Message += (' (log: ' + [string]$script:Wj.WorkerLog + ')') }
    Write-Status -Force
    Clear-InUse
    exit 1
}

# 1426A: the "in use" note (the shared file is loaded by IanitorWipe.ps1; a build without it has no notes)
$script:InUseOn = $false
$script:InUseDisk = [pscustomobject]@{ Number = [int]$script:Wj.Drive.Number; UniqueId = [string]$script:Wj.Drive.UniqueId; Serial = [string]$script:Wj.Drive.Serial }
function Set-InUse {
    if (-not (Get-Command Set-IanitorDiskInUse -ErrorAction SilentlyContinue)) { return }
    $doing = @{ probe = 'checking its real size (it writes test blocks and puts them back)'; fill = 'filling it with test files'
                fix = 'making it usable at its real size (this erases it)'; restore = 'putting saved blocks back on it' }[[string]$script:Wj.Mode]
    if (-not $doing) { $doing = 'testing this drive' }
    try { [void](Set-IanitorDiskInUse -Tool 'fakecheck' -Doing $doing -Writes $true -Disk $script:InUseDisk); $script:InUseOn = $true }
    catch { Write-Log ('could not write the in-use note: ' + $_.Exception.Message) }
}
function Clear-InUse {
    if (-not $script:InUseOn) { return }
    try { Clear-IanitorDiskInUse -Tool 'fakecheck' -Number ([int]$script:Wj.Drive.Number) } catch { }
    $script:InUseOn = $false
}
function Test-InUse {
    if (-not (Get-Command Get-IanitorInUseText -ErrorAction SilentlyContinue)) { return '' }
    try { return [string](Get-IanitorInUseText -Disk $script:InUseDisk -ForWriting $true -ExceptProcessId $PID) } catch { return '' }
}

function Write-Status([switch]$Force) {
    $now = Get-Date
    if (-not $Force -and ($now - $script:LastStatus).TotalMilliseconds -lt 400) { return }
    $script:LastStatus = $now; $script:St.Updated = $now.ToString('o')
    $tmp = $script:Wj.StatusPath + '.tmp'
    try {
        ($script:St | ConvertTo-Json -Compress -Depth 6) | Set-Content -LiteralPath $tmp -Encoding ASCII
        Move-Item -LiteralPath $tmp -Destination $script:Wj.StatusPath -Force
    } catch { }
}

function Get-RunOn {
    # the window passes it in the job (it asked WMI once, before the drive was touched); WMI here only as a fall-back,
    # with a time limit: a hanging WMI call was one suspect of the probe that never finished (finding 3)
    if ($script:Wj.RunOn) { return [string]$script:Wj.RunOn }
    try { $cs = Get-CimInstance Win32_ComputerSystem -OperationTimeoutSec 10 -ErrorAction Stop; return ([string]$cs.Manufacturer + ' ' + [string]$cs.Model).Trim() } catch { return '' }
}

function Save-Report($Probe, $Fill, $Fix) {
    # 807B: always, by itself
    $script:St.Phase = 'Saving the report'; Write-Status -Force; Write-Log 'saving the report'
    try {
        if (-not (Test-Path -LiteralPath $script:Wj.ReportDir)) { [void](New-Item -ItemType Directory -Path $script:Wj.ReportDir -Force) }
        $p = Join-Path $script:Wj.ReportDir (Get-FcReportName $script:Wj.Drive)
        [System.IO.File]::WriteAllText($p, (Format-FcReport -Drive $script:Wj.Drive -Probe $Probe -Fill $Fill -Fix $Fix -RunOn (Get-RunOn)), [System.Text.Encoding]::ASCII)
        $script:St.Report = $p; Write-Log ('report saved: ' + $p)
    } catch { $script:St.Message += (' The report could not be saved: ' + $_.Exception.Message); Write-Log ('report NOT saved: ' + $_.Exception.Message) }
}

function Stop-Job([string]$State, [string]$Message) {
    Clear-InUse
    $script:St.State = $State; $script:St.Message = $Message; $script:St.Pct = 100; Write-Status -Force
    Write-Log ('end: ' + $State + ': ' + $Message)
    exit 0
}

function Test-SameDrive {
    # '' when the disk is still the confirmed one and nothing refuses it, else why not
    $disks = @(Get-FgDisks -NoProbe -NoHive)
    $d = $disks | Where-Object { $_.Number -eq [int]$script:Wj.Drive.Number } | Select-Object -First 1
    if (-not $d) { return ('Disk ' + $script:Wj.Drive.Number + ' is no longer there.') }
    if ([string]$d.Serial -ne [string]$script:Wj.Drive.Serial -or [uint64]$d.Size -ne [uint64]$script:Wj.Drive.Size -or [string]$d.UniqueId -ne [string]$script:Wj.Drive.UniqueId) {
        return ('Disk ' + $script:Wj.Drive.Number + ' is not the drive that was chosen any more (it was unplugged or swapped). Look for drives again.')
    }
    $d = Add-FcRefusals $d
    if (@($d.Refuse).Count) { return (@($d.Refuse) -join ' ') }
    return ''
}

function Open-Target {
    if ($script:Wj.Fake) { return (New-FcFakeDevice -Path $script:Wj.Fake.File -Claimed ([int64]$script:Wj.Drive.Size) -Real ([int64]$script:Wj.Fake.Real) -Module ([int64]$script:Wj.Fake.Module) -CacheBlocks ([int]$script:Wj.Fake.Cache)) }
    return (Open-FcRawDevice -Path ('\\.\PhysicalDrive' + [int]$script:Wj.Drive.Number))
}

Write-Log ('start: ' + [string]$script:Wj.Mode + ' on disk ' + $script:Wj.Drive.Number + ' (' + [string]$script:Wj.Drive.Model + '), worker process ' + $PID)
Write-Status -Force
$fake = [bool]$script:Wj.Fake
if ($script:Wj.FakeMode -and -not ($fake -and $script:Wj.Fake.File)) { Stop-Job 'failed' 'Nothing was written: a test job without a test file never goes to a real disk.' }
# 1426A: another tool on this drive? Before the note (an earlier run's note has the same name) and after it (two tools
# starting at once both see each other and both stop)
$busy = Test-InUse
if ($busy) { Stop-Job 'failed' ('Nothing was written. ' + $busy) }
Set-InUse
$busy = Test-InUse
if ($busy) { Stop-Job 'failed' ('Nothing was written. ' + $busy) }
if (-not $fake) {
    $script:St.Phase = 'Checking it is the same drive'; Write-Status -Force; Write-Log 'checking it is the same drive'
    $why = Test-SameDrive
    if ($why) { Stop-Job 'failed' ('Nothing was written. ' + $why) }
}
Write-Status -Force

switch ([string]$script:Wj.Mode) {
    'probe' {
        $script:St.Phase = 'Probing the real size'; Write-Status -Force
        $lock = @{ Handles = @() }
        if (-not $fake) {
            Write-Log 'locking the volumes'
            $lock = Lock-FcVolumes (Get-FcVolumePaths ([int]$script:Wj.Drive.Number))
            if ($lock.Failed) { Stop-Job 'failed' ('Nothing was written. ' + $lock.Failed) }
            Write-Log ('locked ' + @($lock.Handles).Count + ' volume(s)')
        }
        $dev = $null; $r = $null
        try {
            $dev = Open-Target; Write-Log ('opened, ' + $dev.Length + ' bytes')
            $r = Invoke-FcProbe -Dev $dev -JournalPath ([string]$script:Wj.JournalPath) `
                -Progress { param($t) $script:St.Message = $t; Write-Status -Force; Write-Log $t } `
                -OnTest { param($n, $of) $script:St.Done = $n; $script:St.Of = $of; $script:St.Pct = [int](100 * $n / [Math]::Max(1, $of)); Write-Status }
            Write-Log ('probe returned: ' + $r.Verdict + ', ' + $r.Tests + ' places; ' + $r.RestoreNote)
        } finally {
            $script:St.Phase = 'Letting go of the drive'; Write-Status -Force
            Write-Log 'closing the drive'; Close-FcDevice $dev
            Write-Log 'unlocking the volumes'; Unlock-FcVolumes $lock; Write-Log 'unlocked'
        }
        $script:St.Result = $r
        Save-Report $r $null $null
        $state = 'done'; if ($r.Verdict -eq 'error') { $state = 'failed' }
        Stop-Job $state (Get-FcVerdictText $r $null)
    }
    'fill' {
        $script:St.Phase = 'Fill test'; Write-Status -Force
        $dev = $null; $store = $null
        try {
            if ($fake) { $dev = Open-Target; $store = New-FcFakeVolume $dev }
            else { $store = New-FcFolderStore -Root ([string]$script:Wj.Drive.Letter + ':\') }
            $prog = {
                param($p)
                $script:St.Phase = $(if ($p.Phase -eq 'writing') { 'Writing and checking' } else { 'Reading everything back' })
                if ($p.Of -gt 0) { $script:St.Pct = [int](100 * $p.Done / $p.Of) }
                $script:St.WriteMBs = [Math]::Round($p.WriteMBs, 1); $script:St.ReadMBs = [Math]::Round($p.ReadMBs, 1)
                $script:St.Message = ((Format-FcSize $p.Done) + ' of ' + (Format-FcSize $p.Of))
                Write-Status
            }
            $fb = [int64]1GB; if ($script:Wj.FileBytes) { $fb = [int64]$script:Wj.FileBytes }
            Write-Log ('fill: files of ' + $fb + ' bytes')
            $r = Invoke-FcFill -Store $store -FileBytes $fb -Progress $prog -StopCheck { Test-Path -LiteralPath $script:Wj.StopPath }
            Write-Log ('fill returned: ' + $r.Verdict + ', ' + $r.Written + ' bytes written')
        } finally {
            $script:St.Phase = 'Removing the test files'; Write-Status -Force; Write-Log 'removing the test files'
            if ($store) { Close-FcStore $store }; Close-FcDevice $dev; Write-Log 'test files removed'
        }
        $script:St.Result = $r
        Save-Report $script:Wj.Probe $r $null
        $state = 'done'; if ($r.Verdict -eq 'stopped') { $state = 'stopped' } elseif ($r.Verdict -eq 'error') { $state = 'failed' }
        Stop-Job $state (Get-FcVerdictText $script:Wj.Probe $r)
    }
    'fix' {
        # 806B: one MBR partition of the real size, formatted. The window has asked for the confirm code.
        $plan = Get-FcFixPlan -DiskNumber ([int]$script:Wj.Drive.Number) -RealBytes ([int64]$script:Wj.Probe.Real)
        $script:St.Phase = 'Making it usable at the real size'; Write-Status -Force
        if ($fake) {
            $note = ('Test drive: diskpart was not run. It would run: ' + ($plan.Script -replace "`r`n", '; '))
            $script:St.Result = @{ Ok = $true; Text = $note }
            Save-Report $script:Wj.Probe $null $note
            Stop-Job 'done' $note
        }
        $sp = Join-Path (Split-Path -Parent $script:Wj.StatusPath) 'fix-diskpart.txt'
        [System.IO.File]::WriteAllText($sp, $plan.Script, [System.Text.Encoding]::ASCII)
        $dpExe = Join-Path $env:SystemRoot 'System32\diskpart.exe'
        if (-not (Test-Path -LiteralPath $dpExe)) {
            $text = 'This live system does not include Windows diskpart.exe, so the partition cannot be rewritten here.'
            Write-Log $text
            $script:St.Result = @{ Ok = $false; Text = $text }
            Save-Report $script:Wj.Probe $null $text
            Stop-Job 'failed' $text
        }
        Write-Log 'running diskpart'
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $out = & $dpExe /s $sp 2>&1 | Out-String
            $dpExit = $LASTEXITCODE
        } finally { $ErrorActionPreference = $prevEap }
        Write-Log ('diskpart exit ' + $dpExit)
        $ok = ($dpExit -eq 0 -and $out -match 'successfully formatted')
        $text = $(if ($ok) { ('One ' + $plan.FileSystem + ' partition of ' + $plan.SizeMB + ' MB, label ' + $plan.Label + '. The drive still says its false size; only the partition is the real size.') }
                  else { ('diskpart did not finish (exit ' + $dpExit + '): ' + (($out -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 3) -join ' ')) })
        $script:St.Result = @{ Ok = $ok; Text = $text }
        Save-Report $script:Wj.Probe $null $text
        Stop-Job $(if ($ok) { 'done' } else { 'failed' }) $text
    }
    'restore' {
        # put back the blocks of an interrupted probe from its journal file
        $script:St.Phase = 'Putting the saved blocks back'; Write-Status -Force
        $jr = Read-FcJournal ([string]$script:Wj.JournalPath)
        if ([int64]$jr.Claimed -ne [int64]$script:Wj.Drive.Size) { Stop-Job 'failed' 'Nothing was written: this journal belongs to a drive of another size.' }
        $lock = @{ Handles = @() }
        if (-not $fake) {
            $lock = Lock-FcVolumes (Get-FcVolumePaths ([int]$script:Wj.Drive.Number))
            if ($lock.Failed) { Stop-Job 'failed' ('Nothing was written. ' + $lock.Failed) }
        }
        $dev = $null
        Write-Log ('restore: ' + $jr.Items.Count + ' saved blocks')
        try { $dev = Open-Target; $rr = Restore-FcJournal -Dev $dev -Items $jr.Items }
        finally {
            $script:St.Phase = 'Letting go of the drive'; Write-Status -Force
            Write-Log 'closing the drive'; Close-FcDevice $dev; Write-Log 'unlocking the volumes'; Unlock-FcVolumes $lock; Write-Log 'unlocked'
        }
        $txt = ('Put back ' + $rr.Written + ' saved blocks from ' + [string]$script:Wj.JournalPath + '.')
        if ($jr.Torn) { $txt += ' The last record was cut off and was left out.' }
        if ($rr.Mismatch) {
            $txt = ([string]$rr.Mismatch + ' of ' + $rr.Written + ' saved blocks did not read back the same, so files on this drive can be damaged. The saved blocks are still in ' + [string]$script:Wj.JournalPath + '. Try again, in another USB port if there is one. A fake or broken drive can have places that never keep anything.')
            $script:St.Result = @{ Ok = $false; Text = $txt }
            Stop-Job 'failed' $txt
        }
        try { Move-Item -LiteralPath $script:Wj.JournalPath -Destination ([string]$script:Wj.JournalPath + '.done') -Force } catch { }
        $script:St.Result = @{ Ok = $true; Text = $txt }
        Stop-Job 'done' $txt
    }
}
Stop-Job 'failed' ('Unknown job: ' + [string]$script:Wj.Mode)
