<#
  ianitor-pwsh7.ps1 - "PowerShell 7": opens a PowerShell 7 console from the IanitorPE stick. Part of Ianitor.
  Licence: MIT (see LICENSE).

  PowerShell 7 on the stick beside Windows PowerShell 5.1 (the PowerShell 7 side track, step 3; Erlend 7 Dec 2026:
  2390B on the stick, 2391A all of it, 2392A an unticked row in the builder, 2393A a console only). PowerShell 7 itself
  is a stick part (tools-manifest.json, id pwsh7): <stick>\ianitorpe\pwsh7\pwsh.exe. 5.1 stays the shell of the panel
  and of every Ianitor tool.

  The stick is found by the shared rule (Find-IanitorStick: \ianitorpe\stick.id or \w11ppi\stick.id); a drive with
  \ianitorpe\pwsh7\pwsh.exe and no stick.id is accepted too. The console starts with a module path of its own (so the
  Storage module in System32 is found the way PowerShell 7 finds it), with Microsoft's telemetry and its update check
  off (a rescue stick sends nothing on its own). Without PowerShell 7 a window says where it should be.

  Usage:
    ianitor-pwsh7.ps1                 # open the console (or the "not here" window)
    ianitor-pwsh7.ps1 -Find           # test: print the pwsh.exe it would start (nothing if none) and exit, no window
    ianitor-pwsh7.ps1 -Root <dir>     # test: look only in <dir>\ianitorpe\pwsh7, not on the drives
    ianitor-pwsh7.ps1 -RenderPng <f>  # test: draw the "not here" window to a PNG and exit

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1 + IanitorCommon.ps1. ASCII only.
#>
[CmdletBinding()]
param([switch]$Find, [string]$Root = '', [string]$RenderPng)

$ErrorActionPreference = 'Stop'
$PwshRel = 'ianitorpe\pwsh7\pwsh.exe'

function Find-Pwsh7Exe {
    # -> the full path of the stick's pwsh.exe, or $null
    if ($Root) {
        $p = Join-Path $Root $PwshRel
        if ([System.IO.File]::Exists($p)) { return $p } else { return $null }
    }
    try {
        $s = Find-IanitorStick -Fresh
        if ($s) { $p = $s + '\' + $PwshRel; if ([System.IO.File]::Exists($p)) { return $p } }
    } catch { }
    # a stick without stick.id: any ready local drive with the folder (never X:, never a network drive; C: last)
    $drives = @()
    try { $drives = @([System.IO.DriveInfo]::GetDrives()) } catch { }
    $order = @($drives | Where-Object { $_.Name -notlike 'C*' }) + @($drives | Where-Object { $_.Name -like 'C*' })
    foreach ($d in $order) {
        try {
            if ($d.Name.Substring(0, 1).ToUpper() -eq 'X') { continue }
            if ($d.DriveType -eq [System.IO.DriveType]::Network -or $d.DriveType -eq [System.IO.DriveType]::NoRootDirectory) { continue }
            if (-not $d.IsReady) { continue }
            $p = $d.Name + $PwshRel
            if ([System.IO.File]::Exists($p)) { return $p }
        } catch { }
    }
    if ($PSVersionTable.PSEdition -eq 'Core' -and $PSHOME) {
        $self = Join-Path $PSHOME 'pwsh.exe'
        if ([System.IO.File]::Exists($self)) { return $self }
    }
    return $null
}

function Start-Pwsh7([string]$Exe) {
    # the child's environment: no inherited 5.1 module path (PowerShell 7 then builds its own, which ends with
    # System32\WindowsPowerShell\v1.0\Modules, where Windows PE keeps the Storage module), no telemetry, no update check
    $env:PSModulePath = $null
    $env:POWERSHELL_TELEMETRY_OPTOUT = '1'
    $env:POWERSHELL_UPDATECHECK = 'Off'
    $wd = $(if (Test-IanitorLive) { $env:SystemDrive + '\' } else { Split-Path -Parent $Exe })   # 2611A 2607A2: a live system's drive
    Start-Process -FilePath $Exe -ArgumentList '-NoLogo' -WorkingDirectory $wd
}

. "$PSScriptRoot\IanitorTheme.ps1"
. "$PSScriptRoot\IanitorCommon.ps1"

if ($Find) {
    $exe = Find-Pwsh7Exe
    if ($exe) { $exe }
    return
}

# 2459: a pwsh.exe that is found but will not start (half-copied, blocked) must not end in nothing: the launcher runs
# hidden, so the "not here" window says it, with the reason
$why = ''
if (-not $RenderPng -or $Root) {
    $exe = Find-Pwsh7Exe
    if ($exe) {
        try { Start-Pwsh7 $exe; return }
        catch { $why = 'PowerShell 7 was found (' + $exe + ') but would not start: ' + $_.Exception.Message }
    }
}
if ($RenderPng -and $why) { 'start failed: ' + $why }

# ---- not found: say where it should be, with a button to look again
$form = New-IanitorForm -Title 'Ianitor - PowerShell 7' -Width 560 -Height 250
$head = New-IanitorHeader -Text $(if ($why) { 'PowerShell 7 did not start' } else { 'PowerShell 7 is not here' })
$head.Location = New-Object System.Drawing.Point(22, 16); $form.Controls.Add($head)
$msg = New-IanitorLabel -Text ($(if ($why) { $why + ' ' } else { '' }) + 'PowerShell 7 lives on the IanitorPE stick, in the folder \ianitorpe\pwsh7. ' +
    'Put the stick in and press Look again. If the stick has no such folder, or the file is damaged, make it again in the builder with ' +
    'PowerShell 7 ticked. The usual PowerShell (5.1) is in the menu either way.')
$msg.MaximumSize = New-Object System.Drawing.Size(510, 0); $msg.Location = New-Object System.Drawing.Point(24, 64)
$form.Controls.Add($msg)
foreach ($b in @(@('again', 'Look again', 'drive', 140, 24), @('close', 'Close', 'close', 110, 176))) {
    # an icon on every button (the repo's look rules), the shared 16 px icons of IanitorCommon.ps1
    $x = New-IanitorButton -Text $b[1] -Width $b[3] -Height 32
    $x.Image = New-IanitorPickIcon $b[2]; $x.ImageAlign = 'MiddleLeft'; $x.TextImageRelation = 'ImageBeforeText'
    $x.Padding = New-Object System.Windows.Forms.Padding(6, 0, 6, 0)
    $x.Location = New-Object System.Drawing.Point($b[4], 190); $form.Controls.Add($x)
    Set-Variable -Name $b[0] -Value $x
}
$close.Add_Click({ $form.Close() })
$again.Add_Click({
    $exe = Find-Pwsh7Exe
    if ($exe) {
        try { Start-Pwsh7 $exe; $form.Close() }
        catch { $msg.Text = 'PowerShell 7 was found (' + $exe + ') but would not start: ' + $_.Exception.Message }
    }
    else { $msg.Text = 'Still not found: no drive has \ianitorpe\pwsh7\pwsh.exe. Put the stick in and press Look again.' }
})
$form.AcceptButton = $again; $form.CancelButton = $close
# an error in the window is logged and shown in a bar at its foot, never in .NET's own box (IanitorCommon.ps1)
Register-IanitorErrorCatch -Tool 'pwsh7' -Form $form -RenderPng $RenderPng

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
