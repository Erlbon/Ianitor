<#
  IanitorFakeCheck.ps1 - the Litmus (fake drive check)'s engine: does a USB stick or SD card really hold what it says, and how
  much of it is good. PURE LIBRARY: dot-source it; it runs nothing on load and has no window code.

  Our own code (MIT). It follows the METHOD of f3 (Fight Flash Fraud, Digirati, GPL-3; no f3 code is copied):
    Quick probe  (f3probe's idea)  writes test blocks at chosen places on the raw drive and reads them back. Every
                 block is read and saved first and put back afterwards (801A), in reverse order, so the files on the
                 drive stay. The saved blocks also go to a journal file (on the IanitorPE stick) until they are back.
    Fill test    (f3write/f3read)  fills the free space with test files whose every 4 KiB sector names its own place;
                 checks each file as it goes and samples the earlier ones (802B), stops at the first fault, then reads
                 everything back once more. Classes per sector: good / overwritten (holds another place's data: the
                 drive wraps round) / changed (holds anything else).
    Make usable  (f3fix's idea, 806B) one MBR partition of the real size, formatted (diskpart).
  Decisions 800A-807B (Erlend, 3 Dec 2026).

  Two kinds of drive, the same calls: 'raw' (\\.\PhysicalDriveN, unbuffered, write-through) and 'fake' (a test FILE
  that acts like a fake stick: it claims more than it holds, wraps round or drops what is written past its real size,
  and can keep a small cache). Two kinds of file store for the fill test: 'folder' (real files on a volume, unbuffered)
  and 'fakevol' (test files laid end to end on a fake drive). Tests and renders use only the fake kinds.

  Native calls by Reflection.Emit (the PE has no C# compiler for Add-Type; Viper's pattern). Buffers for unbuffered
  I/O come from VirtualAlloc (page aligned).
#>

$script:FcBlock = 4096
$script:FcMagic = [byte[]](0x49, 0x46, 0x43, 0x31)   # 'IFC1' at the start of every test sector
$script:FcApi = $null

# ---------------------------------------------------------------------------
# Native layer
# ---------------------------------------------------------------------------

function Initialize-FcNative {
    if ($script:FcApi) { return $script:FcApi }
    $existing = [AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq 'IanitorFakeCheckNative' } | Select-Object -First 1
    if ($existing) { $script:FcApi = $existing.GetType('IanitorFakeCheckNative'); return $script:FcApi }
    $ab = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly((New-Object System.Reflection.AssemblyName 'IanitorFakeCheckNative'), [System.Reflection.Emit.AssemblyBuilderAccess]::Run)
    $tb = $ab.DefineDynamicModule('IanitorFakeCheckNative').DefineType('IanitorFakeCheckNative', 'Public, Class, Sealed')
    $dllCtor = [System.Runtime.InteropServices.DllImportAttribute].GetConstructor([Type[]]@([string]))
    $fSle = [System.Runtime.InteropServices.DllImportAttribute].GetField('SetLastError')
    $fCs = [System.Runtime.InteropServices.DllImportAttribute].GetField('CharSet')
    $fEp = [System.Runtime.InteropServices.DllImportAttribute].GetField('EntryPoint')
    $sfh = [Microsoft.Win32.SafeHandles.SafeFileHandle]
    $u32r = [uint32].MakeByRefType(); $i64r = [int64].MakeByRefType()
    # name, return, parameters, dll, index (1-based) of an out parameter or 0
    $defs = @(
        @('CreateFileW', $sfh, [Type[]]@([string], [uint32], [uint32], [IntPtr], [uint32], [uint32], [IntPtr]), 'kernel32.dll', 0),
        @('ReadFile', [bool], [Type[]]@($sfh, [IntPtr], [uint32], $u32r, [IntPtr]), 'kernel32.dll', 4),
        @('WriteFile', [bool], [Type[]]@($sfh, [IntPtr], [uint32], $u32r, [IntPtr]), 'kernel32.dll', 4),
        @('SetFilePointerEx', [bool], [Type[]]@($sfh, [int64], $i64r, [uint32]), 'kernel32.dll', 3),
        @('FlushFileBuffers', [bool], [Type[]]@($sfh), 'kernel32.dll', 0),
        @('DeviceIoControl', [bool], [Type[]]@($sfh, [uint32], [IntPtr], [uint32], [IntPtr], [uint32], $u32r, [IntPtr]), 'kernel32.dll', 7),
        @('VirtualAlloc', [IntPtr], [Type[]]@([IntPtr], [UIntPtr], [uint32], [uint32]), 'kernel32.dll', 0),
        @('VirtualFree', [bool], [Type[]]@([IntPtr], [UIntPtr], [uint32]), 'kernel32.dll', 0),
        @('memcmp', [int], [Type[]]@([IntPtr], [IntPtr], [UIntPtr]), 'msvcrt.dll', 0))
    foreach ($d in $defs) {
        $m = $tb.DefineMethod($d[0], [System.Reflection.MethodAttributes]'Public, Static, PinvokeImpl', $d[1], $d[2])
        $cab = New-Object System.Reflection.Emit.CustomAttributeBuilder($dllCtor, [object[]]@($d[3]),
            [System.Reflection.FieldInfo[]]@($fSle, $fCs, $fEp), [object[]]@($true, [System.Runtime.InteropServices.CharSet]::Unicode, $d[0]))
        $m.SetCustomAttribute($cab)
        if ($d[4] -gt 0) { [void]$m.DefineParameter([int]$d[4], [System.Reflection.ParameterAttributes]::Out, 'o') }
    }
    $script:FcApi = $tb.CreateType()
    return $script:FcApi
}

function Get-FcErrorText([int]$Code) {
    try { return ((New-Object System.ComponentModel.Win32Exception($Code)).Message + ' (' + $Code + ')') } catch { return ('error ' + $Code) }
}

function New-FcBuffer([int]$Bytes) {
    # page-aligned native memory (unbuffered I/O needs sector-aligned buffers; .NET arrays are not)
    $api = Initialize-FcNative
    $p = $api::VirtualAlloc([IntPtr]::Zero, [UIntPtr][uint64]$Bytes, [uint32]0x3000, [uint32]4)
    if ($p -eq [IntPtr]::Zero) { throw ('Could not get ' + $Bytes + ' bytes of memory.') }
    return @{ Ptr = $p; Size = $Bytes }
}

function Remove-FcBuffer($Buf) {
    if ($Buf -and $Buf.Ptr -ne [IntPtr]::Zero) { [void](Initialize-FcNative)::VirtualFree($Buf.Ptr, [UIntPtr]::Zero, [uint32]0x8000); $Buf.Ptr = [IntPtr]::Zero }
}

function Open-FcHandle {
    # unbuffered + write-through, so what is read back comes from the drive, not from Windows' memory
    param([string]$Path, [ValidateSet('open', 'create')][string]$How = 'open', [switch]$ReadOnly)
    $api = Initialize-FcNative
    $access = [uint32]3221225472; if ($ReadOnly) { $access = [uint32]2147483648 }
    $disp = [uint32]3; if ($How -eq 'create') { $disp = [uint32]2 }
    $h = $api::CreateFileW($Path, $access, [uint32]3, [IntPtr]::Zero, $disp, [uint32]2684354560, [IntPtr]::Zero)   # NO_BUFFERING | WRITE_THROUGH (0xA0000000 is a negative int in PowerShell)
    if ($h.IsInvalid) { $e = [System.Runtime.InteropServices.Marshal]::GetLastWin32Error(); throw ('Could not open ' + $Path + ': ' + (Get-FcErrorText $e)) }
    return $h
}

function Invoke-FcRaw {
    # one unbuffered read or write of $Len bytes at $Off, through the aligned buffer $Buf
    param($Handle, [int64]$Off, [int]$Len, $Buf, [switch]$Write)
    $api = Initialize-FcNative
    $np = [int64]0
    if (-not $api::SetFilePointerEx($Handle, $Off, [ref]$np, [uint32]0)) { $e = [System.Runtime.InteropServices.Marshal]::GetLastWin32Error(); throw ('Seek to ' + $Off + ' failed: ' + (Get-FcErrorText $e)) }
    $n = [uint32]0
    if ($Write) { $ok = $api::WriteFile($Handle, $Buf.Ptr, [uint32]$Len, [ref]$n, [IntPtr]::Zero) } else { $ok = $api::ReadFile($Handle, $Buf.Ptr, [uint32]$Len, [ref]$n, [IntPtr]::Zero) }
    if (-not $ok) { $e = [System.Runtime.InteropServices.Marshal]::GetLastWin32Error(); throw (@('Read', 'Write')[[int][bool]$Write] + ' at ' + $Off + ' failed: ' + (Get-FcErrorText $e)) }
    return [int]$n
}

function Get-FcRawLength($Handle) {
    $api = Initialize-FcNative
    $b = New-FcBuffer 4096
    try {
        $n = [uint32]0
        if (-not $api::DeviceIoControl($Handle, [uint32]0x0007405C, [IntPtr]::Zero, 0, $b.Ptr, 8, [ref]$n, [IntPtr]::Zero)) { return [int64]0 }
        return [System.Runtime.InteropServices.Marshal]::ReadInt64($b.Ptr)
    } finally { Remove-FcBuffer $b }
}

function Get-FcVolumePaths {
    # every volume on the disk, as \\.\Volume{guid} (letters can be missing; the GUID path is always there)
    param([int]$DiskNumber)
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($p in @(Get-Partition -DiskNumber $DiskNumber -ErrorAction SilentlyContinue)) {
        foreach ($a in @($p.AccessPaths)) { if ([string]$a -match '^\\\\\?\\(Volume\{[0-9a-fA-F-]+\})') { $out.Add(('\\.\' + $Matches[1])) } }
    }
    return $out.ToArray()
}

function Lock-FcVolumes {
    # FSCTL_LOCK_VOLUME + FSCTL_DISMOUNT_VOLUME on each volume, kept until Unlock-FcVolumes: Windows lets raw writes
    # over a volume only while it is locked, and nothing else writes to it meanwhile. Removable sticks cannot be taken
    # offline (Viper's way), so the probe locks instead. Returns @{ Handles; Failed }.
    param([string[]]$Paths)
    $api = Initialize-FcNative
    $hs = New-Object System.Collections.Generic.List[object]; $failed = ''
    foreach ($p in $Paths) {
        try {
            $h = Open-FcHandle -Path $p
            $n = [uint32]0
            if (-not $api::DeviceIoControl($h, [uint32]0x00090018, [IntPtr]::Zero, 0, [IntPtr]::Zero, 0, [ref]$n, [IntPtr]::Zero)) {
                $e = [System.Runtime.InteropServices.Marshal]::GetLastWin32Error(); $h.Dispose()
                $failed = ($p + ' could not be locked: ' + (Get-FcErrorText $e) + '. Close every window and program that uses this drive.'); break
            }
            [void]$api::DeviceIoControl($h, [uint32]0x00090020, [IntPtr]::Zero, 0, [IntPtr]::Zero, 0, [ref]$n, [IntPtr]::Zero)
            $hs.Add($h)
        } catch { $failed = $_.Exception.Message; break }
    }
    if ($failed) { Unlock-FcVolumes @{ Handles = $hs } }
    return @{ Handles = $hs; Failed = $failed }
}

function Unlock-FcVolumes($Lock) {
    $api = Initialize-FcNative
    foreach ($h in @($Lock.Handles)) {
        $n = [uint32]0
        try { [void]$api::DeviceIoControl($h, [uint32]0x0009001C, [IntPtr]::Zero, 0, [IntPtr]::Zero, 0, [ref]$n, [IntPtr]::Zero) } catch { }
        try { $h.Dispose() } catch { }
    }
    $Lock.Handles = @()
}

# ---------------------------------------------------------------------------
# The test pattern: pseudo-random, the same every time for the same place, and every 4 KiB sector starts with
# 'IFC1' + the run's id + its own place, so a sector found in the wrong place says where it came from.
# ---------------------------------------------------------------------------

function New-FcPattern {
    param([int]$Run = 0)
    $aes = $null
    try { $aes = [System.Security.Cryptography.Aes]::Create() } catch { }
    if (-not $aes) { $aes = New-Object System.Security.Cryptography.RijndaelManaged }
    $aes.Mode = 'CBC'; $aes.Padding = 'None'; $aes.KeySize = 128
    $key = New-Object byte[] 16; (New-Object System.Security.Cryptography.RNGCryptoServiceProvider).GetBytes($key)
    if ($Run -eq 0) { $r = New-Object byte[] 4; (New-Object System.Security.Cryptography.RNGCryptoServiceProvider).GetBytes($r); $Run = [BitConverter]::ToInt32($r, 0) -bor 1 }
    return @{ Aes = $aes; Key = $key; Run = $Run; RunBytes = [BitConverter]::GetBytes([int32]$Run); Zeros = (New-Object byte[] 0) }
}

function Get-FcPatternBytes {
    # $Len bytes (a multiple of 4096) of the pattern for the place $Pos (bytes from the start of the test space)
    param($Pat, [int64]$Pos, [int]$Len)
    if ($Pat.Zeros.Length -ne $Len) { $Pat.Zeros = New-Object byte[] $Len }
    $iv = New-Object byte[] 16
    [Array]::Copy([BitConverter]::GetBytes($Pos), 0, $iv, 0, 8); [Array]::Copy($Pat.RunBytes, 0, $iv, 8, 4)
    $enc = $Pat.Aes.CreateEncryptor($Pat.Key, $iv)
    $out = New-Object byte[] $Len
    [void]$enc.TransformBlock($Pat.Zeros, 0, $Len, $out, 0)
    $enc.Dispose()
    for ($o = 0; $o -lt $Len; $o += $script:FcBlock) {
        [Array]::Copy($script:FcMagic, 0, $out, $o, 4); [Array]::Copy($Pat.RunBytes, 0, $out, $o + 4, 4)
        [Array]::Copy([BitConverter]::GetBytes([int64]($Pos + $o)), 0, $out, $o + 8, 8)
    }
    return , $out
}

function Get-FcStamp {
    # the place a test sector says it belongs to, or -1 when it is not one of this run's sectors
    param([byte[]]$Data, [int]$Off, $Pat)
    for ($i = 0; $i -lt 4; $i++) { if ($Data[$Off + $i] -ne $script:FcMagic[$i]) { return [int64]-1 } }
    if ([BitConverter]::ToInt32($Data, $Off + 4) -ne $Pat.Run) { return [int64]-1 }
    return [BitConverter]::ToInt64($Data, $Off + 8)
}

function Compare-FcFast([byte[]]$A, [byte[]]$B) {
    # memcmp through pinned arrays: the fast path for "is this whole chunk right"
    if ($A.Length -ne $B.Length) { return $false }
    $api = Initialize-FcNative
    $ha = [System.Runtime.InteropServices.GCHandle]::Alloc($A, 'Pinned'); $hb = [System.Runtime.InteropServices.GCHandle]::Alloc($B, 'Pinned')
    try { return ($api::memcmp($ha.AddrOfPinnedObject(), $hb.AddrOfPinnedObject(), [UIntPtr][uint64]$A.Length) -eq 0) }
    finally { $ha.Free(); $hb.Free() }
}

function Measure-FcChunk {
    # sector by sector: how many bytes are good, overwritten (another place's test data) or changed, and where the
    # first bad sector is (bytes into the test space, -1 = none)
    param([byte[]]$Got, [byte[]]$Want, [int64]$Pos, $Pat)
    $r = @{ Good = [int64]0; Over = [int64]0; Changed = [int64]0; FirstBad = [int64]-1; OverFrom = [int64]-1 }
    if (Compare-FcFast $Got $Want) { $r.Good = [int64]$Got.Length; return $r }
    $bs = $script:FcBlock
    $api = Initialize-FcNative
    $ha = [System.Runtime.InteropServices.GCHandle]::Alloc($Got, 'Pinned'); $hb = [System.Runtime.InteropServices.GCHandle]::Alloc($Want, 'Pinned')
    try {
        $pa = $ha.AddrOfPinnedObject(); $pb = $hb.AddrOfPinnedObject()
        for ($o = 0; $o -lt $Got.Length; $o += $bs) {
            if ($api::memcmp([IntPtr]::Add($pa, $o), [IntPtr]::Add($pb, $o), [UIntPtr][uint64]$bs) -eq 0) { $r.Good += $bs; continue }
            if ($r.FirstBad -lt 0) { $r.FirstBad = $Pos + $o }
            $st = Get-FcStamp $Got $o $Pat
            if ($st -ge 0 -and $st -ne ($Pos + $o)) { $r.Over += $bs; if ($r.OverFrom -lt 0) { $r.OverFrom = $st } } else { $r.Changed += $bs }
        }
    } finally { $ha.Free(); $hb.Free() }
    return $r
}

# ---------------------------------------------------------------------------
# Drives: 'raw' (a real disk) and 'fake' (a test file that acts like a fake stick)
# ---------------------------------------------------------------------------

function Open-FcRawDevice {
    param([string]$Path)
    $h = Open-FcHandle -Path $Path
    $len = Get-FcRawLength $h
    if ($len -le 0) { $h.Dispose(); throw ('Could not read the size of ' + $Path + '.') }
    return @{ Kind = 'raw'; Path = $Path; Handle = $h; Length = [int64]$len; Buf = (New-FcBuffer (1MB)) }
}

function New-FcFakeDevice {
    <#
      A test FILE that acts like a fake stick. Claimed = the size it says it has. Real = the bytes it really keeps
      (the file's size). Module = where its addresses wrap round (0 = no wrap: writes past Real are lost and read back
      as zeros). CacheBlocks = a small cache of the last 4 KiB blocks written (a fake that answers from its cache).
    #>
    param([string]$Path, [int64]$Claimed, [int64]$Real, [int64]$Module = 0, [int]$CacheBlocks = 0)
    $fs = New-Object System.IO.FileStream($Path, 'OpenOrCreate', 'ReadWrite', 'Read')
    if ($fs.Length -ne $Real) { $fs.SetLength($Real) }
    return @{ Kind = 'fake'; Path = $Path; Stream = $fs; Length = $Claimed; Real = $Real; Module = $Module
              CacheBlocks = $CacheBlocks; Cache = (New-Object 'System.Collections.Generic.Dictionary[int64,byte[]]')
              CacheOrder = (New-Object 'System.Collections.Generic.Queue[int64]') }
}

function Get-FcFakePlace($Dev, [int64]$Off) {
    # where a fake drive really puts a block, or -1 (lost)
    $p = $Off; if ($Dev.Module -gt 0) { $p = $Off % $Dev.Module }
    if ($p -ge $Dev.Real) { return [int64]-1 }
    return $p
}

function Read-FcDevice {
    param($Dev, [int64]$Off, [int]$Len)
    if ($Off -lt 0 -or $Off + $Len -gt $Dev.Length) { throw ('Read past the end of the drive (' + $Off + ').') }
    $out = New-Object byte[] $Len
    if ($Dev.Kind -eq 'raw') {
        $done = 0
        while ($done -lt $Len) {
            $n = [Math]::Min($Len - $done, $Dev.Buf.Size)
            [void](Invoke-FcRaw -Handle $Dev.Handle -Off ($Off + $done) -Len $n -Buf $Dev.Buf)
            [System.Runtime.InteropServices.Marshal]::Copy($Dev.Buf.Ptr, $out, $done, $n); $done += $n
        }
        return , $out
    }
    $bs = $script:FcBlock
    for ($o = 0; $o -lt $Len; $o += $bs) {
        $a = $Off + $o
        if ($Dev.CacheBlocks -gt 0 -and $Dev.Cache.ContainsKey($a)) { [Array]::Copy($Dev.Cache[$a], 0, $out, $o, $bs); continue }
        $p = Get-FcFakePlace $Dev $a
        if ($p -lt 0) { continue }   # lost: reads back as zeros
        [void]$Dev.Stream.Seek($p, 'Begin'); [void]$Dev.Stream.Read($out, $o, $bs)
    }
    return , $out
}

function Write-FcDevice {
    param($Dev, [int64]$Off, [byte[]]$Data)
    $Len = $Data.Length
    if ($Off -lt 0 -or $Off + $Len -gt $Dev.Length) { throw ('Write past the end of the drive (' + $Off + ').') }
    if ($Dev.Kind -eq 'raw') {
        $done = 0
        while ($done -lt $Len) {
            $n = [Math]::Min($Len - $done, $Dev.Buf.Size)
            [System.Runtime.InteropServices.Marshal]::Copy($Data, $done, $Dev.Buf.Ptr, $n)
            [void](Invoke-FcRaw -Handle $Dev.Handle -Off ($Off + $done) -Len $n -Buf $Dev.Buf -Write); $done += $n
        }
        return
    }
    $bs = $script:FcBlock
    for ($o = 0; $o -lt $Len; $o += $bs) {
        $a = $Off + $o
        if ($Dev.CacheBlocks -gt 0) {
            $c = New-Object byte[] $bs; [Array]::Copy($Data, $o, $c, 0, $bs)
            if (-not $Dev.Cache.ContainsKey($a)) { $Dev.CacheOrder.Enqueue($a) }
            $Dev.Cache[$a] = $c
            while ($Dev.CacheOrder.Count -gt $Dev.CacheBlocks) { [void]$Dev.Cache.Remove($Dev.CacheOrder.Dequeue()) }
        }
        $p = Get-FcFakePlace $Dev $a
        if ($p -lt 0) { continue }
        [void]$Dev.Stream.Seek($p, 'Begin'); $Dev.Stream.Write($Data, $o, $bs)
    }
}

function Sync-FcDevice($Dev) {
    if ($Dev.Kind -eq 'raw') { [void](Initialize-FcNative)::FlushFileBuffers($Dev.Handle) } else { $Dev.Stream.Flush() }
}

function Close-FcDevice($Dev) {
    if (-not $Dev) { return }
    if ($Dev.Kind -eq 'raw') { try { $Dev.Handle.Dispose() } catch { }; Remove-FcBuffer $Dev.Buf }
    else { try { $Dev.Stream.Dispose() } catch { } }
}

# ---------------------------------------------------------------------------
# The journal: every block the probe overwrites, saved before it is written (801A)
# Format: 'IANFCJ01', int64 claimed size, then records [int64 place][int32 length][bytes].
# ---------------------------------------------------------------------------

function New-FcJournal {
    param([string]$Path, [int64]$Claimed)
    $j = @{ Path = $Path; Items = (New-Object System.Collections.Generic.List[object]); Stream = $null }
    if ($Path) {
        $j.Stream = New-Object System.IO.FileStream($Path, 'Create', 'Write', 'Read')
        $h = [System.Text.Encoding]::ASCII.GetBytes('IANFCJ01'); $j.Stream.Write($h, 0, 8)
        $c = [BitConverter]::GetBytes($Claimed); $j.Stream.Write($c, 0, 8); $j.Stream.Flush($true)
    }
    return $j
}

function Add-FcJournal($J, [int64]$Off, [byte[]]$Data) {
    $J.Items.Add(@{ Off = $Off; Data = $Data })
    if ($J.Stream) {
        $J.Stream.Write([BitConverter]::GetBytes($Off), 0, 8); $J.Stream.Write([BitConverter]::GetBytes([int32]$Data.Length), 0, 4)
        $J.Stream.Write($Data, 0, $Data.Length); $J.Stream.Flush($true)
    }
}

function Read-FcJournal {
    param([string]$Path)
    $b = [System.IO.File]::ReadAllBytes($Path)
    if ($b.Length -lt 16 -or [System.Text.Encoding]::ASCII.GetString($b, 0, 8) -ne 'IANFCJ01') { throw ($Path + ' is not a Litmus journal.') }
    $out = @{ Claimed = [BitConverter]::ToInt64($b, 8); Items = (New-Object System.Collections.Generic.List[object]); Torn = $false }
    $o = 16
    while ($o + 12 -le $b.Length) {
        $off = [BitConverter]::ToInt64($b, $o); $len = [BitConverter]::ToInt32($b, $o + 8)
        if ($len -le 0 -or $o + 12 + $len -gt $b.Length) { $out.Torn = $true; break }   # the last record was cut off
        $d = New-Object byte[] $len; [Array]::Copy($b, $o + 12, $d, 0, $len)
        $out.Items.Add(@{ Off = $off; Data = $d }); $o += 12 + $len
    }
    return $out
}

function Restore-FcJournal {
    # puts every saved block back, the LAST saved first: when two places are really one (the drive wraps), the
    # earliest copy - the one read before anything was written there - is written last and wins.
    # $Module / $Real (from the probe, when known): two places that are one cell are checked once, against the copy
    # read first; places the drive does not keep are not checked. A saved block that holds the probe's own test data
    # is not checked either: that place is the same cell as one saved before it, and the user's data is in that copy.
    param($Dev, $Items, [int64]$Module = 0, [int64]$Real = 0)
    $n = 0; $bad = 0
    for ($i = $Items.Count - 1; $i -ge 0; $i--) { Write-FcDevice $Dev $Items[$i].Off $Items[$i].Data; $n++ }
    Sync-FcDevice $Dev
    # read the earliest copy of every cell back: that is what the drive must hold now
    $seen = @{}
    for ($i = 0; $i -lt $Items.Count; $i++) {
        $it = $Items[$i]
        $cell = $it.Off; if ($Module -gt 0) { $cell = $it.Off % $Module }
        if ($Real -gt 0 -and $cell -ge $Real) { continue }
        if ($seen.ContainsKey($cell)) { continue }; $seen[$cell] = $true
        if ($it.Data.Length -eq $script:FcBlock -and [BitConverter]::ToInt32($it.Data, 0) -eq [BitConverter]::ToInt32($script:FcMagic, 0)) { continue }
        if (-not (Compare-FcFast (Read-FcDevice $Dev $it.Off $it.Data.Length) $it.Data)) { $bad++ }
    }
    return @{ Written = $n; Mismatch = $bad }
}

function Close-FcJournal($J, [switch]$Delete) {
    if ($J.Stream) { try { $J.Stream.Dispose() } catch { }; $J.Stream = $null }
    if ($Delete -and $J.Path) { try { Remove-Item -LiteralPath $J.Path -Force -ErrorAction Stop } catch { } }
}

# ---------------------------------------------------------------------------
# Quick probe (800A, 801A)
# ---------------------------------------------------------------------------

function Invoke-FcProbe {
    <#
      Finds the real size of the drive in seconds. Base = a block at 64 KiB (the gap before the first partition on
      MBR and GPT sticks); a cache-flush zone follows it (1 MiB, rewritten after every test write, so a fake cannot
      answer from a small cache). Steps:
        1. Base + 2^k for k = 21, 22, ...: write a marker there and look at base. If base now holds that marker, the
           drive's addresses wrap round at 2^k; if the place itself does not give its marker back, it is past the real
           flash. The last good place and the first bad one bound the real size.
        2. Binary search between them, to 4 KiB.
        3. 16 places spread over the good part, to catch a drive that is bad in the middle.
      Every block written is saved first (journal) and put back at the end, even when something failed.
    #>
    # $OnTest (optional): called after every test with (tests done, tests expected in all); the expected count is an
    # estimate that is made exact as the steps go (doubling, then the search, then the 16 spread places)
    param($Dev, [string]$JournalPath = '', [scriptblock]$Progress = $null, [int64]$FlushBytes = 1MB, [scriptblock]$OnTest = $null)
    $bs = $script:FcBlock
    $started = Get-Date
    $pat = New-FcPattern
    $base = [int64]65536
    $fz = $base + $bs
    $res = [ordered]@{ Claimed = $Dev.Length; Real = [int64]0; Verdict = ''; Kind = ''; Module = [int64]0; Tests = 0
                       Seconds = 0.0; Restored = $false; RestoreNote = ''; Log = (New-Object System.Collections.Generic.List[string]); BadAt = [int64]-1 }
    $J = New-FcJournal -Path $JournalPath -Claimed $Dev.Length
    $fill = 0
    $say = { param($t) $res.Log.Add($t); if ($Progress) { & $Progress $t } }
    $put = {
        param([int64]$Off, [byte[]]$Data)
        Add-FcJournal $J $Off (Read-FcDevice $Dev $Off $Data.Length)
        Write-FcDevice $Dev $Off $Data
    }
    $flush = {
        $script:FcFillN++
        Write-FcDevice $Dev $fz (Get-FcPatternBytes $pat ([int64]1TB * 64 + $script:FcFillN * $FlushBytes) ([int]$FlushBytes))
        Sync-FcDevice $Dev
    }
    $baseMark = Get-FcPatternBytes $pat $base $bs
    # one test: 'good', 'bad' (the place does not keep it) or 'wrap' (it landed on base)
    $test = {
        param([int64]$X)
        $res.Tests++
        if ($OnTest) { try { & $OnTest $res.Tests ([Math]::Max($script:FcEst, $res.Tests)) } catch { } }
        $m = Get-FcPatternBytes $pat $X $bs
        & $put $X $m
        & $flush
        $b = Read-FcDevice $Dev $base $bs
        if (-not (Compare-FcFast $b $baseMark)) {
            Write-FcDevice $Dev $base $baseMark; Sync-FcDevice $Dev
            if (Compare-FcFast $b $m) { return 'wrap' }
            return 'bad'
        }
        if (Compare-FcFast (Read-FcDevice $Dev $X $bs) $m) { return 'good' }
        return 'bad'
    }
    # the doubling steps from 2 MB to the end, plus the 16 spread places (a real drive needs no search)
    $script:FcEst = 16 + 1 + [int][Math]::Ceiling([Math]::Log([Math]::Max(2.0, ($Dev.Length - $base) / [double]2MB), 2))
    $script:FcFillN = 0
    try {
        if ($Dev.Length -lt 4MB) { throw 'This drive is smaller than 4 MB; there is nothing to probe.' }
        & $say ('Says it holds ' + (Format-FcSize $Dev.Length) + '.')
        & $put $base $baseMark
        # the flush zone's own contents are saved once, before it is first written
        Add-FcJournal $J $fz (Read-FcDevice $Dev $fz ([int]$FlushBytes))
        & $flush
        if (-not (Compare-FcFast (Read-FcDevice $Dev $base $bs) $baseMark)) {
            $res.Verdict = 'broken'; & $say 'It does not even keep what is written near its start.'
        }
    if ($res.Verdict -ne 'broken') {
        $last = [int64]([Math]::Floor(($Dev.Length - $bs) / $bs)) * $bs
        $lo = $fz + $FlushBytes; $hi = [int64]-1
        $k = 21
        while ($true) {
            $x = $base + [int64][Math]::Pow(2, $k)
            if ($x -gt $last) { $x = $last }
            $t = & $test $x
            if ($t -eq 'good') { $lo = $x } else {
                $hi = $x
                if ($t -eq 'wrap') { $res.Kind = 'wrap'; $res.Module = $x - $base; & $say ('Writing at ' + (Format-FcSize $x) + ' landed back at the start: it wraps round at ' + (Format-FcSize $res.Module) + '.') }
                else { $res.Kind = 'drop'; & $say ('Nothing written at ' + (Format-FcSize $x) + ' could be read back.') }
                break
            }
            if ($x -ge $last) { break }
            $k++
        }
        if ($hi -ge 0) {
            # a drive that wraps at 2^k holds no more than that; past it, a place reads back as itself (the same cell)
            if ($res.Kind -eq 'wrap' -and $res.Module -gt $lo -and $res.Module -lt $hi) { $hi = $res.Module }
            $script:FcEst = $res.Tests + 16 + [int][Math]::Ceiling([Math]::Log([Math]::Max(2.0, ($hi - $lo) / [double]$bs), 2))
            while ($hi - $lo -gt $bs) {
                $mid = $lo + [int64]([Math]::Floor(($hi - $lo) / 2 / $bs)) * $bs
                if ($mid -le $lo) { break }
                if ((& $test $mid) -eq 'good') { $lo = $mid } else { $hi = $mid }
            }
            $res.Real = $lo + $bs
        } else { $res.Real = $Dev.Length }
        # spread check over the good part
        $top = $res.Real - $bs; $from = $fz + $FlushBytes
        $script:FcEst = $res.Tests + 16
        if ($top -gt $from) {
            for ($i = 1; $i -le 16; $i++) {
                $x = $from + [int64]([Math]::Floor(($top - $from) * $i / 17 / $bs)) * $bs
                if ((& $test $x) -ne 'good') { $res.BadAt = $x; break }
            }
        }
        if ($res.BadAt -ge 0) { $res.Verdict = 'damaged'; & $say ('A place inside the good part, at ' + (Format-FcSize $res.BadAt) + ', did not keep what was written.') }
        elseif ($res.Real -ge $Dev.Length) { $res.Verdict = 'real'; & $say 'Every place tested kept what was written: the size is real.' }
        else { $res.Verdict = 'fake'; & $say ('Really holds about ' + (Format-FcSize $res.Real) + '.') }
    }
    } catch {
        $res.Verdict = 'error'; & $say ('Stopped: ' + $_.Exception.Message)
    } finally {
        try {
            $kr = [int64]0; if ($res.Verdict -in @('fake', 'damaged') -and $res.Real -gt 0) { $kr = $res.Real }
            $r = Restore-FcJournal -Dev $Dev -Items $J.Items -Module $res.Module -Real $kr
            $res.Restored = ($r.Mismatch -eq 0)
            $res.RestoreNote = ('Put back ' + $J.Items.Count + ' saved blocks; ' + $(if ($r.Mismatch) { [string]$r.Mismatch + ' did not read back the same.' } else { 'all read back the same.' }))
        } catch { $res.RestoreNote = ('Putting the saved blocks back failed: ' + $_.Exception.Message) }
        & $say $res.RestoreNote
        Close-FcJournal $J -Delete:([bool]$res.Restored)
        $res.Seconds = [Math]::Round(((Get-Date) - $started).TotalSeconds, 1)
    }
    return [pscustomobject]$res
}

# ---------------------------------------------------------------------------
# Fill test (800A, 802B): file stores
# ---------------------------------------------------------------------------

function New-FcFolderStore {
    # real files in <volume>\IanitorFakeCheck, unbuffered and write-through
    param([string]$Root)
    $dir = Join-Path $Root 'IanitorFakeCheck'
    if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir) }
    return @{ Kind = 'folder'; Dir = $dir; Buf = (New-FcBuffer (1MB)); Open = $null; OpenIndex = -1; Sizes = @{} }
}

function New-FcFakeVolume {
    # test files laid end to end on a fake drive, after a 1 MiB "file system" area
    param($Dev)
    return @{ Kind = 'fakevol'; Dev = $Dev; Start = [int64]1MB; Sizes = @{}; Places = @{}; Next = [int64]1MB }
}

function Get-FcStoreFree($Store) {
    if ($Store.Kind -eq 'fakevol') { return [int64]($Store.Dev.Length - $Store.Next) }
    $d = New-Object System.IO.DriveInfo(([string]$Store.Dir).Substring(0, 1))
    return [int64]$d.AvailableFreeSpace
}

function Get-FcFilePath($Store, [int]$I) { return (Join-Path $Store.Dir ('{0:D4}.fc' -f $I)) }

function Write-FcStoreFile {
    # writes file $I in one go from $Writer, a script block that hands back the next chunk (or $null at the end)
    param($Store, [int]$I, [int64]$Size, [int]$Chunk, [scriptblock]$Next)
    if ($Store.Kind -eq 'fakevol') {
        $at = $Store.Next; $Store.Places[$I] = $at; $Store.Sizes[$I] = $Size; $Store.Next += $Size
        for ($o = [int64]0; $o -lt $Size; $o += $Chunk) { Write-FcDevice $Store.Dev ($at + $o) (& $Next $o) }
        Sync-FcDevice $Store.Dev
        return
    }
    $h = Open-FcHandle -Path (Get-FcFilePath $Store $I) -How create
    try {
        for ($o = [int64]0; $o -lt $Size; $o += $Chunk) {
            $d = & $Next $o
            [System.Runtime.InteropServices.Marshal]::Copy($d, 0, $Store.Buf.Ptr, $d.Length)
            [void](Invoke-FcRaw -Handle $h -Off $o -Len $d.Length -Buf $Store.Buf -Write)
        }
        [void](Initialize-FcNative)::FlushFileBuffers($h)
    } finally { $h.Dispose() }
    $Store.Sizes[$I] = $Size
}

function Read-FcStoreFile {
    param($Store, [int]$I, [int64]$Off, [int]$Len)
    if ($Store.Kind -eq 'fakevol') { return , (Read-FcDevice $Store.Dev ($Store.Places[$I] + $Off) $Len) }
    if ($Store.OpenIndex -ne $I) {
        if ($Store.Open) { $Store.Open.Dispose() }
        $Store.Open = Open-FcHandle -Path (Get-FcFilePath $Store $I) -ReadOnly; $Store.OpenIndex = $I
    }
    $n = Invoke-FcRaw -Handle $Store.Open -Off $Off -Len $Len -Buf $Store.Buf
    $out = New-Object byte[] $Len
    [System.Runtime.InteropServices.Marshal]::Copy($Store.Buf.Ptr, $out, 0, $n)
    return , $out
}

function Remove-FcStoreFiles($Store) {
    # the test files go, whatever happened (802B)
    if ($Store.Kind -eq 'fakevol') { $Store.Sizes = @{}; $Store.Places = @{}; $Store.Next = $Store.Start; return 0 }
    if ($Store.Open) { try { $Store.Open.Dispose() } catch { }; $Store.Open = $null; $Store.OpenIndex = -1 }
    $n = 0
    foreach ($f in @(Get-ChildItem -LiteralPath $Store.Dir -Filter '*.fc' -File -ErrorAction SilentlyContinue)) { try { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop; $n++ } catch { } }
    try { if (-not @(Get-ChildItem -LiteralPath $Store.Dir -Force -ErrorAction Stop).Count) { Remove-Item -LiteralPath $Store.Dir -Force -ErrorAction Stop } } catch { }
    return $n
}

function Close-FcStore($Store) {
    if ($Store.Kind -eq 'folder') { if ($Store.Open) { try { $Store.Open.Dispose() } catch { } }; Remove-FcBuffer $Store.Buf }
}

function Invoke-FcFill {
    <#
      Fills the free space with test files of $FileBytes (1 GiB in use), $Chunk bytes at a time. After each file:
      reads up to 16 sample chunks of that file and one sample chunk from every earlier file; the first fault stops
      the test (802A, 3 Dec). With no fault: reads everything back once and counts good / overwritten / changed (802B). The test files
      are removed at the end, on a fault, on Stop and on an error. $Progress gets a hashtable; $StopCheck returns
      $true to stop. $Limit caps the bytes written (tests).
    #>
    param($Store, [int64]$FileBytes = 1GB, [int]$Chunk = 1MB, [int64]$Margin = 16MB, [int64]$Limit = 0,
          [scriptblock]$Progress = $null, [scriptblock]$StopCheck = $null)
    $pat = New-FcPattern
    $started = Get-Date
    $free = (Get-FcStoreFree $Store) - $Margin
    if ($Limit -gt 0 -and $free -gt $Limit) { $free = $Limit }
    $total = [int64]([Math]::Floor([Math]::Max(0, $free) / $Chunk)) * $Chunk
    $res = [ordered]@{ Total = $total; Written = [int64]0; Good = [int64]0; Over = [int64]0; Changed = [int64]0
                       FirstBad = [int64]-1; OverFrom = [int64]-1; Verdict = ''; StoppedAt = ''; WriteSec = 0.0; ReadSec = 0.0
                       WriteMBs = 0.0; ReadMBs = 0.0; Files = 0; Removed = 0; Seconds = 0.0; FullRead = $false
                       Log = (New-Object System.Collections.Generic.List[string]) }
    $wsw = New-Object System.Diagnostics.Stopwatch; $rsw = New-Object System.Diagnostics.Stopwatch
    $files = New-Object System.Collections.Generic.List[object]   # @{ I; Pos; Size }
    $report = {
        param($phase, [int64]$done, [int64]$of)
        if ($Progress) {
            $wm = 0.0; if ($wsw.Elapsed.TotalSeconds -gt 0) { $wm = ($res.Written / 1MB) / $wsw.Elapsed.TotalSeconds }
            $rm = 0.0; if ($rsw.Elapsed.TotalSeconds -gt 0) { $rm = (($res.Good + $res.Over + $res.Changed) / 1MB) / $rsw.Elapsed.TotalSeconds }
            & $Progress @{ Phase = $phase; Done = $done; Of = $of; WriteMBs = $wm; ReadMBs = $rm }
        }
    }
    $check = {
        # one chunk of file $f at $o: returns the Measure-FcChunk result, and adds it to the totals when $count
        param($f, [int64]$o, [int]$len, [bool]$count)
        $rsw.Start(); $got = Read-FcStoreFile $Store $f.I $o $len; $rsw.Stop()
        $m = Measure-FcChunk -Got $got -Want (Get-FcPatternBytes $pat ($f.Pos + $o) $len) -Pos ($f.Pos + $o) -Pat $pat
        if ($count) { $res.Good += $m.Good; $res.Over += $m.Over; $res.Changed += $m.Changed }
        if ($m.FirstBad -ge 0 -and ($res.FirstBad -lt 0 -or $m.FirstBad -lt $res.FirstBad)) { $res.FirstBad = $m.FirstBad }
        if ($m.OverFrom -ge 0 -and $res.OverFrom -lt 0) { $res.OverFrom = $m.OverFrom }
        return $m
    }
    try {
        $pos = [int64]0; $i = 1; $fault = $false
        if ($total -lt $Chunk) { $res.Verdict = 'nospace'; $res.Log.Add('There is not enough free space to test.') }
        while ($res.Verdict -ne 'nospace' -and $pos -lt $total -and -not $fault) {
            if ($StopCheck -and (& $StopCheck)) { $res.Verdict = 'stopped'; break }
            $size = [Math]::Min($FileBytes, $total - $pos)
            $f = @{ I = $i; Pos = $pos; Size = $size }
            $wsw.Start()
            # no GetNewClosure: the block runs inside Write-FcStoreFile and finds $pat, $pos and $Chunk up the call chain
            Write-FcStoreFile -Store $Store -I $i -Size $size -Chunk $Chunk -Next {
                param([int64]$o)
                $res.Written = $pos + $o
                if ($o -gt 0 -and ($o / $Chunk) % 64 -eq 0) { $wsw.Stop(); & $report 'writing' $res.Written $total; $wsw.Start() }
                return , (Get-FcPatternBytes $pat ($pos + $o) $Chunk)
            }
            $wsw.Stop()
            $files.Add($f); $res.Files = $files.Count
            $res.Written = $pos + $size
            & $report 'writing' $res.Written $total
            # 802A: samples of this file, not all of it: the first and last chunk and up to 14 spread between (about
            # 1.6 % of a 1 GiB file), so a good stick costs a write and ONE full read; the full read-back below checks
            # every byte. A drive that drops what is written past its real size reads wrong at the first sample.
            $slots = [int64][Math]::Max(1, [Math]::Floor($size / $Chunk))
            $picks = New-Object System.Collections.Generic.SortedSet[int64]
            [void]$picks.Add(0); [void]$picks.Add($slots - 1)
            for ($k = 1; $k -le 14; $k++) { [void]$picks.Add([int64][Math]::Floor($k * $slots / 15)) }
            foreach ($s in $picks) {
                $o = $s * $Chunk; $len = [int][Math]::Min([int64]$Chunk, $size - $o)
                if ($len -le 0) { continue }
                $m = & $check $f $o $len $false
                if ($m.FirstBad -ge 0) { $fault = $true; break }
            }
            # a sample chunk from every earlier file (a different place each round)
            if (-not $fault) {
                foreach ($e in $files) {
                    if ($e.I -eq $i) { continue }
                    $slots = [int64][Math]::Max(1, [Math]::Floor($e.Size / $Chunk))
                    $o = [int64](($i * 7919 + $e.I * 104729) % $slots) * $Chunk
                    $m = & $check $e $o $Chunk $false
                    if ($m.FirstBad -ge 0) { $fault = $true; break }
                }
            }
            $pos += $size; $i++
        }
        if ($res.Verdict -eq 'nospace') { }
        elseif ($res.Verdict -eq 'stopped') { $res.Log.Add('Stopped by the user after ' + (Format-FcSize $res.Written) + '.') }
        elseif ($fault) {
            $res.Verdict = 'bad'
            $res.Log.Add('Fault found: the test data goes bad from about ' + (Format-FcSize $res.FirstBad) + ' in.')
            if ($res.OverFrom -ge 0) { $res.Log.Add('That place holds data written at ' + (Format-FcSize $res.OverFrom) + ': the drive wraps round.') }
        } else {
            # every byte back once more
            $res.FullRead = $true
            $res.Good = 0; $res.Over = 0; $res.Changed = 0
            $done = [int64]0
            foreach ($f in $files) {
                for ($o = [int64]0; $o -lt $f.Size; $o += $Chunk) {
                    [void](& $check $f $o $Chunk $true); $done += $Chunk
                    if (($done / $Chunk) % 64 -eq 0) { & $report 'reading' $done $total }
                    if ($StopCheck -and (& $StopCheck)) { $res.Verdict = 'stopped'; break }
                }
                & $report 'reading' $done $total
                if ($res.Verdict -eq 'stopped') { break }
            }
            if ($res.Verdict -ne 'stopped') {
                if ($res.Over -eq 0 -and $res.Changed -eq 0) { $res.Verdict = 'good'; $res.Log.Add('All ' + (Format-FcSize $res.Good) + ' of test data read back right.') }
                else { $res.Verdict = 'bad'; $res.Log.Add('Read back: ' + (Format-FcSize $res.Good) + ' good, ' + (Format-FcSize $res.Over) + ' overwritten, ' + (Format-FcSize $res.Changed) + ' changed.') }
            } else { $res.Log.Add('Stopped by the user while reading back.') }
        }
    } catch {
        $res.Verdict = 'error'; $res.Log.Add('Stopped: ' + $_.Exception.Message)
    } finally {
        try { $res.Removed = Remove-FcStoreFiles $Store } catch { $res.Log.Add('Removing the test files failed: ' + $_.Exception.Message) }
        $res.WriteSec = [Math]::Round($wsw.Elapsed.TotalSeconds, 1); $res.ReadSec = [Math]::Round($rsw.Elapsed.TotalSeconds, 1)
        if ($res.WriteSec -gt 0) { $res.WriteMBs = [Math]::Round(($res.Written / 1MB) / $wsw.Elapsed.TotalSeconds, 1) }
        $readBytes = $res.Good + $res.Over + $res.Changed
        if ($res.FullRead -and $rsw.Elapsed.TotalSeconds -gt 0) { $res.ReadMBs = [Math]::Round(($readBytes / 1MB) / $rsw.Elapsed.TotalSeconds, 1) }
        $res.Seconds = [Math]::Round(((Get-Date) - $started).TotalSeconds, 1)
    }
    return [pscustomobject]$res
}

# ---------------------------------------------------------------------------
# Make it usable at the real size (806B): one MBR partition, formatted
# ---------------------------------------------------------------------------

function Get-FcFixPlan {
    # the diskpart script; MBR (GPT writes a copy of its table at the claimed end, which a fake wraps onto its start)
    param([int]$DiskNumber, [int64]$RealBytes)
    $mb = [int64][Math]::Floor($RealBytes / 1MB) - 2
    if ($mb -lt 8) { throw 'The real size is too small to make a partition on.' }
    $fsName = 'exfat'; if ($mb -le 32768) { $fsName = 'fat32' }
    $gb = [int][Math]::Floor($RealBytes / 1000000000)
    if ($gb -ge 1) { $label = ('REAL' + $gb + 'GB') } else { $label = ('REAL' + [int][Math]::Floor($RealBytes / 1000000) + 'MB') }
    if ($label.Length -gt 11) { $label = $label.Substring(0, 11) }
    $lines = @(('select disk ' + $DiskNumber), 'clean', 'convert mbr', ('create partition primary size=' + $mb),
               ('format fs=' + $fsName + ' quick label=' + $label), 'assign')
    return [pscustomobject]@{ Script = ($lines -join "`r`n"); SizeMB = $mb; FileSystem = $fsName.ToUpper(); Label = $label }
}

# ---------------------------------------------------------------------------
# Words and the report (807B)
# ---------------------------------------------------------------------------

function Format-FcSize([double]$B) {
    # 1506 1523: this tool sets a size against what is printed on the drive, so DECIMAL units (1 GB = 1000 MB), through the
    # one shared format (-Decimal). The old own code stays for a build that has not shipped the shared file.
    if (Get-Command Format-IanitorDiskSize -ErrorAction SilentlyContinue) { return (Format-IanitorDiskSize -Bytes $B -Decimal) }
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    if ($B -ge 1e12) { return ($B / 1e12).ToString('0.00', $inv) + ' TB' }
    if ($B -ge 1e9) { return ($B / 1e9).ToString('0.0', $inv) + ' GB' }
    if ($B -ge 1e6) { return ($B / 1e6).ToString('0', $inv) + ' MB' }
    return ($B / 1e3).ToString('0', $inv) + ' KB'
}

function Format-FcDuration([double]$S) {
    if ($S -lt 60) { return ([int][Math]::Round($S)).ToString() + ' s' }
    $t = [TimeSpan]::FromSeconds($S)
    if ($t.TotalHours -ge 1) { return ('{0} h {1:D2} min' -f [int][Math]::Floor($t.TotalHours), $t.Minutes) }
    return ('{0} min {1:D2} s' -f $t.Minutes, $t.Seconds)
}

function Get-FcVerdictText {
    # one line for the window and the report
    param($Probe, $Fill)
    if ($Probe) {
        switch ($Probe.Verdict) {
            'fake'    { return ('FAKE: it says ' + (Format-FcSize $Probe.Claimed) + ' but only holds about ' + (Format-FcSize $Probe.Real) + '. Do not store anything important on it. You can make it usable at its real size.') }
            'damaged' { return 'DAMAGED: part of it does not keep what is written. Do not store files you need on it.' }
            'broken'  { return 'FAILED: it does not keep what is written near its start. Do not use it.' }
            'error'   { return 'The quick check could not finish. Nothing is known about this drive yet. Try again.' }
        }
    }
    if ($Fill) {
        switch ($Fill.Verdict) {
            'good'    { return 'GOOD: the size is real and all the free space read back correctly.' }
            'bad'     { return 'DAMAGED: the free space does not keep what is written. Do not store files you need on it.' }
            'stopped' { return 'The size is real; the full test was stopped before the end.' }
            'error'   { return 'The size is real; the full test could not finish.' }
            'nospace' { return 'The size is real; there was no free space for a full test.' }
        }
    }
    if ($Probe -and $Probe.Verdict -eq 'real') { return 'REAL SIZE: every place tested kept what was written. The full test checks every byte.' }
    return ''
}

function Format-FcReport {
    param($Drive, $Probe, $Fill, $Fix, [string]$RunOn = '')
    $L = New-Object System.Collections.Generic.List[string]
    $L.Add('LITMUS - FAKE DRIVE CHECK (made by Ianitor)')
    $L.Add(('Time:       ' + (Get-Date -Format 'yyyy-MM-dd HH:mm')))
    if ($RunOn) { $L.Add(('Run on:     ' + $RunOn)) }
    $L.Add(('Drive:      ' + [string]$Drive.Model + '  (disk ' + $Drive.Number + ', ' + $Drive.Bus + ')'))
    if ($Drive.Serial) { $L.Add(('Serial:     ' + [string]$Drive.Serial)) }
    $L.Add(('Size on the label: ' + (Format-FcSize $Drive.Size) + '  (' + ([int64]$Drive.Size).ToString([System.Globalization.CultureInfo]::InvariantCulture) + ' bytes)'))
    $L.Add('')
    $L.Add(('VERDICT:    ' + (Get-FcVerdictText $Probe $Fill)))
    if ($Probe) {
        $L.Add(''); $L.Add('Quick probe')
        $L.Add(('  Real size:  about ' + (Format-FcSize $Probe.Real) + '  (' + $Probe.Real + ' bytes)'))
        if ($Probe.Kind -eq 'wrap') { $L.Add(('  Wraps at:   ' + (Format-FcSize $Probe.Module) + ' (data written past this point overwrites the start of the drive)')) }
        if ($Probe.Kind -eq 'drop') { $L.Add('  Beyond that point: data is lost') }
        $L.Add(('  Places tested: ' + $Probe.Tests + ' (' + (Format-FcDuration $Probe.Seconds) + ')'))
        $rn = [string]$Probe.RestoreNote -replace '^Put back (\d+) saved blocks; all read back the same\.$', '$1 saved blocks were put back; all of them read back the same.' -replace '^Put back (\d+) saved blocks; (\d+) did not read back the same\.$', '$1 saved blocks were put back; $2 did not read back the same.'
        $L.Add(('  Your files on the drive: ' + $rn))
        foreach ($t in $Probe.Log) { $L.Add(('  - ' + $t)) }
    }
    if ($Fill) {
        $L.Add(''); $L.Add('Fill test')
        $L.Add(('  Written:    ' + (Format-FcSize $Fill.Written) + ' of ' + (Format-FcSize $Fill.Total) + ' free, at ' + $Fill.WriteMBs + ' MB/s'))
        if ($Fill.FullRead) {
            $L.Add(('  Read back:  ' + (Format-FcSize ($Fill.Good + $Fill.Over + $Fill.Changed)) + ' at ' + $Fill.ReadMBs + ' MB/s'))
            $L.Add(('  Good:       ' + (Format-FcSize $Fill.Good)))
            $L.Add(('  Overwritten:' + ' ' + (Format-FcSize $Fill.Over)))
            $L.Add(('  Changed:    ' + (Format-FcSize $Fill.Changed)))
        }
        if ($Fill.FirstBad -ge 0) { $L.Add(('  Bad from:   about ' + (Format-FcSize $Fill.FirstBad) + ' into the test data')) }
        $L.Add(('  Time:       ' + (Format-FcDuration $Fill.Seconds) + '; test files deleted: ' + $Fill.Removed))
        foreach ($t in $Fill.Log) { $L.Add(('  - ' + $t)) }
    }
    if ($Fix) {
        $L.Add(''); $L.Add('Made usable at its real size')
        $L.Add(('  ' + [string]$Fix))
    }
    $L.Add('')
    $L.Add('Method after f3 (Fight Flash Fraud) by Digirati. Ianitor''s own code.')
    # Erlend 5 Dec: a small easter egg, the report's last line on a fake verdict only
    if ($Probe -and [string]$Probe.Verdict -eq 'fake') { $L.Add('Thought internalised: The stick lied about its size. You will never trust a 2 TB stick for 9 euros again.') }
    return ($L -join "`r`n")
}

function Get-FcReportName {
    param($Drive)
    $id = ([string]$Drive.Serial -replace '[^A-Za-z0-9]', ''); if ($id.Length -gt 12) { $id = $id.Substring($id.Length - 12) }
    if (-not $id) { $id = 'disk' + $Drive.Number }
    return ('fakecheck-' + $id + '-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt')
}

# ---------------------------------------------------------------------------
# Which drives (803A): USB and SD only, plus virtual test disks; Viper's refusals come first
# ---------------------------------------------------------------------------

$script:FcBuses = @('USB', 'SD', 'MMC', 'File Backed Virtual')

function Add-FcRefusals {
    # adds this tool's own rule to a Viper-style disk card
    param($Disk)
    # 1507: Viper's list words every refusal for a wipe; here the "outside" one is about a test (the shared words)
    $r = @(foreach ($x in @($Disk.Refuse)) {
        if ([string]$x -match 'only virtual test disks \(VHD/VHDX\) can be wiped\.$' -and (Get-Command Get-IanitorWhy -ErrorAction SilentlyContinue)) { Get-IanitorWhy -Reason outside -Doing test } else { $x }
    })
    if ($script:FcBuses -notcontains [string]$Disk.Bus) {
        $r += ('This is an internal disk (' + $Disk.Bus + '). Litmus tests USB sticks and SD cards only; to test an SSD, put it in a USB enclosure.')
    }
    if ($Disk.IsReadOnly) { $r += 'This drive is write-protected (a switch on an SD card?), so it cannot be tested.' }
    $Disk.Refuse = $r
    return $Disk
}

function Get-FcVolumeLetter {
    # the volume the fill test uses: the largest partition with a letter
    param($Disk)
    $best = $null
    foreach ($p in @($Disk.Partitions)) { if ($p -and $p.Letter -and ([string]$p.Letter).Trim()) { if (-not $best -or [int64]$p.Size -gt [int64]$best.Size) { $best = $p } } }
    if ($best) { return ([string]$best.Letter).Substring(0, 1).ToUpper() }
    return ''
}
