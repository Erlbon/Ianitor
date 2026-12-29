<#
  ianitor-builder.ps1 - "Ianitor builder": make your own IanitorPE rescue stick on your own Windows PC.
  Part of Ianitor. Licence: MIT (see LICENSE in the repo).

  Why a builder and no ready ISO: Windows PE comes from Microsoft's ADK, whose licence allows it "for purposes of
  installing and recovering Windows" and does not allow publishing it for others to copy. So every user builds from
  their own ADK, and the builder fetches the other tools from their makers at build time.

  One scrolling page (decisions 160-169, 1 Dec 2026):
    Folders        FIRST (Erlend, 6 Dec 2026, first run on erbo2): the work folder (every download, the build, the
                   logs) and the output folder, and the free space. On a first run nothing is downloaded or written
                   until the user has chosen or accepted the work folder ("never do invisible things").
    This PC        administrator, Windows ADK + Windows PE add-on (installed with pinget, which the builder
                   fetches signature-checked when needed; Microsoft's page as the fallback). pinget's downloads go
                   to <work>\cache\adk, shown on the page.
    Windows source Windows' own ESD from Microsoft (Media Creation Tool catalog, SHA-1 checked), or the user's ISO /
                   install.esd / install.wim. Ianitor takes the Wi-Fi stack and a few DLLs the PE lacks from it.
    Tools          other people's tools from their makers (tools-manifest.json); closed freeware off by default.
    What to make   the ISO (always) and, if ticked, a USB stick (USB disks only, typed letter before erasing).
    Build          one run: plain-words stage, %, time, bar, verdict, Open the log, Stop where it is safe.
  The build itself is done by the engine (Build-Ianitor.ps1) from the settings file this window writes.

  Usage (run elevated: Start-Builder.cmd asks Windows for administrator rights once):
    ianitor-builder.ps1 [-SettingsPath <json>] [-Engine <Build-Ianitor.ps1>] [-RepoRoot <folder>] [-ThemeDir <folder>]
  Test only: -RenderPng <png> draws the window and exits; -TestFacts <json> replaces what the PC reports;
    -TestTool <fake.ps1> runs every job through that script (first argument = the job's name); -AutoBuild starts a
    build when the window opens; -TestConfirm answers the typed confirm itself; -ScrollTo <y> scrolls before drawing.
  ASCII only.
#>
[CmdletBinding()]
param([string]$SettingsPath, [string]$Engine, [string]$RepoRoot, [string]$ThemeDir, [string]$RenderPng,
      [string]$TestFacts, [string]$TestTool, [switch]$AutoBuild, [switch]$TestConfirm, [int]$ScrollTo = 0, [string]$RenderMid)

$ErrorActionPreference = 'Stop'

# Start-Builder.cmd runs this window with -WindowStyle Hidden, so an error before (or outside) the window would die
# unseen. Show it in a box and keep a copy in %TEMP%. Test runs (-RenderPng, -TestFacts, -TestTool, -AutoBuild) get
# the plain error instead, so no box waits for a click.
$script:IbShown = $false
trap {
    $what = $(if ($script:IbShown) { 'The Ianitor builder stopped with an error.' } else { 'The Ianitor builder could not start.' })
    $msg = $what + [Environment]::NewLine + [Environment]::NewLine + $_.Exception.Message
    # the work folder's logs once the work folder is chosen; before that the user's Temp (the message names the file)
    $errDir = [IO.Path]::GetTempPath()
    try { if ($script:FoldersChosen -and $script:S -and $script:S.WorkDir) { $errDir = Join-Path $script:S.WorkDir 'logs'; [void](New-Item -ItemType Directory -Force -Path $errDir) } } catch { $errDir = [IO.Path]::GetTempPath() }
    $errFile = Join-Path $errDir 'ianitor-builder-error.txt'
    try { [IO.File]::WriteAllText($errFile, $msg); $msg += [Environment]::NewLine + [Environment]::NewLine + 'A copy of this message is in ' + $errFile + '. If it happens again, send that file when you report the problem.' } catch { }
    if (-not ($RenderPng -or $TestFacts -or $TestTool -or $AutoBuild)) {
        try {
            Add-Type -AssemblyName System.Windows.Forms
            [void][System.Windows.Forms.MessageBox]::Show($msg, 'Ianitor builder', 'OK', 'Error', 'Button1', 'DefaultDesktopOnly')
        } catch { }
    }
    break
}

# 250: the test switches never reach a real stick. -TestConfirm answers the "Erase the USB stick?" check itself and
# -AutoBuild ticks the stick, so both need -TestTool (every job then runs through a fake script, never the engine).
if (($AutoBuild -or $TestConfirm) -and -not $TestTool) { throw '-AutoBuild and -TestConfirm are test switches: they need -TestTool <fake engine>, so no real stick is ever erased unasked.' }
# 272: a test run never overwrites the real settings file (C:\IanitorBuild\ianitor-build-settings.json)
if (($TestTool -or $AutoBuild) -and -not $SettingsPath) { throw '-TestTool and -AutoBuild need -SettingsPath <a scratch settings file>, so the real settings are never overwritten.' }

if (-not $RepoRoot) { $RepoRoot = $PSScriptRoot }
if (-not $ThemeDir) {
    $cands = @($PSScriptRoot, (Join-Path $RepoRoot 'owntools'))
    # a dev settings file names where the own tools are (Sources.OwnTools); the theme files sit there too
    if ($SettingsPath -and (Test-Path -LiteralPath $SettingsPath)) {
        try { $j = Get-Content -LiteralPath $SettingsPath -Raw | ConvertFrom-Json; if ($j.Sources -and $j.Sources.OwnTools) { $cands += [string]$j.Sources.OwnTools } } catch { }
    }
    foreach ($c in $cands) { if (Test-Path -LiteralPath (Join-Path $c 'IanitorCommon.ps1')) { $ThemeDir = $c; break } }
}
if (-not $ThemeDir) { throw 'The builder''s own files are missing (IanitorTheme.ps1, IanitorCommon.ps1). Keep all builder files together in one folder.' }
. (Join-Path $ThemeDir 'IanitorTheme.ps1')
. (Join-Path $ThemeDir 'IanitorCommon.ps1')
$script:IbLib = Join-Path $PSScriptRoot 'IanitorBuild.ps1'
. $script:IbLib
# job 4 (6 Dec 2026): the size of this PC's own Wi-Fi drivers for the Windows source line (Get-IbWifiDriverSize)
. (Join-Path $PSScriptRoot 'IanitorPe.ps1')
if (-not $Engine) { $Engine = Join-Path $RepoRoot 'Build-Ianitor.ps1' }
# Folders first (6 Dec 2026): the work folder the user chose is remembered in a small text file beside the builder,
# shown on the page. A settings file given with -SettingsPath (dev, tests) counts as chosen. With neither a pointer nor
# a settings file in the default place, this is a first run: nothing is written until the user picks the work folder.
$script:IbPointer = Join-Path $PSScriptRoot 'builder-work-folder.txt'
$script:SettingsGiven = [bool]$SettingsPath
$script:FoldersChosen = $script:SettingsGiven
if (-not $SettingsPath) {
    $pw = $null
    if (Test-Path -LiteralPath $script:IbPointer) { try { $pw = ([IO.File]::ReadAllText($script:IbPointer)).Trim() } catch { $pw = $null } }
    if ($pw -and (Test-Path -LiteralPath (Join-Path $pw 'ianitor-build-settings.json'))) {
        $SettingsPath = Join-Path $pw 'ianitor-build-settings.json'; $script:FoldersChosen = $true
    } else {
        # "Do not fill up the os drive" (6 Dec 2026): a first run suggests the internal drive with the most free space that
        # is not the Windows drive (Get-IbDefaultWork). A work folder from before that rule (<Windows drive>\IanitorBuild)
        # is still found when it holds a settings file; the Folders section then says where the work folder should go.
        $SettingsPath = Join-Path (Get-IbDefaultWork).Dir 'ianitor-build-settings.json'
        $oldSettings = Join-Path (Join-Path $env:SystemDrive 'IanitorBuild') 'ianitor-build-settings.json'
        if (-not (Test-Path -LiteralPath $SettingsPath) -and (Test-Path -LiteralPath $oldSettings)) { $SettingsPath = $oldSettings }
        $script:FoldersChosen = Test-Path -LiteralPath $SettingsPath
    }
}

$script:S = Read-IbSettings $SettingsPath $RepoRoot
$script:SettingsFile = $SettingsPath
$script:Manifest = @(Read-IbManifest (Join-Path $RepoRoot 'tools-manifest.json'))
$script:IconCache = @{}

# ---------------------------------------------------------------- icons (drawn, so nothing to ship) -----------------

function New-IbIcon {
    # one small icon on a 16-unit grid; the same icon for the same thing everywhere
    param([string]$Kind, [int]$Size = 16, $Color = $null)
    if ($null -eq $Color) { $Color = $IanitorTheme.Amber }
    $key = $Kind + ':' + $Size + ':' + $Color.ToArgb()
    if ($script:IconCache.ContainsKey($key)) { return $script:IconCache[$key] }
    $bmp = New-Object System.Drawing.Bitmap($Size, $Size); $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $k = $Size / 16.0
    $pen = New-Object System.Drawing.Pen($Color, [float][Math]::Max(1.2, 1.4 * $k)); $pen.LineJoin = 'Round'
    $br = New-Object System.Drawing.SolidBrush($Color)
    function P([double]$v) { return [float]($v * $k) }
    function Pt([double]$x, [double]$y) { return (New-Object System.Drawing.PointF((P $x), (P $y))) }
    switch ($Kind) {
        'pc' { $g.DrawRectangle($pen, (P 1.5), (P 2), (P 13), (P 9)); $g.DrawLine($pen, (P 8), (P 11), (P 8), (P 13.5)); $g.DrawLine($pen, (P 4.5), (P 14), (P 11.5), (P 14)) }
        'shield' { $g.DrawPolygon($pen, [System.Drawing.PointF[]]@((Pt 8 1.5), (Pt 14 3.5), (Pt 13 10), (Pt 8 14.5), (Pt 3 10), (Pt 2 3.5))) }
        'kit' { $g.DrawRectangle($pen, (P 1.5), (P 5), (P 13), (P 9)); $g.DrawRectangle($pen, (P 5.5), (P 2), (P 5), (P 3)); $g.DrawLine($pen, (P 1.5), (P 9), (P 14.5), (P 9)) }
        'pe' { $g.DrawRectangle($pen, (P 2), (P 1.5), (P 12), (P 13)); $g.DrawLine($pen, (P 5), (P 5), (P 11), (P 5)); $g.FillRectangle($br, (P 5), (P 8), (P 6), (P 4)) }
        'space' { $g.DrawEllipse($pen, (P 2), (P 1.5), (P 12), (P 4)); $g.DrawLine($pen, (P 2), (P 3.5), (P 2), (P 12.5)); $g.DrawLine($pen, (P 14), (P 3.5), (P 14), (P 12.5)); $g.DrawArc($pen, (P 2), (P 10.5), (P 12), (P 4), 0, 180) }
        'package' { $g.DrawRectangle($pen, (P 2), (P 4), (P 12), (P 10)); $g.DrawLine($pen, (P 2), (P 4), (P 5), (P 1.5)); $g.DrawLine($pen, (P 14), (P 4), (P 11), (P 1.5)); $g.DrawLine($pen, (P 5), (P 1.5), (P 11), (P 1.5)); $g.DrawLine($pen, (P 8), (P 6.5), (P 8), (P 11.5)) }
        'windows' { foreach ($q in @(@(2, 2), @(8.5, 2), @(2, 8.5), @(8.5, 8.5))) { $g.FillRectangle($br, (P $q[0]), (P $q[1]), (P 5.5), (P 5.5)) } }
        'download' { $g.DrawLine($pen, (P 8), (P 1.5), (P 8), (P 10)); $g.DrawLine($pen, (P 4.5), (P 6.5), (P 8), (P 10)); $g.DrawLine($pen, (P 11.5), (P 6.5), (P 8), (P 10)); $g.DrawLine($pen, (P 2), (P 14), (P 14), (P 14)) }
        'disc' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawEllipse($pen, (P 6), (P 6), (P 4), (P 4)) }
        'tools' { $g.DrawLine($pen, (P 3), (P 13), (P 10), (P 6)); $g.DrawEllipse($pen, (P 8.5), (P 1.5), (P 6), (P 6)); $g.FillRectangle((New-Object System.Drawing.SolidBrush($IanitorTheme.Slate)), (P 12), (P 1), (P 3), (P 3)) }
        'folder' { $g.DrawPolygon($pen, [System.Drawing.PointF[]]@((Pt 1.5 3), (Pt 6 3), (Pt 7.5 5), (Pt 14.5 5), (Pt 14.5 13.5), (Pt 1.5 13.5))) }
        'usb' { $g.DrawRectangle($pen, (P 4.5), (P 1.5), (P 7), (P 5)); $g.DrawRectangle($pen, (P 3), (P 6.5), (P 10), (P 8)); $g.FillRectangle($br, (P 6), (P 3), (P 1.5), (P 1.5)); $g.FillRectangle($br, (P 8.5), (P 3), (P 1.5), (P 1.5)) }
        'build' { $g.FillPolygon($br, [System.Drawing.PointF[]]@((Pt 4 2), (Pt 13.5 8), (Pt 4 14))) }
        'log' { $g.DrawRectangle($pen, (P 3), (P 1.5), (P 10), (P 13)); foreach ($y in 5, 8, 11) { $g.DrawLine($pen, (P 5), (P $y), (P 11), (P $y)) } }
        'stop' { $g.FillRectangle($br, (P 3), (P 3), (P 10), (P 10)) }
        'ok' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 4.5), (P 8.5), (P 7), (P 11)); $g.DrawLine($pen, (P 7), (P 11), (P 11.5), (P 5)) }
        'bad' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 5), (P 5), (P 11), (P 11)); $g.DrawLine($pen, (P 11), (P 5), (P 5), (P 11)) }
        'warn' { $g.DrawPolygon($pen, [System.Drawing.PointF[]]@((Pt 8 1.5), (Pt 15 14.5), (Pt 1 14.5))); $g.DrawLine($pen, (P 8), (P 6), (P 8), (P 10)); $g.FillEllipse($br, (P 7.2), (P 11.4), (P 1.6), (P 1.6)) }
        'info' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 8), (P 7), (P 8), (P 12)); $g.FillEllipse($br, (P 7.2), (P 3.8), (P 1.6), (P 1.6)) }
        'refresh' { $g.DrawArc($pen, (P 2.5), (P 2.5), (P 11), (P 11), 30, 290); $g.DrawLine($pen, (P 13.5), (P 2.5), (P 13.5), (P 6.5)); $g.DrawLine($pen, (P 13.5), (P 6.5), (P 9.5), (P 6.5)) }
        'web' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawEllipse($pen, (P 5), (P 1.5), (P 6), (P 13)); $g.DrawLine($pen, (P 1.5), (P 8), (P 14.5), (P 8)) }
        'raw' { $g.DrawRectangle($pen, (P 1.5), (P 2.5), (P 13), (P 11)); $g.DrawLine($pen, (P 4), (P 6), (P 6.5), (P 8)); $g.DrawLine($pen, (P 6.5), (P 8), (P 4), (P 10)); $g.DrawLine($pen, (P 8), (P 10.5), (P 12), (P 10.5)) }
        'clock' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 8), (P 4), (P 8), (P 8)); $g.DrawLine($pen, (P 8), (P 8), (P 11), (P 10)) }
        'code' { $g.DrawLines($pen, [System.Drawing.PointF[]]@((Pt 5 3.5), (Pt 1.5 8), (Pt 5 12.5))); $g.DrawLines($pen, [System.Drawing.PointF[]]@((Pt 11 3.5), (Pt 14.5 8), (Pt 11 12.5))); $g.DrawLine($pen, (P 9.5), (P 2.5), (P 6.5), (P 13.5)) }
        'switch' { $g.DrawRectangle($pen, (P 1.5), (P 5), (P 13), (P 6)); $g.FillEllipse($br, (P 9), (P 6), (P 4), (P 4)) }
        'save' { $g.DrawRectangle($pen, (P 2), (P 2), (P 12), (P 12)); $g.DrawRectangle($pen, (P 5), (P 2), (P 6), (P 4)); $g.DrawRectangle($pen, (P 4.5), (P 9), (P 7), (P 5)) }
        'keyboard' { $g.DrawRectangle($pen, (P 1), (P 4), (P 14), (P 8.5)); foreach ($q in @(3.5, 6.5, 9.5, 12.5)) { $g.FillRectangle($br, (P ($q - 0.8)), (P 6), (P 1.6), (P 1.6)) }; $g.DrawLine($pen, (P 4.5), (P 10), (P 11.5), (P 10)) }
        'bug' { $g.DrawEllipse($pen, (P 4.5), (P 4), (P 7), (P 10)); $g.DrawLine($pen, (P 8), (P 4), (P 8), (P 14)); foreach ($y in 6.5, 9.5, 12) { $g.DrawLine($pen, (P 1.5), (P $y), (P 4.5), (P $y)); $g.DrawLine($pen, (P 11.5), (P $y), (P 14.5), (P $y)) }; $g.DrawLine($pen, (P 6), (P 4.5), (P 4.5), (P 1.5)); $g.DrawLine($pen, (P 10), (P 4.5), (P 11.5), (P 1.5)) }
    }
    $pen.Dispose(); $br.Dispose(); $g.Dispose()
    $script:IconCache[$key] = $bmp
    return $bmp
}

function Get-IbKindColor([string]$Kind) {
    switch ($Kind) { 'good' { return $IanitorTheme.Good } 'bad' { return $IanitorTheme.Bad } 'warn' { return $IanitorTheme.Warn } 'dim' { return $IanitorTheme.TextDim } default { return $IanitorTheme.Text } }
}

# ---------------------------------------------------------------- facts ----------------------------------------------

function Get-IbFacts {
    # what this PC reports; -TestFacts replaces it with a fixture (tests never depend on this laptop)
    if ($TestFacts) {
        $f = ConvertTo-IbOrdered (Get-Content -LiteralPath $TestFacts -Raw | ConvertFrom-Json)
        if (-not $f.Usb) { $f.Usb = @() }
        return $f
    }
    return [ordered]@{
        Admin = Test-IbAdmin
        Adk   = Find-IbAdk
        Pkg   = Find-IbPackageManager $script:S.WorkDir
        Free  = Get-IbFreeBytes $script:S.WorkDir
        Usb   = @(Get-IbUsbDisks)
        CatalogXml = $(if ($script:S.WorkDir) { $p = Join-Path $script:S.WorkDir 'cache\catalog\x\products.xml'; if (Test-Path -LiteralPath $p) { $p } })
        ThisPc = Get-IbThisPcFacts   # job 4: can this PC's own Windows be the source (read from its files, about a second)
    }
}

# ---------------------------------------------------------------- the page -------------------------------------------

$form = New-IanitorForm -Title 'Ianitor builder' -Width 900 -Height 820
$page = New-IanitorScrollPage $form
$root = $page.Root
$closeBtn = Add-IanitorPageFoot -Page $page -Form $form -Credit ("Windows PE and DISM come from your own copy of the Microsoft ADK. The Windows files come from this PC, your own file or " +
    "a Microsoft download. Ianitor contains no Microsoft files. The section Tools shows the licence of each tool. " +
    'pinget: Devolutions, MIT. Ianitor: MIT.')

$script:Col = New-Object System.Windows.Forms.FlowLayoutPanel
$script:Col.FlowDirection = 'TopDown'; $script:Col.WrapContents = $false; $script:Col.AutoSize = $true; $script:Col.AutoSizeMode = 'GrowAndShrink'
$script:Col.BackColor = $IanitorTheme.Slate; $script:Col.Location = New-Object System.Drawing.Point(18, 14)
$root.Controls.Add($script:Col)
$script:Lines = New-Object System.Collections.ArrayList   # every wrapping line, re-sized on resize

function Get-IbWidth { return [Math]::Max(480, $root.ClientSize.Width - 40) }

function Set-IbDoubleBuffer($Control) {
    # DoubleBuffered is protected in WinForms; set it so a repaint never shows the white background first
    try { $Control.GetType().GetProperty('DoubleBuffered', [Reflection.BindingFlags]'Instance, NonPublic').SetValue($Control, $true, $null) } catch { }
}

function New-IbLabel([string]$Text, [string]$Kind, [switch]$Bold) {
    $l = New-IanitorLabel -Text $Text
    if ($Bold) { $l.Font = $IanitorTheme.UiFontBold }
    if ($Kind) { $l.ForeColor = Get-IbKindColor $Kind }
    $l.Margin = New-Object System.Windows.Forms.Padding(2, 5, 8, 3)
    return $l
}

function New-IbButton([string]$Text, [string]$Icon, [scriptblock]$OnClick, [switch]$Primary) {
    $b = New-IanitorButton -Text $Text -Width 10 -Height 30
    $b.AutoSize = $true; $b.AutoSizeMode = 'GrowOnly'; $b.MinimumSize = New-Object System.Drawing.Size(90, 30)
    $b.Padding = New-Object System.Windows.Forms.Padding(4, 0, 6, 0)
    $b.Margin = New-Object System.Windows.Forms.Padding(2, 2, 6, 4)
    if ($Icon) { $b.Image = New-IbIcon $Icon 16 $(if ($Primary) { $IanitorTheme.Amber } else { $IanitorTheme.Text }); $b.ImageAlign = 'MiddleLeft'; $b.TextImageRelation = 'ImageBeforeText' }
    if ($Primary) { $b.FlatAppearance.BorderColor = $IanitorTheme.Amber; $b.ForeColor = $IanitorTheme.Amber; $b.Font = $IanitorTheme.UiFontBold }
    $b.Add_Click($OnClick)
    return $b
}

function New-IbLine([string]$Icon, $Label, [object[]]$More, [int]$Indent = 0, $IconColor = $null) {
    # one line: the icon BESIDE its words, then any buttons; wraps to the page width
    $line = New-Object System.Windows.Forms.FlowLayoutPanel
    $line.FlowDirection = 'LeftToRight'; $line.WrapContents = $true; $line.AutoSize = $true; $line.AutoSizeMode = 'GrowAndShrink'
    $line.BackColor = $IanitorTheme.Slate; $line.Margin = New-Object System.Windows.Forms.Padding($Indent, 0, 0, 2)
    if ($Icon) {
        $pic = New-Object System.Windows.Forms.PictureBox; $pic.Size = New-Object System.Drawing.Size(18, 18); $pic.SizeMode = 'CenterImage'
        $pic.Margin = New-Object System.Windows.Forms.Padding(0, 6, 4, 0); $pic.Name = 'icon'
        $pic.Image = New-IbIcon $Icon 16 $IconColor; $line.Controls.Add($pic)
    }
    if ($Label) { $Label.Name = 'text'; $line.Controls.Add($Label) }
    foreach ($m in @($More)) { if ($m) { $line.Controls.Add($m) } }
    [void]$script:Lines.Add($line)
    Set-IbLineWidth $line
    return $line
}

function Set-IbLineWidth($Line) {
    $w = (Get-IbWidth) - $Line.Margin.Left
    $Line.MaximumSize = New-Object System.Drawing.Size($w, 0); $Line.MinimumSize = New-Object System.Drawing.Size($w, 0)
    $t = $Line.Controls['text']; if ($t -is [System.Windows.Forms.Label]) { $t.MaximumSize = New-Object System.Drawing.Size(($w - 40), 0) }
    if ($Line.Tag -eq 'toolrow') {
        # a tool row (221A): the folder line wraps in what the button column leaves free
        $bw = $Line.Controls['btns'].PreferredSize.Width
        $Line.Controls['path'].MaximumSize = New-Object System.Drawing.Size([Math]::Max(200, $w - $bw - 50), 0)
    }
}

# ---- the tool lists (Erlend, 1 Dec 2026, 220A-223A): both lists grouped by where the tool goes, the tools file's order
# inside a group, and a tool's GPL source right under it, indented (manifest "sourceOf")
$script:IbGroups = @(
    @{ Key = 'pe'; Icon = 'disc'; Title = 'In the PE'; Where = 'X:\Program Files and System32' },
    @{ Key = 'web'; Icon = 'tools'; Title = 'In the IanitorPE menu'; Where = 'X:\Windows\Web\Ianitor' },
    @{ Key = 'stick'; Icon = 'usb'; Title = 'On the stick'; Where = '<stick>\ianitorpe' })

function Get-IbToolGroup($T) {
    if ($T.web) { return 'web' }
    if ($T.stick) { return 'stick' }
    return 'pe'
}

function Get-IbToolRows {
    # -> rows @{ Group; Tool; Sub } in display order; Group is set on the first row of a group only
    $all = @($script:Manifest | Where-Object { -not $_.helper })
    $rows = @(); $done = @{}
    foreach ($g in $script:IbGroups) {
        $first = $true
        foreach ($tool in @($all | Where-Object { -not $_.sourceOf -and (Get-IbToolGroup $_) -eq $g.Key })) {
            $rows += @{ Group = $(if ($first) { $g } else { $null }); Tool = $tool; Sub = $false }; $first = $false; $done[$tool.Id] = $true
            foreach ($srcTool in @($all | Where-Object { $_.sourceOf -eq $tool.Id })) { $rows += @{ Group = $null; Tool = $srcTool; Sub = $true }; $done[$srcTool.Id] = $true }
        }
    }
    # a source whose tool is missing from the file is still listed (last), never dropped without a word
    foreach ($tool in $all) { if (-not $done[$tool.Id]) { $rows += @{ Group = $null; Tool = $tool; Sub = $false } } }
    return $rows
}

function Get-IbToolLabel($T, [bool]$Sub) {
    if ($Sub -and $T.subName) { return [string]$T.subName }
    # a tool we build ourselves says so on its row (Erlend, 6 Dec 2026: "Testdisk and PhotoRec needs to be flagged
    # that they are ianitor builds, not the standard program"); the manifest's ianitorBuild says how
    if ($T.ianitorBuild) { return ([string]$T.Name + ' (Ianitor build)') }
    return [string]$T.Name
}

function Add-IbGroupHead($G) {
    $h = New-IbLabel $G.Title '' -Bold; $h.ForeColor = $IanitorTheme.Amber
    $line = New-IbLine $G.Icon $h @((New-IbLabel $G.Where 'dim')) 0 $IanitorTheme.Amber
    $line.Margin = New-Object System.Windows.Forms.Padding(0, 10, 0, 0)
    [void](Add-IbLine $line)
}

function New-IbToolRow([string]$Name, [object[]]$Buttons, [int]$Indent) {
    # 221A: the name on top, the folder under it, the buttons in a fixed column on the right (the same place on every row)
    $tl = New-Object System.Windows.Forms.TableLayoutPanel
    $tl.ColumnCount = 2; $tl.RowCount = 2; $tl.AutoSize = $true; $tl.AutoSizeMode = 'GrowAndShrink'; $tl.BackColor = $IanitorTheme.Slate
    [void]$tl.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100)))
    [void]$tl.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::AutoSize)))
    [void]$tl.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))
    [void]$tl.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))
    $tl.Margin = New-Object System.Windows.Forms.Padding($Indent, 2, 0, 4); $tl.Tag = 'toolrow'
    $head = New-Object System.Windows.Forms.FlowLayoutPanel
    $head.FlowDirection = 'LeftToRight'; $head.WrapContents = $false; $head.AutoSize = $true; $head.AutoSizeMode = 'GrowAndShrink'
    $head.BackColor = $IanitorTheme.Slate; $head.Margin = New-Object System.Windows.Forms.Padding(0)
    $pic = New-Object System.Windows.Forms.PictureBox; $pic.Size = New-Object System.Drawing.Size(18, 18); $pic.SizeMode = 'CenterImage'
    $pic.Margin = New-Object System.Windows.Forms.Padding(0, 6, 4, 0); $pic.Image = New-IbIcon 'package' 16 $IanitorTheme.Amber
    $head.Controls.Add($pic); $head.Controls.Add((New-IbLabel $Name '' -Bold))
    $path = New-IbLabel '' 'dim'; $path.Name = 'path'; $path.Margin = New-Object System.Windows.Forms.Padding(24, 0, 8, 2)
    $bp = New-Object System.Windows.Forms.FlowLayoutPanel; $bp.Name = 'btns'
    $bp.FlowDirection = 'LeftToRight'; $bp.WrapContents = $false; $bp.AutoSize = $true; $bp.AutoSizeMode = 'GrowAndShrink'
    $bp.BackColor = $IanitorTheme.Slate; $bp.Margin = New-Object System.Windows.Forms.Padding(0, 2, 0, 0); $bp.Anchor = 'Top, Right'
    foreach ($b in @($Buttons)) { if ($b) { $bp.Controls.Add($b) } }
    $tl.Controls.Add($head, 0, 0); $tl.Controls.Add($path, 0, 1); $tl.Controls.Add($bp, 1, 0); $tl.SetRowSpan($bp, 2)
    [void]$script:Lines.Add($tl)
    Set-IbLineWidth $tl
    return @{ Row = $tl; Path = $path }
}

function Set-IbLine($Line, [string]$Icon, [string]$Text, [string]$Kind) {
    $t = $Line.Controls['text']; if ($t) { $t.Text = $Text; $t.ForeColor = Get-IbKindColor $Kind }
    $p = $Line.Controls['icon']
    if ($p) {
        $c = $(if ($Kind -eq 'good' -or $Kind -eq 'bad' -or $Kind -eq 'warn') { Get-IbKindColor $Kind } else { $IanitorTheme.Amber })
        $p.Image = New-IbIcon $Icon 16 $c
    }
}

function Add-IbSection([string]$Icon, [string]$Title) {
    $h = New-IanitorLabel -Text $Title; $h.Font = (New-Object System.Drawing.Font('Calibri', 13, [System.Drawing.FontStyle]::Bold))
    $h.ForeColor = $IanitorTheme.Amber; $h.Margin = New-Object System.Windows.Forms.Padding(0, 2, 0, 2)
    $line = New-IbLine $Icon $h @() 0
    $line.Margin = New-Object System.Windows.Forms.Padding(0, 14, 0, 4)
    $line.Controls['icon'].Image = New-IbIcon $Icon 18; $line.Controls['icon'].Size = New-Object System.Drawing.Size(20, 20)
    $rule = New-Object System.Windows.Forms.Panel; $rule.Height = 1; $rule.BackColor = $IanitorTheme.Line; $rule.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 6)
    $rule.Width = Get-IbWidth; $rule.Tag = 'rule'
    $script:Col.Controls.Add($line); $script:Col.Controls.Add($rule)
}

function Add-IbLine($Line) { $script:Col.Controls.Add($Line); return $Line }

function Set-IbComboTheme($Combo) {
    # a drop-down list paints itself white with visual styles on; draw the items in the palette instead
    $Combo.DrawMode = 'OwnerDrawFixed'; $Combo.ItemHeight = 20
    $Combo.Add_DrawItem({
        param($s, $e)
        $sel = ($e.State -band [System.Windows.Forms.DrawItemState]::Selected) -and -not ($e.State -band [System.Windows.Forms.DrawItemState]::ComboBoxEdit)
        $bg = $(if ($sel) { $IanitorTheme.SlateSel } else { $IanitorTheme.SlateRise })
        $fg = $(if ($s.Enabled) { $IanitorTheme.Text } else { $IanitorTheme.TextFaint })
        $b = New-Object System.Drawing.SolidBrush($bg); $e.Graphics.FillRectangle($b, $e.Bounds); $b.Dispose()
        if ($e.Index -ge 0) {
            [System.Windows.Forms.TextRenderer]::DrawText($e.Graphics, [string]$s.Items[$e.Index], $s.Font, $e.Bounds, $fg,
                ([System.Windows.Forms.TextFormatFlags]::VerticalCenter -bor [System.Windows.Forms.TextFormatFlags]::Left -bor [System.Windows.Forms.TextFormatFlags]::EndEllipsis))
        }
    })
}

# heading + intro
$head = New-IanitorHeader -Text 'Ianitor builder'
$head.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 4)
$script:Col.Controls.Add($head)
$intro = New-IbLabel ('Makes your own IanitorPE rescue stick on this PC. Microsoft does not allow anyone to publish a ready-made Windows PE, so ' +
    'the builder uses your own copy of Microsoft' + [char]39 + 's ADK and downloads the other tools. Work from the top to the bottom. ' +
    'Each line shows a mark when it is ready. Then press Build Ianitor.') 'dim'
[void](Add-IbLine (New-IbLine 'info' $intro @() 0))

# --- Folders: first on the page (Erlend, 6 Dec 2026). Every download, the build and the logs go into the work folder;
# on a first run nothing is written anywhere until the user has chosen it or pressed "Use this folder".
Add-IbSection 'folder' 'Folders'
$btnWorkOk = New-IbButton 'Use this folder' 'ok' { Set-IbWorkChosen } -Primary
$btnWork = New-IbButton 'Choose folder...' 'folder' { Select-IbFolder 'WorkDir' }
$btnWorkOpen = New-IbButton 'Open' 'folder' { Open-IbFolder $script:S.WorkDir }
$lnWork = Add-IbLine (New-IbLine 'folder' (New-IbLabel '' '') @($btnWorkOk, $btnWork, $btnWorkOpen))
$lnWorkNote = Add-IbLine (New-IbLine $null (New-IbLabel '' 'dim') @() 26)
$lnFree = Add-IbLine (New-IbLine 'space' (New-IbLabel '' '') @() 26)
$btnOut = New-IbButton 'Choose folder...' 'folder' { Select-IbFolder 'OutputDir' }
$lnOut = Add-IbLine (New-IbLine 'disc' (New-IbLabel '' '') @($btnOut))

# --- This PC
Add-IbSection 'pc' 'This PC'
$lnAdmin = Add-IbLine (New-IbLine 'shield' (New-IbLabel '' '') @())
# the two kit lines first, then the button that installs both with its explanation right under it (erbo2, 6 Dec
# 2026, Erlend: the explanation under "Windows PE add-on: not found" looked as if it belonged to that line)
$lnAdk = Add-IbLine (New-IbLine 'kit' (New-IbLabel '' '') @())
$lnPe = Add-IbLine (New-IbLine 'pe' (New-IbLabel '' '') @())
$btnAdk = New-IbButton 'Install the ADK and PE add-on' 'download' { Start-IbInstallAdk }
$btnAdkPage = New-IbButton ("Microsoft's ADK page") 'web' { Open-IbUrl $IbAdkPage }
$lnAdkDo = Add-IbLine (New-IbLine $null $null @($btnAdk, $btnAdkPage) 26)
$lnPkg = Add-IbLine (New-IbLine 'package' (New-IbLabel '' 'dim') @() 26)
$btnLook = New-IbButton 'Look again' 'refresh' { Update-IbFacts }
[void](Add-IbLine (New-IbLine $null $null @($btnLook)))

# --- Windows source
Add-IbSection 'windows' 'Windows source'
$why = New-IbLabel ('Windows PE does not have all the files that Wi-Fi, the desktop icons, Dossier and PEroxide need. ' +
    'The build copies those files from Windows. Choose where: the Windows on this PC, a download, or your own file.') 'dim'
[void](Add-IbLine (New-IbLine 'info' $why @()))
# job 4 (1844A, 6 Dec 2026): this PC's own Windows first, and the choice whenever it fits; greyed out with the reason
# when it does not (1845A)
$rbPc = New-Object System.Windows.Forms.RadioButton; $rbPc.Text = 'Use this PC' + [char]39 + 's Windows'; $rbPc.AutoSize = $true
$rbPc.ForeColor = $IanitorTheme.Text; $rbPc.Margin = New-Object System.Windows.Forms.Padding(2, 4, 8, 2); $rbPc.UseMnemonic = $false
$lnPc = Add-IbLine (New-IbLine 'pc' $rbPc @())
$lnPcNote = Add-IbLine (New-IbLine $null (New-IbLabel '' 'dim') @() 26)
$rbDl = New-Object System.Windows.Forms.RadioButton; $rbDl.Text = 'Download Windows from Microsoft'; $rbDl.AutoSize = $true
$rbDl.ForeColor = $IanitorTheme.Text; $rbDl.Margin = New-Object System.Windows.Forms.Padding(2, 4, 8, 2); $rbDl.UseMnemonic = $false
$cbLang = New-Object System.Windows.Forms.ComboBox; $cbLang.DropDownStyle = 'DropDownList'; $cbLang.Width = 230
$cbLang.BackColor = $IanitorTheme.SlateRise; $cbLang.ForeColor = $IanitorTheme.Text; $cbLang.FlatStyle = 'Flat'
$cbLang.Margin = New-Object System.Windows.Forms.Padding(2, 3, 6, 2); Set-IbComboTheme $cbLang
$btnLangs = New-IbButton ("Get Microsoft's list") 'refresh' { Start-IbCatalog }
$lnDl = Add-IbLine (New-IbLine 'download' $rbDl @($cbLang, $btnLangs))
$lnDlNote = Add-IbLine (New-IbLine $null (New-IbLabel '' 'dim') @() 26)
$rbOwn = New-Object System.Windows.Forms.RadioButton; $rbOwn.Text = 'Use my own Windows 11 ISO, install.esd or install.wim'; $rbOwn.AutoSize = $true
$rbOwn.ForeColor = $IanitorTheme.Text; $rbOwn.Margin = New-Object System.Windows.Forms.Padding(2, 4, 8, 2); $rbOwn.UseMnemonic = $false
$btnOwn = New-IbButton 'Choose file...' 'folder' { Select-IbOwnSource }
$btnOwn.MinimumSize = New-Object System.Drawing.Size(140, 30)   # a longer label than "Choose...": keep the whole text visible
$lnOwn = Add-IbLine (New-IbLine 'disc' $rbOwn @($btnOwn))
$lnOwnNote = Add-IbLine (New-IbLine $null (New-IbLabel '' 'dim') @() 26)
$rbPc.Add_CheckedChanged({ if ($rbPc.Checked -and -not $script:Filling) { $script:S.Source.Kind = 'thispc'; Update-IbState } })
$rbDl.Add_CheckedChanged({ if ($rbDl.Checked) { $script:S.Source.Kind = 'download'; Update-IbState } })
$rbOwn.Add_CheckedChanged({ if ($rbOwn.Checked) { $script:S.Source.Kind = 'file'; Update-IbState } })
$cbLang.Add_SelectedIndexChanged({ if ($cbLang.SelectedIndex -ge 0 -and -not $script:Filling) { $script:S.Source.Language = $script:LangCodes[$cbLang.SelectedIndex]; Update-IbState } })

# --- Tools
Add-IbSection 'tools' 'Tools'
[void](Add-IbLine (New-IbLine 'info' (New-IbLabel ('When you build, the builder downloads each tool from its maker or from Ianitor' + [char]39 + 's own tools release on GitHub. It checks each file against a known fingerprint (hash). Closed freeware is off until you ' +
    'tick it: you must accept its licence yourself.') 'dim') @()))
$script:ToolBoxes = @{}
# 223A: the same groups and order as Developer, Local builds (build-time helpers such as 7zr are not listed)
foreach ($row in @(Get-IbToolRows)) {
    $t = $row.Tool
    if ($row.Group) { Add-IbGroupHead $row.Group }
    if ($t.sourceOf) { continue }   # 1358B: the GPL source has one switch under What to make, no tick per tool
    $cb = New-Object System.Windows.Forms.CheckBox; $cb.AutoSize = $true; $cb.UseMnemonic = $false
    $cb.ForeColor = $IanitorTheme.Text; $cb.Margin = New-Object System.Windows.Forms.Padding(2, 4, 6, 2)
    $cb.Text = Get-IbToolLabel $t $row.Sub; $cb.Tag = $t.Id
    $cb.Checked = Test-IbToolWanted $t $script:S
    # a required tool stays ticked but readable (a disabled box greys its words out)
    if ($t.required) { $cb.Checked = $true; $cb.AutoCheck = $false; $cb.Text = $cb.Text + ' (always included)' }
    $cb.Add_CheckedChanged({ param($s, $e) $script:S.Tools[$s.Tag] = $s.Checked; Update-IbState })
    $note = $t.licence
    if ($t.ianitorBuild) { $note = [string]$t.ianitorBuild + '. ' + $note }
    $more = @()
    $pinned = [bool]($t.url -and $t.sha256)
    # every download names its size (6 Dec 2026); the GPL source's total is on the give-away switch, which fetches it
    if ($pinned -and [int64]$t.size -gt 0) { $note += ' - ' + (Format-IbSize ([int64]$t.size)) + ' download' }
    # Tools is a plain tick list (Erlend, 1 Dec 2026, "C"): every own-folder choice lives once, under Developer, Local builds
    if (-not $pinned -and $t.required) {
        $note += ' - no download yet: choose your own build folder under Developer, Local builds'
    } elseif (-not $pinned) { $note += ' - no download yet, left out of the build' }
    $nl = New-IbLabel $note $(if (-not $pinned) { 'warn' } else { 'dim' }); $nl.Name = 'note'
    $line = Add-IbLine (New-IbLine $(if ($t.closed) { 'warn' } else { 'package' }) $cb (@($nl) + $more) $(if ($row.Sub) { 26 } else { 0 }) $(if ($t.closed) { $IanitorTheme.Warn } else { $null }))
    $script:ToolBoxes[$t.Id] = @{ Box = $cb; Note = $nl; Tool = $t; BaseNote = $note }
}

# --- What to make
Add-IbSection 'package' 'What to make'
$lnIso = Add-IbLine (New-IbLine 'disc' (New-IbLabel '' '') @())
$cbStick = New-Object System.Windows.Forms.CheckBox; $cbStick.Text = 'Also make a USB stick'; $cbStick.AutoSize = $true; $cbStick.UseMnemonic = $false
$cbStick.ForeColor = $IanitorTheme.Text; $cbStick.Margin = New-Object System.Windows.Forms.Padding(2, 4, 6, 2)
$cbUsb = New-Object System.Windows.Forms.ComboBox; $cbUsb.DropDownStyle = 'DropDownList'; $cbUsb.Width = 300
$cbUsb.BackColor = $IanitorTheme.SlateRise; $cbUsb.ForeColor = $IanitorTheme.Text; $cbUsb.FlatStyle = 'Flat'; $cbUsb.Margin = New-Object System.Windows.Forms.Padding(2, 3, 6, 2); Set-IbComboTheme $cbUsb
$btnUsb = New-IbButton 'Look again' 'refresh' { Update-IbFacts }
$lnStick = Add-IbLine (New-IbLine 'usb' $cbStick @($cbUsb, $btnUsb))
$lnStickNote = Add-IbLine (New-IbLine $null (New-IbLabel 'Copy the files on the stick to another disk first. Writing the stick ERASES everything on it, and you cannot get it back. Before the builder writes anything, you must type the letter of the stick.' 'warn') @() 26)
$cbStick.Add_CheckedChanged({ Update-IbState })
# 1358B (Erlend, 4 Dec 2026): the GPL source goes onto the stick only for a stick that is given away; off by default
$cbGive = New-Object System.Windows.Forms.CheckBox; $cbGive.Text = 'Include the GPL source (for a stick you give away)'; $cbGive.AutoSize = $true
$cbGive.UseMnemonic = $false; $cbGive.ForeColor = $IanitorTheme.Text; $cbGive.Margin = New-Object System.Windows.Forms.Padding(2, 4, 6, 2); $cbGive.Tag = 'GiveAway'
$cbGive.Add_CheckedChanged({ param($s, $e) if (-not $script:Filling) { $script:S.Options[$s.Tag] = $s.Checked; Update-IbState } })
[void](Add-IbLine (New-IbLine 'package' $cbGive @()))
$srcAll = [int64](@($script:Manifest | Where-Object { $_.sourceOf -and $_.url -and [int64]$_.size -gt 0 } | ForEach-Object { [int64]$_.size }) | Measure-Object -Sum).Sum
[void](Add-IbLine (New-IbLine $null (New-IbLabel ('Off: the build does not download the source of the GPL tools, and the stick is for your own use only. ' +
    'On: the build also downloads that source (' + (Format-IbSize $srcAll) + ') and puts it on the stick. You can then give the stick to other people.') 'dim') @() 26))

function New-IbCombo([int]$Width) {
    $c = New-Object System.Windows.Forms.ComboBox; $c.DropDownStyle = 'DropDownList'; $c.Width = $Width
    $c.BackColor = $IanitorTheme.SlateRise; $c.ForeColor = $IanitorTheme.Text; $c.FlatStyle = 'Flat'
    $c.Margin = New-Object System.Windows.Forms.Padding(2, 3, 6, 2); Set-IbComboTheme $c
    return $c
}
# 303: keyboard and time zone on the stick, both from this PC unless changed (decision C of 30 Nov was right for one
# Norwegian stick; the builder makes sticks for other people). The layouts are the panel's own list.
$panelDir = $(if ($script:S.Contains('Sources') -and $script:S.Sources -and $script:S.Sources['Panel']) { [string]$script:S.Sources['Panel'] } else { Join-Path $RepoRoot 'pe\panel' })
$script:Keyboards = @(Get-IbKeyboards (Join-Path $panelDir 'ianitor-menu.ps1'))
function Set-IbPcDefaults {
    # an empty keyboard or time zone (a first run, an older settings file) takes this PC's own
    if (-not ($script:S.Contains('Keyboard') -and $script:S.Keyboard)) { $script:S['Keyboard'] = Get-IbPcKeyboard $script:Keyboards }
    if (-not ($script:S.Contains('TimeZone') -and $script:S.TimeZone)) { try { $script:S['TimeZone'] = (Get-TimeZone).Id } catch { $script:S['TimeZone'] = 'W. Europe Standard Time' } }
}
Set-IbPcDefaults
# 372B: this PC's layout is offered by its raw code when it is not one of the panel's list (the panel accepts codes)
$pcRaw = [string](Get-IbPcKeyboard $script:Keyboards)
foreach ($raw in @($pcRaw, [string]$script:S.Keyboard)) {
    if ($raw -match '^[0-9a-fA-F]{4}:[0-9a-fA-F]{8}$' -and -not @($script:Keyboards | Where-Object { $_.Id -eq $raw -or $_.Code -eq $raw }).Count) {
        $nm = $(if ($raw -eq $pcRaw) { 'This PC' + [char]39 + 's layout (' + $raw.ToLowerInvariant() + ')' } else { 'Layout ' + $raw.ToLowerInvariant() + ' (from the settings)' })
        $script:Keyboards += @{ Id = $raw.ToLowerInvariant(); Name = $nm; Code = $raw.ToLowerInvariant() }
    }
}
$cbKbd = New-IbCombo 220
foreach ($k in $script:Keyboards) { [void]$cbKbd.Items.Add([string]$k.Name) }
$cbKbd.Add_SelectedIndexChanged({ if ($cbKbd.SelectedIndex -ge 0 -and -not $script:Filling) { $script:S['Keyboard'] = [string]$script:Keyboards[$cbKbd.SelectedIndex].Id; Update-IbState } })
$lnKbd = Add-IbLine (New-IbLine 'keyboard' (New-IbLabel 'Keyboard on the stick:' '') @($cbKbd))
$script:Zones = @([TimeZoneInfo]::GetSystemTimeZones())
$cbTz = New-IbCombo 420
foreach ($z in $script:Zones) { [void]$cbTz.Items.Add([string]$z.DisplayName) }
$cbTz.Add_SelectedIndexChanged({ if ($cbTz.SelectedIndex -ge 0 -and -not $script:Filling) { $script:S['TimeZone'] = [string]$script:Zones[$cbTz.SelectedIndex].Id; Update-IbState } })
$lnTz = Add-IbLine (New-IbLine 'clock' (New-IbLabel 'Time zone:' '') @($cbTz))
# 314: Secure Boot signing of the boot manager
$cbSign = New-IbCombo 300
foreach ($t in @('2011 (older PCs)', '2023 (updated PCs)')) { [void]$cbSign.Items.Add($t) }
$cbSign.Add_SelectedIndexChanged({ if ($cbSign.SelectedIndex -ge 0 -and -not $script:Filling) { $script:S.Output['BootSigning'] = $(if ($cbSign.SelectedIndex -eq 1) { '2023' } else { '2011' }); Update-IbState } })
$lnSign = Add-IbLine (New-IbLine 'shield' (New-IbLabel 'Secure Boot signing:' '') @($cbSign))
[void](Add-IbLine (New-IbLine $null (New-IbLabel 'Not sure? Keep 2011. If a PC does not start the stick, make a new stick with 2023.' 'dim') @() 26))
# 308: extra drivers (storage, network) into the PE itself
$btnDrv = New-IbButton 'Choose folder...' 'folder' { Select-IbDriverFolder }
$btnDrvNone = New-IbButton 'No extra drivers' 'stop' { $script:S['ExtraDrivers'] = ''; Update-IbState }
$lnDrv = Add-IbLine (New-IbLine 'folder' (New-IbLabel '' '') @($btnDrv, $btnDrvNone))
# 316: virus signatures fetched on this PC by the stick's own freshclam, so Virus scan works without a network
$btnSig = New-IbButton 'Get virus signatures now' 'download' { Start-IbSignatures }
$lnSig = Add-IbLine (New-IbLine 'bug' (New-IbLabel '' '') @($btnSig))

# --- Developer (dogfood: the Ianitor test builds go through this same window and engine)
Add-IbSection 'code' 'Developer'
[void](Add-IbLine (New-IbLine 'info' (New-IbLabel ('For building and testing Ianitor itself. The test builds use this same window and engine with ' +
    'their own settings file, so every test round also tests what users get.') 'dim') @()))
$script:OptBoxes = @{ GiveAway = $cbGive }   # 1358B: filled from the settings like the Developer switches below
foreach ($o in @(@('NoWifi', 'Build without the Wi-Fi stack (-NoWifi)'), @('Aero', 'Stock Aero look instead of the Ianitor colours (-Aero)'),
                 @('RodaShell', 'RodaPE as the PE shell, an experiment'),
                 # 256: the boot overlay is the developer loop (Run-IanitorVm.ps1 -Override); off in every user build
                 @('DevOverride', 'Let the stick folder \ianitorpe\override replace PE scripts at boot (developer test loop)'),
                 # 1706A: a user build never shows a tile that starts nothing
                 @('ShowPlanned', 'Show the planned tools in the IanitorPE menu (dimmed, marked "planned")'),
                 # 1838A/1840A: the test agent for VM test rounds; a release build refuses it
                 @('DevAgent', 'Test agent on COM1 for test rounds in a virtual machine (never on a real stick)'))) {
    $cb = New-Object System.Windows.Forms.CheckBox; $cb.AutoSize = $true; $cb.UseMnemonic = $false; $cb.Text = $o[1]; $cb.Tag = $o[0]
    $cb.ForeColor = $IanitorTheme.Text; $cb.Margin = New-Object System.Windows.Forms.Padding(2, 4, 6, 2)
    $cb.Add_CheckedChanged({ param($s, $e) if (-not $script:Filling) { $script:S.Options[$s.Tag] = $s.Checked; Update-IbState } })
    [void](Add-IbLine (New-IbLine 'switch' $cb @()))
    $script:OptBoxes[$o[0]] = $cb
}
$script:LocalLines = @{}
[void](Add-IbLine (New-IbLine 'folder' (New-IbLabel ('Local builds instead of downloads (your own RodaPE publish, a Dossier build folder, ' +
    'a tool you are testing). Ianitor' + [char]39 + 's own tools always come from the Ianitor project folder.') '' -Bold) @()))
# 220A-222A: grouped by where the tool goes, two-line rows, a source right under its tool
foreach ($row in @(Get-IbToolRows)) {
    $t = $row.Tool
    if ($row.Group) { Add-IbGroupHead $row.Group }
    $bc = New-IbButton 'Choose folder...' 'folder' { param($s, $e) Select-IbToolPath $s.Tag }; $bc.Tag = $t.Id
    $bx = New-IbButton 'Use the download' 'download' { param($s, $e) if ($script:S.ToolPaths.Contains($s.Tag)) { $script:S.ToolPaths.Remove($s.Tag) }; Update-IbState }; $bx.Tag = $t.Id
    # "Use the download" left of "Choose folder...", so "Choose folder..." is at the right edge on every row
    $tr = New-IbToolRow (Get-IbToolLabel $t $row.Sub) @($bx, $bc) $(if ($row.Sub) { 26 } else { 0 })
    [void](Add-IbLine $tr.Row)
    $script:LocalLines[$t.Id] = @{ Line = $tr.Row; Path = $tr.Path; Clear = $bx; Tool = $t }
}
$btnLoad = New-IbButton 'Load settings...' 'folder' { Open-IbSettingsFile }
$btnSaveAs = New-IbButton 'Save settings as...' 'save' { Save-IbSettingsFile }
$lnSettings = Add-IbLine (New-IbLine 'save' (New-IbLabel '' 'dim') @($btnLoad, $btnSaveAs))

# --- Build
Add-IbSection 'build' 'Build'
# 302: what the stick will have and not have, and why, in one plain line above Build
$lnContents = Add-IbLine (New-IbLine 'info' (New-IbLabel '' '') @())
# what Build will download, in bytes, before it is pressed (6 Dec 2026)
$lnDown = Add-IbLine (New-IbLine 'download' (New-IbLabel '' '') @())
$btnBuild = New-IbButton 'Build Ianitor' 'build' { Start-IbBuild } -Primary
$lnReady = New-IbLabel '' 'dim'
[void](Add-IbLine (New-IbLine $null $null @($btnBuild, $lnReady)))
$lnReady.Margin = New-Object System.Windows.Forms.Padding(4, 8, 6, 2)

$script:RunCol = New-Object System.Windows.Forms.FlowLayoutPanel
$script:RunCol.FlowDirection = 'TopDown'; $script:RunCol.WrapContents = $false; $script:RunCol.AutoSize = $true; $script:RunCol.AutoSizeMode = 'GrowAndShrink'
$script:RunCol.BackColor = $IanitorTheme.Slate; $script:RunCol.Margin = New-Object System.Windows.Forms.Padding(0, 6, 0, 0)
$script:Col.Controls.Add($script:RunCol)
$btnLog = New-IbButton 'Open the log' 'log' { Open-IbLog }
$btnStop = New-IbButton 'Stop' 'stop' { Stop-IbJob }
$btnRaw = New-IbButton ("Show the build's own output") 'raw' { Switch-IbRaw }
$btnOutDir = New-IbButton 'Open the output folder' 'folder' { Open-IbFolder $script:S.OutputDir }
$script:Verdict = New-IbLabel '' 'dim' -Bold
$lnVerdict = Add-IbLine (New-IbLine 'info' $script:Verdict @())
$lnRunBtns = Add-IbLine (New-IbLine $null $null @($btnLog, $btnStop, $btnRaw, $btnOutDir))
$script:Raw = New-Object System.Windows.Forms.TextBox
$script:Raw.Multiline = $true; $script:Raw.ReadOnly = $true; $script:Raw.ScrollBars = 'Vertical'; $script:Raw.WordWrap = $false
$script:Raw.BackColor = $IanitorTheme.SlateDark; $script:Raw.ForeColor = $IanitorTheme.Text; $script:Raw.BorderStyle = 'FixedSingle'
$script:Raw.Font = (New-Object System.Drawing.Font('Consolas', 9)); $script:Raw.Height = 260; $script:Raw.Visible = $false
$script:Col.Controls.Add($script:Raw)
$script:RawBuf = New-Object System.Text.StringBuilder   # the output lines of one tick (Send-IbRaw)
foreach ($c in @($lnVerdict, $lnRunBtns)) { $c.Visible = $false }
# no white flash when the page re-lays itself during a run (1 Dec 2026)
foreach ($c in @($root, $script:Col, $script:RunCol)) { Set-IbDoubleBuffer $c }

function Update-IbLayout {
    $root.SuspendLayout(); Suspend-IbDraw
    try {
        foreach ($l in $script:Lines) { Set-IbLineWidth $l }
        foreach ($c in $script:Col.Controls) { if ($c.Tag -eq 'rule') { $c.Width = Get-IbWidth } }
        $intro.MaximumSize = New-Object System.Drawing.Size(((Get-IbWidth) - 40), 0)
        $script:Raw.Width = Get-IbWidth
        foreach ($r in $script:RunCol.Controls) { Set-IbRowWidth $r }
    } finally { Resume-IbDraw; $root.ResumeLayout() }
}

# ---------------------------------------------------------------- state ----------------------------------------------

# ---- one repaint per refresh (Erlend, 2 Dec 2026: "the builder still shows huge white fields when you refresh
# something"). A refresh rewrote ~40 lines one by one, and every change re-laid and repainted the page while slow checks
# (ADK, USB disks, the Windows image) held the window, so half-drawn areas showed white. Now the page stops drawing
# (WM_SETREDRAW) and laying out for the whole refresh and is repainted once at the end. Nested calls count.
if (-not ('IbRedraw' -as [type])) {
    Add-Type -Namespace '' -Name IbRedraw -MemberDefinition '[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern System.IntPtr SendMessage(System.IntPtr h, int m, System.IntPtr w, System.IntPtr l);'
}
$script:FreezeDepth = 0
function Suspend-IbDraw {
    $script:FreezeDepth++
    if ($script:FreezeDepth -ne 1) { return }
    $script:Col.SuspendLayout()
    if ($root.IsHandleCreated -and -not $RenderPng) { [void][IbRedraw]::SendMessage($root.Handle, 0x000B, [IntPtr]::Zero, [IntPtr]::Zero) }
}
function Resume-IbDraw {
    if ($script:FreezeDepth -le 0) { return }
    $script:FreezeDepth--
    if ($script:FreezeDepth -ne 0) { return }
    $script:Col.ResumeLayout($true)
    if ($root.IsHandleCreated -and -not $RenderPng) {
        [void][IbRedraw]::SendMessage($root.Handle, 0x000B, [IntPtr]1, [IntPtr]::Zero)
        $root.Refresh()   # invalidates the page and every child, and paints once
    }
}

function Update-IbFacts {
    # the PC's facts take a few seconds (ADK, USB disks): the wait cursor, and no drawing until the page is whole again
    $form.UseWaitCursor = $true; Suspend-IbDraw
    try { Update-IbFactsNow } finally { Resume-IbDraw; $form.UseWaitCursor = $false }
}

function Update-IbState {
    Suspend-IbDraw
    try { Update-IbStateNow } finally { Resume-IbDraw }
}

function Update-IbFactsNow {
    $script:F = Get-IbFacts
    # languages: from Microsoft's list when it is in the work folder, else English only until "Get Microsoft's list"
    $script:Catalog = $null
    if ($script:F.CatalogXml -and (Test-Path -LiteralPath $script:F.CatalogXml)) { try { $script:Catalog = @(Read-IbCatalog $script:F.CatalogXml) } catch { $script:Catalog = $null } }
    # combo items are plain strings; the codes / disks sit in lists at the same index
    $script:Filling = $true
    $cbLang.Items.Clear(); $script:LangCodes = @()
    $langs = [ordered]@{ 'en-us' = 'English (United States)' }
    if ($script:Catalog) { $langs = Get-IbLanguages $script:Catalog }
    foreach ($k in $langs.Keys) { [void]$cbLang.Items.Add([string]$langs[$k]); $script:LangCodes += $k }
    $i = [array]::IndexOf($script:LangCodes, $script:S.Source.Language)
    if ($i -lt 0) { $i = [array]::IndexOf($script:LangCodes, 'en-us') }
    if ($cbLang.Items.Count) { $cbLang.SelectedIndex = [Math]::Max(0, $i) }
    # USB disks
    $cbUsb.Items.Clear(); $script:UsbDisks = @()
    foreach ($u in @($script:F.Usb)) {
        [void]$cbUsb.Items.Add(($(if ($u.Letter) { $u.Letter + ': ' } else { 'Disk ' + $u.Number + ': ' }) + $u.Name + ', ' + (Format-IbSize $u.Size)))
        $script:UsbDisks += , $u
    }
    if ($cbUsb.Items.Count) { $cbUsb.SelectedIndex = 0 }
    $script:Filling = $false
    Update-IbState
}

function Get-IbMissing {
    # what still stands between the user and a build, in plain words (empty = ready)
    $m = @()
    if (-not $script:FoldersChosen) { $m += 'a work folder (Folders, at the top: Use this folder or Choose folder...)' }
    # 2456: a work folder DISM cannot use (a share, a stick, an exFAT disk) is caught here, not after the first 20 GB
    if ($script:FoldersChosen) { $wp = Get-IbWorkFolderProblem ([string]$script:S.WorkDir); if ($wp) { $m += ('another work folder: ' + $script:S.WorkDir + ' ' + $wp + ' (Folders, at the top: Choose folder...)') } }
    if (-not $script:F.Admin) { $m += 'administrator rights' }
    if (-not $script:F.Adk.Found) { $m += 'the Windows ADK' }
    if (-not $script:F.Adk.PeFound) { $m += 'the Windows PE add-on' }
    if ($script:S.Source.Kind -eq 'file') {
        if (-not $script:S.Source.Path) { $m += 'your Windows file (ISO, install.esd or install.wim)' }
    }
    if ($null -ne $script:F.Free -and $script:F.Free -lt $IbMinFree) { $m += ('free space (' + (Format-IbSize $IbMinFree) + ')') }
    if ($cbStick.Checked -and $cbUsb.SelectedIndex -lt 0) { $m += 'a USB stick' }
    if ($cbStick.Checked -and $cbUsb.SelectedIndex -ge 0) {
        $u = $script:UsbDisks[$cbUsb.SelectedIndex]
        # 251: MakeWinPEMedia erases the letter it is given, so a stick without one is never offered for writing
        if (-not $u.Letter) { $m += ('a drive letter for disk ' + $u.Number + ' (give the stick one in Disk Management, then Look again)') }
        # 252: nothing the build reads or writes may sit on the stick it erases
        foreach ($p in @(Get-IbStickProblems $script:S ([string]$u.Letter) -WithAdvice -DiskNumber ([int]$u.Number))) { $m += $p }
    }
    if ($script:S.Contains('ExtraDrivers') -and $script:S.ExtraDrivers -and -not (Test-Path -LiteralPath ([string]$script:S.ExtraDrivers))) { $m += ('the extra drivers folder (not found: ' + $script:S.ExtraDrivers + ')') }
    foreach ($t in $script:Manifest) {
        $lp = Get-IbToolPath $t.Id
        if ($lp -and -not (Test-Path -LiteralPath $lp)) { $m += ('the local build folder of ' + $t.Name + ' (not found: ' + $lp + ')') }
        if ($t.required -and -not ($t.url -and $t.sha256) -and -not (Get-IbToolPath $t.Id)) { $m += ('a local build of ' + $t.Name + ' (Developer, Local builds: Choose folder...)') }
    }
    return $m
}

function Update-IbStateNow {
    $f = $script:F; $s = $script:S
    if ($f.Admin) { Set-IbLine $lnAdmin 'shield' 'Running as administrator.' 'good' }
    else { Set-IbLine $lnAdmin 'shield' 'Not running as administrator. Close this window and start the builder with Start-Builder.cmd.' 'bad' }
    $a = $f.Adk
    if ($a.Found) {
        $v = $(if ($a.Version) { ' ' + $a.Version } else { '' })
        if ($a.Version -eq $IbAdkTested) { Set-IbLine $lnAdk 'kit' ('Windows ADK' + $v + ', the version Ianitor is tested with.') 'good' }
        else { Set-IbLine $lnAdk 'kit' ('Windows ADK' + $v + ': not the tested version (' + $IbAdkTested + '). Try it; if the build fails, install the tested version.') 'warn' }
    } else { Set-IbLine $lnAdk 'kit' 'Windows ADK: not found.' 'bad' }
    if ($a.PeFound) {
        $pv = $(if ($a.PeVersion) { ' ' + $a.PeVersion } else { '' })
        if ($a.PeVersion -and $a.PeVersion -ne $IbAdkTested) { Set-IbLine $lnPe 'pe' ('Windows PE add-on' + $pv + ' (tested version: ' + $IbAdkTested + ').') 'warn' }
        else { Set-IbLine $lnPe 'pe' ('Windows PE add-on' + $pv + '.') 'good' }
    } else { Set-IbLine $lnPe 'pe' 'Windows PE add-on: not found.' 'bad' }
    $btnAdk.Visible = -not ($a.Found -and $a.PeFound); $btnAdkPage.Visible = $btnAdk.Visible
    $lnAdkDo.Visible = $btnAdk.Visible; $lnPkg.Visible = $btnAdk.Visible   # both installed: nothing to explain
    # 913B: the builder always uses pinget, never winget. Every download is named with where it goes (6 Dec 2026).
    $pe = Get-IbPingetEnv $s.WorkDir
    # the sizes first, before the button is pressed (erbo2, 6 Dec 2026: "It is literally INSANE that we do not tell the
    # users the size of the downloads"); measured for ADK 10.1.26100.9457 ($IbAdkPayload, $IbAdkInstalled)
    $adkInst = [int64]0; $adkPay = [int64]0
    foreach ($id in $IbAdkIds) { $adkInst += [int64]$IbAdkInstallers[$id].Size; $adkPay += [int64]$IbAdkPayload[$id] }
    $dlAll = $adkInst + $adkPay + $(if ($f.Pkg.Kind -eq 'pinget') { 0 } else { [int64]$IbPinget.Size })
    $pk = 'Download: about ' + (Format-IbSize $dlAll) + '. '
    if ($f.Pkg.Kind -eq 'pinget') { $pk += 'Pinget ' + $IbPinget.Version + ' is already in the work folder. The button uses it to install ADK ' + $IbAdkTested + '.' }
    else { $pk += 'The button downloads pinget ' + $IbPinget.Version + ' (an install program from Devolutions, MIT licence, ' + (Format-IbSize $IbPinget.Size) + ') into ' + (Get-IbPingetDir $s.WorkDir) + ' and checks its signature. Pinget then installs ADK ' + $IbAdkTested + '.' }
    $pk += ' Pinget keeps its list of packages in ' + $pe.PINGET_APPROOT + '. It downloads the two installers (' + (Format-IbSize $adkInst) + ') into ' + $pe.TEMP + '.'
    # "Do not fill up the os drive" (6 Dec 2026): the kit goes onto the work folder's drive when that is not the Windows
    # drive (/installpath, Select-IbAdkInstallPath); only Microsoft's package cache must stay on the Windows drive
    $kitTo = Get-IbAdkInstallPath $s.WorkDir; $kitsNow = Get-IbKitsRoot
    $kitDir = $(if ($kitTo) { $kitTo } elseif ($kitsNow) { $kitsNow.TrimEnd('\') } else { Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10' })
    $kitWhy = $(if ($kitTo) { ', on the work folder''s drive' } elseif ($kitsNow) { ', the Windows Kits folder this PC has already' } else { '' })
    $pk += ' The installers download only the parts that the build uses: the Deployment Tools (' + (Format-IbSize $IbAdkPayload['Microsoft.WindowsADK']) + ') and Windows PE (' +
        (Format-IbSize $IbAdkPayload['Microsoft.WindowsADK.WinPEAddon']) + '). They keep these parts in ' + (Join-Path $env:ProgramData 'Package Cache') +
        ', so that Windows can repair or remove the ADK. They install the ADK into ' + $kitDir + $kitWhy + ' (' + (Format-IbSize $IbAdkInstalled) + ').'
    $sysL = $env:SystemDrive.TrimEnd('\'); $kitL = ([IO.Path]::GetPathRoot($kitDir)).TrimEnd('\')
    if ($kitL -ieq $sysL) { $pk += ' On drive ' + $sysL + ' that is about ' + (Format-IbSize ($adkPay + $IbAdkInstalled)) + ' in all.' }
    else { $pk += ' On drive ' + $sysL + ' you need space only for these downloaded parts, about ' + (Format-IbSize $adkPay) + '. Microsoft''s installers always keep them there.' }
    $pk += ' Microsoft''s telemetry is off. The logs of the installers go into ' + (Join-Path $s.WorkDir 'logs') + '.'
    if (-not $script:FoldersChosen) { $pk += ' Choose the work folder first (Folders, at the top).' }
    Set-IbLine $lnPkg 'package' $pk 'dim'
    if ($null -eq $f.Free) { Set-IbLine $lnFree 'space' 'Free space: could not be read for the work folder.' 'warn' }
    else {
        $drive = [IO.Path]::GetPathRoot($s.WorkDir)
        $ok = $f.Free -ge $IbMinFree
        Set-IbLine $lnFree 'space' ((Format-IbSize $f.Free) + ' free on ' + $drive + ' (a build needs about ' + (Format-IbSize $IbMinFree) + ', the Windows download included).') $(if ($ok) { 'good' } else { 'bad' })
    }
    # source. Job 4: this PC's own Windows (1844A: the choice whenever it fits; 1845A: greyed out with the reason when not,
    # and the download is then the choice; 1847A, 1848A, 1850A: what it lacks and the Wi-Fi drivers' size, before the build)
    $tp = $(if ($f.Contains('ThisPc') -and $f.ThisPc) { Test-IbThisPc $f.ThisPc } else { @{ Fits = $false; Why = 'Not checked on this PC.'; Name = '' } })
    if (-not $tp.Fits -and $s.Source.Kind -eq 'thispc') { $s.Source.Kind = 'download' }
    $rbPc.Enabled = $tp.Fits
    $rbPc.Text = 'Use this PC' + [char]39 + 's Windows' + $(if ($tp.Fits) { '' } else { ' (does not fit)' })
    if ($tp.Fits) {
        $pcText = $tp.Name + '. No Windows download: the build copies the Wi-Fi parts and the files that Windows PE does not have from ' + $f.ThisPc.WinDir + '.'
        if (-not $s.Options.NoWifi -and [int]$f.ThisPc.WifiPackages -gt 0) { $pcText += ' Windows' + [char]39 + ' own Wi-Fi drivers go onto the stick: ' + $f.ThisPc.WifiPackages + ' packages, ' + (Format-IbSize ([int64]$f.ThisPc.WifiBytes)) + '.' }
        $gaps = @()
        if (@($f.ThisPc.NoMedia).Count) { $gaps += ('this PC has no Media Foundation (' + (@($f.ThisPc.NoMedia) -join ', ') + '), so IanitorPE is built without it') }
        if (@($f.ThisPc.NoMui).Count -and -not $s.Options.NoWifi) { $gaps += ('this Windows has no English (US) Wi-Fi message files (' + (@($f.ThisPc.NoMui) -join ', ') + '), so the build adds Wi-Fi without them') }
        if ($gaps.Count) { $pcText += ' Note: ' + ($gaps -join '; ') + '.' }
        Set-IbLine $lnPcNote $null $pcText $(if ($gaps.Count) { 'warn' } else { 'dim' })
    } else { Set-IbLine $lnPcNote $null $tp.Why 'warn' }
    $rbPc.Checked = ($s.Source.Kind -eq 'thispc'); $rbDl.Checked = ($s.Source.Kind -eq 'download'); $rbOwn.Checked = ($s.Source.Kind -eq 'file')
    $cbLang.Enabled = $rbDl.Checked; $btnLangs.Enabled = $rbDl.Checked; $btnOwn.Enabled = $rbOwn.Checked
    $e = $null; if ($script:Catalog) { $e = Select-IbEsd $script:Catalog $s.Source.Language }
    if ($e) { $dlText = ('Windows 11 ' + $e.Build + ', ' + $e.LanguageName + ', Home/Pro: ' + (Format-IbSize $e.Size) + ', checked against the SHA-1 in Microsoft' + [char]39 + 's list. Kept in the work folder for the next build.') }
    else { $dlText = ('About 4.4 GB, checked against the hash in Microsoft' + [char]39 + 's own list. Kept in the work folder for the next build. Other languages and the exact size: press "Get Microsoft' + [char]39 + 's list" (a 29 KB file).') }
    # 1850A: from an image the Wi-Fi drivers' size is only known once the build has read it (the log names it)
    $wifiImg = $(if ($s.Options.NoWifi) { '' } else { ' Windows' + [char]39 + ' own Wi-Fi drivers from it go onto the stick too. The build shows their size in its log.' })
    if ($rbDl.Checked) { $dlText += $wifiImg }
    Set-IbLine $lnDlNote $null $dlText 'dim'
    if ($s.Source.Path) {
        $fs = Find-IbSourceImage $s.Source.Path
        $okSrc = [bool]($fs.Image -or $fs.Iso)
        Set-IbLine $lnOwnNote $null ($s.Source.Path + $(if ($fs.Note) { ' (' + $fs.Note + ')' } else { '' }) + $(if ($rbOwn.Checked -and $okSrc) { '.' + $wifiImg } else { '' })) $(if ($okSrc) { 'dim' } else { 'bad' })
    } else { Set-IbLine $lnOwnNote $null 'None chosen. Any Windows 11 x64 ISO from Microsoft works.' 'dim' }
    # folders and outputs
    if ($script:FoldersChosen) {
        Set-IbLine $lnWork 'folder' ('Work folder: ' + $s.WorkDir) 'good'
        $wn = 'The downloads (pinget, the ADK installers, Windows, the tools) go into ' + (Join-Path $s.WorkDir 'cache') + '. The logs go into ' + (Join-Path $s.WorkDir 'logs') +
            '. Only the parts of the ADK go into ' + (Join-Path $env:ProgramData 'Package Cache') + ', because Windows keeps them there (section This PC shows the size). The builder uses this folder again next time'
        if (-not $script:SettingsGiven) { $wn += ' (remembered in ' + $script:IbPointer + ')' }
        # "Do not fill up the os drive" (6 Dec 2026): a work folder on the Windows drive while this PC has another one
        $wd = Get-IbDefaultWork; $wl = ([IO.Path]::GetPathRoot([string]$s.WorkDir)).TrimEnd('\')
        if ($wl -ieq $env:SystemDrive.TrimEnd('\') -and $wd.Letter -ine $env:SystemDrive.Substring(0, 1)) {
            Set-IbLine $lnWorkNote $null ($wn + '. This folder is on drive ' + $wl + ', which holds Windows. ' + $wd.Why + ' Press Choose folder... to use ' + $wd.Dir +
                ' instead. A new work folder is empty, so the builder downloads the files again.') 'warn'
        } else { Set-IbLine $lnWorkNote $null ($wn + '.') 'dim' }
    } else {
        Set-IbLine $lnWork 'folder' ('Work folder: not chosen yet. Suggested: ' + $s.WorkDir) 'warn'
        $why = $(if ($s.WorkDir -eq (Get-IbDefaultWork).Dir) { ' ' + (Get-IbDefaultWork).Why } else { '' })
        Set-IbLine $lnWorkNote $null ('Choose a folder for the downloads (pinget, the ADK installers, Windows, the tools), the build and its logs: about 20 GB in all.' + $why + ' ' +
            'The builder does not download or write anything before you press Use this folder or choose another one.') 'warn'
    }
    $btnWorkOk.Visible = -not $script:FoldersChosen
    $btnWorkOpen.Visible = [bool]($script:FoldersChosen -and (Test-Path -LiteralPath $s.WorkDir))
    Set-IbLine $lnOut 'disc' ('Output folder: ' + $s.OutputDir + ' (the ISO, boot.wim and the folder stick; each build replaces them)') ''
    Set-IbLine $lnIso 'disc' ('ISO file: ' + (Join-Path $s.OutputDir $s.Output.IsoName) + ' (always made; boot.wim is kept beside it)') ''
    $cbUsb.Enabled = $cbStick.Checked; $btnUsb.Enabled = $cbStick.Checked
    if (-not $cbUsb.Items.Count) { $cbStick.Text = 'Also make a USB stick (none found: plug one in, then press Look again)' } else { $cbStick.Text = 'Also make a USB stick' }
    $lnStickNote.Visible = $cbStick.Checked
    $script:Filling = $true
    foreach ($k in $script:OptBoxes.Keys) { $script:OptBoxes[$k].Checked = [bool]$s.Options[$k] }
    $script:Filling = $false
    foreach ($ll in $script:LocalLines.Values) {
        $lp = Get-IbToolPath $ll.Tool.Id
        $dl = [bool]($ll.Tool.url -and $ll.Tool.sha256)
        # the row's second line (221A): where this tool comes from
        if ($lp) { $ll.Path.Text = 'your local build: ' + $lp; $ll.Path.ForeColor = $IanitorTheme.Good }
        elseif ($dl) { $ll.Path.Text = 'downloaded from ' + (Get-IbToolOrigin $ll.Tool) + $(if ([int64]$ll.Tool.size -gt 0) { ', ' + (Format-IbSize ([int64]$ll.Tool.size)) } else { '' }); $ll.Path.ForeColor = $IanitorTheme.TextDim }
        elseif ($ll.Tool.required) { $ll.Path.Text = 'no download yet: choose a folder (the build needs it)'; $ll.Path.ForeColor = $IanitorTheme.Warn }
        else { $ll.Path.Text = 'no download yet: left out of the build until you choose a folder'; $ll.Path.ForeColor = $IanitorTheme.Warn }
        # "Use the download" only where a download exists: elsewhere it would quietly drop the tool from the build
        $ll.Clear.Visible = [bool]($lp -and $dl)
        Set-IbLineWidth $ll.Line
    }
    Set-IbLine $lnSettings 'save' ('Settings file: ' + $script:SettingsFile + '  (a build saves a copy in the work folder)') 'dim'
    foreach ($tb in $script:ToolBoxes.Values) {
        $lp = Get-IbToolPath $tb.Tool.Id
        if ($lp) { $tb.Note.Text = ($tb.Tool.licence + ' - your local build: ' + $lp); $tb.Note.ForeColor = $IanitorTheme.Good }
        else { $tb.Note.Text = $tb.BaseNote; $tb.Note.ForeColor = $(if ($tb.Tool.url -and $tb.Tool.sha256) { $IanitorTheme.TextDim } else { $IanitorTheme.Warn }) }
    }
    # 303 / 314: keyboard, time zone, signing
    $script:Filling = $true
    $ki = -1; for ($i = 0; $i -lt $script:Keyboards.Count; $i++) { if ($script:Keyboards[$i].Id -eq [string]$s.Keyboard) { $ki = $i } }
    if ($ki -ge 0 -and $cbKbd.SelectedIndex -ne $ki) { $cbKbd.SelectedIndex = $ki }
    $zi = -1; for ($i = 0; $i -lt $script:Zones.Count; $i++) { if ($script:Zones[$i].Id -eq [string]$s.TimeZone) { $zi = $i } }
    if ($zi -ge 0 -and $cbTz.SelectedIndex -ne $zi) { $cbTz.SelectedIndex = $zi }
    $si = $(if ([string]$s.Output.BootSigning -eq '2023') { 1 } else { 0 })
    if ($cbSign.SelectedIndex -ne $si) { $cbSign.SelectedIndex = $si }
    $script:Filling = $false
    # 308: extra drivers
    $xd = $(if ($s.Contains('ExtraDrivers')) { [string]$s.ExtraDrivers } else { '' })
    if ($xd) { Set-IbLine $lnDrv 'folder' ('Extra drivers (optional): ' + $xd + '  (the build adds them to the PE; the log lists each driver that it could not add)') $(if (Test-Path -LiteralPath $xd) { 'good' } else { 'bad' }) }
    else { Set-IbLine $lnDrv 'folder' 'Extra drivers (optional): none. Choose a folder if IanitorPE does not see the disk or the network of a PC.' '' }
    $btnDrvNone.Visible = [bool]$xd
    # 316: virus signatures
    $plan = @(Get-IbToolPlan $script:Manifest $s)
    $clam = @($plan | Where-Object { $_.Id -eq 'clamav' })[0]
    $sig = Get-IbSignatureState $s.WorkDir
    if (-not ($clam -and $clam.In)) { Set-IbLine $lnSig 'bug' 'Virus signatures: Virus scan (ClamAV) is not in this build.' 'dim'; $btnSig.Enabled = $false }
    else {
        if ($sig.Count) { Set-IbLine $lnSig 'bug' ('Virus signatures from ' + $sig.Date.ToString('d MMM yyyy') + ' (' + (Format-IbSize $sig.Bytes) + ') go onto the stick, so Virus scan works without a network.') 'good' }
        # ClamAV publishes no size and its server refuses to name one beforehand (HEAD: 403, 6 Dec 2026): say so, and the
        # run row shows freshclam's own progress while it downloads
        else { Set-IbLine $lnSig 'bug' ('Virus signatures: none on this PC yet. Without them, Virus scan needs a network on the PC that you repair. The button downloads ClamAV if it is not here yet, then the signatures (about 250 MB the first time), into ' + (Join-Path $s.WorkDir 'cache') + '. The next build puts them on the stick.') 'warn' }
        $btnSig.Enabled = $true
    }
    # 302: what the stick will have
    $ct = Format-IbToolPlan $plan
    if ($s.Options.NoWifi) { $ct += ' Wi-Fi is left out (Developer).' }
    if ($s.Options.DevAgent) { $ct += ' Test agent on COM1 (Developer; only for a virtual machine).' }
    if (-not $sig.Count -and $clam -and $clam.In) { $ct += ' No virus signatures yet.' }
    Set-IbLine $lnContents 'info' $ct ''
    $bd = Get-IbBuildDownload $script:Manifest $s $e
    $parts = @()
    $ab = $(if ($bd.WindowsGuess) { 'about ' } else { '' })
    if ($bd.Windows) { $parts += 'Windows ' + $ab + (Format-IbSize $bd.Windows) + $(if ($bd.WindowsGuess) { ' (the exact size: press "Get Microsoft' + [char]39 + 's list" under Windows source)' } else { '' }) }
    if ($bd.Tools) { $parts += 'the tools ' + (Format-IbSize $bd.Tools) }
    $dt = $(if ($bd.Bytes) { 'Build downloads ' + $ab + (Format-IbSize $bd.Bytes) + ': ' + ($parts -join ', ') + ', into ' + (Join-Path $s.WorkDir 'cache') + '.' } else { 'Build downloads nothing new.' })
    if ($bd.Have) { $dt += ' Already in the work folder and reused: ' + (Format-IbSize $bd.Have) + '.' }
    if ($bd.Unknown.Count) { $dt += ' Size not known: ' + ($bd.Unknown -join ', ') + '.' }
    Set-IbLine $lnDown 'download' $dt ''
    # ready?
    $miss = @(Get-IbMissing)
    $running = [bool]$script:Running
    $btnBuild.Enabled = (-not $miss.Count) -and -not $running
    foreach ($b in @($btnAdk, $btnLook, $btnLangs, $btnOwn, $btnWork, $btnWorkOk, $btnOut, $btnUsb, $btnSig, $btnDrv, $btnDrvNone)) { if ($running) { $b.Enabled = $false } }
    if (-not $running) { $btnLook.Enabled = $true; $btnWork.Enabled = $true; $btnWorkOk.Enabled = $true; $btnOut.Enabled = $true; $btnAdk.Enabled = $true; $btnDrv.Enabled = $true; $btnDrvNone.Enabled = $true }
    # folders first: the buttons that download or write wait for the work folder
    if (-not $script:FoldersChosen) { foreach ($b in @($btnAdk, $btnLangs, $btnSig)) { $b.Enabled = $false } }
    foreach ($c in @($cbKbd, $cbTz, $cbSign)) { $c.Enabled = -not $running }
    if ($running) { $lnReady.Text = 'Building...'; $lnReady.ForeColor = $IanitorTheme.TextDim }
    elseif ($miss.Count) { $lnReady.Text = ('Still needed: ' + ($miss -join ', ') + '.'); $lnReady.ForeColor = $IanitorTheme.Warn }
    else { $lnReady.Text = 'Ready.'; $lnReady.ForeColor = $IanitorTheme.Good }
    Update-IbLayout
}

# ---------------------------------------------------------------- choices --------------------------------------------

function Select-IbOwnSource {
    $d = New-Object System.Windows.Forms.OpenFileDialog
    $d.Title = 'Choose a Windows 11 ISO, install.esd or install.wim'
    $d.Filter = 'Windows images (*.iso;*.esd;*.wim)|*.iso;*.esd;*.wim|All files (*.*)|*.*'
    if ($d.ShowDialog($form) -eq 'OK') { $script:S.Source.Path = $d.FileName; $script:S.Source.Kind = 'file' }
    $d.Dispose(); Update-IbState
}

function Get-IbToolPath([string]$Id) {
    if ($script:S.Contains('ToolPaths') -and $script:S.ToolPaths -and $script:S.ToolPaths.Contains($Id)) { return [string]$script:S.ToolPaths[$Id] }
    return $null
}

function Select-IbToolPath([string]$Id) {
    # a tool with no release to fetch yet (RodaPE before its first release): use a folder the user built themselves
    $d = New-Object System.Windows.Forms.FolderBrowserDialog
    $d.Description = 'Choose the folder with your own build of this tool'
    if ($d.ShowDialog($form) -eq 'OK') {
        if (-not $script:S.Contains('ToolPaths') -or -not $script:S.ToolPaths) { $script:S['ToolPaths'] = [ordered]@{} }
        $script:S.ToolPaths[$Id] = $d.SelectedPath
    }
    $d.Dispose(); Update-IbState
}

function Open-IbSettingsFile {
    $d = New-Object System.Windows.Forms.OpenFileDialog
    $d.Title = 'Load a builder settings file'; $d.Filter = 'Builder settings (*.json)|*.json|All files (*.*)|*.*'
    if ($d.ShowDialog($form) -eq 'OK') {
        try { $script:S = Read-IbSettings $d.FileName $RepoRoot; $script:SettingsFile = $d.FileName; $script:FoldersChosen = $true; Set-IbPcDefaults; Update-IbFacts }
        catch { Set-IbVerdict ('Could not read ' + $d.FileName + ': ' + $_.Exception.Message) 'bad' }
    }
    $d.Dispose()
}

function Save-IbSettingsFile {
    $d = New-Object System.Windows.Forms.SaveFileDialog
    $d.Title = 'Save the builder settings'; $d.Filter = 'Builder settings (*.json)|*.json'; $d.FileName = 'ianitor-build-settings.json'
    if ($d.ShowDialog($form) -eq 'OK') {
        try { Save-IbSettings $script:S $d.FileName; $script:SettingsFile = $d.FileName; Update-IbState }
        catch { Set-IbVerdict ('Could not save ' + $d.FileName + ': ' + $_.Exception.Message) 'bad' }
    }
    $d.Dispose()
}

function Select-IbFolder([string]$Which) {
    $d = New-Object System.Windows.Forms.FolderBrowserDialog
    $d.Description = $(if ($Which -eq 'WorkDir') { 'Work folder: downloads and the build (needs about 20 GB)' } else { 'Output folder: the ISO and boot.wim. Each build deletes the folder stick in it and makes it again.' })
    $d.SelectedPath = $script:S[$Which]
    $ok = ($d.ShowDialog($form) -eq 'OK'); $picked = $d.SelectedPath; $d.Dispose()
    if (-not $ok) { Update-IbState; return }
    if ($Which -eq 'WorkDir') {
        # an output folder that was the default under the old work folder moves with it
        $old = [string]$script:S.WorkDir
        if ($old -and ([string]$script:S.OutputDir) -eq (Join-Path $old 'output')) { $script:S.OutputDir = Join-Path $picked 'output' }
        $script:S.WorkDir = $picked
        $script:F.Free = Get-IbFreeBytes $picked
        Set-IbWorkChosen
        return
    }
    $script:S[$Which] = $picked
    if ($script:FoldersChosen) { try { [void](Save-IbRunSettings) } catch { Set-IbVerdict ('Could not save the settings: ' + $_.Exception.Message) 'bad' } }
    Update-IbState
}

function Set-IbWorkChosen {
    # folders first (6 Dec 2026): the user chose or accepted the work folder. Only now is anything written: the folder,
    # its settings file, and the pointer beside the builder. All three are named in the verdict and on the page.
    $w = [string]$script:S.WorkDir
    try {
        if (-not (Test-Path -LiteralPath $w)) { New-Item -ItemType Directory -Force -Path $w | Out-Null }
        $script:FoldersChosen = $true
        $p = Save-IbRunSettings
        if (-not $script:SettingsGiven) {
            [IO.File]::WriteAllText($script:IbPointer, $w)
            $script:SettingsFile = $p
        }
        if ($script:IcErr) { $script:IcErr.LogDir = Join-Path $w 'logs' }
        $msg = 'Work folder set: ' + $w + '. The settings are saved in ' + $p
        if (-not $script:SettingsGiven) { $msg += '; the builder remembers the folder in ' + $script:IbPointer }
        Set-IbVerdict ($msg + '.') 'good'
    } catch {
        $script:FoldersChosen = $false
        Set-IbVerdict ('Could not use ' + $w + ' as the work folder: ' + $_.Exception.Message + ' Choose another folder.') 'bad'
    }
    Update-IbFacts
}

function Select-IbDriverFolder {
    # 308: a folder of drivers (.inf + .sys + .cat); DISM adds every one it finds below it to the PE
    $d = New-Object System.Windows.Forms.FolderBrowserDialog
    $d.Description = 'Extra drivers: a folder with storage or network drivers (.inf, .sys, .cat; x64). Subfolders are searched too.'
    if ($script:S.Contains('ExtraDrivers') -and $script:S.ExtraDrivers) { $d.SelectedPath = [string]$script:S.ExtraDrivers }
    if ($d.ShowDialog($form) -eq 'OK') { $script:S['ExtraDrivers'] = $d.SelectedPath }
    $d.Dispose(); Update-IbState
}

function Open-IbUrl([string]$Url) { try { Start-Process $Url | Out-Null } catch { Set-IbVerdict ('Could not open ' + $Url + ': ' + $_.Exception.Message) 'bad' } }
function Open-IbFolder([string]$Path) { if ($Path -and (Test-Path -LiteralPath $Path)) { Start-Process -FilePath 'explorer.exe' -ArgumentList @(('"' + $Path + '"')) | Out-Null } }

function Show-IbPrompt([string]$Title, [string[]]$Lines, [string]$OkText) {
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = $Title; $dlg.FormBorderStyle = 'FixedDialog'; $dlg.StartPosition = 'CenterParent'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.BackColor = $IanitorTheme.Slate; $dlg.ForeColor = $IanitorTheme.Text; $dlg.Font = $IanitorTheme.UiFont; Set-IanitorIcon $dlg
    Set-IanitorOffscreen $dlg   # a test never puts this box on the screen (the dialog is not made by New-IanitorForm)
    $y = 14
    foreach ($ln in $Lines) {
        $l = New-IanitorLabel -Text $ln; $l.MaximumSize = New-Object System.Drawing.Size(468, 0)
        $l.Location = New-Object System.Drawing.Point(16, $y); $dlg.Controls.Add($l); $y += $l.GetPreferredSize((New-Object System.Drawing.Size(468, 0))).Height + 8
    }
    $tb = New-Object System.Windows.Forms.TextBox; $tb.BackColor = $IanitorTheme.SlateRise; $tb.ForeColor = $IanitorTheme.Text; $tb.BorderStyle = 'FixedSingle'
    $tb.Location = New-Object System.Drawing.Point(16, ($y + 2)); $tb.Size = New-Object System.Drawing.Size(468, 24); $dlg.Controls.Add($tb); $y += 40
    $ok = New-IanitorButton -Text $OkText -Width 130 -Height 30; $ok.Location = New-Object System.Drawing.Point(354, $y)
    $cancel = New-IanitorButton -Text 'Cancel' -Width 90 -Height 30; $cancel.Location = New-Object System.Drawing.Point(254, $y)
    $ok.DialogResult = 'OK'; $cancel.DialogResult = 'Cancel'
    $dlg.Controls.Add($ok); $dlg.Controls.Add($cancel); $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    $dlg.ClientSize = New-Object System.Drawing.Size(500, ($y + 44))
    $r = $dlg.ShowDialog($form); $text = $tb.Text.Trim(); $dlg.Dispose()
    if ($r -ne 'OK') { return $null }
    return $text
}

function Confirm-IbStick($U) {
    # the stick is named the way the user sees it: its letter, else its disk number
    $want = $(if ($U.Letter) { $U.Letter } else { [string]$U.Number })
    if ($TestConfirm) { return $true }
    $t = Show-IbPrompt 'Erase the USB stick?' @(('This will erase everything on the USB stick ' + $(if ($U.Letter) { $U.Letter + ': ' } else { 'disk ' + $U.Number + ': ' }) + '(' + $U.Name + ', ' + (Format-IbSize $U.Size) + '). You cannot undo this. If you need anything on it, press Cancel and copy it first. To go on, type "' + $want + '".')) 'Erase and build'
    return ($null -ne $t -and $t.TrimEnd(':').ToUpperInvariant() -eq $want.ToUpperInvariant())
}

# ---------------------------------------------------------------- the runner -----------------------------------------

function New-IbBar {
    # our own progress bar (1 Dec 2026, Erlend: "an ugly white flash"): the Windows ProgressBar re-created itself (white)
    # at every switch between marquee and percent, i.e. at every DISM step, and ignored the palette. This one is a panel
    # painted in the Ianitor colours; Tag.Pct = $null runs the moving block, a number fills to that percent.
    $p = New-Object System.Windows.Forms.Panel
    $p.Name = 'bar'; $p.BackColor = $IanitorTheme.SlateDark; $p.Tag = @{ Pct = $null; Phase = 0.0 }
    Set-IbDoubleBuffer $p
    $p.Add_Paint({
        param($snd, $ev)
        $st = $snd.Tag; $w = $snd.ClientSize.Width; $h = $snd.ClientSize.Height
        $br = New-Object System.Drawing.SolidBrush($IanitorTheme.Amber)
        if ($null -ne $st.Pct) { $ev.Graphics.FillRectangle($br, 0, 0, [int]($w * [Math]::Min(100, [Math]::Max(0, $st.Pct)) / 100), $h) }
        else { $seg = [int]($w * 0.2); $x = [int](($w + $seg) * $st.Phase) - $seg; $ev.Graphics.FillRectangle($br, $x, 0, $seg, $h) }
        $br.Dispose()
    })
    return $p
}

function Set-IbBar($Bar, $Pct) {
    # $Pct = $null: the moving block, one step further per call; a number: filled to that percent. Repaints the bar only.
    $st = $Bar.Tag
    if ($null -eq $Pct) { $st.Pct = $null; $st.Phase = ($st.Phase + 0.035) % 1.0; $Bar.Invalidate(); return }
    $v = [Math]::Round([double]$Pct, 1)
    if ($st.Pct -ne $v) { $st.Pct = $v; $Bar.Invalidate() }
}

function New-IbRow([string]$Title) {
    $w = Get-IbWidth
    $row = New-IanitorCard -Width $w -Height 56
    Set-IbDoubleBuffer $row
    $row.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 6)
    $t = New-IanitorLabel -Text $Title -Heading; $t.Name = 'title'; $t.BackColor = $IanitorTheme.SlateRise; $t.Location = New-Object System.Drawing.Point(14, 6); $row.Controls.Add($t)
    $res = New-IanitorLabel -Text 'Waiting' -Dim; $res.Name = 'res'; $res.BackColor = $IanitorTheme.SlateRise; $res.Location = New-Object System.Drawing.Point(14, 28); $row.Controls.Add($res)
    $bar = New-IbBar
    $bar.Location = New-Object System.Drawing.Point(14, 52); $bar.Size = New-Object System.Drawing.Size(($w - 30), 8)
    $bar.Visible = $false; $row.Controls.Add($bar)
    Set-IbRowWidth $row
    return $row
}

function Set-IbRowWidth($Row) {
    $w = Get-IbWidth; $Row.Width = $w
    $res = $Row.Controls['res']; $bar = $Row.Controls['bar']
    $res.MaximumSize = New-Object System.Drawing.Size(($w - 30), 0)
    $y = $res.Top + $res.GetPreferredSize((New-Object System.Drawing.Size(($w - 30), 0))).Height + 4
    $bar.Width = $w - 30; $bar.Top = $y
    if ($bar.Visible) { $y = $bar.Bottom + 4 }
    $Row.Height = [Math]::Max(56, $y + 4)
}

function Set-IbRow($Row, [string]$Text, [string]$Kind, [switch]$Bar) {
    $res = $Row.Controls['res']; $res.Text = $Text; $res.ForeColor = Get-IbKindColor $Kind
    $Row.Controls['bar'].Visible = [bool]$Bar
    Set-IbRowWidth $Row
}

function Set-IbVerdict([string]$Text, [string]$Kind) {
    $lnVerdict.Visible = $true; $lnRunBtns.Visible = $true
    $icon = switch ($Kind) { 'good' { 'ok' } 'bad' { 'bad' } 'warn' { 'warn' } default { 'clock' } }
    Set-IbLine $lnVerdict $icon $Text $Kind
    Update-IbLayout
}

function Write-IbLog([string]$Text) {
    if (-not $script:RunLog) { return }
    try { [IO.File]::AppendAllText($script:RunLog, $Text + "`r`n") } catch { }
}

function New-IbJob([string]$Name, [string]$Title, [string]$Exe, [string[]]$Arguments, [bool]$Safe, [bool]$Protocol, [hashtable]$Env = $null) {
    # -Env: variables set for this job only, each one written into the log and the build's own output (never hidden)
    return @{ Name = $Name; Title = $Title; Exe = $Exe; Args = $Arguments; Safe = $Safe; Protocol = $Protocol; Env = $Env; Row = $null }
}

function Get-IbPsJob([string]$Name, [string]$Title, [string]$Script, [string[]]$More, [bool]$Safe) {
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $Script + '"')) + $More
    return (New-IbJob $Name $Title (Get-IanitorPsExe) $a $Safe $true)
}

function Start-IbJobs([object[]]$Jobs, [string]$What) {
    # 298: an error in a button handler would die unseen (the window runs hidden from a console); show it in the verdict
    try { Start-IbJobsNow $Jobs $What }
    catch {
        $script:Running = $false
        Set-IbVerdict ($What + ' could not start: ' + $_.Exception.Message) 'bad'
        try { Update-IbState } catch { }
    }
}

function Start-IbJobsNow([object[]]$Jobs, [string]$What) {
    if ($script:Running) { return }
    $dir = Join-Path $script:S.WorkDir 'logs'
    try { New-Item -ItemType Directory -Force -Path $dir | Out-Null } catch { }
    $script:RunLog = Join-Path $dir ('ianitor-builder-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt')
    Write-IbLog ('Ianitor builder, ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ', run: ' + $What)
    $script:RunCol.Controls.Clear(); $script:Raw.Clear(); [void]$script:RawBuf.Clear()
    foreach ($j in $Jobs) { $j.Row = New-IbRow $j.Title; $script:RunCol.Controls.Add($j.Row) }
    $script:Jobs = $Jobs; $script:JobIdx = -1; $script:Running = $true; $script:Stopped = $false
    $script:RunStart = Get-Date; $script:RunWhat = $What; $script:Outputs = @(); $script:Warned = $false
    Set-IbVerdict 'Running. You can scroll and read. The Stop button works only while it is safe to stop.' ''
    Update-IbState
    Start-IbNext
    # the run's rows are at the bottom of the page: go there, so a button pressed near the top visibly starts something
    # (erbo2, 6 Dec 2026: "it is greyed out, but can't see anything happening")
    try { $root.PerformLayout(); $root.ScrollControlIntoView($script:RunCol); if ($lnRunBtns.Visible) { $root.ScrollControlIntoView($lnRunBtns) } } catch { }
}

function Start-IbNext {
    $script:JobIdx++
    if ($script:JobIdx -ge $script:Jobs.Count) { Stop-IbRun ''; return }
    $j = $script:Jobs[$script:JobIdx]
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    if ($TestTool) {
        $psi.FileName = Get-IanitorPsExe
        $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $TestTool + '" ' + $j.Name
    } else { $psi.FileName = $j.Exe; $psi.Arguments = ($j.Args -join ' ') }
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    Write-IbLog ''; Write-IbLog ('== ' + $j.Title)
    if ($j.Env) {
        foreach ($k in @($j.Env.Keys | Sort-Object)) {
            $psi.EnvironmentVariables[$k] = [string]$j.Env[$k]
            Write-IbLog ('  set ' + $k + '=' + $j.Env[$k]); $script:Raw.AppendText('  set ' + $k + '=' + $j.Env[$k] + "`r`n")
        }
    }
    Write-IbLog ('> ' + $psi.FileName + ' ' + $psi.Arguments)
    $script:Raw.AppendText('> ' + $psi.FileName + ' ' + $psi.Arguments + "`r`n")
    try { $script:Proc = [System.Diagnostics.Process]::Start($psi) }
    catch {
        $msg = 'Could not start: ' + $_.Exception.Message; Write-IbLog $msg
        Set-IbRow $j.Row $msg 'bad'; Stop-IbRun $msg; return
    }
    $enc = New-Object System.Text.UTF8Encoding($false)
    $script:Readers = @(
        @{ S = $script:Proc.StandardOutput.BaseStream; Buf = (New-Object byte[] 8192); Task = $null; Done = $false; Dec = $enc.GetDecoder() },
        @{ S = $script:Proc.StandardError.BaseStream; Buf = (New-Object byte[] 8192); Task = $null; Done = $false; Dec = $enc.GetDecoder() })
    $script:Line = ''; $script:JobStart = Get-Date
    $script:Stage = $null; $script:Pct = $null; $script:Result = $null; $script:SafeNow = $j.Safe; $script:Tail = New-Object System.Collections.ArrayList
    $script:WatchAt = $null; $script:WatchText = ''
    Set-IbRow $j.Row 'Starting...' 'run' -Bar
    $btnStop.Enabled = $script:SafeNow
    $script:Timer.Start()
}

function Add-IbText([string]$Text) {
    # whole chunks split at line ends (it went one character at a time, which made the window slow during DISM).
    # The parameter is NOT $s: names ignore case, and $s would hide the settings $S from every function it calls.
    $buf = $script:Line + $Text.Replace([string][char]0, '')
    $parts = [regex]::Split($buf, "`r`n|`r|`n")
    for ($i = 0; $i -lt $parts.Count - 1; $i++) { if ($parts[$i]) { Add-IbOutLine $parts[$i].TrimEnd() } }
    $script:Line = $parts[$parts.Count - 1]
}

function Send-IbRaw {
    # the build's own output goes into its box once per tick, not once per line (each AppendText repaints the box)
    if ($script:RawBuf.Length) { $script:Raw.AppendText($script:RawBuf.ToString()); [void]$script:RawBuf.Clear() }
}

function Add-IbOutLine([string]$L) {
    Write-IbLog $L
    $j = $script:Jobs[$script:JobIdx]
    $p = $(if ($j.Protocol) { ConvertFrom-IbLine $L } else { @{ Kind = 'raw'; Text = $L } })
    switch ($p.Kind) {
        'stage'  { $script:Stage = $p; $script:Pct = $null; $script:SafeNow = $p.Safe; $btnStop.Enabled = $p.Safe }
        'pct'    { $script:Pct = $p.Pct }
        'output' { $script:Outputs += $p.Path }
        'result' { $script:Result = $p }
        default  {
            [void]$script:RawBuf.Append($L + "`r`n")
            [void]$script:Tail.Add($L); if ($script:Tail.Count -gt 6) { $script:Tail.RemoveAt(0) }
            if (-not $j.Protocol) { $m = [regex]::Matches($L, '(\d{1,3}(?:[.,]\d+)?)\s*%'); if ($m.Count) { $script:Pct = [double]($m[$m.Count - 1].Groups[1].Value -replace ',', '.') } }
        }
    }
}

function Format-IbSince($Start) {
    $t = (Get-Date) - $Start
    if ($t.TotalMinutes -lt 1) { return ([int]$t.TotalSeconds).ToString() + ' s' }
    return ([int][Math]::Floor($t.TotalMinutes)).ToString() + ' min ' + $t.Seconds + ' s'
}

function Update-IbProgress {
    $j = $script:Jobs[$script:JobIdx]; $bar = $j.Row.Controls['bar']
    # a program that does not speak our protocol (pinget): its newest line, so the row says what it is doing now
    # (erbo2, 6 Dec 2026: "Running - 40 s" alone looked as if nothing was happening)
    $last = $(if (-not $script:Stage -and $script:Tail -and $script:Tail.Count) { [string]$script:Tail[$script:Tail.Count - 1] } else { '' })
    if ($last.Length -gt 110) { $last = $last.Substring(0, 107) + '...' }
    # an ADK installer: once pinget hands over to Microsoft's burn installer it only says "Waiting for burn installer
    # to finish" for minutes, while burn fetches gigabytes into Windows' package cache. Say how much, where to, and
    # which package it installs now, read every 2 s (erbo2, 6 Dec 2026: "it did that with no indicators. Big NO NO
    # in my book" - "keep the user informed")
    if ($j.Watch -and $last -match 'burn installer') {
        if (-not $script:WatchAt -or ((Get-Date) - $script:WatchAt).TotalSeconds -ge 2) {
            $script:WatchAt = Get-Date
            try { $script:WatchText = Format-IbAdkActivity (Get-IbAdkActivity $script:JobStart (Join-Path $script:S.WorkDir 'logs') $j.Watch) } catch { }
        }
        if ($script:WatchText) { $last = $script:WatchText }
    }
    $words = $(if ($script:Stage) { 'Step ' + $script:Stage.N + ' of ' + $script:Stage.Of + ': ' + $script:Stage.Text } elseif ($last) { 'Running: ' + $last } else { 'Running' })
    # a job that runs another program under one step (freshclam): that program's newest line too, which carries its sizes
    if ($script:Stage -and $j.ShowTail -and $script:Tail -and $script:Tail.Count) {
        $tl = [string]$script:Tail[$script:Tail.Count - 1]; if ($tl.Length -gt 110) { $tl = $tl.Substring(0, 107) + '...' }
        $words += ' - ' + $tl
    }
    $pct = ''
    if ($null -ne $script:Pct -and $script:Pct -le 100) { Set-IbBar $bar $script:Pct; $pct = ' - ' + [int]$script:Pct + '%' }
    else { Set-IbBar $bar $null }
    $safe = $(if ($script:SafeNow) { '' } else { ' - you cannot stop this step: wait until it finishes' })
    $text = $words + $pct + ' - ' + (Format-IbSince $script:JobStart) + $safe
    # only when the words changed (about once a second): re-measuring the row every tick re-laid the whole page
    $res = $j.Row.Controls['res']
    if ($res.Text -ne $text) { $res.Text = $text; Set-IbRowWidth $j.Row }
}

function Invoke-IbTick {
    if (-not $script:Proc) { $script:Timer.Stop(); return }
    foreach ($r in $script:Readers) {
        if ($r.Done) { continue }
        try {
            if ($null -eq $r.Task) { $r.Task = $r.S.ReadAsync($r.Buf, 0, $r.Buf.Length) }
            while ($r.Task.IsCompleted) {
                $n = $r.Task.Result
                if ($n -le 0) { $r.Done = $true; break }
                $chars = New-Object char[] ($r.Dec.GetCharCount($r.Buf, 0, $n))
                [void]$r.Dec.GetChars($r.Buf, 0, $n, $chars, 0)
                Add-IbText (New-Object string (, $chars))
                $r.Task = $r.S.ReadAsync($r.Buf, 0, $r.Buf.Length)
            }
        } catch { $r.Done = $true }
    }
    Send-IbRaw
    Update-IbProgress
    $done = @($script:Readers | Where-Object { -not $_.Done }).Count -eq 0
    if ($done -and $script:Proc.HasExited) { $script:Timer.Stop(); Complete-IbJob }
}

function Complete-IbJob {
    $j = $script:Jobs[$script:JobIdx]
    if ($script:Line) { Add-IbOutLine $script:Line; $script:Line = '' }
    Send-IbRaw
    $code = 0; try { $code = $script:Proc.ExitCode } catch { }
    $script:Proc.Dispose(); $script:Proc = $null; $btnStop.Enabled = $false
    Write-IbLog ('exit ' + $code + ' after ' + (Format-IbSince $script:JobStart))
    if ($script:Stopped) {
        Set-IbRow $j.Row 'You stopped this step. Finished downloads stay in the work folder.' 'dim'
        for ($i = $script:JobIdx + 1; $i -lt $script:Jobs.Count; $i++) { Set-IbRow $script:Jobs[$i].Row 'Not run.' 'dim' }
        Stop-IbRun 'Stopped.'; return
    }
    $r = $script:Result
    if ($code -eq 0 -and (-not $r -or $r.Result -ne 'fail')) {
        $kind = $(if ($r -and $r.Result -eq 'warn') { 'warn' } else { 'good' })
        if ($kind -eq 'warn') { $script:Warned = $true }
        $text = $(if ($r -and $r.Text) { $r.Text } else { 'Done.' })
        Set-IbRow $j.Row ($text + '  (' + (Format-IbSince $script:JobStart) + ')') $kind
        Start-IbNext; return
    }
    $why = $(if ($r -and $r.Text) { $r.Text } elseif ($script:Tail.Count) { 'Failed (exit ' + $code + '): ' + $script:Tail[$script:Tail.Count - 1] } else { 'Failed (exit ' + $code + ').' })
    Set-IbRow $j.Row $why 'bad'
    for ($i = $script:JobIdx + 1; $i -lt $script:Jobs.Count; $i++) { Set-IbRow $script:Jobs[$i].Row 'Not run: an earlier step failed.' 'dim' }
    Stop-IbRun $why
}

function Stop-IbProcTree($Proc) {
    # 275: the job's whole process tree (oscdimg, DISM, 7-Zip, robocopy under the engine's PowerShell), not only the top
    if (-not $Proc) { return }
    $id = $null; try { if (-not $Proc.HasExited) { $id = $Proc.Id } } catch { }
    if ($null -eq $id) { return }
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { & (Join-Path $env:SystemRoot 'System32\taskkill.exe') /T /F /PID $id 2>$null | Out-Null } catch { }
    $ErrorActionPreference = $eap
    try { if (-not $Proc.HasExited) { $Proc.Kill() } } catch { }
}

function Stop-IbJob {
    if (-not $script:Proc -or -not $script:SafeNow) { return }
    $script:Stopped = $true
    Stop-IbProcTree $script:Proc
}

function Stop-IbRun([string]$Why) {
    $script:Running = $false; $btnStop.Enabled = $false
    $took = Format-IbSince $script:RunStart
    if ($Why -eq 'Stopped.') { Set-IbVerdict ('Stopped after ' + $took + '. Finished downloads stay in the work folder.') 'warn' }
    elseif ($Why) { Set-IbVerdict ('Failed after ' + $took + ': ' + $Why.TrimEnd('.', ' ') + '. Open the log for the details.') 'bad' }
    else {
        $out = $(if ($script:Outputs.Count) { ' Made: ' + ($script:Outputs -join ', ') } else { '' })
        Set-IbVerdict ('Finished in ' + $took + $(if ($script:Warned) { ', with notes. Read the notes above, or open the log for the details.' } else { '.' }) + $out) $(if ($script:Warned) { 'warn' } else { 'good' })
    }
    Write-IbLog ''; Write-IbLog ('End: ' + $lnVerdict.Controls['text'].Text)
    # 2432: the stick of this run must not stay in the shared settings file (every later save would write it again)
    if ($script:S.Output -and $script:S.Output.Stick) { $script:S.Output.Stick = $null; if ($script:FoldersChosen) { try { [void](Save-IbRunSettings) } catch { } } }
    if ($script:AfterRun) { $a = $script:AfterRun; $script:AfterRun = $null; & $a }
    Update-IbState
}

function Switch-IbRaw {
    $script:Raw.Visible = -not $script:Raw.Visible
    $btnRaw.Text = $(if ($script:Raw.Visible) { "Hide the build's own output" } else { "Show the build's own output" })
    Update-IbLayout
}

function Open-IbLog {
    if ($script:RunLog -and (Test-Path -LiteralPath $script:RunLog)) { Start-Process -FilePath 'notepad.exe' -ArgumentList @(('"' + $script:RunLog + '"')) | Out-Null }
}

# ---------------------------------------------------------------- the runs -------------------------------------------

function Save-IbRunSettings {
    # folders first: nothing is written before the user has chosen the work folder (the buttons wait too; this is the net)
    if (-not $script:FoldersChosen) { throw 'Choose the work folder first (Folders, at the top of the page). Nothing was downloaded or written.' }
    $p = Join-Path $script:S.WorkDir 'ianitor-build-settings.json'
    Save-IbSettings $script:S $p
    $script:RunSettings = $p
    return $p
}

function Start-IbCatalog {
    try {
        $p = Save-IbRunSettings
        $script:AfterRun = { Update-IbFacts }
        Start-IbJobs @((Get-IbPsJob 'catalog' ("Microsoft's list of Windows downloads") $script:IbLib @('-Do', 'Catalog', '-Settings', ('"' + $p + '"')) $true)) ("Getting Microsoft's list")
    } catch { Set-IbVerdict ('Could not start: ' + $_.Exception.Message) 'bad' }
}

function Start-IbSignatures {
    # 316: the stick's own freshclam on this PC; the next build puts the signatures on the stick
    try {
        $p = Save-IbRunSettings
        $script:AfterRun = { Update-IbState }
        $jb = Get-IbPsJob 'signatures' ('Virus signatures (ClamAV freshclam on this PC, into ' + (Join-Path $script:S.WorkDir 'cache\clamav-db') + ')') $script:IbLib @('-Do', 'FetchSignatures', '-Settings', ('"' + $p + '"')) $true
        $jb.ShowTail = $true
        Start-IbJobs @($jb) 'Getting the virus signatures'
    } catch { Set-IbVerdict ('Could not start: ' + $_.Exception.Message) 'bad' }
}

function Start-IbInstallAdk {
    try {
        $p = Save-IbRunSettings
        $jobs = @()
        # always first: it keeps a zip that is here already, checks it, and unpacks it again just before pinget runs
        $jobs += Get-IbPsJob 'pinget' ($(if ($script:F.Pkg.Kind -eq 'none') { 'Download pinget ' } else { 'Check pinget ' }) + $IbPinget.Version) $script:IbLib @('-Do', 'FetchPinget', '-Settings', ('"' + $p + '"')) $true
        $kind = 'pinget'; $exe = Join-Path (Get-IbPingetDir $script:S.WorkDir) 'pinget.exe'
        # pinget downloads the installers into its Temp folder and keeps its index in its app folder: point both at the
        # work folder, so nothing lands in the admin's own Temp or AppData unseen (first run on erbo2, 6 Dec 2026). The
        # page and the log name the folders (the log prints every set K=V).
        $env2 = Get-IbPingetEnv $script:S.WorkDir
        $adkDir = $env2.TEMP
        foreach ($d in @($env2.TEMP, $env2.PINGET_APPROOT, (Join-Path $script:S.WorkDir 'logs'))) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
        $names = @{ 'Microsoft.WindowsADK' = 'Install the Windows ADK'; 'Microsoft.WindowsADK.WinPEAddon' = 'Install the Windows PE add-on' }
        foreach ($id in $IbAdkIds) {
            $jb = New-IbJob ('install-' + $id) ($names[$id] + ' ' + $IbAdkTested + ' (' + $kind + '; the installer goes into ' + $adkDir + ', its packages into ' + (Join-Path $env:ProgramData 'Package Cache') + ')') $exe (Get-IbAdkInstallArgs $kind $id $script:S.WorkDir) $false $false $env2
            $jb.Watch = [System.IO.Path]::GetFileNameWithoutExtension($IbAdkFeatures[$id].Log)
            $jobs += $jb
        }
        $script:AfterRun = { Update-IbFacts }
        Start-IbJobs $jobs 'Installing the ADK'
    } catch { Set-IbVerdict ('Could not start: ' + $_.Exception.Message) 'bad' }
}

function Start-IbBuild {
    # 298: any error here is shown in the verdict, never lost in the hidden window
    try { Start-IbBuildNow }
    catch { Set-IbVerdict ('The build could not start: ' + $_.Exception.Message) 'bad' }
}

function Start-IbBuildNow {
    if (@(Get-IbMissing).Count) { Update-IbState; return }
    $s = $script:S
    $s.Output.Stick = $null
    if ($cbStick.Checked) {
        $u = $script:UsbDisks[$cbUsb.SelectedIndex]
        if (-not (Confirm-IbStick $u)) { Set-IbVerdict 'Not started: the stick was not confirmed. Nothing was changed.' 'warn'; return }
        $s.Output.Stick = [ordered]@{ Number = $u.Number; Serial = $u.Serial; Name = $u.Name; Size = $u.Size; Letter = $u.Letter; Confirmed = (Get-Date -Format 's') }
    }
    if ($s.Source.Kind -eq 'download') {
        $e = $null; if ($script:Catalog) { $e = Select-IbEsd $script:Catalog $s.Source.Language }
        $s.Source.Esd = $e
    }
    $p = Save-IbRunSettings
    $jobs = @()
    if ($s.Source.Kind -eq 'download') { $jobs += Get-IbPsJob 'esd' 'Download Windows from Microsoft' $script:IbLib @('-Do', 'FetchEsd', '-Settings', ('"' + $p + '"')) $true }
    $jobs += Get-IbPsJob 'tools' 'Download the tools' $script:IbLib @('-Do', 'FetchTools', '-Settings', ('"' + $p + '"')) $true
    if (-not $TestTool -and -not (Test-Path -LiteralPath $Engine)) {
        $jobs += New-IbJob 'engine' 'Build the PE and the ISO' 'cmd.exe' @('/c', 'echo', ('The build script was not found: ' + $Engine + '. Keep it in the same folder as the builder.'), '&', 'exit', '1') $true $false
    } else {
        $jobs += Get-IbPsJob 'engine' 'Build the PE and the ISO' $Engine @('-Settings', ('"' + $p + '"')) $false
    }
    Start-IbJobs $jobs 'The build'
}

# ---------------------------------------------------------------- window events --------------------------------------

$script:Timer = New-Object System.Windows.Forms.Timer
$script:Timer.Interval = 250
$script:Timer.Add_Tick({ Invoke-IbTick })

$form.Add_FormClosing({
    param($s, $e)
    if ($script:Running -and $script:Proc) {
        if (-not $script:SafeNow) {
            $e.Cancel = $true
            Set-IbVerdict 'A step that cannot be stopped is running (it changes the PE file or the stick). Wait until it finishes, then close the window.' 'bad'
            return
        }
        Stop-IbProcTree $script:Proc
    }
})
$form.Add_Resize({ Update-IbLayout })

# an error in the window is logged (the work folder's logs, never the stick being written) and shown in the verdict
# line, never in .NET's own box (IanitorCommon.ps1)
# folders first: the work folder's logs only once it is chosen (Set-IbWorkChosen sets it then); before that the
# error catch keeps its own default
$ibErrDir = ''; if ($script:FoldersChosen) { try { $ibErrDir = Join-Path $script:S.WorkDir 'logs' } catch { } }
Register-IanitorErrorCatch -Tool 'builder' -Form $form -RenderPng $RenderPng -LogDir $ibErrDir -OnError { param($t) Set-IbVerdict $t 'bad' }

$form.Add_Shown({
    $script:IbShown = $true
    if (-not $RenderPng) {
        # started hidden and elevated, the window often opened behind others without focus (Erlend 2 Dec):
        # lift it to the top once, then let it behave like any window again
        $form.TopMost = $true; $form.Activate(); $form.BringToFront(); $form.TopMost = $false
        [System.Windows.Forms.Application]::DoEvents()
    }
    Update-IbFacts
    $form.ActiveControl = $btnLook   # not the language list (a focused list paints white)
    [System.Windows.Forms.Application]::DoEvents()
    if ($AutoBuild) {
        if ($TestConfirm -and $cbUsb.Items.Count) { $cbStick.Checked = $true }   # the test also takes the stick path
        Start-IbBuild
        while ($script:Running) {
            [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 50
            # test: -RenderMid draws the window halfway through the engine's third stage, then lets the run finish
            if ($RenderMid -and -not $script:MidDone -and $script:JobIdx -eq ($script:Jobs.Count - 1) -and $script:Stage -and $script:Stage.N -ge 3 -and $script:Pct -ge 40) {
                $script:MidDone = $true; $root.AutoScrollPosition = New-Object System.Drawing.Point(0, 3000); [System.Windows.Forms.Application]::DoEvents()
                $bmp = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
                $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
                $bmp.Save($RenderMid, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
            }
        }
    }
    if ($RenderPng) {
        if ($ScrollTo -gt 0) { $root.AutoScrollPosition = New-Object System.Drawing.Point(0, $ScrollTo); [System.Windows.Forms.Application]::DoEvents() }
        $bmp = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
        $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
        $bmp.Save($RenderPng, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose(); $form.Close()
    }
})

if ($RenderPng) { $form.ShowInTaskbar = $false }
[void]$form.ShowDialog()
if ($RenderPng) { 'wrote ' + $RenderPng }
