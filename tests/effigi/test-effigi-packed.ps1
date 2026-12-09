<#
  tests\effigi\test-effigi-packed.ps1 - checks Effigi's compressed raw images (9 Dec 2026: 2540B step 3, 2541A, 2542A):
  gzip, xz and zstd images read as the From image (known by their first bytes, unpacked into a temporary raw file
  after the room check, checked, used, deleted) and zstd written as a result (raw working file, packed, read back
  whole, checked, working file deleted). On IMAGE FILES only: the "disks" are image files (Get-EffigiDisks
  -FakeJson), the volumes are folders (Get-EffigiVolumes -FakeJson). Nothing needs elevation, and no window is shown
  (the worker runs hidden).
  Usage:  & '<repo>\tests\effigi\test-effigi-packed.ps1' -Work '<scratch folder>' -Pack '<folder with zstd.exe and
                xz.exe>' -Bin '<folder with ddrescue.exe, sgdisk64.exe>' -NtfsBin '<ntfs-3g tools>' [-Qemu '<qemu-img.exe>']
  Exit code = number of failures. ASCII only.

   1  names and first bytes: .img.gz/.xz/.zst by name; a file under any name is known by its bytes; a text file named
      .gz/.zst/.xz refused; a tar refused
   2  the size of the disk inside: stored (xz, zstd), counted (gzip, a zstd made from a pipe); not whole sectors refused
   3  as the From image: size, partition table, bytes read out of the middle
   4  each of the three to .img through the worker: byte for byte the source; the temporary files are deleted
   5  .img to .zst through the worker (three levels): the file, the report, the read-back; the source unchanged
   6  .gz to .zst, and .zst to .vhd (qemu-img, with -Qemu)
   7  damaged files (a flipped byte, a cut file): refused in plain words, nothing left behind
   8  a disk to .zst (every byte) through the worker: the working copy is deleted; the .zst holds the disk
   9  a .zst onto a disk through the worker
  10  refusals: a name already taken, .gz as a result, FAT32, too little room to unpack, no zstd.exe
  11  Stop while unpacking and Stop while packing: half files deleted, nothing left behind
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
function Get-Hash([string]$p, [string]$alg = 'SHA256') { return (Get-FileHash -Algorithm $alg -LiteralPath $p).Hash.ToLowerInvariant() }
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
function Get-Left([string]$dir) { return @(Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'effigi-(working|unpacked)' } | ForEach-Object { $_.Name }) }
function Compress-Gz([string]$from, [string]$to) {
    $in = [IO.File]::OpenRead($from); $o = [IO.File]::Create($to); $g = New-Object IO.Compression.GZipStream($o, [IO.Compression.CompressionMode]::Compress)
    try { $in.CopyTo($g) } finally { $g.Close(); $in.Close() }
}
function Compress-Prog([string]$exe, [string[]]$a, [string]$from, [string]$to) {
    # a program fed through a pipe, as dd | zstd does it: the size is then NOT stored in the file (zstd)
    # (cmd does the pipe: a redirected StandardInput writer would add a byte-order mark to the data)
    $line = '/c "type "' + $from + '" | "' + $exe + '" ' + ($a -join ' ') + ' > "' + $to + '""'
    $p = Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\cmd.exe') -ArgumentList $line -NoNewWindow -Wait -PassThru
    if ($p.ExitCode -ne 0) { Write-Host ('compress helper exit ' + $p.ExitCode) }
}
function Unpack-Zst([string]$zst, [string]$to) {
    $p = Start-Process -FilePath (Join-Path $Pack 'zstd.exe') -ArgumentList ('-d -q -f -o "' + $to + '" -- "' + $zst + '"') -NoNewWindow -Wait -PassThru
    return $p.ExitCode
}

$w = Join-Path $Work ('effigi-packed-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Force -Path $w | Out-Null
Write-Host ('work: ' + $w)
$env:TEMP = $w; $env:TMP = $w
Set-EffigiPack $Pack
if ($Qemu) { Set-EffigiQemu $Qemu }

# ---- the test disk: 24 MiB, an MBR with one partition, a third of its 64 KiB blocks random
$size = [long]24MB
$disk = Join-Path $w 'disk.img'
$rng = New-Object Random 20261209
$fs = [IO.File]::Create($disk)
try {
    $blk = New-Object byte[] 65536; $zero = New-Object byte[] 65536
    for ($i = 0; $i -lt ($size / 65536); $i++) { if ($i % 3 -eq 1) { $rng.NextBytes($blk); $fs.Write($blk, 0, 65536) } else { $fs.Write($zero, 0, 65536) } }
    $mbr = New-Object byte[] 512
    [BitConverter]::GetBytes([uint32]0x1A2B3C4D).CopyTo($mbr, 440)
    $mbr[446 + 4] = 0x83
    [BitConverter]::GetBytes([uint32]2048).CopyTo($mbr, 446 + 8)
    [BitConverter]::GetBytes([uint32](($size / 512) - 2048)).CopyTo($mbr, 446 + 12)
    $mbr[510] = 0x55; $mbr[511] = 0xAA
    $fs.Position = 0; $fs.Write($mbr, 0, 512)
} finally { $fs.Close() }
$diskSha = Get-Hash $disk
New-Item -ItemType File -Path (Join-Path $w 'new.img') | Out-Null
$nf = [IO.File]::Open((Join-Path $w 'new.img'), 'Open', 'ReadWrite'); $nf.SetLength(32MB); $nf.Close()
$fake = Join-Path $w 'disks.json'
@(
    @{ Number = 1; Model = 'Old Disk WD10'; Serial = 'WD-OLD123456'; Image = 'disk.img' },
    @{ Number = 2; Model = 'New Disk SSD'; Serial = 'S5NEW987654'; Image = 'new.img' }
) | ConvertTo-Json | Set-Content -LiteralPath $fake -Encoding Ascii
$fakeVol = Join-Path $w 'volumes.json'
@(
    @{ Letter = 'E'; Label = 'Backup'; FileSystem = 'NTFS'; Size = 2TB; Free = 1TB; DiskNumbers = @(3); Root = 'vol-e' },
    @{ Letter = 'F'; Label = 'Old stick'; FileSystem = 'FAT32'; Size = 32GB; Free = 30GB; DiskNumbers = @(4); Root = 'vol-f' },
    @{ Letter = 'H'; Label = 'Tiny'; FileSystem = 'NTFS'; Size = 64MB; Free = 20MB; DiskNumbers = @(5); Root = 'vol-h' }
) | ConvertTo-Json | Set-Content -LiteralPath $fakeVol -Encoding Ascii
$vols = @(Get-EffigiVolumes -FakeJson $fakeVol)
$VolOf = @{}; foreach ($x in $vols) { $VolOf[$x.Letter] = $x }
$imgDir = Join-Path $VolOf['E'].Root 'Effigi images'; New-Item -ItemType Directory -Force -Path $imgDir | Out-Null
$copies = Join-Path $w 'copies'; $st = Join-Path $w 'status.json'; $stop = Join-Path $w 'stop.flag'
$src = Join-Path $imgDir 'case7.img'; Copy-Item -LiteralPath $disk -Destination $src
# the three compressed forms of it
$gz = Join-Path $imgDir 'case7.img.gz'; $xz = Join-Path $imgDir 'case7.img.xz'; $zst = Join-Path $imgDir 'case7.img.zst'
Compress-Gz $src $gz
Compress-Prog (Join-Path $Pack 'xz.exe') @('-c', '-q', '-T1') $src $xz
& (Join-Path $Pack 'zstd.exe') -q -f $src -o $zst
$zstPipe = Join-Path $w 'piped.img.zst'; Compress-Prog (Join-Path $Pack 'zstd.exe') @('-c', '-q') $src $zstPipe

# ---- 1 names and first bytes
$tools = Get-EffigiPackTools
Check ('1a zstd.exe and xz.exe are found in ' + $tools.Dir) ([bool]$tools.Zstd -and [bool]$tools.Xz)
Check '1b formats by name' ((Get-EfImageFormat 'a.img.gz') -eq 'gz' -and (Get-EfImageFormat 'a.IMG.XZ') -eq 'xz' -and (Get-EfImageFormat 'a.img.zst') -eq 'zst')
Check '1c what a file IS by its first bytes, whatever its name' ((Get-EfHeaderKind $gz) -eq 'gz' -and (Get-EfHeaderKind $xz) -eq 'xz' -and (Get-EfHeaderKind $zst) -eq 'zst' -and (Get-EfHeaderKind $disk) -eq '')
$ren = Join-Path $w 'mystery.bin'; Copy-Item -LiteralPath $zst -Destination $ren
Check '1d a zstd file named .bin is still known as zstd' ((Get-EfSourceFormat $ren) -eq 'zst' -and (Get-EffigiImageInfo $ren).Format -eq 'zst' -and (Get-EffigiImageInfo $ren).Ok)
Remove-Item -LiteralPath $ren -Force
foreach ($n in @('fake.img.gz', 'fake.img.xz', 'fake.img.zst')) {
    $t = Join-Path $w $n; [IO.File]::WriteAllText($t, ('this is not a compressed file ' * 40))
    $i = Get-EffigiImageInfo $t
    Check ('1e ' + $n + ' (a text file) is refused: ' + $i.Message) (-not $i.Ok -and $i.Message -match 'its bytes are not those of|not a')
    $s = Get-EffigiImageSource -Path $t
    Check ('1f ... also as a From image') ($s -is [string] -and $s.Length -gt 10)
}
# a tar of the disk, gzipped: an archive, not a disk
$tarBytes = New-Object byte[] 1024; [Text.Encoding]::ASCII.GetBytes('ustar').CopyTo($tarBytes, 257); [Text.Encoding]::ASCII.GetBytes('file.txt').CopyTo($tarBytes, 0)
$tarRaw = Join-Path $w 'a.tar'; [IO.File]::WriteAllBytes($tarRaw, $tarBytes); $tarGz = Join-Path $w 'archive.gz'; Compress-Gz $tarRaw $tarGz
$i = Get-EffigiImageInfo $tarGz
Check ('1g a gzipped tar is refused by its bytes: ' + $i.Message) (-not $i.Ok -and $i.Message -match 'archive \(tar\)')
$tgz = Join-Path $w 'x.tar.gz'; Copy-Item -LiteralPath $gz -Destination $tgz
Check '1h and by its name (.tar.gz)' (-not (Get-EffigiImageInfo $tgz).Ok -and (Get-EffigiImageInfo $tgz).Message -match 'archive \(tar\)')

# ---- 2 the size of the disk inside
foreach ($f in @($gz, $xz, $zst, $zstPipe)) {
    $i = Get-EffigiImageInfo $f
    Check ('2a ' + [IO.Path]::GetFileName($f) + ' holds a disk of ' + $i.DiskSize + ' bytes') ($i.Ok -and $i.DiskSize -eq $size -and $i.FileSize -eq (Get-Item -LiteralPath $f).Length)
}
$z = Get-EfPackedSize $zstPipe 'zst'
Check '2b a zstd made from a pipe stores no size: it was counted, and is exact' ($z.Ok -and $z.Exact -and $z.Size -eq $size)
$odd = Join-Path $w 'odd.img'; [IO.File]::WriteAllBytes($odd, (New-Object byte[] 1000)); $oddz = Join-Path $w 'odd.img.gz'; Compress-Gz $odd $oddz
$i = Get-EffigiImageInfo $oddz
Check ('2c a disk that is not whole sectors is refused: ' + $i.Message) (-not $i.Ok -and $i.Message -match 'whole number of 512-byte sectors|less than one sector')

# ---- 3 as the From image
$t0 = Read-EffigiTable -Target $disk -Size $size
foreach ($f in @($gz, $xz, $zst)) {
    $d = Get-EffigiImageSource -Path $f
    Check ('3a ' + [IO.Path]::GetFileName($f) + ' as From: ' + $(if ($d -is [string]) { $d } else { [string]$d.Size + ' bytes, ' + @($d.Partitions).Count + ' partition(s), ' + $d.Style })) ($d -isnot [string] -and $d.Size -eq $size -and $d.PackedFormat -in @('gz', 'xz', 'zst') -and $d.WholeOnly -and @($d.Partitions).Count -eq @($t0.Partitions).Count -and $d.Partitions[0].Offset -eq $t0.Partitions[0].Offset)
    $a = Read-EfBytes $f 131072 4096; $b = New-Object byte[] 4096; $rf = [IO.File]::OpenRead($disk); $rf.Position = 131072; [void]$rf.Read($b, 0, 4096); $rf.Close()
    Check ('3b bytes read out of ' + [IO.Path]::GetFileName($f) + ' are the source''s') ([BitConverter]::ToString($a) -eq [BitConverter]::ToString($b))
}
$found = @(Find-EffigiImages -Volumes $vols | Where-Object { $_.Format -in @('gz', 'xz', 'zst') })
Check ('3c the image list shows the three compressed files with the size of the disk inside: ' + $found.Count) ($found.Count -eq 3 -and @($found | Where-Object { $_.DiskSize -eq $size -and -not $_.Why }).Count -eq 3)
Check '3d a zstd image''s own name: case7.img.gz is proposed as case7.img.zst (on another volume), never case7.img.img.zst' ((Split-Path -Leaf (Get-EffigiImagePath -Old ([pscustomobject]@{ ImageFile = $gz; PackedFormat = 'gz'; Model = 'x'; Serial = '' }) -Volume $VolOf['F'] -Format 'zst')) -match '^case7\.img\.zst$')

# ---- 4 each of the three to .img through the worker
foreach ($f in @($gz, $xz, $zst)) {
    $n = [IO.Path]::GetFileName($f); $back = Join-Path $imgDir ('back-' + $n.Split('.')[-1] + '.img')
    $s = Start-Worker (New-Job @{ OldImage = $f; NewImage = $back }) 'job4'
    Check ('4a ' + $n + ' to .img: ' + $s.State + ' - ' + $s.Message) ($s.State -eq 'done')
    Check ('4b the result is the source, byte for byte') ((Test-Path -LiteralPath $back) -and (Get-Hash $back) -eq $diskSha)
    Check ('4c the temporary files are deleted: ' + ((Get-Left $imgDir) -join ', ')) ((Get-Left $imgDir).Count -eq 0 -and (Get-Left $w).Count -eq 0)
    Remove-Item -LiteralPath $back -Force -ErrorAction SilentlyContinue
}
Check '4d the compressed sources are unchanged' ((Get-EfHeaderKind $gz) -eq 'gz' -and (Get-EfHeaderKind $xz) -eq 'xz' -and (Get-EfHeaderKind $zst) -eq 'zst')

# ---- 5 .img to .zst through the worker
$out = Join-Path $imgDir 'made.img.zst'
$s5 = Start-Worker (New-Job @{ OldImage = $src; NewImage = $out; Pack = @{ Level = 'fast' } }) 'job5'
Check ('5a .img to .zst: ' + $s5.State + ' - ' + $s5.Message) ($s5.State -eq 'done' -and $s5.Message -match 'read back')
Check ('5b it is a zstd file ' + (Get-Item -LiteralPath $out).Length + ' bytes, smaller than the disk') ((Get-EfHeaderKind $out) -eq 'zst' -and (Get-Item -LiteralPath $out).Length -lt $size)
$chk = Join-Path $w 'made-check.img'
Check '5c unpacked here by zstd.exe it is the source' ((Unpack-Zst $out $chk) -eq 0 -and (Get-Hash $chk) -eq $diskSha)
Remove-Item -LiteralPath $chk -Force -ErrorAction SilentlyContinue
$rep = $out + '.effigi-zstd.txt'; $rt = ''; if (Test-Path -LiteralPath $rep) { $rt = [IO.File]::ReadAllText($rep) }
Check '5d the report beside it has the SHA-256 of the disk, the level and the tool line' ($rt -match [regex]::Escape($diskSha) -and $rt -match 'zstd level 1' -and $rt -match 'Zstandard')
Check '5e the source is unchanged; no working file is left; the steps say packed and checked' ((Get-Hash $src) -eq $diskSha -and (Get-Left $imgDir).Count -eq 0 -and @($s5.Steps | Where-Object { $_.Step -match 'Packed into zstd' -and $_.Ok }).Count -eq 1 -and @($s5.Steps | Where-Object { $_.Step -match 'Checked the zstd' -and $_.Ok }).Count -eq 1)
foreach ($lv in @('normal', 'best')) {
    $o2 = Join-Path $imgDir ('lv-' + $lv + '.img.zst')
    $s = Start-Worker (New-Job @{ OldImage = $src; NewImage = $o2; Pack = @{ Level = $lv } }) 'job5b'
    $r2 = Join-Path $w ('lv-' + $lv + '.img')
    Check ('5f level ' + $lv + ': ' + $s.State) ($s.State -eq 'done' -and (Unpack-Zst $o2 $r2) -eq 0 -and (Get-Hash $r2) -eq $diskSha -and ((Get-Content -LiteralPath ($o2 + '.effigi-zstd.txt') -Raw) -match ('zstd level ' + $(if ($lv -eq 'best') { 19 } else { 3 }))))
    Remove-Item -LiteralPath $r2 -Force -ErrorAction SilentlyContinue
}
Check '5g a name already taken is refused and nothing is changed' ((Start-Worker (New-Job @{ OldImage = $src; NewImage = $out }) 'job5c').State -eq 'failed' -and (Get-Hash $src) -eq $diskSha)

# ---- 6 compressed to compressed; zstd to .vhd
$o6 = Join-Path $imgDir 'from-gz.img.zst'
$s6 = Start-Worker (New-Job @{ OldImage = $gz; NewImage = $o6 }) 'job6'
$r6 = Join-Path $w 'from-gz.img'
Check ('6a .gz to .zst: ' + $s6.State + ' - ' + $s6.Message) ($s6.State -eq 'done' -and (Unpack-Zst $o6 $r6) -eq 0 -and (Get-Hash $r6) -eq $diskSha -and (Get-Left $imgDir).Count -eq 0)
Remove-Item -LiteralPath $r6 -Force -ErrorAction SilentlyContinue
if ($Qemu) {
    $vh = Join-Path $imgDir 'from-zst.vhd'
    $s = Start-Worker (New-Job @{ OldImage = $zst; NewImage = $vh }) 'job6b'
    $rb = Join-Path $w 'vhd-back.img'; & $Qemu convert -f vpc -O raw $vh $rb 2>&1 | Out-Null
    Check ('6b .zst to .vhd by qemu-img: ' + $s.State + ' - ' + $s.Message) ($s.State -eq 'done' -and (Test-Path -LiteralPath $rb) -and (Get-Hash $rb) -eq $diskSha -and (Get-Left $imgDir).Count -eq 0)
    Remove-Item -LiteralPath $rb -Force -ErrorAction SilentlyContinue
    $qc = Join-Path $imgDir 'vm.qcow2'; & $Qemu convert -f raw -O qcow2 $disk $qc 2>&1 | Out-Null
    $o6c = Join-Path $imgDir 'from-qcow.img.zst'
    $s = Start-Worker (New-Job @{ OldImage = $qc; NewImage = $o6c }) 'job6c'
    $rc = Join-Path $w 'qc.img'
    Check ('6c qcow2 to .zst (by way of a raw working file): ' + $s.State + ' - ' + $s.Message) ($s.State -eq 'done' -and (Unpack-Zst $o6c $rc) -eq 0 -and (Get-Hash $rc) -eq $diskSha -and (Get-Left $imgDir).Count -eq 0)
    Remove-Item -LiteralPath $rc -Force -ErrorAction SilentlyContinue
} else { Write-Host 'SKIP 6b/6c (no -Qemu given)' }

# ---- 7 damaged files
$dmg = Join-Path $w 'damaged'; New-Item -ItemType Directory -Force -Path $dmg | Out-Null
foreach ($f in @($gz, $xz, $zst)) {
    $n = [IO.File]::ReadAllBytes($f); $copy = Join-Path $dmg ([IO.Path]::GetFileName($f))
    $n[[int]($n.Length / 2)] = [byte]($n[[int]($n.Length / 2)] -bxor 0xFF)
    [IO.File]::WriteAllBytes($copy, $n)
    $target = Join-Path $imgDir ('from-damaged-' + $f.Split('.')[-1] + '.img')
    $s = Start-Worker (New-Job @{ OldImage = $copy; NewImage = $target }) 'job7'
    Check ('7a a flipped byte in ' + [IO.Path]::GetFileName($f) + ': ' + $s.State + ' - ' + $s.Message) ($s.State -eq 'failed' -and $s.Message -match 'damaged|cannot be unpacked|could not be unpacked|cannot be read')
    Check '7b nothing left behind' (-not (Test-Path -LiteralPath $target) -and (Get-Left $dmg).Count -eq 0 -and (Get-Left $imgDir).Count -eq 0 -and (Get-Left $copies).Count -eq 0)
}
$cut = Join-Path $dmg 'cut.img.zst'; $cb = [IO.File]::ReadAllBytes($zst); [IO.File]::WriteAllBytes($cut, $cb[0..([int]($cb.Length / 2))])
$target = Join-Path $imgDir 'from-cut.img'
$s = Start-Worker (New-Job @{ OldImage = $cut; NewImage = $target }) 'job7c'
Check ('7c a cut file: ' + $s.State + ' - ' + $s.Message) ($s.State -eq 'failed' -and -not (Test-Path -LiteralPath $target) -and (Get-Left $dmg).Count -eq 0 -and (Get-Left $imgDir).Count -eq 0)

# ---- 8 a disk to .zst, every byte
$dz = Join-Path $imgDir 'disk1.img.zst'
$s8 = Start-Worker (New-Job @{ OldNumber = 1; NewImage = $dz; EveryByte = $true; Phase = 'copy'; Notes = 'Disk job'; Pack = @{ Level = 'fast' } }) 'job8'
Check ('8a disk to .zst: ' + $s8.State + ' - ' + $s8.Message) ($s8.State -eq 'done')
$r8 = Join-Path $w 'disk1-back.img'
Check '8b the .zst holds the disk' ((Test-Path -LiteralPath $dz) -and (Unpack-Zst $dz $r8) -eq 0 -and (Get-Hash $r8) -eq $diskSha)
Remove-Item -LiteralPath $r8 -Force -ErrorAction SilentlyContinue
Check ('8c the raw working copy is deleted: ' + ((Get-Left $imgDir) -join ', ')) ((Get-Left $imgDir).Count -eq 0)
$cr = ''; if ($s8.Report -and (Test-Path -LiteralPath ([string]$s8.Report))) { $cr = [IO.File]::ReadAllText([string]$s8.Report) }
Check '8d the copy report has the same SHA-256 and a report sits beside the .zst' ($cr -match [regex]::Escape($diskSha) -and (Test-Path -LiteralPath ($dz + '.effigi-zstd.txt')))

# ---- 9 a .zst onto a disk
$s9 = Start-Worker (New-Job @{ OldImage = $zst; NewNumber = 2; Phase = 'copy' }) 'job9'
Check ('9a .zst onto a disk: ' + $s9.State + ' - ' + $s9.Message) ($s9.State -eq 'done')
$nb = New-Object byte[] $size; $rf = [IO.File]::OpenRead((Join-Path $w 'new.img')); $n = 0; while ($n -lt $size) { $r = $rf.Read($nb, $n, [int]($size - $n)); if ($r -le 0) { break }; $n += $r }; $rf.Close()
$sha = [Security.Cryptography.SHA256]::Create(); $nh = ([BitConverter]::ToString($sha.ComputeHash($nb)) -replace '-', '').ToLowerInvariant()
Check '9b the disk''s first 24 MiB are the disk in the .zst' ($nh -eq $diskSha)
Check ('9c the raw working file is deleted: ' + ((Get-Left $imgDir) -join ', ')) ((Get-Left $imgDir).Count -eq 0 -and (Get-Left $copies).Count -eq 0)

# ---- 10 refusals
$o = [pscustomobject]@{ Number = -2; ImageFile = $src; Size = $size }
$r1 = @(Test-EffigiImageTarget -Old $o -Path (Join-Path $VolOf['F'].Root 'x.img.zst') -Volumes $vols -AnyFormat)
Check ('10a FAT32 is refused for a .zst: ' + ($r1 -join ' ')) ($r1.Count -ge 1 -and ($r1 -join ' ') -match 'FAT32')
$r2 = @(Test-EffigiImageTarget -Old $o -Path $out -Volumes $vols -AnyFormat)
Check ('10b a name already taken: ' + ($r2 -join ' ')) (($r2 -join ' ') -match 'already there')
$r3 = @(Test-EffigiImageTarget -Old $o -Path (Join-Path $imgDir 'y.img.gz') -Volumes $vols -AnyFormat)
Check ('10c a result cannot end in .gz or .xz (only .zst is written): ' + ($r3 -join ' ')) (($r3 -join ' ') -match 'must end in')
$r3b = @(Test-EffigiImageTarget -Old $o -Path (Join-Path $imgDir 'y.img.xz') -Volumes $vols -AnyFormat)
Check '10d ... nor .xz' (($r3b -join ' ') -match 'must end in')
# too little room to unpack: the source, the result and the stick all on the tiny volume
$th = $VolOf['H'].Root; New-Item -ItemType Directory -Force -Path $th | Out-Null
$tz = Join-Path $th 'tiny.img.zst'; Copy-Item -LiteralPath $zst -Destination $tz
$s10 = Start-Worker (New-Job @{ OldImage = $tz; NewImage = (Join-Path $th 'tiny-out.img'); CopiesRoot = (Join-Path $th 'copies') }) 'job10'
Check ('10e too little room to unpack: ' + $s10.State + ' - ' + $s10.Message) ($s10.State -eq 'failed' -and $s10.Message -match 'Too little room' -and (Get-Left $th).Count -eq 0 -and -not (Test-Path -LiteralPath (Join-Path $th 'tiny-out.img')))
$s10b = Start-Worker (New-Job @{ OldImage = $src; NewImage = (Join-Path $th 'tiny.img.zst'); CopiesRoot = (Join-Path $th 'copies2') }) 'job10b'
Check ('10f too little room for the .zst: ' + $s10b.State + ' - ' + $s10b.Message) ($s10b.State -eq 'failed' -and (Get-Left $th).Count -eq 0)
$s10c = Start-Worker (New-Job @{ OldImage = $src; NewImage = (Join-Path $imgDir 'nozstd.img.zst'); PackBin = (Join-Path $w 'no-such-folder') }) 'job10c'
Check ('10g no zstd.exe: ' + $s10c.State + ' - ' + $s10c.Message) ($s10c.State -eq 'failed' -and (-not (Test-Path -LiteralPath (Join-Path $imgDir 'nozstd.img.zst'))))

# ---- 11 Stop while unpacking and while packing: 512 MiB of random bytes
$big = Join-Path $imgDir 'big.img'
$fs = [IO.File]::Create($big); try { $blk = New-Object byte[] 1048576; for ($i = 0; $i -lt 512; $i++) { $rng.NextBytes($blk); $fs.Write($blk, 0, $blk.Length) } } finally { $fs.Close() }
$bigz = Join-Path $imgDir 'big.img.zst'; & (Join-Path $Pack 'zstd.exe') -q -1 -f $big -o $bigz
function Stop-While([hashtable]$job, [string]$phaseLike, [string]$name) {
    $jf = Join-Path $w ($name + '.json')
    foreach ($x in @($st, $stop)) { if (Test-Path -LiteralPath $x) { Remove-Item -LiteralPath $x -Force } }
    [IO.File]::WriteAllText($jf, ($job | ConvertTo-Json -Depth 4), (New-Object Text.ASCIIEncoding))
    $p = Start-Process -FilePath (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $worker + '"'), '-Job', ('"' + $jf + '"')) -WindowStyle Hidden -PassThru
    $asked = ''; $until = (Get-Date).AddSeconds(300)
    while (-not $p.HasExited -and (Get-Date) -lt $until) {
        Start-Sleep -Milliseconds 100
        if ($asked) { continue }
        $ph = ''; $pct = 0; try { $js = Get-Content -LiteralPath $st -Raw | ConvertFrom-Json; $ph = [string]$js.Phase; $pct = [int]$js.Pct } catch { }
        if ($ph -like $phaseLike -and $pct -ge 3) { [IO.File]::WriteAllText($stop, 'stop'); $asked = $ph }
    }
    if (-not $p.HasExited) { try { Stop-Process -Id $p.Id -Force } catch { } }
    $s = [pscustomobject]@{ State = 'no status'; Message = '' }; try { $s = Get-Content -LiteralPath $st -Raw | ConvertFrom-Json } catch { }
    return @{ Asked = $asked; Status = $s }
}
$r11 = Stop-While (New-Job @{ OldImage = $bigz; NewImage = (Join-Path $imgDir 'stopped.img') }) 'Unpacking*' 'job11a'
Check ('11a Stop asked while "' + $r11.Asked + '": ' + $r11.Status.State + ' - ' + $r11.Status.Message) ($r11.Asked -and $r11.Status.State -eq 'stopped' -and $r11.Status.Message -match 'Stopped while unpacking')
Check ('11b the half working file is deleted; the source is kept: ' + ((Get-Left $imgDir) -join ', ')) ((Get-Left $imgDir).Count -eq 0 -and (Test-Path -LiteralPath $bigz) -and -not (Test-Path -LiteralPath (Join-Path $imgDir 'stopped.img')))
$bigOut = Join-Path $imgDir 'big-out.img.zst'
$r11b = Stop-While (New-Job @{ OldImage = $big; NewImage = $bigOut; Pack = @{ Level = 'best' } }) 'Packing*' 'job11b'
Check ('11c Stop asked while "' + $r11b.Asked + '": ' + $r11b.Status.State + ' - ' + $r11b.Status.Message) ($r11b.Asked -and $r11b.Status.State -eq 'stopped' -and $r11b.Status.Message -match 'Stopped while packing')
Check ('11d the half .zst is deleted; the source is kept whole; nothing is left: ' + ((Get-Left $imgDir) -join ', ')) (-not (Test-Path -LiteralPath $bigOut) -and (Get-Item -LiteralPath $big).Length -eq 512MB -and (Get-Left $imgDir).Count -eq 0)
Remove-Item -LiteralPath $big, $bigz -Force -ErrorAction SilentlyContinue

Write-Host ('FAILURES: ' + $script:fails)
exit $script:fails
