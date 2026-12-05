<#
  IanitorChkdsk.ps1 - the shared chkdsk runner and its plain-words verdict (1559A, 5 Dec 2026). Moved out of Disk
  General (IanitorDisks.ps1) so Boot repair runs the same check the same way; the disk kit (1539A) can use it too.
  PURE LIBRARY: dot-source it; it runs nothing on load and has no window code. PowerShell 5.1, ASCII only.
  Ships at X:\Windows\Web\Ianitor\ beside IanitorDiskShared.ps1 (in the repo: owntools\).

  API
    Read-IanitorChkdskText <path>        the log so far, opened shared (chkdsk is still writing it); '' when unreadable
    Start-IanitorChkdsk -Letter F [-Repair] -LogDir <dir> [-Exe <chkdsk.exe>]
                                         chkdsk run HIDDEN: cmd's redirection writes chkdsk's lines straight into the log
                                         as they come, "< nul" answers any question (dismount, schedule) with nothing, so
                                         it can never hang on a prompt. -Repair adds /f /x. Returns the run object
                                         @{ Proc; Log; Letter; Repair; Start; Stopped }. -Exe is a test hook (a fake chkdsk).
    Get-IanitorChkdskState <text>        @{ Pct; Stage } - the newest progress figure and stage, in plain words
    Get-IanitorChkdskVerdict <run> <text> <exit code>
                                         @{ Text; Kind = good|bad|warn|info; Result; Fixed }, where Result is one of
                                         stopped | fixed | clean | inuse | left (a repair that left errors) |
                                         found (a check that found errors) | ok (exit 0, no words) | unknown.
                                         Text is Disk Generalmajor's wording; Boot repair words Result its own way.
    Stop-IanitorChkdsk <run>             stops a READ-ONLY check (never a repair: half a repair can leave the file system
                                         worse off); returns $true when it was stopped
    Stop-IanitorProcessTree <pid>        the process and its children
#>

function Read-IanitorChkdskText([string]$Path) {
    try {
        $fs = New-Object System.IO.FileStream($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, ([System.IO.FileShare]'ReadWrite, Delete'))
        try { $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::Default, $true); return $sr.ReadToEnd() } finally { $fs.Dispose() }
    } catch { return '' }
}

function Start-IanitorChkdsk {
    param([Parameter(Mandatory)][string]$Letter, [switch]$Repair, [Parameter(Mandatory)][string]$LogDir, [string]$Exe = '')
    $Letter = $Letter.TrimEnd(':')
    $log = Join-Path $LogDir ('ianitor-chkdsk-' + $Letter + '-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt')
    $flags = ''; if ($Repair) { $flags = ' /f /x' }
    $ex = 'chkdsk.exe'; if ($Exe) { $ex = '"' + $Exe + '"' }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'cmd.exe'
    $psi.Arguments = '/s /c "' + $ex + ' ' + $Letter + ':' + $flags + ' < nul > "' + $log + '" 2>&1"'
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $proc = [System.Diagnostics.Process]::Start($psi)
    return [pscustomobject]@{ Proc = $proc; Log = $log; Letter = $Letter; Repair = [bool]$Repair; Start = (Get-Date); Stopped = $false }
}

function Get-IanitorChkdskState([string]$Text) {
    $pct = -1
    $m = [regex]::Matches($Text, 'Total:\s*(\d+)\s*%')
    if ($m.Count) { $pct = [int]$m[$m.Count - 1].Groups[1].Value }
    $stage = ''
    $ms = [regex]::Matches($Text, '(?im)^\s*Stage (\d+):|verifying Usn Journal')
    if ($ms.Count) {
        $last = $ms[$ms.Count - 1]
        if ($last.Groups[1].Success) {
            $n = [int]$last.Groups[1].Value
            $words = switch ($n) { 1 { 'Checking the files' } 2 { 'Checking the folders' } 3 { 'Checking the security settings' }
                                   4 { 'Checking the data in the files for bad sectors' } 5 { 'Checking the free space for bad sectors' } default { 'Stage ' + $n } }
            $of = 3; if ($n -gt 3) { $of = 5 }
            $stage = $words + ' (stage ' + $n + ' of ' + $of + ')'
        } else { $stage = 'Checking the change journal' }
    }
    return @{ Pct = $pct; Stage = $stage }
}

function Get-IanitorChkdskFixedCount([string]$Text) {
    # chkdsk /f names each correction on a line of its own ("Correcting error in index ...", "Deleting ...", "Fixing ...")
    return @([regex]::Matches($Text, '(?im)^\s*(Correcting|Fixing|Repairing|Deleting|Deleted|Replacing|Inserting|Recovering|Recovered|Adding|Removing|Cleaning up|Truncating|Updating|Moving|Rebuilding)\b')).Count
}

function Get-IanitorChkdskVerdict($C, [string]$Text, [int]$Code) {
    $L = $C.Letter + ':'
    if ($C.Stopped) { return @{ Text = ('chkdsk ' + $L + ' stopped before the end. Nothing was changed.'); Kind = 'warn'; Result = 'stopped'; Fixed = 0 } }
    if ($Text -match '(?i)made corrections to the file system') { return @{ Text = ('chkdsk ' + $L + ' found problems and fixed them.'); Kind = 'good'; Result = 'fixed'; Fixed = (Get-IanitorChkdskFixedCount $Text) } }
    if ($Text -match '(?i)found no problems') { return @{ Text = ('chkdsk ' + $L + ' no problems found.'); Kind = 'good'; Result = 'clean'; Fixed = 0 } }
    if ($Text -match '(?i)cannot lock|cannot open volume|cannot run because the volume is in use') {
        return @{ Text = ($L + ' is in use, so chkdsk cannot check it. Close the programs that use it, then try again.'); Kind = 'bad'; Result = 'inuse'; Fixed = 0 } }
    if ($Text -match '(?i)found problems|errors found|run chkdsk with the /f') {
        if ($C.Repair) { return @{ Text = ('Some errors on ' + $L + ' remain. Save your important files elsewhere, then try Partition Expert.'); Kind = 'bad'; Result = 'left'; Fixed = (Get-IanitorChkdskFixedCount $Text) } }
        return @{ Text = ('Errors found on ' + $L + '. Repair disk... can fix them. Back up first if the disk may be failing.'); Kind = 'bad'; Result = 'found'; Fixed = 0 }
    }
    if ($Code -eq 0) { return @{ Text = ('chkdsk ' + $L + ' finished without errors.'); Kind = 'good'; Result = 'ok'; Fixed = 0 } }
    return @{ Text = ('chkdsk ' + $L + ' finished (exit code ' + $Code + '). Open the log to read what it said.'); Kind = 'info'; Result = 'unknown'; Fixed = 0 }
}

function Stop-IanitorProcessTree([int]$Id) {
    try { foreach ($k in @(Get-CimInstance Win32_Process -Filter ('ParentProcessId=' + $Id) -ErrorAction Stop)) { Stop-IanitorProcessTree ([int]$k.ProcessId) } } catch { }
    try { Stop-Process -Id $Id -Force -ErrorAction Stop } catch { }
}

function Stop-IanitorChkdsk($C) {
    if (-not $C -or $C.Repair) { return $false }
    $C.Stopped = $true
    Stop-IanitorProcessTree $C.Proc.Id
    return $true
}
