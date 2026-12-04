<#
  ianitor-health.ps1 - standalone launcher for the Ianitor drive-health (SMART) panel.

  All logic lives in the library IanitorHealth.ps1 (shared with the "Disks & hardware" shell).
  This file just opens the panel in its own window, or runs the no-UI modes. Live board/CPU
  sensors and the stress test are the Sensors tool (ianitor-sensors.ps1).

  Usage:
    ianitor-health.ps1              # the window
    ianitor-health.ps1 -Probe       # no UI: print per-disk SMART health
    ianitor-health.ps1 -Save <f>    # no UI: write a drive-health report
    ianitor-health.ps1 -RenderPng <f>  # draw the window to a PNG and exit

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1 + IanitorCommon.ps1 + IanitorHealth.ps1.
#>
[CmdletBinding()]
param(
    [switch]$Probe,
    [string]$Save,
    [string]$RenderPng
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\IanitorHealth.ps1"

if ($Save) {
    $ok = $false
    try { (Format-HealthReport -Model (Get-HealthModel)) | Out-File -FilePath $Save -Encoding UTF8; $ok = $true } catch {}
    if ($ok) { "wrote $Save" } else { "FAILED to write $Save" }
    return
}
if ($Probe) { Format-HealthReport -Model (Get-HealthModel); return }

. "$PSScriptRoot\IanitorTheme.ps1"
. "$PSScriptRoot\IanitorCommon.ps1"
$form = New-IanitorForm -Title 'Ianitor - Disk health' -Width 740 -Height 600
$form.Controls.Add((New-HealthPanel -Owner $form))

# an error in the window is logged and shown in a bar at its foot, never in .NET's own box (IanitorCommon.ps1)
Register-IanitorErrorCatch -Tool 'health' -Form $form -RenderPng $RenderPng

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
