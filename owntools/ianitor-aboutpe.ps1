<#
  ianitor-aboutpe.ps1 - "What is this?" - a themed page that explains Windows PE in plain words.

  Why it exists (Erlend, 30 Nov 2026): plain WinPE keeps Windows' own desktop menus that call shell
  features a rescue PE does not have (Cairo's "Windows Control Panel", "Uninstall a Program"), so they
  do nothing. Rather than leave dead links, point them at THIS panel, which we control and which says
  what the environment is and is not. Also reachable on its own (launcher / Programs menu / desktop).

  Usage:
    ianitor-aboutpe.ps1                # the window
    ianitor-aboutpe.ps1 -RenderPng <f> # draw the window to a PNG and exit (test)

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1 + IanitorCommon.ps1.
#>
[CmdletBinding()]
param([string]$RenderPng)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\IanitorTheme.ps1"
. "$PSScriptRoot\IanitorCommon.ps1"

$form = New-IanitorForm -Title 'Ianitor - What is this?' -Width 720 -Height 600
$form.MinimumSize = New-Object System.Drawing.Size(560, 460)

# Layout (Erlend, 30 Nov: "Why do we have the scrollbar inside the window ... when we have so much unused space"): the
# WHOLE page scrolls as one - banner, heading, intro and cards in a Fill panel with its scrollbar at the window edge -
# and only the footnote + Close sit in a bottom bar. Before, the cards scrolled in a small fixed box mid-window.
$foot = New-Object System.Windows.Forms.Panel
$foot.Dock = 'Bottom'; $foot.Height = 92; $foot.BackColor = $IanitorTheme.Slate
$form.Controls.Add($foot)

$root = New-Object System.Windows.Forms.Panel
$root.Dock = 'Fill'; $root.BackColor = $IanitorTheme.Slate; $root.AutoScroll = $true
$form.Controls.Add($root); $root.BringToFront()

# optional banner (Erlend's DEV train-pusher). Beside this script in dev, or Web\Ianitor in the PE. When present it sits
# across the top and the text starts below it; when absent the panel is text-only. (Erlend, 30 Nov: "a nod and a wink".)
$bannerY = 0
foreach ($bp in @((Join-Path $PSScriptRoot 'ianitor_train_pusher.png'), 'X:\Windows\Web\Ianitor\ianitor_train_pusher.png')) {
    if (Test-Path -LiteralPath $bp) {
        try {
            $img = [System.Drawing.Image]::FromFile($bp)
            # leave room for the page's own scrollbar, so the banner never forces a horizontal one
            $bw = $form.ClientSize.Width - [System.Windows.Forms.SystemInformation]::VerticalScrollBarWidth
            $bh = [int]($img.Height * ($bw / [double]$img.Width))
            if ($bh -gt 200) { $bh = 200 }
            $pic = New-Object System.Windows.Forms.PictureBox
            $pic.Location = New-Object System.Drawing.Point(0, 0); $pic.Size = New-Object System.Drawing.Size($bw, $bh)
            $pic.SizeMode = 'Zoom'; $pic.Image = $img; $pic.Anchor = 'Top,Left'; $pic.BackColor = $IanitorTheme.SlateDark
            $root.Controls.Add($pic); $bannerY = $bh
        } catch { }
        break
    }
}

$head = New-IanitorHeader -Text 'What is this rescue system?'
$head.Location = New-Object System.Drawing.Point(22, ($bannerY + 16)); $root.Controls.Add($head)

$intro = New-IanitorLabel -Text ('This is Windows PE - a small Windows that boots from the Ianitor stick and runs entirely ' +
    'in memory. It is a repair and rescue workbench, not your installed Windows.') -Dim
$intro.MaximumSize = New-Object System.Drawing.Size(660, 0); $intro.Location = New-Object System.Drawing.Point(22, ($bannerY + 48))
$root.Controls.Add($intro)

# the column of sections: grows to fit its cards (no scrollbar of its own); the page panel scrolls instead
$list = New-Object System.Windows.Forms.FlowLayoutPanel
$list.Location = New-Object System.Drawing.Point(18, ($bannerY + 92))
$list.FlowDirection = 'TopDown'; $list.WrapContents = $false
$list.AutoSize = $true; $list.AutoSizeMode = 'GrowAndShrink'; $list.BackColor = $IanitorTheme.Slate
$list.Padding = New-Object System.Windows.Forms.Padding(0, 0, 0, 12)
$root.Controls.Add($list)

function Add-AboutCard([string]$Title, [string]$Body, $TitleColour) {
    $card = New-IanitorCard -Width 648 -Height 10
    $t = New-IanitorLabel -Text $Title -Heading
    if ($TitleColour) { $t.ForeColor = $TitleColour }
    $t.Location = New-Object System.Drawing.Point(14, 8); $card.Controls.Add($t)
    $b = New-IanitorLabel -Text $Body -Dim
    $b.MaximumSize = New-Object System.Drawing.Size(616, 0); $b.Location = New-Object System.Drawing.Point(14, 34)
    $card.Controls.Add($b)
    $card.Height = 34 + [Math]::Max(24, $b.PreferredHeight) + 12
    $list.Controls.Add($card)
}

# Erlend's own text (30 Nov), wording settled on the decision page, questions 47-53 (47A first card, 48A "Ianitor",
# 49A, 50B, 51A, 52A, 53B but keeping "a new OS" because Ianitor will also install Linux).
Add-AboutCard 'What is Ianitor?' ('Let''s be honest. Ianitor is a modern version of the classic Hiren''s BootCD, whose ' +
    'last original release came out in 2012. Ianitor has one firm rule: every tool on it is either open-source or at ' +
    'least free. Ianitor makes full use of what open source allows: it adapts existing projects and builds new GUIs on ' +
    'top of other tools, so everything works together as one.' + "`r`n`r`n" +
    'Windows Preinstallation Environment (WinPE) is the lifeboat of the Windows OS: it gives you a command prompt and ' +
    'just enough Windows to run a few commands, usually for setup or troubleshooting. If WinPE is a tiny open boat with ' +
    'oars, Ianitor is a small ocean-going cruiser, with practical tools for most of the moments when a normal user ' +
    'panics.' + "`r`n`r`n" +
    'Ianitor will help you with a faulty Windows installation - it can read crash reports, fix boot issues and test ' +
    'your hardware for faults. It can also help you to copy data from your existing disks to other places for ' +
    'safekeeping, and help you install a new OS onto your old machine.')

Add-AboutCard 'It runs in memory - save your work' ('The X: drive is a RAM disk. Everything on it is wiped at every ' +
    'restart. Save anything you make, or anything you rescue, to the stick or to a network drive - not to X:.')   # plain, not amber (Erlend, 30 Nov: A)

Add-AboutCard 'What works here' ('The Ianitor tools (disks and hardware, data recovery, crash reports, keys, boot ' +
    'repair), Dossier for files, and any program carried on the stick. These are enough to test a machine, get data off ' +
    'it, and often make it start again.')

Add-AboutCard 'What is not here' ('This is not your installed Windows. There is no Control Panel, no installed ' +
    'programs, no Start menu search and no Windows Update. Your real Windows - if the machine has one - is sitting on ' +
    'the disk, switched off; this little Windows is here to work ON it.')

# 302: the builder's list of what is on this stick and what was left out, and why
$wos = $null
try { $st = Find-IanitorStick; if ($st) { $p = Join-Path $st 'ianitorpe\whats-on-this-stick.txt'; if (Test-Path -LiteralPath $p) { $wos = (Get-Content -LiteralPath $p -ErrorAction Stop | Where-Object { $_ -notmatch '^\s*#' }) -join "`r`n" } } } catch { }
if ($wos) { Add-AboutCard 'What is on this stick' $wos.Trim() }

# Places is gone from the top bar in RodaPE (Erlend, 30 Nov), so only the two Programs-menu entries are named now.
Add-AboutCard 'Why some desktop-menu entries do nothing' ('The desktop keeps two of Windows'' own menu entries - ' +
    '"Windows Control Panel" and "Uninstall a Program" on the Programs menu. They open parts of a full, installed ' +
    'Windows that this memory-only system does not have, so they do nothing. Use the Ianitor menu (the doorway) and ' +
    'the About menu for what this system can actually do.')

$credit = New-IanitorCredit -Text 'Windows PE (Preinstallation Environment) is Microsoft''s own minimal Windows for setup and recovery. Ianitor adds the rescue desktop and tools on top of it.'
$credit.MaximumSize = New-Object System.Drawing.Size(560, 0); $credit.Location = New-Object System.Drawing.Point(22, 10)
$foot.Controls.Add($credit)

$closeBtn = New-IanitorButton -Text 'Close' -Width 110 -Height 30
$closeBtn.Add_Click({ $form.Close() }.GetNewClosure()); $foot.Controls.Add($closeBtn)
# place Close from the bar's real width on every resize (an Anchor=Right set while the bar is still unsized captures a
# wrong margin - the same trap as the Disks action row, VM 30 Nov)
$placeClose = { $closeBtn.Location = New-Object System.Drawing.Point(($foot.ClientSize.Width - 136), ($foot.ClientSize.Height - 42)) }.GetNewClosure()
& $placeClose; $foot.Add_Resize($placeClose)

# the mouse wheel goes to the focused control (the Close button), not to the page: pass it on so the page scrolls
$wheel = { param($s, $e)
    $y = -$root.AutoScrollPosition.Y - $e.Delta
    $root.AutoScrollPosition = New-Object System.Drawing.Point(0, [Math]::Max(0, $y)) }.GetNewClosure()
$closeBtn.Add_MouseWheel($wheel); $form.Add_MouseWheel($wheel)

if ($RenderPng) {
    $form.ShowInTaskbar = $false; $form.Opacity = 0
    $form.Add_Shown({
        $wd = $form.Width; $ht = $form.Height   # whole window: DrawToBitmap includes the title bar and borders
        $bmp = New-Object System.Drawing.Bitmap($wd, $ht)
        $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $wd, $ht)))
        $bmp.Save($RenderPng, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose(); $form.Close()
    }.GetNewClosure())
    [void]$form.ShowDialog(); "wrote $RenderPng"; return
}

[void]$form.ShowDialog()
