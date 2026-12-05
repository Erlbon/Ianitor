<#
  Make-FootgunIcon.ps1 - writes footgun\ianitor-footgun.ico: the wiper's logo (5 Dec 2026, 1662A: the disc with a snake's head
  on top, the tool is named Viper; before that a boot inside red crosshairs), drawn by the same New-FgLogoBitmap as the
  window, at 16, 24, 32, 48 and 64 px.
  The IanitorPE panel and the Programs menu use <script name>.ico beside a tool's script as its icon (1 Dec 2026).
  Plain 32-bit icon images (no PNG inside), so every icon reader in the PE can open it. Dev tool, not shipped. ASCII only.
    powershell -File footgun\Make-FootgunIcon.ps1
#>
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$repo = Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'owntools\IanitorTheme.ps1')
# the logo function, taken from the Footgun window itself so the two can never differ
$src = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'ianitor-footgun.ps1'))
$m = [regex]::Match($src, '(?ms)^function New-FgLogoBitmap \{.*?^\}')
if (-not $m.Success) { throw 'New-FgLogoBitmap not found in ianitor-footgun.ps1' }
. ([scriptblock]::Create($m.Value))

function Get-IconImage([int]$Size) {
    # one icon image: BITMAPINFOHEADER (height doubled), BGRA rows bottom-up, then the 1-bit AND mask (all 0: alpha rules)
    $bmp = New-FgLogoBitmap $Size
    $ms = New-Object System.IO.MemoryStream; $w = New-Object System.IO.BinaryWriter($ms)
    $w.Write([int]40); $w.Write([int]$Size); $w.Write([int]($Size * 2)); $w.Write([int16]1); $w.Write([int16]32)
    $w.Write([int]0); $w.Write([int]0); $w.Write([int]0); $w.Write([int]0); $w.Write([int]0); $w.Write([int]0)
    for ($y = $Size - 1; $y -ge 0; $y--) {
        for ($x = 0; $x -lt $Size; $x++) { $c = $bmp.GetPixel($x, $y); $w.Write([byte]$c.B); $w.Write([byte]$c.G); $w.Write([byte]$c.R); $w.Write([byte]$c.A) }
    }
    $maskRow = [int]([Math]::Ceiling($Size / 32.0) * 4)
    $w.Write((New-Object byte[] ($maskRow * $Size)))
    $bmp.Dispose(); $w.Flush()
    return , $ms.ToArray()
}

$sizes = @(16, 24, 32, 48, 64)   # the panel draws 48; nothing shows it larger (256 made the file 288 KB)
$imgs = @(foreach ($s2 in $sizes) { , (Get-IconImage $s2) })
$out = New-Object System.IO.MemoryStream; $w = New-Object System.IO.BinaryWriter($out)
$w.Write([int16]0); $w.Write([int16]1); $w.Write([int16]$sizes.Count)
$off = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $d = $(if ($sizes[$i] -ge 256) { 0 } else { $sizes[$i] })
    $w.Write([byte]$d); $w.Write([byte]$d); $w.Write([byte]0); $w.Write([byte]0)
    $w.Write([int16]1); $w.Write([int16]32); $w.Write([int]$imgs[$i].Length); $w.Write([int]$off)
    $off += $imgs[$i].Length
}
foreach ($b in $imgs) { $w.Write($b) }
$w.Flush()
$to = Join-Path $PSScriptRoot 'ianitor-footgun.ico'
[IO.File]::WriteAllBytes($to, $out.ToArray())
# read it back the way the panel does, so a bad file is caught here and not in the PE
$ic = New-Object System.Drawing.Icon $to, 48, 48; $bb = $ic.ToBitmap(); $ok = ($bb.Width -eq 48); $bb.Dispose(); $ic.Dispose()
Write-Host ('wrote ' + $to + ' (' + (Get-Item $to).Length + ' bytes; reads back at 48 px: ' + $ok + ')')
