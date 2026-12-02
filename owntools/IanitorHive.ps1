# IanitorHive.ps1 - a small READ-ONLY reader for registry hive files (regf), for Ianitor own tools (Startup doctor).
# Why our own reader: it reads the target Windows' hive FILES directly, so nothing is ever mounted to read them (the
# Autoruns-in-WinPE reports of damaged or left-mounted hives cannot happen here), and it runs without admin rights.
# It never writes. Writes (Startup doctor's "Turn off") go through Windows' own reg load, in IanitorStartupScan.ps1.
# Same cell walk as samreset.ps1 (our code), made general: lf/lh/li/ri subkey lists, big values (db), key times.
# Dot-source:  . "$PSScriptRoot\IanitorHive.ps1"      ASCII only.

$script:IhLatin1 = [Text.Encoding]::GetEncoding(28591)

function Open-IhHive([string]$Path) {
    # returns a hive object @{ Bytes; Len; Root; Path; Seq1; Seq2; Dirty }; throws on a file that is not a hive
    $fs = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
    try {
        $bytes = New-Object byte[] $fs.Length
        $got = 0
        while ($got -lt $bytes.Length) { $n = $fs.Read($bytes, $got, $bytes.Length - $got); if ($n -le 0) { break }; $got += $n }
    } finally { $fs.Close() }
    if ($bytes.Length -lt 0x1000) { throw 'file too small to be a registry hive' }
    if ($bytes[0] -ne 0x72 -or $bytes[1] -ne 0x65 -or $bytes[2] -ne 0x67 -or $bytes[3] -ne 0x66) { throw 'not a registry hive (no regf mark)' }
    $h = @{
        Bytes = $bytes; Len = $bytes.Length; Path = $Path
        Root = [BitConverter]::ToUInt32($bytes, 0x24)
        Seq1 = [BitConverter]::ToUInt32($bytes, 0x04); Seq2 = [BitConverter]::ToUInt32($bytes, 0x08)
    }
    # seq1 <> seq2: Windows was writing when it stopped (crash, power loss, Fast startup); the newest changes may be in
    # the .LOG1/.LOG2 files, which this reader does not replay
    $h.Dirty = ($h.Seq1 -ne $h.Seq2)
    if ($null -eq (Get-IhNk $h $h.Root)) { throw 'the hive root key is not readable' }
    return $h
}

function Get-IhCell($H, [uint32]$Off) {
    # @{ Foff; Len } of a cell's data (after its 4-byte size), bounds-checked; $null when invalid
    if ($Off -eq 0 -or $Off -eq [uint32]::MaxValue) { return $null }
    $foff = 0x1000 + [long]$Off
    if ($foff + 4 -gt $H.Len) { return $null }
    $sz = [Math]::Abs([BitConverter]::ToInt32($H.Bytes, [int]$foff))
    if ($sz -lt 8 -or $foff + $sz -gt $H.Len) { return $null }
    return @{ Foff = [int]$foff + 4; Len = $sz - 4 }
}

function Get-IhNk($H, [uint32]$Off) {
    $c = Get-IhCell $H $Off
    if ($null -eq $c -or $c.Len -lt 0x4c) { return $null }
    if ($H.Bytes[$c.Foff] -ne 0x6e -or $H.Bytes[$c.Foff + 1] -ne 0x6b) { return $null }   # 'nk'
    return $c.Foff
}

function Get-IhNkName($H, [int]$F) {
    $b = $H.Bytes
    $flags = [BitConverter]::ToUInt16($b, $F + 2)
    $len = [BitConverter]::ToUInt16($b, $F + 0x48)
    if ($F + 0x4c + $len -gt $H.Len) { return '' }
    if ($flags -band 0x20) { return $script:IhLatin1.GetString($b, $F + 0x4c, $len) }
    return [Text.Encoding]::Unicode.GetString($b, $F + 0x4c, $len)
}

function Get-IhListRefs($H, [uint32]$ListOff, [int]$Depth, $Out) {
    # adds the nk offsets of a subkey list to $Out (a List[uint32]); ri lists point to further lists
    if ($Depth -gt 6) { return }
    $c = Get-IhCell $H $ListOff
    if ($null -eq $c -or $c.Len -lt 4) { return }
    $b = $H.Bytes; $f = $c.Foff
    $n = [BitConverter]::ToUInt16($b, $f + 2)
    $s0 = $b[$f]; $s1 = $b[$f + 1]
    if ($s0 -eq 0x6c -and ($s1 -eq 0x66 -or $s1 -eq 0x68)) {          # lf / lh: (offset, hash) pairs
        if (4 + $n * 8 -gt $c.Len) { return }
        for ($i = 0; $i -lt $n; $i++) { $Out.Add([BitConverter]::ToUInt32($b, $f + 4 + $i * 8)) }
    } elseif ($s0 -eq 0x6c -and $s1 -eq 0x69) {                       # li: offsets
        if (4 + $n * 4 -gt $c.Len) { return }
        for ($i = 0; $i -lt $n; $i++) { $Out.Add([BitConverter]::ToUInt32($b, $f + 4 + $i * 4)) }
    } elseif ($s0 -eq 0x72 -and $s1 -eq 0x69) {                       # ri: offsets of lists
        if (4 + $n * 4 -gt $c.Len) { return }
        for ($i = 0; $i -lt $n; $i++) { Get-IhListRefs $H ([BitConverter]::ToUInt32($b, $f + 4 + $i * 4)) ($Depth + 1) $Out }
    }
}

function Get-IhSubkeys($H, [uint32]$Key) {
    # the subkeys of a key: array of @{ Name; Off }. A List, not +=: Classes\CLSID has thousands of subkeys and +=
    # copies the array each time (the Startup doctor hung on it, VM 2 Dec 06:58)
    $f = Get-IhNk $H $Key
    if ($null -eq $f) { return , @() }
    if ([BitConverter]::ToUInt32($H.Bytes, $f + 0x14) -eq 0) { return , @() }
    $refs = New-Object 'System.Collections.Generic.List[uint32]'
    Get-IhListRefs $H ([BitConverter]::ToUInt32($H.Bytes, $f + 0x1c)) 0 $refs
    $out = New-Object 'System.Collections.Generic.List[object]'
    foreach ($r in $refs) {
        $cf = Get-IhNk $H $r
        if ($null -ne $cf) { $out.Add(@{ Name = (Get-IhNkName $H $cf); Off = $r }) }
    }
    return , $out.ToArray()
}

function Get-IhKey($H, [string]$Path, [uint32]$From = 0) {
    # nk offset of a key by its path inside the hive ('Microsoft\Windows\CurrentVersion\Run'), or $null
    $cur = $(if ($From) { $From } else { $H.Root })
    foreach ($part in ($Path -split '\\')) {
        if (-not $part) { continue }
        $next = $null
        foreach ($k in (Get-IhSubkeys $H $cur)) { if ($k.Name -ieq $part) { $next = $k.Off; break } }
        if ($null -eq $next) { return $null }
        $cur = $next
    }
    return [uint32]$cur
}

function Get-IhKeyTime($H, [uint32]$Key) {
    # the key's last-written time (local time), or $null
    $f = Get-IhNk $H $Key
    if ($null -eq $f) { return $null }
    try { return [DateTime]::FromFileTime([BitConverter]::ToInt64($H.Bytes, $f + 4)) } catch { return $null }
}

function Get-IhData($H, [uint32]$Off, [int]$Len) {
    # the bytes of a value stored in a cell, including big data (db: a list of segments of up to 16344 bytes)
    $c = Get-IhCell $H $Off
    if ($null -eq $c) { return $null }
    $b = $H.Bytes
    if ($Len -gt 16344 -and $c.Len -ge 8 -and $b[$c.Foff] -eq 0x64 -and $b[$c.Foff + 1] -eq 0x62) {   # 'db'
        $n = [BitConverter]::ToUInt16($b, $c.Foff + 2)
        $lst = Get-IhCell $H ([BitConverter]::ToUInt32($b, $c.Foff + 4))
        if ($null -eq $lst -or $n * 4 -gt $lst.Len) { return $null }
        $ms = New-Object IO.MemoryStream
        for ($i = 0; $i -lt $n -and $ms.Length -lt $Len; $i++) {
            $seg = Get-IhCell $H ([BitConverter]::ToUInt32($b, $lst.Foff + $i * 4))
            if ($null -eq $seg) { return $null }
            $take = [Math]::Min([Math]::Min($seg.Len, 16344), $Len - [int]$ms.Length)
            $ms.Write($b, $seg.Foff, $take)
        }
        return $ms.ToArray()
    }
    if ($Len -gt $c.Len) { return $null }
    $d = New-Object byte[] $Len
    [Array]::Copy($b, $c.Foff, $d, 0, $Len)
    return $d
}

function Get-IhValues($H, [uint32]$Key) {
    # all values of a key: array of [pscustomobject]@{ Name; Type; Data (byte[]) }. '' is the (Default) value.
    $out = @()
    $f = Get-IhNk $H $Key
    if ($null -eq $f) { return , $out }
    $b = $H.Bytes
    $n = [BitConverter]::ToUInt32($b, $f + 0x24)
    if ($n -eq 0 -or $n -gt 0x10000) { return , $out }
    $vl = Get-IhCell $H ([BitConverter]::ToUInt32($b, $f + 0x28))
    if ($null -eq $vl -or $n * 4 -gt $vl.Len) { return , $out }
    for ($i = 0; $i -lt $n; $i++) {
        $vc = Get-IhCell $H ([BitConverter]::ToUInt32($b, $vl.Foff + $i * 4))
        if ($null -eq $vc -or $vc.Len -lt 0x14) { continue }
        $v = $vc.Foff
        if ($b[$v] -ne 0x76 -or $b[$v + 1] -ne 0x6b) { continue }   # 'vk'
        $nlen = [BitConverter]::ToUInt16($b, $v + 2)
        $dlen = [BitConverter]::ToUInt32($b, $v + 4)
        $doff = [BitConverter]::ToUInt32($b, $v + 8)
        $type = [BitConverter]::ToUInt32($b, $v + 12)
        $flags = [BitConverter]::ToUInt16($b, $v + 16)
        if ($v + 0x14 + $nlen -gt $H.Len) { continue }
        $name = $(if ($flags -band 1) { $script:IhLatin1.GetString($b, $v + 0x14, $nlen) } else { [Text.Encoding]::Unicode.GetString($b, $v + 0x14, $nlen) })
        $data = $null
        if ($dlen -band 0x80000000) {                                  # stored in the offset field itself (<= 4 bytes)
            $l = [int]($dlen -band 0x7fffffff); if ($l -gt 4) { $l = 4 }
            $data = New-Object byte[] $l; [Array]::Copy($b, $v + 8, $data, 0, $l)
        } elseif ($dlen -eq 0) { $data = New-Object byte[] 0 }
        else { $data = Get-IhData $H $doff ([int]$dlen) }
        if ($null -eq $data) { continue }
        $out += [pscustomobject]@{ Name = $name; Type = [int]$type; Data = $data }
    }
    return , $out
}

function ConvertFrom-IhData([int]$Type, [byte[]]$Data) {
    # REG_SZ/EXPAND_SZ -> string, MULTI_SZ -> string[], DWORD/QWORD -> number, anything else -> the bytes
    switch ($Type) {
        { $_ -in 1, 2, 6 } { return ([Text.Encoding]::Unicode.GetString($Data) -replace "`0.*$", '') }
        7 { $s = [Text.Encoding]::Unicode.GetString($Data); return , @($s.Split([char]0) | Where-Object { $_ -ne '' }) }
        4 { if ($Data.Length -ge 4) { return [BitConverter]::ToUInt32($Data, 0) }; return $null }
        5 { if ($Data.Length -ge 4) { $r = [byte[]]$Data[3..0]; return [BitConverter]::ToUInt32($r, 0) }; return $null }
        11 { if ($Data.Length -ge 8) { return [BitConverter]::ToUInt64($Data, 0) }; return $null }
        default { return , $Data }
    }
}

function Get-IhValue($H, [uint32]$Key, [string]$Name) {
    # one value, converted (string / number / string[] / bytes), or $null when missing
    foreach ($v in (Get-IhValues $H $Key)) { if ($v.Name -ieq $Name) { return (ConvertFrom-IhData $v.Type $v.Data) } }
    return $null
}

function Get-IhValueMap($H, [uint32]$Key) {
    # all values as an ordered name -> converted-value map (names keep their case)
    $m = [ordered]@{}
    foreach ($v in (Get-IhValues $H $Key)) { if (-not $m.Contains($v.Name)) { $m[$v.Name] = (ConvertFrom-IhData $v.Type $v.Data) } }
    return $m
}
