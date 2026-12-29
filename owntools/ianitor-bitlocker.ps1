<#
  ianitor-bitlocker.ps1 - BitLocker detection, Key ID reader and the console unlock flow.

  Dual backend (2607A2, no live-system assumption):
    - manage-bde.exe present (WinPE-SecureStartup): status, protector Key IDs, and unlock with a 48-digit
      recovery key or a password, all through manage-bde's own text output.
    - manage-bde.exe absent (a LiberNT live CD has no WinPE-SecureStartup): a read-only raw-disk fallback.
      Opens \\.\PhysicalDrive<n> with GENERIC_READ only (never the \\.\<drive>: volume path - confirmed on a
      real locked drive that Windows' own BitLocker filter driver blocks every volume-level read while
      locked, "This drive is locked by BitLocker Drive Encryption...", regardless of which tool asks; the
      physical disk underneath does not know a lock exists), reads the partition's boot sector (via
      Get-Partition's Offset/DiskNumber - the same lookup IanitorPartBackup.ps1 uses) for the "-FVE-FS-"
      signature and the FVE metadata block it points to, and pulls out the VMK entries' Key IDs and
      protector types. Never writes to a disk and never decrypts anything. Field layout follows the public
      libyal/libbde BDE format documentation (a community reverse-engineering writeup, not a Microsoft
      spec); a few fields that document itself marks "Unknown" are not read here.
      Not covered (left for later, not guessed at): BitLocker-To-Go (FAT32/exFAT removable drives, a
      different on-disk layout) and a locked volume with no drive letter assigned, so no Get-Partition
      match (unconfirmed whether LiberNT's mountmgr assigns one the way WinPE does; untested without a
      LiberNT boot to check against). The Windows-Vista-era (v1) boot sector's cluster-to-byte-offset
      fallback is likewise unconfirmed against the format document; it is kept only because a wrong guess
      there just fails the "-FVE-FS-" check on the block it points to and reports "unknown", never a wrong
      answer. Also unconfirmed: whether LiberNT's own storage stack loads the BitLocker filter driver at
      all, and whether Get-Partition's Storage module is present in LiberNT's live image - both matter only
      for this fallback path, since manage-bde.exe's own status/protectors/unlock path does not use either.

  ianitor-menu.ps1 dot-sources this with -DefineOnly (and -ForceBitLocker:$ForceBitLocker, so its own
  switch of the same name is not overwritten by the dot-source's own param block) for Find-LockedVolume,
  Get-RecoveryKeyId and ConvertFrom-BdeStatus; its 'bitlocker' tile runs this file directly for the console
  unlock flow, and Start-LockCheck runs it with -StatusOnly for the periodic re-check when manage-bde.exe
  is absent. Same engine/front-end split as samreset.ps1 and ianitor-accountunlock.ps1.

  Usage:
    .\ianitor-bitlocker.ps1                   # console: list locked drives, unlock one
    .\ianitor-bitlocker.ps1 -StatusOnly       # manage-bde -status-shaped text (for Start-LockCheck's file)
    .\ianitor-bitlocker.ps1 -Drive C          # one drive's raw metadata (Key ID, encryption, protectors)
    .\ianitor-bitlocker.ps1 -ForceBitLocker    # test: pretend drive Z: is locked; no real volume I/O
    . .\ianitor-bitlocker.ps1 -DefineOnly     # load functions only (ianitor-menu.ps1, tests)
#>
[CmdletBinding()]
param(
    [string]$Drive = '',
    [switch]$StatusOnly,
    [switch]$ForceBitLocker,
    [switch]$DefineOnly
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$script:BdeSys = Join-Path $env:SystemRoot 'System32'
$script:BdeManageExe = Join-Path $script:BdeSys 'manage-bde.exe'
$script:BdeExportExe = $null

# FVE metadata entry & VMK protection constants (libyal/libbde BDE format document)
$script:FVE_ENTRY_VMK     = 0x0002
$script:FVE_VAL_VMK       = 0x0008
$script:PROT_CLEAR_KEY    = 0x0000
$script:PROT_TPM          = 0x0100
$script:PROT_EXTERNAL_KEY = 0x0200
$script:PROT_TPM_PIN      = 0x0500
$script:PROT_RECOVERY_PW  = 0x0800
$script:PROT_PASSPHRASE   = 0x2000

$script:BdeCreateFile = $null

# ---- shared parsers (manage-bde output, and the technician's typed key) ------------------------------------

function ConvertFrom-BdeStatus([string]$Out) {
    # the letters whose "Lock Status" is Locked, from manage-bde -status (or this file's own -StatusOnly) output
    $locked = @(); $cur = $null
    foreach ($line in ($Out -split "`r?`n")) {
        $m = [regex]::Match($line, '^\s*Volume\s+([A-Za-z]):')
        if ($m.Success) { $cur = $m.Groups[1].Value.ToUpperInvariant(); continue }
        if ($cur -and $line -match 'Lock Status:\s*Locked') { $locked += $cur; $cur = $null }
    }
    return @($locked | Select-Object -Unique)
}

function ConvertFrom-BdeProtectors([string]$Out) {
    # the Key IDs (first 8 characters of each "Numerical Password" protector's ID) from manage-bde -protectors -get
    $ids = @(); $inNum = $false
    foreach ($line in ($Out -split "`r?`n")) {
        if ($line -match '^\s*Numerical Password\s*:?\s*$') { $inNum = $true; continue }
        if ($line -match '^\s*\S.*:\s*$' -and $line -notmatch '^\s*ID\s*:') { $inNum = $false }   # the next protector's heading
        if ($inNum) {
            $m = [regex]::Match($line, '^\s*ID\s*:\s*\{?([0-9A-Fa-f]{8})-')
            if ($m.Success) { $ids += $m.Groups[1].Value.ToUpperInvariant(); $inNum = $false }
        }
    }
    return @($ids | Select-Object -Unique)
}

function ConvertTo-RecoveryKey([string]$Text) {
    # the key as the tech types it (with or without dashes or spaces) into manage-bde's form (8 groups of six
    # digits, dashes between); $null when it is not 48 digits
    $d = ($Text -replace '[^0-9]', '')
    if ($d.Length -ne 48) { return $null }
    return ((0..7 | ForEach-Object { $d.Substring($_ * 6, 6) }) -join '-')
}

# ---- raw-volume fallback (read-only; no manage-bde.exe) -----------------------------------------------------

function Get-BdeCreateFileMethod {
    # no C# compiler in a live system: bind kernel32!CreateFileW with Reflection.Emit (same pattern as
    # Get-SpiMethod in ianitor-menu.ps1, for user32!SystemParametersInfoW)
    if ($script:BdeCreateFile) { return $script:BdeCreateFile }
    $asm = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly(
        (New-Object Reflection.AssemblyName 'IanitorBdeIo'), 'Run')
    $tb = $asm.DefineDynamicModule('IanitorBdeIo').DefineType('BdeIo', 'Public, Class')
    $m = $tb.DefinePInvokeMethod(
        'CreateFileW', 'kernel32.dll',
        [Reflection.MethodAttributes]'Public, Static, PinvokeImpl',
        [Reflection.CallingConventions]::Standard,
        [Microsoft.Win32.SafeHandles.SafeFileHandle],
        [Type[]]@([string], [uint32], [uint32], [IntPtr], [uint32], [uint32], [IntPtr]),
        [Runtime.InteropServices.CallingConvention]::Winapi,
        [Runtime.InteropServices.CharSet]::Unicode)
    $m.SetImplementationFlags('PreserveSig')
    $script:BdeCreateFile = $tb.CreateType().GetMethod('CreateFileW')
    return $script:BdeCreateFile
}

function Open-RawVolumeReadOnly([string]$DevicePath) {
    $fn = Get-BdeCreateFileMethod
    # GENERIC_READ = 2147483648 (0x80000000; written in decimal because the hex literal parses as Int32
    # -2147483648 and [uint32] of a negative value throws instead of reinterpreting the bits - see
    # IanitorPartBackup.ps1/IanitorProbe.ps1), FILE_SHARE_READ|WRITE|DELETE = 7, OPEN_EXISTING = 3
    $h = $fn.Invoke($null, @(
        [string]$DevicePath, [uint32]2147483648, [uint32]7, [IntPtr]::Zero, [uint32]3, [uint32]0, [IntPtr]::Zero
    ))
    if ($null -eq $h -or $h.IsInvalid) { return $null }
    return (New-Object System.IO.FileStream $h, ([System.IO.FileAccess]::Read), 4096)
}

function Read-BdeExactBytes([System.IO.Stream]$Stream, [int64]$Offset, [int]$Count) {
    # raw volume reads must be sector-aligned in both offset and length
    if ($Offset -lt 0 -or ($Offset % 512) -ne 0) { return $null }
    [void]$Stream.Seek($Offset, [System.IO.SeekOrigin]::Begin)
    $buf = New-Object byte[] $Count
    $got = 0
    while ($got -lt $Count) {
        $n = $Stream.Read($buf, $got, $Count - $got)
        if ($n -le 0) { break }
        $got += $n
    }
    if ($got -lt 512) { return $null }
    if ($got -lt $Count) {
        $out = New-Object byte[] $got
        [Array]::Copy($buf, 0, $out, 0, $got)
        return $out
    }
    return $buf
}

function Test-FveSig([byte[]]$Buf, [int]$Offset) {
    # ASCII "-FVE-FS-"
    if ($null -eq $Buf -or ($Offset + 8) -gt $Buf.Length) { return $false }
    return (
        $Buf[$Offset]     -eq 0x2D -and $Buf[$Offset + 1] -eq 0x46 -and
        $Buf[$Offset + 2] -eq 0x56 -and $Buf[$Offset + 3] -eq 0x45 -and
        $Buf[$Offset + 4] -eq 0x2D -and $Buf[$Offset + 5] -eq 0x46 -and
        $Buf[$Offset + 6] -eq 0x53 -and $Buf[$Offset + 7] -eq 0x2D
    )
}

# Pure byte parser for a 512+ byte boot sector. Returns an array of FVE metadata block offsets to try, or $null.
function Read-BdeBootSector([byte[]]$Sector) {
    if (-not (Test-FveSig $Sector 0x03)) { return $null }

    $offsets = New-Object 'System.Collections.Generic.List[int64]'
    # Windows 7 / 8 / 10 / 11 NTFS BitLocker: three redundant 64-bit FVE metadata offsets at 0xB0, 0xB8, 0xC0
    foreach ($pos in @(0xB0, 0xB8, 0xC0)) {
        if ($pos + 8 -le $Sector.Length) {
            [uint64]$off = [BitConverter]::ToUInt64($Sector, $pos)
            if ($off -ge 0x1000 -and $off -le [int64]::MaxValue -and ($off % 512) -eq 0) { $offsets.Add([int64]$off) }
        }
    }
    # Windows Vista (v1): one metadata-block cluster number at 0x38. The byte-offset formula below is this
    # file's own best-effort conversion, not confirmed against the format document; a wrong value just makes
    # Read-BdeMetadataBlock's own "-FVE-FS-" check fail on that block (caught by its caller), never a wrong read.
    if ($offsets.Count -eq 0 -and $Sector.Length -ge 0x40) {
        [int]$bps = [BitConverter]::ToUInt16($Sector, 0x0B)
        [int]$spc = $Sector[0x0D]
        [uint64]$lcn = [BitConverter]::ToUInt64($Sector, 0x38)
        if ($bps -ge 512 -and $spc -gt 0 -and $lcn -gt 0) {
            [uint64]$clusterBytes = [uint64]$bps * [uint64]$spc
            if ($lcn -le ([uint64][int64]::MaxValue / $clusterBytes)) {
                [int64]$voff = [int64]($lcn * $clusterBytes)
                if ($voff -ge 0x1000) { $offsets.Add($voff) }
            }
        }
    }
    return , $offsets.ToArray()
}

# Pure byte parser for a 64 KB FVE metadata block.
function Read-BdeMetadataBlock([byte[]]$Block) {
    if (-not (Test-FveSig $Block 0x00)) { return $null }
    if ($Block.Length -lt 0x70) { return $null }

    [uint32]$metaSize = [BitConverter]::ToUInt32($Block, 0x40)
    [uint32]$hdrSize  = [BitConverter]::ToUInt32($Block, 0x48)
    if ($hdrSize -lt 0x30 -or $metaSize -lt $hdrSize) { return $null }

    $volGuidBytes = New-Object byte[] 16
    [Array]::Copy($Block, 0x50, $volGuidBytes, 0, 16)
    $volGuid = (New-Object Guid (, $volGuidBytes)).ToString('D').ToUpperInvariant()

    # the encryption-method field is 4 bytes (metadata-header relative offset 36, absolute 0x64); reading it
    # as 2 bytes would silently drop its upper half, which the format document does not say is always zero
    [uint32]$encMethod = [BitConverter]::ToUInt32($Block, 0x64)
    $encName = switch ($encMethod) {
        0x8000 { 'AES-CBC-128 + Diffuser' }
        0x8001 { 'AES-CBC-256 + Diffuser' }
        0x8002 { 'AES-CBC-128' }
        0x8003 { 'AES-CBC-256' }
        0x8004 { 'AES-XTS-128' }
        0x8005 { 'AES-XTS-256' }
        default { ('0x{0:X8}' -f $encMethod) }
    }

    [int64]$pos64 = 0x40L + [int64]$hdrSize
    if ($pos64 -gt $Block.Length) { return $null }
    [int64]$end64 = [Math]::Min([int64]$Block.Length, 0x40L + [int64]$metaSize)
    $end = [int]$end64
    $pos = [int]$pos64

    $keyIds = New-Object 'System.Collections.Generic.List[string]'
    $fullIds = New-Object 'System.Collections.Generic.List[string]'
    $protectors = New-Object 'System.Collections.Generic.List[string]'
    $hasClearKey = $false

    while ($pos + 8 -le $end) {
        [int]$entrySize = [BitConverter]::ToUInt16($Block, $pos)
        [int]$entryType = [BitConverter]::ToUInt16($Block, $pos + 2)
        [int]$valueType = [BitConverter]::ToUInt16($Block, $pos + 4)
        if ($entrySize -lt 8 -or ($pos + $entrySize) -gt $end) { break }

        # VMK entry payload: +0x00 key-identifier GUID (16B), +0x10 FILETIME (8B), +0x18 unknown (2B),
        # +0x1A protection type (2B)
        if ($entryType -eq $script:FVE_ENTRY_VMK -and $valueType -eq $script:FVE_VAL_VMK -and $entrySize -ge 36) {
            $pay = $pos + 8
            $gBytes = New-Object byte[] 16
            [Array]::Copy($Block, $pay, $gBytes, 0, 16)
            $gStr = (New-Object Guid (, $gBytes)).ToString('D').ToUpperInvariant()
            [uint16]$ptype = [BitConverter]::ToUInt16($Block, $pay + 0x1A)

            switch ($ptype) {
                $script:PROT_CLEAR_KEY    { $hasClearKey = $true; $protectors.Add('ClearKey') }
                $script:PROT_TPM          { $protectors.Add('TPM') }
                $script:PROT_EXTERNAL_KEY { $protectors.Add('ExternalKey') }
                $script:PROT_TPM_PIN      { $protectors.Add('TPM+PIN') }
                $script:PROT_PASSPHRASE   { $protectors.Add('Password') }
                $script:PROT_RECOVERY_PW  {
                    $protectors.Add('RecoveryPassword')
                    $fullIds.Add($gStr)
                    $keyIds.Add($gStr.Substring(0, 8))
                }
                default { $protectors.Add(('0x{0:X4}' -f $ptype)) }
            }
        }
        $pos += $entrySize
    }

    return [pscustomobject]@{
        VolumeGuid  = $volGuid
        Encryption  = $encName
        HasClearKey = $hasClearKey
        KeyIds      = @($keyIds | Select-Object -Unique)
        FullKeyIds  = @($fullIds | Select-Object -Unique)
        Protectors  = @($protectors | Select-Object -Unique)
    }
}

function Get-IanitorBitLockerInfo([string]$Letter) {
    $drv = $Letter.TrimEnd(':', '\').ToUpperInvariant()
    if ($drv -notmatch '^[A-Z]$') { return $null }
    $fs = $null
    try {
        # \\.\<drive>: is no use here: Windows' own BitLocker filter driver (fvevol.sys) blocks every read
        # through the volume while it is locked ("This drive is locked by BitLocker Drive Encryption..."),
        # confirmed on a real locked drive - regardless of which user-mode tool asks, manage-bde.exe included.
        # That block is a volume-level thing the filter driver enforces; the physical disk underneath it
        # does not know a lock exists, so reading \\.\PhysicalDriveN at the partition's own byte offset
        # (same approach as IanitorPartBackup.ps1) gets the same bytes whether the volume is locked or not.
        $part = Get-Partition -DriveLetter $drv -ErrorAction SilentlyContinue
        if ($null -eq $part) { return $null }
        [int64]$base = $part.Offset
        $fs = Open-RawVolumeReadOnly ('\\.\PhysicalDrive' + $part.DiskNumber)
        if ($null -eq $fs) { return $null }

        $boot = Read-BdeExactBytes $fs $base 4096
        $offsets = Read-BdeBootSector $boot
        if ($null -eq $offsets) { return $null }

        $meta = $null
        foreach ($off in $offsets) {
            try {
                $blk = Read-BdeExactBytes $fs ($base + $off) 65536
                if ($null -eq $blk) { continue }
                $meta = Read-BdeMetadataBlock $blk
                if ($null -ne $meta) { break }
            } catch { continue }
        }

        return [pscustomobject]@{
            Drive       = $drv
            IsBitLocker = $true
            VolumeGuid  = if ($meta) { $meta.VolumeGuid } else { '' }
            Encryption  = if ($meta) { $meta.Encryption } else { 'unknown' }
            HasClearKey = if ($meta) { $meta.HasClearKey } else { $false }
            # @(...) around the whole if/else, not just the empty-case branch: an if/else used as an expression
            # value unwraps a one-element array to its bare element (confirmed on a real drive with exactly one
            # Key ID - $v.KeyIds.Count then throws under Set-StrictMode, since a bare string has no Count); a
            # 0- or 2+-element array passes through unchanged, which is what hid this until a real single-ID case.
            KeyIds      = @(if ($meta) { $meta.KeyIds } else { @() })
            FullKeyIds  = @(if ($meta) { $meta.FullKeyIds } else { @() })
            Protectors  = @(if ($meta) { $meta.Protectors } else { @() })
        }
    } catch {
        return $null
    } finally {
        if ($fs) { $fs.Dispose() }
    }
}

function Find-IanitorBitLockerVolumes {
    $found = @()
    $drives = @(try { [System.IO.DriveInfo]::GetDrives() } catch { })
    foreach ($d in $drives) {
        try {
            $l = $d.Name.Substring(0, 1).ToUpperInvariant()
            if ($l -eq 'X') { continue }   # the live system's own boot drive, never BitLocker
            if ($d.DriveType -eq [System.IO.DriveType]::Network -or
                $d.DriveType -eq [System.IO.DriveType]::CDRom -or
                $d.DriveType -eq [System.IO.DriveType]::NoRootDirectory) { continue }
            $info = Get-IanitorBitLockerInfo $l
            if ($info) { $found += $info }
        } catch { }
    }
    return $found
}

# ---- unified entry points: manage-bde.exe first, the raw scan when it is absent -----------------------------

function Find-LockedVolume {
    if ($ForceBitLocker) { return @('Z') }
    if (Test-Path -LiteralPath $script:BdeManageExe) {
        $ErrorActionPreference = 'Continue'
        try { $out = (& $script:BdeManageExe -status 2>&1 | Out-String) } catch { return @() }
        return @(ConvertFrom-BdeStatus $out)
    }
    return @(Find-IanitorBitLockerVolumes | Where-Object { -not $_.HasClearKey } | ForEach-Object { $_.Drive })
}

function Get-RecoveryKeyId([string]$Letter) {
    $drv = $Letter.TrimEnd(':', '\').ToUpperInvariant()
    if (Test-Path -LiteralPath $script:BdeManageExe) {
        $ErrorActionPreference = 'Continue'
        try { $out = (& $script:BdeManageExe -protectors -get ($drv + ':') 2>&1 | Out-String) } catch { return @() }
        return @(ConvertFrom-BdeProtectors $out)
    }
    $info = Get-IanitorBitLockerInfo $drv
    if ($info) { return @($info.KeyIds) }
    return @()
}

function Find-BdeExportExe {
    # Locate the standalone libbde rescue helper (bdeexport.exe) when manage-bde.exe is absent (LiberNT).
    if ($script:BdeExportExe -and (Test-Path -LiteralPath $script:BdeExportExe)) { return $script:BdeExportExe }
    $parent = Split-Path -Parent $PSScriptRoot
    $candidates = @(
        (Join-Path $PSScriptRoot 'bitlocker\bdeexport.exe'),
        (Join-Path $PSScriptRoot 'effigi\bdeexport.exe'),
        (Join-Path $parent 'bitlocker\bdeexport.exe')
    )
    foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath $c)) { return $c }
    }
    foreach ($d in [System.IO.DriveInfo]::GetDrives()) {
        try {
            $p = Join-Path $d.Name 'ianitorpe\bitlocker\bdeexport.exe'
            if (Test-Path -LiteralPath $p) { return $p }
        } catch {}
    }
    return $null
}

function Test-BdeRescueTarget([string]$DestPath, [string]$SourceDrive) {
    # Rescue output must be an absolute file path on a separate drive (never X: RAM disk, never the locked source drive).
    if ([string]::IsNullOrWhiteSpace($DestPath)) { return $false }
    $trimmed = $DestPath.Trim()
    $m = [regex]::Match($trimmed, '^([A-Za-z]):\\(.+)$')
    if (-not $m.Success) { return $false }
    $dstDrv = $m.Groups[1].Value.ToUpperInvariant()
    $srcDrv = $SourceDrive.TrimEnd(':', '\').ToUpperInvariant()
    if ($dstDrv -eq 'X') { return $false }
    if ($srcDrv -and $dstDrv -eq $srcDrv) { return $false }
    $rel = $m.Groups[2].Value.TrimEnd('\')
    if ([string]::IsNullOrWhiteSpace($rel)) { return $false }
    return $true
}

function Invoke-BdeRescueExport {
    param(
        [Parameter(Mandatory)][string]$ExePath,
        [Parameter(Mandatory)][string]$SourcePath,
        [string]$DestPath = '',
        [ValidateSet('Recovery','Password')][string]$Mode = 'Recovery',
        [Parameter(Mandatory)][string]$Secret,
        [switch]$VerifyOnly,
        [scriptblock]$OnProgress
    )
    # bdeexport.exe would empty a file that is already there, and it can be the only copy of an earlier rescue
    if (-not $VerifyOnly -and (Test-Path -LiteralPath $DestPath)) { throw ($DestPath + ' is already there. Nothing was written.') }
    # Secret is delivered strictly on stdin (never in process command-line arguments).
    $flag = if ($Mode -eq 'Password') { '--password-stdin' } else { '--recovery-stdin' }
    $argList = New-Object 'System.Collections.Generic.List[string]'
    $argList.Add($flag)
    if ($VerifyOnly) {
        $argList.Add('--verify-only')
        $argList.Add(('"{0}"' -f ($SourcePath -replace '"', '\"')))
    } else {
        $argList.Add(('"{0}"' -f ($SourcePath -replace '"', '\"')))
        $argList.Add(('"{0}"' -f ($DestPath -replace '"', '\"')))
    }

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $ExePath
    $psi.Arguments = ($argList -join ' ')
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    $outLines = New-Object 'System.Collections.Generic.List[string]'
    $errText = ''
    $code = -1
    try {
        [void]$proc.Start()
        $errTask = $proc.StandardError.ReadToEndAsync()
        $proc.StandardInput.WriteLine($Secret)
        $proc.StandardInput.Flush()
        $proc.StandardInput.Close()
        while ($null -ne ($line = $proc.StandardOutput.ReadLine())) {
            $outLines.Add($line)
            if ($OnProgress -and $line -match '^PCT\s+(\d+)\s+(\d+)\s+(\d+)') {
                & $OnProgress ([int]$Matches[1]) ([int64]$Matches[2]) ([int64]$Matches[3])
            }
        }
        $proc.WaitForExit()
        $errText = $errTask.GetAwaiter().GetResult()
        $code = $proc.ExitCode
    } finally {
        $proc.Dispose()
    }
    return [pscustomobject]@{
        Code = $code
        Out  = ($outLines -join "`n")
        Err  = $errText
    }
}

function Get-BdeMissingText([string]$Out) {
    # bdeexport.exe's "MISSING <offset> <length>" lines as text for the user and for the file beside the image
    $rows = @([regex]::Matches($Out, '(?m)^MISSING (\d+) (\d+)\s*$') | ForEach-Object { , @([int64]$_.Groups[1].Value, [int64]$_.Groups[2].Value) })
    $sum = [int64]0; foreach ($r in $rows) { $sum += $r[1] }
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $lines = @('The drive could not be read in {0} {1}, {2} KB together. The image has zeros there. Files that were in these places are damaged.' -f $rows.Count, $(if ($rows.Count -eq 1) { 'place' } else { 'places' }), ([math]::Ceiling($sum / 1KB)).ToString('N0', $inv))
    $lines += 'Missing (bytes from the start of the drive, and length):'
    foreach ($r in $rows) { $lines += ('{0}  {1}' -f $r[0], $r[1]) }
    return $lines
}

# ---- console: unlock -----------------------------------------------------------------------------------------

function Invoke-Unlock {
    $ErrorActionPreference = 'Continue'
    $host.UI.RawUI.WindowTitle = 'Ianitor - Unlock BitLocker'
    $hasManageBde = Test-Path -LiteralPath $script:BdeManageExe

    Write-Host ''
    Write-Host '  Unlock a BitLocker drive' -ForegroundColor Cyan
    Write-Host '  ------------------------'

    # -ForceBitLocker's 'Z' is a fake drive for the panel's own tile-rendering test, not a real volume; trying
    # to unlock it for real would just fail against manage-bde, so the test here shows "nothing to unlock"
    # instead, the same way it would on a real machine with nothing locked.
    # @(...) around the whole if/else, not just each branch: an if/else used as an expression value unwraps a
    # one-element array to its bare element even when each branch is itself @()-wrapped (confirmed directly;
    # $locked.Count below would then throw under Set-StrictMode for the single-locked-drive case - the common
    # real one, not the rare multi-drive case the loop below was clearly written to handle).
    $locked = @(if ($ForceBitLocker) { @() } else { @(Find-LockedVolume) })
    if (-not $locked) {
        Write-Host '  No locked BitLocker drive found. Nothing to unlock.' -ForegroundColor Yellow
        Write-Host ''; Write-Host '  Press Enter to close.'; [void](Read-Host); return
    }

    $drv = $locked[0]
    if ($locked.Count -gt 1) {
        for ($i = 0; $i -lt $locked.Count; $i++) { Write-Host ("  {0}. {1}:" -f ($i + 1), $locked[$i]) }
        $pick = Read-Host '  Which drive (number)'
        $n = 0; if ([int]::TryParse($pick, [ref]$n) -and $n -ge 1 -and $n -le $locked.Count) { $drv = $locked[$n - 1] }
    }

    Write-Host ("  Drive {0}: is locked." -f $drv)
    # which key is wanted (its Key ID, the first 8 characters of the protector's ID) and where to find it. A
    # customer with a Microsoft account may have several keys online; the right one has this ID.
    $ids = @(Get-RecoveryKeyId $drv)
    if ($ids.Count) {
        foreach ($kid in $ids) { Write-Host ("  Key ID: {0}  (use the recovery key that has this ID)" -f $kid) -ForegroundColor Yellow }
    } else { Write-Host '  Key ID: not readable from this drive.' }
    Write-Host '  Personal PC:     aka.ms/myrecoverykey'
    Write-Host '  Work or school:  aka.ms/aadrecoverykey'

    if (-not $hasManageBde) {
        $info = Get-IanitorBitLockerInfo $drv
        if ($info) {
            Write-Host ("  Encryption:      {0}" -f $info.Encryption)
            if ($info.Protectors.Count) { Write-Host ("  Protectors:      {0}" -f ($info.Protectors -join ', ')) }
            if ($info.HasClearKey) {
                Write-Host '  Note: this drive has a Clear-Key protector (BitLocker is suspended / waiting for activation).' -ForegroundColor Yellow
            }
        }
        $bdeExport = Find-BdeExportExe
        if (-not $bdeExport) {
            Write-Host ''
            Write-Host '  This live system does not include Windows manage-bde.exe, and bdeexport.exe' -ForegroundColor Yellow
            Write-Host '  was not found (place it in ianitorpe\bitlocker\bdeexport.exe for read-only' -ForegroundColor Yellow
            Write-Host '  rescue on LiberNT). Use the Key ID above to verify the recovery key, or' -ForegroundColor Yellow
            Write-Host '  unlock the drive from an Ianitor stick made with Windows PE.' -ForegroundColor Yellow
            Write-Host ''; Write-Host '  Press Enter to close.'; [void](Read-Host); return
        }
        Write-Host ''
        Write-Host '  Copy a BitLocker drive to a decrypted image file (engine: libbde):' -ForegroundColor Cyan
        Write-Host '  The locked drive is only read. The image file needs as much free space as the'
        Write-Host '  whole drive and is NOT encrypted. Open it with 7-Zip or on another PC.'
        Write-Host ''
        Write-Host '  1. Recovery key (48 digits) -> save decrypted image'
        Write-Host '  2. Password -> save decrypted image'
        Write-Host '  3. Cancel'
        $how = Read-Host '  Choose (1, 2, or 3)'
        if ($how -ne '1' -and $how -ne '2') {
            Write-Host '  Cancelled. Nothing was changed.'
            Write-Host ''; Write-Host '  Press Enter to close.'; [void](Read-Host); return
        }
        $mode = if ($how -eq '2') { 'Password' } else { 'Recovery' }
        $secret = $null
        if ($mode -eq 'Recovery') {
            while (-not $secret) {
                $sec = Read-Host '  Recovery key (48 digits, dashes optional; input is hidden)' -AsSecureString
                $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
                try { $raw = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
                finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
                $secret = ConvertTo-RecoveryKey $raw
                $raw = $null
                if (-not $secret) {
                    if ($sec.Length -eq 0) { break }
                    Write-Host '  That was not 48 digits. Type it again (dashes and spaces are fine), or press Enter to cancel.' -ForegroundColor Yellow
                }
            }
        } else {
            $sec = Read-Host '  BitLocker password (input is hidden)' -AsSecureString
            $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
            try { $secret = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
            finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
        }
        if ([string]::IsNullOrEmpty($secret)) {
            Write-Host '  No key or password typed. Nothing was changed.'
            Write-Host ''; Write-Host '  Press Enter to close.'; [void](Read-Host); return
        }
        while ($true) {
            $dest = ([string](Read-Host ("  New image file on ANOTHER drive, for example E:\rescue-{0}.img" -f $drv))).Trim()
            if (-not (Test-BdeRescueTarget $dest $drv) -or -not (Test-Path -LiteralPath $dest)) { break }
            Write-Host ("  {0} is already there, and it is never overwritten. Type another name, or press Enter to cancel." -f $dest) -ForegroundColor Yellow
        }
        if (-not (Test-BdeRescueTarget $dest $drv)) {
            $secret = $null
            Write-Host ("  That file cannot be used. Give a full path with a drive letter, not on X: and not on {0}:. Nothing was changed." -f $drv) -ForegroundColor Yellow
            Write-Host ''; Write-Host '  Press Enter to close.'; [void](Read-Host); return
        }
        Write-Host ("  Decrypting \\.\{0}: -> {1} ..." -f $drv, $dest)
        $res = Invoke-BdeRescueExport -ExePath $bdeExport -SourcePath ("\\.\{0}:" -f $drv) -DestPath $dest.Trim() -Mode $mode -Secret $secret -OnProgress {
            param($pct, $done, $total)
            Write-Host ("`r  Progress: {0,3}% ({1:N0} / {2:N0} MB)" -f $pct, ($done / 1MB), ($total / 1MB)) -NoNewline
        }
        $secret = $null
        Write-Host ''
        if ($res.Code -eq 0) {
            Write-Host ("  Done. Decrypted volume image saved to: {0}" -f $dest.Trim()) -ForegroundColor Green
        } elseif ($res.Code -eq 2) {
            Write-Host ("  Could not unlock {0}:. Check the recovery key or password and try again." -f $drv) -ForegroundColor Yellow
            if ($res.Err) { Write-Host ('  ' + $res.Err.Trim()) }
        } elseif ($res.Code -eq 3) {
            $gaps = @(Get-BdeMissingText $res.Out); $list = $dest.Trim() + '.missing.txt'
            Write-Host ("  Done, but not complete. Decrypted volume image saved to: {0}" -f $dest.Trim()) -ForegroundColor Yellow
            foreach ($g in ($gaps | Select-Object -First 12)) { Write-Host ('  ' + $g) -ForegroundColor Yellow }
            try { [IO.File]::WriteAllLines($list, [string[]]$gaps); Write-Host ("  The whole list is in {0}" -f $list) }
            catch { Write-Host ("  The list could not be saved: {0}" -f $_.Exception.Message) -ForegroundColor Yellow }
        } else {
            $why = $(if ($res.Err -match '(?i)^(write|flush) error') { 'Check the free space on the other drive and try again.' }
                elseif ($res.Err -match '(?i)^read error') { 'A part of the locked drive cannot be read, or the drive was disconnected. The free space is not the cause.' }
                else { 'The reason is below.' })
            Write-Host ("  The image file was not completed (error code {0}). Do not use it. {1}" -f $res.Code, $why) -ForegroundColor Yellow
            if ($res.Err) { Write-Host ('  ' + $res.Err.Trim()) }
        }
        Write-Host ''; Write-Host '  Press Enter to close.'; [void](Read-Host); return
    }

    Write-Host ''
    Write-Host '  1. Recovery key (48 digits)'
    Write-Host '  2. Password'
    $how = Read-Host '  How to unlock (1 or 2)'
    if ($how -eq '1') {
        $key = $null
        while (-not $key) {
            # Read-Host -AsSecureString keeps the 48-digit recovery key off the screen and out of console scrollback
            $sec = Read-Host '  Recovery key (48 digits, dashes optional; input is hidden)' -AsSecureString
            $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
            try { $raw = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
            finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
            $key = ConvertTo-RecoveryKey $raw
            $raw = $null
            if (-not $key) {
                if ($sec.Length -eq 0) { break }
                Write-Host '  That was not 48 digits. Type it again (dashes and spaces are fine), or press Enter to cancel.' -ForegroundColor Yellow
            }
        }
        if (-not $key) { Write-Host '  No key typed. Nothing was changed.'; Write-Host ''; Write-Host '  Press Enter to close.'; [void](Read-Host); return }
        $r = & $script:BdeManageExe -unlock ($drv + ':') -RecoveryPassword $key 2>&1 | Out-String
        $code = $LASTEXITCODE
        $key = $null
    } else {
        # -Password with no value makes manage-bde prompt for it itself (not echoed), so this script never holds it
        Write-Host '  Type the password when asked (it is not shown):'
        $r = & $script:BdeManageExe -unlock ($drv + ':') -Password 2>&1 | Out-String
        $code = $LASTEXITCODE
    }
    Write-Host ''
    Write-Host ($r.Trim())
    if ($code -eq 0) {
        Write-Host ("  {0}: is unlocked. Open it in Dossier." -f $drv) -ForegroundColor Green
    } else {
        Write-Host ("  Could not unlock {0}:. Check the key or password, then start Unlock BitLocker again." -f $drv) -ForegroundColor Yellow
    }
    Write-Host ''; Write-Host '  Press Enter to close.'; [void](Read-Host)
}

# ---- entry point ------------------------------------------------------------------------------------------

if (-not $DefineOnly) {
    if ($StatusOnly) {
        # manage-bde -status-shaped text, so ianitor-menu.ps1's own ConvertFrom-BdeStatus parses both the same way
        foreach ($d in @(Find-LockedVolume)) {
            Write-Output ("Volume {0}:" -f $d)
            Write-Output '    Lock Status: Locked'
        }
    } elseif ($Drive) {
        $v = Get-IanitorBitLockerInfo $Drive
        if ($null -eq $v) {
            Write-Host ("{0}: not a BitLocker volume (or unreadable)." -f $Drive.TrimEnd(':', '\').ToUpperInvariant())
        } else {
            $ids = if ($v.KeyIds.Count) { $v.KeyIds -join ', ' } else { '(none)' }
            $ck  = if ($v.HasClearKey) { ' [CLEAR-KEY / SUSPENDED]' } else { '' }
            Write-Host ("{0}: BitLocker ({1}){2}" -f $v.Drive, $v.Encryption, $ck)
            Write-Host ("    Key ID(s):  {0}" -f $ids)
            Write-Host ("    Protectors: {0}" -f ($v.Protectors -join ', '))
        }
    } else {
        Invoke-Unlock
    }
}
