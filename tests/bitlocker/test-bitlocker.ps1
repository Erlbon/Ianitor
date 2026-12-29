# test-bitlocker.ps1 - unit tests for owntools\ianitor-bitlocker.ps1's pure parsers (synthetic byte buffers and
# sample manage-bde text; never a real volume). Exit 0 = all passed.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$script:ok = 0; $script:fail = 0
function Check([bool]$Pass, [string]$Name, [string]$Detail = '') {
    if ($Pass) { $script:ok++; '{0,-4} {1}' -f 'OK', $Name } else { $script:fail++; '{0,-4} {1}  {2}' -f 'FAIL', $Name, $Detail }
}

. (Join-Path $repo 'owntools\ianitor-bitlocker.ps1') -DefineOnly

# ---- byte-buffer helpers ---------------------------------------------------------------------------------------
function U16([int]$v) { [BitConverter]::GetBytes([uint16]$v) }
function U32([uint32]$v) { [BitConverter]::GetBytes([uint32]$v) }
function U64([uint64]$v) { [BitConverter]::GetBytes([uint64]$v) }

function New-BootSector {
    # a minimal 512-byte boot sector: "-FVE-FS-" at 0x03, one valid metadata offset at 0xB0 (sector-aligned, >= 0x1000)
    $s = New-Object byte[] 512
    [Array]::Copy([System.Text.Encoding]::ASCII.GetBytes('-FVE-FS-'), 0, $s, 0x03, 8)
    [Array]::Copy((U64 0x4000), 0, $s, 0xB0, 8)
    return , $s
}

function New-MetadataBlock {
    param([uint32]$EncMethod = 0x8005, [guid]$VolGuid = ([guid]::NewGuid()), [array]$VmkEntries = @())
    # header: "-FVE-FS-" @0, metadata size @0x40 (4B), header size @0x48 (4B, must be >= 0x30), volume GUID @0x50 (16B),
    # encryption method @0x64 (4B). Entries start right after the header (0x40 + header size).
    $hdrSize = 0x30
    $entryBytes = New-Object 'System.Collections.Generic.List[byte]'
    foreach ($e in $VmkEntries) { $entryBytes.AddRange([byte[]]$e) }
    $blkLen = 0x40 + $hdrSize + $entryBytes.Count
    $b = New-Object byte[] ([Math]::Max($blkLen, 0x70))
    [Array]::Copy([System.Text.Encoding]::ASCII.GetBytes('-FVE-FS-'), 0, $b, 0, 8)
    [Array]::Copy((U32 ([uint32]($hdrSize + $entryBytes.Count))), 0, $b, 0x40, 4)
    [Array]::Copy((U32 $hdrSize), 0, $b, 0x48, 4)
    [Array]::Copy($VolGuid.ToByteArray(), 0, $b, 0x50, 16)
    [Array]::Copy((U32 $EncMethod), 0, $b, 0x64, 4)
    if ($entryBytes.Count -gt 0) { [Array]::Copy($entryBytes.ToArray(), 0, $b, 0x40 + $hdrSize, $entryBytes.Count) }
    return , $b
}

function New-VmkEntry([int]$ProtectionType, [guid]$KeyGuid) {
    # generic entry header: size (2B incl. itself), type (2B, 0x0002=VMK), value type (2B, 0x0008), version (2B)
    # payload: key-identifier GUID (16B), FILETIME (8B), unknown (2B), protection type (2B)
    $payload = New-Object byte[] 28
    [Array]::Copy($KeyGuid.ToByteArray(), 0, $payload, 0, 16)
    [Array]::Copy((U16 $ProtectionType), 0, $payload, 26, 2)
    $hdr = (U16 (8 + $payload.Length)) + (U16 0x0002) + (U16 0x0008) + (U16 1)
    return , ($hdr + $payload)
}

# ---- Test-FveSig / Read-BdeBootSector ---------------------------------------------------------------------------
$sec = New-BootSector
Check (Test-FveSig $sec 0x03) '1a the -FVE-FS- signature is found at offset 3'
Check (-not (Test-FveSig $sec 0x00)) '1b a wrong offset does not match'
Check (-not (Test-FveSig (New-Object byte[] 4) 0x03)) '1c a too-short buffer does not match (no out-of-range read)'

$offs = Read-BdeBootSector $sec
Check ($null -ne $offs -and $offs.Count -eq 1 -and $offs[0] -eq 0x4000) '2a one valid Win7+ metadata offset is read (0xB0)'

$badSec = New-BootSector
[Array]::Copy((U64 513), 0, $badSec, 0xB0, 8)   # not sector-aligned: must be skipped
Check ((Read-BdeBootSector $badSec).Count -eq 0) '2b a metadata offset that is not sector-aligned is skipped'

$noSig = New-Object byte[] 512
Check ($null -eq (Read-BdeBootSector $noSig)) '2c no -FVE-FS- signature: returns null, not a Vista guess'

# Vista (v1) fallback: cluster number at 0x38, bytes/sector at 0x0B, sectors/cluster at 0x0D
$vSec = New-Object byte[] 512
[Array]::Copy([System.Text.Encoding]::ASCII.GetBytes('-FVE-FS-'), 0, $vSec, 0x03, 8)
[Array]::Copy((U16 512), 0, $vSec, 0x0B, 2)
$vSec[0x0D] = 8
[Array]::Copy((U64 4), 0, $vSec, 0x38, 8)
$vOffs = Read-BdeBootSector $vSec
Check ($null -ne $vOffs -and $vOffs.Count -eq 1 -and $vOffs[0] -eq (4 * 512 * 8)) '2d Vista-era fallback: cluster number converted to a byte offset'

# ---- Read-BdeMetadataBlock --------------------------------------------------------------------------------------
$noMetaSig = New-Object byte[] 0x70
Check ($null -eq (Read-BdeMetadataBlock $noMetaSig)) '3a no -FVE-FS- signature on the metadata block: returns null'

$vg = [guid]::NewGuid()
$plainBlock = New-MetadataBlock -EncMethod 0x8005 -VolGuid $vg
$meta = Read-BdeMetadataBlock $plainBlock
Check ($null -ne $meta) '3b a well-formed block with no VMK entries parses'
Check ($meta.VolumeGuid -eq $vg.ToString('D').ToUpperInvariant()) '3c the volume GUID is read from the right offset (0x50)'
Check ($meta.Encryption -eq 'AES-XTS-256') '3d the encryption-method value 0x8005 is named AES-XTS-256'

# the width regression this file fixed: the encryption-method field is 4 bytes (absolute offset 0x64), not 2. A
# value whose upper 16 bits are non-zero must NOT be read as if only the lower 16 bits existed.
$wideBlock = New-MetadataBlock -EncMethod 0x00018005 -VolGuid $vg
$wideMeta = Read-BdeMetadataBlock $wideBlock
Check ($wideMeta.Encryption -ne 'AES-XTS-256') '3e encryption method is read as 4 bytes, not truncated to the low 16 bits'
Check ($wideMeta.Encryption -eq '0x00018005') '3f an unrecognised (here: synthetic) 4-byte encryption method is reported in full'

# a RecoveryPassword VMK entry: its Key ID (first 8 hex chars of the key-identifier GUID) is extracted
$kg = [guid]::Parse('ABCDEF12-3456-7890-ABCD-EF1234567890')
$rpBlock = New-MetadataBlock -VmkEntries @((New-VmkEntry 0x0800 $kg))
$rpMeta = Read-BdeMetadataBlock $rpBlock
Check ($rpMeta.Protectors -contains 'RecoveryPassword') '4a a RecoveryPassword protector entry is recognised'
Check ($rpMeta.KeyIds.Count -eq 1 -and $rpMeta.KeyIds[0] -eq $kg.ToString('D').ToUpperInvariant().Substring(0, 8)) '4b its Key ID is the key-identifier GUID''s first 8 characters'
Check (-not $rpMeta.HasClearKey) '4c a RecoveryPassword-only block is not flagged Clear-Key'

# a ClearKey VMK entry (suspended BitLocker): flagged, and contributes no Key ID
$ckBlock = New-MetadataBlock -VmkEntries @((New-VmkEntry 0x0000 ([guid]::NewGuid())))
$ckMeta = Read-BdeMetadataBlock $ckBlock
Check ($ckMeta.HasClearKey) '4d a ClearKey protector entry is flagged (suspended / waiting for activation)'
Check ($ckMeta.KeyIds.Count -eq 0) '4e a ClearKey entry alone yields no recovery Key ID'

# several protectors on one volume: TPM + RecoveryPassword together
$kg2 = [guid]::NewGuid()
$multiBlock = New-MetadataBlock -VmkEntries @((New-VmkEntry 0x0100 ([guid]::NewGuid())), (New-VmkEntry 0x0800 $kg2))
$multiMeta = Read-BdeMetadataBlock $multiBlock
Check ($multiMeta.Protectors -contains 'TPM' -and $multiMeta.Protectors -contains 'RecoveryPassword') '4f TPM and RecoveryPassword protectors are both read from the same block'
Check ($multiMeta.KeyIds.Count -eq 1 -and $multiMeta.KeyIds[0] -eq $kg2.ToString('D').ToUpperInvariant().Substring(0, 8)) '4g only the RecoveryPassword entry contributes a Key ID'

# ---- manage-bde text converters ---------------------------------------------------------------------------------
$statusText = @'
Volume C: []
    [OS Volume]
    Lock Status:    Unlocked

Volume D: [Data]
    Lock Status:    Locked

Volume Z: []
    Lock Status:    Locked
'@
$locked = ConvertFrom-BdeStatus $statusText
Check (($locked -join ',') -eq 'D,Z') '5a only the locked volumes are returned, unlocked ones are skipped'

$protText = @'
    Numerical Password:
      ID: {12345678-ABCD-1234-ABCD-1234567890AB}
      Password:

    TPM:
      ID: {ABCDEF12-0000-0000-0000-000000000000}
'@
$ids = ConvertFrom-BdeProtectors $protText
Check (($ids -join ',') -eq '12345678') '5b the Key ID is the first 8 characters of the Numerical Password protector''s ID, other protectors ignored'

Check ((ConvertTo-RecoveryKey '123456-123456-123456-123456-123456-123456-123456-123456') -eq '123456-123456-123456-123456-123456-123456-123456-123456') '6a a 48-digit key with dashes normalises unchanged'
Check ((ConvertTo-RecoveryKey '123456123456123456123456123456123456123456123456') -eq '123456-123456-123456-123456-123456-123456-123456-123456') '6b a 48-digit key with no separators is grouped into 8x6'
Check ($null -eq (ConvertTo-RecoveryKey '12345')) '6c a short key is rejected (null), not padded or guessed'

# ---- the -ForceBitLocker test path (no real volume I/O) ---------------------------------------------------------
$script:ForceBitLocker = $true
Check (((Find-LockedVolume) -join ',') -eq 'Z') '7a -ForceBitLocker makes Find-LockedVolume report the fake Z: drive'
$script:ForceBitLocker = $false

# ---- Open-RawVolumeReadOnly's actual CreateFileW call (no real volume, but the real P/Invoke arguments) --------
# GENERIC_READ = 0x80000000 once threw from [uint32]0x80000000 (parses as Int32 -2147483648; a cast from a
# negative value throws instead of reinterpreting the bits), so Get-IanitorBitLockerInfo's try/catch swallowed
# it on every real drive and always reported "not a BitLocker volume" - caught only by testing a real locked
# drive, since every other test here uses synthetic buffers and never calls this function. A bogus drive letter
# exercises the same CreateFileW call (and must fail cleanly, not throw) without touching a real volume.
try {
    $noVol = Open-RawVolumeReadOnly '\\.\~:'
    Check ($null -eq $noVol) '7n Open-RawVolumeReadOnly on a nonexistent device returns $null, not a thrown error'
} catch {
    Check $false '7n Open-RawVolumeReadOnly on a nonexistent device returns $null, not a thrown error' $_.Exception.Message
}
$usedLetters = @(try { [System.IO.DriveInfo]::GetDrives() | ForEach-Object { $_.Name.Substring(0, 1).ToUpperInvariant() } } catch { @() })
$unusedLetter = @('Y', 'X', 'W', 'V', 'U') | Where-Object { $usedLetters -notcontains $_ } | Select-Object -First 1
if ($unusedLetter) {
    try {
        $noInfo = Get-IanitorBitLockerInfo $unusedLetter
        Check ($null -eq $noInfo) '7o Get-IanitorBitLockerInfo on an unused drive letter returns $null, not a thrown error'
    } catch {
        Check $false '7o Get-IanitorBitLockerInfo on an unused drive letter returns $null, not a thrown error' $_.Exception.Message
    }
}

# ---- Get-IanitorBitLockerInfo end-to-end against a fake disk (the partition-offset arithmetic) -----------------
# A real locked drive proved \\.\<drive>: is blocked by Windows' own BitLocker filter driver while locked, so
# Get-IanitorBitLockerInfo now reads \\.\PhysicalDriveN at the partition's own Get-Partition offset instead, and
# every subsequent block read adds that same base offset. A synthetic "disk" with a non-zero base is the only
# way to catch a wrong-offset regression here without a real disk: a base of 0 would hide an "added nothing"
# bug the real drive would not.
$fakeBase = [int64]0x6000
$fakeMetaRel = 0x4000
$fakeVmk = New-VmkEntry $script:PROT_RECOVERY_PW ([guid]'11111111-2222-3333-4444-555555555555')
$fakeMetaBlk = New-MetadataBlock -EncMethod 0x8004 -VmkEntries @($fakeVmk)
# Read-BdeExactBytes requires >= 512 bytes actually read, same as a real boot-sector read; pad past the
# block's own (short, synthetic) length so the read is not mistaken for a truncated/failed one.
$fakeDisk = New-Object byte[] ($fakeBase + $fakeMetaRel + [Math]::Max($fakeMetaBlk.Length, 512))
[Array]::Copy((New-BootSector), 0, $fakeDisk, $fakeBase, 512)
[Array]::Copy($fakeMetaBlk, 0, $fakeDisk, $fakeBase + $fakeMetaRel, $fakeMetaBlk.Length)
function Get-Partition {
    [CmdletBinding()] param([string]$DriveLetter)
    [pscustomobject]@{ Offset = $fakeBase; DiskNumber = 77 }
}
function Open-RawVolumeReadOnly {
    param([string]$DevicePath)
    New-Object System.IO.MemoryStream (, $fakeDisk)
}
$fakeInfo = Get-IanitorBitLockerInfo 'Q'
Check ($null -ne $fakeInfo) '9a Get-IanitorBitLockerInfo finds the fake disk through a non-zero partition offset'
Check ($fakeInfo.Encryption -eq 'AES-XTS-128') '9a Get-IanitorBitLockerInfo reads the encryption method past the offset' $fakeInfo.Encryption
Check (($fakeInfo.KeyIds -join ',') -eq '11111111') '9b Get-IanitorBitLockerInfo reads the Key ID past the offset' ($fakeInfo.KeyIds -join ',')
# a real drive with exactly one Key ID failed here: KeyIds = if ($meta) { $meta.KeyIds } else { @() } unwraps a
# one-element array to its bare element, so .Count (this file runs under Set-StrictMode, inherited from the
# dot-sourced real file above) threw "The property 'Count' cannot be found on this object" - -Drive's own
# console output hit this directly; Find-IanitorBitLockerVolumes did not, since Format-Table never touches .Count.
try {
    Check ($fakeInfo.KeyIds.Count -eq 1) '9c Get-IanitorBitLockerInfo.KeyIds stays an array for exactly one Key ID, not a bare string'
} catch {
    Check $false '9c Get-IanitorBitLockerInfo.KeyIds stays an array for exactly one Key ID, not a bare string' $_.Exception.Message
}

# ---- Task 7: HasClearKey (suspended) volumes excluded from raw Find-LockedVolume ------------------------------
$origManage = $script:BdeManageExe
$script:BdeManageExe = 'C:\no-such-manage-bde-for-test\manage-bde.exe'
function Find-IanitorBitLockerVolumes {
    return @(
        [pscustomobject]@{ Drive = 'D'; HasClearKey = $false },
        [pscustomobject]@{ Drive = 'E'; HasClearKey = $true }
    )
}
try {
    $rawLocked = @(Find-LockedVolume)
    Check (($rawLocked -join ',') -eq 'D') '7b raw Find-LockedVolume skips HasClearKey (suspended) volumes' ($rawLocked -join ',')
} finally {
    $script:BdeManageExe = $origManage
}

# ---- Task 2: read-only BitLocker rescue helpers (bdeexport.exe) ------------------------------------------------
Check (Test-BdeRescueTarget 'E:\rescue-C.img' 'C') '7c Test-BdeRescueTarget accepts an absolute file path on another drive'
Check (-not (Test-BdeRescueTarget 'C:\rescue-C.img' 'C')) '7d Test-BdeRescueTarget rejects the locked source drive itself'
Check (-not (Test-BdeRescueTarget 'X:\rescue-C.img' 'C')) '7e Test-BdeRescueTarget rejects the X: RAM disk'
Check (-not (Test-BdeRescueTarget 'rescue-C.img' 'C')) '7f Test-BdeRescueTarget rejects a relative path'
Check (-not (Test-BdeRescueTarget 'E:\' 'C')) '7g Test-BdeRescueTarget rejects a bare drive root with no file name'

$mockDir = Join-Path ([IO.Path]::GetTempPath()) ('ianitor-bde-test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $mockDir | Out-Null
try {
    $mockCmd = Join-Path $mockDir 'mock-bdeexport.cmd'
    # Mock exe echoes its command-line args, reads one line from stdin, emits UNLOCKED + PCT lines, and exits 0.
    @(
        '@echo off',
        'set /p SECRET=',
        'echo ARGS:%*',
        'echo SECRET_LEN_OK:%SECRET:~0,6%',
        'echo UNLOCKED SIZE=1048576 METHOD=0x8005',
        'echo PCT 50 524288 1048576',
        'echo PCT 100 1048576 1048576',
        'exit /b 0'
    ) -join "`r`n" | Set-Content -LiteralPath $mockCmd -Encoding Ascii

    $origExport = $script:BdeExportExe
    $script:BdeExportExe = $mockCmd
    try {
        Check ((Find-BdeExportExe) -eq $mockCmd) '7h Find-BdeExportExe returns $script:BdeExportExe when present'
        $pcts = New-Object 'System.Collections.Generic.List[int]'
        $testKey = '111111-222222-333333-444444-555555-666666-777777-888888'
        $r = Invoke-BdeRescueExport -ExePath $mockCmd -SourcePath '\\.\C:' -DestPath 'E:\rescue-C.img' -Mode Recovery -Secret $testKey -OnProgress {
            param($pct, $done, $total)
            $pcts.Add($pct)
        }
        Check ($r.Code -eq 0) '7i Invoke-BdeRescueExport returns exit code 0 on mock success' ("code=$($r.Code)")
        Check ($r.Out -match 'ARGS:--recovery-stdin') '7j Invoke-BdeRescueExport passes --recovery-stdin flag'
        Check ($r.Out -notmatch '111111-222222') '7k Invoke-BdeRescueExport never puts the recovery key on the command line'
        Check ($r.Out -match 'SECRET_LEN_OK:111111') '7l Invoke-BdeRescueExport delivers the secret over stdin'
        Check (($pcts -join ',') -eq '50,100') '7m Invoke-BdeRescueExport streams PCT progress callbacks' ($pcts -join ',')
        $there = Join-Path $mockDir 'earlier-rescue.img'; Set-Content -LiteralPath $there -Value 'an earlier rescue' -Encoding Ascii
        $said = ''; try { [void](Invoke-BdeRescueExport -ExePath $mockCmd -SourcePath '\\.\C:' -DestPath $there -Mode Recovery -Secret $testKey) } catch { $said = [string]$_ }
        Check ($said -match 'already there' -and (Get-Content -LiteralPath $there) -eq 'an earlier rescue') '7n Invoke-BdeRescueExport never overwrites an image that is there' $said
    } finally {
        $script:BdeExportExe = $origExport
    }

    # ---- a drive with places that cannot be read: the real bdeexport.c with a made-up libbde (fake-libbde\libbde.h) ----
    $gaps = @(Get-BdeMissingText "UNLOCKED SIZE=1 METHOD=0x8005`nMISSING 4096 8192`nPCT 100 1 1`nMISSING 5000000000 4096")
    Check ($gaps[0] -match 'in 2 places, 12 KB together' -and ($gaps[2..3] -join '|') -eq '4096  8192|5000000000  4096') '7p the missing places are named, with offset and length' ($gaps -join '|')
    $gcc = [string]$env:IANITOR_GCC
    if (-not $gcc) { $c = Get-Command gcc.exe -ErrorAction SilentlyContinue; if ($c) { $gcc = $c.Source } }
    if (-not $gcc) { 'SKIP 7q-7t: no gcc.exe (put it on the PATH, or name it in IANITOR_GCC)' }
    else {
        $exe = Join-Path $mockDir 'bdeexport-test.exe'
        $oldPath = $env:PATH; $env:PATH = (Split-Path $gcc) + ';' + $env:PATH
        $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        try { $said = (& $gcc -O2 -Wall -Wextra -static ('-I' + (Join-Path $PSScriptRoot 'fake-libbde')) (Join-Path $repo 'bitlocker\source\bdeexport.c') -o $exe 2>&1 | Out-String); $code = $LASTEXITCODE }
        finally { $env:PATH = $oldPath; $ErrorActionPreference = $eap }
        Check ($code -eq 0 -and -not $said.Trim()) '7q bdeexport.c compiles without a warning' $said
        function Invoke-Fake([string]$Name, [int64]$Size, [string]$Bad, [string]$Gone) {
            $env:FAKE_BDE_SIZE = [string]$Size; $env:FAKE_BDE_BAD = $Bad; $env:FAKE_BDE_GONE = $Gone
            $img = Join-Path $mockDir ($Name + '.img')
            $r = Invoke-BdeRescueExport -ExePath $exe -SourcePath 'made-up' -DestPath $img -Mode Recovery -Secret $testKey
            return @{ Code = $r.Code; Out = $r.Out; Err = $r.Err; Bytes = [IO.File]::ReadAllBytes($img) }
        }
        try {
            $size = 5MB + 12288
            $whole = Invoke-Fake 'whole' $size '' ''
            Check ($whole.Code -eq 0 -and $whole.Bytes.Length -eq $size -and $whole.Out -notmatch 'MISSING') '7r a good drive: complete, exit code 0' ($whole.Out)
            # one bad 512-byte sector, one place over the border of two 1 MB reads, and the very end
            $r = Invoke-Fake 'gaps' $size ('1050112 512 2093056 8192 ' + ($size - 4096) + ' 4096') ''
            $want = $whole.Bytes.Clone(); foreach ($g in @(@(1048576, 4096), @(2093056, 8192), @(($size - 4096), 4096))) { [Array]::Clear($want, $g[0], $g[1]) }
            Check ($r.Code -eq 3 -and $r.Bytes.Length -eq $size -and [Convert]::ToBase64String($r.Bytes) -ceq [Convert]::ToBase64String($want)) '7s places that cannot be read: zeros there, every other byte at its own offset' ('code ' + $r.Code + ', ' + $r.Bytes.Length + ' bytes')
            $m = @([regex]::Matches($r.Out, '(?m)^MISSING.*$') | ForEach-Object { $_.Value.Trim() }) -join '|'
            Check ($m -eq ('MISSING 1048576 4096|MISSING 2093056 8192|MISSING ' + ($size - 4096) + ' 4096')) '7s and each of them is reported' $m
            $r = Invoke-Fake 'dead' 60MB ([string](3MB) + ' ' + [string](40MB)) ''
            Check ($r.Code -eq 3 -and $r.Bytes.Length -eq 60MB -and $r.Bytes[43MB] -ne 0 -and $r.Out -match "(?m)^MISSING 3145728 41943040\s*$") '7s a long dead area is passed, and what comes after it is read' ('code ' + $r.Code + ' ' + $r.Err)
            $r = Invoke-Fake 'start' 60MB ('0 ' + [string](30MB)) ''
            Check ($r.Code -eq 3 -and $r.Bytes.Length -eq 60MB -and $r.Bytes[30MB] -ne 0) '7s the same at the very start of the drive' ('code ' + $r.Code + ' ' + $r.Err)
            $r = Invoke-Fake 'gone' 200MB '' ([string](3MB))
            Check ($r.Code -eq 1 -and $r.Err -match '^Read error: the drive no longer answers' -and $r.Bytes.Length -lt 30MB) '7t a drive that is unplugged: it stops, and does not fill the image with zeros' ('code ' + $r.Code + ', ' + $r.Bytes.Length + ' bytes')
        } finally { foreach ($n in 'SIZE', 'BAD', 'GONE') { Remove-Item ('env:FAKE_BDE_' + $n) -ErrorAction SilentlyContinue } }
    }
} finally {
    Remove-Item -LiteralPath $mockDir -Recurse -Force -ErrorAction SilentlyContinue
}

# ---- parse and ASCII check of the file itself ---------------------------------------------------------------
$p = Join-Path $repo 'owntools\ianitor-bitlocker.ps1'
$bytes = [IO.File]::ReadAllBytes($p)
Check (-not @($bytes | Where-Object { $_ -gt 127 }).Count) '8a ianitor-bitlocker.ps1 is ASCII'
$err = $null; [void][System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$null, [ref]$err)
Check ($null -eq $err -or $err.Count -eq 0) '8b ianitor-bitlocker.ps1 parses with no errors' ($err -join '; ')
$cSrc = Join-Path $repo 'bitlocker\source\bdeexport.c'
Check ((Test-Path -LiteralPath $cSrc) -and -not @([IO.File]::ReadAllBytes($cSrc) | Where-Object { $_ -gt 127 }).Count) '8c bitlocker\source\bdeexport.c exists and is ASCII'
$bTxt = Join-Path $repo 'bitlocker\source\BUILD.txt'
Check ((Test-Path -LiteralPath $bTxt) -and -not @([IO.File]::ReadAllBytes($bTxt) | Where-Object { $_ -gt 127 }).Count) '8d bitlocker\source\BUILD.txt exists and is ASCII'

''
'{0} passed, {1} failed' -f $script:ok, $script:fail
if ($script:fail) { exit 1 } else { exit 0 }
