# test-bootfix-chkdsk.ps1 - 1559A: Boot repair runs chkdsk INSIDE its window, with Disk Generalmajor's runner and verdict.
# No window, no real chkdsk, no disk: a fake chkdsk (a .cmd that prints canned text) is run through the shared runner,
# and Boot repair's own functions are cut out of ianitor-bootfix.ps1 and run on mocks.
#   1. shared runner + verdict (IanitorChkdsk.ps1): progress words, clean / fixed (with a count) / errors left /
#      in use / stopped
#   2. Boot repair: the click starts the runner (never a separate console), the progress line, the plain verdict
#      ("No problems found on C:", "Fixed N problems", "Errors left"), "Show the full report" appears at the end
#   3. Disk Generalmajor uses the shared code (no second copy); the old console start is gone
# Exit code = number of failures. Scratch only under the system temp folder, removed at the end. ASCII only.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repo 'tests\common\TestFunctions.ps1')
. (Join-Path $repo 'owntools\IanitorChkdsk.ps1')
$script:fails = 0
function Check([bool]$Ok, [string]$Name, [string]$Got = '') { if ($Ok) { Write-Host ('OK   ' + $Name) } else { Write-Host ('FAIL ' + $Name + '  ' + $Got); $script:fails++ } }

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('ianitor-bfchk-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
[void](New-Item -ItemType Directory -Path $tmp)
function New-FakeChkdsk([string]$Name, [string[]]$Lines, [int]$Exit = 0) {
    $p = Join-Path $tmp ($Name + '.cmd')
    $body = '@echo off' + "`r`n" + (($Lines | ForEach-Object { 'echo ' + $_ }) -join "`r`n") + "`r`n" + 'exit /b ' + $Exit + "`r`n"
    [System.IO.File]::WriteAllText($p, $body, (New-Object System.Text.ASCIIEncoding))
    return $p
}
function Wait-Run($Run, [int]$Seconds = 30) { $t0 = Get-Date; while (-not $Run.Proc.HasExited -and ((Get-Date) - $t0).TotalSeconds -lt $Seconds) { Start-Sleep -Milliseconds 200 }; return $Run.Proc.HasExited }

try {
    $fixedLines = @('The type of the file system is NTFS.', 'Stage 1: Examining basic file system structure ...', 'Correcting error in index $I30 for file 5.', 'Correcting error in index $I30 for file 9.',
                    'Deleting an index entry from index $I30 of file 11.', 'Stage 2: Examining file name linkage ...', 'Windows has made corrections to the file system.')
    $cleanLines = @('The type of the file system is NTFS.', 'Stage 1: Examining basic file system structure ...', 'Windows has scanned the file system and found no problems.', 'No further action is required.')
    $leftLines = @('The type of the file system is NTFS.', 'Stage 1: Examining basic file system structure ...', 'Errors found.  CHKDSK cannot continue in read-only mode.')
    $useLines = @('Cannot lock current drive.', 'Cannot run because the volume is in use by another process.')

    Write-Host '1. Shared runner and verdict'
    $logDir = Join-Path $tmp 'logs'; [void](New-Item -ItemType Directory -Path $logDir)
    $r = Start-IanitorChkdsk -Letter 'C:' -Repair -LogDir $logDir -Exe (New-FakeChkdsk 'fixed' $fixedLines)
    Check ($r.Letter -eq 'C' -and $r.Repair -and $r.Log -like (Join-Path $logDir 'ianitor-chkdsk-C-*.txt')) 'the run object: letter without colon, repair, log in the folder' $r.Log
    Check (Wait-Run $r) 'the fake chkdsk ended'
    $text = Read-IanitorChkdskText $r.Log
    Check ($text -match 'made corrections') 'the log holds chkdsk''s own lines (hidden run, redirected)'
    $st = Get-IanitorChkdskState $text
    Check ($st.Stage -like 'Checking the folders (stage 2 of 3)') 'progress words: the newest stage' $st.Stage
    $v = Get-IanitorChkdskVerdict $r $text 0
    Check ($v.Result -eq 'fixed' -and $v.Fixed -eq 3 -and $v.Kind -eq 'good' -and $v.Text -eq 'chkdsk C: found problems and fixed them.') 'verdict fixed: three corrections counted, Disk Generalmajor words kept' ([string]$v.Fixed + ' ' + $v.Text)
    $c = [pscustomobject]@{ Letter = 'D'; Repair = $true; Stopped = $false }
    Check ((Get-IanitorChkdskVerdict $c ($cleanLines -join "`n") 0).Result -eq 'clean') 'verdict clean'
    $vl = Get-IanitorChkdskVerdict $c ($leftLines -join "`n") 1
    Check ($vl.Result -eq 'left' -and $vl.Kind -eq 'bad' -and $vl.Text -like 'Some errors on D: are still there.*') 'verdict errors left after a repair'
    $c.Repair = $false
    Check ((Get-IanitorChkdskVerdict $c ($leftLines -join "`n") 1).Result -eq 'found') 'verdict errors found by a read-only check'
    Check ((Get-IanitorChkdskVerdict $c ($useLines -join "`n") 3).Result -eq 'inuse') 'verdict volume in use'
    Check ((Get-IanitorChkdskVerdict ([pscustomobject]@{ Letter = 'D'; Repair = $false; Stopped = $true }) '' 1).Result -eq 'stopped') 'verdict stopped'
    Check ((Get-IanitorChkdskVerdict $c '' 0).Result -eq 'ok' -and (Get-IanitorChkdskVerdict $c '' 9).Result -eq 'unknown') 'verdict with no words: exit 0 ok, other unknown'
    $rep = [pscustomobject]@{ Proc = [pscustomobject]@{ Id = 0 }; Repair = $true; Stopped = $false }
    Check (-not (Stop-IanitorChkdsk $rep) -and -not $rep.Stopped) 'a repair is never stopped'

    Write-Host '2. Boot repair (its own functions, on mocks)'
    $win = Join-Path $repo 'owntools\ianitor-bootfix.ps1'
    $src = [System.IO.File]::ReadAllText($win)
    Check (-not ($src -match '/k chkdsk') -and -not ($src -match 'start "Check disk')) 'the separate console start is gone'
    Check ($src.Contains("Start-BfChkdsk `$it")) 'the Repair disk button runs Start-BfChkdsk'
    Check ($src.Contains("'Show the full report'")) 'the button "Show the full report" is in the window'
    . ([scriptblock]::Create((Get-IanitorFunctionText -Path $win -Name 'Set-BfRun', 'Get-BfChkdskWords', 'Start-BfChkdsk', 'Update-BfChkdsk', 'Get-BfPartId', 'Test-BfLetterMoved', 'Write-BfMoved')))
    # made-up disks: C: is partition 3 of disk 1. BootId is not there: chkdsk also runs on a Windows with no boot partition
    # Like Ianitor's own Get-Disk on LiberNT, these answer from what they last read until Update-HostStorageCache drops it
    $script:Disks = @{ 1 = 'A'; 2 = 'B' }; $script:OnDisk = 1
    function Update-HostStorageCache { param($ErrorAction) $script:Kept = @{ Disks = $script:Disks.Clone(); OnDisk = $script:OnDisk } }
    Update-HostStorageCache
    function Get-Disk { param($Number, $ErrorAction) if (-not $script:Kept.Disks[[int]$Number]) { throw 'no such disk' }; return [pscustomobject]@{ UniqueId = 'same-enclosure'; SerialNumber = $script:Kept.Disks[[int]$Number]; Size = 500GB } }
    function Get-Partition { param($DiskNumber, $PartitionNumber, $DriveLetter, $ErrorAction) if ($DriveLetter) { $DiskNumber = $script:Kept.OnDisk; $PartitionNumber = 3 }; return [pscustomobject]@{ DiskNumber = $DiskNumber; PartitionNumber = $PartitionNumber; Offset = 1MB; Size = 100MB } }
    $inst = [pscustomobject]@{ Letter = 'C:'; WinId = (Get-BfPartId 1 3) }
    $script:Log = New-Object System.Collections.Generic.List[string]
    function Write-FixLog([string]$T) { $script:Log.Add($T) }
    function Set-BfLayout { }
    $script:MockLive = $true
    function Test-IanitorLive { return $script:MockLive }
    function Save-LogToStick { $script:Saved++ }
    $IanitorTheme = @{ Text = 'T'; Good = 'G'; Bad = 'B'; Warn = 'W' }
    $LogFile = Join-Path $tmp 'ianitor-bootfix-test.txt'
    $DryRun = $false
    $script:Saved = 0
    $script:BfRunText = [pscustomobject]@{ Text = ''; ForeColor = $null; MaximumSize = $null }
    $script:BfRunBtn = [pscustomobject]@{ Visible = $false }
    $script:BfRunPanel = [pscustomobject]@{ Visible = $false }
    $script:BfTimer = New-Object psobject
    $script:BfTimer | Add-Member -MemberType ScriptMethod -Name Start -Value { $this | Add-Member -NotePropertyName On -NotePropertyValue $true -Force }
    $script:BfTimer | Add-Member -MemberType ScriptMethod -Name Stop -Value { $this | Add-Member -NotePropertyName On -NotePropertyValue $false -Force }
    $script:BfChk = $null

    # a fake chkdsk in place of the real one: Start-IanitorChkdsk is wrapped so the test never starts the real chkdsk.exe
    $script:FakeExe = ''
    $realStart = (Get-Command Start-IanitorChkdsk).ScriptBlock
    function Start-IanitorChkdsk { param([string]$Letter, [switch]$Repair, [string]$LogDir, [string]$Exe = '')
        if (-not $script:FakeExe) { throw 'the test must name a fake chkdsk' }
        & $realStart -Letter $Letter -Repair:$Repair -LogDir $LogDir -Exe $script:FakeExe }
    function Run-Case([string]$Name, [string[]]$Lines, [int]$Exit) {
        $script:FakeExe = New-FakeChkdsk $Name $Lines $Exit; $script:RunFrom = Get-Date
        $script:Log.Clear(); $script:BfRunPanel.Visible = $false; $script:BfRunBtn.Visible = $false
        $ok = Start-BfChkdsk $inst
        $first = $script:BfRunText.Text
        $t0 = Get-Date
        while ($script:BfChk -and ((Get-Date) - $t0).TotalSeconds -lt 30) { Start-Sleep -Milliseconds 300; Update-BfChkdsk }
        return @{ Started = $ok; First = $first; Final = $script:BfRunText.Text; Color = $script:BfRunText.ForeColor; Report = $script:BfRunBtn.Visible }
    }

    $script:MockLive = $false
    $a = Run-Case 'notlive' $cleanLines 0
    Check (-not $a.Started -and @($script:Log | Where-Object { $_ -like '*refused outside a live Ianitor system*' }).Count -eq 1) 'not a live system: refused, nothing started'
    $script:MockLive = $true

    $a = Run-Case 'clean' $cleanLines 0
    Check ($a.Started -and $a.First -like 'Check disk on C: starting*') 'the click: a progress line at once' $a.First
    Check ($a.Final -like 'No problems found on C:  (took *' -and $a.Color -eq 'G' -and $a.Report) 'verdict: No problems found on C:, green, report button' $a.Final
    Check ($script:BfChk -eq $null -and $script:Saved -ge 1) 'done: the run is cleared, the log is saved to the stick'
    Check (@($script:Log | Where-Object { $_ -like 'check disk: No problems found on C:*' }).Count -eq 1) 'the log says the verdict and the report file'

    $a = Run-Case 'fixed' $fixedLines 0
    Check ($a.Final -like 'Fixed 3 problems on C:  (took *' -and $a.Color -eq 'G') 'verdict: Fixed 3 problems on C:' $a.Final

    $a = Run-Case 'left' $leftLines 1
    Check ($a.Final -like 'Errors left on C: *Save your important files elsewhere now.*' -and $a.Color -eq 'B' -and $a.Report) 'verdict: Errors left on C:, red, report button' $a.Final

    $a = Run-Case 'use' $useLines 3
    Check ($a.Final -like 'D:*' -or $a.Final -like 'C: is in use*') 'volume in use: said in plain words' $a.Final

    # the disk is not the one that the window showed: chkdsk must not start
    foreach ($m in @(
        @('another disk with number 1', { $script:Disks[1] = 'C' }, '*open it again*'),
        @('C: is on another disk now', { $script:OnDisk = 2 }, '*open it again*'),
        @('disk 1 is gone', { $script:Disks.Remove(1) }, '*open it again*'),
        @('the disk was not known from the start', { $inst.WinId = '' }, '*cannot see which disk C: is on*'))) {
        $was = $inst.WinId; & $m[1]
        $a = Run-Case 'moved' $cleanLines 0
        Check (-not $a.Started -and @(Get-ChildItem -LiteralPath $tmp -Recurse -Filter 'ianitor-chkdsk-C-*.txt' | Where-Object { $_.LastWriteTime -ge $script:RunFrom }).Count -eq 0) ($m[0] + ': chkdsk is not started')
        Check (@($script:Log | Where-Object { $_ -like ('check disk: stopped, nothing was changed*' + $m[2]) }).Count -eq 1) '  the log says why' ($script:Log -join ' | ')
        $script:Disks = @{ 1 = 'A'; 2 = 'B' }; $script:OnDisk = 1; $inst.WinId = $was
    }

    # a second click while one runs; the dry run starts nothing
    $script:FakeExe = Join-Path $tmp 'slow.cmd'
    [System.IO.File]::WriteAllText($script:FakeExe, ('@echo off' + "`r`n" + 'ping -n 4 127.0.0.1 >nul' + "`r`n" + 'echo Windows has scanned the file system and found no problems.' + "`r`n" + 'exit /b 0' + "`r`n"), (New-Object System.Text.ASCIIEncoding))
    $script:Log.Clear(); $script:BfChk = $null
    [void](Start-BfChkdsk $inst)
    $running = $script:BfChk
    $again = Start-BfChkdsk $inst
    Check ((-not $again) -and ($script:BfChk -eq $running)) 'a second click while one runs starts nothing'
    Check ((Wait-Run $running) -and $true) 'the slow fake ended'
    Update-BfChkdsk
    $DryRun = $true; $script:Log.Clear()
    $d = Start-BfChkdsk $inst
    Check ($d -and $script:BfChk -eq $null -and (@($script:Log | Where-Object { $_ -like '*dry run: not started*' }).Count -eq 1)) 'dry run: logged, nothing started'
    $DryRun = $false

    Write-Host '3. Disk Generalmajor shares the code'
    $dg = [System.IO.File]::ReadAllText((Join-Path $repo 'owntools\IanitorDisks.ps1'))
    Check ($dg.Contains('Start-IanitorChkdsk') -and $dg.Contains('Get-IanitorChkdskVerdict') -and $dg.Contains('Get-IanitorChkdskState') -and $dg.Contains('Read-IanitorChkdskText')) 'Disk Generalmajor calls the shared runner, state, verdict and reader'
    Check (-not ($dg -match 'made corrections to the file system')) 'Disk Generalmajor has no second copy of the verdict'
    $bld = [System.IO.File]::ReadAllText((Join-Path $repo 'Build-Ianitor.ps1'))
    Check ($bld.Contains("'IanitorChkdsk.ps1'")) 'the build copies IanitorChkdsk.ps1 to the stick'
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
Write-Host ('failures: ' + $script:fails)
exit $script:fails
