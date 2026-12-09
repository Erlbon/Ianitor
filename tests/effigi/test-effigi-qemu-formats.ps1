<#
  tests\effigi\test-effigi-qemu-formats.ps1 - checks Effigi's qemu-img formats (9 Dec 2026, step 2 of the format work:
  2536B, 2537A): what is READ as a From image (Parallels .hdd, Apple .dmg, a split VMDK; and, as experimental support,
  QED, qcow v1, bochs, cloop) and what a convert can WRITE (a Parallels .hdd, a VMDK for ESXi = streamOptimized, a fixed
  VHD for Azure). On IMAGE FILES only: the "disks" are image files (Get-EffigiDisks -FakeJson), the volumes are folders
  (Get-EffigiVolumes -FakeJson). Nothing needs elevation, no window is shown (the worker runs hidden).
  Usage:  & '<repo>\tests\effigi\test-effigi-qemu-formats.ps1' -Work '<scratch folder>' -Old '<old.img from test-effigi>'
                -Qemu '<qemu-img.exe>' -Bin '<folder with ddrescue.exe, sgdisk64.exe>' -NtfsBin '<ntfs-3g tools>'
  Exit code = number of failures. ASCII only.

  NOT tested (no real sample here, nothing was downloaded): a real Parallels bundle from a Mac, a real .dmg from a Mac
  (compressed, lzfse or encrypted ones), a real bochs, cloop, QED or qcow v1 image from the programs that made them,
  and whether ESXi, Azure or Parallels accept the files Effigi writes. The bochs, cloop and dmg files below are made by
  this test from the published layouts; qemu-img (an independent reader) opens them and gives back the bytes put in.

   1  a file is known by its first bytes, whatever its name (.img, .bin, no ending); a .dmg by its last 512 bytes
   2  a file that only ENDS in .hdd / .dmg / .qed / .qcow is refused in plain words, as is an encrypted .dmg
   3  each format as a From image: the size of the disk inside, its bytes (compared with qemu-img's own read), the
      source object (copied whole, through qemu-img)
   4  a split VMDK (sparse parts; flat): read, the parts counted, a missing part refused, the list shows one entry
   5  what a result may be: a .hdd yes, a .dmg / .qed / .qcow / bochs / cloop never; a convert only (not a disk copy);
      the kind of special file (ESXi, Azure) must match its ending
   6  the qemu-img command lines for the three new results; the room each needs
   7  the three results through the worker (an odd-sized source too): done, compared, and each is what it says it is
   8  the Parallels image written onto a disk (1362C), the partitions identical
   9  the read formats as the From of a convert through the worker (.hdd, .dmg, .qed, .qcow, bochs, cloop to .img)
#>
param([Parameter(Mandatory = $true)][string]$Work, [Parameter(Mandatory = $true)][string]$Old,
      [Parameter(Mandatory = $true)][string]$Qemu,
      [Parameter(Mandatory = $true)][string]$Bin, [Parameter(Mandatory = $true)][string]$NtfsBin)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$worker = Join-Path $repo 'owntools\IanitorEffigiWorker.ps1'
. (Join-Path $repo 'owntools\IanitorEffigi.ps1')
$script:fails = 0
function Check([string]$what, [bool]$ok) { if ($ok) { Write-Host ('PASS ' + $what) } else { Write-Host ('FAIL ' + $what) -ForegroundColor Red; $script:fails++ } }
function Get-FileHashAll([string]$p) { return (Get-FileHash -Algorithm SHA256 -LiteralPath $p).Hash }
function Get-RangeHash([string]$p, [long]$off, [long]$len) {
    $fs = [IO.File]::Open($p, 'Open', 'Read', 'ReadWrite'); $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $fs.Position = $off; $buf = New-Object byte[] (4MB); $left = $len
        while ($left -gt 0) { $n = $fs.Read($buf, 0, [int][math]::Min([long]$buf.Length, $left)); if ($n -le 0) { break }; [void]$sha.TransformBlock($buf, 0, $n, $null, 0); $left -= $n }
        [void]$sha.TransformFinalBlock((New-Object byte[] 0), 0, 0)
        return [BitConverter]::ToString($sha.Hash)
    } finally { $fs.Close() }
}
function Get-RawOf([string]$p, [string]$fmt) {
    # the disk inside an image, made raw by qemu-img itself (an independent read: not Effigi's code)
    $r = Join-Path $w ('raw-of-' + [IO.Path]::GetFileName($p) + '.img')
    if (Test-Path -LiteralPath $r) { Remove-Item -LiteralPath $r -Force }
    & $Qemu convert -f $fmt -O raw $p $r 2>&1 | Out-Null
    return $r
}
function Start-Worker([hashtable]$job, [string]$name) {
    $jf = Join-Path $w ($name + '.json')
    [IO.File]::WriteAllText($jf, ($job | ConvertTo-Json -Depth 4), (New-Object Text.ASCIIEncoding))
    $p = Start-Process -FilePath (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $worker + '"'), '-Job', ('"' + $jf + '"')) -WindowStyle Hidden -PassThru
    $p.WaitForExit()
}
function Get-St([string]$f) { try { return (Get-Content -LiteralPath $f -Raw | ConvertFrom-Json) } catch { return $null } }
function New-Job([hashtable]$more) {
    $j = @{ OldNumber = -1; NewNumber = -1; CopiesRoot = $copies; Bin = $Bin; NtfsBin = $NtfsBin; Qemu = $Qemu; StatusPath = $st; StopPath = $stop
            FakeJson = $fake; FakeVolumes = $fakeVol; TimeoutSec = 0; Fresh = $true }
    foreach ($k in $more.Keys) { $j[$k] = $more[$k] }
    return $j
}
function Get-BE([long]$v, [int]$bytes) { $b = [BitConverter]::GetBytes($v); [Array]::Reverse($b); return ,([byte[]]($b[($b.Length - $bytes)..($b.Length - 1)])) }
function Get-LE([long]$v, [int]$bytes) { $b = [BitConverter]::GetBytes($v); return ,([byte[]]($b[0..($bytes - 1)])) }
function Add-Bytes($ms, [byte[]]$b) { $ms.Write($b, 0, $b.Length) }

# the layouts below are the published ones (bochs: Redolog "Growing", version 2; cloop: V2.0; UDIF: koly trailer + XML plist
# of "mish" blocks); qemu-img reads them back, which is the proof that Effigi's idea of them is right
Add-Type -TypeDefinition @'
public static class EfTestAdler { public static uint Sum(byte[] d) { uint a = 1, b = 0; foreach (byte x in d) { a = (a + x) % 65521; b = (b + a) % 65521; } return (b << 16) | a; } }
'@
function New-ZlibBlock([byte[]]$data) {
    $ms = New-Object IO.MemoryStream; $ms.WriteByte(0x78); $ms.WriteByte(0x9C)
    $ds = New-Object IO.Compression.DeflateStream($ms, [IO.Compression.CompressionMode]::Compress, $true); $ds.Write($data, 0, $data.Length); $ds.Close()
    Add-Bytes $ms (Get-BE ([long][EfTestAdler]::Sum($data)) 4)
    return ,($ms.ToArray())
}
function Get-Slice([byte[]]$a, [long]$off, [long]$len) { $x = New-Object byte[] $len; [Array]::Copy($a, $off, $x, 0, $len); return ,$x }
function New-BochsFile([byte[]]$raw, [string]$path) {
    $ext = 32768; $cat = [int]($raw.Length / $ext); $ms = New-Object IO.MemoryStream
    $h = New-Object byte[] 512
    $a = [Text.Encoding]::ASCII; [Array]::Copy($a.GetBytes('Bochs Virtual HD Image'), 0, $h, 0, 22); [Array]::Copy($a.GetBytes('Redolog'), 0, $h, 32, 7); [Array]::Copy($a.GetBytes('Growing'), 0, $h, 48, 7)
    foreach ($f in @(@(64, (Get-LE 0x20000 4)), @(68, (Get-LE 512 4)), @(72, (Get-LE $cat 4)), @(76, (Get-LE 512 4)), @(80, (Get-LE $ext 4)), @(88, (Get-LE $raw.Length 8)))) { [Array]::Copy($f[1], 0, $h, $f[0], $f[1].Length) }
    Add-Bytes $ms $h
    for ($i = 0; $i -lt $cat; $i++) { Add-Bytes $ms (Get-LE $i 4) }
    $ones = New-Object byte[] 512; for ($i = 0; $i -lt 512; $i++) { $ones[$i] = 255 }
    for ($i = 0; $i -lt $cat; $i++) { Add-Bytes $ms $ones; Add-Bytes $ms (Get-Slice $raw ($i * $ext) $ext) }
    [IO.File]::WriteAllBytes($path, $ms.ToArray())
}
function New-CloopFile([byte[]]$raw, [string]$path) {
    $bs = 65536; $n = [int]($raw.Length / $bs)
    $head = New-Object byte[] 128; $m = [Text.Encoding]::ASCII.GetBytes('#!/bin/sh' + "`n" + '#V2.0 Format' + "`n" + 'modprobe cloop file=$0 && mount -r -t iso9660 /dev/cloop $1' + "`n"); [Array]::Copy($m, 0, $head, 0, $m.Length)
    $blocks = @(); for ($i = 0; $i -lt $n; $i++) { $blocks += , (New-ZlibBlock (Get-Slice $raw ($i * $bs) $bs)) }
    $ms = New-Object IO.MemoryStream; Add-Bytes $ms $head; Add-Bytes $ms (Get-BE $bs 4); Add-Bytes $ms (Get-BE $n 4)
    $off = [long](128 + 8 + 8 * ($n + 1))
    foreach ($b in $blocks) { Add-Bytes $ms (Get-BE $off 8); $off += $b.Length }
    Add-Bytes $ms (Get-BE $off 8)
    foreach ($b in $blocks) { Add-Bytes $ms $b }
    [IO.File]::WriteAllBytes($path, $ms.ToArray())
}
function New-DmgFile([byte[]]$raw, [string]$path) {
    $sec = [long]($raw.Length / 512)
    $mish = New-Object IO.MemoryStream; $mh = New-Object byte[] 204; [Array]::Copy([Text.Encoding]::ASCII.GetBytes('mish'), 0, $mh, 0, 4)
    foreach ($f in @(@(4, (Get-BE 1 4)), @(16, (Get-BE $sec 8)), @(36, (Get-BE 2 4)))) { [Array]::Copy($f[1], 0, $mh, $f[0], $f[1].Length) }
    Add-Bytes $mish $mh
    foreach ($c in @(@(1, 0, $sec, 0, $raw.Length), @(4294967295, $sec, 0, $raw.Length, 0))) {
        Add-Bytes $mish (Get-BE $c[0] 4); Add-Bytes $mish (Get-BE 0 4); Add-Bytes $mish (Get-BE $c[1] 8); Add-Bytes $mish (Get-BE $c[2] 8); Add-Bytes $mish (Get-BE $c[3] 8); Add-Bytes $mish (Get-BE $c[4] 8)
    }
    $nl = "`n"; $tb = "`t"
    $plist = [Text.Encoding]::ASCII.GetBytes('<?xml version="1.0" encoding="UTF-8"?>' + $nl + '<plist version="1.0">' + $nl + '<dict>' + $nl + $tb + '<key>resource-fork</key>' + $nl + $tb + '<dict>' + $nl + $tb + $tb + '<key>blkx</key>' + $nl + $tb + $tb + '<array>' + $nl + $tb + $tb + $tb + '<dict>' + $nl + $tb + $tb + $tb + $tb + '<key>Data</key>' + $nl + $tb + $tb + $tb + $tb + '<data>' + $nl + $tb + $tb + $tb + $tb + [Convert]::ToBase64String($mish.ToArray()) + $nl + $tb + $tb + $tb + $tb + '</data>' + $nl + $tb + $tb + $tb + '</dict>' + $nl + $tb + $tb + '</array>' + $nl + $tb + '</dict>' + $nl + '</dict>' + $nl + '</plist>' + $nl)
    $koly = New-Object byte[] 512; [Array]::Copy([Text.Encoding]::ASCII.GetBytes('koly'), 0, $koly, 0, 4)
    foreach ($f in @(@(4, (Get-BE 4 4)), @(8, (Get-BE 512 4)), @(12, (Get-BE 1 4)), @(32, (Get-BE $raw.Length 8)), @(0xd8, (Get-BE $raw.Length 8)), @(0xe0, (Get-BE $plist.Length 8)), @(0x1ec, (Get-BE $sec 8)))) { [Array]::Copy($f[1], 0, $koly, $f[0], $f[1].Length) }
    $ms = New-Object IO.MemoryStream; Add-Bytes $ms $raw; Add-Bytes $ms $plist; Add-Bytes $ms $koly
    [IO.File]::WriteAllBytes($path, $ms.ToArray())
}

$w = Join-Path $Work ('effigi-qemu-formats-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Force -Path $w | Out-Null
Write-Host ('work: ' + $w)
$env:TEMP = $w; $env:TMP = $w
Set-EffigiQemu $Qemu
$oldImg = Join-Path $w 'old.img'; Copy-Item -LiteralPath $Old -Destination $oldImg
$oldSize = (Get-Item -LiteralPath $oldImg).Length
$fs = [IO.File]::Create((Join-Path $w 'new.img')); $fs.SetLength(400MB); $fs.Close()
$fake = Join-Path $w 'disks.json'
@(@{ Number = 1; Model = 'Old Disk WD10'; Serial = 'WD-OLD123456'; Image = 'old.img' }, @{ Number = 2; Model = 'New Disk SSD'; Serial = 'S5NEW987654'; Image = 'new.img' }) | ConvertTo-Json | Set-Content -LiteralPath $fake -Encoding Ascii
$fakeVol = Join-Path $w 'volumes.json'
@(@{ Letter = 'E'; Label = 'Backup'; FileSystem = 'NTFS'; Size = 2TB; Free = 1TB; DiskNumbers = @(3); Root = 'vol-e' },
  @{ Letter = 'F'; Label = 'Old stick'; FileSystem = 'FAT32'; Size = 32GB; Free = 30GB; DiskNumbers = @(4); Root = 'vol-f' }) | ConvertTo-Json | Set-Content -LiteralPath $fakeVol -Encoding Ascii
$vols = @(Get-EffigiVolumes -FakeJson $fakeVol)
$imgDir = Join-Path $vols[0].Root 'Effigi images'; New-Item -ItemType Directory -Force -Path $imgDir | Out-Null
$copies = Join-Path $w 'copies'; $st = Join-Path $w 'status.json'; $stop = Join-Path $w 'stop.flag'

# the small disk all the samples hold: 4 MiB + 512 bytes (an odd size on purpose), random bytes with a stretch of zeros
$small = Join-Path $w 'small.img'
$rb = New-Object byte[] (4MB + 512); (New-Object Random 42).NextBytes($rb); for ($i = 1MB; $i -lt 2MB; $i++) { $rb[$i] = 0 }
[IO.File]::WriteAllBytes($small, $rb)
$smallHash = Get-FileHashAll $small
# bochs, cloop and UDIF need a size in whole blocks: their own 4 MiB sample
$aligned = Join-Path $w 'aligned.img'; $ab = Get-Slice $rb 0 4MB; [IO.File]::WriteAllBytes($aligned, $ab); $alignedHash = Get-FileHashAll $aligned

# ---- 1 known by the first bytes
$samples = @{}   # key = format key, value = path (named .img: the wrong name on purpose)
$mk = @{ hdd = 'parallels'; qed = 'qed'; qcow = 'qcow' }
foreach ($k in $mk.Keys) { $p = Join-Path $w ('made-' + $k + '.img'); & $Qemu convert -f raw -O $mk[$k] $small $p 2>&1 | Out-Null; $samples[$k] = $p }
New-BochsFile $ab (Join-Path $w 'made-bochs.img'); $samples['bochs'] = Join-Path $w 'made-bochs.img'
New-CloopFile $ab (Join-Path $w 'made-cloop.img'); $samples['cloop'] = Join-Path $w 'made-cloop.img'
New-DmgFile $ab (Join-Path $w 'made-dmg.img'); $samples['dmg'] = Join-Path $w 'made-dmg.img'
$kinds = @(foreach ($k in @('hdd', 'qed', 'qcow', 'bochs', 'cloop', 'dmg')) { $k + '=' + (Get-EfHeaderKind $samples[$k]) + '/' + (Get-EfSourceFormat $samples[$k]) })
Check ('1a by the bytes, under the name .img: ' + ($kinds -join ' ')) (@(@('hdd', 'qed', 'qcow', 'bochs', 'cloop', 'dmg') | Where-Object { (Get-EfSourceFormat $samples[$_]) -ne $_ }).Count -eq 0)
$q2 = Join-Path $w 'q2.img'; & $Qemu convert -f raw -O qcow2 $small $q2 2>&1 | Out-Null
$v2 = Join-Path $w 'v2.img'; & $Qemu convert -f raw -O vmdk $small $v2 2>&1 | Out-Null
Check ('1b a qcow2 is not mistaken for qcow v1 (' + (Get-EfHeaderKind $q2) + '), nor a raw image for anything (' + (Get-EfHeaderKind $small) + ')') ((Get-EfHeaderKind $q2) -eq '' -and (Get-EfHeaderKind $small) -eq '')
$byName = @(foreach ($e in @('a.hdd', 'b.HDS', 'c.dmg', 'd.qed', 'e.qcow', 'f.vmdk', 'g.cloop', 'h.bochs')) { Get-EfImageFormat $e })
Check ('1c by the name alone: ' + ($byName -join ' ')) ($byName[0] -eq 'hdd' -and $byName[1] -eq 'hdd' -and $byName[2] -eq 'dmg' -and $byName[3] -eq 'qed' -and $byName[4] -eq 'qcow' -and $byName[5] -eq 'vmdk' -and $byName[6] -eq 'cloop' -and $byName[7] -eq 'bochs')
Check '1d the names qemu-img uses' ((Get-EfQemuFormat 'hdd') -eq 'parallels' -and (Get-EfQemuFormat 'dmg') -eq 'dmg' -and (Get-EfQemuFormat 'qcow') -eq 'qcow' -and (Get-EfQemuFormat 'bochs') -eq 'bochs' -and (Get-EfQemuFormat 'cloop') -eq 'cloop' -and (Get-EfQemuFormat 'qed') -eq 'qed')

# ---- 2 only the ending: refused in plain words
foreach ($k in @('hdd', 'dmg', 'qed', 'qcow')) {
    $p = Join-Path $imgDir ('fake.' + $k); [IO.File]::WriteAllBytes($p, (Get-Slice $rb 0 2MB))
    $i = Get-EffigiImageInfo $p
    Check ('2a a file that only ends in .' + $k + ' is refused: ' + $i.Message) (-not $i.Ok -and $i.Message -match ('ends in \.' + $k + ' but its bytes are not'))
    $s = Get-EffigiImageSource -Path $p
    Check ('2b ... and Get-EffigiImageSource gives the same words (' + $s + ')') ($s -is [string] -and $s -match 'but its bytes are not')
}
$enc = Join-Path $w 'encrypted.dmg'; $eb = Get-Slice ([IO.File]::ReadAllBytes($samples['dmg'])) 0 ((Get-Item $samples['dmg']).Length); [Array]::Copy([Text.Encoding]::ASCII.GetBytes('encrcdsa'), 0, $eb, 0, 8); [IO.File]::WriteAllBytes($enc, $eb)
$i = Get-EffigiImageInfo $enc
Check ('2c an encrypted .dmg is refused: ' + $i.Message) (-not $i.Ok -and $i.Message -match 'encrypted')

# ---- 3 each as the From image
foreach ($k in @('hdd', 'qed', 'qcow', 'bochs', 'cloop', 'dmg')) {
    $p = $samples[$k]; $want = $(if ($k -in @('bochs', 'cloop', 'dmg')) { $aligned } else { $small }); $wantHash = $(if ($k -in @('bochs', 'cloop', 'dmg')) { $alignedHash } else { $smallHash })
    $i = Get-EffigiImageInfo $p
    Check ('3a ' + $k + ': a disk of ' + $i.DiskSize + ' bytes ' + $i.Message) ($i.Ok -and $i.Format -eq $k -and $i.DiskSize -eq (Get-Item -LiteralPath $want).Length)
    $raw = Get-RawOf $p (Get-EfQemuFormat $k)
    $b1 = Read-EfBytes $p 1MB 8192; $b2 = Get-Slice ([IO.File]::ReadAllBytes($want)) 1MB 8192
    $b3 = Read-EfBytes $p 3MB 8192; $b4 = Get-Slice ([IO.File]::ReadAllBytes($want)) 3MB 8192
    Check ('3b ' + $k + ': qemu-img reads back the disk put in, and Effigi reads the same bytes (zeros, then data)') ((Get-FileHashAll $raw) -eq $wantHash -and [BitConverter]::ToString($b1) -eq [BitConverter]::ToString($b2) -and [BitConverter]::ToString($b3) -eq [BitConverter]::ToString($b4))
    Remove-Item -LiteralPath $raw -Force
    $src = Get-EffigiImageSource -Path $p -NoAttach
    Check ('3c ' + $k + ' as From: copied whole through qemu-img (' + $(if ($src -is [string]) { $src } else { $src.QemuFormat }) + ')') ($src -isnot [string] -and $src.QemuFormat -eq $k -and $src.WholeOnly -and $src.Size -eq $i.DiskSize)
    Check ('3d ' + $k + ' card text says what it is: ' + (Get-EfFormatText $k)) ($(if ($k -eq 'hdd') { (Get-EfFormatText $k) -match 'Parallels' } else { (Get-EfFormatText $k) -match 'dmg|QED|qcow v1|bochs|cloop' }))
}
Check '3e the five read-only formats are worded "experimental support", never "we support"' ((@('dmg', 'qed', 'qcow', 'bochs', 'cloop') | Where-Object { (Get-EfFormatText $_) -notmatch 'experimental support' }).Count -eq 0)

# ---- 4 a split VMDK
$sp = Join-Path $imgDir 'split.vmdk'; & $Qemu convert -f raw -O vmdk -o subformat=twoGbMaxExtentSparse $small $sp 2>&1 | Out-Null
$fl = Join-Path $imgDir 'flat.vmdk'; & $Qemu convert -f raw -O vmdk -o subformat=monolithicFlat $small $fl 2>&1 | Out-Null
$i = Get-EffigiImageInfo $sp; $partSize = (Get-Item -LiteralPath (Join-Path $imgDir 'split-s001.vmdk')).Length
Check ('4a a split VMDK: a disk of ' + $i.DiskSize + ' bytes, the file counts its ' + @($i.Parts).Count + ' part(s): ' + $i.FileSize) ($i.Ok -and $i.DiskSize -eq (Get-Item $small).Length -and @($i.Parts).Count -eq 1 -and $i.FileSize -gt $partSize)
$i = Get-EffigiImageInfo $fl
Check ('4b a flat VMDK (descriptor + -flat file): ' + $i.DiskSize + ' bytes, ' + @($i.Parts).Count + ' part') ($i.Ok -and $i.DiskSize -eq (Get-Item $small).Length -and @($i.Parts).Count -eq 1 -and $i.FileSize -gt (Get-Item $small).Length)
$rawS = Get-RawOf $sp 'vmdk'; Check '4c the split VMDK holds the disk put in' ((Get-FileHashAll $rawS) -eq $smallHash); Remove-Item -LiteralPath $rawS -Force
$list = @(Find-EffigiImages -Volumes $vols | ForEach-Object { [IO.Path]::GetFileName($_.Path) })
Check ('4d the image list shows the descriptors, not their parts: ' + ($list -join ', ')) ($list -contains 'split.vmdk' -and $list -contains 'flat.vmdk' -and $list -notcontains 'split-s001.vmdk' -and $list -notcontains 'flat-flat.vmdk')
Rename-Item -LiteralPath (Join-Path $imgDir 'split-s001.vmdk') -NewName 'moved-away.vmdk'
$i = Get-EffigiImageInfo $sp
Check ('4e a missing part is refused in plain words: ' + $i.Message) (-not $i.Ok -and $i.Message -match 'A part of this VMDK is missing \(split-s001\.vmdk\)' -and $i.Message -match 'same folder')
$s = Get-EffigiImageSource -Path $sp
Check '4f ... also as the From image' ($s -is [string] -and $s -match 'part of this VMDK is missing')
Remove-Item -LiteralPath (Join-Path $imgDir 'moved-away.vmdk') -Force

# ---- 5 what a result may be
$srcObj = [pscustomobject]@{ Number = -2; ImageFile = $small; Size = (Get-Item $small).Length }
function Why([string]$p, [switch]$Any, [string]$Variant = '') { return ((@(Test-EffigiImageTarget -Old $srcObj -Path $p -Volumes $vols -Need 1MB -AnyFormat:$Any -Variant $Variant)) -join ' | ') }
Check ('5a a convert may make a .hdd: "' + (Why (Join-Path $imgDir 'ok.hdd') -Any) + '"') ((Why (Join-Path $imgDir 'ok.hdd') -Any) -eq '')
$bad = @(); foreach ($e in @('dmg', 'qed', 'qcow', 'bochs', 'cloop')) { if (-not ((Why (Join-Path $imgDir ('x.' + $e)) -Any) -match 'must end in .*\.hdd')) { $bad += $e } }
Check ('5b a result is never a ' + (@('dmg', 'qed', 'qcow', 'bochs', 'cloop') -join ', ') + ' (read only); not accepted: ' + ($bad -join ' ')) ($bad.Count -eq 0)
$x = Why (Join-Path $imgDir 'ok2.hdd'); Check ('5c a disk copy cannot be made as .hdd (only .vhdx, .img, E01): ' + $x) ($x -match 'must end in \.vhdx, \.img')
Check '5d esxi on a .vmdk and azure on a .vhd are fine' ((Why (Join-Path $imgDir 'e.vmdk') -Any -Variant 'esxi') -eq '' -and (Why (Join-Path $imgDir 'a.vhd') -Any -Variant 'azure') -eq '')
$x = Why (Join-Path $imgDir 'e.vhd') -Any -Variant 'esxi'; Check ('5e esxi on a .vhd refused: ' + $x) ($x -match 'must end in \.vmdk')
$x = Why (Join-Path $imgDir 'a.vmdk') -Any -Variant 'azure'; Check ('5f azure on a .vmdk refused: ' + $x) ($x -match 'must end in \.vhd')
$x = Why (Join-Path $imgDir 'a.vmdk') -Any -Variant 'nonsense'; Check ('5g an unknown kind refused: ' + $x) ($x -match 'does not know')
Check ('5h the labels: ' + (Get-EfVariantText 'esxi' 'vmdk') + ' | ' + (Get-EfVariantText 'azure' 'vhd') + ' | ' + (Get-EfVariantText '' 'hdd')) ((Get-EfVariantText 'esxi' 'vmdk') -match 'not tried on ESXi' -and (Get-EfVariantText 'azure' 'vhd') -match 'not tried on Azure' -and (Get-EfVariantText '' 'hdd') -match 'not tried in Parallels' -and (Get-EfVariantText '' 'vmdk') -eq '')

# ---- 6 command lines and room
$a1 = (Get-EffigiConvertArgs -From $small -To (Join-Path $w 'o.vmdk') -Variant 'esxi') -join ' '
$a2 = (Get-EffigiConvertArgs -From $small -To (Join-Path $w 'o.vhd') -Variant 'azure') -join ' '
$a3 = (Get-EffigiConvertArgs -From $small -To (Join-Path $w 'o.hdd')) -join ' '
$a4 = (Get-EffigiConvertArgs -From $small -To (Join-Path $w 'o.vhd')) -join ' '
$a5 = (Get-EffigiConvertArgs -From $small -To (Join-Path $w 'o.vmdk')) -join ' '
Check ('6a ESXi: ' + $a1) ($a1 -match '-O vmdk -o subformat=streamOptimized ')
Check ('6b Azure: ' + $a2) ($a2 -match '-O vpc -o subformat=fixed,force_size=on ')
Check ('6c Parallels: ' + $a3) ($a3 -match '-O parallels ' -and $a3 -cnotmatch '-o ')
Check ('6d the plain vhd and vmdk are as before: ' + $a4 + ' | ' + $a5) ($a4 -match '-O vpc -o force_size=on ' -and $a4 -notmatch 'subformat' -and $a5 -notmatch 'subformat')
$n1 = Get-EffigiConvertNeed -Path $small -Format 'vhd' -FileSystem 'NTFS' -Variant 'azure'
$n2 = Get-EffigiConvertNeed -Path $small -Format 'hdd' -FileSystem 'NTFS'
$n3 = Get-EffigiConvertNeed -Path $small -Format 'vmdk' -FileSystem 'NTFS' -Variant 'esxi'
Check ('6e room: fixed VHD ' + $n1.Bytes + ', Parallels ' + $n2.Bytes + ', streamOptimized ' + $n3.Bytes) ($n1.Bytes -ge (Get-Item $small).Length + 512 -and $n1.Bytes -le (Get-Item $small).Length + 2MB -and $n2.Bytes -ge 5MB + 1MB -and $n2.Bytes -le 8MB -and $n3.Bytes -gt 0)

# ---- 7 the three results through the worker
$expect = @{
    esxi  = @{ File = 'result-esxi.vmdk'; Format = 'vmdk'; Variant = 'esxi' }
    azure = @{ File = 'result-azure.vhd'; Format = 'vpc'; Variant = 'azure' }
    hdd   = @{ File = 'result-parallels.hdd'; Format = 'parallels'; Variant = '' }
}
foreach ($k in @('esxi', 'azure', 'hdd')) {
    foreach ($srcName in @('small', 'qcow2-small')) {
        $from = $small; if ($srcName -eq 'qcow2-small') { $from = Join-Path $imgDir 'from-small.qcow2'; if (-not (Test-Path -LiteralPath $from)) { & $Qemu convert -f raw -O qcow2 $small $from 2>&1 | Out-Null } }
        $to = Join-Path $imgDir ($srcName + '-' + $expect[$k].File)
        Start-Worker (New-Job @{ OldImage = $from; NewImage = $to; ToVariant = $expect[$k].Variant }) ('job-' + $k + '-' + $srcName)
        $s = Get-St $st
        $raw = Get-RawOf $to $expect[$k].Format
        $same = ((Test-Path -LiteralPath $raw) -and (Get-FileHashAll $raw) -eq $smallHash)
        Check ('7a ' + $k + ' from ' + $srcName + ': ' + $s.State + ', the same odd-sized disk inside: ' + $same + ' - ' + $s.Message) ($s.State -eq 'done' -and $same)
        if (Test-Path -LiteralPath $raw) { Remove-Item -LiteralPath $raw -Force }
        $steps = @($s.Steps | ForEach-Object { [string]$_.Step + '=' + [bool]$_.Ok })
        Check ('7b ' + $k + ' from ' + $srcName + ': converted and compared (' + ($steps -join ', ') + ')') (($steps -contains 'Converted=True') -and ($steps -contains 'Compared=True'))
    }
}
$e1 = Join-Path $imgDir 'small-result-esxi.vmdk'; $inf = (& $Qemu info -f vmdk $e1 2>&1 | Out-String)
Check '7c the ESXi file is streamOptimized (qemu-img info)' ($inf -match 'streamOptimized' -or ($inf -match 'compressed'))
$hd = [IO.File]::ReadAllBytes($e1); Check ('7d ... a sparse VMDK (KDMV) and not a descriptor: ' + [Text.Encoding]::ASCII.GetString($hd, 0, 4)) ([Text.Encoding]::ASCII.GetString($hd, 0, 4) -eq 'KDMV')
$e2 = Join-Path $imgDir 'small-result-azure.vhd'; $len2 = (Get-Item -LiteralPath $e2).Length
$tail2 = New-Object byte[] 512; $f2 = [IO.File]::OpenRead($e2); [void]$f2.Seek(-512, 'End'); [void]$f2.Read($tail2, 0, 512); $f2.Close()
Check ('7e the Azure VHD is fixed: the whole disk then a "conectix" footer (' + $len2 + ' = ' + ((Get-Item $small).Length + 512) + ')') ($len2 -eq (Get-Item $small).Length + 512 -and [Text.Encoding]::ASCII.GetString($tail2, 0, 8) -eq 'conectix' -and $tail2[60] -eq 0 -and $tail2[61] -eq 0 -and $tail2[62] -eq 0 -and $tail2[63] -eq 2)
$vi = Get-EffigiImageInfo $e2
Check ('7f ... and Windows'' own API opens it (' + $vi.DiskSize + ' ' + $vi.Message + ')') ($vi.Ok -and $vi.DiskSize -eq (Get-Item $small).Length)
$e3 = Join-Path $imgDir 'small-result-parallels.hdd'
Check ('7g the Parallels file is known by its bytes: ' + (Get-EfHeaderKind $e3)) ((Get-EfHeaderKind $e3) -eq 'hdd' -and (Get-EffigiImageInfo $e3).Ok)
# a result Effigi did not label as a variant is a plain one (a plain .vmdk is not streamOptimized)
$pl = Join-Path $imgDir 'plain.vmdk'; Start-Worker (New-Job @{ OldImage = $small; NewImage = $pl }) 'job-plain-vmdk'
Check ('7h without the kind, a .vmdk is made as before: ' + ((Get-St $st).State)) ((Get-St $st).State -eq 'done' -and ((& $Qemu info $pl 2>&1 | Out-String) -notmatch 'streamOptimized'))
# a wrong ending for the kind: refused before anything is written
$wr = Join-Path $imgDir 'wrong-kind.vmdk'; Start-Worker (New-Job @{ OldImage = $small; NewImage = $wr; ToVariant = 'azure' }) 'job-wrong-kind'
$s = Get-St $st
Check ('7i azure on a .vmdk: refused, nothing written - ' + $s.Message) ($s.State -eq 'failed' -and $s.Message -match 'must end in \.vhd' -and -not (Test-Path -LiteralPath $wr))

# ---- 8 a Parallels image written onto a disk (1362C)
$ph = Join-Path $imgDir 'whole-disk.hdd'; & $Qemu convert -f raw -O parallels $oldImg $ph 2>&1 | Out-Null
$t0 = Read-EffigiTable -Target $oldImg -Size $oldSize; $p0 = @{}; foreach ($q in $t0.Partitions) { $p0[$q.Index] = $q }
Start-Worker (New-Job @{ OldImage = $ph; NewNumber = 2; Fresh = $true }) 'job-hdd-to-disk'
$s = Get-St $st; $newImgFile = Join-Path $w 'new.img'
Check ('8a a Parallels .hdd onto a disk: ' + $s.State + ' - ' + $s.Message) ($s.State -eq 'done')
$tn = Read-EffigiTable -Target $newImgFile -Size (Get-Item $newImgFile).Length; $pn = @{}; foreach ($q in $tn.Partitions) { $pn[$q.Index] = $q }
$okParts = 0; foreach ($i in @(1, 3, 4)) { if ($pn[$i] -and (Get-RangeHash $oldImg $p0[$i].Offset $p0[$i].Size) -eq (Get-RangeHash $newImgFile $pn[$i].Offset $p0[$i].Size)) { $okParts++ } }
Check ('8b the partitions are identical on the disk: ' + $okParts + ' of 3; new disk ID ' + $tn.DiskGuid) ($okParts -eq 3 -and $tn.DiskGuid -and $tn.DiskGuid -ne $t0.DiskGuid)
$log8 = Get-Content -LiteralPath (Join-Path ([string]$s.Folder) 'effigi.log') -Raw
Check '8c written by qemu-img, never by ddrescue' ($log8 -match 'qemu-img convert' -and -not ($log8 -match 'ddrescue -'))

# ---- 9 the read formats as the From of a convert
foreach ($k in @('hdd', 'qed', 'qcow', 'bochs', 'cloop', 'dmg')) {
    $to = Join-Path $imgDir ('from-' + $k + '.vmdk'); $wantHash = $(if ($k -in @('bochs', 'cloop', 'dmg')) { $alignedHash } else { $smallHash })
    Start-Worker (New-Job @{ OldImage = $samples[$k]; NewImage = $to }) ('job-from-' + $k)
    $s = Get-St $st; $raw = Get-RawOf $to 'vmdk'
    Check ('9 ' + $k + ' (named .img) as the source of a convert: ' + $s.State + ', the disk inside is the same - ' + $s.Message) ($s.State -eq 'done' -and (Test-Path -LiteralPath $raw) -and (Get-FileHashAll $raw) -eq $wantHash)
    if (Test-Path -LiteralPath $raw) { Remove-Item -LiteralPath $raw -Force }
}

Write-Host ''
Write-Host ('failures: ' + $script:fails + '   work: ' + $w)
exit $script:fails
