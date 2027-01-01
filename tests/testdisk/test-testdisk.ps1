<#
  test-testdisk.ps1 - host tests for TestDisk-I (IanitorTestDisk.ps1 + ianitor-testdisk.ps1), 1396B: image files
  only, on this laptop. No disk is touched.

  The test images are made under -Work from ONE source image (-Source: A-quick.vhd of the format test disks, a 512 MiB
  GPT disk with a Microsoft reserved partition and one NTFS partition "NEWVOL"; made by Make-FormatTestDisks.ps1).
  The source is only read. The images (raw, the VHD footer cut off) lie in a folder whose name has a space in it:
    healthy.img       the disk as it is: TestDisk finds nothing missing
    lost-gpt.img      MBR and both GPT copies zeroed: the NTFS partition must be found and written back
    mbr.img           the same NTFS partition in an MBR table (type 07)
    lost-mbr.img      mbr.img with its MBR zeroed, in a folder with a long name
    bootbad-gpt.img   healthy.img with the NTFS boot sector's size field broken (the backup copy is sound)
    bootbad-mbr.img   mbr.img with the same damage

  Then, with the real TestDisk (-TestDisk testdisk_win.exe, the build that ships): every tested command, what the
  log reader makes of it, a write, both boot sector mends, the partition-table backup on an image, and (unless
  -NoWindow) the window: every state drawn (-RenderAll), and a real find + write through it (-AutoJob).

  Process starts: TestDisk about 14, PowerShell 2 (the window).
  Usage: test-testdisk.ps1 -Work <scratch folder> -Source <A-quick.vhd> -TestDisk <testdisk_win.exe> [-NoWindow]
  (no default paths: the repo keeps no private paths). Exit 0 = all passed.
#>
param(
    [Parameter(Mandatory = $true)][string]$Work,
    [Parameter(Mandatory = $true)][string]$Source,
    [Parameter(Mandatory = $true)][string]$TestDisk,
    [switch]$NoWindow,
    [string]$FilesSource = ''   # 1557B: a disk like -Source whose NTFS partition holds a folder "New stuff" with files (B-quick-write.vhd); else the copy tests are skipped
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repo 'owntools\IanitorPartBackup.ps1')
. (Join-Path $repo 'owntools\IanitorTestDisk.ps1')
$script:Ok = 0; $script:Fail = 0
function Check([bool]$C, [string]$What, [string]$Detail = '') {
    if ($C) { $script:Ok++; Write-Host ('  OK   ' + $What) } else { $script:Fail++; Write-Host ('  FAIL ' + $What + $(if ($Detail) { '  (' + $Detail + ')' } else { '' })) -ForegroundColor Red }
}

$img = Join-Path $Work 'images with space'
$runs = Join-Path $Work 'runs'
New-Item -ItemType Directory -Force -Path $img, $runs | Out-Null

# ---------------------------------------------------------------------------------------------------------------------
# The images
# ---------------------------------------------------------------------------------------------------------------------
function Write-At([string]$File, [int64]$Offset, [byte[]]$Bytes) {
    $f = [System.IO.File]::Open($File, 'Open', 'ReadWrite')
    try { $f.Position = $Offset; $f.Write($Bytes, 0, $Bytes.Length) } finally { $f.Close() }
}
function Read-At([string]$File, [int64]$Offset, [int]$Count) {
    $f = [System.IO.File]::OpenRead($File)
    try { $f.Position = $Offset; $b = New-Object byte[] $Count; [void]$f.Read($b, 0, $Count); return , $b } finally { $f.Close() }
}
Write-Host 'Images'
$healthy = Join-Path $img 'healthy.img'
$src = [System.IO.File]::OpenRead($Source)
try {
    $len = $src.Length - 512   # a fixed VHD: the disk, then a 512-byte footer
    $dst = [System.IO.File]::Create($healthy)
    try {
        $buf = New-Object byte[] 1048576; $left = $len
        while ($left -gt 0) { $n = $src.Read($buf, 0, [int][Math]::Min([int64]$buf.Length, $left)); if ($n -le 0) { break }; $dst.Write($buf, 0, $n); $left -= $n }
    } finally { $dst.Close() }
} finally { $src.Close() }
$secs = (Get-Item -LiteralPath $healthy).Length / 512
Check ($secs -eq 1048576) 'healthy.img is the 512 MiB disk without the VHD footer' ([string]$secs)
$ntfsStart = [int64]32768; $ntfsLen = [int64]1015680
$zero34 = New-Object byte[] (34 * 512); $zero33 = New-Object byte[] (33 * 512)

$lostGpt = Join-Path $img 'lost-gpt.img'; Copy-Item -LiteralPath $healthy -Destination $lostGpt -Force
Write-At $lostGpt 0 $zero34; Write-At $lostGpt (($secs - 33) * 512) $zero33

$mbr = Join-Path $img 'mbr.img'; Copy-Item -LiteralPath $lostGpt -Destination $mbr -Force
$s0 = New-Object byte[] 512
[Array]::Copy([BitConverter]::GetBytes([uint32]0x1E131E13), 0, $s0, 440, 4)
$e = [byte[]](0x00, 0xFE, 0xFF, 0xFF, 0x07, 0xFE, 0xFF, 0xFF)
[Array]::Copy($e, 0, $s0, 446, 8)
[Array]::Copy([BitConverter]::GetBytes([uint32]$ntfsStart), 0, $s0, 454, 4)
[Array]::Copy([BitConverter]::GetBytes([uint32]$ntfsLen), 0, $s0, 458, 4)
$s0[510] = 0x55; $s0[511] = 0xAA
Write-At $mbr 0 $s0

$long = Join-Path $img (('long name ' * 12).Trim()); New-Item -ItemType Directory -Force -Path $long | Out-Null
$lostMbr = Join-Path $long 'lost-mbr.img'; Copy-Item -LiteralPath $mbr -Destination $lostMbr -Force
Write-At $lostMbr 0 (New-Object byte[] 512)

$broken = [byte[]](0x11, 0x22, 0x33, 0x44)
$bootGpt = Join-Path $img 'bootbad-gpt.img'; Copy-Item -LiteralPath $healthy -Destination $bootGpt -Force
Write-At $bootGpt ($ntfsStart * 512 + 0x28) $broken
$bootMbr = Join-Path $img 'bootbad-mbr.img'; Copy-Item -LiteralPath $mbr -Destination $bootMbr -Force
Write-At $bootMbr ($ntfsStart * 512 + 0x28) $broken
$goodField = Read-At $healthy ($ntfsStart * 512 + 0x28) 8

# ---------------------------------------------------------------------------------------------------------------------
# The engine with the real TestDisk
# ---------------------------------------------------------------------------------------------------------------------
function Run([string]$Image, [string]$Job, [string]$Table = '', [int]$Part = 1) {
    $dev = Get-TdDevice -Kind image -Source $Image
    $j = Start-TdJob -Exe $TestDisk -Device $dev -Job $Job -WorkRoot $runs -Table $Table -Part $Part
    $until = (Get-Date).AddSeconds(240)
    while ((Test-TdJob $j) -eq 'running' -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 200 }
    if ((Test-TdJob $j) -eq 'running') { Stop-TdJob $j }
    $r = Read-TdLog -Path $j.Log
    Add-Member -InputObject $r -NotePropertyName Job -NotePropertyValue $j
    return $r
}
function Has($Parts, [int64]$Start, [int64]$Size) { return [bool](@(@($Parts) | Where-Object { $_.Start -eq $Start -and $_.Size -eq $Size }).Count) }

Write-Host 'Commands'
Check ((Get-TdCommand -Job quick -Table gpt) -eq 'partition_gpt,analyze') 'quick on GPT'
Check ((Get-TdCommand -Job mendmbr -Table '' -Part 2) -eq 'advanced,2,boot,noconfirm,backupntfs') 'MBR boot mend of partition 2'
Check ((Get-TdDevice -Kind disk -Number 1) -eq '/dev/sdb') 'disk 1 is /dev/sdb'
$threw = $false; try { [void](Get-TdCommand -Job 'dump') } catch { $threw = $true }
Check $threw 'an untested command is refused'

Write-Host 'healthy.img'
$r = Run $healthy 'quick'
Check ($r.Exited -and -not $r.SyntaxError) 'TestDisk ran to the end' (($r.Errors) -join '; ')
Check ($r.Table -eq 'EFI GPT') 'table type EFI GPT' $r.Table
Check (Has $r.Current $ntfsStart $ntfsLen) 'the current table holds the NTFS partition'
Check (Has $r.Proposed $ntfsStart $ntfsLen) 'the proposed table holds it too'
$missing = @(@($r.Proposed) | Where-Object { -not (Has $r.Current $_.Start $_.Size) })
Check ($missing.Count -eq 0) 'nothing missing: every proposed partition is already in the table'
Check (@($r.Proposed | Where-Object { $_.Label -eq 'NEWVOL' -and $_.Fs -eq 'NTFS' }).Count -eq 1) 'the find is named: NTFS "NEWVOL"'

Write-Host 'lost-gpt.img'
$r = Run $lostGpt 'quick' 'gpt'
Check (@($r.Current).Count -eq 0) 'no current table'
Check (Has $r.Proposed $ntfsStart $ntfsLen) 'Quick Search finds the NTFS partition'
$r = Run $lostGpt 'list' 'gpt'
Check (@($r.Files | Where-Object { $_.Name -eq 'System Volume Information' -and $_.Dir }).Count -eq 1) 'Show files lists its top folder' ((@($r.Files) | ForEach-Object { $_.Name }) -join ', ')
$r = Run $lostGpt 'deeper' 'gpt'
Check (Has $r.Found $ntfsStart $ntfsLen) 'Deeper Search finds it too'
Check (@($r.Found | Where-Object { $_.CannotRecover }).Count -ge 1) 'a find past the disk end is marked cannot be recovered'
Check (-not (Has $r.Proposed 1048447 1015680)) 'that find is not in the proposed table'
$pr = Get-TdProgress $r.Job
Check ($null -ne $pr -and $pr.Pct -ge 90) 'the progress is read (status line or screen)' $(if ($pr) { [string]$pr.Pct } else { 'none' })
Check ($pr.Found -ge 1 -and $pr.State -eq 'done') 'the status line says done and how many partitions were found' ($pr | ConvertTo-Json -Compress)

Write-Host 'Leave a find out (1554A)'
$rq = Run $lostGpt 'quick' 'gpt'
Check (@($rq.Structure).Count -eq 1 -and $rq.Structure[0].No -eq 1 -and $rq.Structure[0].Status -eq 'P' -and $rq.Structure[0].Start -eq $ntfsStart -and $rq.Structure[0].Size -eq $ntfsLen) 'the log reader numbers the finds as TestDisk does' (($rq.Structure | ConvertTo-Json -Compress))
Check ((Get-TdCommand -Job write -Table gpt -Drop @(2, 3)) -eq 'partition_gpt,analyze,status,2,D,status,3,D,noconfirm,write') 'the write command sets the left-out finds to D'
Check ((Get-TdCommand -Job writedeep -Table gpt) -eq 'partition_gpt,analyze,search,noconfirm,write') 'with nothing left out it is the old command'
$mk = { param($n, $s, $z, $l) [pscustomobject]@{ No = 0; Start = [int64]$s; Size = [int64]$z; Label = $l; Fs = 'NTFS' } }
$a = & $mk 1 2048 1000 'TDTEST'; $b = & $mk 2 2500 1000 'OLDDATA'; $c3 = & $mk 3 9000 500 'FREE'
$fake = [pscustomobject]@{ Current = @($a); Proposed = @($a, $b, $c3); Structure = @(
    [pscustomobject]@{ No = 1; Status = 'P'; Start = 2048; Size = 1000 }, [pscustomobject]@{ No = 2; Status = 'P'; Start = 2500; Size = 1000 }, [pscustomobject]@{ No = 3; Status = 'P'; Start = 9000; Size = 500 }) }
$tp = @(Get-TdTickPlan -Result $fake)
Check ($tp.Count -eq 3 -and $tp[0].InTable -and -not $tp[1].InTable) 'a partition already in the table is fixed, finds get a tick'
Check ($tp[2].Tick -and -not $tp[2].Why -and $tp[2].DropNo -eq 3) 'a find that overlaps nothing starts ticked'
Check (-not $tp[1].Tick -and $tp[1].Why -eq 'Left out: it overlaps "TDTEST", so both cannot be in the table. Tick it to write it instead.' -and $tp[1].DropNo -eq 2) 'an overlapping find starts unticked, with the reason' $tp[1].Why
Check ((Get-TdOverlap @($a, $b)) -match 'TDTEST' -and -not (Get-TdOverlap @($a, $c3))) 'overlap is found, and not invented'
$fakeD = [pscustomobject]@{ Current = @(); Proposed = @($a, $c3); Structure = @([pscustomobject]@{ No = 1; Status = 'D'; Start = 2048; Size = 1000 }, [pscustomobject]@{ No = 2; Status = 'P'; Start = 9000; Size = 500 }) }
$tq = @(Get-TdTickPlan -Result $fakeD)
Check (-not $tq[0].Tick -and $tq[0].Why -match 'TestDisk itself' -and $tq[1].Tick) 'a find TestDisk itself starts as D starts unticked'
# the real thing: a find set to D is not written
$dropImg = Join-Path $img 'drop.img'; Copy-Item -LiteralPath $lostGpt -Destination $dropImg -Force
$jDrop = Start-TdJob -Exe $TestDisk -Device (Get-TdDevice -Kind image -Source $dropImg) -Job write -WorkRoot $runs -Table gpt -Drop @(1)
while ((Test-TdJob $jDrop) -eq 'running') { Start-Sleep -Milliseconds 200 }
$rd = Read-TdLog -Path $jDrop.Log
Check ($rd.Exited -and -not $rd.Wrote) 'a table whose only find is left out is not written' ("wrote=" + $rd.Wrote)
Remove-Item -LiteralPath $dropImg -Force

Write-Host 'An exact copy is on hand (1563A)'
. (Join-Path $repo 'owntools\IanitorEffigi.ps1')
function New-FakeCopy([string]$Root, $Old, $New, [bool]$Done) {
    $f = New-EffigiCopyFolder -Root $Root -Old $Old -New $New -Mode 'every-byte'
    [System.IO.File]::WriteAllText((Join-Path $f 'plan.json'), '{"Areas":[{"Name":"all","InPos":0,"Size":1048576,"OutPos":0}]}')
    $hdr = '# Mapfile'; $st = '0x00000000  +  1'
    [System.IO.File]::WriteAllLines((Join-Path $f 'domain.map'), @($hdr, $st, '0x00000000  0x00100000  +'))
    [System.IO.File]::WriteAllLines((Join-Path $f 'copy.map'), @($hdr, $st, $(if ($Done) { '0x00000000  0x00100000  +' } else { '0x00000000  0x00080000  +' }), $(if ($Done) { '0x00100000  0x00000000  ?' } else { '0x00080000  0x00080000  ?' })))
    return $f
}
$cr = Join-Path $Work 'copies-root'
$pOld = [pscustomobject]@{ Kind = 'disk'; Source = 'x'; Number = 3; Model = 'Old M'; Serial = 'OLDSER1234'; Size = [int64]1GB; Parts = @(); Refuse = @() }
$pNew = [pscustomobject]@{ Kind = 'disk'; Source = 'y'; Number = 5; Model = 'New M'; Serial = 'NEWSER5678'; Size = [int64]2GB; Parts = @(); Refuse = @() }
$mkEf = { param($p) [pscustomobject]@{ ImageFile = ''; Model = $p.Model; Serial = $p.Serial; Size = $p.Size; Partitions = @(); Number = $p.Number; Style = 'GPT' } }
$eo = & $mkEf $pOld; $eo | Add-Member -NotePropertyName Identity -NotePropertyValue (Get-EfIdentity $eo)
$en = & $mkEf $pNew; $en | Add-Member -NotePropertyName Identity -NotePropertyValue (Get-EfIdentity $en)
Check ($null -eq (Get-TdExactCopy -Patient $pOld -Others @($pOld, $pNew) -Root $cr)) 'no copies folder: no line'
$fc = New-FakeCopy $cr $eo $en $true
$o1 = Get-TdExactCopy -Patient $pOld -Others @($pOld, $pNew) -Root $cr
Check ($o1 -and -not $o1.IsImage -and $o1.Target.Number -eq 5 -and $o1.Where -eq 'Disk 5' -and [long]$o1.Bad -eq 0) 'a finished every-byte copy on a disk that is here: found, names the disk' ($o1 | ConvertTo-Json -Compress -Depth 2)
Check ($null -eq (Get-TdExactCopy -Patient $pOld -Others @($pOld) -Root $cr)) 'the copy disk is not here now: no line'
Check ($null -eq (Get-TdExactCopy -Patient $pNew -Others @($pOld, $pNew) -Root $cr)) 'another disk has no copy: no line'
$pNewRef = $pNew.PSObject.Copy(); $pNewRef.Refuse = @('in use')
Check ($null -eq (Get-TdExactCopy -Patient $pOld -Others @($pOld, $pNewRef) -Root $cr)) 'a copy disk that cannot be used is not offered'
Remove-Item -LiteralPath $fc -Recurse -Force
$fc = New-FakeCopy $cr $eo $en $false
Check ($null -eq (Get-TdExactCopy -Patient $pOld -Others @($pOld, $pNew) -Root $cr)) 'a copy that is not finished is not offered'
Remove-Item -LiteralPath $fc -Recurse -Force
# a copy made to an image file: offered while the file exists
$imgCopy = Join-Path $Work 'copy-target.img'; [System.IO.File]::WriteAllBytes($imgCopy, (New-Object byte[] 1024))
$ei = [pscustomobject]@{ ImageFile = $imgCopy; Model = ''; Serial = ''; Size = [int64]1024; Partitions = @(); Number = -1; Style = '' }; $ei | Add-Member -NotePropertyName Identity -NotePropertyValue (Get-EfIdentity $ei)
$fc = New-FakeCopy $cr $eo $ei $true
$o2 = Get-TdExactCopy -Patient $pOld -Others @($pOld) -Root $cr
Check ($o2 -and $o2.IsImage -and $o2.Where -eq 'image file copy-target.img') 'a copy in an image file: offered, names the file' ($o2 | ConvertTo-Json -Compress)
Remove-Item -LiteralPath $imgCopy -Force
Check ($null -eq (Get-TdExactCopy -Patient $pOld -Others @($pOld) -Root $cr)) 'the image file is gone: no line'
Remove-Item -LiteralPath $fc -Recurse -Force
# 2438: two disks of the same model and size without a serial: no disk is offered as the copy
$inv = [System.Globalization.CultureInfo]::InvariantCulture
$pNs1 = [pscustomobject]@{ Kind = 'disk'; Source = 'y'; Number = 6; Model = 'Twin M'; Serial = ''; Size = [int64]2GB; Parts = @(); Refuse = @() }
$pNs2 = [pscustomobject]@{ Kind = 'disk'; Source = 'z'; Number = 7; Model = 'Twin M'; Serial = ''; Size = [int64]2GB; Parts = @(); Refuse = @() }
$ens = & $mkEf $pNs1; $ens | Add-Member -NotePropertyName Identity -NotePropertyValue (Get-EfIdentity $ens)
$fc = New-FakeCopy $cr $eo $ens $true
$tw1 = Get-TdExactCopy -Patient $pOld -Others @($pOld, $pNs1) -Root $cr
Check ($tw1 -and $tw1.Target.Number -eq 6) 'a copy disk without a serial: found while it is the only one of its model and size'
Check ($null -eq (Get-TdExactCopy -Patient $pOld -Others @($pOld, $pNs1, $pNs2) -Root $cr)) '2438 two disks look like the copy: none is offered'
Remove-Item -LiteralPath $fc -Recurse -Force
$d5 = (Get-Date).Date.AddDays(-5).AddHours(12).AddMinutes(26)
Check ((Format-TdMade $d5) -eq ('on ' + $d5.ToString('d MMM', $inv) + ' at 12:26') -and (Format-TdMade (Get-Date).Date.AddHours(9).AddMinutes(5)) -eq 'today at 09:05' -and (Format-TdMade (Get-Date).Date.AddDays(-1).AddHours(9)) -eq 'yesterday at 09:00') 'times in plain words (today, yesterday, a date)'

# 2437: which disk a folder is on (a junction is followed; a network path is not on a disk here; an unknown local one is -1)
$dnWork = Get-TdDiskOfFolder -Folder $Work
Check ($null -ne $dnWork -and [int]$dnWork -ge 0) '2437 the scratch folder is on a known disk' ([string]$dnWork)
$jTarget = Join-Path $Work 'junction-target'; $jLink = Join-Path $Work 'junction-link'
New-Item -ItemType Directory -Force -Path $jTarget | Out-Null
if (Test-Path -LiteralPath $jLink) { Remove-Item -LiteralPath $jLink -Force }
try { New-Item -ItemType Junction -Path $jLink -Value $jTarget -ErrorAction Stop | Out-Null } catch { }
if (Test-Path -LiteralPath $jLink) {
    Check ((Get-TdDiskOfFolder -Folder (Join-Path $jLink 'sub')) -eq $dnWork) '2437 a folder under a junction is found on the disk the junction leads to'
    (Get-Item -LiteralPath $jLink -Force).Delete()
}
Check ($null -eq (Get-TdDiskOfFolder -Folder '\\ianitor-test-host\share\x')) '2437 a network path is not on a disk of this PC ($null)'
# a drive letter no volume uses (pwsh 7 does not throw on 'a<b>:|?': it is a relative path on the current drive)
$freeLetter = ([char[]]'ZYXWVUTSRQPONM' | Where-Object { -not (Test-Path -LiteralPath ([string]$_ + ':\')) } | Select-Object -First 1)
$thrownDn = $false; $dnBad = $null; try { $dnBad = Get-TdDiskOfFolder -Folder ([string]$freeLetter + ':\no\such\folder') } catch { $thrownDn = $true }
Check (-not $thrownDn -and $dnBad -eq -1) '2437 a nonsense local path is -1 (unknown), never an error' ([string]$dnBad)
$srcTd = (Get-Content -LiteralPath (Join-Path $repo 'owntools\ianitor-testdisk.ps1') -Raw) -replace '\s+', ' '
Check ($srcTd -match 'could not tell which disk that folder is on') '2437 the window refuses a local folder whose disk is unknown'
Check ($srcTd -match "\`$Job -in @\('write', 'writedeep', 'mendmbr', 'bsfix'\)" -and $srcTd -match 'rebuilding a boot sector on this disk') '2434 rebuilding a boot sector counts as writing in the in-use note'

Write-Host 'Stop and show what was found (1555A)'
$fk = Join-Path $Work 'fake-status.txt'
[System.IO.File]::WriteAllText($fk, "TESTDISK-STATUS 1 state=running phase=deeper sector=250 total=1000 found=2 elapsed=30`n")
$fj = [pscustomobject]@{ Status = $fk; Screen = (Join-Path $Work 'none.txt') }
$fp = Get-TdProgress $fj
Check ($fp.Pct -eq 25 -and $fp.Found -eq 2 -and $fp.Eta -eq 90 -and $fp.What -eq 'Searching deeper') 'a status line gives percent, finds so far and the time left' ($fp | ConvertTo-Json -Compress)
Check ((Format-TdSpan 72) -eq '1 min 12 s' -and (Format-TdSpan 5000) -eq '1 h 23 min' -and (Format-TdSpan 9) -eq '9 s') 'times in plain words'
Remove-Item -LiteralPath $fk -Force
$dev = Get-TdDevice -Kind image -Source $lostGpt
$sj = Start-TdJob -Exe $TestDisk -Device $dev -Job deeper -WorkRoot $runs -Table gpt
Request-TdStop $sj
$until = (Get-Date).AddSeconds(120)
while ((Test-TdJob $sj) -eq 'running' -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 200 }
$ss = Read-TdStatus $sj.Status
Check ((Test-TdJob $sj) -eq 'done' -and -not $sj.Killed) 'a stop asked for ends TestDisk by itself, not killed' (Test-TdJob $sj)
Check ($ss -and $ss.State -eq 'stopped') 'its last status line says stopped' ($ss | ConvertTo-Json -Compress)
$sr = Read-TdLog -Path $sj.Log
Check ($sr.Exited -and -not $sr.SyntaxError) 'and TestDisk finished normally, showing what it had'
$w = Join-Path $img 'write-gpt.img'; Copy-Item -LiteralPath $lostGpt -Destination $w -Force
$bk = Join-Path $Work 'partbackups'
$b = Backup-IanitorPartTable -Path $w -OutDir $bk -Reason 'test: before TestDisk writes'
Check $b.Ok 'the table backup works on an image' $b.Message
$chk = Test-IanitorPartBackup -Folder $b.Folder
Check (@($chk.Info.Restore).Count -eq 0) 'a disk that had no table: the backup has nothing to put back'
$r = Run $w 'write' 'gpt'
Check $r.Wrote 'TestDisk wrote the table'
Check (@((Read-At $w (2 * 512 + 16) 16) | Where-Object { $_ -ne 0 }).Count -gt 0) 'the written partition has its own GUID, not zeros (upstream issue 221)'
$r = Run $w 'quick'
Check ($r.Table -eq 'EFI GPT' -and (Has $r.Current $ntfsStart $ntfsLen)) 'read again: the NTFS partition is in a GPT table'
# 1434A: TestDisk leaves the wiped GPT's disk GUID at zero; Set-TdGptDiskGuid gives both headers the same fresh one
function Get-DiskGuidHex([string]$File, [int64]$Lba) { return ((Read-At $File ($Lba * 512 + 56) 16) | ForEach-Object { $_.ToString('x2') }) -join '' }
function Test-HdrCrc([string]$File, [int64]$Lba) {
    $h = Read-At $File ($Lba * 512) 512; $hs = [int][BitConverter]::ToUInt32($h, 12); $want = [BitConverter]::ToUInt32($h, 16)
    for ($i = 16; $i -lt 20; $i++) { $h[$i] = 0 }
    return ((Get-PbCrc32 $h 0 $hs) -eq $want)
}
$altLba = [int64][BitConverter]::ToUInt64((Read-At $w 512 512), 32)
$zeroG = ('0' * 32)
$gs = Join-Path $Work 'guidsaves'; if (Test-Path -LiteralPath $gs) { Remove-Item -LiteralPath $gs -Recurse -Force }
$gx = Set-TdGptDiskGuid -Target $w -SaveDir $gs
$g1 = Get-DiskGuidHex $w 1; $g2 = Get-DiskGuidHex $w $altLba
Check ($gx.Ok -and $gx.Changed -and $g1 -ne $zeroG -and $g1 -eq $g2) 'a zero disk GUID gets a fresh one, the same in both headers' ($g1 + ' / ' + $g2 + ' ' + $gx.Message)
Check ((Test-HdrCrc $w 1) -and (Test-HdrCrc $w $altLba)) 'both GPT header checksums are right after it'
Check (@(Get-ChildItem -LiteralPath $gs -Filter 'gpt-header-*-before-guid-*.bin').Count -eq 2) 'both headers were saved first'
$gx2 = Set-TdGptDiskGuid -Target $w
Check ($gx2.Ok -and -not $gx2.Changed -and (Get-DiskGuidHex $w 1) -eq $g1) 'a disk that has its own GUID keeps it'
$r = Run $w 'quick'
Check ($r.Table -eq 'EFI GPT' -and (Has $r.Current $ntfsStart $ntfsLen)) 'TestDisk still reads the table after the new GUID'

Write-Host 'lost-mbr.img'
# On MBR TestDisk rounds the end out to the cylinder boundary (1015808 sectors, not 1015680): the start must match
# and the partition must hold the whole NTFS volume.
function HasMbr($Parts) { return [bool](@(@($Parts) | Where-Object { $_.Start -eq $ntfsStart -and $_.Size -ge $ntfsLen -and $_.Size -le ($ntfsLen + 16065) }).Count) }
$r = Run $lostMbr 'quick' 'mbr'
Check (HasMbr $r.Proposed) 'Quick Search finds it; CHS turned into sectors' ((@($r.Proposed) | ForEach-Object { [string]$_.Start + '/' + $_.Size }) -join ', ')
$w = Join-Path $long 'write-mbr.img'; Copy-Item -LiteralPath $lostMbr -Destination $w -Force
$r = Run $w 'write' 'mbr'
Check $r.Wrote 'TestDisk wrote the MBR table'
$r = Run $w 'quick'
Check ($r.Table -eq 'Intel' -and (HasMbr $r.Current)) 'read again: the NTFS partition is in the MBR' $r.Table

Write-Host 'bootbad-gpt.img'
$r = Run $bootGpt 'quick'
$f = @($r.Found | Where-Object { $_.Start -eq $ntfsStart -and $_.Size -eq $ntfsLen })
Check ($f.Count -eq 1 -and $f[0].BackupBoot) 'TestDisk finds it "using backup sector"'
$st = Get-TdNtfsBootState -Target $bootGpt -Start $ntfsStart -Length $ntfsLen
Check ($st.Primary -eq 'bad' -and $st.Backup -eq 'ok') 'our check: boot sector bad, backup sound' ($st.Primary + '/' + $st.Backup + ' ' + $st.Why)
$st2 = Get-TdNtfsBootState -Target $healthy -Start $ntfsStart -Length $ntfsLen
Check ($st2.Primary -eq 'ok' -and $st2.Backup -eq 'ok') 'our check: a sound disk is sound'
$save = Join-Path $Work 'bootsaves'
if (Test-Path -LiteralPath $save) { Remove-Item -LiteralPath $save -Recurse -Force }   # a rerun must start empty
$x = Repair-TdNtfsBoot -Target $bootGpt -Start $ntfsStart -Length $ntfsLen -SaveDir $save
Check $x.Ok 'GPT: our mend from the backup copy' $x.Message
$now = Read-At $bootGpt ($ntfsStart * 512 + 0x28) 8
Check ([Convert]::ToBase64String($now) -eq [Convert]::ToBase64String($goodField)) 'the size field is right again'
Check (@(Get-ChildItem -LiteralPath $save -Filter 'bootsector-*-before-*.bin').Count -eq 1) 'the broken sector was saved first'
$x2 = Repair-TdNtfsBoot -Target $bootGpt -Start $ntfsStart -Length $ntfsLen -SaveDir $save
Check (-not $x2.Ok -and $x2.Message -match 'sound') 'a second mend writes nothing'

Write-Host 'bootbad-mbr.img'
$r = Run $bootMbr 'mendmbr' '' 1
$now = Read-At $bootMbr ($ntfsStart * 512 + 0x28) 8
Check ([Convert]::ToBase64String($now) -eq [Convert]::ToBase64String($goodField)) 'MBR: TestDisk copied the backup boot sector back'
$st = Get-TdNtfsBootState -Target $bootMbr -Start $ntfsStart -Length $ntfsLen
Check ($st.Primary -eq 'ok') 'our check agrees'

Write-Host 'MFT and its mirror (1553A)'
function B64([byte[]]$b) { return [Convert]::ToBase64String($b) }
$st0 = Get-TdMftState -Target $healthy -Start $ntfsStart -Length $ntfsLen
Check ($st0.Ok -and -not $st0.Differ) 'an undamaged partition: the copies match, so no button' $st0.Why
$mftDir = Join-Path $Work 'mft-runs'
$plan0 = Get-TdMftPlan -Exe $TestDisk -Device (Get-TdDevice -Kind image -Source $healthy) -WorkRoot $mftDir -Table gpt -Part 2
Check (-not $plan0.CanFix -and $plan0.Kind -eq 'match') 'the dry run of an undamaged one says there is nothing to mend' $plan0.Kind
# record 0 of the MFT with its FILE mark zeroed
$mftBad = Join-Path $img 'mftbad.img'; Copy-Item -LiteralPath $healthy -Destination $mftBad -Force
$sa = Get-TdMftState -Target $mftBad -Start $ntfsStart -Length $ntfsLen
$goodRec = Read-At $mftBad $sa.MftByte 4
Check ([System.Text.Encoding]::ASCII.GetString($goodRec) -eq 'FILE') 'record 0 of the MFT starts with FILE'
Write-At $mftBad $sa.MftByte (New-Object byte[] 4)
$sb = Get-TdMftState -Target $mftBad -Start $ntfsStart -Length $ntfsLen
Check ($sb.Ok -and $sb.Differ) 'FILE mark zeroed: the copies differ, so the button shows'
$mirBefore = Read-At $mftBad $sb.MirrByte $sb.Size
$planB = Get-TdMftPlan -Exe $TestDisk -Device (Get-TdDevice -Kind image -Source $mftBad) -WorkRoot $mftDir -Table gpt -Part 2
Check ($planB.CanFix -and $planB.Kind -eq 'fix-mft') 'the dry run trusts the mirror' $planB.Kind
Check ($planB.Text -match 'mirror is trusted' -and $planB.Text -match 'copied over the MFT') 'the dry run text says which copy and what is copied' $planB.Text
Check ((Read-At $mftBad $sb.MftByte 4) -join ',' -eq '0,0,0,0') 'the dry run wrote nothing'
$saveM = Join-Path $Work 'mft-save'
$xm = Repair-TdMft -Exe $TestDisk -Device (Get-TdDevice -Kind image -Source $mftBad) -WorkRoot $mftDir -Table gpt -Part 2 -Target $mftBad -Start $ntfsStart -Length $ntfsLen -Plan $planB -SaveDir $saveM
Check $xm.Ok 'the repair ran' $xm.Message
Check ([System.Text.Encoding]::ASCII.GetString((Read-At $mftBad $sb.MftByte 4)) -eq 'FILE') 'record 0 reads FILE again'
Check ((B64 (Read-At $mftBad $sb.MirrByte $sb.Size)) -eq (B64 $mirBefore)) 'the mirror was not touched'
Check (@(Get-ChildItem -LiteralPath $saveM -Filter 'mft*-before-*.bin').Count -eq 2) 'both areas were saved first'
$sc = Get-TdMftState -Target $mftBad -Start $ntfsStart -Length $ntfsLen
Check ($sc.Ok -and -not $sc.Differ) 'the copies match now: the button is gone'
# 2435: the repair that ran must be the one that was shown: the plan says "MFT is trusted" but the MFT is the damaged one
$mftMis = Join-Path $img 'mftmis.img'; Copy-Item -LiteralPath $healthy -Destination $mftMis -Force
Write-At $mftMis $sa.MftByte (New-Object byte[] 4)
$planMis = $planB.PSObject.Copy(); $planMis.Kind = 'fix-mirror'
$xmis = Repair-TdMft -Exe $TestDisk -Device (Get-TdDevice -Kind image -Source $mftMis) -WorkRoot $mftDir -Table gpt -Part 2 -Target $mftMis -Start $ntfsStart -Length $ntfsLen -Plan $planMis -SaveDir (Join-Path $Work 'mft-save-mis')
Check (-not $xmis.Ok -and $xmis.Message -like 'TestDisk made a different repair than the one shown;*saved in*') 'a repair of another kind than the one shown fails and says so' $xmis.Message
# the other way: the mirror damaged, the MFT sound
$mirBad = Join-Path $img 'mirbad.img'; Copy-Item -LiteralPath $healthy -Destination $mirBad -Force
Write-At $mirBad $sa.MirrByte (New-Object byte[] 4)
$planM = Get-TdMftPlan -Exe $TestDisk -Device (Get-TdDevice -Kind image -Source $mirBad) -WorkRoot $mftDir -Table gpt -Part 2
Check ($planM.CanFix -and $planM.Kind -eq 'fix-mirror' -and $planM.Text -match 'MFT is trusted') 'a damaged mirror: the MFT is trusted' $planM.Text
$xm = Repair-TdMft -Exe $TestDisk -Device (Get-TdDevice -Kind image -Source $mirBad) -WorkRoot $mftDir -Table gpt -Part 2 -Target $mirBad -Start $ntfsStart -Length $ntfsLen -Plan $planM -SaveDir $saveM
Check ($xm.Ok -and [System.Text.Encoding]::ASCII.GetString((Read-At $mirBad $sa.MirrByte 4)) -eq 'FILE') 'the mirror reads FILE again' $xm.Message
# both copies bad: no way to tell them apart, nothing written
$bothBad = Join-Path $img 'mftboth.img'; Copy-Item -LiteralPath $healthy -Destination $bothBad -Force
Write-At $bothBad $sa.MftByte (New-Object byte[] 4); Write-At $bothBad $sa.MirrByte (New-Object byte[] 8)
$mftB0 = B64 (Read-At $bothBad $sa.MftByte $sa.Size); $mirB0 = B64 (Read-At $bothBad $sa.MirrByte $sa.Size)
$planX = Get-TdMftPlan -Exe $TestDisk -Device (Get-TdDevice -Kind image -Source $bothBad) -WorkRoot $mftDir -Table gpt -Part 2
Check (-not $planX.CanFix -and $planX.Text -match 'cannot tell which one to trust') 'both copies bad: the dry run refuses' ($planX.Kind + ': ' + $planX.Text)
$saveX = Join-Path $Work 'mft-save-none'
$xx = Repair-TdMft -Exe $TestDisk -Device (Get-TdDevice -Kind image -Source $bothBad) -WorkRoot $mftDir -Table gpt -Part 2 -Target $bothBad -Start $ntfsStart -Length $ntfsLen -Plan $planX -SaveDir $saveX
Check (-not $xx.Ok) 'the repair refuses'
Check ((B64 (Read-At $bothBad $sa.MftByte $sa.Size)) -eq $mftB0 -and (B64 (Read-At $bothBad $sa.MirrByte $sa.Size)) -eq $mirB0) 'nothing was written'
Check (-not (Test-Path -LiteralPath $saveX)) 'nothing was saved either (it never got that far)'
# the log reader on made-up lines
$fm = Join-Path $Work 'fake-mft.log'
[System.IO.File]::WriteAllLines($fm, @('repair_MFT: MFT at byte 100, MFT mirror at byte 200, 4096 bytes each', 'repair_MFT: would fix MFT mirror using MFT (add noconfirm to do it)', 'TestDisk exited normally.'))
$lm = Read-TdMftLog -Path $fm
Check ($lm.Kind -eq 'fix-mirror' -and $lm.MftByte -eq 100 -and $lm.MirrByte -eq 200 -and $lm.Size -eq 4096 -and $lm.Exited) 'Read-TdMftLog reads the areas and the repair'
Remove-Item -LiteralPath $fm -Force

Write-Host 'Rebuild the boot sector (1556A)'
Check ((Get-TdCommand -Job bsdry -Table gpt -Part 2) -eq 'partition_gpt,advanced,2,boot,rebuildbs,list') 'the dry run command'
Check ((Get-TdCommand -Job bsfix -Table gpt -Part 2) -eq 'partition_gpt,advanced,2,boot,rebuildbs,noconfirm,write') 'the write command'
$bsBad = Join-Path $img 'bsbad.img'; Copy-Item -LiteralPath $healthy -Destination $bsBad -Force
Write-At $bsBad ($ntfsStart * 512) (New-Object byte[] 512); Write-At $bsBad (($ntfsStart + $ntfsLen - 1) * 512) (New-Object byte[] 512)
$sb0 = Get-TdNtfsBootState -Target $bsBad -Start $ntfsStart -Length $ntfsLen
Check ($sb0.Primary -eq 'bad' -and $sb0.Backup -eq 'bad') 'both boot sectors gone: our check says so' ($sb0.Primary + '/' + $sb0.Backup)
$bsDir = Join-Path $Work 'bs-runs'
$jd = Start-TdJob -Exe $TestDisk -Device (Get-TdDevice -Kind image -Source $bsBad) -Job bsdry -WorkRoot $bsDir -Table gpt -Part 2
$until = (Get-Date).AddSeconds(240); while ((Test-TdJob $jd) -eq 'running' -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 200 }
$planBs = Get-TdBsPlan -Path $jd.Log
Check ($planBs.CanWrite -and $planBs.Text -match '^Rebuilt: NTFS, .+, MFT at cluster \d+, files readable \(Show files\)\.$') 'the dry run says what it rebuilt' $planBs.Text
Check (@($planBs.Files | Where-Object { $_.Name -eq 'System Volume Information' -and $_.Dir }).Count -eq 1) 'and lists the files it makes readable' ((@($planBs.Files) | ForEach-Object { $_.Name }) -join ', ')
Check (((Read-At $bsBad ($ntfsStart * 512) 512) | Where-Object { $_ -ne 0 }).Count -eq 0) 'the dry run wrote nothing: the boot sector is still zero'
$stsm = Get-Content -LiteralPath $jd.Status -ErrorAction SilentlyContinue
Check ([bool]($stsm -match 'phase=rebuild-bs')) 'the MFT search wrote its status line (phase rebuild-bs)' ([string]$stsm)
$bsSave = Join-Path $Work 'bs-save'
if (Test-Path -LiteralPath $bsSave) { Remove-Item -LiteralPath $bsSave -Recurse -Force }
[void](Save-TdBootSectors -Target $bsBad -Start $ntfsStart -Length $ntfsLen -SaveDir $bsSave)
Check (@(Get-ChildItem -LiteralPath $bsSave -Filter 'bootsector-*.bin').Count -eq 2) 'both old boot sectors were saved before the write'
$jw = Start-TdJob -Exe $TestDisk -Device (Get-TdDevice -Kind image -Source $bsBad) -Job bsfix -WorkRoot $bsDir -Table gpt -Part 2
$until = (Get-Date).AddSeconds(240); while ((Test-TdJob $jw) -eq 'running' -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 200 }
$lgw = Read-TdBsLog -Path $jw.Log
$sb1 = Get-TdNtfsBootState -Target $bsBad -Start $ntfsStart -Length $ntfsLen
Check ($lgw.Written -and $sb1.Primary -eq 'ok' -and $sb1.Backup -eq 'ok') 'the write run rebuilt the boot sector and its backup copy' ($sb1.Primary + '/' + $sb1.Backup)
$rd = Run $bsBad 'partlist' 'gpt' 2
Check (@($rd.Files | Where-Object { $_.Name -eq 'System Volume Information' }).Count -eq 1) 'Show files lists the partition after the rebuild'
$fk = Join-Path $Work 'fake-bs.log'
[System.IO.File]::WriteAllLines($fk, @('rebuild_NTFS_BS', 'Failed to rebuild NTFS boot sector.', 'TestDisk exited normally.'))
$pk = Get-TdBsPlan -Path $fk
Check (-not $pk.CanWrite -and $pk.Text -match 'found no MFT') 'a failed rebuild: no write offered, and why' $pk.Text
[System.IO.File]::WriteAllLines($fk, @('rebuild_NTFS_BS', 'Search mft stopped:       1000/2000'))
$pk = Get-TdBsPlan -Path $fk
Check (-not $pk.CanWrite -and $pk.Text -match 'stopped') 'a stopped search: no write offered' $pk.Text
$fs2 = Join-Path $Work 'fake-bs-status.txt'
[System.IO.File]::WriteAllText($fs2, 'TESTDISK-STATUS 1 state=running phase=rebuild-bs sector=250000 total=1000000 found=0 elapsed=30')
$pg = Get-TdProgress ([pscustomobject]@{ Status = $fs2; Screen = (Join-Path $Work 'none.txt') })
Check ($pg -and $pg.Pct -eq 25 -and $pg.What -eq 'Looking for the MFT' -and $pg.Phase -eq 'rebuild-bs' -and $pg.Eta -eq 90) 'progress from the rebuild-bs status line: percent, time left' ($pg | ConvertTo-Json -Compress)
Remove-Item -LiteralPath $fk, $fs2 -Force

Write-Host 'Copy the ticked, show deleted (1557B)'
$fk = Join-Path $Work 'fake-del.log'
[System.IO.File]::WriteAllLines($fk, @('Disk x.img - 536 MB / 512 MiB - CHS 66 255 63, sector size=512', 'Directory /',
    '       5 dr-xr-xr-x     0      0         0  3-Dec-2026 09:56 .', '      40 -rw-r--r--     0      0      1234  3-Dec-2026 09:56 kept.txt',
    'X     41 -rw-r--r--     0      0      5678  3-Dec-2026 09:56 gone one.txt', 'X     42 drwxr-xr-x     0      0         0  3-Dec-2026 09:56 gone dir', '      43 -rw-r--r--     0      0        10  3-Dec-2026 09:56 after.txt', 'TestDisk exited normally.'))
$rk = Read-TdLog -Path $fk
Check (@($rk.Files).Count -eq 2 -and @($rk.DeletedFiles).Count -eq 2 -and $rk.DeletedFiles[0].Name -eq 'gone one.txt' -and $rk.DeletedFiles[0].Ino -eq 41 -and $rk.Files[1].Name -eq 'after.txt') 'the log reader keeps X lines apart (deleted) and does not stop at them' ((@($rk.Files) | ForEach-Object { $_.Name }) -join ', ')
[System.IO.File]::WriteAllLines($fk, @('copy_chosen: /a: ok', 'copy_chosen: /b: failed', 'copy_chosen: /c: not found', 'Copy chosen done! 3 ok, 1 failed, 1 not found', 'TestDisk exited normally.'))
$ck = Read-TdCopyLog -Path $fk
Check ($ck.Done -and $ck.Ok -eq 3 -and $ck.Failed -eq 1 -and $ck.NotFound -eq 1 -and ($ck.Bad -join ',') -eq '/b,/c') 'Read-TdCopyLog reads the counts and the paths that failed'
[System.IO.File]::WriteAllLines($fk, @('NTFS undelete chosen done (2/3)'))
$ck = Read-TdCopyLog -Path $fk
Check ($ck.Done -and $ck.Ok -eq 2 -and $ck.Failed -eq 1) 'and the undelete count'
Remove-Item -LiteralPath $fk -Force
Check ((Get-TdCommand -Job copypart -Table gpt -Part 2) -eq 'partition_gpt,advanced,2,list,fullpathname,copychosen') 'the copy command'
if ($FilesSource) {
    $cpImg = Join-Path $img 'copy-src.img'
    $s2 = [System.IO.File]::OpenRead($FilesSource)
    try { $d2 = [System.IO.File]::Create($cpImg); try { $bf = New-Object byte[] 1048576; $lf = $s2.Length - 512; while ($lf -gt 0) { $n = $s2.Read($bf, 0, [int][Math]::Min([int64]$bf.Length, $lf)); if ($n -le 0) { break }; $d2.Write($bf, 0, $n); $lf -= $n } } finally { $d2.Close() } } finally { $s2.Close() }
    $before = (Get-FileHash -LiteralPath $cpImg -Algorithm SHA256).Hash
    $rl = Run $cpImg 'partlist' 'gpt' 2
    $ns = @($rl.Files | Where-Object { $_.Name -eq 'New stuff' -and $_.Dir })
    Check ($ns.Count -eq 1 -and $ns[0].Ino -gt 0) 'Show files lists the folder with its inode number' ((@($rl.Files) | ForEach-Object { $_.Name }) -join ', ')
    $dst = Join-Path $Work 'copy dest'; if (Test-Path -LiteralPath $dst) { Remove-Item -LiteralPath $dst -Recurse -Force }; New-Item -ItemType Directory -Force -Path $dst | Out-Null
    $jc = Start-TdJob -Exe $TestDisk -Device (Get-TdDevice -Kind image -Source $cpImg) -Job copypart -WorkRoot $runs -Table gpt -Part 2 -CopyDest $dst -CopyPaths @('/New stuff', '/nothere.bin')
    $until = (Get-Date).AddSeconds(240); while ((Test-TdJob $jc) -eq 'running' -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 200 }
    $cl = Read-TdCopyLog -Path $jc.Log
    Check ($cl.Done -and $cl.Ok -eq 4 -and $cl.NotFound -eq 1 -and $cl.Failed -eq 0) 'a ticked folder is copied with its files; a missing path is reported' ('ok ' + $cl.Ok + ' failed ' + $cl.Failed + ' notfound ' + $cl.NotFound)
    $cf = @(Get-ChildItem -LiteralPath (Join-Path $dst 'New stuff') -File -ErrorAction SilentlyContinue)
    Check ($cf.Count -eq 4 -and (@($cf | Where-Object { $_.Length -eq 10485760 }).Count -eq 4)) 'the four files are in the destination, whole' ([string]$cf.Count)
    Check ((Get-FileHash -LiteralPath $cpImg -Algorithm SHA256).Hash -eq $before) 'the disk read was not changed by the copy'
    $dst2 = Join-Path $Work 'copy dest 2'; if (Test-Path -LiteralPath $dst2) { Remove-Item -LiteralPath $dst2 -Recurse -Force }; New-Item -ItemType Directory -Force -Path $dst2 | Out-Null
    $jc = Start-TdJob -Exe $TestDisk -Device (Get-TdDevice -Kind image -Source $cpImg) -Job copypart -WorkRoot $runs -Table gpt -Part 2 -CopyDest $dst2 -CopyPaths @('/New stuff/new-2.bin')
    $until = (Get-Date).AddSeconds(240); while ((Test-TdJob $jc) -eq 'running' -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 200 }
    $cl = Read-TdCopyLog -Path $jc.Log
    Check ($cl.Done -and $cl.Ok -eq 1 -and (Test-Path -LiteralPath (Join-Path $dst2 'New stuff\new-2.bin'))) 'a single file inside a folder is copied, keeping its folder' ('ok ' + $cl.Ok)
    # 2479: names with Norwegian letters (written as char codes so this file stays ASCII): oe a-ring ae in the destination
    # folder (an environment variable for TestDisk's Cygwin side) and in the list of paths (a UTF-8 file)
    $oe = [string][char]0x00F8; $aa = [string][char]0x00E5; $ae = [string][char]0x00E6
    $nname = 'Bilder fra hytta, Gr' + $oe + 'nn ' + $ae + $aa
    $dst4 = Join-Path $Work ('copy dest ' + $nname); if (Test-Path -LiteralPath $dst4) { Remove-Item -LiteralPath $dst4 -Recurse -Force }; New-Item -ItemType Directory -Force -Path $dst4 | Out-Null
    $jc = Start-TdJob -Exe $TestDisk -Device (Get-TdDevice -Kind image -Source $cpImg) -Job copypart -WorkRoot $runs -Table gpt -Part 2 -CopyDest $dst4 -CopyPaths @('/New stuff/new-2.bin', ('/' + $nname))
    $until = (Get-Date).AddSeconds(240); while ((Test-TdJob $jc) -eq 'running' -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 200 }
    $cl = Read-TdCopyLog -Path $jc.Log
    Check ($cl.Done -and $cl.Ok -eq 1 -and (Test-Path -LiteralPath (Join-Path $dst4 'New stuff\new-2.bin'))) '2479 a destination folder with Norwegian letters: the file lands in it, not in a mangled folder' ('ok ' + $cl.Ok + '; folders next to it: ' + ((@(Get-ChildItem -LiteralPath $Work -Directory -Filter 'copy dest*') | ForEach-Object { ($_.Name.ToCharArray() | ForEach-Object { if ([int]$_ -gt 126) { '[' + [int]$_ + ']' } else { [string]$_ } }) -join '' }) -join ' | '))
    Check ($cl.NotFound -eq 1 -and @($cl.Bad).Count -eq 1 -and ([string]$cl.Bad[0]).Contains($oe) -and ([string]$cl.Bad[0]).Contains($ae + $aa)) '2479 a path with Norwegian letters reaches TestDisk unchanged (its not-found line names it as written)' ((@($cl.Bad) | ForEach-Object { ($_.ToCharArray() | ForEach-Object { if ([int]$_ -gt 126) { '[' + [int]$_ + ']' } else { [string]$_ } }) -join '' }) -join ' | ')
    # the first find, before any table is written
    $lostB =Join-Path $img 'copy-lost.img'; Copy-Item -LiteralPath $cpImg -Destination $lostB -Force
    Write-At $lostB 0 $zero34; Write-At $lostB (((Get-Item -LiteralPath $lostB).Length / 512 - 33) * 512) $zero33
    $dst3 = Join-Path $Work 'copy dest 3'; if (Test-Path -LiteralPath $dst3) { Remove-Item -LiteralPath $dst3 -Recurse -Force }; New-Item -ItemType Directory -Force -Path $dst3 | Out-Null
    $jc = Start-TdJob -Exe $TestDisk -Device (Get-TdDevice -Kind image -Source $lostB) -Job copyfirst -WorkRoot $runs -Table gpt -CopyDest $dst3 -CopyPaths @('/New stuff')
    $until = (Get-Date).AddSeconds(240); while ((Test-TdJob $jc) -eq 'running' -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 200 }
    $cl = Read-TdCopyLog -Path $jc.Log
    $tbl = Read-TdLog -Path $jc.Log
    Check ($cl.Done -and $cl.Ok -eq 4 -and -not $tbl.Wrote) 'from the first find, no table written: the copy works' ('ok ' + $cl.Ok + ' ' + (Get-Content -LiteralPath $jc.Log -ErrorAction SilentlyContinue | Select-String 'copy|Syntax' | Select-Object -First 3))
    # patch 08: names that Windows does not make must not lead out of the chosen folder. The files of an image copy get
    # such names in place (same length, in the MFT record and in the folder's index); new-3.bin is also marked deleted.
    $evil = Join-Path $img 'copy-names.img'; Copy-Item -LiteralPath $cpImg -Destination $evil -Force
    $names = @{ 'new-1.bin' = '..\..\u.b'; 'new-2.bin' = '../../s.b'; 'new-3.bin' = '../../g.b' }
    $l1 = [Text.Encoding]::GetEncoding(28591)
    $delAt = [int64]-1; $delIno = 0
    $f = [System.IO.File]::Open($evil, 'Open', 'ReadWrite')
    try {
        $bf = New-Object byte[] (8MB + 64)
        for ($at = [int64]0; $at -lt $f.Length; $at += 8MB) {
            $f.Position = $at; $n = $f.Read($bf, 0, $bf.Length); $s = $l1.GetString($bf, 0, $n)
            foreach ($old in $names.Keys) {
                $k = $l1.GetString([Text.Encoding]::Unicode.GetBytes($old))
                for ($i = $s.IndexOf($k, [StringComparison]::Ordinal); $i -ge 0; $i = $s.IndexOf($k, $i + 1, [StringComparison]::Ordinal)) {
                    $f.Position = $at + $i; $nb = [Text.Encoding]::Unicode.GetBytes($names[$old]); $f.Write($nb, 0, $nb.Length)
                    $rec = $at + $i - (($at + $i) % 1024); $h = New-Object byte[] 48; $f.Position = $rec; [void]$f.Read($h, 0, 48)
                    if ($old -eq 'new-3.bin' -and $l1.GetString($h, 0, 4) -eq 'FILE' -and $h[22] -eq 1) { $delAt = $rec; $delIno = [BitConverter]::ToUInt32($h, 44) }
                }
            }
        }
    } finally { $f.Close() }
    $top = Join-Path $Work 'copy dest 5'; if (Test-Path -LiteralPath $top) { Remove-Item -LiteralPath $top -Recurse -Force }
    $dst5 = Join-Path $top 'in'; New-Item -ItemType Directory -Force -Path $dst5 | Out-Null
    $jc = Start-TdJob -Exe $TestDisk -Device (Get-TdDevice -Kind image -Source $evil) -Job copypart -WorkRoot $runs -Table gpt -Part 2 -CopyDest $dst5 -CopyPaths @('/New stuff')
    $until = (Get-Date).AddSeconds(240); while ((Test-TdJob $jc) -eq 'running' -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 200 }
    $cl = Read-TdCopyLog -Path $jc.Log
    $made = @(Get-ChildItem -LiteralPath $top -Recurse -File | ForEach-Object { $_.FullName.Substring($top.Length) })
    Check ($cl.Done -and $cl.Ok -eq 4 -and $made.Count -eq 4 -and @($made | Where-Object { $_ -notlike '\in\New stuff\*' }).Count -eq 0) 'files named ..\..\u.b and ../../s.b are copied, and stay in the chosen folder' ('ok ' + $cl.Ok + ': ' + ($made -join ', '))
    $u = Join-Path $dst5 'New stuff\.._.._u.b'
    Check ((Test-Path -LiteralPath $u) -and (Get-FileHash -LiteralPath $u).Hash -eq (Get-FileHash -LiteralPath (Join-Path $dst 'New stuff\new-1.bin')).Hash) 'the file with the cleaned name is whole'
    # deleted, as NTFS does it: not in use in the record, its bit in $MFT's bitmap and its first clusters in $Bitmap free
    function Get-FirstLcn([int64]$Record, [int]$Type) {
        $r = Read-At $evil $Record 1024; $o = [int][BitConverter]::ToUInt16($r, 20)
        while ([BitConverter]::ToInt32($r, $o) -ne $Type) { $o += [BitConverter]::ToInt32($r, $o + 4) }
        $o += [BitConverter]::ToUInt16($r, $o + 32); $lcn = [int64]0
        for ($k = ($r[$o] -shr 4) - 1; $k -ge 0; $k--) { $lcn = $lcn * 256 + $r[$o + 1 + ($r[$o] -band 15) + $k] }
        return $lcn
    }
    $vol = $ntfsStart * 512; $boot = Read-At $evil $vol 512; $cs = [int64]$boot[13] * 512; $mft = $vol + [BitConverter]::ToInt64($boot, 48) * $cs
    $bit = $vol + (Get-FirstLcn $mft 0xB0) * $cs + [Math]::Floor($delIno / 8)
    Write-At $evil $bit ([byte[]]((Read-At $evil $bit 1)[0] -band (255 -bxor (1 -shl ($delIno % 8)))))
    Write-At $evil ($vol + (Get-FirstLcn ($mft + 6 * 1024) 0x80) * $cs + [Math]::Floor((Get-FirstLcn $delAt 0x80) / 8) + 1) (New-Object byte[] 8)
    Write-At $evil ($delAt + 22) ([byte[]](0, 0))
    Remove-Item -LiteralPath $top -Recurse -Force; New-Item -ItemType Directory -Force -Path $dst5 | Out-Null
    $jc = Start-TdJob -Exe $TestDisk -Device (Get-TdDevice -Kind image -Source $evil) -Job copydel -WorkRoot $runs -Table gpt -Part 2 -CopyDest $dst5 -CopyPaths @([string]$delIno)
    $until = (Get-Date).AddSeconds(240); while ((Test-TdJob $jc) -eq 'running' -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 200 }
    $cl = Read-TdCopyLog -Path $jc.Log
    $made = @(Get-ChildItem -LiteralPath $top -Recurse -File | ForEach-Object { $_.FullName.Substring($top.Length) })
    Check ($cl.Done -and $cl.Ok -eq 1 -and $made.Count -eq 1 -and $made[0] -like '\in\New stuff\*') 'a deleted file named ../../g.b is undeleted to its own folder in the chosen folder' ('ok ' + $cl.Ok + ': ' + ($made -join ', '))
    # deleted files: this image has none; the listing must still run to the end
    $rd = Run $cpImg 'deleted' 'gpt' 2
    Check ($rd.Exited -and -not $rd.SyntaxError) 'the NTFS deleted-file listing runs to the end (this image has no deleted files)' (($rd.Errors) -join '; ')
    $rd = Run $cpImg 'deletedls' 'gpt' 2
    Check ($rd.Exited -and -not $rd.SyntaxError -and @($rd.DeletedFiles).Count -eq 0) 'the other listing shows no deleted files either'
} else { Write-Host '  (skipped: no -FilesSource)' }

Write-Host 'Log reader on made-up lines'
$fake = Join-Path $Work 'fake.log'
[System.IO.File]::WriteAllLines($fake, @('Disk x.img - 536 MB / 512 MiB - CHS 66 255 63, sector size=512', 'Partition table type: Intel', 'Syntax error in command line: dump'))
$r = Read-TdLog -Path $fake
Check ($r.SyntaxError -eq 'dump' -and -not $r.Exited -and @($r.Errors).Count -eq 2) 'a syntax error and an unfinished run are reported'
$p = ConvertFrom-TdPartLine ' 2 * FAT32 LBA                0  32 33   12 223 19     204800 [SYSTEM]' ([pscustomobject]@{ H = 255; S = 63 })
Check ($p -and $p.Start -eq 2048 -and $p.Size -eq 204800 -and $p.Type -eq 'FAT32 LBA' -and $p.Label -eq 'SYSTEM' -and $p.Status -eq '*') 'a bootable FAT32 MBR line' $(if ($p) { $p.Type + ' ' + $p.Start } else { 'none' })
$p = ConvertFrom-TdPartLine ' 1 P MS Reserved                   34      32767      32734 [Microsoft reserved partition]' $null
Check ($p -and $p.Start -eq 34 -and $p.Label -eq 'Microsoft reserved partition') 'a GPT line with its name'
$c = Get-TdConsoleColors
Check ($c.Count -eq 16 -and $c[0] -eq 0x271C17 -and $c[6] -eq 0x3DA3E8) 'console colours: slate and amber as 0x00BBGGRR'

# ---------------------------------------------------------------------------------------------------------------------
# The window
# ---------------------------------------------------------------------------------------------------------------------
if (-not $NoWindow) {
    Write-Host 'Window'
    $env:IANITOR_INUSE_DIR = (Join-Path $Work 'inuse')   # the in-use notes of this test only, not the machine's
    $window = Join-Path $repo 'owntools\ianitor-testdisk.ps1'
    $pats = @(
        [ordered]@{ Number = 1; Model = 'Lost GPT test disk'; Bus = 'SATA'; Media = 'SSD'; Serial = 'lostgpt'; Health = 'Healthy'; ReadUnc = 0; Wear = 3; Image = (Join-Path $img 'win-lost.img'); Size = 512110190592 },
        [ordered]@{ Number = 2; Model = 'Failing test disk'; Bus = 'SATA'; Media = 'HDD'; Serial = 'smart'; Health = 'Warning'; ReadUnc = 12; Wear = $null; Image = $healthy },
        [ordered]@{ Number = 3; Model = 'Boot sector test disk'; Bus = 'NVMe'; Media = 'SSD'; Serial = 'bootgpt'; Health = 'Healthy'; ReadUnc = 0; Wear = 1; Image = (Join-Path $img 'win-boot.img') },
        [ordered]@{ Number = 4; Model = 'Healthy test disk'; Bus = 'USB'; Media = 'HDD'; Serial = 'healthy'; Health = 'Healthy'; ReadUnc = 0; Wear = $null; Image = $healthy })
    Copy-Item -LiteralPath $lostGpt -Destination (Join-Path $img 'win-lost.img') -Force
    Copy-Item -LiteralPath $healthy -Destination (Join-Path $img 'win-boot.img') -Force
    Write-At (Join-Path $img 'win-boot.img') ($ntfsStart * 512 + 0x28) $broken
    $mftW = Join-Path $img 'win-mft.img'; Copy-Item -LiteralPath $healthy -Destination $mftW -Force
    Write-At $mftW $sa.MftByte (New-Object byte[] 4)
    $json = Join-Path $Work 'patients.json'
    [System.IO.File]::WriteAllText($json, ($pats | ConvertTo-Json -Depth 3), [System.Text.Encoding]::ASCII)
    $png = Join-Path $Work 'renders'; New-Item -ItemType Directory -Force -Path $png | Out-Null
    $ps = (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' }))
    $o = & $ps -NoProfile -ExecutionPolicy Bypass -File $window -Images $json -TestDisk $TestDisk -WorkDir (Join-Path $Work 'win-work') -RenderAll $png 2>&1 | Out-String
    $err = @(Get-ChildItem -LiteralPath $png -Filter '*.error.txt')
    Check ($err.Count -eq 0) 'every state drawn without an error' $(if ($err.Count) { [System.IO.File]::ReadAllText($err[0].FullName).Substring(0, 300) } else { '' })
    Check (@(Get-ChildItem -LiteralPath $png -Filter 'testdisk-*.png').Count -ge 8) 'the state pictures are there' ([string]@(Get-ChildItem -LiteralPath $png -Filter 'testdisk-*.png').Count)
    $auto = Join-Path $png 'auto-write.png'
    $o = & $ps -NoProfile -ExecutionPolicy Bypass -File $window -Images $json -TestDisk $TestDisk -WorkDir (Join-Path $Work 'win-work') -RenderPng $auto -RenderPatient 1 -AutoJob write 2>&1 | Out-String
    $sum = $null; try { $sum = Get-Content -LiteralPath ($auto + '.json') -Raw | ConvertFrom-Json } catch { }
    Check ($sum -and $sum.Wrote -and $sum.After -match '32768/1015680') 'through the window: found, backed up, written, read back' $(if ($sum) { ($sum | ConvertTo-Json -Compress) } else { $o })
    Check ($sum -and $sum.FilesShown -and $sum.FilesAfterWrite -match 'System Volume Information') 'through the window: Show files lists the top folder after the write' $(if ($sum) { ($sum | ConvertTo-Json -Compress) } else { $o })
    $wl = Join-Path $img 'win-lost.img'
    Check ((Get-DiskGuidHex $wl 1) -ne $zeroG -and (Test-HdrCrc $wl 1)) 'through the window: the written disk has its own GUID (1434A)' (Get-DiskGuidHex $wl 1)
    $auto2 = Join-Path $png 'auto-mend.png'
    $o = & $ps -NoProfile -ExecutionPolicy Bypass -File $window -Images $json -TestDisk $TestDisk -WorkDir (Join-Path $Work 'win-work') -RenderPng $auto2 -RenderPatient 3 -AutoJob mend 2>&1 | Out-String
    $sum = $null; try { $sum = Get-Content -LiteralPath ($auto2 + '.json') -Raw | ConvertFrom-Json } catch { }
    Check ($sum -and $sum.Mended) 'through the window: the GPT boot sector mended' $(if ($sum) { ($sum | ConvertTo-Json -Compress) } else { $o })

    # 1553A: the MFT button through the window (dry run, confirm skipped in test runs, table saved, repair, read back)
    $mp = @([ordered]@{ Number = 1; Model = 'MFT test disk'; Bus = 'NVMe'; Media = 'SSD'; Serial = 'mft'; Health = 'Healthy'; ReadUnc = 0; Wear = 1; Image = $mftW })
    $json5 = Join-Path $Work 'patients-mft.json'
    [System.IO.File]::WriteAllText($json5, ($mp | ConvertTo-Json -Depth 3), [System.Text.Encoding]::ASCII)
    $auto5 = Join-Path $png 'auto-mendmft.png'
    $o = & $ps -NoProfile -ExecutionPolicy Bypass -File $window -Images $json5 -TestDisk $TestDisk -WorkDir (Join-Path $Work 'win-work') -RenderPng $auto5 -RenderPatient 1 -AutoJob mendmft 2>&1 | Out-String
    $sum = $null; try { $sum = Get-Content -LiteralPath ($auto5 + '.json') -Raw | ConvertFrom-Json } catch { }
    Check ($sum -and $sum.Shown -and $sum.MftMended -and -not $sum.MftDiffer) 'through the window: the MFT button shows and mends it' $(if ($sum) { ($sum | ConvertTo-Json -Compress) } else { $o })

    # 1556A: both boot sectors gone: the button, the dry run (files shown, nothing written), the write, read back
    $bsW = Join-Path $img 'win-bs.img'; Copy-Item -LiteralPath $healthy -Destination $bsW -Force
    Write-At $bsW ($ntfsStart * 512) (New-Object byte[] 512); Write-At $bsW (($ntfsStart + $ntfsLen - 1) * 512) (New-Object byte[] 512)
    $bp = @([ordered]@{ Number = 1; Model = 'Boot rebuild test disk'; Bus = 'NVMe'; Media = 'SSD'; Serial = 'bsrebuild'; Health = 'Healthy'; ReadUnc = 0; Wear = 1; Image = $bsW })
    $json6 = Join-Path $Work 'patients-bs.json'
    [System.IO.File]::WriteAllText($json6, ($bp | ConvertTo-Json -Depth 3), [System.Text.Encoding]::ASCII)
    $auto6 = Join-Path $png 'auto-rebuildbs.png'
    $o = & $ps -NoProfile -ExecutionPolicy Bypass -File $window -Images $json6 -TestDisk $TestDisk -WorkDir (Join-Path $Work 'win-work') -RenderPng $auto6 -RenderPatient 1 -AutoJob rebuildbs 2>&1 | Out-String
    $sum = $null; try { $sum = Get-Content -LiteralPath ($auto6 + '.json') -Raw | ConvertFrom-Json } catch { }
    $sj = $(if ($sum) { ($sum | ConvertTo-Json -Compress) } else { $o })
    Check ($sum -and $sum.Shown -and $sum.BusyStep -eq 'bsdry') 'through the window: both boot sectors gone, the Rebuild button runs the dry run' $sj
    Check ($sum -and $sum.CanWrite -and $sum.PlanText -match '^Rebuilt: NTFS, .+, MFT at cluster \d+, files readable' -and $sum.PlanFiles -match 'System Volume Information') 'the dry run shows what was rebuilt and the files' $sj
    Check ($sum -and $sum.BootAfterDry -eq 'bad') 'and nothing was written by the dry run' $sj
    Check ($sum -and $sum.Rebuilt -and $sum.BootNow -eq 'ok') 'writing it rebuilds the boot sector, read back' $sj
    Check ($sum -and $sum.Done -match 'rebuilt and read back') 'and the window says so' $sj

    # 1557B: Show files, tick a folder, copy it, Show deleted files
    if ($FilesSource) {
        $cw = Join-Path $img 'win-copy.img'; Copy-Item -LiteralPath $cpImg -Destination $cw -Force
        $cp = @([ordered]@{ Number = 1; Model = 'Copy test disk'; Bus = 'NVMe'; Media = 'SSD'; Serial = 'copyfiles'; Health = 'Healthy'; ReadUnc = 0; Wear = 1; Image = $cw })
        $json7 = Join-Path $Work 'patients-copy.json'
        [System.IO.File]::WriteAllText($json7, ($cp | ConvertTo-Json -Depth 3), [System.Text.Encoding]::ASCII)
        $cdest = Join-Path $Work 'win-copy-dest'; if (Test-Path -LiteralPath $cdest) { Remove-Item -LiteralPath $cdest -Recurse -Force }; New-Item -ItemType Directory -Force -Path $cdest | Out-Null
        $auto7 = Join-Path $png 'auto-copyfiles.png'
        $env:IANITOR_TEST_COPYDEST = $cdest
        try { $o = & $ps -NoProfile -ExecutionPolicy Bypass -File $window -Images $json7 -TestDisk $TestDisk -WorkDir (Join-Path $Work 'win-work') -RenderPng $auto7 -RenderPatient 1 -AutoJob copyfiles 2>&1 | Out-String }
        finally { Remove-Item Env:\IANITOR_TEST_COPYDEST -ErrorAction SilentlyContinue }
        $sum = $null; try { $sum = Get-Content -LiteralPath ($auto7 + '.json') -Raw | ConvertFrom-Json } catch { }
        $sj = $(if ($sum) { ($sum | ConvertTo-Json -Compress) } else { $o })
        Check ($sum -and $sum.Files -match 'New stuff' -and $sum.ViewText -match '\[tick on\] New stuff' -and $sum.ViewText -match '\[tick\] System Volume Information' -and $sum.ViewText -match '\[button\] Copy the ticked to\.\.\. \(1\)' -and $sum.ViewText -match '\[button\] Show deleted files') 'through the window: Show files has a tick per entry, "Copy the ticked to..." counts them, Show deleted files is offered' $sj
        Check ($sum -and $sum.CopyStep -eq 'copypart' -and $sum.CopyNote -match '^Copied 4 files to ' -and -not $sum.CopyBad -and $sum.Dest -match 'new-1.bin') 'the copy runs, and the window says what was copied' $sj
        Check ($sum -and $sum.DelStep -eq 'deleted' -and $sum.DeletedCount -eq 0 -and $sum.ViewText2 -match 'No deleted files were found') 'Show deleted files runs; with none the window says so' $sj
    }

    # an error inside the window (here: a timer tick) goes to the log and the note line, never to .NET's own box;
    # with the box the window would hang until killed, so a run that does not end in 60 s fails
    $tw = Join-Path $Work 'throw-work'; if (Test-Path -LiteralPath $tw) { Remove-Item -LiteralPath $tw -Recurse -Force }
    $tp = Join-Path $png 'throw.png'; Remove-Item -LiteralPath ($tp + '.error.txt'), ($tp + '.info.txt') -Force -ErrorAction SilentlyContinue
    $env:IANITOR_TEST_THROW = 'x41'
    try {
        $p = Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $window + '"'), '-Images', ('"' + $json + '"'),
            '-TestDisk', ('"' + $TestDisk + '"'), '-WorkDir', ('"' + $tw + '"'), '-RenderPng', ('"' + $tp + '"'), '-RenderState', 'list') -WindowStyle Hidden -PassThru
        $ended = $p.WaitForExit(60000); if (-not $ended) { try { $p.Kill() } catch { } }
    } finally { Remove-Item Env:\IANITOR_TEST_THROW -ErrorAction SilentlyContinue }
    $elog = @(Get-ChildItem -LiteralPath $tw -Filter 'ianitor-testdisk-*.txt' -ErrorAction SilentlyContinue)
    $etxt = $(if ($elog.Count) { [System.IO.File]::ReadAllText($elog[0].FullName) } else { '' })
    Check ($ended -and $etxt -match 'test error from a timer tick: x41') 'an error in the window is logged, no .NET box' $(if (-not $ended) { 'hung: killed after 60 s' } else { 'log: ' + $etxt })
    $einfo = $(if (Test-Path -LiteralPath ($tp + '.info.txt')) { [System.IO.File]::ReadAllText($tp + '.info.txt') } else { '' })
    Check ($einfo -match 'Note=Unexpected error: .*x41.*You can keep working') 'and the window says so in its note line' $einfo

    # -----------------------------------------------------------------------------------------------------------------
    # Part 3: the shared disk card and list, the hand-off, the in-use notes, Copy it first, closing (1421A 1425A 1426A 1427A 1508)
    # -----------------------------------------------------------------------------------------------------------------
    Write-Host 'Window: hand-off, in-use notes, Copy it first, closing'
    $inuse = Join-Path $Work 'inuse'; if (Test-Path -LiteralPath $inuse) { Remove-Item -LiteralPath $inuse -Recurse -Force }
    $env:IANITOR_INUSE_DIR = $inuse
    . (Join-Path $repo 'owntools\IanitorDiskShared.ps1')
    function Get-WinInfo([string[]]$More, [string]$Name) {
        $out = Join-Path $png ('h-' + $Name + '.png')
        Remove-Item -LiteralPath $out, ($out + '.info.txt'), ($out + '.error.txt') -Force -ErrorAction SilentlyContinue
        $p = Start-Process -FilePath $ps -ArgumentList (@('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $window + '"'), '-Images', ('"' + $json + '"'), '-TestDisk', ('"' + $TestDisk + '"'),
            '-WorkDir', ('"' + (Join-Path $Work 'win-work') + '"'), '-RenderPng', ('"' + $out + '"')) + $More) -WindowStyle Hidden -PassThru
        if (-not $p.WaitForExit(120000)) { try { $p.Kill() } catch { } }
        $h = @{ Text = '' }
        if (Test-Path -LiteralPath ($out + '.info.txt')) {
            $all = @(Get-Content -LiteralPath ($out + '.info.txt'))
            foreach ($l in $all) { if ($l -match '^(HandState|Chosen|Folded|Line|Note|EffigiArgs)=(.*)$') { $h[$Matches[1]] = $Matches[2] } }
            $h.Text = ($all -join "`n")
        }
        return $h
    }
    # 1563A: disk 4 (serial healthy) has a finished every-byte copy on disk 3 (serial bootgpt): the window offers it
    $wcr = Join-Path $Work 'copies-win'
    $wo = [pscustomobject]@{ ImageFile = ''; Model = 'Healthy test disk'; Serial = 'healthy'; Size = [int64]((Get-Item -LiteralPath $healthy).Length); Partitions = @(); Number = 4; Style = 'GPT' }; $wo | Add-Member -NotePropertyName Identity -NotePropertyValue (Get-EfIdentity $wo)
    $wn = [pscustomobject]@{ ImageFile = ''; Model = 'Boot sector test disk'; Serial = 'bootgpt'; Size = [int64]((Get-Item -LiteralPath (Join-Path $img 'win-boot.img')).Length); Partitions = @(); Number = 3; Style = 'GPT' }; $wn | Add-Member -NotePropertyName Identity -NotePropertyValue (Get-EfIdentity $wn)
    [void](New-FakeCopy $wcr $wo $wn $true)
    $env:IANITOR_TEST_COPIESROOT = $wcr
    try {
        $h = Get-WinInfo @('-RenderState', 'handoff', '-Disk', '4') 'copy-offer'
        Check ($h.Text -match 'An exact copy of this disk was made today at \d\d:\d\d \(Disk 3\)\.' -and $h.Text -match 'Search the copy instead' -and $h.Text -match 'Safer for a failing disk: it is not read again\.') 'a finished copy on disk 3: the line, the button and the dim line show under the chosen disk' $h.Text
        $h = Get-WinInfo @('-RenderState', 'handoff', '-Disk', '3') 'copy-none'
        Check ($h.Text -notmatch 'exact copy') 'the copy disk itself shows no line'
    } finally { Remove-Item Env:\IANITOR_TEST_COPIESROOT -ErrorAction SilentlyContinue }
    $h = Get-WinInfo @('-RenderState', 'handoff', '-Disk', '4') 'copy-off'
    Check ($h.Text -notmatch 'exact copy') 'without a copies folder there is no line'

    $h = Get-WinInfo @('-RenderState', 'handoff') 'none'
    Check ($h.HandState -eq 'none' -and $h.Chosen -eq 'none') 'opened without -Disk: all disks, nothing chosen' ($h.HandState + '/' + $h.Chosen)
    $h = Get-WinInfo @('-RenderState', 'handoff', '-Disk', '4') 'chosen'
    Check ($h.HandState -eq 'chosen' -and $h.Chosen -eq '4' -and $h.Folded -eq 'True') 'opened with -Disk 4: chosen, the others folded behind Change disk' ($h.HandState + '/' + $h.Chosen + '/' + $h.Folded)
    $h = Get-WinInfo @('-RenderState', 'handoff', '-Disk', '9') 'missing'
    Check ($h.HandState -eq 'missing' -and $h.Chosen -eq 'none' -and $h.Line) 'disk 9 is gone: all disks, nothing chosen, a line says so' ($h.HandState + '/' + $h.Chosen + '/' + $h.Line)
    $h = Get-WinInfo @('-RenderState', 'handoff', '-Disk', '4', '-DiskKey', 'not-this-disk') 'changed'
    Check ($h.HandState -eq 'changed' -and $h.Chosen -eq 'none' -and $h.Line) 'the disk at that number is another one now: nothing chosen, a line says so' ($h.HandState + '/' + $h.Chosen + '/' + $h.Line)

    # another tool is on the disk: a warning on the card, not a refusal (the search only reads)
    $sleeper = Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-Command', 'Start-Sleep -Seconds 300') -WindowStyle Hidden -PassThru
    try {
        [void](Set-IanitorDiskInUse -Tool 'effigi' -Doing 'copying this disk' -Writes $false -Disk ([pscustomobject]@{ Number = 4; UniqueId = ''; Serial = 'healthy' }) -ProcessId $sleeper.Id)
        $h = Get-WinInfo @('-RenderState', 'handoff', '-Disk', '4') 'inuse-read'
        Check ($h.Chosen -eq '4' -and $h.Text -match 'Effigi') 'another tool reading the disk: still chosen, the card names the tool' ($h.Chosen + ' ' + $h.Text.Length)
        # a writer on disk 1: the search runs, the write is refused and says by what
        Remove-Item -LiteralPath $inuse -Recurse -Force -ErrorAction SilentlyContinue
        [void](Set-IanitorDiskInUse -Tool 'footgun' -Doing 'wiping this disk' -Writes $true -Disk ([pscustomobject]@{ Number = 1; UniqueId = ''; Serial = 'lostgpt' }) -ProcessId $sleeper.Id)
        $busyW = Join-Path $img 'win-busy.img'; Copy-Item -LiteralPath $lostGpt -Destination $busyW -Force
        $pats2 = @([ordered]@{ Number = 1; Model = 'Lost GPT test disk'; Bus = 'SATA'; Media = 'SSD'; Serial = 'lostgpt'; Health = 'Healthy'; ReadUnc = 0; Wear = 3; Image = $busyW; Size = 512110190592 })
        $json2 = Join-Path $Work 'patients-busy.json'; [System.IO.File]::WriteAllText($json2, ($pats2 | ConvertTo-Json -Depth 3), [System.Text.Encoding]::ASCII)
        $auto3 = Join-Path $png 'auto-write-busy.png'
        $o = & $ps -NoProfile -ExecutionPolicy Bypass -File $window -Images $json2 -TestDisk $TestDisk -WorkDir (Join-Path $Work 'win-work') -RenderPng $auto3 -RenderPatient 1 -AutoJob write 2>&1 | Out-String
        $sum = $null; try { $sum = Get-Content -LiteralPath ($auto3 + '.json') -Raw | ConvertFrom-Json } catch { }
        Check ($sum -and -not $sum.Wrote -and $sum.Note -match 'Viper') 'a disk another tool is writing: the write is refused and says by what' $(if ($sum) { [string]$sum.Note } else { $o })
        Check ($sum -and $sum.Found -match '32768/1015680') 'the search itself still ran on it (it only reads)'
        Check ((Get-Item -LiteralPath $busyW).Length -gt 0 -and (Read-At $busyW 512 8)[0] -eq 0) 'and the refused disk was not written'
    } finally { try { $sleeper.Kill() } catch { }; Remove-Item -LiteralPath $inuse -Recurse -Force -ErrorAction SilentlyContinue }

    # the notes the window itself leaves while it works, and removes after
    $auto4 = Join-Path $png 'auto-write-notes.png'
    $pw = Join-Path $img 'win-notes.img'; Copy-Item -LiteralPath $lostGpt -Destination $pw -Force
    $pats3 = @([ordered]@{ Number = 1; Model = 'Lost GPT test disk'; Bus = 'SATA'; Media = 'SSD'; Serial = 'lostgpt'; Health = 'Healthy'; ReadUnc = 0; Wear = 3; Image = $pw; Size = 512110190592 })
    $json3 = Join-Path $Work 'patients-notes.json'; [System.IO.File]::WriteAllText($json3, ($pats3 | ConvertTo-Json -Depth 3), [System.Text.Encoding]::ASCII)
    $o = & $ps -NoProfile -ExecutionPolicy Bypass -File $window -Images $json3 -TestDisk $TestDisk -WorkDir (Join-Path $Work 'win-work') -RenderPng $auto4 -RenderPatient 1 -AutoJob write 2>&1 | Out-String
    $sum = $null; try { $sum = Get-Content -LiteralPath ($auto4 + '.json') -Raw | ConvertFrom-Json } catch { }
    Check ($sum -and $sum.Wrote) 'notes run: the write went through' $o
    Check ($sum -and [string]$sum.NotesSearch -match 'testdisk:1:False') 'the search leaves a reading note on its disk' $(if ($sum) { [string]$sum.NotesSearch } else { '' })
    Check ($sum -and [string]$sum.NotesWrite -match 'testdisk:1:True') 'writing the table leaves a writing note' $(if ($sum) { [string]$sum.NotesWrite } else { '' })
    Check ($sum -and -not [string]$sum.NotesAfterWrite) 'and both are gone when the work is done' $(if ($sum) { [string]$sum.NotesAfterWrite } else { '' })

    # Copy it first: Effigi gets this disk, its key and who is asking (test mode records the arguments, it opens nothing)
    $env:IANITOR_TEST_COPYFIRST = '1'
    $h = Get-WinInfo @('-RenderState', 'handoff', '-Disk', '4') 'copyfirst'
    Remove-Item Env:\IANITOR_TEST_COPYFIRST
    Check ($h.EffigiArgs -match '-OldDisk 4' -and $h.EffigiArgs -match '-DiskKey \S+' -and $h.EffigiArgs -match '-From testdisk' -and $h.EffigiArgs -match '-FromPid \d+') 'Copy it first: Effigi gets -OldDisk,-DiskKey, -From testdisk, -FromPid' $h.EffigiArgs
    . (Join-Path $repo 'owntools\IanitorDiskCard.ps1')
    $ga = Get-IanitorDiskToolArgs -Tool testdisk -Disk 2 -DiskKey 'k'
    Check (@($ga.Dropped).Count -eq 0 -and ($ga.Args -join ' ') -match '-Disk 2' -and ($ga.Args -join ' ') -match '-DiskKey k') 'Disk Generalmajor passes the disk to TestDisk-I: nothing dropped' (($ga.Dropped) -join ',')

    # closing: idle = closes; working = asks "Stop it and close?", No keeps it, Yes closes (1508)
    # the off-screen test window has no MainWindowHandle; tests\common\TestWindow.ps1 finds it by title and posts WM_CLOSE,
    # the same message Effigi's close request sends
    . (Join-Path $repo 'tests\common\TestWindow.ps1')
    function Test-Close([string]$Answers, [bool]$Working) {
        $env:IANITOR_TEST_CLOSEANSWERS = $Answers
        $env:IANITOR_TEST_OFFSCREEN = '1'   # the window opens off screen (tests never put a window on the screen)
        $extra = @(); if ($Working) { $extra = @('-AutoSearch') }
        $p = Start-Process -FilePath $ps -ArgumentList (@('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $window + '"'), '-Images', ('"' + $json + '"'), '-TestDisk', ('"' + $TestDisk + '"'),
            '-WorkDir', ('"' + (Join-Path $Work 'win-close') + '"'), '-Disk', '1') + $extra) -WindowStyle Hidden -PassThru
        $res = [ordered]@{ Proc = $p; AliveAfterNo = $null; Closed = $false }
        try {
            $until = (Get-Date).AddSeconds(60); while ((Get-Date) -lt $until -and -not $p.HasExited) { if ((Find-IanitorTestWindow $p.Id 'Ianitor - TestDisk-I') -ne [IntPtr]::Zero) { break }; Start-Sleep -Milliseconds 200 }
            if ($Working) { Start-Sleep -Seconds 3 }
            [void](Close-IanitorTestWindow $p.Id 'Ianitor - TestDisk-I')
            if ($Working) {
                Start-Sleep -Seconds 3; $res.AliveAfterNo = -not $p.HasExited
                if (-not $p.HasExited) { [void](Close-IanitorTestWindow $p.Id 'Ianitor - TestDisk-I') }
            }
            $res.Closed = $p.WaitForExit(40000)
        } finally { if (-not $p.HasExited) { try { $p.Kill() } catch { } }; Remove-Item Env:\IANITOR_TEST_CLOSEANSWERS -ErrorAction SilentlyContinue; Remove-Item Env:\IANITOR_TEST_OFFSCREEN -ErrorAction SilentlyContinue }
        return $res
    }
    $c = Test-Close '' $false
    Check $c.Closed 'idle: a close from outside (what Effigi sends) closes the window at once'
    $c = Test-Close 'No,Yes' $true
    Check ($c.AliveAfterNo -eq $true) 'searching: the first close asks, the answer No keeps the window' ([string]$c.AliveAfterNo)
    Check $c.Closed 'searching: the second close, answered Yes, closes it'
    Start-Sleep -Seconds 2
    $left = @(Get-CimInstance Win32_Process -Filter "Name='testdisk_win.exe'" | Where-Object { $_.CommandLine -match [regex]::Escape((Join-Path $Work 'win-close')) -or $_.CommandLine -match [regex]::Escape($img) })   # this run's own images only, not another test run's on the same PC
    Check ($left.Count -eq 0) 'no TestDisk is left running after the close' ([string]$left.Count + ': ' + (($left | ForEach-Object { [string]$_.ProcessId + ' started ' + $_.CreationDate.ToString('HH:mm:ss') + ' ' + $_.CommandLine }) -join ' | '))
    Remove-Item Env:\IANITOR_INUSE_DIR -ErrorAction SilentlyContinue
}

Write-Host ''
Write-Host ('{0} passed, {1} failed' -f $script:Ok, $script:Fail)
if ($script:Fail) { exit 1 }
exit 0
