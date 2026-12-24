<#
  IanitorProbe.ps1 - what is on a partition, read-only: the job Linux's blkid does (2 Dec 2026, 530B-535B).

  PURE LIBRARY, no window code: dot-source it. Disks (IanitorDisks.ps1), Viper and "Copy to a new disk" use it.

  It names a partition's real file system or role from two things:
    - the file system's own signature (superblock magic, label, UUID), read from the raw disk. The disk is opened
      GENERIC_READ only (the handle cannot write) and read in whole 64 KiB blocks, never past the disk's end;
    - the partition type Windows already gives (Get-Partition .GptType / .MbrType), when the signature says nothing.
  Our own code (MIT), written from the published on-disk formats; libblkid (LGPL) was read for offsets only.

  Main calls:
    Get-IanitorPartitionIds -DiskNumber N     one object per partition (and one for a RAW disk as a whole), keyed by
                                              DiskNumber + Offset: Name, IsNtfs, Label, Uuid, Family, Role, Pool ...
    Open-IanitorProbeSource -Path <dev|file>  + Resolve-IanitorPartitionId -Source -Offset -Size -GptType -MbrType
    Get-IanitorIdInfoLine / Get-IanitorIdWarnLines   the shared wording for Disks and Viper
  Reading a disk needs an elevated session (SYSTEM in the PE). Without it every call returns $null and the caller
  falls back to the partition type alone.

  Ships at X:\Windows\Web\Ianitor\ beside IanitorDisks.ps1. ASCII only.
#>

# ---------------------------------------------------------------------------
# Raw reading (CreateFileW by Reflection.Emit, as Viper does: the PE has no C# compiler for Add-Type)
# ---------------------------------------------------------------------------

$script:IpApi = $null
$script:IpBlock = 65536

function Initialize-IpNative {
    if ($script:IpApi) { return $script:IpApi }
    $existing = [AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq 'IanitorProbeNative' } | Select-Object -First 1
    if ($existing) { $script:IpApi = $existing.GetType('IanitorProbeNative'); return $script:IpApi }
    $ab = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly((New-Object System.Reflection.AssemblyName 'IanitorProbeNative'), [System.Reflection.Emit.AssemblyBuilderAccess]::Run)
    $tb = $ab.DefineDynamicModule('IanitorProbeNative').DefineType('IanitorProbeNative', 'Public, Class, Sealed')
    $dll = [System.Runtime.InteropServices.DllImportAttribute]
    $m = $tb.DefineMethod('CreateFileW', [System.Reflection.MethodAttributes]'Public, Static, PinvokeImpl', [Microsoft.Win32.SafeHandles.SafeFileHandle],
        [Type[]]@([string], [uint32], [uint32], [IntPtr], [uint32], [uint32], [IntPtr]))
    $cab = New-Object System.Reflection.Emit.CustomAttributeBuilder($dll.GetConstructor([Type[]]@([string])), [object[]]@('kernel32.dll'),
        [System.Reflection.FieldInfo[]]@($dll.GetField('SetLastError'), $dll.GetField('CharSet'), $dll.GetField('EntryPoint')),
        [object[]]@($true, [System.Runtime.InteropServices.CharSet]::Unicode, 'CreateFileW'))
    $m.SetCustomAttribute($cab)
    $script:IpApi = $tb.CreateType()
    return $script:IpApi
}

function Open-IanitorProbeSource {
    # a disk (\\.\PhysicalDriveN) or an image file, READ ONLY. -Size: the device's length (a disk's Get-Disk .Size);
    # for a file it is the file's length. Returns $null when it cannot be opened (not elevated, gone).
    param([string]$Path, [uint64]$Size = 0)
    try {
        $api = Initialize-IpNative
        # GENERIC_READ only, share read + write (Windows keeps using the disk), OPEN_EXISTING, no flags
        $h = $api::CreateFileW($Path, [uint32]2147483648, [uint32]3, [IntPtr]::Zero, [uint32]3, [uint32]0, [IntPtr]::Zero)
        if ($h.IsInvalid) { return $null }
        $fs = New-Object System.IO.FileStream($h, [System.IO.FileAccess]::Read, 1, $false)
        if ($Size -eq 0) { try { $Size = [uint64]$fs.Length } catch { $Size = [uint64]0 } }
        return @{ Path = $Path; Handle = $h; Stream = $fs; Size = [uint64]$Size; Cache = @{} }
    } catch { return $null }
}

function Close-IanitorProbeSource($Source) {
    if (-not $Source) { return }
    try { $Source.Stream.Dispose() } catch { }
    try { $Source.Handle.Dispose() } catch { }
    $Source.Cache = @{}
}

function Get-IpBlock($Source, [long]$Index) {
    # one cached 64 KiB block (shorter at the device's end, cut to whole 512-byte sectors), or $null
    if ($Source.Cache.ContainsKey($Index)) { return ,$Source.Cache[$Index] }
    $start = [long]$Index * $script:IpBlock
    $n = [long]$script:IpBlock
    if ($Source.Size -gt 0) { $left = [long]$Source.Size - $start; if ($left -lt $n) { $n = $left } }
    $n = $n - ($n % 512)
    if ($n -le 0) { return $null }
    $buf = New-Object byte[] $n
    try {
        $Source.Stream.Position = $start
        $got = 0
        while ($got -lt $n) { $r = $Source.Stream.Read($buf, $got, ($n - $got)); if ($r -le 0) { break }; $got += $r }
        if ($got -lt $n) { $b2 = New-Object byte[] $got; [Array]::Copy($buf, $b2, $got); $buf = $b2 }
    } catch { $buf = New-Object byte[] 0 }
    $Source.Cache[$Index] = $buf
    return ,$buf
}

function Get-IpBytes($Source, [long]$Abs, [int]$Len) {
    # $Len bytes at absolute offset $Abs, or $null when any of them cannot be read
    if ($Abs -lt 0 -or $Len -le 0) { return $null }
    $out = New-Object byte[] $Len
    $done = 0
    while ($done -lt $Len) {
        $pos = $Abs + $done
        $bi = [long][Math]::Floor($pos / $script:IpBlock)
        $blk = Get-IpBlock $Source $bi
        if ($null -eq $blk) { return $null }
        $inBlk = [int]($pos - $bi * $script:IpBlock)
        $take = [Math]::Min($Len - $done, $blk.Length - $inBlk)
        if ($take -le 0) { return $null }
        [Array]::Copy($blk, $inBlk, $out, $done, $take)
        $done += $take
    }
    return ,$out
}

function Get-IpAt($P, [long]$Rel, [int]$Len) {
    # bytes relative to the partition start; $null outside the partition
    if ($Rel -lt 0 -or ($Rel + $Len) -gt [long]$P.Size) { return $null }
    return (Get-IpBytes $P.Source ([long]$P.Base + $Rel) $Len)
}

# ---------------------------------------------------------------------------
# Byte helpers
# ---------------------------------------------------------------------------

function Test-IpSig($B, [int]$O, [string]$Ascii) {
    if ($null -eq $B -or ($O + $Ascii.Length) -gt $B.Length) { return $false }
    for ($i = 0; $i -lt $Ascii.Length; $i++) { if ($B[$O + $i] -ne [byte][char]$Ascii[$i]) { return $false } }
    return $true
}
function Test-IpBytes($B, [int]$O, [byte[]]$Sig) {
    if ($null -eq $B -or ($O + $Sig.Length) -gt $B.Length) { return $false }
    for ($i = 0; $i -lt $Sig.Length; $i++) { if ($B[$O + $i] -ne $Sig[$i]) { return $false } }
    return $true
}
function Get-IpU16($B, [int]$O) { return [BitConverter]::ToUInt16($B, $O) }
function Get-IpU32($B, [int]$O) { return [BitConverter]::ToUInt32($B, $O) }
function Get-IpU64($B, [int]$O) { return [BitConverter]::ToUInt64($B, $O) }
function Get-IpU32BE($B, [int]$O) { $t = [byte[]]@($B[$O + 3], $B[$O + 2], $B[$O + 1], $B[$O]); return [BitConverter]::ToUInt32($t, 0) }
function Get-IpU64BE($B, [int]$O) { $t = New-Object byte[] 8; for ($i = 0; $i -lt 8; $i++) { $t[$i] = $B[$O + 7 - $i] }; return [BitConverter]::ToUInt64($t, 0) }

function Get-IpStr($B, [int]$O, [int]$N) {
    # a label: UTF-8, cut at the first NUL, trimmed
    if ($null -eq $B -or $O + $N -gt $B.Length) { return '' }
    $s = [System.Text.Encoding]::UTF8.GetString($B, $O, $N)
    $i = $s.IndexOf([char]0); if ($i -ge 0) { $s = $s.Substring(0, $i) }
    return $s.Trim()
}
function Get-IpHex($B, [int]$O, [int]$N) {
    $sb = New-Object System.Text.StringBuilder
    for ($i = 0; $i -lt $N; $i++) { [void]$sb.Append($B[$O + $i].ToString('x2')) }
    return $sb.ToString()
}
function Get-IpUuid($B, [int]$O) {
    # 16 bytes in disk order as 8-4-4-4-12 (how blkid prints ext, XFS, Btrfs, F2FS ...); '' when all zero
    $h = Get-IpHex $B $O 16
    if ($h -match '^0+$') { return '' }
    return ($h.Substring(0, 8) + '-' + $h.Substring(8, 4) + '-' + $h.Substring(12, 4) + '-' + $h.Substring(16, 4) + '-' + $h.Substring(20, 12))
}

# ---------------------------------------------------------------------------
# The result
# ---------------------------------------------------------------------------

# Family: Linux, BSD, Apple, Windows, VMware, Disc. Role: fs, crypt, swap, member, system.
# Read: what to boot to read it (the stick's own systems; 30C: no reader inside the PE).
$script:IpFamilyText = @{ Linux = 'Linux'; BSD = 'FreeBSD'; Apple = 'Apple'; Windows = 'Windows'; VMware = 'VMware ESXi'; Disc = 'disc image' }
$script:IpRead = @{
    Linux   = 'start SystemRescue from the stick''s boot menu'
    BSD     = 'start GhostBSD from the stick''s boot menu'
    Apple   = 'use a Mac (nothing on the stick reads Apple file systems)'
    VMware  = 'attach the disk to the VMware ESXi host it came from'
}

function New-IanitorId {
    param([string]$Name, [string]$Family, [string]$Role = 'fs', [string]$Label = '', [string]$Uuid = '', [string]$Pool = '',
          [string]$FamilyText = '', [string]$Source = 'signature', [string]$Note = '')
    if (-not $FamilyText) { $FamilyText = [string]$script:IpFamilyText[$Family] }
    $disp = $Name; if ($Family -ne 'Windows' -and $FamilyText) { $disp = $Name + ' (' + $FamilyText + ')' }
    return [pscustomobject]@{
        Name = $Name; Family = $Family; FamilyText = $FamilyText; Role = $Role; Label = $Label; Uuid = $Uuid; Pool = $Pool
        IsNtfs = ($Name -eq 'NTFS'); Display = $disp; Source = $Source; Note = $Note
        Read = [string]$script:IpRead[$Family]
    }
}

# ---------------------------------------------------------------------------
# The signatures. Each Test-Ip* gets the partition ($P: Source, Base, Size) and returns an id or $null.
# Order as blkid: RAID / volume-manager / encryption signatures first (a RAID 1 member also shows its file system at the
# start), then the file systems.
# ---------------------------------------------------------------------------

function Test-IpMd($P) {
    # Linux md RAID: magic a92b4efc (LE). v1.1 at 0, v1.2 at 4 KiB, v1.0 at the end - 8 KiB (4 KiB aligned),
    # v0.90 at the last 64 KiB-aligned 64 KiB.
    $size = [long]$P.Size
    $v10 = (([long][Math]::Floor($size / 512) - 16) -band (-bnot [long]7)) * 512
    $v090 = ($size -band (-bnot [long]65535)) - 65536
    foreach ($o in @([long]0, [long]4096, $v10, $v090)) {
        if ($o -lt 0) { continue }
        $b = Get-IpAt $P $o 64
        if ($null -eq $b -or (Get-IpU32 $b 0) -ne [Convert]::ToUInt32('A92B4EFC', 16)) { continue }
        $major = Get-IpU32 $b 4
        if ($major -eq 1) { return (New-IanitorId -Name 'Linux RAID' -Family 'Linux' -Role 'member' -Label (Get-IpStr $b 32 32) -Uuid (Get-IpUuid $b 16) -Pool (Get-IpStr $b 32 32)) }
        if ($major -eq 0) {
            $u = (Get-IpU32 $b 20).ToString('x8') + ':' + (Get-IpU32 $b 52).ToString('x8') + ':' + (Get-IpU32 $b 56).ToString('x8') + ':' + (Get-IpU32 $b 60).ToString('x8')
            return (New-IanitorId -Name 'Linux RAID' -Family 'Linux' -Role 'member' -Uuid $u -Note 'md 0.90')
        }
    }
    return $null
}

function Test-IpLvm($P) {
    # LVM2 physical volume: "LABELONE" in one of the first four sectors, "LVM2 001" 24 bytes in, the PV UUID (32
    # characters) at the header's own offset field
    for ($s = 0; $s -lt 4; $s++) {
        $b = Get-IpAt $P ([long]$s * 512) 512
        if (-not (Test-IpSig $b 0 'LABELONE') -or -not (Test-IpSig $b 24 'LVM2 001')) { continue }
        $off = [int](Get-IpU32 $b 20); $u = ''
        if ($off -gt 0 -and $off + 32 -le 512) {
            $r = [System.Text.Encoding]::ASCII.GetString($b, $off, 32)
            if ($r -match '^[A-Za-z0-9]{32}$') { $u = $r.Substring(0, 6) + '-' + $r.Substring(6, 4) + '-' + $r.Substring(10, 4) + '-' + $r.Substring(14, 4) + '-' + $r.Substring(18, 4) + '-' + $r.Substring(22, 4) + '-' + $r.Substring(26, 6) }
        }
        return (New-IanitorId -Name 'LVM2' -Family 'Linux' -Role 'member' -Uuid $u)
    }
    return $null
}

function Test-IpLuks($P) {
    # LUKS: "LUKS" BA BE at 0, version (BE) at 6, UUID as text at 168; LUKS2 also has a label at 24
    $b = Get-IpAt $P 0 512
    if (-not (Test-IpBytes $b 0 ([byte[]]@(0x4C, 0x55, 0x4B, 0x53, 0xBA, 0xBE)))) { return $null }
    $ver = [int]$b[6] * 256 + [int]$b[7]
    $lab = ''; if ($ver -eq 2) { $lab = Get-IpStr $b 24 48 }
    return (New-IanitorId -Name ('LUKS' + $ver) -Family 'Linux' -Role 'crypt' -Label $lab -Uuid (Get-IpStr $b 168 40))
}

function Test-IpBcache($P) {
    # bcache backing or cache device: a 16-byte magic 24 bytes into sector 8
    $b = Get-IpAt $P 4096 104
    if (-not (Test-IpBytes $b 24 ([byte[]]@(0xC6, 0x85, 0x73, 0xF6, 0x4E, 0x1A, 0x45, 0xCA, 0x82, 0x65, 0xF5, 0x7F, 0x48, 0xBA, 0x6D, 0x81)))) { return $null }
    return (New-IanitorId -Name 'bcache' -Family 'Linux' -Role 'member' -Label (Get-IpStr $b 72 32) -Uuid (Get-IpUuid $b 40))
}

function Get-IpZfsNvlist($B) {
    # the label's XDR name/value list (big-endian): the top-level "name", "pool_guid" and "state"
    $res = @{}
    if ($null -eq $B -or $B.Length -lt 16 -or $B[0] -ne 1) { return $res }   # 1 = XDR encoding
    $o = 12   # 4-byte header, then nvl_version and nvl_nvflag
    for ($n = 0; $n -lt 200; $n++) {
        if ($o + 8 -gt $B.Length) { break }
        $enc = [int](Get-IpU32BE $B $o)
        if ($enc -le 0) { break }
        $p = $o + 8
        $nl = [int](Get-IpU32BE $B $p); $p += 4
        if ($nl -le 0 -or $nl -gt 256 -or $p + $nl -gt $B.Length) { break }
        $name = [System.Text.Encoding]::ASCII.GetString($B, $p, $nl); $p += (($nl + 3) -band (-bnot 3))
        $type = [int](Get-IpU32BE $B $p); $p += 8   # type, then the number of elements
        if ($type -eq 9 -and $p + 4 -le $B.Length) {   # DATA_TYPE_STRING
            $sl = [int](Get-IpU32BE $B $p)
            if ($sl -ge 0 -and $p + 4 + $sl -le $B.Length) { $res[$name] = [System.Text.Encoding]::UTF8.GetString($B, $p + 4, $sl) }
        } elseif ($type -eq 8 -and $p + 8 -le $B.Length) {   # DATA_TYPE_UINT64
            $res[$name] = Get-IpU64BE $B $p
        }
        $o += $enc
    }
    return $res
}

function Test-IpZfs($P) {
    # ZFS vdev: four 256 KiB labels (two at the start, two at the end). Each has its name/value list at 16 KiB and
    # an array of uberblocks (magic 00bab10c, either byte order) at 128 KiB.
    $size = [long]$P.Size
    $end = $size - ($size % 262144)
    $magLE = [byte[]]@(0x0C, 0xB1, 0xBA, 0x00, 0x00, 0x00, 0x00, 0x00)
    $magBE = [byte[]]@(0x00, 0x00, 0x00, 0x00, 0x00, 0xBA, 0xB1, 0x0C)
    foreach ($lo in @([long]0, [long]262144, ($end - 524288), ($end - 262144))) {
        if ($lo -lt 0) { continue }
        $ub = Get-IpAt $P ($lo + 131072) 131072
        if ($null -eq $ub) { continue }
        # inline: a function call per slot over a 128 KiB array cost 13 s per partition (2 Dec test)
        $found = $false
        for ($s = 0; $s -lt 131072; $s += 1024) {
            if ($ub[$s] -eq 0x0C -and $ub[$s + 1] -eq 0xB1 -and $ub[$s + 2] -eq 0xBA -and $ub[$s + 3] -eq 0 -and $ub[$s + 4] -eq 0 -and $ub[$s + 7] -eq 0) { $found = $true; break }
            if ($ub[$s] -eq 0 -and $ub[$s + 3] -eq 0 -and $ub[$s + 4] -eq 0 -and $ub[$s + 5] -eq 0xBA -and $ub[$s + 6] -eq 0xB1 -and $ub[$s + 7] -eq 0x0C) { $found = $true; break }
        }
        if (-not $found) { continue }
        $nv = Get-IpZfsNvlist (Get-IpAt $P ($lo + 16384) 114688)
        $pool = [string]$nv['name']; $guid = ''; if ($nv.ContainsKey('pool_guid')) { $guid = [string]$nv['pool_guid'] }
        return (New-IanitorId -Name 'ZFS' -Family 'BSD' -FamilyText 'FreeBSD/TrueNAS' -Role 'member' -Label $pool -Uuid $guid -Pool $pool)
    }
    return $null
}

function Test-IpGeli($P) {
    # FreeBSD GELI encryption: "GEOM::ELI" at the start of the partition's last sector
    $b = Get-IpAt $P ([long]$P.Size - 512) 512
    if (Test-IpSig $b 0 'GEOM::ELI') { return (New-IanitorId -Name 'GELI' -Family 'BSD' -Role 'crypt') }
    return $null
}

function Test-IpExt($P) {
    # ext2/3/4: superblock at 1024, magic EF53 at +56, UUID at +104, label at +120; the feature flags tell them apart
    $b = Get-IpAt $P 1024 264
    if ($null -eq $b -or (Get-IpU16 $b 56) -ne 0xEF53) { return $null }
    $compat = Get-IpU32 $b 92; $incompat = Get-IpU32 $b 96; $ro = Get-IpU32 $b 100
    $lab = Get-IpStr $b 120 16; $u = Get-IpUuid $b 104
    if ($incompat -band 0x8) { return (New-IanitorId -Name 'ext journal' -Family 'Linux' -Role 'member' -Label $lab -Uuid $u) }
    $name = 'ext2'
    if ($compat -band 0x4) { $name = 'ext3' }
    if (($incompat -band 0x82C0) -or ($ro -band 0x478)) { $name = 'ext4' }   # extents, 64bit, flex_bg, inline data; huge_file, gdt/metadata csum, dir_nlink, extra_isize
    return (New-IanitorId -Name $name -Family 'Linux' -Label $lab -Uuid $u)
}

function Test-IpXfs($P) {
    $b = Get-IpAt $P 0 512
    if (-not (Test-IpSig $b 0 'XFSB')) { return $null }
    return (New-IanitorId -Name 'XFS' -Family 'Linux' -Label (Get-IpStr $b 108 12) -Uuid (Get-IpUuid $b 32))
}

function Test-IpBtrfs($P) {
    # Btrfs: superblock at 64 KiB, "_BHRfS_M" at +64, fsid at +32, label at +299
    $b = Get-IpAt $P 65536 4096
    if (-not (Test-IpSig $b 64 '_BHRfS_M')) { return $null }
    return (New-IanitorId -Name 'Btrfs' -Family 'Linux' -Label (Get-IpStr $b 299 256) -Uuid (Get-IpUuid $b 32))
}

function Test-IpF2fs($P) {
    # F2FS: magic F2F52010 at 1024, UUID at +108, label (UTF-16) at +124
    $b = Get-IpAt $P 1024 1024
    if ($null -eq $b -or (Get-IpU32 $b 0) -ne [Convert]::ToUInt32('F2F52010', 16)) { return $null }
    $s = [System.Text.Encoding]::Unicode.GetString($b, 124, 128); $i = $s.IndexOf([char]0); if ($i -ge 0) { $s = $s.Substring(0, $i) }
    return (New-IanitorId -Name 'F2FS' -Family 'Linux' -Label $s.Trim() -Uuid (Get-IpUuid $b 108))
}

function Test-IpJfs($P) {
    $b = Get-IpAt $P 32768 512
    if (Test-IpSig $b 0 'JFS1') { return (New-IanitorId -Name 'JFS' -Family 'Linux') }
    return $null
}

function Test-IpReiser($P) {
    # ReiserFS 3: superblock at 64 KiB (old ones at 8 KiB), magic at +52; 3.6 has a UUID at +84 and a label at +100
    foreach ($o in @([long]65536, [long]8192)) {
        $b = Get-IpAt $P $o 512
        if ($null -eq $b) { continue }
        foreach ($m in @('ReIsEr2Fs', 'ReIsEr3Fs')) { if (Test-IpSig $b 52 $m) { return (New-IanitorId -Name 'ReiserFS' -Family 'Linux' -Label (Get-IpStr $b 100 16) -Uuid (Get-IpUuid $b 84)) } }
        if (Test-IpSig $b 52 'ReIsErFs') { return (New-IanitorId -Name 'ReiserFS' -Family 'Linux') }
    }
    $b = Get-IpAt $P 65536 16
    if (Test-IpSig $b 0 'ReIsEr4') { return (New-IanitorId -Name 'Reiser4' -Family 'Linux') }
    return $null
}

function Test-IpSquash($P) {
    $b = Get-IpAt $P 0 16
    if (Test-IpSig $b 0 'hsqs') { return (New-IanitorId -Name 'squashfs' -Family 'Linux') }
    return $null
}

function Test-IpSwap($P) {
    # Linux swap: "SWAPSPACE2" in the last 10 bytes of the first page (4 to 64 KiB pages); UUID at 1036, label at 1052.
    # A hibernated Linux leaves its own signature there instead.
    foreach ($pg in @(4096, 8192, 16384, 32768, 65536)) {
        $b = Get-IpAt $P ($pg - 10) 10
        if ($null -eq $b) { continue }
        if ((Test-IpSig $b 0 'SWAPSPACE2') -or (Test-IpSig $b 0 'SWAP-SPACE')) {
            $h = Get-IpAt $P 1024 64
            return (New-IanitorId -Name 'Linux swap' -Family 'Linux' -FamilyText '' -Role 'swap' -Label (Get-IpStr $h 28 16) -Uuid (Get-IpUuid $h 12))
        }
        foreach ($m in @('S1SUSPEND', 'S2SUSPEND', 'ULSUSPEND', 'LINHIB0001')) {
            $o = 10 - $m.Length
            if (Test-IpSig $b $o $m) { return (New-IanitorId -Name 'Linux swap' -Family 'Linux' -FamilyText '' -Role 'swap' -Note 'hibernated') }
        }
    }
    return $null
}

function Test-IpUfs($P) {
    # UFS1 / UFS2 (FreeBSD): superblock at 64 KiB, 8 KiB, 0 or 256 KiB; magic at +1372 (either byte order);
    # UFS2's volume name at +680, its id (two words) at +144
    foreach ($o in @([long]65536, [long]8192, [long]0, [long]262144)) {
        $b = Get-IpAt $P $o 1376
        if ($null -eq $b) { continue }
        $le = Get-IpU32 $b 1372; $be = Get-IpU32BE $b 1372
        $id = (Get-IpU32 $b 144).ToString('x8') + (Get-IpU32 $b 148).ToString('x8'); if ($id -match '^0+$') { $id = '' }
        if ($le -eq [uint32]0x19540119 -or $be -eq [uint32]0x19540119) { return (New-IanitorId -Name 'UFS2' -Family 'BSD' -Label (Get-IpStr $b 680 32) -Uuid $id) }
        if ($le -eq [uint32]0x00011954 -or $be -eq [uint32]0x00011954) { return (New-IanitorId -Name 'UFS1' -Family 'BSD' -Uuid $id) }
    }
    return $null
}

function Test-IpApple($P) {
    # APFS container: "NXSB" at 32, UUID at 72. HFS+ / HFSX: "H+" / "HX" at 1024. Old HFS: "BD" at 1024.
    $b = Get-IpAt $P 0 128
    if (Test-IpSig $b 32 'NXSB') { return (New-IanitorId -Name 'APFS' -Family 'Apple' -Uuid (Get-IpUuid $b 72)) }
    $h = Get-IpAt $P 1024 64
    if ($null -eq $h) { return $null }
    $ver = [int]$h[2] * 256 + [int]$h[3]
    if ((Test-IpSig $h 0 'H+') -and $ver -eq 4) { return (New-IanitorId -Name 'HFS+' -Family 'Apple') }
    if ((Test-IpSig $h 0 'HX') -and $ver -eq 5) { return (New-IanitorId -Name 'HFSX' -Family 'Apple') }
    if (Test-IpSig $h 0 'BD') {
        $n = [int]$h[36]; $lab = ''; if ($n -gt 0 -and $n -le 27) { $lab = [System.Text.Encoding]::ASCII.GetString($h, 37, $n) }
        return (New-IanitorId -Name 'HFS' -Family 'Apple' -Label $lab)
    }
    return $null
}

function Test-IpVmfs($P) {
    # VMware: a VMFS volume header at 1 MiB (c001d00d), the file system at 2 MiB (2fabf15e)
    $b = Get-IpAt $P 2097152 64
    if ($null -ne $b -and (Get-IpU32 $b 0) -eq [uint32]0x2FABF15E) { return (New-IanitorId -Name 'VMFS' -Family 'VMware') }
    $b = Get-IpAt $P 1048576 64
    if ($null -ne $b -and (Get-IpU32 $b 0) -eq [Convert]::ToUInt32('C001D00D', 16)) { return (New-IanitorId -Name 'VMFS' -Family 'VMware' -Note 'volume header') }
    return $null
}

function Test-IpDisc($P) {
    # ISO 9660: "CD001" at 32769, volume name at 32808. UDF: "NSR02"/"NSR03" in one of the next descriptors.
    $b = Get-IpAt $P 32768 20480
    if ($null -eq $b) { return $null }
    $udf = $false
    for ($k = 0; $k -lt 10; $k++) { if ((Test-IpSig $b ($k * 2048 + 1) 'NSR02') -or (Test-IpSig $b ($k * 2048 + 1) 'NSR03')) { $udf = $true; break } }
    if ($udf) { return (New-IanitorId -Name 'UDF' -Family 'Disc' -Role 'fs') }
    if (Test-IpSig $b 1 'CD001') { return (New-IanitorId -Name 'ISO 9660' -Family 'Disc' -Role 'fs' -Label (Get-IpStr $b 40 32)) }
    return $null
}

function Test-IpWindows($P) {
    # the boot sector: NTFS, exFAT, ReFS, BitLocker, FAT12/16/32 (Windows names these itself when it opens them; this
    # is for the ones it did not open: damaged, or locked)
    $b = Get-IpAt $P 0 512
    if ($null -eq $b) { return $null }
    if (Test-IpSig $b 3 'NTFS    ') { $ser = (Get-IpU64 $b 0x48).ToString('X16'); return (New-IanitorId -Name 'NTFS' -Family 'Windows' -Uuid $ser) }
    if (Test-IpSig $b 3 '-FVE-FS-') { return (New-IanitorId -Name 'BitLocker' -Family 'Windows' -Role 'crypt') }
    if (Test-IpSig $b 3 'EXFAT   ') { $s = (Get-IpU32 $b 100).ToString('X8'); return (New-IanitorId -Name 'exFAT' -Family 'Windows' -Uuid ($s.Substring(0, 4) + '-' + $s.Substring(4))) }
    if ((Test-IpSig $b 3 'ReFS') -and $b[7] -eq 0) { return (New-IanitorId -Name 'ReFS' -Family 'Windows') }
    if ($b[510] -eq 0x55 -and $b[511] -eq 0xAA) {
        $fo = -1; $name = ''
        if (Test-IpSig $b 82 'FAT32   ') { $fo = 64; $name = 'FAT32' }
        elseif (Test-IpSig $b 54 'FAT16   ') { $fo = 36; $name = 'FAT16' }
        elseif (Test-IpSig $b 54 'FAT12   ') { $fo = 36; $name = 'FAT12' }
        if ($fo -ge 0) {
            $s = (Get-IpU32 $b ($fo + 3)).ToString('X8')
            $lab = Get-IpStr $b ($fo + 7) 11; if ($lab -eq 'NO NAME') { $lab = '' }
            return (New-IanitorId -Name $name -Family 'Windows' -Label $lab -Uuid ($s.Substring(0, 4) + '-' + $s.Substring(4)))
        }
    }
    return $null
}

$script:IpTests = @('Test-IpMd', 'Test-IpLvm', 'Test-IpLuks', 'Test-IpBcache', 'Test-IpZfs', 'Test-IpGeli', 'Test-IpWindows',
                    'Test-IpExt', 'Test-IpXfs', 'Test-IpBtrfs', 'Test-IpF2fs', 'Test-IpJfs', 'Test-IpReiser', 'Test-IpSquash',
                    'Test-IpSwap', 'Test-IpUfs', 'Test-IpApple', 'Test-IpVmfs', 'Test-IpDisc')

function Get-IanitorFsId {
    # the signature found at -Offset (absolute, bytes) in a source, for a partition of -Size bytes; $null if none
    param($Source, [long]$Offset, [uint64]$Size)
    if (-not $Source -or $Size -lt 4096) { return $null }
    $P = @{ Source = $Source; Base = $Offset; Size = [long]$Size }
    foreach ($t in $script:IpTests) {
        try { $r = & $t $P; if ($r) { return $r } } catch { }
    }
    return $null
}

# ---------------------------------------------------------------------------
# Partition types (what Windows already gives): the name when the signature says nothing
# ---------------------------------------------------------------------------

$script:IpGpt = @{
    'C12A7328-F81F-11D2-BA4B-00A0C93EC93B' = @('EFI system', 'Windows', 'system')
    'E3C9E316-0B5C-4DB8-817D-F92DF00215AE' = @('Microsoft reserved', 'Windows', 'system')
    'DE94BBA4-06D1-4D40-A16A-BFD50179D6AC' = @('Windows recovery', 'Windows', 'system')
    '21686148-6449-6E6F-744E-656564454649' = @('BIOS boot', 'Linux', 'system')
    '5808C8AA-7E8F-42E0-85D2-E1E90434CFB3' = @('Windows dynamic disk (metadata)', 'Windows', 'member')
    'AF9B60A0-1431-4F62-BC68-3311714A69AD' = @('Windows dynamic disk', 'Windows', 'member')
    'E75CAF8F-F680-4CEE-AFA3-B001E56EFC2D' = @('Storage Spaces', 'Windows', 'member')
    '0FC63DAF-8483-4772-8E79-3D69D8477DE4' = @('Linux file system', 'Linux', 'fs')
    '4F68BCE3-E8CD-4DB1-96E7-FBCAF984B709' = @('Linux root', 'Linux', 'fs')
    '933AC7E1-2EB4-4F13-B844-0E14E2AEF915' = @('Linux home', 'Linux', 'fs')
    'BC13C2FF-59E6-4262-A352-B275FD6F7172' = @('Linux /boot', 'Linux', 'fs')
    '0657FD6D-A4AB-43C4-84E5-0933C84B4F4F' = @('Linux swap', 'Linux', 'swap')
    'E6D6D379-F507-44C2-A23C-238F2A3DF928' = @('LVM2', 'Linux', 'member')
    'A19D880F-05FC-4D3B-A006-743F0F84911E' = @('Linux RAID', 'Linux', 'member')
    'CA7D7CCB-63ED-4C53-861C-1742536059CC' = @('LUKS', 'Linux', 'crypt')
    '516E7CB6-6ECF-11D6-8FF8-00022D09712B' = @('UFS', 'BSD', 'fs')
    '516E7CB5-6ECF-11D6-8FF8-00022D09712B' = @('FreeBSD swap', 'BSD', 'swap')
    '516E7CBA-6ECF-11D6-8FF8-00022D09712B' = @('ZFS', 'BSD', 'member')
    '83BD6B9D-7F41-11DC-BE0B-001560B84F0F' = @('FreeBSD boot', 'BSD', 'system')
    '6A898CC3-1DD2-11B2-99A6-080020736631' = @('ZFS', 'BSD', 'member')
    '7C3457EF-0000-11AA-AA11-00306543ECAC' = @('APFS', 'Apple', 'fs')
    '48465300-0000-11AA-AA11-00306543ECAC' = @('HFS+', 'Apple', 'fs')
    'AA31E02A-400F-11DB-9590-000C2911D1B8' = @('VMFS', 'VMware', 'fs')
    '9198EFFC-31C0-11DB-8F78-000C2911D1B8' = @('VMware reserved', 'VMware', 'system')
}
$script:IpMbr = @{
    0x83 = @('Linux file system', 'Linux', 'fs'); 0x82 = @('Linux swap', 'Linux', 'swap'); 0x8E = @('LVM2', 'Linux', 'member')
    0xFD = @('Linux RAID', 'Linux', 'member'); 0xA5 = @('FreeBSD slice', 'BSD', 'fs'); 0xA6 = @('OpenBSD slice', 'BSD', 'fs')
    0xA9 = @('NetBSD slice', 'BSD', 'fs'); 0xAF = @('HFS+', 'Apple', 'fs'); 0xFB = @('VMFS', 'VMware', 'fs')
    0xEF = @('EFI system', 'Windows', 'system'); 0x27 = @('Windows recovery', 'Windows', 'system'); 0x42 = @('Windows dynamic disk', 'Windows', 'member')
}

function Get-IanitorTypeId {
    # the partition type as an id (Source 'partition type'), or $null for an ordinary Windows data type / unknown
    param([string]$GptType, $MbrType)
    $g = ([string]$GptType).Trim('{', '}', ' ').ToUpper()
    if ($g -and $script:IpGpt.ContainsKey($g)) { $t = $script:IpGpt[$g] }
    elseif ($null -ne $MbrType -and [string]$MbrType -ne '' -and $script:IpMbr.ContainsKey([int]$MbrType)) { $t = $script:IpMbr[[int]$MbrType] }
    else { return $null }
    $ft = ''; if ($t[0] -match '^ZFS$') { $ft = 'FreeBSD/TrueNAS' }
    return (New-IanitorId -Name $t[0] -Family $t[1] -Role $t[2] -FamilyText $ft -Source 'partition type')
}

function Resolve-IanitorPartitionId {
    # one partition: the signature first; a system type (EFI, MSR, recovery, BIOS boot) keeps its role; else the type
    param($Source, [long]$Offset, [uint64]$Size, [string]$GptType = '', $MbrType = $null)
    $ty = Get-IanitorTypeId -GptType $GptType -MbrType $MbrType
    $sig = Get-IanitorFsId -Source $Source -Offset $Offset -Size $Size
    if ($ty -and $ty.Role -eq 'system') {
        if ($sig) { $ty.Uuid = $sig.Uuid; $ty.Label = $sig.Label; $ty.Note = $sig.Name }
        return $ty
    }
    if ($sig) {
        if ($ty -and $ty.Name -eq 'Storage Spaces') { return $ty }
        return $sig
    }
    return $ty
}

function Test-IanitorIdForeign {
    # does this partition hold data Windows did not name? (-WindowsFs: Get-Volume's FileSystem, '' when none)
    param($Id, [string]$WindowsFs = '')
    if (-not $Id -or $Id.Role -eq 'system') { return $false }
    if ($WindowsFs) { return $false }
    return $true
}

# ---------------------------------------------------------------------------
# The shared wording (532B, 534A)
# ---------------------------------------------------------------------------

function Get-IanitorArticle([string]$Word) {
    # 'a' or 'an' by how the next word is SAID: an NTFS, an exFAT, an Apple, a FAT32, a ReFS
    if ($Word -match '^(?i)(ntfs|[aeiou])') { return 'an' }
    return 'a'
}

function Get-IanitorIdWhat($Id) {
    # 'a Linux file system (ext4, "home")', 'a member of ZFS pool "tank"' ...
    $lab = ''; if ($Id.Label -and $Id.Role -ne 'member') { $lab = ', "' + $Id.Label + '"' }
    switch ($Id.Role) {
        'member' {
            if ($Id.Name -eq 'ZFS') { if ($Id.Pool) { return ('a member of ZFS pool "' + $Id.Pool + '"') } else { return 'a member of a ZFS pool' } }
            if ($Id.Name -eq 'Linux RAID') { if ($Id.Pool) { return ('a member of Linux RAID array "' + $Id.Pool + '"') } else { return 'a member of a Linux RAID array' } }
            if ($Id.Name -eq 'LVM2') { return 'a member of a Linux LVM volume group' }
            if ($Id.Name -eq 'Storage Spaces') { return 'a member of a Windows Storage Spaces pool' }
            if ($Id.Name -like 'Windows dynamic*') { return 'part of a Windows dynamic disk' }
            if ($Id.Name -eq 'bcache') { return 'a Linux bcache device (a cache in front of another disk)' }
            if ($Id.Name -eq 'ext journal') { return 'the journal of a Linux ext file system on another partition' }
            return ('a member of a ' + $Id.Name + ' set')
        }
        'crypt' {
            if ($Id.Family -eq 'Windows') { return 'a BitLocker-locked volume' }
            return ('an encrypted ' + $Id.FamilyText + ' volume (' + $Id.Name + $lab + ')')
        }
        'swap' { if ($Id.Note -eq 'hibernated') { return 'the swap of a hibernated Linux' }; return 'Linux swap' }
        default {
            if ($Id.Family -eq 'Windows') { return ((Get-IanitorArticle ([string]$Id.Name)) + ' ' + $Id.Name + ' file system that Windows did not open' + $lab) }
            if ($Id.Family -eq 'Disc') { return ('a disc image (' + $Id.Name + $lab + ')') }
            if ($Id.Source -eq 'partition type') { return ((Get-IanitorArticle ([string]$Id.FamilyText)) + ' ' + $Id.FamilyText + ' partition (' + $Id.Name + ')') }
            return ((Get-IanitorArticle ([string]$Id.FamilyText)) + ' ' + $Id.FamilyText + ' file system (' + $Id.Name + $lab + ')')
        }
    }
}

function Get-IanitorIdReadHint($Id) {
    # what to do to read it, as a sentence ('' when there is nothing to add)
    if ($Id.Name -eq 'Storage Spaces') { return 'To read it: attach all the pool''s disks to the Windows that made the pool.' }
    if ($Id.Family -eq 'Windows') {
        if ($Id.Role -eq 'crypt') { return 'To read it: unlock it with its BitLocker recovery key (manage-bde -unlock).' }
        if ($Id.Role -eq 'member') { return 'To read it: start the Windows that made it, with all its disks attached.' }
        return 'It can be damaged. Copy the files you need with TestDisk or PhotoRec before you change it.'
    }
    if ($Id.Family -eq 'Disc') { return 'Windows does not open it as a drive.' }
    if ($Id.Read) { return ('To read it: ' + $Id.Read + '.') }
    return ''
}

function Get-IanitorIdInfoLine($Id) {
    # the amber line under the selection (532B)
    $what = Get-IanitorIdWhat $Id
    $what = $what.Substring(0, 1).ToUpper() + $what.Substring(1)
    $hint = Get-IanitorIdReadHint $Id
    switch ($Id.Role) {
        'swap'   { return ($what + ': it holds no files, only temporary memory for Linux, but the Linux on this disk expects to find it.') }
        'member' { return ($what + ' - one of the disks it is built from. Changing it can break the whole set, including the other disks. ' + $hint).Trim() }
        default  { if ($Id.Family -eq 'Windows') { return ($what + ' - it holds data. ' + $hint).Trim() }
                   return ($what + ' - Windows cannot read it, but it holds data. ' + $hint).Trim() }
    }
}

function Get-IanitorIdWarnLines($Id) {
    # the amber lines in a confirm before Format / Delete / Resize / Initialise / Wipe (534A)
    $what = Get-IanitorIdWhat $Id
    $lines = @()
    switch ($Id.Role) {
        'swap'   { $lines += ('WARNING: this is ' + $what + '. It holds no files, but the Linux it belongs to expects it.') }
        'member' { $lines += ('WARNING: this is ' + $what + '. Erasing it can break the whole set, including the other disks.') }
        default  { if ($Id.Family -eq 'Windows') { $lines += ('WARNING: this holds ' + $what + '. It is NOT empty: its files will be erased.') }
                   else { $lines += ('WARNING: this holds ' + $what + '. Windows cannot read it, but it is NOT empty: its files will be erased.') } }
    }
    $hint = Get-IanitorIdReadHint $Id
    if ($hint -like 'To read it: *') { $lines += ('To look first: ' + $hint.Substring(12)) } elseif ($hint) { $lines += $hint }
    return ,$lines
}

function Get-IanitorIdShort($Id) {
    # for a partition bar: 'home (ext4)', 'tank (ZFS)', 'Linux swap'
    if (-not $Id) { return '' }
    if ($Id.Label) { return ($Id.Label + ' (' + $Id.Name + ')') }
    return $Id.Name
}

# ---------------------------------------------------------------------------
# One call for a whole disk (Copy to a new disk, reports)
# ---------------------------------------------------------------------------

function Get-IanitorPartitionIds {
    # (was Get-IanitorDiskIds until 4 Dec 2026: that name is IanitorCommon's disk-ID table, and this one, loaded after
    # it, took its place in Disks, Viper and Unformat.)
    # one object per partition, keyed by DiskNumber + Offset; a RAW disk with no partitions gets one entry for the
    # whole disk (PartitionNumber 0, Offset 0). -Path: probe this file instead of \\.\PhysicalDriveN (tests).
    param([int]$DiskNumber, [string]$Path = '')
    $disk = $null; try { $disk = Get-Disk -Number $DiskNumber -ErrorAction Stop } catch { return @() }
    if (-not $Path) { $Path = '\\.\PhysicalDrive' + $DiskNumber }
    $src = Open-IanitorProbeSource -Path $Path -Size ([uint64]$disk.Size)
    $out = New-Object System.Collections.Generic.List[object]
    try {
        $parts = @(); try { $parts = @(Get-Partition -DiskNumber $DiskNumber -ErrorAction Stop | Sort-Object Offset) } catch { }
        foreach ($p in $parts) {
            $id = Resolve-IanitorPartitionId -Source $src -Offset ([long]$p.Offset) -Size ([uint64]$p.Size) -GptType ([string]$p.GptType) -MbrType $p.MbrType
            $out.Add((New-IpDiskEntry $DiskNumber ([int]$p.PartitionNumber) ([uint64]$p.Offset) ([uint64]$p.Size) $id))
        }
        if ($parts.Count -eq 0) {
            $id = Get-IanitorFsId -Source $src -Offset 0 -Size ([uint64]$disk.Size)
            if ($id) { $out.Add((New-IpDiskEntry $DiskNumber 0 ([uint64]0) ([uint64]$disk.Size) $id)) }
        }
    } finally { Close-IanitorProbeSource $src }
    return $out.ToArray()
}

function New-IpDiskEntry([int]$D, [int]$N, [uint64]$O, [uint64]$S, $Id) {
    $e = [pscustomobject]@{ DiskNumber = $D; PartitionNumber = $N; Offset = $O; Size = $S; Key = ([string]$D + ':' + [string]$O)
        Name = ''; IsNtfs = $false; Label = ''; Uuid = ''; Family = ''; Role = ''; Pool = ''; Source = ''; Id = $Id }
    if ($Id) { $e.Name = $Id.Name; $e.IsNtfs = $Id.IsNtfs; $e.Label = $Id.Label; $e.Uuid = $Id.Uuid; $e.Family = $Id.Family; $e.Role = $Id.Role; $e.Pool = $Id.Pool; $e.Source = $Id.Source }
    return $e
}

# End of IanitorProbe.ps1 library.
