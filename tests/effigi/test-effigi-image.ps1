<#
  tests\effigi\test-effigi-image.ps1 - checks Effigi's image files (questions 1350-1357, 4 Dec 2026): a disk copied
  INTO an image file, an image written back to a disk, and image to image. On IMAGE FILES only: the "disks" are image
  files (Get-EffigiDisks -FakeJson) and the volumes are folders (Get-EffigiVolumes -FakeJson). Nothing needs
  elevation except section 12 (a VHDX attached as a disk), which runs only in an administrator PowerShell and says
  SKIP otherwise.
  Usage:  & '<repo>\tests\effigi\test-effigi-image.ps1' -Work '<scratch folder>' -Old '<old.img from test-effigi>'
                -Bin '<folder with ddrescue.exe, sgdisk64.exe>' -NtfsBin '<folder with the ntfs-3g tools>'
  -Old: test-effigi.ps1's GPT test disk (<its work folder>\old.img): EFI, MSR, NTFS "WINDOWS" whose free space is
  0xAA, NTFS recovery at the end. Exit code = number of failures. ASCII only.

  1  the proposed path (1351B): <volume>\Effigi images\<date> <model> <serial's last 6>.vhdx, " (2)" when taken
  2  refusals in plain words: FAT32 (1352A), a volume on the From disk, too little room, a wrong file name, a file
     already there, a folder on no volume, the From image itself; the stick's volume is allowed (1353B)
  3  the room an image takes: VHDX = its 32 MiB blocks, .img on NTFS = the copied bytes, .img elsewhere = the disk
  4  disk to .img: made, the From disk's size, sparse, every used area identical, free space not copied (zero), the
     disk ID unchanged and nothing moved (1354A), only the table check ran
  5  the worker refuses a volume with too little room, the From disk's own volume and FAT32, and makes no file
  6  Stop, then Go on: the same image file and the same copy folder (517A), and it finishes identical
  7  image to disk (1356A): the used areas identical on the disk, new disk ID, recovery partition at the end
  8  image to image (1357A): a .img into a second .img, byte for byte
  9  VHDX made by Windows at exactly the From disk's size (512 and 4096-byte sectors), no administrator needed
 10  the image list (1356A): the images in \Effigi images\ on every volume, with the size of the disk they hold
 11  a file that is not an image is refused as From
 12  ADMINISTRATOR ONLY: disk to VHDX (attached, copied, detached), the used areas identical when it is attached
     again read-only, then VHDX to disk
#>
param([Parameter(Mandatory = $true)][string]$Work, [Parameter(Mandatory = $true)][string]$Old,
      [Parameter(Mandatory = $true)][string]$Bin, [Parameter(Mandatory = $true)][string]$NtfsBin,
      [string]$Qemu = '')   # qemu-img.exe: image to image is a convert by qemu-img since 1359A (section 8 SKIPs without it)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$worker = Join-Path $repo 'owntools\IanitorEffigiWorker.ps1'
. (Join-Path $repo 'owntools\IanitorEffigi.ps1')
$script:fails = 0
function Check([string]$what, [bool]$ok) { if ($ok) { Write-Host ('PASS ' + $what) } else { Write-Host ('FAIL ' + $what) -ForegroundColor Red; $script:fails++ } }
function New-Img([string]$p, [long]$size) { $fs = [IO.File]::Create($p); $fs.SetLength($size); $fs.Close() }
function Read-Range([string]$p, [long]$off, [int]$len) { $fs = [IO.File]::Open($p, 'Open', 'Read', 'ReadWrite'); try { $fs.Position = $off; $b = New-Object byte[] $len; $n = 0; while ($n -lt $len) { $r = $fs.Read($b, $n, $len - $n); if ($r -le 0) { break }; $n += $r }; return ,$b } finally { $fs.Close() } }
function Get-RangeHash([string]$p, [long]$off, [long]$len) {
    $fs = [IO.File]::Open($p, 'Open', 'Read', 'ReadWrite'); $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $fs.Position = $off; $buf = New-Object byte[] (4MB); $left = $len
        while ($left -gt 0) { $n = $fs.Read($buf, 0, [int][math]::Min([long]$buf.Length, $left)); if ($n -le 0) { break }; [void]$sha.TransformBlock($buf, 0, $n, $null, 0); $left -= $n }
        [void]$sha.TransformFinalBlock((New-Object byte[] 0), 0, 0)
        return [BitConverter]::ToString($sha.Hash)
    } finally { $fs.Close() }
}
function Compare-Used([string]$a, [string]$b, $blocks, [long]$shiftFrom = -1, [long]$shiftTo = -1) {
    # every '+' block of a domain map: the same bytes in $a and in $b (blocks at or after $shiftFrom sit at $shiftTo + d in $b)
    $bad = 0; $n = 0; $where = @()
    foreach ($x in $blocks) {
        if ($x[2] -ne '+') { continue }
        $n++
        $pb = [long]$x[0]; if ($shiftFrom -ge 0 -and $pb -ge $shiftFrom) { $pb = $shiftTo + ($pb - $shiftFrom) }
        if ((Get-RangeHash $a ([long]$x[0]) ([long]$x[1])) -ne (Get-RangeHash $b $pb ([long]$x[1]))) { $bad++; $where += ([string]$x[0] + ' +' + [string]$x[1]) }
    }
    return @{ Blocks = $n; Bad = $bad; Where = ($where -join ', ') }
}
function Start-Worker([hashtable]$job, [string]$name, [switch]$NoWait) {
    $jf = Join-Path $w ($name + '.json')
    [IO.File]::WriteAllText($jf, ($job | ConvertTo-Json -Depth 4), (New-Object Text.ASCIIEncoding))
    $p = Start-Process -FilePath (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $worker + '"'), '-Job', ('"' + $jf + '"')) -WindowStyle Hidden -PassThru
    if (-not $NoWait) { $p.WaitForExit() }
    return $p
}
function Get-St([string]$f) { try { return (Get-Content -LiteralPath $f -Raw | ConvertFrom-Json) } catch { return $null } }
function New-Job([hashtable]$more) {
    $j = @{ OldNumber = 1; NewNumber = -1; CopiesRoot = $copies; Bin = $Bin; NtfsBin = $NtfsBin; Qemu = $Qemu; StatusPath = $st; StopPath = $stop
            FakeJson = $fake; FakeVolumes = $fakeVol; TimeoutSec = 0 }
    foreach ($k in $more.Keys) { $j[$k] = $more[$k] }
    return $j
}

$w = Join-Path $Work ('effigi-image-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Force -Path $w | Out-Null
Write-Host ('work: ' + $w)
$oldImg = Join-Path $w 'old.img'; Copy-Item -LiteralPath $Old -Destination $oldImg
New-Img (Join-Path $w 'new.img') (400MB)
$fake = Join-Path $w 'disks.json'
@(
    @{ Number = 1; Model = 'Old Disk WD10'; Serial = 'WD-OLD123456'; Image = 'old.img' },
    @{ Number = 2; Model = 'New Disk SSD'; Serial = 'S5NEW987654'; Image = 'new.img' }
) | ConvertTo-Json | Set-Content -LiteralPath $fake -Encoding Ascii
# the volumes: folders that stand for drive letters. The free space is made up (the files are really in $w).
$fakeVol = Join-Path $w 'volumes.json'
@(
    @{ Letter = 'E'; Label = 'Backup'; FileSystem = 'NTFS'; Size = 2TB; Free = 1TB; DiskNumbers = @(2); Root = 'vol-e' },
    @{ Letter = 'F'; Label = 'Old stick'; FileSystem = 'FAT32'; Size = 32GB; Free = 30GB; DiskNumbers = @(3); Root = 'vol-f' },
    @{ Letter = 'G'; Label = 'Data'; FileSystem = 'NTFS'; Size = 100GB; Free = 90GB; DiskNumbers = @(1); Root = 'vol-g' },
    @{ Letter = 'H'; Label = 'Tiny'; FileSystem = 'NTFS'; Size = 64MB; Free = 20MB; DiskNumbers = @(4); Root = 'vol-h' },
    @{ Letter = 'I'; Label = 'IANITOR'; FileSystem = 'NTFS'; Size = 64GB; Free = 50GB; DiskNumbers = @(5); IsStick = $true; Root = 'vol-i' },
    @{ Letter = 'J'; Label = 'Camera'; FileSystem = 'exFAT'; Size = 512MB; Free = 200MB; DiskNumbers = @(6); Root = 'vol-j' }
) | ConvertTo-Json | Set-Content -LiteralPath $fakeVol -Encoding Ascii
$tools = Get-EffigiTools -Bin $Bin -NtfsBin $NtfsBin
$disks = @(Get-EffigiDisks -FakeJson $fake)
$o = @($disks | Where-Object Number -eq 1)[0]
$vols = @(Get-EffigiVolumes -FakeJson $fakeVol)
$VolOf = @{}; foreach ($x in $vols) { $VolOf[$x.Letter] = $x }
$copies = Join-Path $w 'copies'; $st = Join-Path $w 'status.json'; $stop = Join-Path $w 'stop.flag'
$t0 = Read-EffigiTable -Target $oldImg -Size (Get-Item $oldImg).Length
$p0 = @{}; foreach ($q in $t0.Partitions) { $p0[$q.Index] = $q }

# ---- 1 the proposed path
$when = [datetime]'2026-12-04'
$pp = Get-EffigiImagePath -Old $o -Volume $VolOf['E'] -Format 'vhdx' -When $when
$exp = Join-Path $VolOf['E'].Root 'Effigi images\2026-12-04 Old Disk WD10 123456.vhdx'
Check ('1a proposed path: ' + $pp) ($pp -eq $exp)
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $exp) | Out-Null; New-Img $exp 1
$pp2 = Get-EffigiImagePath -Old $o -Volume $VolOf['E'] -Format 'vhdx' -When $when
Check ('1b the same name taken: ' + (Split-Path -Leaf $pp2)) ((Split-Path -Leaf $pp2) -eq '2026-12-04 Old Disk WD10 123456 (2).vhdx')
Remove-Item -LiteralPath $exp -Force
$ppi = Get-EffigiImagePath -Old $o -Volume $VolOf['E'] -Format 'img' -When $when
Check ('1c a .img: ' + (Split-Path -Leaf $ppi)) ($ppi -like '*.img')

# ---- 2 refusals, in plain words
function Why([string]$path, [long]$need = 100MB, $from = $o) { return (@(Test-EffigiImageTarget -Old $from -Path $path -Volumes $vols -Need $need) -join ' ') }
$x = Why (Join-Path $VolOf['E'].Root 'Effigi images\a.vhdx'); Check ('2a NTFS volume with room: accepted "' + $x + '"') ($x -eq '')
$x = Why (Join-Path $VolOf['F'].Root 'Effigi images\a.vhdx'); Check ('2b FAT32 refused: ' + $x) ($x -eq 'FAT32: a file there can be at most 4 GB.')
$x = Why (Join-Path $VolOf['G'].Root 'Effigi images\a.vhdx'); Check ('2c a volume on the From disk refused: ' + $x) ($x -eq 'This volume is on the From disk.')
$x = Why (Join-Path $VolOf['H'].Root 'Effigi images\a.vhdx'); Check ('2d too little room: ' + $x) ($x -eq 'Too little room on H: (Tiny): the image needs about 100 MB, 20 MB is free.')
$x = Why (Join-Path $VolOf['I'].Root 'Effigi images\a.vhdx'); Check ('2e the Ianitor stick''s volume accepted (1353B) "' + $x + '"') ($x -eq '')
$x = Why (Join-Path $VolOf['E'].Root 'Effigi images\a.iso'); Check ('2f a wrong file name: ' + $x) ($x -eq 'The file name must end in .vhdx, .img, .E01, .Ex01, .zst or .clonezilla.')
$taken = Join-Path $VolOf['E'].Root 'Effigi images\taken.img'; New-Img $taken 1
$x = Why $taken; Check ('2g a file already there: ' + $x) ($x -eq 'A file with this name is already there. Change the name.')
Remove-Item -LiteralPath $taken -Force
$x = Why (Join-Path $env:SystemRoot 'nowhere\a.vhdx'); Check ('2h a folder on no volume: ' + $x) ($x -match 'not on a volume Effigi can see')
$x = Why (Join-Path $VolOf['J'].Root 'Effigi images\a.img') 0; Check ('2i a .img on exFAT takes the whole disk: ' + $x) ($x -match '^Too little room on J: \(Camera\): a \.img file on exFAT takes the whole disk')

# ---- 3 the room an image takes (from a real plan of the From disk)
$pf = Join-Path $w 'planonly'; New-Item -ItemType Directory -Force -Path $pf | Out-Null
$stub = New-EffigiImageStub -Old $o -Path (Join-Path $VolOf['E'].Root 'Effigi images\plan.vhdx')
$plan = Get-EffigiPlan -Old $o -New $stub -Tools $tools -Folder $pf
Check ('3a plan into an image: ' + $plan.Message + ' (recovery move: ' + [bool]$plan.RecoveryMove + ')') ($plan.Ok -and -not $plan.RecoveryMove)
$nv = Get-EffigiImageNeed -Old $o -Plan $plan -Format 'vhdx'
$ni = Get-EffigiImageNeed -Old $o -Plan $plan -Format 'img' -FileSystem 'NTFS'
$nx = Get-EffigiImageNeed -Old $o -Plan $plan -Format 'img' -FileSystem 'exFAT'
Check ('3b VHDX needs ' + $nv.Bytes + ': whole 32 MiB blocks + 8 MiB, at least the ' + $plan.DomainBytes + ' bytes copied') ($nv.Exact -and (($nv.Bytes - 8MB) % 32MB) -eq 0 -and $nv.Bytes -ge $plan.DomainBytes)
Check ('3c .img on NTFS needs ' + $ni.Bytes + ': the copied bytes in 64 KiB pieces + 1 MiB') ($ni.Bytes -ge $plan.DomainBytes -and $ni.Bytes -le $plan.DomainBytes + 1MB + 64KB * 64)
Check ('3d .img on exFAT needs the whole disk: ' + $nx.Bytes) ($nx.Bytes -eq $o.Size)
$ne = Get-EffigiImageNeed -Old $o -Format 'vhdx'
Check ('3e before the used space is read: an estimate, ' + $ne.Bytes + ' bytes, not more than the disk + 8 MiB') (-not $ne.Exact -and $ne.Bytes -gt 0 -and $ne.Bytes -le $o.Size + 8MB)

# ---- 4 disk to .img
$img = Join-Path $VolOf['E'].Root 'Effigi images\2026-12-04 Old Disk WD10 123456.img'
[void](Start-Worker (New-Job @{ NewImage = $img }) 'job-to-img')
$s = Get-St $st
Check ('4a disk to .img: state ' + $s.State + ' - ' + $s.Message) ($s.State -eq 'done')
Check ('4b the image file is there, the From disk''s size') ((Test-Path -LiteralPath $img) -and (Get-Item -LiteralPath $img).Length -eq (Get-Item $oldImg).Length)
Check '4c the .img is sparse (free space takes no room)' (([IO.File]::GetAttributes($img) -band [IO.FileAttributes]::SparseFile) -ne 0)
$folder = [string]$s.Folder
$dm = Read-EffigiMap (Join-Path $folder 'domain.map')
$cu = Compare-Used $oldImg $img $dm.Blocks
Check ('4d every used area identical: ' + $cu.Blocks + ' areas, ' + $cu.Bad + ' differ ' + $cu.Where) ($cu.Blocks -gt 0 -and $cu.Bad -eq 0)
$freeBlk = @($dm.Blocks | Where-Object { $_[2] -eq '?' -and $_[0] -ge $p0[3].Offset -and ($_[0] + $_[1]) -le ($p0[3].Offset + $p0[3].Size) -and $_[1] -ge 1MB } | Sort-Object { $_[1] } -Descending)[0]
if ($freeBlk) {
    $mid = [long]($freeBlk[0] + [math]::Floor($freeBlk[1] / 2 / 4096) * 4096)
    $ob = Read-Range $oldImg $mid 4096; $nb = Read-Range $img $mid 4096
    Check ('4e free space of the NTFS not copied (at ' + $mid + '): old 0x' + $ob[0].ToString('X2') + ', image 0x' + $nb[0].ToString('X2')) ($ob[0] -eq 0xAA -and @($nb | Where-Object { $_ -ne 0 }).Count -eq 0)
} else { Check '4e a free area of 1 MiB+ to check' $false }
$ti = Read-EffigiTable -Target $img -Size (Get-Item $img).Length
$pi = @{}; foreach ($q in $ti.Partitions) { $pi[$q.Index] = $q }
Check ('4f 1354A: disk ID unchanged (' + $ti.DiskGuid + ') and the recovery partition where it was') ($ti.DiskGuid -eq $t0.DiskGuid -and $pi[4].Offset -eq $p0[4].Offset)
$steps = @($s.Steps | ForEach-Object { [string]$_.Step + '=' + [bool]$_.Ok })
Check ('4g only the image steps ran: ' + ($steps -join ', ')) (($steps -contains 'Partition table check=True') -and ($steps -contains 'Image file=True') -and -not ($steps -match '^New disk ID') -and -not ($steps -match '^Disk switched on'))

# ---- 5 the worker refuses, and makes nothing
foreach ($case in @(@('H', 'Too little room on H: \(Tiny\): the image needs about'), @('G', 'This volume is on the From disk\.'), @('F', 'FAT32: a file there can be at most 4 GB\.'))) {
    $p = Join-Path $VolOf[$case[0]].Root 'Effigi images\refused.vhdx'
    [void](Start-Worker (New-Job @{ NewImage = $p; Fresh = $true }) ('job-refuse-' + $case[0]))
    $s = Get-St $st
    Check ('5 ' + $case[0] + ': refused before writing - ' + $s.Message) ($s.State -eq 'failed' -and $s.Message -match $case[1] -and $s.Message -match 'Nothing was written' -and -not (Test-Path -LiteralPath $p))
}

# ---- 6 Stop, then Go on in the same image
$img2 = Join-Path $VolOf['I'].Root 'Effigi images\stopped.img'
$pr = Start-Worker (New-Job @{ NewImage = $img2; MaxRate = '1M' }) 'job-slow' -NoWait
$deadline = (Get-Date).AddSeconds(90); $seen = $null
while ((Get-Date) -lt $deadline -and -not $pr.HasExited) { Start-Sleep -Milliseconds 500; $s = Get-St $st; if ($s -and $s.Phase -eq 'Copying' -and [long]$s.Rescued -gt 4MB) { $seen = $s; break } }
New-Item -ItemType File -Force -Path $stop | Out-Null
$pr.WaitForExit(60000) | Out-Null
$s = Get-St $st; $f1 = [string]$s.Folder
Check ('6a Stop: state ' + $s.State + ', ' + $s.Rescued + ' of ' + $s.Domain + ' bytes') ($seen -and $s.State -eq 'stopped' -and (Test-Path -LiteralPath $img2))
Remove-Item -LiteralPath $stop -Force
[void](Start-Worker (New-Job @{ NewImage = $img2 }) 'job-go-on')
$s = Get-St $st
Check ('6b Go on: state ' + $s.State + ', the same copy folder') ($s.State -eq 'done' -and [string]$s.Folder -eq $f1 -and (Get-Content -LiteralPath (Join-Path $f1 'effigi.log') -Raw) -match 'going on in this folder')
$cu = Compare-Used $oldImg $img2 (Read-EffigiMap (Join-Path $f1 'domain.map')).Blocks
Check ('6c ... and every used area identical (' + $cu.Bad + ' differ)') ($cu.Blocks -gt 0 -and $cu.Bad -eq 0)

# ---- 7 image to disk
[void](Start-Worker (New-Job @{ OldImage = $img; OldNumber = -1; NewNumber = 2 }) 'job-img-to-disk')
$s = Get-St $st
Check ('7a image to disk: state ' + $s.State + ' - ' + $s.Message) ($s.State -eq 'done')
$newImgFile = Join-Path $w 'new.img'
$tn = Read-EffigiTable -Target $newImgFile -Size (Get-Item $newImgFile).Length
$pn = @{}; foreach ($q in $tn.Partitions) { $pn[$q.Index] = $q }
Check ('7b disk-to-disk rules: new disk ID ' + $tn.DiskGuid + ', recovery at the end (' + $pn[4].Offset + ')') ($tn.DiskGuid -and $tn.DiskGuid -ne $t0.DiskGuid -and $pn[4].Offset -gt $p0[4].Offset)
# the From disk's used areas (map of section 4) must be on the disk: the recovery partition at its new place. The
# partition table area is left out: it gets a new disk ID there by design (disk-to-disk rules, 7b).
function Get-Clipped($blocks, [long]$from, [long]$to) {
    # the '+' blocks cut to [from, to) (the map merges the table area and the first partition into one block)
    $l = New-Object System.Collections.Generic.List[object]
    foreach ($x in $blocks) {
        if ($x[2] -ne '+') { continue }
        $s = [math]::Max([long]$x[0], $from); $e = [math]::Min([long]$x[0] + [long]$x[1], $to)
        if ($e -gt $s) { $l.Add(@([long]$s, [long]($e - $s), '+')) }
    }
    return $l
}
$cu = Compare-Used $oldImg $newImgFile (Get-Clipped $dm.Blocks $p0[1].Offset $p0[4].Offset)
$cr = Compare-Used $oldImg $newImgFile (Get-Clipped $dm.Blocks $p0[4].Offset ($p0[4].Offset + $p0[4].Size)) $p0[4].Offset $pn[4].Offset
Check ('7c the From disk''s used areas identical on the disk: ' + ($cu.Blocks + $cr.Blocks) + ' areas, ' + ($cu.Bad + $cr.Bad) + ' differ ' + $cu.Where + ' ' + $cr.Where) ($cu.Blocks -gt 0 -and $cr.Blocks -gt 0 -and ($cu.Bad + $cr.Bad) -eq 0)
$log7 = Get-Content -LiteralPath (Join-Path ([string]$s.Folder) 'effigi.log') -Raw
Check '7d a .img as From is copied whole (its NTFS not read for used space)' ($log7 -match 'NTFS in a \.img file: copied whole')

# ---- 8 image to image
$img3 = Join-Path $VolOf['E'].Root 'Effigi images\converted.img'
if ($Qemu) {
    # since 1359A a convert by qemu-img (test-effigi-convert.ps1 checks it in full)
    $env:TEMP = $w; $env:TMP = $w
    [void](Start-Worker (New-Job @{ OldImage = $img; OldNumber = -1; NewImage = $img3 }) 'job-img-to-img')
    $s = Get-St $st
    Check ('8a image to image: state ' + $s.State + ' - ' + $s.Message) ($s.State -eq 'done')
    Check '8b byte for byte the same image' ((Test-Path -LiteralPath $img3) -and (Get-RangeHash $img 0 (Get-Item $img).Length) -eq (Get-RangeHash $img3 0 (Get-Item $img3).Length))
} else { Write-Host 'SKIP 8a/8b image to image: no -Qemu'; Copy-Item -LiteralPath $img -Destination $img3 }   # 10a lists it
$x = Why $img 100MB (Get-EffigiImageSource -Path $img)
Check ('8c the From image itself refused as the To image: ' + $x) ($x -match 'This is the From image file itself\.')

# ---- 9 VHDX made by Windows
$vx = Join-Path $VolOf['E'].Root 'Effigi images\made.vhdx'
$r = New-EffigiVhdx -Path $vx -Size $o.Size -SectorSize 512
$i = Get-EffigiImageInfo $vx
Check ('9a VHDX made: ' + $r.Message + '; Windows says ' + $i.DiskSize + ' bytes, ' + $i.SectorSize + '-byte sectors, file ' + $i.FileSize) ($r.Ok -and $i.Ok -and $i.DiskSize -eq $o.Size -and $i.SectorSize -eq 512 -and $i.FileSize -lt 16MB)
$vx4 = Join-Path $w 'made-4k.vhdx'
$r = New-EffigiVhdx -Path $vx4 -Size (256MB) -SectorSize 4096; $i = Get-EffigiImageInfo $vx4
Check ('9b a 4096-byte-sector VHDX: ' + $i.SectorSize) ($r.Ok -and $i.SectorSize -eq 4096 -and $i.DiskSize -eq 256MB)
$odd = 268435456 + 512
$r = New-EffigiVhdx -Path (Join-Path $w 'odd.vhdx') -Size $odd; $i = Get-EffigiImageInfo (Join-Path $w 'odd.vhdx')
Check ('9c a size that is not whole MiB is kept exactly: ' + $i.DiskSize) ($r.Ok -and $i.DiskSize -eq $odd)

# ---- 10 the image list
$found = @(Find-EffigiImages -Volumes $vols)
$names = @($found | ForEach-Object { $_.Volume.Letter + ':' + [IO.Path]::GetFileName($_.Path) + '=' + $_.DiskSize })
Check ('10a images found: ' + ($names -join ', ')) ($names -contains ('E:' + (Split-Path -Leaf $img) + '=' + $o.Size) -and $names -contains ('E:made.vhdx=' + $o.Size) -and $names -contains ('I:stopped.img=' + $o.Size) -and $names -contains ('E:converted.img=' + $o.Size))
Check '10b only image files are listed' (-not @($found | Where-Object { -not $_.Format }).Count)

# ---- 11 not an image
$txt = Join-Path $w 'notes.txt'; Set-Content -LiteralPath $txt -Value 'x' -Encoding Ascii
$x = Get-EffigiImageSource -Path $txt
Check ('11 a .txt as From refused: ' + $x) ($x -is [string] -and $x -match 'reads \.vhdx, \.vhd, \.img, \.qcow2, \.vmdk, \.vdi, \.hdd, \.dmg, \.E01 and \.Ex01 files')

# ---- 12 ADMINISTRATOR ONLY: VHDX attached, copied, detached
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) {
    Write-Host 'SKIP 12 (VHDX attached as a disk): needs an administrator PowerShell' -ForegroundColor Yellow
} else {
    $vimg = Join-Path $VolOf['E'].Root 'Effigi images\to-vhdx.vhdx'
    [void](Start-Worker (New-Job @{ NewImage = $vimg }) 'job-to-vhdx')
    $s = Get-St $st
    Check ('12a disk to VHDX: state ' + $s.State + ' - ' + $s.Message) ($s.State -eq 'done')
    $log = Get-Content -LiteralPath (Join-Path ([string]$s.Folder) 'effigi.log') -Raw
    Check '12b attached for the copy and detached at the end' ($log -match 'attached as disk \d+' -and $log -match 'detached')
    $src = Get-EffigiImageSource -Path $vimg
    if ($src -is [string]) { Check ('12c attached again read-only: ' + $src) $false }
    else {
        $bad = 0; $n = 0
        foreach ($x in (Read-EffigiMap (Join-Path ([string]$s.Folder) 'domain.map')).Blocks) {
            if ($x[2] -ne '+') { continue }; $n++
            $len = [int][math]::Min([long]$x[1], 4MB)
            $a = Read-Range $oldImg ([long]$x[0]) $len; $b = Read-EfBytes $src.Target ([long]$x[0]) $len
            if ([BitConverter]::ToString($a) -ne [BitConverter]::ToString($b)) { $bad++ }
        }
        Check ('12c the VHDX read back as a disk: ' + $n + ' used areas, ' + $bad + ' differ') ($n -gt 0 -and $bad -eq 0)
        $d = Dismount-EffigiImage -Path $vimg; Check ('12d detached: ' + $d.Message) $d.Ok
        [void](Start-Worker (New-Job @{ OldImage = $vimg; OldNumber = -1; NewNumber = 2; Fresh = $true }) 'job-vhdx-to-disk')
        $s = Get-St $st
        Check ('12e VHDX to disk: state ' + $s.State + ' - ' + $s.Message) ($s.State -eq 'done')
    }
}

Write-Host ''
Write-Host ('failures: ' + $script:fails + '   work: ' + $w)
exit $script:fails
