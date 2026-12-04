<#
  tests\effigi\test-effigi-window.ps1 - checks Effigi's window (owntools\ianitor-effigi.ps1) on IMAGE FILES only: every
  made-up state draws without an error, a real copy runs through the window (job file, worker, status file), the same
  pair is found again for "going on from", "Start fresh" (job Fresh) makes a new copy folder, and the worker takes the
  new disk "offline" before it writes (an image: nothing mounted). No disk is opened, nothing needs elevation.
  Usage:  & '<repo>\tests\effigi\test-effigi-window.ps1' -Work '<scratch folder>' -Old '<old.img from test-effigi>'
                -Bin '<folder with ddrescue.exe, sgdisk64.exe>' -NtfsBin '<folder with the ntfs-3g tools>'
  -Old: a GPT test disk with NTFS (test-effigi.ps1 makes one: <its work folder>\old.img). Exit code = number of failures.
  ASCII only. The work folder must be on the same drive as the images (sgdisk64).
#>
param([Parameter(Mandatory = $true)][string]$Work, [Parameter(Mandatory = $true)][string]$Old,
      [Parameter(Mandatory = $true)][string]$Bin, [Parameter(Mandatory = $true)][string]$NtfsBin,
      [string]$Qemu = '')   # qemu-img.exe: with it, the Convert states (1359-1365) are drawn too (a qcow2 made from -Old)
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
$ps = Join-Path $PSHOME 'powershell.exe'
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

Write-Host ''
Write-Host ('failures: ' + $script:fails + '   work: ' + $w)
exit $script:fails
