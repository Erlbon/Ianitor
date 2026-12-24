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
                                         it can never hang on a prompt. -Repair adds /f /x (and runs /f alone when this
                                         chkdsk answers "Unknown argument: /x", 2601A). Returns the run object
                                         @{ Proc; Log; Letter; Repair; Start; Stopped }. -Exe is a test hook (a fake chkdsk).
    Get-IanitorChkdskState <text>        @{ Pct; Stage } - the newest progress figure and stage, in plain words
    Get-IanitorChkdskVerdict <run> <text> <exit code>
                                         @{ Text; Kind = good|bad|warn|info; Result; Fixed }, where Result is one of
                                         stopped | fixed | clean | inuse | left (a repair that left errors) |
                                         found (a check that found errors) | ok (exit 0, no words) | unknown.
                                         Text is Disk Generalmajor's wording; Boot repair words Result its own way.
    Test-IanitorChkdskDeletesFiles       2602B: $true when the installed chkdsk is LiberNT's, which deletes damaged files;
                                         Get-IanitorChkdskDeleteWarning gives the line to show before a repair then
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

function Get-IanitorChkdskArgs([string]$Ex, [string]$Letter, [switch]$Repair, [string]$Log) {
    # cmd's argument line. Read-only: chkdsk L: as before. Repair (2601A, Erlend 10 Dec 2026): chkdsk L: /f /x as before;
    # when chkdsk answers "Unknown argument: /x" (LiberNT's chkdsk, measured 10 Dec 2026: it knows -F but not /x), cmd
    # runs it again with /f only, writes one line saying so at the top of the log, and the exit code is the second run's.
    # Windows' chkdsk never prints that line, so there nothing changes (the first run's exit code is kept).
    # cmd's own "for /f" reads the log (no findstr: one program fewer that a system might lack).
    $q = '"' + $Log + '"'
    if (-not $Repair) { return ('/s /c "' + $Ex + ' ' + $Letter + ': < nul > ' + $q + ' 2>&1"') }
    $first = $Ex + ' ' + $Letter + ': /f /x < nul > ' + $q + ' 2>&1 & set "IANE=!errorlevel!" & set "IANX="'
    # each part in brackets: without them, everything after "do" (and after the if's block) would belong to it
    $look = '(for /f "usebackq tokens=1* delims=:" %a in (' + $q + ') do @if /i "%a"=="Unknown argument" set "IANX=1")'
    $again = '(if "!IANX!"=="1" (echo Ianitor: this chkdsk does not know /x, so it was run again with /f only.> ' + $q + ' & ' + $Ex + ' ' + $Letter + ': /f < nul >> ' + $q + ' 2>&1 & set "IANE=!errorlevel!"))'
    return ('/v:on /s /c "' + $first + ' & ' + $look + ' & ' + $again + ' & exit !IANE!"')
}

function Start-IanitorChkdsk {
    param([Parameter(Mandatory)][string]$Letter, [switch]$Repair, [Parameter(Mandatory)][string]$LogDir, [string]$Exe = '')
    $Letter = $Letter.TrimEnd(':')
    $log = Join-Path $LogDir ('ianitor-chkdsk-' + $Letter + '-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt')
    $ex = 'chkdsk.exe'; if ($Exe) { $ex = '"' + $Exe + '"' }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'cmd.exe'
    $psi.Arguments = Get-IanitorChkdskArgs -Ex $ex -Letter $Letter -Repair:$Repair -Log $log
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
    # chkdsk /f names each correction on a line of its own ("Correcting error in index ...", "Deleting ...", "Fixing ...";
    # LiberNT's chkdsk: "Corrected 1 bits in the MFT bitmap", "Deleted corrupt file record segment 1B", 2602B)
    return @([regex]::Matches($Text, '(?im)^\s*(Correcting|Corrected|Fixing|Fixed|Repairing|Deleting|Deleted|Replacing|Inserting|Recovering|Recovered|Adding|Removing|Cleaning up|Truncating|Updating|Moving|Rebuilding)\b')).Count
}

function Test-IanitorChkdskDeletesFiles([string]$Exe = 'chkdsk.exe') {
    # 2602B: $true when the installed chkdsk is LiberNT's (ReactOS) "Chkdskx", which DELETES a damaged file record
    # instead of repairing it (measured 10 Dec 2026 on LiberNT amd64: "Deleted corrupt file record segment 1B", the file
    # gone afterwards). Read once from its banner ("chkdsk /?" prints "Chkdskx v1.0.1 ... ReactOS adaptation" there and
    # the normal help on Windows), hidden, at most 5 s; cached. $false when it cannot be told.
    if ($null -ne $script:IanitorChkdskDeletes) { return $script:IanitorChkdskDeletes }
    $out = ''
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $Exe; $psi.Arguments = '/?'
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $psi.RedirectStandardInput = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        try { $p.StandardInput.Close() } catch { }
        $o = $p.StandardOutput.ReadToEndAsync(); $e = $p.StandardError.ReadToEndAsync()
        if (-not $p.WaitForExit(5000)) { try { $p.Kill() } catch { } } else { $out = [string]$o.Result + [string]$e.Result }
    } catch { $out = '' }
    $script:IanitorChkdskDeletes = [bool]($out -match '(?i)Chkdskx|ReactOS adaptation')
    return $script:IanitorChkdskDeletes
}

function Get-IanitorChkdskDeleteWarning {
    # 2602B, the line shown before a repair when Test-IanitorChkdskDeletesFiles is $true (the words of card 2602)
    return 'This disk checker deletes a damaged file instead of repairing it. This cannot be undone. First copy the files you need to another disk.'
}

function Get-IanitorChkdskVerdict($C, [string]$Text, [int]$Code) {
    $L = $C.Letter + ':'
    if ($C.Stopped) { return @{ Text = ('chkdsk ' + $L + ' stopped before the end. Nothing was changed.'); Kind = 'warn'; Result = 'stopped'; Fixed = 0 } }
    if ($Text -match '(?i)made corrections to the file system') { return @{ Text = ('chkdsk ' + $L + ' found problems and fixed them.'); Kind = 'good'; Result = 'fixed'; Fixed = (Get-IanitorChkdskFixedCount $Text) } }
    if ($Text -match '(?i)found no problems') { return @{ Text = ('chkdsk ' + $L + ' no problems found.'); Kind = 'good'; Result = 'clean'; Fixed = 0 } }
    if ($Text -match '(?i)cannot lock|cannot open volume|cannot run because the volume is in use') {
        return @{ Text = ($L + ' is in use, so chkdsk cannot check it. Close the programs that use it, then try again.'); Kind = 'bad'; Result = 'inuse'; Fixed = 0 } }
    if ($Text -match '(?i)found problems|errors found|run chkdsk with the /f') {
        if ($C.Repair) { return @{ Text = ('Some errors on ' + $L + ' are still there. Copy your important files to another disk now.'); Kind = 'bad'; Result = 'left'; Fixed = (Get-IanitorChkdskFixedCount $Text) } }
        return @{ Text = ('Errors found on ' + $L + '. Repair disk... can fix them. If the disk is failing, first copy your files to another disk.'); Kind = 'bad'; Result = 'found'; Fixed = 0 }
    }
    # 2602B (Erlend 10 Dec 2026): LiberNT's chkdsk (ReactOS "Chkdskx") says other words and exits 0 even when it found
    # problems. In this order: a repair that printed correction lines ("Deleted ...", "Corrected ...") fixed them (unless
    # it still ends "Problems were found"); "Problems were found on the volume." = errors found; only then "No problems
    # were found" = clean (a repair run ends with that sentence too, after it deleted a file, so the order matters).
    $lnFound = ($Text -match '(?im)^\s*Problems were found on the volume')   # at a line start: never "No problems were found ..."
    $lnFix = Get-IanitorChkdskFixedCount $Text
    if ($C.Repair -and $lnFix -gt 0 -and -not $lnFound) {
        return @{ Text = ('chkdsk ' + $L + ' found problems and fixed them.'); Kind = 'good'; Result = 'fixed'; Fixed = $lnFix } }
    if ($lnFound) {
        if ($C.Repair) { return @{ Text = ('Some errors on ' + $L + ' are still there. Copy your important files to another disk now.'); Kind = 'bad'; Result = 'left'; Fixed = $lnFix } }
        return @{ Text = ('Errors found on ' + $L + '. Repair disk... can fix them. If the disk is failing, first copy your files to another disk.'); Kind = 'bad'; Result = 'found'; Fixed = 0 }
    }
    if ($Text -match '(?i)No problems were found') { return @{ Text = ('chkdsk ' + $L + ' no problems found.'); Kind = 'good'; Result = 'clean'; Fixed = 0 } }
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
