<#
  ianitor-notae.ps1 - draw Ianitor's desktop at start: the background (frame and door) + the name, the "runs in memory"
  note, this PC's facts (decision 12B) and the build line, at the screen's own size. Cairo shows the result
  (settings.json: DesktopBackgroundType cairoImageWallpaper, CairoBackgroundImagePath = the -Out file, style Fill).
  Name: Latin "notae", the marks that describe a thing (Erlend, 28 Nov; it was ianitor-bginfo.ps1, which read like
  Sysinternals BGInfo, a tool Ianitor does not use).
  Decisions 28 Nov 2026: 5B 6A 7C 8A 9C 11B 12B, name in spaced capitals, frame and door.

  In the PE it runs with no parameters (from ianitor-menu.cmd, before Cairo starts). Every fact is read on its own and
  shows "unknown" if it can't be read, so one failure never stops the picture. It only reads: the installed Windows'
  hive files are read with the read-only reader IanitorHive.ps1 (265; nothing is mounted). Only when a build lacks
  that reader are they loaded under HKLM\Ianitor* just long enough to read three values, then unloaded (the old way).
  When ianitor-override.ps1 copied dev files from the stick at this boot, an amber "Override" line says so (256).

  Test on a normal PC:  -Width 1920 -Height 1080 -Background <png> -Out <png> -FontDir <folder with calibri.ttf> -BuildFile <txt>
#>
param(
    [int]$Width = 0, [int]$Height = 0,
    [string]$Dir = 'X:\Windows\Web\Ianitor',
    [string]$Background = '',
    [string]$Out = '',
    [string]$FontDir = '',
    [string]$BuildFile = 'X:\Windows\System32\ianitor-build.txt',
    [string]$OverrideFile = 'X:\ianitor-override.txt',      # written by ianitor-override.ps1 when it copied files (256)
    [int]$WaitForIpSeconds = 20,
    [switch]$SetWallpaper
)
$ErrorActionPreference = 'Continue'
# 858B/859A (Erlend, 3 Dec 2026): the desktop follows the theme picked in Roda Settings, read once here at boot by
# IanitorTheme.ps1's Get-IanitorThemeName (the stick's ianitorpe\roda\settings.json, then %LOCALAPPDATA%\Roda; the
# IANITOR_THEME variable overrides). "Ianitor Light" gives the pale wall (background-light*.png, make_background.py) and
# dark text; anything else, or a build without the light pictures, gives the dark desktop.
# 2460: the theme is read late, just before the picture is drawn (after the network wait), the same moment the panel
# reads it, so a slow stick does not give a dark wallpaper under a light panel. See "theme" further down.
if (-not $Background) { $Background = Join-Path $Dir 'background.png' }
if (-not $Out) { $Out = Join-Path $Dir 'desktop.png' }
if (-not $FontDir) { $FontDir = $Dir }
Add-Type -AssemblyName System.Drawing
try { Add-Type -AssemblyName System.Windows.Forms } catch { }     # only for the screen size; there is a fallback

function Get-SpiMethod {
    # user32!SystemParametersInfoW(uint action, uint param, string pvParam, uint winIni) as a static method, built
    # at run time with Reflection.Emit (no compiler needed)
    $asm = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly((New-Object Reflection.AssemblyName 'IanitorSpi'), 'Run')
    $tb = $asm.DefineDynamicModule('IanitorSpi').DefineType('Spi', 'Public, Class')
    $m = $tb.DefinePInvokeMethod('SystemParametersInfoW', 'user32.dll', [Reflection.MethodAttributes]'Public, Static, PinvokeImpl',
        [Reflection.CallingConventions]::Standard, [bool], [Type[]]@([uint32], [uint32], [string], [uint32]),
        [Runtime.InteropServices.CallingConvention]::Winapi, [Runtime.InteropServices.CharSet]::Unicode)
    $m.SetImplementationFlags('PreserveSig')
    return $tb.CreateType().GetMethod('SystemParametersInfoW')
}
function Get-Safe([scriptblock]$Block, $Fallback = 'unknown') {
    try { $v = & $Block; if ($null -eq $v -or "$v" -eq '') { $Fallback } else { $v } } catch { $Fallback }
}
function Format-Size([double]$Bytes) {
    if ($Bytes -ge 1TB) { '{0:0.0} TB' -f ($Bytes / 1TB) } elseif ($Bytes -ge 1GB) { '{0:0} GB' -f ($Bytes / 1GB) } else { '{0:0} MB' -f ($Bytes / 1MB) }
}

# ---- loading splash (shown in the boot console while the facts are gathered, Erlend 29 Nov) ---------------------
# winpeshl runs this script in a visible console (ianitor-notae.cmd line); the banner + a staged bar replace the old
# one-line "Preparing the desktop ..." echo. Every console call is guarded: in a redirected host (tests, the build)
# Clear-Host and SetCursorPosition throw, and then the lines just scroll instead. A true percentage would be a lie
# (the steps are opaque and the network wait is up to 20 s), so the bar is staged and the seconds tick during the wait.
$buildLine = 'build unknown'
try { $b0 = (Get-Content $BuildFile -TotalCount 1 -Encoding UTF8).Trim(); if ($b0) { $buildLine = $b0 } } catch { }
$NotaeLog = Join-Path $env:SystemDrive 'ianitor-notae.log'
function Write-NotaeLog([string]$t) { try { Add-Content -Path $NotaeLog -Value ((Get-Date -Format 'HH:mm:ss') + ' ' + $t) -Encoding UTF8 } catch { } }
function Write-HostSafe([string]$t, [string]$fg = '') {
    if ($fg) { try { Write-Host $t -ForegroundColor $fg; return } catch { } }
    try { Write-Host $t } catch { }
}
$script:BarRow = -1
function Write-SplashHeader {
    # figlet "Colossal" IanitorPE banner (Erlend's own, 2 Dec 2026; was IANITOR in capitals). Pure ASCII, so no
    # codepage/UTF-8 concern - renders in any console incl. WinPE. Amber as before.
    try { Clear-Host } catch { }
    # make room for the 75-wide banner (best effort; harmless if it throws)
    try {
        if ([Console]::WindowWidth -lt 83) {
            $want = 100
            if ([Console]::BufferWidth -lt $want) { [Console]::BufferWidth = $want }
            $maxw = [Console]::LargestWindowWidth
            [Console]::WindowWidth = [Math]::Min($want, $maxw)
        }
    } catch { }
    $Banner = @(
        '8888888                   d8b 888                    8888888b.  8888888888'
        '  888                     Y8P 888                    888   Y88b 888'
        '  888                         888                    888    888 888'
        '  888    8888b.  88888b.  888 888888 .d88b.  888d888 888   d88P 8888888'
        '  888       "88b 888 "88b 888 888   d88""88b 888P"   8888888P"  888'
        '  888   .d888888 888  888 888 888   888  888 888     888        888'
        '  888   888  888 888  888 888 Y88b. Y88..88P 888     888        888'
        '8888888 "Y888888 888  888 888  "Y888 "Y88P"  888     888        8888888888'
    )
    Write-HostSafe ''
    foreach ($line in $Banner) { Write-HostSafe $line 'DarkYellow' }
    Write-HostSafe ''
    Write-HostSafe '    Loading IanitorPE   -   rescue system, runs in memory' 'Gray'
    Write-HostSafe ('    ' + $buildLine) 'DarkGray'
    Write-HostSafe ''
    try { $script:BarRow = [Console]::CursorTop } catch { $script:BarRow = -1 }
    Write-HostSafe ''
    Write-HostSafe ''
}
function Show-Splash([int]$Step, [int]$Total, [string]$Status) {
    Write-NotaeLog ("[{0}/{1}] {2}" -f $Step, $Total, $Status)
    $barw = 34
    $sc = [Math]::Max(0, [Math]::Min($Step, $Total))
    $fill = [int][Math]::Round($barw * $sc / [Math]::Max(1, $Total))
    $pct = [int](100 * $sc / [Math]::Max(1, $Total))
    $line1 = ('    [' + ('#' * $fill) + ('-' * ($barw - $fill)) + ('] {0,3}%' -f $pct)).PadRight(72)
    $line2 = ('    ' + $Status).PadRight(72)
    # the LiberNT CD shows this line below the door instead of a console (libernt-progress.ps1)
    if ($env:IANITOR_PROGRESS) { try { [IO.File]::WriteAllText($env:IANITOR_PROGRESS, ('{0}  {1}%' -f $Status, $pct)) } catch { } }
    if ($script:BarRow -ge 0) {
        try { [Console]::SetCursorPosition(0, $script:BarRow) } catch { }
    }
    Write-HostSafe $line1 'Green'
    Write-HostSafe $line2 'Gray'
}
Write-SplashHeader
Show-Splash 0 6 'Starting ...'

# 2607A2: THE live-system test (WinPE or a LiberNT live CD), IanitorLive.ps1 in $Dir on the stick or owntools\ in the
# repo; without it, not live (fails closed: the wallpaper is then set only with -SetWallpaper)
foreach ($lv in @((Join-Path $Dir 'IanitorLive.ps1'), (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'owntools\IanitorLive.ps1'))) {
    if ((Get-Command Test-IanitorWinLiveSystem -ErrorAction SilentlyContinue) -or -not (Test-Path -LiteralPath $lv)) { continue }
    try { . $lv } catch { }
}

# ---- facts ------------------------------------------------------------------------------------------------------
Show-Splash 1 6 'Reading model and firmware ...'
$cs = Get-Safe { Get-CimInstance Win32_ComputerSystem } $null
$maker = Get-Safe { $cs.Manufacturer.Trim() }
$model = Get-Safe { $cs.Model.Trim() }
# Get-HwClean: a board maker's filler ("Default string", "Serial number") is not a serial number
foreach ($hw in @((Join-Path $Dir 'IanitorHardware.ps1'), (Join-Path $PSScriptRoot '..\..\owntools\IanitorHardware.ps1'))) {
    if (Test-Path -LiteralPath $hw) { . $hw; break }
}
$serial = Get-Safe { Get-HwClean (Get-CimInstance Win32_BIOS).SerialNumber } ''

# the IP: wait a little for DHCP (a 169.254 address means none yet)
Show-Splash 2 6 'Waiting for the network ...'
$ip = 'not found'; $gw = ''
$netStart = Get-Date
$until = $netStart.AddSeconds($WaitForIpSeconds)
do {
    $nics = @(Get-Safe { Get-CimInstance Win32_NetworkAdapterConfiguration -Filter 'IPEnabled=TRUE' } @())
    $v4 = @($nics | ForEach-Object { $n = $_; $n.IPAddress | Where-Object { $_ -match '^\d+\.\d+\.\d+\.\d+$' -and $_ -notmatch '^169\.254\.' } |
            ForEach-Object { [pscustomobject]@{ Ip = $_; Gw = (@($n.DefaultIPGateway) | Where-Object { $_ -match '^\d+\.' } | Select-Object -First 1) } } })
    if ($v4.Count) { $ip = @($v4.Ip | Select-Object -First 3); $gw = (@($v4.Gw | Where-Object { $_ }) | Select-Object -First 1); break }
    Show-Splash 2 6 ('Waiting for the network ... ({0} s)' -f [int]((Get-Date) - $netStart).TotalSeconds)
    Start-Sleep -Seconds 2
} while ((Get-Date) -lt $until)

$tail = $null
$ts = @('X:\Program Files\Tailscale\tailscale.exe') | Where-Object { Test-Path $_ } | Select-Object -First 1
if ($ts) { $tail = Get-Safe { (& $ts ip -4 2>$null | Select-Object -First 1).Trim() } }

Show-Splash 3 6 'Scanning disks and BitLocker ...'
$stick = 'not found'
# 300: the panel's rule (Find-Stick in ianitor-menu.ps1): \ianitorpe\stick.id or \w11ppi\stick.id; never X: or a
# network drive; C: last
$drives = @(); try { $drives = @([System.IO.DriveInfo]::GetDrives()) } catch { }
foreach ($d in (@($drives | Where-Object { $_.Name -notlike 'C*' }) + @($drives | Where-Object { $_.Name -like 'C*' }))) {
    try {
        $l = $d.Name.Substring(0, 1).ToUpper()
        if ($l -eq 'X' -or $d.DriveType -eq [System.IO.DriveType]::Network -or -not $d.IsReady) { continue }
        if ([System.IO.File]::Exists($d.Name + 'ianitorpe\stick.id') -or [System.IO.File]::Exists($d.Name + 'w11ppi\stick.id')) { $stick = $l + ':'; break }
    } catch { }
}

# BitLocker per volume (WinPE-SecureStartup provides the class); keyed by drive letter
$bl = @{}
foreach ($v in @(Get-Safe { Get-CimInstance -Namespace 'root\cimv2\Security\MicrosoftVolumeEncryption' -ClassName Win32_EncryptableVolume -ErrorAction Stop } @())) {
    $state = Get-Safe {
        $lock = (Invoke-CimMethod -InputObject $v -MethodName GetLockStatus).LockStatus
        if ($lock -eq 1) { 'BitLocker locked' } elseif ($v.ProtectionStatus -eq 1) { 'BitLocker unlocked' } elseif ($v.ConversionStatus -gt 0) { 'BitLocker (protection off)' } else { '' }
    } ''
    if ($v.DriveLetter) { $bl[$v.DriveLetter.ToUpper()] = $state }
}

# disks: every fixed volume with a letter except X: and the stick
$disks = @()
foreach ($d in @(Get-Safe { Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' } @())) {
    $letter = $d.DeviceID.ToUpper()
    if ($letter -eq 'X:' -or $letter -eq $stick) { continue }
    $fs = if ($d.FileSystem) { $d.FileSystem } else { 'no file system' }
    $size = if ($d.Size) { Format-Size $d.Size } else { '' }
    $free = if ($d.Size -and $null -ne $d.FreeSpace) { (Format-Size $d.FreeSpace) + ' free' } else { '' }   # 2485A (9 Dec 2026)
    $disks += (@($letter, $size, $fs, $free, $bl[$letter]) | Where-Object { $_ }) -join '  '
}
foreach ($k in $bl.Keys) { if ($bl[$k] -eq 'BitLocker locked' -and -not ($disks -match "^$([regex]::Escape($k))")) { $disks += "$k  BitLocker locked" } }
# and the disks with no drive letter at all: a blank disk, or one whose partitions this system cannot read. The stick
# LiberNT starts from has no letter either; the stand-in (Get-Disk on LiberNT) knows it.
$startStick = ''
$standIn = Join-Path $Dir 'IanitorStorageStandIn.ps1'
if (Test-Path -LiteralPath $standIn) { try { . $standIn } catch { Write-NotaeLog ('IanitorStorageStandIn.ps1 did not load: ' + $_.Exception.Message) } }
$lettered = @(Get-Safe { Get-Partition -ErrorAction Stop | Where-Object { [int][char]$_.DriveLetter } | ForEach-Object { $_.DiskNumber } } @())
foreach ($d in @(Get-Safe { Get-Disk -ErrorAction Stop | Sort-Object Number } @())) {
    if ($d.IsLiberNtStick) { $startStick = "$($d.FriendlyName)  (no drive letter)" }
    elseif ($d.Number -notin $lettered) { $disks += "Disk $($d.Number)  $(Format-Size $d.Size)  $($d.FriendlyName)  no drive letter" }
}
if (-not $disks.Count) { $disks = @('not found') }

Show-Splash 4 6 'Looking for installed Windows ...'
# installed Windows: read each volume's offline SOFTWARE (edition, version) and SYSTEM (computer name) hives, read-only
$windows = @(); $pcName = $null; $n = 0
# 265: read the hive FILES with Ianitor's read-only reader (IanitorHive.ps1, beside the own tools), so nothing is mounted
# and no hive log is replayed into a Windows that may be hibernated (Fast startup). reg load is the fallback only when
# the reader is missing from this build.
$hiveReader = Join-Path $Dir 'IanitorHive.ps1'
$useReader = $false
if (Test-Path -LiteralPath $hiveReader) {
    try { . $hiveReader; $useReader = [bool](Get-Command Open-IhHive -ErrorAction SilentlyContinue) } catch { Write-NotaeLog ('IanitorHive.ps1 did not load: ' + $_.Exception.Message) }
}
Write-NotaeLog $(if ($useReader) { "installed Windows: read with $hiveReader (read-only)" } else { 'installed Windows: no hive reader; reg load (old way)' })
function Read-NotaeWindows([string]$Letter) {
    # @{ Desc; PcName } of the Windows on $Letter, read with the read-only reader; values that cannot be read stay $null
    $r = @{ Desc = $null; PcName = $null }
    try {
        $h = Open-IhHive "$Letter\Windows\System32\config\SOFTWARE"
        $k = Get-IhKey $h 'Microsoft\Windows NT\CurrentVersion'
        if ($null -ne $k) {
            $name = [string](Get-IhValue $h $k 'ProductName')
            $buildNo = 0; [void][int]::TryParse([string](Get-IhValue $h $k 'CurrentBuild'), [ref]$buildNo)
            if ($buildNo -ge 22000) { $name = $name -replace 'Windows 10', 'Windows 11' }   # Windows 11 still says 10 here
            if ($name) { $r.Desc = ("{0} {1} on {2}" -f $name, [string](Get-IhValue $h $k 'DisplayVersion'), $Letter).Trim() }
        }
        $h = $null
    } catch { Write-NotaeLog ("SOFTWARE on {0}: {1}" -f $Letter, $_.Exception.Message) }
    $sy = "$Letter\Windows\System32\config\SYSTEM"
    if (Test-Path -LiteralPath $sy) {
        try {
            $h = Open-IhHive $sy
            $setNo = 1      # (not $cs: that name holds Win32_ComputerSystem at script level)
            $sel = Get-IhKey $h 'Select'
            if ($null -ne $sel) { $c = Get-IhValue $h $sel 'Current'; if ($c) { $setNo = [int]$c } }
            $k = Get-IhKey $h ('ControlSet{0:000}\Control\ComputerName\ComputerName' -f $setNo)
            if ($null -ne $k) { $r.PcName = [string](Get-IhValue $h $k 'ComputerName') }
            $h = $null
        } catch { Write-NotaeLog ("SYSTEM on {0}: {1}" -f $Letter, $_.Exception.Message) }
    }
    [gc]::Collect()     # a SOFTWARE hive is read whole into memory; give it back before the next Windows
    return $r
}
foreach ($d in @(Get-Safe { Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' } @())) {
    $letter = $d.DeviceID.ToUpper()
    if ($letter -eq 'X:') { continue }
    $sw = "$letter\Windows\System32\config\SOFTWARE"
    if (-not (Test-Path $sw -ErrorAction SilentlyContinue)) { continue }
    $n++; $key = "Ianitor$n"
    $desc = "Windows on $letter"
    if ($useReader) {
        $rw = Read-NotaeWindows $letter
        if ($rw.Desc) { $desc = $rw.Desc }
        if (-not $pcName -and $rw.PcName) { $pcName = $rw.PcName }
        $windows += $desc
        continue
    }
    & reg.exe load "HKLM\$($key)S" $sw 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0) {
        $p = Get-Safe { Get-ItemProperty "HKLM:\$($key)S\Microsoft\Windows NT\CurrentVersion" } $null
        if ($p) {
            $name = $p.ProductName
            if ([int]$p.CurrentBuild -ge 22000) { $name = $name -replace 'Windows 10', 'Windows 11' }   # Windows 11 still says 10 here
            $desc = ("{0} {1} on {2}" -f $name, $p.DisplayVersion, $letter).Trim()
        }
        [gc]::Collect(); & reg.exe unload "HKLM\$($key)S" 2>$null | Out-Null
    }
    if (-not $pcName -and (Test-Path "$letter\Windows\System32\config\SYSTEM")) {
        & reg.exe load "HKLM\$($key)Y" "$letter\Windows\System32\config\SYSTEM" 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0) {
            $pcName = Get-Safe { (Get-ItemProperty "HKLM:\$($key)Y\ControlSet001\Control\ComputerName\ComputerName").ComputerName } $null
            [gc]::Collect(); & reg.exe unload "HKLM\$($key)Y" 2>$null | Out-Null
        }
    }
    $windows += $desc
}
if (-not $windows.Count) { $windows = @('not found (the disk may be locked)') }
if (-not $pcName) { $pcName = 'not found (no readable Windows)' }

# the name from the registry: LiberNT's Win32_Processor has the board maker's text instead
$cpu = Get-Safe { $p = @(Get-CimInstance Win32_Processor); "{0}, {1} cores" -f ((Get-ItemProperty 'HKLM:\HARDWARE\DESCRIPTION\System\CentralProcessor\0' -Name ProcessorNameString).ProcessorNameString -replace '\((R|TM)\)', '' -replace '\s+', ' ').Trim(), ($p | Measure-Object NumberOfCores -Sum).Sum }
$ram = Get-Safe { Format-Size $cs.TotalPhysicalMemory }
$fw = Get-Safe { Get-IanitorFirmwareType }
$sb = Get-Safe {
    $s = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State' -ErrorAction Stop).UEFISecureBootEnabled
    if ($s -eq 1) { 'Secure Boot on' } else { 'Secure Boot off' }
} ''
$firmware = (@($fw, $sb) | Where-Object { $_ -and $_ -ne 'unknown' }) -join ', '
if (-not $firmware) { $firmware = 'unknown' }
$build = $buildLine     # read once for the splash header, reused here for the desktop's build line

$facts = [Collections.Generic.List[object]]::new()
# 256: dev files from the stick replaced baked scripts at this boot; first, in amber, so it is never missed
if ($OverrideFile -and (Test-Path -LiteralPath $OverrideFile)) {
    $ov = @(Get-Safe { Get-Content -LiteralPath $OverrideFile } @())
    if ($ov.Count) { $facts.Add(@('Override', ("{1} test {2} from {0}" -f $ov[0], ($ov.Count - 1), $(if (($ov.Count - 1) -eq 1) { 'file' } else { 'files' })), 'amber')) }
}
$facts.Add(@('PC', $pcName))
$facts.Add(@('Model', $("$maker $model" + $(if ($serial) { "  $([char]0x00B7)  serial $serial" }))))
$ips = @($ip)
for ($i = 0; $i -lt $ips.Count; $i++) { $facts.Add(@($(if ($i -eq 0) { 'IP' } else { '' }), $ips[$i])) }
if ($gw) { $facts.Add(@('Gateway', $gw)) }
if ($tail) { $facts.Add(@('Tailscale', $tail)) }
$facts.Add(@('Stick', $(if ($stick -eq 'not found' -and $startStick) { $startStick } else { $stick })))
for ($i = 0; $i -lt $disks.Count; $i++) { $facts.Add(@($(if ($i -eq 0) { 'Disks' } else { '' }), $disks[$i])) }
for ($i = 0; $i -lt $windows.Count; $i++) { $facts.Add(@($(if ($i -eq 0) { 'Windows' } else { '' }), $windows[$i])) }
$facts.Add(@('CPU', $cpu))
$facts.Add(@('RAM', $ram))
$facts.Add(@('Firmware', $firmware))

# ---- drawing ----------------------------------------------------------------------------------------------------
Show-Splash 5 6 'Drawing the desktop ...'
# theme (2460): read now, not at the start of the script
$NotaeTheme = 'dark'
$themeFile = @((Join-Path $Dir 'IanitorTheme.ps1'), (Join-Path $PSScriptRoot '..\..\owntools\IanitorTheme.ps1')) |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if ($themeFile) { try { . $themeFile; if ($IanitorThemeName -eq 'light') { $NotaeTheme = 'light' } } catch { } }
elseif ([string]$env:IANITOR_THEME -match '^\s*light\s*$') { $NotaeTheme = 'light' }
$bgName = 'background'
if ($NotaeTheme -eq 'light') {
    $lightBg = Join-Path (Split-Path $Background) 'background-light.png'
    if (Test-Path -LiteralPath $lightBg) { $Background = $lightBg; $bgName = 'background-light' } else { $NotaeTheme = 'dark' }
}
if (-not $Width -or -not $Height) {
    try { $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds; $Width = $b.Width; $Height = $b.Height } catch { }
}
if (-not $Width -or -not $Height) {
    $vc = Get-Safe { @(Get-CimInstance Win32_VideoController | Where-Object CurrentHorizontalResolution)[0] } $null
    if ($vc) { $Width = [int]$vc.CurrentHorizontalResolution; $Height = [int]$vc.CurrentVerticalResolution }
}
if (-not $Width -or -not $Height) { $Width = 1920; $Height = 1080 }
$big = Join-Path (Split-Path $Background) ($bgName + '-2560.png')
$src = if ($Height -gt 1200 -and (Test-Path $big)) { $big } else { $Background }
$bg = [System.Drawing.Image]::FromFile($src)
$canvas = New-Object System.Drawing.Bitmap $Width, $Height
$g = [System.Drawing.Graphics]::FromImage($canvas)
$g.InterpolationMode = 'HighQualityBicubic'; $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'AntiAliasGridFit'
# fill the screen, cropping the middle (9C: everything that matters is inside the 4:3 middle)
$k = [Math]::Max($Width / $bg.Width, $Height / $bg.Height)
$dw = $bg.Width * $k; $dh = $bg.Height * $k
$g.DrawImage($bg, [single](($Width - $dw) / 2), [single](($Height - $dh) / 2), [single]$dw, [single]$dh)
$bg.Dispose()

$pfc = New-Object System.Drawing.Text.PrivateFontCollection
$cal = Join-Path $FontDir 'calibri.ttf'
if (Test-Path $cal) { $pfc.AddFontFile($cal) }
$family = if ($pfc.Families.Count) { $pfc.Families[0] } else { New-Object System.Drawing.FontFamily 'Segoe UI' }
$mono = Get-Safe { New-Object System.Drawing.FontFamily 'Consolas' } (New-Object System.Drawing.FontFamily 'Lucida Console')
$s = $Height / 1080.0
$px = [System.Drawing.GraphicsUnit]::Pixel
function New-Font($fam, [double]$size) { New-Object System.Drawing.Font $fam, ([single]($size * $s)), ([System.Drawing.FontStyle]::Regular), $px }
function New-Brush([int]$r, [int]$gg, [int]$b) { New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb($r, $gg, $b)) }
if ($NotaeTheme -eq 'light') {
    # Ianitor Light's text colours, a step darker for the pale wall: text #1D2330, gold #8A6410
    $TEXT = New-Brush 29 35 48; $AMBER = New-Brush 138 100 16; $GREY = New-Brush 78 85 102; $DIM = New-Brush 106 114 132
} else {
    $TEXT = New-Brush 236 235 230; $AMBER = New-Brush 232 163 61; $GREY = New-Brush 154 163 178; $DIM = New-Brush 95 104 120
}

# the text block starts inside the 4:3 middle; on a narrow screen that middle is the whole width
$x = [single]([Math]::Max($Width * 0.155, ($Width - $Height * 4 / 3) / 2 + $Height * 0.06))
# 0.105 (was 0.17; Erlend 2 Dec 2026): the build line ends level with the foot of the doorway frame (VM 1024x768:
# one IP, two disks)
$y = [single]($Height * 0.105)
# The menu is open at the start and is as wide as the screen is high. On a wide screen everything stands in a column to
# the right of it, so the facts can be read beside the menu; a 4:3 screen has no room there and shows them under it.
$column = [single]($Width - $x - $Height - 16 * $s)
$beside = $column -ge 0.3 * $Height
if ($beside) { $x += $Height; $y = [single]($Height * 0.07) }
$left = $x
$fName = New-Font $family $(if ($beside) { 44 } else { 78 })
foreach ($ch in 'IanitorPE'.ToCharArray()) {   # the boot image's name as written (Erlend, 2 Dec 2026: IanitorPE, not IANITOR)
    $g.DrawString([string]$ch, $fName, $TEXT, $x, $y)
    $x += $g.MeasureString([string]$ch, $fName, [System.Drawing.PointF]::new(0, 0), [System.Drawing.StringFormat]::GenericTypographic).Width + $(if ($beside) { 6 } else { 16 }) * $s
}
$x = $left
$y += [single]($(if ($beside) { 60 } else { 100 }) * $s)
$notes = @('Drive X: is erased at restart.', ('Save your files to {0} or a network drive.' -f $(if ($stick -eq 'not found') { 'a USB disk' } else { 'the stick' })))
if ($beside) {
    function Add-Text([string]$Text, $Font, $Brush, [double]$Gap) {
        # wrapped in the column; the next text starts below it
        $h = $g.MeasureString($Text, $Font, [int]$column).Height
        $g.DrawString($Text, $Font, $Brush, [System.Drawing.RectangleF]::new($x, $y, $column, $h + 1))
        $script:y = [single]($y + $h + $Gap * $s)
    }
    Add-Text "Rescue system  $([char]0x00B7)  runs in memory" (New-Font $family 22) $AMBER 4
    foreach ($line in $notes) { Add-Text $line (New-Font $family 18) $GREY 0 }
    $y += [single](14 * $s)
    $fLabel = New-Font $family 16; $fValue = New-Font $family 19
    foreach ($f in $facts) {
        if ($y -gt $Height * 0.82) { Add-Text '...' $fValue $GREY 0; break }
        $hot = ($f.Count -gt 2 -and $f[2] -eq 'amber')
        if ($f[0]) { $y += [single](6 * $s); Add-Text $f[0] $fLabel $(if ($hot) { $AMBER } else { $GREY }) -2 }
        Add-Text $f[1] $fValue $(if ($hot) { $AMBER } else { $TEXT }) 0
    }
    $y += [single](10 * $s)
    Add-Text $build (New-Font $family 15) $GREY 0
} else {
    $g.DrawString("Rescue system  $([char]0x00B7)  runs in memory", (New-Font $family 34), $AMBER, $x, $y); $y += [single](48 * $s)
    foreach ($line in $notes) {
        $g.DrawString($line, (New-Font $family 26), $GREY, $x, $y); $y += [single](34 * $s)
    }
    $y += [single](30 * $s)
    $fMono = New-Font $mono 22
    $stop = $Height * 0.78                                    # keep clear of the build line and the dock
    $right = [single]($Width * 0.548 - $x - 150 * $s)         # the values end before the door's frame
    foreach ($f in $facts) {
        if ($y -gt $stop - 30 * $s) { $g.DrawString('...', $fMono, $DIM, $x, $y); break }
        $hot = ($f.Count -gt 2 -and $f[2] -eq 'amber')
        $g.DrawString($f[0], $fMono, $(if ($hot) { $AMBER } else { $DIM }), $x, $y)
        $rect = New-Object System.Drawing.RectangleF ([single]($x + 150 * $s)), $y, $right, ([single](30 * $s))
        $fmt = New-Object System.Drawing.StringFormat; $fmt.Trimming = 'EllipsisCharacter'; $fmt.FormatFlags = 'NoWrap'
        $g.DrawString($f[1], $fMono, $(if ($hot) { $AMBER } else { $GREY }), $rect, $fmt)
        $y += [single](30 * $s)
    }
    # the build line right under the facts: the menu strip sits above Cairo's dock, from about 0.82 of the height
    $g.DrawString($build, (New-Font $family 20), $DIM, $x, [single][Math]::Min($y + 10 * $s, $Height * 0.80))
}
$g.Dispose()
New-Item -ItemType Directory -Force -Path (Split-Path $Out) | Out-Null
$canvas.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png)
# Windows' own wallpaper too (a BMP), so the picture shows even when Cairo draws no desktop (first VM run, 28 Nov).
# Only inside WinPE, or with -SetWallpaper: on a normal PC this would change that PC's wallpaper. SystemParametersInfo
# is bound with Reflection.Emit, not Add-Type with C# source, which needs a C# compiler WinPE-NetFX may not have.
# A new name each time: Roda shows a file it has read before from memory, and can hold it open, so it can't be written over.
$bmp = [IO.Path]::ChangeExtension($Out, '.' + (Get-Date).Ticks + '.bmp')
Remove-Item -Path ([IO.Path]::ChangeExtension($Out, '.*.bmp')) -ErrorAction SilentlyContinue
$canvas.Save($bmp, [System.Drawing.Imaging.ImageFormat]::Bmp)
$canvas.Dispose()
# the panel draws the desktop again when the PC's addresses are no longer these (Wi-Fi is joined after the start)
Set-Content -LiteralPath ([IO.Path]::ChangeExtension($Out, '.ip')) -Value ((@($v4.Ip) | Sort-Object) -join ' ') -Encoding ASCII
Write-NotaeLog "desktop drawn: $Out ($Width x $Height)"
$isLive = $(try { [bool](Test-IanitorWinLiveSystem) } catch { $false })
if ($isLive -or $SetWallpaper) {
    try {
        $spi = Get-SpiMethod
        # 20 = SPI_SETDESKWALLPAPER; 3 = SPIF_UPDATEINIFILE | SPIF_SENDWININICHANGE
        $ok = $spi.Invoke($null, @([uint32]20, [uint32]0, [string]$bmp, [uint32]3))
        Write-NotaeLog "Windows wallpaper set to $bmp ($ok)"
    } catch { Write-NotaeLog ('Windows wallpaper not set: ' + $_.Exception.Message) }
}
Show-Splash 6 6 'Ready.'
