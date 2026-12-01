# profile.ps1 - where does the worker's time go? Times each building block on a test file.
$ErrorActionPreference = 'Stop'
$here = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'footgun'   # the repo's footgun folder
. (Join-Path $here 'IanitorWipe.ps1')
$f = Join-Path $PSScriptRoot 'out\profile.bin'
$fs0 = [System.IO.File]::Create($f); $fs0.SetLength(256MB); $fs0.Dispose()
function T([string]$n, [scriptblock]$Body) { $sw = [Diagnostics.Stopwatch]::StartNew(); & $Body; $sw.Stop(); '{0,-34} {1,8:N0} ms' -f $n, $sw.ElapsedMilliseconds }
T 'Initialize-FgNative' { [void](Initialize-FgNative) }
T 'New-FgStream' { $script:s = New-FgStream }
$buf = New-Object byte[] 16MB
T 'Get-FgStreamBlock x8' { for ($k = 0; $k -lt 8; $k++) { Get-FgStreamBlock -Stream $script:s -Index ([uint64]$k) -Out $buf } }
T 'New-FgFilled 1MB x20' { for ($k = 0; $k -lt 20; $k++) { [void](New-FgFilled -Length 1MB -Value 7) } }
$a = New-Object byte[] 1MB; $b = New-Object byte[] 1MB
T 'Test-FgSame 1MB x100' { for ($k = 0; $k -lt 100; $k++) { [void](Test-FgSame $a $b 1MB) } }
$h = Open-FgDevice -Path $f
$fs = New-Object System.IO.FileStream($h, [System.IO.FileAccess]::ReadWrite, 1, $false)
T 'write 16MB x16 (CreateFileW WT)' { for ($k = 0; $k -lt 16; $k++) { $fs.Write($buf, 0, $buf.Length) } }
$fs.Position = 0; $rd = New-Object byte[] 16MB
T 'read 16MB x16' { for ($k = 0; $k -lt 16; $k++) { [void]$fs.Read($rd, 0, $rd.Length) } }
$fs.Dispose(); $h.Dispose()
T 'Get-CimInstance x2' { [void](Get-CimInstance Win32_ComputerSystem); [void](Get-CimInstance Win32_BIOS) }
Remove-Item $f -Force
