# PURE LIBRARY - dot-source this (defines functions, runs no UI). The window is ianitor-hardware.ps1.
#
# IanitorHardware.ps1 - the data side of Ianitor's Hardware tool (decision 201A, 1 Dec 2026; Erlend's mockups
# of 1 Dec, kept with the LibreHW feature records). Summary and component pages need NO driver: everything here
# comes from WMI/CIM (incl. SMBIOS through Win32_*), the Storage API and the registry. Live sensors come from
# IanitorLhm.ps1 / IanitorSensors.ps1 (LibreHardwareMonitorLib + PawnIO, ACPI thermal zones); this file only reads
# what they already give.
#
# Every reader is best-effort: a class that is missing in the PE (or on a VM) gives $null fields, never an error.
# Get-HwModel returns one plain object; Get-HwSampleModel returns the same shape with sample values (for -RenderPng
# on a machine where real data is missing; the window says so on the render).
#
# ASCII only.

$script:HwIc = [System.Globalization.CultureInfo]::InvariantCulture

function Get-HwCim {
    param([string]$Class, [string]$Namespace = 'root/cimv2', [string]$Filter)
    try {
        if ($Filter) { return @(Get-CimInstance -Namespace $Namespace -ClassName $Class -Filter $Filter -ErrorAction Stop -OperationTimeoutSec 10) }
        return @(Get-CimInstance -Namespace $Namespace -ClassName $Class -ErrorAction Stop -OperationTimeoutSec 10)
    } catch { return @() }
}

function Get-HwClean([string]$S) {
    # SMBIOS strings full of filler ("To be filled by O.E.M.", "Default string", "System Product Name") -> $null
    if (-not $S) { return $null }
    $t = ($S -replace '\((R|TM|C)\)', '' -replace '\s+', ' ').Trim()
    if ($t -match '^(To be filled.*|Default string|System (manufacturer|Product Name|Version)|(System )?Serial Number|Not Applicable|None|N/A|0+|x+|Unknown|INVALID)$') { return $null }
    return $t
}

function Format-HwBytes {
    param([double]$Bytes, [switch]$Binary)
    # disks in decimal units (as printed on the box), memory in binary units (16 GB stick = 16 GiB)
    if ($Bytes -le 0) { return '-' }
    $k = 1000.0; if ($Binary) { $k = 1024.0 }
    $u = @('B', 'KB', 'MB', 'GB', 'TB'); $i = 0; $v = $Bytes
    while ($v -ge $k -and $i -lt 4) { $v = $v / $k; $i++ }
    if ($v -ge 100 -or $i -le 1) { return [string]::Format($script:HwIc, '{0:0} {1}', $v, $u[$i]) }
    if ([Math]::Abs($v - [Math]::Round($v)) -lt 0.05) { return [string]::Format($script:HwIc, '{0:0} {1}', $v, $u[$i]) }
    return [string]::Format($script:HwIc, '{0:0.#} {1}', $v, $u[$i])
}

function Format-HwMhz {
    param($Mhz)
    if ($null -eq $Mhz -or [double]$Mhz -le 0) { return '-' }
    if ([double]$Mhz -ge 1000) { return [string]::Format($script:HwIc, '{0:0.0#} GHz', ([double]$Mhz / 1000.0)) }
    return [string]::Format($script:HwIc, '{0:0} MHz', [double]$Mhz)
}

function Format-HwTemp {
    param($C)
    if ($null -eq $C) { return '' }
    return [string]::Format($script:HwIc, '{0:0} C', [double]$C)
}

# ---------------------------------------------------------------------------
# Windows found on the disks, and what is running
# ---------------------------------------------------------------------------

function Get-HwWindowsName {
    # name + version of a Windows from its CurrentVersion values (a hashtable/map with ProductName, DisplayVersion,
    # CurrentBuild(Number)). ProductName still says "Windows 10" on Windows 11; the build number decides.
    param($V)
    if (-not $V) { return $null }
    $name = [string]$V['ProductName']; $build = 0
    foreach ($k in 'CurrentBuildNumber', 'CurrentBuild') { if ($V[$k]) { [void][int]::TryParse([string]$V[$k], [ref]$build); if ($build) { break } } }
    if ($build -ge 22000 -and $name -match 'Windows 10') { $name = $name -replace 'Windows 10', 'Windows 11' }
    $ver = [string]$V['DisplayVersion']; if (-not $ver) { $ver = [string]$V['ReleaseId'] }
    $out = $name
    if ($ver) { $out += ' ' + $ver }
    if ($build) { $out += ' (build ' + $build + ')' }
    return $out
}

function Get-HwWindowsFound {
    # every Windows on a fixed drive other than the PE's X: -> @( @{ Drive; Name } ). The running Windows is read from
    # the live registry (its hive file is locked); any other one from its SOFTWARE hive file through IanitorHive.ps1
    # (read-only, nothing mounted), with ntoskrnl.exe's version as the fallback.
    $out = @()
    $sysDrive = ''; try { $sysDrive = ($env:SystemDrive).TrimEnd('\').ToUpper() } catch {}
    $roots = @()
    try { $roots = @(Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue | ForEach-Object { $_.Root }) } catch {}
    foreach ($r in $roots) {
        if (-not $r -or $r -like 'X:*') { continue }
        $drive = $r.TrimEnd('\').ToUpper()
        $hive = Join-Path $r 'Windows\System32\config\SOFTWARE'
        # [IO.File]::Exists, not Test-Path: Test-Path throws "access denied" on the running Windows' locked hive
        $there = $false; try { $there = [IO.File]::Exists($hive) -or [IO.File]::Exists((Join-Path $r 'Windows\System32\ntoskrnl.exe')) } catch {}
        if (-not $there) { continue }
        $name = $null
        if ($drive -eq $sysDrive -and -not (Test-HwInPe)) {
            try {
                $p = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
                $m = @{}; foreach ($k in 'ProductName', 'DisplayVersion', 'ReleaseId', 'CurrentBuildNumber', 'CurrentBuild') { $m[$k] = $p.$k }
                $name = Get-HwWindowsName $m
            } catch {}
        } elseif (Get-Command Open-IhHive -ErrorAction SilentlyContinue) {
            try {
                if ((New-Object IO.FileInfo $hive).Length -lt 400MB) {
                    $h = Open-IhHive $hive
                    $k = Get-IhKey $h 'Microsoft\Windows NT\CurrentVersion'
                    if ($null -ne $k) { $name = Get-HwWindowsName (Get-IhValueMap $h $k) }
                    $h = $null
                }
            } catch {}
        }
        if (-not $name) {
            try {
                $vi = (Get-Item -LiteralPath (Join-Path $r 'Windows\System32\ntoskrnl.exe') -ErrorAction Stop).VersionInfo
                $b = [int]$vi.FileBuildPart
                $fam = 'Windows'; if ($b -ge 22000) { $fam = 'Windows 11' } elseif ($b -ge 10240) { $fam = 'Windows 10' }
                $name = $fam + ' (build ' + $b + ')'
            } catch { $name = 'Windows (version not readable)' }
        }
        $out += [pscustomobject]@{ Drive = $drive; Name = $name }
    }
    return $out
}

function Test-HwInPe {
    if (-not (Get-Command Test-IanitorWinLiveSystem -ErrorAction SilentlyContinue)) {
        $liveMod = Join-Path $PSScriptRoot 'IanitorLive.ps1'
        if (Test-Path -LiteralPath $liveMod) { try { . $liveMod } catch { } }
    }
    try { return [bool](Test-IanitorWinLiveSystem) } catch { return $false }
}

function Get-HwRunning {
    if (Test-HwInPe) {
        return 'IanitorPE'
    }
    $os = Get-HwCim Win32_OperatingSystem | Select-Object -First 1
    if ($os) { return ([string]$os.Caption + ' (build ' + [string]$os.BuildNumber + ')').Trim() }
    return 'Windows'
}

# ---------------------------------------------------------------------------
# Components (no driver)
# ---------------------------------------------------------------------------

function Get-HwCpu {
    $p = Get-HwCim Win32_Processor
    if ($p.Count -eq 0) { return $null }
    $f = $p[0]
    $cores = 0; $threads = 0
    foreach ($x in $p) { $cores += [int]$x.NumberOfCores; $threads += [int]$x.NumberOfLogicalProcessors }
    if ($threads -le 0) { $threads = [Environment]::ProcessorCount }
    $name = Get-HwClean ([string]$f.Name); if (-not $name) { $name = 'Processor' }
    $name = $name -replace '\((R|TM)\)', '' -replace '\s+CPU\s+@.*$', '' -replace '\s+', ' '
    $sock = Get-HwClean ([string]$f.SocketDesignation)
    $virt = $null; try { if ($null -ne $f.VirtualizationFirmwareEnabled) { $virt = [bool]$f.VirtualizationFirmwareEnabled } } catch {}
    # with a hypervisor running (Hyper-V on, or inside a VM) Windows reports the firmware switch as off: say so instead
    try { $cs = Get-HwCim Win32_ComputerSystem | Select-Object -First 1; if ($cs -and $cs.HypervisorPresent) { $virt = 'hv' } } catch {}
    return [pscustomobject]@{
        Name = $name.Trim(); Maker = Get-HwClean ([string]$f.Manufacturer)
        Sockets = $p.Count; Cores = $cores; Threads = $threads
        BaseMhz = [int]$f.MaxClockSpeed; MaxMhz = $null      # the top boost clock comes from the sensors when they run
        L2KB = [int]$f.L2CacheSize; L3KB = [int]$f.L3CacheSize
        Socket = $sock; Virt = $virt
    }
}

function Get-HwMemType([int]$Smbios, [int]$Legacy) {
    switch ($Smbios) {
        18 { return 'DDR' } 19 { return 'DDR2' } 20 { return 'DDR2' } 24 { return 'DDR3' } 26 { return 'DDR4' }
        27 { return 'LPDDR' } 28 { return 'LPDDR2' } 29 { return 'LPDDR3' } 30 { return 'LPDDR4' } 34 { return 'DDR5' }
        35 { return 'LPDDR5' }
    }
    switch ($Legacy) { 20 { return 'DDR' } 21 { return 'DDR2' } 24 { return 'DDR3' } 26 { return 'DDR4' } }
    return $null
}

function Get-HwMemory {
    $sticks = @()
    foreach ($m in (Get-HwCim Win32_PhysicalMemory)) {
        $type = Get-HwMemType ([int]$m.SMBIOSMemoryType) ([int]$m.MemoryType)
        $spd = [int]$m.ConfiguredClockSpeed; if ($spd -le 0) { $spd = [int]$m.Speed }
        $ff = switch ([int]$m.FormFactor) { 8 { 'DIMM' } 12 { 'SO-DIMM' } 0 { $null } default { $null } }
        $sticks += [pscustomobject]@{
            Slot = (Get-HwClean ([string]$m.DeviceLocator)); Bank = (Get-HwClean ([string]$m.BankLabel))
            Bytes = [double]$m.Capacity; Type = $type; Speed = $spd; Form = $ff
            Maker = (Get-HwClean ([string]$m.Manufacturer)); Part = (Get-HwClean ([string]$m.PartNumber))
        }
    }
    $slots = 0; $maxB = 0
    foreach ($a in (Get-HwCim Win32_PhysicalMemoryArray)) {
        if ([int]$a.Use -eq 3 -or [int]$a.Use -eq 0) { $slots += [int]$a.MemoryDevices; $mx = [double]$a.MaxCapacityEx; if ($mx -le 0) { $mx = [double]$a.MaxCapacity }; $maxB += $mx * 1024 }
    }
    $total = 0.0; foreach ($s in $sticks) { $total += $s.Bytes }
    if ($total -le 0) { $cs = Get-HwCim Win32_ComputerSystem | Select-Object -First 1; if ($cs) { $total = [double]$cs.TotalPhysicalMemory } }
    $types = @($sticks | Where-Object { $_.Type } | ForEach-Object { $_.Type } | Select-Object -Unique)
    $spds = @($sticks | Where-Object { $_.Speed -gt 0 } | ForEach-Object { $_.Speed } | Sort-Object | Select-Object -First 1)
    return [pscustomobject]@{
        TotalBytes = $total; Sticks = $sticks; SlotsUsed = $sticks.Count; Slots = $slots; MaxBytes = $maxB
        Type = ($types -join '/'); Speed = $(if ($spds.Count) { [int]$spds[0] } else { 0 })
    }
}

function Get-HwBoard {
    $cs = Get-HwCim Win32_ComputerSystem | Select-Object -First 1
    $csp = Get-HwCim Win32_ComputerSystemProduct | Select-Object -First 1
    $bb = Get-HwCim Win32_BaseBoard | Select-Object -First 1
    $bios = Get-HwCim Win32_BIOS | Select-Object -First 1
    $maker = $null; $model = $null; $family = $null
    if ($cs) { $maker = Get-HwClean ([string]$cs.Manufacturer); $model = Get-HwClean ([string]$cs.Model); try { $family = Get-HwClean ([string]$cs.SystemFamily) } catch {} }
    # Lenovo keeps the friendly name ("ThinkPad X1 Carbon Gen 11") in Win32_ComputerSystemProduct.Version
    $friendly = $null; if ($csp) { $friendly = Get-HwClean ([string]$csp.Version) }
    $bdate = $null
    if ($bios -and $bios.ReleaseDate) { try { $bdate = ([datetime]$bios.ReleaseDate).ToString('d MMM yyyy', $script:HwIc) } catch {} }
    $fw = Get-IanitorFirmwareType
    $sb = $null
    try { $sb = ([int](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State' -Name UEFISecureBootEnabled -ErrorAction Stop).UEFISecureBootEnabled -eq 1) } catch {}
    $tpm = $null; $tp = $null
    # the TPM class answers only an elevated / SYSTEM session (the PE is SYSTEM); unelevated it hangs ~5 s, so skip it
    $adm = $false; try { $adm = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) } catch {}
    if ($adm) { $tp = Get-HwCim -Class Win32_Tpm -Namespace 'root/cimv2/Security/MicrosoftTpm' | Select-Object -First 1 }
    if ($tp) {
        $sv = ([string]$tp.SpecVersion -split ',')[0].Trim()
        $tpm = 'TPM ' + $sv; if ($null -ne $tp.IsEnabled_InitialValue -and -not $tp.IsEnabled_InitialValue) { $tpm += ' (off)' }
    }
    return [pscustomobject]@{
        Maker = $maker; Model = $model; Friendly = $friendly; Family = $family
        BoardMaker = $(if ($bb) { Get-HwClean ([string]$bb.Manufacturer) }); BoardProduct = $(if ($bb) { Get-HwClean ([string]$bb.Product) })
        BoardVersion = $(if ($bb) { Get-HwClean ([string]$bb.Version) })
        Serial = $(if ($bios) { Get-HwClean ([string]$bios.SerialNumber) })
        BiosMaker = $(if ($bios) { Get-HwClean ([string]$bios.Manufacturer) }); BiosVersion = $(if ($bios) { Get-HwClean ([string]$bios.SMBIOSBIOSVersion) })
        BiosDate = $bdate; Firmware = $fw; SecureBoot = $sb; Tpm = $tpm
    }
}

function Get-HwGraphics {
    $gpus = @()
    foreach ($v in (Get-HwCim Win32_VideoController)) {
        $ram = [double]$v.AdapterRAM; if ($ram -lt 0) { $ram = $ram + 4294967296.0 }
        $dd = $null; if ($v.DriverDate) { try { $dd = ([datetime]$v.DriverDate).ToString('d MMM yyyy', $script:HwIc) } catch {} }
        $gpus += [pscustomobject]@{
            Name = (Get-HwClean ([string]$v.Name)); Maker = (Get-HwClean ([string]$v.AdapterCompatibility))
            VramBytes = $ram; Driver = (Get-HwClean ([string]$v.DriverVersion)); DriverDate = $dd
            Mode = $(if ($v.CurrentHorizontalResolution) { [string]$v.CurrentHorizontalResolution + ' x ' + [string]$v.CurrentVerticalResolution } else { $null })
            Hz = [int]$v.CurrentRefreshRate
        }
    }
    $disp = @()
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
        $i = 1
        foreach ($s in [System.Windows.Forms.Screen]::AllScreens) {
            $disp += [pscustomobject]@{ Name = ('Display ' + $i); W = $s.Bounds.Width; H = $s.Bounds.Height; Primary = [bool]$s.Primary }
            $i++
        }
    } catch {}
    return [pscustomobject]@{ Gpus = $gpus; Displays = $disp }
}

function ConvertFrom-HwBattery([byte[]]$Info, [string]$Name, [string]$Maker) {
    # BATTERY_INFORMATION -> one battery, or $null when it is not the PC's own (a UPS). 0 and 0xFFFFFFFF = not known
    $caps = [BitConverter]::ToUInt32($Info, 0)
    if (-not ($caps -band 2147483648)) { return $null }   # BATTERY_SYSTEM_BATTERY
    $known = { param($at) $v = [BitConverter]::ToUInt32($Info, $at); if ($v -gt 0 -and $v -ne [uint32]::MaxValue) { [double]$v } }
    $new = & $known 12; $full = & $known 16; $wear = $null
    if ($new -and $full) { $wear = [int][Math]::Round([Math]::Max(0, 100.0 * (1 - $full / $new))) }
    $relative = [bool]($caps -band 1073741824)            # BATTERY_CAPACITY_RELATIVE: the numbers are not mWh
    return [pscustomobject]@{
        Name = (Get-HwClean $Name); Maker = (Get-HwClean $Maker); WearPct = $wear; Cycles = (& $known 32)
        NewWh = $(if ($new -and -not $relative) { $new / 1000 }); FullWh = $(if ($full -and -not $relative) { $full / 1000 })
    }
}

function Get-HwBatteries {
    # asked from the battery driver itself: Win32_Battery leaves both capacities empty on many laptops
    $class = 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceClasses\{72631e54-78a4-11d0-bcf7-00aa00b7b32a}'
    foreach ($k in @(Get-ChildItem -LiteralPath $class -ErrorAction SilentlyContinue)) {
        $dev = Open-IssDevice ($k.PSChildName -replace '^##\?#', '\\?\')
        if (-not $dev) { continue }   # an old entry: that battery is not in the PC now
        try {
            $tag = Invoke-IssIoctl $dev ([uint32]0x294040) 4 (New-Object byte[] 4)   # IOCTL_BATTERY_QUERY_TAG
            if (-not $tag) { continue }
            $ask = { param([int]$Level, [int]$Size) Invoke-IssIoctl $dev ([uint32]0x294044) $Size ([byte[]]($tag + [BitConverter]::GetBytes($Level) + (New-Object byte[] 4))) }
            $text = { param([int]$Level) $x = & $ask $Level 512; if ($x) { ([Text.Encoding]::Unicode.GetString($x) -split [char]0)[0] } }
            $info = & $ask 0 36
            if ($info) { ConvertFrom-HwBattery $info (& $text 4) (& $text 6) }   # 4 = device name, 6 = maker
        } finally { Close-IssDevice $dev }
    }
}

# the three-letter maker codes monitors use; one that is not here is shown as the code
$script:HwMonitorMakers = @{ ACR = 'Acer'; AOC = 'AOC'; APP = 'Apple'; AUO = 'AU Optronics'; AUS = 'ASUS'; BNQ = 'BenQ'; BOE = 'BOE'; CMN = 'Innolux'
    DEL = 'Dell'; ENC = 'Eizo'; GSM = 'LG'; HPN = 'HP'; HWP = 'HP'; IVM = 'iiyama'; LEN = 'Lenovo'; LGD = 'LG Display'; PHL = 'Philips'
    SAM = 'Samsung'; SDC = 'Samsung Display'; SHP = 'Sharp'; SNY = 'Sony'; VSC = 'ViewSonic' }

function ConvertFrom-HwEdid([byte[]]$Edid, [string]$Name) {
    # the data block every monitor sends (EDID) -> one monitor, or $null. $Name: used when the monitor gives none
    if (-not $Edid -or $Edid.Length -lt 128 -or [BitConverter]::ToString($Edid, 0, 8) -ne '00-FF-FF-FF-FF-FF-FF-00') { return $null }
    $w = $Edid[8] * 256 + $Edid[9]
    $code = -join (10, 5, 0 | ForEach-Object { [char](64 + (($w -shr $_) -band 31)) })
    $text = @{}
    foreach ($at in 54, 72, 90, 108) {
        if ($Edid[$at] -eq 0 -and $Edid[$at + 1] -eq 0) { $text[[int]$Edid[$at + 3]] = Get-HwClean (([Text.Encoding]::ASCII.GetString($Edid, $at + 5, 13) -split [char]10)[0]) }
    }
    $made = $null
    if ($Edid[17]) {
        $made = [string](1990 + $Edid[17])
        if ($Edid[16] -eq 255) { $made += ' (model year)' } elseif ($Edid[16] -ge 1 -and $Edid[16] -le 54) { $made += ', week ' + $Edid[16] }
    }
    return [pscustomobject]@{
        Name = $(if ($text[0xFC]) { $text[0xFC] } else { Get-HwClean $Name })
        Maker = $(if ($script:HwMonitorMakers[$code]) { $script:HwMonitorMakers[$code] } else { $code })
        Serial = $text[0xFF]; Made = $made
    }
}

function Get-HwMonitors {
    # from the registry, not WMI's monitor class; Win32_PnPEntity lists only the monitors that are connected now
    foreach ($d in (Get-HwCim Win32_PnPEntity -Filter "PNPDeviceID LIKE 'DISPLAY\\%'")) {
        $key = 'HKLM:\SYSTEM\CurrentControlSet\Enum\' + $d.PNPDeviceID + '\Device Parameters'
        $edid = $null; try { $edid = [byte[]](Get-ItemProperty -LiteralPath $key -Name EDID -ErrorAction Stop).EDID } catch {}
        ConvertFrom-HwEdid $edid ([string]$d.Name)
    }
}

function Get-HwStickRoot {
    # the stick's data partition root ('E:\'), or $null. 300: Find-IanitorStick (IanitorCommon.ps1) - a builder stick
    # holds \ianitorpe\stick.id, a W11PPI stick \w11ppi\stick.id
    if (Get-Command Find-IanitorStick -ErrorAction SilentlyContinue) {
        try { $s = Find-IanitorStick; if ($s) { return ($s + '\') } } catch { }
        return $null
    }
    try {
        foreach ($r in @(Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue | ForEach-Object { $_.Root })) {
            if (-not $r -or $r -like 'X:*') { continue }
            if ((Test-Path -LiteralPath (Join-Path $r 'ianitorpe\stick.id')) -or (Test-Path -LiteralPath (Join-Path $r 'w11ppi\stick.id'))) { return $r }
        }
    } catch {}
    return $null
}

function Get-HwStorage {
    # one row per physical disk: Storage API health + SMART counters (temperature needs SYSTEM/admin) + its letters
    $out = @()
    $stick = Get-HwStickRoot; $stickDisk = $null
    if ($stick) { try { $stickDisk = [int](Get-Partition -DriveLetter $stick.Substring(0, 1) -ErrorAction Stop).DiskNumber } catch {} }
    $pds = @(); try { $pds = @(Get-PhysicalDisk -ErrorAction Stop) } catch {}
    foreach ($d in ($pds | Sort-Object { [int]$_.DeviceId })) {
        $num = -1; try { $num = [int]$d.DeviceId } catch {}
        $temp = $null; $tmax = $null; $hours = $null; $wear = $null
        try {
            $rc = $d | Get-StorageReliabilityCounter -ErrorAction Stop
            if ($rc) {
                if ($rc.Temperature) { $temp = [int]$rc.Temperature }
                if ($rc.TemperatureMax) { $tmax = [int]$rc.TemperatureMax }
                if ($null -ne $rc.PowerOnHours) { $hours = [int]$rc.PowerOnHours }
                if ($null -ne $rc.Wear) { $wear = [int]$rc.Wear }
            }
        } catch {}
        $letters = @()
        try { $letters = @(Get-Partition -DiskNumber $num -ErrorAction Stop | Where-Object { $_.DriveLetter } | ForEach-Object { [string]$_.DriveLetter + ':' }) } catch {}
        $media = [string]$d.MediaType; $bus = [string]$d.BusType
        $kind = 'Disk'
        if ($bus -eq 'NVMe') { $kind = 'NVMe SSD' } elseif ($media -eq 'SSD') { $kind = 'SSD' } elseif ($media -eq 'HDD') { $kind = 'Hard disk' }
        if ($bus -eq 'USB') { $kind = 'USB ' + $(if ($media -eq 'SSD') { 'SSD' } elseif ($media -eq 'HDD') { 'disk' } else { 'drive' }) }
        $out += [pscustomobject]@{
            Number = $num; Name = (Get-HwClean ([string]$d.FriendlyName)); Kind = $kind; Bus = $bus; Bytes = [double]$d.Size
            Health = [string]$d.HealthStatus; Temp = $temp; TempMax = $tmax; Hours = $hours; Wear = $wear
            Letters = $letters; IsStick = ($null -ne $stickDisk -and $num -eq $stickDisk)
        }
    }
    return $out
}

function Get-HwDeviceIds([string]$Id) {
    # from the registry: LiberNT's Win32_PnPEntity has no HardwareID
    try { return @((Get-ItemProperty -LiteralPath ('HKLM:\SYSTEM\CurrentControlSet\Enum\' + $Id) -Name HardwareID -ErrorAction Stop).HardwareID) } catch { return @() }
}

$script:HwNicMakers = @{ '8086' = 'Intel'; '10EC' = 'Realtek'; '14C3' = 'MediaTek'; '14E4' = 'Broadcom'; '168C' = 'Qualcomm Atheros'
    '1969' = 'Qualcomm Atheros'; '17CB' = 'Qualcomm'; '11AB' = 'Marvell'; '1D6A' = 'Aquantia' }

function Get-HwNetworkNoDriver {
    # the network cards Win32_NetworkAdapter leaves out because their driver is missing or does not start. PCI: by the
    # card's class code (02 = network). USB has no such code for Wi-Fi: by the name the device gives itself.
    # $Known: the PNPDeviceIDs of the cards that do work.
    param([string[]]$Known)
    foreach ($d in (Get-HwCim Win32_PnPEntity)) {
        $id = [string]$d.PNPDeviceID; $name = [string]$d.Name; $kind = 'Network'
        if ($id -notmatch '^(PCI|USB)\\' -or $Known -contains $id) { continue }
        # LiberNT gives no problem code; a card with a driver and code 0 is one Windows does not count as an adapter
        if ($d.Service -and $d.ConfigManagerErrorCode -eq 0 -and $null -ne $d.ConfigManagerErrorCode) { continue }
        if ($id -like 'PCI\*') {
            if ((@(Get-HwDeviceIds $id) -join ' ') -notmatch '&CC_02(\d\d)') { continue }
            if ($Matches[1] -eq '00') { $kind = 'Ethernet' }
            if (-not $name) { $name = 'Network controller' }
            if ($Matches[1] -eq '80' -and -not $d.Service) { $name += ' (usually Wi-Fi)' }
            $maker = $(if ($id -match 'VEN_([0-9A-F]{4})') { $script:HwNicMakers[$Matches[1]] })
            if ($maker -and $name -notmatch $maker) { $name = $maker + ' ' + $name }
        } elseif ($d.Service -or $name -notmatch '802\.11|Wi-?Fi|WLAN|\bLAN\b|\bNIC\b|Ethernet|Network') { continue }
        [pscustomobject]@{
            Name = $name; Kind = $kind; Mac = ''; Connected = $false; Speed = [double]0; Ip = $null
            Problem = $(if ($d.Service) { 'Its driver does not start' } else { 'No driver' }); HardwareId = ($id -split '&SUBSYS|\\[^\\]*$')[0]
        }
    }
}

function Get-HwNetwork {
    $out = @()
    $cfg = @{}
    foreach ($c in (Get-HwCim Win32_NetworkAdapterConfiguration)) { $cfg[[int]$c.Index] = $c }
    $all = @(Get-HwCim Win32_NetworkAdapter)
    foreach ($n in @($all | Where-Object { $_.PhysicalAdapter })) {
        $name = Get-HwClean ([string]$n.Name); if (-not $name) { continue }
        $kind = 'Network'
        if ($name -match 'Wi-?Fi|Wireless|WLAN|802\.11') { $kind = 'Wi-Fi' }
        elseif ($name -match 'Bluetooth') { $kind = 'Bluetooth' }
        elseif ($name -match 'Ethernet|GbE|Gigabit|LAN|Realtek PCIe|Hyper-V Network') { $kind = 'Ethernet' }
        if ($kind -eq 'Bluetooth') { continue }
        if ($name -match 'Virtual|Tunnel|TAP-|VPN|Tailscale|WireGuard|WAN Miniport|Loopback|Kernel Debug') { continue }   # not hardware
        $ip = $null; $ip6 = $null; $gw = $null; $dns = $null; $dhcp = $null; $dhcpSrv = $null; $lease = $null
        $c = $cfg[[int]$n.Index]
        if ($c -and $c.IPAddress) {
            # IPv4 with its prefix length (/24), IPv6 with its own; IPSubnet runs in step with IPAddress
            $v4 = New-Object System.Collections.Generic.List[string]; $v6 = New-Object System.Collections.Generic.List[string]
            $addrs = @($c.IPAddress); $subs = @($c.IPSubnet)
            for ($i = 0; $i -lt $addrs.Count; $i++) {
                $a = [string]$addrs[$i]; $s = $(if ($i -lt $subs.Count) { [string]$subs[$i] } else { '' })
                if ($a -match '^\d+\.\d+\.\d+\.\d+$') {
                    $bits = 0; foreach ($o in ($s -split '\.')) { $v = 0; if ([int]::TryParse($o, [ref]$v)) { while ($v -gt 0) { $bits += ($v -band 1); $v = $v -shr 1 } } }
                    $v4.Add($a + $(if ($bits) { '/' + $bits } else { '' }))
                } elseif ($a -match ':') {
                    $v6.Add($a + $(if ($s -match '^\d+$') { '/' + $s } else { '' }) + $(if ($a -match '^fe80:') { ' (link-local)' } else { '' }))
                }
            }
            if ($v4.Count) { $ip = $v4 -join ', ' }
            if ($v6.Count) { $ip6 = $v6 -join ', ' }
        }
        if ($c) {
            if ($c.DefaultIPGateway) { $gw = @($c.DefaultIPGateway) -join ', ' }
            if ($c.DNSServerSearchOrder) { $dns = @($c.DNSServerSearchOrder) -join ', ' }
            if ($null -ne $c.DHCPEnabled) { $dhcp = [bool]$c.DHCPEnabled }
            if ($c.DHCPServer -and [string]$c.DHCPServer -ne '255.255.255.255') { $dhcpSrv = [string]$c.DHCPServer }
            if ($c.DHCPLeaseExpires -is [datetime]) { $lease = $c.DHCPLeaseExpires }
        }
        $out += [pscustomobject]@{
            Name = $name; Kind = $kind; Mac = [string]$n.MACAddress
            Connected = ([int]$n.NetConnectionStatus -eq 2); Speed = [double]$n.Speed; Ip = $ip
            Ip6 = $ip6; Gateway = $gw; Dns = $dns; Dhcp = $dhcp; DhcpServer = $dhcpSrv; LeaseEnds = $lease
        }
    }
    return $out + @(Get-HwNetworkNoDriver -Known @($all | ForEach-Object { [string]$_.PNPDeviceID }))
}

function Get-HwModel {
    # everything the Summary and component pages show; each part on its own so one slow/missing class costs only itself
    $b = Get-HwBoard
    $title = $b.Friendly; if (-not $title) { $title = $b.Model }
    if ($b.Maker -and $title -and $title -notmatch ('^' + [regex]::Escape($b.Maker))) { $title = $b.Maker + ' ' + $title }
    if (-not $title) { $title = 'This computer' }
    return [pscustomobject]@{
        Sample = $false; ReadAt = (Get-Date).ToString('HH:mm', $script:HwIc); Title = $title
        Windows = @(Get-HwWindowsFound); Running = (Get-HwRunning)
        Cpu = (Get-HwCpu); Memory = (Get-HwMemory); Board = $b; Graphics = (Get-HwGraphics)
        Batteries = @(Get-HwBatteries); Monitors = @(Get-HwMonitors)
        Storage = @(Get-HwStorage); Network = @(Get-HwNetwork)
        SecureBootCheck = (Get-HwSecureBoot $b)
    }
}

function Get-HwSampleModel {
    # SAMPLE values only (the mockup's), for renders on a machine where a part is missing. Never shown as real.
    $st = @(
        [pscustomobject]@{ Slot = 'DIMM A'; Bank = 'Channel A'; Bytes = 16GB; Type = 'DDR5'; Speed = 5600; Form = 'SO-DIMM'; Maker = 'Samsung'; Part = 'M425R2GA3BB0 (sample)' },
        [pscustomobject]@{ Slot = 'DIMM B'; Bank = 'Channel B'; Bytes = 16GB; Type = 'DDR5'; Speed = 5600; Form = 'SO-DIMM'; Maker = 'Samsung'; Part = 'M425R2GA3BB0 (sample)' })
    return [pscustomobject]@{
        Sample = $true; ReadAt = '09:41'; Title = 'LENOVO ThinkPad (sample)'
        Windows = @([pscustomobject]@{ Drive = 'C:'; Name = 'Windows 11 Pro 24H2 (build 26100)' }); Running = 'IanitorPE'
        Cpu = [pscustomobject]@{ Name = 'Intel Core i7 (sample)'; Maker = 'GenuineIntel'; Sockets = 1; Cores = 8; Threads = 16; BaseMhz = 2600; MaxMhz = 4700
                                 L2KB = 10240; L3KB = 24576; Socket = 'BGA (soldered)'; Virt = $true }
        Memory = [pscustomobject]@{ TotalBytes = 32GB; Sticks = $st; SlotsUsed = 2; Slots = 2; MaxBytes = 64GB; Type = 'DDR5'; Speed = 5600 }
        Board = [pscustomobject]@{ Maker = 'LENOVO'; Model = '21XX (sample)'; Friendly = 'ThinkPad (sample)'; Family = 'ThinkPad'
                                   BoardMaker = 'LENOVO'; BoardProduct = '21XX (sample)'; BoardVersion = 'SDK0T76530 WIN'; Serial = 'PF-SAMPLE'
                                   BiosMaker = 'LENOVO'; BiosVersion = 'N3XET42W'; BiosDate = '12 Mar 2026'; Firmware = 'UEFI'; SecureBoot = $true; Tpm = 'TPM 2.0' }
        Graphics = [pscustomobject]@{
            Gpus = @([pscustomobject]@{ Name = 'Intel Graphics (sample)'; Maker = 'Intel Corporation'; VramBytes = 128MB; Driver = '32.0.101.5768'; DriverDate = '4 Feb 2026'; Mode = '1920 x 1200'; Hz = 60 })
            Displays = @([pscustomobject]@{ Name = 'Display 1'; W = 1920; H = 1200; Primary = $true }, [pscustomobject]@{ Name = 'Display 2'; W = 2560; H = 1440; Primary = $false }) }
        Batteries = @([pscustomobject]@{ Name = 'BAT-SAMPLE'; Maker = 'SMP'; WearPct = 25; Cycles = 412; NewWh = 57.0; FullWh = 42.8 })
        Monitors = @(
            [pscustomobject]@{ Name = 'Laptop panel (sample)'; Maker = 'BOE'; Serial = $null; Made = '2024' },
            [pscustomobject]@{ Name = 'DELL U2720Q (sample)'; Maker = 'Dell'; Serial = 'MON-SAMPLE'; Made = '2021, week 12' })
        Storage = @(
            [pscustomobject]@{ Number = 0; Name = 'Samsung NVMe 1 TB (sample)'; Kind = 'NVMe SSD'; Bus = 'NVMe'; Bytes = 1e12; Health = 'Healthy'; Temp = 61; TempMax = 79; Hours = 3120; Wear = 4; Letters = @('C:'); IsStick = $false },
            [pscustomobject]@{ Number = 1; Name = 'USB stick 64 GB (sample)'; Kind = 'USB drive'; Bus = 'USB'; Bytes = 64e9; Health = 'Healthy'; Temp = $null; TempMax = $null; Hours = $null; Wear = $null; Letters = @('E:'); IsStick = $true })
        Network = @(
            [pscustomobject]@{ Name = 'Intel Wi-Fi 7 (sample)'; Kind = 'Wi-Fi'; Mac = '00:11:22:33:44:55'; Connected = $false; Speed = 0; Ip = $null },
            [pscustomobject]@{ Name = 'Intel Ethernet (sample)'; Kind = 'Ethernet'; Mac = '00:11:22:33:44:66'; Connected = $false; Speed = 0; Ip = $null })
        SecureBootCheck = (Get-HwSampleSecureBoot)
    }
}

function Get-HwSampleSnapshot {
    # SAMPLE sensor snapshot in Get-LhmSnapshot's shape (the mockup's numbers), for the "driver loaded" render
    $S = { param($id, $n, $t, $v, $mn, $mx) [pscustomobject]@{ Id = $id; Name = $n; Type = $t; Value = $v; Min = $mn; Max = $mx } }
    $cpu = @((& $S 't0' 'CPU Package' 'Temperature' 84 45 87), (& $S 't9' 'Core Max' 'Temperature' 86 46 91))
    for ($i = 1; $i -le 8; $i++) { $cpu += (& $S ('t' + $i) ('Core #' + $i) 'Temperature' (78 + ($i % 4)) 44 (84 + ($i % 5))) }
    for ($i = 1; $i -le 8; $i++) { $cpu += (& $S ('c' + $i) ('Core #' + $i) 'Clock' (3350 + 20 * ($i % 3)) 800 4600) }
    for ($i = 1; $i -le 8; $i++) { $cpu += (& $S ('l' + $i) ('Core #' + $i) 'Load' (96 + ($i % 4)) 1 100) }
    $cpu += (& $S 'p0' 'CPU Package' 'Power' 28.4 3.1 35.0)
    $cpu += (& $S 'v0' 'CPU Core' 'Voltage' 0.98 0.71 1.21)
    return @(
        [pscustomobject]@{ Id = '/cpu/0'; Name = 'Intel Core i7 (sample)'; Kind = 'cpu'; Sensors = $cpu },
        [pscustomobject]@{ Id = '/mb'; Name = 'Motherboard (sample)'; Kind = 'board'; Sensors = @((& $S 'f1' 'CPU fan' 'Fan' 4210 0 4400), (& $S 's1' 'System' 'Temperature' 44 38 45)) },
        [pscustomobject]@{ Id = '/ram'; Name = 'Memory (sample)'; Kind = 'memory'; Sensors = @((& $S 'm1' 'DIMM #1' 'Temperature' 41 36 43)) },
        [pscustomobject]@{ Id = '/gpu'; Name = 'Intel Graphics (sample)'; Kind = 'gpu'; Sensors = @((& $S 'g1' 'GPU Core' 'Temperature' 46 40 52)) },
        [pscustomobject]@{ Id = '/nvme/0'; Name = 'Samsung NVMe (sample)'; Kind = 'storage'; Sensors = @((& $S 'n1' 'Composite' 'Temperature' 62 58 63)) })
}

# ---------------------------------------------------------------------------
# Live CPU numbers (no driver): the "Processor Information" performance counters
# ---------------------------------------------------------------------------

function Open-HwCpuCounters {
    # the same "Processor Information" counters kept open: a read then takes a few ms, where the WMI class takes
    # 0.3-4 s per pass (Erlend 2 Dec: the 2 s Summary bars moved only every 3-4 s in the VM). $null = not available.
    try {
        $cat = New-Object System.Diagnostics.PerformanceCounterCategory('Processor Information')
        $names = @($cat.GetInstanceNames())
        if ($names -notcontains '_Total') { return $null }
        $mk = { param($n, $i) $c = New-Object System.Diagnostics.PerformanceCounter('Processor Information', $n, $i, $true); [void]$c.NextValue(); $c }
        $pc = @{ Time = (& $mk '% Processor Time' '_Total'); Per = New-Object System.Collections.Generic.List[object] }
        try { $pc.Perf = & $mk '% Processor Performance' '_Total' } catch { $pc.Perf = $null }
        try { $pc.Freq = & $mk 'Processor Frequency' '_Total' } catch { $pc.Freq = $null }
        try { $pc.Limit = & $mk '% Performance Limit' '_Total' } catch { $pc.Limit = $null }
        # one per logical CPU ("0,0", "0,1" ...), in number order like Task Manager
        $cpus = @($names | Where-Object { $_ -notmatch '_Total' } | Sort-Object { $p = $_ -split ','; [int]$p[0] * 10000 + [int]$p[-1] })
        foreach ($n in $cpus) { $pc.Per.Add([pscustomobject]@{ Name = $n; C = (& $mk '% Processor Time' $n) }) }
        return $pc
    } catch { return $null }
}

function Get-HwCpuPerf {
    # @{ ClockMhz (actual, = rated x % performance); LimitPct (< 100 = the firmware is holding the CPU back);
    #    LoadPct; PerCpu = @( @{ Name; Load } ) } - all $null when the counters are missing (some PE builds)
    $r = [pscustomobject]@{ ClockMhz = $null; LimitPct = $null; LoadPct = $null; PerCpu = @() }
    $fresh = $false
    if ($null -eq $script:HwCpuPc) { $script:HwCpuPc = Open-HwCpuCounters; $fresh = $true; if ($null -eq $script:HwCpuPc) { $script:HwCpuPc = $false } }
    if ($script:HwCpuPc -and -not $fresh) {
        # rate counters need two reads: the first pass (just opened) still takes the WMI path below
        try {
            $pc = $script:HwCpuPc
            $r.LoadPct = [int][Math]::Round($pc.Time.NextValue())
            if ($pc.Freq -and $pc.Perf) { $f = [double]$pc.Freq.NextValue(); if ($f -gt 0) { $r.ClockMhz = $f * [double]$pc.Perf.NextValue() / 100.0 } }
            if ($pc.Limit) { $r.LimitPct = [int][Math]::Round($pc.Limit.NextValue()) }
            $per = New-Object System.Collections.Generic.List[object]
            foreach ($p in $pc.Per) { $per.Add([pscustomobject]@{ Name = $p.Name; Load = [int][Math]::Round($p.C.NextValue()) }) }
            $r.PerCpu = $per.ToArray()
            return $r
        } catch { $script:HwCpuPc = $false; $r = [pscustomobject]@{ ClockMhz = $null; LimitPct = $null; LoadPct = $null; PerCpu = @() } }
    }
    foreach ($c in (Get-HwCim Win32_PerfFormattedData_Counters_ProcessorInformation)) {
        $n = [string]$c.Name
        if ($n -eq '_Total') {
            try { if ($c.ProcessorFrequency) { $r.ClockMhz = [double]$c.ProcessorFrequency * [double]$c.PercentProcessorPerformance / 100.0 } } catch {}
            try { if ($null -ne $c.PercentPerformanceLimit) { $r.LimitPct = [int]$c.PercentPerformanceLimit } } catch {}
            try { $r.LoadPct = [int]$c.PercentProcessorTime } catch {}
        } elseif ($n -notmatch '_Total') {
            $r.PerCpu += [pscustomobject]@{ Name = $n; Load = [int]$c.PercentProcessorTime }
        }
    }
    return $r
}

function Get-HwCoreRows {
    # one row per CPU core for the Processor page: @( @{ Name; ClockMhz; TempC; Load } ) from a sensor snapshot
    # ("Core #n" / "CPU Core #n" sensors), else per logical CPU from the performance counters (load only)
    param($Snap, $Perf)
    $rows = [ordered]@{}
    foreach ($g in @($Snap)) {
        if ($g.Kind -ne 'cpu') { continue }
        foreach ($s in $g.Sensors) {
            if ($s.Name -notmatch 'Core #(\d+)$') { continue }
            $k = 'core' + $Matches[1]   # a string key: an [int] on an ordered dictionary indexes by position
            if (-not $rows.Contains($k)) { $rows[$k] = [pscustomobject]@{ Name = ('Core ' + $Matches[1]); ClockMhz = $null; TempC = $null; Load = $null } }
            if ($null -eq $s.Value) { continue }
            switch ($s.Type) {
                'Clock'       { $rows[$k].ClockMhz = [double]$s.Value }
                'Temperature' { if ($s.Name -notmatch 'Distance') { $rows[$k].TempC = [double]$s.Value } }
                'Load'        { if ($s.Name -match '^CPU Core #|^Core #') { $rows[$k].Load = [double]$s.Value } }
            }
        }
    }
    if ($rows.Count -gt 0) { return @($rows.Values) }
    $out = @()
    if ($Perf) {
        foreach ($p in ($Perf.PerCpu | Sort-Object { $a = 0; [void][int]::TryParse((($_.Name -split ',')[-1]), [ref]$a); $a })) {
            $out += [pscustomobject]@{ Name = ('CPU ' + (($p.Name -split ',')[-1])); ClockMhz = $null; TempC = $null; Load = [double]$p.Load }
        }
    }
    return $out
}

function Get-HwSnapPick {
    # first sensor value of a type whose name matches one of the patterns, from the cpu groups (or a given kind)
    param($Snap, [string]$Type, [string[]]$Names, [string]$Kind = 'cpu', [switch]$Max)
    $best = $null
    foreach ($pat in $Names) {
        foreach ($g in @($Snap)) {
            if ($Kind -and $g.Kind -ne $Kind) { continue }
            foreach ($s in $g.Sensors) {
                if ($s.Type -ne $Type -or $null -eq $s.Value -or $s.Name -notmatch $pat) { continue }
                if ($Max) { if ($null -eq $best -or [double]$s.Value -gt $best) { $best = [double]$s.Value } }
                else { return [double]$s.Value }
            }
        }
        if ($Max -and $null -ne $best) { return $best }
    }
    return $best
}

function Test-HwTempIsReading([string]$Kind, [string]$Name) {
    # $false for a part's fixed limits, and for the numbered sensors inside a disk: a disk's limits hold for its own
    # (composite) temperature, and an inner sensor can be 40 C hotter (a Kingston NVMe, 29 Dec 2026)
    if ($Name -match 'Distance|Limit|Critical|Warning') { return $false }
    return -not ($Kind -eq 'storage' -and $Name -match '^Temperature #\d')
}

function Get-HwHottest {
    # hottest temperature per kind (cpu, memory, board, gpu, storage) from a snapshot, plus SMART disk temps
    param($Snap, $Storage)
    $h = @{}
    foreach ($g in @($Snap)) {
        foreach ($s in $g.Sensors) {
            if ($s.Type -ne 'Temperature' -or $null -eq $s.Value -or -not (Test-HwTempIsReading $g.Kind $s.Name)) { continue }
            $v = [double]$s.Value; if ($v -le 0 -or $v -gt 150) { continue }
            if (-not $h.ContainsKey($g.Kind) -or $v -gt $h[$g.Kind]) { $h[$g.Kind] = $v }
        }
    }
    foreach ($d in @($Storage)) {
        if ($null -ne $d.Temp -and $d.Temp -gt 0 -and (-not $h.ContainsKey('storage') -or $d.Temp -gt $h['storage'])) { $h['storage'] = [double]$d.Temp }
    }
    return $h
}

# ---------------------------------------------------------------------------
# The Summary's bars (Erlend 2 Dec 2026: 244A on the rows, 245B which, 246A drives, 247A live, 248A colours)
# ---------------------------------------------------------------------------

function Get-HwMemUse {
    # @{ Used; Total } in bytes, or $null. .NET's ComputerInfo answers in well under 1 ms (GlobalMemoryStatusEx);
    # Win32_OperatingSystem (KB) took ~0.4 s per pass and stays as the fallback
    try {
        if ($null -eq $script:HwMemCi) {
            $script:HwMemCi = $false
            Add-Type -AssemblyName Microsoft.VisualBasic -ErrorAction Stop
            $script:HwMemCi = New-Object Microsoft.VisualBasic.Devices.ComputerInfo
        }
        if ($script:HwMemCi) {
            $t = [double]$script:HwMemCi.TotalPhysicalMemory; $a = [double]$script:HwMemCi.AvailablePhysicalMemory
            if ($t -gt 0) { return @{ Used = ($t - $a); Total = $t } }
        }
    } catch { $script:HwMemCi = $false }
    $os = @(Get-HwCim Win32_OperatingSystem)[0]
    if (-not $os) { return $null }
    try {
        $t = [double]$os.TotalVisibleMemorySize * 1024; $f = [double]$os.FreePhysicalMemory * 1024
        if ($t -gt 0) { return @{ Used = ($t - $f); Total = $t } }
    } catch {}
    return $null
}

function Get-HwDriveUse {
    # 246A: every drive with a letter and at least 1 GB (fixed or removable), the stick named; sorted by letter
    $stick = Get-HwStickRoot
    $out = @()
    foreach ($d in [IO.DriveInfo]::GetDrives()) {
        try {
            if (-not $d.IsReady -or [string]$d.DriveType -notin 'Fixed', 'Removable') { continue }
            if ($d.Name -match '^X:') { continue }   # the PE's own RAM disk
            $t = [double]$d.TotalSize; if ($t -lt 1GB) { continue }
            $out += [pscustomobject]@{ Letter = $d.Name.Substring(0, 2); Total = $t; Free = [double]$d.AvailableFreeSpace
                                       IsStick = ($stick -and $d.Name.Substring(0, 2) -ieq $stick.Substring(0, 2)) }
        } catch {}
    }
    return @($out | Sort-Object Letter)
}

function Get-HwBatteryPct {
    # the battery's charge in %, or $null (no battery)
    $b = @(Get-HwCim Win32_Battery)
    if (-not $b.Count) { return $null }
    try { if ($null -ne $b[0].EstimatedChargeRemaining) { return [int]$b[0].EstimatedChargeRemaining } } catch {}
    return $null
}

$script:HwNetLast = $null
function Get-HwNetRates {
    # live traffic (Erlend 3 Dec, option 1): @{ Down; Up } in bytes per second, summed over the connected adapters in
    # $Network (matched by MAC), or $null. Uses the interface byte counters (iphlpapi through .NET), not the performance
    # counters, which WinPE often lacks. The first call only takes the starting sample and returns $null.
    param($Network)
    $macs = @{}
    foreach ($n in @($Network)) { if ($n.Connected -and $n.Mac) { $macs[(([string]$n.Mac) -replace '[^0-9A-Fa-f]', '').ToUpperInvariant()] = $true } }
    if (-not $macs.Count) { $script:HwNetLast = $null; return $null }
    $rx = [double]0; $tx = [double]0; $seen = 0
    try {
        foreach ($i in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
            $m = $i.GetPhysicalAddress().ToString().ToUpperInvariant()
            if (-not $macs.ContainsKey($m)) { continue }
            $st = $null
            try { $st = $i.GetIPStatistics() } catch { try { $st = $i.GetIPv4Statistics() } catch {} }
            if (-not $st) { continue }
            $rx += [double]$st.BytesReceived; $tx += [double]$st.BytesSent; $seen++
        }
    } catch { return $null }
    if (-not $seen) { $script:HwNetLast = $null; return $null }
    $now = [Diagnostics.Stopwatch]::GetTimestamp()
    $last = $script:HwNetLast
    $script:HwNetLast = @{ Rx = $rx; Tx = $tx; At = $now; Seen = $seen }
    if (-not $last -or $last.Seen -ne $seen) { return $null }
    $sec = ($now - $last.At) / [double][Diagnostics.Stopwatch]::Frequency
    if ($sec -le 0.2 -or $sec -gt 10) { return $null }   # too short to mean anything, or the Summary was not showing
    $d = ($rx - $last.Rx) / $sec; $u = ($tx - $last.Tx) / $sec
    if ($d -lt 0 -or $u -lt 0) { return $null }   # a counter was reset or wrapped: skip this pass
    return @{ Down = $d; Up = $u }
}

function Format-HwRate([double]$BytesPerSec) {
    # bytes per second as bits per second, the way line speeds are given
    $b = $BytesPerSec * 8
    $ic = [Globalization.CultureInfo]::InvariantCulture
    if ($b -ge 1e9) { return [string]::Format($ic, '{0:0.0} Gbit/s', $b / 1e9) }
    if ($b -ge 1e6) { return [string]::Format($ic, '{0:0.0} Mbit/s', $b / 1e6) }
    return [string]::Format($ic, '{0:0} kbit/s', $b / 1e3)
}

function Get-HwSummaryBars {
    # @{ key = @( @{ L (label); P (0-100); T (words); Kind ('load' | 'temp' | 'space' | 'mem' | 'charge' | 'rate'); Part } ) }
    # for the Summary rows: cpu, memory, board (battery), gpu, storage, network. Only values that were read; never invented.
    param($Snap, $Perf, $Hot, $Mem, $Drives, $Battery, [int]$MaxDrives = 4, $Net = $null)
    $o = @{}
    $add = { param($k, $b) if (-not $o.ContainsKey($k)) { $o[$k] = @() }; $o[$k] += , $b }
    $ic = [Globalization.CultureInfo]::InvariantCulture
    # CPU: load from the sensor library, else Windows' counters; temperature as the Processor page picks it
    $ld = Get-HwSnapPick $Snap 'Load' @('^CPU Total$', '^Total$')
    if ($null -eq $ld -and $Perf -and $null -ne $Perf.LoadPct) { $ld = [double]$Perf.LoadPct }
    if ($null -ne $ld) { & $add 'cpu' @{ L = 'Load'; P = $ld; T = ([string]::Format($ic, '{0:0} %', $ld)); Kind = 'load' } }
    $ct = Get-HwSnapPick $Snap 'Temperature' @('^CPU Package$', '^Package$', '^Core Max$', '^Core \(Tctl', '^Tctl', 'Core Average')
    if ($null -eq $ct -and $Hot -and $Hot.ContainsKey('cpu')) { $ct = $Hot['cpu'] }
    if ($null -ne $ct) { & $add 'cpu' @{ L = 'Temp'; P = $ct; T = (Format-HwTemp $ct); Kind = 'temp'; Part = 'cpu' } }
    # memory used / total
    if ($Mem) {
        $p = 100.0 * $Mem.Used / $Mem.Total
        & $add 'memory' @{ L = 'Used'; P = $p; T = ((Format-HwBytes $Mem.Used -Binary) + ' of ' + (Format-HwBytes $Mem.Total -Binary)); Kind = 'mem' }
    }
    # battery (on the Motherboard row: it is part of the machine, not of a component page)
    if ($null -ne $Battery) { & $add 'board' @{ L = 'Battery'; P = $Battery; T = ([string]$Battery + ' %'); Kind = 'charge' } }
    # fans as words on the Motherboard row (Erlend 2 Dec, A): only fans seen turning this session (an empty fan header
    # reads 0 and is left out); a fan that has stopped while the CPU is hot is flagged
    $fans = @()
    foreach ($g in @($Snap)) { foreach ($s in $g.Sensors) { if ($s.Type -eq 'Fan' -and $null -ne $s.Value -and (([double]$s.Value -gt 0) -or ($null -ne $s.Max -and [double]$s.Max -gt 0))) { $fans += $s } } }
    if ($fans.Count) {
        $stopped = $false; $w = @()
        foreach ($f in ($fans | Select-Object -First 3)) {   # a plain loop: $stopped set inside ForEach-Object would stay local
            if ([double]$f.Value -le 0 -and $null -ne $ct -and $ct -ge 80) { $stopped = $true }
            $w += ($f.Name + ' ' + [string]::Format($ic, '{0:#,0} rpm', [double]$f.Value))
        }
        $t = $w -join ', '; if ($fans.Count -gt 3) { $t += ', +' + ($fans.Count - 3) }
        & $add 'board' @{ L = 'Fans'; P = $null; T = $t; Kind = 'fan'; Warn = $stopped }
    }
    # GPU: load, temperature, memory used (only where the sensor library reports them: real graphics with its driver)
    $gl = Get-HwSnapPick $Snap 'Load' @('^GPU Core$', '^D3D 3D$') -Kind 'gpu'
    if ($null -ne $gl) { & $add 'gpu' @{ L = 'Load'; P = $gl; T = ([string]::Format($ic, '{0:0} %', $gl)); Kind = 'load' } }
    $gt = Get-HwSnapPick $Snap 'Temperature' @('^GPU Core$', '^GPU Hot Spot$', 'GPU') -Kind 'gpu'
    if ($null -ne $gt) { & $add 'gpu' @{ L = 'Temp'; P = $gt; T = (Format-HwTemp $gt); Kind = 'temp'; Part = 'gpu' } }
    $gu = Get-HwSnapPick $Snap 'SmallData' @('^GPU Memory Used$', '^D3D Dedicated Memory Used$') -Kind 'gpu'
    $gtot = Get-HwSnapPick $Snap 'SmallData' @('^GPU Memory Total$', '^D3D Dedicated Memory Total$') -Kind 'gpu'
    if ($null -ne $gu -and $gtot) {   # LHM reports these in MB
        & $add 'gpu' @{ L = 'Memory'; P = (100.0 * $gu / $gtot); T = ((Format-HwBytes ($gu * 1MB) -Binary) + ' of ' + (Format-HwBytes ($gtot * 1MB) -Binary)); Kind = 'mem' }
    }
    # drives: used / free, the stick named; then the hottest disk's temperature
    $n = 0
    foreach ($d in @($Drives)) {
        $n++; if ($n -gt $MaxDrives) { break }
        $p = 100.0 * ($d.Total - $d.Free) / $d.Total
        $lab = $d.Letter; if ($d.IsStick) { $lab += ' stick' }
        & $add 'storage' @{ L = $lab; P = $p; T = ((Format-HwBytes $d.Free) + ' free'); Kind = 'space' }
    }
    if (@($Drives).Count -gt $MaxDrives) { & $add 'storage' @{ L = ''; P = $null; T = ('and ' + (@($Drives).Count - $MaxDrives) + ' more on Storage'); Kind = 'note' } }
    if ($Hot -and $Hot.ContainsKey('storage')) { & $add 'storage' @{ L = 'Temp'; P = $Hot['storage']; T = (Format-HwTemp $Hot['storage']); Kind = 'temp'; Part = 'storage' } }
    # network traffic as words, no bar (a bar against the link speed would sit near empty)
    if ($Net) {
        & $add 'network' @{ L = 'Down'; P = $null; T = (Format-HwRate $Net.Down); Kind = 'rate' }
        & $add 'network' @{ L = 'Up'; P = $null; T = (Format-HwRate $Net.Up); Kind = 'rate' }
    }
    return $o
}

# ---------------------------------------------------------------------------
# Words for the pages and the report (one place, so the window and the text report say the same)
# ---------------------------------------------------------------------------

function Get-HwLines {
    # @{ Key = @( [Label, Main, Sub] ) } for the Summary, built from the model
    param($M)
    $L = [ordered]@{}
    if (@($M.Windows).Count -gt 0) { $w = ($M.Windows | ForEach-Object { $_.Name + ' on ' + $_.Drive }) -join '; ' } else { $w = 'No Windows found on the disks' }
    $L['windows'] = @('Installed Windows', $w, ('Started from: ' + $M.Running))
    $c = $M.Cpu
    if ($c) {
        $main = $c.Name; if ($c.Cores) { $main += ', ' + $c.Cores + ' cores / ' + $c.Threads + ' threads' }
        $sub = @(); if ($c.BaseMhz) { $sub += ((Format-HwMhz $c.BaseMhz) + ' base') }; if ($c.MaxMhz) { $sub += ((Format-HwMhz $c.MaxMhz) + ' max') }
        if ($c.L3KB) { $sub += ((Format-HwBytes ($c.L3KB * 1024.0) -Binary) + ' cache') }
        $L['cpu'] = @('Processor', $main, ($sub -join ', '))
    } else { $L['cpu'] = @('Processor', 'Not available', '') }
    # NOT $m: PowerShell names ignore case, so $m would overwrite the model $M (Motherboard/Graphics went "Not readable")
    $mem = $M.Memory
    if ($mem -and $mem.TotalBytes -gt 0) {
        $main = (Format-HwBytes $mem.TotalBytes -Binary)
        if ($mem.Type) { $main += ' ' + $mem.Type; if ($mem.Speed) { $main += '-' + $mem.Speed } }
        if ($mem.Type -like 'LP*') { $main += ', soldered on the board' }
        elseif ($mem.Slots -gt 0) { $main += ', ' + $mem.SlotsUsed + ' of ' + $mem.Slots + ' slots used' }
        $sizes = @($mem.Sticks | Group-Object { Format-HwBytes $_.Bytes -Binary } | ForEach-Object { [string]$_.Count + ' x ' + $_.Name })
        $sub = $sizes -join ' + '
        $L['memory'] = @('Memory', $main, $sub)
    } else { $L['memory'] = @('Memory', 'Not available', '') }
    $b = $M.Board
    $main = (@($b.Maker, $(if ($b.Friendly) { $b.Friendly } else { $b.Model })) | Where-Object { $_ }) -join ' '
    if (-not $main) { $main = (@($b.BoardMaker, $b.BoardProduct) | Where-Object { $_ }) -join ' ' }
    if (-not $main) { $main = 'Not available' }
    # 730A: the Secure Boot verdict in a few words. As in the accepted mockup the BIOS date then leaves this line (it
    # stays on the Motherboard page and in the report), or the line is cut at 1024 px.
    $sbw = Get-HwSbShort $M.SecureBootCheck
    $sub = @(); if ($b.BiosVersion) { $sub += ('BIOS ' + $b.BiosVersion + $(if ($b.BiosDate -and -not $sbw) { ', ' + $b.BiosDate } else { '' })) }
    $fw = @(); if ($b.Firmware) { $fw += $b.Firmware }
    if ($sbw) { $fw += ('Secure Boot: ' + $sbw) }
    elseif ($null -ne $b.SecureBoot) { $fw += $(if ($b.SecureBoot) { 'Secure Boot on' } else { 'Secure Boot off' }) }
    if ($fw.Count) { $sub += ($fw -join ', ') }
    $L['board'] = @('Motherboard', $main, ($sub -join ' - '))
    $g = $M.Graphics
    $names = @($g.Gpus | Where-Object { $_.Name } | ForEach-Object { $_.Name })
    $main = $(if ($names.Count) { $names -join ', ' } else { 'Not available' })
    $ds = @($g.Displays); $sub = ''
    if ($ds.Count) { $sub = [string]$ds.Count + ' display' + $(if ($ds.Count -ne 1) { 's' } else { '' }) + ': ' + (($ds | ForEach-Object { [string]$_.W + ' x ' + [string]$_.H }) -join ', ') }
    $L['gpu'] = @('Graphics', $main, $sub)
    $sto = @($M.Storage)
    $inner = @($sto | Where-Object { -not $_.IsStick -and $_.Bus -ne 'USB' })
    $outer = @($sto | Where-Object { $_.IsStick -or $_.Bus -eq 'USB' })
    $fmtD = { param($d) $t = $d.Name; if (-not $t) { $t = $d.Kind }; $t += ' ' + (Format-HwBytes $d.Bytes); if ($d.Health) { $t += ' - health ' + (Get-HwHealthWord $d.Health) }; $t }
    $main = $(if ($inner.Count) { ($inner | ForEach-Object { & $fmtD $_ }) -join '; ' } elseif ($sto.Count) { 'Only USB disks found' } else { 'No disks found' })
    $sub = ($outer | ForEach-Object { $x = $_.Kind + ' ' + (Format-HwBytes $_.Bytes); if ($_.IsStick) { $x += ' (Ianitor)' }; $x }) -join ', '
    $L['storage'] = @('Storage', $main, $sub)
    $net = @($M.Network)
    $main = $(if ($net.Count) { ($net | ForEach-Object { $_.Name }) -join ', ' } else { 'No network adapter found' })
    $con = @($net | Where-Object { $_.Connected })
    $sub = $(if ($con.Count) { 'Connected: ' + (($con | ForEach-Object { $_.Kind + $(if ($_.Ip) { ' ' + $_.Ip } else { '' }) }) -join ', ') } else { 'No connection yet' })
    $bad = @($net | Where-Object { $_.Problem }).Count
    if ($bad) { $sub = [string]$bad + ' without a working driver. ' + $sub }
    $L['network'] = @('Network', $main, $sub)
    return $L
}

function Get-HwHealthWord([string]$H) {
    switch ($H) { 'Healthy' { return 'Good' } 'Warning' { return 'Warning' } 'Unhealthy' { return 'Bad' } default { if ($H) { return $H } else { return 'Not available' } } }
}

function Format-HwReport {
    # the whole tool as text (Copy as text / Save report): summary + every component + sensors when given
    param($M, $Snap, [string]$DriverLine, $Bars = $null)
    $sb = New-Object System.Text.StringBuilder
    $A = { param($s) [void]$sb.AppendLine($s) }
    & $A ('Ianitor - Hardware report')
    & $A ('Computer: ' + $M.Title)
    & $A ('Saved: ' + (Get-Date).ToString('yyyy-MM-dd HH:mm', $script:HwIc) + '   (data read ' + $M.ReadAt + ')')
    if ($M.Sample) { & $A 'SAMPLE VALUES - not readings from this machine.' }
    if ($DriverLine) { & $A ('Sensors: ' + $DriverLine) }
    & $A ''
    & $A 'SUMMARY'
    $hot = Get-HwHottest $Snap $M.Storage
    foreach ($e in (Get-HwLines $M).GetEnumerator()) {
        $t = ''; if ($hot.ContainsKey($e.Key)) { $t = '   [' + (Format-HwTemp $hot[$e.Key]) + ']' }
        & $A (('  {0,-18} {1}{2}' -f $e.Value[0], $e.Value[1], $t))
        if ($e.Value[2]) { & $A (('  {0,-18} {1}' -f '', $e.Value[2])) }
        # the Summary's bars as words (the same numbers the window shows)
        if ($Bars -and $Bars.ContainsKey($e.Key)) {
            $w = @($Bars[$e.Key] | ForEach-Object { if ($_.L) { $_.L + ' ' + $_.T } else { $_.T } })
            & $A (('  {0,-18} {1}' -f '', ($w -join ', ')))
        }
    }
    & $A ''
    & $A 'PROCESSOR'
    foreach ($r in (Get-HwCpuFacts $M.Cpu)) { & $A (('  {0,-16} {1}' -f $r[0], $r[1])) }
    & $A ''
    & $A 'MEMORY'
    foreach ($r in (Get-HwMemoryFacts $M.Memory)) { & $A (('  {0,-16} {1}' -f $r[0], $r[1])) }
    foreach ($s in $M.Memory.Sticks) { & $A ('  - ' + (Get-HwStickLine $s)) }
    & $A ''
    & $A 'MOTHERBOARD'
    foreach ($r in (Get-HwBoardFacts $M.Board)) { & $A (('  {0,-16} {1}' -f $r[0], $r[1])) }
    & $A ''
    if ($M.Batteries.Count) {
        & $A 'BATTERY'
        foreach ($b in $M.Batteries) { foreach ($r in (Get-HwBatteryFacts $b)) { & $A (('  {0,-16} {1}' -f $r[0], $r[1])) }; & $A '' }
    }
    if ($M.SecureBootCheck) {
        & $A 'SECURE BOOT (firmware lists, read only)'
        foreach ($l in (Format-HwSbReport $M.SecureBootCheck)) { & $A $l }
        & $A ''
    }
    & $A 'GRAPHICS'
    foreach ($g in $M.Graphics.Gpus) { foreach ($r in (Get-HwGpuFacts $g)) { & $A (('  {0,-16} {1}' -f $r[0], $r[1])) } }
    foreach ($d in $M.Graphics.Displays) { & $A ('  ' + $d.Name + ': ' + $d.W + ' x ' + $d.H + $(if ($d.Primary) { ' (main)' } else { '' })) }
    foreach ($d in $M.Monitors) { foreach ($r in (Get-HwMonitorFacts $d)) { & $A (('  {0,-16} {1}' -f $r[0], $r[1])) } }
    & $A ''
    & $A 'STORAGE'
    foreach ($d in $M.Storage) { foreach ($r in (Get-HwDiskFacts $d)) { & $A (('  {0,-16} {1}' -f $r[0], $r[1])) }; & $A '' }
    & $A 'NETWORK'
    foreach ($n in $M.Network) { foreach ($r in (Get-HwNicFacts $n)) { & $A (('  {0,-16} {1}' -f $r[0], $r[1])) }; & $A '' }
    if (@($Snap).Count -and (Get-Command Format-LhmValue -ErrorAction SilentlyContinue)) {
        & $A 'SENSORS (now / min / max)'
        foreach ($g in @($Snap)) {
            & $A ('  ' + $g.Name)
            foreach ($s in $g.Sensors) {
                & $A (('     {0,-30} {1,12} {2,12} {3,12}' -f $s.Name, (Format-LhmValue $s.Type $s.Value), (Format-LhmValue $s.Type $s.Min), (Format-LhmValue $s.Type $s.Max)))
            }
        }
        & $A ''
    }
    & $A 'Sources: WMI, SMBIOS and the Windows Storage API (no driver). Sensors: LibreHardwareMonitorLib 0.9.6 (MPL-2.0)'
    & $A 'with the PawnIO driver (GPL-2.0), and the ACPI thermal zones.'
    return $sb.ToString()
}

# --- fact rows per component (label, value), shared by the pages and the report ---

function Get-HwCpuFacts($C) {
    if (-not $C) { return @(, @('Processor', 'Not available')) }
    $r = @(, @('Name', $C.Name))
    if ($C.Maker) { $r += , @('Maker', $C.Maker) }
    $r += , @('Cores / threads', ([string]$C.Cores + ' / ' + [string]$C.Threads + $(if ($C.Sockets -gt 1) { ' (' + $C.Sockets + ' sockets)' } else { '' })))
    $clk = @(); if ($C.BaseMhz) { $clk += ((Format-HwMhz $C.BaseMhz) + ' base') }; if ($C.MaxMhz) { $clk += ((Format-HwMhz $C.MaxMhz) + ' max') }
    if ($clk.Count) { $r += , @('Clock', ($clk -join ', ')) }
    $ca = @(); if ($C.L2KB) { $ca += ('L2 ' + (Format-HwBytes ($C.L2KB * 1024.0) -Binary)) }; if ($C.L3KB) { $ca += ('L3 ' + (Format-HwBytes ($C.L3KB * 1024.0) -Binary)) }
    if ($ca.Count) { $r += , @('Cache', ($ca -join ', ')) }
    if ($C.Socket) { $r += , @('Socket', $C.Socket) }
    if ($C.Virt -is [string]) { $r += , @('Virtualisation', 'In use (Hyper-V on, or a virtual machine)') }
    elseif ($null -ne $C.Virt) { $r += , @('Virtualisation', $(if ($C.Virt) { 'On in the firmware' } else { 'Off in the firmware' })) }
    return $r
}

function Get-HwMemoryFacts($M) {
    if (-not $M) { return @(, @('Memory', 'Not available')) }
    $r = @(, @('Installed', (Format-HwBytes $M.TotalBytes -Binary)))
    if ($M.Type) { $r += , @('Type', ($M.Type + $(if ($M.Speed) { ', ' + $M.Speed + ' MT/s' } else { '' }))) }
    if ($M.Type -like 'LP*') { $r += , @('Slots', 'None: soldered on the board, cannot be upgraded') }
    elseif ($M.Slots -gt 0) { $r += , @('Slots', ([string]$M.SlotsUsed + ' of ' + [string]$M.Slots + ' used')) }
    if ($M.MaxBytes -gt 0) { $r += , @('Board maximum', (Format-HwBytes $M.MaxBytes -Binary)) }
    return $r
}

function Get-HwStickLine($S) {
    $t = @(); if ($S.Slot) { $t += $S.Slot }
    $t += (Format-HwBytes $S.Bytes -Binary)
    if ($S.Type) { $t += ($S.Type + $(if ($S.Speed) { '-' + $S.Speed } else { '' })) }
    if ($S.Form) { $t += $S.Form }
    $mk = (@($S.Maker, $S.Part) | Where-Object { $_ }) -join ' '; if ($mk) { $t += $mk }
    return ($t -join ', ')
}

function Get-HwBoardFacts($B) {
    $r = @()
    $sys = (@($B.Maker, $B.Model) | Where-Object { $_ }) -join ' '; if ($sys) { $r += , @('System', $sys) }
    if ($B.Friendly -and $B.Friendly -ne $B.Model) { $r += , @('Model name', $B.Friendly) }
    $bd = (@($B.BoardMaker, $B.BoardProduct) | Where-Object { $_ }) -join ' '
    if ($bd) { $r += , @('Board', ($bd + $(if ($B.BoardVersion) { ' (' + $B.BoardVersion + ')' } else { '' }))) }
    if ($B.Serial) { $r += , @('Serial number', $B.Serial) }
    $bi = (@($B.BiosMaker, $B.BiosVersion) | Where-Object { $_ }) -join ' '; if ($bi) { $r += , @('BIOS', ($bi + $(if ($B.BiosDate) { ', ' + $B.BiosDate } else { '' }))) }
    if ($B.Firmware) { $r += , @('Firmware', $B.Firmware) }
    if ($null -ne $B.SecureBoot) { $r += , @('Secure Boot', $(if ($B.SecureBoot) { 'On' } else { 'Off' })) }
    if ($B.Tpm) { $r += , @('Security chip', $B.Tpm) }
    if ($r.Count -eq 0) { $r = @(, @('Board', 'Not available')) }
    return $r
}

function Get-HwGpuFacts($G) {
    $r = @(, @('Adapter', $(if ($G.Name) { $G.Name } else { 'Not available' })))
    if ($G.Maker) { $r += , @('Maker', $G.Maker) }
    if ($G.VramBytes -gt 0) { $r += , @('Video memory', ((Format-HwBytes $G.VramBytes -Binary) + $(if ($G.VramBytes -ge 4GB - 1MB) { ' or more' } else { '' }))) }
    if ($G.Mode) { $r += , @('Screen mode', ($G.Mode + $(if ($G.Hz -gt 1) { ', ' + $G.Hz + ' Hz' } else { '' }))) }
    if ($G.Driver) { $r += , @('Driver', ($G.Driver + $(if ($G.DriverDate) { ', ' + $G.DriverDate } else { '' }))) }
    return $r
}

function Get-HwBatteryFacts($B) {
    $r = @(, @('Battery', $(if ($B.Name) { $B.Name } else { 'Built in' })))
    if ($B.Maker) { $r += , @('Maker', $B.Maker) }
    if ($B.FullWh -and $B.NewWh) { $r += , @('Full charge', [string]::Format($script:HwIc, '{0:0.0} Wh now, {1:0.0} Wh when new', $B.FullWh, $B.NewWh)) }
    if ($null -ne $B.WearPct) { $r += , @('Wear', ([string]$B.WearPct + ' %')) }
    if ($B.Cycles) { $r += , @('Charge cycles', [string]$B.Cycles) }
    return $r
}

function Get-HwMonitorFacts($D) {
    $r = @(, @('Monitor', $(if ($D.Name) { $D.Name } else { 'No name given' })))
    $r += , @('Maker', $D.Maker)
    if ($D.Serial) { $r += , @('Serial number', $D.Serial) }
    if ($D.Made) { $r += , @('Made', $D.Made) }
    return $r
}

function Get-HwDiskFacts($D) {
    $r = @(, @(('Disk ' + $D.Number), $(if ($D.Name) { $D.Name } else { $D.Kind })))
    $r += , @('Type', ($D.Kind + ', ' + (Format-HwBytes $D.Bytes) + $(if ($D.Bus) { ', ' + $D.Bus + ' bus' } else { '' })))
    $r += , @('Health', (Get-HwHealthWord $D.Health))
    if ($null -ne $D.Temp) { $r += , @('Temperature', ((Format-HwTemp $D.Temp) + $(if ($D.TempMax) { ' (rated max ' + (Format-HwTemp $D.TempMax) + ')' } else { '' }))) }
    if ($null -ne $D.Hours -and $D.Hours -gt 0) { $r += , @('Power-on time', ([string]::Format($script:HwIc, '{0:0} h ({1:0.0} years)', $D.Hours, ($D.Hours / 8760.0)))) }
    if ($null -ne $D.Wear) { $r += , @('Life used', ([string]$D.Wear + ' %')) }
    if (@($D.Letters).Count) { $r += , @('Drive letters', ($D.Letters -join ' ')) }
    if ($D.IsStick) { $r += , @('This disk', 'Your IanitorPE stick') }
    return $r
}

function Get-HwNicFacts($N) {
    $r = @(, @($N.Kind, $N.Name))
    if ($N.Mac) { $r += , @('MAC address', $N.Mac) }
    $st = $(if ($N.Problem) { $N.Problem } elseif ($N.Connected) { 'Connected' } else { 'Not connected' })
    if ($N.Connected -and $N.Speed -gt 0) { $st += ', ' + (Format-HwBps $N.Speed) }
    $r += , @('State', $st)
    if ($N.HardwareId) { $r += , @('Hardware ID', $N.HardwareId) }
    if ($N.Ip) { $r += , @('IPv4 address', $N.Ip) }
    if ($N.Ip6) { $r += , @('IPv6 address', $N.Ip6) }
    if ($N.Gateway) { $r += , @('Gateway', $N.Gateway) }
    if ($N.Dns) { $r += , @('DNS servers', $N.Dns) }
    if ($N.Connected -and $null -ne $N.Dhcp) {
        if ($N.Dhcp) {
            $d = 'On' + $(if ($N.DhcpServer) { ', server ' + $N.DhcpServer } else { ', no server answered yet' })
            if ($N.LeaseEnds) { $d += ', lease until ' + $N.LeaseEnds.ToString('d MMM HH:mm', $script:HwIc) }
            $r += , @('DHCP', $d)
        } else { $r += , @('DHCP', 'Off (fixed address)') }
    }
    return $r
}

function Format-HwBps([double]$B) {
    if ($B -ge 1e9) { return [string]::Format($script:HwIc, '{0:0.#} Gbit/s', $B / 1e9) }
    return [string]::Format($script:HwIc, '{0:0} Mbit/s', $B / 1e6)
}

# ---------------------------------------------------------------------------
# Secure Boot certificate check (730-737A, 2 Dec 2026): which sticks this PC starts, from PK / KEK / db / dbx.
# READ ONLY, through IanitorUefiVars.ps1. Certificates are known by SHA-1 thumbprint first; a name match only counts
# when no thumbprint matched, and the entry then says "(by name)".
# Thumbprints checked 2 Dec 2026 against Windows' own payloads in C:\Windows\System32\SecureBootUpdates (DBUpdate1P2023,
# DBUpdate3P2023, DBUpdateOROM2023, DBXUpdate2024 = the PCA 2011 revocation, KEKUpdateCombined): pca2011, win2023,
# uefi2023, orom2023, kek2023. NOT yet checked against a real db: uefi2011 and kek2011 (the name match covers them).
# ---------------------------------------------------------------------------

$script:HwSbKnown = @(
    @{ Key = 'pca2011';  Name = 'Windows Production PCA 2011';   Cn = 'Microsoft Windows Production PCA 2011'; Thumb = '580A6F4CC4E4B669B9EBDC1B2B3E087B80D0678D'; Use = 'Windows install sticks (signed 2011)' },
    @{ Key = 'win2023';  Name = 'Windows UEFI CA 2023';          Cn = 'Windows UEFI CA 2023';                  Thumb = '45A0FA32604773C82433C3B7D59E7466B3AC0C67'; Use = 'Windows install sticks (signed 2023)' },
    @{ Key = 'uefi2011'; Name = 'Microsoft UEFI CA 2011';        Cn = 'Microsoft Corporation UEFI CA 2011';    Thumb = '46DEF63B5CE61CF8BA0DE2E6639C1019D0ED14F3'; Use = 'Linux (shim), other makers'' tools' },
    @{ Key = 'uefi2023'; Name = 'Microsoft UEFI CA 2023';        Cn = 'Microsoft UEFI CA 2023';                Thumb = 'B5EEB4A6706048073F0ED296E7F580A790B59EAA'; Use = 'Linux (newer shim), other makers'' tools' },
    @{ Key = 'orom2023'; Name = 'Option ROM UEFI CA 2023';       Cn = 'Microsoft Option ROM UEFI CA 2023';     Thumb = '3FB39E2B8BD183BF9E4594E72183CA60AFCD4277'; Use = 'graphics / network card firmware' },
    @{ Key = 'kek2011';  Name = 'Microsoft KEK CA 2011';         Cn = 'Microsoft Corporation KEK CA 2011';     Thumb = '31590BFD89C9D74ED087DFAC66334B3931254B30'; Use = 'lets Windows Update change db / dbx' },
    @{ Key = 'kek2023';  Name = 'Microsoft KEK 2K CA 2023';      Cn = 'Microsoft Corporation KEK 2K CA 2023';  Thumb = '459AB6FB5E284D272D5E3E6ABC8ED663829D632B'; Use = 'lets Windows Update change db / dbx after 2026' })

function Get-HwSbCn($Cert) {
    if (-not $Cert) { return $null }
    try { $n = $Cert.GetNameInfo([System.Security.Cryptography.X509Certificates.X509NameType]::SimpleName, $false); if ($n) { return $n } } catch {}
    return [string]$Cert.Subject
}

function ConvertTo-HwSbCerts {
    # signature list entries -> @{ Key; Name; Cn; Thumb; Until; ByName } per X509 entry (known ones named, others by CN)
    param($Entries, $Known = $script:HwSbKnown)
    $out = @()
    foreach ($e in @($Entries | Where-Object { $_.Type -eq 'X509' })) {
        $c = $e.Cert; $th = $null; $cn = $null; $until = $null
        if ($c) { $th = $c.Thumbprint.ToUpperInvariant(); $cn = Get-HwSbCn $c; $until = $c.NotAfter.ToString('d MMM yyyy', $script:HwIc) }
        $k = $Known | Where-Object { $_.Thumb -eq $th } | Select-Object -First 1
        $byName = $false
        if (-not $k -and $cn) { $k = $Known | Where-Object { $_.Cn -eq $cn } | Select-Object -First 1; if ($k) { $byName = $true } }
        $name = $(if ($k) { $k.Name } elseif ($cn) { $cn } else { 'Unreadable certificate' })
        $out += [pscustomobject]@{ Key = $(if ($k) { $k.Key } else { $null }); Name = $name; Cn = $cn; Thumb = $th; Until = $until; ByName = $byName }
    }
    return , $out
}

function ConvertTo-HwSecureBoot {
    # the check from raw variable bytes (the PE reader, or a test's synthetic blobs)
    # $Vars: @{ PK; KEK; db; dbx; SecureBoot; SetupMode; AuditMode; DeployedMode } = byte[] or $null
    param([hashtable]$Vars, $Known = $script:HwSbKnown, $RegistryOn = $null)
    # $null -ne: a one-byte array holding 0 is FALSE in PowerShell, so "if ($b)" lost every "off" (test 6)
    $byte = { param($n) $b = $Vars[$n]; if ($null -ne $b -and $b.Length -ge 1) { [int]$b[0] } else { $null } }
    $pk = ConvertTo-HwSbCerts (ConvertFrom-UvSignatureList $Vars['PK']) $Known
    $kek = ConvertTo-HwSbCerts (ConvertFrom-UvSignatureList $Vars['KEK']) $Known
    $db = ConvertTo-HwSbCerts (ConvertFrom-UvSignatureList $Vars['db']) $Known
    $dbxE = ConvertFrom-UvSignatureList $Vars['dbx']
    $dbxC = ConvertTo-HwSbCerts $dbxE $Known
    # SVN entries (version floors for Windows boot programs) are SHA256-typed entries with Microsoft's SVN owner GUID;
    # seen in Windows' own C:\Windows\System32\SecureBootUpdates\DBXUpdateSVN.bin (2 Dec 2026): byte 0 = 1, 16 bytes
    # application GUID, UInt16 minor, UInt16 major. They are not blocked files, so they are counted apart.
    $svnOwner = '9d132b6c-59d5-4388-ab1c-185cfcb2eb92'
    $svn = @()
    foreach ($x in @($dbxE | Where-Object { $_.Type -eq 'SHA256' -and $_.Owner -eq $svnOwner })) {
        $hb = New-Object byte[] 32
        for ($i = 0; $i -lt 32; $i++) { $hb[$i] = [Convert]::ToByte($x.Hash.Substring($i * 2, 2), 16) }
        $ag = New-Object byte[] 16; [Array]::Copy($hb, 1, $ag, 0, 16)
        $svn += [pscustomobject]@{ App = [string](New-Object guid (, $ag)); Version = ([string][BitConverter]::ToUInt16($hb, 19) + '.' + [string][BitConverter]::ToUInt16($hb, 17)) }
    }
    $dbxHashes = @($dbxE | Where-Object { $_.Type -eq 'SHA256' -and $_.Owner -ne $svnOwner }).Count
    $on = & $byte 'SecureBoot'; if ($null -eq $on -and $null -ne $RegistryOn) { $on = [int][bool]$RegistryOn }
    $setup = & $byte 'SetupMode'; $audit = & $byte 'AuditMode'; $deployed = & $byte 'DeployedMode'
    $has = { param($list, $key) [bool](@($list | Where-Object { $_.Key -eq $key }).Count) }
    $revoked = & $has $dbxC 'pca2011'
    $s = [ordered]@{
        Read = $true; Why = $null; On = $(if ($null -ne $on) { [bool]$on } else { $null })
        SetupMode = ($setup -eq 1); AuditMode = ($audit -eq 1); DeployedMode = ($deployed -eq 1)
        Pk = $pk; Kek = $kek; Db = $db; DbxCerts = $dbxC; DbxHashes = $dbxHashes; Svn = $svn
        Pca2011Revoked = $revoked
        Db2011 = (& $has $db 'pca2011'); Db2023 = (& $has $db 'win2023')
        Uefi2011 = ((& $has $db 'uefi2011') -and -not (& $has $dbxC 'uefi2011')); Uefi2023 = (& $has $db 'uefi2023')
        Win2011 = $null; Win2023 = $null; Linux = $null
    }
    $open = ($s.On -eq $false) -or $s.SetupMode
    if ($open) { $s.Win2011 = $true; $s.Win2023 = $true; $s.Linux = $true }
    else {
        $s.Win2011 = ($s.Db2011 -and -not $revoked); $s.Win2023 = $s.Db2023; $s.Linux = ($s.Uefi2011 -or $s.Uefi2023)
    }
    return [pscustomobject]$s
}

function Get-HwSecureBoot {
    # reads the PC's Secure Boot variables (read only) and returns the check; .Read = $false with .Why when it cannot
    param($Board = $null)
    $regOn = $(if ($Board) { $Board.SecureBoot } else { $null })
    $fail = { param($why) [pscustomobject]@{ Read = $false; Why = $why; On = $regOn } }
    if (-not (Get-Command Read-UvVariable -ErrorAction SilentlyContinue)) { return (& $fail 'The Secure Boot reader is missing from this stick. Build the stick again.') }
    if ($Board -and $Board.Firmware -eq 'BIOS') { return (& $fail 'This PC started in BIOS mode: Secure Boot does not apply, and the lists cannot be read.') }
    $vars = @{}
    try {
        foreach ($n in @('PK', 'KEK', 'SecureBoot', 'SetupMode', 'AuditMode', 'DeployedMode')) { $r = Read-UvVariable $n $script:UvGlobalGuid; $vars[$n] = $r.Bytes; $vars[$n + '.err'] = $r.Error }
        foreach ($n in @('db', 'dbx')) { $r = Read-UvVariable $n $script:UvImageGuid; $vars[$n] = $r.Bytes; $vars[$n + '.err'] = $r.Error }
    } catch { return (& $fail ('The firmware lists could not be read: ' + $_.Exception.Message)) }
    $e = $vars['db.err']
    if ($e -eq 1314) { return (& $fail 'Not readable here. Start IanitorPE, or run this tool as administrator.') }
    if ($e -eq 1) { return (& $fail 'This PC started in BIOS mode: Secure Boot does not apply, and the lists cannot be read.') }
    # a PC with no keys at all is in Setup Mode: an answer, not a failure
    if (-not $vars['db'] -and -not $vars['PK'] -and -not ($vars['SetupMode'] -and $vars['SetupMode'][0] -eq 1)) { return (& $fail ('The firmware gave no Secure Boot lists (error ' + $e + ').')) }
    return (ConvertTo-HwSecureBoot -Vars $vars -RegistryOn $regOn)
}

function Get-HwSbMode($S) {
    # @( text, warn ) for the State row (734A: always shown, amber when not normal)
    if (-not $S.Read) {
        # only the registry's on/off is known: never claim a mode the lists did not show
        if ($S.On -eq $true) { return @('On (the mode is in the firmware lists, not readable here)', $false) }
        if ($S.On -eq $false) { return @('Off: any USB stick can start', $false) }
        return @('Not available', $false)
    }
    if ($S.SetupMode) { return @('Setup Mode: no platform key is set, so any stick starts and anyone can add keys', $true) }
    if ($S.On -eq $false) { return @('Off: any USB stick can start', $false) }
    if ($S.AuditMode) { return @('Audit Mode: Secure Boot checks are written to a log but nothing is blocked', $true) }
    if ($S.DeployedMode) { return @('On, Deployed mode (keys set and locked, normal)', $false) }
    if ($S.On) { return @('On, User mode (keys set, normal)', $false) }
    return @('Not available', $false)
}

function Get-HwSbVerdict($S) {
    # the three "Sticks this PC starts" rows + the builder line: @( @(label, text, $true|$false|$null) )
    $yn = { param($v, $why) if ($null -eq $v) { 'Not available' } elseif ($v) { 'Yes' + $(if ($why) { ' - ' + $why } else { '' }) } else { 'No' + $(if ($why) { ' - ' + $why } else { '' }) } }
    $open = $S.Read -and (($S.On -eq $false) -or $S.SetupMode)
    $openWhy = $(if ($S.SetupMode) { 'Setup Mode' } else { 'Secure Boot is off' })
    $r = @()
    if (-not $S.Read) {
        if ($S.On -eq $false) {
            $r += , @('Windows, signing 2011', 'Yes - Secure Boot is off', $true)
            $r += , @('Windows, signing 2023', 'Yes - Secure Boot is off', $true)
            $r += , @('Linux stick', 'Yes - Secure Boot is off', $true)
            $r += , @('A stick built by Ianitor', 'Secure Boot is off: either signing starts.', $true)
        } else {
            foreach ($l in @('Windows, signing 2011', 'Windows, signing 2023', 'Linux stick')) { $r += , @($l, 'Not available', $null) }
        }
        return , $r
    }
    if ($open) {
        $r += , @('Windows, signing 2011', ('Yes - ' + $openWhy), $true)
        $r += , @('Windows, signing 2023', ('Yes - ' + $openWhy), $true)
        $r += , @('Linux stick', ('Yes - ' + $openWhy), $true)
        $r += , @('A stick built by Ianitor', ($openWhy + ': either signing starts.'), $true)
        return , $r
    }
    $w11 = $(if ($S.Pca2011Revoked) { 'blocked by Microsoft''s revoked list (update KB5025885)' } elseif (-not $S.Db2011) { 'Windows Production PCA 2011 is not in db' } else { '' })
    $w23 = $(if (-not $S.Db2023) { 'Windows UEFI CA 2023 is not in db' } else { '' })
    $r += , @('Windows, signing 2011', (& $yn $S.Win2011 $w11), $S.Win2011)
    $r += , @('Windows, signing 2023', (& $yn $S.Win2023 $w23), $S.Win2023)
    $lw = $(if ($S.Uefi2011 -and $S.Uefi2023) { 'Microsoft UEFI CA 2011 and 2023 are allowed' }
            elseif ($S.Uefi2011) { 'Microsoft UEFI CA 2011 is allowed' }
            elseif ($S.Uefi2023) { 'only Microsoft UEFI CA 2023: an older shim (2011) will not start' }
            else { 'turn on "Allow Microsoft 3rd party UEFI CA" in the firmware setup, or turn Secure Boot off' })
    $r += , @('Linux stick', (& $yn $S.Linux $lw), $S.Linux)
    $b = $(if ($S.Win2011 -and $S.Win2023) { 'Either signing starts here. 2011 (the default) also starts older PCs.' }
           elseif ($S.Win2023) { 'Only a stick built with signing 2023 starts here.' }
           elseif ($S.Win2011) { 'Only a stick built with signing 2011 (the default) starts here.' }
           else { 'Neither signing starts with Secure Boot on: turn Secure Boot off in the firmware setup.' })
    $r += , @('A stick built by Ianitor', $b, $(if ($S.Win2011 -or $S.Win2023) { $true } else { $false }))
    return , $r
}

function Get-HwSbShort($S) {
    # the Summary's few words (730A); $null when nothing is known
    # (after "Secure Boot: "; short, the Summary line has about 55 characters at 1024 px)
    if (-not $S) { return $null }
    if (-not $S.Read) { if ($S.On -eq $false) { return 'off, any stick' }; return $null }
    if ($S.SetupMode) { return 'Setup Mode, any stick' }
    if ($S.On -eq $false) { return 'off, any stick' }
    if ($S.Win2011 -and $S.Win2023) { return '2011 + 2023 sticks' }
    if ($S.Win2023) { return 'only 2023 sticks' }
    if ($S.Win2011) { return 'only 2011 sticks' }
    return 'no Windows stick'
}

function Get-HwSampleSecureBoot {
    # SAMPLE check for renders (names of real certificates, no thumbprints)
    $c = { param($k) $x = $script:HwSbKnown | Where-Object { $_.Key -eq $k }; [pscustomobject]@{ Key = $k; Name = $x.Name; Cn = $x.Cn; Thumb = '(sample)'; Until = '(sample)'; ByName = $false } }
    $s = [ordered]@{
        Read = $true; Why = $null; On = $true; SetupMode = $false; AuditMode = $false; DeployedMode = $false
        Pk = @([pscustomobject]@{ Key = $null; Name = 'Lenovo Ltd. PK CA (sample)'; Cn = 'Lenovo Ltd. PK CA (sample)'; Thumb = '(sample)'; Until = '(sample)'; ByName = $false })
        Kek = @((& $c 'kek2011'), (& $c 'kek2023'))
        Db = @((& $c 'pca2011'), (& $c 'win2023'), (& $c 'uefi2011'), (& $c 'uefi2023'),
               [pscustomobject]@{ Key = $null; Name = 'Lenovo UEFI CA (sample)'; Cn = 'Lenovo UEFI CA (sample)'; Thumb = '(sample)'; Until = '(sample)'; ByName = $false })
        DbxCerts = @(); DbxHashes = '(sample)'; Svn = @(); Pca2011Revoked = $false
        Db2011 = $true; Db2023 = $true; Uefi2011 = $true; Uefi2023 = $true; Win2011 = $true; Win2023 = $true; Linux = $true
    }
    return [pscustomobject]$s
}

function Get-HwSbListRows($S) {
    # the known certificates in a list as rows for the page: @( @(name, present, use) ), then the others
    $rows = @()
    foreach ($k in @($script:HwSbKnown | Where-Object { $_.Key -notlike 'kek*' })) {
        $hit = @($S.Db | Where-Object { $_.Key -eq $k.Key }) | Select-Object -First 1
        $rows += , @($k.Name, [bool]$hit, $k.Use, $(if ($hit) { $hit.ByName } else { $false }))
    }
    return , $rows
}

function Format-HwSbReport($S) {
    # the report's SECURE BOOT part (737A): verdict, mode, every certificate with thumbprint and valid-until
    $L = New-Object System.Collections.Generic.List[string]
    if (-not $S) { return , $L }
    foreach ($v in (Get-HwSbVerdict $S)) { $L.Add(('  {0,-24} {1}' -f $v[0], $v[1])) }
    $L.Add(('  {0,-24} {1}' -f 'Secure Boot', (Get-HwSbMode $S)[0]))
    if (-not $S.Read) { $L.Add('  ' + $S.Why); return , $L }
    $cl = { param($title, $list)
        $L.Add('  ' + $title + ':')
        if (-not @($list).Count) { $L.Add('     (none)') }
        foreach ($c in @($list)) { $L.Add('     ' + $c.Name + $(if ($c.ByName) { ' (by name)' } else { '' }) + '   SHA-1 ' + $c.Thumb + '   valid until ' + $c.Until) }
    }
    & $cl 'Platform key (PK)' $S.Pk
    & $cl 'Key exchange keys (KEK)' $S.Kek
    & $cl 'Allowed (db)' $S.Db
    & $cl 'Revoked certificates (dbx)' $S.DbxCerts
    $L.Add('  Revoked file hashes (dbx): ' + $S.DbxHashes)
    foreach ($v in @($S.Svn | Where-Object { $_ })) { $L.Add('  Version floor (SVN, dbx): application ' + $v.App + ' at least ' + $v.Version) }
    return , $L
}

# ---------------------------------------------------------------------------
# Icons: the mockup set. The ones IanitorSensors.ps1 already draws come from New-SnIcon; the three new ones here.
# ---------------------------------------------------------------------------

function New-HwIcon {
    param([string]$Kind, [int]$Size = 18, $Color = $IanitorTheme.Amber)
    if ($Kind -notin @('summary', 'windows', 'network', 'save', 'copy', 'refresh', 'shield', 'key', 'ban') -and (Get-Command New-SnIcon -ErrorAction SilentlyContinue)) {
        return (New-SnIcon -Kind $Kind -Size $Size -Color $Color)
    }
    $bmp = New-Object System.Drawing.Bitmap($Size, $Size)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $g.ScaleTransform(($Size / 24.0), ($Size / 24.0))
    $p = New-Object System.Drawing.Pen($Color, 1.8)
    $p.StartCap = 'Round'; $p.EndCap = 'Round'; $p.LineJoin = 'Round'
    $L = { param($a, $b, $c, $d) $g.DrawLine($p, [single]$a, [single]$b, [single]$c, [single]$d) }
    switch ($Kind) {
        'summary' { foreach ($x in 3, 14) { foreach ($y in 3, 14) { $g.DrawRectangle($p, $x, $y, 7, 7) } } }
        'windows' { $g.DrawRectangle($p, 3, 4, 18, 16); & $L 3 8 21 8; & $L 6.5 6 7.5 6; & $L 9.5 6 10.5 6 }
        'network' {
            $g.DrawRectangle($p, 9, 2, 6, 5); $g.DrawRectangle($p, 2, 17, 6, 5); $g.DrawRectangle($p, 16, 17, 6, 5)
            & $L 12 7 12 12; & $L 5 12 19 12; & $L 5 12 5 17; & $L 19 12 19 17
        }
        'save' { $g.DrawRectangle($p, 4, 4, 16, 16); $g.DrawRectangle($p, 8, 4, 8, 5); $g.DrawRectangle($p, 7, 13, 10, 7) }
        'copy' { $g.DrawRectangle($p, 8, 8, 12, 13); & $L 4 16 4 3; & $L 4 3 15 3 }
        'refresh' { $g.DrawArc($p, 4, 4, 16, 16, 30, 290); & $L 20 6 20.5 11; & $L 20.5 11 15.5 10.5 }
        'shield' {
            # Secure Boot: a shield with a tick
            $pts = [System.Drawing.PointF[]]@((New-Object System.Drawing.PointF(12, 2.5)), (New-Object System.Drawing.PointF(20, 5.5)),
                (New-Object System.Drawing.PointF(19, 13)), (New-Object System.Drawing.PointF(12, 21.5)), (New-Object System.Drawing.PointF(5, 13)),
                (New-Object System.Drawing.PointF(4, 5.5)))
            $g.DrawPolygon($p, $pts); & $L 8.5 12 11 14.5; & $L 11 14.5 15.5 9.5
        }
        'key' { $g.DrawEllipse($p, 3, 8, 8, 8); & $L 11 12 21 12; & $L 18 12 18 16; & $L 21 12 21 15 }
        'ban' { $g.DrawEllipse($p, 3, 3, 18, 18); & $L 6 6 18 18 }
        default { $g.DrawRectangle($p, 4, 4, 16, 16) }
    }
    $p.Dispose(); $g.Dispose()
    return $bmp
}

# End of IanitorHardware.ps1 library.
