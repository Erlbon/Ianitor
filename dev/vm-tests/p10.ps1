<#
  p10.ps1 - VM round, part 10: Vigil (the spyware and open-door check, cards 2506-2515) WITHOUT hands, in the IanitorPE.
  Written 9 Dec 2026 for the round on the VM (the test PC); NOT run yet. Start it with p10.cmd from the stick.
  What it does, in order, and what a failure means:
    1. the files are in the PE: X:\Program Files\Vigil\vigil.exe (the self-contained .NET program unpacks itself into
       the PE's temp folder: the main risk), its licence and notices, the window, the engine, the icon.
    2. vigil.exe itself on every installed Windows it finds (the same rule as the Startup doctor: Windows folder, ntoskrnl,
       no BitLocker-locked drive): exit code, seconds, error text, findings count, notes. Exit 0, 1, 2 = ran; 10 or
       anything else = FAIL with its words.
    3. read only: the registry files of the first Windows (size and time) are the same before and after the run.
    4. the real window (ianitor-vigil.ps1) on each Windows, off screen (-RenderPng), in the dark and the light theme:
       a picture each, and what it shows (groups, rows, notes, buttons) in the log. FAIL = an error text or no picture.
    5. a check of the tile: the panel's script and Programs entry point at ianitor-vigil.ps1.
  It writes only to <stick>\ianitorpe\logs\p10-<time>.txt (+ .json and .png files beside it). It never changes a Windows.
  Then look at the pictures once: marks readable, "Ways into this PC" first, nothing cut off.
  -CheckOnly: a host check (parses, finds its parts, writes to the temp folder, runs nothing).
#>
param([string]$Web = 'X:\Windows\Web\Ianitor', [string]$Exe = 'X:\Program Files\Vigil\vigil.exe', [switch]$CheckOnly)
$ErrorActionPreference = 'Stop'
$stick = Split-Path -Qualifier $PSScriptRoot
$logs = Join-Path $stick 'ianitorpe\logs'
if ($CheckOnly) { $logs = Join-Path ([IO.Path]::GetTempPath()) 'p10-check' }   # a host check never writes outside its temp folder
New-Item -ItemType Directory -Force -Path $logs | Out-Null
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$base = Join-Path $logs ('p10-' + $stamp)
$log = $base + '.txt'
$script:Fails = 0
function Out-P10([string]$t) { $l = (Get-Date -Format 'HH:mm:ss') + ' ' + $t; Add-Content -LiteralPath $log -Value $l; Write-Host $l }
function Test-P10([string]$What, [bool]$Ok, [string]$Detail = '') {
    if ($Ok) { Out-P10 ('PASS ' + $What) } else { $script:Fails++; Out-P10 ('FAIL ' + $What + $(if ($Detail) { '  [' + $Detail + ']' } else { '' })) }
}

Out-P10 'p10: Vigil round, no typing needed. Do not touch the window; it takes a few minutes.'
$ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

# 1. the files
$need = @{ 'vigil.exe' = $Exe; 'window' = (Join-Path $Web 'ianitor-vigil.ps1'); 'engine' = (Join-Path $Web 'IanitorVigil.ps1'); 'icon' = (Join-Path $Web 'ianitor-vigil.ico');
           'theme' = (Join-Path $Web 'IanitorTheme.ps1'); 'common' = (Join-Path $Web 'IanitorCommon.ps1');
           'licence' = (Join-Path (Split-Path -Parent $Exe) 'LICENSE.txt'); 'notices' = (Join-Path (Split-Path -Parent $Exe) 'THIRD-PARTY-NOTICES.md') }
foreach ($k in $need.Keys) { Test-P10 ('1 file there: ' + $k) (Test-Path -LiteralPath $need[$k]) $need[$k] }
foreach ($k in @('window', 'engine')) {
    if (Test-Path -LiteralPath $need[$k]) {
        $perr = $null; [void][System.Management.Automation.Language.Parser]::ParseFile($need[$k], [ref]$null, [ref]$perr)
        Test-P10 ('1 parses: ' + $k) (-not $perr.Count) ($(if ($perr.Count) { $perr[0].Message }))
    }
}
if ($CheckOnly) { Out-P10 ('check only: parts found and parsed, nothing run. Log ' + $log); return }
if (-not (Test-Path -LiteralPath $Exe) -or -not (Test-Path -LiteralPath $need.engine)) { Out-P10 'p10: stopped, the files above are missing (a build without Vigil).'; return }
Out-P10 ('1 vigil.exe: ' + [int]((Get-Item -LiteralPath $Exe).Length / 1MB) + ' MB')
$env:TEMP | ForEach-Object { Out-P10 ('1 the PE''s temp folder (where vigil.exe unpacks itself): ' + $_) }

. $need.theme; . $need.common; . $need.engine
$env:IANITOR_VIGIL = $Exe

# 2. vigil.exe on every Windows
$targets = @(Find-VgTargets)
$locked = @(Get-VgLockedDrives)
Out-P10 ('2 Windows found: ' + $(if ($targets.Count) { (($targets | ForEach-Object { $_.Name }) -join '; ') } else { 'none' }) + '; locked by BitLocker: ' + $(if ($locked.Count) { ($locked -join ', ') } else { 'none' }))
Test-P10 '2 at least one installed Windows to check (put one on the VM disk if not)' ($targets.Count -ge 1)
$first = $null
foreach ($t in $targets) {
    $json = $base + '-' + $t.Letter + '.json'
    $before = @()
    if (-not $first) {
        $first = $t
        foreach ($f in @('SOFTWARE', 'SYSTEM', 'SAM', 'SECURITY', 'DEFAULT')) { $p = Join-Path $t.Root ('Windows\System32\config\' + $f); if (Test-Path -LiteralPath $p) { $i = Get-Item -LiteralPath $p; $before += ($f + ' ' + $i.Length + ' ' + $i.LastWriteTimeUtc.Ticks) } }
    }
    $t0 = Get-Date
    $end = Wait-VgRun (Start-VgRun -Exe $Exe -Target $t.Root -Json $json) 600
    $sec = [int]((Get-Date) - $t0).TotalSeconds
    Test-P10 ('2 vigil.exe ran on ' + $t.Name + ' (exit ' + $end.Exit + ', ' + $sec + ' s)') ($end.Exit -in 0, 1, 2) ((Get-VgExitText $end.Exit $end.Err))
    if ($end.Err.Trim()) { Out-P10 ('2   its error text: ' + $end.Err.Trim()) }
    if ($end.Exit -in 0, 1, 2) {
        try {
            $r = Read-VgResult $json
            Out-P10 ('2   findings: ' + (Get-VgSummary $r))
            foreach ($g in @(Get-VgGroups $r.Findings)) { Out-P10 ('2   area ' + $g.Area + ': ' + @($g.Items).Count) }
            foreach ($n in $r.Notes) { Out-P10 ('2   note (not read): ' + $n) }
        } catch { Test-P10 ('2 the JSON of ' + $t.Name + ' reads') $false $_.Exception.Message }
    }
    if ($t.Letter -eq $first.Letter) {   # (not "$t -eq $first": that compared false in the PE on 9 Dec and skipped this check)
        $after = @()
        foreach ($f in @('SOFTWARE', 'SYSTEM', 'SAM', 'SECURITY', 'DEFAULT')) { $p = Join-Path $t.Root ('Windows\System32\config\' + $f); if (Test-Path -LiteralPath $p) { $i = Get-Item -LiteralPath $p; $after += ($f + ' ' + $i.Length + ' ' + $i.LastWriteTimeUtc.Ticks) } }
        Test-P10 ('3 read only: the registry files of ' + $t.Name + ' are the same after the run (size and time)') ((($before -join '|') -eq ($after -join '|')) -and $before.Count -gt 0) (($before -join '|') + ' -> ' + ($after -join '|'))
    }
}

# 4. the real window, off screen, in both themes
foreach ($t in $targets) {
    foreach ($th in @('dark', 'light')) {
        $png = $base + '-' + $t.Letter + '-' + $th + '.png'
        $o = $base + '-' + $t.Letter + '-' + $th + '.out'
        $env:IANITOR_THEME = $th; $env:IANITOR_TEST_OFFSCREEN = '1'
        $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', ('"' + $need.window + '"'), '-RenderPng', ('"' + $png + '"'), '-LogDir', ('"' + $logs + '"'))
        $p = Start-Process -FilePath $ps -ArgumentList $a -WindowStyle Hidden -PassThru -RedirectStandardOutput $o
        if (-not $p.WaitForExit(900000)) { try { $p.Kill() } catch { } }
        $txt = $(if (Test-Path -LiteralPath $o) { [IO.File]::ReadAllText($o) } else { '' })
        Test-P10 ('4 the window drew ' + $th + ' on ' + $t.Name + ': ' + $png) ((Test-Path -LiteralPath $png) -and $txt -notmatch 'Unexpected error') $txt
        foreach ($l in @($txt -split "`r?`n" | Where-Object { $_ -match '^(stage|status|error text|groups|notes|buttons):' })) { Out-P10 ('4   ' + $l) }
    }
}
Remove-Item Env:\IANITOR_THEME -ErrorAction SilentlyContinue; Remove-Item Env:\IANITOR_TEST_OFFSCREEN -ErrorAction SilentlyContinue

# 4b. the two plain failures through the real window: exit 10 (the real vigil.exe on a folder that is no Windows) and no vigil.exe
$noWin = Join-Path $env:TEMP 'p10-no-windows-here'
New-Item -ItemType Directory -Force -Path $noWin | Out-Null
foreach ($case in @(@{ N = 'exit10'; Exe = $Exe }, @{ N = 'noexe'; Exe = (Join-Path $env:TEMP 'p10-not-there.exe') })) {
    $png = $base + '-' + $case.N + '.png'; $o = $base + '-' + $case.N + '.out'
    $env:IANITOR_VIGIL = $case.Exe; $env:IANITOR_TEST_OFFSCREEN = '1'; $env:IANITOR_THEME = 'dark'
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', ('"' + $need.window + '"'), '-RenderPng', ('"' + $png + '"'), '-LogDir', ('"' + $logs + '"'), '-Target', ('"' + $noWin + '"'))
    $p = Start-Process -FilePath $ps -ArgumentList $a -WindowStyle Hidden -PassThru -RedirectStandardOutput $o
    if (-not $p.WaitForExit(300000)) { try { $p.Kill() } catch { } }
    $txt = $(if (Test-Path -LiteralPath $o) { [IO.File]::ReadAllText($o) } else { '' })
    foreach ($l in @($txt -split "`r?`n" | Where-Object { $_ -match '^(stage|status|error text|buttons):' })) { Out-P10 ('4b ' + $case.N + ' ' + $l) }
    if ($case.N -eq 'exit10') { Test-P10 '4b exit 10 is shown plainly (exit code 10 + Vigil''s own message)' ($txt -match 'exit code 10' -and $txt -match 'error text: \S') $txt }
    else { Test-P10 '4b a missing vigil.exe is shown plainly, Check now greyed' ($txt -match 'vigil\.exe is not here' -and $txt -match 'Check now \(greyed\)') $txt }
}
$env:IANITOR_VIGIL = $Exe
Remove-Item Env:\IANITOR_THEME -ErrorAction SilentlyContinue; Remove-Item Env:\IANITOR_TEST_OFFSCREEN -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $noWin -Recurse -Force -ErrorAction SilentlyContinue

# 5. the tile
$menu = Join-Path $Web 'ianitor-menu.ps1'
foreach ($m in @($menu, 'X:\Windows\System32\ianitor-menu.ps1')) { if (Test-Path -LiteralPath $m) { $menu = $m; break } }
if (Test-Path -LiteralPath $menu) { Test-P10 '5 the panel script knows the Vigil tile' ([IO.File]::ReadAllText($menu).Contains("'ianitor-vigil.ps1'")) $menu }
else { Out-P10 '5 SKIP the panel script was not found beside the tools; open the Windows tab and look for the Vigil tile by eye' }

Out-P10 ('p10: done, ' + $script:Fails + ' FAIL. Log ' + $log)
Out-P10 'p10: look at the pictures once (marks readable, "Ways into this PC" first, nothing cut off); the log lists them.'
