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
$windows = @()
$windows += @(Get-ChildItem -LiteralPath (Join-Path $repo 'owntools') -Filter 'ianitor-*.ps1' | Where-Object {
    [System.IO.File]::ReadAllText($_.FullName) -match '(?m)^\[void\]\$(form|script:HwForm)\.ShowDialog\(\)' })
foreach ($rel in @('footgun\ianitor-footgun.ps1', 'ianitor-builder.ps1', 'pe\panel\ianitor-menu.ps1')) { $windows += Get-Item -LiteralPath (Join-Path $repo $rel) }
Check ($windows.Count -ge 20) ('found the window scripts (' + $windows.Count + ')')
foreach ($w in $windows) {
    $t = [System.IO.File]::ReadAllText($w.FullName)
    Check ($t -match 'Register-IanitorErrorCatch\s+-Tool|add_ThreadException') ('catch registered: ' + $w.Name)
    Check ($t -match 'SetUnhandledExceptionMode' -or $t -match 'IanitorCommon\.ps1') ('catch mode set: ' + $w.Name)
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
    @{ Tool = 'fakecheck'; File = 'owntools\ianitor-fakecheck.ps1'; More = @('-FakeDrives', ('"' + (Join-Path $repo 'tests\fakecheck\fake-drives.json') + '"')); Shown = 'own' },
    @{ Tool = 'footgun'; File = 'footgun\ianitor-footgun.ps1'; More = @('-FakeDisks', ('"' + (Join-Path $repo 'tests\footgun\fake-disks.json') + '"')); Shown = 'own' }
)
try {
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
