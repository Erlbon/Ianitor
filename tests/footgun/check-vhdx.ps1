# check-vhdx.ps1 - after the laptop VHDX test: is the old text still anywhere inside the (dismounted) VHDX file?
# Reads the container file only; never a disk. Run it after Dismount-VHD.
param([Parameter(Mandatory)][string]$Path)   # the test VHDX file
if (-not (Test-Path -LiteralPath $Path)) { "not found: $Path"; exit 1 }
$fs = [System.IO.File]::OpenRead($Path); $buf = New-Object byte[] 4MB; $hits = 0; $pos = 0L
$needle = 'OLD DATA - must be gone'
while (($n = $fs.Read($buf, 0, $buf.Length)) -gt 0) {
    if ([System.Text.Encoding]::ASCII.GetString($buf, 0, $n).Contains($needle)) { $hits++ }
    $pos += $n
}
$fs.Dispose()
'{0}: {1:N0} MB read, old text found in {2} of the 4 MB pieces' -f $Path, ($pos / 1MB), $hits
if ($hits) { 'FAIL: old data is still in the VHDX' } else { 'PASS: no old data left' }
