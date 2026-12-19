<#
  IanitorEffigi.ps1 - Effigi ("Copy to a new disk", card 504): the engine. PURE LIBRARY: dot-source it; it runs nothing
  on load and has no window code. PowerShell 5.1, ASCII only. Our own code (MIT); it drives GNU ddrescue, sgdisk64
  (GPT fdisk) and ntfs-3g's ntfscat / ntfscluster (GPL tools; their full source is on a give-away stick, ianitorpe\effigi\source).

  Decisions: 510-529 (the disk-copy thread's answers file), 557-567, item 1B (rawdev ntfs build after its read test),
  item 4B ($Bitmap read with libntfs, read only, the failing volume is never mounted). Plan: the disk-copy thread's
  PLAN.md, "Order of work" step 1.

  What it does for one old disk and one new disk:
    disks       Get-EffigiDisks: every disk with model, serial, size, sector size, its own partition-table reading
                (GPT / MBR, read only) and what each partition holds (IanitorProbe.ps1). Disks without a usable serial
                get a Viper-style identity (model + size + layout). Test-EffigiNewDisk says in plain words why a disk
                cannot be the new disk (the stick, the old disk, smaller (514A), another sector size, ...).
    device      /dev/sdX from the disk number, CHECKED before every run: the first and last MiB read through /dev/sdX
                (ddrescue) and through \\.\PhysicalDriveN (native read) must be the same bytes (test 1, 563A). Disk
                numbers above 25: stop.
    plan        Get-EffigiPlan: the areas to copy, in order (527A): the table area at the start, the Windows partition,
                EFI, recovery, the rest. NTFS: used space only (513B), from $Bitmap read ONCE with ntfscat (4B) and
                kept in the copy folder; anything else (BitLocker, ext4, ZFS, LUKS, ...) whole. A GPT recovery
                partition that is the last partition is written straight to the END of the new disk (515A), so C:
                can grow into the space before it.
    copy        ddrescue -d -f -n, then -r3 (512A), -b = sector size, --timeout (526A), one map file + one domain map
                in \ianitorpe\copies\<date>-<old serial>-<new serial>\ on the stick; the same pair goes on from the map
                (517A). The worker (IanitorEffigiWorker.ps1) runs it in its own process.
    after       Invoke-EffigiAfter: new disk GUIDs (sgdisk -G -e, or a new MBR signature), the moved recovery
                partition's table entry, sgdisk -v, disk online and writable, C: grown to its maximum, bcdboot onto the
                copy's EFI partition when it holds a Windows (518A), and the files hit by unreadable areas listed with
                ntfscluster (528A).
  Before the copy the old disk's and the new disk's tables are saved with IanitorPartBackup.ps1 into the copy folder.

  TEST MODE (image files): Get-EffigiDisks -FakeJson <file> lists disks from a JSON file; each names an "Image" file
  that stands for the whole disk. The same code runs; the steps that need Windows' Storage API (online, grow,
  bcdboot) are skipped and say so, and partitions are read from an extracted copy where ntfs-3g needs a device.

  Main calls: Get-EffigiTools, Get-EffigiDisks, Test-EffigiNewDisk, Test-EffigiDeviceMap, Get-EffigiPlan,
  Find-EffigiCopyFolder, New-EffigiCopyFolder, Start-EffigiDdrescue, Read-EffigiMap, Get-EffigiProgress,
  Invoke-EffigiAfter, Get-EffigiBadFiles.
#>

$PSDefaultParameterValues['ConvertFrom-Json:DateKind'] = 'String'   # PowerShell 7 turns ISO times in JSON into DateTime; keep them as text, as 5.1 does (5.1 ignores this)
if (-not (Get-Command Backup-IanitorPartTable -ErrorAction SilentlyContinue) -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'IanitorPartBackup.ps1'))) { . (Join-Path $PSScriptRoot 'IanitorPartBackup.ps1') }
if (-not (Get-Command Resolve-IanitorPartitionId -ErrorAction SilentlyContinue) -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'IanitorProbe.ps1'))) { . (Join-Path $PSScriptRoot 'IanitorProbe.ps1') }
# the disk suite's shared logic (1421A 1426A): the one stick finder, the in-use notes
if (-not (Get-Command Get-IanitorStickDisks -ErrorAction SilentlyContinue) -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'IanitorDiskShared.ps1'))) { . (Join-Path $PSScriptRoot 'IanitorDiskShared.ps1') }

# evidence basics (9 Dec 2026, NIST DI-RM-05): Viper's hidden-space reader (Get-FgHiddenInfo), shared, not copied. On the
# stick IanitorWipe.ps1 sits beside this file; in the repo it is in footgun\. NON-FATAL: without it the report says so.
if (-not (Get-Command Get-FgHiddenInfo -ErrorAction SilentlyContinue)) {
    foreach ($efW in @((Join-Path $PSScriptRoot 'IanitorWipe.ps1'), (Join-Path (Split-Path -Parent $PSScriptRoot) 'footgun\IanitorWipe.ps1'))) {
        if (Test-Path -LiteralPath $efW) { try { . $efW } catch { }; break }
    }
}

$script:EfMiB = 1048576
$script:EfTimeoutSec = 300       # 526A: "the disk stopped answering". PROVISIONAL: the time is to be set by a test.
$script:EfMergeGap = 1048576      # used-space runs closer than this are read as one (fewer seeks on a failing disk)
$script:EfGptEfi = 'C12A7328-F81F-11D2-BA4B-00A0C93EC93B'
$script:EfGptMsr = 'E3C9E316-0B5C-4DB8-817D-F92DF00215AE'
$script:EfGptRec = 'DE94BBA4-06D1-4D40-A16A-BFD50179D6AC'
$script:EfGptData = 'EBD0A0A2-B9E5-4433-87C0-68B6B72699C7'
$script:EfGptLdm = @('5808C8AA-7E8F-42E0-85D2-E1E90434CFB3', 'AF9B60A0-1431-4F62-BC68-3311714A69AD')
# image formats (1360A: all six); qemu-img's names for them; the ones Windows cannot open by itself (1362C)
$script:EfFormats = @('vhdx', 'vhd', 'img', 'qcow2', 'vmdk', 'vdi', 'hdd')   # the formats a result can have (hdd = Parallels)
# 2536B: read only, "experimental support": Apple .dmg, QED, qcow v1, bochs, cloop (qemu-img reads them; none is written)
$script:EfExtra = @('dmg', 'qed', 'qcow', 'bochs', 'cloop')
$script:EfQemuNames = @{ vhdx = 'vhdx'; vhd = 'vpc'; img = 'raw'; qcow2 = 'qcow2'; vmdk = 'vmdk'; vdi = 'vdi'; hdd = 'parallels'; dmg = 'dmg'; qed = 'qed'; qcow = 'qcow'; bochs = 'bochs'; cloop = 'cloop' }
$script:EfForeign = @('qcow2', 'vmdk', 'vdi', 'hdd', 'dmg', 'qed', 'qcow', 'bochs', 'cloop')
# formats of a file that are known by their first bytes too, and that are refused when the name says one and the bytes another
$script:EfByHeader = @('hdd', 'dmg', 'qed', 'qcow', 'bochs', 'cloop', 'mrimgx')   # mrimgx = Macrium Reflect X (2544A): by its last 12 bytes
# 2537A: two results that have the ending of a format already listed but are made in one special way. Variant key = what the
# window's button and the job carry; Base = the format (and ending) it is made as.
$script:EfVariants = @{ esxi = 'vmdk'; azure = 'vhd' }
$script:EfRawAlso = @('raw', 'dd', 'bin', 'iso')   # 1366A: raw images under other endings, read as .img
$script:EfEwf = @('e01', 'ex01')                   # E01 / Ex01 (Expert Witness): read and written through libewf's programs
# 2540B step 3, 2541A: compressed raw images. Read (gzip, xz, zstd; unpacked to a temporary raw file first, 2542A); only
# zstd is written (as a result).
$script:EfPacked = @('gz', 'xz', 'zst')
$script:EfPackedTo = @('zst', 'clonezilla')   # results made from a raw working copy: a .img.zst file, or a Clonezilla image folder named name.clonezilla (2550A-2553B)
$script:EfQemuPath = ''

# ---------------------------------------------------------------------------
# Tools and small helpers
# ---------------------------------------------------------------------------

function Get-EffigiTools {
    # where ddrescue, sgdisk64, ntfscat and ntfscluster are. -Bin first, then beside this file (effigi\, disktools\),
    # then PATH. The ntfs tools may come from their own folder (-NtfsBin: the rawdev build, 1B).
    param([string]$Bin = '', [string]$NtfsBin = '')
    $dirs = @()
    foreach ($d in @($NtfsBin, $Bin, (Join-Path $PSScriptRoot 'effigi'), (Join-Path $PSScriptRoot 'disktools'), $PSScriptRoot)) { if ($d) { $dirs += $d } }
    $find = {
        param([string]$Name, [string[]]$In)
        foreach ($d in $In) { $p = Join-Path $d $Name; if (Test-Path -LiteralPath $p) { return (Get-Item -LiteralPath $p).FullName } }
        $g = Get-Command $Name -ErrorAction SilentlyContinue; if ($g) { return $g.Source }
        return ''
    }
    $plain = @($dirs | Where-Object { $_ -ne $NtfsBin })
    $t = [ordered]@{
        Ddrescue = (& $find 'ddrescue.exe' $plain); Sgdisk = (& $find 'sgdisk64.exe' $plain)
        NtfsCat = (& $find 'ntfscat.exe' $dirs); NtfsCluster = (& $find 'ntfscluster.exe' $dirs)
        Missing = @(); Ok = $false
    }
    foreach ($k in @('Ddrescue', 'Sgdisk', 'NtfsCat', 'NtfsCluster')) { if (-not $t[$k]) { $t.Missing += $k } }
    # ddrescue and sgdisk64 are needed; without the ntfs tools NTFS is copied whole and bad files are not listed
    $t.Ok = (-not ($t.Missing -contains 'Ddrescue') -and -not ($t.Missing -contains 'Sgdisk'))
    return [pscustomobject]$t
}

function Invoke-EfNative {
    # a native tool, output captured; never a terminating error from its stderr. Returns @{ Code; Out (lines); Text }
    param([string]$Exe, [string[]]$Arguments, [string]$WorkDir = '')
    $ErrorActionPreference = 'Continue'
    if (-not $Exe -or (-not (Test-Path -LiteralPath $Exe) -and -not (Get-Command -Name $Exe -CommandType Application -ErrorAction SilentlyContinue))) {
        $msg = 'Tool not found on this system: ' + $Exe
        return @{ Code = -1; Out = @($msg); Text = $msg }
    }
    if ($WorkDir) { Push-Location -LiteralPath $WorkDir }
    try { $o = @(& $Exe @Arguments 2>&1 | ForEach-Object { [string]$_ }); $c = $LASTEXITCODE }
    finally { if ($WorkDir) { Pop-Location } }
    return @{ Code = $c; Out = $o; Text = ($o -join "`n") }
}

function Invoke-EfToFile {
    # a native tool whose STDOUT is binary data (ntfscat): straight into a file, never through the PowerShell pipeline
    param([string]$Exe, [string[]]$Arguments, [string]$OutFile, [string]$ErrFile)
    $q = @($Arguments | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } })
    $p = Start-Process -FilePath $Exe -ArgumentList ($q -join ' ') -NoNewWindow -Wait -PassThru -RedirectStandardOutput $OutFile -RedirectStandardError $ErrFile
    $err = ''; try { $err = [IO.File]::ReadAllText($ErrFile) } catch { }
    return @{ Code = $p.ExitCode; Err = $err.Trim() }
}

function Get-EfDevice([int]$Number) {
    # disk N = /dev/sd + letter N (a = 0); above 25 the msys runtime names it differently: refused until handled
    if ($Number -lt 0 -or $Number -gt 25) { return '' }
    return ('/dev/sd' + [char](97 + $Number))
}

function Get-EfSerialOk([string]$Serial) {
    # Viper's rule (Get-FgConfirmCode, 137C): a real serial has 6+ letters/digits and is not a placeholder
    $s = ($Serial -replace '[^A-Za-z0-9]', '').ToUpper()
    if ($s.Length -lt 6) { return $false }
    return -not ($s -match '^(0+|F+|1234567890.*|123456.*|DEFAULTSTRING|TOBEFILLEDBYOEM|NONE|UNKNOWN)$')
}

function Get-EfSafeName([string]$s) {
    $t = ($s -replace '[^A-Za-z0-9_-]', ''); if ($t.Length -gt 24) { $t = $t.Substring($t.Length - 24) }
    if (-not $t) { return 'noserial' }
    return $t
}

function Format-EfSize([double]$Bytes) {
    # 1506: the suite's one size format (Format-IanitorDiskSize: binary units, one decimal for GB and TB, always a dot)
    if (Get-Command Format-IanitorDiskSize -ErrorAction SilentlyContinue) { return (Format-IanitorDiskSize $Bytes) }
    $inv = [Globalization.CultureInfo]::InvariantCulture
    if ($Bytes -ge 1TB) { return (($Bytes / 1TB).ToString('N1', $inv) + ' TB') }
    if ($Bytes -ge 1GB) { return (($Bytes / 1GB).ToString('N1', $inv) + ' GB') }
    if ($Bytes -ge 1MB) { return (($Bytes / 1MB).ToString('N0', $inv) + ' MB') }
    return (($Bytes / 1KB).ToString('N0', $inv) + ' KB')
}

function Get-EfWords([string]$Reason, [string]$Doing = 'copy') {
    # 1507: the suite's one set of refusal sentences (Get-IanitorWhy); the same words here when a build has not
    # shipped the shared file
    if (Get-Command Get-IanitorWhy -ErrorAction SilentlyContinue) { $t = Get-IanitorWhy -Reason $Reason -Doing $Doing; if ($t) { return $t } }
    $done = @{ copy = 'copied'; copyto = 'copied to'; copyfrom = 'copied from' }[$Doing]; if (-not $done) { $done = 'used' }
    switch ($Reason) {
        'stick' { return 'This is the IanitorPE stick.' }
        'source' { return 'IanitorPE was started from this disk.' }
        'running' { return 'This disk holds the running IanitorPE (X:).' }
        'system' { return 'This is the disk the running Windows started from.' }
        'nomedia' { return 'There is no card or disk in this drive.' }
        'outside' { return ('Outside IanitorPE only virtual test disks (VHD/VHDX) can be ' + $done + '.') }
    }
    return ''
}

function Read-EfBytes([string]$Target, [long]$Offset, [int]$Count) {
    # native read (GENERIC_READ only, IanitorPartBackup.ps1) of a disk or an image file; a qcow2, vmdk or vdi file
    # through qemu-img (1362C: its bytes on disk are not the disk it holds)
    $f = Get-EfSourceFormat $Target
    if ($f -eq 'mrimgx') { throw 'The disk inside a Macrium image cannot be read until it has been converted.' }   # 2544A
    if ($f -in $script:EfEwf) { return (Read-EfEwfBytes $Target $Offset $Count) }   # an E01: through ewfexport
    if ($f -in $script:EfPacked) { return (Read-EfPackedBytes $Target $Offset $Count) }   # gzip, xz, zstd: unpacked as far as needed
    if ($f -in $script:EfForeign) { return (Read-EfQemuBytes $Target $Offset $Count) }
    $s = Open-PbStream -Target $Target
    try { return (Read-PbBytes $s $Offset $Count) } finally { $s.Close() }
}

function Write-EfBytes([string]$Target, [long]$Offset, [byte[]]$Bytes, [int]$Sector = 512) {
    # native WRITE of a few bytes (the new MBR signature); the caller has checked the disk is the new disk.
    # A disk takes only whole sectors (4 bytes at 440 failed: "IO operation will not work", VM test 4 Dec), so the
    # sectors around the bytes are read, patched and written back whole.
    if ($Sector -lt 512) { $Sector = 512 }
    $start = [long][math]::Floor($Offset / $Sector) * $Sector
    $end = [long][math]::Ceiling(($Offset + $Bytes.Length) / $Sector) * $Sector
    $s = Open-PbStream -Target $Target -Write
    try {
        $buf = Read-PbBytes $s $start ([int]($end - $start))
        [Array]::Copy($Bytes, 0, $buf, [int]($Offset - $start), $Bytes.Length)
        $s.Position = $start; $s.Write($buf, 0, $buf.Length); $s.Flush()
    } finally { $s.Close() }
}

# ---------------------------------------------------------------------------
# Partition table, read by ourselves (the same code for disks and image files)
# ---------------------------------------------------------------------------

function Read-EffigiTable {
    # @{ Style = GPT|MBR|RAW; DiskGuid; Signature; Partitions; EntryCount; EntrySize; Note }. GPT: the primary header,
    # else the backup header (a failing disk may have lost LBA 1). MBR: the four primary entries; an extended
    # partition is one area (copied whole).
    param([string]$Target, [long]$Size, [int]$Sector = 512)
    $r = @{ Style = 'RAW'; DiskGuid = ''; Signature = 0; Partitions = @(); EntryCount = 0; EntrySize = 0; Note = '' }
    $head = Read-EfBytes $Target 0 ([int][math]::Min([long]$script:EfMiB, $Size))
    if ($head.Length -lt 512 -or $head[510] -ne 0x55 -or $head[511] -ne 0xAA) {
        if ($head.Length -ge (2 * $Sector) -and [Text.Encoding]::ASCII.GetString($head, $Sector, 8) -ne 'EFI PART') { return $r }
    }
    $protective = $false
    for ($e = 0; $e -lt 4; $e++) { if ($head[446 + 16 * $e + 4] -eq 0xEE) { $protective = $true } }
    $hdr = $null; $hdrBuf = $null; $hdrOff = 0
    if ($head.Length -ge (2 * $Sector) -and [Text.Encoding]::ASCII.GetString($head, $Sector, 8) -eq 'EFI PART') { $hdrBuf = $head; $hdrOff = $Sector }
    elseif ($protective) {
        $last = Read-EfBytes $Target ($Size - $Sector) $Sector
        if ([Text.Encoding]::ASCII.GetString($last, 0, 8) -eq 'EFI PART') { $hdrBuf = $last; $hdrOff = 0; $r.Note = 'The disk''s main partition table is damaged. A spare copy of it was used instead.' }
    }
    if ($hdrBuf) {
        $r.Style = 'GPT'
        $g = New-Object byte[] 16; [Array]::Copy($hdrBuf, $hdrOff + 56, $g, 0, 16); $r.DiskGuid = ([Guid]::new($g)).ToString().ToUpper()
        $entLba = [BitConverter]::ToUInt64($hdrBuf, $hdrOff + 72)
        $n = [BitConverter]::ToUInt32($hdrBuf, $hdrOff + 80); $es = [BitConverter]::ToUInt32($hdrBuf, $hdrOff + 84)
        if ($es -lt 128 -or $es -gt 4096 -or ($es % 8) -ne 0 -or $n -gt 4096) { throw ('The partition table of this disk looks wrong (' + $n + ' entries of ' + $es + ' bytes).') }
        $r.EntryCount = [int]$n; $r.EntrySize = [int]$es
        $entBytes = [int]([math]::Ceiling(([double]$n * $es) / $Sector) * $Sector)
        $ent = Read-EfBytes $Target ([long]$entLba * $Sector) $entBytes
        $parts = @(); $win = 0
        for ($i = 0; $i -lt $n; $i++) {
            $o = $i * $es
            $tg = New-Object byte[] 16; [Array]::Copy($ent, $o, $tg, 0, 16)
            $type = ([Guid]::new($tg)).ToString().ToUpper()
            if ($type -eq '00000000-0000-0000-0000-000000000000') { continue }
            $pg = New-Object byte[] 16; [Array]::Copy($ent, $o + 16, $pg, 0, 16)
            $first = [BitConverter]::ToUInt64($ent, $o + 32); $lastL = [BitConverter]::ToUInt64($ent, $o + 40)
            if ($lastL -lt $first) { continue }
            $attr = [BitConverter]::ToUInt64($ent, $o + 48)
            $name = ([Text.Encoding]::Unicode.GetString($ent, $o + 56, 72)).TrimEnd([char]0)
            $win++
            $kind = 'data'
            if ($type -eq $script:EfGptEfi) { $kind = 'efi' } elseif ($type -eq $script:EfGptMsr) { $kind = 'msr' }
            elseif ($type -eq $script:EfGptRec) { $kind = 'recovery' } elseif ($script:EfGptLdm -contains $type) { $kind = 'dynamic' }
            elseif ($type -ne $script:EfGptData) { $kind = 'other' }
            $parts += [pscustomobject]@{ Index = ($i + 1); WinNumber = $win; Offset = [long]$first * $Sector; Size = [long]($lastL - $first + 1) * $Sector
                TypeGuid = $type; MbrType = $null; PartGuid = ([Guid]::new($pg)).ToString().ToUpper(); Attributes = $attr.ToString('X16'); Name = $name
                Kind = $kind; Fs = ''; IsNtfs = $false; Id = $null }
        }
        $r.Partitions = @($parts | Sort-Object Offset)
        return $r
    }
    $r.Style = 'MBR'; $r.Signature = [BitConverter]::ToUInt32($head, 440)
    $parts = @()
    for ($e = 0; $e -lt 4; $e++) {
        $o = 446 + 16 * $e; $ty = [int]$head[$o + 4]
        if ($ty -eq 0) { continue }
        $lba = [BitConverter]::ToUInt32($head, $o + 8); $cnt = [BitConverter]::ToUInt32($head, $o + 12)
        if ($cnt -eq 0) { continue }
        $kind = 'data'
        if ($ty -eq 0x05 -or $ty -eq 0x0F -or $ty -eq 0x85) { $kind = 'extended' } elseif ($ty -eq 0x27) { $kind = 'recovery' }
        elseif ($ty -eq 0xEF) { $kind = 'efi' } elseif ($ty -eq 0x42) { $kind = 'dynamic' }
        elseif (@(0x07, 0x0B, 0x0C, 0x0E, 0x06, 0x17) -notcontains $ty) { $kind = 'other' }
        $parts += [pscustomobject]@{ Index = ($e + 1); WinNumber = ($e + 1); Offset = [long]$lba * $Sector; Size = [long]$cnt * $Sector
            TypeGuid = ''; MbrType = $ty; PartGuid = ''; Attributes = ''; Name = ''; Kind = $kind; Fs = ''; IsNtfs = $false; Id = $null
            Active = ($head[$o] -eq 0x80) }
    }
    $r.Partitions = @($parts | Sort-Object Offset)
    return $r
}

# ---------------------------------------------------------------------------
# Disks
# ---------------------------------------------------------------------------

function Get-EfStickDisks {
    # the IanitorPE stick(s), the PE's own source drive and X: as disk numbers -> @{ <number> = 'why' }. The rule of
    # Viper's Get-FgStickLetters (every drive holding \ianitorpe\stick.id or \w11ppi\stick.id), found by letter.
    # 1421A: the shared finder (IanitorDiskShared.ps1), both ways of 253 (the letter's disk, and each disk's own
    # letters); the code below it only when a build has not shipped that file.
    # 1507: each in the suite's words (the stick, the drive IanitorPE started from, the running X:), the strongest first
    $out = @{}
    if (Get-Command Get-IanitorStickDisks -ErrorAction SilentlyContinue) {
        $f = Get-IanitorStickDisks
        foreach ($k in @(@($f.Running.Keys) + @($f.Source.Keys) + @($f.Stick.Keys))) { $out[[int]$k] = Get-IanitorStickWhy (Test-IanitorStickDisk -Finder $f -Number ([int]$k)) }
        return $out
    }
    $letters = @()
    foreach ($ch in [char[]]'CDEFGHIJKLMNOPQRSTUVWYZ') {
        foreach ($m in @('ianitorpe\stick.id', 'w11ppi\stick.id')) {
            $hit = $false; try { $hit = [IO.File]::Exists([string]$ch + ':\' + $m) } catch { }
            if ($hit) { $letters += [string]$ch; break }
        }
    }
    foreach ($l in $letters) { try { foreach ($p in @(Get-Partition -DriveLetter $l -ErrorAction Stop)) { $out[[int]$p.DiskNumber] = (Get-EfWords 'stick') } } catch { } }
    $src = ''
    try { $v = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control' -Name 'PEBootRamdiskSourceDrive' -ErrorAction Stop).PEBootRamdiskSourceDrive; if ($v) { $src = ([string]$v).Substring(0, 1) } } catch { }
    foreach ($l in @($src, 'X')) {
        if (-not $l) { continue }
        try { foreach ($p in @(Get-Partition -DriveLetter $l -ErrorAction Stop)) { if (-not $out.ContainsKey([int]$p.DiskNumber)) { $out[[int]$p.DiskNumber] = (Get-EfWords $(if ($l -eq 'X') { 'running' } else { 'source' })) } } } catch { }
    }
    return $out
}

function Test-EfIsPe {
    # 2607A2: the shared live-system test (IanitorDiskShared.ps1, loaded at the top); without it: not live (fails closed)
    if (-not (Get-Command Test-IanitorWinLiveSystem -ErrorAction SilentlyContinue)) { return $false }
    try { return [bool](Test-IanitorWinLiveSystem) } catch { return $false }
}

function Add-EfPartitionIds($Disk) {
    # what each partition holds (IanitorProbe.ps1, read only); for real disks also Windows' partition number by offset
    $src = $null
    # a qcow2, vmdk or vdi file: the probe reads the file's own bytes, not the disk inside, so what each partition
    # holds is not read (its partitions are copied whole anyway)
    if ($Disk.QemuFormat -or $Disk.EwfFormat -or $Disk.PackedFormat -or $Disk.CzFormat -or $Disk.MrFormat) { return }
    if (Get-Command Open-IanitorProbeSource -ErrorAction SilentlyContinue) { try { $src = Open-IanitorProbeSource -Path $Disk.Target -Size ([uint64]$Disk.Size) } catch { $src = $null } }
    $winParts = @()
    if (-not $Disk.IsImage) { try { $winParts = @(Get-Partition -DiskNumber $Disk.Number -ErrorAction Stop) } catch { } }
    try {
        foreach ($p in @($Disk.Partitions)) {
            $wp = @($winParts | Where-Object { [long]$_.Offset -eq $p.Offset })
            if ($wp.Count) { $p.WinNumber = [int]$wp[0].PartitionNumber }
            if ($src) {
                $gt = ''; if ($p.TypeGuid) { $gt = '{' + $p.TypeGuid + '}' }
                try { $p.Id = Resolve-IanitorPartitionId -Source $src -Offset $p.Offset -Size ([uint64]$p.Size) -GptType $gt -MbrType $p.MbrType } catch { }
            }
            if ($p.Id) { $p.Fs = [string]$p.Id.Name; if ($p.Id.Note) { $p.Fs = [string]$p.Id.Note } }
            # NTFS also when the type is a system one (a recovery partition is NTFS inside): the boot sector decides
            $p.IsNtfs = ($p.Fs -eq 'NTFS')
        }
    } finally { if ($src) { Close-IanitorProbeSource $src } }
}

function Get-EfIdentity($Disk, [switch]$NoLayout) {
    # what tells this disk again: the serial when it is a real one, else model + size + layout (Viper's way).
    # -NoLayout: model + size only, for finding the NEW disk of a copy again (its layout changes as it is copied to)
    # an image file is told by its path (the same image again = the same pair, 517A)
    if ($Disk.ImageFile) { return ('image:' + ([IO.Path]::GetFullPath([string]$Disk.ImageFile)).ToLowerInvariant()) }
    if (Get-EfSerialOk $Disk.Serial) { return ('serial:' + $Disk.Serial) }
    if ($NoLayout) { return ('model:' + $Disk.Model + '|size:' + $Disk.Size) }
    $bits = @(foreach ($p in @($Disk.Partitions)) { ([string]$p.Offset + '+' + [string]$p.Size) })
    return ('model:' + $Disk.Model + '|size:' + $Disk.Size + '|layout:' + ($bits -join ';'))
}

function Test-EffigiSameTo {
    # is $New the To disk the window picked ($Picked = its Identity then)? The worker asks before anything is written.
    # A disk without a serial is told by its layout, and a copy that was stopped (or went quiet) has already written
    # the From disk's table onto it, while the window still holds the layout it read at pick time: Go on was refused
    # every time (VM test 4 Dec). So when the pair goes on in its copy folder (-Resumed), the To disk is also taken
    # when its model and size match and its partitions are now exactly the From disk's: what the copy put there.
    param([string]$Picked, $New, $Old, [switch]$Resumed)
    if (-not $Picked) { return $true }
    if ([string]$New.Identity -eq $Picked) { return $true }
    if (-not $Resumed -or -not $Old) { return $false }
    if (-not $Picked.StartsWith((Get-EfIdentity $New -NoLayout) + '|layout:')) { return $false }
    $lay = { param($d) (@(foreach ($p in @($d.Partitions)) { ([string]$p.Offset + '+' + [string]$p.Size) }) -join ';') }
    $nl = & $lay $New
    return ([bool]$nl -and $nl -eq (& $lay $Old))
}

function New-EfDisk([hashtable]$h) {
    $d = [pscustomobject]$h
    $tab = $null; $note = ''
    try { $tab = Read-EffigiTable -Target $d.Target -Size $d.Size -Sector $d.SectorSize } catch { $note = $(if ([string]$_.Exception.Message -like 'The partition table of this disk looks wrong*') { [string]$_.Exception.Message } else { 'The partition table of this disk could not be read.' }) }
    if ($tab) { $d.Style = $tab.Style; $d.Partitions = @($tab.Partitions); $d.DiskGuid = $tab.DiskGuid; $d.Signature = $tab.Signature; $d.EntryCount = $tab.EntryCount; $d.EntrySize = $tab.EntrySize; $note = $tab.Note }
    $d.TableNote = $note
    if (@($d.Partitions).Count) { Add-EfPartitionIds $d }
    $d.SerialOk = (Get-EfSerialOk $d.Serial)
    $d.Identity = Get-EfIdentity $d
    return $d
}

function Get-EfBaseDisk {
    # every field a disk object has. IsImage = the disk IS a raw image file (Target = its path). The image fields
    # (1350-1357): ImageFile = the image file this disk stands for (a raw .img, or a VHD/VHDX attached as a disk);
    # ImageFormat img | vhd | vhdx; ImageAttached = attached by Effigi (detach when done); IsImageTarget = the copy
    # goes INTO this image (1354A: nothing changed inside it); WholeOnly = copy every byte (a raw .img as the From
    # disk: ntfs-3g cannot read a partition inside a file without copying it out first). QemuFormat = a qcow2, vmdk
    # or vdi file as the From disk (1362C): read, and written to a disk, through qemu-img.
    return @{ Number = -1; Model = ''; Serial = ''; Size = [long]0; SectorSize = 512; PhysSector = 512; Bus = ''; Style = 'RAW'
              UniqueId = ''; IsBoot = $false; IsSystem = $false; IsOffline = $false; IsReadOnly = $false; Target = ''; Device = ''
              IsImage = $false; Partitions = @(); DiskGuid = ''; Signature = 0; EntryCount = 0; EntrySize = 0; TableNote = ''
              SerialOk = $false; Identity = ''; Refuse = @(); IsPeHost = $false; Media = ''
              ImageFile = ''; ImageFormat = ''; ImageAttached = $false; IsImageTarget = $false; WholeOnly = $false; QemuFormat = ''
              EwfFormat = ''; Ewf = $null   # an E01 / Ex01 as the From image: its kind, and what ewfinfo says is inside
              MrFormat = ''; MrNeed = [long]0; MrNotes = @()   # a Macrium Reflect X image as the From image (made into a VHDX by the job, 2544A)
              CzFormat = ''; CzJoinNeed = [long]0   # a Clonezilla image folder as the From image (rebuilt as a raw file by the job)
              PackedFormat = ''; PackedExact = $true   # a gzip, xz or zstd raw image as the From image (unpacked by the job); PackedExact = its size is certain
              Ata = $null }   # Ata: TEST ONLY, a made-up answer of the drive (a fake disk with "Hpa"); real disks are asked by Get-FgHiddenInfo
}

function Get-EffigiDisks {
    # every disk Windows sees (or, with -FakeJson, the test disks of a JSON file). Reads only.
    param([string]$FakeJson = '')
    $out = @()
    $base = Get-EfBaseDisk
    if ($FakeJson) {
        $dir = Split-Path -Parent ([IO.Path]::GetFullPath($FakeJson))
        $list = Get-Content -LiteralPath $FakeJson -Raw | ConvertFrom-Json   # PS 5.1: never @( ... | ConvertFrom-Json) (one item: the array)
        foreach ($f in $list) {
            $h = $base.Clone()
            $img = [IO.Path]::GetFullPath((Join-Path $dir ([string]$f.Image)))
            $h.Number = [int]$f.Number; $h.Model = [string]$f.Model; $h.Serial = [string]$f.Serial; $h.Bus = 'File'
            if ($f.Bus) { $h.Bus = [string]$f.Bus }; if ($f.Media) { $h.Media = [string]$f.Media }   # test renders: how a real disk looks
            $h.Size = [long](Get-Item -LiteralPath $img).Length; $h.Target = $img; $h.Device = $img; $h.IsImage = $true
            $h.UniqueId = 'IMAGE-' + $img
            if ($f.SectorSize) { $h.SectorSize = [int]$f.SectorSize; $h.PhysSector = [int]$f.SectorSize }
            if ($f.IsStick) { $h.Refuse = @((Get-EfWords 'stick')) }
            # TEST ONLY: what the drive would say about hidden space ({ "Hpa": {"User": sectors, "Native": sectors}, "Dco": sectors }, or "NoAnswer")
            if ($f.Hpa -or $f.Dco) {
                $h.Ata = @{ Ok = $true; HpaSupported = [bool]$f.Hpa; DcoSupported = [bool]$f.Dco; UserSectors = [uint64]$(if ($f.Hpa) { $f.Hpa.User } else { [Math]::Floor([double]$h.Size / $h.SectorSize) }); NativeSectors = [uint64]$(if ($f.Hpa) { $f.Hpa.Native } else { 0 }); DcoSectors = [uint64]$(if ($f.Dco) { $f.Dco } else { 0 }) }
            } elseif ($f.Healthy) { $h.Ata = @{ Ok = $true; HpaSupported = $true; DcoSupported = $true; UserSectors = [uint64]($h.Size / 512); NativeSectors = [uint64]($h.Size / 512); DcoSectors = [uint64]($h.Size / 512) } }
            $out += (New-EfDisk $h)
        }
        return $out
    }
    $sticks = Get-EfStickDisks
    $isPe = Test-EfIsPe
    $shared = [bool](Get-Command Get-IanitorWinDisks -ErrorAction SilentlyContinue)
    $all = @()
    if ($shared) { $all = @(Get-IanitorWinDisks); if (-not $all.Count) { return @() } } else { try { $all = @(Get-Disk -ErrorAction Stop | Sort-Object Number) } catch { return @() } }
    # HDD or SSD, for the disk's picture (4 Dec 2026). NON-FATAL: without it the picture is a plain disk.
    $media = @{}
    if ($shared) { $media = Get-IanitorWinMediaMap } else { try { foreach ($pd in @(Get-PhysicalDisk -ErrorAction Stop)) { $media[[string]$pd.DeviceId] = [string]$pd.MediaType } } catch { } }
    foreach ($g in $all) {
        $h = $base.Clone()
        if ($media.ContainsKey([string]$g.Number)) { $h.Media = $media[[string]$g.Number] }
        $h.Number = [int]$g.Number; $h.Model = ([string]$g.FriendlyName).Trim(); $h.Serial = ([string]$g.SerialNumber).Trim()
        $h.Size = [long]$g.Size; $h.Bus = [string]$g.BusType; $h.UniqueId = [string]$g.UniqueId
        $ss = [int]$g.LogicalSectorSize; if ($ss -le 0) { $ss = 512 }; $h.SectorSize = $ss
        $ps = [int]$g.PhysicalSectorSize; if ($ps -le 0) { $ps = $ss }; $h.PhysSector = $ps
        $h.IsBoot = [bool]$g.IsBoot; $h.IsSystem = [bool]$g.IsSystem; $h.IsOffline = [bool]$g.IsOffline; $h.IsReadOnly = [bool]$g.IsReadOnly
        $h.Target = '\\.\PhysicalDrive' + $g.Number; $h.Device = Get-EfDevice $g.Number
        $ref = @()
        if ($sticks.ContainsKey([int]$g.Number)) { $ref += $sticks[[int]$g.Number] }
        if ($g.IsBoot -or $g.IsSystem) { $ref += (Get-EfWords 'system') }
        if (-not $h.Device) { $ref += ('This copy tool cannot use a disk numbered above 25 (this disk is number ' + $g.Number + ').') }
        if ([long]$g.Size -lt 1MB) { $ref += (Get-EfWords 'nomedia') }
        $h.Refuse = $ref
        $h.IsPeHost = $isPe
        $d = $null
        try { $d = New-EfDisk $h } catch { $h.TableNote = $_.Exception.Message; $d = [pscustomobject]$h }
        $out += $d
    }
    return $out
}

function Test-EffigiOldDisk($Old) {
    # @() = can be the old disk (it is only read). Reasons otherwise.
    return @($Old.Refuse)
}

function Test-EffigiNewDisk {
    # @() = this disk can be the new disk for that old disk; else the reasons, in plain words (514A, sector sizes ...)
    param($Old, $New)
    $why = @()
    $why += @($New.Refuse)
    # 2451: an identity made of model, size and layout is not proof of the same disk (a resumed copy has already written the
    # From disk's layout onto the To disk): for those compare the unique id (and the number/target below) instead
    $sameId = ([string]$New.Identity -eq [string]$Old.Identity)
    if ($sameId -and ([string]$New.Identity).Contains('|layout:')) { $sameId = ([string]$New.UniqueId -ne '' -and [string]$New.UniqueId -eq [string]$Old.UniqueId) }
    if ($sameId -or $New.Target -eq $Old.Target -or ($New.Number -eq $Old.Number -and $New.IsImage -eq $Old.IsImage)) { $why += 'This is the From disk.' }
    if ([long]$New.Size -lt [long]$Old.Size) { $why += ('Too small: ' + (Format-EfSize $New.Size) + ', the From disk is ' + (Format-EfSize $Old.Size) + '. The To disk must be at least as big.') }
    if ([int]$New.SectorSize -ne [int]$Old.SectorSize) { $why += ('The two disks use different sector sizes (' + $New.SectorSize + '-byte against ' + $Old.SectorSize + '-byte), so the copy cannot be started.') }
    if ($New.IsReadOnly) { $why += 'It is write-protected: unlock it first.' }
    if (-not $New.IsImage -and -not $New.ImageFile -and -not $New.IsPeHost -and [string]$New.Bus -ne 'File Backed Virtual') { $why += (Get-EfWords 'outside' 'copyto') }
    return $why
}

function Test-EffigiStillSame {
    # right before anything is read for the copy or written: the disk with that number is still the one picked
    param($Disk, [string]$FakeJson = '')
    if ($Disk.IsImage) {
        # a qcow2, vmdk or vdi file is smaller than the disk it holds: there, the file only has to be there
        if ($Disk.QemuFormat -or $Disk.EwfFormat -or $Disk.PackedFormat -or $Disk.CzFormat -or $Disk.MrFormat) { if (-not (Test-Path -LiteralPath $Disk.Target)) { return ('The image ' + $Disk.Target + ' is gone.') }; return '' }
        if (-not (Test-Path -LiteralPath $Disk.Target) -or (Get-Item -LiteralPath $Disk.Target).Length -ne $Disk.Size) { return ('The image ' + $Disk.Target + ' changed.') }
        return ''
    }
    $stop = 'Disk ' + $Disk.Number + ' changed since it was picked (was a disk plugged in or out?). Nothing was done.'
    try { $g = Get-Disk -Number $Disk.Number -ErrorAction Stop } catch { return $stop }
    if ([string]$g.UniqueId -ne [string]$Disk.UniqueId -or [long]$g.Size -ne [long]$Disk.Size -or ([string]$g.FriendlyName).Trim() -ne $Disk.Model -or ([string]$g.SerialNumber).Trim() -ne $Disk.Serial) { return $stop }
    return ''
}

# ---------------------------------------------------------------------------
# /dev/sdX, checked before every run (test 1, 563A)
# ---------------------------------------------------------------------------

function Test-EffigiDeviceMap {
    # the first and the last MiB through the copy tool's name for the disk ($Disk.Device, read by ddrescue) and through
    # Windows ($Disk.Target, native read) must be the same bytes. @{ Ok; Message }. Reads only.
    param($Disk, $Tools, [string]$WorkDir)
    if (-not $Disk.Device) { return @{ Ok = $false; Message = ('This copy tool cannot use a disk numbered above 25 (this disk is number ' + $Disk.Number + '). Nothing was copied.') } }
    $len = [int][math]::Min([long]$script:EfMiB, [long]$Disk.Size)
    $tailPos = [long]$Disk.Size - $len
    $tag = 'devcheck-' + $Disk.Number + '-' + (Get-Date -Format 'HHmmssfff')
    $res = @()
    foreach ($a in @(@('head', [long]0), @('tail', $tailPos))) {
        $f = Join-Path $WorkDir ($tag + '-' + $a[0] + '.bin'); $m = $f + '.map'
        $r = Invoke-EfNative $Tools.Ddrescue @('-q', '-d', '-b', [string]$Disk.SectorSize, '-i', [string]$a[1], '-o', '0', '-s', [string]$len, $Disk.Device, $f, $m)
        $ok = $false
        try {
            if ((Test-Path -LiteralPath $f) -and (Get-Item -LiteralPath $f).Length -eq $len) {
                $viaTool = [IO.File]::ReadAllBytes($f)
                $viaWin = Read-EfBytes $Disk.Target $a[1] $len
                $sha = [Security.Cryptography.SHA256]::Create()
                $ok = ([BitConverter]::ToString($sha.ComputeHash($viaTool)) -eq [BitConverter]::ToString($sha.ComputeHash($viaWin)))
            }
        } catch { $ok = $false }
        foreach ($x in @($f, $m)) { if (Test-Path -LiteralPath $x) { Remove-Item -LiteralPath $x -Force -ErrorAction SilentlyContinue } }
        $res += @{ Part = $a[0]; Ok = $ok; Code = $r.Code }
    }
    $bad = @($res | Where-Object { -not $_.Ok })
    if ($bad.Count) { return @{ Ok = $false; Message = ('The copy tool and Windows do not see the same data on disk ' + $Disk.Number + ', so nothing was copied. Unplug extra disks, press Look again and try once more. (Details: ' + (($bad | ForEach-Object { $(if ($_.Part -eq 'head') { 'first MiB differs' } else { 'last MiB differs' }) }) -join ', ') + '; ' + $Disk.Device + '.)') } }
    return @{ Ok = $true; Message = ($Disk.Device + ' = disk ' + $Disk.Number + ' (first and last MiB identical)') }
}

# ---------------------------------------------------------------------------
# Used space (513B, 4B): $Bitmap read once, with ntfscat, read only
# ---------------------------------------------------------------------------

function Get-EffigiNtfsGeometry {
    # the NTFS boot sector at -Offset: @{ Ok; BytesPerSector; ClusterSize; TotalSectors; Clusters }
    param([string]$Target, [long]$Offset, [int]$Sector = 512)
    $g = @{ Ok = $false; BytesPerSector = 0; ClusterSize = 0; TotalSectors = [long]0; Clusters = [long]0 }
    $b = Read-EfBytes $Target $Offset ([math]::Max(512, $Sector))
    if ([Text.Encoding]::ASCII.GetString($b, 3, 8) -ne 'NTFS    ') { return $g }
    $bps = [int][BitConverter]::ToUInt16($b, 11); $spcRaw = [int]$b[13]
    if ($spcRaw -gt 128) { $spc = [int][math]::Pow(2, 256 - $spcRaw) } else { $spc = $spcRaw }
    if ($bps -lt 256 -or $spc -lt 1) { return $g }
    $g.BytesPerSector = $bps; $g.ClusterSize = $bps * $spc
    $g.TotalSectors = [long][BitConverter]::ToUInt64($b, 0x28)
    $g.Clusters = [long][math]::Floor([double]$g.TotalSectors / $spc)
    $g.Ok = ($g.Clusters -gt 0)
    return $g
}

function Get-EfPartitionDevice($Disk, $Part, [string]$WorkDir, $Tools, [switch]$ForNew) {
    # the name ntfs-3g opens for one partition: /dev/sdXN (Windows' partition number) on a disk. TEST MODE: the
    # partition copied out of the image into WorkDir (ntfs-3g cannot be given an offset inside a file).
    if (-not $Disk.IsImage) { return ($Disk.Device + [string]$Part.WinNumber) }
    $f = Join-Path $WorkDir ('part-' + $(if ($ForNew) { 'new' } else { 'old' }) + '-' + $Part.Index + '.img')
    if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force }
    $s = [IO.File]::Open($Disk.Target, 'Open', 'Read', 'ReadWrite'); $o = [IO.File]::Create($f)
    try {
        $s.Position = $Part.Offset; $left = [long]$Part.Size; $buf = New-Object byte[] (4MB)
        while ($left -gt 0) { $n = $s.Read($buf, 0, [int][math]::Min([long]$buf.Length, $left)); if ($n -le 0) { break }; $o.Write($buf, 0, $n); $left -= $n }
    } finally { $s.Close(); $o.Close() }
    return $f
}

function Get-EffigiUsedRuns {
    # used clusters of one NTFS partition as absolute disk byte ranges (sorted, merged within EfMergeGap), from
    # $Bitmap (inode 6) read with ntfscat and kept as <Folder>\bitmap-p<n>.bin. A bitmap already in the folder is
    # used again (never read twice: 513B). @{ Ok; Runs; Used; Message; Geometry }
    param($Disk, $Part, $Tools, [string]$Folder)
    $r = @{ Ok = $false; Runs = @(); Used = [long]0; Message = ''; Geometry = $null }
    if (-not $Tools.NtfsCat) { $r.Message = 'ntfscat.exe is missing: copied whole'; return $r }
    try { $geo = Get-EffigiNtfsGeometry -Target $Disk.Target -Offset $Part.Offset -Sector $Disk.SectorSize } catch { $r.Message = 'boot sector not readable: copied whole'; return $r }
    if (-not $geo.Ok) { $r.Message = 'no NTFS boot sector: copied whole'; return $r }
    $r.Geometry = $geo
    if ([long]$geo.Clusters * $geo.ClusterSize -gt $Part.Size) { $r.Message = 'the NTFS volume claims more than its partition: copied whole'; return $r }
    $bmp = Join-Path $Folder ('bitmap-p' + $Part.Index + '.bin')
    $need = [long][math]::Ceiling($geo.Clusters / 8.0)
    if (-not (Test-Path -LiteralPath $bmp) -or (Get-Item -LiteralPath $bmp).Length -lt $need) {
        $tmp = $bmp + '.part'
        $dev = Get-EfPartitionDevice $Disk $Part $Folder $Tools
        try { $x = Invoke-EfToFile $Tools.NtfsCat @('-f', '-i', '6', $dev) $tmp ($bmp + '.err.txt') }
        finally { if ($Disk.IsImage -and (Test-Path -LiteralPath $dev)) { Remove-Item -LiteralPath $dev -Force } }
        if ($x.Code -ne 0 -or -not (Test-Path -LiteralPath $tmp) -or (Get-Item -LiteralPath $tmp).Length -lt $need) {
            $r.Message = '$Bitmap not readable (ntfscat exit ' + $x.Code + $(if ($x.Err) { ': ' + ($x.Err -split "`n")[0] } else { '' }) + '): copied whole'
            if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force }
            return $r
        }
        Move-Item -LiteralPath $tmp -Destination $bmp -Force
    }
    $bits = [IO.File]::ReadAllBytes($bmp)
    $cs = [long]$geo.ClusterSize; $base = [long]$Part.Offset
    $runs = New-Object System.Collections.Generic.List[object]
    $start = [long]-1; $used = [long]0
    $nClu = [long]$geo.Clusters
    # a 1 TB disk has a 32 MB bitmap: a PowerShell loop per byte is too slow, so whole runs of 0x00 (free) and 0xFF
    # (used) bytes are skipped with a regex over the bytes as Latin-1 text (one char per byte; the PE has no compiler)
    $txt = [Text.Encoding]::GetEncoding(28591).GetString($bits, 0, [int]$need)
    $reNotFree = New-Object Text.RegularExpressions.Regex '[^\x00]'
    $reNotUsed = New-Object Text.RegularExpressions.Regex '[^\xFF]'
    $byte = 0
    while ($byte -lt $need) {
        if ($start -lt 0) { $m = $reNotFree.Match($txt, $byte) } else { $m = $reNotUsed.Match($txt, $byte) }
        if (-not $m.Success) { break }
        $byte = $m.Index
        $v = $bits[$byte]
        for ($k = 0; $k -lt 8; $k++) {
            $c = [long]$byte * 8 + $k
            if ($c -ge $nClu) { break }
            $on = (($v -shr $k) -band 1) -eq 1
            if ($on -and $start -lt 0) { $start = $c }
            elseif (-not $on -and $start -ge 0) { $runs.Add(@($start, $c)); $used += ($c - $start); $start = -1 }
        }
        $byte++
    }
    if ($start -ge 0) { $runs.Add(@($start, $nClu)); $used += ($nClu - $start) }
    # to byte ranges, merged across small gaps; plus the end of the partition past the last cluster (the backup boot
    # sector lives there)
    $out = New-Object System.Collections.Generic.List[object]
    foreach ($ru in $runs) {
        $a = $base + $ru[0] * $cs; $b = $base + $ru[1] * $cs
        if ($out.Count -and ($a - $out[$out.Count - 1][1]) -le $script:EfMergeGap) { $out[$out.Count - 1][1] = $b } else { $out.Add(@($a, $b)) }
    }
    $tailA = $base + $nClu * $cs; $tailB = $base + [long]$Part.Size
    if ($tailB -gt $tailA) { if ($out.Count -and $out[$out.Count - 1][1] -ge $tailA - $script:EfMergeGap) { $out[$out.Count - 1][1] = $tailB } else { $out.Add(@($tailA, $tailB)) } }
    $r.Runs = $out.ToArray(); $r.Used = $used * $cs; $r.Ok = $true
    $r.Message = 'used space only: ' + (Format-EfSize $r.Used) + ' of ' + (Format-EfSize $Part.Size)
    return $r
}

# ---------------------------------------------------------------------------
# The plan
# ---------------------------------------------------------------------------

function Get-EfPartLabel($Part) {
    $k = @{ efi = 'EFI system'; msr = 'Microsoft reserved'; recovery = 'Recovery'; data = 'Data'; extended = 'Extended (logical partitions)'; dynamic = 'Dynamic disk'; other = 'Partition' }[$Part.Kind]
    $s = 'Partition ' + $Part.Index + ' (' + $k
    if ($Part.Fs -and $Part.Fs -ne $k) { $s += ', ' + $Part.Fs }
    return ($s + ')')
}

function Get-EffigiPlan {
    # what gets copied, where to and in which order. Reads $Bitmap of each NTFS partition (once; kept in -Folder).
    # @{ Ok; Message; Areas; DomainFile; DomainBytes; Windows; RecoveryMove; Notes; EveryByte }
    # -EveryByte (1455A, for TestDisk): ONE area, the whole disk from byte 0 to its end, also the empty space and what
    # lies between and after the partitions (where TestDisk looks for lost partitions). Nothing moves; and nothing is
    # changed on the copy afterwards (1470A): no Windows partition to grow, no recovery partition to move.
    param($Old, $New, $Tools, [Parameter(Mandatory = $true)][string]$Folder, [switch]$EveryByte)
    $plan = @{ Ok = $false; Message = ''; Areas = @(); DomainFile = (Join-Path $Folder 'domain.map'); DomainBytes = [long]0
               Windows = $null; RecoveryMove = $null; Notes = @(); EveryByte = [bool]$EveryByte }
    $why = @(Test-EffigiNewDisk -Old $Old -New $New)
    if ($why.Count) { $plan.Message = ($why -join ' '); return $plan }
    if ($EveryByte) {
        $plan.Notes += 'Every byte (for TestDisk): the whole disk is copied as it is, also its empty space. Nothing is changed on the copy afterwards.'
        $plan.Areas = @([pscustomobject]@{ Name = 'Whole disk, every byte'; Kind = 'whole'; PartIndex = 0; InPos = [long]0; Size = [long]$Old.Size; OutPos = [long]0; UsedOnly = $false; Runs = @(); Used = [long]$Old.Size; Note = 'every byte, also the empty space' })
        if ([long]$Old.Size % [long]$Old.SectorSize) { $plan.Message = 'The From disk''s size does not line up with its sector size, so this tool cannot copy it. Nothing was written.'; return $plan }
        $plan.DomainBytes = Write-EffigiDomain -Areas $plan.Areas -DiskSize $Old.Size -File $plan.DomainFile
        $plan.Ok = $true
        $plan.Message = 'Ready: every byte, ' + (Format-EfSize $plan.DomainBytes) + ', in 1 area.'
        return $plan
    }
    if ($Old.Style -eq 'RAW' -or -not @($Old.Partitions).Count) {
        $plan.Notes += 'The From disk has no partition table that can be read: the whole disk is copied.'
    }
    if (@($Old.Partitions | Where-Object { $_.Kind -eq 'dynamic' }).Count) { $plan.Notes += 'Dynamic disk: copied whole, partition by partition as Windows recorded them.' }
    $ss = [long]$Old.SectorSize
    $parts = @($Old.Partitions | Sort-Object Offset)
    $areas = New-Object System.Collections.Generic.List[object]
    if (-not $parts.Count) {
        $areas.Add([pscustomobject]@{ Name = 'Whole disk'; Kind = 'whole'; PartIndex = 0; InPos = [long]0; Size = [long]$Old.Size; OutPos = [long]0; UsedOnly = $false; Runs = @(); Used = [long]$Old.Size; Note = '' })
    } else {
        $first = [long]$parts[0].Offset
        if ($first -gt 0) { $areas.Add([pscustomobject]@{ Name = 'Partition table and boot code'; Kind = 'head'; PartIndex = 0; InPos = [long]0; Size = $first; OutPos = [long]0; UsedOnly = $false; Runs = @(); Used = $first; Note = '' }) }
        # 515A: a GPT recovery partition that is the LAST partition goes straight to the end of the new disk
        $lastP = $parts[$parts.Count - 1]
        $moveTo = [long]-1
        # an image is the From disk exactly (1354A): nothing moves inside it
        if ($Old.Style -eq 'GPT' -and $lastP.Kind -eq 'recovery' -and [long]$New.Size -gt [long]$Old.Size -and $parts.Count -gt 1 -and -not $New.IsImageTarget) {
            $entSectors = [long][math]::Ceiling([double]([long]$Old.EntryCount * [long]$Old.EntrySize) / $ss)
            $lastUsable = ([long]$New.Size / $ss) - $entSectors - 2            # last usable LBA on the new disk
            $endByte = ($lastUsable + 1) * $ss
            $moveTo = [long]([math]::Floor([double]($endByte - [long]$lastP.Size) / $script:EfMiB)) * $script:EfMiB
            if ($moveTo -le [long]$lastP.Offset) { $moveTo = -1 }
            else { $plan.RecoveryMove = @{ Index = $lastP.Index; From = [long]$lastP.Offset; To = $moveTo; Size = [long]$lastP.Size; TypeGuid = $lastP.TypeGuid; Name = $lastP.Name; Attributes = $lastP.Attributes } }
        }
        if ($Old.Style -eq 'MBR' -and $lastP.Kind -eq 'recovery') { $plan.Notes += 'MBR disk: the recovery partition stays where it is (moving it is only built for GPT); C: grows only if it is the last partition.' }
        $win = @($parts | Where-Object { $_.Kind -eq 'data' -and $_.IsNtfs } | Sort-Object Size -Descending)
        if ($win.Count) { $plan.Windows = $win[0] }
        # 527A: the Windows partition first, then EFI, recovery, the rest by place on the disk
        $order = @()
        if ($plan.Windows) { $order += $plan.Windows }
        $order += @($parts | Where-Object { $_.Kind -eq 'efi' })
        $order += @($parts | Where-Object { $_.Kind -eq 'recovery' })
        $order += @($parts | Where-Object { $order -notcontains $_ })
        foreach ($p in $order) {
            $a = [pscustomobject]@{ Name = (Get-EfPartLabel $p); Kind = 'part'; PartIndex = $p.Index; InPos = [long]$p.Offset; Size = [long]$p.Size
                OutPos = [long]$p.Offset; UsedOnly = $false; Runs = @(); Used = [long]$p.Size; Note = 'copied whole' }
            if ($plan.RecoveryMove -and $p.Index -eq $plan.RecoveryMove.Index) { $a.OutPos = $moveTo; $a.Note = 'copied whole, to the end of the To disk' }
            if ($p.IsNtfs -and $Old.WholeOnly) { $a.Note = 'NTFS in a .img file: copied whole' }
            elseif ($p.IsNtfs) {
                $u = Get-EffigiUsedRuns -Disk $Old -Part $p -Tools $Tools -Folder $Folder
                if ($u.Ok) { $a.UsedOnly = $true; $a.Runs = $u.Runs; $a.Used = $u.Used }
                $a.Note = $u.Message
                if ($plan.RecoveryMove -and $p.Index -eq $plan.RecoveryMove.Index) { $a.Note += ', to the end of the To disk' }
            } elseif ($p.Fs -and $p.Kind -ne 'msr') { $a.Note = $p.Fs + ': copied whole' }
            $areas.Add($a)
        }
        # an image is the From disk exactly (1354A): also what lies after the last partition (the GPT's backup copy,
        # which a disk copy writes anew with sgdisk -e)
        $endP = [long]0; foreach ($p in $parts) { $endP = [math]::Max($endP, [long]$p.Offset + [long]$p.Size) }
        if ($New.IsImageTarget -and $endP -lt [long]$Old.Size) {
            $areas.Add([pscustomobject]@{ Name = 'Backup partition table'; Kind = 'tail'; PartIndex = 0; InPos = $endP; Size = ([long]$Old.Size - $endP); OutPos = $endP; UsedOnly = $false; Runs = @(); Used = ([long]$Old.Size - $endP); Note = 'copied whole' })
        }
    }
    foreach ($a in $areas) {
        if ([long]$a.InPos % $ss -or [long]$a.Size % $ss -or [long]$a.OutPos % $ss) { $plan.Message = ($a.Name + ' is laid out in a way this tool cannot copy (it does not line up with the disk''s sector size). Nothing was written.'); return $plan }
        if ([long]$a.OutPos + [long]$a.Size -gt [long]$New.Size) { $plan.Message = ($a.Name + ' would go past the end of the To disk. Choose a bigger disk. Nothing was written.'); return $plan }
    }
    $plan.Areas = $areas.ToArray()
    $plan.DomainBytes = Write-EffigiDomain -Areas $plan.Areas -DiskSize $Old.Size -File $plan.DomainFile
    $plan.Ok = $true
    $plan.Message = 'Ready: ' + (Format-EfSize $plan.DomainBytes) + ' to copy in ' + $plan.Areas.Count + $(if ($plan.Areas.Count -eq 1) { ' area.' } else { ' areas.' })
    return $plan
}

function Write-EffigiDomain {
    # ddrescue's domain map (-m): every byte of the old disk once, '+' = copy, '?' = leave. Contiguous from 0 (ddrescue
    # refuses a map with holes, checked 3 Dec). Returns the bytes inside the domain.
    param($Areas, [long]$DiskSize, [string]$File)
    $iv = New-Object System.Collections.Generic.List[object]
    foreach ($a in $Areas) {
        if ($a.UsedOnly) { foreach ($r in $a.Runs) { $iv.Add(@([long]$r[0], [long]$r[1])) } }
        else { $iv.Add(@([long]$a.InPos, ([long]$a.InPos + [long]$a.Size))) }
    }
    $sorted = @($iv | Sort-Object { $_[0] })
    $merged = New-Object System.Collections.Generic.List[object]
    foreach ($x in $sorted) {
        if ($merged.Count -and $x[0] -le $merged[$merged.Count - 1][1]) { if ($x[1] -gt $merged[$merged.Count - 1][1]) { $merged[$merged.Count - 1][1] = $x[1] } }
        else { $merged.Add(@($x[0], $x[1])) }
    }
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('# Effigi domain map (ddrescue -m): + = copied, ? = not copied')
    $lines.Add('0x00000000     ?               1')
    $pos = [long]0; $total = [long]0
    foreach ($m in $merged) {
        if ($m[0] -gt $pos) { $lines.Add(('0x{0:X8}  0x{1:X8}  ?' -f $pos, ($m[0] - $pos))) }
        $lines.Add(('0x{0:X8}  0x{1:X8}  +' -f $m[0], ($m[1] - $m[0]))); $total += ($m[1] - $m[0]); $pos = $m[1]
    }
    if ($pos -lt $DiskSize) { $lines.Add(('0x{0:X8}  0x{1:X8}  ?' -f $pos, ($DiskSize - $pos))) }
    [IO.File]::WriteAllLines($File, $lines.ToArray(), (New-Object Text.ASCIIEncoding))
    return $total
}

# ---------------------------------------------------------------------------
# The copy folder (517A)
# ---------------------------------------------------------------------------

function Get-EffigiCopiesRoot {
    # <stick>\ianitorpe\copies (the stick found as Disks finds it); '' when there is no stick
    if (Get-Command Find-IanitorStick -ErrorAction SilentlyContinue) { try { $s = Find-IanitorStick; if ($s) { return (Join-Path (([string]$s).Substring(0, 2) + '\') 'ianitorpe\copies') } } catch { } }
    return ''
}

function Get-EfPairMode($Pair) {
    # 'used' (only the used space, 513B; a pair.json from before 1455A has no Mode) or 'every-byte' (1455A)
    if ($Pair -and [string]$Pair.Mode) { return [string]$Pair.Mode }
    return 'used'
}

function Find-EffigiCopyFolder {
    # the newest copy folder of exactly this pair AND this mode (517A: go on from its map), or ''. An every-byte copy
    # never goes on from a used-space map, nor the other way round (their domains differ).
    param([string]$Root, $Old, $New, [ValidateSet('used', 'every-byte')][string]$Mode = 'used')
    if (-not $Root -or -not (Test-Path -LiteralPath $Root)) { return '' }
    foreach ($d in @(Get-ChildItem -LiteralPath $Root -Directory | Sort-Object Name -Descending)) {
        $j = Join-Path $d.FullName 'pair.json'
        if (-not (Test-Path -LiteralPath $j)) { continue }
        try { $p = Get-Content -LiteralPath $j -Raw | ConvertFrom-Json } catch { continue }
        if ((Get-EfPairMode $p) -ne $Mode) { continue }
        if ([string]$p.Old.Identity -eq $Old.Identity -and [string]$p.New.Key -eq (Get-EfIdentity $New -NoLayout)) { return $d.FullName }
    }
    return ''
}

function Get-EffigiEveryByteCopies {
    # 1455A, for TestDisk: the every-byte copies of this From disk on the stick, newest first. Matched by its identity,
    # or by model + size (Old.Key) when it has no serial and its layout changed since (a table TestDisk wrote back).
    # @( @{ Folder; Made; Done; Pct; Bad; Target; IsImage } ): Target = the image file, or the To disk's key.
    param([string]$Root, $Old)
    $out = @()
    if (-not $Root -or -not (Test-Path -LiteralPath $Root)) { return $out }
    $key = Get-EfIdentity $Old -NoLayout
    foreach ($d in @(Get-ChildItem -LiteralPath $Root -Directory | Sort-Object Name -Descending)) {
        $j = Join-Path $d.FullName 'pair.json'
        if (-not (Test-Path -LiteralPath $j)) { continue }
        try { $p = Get-Content -LiteralPath $j -Raw | ConvertFrom-Json } catch { continue }
        if ((Get-EfPairMode $p) -ne 'every-byte') { continue }
        if ([string]$p.Old.Identity -ne $Old.Identity -and -not ([string]$p.Old.Key -and [string]$p.Old.Key -eq $key)) { continue }
        $i = Get-EffigiCopyInfo $d.FullName
        $nk = [string]$p.New.Key
        $out += @{ Folder = $d.FullName; Made = $i.Made; Done = $i.Done; Pct = $i.Pct; Bad = $i.Bad
                   Target = $(if ($nk -like 'image:*') { $nk.Substring(6) } else { $nk }); IsImage = ($nk -like 'image:*') }
    }
    return $out
}

function Get-EffigiUnreadRuns {
    # 1455A: the areas of the domain that were NOT read: bad ('-' '/' '*') and not tried ('?', or outside the map).
    # @( @(pos, end) ), old-disk positions, merged and in order. For an every-byte copy the domain is the whole disk.
    param([string]$Map, [string]$DomainFile)
    $dom = @((Read-EffigiMap $DomainFile).Blocks | Where-Object { $_[2] -eq '+' })
    $ok = @((Read-EffigiMap $Map).Blocks | Where-Object { $_[2] -eq '+' } | Sort-Object { $_[0] })
    $out = New-Object System.Collections.Generic.List[object]
    foreach ($d in $dom) {
        $pos = [long]$d[0]; $end = [long]$d[0] + [long]$d[1]
        foreach ($m in $ok) {
            $ma = [long]$m[0]; $mb = [long]$m[0] + [long]$m[1]
            if ($mb -le $pos -or $ma -ge $end) { continue }
            if ($ma -gt $pos) { $out.Add(@($pos, $ma)) }
            $pos = [math]::Max($pos, $mb)
            if ($pos -ge $end) { break }
        }
        if ($pos -lt $end) { $out.Add(@($pos, $end)) }
    }
    $merged = New-Object System.Collections.Generic.List[object]
    foreach ($x in $out) {
        if ($merged.Count -and $x[0] -le $merged[$merged.Count - 1][1]) { $merged[$merged.Count - 1][1] = [math]::Max([long]$merged[$merged.Count - 1][1], [long]$x[1]) }
        else { $merged.Add(@([long]$x[0], [long]$x[1])) }
    }
    return $merged.ToArray()
}

function New-EffigiCopyFolder {
    param([string]$Root, $Old, $New, [ValidateSet('used', 'every-byte')][string]$Mode = 'used')
    $name = (Get-Date -Format 'yyyyMMdd-HHmm') + '-' + (Get-EfSafeName $Old.Serial) + '-' + (Get-EfSafeName $New.Serial)
    $f = Join-Path $Root $name; $i = 2
    while (Test-Path -LiteralPath $f) { $f = Join-Path $Root ($name + '-' + $i); $i++ }
    New-Item -ItemType Directory -Force -Path $f | Out-Null
    $pair = [ordered]@{
        Made = (Get-Date).ToString('s')
        Mode = $Mode
        Old = [ordered]@{ Identity = $Old.Identity; Key = (Get-EfIdentity $Old -NoLayout); Model = $Old.Model; Serial = $Old.Serial; Size = $Old.Size; Number = $Old.Number; Style = $Old.Style }
        New = [ordered]@{ Key = (Get-EfIdentity $New -NoLayout); Identity = $New.Identity; IdentityBefore = $New.Identity; Model = $New.Model; Serial = $New.Serial; Size = $New.Size; Number = $New.Number }
    }
    [IO.File]::WriteAllText((Join-Path $f 'pair.json'), ($pair | ConvertTo-Json -Depth 4), (New-Object Text.ASCIIEncoding))
    return $f
}

function Get-EffigiCopyInfo([string]$Folder) {
    # what the window says about a copy folder it would go on in: @{ Folder; Made (DateTime or $null); Pct; Rescued; Bad;
    # Done } read from pair.json, plan.json and the map. Reads only; '' folder -> $null.
    if (-not $Folder -or -not (Test-Path -LiteralPath $Folder)) { return $null }
    $i = @{ Folder = $Folder; Made = $null; Pct = 0; Rescued = [long]0; Bad = [long]0; Done = $false; Mode = 'used' }
    try { $p = Get-Content -LiteralPath (Join-Path $Folder 'pair.json') -Raw | ConvertFrom-Json; $i.Mode = Get-EfPairMode $p; $i.Made = [DateTime]::Parse([string]$p.Made) } catch { }
    try {
        $pl = Get-Content -LiteralPath (Join-Path $Folder 'plan.json') -Raw | ConvertFrom-Json
        $g = Get-EffigiProgress -Map (Join-Path $Folder 'copy.map') -DomainFile (Join-Path $Folder 'domain.map') -Areas @($pl.Areas)
        $i.Pct = $g.Pct; $i.Rescued = $g.Rescued; $i.Bad = $g.Bad; $i.Done = ($g.Domain -gt 0 -and $g.Todo -le 0)
    } catch { }
    return $i
}

function Set-EffigiNewDiskOffline {
    # HANDOVER item 1 (ntfs-3g v2 usage notes): ddrescue may only write onto a disk with NO mounted volumes. A first copy
    # starts on an empty disk, but once the table is copied Windows may mount what it finds, and a resumed copy starts
    # on a disk that already has partitions. So before every write the new disk is taken offline (raw writes to an
    # offline disk work: test 1 went on through Windows' own "Collision" offline). The after-steps bring it online.
    # @{ Ok; Message }. Image files: nothing to do.
    param($New)
    if ($New.IsImage) { return @{ Ok = $true; Message = 'image file: nothing mounted' } }
    try {
        $g = Get-Disk -Number $New.Number -ErrorAction Stop
        if (-not $g.IsOffline) {
            Set-Disk -Number $New.Number -IsOffline $true -ErrorAction Stop
            Start-Sleep -Milliseconds 500
            $g = Get-Disk -Number $New.Number -ErrorAction Stop
        }
        if ($g.IsOffline) { return @{ Ok = $true; Message = ('disk ' + $New.Number + ' offline: none of its volumes are mounted') } }
        return @{ Ok = $false; Message = ('Windows is still using the To disk (disk ' + $New.Number + '), so it cannot be copied to. Nothing was written. Close any program that uses it, or unplug it and plug it in again.') }
    } catch { return @{ Ok = $false; Message = ('Windows is still using the To disk (disk ' + $New.Number + '), so it cannot be copied to. Nothing was written. Close any program that uses it, or unplug it and plug it in again.') } }
}

function Set-EffigiPairNewIdentity([string]$Folder, $New) {
    # after the copy the new disk holds partitions: its identity (when it has no serial) changes; keep both
    $j = Join-Path $Folder 'pair.json'
    try { $p = Get-Content -LiteralPath $j -Raw | ConvertFrom-Json; $p.New.Identity = $New.Identity; [IO.File]::WriteAllText($j, ($p | ConvertTo-Json -Depth 4), (New-Object Text.ASCIIEncoding)) } catch { }
}

# ---------------------------------------------------------------------------
# ddrescue
# ---------------------------------------------------------------------------

function Get-EffigiDdrescueArgs {
    # one run of one area. -Pass Fast (-n: no scraping) or Retry (-r3) (512A). -d always (test 2b). The map file
    # positions are the OLD disk's; -o puts the area where it belongs on the new disk.
    param($Old, $New, $Area, [ValidateSet('Fast', 'Retry')][string]$Pass, [string]$Map, [string]$Domain, [string]$EventLog,
          [int]$TimeoutSec = $script:EfTimeoutSec, [string]$TestBadMap = '', [string]$MaxRate = '')
    $a = @('-q', '-d', '-f', '-b', [string]$Old.SectorSize, '--mapfile-interval=5')
    if ($Pass -eq 'Fast') { $a += '-n' } else { $a += '-r3' }
    if ($TimeoutSec -gt 0) { $a += ('--timeout=' + $TimeoutSec + 's') }
    $a += @('-i', [string]$Area.InPos, '-s', [string]$Area.Size, '-o', [string]$Area.OutPos)
    if ($Domain) { $a += @('-m', $Domain) }
    if ($EventLog) { $a += ('--log-events=' + $EventLog) }
    if ($TestBadMap) { $a += @('-H', $TestBadMap) }   # TEST ONLY: ddrescue's test mode, these areas fail to read
    if ($MaxRate) { $a += ('--max-read-rate=' + $MaxRate) }   # TEST ONLY: slow it down to test Stop
    $a += @($Old.Device, $New.Device, $Map)
    return $a
}

function Start-EffigiDdrescue {
    # starts ddrescue hidden; returns the Process (the worker polls it, Stop kills it: the map survives a hard kill,
    # test 2a). Output to <OutBase>.out.txt / .err.txt.
    param($Tools, [string[]]$Arguments, [string]$OutBase)
    $q = @($Arguments | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } })
    $p = Start-Process -FilePath $Tools.Ddrescue -ArgumentList ($q -join ' ') -NoNewWindow -PassThru -RedirectStandardOutput ($OutBase + '.out.txt') -RedirectStandardError ($OutBase + '.err.txt')
    $null = $p.Handle   # PS 5.1: without the handle taken now, ExitCode is empty once the process has ended (3 Dec)
    return $p
}

function Read-EffigiMap {
    # a ddrescue map file -> @{ Ok; Pos; Status; Pass; Blocks = @( @(pos, size, char) ) }
    param([string]$File)
    $r = @{ Ok = $false; Blocks = @() }
    if (-not (Test-Path -LiteralPath $File)) { return $r }
    $lines = @(Get-Content -LiteralPath $File | Where-Object { $_ -and $_ -notmatch '^\s*#' })
    if (-not $lines.Count) { return $r }
    $bl = New-Object System.Collections.Generic.List[object]
    for ($i = 1; $i -lt $lines.Count; $i++) {
        $f = -split $lines[$i]
        if ($f.Count -ge 3) { $bl.Add(@([Convert]::ToInt64($f[0], 16), [Convert]::ToInt64($f[1], 16), [string]$f[2])) }
    }
    $r.Blocks = $bl.ToArray(); $r.Ok = $true
    return $r
}

function Get-EffigiProgress {
    # how much of the domain is copied, bad or still to do, from the map (and per area). @{ Domain; Rescued; Bad; Todo;
    # Pct; Areas = @(@{ Name; Domain; Rescued; Bad; Todo }) }. '-' bad sector, '/' '*' failed block not yet split,
    # '?' not tried; outside the map = not tried.
    param([string]$Map, [string]$DomainFile, $Areas)
    $dom = @((Read-EffigiMap $DomainFile).Blocks | Where-Object { $_[2] -eq '+' })
    $mp = @((Read-EffigiMap $Map).Blocks)
    $sum = @{ Domain = [long]0; Rescued = [long]0; Bad = [long]0; Todo = [long]0; Pct = 0; Areas = @() }
    $countIn = {
        param([long]$A, [long]$B)
        $c = @{ Domain = [long]0; Rescued = [long]0; Bad = [long]0 }
        foreach ($d in $dom) {
            $da = [math]::Max($A, $d[0]); $db = [math]::Min($B, $d[0] + $d[1]); if ($db -le $da) { continue }
            $c.Domain += ($db - $da)
            foreach ($m in $mp) {
                $ma = [math]::Max($da, $m[0]); $mb = [math]::Min($db, $m[0] + $m[1]); if ($mb -le $ma) { continue }
                if ($m[2] -eq '+') { $c.Rescued += ($mb - $ma) } elseif ($m[2] -eq '-' -or $m[2] -eq '/' -or $m[2] -eq '*') { $c.Bad += ($mb - $ma) }
            }
        }
        return $c
    }
    foreach ($a in @($Areas)) {
        $c = & $countIn ([long]$a.InPos) ([long]$a.InPos + [long]$a.Size)
        $sum.Areas += @{ Name = $a.Name; Domain = $c.Domain; Rescued = $c.Rescued; Bad = $c.Bad; Todo = ($c.Domain - $c.Rescued - $c.Bad) }
        $sum.Domain += $c.Domain; $sum.Rescued += $c.Rescued; $sum.Bad += $c.Bad
    }
    $sum.Todo = $sum.Domain - $sum.Rescued - $sum.Bad
    if ($sum.Domain -gt 0) { $sum.Pct = [int][math]::Floor(100.0 * ($sum.Rescued + $sum.Bad) / $sum.Domain) }
    return $sum
}

function Get-EffigiBadRuns {
    # the unreadable blocks of the map inside the domain: @( @(pos, end) ), old-disk positions
    param([string]$Map, [string]$DomainFile)
    $dom = @((Read-EffigiMap $DomainFile).Blocks | Where-Object { $_[2] -eq '+' })
    $out = New-Object System.Collections.Generic.List[object]
    foreach ($m in @((Read-EffigiMap $Map).Blocks)) {
        if ($m[2] -ne '-' -and $m[2] -ne '/' -and $m[2] -ne '*') { continue }
        foreach ($d in $dom) {
            $a = [math]::Max($m[0], $d[0]); $b = [math]::Min($m[0] + $m[1], $d[0] + $d[1])
            if ($b -gt $a) { $out.Add(@([long]$a, [long]$b)) }
        }
    }
    return $out.ToArray()
}

# ---------------------------------------------------------------------------
# After the copy
# ---------------------------------------------------------------------------

function Invoke-EfSgdisk($Tools, [string[]]$Opts, $Disk, [string]$WorkDir) {
    # sgdisk64 reads any "C:\..." argument as disk C: (and exits 0). An image goes as a \\?\ path, which it opens as it
    # is from any folder (checked 4 Dec with sgdisk -v / -p), so an image on another drive than the copy folder (an
    # image file on E:, the copy folder on the stick) works too.
    $arg = $Disk.Target
    if ($Disk.IsImage) { $arg = '\\?\' + [IO.Path]::GetFullPath([string]$Disk.Target) }
    return (Invoke-EfNative $Tools.Sgdisk ($Opts + @($arg)) $WorkDir)
}

function Get-EffigiBadFiles {
    # 528A: the files on the COPY that sit on areas the old disk could not give, per NTFS partition, with ntfscluster
    # (read only). @{ Lines; Count; Note }
    param($Old, $New, $Plan, $Tools, [string]$Map, [string]$Folder)
    $r = @{ Lines = @(); Count = 0; Note = '' }
    $bad = @(Get-EffigiBadRuns -Map $Map -DomainFile $Plan.DomainFile)
    if (-not $bad.Count) { $r.Note = 'Every byte that was to be copied was read.'; return $r }
    if (-not $Tools.NtfsCluster) { $r.Note = 'ntfscluster.exe is missing from the stick, so damaged files cannot be listed.'; return $r }
    $ss = [long]$Old.SectorSize
    $lines = New-Object System.Collections.Generic.List[string]
    $parts = @($Plan.Areas | Where-Object { $_.Kind -eq 'part' })
    # 1455A: an every-byte copy is one area; its partitions sit where they were on the From disk
    if ($Plan.EveryByte) { $parts = @(foreach ($q in @($Old.Partitions)) { [pscustomobject]@{ Name = (Get-EfPartLabel $q); PartIndex = $q.Index; InPos = [long]$q.Offset; Size = [long]$q.Size; OutPos = [long]$q.Offset } }) }
    foreach ($a in $parts) {
        $p = @($Old.Partitions | Where-Object { $_.Index -eq $a.PartIndex })[0]
        $mine = @($bad | Where-Object { $_[1] -gt $a.InPos -and $_[0] -lt ($a.InPos + $a.Size) })
        if (-not $mine.Count) { continue }
        $lost = [long]0; foreach ($b in $mine) { $lost += ($b[1] - $b[0]) }
        $lines.Add($a.Name + ': ' + (Format-EfSize $lost) + ' could not be read.')
        if (-not $p.IsNtfs) { $lines.Add('    not NTFS: the damaged files cannot be named.'); continue }
        $np = $New.Partitions | Where-Object { [long]$_.Offset -eq [long]$a.OutPos } | Select-Object -First 1
        if (-not $np) { $lines.Add('    the partition was not found on the copy.'); continue }
        $dev = Get-EfPartitionDevice $New $np $Folder $Tools -ForNew
        try {
            $files = New-Object System.Collections.Generic.List[string]
            # @( ): with ONE bad run a bare ( pipeline ) gives the run itself and foreach would walk its two numbers
            foreach ($b in @($mine | Select-Object -First 200)) {
                # [double]: an exact long / long stays a long in PowerShell, and [math]::Ceiling(long) throws
                $s0 = [long][math]::Floor([double]([math]::Max([long]$b[0], [long]$a.InPos) - [long]$a.InPos) / $ss)
                $s1 = [long][math]::Ceiling([double]([math]::Min([long]$b[1], [long]$a.InPos + [long]$a.Size) - [long]$a.InPos) / $ss) - 1
                $x = Invoke-EfNative $Tools.NtfsCluster @('-f', '-s', ([string]$s0 + '-' + [string]$s1), $dev)
                foreach ($l in $x.Out) { if ($l -match '^Inode\s+\d+\s+(.+)$') { $f = $Matches[1].Trim(); if (-not $files.Contains($f)) { $files.Add($f) } } }
            }
            if ($mine.Count -gt 200) { $lines.Add('    (only the first 200 unreadable areas were looked up)') }
            if ($files.Count) { foreach ($f in $files) { $lines.Add('    ' + $f) } } else { $lines.Add('    no file is stored there (free space or system data).') }
            $r.Count += $files.Count
        } finally { if ($New.IsImage -and (Test-Path -LiteralPath $dev)) { Remove-Item -LiteralPath $dev -Force } }
    }
    $r.Lines = $lines.ToArray()
    return $r
}

function Get-EfFreeLetter {
    $used = @([IO.DriveInfo]::GetDrives() | ForEach-Object { $_.Name.Substring(0, 1).ToUpper() })
    foreach ($c in [char[]]'STUVWRQPONMLKJIHG') { if ($used -notcontains [string]$c) { return [string]$c } }
    return ''
}

function Invoke-EfDiskpart([string[]]$Lines, [string]$Folder) {
    $f = Join-Path $Folder ('diskpart-' + (Get-Date -Format 'HHmmssfff') + '.txt')
    [IO.File]::WriteAllLines($f, $Lines, (New-Object Text.ASCIIEncoding))
    $exe = Join-Path $env:SystemRoot 'System32\diskpart.exe'
    return (Invoke-EfNative $exe @('/s', $f))
}

function Invoke-EffigiAfter {
    # everything after the copy, on the NEW disk only. -Steps limits it (tests). Returns @( @{ Step; Ok; Message } ).
    # A step that fails stops the ones that need it (no grow without a disk online).
    param($Old, $New, $Plan, $Tools, [string]$Folder, [string]$Map, [scriptblock]$Log = { param($s) }, [switch]$Filled)
    $res = New-Object System.Collections.Generic.List[object]
    # $m is the plain result the user reads; $detail (command, exit code ...) goes only to the log
    $add = { param($s, $ok, $m, $detail = '') $res.Add(@{ Step = $s; Ok = [bool]$ok; Message = $m }); & $Log ($s + ': ' + $(if ($ok) { 'OK' } else { 'FAILED' }) + ' - ' + $m + $(if ($detail) { ' [' + $detail + ']' } else { '' })) }
    $why = Test-EffigiStillSame $New
    if ($why) { & $add 'Check new disk' $false $why; return $res.ToArray() }

    # 1470A: an every-byte copy is never changed afterwards: no new disk ID, no sgdisk -e, nothing moved or grown, no
    # start files. A disk stays offline (hidden from Windows), so Windows does not write to it either; TestDisk reads it
    # as it is. Only reading steps: the unread areas (unreadable-areas.txt) and the damaged-files list.
    if ($Plan.EveryByte) {
        & $add 'Copy kept exactly' $true 'every byte as it was read from the From disk; nothing was changed on the copy afterwards'
        if (-not $New.IsImageTarget -and -not $New.IsImage) { & $add 'Disk kept hidden from Windows' $true 'it stays offline, so Windows does not write to it; TestDisk reads it as it is' }
        $ur = @(Get-EffigiUnreadRuns -Map $Map -DomainFile $Plan.DomainFile)
        $ub = [long]0; foreach ($r in $ur) { $ub += ([long]$r[1] - [long]$r[0]) }
        if ($ur.Count) {
            $ul = @('Areas of the From disk that could not be read (byte positions, start to end). ' + $(if ($Filled) { 'On the copy they hold zeros (Effigi filled them, so no old data is left there).' } else { 'They were not written on the copy: there it holds what was there before (zeros in a new image file).' }))
            foreach ($r in $ur) { $ul += ('{0} to {1} ({2})' -f $r[0], $r[1], (Format-EfSize ([long]$r[1] - [long]$r[0]))) }
            [IO.File]::WriteAllLines((Join-Path $Folder 'unreadable-areas.txt'), [string[]]$ul, (New-Object Text.ASCIIEncoding))
            & $add 'Unread areas' $true ((Format-EfSize $ub) + ' in ' + $ur.Count + $(if ($ur.Count -eq 1) { ' area' } else { ' areas' }) + ' (list in unreadable-areas.txt)')
        } else { & $add 'Unread areas' $true 'none: every byte of the From disk was read' }
        if ($New.IsImageTarget -and $New.IsImage -and $ur.Count) {
            [IO.File]::WriteAllLines((Join-Path $Folder 'unreadable-files.txt'), [string[]]@('Some areas could not be read. Inside a .img file the damaged files cannot be named; write the image to a disk (or make a VHDX image) to list them.'), (New-Object Text.ASCIIEncoding))
            & $add 'Damaged files' $true 'not listed for a .img file (list in unreadable-files.txt says why)'
            return $res.ToArray()
        }
    } elseif ($New.IsImageTarget) {
    # 1354A: an image stays the From disk exactly (its own disk IDs, nothing grown, no start files): only the table
    # check and the damaged-files list. The other steps run when the image is written to a disk.
        if ($Old.Style -eq 'GPT') {
            $x = Invoke-EfSgdisk $Tools @('-v') $New $Folder
            $vOk = ($x.Text -match 'No problems found')
            & $add 'Partition table check' $vOk $(if ($vOk) { 'no problems found' } else { 'problems found (open the log for details)' }) ('sgdisk -v: ' + (($x.Out | Where-Object { $_ -match '\S' } | Select-Object -First 3) -join ' / '))
        }
        & $add 'Image file' $true 'an exact copy of the From disk (disk IDs not changed)'
        if ($New.IsImage -and @(Get-EffigiBadRuns -Map $Map -DomainFile $Plan.DomainFile).Count) {
            [IO.File]::WriteAllLines((Join-Path $Folder 'unreadable-files.txt'), [string[]]@('Some areas could not be read. Inside a .img file the damaged files cannot be named; write the image to a disk (or make a VHDX image) to list them.'), (New-Object Text.ASCIIEncoding))
            & $add 'Damaged files' $true 'not listed for a .img file (list in unreadable-files.txt says why)'
            return $res.ToArray()
        }
    } else {

    # 1. the copy's own identity (Windows takes a disk with the old disk's GUID offline: "Collision", test 1)
    $idOk = $false
    if ($Old.Style -eq 'GPT') {
        $x = Invoke-EfSgdisk $Tools @('-G', '-e') $New $Folder
        $idOk = ($x.Code -eq 0)
        & $add 'New disk ID' $idOk $(if ($idOk) { 'done' } else { 'failed (open the log for details)' }) ('sgdisk -G -e: exit ' + $x.Code)
        if ($idOk -and $Plan.RecoveryMove) {
            $m = $Plan.RecoveryMove; $ss = [long]$Old.SectorSize
            $s0 = [long]($m.To / $ss); $s1 = [long](($m.To + $m.Size) / $ss) - 1
            $o = @('-d', [string]$m.Index, '-n', ([string]$m.Index + ':' + $s0 + ':' + $s1), '-t', ([string]$m.Index + ':' + $m.TypeGuid))
            if ($m.Name) { $o += @('-c', ([string]$m.Index + ':' + $m.Name)) }
            if ($m.Attributes -and $m.Attributes -ne '0000000000000000') { $o += @('-A', ([string]$m.Index + ':=:' + $m.Attributes)) }
            $x = Invoke-EfSgdisk $Tools $o $New $Folder
            & $add 'Recovery partition moved to the end of the disk' ($x.Code -eq 0) $(if ($x.Code -eq 0) { 'done' } else { 'failed (open the log for details)' }) ('entry ' + $m.Index + ' now at sector ' + $s0 + ' (sgdisk exit ' + $x.Code + ')')
            if ($x.Code -ne 0) { $idOk = $false }
        }
        $x = Invoke-EfSgdisk $Tools @('-v') $New $Folder
        $vOk = ($x.Text -match 'No problems found')
        & $add 'Partition table check' $vOk $(if ($vOk) { 'no problems found' } else { 'problems found (open the log for details)' }) ('sgdisk -v: ' + (($x.Out | Where-Object { $_ -match '\S' } | Select-Object -First 3) -join ' / '))
        if (-not $vOk) { $idOk = $false }
    } elseif ($Old.Style -eq 'MBR') {
        $rng = New-Object Security.Cryptography.RNGCryptoServiceProvider; $sig = New-Object byte[] 4
        do { $rng.GetBytes($sig) } while ([BitConverter]::ToUInt32($sig, 0) -eq 0 -or [BitConverter]::ToUInt32($sig, 0) -eq [uint32]$Old.Signature)
        try { Write-EfBytes $New.Target 440 $sig ([int]$New.SectorSize); $idOk = $true; & $add 'New disk ID' $true 'done' ('MBR signature ' + ([BitConverter]::ToUInt32($sig, 0)).ToString('X8')) }
        catch { & $add 'New disk ID' $false 'failed (open the log for details)' $_.Exception.Message }
    } else { $idOk = $true; & $add 'New disk identity' $true 'no partition table: nothing to change' }

    # 2. Windows sees the copy as it now is: online and writable
    $online = $false
    if ($New.IsImage) { & $add 'Disk switched on' $true 'skipped (image file)' }
    elseif ($idOk) {
        try {
            [void](Invoke-EfDiskpart @('rescan') $Folder); Update-HostStorageCache -ErrorAction SilentlyContinue; Start-Sleep -Seconds 3
            $g = Get-Disk -Number $New.Number
            if ($g.IsOffline) { Set-Disk -Number $New.Number -IsOffline $false; $g = Get-Disk -Number $New.Number }
            if ($g.IsReadOnly) { Set-Disk -Number $New.Number -IsReadOnly $false; $g = Get-Disk -Number $New.Number }
            $online = (-not $g.IsOffline -and -not $g.IsReadOnly)
            & $add 'Disk switched on' $online $(if ($online) { 'done' } else { 'failed (open the log for details)' }) ('offline ' + $g.IsOffline + ', read-only ' + $g.IsReadOnly + $(if ($g.OfflineReason) { ', reason ' + $g.OfflineReason } else { '' }))
        } catch { & $add 'Disk switched on' $false 'failed (open the log for details)' $_.Exception.Message }
    }

    # 3. C: grows into the new space (Resize-Partition to its supported maximum)
    if ($New.IsImage) { & $add 'Windows partition made bigger' $true 'skipped (image file)' }
    elseif ($online -and $Plan.Windows) {
        try {
            $wp = @(Get-Partition -DiskNumber $New.Number | Where-Object { [long]$_.Offset -eq [long]$Plan.Windows.Offset })[0]
            $sup = Get-PartitionSupportedSize -DiskNumber $New.Number -PartitionNumber $wp.PartitionNumber
            if ([long]$sup.SizeMax -gt [long]$wp.Size + 1MB) {
                Resize-Partition -DiskNumber $New.Number -PartitionNumber $wp.PartitionNumber -Size $sup.SizeMax -ErrorAction Stop
                $after = (Get-Partition -DiskNumber $New.Number -PartitionNumber $wp.PartitionNumber).Size
                & $add 'Windows partition made bigger' ([long]$after -gt [long]$wp.Size) ((Format-EfSize $wp.Size) + ' to ' + (Format-EfSize $after))
            } else { & $add 'Windows partition made bigger' $true 'not needed (no room to grow)' }
        } catch { & $add 'Windows partition made bigger' $false 'failed (open the log for details)' $_.Exception.Message }
    } elseif ($Plan.Windows) { & $add 'Windows partition made bigger' $false 'not done: the disk is not switched on' }

    # 4. 518A: bcdboot onto the copy's EFI partition when the copy holds a Windows
    if ($New.IsImage) { & $add 'Start files written' $true 'skipped (image file)' }
    elseif ($online -and $Plan.Windows) { Invoke-EfBcdboot -Old $Old -New $New -Plan $Plan -Folder $Folder -Add $add }
    elseif ($Plan.Windows) { & $add 'Start files written' $false 'not done: the disk is not switched on' }   # VM test 4 Dec: was left out
    }   # end of the disk-only steps

    # 5. 528A: the files hit by unreadable areas
    try {
        $bf = Get-EffigiBadFiles -Old $Old -New (Get-EfFreshNew $New) -Plan $Plan -Tools $Tools -Map $Map -Folder $Folder
        $txt = @($bf.Note) + @($bf.Lines)
        [IO.File]::WriteAllLines((Join-Path $Folder 'unreadable-files.txt'), [string[]]@($txt | Where-Object { $_ }), (New-Object Text.ASCIIEncoding))
        & $add 'Damaged files' $true $(if ($bf.Note) { $bf.Note } elseif ([int]$bf.Count -eq 1) { '1 file (list in unreadable-files.txt)' } else { [string]$bf.Count + ' files (list in unreadable-files.txt)' })
    } catch { & $add 'Damaged files' $false 'could not be listed (open the log for details)' $_.Exception.Message }
    return $res.ToArray()
}

function Get-EfFreshNew($New) {
    # the new disk read again (its table is the copied one now)
    $h = @{}; foreach ($p in $New.PSObject.Properties) { $h[$p.Name] = $p.Value }
    $h.Partitions = @(); $h.Style = 'RAW'
    if (-not $New.IsImage) { try { $g = Get-Disk -Number $New.Number; $h.IsOffline = [bool]$g.IsOffline } catch { } }
    return (New-EfDisk $h)
}

function Move-EfOldBcd {
    # the boot list (BCD and its BCD.LOG* files) on the copy's system partition moved to <copy folder>\bcd-old, so
    # bcdboot makes a new one (Erlend A, 4 Dec). Copied first, removed only after the copy. Returns a note for the log.
    param([string]$SystemRoot, [string]$Firmware, [string]$Folder)
    $rel = $(if ($Firmware -eq 'UEFI') { 'EFI\Microsoft\Boot' } else { 'Boot' })
    $dir = Join-Path $SystemRoot $rel
    try {
        $files = @(Get-ChildItem -LiteralPath $dir -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq 'BCD' -or $_.Name -like 'BCD.LOG*' })
        if (-not $files.Count) { return ('no old boot list in ' + $dir) }
        $to = Join-Path $Folder 'bcd-old'
        New-Item -ItemType Directory -Force -Path $to | Out-Null
        foreach ($f in $files) { Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $to $f.Name) -Force }
        foreach ($f in $files) { Remove-Item -LiteralPath $f.FullName -Force }
        return ('old boot list (' + (@($files | ForEach-Object { $_.Name }) -join ', ') + ') moved to ' + $to)
    } catch { return ('the old boot list could not be moved: ' + $_.Exception.Message) }
}

function Restore-EfOldBcd {
    # 2436: bcdboot did not work: the old boot list (BCD and its logs) goes back from <copy folder>\bcd-old, so the copy
    # keeps the boot list it had. Returns a note for the log.
    param([string]$SystemRoot, [string]$Firmware, [string]$Folder)
    $rel = $(if ($Firmware -eq 'UEFI') { 'EFI\Microsoft\Boot' } else { 'Boot' })
    $dir = Join-Path $SystemRoot $rel
    $from = Join-Path $Folder 'bcd-old'
    try {
        $files = @(Get-ChildItem -LiteralPath $from -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq 'BCD' -or $_.Name -like 'BCD.LOG*' })
        if (-not $files.Count) { return ('no old boot list in ' + $from + ' to put back') }
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        foreach ($f in $files) {
            $t = Join-Path $dir $f.Name
            if (Test-Path -LiteralPath $t) { (Get-Item -LiteralPath $t -Force).Attributes = 'Normal' }
            Copy-Item -LiteralPath $f.FullName -Destination $t -Force
        }
        return ('bcdboot failed, so the old boot list (' + (@($files | ForEach-Object { $_.Name }) -join ', ') + ') was put back in ' + $dir)
    } catch { return ('bcdboot failed and the old boot list could not be put back: ' + $_.Exception.Message + ' (it is saved in ' + $from + ')') }
}

function Invoke-EfBcdboot {
    param($Old, $New, $Plan, [string]$Folder, [scriptblock]$Add)
    $wl = ''; $sl = ''; $added = @(); $mv = ''; $fw = ''
    try {
        $parts = @(Get-Partition -DiskNumber $New.Number)
        $wp = @($parts | Where-Object { [long]$_.Offset -eq [long]$Plan.Windows.Offset })[0]
        if ($Old.Style -eq 'GPT') { $sp = @($parts | Where-Object { ([string]$_.GptType).Trim('{}').ToUpper() -eq $script:EfGptEfi })[0] }
        else { $sp = @($parts | Where-Object { $_.IsActive })[0]; if (-not $sp) { $sp = $wp } }
        if (-not $wp -or -not $sp) { & $Add 'Start files written' $false 'Windows or system partition not found on the copy'; return }
        foreach ($pair in @(@($wp, 'W'), @($sp, 'S'))) {
            $p = $pair[0]
            if ($p.DriveLetter -and [int][char]$p.DriveLetter -ne 0) { $l = [string]$p.DriveLetter }
            else {
                $l = Get-EfFreeLetter; if (-not $l) { throw 'no free drive letter' }
                $x = Invoke-EfDiskpart @(('select disk ' + $New.Number), ('select partition ' + $p.PartitionNumber), ('assign letter=' + $l)) $Folder
                if ($x.Code -ne 0) { throw ('diskpart could not give partition ' + $p.PartitionNumber + ' a letter') }
                $added += @{ Part = $p.PartitionNumber; Letter = $l }
            }
            if ($pair[1] -eq 'W') { $wl = $l } else { $sl = $l }
            if ($p.PartitionNumber -eq $wp.PartitionNumber -and $pair[1] -eq 'S') { $sl = $wl }
        }
        if (-not (Test-Path -LiteralPath ($wl + ':\Windows\System32\config\SYSTEM'))) { & $Add 'Start files written' $true 'no Windows on the copy: nothing to do'; return }
        $fw = 'UEFI'; if ($Old.Style -ne 'GPT') { $fw = 'BIOS' }
        # the copied boot list points at the OLD disk's partitions (new IDs after sgdisk -G): bcdboot keeps every entry
        # it finds, so the copy got a second "Windows 11" that fails with 0xc000000e (VM test 4 Dec). The old list is
        # moved to the copy folder first, and /c makes bcdboot carry nothing over: a fresh list with only the copy.
        $exe = Join-Path $env:SystemRoot 'System32\bcdboot.exe'
        if (-not (Test-Path -LiteralPath $exe)) {
            & $Add 'Start files written' $false 'skipped: this live system does not include Windows bcdboot.exe (the copy''s old boot list was left untouched)' ('bcdboot.exe not found at ' + $exe)
            return
        }
        $mv = Move-EfOldBcd -SystemRoot ($sl + ':\') -Firmware $fw -Folder $Folder
        $x = Invoke-EfNative $exe @(($wl + ':\Windows'), '/s', ($sl + ':'), '/f', $fw, '/c')
        $back = ''
        # 2436: bcdboot failed: the copy must not be left with no boot list, so the old one goes back
        if ($x.Code -ne 0) { $back = '; ' + (Restore-EfOldBcd -SystemRoot ($sl + ':\') -Firmware $fw -Folder $Folder) }
        $failTxt = $(if ($back -like '*was put back in*') { 'failed (the copy''s old boot list was put back; open the log for details)' } else { 'failed (open the log for details)' })
        & $Add 'Start files written' ($x.Code -eq 0) $(if ($x.Code -eq 0) { 'done' } else { $failTxt }) ($mv + '; bcdboot ' + $wl + ':\Windows /s ' + $sl + ': /f ' + $fw + ' /c: exit ' + $x.Code + ' ' + (($x.Out | Select-Object -Last 1) -join '') + $back)
    } catch {
        $back = ''
        if ($mv -and $mv -like 'old boot list*' -and $sl) { $back = ' ' + (Restore-EfOldBcd -SystemRoot ($sl + ':\') -Firmware $fw -Folder $Folder) }
        & $Add 'Start files written' $false 'failed (open the log for details)' ($_.Exception.Message + $back)
    }
    finally {
        foreach ($a in $added) { [void](Invoke-EfDiskpart @(('select disk ' + $New.Number), ('select partition ' + $a.Part), ('remove letter=' + $a.Letter)) $Folder) }
    }
}

# ---------------------------------------------------------------------------
# Image files (questions 1350-1357, 4 Dec 2026)
#   1350B a VHDX made by Windows (virtdisk.dll: exactly the From disk's size and sector size), attached as a disk and
#         copied onto like any disk; 1357A also a raw .img, and image to image (convert). 1351B the path is
#         proposed (<volume>\Effigi images\<date> <model> <serial>.vhdx) and can be changed. 1352A FAT32 refused.
#         1353B the stick's volumes allowed. 1354A nothing changed inside an image. 1355A/1356A a Disk / Image file
#         switch on each column; the From side lists the images in \Effigi images\ on every volume.
#   Creating a VHDX needs no administrator; attaching and detaching do (the PE runs as one).
# ---------------------------------------------------------------------------

$script:EfImageDir = 'Effigi images'
$script:EfVhdxBlock = [long]33554432       # Windows' VHDX block (32 MiB): a block that is written takes room in full
$script:EfVdApi = $null

function Initialize-EfVirtDisk {
    # virtdisk.dll through reflection emit (no compiler in the PE; IanitorFakeCheck's way). Structures are filled
    # byte by byte in native memory: the x64 layouts are written next to each call.
    if ($script:EfVdApi) { return $script:EfVdApi }
    $have = [AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq 'IanitorEffigiVirtDisk' } | Select-Object -First 1
    if ($have) { $script:EfVdApi = $have.GetType('IanitorEffigiVirtDisk'); return $script:EfVdApi }
    $ab = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly((New-Object System.Reflection.AssemblyName 'IanitorEffigiVirtDisk'), [System.Reflection.Emit.AssemblyBuilderAccess]::Run)
    $tb = $ab.DefineDynamicModule('IanitorEffigiVirtDisk').DefineType('IanitorEffigiVirtDisk', 'Public, Class, Sealed')
    $dllCtor = [System.Runtime.InteropServices.DllImportAttribute].GetConstructor([Type[]]@([string]))
    $fSle = [System.Runtime.InteropServices.DllImportAttribute].GetField('SetLastError')
    $fCs = [System.Runtime.InteropServices.DllImportAttribute].GetField('CharSet')
    $fEp = [System.Runtime.InteropServices.DllImportAttribute].GetField('EntryPoint')
    $ipr = [IntPtr].MakeByRefType(); $u32r = [uint32].MakeByRefType(); $sfh = [Microsoft.Win32.SafeHandles.SafeFileHandle]
    # name, return, parameters, dll, index (1-based) of an out parameter or 0
    $defs = @(
        @('CreateVirtualDisk', [uint32], [Type[]]@([IntPtr], [string], [uint32], [IntPtr], [uint32], [uint32], [IntPtr], [IntPtr], $ipr), 'virtdisk.dll', 9),
        @('OpenVirtualDisk', [uint32], [Type[]]@([IntPtr], [string], [uint32], [uint32], [IntPtr], $ipr), 'virtdisk.dll', 6),
        @('AttachVirtualDisk', [uint32], [Type[]]@([IntPtr], [IntPtr], [uint32], [uint32], [IntPtr], [IntPtr]), 'virtdisk.dll', 0),
        @('DetachVirtualDisk', [uint32], [Type[]]@([IntPtr], [uint32], [uint32]), 'virtdisk.dll', 0),
        @('GetVirtualDiskPhysicalPath', [uint32], [Type[]]@([IntPtr], $u32r, [IntPtr]), 'virtdisk.dll', 0),
        @('GetVirtualDiskInformation', [uint32], [Type[]]@([IntPtr], $u32r, [IntPtr], [IntPtr]), 'virtdisk.dll', 0),
        @('CloseHandle', [bool], [Type[]]@([IntPtr]), 'kernel32.dll', 0),
        @('DeviceIoControl', [bool], [Type[]]@($sfh, [uint32], [IntPtr], [uint32], [IntPtr], [uint32], $u32r, [IntPtr]), 'kernel32.dll', 7))
    foreach ($d in $defs) {
        $m = $tb.DefineMethod($d[0], [System.Reflection.MethodAttributes]'Public, Static, PinvokeImpl', $d[1], $d[2])
        $cab = New-Object System.Reflection.Emit.CustomAttributeBuilder($dllCtor, [object[]]@($d[3]),
            [System.Reflection.FieldInfo[]]@($fSle, $fCs, $fEp), [object[]]@($true, [System.Runtime.InteropServices.CharSet]::Unicode, $d[0]))
        $m.SetCustomAttribute($cab)
        if ($d[4] -gt 0) { [void]$m.DefineParameter([int]$d[4], [System.Reflection.ParameterAttributes]::Out, 'o') }
    }
    $script:EfVdApi = $tb.CreateType()
    return $script:EfVdApi
}

function New-EfZeroMem([int]$Bytes) {
    $p = [Runtime.InteropServices.Marshal]::AllocHGlobal($Bytes)
    for ($i = 0; $i -lt $Bytes; $i++) { [Runtime.InteropServices.Marshal]::WriteByte($p, $i, 0) }
    return $p
}

function New-EfStorageType([string]$Format) {
    # VIRTUAL_STORAGE_TYPE { ULONG DeviceId; GUID VendorId } (20 bytes). '' = let Windows tell VHD from VHDX
    $p = New-EfZeroMem 20
    if ($Format) {
        [Runtime.InteropServices.Marshal]::WriteInt32($p, 0, $(if ($Format -eq 'vhd') { 2 } else { 3 }))
        $g = ([Guid]'EC984AEC-A0F9-47E9-901F-71415A66345B').ToByteArray()   # VIRTUAL_STORAGE_TYPE_VENDOR_MICROSOFT
        for ($i = 0; $i -lt 16; $i++) { [Runtime.InteropServices.Marshal]::WriteByte($p, 4 + $i, $g[$i]) }
    }
    return $p
}

function Get-EfVdError([uint32]$Code) {
    try { return ((New-Object System.ComponentModel.Win32Exception([int]$Code)).Message + ' (' + $Code + ')') } catch { return ('error ' + $Code) }
}

function Open-EfVirtualDisk([string]$Path, [switch]$InfoOnly, [switch]$ReadOnly) {
    # OpenVirtualDisk, version 2 parameters { Version=2; BOOL GetInfoOnly; BOOL ReadOnly; GUID } -> @{ Ok; Handle; Message }
    $api = Initialize-EfVirtDisk
    $vst = New-EfStorageType ''; $par = New-EfZeroMem 32
    try {
        [Runtime.InteropServices.Marshal]::WriteInt32($par, 0, 2)
        [Runtime.InteropServices.Marshal]::WriteInt32($par, 4, $(if ($InfoOnly) { 1 } else { 0 }))
        [Runtime.InteropServices.Marshal]::WriteInt32($par, 8, $(if ($ReadOnly) { 1 } else { 0 }))
        $h = [IntPtr]::Zero
        $r = $api::OpenVirtualDisk($vst, $Path, 0, 0, $par, [ref]$h)
        if ($r -ne 0) { return @{ Ok = $false; Handle = [IntPtr]::Zero; Message = (Get-EfVdError $r) } }
        return @{ Ok = $true; Handle = $h; Message = '' }
    } finally { [Runtime.InteropServices.Marshal]::FreeHGlobal($vst); [Runtime.InteropServices.Marshal]::FreeHGlobal($par) }
}

function New-EffigiVhdx {
    # a growing VHDX of EXACTLY -Size bytes and -SectorSize logical sectors (CreateVirtualDisk, version 2 parameters:
    # Version @0; UniqueId @8; MaximumSize @24; BlockSizeInBytes @32; SectorSizeInBytes @36; PhysicalSectorSize @40).
    # No administrator needed. @{ Ok; Message }
    param([Parameter(Mandatory = $true)][string]$Path, [Parameter(Mandatory = $true)][long]$Size, [int]$SectorSize = 512)
    $api = Initialize-EfVirtDisk
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $vst = New-EfStorageType 'vhdx'; $par = New-EfZeroMem 256
    try {
        [Runtime.InteropServices.Marshal]::WriteInt32($par, 0, 2)
        [Runtime.InteropServices.Marshal]::WriteInt64($par, 24, $Size)
        [Runtime.InteropServices.Marshal]::WriteInt32($par, 36, $SectorSize)
        $h = [IntPtr]::Zero
        $r = $api::CreateVirtualDisk($vst, $Path, 0, [IntPtr]::Zero, 0, 0, $par, [IntPtr]::Zero, [ref]$h)
        if ($r -ne 0) { return @{ Ok = $false; Message = ('Windows could not make the image file ' + $Path + ': ' + (Get-EfVdError $r)) } }
        [void]$api::CloseHandle($h)
        return @{ Ok = $true; Message = ('made ' + $Path + ', ' + $Size + ' bytes, ' + $SectorSize + '-byte sectors') }
    } finally { [Runtime.InteropServices.Marshal]::FreeHGlobal($vst); [Runtime.InteropServices.Marshal]::FreeHGlobal($par) }
}

function Get-EfImageFormat([string]$Path) {
    # the format by the file name: vhdx | vhd | img | qcow2 | vmdk | vdi, '' = not an image (1360A)
    # 1366A: .raw, .dd, .bin and .iso are raw images under other endings: read as img (sources only; a result
    # keeps one of the six endings, Test-EffigiImageTarget)
    $e = ''; try { $e = [IO.Path]::GetExtension($Path).TrimStart('.').ToLowerInvariant() } catch { }
    if ($e -eq 'hds') { return 'hdd' }   # the data file inside a Parallels bundle
    if ($script:EfFormats -contains $e) { return $e }
    if ($script:EfExtra -contains $e) { return $e }
    if ($script:EfRawAlso -contains $e) { return 'img' }
    if ($script:EfEwf -contains $e) { return $e }   # the first file of an E01 (.E02 and later are its other parts)
    if ($script:EfPacked -contains $e) { return $e }   # .img.gz, .img.xz, .img.zst (the bytes decide, Get-EfSourceFormat)
    if ($e -eq 'mrimgx') { return $e }   # 2544A: Macrium Reflect X (the bytes decide); .mrbakx (files) is refused by Get-EffigiImageInfo
    if ($e -eq 'mrbakx') { return $e }
    if ($e -eq 'clonezilla') { return $e }   # 2550A: a Clonezilla image folder Effigi makes is named name.clonezilla
    return ''
}

function Get-EfFormatText([string]$Format) {
    # what each format opens in, for its button and its card (1360)
    return @{ vhdx = 'VHDX: Windows and Hyper-V'; vhd = 'VHD: old Hyper-V, Azure'; img = '.img: raw, for Linux tools'
              qcow2 = 'qcow2: QEMU, KVM, Proxmox'; vmdk = 'vmdk: VMware'; vdi = 'vdi: VirtualBox'
              e01 = 'E01: evidence file (EnCase, FTK, Autopsy)'; ex01 = 'Ex01: EnCase 7 (experimental)'
              hdd = 'Parallels .hdd'; dmg = 'dmg: Apple disk image (experimental support)'; qed = 'QED: old QEMU (experimental support)'
              qcow = 'qcow v1: old QEMU (experimental support)'; bochs = 'bochs: Bochs emulator (experimental support)'
              mrimgx = 'Macrium Reflect X image (experimental support)'; mrbakx = 'Macrium File and Folder backup'
              cloop = 'cloop: compressed Linux image (experimental support)'; clonezilla = 'Clonezilla image folder (experimental support)'
              gz = 'gzip: compressed raw image (.img.gz)'; xz = 'xz: compressed raw image (.img.xz)'; zst = 'zstd: compressed raw image (.img.zst)' }[$Format]
}

function Get-EfVariantText([string]$Variant, [string]$Format) {
    # 2537A: the button text of a result made in one special way, and the plain label of a result Effigi has not
    # tried on the program it is meant for. '' = this one is not labelled.
    if ($Variant -eq 'esxi') { return 'vmdk for ESXi (streamOptimized): not tried on ESXi' }
    if ($Variant -eq 'azure') { return 'VHD fixed for Azure: not tried on Azure' }
    if ($Format -eq 'hdd') { return 'Parallels .hdd: not tried in Parallels' }
    return ''
}

function Get-EfVariantFormat([string]$Variant) { if ($Variant -and $script:EfVariants.ContainsKey($Variant)) { return [string]$script:EfVariants[$Variant] }; return '' }

function Get-EfVmdkParts([string]$Path) {
    # a VMDK that is a small text file (a descriptor) names its data files: a split VMDK is a descriptor plus parts
    # (-s001.vmdk ..., or -flat.vmdk). @{ Descriptor; Parts = @(full paths); Missing = @(names not there) }
    $r = @{ Descriptor = $false; Parts = @(); Missing = @() }
    try {
        $fi = Get-Item -LiteralPath $Path; if ($fi.Length -gt 65536 -or $fi.Length -lt 20) { return $r }
        $t = [IO.File]::ReadAllText($Path, [Text.Encoding]::ASCII)
        if ($t -notmatch '^# Disk DescriptorFile') { return $r }
        $r.Descriptor = $true
        $dir = Split-Path -Parent $fi.FullName
        foreach ($m in [regex]::Matches($t, '(?m)^\s*(?:RW|RDONLY|NOACCESS)\s+\d+\s+\w+\s+"([^"]+)"')) {
            $n = $m.Groups[1].Value; $p = Join-Path $dir (Split-Path -Leaf $n)
            if (Test-Path -LiteralPath $p) { $r.Parts += $p } else { $r.Missing += (Split-Path -Leaf $n) }
        }
    } catch { }
    return $r
}

# ---------------------------------------------------------------------------
# qemu-img (1357A, 1359-1365): reading the formats Windows cannot open, converting, writing them to a disk
# ---------------------------------------------------------------------------

function Set-EffigiQemu([string]$Path) { $script:EfQemuPath = $Path }

function Get-EffigiQemu {
    # qemu-img.exe: the one set with Set-EffigiQemu, else the stick's (X:\Windows\Web\Ianitor\effigi\qemu). '' = none.
    foreach ($p in @($script:EfQemuPath, (Join-Path $PSScriptRoot 'effigi\qemu\qemu-img.exe'))) {
        if ($p -and (Test-Path -LiteralPath $p)) { return (Get-Item -LiteralPath $p).FullName }
    }
    return ''
}

$script:EfNoQemu = 'qemu-img is missing from this stick, so this kind of image cannot be used. Make the stick again with the Ianitor builder.'

function Get-EfQemuFormat([string]$Format) { return [string]$script:EfQemuNames[$Format] }

function Get-EfQemuRange([string]$Path, [string]$Format, [long]$Offset, [long]$Size) {
    # an --image-opts string for the bytes Offset .. Offset+Size of the disk inside an image file, or of a disk
    # (Format '' or img; a \\.\ path is a disk). A comma in a path is written twice (qemu's option syntax).
    $p = $Path -replace ',', ',,'
    $range = 'driver=raw,offset=' + $Offset + ',size=' + $Size
    if (-not $Format -or $Format -eq 'img') { return ($range + ',file.driver=' + $(if ($Path.StartsWith('\\.\')) { 'host_device' } else { 'file' }) + ',file.filename=' + $p) }
    return ($range + ',file.driver=' + (Get-EfQemuFormat $Format) + ',file.file.driver=file,file.file.filename=' + $p)
}

function Read-EfQemuBytes([string]$Path, [long]$Offset, [int]$Count) {
    # bytes of the disk inside an image file, read by qemu-img into a small temporary file
    $q = Get-EffigiQemu; if (-not $q) { throw $script:EfNoQemu }
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('effigi-read-' + [guid]::NewGuid().ToString('N') + '.bin')
    try {
        $r = Invoke-EfNative $q @('convert', '-q', '--image-opts', (Get-EfQemuRange $Path (Get-EfSourceFormat $Path) $Offset $Count), '-O', 'raw', $tmp)
        if ($r.Code -ne 0 -or -not (Test-Path -LiteralPath $tmp)) { throw ('qemu-img could not read ' + $Path + ': ' + $r.Text) }
        return ,([IO.File]::ReadAllBytes($tmp))
    } finally { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue } }
}

function Get-EfQemuJson([string[]]$Arguments) {
    # a qemu-img command with --output=json: the parsed answer, or a string (why not)
    $q = Get-EffigiQemu; if (-not $q) { return $script:EfNoQemu }
    $r = Invoke-EfNative $q $Arguments
    if ($r.Code -ne 0) { return ('qemu-img: ' + ((@($r.Out | Where-Object { $_ -match '\S' }) | Select-Object -Last 1) -replace '^.*?qemu-img(\.exe)?: ', '')) }
    try { return ($r.Text | ConvertFrom-Json) } catch { return ('qemu-img gave an answer Effigi cannot read.') }
}

function Get-EffigiConvertNeed {
    # 1363A: the room a converted file takes, in bytes. qcow2: qemu-img measure (exact). The others: the data in the
    # source (qemu-img map) plus a margin for the format's own tables. A .img: the data (sparse on NTFS); on a volume
    # that is not NTFS, the whole disk. @{ Bytes; Exact }
    param([Parameter(Mandatory = $true)][string]$Path, [Parameter(Mandatory = $true)][string]$Format, [string]$FileSystem = 'NTFS', [string]$Variant = '')
    $info = Get-EffigiImageInfo $Path
    $size = [long]$info.DiskSize
    if ($Format -eq 'img' -and $FileSystem -ne 'NTFS') { return @{ Bytes = $size; Exact = $true } }
    # a fixed VHD (Azure) and a Parallels .hdd hold the whole disk (they are not sparse): the disk, plus the footer or
    # the header and a whole-megabyte round-up (tested: 8 MiB became 8,389,120 and 9,437,184 bytes)
    if ($Variant -eq 'azure') { return @{ Bytes = [long]($size + 1MB); Exact = $true } }
    if ($Format -eq 'hdd') { return @{ Bytes = [long]([math]::Ceiling($size / 1MB) * 1MB + 2MB); Exact = $true } }
    $isCz = ($info.Format -eq 'clonezilla')   # a Clonezilla folder is rebuilt as a raw file first: the whole disk is the upper bound
    $sf = $(if ($isCz) { '' } else { Get-EfQemuFormat $info.Format })
    if ($Format -eq 'qcow2' -and -not $isCz) {
        $m = Get-EfQemuJson @('measure', '--output=json', '-f', $sf, '-O', 'qcow2', $Path)
        if ($m -isnot [string] -and $m.required) { return @{ Bytes = [long]$m.required; Exact = $true } }
    }
    $data = $size
    $map = $(if ($isCz) { 'no map' } else { Get-EfQemuJson @('map', '--output=json', '-f', $sf, $Path) })
    if ($map -isnot [string]) { $data = [long]0; foreach ($x in @($map)) { if ($x.data) { $data += [long]$x.length } } }
    if ($Format -eq 'img') { return @{ Bytes = [long]([math]::Min([double]$size, [double]$data + 1MB)); Exact = $true } }
    # vhdx and vdi keep whole blocks (32 MiB and 1 MiB), vmdk and vhd smaller ones: 1 % and 40 MiB cover the tables
    $need = [long]($data + [math]::Ceiling($data / 100) + 40MB)
    return @{ Bytes = [long]([math]::Min([double]$need, [double]$size + 48MB)); Exact = $false }
}

function Get-EffigiConvertArgs {
    # qemu-img convert, a whole image into another format (-p: percent on stdout; -r: TEST ONLY rate cap)
    # -Variant (2537A): 'esxi' = a VMDK made as streamOptimized (the kind an OVF/ESXi import takes); 'azure' = a VHD made
    # FIXED (Azure takes no dynamic VHD)
    param([string]$From, [string]$To, [string]$Rate = '', [string]$Variant = '')
    $a = @('convert', '-p', '-f', (Get-EfQemuFormat (Get-EfSourceFormat $From)), '-O', (Get-EfQemuFormat (Get-EfImageFormat $To)))
    # a VHD: exactly the disk's size (without force_size qemu-img rounds it up to whole cylinders, 4 Dec test)
    if ((Get-EfImageFormat $To) -eq 'vhd') { $a += @('-o', $(if ($Variant -eq 'azure') { 'subformat=fixed,force_size=on' } else { 'force_size=on' })) }
    elseif ($Variant -eq 'esxi' -and (Get-EfImageFormat $To) -eq 'vmdk') { $a += @('-o', 'subformat=streamOptimized') }
    if ($Rate) { $a += @('-r', $Rate) }
    return @($a + @($From, $To))
}

function Get-EffigiAreaArgs {
    # 1362C: one area of Effigi's plan, from an image file onto a disk, by qemu-img (-n: the disk is there already).
    # -Compare: the same two ranges compared instead.
    param($Old, $New, $Area, [string]$Rate = '', [switch]$Compare)
    $from = Get-EfQemuRange ([string]$Old.ImageFile) ([string]$Old.QemuFormat) ([long]$Area.InPos) ([long]$Area.Size)
    $to = Get-EfQemuRange ([string]$New.Target) '' ([long]$Area.OutPos) ([long]$Area.Size)
    if ($Compare) { return @('compare', '-p', '--image-opts', $from, $to) }
    $a = @('convert', '-p', '-n'); if ($Rate) { $a += @('-r', $Rate) }
    return @($a + @('--image-opts', $from, '--target-image-opts', $to))
}

function Start-EffigiQemu {
    # starts qemu-img hidden; returns the Process (the worker polls it; Stop kills it). Output to <OutBase>.out.txt / .err.txt.
    param([string[]]$Arguments, [string]$OutBase)
    $q = Get-EffigiQemu; if (-not $q) { throw $script:EfNoQemu }
    $qa = @($Arguments | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } })
    $p = Start-Process -FilePath $q -ArgumentList ($qa -join ' ') -NoNewWindow -PassThru -RedirectStandardOutput ($OutBase + '.out.txt') -RedirectStandardError ($OutBase + '.err.txt')
    $null = $p.Handle   # PS 5.1: the handle taken now, or ExitCode is empty later (as for ddrescue)
    return $p
}

function Read-EffigiQemuPct([string]$OutBase) {
    # the last "(42.00/100%)" qemu-img -p printed, 0..100
    $t = ''; try { $fs = [IO.File]::Open(($OutBase + '.out.txt'), 'Open', 'Read', 'ReadWrite'); try { $t = (New-Object IO.StreamReader($fs)).ReadToEnd() } finally { $fs.Close() } } catch { return 0.0 }
    $m = [regex]::Matches($t, '\((\d+(?:\.\d+)?)/100%\)')
    if (-not $m.Count) { return 0.0 }
    return [double]::Parse($m[$m.Count - 1].Groups[1].Value, [Globalization.CultureInfo]::InvariantCulture)
}

function Get-EffigiClosedFormat {
    # 2546C: a named message for a backup format Effigi cannot read because only its own maker's program can open it.
    # By the file name only. Returns '' (not one of them) or the message: what it is, why Effigi cannot read it,
    # and the way out (restore or export it with the maker's own program, then give Effigi the disk or the virtual disk).
    # A format with no good open reader (the study, 10 Dec 2026): Ghost (.gho), Acronis (.tib, .tibx), and the rest here.
    param([Parameter(Mandatory = $true)][string]$Path)
    $e = ''; try { $e = [IO.Path]::GetExtension($Path).TrimStart('.').ToLowerInvariant() } catch { }
    if (-not $e) { return '' }
    $t = @{
        gho  = @('a Symantec / Norton Ghost image', 'Ghost')
        ghs  = @('a Symantec / Norton Ghost image (a later part of a split image)', 'Ghost')
        v2i  = @('a Symantec / Norton Ghost image (.v2i)', 'Ghost')
        sv2i = @('a Symantec / Norton Ghost image (.sv2i, a later part)', 'Ghost')
        tib  = @('an Acronis True Image backup', 'Acronis')
        tibx = @('an Acronis True Image backup (the newer .tibx format)', 'Acronis')
        mrimg = @('a Macrium Reflect image (the older .mrimg format)', 'Macrium Reflect')
        vbk  = @('a Veeam backup file', 'Veeam')
        vib  = @('a Veeam incremental backup file', 'Veeam')
        adi  = @('an AOMEI Backupper image', 'AOMEI Backupper')
        pbd  = @('an EaseUS Todo Backup image', 'EaseUS Todo Backup')
        pfi  = @('a Paragon backup image', 'Paragon')
        sna  = @('a Drive Snapshot image', 'Drive Snapshot')
        spf  = @('a StorageCraft ShadowProtect image', 'ShadowProtect')
        spi  = @('a StorageCraft ShadowProtect image', 'ShadowProtect')
    }[$e]
    if (-not $t) { return '' }
    return ('This is ' + $t[0] + ' (.' + $e + '). Only ' + $t[1] + ' itself can open it, so Effigi cannot read it. The way out: on a computer with ' + $t[1] + ', restore the image to a disk (or export it as a virtual disk, VHD or VHDX, if ' + $t[1] + ' offers that). Then copy that disk, or give Effigi the exported file.')
}

function Get-EffigiImageInfo {
    # what an image file holds: @{ Ok; Format; DiskSize; SectorSize; FileSize; Message }. VHD/VHDX: Windows' own
    # numbers (GET_VIRTUAL_DISK_INFO_SIZE: VirtualSize @8, PhysicalSize @16, BlockSize @24, SectorSize @28; no
    # administrator needed). A raw .img: its length, 512-byte sectors.
    param([Parameter(Mandatory = $true)][string]$Path)
    $i = @{ Ok = $false; Format = (Get-EfImageFormat $Path); DiskSize = [long]0; SectorSize = 512; FileSize = [long]0; Message = '' }
    if (-not (Test-Path -LiteralPath $Path)) { $i.Message = 'The file is not there.'; return $i }
    if (Test-Path -LiteralPath $Path -PathType Container) {
        # 2543A: a Clonezilla image folder (experimental support)
        $i.Format = 'clonezilla'
        if (-not (Test-EfCzDir $Path)) { $i.Message = 'This folder is not a Clonezilla image (it needs a disk-pt.sf file and name.fs-ptcl-img files). Effigi cannot use it.'; return $i }
        $cz = Get-EffigiCzInfo $Path
        if (-not $cz.Ok) { $i.Message = $cz.Message; return $i }
        $i.DiskSize = [long]$cz.DiskSize; $i.SectorSize = [int]$cz.Sector; $i.FileSize = [long]$cz.PackedBytes; $i.Exact = $true; $i.Cz = $cz; $i.Ok = $true
        return $i
    }
    $i.FileSize = [long](Get-Item -LiteralPath $Path).Length
    if (-not $i.Format) { $cl = Get-EffigiClosedFormat $Path; if ($cl) { $i.Message = $cl; return $i } }   # 2546C
    # by the header, not the ending alone: an E01 under any name is an E01; a file that only ENDS in .E01 is refused
    $hk = Get-EfHeaderKind $Path
    if ($hk -in @('l01', 'lx01')) { $i.Message = 'This is a logical evidence file (L01): it holds files, not a disk, so Effigi cannot use it.'; return $i }
    if ($hk -eq 'dmg-encrypted') { $i.Format = 'dmg'; $i.Message = 'This Apple disk image is encrypted. Effigi cannot read it: open it on a Mac (or decrypt it) first.'; return $i }
    if ($i.Format -eq 'mrbakx') { $i.Message = 'This is a Macrium File and Folder backup (.mrbakx): it holds files, not a disk, so Effigi cannot use it.'; return $i }
    if ($i.Format -eq 'mrimgx' -and $hk -ne 'mrimgx') { $i.Message = 'This file ends in .mrimgx but is not a Macrium Reflect X image (its last 12 bytes are not MACRIUM_FILE). It may be damaged or cut short. Effigi cannot use it.'; return $i }
    if ($hk -in $script:EfEwf -or $hk -in $script:EfByHeader -or $hk -in $script:EfPacked) { $i.Format = $hk }
    elseif ($i.Format -in $script:EfPacked) { $i.Message = 'This file ends in .' + [IO.Path]::GetExtension($Path).TrimStart('.') + ' but its bytes are not those of a ' + $i.Format + ' file (' + (Get-EfPackedMagicText $i.Format) + '). Effigi cannot use it.'; return $i }
    elseif ($i.Format -in $script:EfByHeader) {
        $nm = @{ hdd = 'a Parallels disk'; dmg = 'an Apple disk image (.dmg: its last 512 bytes must start with "koly")'; qed = 'a QED image'; qcow = 'a qcow v1 image'; bochs = 'a bochs image'; cloop = 'a cloop image'; mrimgx = 'a Macrium Reflect X image (its last 12 bytes must be MACRIUM_FILE)' }[$i.Format]
        $i.Message = 'This file ends in .' + [IO.Path]::GetExtension($Path).TrimStart('.') + ' but its bytes are not those of ' + $nm + '. Effigi cannot use it.'; return $i
    }
    elseif ($i.Format -in $script:EfEwf) { $i.Message = 'This file ends in .' + $i.Format.ToUpper().Replace('X', 'x') + ' but does not start as an E01 (Expert Witness) file. Effigi cannot use it.'; return $i }
    if ($i.Format -eq 'mrimgx') {
        # 2544A: a Macrium Reflect X image (experimental support); the disk inside comes from the image's own JSON
        $mi = Get-EffigiMrInfo $Path
        if (-not $mi.Ok) { $i.Message = $mi.Message; return $i }
        $i.DiskSize = [long]$mi.DiskSize; $i.SectorSize = [int]$mi.SectorSize; $i.FileSize = [long]$mi.FileBytes; $i.Exact = $true; $i.Mr = $mi
    } elseif ($i.Format -in $script:EfPacked) {
        $pi = Get-EffigiPackedInfo $Path $i.Format
        if (-not $pi.Ok) { $i.Message = $pi.Message; return $i }
        $i.DiskSize = [long]$pi.DiskSize; $i.Exact = [bool]$pi.Exact
    } elseif ($i.Format -in $script:EfEwf) {
        $e = Get-EffigiEwfInfo $Path
        if (-not $e.Ok) { $i.Message = $e.Message; return $i }
        $i.DiskSize = [long]$e.DiskSize; $i.SectorSize = [int]$e.SectorSize; $i.Ewf = $e
        $i.FileSize = [long]0; foreach ($s in @(Get-EffigiEwfSegments $Path)) { $i.FileSize += [long](Get-Item -LiteralPath $s).Length }
        if ($i.FileSize -le 0) { $i.FileSize = [long](Get-Item -LiteralPath $Path).Length }
    } elseif ($i.Format -in @('vhd', 'vhdx')) {
        $o = Open-EfVirtualDisk $Path -InfoOnly
        if (-not $o.Ok) { $i.Message = ('Windows cannot open this image: ' + $o.Message); return $i }
        $api = Initialize-EfVirtDisk; $buf = New-EfZeroMem 64
        try {
            [Runtime.InteropServices.Marshal]::WriteInt32($buf, 0, 1); [uint32]$sz = 64
            $r = $api::GetVirtualDiskInformation($o.Handle, [ref]$sz, $buf, [IntPtr]::Zero)
            if ($r -ne 0) { $i.Message = ('Windows cannot read this image: ' + (Get-EfVdError $r)); return $i }
            $i.DiskSize = [Runtime.InteropServices.Marshal]::ReadInt64($buf, 8); $i.SectorSize = [Runtime.InteropServices.Marshal]::ReadInt32($buf, 28)
        } finally { [Runtime.InteropServices.Marshal]::FreeHGlobal($buf); [void]$api::CloseHandle($o.Handle) }
    } elseif ($i.Format -in $script:EfForeign) {
        # qcow2, vmdk, vdi, Parallels, dmg, QED, qcow v1, bochs, cloop: qemu-img says how big the disk inside is
        if ($i.Format -eq 'vmdk') {
            # a split VMDK: a descriptor and its parts, which must all be there; the file size counts them all
            $vp = Get-EfVmdkParts $Path
            if ($vp.Missing.Count) { $i.Message = 'A part of this VMDK is missing (' + ($vp.Missing -join ', ') + '): the descriptor and all its parts must sit in the same folder.'; return $i }
            if ($vp.Parts.Count) { $i.Parts = @($vp.Parts); foreach ($pp in $vp.Parts) { $i.FileSize += [long](Get-Item -LiteralPath $pp).Length } }
        }
        $j = Get-EfQemuJson @('info', '--output=json', '-f', (Get-EfQemuFormat $i.Format), $Path)
        if ($j -is [string]) { $i.Message = ('This image cannot be read: ' + $j); return $i }
        $i.DiskSize = [long]$j.'virtual-size'
    } else { $i.DiskSize = $i.FileSize }
    $i.Ok = ($i.DiskSize -gt 0)
    if (-not $i.Ok -and -not $i.Message) { $i.Message = 'The image is empty.' }
    return $i
}

function Mount-EffigiImage {
    # a VHD/VHDX attached as a disk with no drive letters, until Dismount-EffigiImage (PERMANENT_LIFETIME: the window
    # and the worker are separate processes). Already attached: its disk is used. @{ Ok; Number; Message }
    # Needs an administrator (the PE is one).
    param([Parameter(Mandatory = $true)][string]$Path, [switch]$ReadOnly)
    $o = Open-EfVirtualDisk $Path -ReadOnly:$ReadOnly
    if (-not $o.Ok) { return @{ Ok = $false; Number = -1; Message = ('Windows cannot open the image ' + $Path + ': ' + $o.Message) } }
    $api = Initialize-EfVirtDisk; $par = New-EfZeroMem 8; $buf = New-EfZeroMem 1024
    try {
        [Runtime.InteropServices.Marshal]::WriteInt32($par, 0, 1)
        $flags = [uint32](2 -bor 4); if ($ReadOnly) { $flags = [uint32]($flags -bor 1) }   # NO_DRIVE_LETTER | PERMANENT_LIFETIME | READ_ONLY
        $r = $api::AttachVirtualDisk($o.Handle, [IntPtr]::Zero, $flags, 0, $par, [IntPtr]::Zero)
        [uint32]$sz = 1024
        $r2 = $api::GetVirtualDiskPhysicalPath($o.Handle, [ref]$sz, $buf)
        if ($r2 -ne 0) { return @{ Ok = $false; Number = -1; Message = ('Windows could not attach the image ' + $Path + ': ' + (Get-EfVdError $(if ($r -ne 0) { $r } else { $r2 }))) } }
        $pp = [Runtime.InteropServices.Marshal]::PtrToStringUni($buf)
        if ($pp -notmatch 'PhysicalDrive(\d+)$') { return @{ Ok = $false; Number = -1; Message = ('The image was attached as ' + $pp + ', which Effigi cannot use.') } }
        return @{ Ok = $true; Number = [int]$Matches[1]; Message = ($Path + ' attached as disk ' + $Matches[1] + $(if ($ReadOnly) { ', read-only' } else { '' })) }
    } finally { [Runtime.InteropServices.Marshal]::FreeHGlobal($par); [Runtime.InteropServices.Marshal]::FreeHGlobal($buf); [void]$api::CloseHandle($o.Handle) }
}

function Dismount-EffigiImage {
    # detach a VHD/VHDX Effigi attached. @{ Ok; Message }. Not attached: Ok.
    param([Parameter(Mandatory = $true)][string]$Path)
    $o = Open-EfVirtualDisk $Path
    if (-not $o.Ok) { return @{ Ok = $false; Message = ('Windows cannot open the image ' + $Path + ': ' + $o.Message) } }
    $api = Initialize-EfVirtDisk
    try {
        $r = $api::DetachVirtualDisk($o.Handle, 0, 0)
        if ($r -eq 0 -or $r -eq 0xC03A0014) { return @{ Ok = $true; Message = ($Path + ' detached') } }   # 0xC03A0014 = not attached
        return @{ Ok = $false; Message = ('Windows could not detach the image ' + $Path + ': ' + (Get-EfVdError $r)) }
    } finally { [void]$api::CloseHandle($o.Handle) }
}

function Set-EfSparse([string]$Path) {
    # FSCTL_SET_SPARSE: parts never written take no room (NTFS; ignored where the file system has no sparse files)
    $api = Initialize-EfVirtDisk
    $fs = [IO.File]::Open($Path, 'Open', 'ReadWrite', 'ReadWrite')
    try { [uint32]$n = 0; return [bool]$api::DeviceIoControl($fs.SafeFileHandle, [uint32]0x000900C4, [IntPtr]::Zero, 0, [IntPtr]::Zero, 0, [ref]$n, [IntPtr]::Zero) }
    finally { $fs.Close() }
}

function Get-EffigiImageSource {
    # an image file as the From disk (1356A, image to disk / image to image). A raw .img is read as it is (WholeOnly:
    # every byte, see Get-EfBaseDisk); a VHD/VHDX is attached read-only and read like a disk. Returns the disk object
    # or a string (why it cannot be used).
    param([Parameter(Mandatory = $true)][string]$Path, [switch]$NoAttach)
    # 1362C: a qcow2, vmdk or vdi file is read through qemu-img and copied whole, as a .img is
    if (-not (Get-EfSourceFormat $Path)) { $cl = Get-EffigiClosedFormat $Path; if ($cl) { return $cl } }   # 2546C: a named message per closed format
    if (-not (Get-EfSourceFormat $Path)) { return 'Effigi reads .vhdx, .vhd, .img, .qcow2, .vmdk, .vdi, .hdd, .dmg, .E01 and .Ex01 files, compressed raw images (.img.gz, .img.xz, .img.zst; and, as experimental support, Macrium Reflect X images (.mrimgx), Clonezilla image folders, .qed, .qcow, bochs and cloop images; and raw images ending in .raw, .dd, .bin or .iso). This is not one of them.' }
    $info = Get-EffigiImageInfo $Path
    if (-not $info.Ok) { return $info.Message }
    $h = Get-EfBaseDisk
    $h.Model = [IO.Path]::GetFileNameWithoutExtension($Path); $h.ImageFile = [IO.Path]::GetFullPath($Path); $h.ImageFormat = $info.Format
    if ($info.Format -in $script:EfEwf) {
        # an E01 / Ex01: shown and planned from what ewfexport reads out of it; the job unpacks it to a raw working
        # file first and copies that (2542A's way), every byte
        $h.Number = -2; $h.Bus = 'File'; $h.Size = $info.DiskSize; $h.SectorSize = $info.SectorSize; $h.PhysSector = $info.SectorSize
        $h.Target = $h.ImageFile; $h.Device = $h.ImageFile
        $h.IsImage = $true; $h.WholeOnly = $true; $h.UniqueId = 'IMAGE-' + $h.ImageFile; $h.IsReadOnly = $true
        $h.EwfFormat = $info.Format; $h.Ewf = $info.Ewf
        $d = New-EfDisk $h; $d.Identity = Get-EfIdentity $d
        return $d
    }
    if ($info.Format -eq 'mrimgx') {
        # a Macrium Reflect X image (2544A, experimental support): shown from the numbers in the image; the job makes a
        # VHDX of it first (after the room check), attaches that read-only like any VHDX and copies the whole disk
        $h.Number = -2; $h.Bus = 'File'; $h.Size = $info.DiskSize; $h.SectorSize = $info.SectorSize; $h.PhysSector = $info.SectorSize
        $h.Target = $h.ImageFile; $h.Device = $h.ImageFile
        $h.IsImage = $true; $h.WholeOnly = $true; $h.UniqueId = 'IMAGE-' + $h.ImageFile; $h.IsReadOnly = $true
        $h.MrFormat = 'mrimgx'; $h.MrNeed = [long](Get-EffigiMrNeed $info.Mr); $h.MrNotes = @($info.Mr.Notes)
        $d = New-EfDisk $h; $d.Identity = Get-EfIdentity $d
        $d.TableNote = ''
        return $d
    }
    if ($info.Format -eq 'clonezilla') {
        # a Clonezilla image folder (2543A, experimental): shown and planned from its partition table; the job rebuilds
        # the disk as a raw working file first (after the room check) and copies that, every byte
        $h.Model = [IO.Path]::GetFileName(([IO.Path]::GetFullPath($Path)).TrimEnd('\'))
        $h.Number = -2; $h.Bus = 'File'; $h.Size = $info.DiskSize; $h.SectorSize = $info.SectorSize; $h.PhysSector = $info.SectorSize
        $h.Target = $h.ImageFile; $h.Device = $h.ImageFile
        $h.IsImage = $true; $h.WholeOnly = $true; $h.UniqueId = 'IMAGE-' + $h.ImageFile; $h.IsReadOnly = $true
        $h.CzFormat = 'clonezilla'; $h.CzJoinNeed = [long]$info.Cz.JoinNeed
        $d = New-EfDisk $h; $d.Identity = Get-EfIdentity $d
        return $d
    }
    if ($info.Format -in $script:EfPacked) {
        # a gzip / xz / zstd raw image: shown and planned from the size of the disk inside it; the job unpacks it to a
        # temporary raw file first (after the room check) and copies that, every byte (2542A)
        $h.Number = -2; $h.Bus = 'File'; $h.Size = $info.DiskSize; $h.Target = $h.ImageFile; $h.Device = $h.ImageFile
        $h.IsImage = $true; $h.WholeOnly = $true; $h.UniqueId = 'IMAGE-' + $h.ImageFile; $h.IsReadOnly = $true
        $h.PackedFormat = $info.Format; $h.PackedExact = [bool]$info.Exact
        $d = New-EfDisk $h; $d.Identity = Get-EfIdentity $d
        return $d
    }
    if ($info.Format -eq 'img' -or $info.Format -in $script:EfForeign) {
        $h.Number = -2; $h.Bus = 'File'; $h.Size = $info.DiskSize; $h.Target = $h.ImageFile; $h.Device = $h.ImageFile
        $h.IsImage = $true; $h.WholeOnly = $true; $h.UniqueId = 'IMAGE-' + $h.ImageFile; $h.IsReadOnly = $true
        if ($info.Format -ne 'img') { $h.QemuFormat = $info.Format }
        $d = New-EfDisk $h; $d.Identity = Get-EfIdentity $d
        return $d
    }
    if ($NoAttach) { return 'This image must be attached to be read (an administrator only).' }
    $m = Mount-EffigiImage -Path $Path -ReadOnly
    if (-not $m.Ok) { return $m.Message }
    $d = @(Get-EffigiDisks | Where-Object { $_.Number -eq $m.Number })[0]
    if (-not $d) { return ('The image was attached as disk ' + $m.Number + ', but that disk cannot be read.') }
    $d.ImageFile = $h.ImageFile; $d.ImageFormat = $info.Format; $d.ImageAttached = $true; $d.Model = $h.Model; $d.Refuse = @()
    $d.Identity = Get-EfIdentity $d
    return $d
}

function New-EffigiImageStub {
    # the image file a copy WILL make (or goes on into): what Test-EffigiNewDisk and Get-EffigiPlan need before it
    # exists. Exactly the From disk's size and sector size.
    param($Old, [Parameter(Mandatory = $true)][string]$Path)
    $h = Get-EfBaseDisk
    $full = [IO.Path]::GetFullPath($Path); $fmt = Get-EfImageFormat $full
    $h.Number = -3; $h.Model = [IO.Path]::GetFileName($full); $h.Bus = 'File'; $h.Size = [long]$Old.Size
    $h.SectorSize = [int]$Old.SectorSize; $h.PhysSector = [int]$Old.SectorSize
    $h.ImageFile = $full; $h.ImageFormat = $fmt; $h.IsImageTarget = $true; $h.IsImage = ($fmt -eq 'img')
    $h.Target = $full; $h.Device = $full; $h.UniqueId = 'IMAGE-' + $full
    $d = [pscustomobject]$h; $d.Identity = Get-EfIdentity $d
    return $d
}

function Open-EffigiImageTarget {
    # makes the image file (or takes the one a stopped copy left), and returns the disk object the copy writes to:
    # a raw .img = the file (sparse on NTFS); a VHDX = attached as a disk. Or a string: why not.
    param($Old, [Parameter(Mandatory = $true)][string]$Path)
    $full = [IO.Path]::GetFullPath($Path); $fmt = Get-EfImageFormat $full
    if ($fmt -notin @('img', 'vhdx')) { return 'An image is made as .vhdx or .img.' }
    if (Test-Path -LiteralPath $full) {
        $info = Get-EffigiImageInfo $full
        if (-not $info.Ok -or $info.DiskSize -ne [long]$Old.Size) { return ('A different file is already there: ' + $full + '. Nothing was written.') }
    } elseif ($fmt -eq 'img') {
        $dir = Split-Path -Parent $full
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        $fs = [IO.File]::Create($full); $fs.Close()
        try { [void](Set-EfSparse $full) } catch { }
        $fs = [IO.File]::Open($full, 'Open', 'ReadWrite'); try { $fs.SetLength([long]$Old.Size) } finally { $fs.Close() }
    } else {
        $c = New-EffigiVhdx -Path $full -Size ([long]$Old.Size) -SectorSize ([int]$Old.SectorSize)
        if (-not $c.Ok) { return $c.Message }
    }
    $stub = New-EffigiImageStub -Old $Old -Path $full
    if ($fmt -eq 'img') {
        $h = @{}; foreach ($p in $stub.PSObject.Properties) { $h[$p.Name] = $p.Value }
        $d = New-EfDisk $h; $d.Identity = Get-EfIdentity $d
        return $d
    }
    $m = Mount-EffigiImage -Path $full
    if (-not $m.Ok) { return $m.Message }
    $d = @(Get-EffigiDisks | Where-Object { $_.Number -eq $m.Number })[0]
    if (-not $d) { return ('The image was attached as disk ' + $m.Number + ', but that disk cannot be used.') }
    $d.ImageFile = $full; $d.ImageFormat = $fmt; $d.ImageAttached = $true; $d.IsImageTarget = $true; $d.Model = $stub.Model; $d.Refuse = @()
    $d.Identity = Get-EfIdentity $d
    return $d
}

function Get-EffigiVolumes {
    # the volumes an image can go on (drive letters): @{ Letter; Root; Label; FileSystem; Size; Free; DiskNumbers;
    # IsStick; IsReadOnly }. -FakeJson: TEST ONLY, a JSON list of { Letter, Label, FileSystem, Size, Free,
    # DiskNumbers, IsStick, Root } (Root = a folder beside the JSON that stands for the volume).
    param([string]$FakeJson = '')
    $out = @()
    if ($FakeJson) {
        $dir = Split-Path -Parent ([IO.Path]::GetFullPath($FakeJson))
        foreach ($v in (Get-Content -LiteralPath $FakeJson -Raw | ConvertFrom-Json)) {
            $root = [IO.Path]::GetFullPath((Join-Path $dir ([string]$v.Root)))
            if (-not (Test-Path -LiteralPath $root)) { New-Item -ItemType Directory -Force -Path $root | Out-Null }
            $out += [pscustomobject]@{ Letter = [string]$v.Letter; Root = $root; Label = [string]$v.Label; FileSystem = [string]$v.FileSystem
                Size = [long]$v.Size; Free = [long]$v.Free; DiskNumbers = @($v.DiskNumbers | ForEach-Object { [int]$_ }); IsStick = [bool]$v.IsStick; IsReadOnly = [bool]$v.IsReadOnly }
        }
        return $out
    }
    $sticks = Get-EfStickDisks
    $vols = @(); try { $vols = @(Get-Volume -ErrorAction Stop | Where-Object { $_.DriveLetter -and [int][char]$_.DriveLetter -ne 0 -and [string]$_.DriveLetter -ne 'X' } | Sort-Object DriveLetter) } catch { return @() }
    foreach ($v in $vols) {
        $l = [string]$v.DriveLetter
        if ([string]$v.DriveType -notin @('Fixed', 'Removable')) { continue }
        $nums = @(); try { $nums = @(Get-Partition -DriveLetter $l -ErrorAction Stop | ForEach-Object { [int]$_.DiskNumber }) } catch { }
        $ro = $false; try { foreach ($n in $nums) { if ((Get-Disk -Number $n -ErrorAction Stop).IsReadOnly) { $ro = $true } } } catch { }
        $out += [pscustomobject]@{ Letter = $l; Root = ($l + ':\'); Label = [string]$v.FileSystemLabel; FileSystem = [string]$v.FileSystem
            Size = [long]$v.Size; Free = [long]$v.SizeRemaining; DiskNumbers = $nums; IsStick = [bool](@($nums | Where-Object { $sticks.ContainsKey($_) }).Count); IsReadOnly = $ro }
    }
    return $out
}

function Get-EfVolumeName($Vol) { return ($Vol.Letter + ':' + $(if ($Vol.Label) { ' (' + $Vol.Label + ')' } else { '' })) }

function Get-EffigiVolumeOf {
    # the volume a path is on (the longest root that starts it), or $null
    param([string]$Path, $Volumes)
    $full = ''; try { $full = [IO.Path]::GetFullPath($Path) } catch { return $null }
    $best = $null
    foreach ($v in @($Volumes)) {
        $r = ([string]$v.Root).TrimEnd('\') + '\'
        if ($full.StartsWith($r, [StringComparison]::OrdinalIgnoreCase) -and (-not $best -or $r.Length -gt ([string]$best.Root).TrimEnd('\').Length + 1)) { $best = $v }
    }
    return $best
}

function Get-EffigiImagePath {
    # 1351B: the proposed file, <volume>\Effigi images\<yyyy-MM-dd> <model> <serial's last 6>.<vhdx|img>; a second
    # one of the same disk on the same day gets " (2)", " (3)" ...
    # A convert (1359A): the source file's own name with the new format's ending.
    param($Old, $Volume, [ValidateSet('vhdx', 'vhd', 'img', 'qcow2', 'vmdk', 'vdi', 'hdd', 'e01', 'ex01', 'zst', 'clonezilla')][string]$Format = 'vhdx', [datetime]$When = (Get-Date))
    $model = (([string]$Old.Model -replace '[^A-Za-z0-9 ._-]', '') -replace '\s+', ' ').Trim()
    if (-not $model) { $model = 'Disk' }
    $s = ([string]$Old.Serial -replace '[^A-Za-z0-9]', '').ToUpper()
    $name = $When.ToString('yyyy-MM-dd') + ' ' + $model + $(if ($s.Length -ge 6 -and $Old.SerialOk) { ' ' + $s.Substring($s.Length - 6) } else { '' })
    if ($Old.ImageFile) { $name = [IO.Path]::GetFileNameWithoutExtension([string]$Old.ImageFile) }
    if ($Old.PackedFormat -and $name -match '(?i)\.img$') { $name = $name.Substring(0, $name.Length - 4) }   # disk.img.gz -> disk
    $dir = Join-Path ([string]$Volume.Root) $script:EfImageDir
    $ext = $(if ($Format -eq 'e01') { 'E01' } elseif ($Format -eq 'ex01') { 'Ex01' } elseif ($Format -eq 'zst') { 'img.zst' } else { $Format })   # as libewf writes them; a zstd file is name.img.zst
    $p = Join-Path $dir ($name + '.' + $ext); $i = 2
    while (Test-Path -LiteralPath $p) { $p = Join-Path $dir ($name + ' (' + $i + ').' + $ext); $i++ }
    return $p
}

function Get-EffigiImageNeed {
    # the room an image takes on its volume, in bytes. -Plan (after the used space is read): exact; else -Old with
    # Windows' own count of what is used on its partitions where it has one (the whole partition where not).
    # VHDX: every 32 MiB block that holds copied data, plus 8 MiB for its tables. A .img on NTFS: the copied bytes
    # (sparse, 64 KiB pieces); a .img anywhere else: the whole disk. @{ Bytes; Exact }
    # -EveryByte (1455A): the whole disk is read, so (before the plan) the whole disk is counted
    param($Old, $Plan, [ValidateSet('vhdx', 'img')][string]$Format = 'vhdx', [string]$FileSystem = 'NTFS', [switch]$EveryByte)
    $spans = New-Object System.Collections.Generic.List[object]   # @(a, b) pairs, by place (never @( ) round one pair: it flattens)
    if ($EveryByte -and -not $Plan) { $spans.Add(@([long]0, [long]$Old.Size)); $exact = $true }
    elseif ($Plan -and $Plan.DomainFile -and (Test-Path -LiteralPath $Plan.DomainFile)) {
        foreach ($b in (Read-EffigiMap $Plan.DomainFile).Blocks) { if ($b[2] -eq '+') { $spans.Add(@([long]$b[0], [long]$b[1])) } }
        $exact = $true
    } else {
        $exact = $false
        $parts = @(@($Old.Partitions) | Sort-Object Offset)
        if (-not $parts.Count) { $spans.Add(@([long]0, [long]$Old.Size)) }
        else {
            $spans.Add(@([long]0, [long]$parts[0].Offset))
            foreach ($p in $parts) {
                $used = [long]$p.Size
                if ($p.IsNtfs -and -not $Old.IsImage -and -not $Old.WholeOnly) {
                    try { $v = Get-Partition -DiskNumber $Old.Number -ErrorAction Stop | Where-Object { [long]$_.Offset -eq [long]$p.Offset } | Get-Volume -ErrorAction Stop; if ($v -and [long]$v.Size -gt 0) { $used = [long]$v.Size - [long]$v.SizeRemaining } } catch { }
                }
                $spans.Add(@([long]$p.Offset, $used))
            }
        }
    }
    if ($Format -eq 'img' -and $FileSystem -ne 'NTFS') { return @{ Bytes = [long]$Old.Size; Exact = $true } }
    $unit = $(if ($Format -eq 'vhdx') { $script:EfVhdxBlock } else { [long]65536 })
    # blocks touched, each counted once (spans are in disk order: a block shared with the span before is not counted again).
    # The estimate counts the used space as one stretch from each partition's start.
    $total = [long]0; $last = [long]-1
    foreach ($s in $spans) {
        if ([long]$s[1] -le 0) { continue }
        $b0 = [long][math]::Floor([double]$s[0] / $unit); $b1 = [long][math]::Floor([double]([long]$s[0] + [long]$s[1] - 1) / $unit)
        if ($b0 -le $last) { $b0 = $last + 1 }
        if ($b1 -ge $b0) { $total += ($b1 - $b0 + 1) * $unit; $last = $b1 }
    }
    $total += $(if ($Format -eq 'vhdx') { [long]8MB } else { [long]1MB })
    return @{ Bytes = [long][math]::Min([double]$total, [double]$Old.Size + 8MB); Exact = $exact }
}

function Test-EffigiImageTarget {
    # @() = the image can be made at -Path for this From disk; else the reasons, in plain words. -Need: the bytes
    # it takes (Get-EffigiImageNeed). -GoingOn: the file is the one a stopped copy left (517A): it is taken again.
    # -AnyFormat: a convert (1359A), whose result may have any of the six formats (1360A); a disk becomes .vhdx or
    # .img only (1361A)
    # -SegmentBytes: an E01's biggest part (2539B), for the FAT32 rule
    # -Variant (2537A): 'esxi' needs a .vmdk name and 'azure' a .vhd name
    param($Old, [string]$Path, $Volumes, [long]$Need = 0, [switch]$GoingOn, [switch]$AnyFormat, [long]$SegmentBytes = 0, [string]$Variant = '')
    $why = @()
    $fmt = Get-EfImageFormat $Path
    if (-not $Path) { return @('Type where the image file goes.') }
    # a result has one of the eight endings itself (.dd, .raw, .bin, .iso are read, never made: 1366A); .zst (2541A) is
    # the one compressed ending that is written (.gz and .xz are only read)
    $ext = ''; try { $ext = [IO.Path]::GetExtension($Path).TrimStart('.').ToLowerInvariant() } catch { }
    if ($script:EfFormats -notcontains $ext -and $script:EfEwf -notcontains $ext -and $script:EfPackedTo -notcontains $ext) { $fmt = '' }
    $isEwf = ($fmt -in $script:EfEwf)
    $isPack = ($fmt -in $script:EfPackedTo)
    if ($Variant) {
        if (-not $script:EfVariants.ContainsKey($Variant)) { $why += 'Effigi does not know the kind of file "' + $Variant + '".' }
        elseif ($fmt -and $fmt -ne (Get-EfVariantFormat $Variant)) { $why += ('A ' + (Get-EfVariantText $Variant '').Split(':')[0] + ' file must end in .' + (Get-EfVariantFormat $Variant) + '.') }
    }
    if ($AnyFormat -and -not $fmt) { $why += 'The file name must end in .vhdx, .vhd, .img, .qcow2, .vmdk, .vdi, .hdd, .E01, .Ex01, .zst or .clonezilla.' }
    elseif (-not $AnyFormat -and $fmt -notin @('vhdx', 'img', 'e01', 'ex01', 'zst', 'clonezilla')) { $why += 'The file name must end in .vhdx, .img, .E01, .Ex01, .zst or .clonezilla.' }
    if ($isPack) {
        if (-not (Get-EffigiPackTools).Zstd) { $why += $script:EfNoZstd }
    }
    if ($isEwf) {
        if (-not (Get-EffigiEwfTools).Ok) { $why += $script:EfNoEwf }
        if (-not (ConvertTo-EfMsysPath $Path)) { $why += 'An E01 must go on a drive with a letter (not a network share).' }
        if (-not $GoingOn -and @(Get-EffigiEwfSegments $Path).Count -and -not (Test-Path -LiteralPath $Path)) { $why += 'Parts of an E01 with this name are already there. Change the name.' }
    }
    $v = Get-EffigiVolumeOf -Path $Path -Volumes $Volumes
    if (-not $v) { return @($why + @('This folder is not on a volume Effigi can see. Pick one of the volumes.')) }
    $vn = Get-EfVolumeName $v
    if (-not $Old.ImageFile -and @($v.DiskNumbers) -contains [int]$Old.Number) { $why += ('This volume is on the From disk.') }
    if ($Old.ImageFile -and ([IO.Path]::GetFullPath($Path)).ToLowerInvariant() -eq ([string]$Old.ImageFile).ToLowerInvariant()) { $why += 'This is the From image file itself.' }
    # 1352A; an E01 in parts under 4 GB fits on FAT32
    if ([string]$v.FileSystem -match '^FAT(32)?$') {
        if ($fmt -eq 'clonezilla') { }   # 2552B: the image files are split at 4 GB there
        elseif (-not $isEwf) { $why += 'FAT32: a file there can be at most 4 GB.' }
        elseif ($SegmentBytes -le 0 -or $SegmentBytes -ge 4GB) { $why += 'FAT32: a file there can be at most 4 GB. Pick parts of 2 GiB or smaller.' }
    }
    if ($v.IsReadOnly) { $why += ($vn + ' is write-protected: unlock it first.') }
    if ((Test-Path -LiteralPath $Path) -and -not $GoingOn) { $why += 'A file with this name is already there. Change the name.' }
    if ($Need -gt 0 -and -not $GoingOn -and [long]$v.Free -lt $Need) {
        $why += ('Too little room on ' + $vn + ': the image needs about ' + (Format-EfSize $Need) + ', ' + (Format-EfSize $v.Free) + ' is free.')
    }
    if ($fmt -eq 'img' -and [string]$v.FileSystem -ne 'NTFS' -and $Need -le 0 -and [long]$v.Free -lt [long]$Old.Size) {
        $why += ('Too little room on ' + $vn + ': a .img file on ' + $v.FileSystem + ' takes the whole disk, ' + (Format-EfSize $Old.Size) + '; ' + (Format-EfSize $v.Free) + ' is free.')
    }
    return $why
}

function Test-EfVmdkPartName($File) {
    # a data file of a split VMDK (name-s001.vmdk, name-f001.vmdk, name-flat.vmdk) whose descriptor (name.vmdk) is beside
    # it: the list shows the descriptor only
    if ($File.Name -notmatch '^(.+)-(s\d{3}|f\d{3}|flat)\.vmdk$') { return $false }
    return [bool](Test-Path -LiteralPath (Join-Path $File.DirectoryName ($Matches[1] + '.vmdk')))
}

function Find-EffigiImages {
    # 1356A: the images in \Effigi images\ on every volume -> @( @{ Path; Name; Volume; Format; DiskSize; FileSize; Why } )
    # Why = '' when it can be read, else the reason.
    param($Volumes)
    $out = @()
    foreach ($v in @($Volumes)) {
        $dir = Join-Path ([string]$v.Root) $script:EfImageDir
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        foreach ($f in @(Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue | Where-Object { (Get-EfImageFormat $_.Name) -and -not (Test-EfVmdkPartName $_) } | Sort-Object Name -Descending)) {
            $i = Get-EffigiImageInfo $f.FullName
            $out += [pscustomobject]@{ Path = $f.FullName; Name = $f.BaseName; Volume = $v; Format = $i.Format; DiskSize = $i.DiskSize; FileSize = $i.FileSize; Why = $(if ($i.Ok) { '' } else { $i.Message }) }
        }
        # 2543A: a Clonezilla image is a folder; the ones in \Effigi images\ are listed too
        foreach ($d in @(Get-ChildItem -LiteralPath $dir -Directory -ErrorAction SilentlyContinue | Where-Object { Test-EfCzDir $_.FullName } | Sort-Object Name -Descending)) {
            $i = Get-EffigiImageInfo $d.FullName
            $out += [pscustomobject]@{ Path = $d.FullName; Name = $d.Name; Volume = $v; Format = 'clonezilla'; DiskSize = $i.DiskSize; FileSize = $i.FileSize; Why = $(if ($i.Ok) { '' } else { $i.Message }) }
        }
    }
    return $out
}

# ---------------------------------------------------------------------------
# Evidence basics (9 Dec 2026): the copy's hashes, the From disk read-only, zeros in the unreadable spots, hidden
# space, and the report. Decisions 2526B-2532A (the NIST list is the bar: STANDARDS.md); requirement ids DI-RM / DI-RO
# are NIST's Digital Data Acquisition Tool Specification.
# ---------------------------------------------------------------------------

function Get-EffigiHashes {
    # DI-RO-05: SHA-256 and MD5 of the first -Length bytes of a disk or an image file, from ONE read (2528B).
    # -OnProgress { param([long]$Done) }, -ShouldStop { $true to give up }. @{ Ok; Stopped; Sha256; Md5; Bytes; Message }
    param([string]$Target, [long]$Length, [scriptblock]$OnProgress = $null, [scriptblock]$ShouldStop = $null)
    $r = @{ Ok = $false; Stopped = $false; Sha256 = ''; Md5 = ''; Bytes = [long]0; Message = '' }
    $s = $null
    try {
        $s = Open-PbStream -Target $Target
        $sha = [Security.Cryptography.SHA256]::Create()
        $md5 = $null; try { $md5 = [Security.Cryptography.MD5]::Create() } catch { $md5 = $null }   # a FIPS-only PC refuses MD5: the report says so
        $chunk = [long]4MB; $pos = [long]0
        while ($pos -lt $Length) {
            if ($ShouldStop -and (& $ShouldStop)) { $r.Stopped = $true; $r.Message = 'stopped'; return $r }
            $n = [int][math]::Min($chunk, $Length - $pos)
            $b = Read-PbBytes $s $pos $n
            [void]$sha.TransformBlock($b, 0, $n, $null, 0)
            if ($md5) { [void]$md5.TransformBlock($b, 0, $n, $null, 0) }
            $pos += $n
            if ($OnProgress) { & $OnProgress $pos }
        }
        [void]$sha.TransformFinalBlock((New-Object byte[] 0), 0, 0)
        $r.Sha256 = ([BitConverter]::ToString($sha.Hash) -replace '-', '')
        if ($md5) { [void]$md5.TransformFinalBlock((New-Object byte[] 0), 0, 0); $r.Md5 = ([BitConverter]::ToString($md5.Hash) -replace '-', '') }
        $r.Bytes = $pos; $r.Ok = $true
    } catch { $r.Message = $_.Exception.Message } finally { if ($s) { $s.Close() } }
    return $r
}

function Set-EffigiOldReadOnly {
    # DI-RO-18 (2526B and its record): the From disk is set read-only in Windows for the length of a job and set back
    # afterwards; the report says so. An image file is only ever opened for reading. @{ Ok; Changed; Message }
    # Not checked on a real disk yet: whether the switch stirs a failing disk (a remount) is for a VM round to show.
    param($Old)
    $r = @{ Ok = $false; Changed = $false; Number = [int]$Old.Number; Message = '' }
    if ($Old.IsImage -or $Old.ImageFile) { $r.Ok = $true; $r.Message = 'an image file: Effigi opens it for reading only and never writes to it'; return $r }
    try { $g = Get-Disk -Number $Old.Number -ErrorAction Stop } catch { $r.Message = ('Windows could not be asked about disk ' + $Old.Number + ', so it was not set read-only'); return $r }
    if ($g.IsReadOnly) { $r.Ok = $true; $r.Message = 'was already read-only in Windows; left as it was'; return $r }
    try {
        Set-Disk -Number $Old.Number -IsReadOnly $true -ErrorAction Stop
        Start-Sleep -Milliseconds 300
        $g = Get-Disk -Number $Old.Number -ErrorAction Stop
        if ($g.IsReadOnly) { $r.Ok = $true; $r.Changed = $true; $r.Message = 'set read-only in Windows for this job; it is set back when the job ends' }
        else { $r.Message = 'Windows did not keep the read-only setting on disk ' + $Old.Number }
    } catch { $r.Message = ('could not be set read-only (' + ([string]$_.Exception.Message).Trim().TrimEnd('.') + ')') }
    return $r
}

function Restore-EffigiOldReadOnly {
    # sets the From disk back as it was, when Set-EffigiOldReadOnly changed it. @{ Ok; Message }
    param($State)
    if (-not $State -or -not $State.Changed) { return @{ Ok = $true; Message = 'nothing to set back' } }
    try {
        Set-Disk -Number ([int]$State.Number) -IsReadOnly $false -ErrorAction Stop
        $g = Get-Disk -Number ([int]$State.Number) -ErrorAction Stop
        if (-not $g.IsReadOnly) { return @{ Ok = $true; Message = 'set back: the From disk is writable in Windows again, as it was' } }
        return @{ Ok = $false; Message = ('Disk ' + $State.Number + ' is still read-only in Windows. Set it back with Disk Generalmajor or diskpart (attributes disk clear readonly).') }
    } catch { return @{ Ok = $false; Message = ('Disk ' + $State.Number + ' could not be set back from read-only (' + ([string]$_.Exception.Message).Trim().TrimEnd('.') + '). Set it back with diskpart (attributes disk clear readonly).') } }
}

function Get-EffigiHidden {
    # DI-RM-05, 138B, 1457A: hidden space as Viper reads it (Get-FgHiddenInfo, shared). @{ Checked; Hpa; Dco; NativeSectors; Note }
    # Hpa / Dco in bytes. Checked = the drive answered; Note says why not (or that there is nothing to ask).
    param($Disk)
    if (-not (Get-Command Get-FgHiddenInfo -ErrorAction SilentlyContinue)) { return @{ Checked = $false; Hpa = [uint64]0; Dco = [uint64]0; NativeSectors = [uint64]0; Note = 'Viper''s hidden-space reader is not on this stick' } }
    try { return (Get-FgHiddenInfo $Disk) }
    catch { return @{ Checked = $false; Hpa = [uint64]0; Dco = [uint64]0; NativeSectors = [uint64]0; Note = ('the hidden-space reading failed: ' + ([string]$_.Exception.Message).Trim().TrimEnd('.')) } }
}

function Get-EffigiHiddenLines {
    # the same words for the From card, the window and the report. -> @( @{ Kind = 'ok' | 'warn' | 'info'; Text } )
    param($Hidden, [bool]$IsImage = $false)
    $out = @()
    if (-not $Hidden) { return $out }
    if ([uint64]$Hidden.Hpa -gt 0) { $out += @{ Kind = 'warn'; Text = ('Hidden space: ' + (Format-EfSize ([double]$Hidden.Hpa)) + ' at the end of this disk (HPA) is NOT in the copy. Press "Unhide it first" to include it; the unhide lasts until you switch the PC off.') } }
    if ([uint64]$Hidden.Dco -gt 0) { $out += @{ Kind = 'warn'; Text = ('Hidden space: ' + (Format-EfSize ([double]$Hidden.Dco)) + ' more (DCO). Effigi cannot unhide this part, so it is NOT in the copy. This is written in the report.') } }
    if ([uint64]$Hidden.Hpa -eq 0 -and [uint64]$Hidden.Dco -eq 0) {
        if ($Hidden.Checked) { $out += @{ Kind = 'ok'; Text = ('No hidden space (HPA / DCO) found' + $(if ($Hidden.Note) { ': ' + $Hidden.Note } else { '' }) + '.') } }
        elseif ($IsImage) { $out += @{ Kind = 'info'; Text = 'An image file has no hidden space to look for.' } }
        else { $out += @{ Kind = 'warn'; Text = ('Hidden space was NOT checked: ' + $Hidden.Note + '.') } }
    }
    return $out
}

function Invoke-EffigiUnhide {
    # 138B: "Unhide it first" (volatile; Viper's code). @{ Ok; Message }
    param($Disk, $Hidden)
    if (-not (Get-Command Invoke-FgUnhideDisk -ErrorAction SilentlyContinue)) { return @{ Ok = $false; Message = 'Viper''s unhide code is not on this stick.' } }
    if (-not $Hidden -or [uint64]$Hidden.Hpa -eq 0) { return @{ Ok = $false; Message = 'This disk has no hidden area (HPA) to unhide.' } }
    return (Invoke-FgUnhideDisk -Number ([int]$Disk.Number) -NativeSectors ([uint64]$Hidden.NativeSectors))
}

function Test-EffigiVerifyOffered {
    # 2528B: "Afterwards, compare the copy with the From disk" (reads the From disk a second time) can run only when the
    # copy ended with nothing unreadable (513B: a failing disk is never read twice). The From side must be readable
    # by us directly, which a qcow2, vmdk or vdi file is not. @{ Ok; Why }
    param($Old, [long]$BadBytes)
    if ($Old.QemuFormat) { return @{ Ok = $false; Why = 'the From file is read through qemu-img, which is compared area by area already' } }
    if ($BadBytes -gt 0) { return @{ Ok = $false; Why = ((Format-EfSize $BadBytes) + ' could not be read, and a disk that fails is never read twice') } }
    return @{ Ok = $true; Why = '' }
}

function Get-EffigiFillArgs {
    # DI-RM-08 (2529A): ddrescue's fill mode, one area: the zero file is written where the map says unreadable
    # ('-' bad, '/' not split, '*' not trimmed), area by area so -o puts it where the area was copied to
    param($Old, $New, $Area, [string]$ZeroFile, [string]$Map)
    return @('-q', '-f', '-b', [string]$Old.SectorSize, '--fill-mode=*/-', '-i', [string]$Area.InPos, '-s', [string]$Area.Size, '-o', [string]$Area.OutPos, $ZeroFile, $New.Device, $Map)
}

function Invoke-EffigiFill {
    # 2529A: zeros in the unreadable spots on a To disk, written when a job ends with unreadable parts left. A later
    # "Go on" that reads a spot overwrites the fill. The fill works on a COPY of the map (fill.map): copy.map stays
    # exactly as the copy left it. The same set of spots is not filled twice (the after-steps may have written there).
    # @{ Ok; Filled (bytes); Runs; Skipped; Message }
    param($Old, $New, $Plan, $Tools, [string]$Map, [string]$Folder, [scriptblock]$Log = { param($s) })
    $r = @{ Ok = $true; Filled = [long]0; Runs = 0; Skipped = $false; Message = '' }
    $bad = @(Get-EffigiBadRuns -Map $Map -DomainFile $Plan.DomainFile)
    if (-not $bad.Count) { $r.Message = 'nothing unreadable: nothing to fill'; return $r }
    $bytes = [long]0; foreach ($b in $bad) { $bytes += ([long]$b[1] - [long]$b[0]) }
    $r.Runs = $bad.Count
    if (-not $New.Device) { $r.Ok = $false; $r.Message = 'the To disk has no name this tool can write to'; return $r }
    $sig = (($bad | ForEach-Object { [string]$_[0] + '-' + [string]$_[1] }) -join ';') + '|' + [string]$New.Size
    $sf = Join-Path $Folder 'fill.json'
    $prev = $null; if (Test-Path -LiteralPath $sf) { try { $prev = Get-Content -LiteralPath $sf -Raw | ConvertFrom-Json } catch { $prev = $null } }
    if ($prev -and [string]$prev.Signature -eq $sig) { $r.Skipped = $true; $r.Filled = $bytes; $r.Message = ((Format-EfSize $bytes) + ' in ' + $bad.Count + ' spots: already filled with zeros by an earlier run'); return $r }
    $zero = Join-Path $Folder 'zero.bin'; [IO.File]::WriteAllBytes($zero, [byte[]](0))
    $fm = Join-Path $Folder 'fill.map'; Copy-Item -LiteralPath $Map -Destination $fm -Force
    $i = 0
    foreach ($a in @($Plan.Areas)) {
        $i++
        $in = @(foreach ($b in $bad) { if ([long]$b[1] -gt [long]$a.InPos -and [long]$b[0] -lt ([long]$a.InPos + [long]$a.Size)) { $b } })
        if (-not $in.Count) { continue }
        $args2 = Get-EffigiFillArgs -Old $Old -New $New -Area $a -ZeroFile $zero -Map $fm
        & $Log ('ddrescue ' + ($args2 -join ' '))
        $x = Invoke-EfNative $Tools.Ddrescue $args2 $Folder
        & $Log ('  fill exit ' + $x.Code + $(if ($x.Text.Trim()) { ': ' + (($x.Text.Trim() -split "`n") | Select-Object -Last 2) -join ' / ' } else { '' }))
        if ($x.Code -ne 0) { $r.Ok = $false; $r.Message = ('ddrescue could not fill the unreadable spots of ' + $a.Name + ' with zeros'); return $r }
    }
    foreach ($x in @($zero, $fm)) { Remove-Item -LiteralPath $x -Force -ErrorAction SilentlyContinue }
    [IO.File]::WriteAllText($sf, (@{ Signature = $sig; At = (Get-Date).ToString('s') } | ConvertTo-Json), (New-Object Text.ASCIIEncoding))
    $r.Filled = $bytes
    $r.Message = ((Format-EfSize $bytes) + ' in ' + $bad.Count + $(if ($bad.Count -eq 1) { ' spot' } else { ' spots' }) + ' filled with zeros on the To disk')
    return $r
}

function Get-EfToolLine([string]$Exe, [string]$Name) {
    # "ddrescue: GNU ddrescue 1.30, sha256 ..." for the report
    if (-not $Exe -or -not (Test-Path -LiteralPath $Exe)) { return ($Name + ': not found') }
    $v = ''; try { $x = Invoke-EfNative $Exe @('--version'); $v = (($x.Out | Where-Object { $_ -match '\S' } | Select-Object -First 1) -as [string]).Trim() } catch { }
    return ($Name + ': ' + $(if ($v) { $v + ', ' } else { '' }) + 'sha256 ' + (Get-FileHash -Algorithm SHA256 -LiteralPath $Exe).Hash)
}

function ConvertTo-EfAscii([string]$s) {
    # the report is plain ASCII (the PE's scripts are): anything else becomes '?'
    if (-not $s) { return '' }
    $sb = New-Object System.Text.StringBuilder
    foreach ($c in $s.ToCharArray()) { if ([int]$c -ge 32 -and [int]$c -lt 127) { [void]$sb.Append($c) } elseif ($c -eq "`n" -or $c -eq "`r" -or $c -eq "`t") { [void]$sb.Append($c) } else { [void]$sb.Append('?') } }
    return $sb.ToString()
}

function New-EffigiReportText {
    # DI-RO-17 and DI-RM-04..08: the job report as text. $Ev is the worker's evidence table:
    #   Notes, Started, Ended, State, Message, Mode, EveryByte, Old, New (disk objects), OldImage, NewImage, ToolLines,
    #   ReadOnly, Restore, Hidden, BadRuns, BadBytes, Copied, Fill, Hashes, HashedBytes, Verify, Folder
    param($Ev)
    $L = New-Object System.Collections.Generic.List[string]
    $disk = {
        param($D, [string]$Image)
        $o = @()
        if ($Image) { $o += ('  Image file:   ' + $Image) } else { $o += ('  Disk number:  ' + $D.Number + ' (Windows)') }
        $o += ('  Model:        ' + $D.Model)
        $o += ('  Serial:       ' + $(if ($D.Serial) { $D.Serial } else { '(none)' }))
        $o += ('  Size:         ' + $D.Size + ' bytes (' + (Format-EfSize $D.Size) + '), ' + $D.SectorSize + '-byte sectors')
        $o += ('  Partitions:   ' + $D.Style + ', ' + @($D.Partitions).Count + ' partition(s)')
        return $o
    }
    $L.Add('EFFIGI COPY REPORT')
    $L.Add('==================')
    $L.Add('Made by Effigi in IanitorPE. This is a plain text file; the numbers are exact.')
    $L.Add('')
    $L.Add('RESULT')
    $L.Add('  State:        ' + $Ev.State + $(if ($Ev.Message) { ' - ' + $Ev.Message } else { '' }))
    $L.Add('  Started:      ' + $Ev.Started)
    $L.Add('  Ended:        ' + $Ev.Ended)
    $L.Add('  Mode:         ' + $(if ($Ev.EveryByte) { 'every byte of the From disk, also its empty space (nothing changed on the copy afterwards)' } else { 'used space only' }))
    $L.Add('')
    $L.Add('NOTES FROM THE PERSON WHO MADE THE COPY')
    if ($Ev.Notes) { foreach ($ln in ((ConvertTo-EfAscii ([string]$Ev.Notes)) -split "`r?`n")) { $L.Add('  ' + $ln) } } else { $L.Add('  (none written)') }
    $L.Add('')
    $L.Add('FROM (the source)')
    foreach ($x in (& $disk $Ev.Old ([string]$Ev.OldImage))) { $L.Add($x) }
    $L.Add('')
    $L.Add('TO (the copy)')
    foreach ($x in (& $disk $Ev.New ([string]$Ev.NewImage))) { $L.Add($x) }
    if ($Ev.New -and $Ev.Old -and [long]$Ev.New.Size -gt [long]$Ev.Old.Size) {
        $L.Add('  Left-over:    the To disk is bigger by ' + ([long]$Ev.New.Size - [long]$Ev.Old.Size) + ' bytes. Those bytes were not written and were left as they were (NIST DI-RO-13).')
    }
    $L.Add('')
    $L.Add('THE FROM DISK WAS NOT CHANGED')
    $L.Add('  Read-only in Windows: ' + $(if ($Ev.ReadOnly) { $Ev.ReadOnly.Message } else { 'not recorded' }))
    if ($Ev.Restore) { $L.Add('  At the end:           ' + $Ev.Restore.Message) }
    $L.Add('')
    $L.Add('HIDDEN SPACE ON THE FROM DISK (HPA / DCO)')
    $hl = @(Get-EffigiHiddenLines $Ev.Hidden ([bool]($Ev.OldImage)))
    if (-not $hl.Count) { $L.Add('  not recorded') }
    foreach ($h in $hl) { $L.Add('  ' + $h.Text) }
    if ($Ev.Hidden -and $Ev.Unhidden) { $L.Add('  The HPA was unhidden before the copy, so it is part of the From disk as copied.') }
    $L.Add('  What was and was not reached: the copy holds the From disk as Windows showed it at the start of the job' + $(if ($Ev.Hidden -and ([uint64]$Ev.Hidden.Hpa -gt 0 -or [uint64]$Ev.Hidden.Dco -gt 0) -and -not $Ev.Unhidden) { '; the hidden space named above is NOT in it.' } else { '.' }))
    $L.Add('')
    $L.Add('UNREADABLE PARTS OF THE FROM DISK')
    if ([long]$Ev.BadBytes -eq 0) { $L.Add('  none: every byte that was to be copied was read.') }
    else {
        $L.Add('  ' + $Ev.BadBytes + ' bytes (' + (Format-EfSize ([double]$Ev.BadBytes)) + ') in ' + @($Ev.BadRuns).Count + ' area(s). Byte positions on the From disk, start to end:')
        $n = 0
        foreach ($b in @($Ev.BadRuns)) { $n++; if ($n -gt 200) { $L.Add('  ... and ' + (@($Ev.BadRuns).Count - 200) + ' more (the full list is in unreadable-areas.txt in the copy folder)'); break }; $L.Add(('  {0} to {1} ({2} bytes)' -f $b[0], $b[1], ([long]$b[1] - [long]$b[0]))) }
    }
    $L.Add('  Fill on the copy: ' + $(if ($Ev.Fill) { $Ev.Fill.Message } else { 'not recorded' }))
    $L.Add('')
    $L.Add('HASHES OF THE COPY')
    if ($Ev.Hashes -and $Ev.Hashes.Ok) {
        $L.Add('  Read once from the To side after the copy: the first ' + $Ev.Hashes.Bytes + ' bytes (the whole copy).')
        $L.Add('  SHA-256: ' + $Ev.Hashes.Sha256)
        $L.Add('  MD5:     ' + $(if ($Ev.Hashes.Md5) { $Ev.Hashes.Md5 } else { '(not available on this PC)' }))
    } elseif ($Ev.EveryByte) { $L.Add('  not made: ' + $(if ($Ev.Hashes) { $Ev.Hashes.Message } else { 'the job did not reach that step' })) }
    else { $L.Add('  not made: a used-space copy is a repair copy, not an evidence copy.') }
    $L.Add('')
    $L.Add('SECOND READ (compare the copy with the From disk)')
    $L.Add('  ' + $(if ($Ev.Verify) { $Ev.Verify.Message } else { 'not asked for' }))
    $L.Add('')
    if ($Ev.Ewf) {
        $L.Add('THE E01 FILE (the copy was packed into it; the raw working copy was deleted afterwards)')
        foreach ($x in @(Get-EffigiEwfReportLines $Ev.Ewf)) { $L.Add($x) }
        $L.Add('')
    }
    $L.Add('TOOLS')
    foreach ($t in @($Ev.ToolLines)) { $L.Add('  ' + $t) }
    $L.Add('')
    $L.Add('STATED DIFFERENCES FROM THE NIST SPECIFICATION (Digital Data Acquisition Tool, 2004 draft)')
    $L.Add('  DI-RO-14: a To disk smaller than the From disk is refused; Effigi does not make a cut-off copy.')
    $L.Add('  DI-RO-04, 07, 10, 12, 16 (split images, a second destination, a part of a disk, cylinder-aligned clones, hashes per block): not offered.')
    $L.Add('')
    $L.Add('The full step-by-step log of this job: effigi.log in the copy folder.')
    return (($L -join "`r`n") + "`r`n")
}

function Write-EffigiReport {
    # saves the report as text: in the copy folder, beside an image file, and in the stick's logs (the folder beside the
    # copies folder). Returns the copy folder's path. Each run keeps its own file (a copy that is gone on with gets a new one).
    param($Ev, [string]$Folder, [string]$CopiesRoot = '', [string]$Image = '')
    $txt = New-EffigiReportText $Ev
    $enc = New-Object Text.ASCIIEncoding
    $stamp = (Get-Date -Format 'yyyyMMdd-HHmmss')
    $main = Join-Path $Folder ('effigi-report-' + $stamp + '.txt')
    [IO.File]::WriteAllText($main, (ConvertTo-EfAscii $txt), $enc)
    if ($Image -and (Test-Path -LiteralPath (Split-Path -Parent $Image))) { try { [IO.File]::WriteAllText(($Image + '.effigi-report.txt'), (ConvertTo-EfAscii $txt), $enc) } catch { } }
    if ($CopiesRoot) {
        try {
            $logs = Join-Path (Split-Path -Parent $CopiesRoot) 'logs'
            if (-not (Test-Path -LiteralPath $logs)) { New-Item -ItemType Directory -Force -Path $logs | Out-Null }
            [IO.File]::WriteAllText((Join-Path $logs ('effigi-report-' + $stamp + '-' + (Split-Path -Leaf $Folder) + '.txt')), (ConvertTo-EfAscii $txt), $enc)
        } catch { }
    }
    return $main
}

# ---------------------------------------------------------------------------
# E01 / Ex01 (Expert Witness, EnCase), 9 Dec 2026: 2531A step 3, 2538A, 2539B. The tools are our own build of libewf
# 20260924 from source (effigi\source\BUILD.txt, its libewf section): ewfacquire packs a raw file into an E01, ewfexport unpacks one,
# ewfverify reads one back, ewfinfo tells what is in one. They are msys programs and take /cygdrive/c/... paths only
# (libewf reads C:\... as a relative name: tested 9 Dec). An E01 is recognised by its first bytes, never by its
# ending alone. Tested: the file itself stores MD5 only; SHA-256 is worked out and goes in the report.
# A disk becomes an E01 by way of a raw working copy (ddrescue as always), which is then packed (Erlend, 9 Dec).
# An E01 as the From image is unpacked to a raw working file first (2542A's way).
# ---------------------------------------------------------------------------

$script:EfEwfDir = ''
$script:EfNoEwf = 'The E01 programs (ewfacquire, ewfexport, ewfverify, ewfinfo) are missing from this stick, so E01 files cannot be used. Make the stick again with the Ianitor builder.'
$script:EfEwfOneFile = [long]1125899906842624   # "one file": a segment size no disk reaches (1 PiB; tested 9 Dec)
$script:EfEwfSegments = [ordered]@{ '650 MiB' = [long]681574400; '2 GiB' = [long]2147483648; '4 GiB' = [long]4294967296; 'One file' = $script:EfEwfOneFile }

function Set-EffigiEwf([string]$Dir) { $script:EfEwfDir = $Dir }

function Get-EffigiEwfTools {
    # where the four E01 programs are: the folder set with Set-EffigiEwf, else beside this file (effigi\, where
    # ddrescue and msys-2.0.dll are). @{ Ok; Dir; Acquire; Export; Verify; Info }
    $t = [ordered]@{ Ok = $false; Dir = ''; Acquire = ''; Export = ''; Verify = ''; Info = '' }
    foreach ($d in @($script:EfEwfDir, (Join-Path $PSScriptRoot 'effigi'), (Join-Path $PSScriptRoot 'effigi\ewf'))) {
        if (-not $d -or -not (Test-Path -LiteralPath (Join-Path $d 'ewfacquire.exe'))) { continue }
        $all = $true
        foreach ($k in @(@('Acquire', 'ewfacquire.exe'), @('Export', 'ewfexport.exe'), @('Verify', 'ewfverify.exe'), @('Info', 'ewfinfo.exe'))) {
            $p = Join-Path $d $k[1]
            if (Test-Path -LiteralPath $p) { $t[$k[0]] = (Get-Item -LiteralPath $p).FullName } else { $all = $false }
        }
        if ($all) { $t.Ok = $true; $t.Dir = (Get-Item -LiteralPath $d).FullName; break }
    }
    return [pscustomobject]$t
}

function ConvertTo-EfMsysPath([string]$Path) {
    # C:\a\b -> /cygdrive/c/a/b, the only kind of full path libewf's programs open. '' = no drive letter (a share).
    $full = ''; try { $full = [IO.Path]::GetFullPath($Path) } catch { return '' }
    if ($full -notmatch '^([A-Za-z]):\\(.*)$') { return '' }
    return ('/cygdrive/' + $Matches[1].ToLowerInvariant() + '/' + ($Matches[2] -replace '\\', '/'))
}

function Get-EfHeaderKind([string]$Path) {
    # what a file IS by its first eight bytes, whatever its name says: e01 | ex01 | l01 | lx01 | '' (none of these).
    # (qemu-img calls an E01 "raw" without complaint: FORMATS.md, tested 9 Dec.) Never opens a disk (\\.\...).
    if (-not $Path -or $Path.StartsWith('\\.\')) { return '' }
    # 2536B: also Parallels (hdd), QED, qcow v1, bochs and cloop by their first bytes, and an Apple .dmg by its trailer
    # (the last 512 bytes start with "koly"); an encrypted dmg is 'dmg-encrypted'. A qcow2 file is NOT looked at here.
    $b = New-Object byte[] 512; $n = 0; $tail = $null
    try {
        if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return '' }
        $fs = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
        try {
            $n = $fs.Read($b, 0, 512)
            if ($fs.Length -ge 1024) { $tail = New-Object byte[] 512; [void]$fs.Seek(-512, 'End'); if ($fs.Read($tail, 0, 512) -ne 512) { $tail = $null } }
        } finally { $fs.Close() }
    } catch { return '' }
    if ($n -lt 8) { return '' }
    # 2544A: a Macrium Reflect X file ends in MACRIUM_FILE; it STARTS with a zstd frame, so this comes before the zstd test
    if ($tail -and [Text.Encoding]::ASCII.GetString($tail, 500, 12) -ceq 'MACRIUM_FILE') { return 'mrimgx' }
    # 2541A: gzip (1F 8B 08), xz (FD 37 7A 58 5A 00) and zstd (28 B5 2F FD) by their first bytes, under any name
    if ($b[0] -eq 0x1F -and $b[1] -eq 0x8B -and $b[2] -eq 0x08) { return 'gz' }
    if ($b[0] -eq 0xFD -and $b[1] -eq 0x37 -and $b[2] -eq 0x7A -and $b[3] -eq 0x58 -and $b[4] -eq 0x5A -and $b[5] -eq 0) { return 'xz' }
    if ($b[0] -eq 0x28 -and $b[1] -eq 0xB5 -and $b[2] -eq 0x2F -and $b[3] -eq 0xFD) { return 'zst' }
    $a = [Text.Encoding]::ASCII
    switch (([BitConverter]::ToString($b, 0, 8)) -replace '-', '') {
        '455646090D0AFF00' { return 'e01' }
        '455646320D0A8100' { return 'ex01' }
        '4C5646090D0AFF00' { return 'l01' }
        '4C4546320D0A8100' { return 'lx01' }
    }
    if ($n -ge 16) {
        $h16 = $a.GetString($b, 0, 16)
        if ($h16 -ceq 'WithoutFreeSpace' -or $h16 -ceq 'WithouFreSpacExt') { return 'hdd' }
    }
    if ($b[0] -eq 0x51 -and $b[1] -eq 0x45 -and $b[2] -eq 0x44 -and $b[3] -eq 0) { return 'qed' }
    if ($b[0] -eq 0x51 -and $b[1] -eq 0x46 -and $b[2] -eq 0x49 -and $b[3] -eq 0xFB -and $b[4] -eq 0 -and $b[5] -eq 0 -and $b[6] -eq 0 -and $b[7] -eq 1) { return 'qcow' }   # version 1 (qcow2 is 2 or 3)
    if ($n -ge 64 -and $a.GetString($b, 0, 22) -ceq 'Bochs Virtual HD Image') { return 'bochs' }
    if ($n -ge 80 -and $a.GetString($b, 0, 37) -ceq ('#!/bin/sh' + "`n" + '#V2.0 Format' + "`n" + 'modprobe cloop')) { return 'cloop' }
    if ($tail -and $a.GetString($tail, 0, 4) -ceq 'koly') {
        if ($a.GetString($b, 0, 8) -ceq 'encrcdsa') { return 'dmg-encrypted' }
        return 'dmg'
    }
    return ''
}

function Get-EfSourceFormat([string]$Path) {
    # the format of a file that is READ: an E01, Ex01, Parallels, dmg, QED, qcow v1, bochs or cloop by its bytes under
    # any name, else by the name. An encrypted dmg is kept as 'dmg' (Get-EffigiImageInfo says why it cannot be read).
    if (Test-EfCzDir $Path) { return 'clonezilla' }   # 2543A: a folder with partclone images
    $k = Get-EfHeaderKind $Path
    if ($k -in $script:EfEwf -or $k -in $script:EfByHeader -or $k -in $script:EfPacked) { return $k }
    if ($k -eq 'dmg-encrypted') { return 'dmg' }
    return (Get-EfImageFormat $Path)
}

function Get-EfEwfSaid([string]$Text) {
    # what an E01 program printed, in plain words: the hashes, and the reason when it failed. Bad = it could not read
    # some of the data: libewf's programs say so, go on without it and may still end with code 0 (ewfexport does).
    $r = @{ Md5 = ''; Sha256 = ''; StoredMd5 = ''; Why = ''; Bad = [bool]($Text -match 'Sector validation errors:|Read errors during export:|Errors reading device:') }
    if ($Text -match 'MD5 hash calculated over data:\s+([0-9a-fA-F]{32})') { $r.Md5 = $Matches[1].ToLowerInvariant() }
    if ($Text -match 'SHA256 hash calculated over data:\s+([0-9a-fA-F]{64})') { $r.Sha256 = $Matches[1].ToLowerInvariant() }
    if ($Text -match 'MD5 hash stored in file:\s+([0-9a-fA-F]{32})') { $r.StoredMd5 = $Matches[1].ToLowerInvariant() }
    if ($Text -match 'missing segment file') { $r.Why = 'a part of this E01 is missing (its files .E01, .E02 and so on must all sit in the same folder)' }
    elseif ($Text -match 'Sector validation errors|Read errors during export') { $r.Why = 'the E01 is damaged: some of its blocks fail their own checksum' }
    elseif ($Text -match 'Errors reading device') { $r.Why = 'some of what was to go into it could not be read' }
    elseif ($Text -match 'invalid filenames|no such file') { $r.Why = 'the file could not be opened' }
    else {
        $l = @(($Text -replace "`r", '') -split "`n" | Where-Object { $_ -match '\S' -and $_ -notmatch '^(ewf\w+ \d+|Status:|\s)' })
        if ($l.Count) { $r.Why = ([string]$l[0]).Trim().TrimEnd('.') }
    }
    return $r
}

function Get-EffigiEwfInfo {
    # what ewfinfo says about an E01 / Ex01: @{ Ok; Message; DiskSize; SectorSize; Md5; FormatText; Compression; Case;
    # Evidence; Examiner; Description; Notes; Acquired; Software }. NOT proof that every part is there: ewfinfo answers
    # with parts missing (tested 9 Dec); reading it (ewfexport, ewfverify) is the proof.
    param([Parameter(Mandatory = $true)][string]$Path)
    $i = @{ Ok = $false; Message = ''; DiskSize = [long]0; SectorSize = 512; Md5 = ''; FormatText = ''; Compression = ''; Case = ''; Evidence = ''
            Examiner = ''; Description = ''; Notes = ''; Acquired = ''; Software = '' }
    $t = Get-EffigiEwfTools
    if (-not $t.Ok) { $i.Message = $script:EfNoEwf; return $i }
    $mp = ConvertTo-EfMsysPath $Path
    if (-not $mp) { $i.Message = 'An E01 must be on a drive with a letter (not a network share).'; return $i }
    $r = Invoke-EfNative $t.Info @($mp)
    if ($r.Code -ne 0) { $i.Message = ('This E01 cannot be read: ' + (Get-EfEwfSaid $r.Text).Why + '.'); return $i }
    $map = @{ 'Case number' = 'Case'; 'Evidence number' = 'Evidence'; 'Examiner name' = 'Examiner'; 'Description' = 'Description'; 'Notes' = 'Notes'
              'Acquisition date' = 'Acquired'; 'Software version used' = 'Software'; 'File format' = 'FormatText'; 'Compression level' = 'Compression'; 'MD5' = 'Md5' }
    foreach ($ln in $r.Out) {
        if ($ln -notmatch '^\s+([A-Za-z0-9 ]+?):\s*(.*)$') { continue }
        $k = $Matches[1].Trim(); $v = $Matches[2].Trim()
        if ($map.ContainsKey($k)) { $i[$map[$k]] = $v }
        elseif ($k -eq 'Bytes per sector') { $i.SectorSize = [int]$v }
        elseif ($k -eq 'Media size' -and $v -match '\((\d+) bytes\)') { $i.DiskSize = [long]$Matches[1] }
    }
    $i.Md5 = ([string]$i.Md5).ToLowerInvariant()
    $i.Ok = ($i.DiskSize -gt 0)
    if (-not $i.Ok) { $i.Message = 'This E01 holds no disk Effigi can read.' }
    return $i
}

function Read-EfEwfBytes([string]$Path, [long]$Offset, [int]$Count) {
    # bytes of the disk inside an E01 / Ex01, read by ewfexport into a small temporary file
    $t = Get-EffigiEwfTools; if (-not $t.Ok) { throw $script:EfNoEwf }
    $base = Join-Path ([IO.Path]::GetTempPath()) ('effigi-ewf-' + [guid]::NewGuid().ToString('N'))
    try {
        $r = Invoke-EfNative $t.Export @('-u', '-q', '-f', 'raw', '-o', [string]$Offset, '-B', [string]$Count, '-t', (ConvertTo-EfMsysPath $base), (ConvertTo-EfMsysPath $Path))
        if ($r.Code -ne 0 -or (Get-EfEwfSaid $r.Text).Bad -or -not (Test-Path -LiteralPath ($base + '.raw'))) { throw ('The E01 ' + $Path + ' could not be read: ' + (Get-EfEwfSaid $r.Text).Why + '.') }
        return ,([IO.File]::ReadAllBytes($base + '.raw'))
    } finally { foreach ($x in @('.raw', '.raw.info')) { if (Test-Path -LiteralPath ($base + $x)) { Remove-Item -LiteralPath ($base + $x) -Force -ErrorAction SilentlyContinue } } }
}

function Get-EffigiEwfSegments([string]$First) {
    # every file of one E01 / Ex01: name.E01, .E02 ... (.Ex01, .Ex02 ...), in order. $First need not exist.
    $dir = Split-Path -Parent $First; $base = [IO.Path]::GetFileNameWithoutExtension($First)
    # .E01 to .E99, then .EAA to .EZZ (776 parts; beyond that libewf goes on with .FAA, which Effigi does not follow)
    $rx = $(if ((Get-EfImageFormat $First) -eq 'ex01') { '^\.Ex(\d\d|[A-Z]{2})$' } else { '^\.E(\d\d|(?!XE)[A-Z]{2})$' })
    if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { return @() }
    return @(Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue | Where-Object { $_.BaseName -eq $base -and $_.Extension -match $rx } | Sort-Object Name | ForEach-Object { $_.FullName })
}

function Get-EffigiEwfWorkingPath([string]$First) {
    # the raw working copy a job fills before it is packed into the E01 at $First (deleted once the E01 is proved)
    $full = [IO.Path]::GetFullPath($First)
    return [IO.Path]::Combine([IO.Path]::GetDirectoryName($full), ([IO.Path]::GetFileNameWithoutExtension($full) + '.effigi-working.img'))
}

function ConvertTo-EfEwfText([string]$s, [int]$Max = 200) {
    # a text box's words as one ASCII line that is safe inside a quoted argument
    $x = ((ConvertTo-EfAscii ([string]$s)) -replace '[\r\n\t]+', ' / ' -replace '"', "'").Trim().Trim('/').Trim()
    if ($x.EndsWith('\')) { $x += ' ' }
    if ($x.Length -gt $Max) { $x = $x.Substring(0, $Max) }
    return $x
}

function Get-EffigiEwfPackArgs {
    # ewfacquire: a raw file into an E01 (encase6) or Ex01 (encase7-v2). -Opt: @{ Compression none|fast|best;
    # SegmentBytes; Case; Evidence; Examiner; Description; Notes } (2538A: none required; 2539B). One string, quoted,
    # for Start-Process: an empty box must still be passed (as ""), or libewf writes its own filler word.
    param([Parameter(Mandatory = $true)][string]$From, [Parameter(Mandatory = $true)][string]$To, $Opt, [int]$SectorSize = 512)
    $comp = [string]$Opt.Compression; if ($comp -notin @('none', 'fast', 'best')) { $comp = 'fast' }
    $seg = [long]0; try { $seg = [long]$Opt.SegmentBytes } catch { }
    if ($seg -lt 1MB) { $seg = [long]2147483648 }
    $full = [IO.Path]::GetFullPath($To)
    $target = [IO.Path]::Combine([IO.Path]::GetDirectoryName($full), [IO.Path]::GetFileNameWithoutExtension($full))
    $q = { param([string]$v) '"' + $v + '"' }
    $a = @('-u', '-f', $(if ((Get-EfImageFormat $To) -eq 'ex01') { 'encase7-v2' } else { 'encase6' }), '-c', ('deflate:' + $comp), '-d', 'sha256',
           '-m', 'fixed', '-M', 'physical', '-P', [string]$SectorSize, '-S', [string]$seg)
    foreach ($k in @(@('-C', 'Case'), @('-E', 'Evidence'), @('-e', 'Examiner'), @('-D', 'Description'), @('-N', 'Notes'))) {
        $a += @($k[0], (& $q (ConvertTo-EfEwfText ([string]$Opt.($k[1])) $(if ($k[1] -eq 'Notes') { 1000 } else { 200 }))))
    }
    $a += @('-t', (& $q (ConvertTo-EfMsysPath $target)), (& $q (ConvertTo-EfMsysPath $From)))
    return ($a -join ' ')
}

function Get-EffigiEwfVerifyArgs([string]$First) { return ('-d sha256 "' + (ConvertTo-EfMsysPath $First) + '"') }

function Get-EffigiEwfUnpackArgs([string]$First, [string]$ToRaw) {
    # ewfexport: the whole disk inside an E01 into ONE raw file. $ToRaw must end in .raw (ewfexport adds that itself).
    $base = $ToRaw.Substring(0, $ToRaw.Length - 4)
    return ('-u -f raw -S ' + $script:EfEwfOneFile + ' -t "' + (ConvertTo-EfMsysPath $base) + '" "' + (ConvertTo-EfMsysPath $First) + '"')
}

function Start-EffigiEwf {
    # starts one of the E01 programs hidden; the worker polls it (as for qemu-img). Output to <OutBase>.out.txt / .err.txt
    param([string]$Exe, [string]$ArgLine, [string]$OutBase)
    $p = Start-Process -FilePath $Exe -ArgumentList $ArgLine -NoNewWindow -PassThru -RedirectStandardOutput ($OutBase + '.out.txt') -RedirectStandardError ($OutBase + '.err.txt')
    $null = $p.Handle
    return $p
}

function Read-EffigiEwfPct([string]$OutBase) {
    # the last "Status: at 42%" or "Status: at 8.3%" an E01 program printed, 0..100. ewfexport prints it on stderr.
    foreach ($x in @('.out.txt', '.err.txt')) {
        $t = ''; try { $fs = [IO.File]::Open(($OutBase + $x), 'Open', 'Read', 'ReadWrite'); try { $t = (New-Object IO.StreamReader($fs)).ReadToEnd() } finally { $fs.Close() } } catch { continue }
        $m = [regex]::Matches($t, 'Status: at (\d+(?:\.\d+)?)%')
        if ($m.Count) { return [double]$m[$m.Count - 1].Groups[1].Value }
    }
    return 0.0
}

function Get-EffigiEwfNeed {
    # the room an E01 may take, in bytes: without compression the whole disk; with it, at most the data that goes in
    # (-DataBytes, what the raw copy holds), each plus 1 % and 1 MiB for its tables. An upper bound, never too little.
    param([long]$DiskSize, [long]$DataBytes = -1, [string]$Compression = 'fast')
    $d = $DiskSize; if ($Compression -ne 'none' -and $DataBytes -ge 0 -and $DataBytes -lt $DiskSize) { $d = $DataBytes }
    return [long]($d + [math]::Ceiling($d / 100) + 1MB)
}

function Get-EfEwfToolLine([string]$Exe) {
    if (-not $Exe -or -not (Test-Path -LiteralPath $Exe)) { return 'not found' }
    $v = ''; try { $v = ([string](@((Invoke-EfNative $Exe @('-V')).Out | Where-Object { $_ -match '\S' })[0])).Trim() } catch { }
    return ($v + ', sha256 ' + (Get-FileHash -Algorithm SHA256 -LiteralPath $Exe).Hash)
}

function Get-EffigiEwfReportLines {
    # the E01 part of a report. $R: @{ First; Files; Bytes; Kind e01|ex01; Info (Get-EffigiEwfInfo); Compression;
    # SegmentBytes; Md5; Sha256; Verified; From; ToolLines }
    param($R)
    $L = @()
    $L += ('  File:           ' + $R.First + $(if (@($R.Files).Count -gt 1) { ' and ' + (@($R.Files).Count - 1) + ' more part(s), to ' + [IO.Path]::GetFileName([string]@($R.Files)[-1]) } else { '' }))
    $L += ('  Size on disk:   ' + $R.Bytes + ' bytes (' + (Format-EfSize ([double]$R.Bytes)) + ') in ' + @($R.Files).Count + ' file(s)')
    $L += ('  Format:         ' + $(if ($R.Kind -eq 'ex01') { 'Ex01 (EnCase 7, version 2). EXPERIMENTAL: libewf calls its Ex01 writing work in progress.' } else { 'E01 (EnCase 6)' }))
    $L += ('  Made from:      ' + $R.From)
    $L += ('  Compression:    ' + $R.Compression + '; parts of at most ' + $(if ([long]$R.SegmentBytes -ge $script:EfEwfOneFile) { 'any size (one file)' } else { (Format-EfSize ([double]$R.SegmentBytes)) }))
    $L += ('  Disk inside:    ' + $R.Info.DiskSize + ' bytes, ' + $R.Info.SectorSize + '-byte sectors')
    $none = '(left empty)'
    $L += ('  Case number:    ' + $(if ($R.Info.Case) { $R.Info.Case } else { $none }))
    $L += ('  Evidence number: ' + $(if ($R.Info.Evidence) { $R.Info.Evidence } else { $none }))
    $L += ('  Examiner:       ' + $(if ($R.Info.Examiner) { $R.Info.Examiner } else { $none }))
    $L += ('  Description:    ' + $(if ($R.Info.Description) { $R.Info.Description } else { $none }))
    $L += ('  Notes:          ' + $(if ($R.Info.Notes) { $R.Info.Notes } else { $none }))
    $L += '  (These five are stored inside the E01, as read back from it.)'
    $L += ('  MD5, stored inside the E01:  ' + $(if ($R.Info.Md5) { $R.Info.Md5 } else { '(none)' }))
    $L += ('  SHA-256 of the disk inside:  ' + $R.Sha256 + ' (in this report only: the E01 format as libewf writes it stores MD5 alone)')
    $L += ('  Checked:        ' + $R.Verified)
    foreach ($t in @($R.ToolLines)) { $L += ('  Tool:           ' + $t) }
    return $L
}

function New-EffigiEwfReportText {
    # the text report that goes beside every E01 Effigi makes (2538A): what is inside, the hashes, how it was checked
    param($R, [string]$Started = '', [string]$Ended = '')
    $L = @('EFFIGI E01 REPORT', '=================', 'Made by Effigi in IanitorPE. This is a plain text file; the numbers are exact.', '')
    if ($Started) { $L += ('  Started:        ' + $Started) }
    if ($Ended) { $L += ('  Ended:          ' + $Ended) }
    $L += @(Get-EffigiEwfReportLines $R)
    $L += ''
    $L += 'The E01 tools are libewf 20260924, built from source by the Ianitor project (its author marks the release experimental).'
    return (ConvertTo-EfAscii ((($L -join "`r`n") + "`r`n")))
}

# ---------------------------------------------------------------------------
# Compressed raw images (2540B step 3; 2541A, 2542A; 9 Dec 2026)
# Read: gzip (.NET's GZipStream, no program), xz and zstd (xz.exe / zstd.exe, run hidden, their stdout read as a
# stream). Known by their first bytes, not by the ending alone. A compressed From image is unpacked into a temporary
# raw file by the worker (after the room check), checked, used and deleted. Written: zstd only, as a result: the disk
# goes into a raw file as for any .img, which is then packed (zstd -T0), read back whole (the decompressed bytes
# hashed and compared with the raw file's hash) and the raw working file is deleted (the E01 way).
# No C# (the PE has no compiler for Add-Type): plain .NET calls; an all-zero 1 MiB chunk is skipped with two Linq
# calls instead of a byte loop.
# ---------------------------------------------------------------------------

$script:EfPackDir = ''
$script:EfNoZstd = 'zstd.exe is missing from this stick, so .zst files cannot be read or made. Make the stick again with the Ianitor builder.'
$script:EfNoXz = 'xz.exe is missing from this stick, so .xz files cannot be read. Make the stick again with the Ianitor builder.'
$script:EfPackLevels = [ordered]@{ fast = 1; normal = 3; best = 19 }   # the zstd level behind each button
$script:EfPackSizeCache = @{}

function Set-EffigiPack([string]$Dir) { $script:EfPackDir = $Dir }

function Get-EffigiPackTools {
    # where zstd.exe and xz.exe are: the folder set with Set-EffigiPack, else beside this file (effigi\, effigi\pack).
    # '' = not there. (gzip needs no program.)
    $t = [ordered]@{ Dir = ''; Zstd = ''; Xz = '' }
    foreach ($d in @($script:EfPackDir, (Join-Path $PSScriptRoot 'effigi'), (Join-Path $PSScriptRoot 'effigi\pack'))) {
        if (-not $d) { continue }
        foreach ($k in @(@('Zstd', 'zstd.exe'), @('Xz', 'xz.exe'))) {
            if ($t[$k[0]]) { continue }
            $p = Join-Path $d $k[1]
            if (Test-Path -LiteralPath $p) { $t[$k[0]] = (Get-Item -LiteralPath $p).FullName; if (-not $t.Dir) { $t.Dir = (Get-Item -LiteralPath $d).FullName } }
        }
    }
    return [pscustomobject]$t
}

function Get-EfPackedMagicText([string]$Kind) {
    return @{ gz = 'a gzip file starts with the bytes 1F 8B 08'; xz = 'an xz file starts with FD 37 7A 58 5A 00'; zst = 'a zstd file starts with 28 B5 2F FD' }[$Kind]
}

function Open-EfPackedStream {
    # the decompressed bytes of a gzip / xz / zstd file as a stream: @{ Stream; File; Proc }. Throws the reason.
    param([string]$Path, [string]$Kind)
    if ($Kind -eq 'gz') {
        $fs = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
        try { $gz = New-Object IO.Compression.GZipStream($fs, [IO.Compression.CompressionMode]::Decompress) } catch { $fs.Close(); throw }
        return @{ Stream = $gz; File = $fs; Proc = $null }
    }
    $t = Get-EffigiPackTools
    $exe = $(if ($Kind -eq 'zst') { $t.Zstd } else { $t.Xz })
    if (-not $exe) { throw $(if ($Kind -eq 'zst') { $script:EfNoZstd } else { $script:EfNoXz }) }
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.Arguments = $(if ($Kind -eq 'zst') { '-d -c -q --long=31 -- "' + $Path + '"' } else { '-d -c -q -- "' + $Path + '"' })
    $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
    $p = [Diagnostics.Process]::Start($psi)
    return @{ Stream = $p.StandardOutput.BaseStream; File = $null; Proc = $p }
}

function Close-EfPackedStream {
    # closes what Open-EfPackedStream opened. -Abort: the reading stopped early (the program is ended). @{ Code; Err }
    param($S, [switch]$Abort)
    $r = @{ Code = 0; Err = '' }
    try { $S.Stream.Close() } catch { }
    if ($S.File) { try { $S.File.Close() } catch { } }
    if ($S.Proc) {
        $p = $S.Proc
        try { if (-not $p.HasExited) { if ($Abort) { $p.Kill() } else { [void]$p.WaitForExit(5000); if (-not $p.HasExited) { $p.Kill() } } } } catch { }
        try { $p.WaitForExit() } catch { }
        try { $r.Code = $p.ExitCode } catch { }
        try { $r.Err = ([string]$p.StandardError.ReadToEnd()).Trim() } catch { }
        try { $p.Dispose() } catch { }
    }
    return $r
}

function Read-EfPackedBytes([string]$Path, [long]$Offset, [int]$Count) {
    # bytes of the disk inside a gzip / xz / zstd file, from its start: the stream is read as far as needed and then
    # ended. Far into a big image this would mean unpacking it all, so it is refused beyond 512 MiB.
    $kind = Get-EfSourceFormat $Path
    if ($Offset + $Count -gt 536870912) { throw 'That part of a compressed image is too far in to read without unpacking it.' }
    $s = Open-EfPackedStream $Path $kind
    try {
        $skip = $Offset; $tmp = New-Object byte[] 1048576
        while ($skip -gt 0) { $r = $s.Stream.Read($tmp, 0, [int][math]::Min($skip, $tmp.Length)); if ($r -le 0) { return ,(New-Object byte[] 0) }; $skip -= $r }
        $out = New-Object byte[] $Count; $n = 0
        while ($n -lt $Count) { $r = $s.Stream.Read($out, $n, $Count - $n); if ($r -le 0) { break }; $n += $r }
        if ($n -lt $Count) { $c = New-Object byte[] $n; [Array]::Copy($out, $c, $n); $out = $c }
        return ,$out
    } finally { [void](Close-EfPackedStream $s -Abort) }
}

function New-EfUnpack {
    # a reading pass over a stream: into a file ($Dst, all-zero 1 MiB chunks left as holes) and/or its SHA-256
    param($Src, $Dst = $null, [bool]$Hash = $true)
    return @{ Src = $Src; Dst = $Dst; Sha = $(if ($Hash) { [Security.Cryptography.SHA256]::Create() } else { $null })
              Buf = (New-Object byte[] 1048576); Longs = (New-Object long[] 131072); Done = [long]0; Pending = [long]0; Eof = $false }
}

function Step-EfUnpack($U, [long]$Max) {
    # reads about $Max more bytes (1 MiB at a time); $U.Done counts the bytes read so far
    $start = [long]$U.Done
    while (-not $U.Eof -and ([long]$U.Done - $start) -lt $Max) {
        $n = 0
        while ($n -lt $U.Buf.Length) { $r = $U.Src.Read($U.Buf, $n, $U.Buf.Length - $n); if ($r -le 0) { $U.Eof = $true; break }; $n += $r }
        if ($n -eq 0) { break }
        if ($U.Sha) { [void]$U.Sha.TransformBlock($U.Buf, 0, $n, $null, 0) }
        if ($U.Dst) {
            $zero = $false
            if ($n -eq $U.Buf.Length) {
                [Buffer]::BlockCopy($U.Buf, 0, $U.Longs, 0, $n)
                $zero = (([Linq.Enumerable]::Max([long[]]$U.Longs) -eq 0) -and ([Linq.Enumerable]::Min([long[]]$U.Longs) -eq 0))
            }
            if ($zero) { $U.Pending = [long]$U.Pending + $n }
            else {
                if ([long]$U.Pending -gt 0) { [void]$U.Dst.Seek([long]$U.Pending, [IO.SeekOrigin]::Current); $U.Pending = [long]0 }
                $U.Dst.Write($U.Buf, 0, $n)
            }
        }
        $U.Done = [long]$U.Done + $n
    }
}

function Complete-EfUnpack($U) {
    # the end of a pass: the file gets its length; returns the SHA-256 ('' when no hash was asked for)
    $h = ''
    if ($U.Sha) { [void]$U.Sha.TransformFinalBlock((New-Object byte[] 0), 0, 0); $h = ([BitConverter]::ToString($U.Sha.Hash) -replace '-', '').ToLowerInvariant() }
    if ($U.Dst) { $U.Dst.SetLength([long]$U.Done); $U.Dst.Flush() }
    return $h
}

function Invoke-EfStreamPass {
    # runs a pass to its end: -OnProgress gets the bytes read so far; -ShouldStop true = stop (returns $false)
    param($U, [scriptblock]$OnProgress, [scriptblock]$ShouldStop)
    while (-not $U.Eof) {
        Step-EfUnpack $U 33554432
        if ($OnProgress) { & $OnProgress ([long]$U.Done) }
        if ($ShouldStop -and (& $ShouldStop)) { return $false }
    }
    return $true
}

function Get-EfPackReason([string]$Kind, $Closed, [string]$Fallback) {
    $e = ([string]$Closed.Err); if ($e.Length -gt 200) { $e = $e.Substring(0, 200) }
    if ($e) { return $e }
    return $Fallback
}

function Invoke-EffigiUnpack {
    # a gzip / xz / zstd file unpacked into a raw file (-To; '' = nothing written, only counted and hashed). The pass
    # checks the file's own checksums (gzip CRC, xz CRC/SHA, zstd XXH64). @{ Ok; Stopped; Bytes; Sha256; Message }.
    # The half file is NOT deleted here (the caller knows what to do with it).
    param([Parameter(Mandatory = $true)][string]$From, [string]$Kind = '', [string]$To = '', [scriptblock]$OnProgress, [scriptblock]$ShouldStop)
    $r = @{ Ok = $false; Stopped = $false; Bytes = [long]0; Sha256 = ''; Message = '' }
    if (-not $Kind) { $Kind = Get-EfSourceFormat $From }
    $s = $null; $dst = $null; $u = $null; $closed = $null
    try {
        if ($To) {
            [IO.File]::WriteAllBytes($To, (New-Object byte[] 0))
            try { [void](Set-EfSparse $To) } catch { }   # NTFS: the holes take no room
            $dst = [IO.File]::Open($To, 'Open', 'ReadWrite', 'Read')
        }
        $s = Open-EfPackedStream $From $Kind
        $u = New-EfUnpack $s.Stream $dst $true
        $done = Invoke-EfStreamPass $u $OnProgress $ShouldStop
        if (-not $done) { $r.Stopped = $true; $r.Bytes = [long]$u.Done; return $r }
        $r.Sha256 = Complete-EfUnpack $u; $r.Bytes = [long]$u.Done
        $closed = Close-EfPackedStream $s; $s = $null
        if ([int]$closed.Code -ne 0) { $r.Message = ('the file is damaged or is not a valid ' + $Kind + ' file (' + (Get-EfPackReason $Kind $closed 'the program stopped with an error') + ')'); return $r }
        $r.Ok = $true
    } catch {
        $m = [string]$_.Exception.Message
        if ($s -and $s.Proc) { $closed = Close-EfPackedStream $s -Abort; $s = $null; if ($closed.Err) { $m = $closed.Err } }
        $r.Message = ('the file is damaged or cannot be unpacked (' + $m.TrimEnd('.') + ')')
    } finally {
        if ($s) { [void](Close-EfPackedStream $s -Abort) }
        if ($dst) { try { $dst.Close() } catch { } }
    }
    return $r
}

function Get-EffigiFileSha256 {
    # SHA-256 of a whole file, read once. @{ Ok; Stopped; Sha256; Bytes; Message }
    param([Parameter(Mandatory = $true)][string]$Path, [scriptblock]$OnProgress, [scriptblock]$ShouldStop)
    $r = @{ Ok = $false; Stopped = $false; Sha256 = ''; Bytes = [long]0; Message = '' }
    $fs = $null
    try {
        $fs = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
        $u = New-EfUnpack $fs $null $true
        if (-not (Invoke-EfStreamPass $u $OnProgress $ShouldStop)) { $r.Stopped = $true; $r.Bytes = [long]$u.Done; return $r }
        $r.Sha256 = Complete-EfUnpack $u; $r.Bytes = [long]$u.Done; $r.Ok = $true
    } catch { $r.Message = [string]$_.Exception.Message } finally { if ($fs) { $fs.Close() } }
    return $r
}

function Get-EfPackedSize {
    # how big the disk inside a compressed file is. xz and zstd store it (read with their own listing); gzip stores
    # it mod 4 GiB (exact when no larger size is possible); else the file is read through once. Cached by file.
    # @{ Ok; Size; Exact; Message }
    param([string]$Path, [string]$Kind)
    $fi = Get-Item -LiteralPath $Path
    $key = $fi.FullName.ToLowerInvariant() + '|' + $fi.Length + '|' + $fi.LastWriteTimeUtc.Ticks + '|' + $Kind
    if ($script:EfPackSizeCache.ContainsKey($key)) { return $script:EfPackSizeCache[$key] }
    $r = @{ Ok = $false; Size = [long]0; Exact = $false; Message = '' }
    $t = Get-EffigiPackTools
    if ($Kind -eq 'xz') {
        $o = Invoke-EfNative $t.Xz @('--robot', '--list', $Path)
        if ($o.Code -eq 0) { foreach ($ln in $o.Out) { $f = ([string]$ln) -split "`t"; if ($f[0] -eq 'totals' -and $f.Count -ge 5 -and $f[4] -match '^\d+$' -and [long]$f[4] -gt 0) { $r.Size = [long]$f[4]; $r.Exact = $true; $r.Ok = $true } } }
    } elseif ($Kind -eq 'zst') {
        $o = Invoke-EfNative $t.Zstd @('-lv', $Path)
        if ($o.Code -eq 0 -and $o.Text -match 'Decompressed Size:[^\(]*\((\d+) B\)' -and [long]$Matches[1] -gt 0) { $r.Size = [long]$Matches[1]; $r.Exact = $true; $r.Ok = $true }
    } else {
        $isize = [long]0
        try {
            $fs = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
            try { if ($fs.Length -ge 22) { $b = New-Object byte[] 4; [void]$fs.Seek(-4, [IO.SeekOrigin]::End); [void]$fs.Read($b, 0, 4); $isize = [long][BitConverter]::ToUInt32($b, 0) } } finally { $fs.Close() }
        } catch { }
        # deflate cannot make more than about 1032 bytes from one: when the next possible size (isize + 4 GiB) is more than that, isize is the size
        if ($isize -gt 0 -and ($isize + 4294967296) -gt ([double]$fi.Length * 1032)) { $r.Size = $isize; $r.Exact = $true; $r.Ok = $true }
    }
    if (-not $r.Ok) {
        # the size is not stored (or not certain): read the file through once
        $c = Invoke-EffigiUnpack -From $Path -Kind $Kind
        if (-not $c.Ok) { $r.Message = ('This compressed file cannot be read: ' + $c.Message + '.'); return $r }
        $r.Size = [long]$c.Bytes; $r.Exact = $true; $r.Ok = ($r.Size -gt 0)
        if (-not $r.Ok) { $r.Message = 'This compressed file holds nothing.'; return $r }
    }
    $script:EfPackSizeCache[$key] = $r
    return $r
}

function Get-EffigiPackedInfo {
    # what a gzip / xz / zstd raw image holds: @{ Ok; Message; DiskSize; Exact }. An archive (tar) is refused.
    param([Parameter(Mandatory = $true)][string]$Path, [Parameter(Mandatory = $true)][string]$Kind)
    $r = @{ Ok = $false; Message = ''; DiskSize = [long]0; Exact = $false }
    $tarMsg = 'This is a compressed archive (tar), not a compressed disk image. Effigi cannot use it.'
    if ([IO.Path]::GetFileName($Path) -match '(?i)\.(tar|tgz|txz|tzst|tbz2?)(\.(gz|xz|zst))?$') { $r.Message = $tarMsg; return $r }
    $t = Get-EffigiPackTools
    if ($Kind -eq 'zst' -and -not $t.Zstd) { $r.Message = $script:EfNoZstd; return $r }
    if ($Kind -eq 'xz' -and -not $t.Xz) { $r.Message = $script:EfNoXz; return $r }
    $head = $null
    try { $head = Read-EfPackedBytes $Path 0 512 } catch { $r.Message = ('This compressed file cannot be read: ' + ([string]$_.Exception.Message).TrimEnd('.') + '.'); return $r }
    if ($head.Length -lt 512) { $r.Message = 'This compressed file holds less than one sector: it is not a disk image.'; return $r }
    if ([Text.Encoding]::ASCII.GetString($head, 257, 5) -ceq 'ustar') { $r.Message = $tarMsg; return $r }
    $z = Get-EfPackedSize $Path $Kind
    if (-not $z.Ok) { $r.Message = $z.Message; return $r }
    if ($z.Size % 512 -ne 0) { $r.Message = ('The disk inside is ' + $z.Size + ' bytes, which is not a whole number of 512-byte sectors. It is not a disk image Effigi can use.'); return $r }
    $r.DiskSize = [long]$z.Size; $r.Exact = [bool]$z.Exact; $r.Ok = $true
    return $r
}

function Get-EffigiPackWorkingPath([string]$Zst) {
    # the raw working file a job fills before it is packed into the .zst at $Zst: name.img.zst -> name.effigi-working.img
    $full = [IO.Path]::GetFullPath($Zst)
    $base = [IO.Path]::GetFileNameWithoutExtension($full)
    if ($base -match '(?i)\.img$') { $base = $base.Substring(0, $base.Length - 4) }
    return [IO.Path]::Combine([IO.Path]::GetDirectoryName($full), ($base + '.effigi-working.img'))
}

function Get-EffigiPackUnpackedPath([string]$Packed, [string]$Dir) {
    # where a compressed From image is unpacked to: name.effigi-unpacked.raw
    $base = [IO.Path]::GetFileNameWithoutExtension($Packed)
    if ($base -match '(?i)\.img$') { $base = $base.Substring(0, $base.Length - 4) }
    return (Join-Path $Dir ($base + '.effigi-unpacked.raw'))
}

function Get-EffigiPackArgs {
    # zstd: a raw file into a .zst. All cores (-T0), the picked level; --progress makes it print its percent to stderr
    # even when that is not a console; the file's own XXH64 checksum is on (zstd's default). One string for Start-Process.
    param([Parameter(Mandatory = $true)][string]$From, [Parameter(Mandatory = $true)][string]$To, [string]$Level = 'normal')
    $n = $script:EfPackLevels[$Level]; if (-not $n) { $n = 3 }
    # -o goes before "--": after "--" zstd takes every word as an input file name. -f: never stop to ask on stdin
    # (zstd asks before it overwrites a file, and a hidden zstd that asks waits for ever); the worker has already
    # checked that the result name is free, so the only file -f can overwrite is our own half file.
    return ('--progress -f -T0 -' + $n + ' -o "' + $To + '" -- "' + $From + '"')
}

function Start-EffigiPack {
    # starts zstd hidden, output to <OutBase>.out.txt / .err.txt; the worker polls it
    param([string]$Exe, [string]$ArgLine, [string]$OutBase)
    $p = Start-Process -FilePath $Exe -ArgumentList $ArgLine -NoNewWindow -PassThru -RedirectStandardOutput ($OutBase + '.out.txt') -RedirectStandardError ($OutBase + '.err.txt')
    $null = $p.Handle
    return $p
}

function Read-EffigiPackPct([string]$OutBase) {
    # the last "==> 42%" zstd printed, 0..100
    $t = ''; try { $fs = [IO.File]::Open(($OutBase + '.err.txt'), 'Open', 'Read', 'ReadWrite'); try { $t = (New-Object IO.StreamReader($fs)).ReadToEnd() } finally { $fs.Close() } } catch { return 0.0 }
    $m = [regex]::Matches($t, '==>\s*(\d+)%')
    if (-not $m.Count) { return 0.0 }
    return [double]$m[$m.Count - 1].Groups[1].Value
}

function Get-EffigiPackNeed {
    # the room a .zst may take, in bytes: at most the data that goes in (zstd stores what it cannot shrink, plus a
    # little), plus 1 % and 1 MiB. An upper bound, never too little.
    param([long]$DiskSize, [long]$DataBytes = -1)
    $d = $DiskSize; if ($DataBytes -ge 0 -and $DataBytes -lt $DiskSize) { $d = $DataBytes }
    return [long]($d + [math]::Ceiling($d / 100) + 1MB)
}

function Get-EfPackToolLine([string]$Exe) {
    if (-not $Exe -or -not (Test-Path -LiteralPath $Exe)) { return 'not found' }
    $v = ''; try { $v = ([string](@((Invoke-EfNative $Exe @('-V')).Out | Where-Object { $_ -match '\S' })[0])).Trim() } catch { }
    return ($v + ', sha256 ' + (Get-FileHash -Algorithm SHA256 -LiteralPath $Exe).Hash)
}

function New-EffigiPackReportText {
    # the text report beside every .zst Effigi makes. $R: @{ File; Bytes; From; Level; Sha256; Size; Verified; ToolLines }
    param($R, [string]$Started = '', [string]$Ended = '')
    $L = @('EFFIGI ZSTD REPORT', '==================', 'Made by Effigi in IanitorPE. This is a plain text file; the numbers are exact.', '')
    if ($Started) { $L += ('  Started:        ' + $Started) }
    if ($Ended) { $L += ('  Ended:          ' + $Ended) }
    $L += ('  File:           ' + $R.File)
    $L += ('  Size on disk:   ' + $R.Bytes + ' bytes (' + (Format-EfSize ([double]$R.Bytes)) + ')')
    $L += '  Format:         zstd (a compressed raw disk image; unpack it with zstd -d to get the raw .img)'
    $L += ('  Made from:      ' + $R.From)
    $L += ('  Level:          ' + $R.Level + ' (zstd level ' + $script:EfPackLevels[[string]$R.Level] + ', all cores)')
    $L += ('  Disk inside:    ' + $R.Size + ' bytes')
    $L += ('  SHA-256 of the disk inside:  ' + $R.Sha256)
    $L += ('  Checked:        ' + $R.Verified)
    foreach ($t in @($R.ToolLines)) { $L += ('  Tool:           ' + $t) }
    return (ConvertTo-EfAscii ((($L -join "`r`n") + "`r`n")))
}

# ---------------------------------------------------------------------------------------------------------------
# Clonezilla images (2543A). A Clonezilla image is a folder: one partclone image per partition (image format 0002,
# usually gzip / xz / zstd packed and split into parts name.aa, name.ab ...) and small files that describe the disk
# (sda-pt.sf, sda-mbr, sda-gpt-1st, sda-gpt-2nd ...). Effigi reads it with its own reader of the PUBLISHED layout of
# partclone image format 0002 (partclone's IMAGE_FORMATS.md and header file); nothing of partclone's code is used.
# The disk is rebuilt as a raw working file (the way a gzip / E01 From image is unpacked), every checksum in the
# images is checked, and the job then runs on that file. Read only. EXPERIMENTAL: not yet read against a real
# Clonezilla image.
# ---------------------------------------------------------------------------------------------------------------
$script:EfCzComps = @('gz', 'xz', 'zst')                                                       # compressions that are read
$script:EfCzOtherComps = @('bz2', 'lzo', 'lz4', 'lzma', 'lzip', 'lrz', 'zxc', 'kanzi')         # known, not read
$script:EfCzNoRead = 'Clonezilla images are read as experimental support: Effigi has not yet read an image made by a real Clonezilla.'
$script:EfCrcShift = @{}
$script:EfCzMask = [long]4294967295

function Get-EfCzPartName([string]$Name) {
    # sda1.ext4-ptcl-img.gz.aa -> @{ Dev; Fs; Comp; Seq; Bad }. $null: not a partition image name.
    if ($Name -notmatch '^(?<dev>[^.]+)\.(?<fs>[^.]+)-ptcl-img(?:\.(?<rest>.+))?$') { return $null }
    $o = @{ Dev = $Matches['dev']; Fs = $Matches['fs']; Comp = 'none'; Seq = ''; Bad = ''; Name = $Name }
    $rest = [string]$Matches['rest']
    if ($rest) {
        $t = @($rest.Split('.')); $i = 0
        if ($t[0] -in $script:EfCzComps -or $t[0] -in $script:EfCzOtherComps) { $o.Comp = $t[0]; $i = 1 }
        elseif ($t[0] -notmatch '^[a-z]{2}$') { $o.Comp = $t[0]; $o.Bad = ('a compression Effigi does not know (.' + $t[0] + ')'); return $o }
        if ($t.Count -gt ($i + 1)) { $o.Bad = ('a file name Effigi does not understand (' + $Name + ')'); return $o }
        if ($t.Count -eq ($i + 1)) { if ($t[$i] -match '^[a-z]{2}$') { $o.Seq = $t[$i] } else { $o.Bad = ('a file name Effigi does not understand (' + $Name + ')'); return $o } }
        if ($o.Comp -in $script:EfCzOtherComps) { $o.Bad = ('a .' + $o.Comp + ' compression, which Effigi does not read (it reads gzip, xz and zstd)') }
    }
    return $o
}

function Test-EfCzDir([string]$Path) {
    # a folder that looks like a Clonezilla image: a partition table file or parts/disk, and a partclone image
    try {
        if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Container)) { return $false }
        $n = @(Get-ChildItem -LiteralPath $Path -File -ErrorAction Stop | ForEach-Object { $_.Name })
        $img = @($n | Where-Object { $_ -match '-ptcl-img' })
        if (-not $img.Count) { return $false }
        return [bool](@($n | Where-Object { $_ -match '-pt\.sf$' -or $_ -ceq 'parts' -or $_ -ceq 'disk' }).Count)
    } catch { return $false }
}

function Get-EfCzSeqIndex([string]$Seq) { return (([int][char]$Seq[0] - 97) * 26 + ([int][char]$Seq[1] - 97)) }

function Get-EffigiCzInfo {
    # what a Clonezilla image folder holds: @{ Ok; Message; Disk; Label; Sector; DiskSize; Parts; Table; Notes; Files; PackedBytes; JoinNeed }
    param([Parameter(Mandatory = $true)][string]$Dir)
    $r = @{ Ok = $false; Message = ''; Dir = ''; Disk = ''; Label = ''; Sector = 512; DiskSize = [long]0; Parts = @(); Table = @(); Notes = @(); Files = @{}; PackedBytes = [long]0; JoinNeed = [long]0; LastLba = [long]0 }
    if (-not (Test-Path -LiteralPath $Dir -PathType Container)) { $r.Message = 'The folder is not there.'; return $r }
    $r.Dir = (Get-Item -LiteralPath $Dir).FullName
    $files = @(Get-ChildItem -LiteralPath $r.Dir -File)
    $ptf = @($files | Where-Object { $_.Name -match '-pt\.sf$' })
    if (-not $ptf.Count) { $r.Message = 'This folder has no partition table file (disk-pt.sf), so it is not a Clonezilla image of a whole disk. Effigi reads whole-disk images (savedisk) only.'; return $r }
    if ($ptf.Count -gt 1) { $r.Message = 'This Clonezilla image holds more than one disk (' + (($ptf | ForEach-Object { $_.Name }) -join ', ') + '). Effigi reads images of one disk.'; return $r }
    $disk = $ptf[0].Name.Substring(0, $ptf[0].Name.Length - 6); $r.Disk = $disk
    # ---- the partition table (an sfdisk dump)
    $sf = [IO.File]::ReadAllText($ptf[0].FullName)
    if ($sf -match '(?m)^label:\s*(\w+)') { $r.Label = $Matches[1].ToLowerInvariant() }
    if ($sf -match '(?m)^sector-size:\s*(\d+)') { $r.Sector = [int]$Matches[1] }
    if ($sf -match '(?m)^last-lba:\s*(\d+)') { $r.LastLba = [long]$Matches[1] }
    if ($r.Label -notin @('dos', 'gpt')) { $r.Message = 'The partition table is of a kind Effigi does not read (' + $(if ($r.Label) { $r.Label } else { 'unknown' }) + '). It reads DOS (MBR) and GPT.'; return $r }
    if ($r.Sector -lt 512 -or $r.Sector % 512) { $r.Message = ('The sector size in the partition table is ' + $r.Sector + ', which Effigi cannot use.'); return $r }
    $tab = @()
    foreach ($ln in ($sf -split "`n")) {
        if ($ln -match '^\s*/dev/(\S+)\s*:\s*(.*)$') {
            $nm = $Matches[1]; $rest = $Matches[2]
            if ($rest -match 'start=\s*(\d+)' ) { $st = [long]$Matches[1] } else { continue }
            if ($rest -match 'size=\s*(\d+)') { $sz = [long]$Matches[1] } else { continue }
            $ty = ''; if ($rest -match 'type=\s*([^,\s]+)') { $ty = $Matches[1] }
            $no = 0; if ($nm -match '(\d+)$') { $no = [int]$Matches[1] }
            $tab += [pscustomobject]@{ Dev = $nm; No = $no; Start = $st; Size = $sz; Type = $ty; Boot = ($rest -match 'bootable') }
        }
    }
    if (-not $tab.Count) { $r.Message = 'The partition table file lists no partitions.'; return $r }
    $r.Table = $tab
    # ---- the partition images
    $by = @{}
    foreach ($f in $files) {
        $pn = Get-EfCzPartName $f.Name
        if (-not $pn) { continue }
        if ($pn.Bad) { $r.Message = ($pn.Dev + ' is in ' + $pn.Bad + '. Nothing can be read from this image.'); return $r }
        $k = $pn.Dev + '|' + $pn.Fs + '|' + $pn.Comp
        if (-not $by.ContainsKey($k)) { $by[$k] = @{ Dev = $pn.Dev; Fs = $pn.Fs; Comp = $pn.Comp; Items = @() } }
        $by[$k].Items += [pscustomobject]@{ Seq = [string]$pn.Seq; Idx = $(if ($pn.Seq) { Get-EfCzSeqIndex $pn.Seq } else { 0 }); File = $f }
    }
    $devs = @{}; foreach ($k in $by.Keys) { if ($devs.ContainsKey($by[$k].Dev)) { $r.Message = ('There is more than one image for ' + $by[$k].Dev + '.'); return $r }; $devs[$by[$k].Dev] = 1 }
    if (-not $by.Count) { $r.Message = 'This folder has no partclone image files (name.fs-ptcl-img...).'; return $r }
    $parts = @()
    foreach ($k in @($by.Keys | Sort-Object)) {
        $g = $by[$k]; $items = @($g.Items)
        $withSeq = @($items | Where-Object { $_.Seq }); $noSeq = @($items | Where-Object { -not $_.Seq })
        if ($withSeq.Count -and $noSeq.Count) { $r.Message = ('The image of ' + $g.Dev + ' is a mix of a whole file and parts.'); return $r }
        if ($noSeq.Count -gt 1) { $r.Message = ('There is more than one file for the image of ' + $g.Dev + '.'); return $r }
        $sorted = @($items | Sort-Object -Property Idx)
        if ($withSeq.Count) {
            for ($i = 0; $i -lt $sorted.Count; $i++) {
                if ([int]$sorted[$i].Idx -ne $i) { $r.Message = ('A part of the image of ' + $g.Dev + ' is missing: after ' + $(if ($i) { $sorted[$i - 1].File.Name } else { 'nothing' }) + ' comes ' + $sorted[$i].File.Name + '.'); return $r }
            }
        }
        $row = @($tab | Where-Object { $_.Dev -ceq $g.Dev })[0]
        if (-not $row) { $r.Message = ('There is an image of ' + $g.Dev + ', but the partition table has no such partition (a logical volume, or an image of something else). Effigi cannot place it on the disk.'); return $r }
        $bytes = [long]0; foreach ($s in $sorted) { $bytes += [long]$s.File.Length }
        $r.PackedBytes += $bytes
        if ($sorted.Count -gt 1 -and $g.Comp -ne 'none' -and $bytes -gt $r.JoinNeed) { $r.JoinNeed = $bytes }
        $parts += [pscustomobject]@{ Dev = $g.Dev; Fs = $g.Fs; Comp = $g.Comp; Files = @($sorted | ForEach-Object { $_.File.FullName }); Bytes = $bytes; Start = [long]$row.Start; Size = [long]$row.Size; No = $row.No }
    }
    $r.Parts = @($parts | Sort-Object { [long]$_.Start })
    $withImg = @{}; foreach ($p in $r.Parts) { $withImg[$p.Dev] = 1 }
    foreach ($t in $tab) { if (-not $withImg.ContainsKey($t.Dev)) { $r.Notes += ($t.Dev + ' has no image (swap, extended or skipped): it is left empty') } }
    # ---- the files that describe the disk
    foreach ($kv in @(@('Mbr', ($disk + '-mbr')), @('Gpt1', ($disk + '-gpt-1st')), @('Gpt2', ($disk + '-gpt-2nd')), @('Hidden', ($disk + '-hidden-data-after-mbr')), @('Parted', ($disk + '-pt.parted')))) {
        $f = @($files | Where-Object { $_.Name -ceq $kv[1] })[0]
        if ($f) { $r.Files[$kv[0]] = $f.FullName }
    }
    if ($r.Label -eq 'dos' -and -not $r.Files.Mbr) { $r.Message = ('This image has no ' + $disk + '-mbr file, so the partition table of the disk cannot be rebuilt.'); return $r }
    if ($r.Label -eq 'gpt' -and -not $r.Files.Gpt1) { $r.Message = ('This GPT image has no ' + $disk + '-gpt-1st file, so the partition table of the disk cannot be rebuilt.'); return $r }
    if ($r.Label -eq 'gpt' -and -not $r.Files.Gpt2) { $r.Notes += ('no ' + $disk + '-gpt-2nd: the backup copy of the GPT at the end of the disk is not rebuilt') }
    # ---- the size of the disk
    $ss = [long]$r.Sector; $end = [long]0
    foreach ($t in $tab) { if (([long]$t.Start + [long]$t.Size) -gt $end) { $end = [long]$t.Start + [long]$t.Size } }
    $secs = $end
    if ($r.Label -eq 'gpt') { $secs = [Math]::Max($end + 33, $r.LastLba + 34) }
    if ($r.Files.Parted) {
        try { $pt = [IO.File]::ReadAllText($r.Files.Parted); if ($pt -match '(?m)^Disk\s+/dev/\S+:\s*(\d+)s') { if ([long]$Matches[1] -gt $secs) { $secs = [long]$Matches[1] } } } catch { }
    }
    $r.DiskSize = [long]($secs * $ss)
    foreach ($k in @('Mbr', 'Gpt1', 'Gpt2', 'Hidden')) {
        if ($r.Files[$k]) {
            $len = [long](Get-Item -LiteralPath $r.Files[$k]).Length
            $firstStart = [long]($r.Parts | ForEach-Object { $_.Start } | Measure-Object -Minimum).Minimum
            if ($k -eq 'Mbr' -and $len -gt 512) { $r.Message = ($disk + '-mbr is ' + $len + ' bytes: more than one sector.'); return $r }
            if ($k -in @('Gpt1', 'Gpt2', 'Hidden') -and $len -gt ($ss * [Math]::Max(34, $firstStart))) { $r.Message = ($r.Files[$k] + ' is larger than the space before the first partition.'); return $r }
            if ($len -gt $r.DiskSize) { $r.Message = ($r.Files[$k] + ' is larger than the disk.'); return $r }
        }
    }
    $r.Ok = $true
    return $r
}

function Get-EfCrc0([byte[]]$Buf, [int]$Off, [long]$Count) {
    # the plain CRC-32 (zlib's crc32 of the bytes from 0) of a range. .NET's own gzip code computes it as the
    # trailer of a gzip file; written "stored" (no compression) it is fast. No compiler needed.
    $ms = New-Object IO.MemoryStream
    $gz = New-Object IO.Compression.GZipStream($ms, [IO.Compression.CompressionLevel]::NoCompression, $true)
    $done = [long]0
    while ($done -lt $Count) {
        $n = [int][Math]::Min(4194304, $Count - $done)
        $gz.Write($Buf, [int]($Off + $done), $n); $done += $n
        if ($ms.Length -gt 8388608) { $ms.SetLength(0) }
    }
    $gz.Close()
    $a = $ms.ToArray()
    return [long][BitConverter]::ToUInt32($a, $a.Length - 8)
}

function Get-EfCrcTimes([long[]]$Mat, [long]$Vec) {
    $s = [long]0; $i = 0
    while ($Vec -ne 0) { if ($Vec -band 1) { $s = $s -bxor $Mat[$i] }; $Vec = $Vec -shr 1; $i++ }
    return $s
}

function Get-EfCrcShiftSlow([long]$Crc, [long]$Len) {
    # the CRC of $Crc followed by $Len zero bytes (zlib's crc32_combine without its last xor)
    if ($Len -le 0) { return $Crc }
    $odd = New-Object 'long[]' 32; $even = New-Object 'long[]' 32
    $odd[0] = [long]3988292384; $row = [long]1
    for ($n = 1; $n -lt 32; $n++) { $odd[$n] = $row; $row = $row -shl 1 }
    for ($n = 0; $n -lt 32; $n++) { $even[$n] = Get-EfCrcTimes $odd $odd[$n] }
    for ($n = 0; $n -lt 32; $n++) { $odd[$n] = Get-EfCrcTimes $even $even[$n] }
    do {
        for ($n = 0; $n -lt 32; $n++) { $even[$n] = Get-EfCrcTimes $odd $odd[$n] }
        if ($Len -band 1) { $Crc = Get-EfCrcTimes $even $Crc }
        $Len = $Len -shr 1
        if ($Len -eq 0) { break }
        for ($n = 0; $n -lt 32; $n++) { $odd[$n] = Get-EfCrcTimes $even $even[$n] }
        if ($Len -band 1) { $Crc = Get-EfCrcTimes $odd $Crc }
        $Len = $Len -shr 1
    } while ($Len -ne 0)
    return $Crc
}

function Get-EfCrcShift([long]$Crc, [long]$Len) {
    # the same, fast for a length used again and again: the operator for that length is worked out once
    if (-not $script:EfCrcShift.ContainsKey($Len)) {
        $m = New-Object 'long[]' 32
        for ($i = 0; $i -lt 32; $i++) { $m[$i] = Get-EfCrcShiftSlow ([long]1 -shl $i) $Len }
        $script:EfCrcShift[$Len] = $m
    }
    return (Get-EfCrcTimes $script:EfCrcShift[$Len] $Crc)
}

function Open-EfCzSource($P, [string]$JoinDir) {
    # the bytes of one partition image, unpacked: parts of a gzip / xz / zstd image are joined into one file first
    $s = @{ Kind = [string]$P.Comp; Files = @($P.Files); Idx = 0; Cur = $null; S = $null; Join = '' }
    if ($s.Kind -eq 'none') { return $s }
    $path = $s.Files[0]
    if ($s.Files.Count -gt 1) {
        $dir = $JoinDir; if (-not $dir) { $dir = [IO.Path]::GetTempPath() }
        $s.Join = Join-Path $dir ($P.Dev + '.effigi-join.tmp'); $path = $s.Join
        $o = [IO.File]::Create($s.Join)
        try {
            $buf = New-Object byte[] 4194304
            foreach ($f in $s.Files) {
                $i = [IO.File]::Open($f, 'Open', 'Read', 'ReadWrite')
                try { while (($n = $i.Read($buf, 0, $buf.Length)) -gt 0) { $o.Write($buf, 0, $n) } } finally { $i.Close() }
            }
        } finally { $o.Close() }
    }
    try { $s.S = Open-EfPackedStream $path $s.Kind } catch { Close-EfCzSource $s -Abort | Out-Null; throw }
    return $s
}

function Read-EfCzBytes($Src, [byte[]]$Buf, [int]$Off, [int]$Count) {
    $n = 0
    while ($n -lt $Count) {
        if ($Src.Kind -eq 'none') {
            if (-not $Src.Cur) { if ($Src.Idx -ge $Src.Files.Count) { break }; $Src.Cur = [IO.File]::Open($Src.Files[$Src.Idx], 'Open', 'Read', 'ReadWrite'); $Src.Idx++ }
            $r = $Src.Cur.Read($Buf, ($Off + $n), ($Count - $n))
            if ($r -le 0) { $Src.Cur.Close(); $Src.Cur = $null; continue }
        } else {
            $r = $Src.S.Stream.Read($Buf, ($Off + $n), ($Count - $n))
            if ($r -le 0) { break }
        }
        $n += $r
    }
    return $n
}

function Close-EfCzSource($Src, [switch]$Abort) {
    # @{ Code; Err } of the unpacking program (0 for gzip / none)
    $r = @{ Code = 0; Err = '' }
    if ($Src.Cur) { try { $Src.Cur.Close() } catch { } }
    if ($Src.S) { $r = Close-EfPackedStream $Src.S -Abort:$Abort }
    if ($Src.Join -and (Test-Path -LiteralPath $Src.Join)) { try { Remove-Item -LiteralPath $Src.Join -Force } catch { } }
    return $r
}

function Get-EfCzRuns([byte[]]$Bm, [long]$Total) {
    # the runs of used blocks in a partclone bitmap (one bit a block, the lowest bit first): @{ Start; Len; Used }
    $st = New-Object 'Collections.Generic.List[long]'; $ln = New-Object 'Collections.Generic.List[long]'
    $in = $false; $rs = [long]0; $used = [long]0
    for ($bi = 0; $bi -lt $Bm.Length; $bi++) {
        $b = $Bm[$bi]
        if ($b -eq 0) { if ($in) { $e = [long]$bi * 8; $st.Add($rs); $ln.Add($e - $rs); $used += ($e - $rs); $in = $false }; continue }
        if ($b -eq 255) { if (-not $in) { $rs = [long]$bi * 8; $in = $true }; continue }
        for ($k = 0; $k -lt 8; $k++) {
            $idx = [long]$bi * 8 + $k
            if (($b -shr $k) -band 1) { if (-not $in) { $rs = $idx; $in = $true } }
            elseif ($in) { $st.Add($rs); $ln.Add($idx - $rs); $used += ($idx - $rs); $in = $false }
        }
    }
    if ($in) { $e = [long]$Bm.Length * 8; $st.Add($rs); $ln.Add($e - $rs); $used += ($e - $rs) }
    # bits past the last block are not blocks
    $over = [long]0
    if ($st.Count -and ($st[$st.Count - 1] + $ln[$ln.Count - 1]) -gt $Total) {
        $last = $st.Count - 1; $over = ($st[$last] + $ln[$last]) - $Total
        if ($over -ge $ln[$last]) { $over = $ln[$last]; $st.RemoveAt($last); $ln.RemoveAt($last) } else { $ln[$last] = $ln[$last] - $over }
        $used -= $over
    }
    return @{ Start = $st; Len = $ln; Used = $used }
}

function Restore-EfCzPartition {
    # one partclone image (format 0002) written into the raw file at the partition's start, every checksum checked.
    # @{ Ok; Stopped; Message; Fs; Ver; Total; Used; BlockSize; Strips; NoLastSum }
    # -Cmp (2550A-2553B, a Clonezilla image Effigi has just written): nothing is written; every used block is compared with
    # the same bytes of the raw file -Cmp (a read stream) instead
    param($P, $Dst, [long]$PartBytes, [string]$JoinDir, [scriptblock]$OnProgress, [scriptblock]$ShouldStop, $Cmp = $null)
    $r = @{ Ok = $false; Stopped = $false; Message = ''; Fs = ''; Ver = ''; Total = [long]0; Used = [long]0; BlockSize = 0; Strips = [long]0; NoLastSum = $false }
    $src = $null; $clean = $false; $M = $script:EfCzMask
    try {
        $src = Open-EfCzSource $P $JoinDir
        $h = New-Object byte[] 110
        if ((Read-EfCzBytes $src $h 0 110) -lt 110) { $r.Message = 'the image is too short to be a partclone image'; return $r }
        $a = [Text.Encoding]::ASCII
        if ($a.GetString($h, 0, 15) -cne 'partclone-image') { $r.Message = 'it does not start as a partclone image (it may be packed with something Effigi does not read, or damaged)'; return $r }
        $ver = $a.GetString($h, 30, 4)
        if ($ver -ne '0002') { $r.Message = ('it is partclone image format ' + $ver + '; Effigi reads format 0002 (partclone 0.3.0 and newer)'); return $r }
        $r.Ver = $a.GetString($h, 16, 14).TrimEnd([char]0).Trim()
        if ([BitConverter]::ToUInt16($h, 34) -ne 0xC0DE) { $r.Message = 'the image was made on a big-endian computer, which Effigi does not read'; return $r }
        $stored = [long][BitConverter]::ToUInt32($h, 106)
        if ($stored -ne ((-bnot (Get-EfCrc0 $h 0 106)) -band $M)) { $r.Message = 'the header of the image fails its checksum (the image is damaged)'; return $r }
        $r.Fs = $a.GetString($h, 36, 16).TrimEnd([char]0).Trim()
        $total = [long][BitConverter]::ToUInt64($h, 60); $usedHdr = [long][BitConverter]::ToUInt64($h, 76); $bs = [long][BitConverter]::ToUInt32($h, 84)
        $csm = [int][BitConverter]::ToUInt16($h, 96); $csz = [int][BitConverter]::ToUInt16($h, 98); $bpc = [long][BitConverter]::ToUInt32($h, 100)
        $reseed = [int]$h[104]; $bmode = [int]$h[105]
        $r.Total = $total; $r.Used = $usedHdr; $r.BlockSize = [int]$bs
        if ($bs -lt 512 -or $bs -gt 4194304 -or $total -lt 1) { $r.Message = ('the header holds numbers that make no sense (block size ' + $bs + ', ' + $total + ' blocks)'); return $r }
        if ($total * $bs -gt $PartBytes) { $r.Message = ('the file system in the image (' + (Format-EfSize ([double]($total * $bs))) + ') is larger than the partition it belongs to (' + (Format-EfSize ([double]$PartBytes)) + ')'); return $r }
        if ($bmode -ne 1) { $r.Message = ('its bitmap is stored in a way (mode ' + $bmode + ') that Effigi does not read'); return $r }
        if ($csm -eq 0x30 -or $csm -eq 0x31) { $r.Message = 'its blocks carry XXH checksums (a newer partclone setting), which Effigi does not read yet'; return $r }
        if ($csm -ne 0 -and ($csm -ne 0x20 -or $csz -ne 4)) { $r.Message = ('its blocks carry checksums of a kind (' + $csm + ') that Effigi does not read'); return $r }
        if ($csm -eq 0x20 -and ($bpc -lt 1 -or $bpc * $bs -gt 67108864)) { $r.Message = ('the checksum strips are of a size (' + $bpc + ' blocks) that Effigi does not read'); return $r }
        if ($csm -eq 0) { $bpc = [Math]::Max(1, [Math]::Min(256, [long](1048576 / $bs))) }
        $bmLen = [long][Math]::Ceiling($total / 8.0)
        if ($bmLen -gt 1073741824) { $r.Message = 'the bitmap is too big'; return $r }
        $bm = New-Object byte[] $bmLen
        if ((Read-EfCzBytes $src $bm 0 ([int]$bmLen)) -lt $bmLen) { $r.Message = 'the image ends inside its bitmap'; return $r }
        $c4 = New-Object byte[] 4
        if ((Read-EfCzBytes $src $c4 0 4) -lt 4) { $r.Message = 'the image ends after its bitmap'; return $r }
        if ([long][BitConverter]::ToUInt32($c4, 0) -ne ((-bnot (Get-EfCrc0 $bm 0 $bmLen)) -band $M)) { $r.Message = 'the bitmap of the image fails its checksum (the image is damaged, and cannot be restored)'; return $r }
        $runs = Get-EfCzRuns $bm $total
        if ([long]$runs.Used -ne $usedHdr) { $r.Message = ('the bitmap marks ' + $runs.Used + ' blocks as used, but the header says ' + $usedHdr + ' (the image is damaged)'); return $r }
        $base = [long]$P.Start * [long]$P.Sector
        $buf = New-Object byte[] ([int]($bpc * $bs))
        $remaining = [long]$usedHdr; $ri = 0; $rpos = [long]0; $prev = $M; $strip = [long]0; $lastReport = [long]0
        $shiftLen = [long]($bpc * $bs)
        while ($remaining -gt 0) {
            $n = [Math]::Min($bpc, $remaining); $bytes = [int]($n * $bs)
            if ((Read-EfCzBytes $src $buf 0 $bytes) -lt $bytes) { $r.Message = ('the image ends early (inside strip ' + $strip + ', ' + $remaining + ' used blocks were still to come)'); return $r }
            if ($csm -eq 0x20) {
                $got = Read-EfCzBytes $src $c4 0 4
                if ($got -lt 4 -and $n -lt $bpc -and $got -eq 0) { $r.NoLastSum = $true }
                elseif ($got -lt 4) { $r.Message = ('the image ends early (inside the checksum of strip ' + $strip + ')'); return $r }
                else {
                    $c0 = Get-EfCrc0 $buf 0 $bytes
                    if ($reseed -eq 1 -or $strip -eq 0) { $z = $c0 } else { $z = ((Get-EfCrcShift ((-bnot $prev) -band $M) ([long]$bytes)) -bxor $c0) }
                    $want = ((-bnot $z) -band $M)
                    if ($reseed -ne 1) { $prev = $want }
                    if ([long][BitConverter]::ToUInt32($c4, 0) -ne $want) { $r.Message = ('strip ' + $strip + ' (' + $n + ' blocks after ' + ($usedHdr - $remaining) + ' used blocks) fails its checksum: the image is damaged'); return $r }
                }
            }
            $off = 0; $left = $n
            while ($left -gt 0) {
                $take = [Math]::Min($left, [long]$runs.Len[$ri] - $rpos)
                if ($Cmp) {
                    $want = [int]($take * $bs); $cb = New-Object byte[] $want; $got = 0
                    [void]$Cmp.Seek($base + ([long]$runs.Start[$ri] + $rpos) * $bs, [IO.SeekOrigin]::Begin)
                    while ($got -lt $want) { $k = $Cmp.Read($cb, $got, ($want - $got)); if ($k -le 0) { break }; $got += $k }
                    $sha = [Security.Cryptography.SHA256]::Create()
                    if ($got -lt $want -or [BitConverter]::ToString($sha.ComputeHash($cb)) -ne [BitConverter]::ToString($sha.ComputeHash($buf, [int]($off * $bs), $want))) { $r.Message = ('strip ' + $strip + ' differs from the raw copy it was made from (' + $n + ' blocks after ' + ($usedHdr - $remaining) + ' used blocks)'); return $r }
                } else {
                    [void]$Dst.Seek($base + ([long]$runs.Start[$ri] + $rpos) * $bs, [IO.SeekOrigin]::Begin)
                    $Dst.Write($buf, [int]($off * $bs), [int]($take * $bs))
                }
                $off += $take; $left -= $take; $rpos += $take
                if ($rpos -ge [long]$runs.Len[$ri]) { $ri++; $rpos = 0 }
            }
            $remaining -= $n; $strip++
            $pos = $base + ([long]$(if ($ri -lt $runs.Start.Count) { $runs.Start[$ri] + $rpos } else { $total })) * $bs
            if (($pos - $lastReport) -ge 33554432 -or $remaining -le 0) {
                $lastReport = $pos
                if ($OnProgress) { & $OnProgress $pos }
                if ($ShouldStop -and (& $ShouldStop)) { $r.Stopped = $true; return $r }
            }
        }
        $r.Strips = $strip
        # the stream is read to its end so the unpacking program can check its own checksum
        $drain = New-Object byte[] 65536
        while ((Read-EfCzBytes $src $drain 0 65536) -gt 0) { }
        $closed = Close-EfCzSource $src; $clean = $true; $src = $null
        if ([int]$closed.Code -ne 0) { $r.Message = ('the packed file is damaged (' + $(if ($closed.Err) { ([string]$closed.Err).Trim() } else { 'the unpacking program stopped with an error' }) + ')'); return $r }
        $r.Ok = $true
    } catch {
        $r.Message = ('the image cannot be read (' + ([string]$_.Exception.Message).TrimEnd('.') + ')')
    } finally {
        if ($src) { [void](Close-EfCzSource $src -Abort) }
    }
    return $r
}

function Get-EfCzEbrs($Info) {
    # the extended boot records of a DOS disk's logical partitions: they are not in the files Clonezilla keeps, so
    # they are made from the partition table. @( @{ Lba; Bytes } )
    $out = @()
    $ext = @($Info.Table | Where-Object { $_.Type -in @('5', 'f', '85') -and $_.No -le 4 })[0]
    if (-not $ext) { return $out }
    $log = @($Info.Table | Where-Object { $_.No -ge 5 } | Sort-Object { [long]$_.Start })
    if (-not $log.Count) { return $out }
    $pos = @(); $prevEnd = [long]$ext.Start
    for ($k = 0; $k -lt $log.Count; $k++) {
        $gap = $(if ($k -eq 0) { [long]$log[0].Start - [long]$ext.Start } else { [Math]::Min(2048, [long]$log[$k].Start - $prevEnd) })
        if ($gap -lt 1) { $gap = 1 }
        $pos += ([long]$log[$k].Start - $gap); $prevEnd = [long]$log[$k].Start + [long]$log[$k].Size
    }
    for ($k = 0; $k -lt $log.Count; $k++) {
        $b = New-Object byte[] 512
        $ty = [Convert]::ToByte(([string]$log[$k].Type), 16)
        $e = 446; $b[$e + 1] = 0xFE; $b[$e + 2] = 0xFF; $b[$e + 3] = 0xFF; $b[$e + 4] = $ty; $b[$e + 5] = 0xFE; $b[$e + 6] = 0xFF; $b[$e + 7] = 0xFF
        [BitConverter]::GetBytes([uint32]([long]$log[$k].Start - $pos[$k])).CopyTo($b, $e + 8); [BitConverter]::GetBytes([uint32][long]$log[$k].Size).CopyTo($b, $e + 12)
        if ($k + 1 -lt $log.Count) {
            $e = 462; $b[$e + 1] = 0xFE; $b[$e + 2] = 0xFF; $b[$e + 3] = 0xFF; $b[$e + 4] = 0x05; $b[$e + 5] = 0xFE; $b[$e + 6] = 0xFF; $b[$e + 7] = 0xFF
            [BitConverter]::GetBytes([uint32]($pos[$k + 1] - [long]$ext.Start)).CopyTo($b, $e + 8)
            [BitConverter]::GetBytes([uint32](([long]$log[$k + 1].Start + [long]$log[$k + 1].Size) - $pos[$k + 1])).CopyTo($b, $e + 12)
        }
        $b[510] = 0x55; $b[511] = 0xAA
        $out += @{ Lba = $pos[$k]; Bytes = $b }
    }
    return $out
}

function Get-EfCzMbr($Info) {
    # the first sector of a DOS disk: the file Clonezilla saved; when that is only the 446 bytes of code, the four
    # primary entries are made from the partition table
    $b = New-Object byte[] 512
    $f = [IO.File]::ReadAllBytes($Info.Files.Mbr)
    [Array]::Copy($f, $b, [Math]::Min(512, $f.Length))
    if ($f.Length -lt 512) {
        foreach ($t in @($Info.Table | Where-Object { $_.No -ge 1 -and $_.No -le 4 })) {
            $e = 446 + 16 * ($t.No - 1)
            $b[$e] = $(if ($t.Boot) { 0x80 } else { 0 }); $b[$e + 1] = 0xFE; $b[$e + 2] = 0xFF; $b[$e + 3] = 0xFF
            $b[$e + 4] = [Convert]::ToByte(([string]$t.Type), 16); $b[$e + 5] = 0xFE; $b[$e + 6] = 0xFF; $b[$e + 7] = 0xFF
            [BitConverter]::GetBytes([uint32][long]$t.Start).CopyTo($b, $e + 8); [BitConverter]::GetBytes([uint32][long]$t.Size).CopyTo($b, $e + 12)
        }
        $b[510] = 0x55; $b[511] = 0xAA
    }
    return $b
}

function Get-EffigiCzNeed {
    # the room a Clonezilla From image needs while it is read: the raw working file, and the biggest joined packed image
    param([Parameter(Mandatory = $true)]$Info)
    return [long]($Info.DiskSize + $Info.JoinNeed + 1MB)
}

function Get-EffigiCzUnpackedPath([string]$Dir, [string]$Where) {
    # where a Clonezilla image is rebuilt as a raw file: name.effigi-unpacked.raw
    $leaf = [IO.Path]::GetFileName(([IO.Path]::GetFullPath($Dir)).TrimEnd('\'))
    if (-not $leaf) { $leaf = 'clonezilla' }
    $leaf = ($leaf -replace '[^A-Za-z0-9 ._-]', '_')
    return (Join-Path $Where ($leaf + '.effigi-unpacked.raw'))
}

function Get-EffigiCzMark($Info) {
    # what the image folder looked like when its raw file was made: the file names, sizes and times
    $s = ''; foreach ($p in $Info.Parts) { foreach ($f in $p.Files) { $i = Get-Item -LiteralPath $f; $s += ($i.Name + ':' + $i.Length + ':' + $i.LastWriteTimeUtc.Ticks + ';') } }
    foreach ($k in @($Info.Files.Keys | Sort-Object)) { $i = Get-Item -LiteralPath $Info.Files[$k]; $s += ($i.Name + ':' + $i.Length + ':' + $i.LastWriteTimeUtc.Ticks + ';') }
    $h = [Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::ASCII.GetBytes($s))
    return ([string]$Info.DiskSize + ' ' + ([BitConverter]::ToString($h) -replace '-', '').ToLowerInvariant())
}

function Invoke-EffigiCzBuild {
    # a Clonezilla image folder rebuilt as a raw disk file (-To). @{ Ok; Stopped; Bytes; Message; Lines }. The half
    # file is NOT deleted here (the caller knows what to do with it).
    param([Parameter(Mandatory = $true)][string]$Dir, [Parameter(Mandatory = $true)][string]$To, [string]$JoinDir = '', [scriptblock]$OnProgress, [scriptblock]$ShouldStop)
    $r = @{ Ok = $false; Stopped = $false; Bytes = [long]0; Message = ''; Lines = @() }
    $info = Get-EffigiCzInfo $Dir
    if (-not $info.Ok) { $r.Message = $info.Message; return $r }
    $size = [long]$info.DiskSize; $ss = [long]$info.Sector
    $dst = $null
    try {
        [IO.File]::WriteAllBytes($To, (New-Object byte[] 0))
        try { [void](Set-EfSparse $To) } catch { }
        $dst = [IO.File]::Open($To, 'Open', 'ReadWrite', 'Read')
        $dst.SetLength($size)
        $put = { param([byte[]]$B, [long]$At) [void]$dst.Seek($At, [IO.SeekOrigin]::Begin); $dst.Write($B, 0, $B.Length) }
        # the first sectors and the hidden data, then the partitions, then the backup GPT at the end
        if ($info.Label -eq 'dos') {
            & $put (Get-EfCzMbr $info) 0
            if ($info.Files.Hidden) { & $put ([IO.File]::ReadAllBytes($info.Files.Hidden)) $ss }
            foreach ($e in @(Get-EfCzEbrs $info)) {
                $cur = New-Object byte[] 512; [void]$dst.Seek([long]$e.Lba * $ss, [IO.SeekOrigin]::Begin); [void]$dst.Read($cur, 0, 512)
                if (-not (@($cur | Where-Object { $_ -ne 0 }).Count)) { & $put $e.Bytes ([long]$e.Lba * $ss) }
            }
        } else {
            if ($info.Files.Hidden) { & $put ([IO.File]::ReadAllBytes($info.Files.Hidden)) $ss }
            & $put ([IO.File]::ReadAllBytes($info.Files.Gpt1)) 0
            if ($info.Files.Gpt2) { $g2 = [IO.File]::ReadAllBytes($info.Files.Gpt2); & $put $g2 ($size - $g2.Length) }
        }
        $r.Lines += ('Clonezilla image ' + $info.Dir + ': disk ' + $info.Disk + ', ' + $info.Label.ToUpper() + ', ' + $size + ' bytes, ' + $info.Parts.Count + ' partition image(s)')
        foreach ($n in $info.Notes) { $r.Lines += ('  note: ' + $n) }
        foreach ($p in $info.Parts) {
            $P2 = [pscustomobject]@{ Dev = $p.Dev; Comp = $p.Comp; Files = $p.Files; Start = $p.Start; Sector = $ss }
            $pr = Restore-EfCzPartition $P2 $dst ([long]$p.Size * $ss) $JoinDir $OnProgress $ShouldStop
            if ($pr.Stopped) { $r.Stopped = $true; return $r }
            if (-not $pr.Ok) { $r.Message = ('The image of ' + $p.Dev + ' (' + [IO.Path]::GetFileName([string]$p.Files[0]) + '): ' + $pr.Message); return $r }
            $r.Lines += ('  ' + $p.Dev + ': ' + $pr.Fs + ', partclone ' + $pr.Ver + ', ' + $pr.Used + ' of ' + $pr.Total + ' blocks of ' + $pr.BlockSize + ' bytes, ' + $pr.Strips + ' checksum strips ok' + $(if ($pr.NoLastSum) { ' (no checksum after the last short strip)' } else { '' }))
        }
        $dst.Flush(); $r.Bytes = [long]$dst.Length; $r.Ok = $true
    } catch {
        $r.Message = ('The Clonezilla image cannot be rebuilt (' + ([string]$_.Exception.Message).TrimEnd('.') + ')')
    } finally { if ($dst) { try { $dst.Close() } catch { } } }
    return $r
}

# ---------------------------------------------------------------------------------------------------------------
# Macrium Reflect X images (2544A, step 5 of 2540B). A .mrimgx image is turned into a VHDX by img_to_vhdx.exe, which is
# Macrium's own demonstration program (MIT licence, github.com/macrium/mrimgx_file_layout, src/IMG_TO_VHDX.md), built
# from its published source. It creates a dynamic VHDX, attaches it as a disk (needs an administrator: the PE is one) and
# restores the image onto that disk. Effigi runs it hidden with -k (the disk ID is left as it was; no waiting for a key),
# takes the VHDX as the From image from there on, and deletes it when the job has ended. A .mrimgx is known by its LAST
# 12 bytes (MACRIUM_FILE), not by its name or its first bytes: the first bytes are a zstd frame, so a .mrimgx must be
# tested before a .zst. Information (disk size, kind of backup, encryption, chain) comes from the tool's -j output (the
# JSON in the image), run with RunAsInvoker so that it needs no administrator.
# Experimental support: written from the published layout and checked on Macrium's own demo image (one partition).
# ---------------------------------------------------------------------------------------------------------------

$script:EfMrDir = ''
$script:EfNoMr = 'img_to_vhdx.exe (Macrium''s own converter) is missing from this stick, so Macrium Reflect X images (.mrimgx) cannot be read. Make the stick again with the Ianitor builder.'
$script:EfMrNoRead = 'Macrium images are read as experimental support: Effigi has only read Macrium''s own demo image so far.'

function Set-EffigiMr([string]$Dir) { $script:EfMrDir = $Dir }

function Get-EffigiMrTool {
    # where img_to_vhdx.exe is: the folder set with Set-EffigiMr, else beside this file (effigi\, effigi\macrium). '' = not there.
    foreach ($d in @($script:EfMrDir, (Join-Path $PSScriptRoot 'effigi'), (Join-Path $PSScriptRoot 'effigi\macrium'))) {
        if (-not $d) { continue }
        $p = Join-Path $d 'img_to_vhdx.exe'
        if (Test-Path -LiteralPath $p) { return (Get-Item -LiteralPath $p).FullName }
    }
    return ''
}

function Test-EfIsAdmin {
    try { return ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) } catch { return $false }
}

function Test-EfMrFooter([string]$Path) {
    # the last 20 bytes of a Macrium Reflect X file: an 8-byte offset and the 12 bytes MACRIUM_FILE. $true = it is one.
    try {
        if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
        $fs = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
        try {
            if ($fs.Length -lt 64) { return $false }
            [void]$fs.Seek(-12, 'End'); $b = New-Object byte[] 12
            if ($fs.Read($b, 0, 12) -ne 12) { return $false }
            return ([Text.Encoding]::ASCII.GetString($b, 0, 12) -ceq 'MACRIUM_FILE')
        } finally { $fs.Close() }
    } catch { return $false }
}

function Invoke-EfMrJson {
    # img_to_vhdx.exe <file> -j, hidden, as the user who runs it (RunAsInvoker: the JSON needs no administrator).
    # @{ Ok; Json (the object); Text; Err; Code }
    param([Parameter(Mandatory = $true)][string]$Exe, [Parameter(Mandatory = $true)][string]$Path)
    $r = @{ Ok = $false; Json = $null; Text = ''; Err = ''; Code = -1 }
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $Exe; $psi.Arguments = ('"' + $Path + '" -j')
    $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $psi.EnvironmentVariables['__COMPAT_LAYER'] = 'RunAsInvoker'
    $p = $null
    try {
        $p = [Diagnostics.Process]::Start($psi)
        $errT = $p.StandardError.ReadToEndAsync()
        $out = $p.StandardOutput.ReadToEnd()
        if (-not $p.WaitForExit(120000)) { try { $p.Kill() } catch { } ; $r.Err = 'it did not answer in two minutes'; return $r }
        $r.Code = $p.ExitCode; $r.Text = $out
        try { $r.Err = ([string]$errT.Result).Trim() } catch { }
        $a = $out.IndexOf('{'); $z = $out.LastIndexOf('}')
        if ($a -ge 0 -and $z -gt $a) { try { $r.Json = ConvertFrom-Json -InputObject $out.Substring($a, $z - $a + 1); $r.Ok = $true } catch { $r.Err = ('its answer could not be read (' + $_.Exception.Message + ')') } }
    } catch { $r.Err = [string]$_.Exception.Message } finally { if ($p) { try { $p.Dispose() } catch { } } }
    return $r
}

function Get-EffigiMrInfo {
    # what a Macrium Reflect X image holds: @{ Ok; Message; DiskSize; SectorSize; DiskNumber; Disks; BackupType; Increment;
    # Version; Files (the image's own files, this one first); Missing (earlier images of a chain that are not beside it);
    # UsedBytes (what the file systems use, from the image's own numbers); FileBytes; Notes }. NOT proof that every block
    # reads: the restore is.
    param([Parameter(Mandatory = $true)][string]$Path)
    $r = @{ Ok = $false; Message = ''; DiskSize = [long]0; SectorSize = 512; DiskNumber = -1; Disks = 1; BackupType = ''; Increment = 0; Version = ''
            Files = @(); Missing = @(); UsedBytes = [long]0; FileBytes = [long]0; Notes = @() }
    if ([IO.Path]::GetExtension($Path) -match '(?i)^\.mrbakx$') { $r.Message = 'This is a Macrium File and Folder backup (.mrbakx): it holds files, not a disk, so Effigi cannot use it.'; return $r }
    if (-not (Test-EfMrFooter $Path)) { $r.Message = 'This file ends in .mrimgx but is not a Macrium Reflect X image (its last 12 bytes are not MACRIUM_FILE). It may be damaged or cut short. Effigi cannot use it.'; return $r }
    $exe = Get-EffigiMrTool
    if (-not $exe) { $r.Message = $script:EfNoMr; return $r }
    $j = Invoke-EfMrJson $exe $Path
    if (-not $j.Ok) {
        $why = (($j.Err + ' ' + $j.Text) -replace '\s+', ' ').Trim()
        if ($why -match '(?i)password|encrypt|decrypt') { $r.Message = 'This Macrium image is encrypted. Effigi cannot ask for its password yet: restore it in Macrium Reflect X, or make an unencrypted image, first.'; return $r }
        if ($why -match '(?i)version|not supported|unsupported|invalid') { $r.Message = ('The Macrium converter cannot read this image (' + $why.Substring(0, [math]::Min(160, $why.Length)) + '). Macrium''s open layout is for Reflect X; images from Reflect 8 and earlier (.mrimg) are not readable.'); return $r }
        $r.Message = ('The Macrium converter cannot read this image' + $(if ($why) { ' (' + $why.Substring(0, [math]::Min(160, $why.Length)) + ')' } else { '' }) + '.'); return $r
    }
    $js = $j.Json
    try {
        if ($js._encryption -and $js._encryption.enable) { $r.Message = 'This Macrium image is encrypted. Effigi cannot ask for its password yet: restore it in Macrium Reflect X, or make an unencrypted image, first.'; return $r }
        $h = $js._header
        $r.BackupType = [string]$h.backup_type; $r.Increment = [int]$h.increment_number; $r.Disks = [int]$h.imaged_disks_count
        $mr = $js._auxiliary_data.macrium_reflect; if ($mr) { $r.Version = ('v' + [string]$mr.file_version + '.' + [string]$mr.build) }
        if ([string]$js._auxiliary_data.backup_definition.file_type -eq 'files' -or [string]$h.backup_format -eq 'files') { $r.Message = 'This Macrium backup holds files, not a disk, so Effigi cannot use it.'; return $r }
        if ($h.split_file) { $r.Message = 'This is a part of a split Macrium image, but not the last one. Pick the LAST file of the split image (the converter reads the others from the same folder).'; return $r }
        $disks = @($js.disks)
        if (-not $disks.Count) { $r.Message = 'This Macrium image holds no disk.'; return $r }
        $d = $disks[0]
        $r.DiskNumber = [int]$d._header.disk_number
        $r.DiskSize = [long]$d._geometry.disk_size; $r.SectorSize = [int]$d._geometry.bytes_per_sector
        if ($r.SectorSize -lt 512) { $r.SectorSize = 512 }
        if ($disks.Count -gt 1) { $r.Notes += ('The image holds ' + $disks.Count + ' disks; Effigi takes disk ' + $r.DiskNumber + ', the first.') }
        $dir = Split-Path -Parent ([IO.Path]::GetFullPath($Path)); $me = [IO.Path]::GetFileName($Path)
        $files = @{}; $files[$me] = $true
        foreach ($p in @($d.partitions)) {
            $fsx = $p._file_system; $len = [long]$p._geometry.length
            if ($fsx -and [long]$fsx.total_clusters -gt 0 -and [long]$fsx.sectors_per_cluster -gt 0) {
                $used = ([long]$fsx.total_clusters - [long]$fsx.free_clusters) * [long]$fsx.sectors_per_cluster * [long]$r.SectorSize
                $r.UsedBytes += [long][math]::Min($used, $len)
            } else { $r.UsedBytes += $len }
            # only an incremental or a differential image builds on earlier files (the names in a full image's own history
            # are not reliable: Macrium's demo image lists its own name with another ending)
            if ($r.BackupType -in @('incremental', 'differential') -or $r.Increment -gt 0) {
                foreach ($f in @($p._header.file_history)) { if ($f -and $f.file_name) { $files[[IO.Path]::GetFileName(([string]$f.file_name -replace '/', '\'))] = $true } }
            }
        }
        foreach ($n in @($files.Keys | Sort-Object)) {
            $fp = Join-Path $dir $n
            if (-not (Test-Path -LiteralPath $fp -PathType Leaf) -and $n -match '(?i)\.mrimg$') { $fp = Join-Path $dir ($n + 'x') }   # an old name without the x
            if (Test-Path -LiteralPath $fp -PathType Leaf) { if ($n -ne $me) { $r.Files += $fp } ; $r.FileBytes += [long](Get-Item -LiteralPath $fp).Length } else { $r.Missing += $n }
        }
        $r.Files = @($Path) + @($r.Files)
    } catch { $r.Message = ('The Macrium image could not be read (' + ([string]$_.Exception.Message).TrimEnd('.') + ').'); return $r }
    if ($r.Missing.Count) {
        $kind = $(if ($r.BackupType -in @('incremental', 'differential')) { 'a ' + $r.BackupType + ' backup' } else { 'one of a set' })
        $r.Message = ('This Macrium image is ' + $kind + ', and the image file(s) it builds on are not in the same folder: ' + (($r.Missing | Select-Object -First 4) -join ', ') + $(if ($r.Missing.Count -gt 4) { ' and more' } else { '' }) + '. Put the whole set in one folder and pick the newest file.')
        return $r
    }
    if ($r.DiskSize -le 0) { $r.Message = 'The Macrium image holds a disk of no size.'; return $r }
    $r.Ok = $true
    return $r
}

function Get-EffigiMrNeed {
    # the room the VHDX working file may take: what the file systems use plus a fifth and 768 MiB (the VHDX is dynamic: it
    # only takes what is written, in blocks), never more than the whole disk plus 64 MiB. An ESTIMATE, not an upper bound:
    # data scattered over the whole disk can take more; the job then stops in plain words and deletes the half file.
    param([Parameter(Mandatory = $true)]$Info)
    $need = [long]([double]$Info.UsedBytes * 1.2) + 768MB
    return [long][math]::Min($need, [long]$Info.DiskSize + 64MB)
}

function Get-EffigiMrWorkDir([string]$Image, [string]$Where) {
    # a folder of its own, made new for the converter (it DELETES a .vhdx of the same name in its output folder, so it never
    # writes beside the user's files): name.effigi-macrium\
    $leaf = ([IO.Path]::GetFileNameWithoutExtension($Image) -replace '[^A-Za-z0-9 ._-]', '_')
    return [IO.Path]::Combine($Where, ($leaf + '.effigi-macrium'))
}

function Get-EffigiMrMark($Info, [string]$Path) {
    $s = [string]$Info.DiskSize + ' ' + [string]$Info.DiskNumber
    foreach ($f in @($Info.Files)) { $i = Get-Item -LiteralPath $f; $s += (' ' + $i.Name + ':' + $i.Length + ':' + $i.LastWriteTimeUtc.Ticks) }
    return $s
}

function Get-EffigiMrArgs {
    # img_to_vhdx.exe arguments: the file, -k (disk ID unchanged, no waiting for a key), -d (the disk), -o (the folder)
    param([Parameter(Mandatory = $true)][string]$Image, [Parameter(Mandatory = $true)][string]$OutDir, [int]$Disk = -1)
    return ('"' + $Image + '" -k ' + $(if ($Disk -ge 0) { '-d ' + $Disk + ' ' } else { '' }) + '-o "' + $OutDir + '"')
}

function Start-EffigiMr {
    # starts the converter hidden; output to <OutBase>.out.txt / .err.txt (stdin from an empty file: it never waits for a key)
    param([string]$Exe, [string]$ArgLine, [string]$OutBase)
    [IO.File]::WriteAllText(($OutBase + '.in.txt'), '', (New-Object Text.ASCIIEncoding))
    $p = Start-Process -FilePath $Exe -ArgumentList $ArgLine -NoNewWindow -PassThru -RedirectStandardInput ($OutBase + '.in.txt') -RedirectStandardOutput ($OutBase + '.out.txt') -RedirectStandardError ($OutBase + '.err.txt')
    $null = $p.Handle
    return $p
}

function Read-EffigiMrPct([string]$OutBase) {
    # the last "42%" the converter printed, 0..100
    $t = ''; try { $fs = [IO.File]::Open(($OutBase + '.out.txt'), 'Open', 'Read', 'ReadWrite'); try { $t = (New-Object IO.StreamReader($fs)).ReadToEnd() } finally { $fs.Close() } } catch { return 0.0 }
    $m = [regex]::Matches($t, '(\d{1,3})%')
    if (-not $m.Count) { return 0.0 }
    return [double][math]::Min(100, [double]$m[$m.Count - 1].Groups[1].Value)
}

function Get-EfMrWhy([string]$Text) {
    # what the converter said when it failed, in plain words
    $t = ($Text -replace '[\r\n]+', ' ' -replace '\s+', ' ').Trim()
    if ($t -match 'Failed to write to file') { return 'Windows refused the converter access to the new disk (security software on this computer can do that)' }
    if ($t -match '(?i)password|decrypt') { return 'the image is encrypted' }
    if ($t -match '(?i)access is denied|elevat|administrator') { return 'the converter needs administrator rights' }
    $l = @(($Text -replace "`r", '') -split "`n" | Where-Object { $_ -match '\S' -and $_ -notmatch '^\s*Progress:' -and $_ -notmatch '^[=\s]*$' -and $_ -notmatch 'DISCLAIMER|demonstration|warranty|Use this software|It shows how' })
    if ($l.Count) { return ([string]$l[$l.Count - 1]).Trim().TrimEnd('.') }
    return 'no reason was given'
}

# ---------------------------------------------------------------------------------------------------------------
# Clonezilla images WRITTEN (2540B step 6; answers 2550A 2551A 2552B 2553B). A finished raw copy of a disk (the working
# file every E01 and .zst result goes through) becomes a Clonezilla folder: one partclone image (format 0002, a CRC-32
# after every strip of blocks) per partition, packed with zstd, and the small files that describe the disk. An NTFS
# partition holds its used clusters only (its own $Bitmap, read here from the raw file); every other partition, and
# anything Effigi does not know, is saved whole as "dd". One file per image; split at about 4 GB only when the result
# volume is FAT32. The finished folder is read back with Effigi's own reader and compared with the raw copy before the
# job counts as done. EXPERIMENTAL: no real Clonezilla has restored one yet (the small files follow the documents that
# were found, which disagree on some details).
# ---------------------------------------------------------------------------------------------------------------
$script:EfCzSplitBytes = [long]4290772992
$script:EfCzWriteNote = 'Clonezilla images are written as experimental support: a real Clonezilla has not yet restored one made by Effigi.'
$script:EfCzDiskName = 'sda'

function Set-EfCzU32([byte[]]$B, [int]$At, [long]$V) { [BitConverter]::GetBytes([uint32]$V).CopyTo($B, $At) }

function Get-EfCzNtfsBitmap {
    # the $Bitmap (MFT record 6) of the NTFS volume at -Offset in a raw file: @{ Ok; Message; Bits; Clusters; ClusterSize }.
    # Read by Effigi itself (no ntfscat: that cannot be given an offset inside a file).
    param([string]$Target, [long]$Offset, [int]$Sector = 512)
    $r = @{ Ok = $false; Message = ''; Bits = $null; Clusters = [long]0; ClusterSize = 0 }
    try {
        $b = Read-EfBytes $Target $Offset ([Math]::Max(512, $Sector))
        if ($b.Length -lt 512 -or [Text.Encoding]::ASCII.GetString($b, 3, 8) -cne 'NTFS    ') { $r.Message = 'no NTFS boot sector'; return $r }
        $bps = [int][BitConverter]::ToUInt16($b, 11); $spcRaw = [int]$b[13]
        $spc = $(if ($spcRaw -gt 128) { [int][Math]::Pow(2, 256 - $spcRaw) } else { $spcRaw })
        if ($bps -lt 256 -or $spc -lt 1) { $r.Message = 'the NTFS boot sector holds numbers that make no sense'; return $r }
        $cs = [long]$bps * $spc
        $clusters = [long][Math]::Floor([double][BitConverter]::ToUInt64($b, 0x28) / $spc)
        $mftLcn = [long][BitConverter]::ToUInt64($b, 0x30)
        $cpr = [int]$b[0x40]; if ($cpr -ge 128) { $cpr -= 256 }
        $rec = $(if ($cpr -gt 0) { [long]$cpr * $cs } else { [long][Math]::Pow(2, -$cpr) })
        if ($clusters -lt 1 -or $rec -lt 512 -or $rec -gt 65536) { $r.Message = 'the NTFS boot sector holds numbers that make no sense'; return $r }
        $m = Read-EfBytes $Target ($Offset + $mftLcn * $cs + 6 * $rec) ([int]$rec)
        if ($m.Length -lt $rec -or [Text.Encoding]::ASCII.GetString($m, 0, 4) -cne 'FILE') { $r.Message = 'MFT record 6 ($Bitmap) is not readable'; return $r }
        $usaOff = [int][BitConverter]::ToUInt16($m, 4); $usaN = [int][BitConverter]::ToUInt16($m, 6)
        for ($i = 1; $i -lt $usaN; $i++) {
            $e = $i * 512 - 2; if ($e + 2 -gt $rec -or $usaOff + 2 * $i + 2 -gt $rec) { break }
            $m[$e] = $m[$usaOff + 2 * $i]; $m[$e + 1] = $m[$usaOff + 2 * $i + 1]
        }
        $ao = [int][BitConverter]::ToUInt16($m, 20); $list = @(); $found = $false
        while ($ao + 24 -le $rec) {
            $type = [long][BitConverter]::ToUInt32($m, $ao); if ($type -eq 4294967295) { break }
            $alen = [int][BitConverter]::ToUInt32($m, $ao + 4); if ($alen -lt 24 -or $ao + $alen -gt $rec) { break }
            if ($type -eq 0x80 -and $m[$ao + 9] -eq 0) {
                if ($m[$ao + 8] -eq 0) { $r.Message = '$Bitmap is stored inside its record (not a bitmap Effigi expects)'; return $r }
                $p = $ao + [int][BitConverter]::ToUInt16($m, $ao + 32); $end = $ao + $alen; $lcn = [long]0
                while ($p -lt $end -and $m[$p] -ne 0) {
                    $h = [int]$m[$p]; $ls = $h -band 15; $os = $h -shr 4; $p++
                    if ($ls -lt 1 -or $ls -gt 8 -or $os -gt 8 -or $p + $ls + $os -gt $end) { $r.Message = '$Bitmap has a run list Effigi cannot read'; return $r }
                    $len = [long]0; for ($k = 0; $k -lt $ls; $k++) { $len = $len -bor ([long]$m[$p + $k] -shl (8 * $k)) }; $p += $ls
                    if ($os -gt 0) {
                        $off = [long]0; for ($k = 0; $k -lt $os; $k++) { $off = $off -bor ([long]$m[$p + $k] -shl (8 * $k)) }
                        if ($os -lt 8 -and ($m[$p + $os - 1] -band 0x80)) { $off = $off - ([long]1 -shl (8 * $os)) }
                        $p += $os; $lcn += $off; $list += , @($lcn, $len)
                    } else { $list += , @([long]-1, $len) }
                }
                $found = $true; break
            }
            $ao += $alen
        }
        if (-not $found -or -not $list.Count) { $r.Message = '$Bitmap has no data runs'; return $r }
        $need = [long][Math]::Ceiling($clusters / 8.0)
        $bits = New-Object byte[] $need; $pos = [long]0
        foreach ($ru in $list) {
            if ($pos -ge $need) { break }
            $take = [Math]::Min([long]$ru[1] * $cs, $need - $pos); $done = [long]0
            if ([long]$ru[0] -ge 0) {
                while ($done -lt $take) {
                    $n = [int][Math]::Min([long]16777216, $take - $done)
                    $chunk = Read-EfBytes $Target ($Offset + [long]$ru[0] * $cs + $done) $n
                    if ($chunk.Length -lt $n) { $r.Message = '$Bitmap could not be read to its end'; return $r }
                    [Array]::Copy($chunk, 0, $bits, ($pos + $done), $n); $done += $n
                }
            }
            $pos += $take
        }
        if ($pos -lt $need) { $r.Message = '$Bitmap is shorter than the volume'; return $r }
        $r.Bits = $bits; $r.Clusters = $clusters; $r.ClusterSize = [int]$cs; $r.Ok = $true
    } catch { $r.Message = ('$Bitmap could not be read (' + ([string]$_.Exception.Message).TrimEnd('.') + ')') }
    return $r
}

function Write-EfCzPtclStream {
    # one partition as a partclone image, format 0002 (CRC-32 after every strip, a fresh seed for each), into $Out.
    # -Kind 'ntfs' (the used clusters of -Bits) or 'dd' (every block). @{ Ok; Stopped; Message; Fs; Total; Used; BlockSize }
    param([IO.Stream]$Raw, [long]$PartOff, [long]$PartSize, [int]$Sector, [string]$Kind, $Bits, [long]$Clusters, [int]$ClusterSize, [IO.Stream]$Out, [scriptblock]$OnProgress, [scriptblock]$ShouldStop)
    $r = @{ Ok = $false; Stopped = $false; Message = ''; Fs = ''; Total = [long]0; Used = [long]0; BlockSize = 0 }
    $M = $script:EfCzMask
    if ($Kind -eq 'ntfs') { $fs = 'NTFS'; $bs = [int]$ClusterSize; $total = [long]$Clusters; $bm = [byte[]]$Bits }
    else { $fs = 'raw'; $bs = [int]$Sector; $total = [long][Math]::Floor($PartSize / $Sector); $bm = New-Object byte[] ([int][Math]::Ceiling($total / 8.0)); for ($i = 0; $i -lt $bm.Length; $i++) { $bm[$i] = 255 } }
    if ($total * $bs -gt $PartSize) { $r.Message = 'the file system is larger than its partition'; return $r }
    $bmLen = [int][Math]::Ceiling($total / 8.0)
    if ($bm.Length -ne $bmLen) { $t = New-Object byte[] $bmLen; [Array]::Copy($bm, $t, [Math]::Min($bm.Length, $bmLen)); $bm = $t }
    if (($total % 8) -ne 0) { $bm[$bmLen - 1] = [byte]($bm[$bmLen - 1] -band ((1 -shl [int]($total % 8)) - 1)) }   # bits past the last block are not blocks
    $runs = Get-EfCzRuns $bm $total
    $used = [long]$runs.Used
    $bpc = [long][Math]::Max(1, [Math]::Floor(1048576 / $bs))
    $h = New-Object byte[] 110; $a = [Text.Encoding]::ASCII
    $a.GetBytes('partclone-image').CopyTo($h, 0); $a.GetBytes('0.3.27').CopyTo($h, 16); $a.GetBytes('0002').CopyTo($h, 30)
    $h[34] = 0xDE; $h[35] = 0xC0
    $a.GetBytes($fs).CopyTo($h, 36)
    [BitConverter]::GetBytes([uint64]$PartSize).CopyTo($h, 52); [BitConverter]::GetBytes([uint64]$total).CopyTo($h, 60)
    [BitConverter]::GetBytes([uint64]$used).CopyTo($h, 68); [BitConverter]::GetBytes([uint64]$used).CopyTo($h, 76)
    Set-EfCzU32 $h 84 $bs; Set-EfCzU32 $h 88 18
    [BitConverter]::GetBytes([uint16]2).CopyTo($h, 92); [BitConverter]::GetBytes([uint16]64).CopyTo($h, 94)
    [BitConverter]::GetBytes([uint16]0x20).CopyTo($h, 96); [BitConverter]::GetBytes([uint16]4).CopyTo($h, 98)
    Set-EfCzU32 $h 100 $bpc; $h[104] = 1; $h[105] = 1
    Set-EfCzU32 $h 106 ((-bnot (Get-EfCrc0 $h 0 106)) -band $M)
    $Out.Write($h, 0, 110); $Out.Write($bm, 0, $bmLen)
    $c4 = New-Object byte[] 4; Set-EfCzU32 $c4 0 ((-bnot (Get-EfCrc0 $bm 0 $bmLen)) -band $M); $Out.Write($c4, 0, 4)
    $buf = New-Object byte[] ([int]($bpc * $bs))
    $remaining = $used; $ri = 0; $rpos = [long]0; $last = [long]0
    while ($remaining -gt 0) {
        $n = [Math]::Min($bpc, $remaining); $filled = [long]0
        while ($filled -lt $n) {
            $take = [Math]::Min($n - $filled, [long]$runs.Len[$ri] - $rpos)
            [void]$Raw.Seek($PartOff + ([long]$runs.Start[$ri] + $rpos) * $bs, [IO.SeekOrigin]::Begin)
            $want = [int]($take * $bs); $got = 0
            while ($got -lt $want) { $k = $Raw.Read($buf, [int]($filled * $bs + $got), ($want - $got)); if ($k -le 0) { $r.Message = 'the raw copy ends early (it is shorter than its partition table says)'; return $r }; $got += $k }
            $filled += $take; $rpos += $take
            if ($rpos -ge [long]$runs.Len[$ri]) { $ri++; $rpos = 0 }
        }
        $bytes = [int]($n * $bs)
        $Out.Write($buf, 0, $bytes)
        Set-EfCzU32 $c4 0 ((-bnot (Get-EfCrc0 $buf 0 $bytes)) -band $M); $Out.Write($c4, 0, 4)
        $remaining -= $n
        $pos = $PartOff + ([long]$(if ($ri -lt $runs.Start.Count) { $runs.Start[$ri] + $rpos } else { $total })) * $bs
        if (($pos - $last) -ge 33554432 -or $remaining -le 0) {
            $last = $pos
            if ($OnProgress) { & $OnProgress $pos }
            if ($ShouldStop -and (& $ShouldStop)) { $r.Stopped = $true; return $r }
        }
    }
    $r.Fs = $fs; $r.Total = $total; $r.Used = $used; $r.BlockSize = $bs; $r.Ok = $true
    return $r
}

function Start-EfCzSink {
    # zstd reading its input from us (stdin) and its output going into the part files by a thread of its own, so that
    # neither pipe can block the other: @{ Proc; In; Ps; Async; Info; ErrTask }. -Split 0 = one file named -Name; else
    # -Name.aa, -Name.ab ... of -Split bytes.
    param([string]$Zstd, [int]$Level, [string]$Dir, [string]$Name, [long]$Split)
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $Zstd; $psi.Arguments = ('-q -c -T0 -' + $Level + ' --no-progress')
    $psi.UseShellExecute = $false; $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
    # Windows PowerShell's .NET takes the console's input encoding for the pipe's writer, and a UTF-8 console puts a
    # byte order mark in front of the first byte: so the console's input encoding is a BOM-less UTF-8 for the moment
    $oldEnc = $null; try { $oldEnc = [Console]::InputEncoding; [Console]::InputEncoding = New-Object Text.UTF8Encoding($false) } catch { }
    try { $p = [Diagnostics.Process]::Start($psi) } finally { try { if ($oldEnc) { [Console]::InputEncoding = $oldEnc } } catch { } }
    $info =[hashtable]::Synchronized(@{ Files = (New-Object Collections.ArrayList); Bytes = [long]0; Error = ''; Done = $false })
    $ps = [powershell]::Create()
    [void]$ps.AddScript({
        param($Src, $Dir, $Name, $Split, $Info)
        $buf = New-Object byte[] 1048576; $idx = 0; $cur = $null; $inPart = [long]0; $total = [long]0
        try {
            while (($n = $Src.Read($buf, 0, $buf.Length)) -gt 0) {
                $off = 0
                while ($n -gt 0) {
                    if (-not $cur) {
                        $fname = $Name; if ($Split -gt 0) { $fname = $Name + '.' + [string][char](97 + [int][Math]::Floor($idx / 26)) + [string][char](97 + ($idx % 26)) }
                        $full = [IO.Path]::Combine($Dir, $fname); $cur = [IO.File]::Create($full); [void]$Info.Files.Add($full); $idx++; $inPart = [long]0
                    }
                    $room = $(if ($Split -gt 0) { $Split - $inPart } else { [long]$n })
                    $take = [int][Math]::Min([long]$n, $room)
                    $cur.Write($buf, $off, $take); $off += $take; $n -= $take; $inPart += $take; $total += $take
                    if ($Split -gt 0 -and $inPart -ge $Split) { $cur.Close(); $cur = $null }
                }
            }
            $Info.Bytes = $total
        } catch { $Info.Error = [string]$_.Exception.Message } finally { if ($cur) { $cur.Close() }; $Info.Done = $true }
    }).AddArgument($p.StandardOutput.BaseStream).AddArgument($Dir).AddArgument($Name).AddArgument($Split).AddArgument($info)
    $async = $ps.BeginInvoke()
    $et = $p.StandardError.ReadToEndAsync()
    return @{ Proc = $p; In = $p.StandardInput.BaseStream; Ps = $ps; Async = $async; Info = $info; ErrTask = $et }
}

function Close-EfCzSink($S, [switch]$Abort) {
    # ends the input, waits for zstd and the copier. @{ Code; Err; Bytes; Files }
    $r = @{ Code = 0; Err = ''; Bytes = [long]0; Files = @() }
    try { if ($Abort) { try { $S.Proc.Kill() } catch { } }; $S.In.Close() } catch { }
    try { $S.Proc.WaitForExit() } catch { }
    for ($i = 0; $i -lt 6000 -and -not $S.Info.Done; $i++) { Start-Sleep -Milliseconds 20 }
    try { [void]$S.Ps.EndInvoke($S.Async) } catch { }
    try { $S.Ps.Dispose() } catch { }
    try { $r.Code = $S.Proc.ExitCode } catch { }
    try { $r.Err = ([string]$S.ErrTask.Result).Trim() } catch { }
    if ($S.Info.Error) { if ($r.Code -eq 0) { $r.Code = 1 }; $r.Err = (($r.Err + ' ' + $S.Info.Error).Trim()) }
    $r.Bytes = [long]$S.Info.Bytes; $r.Files = @($S.Info.Files)
    try { $S.Proc.Dispose() } catch { }
    return $r
}

function Get-EfCzPtSf($Tab, [long]$DiskSize, [int]$Sector, [string]$Disk) {
    # the sfdisk dump (disk-pt.sf) of the partition table
    $ss = [long]$Sector; $secs = [long]($DiskSize / $ss); $L = @()
    if ($Tab.Style -eq 'GPT') {
        $L += 'label: gpt'; $L += ('label-id: ' + $Tab.DiskGuid); $L += ('device: /dev/' + $Disk); $L += 'unit: sectors'
        $L += 'first-lba: 34'; $L += ('last-lba: ' + ($secs - 34)); $L += ('sector-size: ' + $Sector); $L += ''
        foreach ($p in $Tab.Partitions) {
            $L += ('/dev/' + $Disk + $p.Index + ' : start=' + ([long]($p.Offset / $ss)) + ', size=' + ([long]($p.Size / $ss)) + ', type=' + $p.TypeGuid + ', uuid=' + $p.PartGuid + $(if ($p.Name) { ', name="' + ($p.Name -replace '[^\x20-\x7E]', '_' -replace '"', '_') + '"' } else { '' }))
        }
    } else {
        $L += 'label: dos'; $L += ('label-id: 0x' + ('{0:x8}' -f [long]$Tab.Signature)); $L += ('device: /dev/' + $Disk); $L += 'unit: sectors'; $L += ('sector-size: ' + $Sector); $L += ''
        foreach ($p in $Tab.Partitions) {
            $L += ('/dev/' + $Disk + $p.Index + ' : start=' + ([long]($p.Offset / $ss)) + ', size=' + ([long]($p.Size / $ss)) + ', type=' + ('{0:x}' -f [int]$p.MbrType) + $(if ($p.Active) { ', bootable' } else { '' }))
        }
    }
    return ((($L -join "`n") + "`n"))
}

function Invoke-EffigiCzWrite {
    # a raw disk file as a Clonezilla image folder (-To, which must not exist). On a stop or a failure the half folder is
    # deleted. @{ Ok; Stopped; Message; Lines; Bytes; Files; Parts }
    param([Parameter(Mandatory = $true)][string]$Raw, [Parameter(Mandatory = $true)][string]$To, [string]$Level = 'normal', [int]$Sector = 512, [long]$SplitBytes = 0,
          [scriptblock]$OnProgress, [scriptblock]$ShouldStop, [string]$Zstd = '')
    $r = @{ Ok = $false; Stopped = $false; Message = ''; Lines = @(); Bytes = [long]0; Files = @(); Parts = @() }
    if (-not $Zstd) { $Zstd = (Get-EffigiPackTools).Zstd }
    if (-not $Zstd) { $r.Message = $script:EfNoZstd; return $r }
    if (-not (Test-Path -LiteralPath $Raw)) { $r.Message = ('The raw copy to pack is not there: ' + $Raw + '.'); return $r }
    if (Test-Path -LiteralPath $To) { $r.Message = 'A folder or file with this name is already there. Change the name.'; return $r }
    $lv = $script:EfPackLevels[$Level]; if (-not $lv) { $lv = 3 }
    $disk = $script:EfCzDiskName
    $size = [long](Get-Item -LiteralPath $Raw).Length
    $made = $false; $src = $null; $sink = $null
    try {
        $tab = Read-EffigiTable -Target $Raw -Size $size -Sector $Sector
        if ($tab.Style -eq 'RAW' -or -not @($tab.Partitions).Count) { $r.Message = 'This disk has no partition table Effigi can read (GPT or MBR with at least one partition), so it cannot be written as a Clonezilla image of a disk.'; return $r }
        New-Item -ItemType Directory -Path $To -ErrorAction Stop | Out-Null; $made = $true
        $src = [IO.File]::Open($Raw, 'Open', 'Read', 'ReadWrite')
        $r.Lines += ('Clonezilla image ' + $To + ': ' + $tab.Style + ' disk of ' + $size + ' bytes, ' + @($tab.Partitions).Count + ' partition(s), zstd level ' + $lv)
        $names = @()
        foreach ($p in $tab.Partitions) {
            $dev = $disk + $p.Index
            if ([long]$p.Size -lt $Sector) { $r.Lines += ('  ' + $dev + ': empty partition, no image'); continue }
            $kind = 'dd'; $bm = $null; $why = ''
            if ($p.Kind -eq 'extended') { $why = 'an extended partition, saved whole' }
            else {
                $boot = Read-EfBytes $Raw ([long]$p.Offset) 512
                if ($boot.Length -ge 11 -and [Text.Encoding]::ASCII.GetString($boot, 3, 8) -ceq 'NTFS    ') {
                    $bm = Get-EfCzNtfsBitmap -Target $Raw -Offset ([long]$p.Offset) -Sector $Sector
                    if ($bm.Ok -and [long]$bm.Clusters * $bm.ClusterSize -le [long]$p.Size) { $kind = 'ntfs' } else { $why = ('NTFS, but ' + $(if ($bm.Message) { $bm.Message } else { 'the volume is larger than its partition' }) + ': saved whole') }
                } else { $why = 'not NTFS (or not known): saved whole' }
            }
            $fsn = $(if ($kind -eq 'ntfs') { 'ntfs' } else { 'dd' })
            $name = $dev + '.' + $fsn + '-ptcl-img.zst'
            $sink = Start-EfCzSink $Zstd $lv $To $name $SplitBytes
            $base = [long]$p.Offset
            $prog = $(if ($OnProgress) { $OnProgress } else { $null })
            $w = Write-EfCzPtclStream -Raw $src -PartOff ([long]$p.Offset) -PartSize ([long]$p.Size) -Sector $Sector -Kind $kind -Bits $(if ($bm) { $bm.Bits } else { $null }) -Clusters $(if ($bm) { [long]$bm.Clusters } else { [long]0 }) -ClusterSize $(if ($bm) { [int]$bm.ClusterSize } else { 0 }) -Out $sink.In -OnProgress $prog -ShouldStop $ShouldStop
            if ($w.Stopped) { [void](Close-EfCzSink $sink -Abort); $sink = $null; $r.Stopped = $true; return $r }
            if (-not $w.Ok) { [void](Close-EfCzSink $sink -Abort); $sink = $null; $r.Message = ('The image of ' + $dev + ' could not be made: ' + $w.Message + '.'); return $r }
            $c = Close-EfCzSink $sink; $sink = $null
            if ([int]$c.Code -ne 0) { $r.Message = ('zstd could not pack the image of ' + $dev + ': ' + $(if ($c.Err) { $c.Err } else { 'it stopped with an error' }) + '.'); return $r }
            if ($SplitBytes -le 0 -and $c.Files.Count -ne 1) { $r.Message = ('zstd made ' + $c.Files.Count + ' files for ' + $dev + ' instead of one.'); return $r }
            $r.Bytes += [long]$c.Bytes; $r.Files += @($c.Files); $names += $dev
            $r.Parts += [pscustomobject]@{ Dev = $dev; Fs = $fsn; Used = [long]$w.Used; Total = [long]$w.Total; BlockSize = [int]$w.BlockSize; Packed = [long]$c.Bytes }
            $r.Lines += ('  ' + $dev + ': ' + $fsn + $(if ($why) { ' (' + $why + ')' } else { '' }) + ', ' + $w.Used + ' of ' + $w.Total + ' blocks of ' + $w.BlockSize + ' bytes, packed to ' + $c.Bytes + ' bytes in ' + $c.Files.Count + ' file(s)')
        }
        if (-not $names.Count) { $r.Message = 'No partition could be written.'; return $r }
        # ---- the small files (2553B)
        $enc = New-Object Text.ASCIIEncoding
        $put = { param([string]$N, [string]$T) [IO.File]::WriteAllText([IO.Path]::Combine($To, $N), $T, $enc) }
        $putb = { param([string]$N, [byte[]]$B) [IO.File]::WriteAllBytes([IO.Path]::Combine($To, $N), $B) }
        $first = [long]($tab.Partitions | ForEach-Object { $_.Offset } | Measure-Object -Minimum).Minimum
        $ss = [long]$Sector
        & $put ($disk + '-pt.sf') (Get-EfCzPtSf $tab $size $Sector $disk)
        & $put ($disk + '-pt.parted') ("Model: Effigi (experimental)`nDisk /dev/" + $disk + ': ' + [long]($size / $ss) + "s`nSector size (logical/physical): " + $Sector + 'B/' + $Sector + "B`nPartition Table: " + $(if ($tab.Style -eq 'GPT') { 'gpt' } else { 'msdos' }) + "`n")
        & $put 'parts' (($names -join ' ') + "`n")
        & $put 'disk' ($disk + "`n")
        & $put 'dev-fs.list' ("# <Device name> <File system>`n" + ((@($r.Parts) | ForEach-Object { '/dev/' + $_.Dev + ' ' + $(if ($_.Fs -eq 'dd') { 'raw' } else { $_.Fs }) }) -join "`n") + "`n")
        & $put 'blkdev.list' ('# NAME SIZE TYPE' + "`n" + '/dev/' + $disk + ' ' + $size + " disk`n" + ((@($tab.Partitions) | ForEach-Object { '/dev/' + $disk + $_.Index + ' ' + $_.Size + ' part' }) -join "`n") + "`n")
        & $put 'blkid.list' ((@($tab.Partitions) | ForEach-Object { '/dev/' + $disk + $_.Index + ': ' + $(if ($_.PartGuid) { 'PARTUUID="' + $_.PartGuid.ToLowerInvariant() + '"' } else { '' }) }) -join "`n") + "`n"
        & $put 'clonezilla-img' ("Clonezilla-style image folder made by Effigi in IanitorPE (experimental support: not yet restored by a real Clonezilla).`n")
        & $put 'Info-saved-by-cmd.txt' ("Made by Effigi (IanitorPE), not by Clonezilla. Each partition is a partclone image (format 0002, CRC-32 strips) packed with zstd. NTFS partitions hold their used clusters only; everything else is saved whole as dd.`nEXPERIMENTAL: a real Clonezilla has not yet restored this folder.`n")
        $f0 = [IO.File]::Open($Raw, 'Open', 'Read', 'ReadWrite')
        try {
            $rd = { param([long]$At, [int]$N) $b = New-Object byte[] $N; [void]$f0.Seek($At, [IO.SeekOrigin]::Begin); $got = 0; while ($got -lt $N) { $k = $f0.Read($b, $got, ($N - $got)); if ($k -le 0) { break }; $got += $k }; return , $b }
            if ($tab.Style -eq 'GPT') {
                & $putb ($disk + '-gpt-1st') (& $rd 0 ([int](34 * $ss)))
                & $putb ($disk + '-gpt-2nd') (& $rd ($size - 33 * $ss) ([int](33 * $ss)))
            } else {
                & $putb ($disk + '-mbr') (& $rd 0 512)
                if ($first -gt $ss -and $first -le (2048 * $ss)) { & $putb ($disk + '-hidden-data-after-mbr') (& $rd $ss ([int]($first - $ss))) }
            }
        } finally { $f0.Close() }
        $r.Files = @(Get-ChildItem -LiteralPath $To -File | ForEach-Object { $_.FullName })
        $r.Ok = $true
    } catch { $r.Message = ('The Clonezilla image could not be made (' + ([string]$_.Exception.Message).TrimEnd('.') + ')') }
    finally {
        if ($sink) { try { [void](Close-EfCzSink $sink -Abort) } catch { } }
        if ($src) { try { $src.Close() } catch { } }
        if (-not $r.Ok -and $made -and (Test-Path -LiteralPath $To)) { try { Remove-Item -LiteralPath $To -Recurse -Force -ErrorAction Stop } catch { $r.Message = ($r.Message + ' The half folder could not be deleted: ' + $To) } }
    }
    return $r
}

function Test-EffigiCzWritten {
    # the folder just written, read back with Effigi's own reader (every checksum, unpacked) and compared with the raw
    # copy it came from. @{ Ok; Stopped; Message; Lines }
    param([Parameter(Mandatory = $true)][string]$Folder, [Parameter(Mandatory = $true)][string]$Raw, [string]$JoinDir = '', [scriptblock]$OnProgress, [scriptblock]$ShouldStop)
    $r = @{ Ok = $false; Stopped = $false; Message = ''; Lines = @() }
    $size = [long](Get-Item -LiteralPath $Raw).Length
    $info = Get-EffigiCzInfo $Folder
    if (-not $info.Ok) { $r.Message = ('the folder cannot be read back: ' + $info.Message); return $r }
    if ([long]$info.DiskSize -ne $size) { $r.Message = ('the folder says a disk of ' + $info.DiskSize + ' bytes, the raw copy is ' + $size); return $r }
    $cmp = $null
    try {
        $cmp = [IO.File]::Open($Raw, 'Open', 'Read', 'ReadWrite')
        $ss = [long]$info.Sector
        # the small files against the raw copy
        foreach ($k in @('Mbr', 'Gpt1', 'Hidden')) {
            if (-not $info.Files[$k]) { continue }
            $b = [IO.File]::ReadAllBytes($info.Files[$k]); $x = New-Object byte[] $b.Length
            [void]$cmp.Seek($(if ($k -eq 'Hidden') { $ss } else { 0 }), [IO.SeekOrigin]::Begin); [void]$cmp.Read($x, 0, $x.Length)
            if ([BitConverter]::ToString($b) -ne [BitConverter]::ToString($x)) { $r.Message = ('the file ' + [IO.Path]::GetFileName([string]$info.Files[$k]) + ' differs from the start of the raw copy'); return $r }
        }
        if ($info.Files.Gpt2) {
            $b = [IO.File]::ReadAllBytes($info.Files.Gpt2); $x = New-Object byte[] $b.Length
            [void]$cmp.Seek($size - $b.Length, [IO.SeekOrigin]::Begin); [void]$cmp.Read($x, 0, $x.Length)
            if ([BitConverter]::ToString($b) -ne [BitConverter]::ToString($x)) { $r.Message = 'the backup GPT file differs from the end of the raw copy'; return $r }
        }
        foreach ($p in $info.Parts) {
            $P2 = [pscustomobject]@{ Dev = $p.Dev; Comp = $p.Comp; Files = $p.Files; Start = $p.Start; Sector = $ss }
            $pr = Restore-EfCzPartition $P2 $null ([long]$p.Size * $ss) $JoinDir $OnProgress $ShouldStop $cmp
            if ($pr.Stopped) { $r.Stopped = $true; return $r }
            if (-not $pr.Ok) { $r.Message = ('the image of ' + $p.Dev + ': ' + $pr.Message); return $r }
            $r.Lines += ('  ' + $p.Dev + ': ' + $pr.Fs + ', ' + $pr.Used + ' of ' + $pr.Total + ' blocks read back and equal to the raw copy, ' + $pr.Strips + ' checksum strips ok')
        }
        $r.Ok = $true
    } catch { $r.Message = ('the folder could not be compared (' + ([string]$_.Exception.Message).TrimEnd('.') + ')') }
    finally { if ($cmp) { try { $cmp.Close() } catch { } } }
    return $r
}

# End of IanitorEffigi.ps1 library.
