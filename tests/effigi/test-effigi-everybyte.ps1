<#
  tests\effigi\test-effigi-everybyte.ps1 - checks Effigi's "Copy every byte (for TestDisk)" mode (1455A, 1470A,
  4 Dec 2026). On IMAGE FILES only: the "disks" are image files (Get-EffigiDisks -FakeJson), the volumes are folders
  (Get-EffigiVolumes -FakeJson). Nothing needs elevation.
  Usage:  & '<repo>\tests\effigi\test-effigi-everybyte.ps1' -Work '<scratch folder>'
                -Bin '<folder with ddrescue.exe, sgdisk64.exe>' -NtfsBin '<folder with the ntfs-3g tools>'
  Exit code = number of failures. ASCII only.

  The test disk (made here): old.img 64 MiB GPT = NTFS "DATA" 20 MiB (free space 0xAA before mkntfs, one test file)
  + a GAP of 20 MiB with no partition, holding a made-up lost partition (an NTFS boot sector and random data) + a
  10 MiB partition of random data + free space before the backup table with a second marker.
  1  the used-space plan leaves the gap and the free NTFS space out ('?'): the reason for the mode
  2  the every-byte plan: ONE area, byte 0 to the disk's end, the domain the whole disk, nothing moved or grown
  3  the room an image takes in this mode: the whole disk (.img on FAT32 and on NTFS, VHDX + its tables)
  4  disk to disk: every byte of the From disk identical on the To disk (the gap, the free space and both GPT copies
     too); beyond the From disk's size the To disk is untouched; no step changed the copy (no new disk ID, nothing
     grown, no start files)
  5  pair.json says Mode every-byte and keeps Old.Key; the same pair in used-space mode never goes on from it (and the
     other way round); the used-space copy of the same pair gets its own folder
  6  an unreadable area in the gap (ddrescue test mode): state done, exactly that area bad, unreadable-areas.txt names
     it, Get-EffigiUnreadRuns gives exactly that area
  7  disk to .img: the image file holds every byte of the From disk
  8  Get-EffigiEveryByteCopies finds the every-byte copies of the From disk (by identity, and by Old.Key when the
     identity changed), never the used-space one, with the image file as the target
  9  Get-EffigiUnreadRuns on hand-made maps: bad and not tried both count, '+' never, outside the map counts
#>
param([Parameter(Mandatory = $true)][string]$Work, [Parameter(Mandatory = $true)][string]$Bin, [Parameter(Mandatory = $true)][string]$NtfsBin)
$ErrorActionPreference = 'Stop'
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
function Test-AllByte([string]$p, [long]$off, [long]$len, [byte]$v) {
    $fs = [IO.File]::Open($p, 'Open', 'Read', 'ReadWrite')
    try {
        $fs.Position = $off; $buf = New-Object byte[] (1MB); $left = $len
        while ($left -gt 0) { $n = $fs.Read($buf, 0, [int][math]::Min([long]$buf.Length, $left)); if ($n -le 0) { return $false }; for ($i = 0; $i -lt $n; $i++) { if ($buf[$i] -ne $v) { return $false } }; $left -= $n }
        return $true
    } finally { $fs.Close() }
}
function Nat([string]$exe, [string[]]$a, [string]$dir = '') { return (Invoke-EfNative (Join-Path $NtfsBin $exe) $a $dir) }
function Sg([string[]]$a, [string]$img) { return (Invoke-EfNative (Join-Path $Bin 'sgdisk64.exe') ($a + @(Split-Path -Leaf $img)) (Split-Path -Parent $img)) }
function Start-Worker([hashtable]$job, [string]$name) {
    $jf = Join-Path $w ($name + '.json')
    [IO.File]::WriteAllText($jf, ($job | ConvertTo-Json -Depth 4), (New-Object Text.ASCIIEncoding))
    $p = Start-Process -FilePath (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $worker + '"'), '-Job', ('"' + $jf + '"')) -WindowStyle Hidden -PassThru
    $p.WaitForExit()
}
function Get-St([string]$f) { try { return (Get-Content -LiteralPath $f -Raw | ConvertFrom-Json) } catch { return $null } }
function New-Job([hashtable]$more) {
    $j = @{ OldNumber = 1; NewNumber = 2; CopiesRoot = $copies; Bin = $Bin; NtfsBin = $NtfsBin; StatusPath = $st; StopPath = $stop
            FakeJson = $fake; FakeVolumes = $fakeVol; TimeoutSec = 0; EveryByte = $true }
    foreach ($k in $more.Keys) { $j[$k] = $more[$k] }
    return $j
}
function Write-Map([string]$f, [string[]]$lines) { [IO.File]::WriteAllLines($f, [string[]](@('# test map', '0x0 + 1') + $lines), (New-Object Text.ASCIIEncoding)) }

$w = Join-Path $Work ('effigi-everybyte-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Force -Path $w | Out-Null
Write-Host ('work: ' + $w)
$tools = Get-EffigiTools -Bin $Bin -NtfsBin $NtfsBin
Check ('0 tools found') ($tools.Ok -and $tools.NtfsCluster)

# ---- the test disk
$MiB = [long]1MB
$old = Join-Path $w 'old.img'; New-Img $old (64 * $MiB)
$x = Sg @('-o', '-n', '1:2048:+20M', '-t', '1:0700', '-c', '1:Basic data partition', '-n', ('2:' + (41 * 2048) + ':+10M'), '-t', '2:8300') $old
if ($x.Code -ne 0) { throw ('sgdisk could not make old.img: ' + $x.Text) }
$t0 = Read-EffigiTable -Target $old -Size (Get-Item $old).Length
$p = @{}; foreach ($q in $t0.Partitions) { $p[$q.Index] = $q }
# partition 1: NTFS, its free space 0xAA (so "not copied" and "copied" can be told apart), one test file
$mk = Join-Path $w 'mk-data.img'; New-Img $mk $p[1].Size 0xAA
$x = Nat 'mkntfs.exe' @('-F', '-Q', '-q', '-L', 'DATA', '-p', [string]($p[1].Offset / 512), 'mk-data.img') $w
if ($x.Code -ne 0) { throw ('mkntfs failed: ' + $x.Text) }
$rnd = New-Object Random 1455
$tf = Join-Path $w 'test1.bin'; $b = New-Object byte[] (3MB); $rnd.NextBytes($b); [IO.File]::WriteAllBytes($tf, $b)
$x = Nat 'ntfscp.exe' @('-f', '-q', 'mk-data.img', 'test1.bin', 'test1.bin') $w
if ($x.Code -ne 0) { throw ('ntfscp failed: ' + $x.Text) }
Put-File $old $p[1].Offset $mk; Remove-Item -LiteralPath $mk -Force
# the gap: a made-up lost partition at 22 MiB (an NTFS boot sector's signature, then 4 MiB of random data)
$gapAt = 22 * $MiB
$boot = New-Object byte[] 512; [Text.Encoding]::ASCII.GetBytes('NTFS    ').CopyTo($boot, 3); $boot[510] = 0x55; $boot[511] = 0xAA
Put-Bytes $old $gapAt $boot
$lost = New-Object byte[] (4MB); $rnd.NextBytes($lost); Put-Bytes $old ($gapAt + 512) $lost
# partition 2: random data; after it, before the backup table: a second marker
$p2 = New-Object byte[] ([int]$p[2].Size); $rnd.NextBytes($p2); Put-Bytes $old $p[2].Offset $p2
$tailAt = 56 * $MiB; $tail = New-Object byte[] (1MB); $rnd.NextBytes($tail); Put-Bytes $old $tailAt $tail
$oldSize = (Get-Item $old).Length
$oldHash = Get-RangeHash $old 0 $oldSize

$new = Join-Path $w 'new.img'; New-Img $new (96 * $MiB) 0x33   # 0x33 everywhere: what is not written stays 0x33
$new3 = Join-Path $w 'new3.img'; New-Img $new3 (96 * $MiB) 0x33
$fake = Join-Path $w 'disks.json'
@(
    @{ Number = 1; Model = 'Old Disk WD10'; Serial = 'WD-OLD123456'; Image = 'old.img' },
    @{ Number = 2; Model = 'New Disk SSD'; Serial = 'S5NEW987654'; Image = 'new.img' },
    @{ Number = 3; Model = 'Third Disk'; Serial = 'S5THR333444'; Image = 'new3.img' }
) | ConvertTo-Json | Set-Content -LiteralPath $fake -Encoding Ascii
$fakeVol = Join-Path $w 'volumes.json'
@(
    @{ Letter = 'E'; Label = 'Backup'; FileSystem = 'NTFS'; Size = 2TB; Free = 1TB; DiskNumbers = @(9); Root = 'vol-e' }
) | ConvertTo-Json | Set-Content -LiteralPath $fakeVol -Encoding Ascii
$copies = Join-Path $w 'copies'; $st = Join-Path $w 'status.json'; $stop = Join-Path $w 'stop.flag'
$disks = @(Get-EffigiDisks -FakeJson $fake)
$o = @($disks | Where-Object Number -eq 1)[0]; $n = @($disks | Where-Object Number -eq 2)[0]
Check ('0b test disk read: GPT, ' + @($o.Partitions).Count + ' partitions, NTFS first') ($o.Style -eq 'GPT' -and @($o.Partitions).Count -eq 2 -and $o.Partitions[0].IsNtfs)

# ---- 1 the used-space plan leaves the gap out
$f1 = Join-Path $w 'plan-used'; New-Item -ItemType Directory -Force -Path $f1 | Out-Null
$pu = Get-EffigiPlan -Old $o -New $n -Tools $tools -Folder $f1
$inDom = { param($plan, [long]$pos) foreach ($bl in (Read-EffigiMap $plan.DomainFile).Blocks) { if ($bl[2] -eq '+' -and $pos -ge $bl[0] -and $pos -lt ($bl[0] + $bl[1])) { return $true } }; return $false }
Check ('1a used-space plan: ' + $pu.Message) $pu.Ok
Check ('1b used-space plan leaves the gap (the lost partition at 22 MiB) and the tail marker out') ((-not (& $inDom $pu $gapAt)) -and (-not (& $inDom $pu $tailAt)))
Check ('1c used-space plan copies less than the disk: ' + $pu.DomainBytes + ' of ' + $oldSize) ([long]$pu.DomainBytes -lt $oldSize)

# ---- 2 the every-byte plan
$f2 = Join-Path $w 'plan-every'; New-Item -ItemType Directory -Force -Path $f2 | Out-Null
$pe = Get-EffigiPlan -Old $o -New $n -Tools $tools -Folder $f2 -EveryByte
$a0 = @($pe.Areas)[0]
Check ('2a every-byte plan: ' + $pe.Message) ($pe.Ok -and $pe.EveryByte)
Check ('2b one area, byte 0 to the end: ' + @($pe.Areas).Count + ' area, ' + $a0.InPos + '+' + $a0.Size + ' -> ' + $a0.OutPos) (@($pe.Areas).Count -eq 1 -and [long]$a0.InPos -eq 0 -and [long]$a0.Size -eq $oldSize -and [long]$a0.OutPos -eq 0)
$dom = @((Read-EffigiMap $pe.DomainFile).Blocks | Where-Object { $_[2] -eq '+' })
Check ('2c the domain is the whole disk: ' + $pe.DomainBytes) ([long]$pe.DomainBytes -eq $oldSize -and $dom.Count -eq 1 -and [long]$dom[0][0] -eq 0 -and [long]$dom[0][1] -eq $oldSize)
Check ('2d nothing to move or grow') (-not $pe.RecoveryMove -and -not $pe.Windows)
Check ('2e no $Bitmap read in this mode') (-not @(Get-ChildItem -LiteralPath $f2 -Filter '*bitmap*' -ErrorAction SilentlyContinue).Count)

# ---- 3 the room an image takes
$ni = Get-EffigiImageNeed -Old $o -Format 'img' -FileSystem 'FAT32' -EveryByte
$nn = Get-EffigiImageNeed -Old $o -Format 'img' -FileSystem 'NTFS' -EveryByte
$nv = Get-EffigiImageNeed -Old $o -Format 'vhdx' -FileSystem 'NTFS' -EveryByte
$nu = Get-EffigiImageNeed -Old $o -Format 'img' -FileSystem 'NTFS'
Check ('3a .img on FAT32: the whole disk (' + $ni.Bytes + ')') ([long]$ni.Bytes -eq $oldSize)
Check ('3b .img on NTFS: the whole disk + 1 MiB at most (' + $nn.Bytes + ')') ([long]$nn.Bytes -ge $oldSize -and [long]$nn.Bytes -le $oldSize + $MiB)
Check ('3c VHDX: the whole disk + its tables (' + $nv.Bytes + ')') ([long]$nv.Bytes -ge $oldSize -and [long]$nv.Bytes -le $oldSize + 8 * $MiB)
Check ('3d the used-space estimate is smaller (' + $nu.Bytes + ')') ([long]$nu.Bytes -lt [long]$nn.Bytes)

# ---- 4 disk to disk, every byte
Start-Worker (New-Job @{}) 'job-every'
$s = Get-St $st
Check ('4a worker: state ' + $s.State + ' - ' + $s.Message) ($s.State -eq 'done')
Check ('4b every byte of the From disk is on the To disk (gap, free space, both GPT copies)') ((Get-RangeHash $new 0 $oldSize) -eq $oldHash)
Check ('4c beyond the From disk''s size the To disk is untouched (0x33)') (Test-AllByte $new $oldSize ((96 * $MiB) - $oldSize) 0x33)
$names = @($s.Steps | ForEach-Object { [string]$_.Step })
Check ('4d steps: ' + ($names -join ', ')) (($names -contains 'Copy kept exactly') -and ($names -contains 'Unread areas'))
Check ('4e no step changed the copy') (-not @($names | Where-Object { $_ -in @('New disk ID', 'Recovery partition moved to the end of the disk', 'Windows partition made bigger', 'Start files written', 'Disk switched on') }).Count)
$ua = @($s.Steps | Where-Object { $_.Step -eq 'Unread areas' })[0]
Check ('4f unread areas: ' + $ua.Message) ($ua.Message -match '^none')
$f4 = [string]$s.Folder
$pj = Get-Content -LiteralPath (Join-Path $f4 'pair.json') -Raw | ConvertFrom-Json
Check ('5a pair.json: Mode ' + $pj.Mode + ', Old.Key ' + $pj.Old.Key) ($pj.Mode -eq 'every-byte' -and [string]$pj.Old.Key -eq (Get-EfIdentity $o -NoLayout))
$pl = Get-Content -LiteralPath (Join-Path $f4 'plan.json') -Raw | ConvertFrom-Json
Check ('5b plan.json says EveryByte') ([bool]$pl.EveryByte)

# ---- 5 the modes never go on from each other
Check ('5c used-space mode does not find the every-byte folder') (-not (Find-EffigiCopyFolder -Root $copies -Old $o -New $n -Mode 'used'))
Check ('5d every-byte mode finds it') ((Find-EffigiCopyFolder -Root $copies -Old $o -New $n -Mode 'every-byte') -eq $f4)
Start-Worker (New-Job @{ EveryByte = $false }) 'job-used'
$s5 = Get-St $st
Check ('5e a used-space copy of the same pair: state ' + $s5.State + ', its own folder') ($s5.State -eq 'done' -and [string]$s5.Folder -and [string]$s5.Folder -ne $f4)
$pj5 = Get-Content -LiteralPath (Join-Path ([string]$s5.Folder) 'pair.json') -Raw | ConvertFrom-Json
Check ('5f its pair.json says Mode used') ($pj5.Mode -eq 'used')
Check ('5g every-byte mode still finds only its own folder') ((Find-EffigiCopyFolder -Root $copies -Old $o -New $n -Mode 'every-byte') -eq $f4)
$info = Get-EffigiCopyInfo $f4
Check ('5h Get-EffigiCopyInfo: Mode ' + $info.Mode + ', done ' + $info.Done) ($info.Mode -eq 'every-byte' -and $info.Done)

# ---- 6 an unreadable area in the gap
$badAt = $gapAt + 1 * $MiB
$hm = Join-Path $w 'badtest.map'
Write-Map $hm @(('0x0 0x{0:X} +' -f $badAt), ('0x{0:X} 0x10000 -' -f $badAt), ('0x{0:X} 0x{1:X} +' -f ($badAt + 65536), ($oldSize - $badAt - 65536)))
$st6 = Join-Path $w 'status6.json'
Start-Worker (New-Job @{ NewNumber = 3; StatusPath = $st6; TestBadMap = $hm }) 'job-bad'
$s6 = Get-St $st6
Check ('6a with an unreadable area: state ' + $s6.State + ', ' + $s6.Bad + ' bytes unreadable - ' + $s6.Message) ($s6.State -eq 'done' -and [long]$s6.Bad -eq 65536)
$uaf = Join-Path ([string]$s6.Folder) 'unreadable-areas.txt'
$uat = ''; if (Test-Path -LiteralPath $uaf) { $uat = Get-Content -LiteralPath $uaf -Raw }
Check ('6b unreadable-areas.txt names it: ' + (($uat -split "`r?`n" | Where-Object { $_ }) -join ' | ')) ($uat -match ('(?m)^' + $badAt + ' to ' + ($badAt + 65536) + ' '))
$ur = @(Get-EffigiUnreadRuns -Map (Join-Path ([string]$s6.Folder) 'copy.map') -DomainFile (Join-Path ([string]$s6.Folder) 'domain.map'))
Check ('6c Get-EffigiUnreadRuns: ' + (($ur | ForEach-Object { [string]$_[0] + '-' + [string]$_[1] }) -join ', ')) ($ur.Count -eq 1 -and [long]$ur[0][0] -eq $badAt -and [long]$ur[0][1] -eq $badAt + 65536)
Check ('6d everything else identical (before and after the bad area)') ((Get-RangeHash $new3 0 $badAt) -eq (Get-RangeHash $old 0 $badAt) -and (Get-RangeHash $new3 ($badAt + 65536) ($oldSize - $badAt - 65536)) -eq (Get-RangeHash $old ($badAt + 65536) ($oldSize - $badAt - 65536)))

# ---- 7 disk to .img
$volE = Join-Path $w 'vol-e'; New-Item -ItemType Directory -Force -Path $volE | Out-Null
$img = Join-Path $volE 'every.img'
$st7 = Join-Path $w 'status7.json'
Start-Worker (New-Job @{ NewNumber = -1; NewImage = $img; StatusPath = $st7 }) 'job-img'
$s7 = Get-St $st7
Check ('7a disk to .img: state ' + $s7.State + ' - ' + $s7.Message) ($s7.State -eq 'done')
$ok7 = (Test-Path -LiteralPath $img) -and ((Get-Item $img).Length -eq $oldSize) -and ((Get-RangeHash $img 0 $oldSize) -eq $oldHash)
Check ('7b the image holds every byte of the From disk') $ok7
$n7 = @($s7.Steps | ForEach-Object { [string]$_.Step })
Check ('7c steps: ' + ($n7 -join ', ')) (($n7 -contains 'Copy kept exactly') -and -not ($n7 -contains 'Disk kept hidden from Windows'))

# ---- 8 Get-EffigiEveryByteCopies
$ec = @(Get-EffigiEveryByteCopies -Root $copies -Old $o)
Check ('8a every-byte copies of the From disk: ' + $ec.Count) ($ec.Count -eq 3)
Check ('8b never the used-space one') (-not @($ec | Where-Object { $_.Folder -eq [string]$s5.Folder }).Count)
$eimg = @($ec | Where-Object { $_.IsImage })[0]
Check ('8c the image copy names its file: ' + $(if ($eimg) { $eimg.Target } else { '-' })) ($eimg -and ([IO.Path]::GetFullPath($eimg.Target)).ToLowerInvariant() -eq ([IO.Path]::GetFullPath($img)).ToLowerInvariant() -and $eimg.Done)
# a From disk with no serial whose layout changed (a table written back): found by Old.Key
$o2 = $o.PSObject.Copy(); $o2.Serial = ''; $o2.Identity = Get-EfIdentity $o2
$c2 = Join-Path $w 'copies-noserial'
$fk = New-EffigiCopyFolder -Root $c2 -Old $o2 -New $n -Mode 'every-byte'
$o3 = $o2.PSObject.Copy(); $o3.Partitions = @($o2.Partitions)[0..0]; $o3.Identity = Get-EfIdentity $o3
Check ('8d the changed layout gives another identity') ($o3.Identity -ne $o2.Identity)
Check ('8e found by Old.Key all the same') (@(Get-EffigiEveryByteCopies -Root $c2 -Old $o3 | Where-Object { $_.Folder -eq $fk }).Count -eq 1)

# ---- 9 Get-EffigiUnreadRuns on hand-made maps
$dm = Join-Path $w 'u-domain.map'; $mm = Join-Path $w 'u-copy.map'
Write-Map $dm @('0x0 0x1000 ?', '0x1000 0x9000 +', '0xA000 0x6000 ?')
Write-Map $mm @('0x0 0x2000 +', '0x2000 0x1000 -', '0x3000 0x1000 ?', '0x4000 0x2000 +', '0x6000 0x1000 /')
$r9 = @(Get-EffigiUnreadRuns -Map $mm -DomainFile $dm)
$t9 = ($r9 | ForEach-Object { '{0:X}-{1:X}' -f $_[0], $_[1] }) -join ','
Check ('9a bad, not tried and outside the map all count, merged: ' + $t9) ($t9 -eq '2000-4000,6000-A000')
Write-Map $mm @('0x0 0x10000 +')
Check ('9b all read: nothing') (@(Get-EffigiUnreadRuns -Map $mm -DomainFile $dm).Count -eq 0)
Check ('9c no map yet: the whole domain') ((@(Get-EffigiUnreadRuns -Map (Join-Path $w 'none.map') -DomainFile $dm) | ForEach-Object { '{0:X}-{1:X}' -f $_[0], $_[1] }) -join ',' -eq '1000-A000')

Write-Host ('')
Write-Host ($(if ($script:fails) { [string]$script:fails + ' FAILED' } else { 'ALL PASSED' }))
exit $script:fails
