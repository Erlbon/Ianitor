<#
  IanitorFakeCheckWorker.ps1 - the Fake drive check's worker: ONE job on ONE drive, in its own hidden PowerShell
  process, so the window stays responsive through a fill test of hours (Footgun's pattern).

  Started by ianitor-fakecheck.ps1 with -Job <file.json>. Job: Mode (probe | fill | fix | restore), Drive (the card:
  Number, Serial, Size, UniqueId, Model, Bus, Letter), Fake (a test-file drive, or null), StatusPath, StopPath,
  ReportDir, JournalPath, Probe (the earlier probe result, for the report and for fix), FileBytes.
  Talks back through StatusPath (JSON, rewritten about twice a second: State running|done|failed|stopped, Phase, Pct,
  Message, WriteMBs, ReadMBs, Result, Report) and stops a fill test when StopPath appears.

  Safety again, right before anything is written (a real drive only): the disk with that number must still be the
  same drive (serial, size, unique id), must pass Footgun's refusals (not the IanitorPE stick, not the running system,
  outside Ianitor only virtual test disks) and this tool's own (USB and SD only, not write-protected).
  The report goes to the stick by itself at the end of every job (807B).
#>
param([Parameter(Mandatory = $true)][string]$Job)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\IanitorFakeCheck.ps1"
$wipe = Join-Path $PSScriptRoot 'IanitorWipe.ps1'
if (-not (Test-Path -LiteralPath $wipe)) { $wipe = Join-Path (Split-Path -Parent $PSScriptRoot) 'footgun\IanitorWipe.ps1' }
. $wipe

# $script:Wj, never a bare $J: the engine's probe has a local $J (its journal), and a script block it calls back
# (Progress) would find THAT one first - status went to a file named ".tmp" in the current folder (3 Dec test)
$script:Wj = Get-Content -LiteralPath $Job -Raw | ConvertFrom-Json
$script:St = [ordered]@{ State = 'running'; Phase = 'Getting ready'; Pct = 0; Message = ''; WriteMBs = 0; ReadMBs = 0
                         Result = $null; Report = ''; Mode = [string]$script:Wj.Mode; Updated = '' }
$script:LastStatus = [DateTime]::MinValue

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
    try { $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop; return ([string]$cs.Manufacturer + ' ' + [string]$cs.Model).Trim() } catch { return '' }
}

function Save-Report($Probe, $Fill, $Fix) {
    # 807B: always, by itself
    try {
        if (-not (Test-Path -LiteralPath $script:Wj.ReportDir)) { [void](New-Item -ItemType Directory -Path $script:Wj.ReportDir -Force) }
        $p = Join-Path $script:Wj.ReportDir (Get-FcReportName $script:Wj.Drive)
        [System.IO.File]::WriteAllText($p, (Format-FcReport -Drive $script:Wj.Drive -Probe $Probe -Fill $Fill -Fix $Fix -RunOn (Get-RunOn)), [System.Text.Encoding]::ASCII)
        $script:St.Report = $p
    } catch { $script:St.Message += (' The report could not be saved: ' + $_.Exception.Message) }
}

function Stop-Job([string]$State, [string]$Message) {
    $script:St.State = $State; $script:St.Message = $Message; $script:St.Pct = 100; Write-Status -Force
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

$fake = [bool]$script:Wj.Fake
if ($script:Wj.FakeMode -and -not ($fake -and $script:Wj.Fake.File)) { Stop-Job 'failed' 'Nothing was written: a test job without a test file never goes to a real disk.' }
if (-not $fake) {
    $why = Test-SameDrive
    if ($why) { Stop-Job 'failed' ('Nothing was written. ' + $why) }
}
Write-Status -Force

switch ([string]$script:Wj.Mode) {
    'probe' {
        $script:St.Phase = 'Probing the real size'; Write-Status -Force
        $lock = @{ Handles = @() }
        if (-not $fake) {
            $lock = Lock-FcVolumes (Get-FcVolumePaths ([int]$script:Wj.Drive.Number))
            if ($lock.Failed) { Stop-Job 'failed' ('Nothing was written. ' + $lock.Failed) }
        }
        $dev = $null; $r = $null
        try {
            $dev = Open-Target
            $r = Invoke-FcProbe -Dev $dev -JournalPath ([string]$script:Wj.JournalPath) -Progress { param($t) $script:St.Message = $t; Write-Status }
        } finally { Close-FcDevice $dev; Unlock-FcVolumes $lock }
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
            $r = Invoke-FcFill -Store $store -FileBytes $fb -Progress $prog -StopCheck { Test-Path -LiteralPath $script:Wj.StopPath }
        } finally { if ($store) { Close-FcStore $store }; Close-FcDevice $dev }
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
        $out = & diskpart.exe /s $sp 2>&1 | Out-String
        $ok = ($LASTEXITCODE -eq 0 -and $out -match 'successfully formatted')
        $text = $(if ($ok) { ('One ' + $plan.FileSystem + ' partition of ' + $plan.SizeMB + ' MB, label ' + $plan.Label + '. The drive still says its false size; only the partition is the real size.') }
                  else { ('diskpart did not finish (exit ' + $LASTEXITCODE + '): ' + (($out -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 3) -join ' ')) })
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
        try { $dev = Open-Target; $rr = Restore-FcJournal -Dev $dev -Items $jr.Items } finally { Close-FcDevice $dev; Unlock-FcVolumes $lock }
        $txt = ('Put back ' + $rr.Written + ' saved blocks from ' + [string]$script:Wj.JournalPath + '.')
        if ($jr.Torn) { $txt += ' The last record was cut off and was left out.' }
        try { Rename-Item -LiteralPath $script:Wj.JournalPath -NewName ((Split-Path -Leaf $script:Wj.JournalPath) + '.done') -Force } catch { }
        $script:St.Result = @{ Ok = $true; Text = $txt }
        Stop-Job 'done' $txt
    }
}
Stop-Job 'failed' ('Unknown job: ' + [string]$script:Wj.Mode)
