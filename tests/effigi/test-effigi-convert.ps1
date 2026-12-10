<#
  tests\effigi\test-effigi-convert.ps1 - checks Effigi's Convert step (questions 1359-1365, 4 Dec 2026): an image file
  turned into another format with qemu-img, and an image Windows cannot open (qcow2, vmdk, vdi) written to a disk. On
  IMAGE FILES only: the "disks" are image files (Get-EffigiDisks -FakeJson), the volumes are folders
  (Get-EffigiVolumes -FakeJson). Nothing needs elevation.
  Usage:  & '<repo>\tests\effigi\test-effigi-convert.ps1' -Work '<scratch folder>' -Old '<old.img from test-effigi>'
                -Qemu '<qemu-img.exe>' -Bin '<folder with ddrescue.exe, sgdisk64.exe>' -NtfsBin '<ntfs-3g tools>'
  -Old: test-effigi.ps1's GPT test disk (<its work folder>\old.img). Exit code = number of failures. ASCII only.

  1  the six formats by file name (1360A), and the names qemu-img uses for them
  2  a qcow2, vmdk and vdi file read through qemu-img: the size of the disk it holds, its bytes and its partition table
     the same as the .img it was made from
  3  the room a result needs (1363A): exact from qemu-img measure for qcow2 and .img, else the data in the source plus
     a margin; a .img on a volume that is not NTFS takes the whole disk
  4  refusals in plain words: a wrong file name, FAT32, too little room, the source file itself
  5  .img to qcow2 through the worker: done, compared (1365A), the source kept and unchanged (1364A)
  6  every format to every other one used here: the disk inside is the same, byte for byte (vhdx, vhd, vmdk, vdi, .img)
  7  Stop: the half file is deleted, nothing else is left
  8  the worker refuses a volume with too little room and makes no file
  9  1362C: a qcow2 written to a disk by qemu-img, following Effigi's plan: every partition identical on the disk, the
     recovery partition moved to the end, a new disk ID, each area compared; Stop and Go on skips the areas written
 10  the image list (1356A) shows qcow2, vmdk and vdi files with the size of the disk they hold
 11  a file that is not an image is refused as From, naming the six formats
 12  1366A: a .dd (raw under another ending) is listed and converted like a .img; a result never ends in .dd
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
function Get-FileHashAll([string]$p) { return (Get-RangeHash $p 0 (Get-Item -LiteralPath $p).Length) }
function Get-RawOf([string]$p, [string]$fmt) {
    # the disk inside an image, made raw by qemu-img itself (an independent read: not Effigi's code)
    $r = Join-Path $w ('raw-of-' + [IO.Path]::GetFileName($p) + '.img')
    if (Test-Path -LiteralPath $r) { Remove-Item -LiteralPath $r -Force }
    & $Qemu convert -f $fmt -O raw $p $r 2>&1 | Out-Null
    return $r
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
    $j = @{ OldNumber = -1; NewNumber = -1; CopiesRoot = $copies; Bin = $Bin; NtfsBin = $NtfsBin; Qemu = $Qemu; StatusPath = $st; StopPath = $stop
            FakeJson = $fake; FakeVolumes = $fakeVol; TimeoutSec = 0; Fresh = $true }
    foreach ($k in $more.Keys) { $j[$k] = $more[$k] }
    return $j
}
function Get-Clipped($blocks, [long]$from, [long]$to) {
    $l = New-Object System.Collections.Generic.List[object]
    foreach ($x in $blocks) {
        if ($x[2] -ne '+') { continue }
        $s = [math]::Max([long]$x[0], $from); $e = [math]::Min([long]$x[0] + [long]$x[1], $to)
        if ($e -gt $s) { $l.Add(@([long]$s, [long]($e - $s), '+')) }
    }
    return $l
}

$w = Join-Path $Work ('effigi-convert-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Force -Path $w | Out-Null
Write-Host ('work: ' + $w)
# qemu-img's own temporary files and Effigi's small reads through qemu-img stay in the work folder
$env:TEMP = $w; $env:TMP = $w
Set-EffigiQemu $Qemu
$oldImg = Join-Path $w 'old.img'; Copy-Item -LiteralPath $Old -Destination $oldImg
$oldSize = (Get-Item -LiteralPath $oldImg).Length
New-Img (Join-Path $w 'new.img') (400MB)
$fake = Join-Path $w 'disks.json'
@(
    @{ Number = 1; Model = 'Old Disk WD10'; Serial = 'WD-OLD123456'; Image = 'old.img' },
    @{ Number = 2; Model = 'New Disk SSD'; Serial = 'S5NEW987654'; Image = 'new.img' }
) | ConvertTo-Json | Set-Content -LiteralPath $fake -Encoding Ascii
$fakeVol = Join-Path $w 'volumes.json'
@(
    @{ Letter = 'E'; Label = 'Backup'; FileSystem = 'NTFS'; Size = 2TB; Free = 1TB; DiskNumbers = @(3); Root = 'vol-e' },
    @{ Letter = 'F'; Label = 'Old stick'; FileSystem = 'FAT32'; Size = 32GB; Free = 30GB; DiskNumbers = @(4); Root = 'vol-f' },
    @{ Letter = 'H'; Label = 'Tiny'; FileSystem = 'NTFS'; Size = 64MB; Free = 20MB; DiskNumbers = @(5); Root = 'vol-h' },
    @{ Letter = 'J'; Label = 'Camera'; FileSystem = 'exFAT'; Size = 512MB; Free = 200MB; DiskNumbers = @(6); Root = 'vol-j' }
) | ConvertTo-Json | Set-Content -LiteralPath $fakeVol -Encoding Ascii
$vols = @(Get-EffigiVolumes -FakeJson $fakeVol)
$VolOf = @{}; foreach ($x in $vols) { $VolOf[$x.Letter] = $x }
$imgDir = Join-Path $VolOf['E'].Root 'Effigi images'; New-Item -ItemType Directory -Force -Path $imgDir | Out-Null
$copies = Join-Path $w 'copies'; $st = Join-Path $w 'status.json'; $stop = Join-Path $w 'stop.flag'
$oldHash = Get-FileHashAll $oldImg
$t0 = Read-EffigiTable -Target $oldImg -Size $oldSize
$p0 = @{}; foreach ($q in $t0.Partitions) { $p0[$q.Index] = $q }

# ---- 1 the six formats
$f = @{}; foreach ($e in @('a.vhdx', 'b.VHD', 'c.img', 'd.qcow2', 'e.vmdk', 'f.vdi', 'g.txt', 'h')) { $f[$e] = Get-EfImageFormat $e }
Check ('1a formats by name: ' + (($f.Keys | Sort-Object | ForEach-Object { $_ + '=' + $f[$_] }) -join ' ')) ($f['a.vhdx'] -eq 'vhdx' -and $f['b.VHD'] -eq 'vhd' -and $f['c.img'] -eq 'img' -and $f['d.qcow2'] -eq 'qcow2' -and $f['e.vmdk'] -eq 'vmdk' -and $f['f.vdi'] -eq 'vdi' -and $f['g.txt'] -eq '' -and $f['h'] -eq '')
$ra = @(foreach ($e in @('a.raw', 'b.DD', 'c.bin', 'd.iso')) { Get-EfImageFormat $e })
Check ('1d 1366A: .raw, .dd, .bin, .iso read as img: ' + ($ra -join ' ')) (($ra | Where-Object { $_ -eq 'img' }).Count -eq 4)
Check '1b qemu-img''s names: img = raw, vhd = vpc' ((Get-EfQemuFormat 'img') -eq 'raw' -and (Get-EfQemuFormat 'vhd') -eq 'vpc' -and (Get-EfQemuFormat 'qcow2') -eq 'qcow2')
Check ('1c the qemu-img Effigi uses: ' + (Get-EffigiQemu)) ((Get-EffigiQemu) -eq (Get-Item -LiteralPath $Qemu).FullName)

# ---- 2 qcow2, vmdk, vdi read through qemu-img
$foreign = @{}
foreach ($fmt in @('qcow2', 'vmdk', 'vdi')) {
    $p = Join-Path $imgDir ('2026-12-04 made by qemu.' + $fmt); & $Qemu convert -f raw -O $fmt $oldImg $p 2>&1 | Out-Null
    $foreign[$fmt] = $p
    $i = Get-EffigiImageInfo $p
    Check ('2a ' + $fmt + ': a disk of ' + $i.DiskSize + ' bytes (the file takes ' + $i.FileSize + ') ' + $i.Message) ($i.Ok -and $i.Format -eq $fmt -and $i.DiskSize -eq $oldSize -and $i.FileSize -lt $oldSize)
}
$at = [long]$p0[3].Offset + 4096
$b1 = Read-EfBytes $foreign['qcow2'] $at 8192; $b2 = Read-Range $oldImg $at 8192
Check ('2b bytes at ' + $at + ' read through qemu-img = the .img''s') ($b1.Length -eq 8192 -and [BitConverter]::ToString($b1) -eq [BitConverter]::ToString($b2))
$tq = Read-EffigiTable -Target $foreign['vmdk'] -Size $oldSize
Check ('2c the vmdk''s partition table: ' + $tq.Style + ', ' + @($tq.Partitions).Count + ' partitions, ' + $tq.DiskGuid) ($tq.Style -eq 'GPT' -and $tq.DiskGuid -eq $t0.DiskGuid -and @($tq.Partitions).Count -eq @($t0.Partitions).Count -and @($tq.Partitions)[-1].Offset -eq @($t0.Partitions)[-1].Offset)
$src = Get-EffigiImageSource -Path $foreign['qcow2']
Check ('2d a qcow2 as From: a disk object, copied whole through qemu-img (' + $(if ($src -is [string]) { $src } else { $src.QemuFormat + ', ' + @($src.Partitions).Count + ' partitions' }) + ')') ($src -isnot [string] -and $src.QemuFormat -eq 'qcow2' -and $src.WholeOnly -and $src.Size -eq $oldSize -and @($src.Partitions).Count -eq @($t0.Partitions).Count)

# ---- 3 the room a result needs
$mapList = ((& $Qemu map --output=json -f raw $oldImg) -join '' | ConvertFrom-Json)   # PS 5.1: never @( ... | ConvertFrom-Json)
$data = [long]0; foreach ($x in $mapList) { if ($x.data) { $data += [long]$x.length } }
$nq = Get-EffigiConvertNeed -Path $oldImg -Format 'qcow2' -FileSystem 'NTFS'
$nv = Get-EffigiConvertNeed -Path $oldImg -Format 'vmdk' -FileSystem 'NTFS'
$ni = Get-EffigiConvertNeed -Path $foreign['qcow2'] -Format 'img' -FileSystem 'exFAT'
Check ('3a qcow2: ' + $nq.Bytes + ' bytes, exact ' + $nq.Exact) ($nq.Exact -and $nq.Bytes -gt 0 -and $nq.Bytes -le $oldSize + 16MB)
Check ('3b vmdk: ' + $nv.Bytes + ' bytes from the ' + $data + ' bytes of data, not exact') (-not $nv.Exact -and $nv.Bytes -ge $data -and $nv.Bytes -le $oldSize + 64MB)
Check ('3c .img on exFAT: the whole disk, ' + $ni.Bytes) ($ni.Bytes -eq $oldSize)

# ---- 4 refusals
$srcObj = [pscustomobject]@{ Number = -2; ImageFile = $oldImg; Size = $oldSize }
function Why([string]$p, [long]$need) { return ((@(Test-EffigiImageTarget -Old $srcObj -Path $p -Volumes $vols -Need $need -AnyFormat)) -join ' | ') }
Check ('4a a qcow2 name is allowed: "' + (Why (Join-Path $imgDir 'ok.qcow2') 1MB) + '"') ((Why (Join-Path $imgDir 'ok.qcow2') 1MB) -eq '')
$x = Why (Join-Path $imgDir 'bad.iso') 1MB; Check ('4b a wrong name: ' + $x) ($x -match 'must end in \.vhdx, \.vhd, \.img, \.qcow2, \.vmdk, \.vdi, \.hdd, \.E01, \.Ex01, \.zst or \.clonezilla')
$x = Why (Join-Path $imgDir 'made.dd') 1MB; Check ('4f 1366A: a result never ends in .dd: ' + $x) ($x -match 'must end in \.vhdx, \.vhd, \.img')
$x = Why (Join-Path $VolOf['F'].Root 'x.qcow2') 1MB; Check ('4c FAT32: ' + $x) ($x -match 'FAT32: a file there can be at most 4 GB')
$x = Why (Join-Path $VolOf['H'].Root 'x.vmdk') 100MB; Check ('4d too little room: ' + $x) ($x -match 'Too little room on H: \(Tiny\)')
$x = (@(Test-EffigiImageTarget -Old $srcObj -Path $oldImg -Volumes @($vols + @([pscustomobject]@{ Letter = 'W'; Root = $w; Label = ''; FileSystem = 'NTFS'; Size = 1TB; Free = 1TB; DiskNumbers = @(); IsStick = $false; IsReadOnly = $false })) -AnyFormat)) -join ' | '
Check ('4e the source itself: ' + $x) ($x -match 'This is the From image file itself')

# ---- 5 .img to qcow2 through the worker
$q5 = Join-Path $imgDir 'converted.qcow2'
[void](Start-Worker (New-Job @{ OldImage = $oldImg; NewImage = $q5 }) 'job-img-to-qcow2')
$s = Get-St $st
Check ('5a .img to qcow2: state ' + $s.State + ' - ' + $s.Message) ($s.State -eq 'done' -and (Test-Path -LiteralPath $q5))
$steps = @($s.Steps | ForEach-Object { [string]$_.Step + '=' + [bool]$_.Ok })
Check ('5b converted and compared (1365A): ' + ($steps -join ', ')) (($steps -contains 'Converted=True') -and ($steps -contains 'Compared=True'))
Check '5c qemu-img itself finds the qcow2 well made' ((& $Qemu check -f qcow2 $q5 2>&1 | Out-String) -match 'No errors were found')
Check '5d the source is kept, unchanged (1364A)' ((Test-Path -LiteralPath $oldImg) -and (Get-FileHashAll $oldImg) -eq $oldHash)
$log5 = Get-Content -LiteralPath (Join-Path ([string]$s.Folder) 'effigi.log') -Raw
Check '5e the log has the qemu-img command lines and the compare' ($log5 -match 'qemu-img convert' -and $log5 -match 'qemu-img compare' -and $log5 -match 'Images are identical')

# ---- 6 every format
$chain = @(@($q5, 'vhdx'), @('', 'vhd'), @('', 'vmdk'), @('', 'vdi'), @('', 'img'))
$prev = $q5; $n6 = 0
foreach ($c in $chain) {
    $to = Join-Path $imgDir ('chain-' + $n6 + '.' + $c[1]); $n6++
    [void](Start-Worker (New-Job @{ OldImage = $prev; NewImage = $to }) ('job-chain-' + $c[1]))
    $s = Get-St $st
    $raw = Get-RawOf $to (Get-EfQemuFormat $c[1])
    $same = ((Test-Path -LiteralPath $raw) -and (Get-FileHashAll $raw) -eq $oldHash)
    Check ('6 ' + [IO.Path]::GetExtension($prev) + ' to ' + $c[1] + ': ' + $s.State + ', the same disk inside: ' + $same + ' - ' + $s.Message) ($s.State -eq 'done' -and $same)
    if (Test-Path -LiteralPath $raw) { Remove-Item -LiteralPath $raw -Force }
    $prev = $to
}
$vi = Get-EffigiImageInfo (Join-Path $imgDir 'chain-0.vhdx')
Check ('6b the vhdx qemu-img made opens in Windows: ' + $vi.DiskSize + ' ' + $vi.Message) ($vi.Ok -and $vi.DiskSize -eq $oldSize)
Check '6c the .img result is sparse' (([IO.File]::GetAttributes((Join-Path $imgDir 'chain-4.img')) -band [IO.FileAttributes]::SparseFile) -ne 0)

# ---- 7 Stop: the half file is deleted
$q7 = Join-Path $imgDir 'stopped.vdi'
$pr = Start-Worker (New-Job @{ OldImage = $oldImg; NewImage = $q7; MaxRate = '2M' }) 'job-slow' -NoWait
$deadline = (Get-Date).AddSeconds(60); $seen = $null
while ((Get-Date) -lt $deadline -and -not $pr.HasExited) { Start-Sleep -Milliseconds 300; $s = Get-St $st; if ($s -and $s.Phase -eq 'Converting' -and [int]$s.Pct -ge 1 -and (Test-Path -LiteralPath $q7)) { $seen = $s; break } }
New-Item -ItemType File -Force -Path $stop | Out-Null
$pr.WaitForExit(60000) | Out-Null
$s = Get-St $st
Check ('7a Stop while converting (seen at ' + $(if ($seen) { $seen.Pct } else { '?' }) + ' %): state ' + $s.State + ' - ' + $s.Message) ($seen -and $s.State -eq 'stopped' -and $s.Message -match 'half')
Check '7b the half file is deleted' (-not (Test-Path -LiteralPath $q7))
Remove-Item -LiteralPath $stop -Force

# ---- 8 too little room
$q8 = Join-Path $VolOf['H'].Root 'Effigi images\refused.vmdk'
[void](Start-Worker (New-Job @{ OldImage = $oldImg; NewImage = $q8 }) 'job-refuse-room')
$s = Get-St $st
Check ('8 too little room, refused before writing - ' + $s.Message) ($s.State -eq 'failed' -and $s.Message -match 'Too little room on H: \(Tiny\)' -and $s.Message -match 'Nothing was written' -and -not (Test-Path -LiteralPath $q8))

# ---- 9 1362C: a qcow2 written to a disk
$newImgFile = Join-Path $w 'new.img'
$pr = Start-Worker (New-Job @{ OldImage = $foreign['qcow2']; NewNumber = 2; MaxRate = '4M'; Fresh = $true }) 'job-qcow2-to-disk-slow' -NoWait
$deadline = (Get-Date).AddSeconds(90); $seen = $null
while ((Get-Date) -lt $deadline -and -not $pr.HasExited) { Start-Sleep -Milliseconds 300; $s = Get-St $st; if ($s -and $s.Phase -eq 'Writing' -and [long]$s.Rescued -gt 40MB) { $seen = $s; break } }
New-Item -ItemType File -Force -Path $stop | Out-Null
$pr.WaitForExit(60000) | Out-Null
$s = Get-St $st; $f9 = [string]$s.Folder
Check ('9a Stop while writing to the disk: state ' + $s.State + ', ' + $s.Rescued + ' of ' + $s.Domain + ' bytes') ($seen -and $s.State -eq 'stopped')
Remove-Item -LiteralPath $stop -Force
[void](Start-Worker (New-Job @{ OldImage = $foreign['qcow2']; NewNumber = 2; Fresh = $false }) 'job-qcow2-to-disk')
$s = Get-St $st
Check ('9b Go on: state ' + $s.State + ', the same copy folder - ' + $s.Message) ($s.State -eq 'done' -and [string]$s.Folder -eq $f9)
$log9 = Get-Content -LiteralPath (Join-Path $f9 'effigi.log') -Raw
Check '9c areas already written were skipped on Go on' ($log9 -match 'already written, skipped')
Check '9d written by qemu-img, each area compared' ($log9 -match 'qemu-img convert' -and $log9 -match 'compare' -and -not ($log9 -match 'ddrescue -'))
$tn = Read-EffigiTable -Target $newImgFile -Size (Get-Item $newImgFile).Length
$pn = @{}; foreach ($q in $tn.Partitions) { $pn[$q.Index] = $q }
Check ('9e disk rules: new disk ID ' + $tn.DiskGuid + ', recovery at the end (' + $pn[4].Offset + ')') ($tn.DiskGuid -and $tn.DiskGuid -ne $t0.DiskGuid -and $pn[4].Offset -gt $p0[4].Offset)
$okParts = 0; $badParts = @()
foreach ($i in @(1, 3)) { if ((Get-RangeHash $oldImg $p0[$i].Offset $p0[$i].Size) -eq (Get-RangeHash $newImgFile $pn[$i].Offset $p0[$i].Size)) { $okParts++ } else { $badParts += $i } }
# the recovery partition: its own bytes at its new place
if ((Get-RangeHash $oldImg $p0[4].Offset $p0[4].Size) -eq (Get-RangeHash $newImgFile $pn[4].Offset $p0[4].Size)) { $okParts++ } else { $badParts += 4 }
Check ('9f the partitions identical on the disk (EFI, Windows, recovery at its new place): ' + $okParts + ' of 3' + $(if ($badParts.Count) { ', differ: ' + ($badParts -join ' ') } else { '' })) ($okParts -eq 3)
$steps = @($s.Steps | ForEach-Object { [string]$_.Step + '=' + [bool]$_.Ok })
Check ('9g the disk steps ran: ' + ($steps -join ', ')) (($steps -contains 'New disk ID=True') -and ($steps -contains 'Compared=True'))

# ---- 10 the image list
$found = @(Find-EffigiImages -Volumes $vols)
$names = @($found | ForEach-Object { [IO.Path]::GetFileName($_.Path) + '=' + $_.Format + '=' + $_.DiskSize })
Check ('10 images found: ' + ($names -join ', ')) ($names -contains ('2026-12-04 made by qemu.qcow2=qcow2=' + $oldSize) -and $names -contains ('2026-12-04 made by qemu.vmdk=vmdk=' + $oldSize) -and $names -contains ('2026-12-04 made by qemu.vdi=vdi=' + $oldSize) -and $names -contains ('chain-1.vhd=vhd=' + $oldSize))

# ---- 11 not an image
$txt = Join-Path $w 'notes.txt'; Set-Content -LiteralPath $txt -Value 'x' -Encoding Ascii
$x = Get-EffigiImageSource -Path $txt
Check ('11 a .txt as From refused: ' + $x) ($x -is [string] -and $x -match 'reads \.vhdx, \.vhd, \.img, \.qcow2, \.vmdk, \.vdi, \.hdd, \.dmg, \.E01 and \.Ex01 files')

# ---- 12 1366A: a .dd from a Linux machine, listed and converted like a .img
$dd = Join-Path $imgDir 'linux-box.dd'; Copy-Item -LiteralPath $oldImg -Destination $dd
$li = @(Find-EffigiImages -Volumes $vols | Where-Object { [IO.Path]::GetFileName($_.Path) -eq 'linux-box.dd' })[0]
Check ('12a the .dd is listed as a raw image of ' + $(if ($li) { $li.DiskSize } else { '?' }) + ' bytes') ($li -and $li.Format -eq 'img' -and $li.DiskSize -eq $oldSize -and -not $li.Why)
$q12 = Join-Path $imgDir 'linux-box.qcow2'
[void](Start-Worker (New-Job @{ OldImage = $dd; NewImage = $q12 }) 'job-dd-to-qcow2')
$s = Get-St $st
$raw = Get-RawOf $q12 'qcow2'
Check ('12b .dd to qcow2: ' + $s.State + ', the same disk inside - ' + $s.Message) ($s.State -eq 'done' -and (Get-FileHashAll $raw) -eq $oldHash)

Write-Host ''
Write-Host ('failures: ' + $script:fails + '   work: ' + $w)
exit $script:fails
