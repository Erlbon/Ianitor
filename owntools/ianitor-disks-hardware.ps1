<#
  ianitor-disks-hardware.ps1 - the Ianitor "Disks & hardware" surface.

  One themed window with three tabs (decision B, 29 Nov: pair the disk + hardware tools rather than
  ship standalones):
    - Disks:   the Storage-API disk manager (New-DiskPanel from IanitorDisks.ps1).
    - Health:  drive health / SMART (New-HealthPanel from IanitorHealth.ps1).
    - Sensors: live ACPI temperatures (driver-free) + a CPU stress test (New-SensorsPanel from
               IanitorSensors.ps1). Detailed per-core temps / voltages / fan speeds join this tab
               once Step 0 proves a ring-0 sensor driver loads under Secure Boot.

  The tab strip is drawn from the shared palette (no OS TabControl chrome to fight). Each tool also
  still runs standalone (IanitorDisks.ps1 / IanitorHealth.ps1 directly); this shell just hosts both.

  Usage:
    ianitor-disks-hardware.ps1             # the window
    ianitor-disks-hardware.ps1 -Probe      # no UI: both reports to the console
    ianitor-disks-hardware.ps1 -Save <f>   # no UI: both reports to a file
    ianitor-disks-hardware.ps1 -RenderPng <f>  # draw the window to a PNG and exit

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1 + IanitorCommon.ps1 +
  IanitorDisks.ps1 + IanitorHealth.ps1.
#>
[CmdletBinding()]
param(
    [switch]$Probe,
    [string]$Save,
    [string]$RenderPng,
    [ValidateSet('Disks','Health','Sensors')]
    [string]$Tab = 'Disks'
)

$ErrorActionPreference = 'Stop'

. "$PSScriptRoot\IanitorTheme.ps1"
. "$PSScriptRoot\IanitorCommon.ps1"
. "$PSScriptRoot\IanitorDisks.ps1"
. "$PSScriptRoot\IanitorHealth.ps1"
. "$PSScriptRoot\IanitorSensors.ps1"

# ---- no-UI modes (all reports) ----
if ($Probe) {
    Format-DiskReport -Disks (Get-DiskModel)
    ''
    Format-HealthReport -Model (Get-HealthModel)
    ''
    Format-SensorReport -Temps (Get-SensorTemps)
    return
}
if ($Save) {
    $ok = $false
    try {
        ((Format-DiskReport -Disks (Get-DiskModel)) + "`r`n" + (Format-HealthReport -Model (Get-HealthModel)) + "`r`n" + (Format-SensorReport -Temps (Get-SensorTemps))) | Out-File -FilePath $Save -Encoding UTF8
        $ok = $true
    } catch {}
    if ($ok) { "wrote $Save" } else { "FAILED to write $Save" }
    return
}

# ---- window ----
$form = New-IanitorForm -Title 'Ianitor - Disks & hardware' -Width 760 -Height 640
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

$diskPanel = New-DiskPanel -Owner $form
$healthPanel = New-HealthPanel -Owner $form
$sensorPanel = New-SensorsPanel -Owner $form
$content.Controls.Add($diskPanel)
$content.Controls.Add($healthPanel)
$content.Controls.Add($sensorPanel)

$script:TabButtons = @{}
$script:TabPanels = @{ 'Disks' = $diskPanel; 'Health' = $healthPanel; 'Sensors' = $sensorPanel }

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
    param([string]$Name, [int]$X)
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Name; $b.Size = New-Object System.Drawing.Size(130, 32)
    $b.Location = New-Object System.Drawing.Point($X, 6)
    $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderSize = 0
    $b.FlatAppearance.MouseOverBackColor = $IanitorTheme.SlateSel
    $b.Font = $IanitorTheme.UiFont
    $b.Add_Click({ Set-ActiveTab $Name }.GetNewClosure())
    $script:TabButtons[$Name] = $b
    return $b
}

$strip.Controls.Add((New-TabButton -Name 'Disks' -X 12))
$strip.Controls.Add((New-TabButton -Name 'Health' -X 148))
$strip.Controls.Add((New-TabButton -Name 'Sensors' -X 284))
Set-ActiveTab $Tab

if ($RenderPng) {
    $form.ShowInTaskbar = $false; $form.Opacity = 0
    $form.Add_Shown({
        $wd = $form.ClientSize.Width; $ht = $form.ClientSize.Height
        $bmp = New-Object System.Drawing.Bitmap($wd, $ht)
        $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $wd, $ht)))
        $bmp.Save($RenderPng, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose(); $form.Close()
    }.GetNewClosure())
    [void]$form.ShowDialog(); "wrote $RenderPng"; return
}

[void]$form.ShowDialog()
