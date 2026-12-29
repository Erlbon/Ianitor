# PURE LIBRARY - dot-source this (defines functions, runs no UI).
#
# IanitorLhm.ps1 - Ianitor's engine for detailed sensors: LibreHardwareMonitorLib (MPL-2.0, C#/.NET; the net472 build on
# the stick, the net10.0 build on the LiberNT CD, whose PowerShell 7 cannot use the net472 one)
# with the PawnIO ring-0 driver (GPL-2.0 with an IOCTL exception; installed by its own signed PawnIO_setup.exe).
# Used by IanitorSensors.ps1 (the Sensors tab of Disks & hardware). Step zero passed in the PE on 1 Dec 2026:
# PawnIO 2.2.0 installs silently (exit 0) and runs with Secure Boot on; the lib opens in 509 ms.
#
# Where the files are looked for (first hit wins; never a fixed drive letter):
#   1. <this folder>\lhm\                 (in boot.wim: X:\Windows\Web\Ianitor\lhm\)
#   2. <stick data partition>\ianitorpe\lhm\  (Find-IanitorStick: \ianitorpe\stick.id or \w11ppi\stick.id)
# Each holds LibreHardwareMonitorLib.dll + its dependency DLLs, and PawnIO_setup.exe.
#
# Order matters: the lib reads PawnIO's registry key ONCE, when its PawnIo class first loads. So PawnIO is installed
# BEFORE the lib is loaded; a lib opened without the driver stays driverless until the process ends.
#
# ASCII only.

$script:LhmState    = 'Unknown'   # Unknown, NoLib, NeedDriver, Installing, InstallFailed, Ready, Driverless, LibFailed
$script:LhmDetail   = ''
$script:LhmComputer = $null
$script:LhmDir      = $null
$script:LhmSetup    = $null
$script:LhmProc     = $null

function Test-IanitorInPe {
    if (-not (Get-Command Test-IanitorWinLiveSystem -ErrorAction SilentlyContinue)) {
        $liveMod = Join-Path $PSScriptRoot 'IanitorLive.ps1'
        if (Test-Path -LiteralPath $liveMod) { try { . $liveMod } catch { } }
    }
    try { return [bool](Test-IanitorWinLiveSystem) } catch { return $false }
}

function Find-IanitorLhm {
    # sets $script:LhmDir / $script:LhmSetup; returns $true when the lib is found
    $cands = @()
    if ($PSScriptRoot) { $cands += (Join-Path $PSScriptRoot 'lhm') }
    # 300: the stick by the shared rule (Find-IanitorStick in IanitorCommon.ps1, which every tool loads); the same two
    # marker files are looked for here when this library is used without it
    $stick = $null
    if (Get-Command Find-IanitorStick -ErrorAction SilentlyContinue) { try { $stick = Find-IanitorStick } catch { } }
    else {
        try {
            foreach ($r in @(Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue | ForEach-Object { $_.Root })) {
                if (-not $r -or $r -like 'X:*') { continue }
                if ((Test-Path -LiteralPath (Join-Path $r 'ianitorpe\stick.id')) -or (Test-Path -LiteralPath (Join-Path $r 'w11ppi\stick.id'))) { $stick = $r.Substring(0, 2); break }
            }
        } catch {}
    }
    if ($stick) { $cands += (Join-Path ($stick + '\') 'ianitorpe\lhm') }
    foreach ($c in $cands) {
        if (Test-Path -LiteralPath (Join-Path $c 'LibreHardwareMonitorLib.dll')) {
            $script:LhmDir = $c
            $s = Join-Path $c 'PawnIO_setup.exe'
            if (Test-Path -LiteralPath $s) { $script:LhmSetup = $s } else { $script:LhmSetup = $null }
            return $true
        }
    }
    $script:LhmDir = $null; $script:LhmSetup = $null
    return $false
}

function Get-PawnIoVersion {
    # what the lib itself checks: HKLM\...\Uninstall\PawnIO DisplayVersion ($null = not installed)
    try { return [string](Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\PawnIO' -Name DisplayVersion -ErrorAction Stop).DisplayVersion }
    catch { return $null }
}

function Test-PawnIoRunning {
    try {
        Add-Type -AssemblyName System.ServiceProcess -ErrorAction SilentlyContinue
        $sc = New-Object System.ServiceProcess.ServiceController 'PawnIO'
        return ([string]$sc.Status -eq 'Running')
    } catch { return $false }
}

# 286: the PawnIO installer's signing certificate (namazso.eu, issued by GLOBALTRUST 2015 CODESIGNING 1, valid to
# 5 Aug 2027), read from PawnIO_setup.exe 2.2.0 on 2 Dec 2026. Used ONLY when Windows cannot build the certificate
# chain (a PE has no way to fetch that root): the file's own signature must still be intact.
$script:LhmPawnIoThumbprints = @('F380DCC9F706E2756A5047B832FFE719E1BC35F5')

function Test-IanitorPawnIoSignature {
    # 286: '' when PawnIO_setup.exe is validly signed, else the reason in plain words. It runs elevated and installs a
    # kernel driver, so a file that is not signed, or was changed after signing, is never run.
    param([string]$Path)
    if (-not (Get-Command Get-AuthenticodeSignature -ErrorAction SilentlyContinue)) { return 'The signature of PawnIO_setup.exe cannot be checked on this system, so it was not run.' }
    try { $sig = Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop } catch { return ('The signature of PawnIO_setup.exe could not be read (' + $_.Exception.Message + '), so it was not run.') }
    $st = [string]$sig.Status
    if ($st -eq 'Valid') { return '' }
    if ($st -eq 'NotSigned') { return 'PawnIO_setup.exe on this stick is not signed, so it was not run. Copy a fresh one from pawnio.eu to the stick.' }
    if ($st -eq 'HashMismatch') { return 'PawnIO_setup.exe on this stick was changed after it was signed, so it was not run. Copy a fresh one from pawnio.eu to the stick.' }
    # signed and intact, but the chain to a trusted root could not be built (the PE has no internet to fetch the root):
    # accepted only for the known PawnIO certificate
    if (($st -eq 'NotTrusted' -or $st -eq 'UnknownError') -and $sig.SignerCertificate -and ($script:LhmPawnIoThumbprints -contains [string]$sig.SignerCertificate.Thumbprint)) { return '' }
    return ('PawnIO_setup.exe is not validly signed (' + $st + ': ' + [string]$sig.StatusMessage + '), so it was not run.')
}

function Start-IanitorPawnIoInstall {
    # starts PawnIO_setup.exe -install -silent WITHOUT waiting (the UI timer calls Update-IanitorLhmInstall).
    if (-not $script:LhmSetup) { $script:LhmState = 'InstallFailed'; $script:LhmDetail = 'PawnIO_setup.exe was not found beside the library.'; return }
    $why = Test-IanitorPawnIoSignature $script:LhmSetup
    if ($why) { $script:LhmState = 'InstallFailed'; $script:LhmDetail = $why; return }
    try {
        $script:LhmProc = Start-Process -FilePath $script:LhmSetup -ArgumentList '-install -silent' -PassThru -WindowStyle Hidden -ErrorAction Stop
        $script:LhmState = 'Installing'; $script:LhmDetail = ''
    } catch {
        $script:LhmState = 'InstallFailed'; $script:LhmDetail = $_.Exception.Message
    }
}

function Update-IanitorLhmInstall {
    # call while LhmState = Installing; returns $true when the install has finished (either way)
    if ($script:LhmState -ne 'Installing' -or -not $script:LhmProc) { return $true }
    if (-not $script:LhmProc.HasExited) { return $false }
    $code = $script:LhmProc.ExitCode; $script:LhmProc = $null
    if ($code -eq 0 -and (Get-PawnIoVersion)) { Open-IanitorLhm; return $true }
    $script:LhmState = 'InstallFailed'
    if ($code -eq 3010) { $script:LhmDetail = 'The installer asks for a restart (code 3010).' }
    else { $script:LhmDetail = 'The installer ended with code ' + $code + '.' }
    return $true
}

function Open-IanitorLhm {
    # loads the lib (dependencies from the same folder) and opens Computer. Sets Ready / Driverless / LibFailed.
    if ($script:LhmComputer) { return }
    if (-not $script:LhmDir -and -not (Find-IanitorLhm)) { $script:LhmState = 'NoLib'; return }
    try {
        $script:LhmResolveDir = $script:LhmDir
        if (-not $script:LhmResolverAdded) {
            [AppDomain]::CurrentDomain.add_AssemblyResolve({
                param($s, $e)
                $n = (New-Object System.Reflection.AssemblyName $e.Name).Name
                $f = Join-Path $script:LhmResolveDir ($n + '.dll')
                if (Test-Path -LiteralPath $f) { return [System.Reflection.Assembly]::LoadFrom($f) }
                return $null
            })
            $script:LhmResolverAdded = $true
        }
        [void][System.Reflection.Assembly]::LoadFrom((Join-Path $script:LhmDir 'LibreHardwareMonitorLib.dll'))
        $pc = New-Object LibreHardwareMonitor.Hardware.Computer
        foreach ($p in @('IsCpuEnabled', 'IsMotherboardEnabled', 'IsGpuEnabled', 'IsMemoryEnabled', 'IsStorageEnabled',
                         'IsControllerEnabled', 'IsBatteryEnabled', 'IsPsuEnabled')) {
            try { $pc.$p = $true } catch {}
        }
        $pc.Open()
        $script:LhmComputer = $pc
        if ((Get-PawnIoVersion) -and (Test-PawnIoRunning)) { $script:LhmState = 'Ready'; $script:LhmDetail = 'PawnIO ' + (Get-PawnIoVersion) }
        else { $script:LhmState = 'Driverless'; $script:LhmDetail = '' }
    } catch {
        $e = $_.Exception; while ($e.InnerException) { $e = $e.InnerException }
        $script:LhmState = 'LibFailed'; $script:LhmDetail = $e.Message
    }
}

function Initialize-IanitorLhm {
    # the first step, run when the Sensors tab is first shown. In the PE the driver installs on its own (RAM only, gone
    # at reboot); on a normal Windows it is never installed without the button (Install-IanitorLhmDriver).
    param([switch]$AutoInstall)
    if (-not (Find-IanitorLhm)) { $script:LhmState = 'NoLib'; return }
    if (Get-PawnIoVersion) { Open-IanitorLhm; return }
    if ($script:LhmSetup -and $AutoInstall) { Start-IanitorPawnIoInstall; return }
    if ($script:LhmSetup) { $script:LhmState = 'NeedDriver'; return }
    Open-IanitorLhm      # no installer: open driverless (disk temps, memory, some GPU data still come through)
}

function Close-IanitorLhm {
    if ($script:LhmComputer) { try { $script:LhmComputer.Close() } catch {}; $script:LhmComputer = $null }
}

function Get-LhmKind {
    param([string]$HwType)
    switch -Wildcard ($HwType) {
        'Cpu'                { return 'cpu' }
        'Gpu*'               { return 'gpu' }
        'Memory'             { return 'memory' }
        'Storage'            { return 'storage' }
        'Motherboard'        { return 'board' }
        'SuperIO'            { return 'board' }
        'EmbeddedController' { return 'board' }
        'Cooler'             { return 'fan' }
        'Battery'            { return 'battery' }
        default              { return 'other' }
    }
}

# the sensor kinds shown, in this order inside each group (decision 200 default A: no data amounts / throughput)
$script:LhmShownTypes = @('Temperature', 'Fan', 'Voltage', 'Current', 'Power', 'Clock', 'Load', 'Control', 'Level', 'Flow')

function Get-LhmSnapshot {
    # Updates every hardware and returns plain data, so the panel never touches LHM objects:
    #   @( [pscustomobject]@{ Id; Name; Kind; Sensors = @( [pscustomobject]@{ Id; Name; Type; Value; Min; Max } ) } )
    $out = @()
    if (-not $script:LhmComputer) { return $out }
    $add = {
        param($hw, [string]$prefix)
        try { $hw.Update() } catch {}
        $list = @()
        foreach ($s in $hw.Sensors) {
            $t = [string]$s.SensorType
            $ix = [array]::IndexOf($script:LhmShownTypes, $t)
            if ($ix -lt 0) { continue }
            $min = $s.Min
            # the library starts a disk's lowest values at 0 before it has read the disk
            if ($min -eq 0 -and $s.Value -gt 0 -and $t -in 'Temperature', 'Level' -and [string]$hw.HardwareType -eq 'Storage') { $s.ResetMin(); $min = $s.Value }
            $list += [pscustomobject]@{ Id = [string]$s.Identifier; Name = [string]$s.Name; Type = $t; Order = $ix
                                        Value = $s.Value; Min = $min; Max = $s.Max }
        }
        $nm = [string]$hw.Name; if ($prefix) { $nm = $prefix + ' - ' + $nm }
        if ($list.Count -gt 0) {
            $script:LhmSnapAcc += [pscustomobject]@{ Id = [string]$hw.Identifier; Name = $nm; Kind = (Get-LhmKind ([string]$hw.HardwareType))
                                                     Sensors = @($list | Sort-Object Order, Name) }
        }
        foreach ($sub in $hw.SubHardware) { & $add $sub ([string]$hw.Name) }
    }
    $script:LhmSnapAcc = @()
    try { foreach ($h in $script:LhmComputer.Hardware) { & $add $h '' } } catch {}
    $out = $script:LhmSnapAcc; $script:LhmSnapAcc = @()
    return $out
}

function Format-LhmValue {
    param([string]$Type, $V)
    if ($null -eq $V) { return '-' }
    $v = [double]$V
    $ic = [System.Globalization.CultureInfo]::InvariantCulture   # always 84.0, never 84,0 (Norwegian host, 1 Dec)
    $f = '{0:0.##}'
    switch ($Type) {
        'Temperature' { $f = '{0:0.0} C' }
        'Fan'         { $f = '{0:0} rpm' }
        'Voltage'     { $f = '{0:0.000} V' }
        'Current'     { $f = '{0:0.00} A' }
        'Power'       { $f = '{0:0.0} W' }
        'Clock'       { if ($v -ge 1000) { $v = $v / 1000; $f = '{0:0.00} GHz' } else { $f = '{0:0} MHz' } }
        'Load'        { $f = '{0:0} %' }
        'Control'     { $f = '{0:0} %' }
        'Level'       { $f = '{0:0} %' }
        'Flow'        { $f = '{0:0} L/h' }
    }
    return [string]::Format($ic, $f, $v)
}

function Get-LhmCpuPeak {
    # hottest CPU temperature in a snapshot ($null if none) - the stress test's read-out
    param($Snap)
    $mx = $null
    foreach ($g in @($Snap)) {
        if ($g.Kind -ne 'cpu') { continue }
        foreach ($s in $g.Sensors) {
            if ($s.Type -eq 'Temperature' -and $null -ne $s.Value -and ($null -eq $mx -or [double]$s.Value -gt $mx)) { $mx = [math]::Round([double]$s.Value, 1) }
        }
    }
    return $mx
}

function Format-LhmReport {
    param($Snap)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('Detailed sensors (LibreHardwareMonitorLib): ' + $script:LhmState + $(if ($script:LhmDetail) { ' - ' + $script:LhmDetail } else { '' }))
    foreach ($g in @($Snap)) {
        [void]$sb.AppendLine('  ' + $g.Name)
        foreach ($s in $g.Sensors) {
            [void]$sb.AppendLine(('     {0,-36} {1,12}   min {2,12}   max {3,12}' -f ($s.Name + ' (' + $s.Type + ')'), (Format-LhmValue $s.Type $s.Value), (Format-LhmValue $s.Type $s.Min), (Format-LhmValue $s.Type $s.Max)))
        }
    }
    return $sb.ToString()
}

# End of IanitorLhm.ps1 library.
