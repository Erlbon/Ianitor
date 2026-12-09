<#
  Show-IanitorLogs.ps1 - reads a VM logs folder (what Run-IanitorVm.ps1 -Logs copies) and prints the checks Claude
  used to do by hand after every VM round (1 Dec 2026): boot time, splash time, keyboard, Cairo starts and exits,
  crash dumps (with .NET's own crash text), panel freezes, Cairo's errors, Wi-Fi. No admin needed. ASCII only.
  Usage:  Show-IanitorLogs.ps1 [-Path <logs folder>]     (default: the newest <Dev.LogRoot>\logs-*)
  Run-IanitorVm.ps1 -Logs runs it by itself after copying.
#>
param([string]$Path)
$ErrorActionPreference = 'Stop'
if (-not $Path) {
    . (Join-Path $PSScriptRoot 'IanitorDev.ps1')   # Dev.LogRoot from dev\ianitor-dev-settings.json (216A)
    $Path = @(Get-ChildItem $IdLogRoot -Directory -Filter 'logs-*' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -Last 1 | ForEach-Object FullName)[0]
    if (-not $Path) { throw ('no ' + $IdLogRoot + '\logs-* folder: run Run-IanitorVm.ps1 -Logs first') }
}
$script:Warn = 0
function Head([string]$t) { Write-Host ''; Write-Host ('== ' + $t) -ForegroundColor Cyan }
function Ok([string]$t) { Write-Host ('   OK    ' + $t) -ForegroundColor Green }
function Bad([string]$t) { $script:Warn++; Write-Host ('   CHECK ' + $t) -ForegroundColor Yellow }
function Info([string]$t) { Write-Host ('         ' + $t) }
function Newest([string]$Filter, [string]$Sub = '') {
    $d = $(if ($Sub) { Join-Path $Path $Sub } else { $Path })
    return @(Get-ChildItem $d -File -Filter $Filter -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch 'Backup' } | Sort-Object Name | Select-Object -Last 1)[0]
}
function Secs([string]$line) {
    $m = [regex]::Match($line, '(\d{1,2}):(\d\d):(\d\d)')
    if (-not $m.Success) { return $null }
    return [int]$m.Groups[1].Value * 3600 + [int]$m.Groups[2].Value * 60 + [int]$m.Groups[3].Value
}

Write-Host ('Ianitor VM logs: ' + $Path)
$vs = Join-Path $Path 'vm-state.txt'
if (Test-Path $vs) { Get-Content $vs | ForEach-Object { Info $_ } }

Head 'Boot (wpeinit)'
$bl = Join-Path $Path 'boot\ianitor-boot.log'
if (Test-Path $bl) {
    $fin = @(Select-String -Path $bl -Pattern 'wpeinit finished in (\d+) s' | Select-Object -Last 1)[0]
    if ($fin) {
        $s = [int]$fin.Matches[0].Groups[1].Value
        if ($s -lt 60) { Ok ('wpeinit took ' + $s + ' s') } else { Bad ('wpeinit took ' + $s + ' s (the firewall hang was 300 s)') }
    } else { Bad 'the boot watch never logged "wpeinit finished" (still running when the logs were taken, or it hung)' }
    Select-String -Path $bl -Pattern 'answer file' | ForEach-Object { Info $_.Line.Trim() }
} else { Bad 'no boot\ianitor-boot.log (boot watch missing from this build?)' }
$wl = Join-Path $Path 'boot\wpeinit.log'
if (Test-Path $wl) {
    Select-String -Path $wl -Pattern 'Spent (\d+)ms installing network components' | ForEach-Object {
        $ms = [int]$_.Matches[0].Groups[1].Value
        if ($ms -lt 30000) { Ok ('network components: ' + $ms + ' ms') } else { Bad ('network components: ' + $ms + ' ms') }
    }
    Select-String -Path $wl -Pattern 'mpssvc' | ForEach-Object { Info ($_.Line -replace '^\S+ \S+, ', '') }
}

Head 'Splash (ianitor-notae)'
$nt = Newest 'ianitor-notae-2*.txt'
if ($nt) {
    $l = @(Get-Content $nt.FullName)
    $ready = @($l | Where-Object { $_ -match 'Ready' } | Select-Object -Last 1)[0]
    if ($ready -and $l.Count) {
        $d = (Secs $ready) - (Secs $l[0])
        if ($d -le 20) { Ok ('splash ready after ' + $d + ' s') } else { Bad ('splash ready after ' + $d + ' s') }
    } else { Bad ('the splash never reached Ready (' + $nt.Name + ')') }
} else { Bad 'no ianitor-notae log' }
$ne = Newest 'ianitor-notae-err-*.txt'
if ($ne -and $ne.Length -gt 0) { Bad ('splash error text: ' + $ne.Name); Get-Content $ne.FullName -TotalCount 5 | ForEach-Object { Info $_ } }

Head 'Panel (ianitor-menu)'
$mn = Newest 'ianitor-menu-*.txt'
if ($mn) {
    $ml = @(Get-Content $mn.FullName)
    $ml | Where-Object { $_ -match ' keyboard: | time zone: ' } | ForEach-Object { Info $_ }
    # panel logs before 2 Dec 2026 say Cairo, later ones Roda
    $starts = @($ml | Where-Object { $_ -match 'starting (Cairo|Roda)' }).Count
    $restarts = @($ml | Where-Object { $_ -match 'Restart (Cairo|Roda|desktop|shell)' }).Count
    Info ('Roda started ' + $starts + ' time(s), ' + $restarts + ' by the Restart button')
    $ended = @($ml | Where-Object { $_ -match '(Cairo|Roda) ended' })
    if ($ended.Count) { foreach ($e in $ended) { Bad $e } } else { Ok 'Roda never ended by itself' }
    $ml | Where-Object { $_ -match 'stall:' } | ForEach-Object { Bad $_ }
    $ml | Where-Object { $_ -match 'FAILED|error|exception' } | Select-Object -First 8 | ForEach-Object { Bad $_ }
} else { Bad 'no ianitor-menu log' }
$hb = Newest 'ianitor-heartbeat-*.txt'
if ($hb) {
    $prev = $null; $gaps = 0
    foreach ($h in @(Get-Content $hb.FullName)) {
        $s = Secs $h
        if ($null -eq $s) { continue }
        if ($null -ne $prev -and ($s - $prev) -gt 45) { Bad ('heartbeat gap ' + ($s - $prev) + ' s before ' + $h.Trim() + ' (the panel froze or the PE stopped)'); $gaps++ }
        $prev = $s
    }
    if (-not $gaps) { Ok 'heartbeat steady (no gap over 45 s)' }
}

Head 'Roda (RodaPE log)'
$cl = Newest '*.log' 'roda'
if (-not $cl) { $cl = Newest '*.log' 'cairo' }     # sticks from before Roda 439A
if ($cl) {
    $cx = @(Get-Content $cl.FullName | Where-Object { $_.Trim() })
    $cx | Where-Object { $_ -match 'Keyboard:|Theme|Running as shell' } | ForEach-Object { Info ($_ -replace '^\[[^\]]+\] ', '') }
    $errs = @($cx | Where-Object { $_ -match '\] (Error|Fatal|Warning):' } | ForEach-Object { ($_ -replace '^\[[^\]]+\] ', '') })
    foreach ($g in @($errs | Group-Object | Sort-Object Count -Descending)) { Info ('{0,3} x {1}' -f $g.Count, $g.Name) }
    Info '(known and harmless: WinSparkle 0x8007000B, ShellItemImageFactory REGDB_E_CLASSNOTREG)'
} else { Bad 'no cairo\*.log' }

Head 'Crash dumps'
$dumps = @(Get-ChildItem $Path -File -Filter '*-crash-*.dmp' -ErrorAction SilentlyContinue)
if (-not $dumps.Count) { Ok 'none' }
foreach ($dmp in $dumps) {
    Bad ('{0} ({1:n0} MB)' -f $dmp.Name, ($dmp.Length / 1MB))
    $py = Get-Command python -ErrorAction SilentlyContinue
    $ft = Join-Path $PSScriptRoot 'dump\find_trace.py'
    if ($py -and (Test-Path $ft)) {
        # .NET writes its own crash report into the process memory: the reason and the managed stack
        $out = @(& $py.Source -I $ft $dmp.FullName 'CoreCLR Version' 2>$null)
        $keep = @($out | Where-Object { $_ -match 'Message:|Description:|Exception|FailFast|^\s+at ' } | Select-Object -First 14)
        if ($keep.Count) { $keep | ForEach-Object { Info $_.Trim() } } else { Info '(no .NET crash report text found in it)' }
    } else { Info '(python or find_trace.py not found: ask Claude to read it)' }
}

Head 'Feature tests (Push-FeatureTests.ps1)'
$ft = @(Get-ChildItem $Path -File | Where-Object { $_.Name -match '^(peroxide-test|clamav-test|lhm-test-.*)\.txt$' })
if (-not $ft.Count) { Info 'none in this folder' }
foreach ($f in $ft) {
    Info ('-- ' + $f.Name)
    # the lines that carry each test's verdict
    Get-Content $f.FullName | Where-Object { $_ -match '^(===|options previewed|inside target|exit code|Exit code|Wall time|Peak working set|Scanned files|Infected files|Time:|.* FOUND$|SUMMARY|OK |FAIL|Setup exit code|freshclam exit)' } |
        Select-Object -First 40 | ForEach-Object { Info ('   ' + $_.Trim()) }
}

Head 'Wi-Fi'
$wf = Newest 'ianitor-wifi-*.txt'
if ($wf) { Get-Content $wf.FullName -Tail 3 | ForEach-Object { Info $_ } } else { Info 'no Wi-Fi log (a -NoWifi build?)' }

Write-Host ''
if ($script:Warn) { Write-Host ('{0} point(s) to check (yellow). Folder: {1}' -f $script:Warn, $Path) -ForegroundColor Yellow }
else { Write-Host ('All checks OK. Folder: ' + $Path) -ForegroundColor Green }
