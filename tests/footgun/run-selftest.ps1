# run-selftest.ps1 - fills the test disks' files with "old data", then lets the real Footgun window click through
# itself (-SelfTest): confirm codes, the countdown and its STOP, a real wipe, a refused firmware erase, Overwrite anyway.
$here = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'footgun'   # the repo's footgun folder
$out = Join-Path $PSScriptRoot 'out'; New-Item -ItemType Directory -Force -Path $out | Out-Null
$marker = [System.Text.Encoding]::ASCII.GetBytes('OLD DATA - must be gone after the wipe. ')
$chunk = New-Object byte[] 1MB
for ($i = 0; $i -lt $chunk.Length; $i += $marker.Length) { [Array]::Copy($marker, 0, $chunk, $i, [Math]::Min($marker.Length, $chunk.Length - $i)) }
foreach ($n in 0, 2, 3, 4, 5) {
    $fs = [System.IO.File]::Create((Join-Path $out ('fake' + $n + '.bin')))
    for ($k = 0; $k -lt 64; $k++) { $fs.Write($chunk, 0, $chunk.Length) }
    $fs.Dispose()
}
$res = Join-Path $out 'selftest.txt'; if (Test-Path $res) { Remove-Item $res -Force }
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here 'ianitor-footgun.ps1') -FakeDisks (Join-Path $PSScriptRoot 'fake-disks.json') -SelfTest $res
if (Test-Path $res) { Get-Content $res } else { 'no results written' }
