<#
  ianitor-contact.ps1 - "Contact" - a themed page: who made Ianitor and how to get in touch.

  One of the About pages (Erlend, 30 Nov 2026): About = What is this / Documentation / Changelog / Contact.
  The contact details are Erlend's to set; this page ships neutral until he gives them (no invented details).

  Usage:
    ianitor-contact.ps1                # the window
    ianitor-contact.ps1 -RenderPng <f> # draw the window to a PNG and exit (test)

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1 + IanitorCommon.ps1.
#>
[CmdletBinding()]
param([string]$RenderPng)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\IanitorTheme.ps1"
. "$PSScriptRoot\IanitorCommon.ps1"

$form = New-IanitorForm -Title 'Ianitor - Contact' -Width 720 -Height 540
$form.MinimumSize = New-Object System.Drawing.Size(560, 420)

$page = New-IanitorScrollPage -Form $form; $root = $page.Root   # the whole page scrolls as one (Erlend, 30 Nov)

$head = New-IanitorHeader -Text 'Contact'
$head.Location = New-Object System.Drawing.Point(22, 16); $root.Controls.Add($head)

$intro = New-IanitorLabel -Text 'Ianitor is a personal rescue and repair system.' -Dim
$intro.MaximumSize = New-Object System.Drawing.Size(660, 0); $intro.Location = New-Object System.Drawing.Point(22, 48)
$root.Controls.Add($intro)

$list = New-IanitorCardList -Y 88; $root.Controls.Add($list)

function Add-ContactCard([string]$Title, [string]$Body, $TitleColour) {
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

Add-ContactCard 'About the project' ('Ianitor is built on Microsoft Windows PE with the Cairo desktop, with its own ' +
    'rescue launcher and tools added on top. It is made and maintained by its author for rescuing, repairing and ' +
    'reinstalling Windows machines.')

Add-ContactCard 'Getting in touch' ('Contact details go here.') $IanitorTheme.Amber

$closeBtn = Add-IanitorPageFoot -Page $page -Form $form -Credit 'Ianitor is not affiliated with Microsoft or with the Cairo Shell project; it builds on their work.'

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
