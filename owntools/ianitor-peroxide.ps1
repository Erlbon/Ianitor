<#
  ianitor-peroxide.ps1 - "PEroxide dejunker": the front-end (decision 74A, Erlend 1 Dec 2026).
  Cleans an INSTALLED, offline Windows from the IanitorPE. Nothing is deleted before a preview with sizes and a
  typed confirm.

  - Finds the installed Windows on the attached disks (never X: or the stick); BitLocker-locked drives are shown as
    locked. Users come from the target's own SOFTWARE hive (ProfileList), by SID.
  - Caches and temporary files: the PEroxide engine (64-bit Python + BleachBit 6.0.6 + our patch set, see
    peroxide.py). Space only (73A): no cookies, history, passwords or sessions; no registry changes (71B).
    "Look for junk" previews every item with its size, biggest first; "Clean the ticked items" deletes them.
  - The separate items (agreed 30 Nov), each with its own confirm:
      Windows.old and upgrade leftovers ($Windows.~BT, $Windows.~WS): the way back to the previous Windows.
      pagefile.sys, hiberfil.sys, swapfile.sys: Windows makes them again; a saved hibernation session is warned
        about; optional "turn hibernation off" in the target's SYSTEM hive.
      Crash dumps: after offering the Minidump reader.
    Ownership is taken by SID (*S-1-5-32-544, Administrators), never by name.
  - Everything is logged to <stick>\ianitorpe\logs (X:\ fallback).

  Usage:
    ianitor-peroxide.ps1                       # the window
    ianitor-peroxide.ps1 -Target D:            # start with that Windows chosen (e.g. from the shrink-blocked dialog)
    Test only: -Target <folder> (a fake Windows tree), -DryRun (nothing deleted or written: the engine previews and
    the separate items only log what they would do), -AutoPreview, -AutoRun clean,old,swap,hiboff,dumps (with
    -TestConfirm: presses those buttons in turn), -RenderPng <f>, -TestConfirm, -LogDir <dir>,
    -EngineDir <dir>, -WorkDir <dir>, -ThemeDir <dir>.

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1 + IanitorCommon.ps1. ASCII only.
#>
[CmdletBinding()]
param([string]$Target, [string]$EngineDir, [switch]$DryRun, [switch]$AutoPreview, [string[]]$AutoRun, [string]$RenderPng,
      [switch]$TestConfirm, [string]$LogDir, [string]$WorkDir, [string]$ThemeDir)

$ErrorActionPreference = 'Stop'
if (-not $ThemeDir) {
    foreach ($d in @($PSScriptRoot, 'X:\Windows\Web\Ianitor')) {
        if ($d -and (Test-Path -LiteralPath (Join-Path $d 'IanitorCommon.ps1'))) { $ThemeDir = $d; break }
    }
}
. (Join-Path $ThemeDir 'IanitorTheme.ps1')
. (Join-Path $ThemeDir 'IanitorCommon.ps1')

$Sys = Join-Path $env:SystemRoot 'System32'
$AdminsSid = '*S-1-5-32-544'

# ---------------------------------------------------------------- facts about the PC ----------------------------------

function Get-PxLocalLetters {
    # local drives only: never a network drive (Erlend's rule), never X: (this PE)
    $out = @()
    foreach ($d in [System.IO.DriveInfo]::GetDrives()) {
        try { if ($d.DriveType -eq 'Network' -or -not $d.IsReady) { continue } } catch { continue }
        $l = $d.Name.Substring(0, 1).ToUpperInvariant()
        if ($l -ne 'X' -and $l -ne 'A' -and $l -ne 'B') { $out += $l }
    }
    return $out
}

function Find-PxStick {
    # 300: the shared rule (\ianitorpe\stick.id on a builder stick, \w11ppi\stick.id on a W11PPI stick): 'E:' or $null
    return (Find-IanitorStick)
}

$PxUnloadText = 'A registry file of this Windows is still open. Do not remove the disk yet. Restart this rescue system (IanitorPE) first.'

function Get-PxLogDir {
    if ($LogDir) { return $LogDir }
    $s = Find-PxStick
    if ($s) { return "$s\ianitorpe\logs" }
    return ($env:SystemDrive + '\')   # 2611A
}

function Get-PxLockedDrives {
    # BitLocker volumes the PE cannot read yet (en-US manage-bde output, as Boot repair parses it)
    $ErrorActionPreference = 'Continue'
    $exe = Join-Path $Sys 'manage-bde.exe'
    if (-not (Test-Path $exe)) { return @() }
    try { $out = (& $exe -status 2>&1 | Out-String) } catch { return @() }
    $locked = @(); $cur = $null
    foreach ($line in ($out -split "`r?`n")) {
        $m = [regex]::Match($line, '^\s*Volume\s+([A-Za-z]):')
        if ($m.Success) { $cur = $m.Groups[1].Value; continue }
        if ($cur -and $line -match 'Lock Status:\s*Locked') { $locked += $cur; $cur = $null }
    }
    return @($locked | Select-Object -Unique)
}

function Find-PxEngine {
    # where PEroxide's engine folder is (243A: it lives on the stick, never in boot.wim): -EngineDir, the stick's data
    # partition, beside us (dev and test runs)
    $cands = @()
    if ($EngineDir) { $cands += $EngineDir }
    $s = Find-PxStick
    if ($s) { $cands += "$s\ianitorpe\peroxide\engine" }
    if ($PSScriptRoot) { $cands += (Join-Path $PSScriptRoot 'peroxide\engine') }
    foreach ($c in $cands) {
        if ((Test-Path -LiteralPath (Join-Path $c 'python.exe')) -and (Test-Path -LiteralPath (Join-Path $c 'app\peroxide.py'))) { return $c }
    }
    return $null
}

function Format-PxSize([double]$Bytes) {
    if ($Bytes -ge 1GB) { return ('{0:n1} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:n1} MB' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:n0} KB' -f ($Bytes / 1KB)) }
    return ('{0:n0} bytes' -f $Bytes)
}

function Get-PxFree([string]$Root) {
    try { $d = New-Object System.IO.DriveInfo($Root.Substring(0, 1)); return [double]$d.AvailableFreeSpace } catch { return -1 }
}

function Read-PxRegValues([string]$Key) {
    # reg.exe query of one key: returns @{ name = value }
    $ErrorActionPreference = 'Continue'
    $vals = @{}
    $out = & reg.exe query $Key 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) { return $vals }
    foreach ($ln in ($out -split "`r?`n")) {
        $m = [regex]::Match($ln, '^\s+(\S+)\s+REG_\w+\s*(.*)$')
        if ($m.Success) { $vals[$m.Groups[1].Value] = $m.Groups[2].Value.Trim() }
    }
    return $vals
}

function Read-PxHives([string]$Root) {
    # what the target's own hives say: name/edition/build (SOFTWARE), user profiles by SID (SOFTWARE ProfileList),
    # the current control set and the hibernation switches (SYSTEM). reg.exe, so no handle stays open.
    $ErrorActionPreference = 'Continue'
    $info = @{ Edition = ''; Build = 0; Display = ''; Profiles = @(); OtherDrive = @(); HiveOk = $false; ControlSet = ''
               HiberbootEnabled = $null; HibernateEnabled = $null; SystemOk = $false; UnloadFailed = $false }
    $letter = $Root.Substring(0, 2)
    # 268: Mount-IanitorHive clears a stale mount first; Dismount-IanitorHive retries and says whether it worked
    $swName = 'IanitorPX_SW'; $sw = 'HKLM\' + $swName
    $swLoaded = $false
    try { Mount-IanitorHive -Name $swName -File (Join-Path $Root 'Windows\System32\config\SOFTWARE'); $swLoaded = $true } catch { }
    if ($swLoaded) {
        try {
            $info.HiveOk = $true
            $v = Read-PxRegValues "$sw\Microsoft\Windows NT\CurrentVersion"
            if ($v['EditionID']) { $info.Edition = $v['EditionID'] }
            if ($v['CurrentBuild']) { try { $info.Build = [int]$v['CurrentBuild'] } catch { } }
            if ($v['DisplayVersion']) { $info.Display = $v['DisplayVersion'] }
            # 283: the drive letter this Windows itself had (SystemRoot = C:\WINDOWS). Only profiles on THAT drive move
            # to the letter the PE gave it; a profile on another drive (E:\Users\anna) is named, not guessed at.
            $oldLetter = 'C:'
            if ($v['SystemRoot'] -match '^([A-Za-z]:)') { $oldLetter = $matches[1].ToUpperInvariant() }
            $out = & reg.exe query "$sw\Microsoft\Windows NT\CurrentVersion\ProfileList" /s /v ProfileImagePath 2>&1 | Out-String
            $sid = $null
            foreach ($ln in ($out -split "`r?`n")) {
                $k = [regex]::Match($ln, '\\ProfileList\\(S-[0-9-]+)\s*$')
                if ($k.Success) { $sid = $k.Groups[1].Value; continue }
                $m = [regex]::Match($ln, '^\s+ProfileImagePath\s+REG_\w+\s+(.*)$')
                if ($m.Success -and $sid) {
                    # real users only: local and Microsoft accounts (S-1-5-21-...) and Entra ID (S-1-12-1-...)
                    if ($sid -match '^S-1-5-21-' -or $sid -match '^S-1-12-1-') {
                        $raw = $m.Groups[1].Value.Trim() -replace '(?i)^%SystemDrive%', $oldLetter
                        if ($raw -match '^[A-Za-z]:' -and $raw.Substring(0, 2).ToUpperInvariant() -ne $oldLetter) {
                            $info.OtherDrive += [pscustomobject]@{ Sid = $sid; Path = $raw; Name = (Split-Path $raw -Leaf) }
                        } else {
                            $p = $raw -replace '^[A-Za-z]:', $letter   # the drive letter Windows used is not the one the PE gave it
                            if ($Root.Length -gt 3) { $p = Join-Path $Root ($p.Substring(3)) }   # a test folder target
                            if (Test-Path -LiteralPath $p) { $info.Profiles += [pscustomobject]@{ Sid = $sid; Path = $p; Name = (Split-Path $p -Leaf) } }
                        }
                    }
                    $sid = $null
                }
            }
        } finally { if (-not (Dismount-IanitorHive $swName)) { $info.UnloadFailed = $true } }
    }
    if (-not $info.HiveOk) {
        # the hive could not be read (a test folder, or a damaged hive): the folders under Users, marked as not by SID
        foreach ($d in @(Get-ChildItem -LiteralPath (Join-Path $Root 'Users') -Directory -Force -ErrorAction SilentlyContinue)) {
            if (@('Public', 'Default', 'Default User', 'All Users') -contains $d.Name) { continue }
            if ($d.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { continue }
            if (-not (Test-Path -LiteralPath (Join-Path $d.FullName 'AppData'))) { continue }
            $info.Profiles += [pscustomobject]@{ Sid = ('folder:' + $d.Name); Path = $d.FullName; Name = $d.Name }
        }
    }
    $syName = 'IanitorPX_SYS'; $sy = 'HKLM\' + $syName
    $syLoaded = $false
    try { Mount-IanitorHive -Name $syName -File (Join-Path $Root 'Windows\System32\config\SYSTEM'); $syLoaded = $true } catch { }
    if ($syLoaded) {
        try {
            $sel = Read-PxRegValues "$sy\Select"
            $cur = 1
            if ($sel['Current']) { try { $cur = [Convert]::ToInt32(($sel['Current'] -replace '^0x', ''), 16) } catch { } }
            $info.ControlSet = 'ControlSet{0:000}' -f $cur
            $info.SystemOk = $true
            $pw = Read-PxRegValues "$sy\$($info.ControlSet)\Control\Power"
            if ($pw['HibernateEnabled']) { try { $info.HibernateEnabled = [Convert]::ToInt32(($pw['HibernateEnabled'] -replace '^0x', ''), 16) } catch { } }
            $sm = Read-PxRegValues "$sy\$($info.ControlSet)\Control\Session Manager\Power"
            if ($sm['HiberbootEnabled']) { try { $info.HiberbootEnabled = [Convert]::ToInt32(($sm['HiberbootEnabled'] -replace '^0x', ''), 16) } catch { } }
        } finally { if (-not (Dismount-IanitorHive $syName)) { $info.UnloadFailed = $true } }
    }
    if (-not $info.Build) {
        try { $info.Build = [int](Get-Item -LiteralPath (Join-Path $Root 'Windows\System32\ntoskrnl.exe')).VersionInfo.ProductBuildPart } catch { }
    }
    return $info
}

function Get-PxEditionName([string]$Id) {
    switch ($Id) {
        'Core' { 'Home' } 'CoreN' { 'Home N' } 'CoreSingleLanguage' { 'Home Single Language' }
        'Professional' { 'Pro' } 'ProfessionalN' { 'Pro N' } 'ProfessionalWorkstation' { 'Pro for Workstations' }
        'Education' { 'Education' } 'Enterprise' { 'Enterprise' } 'EnterpriseS' { 'Enterprise LTSC' }
        default { $Id }
    }
}

function New-PxTarget([string]$Root, [string]$Letter) {
    $h = Read-PxHives $Root
    $name = 'Windows'
    if ($h.Build -ge 22000) { $name = 'Windows 11' } elseif ($h.Build -ge 10240) { $name = 'Windows 10' }
    if ($h.Edition) { $name += ' ' + (Get-PxEditionName $h.Edition) }
    if ($h.Display) { $name += ' ' + $h.Display }
    return [pscustomobject]@{ Letter = $Letter; Root = $Root; Name = $name; Hives = $h }
}

function Find-PxInstalls {
    # every drive with \Windows\System32\config + ntoskrnl.exe, except X: (this PE) and the stick; or -Target only
    $list = @()
    if ($Target) {
        $r = $Target
        if ($r -match '^[A-Za-z]:?$') { $r = $r.Substring(0, 1) + ':\' }
        if (-not $r.EndsWith('\')) { $r += '\' }
        $l = $(if ($r.Length -eq 3) { $r.Substring(0, 1).ToUpperInvariant() } else { '' })
        if (Test-Path -LiteralPath (Join-Path $r 'Windows')) { $list += (New-PxTarget $r $l) }
        return $list
    }
    foreach ($l in @(Get-PxLocalLetters)) {
        $ok = $false
        try { $ok = (Test-Path "$($l):\Windows\System32\config") -and (Test-Path "$($l):\Windows\System32\ntoskrnl.exe") } catch { $ok = $false }
        if (-not $ok) { continue }
        if (Test-Path "$($l):\w11ppi") { continue }
        if ("$($l):" -eq (Find-PxStick)) { continue }   # the IanitorPE stick itself
        $list += (New-PxTarget "$($l):\" $l)
    }
    return $list
}

# ---------------------------------------------------------------- background work (one at a time) --------------------

# Measuring the separate items, and the slow deletes, run in a second runspace so the window stays alive.
$PxJobMeasure = {
    param($Root, $ProfilePaths)
    function Get-Size([string]$p) {
        $n = [double]0; $c = 0; $skipped = 0
        if (-not (Test-Path -LiteralPath $p)) { return @(0, 0, 0) }
        $stack = New-Object System.Collections.Stack
        $stack.Push((New-Object System.IO.DirectoryInfo $p))
        while ($stack.Count -gt 0) {
            $d = $stack.Pop()
            try {
                foreach ($i in $d.EnumerateFileSystemInfos()) {
                    if ($i.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { continue }
                    if ($i -is [System.IO.DirectoryInfo]) { $stack.Push($i) } else { $n += $i.Length; $c++ }
                }
            } catch { $skipped++ }
        }
        return @($n, $c, $skipped)
    }
    $old = @()
    foreach ($rel in @('Windows.old', '$Windows.~BT', '$Windows.~WS')) {
        $p = Join-Path $Root $rel
        if (Test-Path -LiteralPath $p) { $s = Get-Size $p; $old += [pscustomobject]@{ Path = $p; Name = $rel; Bytes = $s[0]; Files = $s[1]; Skipped = $s[2] } }
    }
    $dumps = @()
    $win = Join-Path $Root 'Windows'
    $m = Join-Path $win 'MEMORY.DMP'
    if (Test-Path -LiteralPath $m) { $dumps += [pscustomobject]@{ Path = $m; Bytes = [double](Get-Item -LiteralPath $m -Force).Length; Kind = 'Full memory dump' } }
    foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $win 'Minidump') -Filter '*.dmp' -File -Force -ErrorAction SilentlyContinue)) {
        $dumps += [pscustomobject]@{ Path = $f.FullName; Bytes = [double]$f.Length; Kind = 'Minidump' } }
    foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $win 'LiveKernelReports') -Filter '*.dmp' -File -Recurse -Force -ErrorAction SilentlyContinue)) {
        $dumps += [pscustomobject]@{ Path = $f.FullName; Bytes = [double]$f.Length; Kind = 'Live kernel report' } }
    foreach ($pp in @($ProfilePaths)) {
        foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $pp 'AppData\Local\CrashDumps') -Filter '*.dmp' -File -Force -ErrorAction SilentlyContinue)) {
            $dumps += [pscustomobject]@{ Path = $f.FullName; Bytes = [double]$f.Length; Kind = 'Program crash dump' } }
    }
    return [pscustomobject]@{ Old = $old; Dumps = $dumps }
}

# Delete folders or files the hard way: ownership to Administrators by SID, full control by SID, attributes off, delete.
$PxJobRemove = {
    param($Items, [bool]$Dry, [string]$Log)
    $ErrorActionPreference = 'Continue'
    $sys = Join-Path $env:SystemRoot 'System32'
    function Log([string]$t) { try { Add-Content -LiteralPath $Log -Value ((Get-Date).ToString('HH:mm:ss') + '  ' + $t) -Encoding ASCII } catch { } }
    function Run([string]$exe, [string[]]$a) {
        Log ('  ' + $exe + ' ' + ($a -join ' '))
        if ($Dry) { return 0 }
        # a plain process (not & exe 2>&1): the real exit code, and no PowerShell error records in the log
        $si = New-Object System.Diagnostics.ProcessStartInfo
        $si.FileName = Join-Path $sys $exe; $si.Arguments = ($a -join ' ')
        $si.UseShellExecute = $false; $si.CreateNoWindow = $true
        $si.RedirectStandardOutput = $true; $si.RedirectStandardError = $true
        try {
            $pr = [System.Diagnostics.Process]::Start($si)
            $errTask = $pr.StandardError.ReadToEndAsync()
            $o = $pr.StandardOutput.ReadToEnd(); $pr.WaitForExit(); $o += $errTask.Result
            $code = $pr.ExitCode
        } catch { $o = $_.Exception.Message; $code = -1 }
        $short = ($o -split "`r?`n" | Where-Object { $_ -match '\S' } | Select-Object -Last 3) -join ' / '
        if ($short) { Log ('    -> ' + $code + ': ' + $short) }
        return $code
    }
    $done = @()
    foreach ($p in @($Items)) {
        $isDir = Test-Path -LiteralPath $p -PathType Container
        Log ($(if ($Dry) { 'DRY RUN, would remove: ' } else { 'Removing: ' }) + $p)
        $ext = '\\?\' + $p
        if ($isDir) {
            # 264: /L acts on a junction itself, never on its target: Windows.old holds links such as
            # "Documents and Settings" -> C:\Users, and without /L the /T walk could change the live user folders
            [void](Run 'icacls.exe' @(('"' + $p + '"'), '/setowner', '*S-1-5-32-544', '/T', '/C', '/L', '/Q'))
            [void](Run 'icacls.exe' @(('"' + $p + '"'), '/grant', '*S-1-5-32-544:(OI)(CI)F', '/T', '/C', '/L', '/Q'))
            [void](Run 'attrib.exe' @('-r', '-s', '-h', ('"' + $p + '\*"'), '/S', '/D'))
            [void](Run 'cmd.exe' @('/d', '/c', 'rd', '/s', '/q', ('"' + $ext + '"')))
        } else {
            [void](Run 'attrib.exe' @('-r', '-s', '-h', ('"' + $p + '"')))
            [void](Run 'icacls.exe' @(('"' + $p + '"'), '/setowner', '*S-1-5-32-544', '/C', '/Q'))
            [void](Run 'icacls.exe' @(('"' + $p + '"'), '/grant', '*S-1-5-32-544:F', '/C', '/Q'))
            if (-not $Dry) { try { Remove-Item -LiteralPath $p -Force -ErrorAction Stop } catch { Log ('    -> ' + $_.Exception.Message) } }
        }
        $gone = -not (Test-Path -LiteralPath $p)
        if (-not $Dry) { Log ('  ' + $(if ($gone) { 'gone' } else { 'STILL THERE (see the lines above)' })) }
        $done += [pscustomobject]@{ Path = $p; Gone = ($gone -or $Dry) }
    }
    return $done
}

$script:PxJob = $null        # @{ Ps; Handle; Name; OnDone }
$script:PxProc = $null       # the engine process
$script:PxProcMode = ''
$script:PxProcDone = $null

function Start-PxJob([string]$Name, [scriptblock]$Script, [object[]]$Arguments, [scriptblock]$OnDone) {
    $ps = [powershell]::Create()
    [void]$ps.AddScript($Script.ToString())
    foreach ($a in $Arguments) { [void]$ps.AddArgument($a) }
    if ($Script -eq $PxJobRemove) { [void]$ps.AddArgument([bool]$DryRun); [void]$ps.AddArgument([string]$script:PxLog) }
    $script:PxJob = @{ Ps = $ps; Handle = $ps.BeginInvoke(); Name = $Name; OnDone = $OnDone }
    Set-PxButtons
    $script:PxTimer.Start()
}

function Format-PxArg([string]$a) {
    # one argument for the command line: quoted; a trailing backslash doubled so it does not escape the quote
    if ($a.EndsWith('\')) { $a += '\' }
    return '"' + $a + '"'
}

function Start-PxEngine([string]$Mode, [string[]]$Opts, [scriptblock]$OnDone) {
    $work = Get-PxWorkDir
    $out = Join-Path $work ('result-' + $Mode + '.json')
    foreach ($f in @($out, (Join-Path $work 'progress.jsonl'))) { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force } }
    $a = @('-I', (Format-PxArg (Join-Path $script:PxEngine 'app\peroxide.py')), 'run', '--target', (Format-PxArg $script:PxTarget.Root),
           '--mode', $Mode, '--opts', (Format-PxArg ($Opts -join ',')), '--work', (Format-PxArg $work), '--out', (Format-PxArg $out))
    foreach ($p in $script:PxTarget.Hives.Profiles) { $a += @('--profile', (Format-PxArg ($p.Sid + '=' + $p.Path))) }
    $si = New-Object System.Diagnostics.ProcessStartInfo
    $si.FileName = Join-Path $script:PxEngine 'python.exe'
    $si.Arguments = ($a -join ' ')
    $si.UseShellExecute = $false; $si.CreateNoWindow = $true
    $si.WorkingDirectory = $work
    Write-PxLog ('Engine ' + $Mode + ': ' + $si.FileName + ' ' + $si.Arguments)
    $script:PxProcMode = $Mode; $script:PxProcOut = $out; $script:PxProcDone = $OnDone
    $script:PxProc = [System.Diagnostics.Process]::Start($si)
    Set-PxButtons
    $script:PxTimer.Start()
}

function Get-PxWorkDir {
    $w = $WorkDir
    if (-not $w) { $w = Join-Path $env:TEMP 'ianitor-peroxide' }
    if (-not (Test-Path -LiteralPath $w)) { New-Item -ItemType Directory -Force -Path $w | Out-Null }
    return $w
}

function Invoke-PxTick {
    if ($script:PxProc) {
        if (-not $script:PxProc.HasExited) {
            $pf = Join-Path (Get-PxWorkDir) 'progress.jsonl'
            if (Test-Path -LiteralPath $pf) {
                try {
                    $last = @(Get-Content -LiteralPath $pf -ErrorAction Stop)[-1] | ConvertFrom-Json
                    if ($last.ev -eq 'profile') {
                        $verb = $(if ($script:PxProcMode -eq 'clean') { 'Cleaning' } else { 'Looking' })
                        Set-PxJunkStatus ($verb + '... user ' + $last.n + ' of ' + $last.of) 'dim'
                    }
                } catch { }
            }
            return
        }
        $code = $script:PxProc.ExitCode; $script:PxProc = $null
        $res = $null
        if (Test-Path -LiteralPath $script:PxProcOut) { try { $res = Get-Content -LiteralPath $script:PxProcOut -Raw | ConvertFrom-Json } catch { } }
        $cb = $script:PxProcDone; $script:PxProcDone = $null
        Set-PxButtons
        & $cb $res $code
    }
    if ($script:PxJob -and $script:PxJob.Handle.IsCompleted) {
        $j = $script:PxJob; $script:PxJob = $null
        $r = $null; $err = $null
        try { $r = $j.Ps.EndInvoke($j.Handle) } catch { $err = $_.Exception.Message }
        if ($j.Ps.Streams.Error.Count -gt 0 -and -not $err) { $err = [string]$j.Ps.Streams.Error[0] }
        $j.Ps.Dispose()
        Set-PxButtons
        & $j.OnDone $r $err
    }
    if (-not $script:PxProc -and -not $script:PxJob) { $script:PxTimer.Stop() }
}

function Stop-PxProcessTree($Proc) {
    # 275: the engine runs one child python per user profile; killing only the parent left that child working on the
    # target. The whole tree is gathered first (WMI; the PE has no taskkill.exe), then killed children first.
    $ErrorActionPreference = 'Continue'
    $ids = New-Object System.Collections.Generic.List[int]
    try { $ids.Add([int]$Proc.Id) } catch { return }
    try {
        $all = @(Get-CimInstance Win32_Process -Property ProcessId, ParentProcessId -ErrorAction Stop)
        for ($i = 0; $i -lt $ids.Count; $i++) {
            foreach ($p in $all) { if ([int]$p.ParentProcessId -eq $ids[$i] -and -not $ids.Contains([int]$p.ProcessId)) { $ids.Add([int]$p.ProcessId) } }
        }
    } catch { }
    for ($i = $ids.Count - 1; $i -ge 0; $i--) {
        try { [System.Diagnostics.Process]::GetProcessById($ids[$i]).Kill() } catch { }
    }
    Write-PxLog ('Stopped the engine: ' + $ids.Count + ' process(es) (' + ($ids -join ', ') + ')')
}

function Test-PxBusy { return ($null -ne $script:PxProc -or $null -ne $script:PxJob) }

# ---------------------------------------------------------------- log ---------------------------------------------------

$script:PxLog = $null
function Write-PxLog([string]$Text) {
    try {
        if (-not $script:PxLog) {
            $d = Get-PxLogDir
            if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
            $script:PxLog = Join-Path $d ('ianitor-peroxide-' + (Get-Date).ToString('yyyyMMdd-HHmmss') + '.txt')
            Add-Content -LiteralPath $script:PxLog -Value ('Ianitor PEroxide dejunker ' + (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + $(if ($DryRun) { '   DRY RUN: nothing is deleted' } else { '' })) -Encoding ASCII
        }
        Add-Content -LiteralPath $script:PxLog -Value ((Get-Date).ToString('HH:mm:ss') + '  ' + $Text) -Encoding ASCII
    } catch { }
}

# ---------------------------------------------------------------- the window: pieces ------------------------------------

function New-PxIcon([string]$Kind) {
    # a small amber line icon for each section (Ianitor rule: an icon beside every section's words)
    $p = New-Object System.Windows.Forms.Panel
    $p.Size = New-Object System.Drawing.Size(28, 28); $p.Tag = $Kind; $p.BackColor = $IanitorTheme.SlateRise
    $p.Add_Paint({
        param($s, $e)
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
        $pen = New-Object System.Drawing.Pen($IanitorTheme.Amber, 1.6)
        $fill = New-Object System.Drawing.SolidBrush($IanitorTheme.Amber)
        switch ([string]$s.Tag) {
            'windows' {   # a screen on a stand
                $g.DrawRectangle($pen, 3, 4, 21, 14); $g.DrawLine($pen, 13, 18, 13, 22); $g.DrawLine($pen, 8, 23, 19, 23)
                $g.FillRectangle($fill, 7, 8, 5, 3); $g.FillRectangle($fill, 14, 8, 5, 3); $g.FillRectangle($fill, 7, 12, 5, 3); $g.FillRectangle($fill, 14, 12, 5, 3)
            }
            'broom' {     # a broom
                $g.DrawLine($pen, 20, 3, 12, 15)
                $pts = [System.Drawing.Point[]]@((New-Object System.Drawing.Point(8, 13)), (New-Object System.Drawing.Point(16, 18)), (New-Object System.Drawing.Point(11, 25)), (New-Object System.Drawing.Point(3, 21)))
                $g.DrawPolygon($pen, $pts); $g.DrawLine($pen, 6, 23, 10, 17); $g.DrawLine($pen, 9, 24, 13, 18)
            }
            'old' {       # a folder with a back arrow
                $g.DrawRectangle($pen, 3, 8, 22, 15); $g.DrawLine($pen, 3, 8, 6, 5); $g.DrawLine($pen, 6, 5, 12, 5); $g.DrawLine($pen, 12, 5, 14, 8)
                $g.DrawArc($pen, 9, 11, 10, 9, 270, 270); $g.DrawLine($pen, 14, 11, 11, 9); $g.DrawLine($pen, 14, 11, 11, 14)
            }
            'swap' {      # a memory chip
                $g.DrawRectangle($pen, 6, 6, 16, 16); $g.DrawRectangle($pen, 10, 10, 8, 8)
                foreach ($x in @(9, 14, 19)) { $g.DrawLine($pen, $x, 2, $x, 6); $g.DrawLine($pen, $x, 22, $x, 26) }
            }
            'dump' {      # a warning triangle
                $pts = [System.Drawing.Point[]]@((New-Object System.Drawing.Point(14, 3)), (New-Object System.Drawing.Point(26, 24)), (New-Object System.Drawing.Point(2, 24)))
                $g.DrawPolygon($pen, $pts); $g.DrawLine($pen, 14, 10, 14, 17); $g.FillEllipse($fill, 12, 19, 4, 4)
            }
        }
        $pen.Dispose(); $fill.Dispose()
    })
    return $p
}

function New-PxRow {
    $r = New-Object System.Windows.Forms.FlowLayoutPanel
    $r.FlowDirection = 'LeftToRight'; $r.WrapContents = $true; $r.AutoSize = $true; $r.AutoSizeMode = 'GrowAndShrink'
    $r.BackColor = $IanitorTheme.SlateRise; $r.Margin = New-Object System.Windows.Forms.Padding(0, 4, 0, 2)
    return $r
}

function New-PxButton([string]$Text, [scriptblock]$OnClick, [switch]$Primary) {
    $b = New-IanitorButton -Text $Text -Width 10 -Height 30
    $b.AutoSize = $true; $b.AutoSizeMode = 'GrowOnly'; $b.MinimumSize = New-Object System.Drawing.Size(110, 30)
    $b.Margin = New-Object System.Windows.Forms.Padding(0, 2, 8, 4)
    if ($Primary) { $b.FlatAppearance.BorderColor = $IanitorTheme.Amber; $b.ForeColor = $IanitorTheme.Amber; $b.Font = $IanitorTheme.UiFontBold }
    $b.Add_Click($OnClick)
    return $b
}

function New-PxText([string]$Text, [switch]$Dim) {
    $l = New-IanitorLabel -Text $Text -Dim:$Dim
    $l.Margin = New-Object System.Windows.Forms.Padding(0, 2, 0, 2)
    $script:PxWrapLabels += $l
    return $l
}

function New-PxSection([string]$Kind, [string]$Title) {
    $card = New-IanitorCard -Width 800 -Height 60
    $card.AutoSize = $true; $card.AutoSizeMode = 'GrowAndShrink'
    $card.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 12)
    $icon = New-PxIcon $Kind
    $icon.Location = New-Object System.Drawing.Point(14, 10)
    $flow = New-Object System.Windows.Forms.FlowLayoutPanel
    $flow.FlowDirection = 'TopDown'; $flow.WrapContents = $false; $flow.AutoSize = $true; $flow.AutoSizeMode = 'GrowAndShrink'
    $flow.BackColor = $IanitorTheme.SlateRise; $flow.Location = New-Object System.Drawing.Point(52, 8)
    $head = New-IanitorLabel -Text $Title -Heading
    $head.Margin = New-Object System.Windows.Forms.Padding(0, 4, 0, 4)
    $flow.Controls.Add($head)
    $card.Controls.Add($icon); $card.Controls.Add($flow)
    $script:PxCards += $card
    return @{ Card = $card; Flow = $flow }
}

function Set-PxLabel($Label, [string]$Text, [string]$Kind) {
    $Label.Text = $Text
    $Label.Visible = [bool]$Text   # an empty line takes no room (VM 2 Dec 07:23: a blank line under "Deleted.")
    $Label.ForeColor = switch ($Kind) { 'good' { $IanitorTheme.Good } 'bad' { $IanitorTheme.Bad } 'warn' { $IanitorTheme.Warn } 'dim' { $IanitorTheme.TextDim } default { $IanitorTheme.Text } }
}

# ---------------------------------------------------------------- dialogs (as Windows repair) ---------------------------

function Get-PxLabelHeight($Label, [int]$Width) { return $Label.GetPreferredSize((New-Object System.Drawing.Size($Width, 0))).Height }

function Show-PxPrompt([string]$Title, [string[]]$Lines, [string]$OkText) {
    $dlg = New-Object System.Windows.Forms.Form; Set-IanitorOffscreen $dlg   # tests: never on screen
    $dlg.Text = $Title; $dlg.FormBorderStyle = 'FixedDialog'; $dlg.StartPosition = 'CenterParent'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.BackColor = $IanitorTheme.Slate; $dlg.ForeColor = $IanitorTheme.Text; $dlg.Font = $IanitorTheme.UiFont; Set-IanitorIcon $dlg
    $y = 14
    foreach ($ln in $Lines) {
        $l = New-IanitorLabel -Text $ln; $l.MaximumSize = New-Object System.Drawing.Size(508, 0)
        $l.Location = New-Object System.Drawing.Point(16, $y); $dlg.Controls.Add($l); $y += (Get-PxLabelHeight $l 508) + 8
    }
    $tb = New-Object System.Windows.Forms.TextBox
    $tb.BackColor = $IanitorTheme.SlateRise; $tb.ForeColor = $IanitorTheme.Text; $tb.BorderStyle = 'FixedSingle'
    $tb.Location = New-Object System.Drawing.Point(16, ($y + 2)); $tb.Size = New-Object System.Drawing.Size(508, 24)
    $dlg.Controls.Add($tb); $y += 40
    $ok = New-IanitorButton -Text $OkText -Width 130 -Height 30; $ok.Location = New-Object System.Drawing.Point(394, $y)
    $cancel = New-IanitorButton -Text 'Cancel' -Width 90 -Height 30; $cancel.Location = New-Object System.Drawing.Point(294, $y)
    $ok.DialogResult = 'OK'; $cancel.DialogResult = 'Cancel'
    $dlg.Controls.Add($ok); $dlg.Controls.Add($cancel); $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    $dlg.ClientSize = New-Object System.Drawing.Size(540, ($y + 44))
    $r = $dlg.ShowDialog($form)
    $text = $tb.Text.Trim(); $dlg.Dispose()
    if ($r -ne 'OK') { return $null }
    return $text
}

function Confirm-PxType([string]$Title, [string[]]$Lines, [string]$OkText) {
    $want = $(if ($script:PxTarget.Letter) { $script:PxTarget.Letter } else { 'YES' })
    if ($TestConfirm) { Write-PxLog ('Confirm (test, answered yes): ' + $Title); return $true }
    $t = Show-PxPrompt $Title ($Lines + @('Type "' + $want + '" to confirm.')) $OkText
    $ok = ($null -ne $t -and $t.TrimEnd(':').ToUpperInvariant() -eq $want.ToUpperInvariant())
    Write-PxLog ('Confirm "' + $Title + '": ' + $(if ($ok) { 'yes' } else { 'no' }))
    return $ok
}

# ---------------------------------------------------------------- state ---------------------------------------------------

$script:PxTargets = @()
$script:PxTarget = $null
$script:PxEngine = Find-PxEngine
$script:PxOptMeta = @{}       # option id -> @{ group; default; note }
$script:PxPreview = $null     # the last preview result
$script:PxMeasure = $null     # the separate items found
$script:PxReaderOpened = $false
$script:PxWrapLabels = @()
$script:PxCards = @()
$script:PxRowChecks = @()
$script:PxTip = New-Object System.Windows.Forms.ToolTip
$script:PxTip.AutoPopDelay = 30000   # the default 5 s is too short to read five paths

if ($script:PxEngine) {
    try {
        # Continue: under Stop, one warning on BleachBit's stderr would throw and leave the window without any item
        $j = & { $ErrorActionPreference = 'Continue'; & (Join-Path $script:PxEngine 'python.exe') -I (Join-Path $script:PxEngine 'app\peroxide.py') list 2>$null } | Out-String | ConvertFrom-Json
        foreach ($o in @($j)) { $script:PxOptMeta[$o.id] = $o }
    } catch { }
}

# ---------------------------------------------------------------- the window ------------------------------------------

$form = New-IanitorForm -Title 'Ianitor - PEroxide dejunker' -Width 900 -Height 760
$form.MinimumSize = New-Object System.Drawing.Size(720, 560)
$page = New-IanitorScrollPage $form
$root = $page.Root

$head = New-IanitorHeader -Text 'PEroxide dejunker'
$head.Location = New-Object System.Drawing.Point(22, 14); $root.Controls.Add($head)
# 319: what to press first, in one short bold line; the paragraph follows, dim
$script:PxSteps = New-IanitorLabel -Text '1. Pick the Windows.  2. Press Look for junk.' -Heading
$script:PxSteps.Location = New-Object System.Drawing.Point(24, 50); $root.Controls.Add($script:PxSteps)
$script:PxIntro = New-IanitorLabel -Text ('Frees space on an installed Windows that is not running: caches, temporary files, update downloads, ' +
    'Windows.old, the page and hibernation files, crash dumps. Every part shows what it found and its size first; nothing ' +
    'is deleted until you confirm. Cookies, history, passwords and documents are never touched.') -Dim
$script:PxIntro.Location = New-Object System.Drawing.Point(24, 50); $root.Controls.Add($script:PxIntro)
if ($DryRun) {
    $script:PxDry = New-IanitorLabel -Text 'DRY RUN: nothing is deleted or written; the log says what would be done.' -Heading
    $script:PxDry.ForeColor = $IanitorTheme.Amber; $root.Controls.Add($script:PxDry)
}

$script:PxList = New-IanitorCardList -Y 100
$root.Controls.Add($script:PxList)

# 1. which Windows
$s1 = New-PxSection 'windows' 'Windows to clean'
$script:PxWhere = New-PxText 'Looking for installed Windows...' -Dim
$script:PxTargetRow = New-PxRow
$script:PxUsers = New-PxText '' -Dim
$script:PxOtherUsers = New-PxText '' -Dim     # 283: profiles on another drive, not cleaned
$script:PxHiveWarn = New-PxText '' -Dim       # 268: a hive that could not be closed
$script:PxBanner = $null                      # 310: the saved-session banner of the chosen Windows
foreach ($c in @($script:PxWhere, $script:PxTargetRow, $script:PxUsers, $script:PxOtherUsers, $script:PxHiveWarn)) { $s1.Flow.Controls.Add($c) }
foreach ($c in @($script:PxOtherUsers, $script:PxHiveWarn)) { $c.Visible = $false }

# 2. caches and temporary files (the engine)
$s2 = New-PxSection 'broom' 'Caches and temporary files'
$script:PxJunkInfo = New-PxText ('Browser and program caches, temporary files of Windows and of each user, old logs, the Windows Update ' +
    'download cache and shader caches. Windows and the programs make again what they need. The Recycle Bin is listed too, but not ticked: it holds files people deleted. Point at an item to see some of its files.') -Dim
$script:PxJunkRow = New-PxRow
$btnLook = New-PxButton '&Look for junk (no changes)' { Start-PxPreview } -Primary
$btnClean = New-PxButton '&Clean the ticked items...' { Start-PxClean }
$btnAll = New-PxButton 'Tick all' { Set-PxAllTicks $true }
$btnNone = New-PxButton 'Untick all' { Set-PxAllTicks $false }
foreach ($b in @($btnLook, $btnClean, $btnAll, $btnNone)) { $script:PxJunkRow.Controls.Add($b) }
$script:PxJunkStatus = New-PxText '' -Dim
$script:PxJunkItems = New-Object System.Windows.Forms.FlowLayoutPanel
$script:PxJunkItems.FlowDirection = 'TopDown'; $script:PxJunkItems.WrapContents = $false; $script:PxJunkItems.AutoSize = $true
$script:PxJunkItems.AutoSizeMode = 'GrowAndShrink'; $script:PxJunkItems.BackColor = $IanitorTheme.SlateRise
$script:PxJunkSkipped = New-PxText '' -Dim
foreach ($c in @($script:PxJunkInfo, $script:PxJunkRow, $script:PxJunkStatus, $script:PxJunkItems, $script:PxJunkSkipped)) { $s2.Flow.Controls.Add($c) }

# 3. Windows.old
$s3 = New-PxSection 'old' 'Windows.old (the previous Windows)'
$script:PxOldText = New-PxText 'Measuring...' -Dim
$script:PxOldNote = New-PxText ('Windows.old is the way back to the Windows you had before the last big update (Settings, ' +
    'Recovery, Go back). Windows usually deletes it by itself after some days. Remove it only if you will not go back.') -Dim
$script:PxOldRow = New-PxRow
$btnOld = New-PxButton 'Remove Windows.old...' { Start-PxRemoveOld }
$script:PxOldRow.Controls.Add($btnOld)
foreach ($c in @($script:PxOldText, $script:PxOldNote, $script:PxOldRow)) { $s3.Flow.Controls.Add($c) }

# 4. page file, hibernation file, swap file
$s4 = New-PxSection 'swap' 'Page file, hibernation file, swap file'
$script:PxSwapText = New-PxText '' -Dim
$script:PxHiberText = New-PxText '' -Dim
$script:PxSwapNote = New-PxText ('Windows makes these files again when it starts, so deleting them frees the space only until the next ' +
    'start. That is enough to shrink the partition or to get Windows past a full disk. Restore points are not touched.') -Dim
$script:PxSwapRow = New-PxRow
$btnSwap = New-PxButton 'Delete these files...' { Start-PxRemoveSwap }
$btnHibOff = New-PxButton 'Turn hibernation off...' { Start-PxHibernationOff }
foreach ($b in @($btnSwap, $btnHibOff)) { $script:PxSwapRow.Controls.Add($b) }
foreach ($c in @($script:PxSwapText, $script:PxHiberText, $script:PxSwapNote, $script:PxSwapRow)) { $s4.Flow.Controls.Add($c) }

# 5. crash dumps
$s5 = New-PxSection 'dump' 'Crash dumps'
$script:PxDumpText = New-PxText 'Measuring...' -Dim
$script:PxDumpNote = New-PxText ('A crash dump tells why Windows or a program crashed. Read them with the Minidump reader before you delete them.') -Dim
$script:PxDumpRow = New-PxRow
$btnReader = New-PxButton 'Open the &Minidump reader' { Open-PxReader }
$btnDumps = New-PxButton 'Delete crash dumps...' { Start-PxRemoveDumps }
foreach ($b in @($btnReader, $btnDumps)) { $script:PxDumpRow.Controls.Add($b) }
foreach ($c in @($script:PxDumpText, $script:PxDumpNote, $script:PxDumpRow)) { $s5.Flow.Controls.Add($c) }

foreach ($s in @($s1, $s2, $s3, $s4, $s5)) { $script:PxList.Controls.Add($s.Card) }

$w2Credit = ''
if (@($script:PxOptMeta.Keys | Where-Object { $_ -like 'winapp2_*' }).Count) { $w2Credit = 'Community rules: Winapp2 (CC BY-SA 4.0, github.com/MoscaDotTo/Winapp2); Tick all does not tick them. ' }
$btnClose = Add-IanitorPageFoot -Page $page -Form $form -Credit ('PEroxide: a 64-bit offline fork of BleachBit 6.0.6 (GPL-3.0-or-later, (c) Andrew Ziem), with ' +
    'Ianitor''s patch set; source and licence on the stick in \ianitorpe\peroxide. ' + $w2Credit + 'Shut Windows down fully first and unlock BitLocker. ' +
    'Log: ' + (Get-PxLogDir))
$btnLog = New-IanitorButton -Text 'Open the log' -Width 120 -Height 30
$btnLog.Add_Click({ Open-PxLog }); $page.Foot.Controls.Add($btnLog)
$script:PxPlaceLog = { $btnLog.Location = New-Object System.Drawing.Point(($page.Foot.ClientSize.Width - 266), ($page.Foot.ClientSize.Height - 42)) }
$page.Foot.Add_Resize($script:PxPlaceLog)

function Update-PxLayout {
    $w = $root.ClientSize.Width
    $cw = [Math]::Max(560, $w - 46)
    $script:PxIntro.MaximumSize = New-Object System.Drawing.Size(($cw - 10), 0)
    if ($script:PxBanner) { $script:PxBanner.MaximumSize = New-Object System.Drawing.Size(($cw - 80), 0) }
    # Locations count from the visible top: add the scroll offset (as Virus scan and Startup doctor do), or a re-layout
    # while scrolled pushes the list down and leaves a blank gap above it (VM 2 Dec 06:53)
    $y = 50 + $root.AutoScrollPosition.Y
    $script:PxSteps.Location = New-Object System.Drawing.Point(24, $y); $y += $script:PxSteps.Height + 4
    $script:PxIntro.Location = New-Object System.Drawing.Point(24, $y)
    $y += $script:PxIntro.Height + 10
    if ($script:PxDry) { $script:PxDry.Location = New-Object System.Drawing.Point(24, $y); $y += $script:PxDry.Height + 8 }
    $script:PxList.Location = New-Object System.Drawing.Point(18, $y)
    foreach ($c in $script:PxCards) { $c.MinimumSize = New-Object System.Drawing.Size($cw, 0); $c.MaximumSize = New-Object System.Drawing.Size($cw, 0) }
    $inner = $cw - 80
    foreach ($l in $script:PxWrapLabels) { $l.MaximumSize = New-Object System.Drawing.Size($inner, 0) }
    foreach ($r in @($script:PxTargetRow, $script:PxJunkRow, $script:PxOldRow, $script:PxSwapRow, $script:PxDumpRow)) { $r.MaximumSize = New-Object System.Drawing.Size($inner, 0) }
    foreach ($row in $script:PxJunkItems.Controls) { Set-PxItemWidth $row $inner }
    & $script:PxPlaceLog
}

# ---------------------------------------------------------------- choosing the Windows -----------------------------------

function Find-PxTargetsUi {
    $script:PxTargetRow.Controls.Clear()
    $script:PxTargets = @(Find-PxInstalls)
    $locked = @()
    if (-not $Target) { $locked = @(Get-PxLockedDrives) }
    foreach ($t in $script:PxTargets) {
        $label = $(if ($t.Letter) { $t.Name + ' on ' + $t.Letter + ':' } else { $t.Name + ' in ' + $t.Root })
        $b = New-PxButton $label { param($s, $e) Set-PxTarget (@($script:PxTargets | Where-Object { $_.Root -eq $s.Tag })[0]) }
        $b.Tag = $t.Root; $script:PxTargetRow.Controls.Add($b)
    }
    foreach ($l in $locked) {
        $b = New-PxButton ($l + ': locked (BitLocker)') { }
        $b.Enabled = $false; $script:PxTargetRow.Controls.Add($b)
    }
    if ($script:PxTargets.Count -eq 0) {
        $msg = 'No installed Windows found on the disks.'
        if ($locked.Count -gt 0) { $msg += ' ' + $(if ($locked.Count -eq 1) { '1 drive is' } else { [string]$locked.Count + ' drives are' }) + ' locked by BitLocker. Unlock ' + $(if ($locked.Count -eq 1) { 'it' } else { 'them' }) + ' first: open Unlock BitLocker in the IanitorPE menu. Then close and open this tool.' }
        Set-PxLabel $script:PxWhere $msg 'warn'
    } elseif ($script:PxTargets.Count -eq 1) {
        Set-PxTarget $script:PxTargets[0]
    } else {
        Set-PxLabel $script:PxWhere 'More than one Windows found: choose the one to clean.' 'warn'
    }
    Set-PxButtons; Update-PxLayout
}

function Set-PxTarget($t) {
    if (Test-PxBusy) { return }
    $script:PxTarget = $t
    $script:PxPreview = $null; $script:PxMeasure = $null
    Clear-PxItems
    $free = Get-PxFree $t.Root
    $txt = 'Cleaning: ' + $t.Name + $(if ($t.Hives.Build) { ', build ' + $t.Hives.Build } else { '' }) + $(if ($t.Letter) { ', on ' + $t.Letter + ':' } else { ', in ' + $t.Root })
    if ($free -ge 0) { $txt += '  -  free now: ' + (Format-PxSize $free) }
    Set-PxLabel $script:PxWhere $txt 'normal'
    foreach ($c in $script:PxTargetRow.Controls) { if ($c.Tag) { $c.ForeColor = $(if ($c.Tag -eq $t.Root) { $IanitorTheme.Amber } else { $IanitorTheme.Text }) } }
    $names = @($t.Hives.Profiles | ForEach-Object { $_.Name })
    if ($names.Count -eq 0) { Set-PxLabel $script:PxUsers 'No user profiles found: only the Windows-wide items are cleaned.' 'warn' }
    elseif ($t.Hives.HiveOk) { Set-PxLabel $script:PxUsers ('Users (from this Windows'' own list): ' + ($names -join ', ')) 'dim' }
    else { Set-PxLabel $script:PxUsers ('Users (from the Users folder; this Windows'' own list could not be read): ' + ($names -join ', ')) 'warn' }
    $other = @($t.Hives.OtherDrive)
    if ($other.Count -gt 0) {
        Set-PxLabel $script:PxOtherUsers ('Profile on another drive, not cleaned: ' + (@($other | ForEach-Object { $_.Name + ' (' + $_.Path + ')' }) -join ', ')) 'warn'
    } else { Set-PxLabel $script:PxOtherUsers '' 'dim' }
    if ($t.Hives.UnloadFailed) { Set-PxLabel $script:PxHiveWarn $PxUnloadText 'bad'; Write-PxLog ('Hive unload failed: ' + $PxUnloadText) }
    else { Set-PxLabel $script:PxHiveWarn '' 'dim' }
    Update-PxBanner
    Write-PxLog ('Target: ' + $txt)
    foreach ($p in $t.Hives.Profiles) { Write-PxLog ('  profile ' + $p.Sid + ' = ' + $p.Path) }
    foreach ($p in $other) { Write-PxLog ('  profile on another drive, not cleaned: ' + $p.Sid + ' = ' + $p.Path) }
    if (-not $script:PxEngine) { Set-PxJunkStatus 'The cleaning program is not on this stick (\ianitorpe\peroxide). Put in the stick that has it, then open this window again. Windows.old, page files and crash dumps still work.' 'bad' }
    else { Set-PxJunkStatus 'Press "Look for junk" to see what can go and how big it is.' 'dim' }
    Update-PxSwap
    Start-PxMeasure
    Set-PxButtons; Update-PxLayout
}

function Update-PxBanner {
    # 310: the red saved-session banner of the chosen Windows, under "Cleaning: ..." (gone once the session is gone)
    if ($script:PxBanner) { $s1.Flow.Controls.Remove($script:PxBanner); $script:PxBanner.Dispose(); $script:PxBanner = $null }
    if (-not $script:PxTarget) { return }
    $b = New-IanitorSavedSessionBanner -Root $script:PxTarget.Root -Width 700
    if (-not $b) { return }
    $b.Margin = New-Object System.Windows.Forms.Padding(0, 4, 0, 4)
    $script:PxBanner = $b
    $s1.Flow.Controls.Add($b); $s1.Flow.Controls.SetChildIndex($b, 3)   # 0 heading, 1 "Cleaning: ...", 2 the Windows buttons
}

function Test-PxSessionOk {
    # 310: before the first write to this Windows: a saved session (Fast startup / Hibernate) is discarded first, or
    # nothing is written. The shared Confirm-IanitorSavedSession asks once per Windows per run.
    $root = $script:PxTarget.Root
    $s = Get-IanitorSavedSession $root
    if ($s.State -ne 'session' -and $s.State -ne 'unknown') { return $true }
    if ($DryRun) { Write-PxLog 'DRY RUN: would ask to discard the saved Windows session first'; return $true }
    if ($TestConfirm) { Write-PxLog 'Saved session (test, answered go on; hiberfil.sys kept)'; return $true }
    $ok = Confirm-IanitorSavedSession -Root $root -Owner $form
    Write-PxLog ('Saved session: ' + $(if ($ok) { 'discarded, going on' } else { 'kept, nothing done' }))
    Update-PxBanner; Update-PxSwap; Set-PxButtons; Update-PxLayout
    return $ok
}

function Set-PxButtons {
    $busy = Test-PxBusy
    $has = ($null -ne $script:PxTarget)
    foreach ($c in $script:PxTargetRow.Controls) { if ($c.Tag) { $c.Enabled = -not $busy } }
    $btnLook.Enabled = ($has -and -not $busy -and $null -ne $script:PxEngine)
    $ticked = @($script:PxRowChecks | Where-Object { $_.Checked }).Count
    $btnClean.Enabled = ($has -and -not $busy -and $null -ne $script:PxPreview -and $ticked -gt 0)
    $btnAll.Enabled = ($script:PxRowChecks.Count -gt 0 -and -not $busy); $btnNone.Enabled = $btnAll.Enabled
    $m = $script:PxMeasure
    $btnOld.Enabled = ($has -and -not $busy -and $null -ne $m -and @($m.Old).Count -gt 0)
    $btnSwap.Enabled = ($has -and -not $busy -and @(Get-PxSwapFiles).Count -gt 0)
    # greyed when both are off already (VM 2 Dec 07:22: it could be pressed with "Hibernation is off" beside it)
    $hibAlreadyOff = ($has -and $script:PxTarget.Hives.HibernateEnabled -eq 0 -and $script:PxTarget.Hives.HiberbootEnabled -eq 0)
    $btnHibOff.Enabled = ($has -and -not $busy -and $script:PxTarget.Hives.SystemOk -and -not $hibAlreadyOff)
    $btnDumps.Enabled = ($has -and -not $busy -and $null -ne $m -and @($m.Dumps).Count -gt 0)
    $btnReader.Enabled = $has
    $btnLog.Enabled = ($null -ne $script:PxLog)
}

# ---------------------------------------------------------------- caches and temporary files ---------------------------

function Set-PxJunkStatus([string]$Text, [string]$Kind) { Set-PxLabel $script:PxJunkStatus $Text $Kind; Update-PxLayout }

function Clear-PxItems {
    $script:PxJunkItems.Controls.Clear(); $script:PxRowChecks = @(); $script:PxTip.RemoveAll()
    Set-PxLabel $script:PxJunkSkipped '' 'dim'
}

function Set-PxItemWidth($Row, [int]$W) {
    $Row.Width = $W
    $Row.Controls[1].Location = New-Object System.Drawing.Point(($W - 110), 4)
    $Row.Controls[0].Width = $W - 120
}

function Get-PxOptText([string]$Id) {
    $m = $script:PxOptMeta[$Id]
    if ($m) { return $m.note }
    return $Id
}

function Get-PxFailedUsers($Res) {
    # 283: the users whose engine child stopped with an error (older engines: none listed)
    if (-not $Res -or -not ($Res.PSObject.Properties.Name -contains 'failed_users')) { return @() }
    return @($Res.failed_users | Where-Object { $_ })
}

function Get-PxSkippedLocked($Res) {
    # 2441: the paths of files that were in use and left alone (older engines: none listed)
    if (-not $Res -or -not ($Res.PSObject.Properties.Name -contains 'skipped_locked')) { return @() }
    return @($Res.skipped_locked | Where-Object { $_ })
}

function Get-PxFailedUserText($Res, [string]$Verb) {
    # "1 user could not be read (anna): see the log." or ''
    $f = @(Get-PxFailedUsers $Res)
    if ($f.Count -eq 0) { return '' }
    $names = @($f | ForEach-Object {
        $sid = $_.sid; $p = @($script:PxTarget.Hives.Profiles | Where-Object { $_.Sid -eq $sid })[0]
        $(if ($p) { $p.Name } elseif ($_.path) { Split-Path $_.path -Leaf } else { $sid }) })
    return ($f.Count.ToString() + $(if ($f.Count -eq 1) { ' user' } else { ' users' }) + ' could not be ' + $Verb + ' (' + ($names -join ', ') + '): see the log.')
}

function Update-PxTicked {
    $sum = [double]0; $n = 0
    foreach ($cb in $script:PxRowChecks) { if ($cb.Checked) { $sum += [double]$cb.Tag.Bytes; $n++ } }
    if ($script:PxPreview) {
        $tot = [double]$script:PxPreview.total_bytes
        $fail = Get-PxFailedUserText $script:PxPreview 'read'
        Set-PxJunkStatus ('Found ' + (Format-PxSize $tot) + ' in ' + $script:PxRowChecks.Count + $(if ($script:PxRowChecks.Count -eq 1) { ' item' } else { ' items' }) + '. Ticked: ' + (Format-PxSize $sum) +
            ' in ' + $n + $(if ($n -eq 1) { ' item' } else { ' items' }) + '. Nothing is deleted yet.' + $(if ($fail) { ' ' + $fail } else { '' })) $(if ($fail) { 'warn' } else { 'good' })
    }
    Set-PxButtons
}

function Set-PxAllTicks([bool]$On) {
    # the community rules are third-party and not checked one by one: each is ticked by hand
    foreach ($cb in $script:PxRowChecks) { if (-not $On -or $cb.Tag.Id -notlike 'winapp2_*') { $cb.Checked = $On } }
    Update-PxTicked
}

function Show-PxItems($Res) {
    Clear-PxItems
    $items = @()
    foreach ($prop in $Res.options.PSObject.Properties) {
        $v = $prop.Value
        if ([double]$v.bytes -le 0 -and [int]$v.files -le 0) { continue }
        $items += [pscustomobject]@{ Id = $prop.Name; Bytes = [double]$v.bytes; Files = [int]$v.files; Sample = @($v.sample) }
    }
    $inner = [Math]::Max(480, $script:PxCards[0].Width - 80)
    foreach ($it in @($items | Sort-Object Bytes -Descending)) {
        $row = New-Object System.Windows.Forms.Panel
        $row.Height = 28; $row.BackColor = $IanitorTheme.SlateRise; $row.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 0)
        $cb = New-Object System.Windows.Forms.CheckBox
        $cb.Text = (Get-PxOptText $it.Id) + '  (' + $it.Files + $(if ($it.Files -eq 1) { ' item)' } else { ' items)' }); $cb.UseMnemonic = $false
        $cb.ForeColor = $IanitorTheme.Text; $cb.BackColor = $IanitorTheme.SlateRise; $cb.FlatStyle = 'Flat'; $cb.AutoEllipsis = $true
        $cb.Location = New-Object System.Drawing.Point(0, 2); $cb.Height = 24; $cb.Tag = $it
        $meta = $script:PxOptMeta[$it.Id]
        $cb.Checked = $(if ($meta) { [bool]$meta.default } else { $false })
        $cb.Add_CheckedChanged({ Update-PxTicked })
        if ($it.Sample.Count) { $script:PxTip.SetToolTip($cb, ((@('For example:') + $it.Sample) -join "`r`n")) }
        $sz = New-IanitorLabel -Text (Format-PxSize $it.Bytes); $sz.ForeColor = $IanitorTheme.Gold
        $row.Controls.Add($cb); $row.Controls.Add($sz)
        Set-PxItemWidth $row $inner
        $script:PxJunkItems.Controls.Add($row); $script:PxRowChecks += $cb
        Write-PxLog ('  ' + (Format-PxSize $it.Bytes).PadLeft(10) + '  ' + $it.Id + '  (' + $it.Files + ' items) e.g. ' + ($it.Sample | Select-Object -First 1))
    }
    $nb = 0; foreach ($p in $Res.blocked.PSObject.Properties) { $nb += @($p.Value).Count; foreach ($x in @($p.Value)) { Write-PxLog ('  skipped on purpose: ' + $p.Name + ': ' + $x) } }
    if ($nb -gt 0) {
        Set-PxLabel $script:PxJunkSkipped ('Skipped for safety: ' + $nb + $(if ($nb -eq 1) { ' cleaning step' } else { ' cleaning steps' }) + ' that could only change this rescue system, not the ' +
            'Windows you picked. The log lists ' + $(if ($nb -eq 1) { 'it' } else { 'them' }) + '.') 'dim'
    }
}

function Get-PxAllowedIds { return @($script:PxOptMeta.Keys) }

function Start-PxPreview {
    if (-not $script:PxTarget -or -not $script:PxEngine) { return }
    Clear-PxItems; $script:PxPreview = $null
    Set-PxJunkStatus 'Looking... (a few seconds to a few minutes, by the size of the caches)' 'dim'
    Write-PxLog 'Look for junk (preview)'
    Start-PxEngine 'preview' (Get-PxAllowedIds) {
        param($res, $code)
        if (-not $res) { Set-PxJunkStatus ('Cleaning stopped with an error (code ' + $code + '). Open the log for details.') 'bad'; Write-PxLog ('Preview failed, exit ' + $code); return }
        $script:PxPreview = $res
        Write-PxLog ('Preview: ' + (Format-PxSize ([double]$res.total_bytes)) + ' in ' + $res.seconds + ' s, errors ' + $res.errors)
        foreach ($f in @(Get-PxFailedUsers $res)) { Write-PxLog ('  user ' + $f.sid + ' (' + $f.path + ') could not be read: exit ' + $f.code + ', see ' + (Join-Path (Get-PxWorkDir) $f.log)) }
        Show-PxItems $res
        if ($script:PxRowChecks.Count -eq 0) {
            $fail = Get-PxFailedUserText $res 'read'
            if ($fail) { Set-PxJunkStatus ('Nothing to clean found. ' + $fail) 'warn' } else { Set-PxJunkStatus 'Nothing to clean here.' 'good' }
        } else { Update-PxTicked }
        Update-PxLayout
    }
}

function Start-PxClean {
    $ids = @($script:PxRowChecks | Where-Object { $_.Checked } | ForEach-Object { $_.Tag.Id })
    if ($ids.Count -eq 0) { return }
    $sum = [double]0; foreach ($cb in $script:PxRowChecks) { if ($cb.Checked) { $sum += [double]$cb.Tag.Bytes } }
    $where = $(if ($script:PxTarget.Letter) { $script:PxTarget.Letter + ':' } else { $script:PxTarget.Root })
    if (-not (Confirm-PxType 'Clean caches and temporary files' @(('Delete ' + (Format-PxSize $sum) + ' in ' + $ids.Count + $(if ($ids.Count -eq 1) { ' ticked item' } else { ' ticked items' }) + ' on ' + $where + '?'),
        'They cannot be brought back. Programs and Windows make again what they need.') 'Clean')) { return }
    if (-not (Test-PxSessionOk)) { Set-PxJunkStatus 'Cancelled. This Windows still has a saved session (Fast startup or hibernation), so nothing was deleted.' 'warn'; return }
    $script:PxFree0 = Get-PxFree $script:PxTarget.Root
    $mode = $(if ($DryRun) { 'preview' } else { 'clean' })
    Set-PxJunkStatus $(if ($DryRun) { 'DRY RUN: previewing again instead of cleaning...' } else { 'Cleaning...' }) 'dim'
    Write-PxLog ('Clean: ' + ($ids -join ','))
    Start-PxEngine $mode $ids {
        param($res, $code)
        if (-not $res) { Set-PxJunkStatus ('Cleaning stopped with an error (code ' + $code + '). Open the log for details.') 'bad'; Write-PxLog ('Clean failed, exit ' + $code); return }
        $free1 = Get-PxFree $script:PxTarget.Root
        $txt = $(if ($DryRun) { 'DRY RUN: would free ' } else { 'Cleaned: ' }) + (Format-PxSize ([double]$res.total_bytes))
        if (-not $DryRun -and $script:PxFree0 -ge 0 -and $free1 -ge 0) { $txt += '. Free space now ' + (Format-PxSize $free1) + ' (was ' + (Format-PxSize $script:PxFree0) + ').' }
        else { $txt += '.' }
        # 283: worded by cause: items that would not go, and users whose run stopped
        $failed = @(Get-PxFailedUsers $res)
        $itemErr = $(if ($res.PSObject.Properties.Name -contains 'item_errors') { [int]$res.item_errors } else { [int]$res.errors - $failed.Count })
        if ($itemErr -gt 0) { $txt += ' ' + $itemErr + $(if ($itemErr -eq 1) { ' item' } else { ' items' }) + ' could not be deleted (see the log).' }
        $fail = Get-PxFailedUserText $res 'cleaned'
        if ($fail) { $txt += ' ' + $fail }
        # 2441: files another program had open were left alone: say so, and log each path
        $locked = @(Get-PxSkippedLocked $res)
        if ($locked.Count -gt 0) {
            $txt += ' ' + $locked.Count + $(if ($locked.Count -eq 1) { ' file was' } else { ' files were' }) + ' in use and ' + $(if ($locked.Count -eq 1) { 'was' } else { 'were' }) + ' left alone (see the log).'
            foreach ($lp in $locked) { Write-PxLog ('  in use, left alone: ' + $lp) }
        }
        foreach ($f in $failed) { Write-PxLog ('  user ' + $f.sid + ' (' + $f.path + ') could not be cleaned: exit ' + $f.code + ', see ' + (Join-Path (Get-PxWorkDir) $f.log)) }
        $kind = $(if ($itemErr -gt 0 -or $fail -or $locked.Count -gt 0) { 'warn' } else { 'good' })
        Write-PxLog $txt
        Clear-PxItems; $script:PxPreview = $null
        Set-PxJunkStatus ($txt + ' Press "Look for junk" to look again.') $kind
        Set-PxTarget $script:PxTarget   # refresh free space and the other sections
        Set-PxJunkStatus ($txt + ' Press "Look for junk" to look again.') $kind
    }
}

# ---------------------------------------------------------------- the separate items --------------------------------------

function Start-PxMeasure {
    Set-PxLabel $script:PxOldText 'Measuring...' 'dim'; Set-PxLabel $script:PxDumpText 'Measuring...' 'dim'
    $paths = @($script:PxTarget.Hives.Profiles | ForEach-Object { $_.Path })
    Start-PxJob 'measure' $PxJobMeasure @($script:PxTarget.Root, $paths) {
        param($r, $err)
        if ($err -or -not $r -or $r.Count -eq 0) { Set-PxLabel $script:PxOldText ('Could not measure: ' + $err) 'bad'; Set-PxLabel $script:PxDumpText '' 'dim'; return }
        $script:PxMeasure = $r[0]
        Show-PxMeasure
    }
}

function Show-PxMeasure {
    $m = $script:PxMeasure
    if (@($m.Old).Count -eq 0) { Set-PxLabel $script:PxOldText 'No Windows.old or upgrade leftovers here.' 'good' }
    else {
        $parts = @(); $sum = [double]0
        foreach ($o in @($m.Old)) { $parts += ($o.Name + ' ' + (Format-PxSize $o.Bytes)); $sum += $o.Bytes; Write-PxLog ('Found ' + $o.Path + ': ' + (Format-PxSize $o.Bytes) + ', ' + $o.Files + ' files') }
        $t = 'Found: ' + ($parts -join ', ') + $(if (@($m.Old).Count -gt 1) { ' (together ' + (Format-PxSize $sum) + ')' } else { '' })
        if (@($m.Old | Where-Object { $_.Skipped -gt 0 }).Count -gt 0) { $t += '. Some folders could not be read, so it may be bigger.' }
        Set-PxLabel $script:PxOldText $t 'normal'
    }
    if (@($m.Dumps).Count -eq 0) { Set-PxLabel $script:PxDumpText 'No crash dumps here.' 'good' }
    else {
        $groups = @($m.Dumps | Group-Object Kind | ForEach-Object {
            $s = [double]0; foreach ($d in $_.Group) { $s += $d.Bytes }
            $_.Name + ': ' + $_.Count + ' (' + (Format-PxSize $s) + ')' })
        Set-PxLabel $script:PxDumpText ('Found: ' + ($groups -join ', ')) 'normal'
        foreach ($d in @($m.Dumps)) { Write-PxLog ('Found dump ' + $d.Path + ': ' + (Format-PxSize $d.Bytes)) }
    }
    Set-PxButtons; Update-PxLayout
}

function Start-PxRemove([string]$What, [string[]]$Items, [scriptblock]$After) {
    # runs $PxJobRemove (items, dry run, log path) in the background; $After gets the items still there + any error
    Write-PxLog ($What + ': ' + ($Items -join '; '))
    $script:PxAfter = $After
    Start-PxJob $What $PxJobRemove @(, [string[]]$Items) {
        param($r, $err)
        $left = @($r | Where-Object { -not $_.Gone })
        if ($err) { Write-PxLog ('Error: ' + $err) }
        & $script:PxAfter $left $err
    }
}

function Start-PxRemoveOld {
    $m = $script:PxMeasure
    $sum = [double]0; foreach ($o in @($m.Old)) { $sum += $o.Bytes }
    $names = (@($m.Old | ForEach-Object { $_.Name }) -join ', ')
    $on = $(if ($script:PxTarget.Letter) { $script:PxTarget.Letter + ':' } else { $script:PxTarget.Root })
    if (-not (Confirm-PxType 'Remove Windows.old' @(('Remove ' + $names + ' (' + (Format-PxSize $sum) + ') from the Windows on ' + $on + '?'),
        'After this, "Go back to the previous version of Windows" no longer works. This cannot be undone.',
        'Ownership is given to the Administrators group first, so this can take several minutes.') 'Remove')) { return }
    if (-not (Test-PxSessionOk)) { Set-PxLabel $script:PxOldText 'Cancelled. This Windows still has a saved session (Fast startup or hibernation), so nothing was deleted.' 'warn'; Update-PxLayout; return }
    Set-PxLabel $script:PxOldText $(if ($DryRun) { 'DRY RUN: logging what would be done...' } else { 'Removing... (several minutes for a large Windows.old)' }) 'dim'
    Start-PxRemove 'Remove Windows.old' @($m.Old | ForEach-Object { $_.Path }) {
        param($left, $err)
        if ($DryRun) { Set-PxLabel $script:PxOldText 'DRY RUN: nothing removed. The log lists the commands.' 'warn' }
        elseif ($left.Count -eq 0) { Set-PxLabel $script:PxOldText ('Removed. Free space now ' + (Format-PxSize (Get-PxFree $script:PxTarget.Root)) + '.') 'good' }
        else { Set-PxLabel $script:PxOldText ('Not all of it could be removed: ' + (@($left | ForEach-Object { $_.Path }) -join ', ') + '. See the log.') 'bad' }
        if (-not $DryRun) { $script:PxMeasure.Old = @($script:PxMeasure.Old | Where-Object { Test-Path -LiteralPath $_.Path }) }
        Set-PxButtons; Update-PxLayout
    }
}

function Get-PxSwapFiles {
    if (-not $script:PxTarget) { return @() }
    $out = @()
    foreach ($n in @('pagefile.sys', 'hiberfil.sys', 'swapfile.sys')) {
        $f = New-Object System.IO.FileInfo (Join-Path $script:PxTarget.Root $n)
        if ($f.Exists) { $out += [pscustomobject]@{ Name = $n; Path = $f.FullName; Bytes = [double]$f.Length } }
    }
    return $out
}

function Get-PxHiberState {
    # 'none' (no hiberfil.sys), 'empty' (no saved session), 'session' (a saved session: Fast startup or hibernate)
    $p = Join-Path $script:PxTarget.Root 'hiberfil.sys'
    if (-not (Test-Path -LiteralPath $p)) { return 'none' }
    try {
        $fs = [System.IO.File]::Open($p, 'Open', 'Read', 'ReadWrite')
        $buf = New-Object byte[] 4; [void]$fs.Read($buf, 0, 4); $fs.Close()
        $sig = [System.Text.Encoding]::ASCII.GetString($buf)
        if ($sig -ieq 'HIBR' -or $sig -ieq 'WAKE') { return 'session' }
        return 'empty'
    } catch { return 'unknown' }
}

function Update-PxSwap {
    $files = @(Get-PxSwapFiles)
    if ($files.Count -eq 0) { Set-PxLabel $script:PxSwapText 'None of these files are here.' 'good'; Set-PxLabel $script:PxHiberText '' 'dim'; return }
    $sum = [double]0; foreach ($f in $files) { $sum += $f.Bytes }
    Set-PxLabel $script:PxSwapText ('Found: ' + (@($files | ForEach-Object { $_.Name + ' ' + (Format-PxSize $_.Bytes) }) -join ', ') + '  (together ' + (Format-PxSize $sum) + ')') 'normal'
    $h = $script:PxTarget.Hives
    $st = Get-PxHiberState
    $script:PxHiberKind = 'dim'
    switch ($st) {
        'session' {
            if (-not $h.SystemOk) {
                $t = 'hiberfil.sys holds a saved session. If it is only Fast startup, deleting it is safe. If Windows was hibernated, the open programs and unsaved work are lost. This Windows'' settings could not be read, so we cannot tell which.'
                $script:PxHiberKind = 'warn'
            } elseif ($h.HiberbootEnabled -eq 1) {
                $t = 'hiberfil.sys holds a saved session. With Fast startup on, that is most likely just Fast startup and safe to delete. But if Windows was put to sleep with Hibernate, the open programs and unsaved work are lost.'
                $script:PxHiberKind = 'warn'
            } else {
                $t = 'This Windows was hibernated with programs open (Fast startup is off). Deleting hiberfil.sys loses that session and any unsaved work in it.'
                $script:PxHiberKind = 'bad'
            }
        }
        'empty' { $t = 'No saved session in hiberfil.sys: safe to delete.'; $script:PxHiberKind = 'good' }
        'none' { $t = '' }
        default { $t = 'Could not read hiberfil.sys to see whether it holds a saved session.'; $script:PxHiberKind = 'warn' }
    }
    if ($h.SystemOk) {
        $t += $(if ($t) { ' ' } else { '' }) + 'Hibernation is ' + $(if ($h.HibernateEnabled -eq 0) { 'off' } else { 'on' }) + ', Fast startup is ' + $(if ($h.HiberbootEnabled -eq 1) { 'on' } else { 'off' }) + ' in this Windows.'
    }
    Set-PxLabel $script:PxHiberText $t $script:PxHiberKind
    Write-PxLog ('Swap files: ' + $script:PxSwapText.Text + ' / ' + $t)
}

function Start-PxRemoveSwap {
    $files = @(Get-PxSwapFiles)
    $sum = [double]0; foreach ($f in $files) { $sum += $f.Bytes }
    $on = $(if ($script:PxTarget.Letter) { $script:PxTarget.Letter + ':' } else { $script:PxTarget.Root })
    $lines = @(('Delete ' + (@($files | ForEach-Object { $_.Name }) -join ', ') + ' (' + (Format-PxSize $sum) + ') on ' + $on + '?'),
               'Windows makes them again at its next start.')
    if ($script:PxHiberKind -eq 'bad' -or $script:PxHiberKind -eq 'warn') { $lines += ('Hibernation: ' + $script:PxHiberText.Text) }
    if (-not (Confirm-PxType 'Delete page, hibernation and swap files' $lines 'Delete')) { return }
    Set-PxLabel $script:PxSwapText $(if ($DryRun) { 'DRY RUN: logging what would be done...' } else { 'Deleting...' }) 'dim'
    Start-PxRemove 'Delete page/hibernation/swap files' @($files | ForEach-Object { $_.Path }) {
        param($left, $err)
        Update-PxSwap
        if ($DryRun) { Set-PxLabel $script:PxSwapText ('DRY RUN: nothing deleted. ' + $script:PxSwapText.Text) 'warn' }
        elseif ($left.Count -eq 0) {
            # the hint only while hibernation or Fast startup is still on (VM 2 Dec 07:23: it showed with both off)
            $hh = $script:PxTarget.Hives
            $hint = $(if ($hh.HibernateEnabled -eq 0 -and $hh.HiberbootEnabled -eq 0) { '' } else { ' To keep hiberfil.sys from coming back before you shrink, turn hibernation off.' })
            Set-PxLabel $script:PxSwapText ('Deleted. Free space now ' + (Format-PxSize (Get-PxFree $script:PxTarget.Root)) + '.' + $hint) 'good'
        }
        else { Set-PxLabel $script:PxSwapText ('Could not delete: ' + (@($left | ForEach-Object { $_.Path }) -join ', ') + '. See the log.') 'bad' }
        Set-PxButtons; Update-PxLayout
    }
}

function Start-PxHibernationOff {
    $cs = $script:PxTarget.Hives.ControlSet
    # each sentence in ( ): a comma binds tighter than +, so 'a', 'b' + $x made separate items (VM 2 Dec 07:22: the
    # registry paths came out as their own paragraphs)
    Write-PxLog ('Hibernation off will set ' + $cs + '\Control\Power HibernateEnabled = 0 and ' + $cs + '\Control\Session Manager\Power HiberbootEnabled = 0 in the SYSTEM registry file')
    $on = $(if ($script:PxTarget.Letter) { $script:PxTarget.Letter + ':' } else { $script:PxTarget.Root })
    if (-not (Confirm-PxType 'Turn hibernation off' @(('Turn off hibernation and Fast startup on the Windows on ' + $on + ', so hiberfil.sys is not made again at the next start?'),
        ('This changes two settings in that Windows (the exact names are in the log).'),
        ('To turn hibernation on again later, run this inside Windows as administrator:  powercfg /hibernate on')) 'Turn off')) { return }
    if (-not (Test-PxSessionOk)) { Set-PxLabel $script:PxHiberText 'Cancelled. This Windows still has a saved session (Fast startup or hibernation), so nothing was changed.' 'warn'; Update-PxLayout; return }
    $name = 'IanitorPX_SYS'; $key = 'HKLM\' + $name
    $vals = @(@("$key\$cs\Control\Power", 'HibernateEnabled'), @("$key\$cs\Control\Session Manager\Power", 'HiberbootEnabled'))
    if ($DryRun) {
        foreach ($v in $vals) { Write-PxLog ('DRY RUN, would set ' + $v[0] + ' ' + $v[1] + ' = 0') }
        Set-PxLabel $script:PxHiberText 'DRY RUN: nothing written. The log lists the two values.' 'warn'; return
    }
    $ErrorActionPreference = 'Continue'
    # 268: the shared mount (a stale one from a killed run is closed first) and an unload whose result is checked
    try { Mount-IanitorHive -Name $name -File (Join-Path $script:PxTarget.Root 'Windows\System32\config\SYSTEM') }
    catch { Set-PxLabel $script:PxHiberText ('Could not open this Windows'' SYSTEM hive. Nothing changed. (' + $_.Exception.Message + ')') 'bad'; Write-PxLog ('Hibernation off: ' + $_.Exception.Message); Update-PxLayout; return }
    $ok = $true
    try {
        foreach ($v in $vals) {
            $null = & reg.exe add $v[0] /v $v[1] /t REG_DWORD /d 0 /f 2>&1
            Write-PxLog ('Set ' + $v[0] + ' ' + $v[1] + ' = 0: exit ' + $LASTEXITCODE)
            if ($LASTEXITCODE -ne 0) { $ok = $false }
        }
    } finally { $closed = Dismount-IanitorHive $name }
    if ($ok) { $script:PxTarget.Hives.HibernateEnabled = 0; $script:PxTarget.Hives.HiberbootEnabled = 0 }
    Update-PxSwap
    $tail = $(if ($closed) { '' } else { ' ' + $PxUnloadText })
    if (-not $closed) { Write-PxLog ('Hibernation off: ' + $PxUnloadText) }
    if ($ok -and $closed) { Set-PxLabel $script:PxHiberText ('Turned off. ' + $script:PxHiberText.Text) 'good' }
    elseif ($ok) { Set-PxLabel $script:PxHiberText ('Turned off, but:' + $tail) 'bad' }
    else { Set-PxLabel $script:PxHiberText ('Could not write one of the values. See the log.' + $tail) 'bad' }
    Set-PxButtons; Update-PxLayout
}

function Open-PxReader {
    $p = Join-Path $PSScriptRoot 'ianitor-minidump.ps1'
    if (-not (Test-Path -LiteralPath $p)) { $p = Join-Path $ThemeDir 'ianitor-minidump.ps1' }
    $dir = Join-Path $script:PxTarget.Root 'Windows\Minidump'
    if (-not (Test-Path -LiteralPath $dir)) {
        # 262: never <Windows>\Windows: there *.dmp finds MEMORY.DMP (gigabytes), which the reader is not made for
        Set-PxLabel $script:PxDumpNote 'This Windows has no Minidump folder, so there are no small crash dumps for the Minidump reader. A full memory dump (MEMORY.DMP) needs a debugger on another PC.' 'warn'
        Write-PxLog ('No Minidump folder at ' + $dir + ': the reader was not opened')
        Update-PxLayout; return
    }
    if (Test-Path -LiteralPath $p) {
        Start-Process -FilePath (Get-IanitorPsExe) -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"' + $p + '"'), '-DumpPath', ('"' + $dir + '"')) | Out-Null
        $script:PxReaderOpened = $true; Write-PxLog ('Opened the Minidump reader at ' + $dir)
    } else { Set-PxLabel $script:PxDumpNote 'The Minidump reader is missing from this stick. Open it from the IanitorPE menu, or make the stick again.' 'warn' }
}

function Start-PxRemoveDumps {
    $m = $script:PxMeasure
    $sum = [double]0; foreach ($d in @($m.Dumps)) { $sum += $d.Bytes }
    $on = $(if ($script:PxTarget.Letter) { $script:PxTarget.Letter + ':' } else { $script:PxTarget.Root })
    $lines = @(('Delete the ' + @($m.Dumps).Count + ' crash dumps (' + (Format-PxSize $sum) + ') on ' + $on + '? You cannot get them back.'))
    $hasMini = Test-Path -LiteralPath (Join-Path $script:PxTarget.Root 'Windows\Minidump')
    if (-not $script:PxReaderOpened -and $hasMini) { $lines += 'You have not opened the Minidump reader yet. Once deleted, the reason for the crashes cannot be read any more.' }
    if (-not (Confirm-PxType 'Delete crash dumps' $lines 'Delete')) { return }
    if (-not (Test-PxSessionOk)) { Set-PxLabel $script:PxDumpText 'Cancelled. This Windows still has a saved session (Fast startup or hibernation), so nothing was deleted.' 'warn'; Update-PxLayout; return }
    Set-PxLabel $script:PxDumpText $(if ($DryRun) { 'DRY RUN: logging what would be done...' } else { 'Deleting...' }) 'dim'
    Start-PxRemove 'Delete crash dumps' @($m.Dumps | ForEach-Object { $_.Path }) {
        param($left, $err)
        if ($DryRun) { Set-PxLabel $script:PxDumpText 'DRY RUN: nothing deleted. The log lists them.' 'warn' }
        elseif ($left.Count -eq 0) { Set-PxLabel $script:PxDumpText ('Deleted. Free space now ' + (Format-PxSize (Get-PxFree $script:PxTarget.Root)) + '.') 'good' }
        else { Set-PxLabel $script:PxDumpText ('Could not delete ' + $left.Count + ' of them. See the log.') 'bad' }
        if (-not $DryRun) { $script:PxMeasure.Dumps = @($script:PxMeasure.Dumps | Where-Object { Test-Path -LiteralPath $_.Path }) }
        Set-PxButtons; Update-PxLayout
    }
}

function Open-PxLog {
    if ($script:PxLog -and (Test-Path -LiteralPath $script:PxLog)) {
        $viewer = Join-Path $PSScriptRoot 'ianitor-logs.ps1'
        try {
            if (Test-Path -LiteralPath $viewer) {
                Start-Process -FilePath (Get-IanitorPsExe) -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"' + $viewer + '"'), '-Open', ('"' + $script:PxLog + '"')) | Out-Null
            # Dossier's notepad when the viewer is not beside this tool (3 Dec); Microsoft Notepad only off the PE
            } elseif (Test-Path 'X:\Program Files\Dossier\dossier.exe') { Start-Process -FilePath 'X:\Program Files\Dossier\dossier.exe' -ArgumentList @('edit', ('"' + $script:PxLog + '"')) | Out-Null
            } else { Start-Process -FilePath 'notepad.exe' -ArgumentList @(('"' + $script:PxLog + '"')) | Out-Null }
        } catch { }
    }
}

# ---------------------------------------------------------------- run ---------------------------------------------------

$script:PxTimer = New-Object System.Windows.Forms.Timer
$script:PxTimer.Interval = 250
$script:PxTimer.Add_Tick({ Invoke-PxTick })

$form.Add_FormClosing({
    param($s, $e)
    if ($script:PxProc -and $script:PxProcMode -eq 'clean') {
        $e.Cancel = $true; Set-PxJunkStatus 'Cleaning is running. Let it finish before closing.' 'bad'; return
    }
    if ($script:PxJob -and $script:PxJob.Name -ne 'measure') {
        $e.Cancel = $true; Set-PxLabel $script:PxOldText 'A delete is running. Let it finish before closing.' 'bad'; return
    }
    if ($script:PxProc) { Stop-PxProcessTree $script:PxProc }
    if ($script:PxJob) { try { $script:PxJob.Ps.Stop() } catch { } }
})
$form.Add_Resize({ Update-PxLayout })
# an error in the window is logged and shown in a bar at its foot, never in .NET's own box (IanitorCommon.ps1)
Register-IanitorErrorCatch -Tool 'peroxide' -Form $form -RenderPng $RenderPng -LogDir $LogDir
$form.Add_Shown({
    Update-PxLayout
    [System.Windows.Forms.Application]::DoEvents()
    Find-PxTargetsUi
    while (Test-PxBusy) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 50 }
    if ($AutoPreview -and $script:PxTarget -and $script:PxEngine) {
        Start-PxPreview
        while (Test-PxBusy) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 50 }
    }
    foreach ($step in @($AutoRun -split ',' | Where-Object { $_ })) {   # -File passes "a,b" as one string
        # test only (with -TestConfirm): run the actions one after another, as if their buttons were pressed
        if (-not $script:PxTarget) { break }
        switch ($step) {
            'clean' { if ($btnClean.Enabled) { Start-PxClean } }
            'old'   { if ($btnOld.Enabled) { Start-PxRemoveOld } }
            'swap'  { if ($btnSwap.Enabled) { Start-PxRemoveSwap } }
            'hiboff' { if ($btnHibOff.Enabled) { Start-PxHibernationOff } }
            'dumps' { if ($btnDumps.Enabled) { Start-PxRemoveDumps } }
        }
        while (Test-PxBusy) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 50 }
    }
    if ($RenderPng) {
        # the whole page in one picture: grow the window to the content first
        Update-PxLayout; [System.Windows.Forms.Application]::DoEvents()
        $want = $script:PxList.Bottom + $page.Foot.Height + 60
        $form.ClientSize = New-Object System.Drawing.Size($form.ClientSize.Width, [Math]::Min(2400, [Math]::Max($form.ClientSize.Height, $want)))
        Update-PxLayout; [System.Windows.Forms.Application]::DoEvents()
        $wd = $form.Width; $ht = $form.Height
        $bmp = New-Object System.Drawing.Bitmap($wd, $ht)
        $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $wd, $ht)))
        $bmp.Save($RenderPng, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose(); $form.Close()
    }
})

if ($RenderPng) { $form.ShowInTaskbar = $false }
Set-PxButtons
[void]$form.ShowDialog()
if ($RenderPng) { "wrote $RenderPng" }
