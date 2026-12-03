# IanitorCommon.ps1 - shared WinForms helpers for the Ianitor own-tools.
# Consolidation discipline: every own-tool builds its window and controls through these,
# so they look identical and so the tools fold into one hub later with no restyle.
# Dot-source after the theme:  . "$PSScriptRoot\IanitorTheme.ps1" ; . "$PSScriptRoot\IanitorCommon.ps1"

. "$PSScriptRoot\IanitorTheme.ps1"
# the read-only hive reader, for Get-IanitorSavedSession (it ships beside this file; harmless when a tool loads it too)
if (-not (Get-Command Open-IhHive -ErrorAction SilentlyContinue) -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'IanitorHive.ps1'))) { . "$PSScriptRoot\IanitorHive.ps1" }
Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
Add-Type -AssemblyName System.Drawing -ErrorAction SilentlyContinue
[System.Windows.Forms.Application]::EnableVisualStyles()

function New-IanitorForm {
    param([string]$Title = 'Ianitor', [int]$Width = 720, [int]$Height = 520)
    $f = New-Object System.Windows.Forms.Form
    $f.Text = $Title
    $f.StartPosition = 'CenterScreen'
    # never bigger than the screen's free area (2 Dec: at 1024x768 PEroxide's 760 px went under the taskbar);
    # 16 px for the borders, 40 px for title bar + borders. The tools' pages scroll.
    try {
        $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
        if ($wa.Width -ge 480 -and $wa.Height -ge 360) {
            $Width = [Math]::Min($Width, $wa.Width - 16)
            $Height = [Math]::Min($Height, $wa.Height - 40)
        }
    } catch { }
    $f.ClientSize = New-Object System.Drawing.Size($Width, $Height)
    $f.BackColor = $IanitorTheme.Slate
    $f.ForeColor = $IanitorTheme.Text
    $f.Font = $IanitorTheme.UiFont
    $f.MinimumSize = New-Object System.Drawing.Size(420, 320)
    Set-IanitorIcon $f
    return $f
}

function Set-IanitorIcon($Form) {
    # the doorway icon in the title bar and the dock, instead of the WinForms default (Erlend, 30 Nov). In the PE it is
    # X:\Windows\Web\Ianitor\ianitor.ico (copied by the build); on the laptop, beside these scripts if present.
    foreach ($p in @((Join-Path $PSScriptRoot 'ianitor.ico'), 'X:\Windows\Web\Ianitor\ianitor.ico')) {
        if (Test-Path -LiteralPath $p) {
            try { $Form.Icon = New-Object System.Drawing.Icon $p; return } catch { }
        }
    }
}

function New-IanitorHeader {
    param([string]$Text)
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $Text
    $l.Font = $IanitorTheme.HeadFont
    $l.ForeColor = $IanitorTheme.Amber
    $l.UseMnemonic = $false   # show '&' literally ("Disks & hardware"), never as a shortcut-key marker (VM 30 Nov)
    $l.AutoSize = $true
    $l.BackColor = [System.Drawing.Color]::Transparent
    return $l
}

function New-IanitorLabel {
    param([string]$Text, [switch]$Dim, [switch]$Mono, [switch]$Heading)
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $Text
    $l.UseMnemonic = $false   # '&' was swallowed: the Changelog showed "Disks  hardware" (VM 30 Nov)
    $l.AutoSize = $true
    $l.BackColor = [System.Drawing.Color]::Transparent
    if ($Mono)    { $l.Font = $IanitorTheme.MonoFont }
    elseif ($Heading) { $l.Font = $IanitorTheme.UiFontBold }
    else          { $l.Font = $IanitorTheme.UiFont }
    if ($Dim)     { $l.ForeColor = $IanitorTheme.TextDim }
    elseif ($Heading) { $l.ForeColor = $IanitorTheme.WhiteWarm }
    else          { $l.ForeColor = $IanitorTheme.Text }
    return $l
}

function New-IanitorButton {
    param([string]$Text, [int]$Width = 100, [int]$Height = 28)
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Text
    $b.Size = New-Object System.Drawing.Size($Width, $Height)
    $b.FlatStyle = 'Flat'
    $b.BackColor = $IanitorTheme.SlateRise
    $b.ForeColor = $IanitorTheme.Text
    $b.Font = $IanitorTheme.UiFont
    $b.FlatAppearance.BorderColor = $IanitorTheme.Line
    $b.FlatAppearance.BorderSize = 1
    $b.FlatAppearance.MouseOverBackColor = $IanitorTheme.SlateSel
    $b.FlatAppearance.MouseDownBackColor = $IanitorTheme.SlateDark
    Set-IanitorRounded $b
    return $b
}

# rounded buttons (Erlend, 2 Dec 2026, 227A: "every button", 8 px like the panel's tiles and RodaPE's bars)
$IanitorButtonRadius = 8

function New-IanitorRoundPath([float]$X, [float]$Y, [float]$W, [float]$H, [float]$R) {
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    if (-not ($R -gt 0)) { $R = 8 }   # a tool that dot-sourced this inside a function cannot see $IanitorButtonRadius
    $d = [Math]::Min(2 * $R, [Math]::Min($W, $H))
    $p.AddArc($X, $Y, $d, $d, 180, 90); $p.AddArc($X + $W - $d, $Y, $d, $d, 270, 90)
    $p.AddArc($X + $W - $d, $Y + $H - $d, $d, $d, 0, 90); $p.AddArc($X, $Y + $H - $d, $d, $d, 90, 90)
    $p.CloseFigure()
    return , $p
}

function Show-IanitorGreyedButton($Button, $G) {
    # WinForms paints a greyed flat button's text in a dark shade of its own (nearly invisible on slate, Erlend 2 Dec,
    # A). Paint it again on top: the face in its back colour, the icon greyed, the text in TextOff.
    $face = $Button.BackColor
    if ($face.A -eq 0 -and $Button.Parent) { $face = $Button.Parent.BackColor }
    $br = New-Object System.Drawing.SolidBrush($face); $G.FillRectangle($br, $Button.ClientRectangle); $br.Dispose()
    $pad = $Button.Padding
    $r = New-Object System.Drawing.Rectangle(($pad.Left + 3), ($pad.Top + 2), ($Button.Width - $pad.Horizontal - 6), ($Button.Height - $pad.Vertical - 4))
    $img = $Button.Image
    if ($img) {
        $iy = $r.Top + [int](($r.Height - $img.Height) / 2)
        if ([string]$Button.TextImageRelation -eq 'ImageBeforeText' -or [string]$Button.ImageAlign -like '*Left') {
            [System.Windows.Forms.ControlPaint]::DrawImageDisabled($G, $img, $r.Left, $iy, $face)
            $shift = $img.Width + 4
            $r = New-Object System.Drawing.Rectangle(($r.Left + $shift), $r.Top, ($r.Width - $shift), $r.Height)
        } else {
            [System.Windows.Forms.ControlPaint]::DrawImageDisabled($G, $img, ($r.Left + [int](($r.Width - $img.Width) / 2)), $iy, $face)
        }
    }
    if (-not $Button.Text) { return }
    $flags = [System.Windows.Forms.TextFormatFlags]'VerticalCenter, EndEllipsis'
    $a = [string]$Button.TextAlign
    if ($img -and [string]$Button.TextImageRelation -eq 'ImageBeforeText') { $a = 'MiddleLeft' }   # text follows the icon, as WinForms draws it
    if ($a -like '*Left') { $flags = $flags -bor [System.Windows.Forms.TextFormatFlags]::Left }
    elseif ($a -like '*Right') { $flags = $flags -bor [System.Windows.Forms.TextFormatFlags]::Right }
    else { $flags = $flags -bor [System.Windows.Forms.TextFormatFlags]::HorizontalCenter }
    if ($Button.Text.Contains("`n")) { $flags = $flags -bor [System.Windows.Forms.TextFormatFlags]::WordBreak } else { $flags = $flags -bor [System.Windows.Forms.TextFormatFlags]::SingleLine }
    $off = $IanitorTheme.TextOff
    if (-not $off) { $off = [System.Drawing.Color]::FromArgb(165, 172, 186) }   # a tool with an older theme file
    [System.Windows.Forms.TextRenderer]::DrawText($G, $Button.Text, $Button.Font, $r, $off, $flags)
}

function Set-IanitorRounded($Button) {
    # WinForms has no corner radius: the button is clipped to a rounded shape (Region, kept in step with its size) and
    # its border is drawn smooth on top, in FlatAppearance.BorderColor - so a caller that turns the border amber (a
    # primary or selected button) still works. A button with no border colour (tabs) gets the shape only.
    $Button.FlatAppearance.BorderSize = 0
    $Button.Add_SizeChanged({
        param($snd, $ev)
        if ($snd.Width -lt 4 -or $snd.Height -lt 4) { return }
        $path = New-IanitorRoundPath 0 0 $snd.Width $snd.Height $IanitorButtonRadius
        $old = $snd.Region; $snd.Region = New-Object System.Drawing.Region($path); $path.Dispose()
        if ($old) { $old.Dispose() }
    })
    $Button.Add_Paint({
        param($snd, $ev)
        if (-not $snd.Enabled) { Show-IanitorGreyedButton $snd $ev.Graphics }
        $c = $snd.FlatAppearance.BorderColor
        if ($c.IsEmpty -or $c.A -eq 0) { return }
        if (-not $snd.Enabled -and $IanitorTheme -and $IanitorTheme.Line) { $c = $IanitorTheme.Line }   # a greyed button never keeps its amber edge
        $ev.Graphics.SmoothingMode = 'AntiAlias'
        $pen = New-Object System.Drawing.Pen($c, 1)
        $path = New-IanitorRoundPath 0.5 0.5 ($snd.Width - 1) ($snd.Height - 1) $IanitorButtonRadius
        $ev.Graphics.DrawPath($pen, $path); $pen.Dispose(); $path.Dispose()
    })
    # the shape for the size it has now (SizeChanged only fires on a change)
    if ($Button.Width -ge 4 -and $Button.Height -ge 4) {
        $path = New-IanitorRoundPath 0 0 $Button.Width $Button.Height $IanitorButtonRadius
        $Button.Region = New-Object System.Drawing.Region($path); $path.Dispose()
    }
}

function New-IanitorCard {
    # a bordered panel in the raised surface colour, for one item (one key, one disk, ...)
    param([int]$Width = 640, [int]$Height = 72)
    $p = New-Object System.Windows.Forms.Panel
    $p.Size = New-Object System.Drawing.Size($Width, $Height)
    $p.BackColor = $IanitorTheme.SlateRise
    $p.Padding = New-Object System.Windows.Forms.Padding(12, 8, 12, 8)
    # a thin amber left edge
    $p.Add_Paint({
        param($s, $e)
        $brush = New-Object System.Drawing.SolidBrush($IanitorTheme.Amber)
        $e.Graphics.FillRectangle($brush, 0, 0, 3, $s.Height)
        $brush.Dispose()
    }.GetNewClosure())
    return $p
}

function Invoke-IanitorRoleIcon {
    # 533A: a partition's role, drawn on a 16-unit grid at ($X, $Y), $Size px: fs (a disk cylinder), crypt (a padlock),
    # swap (two arrows), member (three stacked bars: part of a pool / RAID / LVM). Shared by Disks and Footgun.
    param($G, [string]$Role, [float]$X, [float]$Y, [float]$Size = 16, $Color = $null)
    if ($null -eq $Color) { $Color = $IanitorTheme.Amber }
    $k = $Size / 16.0
    $old = $G.SmoothingMode; $G.SmoothingMode = 'AntiAlias'
    $pen = New-Object System.Drawing.Pen($Color, [float][Math]::Max(1.1, 1.3 * $k)); $pen.LineJoin = 'Round'
    switch ($Role) {
        'crypt' {
            $G.DrawRectangle($pen, ($X + 3 * $k), ($Y + 7 * $k), (10 * $k), (7.5 * $k))
            $G.DrawArc($pen, ($X + 5 * $k), ($Y + 1.5 * $k), (6 * $k), (8 * $k), 180, 180)
            $G.DrawLine($pen, ($X + 5 * $k), ($Y + 5.5 * $k), ($X + 5 * $k), ($Y + 7 * $k)); $G.DrawLine($pen, ($X + 11 * $k), ($Y + 5.5 * $k), ($X + 11 * $k), ($Y + 7 * $k))
        }
        'swap' {
            $G.DrawLine($pen, ($X + 2 * $k), ($Y + 5 * $k), ($X + 13 * $k), ($Y + 5 * $k)); $G.DrawLine($pen, ($X + 13 * $k), ($Y + 5 * $k), ($X + 10 * $k), ($Y + 2 * $k))
            $G.DrawLine($pen, ($X + 14 * $k), ($Y + 11 * $k), ($X + 3 * $k), ($Y + 11 * $k)); $G.DrawLine($pen, ($X + 3 * $k), ($Y + 11 * $k), ($X + 6 * $k), ($Y + 14 * $k))
        }
        'member' {
            foreach ($yy in @(1.5, 6.5, 11.5)) { $G.DrawRectangle($pen, ($X + 1.5 * $k), ($Y + $yy * $k), (13 * $k), (3 * $k)) }
        }
        default {
            $G.DrawEllipse($pen, ($X + 2 * $k), ($Y + 1.5 * $k), (12 * $k), (4 * $k))
            $G.DrawLine($pen, ($X + 2 * $k), ($Y + 3.5 * $k), ($X + 2 * $k), ($Y + 12.5 * $k)); $G.DrawLine($pen, ($X + 14 * $k), ($Y + 3.5 * $k), ($X + 14 * $k), ($Y + 12.5 * $k))
            $G.DrawArc($pen, ($X + 2 * $k), ($Y + 10.5 * $k), (12 * $k), (4 * $k), 0, 180)
        }
    }
    $pen.Dispose(); $G.SmoothingMode = $old
}

function Set-IanitorClipboard {
    param([string]$Text)
    try { [System.Windows.Forms.Clipboard]::SetText($Text); return $true }
    catch { return $false }
}

function New-IanitorScrollPage {
    # A page that scrolls as ONE, with its scrollbar at the window edge, plus a docked bottom bar for the footnote and
    # Close (Erlend, 30 Nov: no small inner scroll box when the window has room). Returns @{ Root; Foot }: put the
    # heading, intro and an AutoSize card list in Root; call Add-IanitorPageFoot for the bar.
    param($Form)
    $foot = New-Object System.Windows.Forms.Panel
    $foot.Dock = 'Bottom'; $foot.Height = 92; $foot.BackColor = $IanitorTheme.Slate
    $Form.Controls.Add($foot)
    $root = New-Object System.Windows.Forms.Panel
    $root.Dock = 'Fill'; $root.BackColor = $IanitorTheme.Slate; $root.AutoScroll = $true
    $Form.Controls.Add($root); $root.BringToFront()
    return @{ Root = $root; Foot = $foot }
}

function New-IanitorCardList {
    # a column of cards that grows to fit (no scrollbar of its own; the page scrolls)
    param([int]$Y)
    $list = New-Object System.Windows.Forms.FlowLayoutPanel
    $list.Location = New-Object System.Drawing.Point(18, $Y)
    $list.FlowDirection = 'TopDown'; $list.WrapContents = $false
    $list.AutoSize = $true; $list.AutoSizeMode = 'GrowAndShrink'; $list.BackColor = $IanitorTheme.Slate
    $list.Padding = New-Object System.Windows.Forms.Padding(0, 0, 0, 12)
    return $list
}

function Add-IanitorPageFoot {
    # footnote + Close in the page's bottom bar. Close is placed from the bar's real size on every resize (an
    # Anchor=Right set while a docked panel is still unsized captures a wrong margin). The mouse wheel goes to the focused
    # control (Close), so it is passed on to the page.
    param($Page, $Form, [string]$Credit)
    $foot = $Page.Foot; $root = $Page.Root
    $c = New-IanitorCredit -Text $Credit
    $c.MaximumSize = New-Object System.Drawing.Size(560, 0); $c.Location = New-Object System.Drawing.Point(22, 10)
    $foot.Controls.Add($c)
    $btn = New-IanitorButton -Text 'Close' -Width 110 -Height 30
    $btn.Add_Click({ $Form.Close() }.GetNewClosure()); $foot.Controls.Add($btn)
    $place = { $btn.Location = New-Object System.Drawing.Point(($foot.ClientSize.Width - 136), ($foot.ClientSize.Height - 42)) }.GetNewClosure()
    & $place; $foot.Add_Resize($place)
    $wheel = { param($s, $e)
        $y = -$root.AutoScrollPosition.Y - $e.Delta
        $root.AutoScrollPosition = New-Object System.Drawing.Point(0, [Math]::Max(0, $y)) }.GetNewClosure()
    $btn.Add_MouseWheel($wheel); $Form.Add_MouseWheel($wheel)
    return $btn
}

# ---------------------------------------------------------------------------------------------------------------------
# The stick, a saved Windows session, and loaded hives: one rule each, shared by every tool (reviews 2 Dec 2026)
# ---------------------------------------------------------------------------------------------------------------------

function Find-IanitorStick {
    # 300: the IanitorPE stick's data drive ('E:'), or $null. A stick made by the builder holds \ianitorpe\stick.id,
    # a W11PPI stick \w11ppi\stick.id. X: (the PE itself) and network drives are never it; C: is tried last, so a
    # patient's disk is not taken first. The answer is kept for 15 s (a click must not probe 23 letters, 289);
    # -Fresh asks again.
    param([switch]$Fresh)
    $now = [DateTime]::UtcNow
    if (-not $Fresh -and $script:IcStickAt -and (($now - $script:IcStickAt).TotalSeconds -lt 15)) { return $script:IcStick }
    $found = $null
    $drives = @()
    try { $drives = @([System.IO.DriveInfo]::GetDrives()) } catch { }
    $order = @($drives | Where-Object { $_.Name -notlike 'C*' }) + @($drives | Where-Object { $_.Name -like 'C*' })
    foreach ($d in $order) {
        try {
            $l = $d.Name.Substring(0, 1).ToUpper()
            if ($l -eq 'X') { continue }
            if ($d.DriveType -eq [System.IO.DriveType]::Network -or $d.DriveType -eq [System.IO.DriveType]::NoRootDirectory) { continue }
            if (-not $d.IsReady) { continue }
            foreach ($m in @('ianitorpe\stick.id', 'w11ppi\stick.id')) {
                if ([System.IO.File]::Exists($d.Name + $m)) { $found = $l + ':'; break }
            }
            if ($found) { break }
        } catch { }
    }
    $script:IcStick = $found; $script:IcStickAt = $now
    return $found
}

function Get-IanitorSavedSession {
    # 265/310: does this Windows hold a saved session in hiberfil.sys (Fast startup, or a real Hibernate)? Windows
    # resuming from it does not know about changes made from the stick, and its file system can be damaged.
    # $Root: 'C:', 'C:\'. Returns @{ State = 'none' | 'empty' | 'session' | 'unknown'; FastStartup = 1 | 0 | $null;
    # Hiberfil = path }. FastStartup is read (read-only, nothing mounted) only when there is a session.
    param([string]$Root)
    $r = $Root.TrimEnd('\') + '\'
    $res = @{ State = 'none'; FastStartup = $null; Hiberfil = ($r + 'hiberfil.sys') }
    if (-not [System.IO.File]::Exists($res.Hiberfil)) { return $res }
    try {
        $fs = [System.IO.File]::Open($res.Hiberfil, 'Open', 'Read', 'ReadWrite')
        try { $buf = New-Object byte[] 4; $n = $fs.Read($buf, 0, 4) } finally { $fs.Close() }
        $sig = [System.Text.Encoding]::ASCII.GetString($buf, 0, [Math]::Max(0, $n))
        if ($sig -ieq 'HIBR' -or $sig -ieq 'WAKE' -or $sig -ieq 'RSTR') { $res.State = 'session' } else { $res.State = 'empty' }
    } catch { $res.State = 'unknown' }
    if ($res.State -eq 'empty') { return $res }
    if (Get-Command Open-IhHive -ErrorAction SilentlyContinue) {
        try {
            $h = Open-IhHive ($r + 'Windows\System32\config\SYSTEM')
            $cur = 1
            $sel = Get-IhKey $h 'Select'
            if ($null -ne $sel) { $c = Get-IhValue $h $sel 'Current'; if ($c) { $cur = [int]$c } }
            $k = Get-IhKey $h ('ControlSet{0:000}\Control\Session Manager\Power' -f $cur)
            if ($null -ne $k) { $v = Get-IhValue $h $k 'HiberbootEnabled'; if ($null -ne $v) { $res.FastStartup = [int]$v } }
            $h = $null
        } catch { }
    }
    return $res
}

function Get-IanitorSavedSessionText {
    # the plain words for a saved session (banner and confirm), or '' when there is none
    param($S)
    if (-not $S -or ($S.State -ne 'session' -and $S.State -ne 'unknown')) { return '' }
    if ($S.State -eq 'unknown') {
        return 'Could not read hiberfil.sys to see whether this Windows was shut down fully. If it was put to sleep with Fast startup or Hibernate, changes made from this stick can be lost, or damage the disk, when it wakes.'
    }
    if ($S.FastStartup -eq 0) {
        return 'This Windows was HIBERNATED with programs open (Fast startup is off). Changes made from this stick can be lost, or damage the disk, when it wakes. Discarding the saved session loses the open programs and any unsaved work in them.'
    }
    return 'This Windows was not shut down fully (Fast startup saved a session). Changes made from this stick can be lost, or damage the disk, when it wakes. Discarding the saved session is safe for Fast startup; if it was a real Hibernate, the open programs and unsaved work are lost.'
}

function New-IanitorSavedSessionBanner {
    # 310: a red banner for a Windows with a saved session, or $null. Width in pixels; the caller places it.
    param([string]$Root, [int]$Width = 640)
    $t = Get-IanitorSavedSessionText (Get-IanitorSavedSession $Root)
    if (-not $t) { return $null }
    $l = New-IanitorLabel -Text ('! ' + $t)
    $l.ForeColor = $IanitorTheme.Bad
    $l.Font = $IanitorTheme.UiFontBold
    $l.MaximumSize = New-Object System.Drawing.Size($Width, 0)
    return $l
}

function Confirm-IanitorSavedSession {
    # 310: call before the first write to a Windows. No saved session: $true at once. Otherwise asks "Discard the
    # saved session (delete hiberfil.sys) and go on / Cancel"; $true only when the session is gone. Asked once per
    # Windows per tool run. -Quiet (tests, no window): never asks, returns $true only when there is no session.
    param([string]$Root, $Owner, [switch]$Quiet)
    $key = $Root.TrimEnd('\').ToUpper()
    if (-not $script:IcSessionOk) { $script:IcSessionOk = @{} }
    if ($script:IcSessionOk[$key]) { return $true }
    $s = Get-IanitorSavedSession $Root
    $t = Get-IanitorSavedSessionText $s
    if (-not $t) { $script:IcSessionOk[$key] = $true; return $true }
    if ($Quiet) { return $false }
    $f = New-IanitorForm -Title 'Ianitor - saved Windows session' -Width 560 -Height 250
    $f.MinimumSize = New-Object System.Drawing.Size(560, 250)
    $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $h = New-IanitorLabel -Text 'This Windows was not shut down fully' -Heading
    $h.ForeColor = $IanitorTheme.Bad; $h.Location = New-Object System.Drawing.Point(20, 16); $f.Controls.Add($h)
    $b = New-IanitorLabel -Text $t
    $b.MaximumSize = New-Object System.Drawing.Size(520, 0); $b.Location = New-Object System.Drawing.Point(20, 46); $f.Controls.Add($b)
    $go = New-IanitorButton -Text 'Discard the saved session and go on' -Width 290 -Height 34
    $go.FlatAppearance.BorderColor = $IanitorTheme.Bad
    $go.Location = New-Object System.Drawing.Point(20, 196); $go.DialogResult = 'OK'; $f.Controls.Add($go)
    $no = New-IanitorButton -Text 'Cancel' -Width 120 -Height 34
    $no.Location = New-Object System.Drawing.Point(420, 196); $no.DialogResult = 'Cancel'; $f.Controls.Add($no)
    $f.AcceptButton = $no; $f.CancelButton = $no
    $ans = $(if ($Owner) { $f.ShowDialog($Owner) } else { $f.ShowDialog() })
    $f.Dispose()
    if ([string]$ans -ne 'OK') { return $false }
    try {
        $fi = New-Object System.IO.FileInfo $s.Hiberfil
        if ($fi.Exists) { $fi.Attributes = 'Normal'; $fi.Delete() }
    } catch {
        [void][System.Windows.Forms.MessageBox]::Show(('Could not delete ' + $s.Hiberfil + ': ' + $_.Exception.Message + "`r`nNothing was changed."), 'Ianitor')
        return $false
    }
    $script:IcSessionOk[$key] = $true
    return $true
}

function Test-IanitorHiveLoaded([string]$Name) {
    # is HKLM\<Name> loaded? (a stale mount from a killed run, or our own)
    $k = $null
    try { $k = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($Name); return ($null -ne $k) }
    catch { return $true }
    finally { if ($k) { $k.Close() } }
}

function Dismount-IanitorHive {
    # 268: unload HKLM\<Name>, with what makes it work: collect .NET's open keys first, then retry. $true when the
    # hive is gone (or was never loaded); $false when it is still loaded: the caller must say so ("restart the PE
    # before removing the disk").
    param([string]$Name, [int]$Tries = 6)
    $ErrorActionPreference = 'Continue'
    for ($i = 0; $i -lt $Tries; $i++) {
        [gc]::Collect(); [gc]::WaitForPendingFinalizers()
        $null = (& reg.exe unload ('HKLM\' + $Name) 2>&1)
        if ($LASTEXITCODE -eq 0) { return $true }
        if (-not (Test-IanitorHiveLoaded $Name)) { return $true }
        Start-Sleep -Milliseconds 400
    }
    return (-not (Test-IanitorHiveLoaded $Name))
}

function Mount-IanitorHive {
    # 268: reg load HKLM\<Name> from a hive file; a stale mount of the same name is unloaded first. Throws on failure.
    param([string]$Name, [string]$File)
    if (Test-IanitorHiveLoaded $Name) {
        if (-not (Dismount-IanitorHive $Name)) { throw ('HKLM\' + $Name + ' is still loaded from an earlier run and could not be closed. Restart the PE, then try again.') }
    }
    $ErrorActionPreference = 'Continue'
    $out = (& reg.exe load ('HKLM\' + $Name) $File 2>&1 | Out-String)
    if ($LASTEXITCODE -ne 0) { throw ('reg load failed: ' + $out.Trim()) }
}

function New-IanitorCredit {
    param([string]$Text)
    $l = New-IanitorLabel -Text $Text -Dim
    $l.Font = (New-Object System.Drawing.Font('Calibri', 9))
    return $l
}
