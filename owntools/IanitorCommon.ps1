# IanitorCommon.ps1 - shared WinForms helpers for the Ianitor own-tools.
# Consolidation discipline: every own-tool builds its window and controls through these,
# so they look identical and so the tools fold into one hub later with no restyle.
# Dot-source after the theme:  . "$PSScriptRoot\IanitorTheme.ps1" ; . "$PSScriptRoot\IanitorCommon.ps1"

. "$PSScriptRoot\IanitorTheme.ps1"
# the read-only hive reader, for Get-IanitorSavedSession (it ships beside this file; harmless when a tool loads it too)
if (-not (Get-Command Open-IhHive -ErrorAction SilentlyContinue) -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'IanitorHive.ps1'))) { . "$PSScriptRoot\IanitorHive.ps1" }
# 2607A2: THE live-system test (Test-IanitorWinLiveSystem), beside this file; without it every caller counts the system
# as NOT live (Test-IanitorLive below)
if (-not (Get-Command Test-IanitorWinLiveSystem -ErrorAction SilentlyContinue) -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'IanitorLive.ps1'))) { . "$PSScriptRoot\IanitorLive.ps1" }
# 2600B: on a system without Windows' Storage module (LiberNT), Ianitor's reading stand-in for Get-Disk, Get-Partition,
# Get-Volume and Get-PhysicalDisk (it defines nothing where the Storage module is there)
if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'IanitorStorageStandIn.ps1')) { . "$PSScriptRoot\IanitorStorageStandIn.ps1" }
# 2603A: hive mounting that falls back to RegLoadKeyW where reg.exe has no load (LiberNT); Mount-IanitorHive uses it
if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'IanitorRegLoad.ps1')) { . "$PSScriptRoot\IanitorRegLoad.ps1" }
function Test-IanitorLive {
    # the tools' one call for "is this a live system (WinPE, LiberNT live CD)?" (2607A2); fails closed
    if (-not (Get-Command Test-IanitorWinLiveSystem -ErrorAction SilentlyContinue)) { return $false }
    try { return [bool](Test-IanitorWinLiveSystem) } catch { return $false }
}
Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
Add-Type -AssemblyName System.Drawing -ErrorAction SilentlyContinue
[System.Windows.Forms.Application]::EnableVisualStyles()
# an error inside a window must never raise .NET's own error box (Erlend 4 Dec 2026): errors go to the handler that
# Register-IanitorErrorCatch adds (end of this file). The mode can only be set before the first control exists, so it
# is set here, as every tool loads this file first. It fails harmlessly when a window already exists.
try { [System.Windows.Forms.Application]::SetUnhandledExceptionMode([System.Windows.Forms.UnhandledExceptionMode]::CatchException) } catch { }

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
    # TEST WINDOWS NEVER SHOW ON SCREEN (Erlend 4 Dec 2026: Effigi -AutoJob test windows refreshed on his desktop
    # every few seconds for an hour). In test mode (the tool's -RenderPng, or IANITOR_TEST_OFFSCREEN=1 for a test
    # that drives a window another way) every window made here opens far off screen, fully transparent and out of
    # the taskbar. The tests take their pictures with DrawToBitmap, which draws the window itself, not the screen,
    # so the PNGs come out the same. A Shown handler puts the window back off screen if the tool re-centres it.
    Set-IanitorOffscreen $f
    # Esc does what the X does, so the tool's FormClosing rule asks (or refuses) first. A cancel button, not a KeyDown: an
    # open list or a name being typed in a tree takes Esc for itself. It sits outside the window because a hidden button
    # cannot be pressed. A dialog that sets its own CancelButton replaces it.
    $esc = New-Object System.Windows.Forms.Button
    $esc.Text = 'Close'; $esc.TabStop = $false
    $esc.Location = New-Object System.Drawing.Point(-1000, -1000)
    $f.Controls.Add($esc); $f.CancelButton = $esc
    return $f
}

function Confirm-IanitorChkdskClose($Run) {
    # $true = the window may close. Asks while Check disk ($Run, from Start-IanitorChkdsk) repairs a drive: the repair is a
    # program of its own and carries on, but nobody sees how it ends. In a test no box opens and
    # $env:IANITOR_TEST_CLOSEANSWERS = 'No' answers No.
    if (-not $Run -or -not $Run.Repair -or $Run.Proc.HasExited) { return $true }
    if (Test-IanitorOffscreen) { return ($env:IANITOR_TEST_CLOSEANSWERS -ne 'No') }
    $text = 'Check disk is repairing ' + $Run.Letter + ':. Close this window?' + "`r`n`r`n" +
            'The repair carries on and still writes its log, but you will not see it finish. Do not switch the PC off.'
    return ([System.Windows.Forms.MessageBox]::Show($text, 'Check disk', 'YesNo', 'Warning', 'Button2') -eq 'Yes')
}

function Set-IanitorOffscreen($Form) {
    # the test-mode guard above, for a dialog made with New-Object System.Windows.Forms.Form: call it right after.
    # Does nothing outside test mode.
    if (-not $Form -or -not (Test-IanitorOffscreen)) { return }
    $Form.StartPosition = 'Manual'
    $Form.Location = New-Object System.Drawing.Point(-20000, -20000)
    $Form.ShowInTaskbar = $false
    $Form.Opacity = 0
    # Roda (22 Dec 2026) takes this window as on the screen nearest to it. When that screen is one of Roda's rooms, Roda
    # moves the window to the middle of another screen, within 3 s. It leaves WS_EX_NOACTIVATE windows alone. Set in Load:
    # ShowDialog puts WinForms' own styles back after HandleCreated.
    $Form.Add_Load({ param($s, $e) $api = Get-IanitorWindowApi; [void]$api::SetWindowLongW($s.Handle, -20, ($api::GetWindowLongW($s.Handle, -20) -bor 0x08000000)) })
    $Form.Add_Shown({ param($s, $e) try { $s.Opacity = 0; $s.Location = New-Object System.Drawing.Point(-20000, -20000) } catch { } })
}

function Get-IanitorWindowApi {
    # user32's GetWindowLongW and SetWindowLongW, by Reflection.Emit (the PE has no C# compiler for Add-Type)
    if ($script:IcWindowApi) { return $script:IcWindowApi }
    $ab = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly((New-Object System.Reflection.AssemblyName 'IanitorWindowApi'), [System.Reflection.Emit.AssemblyBuilderAccess]::Run)
    $tb = $ab.DefineDynamicModule('IanitorWindowApi').DefineType('IanitorWindowApi', 'Public, Class, Sealed')
    foreach ($d in @(@('GetWindowLongW', [Type[]]@([IntPtr], [int])), @('SetWindowLongW', [Type[]]@([IntPtr], [int], [int])))) {
        $m = $tb.DefinePInvokeMethod($d[0], 'user32.dll', 'Public, Static, PinvokeImpl', 'Standard', [int], $d[1], 'Winapi', 'Unicode')
        $m.SetImplementationFlags('PreserveSig')
    }
    $script:IcWindowApi = $tb.CreateType()
    return $script:IcWindowApi
}

function Test-IanitorOffscreen {
    # True when the running tool is in test mode: its -RenderPng or -RenderAll is set (found through the caller
    # scopes, as every tool dot-sources this file), or one of the test switches the builder and Windows repair
    # document (-TestTool, -AutoBuild, -TestFacts, -AutoRun; 2468), or the environment says so. Real use is never
    # affected. Once seen, the answer is kept (event handlers do not always see the caller's variables).
    if ($env:IANITOR_TEST_OFFSCREEN -eq '1' -or $script:IcTestMode) { return $true }
    foreach ($n in @('RenderPng', 'RenderAll', 'TestTool', 'AutoBuild', 'TestFacts', 'AutoRun')) {
        if ([bool](Get-Variable -Name $n -ValueOnly -ErrorAction SilentlyContinue)) { $script:IcTestMode = $true; return $true }
    }
    return $false
}

function Set-IanitorIcon($Form, [string]$Own = '') {
    # the doorway icon in the title bar and the dock, instead of the WinForms default (Erlend, 30 Nov). In the PE it is
    # X:\Windows\Web\Ianitor\ianitor.ico (copied by the build); on the laptop, beside these scripts if present.
    # -Own: a tool's own icon file name (ianitor-disks-hardware.ico, 5 Dec 2026), tried first, the doorway if it is missing.
    # Without it the icon is <the running tool's script name>.ico when there is one (the rule the panel tile uses, 1 Dec 2026):
    # so Effigi, Fake drive check, TestDisk-I, Recover formatted disk and the wiper show their own logo in the title bar and
    # on the taskbar button, with no line in each tool. The tool is the outermost script on the call stack.
    $cands = New-Object System.Collections.Generic.List[string]
    $topDir = ''
    if (-not $Own) {
        try {
            $top = @(Get-PSCallStack | Where-Object { $_.ScriptName } | Select-Object -Last 1)
            if ($top.Count -gt 0 -and $top[0].ScriptName) { $Own = [System.IO.Path]::GetFileNameWithoutExtension([string]$top[0].ScriptName) + '.ico'; $topDir = [System.IO.Path]::GetDirectoryName([string]$top[0].ScriptName) }
        } catch { }
    }
    if ($Own) {
        if ($topDir) { $cands.Add((Join-Path $topDir $Own)) }
        $cands.Add((Join-Path $PSScriptRoot $Own)); $cands.Add('X:\Windows\Web\Ianitor\' + $Own)
    }
    $cands.Add((Join-Path $PSScriptRoot 'ianitor.ico')); $cands.Add('X:\Windows\Web\Ianitor\ianitor.ico')
    foreach ($p in $cands) {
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
    Set-IanitorCut $b
    return $b
}

# every button has its corners cut at 45 degrees, not rounded (Roda's design rules; 227A: "every button")
$IanitorButtonCut = 4

function New-IanitorCutPath([float]$X, [float]$Y, [float]$W, [float]$H, [float]$Cut) {
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    if (-not ($Cut -gt 0)) { $Cut = 4 }   # a tool that dot-sourced this inside a function cannot see $IanitorButtonCut
    $c = [Math]::Min($Cut, [Math]::Min($W, $H) / 2)
    $P2 = [System.Drawing.PointF]
    $p.AddPolygon([System.Drawing.PointF[]]@($P2::new($X + $c, $Y), $P2::new($X + $W - $c, $Y), $P2::new($X + $W, $Y + $c), $P2::new($X + $W, $Y + $H - $c),
        $P2::new($X + $W - $c, $Y + $H), $P2::new($X + $c, $Y + $H), $P2::new($X, $Y + $H - $c), $P2::new($X, $Y + $c)))
    return , $p
}

function Get-IanitorGreyedRect($Button, [switch]$Text) {
    # where Show-IanitorGreyedButton paints: the whole face, or (-Text) the text beside a left icon. The text may run to
    # the button's right edge (less the 2 px border): an AutoSize button is exactly as wide as its text, and keeping the
    # right padding here cut it to "Install the A..." (erbo2 first run, 6 Dec 2026; tests\builder\check.ps1 measures it)
    $pad = $Button.Padding
    $r = New-Object System.Drawing.Rectangle(($pad.Left + 3), ($pad.Top + 2), ($Button.Width - $pad.Left - 5), ($Button.Height - $pad.Vertical - 4))
    if ($Text -and $Button.Image) {
        $shift = $Button.Image.Width + 4
        $r = New-Object System.Drawing.Rectangle(($r.Left + $shift), $r.Top, ($r.Width - $shift), $r.Height)
    }
    return $r
}

function Show-IanitorGreyedButton($Button, $G) {
    # WinForms paints a greyed flat button's text in a dark shade of its own (nearly invisible on slate, Erlend 2 Dec,
    # A). Paint it again on top: the face in its back colour, the icon grey and faint, the text in TextFaint, no edge.
    $face = $Button.BackColor
    if ($face.A -eq 0 -and $Button.Parent) { $face = $Button.Parent.BackColor }
    $br = New-Object System.Drawing.SolidBrush($face); $G.FillRectangle($br, $Button.ClientRectangle); $br.Dispose()
    $r = Get-IanitorGreyedRect $Button
    $img = $Button.Image
    if ($img) {
        $iy = $r.Top + [int](($r.Height - $img.Height) / 2)
        $ix = $r.Left + [int](($r.Width - $img.Width) / 2)
        $left = ([string]$Button.TextImageRelation -eq 'ImageBeforeText' -or [string]$Button.ImageAlign -like '*Left')
        if ($left) { $ix = $r.Left }
        # the icon grey and faint (3 Dec, Erlend A: a greyed button must look clearly off; DrawImageDisabled stayed bright)
        $cm = New-Object System.Drawing.Imaging.ColorMatrix
        foreach ($i in 0..2) { foreach ($j in 0..2) { $cm[$i, $j] = 0.33 } }
        $cm[3, 3] = 0.35
        $ia = New-Object System.Drawing.Imaging.ImageAttributes; $ia.SetColorMatrix($cm)
        $G.DrawImage($img, (New-Object System.Drawing.Rectangle($ix, $iy, $img.Width, $img.Height)), 0, 0, $img.Width, $img.Height, [System.Drawing.GraphicsUnit]::Pixel, $ia)
        $ia.Dispose()
        if ($left) { $r = Get-IanitorGreyedRect $Button -Text }
    }
    if (-not $Button.Text) { return }
    $flags = [System.Windows.Forms.TextFormatFlags]'VerticalCenter, EndEllipsis'
    $a = [string]$Button.TextAlign
    if ($img -and [string]$Button.TextImageRelation -eq 'ImageBeforeText') { $a = 'MiddleLeft' }   # text follows the icon, as WinForms draws it
    if ($a -like '*Left') { $flags = $flags -bor [System.Windows.Forms.TextFormatFlags]::Left }
    elseif ($a -like '*Right') { $flags = $flags -bor [System.Windows.Forms.TextFormatFlags]::Right }
    else { $flags = $flags -bor [System.Windows.Forms.TextFormatFlags]::HorizontalCenter }
    if ($Button.Text.Contains("`n")) { $flags = $flags -bor [System.Windows.Forms.TextFormatFlags]::WordBreak } else { $flags = $flags -bor [System.Windows.Forms.TextFormatFlags]::SingleLine }
    # 3 Dec, Erlend A: TextOff (165,172,186) was too close to live text on slate; a greyed button's text is TextFaint now.
    # TextOff itself stays (lists use it for rows that cannot be picked).
    $off = $IanitorTheme.TextFaint
    if (-not $off) { $off = [System.Drawing.Color]::FromArgb(90, 102, 120) }   # a tool with an older theme file
    [System.Windows.Forms.TextRenderer]::DrawText($G, $Button.Text, $Button.Font, $r, $off, $flags)
}

function Set-IanitorCut($Button) {
    # WinForms draws square buttons: the button is clipped to the cut shape (Region, kept in step with its size) and
    # its border is drawn smooth on top, in FlatAppearance.BorderColor - so a caller that turns the border amber (a
    # primary or selected button) still works. A button with no border colour (tabs) gets the shape only.
    $Button.FlatAppearance.BorderSize = 0
    $Button.Add_SizeChanged({
        param($snd, $ev)
        if ($snd.Width -lt 4 -or $snd.Height -lt 4) { return }
        $path = New-IanitorCutPath 0 0 $snd.Width $snd.Height $IanitorButtonCut
        $old = $snd.Region; $snd.Region = New-Object System.Drawing.Region($path); $path.Dispose()
        if ($old) { $old.Dispose() }
    })
    $Button.Add_Paint({
        param($snd, $ev)
        if (-not $snd.Enabled) { Show-IanitorGreyedButton $snd $ev.Graphics }
        $c = $snd.FlatAppearance.BorderColor
        if ($c.IsEmpty -or $c.A -eq 0) { return }
        if (-not $snd.Enabled) { return }   # a greyed button has no edge at all (3 Dec, Erlend A; before: Line, never amber)
        $ev.Graphics.SmoothingMode = 'AntiAlias'
        $pen = New-Object System.Drawing.Pen($c, 1)
        $path = New-IanitorCutPath 0.5 0.5 ($snd.Width - 1) ($snd.Height - 1) $IanitorButtonCut
        $ev.Graphics.DrawPath($pen, $path); $pen.Dispose(); $path.Dispose()
    })
    # the shape for the size it has now (SizeChanged only fires on a change)
    if ($Button.Width -ge 4 -and $Button.Height -ge 4) {
        $path = New-IanitorCutPath 0 0 $Button.Width $Button.Height $IanitorButtonCut
        $Button.Region = New-Object System.Drawing.Region($path); $path.Dispose()
    }
    $Button.Add_Disposed({
        param($snd, $ev)
        if ($snd.Region) { $r = $snd.Region; $snd.Region = $null; $r.Dispose() }
    })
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
    # swap (two arrows), member (three stacked bars: part of a pool / RAID / LVM). Shared by Disks and Viper.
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

function Get-IanitorDiskKind {
    # 4 Dec 2026 (Erlend): what kind of disk it is, as a short text badge and a word. From the bus first (NVMe, USB, SD,
    # a virtual disk), then the media type Windows reports (HDD / SSD). A disk in a USB case says USB: that is what is
    # known for sure. Returns @{ Kind; Badge; Label }.
    param([string]$Bus, [string]$Media)
    $b = ([string]$Bus).Trim(); $m = ([string]$Media).Trim()
    if ($b -eq 'NVMe') { return @{ Kind = 'nvme'; Badge = 'NVMe'; Label = 'NVMe SSD' } }
    if ($b -eq 'USB') { return @{ Kind = 'usb'; Badge = 'USB'; Label = $(if ($m -eq 'SSD') { 'USB (an SSD inside)' } elseif ($m -eq 'HDD') { 'USB (a hard disk inside)' } else { 'USB' }) } }
    if ($b -in @('SD', 'MMC')) { return @{ Kind = 'sd'; Badge = 'SD'; Label = 'SD card' } }
    if ($b -in @('File Backed Virtual', 'File', 'Virtual')) { return @{ Kind = 'virtual'; Badge = 'VHD'; Label = 'Virtual disk' } }
    $bus = $(if ($b -and $b -notin @('Unknown', 'Spaces')) { ' (' + $b + ')' } else { '' })
    if ($m -eq 'HDD') { return @{ Kind = 'hdd'; Badge = 'HDD'; Label = ('Hard disk' + $bus) } }
    if ($m -eq 'SSD') { return @{ Kind = 'ssd'; Badge = 'SSD'; Label = ('SSD' + $bus) } }
    return @{ Kind = 'disk'; Badge = 'Disk'; Label = $(if ($b -and $b -ne 'Unknown') { $b + ' disk' } else { 'Disk' }) }
}

function Get-IanitorHealthColor([string]$Health) {
    # the colour of a disk's health answer; no answer, or "Unknown" (LiberNT), is grey and not a bad disk
    switch ($Health) {
        'Healthy'   { return $IanitorTheme.Good }
        'Warning'   { return $IanitorTheme.Warn }
        'Unhealthy' { return $IanitorTheme.Bad }
        default     { return $IanitorTheme.TextDim }
    }
}

function Get-IanitorDiskHealth {
    # what the disk's health answer and SMART say, in plain words, for the tools that read a whole disk (Salvage,
    # TestDisk-I, PhotoRec). Level: ok | warn | unknown | image. "Unknown" is no answer, not a bad one: LiberNT gives it
    # for every disk.
    param($Disk, [string]$ImageText, [string]$ReadText)
    $known = ($Disk.Health -and $Disk.Health -ne 'Unknown')
    $lines = @()
    if ($known -and $Disk.Health -notin @('Healthy', 'OK')) { $lines += ('Windows reports this disk''s health as "' + $Disk.Health + '".') }
    if ($null -ne $Disk.ReadUnc -and [int]$Disk.ReadUnc -gt 0) { $lines += ([string]$Disk.ReadUnc + ' read errors the disk could not correct (SMART).') }
    if ($null -ne $Disk.Wear -and [int]$Disk.Wear -ge 90) { $lines += ([string]$Disk.Wear + ' % of its life is used (SMART).') }
    if ($lines.Count) { return @{ Level = 'warn'; Lines = $lines } }
    if ($Disk.Kind -eq 'image' -and -not $Disk.Health) { return @{ Level = 'image'; Lines = @('An image file: ' + $ImageText) } }
    if (-not $known) { return @{ Level = 'unknown'; Lines = @('Its health (SMART) could not be read. ' + $ReadText) } }
    $t = 'Health (SMART): no warning signs.'; if (-not $Disk.CountersOk) { $t = 'Health: Windows says healthy (the detailed SMART counters could not be read).' }
    return @{ Level = 'ok'; Lines = @($t) }
}

function Invoke-IanitorDiskBadge {
    # the badge for Get-IanitorDiskKind (Erlend 4 Dec: text, not pictures): the short name in a cut-corner box, the same in
    # every language. Drawn in the rectangle ($X, $Y, $W, $H).
    param($G, [string]$Text, [float]$X, [float]$Y, [float]$W, [float]$H, $Color = $null)
    if ($null -eq $Color) { $Color = $IanitorTheme.Amber }
    $old = $G.SmoothingMode; $G.SmoothingMode = 'AntiAlias'
    $path = New-IanitorCutPath $X $Y $W $H 3
    $pen = New-Object System.Drawing.Pen($Color, 1.5); $G.DrawPath($pen, $path)
    $f = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold); $b = New-Object System.Drawing.SolidBrush($Color)
    $sf = New-Object System.Drawing.StringFormat; $sf.Alignment = 'Center'; $sf.LineAlignment = 'Center'
    $G.TextRenderingHint = 'ClearTypeGridFit'
    $G.DrawString($Text, $f, $b, (New-Object System.Drawing.RectangleF($X, $Y, $W, $H)), $sf)
    $pen.Dispose(); $path.Dispose(); $f.Dispose(); $b.Dispose(); $sf.Dispose(); $G.SmoothingMode = $old
}

function Set-IanitorClipboard {
    param([string]$Text)
    try { [System.Windows.Forms.Clipboard]::SetText($Text); return $true }
    catch { return $false }
}

# 1851A: a report with the private details hidden, to paste into a forum, a bug report or a chat. It works by pattern,
# so it can miss a detail it does not know; every button that uses it says so (Copy-IanitorMasked). -Names are extra
# words to hide; the names of the PCs whose Windows is on a drive here (Get-IanitorPcNames), and this system's own name
# and user name, are always hidden. Keys the tools read from a PC (BitLocker, Wi-Fi) never go into a report in the first
# place.
function ConvertTo-IanitorMasked {
    param([AllowEmptyString()][string]$Text, [string[]]$Names = @())
    $t = $Text
    foreach ($n in @($Names + @($env:COMPUTERNAME, $env:USERNAME) | Where-Object { $_ -and $_.Length -ge 3 -and $_ -ine 'SYSTEM' } | Select-Object -Unique)) {   # IanitorPE runs as SYSTEM: that name would mangle every "system" in a report
        $t = [regex]::Replace($t, '(?i)(?<!\w)' + [regex]::Escape($n) + '(?!\w)', '<name>')
    }
    $rules = @(
        @('(?im)^(\s*(?:serial(?:\s*number)?|key content|password)(?:\s*[:=]\s*|\s{2,})).+$', '$1<hidden>'),
        @('(?im)^(\s*(?:SSID(?: \d+)?|(?:All|Current) User Profile)\s*:\s*).+$', '$1<hidden>'),   # netsh's Wi-Fi lists
        # any other serial number: "Disk serial: X, ...", "SerialNumber=X", "S/N X" (without a separator only a word with a digit in it)
        @('(?i)((?:serial(?:\s*(?:number|no\.?|nr\.?))?|\bS/N|\bSN)"?(?:\s*[:=]\s*|\s{2,}))(?!<hidden>)\S.*?(?=\s{2,}|\s*[,;|)}<\r\n]|\s+[\w/]+\s*[:=]|\s*$)', '$1<hidden>'),
        @('(?i)((?:serial(?:\s*(?:number|no\.?|nr\.?))?|\bS/N)\s+)(?=[\w./-]*\d)[\w./-]{4,}', '$1<hidden>'),
        # names in an event's data ("TargetUserName=X, ...") and in logs ("Computer name: X"); Windows' own accounts stay
        @('(?i)((?:SSID|ProfileName|User ?Name|Account ?Name|Computer ?Name|Host ?Name|WorkstationName|MachineName|DomainName)"?\s*[:=]\s*)(?!(?:SYSTEM|LOCAL SERVICE|NETWORK SERVICE|NT AUTHORITY|-)\s*(?:[,;}<\r\n]|$))[^\s,].*?(?=\s*,\s*\w+\s*=|\s*[;|}<\r\n]|\s{2,}|\s*$)', '$1<hidden>'),
        # a user folder: the whole name up to the next backslash or quote; else its first word and the capitalised ones after it
        @('(?i)(?<=\\Users\\)(?:<name>|[^\\/:*?"<>|\r\n]*[^\\/:*?"<>|\s](?=[\\"])|[^\\\s"<>|]+(?-i: \p{Lu}[^\\\s"<>|:,;.)]*(?=[\s,;.)]|$))*)', '<user>'),
        @('\b[0-9A-Z]{5}(?:-[0-9A-Z]{5}){4}\b', '<product key>'),
        @('\b\d{6}(?:-\d{6}){7}\b', '<BitLocker key>'),
        @('\b\d{4}(?:-\d{4}){4,}(?:-\d{1,4})?\b', '<serial>'),   # a firmware serial inside a file name (efiboot-1013-7322-...)
        @('\bS-1-\d+(?:-\d+){2,}\b', '<SID>'),
        @('\b[0-9A-Fa-f]{2}(?:[:-][0-9A-Fa-f]{2}){5}\b', '<MAC>'),
        @('[\w.+-]+@[\w-]+(?:\.[\w-]+)+', '<e-mail>'),
        @('\b(?:25[0-5]|2[0-4]\d|1?\d?\d)(?:\.(?:25[0-5]|2[0-4]\d|1?\d?\d)){3}\b', '<IP>'),
        @('(?i)\b[0-9a-f]{1,4}(?::[0-9a-f]{0,4}){3,7}\b', '<IPv6>'),
        @('(?i)(?<![\w:.])(?=[0-9a-f:]*[0-9a-f])(?:[0-9a-f]{1,4}(?::[0-9a-f]{1,4}){0,6})?::(?:[0-9a-f]{1,4}(?::[0-9a-f]{1,4}){0,6})?(?![\w:])', '<IPv6>')   # a short one: fe80::1
    )
    foreach ($r in $rules) { $t = [regex]::Replace($t, $r[0], $r[1]) }
    return $t
}

function Get-IanitorPcNames {
    # the computer name and the user folder names of every Windows on a drive (in the PE the running names are the PE's own)
    param([string[]]$Roots = @([System.IO.DriveInfo]::GetDrives() | ForEach-Object { $_.Name }))
    $common = @('Public', 'Default', 'Default User', 'All Users', 'Administrator', 'Admin', 'User', 'Owner', 'Guest', 'Windows')   # they name nobody, and are words in every report
    $names = @()
    foreach ($r in $Roots) {
        if (-not (Test-Path -LiteralPath (Join-Path $r 'Windows\System32\config') -ErrorAction SilentlyContinue)) { continue }
        $names += @(Get-ChildItem -LiteralPath (Join-Path $r 'Users') -Directory -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.Name } | Where-Object { $common -notcontains $_ })
        try {
            $h = Open-IhHive (Join-Path $r 'Windows\System32\config\SYSTEM')
            $cur = [int](Get-IhValue $h (Get-IhKey $h 'Select') 'Current')
            $names += [string](Get-IhValue $h (Get-IhKey $h ('ControlSet{0:D3}\Control\ComputerName\ComputerName' -f $cur)) 'ComputerName')
        } catch { }   # the running Windows' own hive is locked: $env:COMPUTERNAME is that name
    }
    return $names
}

# The one place the "details hidden" buttons go through: copies the masked text and returns the line the window shows.
function Copy-IanitorMasked {
    param([AllowEmptyString()][string]$Text, [string[]]$Names = @())
    if (Set-IanitorClipboard -Text (ConvertTo-IanitorMasked -Text $Text -Names ($Names + (Get-IanitorPcNames)))) {
        return @{ Ok = $true; Text = 'Copied with private details hidden. It works by pattern and can miss something: read it before you send it.' }
    }
    return @{ Ok = $false; Text = 'Copying failed (no clipboard here). Use Save instead.' }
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
    # -LinkText / -LinkAction (4 Dec 2026): the first LinkText in the credit becomes a link that runs LinkAction.
    param($Page, $Form, [string]$Credit, [string]$LinkText = '', [scriptblock]$LinkAction = $null)
    $foot = $Page.Foot; $root = $Page.Root
    $at = $(if ($LinkText -and $LinkAction) { $Credit.IndexOf($LinkText) } else { -1 })
    if ($at -ge 0) {
        $c = New-Object System.Windows.Forms.LinkLabel
        $c.Text = $Credit; $c.AutoSize = $true; $c.BackColor = [System.Drawing.Color]::Transparent
        $c.Font = (New-Object System.Drawing.Font('Calibri', 9)); $c.ForeColor = $IanitorTheme.TextDim
        $c.LinkArea = New-Object System.Windows.Forms.LinkArea($at, $LinkText.Length)
        $c.LinkColor = $IanitorTheme.Amber; $c.ActiveLinkColor = $IanitorTheme.Amber; $c.VisitedLinkColor = $IanitorTheme.Amber
        $c.LinkBehavior = 'HoverUnderline'
        $c.Add_LinkClicked($LinkAction)
    } else { $c = New-IanitorCredit -Text $Credit }
    # the credit runs up to Close, following the window's width (Erlend 4 Dec: a fixed 560 px cap wrapped it short)
    $c.MaximumSize = New-Object System.Drawing.Size(560, 0); $c.Location = New-Object System.Drawing.Point(22, 10)
    $foot.Controls.Add($c)
    $btn = New-IanitorButton -Text 'Close' -Width 110 -Height 30
    $btn.Add_Click({ $Form.Close() }.GetNewClosure()); $foot.Controls.Add($btn)
    $place = {
        $btn.Location = New-Object System.Drawing.Point(($foot.ClientSize.Width - 136), ($foot.ClientSize.Height - 42))
        $c.MaximumSize = New-Object System.Drawing.Size([Math]::Max(300, $foot.ClientSize.Width - 22 - 136 - 24), 0)
    }.GetNewClosure()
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

function Find-IanitorPart {
    # the full path of <drive>\ianitorpe\<Rel>, or $null: a program that ships on the stick. The stick comes first, then
    # the live system's own drive, because a LiberNT CD carries these programs on X:. Only for running programs: what a
    # tool saves goes to Find-IanitorStick, because X: is memory and is lost at restart.
    param([string]$Rel)
    $drives = @(Find-IanitorStick)
    if (Test-IanitorLive) { $drives += $env:SystemDrive }
    foreach ($d in $drives) {
        if (-not $d) { continue }
        $p = $d + '\ianitorpe\' + $Rel
        if (Test-Path -LiteralPath $p) { return $p }
    }
    return $null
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
        return 'Ianitor could not read hiberfil.sys, so it does not know if Windows was shut down completely. If it was not and you change files now, Windows can lose them or damage the disk at its next start. You can discard the saved session. This deletes hiberfil.sys. You lose all unsaved work in open programs, and this cannot be undone.'
    }
    if ($S.FastStartup -eq 0) {
        return 'Windows was not shut down completely. If you change files now, Windows can lose them or damage the disk at its next start. You can discard the saved session. This deletes hiberfil.sys. You lose all unsaved work in open programs, and this cannot be undone.'
    }
    return 'Windows was not shut down completely (saved session). If you change files now, Windows can lose them or damage the disk at its next start. You can discard the saved session. This deletes hiberfil.sys and cannot be undone. After Fast startup you lose nothing. After Hibernate you lose all unsaved work in open programs.'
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
    # -Before: runs after the answer, right before the file is deleted; when it gives $false, nothing is deleted.
    param([string]$Root, $Owner, [switch]$Quiet, [scriptblock]$Before)
    $key = $Root.TrimEnd('\').ToUpper()
    if (-not $script:IcSessionOk) { $script:IcSessionOk = @{} }
    if ($script:IcSessionOk[$key]) { return $true }
    $s = Get-IanitorSavedSession $Root
    $t = Get-IanitorSavedSessionText $s
    if (-not $t) { $script:IcSessionOk[$key] = $true; return $true }
    if ($Quiet) { return $false }
    $f = New-IanitorForm -Title 'Ianitor - Saved Windows session' -Width 560 -Height 270
    $f.MinimumSize = New-Object System.Drawing.Size(560, 270)
    $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $h = New-IanitorLabel -Text 'Saved Windows session' -Heading
    $h.ForeColor = $IanitorTheme.Bad; $h.Location = New-Object System.Drawing.Point(20, 16); $f.Controls.Add($h)
    $b = New-IanitorLabel -Text $t
    $b.MaximumSize = New-Object System.Drawing.Size(520, 0); $b.Location = New-Object System.Drawing.Point(20, 46); $f.Controls.Add($b)
    $go = New-IanitorButton -Text 'Discard session and continue' -Width 290 -Height 34
    $go.FlatAppearance.BorderColor = $IanitorTheme.Bad
    $go.Location = New-Object System.Drawing.Point(20, 216); $go.DialogResult = 'OK'; $f.Controls.Add($go)
    $no = New-IanitorButton -Text 'Cancel' -Width 120 -Height 34
    $no.Location = New-Object System.Drawing.Point(420, 216); $no.DialogResult = 'Cancel'; $f.Controls.Add($no)
    $f.AcceptButton = $no; $f.CancelButton = $no
    $ans = $(if ($Owner) { $f.ShowDialog($Owner) } else { $f.ShowDialog() })
    $f.Dispose()
    if ([string]$ans -ne 'OK') { return $false }
    if ($Before -and -not (& $Before)) { return $false }
    try {
        $fi = New-Object System.IO.FileInfo $s.Hiberfil
        if ($fi.Exists) { $fi.Attributes = 'Normal'; $fi.Delete() }
    } catch {
        [void][System.Windows.Forms.MessageBox]::Show(('Could not delete the saved session on ' + (Split-Path -Path $s.Hiberfil -Qualifier) + '. Nothing was changed. Start Windows, shut it down completely, then try again.'), 'Ianitor - Saved Windows session')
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
        if (Get-Command Invoke-IanitorRegUnload -ErrorAction SilentlyContinue) {
            # 2603A: reg.exe unload, or RegUnLoadKeyW where reg.exe has none (LiberNT)
            if ((Invoke-IanitorRegUnload -Key ('HKLM\' + $Name)).Ok) { return $true }
        } else {
            $null = (& reg.exe unload ('HKLM\' + $Name) 2>&1)
            if ($LASTEXITCODE -eq 0) { return $true }
        }
        if (-not (Test-IanitorHiveLoaded $Name)) { return $true }
        Start-Sleep -Milliseconds 400
    }
    return (-not (Test-IanitorHiveLoaded $Name))
}

function Mount-IanitorHive {
    # 268: reg load HKLM\<Name> from a hive file; a stale mount of the same name is unloaded first. Throws on failure.
    # -ReadOnly: the caller changes nothing in it (LiberNT then loads a copy, IanitorRegLoad.ps1)
    param([string]$Name, [string]$File, [switch]$ReadOnly)
    if (Test-IanitorHiveLoaded $Name) {
        if (-not (Dismount-IanitorHive $Name)) { throw 'Ianitor could not close the Windows registry it opened earlier. Restart Ianitor, then try again.' }
    }
    $ErrorActionPreference = 'Continue'
    if (Get-Command Invoke-IanitorRegLoad -ErrorAction SilentlyContinue) {
        # 2603A: reg.exe load, or RegLoadKeyW where reg.exe has none (LiberNT)
        $r = Invoke-IanitorRegLoad -Key ('HKLM\' + $Name) -File $File -ReadOnly:$ReadOnly
        if (-not $r.Ok) { throw ('The Windows registry could not be opened: ' + ([string]$r.Text).Trim()) }
        return
    }
    $out = (& reg.exe load ('HKLM\' + $Name) $File 2>&1 | Out-String)
    if ($LASTEXITCODE -ne 0) { throw ('The Windows registry could not be opened: ' + $out.Trim()) }
}

function New-IanitorCredit {
    param([string]$Text)
    $l = New-IanitorLabel -Text $Text -Dim
    $l.Font = (New-Object System.Drawing.Font('Calibri', 9))
    return $l
}

# ---------------------------------------------------------------------------------------------------------------------
# A disk's own ID and layout, one line for every disk picker (findings 5 and 9, 3 Dec 2026 round): two disks of the
# same model and size (two "Msft Virtual Disk 512 MB", two identical drives behind USB bridges that hide the serial)
# must not look the same, and a tool must not take one for the other.
#   GPT  -> 'GUID 3f2a9c1e' (the disk GUID, first 8 hex)      MBR -> 'sig 1e131e13' (the disk signature)
#   none -> 'no table'
# A quick format keeps both, so a formatted disk still has the ID it had.
# ---------------------------------------------------------------------------------------------------------------------

function Get-IanitorDiskIds {
    # every disk's ID, by disk number: @{ <n> = @{ Style; Guid; Signature; Short; Key; UniqueId; Location } }.
    # One Get-Disk call; an empty table when it fails (the pickers then show no ID, as before).
    $out = @{}
    $all = @(); try { $all = @(Get-Disk -ErrorAction Stop) } catch { }
    foreach ($d in $all) { $out[[int]$d.Number] = (ConvertTo-IanitorDiskId -Style ([string]$d.PartitionStyle) -Guid ([string]$d.Guid) -Signature $d.Signature -UniqueId ([string]$d.UniqueId) -Location ([string]$d.Location)) }
    return $out
}

function ConvertTo-IanitorDiskId {
    # the ID from what Get-Disk (or a test) gives. Key is what a tool matches on: 'gpt-<guid>', 'mbr-<sig>' or 'raw'.
    param([string]$Style, [string]$Guid = '', $Signature = $null, [string]$UniqueId = '', [string]$Location = '')
    $g = ($Guid -replace '[{}]', '').Trim().ToLowerInvariant()
    $sig = [uint32]0; if ($null -ne $Signature -and [string]$Signature -ne '') { try { $sig = [uint32]$Signature } catch { } }
    $short = 'no table'; $key = 'raw'
    if ($Style -eq 'GPT' -and $g) { $short = 'GUID ' + $g.Substring(0, [Math]::Min(8, $g.Length)); $key = 'gpt-' + $g }
    elseif ($Style -eq 'MBR') { $short = 'sig ' + $sig.ToString('x8'); $key = 'mbr-' + $sig.ToString('x8') }
    elseif ($Style -eq 'GPT') { $short = 'GPT'; $key = 'gpt-' }
    return @{ Style = $Style; Guid = $g; Signature = $sig; Short = $short; Key = $key; UniqueId = $UniqueId; Location = $Location }
}

function Format-IanitorDiskLayout {
    # 'GPT, 4 partitions: SYSTEM FAT32, WINDOWS NTFS, Recovery NTFS, 1 more'  /  'MBR, 1 partition: DATA NTFS'  /
    # 'no partitions'. Partitions in Viper's shape (Label, FileSystem; Size for the order is not needed).
    param([string]$Style, $Partitions, [int]$Show = 3)
    $ps = @(@($Partitions) | Where-Object { $_ })
    $st = $(if ($Style -and $Style -ne 'RAW') { $Style + ', ' } else { '' })
    if (-not $ps.Count) { return ($st + 'no partitions') }
    $names = @(foreach ($p in ($ps | Select-Object -First $Show)) {
        $l = ([string]$p.Label).Trim(); $f = ([string]$p.FileSystem).Trim()
        if ($l -and $f) { $l + ' ' + $f } elseif ($f) { $f } elseif ($l) { $l } else { 'no file system' }
    })
    if ($ps.Count -gt $Show) { $names += ([string]($ps.Count - $Show) + ' more') }
    return ($st + $ps.Count + ' partition' + $(if ($ps.Count -ne 1) { 's' } else { '' }) + ': ' + ($names -join ', '))
}

function Format-IanitorDiskLine {
    # one picker line, the ID right after the number so it shows even when the line is cut:
    #   'Disk 4  GUID 3f2a9c1e  "Msft Virtual Disk"  512.0 MB  SAS  GPT, 1 partition: DATA NTFS'
    #   (+ '  serial ...A1F3' when there is one). $Id from Get-IanitorDiskIds; -Tail gives only what follows the bus.
    param([int]$Number = -1, [string]$Model = '', [string]$SizeText = '', [string]$Bus = '', $Id = $null, $Partitions = @(), [string]$Serial = '', [switch]$Tail)
    $lay = Format-IanitorDiskLayout -Style $(if ($Id) { [string]$Id.Style } else { '' }) -Partitions $Partitions
    $s = ([string]$Serial).Trim(); $sn = ''
    if ($s.Length -gt 4) { $sn = '  serial ...' + $s.Substring($s.Length - 4) } elseif ($s) { $sn = '  serial ' + $s }
    if ($Tail) { return ($lay + $sn) }
    $t = 'Disk ' + $Number
    if ($Id) { $t += ('  ' + $Id.Short) }
    if ($Model) { $t += ('  "' + $Model + '"') }
    if ($SizeText) { $t += ('  ' + $SizeText) }
    if ($Bus) { $t += ('  ' + $Bus) }
    return ($t + '  ' + $lay + $sn)
}

# ---------------------------------------------------------------------------------------------------------------------
# Ianitor's own folder picker (finding 6, 3 Dec 2026 round): the Windows one (FolderBrowserDialog) is EMPTY in WinPE,
# which has no shell namespace, so no folder could be chosen. Drives and folders as a tree, a typed path, New folder.
# ---------------------------------------------------------------------------------------------------------------------

function New-IanitorPickIcon([string]$Kind) {
    $bmp = New-Object System.Drawing.Bitmap(16, 16); $g = [System.Drawing.Graphics]::FromImage($bmp); $g.SmoothingMode = 'AntiAlias'
    $pen = New-Object System.Drawing.Pen($IanitorTheme.Amber, [float]1.4); $br = New-Object System.Drawing.SolidBrush($IanitorTheme.Amber)
    switch ($Kind) {
        'drive'  { $g.DrawRectangle($pen, 1.5, 4.5, 13, 8); $g.DrawLine($pen, 1.5, 9.5, 14.5, 9.5); $g.FillEllipse($br, 11, 10.4, 1.8, 1.8) }
        'folder' { $g.DrawPolygon($pen, [System.Drawing.PointF[]]@((New-Object System.Drawing.PointF(1.5, 3.5)), (New-Object System.Drawing.PointF(6, 3.5)), (New-Object System.Drawing.PointF(7.5, 5)), (New-Object System.Drawing.PointF(14.5, 5)), (New-Object System.Drawing.PointF(14.5, 13.5)), (New-Object System.Drawing.PointF(1.5, 13.5)))) }
        'new'    { $g.DrawPolygon($pen, [System.Drawing.PointF[]]@((New-Object System.Drawing.PointF(1.5, 3.5)), (New-Object System.Drawing.PointF(6, 3.5)), (New-Object System.Drawing.PointF(7.5, 5)), (New-Object System.Drawing.PointF(14.5, 5)), (New-Object System.Drawing.PointF(14.5, 13.5)), (New-Object System.Drawing.PointF(1.5, 13.5)))); $g.DrawLine($pen, 8, 7, 8, 12); $g.DrawLine($pen, 5.5, 9.5, 10.5, 9.5) }
        'ok'     { $g.DrawEllipse($pen, 1.5, 1.5, 13, 13); $g.DrawLine($pen, 4.5, 8.5, 7, 11); $g.DrawLine($pen, 7, 11, 11.5, 5) }
        'close'  { $g.DrawLine($pen, 3, 3, 13, 13); $g.DrawLine($pen, 13, 3, 3, 13) }
    }
    $pen.Dispose(); $br.Dispose(); $g.Dispose()
    return $bmp
}

function Add-IanitorPickKids($Node) {
    # the folders under a node, read when it is opened (a dummy child makes the + show before that)
    $Node.Nodes.Clear()
    $dirs = @()
    try { $dirs = @([System.IO.Directory]::GetDirectories([string]$Node.Tag) | Sort-Object) } catch { }
    foreach ($d in $dirs) {
        $leaf = [System.IO.Path]::GetFileName($d)
        if ($leaf -in @('System Volume Information', '$RECYCLE.BIN', '$Recycle.Bin')) { continue }
        $n = New-Object System.Windows.Forms.TreeNode($leaf); $n.Tag = $d; $n.ImageKey = 'folder'; $n.SelectedImageKey = 'folder'
        [void]$n.Nodes.Add((New-Object System.Windows.Forms.TreeNode('...'))); [void]$Node.Nodes.Add($n)
    }
}

function Select-IanitorFolder {
    # Returns the chosen folder's full path, or $null (Cancel). -Note: one plain line under the title ("Not the
    # patient disk"). -Start: the folder shown open at the start. -NoX: X: (the PE in memory, gone at restart) is not
    # offered. -RenderPng: tests only, draws the picker to a PNG and returns $null.
    param($Owner = $null, [string]$Title = 'Choose a folder', [string]$Note = '', [string]$Start = '', [switch]$NoX, [string]$RenderPng = '')
    $f = New-IanitorForm -Title $Title -Width 600 -Height 540
    $f.MinimizeBox = $false; $f.MaximizeBox = $false
    # in test mode New-IanitorForm has put the picker off screen and out of the taskbar: leave that alone (a test once
    # had "Pick test" windows on the desktop, 7 Dec 2026)
    if (-not (Test-IanitorOffscreen)) { $f.StartPosition = $(if ($Owner) { 'CenterParent' } else { 'CenterScreen' }); $f.ShowInTaskbar = $false }
    $st = @{ Path = $null; New = $null }
    # a closure (GetNewClosure) runs in a module of its own and does not see this file's functions: take it along
    $kids = ${function:Add-IanitorPickKids}
    $h = New-IanitorLabel -Text $Title -Heading; $h.Location = New-Object System.Drawing.Point(14, 12); $f.Controls.Add($h)
    $nl = New-IanitorLabel -Text $(if ($Note) { $Note } else { 'Choose a drive and a folder, or type the path. Press New folder to make a folder inside the one you chose.' }) -Dim
    $nl.MaximumSize = New-Object System.Drawing.Size(570, 0); $nl.Location = New-Object System.Drawing.Point(14, 36); $f.Controls.Add($nl)
    $il = New-Object System.Windows.Forms.ImageList; $il.ImageSize = New-Object System.Drawing.Size(16, 16); $il.ColorDepth = 'Depth32Bit'
    $ilDrive = New-IanitorPickIcon 'drive'; $ilFolder = New-IanitorPickIcon 'folder'
    $il.Images.Add('drive', $ilDrive); $il.Images.Add('folder', $ilFolder)
    $tv = New-Object System.Windows.Forms.TreeView
    $tv.Location = New-Object System.Drawing.Point(14, 76); $tv.Size = New-Object System.Drawing.Size(572, 330); $tv.Anchor = 'Top, Bottom, Left, Right'
    $tv.BackColor = $IanitorTheme.SlateDark; $tv.ForeColor = $IanitorTheme.Text; $tv.LineColor = $IanitorTheme.Line; $tv.BorderStyle = 'FixedSingle'
    $tv.Font = $IanitorTheme.UiFont; $tv.ItemHeight = 22; $tv.HideSelection = $false; $tv.ImageList = $il; $tv.LabelEdit = $true
    $f.Controls.Add($tv)
    $pl = New-IanitorLabel -Text 'Folder:'; $pl.Location = New-Object System.Drawing.Point(14, 419); $pl.Anchor = 'Bottom, Left'; $f.Controls.Add($pl)
    $tb = New-Object System.Windows.Forms.TextBox; $tb.Location = New-Object System.Drawing.Point(70, 416); $tb.Width = 516; $tb.Anchor = 'Bottom, Left, Right'
    $tb.BackColor = $IanitorTheme.SlateDark; $tb.ForeColor = $IanitorTheme.Text; $tb.BorderStyle = 'FixedSingle'; $tb.Font = $IanitorTheme.UiFont; $f.Controls.Add($tb)
    $msg = New-IanitorLabel -Text ''; $msg.ForeColor = $IanitorTheme.Bad; $msg.MaximumSize = New-Object System.Drawing.Size(570, 0)
    $msg.Location = New-Object System.Drawing.Point(14, 448); $msg.Anchor = 'Bottom, Left'; $f.Controls.Add($msg)
    $mk = { param([string]$T, [string]$I, [int]$W)
        $b = New-IanitorButton -Text $T -Width $W -Height 32; $b.Image = New-IanitorPickIcon $I; $b.ImageAlign = 'MiddleLeft'; $b.TextImageRelation = 'ImageBeforeText'
        $b.Padding = New-Object System.Windows.Forms.Padding(6, 0, 6, 0); $b.Anchor = 'Bottom'; return $b }
    $bNew = & $mk 'New folder' 'new' 130; $bNew.Location = New-Object System.Drawing.Point(14, 494); $bNew.Anchor = 'Bottom, Left'
    $bOk = & $mk 'Use this folder' 'ok' 160; $bOk.Location = New-Object System.Drawing.Point(300, 494); $bOk.Anchor = 'Bottom, Right'
    $bNo = & $mk 'Cancel' 'close' 110; $bNo.Location = New-Object System.Drawing.Point(476, 494); $bNo.Anchor = 'Bottom, Right'
    $f.Controls.AddRange(@($bNew, $bOk, $bNo)); $f.AcceptButton = $bOk; $f.CancelButton = $bNo

    # the drives
    $drives = @(); try { $drives = @([System.IO.DriveInfo]::GetDrives()) } catch { }
    foreach ($d in $drives) {
        $l = $d.Name.Substring(0, 1).ToUpper()
        if ($NoX -and $l -eq 'X') { continue }
        $t = $l + ':'
        try {
            if (-not $d.IsReady) { continue }
            if ($d.VolumeLabel) { $t += ('  ' + $d.VolumeLabel) }
            $t += ('  (' + ([Math]::Round($d.AvailableFreeSpace / 1GB, 1)).ToString([System.Globalization.CultureInfo]::InvariantCulture) + ' GB free)')
        } catch { continue }
        if ($l -eq 'X') { $t += '  - in memory, gone at restart' }
        $n = New-Object System.Windows.Forms.TreeNode($t); $n.Tag = $d.RootDirectory.FullName; $n.ImageKey = 'drive'; $n.SelectedImageKey = 'drive'
        [void]$n.Nodes.Add((New-Object System.Windows.Forms.TreeNode('...'))); [void]$tv.Nodes.Add($n)
    }
    $tv.Add_BeforeExpand({ param($s, $e) if ($e.Node.Nodes.Count -eq 1 -and $null -eq $e.Node.Nodes[0].Tag) { Add-IanitorPickKids $e.Node } })
    $tv.Add_AfterSelect({ param($s, $e) if ($e.Node.Tag) { $tb.Text = [string]$e.Node.Tag; $msg.Text = '' } }.GetNewClosure())
    # only the folder just made may be renamed here (no renaming a customer's folders by a slow double click)
    $tv.Add_BeforeLabelEdit({ param($s, $e) if ($e.Node -ne $st.New) { $e.CancelEdit = $true } }.GetNewClosure())
    $tv.Add_AfterLabelEdit({
        param($s, $e)
        if ($null -eq $e.Label) { return }
        $nm = $e.Label.Trim()
        if (-not $nm -or $nm.IndexOfAny([System.IO.Path]::GetInvalidFileNameChars()) -ge 0) { $e.CancelEdit = $true; $msg.Text = 'A folder name cannot hold \ / : * ? " < > |'; return }
        $old = [string]$e.Node.Tag; $new = Join-Path (Split-Path -Parent $old) $nm
        if ($new -eq $old) { return }
        try { [System.IO.Directory]::Move($old, $new); $e.Node.Tag = $new; $tb.Text = $new; $msg.Text = '' }
        catch { $e.CancelEdit = $true; $msg.Text = ('Could not rename it: ' + $_.Exception.Message) }
    }.GetNewClosure())
    $bNew.Add_Click({
        $n = $tv.SelectedNode
        if (-not $n -or -not $n.Tag) { $msg.Text = 'Choose the drive or folder where the new folder should go.'; return }
        $base = [string]$n.Tag; $name = 'New folder'; $i = 2
        while ([System.IO.Directory]::Exists((Join-Path $base $name))) { $name = 'New folder (' + $i + ')'; $i++ }
        try { [void][System.IO.Directory]::CreateDirectory((Join-Path $base $name)) } catch { $msg.Text = ('Could not make a folder there: ' + $_.Exception.Message); return }
        & $kids $n; $n.Expand()
        foreach ($k in $n.Nodes) { if ([string]$k.Tag -eq (Join-Path $base $name)) { $st.New = $k; $tv.SelectedNode = $k; $k.BeginEdit(); break } }
        $msg.Text = ''
    }.GetNewClosure())
    $bOk.Add_Click({
        $p = $tb.Text.Trim().Trim('"')
        if (-not $p) { $msg.Text = 'Choose a folder, or type its path.'; return }
        if ($p -match '^[A-Za-z]:$') { $p += '\' }
        if (-not [System.IO.Path]::IsPathRooted($p) -or $p -notmatch '^[A-Za-z]:\\') { $msg.Text = 'Type the whole path, with the drive letter (for example E:\Recovered).'; return }
        if ($NoX -and $p -match '^[Xx]:') { $msg.Text = 'Drive X: is erased when you restart. Choose a folder on a disk or the stick.'; return }
        if (-not [System.IO.Directory]::Exists($p)) {
            $a = [System.Windows.Forms.MessageBox]::Show(('The folder ' + $p + ' does not exist. Create it?'), $Title, 'YesNo', 'Question')
            if ($a -ne 'Yes') { return }
            try { [void][System.IO.Directory]::CreateDirectory($p) } catch { $msg.Text = ('Could not make it: ' + $_.Exception.Message); return }
        }
        $st.Path = [System.IO.Path]::GetFullPath($p); $f.Close()
    }.GetNewClosure())
    $bNo.Add_Click({ $f.Close() }.GetNewClosure())

    # open at the start folder, when there is one
    if ($Start -and [System.IO.Directory]::Exists($Start)) {
        $f.Add_Load({
            $cur = $null
            foreach ($dn in $tv.Nodes) { if ($Start.StartsWith([string]$dn.Tag, [StringComparison]::OrdinalIgnoreCase)) { $cur = $dn } }
            if (-not $cur) { return }
            $rest = @($Start.Substring(([string]$cur.Tag).Length).Trim('\').Split('\') | Where-Object { $_ })
            foreach ($part in $rest) {
                if ($cur.Nodes.Count -eq 1 -and $null -eq $cur.Nodes[0].Tag) { & $kids $cur }
                $cur.Expand(); $next = $null
                foreach ($k in $cur.Nodes) { if ([string]$k.Text -eq $part) { $next = $k } }
                if (-not $next) { break }; $cur = $next
            }
            $tv.SelectedNode = $cur; $cur.EnsureVisible(); $tb.Text = $Start
        }.GetNewClosure())
    }
    try {
        if ($RenderPng) {
            $f.Add_Shown({
                [System.Windows.Forms.Application]::DoEvents()
                $bmp = New-Object System.Drawing.Bitmap($f.Width, $f.Height); $f.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $f.Width, $f.Height)))
                $bmp.Save($RenderPng, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose(); $f.Close()
            }.GetNewClosure())
            [void]$f.ShowDialog(); return $null
        }
        if ($Owner) { [void]$f.ShowDialog($Owner) } else { [void]$f.ShowDialog() }
        return $st.Path
    } finally {
        foreach ($btn in @($bNew, $bOk, $bNo)) {
            if ($btn -and $btn.Image) { $img = $btn.Image; $btn.Image = $null; try { $img.Dispose() } catch { } }
        }
        try { $tv.ImageList = $null } catch { }
        try { $il.Dispose() } catch { }
        try { $ilDrive.Dispose() } catch { }
        try { $ilFolder.Dispose() } catch { }
        try { $f.Dispose() } catch { }
    }
}

# ---------------------------------------------------------------------------------------------------------------------
# Errors inside a window (Erlend 4 Dec 2026, after a raw .NET "SolidBrush" box on the host). No own tool may ever show
# .NET's own unhandled-exception box. An error in a click, a timer tick or a paint is written to a log and shown in the
# window's own note line with "You can keep working", and the window goes on. The catch mode is set when this file
# loads (top); each tool calls Register-IanitorErrorCatch once, after its window is built and before its own Add_Shown
# (the test hook below needs to run first). tests\common\test-errorcatch.ps1 checks every window script does.
# ---------------------------------------------------------------------------------------------------------------------

function Get-IanitorErrorLog {
    # <stick>\ianitorpe\logs\ianitor-<tool>-<time>.txt (67A). A render or test run writes beside its picture; a tool
    # with its own log folder (-LogDir) writes there; in test mode or with no stick, the TEMP folder.
    $c = $script:IcErr
    if ($c.Log) { return $c.Log }
    $dir = ''
    if ($c.Png) { $dir = Split-Path -Parent $c.Png }
    elseif ($c.LogDir) { $dir = $c.LogDir }
    elseif (Test-IanitorOffscreen) { $dir = '' }   # 2468: a test run never writes onto a real stick: the TEMP folder
    else {
        try {
            $caseDir = Get-IanitorCaseDir
            if ($caseDir) { $dir = $caseDir }
            else { $s = Find-IanitorStick; if ($s) { $dir = Join-Path ($s + '\') 'ianitorpe\logs' } }
        } catch { }
    }
    if (-not $dir) { $dir = [System.IO.Path]::GetTempPath() }
    try { if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) } } catch { $dir = [System.IO.Path]::GetTempPath() }
    $c.Log = Join-Path $dir ('ianitor-' + $c.Tool + '-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt')
    return $c.Log
}

function Write-IanitorError {
    # logs one error and returns the line for the window: "Unexpected error (<where>): <message>. You can keep working.
    # The details are in <log>." The same error again within 2 s returns $null (a failing paint must not loop).
    # A tool may also call it from its own catch { }.
    param($Err, [string]$Where = '')
    if (-not $script:IcErr) { $script:IcErr = @{ Tool = 'tool'; Form = $null; OnError = $null; Png = ''; LogDir = ''; Log = ''; Last = $null; Bar = $null; Caught = $false } }
    $c = $script:IcErr
    $ex = $Err; if ($Err -is [System.Management.Automation.ErrorRecord]) { $ex = $Err.Exception }
    while ($ex -is [System.Reflection.TargetInvocationException] -and $ex.InnerException) { $ex = $ex.InnerException }
    $msg = 'Unexpected error'; if ($Where) { $msg += ' (' + $Where + ')' }; $msg += ': ' + $ex.Message
    $now = Get-Date
    if ($c.Last -and $c.Last.Msg -eq $msg -and ($now - $c.Last.At).TotalSeconds -lt 2) { $c.Last.At = $now; return $null }
    $c.Last = @{ Msg = $msg; At = $now }
    $log = ''
    try {
        $log = Get-IanitorErrorLog
        $txt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ' ' + $msg + "`r`n" + $ex.ToString() + "`r`n"
        # the script line it came from: the most useful part for us
        $rec = $null
        if ($Err -is [System.Management.Automation.ErrorRecord]) { $rec = $Err }
        elseif ($ex -is [System.Management.Automation.IContainsErrorRecord]) { $rec = $ex.ErrorRecord }
        if ($rec -and $rec.ScriptStackTrace) { $txt += $rec.ScriptStackTrace + "`r`n" }
        [System.IO.File]::AppendAllText($log, $txt + "`r`n")
    } catch { $log = '' }
    try { [Console]::Error.WriteLine($msg) } catch { }
    return ($msg + '. You can keep working.' + $(if ($log) { ' The details are in ' + $log + '.' } else { '' }))
}

function Show-IanitorErrorBar([string]$Text) {
    # for a window with no note line of its own: a red bar along the window's bottom edge; a click hides it
    $c = $script:IcErr; $f = $c.Form
    if (-not $f -or $f.IsDisposed) { return }
    $b = $c.Bar
    if (-not $b -or $b.IsDisposed) {
        $b = New-Object System.Windows.Forms.Label
        $b.AutoSize = $false; $b.UseMnemonic = $false
        $b.BackColor = $IanitorTheme.Bad; $b.ForeColor = [System.Drawing.Color]::White
        $b.Padding = New-Object System.Windows.Forms.Padding(10, 6, 10, 6)
        $b.Cursor = [System.Windows.Forms.Cursors]::Hand
        $b.Add_Click({ $this.Visible = $false })
        # docked at the bottom and added last, so it is docked first: the page (Dock=Fill) gives up that strip and
        # nothing is covered. A window laid out by hand, with no Fill page, gets the bar on top instead.
        $b.Dock = [System.Windows.Forms.DockStyle]::Bottom
        $f.Controls.Add($b); $c.Bar = $b
        $fill = $false; foreach ($k in $f.Controls) { if ($k -ne $b -and $k.Dock -eq [System.Windows.Forms.DockStyle]::Fill) { $fill = $true } }
        if (-not $fill) { $b.BringToFront() }
    }
    $b.Text = $Text + ' (Click this bar to hide it.)'
    $w = [Math]::Max(200, $f.ClientSize.Width)
    $sz = [System.Windows.Forms.TextRenderer]::MeasureText($b.Text, $b.Font, (New-Object System.Drawing.Size(($w - 20), 0)), [System.Windows.Forms.TextFormatFlags]::WordBreak)
    $b.Height = [Math]::Max(34, $sz.Height + 14)
    $b.Visible = $true
}

function Invoke-IanitorErrorCatch($Err) {
    # the handler's body: log, show, go on. In a render or test run the window also closes, with the error beside the
    # picture (<png>.error.txt), so a test fails instead of hanging.
    $c = $script:IcErr
    $note = Write-IanitorError $Err
    if ($null -eq $note) { return }
    $c.Caught = $true
    $shown = $false
    if ($c.OnError) { try { & $c.OnError $note; $shown = $true } catch { } }
    if (-not $shown) { try { Show-IanitorErrorBar $note } catch { } }
    if ($c.Png) {
        try { [System.IO.File]::AppendAllText(($c.Png + '.error.txt'), $note + "`r`n" + 'Shown=' + $(if ($shown) { 'own' } else { 'bar' }) + "`r`n" + $Err.ToString() + "`r`n") } catch { }
        try { $c.Form.Close() } catch { }
    }
}

function Register-IanitorErrorCatch {
    # -Tool: the log's name part (ianitor-<tool>-<time>.txt). -Form: the main window. -OnError { param($Text) ... }:
    # shows the line in the tool's own status or note line (none: a red bar at the window's foot). -RenderPng: a render
    # or test run's picture (a -RenderAll tool passes <folder>\<tool>). -LogDir: the tool's own log folder, if it has one.
    # Test hook: IANITOR_TEST_THROW set in a render run throws from a timer tick when the window opens.
    param([Parameter(Mandatory = $true)][string]$Tool, $Form, [scriptblock]$OnError, [string]$RenderPng = '', [string]$LogDir = '')
    $script:IcErr = @{ Tool = $Tool.ToLower(); Form = $Form; OnError = $OnError; Png = $RenderPng; LogDir = $LogDir; Log = ''; Last = $null; Bar = $null; Caught = $false }
    if (-not $script:IcErrOn) {
        $script:IcErrOn = $true
        [System.Windows.Forms.Application]::add_ThreadException({ param($s, $e) Invoke-IanitorErrorCatch $e.Exception })
    }
    if ($RenderPng -and $env:IANITOR_TEST_THROW -and $Form) {
        $Form.Add_Shown({
            # an error inside a timer tick, as a click or a paint would raise it: it must reach the handler (log + note
            # line), never .NET's own box. Waits up to 3 s for it before the tool's own Shown goes on.
            $script:IcThrow = New-Object System.Windows.Forms.Timer; $script:IcThrow.Interval = 50
            $script:IcThrow.Add_Tick({ $script:IcThrow.Stop(); throw ('test error from a timer tick: ' + $env:IANITOR_TEST_THROW) })
            $script:IcThrow.Start()
            $until = (Get-Date).AddSeconds(3)
            while (-not $script:IcErr.Caught -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 50; [System.Windows.Forms.Application]::DoEvents() }
            try { [Console]::WriteLine('error-catch: ' + $(if ($script:IcErr.Caught) { 'caught' } else { 'NOT caught' })) } catch { }
        })
    }
}

function Get-IanitorLockedDrives {
    # BitLocker volumes locked on this PC: manage-bde.exe where present, else ianitor-bitlocker.ps1 raw -FVE-FS- scan (LiberNT / 2607A2).
    $ErrorActionPreference = 'Continue'
    $exe = Join-Path $env:SystemRoot 'System32\manage-bde.exe'
    if (Test-Path -LiteralPath $exe) {
        try {
            $out = (& $exe -status 2>&1 | Out-String)
            $locked = @(); $cur = $null
            foreach ($line in ($out -split "`r?`n")) {
                $m = [regex]::Match($line, '^\s*Volume\s+([A-Za-z]):')
                if ($m.Success) { $cur = $m.Groups[1].Value; continue }
                if ($cur -and $line -match 'Lock Status:\s*Locked') { $locked += $cur; $cur = $null }
            }
            return @($locked | Select-Object -Unique)
        } catch { return @() }
    }
    $bde = Join-Path $PSScriptRoot 'ianitor-bitlocker.ps1'
    if (Test-Path -LiteralPath $bde) {
        try {
            . $bde -DefineOnly
            return @(Find-IanitorBitLockerVolumes | Where-Object { -not $_.HasClearKey } | ForEach-Object { $_.Drive } | Select-Object -Unique)
        } catch { return @() }
    }
    return @()
}

# ---------------------------------------------------------------------------------------------------------------------
# Optional per-PC Rescue Case Folder (Task 6): groups a single repair job's logs, reports, and backups under
# <stick>\ianitorpe\cases\<name>-<timestamp>\ when active, while leaving <stick>\ianitorpe\logs unchanged by default.
# ---------------------------------------------------------------------------------------------------------------------

function Get-IanitorCaseDir {
    param([string]$StickRoot = '')
    # 1. Explicit environment override (set by Start-IanitorCase or a parent process)
    if (-not [string]::IsNullOrWhiteSpace($env:IANITOR_CASE_DIR)) {
        $cand = $env:IANITOR_CASE_DIR.Trim()
        if ($cand -notmatch '\.\.' -and $cand -notmatch '^[Xx]:') { return $cand }
    }
    # 2. Session marker on the Ianitor stick: <stick>\ianitorpe\active-case.txt
    $stick = if ($StickRoot) { $StickRoot.TrimEnd('\') } elseif (-not (Test-IanitorOffscreen)) { try { Find-IanitorStick } catch { $null } } else { $null }
    if ($stick) {
        $marker = Join-Path ($stick + '\') 'ianitorpe\active-case.txt'
        if (Test-Path -LiteralPath $marker) {
            try {
                $raw = ([IO.File]::ReadAllText($marker) -split "`r?`n" | Select-Object -First 1).Trim()
                if ($raw -and $raw -notmatch '\.\.' -and $raw -notmatch '^[Xx]:') {
                    if ([IO.Path]::IsPathRooted($raw)) { return $raw }
                    return (Join-Path ($stick + '\') $raw)
                }
            } catch { }
        }
    }
    return $null
}

function Get-IanitorLogDir {
    param([string]$StickRoot = '', [switch]$Ensure)
    $dir = Get-IanitorCaseDir -StickRoot $StickRoot
    if (-not $dir) {
        $stick = if ($StickRoot) { $StickRoot.TrimEnd('\') } elseif (-not (Test-IanitorOffscreen)) { try { Find-IanitorStick } catch { $null } } else { $null }
        if ($stick) { $dir = Join-Path ($stick + '\') 'ianitorpe\logs' }
    }
    if (-not $dir) { $dir = [IO.Path]::GetTempPath().TrimEnd('\') }
    if ($Ensure) {
        try { if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) } }
        catch { $dir = [IO.Path]::GetTempPath().TrimEnd('\') }
    }
    return $dir
}

function Start-IanitorCase {
    param([string]$Name = '', [string]$StickRoot = '')
    $stick = if ($StickRoot) { $StickRoot.TrimEnd('\') } else { try { Find-IanitorStick } catch { $null } }
    if (-not $stick) { throw 'No Ianitor stick found (pass -StickRoot or insert the Ianitor stick).' }
    $base = if ([string]::IsNullOrWhiteSpace($Name)) {
        if ($env:COMPUTERNAME) { $env:COMPUTERNAME } else { 'pc' }
    } else { $Name.Trim() }
    $safe = [regex]::Replace($base, '[^A-Za-z0-9._-]+', '-').Trim('-')
    if (-not $safe) { $safe = 'pc' }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $rel = Join-Path 'ianitorpe\cases' ($safe + '-' + $stamp)
    $caseDir = Join-Path ($stick + '\') $rel
    [void](New-Item -ItemType Directory -Path $caseDir -Force)
    $infoPath = Join-Path $caseDir 'case-info.txt'
    $info = @(
        ('Case:        ' + $safe),
        ('Started:     ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')),
        ('Machine:     ' + $(if ($env:COMPUTERNAME) { $env:COMPUTERNAME } else { 'unknown' })),
        ('LiveSystem:  ' + (Test-IanitorLive))
    ) -join "`r`n"
    [IO.File]::WriteAllText($infoPath, $info + "`r`n", [Text.Encoding]::ASCII)
    $marker = Join-Path ($stick + '\') 'ianitorpe\active-case.txt'
    [void](New-Item -ItemType Directory -Path (Split-Path -Parent $marker) -Force)
    [IO.File]::WriteAllText($marker, $rel + "`r`n", [Text.Encoding]::ASCII)
    $env:IANITOR_CASE_DIR = $caseDir
    return $caseDir
}

function Stop-IanitorCase {
    param([string]$StickRoot = '')
    $env:IANITOR_CASE_DIR = $null
    $stick = if ($StickRoot) { $StickRoot.TrimEnd('\') } elseif (-not (Test-IanitorOffscreen)) { try { Find-IanitorStick } catch { $null } } else { $null }
    if ($stick) {
        $marker = Join-Path ($stick + '\') 'ianitorpe\active-case.txt'
        if (Test-Path -LiteralPath $marker) { Remove-Item -LiteralPath $marker -Force -ErrorAction SilentlyContinue }
    }
}

function Export-IanitorCaseBundle {
    param(
        [Parameter(Mandatory)][string]$CaseDir,
        [string[]]$SourceDirs = @(),
        [datetime]$Since = ([datetime]::MinValue)
    )
    if (-not (Test-Path -LiteralPath $CaseDir)) { [void](New-Item -ItemType Directory -Path $CaseDir -Force) }
    $fullCase = [IO.Path]::GetFullPath($CaseDir).TrimEnd('\')
    if (-not $SourceDirs -or $SourceDirs.Count -eq 0) {
        $stick = try { Find-IanitorStick } catch { $null }
        if ($stick) { $SourceDirs = @((Join-Path ($stick + '\') 'ianitorpe\logs')) }
    }
    $copied = 0
    foreach ($sd in @($SourceDirs)) {
        if (-not $sd -or -not (Test-Path -LiteralPath $sd)) { continue }
        $fullSd = [IO.Path]::GetFullPath($sd).TrimEnd('\')
        if ($fullSd -ieq $fullCase) { continue }
        foreach ($f in @(Get-ChildItem -LiteralPath $fullSd -File -ErrorAction SilentlyContinue)) {
            if ($f.LastWriteTime -lt $Since) { continue }
            $dest = Join-Path $fullCase $f.Name
            if (Test-Path -LiteralPath $dest) {
                $stem = [IO.Path]::GetFileNameWithoutExtension($f.Name)
                $ext  = [IO.Path]::GetExtension($f.Name)
                $n = 2
                while (Test-Path -LiteralPath $dest) {
                    $dest = Join-Path $fullCase ('{0}-{1}{2}' -f $stem, $n, $ext)
                    $n++
                }
            }
            Copy-Item -LiteralPath $f.FullName -Destination $dest -Force
            $copied++
        }
    }
    $allFiles = @(Get-ChildItem -LiteralPath $fullCase -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'INDEX.txt' } | Sort-Object Name)
    $lines = New-Object 'System.Collections.Generic.List[string]'
    $lines.Add('Ianitor Rescue Case Index')
    $lines.Add('=========================')
    $lines.Add('Folder:   ' + $fullCase)
    $lines.Add('Exported: ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
    $lines.Add('Files:    ' + $allFiles.Count)
    $lines.Add('')
    foreach ($f in $allFiles) {
        $lines.Add(('{0}  {1,10} B  {2}' -f $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'), $f.Length, $f.Name))
    }
    $indexPath = Join-Path $fullCase 'INDEX.txt'
    [IO.File]::WriteAllText($indexPath, (($lines -join "`r`n") + "`r`n"), [Text.Encoding]::ASCII)
    return [pscustomobject]@{
        CaseDir     = $fullCase
        CopiedCount = $copied
        TotalFiles  = $allFiles.Count
        IndexPath   = $indexPath
    }
}
