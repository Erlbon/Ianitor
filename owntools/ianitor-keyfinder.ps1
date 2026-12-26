<#
  ianitor-keyfinder.ps1 - Ianitor key-finder + rescue record (replaces NirSoft ProduKey; 32B).

  Reads your own machine's own Windows licence, for a clean reinstall, and writes a RESCUE
  RECORD (PC identity + keys + installed-programs list) off-box for a post-mortem/rebuild:
    - FIRMWARE (OEM/MSDM) key via SoftwareLicensingService.OA3xOriginalProductKey;
    - installed Windows' key from DigitalProductId (long-public decode), LIVE or from an
      OFFLINE SOFTWARE hive on a dead install (-Hive);
    - installed programs from the Uninstall registry keys (live, or the offline hive).
  It does NOT bypass activation, generate keys, crack, or recover any secret/password. No crypto.
  Single-purpose on purpose (lower AV-heuristic surface than NirSoft).

  Usage:
    ianitor-keyfinder.ps1                 # themed window
    ianitor-keyfinder.ps1 -Hive <path>    # read a dead install's SOFTWARE hive (key + programs)
    ianitor-keyfinder.ps1 -Probe          # no UI: print keys + program count (testing)
    ianitor-keyfinder.ps1 -Save <path>    # no UI: write the rescue record to a file
        [-IncludeBitLocker]               #   with the BitLocker recovery keys (left out unless asked, 313)
    ianitor-keyfinder.ps1 -RenderPng <f>  # draw the window to a PNG and exit (review)

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1 + IanitorCommon.ps1.
#>
[CmdletBinding()]
param(
    [string]$Hive,
    [switch]$Probe,
    [string]$RenderPng,
    [string]$Save,
    [switch]$IncludeBitLocker
)

$ErrorActionPreference = 'Stop'
# the shared helpers (Mount-IanitorHive / Dismount-IanitorHive, Find-IanitorStick) are needed in every mode
. "$PSScriptRoot\IanitorTheme.ps1"
. "$PSScriptRoot\IanitorCommon.ps1"
$ErrorActionPreference = 'Stop'
$KfUnloadText = 'A registry file of this Windows is still open. Do not remove the disk yet. Restart this rescue system (IanitorPE) first.'

# --- the decode (long-public DigitalProductId algorithm; handles Windows 8+ keys) ---
function ConvertFrom-DigitalProductId {
    param([byte[]]$Id)
    if (-not $Id -or $Id.Length -lt 67) { return $null }
    $map = 'BCDFGHJKMPQRTVWXY2346789'
    $offset = 52
    # no key stored (volume licences): all zeros, which would decode to BBBBB-BBBBB-BBBBB-BBBBB-BBBBB
    if (-not @($Id[52..66] | Where-Object { $_ }).Count) { return $null }
    $b = @($Id)
    $isWin8 = [int](([math]::Floor($b[66] / 6)) -band 1)
    $b[66] = ($b[66] -band 0xF7) -bor (($isWin8 -band 2) * 4)
    $key = ''
    $last = 0
    for ($i = 24; $i -ge 0; $i--) {
        $current = 0
        for ($j = 14; $j -ge 0; $j--) {
            $current = ($current * 256) + $b[$j + $offset]
            $b[$j + $offset] = [math]::Floor($current / 24)
            $current = $current % 24
        }
        $last = $current
        $key = $map[$current] + $key
    }
    if ($isWin8 -eq 1) {
        $part2 = $key.Substring(1)
        if ($last -eq 0) { $key = 'N' + $part2 }
        else { $key = $key.Substring(1, $last) + 'N' + $part2.Substring($last) }
    }
    $out = ''
    for ($i = 0; $i -lt $key.Length; $i += 5) {
        $len = [math]::Min(5, $key.Length - $i)
        if ($out) { $out += '-' }
        $out += $key.Substring($i, $len)
    }
    return $out
}

function Get-FirmwareKey {
    try {
        $k = (Get-CimInstance -ClassName SoftwareLicensingService -ErrorAction Stop).OA3xOriginalProductKey
        if ([string]::IsNullOrWhiteSpace($k)) { return $null }
        return $k.Trim()
    } catch { return $null }
}

function Get-LiveWindowsKey {
    try {
        $p = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name DigitalProductId -ErrorAction Stop
        return ConvertFrom-DigitalProductId -Id $p.DigitalProductId
    } catch { return $null }
}

function Get-InstalledPrograms {
    # read the Uninstall registry keys under $Root ('HKLM:\SOFTWARE' live, or a mounted hive root)
    param([string]$Root = 'HKLM:\SOFTWARE')
    $paths = @(
        ($Root + '\Microsoft\Windows\CurrentVersion\Uninstall'),
        ($Root + '\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall')
    )
    $list = @()
    foreach ($p in $paths) {
        if (-not (Test-Path -LiteralPath $p)) { continue }
        Get-ChildItem -LiteralPath $p -ErrorAction SilentlyContinue | ForEach-Object {
            $v = $null
            try { $v = Get-ItemProperty -LiteralPath $_.PSPath -ErrorAction Stop } catch { return }
            if (-not $v.DisplayName) { return }
            if ($v.SystemComponent -eq 1) { return }
            if ($v.ParentKeyName) { return }          # skip updates nested under a parent app
            $list += [pscustomobject]@{
                Name        = $v.DisplayName
                Version     = $v.DisplayVersion
                Publisher   = $v.Publisher
                InstallDate = $v.InstallDate
            }
        }
    }
    return ($list | Sort-Object Name)
}

function Get-OfficeKeys {
    # LEGACY MSI Office only: a DigitalProductId under Office\<ver>\Registration\<guid> decodes
    # to a FULL key with the same algorithm. Works live and offline (pass a mounted hive root).
    # Modern Click-to-Run Office stores no full key here - see Get-OfficeOspp.
    param([string]$Root = 'HKLM:\SOFTWARE')
    $out = @()
    $verRoots = @(($Root + '\Microsoft\Office'), ($Root + '\WOW6432Node\Microsoft\Office'))
    foreach ($vr in $verRoots) {
        if (-not (Test-Path -LiteralPath $vr)) { continue }
        Get-ChildItem -LiteralPath $vr -ErrorAction SilentlyContinue | ForEach-Object {
            $reg = $_.PSPath + '\Registration'
            if (-not (Test-Path -LiteralPath $reg)) { return }
            Get-ChildItem -LiteralPath $reg -ErrorAction SilentlyContinue | ForEach-Object {
                $pp = $null
                try { $pp = Get-ItemProperty -LiteralPath $_.PSPath -ErrorAction Stop } catch { return }
                if ($pp.DigitalProductId) {
                    $name = $pp.ProductName
                    if (-not $name) { $name = 'Microsoft Office' }
                    $key = ConvertFrom-DigitalProductId -Id $pp.DigitalProductId
                    if ($key) { $out += [pscustomobject]@{ Source = 'Office - ' + $name; Key = $key; Note = 'legacy MSI (full key)'; Partial = $false } }
                }
            }
        }
    }
    return $out
}

function Get-OfficeOspp {
    # LIVE OS ONLY, best-effort: modern Click-to-Run Office keeps no full key, only the last 5
    # characters + status. OSPP.VBS is a VBScript (needs cscript / WinPE-Scripting) and needs the
    # installed Office to be present, so it does not work offline against a dead box.
    $out = @()
    $cands = @()
    foreach ($pf in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if (-not $pf) { continue }
        foreach ($o in @('Office16', 'Office15', 'Office14')) {
            $cands += ($pf + '\Microsoft Office\' + $o + '\ospp.vbs')
            $cands += ($pf + '\Microsoft Office\root\' + $o + '\ospp.vbs')
        }
    }
    $vbs = $cands | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $vbs) { return $out }
    try { $txt = cscript //nologo "$vbs" /dstatus 2>$null } catch { return $out }
    if (-not $txt) { return $out }
    $name = $null; $status = $null
    foreach ($ln in $txt) {
        if ($ln -match 'LICENSE NAME:\s*(.+)$') { $name = $matches[1].Trim() }
        elseif ($ln -match 'LICENSE STATUS:\s*(.+)$') { $status = $matches[1].Trim().Trim('-').Trim() }
        elseif ($ln -match 'Last 5 characters of installed product key:\s*(.+)$') {
            $last5 = $matches[1].Trim()
            $note = (@($name, $status) | Where-Object { $_ }) -join ' - '
            $out += [pscustomobject]@{ Source = 'Office (installed)'; Key = $last5 + ' (last 5)'; Note = $note; Partial = $true }
            $name = $null; $status = $null
        }
    }
    return $out
}

function Get-BitLockerKeys {
    # recovery passwords for ACCESSIBLE volumes. manage-bde reads an attached/unlocked
    # BitLocker volume's protectors, so this works in the PE against the dead box's disk
    # (if it is unlocked). A LOCKED volume cannot yield its own key - that is the point.
    $out = @()
    try { $null = Get-Command Get-BitLockerVolume -ErrorAction Stop; $haveCmdlet = $true } catch { $haveCmdlet = $false }
    if ($haveCmdlet) {
        try {
            foreach ($v in (Get-BitLockerVolume -ErrorAction Stop)) {
                foreach ($kp in $v.KeyProtector) {
                    if ($kp.KeyProtectorType -eq 'RecoveryPassword' -and $kp.RecoveryPassword) {
                        $out += [pscustomobject]@{ Mount = $v.MountPoint; Id = $kp.KeyProtectorId; Recovery = $kp.RecoveryPassword }
                    }
                }
            }
            return $out
        } catch {}
    }
    try { $drives = (Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction Stop).DeviceID } catch { $drives = @('C:') }
    foreach ($d in $drives) {
        try {
            $txt = manage-bde -protectors -get $d 2>$null
            if (-not $txt) { continue }
            $id = $null
            foreach ($ln in $txt) {
                if ($ln -match 'ID:\s*(\{[0-9A-Fa-f\-]+\})') { $id = $matches[1] }
                if ($ln -match '(\d{6}-\d{6}-\d{6}-\d{6}-\d{6}-\d{6}-\d{6}-\d{6})') {
                    $out += [pscustomobject]@{ Mount = $d; Id = $id; Recovery = $matches[1] }
                }
            }
        } catch {}
    }
    return $out
}

function Get-WifiProfiles {
    # LIVE OS ONLY: netsh reads the RUNNING system's saved Wi-Fi. In a rescue PE that is the
    # PE (empty); the dead box's profiles are DPAPI-encrypted XML, not recovered here. Useful
    # when the record is made on the live box before decommission. PE is en-US, so match English.
    $out = @()
    try { $profTxt = netsh wlan show profiles 2>$null } catch { return $out }
    if (-not $profTxt) { return $out }
    $names = @()
    foreach ($ln in $profTxt) {
        if ($ln -match 'All User Profile\s*:\s*(.+)$') { $names += $matches[1].Trim() }
    }
    foreach ($nm in $names) {
        $pw = $null
        try {
            $det = netsh wlan show profile name="$nm" key=clear 2>$null
            foreach ($ln in $det) {
                if ($ln -match 'Key Content\s*:\s*(.+)$') { $pw = $matches[1].Trim(); break }
            }
        } catch {}
        $out += [pscustomobject]@{ Name = $nm; Password = $pw }
    }
    return $out
}

function Get-KfLogPath {
    # this tool's log, ianitor-keyfinder-<time>.txt: on the stick's ianitorpe\logs; in test mode, or with no stick, TEMP
    if ($script:KfLogFile) { return $script:KfLogFile }
    $dir = ''
    if (-not (Test-IanitorOffscreen)) { try { $s0 = Find-IanitorStick; if ($s0) { $dir = Join-Path ($s0 + '\') 'ianitorpe\logs' } } catch { } }
    if (-not $dir) { $dir = [System.IO.Path]::GetTempPath() }
    try { if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) } } catch { $dir = [System.IO.Path]::GetTempPath() }
    $script:KfLogFile = Join-Path $dir ('ianitor-keyfinder-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt')
    return $script:KfLogFile
}

function Write-KfLog([string]$Text) {
    try { [System.IO.File]::AppendAllText((Get-KfLogPath), (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ' ' + $Text + "`r`n") } catch { }
}

function Read-OfflineHive {
    # loads a dead install's SOFTWARE hive ONCE, reads key + product + programs, unloads.
    # NOTE: reg load can hit Windows error 87 for elevated processes Claude starts on this
    # laptop (findings.md). Test the offline path in the VM or Erlend's own admin shell.
    # 268: Mount-IanitorHive clears a stale mount from a killed run first; Dismount-IanitorHive retries. A failed
    # unload keeps what was read and adds UnloadFailed (the caller tells the user); it never throws the keys away.
    param([string]$HivePath)
    # 2448: the plain sentence stays; the real message goes to the tool's log (named in the sentence)
    $readErr = 'Could not read the Windows registry on this disk. Is the disk locked by BitLocker?'
    if (-not (Test-Path -LiteralPath $HivePath)) { return @{ Error = $readErr } }
    $mount = 'IANITOR_KF'
    try { Mount-IanitorHive -Name $mount -File $HivePath -ReadOnly }
    catch { Write-KfLog ('Mount of ' + $HivePath + ' failed: ' + $_.Exception.Message); return @{ Error = ($readErr + ' (The real message is in ' + (Get-KfLogPath) + '.)') } }
    $res = $null
    try {
        $base = "HKLM:\$mount\Microsoft\Windows NT\CurrentVersion"
        $key = $null; $prod = $null
        try { $key = ConvertFrom-DigitalProductId -Id (Get-ItemProperty $base -Name DigitalProductId -ErrorAction Stop).DigitalProductId } catch {}
        try { $prod = (Get-ItemProperty $base -Name ProductName -ErrorAction SilentlyContinue).ProductName } catch {}
        $progs = Get-InstalledPrograms -Root "HKLM:\$mount"
        $office = Get-OfficeKeys -Root "HKLM:\$mount"
        $res = @{ Key = $key; Product = $prod; Programs = $progs; Office = $office; UnloadFailed = $false }
    } catch {
        Write-KfLog ('Reading ' + $HivePath + ' failed: ' + $_.Exception.Message)
        $res = @{ Error = ($readErr + ' (The real message is in ' + (Get-KfLogPath) + '.)'); UnloadFailed = $false }
    }
    $ok = $false
    try { $ok = Dismount-IanitorHive $mount } catch { $ok = $false }
    if (-not $ok) { $res.UnloadFailed = $true }
    return $res
}

function Get-PcIdentity {
    $o = [ordered]@{ Name = $env:COMPUTERNAME; Manufacturer = $null; Model = $null; Serial = $null }
    try { $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop; $o.Manufacturer = $cs.Manufacturer; $o.Model = $cs.Model } catch {}
    try { $b = Get-CimInstance Win32_BIOS -ErrorAction Stop; $o.Serial = $b.SerialNumber } catch {}
    return [pscustomobject]$o
}

function Get-RescueData {
    $pc = Get-PcIdentity
    $keys = @()
    $fw = Get-FirmwareKey
    if ($fw) { $fwNote = 'Key stored in the PC''s firmware' } else { $fwNote = 'No key in the firmware' }
    $keys += [pscustomobject]@{ Source = 'Firmware (UEFI / OEM)'; Key = $fw; Note = $fwNote }
    # In the PE the running Windows is the PE itself (VM 2 Dec 13:35: "This Windows (live)" showed "Windows (TM) 10
    # Preinstallation Environment" and its 1 program). So in the PE, with no -Hive, read the installed Windows: the first
    # drive (C: first) with \Windows\System32\config\SOFTWARE; the others are named in the note.
    $inPe = Test-IanitorLive   # 2607A2: WinPE or a LiberNT live CD (IanitorCommon.ps1)
    $hivePath = $Hive; $offName = 'Offline install'; $others = @()
    if (-not $hivePath -and $inPe) {
        $found = @()
        foreach ($d in @([System.IO.DriveInfo]::GetDrives() | Where-Object { $_.IsReady -and $_.DriveType -eq 'Fixed' } | Sort-Object Name)) {
            $l = $d.Name.Substring(0, 1).ToUpperInvariant()
            if ($l -eq 'X') { continue }
            $sw = $d.Name + 'Windows\System32\config\SOFTWARE'
            if (Test-Path -LiteralPath $sw) { $found += , @($l, $sw) }
        }
        if ($found.Count) { $hivePath = $found[0][1]; $offName = 'Windows on ' + $found[0][0] + ':'; $others = @($found | Select-Object -Skip 1 | ForEach-Object { $_[0] + ':' }) }
        else { $keys += [pscustomobject]@{ Source = 'Installed Windows'; Key = $null; Note = 'No installed Windows found on this PC''s disks' } }
    }
    if (-not $inPe) {
        $live = Get-LiveWindowsKey
        $prodLive = $null
        try { $prodLive = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name ProductName -ErrorAction SilentlyContinue).ProductName } catch {}
        $keys += [pscustomobject]@{ Source = 'This Windows (live)'; Key = $live; Note = $prodLive }
    }
    $programs = @()
    $hiveWarn = $null
    if ($hivePath) {
        $off = Read-OfflineHive -HivePath $hivePath
        if ($off.UnloadFailed) { $hiveWarn = $KfUnloadText }
        $more = $(if ($others.Count) { ' (also Windows on ' + ($others -join ', ') + ': not read)' } else { '' })
        if ($off.Error) {
            $keys += [pscustomobject]@{ Source = $offName; Key = $null; Note = ($off.Error + $more) }
        } else {
            $keys += [pscustomobject]@{ Source = $offName; Key = $off.Key; Note = ([string]$off.Product + $more) }
            foreach ($o in @($off.Office)) { if ($o) { $keys += $o } }
            $programs = $off.Programs
        }
    } elseif (-not $inPe) {
        foreach ($o in (Get-OfficeKeys -Root 'HKLM:\SOFTWARE')) { $keys += $o }
        foreach ($o in (Get-OfficeOspp)) { $keys += $o }
        $programs = Get-InstalledPrograms -Root 'HKLM:\SOFTWARE'
    }
    $bitlocker = Get-BitLockerKeys
    $wifi = Get-WifiProfiles
    return [pscustomobject]@{ Pc = $pc; Keys = $keys; Programs = $programs; BitLocker = $bitlocker; Wifi = $wifi; HiveWarning = $hiveWarn }
}

function Get-RescueFileName {
    # 313: each saved record is named with the PC and the date (Anna-PC-rescue-2026-12-02.txt). In the PE the computer
    # name is the PE's own (MININT-...), so the serial number names the PC then.
    # 2447: -Dir: the folder it is saved in; when the name is taken there, -2, -3 ... is added (a saved record is
    # never replaced). White-box BIOSes report a placeholder as the serial; that counts as no serial.
    param($Pc, [string]$Dir = '')
    $n = [string]$Pc.Name
    $serial = ([string]$Pc.Serial).Trim()
    if (Test-PlaceholderSerial $serial) { $serial = '' }
    if ((-not $n -or $n -like 'MININT-*') -and $serial) { $n = 'PC-' + $serial }
    if (-not $n) { $n = 'PC' }
    $base = ($n + '-rescue-' + (Get-Date -Format 'yyyy-MM-dd')) -replace '[^\w\.-]', '_'
    $name = $base + '.txt'
    if ($Dir) {
        $i = 1
        while (Test-Path -LiteralPath (Join-Path $Dir $name)) { $i++; $name = $base + '-' + $i + '.txt' }
    }
    return $name
}

function Test-PlaceholderSerial([string]$Serial) {
    # the "serial numbers" white-box PCs report when nobody filled the field in
    $s = ([string]$Serial).Trim()
    if (-not $s) { return $true }
    if ($s -match '^(0+|1+|x+|\.+|-+)$') { return $true }
    return ($s -match '(?i)^(to be filled by o\.?e\.?m\.?|default string|system serial number|chassis serial number|serial number|not specified|not applicable|n/?a|none|unknown|o\.?e\.?m\.?|123456789(0)?|0123456789|empty)$')
}

function Format-RescueRecord {
    param($Data, [switch]$IncludeBitLocker)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('Ianitor - Licence transfer')
    [void]$sb.AppendLine('Saved:  ' + (Get-Date -Format 'yyyy-MM-dd HH:mm'))
    [void]$sb.AppendLine('PC:     ' + $Data.Pc.Name)
    $mm = @($Data.Pc.Manufacturer, $Data.Pc.Model | Where-Object { $_ }) -join ' '
    if ($mm) { [void]$sb.AppendLine('        ' + $mm) }
    if ($Data.Pc.Serial) { [void]$sb.AppendLine('Serial: ' + $Data.Pc.Serial) }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('== Keys ==')
    foreach ($k in $Data.Keys) {
        if ($k.Key) { [void]$sb.AppendLine(('{0}: {1}' -f $k.Source, $k.Key)) }
        else { [void]$sb.AppendLine(('{0}: (not found)' -f $k.Source)) }
        if ($k.Note) { [void]$sb.AppendLine('   ' + $k.Note) }
    }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('== BitLocker recovery (' + (@($Data.BitLocker).Count) + ') ==')
    if (@($Data.BitLocker).Count -eq 0) { [void]$sb.AppendLine('(none found on accessible volumes)') }
    elseif (-not $IncludeBitLocker) {
        # 313: a tech's stick goes from customer to customer; the keys are written only when the customer asked
        [void]$sb.AppendLine('(not included: written only when the customer asks for them)')
    } else {
        foreach ($bl in $Data.BitLocker) {
            [void]$sb.AppendLine($bl.Mount + '  ' + $bl.Recovery)
            if ($bl.Id) { [void]$sb.AppendLine('   protector ' + $bl.Id) }
        }
    }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('== Wi-Fi profiles (' + (@($Data.Wifi).Count) + ', live OS only) ==')
    if (@($Data.Wifi).Count -eq 0) { [void]$sb.AppendLine('(none. To save them, run this tool in the installed Windows while it is running)') }
    foreach ($w in $Data.Wifi) {
        if ($w.Password) { [void]$sb.AppendLine($w.Name + '  ' + $w.Password) }
        else { [void]$sb.AppendLine($w.Name + '  (no key stored / open network)') }
    }
    [void]$sb.AppendLine('')
    $n = @($Data.Programs).Count
    [void]$sb.AppendLine('== Installed programs (' + $n + ') ==')
    foreach ($p in $Data.Programs) {
        $line = $p.Name
        if ($p.Version)   { $line += '  ' + $p.Version }
        if ($p.Publisher) { $line += '  (' + $p.Publisher + ')' }
        [void]$sb.AppendLine($line)
    }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Read by Ianitor Licence transfer. Keys: the Windows product key stored in the firmware and in the registry. No activation bypass. This file is plain text: keep it safe.')
    return $sb.ToString()
}

# 300/281: the stick is the one Find-IanitorStick (IanitorCommon) finds - never "the first removable drive", which can
# be the customer's own USB disk.

function Save-RescueRecord {
    param([string]$Path, $Data, [switch]$IncludeBitLocker)
    try {
        $dir = Split-Path -Parent $Path
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        (Format-RescueRecord -Data $Data -IncludeBitLocker:$IncludeBitLocker) | Out-File -FilePath $Path -Encoding UTF8
        return $true
    } catch { return $false }
}

# --- Save mode (no UI) ---
if ($Save) {
    $d = Get-RescueData
    $ok = Save-RescueRecord -Path $Save -Data $d -IncludeBitLocker:$IncludeBitLocker
    if ($ok) { "wrote $Save" } else { "FAILED to write $Save" }
    if ($d.HiveWarning) { $d.HiveWarning }
    return
}

# --- Probe mode (no UI) ---
if ($Probe) {
    $d = Get-RescueData
    $d.Keys | ForEach-Object {
        if ($_.Key) { $shownKey = $_.Key } else { $shownKey = '(not found)' }
        if ($_.Note) { $shownNote = "[$($_.Note)]" } else { $shownNote = '' }
        '{0,-24} {1}  {2}' -f $_.Source, $shownKey, $shownNote
    }
    'Installed programs: {0}' -f (@($d.Programs).Count)
    'BitLocker recovery keys: {0}' -f (@($d.BitLocker).Count)
    'Wi-Fi profiles (live OS): {0}' -f (@($d.Wifi).Count)
    if ($d.HiveWarning) { $d.HiveWarning }
    return
}

# --- UI ---
$data = Get-RescueData
$keys = $data.Keys
$progCount = @($data.Programs).Count
$blCount = @($data.BitLocker).Count
$wifiCount = @($data.Wifi).Count
$pc = $data.Pc
$stick = Find-IanitorStick

# 318: the window title is the tile's name (1184J, 4 Dec 2026: Rescue record became Licence mover;
# Erlend 6 Dec 2026 23:39: Licence mover became Licence transfer, to match App Transfer)
$form = New-IanitorForm -Title 'Ianitor - Licence transfer' -Width 660 -Height (300 + 92 * $keys.Count)

$header = New-IanitorHeader -Text 'Licence transfer'
$header.Location = New-Object System.Drawing.Point(20, 16)
$form.Controls.Add($header)

$sub = New-IanitorLabel -Text 'Your licence, for a clean reinstall. Copy before you wipe.' -Dim
$sub.Location = New-Object System.Drawing.Point(22, 48)
$form.Controls.Add($sub)

$y = 80
foreach ($k in $keys) {
    $card = New-IanitorCard -Width 620 -Height 76
    $card.Location = New-Object System.Drawing.Point(20, $y)

    $src = New-IanitorLabel -Text $k.Source -Heading
    $src.Location = New-Object System.Drawing.Point(14, 8)
    $card.Controls.Add($src)

    if ($k.Key) {
        $keyLbl = New-IanitorLabel -Text $k.Key -Mono
        $keyLbl.ForeColor = $IanitorTheme.Gold
        $keyLbl.Location = New-Object System.Drawing.Point(14, 34)
        $card.Controls.Add($keyLbl)

        if (-not $k.Partial) {
            $copy = New-IanitorButton -Text 'Copy' -Width 76 -Height 26
            $copy.Location = New-Object System.Drawing.Point(516, 24)
            $thisKey = $k.Key
            $copy.Add_Click({ if (Set-IanitorClipboard $thisKey) { $this.Text = 'Copied' } }.GetNewClosure())
            $card.Controls.Add($copy)
        }
    } else {
        $none = New-IanitorLabel -Text '(not found)' -Dim
        $none.Location = New-Object System.Drawing.Point(14, 34)
        $card.Controls.Add($none)
    }

    if ($k.Note) {
        $note = New-IanitorLabel -Text $k.Note -Dim
        $note.Font = (New-Object System.Drawing.Font('Calibri', 9))
        $note.Location = New-Object System.Drawing.Point(300, 12)
        $card.Controls.Add($note)
    }

    $form.Controls.Add($card)
    $y += 92
}

$progWord = $(if ($progCount -eq 1) { '1 program' } else { "$progCount programs" })
$wifiWord = $(if ($wifiCount -eq 1) { '1 Wi-Fi network' } else { "$wifiCount Wi-Fi networks" })
if ($blCount -eq 0) { $recordText = 'The saved file also lists ' + $progWord + ' and ' + $wifiWord + '.' }
else { $recordText = 'The saved file also lists ' + $progWord + ', ' + $wifiWord + ' and, only if you tick the box below, ' + $(if ($blCount -eq 1) { '1 BitLocker key' } else { "$blCount BitLocker keys" }) + '.' }
$recordLine = New-IanitorLabel -Text $recordText -Dim
$recordLine.MaximumSize = New-Object System.Drawing.Size(620, 0)
$recordLine.Location = New-Object System.Drawing.Point(22, $y)
$form.Controls.Add($recordLine)
$y = $recordLine.Bottom + 10

# 268: the offline hive could not be closed: say so (the keys read are still shown)
if ($data.HiveWarning) {
    $hw = New-IanitorLabel -Text ('! ' + $data.HiveWarning)
    $hw.ForeColor = $IanitorTheme.Bad; $hw.Font = $IanitorTheme.UiFontBold
    $hw.MaximumSize = New-Object System.Drawing.Size(620, 0); $hw.Location = New-Object System.Drawing.Point(22, $y)
    $form.Controls.Add($hw)
    $y = $hw.Bottom + 10
}

# 313: BitLocker recovery keys go into the record only when the customer asked (the stick goes from PC to PC)
$blBox = New-Object System.Windows.Forms.CheckBox
$blBox.Text = 'Also save the BitLocker recovery keys (only if the customer asked; the file is plain text)'
$blBox.Checked = $false; $blBox.AutoSize = $true
$blBox.ForeColor = $IanitorTheme.Text; $blBox.BackColor = [System.Drawing.Color]::Transparent; $blBox.Font = $IanitorTheme.UiFont
$blBox.Location = New-Object System.Drawing.Point(22, $y)
if ($blCount -eq 0) { $blBox.Enabled = $false; $blBox.Text = 'Include BitLocker recovery keys (none found)' }
$form.Controls.Add($blBox)
$y = $blBox.Bottom + 10

# --- Save controls (X: is gone at restart, so save the record off-box) ---
$status = New-IanitorLabel -Text '' -Dim
$status.MaximumSize = New-Object System.Drawing.Size(620, 0)
$status.Location = New-Object System.Drawing.Point(22, ($y + 40))

$saveAs = New-IanitorButton -Text 'Save as...' -Width 110 -Height 28
# 281: "Save to stick" only for the Ianitor stick that Find-IanitorStick found; otherwise only Save as
if ($stick) {
    $saveStick = New-IanitorButton -Text ('Save to stick (' + $stick + ')') -Width 170 -Height 28
    $saveStick.Location = New-Object System.Drawing.Point(20, $y)
    $saveStick.Add_Click({
        $keysDir = Join-Path $stick 'ianitorpe\keys'
        $path = Join-Path $keysDir (Get-RescueFileName $pc -Dir $keysDir)
        if (Save-RescueRecord -Path $path -Data $data -IncludeBitLocker:$blBox.Checked) { $status.ForeColor = $IanitorTheme.TextDim; $status.Text = 'Saved to ' + $path }
        else { $status.ForeColor = $IanitorTheme.Bad; $status.Text = 'Could not save to the stick (' + $stick + '). Is it full or write-protected? Try Save as... and pick another place.' }
    }.GetNewClosure())
    $form.Controls.Add($saveStick)
    $saveAs.Location = New-Object System.Drawing.Point(200, $y)
} else {
    $saveAs.Location = New-Object System.Drawing.Point(20, $y)
    $status.Text = 'No Ianitor stick found. Use Save as and pick a place you trust (not the customer''s own USB disk).'
}
$saveAs.Add_Click({
    try {
        $dlg = New-Object System.Windows.Forms.SaveFileDialog
        $dlg.Title = 'Save the rescue record'
        $dlg.Filter = 'Text file (*.txt)|*.txt'
        $dlg.FileName = Get-RescueFileName $pc
        if ($stick) { $dlg.InitialDirectory = $stick + '\' }
        if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            if (Save-RescueRecord -Path $dlg.FileName -Data $data -IncludeBitLocker:$blBox.Checked) { $status.ForeColor = $IanitorTheme.TextDim; $status.Text = 'Saved to ' + $dlg.FileName }
            else { $status.ForeColor = $IanitorTheme.Bad; $status.Text = 'Could not save there. Pick another folder.' }
        }
    } catch {
        $status.ForeColor = $IanitorTheme.Bad
        $status.Text = $(if ($stick) { 'The Save window does not open here. Use Save to stick.' } else { 'The Save window does not open here.' })
    }
}.GetNewClosure())
$form.Controls.Add($saveAs)
$form.Controls.Add($status)

$credit = New-IanitorCredit -Text 'Reads the Windows product key stored in the firmware and in the registry. It does not bypass activation. The saved file is plain text and can contain Wi-Fi passwords and (if you tick the box) BitLocker recovery keys: keep it safe.'
$credit.MaximumSize = New-Object System.Drawing.Size(620, 0)
$credit.Location = New-Object System.Drawing.Point(22, ($y + 72))
$form.Controls.Add($credit)
$form.ClientSize = New-Object System.Drawing.Size(660, ($credit.Bottom + 16))

# an error in the window is logged and shown in a bar at its foot, never in .NET's own box (IanitorCommon.ps1)
Register-IanitorErrorCatch -Tool 'keyfinder' -Form $form -RenderPng $RenderPng

if ($RenderPng) {
    $form.ShowInTaskbar = $false
    $form.Opacity = 0
    $form.Add_Shown({
        $w = $form.ClientSize.Width
        $h = $y + 110
        $bmp = New-Object System.Drawing.Bitmap($w, $h)
        $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $w, $h)))
        $bmp.Save($RenderPng, [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
        $form.Close()
    }.GetNewClosure())
    [void]$form.ShowDialog()
    "wrote $RenderPng"
    return
}

[void]$form.ShowDialog()
