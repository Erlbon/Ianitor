<#
  ianitor-diskspace.ps1 - the Ianitor "Disk space" GUI: what fills a disk, as a map of named blocks (Erlend 9 Dec 2026:
  2480 "mockup b/d is supreme", 2483A the tile after Disk Generalmajor, 2484B Disk Generalmajor's "Disk content" button,
  2486A gdu as the engine). No sunburst anywhere ("downright nasty").

  Mockup B, as drawn on the decision page: a bar with Up, Open in Dossier, Save list and Open in WinDirStat and the path
  ('C: (460 GB, 31 GB free) > Users'); the map (a squarified treemap: every folder a block as big as what it holds, its
  name and size on it, the biggest folders' own folders drawn inside; click a block to go into it); beside it the
  biggest folders and the kinds of file; at the foot "Reads only". Nothing here deletes, moves or writes on the disk.

  gdu (MIT, Go) reads the disk and writes its JSON to the PE's temp folder; IanitorDiskSpace.ps1 reads that into a lean
  tree (small files lumped per folder). WinDirStat (GPL) stays one button away, also when gdu is missing or fails.

  Usage:
    ianitor-diskspace.ps1                       # every lettered drive (not the PE's X:), one block each
    ianitor-diskspace.ps1 -Drive C: [-Drive D:] # these drives (Disk Generalmajor's Disk content passes them)
    ianitor-diskspace.ps1 -Probe [-Drive C:]    # no UI: the biggest folders and the kinds of file, as text
    TEST ONLY: -FromJson <gdu.json>[,<gdu2.json>] (read these instead of running gdu) -Open <path> (go into it)
               -RenderPng <f> (draw the GUI to a PNG, print what it shows, exit) -SaveList <f> (write the list there)

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1, IanitorCommon.ps1, IanitorDiskShared.ps1 and
  IanitorDiskSpace.ps1. ASCII only.
#>
[CmdletBinding()]
param(
    [string[]]$Drive = @(),
    [switch]$Probe,
    [string]$FromJson = '',
    [string]$Open = '',
    [string]$RenderPng = '',
    [string]$SaveList = ''
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\IanitorTheme.ps1"
. "$PSScriptRoot\IanitorCommon.ps1"
. "$PSScriptRoot\IanitorDiskShared.ps1"
. "$PSScriptRoot\IanitorDiskSpace.ps1"

# Disk Generalmajor passes 'C:\ D:\' as one argument when it starts us with Start-Process; split it again
$Drive = @($Drive | ForEach-Object { ([string]$_) -split '[\s,;]+' } | Where-Object { $_ })
$script:DsJsons = @($FromJson -split ',' | Where-Object { $_ } | ForEach-Object { [System.IO.Path]::GetFullPath($_) })
$script:DsTest = [bool]$script:DsJsons.Count

# ---- the tree's top: one drive, or "This PC" with the drives in it ----
$script:DsTop = New-DspNode 'This PC' $true $null
$script:DsTop.Virtual = $true
$script:DsCur = $script:DsTop
$script:DsMeta = @{}       # drive root name -> gdu's meta (Erlbon/gdu: the file types of the whole drive)
$script:DsDone = $false
$script:DsSecs = 0.0       # how long gdu and the reading took
$script:DsEngine = 'gdu'
$script:DsNote = ''        # a line about what went wrong (gdu missing, a drive it could not read)

function Get-DsHome {
    # where Up stops: the one drive, or This PC when there are several
    if ($script:DsTop.K.Count -eq 1) { return $script:DsTop.K[0] }
    return $script:DsTop
}

function Find-DsNode([string]$Path) {
    # the node of a path ('C:\Users\anna\Videos'), $null when it was not kept
    if (-not $Path) { return $null }
    $p = $Path.TrimEnd('\')
    $parts = @($p -split '\\' | Where-Object { $_ })
    if (-not $parts.Count) { return $null }
    $n = $null
    foreach ($d in $script:DsTop.K) { if ((Get-DspShowName $d) -ieq $parts[0].Substring(0, [Math]::Min(2, $parts[0].Length))) { $n = $d } }
    if (-not $n) { return $null }
    foreach ($part in @($parts | Select-Object -Skip 1)) {
        $next = $null
        foreach ($k in $n.K) { if ($k.D -and [string]$k.N -ieq $part) { $next = $k; break } }
        if (-not $next) { return $n }
        $n = $next
    }
    return $n
}

function Get-DsDriveOf($Node) {
    # the drive a node is on (its top node below This PC)
    $n = $Node
    while ($n -and $n.P -and -not $n.P.Virtual) { $n = $n.P }
    return $n
}

if ($Probe) {
    # no UI: read (or scan) and print
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    if ($script:DsTest) {
        foreach ($j in $script:DsJsons) { [void](Read-DspJson -Path $j -Parent $script:DsTop) }
    } else {
        $exe = Get-DspGduExe
        if (-not $exe) { 'gdu is not on this stick.'; return }
        $lean = Test-DspGduLean $exe
        $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('ianitor-diskspace-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Force -Path $tmp | Out-Null
        try {
            foreach ($r in (Get-DspRoots $Drive)) {
                $out = Join-Path $tmp ($r.Substring(0, 1) + '.json')
                $p = Start-DspGdu -Exe $exe -Root $r -Out $out -Lean $lean
                $p.WaitForExit()
                if (Test-Path -LiteralPath $out) { [void](Read-DspJson -Path $out -Parent $script:DsTop -Name $r) } else { ('gdu could not read ' + $r) }
            }
        } finally { try { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction Stop } catch { } }
    }
    $sw.Stop()
    $h = Get-DsHome
    $n = $(if ($Open) { Find-DsNode $Open } else { $null }); if (-not $n) { $n = $h }
    ('Disk space: ' + $(if ($n.Virtual) { $n.N } else { Get-DspPath $n }) + ', ' + (Format-IanitorDiskSize $n.S) + ', read in ' + $sw.Elapsed.TotalSeconds.ToString('0.0', [Globalization.CultureInfo]::InvariantCulture) + ' s')
    'Biggest:'
    foreach ($b in (Get-DspBiggest $n 12)) { ('  ' + (Format-IanitorDiskSize $b.Size).PadLeft(10) + '  ' + $b.Text) }
    'File types:'
    foreach ($t in (Get-DspTypes $n $script:DsMeta[[string](Get-DsDriveOf $n).N])) { ('  ' + (Format-IanitorDiskSize $t.Size).PadLeft(10) + '  ' + $t.Text) }
    return
}

# ---- the GUI ----
$form = New-IanitorForm -Title 'Ianitor - Disk space' -Width 1040 -Height 660
$form.MinimumSize = New-Object System.Drawing.Size(720, 480)
$form.KeyPreview = $true
$tips = New-Object System.Windows.Forms.ToolTip
$tips.InitialDelay = 300; $tips.ReshowDelay = 100; $tips.AutoPopDelay = 15000

function New-DsIcon([string]$Kind) {
    # 16 px icons, drawn (an icon on every button: they help technicians with weak English)
    $bmp = New-Object System.Drawing.Bitmap(16, 16)
    $g = [System.Drawing.Graphics]::FromImage($bmp); $g.SmoothingMode = 'AntiAlias'
    $pen = New-Object System.Drawing.Pen($IanitorTheme.Amber, 1.6)
    $br = New-Object System.Drawing.SolidBrush($IanitorTheme.Amber)
    switch ($Kind) {
        'up' { $g.DrawLine($pen, 8, 14, 8, 3); $g.DrawLine($pen, 3.5, 7.5, 8, 2.5); $g.DrawLine($pen, 12.5, 7.5, 8, 2.5) }
        'folder' { $g.DrawRectangle($pen, 1.5, 4.5, 13, 9); $g.DrawLine($pen, 1.5, 4.5, 3.5, 2.5); $g.DrawLine($pen, 3.5, 2.5, 7, 2.5); $g.DrawLine($pen, 7, 2.5, 8.5, 4.5) }
        'save' { $g.DrawRectangle($pen, 1.5, 1.5, 13, 13); $g.DrawRectangle($pen, 4.5, 1.5, 7, 4); $g.FillRectangle($br, 4, 9, 8, 4) }
        'map' { $g.DrawRectangle($pen, 1.5, 1.5, 13, 13); $g.DrawLine($pen, 8.5, 1.5, 8.5, 14.5); $g.DrawLine($pen, 8.5, 7.5, 14.5, 7.5); $g.DrawLine($pen, 11.5, 7.5, 11.5, 14.5) }
        'scan' { $g.DrawArc($pen, 2.5, 2.5, 11, 11, 30, 300); $g.FillPolygon($br, [System.Drawing.PointF[]]@((New-Object System.Drawing.PointF(13, 1.5)), (New-Object System.Drawing.PointF(14.5, 6.5)), (New-Object System.Drawing.PointF(9.5, 5.5)))) }
    }
    $pen.Dispose(); $br.Dispose(); $g.Dispose()
    return $bmp
}

function New-DsBarButton([string]$Text, [string]$Icon, [string]$Tip) {
    $b = New-IanitorButton -Text $Text -Width 10 -Height 30
    $b.AutoSize = $true; $b.AutoSizeMode = 'GrowAndShrink'
    $b.Image = (New-DsIcon $Icon); $b.ImageAlign = 'MiddleLeft'; $b.TextImageRelation = 'ImageBeforeText'
    $b.Padding = New-Object System.Windows.Forms.Padding(6, 0, 6, 0)
    $b.Margin = New-Object System.Windows.Forms.Padding(0, 0, 6, 0)
    $tips.SetToolTip($b, $Tip)
    return $b
}

# the bar: the four buttons of mockup B, then the path
$bar = New-Object System.Windows.Forms.FlowLayoutPanel
$bar.Dock = 'Top'; $bar.Height = 46; $bar.BackColor = $IanitorTheme.SlateDark; $bar.WrapContents = $false
$bar.Padding = New-Object System.Windows.Forms.Padding(8, 8, 8, 0)
$script:DsUp = New-DsBarButton 'Up' 'up' 'Back to the folder above (Backspace)'
$script:DsDossier = New-DsBarButton 'Open in Dossier' 'folder' 'Open this folder in Dossier, the file manager'
$script:DsSave = New-DsBarButton 'Save list' 'save' 'Save the biggest folders and files under this folder as a text file (Ctrl+S)'
$script:DsWds = New-DsBarButton 'Open in WinDirStat' 'map' 'Open this folder in WinDirStat (it can delete files; it asks first)'
foreach ($b in @($script:DsUp, $script:DsDossier, $script:DsSave, $script:DsWds)) { $bar.Controls.Add($b) }
$script:DsCrumb = New-Object System.Windows.Forms.FlowLayoutPanel
$script:DsCrumb.AutoSize = $true; $script:DsCrumb.WrapContents = $false; $script:DsCrumb.BackColor = [System.Drawing.Color]::Transparent
$script:DsCrumb.Margin = New-Object System.Windows.Forms.Padding(8, 6, 0, 0)
$bar.Controls.Add($script:DsCrumb)

# the foot: "Reads only"
$foot = New-Object System.Windows.Forms.Panel
$foot.Dock = 'Bottom'; $foot.Height = 28; $foot.BackColor = $IanitorTheme.Slate
$foot.Add_Paint({ param($s, $e) $pen = New-Object System.Drawing.Pen($IanitorTheme.Line, 1); $e.Graphics.DrawLine($pen, 0, 0, $s.Width, 0); $pen.Dispose() })
$script:DsFoot = New-IanitorLabel -Text '' -Dim
$script:DsFoot.Location = New-Object System.Drawing.Point(10, 6); $script:DsFoot.Font = New-Object System.Drawing.Font('Calibri', 10)
$foot.Controls.Add($script:DsFoot)

# the body: the map, the lists
$body = New-Object System.Windows.Forms.TableLayoutPanel
$body.Dock = 'Fill'; $body.ColumnCount = 2; $body.RowCount = 1; $body.BackColor = $IanitorTheme.Slate
$body.Padding = New-Object System.Windows.Forms.Padding(8)
[void]$body.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 70)))
[void]$body.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 30)))
[void]$body.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Percent', 100)))

function Set-DsDoubleBuffered($Control) {
    $pi = [System.Windows.Forms.Control].GetProperty('DoubleBuffered', [System.Reflection.BindingFlags]'NonPublic, Instance')
    $pi.SetValue($Control, $true, $null)
}
$script:DsMap = New-Object System.Windows.Forms.Panel
$script:DsMap.Dock = 'Fill'; $script:DsMap.BackColor = $IanitorTheme.Slate; $script:DsMap.Margin = New-Object System.Windows.Forms.Padding(0, 0, 8, 0)
Set-DsDoubleBuffered $script:DsMap
$script:DsList = New-Object System.Windows.Forms.Panel
$script:DsList.Dock = 'Fill'; $script:DsList.BackColor = $IanitorTheme.Slate; $script:DsList.Margin = New-Object System.Windows.Forms.Padding(0)
Set-DsDoubleBuffered $script:DsList
$body.Controls.Add($script:DsMap, 0, 0); $body.Controls.Add($script:DsList, 1, 0)

$form.Controls.Add($body); $form.Controls.Add($foot); $form.Controls.Add($bar)
$body.BringToFront()

# ---- the map ----
# the colours of mockup B: amber, blue, lilac, then more of the same lightness; small files grey; text slate-dark
$script:DsPal = @('#E8A33D', '#9FB7E0', '#B9A7D6', '#8FC79A', '#E0A3A3', '#D6C27A', '#7FC4C4', '#C9A3C9') | ForEach-Object { [System.Drawing.ColorTranslator]::FromHtml($_) }
$script:DsGrey = [System.Drawing.ColorTranslator]::FromHtml('#A5ACBA')
$script:DsInk = [System.Drawing.ColorTranslator]::FromHtml('#12171F')
$script:DsHits = New-Object System.Collections.Generic.List[object]
$script:DsBold = New-Object System.Drawing.Font('Calibri', 10, [System.Drawing.FontStyle]::Bold)
$script:DsSmall = New-Object System.Drawing.Font('Calibri', 9)
$script:DsMsg = ''   # while gdu reads: the line drawn on the map

function Get-DsTint([System.Drawing.Color]$C, [double]$F) {
    # the colour mixed with white ($F of white): the inner blocks
    return [System.Drawing.Color]::FromArgb([int]($C.R + (255 - $C.R) * $F), [int]($C.G + (255 - $C.G) * $F), [int]($C.B + (255 - $C.B) * $F))
}

function Get-DsColor($Item, [int]$I) {
    if ($Item.IsLump) { return $script:DsGrey }
    return $script:DsPal[$I % $script:DsPal.Count]
}

function Show-DsBlock($G, [System.Drawing.RectangleF]$R, $Item, [System.Drawing.Color]$Fill, [System.Drawing.Color]$Edge, [int]$Depth) {
    # one block: rounded 4 px, a 2 px edge, the name in bold and the size under it (on one line when it is low)
    if ($R.Width -lt 2 -or $R.Height -lt 2) { return }
    $path = New-IanitorRoundPath $R.X $R.Y $R.Width $R.Height 4
    $br = New-Object System.Drawing.SolidBrush($Fill); $G.FillPath($br, $path); $br.Dispose()
    $pen = New-Object System.Drawing.Pen($Edge, 2); $G.DrawPath($pen, $path); $pen.Dispose(); $path.Dispose()
    $script:DsHits.Add(@{ R = $R; Node = $Item; Depth = $Depth })
    if ($R.Width -lt 34 -or $R.Height -lt 16) { return }
    $name = Get-DspShowName $Item; $size = Format-IanitorDiskSize ([double]$Item.S)
    $tr = New-Object System.Drawing.Rectangle(([int]$R.X + 6), ([int]$R.Y + 3), ([int]$R.Width - 10), ([int]$R.Height - 5))
    $fl = [System.Windows.Forms.TextFormatFlags]'Left, Top, EndEllipsis, NoPrefix, SingleLine'
    if ($R.Height -ge 38) {
        [System.Windows.Forms.TextRenderer]::DrawText($G, $name, $script:DsBold, $tr, $script:DsInk, $fl)
        $tr2 = New-Object System.Drawing.Rectangle($tr.X, ($tr.Y + 16), $tr.Width, [Math]::Max(1, $tr.Height - 16))
        [System.Windows.Forms.TextRenderer]::DrawText($G, $size, $script:DsSmall, $tr2, $script:DsInk, $fl)
    } else {
        [System.Windows.Forms.TextRenderer]::DrawText($G, ($name + '  ' + $size), $script:DsBold, $tr, $script:DsInk, $fl)
    }
}

function Show-DsMap($G, [System.Drawing.Rectangle]$Area) {
    $script:DsHits.Clear()
    $G.SmoothingMode = 'AntiAlias'
    $G.Clear($IanitorTheme.Slate)
    if (-not $script:DsDone) {
        $fl = [System.Windows.Forms.TextFormatFlags]'HorizontalCenter, VerticalCenter, WordBreak, NoPrefix'
        [System.Windows.Forms.TextRenderer]::DrawText($G, $script:DsMsg, $IanitorTheme.UiFont, $Area, $IanitorTheme.TextDim, $fl)
        return
    }
    $items = Get-DspItems $script:DsCur
    if (-not $items.Count) {
        $fl = [System.Windows.Forms.TextFormatFlags]'HorizontalCenter, VerticalCenter, WordBreak, NoPrefix'
        $t = $(if ($script:DsNote) { $script:DsNote } else { 'Nothing was read here.' })
        [System.Windows.Forms.TextRenderer]::DrawText($G, $t, $IanitorTheme.UiFont, $Area, $IanitorTheme.TextDim, $fl)
        return
    }
    $sizes = [double[]]@($items | ForEach-Object { [double]$_.S })
    $rects = Get-DspLayout -Sizes $sizes -X $Area.X -Y $Area.Y -W $Area.Width -H $Area.Height
    for ($i = 0; $i -lt $items.Count; $i++) {
        $it = $items[$i]; $r = $rects[$i]; $c = Get-DsColor $it $i
        Show-DsBlock $G $r $it $c $IanitorTheme.Slate 0
        # the biggest folders' own folders inside them (mockup B: Ola holds Videos, AppData, Pictures, Downloads)
        if ($it.D -and $it.K.Count -and $r.Width -ge 90 -and $r.Height -ge 70) {
            $kids = Get-DspItems $it
            $ix = $r.X + 6; $iy = $r.Y + 38; $iw = $r.Width - 12; $ih = $r.Height - 44
            if ($iw -gt 20 -and $ih -gt 20) {
                $kr = Get-DspLayout -Sizes ([double[]]@($kids | ForEach-Object { [double]$_.S })) -X $ix -Y $iy -W $iw -H $ih
                $tint = $(if ($it.IsLump) { $c } else { Get-DsTint $c 0.4 })
                for ($j = 0; $j -lt $kids.Count; $j++) {
                    $kc = $(if ($kids[$j].IsLump) { Get-DsTint $script:DsGrey 0.3 } else { $tint })
                    Show-DsBlock $G $kr[$j] $kids[$j] $kc $c 1
                }
            }
        }
    }
}

$script:DsMap.Add_Paint({ param($s, $e) Show-DsMap $e.Graphics $s.ClientRectangle })
$script:DsMap.Add_Resize({ param($s, $e) $s.Invalidate() })

function Get-DsHit([int]$X, [int]$Y) {
    # the block under the mouse: an inner one before the block it sits in
    $best = $null
    foreach ($h in $script:DsHits) { if ($h.R.Contains([single]$X, [single]$Y)) { if (-not $best -or $h.Depth -gt $best.Depth) { $best = $h } } }
    return $best
}

function Get-DsTipText($Node) {
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $sz = Format-IanitorDiskSize ([double]$Node.S)
    if ($Node.IsLump) { return ($sz + ' in ' + ([double]$Node.C).ToString('N0', $inv) + ' small files and folders in ' + (Get-DspPath $Node.P) + '.') }
    $p = Get-DspPath $Node
    if (-not $Node.D) { return ($p + "`r`n" + $sz + ', a file.') }
    return ($p + "`r`n" + $sz + ', ' + ([double]$Node.C).ToString('N0', $inv) + ' files. Click to go into it.')
}

$script:DsTipNow = $null
$script:DsMap.Add_MouseMove({
    param($s, $e)
    $h = Get-DsHit $e.X $e.Y
    $n = $(if ($h) { $h.Node } else { $null })
    $s.Cursor = $(if ($n -and $n.D) { [System.Windows.Forms.Cursors]::Hand } else { [System.Windows.Forms.Cursors]::Default })
    if (-not [object]::ReferenceEquals($n, $script:DsTipNow)) {
        $script:DsTipNow = $n
        $tips.SetToolTip($s, $(if ($n) { Get-DsTipText $n } else { '' }))
    }
})
$script:DsMap.Add_MouseClick({
    param($s, $e)
    if ($e.Button -ne 'Left') { return }
    $h = Get-DsHit $e.X $e.Y
    if ($h -and $h.Node.D) { Set-DsFolder $h.Node }
})

# ---- the lists beside the map ----
$script:DsRows = New-Object System.Collections.Generic.List[object]

function Show-DsLists($G, [System.Drawing.Rectangle]$Area) {
    $script:DsRows.Clear()
    $G.Clear($IanitorTheme.Slate)
    if (-not $script:DsDone) { return }
    $y = 2; $w = $Area.Width; $rowH = 22
    $fl = [System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, EndEllipsis, NoPrefix, SingleLine'
    $fr = [System.Windows.Forms.TextFormatFlags]'Right, VerticalCenter, NoPrefix, SingleLine'
    $pen = New-Object System.Drawing.Pen($IanitorTheme.Line, 1)
    $head = {
        param([string]$Left)
        $r = New-Object System.Drawing.Rectangle(0, $y, $w, $rowH)
        [System.Windows.Forms.TextRenderer]::DrawText($G, $Left, $IanitorTheme.UiFont, $r, $IanitorTheme.TextDim, $fl)
        [System.Windows.Forms.TextRenderer]::DrawText($G, 'size', $IanitorTheme.UiFont, $r, $IanitorTheme.TextDim, $fr)
        $G.DrawLine($pen, 0, $y + $rowH - 1, $w, $y + $rowH - 1)
    }
    $name = $(if ($script:DsCur.Virtual) { 'This PC' } else { Get-DspShowName $script:DsCur })
    & $head ('Biggest in ' + $name); $y += $rowH
    foreach ($b in (Get-DspBiggest $script:DsCur 8)) {
        $r = New-Object System.Drawing.Rectangle(0, $y, $w, $rowH)
        $ink = $(if ($b.Node.D) { $IanitorTheme.Text } else { $IanitorTheme.TextDim })
        [System.Windows.Forms.TextRenderer]::DrawText($G, $b.Text, $IanitorTheme.UiFont, (New-Object System.Drawing.Rectangle(0, $y, ($w - 76), $rowH)), $ink, $fl)
        [System.Windows.Forms.TextRenderer]::DrawText($G, (Format-IanitorDiskSize $b.Size), $IanitorTheme.UiFont, $r, $ink, $fr)
        $G.DrawLine($pen, 0, $y + $rowH - 1, $w, $y + $rowH - 1)
        $script:DsRows.Add(@{ R = $r; Node = $b.Node })
        $y += $rowH
    }
    $y += 8
    & $head 'File types'; $y += $rowH
    $drv = Get-DsDriveOf $script:DsCur
    $meta = $(if ($drv) { $script:DsMeta[[string]$drv.N] } else { $null })
    foreach ($t in (Get-DspTypes $script:DsCur $meta 6)) {
        $r = New-Object System.Drawing.Rectangle(0, $y, $w, $rowH)
        [System.Windows.Forms.TextRenderer]::DrawText($G, $t.Text, $IanitorTheme.UiFont, (New-Object System.Drawing.Rectangle(0, $y, ($w - 76), $rowH)), $IanitorTheme.Text, $fl)
        [System.Windows.Forms.TextRenderer]::DrawText($G, (Format-IanitorDiskSize $t.Size), $IanitorTheme.UiFont, $r, $IanitorTheme.Text, $fr)
        $G.DrawLine($pen, 0, $y + $rowH - 1, $w, $y + $rowH - 1)
        $y += $rowH
    }
    $pen.Dispose()
}
$script:DsList.Add_Paint({ param($s, $e) Show-DsLists $e.Graphics $s.ClientRectangle })
$script:DsList.Add_Resize({ param($s, $e) $s.Invalidate() })
$script:DsList.Add_MouseMove({
    param($s, $e)
    $on = $null; foreach ($r in $script:DsRows) { if ($r.R.Contains($e.X, $e.Y)) { $on = $r } }
    $s.Cursor = $(if ($on -and $on.Node.D) { [System.Windows.Forms.Cursors]::Hand } else { [System.Windows.Forms.Cursors]::Default })
})
$script:DsList.Add_MouseClick({
    param($s, $e)
    foreach ($r in $script:DsRows) { if ($r.R.Contains($e.X, $e.Y) -and $r.Node.D) { Set-DsFolder $r.Node; return } }
})

# ---- the path and the buttons ----
function Get-DsCrumbText($Node) {
    # a drive: 'C: (460 GB, 31 GB free)' from the drive itself; a test file: its size as read
    if ($Node.Virtual) { return 'This PC' }
    if ($Node.P -and -not $Node.P.Virtual) { return (Get-DspShowName $Node) }
    if ($script:DsTest) { return ((Get-DspShowName $Node) + ' (' + (Format-IanitorDiskSize ([double]$Node.S)) + ' used)') }
    return (Get-DspDriveText ([string]$Node.N))
}

function Update-DsCrumb {
    $script:DsCrumb.SuspendLayout()
    foreach ($c in @($script:DsCrumb.Controls)) { $c.Dispose() }
    $script:DsCrumb.Controls.Clear()
    $chain = New-Object System.Collections.Generic.List[object]
    $n = $script:DsCur; $hm = Get-DsHome
    while ($n) { $chain.Insert(0, $n); if ([object]::ReferenceEquals($n, $hm)) { break }; $n = $n.P }
    for ($i = 0; $i -lt $chain.Count; $i++) {
        $last = ($i -eq $chain.Count - 1)
        $l = New-IanitorLabel -Text (Get-DsCrumbText $chain[$i])
        $l.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 0)
        if ($last) { $l.ForeColor = $IanitorTheme.Amber; $l.Font = $IanitorTheme.UiFontBold }
        else {
            $l.ForeColor = $IanitorTheme.TextDim; $l.Cursor = [System.Windows.Forms.Cursors]::Hand
            $to = $chain[$i]
            $l.Add_Click({ Set-DsFolder $to }.GetNewClosure())
            $tips.SetToolTip($l, 'Go back to ' + (Get-DsCrumbText $to))
        }
        $script:DsCrumb.Controls.Add($l)
        if (-not $last) { $sep = New-IanitorLabel -Text ' > ' -Dim; $sep.Margin = New-Object System.Windows.Forms.Padding(0); $script:DsCrumb.Controls.Add($sep) }
    }
    $script:DsCrumb.ResumeLayout()
}

function Update-DsButtons {
    $hm = Get-DsHome
    $cur = $script:DsCur
    $real = ($script:DsDone -and -not $cur.Virtual)
    $script:DsUp.Enabled = ($script:DsDone -and -not [object]::ReferenceEquals($cur, $hm) -and $null -ne $cur.P)
    $script:DsSave.Enabled = $script:DsDone
    $script:DsDossier.Enabled = ($real -and [bool](Get-DsDossierExe))
    $tips.SetToolTip($script:DsDossier, $(if (Get-DsDossierExe) { 'Open this folder in Dossier, the file manager' } else { 'Dossier is not on this stick' }))
    $script:DsWds.Enabled = ($real -or ($cur.Virtual -and $script:DsTop.K.Count)) -and [bool](Get-DspWinDirStatExe)
    $tips.SetToolTip($script:DsWds, $(if (Get-DspWinDirStatExe) { 'Open this folder in WinDirStat (it can delete files; it asks first)' } else { 'WinDirStat is not on this stick' }))
}

function Update-DsFoot {
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $t = 'Reads only: nothing in this window can delete.'
    if ($script:DsDone -and -not $script:DsTest) { $t += (' Scanned by ' + $script:DsEngine + ' in ' + ([Math]::Max([double]1, [Math]::Round([double]$script:DsSecs))).ToString($inv) + ' s.') }
    if ($script:DsDone -and $script:DsTest) { $t += ' Read from a saved gdu list.' }
    if ($script:DsNote) { $t += ('  ' + $script:DsNote) }
    $script:DsFoot.Text = $t
}

function Set-DsFolder($Node) {
    if (-not $Node -or -not $Node.D) { return }
    $script:DsCur = $Node
    Update-DsCrumb; Update-DsButtons; Update-DsFoot
    $script:DsMap.Invalidate(); $script:DsList.Invalidate()
}

function Get-DsDossierExe {
    $p = 'X:\Program Files\Dossier\dossier.exe'
    if ($env:IANITOR_DOSSIER) { $p = [string]$env:IANITOR_DOSSIER }
    if (Test-Path -LiteralPath $p) { return $p }
    return ''
}

function Get-DsArgPath($Node) {
    # a path for another program's command line: a root bare ('C:\'), a folder quoted without its last backslash
    $p = Get-DspPath $Node
    if ($p -match '^[A-Za-z]:\\$') { return $p }
    return ('"' + $p.TrimEnd('\') + '"')
}

function Start-DsProgram([string]$Exe, [string]$ArgLine, [string]$Name) {
    if ($script:DsTest) { $script:DsNote = ('(test: ' + $Name + ' is not started; it would get ' + $ArgLine + ')'); Update-DsFoot; return }
    try {
        $si = New-Object System.Diagnostics.ProcessStartInfo $Exe
        $si.UseShellExecute = $false; $si.Arguments = $ArgLine; $si.WorkingDirectory = (Split-Path -Parent $Exe)
        [void][System.Diagnostics.Process]::Start($si)
    } catch { $script:DsNote = ($Name + ' did not start: ' + $_.Exception.Message); Update-DsFoot }
}

$script:DsUp.Add_Click({ $h = Get-DsHome; if ($script:DsCur.P -and -not [object]::ReferenceEquals($script:DsCur, $h)) { Set-DsFolder $script:DsCur.P } })
$script:DsDossier.Add_Click({
    $p = Get-DspPath $script:DsCur
    Start-DsProgram (Get-DsDossierExe) ('"' + $p.TrimEnd('\') + '\."') 'Dossier'
})
$script:DsWds.Add_Click({
    $exe = Get-DspWinDirStatExe
    $a = $(if ($script:DsCur.Virtual) { (@($script:DsTop.K | ForEach-Object { Get-DsArgPath $_ }) -join ' ') } else { Get-DsArgPath $script:DsCur })
    Start-DsProgram $exe $a 'WinDirStat'
})

function Get-DsListName {
    $n = $script:DsCur
    $what = $(if ($n.Virtual) { 'this-pc' } else { ((Get-DspPath $n) -replace '[:\\]+', '-').Trim('-') })
    return ('disk-space-' + $what + '-' + (Get-Date).ToString('yyyy-MM-dd') + '.txt')
}

function Save-DsList([string]$Path = '') {
    if (-not $Path) {
        $d = New-Object System.Windows.Forms.SaveFileDialog
        $d.Title = 'Save the list'; $d.Filter = 'Text file (*.txt)|*.txt'; $d.FileName = (Get-DsListName)
        $stick = Find-IanitorStick
        $d.InitialDirectory = $(if ($stick) { $stick + '\' } else { [Environment]::GetFolderPath('MyDocuments') })
        if ($d.ShowDialog($form) -ne 'OK') { return }
        $Path = $d.FileName
    }
    try {
        [System.IO.File]::WriteAllText($Path, (Format-DspList $script:DsCur), (New-Object System.Text.UTF8Encoding($false)))
        $script:DsNote = ('The list is saved: ' + $Path)
    } catch { $script:DsNote = ('The list was NOT saved: ' + $_.Exception.Message) }
    Update-DsFoot
}
$script:DsSave.Add_Click({ Save-DsList })

$form.Add_KeyDown({
    param($s, $e)
    # shortcuts only: every one of them has its button
    if ($e.KeyCode -eq 'Back' -or ($e.Alt -and $e.KeyCode -eq 'Left')) { if ($script:DsUp.Enabled) { $script:DsUp.PerformClick() }; $e.Handled = $true }
    elseif ($e.Control -and $e.KeyCode -eq 'S') { if ($script:DsSave.Enabled) { $script:DsSave.PerformClick() }; $e.Handled = $true }
})

# ---- reading: gdu per drive, then its JSON, a step at a time ----
$script:DsJobs = New-Object System.Collections.Generic.Queue[object]
$script:DsJob = $null
$script:DsClock = [System.Diagnostics.Stopwatch]::new()
$script:DsTmp = ''
$script:DsTimer = New-Object System.Windows.Forms.Timer
$script:DsTimer.Interval = 150

function Set-DsMsg([string]$Text) { $script:DsMsg = $Text; $script:DsMap.Invalidate() }

function Complete-DsRead {
    $script:DsTimer.Stop(); $script:DsClock.Stop()
    $script:DsSecs = $script:DsClock.Elapsed.TotalSeconds
    $script:DsDone = $true
    if ($script:DsTmp) { try { Remove-Item -LiteralPath $script:DsTmp -Recurse -Force -ErrorAction Stop } catch { } }
    $n = $(if ($Open) { Find-DsNode $Open } else { $null })
    if (-not $n) { $n = Get-DsHome }
    Set-DsFolder $n
}

function Step-DsRead {
    # one timer tick: start the next drive's gdu, wait for it, or read a chunk of its JSON
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $j = $script:DsJob
    if (-not $j) {
        if (-not $script:DsJobs.Count) { Complete-DsRead; return }
        $j = $script:DsJobs.Dequeue(); $script:DsJob = $j
        if ($j.Json) { $j.Reader = Open-DspReader -Path $j.Json -Parent $script:DsTop -Name $j.Name; return }
        try { $j.Proc = Start-DspGdu -Exe $j.Exe -Root $j.Root -Out $j.Out -Lean $j.Lean; $j.Started = [DateTime]::UtcNow }
        catch { $script:DsNote = ('gdu did not start: ' + $_.Exception.Message); $script:DsJob = $null }
        return
    }
    if ($j.Proc -and -not $j.Reader) {
        if (-not $j.Proc.HasExited) {
            $s = ([DateTime]::UtcNow - $j.Started).TotalSeconds
            Set-DsMsg ('Reading ' + $j.Name.TrimEnd('\') + ' with gdu ... ' + ([int]$s).ToString($inv) + ' s' + "`r`n" + 'A full disk takes a minute or so; nothing on it is changed.')
            return
        }
        if (-not (Test-Path -LiteralPath $j.Out)) {
            $script:DsNote = ('gdu could not read ' + $j.Name.TrimEnd('\') + ' (exit code ' + $j.Proc.ExitCode + '). Open in WinDirStat reads it another way.')
            $script:DsJob = $null; return
        }
        $j.Reader = Open-DspReader -Path $j.Out -Parent $script:DsTop -Name $j.Name
        $j.Json = $j.Out
    }
    $done = Step-DspReader $j.Reader 20000
    Set-DsMsg ('Sorting what gdu found on ' + $j.Name.TrimEnd('\') + ' ... ' + ([int](100 * (Get-DspReaderShare $j.Reader))).ToString($inv) + '%')
    if ($done) {
        if ($j.Reader.Meta -and $j.Reader.Root) { $script:DsMeta[[string]$j.Reader.Root.N] = $j.Reader.Meta }
        if ($j.Reader.Error) { $script:DsNote = ('Part of the list of ' + $j.Name.TrimEnd('\') + ' could not be read (' + $j.Reader.Error + ').') }
        if (-not $script:DsTest -and $j.Out) { try { Remove-Item -LiteralPath $j.Out -Force -ErrorAction Stop } catch { } }
        $script:DsJob = $null
    }
}
$script:DsTimer.Add_Tick({ Step-DsRead })

function Start-DsRead {
    $script:DsClock.Restart()
    if ($script:DsTest) {
        foreach ($p in $script:DsJsons) { $script:DsJobs.Enqueue(@{ Json = $p; Name = ''; Reader = $null; Proc = $null }) }
    } else {
        $exe = Get-DspGduExe
        $roots = @(Get-DspRoots $Drive)
        if (-not $exe) { $script:DsNote = 'gdu is not on this stick. Open in WinDirStat shows the disk instead.' }
        elseif (-not $roots.Count) { $script:DsNote = 'No drive with a letter to read.' }
        else {
            $lean = Test-DspGduLean $exe
            if ($lean) { $script:DsEngine = 'gdu (Ianitor)' }
            $script:DsTmp = Join-Path ([System.IO.Path]::GetTempPath()) ('ianitor-diskspace-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
            New-Item -ItemType Directory -Force -Path $script:DsTmp | Out-Null
            foreach ($r in $roots) {
                $script:DsJobs.Enqueue(@{ Exe = $exe; Root = $r; Name = $r; Out = (Join-Path $script:DsTmp ($r.Substring(0, 1) + '.json')); Lean = $lean; Json = ''; Reader = $null; Proc = $null })
            }
        }
    }
    Set-DsMsg 'Starting gdu ...'
    Update-DsCrumb; Update-DsButtons; Update-DsFoot
    if (-not $script:DsJobs.Count) { Complete-DsRead; return }
    $script:DsTimer.Start()
}

$form.Add_FormClosed({
    $script:DsTimer.Stop()
    if ($script:DsJob -and $script:DsJob.Proc) { try { if (-not $script:DsJob.Proc.HasExited) { $script:DsJob.Proc.Kill() } } catch { } }
    if ($script:DsJob -and $script:DsJob.Reader) { Close-DspReader $script:DsJob.Reader }
    if ($script:DsTmp) { try { Remove-Item -LiteralPath $script:DsTmp -Recurse -Force -ErrorAction Stop } catch { } }
})

Register-IanitorErrorCatch -Tool 'diskspace' -Form $form -RenderPng $RenderPng

function Save-DsPng([string]$Path) {
    $bmp = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
    $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
    $bmp.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
}

$form.Add_Shown({
    Start-DsRead
    if ($RenderPng) {
        # test: read to the end here, draw, say what is shown, close
        $until = (Get-Date).AddMinutes(5)
        while (-not $script:DsDone -and (Get-Date) -lt $until) { Step-DsRead; [System.Windows.Forms.Application]::DoEvents() }
        [System.Windows.Forms.Application]::DoEvents()
        if ($SaveList) { Save-DsList $SaveList }
        Save-DsPng $RenderPng
        ('path: ' + (@($script:DsCrumb.Controls | ForEach-Object { $_.Text }) -join '')) | Out-Host
        ('blocks: ' + (@($script:DsHits | Where-Object { $_.Depth -eq 0 } | ForEach-Object { (Get-DspShowName $_.Node) + ' ' + (Format-IanitorDiskSize ([double]$_.Node.S)) }) -join ' | ')) | Out-Host
        ('inner: ' + (@($script:DsHits | Where-Object { $_.Depth -eq 1 } | ForEach-Object { Get-DspShowName $_.Node }) -join ' | ')) | Out-Host
        ('biggest: ' + (@(Get-DspBiggest $script:DsCur 8 | ForEach-Object { $_.Text + ' ' + (Format-IanitorDiskSize $_.Size) }) -join ' | ')) | Out-Host
        $drv = Get-DsDriveOf $script:DsCur
        ('types: ' + (@(Get-DspTypes $script:DsCur $(if ($drv) { $script:DsMeta[[string]$drv.N] } else { $null }) 6 | ForEach-Object { $_.Text + ' ' + (Format-IanitorDiskSize $_.Size) }) -join ' | ')) | Out-Host
        ('buttons: ' + (@($bar.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] } | ForEach-Object { $_.Text + $(if ($_.Enabled) { '' } else { ' (greyed)' }) + $(if ($_.Image) { '' } else { ' (NO ICON)' }) }) -join ' | ')) | Out-Host
        ('foot: ' + $script:DsFoot.Text) | Out-Host
        ('size: ' + $form.ClientSize.Width + 'x' + $form.ClientSize.Height) | Out-Host
        $form.Close()
    }
})

if ($RenderPng) { $form.ShowInTaskbar = $false; $form.Opacity = 0; [void]$form.ShowDialog(); "wrote $RenderPng"; return }
[void]$form.ShowDialog()
