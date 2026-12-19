<#
  Make-FamilyIcons.ps1 - writes the own icons of three of Disk Generalmajor's tools (Erlend 5 Dec 2026, question 1661A and
  "the fake drive check icon from B"): Fake drive check = a USB stick with a cross (it checks USB drives only),
  TestDisk-I = Effigi's amber disc with a slice being put back (19 Dec 2026: the magnifier it had was too like Find
  files), Recover formatted disk = the disc with a recover arrow.
  Same slate square, amber and gradient as Effigi's icon (Make-EffigiIcon.ps1). Disk Generalmajor has Make-DiskGeneralIcon.ps1,
  the wiper (Viper) draws its own in footgun\ianitor-footgun.ps1 (New-FgLogoBitmap, written by footgun\Make-FootgunIcon.ps1).
  Disk space (9 Dec 2026, 2480 mockup B/D) = a small treemap: an amber block, a blue one, a lilac one and a grey one,
  the colours of its map.
  Plain 32-bit icon images at 16, 24, 32, 48 and 64 px. Dev tool, not shipped. ASCII only.
    powershell -NoProfile -File art\Make-FamilyIcons.ps1 [-Sheet <png>] [-NoIco] [-Only ianitor-diskspace.ico]
#>
param([string]$Sheet = '', [switch]$NoIco, [string[]]$Only = @())
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$repo = Split-Path -Parent $PSScriptRoot

function C([int]$R, [int]$G, [int]$B) { [System.Drawing.Color]::FromArgb(255, $R, $G, $B) }
$BackC = C 0x17 0x1C 0x27; $AmT = C 0xF6 0xC7 0x6A; $AmB = C 0xE8 0xA3 0x3D
$dark = New-Object System.Drawing.SolidBrush $BackC
function Circle([single]$X, [single]$Y, [single]$R) { [System.Drawing.RectangleF]::new($X - $R, $Y - $R, 2 * $R, 2 * $R) }
function Grad([System.Drawing.Color]$Top, [System.Drawing.Color]$Bottom, [single]$Y0, [single]$Y1) {
    New-Object System.Drawing.Drawing2D.LinearGradientBrush ([System.Drawing.PointF]::new(0, $Y0)), ([System.Drawing.PointF]::new(0, $Y1)), $Top, $Bottom
}
function New-Pen($Col, [single]$W) { $p = New-Object System.Drawing.Pen $Col, $W; $p.StartCap = 'Round'; $p.EndCap = 'Round'; $p.LineJoin = 'Round'; $p }
function Disc([System.Drawing.Graphics]$G) { $G.FillRectangle($dark, 0, 0, 100, 100); $G.FillEllipse((Grad $AmT $AmB 6 94), (Circle 50 50 42)) }
function Arrow([System.Drawing.Graphics]$G, $Col, [single]$X, [single]$Y, [single]$R) {   # a circle arrow, counter-clockwise, head at the top
    $G.DrawArc((New-Pen $Col 7), ($X - $R), ($Y - $R), 2 * $R, 2 * $R, -60, -280)
    $hx = $X + $R * [Math]::Cos(-60 * [Math]::PI / 180); $hy = $Y + $R * [Math]::Sin(-60 * [Math]::PI / 180)
    $pts = @([System.Drawing.PointF]::new($hx + 3, $hy - 15), [System.Drawing.PointF]::new($hx + 14, $hy + 6), [System.Drawing.PointF]::new($hx - 10, $hy + 9))
    $G.FillPolygon((New-Object System.Drawing.SolidBrush $Col), $pts)
}
function RRect([System.Drawing.Graphics]$G, $Brush, [single]$X, [single]$Y, [single]$W, [single]$H, [single]$R) {
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath; $d = 2 * $R
    $p.AddArc($X, $Y, $d, $d, 180, 90); $p.AddArc($X + $W - $d, $Y, $d, $d, 270, 90); $p.AddArc($X + $W - $d, $Y + $H - $d, $d, $d, 0, 90); $p.AddArc($X, $Y + $H - $d, $d, $d, 90, 90); $p.CloseFigure()
    $G.FillPath($Brush, $p)
}
function Draw-Fake([System.Drawing.Graphics]$G) {   # a USB stick, a cross on it
    $G.FillRectangle($dark, 0, 0, 100, 100)
    RRect $G (Grad $AmT $AmB 20 80) 28 34 52 34 7
    $G.FillRectangle((New-Object System.Drawing.SolidBrush (C 0xB8 0xBF 0xCC)), 12, 41, 20, 20)
    $G.DrawLine((New-Pen $BackC 6), 52, 44, 68, 60); $G.DrawLine((New-Pen $BackC 6), 68, 44, 52, 60)
}
function Draw-Test([System.Drawing.Graphics]$G) {   # the disc with a slice, the lost partition, on its way back in
    $G.FillRectangle($dark, 0, 0, 100, 100)
    $G.FillPie((Grad $AmT $AmB 12 96), 6, 14, 80, 80, 0, 290)
    $G.FillPie((New-Object System.Drawing.SolidBrush (C 0xE6 0xE9 0xEF)), 14, 6, 80, 80, 290, 70)
    $G.FillEllipse($dark, (Circle 46 54 9))
}
function Draw-Recover([System.Drawing.Graphics]$G) { Disc $G; Arrow $G $BackC 50 52 20 }
function Draw-Space([System.Drawing.Graphics]$G) {   # the Disk space map: one big amber block, blue, lilac and grey beside it
    $G.FillRectangle($dark, 0, 0, 100, 100)
    RRect $G (Grad $AmT $AmB 8 92) 8 8 50 84 7
    RRect $G (New-Object System.Drawing.SolidBrush (C 0x9F 0xB7 0xE0)) 62 8 30 46 7
    RRect $G (New-Object System.Drawing.SolidBrush (C 0xB9 0xA7 0xD6)) 62 58 30 21 6
    RRect $G (New-Object System.Drawing.SolidBrush (C 0xA5 0xAC 0xBA)) 62 83 30 9 4
}

function New-Bitmap([scriptblock]$Fn, [int]$Size) {
    $big = 8 * $Size; $b = New-Object System.Drawing.Bitmap $big, $big
    $g = [System.Drawing.Graphics]::FromImage($b); $g.SmoothingMode = 'AntiAlias'; $g.PixelOffsetMode = 'HighQuality'
    $g.ScaleTransform($big / 100.0, $big / 100.0); & $Fn $g; $g.Dispose()
    $s = New-Object System.Drawing.Bitmap $Size, $Size; $g2 = [System.Drawing.Graphics]::FromImage($s)
    $g2.InterpolationMode = 'HighQualityBicubic'; $g2.PixelOffsetMode = 'HighQuality'
    $g2.DrawImage($b, 0, 0, $Size, $Size); $g2.Dispose(); $b.Dispose()
    return $s
}
$icons = [ordered]@{ 'ianitor-fakecheck.ico' = ${function:Draw-Fake}; 'ianitor-testdisk.ico' = ${function:Draw-Test}; 'ianitor-unformat.ico' = ${function:Draw-Recover}
                     'ianitor-diskspace.ico' = ${function:Draw-Space} }
if ($Only.Count) { foreach ($k in @($icons.Keys)) { if ($Only -notcontains $k) { $icons.Remove($k) } } }

if ($Sheet) {
    $sh = New-Object System.Drawing.Bitmap 560, 150
    $g = [System.Drawing.Graphics]::FromImage($sh); $g.Clear((C 0x1E 0x25 0x35)); $x = 16
    foreach ($k in $icons.Keys) { $g.DrawImage((New-Bitmap $icons[$k] 96), $x, 10); $g.DrawImage((New-Bitmap $icons[$k] 16), $x + 100, 10); $x += 180 }
    $g.Dispose(); $sh.Save($Sheet, [System.Drawing.Imaging.ImageFormat]::Png); $sh.Dispose()
    Write-Host ('wrote ' + $Sheet)
}
if ($NoIco) { return }

function Get-IconImage([scriptblock]$Fn, [int]$Size) {
    $bmp = New-Bitmap $Fn $Size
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
foreach ($name in $icons.Keys) {
    $fn = $icons[$name]
    $imgs = @(foreach ($s2 in $sizes) { , (Get-IconImage $fn $s2) })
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
    $to = Join-Path $repo ('owntools\' + $name)
    [IO.File]::WriteAllBytes($to, $out.ToArray())
    $ic = New-Object System.Drawing.Icon $to, 48, 48; $bb = $ic.ToBitmap(); $ok = ($bb.Width -eq 48); $bb.Dispose(); $ic.Dispose()
    Write-Host ('wrote ' + $to + ' (' + (Get-Item $to).Length + ' bytes; reads back at 48 px: ' + $ok + ')')
}
