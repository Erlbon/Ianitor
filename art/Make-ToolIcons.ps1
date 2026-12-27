<#
  Make-ToolIcons.ps1 - writes one pictogram icon per own tool (305, 2 Dec 2026): owntools\<script name>.ico, which the
  IanitorPE panel shows on the tool's tile (Get-ToolIcon) and the Programs menu uses; the build copies owntools\*.ico.
  Same look as the doorway icon (art\make_icon.py): a slate rounded square, the sign in amber with light accents.
    shield Virus scan, broom PEroxide, power plug Startup doctor, chip Hardware, disk Disk Generalmajor, wrench Windows repair,
    boot arrow Boot repair, person Account unlock, key Licence transfer, cracked screen Minidump reader, list Logs,
    RAM stick Memory test, Wi-Fi waves Wi-Fi, shovel PhotoRec, the doorway with a window Install
    Windows, open padlock Unlock BitLocker.
  Each sign is drawn on a 100 x 100 grid at 4 times the size and scaled down (smooth edges at 16 px too). Plain 32-bit
  icon images at 16, 24, 32, 48 and 64 px (no PNG inside, as Make-FootgunIcon.ps1), so every icon reader in the PE can
  open them. Dev tool, not shipped. ASCII only.
    powershell -NoProfile -File art\Make-ToolIcons.ps1 [-Sheet <png>]     (-Sheet: a contact sheet to look at them)
#>
param([string]$Sheet = '')
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$repo = Split-Path -Parent $PSScriptRoot
$outDir = Join-Path $repo 'owntools'

$SlateC = [System.Drawing.Color]::FromArgb(255, 0x17, 0x1C, 0x27)
$AmberC = [System.Drawing.Color]::FromArgb(255, 0xE8, 0xA3, 0x3D)
$LightC = [System.Drawing.Color]::FromArgb(255, 0xF6, 0xC7, 0x6A)
$PaleC = [System.Drawing.Color]::FromArgb(255, 0xE6, 0xE9, 0xEF)

# the tools: script base name -> sign
$Icons = [ordered]@{
    'ianitor-virusscan'      = 'shield'
    'ianitor-peroxide'       = 'broom'
    'ianitor-startupdoctor'  = 'plug'
    'ianitor-hardware'       = 'chip'
    'ianitor-winrepair'      = 'wrench'
    'ianitor-bootfix'        = 'bootarrow'
    'ianitor-accountunlock'  = 'person'
    'ianitor-keyfinder'      = 'key'
    'ianitor-minidump'       = 'crack'
    'ianitor-logs'           = 'list'
    'ianitor-memtest'        = 'ram'
    'ianitor-wifi'           = 'wifi'
    'ianitor-apptransfer'    = 'transfer'
    'ianitor-vigil'          = 'eye'
    'ianitor-photorec'       = 'shovel'
    'ianitor-install'        = 'install'
    'ianitor-bitlocker'      = 'unlock'
    'ianitor-bios'           = 'sliders'
}

function New-Pen([System.Drawing.Color]$C, [single]$W) {
    $p = New-Object System.Drawing.Pen $C, $W
    $p.StartCap = 'Round'; $p.EndCap = 'Round'; $p.LineJoin = 'Round'
    return $p
}
function New-Brush([System.Drawing.Color]$C) { New-Object System.Drawing.SolidBrush $C }
function New-RoundRect([single]$X, [single]$Y, [single]$W, [single]$H, [single]$R) {
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = 2 * $R
    $p.AddArc($X, $Y, $d, $d, 180, 90); $p.AddArc($X + $W - $d, $Y, $d, $d, 270, 90)
    $p.AddArc($X + $W - $d, $Y + $H - $d, $d, $d, 0, 90); $p.AddArc($X, $Y + $H - $d, $d, $d, 90, 90)
    $p.CloseFigure(); return $p
}
function Pt([single]$X, [single]$Y) { [System.Drawing.PointF]::new($X, $Y) }
function New-Arch([single]$L, [single]$T, [single]$R, [single]$B) {
    # a door: a half circle on straight sides
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $p.AddArc($L, $T, $R - $L, $R - $L, 180, 180); $p.AddLine((Pt $R ($T + ($R - $L) / 2)), (Pt $R $B)); $p.AddLine((Pt $R $B), (Pt $L $B))
    $p.CloseFigure(); return $p
}

function Draw-Sign([System.Drawing.Graphics]$G, [string]$Sign) {
    # draws one sign on the 100 x 100 grid (the caller has scaled the graphics)
    $amber = New-Brush $AmberC; $slate = New-Brush $SlateC; $light = New-Brush $LightC
    switch ($Sign) {
        'shield' {
            $p = New-Object System.Drawing.Drawing2D.GraphicsPath
            $p.AddLine((Pt 50 12), (Pt 82 24))
            $p.AddLine((Pt 82 24), (Pt 82 46))
            $p.AddBezier((Pt 82 46), (Pt 82 68), (Pt 66 82), (Pt 50 90))
            $p.AddBezier((Pt 50 90), (Pt 34 82), (Pt 18 68), (Pt 18 46))
            $p.AddLine((Pt 18 46), (Pt 18 24))
            $p.CloseFigure()
            $G.FillPath($amber, $p)
            $G.DrawLines((New-Pen $SlateC 9), [System.Drawing.PointF[]]@((Pt 34 50), (Pt 46 62), (Pt 67 39)))
        }
        'broom' {
            $G.DrawLine((New-Pen $LightC 8), (Pt 78 10), (Pt 52 50))
            $p = New-Object System.Drawing.Drawing2D.GraphicsPath
            $p.AddPolygon([System.Drawing.PointF[]]@((Pt 36 50), (Pt 64 56), (Pt 66 90), (Pt 14 80)))
            $G.FillPath($amber, $p)
            $G.FillPolygon($light, [System.Drawing.PointF[]]@((Pt 38 46), (Pt 64 52), (Pt 63 60), (Pt 36 54)))
            $sp = New-Pen $SlateC 3.5
            foreach ($i in 0..3) { $G.DrawLine($sp, (Pt (34 + 7 * $i) 62), (Pt (24 + 10 * $i) 84)) }
        }
        'plug' {
            $G.FillRectangle($light, 34, 12, 8, 24); $G.FillRectangle($light, 58, 12, 8, 24)
            $G.FillPath($amber, (New-RoundRect 24 32 52 34 10))
            $G.FillRectangle($amber, 42, 64, 16, 10)
            $G.DrawBezier((New-Pen $AmberC 8), (Pt 50 72), (Pt 50 86), (Pt 30 82), (Pt 24 92))
            $G.FillEllipse($slate, 44, 43, 12, 12)
        }
        'chip' {
            $pp = New-Pen $LightC 5
            foreach ($k in @(38, 50, 62)) {
                $G.DrawLine($pp, (Pt $k 12), (Pt $k 24)); $G.DrawLine($pp, (Pt $k 76), (Pt $k 88))
                $G.DrawLine($pp, (Pt 12 $k), (Pt 24 $k)); $G.DrawLine($pp, (Pt 76 $k), (Pt 88 $k))
            }
            $G.FillPath($amber, (New-RoundRect 24 24 52 52 8))
            $G.FillPath($slate, (New-RoundRect 36 36 28 28 4))
            $G.FillEllipse($amber, 28, 28, 6, 6)
        }
        'disk' {
            $G.FillPath($amber, (New-RoundRect 14 16 72 68 10))
            $G.FillEllipse($slate, 24, 26, 46, 46)
            $G.FillEllipse($amber, 42, 44, 10, 10)
            $G.DrawLine((New-Pen $PaleC 6), (Pt 76 26), (Pt 54 56))
            $G.FillEllipse($light, 70, 20, 12, 12)
            $G.FillEllipse($slate, 74, 72, 6, 6)
        }
        'wrench' {
            $st = $G.Save()
            $G.TranslateTransform(50, 50); $G.RotateTransform(45); $G.TranslateTransform(-50, -50)
            $G.FillPath($amber, (New-RoundRect 43 40 14 52 7))
            $G.FillEllipse($amber, 30, 6, 40, 40)
            $G.FillRectangle($slate, 43, 2, 14, 24)
            $G.FillEllipse($slate, 43, 19, 14, 14)
            $G.FillEllipse($slate, 47, 80, 6, 6)
            $G.Restore($st)
        }
        'bootarrow' {
            $G.DrawArc((New-Pen $AmberC 11), 18, 20, 64, 64, -60, 290)
            $G.FillPolygon($amber, [System.Drawing.PointF[]]@((Pt 60 6), (Pt 84 22), (Pt 58 36)))
            $G.FillEllipse($light, 43, 45, 14, 14)
        }
        'key' {
            $G.DrawEllipse((New-Pen $AmberC 10), 12, 32, 34, 34)
            $G.FillRectangle($amber, 42, 44, 46, 10)
            $G.FillRectangle($amber, 70, 52, 8, 16); $G.FillRectangle($amber, 80, 52, 8, 11)
            $G.FillEllipse($light, 24, 44, 10, 10)
        }
        'crack' {
            $G.DrawPath((New-Pen $AmberC 7), (New-RoundRect 12 16 76 52 6))
            $G.FillRectangle($amber, 44, 68, 12, 10)
            $G.FillPath($amber, (New-RoundRect 30 78 40 8 4))
            $G.DrawLines((New-Pen $PaleC 4.5), [System.Drawing.PointF[]]@((Pt 58 22), (Pt 48 36), (Pt 60 44), (Pt 46 62)))
            $G.DrawLine((New-Pen $PaleC 3.5), (Pt 48 36), (Pt 34 42))
        }
        'transfer' {
            # App Transfer: the old PC's list of programs, an arrow, the new PC
            $G.FillPath($amber, (New-RoundRect 8 24 34 46 5))
            foreach ($y in @(34, 46, 58)) { $G.DrawLine((New-Pen $SlateC 5), (Pt 15 $y), (Pt 35 $y)) }
            $G.DrawLine((New-Pen $LightC 8), (Pt 46 47), (Pt 62 47))
            $G.FillPolygon($light, [System.Drawing.PointF[]]@((Pt 58 36), (Pt 70 47), (Pt 58 58)))
            $G.DrawPath((New-Pen $AmberC 7), (New-RoundRect 70 26 24 42 4))
            $G.FillRectangle($amber, 76, 72, 12, 6)
        }
        'list' {
            foreach ($y in @(22, 45, 68)) {
                $G.FillPath($amber, (New-RoundRect 16 $y 12 12 3))
                $G.DrawLine((New-Pen $LightC 8), (Pt 40 ($y + 6)), (Pt 84 ($y + 6)))
            }
        }
        'ram' {
            $G.FillPath($amber, (New-RoundRect 8 30 84 36 5))
            foreach ($i in 0..3) { $G.FillRectangle($slate, (16 + 19 * $i), 37, 13, 16) }
            foreach ($i in 0..9) { $G.FillRectangle($light, (13 + 7.8 * $i), 58, 4, 8) }
            $G.FillRectangle($slate, 46, 58, 8, 9)
        }
        'wifi' {
            $wp = New-Pen $AmberC 9
            foreach ($r in @(16, 31, 46)) { $G.DrawArc($wp, (50 - $r), (80 - $r), (2 * $r), (2 * $r), 225, 90) }
            $G.FillEllipse($light, 43, 73, 14, 14)
        }
        'sliders' {
            # BIOS settings: three sliders
            $pn = New-Pen $AmberC 7
            foreach ($r in @(@(26, 64), @(50, 34), @(74, 56))) {
                $G.DrawLine($pn, 14, $r[0], 86, $r[0])
                $G.FillEllipse($slate, ($r[1] - 14), ($r[0] - 14), 28, 28); $G.FillEllipse($light, ($r[1] - 10), ($r[0] - 10), 20, 20)
            }
            $pn.Dispose()
        }
        'eye' {
            # Vigil (2506-2515): the watchman's eye
            $ep = New-Object System.Drawing.Drawing2D.GraphicsPath
            $ep.AddBezier((Pt 8 50), (Pt 26 20), (Pt 74 20), (Pt 92 50))
            $ep.AddBezier((Pt 92 50), (Pt 74 80), (Pt 26 80), (Pt 8 50))
            $ep.CloseFigure()
            $G.FillPath($amber, $ep)
            $G.FillEllipse($slate, 32, 32, 36, 36)
            $G.FillEllipse($light, 42, 42, 16, 16)
        }
        'person' {
            # Account unlock (Erlend, 4 Dec 2026): a person, so it is not a second key beside Licence transfer
            $G.FillEllipse($amber, 32, 10, 36, 36)
            $p = New-Object System.Drawing.Drawing2D.GraphicsPath
            $p.AddArc(14, 52, 72, 64, 180, 180)
            $p.AddLine((Pt 86 84), (Pt 86 90)); $p.AddLine((Pt 86 90), (Pt 14 90)); $p.AddLine((Pt 14 90), (Pt 14 84))
            $p.CloseFigure()
            $G.FillPath($amber, $p)
            $G.FillEllipse($light, 40, 17, 10, 10)
        }
        'shovel' {
            # PhotoRec digs files back out: a shovel, with a photograph coming up off its blade
            $G.DrawLine((New-Pen $LightC 9), (Pt 86 14), (Pt 50 50))
            $G.DrawLine((New-Pen $LightC 9), (Pt 77 8), (Pt 92 23))
            $st = $G.Save()
            $G.TranslateTransform(36, 66); $G.RotateTransform(45)
            $p = New-Object System.Drawing.Drawing2D.GraphicsPath
            $p.AddLine((Pt -20 -18), (Pt 20 -18)); $p.AddLine((Pt 20 -18), (Pt 20 6))
            $p.AddBezier((Pt 20 6), (Pt 18 20), (Pt 8 28), (Pt 0 32))
            $p.AddBezier((Pt 0 32), (Pt -8 28), (Pt -18 20), (Pt -20 6))
            $p.CloseFigure()
            $G.FillPath($amber, $p)
            $G.Restore($st)
            $G.FillPath((New-Brush $PaleC), (New-RoundRect 6 10 40 34 4))
            $G.FillRectangle($slate, 11, 15, 30, 24)
            $G.FillEllipse($light, 30, 18, 7, 7)
            $G.FillPolygon($amber, [System.Drawing.PointF[]]@((Pt 11 39), (Pt 21 24), (Pt 28 33), (Pt 32 29), (Pt 41 39)))
        }
        'install' {
            # Install Windows (Erlend, 19 Dec 2026): the Ianitor doorway (art\make_icon.py) with a window of four small
            # panes in it; framed and on a sill, so it is a window and not Microsoft's mark
            $G.FillPath($amber, (New-Arch 18 4 82 96))
            $G.FillPath($slate, (New-Arch 26 12 74 96))
            $lit = New-Object System.Drawing.Drawing2D.LinearGradientBrush (Pt 0 16), (Pt 0 96), $LightC, ([System.Drawing.Color]::FromArgb(255, 0xFF, 0xF6, 0xE2))
            $G.FillPath($lit, (New-Arch 30 16 70 96))
            $G.FillRectangle($slate, 34, 36, 32, 34)
            foreach ($x in 38, 52) { foreach ($y in 40, 55) { $G.FillRectangle((New-Brush $PaleC), $x, $y, 10, 11) } }
            $G.FillRectangle($slate, 31, 70, 38, 5)
        }
        'unlock' {
            # Unlock BitLocker: a padlock with its shackle out of the body
            $sh = New-Pen $LightC 10
            $G.DrawArc($sh, 46, 8, 42, 42, 180, 180)
            $G.DrawLine($sh, (Pt 46 29), (Pt 46 52)); $G.DrawLine($sh, (Pt 88 29), (Pt 88 38))
            $G.FillPath($amber, (New-RoundRect 12 46 58 46 8))
            $G.FillEllipse($slate, 34, 57, 14, 14)
            $G.FillRectangle($slate, 38, 67, 6, 14)
        }
        default { throw "no sign '$Sign'" }
    }
}

function New-IconBitmap([string]$Sign, [int]$Size) {
    # the sign on its slate square, drawn at 4x and scaled down to $Size
    $big = 4 * $Size
    $hb = New-Object System.Drawing.Bitmap $big, $big, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($hb)
    $g.SmoothingMode = 'AntiAlias'; $g.Clear([System.Drawing.Color]::Transparent)
    $k = $big / 100.0
    $g.ScaleTransform([single]$k, [single]$k)
    $g.FillPath((New-Brush $SlateC), (New-RoundRect 0 0 100 100 18))
    # a small icon gets a bigger sign (less margin), as the doorway does at 24 px and less
    $z = if ($Size -le 24) { 1.12 } else { 1.0 }
    if ($z -ne 1.0) { $g.TranslateTransform(50, 50); $g.ScaleTransform([single]$z, [single]$z); $g.TranslateTransform(-50, -50) }
    # the sign in the middle 88 % of the square (the doorway, too, nearly fills it)
    $g.TranslateTransform(6, 6); $g.ScaleTransform(0.88, 0.88)
    Draw-Sign $g $Sign
    $g.Dispose()
    $bmp = New-Object System.Drawing.Bitmap $Size, $Size, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g2 = [System.Drawing.Graphics]::FromImage($bmp)
    $g2.InterpolationMode = 'HighQualityBicubic'; $g2.PixelOffsetMode = 'HighQuality'; $g2.Clear([System.Drawing.Color]::Transparent)
    $g2.DrawImage($hb, 0, 0, $Size, $Size)
    $g2.Dispose(); $hb.Dispose()
    return $bmp
}

function Get-IconImage([string]$Sign, [int]$Size) {
    # one icon image: BITMAPINFOHEADER (height doubled), BGRA rows bottom-up, then the 1-bit AND mask (all 0: alpha rules)
    $bmp = New-IconBitmap $Sign $Size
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

function Write-Ico([string]$Sign, [string]$To) {
    $sizes = @(16, 24, 32, 48, 64)   # the panel draws 48 (as Make-FootgunIcon.ps1)
    $imgs = @(foreach ($sz in $sizes) { , (Get-IconImage $Sign $sz) })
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
    [IO.File]::WriteAllBytes($To, $out.ToArray())
    # read it back the way the panel does, so a bad file is caught here and not in the PE
    $ic = New-Object System.Drawing.Icon $To, 48, 48; $bb = $ic.ToBitmap(); $ok = ($bb.Width -eq 48); $bb.Dispose(); $ic.Dispose()
    if (-not $ok) { throw "$To does not read back at 48 px" }
}

foreach ($name in $Icons.Keys) {
    $to = Join-Path $outDir ($name + '.ico')
    Write-Ico $Icons[$name] $to
    Write-Host ('wrote {0} ({1}, {2} bytes)' -f $to, $Icons[$name], (Get-Item $to).Length)
}

if ($Sheet) {
    # the contact sheet: every icon read back from its .ico at 48 px (as on a tile) and at 16 px, with its name,
    # on the panel's tile colour
    $cols = 4; $cw = 230; $ch = 96
    $rows = [Math]::Ceiling($Icons.Count / $cols)
    $sb = New-Object System.Drawing.Bitmap ($cols * $cw + 20), ($rows * $ch + 20)
    $sg = [System.Drawing.Graphics]::FromImage($sb)
    $sg.Clear([System.Drawing.Color]::FromArgb(255, 0x1E, 0x25, 0x35)); $sg.TextRenderingHint = 'AntiAlias'
    $font = New-Object System.Drawing.Font 'Calibri', 12
    $i = 0
    foreach ($name in $Icons.Keys) {
        $x = 10 + ($i % $cols) * $cw; $y = 10 + [Math]::Floor($i / $cols) * $ch
        $f = Join-Path $outDir ($name + '.ico')
        foreach ($pair in @(@(48, 0), @(16, 56))) {
            $ic = New-Object System.Drawing.Icon $f, $pair[0], $pair[0]; $bb = $ic.ToBitmap()
            $sg.DrawImage($bb, [single]($x + $pair[1]), [single]($y + 8), [single]$bb.Width, [single]$bb.Height); $bb.Dispose(); $ic.Dispose()
        }
        $sg.DrawString(($name -replace '^ianitor-', ''), $font, (New-Brush $PaleC), [single]($x + 80), [single]($y + 8))
        $sg.DrawString($Icons[$name], $font, (New-Brush $AmberC), [single]($x + 80), [single]($y + 30))
        $i++
    }
    $sg.Dispose(); $sb.Save($Sheet, [System.Drawing.Imaging.ImageFormat]::Png); $sb.Dispose()
    Write-Host "contact sheet: $Sheet"
}
