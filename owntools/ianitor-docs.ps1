<#
  ianitor-docs.ps1 - "Documentation" - a themed page: what Ianitor is and how to use it.

  One of the About pages (Erlend, 30 Nov 2026): About = What is this / Documentation / Changelog / Contact.
  Plain in-PE help for the person at the machine; not the developer build guide.

  Usage:
    ianitor-docs.ps1                # the window
    ianitor-docs.ps1 -RenderPng <f> # draw the window to a PNG and exit (test)

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1 + IanitorCommon.ps1.
#>
[CmdletBinding()]
param([string]$RenderPng)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\IanitorTheme.ps1"
. "$PSScriptRoot\IanitorCommon.ps1"

$form = New-IanitorForm -Title 'Ianitor - Documentation' -Width 720 -Height 600
$form.MinimumSize = New-Object System.Drawing.Size(560, 460)

$page = New-IanitorScrollPage -Form $form; $root = $page.Root   # the whole page scrolls as one (Erlend, 30 Nov)

$head = New-IanitorHeader -Text 'How to use Ianitor'
$head.Location = New-Object System.Drawing.Point(22, 16); $root.Controls.Add($head)

$intro = New-IanitorLabel -Text ('Ianitor is a rescue and repair workbench that boots from the stick and runs in memory. ' +
    'Everything starts from the doorway - the IanitorPE menu.') -Dim
$intro.MaximumSize = New-Object System.Drawing.Size(660, 0); $intro.Location = New-Object System.Drawing.Point(22, 48)
$root.Controls.Add($intro)

$list = New-IanitorCardList -Y 92; $root.Controls.Add($list)

function Add-DocCard([string]$Title, [string]$Body, $TitleColour) {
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

Add-DocCard 'The doorway (IanitorPE menu)' ('Open it from the desktop icon or the dock. It has three tabs: Rescue (test, ' +
    'recover and repair a machine), Temp Work (files and remote access while you work) and Install (set Windows up again). ' +
    'Each tile says in plain words what the tool is for; a key hint sits at the foot.')

Add-DocCard 'Save your work - X: is wiped on restart' ('The X: drive is a RAM disk. Everything on it disappears at every ' +
    'restart. Save anything you make or rescue to the stick or to a network drive, never to X:.')   # plain, not amber (Erlend, 30 Nov: A)

Add-DocCard 'Testing a machine' ('Disks reads the disks and their SMART health; Sensors shows temperatures, fans and ' +
    'voltages and runs a CPU stress test. CrystalDiskInfo ' +
    'gives a second SMART view. Memory test restarts the PC into the Windows memory check. Minidump Reader reads crash ' +
    'dumps from every drive''s \Windows\Minidump.')

Add-DocCard 'Getting data off' ('Dossier browses files and edits text. DMDE, PhotoRec and TestDisk recover files and ' +
    'partitions from damaged or wiped disks. Rescue Record reads product keys and writes a rescue record to the stick.')

Add-DocCard 'Making it start again' ('Boot repair finds installed Windows copies and rebuilds their boot files. Partition ' +
    'Expert is a graphical partition manager. Registry Editor and TestDisk are there for deeper work.')

Add-DocCard 'Keyboard and time' ('Pick a keyboard layout from the launcher; the clock and time zone follow the layout you ' +
    'choose. You can save a layout as the stick''s default so it is set at every boot.')

Add-DocCard 'Installing Windows' ('The Install tab starts Windows Setup. Rescue Record and Partition Expert are there too, ' +
    'to note keys and lay out the disk before you install.')

$closeBtn = Add-IanitorPageFoot -Page $page -Form $form -Credit 'This page lives inside Ianitor and explains the running system. For how Ianitor itself is built, see the developer notes shipped with the project.'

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
