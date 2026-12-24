<#
  ianitor-changelog.ps1 - "Changelog" - a themed page: what has changed in Ianitor, newest first.

  One of the About pages (Erlend, 30 Nov 2026): About = What is this / Documentation / Changelog / Contact.
  First draft of the change notes, drawn from the project record; Erlend curates the wording.

  Usage:
    ianitor-changelog.ps1                # the window
    ianitor-changelog.ps1 -RenderPng <f> # draw the window to a PNG and exit (test)

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1 + IanitorCommon.ps1.
#>
[CmdletBinding()]
param([string]$RenderPng)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\IanitorTheme.ps1"
. "$PSScriptRoot\IanitorCommon.ps1"

$form = New-IanitorForm -Title 'Ianitor - Changelog' -Width 720 -Height 600
$form.MinimumSize = New-Object System.Drawing.Size(560, 460)

$page = New-IanitorScrollPage -Form $form; $root = $page.Root   # the whole page scrolls as one (Erlend, 30 Nov)

$head = New-IanitorHeader -Text 'Changelog'
$head.Location = New-Object System.Drawing.Point(22, 16); $root.Controls.Add($head)

$intro = New-IanitorLabel -Text 'What changed in IanitorPE, newest first, by version. Your version is on the bottom line of the desktop.' -Dim
$intro.MaximumSize = New-Object System.Drawing.Size(660, 0); $intro.Location = New-Object System.Drawing.Point(22, 48)
$root.Controls.Add($intro)

$list = New-IanitorCardList -Y 92; $root.Controls.Add($list)

function Add-LogCard([string]$Date, [string]$Body) {
    $card = New-IanitorCard -Width 648 -Height 10
    $t = New-IanitorLabel -Text $Date -Heading
    $t.ForeColor = $IanitorTheme.Amber
    $t.Location = New-Object System.Drawing.Point(14, 8); $card.Controls.Add($t)
    $b = New-IanitorLabel -Text $Body -Dim
    $b.MaximumSize = New-Object System.Drawing.Size(616, 0); $b.Location = New-Object System.Drawing.Point(14, 34)
    $card.Controls.Add($b)
    $card.Height = 34 + [Math]::Max(24, $b.PreferredHeight) + 12
    $list.Controls.Add($card)
}

# 1710A (Erlend, 5 Dec 2026): one card per release, headed by its version, newest first; everything before the first
# release is folded into one card. The same text goes into the GitHub release notes.
Add-LogCard '2026-12-05#01 (5 December 2026, first tagged version)' ('New: Disk Generalmajor, the hub for every disk ' +
    'tool; TestDisk-I and PhotoRec-I, Ianitor''s own builds of TestDisk and PhotoRec with their own windows. Changed: Effigi ' +
    'also copies to and from image files; new names Viper, Litmus and Salvage; the IanitorPE menu has ' +
    'three tabs (Disks, Windows, Hardware); Boot repair also mends BIOS/MBR PCs and runs Check disk in its window; ' +
    'Wi-Fi joins WPA3 and hidden networks; Virus scan can undo a quarantine after the drive letter changed.')

Add-LogCard 'Before the first release (28 November - 3 December 2026)' ('The first bootable rescue build (28 November), ' +
    'then the IanitorPE menu, the About menu (What is this?, Documentation, Changelog, Contact), and new tools in ' +
    'place of the NirSoft utilities: Effigi (copy to a new disk), Salvage, Litmus, Viper, Virus scan, Startup doctor, ' +
    'PEroxide dejunker, Wi-Fi, Hardware, Logs, Boot repair, Windows repair, Account unlock, Minidump reader and ' +
    'Licence transfer.')

$closeBtn = Add-IanitorPageFoot -Page $page -Form $form -Credit ''

# an error in the window is logged and shown in a bar at its foot, never in .NET's own box (IanitorCommon.ps1)
Register-IanitorErrorCatch -Tool 'changelog' -Form $form -RenderPng $RenderPng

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
