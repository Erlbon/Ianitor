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

$head = New-IanitorHeader -Text 'Documentation'
$head.Location = New-Object System.Drawing.Point(22, 16); $root.Controls.Add($head)

$intro = New-IanitorLabel -Text ('Ianitor helps you test, repair and rescue a PC. It runs from the stick, not from the ' +
    'PC''s disk. Everything starts in the IanitorPE menu.') -Dim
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

Add-DocCard 'The IanitorPE menu' ('Open it from the desktop icon or the dock. Pick the tab that fits your problem: ' +
    'Disks (check or change a disk, or get the files off it), Windows (make it start, or install it again) or Hardware ' +
    '(a part of the PC does not work well). Each tile says what its tool is for. Wi-Fi is in the top bar''s network item.')

Add-DocCard 'READ, CHANGE, OPENS' ('The small tag on each tile says what the tool can do. READ: it only looks (it can write ' +
    'its own logs and reports). CHANGE: it can change a disk or Windows, and it asks first. OPENS: it starts another program, ' +
    'or restarts the PC. A tool that does two of these shows the one with the higher risk.')   # 1850B

Add-DocCard 'Do not save to X:' ('X: only lives in memory. When the PC restarts, everything on X: is gone and cannot be ' +
    'brought back. Save your files on the stick or on a network drive.')   # plain, not amber (Erlend, 30 Nov: A)

Add-DocCard 'Testing a PC' ('Is the disk healthy? Open Disk Generalmajor or CrystalDiskInfo. Is the PC too hot or unstable? ' +
    'Open Hardware. Is the RAM bad? Open Memory test (it restarts the PC). Why did Windows crash? Open Minidump reader. ' +
    'Is a USB stick or SD card really as big as it says? Pick it in Disk Generalmajor and press Fake drive check.')   # 1210A

Add-DocCard 'Copying files from a PC' ('To copy files off a PC, use Dossier. If a disk was formatted by mistake (NTFS only), use ' +
    'Salvage (recover formatted disk). If photos or documents are lost from a damaged disk or card, use PhotoRec. If a disk is ' +
    'failing, use the Effigi tile (copy to a new disk) on the Disks tab.')

Add-DocCard 'Making Windows start again' ('Boot repair rebuilds the boot files when Windows does not start. Windows repair ' +
    'checks and fixes system files. Virus scan checks Windows for viruses. Startup doctor shows what starts with Windows ' +
    'and turns it off, with undo. Account unlock blanks or unlocks a local Windows account. Registry Editor and TestDisk ' +
    'are for experienced users.')

Add-DocCard 'Keyboard and time' ('In the IanitorPE menu, open Keyboard and pick your layout. The time zone follows it (not ' +
    'for the US layout). Press Save as the stick''s default and the stick starts with this layout every time.')

Add-DocCard 'Installing Windows' ('Before you install: save this PC''s keys and program list with Licence transfer, set up ' +
    'the partitions with Disk Generalmajor, and wipe the disk with Viper if you want it empty. Then press Install Windows.')

$closeBtn = Add-IanitorPageFoot -Page $page -Form $form -Credit 'How to make an Ianitor stick is explained in the README that comes with the builder, not here.'

# an error in the window is logged and shown in a bar at its foot, never in .NET's own box (IanitorCommon.ps1)
Register-IanitorErrorCatch -Tool 'docs' -Form $form -RenderPng $RenderPng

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
