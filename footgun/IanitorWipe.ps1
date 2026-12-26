<#
  IanitorWipe.ps1 - Viper's library: the disk model, the safety checks, and the native calls that ask a drive what
  it can do and tell it to erase itself. PURE LIBRARY: dot-source it; it runs nothing on load.

  Used by ianitor-footgun.ps1 (the window) and IanitorWipeWorker.ps1 (one wipe, in its own hidden process).
  Decisions: Q130-141 (Erlend, 1 Dec 2026). Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1 + IanitorCommon.ps1.

  Native calls go through a dynamic P/Invoke type (no C# compiler in the PE; the Wi-Fi catalog pattern) with
  SetLastError, so a refusal can say why. Routes (Microsoft's StorNVMe command table, read 1 Dec 2026):
    NVMe Sanitize 84h and Format NVM 80h   IOCTL_STORAGE_PROTOCOL_COMMAND (WinPE)
    NVMe crypto erase                       IOCTL_STORAGE_REINITIALIZE_MEDIA (fallback)
    NVMe identify / sanitize log            IOCTL_STORAGE_QUERY_PROPERTY, protocol-specific
    SATA identify, Sanitize, Secure Erase,  IOCTL_ATA_PASS_THROUGH (WinPE's StorAHCI sends no freeze lock;
    HPA / DCO                                a PC's firmware may still have frozen the drive)
  None of the firmware routes can be tested in Hyper-V (virtual SCSI disks): they are proved on real hardware only.
#>

# ---------------------------------------------------------------------------
# Small helpers
# ---------------------------------------------------------------------------

# Numbers always in the invariant culture: a Norwegian laptop writes a non-breaking space as the thousands separator,
# which turns into "?" in the ASCII certificate (seen in the 1 Dec test). The PE is en-US, but the tests are not.
$script:FgInv = [System.Globalization.CultureInfo]::InvariantCulture

# the disk suite's shared logic (1421A, 4 Dec 2026): ONE IanitorPE stick finder for every tool. Beside this file on the
# stick, owntools\ in the repo. A build that has not shipped it yet keeps the rule written here (NON-FATAL).
$script:FgSharedLib = Join-Path $PSScriptRoot 'IanitorDiskShared.ps1'
if (-not (Test-Path -LiteralPath $script:FgSharedLib)) { $script:FgSharedLib = Join-Path (Split-Path -Parent $PSScriptRoot) 'owntools\IanitorDiskShared.ps1' }
$script:FgHaveShared = [bool](Get-Command Get-IanitorStickDisks -ErrorAction SilentlyContinue)
if (-not $script:FgHaveShared -and (Test-Path -LiteralPath $script:FgSharedLib)) { . $script:FgSharedLib; $script:FgHaveShared = $true }

function Format-FgNum { param([double]$N, [string]$F = 'N0') return $N.ToString($F, $script:FgInv) }

function Format-FgSize {
    param([double]$Bytes)
    if ($Bytes -ge 1TB) { return ((Format-FgNum ($Bytes / 1TB) 'N1') + ' TB') }
    if ($Bytes -ge 1GB) { return ((Format-FgNum ($Bytes / 1GB)) + ' GB') }
    if ($Bytes -ge 1MB) { return ((Format-FgNum ($Bytes / 1MB)) + ' MB') }
    if ($Bytes -gt 0)   { return ((Format-FgNum ($Bytes / 1KB)) + ' KB') }
    return '0'
}

function Format-FgDiskSize {
    # 1506: a disk size in the window (cards, lines, confirm): the one shared format, '59.6 GB'. The certificate and the
    # worker keep Format-FgSize (already invariant); a build without the shared file keeps it for the window too.
    param([double]$Bytes)
    if ($script:FgHaveShared -and (Get-Command Format-IanitorDiskSize -ErrorAction SilentlyContinue)) { return (Format-IanitorDiskSize -Bytes $Bytes) }
    return (Format-FgSize $Bytes)
}

function Format-FgDuration {
    param([double]$Seconds)
    if ($Seconds -lt 0) { $Seconds = 0 }
    $t = [TimeSpan]::FromSeconds([Math]::Round($Seconds))
    if ($t.TotalHours -ge 1) { return ('{0}:{1:00}:{2:00}' -f [int][Math]::Floor($t.TotalHours), $t.Minutes, $t.Seconds) }
    return ('{0}:{1:00}' -f $t.Minutes, $t.Seconds)
}

function Test-FgIsPe {
    # 2607A2: the shared live-system test (WinPE, or a LiberNT live CD), Test-IanitorWinLiveSystem in
    # IanitorDiskShared.ps1. This file loads that one from beside itself at the top (1421A), so the wipe worker still
    # loads only IanitorWipe.ps1. Without the shared file: NOT live (fails closed: the wipe keeps to virtual disks).
    if (-not (Get-Command Test-IanitorWinLiveSystem -ErrorAction SilentlyContinue)) { return $false }
    try { return [bool](Test-IanitorWinLiveSystem) } catch { return $false }
}

function Get-FgStickLetters {
    # 300/253: EVERY drive that is an IanitorPE stick - Find-IanitorStick's rule (IanitorCommon.ps1: \ianitorpe\stick.id
    # from the builder, or \w11ppi\stick.id; never X:), but all of them, not only the first: the wipe tool refuses every
    # stick that is plugged in. The worker does not load IanitorCommon, so the same rule is also kept here.
    # 1421A: the letters come from the shared finder (IanitorDiskShared.ps1) when it is there.
    $out = New-Object System.Collections.Generic.List[string]
    if (Get-Command Find-IanitorStick -ErrorAction SilentlyContinue) {
        try { $s = Find-IanitorStick -Fresh; if ($s) { $out.Add(([string]$s).Substring(0, 1).ToUpper()) } } catch { }
    }
    if ($script:FgHaveShared) {
        foreach ($one in @(Get-IanitorStickLetters)) { if (-not $out.Contains([string]$one)) { $out.Add([string]$one) } }
        return $out.ToArray()
    }
    foreach ($ch in [char[]]'DEFGHIJKLMNOPQRSTUVWYZC') {
        $one = [string]$ch
        if ($out.Contains($one)) { continue }
        foreach ($m in @('ianitorpe\stick.id', 'w11ppi\stick.id')) {
            $hit = $false; try { $hit = [System.IO.File]::Exists($one + ':\' + $m) } catch { }
            if ($hit) { $out.Add($one); break }
        }
    }
    return $out.ToArray()
}

function Get-FgLogDir {
    # the IanitorPE stick's \ianitorpe\logs (Find-IanitorStick), else X:\ (RAM: gone at restart; the card says so, 281)
    $s = $null
    if (Get-Command Find-IanitorStick -ErrorAction SilentlyContinue) { try { $s = Find-IanitorStick } catch { } }
    if (-not $s) { $ls = @(Get-FgStickLetters); if ($ls.Count) { $s = $ls[0] + ':' } }
    if ($s) { return ($s + '\ianitorpe\logs') }
    return ($env:SystemDrive + '\')   # 2611A: the system drive (X: in WinPE and on a LiberNT live CD)
}

function Get-FgLayoutKey {
    # 254: the partition layout as one string (style, then number@offset+size per partition), so the worker can tell
    # whether the disk it is about to write is the one that was confirmed. Drive letters are left out: they go when the
    # disk is taken offline.
    param($Disk)
    $bits = @(foreach ($p in @($Disk.Partitions)) { if ($p) { ([string]$p.Number + '@' + [string]$p.Offset + '+' + [string]$p.Size) } })
    return ([string]$Disk.Style + '|' + ($bits -join ';'))
}

function Get-FgPeSourceLetter {
    # the drive the PE was started from: WinPE writes it as PEBootRamdiskSourceDrive (e.g. "D:\")
    if ($script:FgHaveShared) { return (Get-IanitorWinPeSourceLetter) }
    try {
        $v = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control' -Name 'PEBootRamdiskSourceDrive' -ErrorAction Stop).PEBootRamdiskSourceDrive
        if ($v -and $v.Length -ge 1) { return ([string]$v).Substring(0, 1).ToUpper() }
    } catch { }
    return ''
}

function New-FgCode {
    # a made-up confirm code (137C) from letters and digits that cannot be mixed up (no 0/O, 1/I/L, 5/S, 8/B)
    $chars = 'ACDEFGHJKMNPQRTUVWXY234679'
    $rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
    $b = New-Object byte[] 5; $rng.GetBytes($b)
    return (-join ($b | ForEach-Object { $chars[$_ % $chars.Length] }))
}

function Get-FgConfirmCode {
    # 137C: the last 6 characters of a real serial; else a made-up code. "Real" = at least 6 letters/digits and not a
    # placeholder that USB boxes and virtual disks report.
    param([string]$Serial)
    $s = ($Serial -replace '[^A-Za-z0-9]', '').ToUpper()
    $junk = ($s.Length -lt 6) -or ($s -match '^(0+|F+|1234567890.*|123456.*|DEFAULTSTRING|TOBEFILLEDBYOEM|NONE|UNKNOWN)$')
    if (-not $junk) { return @{ Code = $s.Substring($s.Length - 6); FromSerial = $true } }
    return @{ Code = (New-FgCode); FromSerial = $false }
}

# ---------------------------------------------------------------------------
# Native layer
# ---------------------------------------------------------------------------

$script:FgApi = $null

function Initialize-FgNative {
    if ($script:FgApi) { return $script:FgApi }
    $existing = [AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq 'IanitorWipeNative' } | Select-Object -First 1
    if ($existing) { $script:FgApi = $existing.GetType('IanitorWipeNative'); return $script:FgApi }
    $ab = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly((New-Object System.Reflection.AssemblyName 'IanitorWipeNative'), [System.Reflection.Emit.AssemblyBuilderAccess]::Run)
    $tb = $ab.DefineDynamicModule('IanitorWipeNative').DefineType('IanitorWipeNative', 'Public, Class, Sealed')
    $dllCtor = [System.Runtime.InteropServices.DllImportAttribute].GetConstructor([Type[]]@([string]))
    $fSle = [System.Runtime.InteropServices.DllImportAttribute].GetField('SetLastError')
    $fCs = [System.Runtime.InteropServices.DllImportAttribute].GetField('CharSet')
    $fEp = [System.Runtime.InteropServices.DllImportAttribute].GetField('EntryPoint')
    $sfh = [Microsoft.Win32.SafeHandles.SafeFileHandle]
    $defs = @(
        @('CreateFileW', $sfh, [Type[]]@([string], [uint32], [uint32], [IntPtr], [uint32], [uint32], [IntPtr]), 'kernel32.dll'),
        @('DeviceIoControl', [bool], [Type[]]@($sfh, [uint32], [byte[]], [uint32], [byte[]], [uint32], [uint32].MakeByRefType(), [IntPtr]), 'kernel32.dll'),
        @('memcmp', [int], [Type[]]@([byte[]], [byte[]], [UIntPtr]), 'msvcrt.dll'))
    foreach ($d in $defs) {
        $m = $tb.DefineMethod($d[0], [System.Reflection.MethodAttributes]'Public, Static, PinvokeImpl', $d[1], $d[2])
        $cab = New-Object System.Reflection.Emit.CustomAttributeBuilder($dllCtor, [object[]]@($d[3]),
            [System.Reflection.FieldInfo[]]@($fSle, $fCs, $fEp), [object[]]@($true, [System.Runtime.InteropServices.CharSet]::Unicode, $d[0]))
        $m.SetCustomAttribute($cab)
        if ($d[0] -eq 'DeviceIoControl') { [void]$m.DefineParameter(7, [System.Reflection.ParameterAttributes]::Out, 'ret') }
    }
    $script:FgApi = $tb.CreateType()
    return $script:FgApi
}

function Get-FgLastError { return [System.Runtime.InteropServices.Marshal]::GetLastWin32Error() }

function Get-FgErrorText([int]$Code) {
    try { return (New-Object System.ComponentModel.Win32Exception($Code)).Message } catch { return ('error ' + $Code) }
}

function Open-FgDevice {
    # a disk or a test file, opened for read+write (pass-through needs both) without file-system caching.
    # FILE_FLAG_WRITE_THROUGH only: NO_BUFFERING would need sector-aligned managed buffers, which .NET cannot promise.
    param([string]$Path, [switch]$ReadOnly)
    $api = Initialize-FgNative
    $access = [uint32]3221225472   # GENERIC_READ | GENERIC_WRITE
    if ($ReadOnly) { $access = [uint32]2147483648 }
    $h = $api::CreateFileW($Path, $access, [uint32]3, [IntPtr]::Zero, [uint32]3, [uint32]2147483648, [IntPtr]::Zero)
    if ($h.IsInvalid) {
        $e = Get-FgLastError
        throw ('Could not open ' + $Path + ': ' + (Get-FgErrorText $e) + ' (' + $e + ')')
    }
    return $h
}

function Invoke-FgIoctl {
    # one DeviceIoControl with a single in/out buffer (all the IOCTLs here are METHOD_BUFFERED)
    param($Handle, [uint32]$Code, [byte[]]$Buffer, [int]$InLength, [int]$OutLength)
    $api = Initialize-FgNative
    $ret = [uint32]0
    $inBuf = $Buffer; if ($InLength -eq 0) { $inBuf = $null }
    $ok = $api::DeviceIoControl($Handle, $Code, $inBuf, [uint32]$InLength, $Buffer, [uint32]$OutLength, [ref]$ret, [IntPtr]::Zero)
    $err = 0; if (-not $ok) { $err = Get-FgLastError }
    return @{ Ok = [bool]$ok; Bytes = [int]$ret; Err = $err }
}

$script:FgIoctl = @{
    AtaPassThrough     = [uint32]0x0004D02C
    StorageQuery       = [uint32]0x002D1400
    ProtocolCommand    = [uint32]0x002DD3C0
    ReinitializeMedia  = [uint32]0x002D9640
    DiskLength         = [uint32]0x0007405C
    DiskUpdateProps    = [uint32]0x00070140
}

function Set-FgU16([byte[]]$B, [int]$O, $V) { $x = [BitConverter]::GetBytes([uint16]$V); [Array]::Copy($x, 0, $B, $O, 2) }
function Set-FgU32([byte[]]$B, [int]$O, $V) { $x = [BitConverter]::GetBytes([uint32]$V); [Array]::Copy($x, 0, $B, $O, 4) }
function Set-FgU64([byte[]]$B, [int]$O, $V) { $x = [BitConverter]::GetBytes([uint64]$V); [Array]::Copy($x, 0, $B, $O, 8) }

function Get-FgDiskLength {
    param($Handle)
    $b = New-Object byte[] 8
    $r = Invoke-FgIoctl -Handle $Handle -Code $script:FgIoctl.DiskLength -Buffer $b -InLength 0 -OutLength 8
    if (-not $r.Ok) { return [uint64]0 }
    return [BitConverter]::ToUInt64($b, 0)
}

# ---------------------------------------------------------------------------
# ATA (SATA) through IOCTL_ATA_PASS_THROUGH
# ATA_PASS_THROUGH_EX on x64: Length 0, AtaFlags 2, PathId 4, TargetId 5, Lun 6, Reserved 7, DataTransferLength 8,
# TimeOutValue 12, ReservedAsUlong 16, DataBufferOffset 24 (8 bytes), PreviousTaskFile 32, CurrentTaskFile 40; 48 bytes.
# Task file: [0] features [1] count [2] lba 7:0 [3] 15:8 [4] 23:16 [5] device [6] command; previous = the high bytes.
# ---------------------------------------------------------------------------

function Invoke-FgAta {
    param($Handle, [byte]$Command, [int]$Features = 0, [int]$Count = 0, [uint64]$Lba = 0, [int]$DataIn = 0,
          [byte[]]$DataOut = $null, [switch]$Ext, [int]$TimeoutSec = 10)
    $dlen = $DataIn; if ($DataOut) { $dlen = $DataOut.Length }
    $buf = New-Object byte[] (48 + $dlen)
    $flags = 1                                    # ATA_FLAGS_DRDY_REQUIRED
    if ($DataIn -gt 0) { $flags = $flags -bor 2 } # DATA_IN
    if ($DataOut) { $flags = $flags -bor 4; [Array]::Copy($DataOut, 0, $buf, 48, $DataOut.Length) }
    if ($Ext) { $flags = $flags -bor 8 }          # 48-bit command
    Set-FgU16 $buf 0 48; Set-FgU16 $buf 2 $flags
    Set-FgU32 $buf 8 $dlen; Set-FgU32 $buf 12 $TimeoutSec; Set-FgU64 $buf 24 48
    $buf[40] = [byte]($Features -band 0xFF); $buf[41] = [byte]($Count -band 0xFF)
    $buf[42] = [byte]($Lba -band 0xFF); $buf[43] = [byte](($Lba -shr 8) -band 0xFF); $buf[44] = [byte](($Lba -shr 16) -band 0xFF)
    $buf[46] = $Command
    if ($Ext) {
        $buf[45] = 0x40                           # LBA mode
        $buf[32] = [byte](($Features -shr 8) -band 0xFF); $buf[33] = [byte](($Count -shr 8) -band 0xFF)
        $buf[34] = [byte](($Lba -shr 24) -band 0xFF); $buf[35] = [byte](($Lba -shr 32) -band 0xFF); $buf[36] = [byte](($Lba -shr 40) -band 0xFF)
    }
    $inLen = 48; if ($DataOut) { $inLen = 48 + $dlen }
    $r = Invoke-FgIoctl -Handle $Handle -Code $script:FgIoctl.AtaPassThrough -Buffer $buf -InLength $inLen -OutLength (48 + $dlen)
    $status = $buf[46]; $error = $buf[40]
    $outLba = [uint64]$buf[42] -bor ([uint64]$buf[43] -shl 8) -bor ([uint64]$buf[44] -shl 16)
    if ($Ext) { $outLba = $outLba -bor ([uint64]$buf[34] -shl 24) -bor ([uint64]$buf[35] -shl 32) -bor ([uint64]$buf[36] -shl 40) }
    $outCount = [int]$buf[41] -bor ([int]$buf[33] -shl 8)
    $data = $null
    if ($DataIn -gt 0) { $data = New-Object byte[] $DataIn; [Array]::Copy($buf, 48, $data, 0, $DataIn) }
    return @{ Ok = ($r.Ok -and (($status -band 1) -eq 0)); IoOk = $r.Ok; Err = $r.Err; Status = $status; Error = $error
              Lba = $outLba; Count = $outCount; Data = $data }
}

function Get-FgAtaString([byte[]]$Id, [int]$Word, [int]$Words) {
    # ATA strings are stored with the two bytes of each word swapped
    $sb = New-Object System.Text.StringBuilder
    for ($i = 0; $i -lt $Words; $i++) { $o = ($Word + $i) * 2; [void]$sb.Append([char]$Id[$o + 1]); [void]$sb.Append([char]$Id[$o]) }
    return $sb.ToString().Trim()
}

function Get-FgAtaInfo {
    # IDENTIFY DEVICE + the hidden-area reads. Read-only: nothing here changes the drive.
    param($Handle)
    $r = Invoke-FgAta -Handle $Handle -Command 0xEC -DataIn 512
    if (-not $r.Ok) { return @{ Ok = $false; Why = ('the drive did not answer an ATA identify (' + (Get-FgErrorText $r.Err) + ')') } }
    $id = $r.Data
    $w = { param($n) [int][BitConverter]::ToUInt16($id, $n * 2) }
    $w59 = & $w 59; $w82 = & $w 82; $w83 = & $w 83; $w128 = & $w 128
    $userMax = [BitConverter]::ToUInt64($id, 200)       # words 100-103: user-addressable sectors (48-bit)
    if ($userMax -eq 0) { $userMax = [uint64][BitConverter]::ToUInt32($id, 120) }  # words 60-61 (28-bit)
    $info = @{
        Ok = $true; Model = (Get-FgAtaString $id 27 20); Serial = (Get-FgAtaString $id 10 10)
        Lba48 = (($w83 -band 0x400) -ne 0)
        SanitizeSupported = (($w59 -band 0x1000) -ne 0); SanitizeCrypto = (($w59 -band 0x2000) -ne 0)
        SanitizeOverwrite = (($w59 -band 0x4000) -ne 0); SanitizeBlock = (($w59 -band 0x8000) -ne 0)
        SecuritySupported = (($w82 -band 0x2) -ne 0 -and ($w128 -band 0x1) -ne 0)
        SecurityEnabled = (($w128 -band 0x2) -ne 0); SecurityLocked = (($w128 -band 0x4) -ne 0)
        SecurityFrozen = (($w128 -band 0x8) -ne 0); SecurityCountExpired = (($w128 -band 0x10) -ne 0)
        EnhancedEraseSupported = (($w128 -band 0x20) -ne 0)
        EraseMinutes = (& $w 89) * 2; EnhancedEraseMinutes = (& $w 90) * 2
        HpaSupported = (($w82 -band 0x400) -ne 0); DcoSupported = (($w83 -band 0x800) -ne 0)
        UserSectors = [uint64]$userMax; NativeSectors = [uint64]0; DcoSectors = [uint64]0
    }
    if ($info.HpaSupported -and $info.Lba48) {
        $n = Invoke-FgAta -Handle $Handle -Command 0x27 -Ext                     # READ NATIVE MAX ADDRESS EXT
        if ($n.Ok) { $info.NativeSectors = $n.Lba + 1 }
    }
    if ($info.DcoSupported) {
        $d = Invoke-FgAta -Handle $Handle -Command 0xB1 -Features 0xC2 -DataIn 512  # DEVICE CONFIGURATION IDENTIFY
        if ($d.Ok) { $info.DcoSectors = ([BitConverter]::ToUInt64($d.Data, 6) -band [uint64]0x0000FFFFFFFFFFFF) + 1 }  # words 3-5: 48-bit max LBA
    }
    return $info
}

function Get-FgAtaSanitizeStatus {
    # SANITIZE STATUS EXT: progress in LBA 15:0 (of 65536), count bit 14 = in progress, bit 15 = completed without error
    param($Handle)
    $r = Invoke-FgAta -Handle $Handle -Command 0xB4 -Features 0x0000 -Ext
    return @{ Ok = $r.IoOk; InProgress = (($r.Count -band 0x4000) -ne 0); Done = (($r.Count -band 0x8000) -ne 0)
              Failed = (($r.Status -band 1) -ne 0); Pct = [int][Math]::Floor((($r.Lba -band 0xFFFF) * 100.0) / 65536) }
}

function Start-FgAtaSanitize {
    param($Handle, [ValidateSet('crypto', 'block')][string]$Kind)
    if ($Kind -eq 'crypto') { return (Invoke-FgAta -Handle $Handle -Command 0xB4 -Features 0x0011 -Lba ([uint64]0x43727970) -Ext -TimeoutSec 60) }
    return (Invoke-FgAta -Handle $Handle -Command 0xB4 -Features 0x0012 -Lba ([uint64]0x426B4572) -Ext -TimeoutSec 60)
}

function New-FgAtaPasswordBlock([string]$Password, [int]$Control) {
    # the 512-byte block for SECURITY SET PASSWORD / ERASE UNIT / DISABLE PASSWORD: word 0 = control, words 1-16 = password
    $b = New-Object byte[] 512
    Set-FgU16 $b 0 $Control
    $p = [System.Text.Encoding]::ASCII.GetBytes($Password)
    [Array]::Copy($p, 0, $b, 2, [Math]::Min(32, $p.Length))
    return ,$b   # the comma keeps the array whole (without it PowerShell sends it out byte by byte)
}

function Invoke-FgAtaSecureErase {
    # SET PASSWORD (user, high) -> ERASE PREPARE -> ERASE UNIT. The password is temporary and written to the certificate,
    # so a drive left locked by a failed erase can be unlocked again (Unlock-FgAtaPassword).
    param($Handle, [switch]$Enhanced, [string]$Password, [int]$TimeoutSec)
    $set = Invoke-FgAta -Handle $Handle -Command 0xF1 -DataOut (New-FgAtaPasswordBlock $Password 0)
    if (-not $set.Ok) { return @{ Ok = $false; Step = 'set password'; Err = $set.Err; Status = $set.Status } }
    $prep = Invoke-FgAta -Handle $Handle -Command 0xF3
    if (-not $prep.Ok) { return @{ Ok = $false; Step = 'erase prepare'; Err = $prep.Err; Status = $prep.Status; PasswordSet = $true } }
    $ctl = 0; if ($Enhanced) { $ctl = 2 }
    $er = Invoke-FgAta -Handle $Handle -Command 0xF4 -DataOut (New-FgAtaPasswordBlock $Password $ctl) -TimeoutSec $TimeoutSec
    if (-not $er.Ok) { return @{ Ok = $false; Step = 'erase unit'; Err = $er.Err; Status = $er.Status; PasswordSet = $true } }
    return @{ Ok = $true }
}

function Unlock-FgAtaPassword {
    # SECURITY DISABLE PASSWORD with the user password (after a failed Secure Erase)
    param($Handle, [string]$Password)
    $u = Invoke-FgAta -Handle $Handle -Command 0xF2 -DataOut (New-FgAtaPasswordBlock $Password 0)   # UNLOCK (if locked)
    $d = Invoke-FgAta -Handle $Handle -Command 0xF6 -DataOut (New-FgAtaPasswordBlock $Password 0)
    return $d.Ok
}

function Set-FgAtaUnhideHpa {
    # SET MAX ADDRESS EXT to the native max, VOLATILE (count bit 0 = 0): the hidden area shows until the next power
    # cycle and nothing on the drive is changed for good (138B). Then Windows is told to read the new size.
    param($Handle, [uint64]$NativeSectors)
    $r = Invoke-FgAta -Handle $Handle -Command 0x37 -Lba ($NativeSectors - 1) -Count 0 -Ext
    if ($r.Ok) { $b = New-Object byte[] 4; [void](Invoke-FgIoctl -Handle $Handle -Code $script:FgIoctl.DiskUpdateProps -Buffer $b -InLength 0 -OutLength 0) }
    return $r.Ok
}

# ---------------------------------------------------------------------------
# NVMe
# STORAGE_PROPERTY_QUERY (PropertyId 4, QueryType 4) + STORAGE_PROTOCOL_SPECIFIC_DATA (40 bytes) at offset 8:
#   ProtocolType 0, DataType 4, RequestValue 8, RequestSubValue 12, DataOffset 16, DataLength 20, FixedReturn 24 ...
# The answer: STORAGE_PROTOCOL_DATA_DESCRIPTOR (Version, Size, then the same 40 bytes); data at 8 + DataOffset.
# ---------------------------------------------------------------------------

function Invoke-FgNvmeQuery {
    param($Handle, [int]$PropertyId, [int]$DataType, [uint32]$RequestValue, [uint32]$SubValue = 0, [int]$Length = 4096)
    $buf = New-Object byte[] (48 + $Length)
    Set-FgU32 $buf 0 $PropertyId; Set-FgU32 $buf 4 0                       # PropertyStandardQuery
    Set-FgU32 $buf 8 3; Set-FgU32 $buf 12 $DataType                         # ProtocolTypeNvme
    Set-FgU32 $buf 16 $RequestValue; Set-FgU32 $buf 20 $SubValue
    Set-FgU32 $buf 24 40; Set-FgU32 $buf 28 $Length
    $r = Invoke-FgIoctl -Handle $Handle -Code $script:FgIoctl.StorageQuery -Buffer $buf -InLength $buf.Length -OutLength $buf.Length
    if (-not $r.Ok) { return @{ Ok = $false; Err = $r.Err } }
    $off = 8 + [int][BitConverter]::ToUInt32($buf, 24)
    $len = [int][BitConverter]::ToUInt32($buf, 28); if ($len -le 0 -or $len -gt $Length) { $len = $Length }
    if ($off + $len -gt $buf.Length) { return @{ Ok = $false; Err = 0 } }
    $data = New-Object byte[] $len; [Array]::Copy($buf, $off, $data, 0, $len)
    return @{ Ok = $true; Data = $data }
}

function Get-FgNvmeInfo {
    # Identify Controller (adapter property 49, CNS 1) and Identify Namespace 1 (device property 50, CNS 0). Read-only.
    param($Handle)
    $c = Invoke-FgNvmeQuery -Handle $Handle -PropertyId 49 -DataType 1 -RequestValue 1
    if (-not $c.Ok) { return @{ Ok = $false; Why = ('the drive did not answer an NVMe identify (' + (Get-FgErrorText $c.Err) + ')') } }
    $id = $c.Data
    $sanicap = [BitConverter]::ToUInt32($id, 328); $oacs = [BitConverter]::ToUInt16($id, 256); $fna = $id[524]
    $info = @{
        Ok = $true; Serial = ([System.Text.Encoding]::ASCII.GetString($id, 4, 20)).Trim()
        Model = ([System.Text.Encoding]::ASCII.GetString($id, 24, 40)).Trim()
        SanitizeCrypto = (($sanicap -band 1) -ne 0); SanitizeBlock = (($sanicap -band 2) -ne 0)
        FormatSupported = (($oacs -band 2) -ne 0); FormatCrypto = (($fna -band 4) -ne 0)
        FormatAllNamespaces = (($fna -band 1) -ne 0); Flbas = -1
    }
    $n = Invoke-FgNvmeQuery -Handle $Handle -PropertyId 50 -DataType 1 -RequestValue 0 -SubValue 1
    if ($n.Ok) { $info.Flbas = [int]($n.Data[26] -band 0x0F) }
    return $info
}

function Get-FgNvmeSanitizeStatus {
    # log page 81h: SPROG (bytes 0-1, of 65536), SSTAT bits 2:0 (1 done, 2 in progress, 3 failed, 4 done, no-dealloc)
    param($Handle)
    $l = Invoke-FgNvmeQuery -Handle $Handle -PropertyId 49 -DataType 2 -RequestValue 0x81 -Length 512
    if (-not $l.Ok) { return @{ Ok = $false } }
    $sprog = [BitConverter]::ToUInt16($l.Data, 0); $sstat = [BitConverter]::ToUInt16($l.Data, 2) -band 7
    return @{ Ok = $true; Pct = [int][Math]::Floor($sprog * 100.0 / 65536); InProgress = ($sstat -eq 2)
              Done = ($sstat -eq 1 -or $sstat -eq 4); Failed = ($sstat -eq 3) }
}

function Invoke-FgNvmeAdmin {
    # STORAGE_PROTOCOL_COMMAND: Version 0, Length 4, ProtocolType 8, Flags 12, ReturnStatus 16, ErrorCode 20,
    # CommandLength 24, ErrorInfoLength 28, ToDevLen 32, FromDevLen 36, TimeOut 40, ErrorInfoOffset 44, ToDevOff 48,
    # FromDevOff 52, CommandSpecific 56, Reserved0 60, FixedProtocolReturnData 64, Reserved1 68-79, Command 80 (64 bytes)
    param($Handle, [byte]$Opcode, [uint32]$Nsid, [uint32]$Cdw10, [int]$TimeoutSec = 60)
    $buf = New-Object byte[] (80 + 64 + 64)
    Set-FgU32 $buf 0 1; Set-FgU32 $buf 4 84; Set-FgU32 $buf 8 3
    Set-FgU32 $buf 12 ([uint32]2147483648)                                  # STORAGE_PROTOCOL_COMMAND_FLAG_ADAPTER_REQUEST
    Set-FgU32 $buf 24 64; Set-FgU32 $buf 28 64; Set-FgU32 $buf 40 $TimeoutSec; Set-FgU32 $buf 44 144
    Set-FgU32 $buf 56 1                                                     # STORAGE_PROTOCOL_SPECIFIC_NVME_ADMIN_COMMAND
    $buf[80] = $Opcode; Set-FgU32 $buf 84 $Nsid; Set-FgU32 $buf 120 $Cdw10  # CDW0 opcode, NSID, CDW10
    $r = Invoke-FgIoctl -Handle $Handle -Code $script:FgIoctl.ProtocolCommand -Buffer $buf -InLength $buf.Length -OutLength $buf.Length
    $rs = [BitConverter]::ToUInt32($buf, 16)
    return @{ Ok = ($r.Ok -and $rs -eq 1); Err = $r.Err; ReturnStatus = $rs; ErrorCode = [BitConverter]::ToUInt32($buf, 20) }
}

function Start-FgNvmeSanitize {
    # SANACT 4 = crypto erase, 2 = block erase; AUSE (bit 3) = 1 so a failed sanitize can be left again
    param($Handle, [ValidateSet('crypto', 'block')][string]$Kind)
    $act = 2; if ($Kind -eq 'crypto') { $act = 4 }
    return (Invoke-FgNvmeAdmin -Handle $Handle -Opcode 0x84 -Nsid 0 -Cdw10 ([uint32]($act -bor 8)))
}

function Invoke-FgNvmeFormat {
    # Format NVM on all namespaces, KEEPING the current LBA format (FLBAS) so the sector size does not change;
    # SES 2 = crypto erase, 1 = user data erase
    param($Handle, [ValidateSet('crypto', 'erase')][string]$Kind, [int]$Flbas, [int]$TimeoutSec = 3600)
    $ses = 1; if ($Kind -eq 'crypto') { $ses = 2 }
    $cdw10 = [uint32](($Flbas -band 0x0F) -bor ($ses -shl 9))
    return (Invoke-FgNvmeAdmin -Handle $Handle -Opcode 0x80 -Nsid ([uint32]4294967295) -Cdw10 $cdw10 -TimeoutSec $TimeoutSec)
}

function Invoke-FgReinitializeMedia {
    # Windows' own route to the drive's crypto erase (STORAGE_REINITIALIZE_MEDIA: Version, Size, Timeout, SanitizeOption
    # with SanitizeMethod 2 = crypto); older builds want no input at all, so that is tried second.
    param($Handle, [int]$TimeoutSec = 600)
    $b = New-Object byte[] 16
    Set-FgU32 $b 0 16; Set-FgU32 $b 4 16; Set-FgU32 $b 8 $TimeoutSec; Set-FgU32 $b 12 (2 -bor 0x10)
    $r = Invoke-FgIoctl -Handle $Handle -Code $script:FgIoctl.ReinitializeMedia -Buffer $b -InLength 16 -OutLength 0
    if (-not $r.Ok -and $r.Err -eq 87) {
        $r = Invoke-FgIoctl -Handle $Handle -Code $script:FgIoctl.ReinitializeMedia -Buffer $b -InLength 0 -OutLength 0
    }
    return $r
}

# ---------------------------------------------------------------------------
# Methods (Q131, Q133): what this drive can be wiped with, best first
# ---------------------------------------------------------------------------

$script:FgMethodNames = @{
    'nvme-sanitize-crypto' = 'Drive''s own erase: NVMe Sanitize (crypto)'
    'nvme-sanitize-block'  = 'Drive''s own erase: NVMe Sanitize (block erase)'
    'nvme-format-crypto'   = 'Drive''s own erase: NVMe Format (crypto erase)'
    'nvme-format-erase'    = 'Drive''s own erase: NVMe Format (user data erase)'
    'nvme-reinit'          = 'Drive''s own erase: crypto erase through Windows'
    'ata-sanitize-crypto'  = 'Drive''s own erase: SATA Sanitize (crypto scramble)'
    'ata-sanitize-block'   = 'Drive''s own erase: SATA Sanitize (block erase)'
    'ata-secure-enhanced'  = 'Drive''s own erase: SATA Secure Erase, enhanced'
    'ata-secure'           = 'Drive''s own erase: SATA Secure Erase'
    'random'               = 'Overwrite: 1 pass of random data'
    'random-ssd'           = 'Overwrite: 1 pass of random data (does not reach an SSD''s spare cells)'
    'dod3'                 = 'Overwrite: 3 passes, DoD 5220.22-M (for paperwork that names it; not safer than 1 pass)'
}

function Get-FgMethodName([string]$Id) { if ($script:FgMethodNames.ContainsKey($Id)) { return $script:FgMethodNames[$Id] }; return $Id }

function Test-FgFirmwareMethod([string]$Id) { return ($Id -like 'nvme-*' -or $Id -like 'ata-*') }

function Get-FgMethods {
    # Returns @{ Firmware = @(ids, best first); Blocked = @{id = reason}; Overwrite = @(ids); Default = id or ''; Notes }
    # 133A order: Sanitize crypto > Sanitize block > Format/Secure Erase crypto(enhanced) > plain.
    param($Disk)
    $fw = @(); $blocked = @{}; $notes = @()
    $isFlash = ($Disk.Media -eq 'SSD' -or $Disk.Bus -eq 'NVMe' -or $Disk.Media -eq 'SCM' -or ($Disk.Nvme -and $Disk.Nvme.Ok))
    if ($Disk.Nvme -and $Disk.Nvme.Ok) {
        $n = $Disk.Nvme
        if ($n.SanitizeCrypto) { $fw += 'nvme-sanitize-crypto' }
        if ($n.SanitizeBlock) { $fw += 'nvme-sanitize-block' }
        if ($n.FormatSupported -and $n.FormatCrypto -and $n.Flbas -ge 0) { $fw += 'nvme-format-crypto' }
        if ($n.FormatSupported -and $n.Flbas -ge 0) { $fw += 'nvme-format-erase' }
        if ($n.FormatSupported -and $n.FormatCrypto) { $fw += 'nvme-reinit' }
    }
    if ($Disk.Ata -and $Disk.Ata.Ok) {
        $a = $Disk.Ata
        if ($a.SanitizeSupported -and $a.SanitizeCrypto) { $fw += 'ata-sanitize-crypto' }
        if ($a.SanitizeSupported -and $a.SanitizeBlock) { $fw += 'ata-sanitize-block' }
        if ($a.SecuritySupported) {
            $why = ''
            if ($a.SecurityFrozen) { $why = 'frozen' } elseif ($a.SecurityLocked) { $why = 'locked' }
            elseif ($a.SecurityEnabled) { $why = 'password' } elseif ($a.SecurityCountExpired) { $why = 'expired' }
            if ($a.EnhancedEraseSupported) { $fw += 'ata-secure-enhanced'; if ($why) { $blocked['ata-secure-enhanced'] = $why } }
            $fw += 'ata-secure'; if ($why) { $blocked['ata-secure'] = $why }
        }
    }
    if ($Disk.FakeMethods) { $fw = @($Disk.FakeMethods); foreach ($k in $Disk.FakeBlocked.Keys) { $blocked[$k] = $Disk.FakeBlocked[$k] } }
    $ow = @()
    if ($isFlash) { $ow += 'random-ssd' } else { $ow += 'random'; $ow += 'dod3' }
    $usable = @($fw | Where-Object { -not $blocked.ContainsKey($_) })
    # default: an SSD/NVMe gets the best firmware erase that is not blocked; a hard disk gets our overwrite (it shows
    # progress and is checked); the drive's own erase stays under Change method. An SSD with none gets no default:
    # the card explains and offers "Overwrite anyway" (132B).
    $def = ''
    if ($isFlash) { if ($usable.Count) { $def = $usable[0] } } else { $def = 'random' }
    if ($Disk.Bus -eq 'USB' -and $fw.Count -eq 0) { $notes += 'usb' }
    if ($isFlash -and $usable.Count -eq 0 -and $fw.Count -gt 0) { $notes += 'all-blocked' }
    if ($isFlash -and $fw.Count -eq 0) { $notes += 'no-firmware' }
    return @{ Firmware = $fw; Blocked = $blocked; Overwrite = $ow; Default = $def; Notes = $notes; IsFlash = $isFlash }
}

# ---------------------------------------------------------------------------
# Disk model + safety (refuse the stick, the PE's source, the running Windows; outside the PE only virtual disks)
# ---------------------------------------------------------------------------

function Read-FgComputerName {
    # the computer name from an offline Windows' SYSTEM hive (reg.exe, so no handle stays open; the winrepair pattern)
    param([string]$Letter)
    $ErrorActionPreference = 'Continue'
    $hive = $Letter + ':\Windows\System32\config\SYSTEM'
    $key = 'HKLM\IanitorFG' + $Letter
    $name = ''; $loaded = $false
    # 2603A: RegLoadKeyW where reg.exe has no load (IanitorRegLoad.ps1, loaded through IanitorDiskShared.ps1)
    $api = [bool](Get-Command Invoke-IanitorRegLoad -ErrorAction SilentlyContinue)
    try {
        if ($api) { $loaded = (Invoke-IanitorRegLoad -Key $key -File $hive -ReadOnly).Ok }
        else { $null = & reg.exe load $key $hive 2>&1; $loaded = ($LASTEXITCODE -eq 0) }
        if ($loaded) {
            $out = & reg.exe query ($key + '\ControlSet001\Control\ComputerName\ComputerName') /v ComputerName 2>&1 | Out-String
            $m = [regex]::Match($out, 'ComputerName\s+REG_SZ\s+(\S.*)')
            if ($m.Success) { $name = $m.Groups[1].Value.Trim() }
        }
    } catch { } finally {
        if ($loaded) { if ($api) { [void](Invoke-IanitorRegUnload -Key $key) } else { $null = & reg.exe unload $key 2>&1 } }
    }
    return $name
}

function Test-FgWindowsOn([string]$Letter) {
    # a Windows on this drive: its SYSTEM hive (or, when that folder cannot be read, its kernel) is there
    try { if (Test-Path -LiteralPath ($Letter + ':\Windows\System32\config\SYSTEM') -ErrorAction Stop) { return $true } } catch { }
    try { return [bool](Test-Path -LiteralPath ($Letter + ':\Windows\System32\ntoskrnl.exe') -ErrorAction Stop) } catch { return $false }
}

function Get-FgProbe {
    # what the drive itself says it can do (read-only identify commands). Skipped for file-backed virtual disks.
    param($Disk)
    $res = @{ Ata = $null; Nvme = $null; ProbeNote = '' }
    if ($Disk.Bus -eq 'File Backed Virtual' -or $Disk.Bus -eq 'Virtual') { return $res }
    $h = $null
    try {
        $h = Open-FgDevice -Path ('\\.\PhysicalDrive' + $Disk.Number)
        if ($Disk.Bus -eq 'NVMe') { $res.Nvme = Get-FgNvmeInfo -Handle $h }
        elseif ($Disk.Bus -in @('SATA', 'ATA', 'RAID')) { $res.Ata = Get-FgAtaInfo -Handle $h }
        elseif ($Disk.Bus -in @('SCSI', 'Unknown')) {
            # on LiberNT a disk that does not tell its own bus is named by WMI, which says SCSI for NVMe too: try NVMe
            # identify first, then ATA
            $n = Get-FgNvmeInfo -Handle $h
            if ($n -and $n.Ok) { $res.Nvme = $n }
            else {
                $a = Get-FgAtaInfo -Handle $h
                if ($a -and $a.Ok) { $res.Ata = $a }
            }
        }
        elseif ($Disk.Bus -eq 'USB') {
            # most USB boxes refuse ATA pass-through; try once, quietly
            $a = Get-FgAtaInfo -Handle $h; if ($a.Ok) { $res.Ata = $a }
        }
    } catch { $res.ProbeNote = $_.Exception.Message } finally { if ($h) { $h.Dispose() } }
    return $res
}

function Get-FgWord([string]$Reason, [string]$Old) {
    # 1507: the refusal words of every disk tool (Get-IanitorWhy, "the IanitorPE stick") when the shared file is there;
    # the worker loads this file alone on an older build, and then keeps the old words. WHAT is refused is unchanged.
    if ($script:FgHaveShared -and (Get-Command Get-IanitorWhy -ErrorAction SilentlyContinue)) {
        $w = Get-IanitorWhy -Reason $Reason -Doing wipe
        if ($w) { return [string]$w }
    }
    return $Old
}

function Get-FgDisks {
    # every disk, with what the card shows and the reasons it may not be wiped. -NoProbe skips the identify commands,
    # -NoHive skips reading computer names (both for tests).
    # Disk suite (4 Dec 2026, part 2b): this stays here, unchanged in what it refuses. Its shared pieces (the stick
    # finder, Get-Disk, the media map) are already in IanitorDiskShared.ps1 (part 1). The rest is Viper's own disk
    # object and refusal words, called by name by the Fake drive check and Recover formatted, and by the wipe worker
    # right before it writes; the worker loads only this file, and must keep every refusal even on a build that has not
    # shipped the shared file. Moving it would change nothing it refuses, only add a way for it to go missing.
    param([switch]$NoProbe, [switch]$NoHive)
    $isPe = Test-FgIsPe
    $stickLetters = @(Get-FgStickLetters)
    $peSource = Get-FgPeSourceLetter
    # 253: the stick's (and the PE source's) disk NUMBER, found a second way: from the drive letter, not from the
    # disk's own partition list. A disk is refused when either way says it is the stick.
    # 1421A: way 1 (from the letter) by the shared finder; way 2 (the disk's own letters) is in the loop below, with
    # the partitions Viper reads anyway. The shared finder's X: map is not used: Viper refuses X: by letter.
    $stickDisks = @{}; $srcDisks = @{}
    if ($script:FgHaveShared) {
        $sf = Get-IanitorStickDisks -StickLetters $stickLetters -PeSourceLetter $peSource -NoPartitionScan
        $stickDisks = $sf.Stick; $srcDisks = $sf.Source
    } else {
        foreach ($sl in $stickLetters) { try { foreach ($p in @(Get-Partition -DriveLetter $sl -ErrorAction Stop)) { $stickDisks[[int]$p.DiskNumber] = $sl } } catch { } }
        if ($peSource) { try { foreach ($p in @(Get-Partition -DriveLetter $peSource -ErrorAction Stop)) { $srcDisks[[int]$p.DiskNumber] = $peSource } } catch { } }
    }
    if (-not $script:FgNameCache) { $script:FgNameCache = @{} }
    $haveWinOn = ($script:FgHaveShared -and [bool](Get-Command Get-IanitorWindowsOn -ErrorAction SilentlyContinue))
    $mediaMap = @{}
    if ($script:FgHaveShared) { $mediaMap = Get-IanitorWinMediaMap } else { try { foreach ($p in @(Get-PhysicalDisk -ErrorAction Stop)) { $mediaMap[[string]$p.DeviceId] = [string]$p.MediaType } } catch { } }
    $out = @()
    $all = @(); if ($script:FgHaveShared) { $all = @(Get-IanitorWinDisks) } else { try { $all = @(Get-Disk -ErrorAction Stop | Sort-Object Number) } catch { } }
    foreach ($d in $all) {
        # 253: a disk whose partitions cannot be read is refused - without its letters nobody can tell it is not the
        # stick. A blank disk (RAW, or no partitions) answers "none found", which is not a failure.
        $parts = @(); $partsFailed = ''
        try { $parts = @(Get-Partition -DiskNumber $d.Number -ErrorAction Stop | Sort-Object Offset) }
        catch {
            $blank = ([string]$d.PartitionStyle -eq 'RAW' -or ($null -ne $d.NumberOfPartitions -and [int]$d.NumberOfPartitions -eq 0))
            if (-not $blank) { $partsFailed = $_.Exception.Message; if (-not $partsFailed) { $partsFailed = 'unknown error' } }
        }
        $pOut = @(); $letters = @(); $windows = @()
        # never load the hive of the running system (it is in use, and it is refused anyway)
        $skipHive = ($NoHive -or $d.IsBoot -or $d.IsSystem)
        foreach ($p in $parts) {
            $letter = ''; if ($p.DriveLetter -and [int][char]$p.DriveLetter -ne 0) { $letter = [string]$p.DriveLetter; $letters += $letter }
            $fs = ''; $label = ''; $free = $null
            try { $v = $p | Get-Volume -ErrorAction Stop; if ($v) { $fs = [string]@($v)[0].FileSystem; $label = [string]@($v)[0].FileSystemLabel; if ($fs) { $free = @($v)[0].SizeRemaining } } } catch { }
            # 2485A: FreeSpace = what the file system has free (the card says "31.2 GB free"); $null without a file system
            $pOut += [pscustomobject]@{ Number = [int]$p.PartitionNumber; Letter = $letter; Size = [uint64]$p.Size; Offset = [uint64]$p.Offset; Type = [string]$p.Type; FileSystem = $fs; Label = $label; FreeSpace = $free }
            if ($letter -and $letter -ne 'X' -and $haveWinOn) {
                # 1502: the shared reading (IanitorDiskShared.ps1), cached per disk, partition and letter (289: a reg load
                # per Windows on every refresh froze the window and a running wipe's progress)
                $ck = [string]$d.UniqueId + '|' + [string]$d.Size + '|' + [string]$p.Offset
                foreach ($wf in @(Get-IanitorWindowsOn -Letters @($letter) -CacheKey $ck -NoHive:$skipHive)) { $windows += [pscustomobject]@{ Letter = [string]$wf.Letter; ComputerName = [string]$wf.ComputerName } }
            }
            elseif ($letter -and $letter -ne 'X' -and (Test-FgWindowsOn $letter)) {
                # a build without the shared file: the old reading, kept for the worker that loads this file alone
                $cn = ''
                if (-not $skipHive) {
                    $ck = [string]$d.UniqueId + '|' + [string]$d.Size + '|' + [string]$p.Offset + '|' + $letter
                    if ($script:FgNameCache.ContainsKey($ck)) { $cn = $script:FgNameCache[$ck] } else { $cn = Read-FgComputerName $letter; $script:FgNameCache[$ck] = $cn }
                }
                $windows += [pscustomobject]@{ Letter = $letter; ComputerName = $cn }
            }
        }
        $media = ''; if ($mediaMap.ContainsKey([string]$d.Number)) { $media = [string]$mediaMap[[string]$d.Number] }
        if ($d.BusType -eq 'NVMe' -and ($media -eq '' -or $media -eq 'Unspecified')) { $media = 'SSD' }
        $refuse = @()
        $isStick = $stickDisks.ContainsKey([int]$d.Number)
        foreach ($l in $letters) { if ($stickLetters -contains $l) { $isStick = $true } }
        if ($isStick) { $refuse += (Get-FgWord 'stick' 'This is the IanitorPE stick. It cannot be wiped from here.') }
        if ($partsFailed) { $refuse += ('Its partitions could not be read (' + $partsFailed.Trim() + '), so Viper cannot tell whether this is the IanitorPE stick. Press "Look again".') }
        if ($peSource -and (($letters -contains $peSource) -or $srcDisks.ContainsKey([int]$d.Number)) -and -not $isStick) { $refuse += (Get-FgWord 'source' 'Ianitor was started from this disk. It cannot be wiped from here.') }
        if ($letters -contains 'X') { $refuse += (Get-FgWord 'running' 'This holds the running Ianitor (X:).') }
        if ($d.IsBoot -or $d.IsSystem) { $refuse += (Get-FgWord 'system' 'This is the disk the running system started from.') }
        if (-not $isPe -and [string]$d.BusType -ne 'File Backed Virtual') { $refuse += (Get-FgWord 'outside' 'Outside Ianitor only virtual test disks (VHD/VHDX) can be wiped.') }
        if ([uint64]$d.Size -lt 1MB) { $refuse += 'No media in this drive.' }
        $sn = ([string]$d.SerialNumber).Trim()
        $disk = [pscustomobject]@{
            Number = [int]$d.Number; Model = ([string]$d.FriendlyName).Trim(); Serial = $sn; Size = [uint64]$d.Size
            Bus = [string]$d.BusType; Media = $media; Style = [string]$d.PartitionStyle
            SectorSize = [int]$d.LogicalSectorSize; UniqueId = [string]$d.UniqueId; Location = [string]$d.Location
            IsOffline = ($d.OperationalStatus -match 'Offline'); IsReadOnly = [bool]$d.IsReadOnly
            Partitions = $pOut; Windows = $windows; Refuse = $refuse; Path = ('\\.\PhysicalDrive' + $d.Number)
            Ata = $null; Nvme = $null; ProbeNote = ''; FakeMethods = $null; FakeBlocked = @{}; Fake = $false
            PartsFailed = [bool]$partsFailed; Layout = ''; IdWeak = (-not $sn -and -not ([string]$d.UniqueId).Trim())
        }
        $disk.Layout = Get-FgLayoutKey $disk
        Add-FgPartIds $disk
        if (-not $NoProbe -and $refuse.Count -eq 0) {
            $pr = Get-FgProbe $disk; $disk.Ata = $pr.Ata; $disk.Nvme = $pr.Nvme; $disk.ProbeNote = $pr.ProbeNote
        }
        $out += $disk
    }
    return $out
}

function Add-FgPartIds($Disk) {
    # 535B: what each partition really holds (IanitorProbe.ps1, read-only: ext4, ZFS, LUKS ... where Windows says
    # "Unknown"), so the card names it and the confirm warns. Adds Id + Foreign to every partition, WholeId to the disk.
    $Disk | Add-Member -NotePropertyName WholeId -NotePropertyValue $null -Force
    foreach ($p in @($Disk.Partitions)) { $p | Add-Member -NotePropertyName Id -NotePropertyValue $null -Force; $p | Add-Member -NotePropertyName Foreign -NotePropertyValue $false -Force }
    if (-not (Get-Command Resolve-IanitorPartitionId -ErrorAction SilentlyContinue) -or -not $Disk.Path) { return }
    $src = $null
    try {
        $src = Open-IanitorProbeSource -Path $Disk.Path -Size $(if ($Disk.Fake) { [uint64]0 } else { [uint64]$Disk.Size })
        $gpt = @{}; $mbr = @{}
        if (-not $Disk.Fake) { try { foreach ($q in @(Get-Partition -DiskNumber $Disk.Number -ErrorAction Stop)) { $gpt[[int]$q.PartitionNumber] = [string]$q.GptType; $mbr[[int]$q.PartitionNumber] = $q.MbrType } } catch { } }
        foreach ($p in @($Disk.Partitions)) {
            $gt = [string]$gpt[[int]$p.Number]; $mt = $mbr[[int]$p.Number]
            if ($Disk.Fake -and $p.PSObject.Properties['GptType']) { $gt = [string]$p.GptType }
            $id = Resolve-IanitorPartitionId -Source $src -Offset ([long]$p.Offset) -Size ([uint64]$p.Size) -GptType $gt -MbrType $mt
            $p.Id = $id; $p.Foreign = [bool](Test-IanitorIdForeign -Id $id -WindowsFs ([string]$p.FileSystem))
        }
        if (@($Disk.Partitions).Count -eq 0 -and $src) { $Disk.WholeId = Get-IanitorFsId -Source $src -Offset 0 -Size $src.Size }
    } catch { } finally { if ($src) { Close-IanitorProbeSource $src } }
}

function Get-FgForeignLines($Disk) {
    # the confirm's amber rows: one per partition (or the whole disk) that holds data Windows does not name
    $out = @()
    if ($Disk.PSObject.Properties['WholeId'] -and $Disk.WholeId) { $out += [pscustomobject]@{ Role = $Disk.WholeId.Role; Lines = (Get-IanitorIdWarnLines $Disk.WholeId) } }
    foreach ($p in @($Disk.Partitions)) {
        if ($p.PSObject.Properties['Foreign'] -and $p.Foreign -and $p.Id) {
            $l = @(Get-IanitorIdWarnLines $p.Id); $l[0] = 'Partition ' + $p.Number + ': ' + $l[0]
            $out += [pscustomobject]@{ Role = $p.Id.Role; Lines = $l }
        }
    }
    return $out
}

function Get-FgPartName($P) {
    # the card's name for a partition: Windows' file system, else what the probe found ('ext4 (Linux)'), else the type
    if ($P.FileSystem) { return [string]$P.FileSystem }
    if ($P.PSObject.Properties['Id'] -and $P.Id) { return $P.Id.Display }
    return [string]$P.Type
}

function Get-FgFakeDisks {
    # test disks from a JSON file: each entry is a disk card, and its target is a FILE (never a real disk)
    param([string]$Path)
    $raw = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
    $jsonDir = Split-Path -Parent ([System.IO.Path]::GetFullPath($Path))
    $out = @()
    foreach ($f in @($raw)) {
        $blocked = @{}; if ($f.Blocked) { foreach ($p in $f.Blocked.PSObject.Properties) { $blocked[$p.Name] = [string]$p.Value } }
        $parts = @(); foreach ($p in @($f.Partitions)) { if ($p) { $parts += [pscustomobject]@{ Number = [int]$p.Number; Letter = [string]$p.Letter; Size = [uint64]$p.Size; Offset = [uint64]$p.Offset; Type = [string]$p.Type; FileSystem = [string]$p.FileSystem; Label = [string]$p.Label; GptType = [string]$p.GptType } } }
        # a relative test target is beside the JSON file (tests\footgun\out\...), so the tests need no fixed path
        $target = [string]$f.Target
        if ($target -and -not [System.IO.Path]::IsPathRooted($target)) { $target = Join-Path $jsonDir $target }
        $win = @(); foreach ($w in @($f.Windows)) { if ($w) { $win += [pscustomobject]@{ Letter = [string]$w.Letter; ComputerName = [string]$w.ComputerName } } }
        $ata = $null
        if ($f.Hpa) { $ata = @{ Ok = $true; HpaSupported = $true; UserSectors = [uint64]$f.Hpa.User; NativeSectors = [uint64]$f.Hpa.Native; DcoSupported = $false; DcoSectors = [uint64]0; SecurityFrozen = [bool]$f.Frozen } }
        elseif ($f.Frozen) { $ata = @{ Ok = $true; SecurityFrozen = $true; HpaSupported = $false; DcoSupported = $false; UserSectors = [uint64]0; NativeSectors = [uint64]0; DcoSectors = [uint64]0 } }
        $out += [pscustomobject]@{
            Number = [int]$f.Number; Model = [string]$f.Model; Serial = [string]$f.Serial; Size = [uint64]$f.Size
            Bus = [string]$f.Bus; Media = [string]$f.Media; Style = [string]$f.Style; SectorSize = 512
            UniqueId = ('FAKE-' + $f.Number); Location = 'test'; IsOffline = $false; IsReadOnly = $false
            Partitions = $parts; Windows = $win; Refuse = @($f.Refuse | Where-Object { $_ }); Path = $target
            Ata = $ata; Nvme = $null; ProbeNote = ''; FakeMethods = @($f.Methods | Where-Object { $_ }); FakeBlocked = $blocked; Fake = $true
            FakeRefuse = [bool]$f.FakeRefuse; PartsFailed = $false; Layout = ''; IdWeak = (-not ([string]$f.Serial).Trim())
        }
        $out[-1].Layout = Get-FgLayoutKey $out[-1]
        Add-FgPartIds $out[-1]   # a test target file is probed the same way, at the partitions' offsets
    }
    return $out
}

function Get-FgHiddenArea {
    # 138B: an HPA (volatile unhide offered) and a DCO (warned about only). Sizes in bytes.
    param($Disk)
    $res = @{ Hpa = [uint64]0; Dco = [uint64]0; NativeSectors = [uint64]0 }
    $a = $Disk.Ata; if (-not $a -or -not $a.Ok) { return $res }
    $sec = [uint64]512; if ($Disk.SectorSize -gt 0) { $sec = [uint64]$Disk.SectorSize }
    if ($a.NativeSectors -gt $a.UserSectors -and $a.UserSectors -gt 0) { $res.Hpa = ($a.NativeSectors - $a.UserSectors) * $sec; $res.NativeSectors = $a.NativeSectors }
    $top = $a.NativeSectors; if ($top -eq 0) { $top = $a.UserSectors }
    if ($a.DcoSectors -gt $top -and $top -gt 0) { $res.Dco = ($a.DcoSectors - $top) * $sec }
    return $res
}

function Get-FgHiddenInfo {
    # The ONE hidden-space reading, shared by Viper and Effigi (Effigi evidence basics, 9 Dec 2026; NIST DI-RM-05). It
    # asks the drive with the read-only identify commands and says what was and was not reached.
    # $Disk needs Number, Bus and SectorSize; an Ata field already on it (a test disk) is used as it is.
    # -> @{ Checked; Hpa (bytes); Dco (bytes); NativeSectors; Note }
    #    Checked = the drive answered, so "no hidden space" can be believed; Note = why it could not be asked.
    param($Disk)
    $res = @{ Checked = $false; Hpa = [uint64]0; Dco = [uint64]0; NativeSectors = [uint64]0; Note = '' }
    $ata = $null
    if ($Disk.PSObject.Properties['Ata']) { $ata = $Disk.Ata }
    if (-not $ata) {
        $isImg = ($Disk.PSObject.Properties['IsImage'] -and $Disk.IsImage) -or ($Disk.PSObject.Properties['ImageFile'] -and $Disk.ImageFile)
        if ($isImg -or [string]$Disk.Bus -in @('File', 'File Backed Virtual', 'Virtual')) { $res.Note = 'an image file or a virtual disk has no drive to ask'; return $res }
        $pr = Get-FgProbe $Disk
        if ($pr.Nvme) { $res.Checked = $true; $res.Note = 'NVMe drive: it has no hidden area of the HPA / DCO kind'; return $res }
        $ata = $pr.Ata
        if (-not $ata -or -not $ata.Ok) {
            $why = ''
            if ($ata -and $ata.Why) { $why = [string]$ata.Why } elseif ($pr.ProbeNote) { $why = [string]$pr.ProbeNote }
            $res.Note = 'the drive did not answer the hidden-space questions' + $(if ($why) { ' (' + $why + ')' } else { '' }) + '; many USB boxes do not pass them on'
            return $res
        }
    }
    if (-not $ata.Ok) { $res.Note = 'the drive did not answer the hidden-space questions'; return $res }
    $res.Checked = $true
    $h = Get-FgHiddenArea ([pscustomobject]@{ Ata = $ata; SectorSize = [int]$Disk.SectorSize })
    $res.Hpa = [uint64]$h.Hpa; $res.Dco = [uint64]$h.Dco; $res.NativeSectors = [uint64]$h.NativeSectors
    if (-not $ata.HpaSupported -and -not $ata.DcoSupported) { $res.Note = 'the drive says it has no hidden-area feature' }
    return $res
}

function Invoke-FgUnhideDisk {
    # 138B, shared: the volatile unhide of an HPA (the hidden area shows until the PC is switched off; nothing on the
    # drive is changed for good). -> @{ Ok; Message }
    param([int]$Number, [uint64]$NativeSectors)
    $h = $null
    try {
        $h = Open-FgDevice -Path ('\\.\PhysicalDrive' + $Number)
        $ok = Set-FgAtaUnhideHpa -Handle $h -NativeSectors $NativeSectors
        $h.Dispose(); $h = $null
        if ($ok) { try { Update-HostStorageCache } catch { } ; return @{ Ok = $true; Message = 'The hidden area is visible until the PC is switched off.' } }
        return @{ Ok = $false; Message = 'The drive refused to unhide its hidden area.' }
    } catch { return @{ Ok = $false; Message = ('Could not unhide: ' + $_.Exception.Message) } } finally { if ($h) { $h.Dispose() } }
}

# ---------------------------------------------------------------------------
# Engine helpers: the random stream (130B), the sample plan (135A), fast compares
# ---------------------------------------------------------------------------

function Test-FgSame {
    # memcmp (x64 has one calling convention, so the Winapi default is right); far faster than a PowerShell loop
    param([byte[]]$A, [byte[]]$B, [int]$Length)
    $api = Initialize-FgNative
    return ($api::memcmp($A, $B, [UIntPtr][uint64]$Length) -eq 0)
}

function New-FgFilled {
    # a buffer of one byte value, filled by doubling copies (a per-byte loop is far too slow in PowerShell)
    param([int]$Length, [byte]$Value)
    $b = New-Object byte[] $Length
    # every return is ",$b": the comma keeps the array whole (without it PowerShell sends it out byte by byte - that
    # made a 100 MB test wipe take 33 s; profiled 1 Dec)
    if ($Value -eq 0 -or $Length -eq 0) { return ,$b }
    $b[0] = $Value; $n = 1
    while ($n -lt $Length) { $c = [Math]::Min($n, $Length - $n); [Array]::Copy($b, 0, $b, $n, $c); $n += $c }
    return ,$b
}

$script:FgFilledCache = @{}
function Test-FgUniform {
    # true when the whole buffer is one byte value (an empty sector, all zeros or all FF). The filled buffers are made
    # once per value and length and kept (making one costs ~75 ms in PowerShell; profiled 1 Dec).
    param([byte[]]$Buf, [int]$Length)
    $key = [string]$Buf[0] + ':' + $Length
    if (-not $script:FgFilledCache.ContainsKey($key)) { $script:FgFilledCache[$key] = New-FgFilled -Length $Length -Value $Buf[0] }
    return (Test-FgSame $Buf $script:FgFilledCache[$key] $Length)
}

function New-FgStream {
    # 130B: random data that can be made again for the check. Block k (of BlockSize bytes) = AES-256-ECB, keyed with
    # SHA-256(master key + k), over a fixed buffer of random 16-byte lanes (random, so no two lanes repeat in practice
    # and no pattern repeats inside a block). Any block can be made on its own, so the sample check can jump around
    # the disk. The master key and the lanes live only in this process's memory.
    param([int]$BlockSize = 16MB)
    $rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
    $master = New-Object byte[] 32; $rng.GetBytes($master)
    $lanes = New-Object byte[] $BlockSize; $rng.GetBytes($lanes)
    $aes = New-Object System.Security.Cryptography.AesCryptoServiceProvider
    $aes.Mode = 'ECB'; $aes.Padding = 'None'; $aes.KeySize = 256
    return @{ Master = $master; Lanes = $lanes; Aes = $aes; Sha = (New-Object System.Security.Cryptography.SHA256Managed); BlockSize = $BlockSize }
}

function Get-FgStreamBlock {
    param($Stream, [uint64]$Index, [byte[]]$Out)
    $kb = New-Object byte[] 40; [Array]::Copy($Stream.Master, 0, $kb, 0, 32); [Array]::Copy([BitConverter]::GetBytes($Index), 0, $kb, 32, 8)
    $Stream.Aes.Key = $Stream.Sha.ComputeHash($kb)
    $enc = $Stream.Aes.CreateEncryptor()
    [void]$enc.TransformBlock($Stream.Lanes, 0, $Stream.BlockSize, $Out, 0)
    $enc.Dispose()
}

function Get-FgSamplePlan {
    # 135A: where the sample check reads - the first and the last MB and evenly spread places between, 1 MB each
    param([uint64]$Size, [int]$Count = 256)
    $mb = [uint64]1MB
    $slots = [uint64][Math]::Floor($Size / $mb)
    if ($slots -lt 1) { return @() }
    $n = [Math]::Min([uint64]$Count, $slots)
    $plan = New-Object System.Collections.Generic.List[uint64]
    for ($i = 0; $i -lt $n; $i++) {
        $slot = [uint64]0; if ($n -gt 1) { $slot = [uint64][Math]::Floor(($slots - 1) * ($i / [double]($n - 1))) }
        $o = $slot * $mb; if (-not $plan.Contains($o)) { $plan.Add($o) }
    }
    return $plan.ToArray()
}

function Get-FgDiskLine {
    # one plain line naming the disk, for confirms and the certificate
    param($Disk)
    $s = 'Disk ' + $Disk.Number + ': ' + $Disk.Model + ', ' + (Format-FgDiskSize $Disk.Size)
    if ($Disk.Bus) { $s += ', ' + $Disk.Bus }
    if (@($Disk.Windows).Count) {
        $w = @($Disk.Windows)[0]; $s += ', with Windows'; if ($w.ComputerName) { $s += ' "' + $w.ComputerName + '"' }
    }
    return $s
}
