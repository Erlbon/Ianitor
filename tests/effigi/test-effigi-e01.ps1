<#
  tests\effigi\test-effigi-e01.ps1 - checks Effigi's E01 / Ex01 support (9 Dec 2026: 2531A step 3, 2538A, 2539B): an
  E01 recognised by its first bytes, read as a From image, and made as a result, through our own build of libewf's
  programs. On IMAGE FILES only: the "disks" are image files (Get-EffigiDisks -FakeJson), the volumes are folders
  (Get-EffigiVolumes -FakeJson). Nothing needs elevation, and no window is shown (the worker runs hidden).
  Usage:  & '<repo>\tests\effigi\test-effigi-e01.ps1' -Work '<scratch folder>' -Ewf '<folder with ewfacquire.exe,
                ewfexport.exe, ewfverify.exe, ewfinfo.exe, msys-2.0.dll>' -Bin '<folder with ddrescue.exe, sgdisk64.exe>'
                -NtfsBin '<ntfs-3g tools>' [-Qemu '<qemu-img.exe>']
  Exit code = number of failures. ASCII only.

   1  formats by name; what a file is by its first bytes (an E01 under another name, a text file named .E01, an L01)
   2  the /cygdrive path libewf's programs need; the packing arguments (an empty box is still passed; quotes made safe)
   3  .img to E01 through the worker with the four boxes and the notes (2538A), fast compression, parts of 1 MiB
      (2539B): done; the texts are inside; the MD5 inside and the SHA-256 in the report are the source's; the report
      is beside the E01; the source is unchanged
   4  the E01 as a From image: the size of the disk inside, its bytes and its partition table as in the source
   5  E01 to .img through the worker: byte for byte the source; the raw working file is deleted
   6  a part missing: refused in plain words, nothing left behind
   7  a damaged E01 (one byte flipped): refused, nothing left behind; the same when it stores no MD5 (ewfexport itself
      ends that with code 0); an E01 program that could not read some of it is not taken at its word
   8  Ex01 (experimental): made, read back, the same disk
   9  a disk to E01 (every byte) through the worker: ddrescue into a raw working copy, packed, checked, the working
      copy deleted; the E01 holds the disk; the copy report has the E01 part and the same SHA-256
  10  an E01 onto a disk through the worker: the disk gets the same bytes
  11  refusals: FAT32 with parts of 4 GiB, a name already taken, too little room (nothing written)
  12  qcow2 to E01 (only with -Qemu): by way of a raw working file, the same disk inside
  13  Stop while packing (a 768 MiB file): the half E01 is deleted, the source is kept
  14  the progress an E01 program prints (with a decimal; ewfexport's on stderr) is read
#>
param([Parameter(Mandatory = $true)][string]$Work, [Parameter(Mandatory = $true)][string]$Ewf,
      [Parameter(Mandatory = $true)][string]$Bin, [Parameter(Mandatory = $true)][string]$NtfsBin, [string]$Qemu = '')
$ErrorActionPreference = 'Stop'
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
    $j = @{ OldNumber = -1; NewNumber = -1; CopiesRoot = $copies; Bin = $Bin; NtfsBin = $NtfsBin; Qemu = $Qemu; EwfBin = $Ewf; StatusPath = $st; StopPath = $stop
            FakeJson = $fake; FakeVolumes = $fakeVol; TimeoutSec = 0; Fresh = $true }
    foreach ($k in $more.Keys) { $j[$k] = $more[$k] }
    return $j
}
function Export-Raw([string]$e01, [string]$name) {
    # the disk inside an E01, made raw by ewfexport itself, run from here (an independent read: not the worker's)
    $base = Join-Path $w $name
    foreach ($x in @('.raw', '.raw.info')) { if (Test-Path -LiteralPath ($base + $x)) { Remove-Item -LiteralPath ($base + $x) -Force } }
    [void](Invoke-EfNative (Join-Path $Ewf 'ewfexport.exe') @('-u', '-q', '-f', 'raw', '-t', (ConvertTo-EfMsysPath $base), (ConvertTo-EfMsysPath $e01)))
    return ($base + '.raw')
}
function Get-Left([string]$dir) { return @(Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'effigi-(working|unpacked)' } | ForEach-Object { $_.Name }) }

$w = Join-Path $Work ('effigi-e01-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Force -Path $w | Out-Null
Write-Host ('work: ' + $w)
$env:TEMP = $w; $env:TMP = $w
Set-EffigiEwf $Ewf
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
$diskSha = Get-Hash $disk; $diskMd5 = Get-Hash $disk 'MD5'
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

# ---- 1 names and first bytes
$tools = Get-EffigiEwfTools
Check ('1a the four E01 programs are found in ' + $tools.Dir) ([bool]$tools.Ok)
Check '1b formats by name: .E01 and .Ex01 (any case); .E02 is a part, not an image' ((Get-EfImageFormat 'a.E01') -eq 'e01' -and (Get-EfImageFormat 'a.e01') -eq 'e01' -and (Get-EfImageFormat 'b.Ex01') -eq 'ex01' -and (Get-EfImageFormat 'a.E02') -eq '')
$txt = Join-Path $w 'fake.E01'; [IO.File]::WriteAllText($txt, ('this is not an evidence file ' * 40))
$i = Get-EffigiImageInfo $txt
Check ('1c a text file named .E01 is refused: ' + $i.Message) (-not $i.Ok -and $i.Message -match 'does not start as an E01')
$s = Get-EffigiImageSource -Path $txt
Check '1d ... also as a From image' ($s -is [string] -and $s -match 'does not start as an E01')
$l01 = Join-Path $w 'files.img'; [IO.File]::WriteAllBytes($l01, [byte[]](@(0x4C, 0x56, 0x46, 0x09, 0x0D, 0x0A, 0xFF, 0x00) + (1..600 | ForEach-Object { 0 })))
$i = Get-EffigiImageInfo $l01
Check ('1e a logical evidence file (L01 header) is refused, whatever its name: ' + $i.Message) (-not $i.Ok -and $i.Message -match 'logical evidence file')
Check '1f a plain raw file has no E01 header' ((Get-EfHeaderKind $disk) -eq '' -and (Get-EfSourceFormat $disk) -eq 'img')

# ---- 2 paths and arguments
Check ('2a C:\ path to /cygdrive: ' + (ConvertTo-EfMsysPath 'D:\a b\c.E01')) ((ConvertTo-EfMsysPath 'D:\a b\c.E01') -eq '/cygdrive/d/a b/c.E01' -and (ConvertTo-EfMsysPath '\\server\share\x.E01') -eq '')
$al = Get-EffigiEwfPackArgs -From 'D:\x\in.img' -To 'D:\out\my case.E01' -Opt @{ Compression = 'best'; SegmentBytes = 681574400; Case = 'A "quoted" case'; Evidence = ''; Examiner = 'Kari'; Description = ''; Notes = "line one`r`nline two" }
Check ('2b packing arguments: ' + $al) ($al -match '-f encase6 ' -and $al -match '-c deflate:best ' -and $al -match '-S 681574400 ' -and $al -match "-C ""A 'quoted' case"" " -and $al -match '-E "" ' -and $al -match '-N "line one / line two" ' -and $al -match '-t "/cygdrive/d/out/my case" "/cygdrive/d/x/in.img"$')
Check '2c an Ex01 is written as encase7-v2; a wrong compression word falls back to fast' ((Get-EffigiEwfPackArgs -From 'D:\a.img' -To 'D:\b.Ex01' -Opt @{ Compression = 'zip' }) -match '-f encase7-v2 -c deflate:fast ')

# ---- 3 .img to E01 through the worker
$e01 = Join-Path $imgDir 'case7.E01'
$ewfOpt = @{ Compression = 'fast'; SegmentBytes = 1048576; Case = 'CASE-2026-17'; Evidence = 'EV-3'; Examiner = 'Kari Nordmann'; Description = 'Laptop disk, "front desk"' }
$s3 = Start-Worker (New-Job @{ OldImage = $src; NewImage = $e01; Notes = "Handed in by the owner.`r`nSeal 4411."; Ewf = $ewfOpt }) 'job3'
Check ('3a .img to E01: ' + $s3.State + ' - ' + $s3.Message) ($s3.State -eq 'done')
$parts = @(Get-EffigiEwfSegments $e01)
Check ('3b in parts of 1 MiB: ' + $parts.Count + ' files, the first ' + [IO.Path]::GetFileName([string]$parts[0])) ($parts.Count -ge 3 -and (Get-EfHeaderKind $parts[0]) -eq 'e01')
$inf = Get-EffigiEwfInfo $e01
Check ('3c the four boxes and the notes are inside: ' + $inf.Case + ' | ' + $inf.Evidence + ' | ' + $inf.Examiner + ' | ' + $inf.Description + ' | ' + $inf.Notes) ($inf.Case -eq 'CASE-2026-17' -and $inf.Evidence -eq 'EV-3' -and $inf.Examiner -eq 'Kari Nordmann' -and $inf.Description -eq "Laptop disk, 'front desk'" -and $inf.Notes -eq 'Handed in by the owner. / Seal 4411.')
Check ('3d the MD5 inside is the source''s: ' + $inf.Md5) ($inf.Md5 -eq $diskMd5 -and $inf.DiskSize -eq $size)
$rep = $parts[0] + '.effigi-e01.txt'
$rt = ''; if (Test-Path -LiteralPath $rep) { $rt = [IO.File]::ReadAllText($rep) }
Check '3e the report beside the E01 has the SHA-256 of the source, the MD5, the case number and the tool lines' ($rt -match [regex]::Escape($diskSha) -and $rt -match [regex]::Escape($diskMd5) -and $rt -match 'CASE-2026-17' -and $rt -match 'ewfacquire 2026' -and $rt -match 'stores MD5 alone')
Check '3f the source is unchanged, and no working file is left' ((Get-Hash $src) -eq $diskSha -and (Get-Left $imgDir).Count -eq 0)
Check '3g the steps say packed and checked' (@($s3.Steps | Where-Object { $_.Step -match 'Packed into E01' -and $_.Ok }).Count -eq 1 -and @($s3.Steps | Where-Object { $_.Step -match 'Checked the E01' -and $_.Ok }).Count -eq 1)

# ---- 4 the E01 as a From image
$d = Get-EffigiImageSource -Path $e01
$t0 = Read-EffigiTable -Target $disk -Size $size
Check ('4a the E01 as From: a disk of ' + $(if ($d -is [string]) { $d } else { [string]$d.Size + ' bytes, ' + @($d.Partitions).Count + ' partition(s), ' + $d.Style })) ($d -isnot [string] -and $d.Size -eq $size -and $d.EwfFormat -eq 'e01' -and $d.WholeOnly -and @($d.Partitions).Count -eq @($t0.Partitions).Count -and $d.Partitions[0].Offset -eq $t0.Partitions[0].Offset)
$a = Read-EfBytes $e01 131072 4096; $b = New-Object byte[] 4096; $rf = [IO.File]::OpenRead($disk); $rf.Position = 131072; [void]$rf.Read($b, 0, 4096); $rf.Close()
Check '4b bytes read out of the E01 are the source''s' ([BitConverter]::ToString($a) -eq [BitConverter]::ToString($b))
$ren = Join-Path $imgDir 'renamed.img'; Copy-Item -LiteralPath (Join-Path $imgDir 'case7.E01') -Destination $ren
Check '4c the first part under the name .img is still known as an E01 (by its bytes)' ((Get-EfSourceFormat $ren) -eq 'e01' -and (Get-EffigiImageInfo $ren).Format -eq 'e01')
Remove-Item -LiteralPath $ren -Force
$found = @(Find-EffigiImages -Volumes $vols | Where-Object { $_.Format -eq 'e01' })
Check ('4d the image list shows the E01 once, with the size of the disk inside: ' + $found.Count) ($found.Count -eq 1 -and $found[0].DiskSize -eq $size -and -not $found[0].Why)

# ---- 5 E01 to .img through the worker
$back = Join-Path $imgDir 'back.img'
$s5 = Start-Worker (New-Job @{ OldImage = $e01; NewImage = $back }) 'job5'
Check ('5a E01 to .img: ' + $s5.State + ' - ' + $s5.Message) ($s5.State -eq 'done')
Check '5b the result is the source, byte for byte' ((Test-Path -LiteralPath $back) -and (Get-Hash $back) -eq $diskSha)
Check ('5c the raw working file is deleted: ' + ((Get-Left $imgDir) -join ', ')) ((Get-Left $imgDir).Count -eq 0)

# ---- 6 a part missing
$mdir = Join-Path $VolOf['E'].Root 'missing'; New-Item -ItemType Directory -Force -Path $mdir | Out-Null
Copy-Item -LiteralPath $parts[0] -Destination $mdir; Copy-Item -LiteralPath $parts[1] -Destination $mdir
$s6 = Start-Worker (New-Job @{ OldImage = (Join-Path $mdir 'case7.E01'); NewImage = (Join-Path $imgDir 'from-missing.img') }) 'job6'
Check ('6a a part missing: ' + $s6.State + ' - ' + $s6.Message) ($s6.State -eq 'failed' -and $s6.Message -match 'a part of this E01 is missing')
Check '6b nothing left behind' (-not (Test-Path -LiteralPath (Join-Path $imgDir 'from-missing.img')) -and (Get-Left $mdir).Count -eq 0 -and (Get-Left $imgDir).Count -eq 0)

# ---- 7 a damaged E01
$ddir = Join-Path $VolOf['E'].Root 'damaged'; New-Item -ItemType Directory -Force -Path $ddir | Out-Null
foreach ($p in $parts) { Copy-Item -LiteralPath $p -Destination $ddir }
$victim = Join-Path $ddir ([IO.Path]::GetFileName([string]$parts[1]))
$vf = [IO.File]::Open($victim, 'Open', 'ReadWrite'); $vf.Position = 500000; $x = $vf.ReadByte(); $vf.Position = 500000; $vf.WriteByte([byte]($x -bxor 0xFF)); $vf.Close()
$s7 = Start-Worker (New-Job @{ OldImage = (Join-Path $ddir 'case7.E01'); NewImage = (Join-Path $imgDir 'from-damaged.img') }) 'job7'
Check ('7a a damaged E01: ' + $s7.State + ' - ' + $s7.Message) ($s7.State -eq 'failed' -and $s7.Message -match 'damaged|could not be unpacked')
Check '7b nothing left behind' (-not (Test-Path -LiteralPath (Join-Path $imgDir 'from-damaged.img')) -and (Get-Left $ddir).Count -eq 0 -and (Get-Left $imgDir).Count -eq 0)

# ... and one that stores no MD5 to check against (as other programs may make): its "hash" and "digest" sections get a
# name libewf does not know, with the checksum of the section's head made right again
function Get-Adler32([byte[]]$b, [int]$at, [int]$count) {
    $lo = [long]1; $hi = [long]0
    for ($k = $at; $k -lt $at + $count; $k++) { $lo = ($lo + $b[$k]) % 65521; $hi = ($hi + $lo) % 65521 }
    return [uint32]($hi * 65536 + $lo)
}
$last = Join-Path $ddir ([IO.Path]::GetFileName([string]$parts[$parts.Count - 1]))
$lb = [IO.File]::ReadAllBytes($last)
$at = [BitConverter]::ToInt32($lb, 13 + 16)
$heads = @(13)
while ($at -gt $heads[-1] -and $at + 76 -le $lb.Length) { $heads += $at; $at = [int][BitConverter]::ToInt64($lb, $at + 16) }
foreach ($h in $heads) {
    $type = [Text.Encoding]::ASCII.GetString($lb, $h, 16).Trim([char]0)
    if ($type -in @('hash', 'digest')) { $lb[$h] = [byte][char]'x'; [BitConverter]::GetBytes((Get-Adler32 $lb $h 72)).CopyTo($lb, $h + 72) }
}
[IO.File]::WriteAllBytes($last, $lb)
$di = Get-EffigiEwfInfo (Join-Path $ddir 'case7.E01')
Check ('7c a damaged E01 without an MD5 inside: ' + $di.DiskSize + ' bytes, MD5 "' + $di.Md5 + '"') ($di.DiskSize -eq $size -and $di.Md5 -eq '')
$s7 = Start-Worker (New-Job @{ OldImage = (Join-Path $ddir 'case7.E01'); NewImage = (Join-Path $imgDir 'from-damaged.img') }) 'job7d'
Check ('7d ... is refused too: ' + $s7.State + ' - ' + $s7.Message) ($s7.State -eq 'failed' -and $s7.Message -match 'the E01 is damaged: some of its blocks fail their own checksum')
Check '7e nothing left behind' (-not (Test-Path -LiteralPath (Join-Path $imgDir 'from-damaged.img')) -and (Get-Left $ddir).Count -eq 0 -and (Get-Left $imgDir).Count -eq 0)
$said = ''; try { [void](Read-EfEwfBytes (Join-Path $ddir 'case7.E01') 0 ([int]$size)) } catch { $said = $_.Exception.Message }
Check ('7f ... nor are its bytes: ' + $said) ($said -match 'is damaged')
Check '7g ewfacquire that could not read all of its source is not taken at its word; one that could, is' ((Get-EfEwfSaid "Errors reading device:`n`ttotal number: 1`newfacquire: SUCCESS").Bad -and -not (Get-EfEwfSaid "Status: at 8.3%`newfacquire: SUCCESS").Bad)

# ---- 8 Ex01
$ex = Join-Path $imgDir 'case7x.Ex01'
$s8 = Start-Worker (New-Job @{ OldImage = $src; NewImage = $ex; Ewf = @{ Compression = 'best'; SegmentBytes = $script:EfEwfOneFile } }) 'job8'
Check ('8a .img to Ex01: ' + $s8.State + ' - ' + $s8.Message) ($s8.State -eq 'done' -and $s8.Message -match 'experimental')
$xp = @(Get-EffigiEwfSegments $ex)
Check ('8b one file with the Ex01 header: ' + $xp.Count) ($xp.Count -eq 1 -and (Get-EfHeaderKind $xp[0]) -eq 'ex01')
Check '8c read back by ewfexport from here: the same disk' ((Get-Hash (Export-Raw $xp[0] 'ex-check')) -eq $diskSha)
$xi = Get-EffigiEwfInfo $xp[0]
Check '8d empty boxes stay empty inside (no filler words)' ($xi.Ok -and -not $xi.Case -and -not $xi.Examiner -and -not $xi.Notes)

# ---- 9 a disk to E01, every byte
$de = Join-Path $imgDir 'disk1.E01'
$s9 = Start-Worker (New-Job @{ OldNumber = 1; NewImage = $de; EveryByte = $true; Phase = 'copy'; Notes = 'Disk job'; Ewf = @{ Compression = 'fast'; SegmentBytes = 2147483648; Case = 'CASE-9' } }) 'job9'
Check ('9a disk to E01: ' + $s9.State + ' - ' + $s9.Message) ($s9.State -eq 'done')
$dp = @(Get-EffigiEwfSegments $de)
Check '9b the E01 holds the disk (read back by ewfexport from here)' ($dp.Count -ge 1 -and (Get-Hash (Export-Raw $dp[0] 'disk-check')) -eq $diskSha)
Check ('9c the raw working copy is deleted: ' + ((Get-Left $imgDir) -join ', ')) ((Get-Left $imgDir).Count -eq 0)
$cr = ''; if ($s9.Report -and (Test-Path -LiteralPath ([string]$s9.Report))) { $cr = [IO.File]::ReadAllText([string]$s9.Report) }
Check '9d the copy report has the E01 part, the case number and the same SHA-256 twice' ($cr -match 'THE E01 FILE' -and $cr -match 'CASE-9' -and ([regex]::Matches($cr, [regex]::Escape($diskSha), 'IgnoreCase')).Count -ge 2)
Check '9e a report sits beside the E01' ((Test-Path -LiteralPath ($dp[0] + '.effigi-e01.txt')) -and (Test-Path -LiteralPath ($dp[0] + '.effigi-report.txt')))

# ---- 10 an E01 onto a disk
$s10 = Start-Worker (New-Job @{ OldImage = $e01; NewNumber = 2; Phase = 'copy' }) 'job10'
Check ('10a E01 onto a disk: ' + $s10.State + ' - ' + $s10.Message) ($s10.State -eq 'done')
$nb = New-Object byte[] $size; $rf = [IO.File]::OpenRead((Join-Path $w 'new.img')); $n = 0; while ($n -lt $size) { $r = $rf.Read($nb, $n, [int]($size - $n)); if ($r -le 0) { break }; $n += $r }; $rf.Close()
$sha = [Security.Cryptography.SHA256]::Create(); $nh = ([BitConverter]::ToString($sha.ComputeHash($nb)) -replace '-', '').ToLowerInvariant()
Check '10b the disk''s first 24 MiB are the disk in the E01' ($nh -eq $diskSha)
Check ('10c the raw working file is deleted: ' + ((Get-Left $imgDir) -join ', ')) ((Get-Left $imgDir).Count -eq 0 -and (Get-Left $copies).Count -eq 0)

# ---- 11 refusals
$o = [pscustomobject]@{ Number = -2; ImageFile = $src; Size = $size }
$r1 = @(Test-EffigiImageTarget -Old $o -Path (Join-Path $VolOf['F'].Root 'x.E01') -Volumes $vols -AnyFormat -SegmentBytes 4294967296)
$r2 = @(Test-EffigiImageTarget -Old $o -Path (Join-Path $VolOf['F'].Root 'x.E01') -Volumes $vols -AnyFormat -SegmentBytes 2147483648)
Check ('11a FAT32: parts of 4 GiB refused, 2 GiB taken: ' + ($r1 -join ' ')) ($r1.Count -eq 1 -and $r1[0] -match 'FAT32' -and $r2.Count -eq 0)
$r3 = @(Test-EffigiImageTarget -Old $o -Path $e01 -Volumes $vols -AnyFormat -SegmentBytes 2147483648)
Check ('11b a name already taken: ' + ($r3 -join ' ')) (($r3 -join ' ') -match 'already there')
$r4 = @(Test-EffigiImageTarget -Old $o -Path (Join-Path $imgDir 'y.E02') -Volumes $vols -AnyFormat)
Check ('11c a result cannot end in .E02: ' + ($r4 -join ' ')) (($r4 -join ' ') -match 'must end in')
$tiny = Join-Path $VolOf['H'].Root 'tiny.E01'
$s11 = Start-Worker (New-Job @{ OldImage = $src; NewImage = $tiny; Ewf = @{ Compression = 'none' } }) 'job11'
Check ('11d too little room: ' + $s11.State + ' - ' + $s11.Message) ($s11.State -eq 'failed' -and $s11.Message -match 'Too little room' -and @(Get-EffigiEwfSegments $tiny).Count -eq 0)

# ---- 12 qcow2 to E01
if ($Qemu) {
    $qc = Join-Path $imgDir 'vm.qcow2'
    & $Qemu convert -f raw -O qcow2 $disk $qc 2>&1 | Out-Null
    $qe = Join-Path $imgDir 'vm.E01'
    $s12 = Start-Worker (New-Job @{ OldImage = $qc; NewImage = $qe; Ewf = @{ Compression = 'fast' } }) 'job12'
    Check ('12a qcow2 to E01: ' + $s12.State + ' - ' + $s12.Message) ($s12.State -eq 'done')
    $qp = @(Get-EffigiEwfSegments $qe)
    Check '12b the E01 holds the disk; the working file is deleted' ($qp.Count -ge 1 -and (Get-Hash (Export-Raw $qp[0] 'qcow-check')) -eq $diskSha -and (Get-Left $imgDir).Count -eq 0)
} else { Write-Host 'SKIP 12 qcow2 to E01 (no -Qemu given)' }

# ---- 13 Stop while packing: a raw file big enough that the pack takes seconds (768 MiB of random bytes, best
# compression). The half E01 is deleted, the source is kept, nothing is left behind.
$big = Join-Path $imgDir 'big.img'
$fs = [IO.File]::Create($big); try { $blk = New-Object byte[] 1048576; for ($i = 0; $i -lt 768; $i++) { $rng.NextBytes($blk); $fs.Write($blk, 0, $blk.Length) } } finally { $fs.Close() }
$be = Join-Path $imgDir 'big.E01'
$jf = Join-Path $w 'job13.json'
foreach ($x in @($st, $stop)) { if (Test-Path -LiteralPath $x) { Remove-Item -LiteralPath $x -Force } }
[IO.File]::WriteAllText($jf, ((New-Job @{ OldImage = $big; NewImage = $be; Ewf = @{ Compression = 'best'; SegmentBytes = 2147483648 } }) | ConvertTo-Json -Depth 4), (New-Object Text.ASCIIEncoding))
$p13 = Start-Process -FilePath (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $worker + '"'), '-Job', ('"' + $jf + '"')) -WindowStyle Hidden -PassThru
$asked = ''; $until = (Get-Date).AddSeconds(300)
while (-not $p13.HasExited -and (Get-Date) -lt $until) {
    Start-Sleep -Milliseconds 100
    if ($asked) { continue }
    $ph = ''; try { $ph = [string](Get-Content -LiteralPath $st -Raw | ConvertFrom-Json).Phase } catch { }
    if ($ph -like 'Packing*' -and @(Get-EffigiEwfSegments $be).Count) { [IO.File]::WriteAllText($stop, 'stop'); $asked = $ph }
}
if (-not $p13.HasExited) { try { Stop-Process -Id $p13.Id -Force } catch { } }
$s13 = [pscustomobject]@{ State = 'no status'; Message = '' }; try { $s13 = Get-Content -LiteralPath $st -Raw | ConvertFrom-Json } catch { }
Check ('13a Stop asked while "' + $asked + '": ' + $s13.State + ' - ' + $s13.Message) ($asked -and $s13.State -eq 'stopped' -and $s13.Message -match 'Stopped while packing')
Check '13b the half E01 is deleted' (@(Get-EffigiEwfSegments $be).Count -eq 0)
Check ('13c the source is kept whole; nothing is left behind: ' + ((Get-Left $imgDir) -join ', ')) ((Test-Path -LiteralPath $big) -and (Get-Item -LiteralPath $big).Length -eq 768MB -and (Get-Left $imgDir).Count -eq 0)
Remove-Item -LiteralPath $big -Force -ErrorAction SilentlyContinue

# ---- 14 the progress
$pb = Join-Path $w 'pct'
Check '14a no output yet: 0' ((Read-EffigiEwfPct $pb) -eq 0)
[IO.File]::WriteAllText(($pb + '.out.txt'), "Status: at 0%.`nStatus: at 8.3%.`nStatus: at 41.7%.`n        acquired 41 MiB`n")
[IO.File]::WriteAllText(($pb + '.err.txt'), '')
Check ('14b ewfacquire, with a decimal: ' + (Read-EffigiEwfPct $pb)) ([math]::Abs((Read-EffigiEwfPct $pb) - 41.7) -lt 0.01)
[IO.File]::WriteAllText(($pb + '.out.txt'), "ewfexport 20260924`n")
[IO.File]::WriteAllText(($pb + '.err.txt'), "Status: at 12.5%.`nStatus: at 63%.`n")
Check ('14c ewfexport, on stderr: ' + (Read-EffigiEwfPct $pb)) ((Read-EffigiEwfPct $pb) -eq 63)

Write-Host ''
Write-Host ($(if ($script:fails) { 'FAILED: ' + $script:fails } else { 'ALL PASSED' }))
exit $script:fails
