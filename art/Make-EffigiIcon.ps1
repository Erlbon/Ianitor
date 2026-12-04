<#
  Make-EffigiIcon.ps1 - writes owntools\ianitor-effigi.ico, Effigi's own icon (Erlend 4 Dec 2026, from his Gemini sketch):
  two discs of the SAME size, the copy behind and a little to the right (a disc, not a shadow: same radius, a dark gap
  ring, its own grooves), the front disc with its hub and a read arm. Teal to blue, as his sketch.
  The panel and the Programs menu use <script name>.ico beside a tool's script (1 Dec 2026). Plain 32-bit icon images at
  16, 24, 32, 48 and 64 px (no PNG inside, as Make-FootgunIcon.ps1). Dev tool, not shipped. ASCII only.
    powershell -NoProfile -File art\Make-EffigiIcon.ps1 [-Sheet <png>] [-NoIco]
#>
param([string]$Sheet = '', [switch]$NoIco)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$repo = Split-Path -Parent $PSScriptRoot

function C([int]$R, [int]$G, [int]$B) { [System.Drawing.Color]::FromArgb(255, $R, $G, $B) }
# Erlend's choice D (4 Dec 2026): amber front disc (house colour), teal copy (from his sketch), on the house slate
$BackC   = C 0x17 0x1C 0x27   # slate
$FrontT  = C 0xF6 0xC7 0x6A   # front disc, top (light amber)
$FrontB  = C 0xE8 0xA3 0x3D   # front disc, bottom (amber)
$RearT   = C 0x48 0xF0 0xD4   # copy, top (teal)
$RearB   = C 0x1A 0xAE 0xB8   # copy, bottom (deep teal)
function Set-EffigiColours([string]$Name) {
    # test colourings for Erlend to compare (4 Dec 2026); 'teal' is his sketch
    switch ($Name) {
        'amber' { $script:BackC = C 0x17 0x1C 0x27; $script:FrontT = C 0xF6 0xC7 0x6A; $script:FrontB = C 0xE8 0xA3 0x3D; $script:RearT = C 0xB8 0xBF 0xCC; $script:RearB = C 0x7C 0x86 0x99 }
        'mixed' { $script:BackC = C 0x17 0x1C 0x27; $script:FrontT = C 0xF6 0xC7 0x6A; $script:FrontB = C 0xE8 0xA3 0x3D; $script:RearT = C 0x22 0xCC 0xF2; $script:RearB = C 0x1E 0x78 0xEE }
        'amberteal' { $script:BackC = C 0x17 0x1C 0x27; $script:FrontT = C 0xF6 0xC7 0x6A; $script:FrontB = C 0xE8 0xA3 0x3D; $script:RearT = C 0x48 0xF0 0xD4; $script:RearB = C 0x1A 0xAE 0xB8 }
        default { }
    }
}

function Circle([single]$X, [single]$Y, [single]$R) { [System.Drawing.RectangleF]::new($X - $R, $Y - $R, 2 * $R, 2 * $R) }
function Grad([System.Drawing.Color]$Top, [System.Drawing.Color]$Bottom, [single]$Y0, [single]$Y1) {
    New-Object System.Drawing.Drawing2D.LinearGradientBrush ([System.Drawing.PointF]::new(0, $Y0)), ([System.Drawing.PointF]::new(0, $Y1)), $Top, $Bottom
}
function New-Pen($Brush, [single]$W) { $p = New-Object System.Drawing.Pen $Brush, $W; $p.StartCap = 'Round'; $p.EndCap = 'Round'; $p }

function Draw-Effigi([System.Drawing.Graphics]$G) {
    # on a 100 x 100 grid
    $dark = New-Object System.Drawing.SolidBrush $BackC
    $G.FillRectangle($dark, 0, 0, 100, 100)
    # same radius; the copy so far to the right that its hub ring shows and the spindle hole is just hidden (Erlend 4 Dec)
    $r = 27; $gap = 3; $fx = 37; $rx = 63.3; $cy = 50    # rx + hole = fx + r + gap: the hole sits just under the edge
    $hubR = 9; $hubIn = 6; $hole = 3.3
    # the copy (behind): a whole disc with its own hub; the front disc covers its spindle hole
    $rear = Grad $RearT $RearB ($cy - $r) ($cy + $r)
    $G.FillEllipse($rear, (Circle $rx $cy $r))
    $G.FillEllipse($dark, (Circle $rx $cy $hubR))
    $G.FillEllipse($rear, (Circle $rx $cy $hubIn))
    $G.FillEllipse($dark, (Circle $rx $cy $hole))
    # the gap ring, then the front disc
    $G.FillEllipse($dark, (Circle $fx $cy ($r + $gap)))
    $front = Grad $FrontT $FrontB ($cy - $r) ($cy + $r)
    $G.FillEllipse($front, (Circle $fx $cy $r))
    # hub: dark ring, light ring, dark centre
    $G.FillEllipse($dark, (Circle $fx $cy $hubR))
    $G.FillEllipse($front, (Circle $fx $cy $hubIn))
    $G.FillEllipse($dark, (Circle $fx $cy $hole))
    # the read arm: from the hub down to the left, its pivot just outside the disc
    $px = 17.5; $py = 70
    $ax = $fx - 6.8; $ay = $cy + 6.8                # starts at the hub's edge
    $G.DrawLine((New-Pen $dark 10), $ax, $ay, $px, $py)
    $G.FillEllipse($dark, (Circle $px $py 7.8))
    $G.DrawLine((New-Pen $front 4.5), ($ax - 1), ($ay + 1), $px, $py)
    $G.FillEllipse($front, (Circle $px $py 5.3))
    $G.FillEllipse($dark, (Circle $px $py 2.5))
}

function New-EffigiBitmap([int]$Size) {
    $big = 8 * $Size; $b = New-Object System.Drawing.Bitmap $big, $big
    $g = [System.Drawing.Graphics]::FromImage($b); $g.SmoothingMode = 'AntiAlias'; $g.PixelOffsetMode = 'HighQuality'
    $g.ScaleTransform($big / 100.0, $big / 100.0); Draw-Effigi $g; $g.Dispose()
    $s = New-Object System.Drawing.Bitmap $Size, $Size; $g2 = [System.Drawing.Graphics]::FromImage($s)
    $g2.InterpolationMode = 'HighQualityBicubic'; $g2.PixelOffsetMode = 'HighQuality'
    $g2.DrawImage($b, 0, 0, $Size, $Size); $g2.Dispose(); $b.Dispose()
    return $s
}

if ($Sheet) {
    $sh = New-Object System.Drawing.Bitmap 560, 300
    $g = [System.Drawing.Graphics]::FromImage($sh); $g.Clear((C 0x1E 0x25 0x35))
    $g.DrawImage((New-EffigiBitmap 256), 16, 22)
    $x = 290; foreach ($s in 64, 48, 32, 24, 16) { $g.DrawImage((New-EffigiBitmap $s), $x, 22); $x += $s + 14 }
    $g.Dispose(); $sh.Save($Sheet, [System.Drawing.Imaging.ImageFormat]::Png); $sh.Dispose()
    Write-Host ('wrote ' + $Sheet)
}
if ($NoIco) { return }

function Get-IconImage([int]$Size) {
    $bmp = New-EffigiBitmap $Size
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
$to = Join-Path $repo 'owntools\ianitor-effigi.ico'
[IO.File]::WriteAllBytes($to, $out.ToArray())
$ic = New-Object System.Drawing.Icon $to, 48, 48; $bb = $ic.ToBitmap(); $ok = ($bb.Width -eq 48); $bb.Dispose(); $ic.Dispose()
Write-Host ('wrote ' + $to + ' (' + (Get-Item $to).Length + ' bytes; reads back at 48 px: ' + $ok + ')')
