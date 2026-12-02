<#
  ianitor-diskman.ps1 - standalone launcher for the Ianitor disk manager.

  All logic lives in the library IanitorDisks.ps1 (so the "Disks & hardware" shell and this
  standalone tool share one implementation). This file just opens the panel in its own window,
  or runs the no-UI modes.

  Usage:
    ianitor-diskman.ps1              # the window
    ianitor-diskman.ps1 -Probe       # no UI: print every disk and partition
    ianitor-diskman.ps1 -Save <f>    # no UI: write a disk/partition report (read-only)
    ianitor-diskman.ps1 -RenderPng <f>  # draw the window to a PNG and exit
    ianitor-diskman.ps1 -RenderPng <f> -TestStorageProblem   # the same, with the "needs a driver" banner (test)

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1 + IanitorCommon.ps1 + IanitorDisks.ps1.
#>
[CmdletBinding()]
param(
    [switch]$Probe,
    [string]$Save,
    [string]$RenderPng,
    [switch]$TestStorageProblem   # test only: draw the "controller needs a driver" banner (307) as if a VMD PC
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\IanitorDisks.ps1"
if ($TestStorageProblem) { $script:DmStorageFake = @{ Text = 'This PC''s disk controller needs a driver (Intel VMD / RST). Windows may be there, but this stick cannot see it yet.'; Devices = @('Intel RST VMD Controller 9A0B (test)'); Vmd = $true } }

if ($Save) {
    $ok = $false
    try { (Format-DiskReport -Disks (Get-DiskModel)) | Out-File -FilePath $Save -Encoding UTF8; $ok = $true } catch {}
    if ($ok) { "wrote $Save" } else { "FAILED to write $Save" }
    return
}
if ($Probe) { Format-DiskReport -Disks (Get-DiskModel); return }

. "$PSScriptRoot\IanitorTheme.ps1"
. "$PSScriptRoot\IanitorCommon.ps1"
$form = New-IanitorForm -Title 'Ianitor - Disk manager' -Width 740 -Height 600
$form.Controls.Add((New-DiskPanel -Owner $form))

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
