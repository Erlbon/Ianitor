<#
  IanitorDisks.ps1 - Ianitor disk-management panel over the Windows Storage API.

  Dual role:
    - DOT-SOURCED as a library: defines Get-DiskModel / Format-DiskReport / New-DiskPanel. The
      "Disks & hardware" shell (ianitor-disks-hardware.ps1) calls New-DiskPanel to host it as a tab.
    - RUN DIRECTLY: a standalone window / -Probe / -Save / -RenderPng.

  This is the embeddable form of the disk manager (decision B, 29 Nov: pair it with the health
  panel in one window). Same verified logic as the earlier ianitor-diskman.ps1: see every disk and
  partition, bring a disk online, clear read-only, assign / change / remove a drive letter, set a
  partition active, create / delete a partition, resize, format, initialise a RAW disk. No one-stroke
  whole-disk wipe here: "Wipe this disk..." opens Viper. Every write is confirmed; data-losing ones make
  you type the target first; deleting a system/boot/recovery partition warns before the confirm.

  The hub (1424B part 2a, 4 Dec 2026): the cards are the disk suite's shared card (IanitorDiskCard.ps1, 1421A) with
  the clickable map as the strip; a chosen disk gets the hub buttons (Copy to a new disk, Fake drive check, Find lost
  partitions, Recover formatted disk, Wipe this disk), each opening its tool with the disk chosen (1425A 1422A); every
  change refuses a disk another tool is using (1426A); the disks are read again when a tool opened from here ends and
  when a disk comes or goes, and the status says what changed (1428A). New-DiskPanel -Disk N opens with N chosen and
  the others folded.

  Phase 2 (review cards 1500-1518, 4 Dec 2026): a disk handed over is checked by Resolve-IanitorHandOff (-DiskKey: another
  disk under the number is never chosen; a refused one is folded on its greyed card; 1500 1501); every card has its
  "Windows found on C:" line (1502); every change runs inside Invoke-IanitorDiskWork, chkdsk /f with its child's PID
  (1503); the map takes its colours from the shared bar (1504); sizes are Format-IanitorDiskSize (1506); refusals are the
  shared words (1507); a "disk changed" note from a tool that stays open triggers a re-read (1511); the buttons name what
  they act on and the chosen card is scrolled into view (1512); writing buttons are greyed before the click on a disk in
  use and on the stick (1513 1514); the hub buttons are always there, greyed until a disk is chosen (1515); what changed is
  one line per disk with the time at the top (1516); two groups, an icon on every button, Wipe last in red (1517); the
  window opens tall (1518, ianitor-disks-hardware.ps1).

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1 + IanitorCommon.ps1.
  Storage API: Microsoft (OS). The only partition tool on the stick since 6 Dec 2026 (Partition Expert removed).
#>
# PURE LIBRARY - dot-source this (defines the functions, runs no UI). The standalone
# window / -Probe / -Save / -RenderPng launcher is ianitor-diskman.ps1.

# 307: the "disk controller needs a driver" check and Load driver (a pure library too; it ships beside this file)
if (-not (Get-Command Get-IanitorStorageProblem -ErrorAction SilentlyContinue) -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'IanitorStorage.ps1'))) { . (Join-Path $PSScriptRoot 'IanitorStorage.ps1') }
# 530B-535B: what is really on a partition Windows calls "Unknown" (ext4, ZFS, LUKS ...), read-only, beside this file
if (-not (Get-Command Resolve-IanitorPartitionId -ErrorAction SilentlyContinue) -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'IanitorProbe.ps1'))) { . (Join-Path $PSScriptRoot 'IanitorProbe.ps1') }
# 536A-540A: the partition-table backup before every change to the table, and Restore table... (the Copy to a new disk
# session's shared helper, a pure library beside this file). Without it a change asks "go on without a backup?" (538A).
if (-not (Get-Command Start-IanitorChkdsk -ErrorAction SilentlyContinue)) { . (Join-Path $PSScriptRoot 'IanitorChkdsk.ps1') }   # 1559A: the chkdsk runner shared with Boot repair
if (-not (Get-Command Backup-IanitorPartTable -ErrorAction SilentlyContinue) -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'IanitorPartBackup.ps1'))) { . (Join-Path $PSScriptRoot 'IanitorPartBackup.ps1') }
# 1421A-1428A (part 2a, 4 Dec 2026): the disk suite's shared card and logic (IanitorDiskCard.ps1 loads
# IanitorDiskShared.ps1). Disk Generalmajor is the hub: its cards are the shared card with its own clickable map as the strip,
# the hub buttons open the other disk tools with the disk chosen, its writing actions refuse a disk another tool is using,
# and it reads the disks again when a tool it opened ends or a disk comes or goes.
if (-not (Get-Command New-IanitorDiskCard -ErrorAction SilentlyContinue)) { . (Join-Path $PSScriptRoot 'IanitorDiskCard.ps1') }

# ---------------------------------------------------------------------------
# Data layer
# ---------------------------------------------------------------------------

# 1506: every size in this file goes through Format-IanitorDiskSize (IanitorDiskShared.ps1: '59.6 GB', binary units, a dot on
# every PC); Disk Generalmajor has no size format of its own any more.

function Get-DmVolumeForPartition {
    param($Partition)
    try { $v = $Partition | Get-Volume -ErrorAction Stop; if ($v) { return @($v)[0] } } catch {}
    return $null
}

function Get-DmPartId($Source, [uint64]$Offset, [uint64]$Size, [string]$GptType, $MbrType, [string]$Fs) {
    # 530B: the partition's real file system or role (IanitorProbe.ps1, read-only); Foreign = it holds data Windows
    # did not name, so the bar marks it and every destructive confirm warns (531B, 534A)
    $r = @{ Id = $null; Foreign = $false }
    if (-not (Get-Command Resolve-IanitorPartitionId -ErrorAction SilentlyContinue)) { return $r }
    try {
        $r.Id = Resolve-IanitorPartitionId -Source $Source -Offset ([long]$Offset) -Size $Size -GptType $GptType -MbrType $MbrType
        $r.Foreign = [bool](Test-IanitorIdForeign -Id $r.Id -WindowsFs $Fs)
    } catch { }
    return $r
}

function Get-DmWholeDiskId($Source, [uint64]$Size) {
    # a RAW disk with no partition table can still be a whole-disk ZFS, LUKS or RAID member: "Initialise" would end it
    if (-not $Source -or -not (Get-Command Get-IanitorFsId -ErrorAction SilentlyContinue)) { return $null }
    try { return (Get-IanitorFsId -Source $Source -Offset 0 -Size $Size) } catch { return $null }
}

function Get-DiskModel {
    if ($script:DmFake) { return @(Get-DmFakeModel $script:DmFake) }   # test disks: never a real disk
    $disks = @()
    try { $disks = @(Get-Disk -ErrorAction Stop) } catch { return @() }
    $media = @{}; if (Get-Command Get-IanitorWinMediaMap -ErrorAction SilentlyContinue) { $media = Get-IanitorWinMediaMap }   # 1421A: the card's badge (once per read)
    $out = @()
    foreach ($d in ($disks | Sort-Object Number)) {
        $parts = @()
        try { $parts = @(Get-Partition -DiskNumber $d.Number -ErrorAction Stop | Sort-Object Offset) } catch {}
        # read-only probe source for this disk ($null when not elevated: then only the partition type names it)
        $src = $null
        if (Get-Command Open-IanitorProbeSource -ErrorAction SilentlyContinue) { $src = Open-IanitorProbeSource -Path ('\\.\PhysicalDrive' + $d.Number) -Size ([uint64]$d.Size) }
        $pOut = @()
        try {
            foreach ($p in $parts) {
                $vol = Get-DmVolumeForPartition $p
                $fs = ''; $label = ''; $free = $null
                if ($vol) { $fs = [string]$vol.FileSystem; $label = [string]$vol.FileSystemLabel; $free = $vol.SizeRemaining }
                $letter = ''
                if ($p.DriveLetter -and [int][char]$p.DriveLetter -ne 0) { $letter = [string]$p.DriveLetter }
                $pinfo = Get-DmPartId $src ([uint64]$p.Offset) ([uint64]$p.Size) ([string]$p.GptType) $p.MbrType $fs
                $pOut += [pscustomobject]@{
                    Number = [int]$p.PartitionNumber; Letter = $letter; Offset = [uint64]$p.Offset
                    Size = [uint64]$p.Size; Type = [string]$p.Type; IsActive = [bool]$p.IsActive
                    FileSystem = $fs; Label = $label; FreeSpace = $free
                    GptType = [string]$p.GptType; MbrType = $p.MbrType; Id = $pinfo.Id; Foreign = $pinfo.Foreign
                }
            }
            $wid = $null; if ($parts.Count -eq 0) { $wid = Get-DmWholeDiskId $src ([uint64]$d.Size) }
        } finally { if ($src) { Close-IanitorProbeSource $src } }
        $largestFree = 0
        try { if ($null -ne $d.LargestFreeExtent) { $largestFree = [uint64]$d.LargestFreeExtent } } catch {}
        $out += [pscustomobject]@{
            Number = [int]$d.Number; Name = [string]$d.FriendlyName; Size = [uint64]$d.Size
            Style = [string]$d.PartitionStyle; OpStatus = [string]$d.OperationalStatus; Health = [string]$d.HealthStatus
            BusType = [string]$d.BusType; IsBoot = [bool]$d.IsBoot; IsSystem = [bool]$d.IsSystem
            IsReadOnly = [bool]$d.IsReadOnly; IsOffline = ($d.OperationalStatus -match 'Offline')
            LargestFree = $largestFree; Partitions = $pOut; Id = $wid
            UniqueId = [string]$d.UniqueId; Serial = ([string]$d.SerialNumber).Trim()   # 255: to see that the disk is still the same
            # 1421A: what the shared card reads (Effigi's names): model, bus, media, the disk's ID and sector size
            Model = ([string]$d.FriendlyName).Trim(); Bus = [string]$d.BusType; Media = [string]$media[[string]$d.Number]
            DiskGuid = [string]$d.Guid; Signature = $d.Signature; SectorSize = [int]$d.LogicalSectorSize; Stick = $false
        }
    }
    return $out
}

function Get-DmFakeModel([string]$Path) {
    # TEST ONLY (ianitor-diskman.ps1 -FakeDisks <json>): disks from a JSON file. A partition (or a RAW disk) may name an
    # "Image" file, relative to the JSON: the probe reads that file as the partition's contents. No real disk is read,
    # and Invoke-DiskAction refuses every change while test disks are shown.
    $raw = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
    $dir = Split-Path -Parent ([System.IO.Path]::GetFullPath($Path))
    $out = @()
    foreach ($f in @($raw)) {
        $pOut = @()
        foreach ($p in @($f.Partitions)) {
            if (-not $p) { continue }
            $src = $null
            if ($p.Image) { $src = Open-IanitorProbeSource -Path (Join-Path $dir ([string]$p.Image)) }
            try {
                $sz = [uint64]$p.Size; if ($src -and $src.Size -lt $sz) { $probeSize = $src.Size } else { $probeSize = $sz }
                $pinfo = Get-DmPartId $src ([uint64]0) ([uint64]$probeSize) ([string]$p.GptType) $p.MbrType ([string]$p.FileSystem)
            } finally { if ($src) { Close-IanitorProbeSource $src } }
            $pOut += [pscustomobject]@{
                Number = [int]$p.Number; Letter = [string]$p.Letter; Offset = [uint64]$p.Offset; Size = [uint64]$p.Size
                Type = [string]$p.Type; IsActive = [bool]$p.IsActive; FileSystem = [string]$p.FileSystem; Label = [string]$p.Label
                FreeSpace = $(if ($p.PSObject.Properties['FreeSpace']) { $p.FreeSpace } else { $null }); GptType = [string]$p.GptType; MbrType = $p.MbrType; Id = $pinfo.Id; Foreign = $pinfo.Foreign
            }
        }
        $wid = $null
        if ($f.Image -and $pOut.Count -eq 0) {
            $src = Open-IanitorProbeSource -Path (Join-Path $dir ([string]$f.Image))
            try { if ($src) { $wid = Get-DmWholeDiskId $src $src.Size } } finally { if ($src) { Close-IanitorProbeSource $src } }
        }
        $out += [pscustomobject]@{
            Number = [int]$f.Number; Name = [string]$f.Name; Size = [uint64]$f.Size; Style = [string]$f.Style
            OpStatus = $(if ($f.IsOffline) { 'Offline' } else { 'Online' }); Health = 'Healthy'; BusType = [string]$f.BusType
            IsBoot = [bool]$f.IsBoot; IsSystem = [bool]$f.IsSystem
            IsReadOnly = [bool]$f.IsReadOnly; IsOffline = [bool]$f.IsOffline; LargestFree = [uint64]$f.LargestFree; Partitions = $pOut; Id = $wid
            UniqueId = $(if ($f.UniqueId) { [string]$f.UniqueId } else { 'FAKE-' + $f.Number }); Serial = $(if ($f.Serial) { [string]$f.Serial } else { 'FAKE' })
            DiskGuid = [string]$f.DiskGuid; Signature = $f.Signature
            Model = ([string]$f.Name).Trim(); Bus = [string]$f.BusType; Media = [string]$f.Media; SectorSize = 512
            Stick = [bool]$f.Stick   # TEST ONLY: this test disk plays the IanitorPE stick (the hub's refusals)
            WindowsLine = [string]$f.WindowsLine   # TEST ONLY: the card's "Windows found on C:, computer name ..." (no real drive letter is read)
            ImagePath = $(if ($f.DiskImage) { [System.IO.Path]::GetFullPath((Join-Path $dir ([string]$f.DiskImage))) } else { '' })   # the table backup reads this file
        }
    }
    return $out
}

function Get-DmFsText($Part) {
    # what the bar and the lines call the file system: Windows' own name, else the probe's ('ext4 (Linux)'), else the type
    if ($Part.FileSystem) { return $Part.FileSystem }
    if ($Part.Id) { return $Part.Id.Display }
    return $Part.Type
}

function Get-DmIdLabel($Part) {
    # Windows' label, else the one the probe read from the file system itself
    if ($Part.Label) { return $Part.Label }
    if ($Part.Id -and $Part.Id.Label -and $Part.Id.Role -ne 'member') { return $Part.Id.Label }
    return ''
}

function Get-DmForeignLines($Disk, $Part = $null) {
    # 534A: the amber lines for a confirm, when the target holds data Windows does not name; @() otherwise
    if ($Part) { if ($Part.Foreign -and $Part.Id) { return (Get-IanitorIdWarnLines $Part.Id) }; return @() }
    $lines = @()
    if ($Disk.Id) { $lines += (Get-IanitorIdWarnLines $Disk.Id) }
    foreach ($p in @($Disk.Partitions)) { if ($p.Foreign -and $p.Id) { $lines += ('Partition ' + $p.Number + ': ' + (Get-IanitorIdWarnLines $p.Id)[0]) } }
    return $lines
}

function Test-DmAdmin {
    try {
        $id = [System.Security.Principal.WindowsIdentity]::GetCurrent()
        return (New-Object System.Security.Principal.WindowsPrincipal($id)).IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { return $false }
}

function Format-DiskReport {
    param($Disks)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('Ianitor - disks and partitions')
    [void]$sb.AppendLine('Saved: ' + (Get-Date -Format 'yyyy-MM-dd HH:mm'))
    [void]$sb.AppendLine('Disks: ' + (@($Disks).Count))
    [void]$sb.AppendLine('')
    foreach ($d in $Disks) {
        $flags = @()
        if ($d.IsSystem) { $flags += 'system' }; if ($d.IsBoot) { $flags += 'boot' }
        if ($d.IsOffline) { $flags += 'offline' }; if ($d.IsReadOnly) { $flags += 'read-only' }
        $fl = ''; if ($flags.Count) { $fl = '  [' + ($flags -join ', ') + ']' }
        [void]$sb.AppendLine(('Disk {0}  {1}  {2}  {3}  health={4}{5}' -f $d.Number, $d.Name, (Format-IanitorDiskSize $d.Size), $d.Style, $d.Health, $fl))
        if (@($d.Partitions).Count -eq 0) {
            if ($d.Id) { [void]$sb.AppendLine('   (no partitions) whole disk: ' + (Get-IanitorIdInfoLine $d.Id)); if ($d.Id.Uuid) { [void]$sb.AppendLine('      UUID ' + $d.Id.Uuid) } }
            else { [void]$sb.AppendLine('   (no partitions)') }
        }
        foreach ($p in $d.Partitions) {
            $lt = '-'; if ($p.Letter) { $lt = $p.Letter + ':' }
            $act = ''; if ($p.IsActive) { $act = ' active' }
            $lv = Get-DmIdLabel $p; $lab = ''; if ($lv) { $lab = ' "' + $lv + '"' }
            $fs = Get-DmFsText $p
            $fr = Get-IanitorFreeText $p; if ($fr) { $act += ('  (' + $fr + ')') }   # 2485A
            [void]$sb.AppendLine(('   Part {0}  {1}  {2}  {3}{4}{5}' -f $p.Number, $lt, (Format-IanitorDiskSize $p.Size), $fs, $lab, $act))
            if ($p.Foreign -and $p.Id) { [void]$sb.AppendLine('      ' + (Get-IanitorIdInfoLine $p.Id)) }
            if ($p.Id -and $p.Id.Uuid) { [void]$sb.AppendLine('      UUID ' + $p.Id.Uuid) }
        }
        [void]$sb.AppendLine('')
    }
    [void]$sb.AppendLine('Read through the Windows Storage API (Get-Disk / Get-Partition / Get-Volume); file systems Windows does not name are read from their own first sectors (read-only). Read-only report.')
    return $sb.ToString()
}

function Test-DmStillSame {
    # 255: the buttons keep the disk and partition from when they were clicked. Read them again right before a change:
    # a USB disk unplugged and another plugged in gets the same number. '' = still the same, else the reason to stop.
    param($Disk, $Part = $null)
    $stop = 'Disk ' + $Disk.Number + ' changed since this window read it (was a disk plugged in or out?). Nothing was done. Press Refresh.'
    try { $d = Get-Disk -Number $Disk.Number -ErrorAction Stop } catch { return $stop }
    if ([string]$d.UniqueId -ne [string]$Disk.UniqueId -or [uint64]$d.Size -ne [uint64]$Disk.Size -or ([string]$d.FriendlyName -ne [string]$Disk.Name)) { return $stop }
    if ($null -ne $Disk.Serial -and ([string]$d.SerialNumber).Trim() -ne [string]$Disk.Serial) { return $stop }
    if ($Part) {
        try { $p = Get-Partition -DiskNumber $Disk.Number -PartitionNumber $Part.Number -ErrorAction Stop } catch { return $stop }
        if ([uint64]$p.Offset -ne [uint64]$Part.Offset -or [uint64]$p.Size -ne [uint64]$Part.Size) { return $stop }
    }
    return ''
}

function Invoke-DiskAction {
    # -Disk (and -Part): checked again just before the action runs (255)
    # 1503: -What (format|resize|delete|chkdsk|newpart|init|offline|readonly|restore, Get-IanitorDoingText) or -Doing: the
    # change runs inside Invoke-IanitorDiskWork, so every other disk tool sees "Disk Generalmajor is formatting a partition on
    # this disk" while it works and refuses the disk; the note is removed at the end, also when the change throws.
    param([scriptblock]$Action, [string]$OkMsg, $Disk = $null, $Part = $null, [string]$What = '', [string]$Doing = '')
    if ($Disk) { $iu = Get-DmInUseRefusal $Disk; if ($iu) { return @{ Ok = $false; Msg = $iu } } }   # 1426A: right before the change too
    if ($script:DmFake) { return @{ Ok = $false; Msg = 'Test disks: nothing was changed.' } }   # -FakeDisks never touches a real disk
    if ($Disk) { $why = Test-DmStillSame -Disk $Disk -Part $Part; if ($why) { return @{ Ok = $false; Msg = $why } } }
    try {
        if ($Disk -and (Get-Command Invoke-IanitorDiskWork -ErrorAction SilentlyContinue)) {
            if ($Doing) { $null = Invoke-IanitorDiskWork -Tool 'disk-general' -Disk $Disk -Doing $Doing -ScriptBlock $Action }
            else { $null = Invoke-IanitorDiskWork -Tool 'disk-general' -Disk $Disk -What $What -ScriptBlock $Action }
        } else { $null = & $Action }
        return @{ Ok = $true; Msg = $OkMsg }
    }
    catch { return @{ Ok = $false; Msg = ('Failed: ' + $_.Exception.Message) } }
}

function Get-DmDiskLine($Disk) {
    # model, size and connection, for every confirm (255)
    $n = $Disk.Name; if (-not $n) { $n = '(no name)' }
    $s = 'Disk ' + $Disk.Number + ':  ' + $n + ',  ' + (Format-IanitorDiskSize $Disk.Size)
    if ($Disk.BusType) { $s += ',  ' + $Disk.BusType }
    return $s
}

function Get-DmPartLine($Part) {
    $s = 'Partition ' + $Part.Number + ':  '
    if ($Part.Letter) { $s += $Part.Letter + ':  ' }
    $lv = Get-DmIdLabel $Part
    if ($lv) { $s += '"' + $lv + '"  ' } else { $s += '(no label)  ' }
    $fs = Get-DmFsText $Part
    $s += (Format-IanitorDiskSize $Part.Size); if ($fs) { $s += '  ' + $fs }
    return $s
}

# ---------------------------------------------------------------------------
# The hub (1424B part 2a, 4 Dec 2026): in use (1426A), the hub buttons (1422A 1425A), what changed (1428A).
# Logic only (no window code), so tests\diskgeneral\test-diskgeneral.ps1 can run it without a disk.
# ---------------------------------------------------------------------------

$script:DmFinder = $null    # the IanitorPE stick finder (Get-IanitorStickDisks), read with the disks
$script:DmEggLabel = $null; $script:DmEggDisk = -1; $script:DmEggCount = 0   # the third-click line (Step-DmClickEgg)
$script:DmIsPe = $true      # set in New-DiskPanel (Test-IanitorWinLiveSystem, 2607A2); Viper wipes only VHDs outside Ianitor
$script:DmHubList = @(
    # the order of the hub row; Text = the button, Icon = New-DmHubIcon's kind, Doing = Get-IanitorRefusalLine's verb.
    # Wipe is last, in red (1517: the tool that destroys, as the tile group puts Viper last).
    # 2484B (9 Dec 2026): "Disk content" (Erlend's name) opens the Disk space GUI (ianitor-diskspace.ps1, 2480 mockup
    # B/D) on the partition clicked on the map, or on every partition of the disk that has a letter; first, because it
    # only looks. Not one of the disk suite's -Disk tools: Get-DmDiskSpaceScript finds it, Start-DmDiskContent starts it.
    @{ Tool = 'diskspace'; Text = 'Disk content...'; Icon = 'space'; Doing = 'use' },
    @{ Tool = 'effigi'; Text = 'Copy to a new disk...'; Icon = 'copy'; Doing = 'copy' },
    @{ Tool = 'fakecheck'; Text = 'Fake drive check...'; Icon = 'check'; Doing = 'test' },
    @{ Tool = 'testdisk'; Text = 'Find lost partitions...'; Icon = 'find'; Doing = 'search' },
    @{ Tool = 'unformat'; Text = 'Recover formatted disk...'; Icon = 'recover'; Doing = 'search' },
    @{ Tool = 'footgun'; Text = 'Wipe this disk...'; Icon = 'wipe'; Doing = 'wipe' }
)
$script:DmStickLogsWhy = 'This is the IanitorPE stick: Ianitor writes its logs and certificates there.'   # 1514
$script:DmNoLetterWhy = 'No partition on this disk has a drive letter. Click one and press Assign letter first.'   # 2484B

function Get-DmDiskSpaceScript {
    # 2484B: the Disk space GUI ('' = not here): ianitor-diskspace.ps1 beside this file (X:\Windows\Web\Ianitor in the
    # PE, owntools in the repo). IANITOR_DISKSPACE names another file (tests: one that is there, or one that is not).
    $e = [string]$env:IANITOR_DISKSPACE
    $p = $(if ($e) { $e } else { Join-Path $PSScriptRoot 'ianitor-diskspace.ps1' })
    if (Test-Path -LiteralPath $p) { return $p }
    return ''
}

function Get-DmDiskContentTargets {
    # 2484B: what "Disk content" shows: the partition clicked on the map when it has a letter, else every partition of
    # the disk that has one. The roots: 'C:\'.
    param($Disk, $PartNumber = $null)
    if (-not $Disk) { return @() }
    $parts = @(@($Disk.Partitions) | Where-Object { $_ -and ([string]$_.Letter) -match '^[A-Za-z]' })
    if ($null -ne $PartNumber) {
        $one = @($parts | Where-Object { [int]$_.Number -eq [int]$PartNumber })
        if ($one.Count) { $parts = $one }
    }
    return @($parts | ForEach-Object { ([string]$_.Letter).Substring(0, 1).ToUpper() + ':\' })
}

function Get-DmDiskContentText {
    # the status line once Disk space is open (it only reads; WinDirStat, one button away there, can delete)
    param([int]$Number, [string[]]$Roots)
    $l = @($Roots | ForEach-Object { $_.TrimEnd('\') })
    $what = $(if ($l.Count -le 1) { [string]$l[0] } else { (@($l[0..($l.Count - 2)]) -join ', ') + ' and ' + $l[-1] })
    return ('Disk space is open on ' + $what + ' (disk ' + $Number + '). It only reads: nothing there deletes.')
}

function Get-DmDiskContentArgs([string[]]$Roots) {
    # the GUI's -Drive: the letters, comma-separated ('F:,H:'): one argument, no backslash before a quote
    return @('-Drive', (@($Roots | ForEach-Object { $_.TrimEnd('\') }) -join ','))
}

function Start-DmDiskContent($Disk) {
    # 2484B: Disk space on the clicked partition (when it is on this disk) or on every lettered partition of the disk
    $part = $(if ($null -ne $script:DmSelDisk -and [int]$script:DmSelDisk -eq [int]$Disk.Number) { $script:DmSelPart } else { $null })
    $roots = @(Get-DmDiskContentTargets -Disk $Disk -PartNumber $part)
    if (-not $roots.Count) { Set-DmStatus $script:DmNoLetterWhy -Bad; return }
    if ($script:DmFake) { Set-DmStatus ('Test disks: Disk space is not opened (it would show ' + ($roots -join ' ') + ').'); return }
    $s = Get-DmDiskSpaceScript
    if (-not $s) { Set-DmStatus 'Disk space is not on this stick.' -Bad; return }
    try {
        [void](Start-IanitorWinScript -Script $s -Arguments (Get-DmDiskContentArgs $roots))
        Set-DmStatus (Get-DmDiskContentText -Number ([int]$Disk.Number) -Roots $roots) -Good
    } catch { Set-DmStatus ('Disk space did not start: ' + $_.Exception.Message) -Bad }
}

function Get-DmInUseWriteText($Disk) {
    # 1426A: '' = no other tool is using this disk; else the shared words for a WRITING tool: 'In use: Effigi is copying
    # from this disk (since 14:02). Wait until it has finished.' Disk Generalmajor's own notes (1503) do not count.
    if (-not $Disk -or -not (Get-Command Get-IanitorInUseText -ErrorAction SilentlyContinue)) { return '' }
    try { return [string](Get-IanitorInUseText -Disk $Disk -ForWriting $true -ExceptProcessId $PID) } catch { return '' }
}

function Get-DmInUseRefusal($Disk) {
    # 1426A 1507: '' = free; else the one line why a change to this disk is refused (another tool is using it):
    # 'Disk 2 cannot be changed now: Effigi is copying from it (since 14:02).'
    $t = Get-DmInUseWriteText $Disk
    if (-not $t) { return '' }
    return (Get-IanitorRefusalLine -Number ([int]$Disk.Number) -Doing 'change' -Why $t)
}

function Get-DmInUseLine($Disk) {
    # 1426A: the card's amber line ('In use: Effigi is copying from this disk (since 14:02). Wait until it has finished.')
    return (Get-DmInUseWriteText $Disk)
}

function Get-DmFinder($Disks) {
    # the ONE stick rule (IanitorDiskShared.ps1, 253), fed with the letters this window already read (no second scan).
    # Test disks: only a disk marked "Stick" in the JSON is the stick, nothing of this PC is read.
    if ($script:DmFake) {
        $f = @{ Letters = @(); PeSource = ''; Stick = @{}; Source = @{}; Running = @{} }
        foreach ($d in @($Disks)) { if ($d.Stick) { $f.Stick[[int]$d.Number] = 'E' } }
        return $f
    }
    if (-not (Get-Command Get-IanitorStickDisks -ErrorAction SilentlyContinue)) { return $null }
    $map = @{}
    foreach ($d in @($Disks)) { $map[[int]$d.Number] = @($d.Partitions | ForEach-Object { [string]$_.Letter } | Where-Object { $_ }) }
    try { return (Get-IanitorStickDisks -DiskLetters $map) } catch { return $null }
}

function Get-DmWhere($Disk, $Finder = $null) {
    # the ONE stick rule's answer for this disk: 'stick' | 'source' | 'running' | ''
    if (-not $Finder -or -not $Disk) { return '' }
    $letters = @($Disk.Partitions | ForEach-Object { [string]$_.Letter } | Where-Object { $_ })
    return [string](Test-IanitorStickDisk -Finder $Finder -Number ([int]$Disk.Number) -Letters $letters)
}

function Get-DmHubWhy {
    # why a hub button cannot apply to this disk ('' = it can). 1507: the words are the shared ones (Get-IanitorWhy: always
    # "the IanitorPE stick"); WHAT is refused is what each tool refuses itself (Viper's rules for the wipe), so the
    # hub refuses before the click what the tool would refuse; the tool still checks for itself when it opens.
    # 1513: a WRITING tool (wipe, fake check) is greyed while another tool uses the disk ("In use: ..."); a reading tool
    # (copy, find, recover) stays lit with the card's amber warning; Copy is greyed on the stick (Effigi's own refusal).
    param($Disk, [string]$Tool, $Finder = $null, [bool]$IsPe = $true)
    $where = Get-DmWhere $Disk $Finder
    $noMedia = ([double]$Disk.Size -lt 1MB)
    switch ($Tool) {
        'footgun' {
            if ($where) { return (Get-IanitorStickWhy $where) }
            if ($Disk.IsBoot -or $Disk.IsSystem) { return (Get-IanitorWhy -Reason system) }
            if (-not $IsPe -and [string]$Disk.BusType -ne 'File Backed Virtual') { return (Get-IanitorWhy -Reason outside -Doing wipe) }
            if ($noMedia) { return (Get-IanitorWhy -Reason nomedia) }
            return (Get-DmInUseWriteText $Disk)
        }
        'fakecheck' {
            if ($where -eq 'stick') { return (Get-IanitorWhy -Reason stick) }   # (the check writes to the whole drive)
            if ($noMedia) { return (Get-IanitorWhy -Reason nomedia) }
            return (Get-DmInUseWriteText $Disk)
        }
        'diskspace' {
            # 2484B: it only reads, so never greyed for the stick or a disk in use; it needs a drive letter to look at
            if ($noMedia) { return (Get-IanitorWhy -Reason nomedia) }
            if (-not @(Get-DmDiskContentTargets -Disk $Disk).Count) { return $script:DmNoLetterWhy }
        }
        'effigi' {
            if ($where) { return (Get-IanitorStickWhy $where) }   # 1513: Effigi refuses the stick as the From disk
            if ($noMedia) { return (Get-IanitorWhy -Reason nomedia) }
        }
        default { if ($noMedia) { return (Get-IanitorWhy -Reason nomedia) } }
    }
    return ''
}

function Get-DmDiskActionWhy {
    # 1513 1514: why a whole-disk or partition action is greyed ('' = lit). -Action: offline | readonly | newpart | init
    # (not on the stick: its logs, certificates and copy folders are written there), or any writing action (in use by
    # another tool). Restore partition table stays lit on the stick (it is for the stick's own backups).
    param($Disk, [string]$Action, $Finder = $null)
    if ($Action -in @('offline', 'readonly', 'newpart', 'init') -and (Get-DmWhere $Disk $Finder) -eq 'stick') { return $script:DmStickLogsWhy }
    return (Get-DmInUseWriteText $Disk)
}

function Get-DmHubTools {
    # the hub buttons for one disk: @{ Tool; Text; Icon; Why; Line } in the row's order (Line = the one line outside the
    # button, Get-IanitorRefusalLine, when Why is set). Only tools this stick has; the fake check only for a USB stick or
    # SD card (1210A). 1515: with no disk (-Disk $null) every tool is listed, greyed with 'Choose a disk first'.
    param($Disk = $null, $Finder = $null, [bool]$IsPe = $true, [scriptblock]$Has = $null)
    $out = @()
    foreach ($h in $script:DmHubList) {
        $there = $(if ($Has) { [bool](& $Has $h.Tool) } elseif ($h.Tool -eq 'diskspace') { [bool](Get-DmDiskSpaceScript) } else { [bool](Get-IanitorDiskToolScript $h.Tool) })
        if (-not $there) { continue }
        if ($null -eq $Disk) { $out += @{ Tool = $h.Tool; Text = $h.Text; Icon = $h.Icon; Why = 'Choose a disk first'; Line = '' }; continue }
        if ($h.Tool -eq 'fakecheck' -and @('USB', 'SD', 'MMC') -notcontains [string]$Disk.BusType) { continue }
        $why = Get-DmHubWhy -Disk $Disk -Tool $h.Tool -Finder $Finder -IsPe $IsPe
        $line = ''; if ($why) { $line = Get-IanitorRefusalLine -Number ([int]$Disk.Number) -Doing $h.Doing -Why $why }
        $out += @{ Tool = $h.Tool; Text = $h.Text; Icon = $h.Icon; Why = $why; Line = $line }
    }
    return $out
}

function Get-DmHubOpenText {
    # the status line after a tool was opened. Dropped = the parameters the tool does not take yet (it opens with nothing
    # chosen then: part 3 teaches Recover formatted disk -Disk)
    param([string]$Tool, [int]$Number, [string[]]$Dropped = @())
    $nm = Get-IanitorDiskToolName $Tool
    if (@($Dropped) -contains 'Disk' -or @($Dropped) -contains 'OldDisk') { return ($nm + ' is open: choose disk ' + $Number + ' there. Disk Generalmajor reads the disks again when it closes.') }
    return ($nm + ' is open with disk ' + $Number + ' chosen. Disk Generalmajor reads the disks again when it closes.')
}

function ConvertTo-DmDiskSignature($Disks) {
    # 1428A: one cheap line per disk from Get-Disk alone (no partitions, no Get-PhysicalDisk): number, ID, size, partition
    # count, offline, style. A change means: read everything again.
    $rows = foreach ($d in @($Disks | Where-Object { $_ } | Sort-Object { [int](Get-IanitorDiskProp $_ 'Number') })) {
        $pc = Get-IanitorDiskProp $d 'NumberOfPartitions'; if ($null -eq $pc) { $pc = @(Get-IanitorDiskProp $d 'Partitions' | Where-Object { $_ }).Count }
        $off = Get-IanitorDiskProp $d 'IsOffline'; if ($null -eq $off) { $off = ([string](Get-IanitorDiskProp $d 'OperationalStatus') -match 'Offline') }
        $st = Get-IanitorDiskProp $d 'PartitionStyle'; if ($null -eq $st) { $st = Get-IanitorDiskProp $d 'Style' }
        ('{0}|{1}|{2}|{3}|{4}|{5}' -f [int](Get-IanitorDiskProp $d 'Number'), [string](Get-IanitorDiskProp $d 'UniqueId'), [string](Get-IanitorDiskProp $d 'Size'), [int]$pc, [bool]$off, [string]$st)
    }
    return (@($rows) -join ';')
}

function Get-DmDiskSignature {
    # the timer's look (every 4 s): Get-Disk only; test disks: the JSON file's time and size
    if ($script:DmFake) {
        try { $fi = Get-Item -LiteralPath $script:DmFake -ErrorAction Stop; return ('fake|' + $fi.LastWriteTimeUtc.Ticks + '|' + $fi.Length) } catch { return 'fake|gone' }
    }
    return (ConvertTo-DmDiskSignature (Get-IanitorWinDisks))
}

function Resolve-DmChosen {
    # 1428A: the chosen disk after a re-read: the same disk (by its key: UniqueId, serial + size) under its new number,
    # or -1 when it is gone. -Number -1 = nothing was chosen.
    param($Before = @(), $After = @(), [int]$Number = -1)
    if ($Number -lt 0) { return -1 }
    $old = @($Before | Where-Object { $_ -and [int]$_.Number -eq $Number } | Select-Object -First 1)
    if (-not $old.Count) { return -1 }
    $k = Get-IanitorDiskKey $old[0]
    foreach ($d in @($After | Where-Object { $_ })) { if ((Get-IanitorDiskKey $d) -eq $k) { return [int]$d.Number } }
    return -1
}

function Get-DmChangeLines {
    # 1516: what changed between two reads, ONE LINE PER DISK with its model, the renumberings first (the one fact a
    # tech must not miss):  "Disk 4 (Kingston DataTraveler): was disk 2, now 2 partitions". Disk Generalmajor's own wording,
    # built from the two lists (Compare-IanitorDiskLists, the shared one, says it as a run of sentences). A disk that
    # came or went: "Disk 3 (Model, 59.6 GB): was plugged in" / "was removed".
    param($Before = @(), $After = @())
    $Before = @($Before | Where-Object { $_ }); $After = @($After | Where-Object { $_ })
    $old = @{}; foreach ($d in $Before) { $old[(Get-IanitorDiskKey $d)] = $d }
    $new = @{}; foreach ($d in $After) { $new[(Get-IanitorDiskKey $d)] = $d }
    $name = { param($d, [bool]$WithSize)
        $bits = @(); $m = ([string](Get-IanitorDiskProp $d 'Model')).Trim(); if (-not $m) { $m = ([string](Get-IanitorDiskProp $d 'Name')).Trim() }
        if ($m) { $bits += $m }
        $sz = [double](Get-IanitorDiskProp $d 'Size'); if ($WithSize -and $sz -gt 0) { $bits += (Format-IanitorDiskSize $sz) }
        if ($bits.Count) { return ('Disk ' + [int](Get-IanitorDiskProp $d 'Number') + ' (' + ($bits -join ', ') + ')') }
        return ('Disk ' + [int](Get-IanitorDiskProp $d 'Number'))
    }
    $rows = @()
    foreach ($d in @($After | Sort-Object { [int](Get-IanitorDiskProp $_ 'Number') })) {
        $k = Get-IanitorDiskKey $d; $n = [int](Get-IanitorDiskProp $d 'Number')
        if (-not $old.ContainsKey($k)) { $rows += [pscustomobject]@{ Rank = 2; N = $n; Text = ((& $name $d $true) + ': was plugged in') }; continue }
        $o = $old[$k]; $on = [int](Get-IanitorDiskProp $o 'Number'); $f = @()
        if ($on -ne $n) { $f += ('was disk ' + $on) }
        $pc = Get-IanitorPartCount $d
        if ((Get-IanitorPartCount $o) -ne $pc) { $f += $(if ($pc -eq 0) { 'now no partitions' } elseif ($pc -eq 1) { 'now 1 partition' } else { 'now ' + $pc + ' partitions' }) }
        $wasOff = [bool](Get-IanitorDiskProp $o 'IsOffline'); $isOff = [bool](Get-IanitorDiskProp $d 'IsOffline')
        if ($wasOff -ne $isOff) { $f += $(if ($isOff) { 'went offline' } else { 'is online again' }) }
        $os = [double](Get-IanitorDiskProp $o 'Size'); $ns = [double](Get-IanitorDiskProp $d 'Size')
        if ($os -lt 1MB -and $ns -ge 1MB) { $f += ('now holds a card or disk of ' + (Format-IanitorDiskSize $ns)) }
        elseif ($os -ge 1MB -and $ns -lt 1MB) { $f += 'is empty now (the card or disk was taken out)' }
        if ($f.Count) { $rows += [pscustomobject]@{ Rank = $(if ($on -ne $n) { 0 } else { 1 }); N = $n; Text = ((& $name $d $false) + ': ' + ($f -join ', ')) } }
    }
    foreach ($d in @($Before | Sort-Object { [int](Get-IanitorDiskProp $_ 'Number') })) {
        if (-not $new.ContainsKey((Get-IanitorDiskKey $d))) { $rows += [pscustomobject]@{ Rank = 3; N = [int](Get-IanitorDiskProp $d 'Number'); Text = ((& $name $d $true) + ': was removed') } }
    }
    return @($rows | Sort-Object Rank, N | ForEach-Object { $_.Text })
}

function Get-DmChangeText {
    # 1428A 1516: the status line after a re-read (the lines themselves are listed at the top of the window, with the time).
    # -Why: what made it look ('Effigi has closed.'); '' = only when it changed
    param($Before = @(), $After = @(), [string]$Why = '')
    $lines = @(Get-DmChangeLines -Before $Before -After $After)
    if (-not $lines.Count) {
        if ($Why) { return ($Why + ' Disks read again: nothing changed.').Trim() }
        return ''
    }
    return (($Why + ' Disks read again: ' + $lines.Count + $(if ($lines.Count -eq 1) { ' change' } else { ' changes' }) + ', listed at the top.').Trim())
}

function Get-DmStickLetter {
    # 300: the IanitorPE stick's letter ('E'), or '' (Find-IanitorStick in IanitorCommon.ps1)
    if (-not (Get-Command Find-IanitorStick -ErrorAction SilentlyContinue)) { return '' }
    try { $s = Find-IanitorStick; if ($s) { return ([string]$s).Substring(0, 1).ToUpper() } } catch { }
    return ''
}

function Get-DmStickWarning($Disk, $Part = $null) {
    # 255: a warning line when the change hits the IanitorPE stick itself, else ''
    $sl = Get-DmStickLetter
    if (-not $sl) { return '' }
    if ($Part -and $Part.Letter -eq $sl) { return ('WARNING: this is the IanitorPE stick''s own drive (' + $sl + ':). Changing it removes the rescue tools, the logs and the certificates on it.') }
    foreach ($p in @($Disk.Partitions)) { if ($p.Letter -eq $sl) { return ('WARNING: this disk is the IanitorPE stick (its drive ' + $sl + ':). Changing it can stop the stick from starting.') } }
    return ''
}

# ---------------------------------------------------------------------------
# 536A-540A: a partition-table backup before Create, Delete, Resize and Initialise (not Format: it changes no table),
# and Restore table... The helper (IanitorPartBackup.ps1) only reads the disk when it backs up.
# ---------------------------------------------------------------------------

$script:DmBackupDir = ''   # 539A: the folder picked once per run when there is no stick (ianitor-diskman.ps1 -BackupDir in tests)

function Get-DmBackupDirs {
    # where the backups are kept: the stick's \ianitorpe\partbackups, then this run's own folder if one was picked
    $out = @()
    $sl = Get-DmStickLetter
    if ($sl -and (Get-Command Get-IanitorPartBackupDir -ErrorAction SilentlyContinue)) { $out += (Get-IanitorPartBackupDir -StickRoot ($sl + ':\')) }
    if ($script:DmBackupDir -and $out -notcontains $script:DmBackupDir) { $out += $script:DmBackupDir }
    return $out   # callers wrap it in @()
}

function Get-DmBackupLine {
    # 536A: the dim line in the confirm
    $d = @(Get-DmBackupDirs)
    if ($d.Count) { return ('The partition table is saved first, to ' + $d[0] + '.') }
    return 'The partition table is saved first, to a folder you pick (no IanitorPE stick found).'
}

function Select-DmBackupDir($Disk) {
    # 539A: no stick: ask once per run for a folder on any drive but the one being changed. '' = none chosen.
    if ($script:DmBackupDir) { return $script:DmBackupDir }
    if ($script:DmConfirmPng) { return '' }   # TEST ONLY: never a modal picker
    $mine = @($Disk.Partitions | ForEach-Object { ([string]$_.Letter).ToUpper() } | Where-Object { $_ })
    while ($true) {
        # finding 6 (3 Dec round): Ianitor's own picker (IanitorCommon.ps1); the Windows one is empty in WinPE
        $p = [string](Select-IanitorFolder -Owner $script:DmOwner -Title 'Where should the partition-table backups go?' -Note ('No IanitorPE stick found. Pick a folder on a drive that is not on disk ' + $Disk.Number + ', the disk being changed.') -NoX)
        if (-not $p) { return '' }
        if ($p -match '^[A-Za-z]:' -and $mine -contains $p.Substring(0, 1).ToUpper()) {
            [void](Show-DmConfirm -Title 'Pick another drive' -Lines @(('That folder is on ' + $p.Substring(0, 1).ToUpper() + ':, which is on disk ' + $Disk.Number + ', the disk being changed. Pick a folder on another drive.')) -OkText 'OK')
            continue
        }
        $script:DmBackupDir = $p; return $p
    }
}

function Invoke-DmTableBackup($Disk, [string]$Reason) {
    # 536A / 538A: @{ Go = go ahead or not; Note = for the status line }
    $msg = ''
    if (-not (Get-Command Backup-IanitorPartTable -ErrorAction SilentlyContinue)) { $msg = 'A part of Disk Generalmajor is missing from this stick, so no backup can be made.' }
    else {
        $dirs = @(Get-DmBackupDirs)
        if ($dirs.Count) { $dir = [string]$dirs[0] } else { $dir = Select-DmBackupDir $Disk }
        if (-not $dir) { $msg = 'No folder was chosen for it.' }
        else {
            try { if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null } } catch { }
            if ($Disk.ImagePath) { $r = Backup-IanitorPartTable -Path $Disk.ImagePath -OutDir $dir -Reason $Reason }   # TEST ONLY: a fake disk's image file
            else { $r = Backup-IanitorPartTable -DiskNumber $Disk.Number -OutDir $dir -Reason $Reason }
            if ($r.Ok) { return @{ Go = $true; Note = ('Table saved (' + (Split-Path -Leaf $r.Folder) + ').') } }
            $msg = ([string]$r.Message) -replace '^Partition table NOT saved:\s*', ''
        }
    }
    $lines = @(('Disk ' + $Disk.Number + ': the partition table could not be saved (' + ($msg.TrimEnd('.')) + ').'),
               'Without a saved copy you cannot put the old table back if something goes wrong.')
    if (Show-DmConfirm -Title 'No backup of the partition table' -Lines $lines -OkText 'Continue without backup' -CancelDefault) { return @{ Go = $true; Note = 'No table backup.' } }
    return @{ Go = $false; Note = '' }
}

function Invoke-DmTableChange {
    # 536A / 537B: Create, Delete, Resize, Initialise, Restore: the same-disk check (255), the backup, then the change
    param([scriptblock]$Action, [string]$OkMsg, $Disk, $Part = $null, [string]$Reason, [string]$What = '')
    $iu = Get-DmInUseRefusal $Disk; if ($iu) { return @{ Ok = $false; Msg = $iu } }   # 1426A: before the backup is made
    if (-not $script:DmFake) { $why = Test-DmStillSame -Disk $Disk -Part $Part; if ($why) { return @{ Ok = $false; Msg = $why } } }
    $b = Invoke-DmTableBackup $Disk $Reason
    if (-not $b.Go) { return @{ Ok = $false; Msg = 'Cancelled: nothing was changed.' } }
    $r = Invoke-DiskAction $Action $OkMsg -Disk $Disk -Part $Part -What $What   # 1503: the in-use note for the time the change runs
    $r.Msg = ($b.Note + ' ' + $r.Msg).Trim()
    return $r
}

function Get-DmRestoreList($Disk) {
    # 540A: this disk's backups (same serial, model and size, 557A; a test disk: same image file), newest first.
    # 560A: a disk with no serial gets only the newest backup of its model and size (the helper allows no other).
    if (-not (Get-Command Get-IanitorPartBackups -ErrorAction SilentlyContinue)) { return @() }
    $all = @()
    foreach ($d in @(Get-DmBackupDirs)) {
        foreach ($b in @(Get-IanitorPartBackups -OutDir $d)) {
            if ($Disk.ImagePath) { if ([string]$b.Model -ne ('image file ' + (Split-Path -Leaf $Disk.ImagePath))) { continue } }
            elseif ([string]$b.Serial -ne [string]$Disk.Serial -or ([string]$b.Model).Trim() -ne ([string]$Disk.Name).Trim() -or [uint64]$b.Size -ne [uint64]$Disk.Size) { continue }
            $all += $b
        }
    }
    $all = @($all | Sort-Object { [string]$_.Made } -Descending)
    if (-not $Disk.ImagePath -and -not $Disk.Serial) { return @($all | Select-Object -First 1) }
    return $all
}

function Format-DmBackupItem($B) {
    # '3 Dec 09:12  before "Delete partition 3"  GPT, 4 partitions'
    $when = [string]$B.Made
    try { $when = ([datetime]::Parse([string]$B.Made, [System.Globalization.CultureInfo]::InvariantCulture)).ToString('d MMM HH:mm', [System.Globalization.CultureInfo]::InvariantCulture) } catch { }
    $s = $when
    $why = ([string]$B.Reason) -replace '^Disks:\s*', ''
    if ($why) { $s += '  before "' + $why + '"' }
    $s += '  ' + [string]$B.Style
    $pt = Join-Path ([string]$B.Folder) 'partitions.txt'
    if (Test-Path -LiteralPath $pt) { $n = @(Get-Content -LiteralPath $pt | Where-Object { $_ -like 'partition *' }).Count; $s += ', ' + $n + ' partition' + $(if ($n -ne 1) { 's' } else { '' }) }
    return $s
}

function Show-DmRestorePick($Disk, $List) {
    # 540A: pick one backup (newest first, ticked). Returns the backup or $null.
    $dlg = New-Object System.Windows.Forms.Form; if (Get-Command Set-IanitorOffscreen -ErrorAction SilentlyContinue) { Set-IanitorOffscreen $dlg }   # tests: never on screen
    $dlg.Text = 'Restore the partition table'; $dlg.StartPosition = 'CenterParent'; $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.BackColor = $IanitorTheme.Slate; $dlg.ForeColor = $IanitorTheme.Text; $dlg.Font = $IanitorTheme.UiFont; Set-IanitorIcon $dlg
    $h = New-IanitorHeader -Text ('Restore the partition table of disk ' + $Disk.Number); $h.Font = $IanitorTheme.UiFontBold
    $h.Location = New-Object System.Drawing.Point(16, 14); $dlg.Controls.Add($h)
    $l = New-IanitorLabel -Text ((Get-DmDiskLine $Disk) + '. Backups of this disk, newest first:') -Dim
    $l.MaximumSize = New-Object System.Drawing.Size(500, 0); $l.Location = New-Object System.Drawing.Point(18, 44); $dlg.Controls.Add($l)
    $y = 48 + $l.PreferredSize.Height + 6; $radios = @(); $shown = @($List | Select-Object -First 12)
    foreach ($b in $shown) {
        $rb = New-Object System.Windows.Forms.RadioButton
        $rb.Text = Format-DmBackupItem $b; $rb.AutoSize = $true; $rb.ForeColor = $IanitorTheme.Text
        $rb.Location = New-Object System.Drawing.Point(20, $y); $dlg.Controls.Add($rb); $radios += $rb; $y += 26
    }
    if ($radios.Count) { $radios[0].Checked = $true }
    if (@($List).Count -gt $shown.Count) { $m = New-IanitorLabel -Text ('(' + (@($List).Count - $shown.Count) + ' older ones not shown)') -Dim; $m.Location = New-Object System.Drawing.Point(20, $y); $dlg.Controls.Add($m); $y += 24 }
    $okBtn = New-IanitorButton -Text 'Next' -Width 120 -Height 30; $cancelBtn = New-IanitorButton -Text 'Cancel' -Width 100 -Height 30
    $okBtn.Location = New-Object System.Drawing.Point(282, ($y + 12)); $cancelBtn.Location = New-Object System.Drawing.Point(410, ($y + 12))
    $okBtn.DialogResult = [System.Windows.Forms.DialogResult]::OK; $cancelBtn.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($okBtn); $dlg.Controls.Add($cancelBtn); $dlg.AcceptButton = $okBtn; $dlg.CancelButton = $cancelBtn
    $dlg.ClientSize = New-Object System.Drawing.Size(530, ($y + 60))
    if ($script:DmConfirmPng) {
        # TEST ONLY (-RenderConfirm): draw it next to the confirm's PNG and take the newest, so the confirm after it is drawn
        # never on screen: far off, fully transparent, out of the taskbar (DrawToBitmap still draws it)
        $dlg.StartPosition = 'Manual'; $dlg.Location = New-Object System.Drawing.Point(-20000, -20000); $dlg.ShowInTaskbar = $false; $dlg.Opacity = 0
        $dlg.Show(); [System.Windows.Forms.Application]::DoEvents()
        $bmp = New-Object System.Drawing.Bitmap($dlg.Width, $dlg.Height)
        $dlg.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $dlg.Width, $dlg.Height)))
        $bmp.Save(($script:DmConfirmPng -replace '\.png$', '-pick.png'), [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
        $script:DmPickLines = @($radios | ForEach-Object { $_.Text })
        $dlg.Close(); $dlg.Dispose(); return $shown[0]
    }
    $res = $dlg.ShowDialog($script:DmOwner); $pick = $null
    if ($res -eq [System.Windows.Forms.DialogResult]::OK) { for ($i = 0; $i -lt $radios.Count; $i++) { if ($radios[$i].Checked) { $pick = $shown[$i] } } }
    $dlg.Dispose()
    return $pick
}

function Invoke-DmRestoreTable($Disk) {
    # 540A: put a saved table back. The helper checks serial, model, size, sector size and checksums, refuses the boot
    # disk, a read-only disk and the disk holding the backups, and saves the current table itself first; Disks refuses
    # the stick. 560A: a disk with no serial: only the newest backup of its model and size, after typing the size.
    if (-not (Confirm-DmAdmin $Disk)) { return }
    $sw = Get-DmStickWarning $Disk
    if ($sw -like '*this disk is the IanitorPE stick*') { Set-DmStatus 'Not restored: this disk is the IanitorPE stick.' -Bad; return }
    if (-not (Get-Command Restore-IanitorPartTable -ErrorAction SilentlyContinue)) { Set-DmStatus 'A part of Disk Generalmajor is missing from this stick, so no saved table can be put back. Nothing was changed.' -Bad; return }
    $noSerial = (-not $Disk.ImagePath -and -not $Disk.Serial)
    $list = @(Get-DmRestoreList $Disk)
    if (-not $list.Count) {
        $where = @(Get-DmBackupDirs) -join ', '; if (-not $where) { $where = 'no folder (no IanitorPE stick found)' }
        Set-DmStatus ('No table backups of disk ' + $Disk.Number + ' in ' + $where + '.') -Bad; return
    }
    $pick = Show-DmRestorePick $Disk $list
    if (-not $pick) { return }
    $item = Format-DmBackupItem $pick
    $lines = @(('The partition table of disk ' + $Disk.Number + ' will be put back as it was: ' + $item + '.'), (Get-DmDiskLine $Disk),
               'WARNING: this writes the partition table only. Partitions made after that backup disappear from the list. Their files stay on the disk until something overwrites them.',
               'The disk goes offline while it is written, then comes back.',
               'The table as it is now is saved first, next to that backup.')
    if ($noSerial) {
        # 560A: the size typed as shown, instead of the disk number
        $confirm = ([double]$Disk.Size / 1GB).ToString('0.00', [System.Globalization.CultureInfo]::InvariantCulture)
        $lines += @(('This disk reports no serial. The backup is of a ' + [string]$pick.Model + ', ' + $confirm + ' GB. Only the newest backup of that model and size can be used.'),
                    'To restore its table onto disk ' + $Disk.Number + ', type its size in GB as shown.')
    } else { $confirm = [string]$Disk.Number; $lines += 'Type the disk number to confirm.' }
    if (-not (Show-DmConfirm -Title 'Restore partition table' -Lines $lines -TypeToConfirm $confirm -OkText 'Restore')) { return }
    $folder = [string]$pick.Folder; $dn = [int]$Disk.Number; $script:DmRestoreMsg = ''
    # no Disks backup first: Restore-IanitorPartTable saves the current table itself (and names it in its message)
    $r = Invoke-DiskAction {
        if ($noSerial) { $x = Restore-IanitorPartTable -Folder $folder -DiskNumber $dn -NoSerialConfirmed } else { $x = Restore-IanitorPartTable -Folder $folder -DiskNumber $dn }
        if (-not $x.Ok) { throw $x.Message }
        $script:DmRestoreMsg = [string]$x.Message
    } ('Partition table of disk ' + $Disk.Number + ' restored from ' + (Split-Path -Leaf $folder) + '.') -Disk $Disk -What 'restore'
    if ($r.Ok) {
        if ($script:DmRestoreMsg) { $r.Msg = $script:DmRestoreMsg }
        $script:DmSelPart = $null; Set-DmStatus $r.Msg -Good; Update-DmModel
    } else { Set-DmStatus ($r.Msg -replace '^Failed: ', '') -Bad }
}

# ---------------------------------------------------------------------------
# UI state (script scope so event handlers reach it after New-DiskPanel returns)
# ---------------------------------------------------------------------------

$script:DmDisks = @(); $script:DmSelDisk = $null; $script:DmSelPart = $null
$script:DmMapPanels = @{}; $script:DmIsAdmin = $false
$script:DmList = $null; $script:DmDetail = $null; $script:DmActions = $null
$script:DmStatus = $null; $script:DmOwner = $null
$script:DmChk = $null; $script:DmLastLog = $null; $script:DmLayoutBusy = $false
$script:DmCards = @{}; $script:DmCardW = 0; $script:DmCardRight = $false; $script:DmWidthTimer = $null
$script:DmHand = $null      # 1500 1501: Resolve-IanitorHandOff's answer for the disk this window was opened with (-Disk N)
$script:DmChange = $null    # 1516: @{ When; Why; Lines } of the last announced re-read, shown at the top until the next one
$script:DmChangeBox = $null; $script:DmWhyNotes = @()
$script:DmLastRead = (Get-Date)   # 1511: when the disks were last read (Get-IanitorDisksChanged -Since)

function Set-DmStatus {
    param([string]$Text, [switch]$Bad, [switch]$Good)
    $script:DmStatus.Text = $Text
    if ($Bad) { $script:DmStatus.ForeColor = $IanitorTheme.Bad }
    elseif ($Good) { $script:DmStatus.ForeColor = $IanitorTheme.Good }
    else { $script:DmStatus.ForeColor = $IanitorTheme.TextDim }
    Update-DmActionsLayout   # a two-line status pushes the credit down instead of running into it (VM 1 Dec)
}

function Get-DmSelectedDisk {
    if ($null -eq $script:DmSelDisk) { return $null }
    return ($script:DmDisks | Where-Object { $_.Number -eq $script:DmSelDisk } | Select-Object -First 1)
}
function Get-DmSelectedPartition {
    $d = Get-DmSelectedDisk
    if ($null -eq $d -or $null -eq $script:DmSelPart) { return $null }
    return ($d.Partitions | Where-Object { $_.Number -eq $script:DmSelPart } | Select-Object -First 1)
}

function Show-DmConfirm {
    param([string]$Title, [string[]]$Lines, [string]$TypeToConfirm, [string]$OkText = 'Proceed', [switch]$CancelDefault)
    $dlg = New-Object System.Windows.Forms.Form; if (Get-Command Set-IanitorOffscreen -ErrorAction SilentlyContinue) { Set-IanitorOffscreen $dlg }   # tests: never on screen
    $dlg.Text = $Title; $dlg.StartPosition = 'CenterParent'; $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.BackColor = $IanitorTheme.Slate; $dlg.ForeColor = $IanitorTheme.Text; $dlg.Font = $IanitorTheme.UiFont
    $dlg.ClientSize = New-Object System.Drawing.Size(460, 240); Set-IanitorIcon $dlg
    $h = New-IanitorHeader -Text $Title; $h.Font = $IanitorTheme.UiFontBold
    $h.Location = New-Object System.Drawing.Point(16, 14); $dlg.Controls.Add($h)
    $y = 44
    foreach ($ln in $Lines) {
        $l = New-IanitorLabel -Text $ln; $l.MaximumSize = New-Object System.Drawing.Size(428, 0)
        if ($ln -like 'WARNING:*' -or $ln -like 'Partition *: WARNING:*' -or $ln -like 'To look first:*') { $l.ForeColor = $IanitorTheme.Amber }   # 534A
        elseif ($ln -like 'The partition table is saved first*' -or $ln -like 'The table as it is now is saved first*') { $l.ForeColor = $IanitorTheme.TextDim }   # 536A
        $l.Location = New-Object System.Drawing.Point(18, $y); $dlg.Controls.Add($l); $y += $l.PreferredSize.Height + 4
    }
    $okBtn = New-IanitorButton -Text $OkText -Width 120 -Height 30
    $cancelBtn = New-IanitorButton -Text 'Cancel' -Width 100 -Height 30
    if ($TypeToConfirm) {
        $prompt = New-IanitorLabel -Text ('To go ahead, type:  ' + $TypeToConfirm); $prompt.ForeColor = $IanitorTheme.Gold
        $prompt.Location = New-Object System.Drawing.Point(18, ($y + 6)); $dlg.Controls.Add($prompt); $y += 30
        $tb = New-Object System.Windows.Forms.TextBox
        $tb.Location = New-Object System.Drawing.Point(18, ($y + 4)); $tb.Size = New-Object System.Drawing.Size(220, 24)
        $tb.BackColor = $IanitorTheme.SlateRise; $tb.ForeColor = $IanitorTheme.Text; $tb.BorderStyle = 'FixedSingle'
        $dlg.Controls.Add($tb)
        $okBtn.Enabled = $false; $okBtn.ForeColor = $IanitorTheme.TextDim
        $tb.Add_TextChanged({
            if ($tb.Text -ceq $TypeToConfirm) { $okBtn.Enabled = $true; $okBtn.ForeColor = $IanitorTheme.Text }
            else { $okBtn.Enabled = $false; $okBtn.ForeColor = $IanitorTheme.TextDim }
        }.GetNewClosure())
        $y += 36
    }
    $btnY = [Math]::Max($y + 10, 190)
    $okBtn.Location = New-Object System.Drawing.Point(222, $btnY)
    $cancelBtn.Location = New-Object System.Drawing.Point(350, $btnY)
    $okBtn.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $cancelBtn.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($okBtn); $dlg.Controls.Add($cancelBtn)
    $dlg.AcceptButton = $okBtn; $dlg.CancelButton = $cancelBtn
    if ($CancelDefault) { $dlg.AcceptButton = $cancelBtn; $dlg.ActiveControl = $cancelBtn }   # 538A: Enter = Cancel
    $dlg.ClientSize = New-Object System.Drawing.Size(460, ($btnY + 48))
    if ($script:DmConfirmPng) {
        # TEST ONLY (ianitor-diskman.ps1 -RenderConfirm): draw the dialog to a PNG and answer Cancel, so nothing runs
        # never on screen: far off, fully transparent, out of the taskbar (DrawToBitmap still draws it)
        $dlg.StartPosition = 'Manual'; $dlg.Location = New-Object System.Drawing.Point(-20000, -20000); $dlg.ShowInTaskbar = $false; $dlg.Opacity = 0
        $dlg.Show(); [System.Windows.Forms.Application]::DoEvents()
        $bmp = New-Object System.Drawing.Bitmap($dlg.Width, $dlg.Height)
        $dlg.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $dlg.Width, $dlg.Height)))
        $bmp.Save($script:DmConfirmPng, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
        $script:DmConfirmLines = $Lines
        $dlg.Close(); $dlg.Dispose(); return $false
    }
    $res = $dlg.ShowDialog($script:DmOwner); $dlg.Dispose()
    return ($res -eq [System.Windows.Forms.DialogResult]::OK)
}

function Show-DmInput {
    param([string]$Title, [string]$Prompt, [string]$Default = '')
    if ($script:DmConfirmPng) { return $Default }   # TEST ONLY (-RenderConfirm): take the default, so the confirm after it is drawn
    $dlg = New-Object System.Windows.Forms.Form; if (Get-Command Set-IanitorOffscreen -ErrorAction SilentlyContinue) { Set-IanitorOffscreen $dlg }   # tests: never on screen
    $dlg.Text = $Title; $dlg.StartPosition = 'CenterParent'; $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.BackColor = $IanitorTheme.Slate; $dlg.ForeColor = $IanitorTheme.Text; $dlg.Font = $IanitorTheme.UiFont
    $dlg.ClientSize = New-Object System.Drawing.Size(380, 150); Set-IanitorIcon $dlg
    $l = New-IanitorLabel -Text $Prompt; $l.MaximumSize = New-Object System.Drawing.Size(348, 0)
    $l.Location = New-Object System.Drawing.Point(16, 16); $dlg.Controls.Add($l)
    $tb = New-Object System.Windows.Forms.TextBox
    $tb.Text = $Default; $tb.Location = New-Object System.Drawing.Point(18, 60); $tb.Size = New-Object System.Drawing.Size(200, 24)
    $tb.BackColor = $IanitorTheme.SlateRise; $tb.ForeColor = $IanitorTheme.Text; $tb.BorderStyle = 'FixedSingle'
    $dlg.Controls.Add($tb)
    $okBtn = New-IanitorButton -Text 'OK' -Width 90 -Height 28; $okBtn.Location = New-Object System.Drawing.Point(150, 104)
    $cancelBtn = New-IanitorButton -Text 'Cancel' -Width 90 -Height 28; $cancelBtn.Location = New-Object System.Drawing.Point(252, 104)
    $okBtn.DialogResult = [System.Windows.Forms.DialogResult]::OK; $cancelBtn.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($okBtn); $dlg.Controls.Add($cancelBtn); $dlg.AcceptButton = $okBtn; $dlg.CancelButton = $cancelBtn
    $res = $dlg.ShowDialog($script:DmOwner); $val = $tb.Text; $dlg.Dispose()
    if ($res -eq [System.Windows.Forms.DialogResult]::OK) { return $val }
    return $null
}

function Update-DmModel {
    # read the disks again. 1428A: the chosen disk stays chosen when it is still there (followed to its new number), and
    # with -Why (or -Announce) the status says what changed. Without them the caller's own status line stays.
    param([string]$Why = '', [switch]$Announce)
    $before = @($script:DmDisks)
    $selPart = $script:DmSelPart
    $readAt = Get-Date   # 1511: taken BEFORE the read, so a "disk changed" note written while it runs is seen on the next look
    $script:DmDisks = @(Get-DiskModel)
    $script:DmLastRead = $readAt
    $script:DmFinder = Get-DmFinder $script:DmDisks
    try { $script:DmSig = Get-DmDiskSignature } catch { }
    if (($Why -or $Announce) -and $script:DmHand -and $script:DmHand.State -ne 'none') { $script:DmHand = $null }   # the hand-off's line was true for the first read only
    if ($null -ne $script:DmSelDisk) {
        $n = Resolve-DmChosen -Before $before -After $script:DmDisks -Number ([int]$script:DmSelDisk)
        if ($n -lt 0) { $script:DmSelDisk = $null; $script:DmSelPart = $null }
        else {
            $script:DmSelDisk = $n
            $d = $script:DmDisks | Where-Object { $_.Number -eq $n } | Select-Object -First 1
            if ($null -ne $selPart -and -not @($d.Partitions | Where-Object { $_.Number -eq $selPart }).Count) { $script:DmSelPart = $null }
        }
    }
    if ($script:DmFoldTo -ge 0) { $script:DmFoldTo = Resolve-DmChosen -Before $before -After $script:DmDisks -Number ([int]$script:DmFoldTo) }
    if ($Why -or $Announce) {
        # 1516: one line per disk, listed at the top with the time, kept until the next announced re-read
        $lines = @(Get-DmChangeLines -Before $before -After $script:DmDisks)
        if ($lines.Count -or $Why) { $script:DmChange = @{ When = $readAt; Why = $Why; Lines = $lines } }
    }
    Build-DmList; Update-DmChangeBox; Update-DmSelection
    if ($Why -or $Announce) {
        $t = Get-DmChangeText -Before $before -After $script:DmDisks -Why $Why
        if ($t) { Set-DmStatus $t }
    }
}

function Update-DmChangeBox {
    # 1516: the list of what changed at the top of the window (under the top bar), with its time and what made the
    # window look ('Effigi has closed.'). Hidden until there is something to say. "Hide" puts it away; the next
    # announced re-read replaces it.
    $b = $script:DmChangeBox; if (-not $b) { return }
    $c = $script:DmChange
    if (-not $c) { $b.Visible = $false; return }
    $b.SuspendLayout(); $b.Controls.Clear(); $script:DmChangeW = $b.ClientSize.Width
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $head = 'Disks read again at ' + ([datetime]$c.When).ToString('HH:mm', $inv)
    if ($c.Why) { $head += ' (' + ([string]$c.Why).TrimEnd('.') + ')' }
    $head += $(if (@($c.Lines).Count) { ':' } else { ': nothing changed.' })
    $w = [Math]::Max(200, $b.ClientSize.Width - 110)
    $hl = New-IanitorLabel -Text $head; $hl.Font = $IanitorTheme.UiFontBold; $hl.BackColor = $IanitorTheme.SlateRise
    $hl.MaximumSize = New-Object System.Drawing.Size($w, 0); $hl.Location = New-Object System.Drawing.Point(16, 8); $b.Controls.Add($hl)
    $y = $hl.Bottom + 2
    foreach ($ln in @($c.Lines | Select-Object -First 8)) {
        $l = New-IanitorLabel -Text $ln; $l.BackColor = $IanitorTheme.SlateRise
        $l.MaximumSize = New-Object System.Drawing.Size($w, 0); $l.Location = New-Object System.Drawing.Point(28, $y); $b.Controls.Add($l); $y = $l.Bottom + 1
    }
    if (@($c.Lines).Count -gt 8) {
        $m = New-IanitorLabel -Text ('and ' + (@($c.Lines).Count - 8) + ' more (Save report... lists every disk)') -Dim; $m.BackColor = $IanitorTheme.SlateRise
        $m.Location = New-Object System.Drawing.Point(28, $y); $b.Controls.Add($m); $y = $m.Bottom + 1
    }
    $hide = New-IanitorButton -Text 'Hide' -Width 80 -Height 28
    $hide.Image = New-DmHubIcon 'close' $IanitorTheme.TextDim; $hide.ImageAlign = 'MiddleLeft'; $hide.TextImageRelation = 'ImageBeforeText'
    $hide.Padding = New-Object System.Windows.Forms.Padding(4, 0, 4, 0)
    $hide.Location = New-Object System.Drawing.Point(($b.ClientSize.Width - 94), 6); $hide.Anchor = 'Top,Right'
    $hide.Add_Click({ $script:DmChange = $null; Update-DmChangeBox })
    $b.Controls.Add($hide)
    $b.Height = [Math]::Max(($y + 8), 42); $b.Visible = $true
    $b.ResumeLayout()
}

# ---------------------------------------------------------------------------
# 1428A: watch the tools Disk Generalmajor opened, and the disks coming and going
# ---------------------------------------------------------------------------

$script:DmWatch = New-Object System.Collections.ArrayList   # @{ Proc; Tool; Disk } per tool opened from the hub
$script:DmSig = ''; $script:DmTick = 0; $script:DmFoldTo = -1; $script:DmWatchPending = ''

function Start-DmHubTool([string]$Tool, $Disk) {
    # 1425A: the tool opens with this disk chosen (Start-IanitorDiskTool; -From disk-general gives Effigi its "Back to
    # Disk Generalmajor" button and our PID); its Process is kept so its end is noticed (1428A)
    if ($Tool -eq 'diskspace') { Start-DmDiskContent $Disk; return }   # 2484B: Disk space takes drive letters, not a disk
    $nm = Get-IanitorDiskToolName $Tool
    if ($script:DmFake) { Set-DmStatus ('Test disks: ' + $nm + ' is not opened (it would get disk ' + $Disk.Number + ').'); return }
    try {
        # 1501: the disk's key goes with its number (a tool refuses a number that is another disk by then); a parameter the
        # tool does not declare yet is listed in Dropped, and the status says so
        $key = Get-IanitorDiskKeyArg $Disk
        $a = Get-IanitorDiskToolArgs -Tool $Tool -Disk ([int]$Disk.Number) -DiskKey $key -From 'disk-general' -FromPid $PID
        $p = Start-IanitorDiskTool -Tool $Tool -Disk ([int]$Disk.Number) -DiskKey $key -From 'disk-general'
        if ($p) { [void]$script:DmWatch.Add(@{ Proc = $p; Tool = $Tool; Disk = [int]$Disk.Number }) }
        Set-DmStatus (Get-DmHubOpenText -Tool $Tool -Number ([int]$Disk.Number) -Dropped @($a.Dropped)) -Good
    } catch { Set-DmStatus ($nm + ' did not start: ' + $_.Exception.Message) -Bad }
}

function Update-DmWatch {
    # the watch timer (2 s): a tool that ended = read everything again; every other tick, Get-Disk alone tells whether a
    # disk came or went (or changed its partitions or went offline). While a dialog of this window is open, wait.
    $ended = @()
    foreach ($w in @($script:DmWatch)) {
        $gone = $true; try { $gone = [bool]$w.Proc.HasExited } catch { }
        if ($gone) { $ended += $w; [void]$script:DmWatch.Remove($w) }
    }
    foreach ($w in $ended) { $script:DmWatchPending = ((Get-IanitorDiskToolName $w.Tool) + ' has closed.') }
    if ($script:DmOwner -and -not $script:DmOwner.CanFocus) { return }   # a confirm or input box is open: later
    # 1511: a tool that stays open (Effigi after a copy) writes "a disk was changed"; a newer one than our last read = read again
    $done = $null
    if (Get-Command Get-IanitorDisksChanged -ErrorAction SilentlyContinue) { try { $done = Get-IanitorDisksChanged -Since $script:DmLastRead } catch { } }
    if ($done) {
        $dn = $(if ([int]$done.Number -ge 0) { 'disk ' + [int]$done.Number } else { 'a disk' })
        $script:DmWatchPending = (($script:DmWatchPending + ' ' + (Get-IanitorDiskToolName $done.Tool) + ' changed ' + $dn + '.').Trim())
    }
    $script:DmTick++
    $changed = $false
    if (-not $script:DmWatchPending -and ($script:DmTick % 2) -eq 0) {
        $sig = ''; try { $sig = Get-DmDiskSignature } catch { }
        $changed = ($sig -and $sig -ne $script:DmSig)
    }
    if ($script:DmWatchPending) { $why = $script:DmWatchPending; $script:DmWatchPending = ''; Update-DmModel -Why $why }
    elseif ($changed) { Update-DmModel -Announce }   # the status says what changed (nothing when only a detail did)
}

$script:DmIcons = @{}
function New-DmHubIcon {
    # the hub buttons' 16 px icons (an icon on everything): copy = two disks, check = a tick in a box, find = a
    # magnifier, recover = an arrow coming back, wipe = a disk crossed out. Drawn once per kind and colour.
    param([string]$Kind, $Color = $null)
    if ($null -eq $Color) { $Color = $IanitorTheme.Amber }
    $key = $Kind + ':' + $Color.ToArgb()
    if ($script:DmIcons.ContainsKey($key)) { return $script:DmIcons[$key] }
    $bmp = New-Object System.Drawing.Bitmap(16, 16); $g = [System.Drawing.Graphics]::FromImage($bmp); $g.SmoothingMode = 'AntiAlias'
    $pen = New-Object System.Drawing.Pen($Color, 1.4); $pen.LineJoin = 'Round'; $br = New-Object System.Drawing.SolidBrush($Color)
    switch ($Kind) {
        'copy' { $g.DrawRectangle($pen, 1.5, 2.5, 9, 6); $g.DrawRectangle($pen, 5.5, 7.5, 9, 6); $g.FillEllipse($br, 11, 10, 2, 2) }
        'check' { $g.DrawRectangle($pen, 1.5, 1.5, 13, 13); $g.DrawLines($pen, [System.Drawing.PointF[]]@((New-Object System.Drawing.PointF(4, 8.5)), (New-Object System.Drawing.PointF(7, 11.5)), (New-Object System.Drawing.PointF(12, 4.5)))) }
        'find' { $g.DrawEllipse($pen, 1.5, 1.5, 9, 9); $p2 = New-Object System.Drawing.Pen($Color, 2.2); $g.DrawLine($p2, 9.5, 9.5, 14.5, 14.5); $p2.Dispose() }
        'recover' {
            $g.DrawArc($pen, 2.5, 2.5, 11, 11, 200, 290)
            $g.FillPolygon($br, [System.Drawing.PointF[]]@((New-Object System.Drawing.PointF(0.5, 4)), (New-Object System.Drawing.PointF(5.5, 4.5)), (New-Object System.Drawing.PointF(2.5, 9))))
        }
        'wipe' { $g.DrawRectangle($pen, 1.5, 4.5, 13, 8); $g.DrawLine($pen, 3, 14.5, 13, 2.5) }
        # 2484B: Disk content = a small treemap (one big block, three smaller ones)
        'space' { $g.DrawRectangle($pen, 1.5, 1.5, 13, 13); $g.DrawLine($pen, 8.5, 1.5, 8.5, 14.5); $g.DrawLine($pen, 8.5, 7.5, 14.5, 7.5); $g.DrawLine($pen, 11.5, 7.5, 11.5, 14.5) }
        # 1517: an icon on every button of the bar (the disk's own actions too)
        'power' { $g.DrawArc($pen, 2.5, 3, 11, 11, -50, 280); $g.DrawLine($pen, 8, 1.5, 8, 7.5) }
        'lock' { $g.DrawRectangle($pen, 3.5, 7.5, 9, 6.5); $g.DrawArc($pen, 5, 2, 6, 7, 180, 180) }
        'unlock' { $g.DrawRectangle($pen, 3.5, 7.5, 9, 6.5); $g.DrawArc($pen, 5, 2, 6, 7, 180, 130) }
        'plus' { $g.DrawRectangle($pen, 1.5, 1.5, 13, 13); $g.DrawLine($pen, 8, 4.5, 8, 11.5); $g.DrawLine($pen, 4.5, 8, 11.5, 8) }
        'table' { $g.DrawRectangle($pen, 1.5, 2.5, 13, 11); $g.DrawLine($pen, 1.5, 6.5, 14.5, 6.5); $g.DrawLine($pen, 6, 6.5, 6, 13.5) }
        'wrench' { $g.DrawLine($pen, 3, 13, 9, 7); $g.DrawEllipse($pen, 8, 1.5, 6, 6) }
        'letter' { $g.DrawRectangle($pen, 1.5, 3.5, 13, 9); $f2 = New-Object System.Drawing.Font('Calibri', 7, [System.Drawing.FontStyle]::Bold); $g.DrawString('C:', $f2, $br, 2.5, 3.2); $f2.Dispose() }
        'format' { $g.DrawRectangle($pen, 1.5, 3.5, 13, 9); $g.DrawLine($pen, 4, 6, 12, 6); $g.DrawLine($pen, 4, 9, 9, 9) }
        'resize' { $g.DrawLine($pen, 1.5, 8, 14.5, 8); $g.DrawLine($pen, 1.5, 4.5, 1.5, 11.5); $g.DrawLine($pen, 14.5, 4.5, 14.5, 11.5); $g.DrawLine($pen, 1.5, 8, 4.5, 5.5); $g.DrawLine($pen, 1.5, 8, 4.5, 10.5); $g.DrawLine($pen, 14.5, 8, 11.5, 5.5); $g.DrawLine($pen, 14.5, 8, 11.5, 10.5) }
        'flag' { $g.DrawLine($pen, 3.5, 1.5, 3.5, 14.5); $g.FillPolygon($br, [System.Drawing.PointF[]]@((New-Object System.Drawing.PointF(3.5, 2)), (New-Object System.Drawing.PointF(13, 5)), (New-Object System.Drawing.PointF(3.5, 8.5)))) }
        'delete' { $g.DrawRectangle($pen, 3.5, 5, 9, 9.5); $g.DrawLine($pen, 2, 4, 14, 4); $g.DrawLine($pen, 6, 2, 10, 2); $g.DrawLine($pen, 6.5, 7.5, 6.5, 12); $g.DrawLine($pen, 9.5, 7.5, 9.5, 12) }
        'close' { $g.DrawLine($pen, 3.5, 3.5, 12.5, 12.5); $g.DrawLine($pen, 12.5, 3.5, 3.5, 12.5) }
        'save' { $g.DrawRectangle($pen, 2, 2, 12, 12); $g.DrawRectangle($pen, 5, 2, 6, 4); $g.DrawRectangle($pen, 4.5, 9, 7, 5) }
    }
    $pen.Dispose(); $br.Dispose(); $g.Dispose()
    $script:DmIcons[$key] = $bmp
    return $bmp
}

function New-DmDiskMap {
    param($Disk, [bool]$Off = $false)
    $panel = New-Object System.Windows.Forms.Panel
    $panel.Size = New-Object System.Drawing.Size(636, 52)
    $panel.BackColor = $IanitorTheme.SlateDark
    $panel.Tag = $Disk.Number
    $panel | Add-Member -NotePropertyName DmOff -NotePropertyValue $Off -Force
    $panel.Add_Paint({
        param($s, $e)
        $dn = [int]$s.Tag
        $disk = $script:DmDisks | Where-Object { $_.Number -eq $dn } | Select-Object -First 1
        if ($null -eq $disk -or $disk.Size -le 0) { return }
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
        $panelW = $s.Width;   # 263: not $W - PowerShell names ignore case, and $w is each segment's width
        $H = $s.Height; $trackTop = 2; $trackH = 18; $spineY = $trackTop + $trackH + 12; $labelY = $spineY + 3
        $scale = $panelW / [double]$disk.Size; $rects = @{}
        # build the segments along the disk: real partitions, plus the free gaps between/after them (so a RAW disk shows
        # one dashed "unallocated" segment). Each partition becomes a labelled block; free space is a dashed hollow block.
        $segs = @(); $cursor = [uint64]0
        foreach ($p in ($disk.Partitions | Sort-Object Offset)) {
            if ($p.Offset -gt $cursor -and ($p.Offset - $cursor) -gt 1MB) {
                $segs += [pscustomobject]@{ Free = $true; Offset = $cursor; Size = ($p.Offset - $cursor); Num = $null; Label = ('free ' + (Format-IanitorDiskSize ($p.Offset - $cursor))) }
            }
            $lab = $p.Letter; if ($lab) { $lab = $lab + ':' }
            $nm = $p.Label
            if (-not $nm -and $p.Foreign) { $nm = Get-IanitorIdShort $p.Id }   # 531B: 'home (ext4)', 'tank (ZFS)'
            if (-not $nm) { $nm = $p.FileSystem }
            if (-not $nm -and $p.Id) { $nm = Get-IanitorIdShort $p.Id }
            if (-not $nm) { $nm = $p.Type }
            if ($nm) { $lab = ($lab + ' ' + $nm).Trim() }
            if (-not $lab) { $lab = 'partition ' + $p.Number }
            $fr = Get-IanitorFreeText $p; if ($fr) { $lab += (', ' + $fr) }   # 2485A: 'C: Windows, 31.2 GB free'
            $role = ''; if ($p.Foreign) { $role = $p.Id.Role }
            $segs += [pscustomobject]@{ Free = $false; Offset = $p.Offset; Size = $p.Size; Num = $p.Number; Label = $lab; Role = $role; Part = $p }
            $cursor = [uint64]$p.Offset + [uint64]$p.Size
        }
        if (($disk.Size - $cursor) -gt 1MB -and $cursor -lt $disk.Size -and -not ($disk.Id -and @($disk.Partitions).Count -eq 0)) {
            $segs += [pscustomobject]@{ Free = $true; Offset = $cursor; Size = ($disk.Size - $cursor); Num = $null; Label = ('free ' + (Format-IanitorDiskSize ($disk.Size - $cursor))); Role = '' }
        }
        if ($segs.Count -eq 0) {
            if ($disk.Id) {   # a RAW disk that is a whole-disk ZFS / LUKS / RAID member: one solid, marked block, not "unallocated"
                $segs += [pscustomobject]@{ Free = $false; Offset = [uint64]0; Size = $disk.Size; Num = $null; Label = ('whole disk: ' + (Get-IanitorIdShort $disk.Id)); Role = $disk.Id.Role }
            } else { $segs += [pscustomobject]@{ Free = $true; Offset = [uint64]0; Size = $disk.Size; Num = $null; Label = 'unallocated'; Role = '' } }
        }
        # VM 4 Dec 2026: on the light theme the map was too faint (pale fills over a pale track, lines in Line). Light gets
        # stronger fills, darker edges, spine and leaders in LineSoft and labels in Text; dark stays as it was.
        $lightMap = ($IanitorThemeName -eq 'light')
        $fillA = $(if ($lightMap) { @(150, 220) } else { @(70, 130) })
        $lineCol = $(if ($lightMap) { $IanitorTheme.LineSoft } else { $IanitorTheme.Line })
        $labelCol = $(if ($lightMap) { $IanitorTheme.Text } else { $IanitorTheme.TextDim })
        # the disk spine
        $spine = New-Object System.Drawing.Pen($lineCol, 1); $g.DrawLine($spine, 0, $spineY, ($panelW - 1), $spineY); $spine.Dispose()
        $font = New-Object System.Drawing.Font('Calibri', 8); $lastRight = -1
        foreach ($seg in $segs) {
            $x = [int]([Math]::Floor($seg.Offset * $scale))
            $w = [int]([Math]::Max(3, [Math]::Floor($seg.Size * $scale))); if ($x + $w -gt $panelW) { $w = $panelW - $x }
            $isSel = ($null -ne $seg.Num -and $script:DmSelDisk -eq $dn -and $script:DmSelPart -eq $seg.Num)
            if (-not $seg.Free) {
                if ($null -ne $seg.Num) { $rects[[string]$seg.Num] = New-Object System.Drawing.Rectangle($x, 0, $w, $H) }   # whole column is clickable
                # 1504: the fill is the shared bar's colour for this kind of partition (EFI blue, MSR grey, recovery gold, NTFS
                # amber, any other data lavender), so a USB stick of exFAT photos does not look empty; chosen = stronger
                $kindCol = $IanitorTheme.SlateRise
                if ($seg.Part) { try { $kindCol = Get-IanitorPartColor $seg.Part } catch { } }
                $fillCol = [System.Drawing.Color]::FromArgb($(if ($isSel) { $fillA[1] } else { $fillA[0] }), $kindCol.R, $kindCol.G, $kindCol.B)
                $under = New-Object System.Drawing.SolidBrush($IanitorTheme.SlateDark); $g.FillRectangle($under, $x, $trackTop, $w, $trackH); $under.Dispose()
                $fb = New-Object System.Drawing.SolidBrush($fillCol); $g.FillRectangle($fb, $x, $trackTop, $w, $trackH); $fb.Dispose()
                $penCol = $kindCol
                if ($lightMap) { $penCol = [System.Drawing.Color]::FromArgb(255, [int]($kindCol.R * 0.7), [int]($kindCol.G * 0.7), [int]($kindCol.B * 0.7)) }   # a full, darker edge on light
                $penW = 1; if ($isSel) { $penCol = $IanitorTheme.Amber; $penW = 2 }
                $pen = New-Object System.Drawing.Pen($penCol, $penW); $g.DrawRectangle($pen, $x, $trackTop, [Math]::Max(1, $w - 1), $trackH - 1); $pen.Dispose()
                if ($seg.Role) {
                    # 531B: data Windows does not name - an amber left edge, and the role icon (533A) when the block has room
                    $eb = New-Object System.Drawing.SolidBrush($IanitorTheme.Amber); $g.FillRectangle($eb, $x, $trackTop, [Math]::Min(3, $w), $trackH); $eb.Dispose()
                    if ($w -ge 26) { Invoke-IanitorRoleIcon -G $g -Role $seg.Role -X ($x + 7) -Y ($trackTop + 2) -Size 14 -Color $IanitorTheme.Amber }
                }
            } else {
                $pen = New-Object System.Drawing.Pen($lineCol, 1); $pen.DashStyle = 'Dash'
                $g.DrawRectangle($pen, $x, $trackTop, [Math]::Max(1, $w - 1), $trackH - 1); $pen.Dispose()
            }
            # leader line down to the spine + a label under it (skip a label that would collide, unless it is selected)
            $midX = $x + [int]($w / 2)
            $leadCol = $lineCol; if ($isSel) { $leadCol = $IanitorTheme.Amber }
            $lead = New-Object System.Drawing.Pen($leadCol, 1); $g.DrawLine($lead, $midX, ($trackTop + $trackH), $midX, $spineY); $lead.Dispose()
            $sz = $g.MeasureString($seg.Label, $font); $lx = $midX - [int]($sz.Width / 2)
            if ($lx -lt 0) { $lx = 0 }; if ($lx + $sz.Width -gt $panelW) { $lx = [int]($panelW - $sz.Width) }
            if ($lx -gt $lastRight -or $isSel) {
                $brushCol = $labelCol; if ($isSel) { $brushCol = $IanitorTheme.Amber }
                $lb = New-Object System.Drawing.SolidBrush($brushCol); $g.DrawString($seg.Label, $font, $lb, $lx, $labelY); $lb.Dispose()
                $lastRight = $lx + [int]$sz.Width + 6
            }
        }
        $font.Dispose()
        # (whole-disk selection is shown on the card's left edge, not on the map: Erlend 3 Dec, the frame round the map
        # looked like a partition selection; see the card's Paint handler in the disk list)
        $s | Add-Member -NotePropertyName PartRects -NotePropertyValue $rects -Force
    })
    $panel.Add_MouseClick({
        param($s, $e)
        $dn = [int]$s.Tag; $hit = $null
        if ($s.PSObject.Properties['DmOff'] -and $s.DmOff) { return }   # 1500: a refused disk's greyed card cannot be chosen
        if ($s.PSObject.Properties['PartRects']) {
            foreach ($k in $s.PartRects.Keys) { if ($s.PartRects[$k].Contains($e.Location)) { $hit = [int]$k; break } }
        }
        # RIGHT-click (Erlend, 30 Nov: "right-click and chkdsk"): select the target and pop up a menu with the same
        # actions as the button row (Check disk first) - a shortcut only; the buttons stay ("always have a button").
        if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Right) {
            $script:DmSelDisk = $dn; $script:DmSelPart = $hit
            Update-DmSelection
            $menu = New-Object System.Windows.Forms.ContextMenuStrip
            $menu.BackColor = $IanitorTheme.SlateRise; $menu.ForeColor = $IanitorTheme.Text; $menu.ShowImageMargin = $false
            $menu.Font = $IanitorTheme.UiFont   # same size as the buttons (VM 1 Dec: the menu's font was smaller)
            foreach ($b in @($script:DmActions.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] })) {   # 1517: the group headings are labels
                $item = $menu.Items.Add($b.Text); $item.Enabled = $b.Enabled
                $btn = $b; $item.Add_Click({ $btn.PerformClick() }.GetNewClosure())
            }
            if ($menu.Items.Count) { $menu.Show($s, $e.Location) }
            return
        }
        # click the same target again to DESELECT (Erlend, 30 Nov: "I cannot unselect disk 0"); otherwise select it.
        if ($script:DmSelDisk -eq $dn -and $script:DmSelPart -eq $hit) {
            $script:DmSelDisk = $null; $script:DmSelPart = $null
        } else {
            $script:DmSelDisk = $dn; $script:DmSelPart = $hit
        }
        Update-DmSelection
    })
    $script:DmMapPanels[[string]$Disk.Number] = $panel
    return $panel
}

function Show-DmMenu($Control, $Location) {
    # the right-click menu: the same actions as the button row (a shortcut only; the buttons stay)
    $menu = New-Object System.Windows.Forms.ContextMenuStrip
    $menu.BackColor = $IanitorTheme.SlateRise; $menu.ForeColor = $IanitorTheme.Text; $menu.ShowImageMargin = $false
    $menu.Font = $IanitorTheme.UiFont
    foreach ($b in @($script:DmActions.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] })) {   # 1517: the group headings are labels
        $item = $menu.Items.Add($b.Text); $item.Enabled = $b.Enabled
        $btn = $b; $item.Add_Click({ $btn.PerformClick() }.GetNewClosure())
    }
    if ($menu.Items.Count) { $menu.Show($Control, $Location) }
}

function Select-DmWholeDisk([int]$Dn, [bool]$Right = $false, $Control = $null, $Location = $null) {
    # finding 11: the whole disk from its title line. A second click deselects; a right-click opens the menu.
    if ($Right) {
        $script:DmSelDisk = $Dn; $script:DmSelPart = $null; Update-DmSelection
        if ($Control) { Show-DmMenu $Control $Location }
        return
    }
    if ($script:DmSelDisk -eq $Dn -and $null -eq $script:DmSelPart) { $script:DmSelDisk = $null } else { $script:DmSelDisk = $Dn; $script:DmSelPart = $null }
    Update-DmSelection
}

function Get-DmCardWidth {
    # the cards use the whole width of the list (VM 1 Dec: a fixed 668 px left a gap on the right)
    $l = $script:DmList; if (-not $l) { return 640 }
    $w = $l.ClientSize.Width - $l.Padding.Left - $l.Padding.Right - 8
    if ($w -lt 320) { $w = 320 }
    return $w
}

function Test-DmWholeChosen([int]$Dn) { return ($null -ne $script:DmSelDisk -and [int]$script:DmSelDisk -eq $Dn -and $null -eq $script:DmSelPart) }

function Get-DmWindowsLine($D) {
    # 1502: "Windows found on C:, computer name SHOP-PC-07" for the card (Get-IanitorWindowsOn on the disk's letters; the
    # running system's own disk is not opened for its name: -NoHive). Test disks: the JSON's own line, no real drive is read.
    if ($script:DmFake) { return [string]$D.WindowsLine }
    if (-not (Get-Command Get-IanitorWindowsOn -ErrorAction SilentlyContinue)) { return '' }
    $letters = @($D.Partitions | ForEach-Object { [string]$_.Letter } | Where-Object { $_ })
    if (-not $letters.Count) { return '' }
    try {
        $w = @(Get-IanitorWindowsOn -Letters $letters -CacheKey (Get-IanitorDiskKey $D) -NoHive:([bool]($D.IsBoot -or $D.IsSystem)))
        return (Get-IanitorWindowsLine -Windows $w)
    } catch { return '' }
}

function New-DmCard($D, [string]$Why = '') {
    # 1421A: the shared card in Effigi's look (badge, title, kind, ID/serial line), Disk Generalmajor's own map as its strip
    # (click a partition or the free space, right-click for the menu), the in-use line (1426A), offline / read-only in
    # amber. A click on the card (not the map) selects the whole disk: gold edge and frame (Erlend 3 Dec).
    # 1518: the table style, health and flags ride on the kind line (a card loses a row). 1502: the Windows line.
    # -Why (1500): the greyed card of a disk that cannot be chosen (no card in the reader, or the hand-off's refusal).
    $flags = @()
    if ($D.IsSystem) { $flags += 'system' }; if ($D.IsBoot) { $flags += 'boot' }
    $style = $(if ($D.Style) { [string]$D.Style } else { 'no table' })
    $kind = Get-IanitorDiskKind -Bus ([string]$D.Bus) -Media ([string]$D.Media)
    $kindLine = ([string]$kind.Label + '   ' + $style + '   health: ' + $D.Health + $(if ($flags.Count) { '   [' + ($flags -join ', ') + ']' } else { '' }))
    $warn = @()
    $iu = Get-DmInUseLine $D; if ($iu) { $warn += $iu }
    if ($D.IsOffline) { $warn += 'Offline: Windows does not use this disk until it is brought online.' }
    if ($D.IsReadOnly) { $warn += 'Read-only: nothing can be written to it until read-only is cleared.' }
    $off = [bool]$Why
    $map = New-DmDiskMap -Disk $D -Off $off
    $card = New-IanitorDiskCard -Disk $D -Width $script:DmCardW -KindLine $kindLine -Warn $warn -Why $Why -WindowsLine (Get-DmWindowsLine $D) -Strip $map -Accent $IanitorTheme.Gold `
        -Chosen:((-not $off) -and (Test-DmWholeChosen ([int]$D.Number))) -Live -Off $off -Data @{ DiskNo = [int]$D.Number } `
        -OnClick { param($t) if ($script:DmCardRight) { $script:DmCardRight = $false; return }; Select-DmWholeDisk ([int]$t.DiskNo); Step-DmClickEgg ([int]$t.DiskNo) }
    # the right-click menu from the card too (finding 11): select the whole disk, then the menu. MouseDown comes before
    # the click, so the flag tells the card's own click to leave the selection alone.
    foreach ($x in @($card) + @($card.Controls)) {
        if ($x -eq $map -or $off) { continue }
        $x.Add_MouseDown({
            param($s, $e)
            $script:DmCardRight = ($e.Button -eq [System.Windows.Forms.MouseButtons]::Right)
            if ($script:DmCardRight) {
                $c = $s; while ($c -and -not ($c.Tag -is [hashtable] -and $c.Tag.ContainsKey('IdcCard'))) { $c = $c.Parent }
                if ($c) { Select-DmWholeDisk ([int]$c.Tag.DiskNo) $true $s $e.Location }
            }
        })
    }
    $script:DmCards[[string]$D.Number] = $card
    return $card
}

function Step-DmClickEgg([int]$Dn) {
    # Erlend 5 Dec, a small easter egg: the SAME card clicked a third time in a row gets one grey line under it. Gone on
    # a click on another card or a re-read (Build-DmList). Never for the IanitorPE stick's card.
    if ($script:DmEggLabel) { try { $script:DmList.Controls.Remove($script:DmEggLabel); $script:DmEggLabel.Dispose() } catch { }; $script:DmEggLabel = $null }
    if ($script:DmEggDisk -eq $Dn) { $script:DmEggCount++ } else { $script:DmEggDisk = $Dn; $script:DmEggCount = 1 }
    if ($script:DmEggCount -ne 3) { return }
    $stick = ''; try { $stick = [string](Test-IanitorStickDisk -Finder $script:DmFinder -Number $Dn) } catch { $stick = 'unknown' }
    if ($stick) { return }
    $card = $script:DmCards[[string]$Dn]
    if (-not $card -or -not $script:DmList.Controls.Contains($card)) { return }
    $l = New-IanitorLabel -Text '[Logic - Easy: Success] Yes, this is the disk you clicked twice already.'
    $l.ForeColor = $IanitorTheme.TextOff; $l.Margin = New-Object System.Windows.Forms.Padding(4, 0, 0, 6)
    $script:DmList.Controls.Add($l)
    $script:DmList.Controls.SetChildIndex($l, $script:DmList.Controls.GetChildIndex($card) + 1)
    $script:DmEggLabel = $l
}

function Build-DmList {
    $script:DmEggLabel = $null; $script:DmEggDisk = -1; $script:DmEggCount = 0
    $script:DmList.SuspendLayout(); $script:DmList.Controls.Clear(); $script:DmMapPanels = @{}; $script:DmCards = @{}
    if (@($script:DmDisks).Count -eq 0) {
        $script:DmList.Controls.Add((New-IanitorLabel -Text 'No disks found. Press Refresh, or check that the drive is connected.' -Dim))
        $script:DmList.ResumeLayout(); return
    }
    $script:DmCardW = Get-DmCardWidth
    # a card reader with no card in it has nothing to show or change: it goes to the dim "Cannot be used:" lines (1507:
    # the shared words). 1500: the disk this window was opened with, when the hand-off refused it or found it was
    # another disk by now, is a greyed card with the reason (never chosen).
    $h = $script:DmHand
    $items = @(foreach ($d in $script:DmDisks) {
        $why = $(if ([double]$d.Size -lt 1MB) { Get-IanitorWhy -Reason nomedia } else { '' })
        if ($h -and $h.State -in @('refused', 'changed') -and [int]$d.Number -eq [int]$h.Asked) { $why = [string]$h.Why }
        @{ Disk = $d; Why = $why }
    })
    # 1425A: opened with -Disk N (Effigi's "Back to Disk Generalmajor" when this window was closed): that disk alone, and
    # "Change disk..." unfolds the rest. 1500: its one line on top (red when it went wrong).
    $line = ''; $bad = $false
    if ($h -and $h.Line -and $h.State -ne 'none') { $line = [string]$h.Line; $bad = [bool]$h.Bad }
    [void](Add-IanitorDiskList -List $script:DmList -Width $script:DmCardW -Items $items -NewCard { param($it) New-DmCard $it.Disk ([string]$it.Why) } `
        -Folded:($script:DmFoldTo -ge 0) -ChosenNumber $script:DmFoldTo -Line $line -LineBad:$bad `
        -OnUnfold { $script:DmFoldTo = -1; if ($script:DmHand -and $script:DmHand.State -eq 'chosen') { $script:DmHand = $null }; Build-DmList; Update-DmSelection })
    $script:DmList.ResumeLayout()
}

function Update-DmCardWidths {
    # the list's width changed: the cards are built again at the new width (their lines wrap to it), once the resize
    # has settled (a timer), so dragging the window edge does not rebuild on every pixel
    if (-not $script:DmList -or -not $script:DmCardW) { return }
    if ([Math]::Abs((Get-DmCardWidth) - $script:DmCardW) -lt 6) { return }
    if (-not $script:DmWidthTimer) {
        $script:DmWidthTimer = New-Object System.Windows.Forms.Timer; $script:DmWidthTimer.Interval = 200
        $script:DmWidthTimer.Add_Tick({ $script:DmWidthTimer.Stop(); if ([Math]::Abs((Get-DmCardWidth) - $script:DmCardW) -ge 6) { Build-DmList } })
    }
    $script:DmWidthTimer.Stop(); $script:DmWidthTimer.Start()
}

function Update-DmCardChosen {
    # the whole-disk selection on the cards (gold edge and frame) without building them again
    foreach ($k in @($script:DmCards.Keys)) {
        $c = $script:DmCards[$k]; $sel = Test-DmWholeChosen ([int]$k)
        if ([bool]$c.Tag.Chosen -ne $sel) { $c.Tag.Chosen = $sel; $c.BackColor = $(if ($sel) { Get-IanitorChosenBack $c.Tag.Accent } else { $IanitorTheme.SlateRise }) }
        $c.Invalidate()
    }
}

function Show-DmChosenCard {
    # 1512: the chosen disk's card is scrolled into view (after the layout has settled), so the bar never names a disk the
    # list has scrolled away
    if ($null -eq $script:DmSelDisk -or -not $script:DmList -or -not $script:DmList.IsHandleCreated) { return }
    $c = $script:DmCards[[string]$script:DmSelDisk]
    if (-not $c) { return }
    $script:DmScrollTo = $c
    try { [void]$script:DmList.BeginInvoke([System.Windows.Forms.MethodInvoker] { try { $script:DmList.ScrollControlIntoView($script:DmScrollTo) } catch { } }) } catch { }
}

function Add-DmGroupHeading([string]$Text) {
    # 1517: a labelled group in the button bar ("This disk" / "Open another tool with this disk"): a label on a row of its own
    $a = $script:DmActions
    if ($a.Controls.Count) { $a.SetFlowBreak($a.Controls[$a.Controls.Count - 1], $true) }
    $l = New-IanitorLabel -Text $Text -Dim; $l.Font = $IanitorTheme.UiFontBold
    $l.Margin = New-Object System.Windows.Forms.Padding(2, $(if ($a.Controls.Count) { 8 } else { 2 }), 6, 2)
    $a.Controls.Add($l); $a.SetFlowBreak($l, $true)
}

function Add-DmHubGroup($Disk = $null, [string]$Heading = 'Open another tool with this disk') {
    # 1515: the hub buttons are always there: with no disk chosen they are greyed ("Choose a disk first"); with a
    # partition chosen they act on its disk. 1517: a group of their own, Wipe last in red.
    $hub = @(Get-DmHubTools -Disk $Disk -Finder $script:DmFinder -IsPe $script:DmIsPe)
    if (-not $hub.Count) { return }
    Add-DmGroupHeading $(if ($null -eq $Disk) { 'Open another tool with a disk (choose a disk first)' } else { $Heading })
    foreach ($h in $hub) {
        $tool = [string]$h.Tool; $dk = $Disk
        $b = New-DmActionButton -Text $h.Text -Icon $h.Icon -Why ([string]$h.Why) -Line ([string]$h.Line) -Danger:($tool -eq 'footgun') -OnClick ({ Start-DmHubTool $tool $dk }.GetNewClosure())
        $b.Tag = @{ HubTool = $tool; Why = [string]$h.Why }
        $script:DmActions.Controls.Add($b)
    }
}

function Get-DmWhyText {
    # why the greyed buttons are greyed, under the selection line (a greyed button shows no tooltip): the hub buttons
    # each with the shared one-line refusal, the other buttons grouped by their reason ("Take offline, New partition: ...")
    $notes = @($script:DmWhyNotes)
    if (-not $notes.Count) { return '' }
    $out = @(); $grp = [ordered]@{}
    foreach ($n in @($notes | Where-Object { -not $_.Line })) { if (-not $grp.Contains([string]$n.Why)) { $grp[[string]$n.Why] = @() }; $grp[[string]$n.Why] += [string]$n.Name }
    foreach ($k in @($grp.Keys)) { $out += ((@($grp[$k]) -join ', ') + ': ' + $k) }
    foreach ($n in @($notes | Where-Object { $_.Line })) { $out += [string]$n.Line }
    return ($out -join "`r`n")
}

function Update-DmSelection {
    foreach ($mp in $script:DmMapPanels.Values) { $mp.Invalidate() }
    Update-DmCardChosen   # the cards' gold edge and frame (whole disk chosen)
    $script:DmActions.Controls.Clear(); $script:DmWhyNotes = @()
    $d = Get-DmSelectedDisk; $p = Get-DmSelectedPartition
    Set-DmInfo $null
    if ($null -eq $d) {
        $script:DmDetail.Text = 'Nothing selected. Click a partition, or a disk''s card (or its free space) for whole-disk actions; the buttons below open the other disk tools with that disk.'
        Add-DmHubGroup $null
        Update-DmActionsLayout; return
    }
    # 1512: the line names what the buttons act on: number, model, size
    $model = ([string]$d.Name).Trim(); if (-not $model) { $model = '(no name)' }
    if ($null -ne $p) {
        $lt = '(no letter)'; if ($p.Letter) { $lt = $p.Letter + ':' }
        $fs = Get-DmFsText $p
        $lv = Get-DmIdLabel $p; $lab = ''; if ($lv) { $lab = ' "' + $lv + '"' }
        $act = ''; if ($p.IsActive) { $act = '  active' }
        $fr = Get-IanitorFreeText $p; if ($fr) { $act += ('  (' + $fr + ')') }   # 2485A
        $script:DmDetail.Text = ('Disk {0}, partition {1} ({2}):  {3}  {4}  {5}{6}{7}' -f $d.Number, $p.Number, $model, $lt, (Format-IanitorDiskSize $p.Size), $fs, $lab, $act)
        if ($p.Foreign) { Set-DmInfo $p.Id } elseif ($p.Id -and $p.Id.Uuid) { Set-DmInfo $p.Id -UuidOnly }
        Add-DmGroupHeading 'This partition'
        Add-DmPartitionActions -Disk $d -Part $p
        Add-DmHubGroup $d ('Open another tool with disk ' + $d.Number)
    } else {
        $freeTxt = ''; if ($d.LargestFree -gt 1MB) { $freeTxt = '   free: ' + (Format-IanitorDiskSize $d.LargestFree) }
        $script:DmDetail.Text = ('Disk {0} selected (whole disk): {1}, {2}, {3}{4}' -f $d.Number, $model, (Format-IanitorDiskSize $d.Size), $(if ($d.Style) { $d.Style } else { 'no table' }), $freeTxt)
        if ($d.Id) { Set-DmInfo $d.Id }
        Add-DmGroupHeading 'This disk'
        Add-DmDiskActions -Disk $d
        Add-DmHubGroup $d
    }
    $why = Get-DmWhyText
    if ($why) { $script:DmDetail.Text = $script:DmDetail.Text + "`r`n" + $why }
    Update-DmActionsLayout
    Show-DmChosenCard
}

function Set-DmInfo($Id, [switch]$UuidOnly) {
    # 532B: under the selection line, an amber line with the role icon (what it is, that it holds data, what to boot to
    # read it), then the UUID dim on its own line. -UuidOnly: a partition Windows names itself shows just its UUID.
    if (-not $script:DmInfo) { return }
    $script:DmInfo.Visible = $false; $script:DmUuid.Visible = $false
    if (-not $Id) { return }
    if (-not $UuidOnly) {
        $script:DmInfoText.Text = Get-IanitorIdInfoLine $Id
        $script:DmInfoIcon.Tag = $Id.Role; $script:DmInfoIcon.Invalidate()
        $script:DmInfo.Visible = $true
    }
    if ($Id.Uuid) { $script:DmUuid.Text = 'UUID ' + $Id.Uuid; $script:DmUuid.Visible = $true }
}

function Get-DmH($Ctl, [int]$W) { return $Ctl.GetPreferredSize((New-Object System.Drawing.Size($W, 0))).Height }

function Update-DmActionsLayout {
    # The bottom bar, laid out top to bottom with nothing at a fixed place (VM 1 Dec: a two-line chkdsk status ran into the
    # credit, and a 700 px cap left the right of the window unused): selection line, the button row (wraps to as many
    # rows as it needs - "always have a button"), the chkdsk run, its own output when shown, the status, the credit.
    # The bar grows to fit; the disk list above shrinks and scrolls.
    $b = $script:DmBottom; $a = $script:DmActions
    if (-not $a -or -not $b -or $script:DmLayoutBusy) { return }
    $script:DmLayoutBusy = $true
    try {
        $w = [Math]::Max(260, $b.ClientSize.Width - 44)
        $y = 8
        $script:DmDetail.MaximumSize = New-Object System.Drawing.Size($w, 0)
        $script:DmDetail.Location = New-Object System.Drawing.Point(22, $y); $y += (Get-DmH $script:DmDetail $w) + 6
        if ($script:DmInfo -and $script:DmInfo.Visible) {
            $tw = $w - 24
            $script:DmInfoText.MaximumSize = New-Object System.Drawing.Size($tw, 0)
            $th = Get-DmH $script:DmInfoText $tw
            $script:DmInfo.Size = New-Object System.Drawing.Size($w, ([Math]::Max(18, $th)))
            $script:DmInfo.Location = New-Object System.Drawing.Point(22, $y); $y += $script:DmInfo.Height + 4
        }
        if ($script:DmUuid -and $script:DmUuid.Visible) {
            $script:DmUuid.Location = New-Object System.Drawing.Point(46, $y); $y += (Get-DmH $script:DmUuid $w) + 4
        }
        $a.Width = $w + 8
        $h = [Math]::Max(36, $a.GetPreferredSize((New-Object System.Drawing.Size($a.Width, 0))).Height)
        $a.Height = $h; $a.Location = New-Object System.Drawing.Point(18, $y); $y += $h + 4
        if ($script:DmRun -and $script:DmRun.Visible) {
            Update-DmRunLayout $w
            $script:DmRun.Location = New-Object System.Drawing.Point(22, $y); $y += $script:DmRun.Height + 6
        }
        if ($script:DmRaw -and $script:DmRaw.Visible) {
            $script:DmRaw.Size = New-Object System.Drawing.Size($w, 180)
            $script:DmRaw.Location = New-Object System.Drawing.Point(22, $y); $y += 186
        }
        if ($script:DmStatus.Text) {
            $script:DmStatus.Visible = $true; $script:DmStatus.MaximumSize = New-Object System.Drawing.Size($w, 0)
            $script:DmStatus.Location = New-Object System.Drawing.Point(22, $y); $y += (Get-DmH $script:DmStatus $w) + 6
        } else { $script:DmStatus.Visible = $false }
        if ($script:DmCredit) {
            $script:DmCredit.MaximumSize = New-Object System.Drawing.Size($w, 0)
            $script:DmCredit.Location = New-Object System.Drawing.Point(22, $y); $y += (Get-DmH $script:DmCredit $w) + 10
        }
        if ($b.Height -ne $y) { $b.Height = $y }
    } finally { $script:DmLayoutBusy = $false }
}

function Update-DmRunLayout([int]$W) {
    # the chkdsk run box: what it is doing, a progress bar, a note, and its buttons
    $r = $script:DmRun; $iw = $W - 24
    $r.Width = $W; $y = 8
    $script:DmRunText.MaximumSize = New-Object System.Drawing.Size($iw, 0)
    $script:DmRunText.Location = New-Object System.Drawing.Point(12, $y); $y += (Get-DmH $script:DmRunText $iw) + 6
    $script:DmRunBar.Size = New-Object System.Drawing.Size($iw, 10)
    $script:DmRunBar.Location = New-Object System.Drawing.Point(12, $y); $y += 16
    if ($script:DmRunNote.Text) {
        $script:DmRunNote.Visible = $true; $script:DmRunNote.MaximumSize = New-Object System.Drawing.Size($iw, 0)
        $script:DmRunNote.Location = New-Object System.Drawing.Point(12, $y); $y += (Get-DmH $script:DmRunNote $iw) + 4
    } else { $script:DmRunNote.Visible = $false }
    $bt = $script:DmRunBtns; $bt.Width = $iw + 8
    $bt.Height = [Math]::Max(34, $bt.GetPreferredSize((New-Object System.Drawing.Size($bt.Width, 0))).Height)
    $bt.Location = New-Object System.Drawing.Point(8, $y); $y += $bt.Height + 4
    $r.Height = $y
}

function New-DmActionButton {
    param([string]$Text, [scriptblock]$OnClick, [switch]$Disabled, [string]$Icon = '', [string]$Tip = '', [string]$Why = '', [string]$Line = '', [switch]$Danger)
    # 150 px, wider when the text needs it (Erlend 4 Dec 2026: "Restore partition table..." was cut). -Icon: the icon
    # (New-DmHubIcon) before the text, on EVERY button (1517); -Tip: why it is greyed, as a tooltip. -Why (1513 1514 1515):
    # the button is greyed and the reason goes to the selection line (Get-DmWhyText; -Line = its own one-line refusal, the
    # hub's). -Danger (1517): the button that destroys, a red icon and a red edge.
    $dead = ([bool]$Disabled -or [bool]$Why)
    if ($Why -and -not $Tip) { $Tip = $Why }
    $tw = [System.Windows.Forms.TextRenderer]::MeasureText($Text, $IanitorTheme.UiFont).Width + 24 + $(if ($Icon) { 24 } else { 0 })
    $b = New-IanitorButton -Text $Text -Width ([Math]::Max(150, $tw)) -Height 30
    $b.Margin = New-Object System.Windows.Forms.Padding(2, 2, 6, 2)
    if ($Icon) {
        $ic = $IanitorTheme.Amber; if ($Danger) { $ic = $IanitorTheme.Bad }; if ($dead) { $ic = $IanitorTheme.TextDim }
        $b.Image = New-DmHubIcon $Icon $ic
        $b.ImageAlign = 'MiddleLeft'; $b.TextImageRelation = 'ImageBeforeText'; $b.Padding = New-Object System.Windows.Forms.Padding(6, 0, 6, 0)
    }
    if ($Danger -and -not $dead) { $b.FlatAppearance.BorderColor = $IanitorTheme.Bad }
    if ($Tip) {
        if (-not $script:DmTips) { $script:DmTips = New-Object System.Windows.Forms.ToolTip }
        $script:DmTips.SetToolTip($b, $Tip)
    }
    if ($Why -and $Why -ne 'Choose a disk first') { $script:DmWhyNotes += , @{ Name = $Text.TrimEnd('.'); Why = $Why; Line = $Line } }
    if ($dead) { $b.Enabled = $false; $b.ForeColor = $IanitorTheme.TextDim } else { $b.Add_Click($OnClick) }
    return $b
}

function Confirm-DmAdmin($Disk = $null) {
    # -Disk: a change to that disk. 1426A: refused while another tool is using it (and says which, since when)
    if (-not $script:DmIsAdmin) { Set-DmStatus 'You need administrator rights to change disks. (In IanitorPE you always have them.)' -Bad; return $false }
    if ($Disk) { $iu = Get-DmInUseRefusal $Disk; if ($iu) { Set-DmStatus $iu -Bad; return $false } }
    return $true
}

function Add-DmDiskActions {
    param($Disk)
    # 1513 1514: a button is greyed BEFORE the click, with its reason under the selection line: on the IanitorPE stick
    # (Take offline, Set read-only, New partition: its logs and certificates are written there; Restore table stays,
    # it is for the stick's own backups) and while another tool is using the disk. 1517: every button has an icon.
    $fd = $script:DmFinder
    if ($Disk.IsOffline) {
        $script:DmActions.Controls.Add((New-DmActionButton -Text 'Bring online' -Icon 'power' -Why (Get-DmDiskActionWhy -Disk $Disk -Action 'online' -Finder $fd) -OnClick ({
            if (-not (Confirm-DmAdmin $Disk)) { return }
            $r = Invoke-DiskAction { Set-Disk -Number $Disk.Number -IsOffline $false } ('Disk ' + $Disk.Number + ' brought online.') -Disk $Disk -Doing 'bringing this disk online'
            if ($r.Ok) { Set-DmStatus $r.Msg -Good; Update-DmModel } else { Set-DmStatus $r.Msg -Bad }
        }.GetNewClosure())))
    } else {
        $script:DmActions.Controls.Add((New-DmActionButton -Text 'Take offline' -Icon 'power' -Why (Get-DmDiskActionWhy -Disk $Disk -Action 'offline' -Finder $fd) -OnClick ({
            if (-not (Confirm-DmAdmin $Disk)) { return }
            $lines = @(('Disk ' + $Disk.Number + ' (' + $Disk.Name + ') will go offline.'), 'Its drive letters disappear, and programs using it lose access, until you bring it online again. No files are changed.')
            $sw = Get-DmStickWarning $Disk; if ($sw) { $lines += $sw }
            if (-not (Show-DmConfirm -Title 'Take disk offline' -Lines $lines)) { return }
            $r = Invoke-DiskAction { Set-Disk -Number $Disk.Number -IsOffline $true } ('Disk ' + $Disk.Number + ' taken offline.') -Disk $Disk -What 'offline'
            if ($r.Ok) { Set-DmStatus $r.Msg -Good; Update-DmModel } else { Set-DmStatus $r.Msg -Bad }
        }.GetNewClosure())))
    }
    if ($Disk.IsReadOnly) {
        $script:DmActions.Controls.Add((New-DmActionButton -Text 'Clear read-only' -Icon 'unlock' -Why (Get-DmDiskActionWhy -Disk $Disk -Action 'clearro' -Finder $fd) -OnClick ({
            if (-not (Confirm-DmAdmin $Disk)) { return }
            $r = Invoke-DiskAction { Set-Disk -Number $Disk.Number -IsReadOnly $false } ('Disk ' + $Disk.Number + ' is now writable.') -Disk $Disk -What 'readonly'
            if ($r.Ok) { Set-DmStatus $r.Msg -Good; Update-DmModel } else { Set-DmStatus $r.Msg -Bad }
        }.GetNewClosure())))
    } else {
        $script:DmActions.Controls.Add((New-DmActionButton -Text 'Set read-only' -Icon 'lock' -Why (Get-DmDiskActionWhy -Disk $Disk -Action 'readonly' -Finder $fd) -OnClick ({
            if (-not (Confirm-DmAdmin $Disk)) { return }
            $r = Invoke-DiskAction { Set-Disk -Number $Disk.Number -IsReadOnly $true } ('Disk ' + $Disk.Number + ' set read-only.') -Disk $Disk -What 'readonly'
            if ($r.Ok) { Set-DmStatus $r.Msg -Good; Update-DmModel } else { Set-DmStatus $r.Msg -Bad }
        }.GetNewClosure())))
    }
    $raw = ($Disk.Style -eq 'RAW' -or $Disk.Style -eq 'Unknown' -or -not $Disk.Style)
    if ($raw) {
        $script:DmActions.Controls.Add((New-DmActionButton -Text 'Initialise GPT' -Icon 'table' -Why (Get-DmDiskActionWhy -Disk $Disk -Action 'init' -Finder $fd) -OnClick ({
            if (-not (Confirm-DmAdmin $Disk)) { return }
            if (-not (Show-DmConfirm -Title 'Initialise disk (GPT)' -Lines (@(('Disk ' + $Disk.Number + ' (' + $Disk.Name + ', ' + (Format-IanitorDiskSize $Disk.Size) + ') will get a new, empty GPT partition table.'), 'Use this only on a new or empty disk. If the disk held partitions, you lose access to them and to all their files. If you need those files, press Cancel and use TestDisk-I first.') + @(Get-DmForeignLines $Disk) + @((Get-DmBackupLine), 'Type the disk number to confirm.')) -TypeToConfirm ([string]$Disk.Number) -OkText 'Initialise')) { return }
            $r = Invoke-DmTableChange -Action { Initialize-Disk -Number $Disk.Number -PartitionStyle GPT } -OkMsg ('Disk ' + $Disk.Number + ' initialised as GPT.') -Disk $Disk -Reason 'Disks: Initialise GPT' -What 'init'
            if ($r.Ok) { Set-DmStatus $r.Msg -Good; Update-DmModel } else { Set-DmStatus $r.Msg -Bad }
        }.GetNewClosure())))
        $script:DmActions.Controls.Add((New-DmActionButton -Text 'Initialise MBR' -Icon 'table' -Why (Get-DmDiskActionWhy -Disk $Disk -Action 'init' -Finder $fd) -OnClick ({
            if (-not (Confirm-DmAdmin $Disk)) { return }
            if (-not (Show-DmConfirm -Title 'Initialise disk (MBR)' -Lines (@(('Disk ' + $Disk.Number + ' (' + $Disk.Name + ', ' + (Format-IanitorDiskSize $Disk.Size) + ') will get a new, empty MBR partition table.'), 'Use this only on a new or empty disk. If the disk held partitions, you lose access to them and to all their files. If you need those files, press Cancel and use TestDisk-I first.') + @(Get-DmForeignLines $Disk) + @((Get-DmBackupLine), 'Type the disk number to confirm.')) -TypeToConfirm ([string]$Disk.Number) -OkText 'Initialise')) { return }
            $r = Invoke-DmTableChange -Action { Initialize-Disk -Number $Disk.Number -PartitionStyle MBR } -OkMsg ('Disk ' + $Disk.Number + ' initialised as MBR.') -Disk $Disk -Reason 'Disks: Initialise MBR' -What 'init'
            if ($r.Ok) { Set-DmStatus $r.Msg -Good; Update-DmModel } else { Set-DmStatus $r.Msg -Bad }
        }.GetNewClosure())))
    }
    $canNew = (-not $raw -and $Disk.LargestFree -gt 10MB)
    $script:DmActions.Controls.Add((New-DmActionButton -Text 'New partition' -Icon 'plus' -Disabled:(-not $canNew) -Why (Get-DmDiskActionWhy -Disk $Disk -Action 'newpart' -Finder $fd) -OnClick ({
        if (-not (Confirm-DmAdmin $Disk)) { return }
        $lines = @(('A new partition will fill the largest free space on disk ' + $Disk.Number + ' (' + (Format-IanitorDiskSize $Disk.LargestFree) + ').'), (Get-DmDiskLine $Disk), 'It is formatted as NTFS and gets the next free drive letter. If a deleted partition was in this free space, the new one overwrites parts of its files. If you need those files, press Cancel and use TestDisk-I first.')
        $sw = Get-DmStickWarning $Disk; if ($sw) { $lines += $sw }
        $lines += @((Get-DmBackupLine), 'Type the disk number to confirm.')
        if (-not (Show-DmConfirm -Title 'New partition' -Lines $lines -TypeToConfirm ([string]$Disk.Number) -OkText 'Create')) { return }
        $r = Invoke-DmTableChange -Action {
            $np = New-Partition -DiskNumber $Disk.Number -UseMaximumSize -AssignDriveLetter
            Format-Volume -Partition $np -FileSystem NTFS -Confirm:$false | Out-Null
        } -OkMsg ('New partition created on disk ' + $Disk.Number + '.') -Disk $Disk -Reason 'Disks: New partition' -What 'newpart'
        if ($r.Ok) { Set-DmStatus $r.Msg -Good; Update-DmModel } else { Set-DmStatus $r.Msg -Bad }
    }.GetNewClosure())))
    # 540A: put a saved partition table back (backups of this disk only; never the stick). 1513: greyed while another
    # tool uses the disk; on the stick it stays lit (the stick's own backups) and keeps its typed confirm.
    $script:DmActions.Controls.Add((New-DmActionButton -Text 'Restore partition table...' -Icon 'recover' -Why (Get-DmDiskActionWhy -Disk $Disk -Action 'restore' -Finder $fd) -OnClick ({ Invoke-DmRestoreTable $Disk }.GetNewClosure())))
    # The hub (the other disk tools) is its own group under this one: Add-DmHubGroup (1515 1517).
}

function Get-DmLogDir {
    # the IanitorPE stick's \ianitorpe\logs (Find-IanitorStick, 300), else X:\ - a place that exists in a bare PE
    $sl = Get-DmStickLetter
    if ($sl) { return ($sl + ':\ianitorpe\logs') }
    return ($env:SystemDrive + '\')   # 2611A: the system drive (X: in WinPE and on a LiberNT live CD)
}

function Start-DmChkdsk {
    # CHKDSK, run HIDDEN (Erlend, 1 Dec: "why do we display it at all? It is confusing to most users" -> "a"). It can run
    # for a long time (an hour or more on a big old hard disk), so this tool shows its progress and stage in plain words,
    # then the verdict and "Open the log"; "Show chkdsk's own output" shows the raw text for those who want it.
    # cmd's redirection writes chkdsk's lines straight into the log as they come, so the progress can be read live;
    # "< nul" answers any question chkdsk might ask (dismount, schedule) with nothing, so it can never hang on a prompt.
    # 1503: -Disk (for a repair): chkdsk /f is work done by a CHILD process, so the in-use note is written with the child's
    # PID (it goes with the child: a dead PID is dropped by every reader) and removed when the verdict is in.
    param([string]$Letter, [switch]$Repair, $Disk = $null)
    if ($script:DmChk) { Set-DmStatus 'A disk check is already running. Wait for it to finish.' -Bad; return $null }
    if ($script:DmFake -and -not $script:DmChkExe) { Set-DmStatus 'Test disks: nothing was checked.' -Bad; return $null }   # -FakeDisks: never a real volume
    $dir = Get-DmLogDir
    try { if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null } } catch { $dir = $env:SystemDrive + '\' }
    # 1559A: the runner is shared with Boot repair (IanitorChkdsk.ps1); -Exe is the test hook (a fake chkdsk)
    try { $run = Start-IanitorChkdsk -Letter $Letter -Repair:$Repair -LogDir $dir -Exe ([string]$script:DmChkExe) }
    catch { Set-DmStatus ('Could not start chkdsk: ' + $_.Exception.Message) -Bad; return $null }
    $proc = $run.Proc; $log = $run.Log
    $script:DmChk = [pscustomobject]@{ Proc = $proc; Log = $log; Letter = $Letter; Repair = [bool]$Repair; Start = $run.Start; Stopped = $false; Shown = -1; DiskNo = -1 }
    if ($Repair -and $Disk -and (Get-Command Set-IanitorDiskInUse -ErrorAction SilentlyContinue)) {
        try { [void](Set-IanitorDiskInUse -Tool 'disk-general' -Doing (Get-IanitorDoingText 'chkdsk') -Writes $true -Disk $Disk -ProcessId $proc.Id); $script:DmChk.DiskNo = [int]$Disk.Number } catch { }
    }
    $script:DmLastLog = $log
    if ($Repair) {
        $script:DmRunNote.Text = 'A repair cannot be stopped safely: let it finish, and do not switch the PC off. You can close this window; chkdsk goes on and still writes its log.'
    } else {
        $script:DmRunNote.Text = 'Read-only: nothing on the disk is changed. You can stop it at any time.'
    }
    $script:DmRunText.Text = 'chkdsk ' + $Letter + ': starting...'; $script:DmRunText.ForeColor = $IanitorTheme.Text
    $script:DmRunBar.Tag = 0; $script:DmRunBar.Invalidate()
    $script:DmRunStop.Visible = -not $Repair; $script:DmRunLog.Visible = $false
    $script:DmRun.Visible = $true
    Set-DmStatus ''
    $script:DmTimer.Start()
    return $log
}

# 1559A: the log reader, the progress words and the verdict are shared with Boot repair (IanitorChkdsk.ps1)
function Read-DmText([string]$Path) { return (Read-IanitorChkdskText $Path) }

function Get-DmChkdskState([string]$Text) { return (Get-IanitorChkdskState $Text) }

function Get-DmChkdskVerdict($C, [string]$Text, [int]$Code) { return (Get-IanitorChkdskVerdict $C $Text $Code) }

function Update-DmRaw([string]$Text) {
    if (-not $script:DmRaw -or -not $script:DmRaw.Visible) { return }
    $t = ($Text -replace "`r?`n", "`r`n")
    if ($script:DmRaw.TextLength -ne $t.Length) { $script:DmRaw.Text = $t; $script:DmRaw.SelectionStart = $t.Length; $script:DmRaw.ScrollToCaret() }
}

function Update-DmChkdsk {
    # the timer tick: progress while it runs, the verdict when it ends
    $c = $script:DmChk
    if (-not $c) { $script:DmTimer.Stop(); return }
    $text = Read-DmText $c.Log
    $el = (Get-Date) - $c.Start
    $els = ('{0}:{1:00}' -f [int][Math]::Floor($el.TotalMinutes), $el.Seconds)
    Update-DmRaw $text
    if (-not $c.Proc.HasExited) {
        $st = Get-DmChkdskState $text
        $mode = 'check only'; if ($c.Repair) { $mode = 'REPAIR' }
        $parts = @(('chkdsk ' + $c.Letter + ': ' + $mode))
        if ($st.Stage) { $parts += $st.Stage } else { $parts += 'starting' }
        if ($st.Pct -ge 0) { $parts += ([string]$st.Pct + '%') }
        $parts += ('running ' + $els)
        $script:DmRunText.Text = ($parts -join '  -  ')
        $script:DmRunBar.Tag = [Math]::Max(0, $st.Pct); $script:DmRunBar.Invalidate()
        Update-DmActionsLayout
        return
    }
    $script:DmTimer.Stop()
    $code = -1; try { $code = [int]$c.Proc.ExitCode } catch { }
    $text = Read-DmText $c.Log; Update-DmRaw $text
    $v = Get-DmChkdskVerdict $c $text $code
    $script:DmRunText.Text = $v.Text + '  (took ' + $els + ')'
    $script:DmRunText.ForeColor = switch ($v.Kind) { 'good' { $IanitorTheme.Good } 'bad' { $IanitorTheme.Bad } 'warn' { $IanitorTheme.Warn } default { $IanitorTheme.Text } }
    if (-not $c.Stopped) { $script:DmRunBar.Tag = 100 }; $script:DmRunBar.Invalidate()
    $script:DmRunNote.Text = 'Log: ' + $c.Log
    $script:DmRunStop.Visible = $false; $script:DmRunLog.Visible = $true
    if ($c.DiskNo -ge 0) { try { Clear-IanitorDiskInUse -Tool 'disk-general' -Number $c.DiskNo -ProcessId $c.Proc.Id } catch { } }   # 1503
    $script:DmChk = $null
    Update-DmActionsLayout
}

function Stop-DmTree([int]$Id) { Stop-IanitorProcessTree $Id }

function Stop-DmChkdsk {
    # only a read-only check can be stopped: stopping a repair halfway can leave the file system worse off
    [void](Stop-IanitorChkdsk $script:DmChk)
}

function Switch-DmRaw {
    $script:DmRaw.Visible = -not $script:DmRaw.Visible
    $script:DmRunRaw.Text = $(if ($script:DmRaw.Visible) { "Hide chkdsk's own output" } else { "Show chkdsk's own output" })
    if ($script:DmRaw.Visible) {
        $p = $script:DmLastLog; $script:DmRaw.Text = ''
        if ($p) { Update-DmRaw (Read-DmText $p) }
    }
    Update-DmActionsLayout
}

function Open-DmLog {
    # the Logs viewer at this log (69A); notepad when the viewer is not beside this tool
    $p = $script:DmLastLog
    if (-not $p -or -not (Test-Path -LiteralPath $p)) { Set-DmStatus 'The log is not there any more.' -Bad; return }
    $viewer = Join-Path $script:DmHere 'ianitor-logs.ps1'
    try {
        if (Test-Path $viewer) {
            Start-Process -FilePath (Get-IanitorPsExe) -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"' + $viewer + '"'), '-Open', ('"' + $p + '"')) | Out-Null
        # Dossier's notepad when the viewer is not beside this tool (3 Dec); Microsoft Notepad only off the PE
        } elseif (Test-Path 'X:\Program Files\Dossier\dossier.exe') { Start-Process -FilePath 'X:\Program Files\Dossier\dossier.exe' -ArgumentList @('edit', ('"' + $p + '"')) | Out-Null
        } else { Start-Process -FilePath 'notepad.exe' -ArgumentList @(('"' + $p + '"')) | Out-Null }
    } catch { Set-DmStatus ('Could not open the log: ' + $_.Exception.Message) -Bad }
}

function Add-DmPartitionActions {
    param($Disk, $Part)
    # 1513: the writing buttons are greyed (with the reason under the selection line) while another tool uses the disk;
    # Check disk only reads and stays lit. 1517: every button has an icon.
    $iw = Get-DmDiskActionWhy -Disk $Disk -Action 'partwrite' -Finder $script:DmFinder
    # CHKDSK first in the row - the first thing to try on a volume that misbehaves. Needs a drive letter and a file
    # system; never X: (the PE's own RAM disk).
    if ($Part.Letter -and $Part.FileSystem -and $Part.Letter -ne 'X') {
        $script:DmActions.Controls.Add((New-DmActionButton -Text 'Check disk' -Icon 'check' -OnClick ({
            if (-not (Confirm-DmAdmin)) { return }   # read-only: a disk in use is no reason to refuse it
            [void](Start-DmChkdsk -Letter $Part.Letter)
        }.GetNewClosure())))
        $script:DmActions.Controls.Add((New-DmActionButton -Text 'Repair disk...' -Icon 'wrench' -Why $iw -OnClick ({
            if (-not (Confirm-DmAdmin $Disk)) { return }
            $lines = @(('chkdsk will REPAIR ' + $Part.Letter + ': (chkdsk /f /x).'), 'The drive goes offline while this runs, and programs that use it lose access.', 'A repair can move damaged files into a folder named FOUND.000, and some files can be lost. This cannot be undone. If the disk is failing, first copy your important files to another disk.', ('Type "' + $Part.Letter + '" to confirm.'))
            # 2602B: LiberNT's chkdsk deletes a damaged file instead of repairing it: say so first
            if (-not $script:DmFake -and (Test-IanitorChkdskDeletesFiles)) { $lines = @((Get-IanitorChkdskDeleteWarning)) + $lines }
            if (-not (Show-DmConfirm -Title 'Repair file system' -Lines $lines -TypeToConfirm $Part.Letter -OkText 'Repair')) { return }
            $why = Test-DmStillSame -Disk $Disk -Part $Part; if ($why) { Set-DmStatus $why -Bad; return }   # 255
            [void](Start-DmChkdsk -Letter $Part.Letter -Repair -Disk $Disk)
        }.GetNewClosure())))
    }
    if ($Part.Letter) {
        $script:DmActions.Controls.Add((New-DmActionButton -Text 'Change letter' -Icon 'letter' -Why $iw -OnClick ({
            if (-not (Confirm-DmAdmin $Disk)) { return }
            $v = Show-DmInput -Title 'Change drive letter' -Prompt ('New letter for partition ' + $Part.Number + ' (one letter, D-Z):') -Default $Part.Letter
            if (-not $v) { return }
            $nl = ($v.Trim().TrimEnd(':')).ToUpper()
            if ($nl.Length -ne 1 -or $nl -notmatch '^[D-Z]$') { Set-DmStatus 'Type one letter from D to Z.' -Bad; return }
            $r = Invoke-DiskAction { Set-Partition -DiskNumber $Disk.Number -PartitionNumber $Part.Number -NewDriveLetter $nl } ('Letter changed to ' + $nl + ':') -Disk $Disk -Part $Part
            if ($r.Ok) { Set-DmStatus $r.Msg -Good; Update-DmModel } else { Set-DmStatus $r.Msg -Bad }
        }.GetNewClosure())))
        $script:DmActions.Controls.Add((New-DmActionButton -Text 'Remove letter' -Icon 'letter' -Why $iw -OnClick ({
            if (-not (Confirm-DmAdmin $Disk)) { return }
            if (-not (Show-DmConfirm -Title 'Remove drive letter' -Lines @(('Partition ' + $Part.Number + ' (' + $Part.Letter + ':) will lose its drive letter.'), 'Its files stay. Programs cannot open them until the partition has a letter again.'))) { return }
            $r = Invoke-DiskAction { Remove-PartitionAccessPath -DiskNumber $Disk.Number -PartitionNumber $Part.Number -AccessPath ($Part.Letter + ':\') } 'Drive letter removed.' -Disk $Disk -Part $Part
            if ($r.Ok) { Set-DmStatus $r.Msg -Good; Update-DmModel } else { Set-DmStatus $r.Msg -Bad }
        }.GetNewClosure())))
    } else {
        $script:DmActions.Controls.Add((New-DmActionButton -Text 'Assign letter' -Icon 'letter' -Why $iw -OnClick ({
            if (-not (Confirm-DmAdmin $Disk)) { return }
            $v = Show-DmInput -Title 'Assign drive letter' -Prompt ('Letter for partition ' + $Part.Number + ' (one letter, D-Z), or blank for next free:')
            $r = $null
            if (-not $v -or -not $v.Trim()) {
                $r = Invoke-DiskAction { Add-PartitionAccessPath -DiskNumber $Disk.Number -PartitionNumber $Part.Number -AssignDriveLetter } 'Next free drive letter assigned.' -Disk $Disk -Part $Part
            } else {
                $nl = ($v.Trim().TrimEnd(':')).ToUpper()
                if ($nl.Length -ne 1 -or $nl -notmatch '^[D-Z]$') { Set-DmStatus 'Type one letter from D to Z, or leave it empty.' -Bad; return }
                $r = Invoke-DiskAction { Set-Partition -DiskNumber $Disk.Number -PartitionNumber $Part.Number -NewDriveLetter $nl } ('Letter ' + $nl + ': assigned.') -Disk $Disk -Part $Part
            }
            if ($r.Ok) { Set-DmStatus $r.Msg -Good; Update-DmModel } else { Set-DmStatus $r.Msg -Bad }
        }.GetNewClosure())))
    }
    $script:DmActions.Controls.Add((New-DmActionButton -Text 'Format...' -Icon 'format' -Why $iw -OnClick ({
        if (-not (Confirm-DmAdmin $Disk)) { return }
        $fsIn = Show-DmInput -Title 'Format partition' -Prompt 'File system (NTFS for Windows, exFAT for USB sticks used with other devices, FAT32 for old devices):' -Default 'NTFS'
        if (-not $fsIn) { return }
        $fs = $fsIn.Trim().ToUpper()
        if ($fs -notin @('NTFS','EXFAT','FAT32')) { Set-DmStatus 'Choose NTFS, exFAT or FAT32.' -Bad; return }
        $labIn = Show-DmInput -Title 'Format partition' -Prompt 'Volume label (optional):' -Default $Part.Label
        $what = 'partition ' + $Part.Number; if ($Part.Letter) { $what = $Part.Letter + ':' }
        $confTarget = $Part.Letter; if (-not $confTarget) { $confTarget = [string]$Part.Number }
        $lines = @(('Format ' + $what + ' on disk ' + $Disk.Number + ' as ' + $fs + '.'), (Get-DmDiskLine $Disk), (Get-DmPartLine $Part), 'Every file on this partition will be erased. This cannot be undone.')
        $sw = Get-DmStickWarning $Disk $Part; if ($sw) { $lines += $sw }
        $lines += @(Get-DmForeignLines $Disk $Part)   # 534A: it holds data Windows does not name
        $lines += ('Type "' + $confTarget + '" to confirm.')
        if (-not (Show-DmConfirm -Title 'Format partition' -Lines $lines -TypeToConfirm $confTarget -OkText 'Format')) { return }
        $r = Invoke-DiskAction {
            $fsName = $fs; if ($fs -eq 'EXFAT') { $fsName = 'exFAT' }
            Format-Volume -Partition (Get-Partition -DiskNumber $Disk.Number -PartitionNumber $Part.Number) -FileSystem $fsName -NewFileSystemLabel ([string]$labIn) -Confirm:$false | Out-Null
        } ('Formatted ' + $what + ' as ' + $fs + '.') -Disk $Disk -Part $Part -What 'format'
        if ($r.Ok) { Set-DmStatus $r.Msg -Good; Update-DmModel } else { Set-DmStatus $r.Msg -Bad }
    }.GetNewClosure())))
    $script:DmActions.Controls.Add((New-DmActionButton -Text 'Resize...' -Icon 'resize' -Why $iw -OnClick ({
        if (-not (Confirm-DmAdmin $Disk)) { return }
        $cur = Format-IanitorDiskSize $Part.Size
        # Ask Windows for the limits first (Erlend, 30 Nov: how does a user DISCOVER that files block a shrink?): show
        # the smallest and largest possible size up front, and explain a too-small request instead of a raw error.
        $min = $null; $max = $null
        try { $ss = Get-PartitionSupportedSize -DiskNumber $Disk.Number -PartitionNumber $Part.Number -ErrorAction Stop; $min = [uint64]$ss.SizeMin; $max = [uint64]$ss.SizeMax } catch { }
        $range = ''
        if ($min) { $range = ' Smallest possible: ' + (Format-IanitorDiskSize $min) + ', largest: ' + (Format-IanitorDiskSize $max) + '.' }
        $v = Show-DmInput -Title 'Resize partition' -Prompt ('New size in GB for partition ' + $Part.Number + ' (now ' + $cur + ').' + $range)
        if (-not $v) { return }
        $gb = 0.0
        if (-not [double]::TryParse(($v.Trim()), [ref]$gb) -or $gb -le 0) { Set-DmStatus 'Give the new size as a number of GB.' -Bad; return }
        $bytes = [uint64]($gb * 1GB)
        if ($min -and $bytes -lt $min) {
            # 6 Dec 2026 (Erlend "a"): Partition Expert is off the stick, so no button to it; the way round is in Windows
            $lines = @(('Smallest possible size here: ' + (Format-IanitorDiskSize $min) + '. Windows system files (pagefile.sys, hiberfil.sys, restore points) block anything smaller. To go smaller, start the installed Windows. Turn off its page file, hibernation and System Restore for this drive. Then restart it and shrink the partition there.'))
            [void](Show-DmConfirm -Title 'Shrink blocked by files' -Lines $lines -OkText 'OK')
            Set-DmStatus ('Not resized: the smallest possible size is ' + (Format-IanitorDiskSize $min) + '.') -Bad
            return
        }
        $confTarget = $Part.Letter; if (-not $confTarget) { $confTarget = [string]$Part.Number }
        $lines = @(('Partition ' + $Part.Number + ' on disk ' + $Disk.Number + ' will be resized to about ' + (Format-IanitorDiskSize ([double]$bytes)) + '.'), (Get-DmDiskLine $Disk), (Get-DmPartLine $Part), 'First copy your important files to another disk. If the resize fails, files can be lost, and this tool cannot bring them back. Do not switch the PC off while this runs.')
        $sw = Get-DmStickWarning $Disk $Part; if ($sw) { $lines += $sw }
        $lines += @(Get-DmForeignLines $Disk $Part)   # 534A: it holds data Windows does not name
        $lines += @((Get-DmBackupLine), ('Type "' + $confTarget + '" to confirm.'))
        if (-not (Show-DmConfirm -Title 'Resize partition' -Lines $lines -TypeToConfirm $confTarget -OkText 'Resize')) { return }
        $r = Invoke-DmTableChange -Action { Resize-Partition -DiskNumber $Disk.Number -PartitionNumber $Part.Number -Size $bytes } -OkMsg ('Partition ' + $Part.Number + ' resized.') -Disk $Disk -Part $Part -Reason ('Disks: Resize partition ' + $Part.Number) -What 'resize'
        if ($r.Ok) { Set-DmStatus $r.Msg -Good; Update-DmModel } else { Set-DmStatus $r.Msg -Bad }
    }.GetNewClosure())))
    if ($Disk.Style -eq 'MBR' -and -not $Part.IsActive) {
        $script:DmActions.Controls.Add((New-DmActionButton -Text 'Set active' -Icon 'flag' -Why $iw -OnClick ({
            if (-not (Confirm-DmAdmin $Disk)) { return }
            if (-not (Show-DmConfirm -Title 'Set partition active' -Lines @(('Partition ' + $Part.Number + ' on disk ' + $Disk.Number + ' will be marked active.'), 'A BIOS PC starts from the active partition of the disk. If this partition has no boot files, the PC does not start. To go back, set the old partition active again.'))) { return }
            $r = Invoke-DiskAction { Set-Partition -DiskNumber $Disk.Number -PartitionNumber $Part.Number -IsActive $true } ('Partition ' + $Part.Number + ' set active.') -Disk $Disk -Part $Part
            if ($r.Ok) { Set-DmStatus $r.Msg -Good; Update-DmModel } else { Set-DmStatus $r.Msg -Bad }
        }.GetNewClosure())))
    }
    $script:DmActions.Controls.Add((New-DmActionButton -Text 'Delete...' -Icon 'delete' -Why $iw -OnClick ({
        if (-not (Confirm-DmAdmin $Disk)) { return }
        $what = 'partition ' + $Part.Number; if ($Part.Letter) { $what = $Part.Letter + ': (partition ' + $Part.Number + ')' }
        $lab = ''; if ($Part.Label) { $lab = ' "' + $Part.Label + '"' }
        $confTarget = $Part.Letter; if (-not $confTarget) { $confTarget = [string]$Part.Number }
        $lines = @(('Delete ' + $what + $lab + ' on disk ' + $Disk.Number + ' (' + (Format-IanitorDiskSize $Part.Size) + ').'), (Get-DmDiskLine $Disk), (Get-DmPartLine $Part), 'You lose the partition and every file on it, and its space becomes free. There is no sure way back. "Restore partition table" needs a saved table backup, and works only while nothing new is written to that space.')
        $sysType = ($Part.Type -match 'System|Reserved|Recovery')
        if ($Disk.IsBoot -or $Disk.IsSystem -or $Part.IsActive -or $sysType) { $lines += 'WARNING: this is a system, boot or recovery partition. If you delete it, it is possible that the PC does not start.' }
        $sw = Get-DmStickWarning $Disk $Part; if ($sw) { $lines += $sw }
        $lines += @(Get-DmForeignLines $Disk $Part)   # 534A: it holds data Windows does not name
        $lines += @((Get-DmBackupLine), ('Type "' + $confTarget + '" to confirm.'))
        if (-not (Show-DmConfirm -Title 'Delete partition' -Lines $lines -TypeToConfirm $confTarget -OkText 'Delete')) { return }
        $r = Invoke-DmTableChange -Action { Remove-Partition -DiskNumber $Disk.Number -PartitionNumber $Part.Number -Confirm:$false } -OkMsg ('Partition ' + $Part.Number + ' deleted.') -Disk $Disk -Part $Part -Reason ('Disks: Delete partition ' + $Part.Number) -What 'delete'
        if ($r.Ok) { $script:DmSelPart = $null; Set-DmStatus $r.Msg -Good; Update-DmModel } else { Set-DmStatus $r.Msg -Bad }
    }.GetNewClosure())))
}

# ---------------------------------------------------------------------------
# 307: a disk controller with no driver (Intel VMD / RST): banner, Load driver..., look again
# ---------------------------------------------------------------------------

function Get-DmStorageProblem {
    # $script:DmStorageFake: a test hook (ianitor-diskman.ps1 -TestStorageProblem draws the banner)
    if ($script:DmStorageFake) { return $script:DmStorageFake }
    if (-not (Get-Command Get-IanitorStorageProblem -ErrorAction SilentlyContinue)) { return $null }
    try { return (Get-IanitorStorageProblem) } catch { return $null }
}

function Update-DmStorageBanner {
    $b = $script:DmBanner; if (-not $b) { return }
    $p = Get-DmStorageProblem
    if (-not $p) { $b.Visible = $false; $script:DmBanOn = $false; return }
    $script:DmBanText.Text = '! ' + $p.Text
    $devs = @($p.Devices)
    $script:DmBanDev.Text = 'Controller without a driver: ' + ($devs -join ', ') + '. Load the PC maker''s storage driver (or Intel RST VMD) from another USB stick, then press Load driver.'
    $b.Visible = $true; $script:DmBanOn = $true
    Update-DmBannerLayout
}

function Update-DmBannerLayout {
    $b = $script:DmBanner; if (-not $b -or -not $script:DmBanOn) { return }   # not .Visible: it is false until the window shows
    $w = [Math]::Max(260, $b.ClientSize.Width - 36)
    $script:DmBanText.MaximumSize = New-Object System.Drawing.Size($w, 0)
    $y = 8 + (Get-DmH $script:DmBanText $w) + 4
    $script:DmBanDev.MaximumSize = New-Object System.Drawing.Size($w, 0)
    $script:DmBanDev.Location = New-Object System.Drawing.Point(16, $y); $y += (Get-DmH $script:DmBanDev $w) + 6
    $script:DmBanLoad.Location = New-Object System.Drawing.Point(14, $y)
    $script:DmBanAgain.Location = New-Object System.Drawing.Point(($script:DmBanLoad.Right + 8), $y); $y += 38
    if ($b.Height -ne $y) { $b.Height = $y }
}

function Update-DmRescan {
    # the Storage API looks again (a driver just loaded can bring disks), then the list and the banner
    try { Update-HostStorageCache -ErrorAction SilentlyContinue } catch { }
    Update-DmModel
    Update-DmStorageBanner
}

function Invoke-DmLoadDriver {
    if (-not (Get-Command Invoke-IanitorLoadDriver -ErrorAction SilentlyContinue)) { Set-DmStatus 'The driver loader (IanitorStorage.ps1) is not on this stick.' -Bad; return }
    if (-not (Confirm-DmAdmin)) { return }
    $r = Invoke-IanitorLoadDriver -Owner $script:DmOwner
    $msg = [string]$r.Text; if ($r.Log) { $msg += '  Log: ' + $r.Log }
    if ($r.Ok) {
        Update-DmRescan
        if ($script:DmBanOn) { $msg += '  The controller still reports no driver: try another driver (Intel RST VMD for this PC''s generation).' }
        else { $msg += '  The disk controller has a driver now.' }
        Set-DmStatus $msg -Good
    } else { Set-DmStatus $msg -Bad }
}

# ---------------------------------------------------------------------------
# Panel (embeddable)
# ---------------------------------------------------------------------------

function New-DiskPanel {
    # -Disk N (1425A): opened with that disk chosen (whole disk) and the others folded away behind "Change disk...".
    # -DiskKey (1501) is the key of the disk the sender meant (Get-IanitorDiskKeyArg): another disk under that number =
    # not chosen, said in red; -From = the sender's tool name ('effigi'), for the line on top.
    param($Owner, [int]$Disk = -1, [string]$DiskKey = '', [string]$From = '')
    . "$PSScriptRoot\IanitorTheme.ps1"
    . "$PSScriptRoot\IanitorCommon.ps1"

    $script:DmOwner = $Owner
    $script:DmHere = $PSScriptRoot
    $script:DmIsAdmin = Test-DmAdmin
    # 2607A2: the shared live-system test (WinPE or a LiberNT live CD); it fails closed (no answer = not live)
    $script:DmIsPe = $(if ($script:DmFake) { $true } else { $(try { [bool](Test-IanitorWinLiveSystem) } catch { $false }) })   # test disks: as in Ianitor
    $script:DmDisks = @(Get-DiskModel)
    $script:DmFinder = Get-DmFinder $script:DmDisks
    try { $script:DmSig = Get-DmDiskSignature } catch { }
    $script:DmSelDisk = $null; $script:DmSelPart = $null; $script:DmMapPanels = @{}; $script:DmFoldTo = -1
    $script:DmHand = $null; $script:DmChange = $null; $script:DmLastRead = (Get-Date)
    if ($Disk -ge 0) {
        # 1500 1501: the ONE hand-off rule: chosen only when it is the right disk and usable; folded on a refused or
        # changed one (its greyed card, the reason in red); a missing one: every disk, a red line, nothing chosen
        $script:DmHand = Resolve-IanitorHandOff -Disks $script:DmDisks -Number $Disk -DiskKey $DiskKey -From $From -Doing use -Why { param($d) if ([double]$d.Size -lt 1MB) { Get-IanitorWhy -Reason nomedia } else { '' } }
        if ($script:DmHand.Chosen) { $script:DmSelDisk = [int]$script:DmHand.Chosen.Number }
        if ($script:DmHand.Fold) { $script:DmFoldTo = [int]$Disk }
    }

    $root = New-Object System.Windows.Forms.Panel
    $root.Dock = 'Fill'; $root.BackColor = $IanitorTheme.Slate

    # Layout by docking (28 Nov used absolute Y + Bottom anchors; in the unsized panel the detail/actions/status/credit
    # landed below the visible window, so a selected disk's buttons were off-screen - VM 30 Nov). Top bar, bottom bar, the
    # list fills between.

    # --- bottom bar: selection detail, action buttons, status, credit ---
    $bottom = New-Object System.Windows.Forms.Panel
    $bottom.Dock = 'Bottom'; $bottom.Height = 172; $bottom.BackColor = $IanitorTheme.Slate

    $script:DmDetail = New-IanitorLabel -Text 'Nothing selected.' -Dim
    $script:DmDetail.MaximumSize = New-Object System.Drawing.Size(700, 0); $script:DmDetail.Location = New-Object System.Drawing.Point(22, 8)
    $bottom.Controls.Add($script:DmDetail)

    # 532B: the line that says what a partition Windows cannot read really is, with its role icon (533A), and its UUID
    $script:DmInfo = New-Object System.Windows.Forms.Panel; $script:DmInfo.BackColor = $IanitorTheme.Slate; $script:DmInfo.Visible = $false
    $script:DmInfoIcon = New-Object System.Windows.Forms.Panel; $script:DmInfoIcon.Size = New-Object System.Drawing.Size(18, 18)
    $script:DmInfoIcon.Location = New-Object System.Drawing.Point(0, 0); $script:DmInfoIcon.BackColor = $IanitorTheme.Slate
    $script:DmInfoIcon.Add_Paint({ param($s, $e) Invoke-IanitorRoleIcon -G $e.Graphics -Role ([string]$s.Tag) -X 1 -Y 1 -Size 16 -Color $IanitorTheme.Amber })
    $script:DmInfoText = New-IanitorLabel -Text ''; $script:DmInfoText.ForeColor = $IanitorTheme.Amber
    $script:DmInfoText.Location = New-Object System.Drawing.Point(24, 0)
    $script:DmInfo.Controls.Add($script:DmInfoIcon); $script:DmInfo.Controls.Add($script:DmInfoText)
    $bottom.Controls.Add($script:DmInfo)
    $script:DmUuid = New-IanitorLabel -Text '' -Dim; $script:DmUuid.Visible = $false
    $bottom.Controls.Add($script:DmUuid)

    $script:DmActions = New-Object System.Windows.Forms.FlowLayoutPanel
    $script:DmActions.Location = New-Object System.Drawing.Point(18, 34); $script:DmActions.Size = New-Object System.Drawing.Size(718, 76)
    # Anchor Right captured a negative right margin while $bottom was still unsized, so the row grew wider than the window
    # and never wrapped ("New partition" cut off at the right edge - VM 30 Nov). Size it to the bar on every resize instead,
    # so it always wraps inside the window ("always have a button").
    $script:DmActions.Anchor = 'Top,Left'; $script:DmActions.FlowDirection = 'LeftToRight'; $script:DmActions.WrapContents = $true
    $script:DmActions.BackColor = $IanitorTheme.Slate; $bottom.Controls.Add($script:DmActions)
    $script:DmBottom = $bottom
    $bottom.Add_Resize({ Update-DmActionsLayout })   # widths follow the bar; Update-DmActionsLayout sets every place

    # the chkdsk run box (hidden until a check starts; Erlend 1 Dec "a": chkdsk runs hidden, this shows its progress)
    $script:DmRun = New-Object System.Windows.Forms.Panel
    $script:DmRun.BackColor = $IanitorTheme.SlateRise; $script:DmRun.Visible = $false
    $script:DmRunText = New-IanitorLabel -Text ''; $script:DmRunText.BackColor = $IanitorTheme.SlateRise
    $script:DmRunNote = New-IanitorLabel -Text '' -Dim; $script:DmRunNote.BackColor = $IanitorTheme.SlateRise
    $script:DmRunBar = New-Object System.Windows.Forms.Panel
    $script:DmRunBar.BackColor = $IanitorTheme.SlateDark; $script:DmRunBar.Tag = 0
    $script:DmRunBar.Add_Paint({
        param($s, $e)
        $pc = 0; try { $pc = [int]$s.Tag } catch { }
        $fw = [int]([Math]::Floor($s.Width * [Math]::Min(100, [Math]::Max(0, $pc)) / 100.0))
        if ($fw -gt 0) { $br = New-Object System.Drawing.SolidBrush($IanitorTheme.Amber); $e.Graphics.FillRectangle($br, 0, 0, $fw, $s.Height); $br.Dispose() }
    })
    $script:DmRunBtns = New-Object System.Windows.Forms.FlowLayoutPanel
    $script:DmRunBtns.BackColor = $IanitorTheme.SlateRise; $script:DmRunBtns.WrapContents = $true; $script:DmRunBtns.FlowDirection = 'LeftToRight'
    $script:DmRunStop = New-IanitorButton -Text 'Stop' -Width 90 -Height 30
    $script:DmRunStop.Add_Click({ Stop-DmChkdsk })
    $script:DmRunRaw = New-IanitorButton -Text "Show chkdsk's own output" -Width 220 -Height 30
    $script:DmRunRaw.Add_Click({ Switch-DmRaw })
    $script:DmRunLog = New-IanitorButton -Text 'Open the log' -Width 130 -Height 30; $script:DmRunLog.Visible = $false
    $script:DmRunLog.Add_Click({ Open-DmLog })
    foreach ($rb in @($script:DmRunStop, $script:DmRunRaw, $script:DmRunLog)) { $rb.Margin = New-Object System.Windows.Forms.Padding(2, 2, 6, 2); $script:DmRunBtns.Controls.Add($rb) }
    foreach ($rc in @($script:DmRunText, $script:DmRunBar, $script:DmRunNote, $script:DmRunBtns)) { $script:DmRun.Controls.Add($rc) }
    $bottom.Controls.Add($script:DmRun)
    $script:DmRaw = New-Object System.Windows.Forms.TextBox
    $script:DmRaw.Multiline = $true; $script:DmRaw.ReadOnly = $true; $script:DmRaw.ScrollBars = 'Vertical'; $script:DmRaw.WordWrap = $false
    $script:DmRaw.BackColor = $IanitorTheme.SlateDark; $script:DmRaw.ForeColor = $IanitorTheme.Text; $script:DmRaw.BorderStyle = 'FixedSingle'
    $script:DmRaw.Font = New-Object System.Drawing.Font('Consolas', 9); $script:DmRaw.Visible = $false
    $bottom.Controls.Add($script:DmRaw)
    $script:DmTimer = New-Object System.Windows.Forms.Timer
    $script:DmTimer.Interval = 500
    $script:DmTimer.Add_Tick({ Update-DmChkdsk })
    # chkdsk itself carries on when the window closes (it is a separate process and still writes its log)
    # 1428A: the watch timer (the tools opened from the hub, and disks coming and going; Update-DmWatch)
    $script:DmWatchTimer = New-Object System.Windows.Forms.Timer
    $script:DmWatchTimer.Interval = 2000
    $script:DmWatchTimer.Add_Tick({ Update-DmWatch })
    if ($Owner) {
        $Owner.Add_FormClosing({ param($s, $e) if (-not (Confirm-IanitorChkdskClose $script:DmChk)) { $e.Cancel = $true } })
        $Owner.Add_FormClosed({ try { $script:DmTimer.Stop() } catch { }; try { $script:DmWatchTimer.Stop() } catch { } })
        $Owner.Add_Shown({ try { $script:DmWatchTimer.Start() } catch { } })
    }

    $script:DmStatus = New-IanitorLabel -Text '' -Dim
    $script:DmStatus.Location = New-Object System.Drawing.Point(22, 114)
    $bottom.Controls.Add($script:DmStatus)

    $credit = New-IanitorCredit -Text 'Disk Generalmajor uses the standard Windows disk functions. Actions that could lose data ask you to type the disk or drive to confirm.'
    $credit.Location = New-Object System.Drawing.Point(22, 138)
    $bottom.Controls.Add($credit); $script:DmCredit = $credit
    $root.Controls.Add($bottom)

    # --- top bar: title, hint, Refresh / Save on the right ---
    $top = New-Object System.Windows.Forms.Panel
    $top.Dock = 'Top'; $top.Height = 76; $top.BackColor = $IanitorTheme.Slate

    $header = New-IanitorHeader -Text 'Disk Generalmajor'   # 1207J (Erlend 4 Dec 2026: the heading too)
    $header.Location = New-Object System.Drawing.Point(20, 14); $top.Controls.Add($header)

    $sub = New-IanitorLabel -Text 'Click a partition, or a disk''s card (or its free space) for whole-disk actions and the other disk tools. Click it again to deselect.' -Dim
    $sub.MaximumSize = New-Object System.Drawing.Size(500, 0); $sub.Location = New-Object System.Drawing.Point(22, 46); $top.Controls.Add($sub)
    $script:DmSub = $sub
    # the intro uses the width left of the Refresh / Save buttons, and the bar grows if it wraps (VM 1 Dec: capped at 500 px)
    $top.Add_Resize({
        $sw = [Math]::Max(200, $this.ClientSize.Width - 290)
        $script:DmSub.MaximumSize = New-Object System.Drawing.Size($sw, 0)
        $th = [Math]::Max(76, 46 + (Get-DmH $script:DmSub $sw) + 10)
        if ($this.Height -ne $th) { $this.Height = $th }
    })

    $btnBar = New-Object System.Windows.Forms.FlowLayoutPanel
    $btnBar.Dock = 'Right'; $btnBar.Width = 250; $btnBar.FlowDirection = 'RightToLeft'; $btnBar.WrapContents = $false
    $btnBar.BackColor = $IanitorTheme.Slate; $btnBar.Padding = New-Object System.Windows.Forms.Padding(0, 12, 8, 0)

    $saveBtn = New-IanitorButton -Text 'Save report...' -Width 130 -Height 28
    $saveBtn.Image = New-DmHubIcon 'save'; $saveBtn.ImageAlign = 'MiddleLeft'; $saveBtn.TextImageRelation = 'ImageBeforeText'; $saveBtn.Padding = New-Object System.Windows.Forms.Padding(4, 0, 4, 0)
    $saveBtn.Add_Click({
        # A bare WinPE has no Documents/shell folders, so a SaveFileDialog that defaults there failed with "could not save
        # here" (Erlend, 30 Nov). Default to a place that exists and is writable: the IanitorPE stick (w11ppi\stick.id), else
        # X:. If the PE common dialog cannot open at all, save straight to that default path and say where. Save always works.
        $dir = Get-DmLogDir   # 300: the stick by Find-IanitorStick, else X:
        try { if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null } } catch { $dir = $env:SystemDrive + '\' }
        $default = Join-Path $dir ('ianitor-disks-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt')
        $report = Format-DiskReport -Disks $script:DmDisks
        try {
            $dlg = New-Object System.Windows.Forms.SaveFileDialog
            $dlg.Title = 'Save disk report'; $dlg.Filter = 'Text file (*.txt)|*.txt'
            $dlg.InitialDirectory = $dir; $dlg.FileName = (Split-Path $default -Leaf); $dlg.RestoreDirectory = $true
            if ($dlg.ShowDialog($script:DmOwner) -eq [System.Windows.Forms.DialogResult]::OK) {
                $report | Out-File -FilePath $dlg.FileName -Encoding UTF8
                Set-DmStatus ('Saved to ' + $dlg.FileName) -Good
            }
        } catch {
            try { $report | Out-File -FilePath $default -Encoding UTF8; Set-DmStatus ('Saved to ' + $default) -Good }
            catch { Set-DmStatus ('Could not save: ' + $_.Exception.Message) -Bad }
        }
    }.GetNewClosure()); $btnBar.Controls.Add($saveBtn)

    $refreshBtn = New-IanitorButton -Text 'Refresh' -Width 100 -Height 28
    $refreshBtn.Image = New-DmHubIcon 'recover'; $refreshBtn.ImageAlign = 'MiddleLeft'; $refreshBtn.TextImageRelation = 'ImageBeforeText'; $refreshBtn.Padding = New-Object System.Windows.Forms.Padding(4, 0, 4, 0)
    $refreshBtn.Add_Click({ Update-DmModel -Why 'Refreshed.' }.GetNewClosure()); $btnBar.Controls.Add($refreshBtn)
    $top.Controls.Add($btnBar)
    $root.Controls.Add($top)

    # --- 307: the banner when a disk controller has no driver (Intel VMD / RST); docked under the top bar ---
    $ban = New-Object System.Windows.Forms.Panel
    $ban.Dock = 'Top'; $ban.Height = 90; $ban.BackColor = $IanitorTheme.SlateRise; $ban.Visible = $false
    $ban.Padding = New-Object System.Windows.Forms.Padding(0, 0, 0, 0)
    $ban.Add_Paint({ param($s, $e) $br = New-Object System.Drawing.SolidBrush($IanitorTheme.Bad); $e.Graphics.FillRectangle($br, 0, 0, 4, $s.Height); $br.Dispose() })
    $script:DmBanText = New-IanitorLabel -Text ''; $script:DmBanText.Font = $IanitorTheme.UiFontBold; $script:DmBanText.ForeColor = $IanitorTheme.Bad
    $script:DmBanText.BackColor = $IanitorTheme.SlateRise; $script:DmBanText.Location = New-Object System.Drawing.Point(16, 8); $ban.Controls.Add($script:DmBanText)
    $script:DmBanDev = New-IanitorLabel -Text '' -Dim; $script:DmBanDev.BackColor = $IanitorTheme.SlateRise; $ban.Controls.Add($script:DmBanDev)
    $script:DmBanLoad = New-IanitorButton -Text 'Load driver...' -Width 140 -Height 30
    $script:DmBanLoad.FlatAppearance.BorderColor = $IanitorTheme.Amber
    $script:DmBanLoad.Add_Click({ Invoke-DmLoadDriver }); $ban.Controls.Add($script:DmBanLoad)
    $script:DmBanAgain = New-IanitorButton -Text 'Refresh' -Width 120 -Height 30
    $script:DmBanAgain.Add_Click({ Update-DmRescan; Set-DmStatus 'Disks and controllers read again.' }); $ban.Controls.Add($script:DmBanAgain)
    $script:DmBanner = $ban
    $ban.Add_Resize({ Update-DmBannerLayout })
    $root.Controls.Add($ban); $ban.BringToFront()   # docked under the top bar (the list is brought to the front last)

    # --- 1516: what changed at the last re-read, one line per disk with the time; under the banner, hidden until it has something to say ---
    $chg = New-Object System.Windows.Forms.Panel
    $chg.Dock = 'Top'; $chg.Height = 60; $chg.BackColor = $IanitorTheme.SlateRise; $chg.Visible = $false
    $chg.Add_Paint({ param($s, $e) $br = New-Object System.Drawing.SolidBrush($IanitorTheme.Warn); $e.Graphics.FillRectangle($br, 0, 0, 4, $s.Height); $br.Dispose() })
    $script:DmChangeBox = $chg
    $chg.Add_Resize({ if ($script:DmChange -and $this.ClientSize.Width -ne $script:DmChangeW) { Update-DmChangeBox } })
    $root.Controls.Add($chg); $chg.BringToFront()

    # --- the list fills the middle ---
    $script:DmList = New-Object System.Windows.Forms.FlowLayoutPanel
    $script:DmList.Dock = 'Fill'; $script:DmList.FlowDirection = 'TopDown'; $script:DmList.WrapContents = $false
    $script:DmList.AutoScroll = $true; $script:DmList.Padding = New-Object System.Windows.Forms.Padding(14, 4, 4, 4)
    $script:DmList.BackColor = $IanitorTheme.Slate; $root.Controls.Add($script:DmList)
    $script:DmList.Add_Resize({ Update-DmCardWidths })
    $script:DmList.BringToFront()

    Build-DmList; Update-DmSelection
    Update-DmStorageBanner
    if (-not $script:DmIsAdmin) { Set-DmStatus 'You can look at the disks, but not change them: this window has no administrator rights.' }
    return $root
}

# End of IanitorDisks.ps1 library.
