# test-errorcatch.ps1 - host test for the error catch (Erlend 4 Dec 2026, after a raw .NET "SolidBrush" box on the
# host): no own tool window may ever show .NET's own unhandled-exception box. An error inside a window is logged and
# shown in the window's own note line (or a red bar at its foot) with "You can keep working", and the window goes on.
#   Part 1: every window script registers the catch (Register-IanitorErrorCatch, or its own add_ThreadException).
#   Part 2: a few tools run with -RenderPng and IANITOR_TEST_THROW (a timer tick that throws). Each must end within
#           60 s, write the error to ianitor-<tool>-<time>.txt beside its picture, and say "You can keep working" in
#           its note line or bar. Only made-up inputs: no disk, network or hive is touched.
# Everything happens in a new folder under the system temp folder, removed at the end. Exit 0 = all passed.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$script:ok = 0; $script:fail = 0
function Check([bool]$Pass, [string]$Name, [string]$Detail = '') {
    if ($Pass) { $script:ok++; '{0,-4} {1}' -f 'OK', $Name } else { $script:fail++; '{0,-4} {1}  {2}' -f 'FAIL', $Name, $Detail }
}

# ---------------------------------------------------------------------------------------------------------------------
# Part 1: every window script has the catch
# ---------------------------------------------------------------------------------------------------------------------
# 2469: a FIXED list. A window script that is missing from the folder fails; a new owntools\ianitor-*.ps1 that is
# not on the list fails too (add it here, or say it is not a window).
$windowFiles = @(
    'owntools\ianitor-aboutpe.ps1', 'owntools\ianitor-accountunlock.ps1', 'owntools\ianitor-apptransfer.ps1',
    'owntools\ianitor-bios.ps1', 'owntools\ianitor-bootfix.ps1', 'owntools\ianitor-changelog.ps1', 'owntools\ianitor-contact.ps1',
    'owntools\ianitor-diskman.ps1', 'owntools\ianitor-diskspace.ps1', 'owntools\ianitor-disks-hardware.ps1', 'owntools\ianitor-docs.ps1',
    'owntools\ianitor-effigi.ps1', 'owntools\ianitor-fakecheck.ps1', 'owntools\ianitor-hardware.ps1',
    'owntools\ianitor-health.ps1', 'owntools\ianitor-keyfinder.ps1', 'owntools\ianitor-logs.ps1', 'owntools\ianitor-lookpc.ps1',
    'owntools\ianitor-minidump.ps1', 'owntools\ianitor-peroxide.ps1', 'owntools\ianitor-photorec.ps1',
    'owntools\ianitor-pwsh7.ps1', 'owntools\ianitor-sensors.ps1', 'owntools\ianitor-startupdoctor.ps1',
    'owntools\ianitor-testdisk.ps1', 'owntools\ianitor-unformat.ps1', 'owntools\ianitor-vigil.ps1', 'owntools\ianitor-virusscan.ps1',
    'owntools\ianitor-wifi.ps1', 'owntools\ianitor-winrepair.ps1',
    'footgun\ianitor-footgun.ps1', 'ianitor-builder.ps1', 'pe\panel\ianitor-menu.ps1'
)
$notWindows = @('owntools\ianitor-bitlocker.ps1', 'owntools\ianitor-install.ps1')   # console tools (Write-Host/Read-Host), like samreset.ps1; no window
$onList = @($windowFiles | ForEach-Object { ($_ -replace '/', '\').ToLowerInvariant() }) + @($notWindows)
foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $repo 'owntools') -Filter 'ianitor-*.ps1')) {
    Check ($onList -contains ('owntools\' + $f.Name.ToLowerInvariant())) ('on the window list (or listed as not a window): ' + $f.Name) 'add it to $windowFiles in this test'
}
$windows = @()
foreach ($rel in $windowFiles) {
    $p = Join-Path $repo $rel
    Check (Test-Path -LiteralPath $p) ('window script exists: ' + $rel)
    if (Test-Path -LiteralPath $p) { $windows += Get-Item -LiteralPath $p }
}
Check ($windows.Count -eq $windowFiles.Count) ('all ' + $windowFiles.Count + ' window scripts found (' + $windows.Count + ')')
foreach ($w in $windows) {
    $t = [System.IO.File]::ReadAllText($w.FullName)
    Check ($t -match 'Register-IanitorErrorCatch\s+-Tool|add_ThreadException') ('catch registered: ' + $w.Name)
}
$common = [System.IO.File]::ReadAllText((Join-Path $repo 'owntools\IanitorCommon.ps1'))
Check ($common -match 'SetUnhandledExceptionMode\(\[System\.Windows\.Forms\.UnhandledExceptionMode\]::CatchException\)') 'IanitorCommon.ps1 sets the catch mode when it loads'

# ---------------------------------------------------------------------------------------------------------------------
# Part 2: a thrown error is caught, logged and shown; the run ends
# ---------------------------------------------------------------------------------------------------------------------
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('ianitor-errcatch-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
[void](New-Item -ItemType Directory -Path $tmp)
$ps = (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' }))
# Effigi's made-up disks: two small image files (never a real disk)
$efd = Join-Path $tmp 'effigi-disks'; [void](New-Item -ItemType Directory -Path $efd)
foreach ($n in @(@('old.img', 8MB), @('new.img', 16MB))) { $fs = [System.IO.File]::Create((Join-Path $efd $n[0])); $fs.SetLength($n[1]); $fs.Close() }
$efj = Join-Path $efd 'disks.json'
'[{"Number":1,"Serial":"WD-OLD123456","Model":"Old Disk WD10","Image":"old.img"},{"Number":2,"Serial":"S5NEW987654","Model":"New Disk SSD","Image":"new.img"}]' | Set-Content -LiteralPath $efj -Encoding ASCII
$cases = @(
    @{ Tool = 'effigi'; File = 'owntools\ianitor-effigi.ps1'; More = @('-FakeJson', ('"' + $efj + '"')); Shown = 'own' },
    @{ Tool = 'aboutpe'; File = 'owntools\ianitor-aboutpe.ps1'; More = @(); Shown = 'bar' },
    @{ Tool = 'changelog'; File = 'owntools\ianitor-changelog.ps1'; More = @(); Shown = 'bar' },
    @{ Tool = 'contact'; File = 'owntools\ianitor-contact.ps1'; More = @(); Shown = 'bar' },
    @{ Tool = 'docs'; File = 'owntools\ianitor-docs.ps1'; More = @(); Shown = 'bar' },
    @{ Tool = 'wifi'; File = 'owntools\ianitor-wifi.ps1'; More = @('-Mock'); Shown = 'own' },
    @{ Tool = 'vigil'; File = 'owntools\ianitor-vigil.ps1'; More = @('-Target', ('"' + $tmp + '"')); Shown = 'own' },
    @{ Tool = 'fakecheck'; File = 'owntools\ianitor-fakecheck.ps1'; More = @('-FakeDrives', ('"' + (Join-Path $repo 'tests\fakecheck\fake-drives.json') + '"')); Shown = 'own' },
    @{ Tool = 'footgun'; File = 'footgun\ianitor-footgun.ps1'; More = @('-FakeDisks', ('"' + (Join-Path $repo 'tests\footgun\fake-disks.json') + '"')); Shown = 'own' }
)
try {
    # 2468: the builder's and Windows repair's test switches turn on test mode, and in test mode the error log goes to
    # the TEMP folder, never to a plugged-in stick. A tiny made-up tool script with one switch per run.
    $tm = Join-Path $tmp 'testmode'; [void](New-Item -ItemType Directory -Path $tm)
    $tmScript = Join-Path $tm 'probe.ps1'
    $fakeStick = Join-Path $tm 'fakestick'   # stands in for the plugged-in stick: a folder in the test's own temp folder
    $tmLines = @(
        'param([switch]$TestTool, [switch]$AutoBuild, [switch]$TestFacts, [switch]$AutoRun, [switch]$RenderPng, [switch]$RenderAll)',
        ('. "' + (Join-Path $repo 'owntools\IanitorTheme.ps1') + '"'),
        ('. "' + (Join-Path $repo 'owntools\IanitorCommon.ps1') + '"'),
        ('function Find-IanitorStick { return "' + $fakeStick + '" }'),
        'Register-IanitorErrorCatch -Tool probe',
        '"offscreen=" + (Test-IanitorOffscreen)',
        '"log=" + (Get-IanitorErrorLog)'
    )
    [System.IO.File]::WriteAllLines($tmScript, $tmLines)
    $savedOff = $env:IANITOR_TEST_OFFSCREEN; Remove-Item Env:\IANITOR_TEST_OFFSCREEN -ErrorAction SilentlyContinue   # the probe decides on its own
    foreach ($sw in @('TestTool', 'AutoBuild', 'TestFacts', 'AutoRun', 'RenderAll', '')) {
        $o = Join-Path $tm ('out-' + $(if ($sw) { $sw } else { 'none' }) + '.txt')
        $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $tmScript + '"')) + $(if ($sw) { @('-' + $sw) } else { @() })
        $p = Start-Process -FilePath $ps -ArgumentList $a -WindowStyle Hidden -PassThru -RedirectStandardOutput $o
        [void]$p.WaitForExit(60000); if (-not $p.HasExited) { try { $p.Kill() } catch { } }
        $ot = $(if (Test-Path -LiteralPath $o) { [System.IO.File]::ReadAllText($o) } else { '' })
        if ($sw) {
            Check ($ot -match 'offscreen=True') ('test mode is on with -' + $sw) $ot
            Check ($ot -match 'log=' -and $ot -notmatch [regex]::Escape('log=' + $fakeStick)) ('-' + $sw + ': the error log is not written to the stick') $ot
        } else {
            Check ($ot -match 'offscreen=False') 'test mode is off with no test switch' $ot
            Check ($ot -match [regex]::Escape('log=' + $fakeStick + '\ianitorpe\logs\')) 'real use: the error log goes to the stick' $ot
        }
    }
    if ($null -ne $savedOff) { $env:IANITOR_TEST_OFFSCREEN = $savedOff }
    foreach ($c in $cases) {
        $dir = Join-Path $tmp $c.Tool; [void](New-Item -ItemType Directory -Path $dir)
        $png = Join-Path $dir ($c.Tool + '.png')
        $env:IANITOR_TEST_THROW = 'x' + $c.Tool
        try {
            $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + (Join-Path $repo $c.File) + '"'), '-RenderPng', ('"' + $png + '"')) + $c.More
            $p = Start-Process -FilePath $ps -ArgumentList $a -WindowStyle Hidden -PassThru
            $ended = $p.WaitForExit(60000); if (-not $ended) { try { $p.Kill() } catch { } }
        } finally { Remove-Item Env:\IANITOR_TEST_THROW -ErrorAction SilentlyContinue }
        $logs = @(Get-ChildItem -LiteralPath $dir -Filter ('ianitor-' + $c.Tool + '-*.txt') -ErrorAction SilentlyContinue)
        $ltxt = $(if ($logs.Count) { [System.IO.File]::ReadAllText($logs[0].FullName) } else { '' })
        $etxt = $(if (Test-Path -LiteralPath ($png + '.error.txt')) { [System.IO.File]::ReadAllText($png + '.error.txt') } else { '' })
        Check $ended ($c.Tool + ': the run ends (no box waiting for a click)') 'hung: killed after 60 s'
        Check ($ltxt -match ('test error from a timer tick: x' + $c.Tool)) ($c.Tool + ': the error is in ianitor-' + $c.Tool + '-<time>.txt') ('log: ' + $ltxt)
        Check ($ltxt -match '\.ps1: line \d+') ($c.Tool + ': the log names the script line') ''
        Check ($etxt -match 'Unexpected error: .*You can keep working\. The details are in ') ($c.Tool + ': the window says so, with "You can keep working"') $etxt
        Check ($etxt -match ('Shown=' + $c.Shown)) ($c.Tool + ': shown in ' + $(if ($c.Shown -eq 'own') { 'its own note line' } else { 'the red bar' })) $etxt
    }
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

''
'{0} passed, {1} failed' -f $script:ok, $script:fail
if ($script:fail) { exit 1 } else { exit 0 }
