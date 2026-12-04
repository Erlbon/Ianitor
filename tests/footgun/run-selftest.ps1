# run-selftest.ps1 - fills the test disks' files with "old data", then lets the real Footgun window click through
# itself (-SelfTest), once per case:
#   flow     confirm codes, the countdown and its STOP, a real wipe, a refused firmware erase, Overwrite anyway
#   handoff  -Disk 2 as Disk General's "Wipe this disk..." opens it (1422A 1425A): chosen, the others folded, the code,
#            the countdown and STOP unchanged, "Change disk..." shows every disk with nothing chosen
#   refused  -Disk 1 (the test stick): stays refused, says why, nothing chosen or folded
#   inuse    a disk another tool is using (1426A): refused with what uses it; a tool starting during a countdown
#            stops the wipe at zero, nothing written
# Exit code 0 = every case passed.
$here = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'footgun'   # the repo's footgun folder
$out = Join-Path $PSScriptRoot 'out'; New-Item -ItemType Directory -Force -Path $out | Out-Null
# 1426A: the "in use" notes of these runs go to a folder of this test, never the real one (the window inherits it)
$env:IANITOR_INUSE_DIR = Join-Path $out 'inuse-selftest'
$env:IANITOR_TEST_PID = [string]$PID   # a live process for the notes the test writes
. (Join-Path (Split-Path -Parent $here) 'owntools\IanitorDiskShared.ps1')
$marker = [System.Text.Encoding]::ASCII.GetBytes('OLD DATA - must be gone after the wipe. ')
$chunk = New-Object byte[] 1MB
for ($i = 0; $i -lt $chunk.Length; $i += $marker.Length) { [Array]::Copy($marker, 0, $chunk, $i, [Math]::Min($marker.Length, $chunk.Length - $i)) }
$fail = 0
foreach ($case in @(@('flow', -1), @('handoff', 2), @('refused', 1), @('inuse', 2))) {
    foreach ($n in 0, 2, 3, 4, 5) {
        $fs = [System.IO.File]::Create((Join-Path $out ('fake' + $n + '.bin')))
        for ($k = 0; $k -lt 64; $k++) { $fs.Write($chunk, 0, $chunk.Length) }
        $fs.Dispose()
    }
    if (Test-Path -LiteralPath $env:IANITOR_INUSE_DIR) { Remove-Item -LiteralPath $env:IANITOR_INUSE_DIR -Recurse -Force }
    if ($case[0] -eq 'inuse') {
        [void](Set-IanitorDiskInUse -Tool 'effigi' -Doing 'copying from this disk' -Writes $false -Disk ([pscustomobject]@{ Number = 2; UniqueId = 'FAKE-2'; Serial = 'WD-WCC6Y1KPL2NE' }))
    }
    $res = Join-Path $out ('selftest-' + $case[0] + '.txt'); if (Test-Path $res) { Remove-Item $res -Force }
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $here 'ianitor-footgun.ps1'), '-FakeDisks', (Join-Path $PSScriptRoot 'fake-disks.json'), '-SelfTest', $res, '-SelfTestCase', $case[0])
    if ($case[1] -ge 0) { $a += @('-Disk', [string]$case[1], '-From', 'disk-general', '-FromPid', [string]$PID) }
    & powershell.exe @a
    '--- ' + $case[0] + ' ---'
    if (Test-Path $res) { $lines = @(Get-Content $res); $lines; if ($lines[-1] -ne 'ALL PASS') { $fail++ } } else { 'no results written'; $fail++ }
}
if (Test-Path -LiteralPath $env:IANITOR_INUSE_DIR) { Remove-Item -LiteralPath $env:IANITOR_INUSE_DIR -Recurse -Force }
if ($fail) { "$fail CASE(S) FAILED"; exit 1 } else { 'ALL CASES PASS' }
