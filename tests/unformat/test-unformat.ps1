<#
  test-unformat.ps1 - host tests for Recover formatted disk (808A-819A), on COPIES of the format test disks.
  The original images (-Source: A-quick.vhd, B-quick-write.vhd, D-system.vhd and their *-manifest-before.csv, made by
  Make-FormatTestDisks.ps1) are only read, to copy them; everything else is written under -Work (a scratch folder).

  1. Worker on disks D (system layout), A (data disk) and B (written after the format): scan, restore every file,
     scored with score_recovery.py against the manifests. Expected (host trial 3 Dec): D 59/60 exact, A 59/60 by name
     with folders lost, B nearly nothing; the NTFS-compressed file is reported, and no 0-byte file is left.
  2. Stop + go on (819A): a scan stopped at once and resumed gives the same tree as one run.
  3. Probe: GPT + NTFS on D; a made-up exFAT image is named exFAT.
  4. Window: every state drawn (-RenderAll, one process); the real scan + restore (+ PhotoRec unless -NoPhotoRec)
     through the window on D (-AutoJob), scan + restore on A.

  Process starts: Python about 20, PowerShell 2 (+ PhotoRec 1 unless -NoPhotoRec).
  Usage: test-unformat.ps1 -Work <scratch folder> -Source <test disk folder> -Python <stick python.exe>
         -Scorer <score_recovery.py> [-PhotoRec <photorec_win.exe>] [-NoPhotoRec] [-NoWindow]
  (no default paths: the repo keeps no private paths)
#>
param(
    [Parameter(Mandatory = $true)][string]$Work,
    [Parameter(Mandatory = $true)][string]$Source,
    [Parameter(Mandatory = $true)][string]$Python,
    [Parameter(Mandatory = $true)][string]$Scorer,
    [string]$PhotoRec = '',
    [switch]$NoPhotoRec,
    [switch]$NoWindow
)
$ErrorActionPreference = 'Stop'
if (-not $PhotoRec) { $NoPhotoRec = [switch]$true }
$repo =Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$worker = Join-Path $repo 'recuperabit\ianitor_unformat.py'
$window = Join-Path $repo 'owntools\ianitor-unformat.ps1'
$script:Ok = 0; $script:Fail = 0
function Check([bool]$C, [string]$What) { if ($C) { $script:Ok++; Write-Host ('  OK   ' + $What) } else { $script:Fail++; Write-Host ('  FAIL ' + $What) -ForegroundColor Red } }
function Run-Py([string[]]$A) {
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $o = & $Python -I @A 2>$null; $ErrorActionPreference = $eap
    return @($o)
}
function Last-Json($Lines) { $l = @($Lines | Where-Object { $_ -like '{*' }); if (-not $l.Count) { return $null }; return ($l[-1] | ConvertFrom-Json) }

$img = Join-Path $Work 'img'
New-Item -ItemType Directory -Force -Path $img | Out-Null
foreach ($d in 'D-system', 'A-quick', 'B-quick-write') {
    $to = Join-Path $img ($d + '.vhd')
    if (-not (Test-Path -LiteralPath $to)) { Copy-Item -LiteralPath (Join-Path $Source ($d + '.vhd')) -Destination $to }
}

Write-Host '1. Worker: scan, restore every file, score'
$expect = @{ 'D-system' = @{ Exact = 59; Name = 0 }; 'A-quick' = @{ Exact = 0; Name = 59 }; 'B-quick-write' = @{ Exact = 0; Name = 0 } }
foreach ($d in 'D-system', 'A-quick', 'B-quick-write') {
    $v = Join-Path $img ($d + '.vhd'); $st = Join-Path $Work ($d + '.state'); $tr = Join-Path $Work ($d + '.tree'); $out = Join-Path $Work ('out-' + $d)
    Remove-Item -LiteralPath $st, ($st + '.json'), $out -Recurse -Force -ErrorAction SilentlyContinue
    $r = Last-Json (Run-Py @($worker, 'scan', $v, '--state', $st, '--tree', $tr))
    Check ($r -and $r.state -eq 'done') ($d + ': scan done (' + $(if ($r) { $r.message } else { 'no answer' }) + ')')
    $sel = Join-Path $Work ($d + '.sel')
    $lines = @(Get-Content -LiteralPath $tr -Encoding UTF8 | Where-Object { $_ -like "N`t*" } | ForEach-Object { $f = $_.Split("`t"); if ($f[4] -eq 'f') { $f[1] + "`t" + $f[2] } })
    [IO.File]::WriteAllLines($sel, $lines, (New-Object Text.UTF8Encoding($false)))
    $r = Last-Json (Run-Py @($worker, 'restore', $v, '--state', $st, '--select', $sel, '--out', $out, '--report', (Join-Path $out 'recovery-report.txt')))
    Check ($r -and $r.state -eq 'done') ($d + ': restore done (' + $(if ($r) { $r.message } else { 'no answer' }) + ')')
    $zero = @(Get-ChildItem -LiteralPath $out -Recurse -File | Where-Object { $_.Length -eq 0 })
    Check ($zero.Count -eq 0) ($d + ': no 0-byte placeholder files (' + $zero.Count + ')')
    if ($d -ne 'B-quick-write') { Check (@($r.result.failed | Where-Object { $_.path -like '*compressed-notes.txt' -and $_.why -like 'NTFS-compressed*' }).Count -eq 1) ($d + ': the compressed file is named as not recovered') }
    Check (Test-Path -LiteralPath (Join-Path $out 'recovery-report.txt')) ($d + ': report beside the files')
    $score = (& python -I $Scorer (Join-Path $Source ($d + '-manifest-before.csv')) $out $d 2>&1 | Out-String)
    $m = [regex]::Match($score, 'USER FILES \((\d+)\): exact (\d+)\s+name (\d+)\s+content (\d+)\s+damaged (\d+)\s+missing (\d+)')
    if ($m.Success) {
        $ex = [int]$m.Groups[2].Value; $nm = [int]$m.Groups[3].Value
        Write-Host ('       ' + $m.Value)
        if ($d -eq 'B-quick-write') { Check (($ex + $nm) -le 10) ($d + ': nearly nothing back, as in the trial (' + ($ex + $nm) + ')') }
        else { Check ($ex -ge $expect[$d].Exact -and $nm -ge $expect[$d].Name) ($d + ': exact ' + $ex + ', by name ' + $nm + ' (trial: exact ' + $expect[$d].Exact + ', name ' + $expect[$d].Name + ')') }
    } else { Check $false ($d + ': score line found') }
}

Write-Host '2. Stop and go on'
$v = Join-Path $img 'D-system.vhd'; $st = Join-Path $Work 'R.state'; $tr = Join-Path $Work 'R.tree'; $stop = Join-Path $Work 'stop.flag'
Remove-Item -LiteralPath $st, ($st + '.json') -Force -ErrorAction SilentlyContinue
Set-Content -LiteralPath $stop -Value 'stop'
$r = Last-Json (Run-Py @($worker, 'scan', $v, '--state', $st, '--tree', $tr, '--stop', $stop))
Remove-Item -LiteralPath $stop -Force
Check ($r -and $r.state -eq 'stopped') 'a stop flag stops the scan and saves it'
$side = Get-Content -LiteralPath ($st + '.json') -Raw | ConvertFrom-Json
Check (-not $side.done -and [double]$side.pct -gt 0 -and [double]$side.pct -lt 100) ('the save says stopped at ' + $side.pct + ' %')
$r = Last-Json (Run-Py @($worker, 'scan', $v, '--state', $st, '--tree', $tr, '--resume'))
Check ($r -and $r.state -eq 'done') 'going on finishes the scan'
$a = (Get-Content -LiteralPath $tr -Encoding UTF8 | Sort-Object) -join "`n"; $b = (Get-Content -LiteralPath (Join-Path $Work 'D-system.tree') -Encoding UTF8 | Sort-Object) -join "`n"
Check ($a -eq $b) 'the resumed tree is the same as one run'

Write-Host '3. Probe'
$r = Last-Json (Run-Py @($worker, 'probe', $v))
Check ($r.result.table -eq 'GPT' -and @($r.result.partitions | Where-Object { $_.fs -eq 'NTFS' -and $_.number -eq 2 }).Count -eq 1) 'D: GPT, NTFS in partition 2'
# a made-up exFAT stick: MBR, one partition (type 0x07) at sector 2048, an exFAT boot sector
$ex = Join-Path $img 'exfat-stick.img'
$bytes = New-Object byte[] (8MB)
$bytes[446 + 4] = 0x07; [BitConverter]::GetBytes([uint32]2048).CopyTo($bytes, 446 + 8); [BitConverter]::GetBytes([uint32](16384 - 2048)).CopyTo($bytes, 446 + 12)
$bytes[510] = 0x55; $bytes[511] = 0xAA
$bs = 2048 * 512; $bytes[$bs] = 0xEB; $bytes[$bs + 1] = 0x76; $bytes[$bs + 2] = 0x90
[Text.Encoding]::ASCII.GetBytes('EXFAT   ').CopyTo($bytes, $bs + 3); $bytes[$bs + 510] = 0x55; $bytes[$bs + 511] = 0xAA
[IO.File]::WriteAllBytes($ex, $bytes)
$r = Last-Json (Run-Py @($worker, 'probe', $ex))
Check ($r.result.table -eq 'MBR' -and @($r.result.partitions)[0].fs -eq 'exFAT') 'exFAT stick: MBR, exFAT named'

if (-not $NoWindow) {
    Write-Host '4. Window'
    $json = Join-Path $Work 'images.json'
    $ims = @(
        [ordered]@{ Number = 1; Model = 'WDC WD10EZEX (test image D)'; Bus = 'SATA'; Media = 'HDD'; Serial = 'disk-d'; Health = 'Healthy'; ReadUnc = 0; Wear = $null; Image = (Join-Path $img 'D-system.vhd') },
        [ordered]@{ Number = 2; Model = 'Seagate Expansion (test image A)'; Bus = 'USB'; Media = 'HDD'; Serial = 'disk-a'; Health = 'Healthy'; ReadUnc = 0; Wear = $null; Image = (Join-Path $img 'A-quick.vhd') },
        [ordered]@{ Number = 3; Model = 'Seagate ST2000 (test image B)'; Bus = 'SATA'; Media = 'HDD'; Serial = 'smart'; Health = 'Warning'; ReadUnc = 37; Wear = $null; Image = (Join-Path $img 'B-quick-write.vhd') },
        [ordered]@{ Number = 4; Model = 'Samsung 980 (test image B)'; Bus = 'NVMe'; Media = 'SSD'; Serial = 'ssd'; Health = 'Healthy'; ReadUnc = 0; Wear = 3; Image = (Join-Path $img 'B-quick-write.vhd') },
        [ordered]@{ Number = 5; Model = 'SanDisk Ultra (test exFAT image)'; Bus = 'USB'; Media = ''; Serial = 'exfat'; Health = ''; ReadUnc = $null; Wear = $null; Image = $ex }
    )
    ($ims | ConvertTo-Json -Depth 4) | Set-Content -LiteralPath $json -Encoding ASCII
    $renders = Join-Path $Work 'renders'; New-Item -ItemType Directory -Force -Path $renders | Out-Null
    Get-ChildItem -LiteralPath $renders -File -ErrorAction SilentlyContinue | Remove-Item -Force
    $wd = Join-Path $Work 'window'; Remove-Item -LiteralPath $wd -Recurse -Force -ErrorAction SilentlyContinue
    $ps = Join-Path $PSHOME 'powershell.exe'
    $common = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $window, '-Images', $json, '-Python', $Python, '-Worker', $worker, '-WorkDir', $wd)
    & $ps @common -RenderAll $renders -RenderTree (Join-Path $Work 'D-system.tree') -RenderPatient 1 | Out-Null
    $pngs = @(Get-ChildItem -LiteralPath $renders -Filter 'unformat-*.png')
    Check ($pngs.Count -eq 12) ('all 12 states drawn (' + $pngs.Count + ')')
    Check (-not (Test-Path (Join-Path $renders 'unformat.error.txt'))) 'no render error'
    $job = $(if ($NoPhotoRec) { 'restore' } else { 'all' })
    $png = Join-Path $renders ('auto-D-' + $job + '.png')
    $extra = @(); if (-not $NoPhotoRec) { $extra = @('-PhotoRec', $PhotoRec) }
    & $ps @common -RenderPng $png -AutoJob $job -RenderPatient 1 -TargetDir (Join-Path $Work 'window-out-D') @extra | Out-Null
    $s = $null; try { $s = Get-Content -LiteralPath ($png + '.json') -Raw | ConvertFrom-Json } catch { }
    Check ($s -and $s.Scan -and [int]$s.Scan.files -gt 500) ('window scan of D: ' + $(if ($s -and $s.Scan) { $s.Scan.files } else { 'none' }) + ' files')
    Check ($s -and $s.Restore -and [int]$s.Restore.restored -ge 540 -and @($s.Restore.failed).Count -eq 1) ('window restore of D: ' + $(if ($s -and $s.Restore) { [string]$s.Restore.restored + ' restored, ' + @($s.Restore.failed).Count + ' failed' } else { 'none' }))
    if ($s -and $s.Restore) {
        $score = (& python -I $Scorer (Join-Path $Source 'D-system-manifest-before.csv') ([string]$s.Restore.out) 'window D' 2>&1 | Out-String)
        Check ($score -match 'USER FILES \(60\): exact 59') 'window restore of D scores 59 exact'
    }
    if (-not $NoPhotoRec) {
        Check ($s -and $s.PhotoRec -and -not $s.PhotoRec.Error -and [int]$s.PhotoRec.Total -gt 0) ('PhotoRec through the window: ' + $(if ($s -and $s.PhotoRec) { [string]$s.PhotoRec.Total + ' files ' + $s.PhotoRec.Error } else { 'none' }))
    }
    $png = Join-Path $renders 'auto-A-restore.png'
    & $ps @common -RenderPng $png -AutoJob restore -RenderPatient 2 -TargetDir (Join-Path $Work 'window-out-A') | Out-Null
    $s = $null; try { $s = Get-Content -LiteralPath ($png + '.json') -Raw | ConvertFrom-Json } catch { }
    if ($s -and $s.Restore) {
        $score = (& python -I $Scorer (Join-Path $Source 'A-quick-manifest-before.csv') ([string]$s.Restore.out) 'window A' 2>&1 | Out-String)
        Check ($score -match 'USER FILES \(60\): exact 0\s+name 59') 'window restore of A scores 59 by name (folders lost)'
    } else { Check $false 'window restore of A' }
}
Write-Host ''
Write-Host ('{0} OK, {1} failed' -f $script:Ok, $script:Fail) -ForegroundColor $(if ($script:Fail) { 'Red' } else { 'Green' })
exit $script:Fail
