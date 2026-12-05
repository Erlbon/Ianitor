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
    ianitor-diskman.ps1 -FakeDisks <json> -RenderPng <f> [-Select 0:3] [-RenderConfirm <f> -Click 'Delete...'] [-BackupDir <dir>]
                                     # test disks from a JSON file (no real disk is read or changed), one partition
                                     # selected (disk:partition, 0 = the whole disk), and that button's confirm drawn

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1 + IanitorCommon.ps1 + IanitorDisks.ps1.
#>
[CmdletBinding()]
param(
    [switch]$Probe,
    [string]$Save,
    [string]$RenderPng,
    [switch]$TestStorageProblem,  # test only: draw the "controller needs a driver" banner (307) as if a VMD PC
    [string]$FakeDisks,           # test only: disks from this JSON (Get-DmFakeModel); every change is refused
    [string]$Select,              # test only, with -RenderPng: 'disk:partition' to select first (partition 0 = whole disk)
    [string]$RenderConfirm,       # test only, with -RenderPng: draw the confirm of -Click to this PNG (answered Cancel)
    [string]$Click = 'Delete...',
    [string]$BackupDir            # test only: the partition-table backups folder (539A), as if picked when there is no stick
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\IanitorDisks.ps1"
if ($FakeDisks) { $script:DmFake = [System.IO.Path]::GetFullPath($FakeDisks) }
if ($BackupDir) { $script:DmBackupDir = [System.IO.Path]::GetFullPath($BackupDir) }
if ($TestStorageProblem) { $script:DmStorageFake = @{ Text = 'The disks on this PC are hidden because their controller has no driver.'; Devices = @('Intel RST VMD Controller 9A0B (test)'); Vmd = $true } }

if ($Save) {
    $ok = $false
    try { (Format-DiskReport -Disks (Get-DiskModel)) | Out-File -FilePath $Save -Encoding UTF8; $ok = $true } catch {}
    if ($ok) { "wrote $Save" } else { "FAILED to write $Save" }
    return
}
if ($Probe) { Format-DiskReport -Disks (Get-DiskModel); return }

. "$PSScriptRoot\IanitorTheme.ps1"
. "$PSScriptRoot\IanitorCommon.ps1"
$form = New-IanitorForm -Title 'Ianitor - Disk Generalmajor' -Width 740 -Height 600   # 1207J, rule 318 (Erlend 4 Dec 2026)
$form.Controls.Add((New-DiskPanel -Owner $form))
if ($FakeDisks) { $script:DmIsAdmin = $true; Set-DmStatus 'Test disks from a file: nothing on any disk is read or changed.' }   # changes are refused by Invoke-DiskAction

# an error in the window is logged and shown in the status line, never in .NET's own box (IanitorCommon.ps1)
Register-IanitorErrorCatch -Tool 'diskman' -Form $form -RenderPng $RenderPng -OnError { param($t) Set-DmStatus $t -Bad }

if ($RenderPng) {
    $form.ShowInTaskbar = $false; $form.Opacity = 0
    $form.Add_Shown({
        if ($Select) {
            $sp = $Select.Split(':'); $script:DmSelDisk = [int]$sp[0]; $script:DmSelPart = $null
            if ($sp.Count -gt 1 -and [int]$sp[1] -gt 0) { $script:DmSelPart = [int]$sp[1] }
            Update-DmSelection; [System.Windows.Forms.Application]::DoEvents()
        }
        $wd = $form.ClientSize.Width; $ht = $form.ClientSize.Height
        $bmp = New-Object System.Drawing.Bitmap($wd, $ht)
        $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $wd, $ht)))
        $bmp.Save($RenderPng, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
        if ($RenderConfirm) {
            $script:DmConfirmPng = $RenderConfirm
            $btn = @($script:DmActions.Controls) | Where-Object { $_.Text -eq $Click } | Select-Object -First 1
            if ($btn) { $btn.PerformClick(); ('after ' + $Click + ': ' + $script:DmStatus.Text) | Out-Host } else { "no button '$Click'" | Out-Host }
            # the confirm's lines (and a restore pick's rows) beside the PNG, for the tests to read
            [System.IO.File]::WriteAllLines(($RenderConfirm + '.txt'), [string[]](@($script:DmConfirmLines) + @($script:DmPickLines | ForEach-Object { 'PICK ' + $_ })))
        }
        $form.Close()
    })   # no closure: $Select and the $script: selection must be this script's own
    [void]$form.ShowDialog(); "wrote $RenderPng"; return
}
[void]$form.ShowDialog()
