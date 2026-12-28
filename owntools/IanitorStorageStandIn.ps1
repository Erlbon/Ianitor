<#
  IanitorStorageStandIn.ps1 - a READING stand-in for Windows' Storage module (2600B, Erlend 10 Dec 2026).

  On a system without the Storage module (LiberNT: no Get-Disk, Get-Partition, Get-Volume, Get-PhysicalDisk, measured
  10 Dec 2026 on its amd64 live CD), this file defines those four commands itself, read by Ianitor:
    - the disks: \\.\PhysicalDrive0..31 opened READ ONLY (GENERIC_READ, the handle cannot write), size and sector size
      from IOCTL_DISK_GET_DRIVE_GEOMETRY_EX (else IOCTL_DISK_GET_LENGTH_INFO, else CIM), model and serial from CIM
      Win32_DiskDrive when it answers, the bus from IOCTL_STORAGE_QUERY_PROPERTY (else CIM);
    - the partitions: the disk's own MBR (with the logical partitions of an extended one) or GPT, read by Ianitor;
    - the drive letters: IOCTL_VOLUME_GET_VOLUME_DISK_EXTENTS on \\.\L:, else IOCTL_STORAGE_GET_DEVICE_NUMBER, else the
      volume's first sector compared with each partition's first sector;
    - the volumes: [IO.DriveInfo].
  Set-Disk takes a disk offline or online, or sets it read-only, with LiberNT's own IOCTL_DISK_SET_DISK_ATTRIBUTES.
  Initialize-Disk writes an empty table with IOCTL_DISK_CREATE_DISK; New-Partition and Format-Volume run LiberNT's own
  diskpart, and read the disk again afterwards (its exit code is 0 also when it failed).
  The other writing commands Ianitor uses (Remove-Partition, Resize-Partition, ...) get a stand-in too, which changes
  NOTHING and says plainly: "There is no Resize-Partition command on this system ...". The buttons stay (every action has
  a button); they explain instead of failing with PowerShell's "not recognized" text.
  Objects carry IanitorStandIn = $true. Health is the disk's own answer (the NVMe health log, or SMART's failure
  prediction); a disk that gives none is 'Unknown', never guessed. A disk also carries
  IsLiberNtStick: $true when it holds the LiberNT start CD (Get-IanitorStickDisks refuses it as the IanitorPE stick).

  On Windows (and WinPE with the Storage module) this file defines NOTHING. IANITOR_STORAGE_STANDIN=1 forces it (tests).
  PURE LIBRARY: dot-source it at the top level of a script. PowerShell 5.1 and 7, ASCII only. IanitorCommon.ps1 and
  IanitorDiskShared.ps1 load it from beside themselves.
  Ships at X:\Windows\Web\Ianitor\ beside IanitorDiskShared.ps1 (in the repo: owntools\).
#>

if (Get-Command Test-IanitorStorageStandIn -ErrorAction SilentlyContinue) { return }   # loaded already

function Test-IanitorStorageStandIn {
    # $true when this file's Get-Disk & co. are the ones in use (no Storage module, or forced for a test)
    $c = Get-Command Get-Disk -ErrorAction SilentlyContinue
    return [bool]($c -and $c.CommandType -eq 'Function' -and $c.ScriptBlock -and ([string]$c.ScriptBlock) -match 'IanitorStandIn')
}

$script:IssWanted = ($env:IANITOR_STORAGE_STANDIN -eq '1')
if (-not $script:IssWanted) {
    # quick first: the Storage module's folder on the module path (a Get-Command search can take seconds in the PE)
    $issHave = $false
    foreach ($mp in @(([string]$env:PSModulePath) -split ';' | Where-Object { $_ })) {
        try { if (Test-Path -LiteralPath (Join-Path $mp 'Storage\Storage.psd1')) { $issHave = $true; break } } catch { }
    }
    if (-not $issHave) { $issHave = [bool](Get-Command Get-Disk -CommandType Cmdlet, Function -ErrorAction SilentlyContinue) }
    $script:IssWanted = -not $issHave
}
$script:IssCache = $null
$script:IssCacheAt = [datetime]::MinValue
$script:IssApi = $null

function Initialize-IssNative {
    # CreateFileW + DeviceIoControl, bound with Reflection.Emit (no C# compiler needed)
    if ($script:IssApi) { return $script:IssApi }
    $have = [AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq 'IanitorStandInNative' } | Select-Object -First 1
    if ($have) { $script:IssApi = $have.GetType('IssNative'); return $script:IssApi }
    $ab = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly((New-Object System.Reflection.AssemblyName 'IanitorStandInNative'), [System.Reflection.Emit.AssemblyBuilderAccess]::Run)
    $tb = $ab.DefineDynamicModule('IanitorStandInNative').DefineType('IssNative', 'Public, Class, Sealed')
    $m = $tb.DefinePInvokeMethod('CreateFileW', 'kernel32.dll', [Reflection.MethodAttributes]'Public, Static, PinvokeImpl',
        [Reflection.CallingConventions]::Standard, [Microsoft.Win32.SafeHandles.SafeFileHandle],
        [Type[]]@([string], [uint32], [uint32], [IntPtr], [uint32], [uint32], [IntPtr]),
        [Runtime.InteropServices.CallingConvention]::Winapi, [Runtime.InteropServices.CharSet]::Unicode)
    $m.SetImplementationFlags('PreserveSig')
    $m = $tb.DefinePInvokeMethod('DeviceIoControl', 'kernel32.dll', [Reflection.MethodAttributes]'Public, Static, PinvokeImpl',
        [Reflection.CallingConventions]::Standard, [bool],
        [Type[]]@([Microsoft.Win32.SafeHandles.SafeFileHandle], [uint32], [IntPtr], [uint32], [byte[]], [uint32], [uint32[]], [IntPtr]),
        [Runtime.InteropServices.CallingConvention]::Winapi, [Runtime.InteropServices.CharSet]::Unicode)
    $m.SetImplementationFlags('PreserveSig')
    $script:IssApi = $tb.CreateType()
    return $script:IssApi
}

function Open-IssDevice([string]$Path, [switch]$Write) {
    # READ ONLY (GENERIC_READ) unless -Write (the writing commands below); share read + write, OPEN_EXISTING. -> @{ H = the handle; S = one FileStream over it, made
    # on the first read and kept (a second stream on the same handle would close it when the first is collected) }, or
    # $null when it cannot be opened. Close-IssDevice ends both.
    try {
        $api = Initialize-IssNative
        $h = $api::CreateFileW($Path, [uint32]$(if ($Write) { 3221225472 } else { 2147483648 }), [uint32]3, [IntPtr]::Zero, [uint32]3, [uint32]0, [IntPtr]::Zero)
        if (-not $h -or $h.IsInvalid) { return $null }
        return @{ H = $h; S = $null }
    } catch { return $null }
}

function Close-IssDevice($Dev) {
    if (-not $Dev) { return }
    try { if ($Dev.S) { $Dev.S.Dispose() } } catch { }
    try { $Dev.H.Dispose() } catch { }
}

function Invoke-IssIoctl($Dev, [uint32]$Code, [int]$OutSize, [byte[]]$InBytes = @()) {
    # -> the output bytes, or $null when the call failed
    $in = [IntPtr]::Zero
    try {
        $api = Initialize-IssNative
        if ($InBytes.Length) { $in = [Runtime.InteropServices.Marshal]::AllocHGlobal($InBytes.Length); [Runtime.InteropServices.Marshal]::Copy($InBytes, 0, $in, $InBytes.Length) }
        $out = New-Object byte[] $OutSize
        $ret = [uint32[]]@(0)
        $ok = $api::DeviceIoControl($Dev.H, $Code, $in, [uint32]$InBytes.Length, $out, [uint32]$OutSize, $ret, [IntPtr]::Zero)
        if (-not $ok) { return $null }
        return , $out
    } catch { return $null } finally { [Runtime.InteropServices.Marshal]::FreeHGlobal($in) }
}

# STORAGE_BUS_TYPE, in the words of Windows' Get-Disk
$script:IssBus = @{ 1 = 'SCSI'; 2 = 'ATAPI'; 3 = 'ATA'; 4 = '1394'; 5 = 'SSA'; 6 = 'Fibre Channel'; 7 = 'USB'; 8 = 'RAID'; 9 = 'iSCSI'; 10 = 'SAS'
    11 = 'SATA'; 12 = 'SD'; 13 = 'MMC'; 15 = 'File Backed Virtual'; 16 = 'Storage Spaces'; 17 = 'NVMe' }

function Get-IssBus($Dev, $Cim) {
    # the disk's own answer first: LiberNT's Win32_DiskDrive says SCSI for an NVMe disk (21 Dec 2026).
    # IOCTL_STORAGE_QUERY_PROPERTY with zeros = the device descriptor; BusType is the DWORD at 28
    $x = Invoke-IssIoctl $Dev ([uint32]0x002D1400) 1024 (New-Object byte[] 12)
    if ($x) { $name = $script:IssBus[[BitConverter]::ToInt32($x, 28)]; if ($name) { return $name } }
    if ($Cim) { switch ([string]$Cim.InterfaceType) { 'USB' { return 'USB' } 'SCSI' { return 'SCSI' } 'IDE' { return 'ATA' } '1394' { return '1394' } } }
    return 'Unknown'
}

function ConvertFrom-IssNvmeLog([byte[]]$Log) {
    # the NVMe health log (page 2): 0 warning bits, 1 temperature in kelvin, 5 life used in %, 128 hours of use
    $bits = $Log[0]; $used = [int]$Log[5]; $kelvin = [int][BitConverter]::ToUInt16($Log, 1)
    # bit 2 = the disk calls itself unreliable, bit 3 = it only allows reading; the others are warnings (spare blocks low, too hot, ...)
    $health = $(if ($bits -band 0x0C) { 'Unhealthy' } elseif ($bits -or $used -ge 100) { 'Warning' } else { 'Healthy' })
    return @{ Health = $health; Temperature = $(if ($kelvin) { $kelvin - 273 }); PowerOnHours = [BitConverter]::ToUInt64($Log, 128); Wear = $used }
}

function ConvertFrom-IssSmart([byte[]]$Answer) {
    # STORAGE_PREDICT_FAILURE: a DWORD that is not 0 when the disk predicts its own failure, then the SMART table: from byte 2
    # 30 entries of 12 bytes (id at 0, raw value at 5). 9 = hours of use, 194 = temperature
    $r = @{ Health = $(if ([BitConverter]::ToUInt32($Answer, 0)) { 'Unhealthy' } else { 'Healthy' }); Temperature = $null; PowerOnHours = $null; Wear = $null }
    for ($o = 6; $o -lt 366; $o += 12) {
        if ($Answer[$o] -eq 9) { $r.PowerOnHours = [BitConverter]::ToUInt32($Answer, $o + 5) -band 0xFFFFFF }   # some disks count minutes in the byte above
        elseif ($Answer[$o] -eq 194 -and $Answer[$o + 5]) { $r.Temperature = [int]$Answer[$o + 5] }
    }
    return $r
}

function Get-IssHealth($Dev, [string]$Bus) {
    # the disk's own health answer, or $null. Both requests only read and work on a read-only handle.
    if ($Bus -eq 'NVMe') {
        # IOCTL_STORAGE_QUERY_PROPERTY, StorageDeviceProtocolSpecificProperty (50): protocol 3 = NVMe, data type 2 = log page,
        # page 2, sub-value 0, data at 40 bytes, 512 bytes of it; then four fields of 0. The log is at 48 in the answer.
        $ask = New-Object byte[] 48; $o = 0
        foreach ($v in 50, 0, 3, 2, 2, 0, 40, 512) { [BitConverter]::GetBytes([int]$v).CopyTo($ask, $o); $o += 4 }
        $x = Invoke-IssIoctl $Dev ([uint32]0x002D1400) 560 $ask
        if (-not $x) { return $null }
        $log = New-Object byte[] 512; [Array]::Copy($x, 48, $log, 0, 512)
        return (ConvertFrom-IssNvmeLog $log)
    }
    $x = Invoke-IssIoctl $Dev ([uint32]0x002D1100) 516      # IOCTL_STORAGE_PREDICT_FAILURE
    if (-not $x) { return $null }
    return (ConvertFrom-IssSmart $x)
}

function Read-IssBytes($Dev, [long]$Offset, [int]$Length, [int]$Sector) {
    # whole sectors only (a raw disk refuses anything else); -> exactly $Length bytes, or $null
    if ($Sector -le 0) { $Sector = 512 }
    try {
        $start = [long]([math]::Floor($Offset / $Sector)) * $Sector
        $end = [long]([math]::Ceiling(($Offset + $Length) / $Sector)) * $Sector
        $buf = New-Object byte[] ([int]($end - $start))
        if (-not $Dev.S) { $Dev.S = New-Object System.IO.FileStream($Dev.H, [System.IO.FileAccess]::Read, 1, $false) }
        $fs = $Dev.S
        $fs.Position = $start
        $got = 0
        while ($got -lt $buf.Length) { $n = $fs.Read($buf, $got, $buf.Length - $got); if ($n -le 0) { break }; $got += $n }
        if ($got -lt ($Offset - $start + $Length)) { return $null }
        $res = New-Object byte[] $Length
        [Array]::Copy($buf, [int]($Offset - $start), $res, 0, $Length)
        return , $res
    } catch { return $null }
}

function Get-IssGuidText([byte[]]$B, [int]$O) {
    $g = New-Object byte[] 16; [Array]::Copy($B, $O, $g, 0, 16)
    return ('{' + ([Guid]::new($g)).ToString().ToLowerInvariant() + '}')
}

$script:IssGptEsp = '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'
$script:IssGptMsr = '{e3c9e316-0b5c-4db8-817d-f92df00215ae}'
$script:IssGptData = '{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}'
$script:IssGptRec = '{de94bba4-06d1-4d40-a16a-bfd50179d6ac}'

function Read-IssTable($Handle, [long]$Size, [int]$Sector) {
    # @{ Style = GPT|MBR|RAW; Guid; Signature; Parts = @( @{ Number; Offset; Size; GptType; MbrType; Guid; Active; Attr; Logical } ) }
    $r = @{ Style = 'RAW'; Guid = $null; Signature = $null; Parts = @() }
    $head = Read-IssBytes $Handle 0 ([int](2 * $Sector)) $Sector
    if (-not $head) { return $r }
    $mbrOk = ($head[510] -eq 0x55 -and $head[511] -eq 0xAA)
    $gptHdr = ([Text.Encoding]::ASCII.GetString($head, $Sector, 8) -eq 'EFI PART')
    $protective = $false
    if ($mbrOk) { for ($e = 0; $e -lt 4; $e++) { if ($head[446 + 16 * $e + 4] -eq 0xEE) { $protective = $true } } }
    $hb = $null; $ho = 0
    if ($gptHdr) { $hb = $head; $ho = $Sector }
    elseif ($protective -and $Size -gt $Sector) {
        $last = Read-IssBytes $Handle ($Size - $Sector) $Sector $Sector
        if ($last -and [Text.Encoding]::ASCII.GetString($last, 0, 8) -eq 'EFI PART') { $hb = $last; $ho = 0 }
    }
    if ($hb) {
        $r.Style = 'GPT'
        $r.Guid = Get-IssGuidText $hb ($ho + 56)
        $entLba = [BitConverter]::ToUInt64($hb, $ho + 72)
        $n = [BitConverter]::ToUInt32($hb, $ho + 80); $es = [BitConverter]::ToUInt32($hb, $ho + 84)
        if ($es -lt 128 -or $es -gt 4096 -or $n -gt 4096) { return $r }
        $ent = Read-IssBytes $Handle ([long]$entLba * $Sector) ([int]($n * $es)) $Sector
        if (-not $ent) { return $r }
        $num = 0
        for ($i = 0; $i -lt $n; $i++) {
            $o = [int]($i * $es)
            $type = Get-IssGuidText $ent $o
            if ($type -eq '{00000000-0000-0000-0000-000000000000}') { continue }
            $first = [BitConverter]::ToUInt64($ent, $o + 32); $lastL = [BitConverter]::ToUInt64($ent, $o + 40)
            $num++
            $r.Parts += @{ Number = $num; Offset = [long]$first * $Sector; Size = [long]($lastL - $first + 1) * $Sector; GptType = $type
                MbrType = $null; Guid = (Get-IssGuidText $ent ($o + 16)); Active = $false; Attr = [BitConverter]::ToUInt64($ent, $o + 48); Logical = $false }
        }
        return $r
    }
    if (-not $mbrOk) { return $r }
    $r.Style = 'MBR'; $r.Signature = [BitConverter]::ToUInt32($head, 440)
    $num = 0; $ext = $null
    for ($e = 0; $e -lt 4; $e++) {
        $o = 446 + 16 * $e; $ty = [int]$head[$o + 4]
        $lba = [BitConverter]::ToUInt32($head, $o + 8); $cnt = [BitConverter]::ToUInt32($head, $o + 12)
        if ($ty -eq 0 -or $cnt -eq 0) { continue }
        $num++
        $p = @{ Number = $num; Offset = [long]$lba * $Sector; Size = [long]$cnt * $Sector; GptType = $null; MbrType = $ty; Guid = $null
            Active = ($head[$o] -eq 0x80); Attr = 0; Logical = $false }
        $r.Parts += $p
        if (@(0x05, 0x0F, 0x85) -contains $ty -and -not $ext) { $ext = $p }
    }
    if ($ext) {
        # the logical partitions: a chain of EBRs, each with one partition (relative to this EBR) and a link (relative
        # to the extended partition's start). At most 128, so a looping chain cannot hang the list.
        $base = [long]$ext.Offset; $ebr = $base
        for ($k = 0; $k -lt 128; $k++) {
            $b = Read-IssBytes $Handle $ebr $Sector $Sector
            if (-not $b -or $b[510] -ne 0x55 -or $b[511] -ne 0xAA) { break }
            $ty = [int]$b[446 + 4]; $lba = [BitConverter]::ToUInt32($b, 446 + 8); $cnt = [BitConverter]::ToUInt32($b, 446 + 12)
            if ($ty -ne 0 -and $cnt -ne 0) {
                $num++
                $r.Parts += @{ Number = $num; Offset = $ebr + [long]$lba * $Sector; Size = [long]$cnt * $Sector; GptType = $null; MbrType = $ty
                    Guid = $null; Active = $false; Attr = 0; Logical = $true }
            }
            $nl = [BitConverter]::ToUInt32($b, 462 + 8)
            if ([int]$b[462 + 4] -eq 0 -or $nl -eq 0) { break }
            $ebr = $base + [long]$nl * $Sector
        }
    }
    return $r
}

function Get-IssPartType($P, [string]$Style) {
    if ($Style -eq 'GPT') {
        switch ($P.GptType) {
            $script:IssGptEsp { return 'System' }
            $script:IssGptMsr { return 'Reserved' }
            $script:IssGptData { return 'Basic' }
            $script:IssGptRec { return 'Recovery' }
            default { return 'Unknown' }
        }
    }
    if ($P.Logical) { return 'Logical' }
    switch ([int]$P.MbrType) {
        0x07 { return 'IFS' }
        0x0B { return 'FAT32' }
        0x0C { return 'FAT32 XINT13' }
        0x0E { return 'XINT13' }
        0x06 { return 'Huge' }
        0x05 { return 'Extended' }
        0x0F { return 'XINT13 Extended' }
        default { return 'Unknown' }
    }
}

function Get-IssLetterMap($Disks) {
    # @{ 'T' = @{ Disk = <n>; Offset = <bytes> or -1; Part = <Windows partition number> or 0 } } for every ready, fixed or
    # removable drive (never a CD or a network drive)
    $map = @{}
    $drives = @()
    try { $drives = @([System.IO.DriveInfo]::GetDrives()) } catch { }
    foreach ($d in $drives) {
        $l = ''
        try { $l = $d.Name.Substring(0, 1).ToUpperInvariant() } catch { continue }
        $dt = [string]$d.DriveType
        if ($dt -ne 'Fixed' -and $dt -ne 'Removable') { continue }
        $h = Open-IssDevice ('\\.\' + $l + ':')
        if (-not $h) { continue }
        try {
            # numbers as [long]: a RAM disk or a device with no disk behind it answers 0xFFFFFFFF (LiberNT's live CD,
            # measured 10 Dec 2026: an [int] cast threw there and the whole disk list failed). One drive that cannot be
            # read is skipped, never the list.
            # IOCTL_VOLUME_GET_VOLUME_DISK_EXTENTS: DWORD count, (pad), then DISK_EXTENT { DWORD disk; (pad); INT64 offset; INT64 length }
            $x = Invoke-IssIoctl $h ([uint32]0x00560000) 256
            if ($x -and [BitConverter]::ToUInt32($x, 0) -ge 1) {
                $dn = [long][BitConverter]::ToUInt32($x, 8)
                if ($dn -lt 1000) { $map[$l] = @{ Disk = [int]$dn; Offset = [long][BitConverter]::ToInt64($x, 16); Part = 0 }; continue }
            }
            # IOCTL_STORAGE_GET_DEVICE_NUMBER: DeviceType, DeviceNumber, PartitionNumber
            $x = Invoke-IssIoctl $h ([uint32]0x002D1080) 12
            if ($x) {
                $dn = [long][BitConverter]::ToUInt32($x, 4); $pn = [long][BitConverter]::ToUInt32($x, 8)
                if ($dn -lt 1000 -and $pn -gt 0 -and $pn -lt 1000) { $map[$l] = @{ Disk = [int]$dn; Offset = -1; Part = [int]$pn }; continue }
            }
            # last way: the volume's first sector, as each partition's first sector
            $first = Read-IssBytes $h 0 512 512
            if ($first) {
                foreach ($dk in $Disks) {
                    foreach ($p in $dk.Table.Parts) {
                        $pb = Read-IssBytes $dk.Handle ([long]$p.Offset) 512 $dk.Sector
                        if ($pb -and [Convert]::ToBase64String($pb) -eq [Convert]::ToBase64String($first)) { $map[$l] = @{ Disk = $dk.Number; Offset = [long]$p.Offset; Part = 0 }; break }
                    }
                    if ($map.ContainsKey($l)) { break }
                }
            }
        } catch { } finally { Close-IssDevice $h }
    }
    return $map
}

function Get-IssFakeDisks {
    # test hook: IANITOR_STORAGE_STANDIN_DISKS = image files (';' between them) read as disks 0, 1, ... instead of the
    # PC's own disks (nothing is ever written to them either)
    return @(([string]$env:IANITOR_STORAGE_STANDIN_DISKS) -split ';' | Where-Object { $_ })
}

function Get-IssState([switch]$Fresh) {
    # every disk, its partitions and the letters, read once and kept 3 s (a window asks Get-Disk and Get-Partition
    # many times in a row)
    if (-not $Fresh -and $script:IssCache -and ((Get-Date) - $script:IssCacheAt).TotalSeconds -lt 3) { return $script:IssCache }
    $cim = @{}
    try {
        foreach ($c in @(Get-CimInstance -ClassName Win32_DiskDrive -ErrorAction Stop)) {
            try {
                if ($null -ne $c.Index -and [long]$c.Index -lt 1000) { $cim[[int]$c.Index] = $c }
                elseif ([string]$c.DeviceID -match '(?i)PHYSICALDRIVE(\d{1,3})$') { $cim[[int]$Matches[1]] = $c }
            } catch { }
        }
    } catch { }
    $disks = @()
    $miss = 0
    $fake = @(Get-IssFakeDisks)
    if ($fake.Count) { $cim = @{} }
    for ($n = 0; $n -lt 32; $n++) {
        if ($fake.Count) { if ($n -ge $fake.Count) { break }; $h = Open-IssDevice $fake[$n] }
        else { $h = Open-IssDevice ('\\.\PhysicalDrive' + $n) }
        if (-not $h) { $miss++; if ($miss -ge 8 -and -not $cim.Count) { break }; continue }
        $miss = 0
        $size = [long]0; $sector = 512
        # IOCTL_DISK_GET_DRIVE_GEOMETRY_EX: DISK_GEOMETRY (24 bytes; BytesPerSector at 20), then INT64 DiskSize
        $g = Invoke-IssIoctl $h ([uint32]0x000700A0) 256
        if ($g) { $sv = [long][BitConverter]::ToUInt32($g, 20); if ($sv -gt 0 -and $sv -le 65536) { $sector = [int]$sv }; $size = [long][BitConverter]::ToInt64($g, 24) }
        if ($sector -le 0 -or $sector -gt 65536) { $sector = 512 }
        if ($size -le 0) {
            $len = Invoke-IssIoctl $h ([uint32]0x0007405C) 8       # IOCTL_DISK_GET_LENGTH_INFO
            if ($len) { $size = [long][BitConverter]::ToInt64($len, 0) }
        }
        $c = $null; if ($cim.ContainsKey($n)) { $c = $cim[$n] }
        if ($size -le 0 -and $c -and $c.Size) { $size = [long]$c.Size }
        if ($size -le 0) { try { if (-not $h.S) { $h.S = New-Object System.IO.FileStream($h.H, [System.IO.FileAccess]::Read, 1, $false) }; $size = [long]$h.S.Length } catch { } }   # an image file (tests)
        if ($c -and $c.BytesPerSector -and -not $g) { try { $sv = [long]$c.BytesPerSector; if ($sv -gt 0 -and $sv -le 65536) { $sector = [int]$sv } } catch { } }
        $table = @{ Style = 'RAW'; Guid = $null; Signature = $null; Parts = @() }
        try { $table = Read-IssTable $h $size $sector } catch { }   # a table that cannot be read: the disk is still listed
        # a stick written as an image keeps the CD's label 32 KB in ("CD001" at byte 1, the name at byte 40)
        $label = Read-IssBytes $h 32768 72 $sector
        $isStart = ($label -and [Text.Encoding]::ASCII.GetString($label, 1, 5) -ceq 'CD001' -and [Text.Encoding]::ASCII.GetString($label, 40, 32).Trim() -eq 'LiberNT')
        $bus = Get-IssBus $h $c
        # IOCTL_DISK_GET_DISK_ATTRIBUTES: the attributes at 8, bit 0 = offline, bit 1 = read-only
        $at = Invoke-IssIoctl $h ([uint32]0x000700F0) 16
        $attr = $(if ($at) { [int]$at[8] } else { 0 })
        $disks += @{ Number = $n; Handle = $h; Size = $size; Sector = $sector; Cim = $c; Bus = $bus; Counters = (Get-IssHealth $h $bus); Table = $table; IsStart = $isStart; Offline = [bool]($attr -band 1); ReadOnly = [bool]($attr -band 2) }
    }
    $letters = @{}
    if (-not $fake.Count) { $letters = Get-IssLetterMap $disks }   # image files (tests) have no drive letters
    foreach ($dk in $disks) { Close-IssDevice $dk.Handle; $dk.Handle = $null }
    $sys = ''; try { $sys = ([string]$env:SystemDrive).Substring(0, 1).ToUpperInvariant() } catch { }
    $outDisks = @(); $outParts = @()
    foreach ($dk in $disks) {
        $c = $dk.Cim
        $model = $(if ($c -and $c.Model) { ([string]$c.Model).Trim() } else { 'Disk ' + $dk.Number })
        $serial = $(if ($c -and $c.SerialNumber) { ([string]$c.SerialNumber).Trim() } else { '' })
        $parts = @()
        foreach ($p in $dk.Table.Parts) {
            $letter = [char]0
            foreach ($k in $letters.Keys) {
                $m = $letters[$k]
                if ($m.Disk -ne $dk.Number) { continue }
                if (($m.Offset -ge 0 -and [long]$m.Offset -eq [long]$p.Offset) -or ($m.Offset -lt 0 -and $m.Part -eq $p.Number)) { $letter = [char]$k }
            }
            $isEsp = ($p.GptType -eq $script:IssGptEsp -or [int]$p.MbrType -eq 0xEF)
            $hidden = ($dk.Table.Style -eq 'GPT' -and (([uint64]$p.Attr -band [uint64]4611686018427387904) -ne 0)) -or ([int]$p.MbrType -eq 0x27)
            $parts += [pscustomobject]@{
                DiskNumber = $dk.Number; PartitionNumber = $p.Number; DriveLetter = $letter; Offset = [long]$p.Offset; Size = [long]$p.Size
                Type = (Get-IssPartType $p $dk.Table.Style); GptType = $p.GptType; MbrType = $(if ($null -ne $p.MbrType) { [uint16]$p.MbrType } else { $null })
                Guid = $p.Guid; IsActive = [bool]$p.Active; IsBoot = ($letter -ne [char]0 -and [string]$letter -eq $sys); IsSystem = ($isEsp -or [bool]$p.Active)
                IsHidden = [bool]$hidden; IsOffline = $false; IsReadOnly = $false; IsShadowCopy = $false; NoDefaultDriveLetter = $false
                AccessPaths = $(if ($letter -ne [char]0) { @([string]$letter + ':\') } else { @() })
                DiskPath = ('\\.\PhysicalDrive' + $dk.Number); OperationalStatus = 'Online'; IanitorStandIn = $true
            }
        }
        $outParts += $parts
        # a stick with the CD's files copied to it has a drive letter instead
        foreach ($l in @($parts | Where-Object { $_.DriveLetter -ne [char]0 } | ForEach-Object { [string]$_.DriveLetter })) {
            if ([System.IO.File]::Exists($l + ':\boot.wim') -and [System.IO.File]::Exists($l + ':\efi\LiberNT\Boot\winload.efi')) { $dk.IsStart = $true }
        }
        $boot = [bool](@($parts | Where-Object { $_.IsBoot }).Count)
        # the largest gap between the partitions, in whole MB from a whole MB (as LiberNT's diskpart places them); a GPT
        # disk keeps its last sectors for the second copy of the table
        $gap = [long]0; $from = [long]1MB
        $end = $(if ($dk.Table.Style -eq 'GPT') { [long]$dk.Size - 16384 - $dk.Sector } else { [long][math]::Min([long]$dk.Size, [long]4294967296 * $dk.Sector) })
        foreach ($p in @($parts | Where-Object { $_.Type -ne 'Logical' } | Sort-Object Offset) + @([pscustomobject]@{ Offset = $end; Size = 0 })) {
            $gap = [math]::Max($gap, [long][math]::Floor([decimal]$p.Offset / 1MB) * 1MB - $from)
            $from = [math]::Max($from, [long][math]::Ceiling([decimal]($p.Offset + $p.Size) / 1MB) * 1MB)
        }
        $outDisks += [pscustomobject]@{
            Number = $dk.Number; FriendlyName = $model; Model = $model; SerialNumber = $serial; Manufacturer = ''; FirmwareVersion = ''
            Size = [uint64]$dk.Size; AllocatedSize = [uint64]((@($parts | ForEach-Object { [long]$_.Size }) | Measure-Object -Sum).Sum)
            PartitionStyle = $dk.Table.Style; Guid = $dk.Table.Guid; Signature = $dk.Table.Signature; BusType = $dk.Bus
            UniqueId = $(if ($dk.Table.Guid) { $dk.Table.Guid } elseif ($serial) { $serial } else { 'PhysicalDrive' + $dk.Number + ':' + $dk.Size })
            IsOffline = $dk.Offline; OfflineReason = $null; IsReadOnly = $dk.ReadOnly; IsSystem = $boot; IsBoot = $boot; IsClustered = $false
            OperationalStatus = $(if ($dk.Offline) { 'Offline' } else { 'Online' }); HealthStatus = $(if ($dk.Counters) { $dk.Counters.Health } else { 'Unknown' }); Counters = $dk.Counters; NumberOfPartitions = $parts.Count
            LargestFreeExtent = [uint64]$(if ($dk.Table.Style -eq 'RAW') { 0 } else { $gap })
            LogicalSectorSize = [uint32]$dk.Sector; PhysicalSectorSize = [uint32]$dk.Sector; ProvisioningType = 'Fixed'
            IsLiberNtStick = $dk.IsStart; Location = ''; Path = ('\\.\PhysicalDrive' + $dk.Number); MediaType = 'Unspecified'; IanitorStandIn = $true
        }
    }
    $script:IssCache = @{ Disks = $outDisks; Parts = $outParts }
    $script:IssCacheAt = Get-Date
    return $script:IssCache
}

function Stop-IssNoCommand([string]$Name) {
    # the writing commands LiberNT has nothing for: change nothing, say so plainly (2600B)
    throw ('There is no ' + $Name + ' command on this system (it has no Windows Storage module), so nothing was changed.')
}

if ($script:IssWanted) {

function Get-Disk {
    # IanitorStandIn (2600B): read by Ianitor, see IanitorStorageStandIn.ps1
    [CmdletBinding()]
    param([Parameter(Position = 0)][uint32[]]$Number, [string[]]$UniqueId, [string[]]$FriendlyName, [string[]]$SerialNumber,
          [Parameter(ValueFromPipeline = $true)]$InputObject)
    process {
        $all = @((Get-IssState).Disks)
        if ($InputObject -and $null -ne $InputObject.DiskNumber) { $Number = @([uint32]$InputObject.DiskNumber) }
        $hit = $all
        if ($null -ne $Number) { $hit = @($hit | Where-Object { $Number -contains [uint32]$_.Number }) }
        if ($null -ne $UniqueId) { $hit = @($hit | Where-Object { $UniqueId -contains $_.UniqueId }) }
        if ($null -ne $FriendlyName) { $hit = @($hit | Where-Object { $n = $_.FriendlyName; @($FriendlyName | Where-Object { $n -like $_ }).Count }) }
        if ($null -ne $SerialNumber) { $hit = @($hit | Where-Object { $SerialNumber -contains $_.SerialNumber }) }
        if (($null -ne $Number -or $null -ne $UniqueId -or $null -ne $FriendlyName -or $null -ne $SerialNumber) -and -not $hit.Count) {
            Write-Error ('No MSFT_Disk objects found (Ianitor''s stand-in for Get-Disk; this system has no Storage module).') -Category ObjectNotFound
            return
        }
        $hit
    }
}

function Get-Partition {
    # IanitorStandIn (2600B): read by Ianitor, see IanitorStorageStandIn.ps1
    [CmdletBinding()]
    param([uint32[]]$DiskNumber, [uint32[]]$PartitionNumber, [char[]]$DriveLetter, [uint64]$Offset,
          [Parameter(ValueFromPipeline = $true)]$InputObject)
    process {
        $all = @((Get-IssState).Parts)
        if ($InputObject -and $null -ne $InputObject.Number -and $null -eq $InputObject.PartitionNumber) { $DiskNumber = @([uint32]$InputObject.Number) }
        $hit = $all
        if ($null -ne $DiskNumber) { $hit = @($hit | Where-Object { $DiskNumber -contains [uint32]$_.DiskNumber }) }
        if ($null -ne $PartitionNumber) { $hit = @($hit | Where-Object { $PartitionNumber -contains [uint32]$_.PartitionNumber }) }
        if ($null -ne $DriveLetter) {
            $want = @($DriveLetter | ForEach-Object { ([string]$_).ToUpperInvariant() })
            $hit = @($hit | Where-Object { $_.DriveLetter -ne [char]0 -and $want -contains ([string]$_.DriveLetter).ToUpperInvariant() })
        }
        if ($PSBoundParameters.ContainsKey('Offset')) { $hit = @($hit | Where-Object { [uint64]$_.Offset -eq $Offset }) }
        if (($null -ne $DiskNumber -or $null -ne $PartitionNumber -or $null -ne $DriveLetter -or $PSBoundParameters.ContainsKey('Offset')) -and -not $hit.Count) {
            Write-Error ('No MSFT_Partition objects found (Ianitor''s stand-in for Get-Partition; this system has no Storage module).') -Category ObjectNotFound
            return
        }
        $hit
    }
}

function Get-Volume {
    # IanitorStandIn (2600B): the lettered volumes, from [IO.DriveInfo]; see IanitorStorageStandIn.ps1
    [CmdletBinding()]
    param([Parameter(Position = 0)][char[]]$DriveLetter, [string[]]$FileSystemLabel, [string[]]$UniqueId,
          [Parameter(ValueFromPipeline = $true)]$InputObject)
    process {
        $letters = $DriveLetter
        if ($InputObject) {
            if ($InputObject.DriveLetter -and [char]$InputObject.DriveLetter -ne [char]0) { $letters = @([char]$InputObject.DriveLetter) }
            else { return }      # a partition with no letter: not read here
        }
        $out = @()
        $drives = @(); try { $drives = @([System.IO.DriveInfo]::GetDrives()) } catch { }
        foreach ($d in $drives) {
            $l = $d.Name.Substring(0, 1).ToUpperInvariant()
            if ($letters -and -not (@($letters | ForEach-Object { ([string]$_).ToUpperInvariant() }) -contains $l)) { continue }
            $dt = [string]$d.DriveType
            if ($dt -eq 'Network' -or $dt -eq 'NoRootDirectory' -or $dt -eq 'Unknown') { continue }
            $fs = ''; $label = ''; $size = [uint64]0; $free = [uint64]0
            try { if ($d.IsReady) { $fs = [string]$d.DriveFormat; $label = [string]$d.VolumeLabel; $size = [uint64]$d.TotalSize; $free = [uint64]$d.AvailableFreeSpace } } catch { }
            $out += [pscustomobject]@{
                DriveLetter = [char]$l; FileSystem = $fs; FileSystemType = $fs; FileSystemLabel = $label; Size = $size; SizeRemaining = $free
                DriveType = $(switch ($dt) { 'CDRom' { 'CD-ROM' } 'Ram' { 'Fixed' } default { $dt } }); HealthStatus = 'Unknown'
                OperationalStatus = 'OK'; Path = ('\\.\' + $l + ':'); UniqueId = ('\\.\' + $l + ':'); IanitorStandIn = $true
            }
        }
        if ($FileSystemLabel) { $out = @($out | Where-Object { $FileSystemLabel -contains $_.FileSystemLabel }) }
        if ($UniqueId) { $out = @($out | Where-Object { $UniqueId -contains $_.UniqueId }) }
        if (($letters -or $FileSystemLabel -or $UniqueId) -and -not $out.Count -and -not $InputObject) {
            Write-Error ('No MSFT_Volume objects found (Ianitor''s stand-in for Get-Volume; this system has no Storage module).') -Category ObjectNotFound
            return
        }
        $out
    }
}

function Get-PhysicalDisk {
    # IanitorStandIn (2600B): one per disk of Get-Disk's stand-in; the media type is not known here
    [CmdletBinding()]
    param([string[]]$DeviceNumber, [string[]]$SerialNumber, [Parameter(ValueFromPipeline = $true)]$InputObject)
    process {
        foreach ($d in @((Get-IssState).Disks)) {
            if ($null -ne $DeviceNumber -and -not ($DeviceNumber -contains [string]$d.Number)) { continue }
            if ($null -ne $SerialNumber -and -not ($SerialNumber -contains $d.SerialNumber)) { continue }
            [pscustomobject]@{
                DeviceId = [string]$d.Number; FriendlyName = $d.FriendlyName; Model = $d.Model; SerialNumber = $d.SerialNumber
                MediaType = 'Unspecified'; BusType = $d.BusType; Size = $d.Size; HealthStatus = $d.HealthStatus; OperationalStatus = 'Unknown'; Counters = $d.Counters
                SpindleSpeed = $null; CanPool = $false; LogicalSectorSize = $d.LogicalSectorSize; PhysicalSectorSize = $d.PhysicalSectorSize
                PhysicalLocation = ''; IanitorStandIn = $true
            }
        }
    }
}

function Get-StorageReliabilityCounter {
    # IanitorStandIn: temperature, hours of use and wear, for a disk of Get-PhysicalDisk that gave them
    [CmdletBinding()] param([Parameter(ValueFromPipeline = $true)]$InputObject)
    process {
        $c = $InputObject.Counters
        if ($c) { [pscustomobject]@{ DeviceId = $InputObject.DeviceId; Temperature = $c.Temperature; PowerOnHours = $c.PowerOnHours; Wear = $c.Wear; IanitorStandIn = $true } }
    }
}

function Update-HostStorageCache {
    # IanitorStandIn: the stand-in reads afresh; this only drops its 3-second cache
    [CmdletBinding()] param()
    $script:IssCache = $null
}

function Lock-IssVolume([string]$Letter) {
    # -> the volume, locked and dismounted until Close-IssDevice. Locking saves what is still in memory, and fails when a
    # program has a file open on it
    $v = Open-IssDevice ('\\.\' + $Letter + ':') -Write
    if (-not $v -or $null -eq (Invoke-IssIoctl $v ([uint32]0x00090018) 0)) {   # FSCTL_LOCK_VOLUME
        Close-IssDevice $v
        throw ($Letter + ': is in use. Close the windows and programs that use it, then try again.')
    }
    [void](Invoke-IssIoctl $v ([uint32]0x00090020) 0)   # FSCTL_DISMOUNT_VOLUME
    return $v
}

function Set-Disk {
    # IanitorStandIn: offline or online, read-only or writable, until the next restart
    [CmdletBinding()]
    param([Parameter(Mandatory = $true, Position = 0)][uint32]$Number, [Nullable[bool]]$IsOffline, [Nullable[bool]]$IsReadOnly)
    $fake = @(Get-IssFakeDisks)
    $path = $(if ($fake.Count) { $fake[$Number] } else { '\\.\PhysicalDrive' + $Number })
    $what = $(if ($IsOffline) { 'offline' } elseif ($null -ne $IsOffline) { 'online' } elseif ($IsReadOnly) { 'read-only' } else { 'writable' })
    $in = New-Object byte[] 40   # SET_DISK_ATTRIBUTES: the size at 0, Persist at 4 (LiberNT refuses it), the new bits at 8, which bits at 16
    $in[0] = 40
    if ($null -ne $IsOffline) { $in[16] = 1; if ($IsOffline) { $in[8] = 1 } }
    if ($null -ne $IsReadOnly) { $in[16] = $in[16] -bor 2; if ($IsReadOnly) { $in[8] = $in[8] -bor 2 } }
    $volumes = @(); $disk = $null
    try {
        if ($IsOffline) {
            $now = Get-IssState -Fresh
            if (@($now.Disks | Where-Object { $_.Number -eq $Number -and $_.IsBoot }).Count) { throw ('This system is running from disk ' + $Number + ', so it stays online.') }
            foreach ($p in @($now.Parts | Where-Object { $_.DiskNumber -eq $Number -and $_.DriveLetter -ne [char]0 })) { $volumes += Lock-IssVolume ([string]$p.DriveLetter) }
        }
        $disk = Open-IssDevice $path -Write
        if ($disk -and $null -ne $IsOffline -and -not $IsOffline) {
            # LiberNT keeps the partition table in memory, and writes that copy back when another disk has the same ID:
            # IOCTL_DISK_UPDATE_PROPERTIES + IOCTL_DISK_GET_DRIVE_LAYOUT_EX make it read what is on the disk now
            [void](Invoke-IssIoctl $disk ([uint32]0x00070140) 0)
            [void](Invoke-IssIoctl $disk ([uint32]0x00070050) 65536)
        }
        if (-not $disk -or $null -eq (Invoke-IssIoctl $disk ([uint32]0x0007C0F4) 0 $in)) { throw ('This system did not take disk ' + $Number + ' ' + $what + '.') }
    } finally {
        foreach ($v in $volumes) { Close-IssDevice $v }
        Close-IssDevice $disk
        $script:IssCache = $null
    }
    if ($IsOffline) {
        # the volumes go a moment after the disk
        for ($i = 0; $i -lt 20 -and @((Get-IssState -Fresh).Parts | Where-Object { $_.DiskNumber -eq $Number -and $_.DriveLetter -ne [char]0 }).Count; $i++) { Start-Sleep -Milliseconds 500 }
        if ($i -eq 20) { throw ('Disk ' + $Number + ' is offline, but its volumes are still open.') }
    }
}

function Initialize-Disk {
    # IanitorStandIn: a new, empty partition table on a disk that has none
    [CmdletBinding()]
    param([Parameter(Mandatory = $true, Position = 0)][uint32]$Number, [ValidateSet('GPT', 'MBR')][string]$PartitionStyle = 'GPT')
    $d = @((Get-IssState -Fresh).Disks | Where-Object { $_.Number -eq $Number })[0]
    if (-not $d) { throw ('Disk ' + $Number + ' is not there.') }
    if ($d.PartitionStyle -ne 'RAW') { throw ('Disk ' + $Number + ' already has a partition table, so nothing was changed.') }
    $in = New-Object byte[] 24   # CREATE_DISK: the style at 0 (0 MBR, 1 GPT), then the MBR signature, or the disk GUID and the number of entries
    $id = [Guid]::NewGuid().ToByteArray()
    if ($PartitionStyle -eq 'GPT') { $in[0] = 1; [Array]::Copy($id, 0, $in, 4, 16); $in[20] = 128 } else { [Array]::Copy($id, 0, $in, 4, 4) }
    $disk = Open-IssDevice $d.Path -Write
    try { $ok = ($disk -and $null -ne (Invoke-IssIoctl $disk ([uint32]0x0007C058) 0 $in)) } finally { Close-IssDevice $disk }   # IOCTL_DISK_CREATE_DISK
    if (-not $ok -or @((Get-IssState -Fresh).Disks | Where-Object { $_.Number -eq $Number })[0].PartitionStyle -ne $PartitionStyle) { throw ('This system could not write a partition table on disk ' + $Number + '.') }
}

function Invoke-IssDiskpart([string[]]$Lines) {
    $exe = Join-Path $env:SystemRoot 'System32\diskpart.exe'
    if (-not (Test-Path -LiteralPath $exe)) { throw 'This system has no diskpart, so nothing was changed.' }
    $f = [IO.Path]::GetTempFileName()
    try { [IO.File]::WriteAllLines($f, $Lines, (New-Object Text.ASCIIEncoding)); [void](& $exe /s $f) } finally { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }
}

function New-Partition {
    # IanitorStandIn: one partition in the largest free space, with a drive letter (LiberNT gives every new one a letter)
    [CmdletBinding()]
    param([Parameter(Mandatory = $true, Position = 0)][uint32]$DiskNumber, [switch]$UseMaximumSize, [switch]$AssignDriveLetter)
    $now = Get-IssState -Fresh
    $d = @($now.Disks | Where-Object { $_.Number -eq $DiskNumber })[0]
    if (-not $d -or $d.LargestFreeExtent -lt 1MB) { throw ('Disk ' + $DiskNumber + ' has no free space for a partition, so nothing was changed.') }
    $old = @($now.Parts | Where-Object { $_.DiskNumber -eq $DiskNumber } | ForEach-Object { $_.Offset })
    # diskpart takes the first gap that is large enough, so the size of the largest gap picks that one
    Invoke-IssDiskpart @(('select disk ' + $DiskNumber), ('create partition primary size=' + [long]($d.LargestFreeExtent / 1MB) + $(if ($d.PartitionStyle -eq 'MBR') { ' id=07' } else { '' })))
    for ($i = 0; $i -lt 20; $i++) {
        $np = @((Get-IssState -Fresh).Parts | Where-Object { $_.DiskNumber -eq $DiskNumber -and $old -notcontains $_.Offset })[0]
        if ($np -and $np.DriveLetter -ne [char]0) { return $np }
        Start-Sleep -Milliseconds 500
    }
    if ($np) { throw ('The partition on disk ' + $DiskNumber + ' was made, but this system gave it no drive letter, so it is not formatted.') }
    throw ('This system could not make a partition on disk ' + $DiskNumber + '.')
}

function Format-Volume {
    # IanitorStandIn: a quick format of a partition that has a drive letter
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)]$Partition, [string]$FileSystem = 'NTFS', [string]$NewFileSystemLabel = '', [switch]$Confirm)
    $l = ([string]$Partition.DriveLetter).Trim([char]0)
    if (-not $l) { throw 'This partition has no drive letter, and this system can only format one that has. Nothing was changed.' }
    if ($Partition.IsBoot) { throw ('This system is running from ' + $l + ':, so it is not formatted.') }
    $v = Lock-IssVolume $l
    try { $old = [string](Read-IssBytes $v 0 512 4096) } finally { Close-IssDevice $v }
    Invoke-IssDiskpart @(('select volume ' + $l), ('format fs=' + $FileSystem + ' quick'))
    # a format writes a new serial number into the first sector
    $v = Open-IssDevice ('\\.\' + $l + ':')
    try { $new = [string](Read-IssBytes $v 0 512 4096) } finally { Close-IssDevice $v }
    $vol = Get-Volume -DriveLetter $l
    if (-not $new -or $new -eq $old -or $vol.FileSystem -ne $FileSystem) { throw ($l + ': could not be formatted as ' + $FileSystem + '.') }
    if ($NewFileSystemLabel) { ([IO.DriveInfo]$l).VolumeLabel = $NewFileSystemLabel }   # diskpart would keep the quotes around a label with a space
    Get-Volume -DriveLetter $l
}

# the other writing commands Ianitor uses: plain functions (any parameters, so the message below is what the button shows)
function Remove-Partition { Stop-IssNoCommand 'Remove-Partition' }
function Resize-Partition { Stop-IssNoCommand 'Resize-Partition' }
function Set-Partition { Stop-IssNoCommand 'Set-Partition' }
function Add-PartitionAccessPath { Stop-IssNoCommand 'Add-PartitionAccessPath' }
function Remove-PartitionAccessPath { Stop-IssNoCommand 'Remove-PartitionAccessPath' }
function Get-PartitionSupportedSize { Stop-IssNoCommand 'Get-PartitionSupportedSize' }
function Mount-DiskImage { Stop-IssNoCommand 'Mount-DiskImage' }
function Dismount-DiskImage { Stop-IssNoCommand 'Dismount-DiskImage' }
function Get-DiskImage { Stop-IssNoCommand 'Get-DiskImage' }

}
