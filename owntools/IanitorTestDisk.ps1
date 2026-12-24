<#
  IanitorTestDisk.ps1 - the engine for TestDisk-I, TestDisk in an Ianitor window (Erlend 4 Dec 2026: "A with a
  roadmap to do B or C"; answers 1390B 1391A 1392A 1393A 1394A 1395B 1396B 1397A 1398A).

  PURE LIBRARY - dot-source it after IanitorPartBackup.ps1; no window code, runs nothing on load. PowerShell 5.1,
  ASCII only.

  How TestDisk is driven (the TestDisk skin study's FINDINGS.md, 4 Dec):
  - TestDisk (our build of upstream git 02941e1) is NOT changed. It runs in its scripted mode, "testdisk_win.exe /log /cmd <device> <commands>",
    one run per job, each in a fresh folder, so its testdisk.log there belongs to that run alone.
  - What it found is read from that log (Read-TdLog). Its screen output (stdout, curses escape codes) is only read
    for the progress percent ("Analyse cylinder 12/65: 18%"), never for results.
  - Only the command strings in $script:TdCommands run: each was tried on test images. Others can wait for a key
    (boot,dump hung). Every job has a time limit except the deeper search, which the user can stop.
  - In scripted mode only the FIRST find can be listed before writing (TestDisk's ask_structure_cli, intrface.c),
    and a write writes exactly the table TestDisk proposes (its interface_write() block). Anything else is the full
    TestDisk's job.
  - Writes: the disk is taken offline while TestDisk (or this file) writes, as Restore-IanitorPartTable does (558A),
    and brought back online after, with Windows told to read it again.
  - 1394A: on a GPT disk TestDisk's scripted mode does not reach its boot sector menu when the NTFS boot sector is
    broken. Repair-TdNtfsBoot does that one step itself: it copies NTFS's own backup boot sector (the partition's
    last sector) over the broken one, after checking the backup, saving both sectors first, and reading it back.
    On an MBR disk TestDisk does it ("advanced,<n>,boot,noconfirm,backupntfs", tested).

  Get-TdExe [-Exe <path>]                         testdisk_win.exe on the stick, or ''
  Get-TdDevice -Kind disk|image -Number n -Source p   what TestDisk is given: an image's full path, /dev/sdX for disk n
  Get-TdCommand -Job <job> [-Table gpt|mbr|''] [-Part n]   the tested command string for a job
  Start-TdJob -Exe -Device -Job -WorkRoot [-Table] [-Part]   -> job object; Test-TdJob, Stop-TdJob, Get-TdProgress
  Read-TdLog -Path <testdisk.log>                 -> what TestDisk wrote: table type, current, finds, proposed, files
  Compare-TdTables -A <parts> -B <parts>          -> $true when both hold the same partitions (start and size)
  Get-TdNtfsBootState -Target -Start -Length [-Sector]   -> @{ Primary; Backup; Why } (read only)
  Repair-TdNtfsBoot -Target -Start -Length [-Sector] -SaveDir [-DiskNumber n]   -> @{ Ok; Message }
  Get-TdMftState -Target -Start -Length [-Sector]  1553A: do the MFT and its mirror differ? (read only)
  Get-TdMftPlan -Exe -Device -WorkRoot -Table -Part   the dry run (patch 05): which copy is trusted, what is copied
  Repair-TdMft -Exe -Device -WorkRoot -Table -Part -Target -Start -Length -Plan -SaveDir [-DiskNumber n]   -> @{ Ok; Message }
  Read-TdBsLog / Get-TdBsPlan -Path [-Sector]      1556A (patch 06): what a rebuildbs dry run worked out and which files it could read
  Save-TdBootSectors -Target -Start -Length -SaveDir   the boot sector and its backup, saved before the rebuilt one is written
  Start-TdJob ... -CopyDest <folder> -CopyPaths <paths>   1557B (patch 07): copy the chosen paths (copyfirst/copydeep/copypart), or undelete
                                                   the chosen inode numbers (copydel) into the folder; Read-TdCopyLog says what became of each
  Get-TdDiskOfFolder -Folder                       the disk number a folder lives on, or $null
  Enter-TdWrite / Exit-TdWrite -DiskNumber n      offline before a write, online + reread after
  Set-TdGptDiskGuid -Target [-Sector] [-SaveDir] [-DiskNumber n]   1434A: a fresh disk GUID where TestDisk left zero
  Get-TdConsoleColors                              1395B: the console colour table for the full TestDisk
  Set-TdConsoleLook -Title t / Start-TdConsole -Exe -Title -LogDir   the full TestDisk or PhotoRec in that look
#>

$script:TdInv = [System.Globalization.CultureInfo]::InvariantCulture

# job -> command (format: {0} = the partition-table prefix, {1} = the partition number). Every one tried on images.
$script:TdCommands = @{
    quick     = '{0}analyze'                              # current table + Quick Search; nothing written
    deeper    = '{0}analyze,search'                       # + Deeper Search
    list      = '{0}analyze,list'                         # the files at the top of the first find
    listdeep  = '{0}analyze,search,list'
    write     = '{0}analyze,{2}noconfirm,write'           # writes what Quick Search proposes; {2}: 1554A status,N,D for finds left out
    writedeep = '{0}analyze,search,{2}noconfirm,write'    # writes what Deeper Search proposes
    partlist  = '{0}advanced,{1},list'                    # the files at the top of partition n of the current table
    mendmbr   = '{0}advanced,{1},boot,noconfirm,backupntfs'   # MBR: NTFS backup boot sector over the boot sector
    mftdry    = '{0}advanced,{1},boot,repairmft'              # 1553A (patch 05): logs what it found; writes nothing
    mftfix    = '{0}advanced,{1},boot,noconfirm,repairmft'    # 1553A (patch 05): makes the repair it logged
    bsdry     = '{0}advanced,{1},boot,rebuildbs,list'         # 1556A (patch 06): works out a new boot sector, lists the files with it; writes nothing
    bsfix     = '{0}advanced,{1},boot,rebuildbs,noconfirm,write'   # 1556A (patch 06): the same search, then writes the boot sector and its backup
    # 1557B (patch 07): the paths in TESTDISK_COPY_LIST are copied to TESTDISK_COPY_DEST; the disk read is not written
    copyfirst = '{0}analyze,list,fullpathname,copychosen'          # from the first find (before the table is written)
    copydeep  = '{0}analyze,search,list,fullpathname,copychosen'
    copypart  = '{0}advanced,{1},list,fullpathname,copychosen'     # from partition n of the current table (also deleted FAT files, by name)
    deleted   = '{0}advanced,{1},undelete'                         # NTFS: the list of deleted files (inode numbers)
    deletedls = '{0}advanced,{1},list'                             # FAT and others: the list shows deleted files marked X
    copydel   = '{0}advanced,{1},undelete,undeletechosen'          # NTFS: undelete the inode numbers in the list into the destination
}
# seconds; 0 = no limit (the deeper search can take hours; the user can stop it)
$script:TdTimeouts = @{ quick = 1800; deeper = 0; list = 900; listdeep = 0; write = 1800; writedeep = 0; partlist = 900; mendmbr = 300; mftdry = 300; mftfix = 300; bsdry = 0; bsfix = 0
                      copyfirst = 0; copydeep = 0; copypart = 0; deleted = 3600; deletedls = 900; copydel = 0 }   # bsdry/bsfix search the whole partition for the MFT: no limit, the user can stop the dry run

function Get-TdExe([string]$Exe = '') {
    if ($Exe -and (Test-Path -LiteralPath $Exe)) { return $Exe }
    foreach ($p in @((Join-Path $env:SystemDrive 'Program Files\TestDisk\testdisk_win.exe'), 'X:\Program Files\TestDisk\testdisk_win.exe')) {
        if (Test-Path -LiteralPath $p) { return $p }
    }
    return ''
}

function Get-TdDevice {
    # TestDisk's Windows build (Cygwin) names disk 0 /dev/sda, disk 1 /dev/sdb ... An image file goes by its full path.
    param([string]$Kind, [int]$Number = -1, [string]$Source = '')
    if ($Kind -eq 'image') { return [System.IO.Path]::GetFullPath($Source) }
    if ($Number -lt 0 -or $Number -gt 25) { return '' }
    return ('/dev/sd' + [char](97 + $Number))
}

function Get-TdCommand {
    # -Drop: 1554A (patch 03): the numbers (as on TestDisk's "structure N" lines) of the finds left out; each is set to D
    param([Parameter(Mandatory = $true)][string]$Job, [string]$Table = '', [int]$Part = 1, [int[]]$Drop = @())
    if (-not $script:TdCommands.ContainsKey($Job)) { throw ('No tested TestDisk command for "' + $Job + '".') }
    $pre = ''
    if ($Table -eq 'gpt') { $pre = 'partition_gpt,' } elseif ($Table -eq 'mbr') { $pre = 'partition_i386,' }
    $st = ''
    foreach ($n in @($Drop)) { if ($n -gt 0) { $st += ('status,' + $n + ',D,') } }
    return ($script:TdCommands[$Job] -f $pre, $Part, $st)
}

function Start-TdJob {
    # one TestDisk run in a new folder under $WorkRoot. Returns the job: Proc, Dir, Log, Screen, Job, Command, Started.
    param([Parameter(Mandatory = $true)][string]$Exe, [Parameter(Mandatory = $true)][string]$Device,
          [Parameter(Mandatory = $true)][string]$Job, [Parameter(Mandatory = $true)][string]$WorkRoot,
          [string]$Table = '', [int]$Part = 1, [int[]]$Drop = @(), [string]$CopyDest = '', [string[]]$CopyPaths = @())
    $cmd = Get-TdCommand -Job $Job -Table $Table -Part $Part -Drop $Drop
    $dir = Join-Path $WorkRoot ('run-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + $Job + '-' + [guid]::NewGuid().ToString('N').Substring(0, 4))
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    # 1557B (patch 07): where the chosen files go, and which they are (one path per line, UTF-8 without BOM: TestDisk reads bytes)
    $copyList = ''
    if ($CopyDest) {
        $copyList = Join-Path $dir 'copylist.txt'
        [System.IO.File]::WriteAllText($copyList, ((@($CopyPaths) -join "`n") + "`n"), (New-Object System.Text.UTF8Encoding($false)))
    }
    $screen = Join-Path $dir 'screen.txt'
    $dev = $Device; if ($dev -match '\s') { $dev = '"' + $dev + '"' }
    # testdisk_win.exe asks for elevation in its manifest. In the PE everything already runs as administrator; on the
    # laptop (tests on image files) RunAsInvoker lets it start without. Set for this one start only.
    # 1555A (patch 04): TestDisk writes one status line a second to this file, and stops tidily when <file>.stop exists
    $status = Join-Path $dir 'status.txt'
    $old = $env:__COMPAT_LAYER; $env:__COMPAT_LAYER = 'RunAsInvoker'
    $oldSt = $env:TESTDISK_STATUS_FILE; $env:TESTDISK_STATUS_FILE = $status
    $oldD = $env:TESTDISK_COPY_DEST; $oldL = $env:TESTDISK_COPY_LIST
    if ($CopyDest) { $env:TESTDISK_COPY_DEST = $CopyDest; $env:TESTDISK_COPY_LIST = $copyList } else { Remove-Item Env:\TESTDISK_COPY_DEST, Env:\TESTDISK_COPY_LIST -ErrorAction SilentlyContinue }
    try {
        $p = Start-Process -FilePath $Exe -ArgumentList @('/log', '/cmd', $dev, $cmd) -WorkingDirectory $dir -WindowStyle Hidden -RedirectStandardOutput $screen -PassThru
    } finally {
        $env:__COMPAT_LAYER = $old; $env:TESTDISK_STATUS_FILE = $oldSt
        if ($null -ne $oldD) { $env:TESTDISK_COPY_DEST = $oldD } else { Remove-Item Env:\TESTDISK_COPY_DEST -ErrorAction SilentlyContinue }
        if ($null -ne $oldL) { $env:TESTDISK_COPY_LIST = $oldL } else { Remove-Item Env:\TESTDISK_COPY_LIST -ErrorAction SilentlyContinue }
    }
    $to = 0; if ($script:TdTimeouts.ContainsKey($Job)) { $to = [int]$script:TdTimeouts[$Job] }
    return [pscustomobject]@{ Proc = $p; Dir = $dir; Log = (Join-Path $dir 'testdisk.log'); Screen = $screen; Job = $Job; Status = $status; StopAsked = $null
                              Command = $cmd; Device = $Device; Table = $Table; Part = $Part; Started = (Get-Date); Timeout = $to; Killed = '' }
}

function Request-TdStop($J) {
    # 1555A: ask TestDisk to stop its search by itself (it then shows what it found so far). If it has not ended 60 s
    # after the ask, Test-TdJob stops it the hard way.
    if (-not $J -or $J.StopAsked -or $J.Proc.HasExited) { return }
    try { [System.IO.File]::WriteAllText(($J.Status + '.stop'), 'stop') } catch { Stop-TdJob $J; return }
    $J.StopAsked = Get-Date
}

function Test-TdJob($J) {
    # 'running' | 'done' | 'timeout' | 'stopped'
    if ($J.Killed) { return $J.Killed }
    if ($J.Proc.HasExited) { return 'done' }
    if ($J.StopAsked -and ((Get-Date) - $J.StopAsked).TotalSeconds -gt 60) {
        try { $J.Proc.Kill() } catch { }
        $J.Killed = 'stopped'; return 'stopped'
    }
    if ($J.Timeout -gt 0 -and ((Get-Date) - $J.Started).TotalSeconds -gt $J.Timeout) {
        try { $J.Proc.Kill() } catch { }
        $J.Killed = 'timeout'; return 'timeout'
    }
    return 'running'
}

function Stop-TdJob($J) {
    if (-not $J) { return }
    if (-not $J.Proc.HasExited) { try { $J.Proc.Kill() } catch { } }
    if (-not $J.Killed) { $J.Killed = 'stopped' }
    try { [void]$J.Proc.WaitForExit(5000) } catch { }
}

function Format-TdSpan([int]$Seconds) {
    # 72 -> '1 min 12 s'; 5000 -> '1 h 23 min'
    if ($Seconds -lt 60) { return ([string]$Seconds + ' s') }
    if ($Seconds -lt 3600) { return ([string][int][Math]::Floor($Seconds / 60) + ' min ' + [string]($Seconds % 60) + ' s') }
    return ([string][int][Math]::Floor($Seconds / 3600) + ' h ' + [string][int][Math]::Floor(($Seconds % 3600) / 60) + ' min')
}

function Read-TdStatus([string]$Path) {
    # 1555A: TestDisk's status line (patch 04): State, Phase, Sector, Total, Found, Elapsed; or $null
    if (-not $Path) { return $null }
    $txt = ''
    try {
        $fs = [System.IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
        try { $sr = New-Object System.IO.StreamReader($fs); $txt = $sr.ReadToEnd() } finally { $fs.Close() }
    } catch { return $null }
    $m = [regex]::Match($txt, 'TESTDISK-STATUS 1 state=(\w+) phase=([\w-]+) sector=(\d+) total=(\d+) found=(\d+) elapsed=(\d+)')
    if (-not $m.Success) { return $null }
    return [pscustomobject]@{ State = $m.Groups[1].Value; Phase = $m.Groups[2].Value; Sector = [int64]$m.Groups[3].Value; Total = [int64]$m.Groups[4].Value
                              Found = [int]$m.Groups[5].Value; Elapsed = [int]$m.Groups[6].Value }
}

function Get-TdProgress($J) {
    # 1555A: from the status line when TestDisk wrote one: Pct, At, Of (sectors), Found, Elapsed, Eta (seconds, -1 when
    # not known yet), Phase, What. Else the last "a/b: n%" TestDisk drew on its screen (older builds), or $null.
    if (-not $J) { return $null }
    $st = $(if ($J.PSObject.Properties['Status']) { Read-TdStatus $J.Status } else { $null })
    if ($st -and $st.Total -gt 0 -and $st.Phase -in @('quick', 'deeper', 'rebuild-bs')) {
        $pct = [int][Math]::Min(100, [Math]::Floor($st.Sector * 100 / $st.Total))
        $eta = -1
        if ($st.Sector -gt 0 -and $st.Elapsed -ge 5 -and $st.State -eq 'running') { $eta = [int](($st.Total - $st.Sector) * $st.Elapsed / $st.Sector) }
        return [pscustomobject]@{ Pct = $pct; At = $st.Sector; Of = $st.Total; Found = $st.Found; Elapsed = $st.Elapsed; Eta = $eta; Phase = $st.Phase; State = $st.State
                                  What = $(if ($st.Phase -eq 'deeper') { 'Searching deeper' } elseif ($st.Phase -eq 'rebuild-bs') { 'Looking for the MFT' } else { 'Searching' }) }
    }
    if (-not (Test-Path -LiteralPath $J.Screen)) { return $null }
    $txt = ''
    try {
        $fs = [System.IO.File]::Open($J.Screen, 'Open', 'Read', 'ReadWrite')
        try {
            $len = $fs.Length; $take = [int][Math]::Min([long]8192, $len)
            $fs.Position = $len - $take; $b = New-Object byte[] $take; $n = $fs.Read($b, 0, $take)
            $txt = [System.Text.Encoding]::ASCII.GetString($b, 0, $n)
        } finally { $fs.Close() }
    } catch { return $null }
    $ms = [regex]::Matches($txt, '(\d+)/(\d+): (\d+)%')
    if (-not $ms.Count) { return $null }
    $m = $ms[$ms.Count - 1]
    $pct = [int]$m.Groups[3].Value
    if ($txt.LastIndexOf('Search') -gt $txt.LastIndexOf('Analyse')) { $what = 'Searching deeper' } else { $what = 'Searching' }
    return [pscustomobject]@{ Pct = $pct; At = [int64]$m.Groups[1].Value; Of = [int64]$m.Groups[2].Value; What = $what; Found = -1; Elapsed = 0; Eta = -1; Phase = ''; State = 'running' }
}

# ---------------------------------------------------------------------------------------------------------------------
# Reading TestDisk's log
# ---------------------------------------------------------------------------------------------------------------------

function ConvertFrom-TdPartLine([string]$Line, $Geo) {
    # ' 1 P MS Data                    32768    1048447    1015680 [NEWVOL]'        (GPT: start, end, size in sectors)
    # ' 1 P HPFS - NTFS              2  10  9    65  67  2    1015680'                (MBR: start CHS, end CHS, size)
    # '     MS Data                    32768    1048447    1015680 [NEWVOL]'          (a find: no number, no status)
    # GPT lines from the current table carry the partition's name too: '[Basic data partition] [NEWVOL]'.
    $m = [regex]::Match($Line, '^\s*(?:(\d+)\s+([*PLED])\s+)?(\S.*?)\s+(\d+(?:\s+\d+){2,8})(\s+\[.*\])?\s*$')
    if (-not $m.Success) { return $null }
    $nums = @($m.Groups[4].Value.Trim() -split '\s+' | ForEach-Object { [int64]$_ })
    $type = $m.Groups[3].Value.Trim()
    if ($nums.Count -ge 7 -and $Geo -and $Geo.H -gt 0 -and $Geo.S -gt 0) {
        if ($nums.Count -gt 7) { $type = ($type + ' ' + (($nums[0..($nums.Count - 8)]) -join ' ')).Trim(); $nums = $nums[($nums.Count - 7)..($nums.Count - 1)] }
        $start = ($nums[0] * $Geo.H + $nums[1]) * $Geo.S + ($nums[2] - 1)
        $end = ($nums[3] * $Geo.H + $nums[4]) * $Geo.S + ($nums[5] - 1)
        $size = $nums[6]
    } elseif ($nums.Count -ge 3) {
        if ($nums.Count -gt 3) { $type = ($type + ' ' + (($nums[0..($nums.Count - 4)]) -join ' ')).Trim(); $nums = $nums[($nums.Count - 3)..($nums.Count - 1)] }
        $start = $nums[0]; $end = $nums[1]; $size = $nums[2]
    } else { return $null }
    $label = ''; $pname = ''
    $br = $m.Groups[5].Value.Trim()
    if ($br) {
        $parts = @([regex]::Matches($br, '\[([^\]]*)\]') | ForEach-Object { $_.Groups[1].Value })
        if ($parts.Count -ge 2) { $pname = $parts[0]; $label = $parts[$parts.Count - 1] } elseif ($parts.Count -eq 1) { $label = $parts[0] }
    }
    $no = 0; if ($m.Groups[1].Success) { $no = [int]$m.Groups[1].Value }
    return [pscustomobject]@{ No = $no; Status = $m.Groups[2].Value; Type = $type; Start = [int64]$start; End = [int64]$end; Size = [int64]$size
                              Label = $label; PartName = $pname; Fs = ''; Info = ''; BackupBoot = $false; CannotRecover = $false; PastEnd = $false }
}

function Read-TdLog {
    # what one TestDisk run wrote in its log. Returns Table, Geo, Sector, Current, Found, Proposed, Files, Wrote,
    # SyntaxError, Exited, NoneFound, Errors. Partitions as ConvertFrom-TdPartLine gives them.
    param([Parameter(Mandatory = $true)][string]$Path)
    $r = [pscustomobject]@{ Table = ''; Geo = $null; Sector = 512; Current = @(); Found = @(); Proposed = @(); Files = @()
                            Wrote = $false; SyntaxError = ''; Exited = $false; NoneFound = $false; Errors = @(); Lines = 0; Structure = @(); DeletedFiles = @() }
    if (-not (Test-Path -LiteralPath $Path)) { $r.Errors = @('TestDisk wrote no log.'); return $r }
    # TestDisk can still hold its log for a moment after it has exited: read it shared, and try again for 3 s
    $lines = $null
    for ($try = 0; $try -lt 15 -and $null -eq $lines; $try++) {
        try {
            $fs = [System.IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
            try { $sr = New-Object System.IO.StreamReader($fs); $lines = $sr.ReadToEnd() -split "`r?`n" } finally { $fs.Close() }
        } catch { Start-Sleep -Milliseconds 200 }
    }
    if ($null -eq $lines) { $r.Errors = @('The log of TestDisk could not be read.'); return $r }
    $r.Lines = $lines.Count
    $cur = New-Object System.Collections.Generic.List[object]
    $found = New-Object System.Collections.Generic.List[object]
    $prop = New-Object System.Collections.Generic.List[object]
    $files = New-Object System.Collections.Generic.List[object]
    $gone = New-Object System.Collections.Generic.List[object]
    $norec = New-Object System.Collections.Generic.List[string]
    $sec = 'head'; $last = $null
    $struct =New-Object System.Collections.Generic.List[object]
    foreach ($raw in $lines) {
        $l = $raw.TrimEnd()
        if (-not $r.Geo) {
            $g = [regex]::Match($l, 'CHS (\d+) (\d+) (\d+)')
            if ($g.Success) { $r.Geo = [pscustomobject]@{ C = [int64]$g.Groups[1].Value; H = [int64]$g.Groups[2].Value; S = [int64]$g.Groups[3].Value } }
        }
        $ss = [regex]::Match($l, 'sector size=(\d+)'); if ($ss.Success) { $r.Sector = [int]$ss.Groups[1].Value }
        if ($l -match '^Partition table type: (.+)$') { $r.Table = $Matches[1].Trim(); continue }
        if ($l -match '^ask_structure_cli:') { $struct.Clear(); continue }
        $sm = [regex]::Match($l, '^structure (\d+) (\S) ?(.*)$')
        if ($sm.Success) {
            # 1554A (patch 03): the list TestDisk starts from, numbered, with each status; the last list in the log counts
            # (a Deeper Search run logs the Quick Search's list first)
            $sp = ConvertFrom-TdPartLine (' ' + ($sm.Groups[3].Value -replace '^\s*[P*LEX]\s+', '')) $r.Geo
            if ($sp) { $struct.Add([pscustomobject]@{ No = [int]$sm.Groups[1].Value; Status = $sm.Groups[2].Value; Start = $sp.Start; Size = $sp.Size }) }
            continue
        }
        if ($l -eq 'Current partition structure:') { $sec = 'current'; $last = $null; continue }
        if ($l -eq 'search_part()') { $sec = 'search'; $last = $null; continue }
        if ($l -eq 'interface_write()') { $sec = 'write'; $prop.Clear(); $last = $null; continue }
        if ($l -match "^The following partitions? can't be recovered:") { $sec = 'norec'; $last = $null; continue }
        if ($l -eq 'write!') { $r.Wrote = $true; continue }
        if ($l -match '^Syntax error in command line: (.*)$') { $r.SyntaxError = $Matches[1]; continue }
        if ($l -eq 'TestDisk exited normally.') { $r.Exited = $true; continue }
        if ($l -match 'No partition found or selected for recovery') { $r.NoneFound = $true; continue }
        if ($l -match '^Directory /') { $sec = 'dir'; continue }
        if ($l -eq 'This partition ends after the disk limits.') { if ($last) { $last.PastEnd = $true }; continue }
        if ($sec -eq 'dir') {
            # 1557B: a line starts with X for a deleted file (TestDisk's log marks it), else a space; Ino is its inode number
            $d = [regex]::Match($l, '^([X ])\s*(\d+)\s+([d-])[rwx-]{9}\s+\d+\s+\d+\s+(\d+)\s+(\d{1,2}-[A-Za-z]{3}-\d{4} \d{2}:\d{2})\s(.+)$')
            if ($d.Success) {
                $nm = $d.Groups[6].Value
                if ($nm -ne '.' -and $nm -ne '..') {
                    $fe = [pscustomobject]@{ Name = $nm; Dir = ($d.Groups[3].Value -eq 'd'); Size = [int64]$d.Groups[4].Value; Date = $d.Groups[5].Value; Ino = [int64]$d.Groups[2].Value; Deleted = ($d.Groups[1].Value -eq 'X') }
                    if ($fe.Deleted) { $gone.Add($fe) } else { $files.Add($fe) }
                }
                continue
            }
            if ($l.Trim()) { $sec = 'after' }
            continue
        }
        if ($sec -notin @('current', 'search', 'write', 'norec')) { continue }
        # disk lines end in three numbers too ('Disk ... - CHS 66 255 63'): never a partition
        if ($l -match '^(Disk |Analyse |Check |The hard disk|Geometry )') { $last = $null; continue }
        # an information line under a partition: '     NTFS, blocksize=4096, 520 MB / 495 MiB'
        $inf = [regex]::Match($l, '^\s{3,}([A-Za-z][A-Za-z0-9+]*)( found using backup sector)?(,.*)?$')
        if ($inf.Success -and $last -and -not ($l -match '\d+\s+\d+\s+\d+')) {
            $last.Fs = $inf.Groups[1].Value; $last.Info = $l.Trim()
            if ($inf.Groups[2].Success) { $last.BackupBoot = $true }
            continue
        }
        $p = ConvertFrom-TdPartLine $l $r.Geo
        if (-not $p) { continue }
        $last = $p
        switch ($sec) {
            'current' { if (-not @($cur | Where-Object { $_.Start -eq $p.Start -and $_.Size -eq $p.Size }).Count) { $cur.Add($p) } else { $last = @($cur | Where-Object { $_.Start -eq $p.Start -and $_.Size -eq $p.Size })[0] } }
            'search'  { $found.Add($p) }
            'write'   { $prop.Add($p) }
            'norec'   { $norec.Add(([string]$p.Start + '/' + $p.Size)) }
        }
    }
    # one find per place: a find seen in both searches keeps what either said (its file system, the backup-sector flag)
    $uniq = New-Object System.Collections.Generic.List[object]
    foreach ($f in $found) {
        $same = @($uniq | Where-Object { $_.Start -eq $f.Start -and $_.Size -eq $f.Size })
        if ($same.Count) {
            $u = $same[0]
            if ($f.BackupBoot) { $u.BackupBoot = $true }
            if (-not $u.Fs -and $f.Fs) { $u.Fs = $f.Fs; $u.Info = $f.Info }
            if (-not $u.Label -and $f.Label) { $u.Label = $f.Label }
            if ($f.PastEnd) { $u.PastEnd = $true }
        } else { $uniq.Add($f) }
    }
    foreach ($u in $uniq) { if ($norec.Contains(([string]$u.Start + '/' + $u.Size)) -or $u.PastEnd) { $u.CannotRecover = $true } }
    # the proposed table gets the finds' file system, label and backup flag
    foreach ($p in $prop) {
        $f = @($uniq | Where-Object { $_.Start -eq $p.Start -and $_.Size -eq $p.Size })
        if ($f.Count) { if (-not $p.Fs) { $p.Fs = $f[0].Fs; $p.Info = $f[0].Info }; if (-not $p.Label) { $p.Label = $f[0].Label }; $p.BackupBoot = $f[0].BackupBoot }
    }
    $r.Structure = $struct.ToArray()
    $r.Current = $cur.ToArray(); $r.Found = $uniq.ToArray(); $r.Proposed = $prop.ToArray(); $r.Files = $files.ToArray(); $r.DeletedFiles = $gone.ToArray()
    if ($r.SyntaxError) { $r.Errors += ('TestDisk did not understand the command at "' + $r.SyntaxError + '".') }
    if (-not $r.Exited) { $r.Errors += 'TestDisk did not finish normally.' }
    return $r
}

function Get-TdExactCopy {
    # 1563A: the newest finished every-byte copy ("Copy every byte (for TestDisk)", 1455A) of this disk that is PRESENT now,
    # or $null. -Patient: Kind, Source, Number, Model, Serial, Size, Parts; -Others: the patients on offer (the copy
    # disk is one of them); -Root: the copies folder on the stick. Needs IanitorEffigi.ps1 (Get-EffigiEveryByteCopies).
    # Returns @{ Made; Bad; Target (the patient to switch to, or a path for an image); IsImage; Where }.
    param($Patient, $Others, [string]$Root)
    if (-not $Patient -or -not $Root -or -not (Get-Command Get-EffigiEveryByteCopies -ErrorAction SilentlyContinue)) { return $null }
    $idOf = { param($p) [pscustomobject]@{ ImageFile = $(if ($p.Kind -eq 'image' -and -not [string]$p.Serial) { [string]$p.Source } else { '' }); Model = [string]$p.Model; Serial = [string]$p.Serial; Size = [int64]$p.Size; Partitions = @($p.Parts) } }
    $old = & $idOf $Patient
    $old | Add-Member -NotePropertyName Identity -NotePropertyValue (Get-EfIdentity $old)
    foreach ($c in @(Get-EffigiEveryByteCopies -Root $Root -Old $old)) {
        if (-not $c.Done) { continue }
        if ($c.IsImage) {
            if (-not (Test-Path -LiteralPath $c.Target -PathType Leaf)) { continue }
            return @{ Made = $c.Made; Bad = $c.Bad; Target = [string]$c.Target; IsImage = $true; Where = ('image file ' + [System.IO.Path]::GetFileName([string]$c.Target)) }
        }
        # 2438: when more than one disk looks like the copy (same model and size, no serial), offer none
        $match = New-Object System.Collections.Generic.List[object]
        foreach ($o in @($Others)) {
            if (($o.Kind -ne 'disk' -and -not [string]$o.Serial) -or [int]$o.Number -eq [int]$Patient.Number -or @($o.Refuse).Count) { continue }   # (a test image with a serial stands in for a disk)
            if ((Get-EfIdentity (& $idOf $o) -NoLayout) -eq [string]$c.Target) { $match.Add($o) }
        }
        if ($match.Count -gt 1) { return $null }
        if ($match.Count -eq 1) {
            return @{ Made = $c.Made; Bad = $c.Bad; Target = $match[0]; IsImage = $false; Where = ('Disk ' + $match[0].Number) }
        }
    }
    return $null
}

function Format-TdMade($When) {
    # 'today at 12:26', 'yesterday at 09:05', else 'on 3 Dec at 12:26'
    if (-not $When) { return 'earlier' }
    $d = [DateTime]$When; $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $t = $d.ToString('HH:mm', $inv)
    if ($d.Date -eq (Get-Date).Date) { return ('today at ' + $t) }
    if ($d.Date -eq (Get-Date).Date.AddDays(-1)) { return ('yesterday at ' + $t) }
    return ('on ' + $d.ToString('d MMM', $inv) + ' at ' + $t)
}

function Get-TdTickPlan {
    # 1554A: one entry per partition TestDisk would write: Key, Part, InTable, Tick (the start state), Why (shown under an
    # unticked one), DropNo (its number on TestDisk's "structure N" lines, 0 when unknown). Finds already in the table
    # are fixed (InTable, no tick). A missing find ticks unless TestDisk itself starts it as D or it overlaps a partition
    # that is in the table or an earlier ticked find.
    param([Parameter(Mandatory = $true)]$Result)
    $cur = @($Result.Current); $struct = @($Result.Structure)
    $items = New-Object System.Collections.Generic.List[object]
    $taken = New-Object System.Collections.Generic.List[object]
    $nameOf = { param($p) $(if ($p.Label) { '"' + $p.Label + '"' } else { 'the partition from sector ' + $p.Start }) }
    foreach ($q in @($Result.Proposed)) {
        $inT = [bool]@($cur | Where-Object { $_.Start -eq $q.Start -and $_.Size -eq $q.Size }).Count
        $s = @($struct | Where-Object { $_.Start -eq $q.Start -and $_.Size -eq $q.Size })[0]
        $items.Add([pscustomobject]@{ Key = ([string]$q.Start + '/' + $q.Size); Part = $q; InTable = $inT; Tick = $true; Why = ''; DropNo = $(if ($s) { [int]$s.No } else { 0 }) })
        if ($inT) { $taken.Add($q) }
    }
    foreach ($it in $items) {
        if ($it.InTable) { continue }
        $q = $it.Part
        $s = @($struct | Where-Object { $_.Start -eq $q.Start -and $_.Size -eq $q.Size })[0]
        $hit = @($taken | Where-Object { $_.Start -lt ($q.Start + $q.Size) -and $q.Start -lt ($_.Start + $_.Size) })[0]
        if ($hit) { $it.Tick = $false; $it.Why = ('Left out: it overlaps ' + (& $nameOf $hit) + ', so both cannot be in the table. Tick it to write it instead.') }
        elseif ($s -and $s.Status -eq 'D') { $it.Tick = $false; $it.Why = 'Left out: TestDisk itself does not want it in the table. Tick it to write it anyway.' }
        else { $taken.Add($q) }
    }
    return $items.ToArray()
}

function Get-TdOverlap {
    # the first pair of partitions (as text) that overlap in a list, or ''
    param($Parts)
    $l = @($Parts)
    for ($i = 0; $i -lt $l.Count; $i++) { for ($k = $i + 1; $k -lt $l.Count; $k++) {
        if ($l[$i].Start -lt ($l[$k].Start + $l[$k].Size) -and $l[$k].Start -lt ($l[$i].Start + $l[$i].Size)) {
            return ($(if ($l[$i].Label) { '"' + $l[$i].Label + '"' } else { 'the partition from sector ' + $l[$i].Start }) + ' and ' + $(if ($l[$k].Label) { '"' + $l[$k].Label + '"' } else { 'the partition from sector ' + $l[$k].Start }))
        } } }
    return ''
}

function Compare-TdTables {
    # $true when A and B hold the same partitions (by start and size; order and status do not matter)
    param($A, $B)
    $ka = @(@($A) | Where-Object { $_ } | ForEach-Object { [string]$_.Start + '/' + $_.Size } | Sort-Object)
    $kb = @(@($B) | Where-Object { $_ } | ForEach-Object { [string]$_.Start + '/' + $_.Size } | Sort-Object)
    if ($ka.Count -ne $kb.Count) { return $false }
    for ($i = 0; $i -lt $ka.Count; $i++) { if ($ka[$i] -ne $kb[$i]) { return $false } }
    return $true
}

# ---------------------------------------------------------------------------------------------------------------------
# The NTFS boot sector (1394A): checked by us, mended by us on GPT
# ---------------------------------------------------------------------------------------------------------------------

function Test-TdNtfsSector {
    # '' when $B (one sector) is a sound NTFS boot sector for a partition of $Length sectors, else why not
    param([byte[]]$B, [int64]$Length, [int]$Sector = 512)
    if (-not $B -or $B.Length -lt 512) { return 'too short' }
    if ([System.Text.Encoding]::ASCII.GetString($B, 3, 8) -ne 'NTFS    ') { return 'no NTFS mark' }
    if ($B[510] -ne 0x55 -or $B[511] -ne 0xAA) { return 'no end mark' }
    $bps = [BitConverter]::ToUInt16($B, 0x0B)
    if ($bps -ne $Sector) { return ('sector size ' + $bps + ', the disk has ' + $Sector) }
    $spc = [int]$B[0x0D]
    if (-not ($spc -in @(1, 2, 4, 8, 16, 32, 64, 128) -or $spc -ge 0xF4)) { return ('sectors per cluster ' + $spc) }
    $tot = [BitConverter]::ToInt64($B, 0x28)
    if ($tot -le 0 -or $tot -gt $Length) { return ('size ' + $tot + ' sectors, the partition has ' + $Length) }
    $clus = $(if ($spc -ge 0xF4) { [int64][Math]::Pow(2, 256 - $spc) / $Sector } else { [int64]$spc })
    if ($clus -le 0) { $clus = 1 }
    $mft = [BitConverter]::ToInt64($B, 0x30); $mir = [BitConverter]::ToInt64($B, 0x38)
    if ($mft -le 0 -or ($mft * $clus) -ge $tot -or $mir -le 0 -or ($mir * $clus) -ge $tot) { return 'its MFT lies outside the partition' }
    return ''
}

function Read-TdSector($Stream, [int64]$Lba, [int]$Sector) {
    $Stream.Position = $Lba * $Sector
    $b = New-Object byte[] $Sector; $n = 0
    while ($n -lt $Sector) { $r = $Stream.Read($b, $n, $Sector - $n); if ($r -le 0) { break }; $n += $r }
    if ($n -ne $Sector) { throw ('short read at sector ' + $Lba) }
    return , $b
}

function Get-TdNtfsBootState {
    # read only. Primary / Backup: 'ok' | 'bad'. Why: what is wrong with the primary. BackupLba: where the backup is.
    param([Parameter(Mandatory = $true)][string]$Target, [int64]$Start, [int64]$Length, [int]$Sector = 512)
    $s = $null
    try {
        $s = Open-PbStream -Target $Target
        $p = Read-TdSector $s $Start $Sector
        $bl = $Start + $Length - 1
        $b = Read-TdSector $s $bl $Sector
        $wp = Test-TdNtfsSector -B $p -Length $Length -Sector $Sector
        $wb = Test-TdNtfsSector -B $b -Length $Length -Sector $Sector
        return [pscustomobject]@{ Primary = $(if ($wp) { 'bad' } else { 'ok' }); Backup = $(if ($wb) { 'bad' } else { 'ok' }); Why = $wp; BackupWhy = $wb; BackupLba = $bl }
    } catch {
        return [pscustomobject]@{ Primary = 'unknown'; Backup = 'unknown'; Why = $_.Exception.Message; BackupWhy = ''; BackupLba = -1 }
    } finally { if ($s) { $s.Close() } }
}

function Enter-TdWrite([int]$DiskNumber) {
    # 558A, as Restore-IanitorPartTable: offline while writing, so Windows lets go of every volume on the disk.
    # Returns $true when this call took it offline (Exit-TdWrite then brings it back).
    if ($DiskNumber -lt 0) { return $false }
    $d = Get-Disk -Number $DiskNumber -ErrorAction Stop
    if ($d.IsBoot -or $d.IsSystem) { throw 'Windows is running from this disk.' }
    if ($d.IsReadOnly) { throw 'The disk is read-only.' }
    if ($d.IsOffline) { return $false }
    Set-Disk -Number $DiskNumber -IsOffline $true -ErrorAction Stop
    return $true
}

function Exit-TdWrite([int]$DiskNumber, [bool]$WentOffline) {
    if ($DiskNumber -lt 0) { return }
    if ($WentOffline) { try { Set-Disk -Number $DiskNumber -IsOffline $false -ErrorAction Stop } catch { } }
    $h = $null
    try {
        $api = Initialize-PbNative
        $h = Open-PbStream -Target ('\\.\PhysicalDrive' + $DiskNumber)
        $ret = [uint32]0
        [void]$api::DeviceIoControl($h.SafeFileHandle, [uint32]0x00070140, $null, 0, $null, 0, [ref]$ret, [IntPtr]::Zero)   # IOCTL_DISK_UPDATE_PROPERTIES
    } catch { } finally { if ($h) { $h.Close() } }
    try { Update-HostStorageCache -ErrorAction SilentlyContinue } catch { }
}

function Repair-TdNtfsBoot {
    # 1394A: copy the NTFS backup boot sector (the partition's last sector) over a broken boot sector. Only when the
    # boot sector is bad and the backup is sound. Both sectors are saved in $SaveDir first; the written sector is read
    # back. A disk ($DiskNumber >= 0, $Target \\.\PhysicalDriveN) is offline while it is written.
    param([Parameter(Mandatory = $true)][string]$Target, [int64]$Start, [int64]$Length, [int]$Sector = 512,
          [Parameter(Mandatory = $true)][string]$SaveDir, [int]$DiskNumber = -1)
    $st = Get-TdNtfsBootState -Target $Target -Start $Start -Length $Length -Sector $Sector
    if ($st.Primary -eq 'ok') { return @{ Ok = $false; Message = 'The boot sector is sound; nothing was written.' } }
    if ($st.Backup -ne 'ok') { return @{ Ok = $false; Message = ('The backup boot sector is not sound either (' + $st.BackupWhy + '). Nothing was written; use the full TestDisk.') } }
    $s = $null; $off = $false; $wrote = $false
    try {
        New-Item -ItemType Directory -Force -Path $SaveDir | Out-Null
        $r = Open-PbStream -Target $Target
        try { $old = Read-TdSector $r $Start $Sector; $bak = Read-TdSector $r $st.BackupLba $Sector } finally { $r.Close() }
        $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
        [System.IO.File]::WriteAllBytes((Join-Path $SaveDir ('bootsector-' + $Start + '-before-' + $stamp + '.bin')), $old)
        [System.IO.File]::WriteAllBytes((Join-Path $SaveDir ('bootsector-' + $Start + '-backup-' + $stamp + '.bin')), $bak)
        $off = Enter-TdWrite $DiskNumber
        $s = Open-PbStream -Target $Target -Write
        $s.Position = $Start * $Sector; $s.Write($bak, 0, $Sector); $wrote = $true; $s.Flush(); $s.Close(); $s = $null
        $r = Open-PbStream -Target $Target
        try { $now = Read-TdSector $r $Start $Sector } finally { $r.Close() }
        for ($i = 0; $i -lt $Sector; $i++) { if ($now[$i] -ne $bak[$i]) { throw ('read back differs at byte ' + $i) } }
        return @{ Ok = $true; Message = ('Boot sector mended from its backup copy and read back OK. The old one is saved in ' + $SaveDir + '.') }
    } catch {
        $m = 'The boot sector could not be mended: ' + $_.Exception.Message + '.'
        if ($wrote) { $m += ' The sector was written; the old one is saved in ' + $SaveDir + '.' } else { $m += ' Nothing was written.' }
        return @{ Ok = $false; Message = $m }
    } finally {
        if ($s) { $s.Close() }
        if ($DiskNumber -ge 0) { Exit-TdWrite $DiskNumber $off }
    }
}

# ---------------------------------------------------------------------------------------------------------------------
# The MFT and its mirror (1553A): found by reading both, mended by TestDisk's repairmft (patch 05)
# ---------------------------------------------------------------------------------------------------------------------

function Get-TdMftState {
    # read only. Differ: the MFT and its mirror (the first four records) are not the same. Needs a sound boot sector.
    # Returns Ok, Differ, MftByte, MirrByte, Size (bytes each, as TestDisk compares), Why.
    param([Parameter(Mandatory = $true)][string]$Target, [int64]$Start, [int64]$Length, [int]$Sector = 512)
    $bad = { param($w) [pscustomobject]@{ Ok = $false; Differ = $false; MftByte = [int64]0; MirrByte = [int64]0; Size = 0; Why = $w } }
    $s = $null
    try {
        $s = Open-PbStream -Target $Target
        $bs = Read-TdSector $s $Start $Sector
        $w = Test-TdNtfsSector -B $bs -Length $Length -Sector $Sector
        if ($w) { return (& $bad ('boot sector: ' + $w)) }
        $spc = [int]$bs[0x0D]
        $clus = $(if ($spc -ge 0xF4) { [int64][Math]::Pow(2, 256 - $spc) } else { [int64]$spc * $Sector })
        $cv = [int]$bs[0x40]; if ($cv -gt 127) { $cv -= 256 }
        $rec = $(if ($cv -gt 0) { [int64]$cv * $clus } else { [int64][Math]::Pow(2, - $cv) })
        if ($rec -lt 42 -or $rec -gt 65536) { return (& $bad 'odd MFT record size') }
        $size = [int][Math]::Max($clus, 4 * $rec)
        $mftB = $Start * $Sector + [BitConverter]::ToInt64($bs, 0x30) * $clus
        $mirB = $Start * $Sector + [BitConverter]::ToInt64($bs, 0x38) * $clus
        $buf = @()
        foreach ($pos in @($mftB, $mirB)) {
            $s.Position = $pos; $b = New-Object byte[] $size; $n = 0
            while ($n -lt $size) { $r = $s.Read($b, $n, $size - $n); if ($r -le 0) { break }; $n += $r }
            if ($n -ne $size) { return (& $bad 'short read of the MFT') }
            $buf += , $b
        }
        $same = $true
        for ($i = 0; $i -lt $size; $i++) { if ($buf[0][$i] -ne $buf[1][$i]) { $same = $false; break } }
        return [pscustomobject]@{ Ok = $true; Differ = (-not $same); MftByte = $mftB; MirrByte = $mirB; Size = $size; Why = '' }
    } catch {
        return (& $bad $_.Exception.Message)
    } finally { if ($s) { $s.Close() } }
}

function Read-TdMftLog {
    # what one repairmft run said in its log. Kind: 'match' | 'fix-mirror' (MFT is trusted) | 'fix-mft' (the mirror is
    # trusted) | 'both-ok' | 'both-bad' | 'fixed-mft' | 'fixed-mirror' | 'failed' | 'none'
    param([Parameter(Mandatory = $true)][string]$Path)
    $r = [pscustomobject]@{ Kind = 'none'; MftByte = [int64]-1; MirrByte = [int64]-1; Size = 0; Text = ''; Exited = $false }
    $lines = $null
    for ($try = 0; $try -lt 15 -and $null -eq $lines; $try++) {
        try {
            $fs = [System.IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
            try { $sr = New-Object System.IO.StreamReader($fs); $lines = $sr.ReadToEnd() -split "`r?`n" } finally { $fs.Close() }
        } catch { Start-Sleep -Milliseconds 200 }
    }
    if ($null -eq $lines) { $r.Text = 'The log of TestDisk could not be read.'; $r.Kind = 'failed'; return $r }
    foreach ($l in $lines) {
        $m = [regex]::Match($l, 'repair_MFT: MFT at byte (\d+), MFT mirror at byte (\d+), (\d+) bytes each')
        if ($m.Success) { $r.MftByte = [int64]$m.Groups[1].Value; $r.MirrByte = [int64]$m.Groups[2].Value; $r.Size = [int]$m.Groups[3].Value; continue }
        if ($l -match 'TestDisk exited normally') { $r.Exited = $true; continue }
        if ($l -match 'MFT and MFT mirror match perfectly') { $r.Kind = 'match'; continue }
        if ($l -match 'repair_MFT: would fix MFT mirror using MFT') { $r.Kind = 'fix-mirror'; continue }
        if ($l -match 'repair_MFT: would fix MFT using MFT mirror') { $r.Kind = 'fix-mft'; continue }
        if ($l -match 'Both MFT seems ok but they don''t match') { $r.Kind = 'both-ok'; continue }
        if ($l -match 'MFT and MFT mirror are bad') { $r.Kind = 'both-bad'; continue }
        if ($l -match '^MFT fixed\.') { $r.Kind = 'fixed-mft'; continue }
        if ($l -match '^MFT mirror fixed\.') { $r.Kind = 'fixed-mirror'; continue }
        if ($l -match '^Failed to fix MFT') { $r.Kind = 'failed'; $r.Text = $l.Trim(); continue }
        if ($l -match "Boot sector not valid, can't repair MFT|Can't read NTFS|Invalid NTFS|Can't determine which MFT|Please quit TestDisk and reboot") { $r.Kind = 'failed'; $r.Text = $l.Trim(); continue }
    }
    return $r
}

function Invoke-TdMftRun {
    # one repairmft run of TestDisk (job mftdry or mftfix), waited for. Returns Read-TdMftLog's answer plus Dir.
    param([Parameter(Mandatory = $true)][string]$Exe, [Parameter(Mandatory = $true)][string]$Device, [Parameter(Mandatory = $true)][string]$Job,
          [Parameter(Mandatory = $true)][string]$WorkRoot, [string]$Table = '', [int]$Part = 1)
    $j = Start-TdJob -Exe $Exe -Device $Device -Job $Job -WorkRoot $WorkRoot -Table $Table -Part $Part
    while ((Test-TdJob $j) -eq 'running') { Start-Sleep -Milliseconds 200 }
    if ($j.Killed) { return [pscustomobject]@{ Kind = 'failed'; MftByte = [int64]-1; MirrByte = [int64]-1; Size = 0; Text = 'TestDisk took too long and was stopped.'; Exited = $false; Dir = $j.Dir } }
    $r = Read-TdMftLog -Path $j.Log
    Add-Member -InputObject $r -NotePropertyName Dir -NotePropertyValue $j.Dir
    return $r
}

function Get-TdMftPlan {
    # the dry run: writes nothing. Returns Kind (as Read-TdMftLog), CanFix, Text (plain words: what would be copied and
    # which copy is trusted, or why nothing can be done), MftByte, MirrByte, Size.
    param([Parameter(Mandatory = $true)][string]$Exe, [Parameter(Mandatory = $true)][string]$Device, [Parameter(Mandatory = $true)][string]$WorkRoot,
          [string]$Table = '', [int]$Part = 1)
    $r = Invoke-TdMftRun -Exe $Exe -Device $Device -Job mftdry -WorkRoot $WorkRoot -Table $Table -Part $Part
    $can = $false
    switch ($r.Kind) {
        'fix-mirror' { $can = $true; $t = 'The MFT (the disk''s index of every file) and its mirror copy differ. The MFT reads as sound and the mirror does not, so the MFT is trusted: it would be copied over the mirror (' + $r.Size + ' bytes).' }
        'fix-mft'    { $can = $true; $t = 'The MFT (the disk''s index of every file) and its mirror copy differ. The mirror reads as sound and the MFT does not, so the mirror is trusted: it would be copied over the MFT (' + $r.Size + ' bytes).' }
        'match'      { $t = 'The MFT and its mirror copy are the same; there is nothing to mend.' }
        'both-ok'    { $t = 'The MFT and its mirror copy differ, but both look sound, so TestDisk cannot tell which one to trust. Nothing was written. Windows'' chkdsk is the tool for this.' }
        'both-bad'   { $t = 'Neither the MFT nor its mirror copy reads as sound, so TestDisk cannot tell which one to trust. Nothing was written.' }
        'failed'     { $t = 'TestDisk could not check the MFT: ' + $(if ($r.Text) { $r.Text.TrimEnd('.') } else { 'no answer' }) + '. Nothing was written.' }
        default      { $t = 'TestDisk gave no answer about the MFT. Nothing was written.' }
    }
    return [pscustomobject]@{ Kind = $r.Kind; CanFix = $can; Text = $t; MftByte = $r.MftByte; MirrByte = $r.MirrByte; Size = $r.Size }
}

function Repair-TdMft {
    # 1553A: the repair a plan (Get-TdMftPlan, CanFix) described. Both areas are saved in $SaveDir first; the disk is
    # offline while TestDisk writes and read again after; the result is read back (the two copies must now match).
    # Returns @{ Ok; Message }.
    param([Parameter(Mandatory = $true)][string]$Exe, [Parameter(Mandatory = $true)][string]$Device, [Parameter(Mandatory = $true)][string]$WorkRoot,
          [string]$Table = '', [int]$Part = 1, [Parameter(Mandatory = $true)][string]$Target, [int64]$Start, [int64]$Length, [int]$Sector = 512,
          [Parameter(Mandatory = $true)]$Plan, [Parameter(Mandatory = $true)][string]$SaveDir, [int]$DiskNumber = -1)
    if (-not $Plan.CanFix) { return @{ Ok = $false; Message = ($Plan.Text) } }
    $off = $false; $ran = $false
    try {
        New-Item -ItemType Directory -Force -Path $SaveDir | Out-Null
        $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
        $s = Open-PbStream -Target $Target
        try {
            foreach ($a in @(@('mft', $Plan.MftByte), @('mftmirror', $Plan.MirrByte))) {
                $s.Position = [int64]$a[1]; $b = New-Object byte[] $Plan.Size; $n = 0
                while ($n -lt $Plan.Size) { $r = $s.Read($b, $n, $Plan.Size - $n); if ($r -le 0) { break }; $n += $r }
                if ($n -ne $Plan.Size) { throw ('short read of the ' + $a[0]) }
                [System.IO.File]::WriteAllBytes((Join-Path $SaveDir ($a[0] + '-' + $Start + '-before-' + $stamp + '.bin')), $b)
            }
        } finally { $s.Close() }
        $off = Enter-TdWrite $DiskNumber
        $ran = $true
        $r = Invoke-TdMftRun -Exe $Exe -Device $Device -Job mftfix -WorkRoot $WorkRoot -Table $Table -Part $Part
        if ($r.Kind -notin @('fixed-mft', 'fixed-mirror')) {
            $why = $(if ($r.Text) { $r.Text.TrimEnd('.') } else { 'TestDisk did not say it fixed anything' })
            return @{ Ok = $false; Message = ('The MFT was not mended: ' + $why + '. The old MFT and mirror are saved in ' + $SaveDir + '.') }
        }
        # 2435: the repair that ran must be the one that was shown (fix-mirror = the MFT is trusted = "MFT mirror fixed")
        $shown = $(switch ([string]$Plan.Kind) { 'fix-mirror' { 'fixed-mirror' } 'fix-mft' { 'fixed-mft' } default { '' } })
        if ($shown -and $r.Kind -ne $shown) {
            return @{ Ok = $false; Message = ('TestDisk made a different repair than the one shown; the old MFT and mirror are saved in ' + $SaveDir + '.') }
        }
    } catch {
        $m = 'The MFT could not be mended: ' + $_.Exception.Message + '.'
        if ($ran) { $m += ' It is possible that TestDisk wrote to the disk. The old MFT and mirror are saved in ' + $SaveDir + '.' } else { $m += ' Nothing was written.' }
        return @{ Ok = $false; Message = $m }
    } finally {
        if ($DiskNumber -ge 0) { Exit-TdWrite $DiskNumber $off }
    }
    $st = Get-TdMftState -Target $Target -Start $Start -Length $Length -Sector $Sector
    if ($st.Ok -and -not $st.Differ) { return @{ Ok = $true; Message = ('MFT mended and read back OK: the MFT and its mirror copy are the same now. The old ones are saved in ' + $SaveDir + '.') } }
    return @{ Ok = $false; Message = ('TestDisk said it mended the MFT, but the two copies still differ when read again. The old ones are saved in ' + $SaveDir + '.') }
}

# ---------------------------------------------------------------------------------------------------------------------
# Rebuild the boot sector (1556A): TestDisk's own rebuild (patch 06 makes it reachable on GPT), looked at before it is written
# ---------------------------------------------------------------------------------------------------------------------

function Read-TdBsLog {
    # what one rebuildbs run said in its log: New (what it worked out: Size in sectors, Spc, MftLcn, MirrLcn, MftRec),
    # Failed + Text, Written, Stopped, DirSeen (it could read the root folder with the new boot sector), Files, Exited.
    param([Parameter(Mandatory = $true)][string]$Path)
    $x = Read-TdLog -Path $Path
    $r = [pscustomobject]@{ Size = [int64]0; Spc = 0; MftLcn = [int64]0; MirrLcn = [int64]0; MftRec = 0; Failed = $false; Text = ''; Written = $false; Stopped = $false
                            DirSeen = $false; Files = @($x.Files); Exited = [bool]$x.Exited; SyntaxError = [string]$x.SyntaxError }
    $lines = $null
    for ($try = 0; $try -lt 15 -and $null -eq $lines; $try++) {
        try {
            $fs = [System.IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
            try { $sr = New-Object System.IO.StreamReader($fs); $lines = $sr.ReadToEnd() -split "`r?`n" } finally { $fs.Close() }
        } catch { Start-Sleep -Milliseconds 200 }
    }
    if ($null -eq $lines) { $r.Failed = $true; $r.Text = 'The log of TestDisk could not be read.'; return $r }
    $inNew = $false; $got = @{}
    foreach ($l in $lines) {
        if ($l -match 'New / Current boot sector') { $inNew = $true; $got = @{}; continue }
        if ($inNew) {
            $m = [regex]::Match($l, '^(filesystem size|sectors_per_cluster|mft_lcn|mftmirr_lcn|clusters_per_mft_record)\s+(-?\d+)\s')
            if ($m.Success -and -not $got.ContainsKey($m.Groups[1].Value)) {
                $got[$m.Groups[1].Value] = $m.Groups[2].Value
                switch ($m.Groups[1].Value) {
                    'filesystem size' { $r.Size = [int64]$m.Groups[2].Value }
                    'sectors_per_cluster' { $r.Spc = [int]$m.Groups[2].Value }
                    'mft_lcn' { $r.MftLcn = [int64]$m.Groups[2].Value }
                    'mftmirr_lcn' { $r.MirrLcn = [int64]$m.Groups[2].Value }
                    'clusters_per_mft_record' { $r.MftRec = [int]$m.Groups[2].Value }
                }
                continue
            }
        }
        if ($l -match '^Directory /') { $r.DirSeen = $true; continue }
        if ($l -match '^Write new boot!') { $r.Written = $true; continue }
        if ($l -match 'Search mft stopped') { $r.Stopped = $true; continue }
        if ($l -match 'Failed to rebuild NTFS boot sector|NTFS Bad extrapolation|NTFS: Can.t read mft_sector|Write error: Can.t write new NTFS') { $r.Failed = $true; $r.Text = $l.Trim(); continue }
    }
    return $r
}

function Get-TdBsPlan {
    # the dry run's log in plain words: CanWrite, Text (what was rebuilt), Files (the top of the partition, read with it),
    # Size/MftLcn. Nothing is written by the dry run.
    param([Parameter(Mandatory = $true)][string]$Path, [int]$Sector = 512)
    $r = Read-TdBsLog -Path $Path
    $can = $false
    if ($r.Stopped) { $t = 'The search was stopped before TestDisk had worked out a boot sector. Nothing was written.' }
    elseif ($r.SyntaxError -or -not $r.Exited) { $t = 'TestDisk did not finish as expected. Nothing was written.' }
    elseif ($r.Failed -or $r.Size -le 0 -or $r.Spc -le 0 -or $r.MftLcn -le 0) {
        $t = 'TestDisk found no MFT (the disk''s index of every file) in this partition, so it cannot work out a boot sector. The partition is empty, is not NTFS, or has lost its MFT. Nothing was written.'
    } else {
        $can = $true
        $sz = [double]$r.Size * $Sector
        $szText = $(if (Get-Command Format-IanitorDiskSize -ErrorAction SilentlyContinue) { Format-IanitorDiskSize $sz } else { ([Math]::Round($sz / 1GB, 1).ToString($script:TdInv) + ' GB') })
        $t = 'Rebuilt: NTFS, ' + $szText + ', MFT at cluster ' + $r.MftLcn + ', '
        if ($r.DirSeen) { $t += 'files readable (Show files).' } else { $t += 'but no files could be read with it. Nothing has been written yet.' }
    }
    return [pscustomobject]@{ CanWrite = $can; Text = $t; Files = @($r.Files); FilesReadable = [bool]$r.DirSeen; Size = $r.Size; MftLcn = $r.MftLcn; Spc = $r.Spc }
}

function Read-TdCopyLog {
    # 1557B (patch 07): what a copychosen / undeletechosen run said. Done, Ok, Failed, NotFound (counts of files), Bad (the
    # paths that failed or were not found)
    param([Parameter(Mandatory = $true)][string]$Path)
    $r = [pscustomobject]@{ Done = $false; Ok = 0; Failed = 0; NotFound = 0; Bad = @(); Exited = $false; NoList = $false }
    $lines = $null
    for ($try = 0; $try -lt 15 -and $null -eq $lines; $try++) {
        try {
            $fs = [System.IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
            try { $sr = New-Object System.IO.StreamReader($fs); $lines = $sr.ReadToEnd() -split "`r?`n" } finally { $fs.Close() }
        } catch { Start-Sleep -Milliseconds 200 }
    }
    if ($null -eq $lines) { return $r }
    foreach ($l in $lines) {
        $m = [regex]::Match($l, '^Copy chosen done! (\d+) ok, (\d+) failed, (\d+) not found')
        if ($m.Success) { $r.Done = $true; $r.Ok = [int]$m.Groups[1].Value; $r.Failed = [int]$m.Groups[2].Value; $r.NotFound = [int]$m.Groups[3].Value; continue }
        $m = [regex]::Match($l, '^NTFS undelete chosen done \((\d+)/(\d+)\)')
        if ($m.Success) { $r.Done = $true; $r.Ok = [int]$m.Groups[1].Value; $r.Failed = [int]$m.Groups[2].Value - [int]$m.Groups[1].Value; continue }
        $m = [regex]::Match($l, '^(?:copy_chosen|undelete_chosen): (.+?): (failed|not found.*)$')
        if ($m.Success) { $r.Bad += $m.Groups[1].Value; continue }
        if ($l -match 'no list of files') { $r.NoList = $true; continue }
        if ($l -match '^TestDisk exited normally') { $r.Exited = $true }
    }
    return $r
}

function Get-TdDiskOfFolder {
    # 1557B: the disk number a folder lives on. $null = not a local drive (a network path): not on a disk of this PC.
    # -1 = a local path whose disk could not be told (2437: the caller refuses). Junctions and links are followed, and a
    # volume mounted in a folder is found through the partitions' access paths. A copy never goes to the disk being read.
    param([string]$Folder)
    try {
        $full = [System.IO.Path]::GetFullPath($Folder)
        if ($full -match '^\\\\') { return $null }
        if ($full -notmatch '^[A-Za-z]:\\') { return -1 }
        # follow a junction or symbolic link in the path (the real folder decides the disk)
        for ($i = 0; $i -lt 10; $i++) {
            $moved = $false; $cur = $full.TrimEnd('\')
            while ($cur -match '^[A-Za-z]:\\.') {
                $it = Get-Item -LiteralPath $cur -Force -ErrorAction SilentlyContinue
                if ($it -and $it.LinkType -and $it.Target) {
                    $t = [string]@($it.Target)[0]
                    if ($t -notmatch '^[A-Za-z]:\\') { $t = Join-Path (Split-Path $cur -Parent) $t }
                    $rest = $full.Substring($cur.Length)
                    $full = [System.IO.Path]::GetFullPath($t.TrimEnd('\') + $rest); $moved = $true; break
                }
                $cur = Split-Path $cur -Parent
            }
            if (-not $moved) { break }
        }
        if ($full -match '^\\\\') { return $null }
        # the longest access path (a drive letter or a mount-point folder) the folder is under
        $best = $null; $bestDisk = -1
        foreach ($p in @(Get-Partition -ErrorAction Stop)) {
            foreach ($ap in @($p.AccessPaths)) {
                if ($ap -notmatch '^[A-Za-z]:\\') { continue }
                if (($full.TrimEnd('\') + '\').StartsWith($ap, [System.StringComparison]::OrdinalIgnoreCase) -and ((-not $best) -or $ap.Length -gt $best.Length)) { $best = $ap; $bestDisk = [int]$p.DiskNumber }
            }
        }
        return $bestDisk
    } catch { return -1 }
}

function Save-TdBootSectors {
    # the partition's boot sector and its backup (last sector), saved to $SaveDir before anything is written. -> the folder
    param([Parameter(Mandatory = $true)][string]$Target, [int64]$Start, [int64]$Length, [int]$Sector = 512, [Parameter(Mandatory = $true)][string]$SaveDir)
    New-Item -ItemType Directory -Force -Path $SaveDir | Out-Null
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $s = Open-PbStream -Target $Target
    try {
        $old = Read-TdSector $s $Start $Sector; $bak = Read-TdSector $s ($Start + $Length - 1) $Sector
    } finally { $s.Close() }
    [System.IO.File]::WriteAllBytes((Join-Path $SaveDir ('bootsector-' + $Start + '-before-rebuild-' + $stamp + '.bin')), $old)
    [System.IO.File]::WriteAllBytes((Join-Path $SaveDir ('bootsector-' + $Start + '-backup-before-rebuild-' + $stamp + '.bin')), $bak)
    return $SaveDir
}

function Set-TdGptDiskGuid {
    # 1434A: after TestDisk has written a GPT. TestDisk copies the old header's disk GUID (src/partgptw.c), so a disk
    # whose GPT was wiped gets an all-zero one; two such disks look like the same disk to Windows. When the written
    # primary header has a zero disk GUID, give it a fresh one, in the primary and the backup header, each with its
    # checksum recomputed. Both headers are saved in $SaveDir first (when given), both are read back. A header whose
    # GUID is not zero is left alone. -> @{ Ok; Changed; Message }
    param([Parameter(Mandatory = $true)][string]$Target, [int]$Sector = 512, [string]$SaveDir = '', [int]$DiskNumber = -1)
    $s = $null; $off = $false
    try {
        $r = Open-PbStream -Target $Target
        try {
            $h1 = Read-TdSector $r 1 $Sector
            if ([Text.Encoding]::ASCII.GetString($h1, 0, 8) -ne 'EFI PART') { return @{ Ok = $true; Changed = $false; Message = 'No GPT header; nothing to do.' } }
            $zero = $true; for ($i = 56; $i -lt 72; $i++) { if ($h1[$i] -ne 0) { $zero = $false; break } }
            if (-not $zero) { return @{ Ok = $true; Changed = $false; Message = 'The disk already has its own GUID.' } }
            $alt = [int64][BitConverter]::ToUInt64($h1, 32)
            $h2 = Read-TdSector $r $alt $Sector
            if ([Text.Encoding]::ASCII.GetString($h2, 0, 8) -ne 'EFI PART') { throw ('no backup GPT header at sector ' + $alt) }
        } finally { $r.Close() }
        if ($SaveDir) {
            New-Item -ItemType Directory -Force -Path $SaveDir | Out-Null
            $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
            [System.IO.File]::WriteAllBytes((Join-Path $SaveDir ('gpt-header-1-before-guid-' + $stamp + '.bin')), $h1)
            [System.IO.File]::WriteAllBytes((Join-Path $SaveDir ('gpt-header-' + $alt + '-before-guid-' + $stamp + '.bin')), $h2)
        }
        $g = [guid]::NewGuid().ToByteArray()   # the mixed-endian layout GPT stores on disk
        $new = @{}
        foreach ($pair in @(@(1, $h1), @($alt, $h2))) {
            $h = [byte[]]$pair[1].Clone()
            [Array]::Copy($g, 0, $h, 56, 16)
            $hs = [int][BitConverter]::ToUInt32($h, 12)
            if ($hs -lt 92 -or $hs -gt $Sector) { throw ('odd GPT header size ' + $hs) }
            for ($i = 16; $i -lt 20; $i++) { $h[$i] = 0 }
            [Array]::Copy([BitConverter]::GetBytes([uint32](Get-PbCrc32 $h 0 $hs)), 0, $h, 16, 4)
            $new[[int64]$pair[0]] = $h
        }
        $off = Enter-TdWrite $DiskNumber
        $s = Open-PbStream -Target $Target -Write
        foreach ($lba in @($new.Keys)) { $s.Position = $lba * $Sector; $s.Write($new[$lba], 0, $Sector) }
        $s.Flush(); $s.Close(); $s = $null
        $r = Open-PbStream -Target $Target
        try {
            foreach ($lba in @($new.Keys)) {
                $now = Read-TdSector $r $lba $Sector
                for ($i = 0; $i -lt $Sector; $i++) { if ($now[$i] -ne $new[$lba][$i]) { throw ('read back differs at sector ' + $lba) } }
            }
        } finally { $r.Close() }
        return @{ Ok = $true; Changed = $true; Message = ('The disk got a fresh GUID ' + ([guid]$g).ToString() + ' (TestDisk had left it at zero).') }
    } catch {
        return @{ Ok = $false; Changed = $false; Message = ('The disk GUID could not be set: ' + $_.Exception.Message + '.') }
    } finally {
        if ($s) { $s.Close() }
        if ($DiskNumber -ge 0) { Exit-TdWrite $DiskNumber $off }
    }
}

function Get-TdConsoleColors {
    # 1395B: the console colour table (ColorTable00..15, as 0x00BBGGRR) for the full TestDisk's window, in the
    # Ianitor palette. TestDisk draws with black (0), white (7) and bright white (15), and its selected line in
    # reverse video; red, green and yellow for status. So: 0 = slate, 7 = text, 15 = warm white, 4 = bad, 2 = good,
    # 6 = amber, 8 = slate-sel, 1/3/5 = slate shades and info.
    $rgb = @('171C27', '313B4F', '7FB98A', '6AB0C4', 'D9776B', '2A3344', 'E8A33D', 'E6E9EF',
             '8A93A3', '6AB0C4', '7FB98A', '6AB0C4', 'D9776B', 'F6C76A', 'E8A33D', 'FFF6E2')
    $out = @()
    foreach ($h in $rgb) {
        $r = [Convert]::ToInt32($h.Substring(0, 2), 16); $g = [Convert]::ToInt32($h.Substring(2, 2), 16); $b = [Convert]::ToInt32($h.Substring(4, 2), 16)
        $out += [int]($r + ($g * 256) + ($b * 65536))
    }
    return , $out
}

function Set-TdConsoleLook([string]$Title) {
    # 1395B: the console keeps settings per window title under HKCU\Console\<title>; cmd's "start" gives the title.
    # Ianitor colours, Consolas, larger. Used for the full TestDisk (TestDisk-I) and the full PhotoRec (1430B).
    $k = 'HKCU:\Console\' + $Title
    if (-not (Test-Path $k)) { [void](New-Item -Path $k -Force) }
    $c = Get-TdConsoleColors
    for ($i = 0; $i -lt 16; $i++) { Set-ItemProperty -Path $k -Name ('ColorTable{0:00}' -f $i) -Value $c[$i] -Type DWord }
    Set-ItemProperty -Path $k -Name 'ScreenColors' -Value 0x07 -Type DWord      # text (7) on slate (0)
    Set-ItemProperty -Path $k -Name 'PopupColors' -Value 0x60 -Type DWord       # slate on amber
    Set-ItemProperty -Path $k -Name 'FaceName' -Value 'Consolas' -Type String
    Set-ItemProperty -Path $k -Name 'FontFamily' -Value 0x36 -Type DWord
    Set-ItemProperty -Path $k -Name 'FontWeight' -Value 400 -Type DWord
    Set-ItemProperty -Path $k -Name 'FontSize' -Value 0x00140000 -Type DWord    # 20 px high
    Set-ItemProperty -Path $k -Name 'WindowSize' -Value 0x00280078 -Type DWord  # 120 columns, 40 rows
    Set-ItemProperty -Path $k -Name 'ScreenBufferSize' -Value 0x00280078 -Type DWord
}

function Start-TdConsole([string]$Exe, [string]$Title, [string]$LogDir) {
    # the full TestDisk or PhotoRec in its own console window titled $Title, in Ianitor colours; its log (/log) goes to
    # $LogDir, the folder it runs in
    try { Set-TdConsoleLook $Title } catch { }
    New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
    Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\cmd.exe') -ArgumentList @('/c', 'start', ('"' + $Title + '"'), '/d', ('"' + $LogDir + '"'), ('"' + $Exe + '"'), '/log') -WindowStyle Hidden
}
