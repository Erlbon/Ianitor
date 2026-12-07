<#
  Test-Probe.ps1 - host tests for owntools\IanitorProbe.ps1 (the read-only file-system probe, 530B-535B).

    powershell -NoProfile -ExecutionPolicy Bypass -File tests\probe\Test-Probe.ps1 [-Keep]

  Builds one small made-up disk image per signature in a fresh folder under the system temp folder
  ([IO.Path]::GetTempPath(), never a fixed path), probes it and checks name, label, UUID and role. Also the partition
  type table, the shared wording, and partitions that start off a 4 KiB boundary (old MBR disks start at sector 63).
  Deletes its folder afterwards unless -Keep. Prints OK/FAIL per case; exit code = number of failures. ASCII only.
#>
param([switch]$Keep, [string]$RenderDir)   # -RenderDir: keep the rendered screenshots there (default: the temp folder)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repo 'owntools\IanitorProbe.ps1')

$fails = 0
function Check([string]$Name, [bool]$Ok, [string]$Got = '') {
    if ($Ok) { Write-Host ('OK   ' + $Name) } else { Write-Host ('FAIL ' + $Name + '  got: ' + $Got); $script:fails++ }
}

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('ianitor-probe-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $tmp | Out-Null

# --- image helpers ---
function Put-Ascii([byte[]]$B, [int]$O, [string]$S) { $x = [System.Text.Encoding]::ASCII.GetBytes($S); [Array]::Copy($x, 0, $B, $O, $x.Length) }
function Put-Raw([byte[]]$B, [int]$O, [byte[]]$X) { [Array]::Copy($X, 0, $B, $O, $X.Length) }
function Put-U16([byte[]]$B, [int]$O, $V) { Put-Raw $B $O ([BitConverter]::GetBytes([uint16]$V)) }
function Put-U32([byte[]]$B, [int]$O, $V) { Put-Raw $B $O ([BitConverter]::GetBytes([uint32]$V)) }
function Put-U64([byte[]]$B, [int]$O, $V) { Put-Raw $B $O ([BitConverter]::GetBytes([uint64]$V)) }
function Put-U32BE([byte[]]$B, [int]$O, $V) { $x = [BitConverter]::GetBytes([uint32]$V); [Array]::Reverse($x); Put-Raw $B $O $x }
function Put-U64BE([byte[]]$B, [int]$O, $V) { $x = [BitConverter]::GetBytes([uint64]$V); [Array]::Reverse($x); Put-Raw $B $O $x }
function Hx([string]$H) { $b = New-Object byte[] ($H.Length / 2); for ($i = 0; $i -lt $b.Length; $i++) { $b[$i] = [Convert]::ToByte($H.Substring($i * 2, 2), 16) }; return ,$b }
$uuidBytes = Hx '0102030405060708090a0b0c0d0e0f10'
$uuidText = '01020304-0506-0708-090a-0b0c0d0e0f10'

function Save-Img([string]$Name, [byte[]]$B) { $p = Join-Path $tmp ($Name + '.img'); [System.IO.File]::WriteAllBytes($p, $B); return $p }

function Get-Id([string]$Path, [long]$Offset = 0, [long]$Size = -1) {
    $src = Open-IanitorProbeSource -Path $Path
    if (-not $src) { return 'OPEN FAILED' }
    try {
        if ($Size -lt 0) { $Size = [long]$src.Size - $Offset }
        return (Get-IanitorFsId -Source $src -Offset $Offset -Size ([uint64]$Size))
    } finally { Close-IanitorProbeSource $src }
}

function Expect([string]$Case, $Id, [string]$Name, $Label = $null, $Uuid = $null, $Role = $null, $Pool = $null) {
    if (-not $Id -or $Id -is [string]) { Check ($Case + ': found') $false ([string]$Id); return }
    Check ($Case + ': name ' + $Name) ($Id.Name -eq $Name) $Id.Name
    if ($null -ne $Label) { Check ($Case + ': label "' + $Label + '"') ($Id.Label -eq $Label) $Id.Label }
    if ($null -ne $Uuid) { Check ($Case + ': uuid ' + $Uuid) ($Id.Uuid -eq $Uuid) $Id.Uuid }
    if ($null -ne $Role) { Check ($Case + ': role ' + $Role) ($Id.Role -eq $Role) $Id.Role }
    if ($null -ne $Pool) { Check ($Case + ': pool ' + $Pool) ($Id.Pool -eq $Pool) $Id.Pool }
}

$MB = 1048576

# --- ext2/3/4 ---
foreach ($c in @(@('ext2', 0, 0), @('ext3', 4, 0), @('ext4', 4, 0x40))) {
    $b = New-Object byte[] $MB
    Put-U16 $b (1024 + 56) 0xEF53; Put-U32 $b (1024 + 92) $c[1]; Put-U32 $b (1024 + 96) $c[2]
    Put-Raw $b (1024 + 104) $uuidBytes; Put-Ascii $b (1024 + 120) 'home'
    Expect $c[0] (Get-Id (Save-Img $c[0] $b)) $c[0] 'home' $uuidText 'fs'
}
$b = New-Object byte[] $MB; Put-U16 $b (1024 + 56) 0xEF53; Put-U32 $b (1024 + 96) 0x8
Expect 'ext journal' (Get-Id (Save-Img 'extjournal' $b)) 'ext journal' $null $null 'member'

# --- XFS ---
$b = New-Object byte[] $MB; Put-Ascii $b 0 'XFSB'; Put-Raw $b 32 $uuidBytes; Put-Ascii $b 108 'data'
Expect 'XFS' (Get-Id (Save-Img 'xfs' $b)) 'XFS' 'data' $uuidText 'fs'

# --- Btrfs ---
$b = New-Object byte[] $MB; Put-Ascii $b (65536 + 64) '_BHRfS_M'; Put-Raw $b (65536 + 32) $uuidBytes; Put-Ascii $b (65536 + 299) 'pool1'
Expect 'Btrfs' (Get-Id (Save-Img 'btrfs' $b)) 'Btrfs' 'pool1' $uuidText 'fs'

# --- ZFS: a label with its name/value list and one uberblock; once at the start (L0), once only at the end (L2) ---
function Add-ZfsLabel([byte[]]$B, [int]$Lo, [string]$Pool, [uint64]$Guid, [switch]$BigEndianUb) {
    $o = $Lo + 16384
    $B[$o] = 1; $B[$o + 1] = 1; $o += 4
    Put-U32BE $B $o 0; Put-U32BE $B ($o + 4) 1; $o += 8
    # pair "version" uint64 5000
    $pairs = @(@('version', 8, [uint64]5000), @('name', 9, $Pool), @('state', 8, [uint64]0), @('pool_guid', 8, $Guid))
    foreach ($pr in $pairs) {
        $start = $o
        $o += 8
        $nb = [System.Text.Encoding]::ASCII.GetBytes($pr[0])
        Put-U32BE $B $o $nb.Length; $o += 4; Put-Raw $B $o $nb; $o += (($nb.Length + 3) -band (-bnot 3))
        Put-U32BE $B $o $pr[1]; Put-U32BE $B ($o + 4) 1; $o += 8
        if ($pr[1] -eq 9) {
            $sb = [System.Text.Encoding]::ASCII.GetBytes($pr[2]); Put-U32BE $B $o $sb.Length; $o += 4; Put-Raw $B $o $sb; $o += (($sb.Length + 3) -band (-bnot 3))
        } else { Put-U64BE $B $o $pr[2]; $o += 8 }
        Put-U32BE $B $start ($o - $start); Put-U32BE $B ($start + 4) ($o - $start)
    }
    Put-U32BE $B $o 0; Put-U32BE $B ($o + 4) 0
    if ($BigEndianUb) { Put-U64BE $B ($Lo + 131072 + 3072) ([uint64]0x00bab10c) } else { Put-U64 $B ($Lo + 131072 + 3072) ([uint64]0x00bab10c) }
}
$b = New-Object byte[] (2 * $MB); Add-ZfsLabel $b 0 'tank' ([uint64]::Parse('12345678901234567890'))
Expect 'ZFS L0' (Get-Id (Save-Img 'zfs' $b)) 'ZFS' 'tank' '12345678901234567890' 'member' 'tank'
$b = New-Object byte[] (2 * $MB); Add-ZfsLabel $b ((2 * $MB) - 524288) 'backup' ([uint64]42) -BigEndianUb
Expect 'ZFS L2 only, big-endian uberblock' (Get-Id (Save-Img 'zfs-end' $b)) 'ZFS' 'backup' '42' 'member' 'backup'

# --- UFS ---
$b = New-Object byte[] $MB; Put-U32 $b (65536 + 1372) 0x19540119; Put-Ascii $b (65536 + 680) 'rootfs'; Put-U32 $b (65536 + 144) 0x11111111; Put-U32 $b (65536 + 148) 0x22222222
Expect 'UFS2' (Get-Id (Save-Img 'ufs2' $b)) 'UFS2' 'rootfs' '1111111122222222' 'fs'
$b = New-Object byte[] $MB; Put-U32BE $b (8192 + 1372) 0x00011954
Expect 'UFS1 big-endian' (Get-Id (Save-Img 'ufs1' $b)) 'UFS1' $null $null 'fs'

# --- LUKS ---
$luksUuid = 'c0ffee00-1111-2222-3333-444455556666'
$b = New-Object byte[] $MB; Put-Raw $b 0 ([byte[]]@(0x4C, 0x55, 0x4B, 0x53, 0xBA, 0xBE, 0, 1)); Put-Ascii $b 168 $luksUuid
Expect 'LUKS1' (Get-Id (Save-Img 'luks1' $b)) 'LUKS1' '' $luksUuid 'crypt'
$b = New-Object byte[] $MB; Put-Raw $b 0 ([byte[]]@(0x4C, 0x55, 0x4B, 0x53, 0xBA, 0xBE, 0, 2)); Put-Ascii $b 24 'secret'; Put-Ascii $b 168 $luksUuid
Expect 'LUKS2' (Get-Id (Save-Img 'luks2' $b)) 'LUKS2' 'secret' $luksUuid 'crypt'

# --- swap ---
$b = New-Object byte[] $MB; Put-Ascii $b (4096 - 10) 'SWAPSPACE2'; Put-U32 $b 1024 1; Put-Raw $b 1036 $uuidBytes; Put-Ascii $b 1052 'swap1'
Expect 'swap 4K' (Get-Id (Save-Img 'swap' $b)) 'Linux swap' 'swap1' $uuidText 'swap'
$b = New-Object byte[] $MB; Put-Ascii $b (65536 - 9) 'S1SUSPEND'
$id = Get-Id (Save-Img 'swap-hib' $b); Expect 'swap 64K hibernated' $id 'Linux swap' $null $null 'swap'
if ($id -and $id -isnot [string]) { Check 'swap hibernated note' ($id.Note -eq 'hibernated') $id.Note }

# --- LVM2 ---
$pv = 'AbCdEf0123456789GhIjKl0123456789'
$b = New-Object byte[] $MB; Put-Ascii $b 512 'LABELONE'; Put-U64 $b 520 1; Put-U32 $b 532 32; Put-Ascii $b 536 'LVM2 001'; Put-Ascii $b (512 + 32) $pv
Expect 'LVM2' (Get-Id (Save-Img 'lvm' $b)) 'LVM2' $null 'AbCdEf-0123-4567-89Gh-IjKl-0123-456789' 'member'

# --- Linux RAID: 1.2 at 4 KiB, 0.90 at the end, 1.0 at the end with an ext4 at the start (RAID 1) ---
$md = Hx 'fc4e2ba9'
$b = New-Object byte[] $MB; Put-Raw $b 4096 $md; Put-U32 $b 4100 1; Put-Raw $b (4096 + 16) $uuidBytes; Put-Ascii $b (4096 + 32) 'host:0'
Expect 'md 1.2' (Get-Id (Save-Img 'md12' $b)) 'Linux RAID' 'host:0' $uuidText 'member' 'host:0'
$b = New-Object byte[] $MB; $o = $MB - 65536; Put-Raw $b $o $md; Put-U32 $b ($o + 4) 0; Put-U32 $b ($o + 20) 0xA; Put-U32 $b ($o + 52) 0xB; Put-U32 $b ($o + 56) 0xC; Put-U32 $b ($o + 60) 0xD
Expect 'md 0.90 at the end' (Get-Id (Save-Img 'md090' $b)) 'Linux RAID' $null '0000000a:0000000b:0000000c:0000000d' 'member'
$b = New-Object byte[] $MB; $o = $MB - 8192; Put-Raw $b $o $md; Put-U32 $b ($o + 4) 1; Put-Ascii $b ($o + 32) 'mirror'
Put-U16 $b (1024 + 56) 0xEF53; Put-U32 $b (1024 + 96) 0x40
Expect 'md 1.0 wins over the ext4 inside it' (Get-Id (Save-Img 'md10' $b)) 'Linux RAID' 'mirror' $null 'member'

# --- Apple ---
$b = New-Object byte[] $MB; Put-Ascii $b 32 'NXSB'; Put-Raw $b 72 $uuidBytes
Expect 'APFS' (Get-Id (Save-Img 'apfs' $b)) 'APFS' $null $uuidText 'fs'
$b = New-Object byte[] $MB; Put-Ascii $b 1024 'H+'; $b[1027] = 4
Expect 'HFS+' (Get-Id (Save-Img 'hfsplus' $b)) 'HFS+' $null $null 'fs'

# --- Windows boot sectors (for the ones Windows did not open) ---
$b = New-Object byte[] $MB; Put-Ascii $b 3 'NTFS    '; Put-U64 $b 0x48 ([uint64]::Parse('1311768467294899695')); $b[510] = 0x55; $b[511] = 0xAA
$id = Get-Id (Save-Img 'ntfs' $b); Expect 'NTFS' $id 'NTFS' $null '1234567890ABCDEF' 'fs'
if ($id -and $id -isnot [string]) { Check 'NTFS IsNtfs' ($id.IsNtfs -eq $true) ([string]$id.IsNtfs) }
$b = New-Object byte[] $MB; Put-Ascii $b 82 'FAT32   '; Put-U32 $b 67 0x2BCD1234; Put-Ascii $b 71 'EFI        '; $b[510] = 0x55; $b[511] = 0xAA
Expect 'FAT32' (Get-Id (Save-Img 'fat32' $b)) 'FAT32' 'EFI' '2BCD-1234' 'fs'
$b = New-Object byte[] $MB; Put-Ascii $b 54 'FAT16   '; Put-U32 $b 39 0x00C0FFEE; Put-Ascii $b 43 'NO NAME    '; $b[510] = 0x55; $b[511] = 0xAA
Expect 'FAT16 NO NAME = no label' (Get-Id (Save-Img 'fat16' $b)) 'FAT16' '' '00C0-FFEE' 'fs'
$b = New-Object byte[] $MB; Put-Ascii $b 3 'EXFAT   '; Put-U32 $b 100 0x1A2B3C4D
Expect 'exFAT' (Get-Id (Save-Img 'exfat' $b)) 'exFAT' $null '1A2B-3C4D' 'fs'
$b = New-Object byte[] $MB; Put-Ascii $b 3 '-FVE-FS-'
Expect 'BitLocker' (Get-Id (Save-Img 'bitlocker' $b)) 'BitLocker' $null $null 'crypt'
$b = New-Object byte[] $MB; Put-Ascii $b 3 'ReFS'
Expect 'ReFS' (Get-Id (Save-Img 'refs' $b)) 'ReFS' $null $null 'fs'

# --- the rarer ones (530B) ---
$b = New-Object byte[] $MB; Put-U32 $b 1024 ([Convert]::ToUInt32('F2F52010', 16)); Put-Raw $b (1024 + 108) $uuidBytes; Put-Raw $b (1024 + 124) ([System.Text.Encoding]::Unicode.GetBytes('android'))
Expect 'F2FS' (Get-Id (Save-Img 'f2fs' $b)) 'F2FS' 'android' $uuidText 'fs'
$b = New-Object byte[] $MB; Put-Ascii $b 32768 'JFS1'
Expect 'JFS' (Get-Id (Save-Img 'jfs' $b)) 'JFS' $null $null 'fs'
$b = New-Object byte[] $MB; Put-Ascii $b (65536 + 52) 'ReIsEr2Fs'; Put-Raw $b (65536 + 84) $uuidBytes; Put-Ascii $b (65536 + 100) 'old'
Expect 'ReiserFS' (Get-Id (Save-Img 'reiser' $b)) 'ReiserFS' 'old' $uuidText 'fs'
$b = New-Object byte[] $MB; Put-Raw $b (4096 + 24) (Hx 'c68573f64e1a45ca8265f57f48ba6d81'); Put-Raw $b (4096 + 40) $uuidBytes; Put-Ascii $b (4096 + 72) 'cache0'
Expect 'bcache' (Get-Id (Save-Img 'bcache' $b)) 'bcache' 'cache0' $uuidText 'member'
$b = New-Object byte[] $MB; $b[32768] = 1; Put-Ascii $b 32769 'CD001'; Put-Ascii $b (32768 + 40) 'UBUNTU 24.04                    '
Expect 'ISO 9660' (Get-Id (Save-Img 'iso' $b)) 'ISO 9660' 'UBUNTU 24.04' $null 'fs'
$b = New-Object byte[] $MB; $b[32768] = 1; Put-Ascii $b 32769 'CD001'; Put-Ascii $b (32768 + 2048 + 1) 'BEA01'; Put-Ascii $b (32768 + 4096 + 1) 'NSR02'
Expect 'UDF (beats its ISO bridge)' (Get-Id (Save-Img 'udf' $b)) 'UDF' $null $null 'fs'
$b = New-Object byte[] $MB; Put-Ascii $b 0 'hsqs'
Expect 'squashfs' (Get-Id (Save-Img 'squashfs' $b)) 'squashfs' $null $null 'fs'
$b = New-Object byte[] $MB; Put-Ascii $b ($MB - 512) 'GEOM::ELI'
Expect 'GELI' (Get-Id (Save-Img 'geli' $b)) 'GELI' $null $null 'crypt'
$b = New-Object byte[] (3 * $MB); Put-U32 $b (2 * $MB) 0x2FABF15E
Expect 'VMFS' (Get-Id (Save-Img 'vmfs' $b)) 'VMFS' $null $null 'fs'

# --- nothing, and edge cases ---
$b = New-Object byte[] $MB
Check 'zeros = nothing found' ($null -eq (Get-Id (Save-Img 'zero' $b))) 'something'
Check 'a partition under 4 KiB is not probed' ($null -eq (Get-Id (Save-Img 'zero2' $b) 0 2048)) 'something'
# a partition at sector 63 (32256, not on a 4 KiB boundary) and one at 1 MiB, in one "disk" image
$b = New-Object byte[] (4 * $MB)
Put-Ascii $b 32256 'XFSB'; Put-Ascii $b (32256 + 108) 'oldmbr'
Put-U16 $b ($MB + 1024 + 56) 0xEF53; Put-U32 $b ($MB + 1024 + 96) 0x40; Put-Ascii $b ($MB + 1024 + 120) 'second'
$disk = Save-Img 'disk' $b
Expect 'partition at sector 63' (Get-Id $disk 32256 ($MB - 32256)) 'XFS' 'oldmbr'
Expect 'partition at 1 MiB' (Get-Id $disk $MB (2 * $MB)) 'ext4' 'second'
# a probe never reads past its partition: an ext4 superblock just outside the partition is not seen
Check 'stays inside the partition' ($null -eq (Get-Id $disk 0 1024)) 'found'
Check 'open a missing file = $null' ($null -eq (Open-IanitorProbeSource -Path (Join-Path $tmp 'missing.img'))) 'opened'
# the handle is read-only: writing through it must fail
$src = Open-IanitorProbeSource -Path $disk
$wrote = $true; try { $src.Stream.WriteByte(1) } catch { $wrote = $false }
Close-IanitorProbeSource $src
Check 'the probe handle cannot write' (-not $wrote) 'it wrote'
Check 'the image is unchanged' (([System.IO.File]::ReadAllBytes($disk))[0] -eq 0) 'changed'

# --- partition types ---
$t = Get-IanitorTypeId -GptType '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'
Check 'GPT EFI = system' ($t -and $t.Role -eq 'system' -and $t.Name -eq 'EFI system') ([string]$t.Name)
$t = Get-IanitorTypeId -GptType '{0fc63daf-8483-4772-8e79-3d69d8477de4}'
Check 'GPT Linux file system' ($t -and $t.Family -eq 'Linux' -and $t.Source -eq 'partition type') ([string]$t.Name)
$t = Get-IanitorTypeId -GptType '{516e7cba-6ecf-11d6-8ff8-00022d09712b}'
Check 'GPT FreeBSD ZFS = member, FreeBSD/TrueNAS' ($t -and $t.Role -eq 'member' -and $t.Display -eq 'ZFS (FreeBSD/TrueNAS)') ([string]$t.Display)
$t = Get-IanitorTypeId -MbrType 131
Check 'MBR 0x83 = Linux' ($t -and $t.Name -eq 'Linux file system') ([string]$t.Name)
Check 'GPT basic data = no type id' ($null -eq (Get-IanitorTypeId -GptType '{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}')) 'an id'
Check 'MBR 0x07 = no type id' ($null -eq (Get-IanitorTypeId -MbrType 7)) 'an id'
$src = Open-IanitorProbeSource -Path (Join-Path $tmp 'fat32.img')
$r = Resolve-IanitorPartitionId -Source $src -Offset 0 -Size $MB -GptType '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'
Check 'ESP with FAT32 stays the EFI system partition' ($r.Name -eq 'EFI system' -and $r.Note -eq 'FAT32' -and $r.Uuid -eq '2BCD-1234') ($r.Name + '/' + $r.Note)
$r = Resolve-IanitorPartitionId -Source $src -Offset 0 -Size $MB -GptType '{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}'
Check 'basic data with FAT32 = FAT32' ($r.Name -eq 'FAT32') $r.Name
Close-IanitorProbeSource $src
$r = Resolve-IanitorPartitionId -Source $null -Offset 0 -Size $MB -GptType '{0657fd6d-a4ab-43c4-84e5-0933c84b4f4f}'
Check 'not readable (no source): the type still names it' ($r -and $r.Name -eq 'Linux swap') ([string]$r.Name)

# --- the shared wording (532B, 534A) ---
$src = Open-IanitorProbeSource -Path (Join-Path $tmp 'ext4.img'); $ext = Get-IanitorFsId -Source $src -Offset 0 -Size $MB; Close-IanitorProbeSource $src
$src = Open-IanitorProbeSource -Path (Join-Path $tmp 'zfs.img'); $zfs = Get-IanitorFsId -Source $src -Offset 0 -Size (2 * $MB); Close-IanitorProbeSource $src
$src = Open-IanitorProbeSource -Path (Join-Path $tmp 'swap.img'); $swp = Get-IanitorFsId -Source $src -Offset 0 -Size $MB; Close-IanitorProbeSource $src
$src = Open-IanitorProbeSource -Path (Join-Path $tmp 'bitlocker.img'); $bl = Get-IanitorFsId -Source $src -Offset 0 -Size $MB; Close-IanitorProbeSource $src
$l = Get-IanitorIdInfoLine $ext
Check 'ext4 info line' ($l -eq 'A Linux file system (ext4, "home") - Windows cannot read it, but it holds data. To read it: start SystemRescue from the stick''s boot menu.') $l
Check 'ext4 display' ($ext.Display -eq 'ext4 (Linux)') $ext.Display
Check 'ext4 short' ((Get-IanitorIdShort $ext) -eq 'home (ext4)') (Get-IanitorIdShort $ext)
$w = Get-IanitorIdWarnLines $ext
Check 'ext4 warning' ($w.Count -eq 2 -and $w[0] -like 'WARNING: this holds a Linux file system (ext4, "home"). Windows cannot read it, but it is NOT empty*' -and $w[1] -eq 'To look first: start SystemRescue from the stick''s boot menu.') ($w -join ' | ')
$w = Get-IanitorIdWarnLines $zfs
Check 'ZFS warning names the pool and GhostBSD' ($w[0] -like '*member of ZFS pool "tank"*break the whole set*' -and $w[1] -like '*GhostBSD*') ($w -join ' | ')
Check 'ZFS display' ($zfs.Display -eq 'ZFS (FreeBSD/TrueNAS)') $zfs.Display
$l = Get-IanitorIdInfoLine $swp
Check 'swap info line' ($l -like 'Linux swap: it holds no files*') $l
$l = Get-IanitorIdInfoLine $bl
Check 'BitLocker info line' ($l -like 'A BitLocker-locked volume - it holds data. To read it: unlock it*') $l
Check 'foreign: ext4 with no Windows file system' (Test-IanitorIdForeign -Id $ext) 'false'
Check 'not foreign: Windows opened it' (-not (Test-IanitorIdForeign -Id $ext -WindowsFs 'NTFS')) 'true'
Check 'not foreign: EFI system' (-not (Test-IanitorIdForeign -Id (Get-IanitorTypeId -GptType 'C12A7328-F81F-11D2-BA4B-00A0C93EC93B'))) 'true'

# --- the whole library is ASCII and parses ---
$t = [IO.File]::ReadAllText((Join-Path $repo 'owntools\IanitorProbe.ps1')); $e = $null
[void][System.Management.Automation.Language.Parser]::ParseInput($t, [ref]$null, [ref]$e)
Check 'IanitorProbe.ps1 parses' ($e.Count -eq 0) ([string]$e.Count)
Check 'IanitorProbe.ps1 is ASCII' (-not ($t -match '[^\x00-\x7F]')) 'non-ASCII'

# --- Disks with test disks (ianitor-diskman.ps1 -FakeDisks): the report, the window, the confirms ---
$GB = 1073741824
$fake = @(
    [ordered]@{ Number = 0; Name = 'Samsung SSD 870 (test)'; Size = 500 * $GB; Style = 'GPT'; BusType = 'SATA'; LargestFree = 0; Partitions = @(
        [ordered]@{ Number = 1; Offset = $MB; Size = 260 * $MB; GptType = '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'; Type = 'System'; FileSystem = 'FAT32'; Image = 'fat32.img' },
        [ordered]@{ Number = 2; Offset = 261 * $MB; Size = 200 * $GB; GptType = '{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}'; Type = 'Basic'; FileSystem = 'NTFS'; Label = 'Windows'; Letter = 'C'; Image = 'ntfs.img' },
        [ordered]@{ Number = 3; Offset = 261 * $MB + 200 * $GB; Size = 280 * $GB; GptType = '{0fc63daf-8483-4772-8e79-3d69d8477de4}'; Type = 'Unknown'; Image = 'ext4.img' },
        [ordered]@{ Number = 4; Offset = 481 * $GB; Size = 19 * $GB; GptType = '{0657fd6d-a4ab-43c4-84e5-0933c84b4f4f}'; Type = 'Unknown'; Image = 'swap.img' }) },
    [ordered]@{ Number = 1; Name = 'WDC WD40EFRX (test)'; Size = 4000 * $GB; Style = 'RAW'; BusType = 'SATA'; LargestFree = 4000 * $GB; Image = 'zfs.img'; Partitions = @() },
    [ordered]@{ Number = 2; Name = 'USB stick (test)'; Size = 32 * $GB; Style = 'MBR'; BusType = 'USB'; LargestFree = 0; Partitions = @(
        [ordered]@{ Number = 1; Offset = $MB; Size = 31 * $GB; MbrType = 131; Type = 'Unknown'; Image = 'luks2.img' }) }
)
$json = Join-Path $tmp 'fake-disks.json'
($fake | ConvertTo-Json -Depth 6) | Out-File -FilePath $json -Encoding ASCII
$dm = Join-Path $repo 'owntools\ianitor-diskman.ps1'
$rep = Join-Path $tmp 'report.txt'
$null = & (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -NoProfile -ExecutionPolicy Bypass -File $dm -FakeDisks $json -Save $rep
$rt = ''; if (Test-Path -LiteralPath $rep) { $rt = [IO.File]::ReadAllText($rep) }
Check 'report: ext4 named, with its label' ($rt -match 'Part 3 .* ext4 \(Linux\) "home"') ''
Check 'report: what to boot' ($rt -match 'SystemRescue') ''
Check 'report: whole-disk ZFS pool' ($rt -match 'whole disk: A member of ZFS pool "tank"') ''
Check 'report: LUKS2 on the MBR stick' ($rt -match 'LUKS2 \(Linux\) "secret"') ''
Check 'report: NTFS stays NTFS, no warning line' ($rt -match 'Part 2  C:  200\.0 GB  NTFS "Windows"' -and $rt -notmatch 'NTFS file system that Windows did not open') ''
Check 'report: EFI not called foreign' ($rt -notmatch 'FAT32 file system that Windows did not open') ''
Check 'report: swap' ($rt -match 'Linux swap: it holds no files') ''
$pngDir = $tmp; if ($RenderDir) { $pngDir = (New-Item -ItemType Directory -Force -Path $RenderDir).FullName }
foreach ($r in @(@('disks-ext4.png', '0:3', 'confirm-delete-ext4.png', 'Delete...'), @('disks-zfs.png', '1:0', 'confirm-init-zfs.png', 'Initialise GPT'), @('disks-luks.png', '2:1', 'confirm-format-luks.png', 'Format...'))) {
    $png = Join-Path $pngDir $r[0]; $cpng = Join-Path $pngDir $r[2]
    foreach ($f in @($png, $cpng)) { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force } }
    $args2 = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $dm, '-FakeDisks', $json, '-RenderPng', $png, '-Select', $r[1], '-RenderConfirm', $cpng, '-Click', $r[3])
    $null = & (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) @args2
    Check ('render ' + $r[0]) ((Test-Path -LiteralPath $png) -and (Get-Item -LiteralPath $png).Length -gt 5000) ''
    Check ('render ' + $r[2] + ' (the ' + $r[3] + ' confirm)') ((Test-Path -LiteralPath $cpng) -and (Get-Item -LiteralPath $cpng).Length -gt 3000) ''
}

# --- Viper (535B): its test disk's TARGET FILE is probed at the partitions' offsets; the confirm shows the rows ---
$b = New-Object byte[] (4 * $MB)
Put-U16 $b ($MB + 1024 + 56) 0xEF53; Put-U32 $b ($MB + 1024 + 96) 0x40; Put-Ascii $b ($MB + 1024 + 120) 'home'
Put-Raw $b (2 * $MB) ([byte[]]@(0x4C, 0x55, 0x4B, 0x53, 0xBA, 0xBE, 0, 2)); Put-Ascii $b (2 * $MB + 24) 'vault'
[System.IO.File]::WriteAllBytes((Join-Path $tmp 'fg-target.bin'), $b)
$fg = @([ordered]@{ Number = 3; Model = 'Crucial MX500 (test)'; Serial = 'TEST2233ABCDEF'; Size = 4 * $MB; Bus = 'SATA'; Media = 'SSD'; Style = 'GPT'
    Target = 'fg-target.bin'; Methods = @('random'); Partitions = @(
        [ordered]@{ Number = 1; Letter = ''; Offset = $MB; Size = $MB; Type = 'Unknown'; FileSystem = ''; Label = ''; GptType = '{0fc63daf-8483-4772-8e79-3d69d8477de4}' },
        [ordered]@{ Number = 2; Letter = ''; Offset = 2 * $MB; Size = 2 * $MB; Type = 'Unknown'; FileSystem = ''; Label = '' }) })
$fgJson = Join-Path $tmp 'fg-disks.json'
(ConvertTo-Json -InputObject $fg -Depth 6) | Out-File -FilePath $fgJson -Encoding ASCII
$fgPs = Join-Path $repo 'footgun\ianitor-footgun.ps1'
foreach ($st in @('list', 'confirm')) {
    $png = Join-Path $pngDir ('footgun-' + $st + '.png'); if (Test-Path -LiteralPath $png) { Remove-Item -LiteralPath $png -Force }
    $null = & (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -NoProfile -ExecutionPolicy Bypass -File $fgPs -FakeDisks $fgJson -RenderPng $png -RenderState $st -RenderDisk 3
    Check ('Viper render ' + $st) ((Test-Path -LiteralPath $png) -and (Get-Item -LiteralPath $png).Length -gt 5000) ''
}
. (Join-Path $repo 'owntools\IanitorTheme.ps1'); . (Join-Path $repo 'footgun\IanitorWipe.ps1')
$fd = @(Get-FgFakeDisks -Path $fgJson)[0]
Check 'Viper: partition 1 = ext4 (Linux), foreign' ((Get-FgPartName $fd.Partitions[0]) -eq 'ext4 (Linux)' -and $fd.Partitions[0].Foreign) (Get-FgPartName $fd.Partitions[0])
Check 'Viper: partition 2 = LUKS2 (Linux)' ((Get-FgPartName $fd.Partitions[1]) -eq 'LUKS2 (Linux)') (Get-FgPartName $fd.Partitions[1])
$fl = @(Get-FgForeignLines $fd)
Check 'Viper: two warning rows, partition-numbered' ($fl.Count -eq 2 -and $fl[0].Lines[0] -like 'Partition 1: WARNING: this holds a Linux file system (ext4, "home")*' -and $fl[1].Role -eq 'crypt') (($fl | ForEach-Object { $_.Lines[0] }) -join ' | ')

# --- the VM round's disk (New-ProbeVhd.ps1): every partition found at its GPT offset ---
$vhd = Join-Path $tmp 'probe-test.vhd'
$null = & (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'New-ProbeVhd.ps1') -Out $vhd
Check 'VHD made, 64 MiB + footer' ((Test-Path -LiteralPath $vhd) -and (Get-Item -LiteralPath $vhd).Length -eq (64 * $MB + 512)) ''
if (Test-Path -LiteralPath $vhd) {
    $vb = [System.IO.File]::ReadAllBytes($vhd)
    Check 'VHD: protective MBR + EFI PART + conectix footer' ($vb[450] -eq 0xEE -and [System.Text.Encoding]::ASCII.GetString($vb, 512, 8) -eq 'EFI PART' -and [System.Text.Encoding]::ASCII.GetString($vb, 64 * $MB, 8) -eq 'conectix') ''
    Expect 'VHD part 1' (Get-Id $vhd $MB (8 * $MB)) 'ext4' 'home'
    Expect 'VHD part 2' (Get-Id $vhd (9 * $MB) (16 * $MB)) 'ZFS' 'tank' '424242' 'member' 'tank'
    Expect 'VHD part 3' (Get-Id $vhd (25 * $MB) (8 * $MB)) 'LUKS2' 'vault'
    Expect 'VHD part 4' (Get-Id $vhd (33 * $MB) (8 * $MB)) 'Linux swap' 'swap1'
}

if ($Keep) { Write-Host ('kept ' + $tmp) } else { Remove-Item -LiteralPath $tmp -Recurse -Force }
Write-Host ('failures: ' + $fails)
exit $fails
