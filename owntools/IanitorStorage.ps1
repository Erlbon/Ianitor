<#
  IanitorStorage.ps1 - is there a disk controller this PE has no driver for, and load one from a stick (307).

  PURE LIBRARY: dot-source it; it defines two functions and runs nothing (no window) on load.

    Get-IanitorStorageProblem [-Devices <PnP entities>]
        -> $null, or @{ Text = 'plain words'; Devices = @(names); Vmd = $bool }
        A PCI storage controller (SCSI / RAID / SATA / NVMe class) with PnP problem code 28 (no driver installed),
        or an Intel VMD controller (by its PCI device id) without a working driver. With Intel VMD switched on
        (11th gen and later laptops), WinPE and Windows setup see no disk at all until the Intel RST VMD driver is
        loaded, so a tech would think the disk is dead. -Devices is for tests (a list of objects shaped like
        Win32_PnPEntity); without it the live list is read with Get-CimInstance (WMI is in the PE).

    Invoke-IanitorLoadDriver -Owner $form
        -> @{ Ok = $bool; Text = 'plain words'; Loaded = n; Failed = n; Log = path }
        A folder picker on any drive; every .inf in that folder and below it is loaded with drvload. Never throws:
        a failure comes back as Ok = $false with the reason, and every step is written to a small log (the stick's
        \ianitorpe\logs when Find-IanitorStick finds it, else X:\Windows\Temp).

  Used by the Disks tool (banner + "Load driver...") and the panel's start strip. Ships at X:\Windows\Web\Ianitor\.
#>

# Intel VMD controller PCI device ids (vendor 8086). FROM MEMORY (not checked against an Intel list on 2 Dec 2026):
# 9A0B Tiger Lake, 467F Alder Lake, A77F Raptor Lake, 7D0B Meteor Lake, AD0B Arrow Lake, 09AB the RST "VMD managed"
# function, 201D and 28C0 the Xeon VMD. A wrong or missing id only means this check stays quiet for that PC; the
# problem-code-28 check below still catches a controller with no driver at all.
$script:IsVmdIds = @('9A0B', '467F', 'A77F', '7D0B', 'AD0B', '09AB', '201D', '28C0')

# the PnP classes of disk controllers: SCSIAdapter (also RAID and NVMe) and HDC (IDE / SATA AHCI)
$script:IsStorageClassGuids = @('{4d36e97b-e325-11ce-bfc1-08002be10318}', '{4d36e96a-e325-11ce-bfc1-08002be10318}')

function Test-IanitorStorageDevice {
    # is this PnP entity a PCI disk controller? By its class, or - when it has no driver and so no class yet - by its
    # PCI class code in the compatible ids (PCI\CC_01xx = mass storage: 00 SCSI, 04 RAID, 06 SATA, 08 NVMe)
    param($Dev)
    $id = [string]$Dev.PNPDeviceID; if (-not $id) { $id = [string]$Dev.DeviceID }
    if ($id -notlike 'PCI\*') { return $false }
    $cls = [string]$Dev.PNPClass
    if ($cls -eq 'SCSIAdapter' -or $cls -eq 'HDC') { return $true }
    $guid = ([string]$Dev.ClassGuid).ToLower()
    if ($guid -and ($script:IsStorageClassGuids -contains $guid)) { return $true }
    foreach ($c in @($Dev.CompatibleID) + @($Dev.HardwareID)) {
        if ([string]$c -match '^PCI\\CC_01(00|04|06|08)') { return $true }
    }
    return $false
}

function Get-IanitorStorageProblem {
    param($Devices = $null)
    $list = $Devices
    if ($null -eq $list) {
        try { $list = @(Get-CimInstance -ClassName Win32_PnPEntity -ErrorAction Stop | Where-Object { ([string]$_.PNPDeviceID) -like 'PCI\*' }) }
        catch { return $null }   # no WMI: say nothing rather than guess
    }
    $names = New-Object System.Collections.Generic.List[string]
    $vmd = $false
    foreach ($d in @($list)) {
        if ($null -eq $d) { continue }
        $id = [string]$d.PNPDeviceID; if (-not $id) { $id = [string]$d.DeviceID }
        $code = 0; try { if ($null -ne $d.ConfigManagerErrorCode) { $code = [int]$d.ConfigManagerErrorCode } } catch { }
        $isVmd = $false
        $m = [regex]::Match($id, '(?i)^PCI\\VEN_8086&DEV_([0-9A-F]{4})')
        if ($m.Success -and ($script:IsVmdIds -contains $m.Groups[1].Value.ToUpper())) { $isVmd = $true }
        $hit = $false
        if ($isVmd -and $code -ne 0) { $hit = $true; $vmd = $true }
        elseif ($code -eq 28 -and (Test-IanitorStorageDevice $d)) { $hit = $true }
        if ($hit) {
            $n = [string]$d.Name; if (-not $n) { $n = $id }
            if ($isVmd -and $n -notmatch '(?i)vmd') { $n = $n + ' (Intel VMD)' }
            if (-not $names.Contains($n)) { $names.Add($n) }
        }
    }
    if ($names.Count -eq 0) { return $null }
    $text = 'The disks on this PC are hidden because their controller has no driver.'
    return @{ Text = $text; Devices = @($names.ToArray()); Vmd = $vmd }
}

function Get-IanitorDriverLogPath {
    $dir = $null
    if (Get-Command Get-IanitorCaseDir -ErrorAction SilentlyContinue) {
        try { $dir = Get-IanitorCaseDir } catch { }
    }
    if (-not $dir -and (Get-Command Find-IanitorStick -ErrorAction SilentlyContinue)) {
        try { $s = Find-IanitorStick; if ($s) { $dir = $s + '\ianitorpe\logs' } } catch { }
    }
    if (-not $dir) { $dir = Join-Path $env:SystemRoot 'Temp' }
    try { if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null } } catch { $dir = $env:TEMP }
    return (Join-Path $dir ('ianitor-drivers-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt'))
}

function Select-IanitorDriverFolder {
    # a folder picker; WinPE's shell may not offer one, so a file picker for an .inf (its folder is used) is the fallback
    param($Owner)
    Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
    # finding 6 (3 Dec 2026 round): the Windows folder picker is EMPTY in WinPE (and Cancel there skipped the .inf
    # fall-back). Ianitor's own picker (IanitorCommon.ps1) when it is loaded; the old pair only without it.
    if (Get-Command Select-IanitorFolder -ErrorAction SilentlyContinue) {
        return (Select-IanitorFolder -Owner $Owner -Title 'Choose the folder with the storage driver' -Note 'Intel RST VMD, or the PC maker''s storage driver. Every .inf in the folder and below it is loaded.')
    }
    try {
        $fb = New-Object System.Windows.Forms.FolderBrowserDialog
        $fb.Description = 'Choose the folder with the storage driver (Intel RST VMD, or the PC maker''s). Every .inf in it and below it is loaded.'
        $fb.ShowNewFolderButton = $false
        $r = $(if ($Owner) { $fb.ShowDialog($Owner) } else { $fb.ShowDialog() })
        $p = $fb.SelectedPath; $fb.Dispose()
        if ([string]$r -eq 'OK' -and $p) { return $p }
        if ([string]$r -eq 'Cancel') { return $null }
    } catch { }
    try {
        $of = New-Object System.Windows.Forms.OpenFileDialog
        $of.Title = 'Choose any .inf file of the storage driver (its whole folder is loaded)'
        $of.Filter = 'Driver files (*.inf)|*.inf|All files (*.*)|*.*'; $of.CheckFileExists = $true
        $r = $(if ($Owner) { $of.ShowDialog($Owner) } else { $of.ShowDialog() })
        $p = $of.FileName; $of.Dispose()
        if ([string]$r -eq 'OK' -and $p) { return (Split-Path -Parent $p) }
    } catch { }
    return $null
}

function Invoke-IanitorLoadDriver {
    param($Owner, [string]$Folder = '')
    $log = New-Object System.Collections.Generic.List[string]
    $logPath = ''
    $res = @{ Ok = $false; Text = ''; Loaded = 0; Failed = 0; Log = '' }
    try {
        if (-not $Folder) { $Folder = Select-IanitorDriverFolder -Owner $Owner }
        if (-not $Folder) { $res.Text = 'No folder chosen. Nothing was loaded.'; return $res }
        $log.Add((Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  Load driver from ' + $Folder)
        $drvload = Join-Path $env:SystemRoot 'System32\drvload.exe'
        if (-not (Test-Path -LiteralPath $drvload)) { $res.Text = 'drvload.exe is not on this system (it is part of Windows PE). Nothing was loaded.'; $log.Add($res.Text); return $res }
        $infs = @()
        try { $infs = @(Get-ChildItem -LiteralPath $Folder -Filter '*.inf' -Recurse -File -ErrorAction SilentlyContinue | Select-Object -First 300) } catch { }
        if ($infs.Count -eq 0) { $res.Text = 'There is no driver (.inf file) in ' + $Folder + '. Choose the folder the driver was unpacked to.'; $log.Add($res.Text); return $res }
        foreach ($inf in $infs) {
            $out = ''; $code = -1
            try {
                $psi = New-Object System.Diagnostics.ProcessStartInfo
                $psi.FileName = $drvload; $psi.Arguments = '"' + $inf.FullName + '"'
                $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
                $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
                $p = [System.Diagnostics.Process]::Start($psi)
                $out = ($p.StandardOutput.ReadToEnd() + ' ' + $p.StandardError.ReadToEnd()).Trim()
                $p.WaitForExit(); $code = $p.ExitCode
            } catch { $out = $_.Exception.Message }
            if ($code -eq 0) { $res.Loaded++ } else { $res.Failed++ }
            $log.Add(('  {0}  exit {1}  {2}' -f $inf.FullName, $code, ($out -replace '\s+', ' ')))
        }
        try { Update-HostStorageCache -ErrorAction SilentlyContinue } catch { }   # let the Storage API look again
        $res.Ok = ($res.Loaded -gt 0)
        if ($res.Ok) {
            $res.Text = 'Loaded ' + $res.Loaded + ' of ' + $infs.Count + ' driver file' + $(if ($infs.Count -ne 1) { 's' } else { '' }) + ' from ' + $Folder + '.'
            if ($res.Failed) { $res.Text += $(if ($res.Failed -eq 1) { ' The other 1 is for another PC, which is normal in a driver pack.' } else { ' The other ' + $res.Failed + ' are for other PCs, which is normal in a driver pack.' }) }
        } else {
            $res.Text = 'None of the ' + $infs.Count + ' driver file' + $(if ($infs.Count -ne 1) { 's' } else { '' }) + ' in ' + $Folder + ' loaded. It is possibly the wrong driver for this PC, or for another Windows version.'
        }
        $log.Add($res.Text)
    } catch {
        $res.Ok = $false; $res.Text = 'Loading the driver failed: ' + $_.Exception.Message
        $log.Add($res.Text)
    } finally {
        if ($log.Count) { try { $logPath = Get-IanitorDriverLogPath; [System.IO.File]::WriteAllLines($logPath, $log.ToArray()); $res.Log = $logPath } catch { } }
    }
    return $res
}
