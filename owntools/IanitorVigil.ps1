# IanitorVigil.ps1 - the engine side of the Vigil window (ianitor-vigil.ps1): finds vigil.exe and the installed Windows
# drives, runs `vigil.exe check --target <drive> --json <file>` in the background, reads the JSON it writes and turns it
# into groups, marks and plain text. No window code here, so the tests can use it directly.
#
# Vigil is Spoke-Vigil (Erlbon/Spoke-Vigil, Apache-2.0): the one spyware engine Roda and Ianitor share. Ianitor calls it
# OFFLINE on a switched-off Windows. Vigil only reads the target; this file never writes to it either.
# vigil.exe: exit 0 nothing to look at, 1 some "Look at this", 2 some "Suspicious", 10 could not run.
# JSON: mode, target, at, exitCode, notes[], findings[{ id, area, mark (known | looksFine | lookAtThis | suspicious),
# title, reason, where, source }].
# Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1 and IanitorCommon.ps1. ASCII only.

# ---------------------------------------------------------------- vigil.exe ------------------------------------------

function Get-VgExe {
    # vigil.exe ('' = not here). In the PE: X:\Program Files\Vigil\vigil.exe (tools-manifest.json, id vigil).
    # IANITOR_VIGIL names another file (tests, or a vigil.exe built on this PC): when it is set and the file is not
    # there, the answer is '' (never a silent fall back to another copy).
    $e = [string]$env:IANITOR_VIGIL
    if ($e) { if (Test-Path -LiteralPath $e) { return $e }; return '' }
    $p = Join-Path $env:SystemDrive 'Program Files\Vigil\vigil.exe'
    if (Test-Path -LiteralPath $p) { return $p }
    return ''
}

function Get-VgArgs {
    # the command line for one Windows drive or folder; the JSON goes to a file. A path ending in \ before the closing
    # quote would escape it, so a root ('D:\', no space) goes unquoted and any other path is quoted without its last \.
    param([string]$Target, [string]$Json)
    $t = $Target
    if ($t -match '^[A-Za-z]:\\?$') { $t = $t.Substring(0, 1).ToUpperInvariant() + ':\' }
    else { $t = '"' + $t.TrimEnd('\') + '"' }
    return ('check --target ' + $t + ' --json "' + $Json + '"')
}

function Start-VgRun {
    # vigil.exe on one target, no window; returns @{ Proc; Out; Err; Json; Started } (Out and Err are tasks reading the
    # two pipes, so a full pipe never stops it). The single-file .NET program unpacks its native parts into a temp folder;
    # the PE's own temp folder is used, and no ICU is needed (invariant globalization).
    param([string]$Exe, [string]$Target, [string]$Json)
    $si = New-Object System.Diagnostics.ProcessStartInfo $Exe
    $si.Arguments = (Get-VgArgs -Target $Target -Json $Json)
    $si.UseShellExecute = $false; $si.CreateNoWindow = $true
    $si.RedirectStandardOutput = $true; $si.RedirectStandardError = $true
    $si.WorkingDirectory = (Split-Path -Parent $Exe)
    try {
        $ex = Join-Path ([System.IO.Path]::GetTempPath()) 'ianitor-vigil-dotnet'
        [void](New-Item -ItemType Directory -Force -Path $ex)
        $si.EnvironmentVariables['DOTNET_BUNDLE_EXTRACT_BASE_DIR'] = $ex
        $si.EnvironmentVariables['DOTNET_SYSTEM_GLOBALIZATION_INVARIANT'] = '1'
    } catch { }
    $p = [System.Diagnostics.Process]::Start($si)
    return @{ Proc = $p; Out = $p.StandardOutput.ReadToEndAsync(); Err = $p.StandardError.ReadToEndAsync(); Json = $Json; Started = (Get-Date) }
}

function Wait-VgRun {
    # for tests and -Probe: wait for the run to end (a timeout kills it). -> @{ Exit; Out; Err; TimedOut }
    param($Run, [int]$TimeoutSec = 300)
    $done = $Run.Proc.WaitForExit($TimeoutSec * 1000)
    if (-not $done) { try { $Run.Proc.Kill() } catch { } ; [void]$Run.Proc.WaitForExit(5000) }
    return (Get-VgRunEnd $Run $(-not $done))
}

function Get-VgRunEnd {
    param($Run, [bool]$TimedOut = $false)
    $o = ''; $e = ''
    try { $o = [string]$Run.Out.Result } catch { }
    try { $e = [string]$Run.Err.Result } catch { }
    $code = $(if ($TimedOut) { 124 } else { [int]$Run.Proc.ExitCode })
    return @{ Exit = $code; Out = $o; Err = $e; TimedOut = $TimedOut }
}

# ---------------------------------------------------------------- the result -----------------------------------------

function Read-VgResult {
    # the JSON file -> @{ Mode; Target; At; ExitCode; Notes (string[]); Findings = each @{ Id; Area; Mark; Title; Reason;
    # Where; Source } with Mark one of known | fine | look | bad }. Throws a plain-words error when the file is missing or
    # is not Vigil's JSON.
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { throw 'Vigil wrote no result file.' }
    $txt = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
    $j = $null
    try { $j = $txt | ConvertFrom-Json } catch { throw ('Vigil''s result file could not be read as JSON: ' + $_.Exception.Message) }
    if ($null -eq $j -or $null -eq $j.PSObject.Properties['findings']) { throw 'Vigil''s result file has no findings list.' }
    $f = @()
    foreach ($x in @($j.findings)) {
        if ($null -eq $x) { continue }
        $f += @{ Id = [string]$x.id; Area = [string]$x.area; Mark = (ConvertTo-VgMark ([string]$x.mark)); Title = [string]$x.title
                 Reason = [string]$x.reason; Where = [string]$x.where; Source = [string]$x.source }
    }
    $notes = @(); if ($j.PSObject.Properties['notes'] -and $null -ne $j.notes) { $notes = @(@($j.notes) | ForEach-Object { [string]$_ } | Where-Object { $_ }) }
    $code = 0; if ($j.PSObject.Properties['exitCode'] -and $null -ne $j.exitCode) { $code = [int]$j.exitCode }
    return @{ Mode = [string]$j.mode; Target = [string]$j.target; At = [string]$j.at; ExitCode = $code; Notes = $notes; Findings = $f }
}

function ConvertTo-VgMark([string]$M) {
    # Vigil's names -> the short ones the Startup doctor uses (bad / look / fine), plus known. An unknown word reads as
    # "look": never quietly fine.
    switch ($M.ToLowerInvariant()) {
        'suspicious' { 'bad' } 'lookatthis' { 'look' } 'looksfine' { 'fine' } 'known' { 'known' } default { 'look' }
    }
}

function Get-VgMarkText([string]$Mark) {
    switch ($Mark) { 'bad' { 'Suspicious' } 'look' { 'Look at this' } 'known' { 'Known' } default { 'Looks fine' } }
}

function Get-VgMarkIcon([string]$Mark) {
    # a sign beside the mark word, for readers who read English poorly: ! suspicious, ? look at this, + fine, = known
    switch ($Mark) { 'bad' { '!!' } 'look' { '?' } 'known' { '=' } default { '+' } }
}

function Get-VgGroups {
    # the findings grouped by area, "Ways into this PC" first (2509), then the others by name; inside an area the worst
    # mark first. -> array of @{ Area; Items; Bad; Look }
    param($Findings)
    $rank = @{ bad = 0; look = 1; fine = 2; known = 3 }
    $areas = @(@($Findings) | ForEach-Object { $_.Area } | Select-Object -Unique)
    $all = @()
    foreach ($a in $areas) {
        $items = @(@($Findings | Where-Object { $_.Area -eq $a }) | Sort-Object @{ E = { $rank[$_.Mark] } }, Title)
        $all += @{ Area = $a; Items = $items; Bad = @($items | Where-Object { $_.Mark -eq 'bad' }).Count; Look = @($items | Where-Object { $_.Mark -eq 'look' }).Count }
    }
    # after the ways in: the area with the most Suspicious first, then the most Look at this, then by name
    $rest = @($all | Where-Object { $_.Area -ne 'Ways into this PC' } | Sort-Object @{ E = { - $_.Bad } }, @{ E = { - $_.Look } }, Area)
    return (@($all | Where-Object { $_.Area -eq 'Ways into this PC' }) + $rest)
}

function Get-VgSummary {
    # one plain sentence about a finished run
    param($Result)
    $n = @($Result.Findings).Count
    $bad = @($Result.Findings | Where-Object { $_.Mark -eq 'bad' }).Count
    $look = @($Result.Findings | Where-Object { $_.Mark -eq 'look' }).Count
    $fine = @($Result.Findings | Where-Object { $_.Mark -eq 'fine' }).Count
    $known = @($Result.Findings | Where-Object { $_.Mark -eq 'known' }).Count
    if (-not $n) { return 'Nothing to look at. Vigil found none of the things it knows to look for.' }
    $t = ($bad.ToString() + ' Suspicious, ' + $look + ' Look at this, ' + $fine + ' Looks fine')
    if ($known) { $t += (', ' + $known + ' Known') }
    return ($t + '.')
}

function Get-VgExitText {
    # the words for vigil.exe's exit code. $Err = its error text (shown as it is, never guessed at)
    param([int]$Code, [string]$Err = '')
    switch ($Code) {
        0   { return 'Vigil finished: nothing to look at.' }
        1   { return 'Vigil finished: some things to look at.' }
        2   { return 'Vigil finished: something is marked Suspicious.' }
        10  { return ('Vigil could not run (exit code 10).' + $(if ($Err.Trim()) { ' Its message: ' + $Err.Trim() } else { ' It gave no message.' })) }
        124 { return 'Vigil did not finish in time and was stopped.' }
        default { return ('Vigil ended with exit code ' + $Code + ', which it does not use.' + $(if ($Err.Trim()) { ' Its message: ' + $Err.Trim() } else { '' })) }
    }
}

function Format-VgFinding {
    # one finding as plain text (the details box, the copied report and the saved file)
    param($F)
    $t = @(((Get-VgMarkText $F.Mark).ToUpperInvariant() + ':  ' + $F.Title))
    if ($F.Reason) { $t += ('Why:  ' + $F.Reason) }
    if ($F.Where) { $t += ('Where:  ' + $F.Where) }
    if ($F.Source) { $t += ('Source:  ' + $F.Source) }
    return ($t -join "`r`n")
}

function Format-VgReport {
    # the whole report as text, for Copy and Save report. $Run = @{ Exit; Err } of the vigil.exe run, $TargetName = what
    # the tech picked. Findings of "Ways into this PC" come first, as on the screen.
    param($Result, $Run, [string]$TargetName)
    $l = New-Object System.Collections.Generic.List[string]
    $l.Add('Ianitor - Vigil: check of Windows for spy programs and ways in from outside')
    $l.Add('Checked: ' + $TargetName)
    if ($Result) { $l.Add('Vigil says: ' + $Result.Mode + ' check of ' + $Result.Target + ' at ' + $Result.At) }
    $l.Add('When written: ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
    if ($Run) { $l.Add((Get-VgExitText ([int]$Run.Exit) ([string]$Run.Err))) }
    if ($Run -and ([string]$Run.Err).Trim()) { $l.Add('Error text from Vigil: ' + ([string]$Run.Err).Trim()) }
    $l.Add('Vigil only reads the Windows it checks. Nothing was changed.')
    if ($Result) {
        $l.Add((Get-VgSummary $Result))
        $l.Add('')
        $l.Add('What Vigil could not read:')
        if (@($Result.Notes).Count) { foreach ($n in $Result.Notes) { $l.Add('  - ' + $n) } } else { $l.Add('  (nothing: everything it needed could be read)') }
        foreach ($g in @(Get-VgGroups $Result.Findings)) {
            $l.Add(''); $l.Add('== ' + $g.Area + ' (' + @($g.Items).Count + ') ==')
            foreach ($f in $g.Items) { $l.Add((Format-VgFinding $f)); $l.Add('') }
        }
    }
    return (($l -join "`r`n") + "`r`n")
}

# ---------------------------------------------------------------- the Windows to check (as Startup doctor) -------------

function Get-VgLetters {
    $out = @()
    foreach ($d in [System.IO.DriveInfo]::GetDrives()) {
        try { if ($d.DriveType -eq 'Network' -or -not $d.IsReady) { continue } } catch { continue }
        $l = $d.Name.Substring(0, 1).ToUpperInvariant()
        if ($l -ne 'X' -and $l -ne 'A' -and $l -ne 'B') { $out += $l }
    }
    return $out
}

function Get-VgLockedDrives {
    # drives BitLocker has locked (manage-bde -status or raw -FVE-FS- fallback on LiberNT): they cannot be read until unlocked
    if (Get-Command Get-IanitorLockedDrives -ErrorAction SilentlyContinue) { return @(Get-IanitorLockedDrives) }
    $ErrorActionPreference = 'Continue'
    $exe = Join-Path $env:SystemRoot 'System32\manage-bde.exe'
    if (Test-Path -LiteralPath $exe) {
        try {
            $out = (& $exe -status 2>&1 | Out-String)
            $locked = @(); $cur = $null
            foreach ($line in ($out -split "`r?`n")) {
                $m = [regex]::Match($line, '^\s*Volume\s+([A-Za-z]):')
                if ($m.Success) { $cur = $m.Groups[1].Value; continue }
                if ($cur -and $line -match 'Lock Status:\s*Locked') { $locked += $cur; $cur = $null }
            }
            return @($locked | Select-Object -Unique)
        } catch { return @() }
    }
    $bde = Join-Path $PSScriptRoot 'ianitor-bitlocker.ps1'
    if (Test-Path -LiteralPath $bde) {
        try {
            . $bde -DefineOnly
            return @(Find-IanitorBitLockerVolumes | Where-Object { -not $_.HasClearKey } | ForEach-Object { $_.Drive } | Select-Object -Unique)
        } catch { return @() }
    }
    return @()
}

function Find-VgTargets {
    # the installed Windows drives: @{ Letter; Root; Name; Short }. -Test <dir>: that folder stands in for a Windows (the
    # tests' fake tree). The stick, X: and a W11PPI stick are never listed.
    param([string]$Test = '')
    $list = @()
    if ($Test) {
        $r = (Resolve-Path -LiteralPath $Test).Path.TrimEnd('\') + '\'
        $list += [pscustomobject]@{ Letter = 'T'; Root = $r; Name = ('Test target ' + $r); Short = 'the test target' }
        return , $list
    }
    $stick = $null; try { $stick = Find-IanitorStick } catch { }
    foreach ($l in @(Get-VgLetters)) {
        if ($stick -and ($l + ':') -eq $stick) { continue }
        $ok = $false
        try { $ok = (Test-Path ($l + ':\Windows\System32\config\SOFTWARE')) -and (Test-Path ($l + ':\Windows\System32\ntoskrnl.exe')) } catch { }
        if (-not $ok -or (Test-Path ($l + ':\w11ppi'))) { continue }
        $build = 0
        try { $build = [int](Get-Item ($l + ':\Windows\System32\ntoskrnl.exe')).VersionInfo.ProductBuildPart } catch { }
        $name = 'Windows'; if ($build -ge 22000) { $name = 'Windows 11' } elseif ($build -ge 10240) { $name = 'Windows 10' }
        $list += [pscustomobject]@{ Letter = [string]$l; Root = ($l + ':\'); Name = ($name + ' on ' + $l + ':' + $(if ($build) { ' (build ' + $build + ')' } else { '' })); Short = ('Windows on ' + $l + ':') }
    }
    return , $list
}

function Get-VgLogDir {
    param([string]$LogDir = '')
    if ($LogDir) { return $LogDir }
    # a test run never writes onto a real stick (2468): the temp folder
    $s = $null; try { if (-not (Test-IanitorOffscreen)) { $s = Find-IanitorStick } } catch { }
    if ($s) { return ($s + '\ianitorpe\logs') }
    return ([System.IO.Path]::GetTempPath())
}
