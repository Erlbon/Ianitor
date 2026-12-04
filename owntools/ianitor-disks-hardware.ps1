<#
  ianitor-disks-hardware.ps1 - the Ianitor "Disk General" window (1207J; the file keeps its old name).

  One themed window with two tabs (decision B, 29 Nov: pair the disk tools; 225A, 1 Dec 2026: Sensors left this
  window - it is about the machine, not the drives - and is its own tool, ianitor-sensors.ps1):
    - Disks:   the Storage-API disk manager (New-DiskPanel from IanitorDisks.ps1), the disk suite's hub (1424B).
    - Health:  drive health / SMART (New-HealthPanel from IanitorHealth.ps1).

  The tab strip is drawn from the shared palette (no OS TabControl chrome to fight). Each tool also
  still runs standalone (IanitorDisks.ps1 / IanitorHealth.ps1 directly); this shell just hosts both.

  Usage:
    ianitor-disks-hardware.ps1             # the window
    ianitor-disks-hardware.ps1 -Disk N     # 1425A: disk N chosen, the other disks folded away ("Change disk...");
                                           # Effigi's "Back to Disk General" and the other disk tools open it so
    ianitor-disks-hardware.ps1 -Probe      # no UI: both reports to the console
    ianitor-disks-hardware.ps1 -Save <f>   # no UI: both reports to a file
    ianitor-disks-hardware.ps1 -RenderPng <f>  # draw the window to a PNG and exit
    ianitor-disks-hardware.ps1 -FakeDisks <json> -RenderPng <f> [-Disk N] [-Select 2:0] [-RenderChange <json2>]
                                           # TEST ONLY: test disks from a JSON file (ianitor-diskman.ps1's format; no
                                           # real disk is read or changed), a selection (disk:partition, 0 = whole
                                           # disk), and -RenderChange: the disks then read again from json2 as if a
                                           # disk came or went (1428A), drawn after; the status line is printed

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1 + IanitorCommon.ps1 +
  IanitorDisks.ps1 + IanitorHealth.ps1 + IanitorDiskShared.ps1 + IanitorDiskCard.ps1.
#>
[CmdletBinding()]
param(
    [switch]$Probe,
    [string]$Save,
    [string]$RenderPng,
    [ValidateSet('Disks','Health')]
    [string]$Tab = 'Disks',
    [int]$Disk = -1,              # 1425A: open with this disk chosen (Start-IanitorDiskTool -Tool disk-general -Disk N)
    [string]$FakeDisks,           # test only: disks from this JSON (Get-DmFakeModel); every change is refused
    [string]$Select,              # test only, with -RenderPng: 'disk:partition' to select first (partition 0 = whole disk)
    [string]$RenderChange         # test only, with -RenderPng -FakeDisks: read the disks again from this JSON, draw after
)

$ErrorActionPreference = 'Stop'

. "$PSScriptRoot\IanitorTheme.ps1"
. "$PSScriptRoot\IanitorCommon.ps1"
. "$PSScriptRoot\IanitorDisks.ps1"
. "$PSScriptRoot\IanitorHealth.ps1"
if ($FakeDisks) { $script:DmFake = [System.IO.Path]::GetFullPath($FakeDisks) }

# ---- no-UI modes (both reports) ----
if ($Probe) {
    Format-DiskReport -Disks (Get-DiskModel)
    ''
    Format-HealthReport -Model (Get-HealthModel)
    return
}
if ($Save) {
    $ok = $false
    try {
        ((Format-DiskReport -Disks (Get-DiskModel)) + "`r`n" + (Format-HealthReport -Model (Get-HealthModel))) | Out-File -FilePath $Save -Encoding UTF8
        $ok = $true
    } catch {}
    if ($ok) { "wrote $Save" } else { "FAILED to write $Save" }
    return
}

# ---- window ----
$form = New-IanitorForm -Title 'Ianitor - Disk General' -Width 760 -Height 640   # 1207J (4 Dec 2026), rule 318
$form.MinimumSize = New-Object System.Drawing.Size(640, 480)

# tab strip
$strip = New-Object System.Windows.Forms.Panel
$strip.Dock = 'Top'; $strip.Height = 44; $strip.BackColor = $IanitorTheme.SlateDark
$form.Controls.Add($strip)

# content host (fills the rest; added before the strip so docking stacks correctly)
$content = New-Object System.Windows.Forms.Panel
$content.Dock = 'Fill'; $content.BackColor = $IanitorTheme.Slate
$form.Controls.Add($content)
$content.BringToFront()

$diskPanel = New-DiskPanel -Owner $form -Disk $Disk
if ($FakeDisks) { $script:DmIsAdmin = $true; Set-DmStatus 'Test disks from a file: nothing on any disk is read or changed.' }   # changes are refused by Invoke-DiskAction
$healthPanel = New-HealthPanel -Owner $form
$content.Controls.Add($diskPanel)
$content.Controls.Add($healthPanel)

$script:TabButtons = @{}
$script:TabPanels = @{ 'Disks' = $diskPanel; 'Health' = $healthPanel }

function Set-ActiveTab {
    param([string]$Name)
    foreach ($k in $script:TabPanels.Keys) { $script:TabPanels[$k].Visible = ($k -eq $Name) }
    $script:TabPanels[$Name].BringToFront()
    foreach ($k in $script:TabButtons.Keys) {
        $b = $script:TabButtons[$k]
        if ($k -eq $Name) {
            $b.BackColor = $IanitorTheme.SlateSel; $b.ForeColor = $IanitorTheme.Amber
            $b.Font = $IanitorTheme.UiFontBold
        } else {
            $b.BackColor = $IanitorTheme.SlateRise; $b.ForeColor = $IanitorTheme.Text
            $b.Font = $IanitorTheme.UiFont
        }
    }
}

function New-TabButton {
    param([string]$Name, [int]$X, [string]$Text = '')
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $(if ($Text) { $Text } else { $Name });$b.Size = New-Object System.Drawing.Size(130, 32)
    $b.Location = New-Object System.Drawing.Point($X, 6)
    $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderSize = 0
    $b.FlatAppearance.MouseOverBackColor = $IanitorTheme.SlateSel
    $b.Font = $IanitorTheme.UiFont
    Set-IanitorRounded $b   # 227A: every button rounded
    $b.Add_Click({ Set-ActiveTab $Name }.GetNewClosure())
    $script:TabButtons[$Name] = $b
    return $b
}

$strip.Controls.Add((New-TabButton -Name 'Disks' -X 12))
$strip.Controls.Add((New-TabButton -Name 'Health' -X 148 -Text 'Disk health'))
Set-ActiveTab $Tab

function Save-DgPng([string]$Path) {
    $wd = $form.ClientSize.Width; $ht = $form.ClientSize.Height
    $bmp = New-Object System.Drawing.Bitmap($wd, $ht)
    $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $wd, $ht)))
    $bmp.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
}

if ($RenderPng) {
    $form.ShowInTaskbar = $false; $form.Opacity = 0
    $form.Add_Shown({
        [System.Windows.Forms.Application]::DoEvents()
        if ($Select) {
            $sp = $Select.Split(':'); $script:DmSelDisk = [int]$sp[0]; $script:DmSelPart = $null
            if ($sp.Count -gt 1 -and [int]$sp[1] -gt 0) { $script:DmSelPart = [int]$sp[1] }
            Update-DmSelection; [System.Windows.Forms.Application]::DoEvents()
        }
        Save-DgPng $RenderPng
        ('status: ' + $script:DmStatus.Text) | Out-Host
        ('buttons: ' + (@($script:DmActions.Controls | ForEach-Object { $_.Text + $(if ($_.Enabled) { '' } else { ' (greyed)' }) }) -join ' | ')) | Out-Host
        ('detail: ' + ($script:DmDetail.Text -replace "`r`n", ' / ')) | Out-Host
        ('cards: ' + (@($script:DmCards.Keys | Sort-Object) -join ',')) | Out-Host
        if ($RenderChange -and $FakeDisks) {
            # 1428A: as if a disk came or went: the same re-read the watch timer does, from the second file
            $script:DmFake = [System.IO.Path]::GetFullPath($RenderChange)
            Update-DmModel -Announce; [System.Windows.Forms.Application]::DoEvents()
            Save-DgPng ($RenderPng -replace '\.png$', '-after.png')
            ('after status: ' + $script:DmStatus.Text) | Out-Host
            ('after chosen: ' + $script:DmSelDisk) | Out-Host
            ('after cards: ' + (@($script:DmCards.Keys | Sort-Object) -join ',')) | Out-Host
        }
        $form.Close()
    })   # no closure: $Select and the $script: selection must be this script's own
    [void]$form.ShowDialog(); "wrote $RenderPng"; return
}

[void]$form.ShowDialog()
