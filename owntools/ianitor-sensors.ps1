<#
  ianitor-sensors.ps1 - standalone launcher for the Ianitor sensors & CPU-stress panel.

  Logic lives in the library IanitorSensors.ps1 (shared with the "Disks & hardware" shell).
  Live ACPI temperatures (driver-free) + a user-mode CPU stress test. Detailed per-core temps,
  voltages and fan speeds are the driver-gated follow-up (Step 0).

  Usage:
    ianitor-sensors.ps1              # the window
    ianitor-sensors.ps1 -Probe       # no UI: print the temperatures
    ianitor-sensors.ps1 -Save <f>    # no UI: write a sensor report
    ianitor-sensors.ps1 -RenderPng <f>  # draw the window to a PNG and exit

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1 + IanitorCommon.ps1 + IanitorSensors.ps1.
#>
[CmdletBinding()]
param(
    [switch]$Probe,
    [string]$Save,
    [string]$RenderPng
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\IanitorSensors.ps1"

if ($Save) {
    $ok = $false
    try { (Format-SensorReport -Temps (Get-SensorTemps)) | Out-File -FilePath $Save -Encoding UTF8; $ok = $true } catch {}
    if ($ok) { "wrote $Save" } else { "FAILED to write $Save" }
    return
}
if ($Probe) { Format-SensorReport -Temps (Get-SensorTemps); return }

. "$PSScriptRoot\IanitorTheme.ps1"
. "$PSScriptRoot\IanitorCommon.ps1"
$form = New-IanitorForm -Title 'Ianitor - Sensors & stress' -Width 740 -Height 520
$form.Controls.Add((New-SensorsPanel -Owner $form))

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
