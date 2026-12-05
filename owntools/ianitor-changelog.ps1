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

$intro = New-IanitorLabel -Text 'What changed in IanitorPE, newest first. Dates show the day the work was done.' -Dim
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

Add-LogCard '3 December 2026' ('New: Salvage (recover formatted disk), Litmus (fake drive check), Viper, Virus scan, Startup doctor, ' +
    'PEroxide dejunker, Wi-Fi, Hardware, Logs. Changed: the IanitorPE menu has five tabs by problem.')

Add-LogCard '30 November 2026' ('New: the About menu (What is this?, Documentation, Changelog, Contact). Changed: the ' +
    'time zone is Central European.')

Add-LogCard '29 November 2026' ('New: tabs in the IanitorPE menu. Changed: the Programs menu is grouped; our own tools ' +
    'replace the NirSoft utilities.')

Add-LogCard '28 November 2026' 'First bootable rescue build.'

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
