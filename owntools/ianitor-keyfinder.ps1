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
    ianitor-keyfinder.ps1 -Programs <f>   # no UI: write programs.json (the app mover, 24C) and print the matches
        [-Pinget <pinget.exe>]            #   also ask pinget (live Windows only; it downloads the winget index if it has none)
        [-Catalog <w11ppi Deploy\Packs>]  #   take the w11ppi ids from that catalog
        [-Overrides <json>]               #   one PC's own choices: programs left out or installed by hand

  The app mover (24C): every installed program is matched to a pinget id and a w11ppi catalog id
  (IanitorAppMover.ps1 + ianitor-apps.json, offline), and programs.json is saved beside the record.

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1 + IanitorCommon.ps1.
#>
[CmdletBinding()]
param(
    [string]$Hive,
    [switch]$Probe,
    [string]$RenderPng,
    [string]$Save,
    [switch]$IncludeBitLocker,
    [string]$Programs,
    [string]$Pinget,
    [string]$Catalog,
    [string]$Overrides
)

$ErrorActionPreference = 'Stop'
# the shared helpers (Mount-IanitorHive / Dismount-IanitorHive, Find-IanitorStick) are needed in every mode
. "$PSScriptRoot\IanitorTheme.ps1"
. "$PSScriptRoot\IanitorCommon.ps1"
# the app mover (24C): an older stick without it keeps the record as it was
$KfAppMover = Test-Path -LiteralPath "$PSScriptRoot\IanitorAppMover.ps1"
if ($KfAppMover) { . "$PSScriptRoot\IanitorAppMover.ps1" }
$ErrorActionPreference = 'Stop'
$KfUnloadText = 'A registry file of this Windows is still open. Do not remove the disk yet. Restart this rescue system (IanitorPE) first.'

# --- the decode (long-public DigitalProductId algorithm; handles Windows 8+ keys) ---
function ConvertFrom-DigitalProductId {
    param([byte[]]$Id)
    if (-not $Id -or $Id.Length -lt 67) { return $null }
    $map = 'BCDFGHJKMPQRTVWXY2346789'
    $offset = 52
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
            # Key (the Uninstall key's name, often the product code) lets pinget's own match be used (app mover)
            $list += [pscustomobject]@{
                Name        = $v.DisplayName
                Version     = $v.DisplayVersion
                Publisher   = $v.Publisher
                InstallDate = $v.InstallDate
                Key         = $_.PSChildName
                Kind        = 'arp'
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

function Read-OfflineHive {
    # loads a dead install's SOFTWARE hive ONCE, reads key + product + programs, unloads.
    # NOTE: reg load can hit Windows error 87 for elevated processes Claude starts on this
    # laptop (findings.md). Test the offline path in the VM or Erlend's own admin shell.
    # 268: Mount-IanitorHive clears a stale mount from a killed run first; Dismount-IanitorHive retries. A failed
    # unload keeps what was read and adds UnloadFailed (the caller tells the user); it never throws the keys away.
    param([string]$HivePath)
    $readErr = 'Could not read the Windows registry on this disk. Is the disk locked by BitLocker?'
    if (-not (Test-Path -LiteralPath $HivePath)) { return @{ Error = $readErr } }
    $mount = 'IANITOR_KF'
    try { Mount-IanitorHive -Name $mount -File $HivePath }
    catch { return @{ Error = $readErr } }
    $res = $null
    try {
        $base = "HKLM:\$mount\Microsoft\Windows NT\CurrentVersion"
        $key = $null; $prod = $null
        try { $key = ConvertFrom-DigitalProductId -Id (Get-ItemProperty $base -Name DigitalProductId -ErrorAction Stop).DigitalProductId } catch {}
        try { $prod = (Get-ItemProperty $base -Name ProductName -ErrorAction SilentlyContinue).ProductName } catch {}
        $progs = Get-InstalledPrograms -Root "HKLM:\$mount"
        $office = Get-OfficeKeys -Root "HKLM:\$mount"
        $appx = @(); $winName = $null
        if ($KfAppMover) {
            try { $appx = Get-IamAppxPrograms -Root "HKLM:\$mount" } catch { $appx = @() }
            $winName = Get-IamWindowsName -Root "HKLM:\$mount"
        }
        $res = @{ Key = $key; Product = $prod; Programs = $progs; Office = $office; Appx = $appx; WindowsName = $winName; UnloadFailed = $false }
    } catch {
        $res = @{ Error = 'Could not read the Windows registry on this disk. Is the disk locked by BitLocker?'; UnloadFailed = $false }
    }
    $ok = $false
    try { $ok = Dismount-IanitorHive $mount } catch { $ok = $false }
    if (-not $ok) { $res.UnloadFailed = $true }
    return $res
}

function Read-OfflineUserPrograms {
    # app mover: programs installed for one user only (Dossier, LM Studio on erbo2) sit in that user's own registry
    # file, <drive>\Users\<name>\NTUSER.DAT. Each is opened, read and closed in turn; a file that will not open is
    # skipped (named in Skipped). UnloadFailed as in Read-OfflineHive.
    param([string]$SoftwareHive)
    $res = @{ Programs = @(); Skipped = @(); UnloadFailed = $false }
    try { $root = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $SoftwareHive))) } catch { return $res }
    $users = Join-Path $root 'Users'
    if (-not (Test-Path -LiteralPath $users)) { return $res }
    foreach ($u in @(Get-ChildItem -LiteralPath $users -Directory -ErrorAction SilentlyContinue)) {
        if (@('Default', 'Default User', 'Public', 'All Users') -contains $u.Name) { continue }
        $nt = Join-Path $u.FullName 'NTUSER.DAT'
        if (-not (Test-Path -LiteralPath $nt)) { continue }
        $mount = 'IANITOR_KFU'
        try { Mount-IanitorHive -Name $mount -File $nt } catch { $res.Skipped += $u.Name; continue }
        try { $res.Programs += @(Get-InstalledPrograms -Root "HKLM:\$mount\Software") } catch { $res.Skipped += $u.Name }
        $ok = $false
        try { $ok = Dismount-IanitorHive $mount } catch { $ok = $false }
        if (-not $ok) { $res.UnloadFailed = $true; break }
    }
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
    $inPe = Test-Path -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT'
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
    # app mover (24C): app packages, per-user programs, the Windows' name and where the list came from
    $appx = @(); $userProgs = @(); $winName = $null; $readFrom = $null; $userNote = $null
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
            $appx = @($off.Appx); $winName = $off.WindowsName
            $readFrom = $(if ($Hive) { 'hive ' + $Hive } else { $offName.ToLowerInvariant() })
            if ($KfAppMover -and -not $off.UnloadFailed) {
                $u = Read-OfflineUserPrograms -SoftwareHive $hivePath
                $userProgs = @($u.Programs)
                if ($u.UnloadFailed) { $hiveWarn = $KfUnloadText }
                if (@($u.Skipped).Count) { $userNote = 'Programs installed for one user only could not be read for: ' + (@($u.Skipped) -join ', ') + '.' }
            }
        }
    } elseif (-not $inPe) {
        foreach ($o in (Get-OfficeKeys -Root 'HKLM:\SOFTWARE')) { $keys += $o }
        foreach ($o in (Get-OfficeOspp)) { $keys += $o }
        $programs = Get-InstalledPrograms -Root 'HKLM:\SOFTWARE'
        if ($KfAppMover) {
            # this user's own programs (the other users' are in their own registry files, not open while they are out)
            $userProgs = @(Get-InstalledPrograms -Root 'HKCU:\SOFTWARE')
            try { $appx = Get-IamAppxPrograms -Root 'HKLM:\SOFTWARE' -Live } catch { $appx = @() }
            $winName = Get-IamWindowsName -Root 'HKLM:\SOFTWARE'
            $readFrom = 'live'
            $userNote = 'Programs installed for one user only: read for ' + $env:USERNAME + ' only.'
        }
    }
    if (@($userProgs).Count) { $programs = @(@($programs) + @($userProgs) | Sort-Object Name) }
    $bitlocker = Get-BitLockerKeys
    $wifi = Get-WifiProfiles
    return [pscustomobject]@{ Pc = $pc; Keys = $keys; Programs = $programs; BitLocker = $bitlocker; Wifi = $wifi; HiveWarning = $hiveWarn
                              Appx = $appx; WindowsName = $winName; ReadFrom = $readFrom; UserNote = $userNote; Moves = $null }
}

function Get-KfComputerName($Pc) {
    # the PC's name for programs.json: in the PE the computer name is the PE's own (MININT-...), so the serial then
    $n = [string]$Pc.Name
    if ((-not $n -or $n -like 'MININT-*') -and $Pc.Serial -and ([string]$Pc.Serial).Trim()) { $n = 'PC-' + ([string]$Pc.Serial).Trim() }
    if (-not $n) { $n = 'PC' }
    return $n
}

function Add-KfMoves {
    # app mover (24C): match the programs and keep the result on $Data.Moves. -PingetExe: also ask pinget (live only).
    param($Data, [string]$PingetExe, [string]$PingetAppRoot)
    if (-not $KfAppMover) { return }
    $table = Get-IamTable
    $ov = Get-IamOverrides -Path $Overrides
    $cat = @(Get-IamCatalog -PacksDir $Catalog)
    $map = @{}
    if ($PingetExe -and $Data.ReadFrom -eq 'live') { $map = Invoke-IamPingetList -Exe $PingetExe -AppRoot $PingetAppRoot }
    $all = @(@($Data.Programs) + @($Data.Appx))
    $r = Resolve-IamPrograms -Programs $all -Table $table -Overrides $ov -Catalog $cat -PingetMap $map
    $r | Add-Member -NotePropertyName TableMissing -NotePropertyValue (-not $table) -Force
    $r | Add-Member -NotePropertyName PingetAsked -NotePropertyValue ([bool]$map.Count) -Force
    $Data.Moves = $r
}

function Get-KfProgramsJson($Data) {
    return (ConvertTo-IamJson -Computer (Get-KfComputerName $Data.Pc) -Windows $Data.WindowsName -ReadFrom $Data.ReadFrom -Rows $Data.Moves.Rows)
}

function Get-RescueFileName {
    # 313: each saved record is named with the PC and the date (Anna-PC-rescue-2026-12-02.txt). In the PE the computer
    # name is the PE's own (MININT-...), so the serial number names the PC then.
    param($Pc)
    $n = [string]$Pc.Name
    if ((-not $n -or $n -like 'MININT-*') -and $Pc.Serial -and ([string]$Pc.Serial).Trim()) { $n = 'PC-' + ([string]$Pc.Serial).Trim() }
    if (-not $n) { $n = 'PC' }
    return (($n + '-rescue-' + (Get-Date -Format 'yyyy-MM-dd') + '.txt') -replace '[^\w\.-]', '_')
}

function Format-RescueRecord {
    param($Data, [switch]$IncludeBitLocker)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('Ianitor - Licence mover')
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
    if (@($Data.Wifi).Count -eq 0) { [void]$sb.AppendLine('(none - run on the live box to capture its Wi-Fi)') }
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
    if ($Data.Moves) {
        # app mover (24C): what the new Windows installs (programs.json, saved beside this file) and what was left out
        $mv = $Data.Moves
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine('== Programs for the new Windows (' + @($mv.Rows).Count + ', also in the programs file beside this one) ==')
        foreach ($r in @($mv.Rows)) {
            $pk = $(if ($r.pinget) { 'pinget ' + $r.pinget } elseif ($r.w11ppi) { 'w11ppi ' + $r.w11ppi } else { 'no package' })
            [void]$sb.AppendLine(('{0}  [{1}]  {2}' -f $r.name, $pk, (Get-IamOnNewPc $r)))
            if ($r.note) { [void]$sb.AppendLine('   ' + $r.note) }
        }
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine('== Left out of the programs file (' + @($mv.LeftOut).Count + ') ==')
        foreach ($l in @($mv.LeftOut)) { [void]$sb.AppendLine($l.Name + '  (' + $l.Why + ')') }
        if ($mv.Unlisted) { [void]$sb.AppendLine($mv.Unlisted.ToString() + ' app packages (Store / MSIX) not in Ianitor''s table: parts of Windows or drivers mostly, not listed.') }
        if ($Data.UserNote) { [void]$sb.AppendLine($Data.UserNote) }
        if ($mv.TableMissing) { [void]$sb.AppendLine('Ianitor''s program table (ianitor-apps.json) is missing: nothing could be matched.') }
    }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Read by Ianitor Licence mover. Keys: the Windows product key stored in the firmware and in the registry. No activation bypass. This file is plain text: keep it safe.')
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

function Save-KfProgramsBeside {
    # app mover (24C): programs.json beside the record (ERBO2-rescue-<date>.txt -> ERBO2-programs-<date>.json).
    # The path written, or $null (no app mover, or it could not be written).
    param([string]$RecordPath, $Data)
    if (-not $Data.Moves) { return $null }
    $p = Join-Path (Split-Path -Parent $RecordPath) (Get-IamProgramsFileName (Split-Path -Leaf $RecordPath))
    if (Save-IamJson -Path $p -Text (Get-KfProgramsJson $Data)) { return $p }
    return $null
}

function Get-KfBesideText([string]$RecordPath, $Data) {
    # the status line's second half after a save: where programs.json went, or that it failed
    if (-not $Data.Moves) { return '' }
    $pj = Save-KfProgramsBeside -RecordPath $RecordPath -Data $Data
    if ($pj) { return (' and the programs file to ' + $pj) }
    return ' (the programs file could not be written there)'
}

function Find-KfPinget {
    # pinget for "Ask pinget too": on the PATH, or where w11ppi puts it for all users (20A)
    $c = Get-Command pinget.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { return $c.Source }
    if ($env:ProgramFiles) { $p = Join-Path $env:ProgramFiles 'pinget\pinget.exe'; if (Test-Path -LiteralPath $p) { return $p } }
    return $null
}

# --- Save mode (no UI) ---
if ($Save) {
    $d = Get-RescueData
    Add-KfMoves -Data $d
    $ok = Save-RescueRecord -Path $Save -Data $d -IncludeBitLocker:$IncludeBitLocker
    if ($ok) { "wrote $Save" } else { "FAILED to write $Save" }
    if ($ok -and $d.Moves) { $pj = Save-KfProgramsBeside -RecordPath $Save -Data $d; if ($pj) { "wrote $pj" } else { 'FAILED to write the programs file beside it' } }
    if ($d.HiveWarning) { $d.HiveWarning }
    return
}

# --- Programs mode (no UI): the app mover's programs.json, and the matches printed ---
if ($Programs) {
    if (-not $KfAppMover) { 'The app mover (IanitorAppMover.ps1) is not beside this script.'; exit 1 }
    $d = Get-RescueData
    if ($Pinget) {
        if ($d.ReadFrom -ne 'live') { 'pinget is asked only about the running Windows; not asked for ' + $d.ReadFrom }
        else { 'Asking pinget (' + $Pinget + '). It downloads the winget package index into its own folder if it has none.' }
    }
    Add-KfMoves -Data $d -PingetExe $Pinget
    foreach ($r in @($d.Moves.Rows)) {
        $pk = $(if ($r.pinget) { $r.pinget } else { '-' })
        $w = $(if ($r.w11ppi) { $r.w11ppi } else { '-' })
        '{0,-34} {1,-36} {2,-26} {3,-6} {4}' -f $r.name, $pk, $w, $r.match, (Get-IamOnNewPc $r)
    }
    'Left out: ' + (@($d.Moves.LeftOut | ForEach-Object { $_.Name + ' (' + $_.Why + ')' }) -join '; ')
    if ($d.Moves.Unlisted) { 'App packages not in the table (not listed): ' + $d.Moves.Unlisted }
    if ($d.UserNote) { $d.UserNote }
    if (Save-IamJson -Path $Programs -Text (Get-KfProgramsJson $d)) { "wrote $Programs" } else { "FAILED to write $Programs"; exit 1 }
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
Add-KfMoves -Data $data
$keys = $data.Keys
$progCount = @($data.Programs).Count
$blCount = @($data.BitLocker).Count
$wifiCount = @($data.Wifi).Count
$pc = $data.Pc
$stick = Find-IanitorStick

# 318: the window title is the tile's name (1184J, 4 Dec 2026: Rescue record became Licence mover)
$form = New-IanitorForm -Title 'Ianitor - Licence mover' -Width 660 -Height (300 + 92 * $keys.Count)

$header = New-IanitorHeader -Text 'Licence mover'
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

# --- app mover (24C): what the new Windows installs, as in the page's mockup (program found, package, on the new PC)
if ($data.Moves) {
    $pgHead = New-IanitorLabel -Text 'Programs for the new Windows' -Heading
    $pgHead.Location = New-Object System.Drawing.Point(22, $y)
    $form.Controls.Add($pgHead)
    $y = $pgHead.Bottom + 4
    $lv = New-Object System.Windows.Forms.ListView
    $lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.HideSelection = $false; $lv.MultiSelect = $false
    $lv.BackColor = $IanitorTheme.SlateDark; $lv.ForeColor = $IanitorTheme.Text; $lv.BorderStyle = 'FixedSingle'
    $lv.Font = $IanitorTheme.UiFont; $lv.HeaderStyle = 'Nonclickable'
    [void]$lv.Columns.Add('Program found', 210); [void]$lv.Columns.Add('Package', 270); [void]$lv.Columns.Add('On the new PC', 116)
    $lv.Size = New-Object System.Drawing.Size(620, 210)
    $lv.Location = New-Object System.Drawing.Point(20, $y)
    $form.Controls.Add($lv)
    $y = $lv.Bottom + 6
    $pgSum = New-IanitorLabel -Text '' -Dim
    $pgSum.MaximumSize = New-Object System.Drawing.Size(620, 0)
    $pgSum.Location = New-Object System.Drawing.Point(22, $y)
    $form.Controls.Add($pgSum)
    $fillPrograms = {
        $lv.BeginUpdate(); $lv.Items.Clear()
        foreach ($r in @($data.Moves.Rows)) {
            $pk = $(if ($r.pinget) { 'pinget ' + $r.pinget } elseif ($r.w11ppi) { 'w11ppi ' + $r.w11ppi } else { 'none found' })
            $it = New-Object System.Windows.Forms.ListViewItem([string]$r.name)
            [void]$it.SubItems.Add($pk); [void]$it.SubItems.Add((Get-IamOnNewPc $r))
            $it.UseItemStyleForSubItems = $false
            $it.SubItems[2].ForeColor = $(if ($r.match -eq 'exact') { $IanitorTheme.Good } elseif ($r.match -eq 'guess') { $IanitorTheme.Warn } else { $IanitorTheme.Gold })
            if ($r.note) { $it.ToolTipText = $r.note }
            [void]$lv.Items.Add($it)
        }
        $lv.EndUpdate(); $lv.ShowItemToolTips = $true
        $rows = @($data.Moves.Rows)
        $nIn = @($rows | Where-Object { $_.pinget -or $_.w11ppi }).Count
        $t = ('{0} will install, {1} by hand. Left out: {2} (drivers, runtimes, parts of other programs; the record names them).' -f $nIn, ($rows.Count - $nIn), @($data.Moves.LeftOut).Count)
        if ($data.Moves.PingetAsked) { $t += ' pinget was asked about the rest: its matches say "check".' }
        if ($data.Moves.TableMissing) { $t = 'Ianitor''s program table (ianitor-apps.json) is missing, so nothing could be matched.' }
        $pgSum.Text = $t + ' Saving also writes the programs file (programs.json) beside the record.'
    }.GetNewClosure()
    & $fillPrograms
    $y = $pgSum.Bottom + 8
    # "Ask pinget too": only on the running Windows, and only when pinget is on this PC; it says what it downloads
    $pgExe = $(if ($data.ReadFrom -eq 'live') { Find-KfPinget } else { $null })
    if ($pgExe) {
        $askPg = New-IanitorButton -Text 'Ask pinget too' -Width 140 -Height 28
        $askPg.Location = New-Object System.Drawing.Point(20, $y)
        $askNote = New-IanitorLabel -Text ('Matches the programs not found above with pinget (' + $pgExe + '). pinget downloads the winget package index into its own folder if it has none.') -Dim
        $askNote.MaximumSize = New-Object System.Drawing.Size(460, 0)
        $askNote.Location = New-Object System.Drawing.Point(170, ($y + 2))
        $askPg.Add_Click({
            $this.Enabled = $false; $this.Text = 'Asking pinget...'
            [System.Windows.Forms.Application]::DoEvents()
            Add-KfMoves -Data $data -PingetExe $pgExe
            & $fillPrograms
            $this.Text = 'pinget asked'
        }.GetNewClosure())
        $form.Controls.Add($askPg); $form.Controls.Add($askNote)
        $y = [Math]::Max($askPg.Bottom, $askNote.Bottom) + 10
    }
}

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
        $path = Join-Path $stick ('ianitorpe\keys\' + (Get-RescueFileName $pc))
        if (Save-RescueRecord -Path $path -Data $data -IncludeBitLocker:$blBox.Checked) { $status.ForeColor = $IanitorTheme.TextDim; $status.Text = 'Saved to ' + $path + (Get-KfBesideText $path $data) }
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
            if (Save-RescueRecord -Path $dlg.FileName -Data $data -IncludeBitLocker:$blBox.Checked) { $status.ForeColor = $IanitorTheme.TextDim; $status.Text = 'Saved to ' + $dlg.FileName + (Get-KfBesideText $dlg.FileName $data) }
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
