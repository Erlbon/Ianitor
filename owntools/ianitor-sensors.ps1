<#
  ianitor-sensors.ps1 - the Ianitor "Sensors" tool: sensors and the CPU stress test.

  Its own tile and Programs entry since 225A (1 Dec 2026; it left the Disks window). The logic lives in IanitorSensors.ps1:
  LibreHardwareMonitorLib through the PawnIO driver (installed at run time, 198A) when IanitorLhm.ps1 and the lhm folder
  are there, else the ACPI thermal zones; plus a user-mode CPU stress test. Next round it becomes the "Sensors and stress"
  page of the Hardware tool (201A).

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
# its own tool since 225A (1 Dec 2026); the same size as the Disks window it came from
$form = New-IanitorForm -Title 'Ianitor - Sensors' -Width 760 -Height 640
$form.Controls.Add((New-SensorsPanel -Owner $form))

# an error in the window is logged and shown in a bar at its foot, never in .NET's own box (IanitorCommon.ps1)
Register-IanitorErrorCatch -Tool 'sensors' -Form $form -RenderPng $RenderPng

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
