<#
  tests\effigi\test-effigi.ps1 - checks Effigi's engine (owntools\IanitorEffigi.ps1) and worker
  (owntools\IanitorEffigiWorker.ps1) on IMAGE FILES only: no disk is opened, nothing needs elevation.
  Usage:  & '<repo>\tests\effigi\test-effigi.ps1' -Work '<scratch folder>' -Bin '<folder with ddrescue.exe, sgdisk64.exe>'
                -NtfsBin '<folder with the ntfs-3g tools (mkntfs, ntfscp, ntfscat, ntfscluster)>'
  Exit code = number of failures. ASCII only. The work folder must be on the same drive as the images (sgdisk64).

  Test disks (made here): old.img 256 MiB GPT = EFI 32 MiB (random) + MSR 16 MiB + NTFS "WINDOWS" 150 MiB (free space
  filled with 0xAA before mkntfs, test files copied in with ntfscp) + NTFS recovery "Windows RE" at the end (type,
  name, attribute 8000000000000001). new.img 400 MiB empty. small.img 200 MiB. mbr-old.img 64 MiB MBR with one NTFS.
  1  table read (kinds, offsets), probe (NTFS also inside the recovery type), Windows partition picked
  2  refusals: smaller new disk (514A), other sector size, the old disk itself, the stick
  3  device check: the image read through ddrescue = read natively; a wrong device name stops
  4  plan: order (527A), recovery to the end (515A), used space from $Bitmap (513B/4B) = what ntfsinfo says, domain map
     contiguous and inside the disk; a second plan reads no bitmap again (kept in the folder)
  5  worker with a slow read: Stop keeps the map (state stopped); started again it goes on in the SAME folder (517A)
     and finishes; table backups of both disks in the folder
  6  the copy: sgdisk -v clean, new disk GUID, recovery entry at the end with its type / name / attributes, recovery
     and EFI bytes identical, every test file identical, a free area of the old NTFS NOT copied (stays zero)
  7  unreadable areas (ddrescue test mode): exactly that area bad in the map, the file there listed (528A)
  8  MBR disk: copy, new MBR signature, the test file identical, the rest of sector 0 unchanged
  9  the VM test bugs (4 Dec): the signature written as whole sectors (a stream that takes nothing else); Go on
     after Stop finds the To disk with the copied table on it (Test-EffigiSameTo); the old boot list moved off the
     copy before bcdboot /c (Move-EfOldBcd); the start-files row when the disk is not switched on
#>
param([Parameter(Mandatory = $true)][string]$Work, [Parameter(Mandatory = $true)][string]$Bin, [Parameter(Mandatory = $true)][string]$NtfsBin)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$worker = Join-Path $repo 'owntools\IanitorEffigiWorker.ps1'
. (Join-Path $repo 'owntools\IanitorEffigi.ps1')
$script:fails = 0
function Check([string]$what, [bool]$ok) { if ($ok) { Write-Host ('PASS ' + $what) } else { Write-Host ('FAIL ' + $what) -ForegroundColor Red; $script:fails++ } }
function Sha([string]$f) { (Get-FileHash -Algorithm SHA256 -LiteralPath $f).Hash }
function ShaBytes([byte[]]$b) { [BitConverter]::ToString(([Security.Cryptography.SHA256]::Create()).ComputeHash($b)) }
function New-Img([string]$p, [long]$size) { $fs = [IO.File]::Create($p); $fs.SetLength($size); $fs.Close() }
function Read-Range([string]$p, [long]$off, [int]$len) { $fs = [IO.File]::Open($p, 'Open', 'Read', 'ReadWrite'); try { $fs.Position = $off; $b = New-Object byte[] $len; $n = 0; while ($n -lt $len) { $r = $fs.Read($b, $n, $len - $n); if ($r -le 0) { break }; $n += $r }; return ,$b } finally { $fs.Close() } }
function Put-File([string]$img, [long]$off, [string]$src) {
    $o = [IO.File]::Open($img, 'Open', 'ReadWrite'); $i = [IO.File]::OpenRead($src)
    try { $o.Position = $off; $i.CopyTo($o) } finally { $i.Close(); $o.Close() }
}
function Get-Part([string]$img, [long]$off, [long]$size, [string]$out) {
    $i = [IO.File]::Open($img, 'Open', 'Read', 'ReadWrite'); $o = [IO.File]::Create($out)
    try { $i.Position = $off; $buf = New-Object byte[] (4MB); $left = $size; while ($left -gt 0) { $n = $i.Read($buf, 0, [int][math]::Min([long]$buf.Length, $left)); if ($n -le 0) { break }; $o.Write($buf, 0, $n); $left -= $n } } finally { $i.Close(); $o.Close() }
}
function Nat([string]$exe, [string[]]$a, [string]$dir = '') { return (Invoke-EfNative (Join-Path $NtfsBin $exe) $a $dir) }
function Sg([string[]]$a, [string]$img) { return (Invoke-EfNative (Join-Path $Bin 'sgdisk64.exe') ($a + @(Split-Path -Leaf $img)) (Split-Path -Parent $img)) }
function New-Ntfs([string]$file, [long]$size, [long]$startLba, [string]$label, [byte]$fill) {
    $b = New-Object byte[] (1MB); for ($i = 0; $i -lt $b.Length; $i++) { $b[$i] = $fill }
    $fs = [IO.File]::Create($file)
    try { $left = $size; while ($left -gt 0) { $c = [int][math]::Min([long]$b.Length, $left); $fs.Write($b, 0, $c); $left -= $c } } finally { $fs.Close() }
    $x = Nat 'mkntfs.exe' @('-F', '-Q', '-q', '-L', $label, '-p', [string]$startLba, (Split-Path -Leaf $file)) (Split-Path -Parent $file)
    if ($x.Code -ne 0) { throw ('mkntfs failed: ' + $x.Text) }
}
function Start-Worker([hashtable]$job, [string]$name, [switch]$NoWait) {
    $jf = Join-Path $run ($name + '.json')
    [IO.File]::WriteAllText($jf, ($job | ConvertTo-Json -Depth 4), (New-Object Text.ASCIIEncoding))
    $p = Start-Process -FilePath (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $worker + '"'), '-Job', ('"' + $jf + '"')) -WindowStyle Hidden -PassThru
    if (-not $NoWait) { $p.WaitForExit() }
    return $p
}
function Get-St([string]$f) { try { return (Get-Content -LiteralPath $f -Raw | ConvertFrom-Json) } catch { return $null } }

$run = Join-Path $Work ('effigi-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Force -Path $run | Out-Null
Write-Host ('work: ' + $run)
$tools = Get-EffigiTools -Bin $Bin -NtfsBin $NtfsBin
Check ('0 tools found: ' + (@('Ddrescue', 'Sgdisk', 'NtfsCat', 'NtfsCluster') | ForEach-Object { $_ + '=' + [bool]$tools.$_ }) -join ' ') ($tools.Ok -and $tools.NtfsCat -and $tools.NtfsCluster)

# ---- the test disks
$old = Join-Path $run 'old.img'; $new = Join-Path $run 'new.img'; $small = Join-Path $run 'small.img'
New-Img $old (256MB); New-Img $new (400MB); New-Img $small (200MB)
$x = Sg @('-o', '-n', '1:2048:+32M', '-t', '1:EF00', '-n', '2:0:+16M', '-t', '2:0C01', '-n', '3:0:+150M', '-t', '3:0700', '-c', '3:Basic data partition',
          '-n', '4:0:0', '-t', '4:2700', '-c', '4:Windows RE', '-A', '4:=:8000000000000001') $old
if ($x.Code -ne 0) { throw ('sgdisk could not make old.img: ' + $x.Text) }
$t0 = Read-EffigiTable -Target $old -Size (Get-Item $old).Length
$p = @{}; foreach ($q in $t0.Partitions) { $p[$q.Index] = $q }
$rnd = New-Object Random 504
$efi = New-Object byte[] ([int]$p[1].Size); $rnd.NextBytes($efi); $fs = [IO.File]::Open($old, 'Open', 'ReadWrite'); $fs.Position = $p[1].Offset; $fs.Write($efi, 0, $efi.Length); $fs.Close()
$win = Join-Path $run 'mk-win.img'; New-Ntfs $win $p[3].Size ($p[3].Offset / 512) 'WINDOWS' 0xAA
$files = @{}
foreach ($i in 1..6) {
    $f = Join-Path $run ('test' + $i + '.bin'); $b = New-Object byte[] ((1 + $i) * 1MB + 4096 * $i); $rnd.NextBytes($b); [IO.File]::WriteAllBytes($f, $b)
    $x = Nat 'ntfscp.exe' @('-f', '-q', 'mk-win.img', ('test' + $i + '.bin'), ('test' + $i + '.bin')) $run
    if ($x.Code -ne 0) { throw ('ntfscp failed: ' + $x.Text) }
    $files['test' + $i + '.bin'] = (Sha $f)
}
Put-File $old $p[3].Offset $win
$rec = Join-Path $run 'mk-rec.img'; New-Ntfs $rec $p[4].Size ($p[4].Offset / 512) 'RECOVERY' 0x55
$x = Nat 'ntfscp.exe' @('-f', '-q', 'mk-rec.img', 'test1.bin', 'winre.wim') $run
Put-File $old $p[4].Offset $rec
foreach ($f in @($win, $rec)) { Remove-Item -LiteralPath $f -Force }
$fake = Join-Path $run 'disks.json'
@(
    @{ Number = 1; Model = 'Old Disk WD10'; Serial = 'WD-OLD123456'; Image = 'old.img' },
    @{ Number = 2; Model = 'New Disk SSD'; Serial = 'S5NEW987654'; Image = 'new.img' },
    @{ Number = 3; Model = 'Small Disk'; Serial = 'SMALL000111'; Image = 'small.img' },
    @{ Number = 4; Model = 'New Disk 4Kn'; Serial = 'FOURK000222'; Image = 'new.img'; SectorSize = 4096 },
    @{ Number = 5; Model = 'IanitorPE stick'; Serial = 'STICK000333'; Image = 'small.img'; IsStick = $true }
) | ConvertTo-Json | Set-Content -LiteralPath $fake -Encoding Ascii

# ---- 1 table and probe
$disks = @(Get-EffigiDisks -FakeJson $fake)
$o = @($disks | Where-Object Number -eq 1)[0]; $n = @($disks | Where-Object Number -eq 2)[0]
$kinds = (@($o.Partitions | ForEach-Object { $_.Kind }) -join ',')
Check ('1a old disk GPT, kinds ' + $kinds) ($o.Style -eq 'GPT' -and $kinds -eq 'efi,msr,data,recovery')
Check ('1b NTFS found in partition 3 and inside the recovery type (Fs ' + $o.Partitions[2].Fs + ' / ' + $o.Partitions[3].Fs + ')') ($o.Partitions[2].IsNtfs -and $o.Partitions[3].IsNtfs)
Check ('1c recovery name and attributes read: "' + $o.Partitions[3].Name + '" ' + $o.Partitions[3].Attributes) ($o.Partitions[3].Name -eq 'Windows RE' -and $o.Partitions[3].Attributes -eq '8000000000000001')
Check ('1d identity by serial: ' + $o.Identity) ($o.Identity -eq 'serial:WD-OLD123456')

# ---- 2 refusals
$w = @(Test-EffigiNewDisk -Old $o -New (@($disks | Where-Object Number -eq 3)[0])); Check ('2a smaller refused: ' + ($w -join ' ')) ($w.Count -eq 1 -and $w[0] -match 'Too small')
$w = @(Test-EffigiNewDisk -Old $o -New (@($disks | Where-Object Number -eq 4)[0])); Check ('2b other sector size refused: ' + ($w -join ' ')) (($w -join ' ') -match '4096-byte')
$w = @(Test-EffigiNewDisk -Old $o -New $o); Check ('2c the From disk itself refused') (($w -join ' ') -match 'From disk')
$w = @(Test-EffigiNewDisk -Old $o -New (@($disks | Where-Object Number -eq 5)[0])); Check ('2d the stick refused') (($w -join ' ') -match 'stick')
$w = @(Test-EffigiNewDisk -Old $o -New $n); Check ('2e the right new disk is accepted') ($w.Count -eq 0)

# ---- 3 device check
$c = Test-EffigiDeviceMap -Disk $o -Tools $tools -WorkDir $run; Check ('3a device check on the image: ' + $c.Message) $c.Ok
$wrong = $o.PSObject.Copy(); $wrong.Device = $new
$c = Test-EffigiDeviceMap -Disk $wrong -Tools $tools -WorkDir $run; Check ('3b a wrong device name stops: ' + $c.Message) (-not $c.Ok)

# ---- 4 plan
$pf = Join-Path $run 'planonly'; New-Item -ItemType Directory -Force -Path $pf | Out-Null
$plan = Get-EffigiPlan -Old $o -New $n -Tools $tools -Folder $pf
Check ('4a plan: ' + $plan.Message) $plan.Ok
$names = @($plan.Areas | ForEach-Object { if ($_.Kind -eq 'head') { 'head' } else { [string]$_.PartIndex } }) -join ','
Check ('4b order head, Windows, EFI, recovery, MSR: ' + $names) ($names -eq 'head,3,1,4,2')
$mv = $plan.RecoveryMove
$lastUsable = ((400MB / 512) - 32 - 2); $expTo = [long]([math]::Floor((($lastUsable + 1) * 512 - $p[4].Size) / 1MB)) * 1MB
Check ('4c recovery moved to ' + $mv.To + ' (expected ' + $expTo + ')') ($mv -and $mv.To -eq $expTo -and $mv.To + $mv.Size -le ($lastUsable + 1) * 512)
$a3 = @($plan.Areas | Where-Object PartIndex -eq 3)[0]
$ni = Get-Part $old $p[3].Offset $p[3].Size (Join-Path $run 'p3.img')
$info = (Nat 'ntfsinfo.exe' @('-m', '-f', 'p3.img') $run).Text
$cs = [long]([regex]::Match($info, 'Cluster Size:\s*(\d+)').Groups[1].Value); $tot = [long]([regex]::Match($info, 'Volume Size in Clusters:\s*(\d+)').Groups[1].Value); $free = [long]([regex]::Match($info, 'Free Clusters:\s*(\d+)').Groups[1].Value)
Check ('4d used space ' + $a3.Used + ' bytes = ntfsinfo ' + (($tot - $free) * $cs) + ' (' + $a3.Note + ')') ($a3.UsedOnly -and $a3.Used -eq ($tot - $free) * $cs)
$dm = Read-EffigiMap $plan.DomainFile
$contig = $true; $pos = [long]0; foreach ($b in $dm.Blocks) { if ($b[0] -ne $pos) { $contig = $false }; $pos = $b[0] + $b[1] }
Check ('4e domain map contiguous over the whole old disk, ' + $plan.DomainBytes + ' bytes to copy') ($contig -and $pos -eq (Get-Item $old).Length -and $plan.DomainBytes -lt (Get-Item $old).Length)
$bm = Join-Path $pf 'bitmap-p3.bin'; $t1 = (Get-Item $bm).LastWriteTimeUtc; Start-Sleep -Milliseconds 1100
$plan2 = Get-EffigiPlan -Old $o -New $n -Tools $tools -Folder $pf
Check '4f a second plan uses the kept $Bitmap (not read again)' ((Get-Item $bm).LastWriteTimeUtc -eq $t1 -and $plan2.DomainBytes -eq $plan.DomainBytes)
$bigDom = @($dm.Blocks | Where-Object { $_[2] -eq '?' -and $_[0] -ge $p[3].Offset -and ($_[0] + $_[1]) -le ($p[3].Offset + $p[3].Size) -and $_[1] -ge 1MB } | Sort-Object { $_[1] } -Descending)[0]
Remove-Item -LiteralPath (Join-Path $run 'p3.img') -Force

# ---- 5 worker: Stop, then go on in the same folder
$copies = Join-Path $run 'copies'
$st = Join-Path $run 'status.json'; $stop = Join-Path $run 'stop.flag'
$job = @{ OldNumber = 1; NewNumber = 2; OldIdentity = $o.Identity; NewIdentity = $n.Identity; CopiesRoot = $copies; Bin = $Bin; NtfsBin = $NtfsBin
          StatusPath = $st; StopPath = $stop; FakeJson = $fake; MaxRate = '1M'; TimeoutSec = 0 }
$pr = Start-Worker $job 'job-slow' -NoWait
$deadline = (Get-Date).AddSeconds(90); $seen = $null
while ((Get-Date) -lt $deadline -and -not $pr.HasExited) { Start-Sleep -Milliseconds 500; $s = Get-St $st; if ($s -and $s.Phase -eq 'Copying' -and [long]$s.Rescued -gt 4MB) { $seen = $s; break } }
New-Item -ItemType File -Force -Path $stop | Out-Null
$pr.WaitForExit(60000) | Out-Null
$s = Get-St $st
Check ('5a Stop during the copy: state ' + $s.State + ', ' + $s.Rescued + ' bytes copied of ' + $s.Domain) ($seen -and $s.State -eq 'stopped' -and [long]$s.Rescued -gt 0 -and [long]$s.Rescued -lt [long]$s.Domain)
Remove-Item -LiteralPath $stop -Force
$folders1 = @(Get-ChildItem -LiteralPath $copies -Directory)
$job.MaxRate = ''
[void](Start-Worker $job 'job-go-on')
$s = Get-St $st
$folders2 = @(Get-ChildItem -LiteralPath $copies -Directory)
Check ('5b started again: state ' + $s.State + ' - ' + $s.Message) ($s.State -eq 'done')
Check ('5c it went on in the same folder (517A): ' + ($folders2 | ForEach-Object { $_.Name }) -join ', ') ($folders1.Count -eq 1 -and $folders2.Count -eq 1 -and (Get-Content -LiteralPath (Join-Path $folders2[0].FullName 'effigi.log') -Raw) -match 'going on in this folder')
$tb = @(Get-ChildItem -LiteralPath (Join-Path $folders2[0].FullName 'tables') -Directory)
Check ('5d table backups of both disks in the copy folder: ' + $tb.Count) ($tb.Count -eq 2)
foreach ($l in @(Get-Content -LiteralPath (Join-Path $folders2[0].FullName 'effigi.log') | Where-Object { $_ -match 'OK -|FAILED -|END ' })) { Write-Host ('     ' + $l) }

# ---- 6 the copy
$x = Sg @('-v') $new
Check '6a sgdisk -v on the copy: no problems' ($x.Text -match 'No problems found')
$tn = Read-EffigiTable -Target $new -Size (Get-Item $new).Length
$np = @{}; foreach ($q in $tn.Partitions) { $np[$q.Index] = $q }
Check ('6b new disk GUID ' + $tn.DiskGuid + ' differs from ' + $t0.DiskGuid) ($tn.DiskGuid -and $tn.DiskGuid -ne $t0.DiskGuid)
Check ('6c recovery entry at ' + $np[4].Offset + ' with type, name, attributes kept') ($np[4].Offset -eq $expTo -and $np[4].Size -eq $p[4].Size -and $np[4].TypeGuid -eq $script:EfGptRec -and $np[4].Name -eq 'Windows RE' -and $np[4].Attributes -eq '8000000000000001')
Check '6d other partitions where they were' ($np[1].Offset -eq $p[1].Offset -and $np[2].Offset -eq $p[2].Offset -and $np[3].Offset -eq $p[3].Offset -and $np[3].Size -eq $p[3].Size)
# the recovery partition is NTFS too, so only its used space is copied: its file and its boot area must be the same
Get-Part $new $expTo $p[4].Size (Join-Path $run 'n4.img')
$out = Join-Path $run 'back-winre.wim'
$r = Invoke-EfToFile (Join-Path $NtfsBin 'ntfscat.exe') @('-f', (Join-Path $run 'n4.img'), 'winre.wim') $out ($out + '.err')
$fx4 = Nat 'ntfsfix.exe' @('-n', 'n4.img') $run
Remove-Item -LiteralPath (Join-Path $run 'n4.img') -Force
Check ('6e recovery partition at its new place: winre.wim identical, boot sector identical, ntfsfix -n exit ' + $fx4.Code) ($r.Code -eq 0 -and (Sha $out) -eq $files['test1.bin'] -and $fx4.Code -eq 0 -and (ShaBytes (Read-Range $old $p[4].Offset 4096)) -eq (ShaBytes (Read-Range $new $expTo 4096)))
Check '6f EFI partition bytes identical' ((ShaBytes (Read-Range $old $p[1].Offset ([int]$p[1].Size))) -eq (ShaBytes (Read-Range $new $p[1].Offset ([int]$p[1].Size))))
Get-Part $new $p[3].Offset $p[3].Size (Join-Path $run 'n3.img')
$bad = 0
foreach ($k in $files.Keys) {
    $out = Join-Path $run ('back-' + $k)
    $r = Invoke-EfToFile (Join-Path $NtfsBin 'ntfscat.exe') @('-f', (Join-Path $run 'n3.img'), $k) $out ($out + '.err')
    if ($r.Code -ne 0 -or (Sha $out) -ne $files[$k]) { $bad++ }
}
Check ('6g every test file identical on the copy (' + $files.Count + ' files, ' + $bad + ' differ)') ($bad -eq 0)
$fx = Nat 'ntfsfix.exe' @('-n', 'n3.img') $run
Check ('6h ntfsfix -n on the copied NTFS: exit ' + $fx.Code) ($fx.Code -eq 0)
Remove-Item -LiteralPath (Join-Path $run 'n3.img') -Force
if ($bigDom) {
    $mid = [long]($bigDom[0] + [math]::Floor($bigDom[1] / 2 / 4096) * 4096)
    $ob = Read-Range $old $mid 4096; $nb = Read-Range $new $mid 4096
    Check ('6i a free area of the old NTFS (at ' + $mid + ') was not copied: old 0x' + $ob[0].ToString('X2') + ', new 0x' + $nb[0].ToString('X2')) ($ob[0] -eq 0xAA -and @($nb | Where-Object { $_ -ne 0 }).Count -eq 0)
} else { Check '6i a free area of 1 MiB+ inside the NTFS to check' $false }

# ---- 7 unreadable areas
$new2 = Join-Path $run 'new2.img'; New-Img $new2 (400MB)
$j2 = Get-Content -LiteralPath $fake -Raw | ConvertFrom-Json
$j2 = @($j2) + @([pscustomobject]@{ Number = 6; Model = 'New Disk Two'; Serial = 'S5TWO555666'; Image = 'new2.img' })
$fake2 = Join-Path $run 'disks2.json'; $j2 | ConvertTo-Json | Set-Content -LiteralPath $fake2 -Encoding Ascii
# the bad area: 64 KiB in the middle of test6.bin (its clusters from ntfscluster -I on the old partition)
Get-Part $old $p[3].Offset $p[3].Size (Join-Path $run 'o3.img')
$ls = (Nat 'ntfsls.exe' @('-f', '-i', 'o3.img') $run).Out
$ino = @($ls | Where-Object { $_ -match '^\s*(\d+)\s+test6\.bin' } | ForEach-Object { [regex]::Match($_, '^\s*(\d+)').Groups[1].Value })[0]
$badOff = [long]-1
for ($sec = 0; $sec -lt ($p[3].Size / 512) -and $badOff -lt 0; $sec += 2048) {
    $hit = (Nat 'ntfscluster.exe' @('-f', '-s', ([string]$sec + '-' + [string]($sec + 127)), 'o3.img') $run).Text
    if ($hit -match 'test6\.bin') { $badOff = $p[3].Offset + [long]$sec * 512 }
}
Remove-Item -LiteralPath (Join-Path $run 'o3.img') -Force
Check ('7a a sector range inside test6.bin found (inode ' + $ino + ') at ' + $badOff) ($badOff -ge 0)
$hm = Join-Path $run 'badtest.map'
$lines = @('0x0 + 1', ('0x0 0x{0:X} +' -f $badOff), ('0x{0:X} 0x10000 -' -f $badOff), ('0x{0:X} 0x{1:X} +' -f ($badOff + 65536), ((Get-Item $old).Length - $badOff - 65536)))
[IO.File]::WriteAllLines($hm, [string[]]$lines, (New-Object Text.ASCIIEncoding))
$st2 = Join-Path $run 'status2.json'
$job2 = @{ OldNumber = 1; NewNumber = 6; CopiesRoot = (Join-Path $run 'copies2'); Bin = $Bin; NtfsBin = $NtfsBin; StatusPath = $st2; StopPath = $stop; FakeJson = $fake2; TestBadMap = $hm; TimeoutSec = 0 }
[void](Start-Worker $job2 'job-bad')
$s = Get-St $st2
Check ('7b copy with an unreadable area: state ' + $s.State + ', ' + $s.Bad + ' bytes unreadable - ' + $s.Message) ($s.State -eq 'done' -and [long]$s.Bad -eq 65536)
$uf = Join-Path ([string]$s.Folder) 'unreadable-files.txt'
$ut = ''; if (Test-Path -LiteralPath $uf) { $ut = Get-Content -LiteralPath $uf -Raw }
Check ('7c unreadable-files.txt names test6.bin: ' + (($ut -split "`r?`n" | Where-Object { $_ }) -join ' | ')) ($ut -match 'test6\.bin')

# ---- 8 MBR disk
$mo = Join-Path $run 'mbr-old.img'; $mn = Join-Path $run 'mbr-new.img'
New-Img $mo (64MB); New-Img $mn (80MB)
$mbr = New-Object byte[] 512; [Array]::Copy([BitConverter]::GetBytes([uint32]0x12345678), 0, $mbr, 440, 4)
$cnt = [uint32]((64MB / 512) - 2048); $mbr[446] = 0x80; $mbr[446 + 4] = 0x07
[Array]::Copy([BitConverter]::GetBytes([uint32]2048), 0, $mbr, 446 + 8, 4); [Array]::Copy([BitConverter]::GetBytes($cnt), 0, $mbr, 446 + 12, 4)
$mbr[510] = 0x55; $mbr[511] = 0xAA
$fs = [IO.File]::Open($mo, 'Open', 'ReadWrite'); $fs.Write($mbr, 0, 512); $fs.Close()
$mp = Join-Path $run 'mk-mbr.img'; New-Ntfs $mp ([long]$cnt * 512) 2048 'MBRDATA' 0x00
[void](Nat 'ntfscp.exe' @('-f', '-q', 'mk-mbr.img', 'test2.bin', 'test2.bin') $run)
Put-File $mo (2048 * 512) $mp; Remove-Item -LiteralPath $mp -Force
$fake3 = Join-Path $run 'disks3.json'
@(@{ Number = 7; Model = 'Old MBR'; Serial = ''; Image = 'mbr-old.img' }, @{ Number = 8; Model = 'New MBR'; Serial = ''; Image = 'mbr-new.img' }) | ConvertTo-Json | Set-Content -LiteralPath $fake3 -Encoding Ascii
$st3 = Join-Path $run 'status3.json'
[void](Start-Worker @{ OldNumber = 7; NewNumber = 8; CopiesRoot = (Join-Path $run 'copies3'); Bin = $Bin; NtfsBin = $NtfsBin; StatusPath = $st3; StopPath = $stop; FakeJson = $fake3; TimeoutSec = 0 } 'job-mbr')
$s = Get-St $st3
Check ('8a MBR copy: state ' + $s.State + ' - ' + $s.Message) ($s.State -eq 'done')
$sigN = [BitConverter]::ToUInt32((Read-Range $mn 0 512), 440)
Check ('8b new MBR signature ' + $sigN.ToString('X8') + ' (old 12345678)') ($sigN -ne 0 -and $sigN -ne 0x12345678)
Get-Part $mn (2048 * 512) ([long]$cnt * 512) (Join-Path $run 'mn1.img')
$out = Join-Path $run 'back-mbr-test2.bin'
$r = Invoke-EfToFile (Join-Path $NtfsBin 'ntfscat.exe') @('-f', (Join-Path $run 'mn1.img'), 'test2.bin') $out ($out + '.err')
Check '8c the test file identical on the MBR copy' ($r.Code -eq 0 -and (Sha $out) -eq $files['test2.bin'])
Remove-Item -LiteralPath (Join-Path $run 'mn1.img') -Force
$s0 = Read-Range $mn 0 512; $o0 = Read-Range $mo 0 512
$same = $true; for ($i = 0; $i -lt 512; $i++) { if (($i -lt 440 -or $i -gt 443) -and $s0[$i] -ne $o0[$i]) { $same = $false } }
Check '8d the rest of the MBR sector is the old one (boot code, entries, 55AA)' $same

# ---- 9 the three bugs of the VM test (4 Dec)
# 9a a disk takes whole sectors only: the MBR signature is written as a whole patched sector
Add-Type -TypeDefinition @'
public class EfSectorOnlyStream : System.IO.MemoryStream {
    public int Writes = 0;
    public EfSectorOnlyStream(byte[] b) : base() { base.Write(b, 0, b.Length); base.Position = 0; }
    public override void Write(byte[] buffer, int offset, int count) {
        if ((this.Position % 512) != 0 || (count % 512) != 0) { throw new System.IO.IOException("not whole sectors"); }
        Writes++; base.Write(buffer, offset, count);
    }
    public override void Close() { }
}
'@
$disk = New-Object byte[] 4096; for ($i = 0; $i -lt 4096; $i++) { $disk[$i] = [byte]($i % 251) }
$script:SectorStream = New-Object EfSectorOnlyStream (, $disk)
$origOpen = ${function:Open-PbStream}
function Open-PbStream { param([string]$Target, [switch]$Write) return $script:SectorStream }
$sig9 = [byte[]](0xDE, 0xAD, 0xBE, 0xEF)
$err9 = ''; try { Write-EfBytes 'fake' 440 $sig9 512 } catch { $err9 = $_.Exception.Message }
$after9 = $script:SectorStream.ToArray()
$ok9 = ($err9 -eq '') -and ($script:SectorStream.Writes -eq 1) -and ($after9[440] -eq 0xDE) -and ($after9[443] -eq 0xEF)
for ($i = 0; $i -lt 4096; $i++) { if (($i -lt 440 -or $i -gt 443) -and $after9[$i] -ne $disk[$i]) { $ok9 = $false } }
Check ('9a the signature is written as one whole sector, the rest unchanged' + $(if ($err9) { ' (' + $err9 + ')' } else { '' })) $ok9
$script:SectorStream = New-Object EfSectorOnlyStream (, $disk)
$err9 = ''; try { Write-EfBytes 'fake' 510 ([byte[]](1, 2, 3, 4)) 512 } catch { $err9 = $_.Exception.Message }
$after9 = $script:SectorStream.ToArray()
Check '9b bytes across a sector edge: two whole sectors written' (($err9 -eq '') -and ($after9[511] -eq 2) -and ($after9[512] -eq 3) -and ($after9[513] -eq 4) -and ($after9[514] -eq $disk[514]))
Set-Item -Path Function:\Open-PbStream -Value $origOpen

# 9c Go on after Stop: the To disk now holds the From disk's table (a disk without a serial is told by its layout)
$pOld = @([pscustomobject]@{ Offset = 1048576; Size = 104857600 }, [pscustomobject]@{ Offset = 105906176; Size = 52428800 })
$dOld = [pscustomobject]@{ Model = 'Msft Virtual Disk'; Serial = ''; Size = 85899345920; Partitions = $pOld }
$dEmpty = [pscustomobject]@{ Model = 'Msft Virtual Disk'; Serial = ''; Size = 107374182400; Partitions = @() }
$dEmpty | Add-Member Identity (Get-EfIdentity $dEmpty)
$dNow = [pscustomobject]@{ Model = 'Msft Virtual Disk'; Serial = ''; Size = 107374182400; Partitions = $pOld }
$dNow | Add-Member Identity (Get-EfIdentity $dNow)
$dOther = [pscustomobject]@{ Model = 'Msft Virtual Disk'; Serial = ''; Size = 107374182400; Partitions = @([pscustomobject]@{ Offset = 1048576; Size = 999 }) }
$dOther | Add-Member Identity (Get-EfIdentity $dOther)
$dBig = [pscustomobject]@{ Model = 'Msft Virtual Disk'; Serial = ''; Size = 200000000000; Partitions = $pOld }
$dBig | Add-Member Identity (Get-EfIdentity $dBig)
Check '9c the same To disk as picked' (Test-EffigiSameTo -Picked $dEmpty.Identity -New $dEmpty -Old $dOld)
Check '9d going on in its folder, the copied table on it: taken' (Test-EffigiSameTo -Picked $dEmpty.Identity -New $dNow -Old $dOld -Resumed)
Check '9e the copied table, but not going on in a folder: refused' (-not (Test-EffigiSameTo -Picked $dEmpty.Identity -New $dNow -Old $dOld))
Check '9f going on, but a table that is not the From disk''s: refused' (-not (Test-EffigiSameTo -Picked $dEmpty.Identity -New $dOther -Old $dOld -Resumed))
Check '9g going on, but another size: refused' (-not (Test-EffigiSameTo -Picked $dEmpty.Identity -New $dBig -Old $dOld -Resumed))
Check '9h a disk with a serial: told by the serial only' (-not (Test-EffigiSameTo -Picked 'serial:ABC' -New $dNow -Old $dOld -Resumed))

# 9i bcdboot gets a fresh boot list: the copied BCD (and its logs) moved to the copy folder, other files stay
foreach ($fwv in @(@('UEFI', 'EFI\Microsoft\Boot'), @('BIOS', 'Boot'))) {
    $sys = Join-Path $run ('sys-' + $fwv[0]); $bd = Join-Path $sys $fwv[1]; $cf = Join-Path $run ('copyf-' + $fwv[0])
    New-Item -ItemType Directory -Force -Path $bd, $cf | Out-Null
    foreach ($n in 'BCD', 'BCD.LOG', 'BCD.LOG1', 'bootmgfw.efi') { [IO.File]::WriteAllText((Join-Path $bd $n), ('x' + $n)) }
    foreach ($n in 'BCD', 'BCD.LOG', 'BCD.LOG1') { (Get-Item -LiteralPath (Join-Path $bd $n)).Attributes = 'Hidden, System' }
    $note = Move-EfOldBcd -SystemRoot ($sys + '\') -Firmware $fwv[0] -Folder $cf
    $kept = @(Get-ChildItem -LiteralPath (Join-Path $cf 'bcd-old') -File -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.Name } | Sort-Object)
    $left = @(Get-ChildItem -LiteralPath $bd -File -Force | ForEach-Object { $_.Name })
    $okb = (($kept -join ',') -eq 'BCD,BCD.LOG,BCD.LOG1') -and (($left -join ',') -eq 'bootmgfw.efi') -and ([IO.File]::ReadAllText((Join-Path $cf 'bcd-old\BCD')) -eq 'xBCD')
    Check ('9i ' + $fwv[0] + ': the old boot list moved to the copy folder (' + $note + ')') $okb
}
$note = Move-EfOldBcd -SystemRoot ((Join-Path $run 'sys-none') + '\') -Firmware 'UEFI' -Folder (Join-Path $run 'copyf-none')
Check ('9j no boot list: nothing moved, no error (' + $note + ')') ($note -like 'no old boot list*')
$src = Get-Content -LiteralPath (Join-Path $repo 'owntools\IanitorEffigi.ps1') -Raw
Check '9k bcdboot is run with /c, after the old list is moved' ($src -match "Move-EfOldBcd -SystemRoot[^\r\n]*\r?\n[^\r\n]*\r?\n[^\r\n]*'/f', \`$fw, '/c'")
Check '9l the start-files step has a row when the disk is not switched on' ($src -match "elseif \(\`$Plan\.Windows\) \{ & \`$add 'Start files written' \`$false 'not done: the disk is not switched on' \}")

# 9m (2436) bcdboot failed: the old boot list is put back from the copy folder
$sysR = Join-Path $run 'sys-restore'; $bdR = Join-Path $sysR 'EFI\Microsoft\Boot'; $cfR = Join-Path $run 'copyf-restore'
New-Item -ItemType Directory -Force -Path $bdR, $cfR | Out-Null
foreach ($n in 'BCD', 'BCD.LOG1', 'bootmgfw.efi') { [IO.File]::WriteAllText((Join-Path $bdR $n), ('old' + $n)) }
[void](Move-EfOldBcd -SystemRoot ($sysR + '\') -Firmware 'UEFI' -Folder $cfR)
$goneR = -not (Test-Path -LiteralPath (Join-Path $bdR 'BCD'))
$noteR = Restore-EfOldBcd -SystemRoot ($sysR + '\') -Firmware 'UEFI' -Folder $cfR
Check ('9m the old boot list is back after a failed bcdboot (' + $noteR + ')') ($goneR -and ([IO.File]::ReadAllText((Join-Path $bdR 'BCD')) -eq 'oldBCD') -and (Test-Path -LiteralPath (Join-Path $bdR 'BCD.LOG1')) -and ($noteR -like '*was put back in*'))
$srcB = $src -replace '\s+', ' '
Check '9n a non-zero bcdboot exit puts the old list back' ($srcB -match 'if \(\$x\.Code -ne 0\) \{ \$back = .{0,20}Restore-EfOldBcd')

# 9o (2451) "This is the From disk": a layout identity is not proof; the unique id is
$fOld = [pscustomobject]@{ Model = 'Msft Virtual Disk'; Serial = ''; Size = 107374182400; Partitions = $pOld; Number = 1; Target = '\\.\PhysicalDrive1'; UniqueId = 'AAA'; IsImage = $false; SectorSize = 512; Refuse = @(); IsReadOnly = $false; IsPeHost = $true; ImageFile = ''; Bus = 'SAS' }
$fOld | Add-Member Identity (Get-EfIdentity $fOld)
$fTwin = [pscustomobject]@{ Model = 'Msft Virtual Disk'; Serial = ''; Size = 107374182400; Partitions = $pOld; Number = 2; Target = '\\.\PhysicalDrive2'; UniqueId = 'BBB'; IsImage = $false; SectorSize = 512; Refuse = @(); IsReadOnly = $false; IsPeHost = $true; ImageFile = ''; Bus = 'SAS' }
$fTwin | Add-Member Identity (Get-EfIdentity $fTwin)
Check '9o a twin disk with the same layout (a resumed copy) is not "the From disk"' (@(Test-EffigiNewDisk -Old $fOld -New $fTwin) -notcontains 'This is the From disk.')
$fSame = $fOld.PSObject.Copy()
Check '9p the From disk itself is still refused' (@(Test-EffigiNewDisk -Old $fOld -New $fSame) -contains 'This is the From disk.')

Write-Host ''
Write-Host ('failures: ' + $script:fails + '   work: ' + $run)
exit $script:fails
