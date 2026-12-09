# test-pwsh7.ps1 - host test for "PowerShell 7" (owntools\ianitor-pwsh7.ps1; the PowerShell 7 side track, step 3,
# Erlend 7 Dec 2026: 2390B on the stick, 2393A a console only). Only made-up folders: no disk or drive is touched.
#   1. the launcher parses and is ASCII
#   2. -Find -Root: a made-up stick with \ianitorpe\pwsh7\pwsh.exe is found; a folder without it gives nothing
#   3. -RenderPng: the "not here" window is drawn to a PNG (off screen, as every test window) and the run ends
#   4. the console's environment: telemetry and update check off, no inherited 5.1 module path
# Everything happens in a new folder under the system temp folder, removed at the end. Exit 0 = all passed.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$script:ok = 0; $script:fail = 0
function Check([bool]$Pass, [string]$Name, [string]$Detail = '') {
    if ($Pass) { $script:ok++; '{0,-4} {1}' -f 'OK', $Name } else { $script:fail++; '{0,-4} {1}  {2}' -f 'FAIL', $Name, $Detail }
}
$launcher = Join-Path $repo 'owntools\ianitor-pwsh7.ps1'
$ps = (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' }))
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('ianitor-pwsh7-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
[void](New-Item -ItemType Directory -Path $tmp)
try {
    # ---- 1. parses, ASCII
    $errs = $null; [void][System.Management.Automation.Language.Parser]::ParseFile($launcher, [ref]$null, [ref]$errs)
    Check (@($errs).Count -eq 0) 'the launcher parses' (@($errs) -join '; ')
    $bytes = [System.IO.File]::ReadAllBytes($launcher)
    Check (@($bytes | Where-Object { $_ -gt 127 }).Count -eq 0) 'the launcher is ASCII'

    # ---- 2. -Find -Root
    $stick = Join-Path $tmp 'stick'; $exe = Join-Path $stick 'ianitorpe\pwsh7\pwsh.exe'
    [void](New-Item -ItemType Directory -Force -Path (Split-Path -Parent $exe)); [System.IO.File]::WriteAllText($exe, '')
    $o = (& $ps -NoProfile -ExecutionPolicy Bypass -File $launcher -Find -Root $stick 2>&1 | Out-String).Trim()
    Check ($o -eq $exe) 'a stick with \ianitorpe\pwsh7\pwsh.exe is found' $o
    $empty = Join-Path $tmp 'empty'; [void](New-Item -ItemType Directory -Path $empty)
    $o = (& $ps -NoProfile -ExecutionPolicy Bypass -File $launcher -Find -Root $empty 2>&1 | Out-String).Trim()
    Check ($o -eq '') 'a folder without it gives nothing' $o

    # ---- 3. the "not here" window, drawn off screen
    $png = Join-Path $tmp 'notfound.png'
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $o = (& $ps -NoProfile -ExecutionPolicy Bypass -File $launcher -RenderPng $png 2>&1 | Out-String).Trim()
    $ok3 = Test-Path -LiteralPath $png
    $size = ''
    if ($ok3) { Add-Type -AssemblyName System.Drawing; $img = [System.Drawing.Image]::FromFile($png); $size = '' + $img.Width + 'x' + $img.Height; $ok3 = $img.Width -ge 400 -and $img.Height -ge 200; $img.Dispose() }
    Check ($ok3 -and $sw.Elapsed.TotalSeconds -lt 60) ('the "not here" window is drawn (' + $size + ')') $o
    $t = [System.IO.File]::ReadAllText($launcher)
    Check ($t -match 'Look again' -and $t -match '\\ianitorpe\\pwsh7') 'the window says where PowerShell 7 should be and can look again'

    # ---- 3b. 2459: a pwsh.exe that is found but will not start (here a 0-byte file) gives the window with the reason
    $png2 = Join-Path $tmp 'wontstart.png'; $out2 = Join-Path $tmp 'wontstart.txt'
    $env:IANITOR_TEST_OFFSCREEN = '1'
    try {
        $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $launcher + '"'), '-Root', ('"' + $stick + '"'), '-RenderPng', ('"' + $png2 + '"'))
        $p = Start-Process -FilePath $ps -ArgumentList $a -WindowStyle Hidden -PassThru -RedirectStandardOutput $out2
        if (-not $p.WaitForExit(60000)) { try { $p.Kill() } catch { } }
    } finally { Remove-Item Env:\IANITOR_TEST_OFFSCREEN -ErrorAction SilentlyContinue }
    $o2 = $(if (Test-Path -LiteralPath $out2) { [System.IO.File]::ReadAllText($out2) } else { '' })
    Check ($o2 -match 'would not start') 'a pwsh.exe that will not start is reported with its reason' $o2
    Check (Test-Path -LiteralPath $png2) 'the window is drawn for it'
    Check ($t -match 'try \{ Start-Pwsh7 \$exe; return \}') 'the start is in a try'

    # ---- 4. the console's environment
    Check ($t -match "POWERSHELL_TELEMETRY_OPTOUT = '1'" -and $t -match "POWERSHELL_UPDATECHECK = 'Off'") 'telemetry and update check off for the console'
    Check ($t -match '\$env:PSModulePath = \$null') 'no inherited 5.1 module path for the console'
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
''
('{0} OK, {1} failed' -f $script:ok, $script:fail)
exit $script:fail
