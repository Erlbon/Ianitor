<#
  ianitor-bios.ps1 - "BIOS settings" (Erlend, 27 Dec 2026): reads the settings of this PC's BIOS while the stick runs, and
  changes them, for stability or for speed. On the LiberNT stick only; IanitorBios.ps1 says why and does the reading.

  Two views: Tuning (suggestions for a goal) and All settings. Changes wait in the "New" column until Write. Write shows old and new, keeps a copy of the old values first, writes one
  setting at a time, stops at the first that fails, and then reads every setting again to compare. The first start after
  that shows whether the BIOS kept the values, and offers a test (the panel opens this window then).

  Modes:
    (none)            the window
    -Probe            list what it finds, to the console (reads only)
    -Sample           a made-up PC; nothing is ever written
    -RenderPng <f>    draw the window to a PNG and exit; -View says which part
  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1, IanitorCommon.ps1 and IanitorBios.ps1. ASCII only.
  Log: ianitor-bios-<time>.txt in Ianitor's log folder.
#>
[CmdletBinding()]
param([switch]$Probe, [switch]$Sample, [string]$RenderPng, [ValidateSet('Tuning', 'Settings', 'After')][string]$View = 'Tuning')

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\IanitorTheme.ps1"
. "$PSScriptRoot\IanitorCommon.ps1"
. "$PSScriptRoot\IanitorDiskShared.ps1"
. "$PSScriptRoot\IanitorUefiVars.ps1"
. "$PSScriptRoot\IanitorUefiWrite.ps1"
. "$PSScriptRoot\IanitorBios.ps1"

$Pc = $(if ($Sample) { @{ Name = 'Made-up PC'; Bios = '1.0' } } else { Get-BsPc })
$Block = $(if ($Sample) { '' } else { Get-BsBlock })

if ($Probe) {
    'BIOS settings: ' + $Pc.Name + ', BIOS ' + $Pc.Bios
    if ($Block) { $Block; return }
    $list = @(Get-BsSample)
    if (-not $Sample) {
        $r = Receive-BsTool (Start-BsTool (Get-BsListArguments))
        if ($r.Error) { 'not read: ' + $r.Error; return }
        $list = @(ConvertFrom-BsList $r.Data)
    }
    '{0} settings, {1} can be changed' -f $list.Count, @($list | Where-Object { -not $_.Locked }).Count
    foreach ($s in $list) { '{0} | {1} | {2}{3}' -f $s.Menu, $s.Name, $s.Value, $(if ($s.Locked) { ' | ' + $s.Locked } else { '' }) }
    return
}

$LogFile = Join-Path (Get-IanitorLogDir -Ensure) ('ianitor-bios-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt')
function Write-BsLog([string]$Text) {
    try { Add-Content -LiteralPath $LogFile -Value ((Get-Date -Format 'HH:mm:ss') + ' ' + $Text) -Encoding UTF8 } catch { }
}
Write-BsLog ('BIOS settings: ' + $Pc.Name + ', BIOS ' + $Pc.Bios + $(if ($Sample) { ' (made-up PC: nothing is written)' }))

$script:Settings = @()     # from ConvertFrom-BsList
$script:New = @{}          # Id -> the new value that waits for Write
$script:Job = $null        # the running uefisettings.exe: @{ Run; Done; What; Clock }
$script:KeepDir = ''       # the folder picked for the copies when there is no stick
$script:Tab = 'Tuning'; $script:Goal = 'Speed'
$script:OldDisk = $(if ($Sample -or $Block) { $false } else { Test-BsOldDisk })
$script:Filling = $false   # the lists are being filled: their events are not the user's
# there after a write, gone after a restart (drive X: is in memory): the values are then not in use yet
$WroteMark = Join-Path $env:TEMP 'ianitor-bios-wrote.txt'

# ---------------------------------------------------------------- the window -----------------------------------------

$form = New-IanitorForm -Title 'Ianitor - BIOS settings' -Width 980 -Height 690
$form.MinimumSize = New-Object System.Drawing.Size(860, 600)

function New-BsIcon([string]$Kind, $Color, [int]$Size = 16) {
    $bmp = New-Object System.Drawing.Bitmap($Size, $Size)
    $g = [System.Drawing.Graphics]::FromImage($bmp); $g.SmoothingMode = 'AntiAlias'
    $g.ScaleTransform(($Size / 16.0), ($Size / 16.0))
    $pen = New-Object System.Drawing.Pen($Color, 1.6)
    switch ($Kind) {
        'warn'    { $g.DrawLine($pen, 8, 2, 15, 14); $g.DrawLine($pen, 15, 14, 1, 14); $g.DrawLine($pen, 1, 14, 8, 2); $g.DrawLine($pen, 8, 6, 8, 10); $g.DrawLine($pen, 8, 11.6, 8, 12.4) }
        'apply'   { $g.DrawLine($pen, 2.5, 8.5, 6.5, 12.5); $g.DrawLine($pen, 6.5, 12.5, 13.5, 3.5) }
        'undo'    { $g.DrawArc($pen, 4, 4, 10, 8, 180, 200); $g.DrawLine($pen, 4, 8, 2, 5); $g.DrawLine($pen, 4, 8, 7, 6) }
        'restore' { $g.DrawArc($pen, 3, 3, 10, 10, 200, 280); $g.DrawLine($pen, 3, 3, 3.5, 7); $g.DrawLine($pen, 3.5, 7, 7.5, 6.5) }
        'save'    { $g.DrawRectangle($pen, 2, 2, 12, 12); $g.DrawRectangle($pen, 5, 2, 6, 4); $g.DrawRectangle($pen, 4.5, 9, 7, 5) }
        'read'    { $g.DrawArc($pen, 3, 3, 10, 10, 30, 290); $g.DrawLine($pen, 13, 11, 13.5, 7); $g.DrawLine($pen, 13, 11, 9.5, 10.5) }
        'factory' { $g.DrawRectangle($pen, 4, 4, 8, 8); foreach ($v in 6, 10) { $g.DrawLine($pen, $v, 1, $v, 4); $g.DrawLine($pen, $v, 12, $v, 15); $g.DrawLine($pen, 1, $v, 4, $v); $g.DrawLine($pen, 12, $v, 15, $v) } }
        'tune'    { foreach ($r in @(4, 10), @(8, 5), @(12, 8)) { $g.DrawLine($pen, $r[0], 2, $r[0], 14); $g.DrawLine($pen, ($r[0] - 2), $r[1], ($r[0] + 2), $r[1]) } }
        'list'    { foreach ($v in 4, 8, 12) { $g.DrawLine($pen, 2, $v, 3.6, $v); $g.DrawLine($pen, 6, $v, 14, $v) } }
        'speed'   { $g.DrawLine($pen, 9, 1.5, 4, 9); $g.DrawLine($pen, 4, 9, 11.5, 7); $g.DrawLine($pen, 11.5, 7, 6.5, 14.5) }
        'safe'    { $g.DrawLine($pen, 8, 1.5, 13.5, 4); $g.DrawLine($pen, 13.5, 4, 12.5, 10); $g.DrawLine($pen, 12.5, 10, 8, 14.5); $g.DrawLine($pen, 8, 14.5, 3.5, 10); $g.DrawLine($pen, 3.5, 10, 2.5, 4); $g.DrawLine($pen, 2.5, 4, 8, 1.5) }
        'cpu'     { $g.DrawRectangle($pen, 4, 4, 8, 8); $g.DrawRectangle($pen, 6.5, 6.5, 3, 3); foreach ($v in 6, 10) { $g.DrawLine($pen, $v, 1, $v, 4); $g.DrawLine($pen, $v, 12, $v, 15) } }
        'memory'  { $g.DrawRectangle($pen, 1, 5, 14, 6); foreach ($v in 4, 8, 12) { $g.DrawLine($pen, $v, 7, $v, 9); $g.DrawLine($pen, $v, 11, $v, 13.5) } }
    }
    $pen.Dispose(); $g.Dispose()
    return $bmp
}

function New-BsButton([string]$Text, [string]$Icon, [int]$Width, [scriptblock]$OnClick, [switch]$Amber) {
    $b = New-IanitorButton -Text $Text -Width $Width -Height 30
    $b.Tag = $Icon
    $b.ImageAlign = 'MiddleLeft'; $b.TextImageRelation = 'ImageBeforeText'
    $b.Padding = New-Object System.Windows.Forms.Padding(6, 0, 4, 0)
    Set-BsAmber $b ([bool]$Amber)
    $b.Add_Paint({
        # Windows puts the icon too low and against the word: both are drawn again where a greyed button has them
        param($s, $e)
        if (-not $s.Enabled) { return }
        $over = $s.ClientRectangle.Contains($s.PointToClient([System.Windows.Forms.Cursor]::Position))
        $face = $(if (-not $over) { $s.BackColor } elseif ([System.Windows.Forms.Control]::MouseButtons -eq 'Left') { $s.FlatAppearance.MouseDownBackColor } else { $s.FlatAppearance.MouseOverBackColor })
        $f = New-Object System.Drawing.SolidBrush($face); $e.Graphics.FillRectangle($f, 5, 5, ($s.Width - 10), ($s.Height - 10)); $f.Dispose()
        $e.Graphics.DrawImage($s.Image, (Get-IanitorGreyedRect $s).Left, [int](($s.Height - $s.Image.Height) / 2))
        [System.Windows.Forms.TextRenderer]::DrawText($e.Graphics, $s.Text, $s.Font, (Get-IanitorGreyedRect $s -Text), $s.ForeColor, ([System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, SingleLine, EndEllipsis'))
    })
    $b.Add_Click($OnClick)
    $form.Controls.Add($b)
    return $b
}

function Set-BsAmber($Button, [bool]$On) {
    # amber = the main button, or the chosen one of a pair
    $col = $(if ($On) { $IanitorTheme.Amber } else { $IanitorTheme.Text })
    $Button.ForeColor = $col; $Button.FlatAppearance.BorderColor = $(if ($On) { $col } else { $IanitorTheme.Line })
    $Button.Font = $(if ($On) { $IanitorTheme.UiFontBold } else { $IanitorTheme.UiFont })
    $Button.Image = New-BsIcon $Button.Tag $col
}

function New-BsWarning([string]$Text) {
    # amber, with its sign (docs\STYLE.md)
    $l = New-IanitorLabel -Text $Text; $l.AutoSize = $false; $l.Height = 38
    $l.ForeColor = $IanitorTheme.Warn
    $l.Tag = New-BsIcon 'warn' $IanitorTheme.Warn 18
    $l.Add_Paint({ param($s, $e) $e.Graphics.DrawImage($s.Tag, 2, 0) })
    $l.Padding = New-Object System.Windows.Forms.Padding(26, 0, 0, 0)
    return $l
}

function New-BsText([switch]$Dim, [switch]$Heading) {
    # labels get a fixed full width: LiberNT draws text a little wider than it measures it, so AutoSize cuts the last letter
    $l = New-IanitorLabel -Text '' -Dim:$Dim -Heading:$Heading; $l.AutoSize = $false; $l.AutoEllipsis = $true
    $form.Controls.Add($l)
    return $l
}

function Show-BsTick($G, [int]$X, [int]$Y, [bool]$On, [bool]$Free = $true) {
    # a tick box in the colours of the theme: Windows makes it white
    $b = New-Object System.Drawing.SolidBrush($IanitorTheme.SlateRise); $G.FillRectangle($b, $X, $Y, 14, 14); $b.Dispose()
    $pen = New-Object System.Drawing.Pen($(if ($On) { $IanitorTheme.Amber } elseif ($Free) { $IanitorTheme.TextDim } else { $IanitorTheme.Line }))
    $G.DrawRectangle($pen, $X, $Y, 14, 14)
    if ($On) {
        $was = $G.SmoothingMode; $G.SmoothingMode = 'AntiAlias'; $pen.Width = 2
        $G.DrawLine($pen, ($X + 3), ($Y + 7), ($X + 6), ($Y + 10.5)); $G.DrawLine($pen, ($X + 6), ($Y + 10.5), ($X + 11.5), ($Y + 3.5))
        $G.SmoothingMode = $was
    }
    $pen.Dispose()
}

$Ux = [Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly((New-Object Reflection.AssemblyName 'IanitorUx'), 'Run').DefineDynamicModule('IanitorUx').DefineType('Ux', 'Public, Class')
$m = $Ux.DefinePInvokeMethod('SetWindowTheme', 'uxtheme.dll', [Reflection.MethodAttributes]'Public, Static, PinvokeImpl', [Reflection.CallingConventions]::Standard,
    [int], [Type[]]@([IntPtr], [string], [IntPtr]), [Runtime.InteropServices.CallingConvention]::Winapi, [Runtime.InteropServices.CharSet]::Unicode)
$m.SetImplementationFlags('PreserveSig')
$Ux = $Ux.CreateType()
function Set-BsDarkParts($Control) {
    # the parts that Windows draws (scroll bar, arrow) follow the dark theme
    if ((Get-IanitorThemeName) -eq 'light') { return }
    $set = { param($s, $e) [void]$Ux::SetWindowTheme($s.Handle, $(if ($s -is [System.Windows.Forms.ComboBox]) { 'DarkMode_CFD' } else { 'DarkMode_Explorer' }), [IntPtr]::Zero) }
    if ($Control.IsHandleCreated) { & $set $Control }
    $Control.Add_HandleCreated($set)
}

function Show-BsLine($List, $E, [bool]$Amber) {
    # one line of a list, drawn here: Windows would mark the chosen one in its own blue
    if ($E.Index -lt 0) { return }
    $on = [bool]($E.State -band [System.Windows.Forms.DrawItemState]::Selected)
    $b = New-Object System.Drawing.SolidBrush($(if ($on) { $IanitorTheme.SlateSel } else { $IanitorTheme.SlateDark })); $E.Graphics.FillRectangle($b, $E.Bounds); $b.Dispose()
    $r = New-Object System.Drawing.Rectangle(($E.Bounds.X + 6), $E.Bounds.Y, ($E.Bounds.Width - 8), $E.Bounds.Height)
    [System.Windows.Forms.TextRenderer]::DrawText($E.Graphics, [string]$List.Items[$E.Index], $IanitorTheme.UiFont, $r,
        $(if ($on -or $Amber) { $IanitorTheme.Amber } else { $IanitorTheme.Text }), ([System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, EndEllipsis, NoPrefix'))
}

$RowHeight = 26
function Get-BsTableHeight($Table, [int]$Most) {
    # the header and the rows (Windows adds a line to each), but not more rows than this
    return 28 + ($RowHeight + 1) * [Math]::Min($Most, $Table.Items.Count)
}

function New-BsTable($Columns) {
    # a plain table to read; the first column is the wide one
    $t = New-Object System.Windows.Forms.ListView
    $t.View = 'Details'; $t.FullRowSelect = $true; $t.HideSelection = $false; $t.MultiSelect = $false; $t.HeaderStyle = 'Nonclickable'
    $t.BorderStyle = 'FixedSingle'; $t.BackColor = $IanitorTheme.SlateDark; $t.ForeColor = $IanitorTheme.Text; $t.Font = $IanitorTheme.UiFont
    foreach ($c in $Columns) { [void]$t.Columns.Add($c[0], $c[1]) }
    # the header is drawn here: Windows makes it white, also in the dark theme
    $t.OwnerDraw = $true
    $t.Add_DrawColumnHeader({
        param($s, $e)
        $b = New-Object System.Drawing.SolidBrush($IanitorTheme.SlateRise); $e.Graphics.FillRectangle($b, $e.Bounds); $b.Dispose()
        $r = New-Object System.Drawing.Rectangle(($e.Bounds.X + 5), $e.Bounds.Y, ($e.Bounds.Width - 6), $e.Bounds.Height)
        [System.Windows.Forms.TextRenderer]::DrawText($e.Graphics, $e.Header.Text, $IanitorTheme.UiFont, $r, $IanitorTheme.Text, ([System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, EndEllipsis'))
    })
    # so are the rows: Windows makes the chosen one white or bright blue. The empty picture sets their height.
    $t.SmallImageList = New-Object System.Windows.Forms.ImageList; $t.SmallImageList.ImageSize = New-Object System.Drawing.Size(1, $RowHeight)
    $t.Add_DrawSubItem({
        param($s, $e)
        $on = $e.Item.Selected
        $b = New-Object System.Drawing.SolidBrush($(if ($on) { $IanitorTheme.SlateSel } else { $IanitorTheme.SlateDark })); $e.Graphics.FillRectangle($b, $e.Bounds); $b.Dispose()
        $x = 5
        if ($e.ColumnIndex -eq 0) {
            if ($on -and $s.Focused) { $b = New-Object System.Drawing.SolidBrush($IanitorTheme.Amber); $e.Graphics.FillRectangle($b, $e.Bounds.X, $e.Bounds.Y, 2, $e.Bounds.Height); $b.Dispose() }
            if ($s.CheckBoxes) { Show-BsTick $e.Graphics ($e.Bounds.X + 5) ($e.Bounds.Y + [int](($e.Bounds.Height - 15) / 2)) $e.Item.Checked (-not $e.Item.Tag.Blocked); $x = 24 }
        }
        $r = New-Object System.Drawing.Rectangle(($e.Bounds.X + $x), $e.Bounds.Y, ($e.Bounds.Width - $x - 1), $e.Bounds.Height)
        $col = $(if ($on -and $e.Item.ForeColor -eq $s.ForeColor) { $IanitorTheme.Amber } else { $e.Item.ForeColor })
        [System.Windows.Forms.TextRenderer]::DrawText($e.Graphics, $e.SubItem.Text, $IanitorTheme.UiFont, $r, $col, ([System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, SingleLine, EndEllipsis, NoPrefix'))
    })
    Set-BsDarkParts $t
    return $t
}

$head = New-IanitorHeader -Text 'BIOS settings'; $form.Controls.Add($head)
$sub = New-IanitorLabel -Text ($Pc.Name + $(if ($Pc.Bios) { ', BIOS ' + $Pc.Bios })) -Dim; $form.Controls.Add($sub)
$warn = New-BsWarning ('A wrong BIOS setting can stop this PC from starting. Then the BIOS must be reset on the motherboard (battery or jumper).' +
    [Environment]::NewLine + 'Change only what you know, and change one thing at a time.')
$form.Controls.Add($warn)

$tuneTab = New-BsButton 'Tuning' 'tune' 120 { Set-BsView 'Tuning' }
$listTab = New-BsButton 'All settings' 'list' 140 { Set-BsView 'Settings' }

# Tuning: a goal, the suggestions for it, and the reason and the risk of the chosen one (4433A)
$speedBtn = New-BsButton 'Speed' 'speed' 110 { Set-BsGoal 'Speed' }
$safeBtn = New-BsButton 'Stability' 'safe' 124 { Set-BsGoal 'Stability' }
$goalLab = New-BsText -Dim; $goalLab.Text = 'Choose a goal. Then tick what you want to change. Nothing is ticked for you.'
$hints = New-BsTable @(@('Suggestion', 560), @('Now', 170), @('New', 190)); $hints.CheckBoxes = $true; $hints.ShowItemToolTips = $true; $form.Controls.Add($hints)

# All settings: the menus of the BIOS on the left, their settings beside them, the new value in the row itself (4430B, 4431A)
$findLab = New-IanitorLabel -Text 'Search'; $form.Controls.Add($findLab)
$find = New-Object System.Windows.Forms.TextBox; $find.BorderStyle = 'FixedSingle'; $find.Width = 260
$find.BackColor = $IanitorTheme.SlateRise; $find.ForeColor = $IanitorTheme.Text; $find.Font = $IanitorTheme.UiFont; $form.Controls.Add($find)
$all = New-Object System.Windows.Forms.CheckBox
$all.Text = ' Show locked settings too'; $all.AutoSize = $true; $all.ForeColor = $IanitorTheme.Text; $all.Font = $IanitorTheme.UiFont; $form.Controls.Add($all)
$all.Add_Paint({
    param($s, $e)
    $b = New-Object System.Drawing.SolidBrush($form.BackColor); $e.Graphics.FillRectangle($b, 0, 0, 15, $s.Height); $b.Dispose()
    Show-BsTick $e.Graphics 0 ([int](($s.Height - 15) / 2)) $s.Checked
})
$count = New-BsText -Dim
$menu = New-Object System.Windows.Forms.ListBox
$menu.BackColor = $IanitorTheme.SlateDark; $menu.ForeColor = $IanitorTheme.Text; $menu.Font = $IanitorTheme.UiFont; $menu.BorderStyle = 'FixedSingle'
$menu.IntegralHeight = $false; $menu.DrawMode = 'OwnerDrawFixed'; $menu.ItemHeight = 24
$menu.Add_DrawItem({ param($s, $e) Show-BsLine $s $e ($e.Index -ge 0 -and $s.Items[$e.Index] -like $WaitLine) })
$WaitLine = 'Not written yet (*)'   # the menu line with the changes that wait for Write; * = how many
Set-BsDarkParts $menu
$form.Controls.Add($menu)

$grid = New-Object System.Windows.Forms.DataGridView
$grid.AllowUserToAddRows = $false; $grid.AllowUserToDeleteRows = $false; $grid.AllowUserToResizeRows = $false; $grid.RowHeadersVisible = $false
$grid.MultiSelect = $false; $grid.SelectionMode = 'FullRowSelect'; $grid.EditMode = 'EditProgrammatically'; $grid.StandardTab = $true; $grid.ShowCellToolTips = $false; $grid.ColumnHeadersHeightSizeMode = 'DisableResizing'
$grid.EnableHeadersVisualStyles = $false; $grid.BorderStyle = 'FixedSingle'; $grid.CellBorderStyle = 'SingleHorizontal'; $grid.ColumnHeadersBorderStyle = 'Single'
$grid.BackgroundColor = $IanitorTheme.SlateDark; $grid.GridColor = $IanitorTheme.Line; $grid.ColumnHeadersHeight = 26; $grid.RowTemplate.Height = 26
foreach ($st in $grid.DefaultCellStyle, $grid.ColumnHeadersDefaultCellStyle) { $st.Font = $IanitorTheme.UiFont; $st.ForeColor = $st.SelectionForeColor = $IanitorTheme.Text }
$grid.DefaultCellStyle.BackColor = $IanitorTheme.SlateDark; $grid.DefaultCellStyle.SelectionBackColor = $IanitorTheme.SlateSel
$grid.ColumnHeadersDefaultCellStyle.BackColor = $grid.ColumnHeadersDefaultCellStyle.SelectionBackColor = $IanitorTheme.SlateRise
foreach ($c in @(@('Menu', 170), @('Setting', 260), @('Now', 160), @('New', 190))) {
    $col = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
    $col.HeaderText = $c[0]; $col.Width = $c[1]; $col.SortMode = 'NotSortable'; $col.ReadOnly = ($c[0] -ne 'New')
    if ($c[0] -eq 'Setting') { $col.AutoSizeMode = 'Fill' }
    [void]$grid.Columns.Add($col)
}
# its scroll bar is drawn here too: LiberNT leaves a part of its own one white, also in the dark theme
$grid.ScrollBars = 'None'
$bar = New-Object System.Windows.Forms.Panel; $bar.Width = 14; $bar.BackColor = $IanitorTheme.SlateDark; $form.Controls.Add($bar)
function Get-BsBar {
    # the handle: Y and High; Rows = how many rows are out of sight (0 = no handle)
    $fit = $grid.DisplayedRowCount($false); $out = [Math]::Max(0, $grid.RowCount - $fit)
    $high = [Math]::Max(24, [int]($bar.Height * $fit / [Math]::Max(1, $grid.RowCount)))
    return @{ Rows = $out; High = $high; Y = $(if ($out) { [int](($bar.Height - $high) * [Math]::Min($out, $grid.FirstDisplayedScrollingRowIndex) / $out) }) }
}
function Move-BsGrid([int]$Row) {
    $out = (Get-BsBar).Rows
    if ($out) { $grid.FirstDisplayedScrollingRowIndex = [Math]::Max(0, [Math]::Min($out, $Row)) }
}
$bar.Add_Paint({
    param($s, $e)
    $h = Get-BsBar
    if ($h.Rows) { $b = New-Object System.Drawing.SolidBrush($IanitorTheme.LineSoft); $e.Graphics.FillRectangle($b, 4, $h.Y, 7, $h.High); $b.Dispose() }
})
$drag = { param($s, $e) $h = Get-BsBar; if ($e.Button -eq 'Left' -and $h.Rows) { Move-BsGrid ([int](($e.Y - $h.High / 2) * $h.Rows / [Math]::Max(1, $bar.Height - $h.High))) } }
$bar.Add_MouseDown($drag); $bar.Add_MouseMove($drag)
$grid.Add_MouseWheel({ param($s, $e) Move-BsGrid ($grid.FirstDisplayedScrollingRowIndex - 3 * [Math]::Sign($e.Delta)) })
$grid.Add_Paint({ $bar.Invalidate() })
$grid.Add_CellPainting({
    # the arrow of a list of choices is drawn here: Windows makes it white
    param($s, $e)
    if ($e.RowIndex -lt 0 -or $e.ColumnIndex -ne 3 -or $s.Rows[$e.RowIndex].Cells[3] -isnot [System.Windows.Forms.DataGridViewComboBoxCell]) { return }
    $e.Paint($e.CellBounds, 'All'); $e.Handled = $true
    $x = $e.CellBounds.Right - 18; $y = $e.CellBounds.Y + [int]($e.CellBounds.Height / 2) - 2
    $pen = New-Object System.Drawing.Pen($IanitorTheme.Amber, 1.6); $e.Graphics.SmoothingMode = 'AntiAlias'
    $e.Graphics.DrawLine($pen, $x, $y, ($x + 4), ($y + 4)); $e.Graphics.DrawLine($pen, ($x + 4), ($y + 4), ($x + 8), $y); $pen.Dispose()
})
$form.Controls.Add($grid)

# under both lists: the chosen line
$name = New-BsText -Heading; $name.Font = New-Object System.Drawing.Font('Calibri', 14, [System.Drawing.FontStyle]::Bold)
$help = New-BsText; $help.Font = New-Object System.Drawing.Font('Calibri', 12)
$risk = New-BsWarning ''; $form.Controls.Add($risk)
$defBtn = New-BsButton 'Use the default' 'factory' 150 { Set-BsNew (Get-BsPicked) (Get-BsPicked).Default }
$oneBtn = New-BsButton 'Undo this one' 'undo' 136 { Set-BsNew (Get-BsPicked) (Get-BsPicked).Value }

$clock = New-IanitorLabel -Text ''; $clock.Font = $IanitorTheme.HeadFont; $clock.ForeColor = $IanitorTheme.Amber; $form.Controls.Add($clock)
$status = New-BsText

$writeBtn = New-BsButton 'Write...' 'apply' 176 { Invoke-BsWrite } -Amber
$undoBtn = New-BsButton 'Undo all' 'undo' 104 { $script:New.Clear(); Set-BsWaiting; Update-BsLists }
$backBtn = New-BsButton 'Put old values back...' 'restore' 186 { Invoke-BsPutBack }
$saveBtn = New-BsButton 'Save a copy' 'save' 124 { Invoke-BsSaveCopy }
$readBtn = New-BsButton 'Read again' 'read' 120 { Start-BsRead }
$closeBtn = New-IanitorButton -Text 'Close' -Width 90 -Height 30; $closeBtn.Add_Click({ $form.Close() }); $form.Controls.Add($closeBtn)

$TuneOnly = $speedBtn, $safeBtn, $goalLab, $hints
$ListOnly = $findLab, $find, $all, $count, $menu, $grid, $bar, $defBtn, $oneBtn

function Set-BsLayout {
    $w = $form.ClientSize.Width; $h = $form.ClientSize.Height; $in = $w - 40
    $at = { param($c, $x, $y) $c.Location = New-Object System.Drawing.Point([int]$x, [int]$y) }
    & $at $head 18 10; & $at $sub ($head.Right + 14) 18
    $warn.Width = $in; & $at $warn 20 44
    $y = $warn.Bottom + 8
    & $at $tuneTab 20 $y; & $at $listTab ($tuneTab.Right + 6) $y
    $y = $tuneTab.Bottom + 12
    & $at $speedBtn 20 $y; & $at $safeBtn ($speedBtn.Right + 6) $y; & $at $goalLab ($safeBtn.Right + 14) ($y + 6)
    $goalLab.Size = New-Object System.Drawing.Size(($w - 20 - $goalLab.Left), 22)
    & $at $findLab 20 ($y + 5); & $at $find ($findLab.Right + 6) ($y + 2)
    & $at $all ($find.Right + 18) ($y + 4); & $at $count ($all.Right + 14) ($y + 5)
    $count.Size = New-Object System.Drawing.Size(($w - 20 - $count.Left), 22)
    $foot = $h - 44
    $x = 20
    foreach ($c in $writeBtn, $undoBtn, $backBtn, $saveBtn, $readBtn) { & $at $c $x $foot; $x = $c.Right + 8 }
    & $at $closeBtn ($w - 20 - $closeBtn.Width) $foot
    $s = $foot - 48
    & $at $clock 18 ($s - 3); & $at $status $(if ($clock.Text) { $clock.Right + 10 } else { 20 }) ($s + 2)
    $status.Size = New-Object System.Drawing.Size(($w - 20 - $status.Left), 40)
    $risk.Width = $in
    $r = $s - 44; & $at $risk 20 $r
    $top = $y + 40; $help.AutoEllipsis = ($script:Tab -ne 'Tuning')   # in Tuning the text always fits, and its tip would cover the risk
    if ($script:Tab -eq 'Tuning') {
        # the list is as high as its lines; the explanation follows it, and then the risk
        $text = [System.Windows.Forms.TextRenderer]::MeasureText($help.Text, $help.Font, (New-Object System.Drawing.Size(($in - 40), 0)), 'WordBreak, NoPrefix').Height + 6
        $size = [Math]::Max(30, [Math]::Min((Get-BsTableHeight $hints 20), ($r - 48 - $text - $top)))
        & $at $hints 20 $top; $hints.Size = New-Object System.Drawing.Size($in, $size)
        $hints.Columns[0].Width = [Math]::Max(200, $hints.ClientSize.Width - 360)
        & $at $name 20 ($top + $size + 12); $name.Size = New-Object System.Drawing.Size($in, 28)
        & $at $help 20 ($name.Bottom + 2); $help.Size = New-Object System.Drawing.Size($in, $text)
        & $at $risk 20 ([Math]::Min($r, $help.Bottom + 8))
        return
    }
    $help.Size = New-Object System.Drawing.Size($in, 64); & $at $help 20 ($r - 68)
    & $at $name 20 ($r - 98)
    & $at $oneBtn ($w - 20 - $oneBtn.Width) ($r - 102); & $at $defBtn ($oneBtn.Left - 8 - $defBtn.Width) ($r - 102)
    $name.Size = New-Object System.Drawing.Size(($defBtn.Left - 30), 28)
    $size = [Math]::Max(80, ($r - 110 - $top))
    & $at $menu 20 $top; $menu.Size = New-Object System.Drawing.Size(190, $size)
    & $at $grid 218 $top; $grid.Size = New-Object System.Drawing.Size(($w - 20 - 218 - $bar.Width), $size)
    $bar.Height = $size; & $at $bar $grid.Right $top
}

function Set-BsView([string]$View) {
    $script:Tab = $View
    foreach ($c in $TuneOnly) { $c.Visible = ($View -eq 'Tuning') }
    foreach ($c in $ListOnly) { $c.Visible = ($View -ne 'Tuning') }
    Set-BsAmber $tuneTab ($View -eq 'Tuning'); Set-BsAmber $listTab ($View -ne 'Tuning')
    Set-BsLayout
    Update-BsPick
}

# ---------------------------------------------------------------- the lists ------------------------------------------

function Set-BsGoal([string]$Goal) {
    $script:Goal = $Goal
    Set-BsAmber $speedBtn ($Goal -eq 'Speed'); Set-BsAmber $safeBtn ($Goal -eq 'Stability')
    Update-BsHints
}

function Update-BsHints {
    # the suggestions for the goal; ticked = its values wait in New
    $script:Filling = $true
    $hints.Items.Clear()
    foreach ($g in @(Get-BsSuggestions $script:Settings $script:Goal $script:OldDisk)) {
        $it = New-Object System.Windows.Forms.ListViewItem($g.Title)
        [void]$it.SubItems.Add($g.Now); [void]$it.SubItems.Add($g.New); $it.Tag = $g
        $it.Checked = -not @($g.Changes.Keys | Where-Object { $script:New[$_] -cne $g.Changes[$_] }).Count
        if ($g.Blocked) { $it.ForeColor = $IanitorTheme.TextDim }
        [void]$hints.Items.Add($it)
    }
    if ($hints.Items.Count) { $hints.Items[0].Selected = $true }
    $script:Filling = $false
    Update-BsPick
}

function Get-BsPicked {
    if ($grid.SelectedRows.Count) { return $grid.SelectedRows[0].Tag }
}

function Set-BsRow($Row) {
    # the New cell shows the value that Write would leave: amber when that is a change
    $s = $Row.Tag
    $new = $script:New.ContainsKey($s.Id)
    $script:Filling = $true
    $Row.Cells[3].Value = $(if ($new) { $script:New[$s.Id] } else { $s.Value })
    $script:Filling = $false
    $col = $(if ($new) { $IanitorTheme.Amber } elseif ($s.Locked) { $IanitorTheme.TextDim } else { $IanitorTheme.Text })
    $Row.DefaultCellStyle.ForeColor = $Row.DefaultCellStyle.SelectionForeColor = $col
    if (-not $new) { $Row.Cells[3].Style.ForeColor = $Row.Cells[3].Style.SelectionForeColor = $IanitorTheme.TextDim }
    else { $Row.Cells[3].Style.ForeColor = $Row.Cells[3].Style.SelectionForeColor = $IanitorTheme.Amber }
}

function Update-BsMenus {
    # only the menus that have something to show, and the changes that wait
    param([switch]$Stay)   # the line of the changes stays also when the last one was undone: the list beside it is not filled again
    $was = [string]$menu.SelectedItem; $wait = $was -like $WaitLine
    $script:Filling = $true
    $menu.BeginUpdate()
    $menu.Items.Clear(); [void]$menu.Items.Add('All menus')
    if ($script:New.Count -or ($wait -and $Stay)) { [void]$menu.Items.Add($WaitLine.Replace('*', [string]$script:New.Count)) } else { $wait = $false }
    foreach ($m in @($script:Settings | Where-Object { $all.Checked -or -not $_.Locked } | ForEach-Object { $_.Menu } | Select-Object -Unique | Where-Object { $_ })) { [void]$menu.Items.Add($m) }
    $menu.SelectedIndex = $(if ($wait) { 1 } else { [Math]::Max(0, $menu.Items.IndexOf($was)) })
    $menu.EndUpdate()
    $script:Filling = $false
}

function Update-BsGrid {
    $keep = (Get-BsPicked).Id
    $words = @($find.Text.Trim() -split '\s+' | Where-Object { $_ })
    $wait = [string]$menu.SelectedItem -like $WaitLine
    $one = $(if ($menu.SelectedIndex -gt 0 -and -not $wait) { [string]$menu.SelectedItem })
    $rows = New-Object System.Collections.Generic.List[System.Windows.Forms.DataGridViewRow]
    foreach ($s in $script:Settings) {
        if ($s.Locked -and -not $all.Checked) { continue }
        if ($one -and $s.Menu -ne $one) { continue }
        if ($wait -and -not $script:New.ContainsKey($s.Id)) { continue }
        if ($words.Count) {
            $text = $s.Menu + ' ' + $s.Name + ' ' + (Get-BsHelp $s)
            if (@($words | Where-Object { $text.IndexOf($_, [StringComparison]::OrdinalIgnoreCase) -lt 0 }).Count) { continue }
        }
        $row = New-Object System.Windows.Forms.DataGridViewRow
        $row.CreateCells($grid, $s.Menu, $s.Name, $(if ($s.Value) { $s.Value } elseif ($s.Locked) { '(cannot be read)' } else { '(empty)' }), '')
        $row.Height = 26; $row.Tag = $s
        if ($s.Options.Count -and -not $s.Locked) {
            $c = New-Object System.Windows.Forms.DataGridViewComboBoxCell
            $c.FlatStyle = 'System'; $c.DisplayStyle = 'Nothing'; $c.Items.AddRange($s.Options)
            $row.Cells[3] = $c
        }
        Set-BsRow $row
        $rows.Add($row)
    }
    $grid.Columns[0].Visible = -not $one
    $grid.Rows.Clear(); $grid.Rows.AddRange($rows.ToArray())
    foreach ($row in $rows) { if ($row.Tag.Id -eq $keep) { $grid.CurrentCell = $row.Cells[3] } }
    $count.Text = '{0} of {1} settings' -f $rows.Count, $script:Settings.Count
    Update-BsPick
}

function Update-BsLists { Update-BsHints; Update-BsMenus; Update-BsGrid }

function Update-BsPick {
    # the part under the list: the chosen line, and which buttons work
    $free = -not $script:Job -and $script:Settings.Count
    $title = ''; $text = ''; $bad = ''
    $s = Get-BsPicked
    $can = $free -and $s -and -not $s.Locked
    if ($Block) { $title = 'The BIOS settings cannot be read on this start'; $text = $Block }
    elseif ($script:Settings.Count -and $script:Tab -eq 'Tuning') {
        if ($hints.SelectedItems.Count) {
            $g = $hints.SelectedItems[0].Tag
            $title = $g.Title; $text = $g.Why; $bad = $(if ($g.Blocked) { $g.Blocked } else { $g.Risk })
            $more = @($script:Settings | Where-Object { $g.Changes.ContainsKey($_.Id) } | ForEach-Object { $_.Name + ': ' + $_.Value + ' -> ' + $g.Changes[$_.Id] })
            $text += [Environment]::NewLine + [Environment]::NewLine + 'In the BIOS:' + [Environment]::NewLine + ($more -join [Environment]::NewLine)
        } elseif ($hints.Items.Count) { $title = 'Choose a line in the list' }
        elseif (-not @($script:Settings | Where-Object { (Get-BsKnown $_).Key }).Count) {
            $title = 'No suggestions'; $text = 'Ianitor knows none of the tuning settings of this BIOS by their names. Look in "All settings".'
        } else {
            $title = 'No suggestions'
            $text = $(if ($script:Goal -eq 'Speed') { 'The settings that Ianitor knows already have their fast values, or the BIOS has locked them.' } else { 'The settings for speed, voltage and power that Ianitor can read have the default values of the BIOS maker.' })
        }
    } elseif ($s) {
        $title = $(if ($s.Menu) { $s.Menu + ': ' }) + $s.Name; $text = $(if ($s.Locked) { $s.Locked + ' ' }) + (Get-BsHelp $s) + $(if ($s.Default) { ' Default: ' + $s.Default + '.' })
        if ($can) { $bad = Get-BsRisk $s }
    } elseif ($script:Settings.Count) { $title = 'Choose a setting in the list' }
    $name.Text = $title; $help.Text = $text; $risk.Text = $bad; $risk.Visible = [bool]$bad
    $want = $(if ($s) { if ($script:New.ContainsKey($s.Id)) { $script:New[$s.Id] } else { $s.Value } })
    $defBtn.Enabled = [bool]($can -and $s.Default -and $s.Default -cne $want)
    $oneBtn.Enabled = [bool]($can -and $script:New.ContainsKey($s.Id))
    $n = $script:New.Count
    $writeBtn.Text = $(if ($n) { 'Write ' + $n + $(if ($n -eq 1) { ' change...' } else { ' changes...' }) } else { 'Write...' })
    $writeBtn.Enabled = $undoBtn.Enabled = [bool]($free -and $n)
    $backBtn.Enabled = $saveBtn.Enabled = $speedBtn.Enabled = $safeBtn.Enabled = $hints.Enabled = $grid.Enabled = [bool]$free
    $readBtn.Enabled = [bool](-not $script:Job -and -not $Block)
    Set-BsLayout
}

function Set-BsWaiting {
    Set-BsStatus $(if ($script:New.Count) { 'Nothing is written yet. Press Write when the changes are right.' } else { '' })
}

function Set-BsNew($Setting, [string]$Value) {
    # the new value of one setting; the value it has now takes it out of the changes
    if ($Value -ceq $Setting.Value) { $script:New.Remove($Setting.Id) }
    elseif ($Value) { $script:New[$Setting.Id] = $Value }
    foreach ($row in $grid.Rows) { if ($row.Tag.Id -eq $Setting.Id) { Set-BsRow $row } }
    Update-BsMenus -Stay
    Set-BsWaiting
    Update-BsHints
}

function Start-BsEdit {
    # opens the New cell of the chosen row: its list of choices, or a box to type in
    $row = $grid.CurrentRow
    if (-not $row -or $row.Tag.Locked) { return }
    $grid.CurrentCell = $row.Cells[3]
    [void]$grid.BeginEdit($true)
    if ($grid.EditingControl -is [System.Windows.Forms.ComboBox]) { $grid.EditingControl.DroppedDown = $true }
}

function Set-BsStatus([string]$Text, [string]$Color = 'TextDim') {
    $status.Text = $Text; $status.ForeColor = $IanitorTheme[$Color]
    Set-BsLayout
}

# ---------------------------------------------------------------- the program ----------------------------------------

function Start-BsJob([string]$What, [string[]]$Arguments, [scriptblock]$Done) {
    # one run of uefisettings.exe; the timer shows the seconds and calls Done with its result
    $script:Job = @{ Run = (Start-BsTool $Arguments); Done = $Done; What = $What; Clock = [System.Diagnostics.Stopwatch]::StartNew() }
    $clock.Text = '0 s'
    Set-BsStatus $What
    Update-BsPick
    $timer.Start()
}

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 100
$timer.Add_Tick({
    $job = $script:Job
    $clock.Text = '{0:0} s' -f [Math]::Floor($job.Clock.Elapsed.TotalSeconds)
    if (-not $job.Run.Proc.HasExited) { return }
    $timer.Stop(); $script:Job = $null; $clock.Text = ''
    & $job.Done (Receive-BsTool $job.Run)
    Update-BsPick
})

function Set-BsSettings($List) {
    $script:Settings = @($List)
    # a value that is there already (one setting can follow another) no longer waits for Write
    foreach ($s in $script:Settings) { if ($script:New.ContainsKey($s.Id) -and $script:New[$s.Id] -ceq $s.Value) { $script:New.Remove($s.Id) } }
    Update-BsLists
}

function Set-BsReadStatus {
    Set-BsStatus ('Read at {0:HH:mm}. {1} of {2} settings can be changed.' -f (Get-Date), @($script:Settings | Where-Object { -not $_.Locked }).Count, $script:Settings.Count)
}

function Show-BsFirst {
    # after the first read: a change from before the restart that nobody has answered yet?
    if ($Sample) { return }
    Set-BsReadStatus
    if (Test-Path -LiteralPath $WroteMark) { return }
    $file = Find-BsCheck $Pc
    if ($file) { Show-BsAfter $file (Read-BsCheck $file) }
}

function Start-BsRead([scriptblock]$Then, [scriptblock]$Unread) {
    # Then runs after the read; Unread runs instead, with the reason, when the settings could not be read
    if ($Sample) { if (-not $script:Settings.Count) { Set-BsSettings (Get-BsSample) }; if ($Then) { & $Then }; return }
    $script:AfterRead = $Then; $script:OnUnread = $Unread
    Start-BsJob 'Reading the BIOS settings' (Get-BsListArguments) {
        param($r)
        if ($r.Error) {
            Write-BsLog ('not read: ' + $r.Error); Set-BsStatus ('The settings could not be read: ' + $r.Error) 'Bad'
            if ($script:OnUnread) { & $script:OnUnread $r.Error }
            return
        }
        Set-BsSettings @(ConvertFrom-BsList $r.Data)
        Write-BsLog ('read: {0} settings, {1} can be changed' -f $script:Settings.Count, @($script:Settings | Where-Object { -not $_.Locked }).Count)
        if ($script:AfterRead) { & $script:AfterRead } else { Set-BsReadStatus }
    }
}

# ---------------------------------------------------------------- write, copy, put back ------------------------------

function Get-BsCopyDir {
    # a folder that outlives a restart: the stick, else one that the user picks. '' = none
    $stick = Find-IanitorStick
    if ($stick) { return (Join-Path $stick 'ianitorpe\backups') }
    if (-not $script:KeepDir) {
        $script:KeepDir = [string](Select-IanitorFolder -Owner $form -NoX -Title 'Where should the copy of the BIOS settings go?' -Note 'No IanitorPE stick was found. Pick a folder on a USB drive or on a disk of this PC. You need this copy to put the old values back.')
    }
    return $script:KeepDir
}

function Invoke-BsSaveCopy {
    # -> the file, '' when nothing was saved
    if ($Sample) { Set-BsStatus 'Made-up PC: no copy is saved.'; return '' }
    $dir = Get-BsCopyDir
    if (-not $dir) { Set-BsStatus 'No folder was chosen, so no copy was saved.' 'Warn'; return '' }
    try { $file = Save-BsCopy $script:Settings $Pc $dir }
    catch { Write-BsLog ('copy not saved: ' + $_.Exception.Message); Set-BsStatus ('The copy was not saved: ' + $_.Exception.Message) 'Bad'; return '' }
    Write-BsLog ('copy of the values: ' + $file)
    Set-BsStatus ('Copy saved: ' + $file) 'Good'
    return $file
}

function Confirm-BsWrite {
    # old and new beside each other, the warnings, then the button
    $dlg = New-IanitorForm -Title 'Write these BIOS settings?' -Width 760 -Height 440
    $dlg.MinimizeBox = $false; $dlg.MaximizeBox = $false
    if (-not (Test-IanitorOffscreen)) { $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false }
    $list = New-BsTable @(@('Setting', 270), @('Menu', 150), @('Now', 140), @('New', 162))
    $risks = New-Object System.Collections.Generic.List[string]
    foreach ($s in $script:Settings) {
        if (-not $script:New.ContainsKey($s.Id)) { continue }
        $it = New-Object System.Windows.Forms.ListViewItem($s.Name)
        [void]$it.SubItems.Add($s.Menu); [void]$it.SubItems.Add($s.Value); [void]$it.SubItems.Add($script:New[$s.Id]); [void]$list.Items.Add($it)
        $k = Get-BsRisk $s
        if ($k -and -not $risks.Contains($k)) { $risks.Add($k) }
    }
    $list.SetBounds(18, 18, 724, (Get-BsTableHeight $list 8)); $dlg.Controls.Add($list)
    $y = $list.Bottom + 12
    foreach ($t in @($risks) + 'A wrong BIOS setting can stop this PC from starting. A copy of the values as they are now is saved first.') {
        $l = New-BsWarning $t; $l.Width = 724; $l.Location = New-Object System.Drawing.Point(18, $y)
        $dlg.Controls.Add($l); $y = $l.Bottom + 4
    }
    $y += 12; $dlg.MinimumSize = [System.Drawing.Size]::Empty; $dlg.ClientSize = New-Object System.Drawing.Size(760, ($y + 46))
    $yes = New-BsButton 'Write to the BIOS' 'apply' 176 { } -Amber
    $yes.DialogResult = 'OK'; $yes.Location = New-Object System.Drawing.Point(18, $y); $dlg.Controls.Add($yes)
    $no = New-IanitorButton -Text 'Cancel' -Width 100 -Height 30
    $no.DialogResult = 'Cancel'; $no.Location = New-Object System.Drawing.Point(642, $y); $dlg.Controls.Add($no)
    $dlg.CancelButton = $no; $dlg.ActiveControl = $no
    return ($dlg.ShowDialog($form) -eq 'OK')
}

function Invoke-BsWrite {
    if (-not (Confirm-BsWrite)) { return }
    if ($Sample) {
        foreach ($s in $script:Settings) { if ($script:New.ContainsKey($s.Id)) { $s.Value = $script:New[$s.Id] } }
        $script:New.Clear(); Update-BsLists; Set-BsStatus 'Made-up PC: nothing was written.'; return
    }
    if (-not (Test-IanitorLive)) { Set-BsStatus 'BIOS settings are only written when Ianitor runs from its stick. Nothing was written.' 'Warn'; return }
    $copy = Invoke-BsSaveCopy
    if (-not $copy) { Set-BsStatus 'Nothing was written, because the old values were not saved. Press Write again and choose a folder.' 'Warn'; return }
    $script:Todo = New-Object System.Collections.Generic.Queue[object]
    $script:Wrote = @{}        # Id -> the value as uefisettings gave it back (it writes 0x10 as 16)
    $script:Copy = $copy
    $script:CheckRoot = [IO.Path]::GetPathRoot($copy)
    $script:Before = @{}; foreach ($s in $script:Settings) { if ($script:New.ContainsKey($s.Id)) { $script:Before[$s.Id] = $s.Value } }
    Start-BsQueue
}

function Start-BsQueue {
    $script:WriteError = ''
    $script:Todo.Clear()
    foreach ($s in $script:Settings) { if ($script:New.ContainsKey($s.Id) -and -not $script:Wrote.ContainsKey($s.Id)) { $script:Todo.Enqueue($s) } }
    Step-BsWrite
}

function Step-BsWrite {
    # the next setting; after the last one, or a failure, everything is read again
    if (-not $script:Todo.Count -or $script:WriteError) { Start-BsRead { Complete-BsWrite } { param($Why) Stop-BsWriteUnread $Why }; return }
    $script:Now = $script:Todo.Dequeue()
    Start-BsJob ('Writing ' + $script:Now.Name) (Get-BsSetArguments $script:Now $script:New[$script:Now.Id]) {
        param($r)
        $s = $script:Now
        if ($r.Error) { $script:WriteError = $s.Name + ': ' + $r.Error }
        else { $script:Wrote[$s.Id] = [string]@($r.Data.responses)[0].question.answer }
        Write-BsLog ('write {0} ({1}): {2} -> {3}{4}' -f $s.Name, $s.Id, $s.Value, $script:New[$s.Id], $(if ($r.Error) { ' FAILED: ' + $r.Error } else { '' }))
        Step-BsWrite
    }
}

function Complete-BsWrite {
    # the write failed, but the setting got its value through another one: go on with the rest
    if ($script:WriteError -and -not $script:New.ContainsKey($script:Now.Id)) { Start-BsQueue; return }
    $wrong = @()
    foreach ($s in $script:Settings) {
        if (-not $script:Wrote.ContainsKey($s.Id)) { continue }
        Write-BsLog ('read back {0}: {1}' -f $s.Name, $s.Value)
        if ($s.Value -ceq $script:Wrote[$s.Id]) { $script:New.Remove($s.Id) } else { $wrong += $s.Name + ' is still ' + $s.Value }
    }
    $done = $script:Wrote.Count - $wrong.Count
    $said = $(if ($done -eq 1) { '1 change was written and read back.' } else { '{0} changes were written and read back.' -f $done })
    Update-BsLists
    if ($script:WriteError -or $wrong) { Set-BsStatus ($(if ($done) { $said + ' ' }) + 'Not written: ' + ((@($wrong) + $script:WriteError | Where-Object { $_ }) -join '; ')) 'Bad' }
    else { Set-BsStatus ($said + ' Now restart with this stick in the PC. Ianitor then checks the values and offers a test.') 'Good' }
    [IO.File]::WriteAllText($WroteMark, '')
    Save-BsCheck $script:CheckRoot $Pc $script:Before $script:Settings
    if (-not $script:WriteError -and -not $wrong -and -not (Find-BsCheck $Pc @($script:CheckRoot))) { Set-BsStatus 'The old values are back. Restart the PC to use them.' 'Good' }
}

function Stop-BsWriteUnread([string]$Why) {
    # written, but nobody can say what the BIOS has now: the next start must still ask, so the check file gets the values
    # that uefisettings gave back at each write
    $n = $script:Wrote.Count
    if ($n) {
        $list = @($script:Settings | Select-Object Id, Menu, Name, Value)
        foreach ($s in $list) { if ($script:Wrote.ContainsKey($s.Id)) { $s.Value = $script:Wrote[$s.Id] } }
        [IO.File]::WriteAllText($WroteMark, '')
        Save-BsCheck $script:CheckRoot $Pc $script:Before $list
    }
    Set-BsStatus ($(if ($n -eq 1) { '1 change was written' } elseif ($n) { '{0} changes were written' -f $n } else { 'The write failed' }) + $(if ($n) { ', but' } else { ', and' }) + ' the settings could not be read back. Press "Read again". The old values are in ' + $script:Copy + '.' +
        $(if ($script:WriteError) { ' Not written: ' + $script:WriteError + '.' }) + ' Reason: ' + $Why) 'Bad'
}

function Invoke-BsPutBack {
    # the values of a copy become changes in the list; Write writes them like any other change
    $open = New-Object System.Windows.Forms.OpenFileDialog
    $open.Title = 'Choose a copy of the BIOS settings'; $open.Filter = 'Copies of BIOS settings|bios-*.json'
    $stick = Find-IanitorStick
    if ($stick) { $open.InitialDirectory = Join-Path $stick 'ianitorpe\backups' } elseif ($script:KeepDir) { $open.InitialDirectory = $script:KeepDir }
    if ($open.ShowDialog($form) -ne 'OK') { return }
    $r = Compare-BsCopy $open.FileName $script:Settings $Pc
    if ($r.Error) { Set-BsStatus $r.Error 'Warn'; return }
    if ($r.Ask) {
        $ask = $r.Ask + "`r`n`r`n" + 'Values from another PC can stop this one from starting. Was this copy made on this very PC?'
        if ([System.Windows.Forms.MessageBox]::Show($ask, 'Ianitor - BIOS settings', 'YesNo', 'Warning', 'Button2') -ne 'Yes') { Set-BsStatus 'The copy was not used. Nothing was changed.'; return }
    }
    $script:New = $r.Changes
    $n = $script:New.Count
    Set-BsStatus ($(if ($n) { 'The old values are in the New column ({0}). Press Write to put them back.' -f $n } else { 'This PC already has the values of that copy.' }) +
        $(if ($r.Missing) { ' {0} settings of the copy are no longer there or are locked.' -f $r.Missing }) +
        $(if ($r.OtherBios) { ' The copy is from another BIOS version ({0}): look at each value before you write.' -f $r.OtherBios })) $(if ($n) { 'Warn' } else { 'Good' })
    Update-BsLists
}

# ---------------------------------------------------------------- after the restart (4435A) ---------------------------

function Show-BsAfter([string]$File, $Check) {
    # the first start after a change: did the BIOS keep the values, and is the PC stable with them?
    $rows = @(Compare-BsCheck $Check $script:Settings)
    $lost = @($rows | Where-Object { -not $_.Kept }).Count
    Write-BsLog ('after the restart: {0} changed settings of {1}, {2} not kept' -f $rows.Count, $Check.Saved, $lost)
    $dlg = New-IanitorForm -Title 'Ianitor - BIOS settings after the restart' -Width 800 -Height 430
    $dlg.MinimizeBox = $false; $dlg.MaximizeBox = $false
    if (-not (Test-IanitorOffscreen)) { $dlg.StartPosition = 'CenterParent'; $dlg.ShowInTaskbar = $false }
    $title = New-IanitorHeader -Text $(if ($rows.Count -eq 1) { 'You changed 1 BIOS setting on this PC' } else { 'You changed {0} BIOS settings on this PC' -f $rows.Count })
    $title.AutoSize = $false; $title.SetBounds(18, 12, 762, 32); $dlg.Controls.Add($title)
    $when = New-IanitorLabel -Text ('Written on ' + $Check.Saved) -Dim; $when.Location = New-Object System.Drawing.Point(20, 46); $dlg.Controls.Add($when)
    $t = New-BsTable @(@('Setting', 250), @('Menu', 130), @('Before', 120), @('Written', 130), @('Now', 128))
    $dlg.Controls.Add($t)
    foreach ($r in $rows) {
        $it = New-Object System.Windows.Forms.ListViewItem($r.Name)
        foreach ($v in $r.Menu, $r.Old, $r.New, $(if ($r.Now) { $r.Now } else { '(no longer there)' })) { [void]$it.SubItems.Add($v) }
        $it.ForeColor = $IanitorTheme[$(if ($r.Kept) { 'Good' } else { 'Warn' })]
        [void]$t.Items.Add($it)
    }
    $said = New-IanitorLabel -Text $(if ($lost) { 'The BIOS did not keep {0} of them. It may not support the value, or it went back because the PC could not start.' -f $lost } else { 'The BIOS kept every value. That does not prove that it uses them: check the speed in Hardware.' })
    $said.ForeColor = $IanitorTheme[$(if ($lost) { 'Warn' } else { 'Good' })]
    $ask = New-IanitorLabel -Text $('Test the PC before you trust it. If it stops, freezes or restarts during a test, put the old values back.' +
        $(if (Test-UwMemoryTest) { ' The memory test restarts this PC. Files that you saved on drive X: are then erased.' }))
    $t.SetBounds(20, 74, 760, (Get-BsTableHeight $t 8)); $y = $t.Bottom + 14
    foreach ($l in $said, $ask) { $l.AutoSize = $false; $l.SetBounds(20, $y, 760, 40); $dlg.Controls.Add($l); $y += 44 }

    # Tag of the window = what the user chose; closing it without a choice asks again at the next start
    $pick = { param($s, $e) $s.FindForm().Tag = $s.Name; $s.FindForm().Close() }
    $x = 20
    foreach ($b in @(@('cpu', 'Test the processor (10 min)', 'cpu', 226), @('memory', 'Restart and test the memory', 'memory', 232))) {
        if ($b[0] -eq 'memory' -and -not (Test-UwMemoryTest)) { continue }
        $c = New-BsButton $b[1] $b[2] $b[3] $pick -Amber:($b[0] -eq 'cpu')
        $c.Name = $b[0]; $c.Location = New-Object System.Drawing.Point($x, $y); $dlg.Controls.Add($c); $x = $c.Right + 8
    }
    $x = 20; $y += 46
    foreach ($b in @(@('keep', 'Keep the new values', 'apply', 190), @('back', 'Put the old values back...', 'restore', 210))) {
        $c = New-BsButton $b[1] $b[2] $b[3] $pick
        $c.Name = $b[0]; $c.Location = New-Object System.Drawing.Point($x, $y); $dlg.Controls.Add($c); $x = $c.Right + 8
    }
    $later = New-IanitorButton -Text 'Ask me next time' -Width 140 -Height 30
    $later.DialogResult = 'Cancel'; $later.Location = New-Object System.Drawing.Point(640, $y); $dlg.Controls.Add($later); $dlg.CancelButton = $later
    $dlg.ClientSize = New-Object System.Drawing.Size(800, ($y + 46))
    if ($RenderPng) { $dlg.Add_Shown({ param($s, $e) Save-BsPicture $s; $s.Close() }) }

    while ($true) {
        $dlg.Tag = ''
        [void]$dlg.ShowDialog($form)
        Write-BsLog ('after the restart: chose "' + $dlg.Tag + '"')
        switch ($dlg.Tag) {
            'cpu' {
                # the Hardware tool runs it: it shows the temperature and stops by itself at 100 C
                [void](Start-IanitorWinScript (Join-Path $PSScriptRoot 'ianitor-hardware.ps1') @('-Stress'))
                Set-BsStatus 'The processor test runs in the Hardware window. Come back here when it has ended.'
            }
            'memory' {
                $why = Set-UwMemoryTest
                if ($why) { $ask.Text = 'The memory test could not be started: ' + $why; $ask.ForeColor = $IanitorTheme.Bad }
                else { & (Join-Path $env:SystemRoot 'System32\shutdown.exe') /r /t 0; $form.Close(); return }
            }
            'keep' { Remove-BsCheck $File; Set-BsStatus 'The new values stay.' 'Good'; return }
            'back' {
                $script:New = @{}
                foreach ($r in $rows) { if ($r.Now -and $r.Now -cne $r.Old) { $script:New[$r.Id] = $r.Old } }
                Update-BsLists
                if ($script:New.Count) { Invoke-BsWrite } else { Remove-BsCheck $File; Set-BsStatus 'The old values are there already.' 'Good' }
                return
            }
            default { return }
        }
    }
}

function Save-BsPicture($Window) {
    $bmp = New-Object System.Drawing.Bitmap($Window.Width, $Window.Height)
    $Window.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $Window.Width, $Window.Height)))
    $bmp.Save($RenderPng, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
}

# ---------------------------------------------------------------- start ----------------------------------------------

$find.Add_TextChanged({ if ($find.Text.Trim() -and $menu.SelectedIndex -gt 0) { $menu.SelectedIndex = 0 } else { Update-BsGrid } })
$menu.Add_SelectedIndexChanged({ if (-not $script:Filling) { Update-BsGrid } })
$all.Add_CheckedChanged({ Update-BsMenus; Update-BsGrid })
$grid.Add_SelectionChanged({ Update-BsPick })
$grid.Add_CellClick({ param($s, $e) if ($e.RowIndex -ge 0 -and $e.ColumnIndex -eq 3) { Start-BsEdit } })
$grid.Add_KeyDown({ param($s, $e) if ($e.KeyCode -in 'Enter', 'Space', 'F2') { $e.Handled = $true; Start-BsEdit } })
$grid.Add_EditingControlShowing({
    # a choice counts when the list closes, and the row is then no longer open: arrow keys and the mouse wheel change nothing.
    # Windows uses one drop-down for all rows, so it gets this once.
    param($s, $e)
    $e.CellStyle.ForeColor = $IanitorTheme.Text
    if ($e.Control -isnot [System.Windows.Forms.ComboBox] -or $e.Control.Tag) { return }
    $e.Control.Tag = 'set up'; Set-BsDarkParts $e.Control
    $e.Control.DrawMode = 'OwnerDrawFixed'; $e.Control.ItemHeight = 20; $e.Control.Add_DrawItem({ param($s, $e) Show-BsLine $s $e })
    $e.Control.Add_DropDownClosed({ [void]$grid.BeginInvoke([Action]{ [void]$grid.EndEdit() }) })
})
$grid.Add_CellValueChanged({
    param($s, $e)
    if ($script:Filling -or $e.RowIndex -lt 0) { return }
    $row = $grid.Rows[$e.RowIndex]
    Set-BsNew $row.Tag ([string]$row.Cells[3].Value).Trim()
})
$hints.Add_SelectedIndexChanged({ if (-not $script:Filling) { Update-BsPick } })
$hints.Add_ItemCheck({ param($s, $e) if (-not $script:Filling -and $hints.Items[$e.Index].Tag.Blocked) { $e.NewValue = $e.CurrentValue } })
$hints.Add_ItemChecked({
    param($s, $e)
    if ($script:Filling) { return }
    $e.Item.Selected = $true   # so that its risk shows: a click on the box alone does not choose the line
    $c = $e.Item.Tag.Changes
    foreach ($id in $c.Keys) { if ($e.Item.Checked) { $script:New[$id] = $c[$id] } else { $script:New.Remove($id) } }
    Set-BsWaiting
    Update-BsMenus
    Update-BsGrid
})
$form.Add_Resize({ Set-BsLayout })
$form.Add_FormClosing({
    param($s, $e)
    if ($script:Job -and $script:Todo) { $e.Cancel = $true; Set-BsStatus 'Wait until the writing has ended.' 'Warn' }
})
Register-IanitorErrorCatch -Tool 'bios' -Form $form -RenderPng $RenderPng -OnError { param($Text) Set-BsStatus $Text 'Bad' }
Set-BsGoal 'Speed'
Set-BsView 'Tuning'

$form.Add_Shown({
    if (-not $Block) { Start-BsRead { Show-BsFirst } }
    if (-not $RenderPng) { return }
    if ($View -eq 'After') {
        $script:Settings[0].Value = 'XMP profile 1'
        $made = @{ Saved = '2026-12-27 21:14'; Settings = @(
            [pscustomobject]@{ Id = $script:Settings[0].Id; Menu = 'Memory'; Name = 'Memory profile'; Old = 'Disabled'; New = 'XMP profile 1' },
            [pscustomobject]@{ Id = $script:Settings[7].Id; Menu = 'Fans'; Name = 'Processor fan'; Old = 'Standard'; New = 'Full speed' }) }
        Show-BsAfter '' $made
    } else {
        if ($Sample) {
            $hints.Items[0].Checked = $true
            Set-BsView $View
            if ($View -eq 'Settings') { Set-BsNew $script:Settings[7] 'Full speed'; $grid.CurrentCell = $grid.Rows[0].Cells[3] }
        }
        Save-BsPicture $form
    }
    $form.Close()
})
[void]$form.ShowDialog()
if ($RenderPng) { 'wrote ' + $RenderPng }
