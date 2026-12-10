<#
  tests\effigi\test-effigi-window.ps1 - checks Effigi's window (owntools\ianitor-effigi.ps1) on IMAGE FILES only: every
  made-up state draws without an error, a real copy runs through the window (job file, worker, status file), the same
  pair is found again for "going on from", "Start fresh" (job Fresh) makes a new copy folder, and the worker takes the
  new disk "offline" before it writes (an image: nothing mounted). Section 5: the interface review's fixes (1500 1501
  1502 1508 1511), read from each render's .info.txt. Section 6: "Copy every byte (for TestDisk)" (1455A 1470A).
  No disk is opened, nothing needs elevation.
  Usage:  & '<repo>\tests\effigi\test-effigi-window.ps1' -Work '<scratch folder>' -Old '<old.img from test-effigi>'
                -Bin '<folder with ddrescue.exe, sgdisk64.exe>' -NtfsBin '<folder with the ntfs-3g tools>'
  -Old: a GPT test disk with NTFS (test-effigi.ps1 makes one: <its work folder>\old.img). Exit code = number of failures.
  ASCII only. The work folder must be on the same drive as the images (sgdisk64).
#>
param([Parameter(Mandatory = $true)][string]$Work, [Parameter(Mandatory = $true)][string]$Old,
      [Parameter(Mandatory = $true)][string]$Bin, [Parameter(Mandatory = $true)][string]$NtfsBin,
      [string]$Qemu = '',   # qemu-img.exe: with it, the Convert states (1359-1365) are drawn too (a qcow2 made from -Old)
      [string]$Ewf = '',    # the folder of ewfacquire, ewfexport, ewfverify, ewfinfo: with it, section 7 (E01 / Ex01)
      [string]$Pack = '',   # the folder of zstd.exe and xz.exe: with it, section 9 (compressed raw)
      [string]$Macrium = '', [string]$Sample = '')   # the folder of img_to_vhdx.exe and Macrium's demo .mrimgx: with them, section 11 (Macrium)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$win = Join-Path $repo 'owntools\ianitor-effigi.ps1'
$script:fails = 0
function Check([string]$what, [bool]$ok) { if ($ok) { Write-Host ('PASS ' + $what) } else { Write-Host ('FAIL ' + $what) -ForegroundColor Red; $script:fails++ } }

$w = Join-Path $Work ('effigi-window-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Force -Path $w | Out-Null
Copy-Item -LiteralPath $Old -Destination (Join-Path $w 'old.img')
$fs = [IO.File]::Create((Join-Path $w 'new.img')); $fs.SetLength(400MB); $fs.Close()
$json = Join-Path $w 'disks.json'
'[{"Number":1,"Serial":"WD-OLD123456","Model":"Old Disk WD10","Image":"old.img"},{"Number":2,"Serial":"S5NEW987654","Model":"New Disk SSD","Image":"new.img"}]' | Set-Content -LiteralPath $json -Encoding ASCII
# image files (1350-1357): volumes as folders (made-up free space), one image already in \Effigi images\ on E:
$vjson = Join-Path $w 'volumes.json'
'[{"Letter":"E","Label":"Backup","FileSystem":"NTFS","Size":2000000000000,"Free":1200000000000,"DiskNumbers":[3],"Root":"vol-e"},{"Letter":"F","Label":"Old stick","FileSystem":"FAT32","Size":32000000000,"Free":30000000000,"DiskNumbers":[4],"Root":"vol-f"},{"Letter":"G","Label":"Data","FileSystem":"NTFS","Size":100000000000,"Free":90000000000,"DiskNumbers":[1],"Root":"vol-g"},{"Letter":"I","Label":"IANITOR","FileSystem":"NTFS","Size":64000000000,"Free":50000000000,"DiskNumbers":[5],"IsStick":true,"Root":"vol-i"}]' | Set-Content -LiteralPath $vjson -Encoding ASCII
New-Item -ItemType Directory -Force -Path (Join-Path $w 'vol-e\Effigi images') | Out-Null
Copy-Item -LiteralPath $Old -Destination (Join-Path $w 'vol-e\Effigi images\2026-12-03 Old Disk WD10 123456.img')
$ps = (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' }))
$qArgs = @()
if ($Qemu) {
    $env:TEMP = $w; $env:TMP = $w   # Effigi's small reads through qemu-img stay in the work folder
    & $Qemu convert -f raw -O qcow2 (Join-Path $w 'old.img') (Join-Path $w 'vol-e\Effigi images\proxmox-vm101.qcow2') 2>&1 | Out-Null
    $qArgs = @('-Qemu', $Qemu)
}
function Invoke-Win([string[]]$More) { & $ps -NoProfile -ExecutionPolicy Bypass -File $win -FakeJson $json -FakeVolumes $vjson -OldDisk 1 -NewDisk 2 -Bin $Bin -NtfsBin $NtfsBin @qArgs @More | Out-Null }

# 1. every made-up state draws (the image ones too: a column switched to Image file, 1355A)
foreach ($st in @('pick', 'resume', 'confirm', 'countdown', 'copying', 'quiet', 'done', 'failed', 'pick-image-to', 'pick-image-from', 'confirm-image', 'done-image')) {
    $png = Join-Path $w ('state-' + $st + '.png')
    Invoke-Win @('-RenderPng', $png, '-RenderState', $st)
    Check ('1 state ' + $st + ' draws') ((Test-Path -LiteralPath $png) -and -not (Test-Path -LiteralPath ($png + '.error.txt')))
}
# 1a. the Convert states (1359-1365), with qemu-img
if ($Qemu) {
    foreach ($st in @('pick-convert', 'confirm-convert', 'converting', 'done-convert', 'pick-foreign-to-disk')) {
        $png = Join-Path $w ('state-' + $st + '-1024.png')
        Invoke-Win @('-RenderPng', $png, '-RenderState', $st, '-TestWidth', '1008', '-TestHeight', '688')
        Check ('1a state ' + $st + ' draws at 1008x688') ((Test-Path -LiteralPath $png) -and -not (Test-Path -LiteralPath ($png + '.error.txt')))
    }
} else { Write-Host 'SKIP 1a the Convert states: no -Qemu' }
# 1b. at 1024x768's work area (a 1008 x 688 client)
foreach ($st in @('pick', 'pick-image-to', 'pick-image-from')) {
    $png = Join-Path $w ('state-' + $st + '-1024.png'); Invoke-Win @('-RenderPng', $png, '-RenderState', $st, '-TestWidth', '1008', '-TestHeight', '688')
    Check ('1b ' + $st + ' draws at 1008x688') ((Test-Path -LiteralPath $png) -and -not (Test-Path -LiteralPath ($png + '.error.txt')))
}

# 2. a real copy through the window
$png = Join-Path $w 'auto-1.png'; Invoke-Win @('-RenderPng', $png, '-AutoJob')
$state = @(Get-Content -LiteralPath ($png + '.state.txt') -ErrorAction SilentlyContinue)
Check ('2a the copy ends done (' + ($state -join ' / ') + ')') ($state.Count -and $state[0] -eq 'done')
$copies = Join-Path $w 'copies'
$folders = @(Get-ChildItem -LiteralPath $copies -Directory -ErrorAction SilentlyContinue)
Check '2b one copy folder beside the test disks' ($folders.Count -eq 1)
$log = ''; if ($folders.Count) { $log = [IO.File]::ReadAllText((Join-Path $folders[0].FullName 'effigi.log')) }
Check '2c the worker took the new disk offline before writing (image: nothing mounted)' ($log -match 'new disk offline: image file')
Check '2d the after-steps ran (sgdisk -v clean)' ($log -match 'Partition table check: OK')

# 3. the same pair again: the engine finds the folder (the window's "going on from") and says it is finished
. (Join-Path $repo 'owntools\IanitorEffigi.ps1')
$disks = @(Get-EffigiDisks -FakeJson $json)
$o = @($disks | Where-Object { $_.Number -eq 1 })[0]; $n = @($disks | Where-Object { $_.Number -eq 2 })[0]
$f = Find-EffigiCopyFolder -Root $copies -Old $o -New $n
Check '3a the same pair finds its copy folder' ($f -and $folders.Count -and $f -eq $folders[0].FullName)
$info = Get-EffigiCopyInfo $f
Check ('3b the copy info says finished, ' + $(if ($info) { $info.Pct } else { '?' }) + ' %') ($info -and $info.Done -and $info.Pct -eq 100 -and $info.Made)
$png = Join-Path $w 'auto-2.png'; Invoke-Win @('-RenderPng', $png, '-AutoJob')
$folders2 = @(Get-ChildItem -LiteralPath $copies -Directory)
$log2 = [IO.File]::ReadAllText((Join-Path $folders[0].FullName 'effigi.log'))
Check '3c a second run goes on in the same folder' ($folders2.Count -eq 1 -and $log2 -match 'going on in this folder')

# 4. Start fresh: the worker with Fresh = true makes a new folder
$sp = Join-Path $w 'fresh-status.json'
$job = [ordered]@{ OldNumber = 1; NewNumber = 2; OldIdentity = $o.Identity; NewIdentity = $n.Identity; CopiesRoot = $copies; Fresh = $true
                   Bin = $Bin; NtfsBin = $NtfsBin; StatusPath = $sp; StopPath = (Join-Path $w 'fresh-stop.flag'); Phase = 'copy'; FakeJson = $json }
$jp = Join-Path $w 'fresh-job.json'; ($job | ConvertTo-Json) | Set-Content -LiteralPath $jp -Encoding ASCII
& $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'owntools\IanitorEffigiWorker.ps1') -Job $jp | Out-Null
$st = Get-Content -LiteralPath $sp -Raw | ConvertFrom-Json
Check ('4a Start fresh copies again: ' + $st.State + ' - ' + $st.Message) ($st.State -eq 'done')
Check '4b ... into a new copy folder (the old one kept)' (@(Get-ChildItem -LiteralPath $copies -Directory).Count -eq 2)

# 5. the interface review's fixes (4 Dec 2026), read from each render's .info.txt: 1500 the hand-off rule, 1501
# -DiskKey, 1502 the Windows line, 1508 the sender still open, 1511 Disk Generalmajor to the front and the image line
$fs = [IO.File]::Create((Join-Path $w 'stick.img')); $fs.SetLength(300MB); $fs.Close()
$json5 = Join-Path $w 'disks5.json'
'[{"Number":1,"Serial":"WD-OLD123456","Model":"Old Disk WD10","Image":"old.img"},{"Number":2,"Serial":"S5NEW987654","Model":"New Disk SSD","Image":"new.img","Windows":[{"Letter":"E","ComputerName":"RECEPTION-PC"}]},{"Number":3,"Serial":"STICK0001","Model":"SanDisk Ultra","Image":"stick.img","IsStick":true}]' | Set-Content -LiteralPath $json5 -Encoding ASCII
function Get-Info([string]$Name, [string[]]$A, [string]$State = 'pick') {
    $png = Join-Path $w ('fix-' + $Name + '.png')
    & $ps -NoProfile -ExecutionPolicy Bypass -File $win -FakeJson $json5 -FakeVolumes $vjson -Bin $Bin -NtfsBin $NtfsBin -RenderPng $png -RenderState $State @A | Out-Null
    $h = @{ ok = ((Test-Path -LiteralPath $png) -and -not (Test-Path -LiteralPath ($png + '.error.txt'))) }
    foreach ($l in @(Get-Content -LiteralPath ($png + '.info.txt') -ErrorAction SilentlyContinue)) { $i = $l.IndexOf('='); if ($i -gt 0) { $h[$l.Substring(0, $i)] = $l.Substring($i + 1) } }
    return $h
}
. (Join-Path $repo 'owntools\IanitorDiskShared.ps1')
$i = Get-Info 'stick' @('-OldDisk', '3', '-From', 'disk-general')
Check ('5a 1500: the stick handed over is NOT the From disk; folded on its greyed card, a red line (' + $i.hand + ')') ($i.ok -and $i.old -eq '-' -and $i.hand -eq 'refused | Disk 3 cannot be copied from. It is the IanitorPE stick.' -and $i.from -match '^text Disk 3 cannot be copied from\..* \|\| card 3 off \|\| button Change disk\.\.\.$')
Check '5b 1500: ... and the To side does not call disk 3 the From disk' ($i.to -notmatch 'This is the From disk')
$i = Get-Info 'missing' @('-OldDisk', '9', '-From', 'disk-general')
Check ('5c 1500: a disk that is not there: nothing chosen, all disks shown, the line (' + $i.hand + ')') ($i.ok -and $i.old -eq '-' -and $i.hand -eq 'missing | Disk 9 (asked for by Disk Generalmajor) is not here any more.' -and $i.from -match 'card 1 \|\| card 2' -and $i.from -notmatch 'Change disk')
$k2 = Get-IanitorDiskKeyArg ([pscustomobject]@{ Number = 2; UniqueId = ('IMAGE-' + [IO.Path]::GetFullPath((Join-Path $w 'new.img'))) })
$k1 = Get-IanitorDiskKeyArg ([pscustomobject]@{ Number = 1; UniqueId = ('IMAGE-' + [IO.Path]::GetFullPath((Join-Path $w 'old.img'))) })
$i = Get-Info 'changed' @('-OldDisk', '1', '-DiskKey', $k2, '-From', 'disk-general')
Check ('5d 1501: disk 1 with disk 2''s key: refused, it says where the meant disk is (' + $i.hand + ')') ($i.ok -and $i.old -eq '-' -and $i.hand -like 'changed | Disk 1 is not the disk Disk Generalmajor meant any more (a disk was plugged in or out). It is disk 2 now.' -and $i.from -match 'card 1 off')
$i = Get-Info 'rightkey' @('-OldDisk', '1', '-NewDisk', '2', '-DiskKey', $k1, '-From', 'disk-general')
Check ('5e 1501: the right key: chosen and folded (' + $i.hand + ')') ($i.ok -and $i.old -eq '1' -and $i.hand -like 'chosen | Disk 1 was chosen in Disk Generalmajor.*' -and $i.from -match 'card 1 chosen \|\| button Change disk')
Check ('5f 1502: the To card''s Windows line (' + $i.win + ')') ($i.win -eq '2: Windows found on E:, computer name RECEPTION-PC')
$i = Get-Info 'td-open' @('-OldDisk', '1', '-NewDisk', '2', '-From', 'testdisk', '-FromPid', [string]$PID) 'done'
Check ('5g 1508: TestDisk-I still open: asked to close first, never a second one (' + $i.plan + ')') ($i.ok -and $i.plan -eq 'ask | TestDisk-I is still open on disk 1. Close it and open it on the copy (disk 2)?')
$i = Get-Info 'td-closed' @('-OldDisk', '1', '-NewDisk', '2', '-From', 'testdisk') 'done'
Check ('5h 1508: TestDisk-I closed: opened on the copy (' + $i.plan + ')') ($i.ok -and $i.plan -like 'start*' -and $i.back -eq 'Find lost partitions on the copy')
$i = Get-Info 'dg-open' @('-OldDisk', '1', '-NewDisk', '2', '-From', 'disk-general', '-FromPid', [string]$PID) 'done'
Check ('5i 1511: Disk Generalmajor still open: to the front, Effigi stays (' + $i.plan + ')') ($i.ok -and $i.plan -like 'front*' -and $i.to -match 'card 2 chosen')
$i = Get-Info 'uf-image' @('-OldDisk', '1', '-From', 'unformat') 'done-image'
Check ('5j 1511: an image copy for Salvage (recover formatted disk) says why there is no button (' + $i.noback + ')') ($i.ok -and $i.back -eq '' -and $i.noback -like 'Salvage (recover formatted disk) works on disks, not image files:*')

# 6. 1455A "Copy every byte (for TestDisk)": the states draw at 1024x768, the tick is offered for a disk, and a copy
# through the window with -EveryByte sends EveryByte in the job and makes an every-byte copy folder
foreach ($st in @('pick-everybyte', 'confirm-everybyte', 'copying-everybyte', 'done-everybyte')) {
    $i = Get-Info ($st + '-1024') @('-OldDisk', '1', '-NewDisk', '2', '-TestWidth', '1008', '-TestHeight', '688') $st
    Check ('6a state ' + $st + ' draws at 1008x688 (' + $i.everybyte + ')') ($i.ok -and $i.everybyte -like 'True offered True*')
}
$i = Get-Info 'eb-off' @('-OldDisk', '1', '-NewDisk', '2') 'pick'
Check ('6b without the tick: offered, not on (' + $i.everybyte + ')') ($i.ok -and $i.everybyte -like 'False offered True*')
$png = Join-Path $w 'auto-eb.png'; Invoke-Win @('-RenderPng', $png, '-AutoJob', '-EveryByte')
$state = @(Get-Content -LiteralPath ($png + '.state.txt') -ErrorAction SilentlyContinue)
Check ('6c an every-byte copy through the window ends done (' + ($state -join ' / ') + ')') ($state.Count -and $state[0] -eq 'done')
$ebf = @(Get-ChildItem -LiteralPath $copies -Directory | Where-Object { (Get-Content -LiteralPath (Join-Path $_.FullName 'pair.json') -Raw | ConvertFrom-Json).Mode -eq 'every-byte' })
Check ('6d ... in its own every-byte copy folder (' + $ebf.Count + ')') ($ebf.Count -eq 1)
$ebl = ''; if ($ebf.Count) { $ebl = [IO.File]::ReadAllText((Join-Path $ebf[0].FullName 'effigi.log')) }
Check '6e ... the log says mode every-byte and the copy was kept exactly' ($ebl -match 'mode every-byte' -and $ebl -match 'Copy kept exactly: OK')
$oh = (Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $w 'old.img')).Hash
$ol = (Get-Item (Join-Path $w 'old.img')).Length
$fs = [IO.File]::OpenRead((Join-Path $w 'new.img')); $buf = New-Object byte[] $ol; $nr = 0; while ($nr -lt $ol) { $r = $fs.Read($buf, $nr, $ol - $nr); if ($r -le 0) { break }; $nr += $r }; $fs.Close()
$nh = [BitConverter]::ToString(([Security.Cryptography.SHA256]::Create()).ComputeHash($buf, 0, $nr)) -replace '-', ''
Check '6f ... the To disk holds every byte of the From disk' ($nh -eq $oh)

# 7. E01 / Ex01 in the window (2538A 2539B, 9 Dec 2026): the picker, the two E01 pickers, the four boxes beside the
# notes box, the examiner remembered, a stopped copy found again by its raw working copy and finished through the
# window, the report button, an .E01 as the From image
$i = Get-Info 'e01-noprog' @('-OldDisk', '1') 'pick-e01-to'
Check ('7a without the E01 programs the volumes say why (' + $i.formats + ')') ($i.ok -and $i.formats -eq 'vhdx,img,e01,ex01,zst,clonezilla' -and $i.to -match 'E01 programs \(ewfacquire, ewfexport, ewfverify, ewfinfo\) are missing')
if ($Ewf) {
    $ea = @('-OldDisk', '1', '-Ewf', $Ewf, '-TestWidth', '1008', '-TestHeight', '688')
    [IO.File]::WriteAllText((Join-Path $copies 'effigi-examiner.txt'), 'Kari Nordmann', (New-Object Text.ASCIIEncoding))
    $i = Get-Info 'e01-pick' $ea 'pick-e01-to'
    Check ('7b E01 picked for a disk: the format, the two pickers, the room with the working copy (' + $i.ewf + ')') ($i.ok -and $i.ewf -match '^e01 \| fast \| 2 GiB \| need \d+ work [1-9]\d*$' -and $i.topath -clike '*.E01' -and $i.to -match 'button E01: evidence file' -and $i.to -match 'button Ex01: EnCase 7 \(experimental\)' -and $i.to -match 'button Fast' -and $i.to -match 'button 650 MiB' -and $i.to -match 'button One file' -and $i.to -match 'the raw working copy')
    $i = Get-Info 'e01-confirm' $ea 'confirm-e01'
    Check ('7c the confirm step: four boxes beside the notes box, the examiner from last time (' + $i.band + ')') ($i.ok -and $i.step -eq 'confirm' -and $i.band -match 'box EwfCase=' -and $i.band -match 'box EwfEvidence=' -and $i.band -match 'box EwfExaminer=Kari Nordmann' -and $i.band -match 'box EwfDescription=' -and $i.band -match 'box NotesBox=' -and $i.band -match 'button Make the E01')
    $i = Get-Info 'e01-packing' $ea 'packing-e01'
    Check '7d the packing state draws' ($i.ok -and $i.step -eq 'copying')
    $i = Get-Info 'e01-done' $ea 'done-e01'
    Check ('7e the done state has the report button (' + $i.band + ')') ($i.ok -and $i.step -eq 'done' -and $i.band -match 'button Open the E01 report')
    $i = Get-Info 'e01-convert' @('-Ewf', $Ewf, '-TestWidth', '1008', '-TestHeight', '688') 'pick-convert-e01'
    Check ('7f a raw image into an E01: a convert with no working copy (' + $i.ewf + ')') ($i.ok -and $i.ewf -match '^e01 \| fast \| 2 GiB \| need \d+ work 0$' -and $i.formats -eq 'vhdx,vhd,img,qcow2,vmdk,vdi,hdd,e01,ex01,zst,clonezilla')

    # a copy into an E01 that is stopped before the first area (the stop flag is there from the start): the raw working
    # copy and its copy folder stay
    $se = Join-Path $w 'vol-e\Effigi images\stopped case.E01'
    $sp7 = Join-Path $w 'e01-status.json'; $stop7 = Join-Path $w 'e01-stop.flag'; [IO.File]::WriteAllText($stop7, 'stop')
    $job7 = [ordered]@{ OldNumber = 1; NewNumber = -1; OldIdentity = $o.Identity; NewImage = $se; CopiesRoot = $copies; Fresh = $false
                        Bin = $Bin; NtfsBin = $NtfsBin; EwfBin = $Ewf; StatusPath = $sp7; StopPath = $stop7; Phase = 'all'; FakeJson = $json5; FakeVolumes = $vjson
                        Notes = 'stopped on purpose'; Ewf = @{ Compression = 'fast'; SegmentBytes = 2147483648; Case = 'CASE-7' } }
    $jp7 = Join-Path $w 'e01-job.json'; ($job7 | ConvertTo-Json -Depth 4) | Set-Content -LiteralPath $jp7 -Encoding ASCII
    & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'owntools\IanitorEffigiWorker.ps1') -Job $jp7 | Out-Null
    $st7 = Get-Content -LiteralPath $sp7 -Raw | ConvertFrom-Json
    $wk = Join-Path $w 'vol-e\Effigi images\stopped case.effigi-working.img'
    Check ('7g a copy into an E01, stopped: ' + $st7.State + '; the raw working copy is kept, no E01 yet') ($st7.State -eq 'stopped' -and (Test-Path -LiteralPath $wk) -and -not (Test-Path -LiteralPath $se))
    $i = Get-Info 'e01-resume' $ea 'pick-e01-to'
    Check ('7h the window proposes the same name again and finds the copy to go on with (' + $i.topath + ' | ' + $i.resume + ')') ($i.ok -and $i.topath -like '*\stopped case.E01' -and $i.resume -eq [string]$st7.Folder -and $i.band -match 'button Start fresh')
    $png = Join-Path $w 'auto-e01.png'
    & $ps -NoProfile -ExecutionPolicy Bypass -File $win -FakeJson $json5 -FakeVolumes $vjson -OldDisk 1 -Bin $Bin -NtfsBin $NtfsBin -Ewf $Ewf -RenderPng $png -RenderState pick-e01-to -AutoJob | Out-Null
    $state = @(Get-Content -LiteralPath ($png + '.state.txt') -ErrorAction SilentlyContinue)
    Check ('7i Go on through the window ends done (' + ($state -join ' / ') + ')') ($state.Count -and $state[0] -eq 'done' -and -not (Test-Path -LiteralPath ($png + '.error.txt')))
    $log7 = ''; try { $log7 = [IO.File]::ReadAllText((Join-Path ([string]$st7.Folder) 'effigi.log')) } catch { }
    Check '7j ... in the same copy folder, into the same working copy' ($log7 -match 'going on in this folder' -and $log7 -match 'ewfacquire ')
    Check '7k ... the E01 is there, the working copy is gone, the report sits beside it' ((Test-Path -LiteralPath $se) -and -not (Test-Path -LiteralPath $wk) -and (Test-Path -LiteralPath ($se + '.effigi-e01.txt')))
    Set-EffigiEwf $Ewf
    $ei = Get-EffigiEwfInfo $se
    Check ('7l ... it holds a disk as big as the From disk, and the examiner remembered from last time (' + $ei.Examiner + ')') ($ei.Ok -and [long]$ei.DiskSize -eq $ol -and $ei.Examiner -eq 'Kari Nordmann')
    $ib = @{}; foreach ($l in @(Get-Content -LiteralPath ($png + '.info.txt') -ErrorAction SilentlyContinue)) { $x = $l.IndexOf('='); if ($x -gt 0) { $ib[$l.Substring(0, $x)] = $l.Substring($x + 1) } }
    Check ('7m ... and the done screen has the E01 report button (' + $ib.band + ')') ([string]$ib.band -match 'button Open the E01 report')
    $jw = @(Get-ChildItem -LiteralPath (Join-Path $w 'effigi-window') -Filter 'job-*.json' | Sort-Object LastWriteTime | Select-Object -Last 1)
    $jj = $null; if ($jw.Count) { $jj = Get-Content -LiteralPath $jw[0].FullName -Raw | ConvertFrom-Json }
    Check '7n the job the window wrote carries Ewf (compression, part size, the four boxes) and EwfBin' ($jj -and $jj.Ewf.Compression -eq 'fast' -and [long]$jj.Ewf.SegmentBytes -eq 2147483648 -and $jj.Ewf.Examiner -eq 'Kari Nordmann' -and [string]$jj.EwfBin -and $null -ne $jj.Ewf.Case -and $null -ne $jj.Ewf.Evidence -and $null -ne $jj.Ewf.Description)
    $i = Get-Info 'e01-from' @('-NewDisk', '2', '-Ewf', $Ewf, '-TestWidth', '1008', '-TestHeight', '688') 'pick-e01-from'
    Check ('7o an .E01 from Effigi images as the From image, onto a disk (old=' + $i.old + ')') ($i.ok -and $i.old -eq '-2' -and $i.new -eq '2' -and -not $i.note)
} else { Write-Host 'SKIP 7b-7o E01 in the window: no -Ewf' }

# 8. qemu-img's formats in the window (2536B 2537A, 9 Dec 2026): images of those formats as the From image, and the
# three new results (a vmdk for ESXi, a fixed VHD for Azure, a Parallels .hdd) with their "not tried" labels. Made last,
# so the images the sections above pick (the first usable one) stay the same.
if ($Qemu) {
    $imd = Join-Path $w 'vol-e\Effigi images'
    $mkq = @{ 'parallels-vm.hdd' = @('parallels', @()); 'old-qemu.qed' = @('qed', @()); 'old-qemu.qcow' = @('qcow', @()); 'split-vm.vmdk' = @('vmdk', @('-o', 'subformat=twoGbMaxExtentSparse')) }
    foreach ($n in $mkq.Keys) { & $Qemu convert -f raw -O $mkq[$n][0] @($mkq[$n][1]) (Join-Path $w 'old.img') (Join-Path $imd $n) 2>&1 | Out-Null }
    $sizeText = $null
    foreach ($c in @(@('hdd', 'Parallels .hdd'), @('qed', 'QED: old QEMU \(experimental support\)'), @('qcow', 'qcow v1: old QEMU \(experimental support\)'), @('vmdk', 'vmdk: VMware'))) {
        $i = Get-Info ('from-' + $c[0]) @('-Qemu', $Qemu, '-NewDisk', '2', '-TestWidth', '1008', '-TestHeight', '688') ('pick-from-' + $c[0])
        Check ('8a ' + $c[0] + ' as the From image, onto a disk: old=' + $i.old + ' oldformat=' + $i.oldformat) ($i.ok -and $i.old -eq '-2' -and $i.new -eq '2' -and $i.oldformat -eq $c[0])
    }
    $cvw = @('-Qemu', $Qemu, '-TestWidth', '1008', '-TestHeight', '688')
    $i = Get-Info 'conv-esxi' $cvw 'pick-convert-esxi'
    Check ('8b a convert into a VMDK for ESXi: button, label, path, variant (' + $i.variant + ' ' + $i.topath + ')') ($i.ok -and $i.variant -eq 'esxi' -and $i.topath -clike '*.vmdk' -and $i.to -match 'button vmdk for ESXi \(streamOptimized\): not tried on ESXi')
    $i = Get-Info 'conv-esxi-confirm' $cvw 'confirm-convert-esxi'
    Check ('8b2 the confirm step says the ESXi file was not tried on ESXi (' + $i.step + ')') ($i.ok -and $i.step -eq 'confirm' -and $i.band -match 'button Convert' -and $i.rows -match 'has not tried it on ESXi')
    $i = Get-Info 'conv-azure' $cvw 'pick-convert-azure'
    Check ('8c a convert into a fixed VHD for Azure (' + $i.variant + ' ' + $i.topath + ')') ($i.ok -and $i.variant -eq 'azure' -and $i.topath -clike '*.vhd' -and $i.to -match 'button VHD fixed for Azure: not tried on Azure')
    $i = Get-Info 'conv-hdd' $cvw 'pick-convert-hdd'
    Check ('8d a convert into a Parallels .hdd (' + $i.topath + ' | ' + $i.formats + ')') ($i.ok -and $i.variant -eq '' -and $i.topath -clike '*.hdd' -and $i.to -match 'button Parallels \.hdd: not tried in Parallels' -and $i.formats -match 'hdd')
    $i = Get-Info 'conv-plain' $cvw 'pick-convert'
    Check ('8e a plain convert: no special kind, and the buttons for them are there (' + $i.variant + ')') ($i.ok -and $i.variant -eq '' -and $i.to -match 'button vmdk for ESXi' -and $i.to -match 'button VHD fixed for Azure' -and $i.to -match 'button vmdk: VMware')
    $i = Get-Info 'pick-disk' @('-Qemu', $Qemu, '-OldDisk', '1') 'pick-image-to'
    Check ('8f a disk copy offers only .vhdx and .img, E01, Ex01 and zstd (' + $i.formats + '; no ESXi or Azure button)') ($i.ok -and $i.formats -eq 'vhdx,img,e01,ex01,zst,clonezilla' -and $i.to -notmatch 'for ESXi' -and $i.to -notmatch 'for Azure')
} else { Write-Host 'SKIP 8 qemu-img formats in the window: no -Qemu' }

# 9. compressed raw in the window (2540B step 3, 2541A, 9 Dec 2026): .img.gz / .img.xz / .img.zst as the From image,
# a .img.zst as the result (the level picker, the room with the working copy, the confirm text, the report button),
# and a real copy into a .zst through the window
if ($Pack) {
    $imd = Join-Path $w 'vol-e\Effigi images'
    $rawSrc = Join-Path $w 'old.img'
    $gzp = Join-Path $imd 'packed-vm.img.gz'; $in = [IO.File]::OpenRead($rawSrc); $o = [IO.File]::Create($gzp); $g = New-Object IO.Compression.GZipStream($o, [IO.Compression.CompressionMode]::Compress); try { $in.CopyTo($g) } finally { $g.Close(); $in.Close() }
    & (Join-Path $Pack 'zstd.exe') -q -f $rawSrc -o (Join-Path $imd 'packed-vm.img.zst')
    $xzp = Join-Path $imd 'packed-vm.img.xz'
    $px = New-Object Diagnostics.ProcessStartInfo; $px.FileName = (Join-Path $Pack 'xz.exe'); $px.Arguments = ('-k -f -T0 -c "' + $rawSrc + '"'); $px.UseShellExecute = $false; $px.RedirectStandardOutput = $true; $px.CreateNoWindow = $true
    $pp = [Diagnostics.Process]::Start($px); $xo = [IO.File]::Create($xzp); $pp.StandardOutput.BaseStream.CopyTo($xo); $xo.Close(); $pp.WaitForExit()
    $pw = @('-Pack', $Pack, '-NewDisk', '2', '-TestWidth', '1008', '-TestHeight', '688')
    foreach ($c in @('gz', 'xz', 'zst')) {
        $i = Get-Info ('from-' + $c) $pw ('pick-from-' + $c)
        Check ('9a ' + $c + ' as the From image, onto a disk: old=' + $i.old + ' oldformat=' + $i.oldformat) ($i.ok -and $i.old -eq '-2' -and $i.new -eq '2' -and $i.oldformat -eq $c -and $i.rows -match 'first unpacked into a raw working file')
    }
    $pz = @('-Pack', $Pack, '-OldDisk', '1', '-TestWidth', '1008', '-TestHeight', '688')
    $i = Get-Info 'zst-pick' $pz 'pick-zst-to'
    Check ('9b zstd picked for a disk: the format, the level picker, the room with the working copy (' + $i.pack + ')') ($i.ok -and $i.pack -match '^True \| normal \| direct False$' -and $i.topath -clike '*.img.zst' -and $i.to -match 'button zstd: compressed raw image' -and $i.to -match 'button Fast' -and $i.to -match 'button Normal' -and $i.to -match 'button Smallest' -and $i.to -match 'the raw working copy')
    $i = Get-Info 'zst-confirm' $pz 'confirm-zst'
    Check ('9c the confirm step says what is made and by way of what (' + $i.band + ')') ($i.ok -and $i.step -eq 'confirm' -and $i.band -match 'button Make the zstd file')
    $i = Get-Info 'zst-packing' $pz 'packing-zst'
    Check '9d the packing state draws' ($i.ok -and $i.step -eq 'copying')
    $i = Get-Info 'zst-done' $pz 'done-zst'
    Check ('9e the done state has the report button (' + $i.band + ')') ($i.ok -and $i.step -eq 'done' -and $i.band -match 'button Open the zstd report')
    $i = Get-Info 'zst-convert' @('-Pack', $Pack, '-TestWidth', '1008', '-TestHeight', '688') 'pick-convert-zst'
    Check ('9f a raw image into a .zst: a convert with no working copy (' + $i.pack + ')') ($i.ok -and $i.pack -match '^True \| normal \| direct True$' -and $i.formats -match ',zst,clonezilla$')
    $i = Get-Info 'zst-nopack' @('-OldDisk', '1') 'pick-zst-to'
    Check ('9g without zstd.exe the volumes say why (' + $i.to + ')') ($i.ok -and $i.to -match 'zstd\.exe is missing')
    # a real copy into a .zst through the window (the examiner and the E01 boxes are not involved)
    $zout = Join-Path $w 'vol-e\Effigi images\auto-copy.img.zst'
    $png = Join-Path $w 'auto-zst.png'
    & $ps -NoProfile -ExecutionPolicy Bypass -File $win -FakeJson $json -FakeVolumes $vjson -OldDisk 1 -Bin $Bin -NtfsBin $NtfsBin -Pack $Pack -RenderPng $png -RenderState pick-zst-to -AutoJob | Out-Null
    $state = @(Get-Content -LiteralPath ($png + '.state.txt') -ErrorAction SilentlyContinue)
    Check ('9h a real copy into a .zst through the window ends done (' + ($state -join ' / ') + ')') ($state.Count -and $state[0] -eq 'done' -and -not (Test-Path -LiteralPath ($png + '.error.txt')))
    $made = @(Get-ChildItem -LiteralPath (Join-Path $w 'vol-e\Effigi images') -Filter '*.img.zst' | Where-Object { $_.Name -notlike 'packed-vm*' })
    Check ('9i ... the .zst is there with its report, and no working copy is left (' + (($made | ForEach-Object { $_.Name }) -join ', ') + ')') ($made.Count -eq 1 -and (Test-Path -LiteralPath ($made[0].FullName + '.effigi-zstd.txt')) -and @(Get-ChildItem -LiteralPath (Join-Path $w 'vol-e\Effigi images') -Filter '*effigi-working*').Count -eq 0)
    $jw = @(Get-ChildItem -LiteralPath (Join-Path $w 'effigi-window') -Filter 'job-*.json' | Sort-Object LastWriteTime | Select-Object -Last 1)
    $jj = $null; if ($jw.Count) { $jj = Get-Content -LiteralPath $jw[0].FullName -Raw | ConvertFrom-Json }
    Check '9j the job the window wrote carries Pack.Level and PackBin' ($jj -and $jj.Pack.Level -eq 'normal' -and [string]$jj.PackBin)
} else { Write-Host 'SKIP 9 compressed raw in the window: no -Pack' }

# 10. a Clonezilla image folder in the window (2543A, 9 Dec 2026, experimental): listed from \Effigi images\, picked as the
# From image, the card and the rows; a partclone image made here (uncompressed, no block checksums) from the published layout
$czd = Join-Path $w 'vol-e\Effigi images\2026-12-09 Clonezilla sda'
New-Item -ItemType Directory -Force -Path $czd | Out-Null
$czfs = New-Object byte[] (4MB); (New-Object Random 5).NextBytes($czfs); [Array]::Clear($czfs, 8192, ($czfs.Length - 8192))
$czh = New-Object byte[] 110; $cza = [Text.Encoding]::ASCII
$cza.GetBytes('partclone-image').CopyTo($czh, 0); $cza.GetBytes('0.3.27').CopyTo($czh, 16); $cza.GetBytes('0002').CopyTo($czh, 30); $czh[34] = 0xDE; $czh[35] = 0xC0; $cza.GetBytes('EXT4').CopyTo($czh, 36)
[BitConverter]::GetBytes([uint64]4MB).CopyTo($czh, 52); [BitConverter]::GetBytes([uint64]1024).CopyTo($czh, 60); [BitConverter]::GetBytes([uint64]2).CopyTo($czh, 68); [BitConverter]::GetBytes([uint64]2).CopyTo($czh, 76)
[BitConverter]::GetBytes([uint32]4096).CopyTo($czh, 84); [BitConverter]::GetBytes([uint32]18).CopyTo($czh, 88); [BitConverter]::GetBytes([uint16]2).CopyTo($czh, 92); [BitConverter]::GetBytes([uint16]64).CopyTo($czh, 94); $czh[105] = 1
$czbm = New-Object byte[] 128; $czbm[0] = 3
[BitConverter]::GetBytes([uint32](-bnot (Get-EfCrc0 $czh 0 106) -band 4294967295)).CopyTo($czh, 106)
$czms = New-Object IO.MemoryStream; $czms.Write($czh, 0, 110); $czms.Write($czbm, 0, 128)
$c4 = [BitConverter]::GetBytes([uint32](-bnot (Get-EfCrc0 $czbm 0 128) -band 4294967295)); $czms.Write($c4, 0, 4); $czms.Write($czfs, 0, 8192)
[IO.File]::WriteAllBytes((Join-Path $czd 'sda1.ext4-ptcl-img'), $czms.ToArray())
[IO.File]::WriteAllText((Join-Path $czd 'sda-pt.sf'), ("label: dos`nunit: sectors`nsector-size: 512`n`n/dev/sda1 : start= 2048, size= 8192, type=83`n"), (New-Object Text.ASCIIEncoding))
$czmbr = New-Object byte[] 512; $czmbr[510] = 0x55; $czmbr[511] = 0xAA; [IO.File]::WriteAllBytes((Join-Path $czd 'sda-mbr'), $czmbr)
$ci = Get-EffigiImageInfo $czd
Check ('10a the Clonezilla folder reads: ' + $ci.Message + ' ' + $ci.DiskSize) ($ci.Ok -and $ci.DiskSize -eq (10240 * 512))
$i = Get-Info 'from-clonezilla' @('-NewDisk', '2', '-TestWidth', '1008', '-TestHeight', '688') 'pick-from-clonezilla'
Check ('10b the folder as the From image, onto a disk: old=' + $i.old + ' oldformat=' + $i.oldformat) ($i.ok -and $i.old -eq '-2' -and $i.oldformat -eq 'clonezilla' -and $i.rows -match 'rebuilt as a raw disk file' -and $i.rows -match 'Experimental support')
$i = Get-Info 'from-clonezilla-list' @('-NewDisk', '2', '-TestWidth', '1008', '-TestHeight', '688') 'pick-image-from'
Check ('10c the image list names it and has the folder button (' + $i.from + ')') ($i.ok -and $i.from -match 'Clonezilla folder')

# 11. a Macrium Reflect X image in the window (2544A, 10 Dec 2026, experimental support): Macrium's own demo image, read by
# the real converter (-j: no administrator needed); listed from \Effigi images\, picked as the From image, the card and the rows
if ($Macrium -and $Sample -and (Test-Path -LiteralPath (Join-Path $Macrium 'img_to_vhdx.exe')) -and (Test-Path -LiteralPath $Sample)) {
    Set-EffigiMr $Macrium
    Copy-Item -LiteralPath $Sample -Destination (Join-Path $w 'vol-e\Effigi images\2026-12-10 Macrium demo.mrimgx')
    $mi11 = Get-EffigiImageInfo (Join-Path $w 'vol-e\Effigi images\2026-12-10 Macrium demo.mrimgx')
    Check ('11a the Macrium image reads: ' + $mi11.Message + ' ' + $mi11.DiskSize) ($mi11.Ok -and $mi11.Format -eq 'mrimgx' -and $mi11.DiskSize -eq 128849018880)
    $i = Get-Info 'from-mrimgx' @('-NewDisk', '2', '-Macrium', $Macrium, '-TestWidth', '1008', '-TestHeight', '688') 'pick-from-mrimgx'
    Check ('11b the image as the From image, onto a disk: old=' + $i.old + ' oldformat=' + $i.oldformat) ($i.ok -and $i.old -eq '-2' -and $i.oldformat -eq 'mrimgx' -and $i.rows -match 'made into a VHDX' -and $i.rows -match 'administrator' -and $i.rows -match 'Experimental support')
    $i = Get-Info 'from-mrimgx-list' @('-NewDisk', '2', '-Macrium', $Macrium, '-TestWidth', '1008', '-TestHeight', '688') 'pick-image-from'
    Check ('11c the image list shows it (' + $i.from + ')') ($i.ok)
} else { Write-Host 'SKIP 11 Macrium in the window: no -Macrium and -Sample' }

# 12. a Clonezilla image folder as the RESULT in the window (2550A-2553B, 10 Dec 2026, experimental support): the button, the
# level picker (as for .img.zst), the room with the working copy, the rows and the experimental wording, the packing and done
# states, a raw image into a .clonezilla (a convert), and a real copy through the window that ends done with the folder there
if ($Pack) {
    $pc = @('-Pack', $Pack, '-OldDisk', '1', '-TestWidth', '1008', '-TestHeight', '688')
    $i = Get-Info 'cz-pick' $pc 'pick-clonezilla-to'
    Check ('12a Clonezilla picked for a disk: the format, the level picker, the room with the working copy (' + $i.pack + ' | ' + $i.topath + ')') ($i.ok -and $i.pack -match '^True \| normal \| direct False$' -and $i.topath -clike '*.clonezilla' -and $i.to -match 'button Clonezilla image folder \(experimental support\)' -and $i.to -match 'button Fast' -and $i.to -match 'button Normal' -and $i.to -match 'button Smallest' -and $i.to -match 'the raw working copy')
    $i = Get-Info 'cz-packing' $pc 'packing-clonezilla'
    Check '12b the writing state draws' ($i.ok -and $i.step -eq 'copying')
    $i = Get-Info 'cz-done' $pc 'done-clonezilla'
    Check ('12c the done state draws, says experimental, has no zstd report button (' + $i.band + ')') ($i.ok -and $i.step -eq 'done' -and $i.band -notmatch 'zstd report')
    $i = Get-Info 'cz-convert' @('-Pack', $Pack, '-TestWidth', '1008', '-TestHeight', '688') 'pick-convert-zst'
    Check ('12d the formats of a convert end with clonezilla (' + $i.formats + ')') ($i.ok -and $i.formats -match ',zst,clonezilla$')
    $czo = Join-Path $w 'vol-e\Effigi images'
    $before = @(Get-ChildItem -LiteralPath $czo -Directory -Filter '*.clonezilla' -ErrorAction SilentlyContinue).Count
    $png = Join-Path $w 'auto-cz.png'
    & $ps -NoProfile -ExecutionPolicy Bypass -File $win -FakeJson $json -FakeVolumes $vjson -OldDisk 1 -Bin $Bin -NtfsBin $NtfsBin -Pack $Pack -RenderPng $png -RenderState pick-clonezilla-to -AutoJob | Out-Null
    $state = @(Get-Content -LiteralPath ($png + '.state.txt') -ErrorAction SilentlyContinue)
    Check ('12e a real copy into a Clonezilla image folder through the window ends done (' + ($state -join ' / ') + ')') ($state.Count -and $state[0] -eq 'done' -and -not (Test-Path -LiteralPath ($png + '.error.txt')))
    $madeC = @(Get-ChildItem -LiteralPath $czo -Directory -Filter '*.clonezilla' -ErrorAction SilentlyContinue)
    Check ('12f ... the folder is there with its small files, and no working copy is left (' + (($madeC | ForEach-Object { $_.Name }) -join ', ') + ')') ($madeC.Count -eq ($before + 1) -and (Test-Path -LiteralPath (Join-Path $madeC[-1].FullName 'Info-saved-by-cmd.txt')) -and @(Get-ChildItem -LiteralPath $czo -Filter '*effigi-working*').Count -eq 0)
} else { Write-Host 'SKIP 12 Clonezilla result in the window: no -Pack' }

Write-Host ''
Write-Host ('failures: ' + $script:fails + '   work: ' + $w)
exit $script:fails
