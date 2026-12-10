<#
  tests\effigi\test-effigi-clonezilla-write.ps1 - checks Effigi's Clonezilla WRITER (10 Dec 2026: 2540B step 6; answers
  2550A NTFS used blocks only, everything else whole as dd; 2551A zstd; 2552B one file, split at 4 GB only on FAT32;
  2553B the full set of small files). A raw disk file becomes a Clonezilla image folder, which is read back with Effigi's
  own reader (every checksum) and compared with the raw copy.
  EXPERIMENTAL: no real Clonezilla has restored a folder written here. The hand check against the real partclone (WSL)
  is NOT part of this suite. On IMAGE FILES only (Get-EffigiVolumes -FakeJson); no window is shown (the worker runs hidden).
  Usage:  & '<repo>\tests\effigi\test-effigi-clonezilla-write.ps1' -Work '<scratch folder>' -Pack '<folder with zstd.exe and
                xz.exe>' -Bin '<folder with ddrescue.exe, sgdisk64.exe>' -NtfsBin '<ntfs-3g tools (mkntfs, ntfscp)>'
  Exit code = number of failures. ASCII only.

   1  the $Bitmap of a real NTFS volume (made by mkntfs): every cluster it calls free holds the fill byte
   2  a GPT disk written: the files and their names, the parts (NTFS used only, the rest dd), the disk size read back
   3  the folder read back and compared; the disk rebuilt from it equals the original where it was saved
   4  split into parts (a small split size): names .aa .ab, read back
   5  a flipped byte in a packed image is found
   6  refusals: the folder is there, no partition table, no zstd.exe, a stop (the half folder is deleted)
   7  through the worker: a raw image to name.clonezilla (one file each, and the FAT32 volume's .aa), working files deleted
   8  an MBR (DOS) disk: the mbr, the hidden data, the table
#>
param([Parameter(Mandatory = $true)][string]$Work, [Parameter(Mandatory = $true)][string]$Pack,
      [Parameter(Mandatory = $true)][string]$Bin, [Parameter(Mandatory = $true)][string]$NtfsBin)
$ErrorActionPreference = 'Stop'
$env:IANITOR_TEST_OFFSCREEN = '1'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$worker = Join-Path $repo 'owntools\IanitorEffigiWorker.ps1'
. (Join-Path $repo 'owntools\IanitorEffigi.ps1')
$script:fails = 0
function Check([string]$what, [bool]$ok) { if ($ok) { Write-Host ('PASS ' + $what) } else { Write-Host ('FAIL ' + $what) -ForegroundColor Red; $script:fails++ } }
function New-Img([string]$p, [long]$size, [int]$fill = -1) {
    $fs = [IO.File]::Create($p)
    try {
        if ($fill -lt 0) { $fs.SetLength($size); return }
        $b = New-Object byte[] (1MB); for ($i = 0; $i -lt $b.Length; $i++) { $b[$i] = [byte]$fill }
        $left = $size; while ($left -gt 0) { $c = [int][math]::Min([long]$b.Length, $left); $fs.Write($b, 0, $c); $left -= $c }
    } finally { $fs.Close() }
}
function Put-Bytes([string]$img, [long]$off, [byte[]]$b) { $fs = [IO.File]::Open($img, 'Open', 'ReadWrite'); try { $fs.Position = $off; $fs.Write($b, 0, $b.Length) } finally { $fs.Close() } }
function Put-File([string]$img, [long]$off, [string]$src) {
    $o = [IO.File]::Open($img, 'Open', 'ReadWrite'); $i = [IO.File]::OpenRead($src)
    try { $o.Position = $off; $i.CopyTo($o) } finally { $i.Close(); $o.Close() }
}
function Get-RangeHash([string]$p, [long]$off, [long]$len) {
    $fs = [IO.File]::Open($p, 'Open', 'Read', 'ReadWrite'); $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $fs.Position = $off; $buf = New-Object byte[] (4MB); $left = $len
        while ($left -gt 0) { $n = $fs.Read($buf, 0, [int][math]::Min([long]$buf.Length, $left)); if ($n -le 0) { break }; [void]$sha.TransformBlock($buf, 0, $n, $null, 0); $left -= $n }
        [void]$sha.TransformFinalBlock((New-Object byte[] 0), 0, 0)
        return [BitConverter]::ToString($sha.Hash)
    } finally { $fs.Close() }
}
function Nat([string]$exe, [string[]]$a, [string]$dir = '') { return (Invoke-EfNative (Join-Path $NtfsBin $exe) $a $dir) }
function Sg([string[]]$a, [string]$img) { return (Invoke-EfNative (Join-Path $Bin 'sgdisk64.exe') ($a + @(Split-Path -Leaf $img)) (Split-Path -Parent $img)) }
function Start-Worker([hashtable]$job, [string]$name) {
    $jf = Join-Path $w ($name + '.json')
    foreach ($x in @($st, $stop)) { if (Test-Path -LiteralPath $x) { Remove-Item -LiteralPath $x -Force } }
    [IO.File]::WriteAllText($jf, ($job | ConvertTo-Json -Depth 4), (New-Object Text.ASCIIEncoding))
    $p = Start-Process -FilePath (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $worker + '"'), '-Job', ('"' + $jf + '"')) -WindowStyle Hidden -PassThru
    $p.WaitForExit()
    try { return (Get-Content -LiteralPath $st -Raw | ConvertFrom-Json) } catch { return [pscustomobject]@{ State = 'no status'; Message = '' } }
}
function New-Job([hashtable]$more) {
    $j = @{ OldNumber = -1; NewNumber = -1; CopiesRoot = $copies; Bin = $Bin; NtfsBin = $NtfsBin; PackBin = $Pack; StatusPath = $st; StopPath = $stop
            FakeJson = $fake; FakeVolumes = $fakeVol; TimeoutSec = 0; Fresh = $true }
    foreach ($k in $more.Keys) { $j[$k] = $more[$k] }
    return $j
}
function Get-Left([string]$dir) { return @(Get-ChildItem -LiteralPath $dir -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'effigi-(working|unpacked|join)' } | ForEach-Object { $_.Name }) }
function Test-Rebuilt([string]$what, [string]$a, [string]$b, [long]$off, [long]$len) {
    Check $what ((Get-RangeHash $a $off $len) -eq (Get-RangeHash $b $off $len))
}

$w = Join-Path $Work ('effigi-cz-write-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Force -Path $w | Out-Null
Write-Host ('work: ' + $w)
$env:TEMP = $w; $env:TMP = $w
Set-EffigiPack $Pack
$MiB = [long]1MB

# ---- the test disk: GPT, p1 NTFS 20 MiB (free space 0xAA, one 3 MiB file), p2 8 MiB of random data
$old = Join-Path $w 'old.img'; New-Img $old (40 * $MiB)
$x = Sg @('-o', '-n', '1:2048:+20M', '-t', '1:0700', '-c', '1:Basic data partition', '-n', ('2:' + (24 * 2048) + ':+8M'), '-t', '2:8300', '-c', '2:Linux data') $old
if ($x.Code -ne 0) { throw ('sgdisk could not make old.img: ' + $x.Text) }
$t0 = Read-EffigiTable -Target $old -Size (Get-Item $old).Length
$p = @{}; foreach ($q in $t0.Partitions) { $p[$q.Index] = $q }
$mk = Join-Path $w 'mk-data.img'; New-Img $mk $p[1].Size 0xAA
$x = Nat 'mkntfs.exe' @('-F', '-Q', '-q', '-L', 'DATA', '-p', [string]($p[1].Offset / 512), 'mk-data.img') $w
if ($x.Code -ne 0) { throw ('mkntfs failed: ' + $x.Text) }
$rnd = New-Object Random 2550
$tf = Join-Path $w 'test1.bin'; $b = New-Object byte[] (3MB); $rnd.NextBytes($b); [IO.File]::WriteAllBytes($tf, $b)
$x = Nat 'ntfscp.exe' @('-f', '-q', 'mk-data.img', 'test1.bin', 'test1.bin') $w
if ($x.Code -ne 0) { throw ('ntfscp failed: ' + $x.Text) }
Put-File $old $p[1].Offset $mk; Remove-Item -LiteralPath $mk -Force
$p2 = New-Object byte[] ([int]$p[2].Size); $rnd.NextBytes($p2); Put-Bytes $old $p[2].Offset $p2
$oldSize = (Get-Item $old).Length
$oldHash = Get-RangeHash $old 0 $oldSize

# ---- 1 the $Bitmap
$bm = Get-EfCzNtfsBitmap -Target $old -Offset ([long]$p[1].Offset) -Sector 512
Check ('1a the bitmap is read: ' + $bm.Message) ($bm.Ok -and $bm.Bits.Length -eq [long][Math]::Ceiling($bm.Clusters / 8.0) -and $bm.ClusterSize -ge 512)
$runs = Get-EfCzRuns $bm.Bits $bm.Clusters
Check ('1b some clusters are used, some free: ' + $runs.Used + ' of ' + $bm.Clusters) ($runs.Used -gt 10 -and $runs.Used -lt $bm.Clusters)
$cs = [int]$bm.ClusterSize; $bad = 0; $nfree = 0
$fs1 = [IO.File]::OpenRead($old); $cbuf = New-Object byte[] $cs; $latin = [Text.Encoding]::GetEncoding(28591)
try {
    for ($c = [long]0; $c -lt $bm.Clusters; $c++) {
        if (($bm.Bits[[int][Math]::Floor($c / 8)] -shr [int]($c % 8)) -band 1) { continue }
        $nfree++
        [void]$fs1.Seek([long]$p[1].Offset + $c * $cs, [IO.SeekOrigin]::Begin); [void]$fs1.Read($cbuf, 0, $cs)
        if ($latin.GetString($cbuf) -notmatch '^\xAA+$') { $bad++ }
    }
} finally { $fs1.Close() }
Check ('1c every cluster the bitmap calls free still holds the fill byte (' + $nfree + ' free clusters, ' + $bad + ' wrong)') ($bad -eq 0 -and $nfree -gt 100)
$bm2 = Get-EfCzNtfsBitmap -Target $old -Offset ([long]$p[2].Offset) -Sector 512
Check ('1d random data is not NTFS: ' + $bm2.Message) (-not $bm2.Ok)

# ---- 2 a GPT disk written
$czA = Join-Path $w 'a.clonezilla'
$wa = Invoke-EffigiCzWrite -Raw $old -To $czA -Level 'fast' -Sector 512
Check ('2a written: ' + $wa.Message + ' ' + (($wa.Lines | Select-Object -First 1))) ($wa.Ok -and (Test-Path -LiteralPath $czA -PathType Container))
$names = @(Get-ChildItem -LiteralPath $czA -File | ForEach-Object { $_.Name })
$want = @('sda1.ntfs-ptcl-img.zst', 'sda2.dd-ptcl-img.zst', 'sda-pt.sf', 'sda-pt.parted', 'sda-gpt-1st', 'sda-gpt-2nd', 'parts', 'disk', 'dev-fs.list', 'blkdev.list', 'blkid.list', 'clonezilla-img', 'Info-saved-by-cmd.txt')
$miss = @($want | Where-Object { $names -cnotcontains $_ })
Check ('2b the files of the folder: ' + ($names -join ', ')) ($miss.Count -eq 0 -and $names.Count -eq $want.Count)
$pa = @($wa.Parts)
Check ('2c the NTFS image holds the used clusters only, the other partition every block: ' + (($pa | ForEach-Object { $_.Dev + ' ' + $_.Fs + ' ' + $_.Used + '/' + $_.Total }) -join '; ')) ($pa.Count -eq 2 -and $pa[0].Fs -eq 'ntfs' -and $pa[0].Used -lt $pa[0].Total -and $pa[0].Used -eq $runs.Used -and $pa[1].Fs -eq 'dd' -and $pa[1].Used -eq $pa[1].Total)
$ci = Get-EffigiCzInfo $czA
Check ('2d the reader accepts the folder: ' + $ci.Message) ($ci.Ok -and $ci.Label -eq 'gpt' -and [long]$ci.DiskSize -eq $oldSize -and $ci.Parts.Count -eq 2)
$sf = [IO.File]::ReadAllText((Join-Path $czA 'sda-pt.sf'))
Check '2e the partition table dump is an sfdisk dump of the GPT' ($sf -match '(?m)^label: gpt' -and $sf -match '/dev/sda1 : start=\s*2048' -and $sf -match 'type=EBD0A0A2-B9E5-4433-87C0-68B6B72699C7' -and $sf -match '/dev/sda2')
Check '2f parts and disk name the partitions' (([IO.File]::ReadAllText((Join-Path $czA 'parts'))).Trim() -ceq 'sda1 sda2' -and ([IO.File]::ReadAllText((Join-Path $czA 'disk'))).Trim() -ceq 'sda')
Check '2g the folder takes far less than the disk' (([long]$wa.Bytes) -lt ($oldSize / 2))
Check '2h the raw copy is unchanged' ((Get-RangeHash $old 0 $oldSize) -eq $oldHash)

# ---- 3 read back, rebuilt
$t3 = Test-EffigiCzWritten -Folder $czA -Raw $old -JoinDir $w
Check ('3a read back and compared: ' + $t3.Message + ' ' + ($t3.Lines -join ' | ')) ($t3.Ok)
$rb = Join-Path $w 'rebuilt.raw'
$bu = Invoke-EffigiCzBuild -Dir $czA -To $rb -JoinDir $w
Check ('3b the folder rebuilds as a raw disk: ' + $bu.Message) ($bu.Ok -and (Get-Item $rb).Length -eq $oldSize)
Test-Rebuilt '3c partition 2 (dd) is equal, byte for byte' $old $rb ([long]$p[2].Offset) ([long]$p[2].Size)
Test-Rebuilt '3d the first MiB (protective MBR, GPT, gap) is equal' $old $rb 0 $MiB
Test-Rebuilt '3e the last 33 sectors (the backup GPT) are equal' $old $rb ($oldSize - 33 * 512) (33 * 512)
$same = $true; $rs = [IO.File]::OpenRead($old); $rr = [IO.File]::OpenRead($rb); $sha = [Security.Cryptography.SHA256]::Create()
try {
    for ($i = 0; $i -lt $runs.Start.Count; $i++) {
        $len = [int]([long]$runs.Len[$i] * $cs); $a1 = New-Object byte[] $len; $a2 = New-Object byte[] $len
        $at = [long]$p[1].Offset + [long]$runs.Start[$i] * $cs
        [void]$rs.Seek($at, [IO.SeekOrigin]::Begin); [void]$rs.Read($a1, 0, $len); [void]$rr.Seek($at, [IO.SeekOrigin]::Begin); [void]$rr.Read($a2, 0, $len)
        if ([BitConverter]::ToString($sha.ComputeHash($a1)) -ne [BitConverter]::ToString($sha.ComputeHash($a2))) { $same = $false; break }
    }
} finally { $rs.Close(); $rr.Close() }
Check ('3f every used NTFS cluster is equal (' + $runs.Start.Count + ' runs)') $same
Remove-Item -LiteralPath $rb -Force

# ---- 4 split into parts
$czS = Join-Path $w 's.clonezilla'
$ws = Invoke-EffigiCzWrite -Raw $old -To $czS -Level 'normal' -Sector 512 -SplitBytes 1048576
$sn = @(Get-ChildItem -LiteralPath $czS -File | Where-Object { $_.Name -match '-ptcl-img' } | ForEach-Object { $_.Name })
Check ('4a split at 1 MiB: ' + $ws.Message + ' ' + ($sn -join ', ')) ($ws.Ok -and ($sn -ccontains 'sda2.dd-ptcl-img.zst.aa') -and ($sn -ccontains 'sda2.dd-ptcl-img.zst.ab') -and ($sn -ccontains 'sda1.ntfs-ptcl-img.zst.aa'))
$parts4 = @(Get-ChildItem -LiteralPath $czS -File | Where-Object { $_.Name -like 'sda2.dd-ptcl-img.zst.a?' } | Sort-Object Name)
Check ('4b every part but the last is exactly 1 MiB (' + $parts4.Count + ' parts)') ($parts4.Count -gt 2 -and @($parts4 | Where-Object { $_.Length -gt 1048576 }).Count -eq 0 -and @($parts4 | Where-Object { $_.Length -ne 1048576 }).Count -le 1)
$t4 = Test-EffigiCzWritten -Folder $czS -Raw $old -JoinDir $w
Check ('4c the split folder reads back and equals the raw copy: ' + $t4.Message) ($t4.Ok)

# ---- 5 a flipped byte
$czD = Join-Path $w 'd.clonezilla'; Copy-Item -LiteralPath $czA -Destination $czD -Recurse
$df = Join-Path $czD 'sda2.dd-ptcl-img.zst'; $db = [IO.File]::ReadAllBytes($df); $mid = [int]($db.Length / 2); $db[$mid] = [byte]($db[$mid] -bxor 0x55); [IO.File]::WriteAllBytes($df, $db)
$t5 = Test-EffigiCzWritten -Folder $czD -Raw $old -JoinDir $w
Check ('5a a flipped byte in a packed image is found: ' + $t5.Message) (-not $t5.Ok -and $t5.Message -match 'sda2')
$czE = Join-Path $w 'e.clonezilla'; Copy-Item -LiteralPath $czA -Destination $czE -Recurse
Put-Bytes $old ([long]$p[2].Offset + 4096) ([byte[]](1, 2, 3, 4))   # the raw copy now differs from the image
$t5b = Test-EffigiCzWritten -Folder $czE -Raw $old -JoinDir $w
Check ('5b an image that differs from the raw copy is found: ' + $t5b.Message) (-not $t5b.Ok -and $t5b.Message -match 'differs')
Put-Bytes $old ([long]$p[2].Offset + 4096) ([byte[]]$p2[4096..4099])
Check '5c the raw copy is put back' ((Get-RangeHash $old 0 $oldSize) -eq $oldHash)

# ---- 6 refusals
$x6 = Invoke-EffigiCzWrite -Raw $old -To $czA -Level 'fast'
Check ('6a the folder is there: ' + $x6.Message) (-not $x6.Ok -and $x6.Message -match 'already there')
$zero = Join-Path $w 'zero.img'; New-Img $zero (8 * $MiB)
$x6 = Invoke-EffigiCzWrite -Raw $zero -To (Join-Path $w 'z.clonezilla') -Level 'fast'
Check ('6b no partition table: ' + $x6.Message) (-not $x6.Ok -and $x6.Message -match 'partition table' -and -not (Test-Path -LiteralPath (Join-Path $w 'z.clonezilla')))
$empty = Join-Path $w 'nopack'; New-Item -ItemType Directory -Force -Path $empty | Out-Null
Set-EffigiPack $empty
$x6 = Invoke-EffigiCzWrite -Raw $old -To (Join-Path $w 'n.clonezilla') -Level 'fast'
Check ('6c no zstd.exe: ' + $x6.Message) (-not $x6.Ok -and $x6.Message -match 'zstd\.exe is missing' -and -not (Test-Path -LiteralPath (Join-Path $w 'n.clonezilla')))
Set-EffigiPack $Pack
$x6 = Invoke-EffigiCzWrite -Raw $old -To (Join-Path $w 'stop.clonezilla') -Level 'fast' -ShouldStop { $true } -OnProgress { param($d) }
Check ('6d a stop deletes the half folder: ' + $x6.Message) ($x6.Stopped -and -not $x6.Ok -and -not (Test-Path -LiteralPath (Join-Path $w 'stop.clonezilla')))

# ---- 7 through the worker
$fake = Join-Path $w 'disks.json'; $fakeVol = Join-Path $w 'volumes.json'
New-Item -ItemType File -Path (Join-Path $w 'new.img') | Out-Null; $nf = [IO.File]::Open((Join-Path $w 'new.img'), 'Open', 'ReadWrite'); $nf.SetLength(64MB); $nf.Close()
@(@{ Number = 2; Model = 'New Disk SSD'; Serial = 'S5NEW987654'; Image = 'new.img' }) | ConvertTo-Json | Set-Content -LiteralPath $fake -Encoding Ascii
@(@{ Letter = 'E'; Label = 'Backup'; FileSystem = 'NTFS'; Size = 2TB; Free = 1TB; DiskNumbers = @(3); Root = 'vol-e' },
  @{ Letter = 'F'; Label = 'Stick'; FileSystem = 'FAT32'; Size = 64GB; Free = 32GB; DiskNumbers = @(4); Root = 'vol-f' }) | ConvertTo-Json | Set-Content -LiteralPath $fakeVol -Encoding Ascii
$vols = @(Get-EffigiVolumes -FakeJson $fakeVol); $VolOf = @{}; foreach ($v in $vols) { $VolOf[$v.Letter] = $v }
Check '6e the image-target check knows the .clonezilla ending, also on FAT32' ((@(Test-EffigiImageTarget -Old ([pscustomobject]@{ Number = -2; ImageFile = 'x.img'; Size = 1MB }) -Path (Join-Path $VolOf['F'].Root 'q.clonezilla') -Volumes $vols -AnyFormat) | Where-Object { $_ -match 'must end|FAT32' }).Count -eq 0)
$imgDir = Join-Path $VolOf['E'].Root 'Effigi images'; New-Item -ItemType Directory -Force -Path $imgDir | Out-Null
$imgF = Join-Path $VolOf['F'].Root 'Effigi images'; New-Item -ItemType Directory -Force -Path $imgF | Out-Null
$copies = Join-Path $w 'copies'; $st = Join-Path $w 'status.json'; $stop = Join-Path $w 'stop.flag'
$src7 = Join-Path $imgDir 'source.img'; Copy-Item -LiteralPath $old -Destination $src7
$out7 = Join-Path $imgDir 'case7.clonezilla'
$s7 = Start-Worker (New-Job @{ OldImage = $src7; NewImage = $out7; Pack = @{ Level = 'fast' } }) 'job7'
Check ('7a raw image to .clonezilla: ' + $s7.State + ' - ' + $s7.Message) ($s7.State -eq 'done')
$n7 = @(Get-ChildItem -LiteralPath $out7 -File -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
Check ('7b one file per image: ' + ($n7 -join ', ')) (($n7 -ccontains 'sda1.ntfs-ptcl-img.zst') -and ($n7 -ccontains 'sda2.dd-ptcl-img.zst') -and ($n7 -ccontains 'sda-pt.sf'))
$ci7 = Get-EffigiCzInfo $out7
Check ('7c the folder is a valid Clonezilla image of the same disk: ' + $ci7.Message) ($ci7.Ok -and [long]$ci7.DiskSize -eq $oldSize)
Check ('7d the source image is unchanged and nothing is left over: ' + ((Get-Left $imgDir) -join ', ')) ((Get-RangeHash $src7 0 $oldSize) -eq $oldHash -and (Get-Left $imgDir).Count -eq 0)
$out7f = Join-Path $imgF 'case7f.clonezilla'
$s7f = Start-Worker (New-Job @{ OldImage = $src7; NewImage = $out7f; Pack = @{ Level = 'fast' } }) 'job7f'
Check ('7e the same onto a FAT32 volume: ' + $s7f.State + ' - ' + $s7f.Message) ($s7f.State -eq 'done')
Check '7f on FAT32 the image files are split (.aa)' ((Test-Path -LiteralPath (Join-Path $out7f 'sda1.ntfs-ptcl-img.zst.aa')) -and (Test-Path -LiteralPath (Join-Path $out7f 'sda2.dd-ptcl-img.zst.aa')))
$s7x = Start-Worker (New-Job @{ OldImage = $src7; NewImage = $out7 }) 'job7x'
Check ('7g a name that is taken: ' + $s7x.State + ' - ' + $s7x.Message) ($s7x.State -eq 'failed' -and $s7x.Message -match 'already there')
$src7z = Join-Path $imgDir 'zero.img'; New-Img $src7z (8 * $MiB)
$s7z = Start-Worker (New-Job @{ OldImage = $src7z; NewImage = (Join-Path $imgDir 'zero.clonezilla') }) 'job7z'
Check ('7h a disk with no partition table fails in words: ' + $s7z.State + ' - ' + $s7z.Message) ($s7z.State -eq 'failed' -and $s7z.Message -match 'partition table' -and -not (Test-Path -LiteralPath (Join-Path $imgDir 'zero.clonezilla')) -and (Get-Left $imgDir).Count -eq 0)

# ---- 8 an MBR (DOS) disk
$dos = Join-Path $w 'dos.img'; New-Img $dos (20 * $MiB)
$mk8 = Join-Path $w 'mk8.img'; New-Img $mk8 (8 * $MiB) 0xAA
$x = Nat 'mkntfs.exe' @('-F', '-Q', '-q', '-L', 'DOSNTFS', '-p', '2048', 'mk8.img') $w
if ($x.Code -ne 0) { throw ('mkntfs failed: ' + $x.Text) }
$x = Nat 'ntfscp.exe' @('-f', '-q', 'mk8.img', 'test1.bin', 'test1.bin') $w
if ($x.Code -ne 0) { throw ('ntfscp failed: ' + $x.Text) }
Put-File $dos (2048 * 512) $mk8; Remove-Item -LiteralPath $mk8 -Force
$ext = New-Object byte[] (6 * $MiB); $rnd.NextBytes($ext); Put-Bytes $dos (12288 * 512) $ext
$hid = New-Object byte[] (2047 * 512); $rnd.NextBytes($hid); Put-Bytes $dos 512 $hid
$mbr = New-Object byte[] 512; $rnd.NextBytes($mbr)
for ($q = 440; $q -lt 510; $q++) { $mbr[$q] = 0 }
$mbr[440] = 0x78; $mbr[441] = 0x56; $mbr[442] = 0x34; $mbr[443] = 0x12   # the disk signature 0x12345678
$e1 = 446; $mbr[$e1] = 0x80; $mbr[$e1 + 4] = 0x07; [BitConverter]::GetBytes([uint32]2048).CopyTo($mbr, $e1 + 8); [BitConverter]::GetBytes([uint32]16384).CopyTo($mbr, $e1 + 12)
$e2 = 462; $mbr[$e2 + 4] = 0x83; [BitConverter]::GetBytes([uint32]12288).CopyTo($mbr, $e2 + 8); [BitConverter]::GetBytes([uint32]12288).CopyTo($mbr, $e2 + 12)
$mbr[510] = 0x55; $mbr[511] = 0xAA
Put-Bytes $dos 0 $mbr
$czM = Join-Path $w 'm.clonezilla'
$wm = Invoke-EffigiCzWrite -Raw $dos -To $czM -Level 'fast' -Sector 512
Check ('8a an MBR disk written: ' + $wm.Message + ' ' + (($wm.Lines -join ' | '))) ($wm.Ok)
$nm = @(Get-ChildItem -LiteralPath $czM -File | ForEach-Object { $_.Name })
Check ('8b mbr and hidden data are in the folder, no GPT files: ' + ($nm -join ', ')) (($nm -ccontains 'sda-mbr') -and ($nm -ccontains 'sda-hidden-data-after-mbr') -and -not ($nm -match 'gpt'))
$sfm = [IO.File]::ReadAllText((Join-Path $czM 'sda-pt.sf'))
Check '8c the dump says dos, bootable, the types' ($sfm -match '(?m)^label: dos' -and $sfm -match '(?m)^label-id: 0x12345678' -and $sfm -match 'type=7, bootable' -and $sfm -match 'type=83')
$cim = Get-EffigiCzInfo $czM
Check ('8d the reader accepts it: ' + $cim.Message) ($cim.Ok -and $cim.Label -eq 'dos' -and [long]$cim.DiskSize -eq (20 * $MiB))
$t8 = Test-EffigiCzWritten -Folder $czM -Raw $dos -JoinDir $w
Check ('8e read back and compared: ' + $t8.Message) ($t8.Ok)
$rb8 = Join-Path $w 'rebuilt8.raw'; $bu8 = Invoke-EffigiCzBuild -Dir $czM -To $rb8 -JoinDir $w
Test-Rebuilt '8f the first MiB (mbr and hidden data) is equal' $dos $rb8 0 $MiB
Test-Rebuilt '8g the second partition is equal' $dos $rb8 (12288 * 512) (12288 * 512)

Write-Host ''
Write-Host ('failures: ' + $script:fails + '   work: ' + $w)
exit $script:fails
