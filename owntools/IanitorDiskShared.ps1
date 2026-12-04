<#
  IanitorDiskShared.ps1 - the disk suite's shared LOGIC (1421A 1425A 1426A 1427A 1428A 1429A, 4 Dec 2026). PURE
  LIBRARY: dot-source it at the top level of a script; it runs nothing on load and has no window code (the window
  parts are in IanitorDiskCard.ps1). PowerShell 5.1, ASCII only. No hard X:\ paths (1429A): temp files go under
  [IO.Path]::GetTempPath(), scripts are found beside $PSScriptRoot. Every call that only works on Windows is in a
  function whose name has "Win" in it (Get-IanitorWin*, Test-IanitorWin*, Start-IanitorWin*), so a Linux front end
  can replace those few and keep the rest.
  Ships at X:\Windows\Web\Ianitor\ beside IanitorCommon.ps1 (in the repo: owntools\).

  API
  ---
  The IanitorPE stick (ONE rule for every tool; Footgun's two-way rule, 253):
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
    Format-IanitorDiskSize -Bytes <n>           '931.5 GB' (Effigi's sizes: 1 decimal for GB and TB)
    Test-IanitorSerialOk -Serial <s>            a real serial (6+ letters/digits, not a placeholder; Footgun 137C)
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
    Get-IanitorInUseText -Disk <d> -ForWriting <bool> [-ExceptProcessId <pid>] [-Notes <notes>]
                                                '' = free. Writing: "In use: Effigi is copying from this disk (since
                                                14:02). Wait until it has finished." Reading: "In use: ... (since 14:02).
                                                You can go on; ..." (a warning).
    Test-IanitorProcessAlive -ProcessId <pid> [-Since <DateTime>]
  Hand-off (1427A 1428A): tools disk-general, effigi, footgun, fakecheck, unformat, testdisk
    Get-IanitorDiskToolName -Tool <t>           'Disk General', 'Effigi', 'Footgun', 'Fake drive check', ...
    Get-IanitorDiskToolScript -Tool <t>         the script's full path ('' = not on this stick): beside this file,
                                                then the repo folders (owntools\, footgun\)
    Get-IanitorDiskToolArgs -Tool <t> [-Disk <n>] [-From <sender>] [-FromPid <pid>] [-Script <path>]
                                                -> @{ Script; Args (for -File, quoted); Dropped } with -Disk N
                                                (Effigi: -OldDisk N). A parameter the target script does not declare is
                                                left out (and named in Dropped), so a tool not yet taught -Disk opens
                                                with nothing chosen instead of failing.
    Start-IanitorDiskTool -Tool <t> [-Disk <n>] [-From <sender>]
                                                starts it (hidden console) and returns the Process ($null + throws when
                                                the script is missing); passes -FromPid $PID when the target takes it
    Get-IanitorBackText -Tool <sender>          the one button Effigi offers when done (1427A): testdisk 'Find lost
                                                partitions on the copy', unformat 'Recover files from the copy',
                                                disk-general 'Back to Disk General'; '' = none
  Changes (1428A):
    Compare-IanitorDiskLists -Before <disks> -After <disks>
                                                plain lines: "Disk 3 was plugged in (SanDisk Ultra, 29.8 GB)", "Disk 2
                                                was removed (...)", "Disk 2 now has 3 partitions", "Disk 4 went
                                                offline". Disks: objects with Number, Model, Size, UniqueId, Serial,
                                                Partitions (or PartitionCount), IsOffline.
  Windows-only (the only ones): Get-IanitorWinStickLetterHits, Get-IanitorWinPeSourceLetter,
    Get-IanitorWinLetterDisks, Get-IanitorWinDiskLetters, Get-IanitorWinDisks, Get-IanitorWinMediaMap,
    Test-IanitorWinIsPe, Start-IanitorWinScript.
#>

# ---------------------------------------------------------------------------
# Windows-only calls (1429A: nowhere else in this file)
# ---------------------------------------------------------------------------

function Test-IanitorWinIsPe { return (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT') }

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
    $ps = Join-Path $PSHOME 'powershell.exe'
    $all = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $Script + '"')) + @($Arguments)
    return (Start-Process -FilePath $ps -WindowStyle Hidden -PassThru -ArgumentList $all)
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

function Format-IanitorDiskSize([double]$Bytes) {
    if ($Bytes -ge 1TB) { return ('{0:N1} TB' -f ($Bytes / 1TB)) }
    if ($Bytes -ge 1GB) { return ('{0:N1} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N0} MB' -f ($Bytes / 1MB)) }
    return ('{0:N0} KB' -f ($Bytes / 1KB))
}

function Test-IanitorSerialOk([string]$Serial) {
    # Footgun's rule (Get-FgConfirmCode, 137C): 6+ letters/digits and not a placeholder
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
    'disk-general' = @{ Name = 'Disk General'; Script = 'ianitor-disks-hardware.ps1'; Repo = 'owntools'; DiskParam = 'Disk'; Back = 'Back to Disk General' }
    'effigi' = @{ Name = 'Effigi'; Script = 'ianitor-effigi.ps1'; Repo = 'owntools'; DiskParam = 'OldDisk'; Back = '' }
    'footgun' = @{ Name = 'Footgun'; Script = 'ianitor-footgun.ps1'; Repo = 'footgun'; DiskParam = 'Disk'; Back = '' }
    'fakecheck' = @{ Name = 'Fake drive check'; Script = 'ianitor-fakecheck.ps1'; Repo = 'owntools'; DiskParam = 'Disk'; Back = '' }
    'unformat' = @{ Name = 'Recover formatted disk'; Script = 'ianitor-unformat.ps1'; Repo = 'owntools'; DiskParam = 'Disk'; Back = 'Recover files from the copy' }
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

function Get-IanitorInUseText {
    param($Disk, [bool]$ForWriting = $true, [int]$ExceptProcessId = 0, $Notes = $null)
    if ($null -eq $Notes) { $Notes = @(Get-IanitorDiskInUse -Disk $Disk -ExceptProcessId $ExceptProcessId) }
    $Notes = @($Notes | Where-Object { $_ })
    if (-not $Notes.Count) { return '' }
    $bits = @()
    foreach ($n in $Notes) {
        $t = $n.SinceTime; if (-not ($t -is [DateTime])) { try { $t = [DateTime]::Parse([string]$n.Since, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime() } catch { $t = $null } }
        $when = ''
        if ($t -is [DateTime] -and $t -ne [DateTime]::MaxValue) {
            $inv = [Globalization.CultureInfo]::InvariantCulture
            $when = ' (since ' + $(if ($t.Date -eq (Get-Date).Date) { $t.ToString('HH:mm', $inv) } else { $t.ToString('d MMM HH:mm', $inv) }) + ')'
        }
        $nm = $(if ($n.ToolName) { [string]$n.ToolName } else { Get-IanitorDiskToolName ([string]$n.Tool) })
        $bits += ($nm + ' is ' + [string]$n.Doing + $when)
    }
    $what = ($bits -join '; ')
    if ($ForWriting) { return ('In use: ' + $what + '. Wait until it has finished.') }
    $w = @($Notes | Where-Object { $_.Writes }).Count
    return ('In use: ' + $what + '. You can go on' + $(if ($w) { ', but what is read may change while it works.' } else { '; both will be slower.' }))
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
    param([Parameter(Mandatory = $true)][string]$Tool, [int]$Disk = -1, [string]$From = '', [int]$FromPid = 0, [string]$Script = '')
    $t = $script:IanitorDiskTools[[string]$Tool]
    if (-not $t) { throw ('Not a disk tool: ' + $Tool) }
    if (-not $Script) { $Script = Get-IanitorDiskToolScript $Tool }
    $has = @(); if ($Script -and (Test-Path -LiteralPath $Script)) { $has = @(Get-IanitorScriptParams $Script) }
    $a = @(); $dropped = @()
    $want = @()
    if ($Disk -ge 0) { $want += , @([string]$t.DiskParam, [string]$Disk) }
    if ($From) { $want += , @('From', $From) }
    if ($FromPid -gt 0) { $want += , @('FromPid', [string]$FromPid) }
    foreach ($w in $want) {
        if ($has -contains $w[0].ToLowerInvariant()) { $a += ('-' + $w[0]); $a += $w[1] } else { $dropped += $w[0] }
    }
    return @{ Script = $Script; Args = $a; Dropped = $dropped }
}

function Start-IanitorDiskTool {
    param([Parameter(Mandatory = $true)][string]$Tool, [int]$Disk = -1, [string]$From = '')
    $s = Get-IanitorDiskToolScript $Tool
    if (-not $s) { throw ((Get-IanitorDiskToolName $Tool) + ' is not on this stick.') }
    $r = Get-IanitorDiskToolArgs -Tool $Tool -Disk $Disk -From $From -FromPid $(if ($From) { $PID } else { 0 }) -Script $s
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
