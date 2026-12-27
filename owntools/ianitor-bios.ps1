<#
  ianitor-bios.ps1 - "BIOS settings" (Erlend, 27 Dec 2026): reads the settings of this PC's BIOS while the stick runs, and
  changes them, for stability or for speed. On the LiberNT stick only; IanitorBios.ps1 says why and does the reading.

  Changes wait in the "New" column until Write. Write shows old and new, keeps a copy of the old values first, writes one
  setting at a time, stops at the first that fails, and then reads every setting again to compare.

  Modes:
    (none)            the window
    -Probe            list what it finds, to the console (reads only)
    -Sample           a made-up PC; nothing is ever written
    -RenderPng <f>    draw the window to a PNG and exit
  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1, IanitorCommon.ps1 and IanitorBios.ps1. ASCII only.
  Log: ianitor-bios-<time>.txt in Ianitor's log folder.
#>
[CmdletBinding()]
param([switch]$Probe, [switch]$Sample, [string]$RenderPng)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\IanitorTheme.ps1"
. "$PSScriptRoot\IanitorCommon.ps1"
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

# ---------------------------------------------------------------- the window -----------------------------------------

$form = New-IanitorForm -Title 'Ianitor - BIOS settings' -Width 980 -Height 690
$form.MinimumSize = New-Object System.Drawing.Size(820, 560)
$tip = New-Object System.Windows.Forms.ToolTip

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
        'edit'    { $g.DrawLine($pen, 3, 13, 12, 4); $g.DrawLine($pen, 3, 13, 6.5, 12); $g.DrawLine($pen, 10, 2.5, 13.5, 6) }
        'factory' { $g.DrawRectangle($pen, 4, 4, 8, 8); foreach ($v in 6, 10) { $g.DrawLine($pen, $v, 1, $v, 4); $g.DrawLine($pen, $v, 12, $v, 15); $g.DrawLine($pen, 1, $v, 4, $v); $g.DrawLine($pen, 12, $v, 15, $v) } }
    }
    $pen.Dispose(); $g.Dispose()
    return $bmp
}

function New-BsButton([string]$Text, [string]$Icon, [int]$Width, [scriptblock]$OnClick, [switch]$Amber) {
    $b = New-IanitorButton -Text $Text -Width $Width -Height 30
    $col = $IanitorTheme.Text
    if ($Amber) { $col = $IanitorTheme.Amber; $b.ForeColor = $col; $b.FlatAppearance.BorderColor = $col; $b.Font = $IanitorTheme.UiFontBold }
    $b.Image = New-BsIcon $Icon $col
    $b.ImageAlign = 'MiddleLeft'; $b.TextImageRelation = 'ImageBeforeText'
    $b.Padding = New-Object System.Windows.Forms.Padding(6, 0, 4, 0)
    $b.Add_Click($OnClick)
    $form.Controls.Add($b)
    return $b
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

function Set-BsLook($Control) {
    $Control.BackColor = $IanitorTheme.SlateRise; $Control.ForeColor = $IanitorTheme.Text; $Control.Font = $IanitorTheme.UiFont
    if ($Control -is [System.Windows.Forms.ComboBox]) {
        # drawn here: Windows draws the box of a drop-down white in the dark theme
        $Control.DropDownStyle = 'DropDownList'; $Control.FlatStyle = 'Flat'; $Control.DrawMode = 'OwnerDrawFixed'; $Control.ItemHeight = 20
        $Control.Add_DrawItem({
            param($s, $e)
            $back = $(if (($e.State -band [System.Windows.Forms.DrawItemState]::Selected) -and -not ($e.State -band [System.Windows.Forms.DrawItemState]::ComboBoxEdit)) { $IanitorTheme.SlateSel } else { $IanitorTheme.SlateRise })
            $b = New-Object System.Drawing.SolidBrush($back); $e.Graphics.FillRectangle($b, $e.Bounds); $b.Dispose()
            if ($e.Index -lt 0) { return }
            [System.Windows.Forms.TextRenderer]::DrawText($e.Graphics, [string]$s.Items[$e.Index], $IanitorTheme.UiFont, $e.Bounds,
                $(if ($s.Enabled) { $IanitorTheme.Text } else { $IanitorTheme.TextOff }), ([System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, EndEllipsis, NoPrefix'))
        })
    }
    $form.Controls.Add($Control)
}

$head = New-IanitorHeader -Text 'BIOS settings'; $form.Controls.Add($head)
$sub = New-IanitorLabel -Text ($Pc.Name + $(if ($Pc.Bios) { ', BIOS ' + $Pc.Bios })) -Dim; $form.Controls.Add($sub)
$warn = New-BsWarning ('A wrong BIOS setting can stop this PC from starting. Then the BIOS must be reset on the motherboard (battery or jumper).' +
    [Environment]::NewLine + 'Change only what you know, and change one thing at a time.')
$form.Controls.Add($warn)

$findLab = New-IanitorLabel -Text 'Search'; $form.Controls.Add($findLab)
$find = New-Object System.Windows.Forms.TextBox; $find.BorderStyle = 'FixedSingle'; Set-BsLook $find
$menuLab = New-IanitorLabel -Text 'Menu'; $form.Controls.Add($menuLab)
$menu = New-Object System.Windows.Forms.ComboBox; Set-BsLook $menu
$all = New-Object System.Windows.Forms.CheckBox
$all.Text = 'Show locked settings too'; $all.AutoSize = $true; $all.ForeColor = $IanitorTheme.Text; $all.Font = $IanitorTheme.UiFont
$form.Controls.Add($all)
$count = New-IanitorLabel -Text '' -Dim; $form.Controls.Add($count)

$lv = New-Object System.Windows.Forms.ListView
$lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.HideSelection = $false; $lv.MultiSelect = $false; $lv.ShowItemToolTips = $true
$lv.BackColor = $IanitorTheme.SlateDark; $lv.ForeColor = $IanitorTheme.Text; $lv.BorderStyle = 'FixedSingle'
$lv.Font = $IanitorTheme.UiFont; $lv.HeaderStyle = 'Nonclickable'
foreach ($c in @(@('Menu', 200), @('Setting', 330), @('Now', 190), @('New', 190))) { [void]$lv.Columns.Add($c[0], $c[1]) }
$form.Controls.Add($lv)

$name = New-IanitorLabel -Text '' -Heading; $name.AutoSize = $false; $form.Controls.Add($name)
$help = New-IanitorLabel -Text '' -Dim; $help.AutoSize = $false; $help.AutoEllipsis = $true; $form.Controls.Add($help)
$risk = New-BsWarning ''; $form.Controls.Add($risk)
$newLab = New-IanitorLabel -Text 'New value'; $form.Controls.Add($newLab)
$pick = New-Object System.Windows.Forms.ComboBox; Set-BsLook $pick
$type = New-Object System.Windows.Forms.TextBox; $type.BorderStyle = 'FixedSingle'; Set-BsLook $type
$useBtn = New-BsButton 'Use this value' 'edit' 140 { Set-BsNew $(if ($pick.Visible) { [string]$pick.SelectedItem } else { $type.Text.Trim() }) }
$defBtn = New-BsButton 'Use the default' 'factory' 150 { Set-BsNew (Get-BsPicked).Default }
$oneBtn = New-BsButton 'Undo this one' 'undo' 136 { Set-BsNew (Get-BsPicked).Value }

$clock = New-IanitorLabel -Text ''; $clock.Font = $IanitorTheme.HeadFont; $clock.ForeColor = $IanitorTheme.Amber; $form.Controls.Add($clock)
$status = New-IanitorLabel -Text ''; $status.AutoSize = $false; $form.Controls.Add($status)

$writeBtn = New-BsButton 'Write...' 'apply' 176 { Invoke-BsWrite } -Amber
$undoBtn = New-BsButton 'Undo all' 'undo' 104 { $script:New.Clear(); Update-BsList }
$backBtn = New-BsButton 'Put old values back...' 'restore' 186 { Invoke-BsPutBack }
$saveBtn = New-BsButton 'Save a copy' 'save' 124 { Invoke-BsSaveCopy }
$readBtn = New-BsButton 'Read again' 'read' 120 { Start-BsRead }
$closeBtn = New-IanitorButton -Text 'Close' -Width 90 -Height 30; $closeBtn.Add_Click({ $form.Close() }); $form.Controls.Add($closeBtn)

function Set-BsLayout {
    $w = $form.ClientSize.Width; $h = $form.ClientSize.Height; $in = $w - 40
    $at = { param($c, $x, $y) $c.Location = New-Object System.Drawing.Point([int]$x, [int]$y) }
    & $at $head 18 10; & $at $sub ($head.Right + 14) 18
    # labels get the full width: LiberNT draws text a little wider than it measures it, so AutoSize cuts the last letter
    $warn.Width = $in; & $at $warn 20 44
    $y = $warn.Bottom + 10
    & $at $findLab 20 ($y + 3); & $at $find ($findLab.Right + 6) $y; $find.Width = 210
    & $at $menuLab ($find.Right + 16) ($y + 3); & $at $menu ($menuLab.Right + 6) $y; $menu.Width = 220
    & $at $all ($menu.Right + 18) ($y + 2); & $at $count ($all.Right + 14) ($y + 3)
    $foot = $h - 44
    $b = $foot
    $x = 20
    foreach ($c in $writeBtn, $undoBtn, $backBtn, $saveBtn, $readBtn) { & $at $c $x $b; $x = $c.Right + 8 }
    & $at $closeBtn ($w - 20 - $closeBtn.Width) $b
    $s = $foot - 48
    & $at $clock 18 ($s - 3); & $at $status $(if ($clock.Text) { $clock.Right + 10 } else { 20 }) ($s + 2)
    $status.Size = New-Object System.Drawing.Size(($w - 20 - $status.Left), 40)
    $e = $s - 44
    & $at $newLab 20 ($e + 4); $x = $newLab.Right + 8
    foreach ($c in $pick, $type) { & $at $c $x $e; $c.Width = 250 }
    $x = $pick.Right + 10
    foreach ($c in $useBtn, $defBtn, $oneBtn) { & $at $c $x ($e - 2); $x = $c.Right + 8 }
    $risk.Width = $in
    $r = $e - 46; & $at $risk 20 $r
    $help.Size = New-Object System.Drawing.Size($in, 40); & $at $help 20 ($r - 42)
    $name.Size = New-Object System.Drawing.Size($in, 22); & $at $name 20 ($r - 66)
    & $at $lv 20 ($y + 36); $lv.Size = New-Object System.Drawing.Size($in, [Math]::Max(80, ($r - 74 - $y - 36)))
}

# ---------------------------------------------------------------- the list -------------------------------------------

function Get-BsPicked {
    if ($lv.SelectedItems.Count) { return $lv.SelectedItems[0].Tag }
}

function Update-BsList {
    $keep = (Get-BsPicked).Id
    $words = @($find.Text.Trim() -split '\s+' | Where-Object { $_ })
    $rows = New-Object System.Collections.Generic.List[System.Windows.Forms.ListViewItem]
    foreach ($s in $script:Settings) {
        if ($s.Locked -and -not $all.Checked) { continue }
        if ($menu.SelectedIndex -gt 0 -and $s.Menu -ne [string]$menu.SelectedItem) { continue }
        $text = $s.Menu + ' ' + $s.Name + ' ' + $s.Help
        if (@($words | Where-Object { $text.IndexOf($_, [StringComparison]::OrdinalIgnoreCase) -lt 0 }).Count) { continue }
        $it = New-Object System.Windows.Forms.ListViewItem($s.Menu)
        foreach ($t in $s.Name, $(if ($s.Value) { $s.Value } elseif ($s.Locked) { '(cannot be read)' } else { '(empty)' }), [string]$script:New[$s.Id]) { [void]$it.SubItems.Add($t) }
        $it.Tag = $s
        if ($script:New.ContainsKey($s.Id)) { $it.ForeColor = $IanitorTheme.Amber }
        elseif ($s.Locked) { $it.ForeColor = $IanitorTheme.TextDim }
        if ($s.Id -eq $keep) { $it.Selected = $true }
        $rows.Add($it)
    }
    $lv.BeginUpdate(); $lv.Items.Clear(); $lv.Items.AddRange($rows.ToArray()); $lv.EndUpdate()
    if ($lv.SelectedItems.Count) { $lv.SelectedItems[0].EnsureVisible() }
    $count.Text = '{0} of {1} settings' -f $rows.Count, $script:Settings.Count
    Update-BsPick
}

function Update-BsPick {
    # the part under the list: the chosen setting, and which buttons work
    $s = Get-BsPicked
    $free = -not $script:Job -and $script:Settings.Count
    $can = $free -and $s -and -not $s.Locked
    $name.Text = $(if ($Block) { 'The BIOS settings cannot be read on this start' } elseif ($s) { $s.Name } elseif ($script:Settings.Count) { 'Choose a setting in the list' } else { '' })
    $help.Text = $(if ($s) { $(if ($s.Locked) { $s.Locked + ' ' }) + $s.Help + $(if ($s.Default) { ' Default: ' + $s.Default + '.' }) } else { $Block })
    $risk.Text = $(if ($can) { Get-BsRisk $s } else { '' }); $risk.Visible = [bool]$risk.Text
    $list = [bool]($s -and $s.Options.Count)
    $pick.Visible = $list; $type.Visible = -not $list
    $want = $(if ($s -and $script:New.ContainsKey($s.Id)) { $script:New[$s.Id] } else { $s.Value })
    $pick.Items.Clear()
    if ($list) { [void]$pick.Items.AddRange($s.Options); $pick.SelectedIndex = $pick.Items.IndexOf([string]$want) }
    $type.Text = [string]$want
    foreach ($c in $pick, $type, $useBtn) { $c.Enabled = [bool]$can }
    $defBtn.Enabled = [bool]($can -and $s.Default -and $s.Default -cne $want)
    $oneBtn.Enabled = [bool]($can -and $script:New.ContainsKey($s.Id))
    $n = $script:New.Count
    $writeBtn.Text = $(if ($n) { 'Write ' + $n + $(if ($n -eq 1) { ' change...' } else { ' changes...' }) } else { 'Write...' })
    $writeBtn.Enabled = $undoBtn.Enabled = [bool]($free -and $n)
    $backBtn.Enabled = $saveBtn.Enabled = [bool]$free
    $readBtn.Enabled = [bool](-not $script:Job -and -not $Block)
}

function Set-BsNew([string]$Value) {
    $s = Get-BsPicked
    if ($Value -ceq $s.Value) { $script:New.Remove($s.Id) }
    elseif (-not $Value) { Set-BsStatus 'Type a value first.' 'Warn'; return }
    else { $script:New[$s.Id] = $Value }
    Set-BsStatus $(if ($script:New.Count) { 'Nothing is written yet. Press Write when the changes are right.' } else { '' })
    Update-BsList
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
    $was = [string]$menu.SelectedItem
    $menu.Items.Clear(); [void]$menu.Items.Add('All menus')
    foreach ($m in @($script:Settings | ForEach-Object { $_.Menu } | Select-Object -Unique | Where-Object { $_ })) { [void]$menu.Items.Add($m) }
    $menu.SelectedIndex = [Math]::Max(0, $menu.Items.IndexOf($was))
    Update-BsList
}

function Start-BsRead([scriptblock]$Then) {
    if ($Sample) { if (-not $script:Settings.Count) { Set-BsSettings (Get-BsSample) }; if ($Then) { & $Then }; return }
    $script:AfterRead = $Then
    Start-BsJob 'Reading the BIOS settings' (Get-BsListArguments) {
        param($r)
        if ($r.Error) { Write-BsLog ('not read: ' + $r.Error); Set-BsStatus ('The settings could not be read: ' + $r.Error) 'Bad'; return }
        Set-BsSettings @(ConvertFrom-BsList $r.Data)
        $can = @($script:Settings | Where-Object { -not $_.Locked }).Count
        Write-BsLog ('read: {0} settings, {1} can be changed' -f $script:Settings.Count, $can)
        if ($script:AfterRead) { & $script:AfterRead; return }
        Set-BsStatus ('Read at {0:HH:mm}. {1} of {2} settings can be changed.' -f (Get-Date), $can, $script:Settings.Count)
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
    $grid = New-Object System.Windows.Forms.ListView
    $grid.View = 'Details'; $grid.FullRowSelect = $true; $grid.HeaderStyle = 'Nonclickable'; $grid.BorderStyle = 'FixedSingle'
    $grid.BackColor = $IanitorTheme.SlateDark; $grid.ForeColor = $IanitorTheme.Text; $grid.Font = $IanitorTheme.UiFont
    foreach ($c in @(@('Setting', 340), @('Now', 180), @('New', 180))) { [void]$grid.Columns.Add($c[0], $c[1]) }
    $risks = New-Object System.Collections.Generic.List[string]
    foreach ($s in $script:Settings) {
        if (-not $script:New.ContainsKey($s.Id)) { continue }
        $it = New-Object System.Windows.Forms.ListViewItem($s.Menu + ': ' + $s.Name)
        [void]$it.SubItems.Add($s.Value); [void]$it.SubItems.Add($script:New[$s.Id]); [void]$grid.Items.Add($it)
        $k = Get-BsRisk $s
        if ($k -and -not $risks.Contains($k)) { $risks.Add($k) }
    }
    $grid.SetBounds(18, 18, 724, 190); $dlg.Controls.Add($grid)
    $y = 220
    foreach ($t in @($risks) + 'A wrong BIOS setting can stop this PC from starting. A copy of the values as they are now is saved first.') {
        $l = New-BsWarning $t; $l.Width = 724; $l.Location = New-Object System.Drawing.Point(18, $y)
        $dlg.Controls.Add($l); $y = $l.Bottom + 4
    }
    $yes = New-BsButton 'Write to the BIOS' 'apply' 176 { } -Amber
    $yes.DialogResult = 'OK'; $yes.Location = New-Object System.Drawing.Point(18, 394); $dlg.Controls.Add($yes)
    $no = New-IanitorButton -Text 'Cancel' -Width 100 -Height 30
    $no.DialogResult = 'Cancel'; $no.Location = New-Object System.Drawing.Point(642, 394); $dlg.Controls.Add($no)
    $dlg.CancelButton = $no; $dlg.ActiveControl = $no
    return ($dlg.ShowDialog($form) -eq 'OK')
}

function Invoke-BsWrite {
    if (-not (Confirm-BsWrite)) { return }
    if ($Sample) {
        foreach ($s in $script:Settings) { if ($script:New.ContainsKey($s.Id)) { $s.Value = $script:New[$s.Id] } }
        $script:New.Clear(); Update-BsList; Set-BsStatus 'Made-up PC: nothing was written.'; return
    }
    if (-not (Test-IanitorLive)) { Set-BsStatus 'BIOS settings are only written when Ianitor runs from its stick. Nothing was written.' 'Warn'; return }
    if (-not (Invoke-BsSaveCopy)) { Set-BsStatus 'Nothing was written, because the old values were not saved. Press Write again and choose a folder.' 'Warn'; return }
    $script:Todo = New-Object System.Collections.Generic.Queue[object]
    $script:Wrote = @{}        # Id -> the value as uefisettings gave it back (it writes 0x10 as 16)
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
    if (-not $script:Todo.Count -or $script:WriteError) { Start-BsRead { Complete-BsWrite }; return }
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
    Update-BsList
    if ($script:WriteError -or $wrong) { Set-BsStatus ($(if ($done) { $said + ' ' }) + 'Not written: ' + ((@($wrong) + $script:WriteError | Where-Object { $_ }) -join '; ')) 'Bad' }
    else { Set-BsStatus ($said + ' Restart, then check the effect: some BIOSes accept a value but do not use it.') 'Good' }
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
    $script:New = $r.Changes
    $n = $script:New.Count
    Set-BsStatus ($(if ($n) { 'The old values are in the New column ({0}). Press Write to put them back.' -f $n } else { 'This PC already has the values of that copy.' }) +
        $(if ($r.Missing) { ' {0} settings of the copy are no longer there or are locked.' -f $r.Missing })) $(if ($n) { 'Warn' } else { 'Good' })
    Update-BsList
}

# ---------------------------------------------------------------- start ----------------------------------------------

$find.Add_TextChanged({ Update-BsList })
$menu.Add_SelectedIndexChanged({ Update-BsList })
$all.Add_CheckedChanged({ Update-BsList })
$lv.Add_SelectedIndexChanged({ Update-BsPick })
$lv.Add_Resize({ $lv.Columns[1].Width = [Math]::Max(200, $lv.ClientSize.Width - 584) })
$form.Add_Resize({ Set-BsLayout })
$form.Add_FormClosing({
    param($s, $e)
    if ($script:Job -and $script:Todo) { $e.Cancel = $true; Set-BsStatus 'Wait until the writing has ended.' 'Warn' }
})
Register-IanitorErrorCatch -Tool 'bios' -Form $form -RenderPng $RenderPng -OnError { param($Text) Set-BsStatus $Text 'Bad' }
Set-BsLayout
Update-BsPick

$form.Add_Shown({
    if (-not $Block) { Start-BsRead }
    if (-not $RenderPng) { return }
    if ($Sample) {
        $script:New[$script:Settings[1].Id] = '5600'; $script:New[$script:Settings[7].Id] = 'Full speed'
        $lv.Items[1].Selected = $true; Update-BsList
        Set-BsStatus 'Nothing is written yet. Press Write when the changes are right.'
    }
    $bmp = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
    $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
    $bmp.Save($RenderPng, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
    $form.Close()
})
[void]$form.ShowDialog()
if ($RenderPng) { 'wrote ' + $RenderPng }
