<#
  IanitorDiskShared.ps1 - the disk suite's shared LOGIC (1421A 1425A 1426A 1427A 1428A 1429A, 4 Dec 2026; the review's
  fixes 1500-1503 1506-1509 1511 the same day). PURE
  LIBRARY: dot-source it at the top level of a script; it runs nothing on load and has no window code (the window
  parts are in IanitorDiskCard.ps1). PowerShell 5.1, ASCII only. No hard X:\ paths (1429A): temp files go under
  [IO.Path]::GetTempPath(), scripts are found beside $PSScriptRoot. Every call that only works on Windows is in a
  function whose name has "Win" in it (Get-IanitorWin*, Test-IanitorWin*, Start-IanitorWin*), so a Linux front end
  can replace those few and keep the rest.
  Ships at X:\Windows\Web\Ianitor\ beside IanitorCommon.ps1 (in the repo: owntools\).

  API
  ---
  The IanitorPE stick (ONE rule for every tool; Viper's two-way rule, 253):
    Get-IanitorStickLetters                     every drive letter holding \ianitorpe\stick.id or \w11ppi\stick.id
                                                (never X:), D..Z first, C: last
    Get-IanitorStickDisks [-StickLetters <s[]>] [-PeSourceLetter <s>] [-DiskLetters <hashtable>] [-NoPartitionScan]
                                                -> @{ Letters; PeSource; Stick = @{ <disk> = <letter> }; Source = @{..};
                                                Running = @{ <disk> = 'X' } }. A disk is the stick when a stick letter
                                                is on it, found two ways: from the letter (Get-Partition -DriveLetter)
                                                and from the disk's own partitions (-DiskLetters: @{ <disk> = letters };
                                                read here unless given or -NoPartitionScan). Source = the drive the PE
                                                was started from; Running = the disk holding X: (the running PE).
                                                Inputs not given are read with the Win functions below.
    Test-IanitorStickDisk -Finder <result> -Number <n> [-Letters <s[]>]
                                                -> '' | 'stick' | 'source' | 'running' (the strongest first). Each
                                                tool words its own refusal.
  Disk list (the safe shared part only; each tool keeps its own disk object and refusals):
    Get-IanitorWinDisks                         Get-Disk, sorted by number; @() when the Storage API fails
    Get-IanitorWinMediaMap                      @{ '<disk number>' = 'HDD' | 'SSD' | 'Unspecified' ... } (Get-PhysicalDisk)
    Get-IanitorDiskKey -Disk <d>                what tells a disk again across a re-read: UniqueId, else serial + size,
                                                else 'n:<number>'
    Format-IanitorDiskSize -Bytes <n> [-Decimal]
                                                1506: THE size format of every tool: '931.5 GB', '29.8 GB', '400 MB'
                                                (one decimal for GB and TB, whole MB and KB), always InvariantCulture (a
                                                dot, never the PC's comma). THE RULE: binary units (1 GB = 1024 MB, as
                                                Windows and every disk tool show it) on every card, list, line and
                                                confirm. -Decimal (1 GB = 1000 MB) only where a size is set against
                                                what is printed on the drive (Litmus (fake drive check), 1523): that window then
                                                uses -Decimal for that drive everywhere and says once
                                                Get-IanitorSizeUnitsNote.
    Get-IanitorSizeUnitsNote -Bytes <n>         'Windows shows this as 1.8 TB (it counts 1 TB as 1024 GB).'
    Test-IanitorSerialOk -Serial <s>            a real serial (6+ letters/digits, not a placeholder; Viper 137C)
    Get-IanitorStripSegments -Disk <d> [-MinFree <bytes>]
                                                1504: the partition bar's pieces in order: partitions and the free space
                                                between and after them (@{ Offset; Size; Part; Free }); free pieces
                                                under -MinFree (default 1% of the disk, at least 8 MB) are left out
  Refusal words (1507): ONE set of sentences, always "the IanitorPE stick"
    Get-IanitorWhy -Reason stick|source|running|system|nomedia|outside [-Doing <verb>]
                                                the card's reason: 'This is the IanitorPE stick.', 'IanitorPE was
                                                started from this disk.', 'This disk holds the running IanitorPE (X:).',
                                                'This is the disk the running Windows started from.', 'There is no card
                                                or disk in this drive.', 'Outside IanitorPE only virtual test disks
                                                (VHD/VHDX) can be wiped.' (-Doing: the verb of 'outside')
    Get-IanitorStickWhy -Where <Test-IanitorStickDisk result>
                                                the same for 'stick' | 'source' | 'running'; '' for ''
    Get-IanitorRefusalLine -Number <n> -Doing wipe|test|copy|copyfrom|copyto|change|search|use -Why <reason>
                                                the one line a tool shows outside the card: 'Disk 1 cannot be wiped. It
                                                is the IanitorPE stick.'; an in-use reason: 'Disk 6 cannot be tested
                                                now: Effigi is copying from it (since 16:29).'
  Hand-off check (1500 1501): what a tool opened with -Disk N [-DiskKey K] chooses
    Get-IanitorDiskKeyArg -Disk <d>             the key as one command-line word (Get-IanitorDiskKey, every character
                                                but letters, digits and . : - _ made '_'): -DiskKey's value
    Test-IanitorDiskKeyArg -Disk <d> -DiskKey <k>
                                                $true = this is the disk the sender meant ('' = not checked: $true)
    Resolve-IanitorHandOff -Disks <d[]> -Number <n> [-DiskKey <k>] [-From <tool>] [-Doing <verb>] [-Why <sb>]
                                                -> @{ Asked; State = none|chosen|refused|changed|missing; Disk; Chosen;
                                                Why; Line; Bad; Fold; Key }. -Why: & $Why <disk> = the tool's own reason
                                                ('' = usable). chosen: Chosen = the disk, Line 'Disk N was chosen in
                                                Disk Generalmajor. Compare its card with the real drive. "Change disk..."
                                                shows the other disks.'. refused: Chosen = $null, Why = the reason, Line
                                                = Get-IanitorRefusalLine. changed (the key differs): Chosen = $null, Why
                                                = Line = 'Disk N is not the disk Disk Generalmajor meant any more (a disk was
                                                plugged in or out).' (+ ' It is disk M now.' when found). missing: Line
                                                'Disk N (asked for by Disk Generalmajor) is not here any more.'. Fold = keep
                                                the list folded on disk N (chosen, refused, changed: Add-IanitorDiskList
                                                -Folded -ChosenNumber N shows the greyed card with its reason and
                                                "Change disk..."); missing: not folded, nothing chosen.
  Windows on a disk (1502; Viper's reading, cached):
    Get-IanitorWindowsOn -Letters <s[]> [-CacheKey <s>] [-NoHive]
                                                @( @{ Letter; ComputerName } ) for each letter holding a Windows (never
                                                X:); the computer name from its SYSTEM hive, read once per CacheKey +
                                                letter. -NoHive: the letters only (tests, the running system)
    Get-IanitorWindowsLine -Windows <list>      'Windows found on C:, computer name SHOP-PC-07' ('' = none; several
                                                joined with '; '): the card's -WindowsLine
  In use (1426A): one small JSON file per (disk, tool) in Get-IanitorInUseDir
    Get-IanitorInUseDir                         $env:IANITOR_INUSE_DIR, else <GetTempPath()>\ianitor-inuse
    Set-IanitorDiskInUse -Tool <t> -Doing <text> -Writes <bool> -Disk <d> [-ProcessId <pid>] [-Since <DateTime>]
                                                -> the note's path. -Doing: 'copying from this disk'. -Disk: any object
                                                with Number (UniqueId, Serial if known)
    Clear-IanitorDiskInUse -Tool <t> -Number <n> [-ProcessId <pid>] [-Force]
                                                removes the note when its PID is this one (or -Force)
    Get-IanitorDiskInUse [-Disk <d>] [-ExceptProcessId <pid>]
                                                the notes (all, or this disk's: same number and, when both sides know
                                                it, the same UniqueId / serial). Notes whose process is gone are
                                                deleted and not returned.
    Get-IanitorInUseText -Disk <d> -ForWriting <bool> [-ExceptProcessId <pid>] [-Notes <notes>] [-ReadWord <s>]
                                                '' = free. Writing: "In use: Effigi is copying from this disk (since
                                                14:02). Wait until it has finished." Reading: "In use: ... (since 14:02).
                                                You can go on; ..." (a warning). 1509: reading a disk being WIPED:
                                                "Viper is wiping this disk (since 15:56): what you copy will be partly
                                                or wholly erased." (-ReadWord copy; default 'what is read will be ...')
    Test-IanitorInUseWipe -Notes <notes>        $true when a note is a wipe (show the reading text in red, 1509)
    Test-IanitorProcessAlive -ProcessId <pid> [-Since <DateTime>]
    1503, for tools that change a disk from their own process (Disk Generalmajor, TestDisk-I):
    Get-IanitorDoingText -What format|resize|delete|chkdsk|newpart|init|offline|readonly|restore|search|writetable
                                                the note's words: 'formatting a partition on this disk', ...
    Invoke-IanitorDiskWork -Tool <t> -Disk <d> -What <w> | -Doing <text> [-Writes <bool>] -ScriptBlock <sb>
                                                writes the note, runs the block, removes the note in finally; returns
                                                what the block returns. -Writes defaults to $true except for 'search'.
                                                Work in a child process: Set-IanitorDiskInUse -ProcessId <child PID>
                                                instead (the note goes when the child ends).
  Disks changed (1511): a tool that changed a disk while the tool that opened it stays open
    Set-IanitorDisksChanged -Tool <t> [-Number <n>]
                                                one small file in Get-IanitorInUseDir (changed-disks.json: not a
                                                'disk*.json' note)
    Get-IanitorDisksChanged [-Since <DateTime>] -> @{ Tool; Number; When } newer than -Since, else $null
  Hand-off (1427A 1428A): tools disk-general, effigi, footgun, fakecheck, unformat, testdisk
    Get-IanitorDiskToolName -Tool <t>           'Disk Generalmajor', 'Effigi', 'Viper', 'Litmus (fake drive check)', ...
    Get-IanitorDiskToolScript -Tool <t>         the script's full path ('' = not on this stick): beside this file,
                                                then the repo folders (owntools\, footgun\)
    Get-IanitorDiskToolArgs -Tool <t> [-Disk <n>] [-DiskKey <k>] [-From <sender>] [-FromPid <pid>] [-Script <path>]
                                                -> @{ Script; Args (for -File, quoted); Dropped } with -Disk N
                                                (Effigi: -OldDisk N) and -DiskKey K (1501). A parameter the target
                                                script does not declare is left out (and named in Dropped), so a tool
                                                not yet taught -Disk or -DiskKey opens as before instead of failing.
    Start-IanitorDiskTool -Tool <t> [-Disk <n>] [-DiskKey <k>] [-From <sender>]
                                                starts it (hidden console) and returns the Process ($null + throws when
                                                the script is missing); passes -FromPid $PID when the target takes it.
                                                Pass -DiskKey (Get-IanitorDiskKeyArg <disk>) with every -Disk.
    Get-IanitorBackText -Tool <sender>          the one button Effigi offers when done (1427A): testdisk 'Find lost
                                                partitions on the copy', unformat 'Recover files from the copy',
                                                disk-general 'Back to Disk Generalmajor'; '' = none
    1508 1511, the sender still open (Windows-only):
    Show-IanitorWinProcessWindow -ProcessId <p> brings that process's window to the front -> $true / $false
    Close-IanitorWinProcessWindow -ProcessId <p> [-WaitSeconds 10]
                                                asks its window to close (as its X does: the tool may ask or refuse) and
                                                waits -> $true when the process has ended
  Changes (1428A):
    Compare-IanitorDiskLists -Before <disks> -After <disks>
                                                plain lines: "Disk 3 was plugged in (SanDisk Ultra, 29.8 GB)", "Disk 2
                                                was removed (...)", "Disk 2 now has 3 partitions", "Disk 4 went
                                                offline". Disks: objects with Number, Model, Size, UniqueId, Serial,
                                                Partitions (or PartitionCount), IsOffline.
  Windows-only (the only ones): Get-IanitorWinStickLetterHits, Get-IanitorWinPeSourceLetter,
    Get-IanitorWinLetterDisks, Get-IanitorWinDiskLetters, Get-IanitorWinDisks, Get-IanitorWinMediaMap,
    Start-IanitorWinScript, Test-IanitorWinWindowsOn, Read-IanitorWinComputerName,
    Test-IanitorWinLiveSystem (2607A2: THE live-system test; its own file IanitorLive.ps1, loaded from beside this one),
    Show-IanitorWinProcessWindow, Close-IanitorWinProcessWindow.
#>

# ---------------------------------------------------------------------------
# Windows-only calls (1429A: nowhere else in this file)
# ---------------------------------------------------------------------------

$PSDefaultParameterValues['ConvertFrom-Json:DateKind'] = 'String'   # PowerShell 7 turns ISO times in JSON into DateTime; keep them as text, as 5.1 does (5.1 ignores this)
# 2607A2: the live-system test lives in its own small file beside this one (IanitorLive.ps1); a build without it
# leaves Test-IanitorWinLiveSystem undefined, and every caller then counts the system as NOT live (fails closed).
if (-not (Get-Command Test-IanitorWinLiveSystem -ErrorAction SilentlyContinue) -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'IanitorLive.ps1'))) { . (Join-Path $PSScriptRoot 'IanitorLive.ps1') }
# 2600B: without Windows' Storage module (LiberNT), Ianitor's reading stand-in for Get-Disk & co. (nothing on Windows)
if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'IanitorStorageStandIn.ps1')) { . (Join-Path $PSScriptRoot 'IanitorStorageStandIn.ps1') }
# 2603A: hive mounting that falls back to RegLoadKeyW where reg.exe has no load (LiberNT)
if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'IanitorRegLoad.ps1')) { . (Join-Path $PSScriptRoot 'IanitorRegLoad.ps1') }

function Get-IanitorWinStickLetterHits {
    # the drive letters (D..Z, then C; never X) holding \ianitorpe\stick.id or \w11ppi\stick.id
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($ch in [char[]]'DEFGHIJKLMNOPQRSTUVWYZC') {
        $one = [string]$ch
        foreach ($m in @('ianitorpe\stick.id', 'w11ppi\stick.id')) {
            $hit = $false; try { $hit = [System.IO.File]::Exists($one + ':\' + $m) } catch { }
            if ($hit) { $out.Add($one); break }
        }
    }
    return $out.ToArray()
}

function Get-IanitorWinPeSourceLetter {
    # the drive the PE was started from: WinPE writes it as PEBootRamdiskSourceDrive (e.g. "D:\"); '' outside the PE
    try {
        $v = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control' -Name 'PEBootRamdiskSourceDrive' -ErrorAction Stop).PEBootRamdiskSourceDrive
        if ($v -and ([string]$v).Length -ge 1) { return ([string]$v).Substring(0, 1).ToUpper() }
    } catch { }
    return ''
}

function Get-IanitorWinLetterDisks([string]$Letter) {
    # the disk number(s) a drive letter is on (way 1 of 253: from the letter)
    $out = @()
    if (-not $Letter) { return $out }
    try { foreach ($p in @(Get-Partition -DriveLetter $Letter -ErrorAction Stop)) { $out += [int]$p.DiskNumber } } catch { }
    return $out
}

function Get-IanitorWinDiskLetters {
    # way 2 of 253: every disk's own letters, @{ <disk number> = @('E', ...) }, from one Get-Partition call
    $map = @{}
    try {
        foreach ($p in @(Get-Partition -ErrorAction Stop)) {
            if (-not $p.DriveLetter -or [int][char]$p.DriveLetter -eq 0) { continue }
            $n = [int]$p.DiskNumber
            if (-not $map.ContainsKey($n)) { $map[$n] = @() }
            $map[$n] += ([string]$p.DriveLetter).ToUpper()
        }
    } catch { }
    return $map
}

function Get-IanitorWinDisks {
    # every disk Windows sees (Get-Disk), by number; @() when the Storage API fails
    try { return @(Get-Disk -ErrorAction Stop | Sort-Object Number) } catch { return @() }
}

function Get-IanitorWinMediaMap {
    # HDD / SSD per disk number (Get-PhysicalDisk's MediaType). NON-FATAL: an empty map when it fails.
    $m = @{}
    try { foreach ($pd in @(Get-PhysicalDisk -ErrorAction Stop)) { $m[[string]$pd.DeviceId] = [string]$pd.MediaType } } catch { }
    return $m
}

function Start-IanitorWinScript([string]$Script, [string[]]$Arguments) {
    # a PowerShell script in its own hidden console (Start-Process -WindowStyle Hidden: no console flash); the Process
    $ps = Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })   # the running shell (rule of Get-IanitorPsExe, IanitorTheme.ps1)
    # -WindowStyle Hidden on both: with Start-Process's alone the tool's own window stays hidden too (see Start-Builder.ps1)
    $all = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"' + $Script + '"')) + @($Arguments)
    return (Start-Process -FilePath $ps -WindowStyle Hidden -PassThru -ArgumentList $all)
}

function Test-IanitorWinWindowsOn([string]$Letter) {
    # 1502 (Viper's Test-FgWindowsOn): a Windows on this drive: its SYSTEM hive (or, when that folder cannot be
    # read, its kernel) is there
    try { if (Test-Path -LiteralPath ($Letter + ':\Windows\System32\config\SYSTEM') -ErrorAction Stop) { return $true } } catch { }
    try { return [bool](Test-Path -LiteralPath ($Letter + ':\Windows\System32\ntoskrnl.exe') -ErrorAction Stop) } catch { return $false }
}

function Read-IanitorWinComputerName([string]$Letter) {
    # 1502 (Viper's Read-FgComputerName): the computer name from an offline Windows' SYSTEM hive (reg.exe, so no
    # handle stays open; the winrepair pattern). '' when it cannot be read.
    $ErrorActionPreference = 'Continue'
    $hive = $Letter + ':\Windows\System32\config\SYSTEM'
    $key = 'HKLM\IanitorDS' + $Letter
    $name = ''; $loaded = $false
    $api = [bool](Get-Command Invoke-IanitorRegLoad -ErrorAction SilentlyContinue)   # 2603A: RegLoadKeyW where reg.exe has no load
    try {
        if ($api) { $loaded = (Invoke-IanitorRegLoad -Key $key -File $hive -ReadOnly).Ok }
        else { $null = & reg.exe load $key $hive 2>&1; $loaded = ($LASTEXITCODE -eq 0) }
        if ($loaded) {
            $out = & reg.exe query ($key + '\ControlSet001\Control\ComputerName\ComputerName') /v ComputerName 2>&1 | Out-String
            $m = [regex]::Match($out, 'ComputerName\s+REG_SZ\s+(\S.*)')
            if ($m.Success) { $name = $m.Groups[1].Value.Trim() }
        }
    } catch { } finally {
        if ($loaded) { if ($api) { [void](Invoke-IanitorRegUnload -Key $key) } else { $null = & reg.exe unload $key 2>&1 } }
    }
    return $name
}

function Initialize-IanitorWinUser32 {
    if ('Ianitor.DsUser32' -as [type]) { return $true }
    try {
        Add-Type -Namespace 'Ianitor' -Name 'DsUser32' -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(System.IntPtr h);
[DllImport("user32.dll")] public static extern bool ShowWindow(System.IntPtr h, int cmd);
[DllImport("user32.dll")] public static extern bool IsIconic(System.IntPtr h);
'@ -ErrorAction Stop
        return $true
    } catch { return $false }
}

function Show-IanitorWinProcessWindow([int]$ProcessId) {
    # 1511: the window of a tool that is still open, brought to the front (restored when minimised). $false = no window
    try {
        $p = Get-Process -Id $ProcessId -ErrorAction Stop
        $h = $p.MainWindowHandle
        if ($h -eq [IntPtr]::Zero) { return $false }
        if (-not (Initialize-IanitorWinUser32)) { return $false }
        if ([Ianitor.DsUser32]::IsIconic($h)) { [void][Ianitor.DsUser32]::ShowWindow($h, 9) }   # SW_RESTORE
        return [bool][Ianitor.DsUser32]::SetForegroundWindow($h)
    } catch { return $false }
}

function Close-IanitorWinProcessWindow([int]$ProcessId, [int]$WaitSeconds = 10) {
    # 1508: asks a tool's window to close, as its X does (the tool may ask its own question, or refuse while it works),
    # then waits for the process to end. $true = it has ended; $false = still open (or no window to ask)
    try {
        $p = Get-Process -Id $ProcessId -ErrorAction Stop
        if ($p.MainWindowHandle -eq [IntPtr]::Zero) { return $false }
        if (-not $p.CloseMainWindow()) { return $false }
        return [bool]$p.WaitForExit([Math]::Max(0, $WaitSeconds) * 1000)
    } catch { return $true }   # Get-Process failed: the process is gone
}

# ---------------------------------------------------------------------------
# The IanitorPE stick
# ---------------------------------------------------------------------------

function Get-IanitorStickLetters {
    # 300/253: EVERY drive that is an IanitorPE stick (not only the first): the wipe tool refuses every stick plugged in
    return @(Get-IanitorWinStickLetterHits)
}

function Get-IanitorStickDisks {
    # untyped on purpose: a [string] parameter turns $null into '' and "not given" could not be told from "none"
    param($StickLetters = $null, $PeSourceLetter = $null, [hashtable]$DiskLetters = $null, [switch]$NoPartitionScan)
    if ($null -eq $StickLetters) { $StickLetters = @(Get-IanitorStickLetters) }
    $StickLetters = @(@($StickLetters) | Where-Object { $_ } | ForEach-Object { ([string]$_).Substring(0, 1).ToUpper() })
    if ($null -eq $PeSourceLetter) { $PeSourceLetter = Get-IanitorWinPeSourceLetter }
    $PeSourceLetter = [string]$PeSourceLetter
    if ($PeSourceLetter) { $PeSourceLetter = $PeSourceLetter.Substring(0, 1).ToUpper() }
    if ($null -eq $DiskLetters) { $DiskLetters = $(if ($NoPartitionScan) { @{} } else { Get-IanitorWinDiskLetters }) }
    $r = @{ Letters = $StickLetters; PeSource = $PeSourceLetter; Stick = @{}; Source = @{}; Running = @{} }
    # way 1: from the letter
    foreach ($l in $StickLetters) { foreach ($n in @(Get-IanitorWinLetterDisks $l)) { $r.Stick[[int]$n] = $l } }
    if ($PeSourceLetter) { foreach ($n in @(Get-IanitorWinLetterDisks $PeSourceLetter)) { $r.Source[[int]$n] = $PeSourceLetter } }
    foreach ($n in @(Get-IanitorWinLetterDisks 'X')) { $r.Running[[int]$n] = 'X' }
    # way 2: from each disk's own letters
    foreach ($k in @($DiskLetters.Keys)) {
        foreach ($l in @($DiskLetters[$k])) {
            $u = ([string]$l).ToUpper()
            if ($StickLetters -contains $u) { $r.Stick[[int]$k] = $u }
            if ($PeSourceLetter -and $u -eq $PeSourceLetter) { $r.Source[[int]$k] = $u }
            if ($u -eq 'X') { $r.Running[[int]$k] = 'X' }
        }
    }
    # LiberNT: the stick it started from has no stick.id and often no letter, so the disk reader tells it by what is on it.
    # LiberNT's own FirmwareBootDevice cannot be used: it said disk 2 for a stick that was disk 1 (QEMU, 21 Dec 2026).
    if ($script:IssWanted) { foreach ($d in @(Get-IanitorWinDisks)) { if ($d.IsLiberNtStick) { $r.Stick[[int]$d.Number] = '' } } }
    return $r
}

function Test-IanitorStickDisk {
    # what the finder says about one disk: 'stick', 'source', 'running' or ''. -Letters: the disk's own letters as the
    # caller read them (checked against the stick letters too)
    param($Finder, [int]$Number, [string[]]$Letters = @())
    $ls = @($Letters | Where-Object { $_ } | ForEach-Object { ([string]$_).ToUpper() })
    if ($Finder.Stick.ContainsKey($Number) -or @($ls | Where-Object { $Finder.Letters -contains $_ }).Count) { return 'stick' }
    if ($Finder.Source.ContainsKey($Number) -or ($Finder.PeSource -and $ls -contains $Finder.PeSource)) { return 'source' }
    if ($Finder.Running.ContainsKey($Number) -or $ls -contains 'X') { return 'running' }
    return ''
}

# ---------------------------------------------------------------------------
# Small shared helpers
# ---------------------------------------------------------------------------

function Format-IanitorDiskSize {
    # 1506: the one size format (see the header: binary units everywhere, -Decimal only against a drive's label), always
    # InvariantCulture: '59.6 GB' on every PC, never '59,6 GB'
    param([double]$Bytes, [switch]$Decimal)
    $inv = [Globalization.CultureInfo]::InvariantCulture
    if ($Decimal) { $t = 1e12; $g = 1e9; $m = 1e6; $k = 1e3 } else { $t = [double]1TB; $g = [double]1GB; $m = [double]1MB; $k = [double]1KB }
    if ($Bytes -ge $t) { return (($Bytes / $t).ToString('N1', $inv) + ' TB') }
    if ($Bytes -ge $g) { return (($Bytes / $g).ToString('N1', $inv) + ' GB') }
    if ($Bytes -ge $m) { return (($Bytes / $m).ToString('N0', $inv) + ' MB') }
    return (($Bytes / $k).ToString('N0', $inv) + ' KB')
}

function Get-IanitorSizeUnitsNote([double]$Bytes) {
    # 1506 1523: said once in a window that shows decimal sizes (what is printed on the drive)
    $u = $(if ($Bytes -ge 1e12) { 'it counts 1 TB as 1024 GB' } elseif ($Bytes -ge 1e9) { 'it counts 1 GB as 1024 MB' } else { 'it counts 1 MB as 1024 KB' })
    return ('Windows shows this as ' + (Format-IanitorDiskSize $Bytes) + ' (' + $u + ').')
}

function Get-IanitorStripSegments {
    # 1504: the bar's pieces by place: every partition, and the free space between and after them. Free pieces smaller
    # than -MinFree (default: 1% of the disk, at least 8 MB: the 1 MB alignment gaps) are left out. Overlapping
    # partitions (an MBR extended partition and the logical ones in it) are kept as they come.
    param($Disk, [double]$MinFree = -1)
    $size = [double](Get-IanitorDiskProp $Disk 'Size')
    $out = @()
    if ($size -le 0) { return $out }
    if ($MinFree -lt 0) { $MinFree = [Math]::Max([double]8MB, $size / 100) }   # [double]: an int first argument picks Max(Int32,Int32) and throws on disks over ~215 GB
    $parts = @(@(Get-IanitorDiskProp $Disk 'Partitions') | Where-Object { $_ } | Sort-Object { [double](Get-IanitorDiskProp $_ 'Offset') })
    $cur = [double]0
    foreach ($p in $parts) {
        $o = [double](Get-IanitorDiskProp $p 'Offset'); $s = [double](Get-IanitorDiskProp $p 'Size')
        if ($o - $cur -ge $MinFree) { $out += [pscustomobject]@{ Offset = $cur; Size = ($o - $cur); Part = $null; Free = $true } }
        $out += [pscustomobject]@{ Offset = $o; Size = $s; Part = $p; Free = $false }
        $cur = [Math]::Max($cur, $o + $s)
    }
    if ($parts.Count -and $size - $cur -ge $MinFree) { $out += [pscustomobject]@{ Offset = $cur; Size = ($size - $cur); Part = $null; Free = $true } }
    return $out
}

# ---------------------------------------------------------------------------
# Refusal words (1507): one set for every tool, always "the IanitorPE stick"
# ---------------------------------------------------------------------------

$script:IanitorWhyWords = @{
    stick = 'This is the IanitorPE stick.'
    source = 'IanitorPE was started from this disk.'
    running = 'This disk holds the running IanitorPE (X:).'
    system = 'This is the disk the running Windows started from.'
    nomedia = 'There is no card or disk in this drive.'
    outside = 'Outside IanitorPE only virtual test disks (VHD/VHDX) can be {0}.'
}
$script:IanitorDoneWords = @{ wipe = 'wiped'; test = 'tested'; copy = 'copied'; copyfrom = 'copied from'; copyto = 'copied to'
                              change = 'changed'; search = 'searched'; use = 'used' }

function Get-IanitorDoneWord([string]$Doing) {
    $w = $script:IanitorDoneWords[[string]$Doing]
    if ($w) { return [string]$w }
    if ($Doing) { return [string]$Doing }
    return 'used'
}

function Get-IanitorWhy {
    param([Parameter(Mandatory = $true)][string]$Reason, [string]$Doing = 'use')
    $t = [string]$script:IanitorWhyWords[$Reason]
    if (-not $t) { return '' }
    return ($t -f (Get-IanitorDoneWord $Doing))
}

function Get-IanitorStickWhy([string]$Where) {
    # Test-IanitorStickDisk's answer as the card's reason ('' stays '')
    if ($Where -notin @('stick', 'source', 'running')) { return '' }
    return (Get-IanitorWhy -Reason $Where)
}

function Get-IanitorRefusalLine {
    # the line outside the card. "Disk 1 cannot be wiped. It is the IanitorPE stick." / for an in-use reason (Get-
    # IanitorInUseText's words): "Disk 6 cannot be tested now: Effigi is copying from it (since 16:29)."
    param([int]$Number, [string]$Doing = 'use', [string]$Why = '')
    $head = 'Disk ' + $Number + ' cannot be ' + (Get-IanitorDoneWord $Doing)
    $w = ([string]$Why).Trim()
    if (-not $w) { return ($head + '.') }
    $m = [regex]::Match($w, '^In use: (.+?)\. (Wait until|You can go on)')
    if ($m.Success) { return ($head + ' now: ' + ($m.Groups[1].Value -replace '\bthis disk\b', 'it') + '.') }
    $w = $w -replace '^This is ', 'It is ' -replace '^This disk ', 'It ' -replace '\bthis disk\b', 'it'
    if (-not $w.EndsWith('.')) { $w += '.' }
    return ($head + '. ' + $w.Substring(0, 1).ToUpper() + $w.Substring(1))
}

# ---------------------------------------------------------------------------
# Hand-off check (1500 1501)
# ---------------------------------------------------------------------------

function Get-IanitorDiskKeyArg($Disk) {
    # Get-IanitorDiskKey as one safe command-line word (no spaces or quotes can reach the receiving tool's -DiskKey)
    return ((Get-IanitorDiskKey $Disk) -replace '[^A-Za-z0-9.:_-]', '_')
}

function Test-IanitorDiskKeyArg($Disk, [string]$DiskKey) {
    if (-not $DiskKey) { return $true }
    return ((Get-IanitorDiskKeyArg $Disk) -eq $DiskKey)
}

function Resolve-IanitorHandOff {
    # 1500 1501: the ONE rule for a disk handed over with -Disk N (and -DiskKey K): see the header
    param($Disks = @(), [int]$Number = -1, [string]$DiskKey = '', [string]$From = '', [string]$Doing = 'use', [scriptblock]$Why = $null)
    $r = [pscustomobject]@{ Asked = $Number; State = 'none'; Disk = $null; Chosen = $null; Why = ''; Line = ''; Bad = $false; Fold = $false; Key = '' }
    if ($Number -lt 0) { return $r }
    $who = $(if ($From) { Get-IanitorDiskToolName $From } else { '' })
    $all = @($Disks | Where-Object { $_ })
    $d = @($all | Where-Object { [int](Get-IanitorDiskProp $_ 'Number') -eq $Number })[0]
    if (-not $d) {
        $r.State = 'missing'; $r.Bad = $true
        $r.Line = 'Disk ' + $Number + $(if ($who) { ' (asked for by ' + $who + ')' } else { '' }) + ' is not here any more.'
        return $r
    }
    $r.Disk = $d; $r.Fold = $true; $r.Key = Get-IanitorDiskKey $d
    if (-not (Test-IanitorDiskKeyArg $d $DiskKey)) {
        $r.State = 'changed'; $r.Bad = $true
        $r.Why = 'Disk ' + $Number + ' is not the disk ' + $(if ($who) { $who + ' meant' } else { 'you came with' }) + ' any more (a disk was plugged in or out).'
        $there = @($all | Where-Object { (Get-IanitorDiskKeyArg $_) -eq $DiskKey })[0]
        if ($there) { $r.Why += (' It is disk ' + [int](Get-IanitorDiskProp $there 'Number') + ' now.') }
        $r.Line = $r.Why
        return $r
    }
    $w = ''; if ($Why) { $w = [string](& $Why $d) }
    if ($w) {
        $r.State = 'refused'; $r.Bad = $true; $r.Why = $w
        $r.Line = Get-IanitorRefusalLine -Number $Number -Doing $Doing -Why $w
        return $r
    }
    $r.State = 'chosen'; $r.Chosen = $d
    $r.Line = 'Disk ' + $Number + ' was chosen' + $(if ($who) { ' in ' + $who } else { '' }) + '. Compare its card with the real drive. "Change disk..." shows the other disks.'
    return $r
}

# ---------------------------------------------------------------------------
# Windows on a disk (1502; Viper's reading, cached per disk and letter)
# ---------------------------------------------------------------------------

$script:IanitorWinNames = @{}

function Get-IanitorWindowsOn {
    param([string[]]$Letters = @(), [string]$CacheKey = '', [switch]$NoHive)
    $out = @()
    foreach ($l in @($Letters | Where-Object { $_ })) {
        $u = ([string]$l).Substring(0, 1).ToUpper()
        if ($u -eq 'X') { continue }   # the running IanitorPE
        if (-not (Test-IanitorWinWindowsOn $u)) { continue }
        $cn = ''
        if (-not $NoHive) {
            # 289: one hive load per Windows, not one per refresh
            $ck = $CacheKey + '|' + $u
            if ($script:IanitorWinNames.ContainsKey($ck)) { $cn = $script:IanitorWinNames[$ck] } else { $cn = Read-IanitorWinComputerName $u; $script:IanitorWinNames[$ck] = $cn }
        }
        $out += [pscustomobject]@{ Letter = $u; ComputerName = [string]$cn }
    }
    return $out
}

function Get-IanitorWindowsLine {
    param($Windows = @())
    $bits = @(foreach ($w in @($Windows | Where-Object { $_ })) {
        $l = [string](Get-IanitorDiskProp $w 'Letter'); $cn = ([string](Get-IanitorDiskProp $w 'ComputerName')).Trim()
        if (-not $l) { continue }
        'Windows found on ' + $l + ':' + $(if ($cn) { ', computer name ' + $cn } else { '' })
    })
    return ($bits -join '; ')
}

function Test-IanitorSerialOk([string]$Serial) {
    # Viper's rule (Get-FgConfirmCode, 137C): 6+ letters/digits and not a placeholder
    $s = ($Serial -replace '[^A-Za-z0-9]', '').ToUpper()
    if ($s.Length -lt 6) { return $false }
    return -not ($s -match '^(0+|F+|1234567890.*|123456.*|DEFAULTSTRING|TOBEFILLEDBYOEM|NONE|UNKNOWN)$')
}

function Get-IanitorDiskProp($Obj, [string]$Name) {
    # a property that may be missing (hashtable or object); $null when it is not there
    if ($null -eq $Obj) { return $null }
    if ($Obj -is [hashtable]) { return $Obj[$Name] }
    $p = $Obj.PSObject.Properties[$Name]; if ($p) { return $p.Value }
    return $null
}

function Get-IanitorDiskKey {
    param($Disk)
    $u = ([string](Get-IanitorDiskProp $Disk 'UniqueId')).Trim()
    if ($u) { return ('u:' + $u) }
    $s = ([string](Get-IanitorDiskProp $Disk 'Serial')).Trim()
    if (Test-IanitorSerialOk $s) { return ('s:' + $s + '|' + [string](Get-IanitorDiskProp $Disk 'Size')) }
    return ('n:' + [string](Get-IanitorDiskProp $Disk 'Number'))
}

# ---------------------------------------------------------------------------
# In use (1426A)
# ---------------------------------------------------------------------------

$script:IanitorDiskTools = [ordered]@{
    'disk-general' = @{ Name = 'Disk Generalmajor'; Script = 'ianitor-disks-hardware.ps1'; Repo = 'owntools'; DiskParam = 'Disk'; Back = 'Back to Disk Generalmajor' }
    'effigi' = @{ Name = 'Effigi'; Script = 'ianitor-effigi.ps1'; Repo = 'owntools'; DiskParam = 'OldDisk'; Back = '' }
    'footgun' = @{ Name = 'Viper'; Script = 'ianitor-footgun.ps1'; Repo = 'footgun'; DiskParam = 'Disk'; Back = '' }
    'fakecheck' = @{ Name = 'Litmus (fake drive check)'; Script = 'ianitor-fakecheck.ps1'; Repo = 'owntools'; DiskParam = 'Disk'; Back = '' }
    'unformat' = @{ Name = 'Salvage (recover formatted disk)'; Script = 'ianitor-unformat.ps1'; Repo = 'owntools'; DiskParam = 'Disk'; Back = 'Recover files from the copy' }
    'testdisk' = @{ Name = 'TestDisk-I'; Script = 'ianitor-testdisk.ps1'; Repo = 'owntools'; DiskParam = 'Disk'; Back = 'Find lost partitions on the copy' }
}

function Get-IanitorDiskToolName([string]$Tool) {
    $t = $script:IanitorDiskTools[[string]$Tool]
    if ($t) { return [string]$t.Name }
    return [string]$Tool
}

function Get-IanitorInUseDir {
    $d = [string]$env:IANITOR_INUSE_DIR
    if (-not $d) { $d = Join-Path ([IO.Path]::GetTempPath()) 'ianitor-inuse' }
    return $d
}

function Get-IanitorInUseFile([string]$Tool, [int]$Number) {
    $safe = ([string]$Tool -replace '[^A-Za-z0-9_-]', '')
    return (Join-Path (Get-IanitorInUseDir) ('disk' + $Number + '-' + $safe + '.json'))
}

function Set-IanitorDiskInUse {
    param([Parameter(Mandatory = $true)][string]$Tool, [Parameter(Mandatory = $true)][string]$Doing, [bool]$Writes = $false,
          [Parameter(Mandatory = $true)]$Disk, [int]$ProcessId = $PID, [DateTime]$Since = [DateTime]::MinValue)
    if ($Since -eq [DateTime]::MinValue) { $Since = Get-Date }
    $dir = Get-IanitorInUseDir
    if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Force -Path $dir) }
    $n = [int](Get-IanitorDiskProp $Disk 'Number')
    $note = [ordered]@{ Tool = $Tool; ToolName = (Get-IanitorDiskToolName $Tool); Doing = $Doing; Writes = [bool]$Writes
                        Number = $n; UniqueId = ([string](Get-IanitorDiskProp $Disk 'UniqueId')).Trim(); Serial = ([string](Get-IanitorDiskProp $Disk 'Serial')).Trim()
                        Pid = $ProcessId; Since = $Since.ToString('o') }
    $f = Get-IanitorInUseFile $Tool $n
    $tmp = $f + '.tmp'
    [IO.File]::WriteAllText($tmp, ($note | ConvertTo-Json -Compress), (New-Object Text.ASCIIEncoding))
    Move-Item -LiteralPath $tmp -Destination $f -Force
    return $f
}

function Clear-IanitorDiskInUse {
    param([Parameter(Mandatory = $true)][string]$Tool, [Parameter(Mandatory = $true)][int]$Number, [int]$ProcessId = $PID, [switch]$Force)
    $f = Get-IanitorInUseFile $Tool $Number
    if (-not (Test-Path -LiteralPath $f)) { return }
    if (-not $Force) {
        $n = $null; try { $n = [IO.File]::ReadAllText($f) | ConvertFrom-Json } catch { }
        if ($n -and [int]$n.Pid -ne $ProcessId) { return }   # another run of the same tool wrote it: not ours
    }
    try { Remove-Item -LiteralPath $f -Force -ErrorAction Stop } catch { }
}

function Test-IanitorProcessAlive {
    # the process is there and started no later than the note (a PID used again by a newer process = gone)
    param([int]$ProcessId, [DateTime]$Since = [DateTime]::MaxValue)
    if ($ProcessId -le 0) { return $false }
    $p = $null; try { $p = Get-Process -Id $ProcessId -ErrorAction Stop } catch { return $false }
    if ($Since -ne [DateTime]::MaxValue) {
        try { if ($p.StartTime -gt $Since.AddSeconds(2)) { return $false } } catch { }
    }
    return $true
}

function Get-IanitorDiskInUse {
    param($Disk = $null, [int]$ExceptProcessId = 0)
    $dir = Get-IanitorInUseDir
    $out = @()
    if (-not (Test-Path -LiteralPath $dir)) { return $out }
    foreach ($f in @(Get-ChildItem -LiteralPath $dir -Filter 'disk*.json' -File -ErrorAction SilentlyContinue)) {
        $n = $null; try { $n = [IO.File]::ReadAllText($f.FullName) | ConvertFrom-Json } catch { continue }
        if (-not $n) { continue }
        $since = [DateTime]::MaxValue
        try { $since = [DateTime]::Parse([string]$n.Since, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime() } catch { }
        if (-not (Test-IanitorProcessAlive -ProcessId ([int]$n.Pid) -Since $since)) {
            try { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop } catch { }
            continue
        }
        if ($ExceptProcessId -and [int]$n.Pid -eq $ExceptProcessId) { continue }
        if ($null -ne $Disk) {
            if ([int]$n.Number -ne [int](Get-IanitorDiskProp $Disk 'Number')) { continue }
            $u = ([string](Get-IanitorDiskProp $Disk 'UniqueId')).Trim(); $s = ([string](Get-IanitorDiskProp $Disk 'Serial')).Trim()
            if ($u -and [string]$n.UniqueId -and $u -ne [string]$n.UniqueId) { continue }   # the number is now another disk
            if (-not ($u -and [string]$n.UniqueId) -and $s -and [string]$n.Serial -and $s -ne [string]$n.Serial) { continue }
        }
        $n | Add-Member -NotePropertyName SinceTime -NotePropertyValue $since -Force
        $out += $n
    }
    return $out
}

function Test-IanitorInUseWipe {
    # 1509: a note that says the disk is being wiped (Viper's, or any tool's "wiping ...")
    param($Notes = @())
    return [bool]@($Notes | Where-Object { $_ -and ([string]$_.Tool -eq 'footgun' -or [string]$_.Doing -like 'wiping*') }).Count
}

function Get-IanitorInUseText {
    param($Disk, [bool]$ForWriting = $true, [int]$ExceptProcessId = 0, $Notes = $null, [string]$ReadWord = '')
    if ($null -eq $Notes) { $Notes = @(Get-IanitorDiskInUse -Disk $Disk -ExceptProcessId $ExceptProcessId) }
    $Notes = @($Notes | Where-Object { $_ })
    if (-not $Notes.Count) { return '' }
    $bits = @(); $wipeBits = @(); $otherBits = @()
    foreach ($n in $Notes) {
        $t = $n.SinceTime; if (-not ($t -is [DateTime])) { try { $t = [DateTime]::Parse([string]$n.Since, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime() } catch { $t = $null } }
        $when = ''
        if ($t -is [DateTime] -and $t -ne [DateTime]::MaxValue) {
            $inv = [Globalization.CultureInfo]::InvariantCulture
            $when = ' (since ' + $(if ($t.Date -eq (Get-Date).Date) { $t.ToString('HH:mm', $inv) } else { $t.ToString('d MMM HH:mm', $inv) }) + ')'
        }
        $nm = $(if ($n.ToolName) { [string]$n.ToolName } else { Get-IanitorDiskToolName ([string]$n.Tool) })
        $bits += ($nm + ' is ' + [string]$n.Doing + $when)
        if (Test-IanitorInUseWipe @($n)) { $wipeBits += $bits[-1] } else { $otherBits += $bits[-1] }
    }
    $what = ($bits -join '; ')
    if ($ForWriting) { return ('In use: ' + $what + '. Wait until it has finished.') }
    if ($wipeBits.Count) {
        # 1509: a reading tool on a disk being wiped: say what it means, not only that it is in use
        $rw = $(if ($ReadWord) { 'what you ' + $ReadWord } else { 'what is read' })
        return (($wipeBits -join '; ') + ': ' + $rw + ' will be partly or wholly erased.' + $(if ($otherBits.Count) { ' Also in use: ' + ($otherBits -join '; ') + '.' } else { '' }))
    }
    $w = @($Notes | Where-Object { $_.Writes }).Count
    return ('In use: ' + $what + '. You can go on' + $(if ($w) { ', but the data on it can change while it is read.' } else { '; both will be slower.' }))
}

$script:IanitorDoingWords = @{
    format = 'formatting a partition on this disk'; resize = 'resizing a partition on this disk'; delete = 'deleting a partition on this disk'
    chkdsk = 'repairing a partition on this disk (chkdsk /f)'; newpart = 'making a partition on this disk'; init = 'setting up this disk (a new partition table)'
    offline = 'taking this disk offline'; readonly = 'changing whether this disk can be written'; restore = 'writing a saved partition table back to this disk'
    search = 'searching this disk for lost partitions'; writetable = 'writing a partition table to this disk'
}

function Get-IanitorDoingText([string]$What) {
    # 1503: the words of an in-use note, so every tool says the same about the same work
    $t = [string]$script:IanitorDoingWords[$What]
    if ($t) { return $t }
    return 'working on this disk'
}

function Invoke-IanitorDiskWork {
    # 1503: a change made from the tool's own process (Disk Generalmajor's format, resize, chkdsk /f, table restore;
    # TestDisk-I writing a table): the note is written first and removed in finally, also when the block throws
    param([Parameter(Mandatory = $true)][string]$Tool, [Parameter(Mandatory = $true)]$Disk, [string]$What = '', [string]$Doing = '',
          $Writes = $null, [Parameter(Mandatory = $true)][scriptblock]$ScriptBlock)
    if (-not $Doing) { $Doing = Get-IanitorDoingText $What }
    if ($null -eq $Writes) { $Writes = ($What -ne 'search') }
    $n = [int](Get-IanitorDiskProp $Disk 'Number')
    $noted = $false
    try { [void](Set-IanitorDiskInUse -Tool $Tool -Doing $Doing -Writes ([bool]$Writes) -Disk $Disk); $noted = $true } catch { }
    try { return (& $ScriptBlock) }
    finally { if ($noted) { try { Clear-IanitorDiskInUse -Tool $Tool -Number $n } catch { } } }
}

function Set-IanitorDisksChanged {
    # 1511: "a disk was changed" for a tool that stays open (Disk Generalmajor re-reads when it sees a newer one)
    param([Parameter(Mandatory = $true)][string]$Tool, [int]$Number = -1)
    $dir = Get-IanitorInUseDir
    try {
        if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Force -Path $dir) }
        $f = Join-Path $dir 'changed-disks.json'
        $j = [ordered]@{ Tool = $Tool; Number = $Number; When = (Get-Date).ToString('o') } | ConvertTo-Json -Compress
        [IO.File]::WriteAllText(($f + '.tmp'), $j, (New-Object Text.ASCIIEncoding))
        Move-Item -LiteralPath ($f + '.tmp') -Destination $f -Force
    } catch { }
}

function Get-IanitorDisksChanged {
    param([DateTime]$Since = [DateTime]::MinValue)
    $f = Join-Path (Get-IanitorInUseDir) 'changed-disks.json'
    if (-not (Test-Path -LiteralPath $f)) { return $null }
    try {
        $j = [IO.File]::ReadAllText($f) | ConvertFrom-Json
        $w = [DateTime]::Parse([string]$j.When, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime()
        if ($w -le $Since) { return $null }
        return [pscustomobject]@{ Tool = [string]$j.Tool; Number = [int]$j.Number; When = $w }
    } catch { return $null }
}

# ---------------------------------------------------------------------------
# Hand-off (1427A 1428A)
# ---------------------------------------------------------------------------

function Get-IanitorDiskToolScript([string]$Tool) {
    $t = $script:IanitorDiskTools[[string]$Tool]
    if (-not $t) { return '' }
    $here = $PSScriptRoot
    $tries = @((Join-Path $here $t.Script), (Join-Path (Join-Path (Split-Path -Parent $here) $t.Repo) $t.Script))
    foreach ($p in $tries) { if (Test-Path -LiteralPath $p) { return (Get-Item -LiteralPath $p).FullName } }
    return ''
}

function Get-IanitorScriptParams([string]$Script) {
    # the parameter names the script declares (its param block), lower case; @() when it cannot be read
    $names = @()
    try {
        $tok = $null; $err = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($Script, [ref]$tok, [ref]$err)
        if ($ast.ParamBlock) { foreach ($p in $ast.ParamBlock.Parameters) { $names += ([string]$p.Name.VariablePath.UserPath).ToLowerInvariant() } }
    } catch { }
    return $names
}

function Get-IanitorDiskToolArgs {
    param([Parameter(Mandatory = $true)][string]$Tool, [int]$Disk = -1, [string]$DiskKey = '', [string]$From = '', [int]$FromPid = 0, [string]$Script = '')
    $t = $script:IanitorDiskTools[[string]$Tool]
    if (-not $t) { throw ('Not a disk tool: ' + $Tool) }
    if (-not $Script) { $Script = Get-IanitorDiskToolScript $Tool }
    $has = @(); if ($Script -and (Test-Path -LiteralPath $Script)) { $has = @(Get-IanitorScriptParams $Script) }
    $a = @(); $dropped = @()
    $want = @()
    if ($Disk -ge 0) { $want += , @([string]$t.DiskParam, [string]$Disk) }
    # 1501: the disk's key with its number (one word: Get-IanitorDiskKeyArg); only with a disk
    if ($Disk -ge 0 -and $DiskKey) { $want += , @('DiskKey', ($DiskKey -replace '[^A-Za-z0-9.:_-]', '_')) }
    if ($From) { $want += , @('From', $From) }
    if ($FromPid -gt 0) { $want += , @('FromPid', [string]$FromPid) }
    foreach ($w in $want) {
        if ($has -contains $w[0].ToLowerInvariant()) { $a += ('-' + $w[0]); $a += $w[1] } else { $dropped += $w[0] }
    }
    return @{ Script = $Script; Args = $a; Dropped = $dropped }
}

function Start-IanitorDiskTool {
    param([Parameter(Mandatory = $true)][string]$Tool, [int]$Disk = -1, [string]$DiskKey = '', [string]$From = '')
    $s = Get-IanitorDiskToolScript $Tool
    if (-not $s) { throw ((Get-IanitorDiskToolName $Tool) + ' is not on this stick.') }
    $r = Get-IanitorDiskToolArgs -Tool $Tool -Disk $Disk -DiskKey $DiskKey -From $From -FromPid $(if ($From) { $PID } else { 0 }) -Script $s
    return (Start-IanitorWinScript -Script $r.Script -Arguments $r.Args)
}

function Get-IanitorBackText([string]$Tool) {
    $t = $script:IanitorDiskTools[[string]$Tool]
    if ($t) { return [string]$t.Back }
    return ''
}

# ---------------------------------------------------------------------------
# What changed (1428A)
# ---------------------------------------------------------------------------

function Get-IanitorPartCount($Disk) {
    $c = Get-IanitorDiskProp $Disk 'PartitionCount'
    if ($null -ne $c) { return [int]$c }
    return @(@(Get-IanitorDiskProp $Disk 'Partitions') | Where-Object { $_ }).Count
}

function Compare-IanitorDiskLists {
    param($Before = @(), $After = @())
    $Before = @($Before | Where-Object { $_ }); $After = @($After | Where-Object { $_ })
    $old = @{}; foreach ($d in $Before) { $old[(Get-IanitorDiskKey $d)] = $d }
    $new = @{}; foreach ($d in $After) { $new[(Get-IanitorDiskKey $d)] = $d }
    $what = {
        param($d)
        $m = ([string](Get-IanitorDiskProp $d 'Model')).Trim(); $sz = [double](Get-IanitorDiskProp $d 'Size')
        $bits = @(); if ($m) { $bits += $m }; if ($sz -gt 0) { $bits += (Format-IanitorDiskSize $sz) }
        if ($bits.Count) { return (' (' + ($bits -join ', ') + ')') } else { return '' }
    }
    $lines = @()
    foreach ($d in @($After | Sort-Object { [int](Get-IanitorDiskProp $_ 'Number') })) {
        $k = Get-IanitorDiskKey $d; $n = [int](Get-IanitorDiskProp $d 'Number')
        if (-not $old.ContainsKey($k)) { $lines += ('Disk ' + $n + ' was plugged in' + (& $what $d)); continue }
        $o = $old[$k]
        $on = [int](Get-IanitorDiskProp $o 'Number')
        if ($on -ne $n) { $lines += ('Disk ' + $on + ' is now disk ' + $n) }
        $pc = Get-IanitorPartCount $d
        if ((Get-IanitorPartCount $o) -ne $pc) { $lines += ('Disk ' + $n + ' now has ' + $(if ($pc -eq 0) { 'no partitions' } elseif ($pc -eq 1) { '1 partition' } else { [string]$pc + ' partitions' })) }
        $wasOff = [bool](Get-IanitorDiskProp $o 'IsOffline'); $isOff = [bool](Get-IanitorDiskProp $d 'IsOffline')
        if ($wasOff -ne $isOff) { $lines += ('Disk ' + $n + $(if ($isOff) { ' went offline' } else { ' is online again' })) }
        $os = [double](Get-IanitorDiskProp $o 'Size'); $ns = [double](Get-IanitorDiskProp $d 'Size')
        if ($os -lt 1MB -and $ns -ge 1MB) { $lines += ('Disk ' + $n + ' now holds a card or disk of ' + (Format-IanitorDiskSize $ns)) }
        elseif ($os -ge 1MB -and $ns -lt 1MB) { $lines += ('Disk ' + $n + ' is empty now (the card or disk was taken out)') }
    }
    foreach ($d in @($Before | Sort-Object { [int](Get-IanitorDiskProp $_ 'Number') })) {
        if (-not $new.ContainsKey((Get-IanitorDiskKey $d))) { $lines += ('Disk ' + [int](Get-IanitorDiskProp $d 'Number') + ' was removed' + (& $what $d)) }
    }
    return $lines
}
