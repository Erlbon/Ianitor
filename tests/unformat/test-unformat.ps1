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
    $score = (& $Python -I $Scorer (Join-Path $Source ($d + '-manifest-before.csv')) $out $d 2>&1 | Out-String)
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
    $env:IANITOR_INUSE_DIR = (Join-Path $Work 'inuse')   # the in-use notes of this test only, not the machine's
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
    $ps = (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' }))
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
        $score = (& $Python -I $Scorer (Join-Path $Source 'D-system-manifest-before.csv') ([string]$s.Restore.out) 'window D' 2>&1 | Out-String)
        Check ($score -match 'USER FILES \(60\): exact 59') 'window restore of D scores 59 exact'
    }
    if (-not $NoPhotoRec) {
        Check ($s -and $s.PhotoRec -and -not $s.PhotoRec.Error -and [int]$s.PhotoRec.Total -gt 0) ('PhotoRec through the window: ' + $(if ($s -and $s.PhotoRec) { [string]$s.PhotoRec.Total + ' files ' + $s.PhotoRec.Error } else { 'none' }))
    }
    $png = Join-Path $renders 'auto-A-restore.png'
    & $ps @common -RenderPng $png -AutoJob restore -RenderPatient 2 -TargetDir (Join-Path $Work 'window-out-A') | Out-Null
    $s = $null; try { $s = Get-Content -LiteralPath ($png + '.json') -Raw | ConvertFrom-Json } catch { }
    if ($s -and $s.Restore) {
        $score = (& $Python -I $Scorer (Join-Path $Source 'A-quick-manifest-before.csv') ([string]$s.Restore.out) 'window A' 2>&1 | Out-String)
        Check ($score -match 'USER FILES \(60\): exact 0\s+name 59') 'window restore of A scores 59 by name (folders lost)'
    } else { Check $false 'window restore of A' }

    # -----------------------------------------------------------------------------------------------------------------
    # Part 3: the shared disk card and list, the hand-off, the in-use notes, Copy it first, closing (1421A 1425A 1426A 1427A 1508)
    # -----------------------------------------------------------------------------------------------------------------
    Write-Host '5. Window: hand-off, in-use notes, Copy it first, closing'
    $inuse = Join-Path $Work 'inuse'; if (Test-Path -LiteralPath $inuse) { Remove-Item -LiteralPath $inuse -Recurse -Force }
    $env:IANITOR_INUSE_DIR = $inuse
    . (Join-Path $repo 'owntools\IanitorCommon.ps1')
    . (Join-Path $repo 'owntools\IanitorDiskShared.ps1')
    . (Join-Path $repo 'owntools\IanitorDiskCard.ps1')
    function Get-WinInfo([string[]]$More, [string]$Name) {
        $out = Join-Path $renders ('h-' + $Name + '.png')
        Remove-Item -LiteralPath $out, ($out + '.info.txt'), ($out + '.error.txt') -Force -ErrorAction SilentlyContinue
        $p = Start-Process -FilePath $ps -ArgumentList (@('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $window + '"'), '-Images', ('"' + $json + '"'), '-Python', ('"' + $Python + '"'),
            '-Worker', ('"' + $worker + '"'), '-WorkDir', ('"' + $wd + '"'), '-RenderPng', ('"' + $out + '"')) + $More) -WindowStyle Hidden -PassThru
        if (-not $p.WaitForExit(120000)) { try { $p.Kill() } catch { } }
        $h = @{ Text = '' }
        if (Test-Path -LiteralPath ($out + '.info.txt')) {
            $all = @(Get-Content -LiteralPath ($out + '.info.txt'))
            foreach ($l in $all) { if ($l -match '^(HandState|Chosen|Folded|Line|Note|EffigiArgs)=(.*)$') { $h[$Matches[1]] = $Matches[2] } }
            $h.Text = ($all -join "`n")
        }
        return $h
    }
    $h = Get-WinInfo @('-RenderState', 'handoff') 'none'
    Check ($h.HandState -eq 'none' -and $h.Chosen -eq 'none') 'opened without -Disk: all disks, nothing chosen' ($h.HandState + '/' + $h.Chosen)
    $h = Get-WinInfo @('-RenderState', 'handoff', '-Disk', '2') 'chosen'
    Check ($h.HandState -eq 'chosen' -and $h.Chosen -eq '2' -and $h.Folded -eq 'True') 'opened with -Disk 2: chosen, the others folded behind Change disk' ($h.HandState + '/' + $h.Chosen + '/' + $h.Folded)
    $h = Get-WinInfo @('-RenderState', 'handoff', '-Disk', '9') 'missing'
    Check ($h.HandState -eq 'missing' -and $h.Chosen -eq 'none' -and $h.Line) 'disk 9 is gone: all disks, nothing chosen, a line says so' ($h.HandState + '/' + $h.Chosen + '/' + $h.Line)
    $h = Get-WinInfo @('-RenderState', 'handoff', '-Disk', '2', '-DiskKey', 'not-this-disk') 'changed'
    Check ($h.HandState -eq 'changed' -and $h.Chosen -eq 'none' -and $h.Line) 'the disk at that number is another one now: nothing chosen, a line says so' ($h.HandState + '/' + $h.Chosen + '/' + $h.Line)
    Check ($h.Text -notmatch 'kB|bytes') 'sizes in the shared words (binary units), no kB or bytes' ''

    $sleeper = Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-Command', 'Start-Sleep -Seconds 300') -WindowStyle Hidden -PassThru
    try {
        # another tool is on the disk: a warning on the card, the scan still allowed (it only reads)
        [void](Set-IanitorDiskInUse -Tool 'effigi' -Doing 'copying this disk' -Writes $false -Disk ([pscustomobject]@{ Number = 2; UniqueId = ''; Serial = 'disk-a' }) -ProcessId $sleeper.Id)
        $h = Get-WinInfo @('-RenderState', 'handoff', '-Disk', '2') 'inuse-read'
        Check ($h.Chosen -eq '2' -and $h.Text -match 'Effigi') 'another tool reading the disk: still chosen, the card names the tool' ($h.Chosen + ' ' + $h.Text.Length)
        # a writer on the restore target: the restore is refused and says by what (the target disk is pretended with a test hook)
        Remove-Item -LiteralPath $inuse -Recurse -Force -ErrorAction SilentlyContinue
        [void](Set-IanitorDiskInUse -Tool 'footgun' -Doing 'wiping this disk' -Writes $true -Disk ([pscustomobject]@{ Number = 7; UniqueId = 'test-target-7'; Serial = '' }) -ProcessId $sleeper.Id)
        $env:IANITOR_TEST_TARGETDISK = '7'
        $outB = Join-Path $Work 'window-out-busy'
        $png = Join-Path $renders 'auto-busy-target.png'
        & $ps @common -RenderPng $png -AutoJob restore -RenderPatient 1 -TargetDir $outB | Out-Null
        $s = $null; try { $s = Get-Content -LiteralPath ($png + '.json') -Raw | ConvertFrom-Json } catch { }
        Check ($s -and -not $s.Restore -and -not $s.Target -and ([string]$s.TargetWhy + [string]$s.Note) -match 'Viper') 'a target another tool is writing: no restore, and the card says by what' $(if ($s) { [string]$s.TargetWhy + [string]$s.Note } else { 'no summary' })
        Check (-not (Test-Path -LiteralPath $outB) -or @(Get-ChildItem -LiteralPath $outB -Recurse -File -ErrorAction SilentlyContinue).Count -eq 0) 'and nothing was written to it'
        # the notes the window itself leaves while it works, and removes after
        Remove-Item -LiteralPath $inuse -Recurse -Force -ErrorAction SilentlyContinue
        $png = Join-Path $renders 'auto-notes.png'
        & $ps @common -RenderPng $png -AutoJob restore -RenderPatient 1 -TargetDir (Join-Path $Work 'window-out-notes') | Out-Null
        $s = $null; try { $s = Get-Content -LiteralPath ($png + '.json') -Raw | ConvertFrom-Json } catch { }
        Check ($s -and [string]$s.Notes.Scan -match 'unformat:1:False') 'the scan leaves a reading note on the formatted disk' $(if ($s) { [string]$s.Notes.Scan } else { 'no summary' })
        Check ($s -and [string]$s.Notes.Restore -match 'unformat:1:False' -and [string]$s.Notes.Restore -match 'unformat:7:True') 'the restore reads the formatted disk and writes a note on the target disk' $(if ($s) { [string]$s.Notes.Restore } else { 'no summary' })
        Check ($s -and -not [string]$s.Notes.After) 'and all of them are gone when the work is done' $(if ($s) { [string]$s.Notes.After } else { 'no summary' })
    } finally { Remove-Item Env:\IANITOR_TEST_TARGETDISK -ErrorAction SilentlyContinue; try { $sleeper.Kill() } catch { }; Remove-Item -LiteralPath $inuse -Recurse -Force -ErrorAction SilentlyContinue }

    # Copy it first: Effigi gets this disk, its key and who is asking (test mode records the arguments, it opens nothing)
    $env:IANITOR_TEST_COPYFIRST = '1'
    $h = Get-WinInfo @('-RenderState', 'handoff', '-Disk', '2') 'copyfirst'
    Remove-Item Env:\IANITOR_TEST_COPYFIRST
    Check ($h.EffigiArgs -match '-OldDisk 2' -and $h.EffigiArgs -match '-DiskKey \S+' -and $h.EffigiArgs -match '-From unformat' -and $h.EffigiArgs -match '-FromPid \d+') 'Copy it first: Effigi gets -OldDisk,-DiskKey, -From unformat, -FromPid' $h.EffigiArgs
    $ga = Get-IanitorDiskToolArgs -Tool unformat -Disk 2 -DiskKey 'k'
    Check (@($ga.Dropped).Count -eq 0 -and ($ga.Args -join ' ') -match '-Disk 2' -and ($ga.Args -join ' ') -match '-DiskKey k') 'Disk Generalmajor passes the disk to Recover formatted disk: nothing dropped' (($ga.Dropped) -join ',')

    # closing: idle = closes; working = asks, No keeps it, Yes closes and stops the worker (1508)
    # a slow stand-in for the worker (waits 40 s, then is the worker), so the scan is surely still running at the close
    $slow = Join-Path $Work 'slow-worker.py'
    [IO.File]::WriteAllLines($slow, @('import runpy, sys, time', 'time.sleep(40)', ('runpy.run_path(r"' + $worker + '", run_name="__main__")')))
    # The window in test mode is off screen and out of the taskbar (Set-IanitorOffscreen). ShowInTaskbar = $false gives
    # the form a hidden owner, and Process.MainWindowHandle skips owned windows, so it stays 0 and CloseMainWindow() asks
    # nothing (these three checks failed from 4 Dec 2026 on). Find the form among the process's own top-level windows
    # by its title instead, and post it WM_CLOSE: the same message CloseMainWindow (Effigi's close request) sends.
    if (-not ('IanitorTest.UfWin' -as [type])) {
        Add-Type -Namespace IanitorTest -Name UfWin -MemberDefinition @'
public delegate bool EnumProc(System.IntPtr h, System.IntPtr l);
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc f, System.IntPtr l);
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(System.IntPtr h, out uint pid);
[System.Runtime.InteropServices.DllImport("user32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)] public static extern int GetWindowText(System.IntPtr h, System.Text.StringBuilder s, int n);
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool PostMessage(System.IntPtr h, uint m, System.IntPtr w, System.IntPtr l);
public static System.IntPtr Find(int pid, string titleStart) {
    System.IntPtr hit = System.IntPtr.Zero;
    EnumWindows(delegate (System.IntPtr h, System.IntPtr l) {
        uint id; GetWindowThreadProcessId(h, out id);
        if (id != (uint)pid) { return true; }
        System.Text.StringBuilder sb = new System.Text.StringBuilder(256); GetWindowText(h, sb, 256);
        if (sb.ToString().StartsWith(titleStart, System.StringComparison.Ordinal)) { hit = h; return false; }
        return true;
    }, System.IntPtr.Zero);
    return hit;
}
'@
    }
    function Close-UfTestWindow($P) {
        $h = [IanitorTest.UfWin]::Find($P.Id, 'Ianitor - Salvage')
        if ($h -eq [IntPtr]::Zero) { return $false }
        return [IanitorTest.UfWin]::PostMessage($h, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)   # WM_CLOSE
    }
    function Test-Close([string]$Answers, [bool]$Working) {
        $env:IANITOR_TEST_CLOSEANSWERS = $Answers
        $env:IANITOR_TEST_OFFSCREEN = '1'   # the window opens off screen (tests never put a window on the screen)
        $wk = $(if ($Working) { $slow } else { $worker })
        $extra = @(); if ($Working) { $extra = @('-AutoScan') }
        $p = Start-Process -FilePath $ps -ArgumentList (@('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $window + '"'), '-Images', ('"' + $json + '"'), '-Python', ('"' + $Python + '"'),
            '-Worker', ('"' + $wk + '"'), '-WorkDir', ('"' + (Join-Path $Work 'win-close') + '"'), '-Disk', '1') + $extra) -WindowStyle Hidden -PassThru
        $res = [ordered]@{ AliveAfterNo = $null; Closed = $false }
        try {
            $until = (Get-Date).AddSeconds(60); while ((Get-Date) -lt $until -and -not $p.HasExited) { if ([IanitorTest.UfWin]::Find($p.Id, 'Ianitor - Salvage') -ne [IntPtr]::Zero) { break }; Start-Sleep -Milliseconds 200 }
            if ($Working) { Start-Sleep -Seconds 3 }
            [void](Close-UfTestWindow $p)
            if ($Working) {
                Start-Sleep -Seconds 3; $res.AliveAfterNo = -not $p.HasExited
                if (-not $p.HasExited) { [void](Close-UfTestWindow $p) }
            }
            $res.Closed = $p.WaitForExit(40000)
        } finally { if (-not $p.HasExited) { try { $p.Kill() } catch { } }; Remove-Item Env:\IANITOR_TEST_CLOSEANSWERS -ErrorAction SilentlyContinue; Remove-Item Env:\IANITOR_TEST_OFFSCREEN -ErrorAction SilentlyContinue }
        return $res
    }
    $c = Test-Close '' $false
    Check $c.Closed 'idle: a close from outside (what Effigi sends) closes the window at once'
    $c = Test-Close 'No,Yes' $true
    Check ($c.AliveAfterNo -eq $true) 'scanning: the first close asks, the answer No keeps the window' ([string]$c.AliveAfterNo)
    Check $c.Closed 'scanning: the second close, answered Yes, closes it'
    Start-Sleep -Seconds 3
    # the window asks the worker to stop (a flag file) and goes; the real worker saves and ends by itself, the slow stand-in
    # never looks, so it is ended here
    Check (@(Get-ChildItem -LiteralPath (Join-Path $Work 'win-close') -Recurse -Filter 'stop-*.flag' -ErrorAction SilentlyContinue).Count -ge 1) 'Yes: the worker was asked to stop (stop flag written)'
    foreach ($lp in @(Get-CimInstance Win32_Process -Filter "Name='python.exe'" | Where-Object { $_.CommandLine -match 'slow-worker' })) { try { Stop-Process -Id $lp.ProcessId -Force } catch { } }
    Remove-Item Env:\IANITOR_INUSE_DIR -ErrorAction SilentlyContinue
}
Write-Host ''
Write-Host ('{0} OK, {1} failed' -f $script:Ok, $script:Fail) -ForegroundColor $(if ($script:Fail) { 'Red' } else { 'Green' })
exit $script:Fail
