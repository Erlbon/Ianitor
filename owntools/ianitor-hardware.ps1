<#
  ianitor-hardware.ps1 - the Ianitor "Hardware" tool (decision 201A, Erlend 1 Dec 2026; built from his mockups,
  kept with the LibreHW feature records).

  One window, the pages on the left: Summary (opens on this), Processor, Memory, Motherboard, Graphics, Storage,
  Network, and "Sensors and stress" (sensor tables on the left, the CPU stress test in its own panel on the right).
  Summary and component pages need no driver (WMI, SMBIOS, Storage API: IanitorHardware.ps1). The sensors come from
  IanitorSensors.ps1 / IanitorLhm.ps1 (LibreHardwareMonitorLib + PawnIO; the ACPI thermal zones without the driver).
  In the PE the driver installs on its own when the tool opens (memory only, as 198A); on a normal Windows only with
  the button (199A). Replaces the Sensors tile (225A: Sensors becomes this tool's "Sensors and stress" page).

  Usage:
    ianitor-hardware.ps1                       # the window (Summary)
    ianitor-hardware.ps1 -Page Sensors         # open on a page (Summary Processor Memory Motherboard Graphics
                                               #   Storage Network Sensors)
    ianitor-hardware.ps1 -Probe                # no UI: the report to the console
    ianitor-hardware.ps1 -Save <file>          # no UI: the report to a file
    ianitor-hardware.ps1 -Json                 # no UI: the model and sensor snapshot as JSON (-Sample for sample values)
    ianitor-hardware.ps1 -RenderPng <file>     # draw one page (-Page) to a PNG and exit
    ianitor-hardware.ps1 -RenderAll <dir>      # draw every page to <dir>\hw-<page>.png and exit
      add -Sample to render SAMPLE values (the mockup's) instead of this machine, with the driver shown as loaded;
      the render says so in a banner. Render modes never load the sensor library or install the driver.

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1, IanitorCommon.ps1, IanitorHardware.ps1,
  IanitorSensors.ps1, IanitorLhm.ps1, IanitorHive.ps1 (and the lhm\ folder). ASCII only.
#>
[CmdletBinding()]
param(
    [ValidateSet('Summary', 'Processor', 'Memory', 'Motherboard', 'SecureBoot', 'Graphics', 'Storage', 'Network', 'Sensors')]
    [string]$Page = 'Summary',
    [switch]$Stress,            # open on Sensors with the CPU stress test running (BIOS settings, after a change)
    [switch]$Probe,
    [switch]$Json,              # 1854A: no UI: the model and the sensor snapshot as JSON on the console, for a script
    [string]$Save,
    [string]$RenderPng,
    [string]$RenderAll,
    [switch]$Sample,
    # renders only: show the driver strip in this state (e.g. InstallFailed = the mockup's fallback page)
    [ValidateSet('', 'NoLib', 'NeedDriver', 'InstallFailed', 'Driverless', 'LibFailed', 'Installing')]
    [string]$RenderState = '',
    # the live window drives itself: every page, a 6 s stress run, then the report to this file, then it closes
    # (for the host test and the VM round; it uses the real sensor path, so in the PE the driver installs as usual)
    [string]$SelfTest
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\IanitorTheme.ps1"
. "$PSScriptRoot\IanitorCommon.ps1"
. "$PSScriptRoot\IanitorSensors.ps1"      # also loads IanitorLhm.ps1 when it is there
if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'IanitorHive.ps1')) { . "$PSScriptRoot\IanitorHive.ps1" }
. "$PSScriptRoot\IanitorHardware.ps1"
# read-only UEFI variables for the Secure Boot page (730A); without the file the page says the reader is missing
if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'IanitorUefiVars.ps1')) { . "$PSScriptRoot\IanitorUefiVars.ps1" }

$script:HwRender = [bool]($RenderPng -or $RenderAll)
$script:HwSample = [bool]$Sample

# ---- no-UI modes ----
if ($Probe -or $Save -or $Json) {
    $m = $(if ($script:HwSample) { Get-HwSampleModel } else { Get-HwModel })
    $snap = @()
    if ($script:HwSample) { $snap = Get-HwSampleSnapshot }
    elseif ((Get-Command Open-IanitorLhm -ErrorAction SilentlyContinue) -and (Get-PawnIoVersion) -and (Find-IanitorLhm)) { Open-IanitorLhm; $snap = @(Get-LhmSnapshot) }
    $txt = Format-HwReport -M $m -Snap $snap
    if ($Json) { [pscustomobject]@{ Model = $m; Sensors = $snap } | ConvertTo-Json -Depth 6 }
    elseif ($Save) {
        $ok = $false; try { $txt | Out-File -FilePath $Save -Encoding UTF8; $ok = $true } catch {}
        if ($ok) { "wrote $Save" } else { "FAILED to write $Save" }
    } else { $txt }
    if (Get-Command Close-IanitorLhm -ErrorAction SilentlyContinue) { Close-IanitorLhm }
    return
}

# ===========================================================================
# Small drawing helpers
# ===========================================================================

$script:HwIcons = @{}
function Get-HwIconImg([string]$Kind, [int]$Size = 18, $Color = $null) {
    if ($null -eq $Color) { $Color = $IanitorTheme.Amber }
    $k = $Kind + '|' + $Size + '|' + $Color.ToArgb()
    if (-not $script:HwIcons.ContainsKey($k)) { $script:HwIcons[$k] = New-HwIcon -Kind $Kind -Size $Size -Color $Color }
    return $script:HwIcons[$k]
}

function Set-HwDoubleBuffer($Ctl) {
    try { $Ctl.GetType().GetProperty('DoubleBuffered', [Reflection.BindingFlags]'NonPublic,Instance').SetValue($Ctl, $true, $null) } catch {}
}

$script:HwFontSmall = New-Object System.Drawing.Font('Calibri', 9.5)
$script:HwFontMono = New-Object System.Drawing.Font('Consolas', 10.5)
$script:HwFontHead = New-Object System.Drawing.Font('Calibri', 15, [System.Drawing.FontStyle]::Bold)
$script:HwFlagsL = [System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, SingleLine, EndEllipsis, NoPrefix'
$script:HwFlagsR = [System.Windows.Forms.TextFormatFlags]'Right, VerticalCenter, SingleLine, EndEllipsis, NoPrefix'
$script:HwFlagsWrap = [System.Windows.Forms.TextFormatFlags]'Left, Top, WordBreak, NoPrefix'
$script:HwFlagsC = [System.Windows.Forms.TextFormatFlags]'HorizontalCenter, VerticalCenter, WordBreak, NoPrefix'

function Get-HwTempColor([string]$Kind, $C) {
    # green / amber / red per part: CPU and GPU run hotter than disks and memory
    if ($null -eq $C) { return $IanitorTheme.TextDim }
    $w = 80; $b = 90
    switch ($Kind) { 'storage' { $w = 60; $b = 70 } 'memory' { $w = 70; $b = 85 } 'board' { $w = 70; $b = 85 } 'battery' { $w = 50; $b = 60 } }
    if ([double]$C -ge $b) { return $IanitorTheme.Bad }
    if ([double]$C -ge $w) { return $IanitorTheme.Warn }
    return $IanitorTheme.Good
}

# ===========================================================================
# The painted grid: one control draws a whole table (rows, lines, icons, bars); updates only change its data
# ===========================================================================
# Cols: @( @{ Head; W (0 = share the rest); Right; Key (amber, with the row's icon); Mono } )
# Rows: @( @{ Cells = @( 'text' | @{ T; C; Sub; Bar } ); Group; Icon; Kind; H; Nav } )

function New-HwGrid {
    param([object[]]$Cols, [switch]$Head, [int]$RowH = 30)
    $p = New-Object System.Windows.Forms.Panel
    $p.BackColor = $IanitorTheme.Slate; Set-HwDoubleBuffer $p
    $p.Tag = @{ Kind = 'grid'; Cols = $Cols; Rows = @(); RowH = $RowH; Head = [bool]$Head; Tops = @() }
    $p.Height = 10
    $p.Add_Paint({ param($s, $e) Invoke-HwGridPaint $s $e.Graphics })
    $p.Add_Resize({ param($s, $e) $s.Invalidate() })
    $p.Add_MouseClick({
        param($s, $e)
        $r = Get-HwGridRowAt $s $e.Y
        if ($r -and $r.Nav) { Show-HwPage $r.Nav }
    })
    $p.Add_MouseMove({
        param($s, $e)
        $r = Get-HwGridRowAt $s $e.Y
        if ($r -and $r.Nav) { $s.Cursor = [System.Windows.Forms.Cursors]::Hand } else { $s.Cursor = [System.Windows.Forms.Cursors]::Default }
    })
    return $p
}

function Set-HwGridRows($Grid, $Rows) {
    $t = $Grid.Tag; $t.Rows = @($Rows)
    $h = 0; if ($t.Head) { $h = 26 }
    foreach ($r in $t.Rows) { if ($r.H) { $h += [int]$r.H } else { $h += $t.RowH } }
    $h += 2
    if ($Grid.Height -ne $h) { $Grid.Height = $h; return $true }
    $Grid.Invalidate(); return $false
}

function Get-HwGridRowAt($Grid, [int]$Y) {
    # 263: $rowTop, not $y - PowerShell names ignore case, so "$y = 0" wiped the click position and the first row always won
    $t = $Grid.Tag; $rowTop = 0; if ($t.Head) { $rowTop = 26 }
    foreach ($r in $t.Rows) {
        $h = $(if ($r.H) { [int]$r.H } else { $t.RowH })
        if ($Y -ge $rowTop -and $Y -lt $rowTop + $h) { return $r }
        $rowTop += $h
    }
    return $null
}

function Get-HwColX($T, [int]$W) {
    # DropBelow = N: on a grid narrower than N px the column goes (width 0) and its room goes to the flexible column
    # (249A, 2 Dec 2026: the Sensors grid drops Min at 1024 px so the sensor names fit)
    $fixed = 0; $flex = 0
    foreach ($c in $T.Cols) { if ($c.W) { if (-not ($c.DropBelow -and $W -lt [int]$c.DropBelow)) { $fixed += [int]$c.W } } else { $flex++ } }
    $share = 0; if ($flex) { $share = [Math]::Max(60, [int](($W - $fixed) / $flex)) }
    $xs = @(); $x = 0
    foreach ($c in $T.Cols) {
        $w = $(if ($c.W) { [int]$c.W } else { $share })
        if ($c.DropBelow -and $W -lt [int]$c.DropBelow) { $w = 0 }
        $xs += , @($x, $w); $x += $w
    }
    return $xs
}

function Invoke-HwGridPaint($Grid, $G) {
    $t = $Grid.Tag; $W = $Grid.ClientSize.Width
    $G.SmoothingMode = 'AntiAlias'
    $xs = Get-HwColX $t $W
    $pen = New-Object System.Drawing.Pen($IanitorTheme.Line, 1)
    $y = 0
    if ($t.Head) {
        for ($i = 0; $i -lt $t.Cols.Count; $i++) {
            $c = $t.Cols[$i]; if (-not $c.Head -or $xs[$i][1] -le 0) { continue }
            $rc = New-Object System.Drawing.Rectangle(($xs[$i][0] + 8), 0, ($xs[$i][1] - 16), 26)
            [System.Windows.Forms.TextRenderer]::DrawText($G, [string]$c.Head, $script:HwFontSmall, $rc, $IanitorTheme.TextDim, $(if ($c.Right) { $script:HwFlagsR } else { $script:HwFlagsL }))
        }
        $G.DrawLine($pen, 0, 25, $W, 25); $y = 26
    }
    foreach ($r in $t.Rows) {
        $h = $(if ($r.H) { [int]$r.H } else { $t.RowH })
        if ($r.Group) {
            $br = New-Object System.Drawing.SolidBrush($IanitorTheme.SlateDark); $G.FillRectangle($br, 0, $y, $W, $h); $br.Dispose()
            $tx = 10
            if ($r.Icon) { $G.DrawImage((Get-HwIconImg $r.Icon 16), 10, ($y + [int](($h - 16) / 2))); $tx = 34 }
            $rc = New-Object System.Drawing.Rectangle($tx, $y, ($W - $tx - 8), $h)
            [System.Windows.Forms.TextRenderer]::DrawText($G, [string]$r.Cells[0], $IanitorTheme.UiFontBold, $rc, $IanitorTheme.WhiteWarm, $script:HwFlagsL)
            $y += $h; continue
        }
        if ($r.Note) {
            $rc = New-Object System.Drawing.Rectangle(8, $y, ($W - 16), $h)
            [System.Windows.Forms.TextRenderer]::DrawText($G, [string]$r.Cells[0], $IanitorTheme.UiFont, $rc, $IanitorTheme.TextDim, $script:HwFlagsL)
            $G.DrawLine($pen, 0, ($y + $h - 1), $W, ($y + $h - 1)); $y += $h; continue
        }
        for ($i = 0; $i -lt $t.Cols.Count -and $i -lt @($r.Cells).Count; $i++) {
            $c = $t.Cols[$i]; $cell = $r.Cells[$i]
            if ($null -eq $cell -or $xs[$i][1] -le 0) { continue }     # a dropped column (DropBelow)
            $txt = $cell; $col = $IanitorTheme.Text; $sub = $null; $bar = $null
            if ($cell -is [hashtable]) { $txt = $cell.T; if ($cell.C) { $col = $cell.C }; $sub = $cell.Sub; $bar = $cell.Bar }
            if ($c.Key) { $col = $IanitorTheme.Amber }
            $x0 = $xs[$i][0] + 8; $cw = $xs[$i][1] - 16
            if ($cell -is [hashtable] -and $cell.Bars) {
                # 244A: a stack of small bars, each "label  [bar]  words", centred in the row
                $lines = @($cell.Bars); $lh = 18; $top = $y + [int](($h - $lines.Count * $lh) / 2)
                foreach ($bl in $lines) {
                    $lw = 58; $vw = 118; $bx = $x0 + $lw; $bw2 = [Math]::Max(30, $cw - $lw - $vw - 8)
                    if ($bl.L) { [System.Windows.Forms.TextRenderer]::DrawText($G, [string]$bl.L, $script:HwFontSmall, (New-Object System.Drawing.Rectangle($x0, $top, $lw, $lh)), $IanitorTheme.TextDim, $script:HwFlagsL) }
                    if ($null -ne $bl.P) {
                        $by2 = $top + [int](($lh - 9) / 2)
                        $bg = New-Object System.Drawing.SolidBrush($IanitorTheme.SlateDark); $G.FillRectangle($bg, $bx, $by2, $bw2, 9); $bg.Dispose()
                        $G.DrawRectangle($pen, $bx, $by2, $bw2, 9)
                        $fw = [int]([Math]::Max(0, [Math]::Min(100, [double]$bl.P)) / 100.0 * ($bw2 - 2))
                        if ($fw -gt 0) { $fb = New-Object System.Drawing.SolidBrush($bl.C); $G.FillRectangle($fb, ($bx + 1), ($by2 + 1), $fw, 8); $fb.Dispose() }
                        [System.Windows.Forms.TextRenderer]::DrawText($G, [string]$bl.T, $script:HwFontSmall, (New-Object System.Drawing.Rectangle(($bx + $bw2 + 8), $top, $vw, $lh)), $IanitorTheme.Text, $script:HwFlagsL)
                    } else {
                        $nc = $(if ($bl.C) { $bl.C } else { $IanitorTheme.TextDim })   # words only (fans, "and N more")
                        [System.Windows.Forms.TextRenderer]::DrawText($G, [string]$bl.T, $script:HwFontSmall, (New-Object System.Drawing.Rectangle($bx, $top, ($cw - $lw), $lh)), $nc, $script:HwFlagsL)
                    }
                    $top += $lh
                }
                continue
            }
            # a text cell runs on into an empty last column (the Summary rows without bars keep their full width)
            if ($i -eq $t.Cols.Count - 2 -and ($t.Cols.Count -gt @($r.Cells).Count -or $null -eq $r.Cells[$i + 1])) { $cw += $xs[$i + 1][1] }
            if ($null -ne $bar) {
                $bw = [Math]::Max(40, $cw); $by = $y + [int](($h - 9) / 2)
                $bg = New-Object System.Drawing.SolidBrush($IanitorTheme.SlateDark); $G.FillRectangle($bg, $x0, $by, $bw, 9); $bg.Dispose()
                $G.DrawRectangle($pen, $x0, $by, $bw, 9)
                $fw = [int]([Math]::Max(0, [Math]::Min(100, [double]$bar)) / 100.0 * ($bw - 2))
                if ($fw -gt 0) { $fb = New-Object System.Drawing.SolidBrush($IanitorTheme.Amber); $G.FillRectangle($fb, ($x0 + 1), ($by + 1), $fw, 8); $fb.Dispose() }
                continue
            }
            if ($c.Key -and $r.Icon) {
                $G.DrawImage((Get-HwIconImg $r.Icon 17), $x0, ($y + $(if ($sub) { 8 } else { [int](($h - 17) / 2) })))
                $x0 += 26; $cw -= 26
            }
            $font = $IanitorTheme.UiFont; if ($c.Mono) { $font = $script:HwFontMono }
            $fl = $(if ($c.Right) { $script:HwFlagsR } else { $script:HwFlagsL })
            if ($cell -is [hashtable] -and $cell.Wrap) {
                # finding 10 (3 Dec round): a long value wraps onto more lines (its row is made tall enough by
                # Update-HwGridWrap); it never ends in "..."
                $th = [System.Windows.Forms.TextRenderer]::MeasureText([string]$txt, $font, (New-Object System.Drawing.Size($cw, 10000)), $script:HwFlagsWrap).Height
                $sh = $(if ($sub) { 18 } else { 0 })
                $ty = $y + [Math]::Max(4, [int](($h - $th - $sh) / 2))
                [System.Windows.Forms.TextRenderer]::DrawText($G, [string]$txt, $font, (New-Object System.Drawing.Rectangle($x0, $ty, $cw, $th)), $col, $script:HwFlagsWrap)
                if ($sub) { [System.Windows.Forms.TextRenderer]::DrawText($G, [string]$sub, $script:HwFontSmall, (New-Object System.Drawing.Rectangle($x0, ($ty + $th), $cw, 18)), $IanitorTheme.TextDim, $fl) }
                continue
            }
            if ($sub) {
                [System.Windows.Forms.TextRenderer]::DrawText($G, [string]$txt, $font, (New-Object System.Drawing.Rectangle($x0, ($y + 4), $cw, 22)), $col, $fl)
                [System.Windows.Forms.TextRenderer]::DrawText($G, [string]$sub, $script:HwFontSmall, (New-Object System.Drawing.Rectangle($x0, ($y + 24), $cw, 18)), $IanitorTheme.TextDim, $fl)
            } else {
                [System.Windows.Forms.TextRenderer]::DrawText($G, [string]$txt, $font, (New-Object System.Drawing.Rectangle($x0, $y, $cw, $h)), $col, $fl)
            }
        }
        $G.DrawLine($pen, 0, ($y + $h - 1), $W, ($y + $h - 1))
        $y += $h
    }
    $pen.Dispose()
}

function Update-HwGridWrap($Grid) {
    # finding 10: rows with a wrapping cell get the height their text needs at the grid's width now
    $t = $Grid.Tag; $W = $Grid.Width; if ($W -le 0) { return }
    $xs = Get-HwColX $t $W
    foreach ($r in $t.Rows) {
        if ($r.Group -or $r.Note) { continue }
        $need = 0
        for ($i = 0; $i -lt $t.Cols.Count -and $i -lt @($r.Cells).Count; $i++) {
            $cell = $r.Cells[$i]
            if (-not ($cell -is [hashtable] -and $cell.Wrap) -or $xs[$i][1] -le 0) { continue }
            $font = $IanitorTheme.UiFont; if ($t.Cols[$i].Mono) { $font = $script:HwFontMono }
            $cw = [Math]::Max(40, $xs[$i][1] - 16)
            $th = [System.Windows.Forms.TextRenderer]::MeasureText([string]$cell.T, $font, (New-Object System.Drawing.Size($cw, 10000)), $script:HwFlagsWrap).Height
            $hh = $th + 10; if ($cell.Sub) { $hh += 18 }
            $need = [Math]::Max($need, $hh)
        }
        if ($need -gt 0) { $base = $(if ($r.Base) { [int]$r.Base } else { 30 }); $r.H = [Math]::Max($base, $need) }
    }
    [void](Set-HwGridRows $Grid $t.Rows)
}

function ConvertTo-HwFactRows($Facts, [string]$Icon) {
    $rows = @(); $first = $true
    foreach ($f in $Facts) { $rows += @{ Cells = @($f[0], $f[1]); Icon = $(if ($first -and $Icon) { $Icon } else { $null }) }; $first = $false }
    return $rows
}

function New-HwFactGrid($Facts, [string]$Icon, [int]$KeyW = 150) {
    $g = New-HwGrid -Cols @(@{ W = $KeyW; Key = $true }, @{ W = 0 })
    [void](Set-HwGridRows $g (ConvertTo-HwFactRows $Facts $Icon))
    return $g
}

# ===========================================================================
# Pages: a scrolling panel each, items stacked by Update-HwLayout (one column, or two side by side when wide)
# ===========================================================================

$script:HwPages = [ordered]@{}
$script:HwNavText = [ordered]@{ Summary = 'Summary'; Processor = 'Processor'; Memory = 'Memory'; Motherboard = 'Motherboard'
                                SecureBoot = 'Secure Boot'; Graphics = 'Graphics'; Storage = 'Storage'; Network = 'Network'; Sensors = 'Sensors and stress' }
$script:HwNavIcon = @{ Summary = 'summary'; Processor = 'cpu'; Memory = 'memory'; Motherboard = 'board'; SecureBoot = 'shield'; Graphics = 'gpu'
                       Storage = 'storage'; Network = 'network'; Sensors = 'temp' }

function New-HwPage([string]$Name) {
    $root = New-Object System.Windows.Forms.Panel
    $root.Dock = 'Fill'; $root.AutoScroll = $true; $root.BackColor = $IanitorTheme.Slate; $root.Visible = $false
    $root.Tag = $Name
    $script:HwContent.Controls.Add($root)
    $pg = @{ Name = $Name; Root = $root; Items = (New-Object System.Collections.ArrayList); Status = $null }
    $script:HwPages[$Name] = $pg
    $root.Add_Resize({ param($s, $e) Update-HwLayout ([string]$s.Tag) })
    if ($script:HwSample) { Add-HwItem $pg (New-HwSampleBanner) -Wide -Gap 10 }
    return $pg
}

function Add-HwItem {
    param($Pg, $Ctl, [int]$Gap = 12, [switch]$Wide, $Right = $null, [int]$RightW = 0)
    [void]$Pg.Items.Add(@{ Ctl = $Ctl; Gap = $Gap; Wide = [bool]$Wide; Right = $Right; RightW = $RightW })
    $Pg.Root.Controls.Add($Ctl)
    if ($Right) { $Pg.Root.Controls.Add($Right) }
}

function Set-HwWidth($Ctl, [int]$W) {
    if ($Ctl -is [System.Windows.Forms.Label]) { $Ctl.MaximumSize = New-Object System.Drawing.Size($W, 0); return }
    if ($Ctl -is [System.Windows.Forms.FlowLayoutPanel]) { $Ctl.MaximumSize = New-Object System.Drawing.Size($W, 0); return }
    $Ctl.Width = $W
    $k = $null; if ($Ctl.Tag -is [hashtable]) { $k = $Ctl.Tag.Kind }
    switch ($k) {
        'grid'  { if ($Ctl.Tag.Wrap) { Update-HwGridWrap $Ctl } }
        'strip' { Update-HwStripLayout $Ctl }
        'card'  { Update-HwStressCardLayout $Ctl }
        'stack' { Update-HwStackLayout $Ctl }
    }
}

function Update-HwLayout([string]$Name) {
    $pg = $script:HwPages[$Name]; if (-not $pg) { return }
    $root = $pg.Root
    $W = [Math]::Max(460, $root.ClientSize.Width - 48)
    $ox = 24 + $root.AutoScrollPosition.X; $y = 16 + $root.AutoScrollPosition.Y
    foreach ($it in $pg.Items) {
        $c = $it.Ctl
        if (-not $c.Visible) { continue }
        if ($it.Right) {
            $r = $it.Right
            if ($W -ge 720) {
                $rw = $it.RightW; if (-not $rw) { $rw = [int](($W - 20) / 2) }
                $lw = $W - $rw - 20
                Set-HwWidth $c $lw; Set-HwWidth $r $rw
                $c.Location = New-Object System.Drawing.Point($ox, $y)
                $r.Location = New-Object System.Drawing.Point(($ox + $lw + 20), $y)
                $y += [Math]::Max($c.Height, $r.Height) + $it.Gap
            } else {
                Set-HwWidth $c $W; Set-HwWidth $r $W
                $c.Location = New-Object System.Drawing.Point($ox, $y); $y += $c.Height + 12
                $r.Location = New-Object System.Drawing.Point($ox, $y); $y += $r.Height + $it.Gap
            }
            continue
        }
        if ($it.Wide) { Set-HwWidth $c $W }
        $c.Location = New-Object System.Drawing.Point($ox, $y)
        $hh = $c.Height
        # an AutoSize FlowLayoutPanel reports its default 100 px until it has been laid out once: ask it instead
        if ($c -is [System.Windows.Forms.FlowLayoutPanel]) { $hh = $c.GetPreferredSize((New-Object System.Drawing.Size($W, 0))).Height }
        $y += $hh + $it.Gap
    }
}

function New-HwSampleBanner {
    $l = New-IanitorLabel -Text 'SAMPLE VALUES for the layout only (render with -Sample). These are not readings from any machine.'
    $l.ForeColor = $IanitorTheme.Amber; $l.BorderStyle = 'FixedSingle'; $l.Padding = New-Object System.Windows.Forms.Padding(8, 4, 8, 4)
    return $l
}

function Add-HwHeader($Pg, [string]$Title, [string]$Sub) {
    $h = New-IanitorLabel -Text $Title; $h.Font = $script:HwFontHead; $h.ForeColor = $IanitorTheme.WhiteWarm
    Add-HwItem $Pg $h -Wide -Gap 2
    if ($Sub) { $s = New-IanitorLabel -Text $Sub -Dim; Add-HwItem $Pg $s -Wide -Gap 14; $Pg.Sub = $s }
    $Pg.Head = $h
}

function Add-HwSection($Pg, [string]$Icon, [string]$Text, [int]$Gap = 6) {
    # a small heading with its icon (every section has one)
    $f = New-Object System.Windows.Forms.FlowLayoutPanel
    # GrowAndShrink: the default GrowOnly keeps the panel's first size, 200 x 100, and in the PE that opaque box covered
    # the first 200 px of the table below every heading (VM 2 Dec 07:01)
    $f.AutoSize = $true; $f.AutoSizeMode = 'GrowAndShrink'; $f.WrapContents = $false; $f.BackColor = $IanitorTheme.Slate
    $pb = New-Object System.Windows.Forms.PictureBox
    $pb.Size = New-Object System.Drawing.Size(18, 18); $pb.Image = Get-HwIconImg $Icon 18
    $pb.Margin = New-Object System.Windows.Forms.Padding(0, 3, 8, 0)
    $l = New-IanitorLabel -Text $Text -Heading; $l.Margin = New-Object System.Windows.Forms.Padding(0, 2, 0, 0)
    $f.Controls.Add($pb); $f.Controls.Add($l)
    Add-HwItem $Pg $f -Gap $Gap
    return $f
}

function New-HwButton([string]$Text, [string]$Icon, [switch]$Amber, [int]$Width = 0) {
    $w = $Width; if (-not $w) { $w = [Math]::Max(110, [System.Windows.Forms.TextRenderer]::MeasureText($Text, $IanitorTheme.UiFont).Width + 46) }
    $b = New-IanitorButton -Text $Text -Width $w -Height 32
    if ($Icon) {
        $col = $(if ($Amber) { $IanitorTheme.Amber } else { $IanitorTheme.Text })
        $b.Image = Get-HwIconImg $Icon 16 $col; $b.ImageAlign = 'MiddleLeft'; $b.TextImageRelation = 'ImageBeforeText'
        $b.Padding = New-Object System.Windows.Forms.Padding(6, 0, 4, 0)
    }
    if ($Amber) { $b.ForeColor = $IanitorTheme.Amber; $b.FlatAppearance.BorderColor = $IanitorTheme.Amber }
    $b.Margin = New-Object System.Windows.Forms.Padding(0, 0, 10, 0)
    $b.Add_MouseWheel({ param($s, $e) Send-HwWheel $e.Delta })
    return $b
}

function Set-HwButtonOn($B, [bool]$On, [switch]$Amber) {
    $B.Enabled = $On
    if (-not $On) { $B.ForeColor = $IanitorTheme.TextFaint; $B.FlatAppearance.BorderColor = $IanitorTheme.Line }
    elseif ($Amber) { $B.ForeColor = $IanitorTheme.Amber; $B.FlatAppearance.BorderColor = $IanitorTheme.Amber }
    else { $B.ForeColor = $IanitorTheme.Text; $B.FlatAppearance.BorderColor = $IanitorTheme.Line }
}

function Add-HwButtonRow($Pg, [object[]]$Buttons) {
    # the action row at the bottom of a page: a thin line above, the buttons, and a status text after them
    $line = New-Object System.Windows.Forms.Panel; $line.Height = 1; $line.BackColor = $IanitorTheme.Line
    Add-HwItem $Pg $line -Wide -Gap 12
    $f = New-Object System.Windows.Forms.FlowLayoutPanel
    $f.AutoSize = $true; $f.AutoSizeMode = 'GrowAndShrink'; $f.WrapContents = $true; $f.BackColor = $IanitorTheme.Slate
    foreach ($b in $Buttons) { $f.Controls.Add($b) }
    $st = New-IanitorLabel -Text '' -Dim; $st.Margin = New-Object System.Windows.Forms.Padding(4, 7, 0, 0)
    $f.Controls.Add($st); $Pg.Status = $st
    Add-HwItem $Pg $f -Wide -Gap 10
}

function Set-HwStatus([string]$PageName, [string]$Text, $Color = $null) {
    $pg = $script:HwPages[$PageName]; if (-not $pg -or -not $pg.Status) { return }
    $pg.Status.Text = $Text
    $pg.Status.ForeColor = $(if ($Color) { $Color } else { $IanitorTheme.TextDim })
}

function Send-HwWheel([int]$Delta) {
    # the wheel goes to the focused control (often a button); pass it to the page that shows
    $pg = $script:HwPages[$script:HwCurrent]; if (-not $pg) { return }
    $root = $pg.Root
    $y = -$root.AutoScrollPosition.Y - $Delta
    $root.AutoScrollPosition = New-Object System.Drawing.Point(0, [Math]::Max(0, $y))
}

# ===========================================================================
# The driver strip (Summary and Sensors pages): a dot, plain words, buttons when there is something to do
# ===========================================================================

$script:HwStrips = New-Object System.Collections.ArrayList

function New-HwStrip {
    $p = New-Object System.Windows.Forms.Panel
    $p.BackColor = $IanitorTheme.SlateRise; $p.Height = 44
    $dot = New-Object System.Windows.Forms.Panel; $dot.Size = New-Object System.Drawing.Size(14, 14); $dot.BackColor = $IanitorTheme.SlateRise
    $dot.Add_Paint({ param($s, $e) $e.Graphics.SmoothingMode = 'AntiAlias'; $br = New-Object System.Drawing.SolidBrush($script:HwDotColor); $e.Graphics.FillEllipse($br, 1, 1, 11, 11); $br.Dispose() })
    $txt = New-IanitorLabel -Text 'Looking for the sensor driver ...'
    $b1 = New-HwButton 'Try again' 'refresh' -Amber; $b1.Visible = $false
    $b2 = New-HwButton 'Why?' '' -Width 80; $b2.Visible = $false
    $b1.Add_Click({ Invoke-HwDriverAction })
    $b2.Add_Click({ Show-HwWhy })
    $p.Controls.AddRange(@($dot, $txt, $b1, $b2))
    $p.Tag = @{ Kind = 'strip'; Dot = $dot; Text = $txt; B1 = $b1; B2 = $b2 }
    [void]$script:HwStrips.Add($p)
    return $p
}

function Update-HwStripLayout($P) {
    $t = $P.Tag; $w = $P.Width
    $bx = $w - 12; $bw = 0
    foreach ($b in @($t.B2, $t.B1)) { if ($b.Visible) { $bx -= $b.Width; $b.Tag = $bx; $bx -= 8; $bw += $b.Width + 8 } }
    $t.Text.MaximumSize = New-Object System.Drawing.Size([Math]::Max(200, $w - 50 - $bw - 8), 0)
    $h = [Math]::Max(46, $t.Text.PreferredHeight + 22)
    $P.Height = $h
    $t.Dot.Location = New-Object System.Drawing.Point(14, [int](($h - 14) / 2))
    $t.Text.Location = New-Object System.Drawing.Point(36, [int](($h - $t.Text.Height) / 2))
    foreach ($b in @($t.B1, $t.B2)) { if ($b.Visible) { $b.Location = New-Object System.Drawing.Point([int]$b.Tag, [int](($h - 32) / 2)) } }
}

$script:HwDotColor = $IanitorTheme.TextDim
$script:HwRestartNeeded = $false

function Get-HwDriverState {
    # @{ Code; Color; Text; B1 (text or ''); Why (bool) } - the tool's words for each IanitorLhm state
    $st = 'NoLib'; $det = ''
    if ($script:HwSample) { $st = 'Ready'; $det = 'PawnIO 2.2.0, sample' }
    elseif (Get-Command Initialize-IanitorLhm -ErrorAction SilentlyContinue) { $st = $script:LhmState; $det = $script:LhmDetail }
    if ($script:HwRestartNeeded) { $st = 'Restart' }
    $o = @{ Code = $st; Color = $IanitorTheme.Warn; Text = ''; B1 = ''; Why = $true }
    $rest = ' Temperatures, clocks and fans are off. The rest of the tool still works.'
    switch ($st) {
        'Unknown'       { $o.Color = $IanitorTheme.TextDim; $o.Text = 'Looking for the sensor driver ...'; $o.Why = $false }
        'Installing'    { $o.Text = 'Installing the sensor driver. It stays only until you restart.'; $o.Why = $false }
        'Ready'         { $o.Color = $IanitorTheme.Good; $o.Text = 'Sensor driver loaded (' + $det + '). Live temperatures, clocks and fans are on.'; $o.Why = $false }
        'NeedDriver'    { $o.B1 = 'Install sensor driver'; $o.Text = 'The PawnIO sensor driver is not installed on this Windows.' + $rest }
        'InstallFailed' { $o.B1 = 'Try again'; $o.Text = 'Sensor driver not loaded: ' + $(if ($det) { $det } else { 'the installer failed.' }) + $rest }
        'Driverless'    { $o.Text = 'Sensor driver not loaded, so only what Windows gives without it is shown.' + $rest
                          if ($script:LhmSetup) { $o.B1 = 'Try again' } }
        'LibFailed'     { $o.Color = $IanitorTheme.Bad; $o.Text = 'The sensor program did not start: ' + $det + $rest }
        'Restart'       { $o.Color = $IanitorTheme.Good; $o.B1 = 'Reopen this window'; $o.Why = $false
                          $o.Text = 'The sensor driver is installed. Close and reopen this window to use it.' }
        default         { $o.Text = 'Detailed sensors are not in this stick. Temperatures from Windows are still shown.' + $rest }
    }
    return $o
}

function Update-HwStrips {
    $o = Get-HwDriverState
    $script:HwDotColor = $o.Color
    foreach ($p in $script:HwStrips) {
        $t = $p.Tag
        $t.Text.Text = $o.Text; $t.Dot.Invalidate()
        if ($o.B1) { $t.B1.Text = $o.B1; $t.B1.Width = [System.Windows.Forms.TextRenderer]::MeasureText($o.B1, $IanitorTheme.UiFont).Width + 50; $t.B1.Visible = $true } else { $t.B1.Visible = $false }
        $t.B2.Visible = [bool]$o.Why
        if ($p.Width -gt 0) { Update-HwStripLayout $p }
    }
    $script:HwPages['Sensors'].Card.Tag.Graph.Invalidate()   # its text depends on the driver's state
}

function Invoke-HwDriverAction {
    if ($script:HwSample -or $script:HwRender) { return }
    $o = Get-HwDriverState
    switch ($o.Code) {
        'Restart' {
            # a fresh process on the Sensors page (the lib reads the driver's registry key once, when it loads)
            try {
                $args2 = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + (Join-Path $PSScriptRoot 'ianitor-hardware.ps1') + '" -Page Sensors'
                Start-Process -FilePath (Get-IanitorPsExe) -WindowStyle Hidden -ArgumentList $args2 | Out-Null   # no console flash; Hidden on both, or the new window stays hidden (see Start-Builder.ps1)
                $script:HwForm.Close()
            } catch { Set-HwStatus 'Sensors' ('Could not restart: ' + $_.Exception.Message) $IanitorTheme.Bad }
        }
        default {
            if (-not $script:LhmSetup) { [void](Find-IanitorLhm) }
            $script:HwWasOpen = [bool]$script:LhmComputer
            Start-IanitorPawnIoInstall
            Update-HwStrips; Update-HwLayout $script:HwCurrent
        }
    }
}

function Show-HwWhy {
    $o = Get-HwDriverState
    $t = $o.Text + "`r`n`r`n" +
         'Why a driver? Windows hides most sensors from programs. PawnIO is a small signed driver that lets Ianitor read them. ' +
         'In IanitorPE it lasts until you restart. On Windows it stays until you remove it in Apps.' + "`r`n`r`n" +
         'Without it you still get the summary, the disk temperatures and the stress test.'
    Show-HwText -Title 'Why the sensor driver matters' -Text $t
}

function Show-HwText([string]$Title, [string]$Text) {
    $f = New-IanitorForm -Title ('Ianitor - ' + $Title) -Width 560 -Height 330
    $f.StartPosition = 'CenterParent'; $f.MinimizeBox = $false; $f.MaximizeBox = $false
    $l = New-IanitorLabel -Text $Text; $l.MaximumSize = New-Object System.Drawing.Size(510, 0); $l.Location = New-Object System.Drawing.Point(22, 18)
    $f.Controls.Add($l)
    $ok = New-HwButton 'OK' '' -Width 90; $ok.Add_Click({ param($s, $e) $s.FindForm().Close() })
    $f.Controls.Add($ok)
    $f.Add_Shown({ param($s, $e)
        $lab = $s.Controls[0]; $btn = $s.Controls[1]
        $s.ClientSize = New-Object System.Drawing.Size(560, ($lab.Bottom + 64))
        $btn.Location = New-Object System.Drawing.Point(($s.ClientSize.Width - 112), ($s.ClientSize.Height - 46)) })
    [void]$f.ShowDialog($script:HwForm)
}

# ===========================================================================
# Building the pages from the model
# ===========================================================================

function Build-HwSummary {
    $M = $script:HwModel
    $pg = New-HwPage 'Summary'
    Add-HwHeader $pg 'This computer' ($M.Title + ' - read ' + $M.ReadAt)
    Add-HwItem $pg (New-HwStrip) -Wide -Gap 14
    $g = New-HwGrid -Cols @(@{ W = 172; Key = $true }, @{ W = 0 }, @{ W = 330 })   # 244A: the bars' column
    $pg.Grid = $g
    Add-HwItem $pg $g -Wide -Gap 14
    $bR = New-HwButton 'Refresh' 'refresh'; $bR.Add_Click({ Invoke-HwRefresh })
    $bS = New-HwButton 'Save report...' 'save'; $bS.Add_Click({ Save-HwReport 'Summary' })
    $bC = New-HwButton 'Copy as text' 'copy'; $bC.Add_Click({ Copy-HwReport 'Summary' })
    $bH = New-HwButton 'Copy, details hidden' 'copy'; $bH.Add_Click({ Copy-HwReport 'Summary' -Hidden })
    Add-HwButtonRow $pg @($bR, $bS, $bC, $bH)
    $cr = New-IanitorCredit -Text 'Sensors: LibreHardwareMonitorLib 0.9.6 (MPL-2.0) and PawnIO (GPL-2.0). Summary: WMI, SMBIOS, Storage API.'
    Add-HwItem $pg $cr -Wide -Gap 16
    Update-HwSummaryRows
}

function Update-HwSummaryRows {
    $pg = $script:HwPages['Summary']; if (-not $pg) { return }
    $L = Get-HwLines $script:HwModel
    $bars = Update-HwSummaryBars
    $nav = @{ windows = 'Storage'; cpu = 'Processor'; memory = 'Memory'; board = 'Motherboard'; gpu = 'Graphics'; storage = 'Storage'; network = 'Network' }
    $rows = @()
    foreach ($k in $L.Keys) {
        $v = $L[$k]; $bc = $null; $h = $(if ($v[2]) { 48 } else { 32 })
        if ($bars.ContainsKey($k)) {
            $bl = @($bars[$k] | ForEach-Object { @{ L = $_.L; P = $_.P; T = $_.T; C = (Get-HwBarColor $_) } })
            $bc = @{ Bars = $bl }; $h = [Math]::Max($h, 10 + 18 * $bl.Count)
        }
        $rows += @{ Cells = @($v[0], @{ T = $v[1]; Sub = $v[2] }, $bc); Icon = $k; H = $h; Nav = $nav[$k] }
    }
    if (Set-HwGridRows $pg.Grid $rows) { Update-HwLayout 'Summary' }
}

function Get-HwBarColor($B) {
    # 248A: the bar itself takes the warning colour. Temperatures by their part's limits; a drive amber from 85 % full,
    # red from 95 %; memory amber from 85 % used; loads and the battery stay amber (a busy CPU is not a fault).
    # Bars that can warn are green while fine (Erlend 2 Dec, A): Warn is the same amber, so it could not show before.
    switch ($B.Kind) {
        'temp'  { return (Get-HwTempColor $B.Part $B.P) }
        'space' { if ($B.P -ge 95) { return $IanitorTheme.Bad }; if ($B.P -ge 85) { return $IanitorTheme.Warn }; return $IanitorTheme.Good }
        'mem'   { if ($B.P -ge 85) { return $IanitorTheme.Warn }; return $IanitorTheme.Good }
        'fan'   { if ($B.Warn) { return $IanitorTheme.Warn }; return $IanitorTheme.Text }   # words, no bar
        'rate'  { return $IanitorTheme.Text }   # network down/up, words, no bar
        'note'  { return $IanitorTheme.TextDim }
        default { return $IanitorTheme.Amber }
    }
}

$script:HwBars = @{}; $script:HwSlowAt = [datetime]::MinValue; $script:HwDrives = @(); $script:HwBattery = $null
function Update-HwSummaryBars {
    # 247A: CPU, memory and GPU every pass (2 s while the Summary shows); drives and the battery every 30 s
    if ($script:HwSample) {
        $mem = @{ Used = 11.4GB; Total = 32GB }
        $drv = @([pscustomobject]@{ Letter = 'C:'; Total = 1e12; Free = 1.1e11; IsStick = $false }, [pscustomobject]@{ Letter = 'E:'; Total = 64e9; Free = 38e9; IsStick = $true })
        $script:HwBars = Get-HwSummaryBars $script:HwSnap ([pscustomobject]@{ LoadPct = 97 }) (Get-HwHottest $script:HwSnap $script:HwModel.Storage) $mem $drv 76 -Net @{ Down = 2.9e6; Up = 1.6e5 }
        return $script:HwBars
    }
    if (((Get-Date) - $script:HwSlowAt).TotalSeconds -ge 30) {
        $script:HwDrives = @(Get-HwDriveUse); $script:HwBattery = Get-HwBatteryPct; $script:HwSlowAt = Get-Date
    }
    $hot = Get-HwHottest $script:HwSnap $script:HwModel.Storage
    $net = Get-HwNetRates $script:HwModel.Network   # live down/up, every pass (Erlend 3 Dec, option 1)
    $script:HwBars = Get-HwSummaryBars $script:HwSnap $script:HwPerf $hot (Get-HwMemUse) $script:HwDrives $script:HwBattery -Net $net
    return $script:HwBars
}

function Build-HwProcessor {
    $M = $script:HwModel; $c = $M.Cpu
    $pg = New-HwPage 'Processor'
    $title = 'Processor'; $sub = ''
    if ($c) { $title = $c.Name; $sub = [string]$c.Cores + ' cores, ' + [string]$c.Threads + ' threads' }
    Add-HwHeader $pg $title $sub
    $left = New-HwFactGrid (Get-HwCpuFacts $c) 'cpu'
    $right = New-HwGrid -Cols @(@{ W = 150; Key = $true }, @{ W = 0; Right = $true; Mono = $true })
    $pg.Live = $right
    Add-HwItem $pg $left -Right $right -Gap 18
    [void](Add-HwSection $pg 'cpu' 'Per core')
    $cores = New-HwGrid -Head -Cols @(@{ Head = 'Core'; W = 130 }, @{ Head = 'Clock'; W = 110; Mono = $true }, @{ Head = 'Temp'; W = 80; Right = $true; Mono = $true }, @{ Head = ''; W = 24 }, @{ Head = 'Load'; W = 0 })
    $pg.Cores = $cores
    Add-HwItem $pg $cores -Wide -Gap 14
    $bR = New-HwButton 'Refresh' 'refresh'; $bR.Add_Click({ Invoke-HwRefresh })
    $bX = New-HwButton 'Start CPU stress test' 'flame' -Amber; $bX.Add_Click({ Show-HwPage 'Sensors'; Start-HwStress })
    $bC = New-HwButton 'Copy as text' 'copy'; $bC.Add_Click({ Copy-HwReport 'Processor' })
    $bH = New-HwButton 'Copy, details hidden' 'copy'; $bH.Add_Click({ Copy-HwReport 'Processor' -Hidden })
    Add-HwButtonRow $pg @($bR, $bX, $bC, $bH)
    Update-HwCpuLive
}

function Update-HwCpuLive {
    $pg = $script:HwPages['Processor']; if (-not $pg) { return }
    $snap = $script:HwSnap; $perf = $script:HwPerf
    $pk = Get-HwSnapPick $snap 'Temperature' @('^CPU Package$', '^Package$', '^Core Max$', '^Core \(Tctl', '^Tctl', 'Core Average')
    $pw = Get-HwSnapPick $snap 'Power' @('^CPU Package$', '^Package$', 'Package')
    $vc = Get-HwSnapPick $snap 'Voltage' @('^CPU Core$', '^Core \(SVI', '^Core$', 'Vcore')
    $ck = Get-HwSnapPick $snap 'Clock' @('Core #') -Max
    if ($null -eq $ck -and $perf -and $perf.ClockMhz) { $ck = $perf.ClockMhz }
    $dim = $IanitorTheme.TextDim; $none = $(if ($script:HwSample -or (Get-HwDriverState).Code -eq 'Ready') { '-' } else { 'Needs the sensor driver' })
    $rows = @(
        @{ Cells = @('Package', $(if ($null -ne $pk) { @{ T = (Format-HwTemp $pk); C = (Get-HwTempColor 'cpu' $pk) } } else { @{ T = $none; C = $dim } })); Icon = 'temp' },
        # 295: 0 W (Hyper-V, or a sensor that reads nothing) is no reading
        @{ Cells = @('Package power', $(if ($null -ne $pw -and [double]$pw -gt 0) { [string]::Format($script:HwIc, '{0:0.0} W', $pw) } elseif ($null -ne $pw) { @{ T = '-'; C = $dim } } else { @{ T = $none; C = $dim } })) },
        @{ Cells = @('Core voltage', $(if ($null -ne $vc) { [string]::Format($script:HwIc, '{0:0.00} V', $vc) } else { @{ T = $none; C = $dim } })) },
        @{ Cells = @('Clock now', $(if ($null -ne $ck) { Format-HwMhz $ck } else { @{ T = '-'; C = $dim } })) },
        @{ Cells = @('Throttling', (Get-HwThrottleCell)) })
    $a = Set-HwGridRows $pg.Live $rows
    $cr = @(Get-HwCoreRows $snap $perf)
    $rows = @()
    if ($cr.Count -eq 0) { $rows += @{ Note = $true; Cells = @('No per-core values here: they need the sensor library or the Windows performance counters.') } }
    foreach ($r in $cr) {
        $rows += @{ Cells = @($r.Name, $(if ($null -ne $r.ClockMhz) { Format-HwMhz $r.ClockMhz } else { @{ T = '-'; C = $dim } }),
                              $(if ($null -ne $r.TempC) { @{ T = (Format-HwTemp $r.TempC); C = (Get-HwTempColor 'cpu' $r.TempC) } } else { @{ T = '-'; C = $dim } }),
                              $null, @{ Bar = $(if ($null -ne $r.Load) { $r.Load } else { 0 }) }) }
    }
    $b = Set-HwGridRows $pg.Cores $rows
    if ($a -or $b) { Update-HwLayout 'Processor' }
}

function Get-HwThrottleCell {
    if ($script:HwSample) { return @{ T = 'None'; C = $IanitorTheme.Good } }
    $p = $script:HwPerf
    if (-not $p -or $null -eq $p.LimitPct) { return @{ T = 'Not available'; C = $IanitorTheme.TextDim } }
    if ($p.LimitPct -ge 100) { return @{ T = 'None'; C = $IanitorTheme.Good } }
    return @{ T = ('Yes, held to ' + $p.LimitPct + ' %'); C = $IanitorTheme.Warn }
}

function Add-HwLiveSensors($Pg, [string]$Kind) {
    # the component's own live sensors (from the sensor snapshot), under its facts
    [void](Add-HwSection $Pg 'temp' 'Live sensors')
    $g = New-HwGrid -Head -Cols @(@{ Head = 'Sensor'; W = 0 }, @{ Head = 'Now'; W = 100; Right = $true; Mono = $true }, @{ Head = 'Min'; W = 100; Right = $true; Mono = $true }, @{ Head = 'Max'; W = 100; Right = $true; Mono = $true })
    $g.Tag.SensorKind = $Kind
    $Pg.LiveKind = $g
    Add-HwItem $Pg $g -Wide -Gap 14
}

function Update-HwKindSensors([string]$PageName) {
    $pg = $script:HwPages[$PageName]; if (-not $pg -or -not $pg.LiveKind) { return }
    $kind = $pg.LiveKind.Tag.SensorKind
    $rows = @()
    foreach ($grp in @($script:HwSnap)) {
        if ($grp.Kind -ne $kind) { continue }
        $rows += @{ Group = $true; Cells = @($grp.Name); Icon = $kind; H = 28 }
        foreach ($s in $grp.Sensors) { $rows += (ConvertTo-HwSensorRow $s $kind) }
    }
    if ($kind -eq 'storage' -and -not ($script:HwSnap | Where-Object { $_.Kind -eq 'storage' })) {
        foreach ($d in $script:HwModel.Storage) {
            if ($null -eq $d.Temp) { continue }
            $rows += @{ Cells = @(($(if ($d.Name) { $d.Name } else { $d.Kind }) + ' (SMART)'), @{ T = (Format-HwTemp $d.Temp); C = (Get-HwTempColor 'storage' $d.Temp) }, @{ T = '-'; C = $IanitorTheme.TextDim }, @{ T = $(if ($d.TempMax) { 'rated ' + (Format-HwTemp $d.TempMax) } else { '-' }); C = $IanitorTheme.TextDim }) }
        }
    }
    if ($rows.Count -eq 0) {
        $why = 'No live sensor for this part.'
        if ((Get-HwDriverState).Code -ne 'Ready') { $why += ' Most need the sensor driver (see Sensors and stress).' } else { $why += ' This machine does not report one.' }
        $rows = @(@{ Note = $true; Cells = @($why) })
    }
    if (Set-HwGridRows $pg.LiveKind $rows) { Update-HwLayout $PageName }
}

function ConvertTo-HwSensorRow($S, [string]$Kind) {
    $dim = $IanitorTheme.TextDim
    $now = Format-LhmValue $S.Type $S.Value
    $nowC = $IanitorTheme.Text; $maxC = $dim
    if ($S.Type -eq 'Temperature' -and (Test-HwTempIsReading $Kind $S.Name)) {
        if ($null -ne $S.Value) { $nowC = Get-HwTempColor $Kind $S.Value }
        if ($null -ne $S.Max -and (Get-HwTempColor $Kind $S.Max) -eq $IanitorTheme.Bad) { $maxC = $IanitorTheme.Bad }
    }
    return @{ Cells = @($S.Name, @{ T = $now; C = $nowC }, @{ T = (Format-LhmValue $S.Type $S.Min); C = $dim }, @{ T = (Format-LhmValue $S.Type $S.Max); C = $maxC }) }
}

function Build-HwMemory {
    $M = $script:HwModel; $m2 = $M.Memory
    $pg = New-HwPage 'Memory'
    $sub = ''; if ($m2 -and $m2.Type) { $sub = $m2.Type + $(if ($m2.Speed) { ', ' + $m2.Speed + ' MT/s' } else { '' }) }
    Add-HwHeader $pg ((Format-HwBytes $m2.TotalBytes -Binary) + ' memory') $sub
    Add-HwItem $pg (New-HwFactGrid (Get-HwMemoryFacts $m2) 'memory') -Wide -Gap 18
    [void](Add-HwSection $pg 'memory' $(if ($m2.Type -like 'LP*') { 'Memory chips' } else { 'Memory modules' }))
    $g = New-HwGrid -Head -Cols @(@{ Head = 'Slot'; W = 190 }, @{ Head = 'Size'; W = 80 }, @{ Head = 'Type'; W = 120 }, @{ Head = 'Maker and part'; W = 0 })
    $rows = @()
    foreach ($s in $m2.Sticks) {
        $rows += @{ Cells = @($(if ($s.Slot) { $s.Slot } else { '-' }), (Format-HwBytes $s.Bytes -Binary), ($(if ($s.Type) { $s.Type } else { '-' }) + $(if ($s.Speed) { '-' + $s.Speed } else { '' })), ((@($s.Maker, $s.Part, $s.Form) | Where-Object { $_ }) -join ', ')) }
    }
    if ($rows.Count -eq 0) { $rows = @(@{ Note = $true; Cells = @('The memory sticks are not listed by this machine (SMBIOS gives no memory devices).') }) }
    [void](Set-HwGridRows $g $rows)
    Add-HwItem $pg $g -Wide -Gap 18
    Add-HwLiveSensors $pg 'memory'
    Add-HwPageButtons $pg 'Memory'
}

function Add-HwPageButtons($Pg, [string]$Name) {
    $bR = New-HwButton 'Refresh' 'refresh'; $bR.Add_Click({ Invoke-HwRefresh })
    $bC = New-HwButton 'Copy as text' 'copy'; $bC.Add_Click({ param($s, $e) Copy-HwReport $script:HwCurrent })
    $bH = New-HwButton 'Copy, details hidden' 'copy'; $bH.Add_Click({ param($s, $e) Copy-HwReport $script:HwCurrent -Hidden })
    Add-HwButtonRow $Pg @($bR, $bC, $bH)
}

function Build-HwBoard {
    $b = $script:HwModel.Board
    $pg = New-HwPage 'Motherboard'
    $t = (@($b.Maker, $(if ($b.Friendly) { $b.Friendly } else { $b.Model })) | Where-Object { $_ }) -join ' '
    if (-not $t) { $t = 'Motherboard' }
    $sub = (@($b.Firmware, $(if ($null -ne $b.SecureBoot) { if ($b.SecureBoot) { 'Secure Boot on' } else { 'Secure Boot off' } })) | Where-Object { $_ }) -join ', '
    Add-HwHeader $pg $t $sub
    Add-HwItem $pg (New-HwFactGrid (Get-HwBoardFacts $b) 'board') -Wide -Gap 18
    if ($script:HwModel.Batteries.Count) {
        [void](Add-HwSection $pg 'battery' 'Battery')
        foreach ($x in $script:HwModel.Batteries) { Add-HwItem $pg (New-HwFactGrid (Get-HwBatteryFacts $x) 'battery') -Wide -Gap 16 }
    }
    Add-HwLiveSensors $pg 'board'
    Add-HwPageButtons $pg 'Motherboard'
}

function New-HwSbGrid($Rows, [string]$Icon) {
    # rows: @( @(label, text, colour or $null, sub or $null) ) -> a fact grid; a row with a sub line is 44 px high
    $g = New-HwGrid -Cols @(@{ W = 270; Key = $true }, @{ W = 0 })   # 270: "Windows Production PCA 2011" + icon fits
    $out = @(); $first = $true
    foreach ($r in $Rows) {
        # Wrap (finding 10, 3 Dec round): the Linux row's setup hint was cut off ("... in the firmware setup, or t...")
        $cell = @{ T = $r[1]; Wrap = $true }; if ($r[2]) { $cell.C = $r[2] }; if ($r[3]) { $cell.Sub = $r[3] }
        $bh = $(if ($r[3]) { 44 } else { 30 })
        $out += @{ Cells = @($r[0], $cell); Icon = $(if ($first) { $Icon } else { $null }); H = $bh; Base = $bh }
        $first = $false
    }
    $g.Tag.Wrap = $true
    [void](Set-HwGridRows $g $out)
    return $g
}

function Build-HwSecureBoot {
    # 730-737A (2 Dec 2026): which sticks this PC starts, from the firmware's own lists (read only)
    $S = $script:HwModel.SecureBootCheck
    $pg = New-HwPage 'SecureBoot'
    Add-HwHeader $pg 'Secure Boot' ('For experts. These are the firmware''s own lists.' + "`r`n" + 'Which boot USB sticks this PC will start, read from the firmware''s own lists (read only, nothing is changed).')
    $good = $IanitorTheme.Good; $bad = $IanitorTheme.Bad; $dim = $IanitorTheme.TextDim
    $yn = { param($v) if ($null -eq $v) { $dim } elseif ($v) { $good } else { $bad } }
    [void](Add-HwSection $pg 'shield' 'Sticks this PC starts')
    $rows = @(); foreach ($v in (Get-HwSbVerdict $S)) { $rows += , @($v[0], $v[1], $(if ($v[0] -eq 'A stick built by Ianitor') { $null } else { & $yn $v[2] }), $null) }
    Add-HwItem $pg (New-HwSbGrid $rows 'shield') -Wide -Gap 16
    [void](Add-HwSection $pg 'board' 'State')
    $mode = Get-HwSbMode $S
    $st = @(, @('Secure Boot', $mode[0], $(if ($mode[1]) { $IanitorTheme.Warn } else { $null }), $null))
    if ($S.Read) { $st += , @('Platform key (PK)', $(if (@($S.Pk).Count) { (@($S.Pk) | ForEach-Object { $_.Name }) -join ', ' } else { 'none (Setup Mode)' }), $null, 'the PC maker''s master key') }
    else { $st += , @('Firmware lists', $S.Why, $dim, $null) }
    Add-HwItem $pg (New-HwSbGrid $st 'board') -Wide -Gap 16
    if ($S.Read) {
        $pres = { param($list, $k) $h = @($list | Where-Object { $_.Key -eq $k.Key }) | Select-Object -First 1
            if ($h) { , @($k.Name, ('Present' + $(if ($h.ByName) { ' (by name)' } else { '' })), $good, $k.Use) } else { , @($k.Name, 'Not present', $bad, $k.Use) } }
        [void](Add-HwSection $pg 'key' 'Allowed (db)')
        $rows = @(); foreach ($k in @($script:HwSbKnown | Where-Object { $_.Key -notlike 'kek*' })) { $rows += , (& $pres $S.Db $k) }
        $other = @($S.Db | Where-Object { -not $_.Key } | ForEach-Object { $_.Name })
        if ($other.Count) { $rows += , @('Other', ($other -join ', '), $null, $null) }
        Add-HwItem $pg (New-HwSbGrid $rows 'key') -Wide -Gap 16
        [void](Add-HwSection $pg 'key' 'Key exchange (KEK)')
        $rows = @(); foreach ($k in @($script:HwSbKnown | Where-Object { $_.Key -like 'kek*' })) { $rows += , (& $pres $S.Kek $k) }
        $other = @($S.Kek | Where-Object { -not $_.Key } | ForEach-Object { $_.Name })
        if ($other.Count) { $rows += , @('Other', ($other -join ', '), $null, $null) }
        Add-HwItem $pg (New-HwSbGrid $rows 'key') -Wide -Gap 16
        [void](Add-HwSection $pg 'ban' 'Revoked (dbx)')
        $rows = @(, @('Windows Production PCA 2011', $(if ($S.Pca2011Revoked) { 'Revoked: 2011-signed Windows sticks are refused' } else { 'Not revoked' }), $(if ($S.Pca2011Revoked) { $bad } else { $good }), $null))
        $oc = @($S.DbxCerts | Where-Object { $_.Key -ne 'pca2011' } | ForEach-Object { $_.Name })
        if ($oc.Count) { $rows += , @('Other revoked certificates', ($oc -join ', '), $null, $null) }
        $rows += , @('Blocked files', ([string]$S.DbxHashes + ' hashes'), $null, 'single boot programs Microsoft has blocked')
        $nv = @($S.Svn | Where-Object { $_ }).Count
        if ($nv) { $rows += , @('Minimum boot manager versions (SVN)', ([string]$nv + ' entr' + $(if ($nv -eq 1) { 'y' } else { 'ies' })), $null, 'older Windows boot managers below these are refused (details in the saved report)') }
        Add-HwItem $pg (New-HwSbGrid $rows 'ban') -Wide -Gap 18
    }
    Add-HwPageButtons $pg 'SecureBoot'
}

function Build-HwGraphics {
    $gx = $script:HwModel.Graphics
    $pg = New-HwPage 'Graphics'
    $n = @($gx.Gpus).Count
    Add-HwHeader $pg 'Graphics' ([string]$n + ' adapter' + $(if ($n -ne 1) { 's' } else { '' }) + ', ' + @($gx.Displays).Count + ' display' + $(if (@($gx.Displays).Count -ne 1) { 's' } else { '' }))
    foreach ($a in $gx.Gpus) { Add-HwItem $pg (New-HwFactGrid (Get-HwGpuFacts $a) 'gpu') -Wide -Gap 16 }
    if (@($gx.Displays).Count) {
        [void](Add-HwSection $pg 'windows' 'Displays')
        $g = New-HwGrid -Head -Cols @(@{ Head = 'Display'; W = 190 }, @{ Head = 'Resolution'; W = 0 })
        [void](Set-HwGridRows $g @($gx.Displays | ForEach-Object { @{ Cells = @(($_.Name + $(if ($_.Primary) { ' (main)' } else { '' })), ([string]$_.W + ' x ' + [string]$_.H)) } }))
        Add-HwItem $pg $g -Wide -Gap 18
    }
    if ($script:HwModel.Monitors.Count) {
        [void](Add-HwSection $pg 'windows' 'Monitors')
        foreach ($x in $script:HwModel.Monitors) { Add-HwItem $pg (New-HwFactGrid (Get-HwMonitorFacts $x) 'windows') -Wide -Gap 16 }
    }
    Add-HwLiveSensors $pg 'gpu'
    Add-HwPageButtons $pg 'Graphics'
}

function Build-HwStorage {
    $M = $script:HwModel
    $pg = New-HwPage 'Storage'
    $n = @($M.Storage).Count
    Add-HwHeader $pg 'Storage' ([string]$n + ' disk' + $(if ($n -ne 1) { 's' } else { '' }) + '. Health is read from Windows (SMART). More details and repairs are in Disks.')
    if (@($M.Windows).Count) {
        Add-HwItem $pg (New-HwFactGrid @(@($M.Windows | ForEach-Object { , @(('Windows on ' + $_.Drive), $_.Name) })) 'windows' 170) -Wide -Gap 16
    }
    foreach ($d in $M.Storage) {
        $g = New-HwFactGrid (Get-HwDiskFacts $d) 'storage'
        foreach ($r in $g.Tag.Rows) {
            if ($r.Cells[0] -eq 'Health') { $r.Cells[1] = @{ T = $r.Cells[1]; C = (Get-IanitorHealthColor $d.Health) } }
            if ($r.Cells[0] -eq 'Temperature' -and $null -ne $d.Temp) { $r.Cells[1] = @{ T = $r.Cells[1]; C = (Get-HwTempColor 'storage' $d.Temp) } }
        }
        Add-HwItem $pg $g -Wide -Gap 16
    }
    if ($n -eq 0) { Add-HwItem $pg (New-IanitorLabel -Text 'No disks found.' -Dim) -Wide -Gap 16 }
    Add-HwLiveSensors $pg 'storage'
    Add-HwPageButtons $pg 'Storage'
}

function Build-HwNetwork {
    $M = $script:HwModel
    $pg = New-HwPage 'Network'
    $n = @($M.Network).Count
    $con = @($M.Network | Where-Object { $_.Connected }).Count
    Add-HwHeader $pg 'Network' ([string]$n + ' adapter' + $(if ($n -ne 1) { 's' } else { '' }) + ', ' + $(if ($con) { [string]$con + ' connected' } else { 'none connected' }) + '. Wi-Fi is set up in Wi-Fi.')
    foreach ($a in $M.Network) { Add-HwItem $pg (New-HwFactGrid (Get-HwNicFacts $a) 'network') -Wide -Gap 16 }
    if ($n -eq 0) { Add-HwItem $pg (New-IanitorLabel -Text 'No network adapter found.' -Dim) -Wide -Gap 16 }
    Add-HwPageButtons $pg 'Network'
}

# ===========================================================================
# Sensors and stress
# ===========================================================================

$script:HwStress = @{ Hist = (New-Object System.Collections.ArrayList); Peak = $null; Clock = $null; Throttles = 0; Thermal = 0; WasLimited = $false; Result = '' }

function Build-HwSensors {
    $pg = New-HwPage 'Sensors'
    Add-HwHeader $pg 'Sensors and stress' 'Live temperatures, fan speeds, voltages and clock speeds, plus a CPU stress test. Basic temperatures need no driver. Detailed sensors need the PawnIO driver.'
    Add-HwItem $pg (New-HwStrip) -Wide -Gap 14
    $g = New-HwGrid -Head -Cols @(@{ Head = 'Sensor'; W = 0 }, @{ Head = 'Now'; W = 92; Right = $true; Mono = $true }, @{ Head = 'Min'; W = 92; Right = $true; Mono = $true; DropBelow = 440 }, @{ Head = 'Max'; W = 92; Right = $true; Mono = $true })
    $pg.Grid = $g
    $card = New-HwStressCard
    $pg.Card = $card
    Add-HwItem $pg $g -Right $card -RightW 370 -Gap 10
    $note = New-IanitorLabel -Text '' -Dim; $note.Font = $script:HwFontSmall
    $pg.Note = $note
    Add-HwItem $pg $note -Wide -Gap 12
    $bR = New-HwButton 'Refresh' 'refresh'; $bR.Add_Click({ Invoke-HwRefresh })
    $bC = New-HwButton 'Copy as text' 'copy'; $bC.Add_Click({ Copy-HwReport 'Sensors' })
    $bH = New-HwButton 'Copy, details hidden' 'copy'; $bH.Add_Click({ Copy-HwReport 'Sensors' -Hidden })
    Add-HwButtonRow $pg @($bR, $bC, $bH)
    $cr = New-IanitorCredit -Text 'Detailed sensors: LibreHardwareMonitorLib 0.9.6 (MPL-2.0, github.com/LibreHardwareMonitor) with the PawnIO driver (GPL-2.0, pawnio.eu). Thermal zones: ACPI via Windows. Disk temperatures: SMART. Stress: user-mode worker threads.'
    Add-HwItem $pg $cr -Wide -Gap 16
    Update-HwSensorRows
}

function Update-HwSensorRows {
    $pg = $script:HwPages['Sensors']; if (-not $pg) { return }
    $rows = @(); $ready = ($script:HwSample -or (Get-HwDriverState).Code -eq 'Ready')
    foreach ($grp in @($script:HwSnap)) {
        $rows += @{ Group = $true; Cells = @($grp.Name); Icon = $grp.Kind; H = 30 }
        foreach ($s in $grp.Sensors) { $rows += (ConvertTo-HwSensorRow $s $grp.Kind) }
    }
    if (-not $script:HwSample) {
        $acpi = @($script:HwAcpi)
        if ($acpi.Count) {
            $rows += @{ Group = $true; Cells = @('Thermal zones (ACPI, no driver)'); Icon = 'temp'; H = 30 }
            foreach ($z in $acpi) { $rows += @{ Cells = @(($z.Zone -replace '^\\_TZ\.', 'Thermal zone '), @{ T = (Format-HwTemp $z.TempC); C = (Get-HwTempColor 'cpu' $z.TempC) }, @{ T = '-'; C = $IanitorTheme.TextDim }, @{ T = '-'; C = $IanitorTheme.TextDim }) } }
        }
        if (-not (@($script:HwSnap) | Where-Object { $_.Kind -eq 'storage' })) {
            $dt = @($script:HwModel.Storage | Where-Object { $null -ne $_.Temp })
            if ($dt.Count) {
                $rows += @{ Group = $true; Cells = @('Disks (SMART, no driver)'); Icon = 'storage'; H = 30 }
                foreach ($d in $dt) { $rows += @{ Cells = @($(if ($d.Name) { $d.Name } else { $d.Kind }), @{ T = (Format-HwTemp $d.Temp); C = (Get-HwTempColor 'storage' $d.Temp) }, @{ T = '-'; C = $IanitorTheme.TextDim }, @{ T = $(if ($d.TempMax) { Format-HwTemp $d.TempMax } else { '-' }); C = $IanitorTheme.TextDim }) } }
            }
        }
    }
    if ($rows.Count -eq 0) {
        $rows = @(@{ Note = $true; H = 48; Cells = @('No sensor can be read here. In a virtual machine this is normal: Hyper-V has no temperature or fan sensors.') })
    }
    $note = ''
    if (-not $ready) { $note = 'Storage temperatures still show without the driver: they come from SMART. Thermal zones come from the firmware (ACPI) through Windows.' }
    if ($pg.Note.Text -ne $note) { $pg.Note.Text = $note; $pg.Note.Visible = [bool]$note }
    [void](Set-HwGridRows $pg.Grid $rows)
    Update-HwLayout 'Sensors'
}

function New-HwStressCard {
    $p = New-Object System.Windows.Forms.Panel
    $p.BackColor = $IanitorTheme.SlateRise; Set-HwDoubleBuffer $p
    $p.Add_Paint({ param($s, $e) $pen = New-Object System.Drawing.Pen($IanitorTheme.Line, 1); $e.Graphics.DrawRectangle($pen, 0, 0, ($s.Width - 1), ($s.Height - 1)); $pen.Dispose() })
    $head = New-Object System.Windows.Forms.FlowLayoutPanel; $head.AutoSize = $true; $head.AutoSizeMode = 'GrowAndShrink'; $head.WrapContents = $false; $head.BackColor = $IanitorTheme.SlateRise
    $pb = New-Object System.Windows.Forms.PictureBox; $pb.Size = New-Object System.Drawing.Size(18, 18); $pb.Image = Get-HwIconImg 'flame' 18
    $pb.Margin = New-Object System.Windows.Forms.Padding(0, 3, 8, 0)
    $hl = New-IanitorLabel -Text 'CPU stress test' -Heading; $hl.ForeColor = $IanitorTheme.Amber; $hl.Margin = New-Object System.Windows.Forms.Padding(0, 2, 0, 0)
    $head.Controls.Add($pb); $head.Controls.Add($hl)
    $stat = New-IanitorLabel -Text ('Idle. Loads all ' + [Environment]::ProcessorCount + ' threads when started.') -Dim
    $graph = New-Object System.Windows.Forms.Panel; $graph.Height = 130; $graph.BackColor = $IanitorTheme.SlateDark; Set-HwDoubleBuffer $graph
    $graph.Add_Paint({ param($s, $e) Invoke-HwGraphPaint $s $e.Graphics })
    $graph.Add_Resize({ param($s, $e) $s.Invalidate() })
    $facts = New-HwGrid -Cols @(@{ W = 140; Key = $true }, @{ W = 0; Right = $true; Mono = $true }) -RowH 28
    $bf = New-Object System.Windows.Forms.FlowLayoutPanel; $bf.AutoSize = $true; $bf.AutoSizeMode = 'GrowAndShrink'; $bf.WrapContents = $true; $bf.BackColor = $IanitorTheme.SlateRise
    $bStart = New-HwButton 'Start stress test' 'flame' -Amber -Width 170; $bStart.Add_Click({ Start-HwStress })
    $bStop = New-HwButton 'Stop' '' -Width 80; $bStop.Add_Click({ Stop-HwStress })
    $bSave = New-HwButton 'Save report...' 'save' -Width 140; $bSave.Add_Click({ Save-HwReport 'Sensors' })
    foreach ($b in @($bStart, $bStop, $bSave)) { $b.Margin = New-Object System.Windows.Forms.Padding(0, 0, 8, 6); $bf.Controls.Add($b) }
    $info = New-IanitorLabel -Text 'Stop any time. It stops by itself after 10 minutes, or when the CPU reaches 100 C. Closing the window stops it too.' -Dim; $info.Font = $script:HwFontSmall
    $p.Controls.AddRange(@($head, $stat, $graph, $facts, $bf, $info))
    $p.Tag = @{ Kind = 'card'; Head = $head; Stat = $stat; Graph = $graph; Facts = $facts; Buttons = $bf; Info = $info; Start = $bStart; Stop = $bStop; Save = $bSave }
    Set-HwButtonOn $bStop $false
    return $p
}

function Update-HwStressCardLayout($P) {
    $t = $P.Tag; $w = $P.Width - 28; $x = 14; $y = 12
    $t.Head.Location = New-Object System.Drawing.Point($x, $y); $y += $t.Head.GetPreferredSize([System.Drawing.Size]::Empty).Height + 6
    $t.Stat.MaximumSize = New-Object System.Drawing.Size($w, 0); $t.Stat.Location = New-Object System.Drawing.Point($x, $y); $y += $t.Stat.Height + 8
    $t.Graph.Width = $w; $t.Graph.Location = New-Object System.Drawing.Point($x, $y); $y += $t.Graph.Height + 8
    $t.Facts.Width = $w; $t.Facts.Location = New-Object System.Drawing.Point($x, $y); $y += $t.Facts.Height + 12
    $t.Buttons.MaximumSize = New-Object System.Drawing.Size($w, 0); $t.Buttons.Location = New-Object System.Drawing.Point($x, $y); $y += $t.Buttons.Height + 4
    $t.Info.MaximumSize = New-Object System.Drawing.Size($w, 0); $t.Info.Location = New-Object System.Drawing.Point($x, $y); $y += $t.Info.Height + 12
    $P.Height = $y
}

function Invoke-HwGraphPaint($Panel, $G) {
    $G.SmoothingMode = 'AntiAlias'
    $w = $Panel.ClientSize.Width; $h = $Panel.ClientSize.Height
    $pen = New-Object System.Drawing.Pen($IanitorTheme.Line, 1); $G.DrawRectangle($pen, 0, 0, ($w - 1), ($h - 1)); $pen.Dispose()
    $pts = @($script:HwStress.Hist)
    if ($pts.Count -lt 2) {
        # a test ran (or runs) and gave no temperature point: there is no CPU sensor here (Hyper-V, VM 2 Dec 10:18)
        $ran = [bool]$script:HwStress.Result
        if (-not $ran -and (Test-IanitorStressing) -and $script:SnStress.Started) { $ran = ((Get-Date) - $script:SnStress.Started).TotalSeconds -gt 4 }
        $msg = $(if (-not $ran -and ((Get-HwDriverState).Code -eq 'Ready' -or @($script:HwAcpi).Count)) { 'The CPU temperature graph appears here while the test runs.' } else { 'No CPU temperature is available (no sensor), but the test still loads the CPU.' })
        [System.Windows.Forms.TextRenderer]::DrawText($G, $msg, $script:HwFontSmall, (New-Object System.Drawing.Rectangle(10, 0, ($w - 20), $h)), $IanitorTheme.TextDim, $script:HwFlagsC)
        return
    }
    $lo = 30.0; $hi = 100.0
    foreach ($v in $pts) { if ($v - 5 -lt $lo) { $lo = $v - 5 }; if ($v + 5 -gt $hi) { $hi = $v + 5 } }
    $top = 8; $bot = $h - 20
    $Y = { param($v) [single]($bot - ($v - $lo) / ($hi - $lo) * ($bot - $top)) }
    $red = New-Object System.Drawing.Pen($IanitorTheme.Bad, 1); $red.DashStyle = 'Dash'
    $y90 = & $Y 90.0; $G.DrawLine($red, 0, $y90, $w, $y90); $red.Dispose()
    [System.Windows.Forms.TextRenderer]::DrawText($G, '90 C', $script:HwFontSmall, (New-Object System.Drawing.Rectangle(($w - 60), ([int]$y90 - 18), 54, 16)), $IanitorTheme.Bad, $script:HwFlagsR)
    $arr = New-Object 'System.Drawing.PointF[]' $pts.Count
    for ($i = 0; $i -lt $pts.Count; $i++) { $arr[$i] = New-Object System.Drawing.PointF([single](2 + $i * ($w - 4) / ($pts.Count - 1)), (& $Y ([double]$pts[$i]))) }
    $ap = New-Object System.Drawing.Pen($IanitorTheme.Amber, 2); $G.DrawLines($ap, $arr); $ap.Dispose()
    [System.Windows.Forms.TextRenderer]::DrawText($G, 'start', $script:HwFontSmall, (New-Object System.Drawing.Rectangle(6, ($h - 18), 60, 16)), $IanitorTheme.TextDim, $script:HwFlagsL)
    [System.Windows.Forms.TextRenderer]::DrawText($G, 'now', $script:HwFontSmall, (New-Object System.Drawing.Rectangle(($w - 66), ($h - 18), 60, 16)), $IanitorTheme.TextDim, $script:HwFlagsR)
}

function Get-HwCpuTempNow {
    $pk = $null
    if (Get-Command Get-LhmCpuPeak -ErrorAction SilentlyContinue) { $pk = Get-LhmCpuPeak $script:HwSnap }
    if ($null -eq $pk) { foreach ($z in @($script:HwAcpi)) { if ($null -eq $pk -or $z.TempC -gt $pk) { $pk = $z.TempC } } }
    return $pk
}

function Start-HwStress {
    if ($script:HwSample -or $script:HwRender) { return }
    if (Test-IanitorStressing) { return }
    $st = $script:HwStress
    $st.Hist.Clear(); $st.Peak = $null; $st.Clock = $null; $st.Throttles = 0; $st.Thermal = 0; $st.WasLimited = $false; $st.Result = ''
    Start-IanitorStress
    $t = $script:HwPages['Sensors'].Card.Tag
    Set-HwButtonOn $t.Start $false; Set-HwButtonOn $t.Stop $true -Amber
    $t.Stat.ForeColor = $IanitorTheme.Warn; $t.Stat.Text = 'Starting ...'
    $script:HwTimer.Interval = 1000
    Update-HwStressBadge
}

function Update-HwStressBadge {
    # 292: a running stress test shows on every page: the Sensors entry in the side bar and the window title say so
    $on = (Test-IanitorStressing)
    $b = $script:HwNavButtons['Sensors']
    if ($b) {
        if ($on) { $b.Text = '  Stress test running'; $b.ForeColor = $IanitorTheme.Warn; $b.Image = Get-HwIconImg 'flame' 18 $IanitorTheme.Warn }
        else {
            $b.Text = '  ' + $script:HwNavText['Sensors']
            $sel = ($script:HwCurrent -eq 'Sensors')
            $b.ForeColor = $(if ($sel) { $IanitorTheme.Text } else { $IanitorTheme.TextDim })
            $b.Image = Get-HwIconImg $script:HwNavIcon['Sensors'] 18 $(if ($sel) { $IanitorTheme.Amber } else { $IanitorTheme.TextDim })
        }
    }
    if ($script:HwForm -and $script:HwCurrent) {
        $script:HwForm.Text = 'Ianitor - Hardware - ' + $script:HwNavText[$script:HwCurrent] + $(if ($on) { '  [Stress test is running]' } else { '' })
    }
}

function Stop-HwStress {
    # $Why: '' when the user pressed Stop; else why the test stopped by itself (292: time or temperature limit)
    param([string]$Why = '')
    if (-not (Test-IanitorStressing)) { return }
    $el = [int]((Get-Date) - $script:SnStress.Started).TotalSeconds
    $n = $script:SnStress.Count
    Stop-IanitorStress
    $st = $script:HwStress
    $st.Result = 'Stress test: ' + $n + ' threads for ' + (Format-HwSpan $el) + '. Peak CPU temperature: ' + $(if ($null -ne $st.Peak) { Format-HwTemp $st.Peak } else { 'Not available' }) +
                 '. Throttling: ' + (Get-HwThrottleWords) + '.'
    $t = $script:HwPages['Sensors'].Card.Tag
    Set-HwButtonOn $t.Start $true -Amber; Set-HwButtonOn $t.Stop $false
    $t.Stat.ForeColor = $IanitorTheme.TextDim; $t.Stat.Text = 'Stopped after ' + (Format-HwSpan $el) + '.' + $(if ($null -ne $st.Peak) { ' Peak was ' + (Format-HwTemp $st.Peak) + '.' } else { '' })
    if ($Why) { $st.Result += ' ' + $Why; $t.Stat.ForeColor = $IanitorTheme.Bad; $t.Stat.Text = $Why + ' ' + $t.Stat.Text }
    Update-HwStressFacts
    $script:HwTimer.Interval = 2000
    Update-HwStressBadge
    if ($Why) { Show-HwPage 'Sensors'; [void][System.Windows.Forms.MessageBox]::Show($script:HwForm, $Why, 'Stress test stopped') }
}

function Format-HwSpan([int]$S) { if ($S -ge 60) { return ([string][int][Math]::Floor($S / 60) + ' min ' + ($S % 60) + ' s') }; return ([string]$S + ' s') }

function Get-HwThrottleWords {
    $st = $script:HwStress
    if ($script:HwSample) { return 'Yes, 3 times (thermal)' }
    if (-not $script:HwPerf -or $null -eq $script:HwPerf.LimitPct) { return 'Not available' }
    if ($st.Throttles -eq 0) { return 'None' }
    $why = $(if ($st.Thermal -ge [Math]::Ceiling($st.Throttles / 2.0)) { 'thermal' } else { 'power or firmware limit' })
    return ('Yes, ' + $st.Throttles + ' time' + $(if ($st.Throttles -ne 1) { 's' } else { '' }) + ' (' + $why + ')')
}

function Update-HwStressTick {
    # called by the timer while the test runs: one point on the line, the peak, the clock and throttle events
    $st = $script:HwStress
    $pk = Get-HwCpuTempNow
    if ($null -ne $pk) { [void]$st.Hist.Add([double]$pk); while ($st.Hist.Count -gt 240) { $st.Hist.RemoveAt(0) }; if ($null -eq $st.Peak -or $pk -gt $st.Peak) { $st.Peak = $pk } }
    $ck = Get-HwSnapPick $script:HwSnap 'Clock' @('Core #') -Max
    if ($null -eq $ck -and $script:HwPerf -and $script:HwPerf.ClockMhz) { $ck = $script:HwPerf.ClockMhz }
    if ($null -ne $ck) { $st.Clock = $ck }
    $lim = $(if ($script:HwPerf) { $script:HwPerf.LimitPct } else { $null })
    if ($null -ne $lim) {
        $now = ($lim -lt 100)
        if ($now -and -not $st.WasLimited) { $st.Throttles++; if ($null -ne $pk -and $pk -ge 90) { $st.Thermal++ } }
        $st.WasLimited = $now
    }
    $el = [int]((Get-Date) - $script:SnStress.Started).TotalSeconds
    $t = $script:HwPages['Sensors'].Card.Tag
    $t.Stat.ForeColor = $IanitorTheme.Warn; $t.Stat.Text = (Format-IanitorStressStatus -Threads $script:SnStress.Count -Seconds $el)
    $t.Graph.Invalidate()
    Update-HwStressFacts
    $why = Get-IanitorStressLimit $pk      # 292: 10 minutes, or 100 C
    if ($why) { Stop-HwStress -Why $why }
}

function Update-HwStressFacts {
    $pg = $script:HwPages['Sensors']; if (-not $pg) { return }
    $t = $pg.Card.Tag; $st = $script:HwStress; $dim = $IanitorTheme.TextDim
    $now = Get-HwCpuTempNow
    $tw = Get-HwThrottleWords
    $rows = @(
        @{ Cells = @($(if ($script:HwSample -or (Get-HwSnapPick $script:HwSnap 'Temperature' @('.'))) { 'Package now' } else { 'Thermal zone now' }), $(if ($null -ne $now) { @{ T = (Format-HwTemp $now); C = (Get-HwTempColor 'cpu' $now) } } else { @{ T = 'Not available'; C = $dim } })); Icon = 'temp' },
        @{ Cells = @('Peak', $(if ($null -ne $st.Peak) { @{ T = (Format-HwTemp $st.Peak); C = (Get-HwTempColor 'cpu' $st.Peak) } } else { @{ T = '-'; C = $dim } })) },
        @{ Cells = @('Clock under load', $(if ($null -ne $st.Clock) { Format-HwMhz $st.Clock } else { @{ T = '-'; C = $dim } })) },
        @{ Cells = @('Throttling', @{ T = $tw; C = $(if ($tw -like 'Yes*') { $IanitorTheme.Warn } elseif ($tw -eq 'None') { $IanitorTheme.Good } else { $dim }) }) })
    if (Set-HwGridRows $t.Facts $rows) { Update-HwStressCardLayout $pg.Card; Update-HwLayout 'Sensors' }
}

# ===========================================================================
# Report, refresh, live updates
# ===========================================================================

function Get-HwReportText {
    $o = Get-HwDriverState
    $txt = Format-HwReport -M $script:HwModel -Snap $script:HwSnap -DriverLine $o.Text -Bars $script:HwBars
    if ($script:HwStress.Result) { $txt += "`r`n" + $script:HwStress.Result + "`r`n" }
    if (@($script:HwAcpi).Count) {
        $txt += "`r`nThermal zones (ACPI, no driver):`r`n"
        foreach ($z in $script:HwAcpi) { $txt += ('   ' + $z.Zone + ': ' + (Format-HwTemp $z.TempC) + "`r`n") }
    }
    return $txt
}

function Copy-HwReport([string]$PageName, [switch]$Hidden) {
    if ($Hidden) { $r = Copy-IanitorMasked -Text (Get-HwReportText); Set-HwStatus $PageName $r.Text $(if ($r.Ok) { $IanitorTheme.Good } else { $IanitorTheme.Warn }); return }
    if (Set-IanitorClipboard -Text (Get-HwReportText)) { Set-HwStatus $PageName 'Report copied.' $IanitorTheme.Good }
    else { Set-HwStatus $PageName 'Copying failed (no clipboard here). Use Save instead.' $IanitorTheme.Warn }
}

function Save-HwReport([string]$PageName) {
    # to <stick>\ianitorpe\reports\ when the stick is there; else a Save dialog (the stand-alone tool on Windows)
    $name = 'hardware-' + (Get-Date).ToString('yyyyMMdd-HHmm', $script:HwIc) + '.txt'
    $file = $null
    $stick = Get-HwStickRoot
    if ($stick) {
        $dir = Join-Path $stick 'ianitorpe\reports'
        try { if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }; $file = Join-Path $dir $name } catch { $file = $null }
    }
    if (-not $file) {
        $dlg = New-Object System.Windows.Forms.SaveFileDialog
        $dlg.FileName = $name; $dlg.Filter = 'Text file (*.txt)|*.txt'
        if ($dlg.ShowDialog($script:HwForm) -ne 'OK') { return }
        $file = $dlg.FileName
    }
    try { (Get-HwReportText) | Out-File -FilePath $file -Encoding UTF8; Set-HwStatus $PageName ('Report saved: ' + $file) $IanitorTheme.Good }
    catch { Set-HwStatus $PageName ('Could not save the report: ' + $_.Exception.Message + '. Choose another place.') $IanitorTheme.Bad }
}

function Invoke-HwRefresh {
    # re-read the model and rebuild the pages (the stress test keeps running)
    $cur = $script:HwCurrent
    $script:HwForm.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    try { $script:HwModel = $(if ($script:HwSample) { Get-HwSampleModel } else { Get-HwModel }) } catch {}
    $script:HwForm.Cursor = [System.Windows.Forms.Cursors]::Default
    Build-HwAllPages
    Show-HwPage $cur
    Set-HwStatus $cur ('Read again at ' + (Get-Date).ToString('HH:mm', $script:HwIc) + '.') $IanitorTheme.Good
}

function Update-HwLive {
    # one sensor pass: the snapshot (when the library is open), the thermal zones, the performance counters
    if ($script:HwSample) { return }
    $cur = $script:HwCurrent; $stress = Test-IanitorStressing
    # 289 (first step): the Network page shows no sensor, so it takes no snapshot (the slowest part of a pass)
    if ($script:LhmComputer -and ($cur -ne 'Network' -or $stress)) { try { $script:HwSnap = @(Get-LhmSnapshot) } catch { $script:HwSnap = @() } }
    if ($cur -eq 'Sensors' -or $stress) { $script:HwAcpi = @(Get-AcpiTemps) }
    if ($cur -in @('Summary', 'Processor', 'Sensors') -or $stress) { $script:HwPerf = Get-HwCpuPerf }
}

function Update-HwVisible {
    switch ($script:HwCurrent) {
        'Summary'   { Update-HwSummaryRows }
        'Processor' { Update-HwCpuLive }
        'Sensors'   { Update-HwSensorRows; Update-HwStressFacts }
        default     { Update-HwKindSensors $script:HwCurrent }
    }
}

# ===========================================================================
# The window
# ===========================================================================

$script:HwForm = New-IanitorForm -Title 'Ianitor - Hardware' -Width 1060 -Height 720
$script:HwForm.MinimumSize = New-Object System.Drawing.Size(820, 560)
$script:HwForm.Add_MouseWheel({ param($s, $e) Send-HwWheel $e.Delta })

$script:HwContent = New-Object System.Windows.Forms.Panel
$script:HwContent.Dock = 'Fill'; $script:HwContent.BackColor = $IanitorTheme.Slate
$script:HwForm.Controls.Add($script:HwContent)

$nav = New-Object System.Windows.Forms.Panel
# nav 180 px (was 206; Erlend 2 Dec 2026: room to spare there; "Stress test running" still fits)
$nav.Dock = 'Left'; $nav.Width = 180; $nav.BackColor = $IanitorTheme.SlateDark
$nav.Add_Paint({ param($s, $e) $pen = New-Object System.Drawing.Pen($IanitorTheme.Line, 1); $e.Graphics.DrawLine($pen, ($s.Width - 1), 0, ($s.Width - 1), $s.Height); $pen.Dispose() })
$script:HwForm.Controls.Add($nav)
$script:HwContent.BringToFront()

$script:HwNavButtons = @{}
$y = 12
foreach ($k in $script:HwNavText.Keys) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = '  ' + $script:HwNavText[$k]; $b.Tag = $k     # two spaces: room between the icon and the word
    $b.Size = New-Object System.Drawing.Size(179, 40); $b.Location = New-Object System.Drawing.Point(0, $y)
    $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderSize = 0
    $b.FlatAppearance.MouseOverBackColor = $IanitorTheme.SlateSel; $b.FlatAppearance.MouseDownBackColor = $IanitorTheme.SlateRise
    $b.BackColor = $IanitorTheme.SlateDark; $b.ForeColor = $IanitorTheme.TextDim; $b.Font = $IanitorTheme.UiFont
    $b.TextAlign = 'MiddleLeft'; $b.ImageAlign = 'MiddleLeft'; $b.TextImageRelation = 'ImageBeforeText'
    $b.Padding = New-Object System.Windows.Forms.Padding(16, 0, 0, 0)
    $b.Image = Get-HwIconImg $script:HwNavIcon[$k] 18 $IanitorTheme.TextDim
    $b.Add_Click({ param($s, $e) Show-HwPage ([string]$s.Tag) })
    $b.Add_MouseWheel({ param($s, $e) Send-HwWheel $e.Delta })
    $b.Add_Paint({ param($s, $e)
        if ([string]$s.Tag -eq $script:HwCurrent) { $br = New-Object System.Drawing.SolidBrush($IanitorTheme.Amber); $e.Graphics.FillRectangle($br, 0, 0, 3, $s.Height); $br.Dispose() } })
    $nav.Controls.Add($b); $script:HwNavButtons[$k] = $b
    $y += 42
}
$closeBtn = New-HwButton 'Close' '' -Width 120
$closeBtn.Location = New-Object System.Drawing.Point(20, ($script:HwForm.ClientSize.Height - 50)); $closeBtn.Anchor = 'Bottom, Left'
$closeBtn.Add_Click({ $script:HwForm.Close() })
$nav.Controls.Add($closeBtn)

function Show-HwPage([string]$Name) {
    if (-not $script:HwPages.Contains($Name)) { return }
    $script:HwCurrent = $Name
    foreach ($k in $script:HwPages.Keys) { $script:HwPages[$k].Root.Visible = ($k -eq $Name) }
    foreach ($k in $script:HwNavButtons.Keys) {
        $b = $script:HwNavButtons[$k]
        if ($k -eq $Name) { $b.BackColor = $IanitorTheme.SlateRise; $b.ForeColor = $IanitorTheme.Text; $b.Image = Get-HwIconImg $script:HwNavIcon[$k] 18 $IanitorTheme.Amber }
        else { $b.BackColor = $IanitorTheme.SlateDark; $b.ForeColor = $IanitorTheme.TextDim; $b.Image = Get-HwIconImg $script:HwNavIcon[$k] 18 $IanitorTheme.TextDim }
        $b.Invalidate()
    }
    $script:HwForm.Text = 'Ianitor - Hardware - ' + $script:HwNavText[$Name]
    Update-HwStressBadge
    Update-HwVisible
    Update-HwStrips
    Update-HwLayout $Name
}

function Build-HwAllPages {
    foreach ($k in @($script:HwPages.Keys)) { $script:HwPages[$k].Root.Dispose() }
    $script:HwPages.Clear(); $script:HwStrips.Clear()
    Build-HwSummary; Build-HwProcessor; Build-HwMemory; Build-HwBoard; Build-HwSecureBoot; Build-HwGraphics; Build-HwStorage; Build-HwNetwork; Build-HwSensors
    if (Test-IanitorStressing) {
        $t = $script:HwPages['Sensors'].Card.Tag; Set-HwButtonOn $t.Start $false; Set-HwButtonOn $t.Stop $true -Amber
    }
    Update-HwStrips
    foreach ($k in $script:HwPages.Keys) { Update-HwLayout $k }
}

# ---- data ----
$script:HwSnap = @(); $script:HwAcpi = @(); $script:HwPerf = $null; $script:HwCurrent = $Page
if ($script:HwSample) {
    $script:HwModel = Get-HwSampleModel
    $script:HwSnap = Get-HwSampleSnapshot
    $script:HwStress.Peak = 87; $script:HwStress.Clock = 3400
    foreach ($v in @(52, 53, 60, 68, 74, 78, 80, 81, 82, 83, 83, 84, 84, 85, 86, 87, 85, 84, 84, 84)) { [void]$script:HwStress.Hist.Add([double]$v) }
} else {
    $script:HwModel = Get-HwModel
    if ($script:HwRender) {
        # a render never loads the library or installs the driver: it only looks whether the files are there
        $script:HwAcpi = @(Get-AcpiTemps); $script:HwPerf = Get-HwCpuPerf
        if (Get-Command Find-IanitorLhm -ErrorAction SilentlyContinue) {
            if (Find-IanitorLhm) { $script:LhmState = 'NeedDriver' } else { $script:LhmState = 'NoLib' }
            if ($RenderState) {
                $script:LhmState = $RenderState
                if ($RenderState -eq 'InstallFailed') { $script:LhmDetail = 'Windows refused it (signature check, render example).'; $script:LhmSetup = 'PawnIO_setup.exe' }
                if ($RenderState -eq 'LibFailed') { $script:LhmDetail = 'render example.' }
            }
        }
    }
}
Build-HwAllPages

if ($script:HwSample) {
    # the mockup's running test, for the render only
    $t = $script:HwPages['Sensors'].Card.Tag
    Set-HwButtonOn $t.Start $false; Set-HwButtonOn $t.Stop $true -Amber
    $t.Stat.ForeColor = $IanitorTheme.Warn; $t.Stat.Text = (Format-IanitorStressStatus -Threads 16 -Seconds 134)
    Update-HwStressFacts
}

# ---- the live timer (never in render modes: no library, no driver) ----
$script:HwTimer = New-Object System.Windows.Forms.Timer
$script:HwTimer.Interval = 300
$script:HwTimer.Add_Tick({
    if ($script:HwTimer.Interval -eq 300) { $script:HwTimer.Interval = 2000 }
    if (Get-Command Initialize-IanitorLhm -ErrorAction SilentlyContinue) {
        if ($script:LhmState -eq 'Unknown') {
            # 198A: in the PE the driver installs on its own when the tool opens (memory only); 199A: never on a normal Windows
            Initialize-IanitorLhm -AutoInstall:((Test-IanitorInPe) -and $script:LhmAutoInstallInPe)
            Update-HwStrips; Update-HwLayout $script:HwCurrent
        } elseif ($script:LhmState -eq 'Installing') {
            if (Update-IanitorLhmInstall) {
                # a lib that had already opened driverless keeps not seeing the driver: a fresh start is needed
                if ($script:HwWasOpen -and $script:LhmState -ne 'Ready' -and (Get-PawnIoVersion)) { $script:HwRestartNeeded = $true }
                Update-HwStrips; Update-HwLayout $script:HwCurrent
            }
        }
    }
    # 289 (first step): no sensor pass while the window is minimised, unless the stress test runs (its limits need it)
    if ($script:HwForm.WindowState -eq [System.Windows.Forms.FormWindowState]::Minimized -and -not (Test-IanitorStressing)) { return }
    Update-HwLive
    if (Test-IanitorStressing) { Update-HwStressTick }
    Update-HwVisible
})

$script:HwForm.Add_FormClosing({
    try { $script:HwTimer.Stop() } catch {}
    try { Stop-IanitorStress } catch {}
    if (Get-Command Close-IanitorLhm -ErrorAction SilentlyContinue) { try { Close-IanitorLhm } catch {} }
})

# an error in the window is logged and shown in a bar at its foot (seen on every page), never in .NET's own box
# (IanitorCommon.ps1)
Register-IanitorErrorCatch -Tool 'hardware' -Form $script:HwForm -RenderPng $(if ($RenderPng) { $RenderPng } elseif ($RenderAll) { Join-Path $RenderAll 'hardware' } else { '' })

if ($script:HwRender) {
    $script:HwForm.ShowInTaskbar = $false; $script:HwForm.Opacity = 0
    $script:HwForm.Add_Shown({
        $shots = @()
        if ($RenderAll) {
            if (-not (Test-Path -LiteralPath $RenderAll)) { [void](New-Item -ItemType Directory -Path $RenderAll -Force) }
            $pre = $(if ($script:HwSample) { 'hw-sample-' } else { 'hw-' })
            foreach ($k in $script:HwPages.Keys) { $shots += , @($k, (Join-Path $RenderAll ($pre + $k.ToLower() + '.png'))) }
        } else { $shots += , @($Page, $RenderPng) }
        foreach ($s in $shots) {
            Show-HwPage $s[0]; [System.Windows.Forms.Application]::DoEvents(); Update-HwLayout $s[0]; [System.Windows.Forms.Application]::DoEvents()
            # DrawToBitmap draws the whole window, title bar included: the bitmap takes the window's outer size
            $wd = $script:HwForm.Width; $ht = $script:HwForm.Height
            $bmp = New-Object System.Drawing.Bitmap($wd, $ht)
            $script:HwForm.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $wd, $ht)))
            $bmp.Save($s[1], [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
            # a page longer than the window: a second picture scrolled to the end
            $root = $script:HwPages[$s[0]].Root
            if ($root.DisplayRectangle.Height -gt $root.ClientSize.Height + 4) {
                $root.AutoScrollPosition = New-Object System.Drawing.Point(0, $root.DisplayRectangle.Height); [System.Windows.Forms.Application]::DoEvents()
                $bmp = New-Object System.Drawing.Bitmap($wd, $ht)
                $script:HwForm.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $wd, $ht)))
                $f2 = $s[1] -replace '\.png$', '-end.png'
                $bmp.Save($f2, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
                [Console]::WriteLine('wrote ' + $f2)
                $root.AutoScrollPosition = New-Object System.Drawing.Point(0, 0)
            }
            [Console]::WriteLine('wrote ' + $s[1])
        }
        $script:HwForm.Close()
    })
    [void]$script:HwForm.ShowDialog()
    return
}

Show-HwPage $Page
$script:HwForm.Add_Shown({ $script:HwTimer.Start(); if ($Stress) { Show-HwPage 'Sensors'; Start-HwStress } })

if ($SelfTest) {
    $script:HwSt = @{ Step = 0; Log = (New-Object System.Collections.ArrayList); File = $SelfTest }
    $script:HwStTimer = New-Object System.Windows.Forms.Timer
    $script:HwStTimer.Interval = 1500
    $script:HwStTimer.Add_Tick({
        $st = $script:HwSt; $st.Step++
        $pages = @($script:HwPages.Keys)
        try {
            if ($st.Step -le $pages.Count) {
                Show-HwPage $pages[$st.Step - 1]
                [void]$st.Log.Add(((Get-Date).ToString('HH:mm:ss') + ' page ' + $pages[$st.Step - 1] + ' shown, driver state: ' + (Get-HwDriverState).Code))
            } elseif ($st.Step -eq $pages.Count + 1) {
                Show-HwPage 'Sensors'; Start-HwStress
                [void]$st.Log.Add(((Get-Date).ToString('HH:mm:ss') + ' stress started: ' + (Test-IanitorStressing)))
            } elseif ($st.Step -eq $pages.Count + 5) {
                Stop-HwStress
                [void]$st.Log.Add(((Get-Date).ToString('HH:mm:ss') + ' ' + $script:HwStress.Result + ' Line points: ' + $script:HwStress.Hist.Count))
            } elseif ($st.Step -eq $pages.Count + 6) {
                $script:HwStTimer.Stop()
                $txt = 'Ianitor Hardware self-test' + "`r`n" + (($st.Log) -join "`r`n") + "`r`n`r`n" + (Get-HwReportText)
                $txt | Out-File -FilePath $st.File -Encoding UTF8
                $script:HwForm.Close()
            }
        } catch {
            [void]$st.Log.Add('ERROR at step ' + $st.Step + ': ' + $_.Exception.Message + ' ' + $_.ScriptStackTrace)
        }
    })
    $script:HwForm.Add_Shown({ $script:HwStTimer.Start() })
}
[void]$script:HwForm.ShowDialog()
