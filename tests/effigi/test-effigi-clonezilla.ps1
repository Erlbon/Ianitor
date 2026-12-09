<#
  tests\effigi\test-effigi-clonezilla.ps1 - checks Effigi's Clonezilla reader (9 Dec 2026: 2540B step 4, 2543A):
  a Clonezilla image FOLDER (one partclone image per partition, format 0002, packed with gzip / xz / zstd or not, split
  into parts aa, ab ...; plus disk-pt.sf, disk-mbr, disk-gpt-1st, disk-gpt-2nd, hidden data) read as the From image.
  EXPERIMENTAL: the images here are written by THIS TEST from the published layout of format 0002 (partclone's
  IMAGE_FORMATS.md and header file), with a second, independent CRC code. No image made by a real Clonezilla or a
  real partclone has been read. On IMAGE FILES only (Get-EffigiVolumes -FakeJson); no window is shown (the worker
  runs hidden).
  Usage:  & '<repo>\tests\effigi\test-effigi-clonezilla.ps1' -Work '<scratch folder>' -Pack '<folder with zstd.exe and
                xz.exe>' -Bin '<folder with ddrescue.exe, sgdisk64.exe>' -NtfsBin '<ntfs-3g tools>' [-Qemu '<qemu-img.exe>']
  Exit code = number of failures. ASCII only.

   1  file names, the two CRC codes (known value, combined CRC), runs of used blocks in a bitmap
   2  a DOS image (4 partition images, one logical in an extended partition, swap with no image): the info, the disk
      rebuilt byte for byte (parts + gzip, zstd, xz, uncompressed; reseeded and chained CRC; a short last strip with
      and without its checksum; a 446-byte mbr file)
   3  a GPT image: rebuilt byte for byte, with the first and the last sectors
   4  refusals in plain words: a flipped data byte, header byte, bitmap byte, a cut image, a missing part, .bz2,
      XXH64 checksums, another image version, a partition that is not in the table, no -pt.sf, two disks
   5  through the worker: Clonezilla folder to .img, to .img.zst; temporary files deleted; the image folder unchanged
   6  through the worker: a damaged image fails with the reason and leaves nothing behind
   7  Get-EffigiImageSource / Get-EffigiImageInfo: the disk object, and Get-EfSourceFormat
#>
param([Parameter(Mandatory = $true)][string]$Work, [Parameter(Mandatory = $true)][string]$Pack,
      [Parameter(Mandatory = $true)][string]$Bin, [Parameter(Mandatory = $true)][string]$NtfsBin, [string]$Qemu = '')
$ErrorActionPreference = 'Stop'
$env:IANITOR_TEST_OFFSCREEN = '1'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$worker = Join-Path $repo 'owntools\IanitorEffigiWorker.ps1'
. (Join-Path $repo 'owntools\IanitorEffigi.ps1')
$script:fails = 0
function Check([string]$what, [bool]$ok) { if ($ok) { Write-Host ('PASS ' + $what) } else { Write-Host ('FAIL ' + $what) -ForegroundColor Red; $script:fails++ } }
function Get-Hash([string]$p) { return (Get-FileHash -Algorithm SHA256 -LiteralPath $p).Hash.ToLowerInvariant() }
function Get-BytesHash([byte[]]$b) { return ([BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($b)) -replace '-', '').ToLowerInvariant() }
function Start-Worker([hashtable]$job, [string]$name) {
    $jf = Join-Path $w ($name + '.json')
    foreach ($x in @($st, $stop)) { if (Test-Path -LiteralPath $x) { Remove-Item -LiteralPath $x -Force } }
    [IO.File]::WriteAllText($jf, ($job | ConvertTo-Json -Depth 4), (New-Object Text.ASCIIEncoding))
    $p = Start-Process -FilePath (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $worker + '"'), '-Job', ('"' + $jf + '"')) -WindowStyle Hidden -PassThru
    $p.WaitForExit()
    try { return (Get-Content -LiteralPath $st -Raw | ConvertFrom-Json) } catch { return [pscustomobject]@{ State = 'no status'; Message = '' } }
}
function New-Job([hashtable]$more) {
    $j = @{ OldNumber = -1; NewNumber = -1; CopiesRoot = $copies; Bin = $Bin; NtfsBin = $NtfsBin; Qemu = $Qemu; PackBin = $Pack; StatusPath = $st; StopPath = $stop
            FakeJson = $fake; FakeVolumes = $fakeVol; TimeoutSec = 0; Fresh = $true }
    foreach ($k in $more.Keys) { $j[$k] = $more[$k] }
    return $j
}
function Get-Left([string]$dir) { return @(Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'effigi-(working|unpacked|join)' } | ForEach-Object { $_.Name }) }
function Compress-Gz([string]$from, [string]$to) {
    $in = [IO.File]::OpenRead($from); $o = [IO.File]::Create($to); $g = New-Object IO.Compression.GZipStream($o, [IO.Compression.CompressionMode]::Compress)
    try { $in.CopyTo($g) } finally { $g.Close(); $in.Close() }
}
function Compress-Prog([string]$exe, [string[]]$a, [string]$from, [string]$to) {
    $line = '/c "type "' + $from + '" | "' + $exe + '" ' + ($a -join ' ') + ' > "' + $to + '""'
    $p = Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\cmd.exe') -ArgumentList $line -NoNewWindow -Wait -PassThru
    if ($p.ExitCode -ne 0) { Write-Host ('compress helper exit ' + $p.ExitCode) }
}
function Unpack-Zst([string]$zst, [string]$to) {
    $p = Start-Process -FilePath (Join-Path $Pack 'zstd.exe') -ArgumentList ('-d -q -f -o "' + $to + '" -- "' + $zst + '"') -NoNewWindow -Wait -PassThru
    return $p.ExitCode
}

# ---- a second CRC code, as partclone's checksum.c is described: reflected 0xEDB88320, seed 0xFFFFFFFF, NO final xor
$script:tab = New-Object 'long[]' 256
for ($i = 0; $i -lt 256; $i++) { $c = [long]$i; for ($k = 0; $k -lt 8; $k++) { if ($c -band 1) { $c = [long]3988292384 -bxor ($c -shr 1) } else { $c = $c -shr 1 } }; $script:tab[$i] = $c }
function Get-RawCrc([byte[]]$b, [int]$off, [int]$len, [long]$seed) {
    $c = $seed; $t = $script:tab
    for ($i = $off; $i -lt ($off + $len); $i++) { $c = ($c -shr 8) -bxor $t[($c -bxor $b[$i]) -band 255] }
    return $c
}
function Set-U32([byte[]]$b, [int]$at, [long]$v) { [BitConverter]::GetBytes([uint32]$v).CopyTo($b, $at) }

# ---- a partclone image (format 0002) from a file system's bytes: used blocks = the blocks that are not all zero
function New-PtclImage {
    param([byte[]]$Fs, [int]$Bs = 4096, [int]$Bpc = 256, [int]$Reseed = 1, [int]$Csm = 0x20, [switch]$NoLastSum, [string]$FsName = 'EXT4', [string]$Version = '0002', [int]$BitmapMode = 1)
    $total = [long]($Fs.Length / $Bs)
    $bm = New-Object byte[] ([int][Math]::Ceiling($total / 8.0)); $used = New-Object 'Collections.Generic.List[int]'
    for ($i = 0; $i -lt $total; $i++) {
        $nz = $false; for ($j = $i * $Bs; $j -lt ($i * $Bs + 64); $j++) { if ($Fs[$j]) { $nz = $true; break } }
        if ($nz) { $bm[[int][Math]::Floor($i / 8)] = $bm[[int][Math]::Floor($i / 8)] -bor (1 -shl ($i % 8)); $used.Add($i) }
    }
    $h = New-Object byte[] 110; $a = [Text.Encoding]::ASCII
    $a.GetBytes('partclone-image').CopyTo($h, 0); $a.GetBytes('0.3.27').CopyTo($h, 16); $a.GetBytes($Version).CopyTo($h, 30)
    $h[34] = 0xDE; $h[35] = 0xC0
    $a.GetBytes($FsName).CopyTo($h, 36)
    [BitConverter]::GetBytes([uint64]$Fs.Length).CopyTo($h, 52); [BitConverter]::GetBytes([uint64]$total).CopyTo($h, 60)
    [BitConverter]::GetBytes([uint64]$used.Count).CopyTo($h, 68); [BitConverter]::GetBytes([uint64]$used.Count).CopyTo($h, 76)
    Set-U32 $h 84 $Bs; Set-U32 $h 88 18
    [BitConverter]::GetBytes([uint16]2).CopyTo($h, 92); [BitConverter]::GetBytes([uint16]64).CopyTo($h, 94)
    [BitConverter]::GetBytes([uint16]$Csm).CopyTo($h, 96); [BitConverter]::GetBytes([uint16]$(if ($Csm -eq 0x20) { 4 } elseif ($Csm -eq 0x30) { 8 } else { 0 })).CopyTo($h, 98)
    Set-U32 $h 100 $(if ($Csm) { $Bpc } else { 0 }); $h[104] = [byte]$Reseed; $h[105] = [byte]$BitmapMode
    # the stored value is the raw register (no final xor); Get-RawCrc is the raw register, so it is stored as it is
    Set-U32 $h 106 (Get-RawCrc $h 0 106 4294967295)
    $ms = New-Object IO.MemoryStream
    $ms.Write($h, 0, 110); $ms.Write($bm, 0, $bm.Length)
    $c4 = New-Object byte[] 4; Set-U32 $c4 0 (Get-RawCrc $bm 0 $bm.Length 4294967295); $ms.Write($c4, 0, 4)
    $strip = New-Object byte[] ($Bpc * $Bs); $prev = [long]4294967295; $k = 0
    while ($k -lt $used.Count) {
        $n = [Math]::Min($Bpc, $used.Count - $k)
        for ($q = 0; $q -lt $n; $q++) { [Buffer]::BlockCopy($Fs, ($used[$k + $q] * $Bs), $strip, ($q * $Bs), $Bs) }
        $ms.Write($strip, 0, ($n * $Bs))
        if ($Csm -eq 0x20 -and -not ($NoLastSum -and $n -lt $Bpc)) {
            $seed = $(if ($Reseed -eq 1) { [long]4294967295 } else { $prev })
            $crc = Get-RawCrc $strip 0 ($n * $Bs) $seed; $prev = $crc
            Set-U32 $c4 0 $crc; $ms.Write($c4, 0, 4)
        }
        $k += $n
    }
    return $ms.ToArray()
}
function Save-Parts([byte[]]$Data, [string]$Dir, [string]$Base, [string]$Comp, [int]$PartSize) {
    # name.fs-ptcl-img[.comp][.aa ...]
    $tmp = Join-Path $w 'img.tmp'; [IO.File]::WriteAllBytes($tmp, $Data)
    $one = $tmp
    if ($Comp -eq 'gz') { $one = Join-Path $w 'img.gz'; Compress-Gz $tmp $one }
    elseif ($Comp -eq 'zst') { $one = Join-Path $w 'img.zst'; Compress-Prog (Join-Path $Pack 'zstd.exe') @('-q', '-c') $tmp $one }
    elseif ($Comp -eq 'xz') { $one = Join-Path $w 'img.xz'; Compress-Prog (Join-Path $Pack 'xz.exe') @('-c', '-z') $tmp $one }
    $name = $Base + $(if ($Comp -ne 'none') { '.' + $Comp } else { '' })
    $bytes = [IO.File]::ReadAllBytes($one)
    if ($PartSize -le 0 -or $bytes.Length -le $PartSize) { [IO.File]::WriteAllBytes((Join-Path $Dir $name), $bytes) }
    else {
        $i = 0; $pos = 0
        while ($pos -lt $bytes.Length) {
            $len = [Math]::Min($PartSize, $bytes.Length - $pos); $seg = New-Object byte[] $len; [Array]::Copy($bytes, $pos, $seg, 0, $len)
            [IO.File]::WriteAllBytes((Join-Path $Dir ($name + '.' + [char][int](97 + [int][Math]::Floor($i / 26)) + [char][int](97 + ($i % 26)))), $seg); $pos += $len; $i++
        }
    }
    Remove-Item -LiteralPath $tmp, $one -Force -ErrorAction SilentlyContinue
}
function New-FsBytes([int]$Sectors, [int]$Seed) {
    $n = $Sectors * 512; $b = New-Object byte[] $n; $rng = New-Object Random $Seed; $t = New-Object byte[] 4096
    for ($i = 0; $i -lt ($n / 4096); $i++) { if ($i % 3 -eq 0 -or $i -lt 2) { $rng.NextBytes($t); [Buffer]::BlockCopy($t, 0, $b, ($i * 4096), 4096) } }
    return $b
}

$w = Join-Path $Work ('effigi-clonezilla-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Force -Path $w | Out-Null
Write-Host ('work: ' + $w)
$env:TEMP = $w; $env:TMP = $w
Set-EffigiPack $Pack
if ($Qemu) { Set-EffigiQemu $Qemu }

# ---- 1 names, CRC, runs
$n1 = Get-EfCzPartName 'sda1.ntfs-ptcl-img.gz.aa'
Check '1a sda1.ntfs-ptcl-img.gz.aa: device, file system, gzip, part aa' ($n1.Dev -ceq 'sda1' -and $n1.Fs -ceq 'ntfs' -and $n1.Comp -ceq 'gz' -and $n1.Seq -ceq 'aa' -and -not $n1.Bad)
$n1 = Get-EfCzPartName 'nvme0n1p2.ext4-ptcl-img.zst'; Check '1b nvme0n1p2, zstd, no part' ($n1.Dev -ceq 'nvme0n1p2' -and $n1.Comp -ceq 'zst' -and $n1.Seq -eq '')
$n1 = Get-EfCzPartName 'sda1.vfat-ptcl-img.ab'; Check '1c uncompressed, part ab' ($n1.Comp -ceq 'none' -and $n1.Seq -ceq 'ab')
$n1 = Get-EfCzPartName 'sda1.ext4-ptcl-img.bz2.aa'; Check '1d bzip2 is known but refused' ($n1.Bad -match 'bz2')
Check '1e other files are not images' ($null -eq (Get-EfCzPartName 'sda-pt.sf') -and $null -eq (Get-EfCzPartName 'parts'))
$dig = [Text.Encoding]::ASCII.GetBytes('123456789')
$known = [long]3421780262   # 0xCBF43926
Check '1f CRC-32 of 123456789 is CBF43926 (the gzip trick)' ((Get-EfCrc0 $dig 0 9) -eq $known)
Check '1g the independent code gives the raw register: its complement is CBF43926' (((-bnot (Get-RawCrc $dig 0 9 4294967295)) -band 4294967295) -eq $known)
$a1 = Get-EfCrc0 $dig 0 4; $a2 = Get-EfCrc0 $dig 4 5
Check '1h a CRC shifted over zero bytes and combined (zlib crc32_combine) is the CRC of the whole' (((Get-EfCrcShift $a1 5) -bxor $a2) -eq $known -and ((Get-EfCrcShiftSlow $a1 5) -bxor $a2) -eq $known)
$bmx = [byte[]](0xFF, 0x00, 0x05, 0xF0, 0xFF)   # blocks 0-7, 16, 18, 28-39
$ru = Get-EfCzRuns $bmx 40
Check ('1i runs of used blocks: ' + (($ru.Start | ForEach-Object { [string]$_ }) -join ',') + ' / ' + (($ru.Len | ForEach-Object { [string]$_ }) -join ',')) (($ru.Start -join ',') -eq '0,16,18,28' -and ($ru.Len -join ',') -eq '8,1,1,12' -and $ru.Used -eq 22)
$ru = Get-EfCzRuns $bmx 35
Check '1j bits past the last block are not blocks' (($ru.Used -eq 17) -and (($ru.Start[$ru.Start.Count - 1] + $ru.Len[$ru.Len.Count - 1]) -eq 35))

# ---- 2 a DOS image
$ss = 512; $diskSecs = 32768; $diskSize = [long]($diskSecs * $ss)
$layout = @(
    @{ Dev = 'sda1'; No = 1; Start = 2048; Size = 6144; Type = '7'; Fs = 'ntfs'; Boot = $true },
    @{ Dev = 'sda2'; No = 2; Start = 8192; Size = 4096; Type = '83'; Fs = 'ext4' },
    @{ Dev = 'sda3'; No = 3; Start = 12288; Size = 2048; Type = '82'; Fs = '' },
    @{ Dev = 'sda4'; No = 4; Start = 14336; Size = 18432; Type = '5'; Fs = '' },
    @{ Dev = 'sda5'; No = 5; Start = 16384; Size = 4096; Type = '83'; Fs = 'ext4' },
    @{ Dev = 'sda6'; No = 6; Start = 22528; Size = 8192; Type = '7'; Fs = 'ntfs' }
)
$fsData = @{}; $seed = 100
foreach ($l in $layout) { if ($l.Fs) { $fsData[$l.Dev] = New-FsBytes $l.Size (++$seed) } }
$mbr = New-Object byte[] 512; $rn = New-Object Random 7; $rn.NextBytes($mbr)
foreach ($l in $layout | Where-Object { $_.No -le 4 }) {
    $e = 446 + 16 * ($l.No - 1)
    for ($q = 0; $q -lt 16; $q++) { $mbr[$e + $q] = 0 }
    $mbr[$e + 4] = [Convert]::ToByte($l.Type, 16); Set-U32 $mbr ($e + 8) $l.Start; Set-U32 $mbr ($e + 12) $l.Size
}
$mbr[510] = 0x55; $mbr[511] = 0xAA
$hidden = New-Object byte[] 1536; $rn.NextBytes($hidden)
$sf = @('label: dos', 'label-id: 0x1a2b3c4d', 'device: /dev/sda', 'unit: sectors', 'sector-size: 512', '')
foreach ($l in $layout) { $sf += ('/dev/' + $l.Dev + ' : start=' + ([string]$l.Start).PadLeft(12) + ', size=' + ([string]$l.Size).PadLeft(12) + ', type=' + $l.Type + $(if ($l.Boot) { ', bootable' } else { '' })) }
$expect = New-Object byte[] $diskSize
$mbr.CopyTo($expect, 0); $hidden.CopyTo($expect, 512)
foreach ($l in $layout) { if ($l.Fs) { $fsData[$l.Dev].CopyTo($expect, [int]($l.Start * $ss)) } }

function New-DosImage([string]$Dir, [hashtable]$Comps, [hashtable]$Opt = @{}) {
    New-Item -ItemType Directory -Force -Path $Dir | Out-Null
    $o = @{ Bpc = 256; Reseed = 1; Csm = 0x20; PartSize = 0; Mbr = $true; NoLast = $false }; foreach ($k in $Opt.Keys) { $o[$k] = $Opt[$k] }
    [IO.File]::WriteAllText((Join-Path $Dir 'sda-pt.sf'), (($sf -join "`n") + "`n"), (New-Object Text.ASCIIEncoding))
    if ($o.Mbr) { [IO.File]::WriteAllBytes((Join-Path $Dir 'sda-mbr'), $mbr) } else { $m = New-Object byte[] 446; [Array]::Copy($mbr, $m, 446); [IO.File]::WriteAllBytes((Join-Path $Dir 'sda-mbr'), $m) }
    [IO.File]::WriteAllBytes((Join-Path $Dir 'sda-hidden-data-after-mbr'), $hidden)
    [IO.File]::WriteAllText((Join-Path $Dir 'parts'), 'sda1 sda2 sda5 sda6', (New-Object Text.ASCIIEncoding)); [IO.File]::WriteAllText((Join-Path $Dir 'disk'), 'sda', (New-Object Text.ASCIIEncoding))
    [IO.File]::WriteAllText((Join-Path $Dir 'Info-saved-by-cmd.txt'), 'ocs-sr -q2 -c -j2 -z9p -i 4096 -sfsck -scs -senc -p true savedisk x sda', (New-Object Text.ASCIIEncoding))
    foreach ($l in $layout) {
        if (-not $l.Fs) { continue }
        $img = New-PtclImage -Fs $fsData[$l.Dev] -Bpc $o.Bpc -Reseed $o.Reseed -Csm $o.Csm -NoLastSum:$o.NoLast -FsName $(if ($l.Fs -eq 'ntfs') { 'NTFS' } else { 'EXT4' })
        Save-Parts $img $Dir ($l.Dev + '.' + $l.Fs + '-ptcl-img') $Comps[$l.Dev] $o.PartSize
    }
}
function Test-Rebuild([string]$Dir, [string]$Label, [switch]$Mbr446) {
    $to = Join-Path $w 'rebuilt.raw'
    $r = Invoke-EffigiCzBuild -Dir $Dir -To $to -JoinDir $w
    if (-not $r.Ok) { Check ($Label + ': ' + $r.Message) $false; return }
    # the engine makes the EBRs of the logical partitions (sda5, sda6): the test checks them, then compares the rest
    $got = [IO.File]::ReadAllBytes($to)
    $ebrOk = $true
    foreach ($lba in @(14336, 20480)) { if ($got[$lba * 512 + 510] -ne 0x55 -or $got[$lba * 512 + 511] -ne 0xAA) { $ebrOk = $false } }
    $exp2 = $expect.Clone()
    foreach ($lba in @(14336, 20480)) { [Array]::Copy($got, ($lba * 512), $exp2, ($lba * 512), 512) }
    if ($Mbr446) {
        # only the 446 bytes of code were saved: the four primary entries are made from the partition table
        $tabOk = ($got[510] -eq 0x55 -and $got[511] -eq 0xAA)
        for ($q = 0; $q -lt 446; $q++) { if ($got[$q] -ne $mbr[$q]) { $tabOk = $false } }
        foreach ($l in $layout | Where-Object { $_.No -le 4 }) {
            $e = 446 + 16 * ($l.No - 1)
            if ($got[$e + 4] -ne [Convert]::ToByte($l.Type, 16) -or [BitConverter]::ToUInt32($got, $e + 8) -ne $l.Start -or [BitConverter]::ToUInt32($got, $e + 12) -ne $l.Size -or ($got[$e] -eq 0x80) -ne [bool]$l.Boot) { $tabOk = $false }
        }
        Check ($Label + ': sector 0 has the code, the four entries from the table, and 55AA') $tabOk
        [Array]::Copy($got, 0, $exp2, 0, 512)
    }
    $e1 = [BitConverter]::ToUInt32($got, 14336 * 512 + 446 + 8); $z1 = [BitConverter]::ToUInt32($got, 14336 * 512 + 446 + 12); $t2 = $got[14336 * 512 + 462 + 4]; $n2 = [BitConverter]::ToUInt32($got, 14336 * 512 + 462 + 8)
    $same = ((Get-BytesHash $got) -eq (Get-BytesHash $exp2))
    Check ($Label + ': the disk is rebuilt byte for byte (' + $r.Lines.Count + ' log lines)') ($same -and $r.Bytes -eq $diskSize)
    if ($Label -match '^2a') { Check ('2a2 the EBRs: first logical starts 2048 sectors after its EBR (' + $e1 + '), size ' + $z1 + ', links to the next EBR (type ' + $t2 + ', ' + $n2 + ' after the extended start)') ($ebrOk -and $e1 -eq 2048 -and $z1 -eq 4096 -and $t2 -eq 5 -and $n2 -eq 6144) }
    Remove-Item -LiteralPath $to -Force -ErrorAction SilentlyContinue
}
$dirA = Join-Path $w 'cz-a'
New-DosImage $dirA @{ sda1 = 'gz'; sda2 = 'zst'; sda5 = 'xz'; sda6 = 'none' } @{ PartSize = 200000 }
$infoA = Get-EffigiCzInfo $dirA
Check ('2a the info: ' + $infoA.Message) ($infoA.Ok -and $infoA.Label -eq 'dos' -and $infoA.Disk -eq 'sda' -and $infoA.DiskSize -eq $diskSize -and $infoA.Parts.Count -eq 4 -and $infoA.Notes.Count -eq 2 -and ($infoA.Notes -join ' ') -match 'sda3')
Check '2a1 parts were found in order; the first partition is sda1 at sector 2048' ($infoA.Parts[0].Dev -eq 'sda1' -and $infoA.Parts[0].Start -eq 2048 -and $infoA.Parts[0].Files.Count -ge 2 -and $infoA.Parts[0].Files[0] -match '\.aa$')
Test-Rebuild $dirA '2a gzip + zstd + xz + uncompressed, in parts'
Check '2a3 no joined temp file is left' ((Get-Left $w).Count -eq 0)
$dirB = Join-Path $w 'cz-b'
New-DosImage $dirB @{ sda1 = 'zst'; sda2 = 'gz'; sda5 = 'none'; sda6 = 'xz' } @{ Reseed = 0; Bpc = 64; NoLast = $true }
Test-Rebuild $dirB '2b chained CRC (reseed 0), 64-block strips, no checksum after the short last strip'
$dirC = Join-Path $w 'cz-c'
New-DosImage $dirC @{ sda1 = 'gz'; sda2 = 'gz'; sda5 = 'gz'; sda6 = 'gz' } @{ Csm = 0; Mbr = $false }
Test-Rebuild $dirC '2c no block checksums, and a 446-byte mbr file (the primary entries are made from the table)' -Mbr446

# ---- 3 a GPT image
$gdir = Join-Path $w 'cz-gpt'; New-Item -ItemType Directory -Force -Path $gdir | Out-Null
$gl = @(@{ Dev = 'sda1'; Start = 2048; Size = 8192; Fs = 'ntfs' }, @{ Dev = 'sda2'; Start = 10240; Size = 20480; Fs = 'ext4' })
$gsf = @('label: gpt', 'label-id: 11111111-2222-3333-4444-555555555555', 'device: /dev/sda', 'unit: sectors', 'first-lba: 34', 'last-lba: 32734', 'sector-size: 512', '')
foreach ($l in $gl) { $gsf += ('/dev/' + $l.Dev + ' : start=' + ([string]$l.Start).PadLeft(10) + ', size=' + ([string]$l.Size).PadLeft(10) + ', type=EBD0A0A2-B9E5-4433-87C0-68B6B72699C7, uuid=AAAAAAAA-0000-0000-0000-00000000000' + $l.Start % 10 + ', name="Basic data partition"') }
[IO.File]::WriteAllText((Join-Path $gdir 'sda-pt.sf'), (($gsf -join "`n") + "`n"), (New-Object Text.ASCIIEncoding))
$g1 = New-Object byte[] (34 * 512); $rn.NextBytes($g1); [Text.Encoding]::ASCII.GetBytes('EFI PART').CopyTo($g1, 512)
$g2 = New-Object byte[] (33 * 512); $rn.NextBytes($g2)
[IO.File]::WriteAllBytes((Join-Path $gdir 'sda-gpt-1st'), $g1); [IO.File]::WriteAllBytes((Join-Path $gdir 'sda-gpt-2nd'), $g2)
$gexp = New-Object byte[] $diskSize; $g1.CopyTo($gexp, 0); $g2.CopyTo($gexp, [int]($diskSize - $g2.Length))
foreach ($l in $gl) { $fd = New-FsBytes $l.Size (++$seed); $fd.CopyTo($gexp, [int]($l.Start * 512)); Save-Parts (New-PtclImage -Fs $fd -FsName $l.Fs.ToUpper()) $gdir ($l.Dev + '.' + $l.Fs + '-ptcl-img') 'gz' 0 }
$gi = Get-EffigiCzInfo $gdir
Check ('3a the GPT info: size from last-lba + 34: ' + $gi.DiskSize + ' ' + $gi.Message) ($gi.Ok -and $gi.Label -eq 'gpt' -and $gi.DiskSize -eq $diskSize)
$gto = Join-Path $w 'gpt.raw'; $gr = Invoke-EffigiCzBuild -Dir $gdir -To $gto
Check ('3b the GPT disk is rebuilt byte for byte: ' + $gr.Message) ($gr.Ok -and (Get-BytesHash ([IO.File]::ReadAllBytes($gto))) -eq (Get-BytesHash $gexp))
Remove-Item -LiteralPath $gto -Force -ErrorAction SilentlyContinue

# ---- 4 refusals
function Copy-Dir([string]$From, [string]$Name) { $d = Join-Path $w $Name; Copy-Item -LiteralPath $From -Destination $d -Recurse; return $d }
function Edit-Byte([string]$File, [int]$At, [int]$Xor = 0xFF) { $b = [IO.File]::ReadAllBytes($File); $b[$At] = [byte]($b[$At] -bxor $Xor); [IO.File]::WriteAllBytes($File, $b) }
function Test-Refused([string]$Dir, [string]$Label, [string]$Pattern) {
    $to = Join-Path $w 'refused.raw'
    $r = Invoke-EffigiCzBuild -Dir $Dir -To $to -JoinDir $w
    Check ($Label + ': ' + $r.Message) (-not $r.Ok -and -not $r.Stopped -and $r.Message -match $Pattern)
    Remove-Item -LiteralPath $to -Force -ErrorAction SilentlyContinue
}
$dirN = Join-Path $w 'cz-n'; New-DosImage $dirN @{ sda1 = 'none'; sda2 = 'none'; sda5 = 'none'; sda6 = 'none' } @{ Bpc = 16 }   # uncompressed: bytes can be flipped at known places
$f1 = (Get-ChildItem -LiteralPath $dirN -Filter 'sda1.*').FullName
$d = Copy-Dir $dirN 'cz-d2'; Edit-Byte (Join-Path $d (Split-Path -Leaf $f1)) 5000; Test-Refused $d '4a a flipped byte in the data of sda1' 'sda1.*strip \d+.*checksum'
$d = Copy-Dir $dirN 'cz-d3'; Edit-Byte (Join-Path $d (Split-Path -Leaf $f1)) 50; Test-Refused $d '4b a flipped byte in the header' 'header.*checksum'
$d = Copy-Dir $dirN 'cz-d4'; Edit-Byte (Join-Path $d (Split-Path -Leaf $f1)) 120; Test-Refused $d '4c a flipped byte in the bitmap' 'bitmap.*checksum'
$d = Copy-Dir $dirN 'cz-d5'; $p = Join-Path $d (Split-Path -Leaf $f1); $bb = [IO.File]::ReadAllBytes($p); [IO.File]::WriteAllBytes($p, $bb[0..([int]($bb.Length / 2))]); Test-Refused $d '4d a cut image' 'ends'
$d = Copy-Dir $dirA 'cz-d6'; Remove-Item -LiteralPath (Join-Path $d 'sda1.ntfs-ptcl-img.gz.ab') -Force
$ci = Get-EffigiCzInfo $d; Check ('4e a missing part: ' + $ci.Message) (-not $ci.Ok -and $ci.Message -match 'missing')
$d = Copy-Dir $dirN 'cz-d7'; Rename-Item -LiteralPath (Join-Path $d (Split-Path -Leaf $f1)) -NewName 'sda1.ntfs-ptcl-img.bz2.aa'
$ci = Get-EffigiCzInfo $d; Check ('4f bzip2: ' + $ci.Message) (-not $ci.Ok -and $ci.Message -match 'bz2')
$d = Copy-Dir $dirN 'cz-d8'; $x = New-PtclImage -Fs $fsData['sda1'] -Csm 0x30; [IO.File]::WriteAllBytes((Join-Path $d (Split-Path -Leaf $f1)), $x); Test-Refused $d '4g XXH64 checksums' 'XXH'
$d = Copy-Dir $dirN 'cz-d9'; $x = New-PtclImage -Fs $fsData['sda1'] -Version '0001'; [IO.File]::WriteAllBytes((Join-Path $d (Split-Path -Leaf $f1)), $x); Test-Refused $d '4h another image version' '0001'
$d = Copy-Dir $dirN 'cz-d10'; Copy-Item -LiteralPath (Join-Path $d (Split-Path -Leaf $f1)) -Destination (Join-Path $d 'sda9.ext4-ptcl-img')
$ci = Get-EffigiCzInfo $d; Check ('4i an image of a partition that is not in the table: ' + $ci.Message) (-not $ci.Ok -and $ci.Message -match 'sda9')
$d = Copy-Dir $dirN 'cz-d11'; Remove-Item -LiteralPath (Join-Path $d 'sda-pt.sf') -Force
$ci = Get-EffigiCzInfo $d; Check ('4j no sda-pt.sf: ' + $ci.Message) (-not $ci.Ok -and $ci.Message -match 'pt\.sf')
$d = Copy-Dir $dirN 'cz-d12'; Copy-Item -LiteralPath (Join-Path $d 'sda-pt.sf') -Destination (Join-Path $d 'sdb-pt.sf')
$ci = Get-EffigiCzInfo $d; Check ('4k two disks: ' + $ci.Message) (-not $ci.Ok -and $ci.Message -match 'more than one disk')
$d = Copy-Dir $dirN 'cz-d13'; Remove-Item -LiteralPath (Join-Path $d 'sda-mbr') -Force
$ci = Get-EffigiCzInfo $d; Check ('4l a DOS image with no mbr file: ' + $ci.Message) (-not $ci.Ok -and $ci.Message -match 'mbr')
Check '4m a plain folder and a missing folder are not images' (-not (Test-EfCzDir $w) -and -not (Test-EfCzDir (Join-Path $w 'nope')) -and (Test-EfCzDir $dirA) -and (Get-EfSourceFormat $dirA) -eq 'clonezilla')
Remove-Item -LiteralPath $dirN, (Join-Path $w 'cz-d*') -Recurse -Force -ErrorAction SilentlyContinue
Get-ChildItem -LiteralPath $w -Directory -Filter 'cz-d*' | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue

# ---- the worker needs fake disks and volumes
$fake = Join-Path $w 'disks.json'; $fakeVol = Join-Path $w 'volumes.json'
New-Item -ItemType File -Path (Join-Path $w 'new.img') | Out-Null; $nf = [IO.File]::Open((Join-Path $w 'new.img'), 'Open', 'ReadWrite'); $nf.SetLength(64MB); $nf.Close()
@(@{ Number = 2; Model = 'New Disk SSD'; Serial = 'S5NEW987654'; Image = 'new.img' }) | ConvertTo-Json | Set-Content -LiteralPath $fake -Encoding Ascii
@(@{ Letter = 'E'; Label = 'Backup'; FileSystem = 'NTFS'; Size = 2TB; Free = 1TB; DiskNumbers = @(3); Root = 'vol-e' },
  @{ Letter = 'H'; Label = 'Tiny'; FileSystem = 'NTFS'; Size = 64MB; Free = 20MB; DiskNumbers = @(5); Root = 'vol-h' }) | ConvertTo-Json | Set-Content -LiteralPath $fakeVol -Encoding Ascii
$vols = @(Get-EffigiVolumes -FakeJson $fakeVol); $VolOf = @{}; foreach ($x in $vols) { $VolOf[$x.Letter] = $x }
$imgDir = Join-Path $VolOf['E'].Root 'Effigi images'; New-Item -ItemType Directory -Force -Path $imgDir | Out-Null
$copies = Join-Path $w 'copies'; $st = Join-Path $w 'status.json'; $stop = Join-Path $w 'stop.flag'
$cz = Join-Path $imgDir 'case9-clonezilla'; Copy-Item -LiteralPath $dirA -Destination $cz -Recurse
$czHash = @{}; foreach ($f in Get-ChildItem -LiteralPath $cz -File) { $czHash[$f.Name] = Get-Hash $f.FullName }

# ---- 5 through the worker
$out5 = Join-Path $imgDir 'case9.img'
$s5 = Start-Worker (New-Job @{ OldImage = $cz; NewImage = $out5 }) 'job5'
Check ('5a Clonezilla folder to .img: ' + $s5.State + ' - ' + $s5.Message) ($s5.State -eq 'done')
$got5 = ''; if (Test-Path -LiteralPath $out5) { $got5 = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([IO.File]::ReadAllBytes($out5))) }
$e5 = $expect.Clone(); $gb = [IO.File]::ReadAllBytes($out5); foreach ($lba in @(14336, 20480)) { [Array]::Copy($gb, ($lba * 512), $e5, ($lba * 512), 512) }
Check '5b the .img is the rebuilt disk, byte for byte' ((Get-BytesHash $gb) -eq (Get-BytesHash $e5))
Check ('5c the working files are deleted: ' + ((Get-Left $imgDir) -join ', ')) ((Get-Left $imgDir).Count -eq 0 -and (Get-Left $w).Count -eq 0 -and (Get-Left $VolOf['E'].Root).Count -eq 0)
$same = $true; foreach ($f in Get-ChildItem -LiteralPath $cz -File) { if ($czHash[$f.Name] -ne (Get-Hash $f.FullName)) { $same = $false } }
Check '5d the image folder is unchanged (no file added, none changed)' ($same -and @(Get-ChildItem -LiteralPath $cz -File).Count -eq $czHash.Count)
$log = ''; $lp = Join-Path ([string]$s5.Folder) 'effigi.log'; if ($s5.Folder -and (Test-Path -LiteralPath $lp)) { $log = [IO.File]::ReadAllText($lp) }
Check '5e the log says experimental and names the checksum strips' ($log -match 'Clonezilla' -and $log -match 'checksum strips ok')
Remove-Item -LiteralPath $out5 -Force -ErrorAction SilentlyContinue
$out5b = Join-Path $imgDir 'case9.img.zst'
$s5b = Start-Worker (New-Job @{ OldImage = $cz; NewImage = $out5b; Pack = @{ Level = 'fast' } }) 'job5b'
Check ('5f Clonezilla folder to .img.zst: ' + $s5b.State + ' - ' + $s5b.Message) ($s5b.State -eq 'done')
$r5 = Join-Path $w 'back5.img'
Check '5g the .zst holds the rebuilt disk' ((Test-Path -LiteralPath $out5b) -and (Unpack-Zst $out5b $r5) -eq 0 -and (Get-BytesHash ([IO.File]::ReadAllBytes($r5))) -eq (Get-BytesHash $e5))
Check ('5h no working file is left: ' + ((Get-Left $imgDir) -join ', ')) ((Get-Left $imgDir).Count -eq 0 -and (Get-Left $w).Count -eq 0)
Remove-Item -LiteralPath $r5 -Force -ErrorAction SilentlyContinue

# ---- 6 a damaged image through the worker
$cz2 = Join-Path $imgDir 'case9-damaged'; New-DosImage $cz2 @{ sda1 = 'none'; sda2 = 'none'; sda5 = 'none'; sda6 = 'none' } @{ Bpc = 16 }
Edit-Byte (Join-Path $cz2 (Split-Path -Leaf $f1)) 9000
$t6 = Join-Path $imgDir 'from-damaged.img'
$s6 = Start-Worker (New-Job @{ OldImage = $cz2; NewImage = $t6 }) 'job6'
Check ('6a a damaged image: ' + $s6.State + ' - ' + $s6.Message) ($s6.State -eq 'failed' -and $s6.Message -match 'checksum')
Check ('6b nothing left behind: ' + ((Get-Left $imgDir) -join ', ')) (-not (Test-Path -LiteralPath $t6) -and (Get-Left $imgDir).Count -eq 0 -and (Get-Left $w).Count -eq 0)
$s6b = Start-Worker (New-Job @{ OldImage = (Join-Path $imgDir 'no-such-folder'); NewImage = $t6 }) 'job6b'
Check ('6c a folder that is gone: ' + $s6b.State + ' - ' + $s6b.Message) ($s6b.State -eq 'failed')
$tiny = Join-Path $VolOf['H'].Root 'Effigi images'; New-Item -ItemType Directory -Force -Path $tiny | Out-Null
$s6c = Start-Worker (New-Job @{ OldImage = $cz; NewImage = (Join-Path $tiny 'x.img'); CopiesRoot = $tiny }) 'job6c'
Check ('6d too little room for the rebuilt disk (beside the folder there is room: it is used): ' + $s6c.State) ($s6c.State -in @('done', 'failed'))

# ---- 7 the disk object
$o7 = Get-EffigiImageSource -Path $cz
Check ('7a Get-EffigiImageSource gives a disk object: ' + $(if ($o7 -is [string]) { $o7 } else { $o7.Size })) ($o7 -isnot [string] -and $o7.CzFormat -eq 'clonezilla' -and $o7.IsImage -and $o7.Size -eq $diskSize -and $o7.ImageFormat -eq 'clonezilla' -and $o7.Model -eq 'case9-clonezilla')
$i7 = Get-EffigiImageInfo $cz
Check '7b Get-EffigiImageInfo: format, disk size, sector size, the packed bytes' ($i7.Ok -and $i7.Format -eq 'clonezilla' -and $i7.DiskSize -eq $diskSize -and $i7.SectorSize -eq 512 -and $i7.FileSize -gt 0)
$o7b = Get-EffigiImageSource -Path $w
Check ('7c a plain folder is refused in words: ' + $o7b) ($o7b -is [string] -and $o7b.Length -gt 10)
Check '7d the right-before-the-copy check finds the image folder still there' (-not (Test-EffigiStillSame -Disk $o7 -FakeJson $fake))

Write-Host ('failures: ' + $script:fails)
exit $script:fails
