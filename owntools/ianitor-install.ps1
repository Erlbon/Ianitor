<#
  ianitor-install.ps1 - finds the stick, and runs one Windows installer (a W11PPI folder or a mounted ISO) in its
  own console, started by the panel. Same engine/front-end split as samreset.ps1 and ianitor-accountunlock.ps1,
  and owntools\ianitor-bitlocker.ps1 (2607A2).

  ianitor-menu.ps1 dot-sources this with -DefineOnly (passing its own -Stick and -DryRun through explicitly, so
  this file's own declared parameters of the same name do not overwrite them: dot-sourcing a script rebinds ITS
  OWN parameters in the caller's scope) for Find-Stick, which the panel's own UI (the install screen, "Look
  again", the Linux boot-entry search) also needs; its 'run' action on a chosen installer launches this file
  directly with -InstallFolder or -InstallIso for the console install flow.

  Usage:
    .\ianitor-install.ps1 -InstallFolder <d>   # run the folder route's setup.exe in this console
    .\ianitor-install.ps1 -InstallIso <f>      # mount and run the ISO route's setup.exe in this console
    . .\ianitor-install.ps1 -DefineOnly        # load Find-Stick only (ianitor-menu.ps1)
#>
[CmdletBinding()]
param(
    [string]$InstallFolder = '',
    [string]$InstallIso = '',
    [string]$Stick = '',
    [switch]$DryRun,
    [switch]$DefineOnly
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$script:StickFound = $null
$script:StickAt = $null

function Find-Stick {
    # 300: the stick's data drive ('E:'), or $null. The same rule as Find-IanitorStick in IanitorCommon.ps1 (this
    # tool does not load IanitorCommon): \ianitorpe\stick.id (builder sticks) or \w11ppi\stick.id (W11PPI sticks);
    # X: and network drives are never it; C: is tried last, so a patient's disk is not taken first. Kept for 15 s
    # (289: a click must not probe 23 letters); -Fresh asks again.
    param([switch]$Fresh)
    if ($Stick) { return $Stick.TrimEnd('\') }
    $now = [DateTime]::UtcNow
    if (-not $Fresh -and $script:StickAt -and (($now - $script:StickAt).TotalSeconds -lt 15)) { return $script:StickFound }
    $found = $null
    $drives = @()
    try { $drives = @([System.IO.DriveInfo]::GetDrives()) } catch { }
    $order = @($drives | Where-Object { $_.Name -notlike 'C*' }) + @($drives | Where-Object { $_.Name -like 'C*' })
    foreach ($d in $order) {
        try {
            $l = $d.Name.Substring(0, 1).ToUpper()
            if ($l -eq 'X') { continue }
            if ($d.DriveType -eq [System.IO.DriveType]::Network -or $d.DriveType -eq [System.IO.DriveType]::NoRootDirectory) { continue }
            if (-not $d.IsReady) { continue }
            foreach ($m in @('ianitorpe\stick.id', 'w11ppi\stick.id')) {
                if ([System.IO.File]::Exists($d.Name + $m)) { $found = $l + ':'; break }
            }
            if ($found) { break }
        } catch { }
    }
    $script:StickFound = $found; $script:StickAt = $now
    return $found
}

function Invoke-Install {
    $ErrorActionPreference = 'Continue'
    $host.UI.RawUI.WindowTitle = 'Ianitor - Install Windows'
    $st = Find-Stick
    # one naming (67A): <stick>\ianitorpe\logs\ianitor-install-<time>.txt, X: only without a stick
    $iname = 'ianitor-install-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt'
    $log = if ($st) { Join-Path $st ('ianitorpe\logs\' + $iname) } else { Join-Path $env:SystemDrive $iname }
    try { New-Item -ItemType Directory -Force -Path (Split-Path $log) | Out-Null } catch { $log = Join-Path $env:SystemDrive $iname }
    function Say([string]$t) { Write-Host $t; try { Add-Content -Path $log -Value ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ' ' + $t) } catch { } }
    function Q([string]$p) { if ($p -match '\s') { '"' + $p + '"' } else { $p } }
    Say "==== Ianitor install, stick $st"
    $setup = $null; $argv = @()
    if ($InstallFolder) {
        Say "folder route: $InstallFolder"
        $setup = Join-Path $InstallFolder 'setup.exe'
        $ans = Join-Path $InstallFolder 'autounattend.xml'
        if (Test-Path -LiteralPath $ans) { $argv += '/unattend:' + (Q $ans) } else { Say 'no autounattend.xml in the folder: Setup asks everything' }
    } else {
        Say "ISO route: $InstallIso"
        $letter = $null
        try {
            Say 'attaching the ISO (Mount-DiskImage) ...'
            $img = Get-DiskImage -ImagePath $InstallIso -ErrorAction SilentlyContinue
            if (-not $img -or -not $img.Attached) { $img = Mount-DiskImage -ImagePath $InstallIso -PassThru -ErrorAction Stop }
            for ($i = 0; $i -lt 20 -and -not $letter; $i++) {
                $letter = (Get-DiskImage -ImagePath $InstallIso | Get-Volume -ErrorAction SilentlyContinue).DriveLetter
                if (-not $letter) { Start-Sleep -Milliseconds 500 }
            }
        } catch { Say ('Mount-DiskImage failed: ' + $_.Exception.Message) }
        if (-not $letter) {
            $dpExe = Join-Path $env:SystemRoot 'System32\diskpart.exe'
            if (-not (Test-Path -LiteralPath $dpExe)) {
                Say 'second try skipped: this live system does not include Windows diskpart.exe'
            } else {
                Say 'second try: diskpart attach vdisk ...'
                $dp = Join-Path $env:SystemDrive 'ianitor-attach.txt'
                [IO.File]::WriteAllText($dp, "select vdisk file=`"$InstallIso`"`r`nattach vdisk readonly`r`n", [Text.Encoding]::ASCII)
                # 285: only a drive letter that is NEW after the attach is the ISO; another mounted ISO or a patient's
                # unpacked installer (setup.exe + sources\install.*) on a drive that was there before is never taken
                $before = @(try { [System.IO.DriveInfo]::GetDrives() | ForEach-Object { $_.Name.Substring(0, 1).ToUpper() } } catch { })
                & $dpExe /s $dp | Out-Host
                for ($w = 0; $w -lt 10 -and -not $letter; $w++) {
                    Start-Sleep -Seconds 1
                    foreach ($l in @(try { [System.IO.DriveInfo]::GetDrives() | ForEach-Object { $_.Name.Substring(0, 1).ToUpper() } } catch { })) {
                        if ($l -in $before -or $l -eq 'X' -or "$($l):" -eq $st) { continue }
                        if ((Test-Path "$($l):\setup.exe") -and ((Test-Path "$($l):\sources\install.wim") -or (Test-Path "$($l):\sources\install.esd"))) { $letter = $l; break }
                    }
                }
            }
        }
        if ($letter) {
            Say "the ISO is $($letter):"
            $setup = "$($letter):\setup.exe"
            $ans = if ($st) { Join-Path $st 'iso\autounattend.xml' } else { $null }
            if ($ans -and (Test-Path -LiteralPath $ans)) { $argv += '/unattend:' + (Q $ans) } else { Say 'no iso\autounattend.xml on the stick: Setup asks everything' }
            $oem = if ($st) { Join-Path $st 'iso\oem' } else { $null }
            if ($oem -and (Test-Path -LiteralPath $oem)) { $argv += '/m:' + (Q $oem) }
        } else { Say 'the ISO could not be attached (no drive with setup.exe and sources\install.*)' }
    }
    if ($setup -and (Test-Path -LiteralPath $setup)) {
        Say ("starting $setup " + ($argv -join ' '))
        if ($DryRun) { Say 'DRYRUN: Setup not started' } else {
            try {
                $p = if ($argv.Count) { Start-Process -FilePath $setup -ArgumentList $argv -PassThru -Wait } else { Start-Process -FilePath $setup -PassThru -Wait }
                Say "Setup ended, exit $($p.ExitCode)"
            } catch { Say ('Setup could not start: ' + $_.Exception.Message) }
        }
    } elseif ($setup) { Say "not found: $setup" }
    Write-Host ''
    Write-Host "Log: $log"
    Write-Host 'Windows Setup ended without restarting the PC. Press Enter to close this window. To restart the PC, use Restart in the Ianitor menu.'
    [void](Read-Host)
}

if (-not $DefineOnly -and ($InstallFolder -or $InstallIso)) { Invoke-Install }
