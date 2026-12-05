<#
  Make-DiskGeneralIcon.ps1 - writes owntools\ianitor-disks-hardware.ico, the logo of Disk Generalmajor (Erlend 5 Dec 2026, pick C of
  question 1658): Effigi's amber disc (same gradient and hub, whole, a little left of centre) with two gold stars in a column
  on its right rim, a dark gap ring round each star as Effigi's front disc has. Two stars = the Norwegian Generalmajor.
  Same route as Make-EffigiIcon.ps1: plain 32-bit icon images at 16, 24, 32, 48 and 64 px (no PNG inside). Dev tool, not
  shipped. ASCII only.
    powershell -NoProfile -File art\Make-DiskGeneralIcon.ps1 [-Sheet <png>] [-NoIco]
#>
param([string]$Sheet = '', [switch]$NoIco)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$repo = Split-Path -Parent $PSScriptRoot

function C([int]$R, [int]$G, [int]$B) { [System.Drawing.Color]::FromArgb(255, $R, $G, $B) }
$BackC  = C 0x17 0x1C 0x27   # slate
$FrontT = C 0xF6 0xC7 0x6A   # disc, top (light amber), the very colours of Effigi's front disc
$FrontB = C 0xE8 0xA3 0x3D   # disc, bottom (amber)
$StarT  = C 0xFF 0xE0 0x9A   # star, top

function Circle([single]$X, [single]$Y, [single]$R) { [System.Drawing.RectangleF]::new($X - $R, $Y - $R, 2 * $R, 2 * $R) }
function Grad([System.Drawing.Color]$Top, [System.Drawing.Color]$Bottom, [single]$Y0, [single]$Y1) {
    New-Object System.Drawing.Drawing2D.LinearGradientBrush ([System.Drawing.PointF]::new(0, $Y0)), ([System.Drawing.PointF]::new(0, $Y1)), $Top, $Bottom
}
function New-Pen($Col, [single]$W) { $p = New-Object System.Drawing.Pen $Col, $W; $p.StartCap = 'Round'; $p.EndCap = 'Round'; $p.LineJoin = 'Round'; $p }
function Get-StarPoints([single]$X, [single]$Y, [single]$R) {
    $pts = New-Object 'System.Collections.Generic.List[System.Drawing.PointF]'
    for ($i = 0; $i -lt 10; $i++) {
        $rr = $(if ($i % 2 -eq 0) { $R } else { $R * 0.42 }); $a = -[Math]::PI / 2 + $i * [Math]::PI / 5
        $pts.Add([System.Drawing.PointF]::new($X + $rr * [Math]::Cos($a), $Y + $rr * [Math]::Sin($a)))
    }
    return , $pts.ToArray()
}

function Draw-DiskGeneral([System.Drawing.Graphics]$G) {
    # on a 100 x 100 grid
    $dark = New-Object System.Drawing.SolidBrush $BackC
    $G.FillRectangle($dark, 0, 0, 100, 100)
    $cx = 42; $cy = 50; $r = 38
    $G.FillEllipse((Grad $FrontT $FrontB ($cy - $r) ($cy + $r)), (Circle $cx $cy $r))
    # Effigi's hub: dark ring, light ring, dark hole
    $G.FillEllipse($dark, (Circle $cx $cy 9)); $G.FillEllipse((Grad $FrontT $FrontB ($cy - 6) ($cy + 6)), (Circle $cx $cy 6)); $G.FillEllipse($dark, (Circle $cx $cy 3.3))
    # the two stars, one above the other on the right rim, a dark gap ring round each
    foreach ($sy in 29, 71) {
        $sx = 84; $sr = 12
        $G.FillPolygon($dark, (Get-StarPoints $sx $sy ($sr + 3.5))); $G.DrawPolygon((New-Pen $BackC 5), (Get-StarPoints $sx $sy ($sr + 1.5)))
        $G.FillPolygon((Grad $StarT $FrontT ($sy - $sr) ($sy + $sr)), (Get-StarPoints $sx $sy $sr))
    }
}

function New-LogoBitmap([int]$Size) {
    $big = 8 * $Size; $b = New-Object System.Drawing.Bitmap $big, $big
    $g = [System.Drawing.Graphics]::FromImage($b); $g.SmoothingMode = 'AntiAlias'; $g.PixelOffsetMode = 'HighQuality'
    $g.ScaleTransform($big / 100.0, $big / 100.0); Draw-DiskGeneral $g; $g.Dispose()
    $s = New-Object System.Drawing.Bitmap $Size, $Size; $g2 = [System.Drawing.Graphics]::FromImage($s)
    $g2.InterpolationMode = 'HighQualityBicubic'; $g2.PixelOffsetMode = 'HighQuality'
    $g2.DrawImage($b, 0, 0, $Size, $Size); $g2.Dispose(); $b.Dispose()
    return $s
}

if ($Sheet) {
    $sh = New-Object System.Drawing.Bitmap 560, 300
    $g = [System.Drawing.Graphics]::FromImage($sh); $g.Clear((C 0x1E 0x25 0x35))
    $g.DrawImage((New-LogoBitmap 256), 16, 22)
    $x = 290; foreach ($s in 64, 48, 32, 24, 16) { $g.DrawImage((New-LogoBitmap $s), $x, 22); $x += $s + 14 }
    $g.Dispose(); $sh.Save($Sheet, [System.Drawing.Imaging.ImageFormat]::Png); $sh.Dispose()
    Write-Host ('wrote ' + $Sheet)
}
if ($NoIco) { return }

function Get-IconImage([int]$Size) {
    $bmp = New-LogoBitmap $Size
    $ms = New-Object System.IO.MemoryStream; $w = New-Object System.IO.BinaryWriter($ms)
    $w.Write([int]40); $w.Write([int]$Size); $w.Write([int]($Size * 2)); $w.Write([int16]1); $w.Write([int16]32)
    $w.Write([int]0); $w.Write([int]0); $w.Write([int]0); $w.Write([int]0); $w.Write([int]0); $w.Write([int]0)
    for ($y = $Size - 1; $y -ge 0; $y--) {
        for ($x = 0; $x -lt $Size; $x++) { $c = $bmp.GetPixel($x, $y); $w.Write([byte]$c.B); $w.Write([byte]$c.G); $w.Write([byte]$c.R); $w.Write([byte]$c.A) }
    }
    $w.Write((New-Object byte[] ([int]([Math]::Ceiling($Size / 32.0) * 4) * $Size)))
    $bmp.Dispose(); $w.Flush()
    return , $ms.ToArray()
}
$sizes = @(16, 24, 32, 48, 64)
$imgs = @(foreach ($s2 in $sizes) { , (Get-IconImage $s2) })
$out = New-Object System.IO.MemoryStream; $w = New-Object System.IO.BinaryWriter($out)
$w.Write([int16]0); $w.Write([int16]1); $w.Write([int16]$sizes.Count)
$off = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $w.Write([byte]$sizes[$i]); $w.Write([byte]$sizes[$i]); $w.Write([byte]0); $w.Write([byte]0)
    $w.Write([int16]1); $w.Write([int16]32); $w.Write([int]$imgs[$i].Length); $w.Write([int]$off)
    $off += $imgs[$i].Length
}
foreach ($b in $imgs) { $w.Write($b) }
$w.Flush()
$to = Join-Path $repo 'owntools\ianitor-disks-hardware.ico'
[IO.File]::WriteAllBytes($to, $out.ToArray())
$ic = New-Object System.Drawing.Icon $to, 48, 48; $bb = $ic.ToBitmap(); $ok = ($bb.Width -eq 48); $bb.Dispose(); $ic.Dispose()
Write-Host ('wrote ' + $to + ' (' + (Get-Item $to).Length + ' bytes; reads back at 48 px: ' + $ok + ')')
