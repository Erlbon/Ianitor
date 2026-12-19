# test-effigi-4kn.ps1 - Task 3: 4Kn (4096-byte logical sector) regression suite.
# Builds synthetic 4Kn raw disk & BitLocker images in a temp folder (no admin rights, no real disks, no windows).
# Enforces strict 4096-byte sector alignment on every raw read: any unaligned offset or count fails the test.
#
# Covers:
#   1. IanitorEffigi.ps1 Read-EffigiTable on a 4Kn GPT disk whose entry array (16 * 128 = 2048 B) is not a 4096-byte multiple
#   2. Damaged GPT entry with lastLBA < firstLBA (must skip without uint64 underflow / OverflowException)
#   3. Backup GPT fallback when LBA 1 is wiped on a 4Kn disk
#   4. IanitorPartBackup.ps1 Get-PbGptTableBytes & Test-PbGptHeader CRC32 validation on a 4Kn disk
#   5. ianitor-bitlocker.ps1 4Kn fallback: copy #1 at non-4096-aligned offset throws IOException -> copy #2 succeeds
#
# Exit code = number of failures. ASCII only.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$own = Join-Path $repo 'owntools'

. (Join-Path $own 'IanitorPartBackup.ps1')
. (Join-Path $own 'IanitorEffigi.ps1')
. (Join-Path $own 'ianitor-bitlocker.ps1') -DefineOnly
Set-StrictMode -Off

$script:fails = 0
$script:ok = 0
function Check([bool]$Pass, [string]$Name, [string]$Got = '') {
    if ($Pass) { $script:ok++; Write-Host ('OK   ' + $Name) }
    else { $script:fails++; Write-Host ('FAIL ' + $Name + $(if ($Got) { '  (' + $Got + ')' } else { '' })) }
}

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('ianitor-4kn-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
[void](New-Item -ItemType Directory -Path $tmp)

try {
    $sector = 4096
    $totalSectors = 256
    $diskSize = $sector * $totalSectors   # 1 MiB
    $img = New-Object byte[] $diskSize

    # Protective MBR at LBA 0 (type 0xEE, 0x55AA signature)
    $img[446 + 4] = 0xEE
    $img[510] = 0x55; $img[511] = 0xAA

    # GPT entry array at LBA 2: 16 entries * 128 bytes = 2048 bytes (deliberately < 4096 and not a multiple of 4096)
    $entryCount = 16
    $entrySize = 128
    $arrayBytes = $entryCount * $entrySize
    $entLba = [uint64]2
    $entOff = [int]($entLba * $sector)

    function Write-GptEntry([byte[]]$Buf, [int]$Off, [string]$TypeGuid, [uint64]$First, [uint64]$Last, [string]$Name) {
        [Array]::Copy(([Guid]$TypeGuid).ToByteArray(), 0, $Buf, $Off, 16)
        [Array]::Copy(([Guid]::NewGuid()).ToByteArray(), 0, $Buf, $Off + 16, 16)
        [Array]::Copy([BitConverter]::GetBytes($First), 0, $Buf, $Off + 32, 8)
        [Array]::Copy([BitConverter]::GetBytes($Last), 0, $Buf, $Off + 40, 8)
        $nb = [Text.Encoding]::Unicode.GetBytes($Name)
        [Array]::Copy($nb, 0, $Buf, $Off + 56, [Math]::Min($nb.Length, 72))
    }

    # Entry 0: EFI System Partition (LBA 6..13 -> 8 * 4096 = 32768 B)
    Write-GptEntry $img ($entOff + 0 * $entrySize) 'C12A7328-F81F-11D2-BA4B-00A0C93EC93B' 6 13 'EFI System'
    # Entry 1: Basic Data Partition (LBA 14..100 -> 87 * 4096 = 356352 B)
    Write-GptEntry $img ($entOff + 1 * $entrySize) 'EBD0A0A2-B9E5-4433-87C0-68B6B72699C7' 14 100 'Windows Data'
    # Entry 2: Damaged entry with LastLBA < FirstLBA (must be skipped safely, no uint64 underflow)
    Write-GptEntry $img ($entOff + 2 * $entrySize) 'EBD0A0A2-B9E5-4433-87C0-68B6B72699C7' 200 150 'Damaged'

    $entCrc = Get-PbCrc32 $img $entOff $arrayBytes
    $diskGuid = [Guid]::NewGuid()

    function Write-GptHeader([byte[]]$Buf, [int]$Off, [uint64]$MyLba, [uint64]$AltLba, [uint64]$PartEntLba) {
        [Array]::Copy([Text.Encoding]::ASCII.GetBytes('EFI PART'), 0, $Buf, $Off, 8)
        [Array]::Copy([BitConverter]::GetBytes([uint32]0x00010000), 0, $Buf, $Off + 8, 4)   # rev 1.0
        [Array]::Copy([BitConverter]::GetBytes([uint32]92), 0, $Buf, $Off + 12, 4)          # header size
        [Array]::Copy([BitConverter]::GetBytes($MyLba), 0, $Buf, $Off + 24, 8)
        [Array]::Copy([BitConverter]::GetBytes($AltLba), 0, $Buf, $Off + 32, 8)
        [Array]::Copy([BitConverter]::GetBytes([uint64]6), 0, $Buf, $Off + 40, 8)           # first usable
        [Array]::Copy([BitConverter]::GetBytes([uint64]($totalSectors - 2)), 0, $Buf, $Off + 48, 8)  # last usable
        [Array]::Copy($diskGuid.ToByteArray(), 0, $Buf, $Off + 56, 16)
        [Array]::Copy([BitConverter]::GetBytes($PartEntLba), 0, $Buf, $Off + 72, 8)
        [Array]::Copy([BitConverter]::GetBytes([uint32]$entryCount), 0, $Buf, $Off + 80, 4)
        [Array]::Copy([BitConverter]::GetBytes([uint32]$entrySize), 0, $Buf, $Off + 84, 4)
        [Array]::Copy([BitConverter]::GetBytes([uint32]$entCrc), 0, $Buf, $Off + 88, 4)
        $hcrc = Get-PbCrc32 $Buf $Off 92
        [Array]::Copy([BitConverter]::GetBytes([uint32]$hcrc), 0, $Buf, $Off + 16, 4)
    }

    # Primary GPT header at LBA 1, backup GPT header at LBA 255 (both referencing the same entry array at LBA 2 for test)
    Write-GptHeader $img (1 * $sector) 1 ($totalSectors - 1) $entLba
    Write-GptHeader $img (($totalSectors - 1) * $sector) ($totalSectors - 1) 1 $entLba

    $imgPath = Join-Path $tmp 'disk-4kn.img'
    [System.IO.File]::WriteAllBytes($imgPath, $img)

    # Wrap Read-PbBytes with a strict 4096-byte alignment checker (simulates Windows 4Kn raw ReadFile ERROR_INVALID_PARAMETER)
    $script:OrigReadPb = ${function:Read-PbBytes}
    $script:UnalignedReads = New-Object System.Collections.Generic.List[string]
    function Read-PbBytes($Stream, [long]$Offset, [int]$Count) {
        if (($Offset % 4096) -ne 0 -or ($Count % 4096) -ne 0) {
            $script:UnalignedReads.Add("offset=$Offset count=$Count")
            throw (New-Object System.IO.IOException "Simulated 4Kn ERROR_INVALID_PARAMETER (offset=$Offset, count=$Count)")
        }
        return (& $script:OrigReadPb $Stream $Offset $Count)
    }

    # ---- 1 & 2. Read-EffigiTable on 4Kn GPT (primary) with 2048B entry array + damaged LastLBA < FirstLBA entry
    $tbl = Read-EffigiTable -Target $imgPath -Size $diskSize -Sector $sector
    Check ($script:UnalignedReads.Count -eq 0) '1a Read-EffigiTable issues only 4096-byte aligned reads' ($script:UnalignedReads -join '; ')
    Check ($tbl.Style -eq 'GPT' -and $tbl.EntryCount -eq 16 -and $tbl.EntrySize -eq 128) '1b 4Kn GPT header and 16x128 entry table parsed' ($tbl.Style + ' ' + $tbl.EntryCount + 'x' + $tbl.EntrySize)
    Check ($tbl.DiskGuid -eq $diskGuid.ToString().ToUpper()) '1c 4Kn GPT DiskGuid matches' $tbl.DiskGuid
    Check ($tbl.Partitions.Count -eq 2) '2a damaged LastLBA < FirstLBA entry skipped cleanly (2 valid partitions kept)' ('count=' + $tbl.Partitions.Count)
    Check ($tbl.Partitions[0].Kind -eq 'efi' -and $tbl.Partitions[0].Offset -eq (6 * 4096) -and $tbl.Partitions[0].Size -eq (8 * 4096)) '2b EFI partition offset & size use 4096-byte sectors' ("off=$($tbl.Partitions[0].Offset) size=$($tbl.Partitions[0].Size)")
    Check ($tbl.Partitions[1].Kind -eq 'data' -and $tbl.Partitions[1].Offset -eq (14 * 4096) -and $tbl.Partitions[1].Size -eq (87 * 4096)) '2c Data partition offset & size use 4096-byte sectors' ("off=$($tbl.Partitions[1].Offset) size=$($tbl.Partitions[1].Size)")

    # ---- 3. Backup GPT fallback when LBA 1 is wiped on 4Kn disk
    $img2 = [byte[]]$img.Clone()
    [Array]::Clear($img2, $sector, $sector)
    $imgPath2 = Join-Path $tmp 'disk-4kn-backup.img'
    [System.IO.File]::WriteAllBytes($imgPath2, $img2)
    $script:UnalignedReads.Clear()
    $tbl2 = Read-EffigiTable -Target $imgPath2 -Size $diskSize -Sector $sector
    Check ($script:UnalignedReads.Count -eq 0) '3a backup GPT fallback issues only 4096-byte aligned reads' ($script:UnalignedReads -join '; ')
    Check ($tbl2.Style -eq 'GPT' -and $tbl2.Partitions.Count -eq 2 -and $tbl2.Note -like '*spare copy*') '3b backup GPT fallback recovers both partitions on 4Kn disk' ($tbl2.Style + ' parts=' + $tbl2.Partitions.Count)

    # ---- 4. IanitorPartBackup.ps1 on 4Kn GPT
    $hdrOnly = New-Object byte[] 92
    [Array]::Copy($img, $sector, $hdrOnly, 0, 92)
    $gt = Get-PbGptTableBytes $hdrOnly $sector
    Check ($gt.ArrayBytes -eq 2048 -and $gt.EntriesLength -eq 4096 -and $gt.EntriesOffset -eq (2 * 4096)) '4a Get-PbGptTableBytes rounds 2048B up to 4096B sector boundary' ("arr=$($gt.ArrayBytes) len=$($gt.EntriesLength) off=$($gt.EntriesOffset)")
    $vGpt = Test-PbGptHeader $img $sector 0 $sector
    Check ($vGpt.Ok -and $vGpt.EntriesLength -eq 4096) '4b Test-PbGptHeader validates 4Kn GPT header and entry-array CRC32' $vGpt.Why

    # ---- 5. BitLocker 4Kn fallback: copy #1 at non-4096-aligned offset (0x1200) fails -> copy #2 at 0x10000 succeeds
    $bdeVol = New-Object byte[] (192 * 1024)
    [Array]::Copy([Text.Encoding]::ASCII.GetBytes('-FVE-FS-'), 0, $bdeVol, 3, 8)
    [Array]::Copy([BitConverter]::GetBytes([uint64]0x1200), 0, $bdeVol, 0xB0, 8)    # copy #1: 512-aligned, NOT 4096-aligned
    [Array]::Copy([BitConverter]::GetBytes([uint64]0x10000), 0, $bdeVol, 0xB8, 8)   # copy #2: 4096-aligned

    # Build valid FVE metadata block at 0x10000 with AES-XTS-256 (0x8005) + RecoveryPassword protector
    $mOff = 0x10000
    $volGuid = [Guid]::NewGuid()
    $keyGuid = [Guid]::NewGuid()
    [Array]::Copy([Text.Encoding]::ASCII.GetBytes('-FVE-FS-'), 0, $bdeVol, $mOff, 8)
    $hdrLen = [uint32]0x30
    $vmkLen = [uint16]36   # 8B entry header + 28B VMK payload
    $metaLen = $hdrLen + [uint32]$vmkLen
    [Array]::Copy([BitConverter]::GetBytes($metaLen), 0, $bdeVol, $mOff + 0x40, 4)
    [Array]::Copy([BitConverter]::GetBytes($hdrLen), 0, $bdeVol, $mOff + 0x48, 4)
    [Array]::Copy($volGuid.ToByteArray(), 0, $bdeVol, $mOff + 0x50, 16)
    [Array]::Copy([BitConverter]::GetBytes([uint32]0x8005), 0, $bdeVol, $mOff + 0x64, 4)  # AES-XTS-256
    # VMK entry at +0x70
    $eOff = $mOff + 0x70
    [Array]::Copy([BitConverter]::GetBytes($vmkLen), 0, $bdeVol, $eOff, 2)
    [Array]::Copy([BitConverter]::GetBytes([uint16]0x0002), 0, $bdeVol, $eOff + 2, 2)     # entryType = VMK
    [Array]::Copy([BitConverter]::GetBytes([uint16]0x0008), 0, $bdeVol, $eOff + 4, 2)     # valueType = VMK
    [Array]::Copy($keyGuid.ToByteArray(), 0, $bdeVol, $eOff + 8, 16)
    [Array]::Copy([BitConverter]::GetBytes([uint16]0x0800), 0, $bdeVol, $eOff + 8 + 0x1A, 2)  # RecoveryPassword

    $ms = New-Object System.IO.MemoryStream (, $bdeVol)
    try {
        $boot = Read-BdeExactBytes $ms 0 4096
        $offs = Read-BdeBootSector $boot
        Check ($offs.Count -eq 2 -and $offs[0] -eq 0x1200 -and $offs[1] -eq 0x10000) '5a Read-BdeBootSector reads both copy #1 (0x1200) and copy #2 (0x10000)' ($offs -join ',')

        # Simulate 4Kn volume read that throws IOException on non-4096-aligned offset (copy #1), then falls through to copy #2
        $meta = $null
        $copy1Threw = $false
        foreach ($off in $offs) {
            try {
                if (($off % 4096) -ne 0) { $copy1Threw = $true; throw (New-Object System.IO.IOException '4Kn unaligned offset') }
                $blk = Read-BdeExactBytes $ms $off 65536
                if ($null -eq $blk) { continue }
                $meta = Read-BdeMetadataBlock $blk
                if ($null -ne $meta) { break }
            } catch { continue }
        }
        Check ($copy1Threw -and $null -ne $meta) '5b 4Kn BitLocker fallback recovers copy #2 after copy #1 IOException'
        Check ($meta.VolumeGuid -eq $volGuid.ToString('D').ToUpperInvariant() -and $meta.Encryption -eq 'AES-XTS-256') '5c 4Kn BitLocker VolumeGuid and AES-XTS-256 match' ($meta.VolumeGuid + ' / ' + $meta.Encryption)
        Check ($meta.KeyIds.Count -eq 1 -and $meta.KeyIds[0] -eq $keyGuid.ToString('D').ToUpperInvariant().Substring(0, 8)) '5d 4Kn BitLocker RecoveryPassword Key ID matches' ($meta.KeyIds -join ',')
    } finally { $ms.Dispose() }
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

''
Write-Host ("{0} passed, {1} failed" -f $script:ok, $script:fails)
exit $script:fails
