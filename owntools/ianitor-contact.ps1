<#
  ianitor-contact.ps1 - "Contact" - a themed page: who made Ianitor and how to get in touch.

  One of the About pages (Erlend, 30 Nov 2026): About = What is this / Documentation / Changelog / Contact.
  The contact text is Erlend's (Erlbon contact decisions 23B, 25B, 27B, 30A; 3 Dec 2026): email only, because the
  repo is private, plus a QR code (erlbon-contact-qr-128.png, a copy from erlbon-brand\contact; the brand repo is the
  master). Without the PNG the card shows the text only.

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

function Add-ContactCard([string]$Title, [string]$Body, $TitleColour, [string]$Picture) {
    $card = New-IanitorCard -Width 648 -Height 10
    $t = New-IanitorLabel -Text $Title -Heading
    if ($TitleColour) { $t.ForeColor = $TitleColour }
    $t.Location = New-Object System.Drawing.Point(14, 8); $card.Controls.Add($t)
    $textW = 616; $picH = 0
    # 911/27B: the QR code (mailto) at the right of the card, when its PNG ships beside this script
    if ($Picture -and (Test-Path -LiteralPath $Picture)) {
        $pb = New-Object System.Windows.Forms.PictureBox
        $pb.Image = [System.Drawing.Image]::FromFile($Picture); $pb.SizeMode = 'Zoom'
        $pb.Size = New-Object System.Drawing.Size(128, 128); $pb.Location = New-Object System.Drawing.Point(506, 34)
        $card.Controls.Add($pb); $textW = 476; $picH = 128
    }
    $b = New-IanitorLabel -Text $Body -Dim
    $b.MaximumSize = New-Object System.Drawing.Size($textW, 0); $b.Location = New-Object System.Drawing.Point(14, 34)
    $card.Controls.Add($b)
    $card.Height = 34 + [Math]::Max([Math]::Max(24, $b.PreferredHeight), $picH) + 12
    $list.Controls.Add($card)
}

Add-ContactCard 'About the project' ('Ianitor is built on Microsoft Windows PE with the RodaPE desktop, with its own ' +
    'rescue launcher and tools added on top. It is made and maintained by its author for rescuing, repairing and ' +
    'reinstalling Windows machines.')

Add-ContactCard 'Getting in touch' ('Questions, ideas and bug reports: Write to erlbon@proton.me. Say which version ' +
    'you have (the bottom line on the desktop, for example "Ianitor 2026-12-05#01") and what you did.' + "`r`n`r`n" +
    'Security problems: Please do not post them in public. Write to erlbon@proton.me.' + "`r`n`r`n" +
    'Who answers: Erlbon software is made by one person in spare time. Expect an answer in days, not hours.') `
    -Picture (Join-Path $PSScriptRoot 'erlbon-contact-qr-128.png')

$closeBtn = Add-IanitorPageFoot -Page $page -Form $form -Credit 'Ianitor is not affiliated with Microsoft. Its desktop, RodaPE, is a fork of the Cairo desktop; Ianitor builds on their work.'   # 1711A

# an error in the window is logged and shown in a bar at its foot, never in .NET's own box (IanitorCommon.ps1)
Register-IanitorErrorCatch -Tool 'contact' -Form $form -RenderPng $RenderPng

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
