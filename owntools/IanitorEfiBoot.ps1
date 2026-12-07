# PURE LIBRARY - dot-source this (defines functions, runs no UI).
#
# IanitorEfiBoot.ps1 - the PC's UEFI firmware boot entries (Boot####, BootOrder, BootCurrent, BootNext, Timeout):
# read, decode, judge and plan changes. What efibootmgr shows on Linux; the logic is ported (EFI_LOAD_OPTION and
# device paths are the UEFI spec, chapters 3 and 10), not the GPL code. Decisions 550C-556A (2 Dec 2026).
#
# READ-ONLY: this file never writes a firmware variable. Reading goes through IanitorUefiVars.ps1 (Read-UvVariable,
# shared with Hardware's Secure Boot check); writing is in IanitorUefiWrite.ps1 (550C: bcdedit for order / next /
# delete, our own write only for turn off/on and restore). It writes files only for the backups on the stick (555B).
# Needs IanitorUefiVars.ps1 dot-sourced first for live reads; parsing and planning work without it (tests).
#
# ASCII only.

$PSDefaultParameterValues['ConvertFrom-Json:DateKind'] = 'String'   # PowerShell 7 turns ISO times in JSON into DateTime; keep them as text, as 5.1 does (5.1 ignores this)
$script:EbGlobalGuid = '{8BE4DF61-93CA-11D2-AA0D-00E098032B8C}'
$script:EbEspGuid = 'c12a7328-f81f-11d2-ba4b-00a0c93ec93b'
$script:EbNative = $null

# ------------------------------------------------------------------ small byte helpers --------------------------------

function ConvertTo-EbHex([byte[]]$Bytes) {
    if (-not $Bytes) { return '' }
    return [BitConverter]::ToString($Bytes).Replace('-', '')
}

function ConvertFrom-EbHex([string]$Hex) {
    if (-not $Hex) { return , (New-Object byte[] 0) }
    $b = New-Object byte[] ($Hex.Length / 2)
    for ($i = 0; $i -lt $b.Length; $i++) { $b[$i] = [Convert]::ToByte($Hex.Substring($i * 2, 2), 16) }
    return , $b
}

function Get-EbSlice([byte[]]$Bytes, [int]$Offset, [int]$Count) {
    $s = New-Object byte[] $Count
    if ($Count -gt 0) { [Array]::Copy($Bytes, $Offset, $s, 0, $Count) }
    return , $s
}

function Get-EbGuid([byte[]]$Bytes, [int]$Offset) {
    return ([string](New-Object guid (, (Get-EbSlice $Bytes $Offset 16)))).ToLower()
}

function Format-EbBootName([int]$Number) { return ('Boot{0:X4}' -f $Number) }

# ------------------------------------------------------------------ device paths -------------------------------------

function ConvertFrom-EfiDevicePath {
    # an EFI device path (one or more instances) -> nodes @{ Type; Sub; Text; Kind; ... }
    # Kind: pci, acpi, usb, sata, nvme, scsi, ata, mac, ipv4, ipv6, uri, hd, cdrom, file, fv, fvfile, vendor, bbs,
    # end, other. A broken node stops the parse (the nodes before it are kept, the last one says 'broken').
    param([byte[]]$Bytes)
    $out = New-Object System.Collections.Generic.List[object]
    if (-not $Bytes) { return , $out }
    $p = 0
    while ($p + 4 -le $Bytes.Length) {
        $t = $Bytes[$p]; $s = $Bytes[$p + 1]; $len = [BitConverter]::ToUInt16($Bytes, $p + 2)
        if ($len -lt 4 -or ($p + $len) -gt $Bytes.Length) {
            $out.Add([pscustomobject]@{ Type = $t; Sub = $s; Kind = 'broken'; Text = 'BrokenNode' }); break
        }
        $n = [ordered]@{ Type = $t; Sub = $s; Kind = 'other'; Text = ('Path({0},{1})' -f $t, $s) }
        $d = $p + 4
        switch ($t) {
            1 {
                if ($s -eq 1 -and $len -ge 6) { $n.Kind = 'pci'; $n.Text = ('Pci(0x{0:X},0x{1:X})' -f $Bytes[$d + 1], $Bytes[$d]) }
                elseif ($s -eq 4 -and $len -ge 20) { $n.Kind = 'vendor'; $n.Guid = Get-EbGuid $Bytes $d; $n.Text = 'VenHw(' + $n.Guid + ')' }
            }
            2 {
                if ($s -eq 1 -and $len -ge 12) {
                    $hid = [BitConverter]::ToUInt32($Bytes, $d); $uid = [BitConverter]::ToUInt32($Bytes, $d + 4)
                    $n.Kind = 'acpi'
                    if ($hid -eq 0x0A0341D0 -or $hid -eq 0x0A0841D0) { $n.Text = ('PciRoot(0x{0:X})' -f $uid) }
                    else { $n.Text = ('Acpi(0x{0:X},0x{1:X})' -f $hid, $uid) }
                }
            }
            3 {
                switch ($s) {
                    1  { $n.Kind = 'ata';  $n.Text = ('Ata({0},{1},{2})' -f $Bytes[$d], $Bytes[$d + 1], [BitConverter]::ToUInt16($Bytes, $d + 2)) }
                    2  { $n.Kind = 'scsi'; $n.Text = ('Scsi({0},{1})' -f [BitConverter]::ToUInt16($Bytes, $d), [BitConverter]::ToUInt16($Bytes, $d + 2)) }
                    5  { $n.Kind = 'usb';  $n.Text = ('USB({0},{1})' -f $Bytes[$d], $Bytes[$d + 1]) }
                    10 { if ($len -ge 20) { $n.Kind = 'vendor'; $n.Guid = Get-EbGuid $Bytes $d; $n.Text = 'VenMsg(' + $n.Guid + ')' } }
                    11 {
                        $mac = (0..5 | ForEach-Object { '{0:X2}' -f $Bytes[$d + $_] }) -join '-'
                        $n.Kind = 'mac'; $n.Mac = $mac; $n.Text = 'MAC(' + $mac + ')'
                    }
                    12 { $n.Kind = 'ipv4'; $n.Text = 'IPv4()' }
                    13 { $n.Kind = 'ipv6'; $n.Text = 'IPv6()' }
                    15 { $n.Kind = 'usb';  $n.Text = 'UsbClass()' }
                    16 { $n.Kind = 'usb';  $n.Text = 'UsbWwid()' }
                    18 { $n.Kind = 'sata'; $n.Text = ('Sata({0},{1},{2})' -f [BitConverter]::ToUInt16($Bytes, $d), [BitConverter]::ToUInt16($Bytes, $d + 2), [BitConverter]::ToUInt16($Bytes, $d + 4)) }
                    23 { $n.Kind = 'nvme'; $n.Text = ('NVMe(0x{0:X})' -f [BitConverter]::ToUInt32($Bytes, $d)) }
                    24 {
                        $u = [Text.Encoding]::ASCII.GetString($Bytes, $d, $len - 4)
                        $n.Kind = 'uri'; $n.Uri = $u; $n.Text = 'Uri(' + $u + ')'
                    }
                    29 { $n.Kind = 'emmc'; $n.Text = ('eMMC({0})' -f $Bytes[$d]) }
                    default { $n.Text = ('Msg({0})' -f $s) }
                }
            }
            4 {
                switch ($s) {
                    1 {
                        if ($len -ge 42) {
                            $n.Kind = 'hd'
                            $n.Part = [BitConverter]::ToUInt32($Bytes, $d)
                            $n.Start = [BitConverter]::ToUInt64($Bytes, $d + 4)
                            $n.Size = [BitConverter]::ToUInt64($Bytes, $d + 12)
                            $fmt = $Bytes[$d + 36]; $sigType = $Bytes[$d + 37]
                            if ($sigType -eq 2) {
                                $n.Style = 'GPT'; $n.Guid = Get-EbGuid $Bytes ($d + 20)
                                $n.Text = ('HD({0},GPT,{1})' -f $n.Part, $n.Guid)
                            } elseif ($sigType -eq 1) {
                                $n.Style = 'MBR'; $n.MbrSig = [BitConverter]::ToUInt32($Bytes, $d + 20)
                                $n.Text = ('HD({0},MBR,0x{1:X8})' -f $n.Part, $n.MbrSig)
                            } else { $n.Style = ''; $n.Text = ('HD({0})' -f $n.Part) }
                            [void]$fmt
                        }
                    }
                    2 { $n.Kind = 'cdrom'; $n.Text = ('CDROM({0})' -f [BitConverter]::ToUInt32($Bytes, $d)) }
                    3 { if ($len -ge 20) { $n.Kind = 'vendor'; $n.Guid = Get-EbGuid $Bytes $d; $n.Text = 'VenMedia(' + $n.Guid + ')' } }
                    4 {
                        $f = [Text.Encoding]::Unicode.GetString($Bytes, $d, $len - 4).TrimEnd([char]0)
                        $n.Kind = 'file'; $n.File = $f; $n.Text = $f
                    }
                    6 { if ($len -ge 20) { $n.Kind = 'fvfile'; $n.Guid = Get-EbGuid $Bytes $d; $n.Text = 'FvFile(' + $n.Guid + ')' } }
                    7 { if ($len -ge 20) { $n.Kind = 'fv'; $n.Guid = Get-EbGuid $Bytes $d; $n.Text = 'Fv(' + $n.Guid + ')' } }
                    default { $n.Text = ('Media({0})' -f $s) }
                }
            }
            5 {
                if ($s -eq 1 -and $len -ge 8) {
                    $desc = ''
                    if ($len -gt 8) { $desc = [Text.Encoding]::ASCII.GetString($Bytes, $d + 4, $len - 8).TrimEnd([char]0) }
                    $n.Kind = 'bbs'; $n.Text = ('BBS({0},{1})' -f [BitConverter]::ToUInt16($Bytes, $d), $desc)
                }
            }
            0x7F { $n.Kind = 'end'; $n.Text = $(if ($s -eq 1) { ',' } else { '' }) }
        }
        $out.Add([pscustomobject]$n)
        $p += $len
        if ($t -eq 0x7F -and $s -eq 0xFF) { break }
    }
    return , $out
}

function Format-EfiDevicePath($Nodes) {
    # efibootmgr -v style text: PciRoot(0x0)/Pci(0x1d,0x0)/NVMe(0x1)/HD(1,GPT,...)/\EFI\...
    $parts = New-Object System.Collections.Generic.List[string]
    $txt = ''
    foreach ($n in $Nodes) {
        if ($n.Kind -eq 'end') {
            if ($n.Text -eq ',') { $txt += ($parts -join '/') + ','; $parts.Clear() }
            continue
        }
        $parts.Add([string]$n.Text)
    }
    return $txt + ($parts -join '/')
}

# ------------------------------------------------------------------ load options -------------------------------------

function ConvertFrom-EfiLoadOption {
    # EFI_LOAD_OPTION: UINT32 Attributes, UINT16 FilePathListLength, CHAR16 Description[], device path, optional data
    # -> @{ Attributes; Active; Hidden; Category; Description; Nodes; PathText; OptionalData; Error ('' = fine) }
    param([byte[]]$Bytes)
    $r = [ordered]@{ Attributes = 0; Active = $false; Hidden = $false; Category = 0; Description = ''
                     Nodes = (New-Object System.Collections.Generic.List[object]); PathText = ''; OptionalData = $null
                     IsWindows = $false; Error = '' }
    if (-not $Bytes -or $Bytes.Length -lt 8) { $r.Error = 'too short'; return [pscustomobject]$r }
    $r.Attributes = [BitConverter]::ToUInt32($Bytes, 0)
    $r.Active = (($r.Attributes -band 1) -ne 0)
    $r.Hidden = (($r.Attributes -band 8) -ne 0)
    $r.Category = (($r.Attributes -band 0x1F00) -shr 8)
    $fpl = [BitConverter]::ToUInt16($Bytes, 4)
    $p = 6
    while (($p + 1) -lt $Bytes.Length -and -not ($Bytes[$p] -eq 0 -and $Bytes[$p + 1] -eq 0)) { $p += 2 }
    if (($p + 1) -ge $Bytes.Length) { $r.Error = 'no end to the name'; return [pscustomobject]$r }
    $r.Description = [Text.Encoding]::Unicode.GetString($Bytes, 6, $p - 6)
    $p += 2
    if (($p + $fpl) -gt $Bytes.Length) { $r.Error = 'device path runs past the end'; return [pscustomobject]$r }
    $r.Nodes = ConvertFrom-EfiDevicePath (Get-EbSlice $Bytes $p $fpl)
    $r.PathText = Format-EfiDevicePath $r.Nodes
    $rest = $Bytes.Length - $p - $fpl
    if ($rest -gt 0) {
        $r.OptionalData = Get-EbSlice $Bytes ($p + $fpl) $rest
        # Windows Boot Manager: "WINDOWS" + a BCD object reference
        if ($rest -ge 7 -and [Text.Encoding]::ASCII.GetString($r.OptionalData, 0, 7) -eq 'WINDOWS') { $r.IsWindows = $true }
    }
    return [pscustomobject]$r
}

function New-EfiLoadOptionBytes {
    # builds an EFI_LOAD_OPTION (tests and the -Sample render; also the restore check): -Path is a list of nodes as
    # @{ Kind = 'hd'; Part; Guid; Start; Size } / @{ Kind = 'file'; File } / @{ Kind = 'pciroot' } / @{ Kind = 'pci'; Dev; Fn }
    # / @{ Kind = 'nvme' } / @{ Kind = 'usb'; Port } / @{ Kind = 'mac'; Mac = '00-15-5D-01-02-03' } / @{ Kind = 'ipv4' }
    # / @{ Kind = 'fvfile'; Guid } / @{ Kind = 'scsi' } / @{ Kind = 'vendorhw'; Guid } / @{ Kind = 'bbs'; Desc }
    param([string]$Description, [object[]]$Path, [uint32]$Attributes = 1, [byte[]]$OptionalData)
    $dp = New-Object System.Collections.Generic.List[byte]
    $addNode = {
        param([int]$T, [int]$S, [byte[]]$Data)
        $len = 4 + $Data.Length
        $dp.Add([byte]$T); $dp.Add([byte]$S); $dp.AddRange([BitConverter]::GetBytes([uint16]$len)); $dp.AddRange($Data)
    }
    foreach ($n in $Path) {
        switch ($n.Kind) {
            'pciroot' { $d = New-Object System.Collections.Generic.List[byte]; $d.AddRange([BitConverter]::GetBytes([uint32]0x0A0341D0)); $d.AddRange([BitConverter]::GetBytes([uint32]0)); & $addNode 2 1 $d.ToArray() }
            'pci'     { & $addNode 1 1 ([byte[]]@([byte]$n.Fn, [byte]$n.Dev)) }
            'nvme'    { $d = New-Object byte[] 12; $d[0] = 1; & $addNode 3 23 $d }
            'sata'    { & $addNode 3 18 (New-Object byte[] 6) }
            'scsi'    { & $addNode 3 2 (New-Object byte[] 4) }
            'usb'     { & $addNode 3 5 ([byte[]]@([byte]$n.Port, 0)) }
            'mac'     { $d = New-Object byte[] 33; $m = ($n.Mac -split '-'); for ($i = 0; $i -lt 6; $i++) { $d[$i] = [Convert]::ToByte($m[$i], 16) }; $d[32] = 1; & $addNode 3 11 $d }
            'ipv4'    { & $addNode 3 12 (New-Object byte[] 23) }
            'vendorhw' { & $addNode 1 4 ((New-Object guid $n.Guid).ToByteArray()) }
            'fvfile'  { & $addNode 4 6 ((New-Object guid $n.Guid).ToByteArray()) }
            'bbs'     { $d = New-Object System.Collections.Generic.List[byte]; $d.AddRange([BitConverter]::GetBytes([uint16]2)); $d.AddRange([BitConverter]::GetBytes([uint16]0)); $d.AddRange([Text.Encoding]::ASCII.GetBytes([string]$n.Desc)); $d.Add(0); & $addNode 5 1 $d.ToArray() }
            'hd' {
                $d = New-Object System.Collections.Generic.List[byte]
                $d.AddRange([BitConverter]::GetBytes([uint32]$n.Part))
                $d.AddRange([BitConverter]::GetBytes([uint64]$(if ($n.Start) { $n.Start } else { 2048 })))
                $d.AddRange([BitConverter]::GetBytes([uint64]$(if ($n.Size) { $n.Size } else { 532480 })))
                $d.AddRange((New-Object guid $n.Guid).ToByteArray())
                $d.Add(2); $d.Add(2)
                & $addNode 4 1 $d.ToArray()
            }
            'file' { & $addNode 4 4 ([Text.Encoding]::Unicode.GetBytes([string]$n.File + [char]0)) }
        }
    }
    & $addNode 0x7F 0xFF (New-Object byte[] 0)
    $o = New-Object System.Collections.Generic.List[byte]
    $o.AddRange([BitConverter]::GetBytes([uint32]$Attributes))
    $o.AddRange([BitConverter]::GetBytes([uint16]$dp.Count))
    $o.AddRange([Text.Encoding]::Unicode.GetBytes($Description + [char]0))
    $o.AddRange($dp.ToArray())
    if ($OptionalData) { $o.AddRange($OptionalData) }
    return , $o.ToArray()
}

function ConvertFrom-EfiBootOrder([byte[]]$Bytes) {
    $l = New-Object System.Collections.Generic.List[int]
    if (-not $Bytes) { return , $l }
    for ($i = 0; ($i + 1) -lt $Bytes.Length; $i += 2) { $l.Add([int][BitConverter]::ToUInt16($Bytes, $i)) }
    return , $l
}

function ConvertTo-EfiBootOrderBytes([int[]]$Order) {
    $b = New-Object System.Collections.Generic.List[byte]
    foreach ($n in $Order) { $b.AddRange([BitConverter]::GetBytes([uint16]$n)) }
    return , $b.ToArray()
}

# ------------------------------------------------------------------ reading the firmware ------------------------------

function Initialize-EbNative {
    # ntdll!NtEnumerateSystemEnvironmentValuesEx: the names of all firmware variables (to find Boot#### entries that
    # are not in BootOrder). Reflection.Emit, not Add-Type (WinPE may have no C# compiler; as IanitorUefiVars.ps1).
    if ($script:EbNative) { return $script:EbNative }
    $asm = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly((New-Object Reflection.AssemblyName 'IanitorEfiBoot'), 'Run')
    $tb = $asm.DefineDynamicModule('IanitorEfiBoot').DefineType('IanitorEfiBootNative', 'Public, Class, Sealed, Abstract')
    $dllImport = [Runtime.InteropServices.DllImportAttribute]
    $fields = [Reflection.FieldInfo[]]@($dllImport.GetField('SetLastError'), $dllImport.GetField('EntryPoint'))
    $m = $tb.DefineMethod('NtEnumerateSystemEnvironmentValuesEx', [Reflection.MethodAttributes]'Public, Static, PinvokeImpl, HideBySig',
        [int], [Type[]]@([uint32], [byte[]], [uint32].MakeByRefType()))
    $m.SetImplementationFlags('PreserveSig')
    $cab = New-Object Reflection.Emit.CustomAttributeBuilder($dllImport.GetConstructor([Type[]]@([string])), [object[]]@('ntdll.dll'),
        $fields, [object[]]@($false, 'NtEnumerateSystemEnvironmentValuesEx'))
    $m.SetCustomAttribute($cab)
    $script:EbNative = $tb.CreateType()
    return $script:EbNative
}

function Get-EfiBootVariableNumbers {
    # numbers of every Boot#### in the global namespace; $null when the names cannot be listed (the caller then probes)
    try {
        $t = Initialize-EbNative
        if (Get-Command Enable-UvPrivilege -ErrorAction SilentlyContinue) { [void](Enable-UvPrivilege) }
        $size = [uint32]65536; $buf = $null; $st = 0
        for ($i = 0; $i -lt 5; $i++) {
            $buf = New-Object byte[] $size
            $len = $size
            $st = $t::NtEnumerateSystemEnvironmentValuesEx([uint32]1, $buf, [ref]$len)
            if ($st -eq 0) { break }
            if ($st -ne -1073741789 -and $st -ne -2147483643) { return $null }   # C0000023 too small / 80000005 overflow
            $size = [uint32]([Math]::Max([double]$len, [double]$size * 4))
        }
        if ($st -ne 0) { return $null }
        return , (Get-EfiBootNumbersFromNameList $buf)
    } catch { return $null }
}

function Get-EfiBootNumbersFromNameList([byte[]]$Buffer) {
    # VARIABLE_NAME chain: ULONG NextEntryOffset; GUID VendorGuid; WCHAR Name[] (zero-ended)
    $nums = New-Object System.Collections.Generic.List[int]
    $g = $script:EbGlobalGuid.Trim('{}').ToLower()
    $p = 0
    while ($p + 20 -le $Buffer.Length) {
        $next = [BitConverter]::ToUInt32($Buffer, $p)
        $guid = Get-EbGuid $Buffer ($p + 4)
        $q = $p + 20
        while (($q + 1) -lt $Buffer.Length -and -not ($Buffer[$q] -eq 0 -and $Buffer[$q + 1] -eq 0)) { $q += 2 }
        $name = [Text.Encoding]::Unicode.GetString($Buffer, $p + 20, $q - $p - 20)
        if ($guid -eq $g -and $name -match '^Boot([0-9A-Fa-f]{4})$') { $nums.Add([Convert]::ToInt32($Matches[1], 16)) }
        if ($next -eq 0) { break }
        $p += $next
    }
    return , $nums
}

function Get-EfiBootState {
    # everything the firmware says about booting -> @{ Ok; Error; ErrorText; Order; Current; Next; Timeout;
    # Entries (by number); Raw (name -> bytes, for the backup) }
    # -Reader { param($Name) -> @{ Bytes; Error } } and -Numbers replace the live firmware in tests.
    param([scriptblock]$Reader, [int[]]$Numbers)
    if (-not $Reader) { $Reader = { param($Name) Read-UvVariable -Name $Name } }
    $st = [ordered]@{ Ok = $false; Error = 0; ErrorText = ''; Order = (New-Object System.Collections.Generic.List[int])
                      Current = $null; Next = $null; Timeout = $null
                      Entries = (New-Object System.Collections.Generic.List[object]); Raw = [ordered]@{} }
    $bo = & $Reader 'BootOrder'
    if ($bo.Error -and $bo.Error -ne 203) {
        $st.Error = $bo.Error
        $st.ErrorText = switch ($bo.Error) {
            1 { 'This PC started in BIOS (legacy) mode, so it has no UEFI boot entries.' }
            1314 { 'This tool needs administrator rights to read the boot entries. (IanitorPE always has them.)' }
            default { 'The boot entries could not be read (Windows error ' + $bo.Error + '). Restart the PC and try again.' }
        }
        return [pscustomobject]$st
    }
    $st.Ok = $true
    if ($bo.Bytes) { $st.Raw['BootOrder'] = $bo.Bytes; $st.Order = ConvertFrom-EfiBootOrder $bo.Bytes }
    foreach ($v in @('BootCurrent', 'BootNext', 'Timeout')) {
        $r = & $Reader $v
        if ($r.Bytes -and $r.Bytes.Length -ge 2) {
            $st.Raw[$v] = $r.Bytes
            $val = [int][BitConverter]::ToUInt16($r.Bytes, 0)
            switch ($v) { 'BootCurrent' { $st.Current = $val } 'BootNext' { $st.Next = $val } 'Timeout' { $st.Timeout = $val } }
        }
    }
    $nums = New-Object System.Collections.Generic.List[int]
    $listed = $Numbers
    if ($null -eq $listed -and -not $PSBoundParameters.ContainsKey('Reader')) { $listed = Get-EfiBootVariableNumbers }
    if ($null -ne $listed) { foreach ($n in $listed) { if (-not $nums.Contains([int]$n)) { $nums.Add([int]$n) } } }
    else { for ($n = 0; $n -le 0x3F; $n++) { $nums.Add($n) } }   # no name list: probe the low numbers
    foreach ($n in $st.Order) { if (-not $nums.Contains($n)) { $nums.Add($n) } }
    if ($null -ne $st.Next -and -not $nums.Contains([int]$st.Next)) { $nums.Add([int]$st.Next) }
    foreach ($n in $nums) {
        $name = Format-EbBootName $n
        $r = & $Reader $name
        if (-not $r.Bytes) {
            if ($st.Order.Contains($n)) {
                $st.Entries.Add([pscustomobject]@{ Number = $n; Name = $name; Missing = $true; Option = $null })
            }
            continue
        }
        $st.Raw[$name] = $r.Bytes
        $st.Entries.Add([pscustomobject]@{ Number = $n; Name = $name; Missing = $false; Option = (ConvertFrom-EfiLoadOption $r.Bytes) })
    }
    return [pscustomobject]$st
}

function Get-EfiPartitionTable {
    # the partitions the PE can see, for matching an entry's partition GUID to Ianitor's disk/partition numbers
    # -> @{ Disk; Number; Guid (lower case, no braces); Size; IsEsp; Letter; Bus; DiskSig; Style }
    $out = New-Object System.Collections.Generic.List[object]
    try {
        $disks = @{}
        foreach ($d in @(Get-Disk -ErrorAction Stop)) { $disks[[int]$d.Number] = $d }
        foreach ($p in @(Get-Partition -ErrorAction Stop)) {
            $d = $disks[[int]$p.DiskNumber]
            $out.Add([pscustomobject]@{
                Disk = [int]$p.DiskNumber; Number = [int]$p.PartitionNumber
                Guid = ([string]$p.Guid).Trim('{}').ToLower(); Size = [uint64]$p.Size
                IsEsp = (([string]$p.GptType).Trim('{}').ToLower() -eq $script:EbEspGuid)
                Letter = [string]$p.DriveLetter
                Bus = $(if ($d) { [string]$d.BusType } else { '' })
                DiskSig = $(if ($d -and $d.Signature) { [uint32]$d.Signature } else { $null })
                Style = $(if ($d) { [string]$d.PartitionStyle } else { '' })
            })
        }
    } catch { }
    return , $out
}

# ------------------------------------------------------------------ judging the entries -------------------------------

function Resolve-EfiBootEntries {
    # adds Where (one line in words), FileText, Flags (list of words) and Disk/Part to each entry.
    # Flags: 'this start' (BootCurrent), 'this stick' (on the stick's disk), 'stale' (its partition is on no disk
    # here), 'duplicate' (same path as an entry above it), 'same name', 'off', 'not in order', 'hidden', 'missing',
    # 'unreadable'. -Partitions from Get-EfiPartitionTable; -StickDisk = the stick's disk number or $null.
    param($State, $Partitions, $StickDisk = $null)
    $seenPath = @{}; $seenName = @{}
    $ordered = New-Object System.Collections.Generic.List[object]
    foreach ($n in $State.Order) { foreach ($e in $State.Entries) { if ($e.Number -eq $n -and -not $ordered.Contains($e)) { $ordered.Add($e) } } }
    foreach ($e in $State.Entries) { if (-not $ordered.Contains($e)) { $ordered.Add($e) } }
    foreach ($e in $ordered) {
        $flags = New-Object System.Collections.Generic.List[string]
        $where = ''; $file = ''; $disk = $null; $part = $null
        if ($null -ne $State.Current -and $e.Number -eq $State.Current) { $flags.Add('this start') }
        if ($e.Missing) {
            $flags.Add('missing'); $where = 'In the boot order, but the entry is missing'
        } elseif ($e.Option.Error) {
            $flags.Add('unreadable'); $where = 'Cannot be read (' + $e.Option.Error + ')'
        } else {
            $o = $e.Option
            if (-not $o.Active) { $flags.Add('off') }
            if ($o.Hidden) { $flags.Add('hidden') }
            $kinds = @($o.Nodes | ForEach-Object { $_.Kind })
            $hd = @($o.Nodes | Where-Object { $_.Kind -eq 'hd' })[0]
            $fn = @($o.Nodes | Where-Object { $_.Kind -eq 'file' })[0]
            if ($fn) { $file = $fn.File }
            if ($hd) {
                $hit = $null
                if ($Partitions) {
                    foreach ($p in $Partitions) {
                        if ($hd.Style -eq 'GPT' -and $p.Guid -eq $hd.Guid) { $hit = $p; break }
                        if ($hd.Style -eq 'MBR' -and $null -ne $p.DiskSig -and $p.DiskSig -eq $hd.MbrSig -and $p.Number -eq $hd.Part) { $hit = $p; break }
                    }
                }
                if ($hit) {
                    $disk = $hit.Disk; $part = $hit.Number
                    $what = @()
                    if ($hit.IsEsp) { $what += 'EFI' }
                    if ($hit.Bus -eq 'USB') { $what += 'USB' }
                    $what += ('{0:N0} MB' -f ($hit.Size / 1MB))
                    $where = ('Disk {0}, partition {1} ({2})' -f $hit.Disk, $hit.Number, ($what -join ', '))
                    if ($null -ne $StickDisk -and $hit.Disk -eq [int]$StickDisk) { $flags.Add('this stick') }
                } elseif ($Partitions -and $Partitions.Count) {
                    $where = ('Partition {0} on a disk that is not here' -f $hd.Part); $flags.Add('stale')
                } else {
                    $where = ('Partition {0} (the disks could not be listed)' -f $hd.Part)
                }
            } elseif ($kinds -contains 'mac' -or $kinds -contains 'ipv4' -or $kinds -contains 'ipv6' -or $kinds -contains 'uri') {
                $mac = @($o.Nodes | Where-Object { $_.Kind -eq 'mac' })[0]
                $proto = if ($kinds -contains 'uri') { 'HTTP' } elseif ($kinds -contains 'ipv6') { 'IPv6' } elseif ($kinds -contains 'ipv4') { 'IPv4' } else { 'PXE' }
                $where = 'Network start (' + $proto + ')' + $(if ($mac) { ', network card ' + $mac.Mac } else { '' })
            } elseif ($kinds -contains 'fvfile' -or $kinds -contains 'fv') {
                $where = 'Built into the firmware (setup, shell or a maker''s tool)'
            } elseif ($kinds -contains 'bbs') {
                $where = 'Old BIOS-style (CSM) device'
            } elseif ($kinds -contains 'usb' -and -not ($kinds -contains 'hd')) {
                $where = 'Any USB drive in that port'
            } elseif ($kinds -contains 'nvme' -or $kinds -contains 'sata' -or $kinds -contains 'scsi' -or $kinds -contains 'ata' -or $kinds -contains 'emmc') {
                $where = 'A whole disk'
            } elseif ($kinds -contains 'cdrom') {
                $where = 'CD/DVD'
            } elseif ($kinds -contains 'vendor') {
                $where = 'A device made by the PC maker'
            } else {
                $where = 'Unknown target'
            }
            $key = $o.PathText.ToLower()
            if ($key) {
                if ($seenPath.ContainsKey($key)) { $flags.Add('duplicate') } else { $seenPath[$key] = $true }
            }
            $dn = $o.Description.Trim().ToLower()
            if ($dn) {
                if ($seenName.ContainsKey($dn) -and -not $flags.Contains('duplicate')) { $flags.Add('same name') }
                $seenName[$dn] = $true
            }
        }
        if (-not $State.Order.Contains($e.Number)) { $flags.Add('not in order') }
        $e | Add-Member -NotePropertyName Where -NotePropertyValue $where -Force
        $e | Add-Member -NotePropertyName FileText -NotePropertyValue $file -Force
        $e | Add-Member -NotePropertyName Flags -NotePropertyValue $flags -Force
        $e | Add-Member -NotePropertyName Disk -NotePropertyValue $disk -Force
        $e | Add-Member -NotePropertyName Part -NotePropertyValue $part -Force
    }
    return , $ordered
}

function Get-EfiEntryTitle($Entry) {
    if ($Entry.Missing -or -not $Entry.Option) { return $Entry.Name }
    $d = $Entry.Option.Description
    if (-not $d) { $d = '(no name)' }
    return $d
}

# ------------------------------------------------------------------ planning changes (554B) ---------------------------

function New-EfiPlan($State) {
    # what the technician has clicked so far; nothing is written until Apply
    $act = @{}
    foreach ($e in $State.Entries) { if ($e.Option -and -not $e.Option.Error) { $act[$e.Number] = [bool]$e.Option.Active } }
    $order = New-Object System.Collections.Generic.List[int]
    foreach ($n in $State.Order) { $order.Add($n) }
    return [pscustomobject]@{ Order = $order; Active = $act; Delete = (New-Object System.Collections.Generic.List[int]); Next = $State.Next }
}

function Get-EfiFlagText($Flags) {
    # card 1025A: the words the user reads for the flags ("in words + flags", 551A). The flag names inside the code
    # stay as they are ('this start', 'stale', 'same name', 'not in order'): tests and the row colours use them.
    $map = @{ 'this start' = 'in use now'; 'stale' = 'old (disk is gone)'; 'same name' = 'duplicate name'; 'not in order' = 'not in boot order' }
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($f in @($Flags)) { if ($map.ContainsKey([string]$f)) { $out.Add($map[[string]$f]) } else { $out.Add([string]$f) } }
    return ($out -join ', ')
}

function Test-EfiGuard($State, [int]$Number, [string]$Action) {
    # 556A: the entry this start came through cannot be deleted or turned off. '' = allowed, else the reason.
    if ($null -ne $State.Current -and $Number -eq $State.Current -and ($Action -eq 'delete' -or $Action -eq 'off')) {
        return 'This PC started from this entry. It cannot be deleted or turned off from here; start from another stick to do that.'
    }
    return ''
}

function Move-EfiPlanEntry($Plan, [int]$Number, [int]$By) {
    $i = $Plan.Order.IndexOf($Number)
    if ($i -lt 0) { return $false }
    $j = $i + $By
    if ($j -lt 0 -or $j -ge $Plan.Order.Count) { return $false }
    $Plan.Order.RemoveAt($i); $Plan.Order.Insert($j, $Number)
    return $true
}

function Get-EfiPlanChanges($State, $Plan) {
    # -> list of @{ Op = 'delete' | 'active' | 'order' | 'next' | 'clearnext'; Number; Value; Text }
    $ops = New-Object System.Collections.Generic.List[object]
    $byNum = @{}; foreach ($e in $State.Entries) { $byNum[$e.Number] = $e }
    $name = { param($n) if ($byNum.ContainsKey($n)) { '"' + (Get-EfiEntryTitle $byNum[$n]) + '" (' + (Format-EbBootName $n) + ')' } else { Format-EbBootName $n } }
    foreach ($n in $Plan.Delete) { $ops.Add([pscustomobject]@{ Op = 'delete'; Number = $n; Value = $null; Text = 'Delete ' + (& $name $n) }) }
    foreach ($e in $State.Entries) {
        if ($Plan.Delete.Contains($e.Number) -or -not $e.Option -or $e.Option.Error) { continue }
        $want = [bool]$Plan.Active[$e.Number]
        if ($want -ne [bool]$e.Option.Active) {
            $ops.Add([pscustomobject]@{ Op = 'active'; Number = $e.Number; Value = $want; Text = $(if ($want) { 'Turn on ' } else { 'Turn off ' }) + (& $name $e.Number) })
        }
    }
    $newOrder = @($Plan.Order | Where-Object { -not $Plan.Delete.Contains($_) })
    $oldOrder = @($State.Order | Where-Object { -not $Plan.Delete.Contains($_) })
    if (($newOrder -join ',') -ne ($oldOrder -join ',')) {
        $ops.Add([pscustomobject]@{ Op = 'order'; Number = $null; Value = $newOrder; Text = 'New boot order' })
    }
    if ($Plan.Next -ne $State.Next) {
        if ($null -eq $Plan.Next) { $ops.Add([pscustomobject]@{ Op = 'clearnext'; Number = $null; Value = $null; Text = 'No one-time start' }) }
        else { $ops.Add([pscustomobject]@{ Op = 'next'; Number = $Plan.Next; Value = $Plan.Next; Text = 'Next start only: ' + (& $name $Plan.Next) }) }
    }
    return , $ops
}

function Format-EfiPlanText($State, $Plan) {
    # the Apply dialog's Now / After text
    $byNum = @{}; foreach ($e in $State.Entries) { $byNum[$e.Number] = $e }
    $line = {
        param($n, [bool]$act)
        $t = $(if ($byNum.ContainsKey($n)) { Get-EfiEntryTitle $byNum[$n] } else { Format-EbBootName $n })
        if (-not $act) { $t += '  (off)' }
        $t
    }
    $now = New-Object System.Collections.Generic.List[string]
    $i = 1
    foreach ($n in $State.Order) {
        $a = $true; if ($byNum.ContainsKey($n) -and $byNum[$n].Option) { $a = [bool]$byNum[$n].Option.Active }
        $now.Add(('  {0}. {1}' -f $i, (& $line $n $a))); $i++
    }
    $after = New-Object System.Collections.Generic.List[string]
    $i = 1
    foreach ($n in $Plan.Order) {
        if ($Plan.Delete.Contains($n)) { continue }
        $a = $true; if ($Plan.Active.ContainsKey($n)) { $a = [bool]$Plan.Active[$n] }
        $after.Add(('  {0}. {1}' -f $i, (& $line $n $a))); $i++
    }
    $ops = Get-EfiPlanChanges $State $Plan
    $t = "Now:`r`n" + ($now -join "`r`n") + "`r`n`r`nAfter:`r`n" + ($after -join "`r`n")
    $del = @($ops | Where-Object { $_.Op -eq 'delete' })
    if ($del.Count) { $t += "`r`n`r`nDeleted:`r`n" + (($del | ForEach-Object { '  ' + $_.Text.Substring(7) }) -join "`r`n") }
    $nx = @($ops | Where-Object { $_.Op -eq 'next' -or $_.Op -eq 'clearnext' })
    if ($nx.Count) { $t += "`r`n`r`n" + $nx[0].Text }
    return $t
}

function Compare-EfiPlanResult($Plan, $NewState) {
    # after Apply, read back: what the firmware holds that differs from the plan -> list of words ('' list = all as asked)
    $diff = New-Object System.Collections.Generic.List[string]
    $want = @($Plan.Order | Where-Object { -not $Plan.Delete.Contains($_) })
    if (($want -join ',') -ne (@($NewState.Order) -join ',')) {
        $diff.Add('Boot order is ' + ((@($NewState.Order) | ForEach-Object { Format-EbBootName $_ }) -join ', ') + ', asked for ' + (($want | ForEach-Object { Format-EbBootName $_ }) -join ', '))
    }
    foreach ($n in $Plan.Delete) {
        if (@($NewState.Entries | Where-Object { $_.Number -eq $n -and -not $_.Missing }).Count) { $diff.Add((Format-EbBootName $n) + ' is still there') }
    }
    foreach ($e in $NewState.Entries) {
        if (-not $e.Option -or $e.Option.Error -or -not $Plan.Active.ContainsKey($e.Number)) { continue }
        if ([bool]$e.Option.Active -ne [bool]$Plan.Active[$e.Number]) { $diff.Add($e.Name + ' is ' + $(if ($e.Option.Active) { 'on' } else { 'off' })) }
    }
    if ($Plan.Next -ne $NewState.Next) { $diff.Add('One-time start is ' + $(if ($null -eq $NewState.Next) { 'not set' } else { Format-EbBootName $NewState.Next })) }
    return , $diff
}

# ------------------------------------------------------------------ backups on the stick (555B) ----------------------

function Get-EfiPcId {
    # the PC's serial number for the backup file name (letters, digits and dashes only)
    $s = ''
    try { $s = [string](Get-CimInstance Win32_BIOS -ErrorAction Stop).SerialNumber } catch { }
    $s = ($s -replace '[^A-Za-z0-9-]', '')
    if (-not $s -or $s -match '^(0+|Default|ToBeFilledByOEM|None)$') { $s = 'unknown-pc' }
    return $s
}

function ConvertTo-EfiBackup($State, [string]$Kind, [string]$PcId, [string[]]$Only) {
    # -Kind 'full' (all entries) or 'before-change' (BootOrder, BootNext and the entries in -Only)
    $ents = New-Object System.Collections.Generic.List[object]
    foreach ($k in $State.Raw.Keys) {
        if ($k -notmatch '^Boot[0-9A-F]{4}$') { continue }
        if ($Kind -ne 'full' -and $Only -and -not ($Only -contains $k)) { continue }
        # pscustomobject, not [ordered]: @() over a List of ordered dictionaries throws in PowerShell 5.1
        $ents.Add([pscustomobject]@{ Name = $k; Hex = (ConvertTo-EbHex $State.Raw[$k]) })
    }
    $o = [ordered]@{
        Tool = 'Ianitor Boot repair - firmware boot entries'; Kind = $Kind; Taken = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        Pc = $PcId; BootCurrent = $State.Current
        BootOrder = $(if ($State.Raw.Contains('BootOrder')) { ConvertTo-EbHex $State.Raw['BootOrder'] } else { '' })
        BootNext = $(if ($State.Raw.Contains('BootNext')) { ConvertTo-EbHex $State.Raw['BootNext'] } else { '' })
        Timeout = $(if ($State.Raw.Contains('Timeout')) { ConvertTo-EbHex $State.Raw['Timeout'] } else { '' })
        Entries = $ents
    }
    return [pscustomobject]$o
}

function Save-EfiBackup($Backup, [string]$Folder) {
    # <Folder>\efiboot-<pc>-<yyyyMMdd-HHmmss>-<kind>.json; returns the path
    New-Item -ItemType Directory -Force -Path $Folder | Out-Null
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $path = Join-Path $Folder ('efiboot-' + $Backup.Pc + '-' + $stamp + '-' + $Backup.Kind + '.json')
    $n = 1
    while (Test-Path -LiteralPath $path) { $path = Join-Path $Folder ('efiboot-' + $Backup.Pc + '-' + $stamp + '-' + $Backup.Kind + '-' + $n + '.json'); $n++ }
    [IO.File]::WriteAllText($path, ($Backup | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding($false)))
    return $path
}

function Test-EfiFullBackupExists([string]$Folder, [string]$PcId) {
    if (-not (Test-Path -LiteralPath $Folder)) { return $false }
    return [bool](@(Get-ChildItem -LiteralPath $Folder -Filter ('efiboot-' + $PcId + '-*-full*.json') -ErrorAction SilentlyContinue).Count)
}

function Get-EfiBackups([string]$Folder) {
    # every backup in the folder, newest first: @{ Path; Pc; Kind; Taken; Count; Data }
    $out = New-Object System.Collections.Generic.List[object]
    if (-not (Test-Path -LiteralPath $Folder)) { return , $out }
    foreach ($f in @(Get-ChildItem -LiteralPath $Folder -Filter 'efiboot-*.json' -ErrorAction SilentlyContinue | Sort-Object Name -Descending)) {
        try {
            $d = [IO.File]::ReadAllText($f.FullName) | ConvertFrom-Json
            $out.Add([pscustomobject]@{ Path = $f.FullName; Pc = $d.Pc; Kind = $d.Kind; Taken = $d.Taken; Count = @($d.Entries).Count; Data = $d })
        } catch { }
    }
    return , $out
}

# ------------------------------------------------------------------ a made-up PC (tests, -Sample render) --------------

function New-EfiSampleState {
    # five entries like the decision page's mockup: Windows (fine), a stale ubuntu, the stick, a stale second Windows,
    # a network entry turned off. Partitions: disk 0 (NVMe) with its EFI partition, disk 1 = the stick.
    $g0 = '6f1c2b4a-0d3e-4c55-9a77-1b2c3d4e5f60'; $gStale = 'aa03c8f1-1111-4222-8333-944455566677'
    $gStick = '0b1a2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d'; $gOld = 'c0ffee00-1234-4567-89ab-cdef01234567'
    $win = [Text.Encoding]::ASCII.GetBytes('WINDOWS') + [byte[]]@(0, 1, 0, 0, 0, 0x88, 0, 0, 0)
    $raw = [ordered]@{}
    $raw['Boot0000'] = New-EfiLoadOptionBytes 'Windows Boot Manager' @(@{ Kind = 'hd'; Part = 1; Guid = $g0 }, @{ Kind = 'file'; File = '\EFI\Microsoft\Boot\bootmgfw.efi' }) 1 $win
    $raw['Boot0001'] = New-EfiLoadOptionBytes 'ubuntu' @(@{ Kind = 'hd'; Part = 1; Guid = $gStale }, @{ Kind = 'file'; File = '\EFI\ubuntu\shimx64.efi' })
    $raw['Boot0003'] = New-EfiLoadOptionBytes 'UEFI: SanDisk 1.00' @(@{ Kind = 'pciroot' }, @{ Kind = 'pci'; Dev = 0x14; Fn = 0 }, @{ Kind = 'usb'; Port = 3 }, @{ Kind = 'hd'; Part = 1; Guid = $gStick }, @{ Kind = 'file'; File = '\EFI\Boot\bootx64.efi' })
    $raw['Boot0004'] = New-EfiLoadOptionBytes 'Windows Boot Manager' @(@{ Kind = 'hd'; Part = 2; Guid = $gOld }, @{ Kind = 'file'; File = '\EFI\Microsoft\Boot\bootmgfw.efi' }) 1 $win
    $raw['Boot0005'] = New-EfiLoadOptionBytes 'Network (IPv4)' @(@{ Kind = 'pciroot' }, @{ Kind = 'mac'; Mac = '00-15-5D-01-02-03' }, @{ Kind = 'ipv4' }) 0
    $raw['BootOrder'] = ConvertTo-EfiBootOrderBytes @(0, 1, 3, 4)
    $raw['BootCurrent'] = [BitConverter]::GetBytes([uint16]3)
    $raw['Timeout'] = [BitConverter]::GetBytes([uint16]2)
    $reader = { param($Name) if ($raw.Contains($Name)) { @{ Bytes = $raw[$Name]; Error = 0 } } else { @{ Bytes = $null; Error = 203 } } }.GetNewClosure()
    $state = Get-EfiBootState -Reader $reader -Numbers @(0, 1, 3, 4, 5)
    $parts = New-Object System.Collections.Generic.List[object]
    $parts.Add([pscustomobject]@{ Disk = 0; Number = 1; Guid = $g0; Size = [uint64]272629760; IsEsp = $true; Letter = ''; Bus = 'NVMe'; DiskSig = $null; Style = 'GPT' })
    $parts.Add([pscustomobject]@{ Disk = 0; Number = 3; Guid = 'dddddddd-0000-4000-8000-000000000003'; Size = [uint64]500GB; IsEsp = $false; Letter = 'C'; Bus = 'NVMe'; DiskSig = $null; Style = 'GPT' })
    $parts.Add([pscustomobject]@{ Disk = 1; Number = 1; Guid = $gStick; Size = [uint64]2GB; IsEsp = $false; Letter = 'D'; Bus = 'USB'; DiskSig = $null; Style = 'GPT' })
    return [pscustomobject]@{ State = $state; Partitions = $parts; StickDisk = 1; Raw = $raw }
}

# End of IanitorEfiBoot.ps1 library.
