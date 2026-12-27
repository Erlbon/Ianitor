<#
  run-all.ps1 - the quick host tests in one go (2466). The pre-push hook calls this, so a change that breaks one of them
  does not get pushed. Every test runs as a hidden child of the PowerShell that runs this script (the PowerShell 7 side
  track, step 2: the current host, never a fixed path) or of python; nothing puts a window on the screen, and each one's
  output goes to a log under -Work. The pre-push hook starts this with Windows PowerShell 5.1 (the stick's shell), so
  there every test runs on 5.1; started with pwsh 7, every test runs on 7 (Decem, the ReactOS fork, has only 7).
    powershell -File tests\run-all.ps1 -Work <scratch folder> [-RequireAll] [-Only <name>[,<name>]]
    pwsh -File tests\run-all.ps1 -Work <scratch folder> [...]
  The quick tests:
    builder    tests\builder\check.ps1           (parse + ASCII of the whole repo, the engine's functions, the plan runs)
    pwsh7      tests\pwsh7\test-pwsh7.ps1
    errorcatch tests\common\test-errorcatch.ps1
    picker     tests\common\test-folderpicker.ps1
    toolfixes  tests\common\test-tool-fixes.ps1    (PEroxide with no Windows, Logs text colour, PhotoRec Unknown health)
    mask       tests\common\test-mask.ps1        (the "Copy, details hidden" routine, 1851A)
    toolkinds  tests\panel\test-tool-kinds.ps1   (every menu tile has READ / CHANGE / OPENS, 1850B)
    lookpc     tests\panel\test-lookpc.ps1       (Look at this PC findings, 1856B)
    jsonmodes  tests\common\test-json-modes.ps1  (-Json of Hardware and Startup doctor, 1854A)
    evtx       tests\evtx\test-evtx.ps1          (reads .evtx without the Windows Event Log API; needs a python, else SKIP)
    batterymonitor  tests\hardware\Test-BatteryMonitor.ps1  (the Hardware tool's battery and monitor rows)
    bios       tests\bios\test-bios.ps1         (BIOS settings: what may be changed, the saved copy, the window off screen)
    buildersource tests\builder\test-source-and-signatures.ps1 (the version of a zip, ClamAV before the first build)
    bcdcopy    tests\bootfix\test-bootfix-bcdcopy.ps1 (Boot repair stops when the old boot settings are not copied)
    bfchkdsk   tests\bootfix\test-bootfix-chkdsk.ps1 (Boot repair's disk check in its window, refused outside a live system)
    tdbackup   tests\testdisk\test-testdisk-backup.ps1 (TestDisk-I: a saved sector first, never on the disk being changed)
    downloadspage tests\docs\test-downloads-page.ps1 (docs\DOWNLOADS.md matches tools-manifest.json, 1855B)
    diskspace  tests\diskspace\test-diskspace.ps1 (Disk space: its tile and menu entry, the map, the window off screen)
    libernt    tests\libernt\test-libernt.ps1    (Ianitor on LiberNT amd64: live test, chkdsk, Storage stand-in, hive
               loader, DISM, power; 2600-2607)
    peroxide   tests\peroxide\locked_file_test.py (needs the prototype engine folder in the environment variable
               IANITOR_PEROXIDE_ENGINE; without it the test says SKIP)
    peroxiderules tests\peroxide\winapp2_caches_test.py (community rules and developer caches; same engine folder)
  A test that says SKIP (no ADK, no python, no engine folder) is counted and listed; with -RequireAll (the main PC's
  hook: git config ianitor.requireAll true) a skipped test or group fails the run, as does a missing test file.
  Prints PASS / FAIL / SKIP per test and a summary; exit code = number of failures. ASCII only.
#>
param([Parameter(Mandatory)][string]$Work, [switch]$RequireAll, [string[]]$Only)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$Work = (New-Item -ItemType Directory -Force -Path $Work).FullName
$psHost = (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' }))   # the current host (Get-IanitorPsExe's rule)

function Invoke-RaChild([string]$Exe, [string]$Arguments, [string]$Log, [int]$TimeoutSec) {
    # a hidden child; stdout + stderr to $Log. -> the exit code (124 = timed out and killed)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Exe; $psi.Arguments = $Arguments
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [Diagnostics.Process]::Start($psi)
    $o = $p.StandardOutput.ReadToEndAsync(); $e = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($TimeoutSec * 1000)) {
        try { & (Join-Path $env:SystemRoot 'System32\taskkill.exe') /T /F /PID $p.Id 2>$null | Out-Null } catch { }
        try { $p.Kill() } catch { }
        [IO.File]::WriteAllText($Log, ($o.Result + $e.Result + "`r`nTIMED OUT after " + $TimeoutSec + ' s'))
        return 124
    }
    [IO.File]::WriteAllText($Log, ($o.Result + $e.Result))
    return $p.ExitCode
}

$py = Get-Command python -ErrorAction SilentlyContinue
$tests = @(
    @{ Name = 'builder'; File = 'tests\builder\check.ps1'; Kind = 'ps'; Extra = ('-Work "' + (Join-Path $Work 'builder') + '"' + $(if ($RequireAll) { ' -RequireAll' } else { '' })); Timeout = 1800 },
    @{ Name = 'pwsh7'; File = 'tests\pwsh7\test-pwsh7.ps1'; Kind = 'ps'; Extra = ''; Timeout = 600 },
    @{ Name = 'errorcatch'; File = 'tests\common\test-errorcatch.ps1'; Kind = 'ps'; Extra = ''; Timeout = 900 },
    @{ Name = 'picker'; File = 'tests\common\test-folderpicker.ps1'; Kind = 'ps'; Extra = ''; Timeout = 600 },
    @{ Name = 'toolfixes'; File = 'tests\common\test-tool-fixes.ps1'; Kind = 'ps'; Extra = ''; Timeout = 300 },
    @{ Name = 'mask'; File = 'tests\common\test-mask.ps1'; Kind = 'ps'; Extra = ''; Timeout = 120 },
    @{ Name = 'bios'; File = 'tests\bios\test-bios.ps1'; Kind = 'ps'; Extra = ''; Timeout = 120 },
    @{ Name = 'toolkinds'; File = 'tests\panel\test-tool-kinds.ps1'; Kind = 'ps'; Extra = ''; Timeout = 120 },
    @{ Name = 'lookpc'; File = 'tests\panel\test-lookpc.ps1'; Kind = 'ps'; Extra = ''; Timeout = 120 },
    @{ Name = 'buildersource'; File = 'tests\builder\test-source-and-signatures.ps1'; Kind = 'ps'; Extra = ''; Timeout = 120 },
    @{ Name = 'bcdcopy'; File = 'tests\bootfix\test-bootfix-bcdcopy.ps1'; Kind = 'ps'; Extra = ''; Timeout = 120 },
    @{ Name = 'bfchkdsk'; File = 'tests\bootfix\test-bootfix-chkdsk.ps1'; Kind = 'ps'; Extra = ''; Timeout = 300 },
    @{ Name = 'tdbackup'; File = 'tests\testdisk\test-testdisk-backup.ps1'; Kind = 'ps'; Extra = ''; Timeout = 120 },
    @{ Name = 'downloadspage'; File = 'tests\docs\test-downloads-page.ps1'; Kind = 'ps'; Extra = ''; Timeout = 120 },
    @{ Name = 'jsonmodes'; File = 'tests\common\test-json-modes.ps1'; Kind = 'ps'; Extra = ''; Timeout = 600 },
    @{ Name = 'evtx'; File = 'tests\evtx\test-evtx.ps1'; Kind = 'ps'; Extra = ''; Timeout = 300 },
    @{ Name = 'diskspace'; File = 'tests\diskspace\test-diskspace.ps1'; Kind = 'ps'; Extra = ''; Timeout = 900 },
    @{ Name = 'libernt'; File = 'tests\libernt\test-libernt.ps1'; Kind = 'ps'; Extra = ''; Timeout = 600 },
    @{ Name = 'batterymonitor'; File = 'tests\hardware\Test-BatteryMonitor.ps1'; Kind = 'ps'; Extra = ''; Timeout = 120 },
    @{ Name = 'peroxide'; File = 'tests\peroxide\locked_file_test.py'; Kind = 'py'; Extra = ''; Timeout = 300 },
    @{ Name = 'peroxiderules'; File = 'tests\peroxide\winapp2_caches_test.py'; Kind = 'py'; Extra = ''; Timeout = 300 }
)
if ($Only) { $Only = @($Only | ForEach-Object { $_ -split ',' }); $tests = @($tests | Where-Object { $Only -contains $_.Name }) }

$passed = 0; $failed = 0; $skipped = @()
$env:IANITOR_TEST_OFFSCREEN = '1'   # a test that opens a window of its own opens it off screen (CLAUDE.md)
foreach ($t in $tests) {
    $path = Join-Path $repo $t.File
    $log = Join-Path $Work ('run-all-' + $t.Name + '.log')
    if (-not (Test-Path -LiteralPath $path)) { Write-Host ('FAIL ' + $t.Name + ': ' + $t.File + ' is not there'); $failed++; continue }
    if ($t.Kind -eq 'py') {
        $eng = [string]$env:IANITOR_PEROXIDE_ENGINE
        if (-not $py -or -not $eng) { Write-Host ('SKIP ' + $t.Name + ': no python or no IANITOR_PEROXIDE_ENGINE'); $skipped += $t.Name; continue }
        $code = Invoke-RaChild $py.Source ('-I "' + $path + '" "' + $eng + '"') $log $t.Timeout
    } else {
        $code = Invoke-RaChild $psHost ('-NoProfile -ExecutionPolicy Bypass -File "' + $path + '" ' + $t.Extra) $log $t.Timeout
    }
    $out = [IO.File]::ReadAllText($log)
    if ($code -ne 0) {
        Write-Host ('FAIL ' + $t.Name + ' (exit ' + $code + '); log: ' + $log)
        foreach ($l in @($out -split "`r?`n" | Where-Object { $_ -match '^FAIL|failed|TIMED OUT' } | Select-Object -First 8)) { Write-Host ('     ' + $l) }
        $failed++
    } elseif ($out -match '(?m)^SKIP\b' -and $out -notmatch '(?m)^OK\b') {
        Write-Host ('SKIP ' + $t.Name + ': the test said SKIP'); $skipped += $t.Name
    } else {
        $sk = @($out -split "`r?`n" | Where-Object { $_ -match '^skipped groups: [1-9]' })
        if ($sk.Count) { Write-Host ('PASS ' + $t.Name + '  (' + $sk[0] + ')') } else { Write-Host ('PASS ' + $t.Name) }
        $passed++
    }
}
Write-Host ('run-all: ' + $passed + ' passed, ' + $failed + ' failed, ' + $skipped.Count + ' skipped' + $(if ($skipped.Count) { ' (' + ($skipped -join ', ') + ')' } else { '' }))
if ($RequireAll -and $skipped.Count) { Write-Host ('FAIL -RequireAll: ' + $skipped.Count + ' test(s) did not run'); $failed += $skipped.Count }
exit $failed
