<#
  lhm-driver-test.ps1 - Ianitor step zero for LibreHardwareMonitorLib (MPL-2.0) in the PE.
  Answers ONE question: does the PawnIO ring-0 driver load in our ADK WinPE x64 with Secure Boot on, and does
  LibreHardwareMonitorLib (net472 build) load from Windows PowerShell 5.1 and read sensors?

  Layout expected beside this script (copied to the stick as <data>\ianitorpe\lhm-test\):
    lib\                LibreHardwareMonitorLib.dll and every dependency DLL from the LHM release zip (net472 build)
    PawnIO_setup.exe    the official signed PawnIO installer (optional; without it only the lib is tested)

  Run in the PE (from a PowerShell prompt, or Run in the panel):
    powershell -NoProfile -ExecutionPolicy Bypass -File <data>:\ianitorpe\lhm-test\lhm-driver-test.ps1
  Options:
    -NoInstall           do not run PawnIO_setup.exe (test the lib without the driver, or a driver already installed)
    -SetupArgs '<args>'  arguments for PawnIO_setup.exe (default '-install -silent'; the switches are unverified)
    -LogDir <path>       where the log goes (default: <data>\ianitorpe\logs, the folder the panel already uses)
  Writes lhm-test-<time>.txt. Nothing else on the stick is changed; PawnIO installs into the PE's RAM disk only.
  ASCII only.
#>
param([switch]$NoInstall, [string]$SetupArgs = '-install -silent', [string]$LogDir = '')

$ErrorActionPreference = 'Continue'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libDir = Join-Path $here 'lib'

# --- log location: <stick data>\ianitorpe\logs (the stick holds w11ppi\stick.id), else beside the script ---
if (-not $LogDir) {
    $data = @(Get-PSDrive -PSProvider FileSystem | ForEach-Object { $_.Root } |
              Where-Object { Test-Path (Join-Path $_ 'w11ppi\stick.id') })[0]
    if ($data) { $LogDir = Join-Path $data 'ianitorpe\logs' } else { $LogDir = $here }
}
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
$log = Join-Path $LogDir ('lhm-test-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt')

function Write-L([string]$s) {
    Add-Content -Path $log -Value $s -Encoding ASCII
    Write-Host $s
}
function Write-Err([string]$what, $err) {
    Write-L ('FAIL  ' + $what)
    $e = $err.Exception
    while ($e) {
        Write-L ('      ' + $e.GetType().FullName + ': ' + $e.Message)
        if ($e -is [System.Reflection.ReflectionTypeLoadException]) {
            foreach ($le in $e.LoaderExceptions) { if ($le) { Write-L ('      loader: ' + $le.Message) } }
        }
        $e = $e.InnerException
    }
}
function Get-RegVal($path, $name) {
    try { return (Get-ItemProperty -Path $path -Name $name -ErrorAction Stop).$name } catch { return $null }
}

Write-L 'Ianitor - LibreHardwareMonitorLib / PawnIO driver test'
Write-L ('Time: ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '   log: ' + $log)
Write-L ''

# --- 1. environment ---
Write-L '== 1. Environment'
Write-L ('PowerShell ' + $PSVersionTable.PSVersion + '   CLR ' + [Environment]::Version + '   64-bit process: ' + [Environment]::Is64BitProcess)
Write-L ('.NET Framework release key: ' + (Get-RegVal 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' 'Release') + '  (528040+ = 4.8)')
Write-L ('OS: ' + (Get-RegVal 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' 'BuildLabEx'))
Write-L ('WinPE key present: ' + (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\WinPE'))
Write-L ('Secure Boot (UEFISecureBootEnabled): ' + (Get-RegVal 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State' 'UEFISecureBootEnabled'))
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
Write-L ('User: ' + [Security.Principal.WindowsIdentity]::GetCurrent().Name + '   admin: ' + $admin)
$ci = Join-Path $env:SystemRoot 'System32\CodeIntegrity'
Write-L ('CodeIntegrity folder: ' + (Test-Path $ci))
if (Test-Path $ci) { Get-ChildItem $ci -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object { Write-L ('   ' + $_.FullName + '  ' + $_.Length) } }
Write-L ('Driver blocklist setting (VulnerableDriverBlocklistEnable): ' + (Get-RegVal 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Config' 'VulnerableDriverBlocklistEnable'))
Write-L ('HVCI (HypervisorEnforcedCodeIntegrity Enabled): ' + (Get-RegVal 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' 'Enabled'))
try {
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
    Write-L ('Machine: ' + $cs.Manufacturer + ' / ' + $cs.Model + '   hypervisor present: ' + $cs.HypervisorPresent)
} catch { Write-Err 'Win32_ComputerSystem' $_ }
Write-L ''

# --- 2. PawnIO driver ---
Write-L '== 2. PawnIO driver'
$uninst = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\PawnIO'
function Write-PawnState([string]$when) {
    Write-L ('-- state ' + $when)
    Write-L ('   Uninstall\PawnIO DisplayVersion (what the lib checks): ' + (Get-RegVal $uninst 'DisplayVersion'))
    $svc = Get-RegVal 'HKLM:\SYSTEM\CurrentControlSet\Services\PawnIO' 'ImagePath'
    Write-L ('   Services\PawnIO ImagePath: ' + $svc + '   Start: ' + (Get-RegVal 'HKLM:\SYSTEM\CurrentControlSet\Services\PawnIO' 'Start'))
    try {
        $d = @(Get-CimInstance Win32_SystemDriver -ErrorAction Stop | Where-Object { $_.Name -like '*pawn*' -or $_.PathName -like '*pawn*' })
        if ($d.Count -eq 0) { Write-L '   Win32_SystemDriver: no PawnIO driver listed' }
        foreach ($x in $d) { Write-L ('   Win32_SystemDriver: ' + $x.Name + '  state ' + $x.State + '  started ' + $x.Started + '  ' + $x.PathName) }
    } catch { Write-Err 'Win32_SystemDriver' $_ }
    try {
        $p = @(Get-CimInstance Win32_PnPEntity -ErrorAction Stop | Where-Object { $_.Name -like '*pawn*' -or $_.DeviceID -like '*pawn*' })
        foreach ($x in $p) { Write-L ('   PnP device: ' + $x.Name + '  status ' + $x.Status + '  error code ' + $x.ConfigManagerErrorCode + '  ' + $x.DeviceID) }
        if ($p.Count -eq 0) { Write-L '   PnP device: none named PawnIO' }
    } catch { Write-Err 'Win32_PnPEntity' $_ }
}
Write-PawnState 'before install'
$setup = Join-Path $here 'PawnIO_setup.exe'
if ($NoInstall) {
    Write-L 'Install skipped (-NoInstall).'
} elseif (-not (Test-Path $setup)) {
    Write-L ('No PawnIO_setup.exe beside the script (' + $setup + ') - install skipped.')
} else {
    try {
        $sig = Get-AuthenticodeSignature -FilePath $setup
        Write-L ('Setup signature: ' + $sig.Status + '  ' + $sig.SignerCertificate.Subject)
    } catch { Write-Err 'Get-AuthenticodeSignature' $_ }
    Write-L ('Running: PawnIO_setup.exe ' + $SetupArgs)
    try {
        $pr = Start-Process -FilePath $setup -ArgumentList $SetupArgs -Wait -PassThru -ErrorAction Stop
        Write-L ('Setup exit code: ' + $pr.ExitCode + '  (0 = ok, 3010 = reboot required; a reboot wipes the PE, so 3010 means no)')
    } catch { Write-Err 'PawnIO_setup.exe' $_ }
    Write-PawnState 'after install'
    foreach ($sys in @(Get-ChildItem (Join-Path $env:SystemRoot 'System32\drivers') -Filter '*pawn*' -ErrorAction SilentlyContinue) +
                     @(Get-ChildItem (Join-Path $env:ProgramFiles 'PawnIO') -Recurse -File -ErrorAction SilentlyContinue)) {
        try {
            $sg = Get-AuthenticodeSignature -FilePath $sys.FullName
            Write-L ('   file ' + $sys.FullName + '  ' + $sys.Length + ' bytes  signature ' + $sg.Status + '  ' + $sg.SignerCertificate.Subject)
        } catch { Write-L ('   file ' + $sys.FullName) }
    }
}
Write-L ''

# --- 3. load the library ---
Write-L '== 3. Load LibreHardwareMonitorLib'
if (-not (Test-Path (Join-Path $libDir 'LibreHardwareMonitorLib.dll'))) {
    Write-L ('FAIL  no ' + (Join-Path $libDir 'LibreHardwareMonitorLib.dll'))
    Write-L 'END (library missing)'; return
}
# dependencies resolve from lib\ (PowerShell's own probing looks only in its install folder)
$script:LhmLib = $libDir
[AppDomain]::CurrentDomain.add_AssemblyResolve({
    param($s, $e)
    $n = (New-Object System.Reflection.AssemblyName $e.Name).Name
    $f = Join-Path $script:LhmLib ($n + '.dll')
    if (Test-Path $f) { return [System.Reflection.Assembly]::LoadFrom($f) }
    return $null
})
$asm = $null
try {
    $asm = [System.Reflection.Assembly]::LoadFrom((Join-Path $libDir 'LibreHardwareMonitorLib.dll'))
    Write-L ('OK    ' + $asm.FullName)
    Write-L ('      image runtime ' + $asm.ImageRuntimeVersion)
    $tfa = $asm.GetCustomAttributes($false) | Where-Object { $_.GetType().Name -eq 'TargetFrameworkAttribute' }
    if ($tfa) { Write-L ('      target framework ' + $tfa.FrameworkName) }
    foreach ($r in $asm.GetReferencedAssemblies()) { Write-L ('      references ' + $r.FullName) }
} catch { Write-Err 'LoadFrom LibreHardwareMonitorLib.dll' $_; Write-L 'END (library did not load)'; return }

# what the library itself thinks of PawnIO (internal static class; read by reflection, best effort)
try {
    $pt = @($asm.GetTypes() | Where-Object { $_.Name -eq 'PawnIo' })[0]
    if ($pt) {
        $bf = [System.Reflection.BindingFlags]'Static,Public,NonPublic'
        foreach ($pn in @('IsInstalled', 'Version')) {
            $pp = $pt.GetProperty($pn, $bf)
            if ($pp) { Write-L ('      lib ' + $pt.FullName + '.' + $pn + ' = ' + $pp.GetValue($null, $null)) }
        }
    } else { Write-L '      (no PawnIo type found in the library)' }
} catch { Write-Err 'PawnIo reflection' $_ }
Write-L ''

# --- 4. open Computer and read every sensor ---
Write-L '== 4. Computer.Open (CPU, Motherboard, GPU, Storage, Memory)'
$pc = $null
try {
    $pc = New-Object LibreHardwareMonitor.Hardware.Computer
    $pc.IsCpuEnabled = $true; $pc.IsMotherboardEnabled = $true; $pc.IsGpuEnabled = $true
    $pc.IsStorageEnabled = $true; $pc.IsMemoryEnabled = $true
    $t0 = Get-Date
    $pc.Open()
    Write-L ('OK    opened in ' + [int]((Get-Date) - $t0).TotalMilliseconds + ' ms')
} catch { Write-Err 'Computer.Open' $_ }

function Update-All($hw) { try { $hw.Update() } catch {}; foreach ($s in $hw.SubHardware) { Update-All $s } }
function Write-Hw($hw, [string]$ind) {
    Write-L ($ind + '[' + $hw.HardwareType + '] ' + $hw.Name + '   ' + $hw.Identifier)
    foreach ($s in $hw.Sensors) {
        $v = 'null'; if ($null -ne $s.Value) { $v = ('{0:0.###}' -f $s.Value) }
        $mn = ''; if ($null -ne $s.Min) { $mn = ('{0:0.###}' -f $s.Min) }
        $mx = ''; if ($null -ne $s.Max) { $mx = ('{0:0.###}' -f $s.Max) }
        Write-L ($ind + '   ' + $s.SensorType + ' | ' + $s.Name + ' = ' + $v + '   (min ' + $mn + ', max ' + $mx + ')   ' + $s.Identifier)
    }
    foreach ($sub in $hw.SubHardware) { Write-Hw $sub ($ind + '   ') }
}
if ($pc) {
    try {
        foreach ($h in $pc.Hardware) { Update-All $h }
        Start-Sleep -Milliseconds 1500      # second pass: some sensors are null on the first read
        foreach ($h in $pc.Hardware) { Update-All $h }
        $n = 0; $nv = 0; $temps = 0
        foreach ($h in $pc.Hardware) {
            Write-Hw $h ''
        }
        function Measure-Hw($hw) {
            foreach ($s in $hw.Sensors) {
                $script:n++; if ($null -ne $s.Value) { $script:nv++ }
                if ([string]$s.SensorType -eq 'Temperature' -and $null -ne $s.Value) { $script:temps++ }
            }
            foreach ($sub in $hw.SubHardware) { Measure-Hw $sub }
        }
        $script:n = 0; $script:nv = 0; $script:temps = 0
        foreach ($h in $pc.Hardware) { Measure-Hw $h }
        Write-L ''
        Write-L ('SUMMARY  hardware ' + @($pc.Hardware).Count + '   sensors ' + $script:n + '   with a value ' + $script:nv + '   temperatures with a value ' + $script:temps)
        try { Write-L ''; Write-L '== 5. LHM report (GetReport)'; Write-L ($pc.GetReport()) } catch { Write-Err 'GetReport' $_ }
    } catch { Write-Err 'reading sensors' $_ }
    finally { try { $pc.Close() } catch {} }
}
Write-PawnState 'at the end'
Write-L 'END'
Write-L 'Note: in a Hyper-V VM CPU temperatures and fans are not exposed, so "temperatures with a value 0" in the VM is'
Write-L 'normal. The VM answers only: does the driver load and does the lib open. Real sensors need real hardware.'
