<#
  ianitor-menu.ps1 - Ianitor's start menu, design B (Erlend, 28 Nov 2026): Cairo starts by itself, and this menu is a
  panel on Cairo's desktop in the look of the 28 Nov menu mockup (menu-mockup.png). PowerShell + WinForms +
  GDI+ only (WinPE-NetFX has WinForms; WPF is not assumed).

  Items: Install Windows (second screen: the stick's win\* folders with a setup.exe, W11PPI's folder route, and its
  iso\*.iso files, the ISO route), Linux images (only when the stick's BCD has a GRUB entry), Dossier, Command prompt;
  Restart, Shut down, Hide menu (Esc). Arrow keys, numbers, Enter, mouse. F8 shows the test-only items (ISO route test,
  Dossier DLL probe) when their scripts are in the PE.

  Modes:
    -Boot              winpeshl.ini's last app (after wpeinit and ianitor-notae.ps1): starts Cairo, shows the panel and
                       never ends; if the panel cannot run, the cmd menu ianitor-menu.cmd takes over (closing it brings
                       the panel back). winpeshl restarts the PC when its last app ends, so this one must not.
    (no mode)          show the panel; when it is already running, just bring it back (the doorway icon does this).
    -InstallFolder <d> / -InstallIso <f>   run one installer in this console (the panel starts these in a new window).
    -RenderPng <png>   test: draw the desktop + panel into a PNG (with -Width -Height -Background -Stick -TestKeys).
    -Place bottom|left|right   where the panel sits. bottom (default, Erlend 28 Nov): the main screen is a horizontal
                       strip above Cairo's dock, short titles, the selected item's subtitle on the line below; the
                       installer list stays vertical. left: over the facts list (first design). right: over the door.
  Test switches: -DryRun (print actions instead of running them), -Stick <folder> (a fake stick), -ForceLinux, -ForceStorage,
  -TestItems, -TestKeys 'Down,Enter,...' (fed to the key handler before rendering), -AutoCloseSeconds <n>.
  Restart, Shut down and Linux only act inside WinPE; on a normal PC they are always printed instead.
#>
param(
    [switch]$Boot,
    [string]$InstallFolder = '',
    [string]$InstallIso = '',
    [switch]$Unlock,
    [switch]$ForceBitLocker,
    [switch]$ForceStorage,      # test: show the storage-driver banner (307) as if a disk controller had no driver
    [string]$RenderPng = '',
    [int]$Width = 0, [int]$Height = 0,
    [string]$Background = '',
    [string]$Dir = '',
    [string]$Stick = '',
    [switch]$DryRun,
    [switch]$ForceLinux,
    [switch]$TestItems,
    [string]$TestKeys = '',
    [double]$TestRoomH = 0,     # test only (857C): the panel's room in 1080-scale pixels, to render compact / scrolling tiles
    [switch]$TestShowPlanned,   # test only (1706A): render as a developer build that shows the planned tiles
    [int]$AutoCloseSeconds = 0,
    [ValidateSet('left', 'right', 'bottom')][string]$Place = 'bottom'
)
$ErrorActionPreference = 'Stop'
# 2607A2: THE live-system test (WinPE or a LiberNT live CD), IanitorLive.ps1: on the stick in Windows\Web\Ianitor, in the
# repo in owntools\. $InPE keeps its name; it means "live system" now. Fails closed: without the file, not live.
foreach ($lv in @((Join-Path $env:SystemRoot 'Web\Ianitor\IanitorLive.ps1'), (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'owntools\IanitorLive.ps1'))) {
    if ((Get-Command Test-IanitorWinLiveSystem -ErrorAction SilentlyContinue) -or -not (Test-Path -LiteralPath $lv)) { continue }
    try { . $lv } catch { }
}
$InPE = $(try { [bool](Test-IanitorWinLiveSystem) } catch { $false })
$Sys = Join-Path $env:SystemRoot 'System32'
# 1706A: the planned tiles show only in a developer build (Build-Ianitor.ps1 leaves this flag when ShowPlanned is on)
$ShowPlanned = [bool]$TestShowPlanned -or (Test-Path -LiteralPath (Join-Path $Sys 'ianitor-showplanned.flag'))
if (-not $Dir) { $Dir = Join-Path $env:SystemRoot 'Web\Ianitor' }
if (-not $Background) { $Background = Join-Path $Dir 'desktop.png' }
$LogFile = Join-Path $env:SystemDrive 'ianitor-menu.log'
if (-not $InPE) { $LogFile = Join-Path $env:TEMP 'ianitor-menu.log' }
# one naming for Ianitor's own logs on the stick (67A, Erlend 30 Nov): <stick>\ianitorpe\logs\ianitor-<tool>-<time>.txt.
# The boot logs start on X: before the stick is known; the copies on the stick carry this session's start time.
$LogStamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$Me = $PSCommandPath

function Write-MenuLog([string]$t) {
    $line = (Get-Date -Format 'HH:mm:ss') + ' ' + $t
    try { Add-Content -Path $LogFile -Value $line -Encoding UTF8 } catch { }
    if ($DryRun -or $RenderPng) { Write-Host $line }
}

function Find-Stick {
    # 300: the stick's data drive ('E:'), or $null. The same rule as Find-IanitorStick in IanitorCommon.ps1 (the panel
    # does not load IanitorCommon): \ianitorpe\stick.id (builder sticks) or \w11ppi\stick.id (W11PPI sticks); X: and
    # network drives are never it; C: is tried last, so a patient's disk is not taken first. Kept for 15 s (289: a
    # click must not probe 23 letters); -Fresh asks again.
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

function Find-StickBootPart {
    # the stick's boot partition (the drive whose \EFI\Microsoft\Boot\BCD is the stick's boot menu), or $null.
    # A builder stick is one partition (MakeWinPEMedia /UFD): the stick's own drive, with \sources\boot.wim (300).
    # A W11PPI stick has a second, FAT boot partition with \w11ppi\boot.wim. A BCD anywhere else (a patient's ESP with
    # a letter, an unpacked installer) is never taken (285). X:, C: and network drives are never it.
    $st = Find-Stick
    if ($st -and (Test-Path -LiteralPath "$st\EFI\Microsoft\Boot\BCD") -and
        ((Test-Path -LiteralPath "$st\sources\boot.wim") -or (Test-Path -LiteralPath "$st\w11ppi\boot.wim"))) { return $st }
    foreach ($d in @(try { [System.IO.DriveInfo]::GetDrives() } catch { })) {
        try {
            $l = $d.Name.Substring(0, 1).ToUpper()
            if ($l -eq 'X' -or $l -eq 'C') { continue }
            if ($d.DriveType -eq [System.IO.DriveType]::Network -or -not $d.IsReady) { continue }
            if ([System.IO.File]::Exists($d.Name + 'EFI\Microsoft\Boot\BCD') -and [System.IO.File]::Exists($d.Name + 'w11ppi\boot.wim')) { return $l + ':' }
        } catch { }
    }
    return $null
}

function Format-Size([double]$Bytes) {
    if ($Bytes -ge 1GB) { '{0:0.0} GB' -f ($Bytes / 1GB) } else { '{0:0} MB' -f ($Bytes / 1MB) }
}

function Get-Installers([string]$StickRoot) {
    # W11PPI's folder route: win\<name>\ with a setup.exe (name from w11ppi-name.txt, else the folder name);
    # the ISO route: iso\*.iso (mounted in the PE, its own Setup runs with iso\autounattend.xml and /m:iso\oem)
    $list = @()
    if (-not $StickRoot) { return $list }
    foreach ($d in @(Get-ChildItem -LiteralPath (Join-Path $StickRoot 'win') -Directory -ErrorAction SilentlyContinue | Sort-Object Name)) {
        if (-not (Test-Path -LiteralPath (Join-Path $d.FullName 'setup.exe'))) { continue }
        $name = $d.Name
        $nf = Join-Path $d.FullName 'w11ppi-name.txt'
        if (Test-Path -LiteralPath $nf) { try { $t = (Get-Content -LiteralPath $nf -TotalCount 1).Trim(); if ($t) { $name = $t } } catch { } }
        $list += [pscustomobject]@{ Kind = 'folder'; Name = $name; Path = $d.FullName; Sub = "From the folder win\$($d.Name)" }
    }
    foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $StickRoot 'iso') -Filter *.iso -File -ErrorAction SilentlyContinue | Sort-Object Name)) {
        $list += [pscustomobject]@{ Kind = 'iso'; Name = $f.BaseName; Path = $f.FullName
                                    Sub = "From the ISO file $($f.Name) ($(Format-Size $f.Length))" }
    }
    return $list
}

function Get-BcdGuid([string]$Text) {
    $m = [regex]::Match($Text, '\{[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\}')
    if ($m.Success) { $m.Value.ToLowerInvariant() } else { $null }
}

function Find-GrubEntry {
    # A boot entry for GRUB (its description or path says grub, shim or linux) in the BCD the PC booted from (the
    # system store), else in a BCD file on a FAT drive of the stick. Element names are English in every language.
    if ($ForceLinux) { return [pscustomobject]@{ Store = $null; Guid = '{00000000-0000-0000-0000-000000000000}'; Desc = 'test' } }
    $bcdedit = Join-Path $Sys 'bcdedit.exe'
    if (-not (Test-Path $bcdedit)) { return $null }
    # 285: only the system store and the STICK's boot partition; a patient's ESP with a letter (dual boot) is never
    # searched, or "Yes, restart" would write /bootsequence into the patient's BCD
    $stores = @($null)
    $bp = Find-StickBootPart
    if ($bp) { $stores += "$bp\EFI\Microsoft\Boot\BCD" }
    foreach ($s in $stores) {
        try {
            $a = @(); if ($s) { $a += '/store', $s }
            $out = (& $bcdedit @a /enum all /v 2>&1 | Out-String)
            if ($LASTEXITCODE -ne 0) { continue }
            foreach ($b in ($out -split "(?:`r?`n){2,}")) {
                if ($b -notmatch '(?m)^identifier\s+\{') { continue }
                if ($b -match '(?im)^(description|path)\s+.*(grub|shim|linux)') {
                    $g = Get-BcdGuid ([regex]::Match($b, '(?m)^identifier\s+(\S+)').Groups[1].Value)
                    $desc = [regex]::Match($b, '(?m)^description\s+(.+)$').Groups[1].Value.Trim()
                    if ($g) { return [pscustomobject]@{ Store = $s; Guid = $g; Desc = $desc } }
                }
            }
        } catch { }
    }
    return $null
}

function Find-LockedVolume {
    # drive letters of BitLocker volumes whose Lock Status is Locked (the panicked-admin case: an encrypted disk the
    # PE cannot read yet). manage-bde + repair-bde come from WinPE-SecureStartup, already in the build. The PE is en-US,
    # so the English "Lock Status: Locked" line is parsed; note kept in findings if a non-English PE is ever built.
    if ($ForceBitLocker) { return @('Z') }
    $exe = Join-Path $Sys 'manage-bde.exe'
    if (-not (Test-Path $exe)) { return @() }
    try { $out = (& $exe -status 2>&1 | Out-String) } catch { return @() }
    return @(ConvertFrom-BdeStatus $out)
}

function ConvertFrom-BdeStatus([string]$Out) {
    # the letters whose "Lock Status" is Locked, from manage-bde -status output
    $locked = @(); $cur = $null
    foreach ($line in ($Out -split "`r?`n")) {
        $m = [regex]::Match($line, '^\s*Volume\s+([A-Za-z]):')
        if ($m.Success) { $cur = $m.Groups[1].Value.ToUpper(); continue }
        if ($cur -and $line -match 'Lock Status:\s*Locked') { $locked += $cur; $cur = $null }
    }
    return @($locked | Select-Object -Unique)
}

function Get-RecoveryKeyId([string]$Drive) {
    # 312: the Key IDs (first 8 characters of each "Numerical Password" protector's ID) of a drive, from
    # manage-bde -protectors -get. These can be read while the drive is locked.
    $exe = Join-Path $Sys 'manage-bde.exe'
    if (-not (Test-Path $exe)) { return @() }
    try { $out = (& $exe -protectors -get ($Drive.TrimEnd(':') + ':') 2>&1 | Out-String) } catch { return @() }
    return @(ConvertFrom-BdeProtectors $out)
}

function ConvertFrom-BdeProtectors([string]$Out) {
    $ids = @(); $inNum = $false
    foreach ($line in ($Out -split "`r?`n")) {
        if ($line -match '^\s*Numerical Password\s*:?\s*$') { $inNum = $true; continue }
        if ($line -match '^\s*\S.*:\s*$' -and $line -notmatch '^\s*ID\s*:') { $inNum = $false }   # the next protector's heading
        if ($inNum) {
            $m = [regex]::Match($line, '^\s*ID\s*:\s*\{?([0-9A-Fa-f]{8})-')
            if ($m.Success) { $ids += $m.Groups[1].Value.ToUpper(); $inNum = $false }
        }
    }
    return @($ids | Select-Object -Unique)
}

function ConvertTo-RecoveryKey([string]$Text) {
    # 312: the key as the tech types it - with or without dashes or spaces - into manage-bde's form (8 groups of six
    # digits, dashes between); $null when it is not 48 digits
    $d = ($Text -replace '[^0-9]', '')
    if ($d.Length -ne 48) { return $null }
    return ((0..7 | ForEach-Object { $d.Substring($_ * 6, 6) }) -join '-')
}

function Start-LockCheck {
    # 312: re-read the locked volumes WITHOUT holding up the window: manage-bde -status runs hidden into a file, and the
    # panel timer reads the file when it is done (Update-LockCheck). At most one at a time, and not more than every 5 s.
    if ($ForceBitLocker -or $RenderPng -or $DryRun) { return }
    if ($Ui.LockProc -and -not $Ui.LockProc.HasExited) { return }
    if ($Ui.LockAt -and ([DateTime]::Now - $Ui.LockAt).TotalSeconds -lt 5) { return }
    $exe = Join-Path $Sys 'manage-bde.exe'
    if (-not (Test-Path $exe)) { return }
    try {
        $Ui.LockFile = Join-Path $env:TEMP 'ianitor-bde-status.txt'
        $si = New-Object System.Diagnostics.ProcessStartInfo (Join-Path $Sys 'cmd.exe')
        $si.Arguments = '/c ""' + $exe + '" -status > "' + $Ui.LockFile + '" 2>&1"'
        $si.UseShellExecute = $false; $si.CreateNoWindow = $true
        $Ui.LockProc = [System.Diagnostics.Process]::Start($si)
        $Ui.LockAt = [DateTime]::Now
    } catch { Write-MenuLog ('BitLocker re-check: ' + $_.Exception.Message); $Ui.LockProc = $null }
}

function Update-LockCheck {
    # the timer's half of Start-LockCheck: when manage-bde is done, take its answer and redraw if the list changed.
    # Also starts a re-check when the unlock console has just closed.
    if ($Ui.UnlockProc) {
        try { if ($Ui.UnlockProc.HasExited) { $Ui.UnlockProc = $null; $Ui.LockAt = $null; Write-MenuLog 'unlock console closed: BitLocker re-check'; Start-LockCheck } } catch { $Ui.UnlockProc = $null }
    }
    if (-not $Ui.LockProc) { return }
    try { if (-not $Ui.LockProc.HasExited) { return } } catch { }
    $Ui.LockProc = $null
    try {
        $now = @(ConvertFrom-BdeStatus ([IO.File]::ReadAllText($Ui.LockFile)))
        if ((@($Ui.Locked) -join ',') -ne ($now -join ',')) {
            Write-MenuLog ('BitLocker locked volumes now: ' + $(if ($now.Count) { $now -join ', ' } else { 'none' }))
            $Ui.Locked = $now
            Update-Rows; Update-Layout
        }
    } catch { Write-MenuLog ('BitLocker re-check: ' + $_.Exception.Message) }
}

# ======================================================================================================================
# Unlock mode: runs in its own console window, started by the panel. Reads a recovery key or password and unlocks.
# ======================================================================================================================
function Invoke-Unlock {
    $ErrorActionPreference = 'Continue'
    $host.UI.RawUI.WindowTitle = 'Ianitor - Unlock BitLocker'
    $exe = Join-Path $Sys 'manage-bde.exe'
    Write-Host ''
    Write-Host '  Unlock a BitLocker drive' -ForegroundColor Cyan
    Write-Host '  ------------------------'
    # the filter strips the fake 'Z' -ForceBitLocker hands back for testing; a real locked drive lettered Z: must not
    # be dropped the same way, so it only runs when -ForceBitLocker is the reason 'Z' showed up.
    $locked = @(Find-LockedVolume)
    if ($ForceBitLocker) { $locked = @($locked | Where-Object { $_ -ne 'Z' }) }
    if (-not $locked) {
        Write-Host '  No locked BitLocker drive found. Nothing to unlock.' -ForegroundColor Yellow
        Write-Host ''; Write-Host '  Press Enter to close.'; [void](Read-Host); return
    }
    $drv = $locked[0]
    if ($locked.Count -gt 1) {
        for ($i = 0; $i -lt $locked.Count; $i++) { Write-Host ("  {0}. {1}:" -f ($i + 1), $locked[$i]) }
        $pick = Read-Host '  Which drive (number)'
        $n = 0; if ([int]::TryParse($pick, [ref]$n) -and $n -ge 1 -and $n -le $locked.Count) { $drv = $locked[$n - 1] }
    }
    Write-Host ("  Drive {0}: is locked." -f $drv)
    # 312: which key is wanted (its Key ID, the first 8 characters of the protector's ID) and where to find it. A
    # customer with a Microsoft account may have several keys online; the right one has this ID.
    $ids = @(Get-RecoveryKeyId $drv)
    if ($ids.Count) {
        foreach ($kid in $ids) { Write-Host ("  Key ID: {0}  (use the recovery key that has this ID)" -f $kid) -ForegroundColor Yellow }
    } else { Write-Host '  Key ID: not readable from this drive.' }
    Write-Host '  Personal PC:     aka.ms/myrecoverykey'
    Write-Host '  Work or school:  aka.ms/aadrecoverykey'
    Write-Host ''
    Write-Host '  1. Recovery key (48 digits)'
    Write-Host '  2. Password'
    $how = Read-Host '  How to unlock (1 or 2)'
    if ($how -eq '1') {
        $key = $null
        while (-not $key) {
            $raw = Read-Host '  Recovery key (48 digits, dashes optional)'
            $key = ConvertTo-RecoveryKey $raw
            if (-not $key) {
                $nd = ($raw -replace '[^0-9]', '').Length
                Write-Host ("  That is {0} digits; the key has 48. Type it again (dashes and spaces are fine)." -f $nd) -ForegroundColor Yellow
                if (-not $raw.Trim()) { break }
            }
        }
        if (-not $key) { Write-Host '  No key typed. Nothing was changed.'; Write-Host ''; Write-Host '  Press Enter to close.'; [void](Read-Host); return }
        $r = & $exe -unlock ($drv + ':') -RecoveryPassword $key 2>&1 | Out-String
    } else {
        # -Password with no value makes manage-bde prompt for it itself (not echoed), so the panel never holds it
        Write-Host '  Type the password when asked (it is not shown):'
        $r = & $exe -unlock ($drv + ':') -Password 2>&1 | Out-String
    }
    Write-Host ''
    Write-Host ($r.Trim())
    if ($r -match 'successfully unlocked|unlocked\.') {
        Write-Host ("  {0}: is unlocked. Open it in Dossier." -f $drv) -ForegroundColor Green
    } else {
        Write-Host ("  Could not unlock {0}:. Check the key or password, then start Unlock BitLocker again." -f $drv) -ForegroundColor Yellow
    }
    Write-Host ''; Write-Host '  Press Enter to close.'; [void](Read-Host)
}

# ======================================================================================================================
# Install mode: runs in its own console window, started by the panel
# ======================================================================================================================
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
            Say 'second try: diskpart attach vdisk ...'
            $dp = Join-Path $env:SystemDrive 'ianitor-attach.txt'
            [IO.File]::WriteAllText($dp, "select vdisk file=`"$InstallIso`"`r`nattach vdisk readonly`r`n", [Text.Encoding]::ASCII)
            # 285: only a drive letter that is NEW after the attach is the ISO; another mounted ISO or a patient's
            # unpacked installer (setup.exe + sources\install.*) on a drive that was there before is never taken
            $before = @(try { [System.IO.DriveInfo]::GetDrives() | ForEach-Object { $_.Name.Substring(0, 1).ToUpper() } } catch { })
            & diskpart.exe /s $dp | Out-Host
            for ($w = 0; $w -lt 10 -and -not $letter; $w++) {
                Start-Sleep -Seconds 1
                foreach ($l in @(try { [System.IO.DriveInfo]::GetDrives() | ForEach-Object { $_.Name.Substring(0, 1).ToUpper() } } catch { })) {
                    if ($l -in $before -or $l -eq 'X' -or "$($l):" -eq $st) { continue }
                    if ((Test-Path "$($l):\setup.exe") -and ((Test-Path "$($l):\sources\install.wim") -or (Test-Path "$($l):\sources\install.esd"))) { $letter = $l; break }
                }
            }
        }
        if ($letter) {
            Say "the ISO is $($letter):"
            $setup = "$($letter):\setup.exe"
            $ans = Join-Path $st 'iso\autounattend.xml'
            if ($st -and (Test-Path -LiteralPath $ans)) { $argv += '/unattend:' + (Q $ans) } else { Say 'no iso\autounattend.xml on the stick: Setup asks everything' }
            $oem = Join-Path $st 'iso\oem'
            if ($st -and (Test-Path -LiteralPath $oem)) { $argv += '/m:' + (Q $oem) }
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

if ($InstallFolder -or $InstallIso) { Invoke-Install; return }
if ($Unlock) { Invoke-Unlock; return }

# ======================================================================================================================
# The panel
# ======================================================================================================================
Add-Type -AssemblyName System.Drawing
if (-not $RenderPng) {
    Add-Type -AssemblyName System.Windows.Forms
    # an error inside the panel must never raise .NET's own error box (Erlend 4 Dec 2026): it goes to Invoke-MenuError
    # (the handler is added in Show-Menu). The mode can only be set before the first control exists.
    try { [System.Windows.Forms.Application]::SetUnhandledExceptionMode([System.Windows.Forms.UnhandledExceptionMode]::CatchException) } catch { }
}

function Invoke-MenuError($Err) {
    # an error in a click, a timer tick or a paint: into the menu log (copied to the stick as ianitor-menu-<time>.txt),
    # and onto the panel's message line with "You can keep working". The same error within 2 s is neither logged nor
    # shown again, so a failing paint cannot loop.
    $ex = $Err; while ($ex -is [System.Reflection.TargetInvocationException] -and $ex.InnerException) { $ex = $ex.InnerException }
    $msg = 'Unexpected error: ' + $ex.Message
    $now = Get-Date
    if ($script:MenuLastErr -and $script:MenuLastErr.Msg -eq $msg -and ($now - $script:MenuLastErr.At).TotalSeconds -lt 2) { $script:MenuLastErr.At = $now; return }
    $script:MenuLastErr = @{ Msg = $msg; At = $now }
    $st = ''; if ($ex -is [System.Management.Automation.IContainsErrorRecord] -and $ex.ErrorRecord) { $st = $ex.ErrorRecord.ScriptStackTrace }
    Write-MenuLog ($msg + "`r`n" + $ex.ToString() + $(if ($st) { "`r`n" + $st } else { '' }))
    try {
        $Ui.Message = $msg + '. You can keep working. The details are in the menu log (' + $LogFile + ').'
        if ($Ui.Form) { $Ui.Form.Invalidate() }
    } catch { }
}

$Ui = @{
    Screen = 'main'; Sel = 0; Top = 0; Confirm = $null; Message = ''; TestItems = [bool]$TestItems
    Stick = $null; Installers = @(); Linux = $null; Rows = @(); Links = @(); Hits = @()
    Px = 0; Py = 0; Pw = 0; Ph = 0; ScreenW = 0; ScreenH = 0; Form = $null; Wall = $null
    Tab = 0; InstallFrom = 'main'; Icons = @{}; TileRC = @{}; TabGeo = @(); GroupGeo = @()
    Compact = $false; TileScroll = 0; ScrollTab = -1; TileFollow = $false; TileClip = $null   # 857C
}

# ---- the tabbed launcher (Erlend, 29-30 Nov): three tabs by use case, each a grid of tiles with an icon, a name and a
# plain one-line explanation (46: "not all users are savvy"). Each tool sits on one tab only (1205A). Reached from the
# strip's "Tools" item for now (45A); the goal is that the panel opens on it (45B). Tiles whose program is not in the PE
# are left out, so a tool that is dropped from the build just disappears here.
$PsExe = Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })   # the running shell (rule of Get-IanitorPsExe, IanitorTheme.ps1, which loads later)
$Pf = Join-Path $env:SystemDrive 'Program Files'
$WebI = Join-Path $env:SystemRoot 'Web\Ianitor'
function New-OwnTool([string]$Name, [string]$Script, [string]$Desc) {
    @{ Name = $Name; Path = $PsExe; Check = (Join-Path $WebI $Script); Own = $true; Desc = $Desc
       Args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"' + (Join-Path $WebI $Script) + '"')) }
}
$Tools = @{
    'dossier'    = @{ Name = 'Dossier'; Path = (Join-Path $Pf 'Dossier\dossier.exe'); Act = 'dossier'
                      Desc = 'Browse, open and copy files on any disk or the stick' }
    # Find files (821A, built 3 Dec 2026): RodaFind, Roda's file search window, on the Data retrieval tab. Its tile
    # shows only when the build carries RodaFind.exe beside Roda.exe.
    'findfiles'  = @{ Name = 'Find files'; Path = (Join-Path $Pf 'Roda\RodaFind.exe')
                      Desc = 'Search every disk for a file by its name' }
    'regedit'    = @{ Name = 'Registry Editor'; Path = (Join-Path $env:SystemRoot 'regedit.exe')
                      Desc = 'Windows settings in the registry (for experts)' }
    # 1398A (4 Dec 2026): the tile keeps the name TestDisk and opens our window (ianitor-testdisk.ps1), marked with a
    # small raised amber "i" (Mark). A build without our window keeps the bare console tile.
    'testdisk'   = $(if (Test-Path -LiteralPath (Join-Path $WebI 'ianitor-testdisk.ps1')) {
                        $h = New-OwnTool 'TestDisk' 'ianitor-testdisk.ps1' 'Find lost partitions and make a disk start again'
                        $h.Status = 'beta'; $h.Missing = 'a VM round (1396B)'; $h.Mark = 'i'; $h
                    } else {
                        @{ Name = 'TestDisk'; Path = (Join-Path $Pf 'TestDisk\testdisk_win.exe'); Console = $true
                           Desc = 'Find lost partitions and make a disk start again' }
                    })
    # 1430B (4 Dec 2026): our TestDisk build has no QPhotoRec. The tile keeps the name PhotoRec and opens our window
    # (ianitor-photorec.ps1, PhotoRec-I) with the raised "i"; a build without it keeps the bare console PhotoRec.
    'photorec'   = $(if (Test-Path -LiteralPath (Join-Path $WebI 'ianitor-photorec.ps1')) {
                        $h = New-OwnTool 'PhotoRec' 'ianitor-photorec.ps1' 'Dig photos and documents out of a damaged disk or card'
                        $h.Status = 'beta'; $h.Missing = 'a VM round'; $h.Mark = 'i'; $h
                    } else {
                        @{ Name = 'PhotoRec'; Path = (Join-Path $Pf 'TestDisk\photorec_win.exe'); Console = $true
                           Desc = 'Dig photos and documents out of a damaged disk or card' }
                    })
    # 2480 (mockup B/D) 2483A 2486A (9 Dec 2026): the "Disk space" tile, after Disk Generalmajor: our map over gdu, with
    # WinDirStat one button away inside it. A separate tool for now (Erlend: "we can probably fold this in to another app
    # afterwards"). Beta until a VM round has run it.
    'diskspace'  = (& { $h = New-OwnTool 'Disk space' 'ianitor-diskspace.ps1' 'What fills a disk: a map of every folder and file'; $h.Status = 'beta'; $h.Missing = 'a VM round'; $h })
    'cdi'        = @{ Name = 'CrystalDiskInfo'; Path = (Join-Path $Pf 'CrystalDiskInfo\DiskInfo64.exe')
                      Desc = 'Is the disk healthy? Shows good, caution or bad from the disk''s own health data' }
    # 225A (1 Dec 2026): Disks and Sensors are two tools (Sensors is about the machine, not the drives).
    # 1207J (Erlend 4 Dec, "J for now"): the Disks tool is "Disk Generalmajor" - "Disks" said nothing on a tab called Disks
    'diskshw'    = (New-OwnTool 'Disk Generalmajor' 'ianitor-disks-hardware.ps1' 'Start here: disks, partitions, health; opens every disk tool with the disk chosen')
    # 201A (2 Dec 2026): the Hardware tool (summary, a page per part, sensors and stress) takes over from Sensors; the
    # Sensors tile shows only when a build has no Hardware tool (Unless)
    'hardware'   = (New-OwnTool 'Hardware' 'ianitor-hardware.ps1' 'What is in this PC, its sensors and a CPU stress test')
    'sensors'    = (& { $h = New-OwnTool 'Sensors' 'ianitor-sensors.ps1' 'Temperatures, fans, voltages and a CPU stress test'; $h.Unless = (Join-Path $WebI 'ianitor-hardware.ps1'); $h })
    # 1184J (Erlend 4 Dec): Rescue record is "Licence mover"; it is for reinstalling THIS PC (OEM keys belong to the PC).
    # Erlend 6 Dec 2026 23:39: Licence mover becomes "Licence transfer", to match App Transfer
    'record'     = (New-OwnTool 'Licence transfer' 'ianitor-keyfinder.ps1' 'Save this PC''s keys and program list for its reinstall')
    # 1185A (Erlend 4 Dec): App Transfer, a NEW tool coordinated with W11PPI's software stage (handover 4t); built
    # 6 Dec 2026: it writes W11PPI's hand-off, format 1 (answers 1370-1387)
    'apptransfer' = (New-OwnTool 'App Transfer' 'ianitor-apptransfer.ps1' 'List this PC''s programs, for the new Windows to install')
    # 318: a tile's name is its window's title without "Ianitor - " (Minidump reader, Licence transfer, Wi-Fi). Exception
    # 1206A: the Viper tile says "Viper"; its window keeps "Viper (disk wiper)" (1209)
    'minidump'   = (New-OwnTool 'Minidump reader' 'ianitor-minidump.ps1' 'Why did Windows crash? Reads the blue-screen reports')
    'install'    = @{ Name = 'Install Windows'; Act = 'install'; Own = $true; Always = $true
                      Desc = 'Install Windows from one of the installers on the stick' }
    'bitlocker'  = @{ Name = 'Unlock BitLocker'; Act = 'bitlocker'; Own = $true; When = 'locked'
                      Desc = 'Unlock an encrypted drive with its recovery key or password' }
    # PLANNED tools (Erlend, 30 Nov: show them while we develop): a dimmed tile marked "planned" that starts nothing.
    # 1706A (Erlend, 5 Dec 2026): shown only in a developer build (the builder's ShowPlanned switch leaves
    # System32\ianitor-showplanned.flag); a user build hides them (Test-ToolHere). Drop Planned when the tool lands.
    'bootfix'    = (& { $h = New-OwnTool 'Boot repair' 'ianitor-bootfix.ps1' 'Rebuild the boot files of a Windows that will not start'; $h.Status = 'beta'; $h.Missing = 'a real Windows to test'; $h })
    'samreset'   = (& { $h = New-OwnTool 'Account unlock' 'ianitor-accountunlock.ps1' 'Remove the password of a Windows account, or unlock it'; $h.Status = 'beta'; $h.Missing = 'a real Windows to test'; $h })
    # Windows repair (Erlend, 30 Nov: "let us start to gui dism/sfc"; 61A): DISM + the target's own SFC, offline
    'winrepair'  = (& { $h = New-OwnTool 'Windows repair' 'ianitor-winrepair.ps1' 'Check and repair system files (DISM and SFC)'; $h.Status = 'beta'; $h.Missing = 'a real Windows to test'; $h })
    # Logs (Erlend, 30 Nov, 62-69; 69A): every log in one place; the tools' "Open the log" buttons open it at that log.
    # Beta until the VM shows that the PE reads an installed Windows' event logs (63A).
    'logs'       = (& { $h = New-OwnTool 'Logs' 'ianitor-logs.ps1' "Every log from Ianitor and this PC's Windows, in one place"; $h.Status = 'beta'; $h.Missing = 'a real Windows to test'; $h })
    # The three new repair tools (212A, 1 Dec 2026). A tile shows only when the build put its script in (Test-ToolHere).
    'peroxide'   = (& { $h = New-OwnTool 'PEroxide dejunker' 'ianitor-peroxide.ps1' 'Clear caches, the old Windows folder and crash files'; $h.Status = 'beta'; $h.Missing = 'a real Windows to test'; $h })
    'virusscan'  = (& { $h = New-OwnTool 'Virus scan' 'ianitor-virusscan.ps1' 'Scan a Windows for viruses with ClamAV; quarantine with undo'; $h.Status = 'beta'; $h.Missing = 'a real Windows to test'; $h })
    'startupdoc' = (& { $h = New-OwnTool 'Startup doctor' 'ianitor-startupdoctor.ps1' 'Turn off what starts with Windows. You can undo it'; $h.Status = 'beta'; $h.Missing = 'a real Windows to test'; $h })
    # Vigil (2506-2515, 9 Dec 2026): our window over vigil.exe (Spoke-Vigil); read only. Beside the Startup doctor, which stays its own tool (2514A).
    'vigil'      = (& { $h = New-OwnTool 'Vigil' 'ianitor-vigil.ps1' 'Check a Windows for spying and open doors'; $h.Status = 'beta'; $h.Missing = 'a VM round on a real Windows'; $h })
    'pluteus'    = @{ Name = 'Pluteus'; Planned = $true; Desc = "Share this PC's files with other PCs" }
    # Wi-Fi, Web browser, Tailscale, Remote desktop, PuTTY and VNC viewer have no tile: Wi-Fi is Roda's top bar item,
    # the others are Roda's Programs menu (the builder writes that menu itself, Build-Ianitor.ps1).
    # Viper (1 Dec, Q130-141): DBAN-style wipe, own folder ianitor-footgun. Disks tab, last in "Check or change the
    # disk" (1182B). Beta until the VM wipes a scratch disk. 1206A: the tile says "Viper" (the badge cut the long name).
    'footgun'    = (& { $h = New-OwnTool 'Viper' 'ianitor-footgun.ps1' 'Disk wiper'; $h.Status = 'beta'; $h.Missing = 'a VM test on a scratch disk'; $h })
    # Fake drive check (800A-807B): no tile since 1210A/1211A (Erlend 4 Dec 2026, "more a practical afterthought than a
    # main function"). Disk Generalmajor opens it from a USB stick or SD card's card ("Fake drive check..." button).
    # Recover formatted disk (3 Dec, 808A-819A): own window over RecuperaBit (NTFS rebuild after a format), PhotoRec as
    # the second try. Beta until a real formatted disk has been read in the PE (raw disk reads untested).
    'unformat'   = (& { $h = New-OwnTool 'Salvage (recover formatted disk)' 'ianitor-unformat.ps1' 'Get the files and folders back from a disk formatted by mistake'; $h.Status = 'beta'; $h.Missing = 'a real formatted disk in the PE'; $h })
    # Effigi, Copy to a new disk (card 504, 860: Data retrieval tab): a failing disk's used space onto a new disk with
    # ddrescue, then the copy made ready to start. Beta until test 2b (real read errors) and the 526A timeout are done.
    'effigi'     = (& { $h = New-OwnTool 'Effigi' 'ianitor-effigi.ps1' 'Copy one disk onto another'; $h.Status = 'beta'; $h.Missing = 'test 2b (real read errors) and the timeout test (526A)'; $h })
    'w11di'     = @{ Name = 'Driver installer'; Planned = $true; Desc = 'Find and install missing drivers' }
    # Memory test (Erlend, 30 Nov, C with A first): Windows Memory Diagnostic, memtest.efi - already on the stick (W11PPI
    # copies the ISO's efi folder to the boot partition), Microsoft-signed so it runs with Secure Boot ON. MemTest86+
    # (GPL, thorough, Secure Boot off) follows in the stick's GRUB menu.
    'memtest'    = @{ Name = 'Memory test'; Act = 'memtest'; Own = $true; Always = $true; Icon = 'ianitor-memtest'
                      Desc = 'Restart and test the RAM for faults' }
}
# Tabs in Erlend's order (30 Nov). Rescue's groups are by PROBLEM (Erlend, 42): "something is wrong and I don't know
# what" vs "get my data off this thing". A group with an empty title draws no header;
# a group with only a Sub draws that line alone (855A/856A, 3 Dec 2026: Rescue's three groups became tabs of their own,
# named with the group titles in full; the subtitle stays as the line under the tabs).
$KbdSubText = 'Pick a layout to use now. Use "Save as the stick''s default" to keep it for next time.'
$InstallHintText = 'Arrow keys or numbers, Enter: start. Setup will ask which disk to use before it changes anything.'
$Tabs = @(
    # Tile regroup (Erlend 3-4 Dec 2026, 1167-1209): three tabs, every tool on ONE tab (1205A). Group titles stand alone,
    # no grey line after them (1203A). Command Prompt + PowerShell are on no tab (42A): desktop and Programs menu.
    # Off the panel for Roda's Programs menu (1176B, 1188): Web browser, Tailscale, Remote desktop, PuTTY, VNC viewer,
    # Wi-Fi (Roda's top bar has the Wi-Fi item now), Notepad, Command Prompt, PowerShell. They have no $Tools entry here
    # (2475): the builder writes the Programs menu itself (Build-Ianitor.ps1), not from this table.
    @{ Name = 'Disks'; Groups = @(
        # 1182B: two headed groups; Viper last in the first (it destroys). 1210A: the fake check is inside Disk Generalmajor.
        @{ Title = 'Check or change the disk'; Sub = ''
           Tools = @('diskshw', 'diskspace', 'cdi', 'testdisk', 'footgun') },
        # 1182B, 1175, 1187A: the files group (Dossier and Find files here; no separate Files tab)
        @{ Title = 'Get the files off it'; Sub = ''
           Tools = @('bitlocker', 'dossier', 'findfiles', 'effigi', 'unformat', 'photorec', 'pluteus') }) },
    # 1172, 1174A, 1183A, 1185A, 1189A: Windows, two groups. Registry Editor stays ("it has a purpose").
    @{ Name = 'Windows'; Groups = @(
        @{ Title = 'Make it start and clean it'; Sub = ''
           Tools = @('bootfix', 'winrepair', 'startupdoc', 'vigil', 'virusscan', 'peroxide', 'samreset', 'regedit', 'minidump', 'logs') },
        @{ Title = 'Put it on again'; Sub = ''
           Tools = @('record', 'apptransfer', 'install', 'w11di') }) },
    # 1186A: Hardware (Sensors when a build has no Hardware tool) and Memory test; 1204: Erlend's own line
    @{ Name = 'Hardware'; Groups = @(
        @{ Title = ''; Sub = 'It is not supposed to do that.'
           Tools = @('hardware', 'sensors', 'memtest') }) }
)

# ---- keyboard layout (Erlend, 30 Nov, C): the PE ships with US only. The default comes from <stick>\ianitorpe\keyboard.txt
# (a short name from this list, or a raw layout code such as 0414:00000414), Norwegian when the file is missing; set at
# boot before Cairo starts, and switchable from the panel's Keyboard item. The PE itself stays English.
# Time zone (Erlend, 30 Nov: "connected to the keyboard fix"): the build sets W. Europe; at boot, and when a layout is
# saved as the stick's default, the zone follows that layout. US spans several zones, so 'us' and raw codes leave it.
$Keyboards = @(
    @{ Id = 'no'; Name = 'Norwegian'; Code = '0414:00000414'; Tz = 'W. Europe Standard Time' },
    @{ Id = 'us'; Name = 'English (US)'; Code = '0409:00000409'; Tz = '' },
    @{ Id = 'uk'; Name = 'English (UK)'; Code = '0809:00000809'; Tz = 'GMT Standard Time' },
    @{ Id = 'se'; Name = 'Swedish'; Code = '041d:0000041d'; Tz = 'W. Europe Standard Time' },
    @{ Id = 'dk'; Name = 'Danish'; Code = '0406:00000406'; Tz = 'W. Europe Standard Time' },
    @{ Id = 'fi'; Name = 'Finnish'; Code = '040b:0000040b'; Tz = 'FLE Standard Time' },
    @{ Id = 'de'; Name = 'German'; Code = '0407:00000407'; Tz = 'W. Europe Standard Time' },
    @{ Id = 'fr'; Name = 'French'; Code = '040c:0000040c'; Tz = 'W. Europe Standard Time' }
)
function Set-ZoneForKeyboard([string]$Code) {
    $k = @($Keyboards | Where-Object { $_.Code -eq $Code })[0]
    if (-not $k -or -not $k.Tz) { Write-MenuLog "time zone: left as is for keyboard $Code"; return }
    if ($DryRun -or -not $InPE) { Write-Host "DRYRUN/not in a live system: would run Set-TimeZone -Id '$($k.Tz)'"; return }
    # The PC's clock chip holds LOCAL time and WinPE read it in the old zone at boot. Changing the zone alone keeps that
    # wrong UTC and shifts the shown clock (30 Nov VM: 01:44 became 10:44). So keep the local time as read: change the
    # zone, then set the local clock back to what it showed. Skip when the zone is already right.
    try {
        if ((Get-TimeZone).Id -eq $k.Tz) { Write-MenuLog ('time zone: already ' + $k.Tz); return }
        $before = Get-Date
        Set-TimeZone -Id $k.Tz -ErrorAction Stop
        [void](Set-Date -Date $before -ErrorAction Stop)
        Write-MenuLog ('time zone: ' + $k.Tz + ', local time kept at ' + $before.ToString('HH:mm:ss'))
    } catch { Write-MenuLog ('time zone ' + $k.Tz + ' failed: ' + $_.Exception.Message) }
}
function Get-KeyboardName([string]$Code) {
    foreach ($k in $Keyboards) { if ($k.Code -eq $Code) { return $k.Name } }
    return $Code
}
function Get-StickKeyboard {
    # the stick's setting: the first line that is not empty and not a # comment; a name from $Keyboards or a raw code
    $code = '0414:00000414'
    $st = Find-Stick
    $f = if ($st) { Join-Path $st 'ianitorpe\keyboard.txt' } else { $null }
    if ($f -and (Test-Path -LiteralPath $f)) {
        try {
            $line = @(Get-Content -LiteralPath $f | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -notmatch '^#' })[0]
            if ($line) {
                $hit = @($Keyboards | Where-Object { $_.Id -eq $line.ToLowerInvariant() -or $_.Name -eq $line })[0]
                if ($hit) { $code = $hit.Code }
                elseif ($line -match '^[0-9a-fA-F]{4}:[0-9a-fA-F]{8}$') { $code = $line.ToLowerInvariant() }
                else { Write-MenuLog "keyboard.txt: '$line' is not a known layout; using Norwegian" }
            }
        } catch { Write-MenuLog ('keyboard.txt: ' + $_.Exception.Message) }
    }
    return $code
}
function Set-Keyboard([string]$Code) {
    Write-MenuLog "keyboard: $Code ($(Get-KeyboardName $Code))"
    if ($DryRun -or -not $InPE) { Write-Host "DRYRUN/not in a live system: would set the keyboard layout $Code"; $Ui.Kbd = $Code; return $true }
    if (-not (Test-Path -LiteralPath (Join-Path $Sys 'wpeutil.exe'))) {
        # 2607A2 rule (no PE assumption): a live system without WinPE's wpeutil (LiberNT) - the Windows call that sets the
        # default layout for the programs started after it, plus this panel's own switch. Untried on LiberNT (no keyboard
        # check in the VM yet); a failure is shown and logged.
        $hkl = Set-ProcessKeyboard $Code
        if (Set-DefaultKeyboard $hkl) { $Ui.Kbd = $Code; return $true }
        $Ui.Message = 'Could not set the keyboard on this system (no wpeutil, and the Windows call failed).'
        return $false
    }
    $out = & (Join-Path $Sys 'wpeutil.exe') SetKeyboardLayout $Code 2>&1 | Out-String
    if ($LASTEXITCODE -eq 0) { $Ui.Kbd = $Code; [void](Set-ProcessKeyboard $Code); return $true }
    Write-MenuLog ("wpeutil SetKeyboardLayout $Code failed: " + $out.Trim())
    $Ui.Message = 'Could not set the keyboard: ' + $out.Trim()
    return $false
}
function Set-ProcessKeyboard([string]$Code) {
    # 1 Dec 2026 (VM 19:59: "still starts up with US, but switches to NO when you click"): wpeutil only reaches programs
    # started AFTER it, and this panel started before it, so the panel's own window - the one in front at boot, which the
    # top bar's keyboard item reads - stayed US. Activate the layout for this whole process too:
    # user32!LoadKeyboardLayoutW(klid, KLF_ACTIVATE 0x1 | KLF_SUBSTITUTE_OK 0x2 | KLF_SETFORPROCESS 0x100), bound with
    # Reflection.Emit like Get-SpiMethod (no compiler in WinPE). Failure is only logged.
    try {
        $klid = ($Code -split ':')[-1]
        if (-not $Ui.LoadKl) {
            $asm = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly((New-Object Reflection.AssemblyName 'IanitorKl'), 'Run')
            $tb = $asm.DefineDynamicModule('IanitorKl').DefineType('Kl', 'Public, Class')
            $m = $tb.DefinePInvokeMethod('LoadKeyboardLayoutW', 'user32.dll', [Reflection.MethodAttributes]'Public, Static, PinvokeImpl',
                [Reflection.CallingConventions]::Standard, [IntPtr], [Type[]]@([string], [uint32]),
                [Runtime.InteropServices.CallingConvention]::Winapi, [Runtime.InteropServices.CharSet]::Unicode)
            $m.SetImplementationFlags('PreserveSig')
            $Ui.LoadKl = $tb.CreateType().GetMethod('LoadKeyboardLayoutW')
        }
        $hkl = [IntPtr]$Ui.LoadKl.Invoke($null, @([string]$klid, [uint32]0x103))
        Write-MenuLog ('keyboard: this panel now uses ' + $klid + ' (HKL ' + $hkl.ToInt64().ToString('X8') + ')')
        return $hkl
    } catch { Write-MenuLog ('keyboard: could not switch the panel itself: ' + $_.Exception.Message) }
    return [IntPtr]::Zero
}
function Set-DefaultKeyboard([IntPtr]$Hkl) {
    # 2607A2, a live system without wpeutil: user32!SystemParametersInfoW(SPI_SETDEFAULTINPUTLANG 0x5A, 0, &hkl,
    # SPIF_SENDCHANGE 2): the default layout for programs started after this. -> $true / $false
    # No SPIF_UPDATEINIFILE: LiberNT refuses the whole call with it, and a live system keeps nothing anyway.
    if ($Hkl -eq [IntPtr]::Zero) { return $false }
    $mem = [IntPtr]::Zero
    try {
        $mem = [Runtime.InteropServices.Marshal]::AllocHGlobal([IntPtr]::Size)
        [Runtime.InteropServices.Marshal]::WriteIntPtr($mem, $Hkl)
        $ok = [bool]((Get-SpiMethod).Invoke($null, @([uint32]0x5A, [uint32]0, $mem, [uint32]2)))
        Write-MenuLog ('keyboard: default layout for new programs set: ' + $ok)
        return $ok
    } catch { Write-MenuLog ('keyboard: the default layout could not be set: ' + $_.Exception.Message); return $false }
    finally { if ($mem -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::FreeHGlobal($mem) } }
}
function Save-StickKeyboard([string]$Code) {
    $st = Find-Stick
    if (-not $st) { $Ui.Message = 'The stick was not found: the default was not saved.'; return }
    $id = @($Keyboards | Where-Object { $_.Code -eq $Code })[0]
    $val = if ($id) { $id.Id } else { $Code }
    $f = Join-Path $st 'ianitorpe\keyboard.txt'
    if ($DryRun) { Write-Host "DRYRUN: would write '$val' to $f"; $Ui.Message = "Saved: $(Get-KeyboardName $Code) is the stick's default."; return }
    try {
        New-Item -ItemType Directory -Force -Path (Split-Path $f) | Out-Null
        [IO.File]::WriteAllText($f, ("# Ianitor keyboard layout: no, us, uk, se, dk, fi, de, fr, or a code like 0414:00000414`r`n" + $val + "`r`n"), [Text.Encoding]::ASCII)
        $Ui.Message = "Saved: $(Get-KeyboardName $Code) is the stick's default."
        Write-MenuLog "keyboard.txt written: $val"
        Set-ZoneForKeyboard $Code
    } catch { $Ui.Message = 'Could not save on the stick: ' + $_.Exception.Message }
}

function Test-ToolHere($t) {
    if ($t.Planned) { return $ShowPlanned }   # 1706A: planned tiles only in a developer build
    if ($t.Unless -and (Test-Path -LiteralPath $t.Unless)) { return $false }   # a newer tool that replaces this one is here
    if ($RenderPng -or $DryRun) { return ($t.When -ne 'locked' -or $Ui.Locked) }
    if ($t.When -eq 'locked') { return [bool]$Ui.Locked }
    if ($t.Always) { return $true }
    $p = if ($t.Check) { $t.Check } else { $t.Path }
    return ($p -and (Test-Path -LiteralPath $p))
}

function Start-Thing([string]$What, [string]$File, [string[]]$ArgList = @(), [string]$WorkDir = '') {
    Write-MenuLog "start $What : $File $($ArgList -join ' ')"
    if ($DryRun) { Write-Host "DRYRUN: would start $File $($ArgList -join ' ')"; return $true }
    try {
        # started directly (CreateProcess), not through the shell (ShellExecute): in the second VM run (28 Nov) the panel
        # stood still for over two minutes right after starting Dossier, and the shell's COM path is the likely place
        $si = New-Object System.Diagnostics.ProcessStartInfo $File
        $si.UseShellExecute = $false
        if ($ArgList.Count) { $si.Arguments = ($ArgList | ForEach-Object { if ($_ -match '\s' -and $_ -notmatch '^"') { '"' + $_ + '"' } else { $_ } }) -join ' ' }
        if ($WorkDir -and (Test-Path $WorkDir)) { $si.WorkingDirectory = $WorkDir }
        $Ui.LastProc = [System.Diagnostics.Process]::Start($si)
        Write-MenuLog "started $What"
        return $true
    } catch {
        $Ui.Message = "Could not start ${What}: " +$_.Exception.Message
        Write-MenuLog $Ui.Message
        return $false
    }
}

function Get-PowerCommand([string]$How, [string]$SysDir = $Sys) {
    # 2607A2 rule (Erlend 10 Dec 2026: no PE assumption): WinPE's own wpeutil where it exists, else Windows' shutdown.exe
    # (LiberNT has shutdown.exe and no wpeutil, measured on its live CD). -> @(exe, args...) or $null when neither is there.
    $wpe = Join-Path $SysDir 'wpeutil.exe'
    if (Test-Path -LiteralPath $wpe) { return , @($wpe, $(if ($How -eq 'shutdown') { 'shutdown' } else { 'reboot' })) }
    $sd = Join-Path $SysDir 'shutdown.exe'
    if (Test-Path -LiteralPath $sd) { return , @($sd, $(if ($How -eq 'shutdown') { '/s' } else { '/r' }), '/t', '0') }
    return $null
}
function Invoke-PowerCommand([string]$How) {
    $c = Get-PowerCommand $How
    if (-not $c) { $Ui.Message = 'This system has neither wpeutil nor shutdown.exe: use the power button of the PC.'; Write-MenuLog $Ui.Message; return }
    Write-MenuLog ('power: ' + ($c -join ' '))
    & $c[0] @($c | Select-Object -Skip 1)
}
function Invoke-Power([string]$What) {
    Write-MenuLog "power: $What"
    if ($DryRun -or -not $InPE) { Write-Host "DRYRUN/not in a live system: would $What"; return }
    switch ($What) {
        'restart'  { Invoke-PowerCommand 'restart' }
        'shutdown' { Invoke-PowerCommand 'shutdown' }
        'linux' {
            $a = @(); if ($Ui.Linux.Store) { $a += '/store', $Ui.Linux.Store }
            $out = & (Join-Path $Sys 'bcdedit.exe') @a /bootsequence $Ui.Linux.Guid 2>&1 | Out-String
            Write-MenuLog "bcdedit /bootsequence $($Ui.Linux.Guid): $out"
            if ($LASTEXITCODE -eq 0) { Invoke-PowerCommand 'restart' } else { $Ui.Message = 'Could not set the Linux entry: ' + $out.Trim() }
        }
        'memtest' {
            # one-time boot into Windows Memory Diagnostic from the STICK's boot menu (the firmware boots the stick again
            # when it is first in the boot order; after the test it comes back to the stick's normal menu). The entry is
            # the well-known {memdiag}; made here if the stick's menu lacks it. device boot = the partition the boot
            # manager started from, so no drive letter is written into the entry.
            $bcd = Join-Path $Sys 'bcdedit.exe'
            $store = $null
            # 300: a builder stick (MakeWinPEMedia: \sources\boot.wim) or a W11PPI stick (\w11ppi\boot.wim)
            $part = Find-StickBootPart
            if ($part) { $store = "$part\EFI\Microsoft\Boot\BCD" }
            if (-not $store) { $Ui.Message = 'Memory test: the boot menu on the stick was not found. Make the stick again with the builder.';Write-MenuLog ($Ui.Message + ' (no stick drive with \EFI\Microsoft\Boot\BCD and \sources\boot.wim or \w11ppi\boot.wim)'); return }
            if (-not (Test-Path "$part\EFI\Microsoft\Boot\memtest.efi")) { $Ui.Message = 'Memory test: a file (memtest.efi) is missing on the stick. Make the stick again with the builder.'; Write-MenuLog "Memory test: $part\EFI\Microsoft\Boot\memtest.efi is missing on the stick."; return }
            $log = @()
            $null = & $bcd /store $store /enum '{memdiag}' 2>&1
            if ($LASTEXITCODE -ne 0) {
                $log += (& $bcd /store $store /create '{memdiag}' /d 'Windows Memory Diagnostic' 2>&1 | Out-String)
                $log += (& $bcd /store $store /set '{memdiag}' device boot 2>&1 | Out-String)
                $log += (& $bcd /store $store /set '{memdiag}' path '\EFI\Microsoft\Boot\memtest.efi' 2>&1 | Out-String)
                $log += (& $bcd /store $store /set '{memdiag}' locale en-US 2>&1 | Out-String)
            }
            $out = & $bcd /store $store /bootsequence '{memdiag}' 2>&1 | Out-String
            $ok = ($LASTEXITCODE -eq 0)
            Write-MenuLog ("memtest: store $store; " + (($log + $out) -join ' ').Trim())
            if ($ok) { Invoke-PowerCommand 'restart' } else { $Ui.Message = 'Could not set the memory test: ' + $out.Trim() }
        }
    }
}

function Update-Rows {
    $rows = @(); $links = @()
    if ($Ui.Screen -eq 'main') {
        # Short = the title in the horizontal strip (-Place bottom), so five items fit at 1024 x 768 (Erlend, 28 Nov)
        # the tabbed launcher, first on the strip (45A, 30 Nov)
        $rows += @{ Title = 'Tools'; Short = 'Tools'; Sub = 'All tools, sorted by task: disks, Windows, hardware'; Act = 'tools' }
        $rows += @{ Title = 'Install Windows'; Short = 'Install Windows'; Sub = 'Choose a Windows installer on the stick'; Act = 'install' }
        # keyboard layout (30 Nov, C): the subtitle says which one is on now
        $rows += @{ Title = 'Keyboard'; Short = 'Keyboard'; Sub = ('Keyboard layout now: ' + (Get-KeyboardName $Ui.Kbd) + '. Choose another.'); Act = 'keyboard' }
        if ($Ui.Linux) { $rows += @{ Title = 'Linux images'; Short = 'Linux'; Sub = 'Restart into Linux (needs Secure Boot turned off)'; Act = 'linux' } }
        # shown only when a BitLocker volume is locked (13A): the panicked admin's encrypted disk
        if ($Ui.Locked) { $rows += @{ Title = 'Unlock BitLocker'; Short = 'BitLocker'; Sub = ('Locked drives: ' +(($Ui.Locked | ForEach-Object { $_ + ':' }) -join ' ')); Act = 'bitlocker' } }
        # Restart Cairo (Erlend, 29 Nov): the panel SURVIVES a Cairo crash (wallpaper + strip stay - seen when mc's SxS
        # failure took Cairo down), so it can bring the desktop back WITHOUT a reboot - and a reboot wipes the in-memory X:.
        # Shown only when Roda is not running, so it appears exactly when the desktop has died.
        $rodaUp = [bool](Get-Process -Name Roda -ErrorAction SilentlyContinue)
        if (-not $rodaUp) { $rows += @{ Title = 'Restart desktop'; Short = 'Restart desktop'; Sub = 'Bring the desktop back without restarting the PC'; Act = 'restart-roda' } }     # 975A (3 Dec): "desktop"; Erlend 2 Dec had "Shell", never Cairo
        # Dossier and Command prompt moved off the strip to desktop/dock icons (Erlend, 28 Nov): the strip is system
        # actions now (Install, BitLocker/Linux when they apply), the tools are icons. The 'dossier'/'cmd' Act handlers
        # stay for the F8 test items and in case a row is added back.
        if ($Ui.TestItems) {
            if ($DryRun -or (Test-Path (Join-Path $Sys 'ianitor-isotest.cmd'))) {
                $rows += @{ Title = 'ISO route test'; Short = 'ISO test'; Sub = 'Test: the last iso\*.iso, log to the stick'; Act = 'isotest' } }
            # one-click read-only checks written to the stick (30 Nov: the VM takes no pasted text)
            if ($DryRun -or (Test-Path (Join-Path $Sys 'ianitor-check.ps1'))) {
                $rows += @{ Title = 'Run checks'; Short = 'Checks'; Sub = 'Test: read-only checks, written to the stick logs'; Act = 'checks' } }
            if ($DryRun -or (Test-Path (Join-Path $Sys 'ianitor-dllprobe.ps1'))) {
                $rows += @{ Title = 'Dossier DLL probe'; Short = 'DLL probe'; Sub = 'Test: DLL load check + Qt log to the stick'; Act = 'dllprobe' } }
            # restart Cairo on demand even while it runs (testing: reload settings/skin without a reboot); the recovery
            # row above covers the Cairo-is-down case, so only add this when Cairo IS up to avoid a duplicate row.
            if ($rodaUp) { $rows += @{ Title = 'Restart desktop'; Short = 'Restart desktop'; Sub = 'Test: restart the desktop while it is running'; Act = 'restart-roda' } }
        }
        # "always have a button" (Erlend, 30 Nov): the F-keys are unreliable on laptops (F8 shares Fn with airplane mode),
        # so every key action also has a clickable control. This link toggles the test items that F8 toggles.
        $testLink = if ($Ui.TestItems) { @{ Text = 'Hide test tools'; Act = 'toggle-test' } } else { @{ Text = 'Test tools (F8)'; Act = 'toggle-test' } }
        $links = @(@{ Text = 'Restart'; Act = 'ask-restart' }, @{ Text = 'Shut down'; Act = 'ask-shutdown' }, $testLink, @{ Text = 'Hide menu (Esc)'; Act = 'hide' })
        # 307: the storage banner's two buttons (drawn in the banner above the items, reached by the keys like links)
        if ($Ui.Storage -and $Place -eq 'bottom') {
            $links = @(@{ Text = 'Load driver...'; Act = 'storage-load'; Banner = $true }, @{ Text = 'What is this?'; Act = 'storage-about'; Banner = $true }) + $links
        }
    } elseif ($Ui.Screen -eq 'tools') {
        # one row per tile of the current tab, in group order (the layout puts them in a grid)
        $tab = $Tabs[$Ui.Tab]
        for ($gi = 0; $gi -lt $tab.Groups.Count; $gi++) {
            foreach ($id in $tab.Groups[$gi].Tools) {
                $t = $Tools[$id]
                if (-not $t -or -not (Test-ToolHere $t)) { continue }
                $act = if ($t.Planned) { 'planned' } elseif ($t.Act) { $t.Act } else { 'tool' }
                $rows += @{ Title = $t.Name; Sub = $t.Desc; Act = $act; Tool = $t; Group = $gi }
            }
        }
        $links = @(@{ Text = 'Back (Esc)'; Act = 'back' }, @{ Text = 'What is this?'; Act = 'aboutpe' }, @{ Text = 'Hide menu (Esc)'; Act = 'hide' })
    } elseif ($Ui.Screen -eq 'keyboard') {
        foreach ($k in $Keyboards) {
            $t = $k.Name; if ($k.Code -eq $Ui.Kbd) { $t += '   (now)' }
            $rows += @{ Title = $t; Sub = ''; Act = 'kbd-set'; Code = $k.Code }
        }
        $links = @(@{ Text = 'Back (Esc)'; Act = 'back' }, @{ Text = 'Save as the stick''s default'; Act = 'kbd-save' })
    } else {
        foreach ($i in $Ui.Installers) { $rows += @{ Title = $i.Name; Sub = $i.Sub; Act = 'run'; Item = $i } }
        $links = @(@{ Text = 'Back (Esc)'; Act = 'back' }, @{ Text = 'Look again'; Act = 'rescan' })
    }
    if ($Ui.Confirm) { $links = @(@{ Text = $Ui.Confirm.Yes; Act = 'yes' }, @{ Text = 'No (Esc)'; Act = 'no' }) }
    for ($i = 0; $i -lt $rows.Count; $i++) { $rows[$i].Key = [string]($i + 1) }
    $Ui.Rows = $rows; $Ui.Links = $links
    $n = $rows.Count + $links.Count
    if ($Ui.Sel -ge 1000) { return }     # a tab is under the mouse (tools screen); its id is 1000 + tab
    if ($Ui.Sel -ge $n) { $Ui.Sel = $n - 1 }
    if ($Ui.Sel -lt 0) { $Ui.Sel = 0 }
}

function Open-Install {
    $Ui.InstallFrom = $Ui.Screen      # Back / Esc returns to where it was opened from (the strip or the launcher)
    $Ui.Stick = Find-Stick -Fresh      # "Look again" must really look again (a stick plugged in just now)
    $Ui.Installers = @(Get-Installers $Ui.Stick)
    $Ui.Screen = 'install'; $Ui.Sel = 0; $Ui.Top = 0; $Ui.Confirm = $null
    Write-MenuLog ("install screen: stick {0}, {1} installer(s)" -f $Ui.Stick, $Ui.Installers.Count)
}

function Invoke-Act([hashtable]$Entry) {
    $Ui.Message = ''
    $ps = $PsExe
    $stickNow = Find-Stick
    $home_ = if ($stickNow) { $stickNow + '\' } else { $env:SystemDrive + '\' }
    switch ($Entry.Act) {
        'install' { Open-Install }
        'planned' { $Ui.Message = "$($Entry.Title) is planned. It is not in Ianitor yet." }
        'keyboard' {
            $Ui.Screen = 'keyboard'; $Ui.Top = 0; $Ui.Confirm = $null; $Ui.Sel = 0
            for ($k = 0; $k -lt $Keyboards.Count; $k++) { if ($Keyboards[$k].Code -eq $Ui.Kbd) { $Ui.Sel = $k } }
        }
        'kbd-set' { if (Set-Keyboard $Entry.Code) { $Ui.Message = 'Keyboard now: ' + (Get-KeyboardName $Entry.Code) } }
        'kbd-save' { Save-StickKeyboard $Ui.Kbd }
        'memtest' { $Ui.Confirm = @{ Text = 'Restart into the memory test? Ianitor runs from memory, so files saved on drive X: are erased. Save your files to the stick or another disk first.'; Yes = 'Yes, restart'; Act = 'memtest' }; $Ui.Sel = $Ui.Rows.Count }
        'tools' { $Ui.Screen = 'tools'; $Ui.Sel = 0; $Ui.Top = 0; $Ui.Confirm = $null; Write-MenuLog "tools: tab $($Tabs[$Ui.Tab].Name)" }
        'tool' {
            $t = $Entry.Tool
            $argv = @(); if ($t.Args) { $argv = @($t.Args) }
            if ($t.Console) {
                # a console tool gets its OWN console through cmd's start: started directly from this hidden panel it would
                # inherit the panel's hidden console and never show
                $ok = Start-Thing $t.Name (Join-Path $Sys 'cmd.exe') (@('/c', 'start', ('"' + $t.Name + '"'), ('"' + $t.Path + '"')) + $argv) $home_
            } else {
                $ok = Start-Thing $t.Name $t.Path $argv $home_
            }
            # the launcher stays open after starting a tool (Erlend, 30 Nov: "hold the menu open when we start from
            # that"); the tool's window opens in front of it
            if ($ok) { $Ui.Message = 'Started ' + $t.Name }
        }
        'linux' { $Ui.Confirm = @{ Text = 'Restart into the Linux menu? Secure Boot must be turned off in the PC''s firmware first, or Linux will not start. Ianitor runs from memory, so files saved on drive X: are erased. Save your files to the stick or another disk first.'; Yes = 'Yes, restart'; Act = 'linux' }; $Ui.Sel = $Ui.Rows.Count }
        'dossier' {
            $d = Join-Path $env:SystemDrive 'Program Files\Dossier\dossier.exe'
            # the folder as an argument: Dossier ignores its working folder and opened the SYSTEM profile (VM, 28 Nov).
            # A root such as D:\ is passed as D:\. (a trailing \" would escape the closing quote; no quotes are needed anyway)
            # A program started from the menu gets the screen: the menu hides, the doorway brings it back (Erlend, 28 Nov, A)
            if (Start-Thing 'Dossier' $d @(($home_.TrimEnd('\') + '\.')) $home_) { if ($Ui.Screen -eq 'tools') { $Ui.Message = 'Started Dossier' } else { Hide-Panel } }
        }
        'cmd' { if (Start-Thing 'Command Prompt' (Join-Path $Sys 'cmd.exe') @('/k', 'title Ianitor prompt') $home_) { Hide-Panel } }
        'bitlocker' {
            # the unlock front end runs in its own console (it reads a recovery key or password with Read-Host); the
            # menu hides and the doorway brings it back, like the other programs
            # 279: through cmd's start, so it gets its OWN visible console (started directly it would inherit this hidden
            # panel's console and its Read-Host would wait where nobody sees it). start /wait keeps cmd alive until the
            # console closes, so the panel knows when to re-check the locked volumes (312).
            $a = @('/c', 'start', '"Ianitor - Unlock BitLocker"', '/wait', ('"' + $ps + '"'), '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $Me + '"'), '-Unlock')
            if ($ForceBitLocker) { $a += '-ForceBitLocker' }
            if (Start-Thing 'Unlock BitLocker' (Join-Path $Sys 'cmd.exe') $a $home_) {
                $Ui.UnlockProc = $Ui.LastProc
                if ($Ui.Screen -eq 'tools') { $Ui.Message = 'Started Unlock BitLocker' } else { Hide-Panel }
            }
        }
        'isotest' { if (Start-Thing 'ISO route test' (Join-Path $Sys 'cmd.exe') @('/c', (Join-Path $Sys 'ianitor-isotest.cmd'))) { Hide-Panel } }
        'checks' {
            # its own visible console (started through cmd's start, so it does not inherit this hidden panel's console)
            if (Start-Thing 'Run checks' (Join-Path $Sys 'cmd.exe') @('/c', 'start', '"Ianitor checks"', ('"' + $ps + '"'), '-NoProfile', '-ExecutionPolicy', 'Bypass', '-NoExit', '-File', ('"' + (Join-Path $Sys 'ianitor-check.ps1') + '"')) $home_) { Hide-Panel }
        }
        'dllprobe' { if (Start-Thing 'DLL probe' $ps @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $Sys 'ianitor-dllprobe.ps1'))) { Hide-Panel } }
        'restart-roda' {
            # a crashed Cairo lingers in memory and blocks a new start (one copy only, VM 28 Nov), so kill it first, then
            # reuse Start-Roda (it re-registers the shell proxy, re-applies the work area, and waits for Roda's window).
            Write-MenuLog 'Restart Roda: killing any running Roda, then Start-Roda'
            Get-Process -Name Roda -ErrorAction SilentlyContinue | ForEach-Object { try { $_.Kill() } catch {} }
            Start-Sleep -Milliseconds 700
            try { Start-Roda } catch { Write-MenuLog ('Restart desktop: ' +$_.Exception.Message) }
        }
        'ask-restart' { $Ui.Confirm = @{ Text = 'Restart now? Ianitor runs from memory, so files saved on drive X: are erased. Save your files to the stick or another disk first.'; Yes = 'Yes, restart'; Act = 'restart' }; $Ui.Sel = $Ui.Rows.Count }
        'ask-shutdown' { $Ui.Confirm = @{ Text = 'Shut down now? Ianitor runs from memory, so files saved on drive X: are erased. Save your files to the stick or another disk first.'; Yes = 'Yes, shut down'; Act = 'shutdown' }; $Ui.Sel = $Ui.Rows.Count }
        'yes' { $c = $Ui.Confirm; $Ui.Confirm = $null; Invoke-Power $c.Act }
        'no' { $Ui.Confirm = $null }
        'toggle-test' { $Ui.TestItems = -not $Ui.TestItems }   # clickable equivalent of F8 (Erlend's "always have a button")
        'hide' { Hide-Panel }
        'aboutpe' {
            # "What is this?" - the WinPE explainer (own-tool in Web\Ianitor). Started hidden like the other own-tools;
            # the launcher stays open behind it.
            $about = Join-Path $env:SystemRoot 'Web\Ianitor\ianitor-aboutpe.ps1'
            [void](Start-Thing 'What is this?' $PsExe @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"' + $about + '"')) $home_)
        }
        'storage-load' {
            # 307: IanitorStorage.ps1 (group D2) opens a folder/INF picker and runs drvload; then look again
            if ($DryRun -or $RenderPng -or -not (Get-Command Invoke-IanitorLoadDriver -ErrorAction SilentlyContinue)) {
                $Ui.Message = 'Load driver is not available in this version of Ianitor.'
            } else {
                try {
                    $res = Invoke-IanitorLoadDriver -Owner $Ui.Form
                    if ($res -and $res.Text) { $Ui.Message = [string]$res.Text }
                    Write-MenuLog ('storage: load driver: ok=' + [bool]$res.Ok + ' ' + [string]$res.Text)
                    if ($res -and $res.Ok) { Update-StorageProblem }
                } catch { $Ui.Message = 'Load driver failed: ' + $_.Exception.Message; Write-MenuLog $Ui.Message }
            }
        }
        'storage-about' {
            $about = "Many newer laptops (Intel 11th generation and later) have Intel VMD switched on. The disk then sits behind " +
                     "a controller that needs Intel's RST / VMD driver. Until that driver is loaded, this stick cannot see the disk " +
                     "or the Windows on it. The disk is most likely fine.`r`n`r`n" +
                     "Load driver...: choose the driver folder or its .inf file, for example on another USB stick. Use the driver named " +
                     "Intel Rapid Storage Technology (F6 or VMD version) from the PC maker.`r`n`r`n" +
                     "For every start: put the driver folder in the stick's ianitorpe\drivers\storage folder. It is loaded at boot."
            if ($Ui.Form) {
                # a small Ianitor window with a rounded OK (227A: every button rounded), not the square message box
                $af = New-Object System.Windows.Forms.Form
                $af.Text = 'Ianitor - Disk controller driver'; $af.StartPosition = 'CenterScreen'; $af.TopMost = $true
                $af.FormBorderStyle = 'FixedDialog'; $af.MaximizeBox = $false; $af.MinimizeBox = $false
                $af.ClientSize = New-Object System.Drawing.Size(560, 300)
                $af.BackColor = $Col.Win; $af.ForeColor = $Col.WinText
                $af.Font = New-Object System.Drawing.Font($Family, 11)   # the panel's own Calibri (private font collection)
                $al = New-Object System.Windows.Forms.Label
                $al.Text = $about; $al.UseMnemonic = $false; $al.Location = New-Object System.Drawing.Point(20, 16)
                $al.Size = New-Object System.Drawing.Size(520, 220); $af.Controls.Add($al)
                $ab = New-Object System.Windows.Forms.Button
                $ab.Text = 'Close';$ab.Size = New-Object System.Drawing.Size(110, 32); $ab.Location = New-Object System.Drawing.Point(430, 252)
                $ab.FlatStyle = 'Flat'; $ab.FlatAppearance.BorderSize = 0; $ab.DialogResult = 'OK'
                $ab.BackColor = $Col.Amber; $ab.ForeColor = $(if ($PanelTheme -eq 'light') { $Col.Dark } else { (C 18 23 31) })
                $ab.Region = New-Object System.Drawing.Region((New-RoundPath 0 0 110 32 8))
                $af.Controls.Add($ab); $af.AcceptButton = $ab; $af.CancelButton = $ab
                [void]$af.ShowDialog($Ui.Form); $af.Dispose()
            }
            else { Write-Host $about }
        }
        'back' { Undo-Screen }
        'rescan' { Open-Install; $Ui.Sel = $Ui.Installers.Count + 1 }   # stays on "Look again"
        'run' {
            $i = $Entry.Item
            # 279: its own visible console through cmd's start (it ends with Read-Host), like the console tools
            $a = @('/c', 'start', '"Ianitor - Install Windows"', ('"' + $ps + '"'), '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $Me + '"'))
            if ($i.Kind -eq 'folder') { $a += '-InstallFolder', ('"' + $i.Path + '"') } else { $a += '-InstallIso', ('"' + $i.Path + '"') }
            if ($Stick) { $a += '-Stick', ('"' + $Stick + '"') }
            if ($DryRun) { $a += '-DryRun' }
            if (Start-Thing "installer $($i.Name)" (Join-Path $Sys 'cmd.exe') $a) { $Ui.Screen = 'main'; $Ui.Sel = 0; Hide-Panel }
        }
    }
    Update-Rows
}

function Undo-Screen {
    # one step back: install -> where it was opened from; tools -> the strip
    $to = 'main'
    if ($Ui.Screen -eq 'install' -and $Ui.InstallFrom -eq 'tools') { $to = 'tools' }
    $Ui.Screen = $to; $Ui.Sel = 0; $Ui.Top = 0; $Ui.Confirm = $null
    if ($to -eq 'main') { Start-LockCheck }     # 312: the strip is shown again
}

function Invoke-ToolsKey([string]$Key) {
    # the launcher's keys: 1-5 pick a tab (one per tab), Tab cycles them, arrows move through the grid (Down past the last row reaches
    # the links), Enter starts, Esc goes back to the strip
    $nr = $Ui.Rows.Count; $n = $nr + $Ui.Links.Count
    $Ui.TileFollow = $true      # 857C: a scrolling tile area brings the picked tile into sight
    if ($Ui.Sel -ge 1000 -and $Key -notmatch '^(Enter|Return|Space)$') { $Ui.Sel = 0 }
    function Find-Tile([int]$Row, [int]$Col) {
        $best = -1; $bd = 99
        foreach ($k in $Ui.TileRC.Keys) { $rc = $Ui.TileRC[$k]; if ($rc[0] -eq $Row) { $d = [Math]::Abs($rc[1] - $Col); if ($d -lt $bd) { $bd = $d; $best = $k } } }
        return $best
    }
    switch -regex ($Key) {
        '^(D|NumPad)([1-9])$' { $k = [int]$Matches[2] - 1; if ($k -lt $Tabs.Count) { $Ui.Tab = $k; $Ui.Sel = 0; Update-Rows } }
        '^Tab$' { $Ui.Tab = ($Ui.Tab + 1) % $Tabs.Count; $Ui.Sel = 0; Update-Rows }
        '^Left$' { if ($n) { $Ui.Sel = ($Ui.Sel - 1 + $n) % $n } }
        '^Right$' { if ($n) { $Ui.Sel = ($Ui.Sel + 1) % $n } }
        '^Down$' {
            if ($Ui.Sel -lt $nr) { $rc = $Ui.TileRC[$Ui.Sel]; $k = Find-Tile ($rc[0] + 1) $rc[1]; $Ui.Sel = if ($k -ge 0) { $k } else { $nr } }
            elseif ($n) { $Ui.Sel = [Math]::Min($n - 1, $Ui.Sel + 1) }
        }
        '^Up$' {
            if ($Ui.Sel -lt $nr) { $rc = $Ui.TileRC[$Ui.Sel]; $k = Find-Tile ($rc[0] - 1) $rc[1]; if ($k -ge 0) { $Ui.Sel = $k } }
            elseif ($nr) { $last = 0; foreach ($v in $Ui.TileRC.Values) { if ($v[0] -gt $last) { $last = $v[0] } }; $k = Find-Tile $last 0; $Ui.Sel = if ($k -ge 0) { $k } else { 0 } }
        }
        '^Home$' { $Ui.Sel = 0 }
        '^End$' { $Ui.Sel = [Math]::Max(0, $n - 1) }
        '^(Enter|Return|Space)$' {
            if ($Ui.Sel -ge 1000) { $Ui.Tab = $Ui.Sel - 1000; $Ui.Sel = 0; Update-Rows }
            elseif ($Ui.Sel -lt $nr) { Invoke-Act $Ui.Rows[$Ui.Sel] } elseif ($n) { Invoke-Act $Ui.Links[$Ui.Sel - $nr] }
        }
        '^Escape$' { Undo-Screen; Update-Rows }
        '^F8$' { $Ui.TestItems = -not $Ui.TestItems }
    }
    Update-Layout
}

function Invoke-Key([string]$Key) {
    # one key, by its WinForms name (Up, Down, Left, Right, Enter, Escape, D1..D9, NumPad1..9, F8, Home, End)
    if ($Ui.Message -and $Key -ne 'Enter') { $Ui.Message = '' }
    if ($Ui.Screen -eq 'tools' -and -not $Ui.Confirm) { Invoke-ToolsKey $Key; return }
    $n = $Ui.Rows.Count + $Ui.Links.Count
    switch -regex ($Key) {
        '^(Up|Left)$' { if ($n) { $Ui.Sel = ($Ui.Sel - 1 + $n) % $n } }
        '^(Down|Right|Tab)$' { if ($n) { $Ui.Sel = ($Ui.Sel + 1) % $n } }
        '^Home$' { $Ui.Sel = 0 }
        '^End$' { $Ui.Sel = [Math]::Max(0, $n - 1) }
        '^(Enter|Return|Space)$' {
            if ($Ui.Sel -lt $Ui.Rows.Count) { Invoke-Act $Ui.Rows[$Ui.Sel] } elseif ($n) { Invoke-Act $Ui.Links[$Ui.Sel - $Ui.Rows.Count] }
        }
        '^Escape$' {
            if ($Ui.Confirm) { $Ui.Confirm = $null; Update-Rows }
            elseif ($Ui.Screen -ne 'main') { Undo-Screen; Update-Rows }
            else { Hide-Panel }
        }
        '^F8$' { $Ui.TestItems = -not $Ui.TestItems; Update-Rows }
        '^(D|NumPad)([1-9])$' {
            if ($Ui.Confirm) { break }
            $k = [int]$Matches[2] - 1
            if ($k -lt $Ui.Rows.Count) { $Ui.Sel = $k; Invoke-Act $Ui.Rows[$k] }
        }
    }
    Update-Layout
}

# ---- drawing ----------------------------------------------------------------------------------------------------
$pfc = New-Object System.Drawing.Text.PrivateFontCollection
foreach ($f in @('calibri.ttf', 'calibrib.ttf')) {
    $p = Join-Path $Dir "fonts\$f"; if (-not (Test-Path $p)) { $p = Join-Path $Dir $f }
    if (Test-Path $p) { try { $pfc.AddFontFile($p) } catch { } }
}
$Family = if ($pfc.Families.Count) { $pfc.Families[0] } else { New-Object System.Drawing.FontFamily 'Segoe UI' }
$BoldOk = $Family.IsStyleAvailable([System.Drawing.FontStyle]::Bold)

function C([int]$r, [int]$g, [int]$b, [int]$a = 255) { [System.Drawing.Color]::FromArgb($a, $r, $g, $b) }
# 858B/859A (Erlend, 3 Dec 2026; replaces 850A): the panel follows the theme picked in Roda Settings, like every Ianitor
# window. The pick is IanitorTheme.ps1's Get-IanitorThemeName (the stick's ianitorpe\roda\settings.json first, then
# %LOCALAPPDATA%\Roda\settings.json; IANITOR_THEME=light|dark overrides), read once at start: no live repaint.
# The panel only takes the theme's name from that file; its own table below stays the panel's (it draws on the wallpaper).
$PanelTheme = 'dark'
$ThemeFile = @((Join-Path $Dir 'IanitorTheme.ps1'), (Join-Path $PSScriptRoot '..\..\owntools\IanitorTheme.ps1')) |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if ($ThemeFile) { try { . $ThemeFile; if ($IanitorThemeName -eq 'light') { $PanelTheme = 'light' } } catch { Write-MenuLog ('theme: ' + $_.Exception.Message) } }
elseif ([string]$env:IANITOR_THEME -match '^\s*light\s*$') { $PanelTheme = 'light' }
# Dark = the text on an amber fill; Win/WinText = the panel's own small windows (the disk-controller note).
if ($PanelTheme -eq 'light') {
    # Ianitor Light's colours (Roda Themes\Ianitor Light.xaml): white panel, gold #8A6410 (852A), #1D2330 text
    $Col = @{ Text = (C 29 35 48); Amber = (C 138 100 16); Grey = (C 99 107 125); Dim = (C 122 130 148); Dark = (C 255 255 255)
              Panel = (C 255 255 255); PanelLine = (C 185 191 204); Row = (C 245 246 250); RowLine = (C 217 221 231); RowSel = (C 236 223 189)
              KeyBox = (C 217 221 231); Banner = (C 138 100 16 26); Win = (C 255 255 255); WinText = (C 29 35 48) }
} else {
    $Col = @{ Text = (C 236 235 230); Amber = (C 232 163 61); Grey = (C 154 163 178); Dim = (C 95 104 120); Dark = (C 23 28 39)
              Panel = (C 16 20 29 250); PanelLine = (C 60 68 84); Row = (C 255 255 255 14); RowLine = (C 70 78 94); RowSel = (C 232 163 61 38)
              KeyBox = (C 60 68 84); Banner = (C 232 163 61 30); Win = (C 23 28 39); WinText = (C 230 233 239) }
}
Write-MenuLog ('theme: ' + $PanelTheme)

function Get-Scale { $Ui.ScreenH / 1080.0 }
function New-F([double]$Size, [switch]$Bold) {
    $st = if ($Bold -and $BoldOk) { [System.Drawing.FontStyle]::Bold } else { [System.Drawing.FontStyle]::Regular }
    New-Object System.Drawing.Font $Family, ([single]($Size * (Get-Scale))), $st, ([System.Drawing.GraphicsUnit]::Pixel)
}
function New-RoundPath([single]$x, [single]$y, [single]$w, [single]$h, [single]$r) {
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = 2 * $r
    $p.AddArc($x, $y, $d, $d, 180, 90); $p.AddArc($x + $w - $d, $y, $d, $d, 270, 90)
    $p.AddArc($x + $w - $d, $y + $h - $d, $d, $d, 0, 90); $p.AddArc($x, $y + $h - $d, $d, $d, 90, 90)
    $p.CloseFigure(); $p
}
$MeasureBmp = New-Object System.Drawing.Bitmap 1, 1
$MeasureG = [System.Drawing.Graphics]::FromImage($MeasureBmp)
$MeasureG.TextRenderingHint = 'AntiAlias'
function Measure-W([string]$t, $font) { $MeasureG.MeasureString($t, $font, [System.Drawing.PointF]::new(0, 0), [System.Drawing.StringFormat]::GenericTypographic).Width }

function Get-MsgExtra([double]$s, [double]$PanelW) {
    # 949A/955A: the confirm question and the message line are longer now and wrap instead of running off the panel;
    # this is the height they take beyond the single line the layout always reserved (0 for a one-line text)
    $t = ''
    if ($Ui.Confirm) { $t = [string]$Ui.Confirm.Text } elseif ($Ui.Message) { $t = [string]$Ui.Message }
    if (-not $t) { return 0 }
    $room = $PanelW - 2 * 24 * $s
    $lines = [Math]::Min(4, [Math]::Max(1, [int][Math]::Ceiling($MeasureG.MeasureString($t, $Ui.Fonts.Sub).Width * 1.05 / $room)))
    return ($lines - 1) * 26 * $s
}

function Get-RowTitle($row, [bool]$strip) { if ($strip -and $row.Short) { $row.Short } else { $row.Title } }

# tile completeness (Erlend, 30 Nov: "know what is feature-complete, and what is missing"): 'ready' (done), 'beta' (built
# but still in test, $t.Missing names the gap) or 'planned' (not built - the dashed, dimmed tile). Planned implies 'planned'.
function Get-ToolStatus($t) {
    if (-not $t) { return 'ready' }
    if ($t.Planned) { return 'planned' }
    if ($t.Status) { return [string]$t.Status }
    return 'ready'
}

function Update-LayoutStrip([double]$s, [double]$tx, [double]$pad) {
    # -Place bottom, main screen: the items side by side in a strip just above Cairo's dock, from the text's left edge,
    # so neither the facts nor the door is covered (Erlend, 28 Nov). Other screens keep the vertical list.
    $sw = $Ui.ScreenW; $sh = $Ui.ScreenH
    $nr = $Ui.Rows.Count; $Ui.Top = 0
    $pad = 16 * $s; $gap = 12 * $s; $bh = 56 * $s      # slimmer than the list, to stay below the facts and build line
    $left = $tx - $pad
    $avail = $sw - 30 * $s - $left - 2 * $pad
    # titles only, each item as wide as its title; the selected item's subtitle shows on the line below. With many items
    # (the test tools add four) a single row overflowed and the titles were cut to "Inst.../Che..." (Erlend, 30 Nov:
    # "rather hard to read"), so the strip now WRAPS to further rows at natural width - nothing is squeezed or cut.
    # (measured with DrawString's own default format, not Measure-W's tight one, or the titles get cut)
    $nat = @(foreach ($row in $Ui.Rows) { 16 * $s + 38 * $s + 20 * $s + $MeasureG.MeasureString((Get-RowTitle $row $true), $Ui.Fonts.ITitle).Width + 20 * $s })
    $maxRowW = [Math]::Max($avail, 320 * $s)
    $hits = @(); $Ui.RowGeo = @()
    $xx = $pad; $yy = $pad; $rowMaxX = $pad
    # 307: the storage banner first, above the items: two lines of text and its two buttons
    $Ui.BannerGeo = $null
    $bannerW = 0
    if ($Ui.Storage) {
        $bl1 = $MeasureG.MeasureString($Ui.StorageLines[0], $Ui.Fonts.BTitle).Width
        $bl2 = $MeasureG.MeasureString($Ui.StorageLines[1], $Ui.Fonts.ISub).Width
        $bannerW = [Math]::Max($bl1, $bl2) + 72 * $s + 2 * $pad
        $bh0 = 26 * $s + 24 * $s + 12 * $s + 40 * $s + 14 * $s
        $Ui.BannerGeo = [System.Drawing.RectangleF]::new($pad, $pad, 0, $bh0)    # width set below, once the panel width is known
        $yy = $pad + $bh0 + $gap
    }
    for ($i = 0; $i -lt $nr; $i++) {
        $iw = [Math]::Min($nat[$i], $maxRowW)
        if ($i -gt 0 -and ($xx - $pad + $iw) -gt $maxRowW) { $xx = $pad; $yy += $bh + $gap }   # wrap to the next row
        $r = [System.Drawing.RectangleF]::new($xx, $yy, $iw, $bh)
        $Ui.RowGeo += , @($i, $r); $hits += , @($i, $r)
        $xx += $iw + $gap
        if (($xx - $gap) -gt $rowMaxX) { $rowMaxX = $xx - $gap }
    }
    $stripBottom = $yy + $bh
    $Ui.Strip = $true
    # wide enough for the items, the links row AND the widest subtitle, so nothing is cut (Erlend, 29 Nov: the strip
    # looked "mini" and the right-hand hint was cut to "Cho..."). The subtitle now gets its own readable line below the
    # items instead of being squeezed to the right of the links.
    $linksW = $pad
    foreach ($lnk in $Ui.Links) { if (-not $lnk.Banner) { $linksW += (Measure-W $lnk.Text $Ui.Fonts.Link) + 30 * $s } }
    $linksW += $pad - 30 * $s
    $maxSub = 0
    foreach ($row in $Ui.Rows) { if ($row.Sub) { $sw2 = $MeasureG.MeasureString($row.Sub, $Ui.Fonts.ISub).Width; if ($sw2 -gt $maxSub) { $maxSub = $sw2 } } }
    $Ui.Pw = [int][Math]::Max([Math]::Max([Math]::Max($rowMaxX + $pad, 520 * $s), [Math]::Max($linksW, $maxSub + 2 * $pad)), $bannerW)
    if ($Ui.BannerGeo) { $Ui.BannerGeo = [System.Drawing.RectangleF]::new($pad, $pad, $Ui.Pw - 2 * $pad, $Ui.BannerGeo.Height) }
    $y = $stripBottom + 8 * $s
    $Ui.MsgY = $y
    $anySub = @($Ui.Rows | Where-Object { $_.Sub }).Count -gt 0
    if ($Ui.Confirm -or $Ui.Message -or $anySub) { $y += 30 * $s + (Get-MsgExtra $s $Ui.Pw) }
    $Ui.LinkY = $y
    $lx = $pad
    $Ui.LinkGeo = @()
    $bx = $pad + 56 * $s     # the banner's buttons: under its text, after the warning mark
    for ($k = 0; $k -lt $Ui.Links.Count; $k++) {
        $lw = Measure-W $Ui.Links[$k].Text $Ui.Fonts.Link
        if ($Ui.Links[$k].Banner -and $Ui.BannerGeo) {
            $by = $Ui.BannerGeo.Y + 26 * $s + 24 * $s + 16 * $s
            $r = [System.Drawing.RectangleF]::new($bx, $by, $lw + 32 * $s, 40 * $s)
            $Ui.LinkGeo += , @(($nr + $k), $r, ($bx + 16 * $s), $true)
            $hits += , @(($nr + $k), $r)
            $bx += $lw + 32 * $s + 12 * $s
            continue
        }
        $r = [System.Drawing.RectangleF]::new($lx - 4 * $s, $y - 2 * $s, $lw + 8 * $s, 34 * $s)
        $Ui.LinkGeo += , @(($nr + $k), $r, $lx)
        $hits += , @(($nr + $k), $r)
        $lx += $lw + 30 * $s
    }
    $Ui.HintRight = $false; $Ui.HintY = $y
    $Ui.Ph = [int]($y + 34 * $s + $pad)
    $Ui.Px = [int]$left
    $Ui.Py = [int]($sh * 0.95 - $Ui.Ph - 8 * $s)     # Cairo's dock takes about the bottom 5%
    $Ui.Hits = $hits
    if ($Ui.Form) {
        $Ui.Form.SetBounds($Ui.Px, $Ui.Py, $Ui.Pw, $Ui.Ph)
        $Ui.Form.Invalidate()
    }
}

function Test-TallTile($t) {
    # 1208A (Erlend 4 Dec): a beta tile with a "Missing:" line keeps TWO description lines, so its grid row is taller
    return ((Get-ToolStatus $t) -eq 'beta' -and [bool]$t.Missing)
}

function Get-TabTilesHeight([int]$TabIndex, [double]$s, [double]$th, [double]$gy, [double]$tallX = 0) {
    # the height a tab's groups and tiles take, by the same rules as the layout below (group title 32, rows of three,
    # a row with a tall tile is $tallX higher, 8 after each group); tools not on this PC are left out, as in the rows
    $h = 0
    $tab = $Tabs[$TabIndex]
    for ($gi = 0; $gi -lt $tab.Groups.Count; $gi++) {
        $ids = @($tab.Groups[$gi].Tools | Where-Object { $Tools[$_] -and (Test-ToolHere $Tools[$_]) })
        if (-not $ids.Count) { continue }
        if ($tab.Groups[$gi].Title -or $tab.Groups[$gi].Sub) { $h += 32 * $s }
        for ($k = 0; $k -lt $ids.Count; $k += 3) {
            $rh = $th
            if ($tallX -gt 0) { foreach ($id in @($ids[$k..([Math]::Min($k + 3, $ids.Count) - 1)])) { if (Test-TallTile $Tools[$id]) { $rh = $th + $tallX } } }
            $h += $rh + $gy
        }
        $h += 8 * $s
    }
    return $h
}

function Update-LayoutTools([double]$s, [double]$tx) {
    # the launcher: tab buttons, then each group's header and its tiles in a grid of three columns; the links below.
    # Tile = icon + bold name + a plain explanation of up to two lines (46: A + B). Ids: tile i = row i, link = rows + k,
    # tab t = 1000 + t (mouse only; the keys 1-5 pick tabs).
    $pad = 24 * $s; $cols = 3; $tw = 330 * $s; $th = 96 * $s; $gx = 12 * $s; $gy = 10 * $s
    $tallX = 22 * $s   # 1208A: one more description line (TDesc, 17 px) on a beta tile's row; none on compact tiles
    # 857C (3 Dec 2026): a tab too tall for the screen first gets compact tiles (the name and one line), and if it is
    # still too tall the tile area scrolls (wheel, scroll bar, the arrow keys follow the picked tile)
    $roomH = $Ui.ScreenH * 0.95 - 42 * $s                              # the most the panel may be (its clamps below)
    if ($TestRoomH -gt 0) { $roomH = $TestRoomH * $s }                 # test only: pretend the screen has less room
    $fixedH = 2 * $pad + 54 * $s + 34 * $s + 40 * $s + 26 * $s          # tabs, message line, links, hint
    $tallest = 0
    for ($t = 0; $t -lt $Tabs.Count; $t++) { $tallest = [Math]::Max($tallest, (Get-TabTilesHeight $t $s $th $gy $tallX)) }
    $Ui.Compact = ($fixedH + $tallest -gt $roomH)
    if ($Ui.Compact) {
        $th = 64 * $s; $tallest = 0; $tallX = 0
        for ($t = 0; $t -lt $Tabs.Count; $t++) { $tallest = [Math]::Max($tallest, (Get-TabTilesHeight $t $s $th $gy)) }
    }
    $view = 0; if ($fixedH + $tallest -gt $roomH) { $view = [Math]::Max($th + $gy + 32 * $s, $roomH - $fixedH) }
    if ($Ui.ScrollTab -ne $Ui.Tab) { $Ui.TileScroll = 0; $Ui.ScrollTab = $Ui.Tab }
    $Ui.Pw = [int](2 * $pad + $cols * $tw + ($cols - 1) * $gx)
    $hits = @(); $Ui.TabGeo = @(); $Ui.GroupGeo = @(); $Ui.RowGeo = @(); $Ui.TileRC = @{}; $Ui.Top = 0
    $y = $pad; $x = $pad
    for ($t = 0; $t -lt $Tabs.Count; $t++) {
        $label = '{0}  {1}' -f ($t + 1), $Tabs[$t].Name
        $w = (Measure-W $label $Ui.Fonts.Tab) + 32 * $s
        $r = [System.Drawing.RectangleF]::new($x, $y, $w, 40 * $s)
        $Ui.TabGeo += , @($t, $r, $label); $hits += , @((1000 + $t), $r)
        $x += $w + 10 * $s
    }
    $y += 40 * $s + 14 * $s
    # every tab gets the height of the tallest, so the panel and the links below do not jump when the tab changes
    # (Erlend, 30 Nov, A); the shorter tabs get the room at the bottom
    $tilesTop = $y
    $tab = $Tabs[$Ui.Tab]
    $rowN = 0
    for ($gi = 0; $gi -lt $tab.Groups.Count; $gi++) {
        $idx = @(for ($i = 0; $i -lt $Ui.Rows.Count; $i++) { if ($Ui.Rows[$i].Group -eq $gi) { $i } })
        if (-not $idx.Count) { continue }
        $grp = $tab.Groups[$gi]
        if ($grp.Title -or $grp.Sub) { $Ui.GroupGeo += , @($grp.Title, $grp.Sub, $y); $y += 32 * $s }
        for ($k = 0; $k -lt $idx.Count; $k += $cols) {
            $part = @($idx[$k..([Math]::Min($k + $cols, $idx.Count) - 1)])
            $rh = $th
            if ($tallX -gt 0) { foreach ($i in $part) { if (Test-TallTile $Ui.Rows[$i].Tool) { $rh = $th + $tallX } } }
            $c = 0
            foreach ($i in $part) {
                $r = [System.Drawing.RectangleF]::new($pad + $c * ($tw + $gx), $y, $tw, $rh)
                $Ui.RowGeo += , @($i, $r); $Ui.TileRC[$i] = @($rowN, $c)
                $c++
            }
            $y += $rh + $gy; $rowN++
        }
        $y += 8 * $s
    }
    $Ui.TileClip = $null
    if ($view -gt 0) {
        # scrolling: keep the picked tile in sight after a key, then move every tile and group line up by the scroll
        $maxScroll = [Math]::Max(0, ($y - $tilesTop) - $view)
        if ($Ui.TileFollow) {
            foreach ($rg in $Ui.RowGeo) {
                if ($rg[0] -ne $Ui.Sel) { continue }
                $top = $rg[1].Y - $tilesTop; $bot = $rg[1].Bottom - $tilesTop
                if ($top - 32 * $s -lt $Ui.TileScroll) { $Ui.TileScroll = $top - 32 * $s }
                if ($bot + $gy -gt $Ui.TileScroll + $view) { $Ui.TileScroll = $bot + $gy - $view }
            }
        }
        $Ui.TileScroll = [Math]::Min($maxScroll, [Math]::Max(0, $Ui.TileScroll))
        $off = $Ui.TileScroll
        $Ui.RowGeo = @(foreach ($rg in $Ui.RowGeo) { , @($rg[0], [System.Drawing.RectangleF]::new($rg[1].X, $rg[1].Y - $off, $rg[1].Width, $rg[1].Height)) })
        $Ui.GroupGeo = @(foreach ($gg in $Ui.GroupGeo) { , @($gg[0], $gg[1], ($gg[2] - $off)) })
        $Ui.TileClip = [System.Drawing.RectangleF]::new(0, $tilesTop - 4 * $s, $Ui.Pw, $view + 4 * $s)
        $Ui.TileView = $view; $Ui.TileContentH = ($y - $tilesTop); $Ui.TilesTop = $tilesTop; $Ui.TileScrollMax = $maxScroll
        $y = $tilesTop + $view + 8 * $s
    } else {
        $Ui.TileScroll = 0
        $y = [Math]::Max($y, $tilesTop + $tallest)
    }
    $Ui.TileFollow = $false
    # tile hits: only where a tile can be seen (a scrolled-away tile takes no click)
    foreach ($rg in $Ui.RowGeo) {
        $r = $rg[1]
        if ($Ui.TileClip) { $r = [System.Drawing.RectangleF]::Intersect($r, $Ui.TileClip); if ($r.Height -le 0) { continue } }
        $hits += , @($rg[0], $r)
    }
    $Ui.MsgY = $y
    if ($Ui.Confirm -or $Ui.Message) { $y += 34 * $s + (Get-MsgExtra $s $Ui.Pw) }
    $nr = $Ui.Rows.Count
    $Ui.LinkY = $y; $lx = $pad; $Ui.LinkGeo = @()
    for ($k = 0; $k -lt $Ui.Links.Count; $k++) {
        $lw = Measure-W $Ui.Links[$k].Text $Ui.Fonts.Link
        $r = [System.Drawing.RectangleF]::new($lx - 4 * $s, $y - 2 * $s, $lw + 8 * $s, 34 * $s)
        $Ui.LinkGeo += , @(($nr + $k), $r, $lx); $hits += , @(($nr + $k), $r)
        $lx += $lw + 30 * $s
    }
    $Ui.HintY = $y + 40 * $s
    $Ui.Ph = [int]($Ui.HintY + 26 * $s + $pad)
    # where the strip's text starts, but kept on screen; its foot stays above Cairo's dock and its top below the menu bar
    $sw = $Ui.ScreenW; $sh = $Ui.ScreenH
    $Ui.Px = [int][Math]::Max(10 * $s, [Math]::Min($tx - $pad, $sw - $Ui.Pw - 10 * $s))
    $Ui.Py = [int][Math]::Max(34 * $s, [Math]::Min($sh * 0.17 + 236 * $s - $pad, $sh * 0.95 - $Ui.Ph - 8 * $s))
    $Ui.Hits = $hits
    if ($Ui.Form) {
        $Ui.Form.SetBounds($Ui.Px, $Ui.Py, $Ui.Pw, $Ui.Ph)
        $Ui.Form.Invalidate()
    }
}

function Get-ToolIcon($t) {
    # the program's own icon (the first icon in the exe), or the Ianitor doorway for our own tools; cached. $null = draw
    # the name's first letter instead (a tool whose icon cannot be read, or a render on a PC without the PE's files).
    # an own tool with an icon of its own (1 Dec 2026, Viper): <script name>.ico beside its script
    $ownIco = $null
    # (looked up in $Dir, where ianitor.ico is too: X:\Windows\Web\Ianitor in the PE, a test folder in a render)
    # (305: art\Make-ToolIcons.ps1 makes one per own tool; a tool with no script of its own, the memory test, names its
    # icon with Icon = '<base name>')
    $icoBase = if ($t.Icon) { [string]$t.Icon } elseif ($t.Check) { [IO.Path]::GetFileNameWithoutExtension([string]$t.Check) } else { $null }
    if ($t.Own -and $icoBase) { try { $c = Join-Path $Dir ($icoBase + '.ico'); if (Test-Path -LiteralPath $c) { $ownIco = $c } } catch { } }
    $key = if ($ownIco) { $ownIco } elseif ($t.Own) { '*own' } else { [string]$t.Path }
    if ($Ui.Icons.ContainsKey($key)) { return $Ui.Icons[$key] }
    $bmp = $null
    try {
        if ($ownIco) { $i = New-Object System.Drawing.Icon $ownIco, 48, 48; $bmp = $i.ToBitmap(); $i.Dispose() }
        elseif ($t.Own) {
            $ico = Join-Path $Dir 'ianitor.ico'
            if (Test-Path $ico) { $i = New-Object System.Drawing.Icon $ico, 48, 48; $bmp = $i.ToBitmap(); $i.Dispose() }
        } elseif ($t.Path -and (Test-Path -LiteralPath $t.Path)) {
            $i = [System.Drawing.Icon]::ExtractAssociatedIcon($t.Path); if ($i) { $bmp = $i.ToBitmap(); $i.Dispose() }
        }
    } catch { Write-MenuLog ("icon $($t.Name): " + $_.Exception.Message) }
    $Ui.Icons[$key] = $bmp
    return $bmp
}

function Draw-Tools([System.Drawing.Graphics]$g, $brush) {
    $s = Get-Scale; $pad = 24 * $s; $F = $Ui.Fonts
    foreach ($tg in $Ui.TabGeo) {
        $t = $tg[0]; $r = $tg[1]
        $on = ($t -eq $Ui.Tab); $hover = ($Ui.Sel -eq 1000 + $t)
        $rp = New-RoundPath $r.X $r.Y $r.Width $r.Height (9 * $s)
        $g.FillPath($(if ($on) { $brush.Amber } else { $brush.Row }), $rp)
        if ($hover -and -not $on) { $g.DrawPath((New-Object System.Drawing.Pen $Col.Amber, ([single](2 * $s))), $rp) }
        $sf = New-Object System.Drawing.StringFormat; $sf.Alignment = 'Center'; $sf.LineAlignment = 'Center'
        $g.DrawString($tg[2], $F.Tab, $(if ($on) { $brush.Dark } else { $brush.Text }), $r, $sf)
    }
    if ($Ui.TileClip) { $g.SetClip($Ui.TileClip) }   # 857C: a scrolling tile area draws inside its own box
    foreach ($gg in $Ui.GroupGeo) {
        if (-not $gg[0]) {   # a tab's own line (856A): the subtitle alone, no "- "
            $g.DrawString($gg[1], $F.GSub, $brush.Grey, [single]$pad, [single]($gg[2] + 2 * $s)); continue
        }
        $g.DrawString($gg[0], $F.GHead, $brush.Amber, [single]$pad, [single]$gg[2])
        if ($gg[1]) {
            $hx = $pad + $MeasureG.MeasureString($gg[0], $F.GHead).Width + 8 * $s
            $g.DrawString(('- ' + $gg[1]), $F.GSub, $brush.Grey, [single]$hx, [single]($gg[2] + 2 * $s))
        }
    }
    foreach ($rg in $Ui.RowGeo) {
        $i = $rg[0]; $r = $rg[1]; $row = $Ui.Rows[$i]; $sel = ($i -eq $Ui.Sel)
        $status = Get-ToolStatus $row.Tool   # 'ready' | 'beta' | 'planned'
        $plan = ($status -eq 'planned')      # a planned tool: dashed, dimmed, marked "planned", starts nothing
        $rp = New-RoundPath $r.X $r.Y $r.Width $r.Height (12 * $s)
        if (-not $plan) { $g.FillPath($(if ($sel) { $brush.RowSel } else { $brush.Row }), $rp) }
        $pen = if ($sel) { New-Object System.Drawing.Pen $Col.Amber, ([single](3 * $s)) } else { New-Object System.Drawing.Pen $Col.RowLine, ([single](2 * $s)) }
        if ($plan) { $pen.DashStyle = [System.Drawing.Drawing2D.DashStyle]::Dash }
        $g.DrawPath($pen, $rp)
        $ib = 44 * $s; $ix = $r.X + 14 * $s; $iy = $r.Y + 14 * $s
        if ($Ui.Compact) { $ib = 36 * $s; $iy = $r.Y + ($r.Height - $ib) / 2 }   # 857C: the smaller tile, icon centred
        $icon = if ($plan) { $null } else { Get-ToolIcon $row.Tool }
        if ($icon) { $g.DrawImage($icon, [single]$ix, [single]$iy, [single]$ib, [single]$ib) }
        else {
            $boxB = if ($plan) { $brush.Row } elseif ($row.Tool.Own) { $brush.Amber } else { $brush.KeyBox }
            $g.FillPath($boxB, (New-RoundPath $ix $iy $ib $ib (8 * $s)))
            $sf = New-Object System.Drawing.StringFormat; $sf.Alignment = 'Center'; $sf.LineAlignment = 'Center'
            $letB = if ($plan) { $brush.Dim } elseif ($row.Tool.Own) { $brush.Dark } else { $brush.Text }
            $g.DrawString($row.Title.Substring(0, 1), $F.IKey, $letB, [System.Drawing.RectangleF]::new($ix, $iy + 1 * $s, $ib, $ib), $sf)
        }
        $tx = $ix + $ib + 14 * $s; $tw = $r.Right - $tx - 10 * $s
        $clip = New-Object System.Drawing.StringFormat; $clip.Trimming = 'EllipsisCharacter'; $clip.FormatFlags = 'NoWrap'
        $nh = $F.TName.GetHeight($g)
        $nameB = if ($sel) { $brush.Amber } elseif ($plan) { $brush.Grey } else { $brush.Text }
        $nw = $tw
        # status badge top-right for the exceptions only (Erlend, 30 Nov: ready = no badge): amber 'beta', dim dashed 'planned'.
        if ($status -ne 'ready') {
            $badgeCol = if ($status -eq 'beta') { $Col.Amber } else { $Col.Dim }
            if ($Ui.Compact) {
                # compact tile (857C): no room under the icon, so the badge stays top-right and the name gives way
                $bf = $F.TDesc
                $tagW = (Measure-W $status $bf) + 12 * $s
                $tr = [System.Drawing.RectangleF]::new($r.Right - $tagW - 10 * $s, $r.Y + 12 * $s, $tagW, 22 * $s)
                $nw = $tr.X - $tx - 6 * $s
            } else {
                # Erlend 4 Dec ("fix the cut beta tile names too"): the badge sits under the icon in a smaller font, so
                # the name keeps the tile's full width (it cut "PEroxide dejun...", "Recover format...", "Copy to a new...")
                $bf = $F.TBadge
                $tagW = [Math]::Max($ib, (Measure-W $status $bf) + 8 * $s)
                $bx = [Math]::Max($r.X + 4 * $s, $ix + $ib / 2 - $tagW / 2)
                $tr = [System.Drawing.RectangleF]::new($bx, $iy + $ib + 8 * $s, $tagW, 18 * $s)
            }
            $bpen = New-Object System.Drawing.Pen $badgeCol, ([single](1 * $s)); if ($plan) { $bpen.DashStyle = [System.Drawing.Drawing2D.DashStyle]::Dash }
            $g.DrawPath($bpen, (New-RoundPath $tr.X $tr.Y $tr.Width $tr.Height (6 * $s))); $bpen.Dispose()
            $sf2 = New-Object System.Drawing.StringFormat; $sf2.Alignment = 'Center'; $sf2.LineAlignment = 'Center'
            $badgeBrush = New-Object System.Drawing.SolidBrush $badgeCol
            $g.DrawString($status, $bf, $badgeBrush, $tr, $sf2); $badgeBrush.Dispose()
        }
        # a name still too long for the tile ("Recover formatted disk") is drawn one size smaller instead of being cut
        $nf = $F.TName; if ((Measure-W $row.Title $nf) * 1.06 -gt $nw) { $nf = $F.TNameS }   # 1.06: DrawString needs more than GenericTypographic
        $ny = $r.Y + 10 * $s + ($nh - $nf.GetHeight($g)) / 2
        $g.DrawString($row.Title, $nf, $nameB, [System.Drawing.RectangleF]::new($tx, $ny, $nw, $nh), $clip)
        if ($row.Tool -and $row.Tool.Mark) {
            # 1398A: an Ianitor window over another program's engine ("TestDisk" + a small raised amber "i"). Drawn here
            # because the PE scripts are ASCII; plain-text places write "TestDisk-I".
            $mx = $tx + (Measure-W $row.Title $nf) * 1.06 + 2 * $s
            $mw = (Measure-W $row.Tool.Mark $F.TMark) * 1.2 + 2 * $s
            if ($mx + $mw -le $tx + $nw) {
                $g.DrawString($row.Tool.Mark, $F.TMark, $brush.Amber, [System.Drawing.RectangleF]::new($mx, $ny - 3 * $s, $mw, $F.TMark.GetHeight($g) + 2), $clip)
            }
        }
        $lh = $F.TDesc.GetHeight($g)
        if ($Ui.Compact) {
            # 857C: one line of explanation. The "Missing:" line shows on full-size tiles only; the beta badge stays
            $g.DrawString($row.Sub, $F.TDesc, $(if ($plan) { $brush.Dim } else { $brush.Grey }), [System.Drawing.RectangleF]::new($tx, $r.Y + 8 * $s + $nh, $tw, $lh + 1), $clip)
        } elseif ($status -eq 'beta' -and $row.Tool.Missing) {
            # 1208A: the description keeps up to two lines (the row is taller), then what is still missing in amber - so
            # the gap is visible on the tile itself without costing the line that says what the tool does
            $wrap = New-Object System.Drawing.StringFormat; $wrap.Trimming = 'EllipsisWord'
            $dl = if ($g.MeasureString($row.Sub, $F.TDesc, [int]$tw).Height -gt 1.5 * $lh) { 2 } else { 1 }
            $g.DrawString($row.Sub, $F.TDesc, $brush.Grey, [System.Drawing.RectangleF]::new($tx, $r.Y + 10 * $s + $nh, $tw, ($dl * $lh + 1)), $wrap)
            $mb = New-Object System.Drawing.SolidBrush $Col.Amber
            $g.DrawString(('Missing: ' + $row.Tool.Missing), $F.TDesc, $mb, [System.Drawing.RectangleF]::new($tx, $r.Y + 10 * $s + $nh + $dl * $lh, $tw, $lh + 1), $clip); $mb.Dispose()
        } else {
            $wrap = New-Object System.Drawing.StringFormat; $wrap.Trimming = 'EllipsisWord'
            $g.DrawString($row.Sub, $F.TDesc, $(if ($plan) { $brush.Dim } else { $brush.Grey }), [System.Drawing.RectangleF]::new($tx, $r.Y + 10 * $s + $nh, $tw, (2 * $lh + 1)), $wrap)
        }
    }
    if ($Ui.TileClip) {
        $g.ResetClip()
        # 857C: a thin amber scroll bar at the right edge of the tile area; the thumb shows the part in sight
        $bx = $Ui.Pw - 12 * $s; $by = $Ui.TilesTop; $bh = $Ui.TileView
        $trk = New-Object System.Drawing.SolidBrush $Col.RowLine; $g.FillRectangle($trk, [single]$bx, [single]$by, [single](4 * $s), [single]$bh); $trk.Dispose()
        $th2 = [Math]::Max(24 * $s, $bh * $bh / [Math]::Max($bh, $Ui.TileContentH))
        $ty = $by + $(if ($Ui.TileScrollMax -gt 0) { ($bh - $th2) * $Ui.TileScroll / $Ui.TileScrollMax } else { 0 })
        $g.FillRectangle($brush.Amber, [single]$bx, [single]$ty, [single](4 * $s), [single]$th2)
    }
}

function Update-Layout {
    # panel position: under the desktop's name, subtitle and "X: is gone ..." lines, where its facts list starts (the facts
    # show again when the menu is hidden); x as in ianitor-notae.ps1
    $s = Get-Scale; $W = $Ui.ScreenW; $H = $Ui.ScreenH
    $x = [Math]::Max($W * 0.155, ($W - $H * 4 / 3) / 2 + $H * 0.06)
    $pad = 24 * $s
    $Ui.Px = [int]($x - $pad); $Ui.Py = [int]($H * 0.17 + 236 * $s - $pad)
    $bw = 576 * $s
    $Ui.Fonts = @{ Title = (New-F 32); Sub = (New-F 20); Key = (New-F 30 -Bold); Link = (New-F 24); Hint = (New-F 20)
                  Head = (New-F 30); ITitle = (New-F 26); ISub = (New-F 18); IKey = (New-F 26 -Bold)
                  TName = (New-F 22 -Bold); TDesc = (New-F 17); GHead = (New-F 19 -Bold); GSub = (New-F 17); Tab = (New-F 22)
                  BTitle = (New-F 21 -Bold); TBadge = (New-F 14); TNameS = (New-F 19 -Bold); TMark = (New-F 15 -Bold) }
    # 954A: the keyboard screen's one-line header text must fit the panel (the rows' own sub-lines are empty now)
    if ($Ui.Screen -eq 'keyboard') { $kw = $MeasureG.MeasureString($KbdSubText, $Ui.Fonts.Sub).Width * 1.03; if ($kw -gt $bw) { $bw = $kw } }
    # 957A: the install list's hint line is longer now; the panel grows to hold it on one line
    if ($Ui.Screen -eq 'install' -and $Ui.Rows.Count) { $kw = $MeasureG.MeasureString($InstallHintText, $Ui.Fonts.Hint).Width * 1.03; if ($kw -gt $bw) { $bw = $kw } }
    $Ui.HintRight = $false; $Ui.Strip = $false
    if ($Ui.Screen -eq 'tools') { Update-LayoutTools $s $x; return }
    if ($Place -eq 'bottom' -and $Ui.Screen -eq 'main') { Update-LayoutStrip $s $x $pad; return }
    $hits = @()
    $y = $pad
    $install = $Ui.Screen -ne 'main'      # the list screens (install, keyboard): a heading and smaller rows
    if ($install) { $y += 70 * $s }
    $bh = if ($install) { 60 * $s } else { 70 * $s }
    $gap = if ($install) { 10 * $s } else { 12 * $s }
    $footer = 10 * $s + 40 * $s + 26 * $s + $pad + $(if ($Ui.Confirm -or $Ui.Message) { 34 * $s + (Get-MsgExtra $s ($bw + 2 * $pad)) } else { 0 })
    # rows that fit above the dock (bottom 15% is Cairo's)
    $room = $H * 0.85 - $Ui.Py - $y - $footer
    $vis = [Math]::Max(1, [Math]::Floor(($room + $gap) / ($bh + $gap)))
    $nr = $Ui.Rows.Count
    if ($Ui.Sel -lt $nr) {
        if ($Ui.Sel -lt $Ui.Top) { $Ui.Top = $Ui.Sel }
        if ($Ui.Sel -ge $Ui.Top + $vis) { $Ui.Top = $Ui.Sel - $vis + 1 }
    }
    if ($Ui.Top -gt [Math]::Max(0, $nr - $vis)) { $Ui.Top = [Math]::Max(0, $nr - $vis) }
    $shown = [Math]::Min($vis, $nr - $Ui.Top)
    $Ui.RowGeo = @()
    for ($j = 0; $j -lt $shown; $j++) {
        $i = $Ui.Top + $j
        $r = [System.Drawing.RectangleF]::new($pad, $y, $bw, $bh)
        $Ui.RowGeo += , @($i, $r)
        $hits += , @($i, $r)
        $y += $bh + $gap
    }
    if ($nr -eq 0) { $y += 70 * $s + $gap }      # room for the "nothing found" text (two lines)
    $y += 10 * $s - $gap
    $Ui.MsgY = $y
    if ($Ui.Confirm -or $Ui.Message) { $y += 34 * $s + (Get-MsgExtra $s ($bw + 2 * $pad)) }
    $Ui.LinkY = $y
    $lx = $pad
    $Ui.LinkGeo = @()
    for ($k = 0; $k -lt $Ui.Links.Count; $k++) {
        $w = Measure-W $Ui.Links[$k].Text $Ui.Fonts.Link
        $r = [System.Drawing.RectangleF]::new($lx - 4 * $s, $y - 2 * $s, $w + 8 * $s, 34 * $s)
        $Ui.LinkGeo += , @(($nr + $k), $r, $lx)
        $hits += , @(($nr + $k), $r)
        $lx += $w + 30 * $s
    }
    $Ui.HintY = $y + 40 * $s
    $Ui.Pw = [int]($bw + 2 * $pad); $Ui.Ph = [int]($Ui.HintY + 26 * $s + $pad)
    if ($Place -eq 'right') {
        # over the door: centred on it, but never over the facts (their values end at 0.548 of the width, see
        # ianitor-notae.ps1) and never past the screen's right edge. The door's centre is at 0.674 of the 4:3 middle.
        # ($W is not used here: PowerShell names ignore case, and the link loop above reuses $w for a text width)
        $sw = $Ui.ScreenW; $mid = [Math]::Min($sw, $H * 4 / 3)
        $door = ($sw - $mid) / 2 + $mid * 0.674
        $left = [Math]::Max($sw * 0.548 + 16 * $s, $door - $Ui.Pw / 2)
        $Ui.Px = [int][Math]::Min($left, $sw - $Ui.Pw - 10 * $s)
    }
    $Ui.Hits = $hits
    if ($Ui.Form) {
        $Ui.Form.SetBounds($Ui.Px, $Ui.Py, $Ui.Pw, $Ui.Ph)
        $Ui.Form.Invalidate()
    }
}

function Draw-Panel([System.Drawing.Graphics]$g) {
    $s = Get-Scale; $pad = 24 * $s
    $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'AntiAlias'; $g.InterpolationMode = 'HighQualityBicubic'
    $F = $Ui.Fonts
    $brush = @{}; foreach ($k in $Col.Keys) { $brush[$k] = New-Object System.Drawing.SolidBrush $Col[$k] }
    $path = New-RoundPath (1 * $s) (1 * $s) ($Ui.Pw - 2 * $s) ($Ui.Ph - 2 * $s) (16 * $s)
    $g.FillPath($brush.Panel, $path)
    $g.DrawPath((New-Object System.Drawing.Pen $Col.PanelLine, ([single](2 * $s))), $path)
    $install = $Ui.Screen -eq 'install'
    $nr = $Ui.Rows.Count
    if ($Ui.Screen -eq 'tools') {
        Draw-Tools $g $brush
        if ($Ui.Confirm) { $g.DrawString($Ui.Confirm.Text, $F.Sub, $brush.Amber, [System.Drawing.RectangleF]::new($pad, $Ui.MsgY, $Ui.Pw - 2 * $pad, 30 * $s + (Get-MsgExtra $s $Ui.Pw))) }
        elseif ($Ui.Message) {
            $g.DrawString($Ui.Message, $F.Sub, $brush.Amber, [System.Drawing.RectangleF]::new($pad, $Ui.MsgY, $Ui.Pw - 2 * $pad, 30 * $s + (Get-MsgExtra $s $Ui.Pw)))
        }
        foreach ($lg in $Ui.LinkGeo) {
            $i = $lg[0]; $lx = $lg[2]; $sel = ($i -eq $Ui.Sel); $text = $Ui.Links[$i - $nr].Text
            $g.DrawString($text, $F.Link, $(if ($sel) { $brush.Amber } else { $brush.Grey }), [single]$lx, [single]$Ui.LinkY, [System.Drawing.StringFormat]::GenericTypographic)
            if ($sel) { $g.FillRectangle($brush.Amber, [single]$lx, [single]($Ui.LinkY + 29 * $s), [single](Measure-W $text $F.Link), [single](2 * $s)) }
        }
        $g.DrawString(('1-{0} pick a tab. Arrow keys move,' -f $Tabs.Count) + ' Enter starts, Esc goes back.', $F.Hint, $brush.Dim, [single]$pad, [single]$Ui.HintY,
                      [System.Drawing.StringFormat]::GenericTypographic)
        return
    }
    $kbd = $Ui.Screen -eq 'keyboard'
    if ($install -or $kbd) {
        $g.DrawString($(if ($kbd) { 'Keyboard' } else { 'Install Windows' }), $F.Head, $brush.Text, [single]($pad - 2 * $s), [single]($pad - 4 * $s))
        $sub = if ($kbd) { $KbdSubText }
               elseif ($Ui.Stick -and $nr -eq 0) { 'No Windows installers on this stick.' }     # 306: plain words, no paths
               elseif ($Ui.Stick) { "Installers on the stick $($Ui.Stick)" } else { 'The stick was not found.' }
        $clip0 = New-Object System.Drawing.StringFormat; $clip0.Trimming = 'EllipsisCharacter'; $clip0.FormatFlags = 'NoWrap'
        $g.DrawString($sub, $F.Sub, $brush.Grey, [System.Drawing.RectangleF]::new($pad, $pad + 36 * $s, $Ui.Pw - 2 * $pad, 28 * $s), $clip0)
    }
    $nr = $Ui.Rows.Count
    if ($nr -eq 0 -and $install) {
        $t = if ($Ui.Stick) { "Copy a Windows ISO into $($Ui.Stick.TrimEnd('\'))\iso, then press Look again." } else { 'Plug the stick in, then press Look again.' }
        $g.DrawString($t, $F.Sub, $brush.Grey, [System.Drawing.RectangleF]::new($pad, $pad + 80 * $s, $Ui.Pw - 2 * $pad, 56 * $s))
    }
    foreach ($rg in $Ui.RowGeo) {
        $i = $rg[0]; $r = $rg[1]; $row = $Ui.Rows[$i]
        $sel = ($i -eq $Ui.Sel)
        $rp = New-RoundPath $r.X $r.Y $r.Width $r.Height (12 * $s)
        $g.FillPath($(if ($sel) { $brush.RowSel } else { $brush.Row }), $rp)
        $pen = if ($sel) { New-Object System.Drawing.Pen $Col.Amber, ([single](3 * $s)) } else { New-Object System.Drawing.Pen $Col.RowLine, ([single](2 * $s)) }
        $g.DrawPath($pen, $rp)
        $small = $install -or $kbd -or $Ui.Strip
        $kb = if ($small) { 38 * $s } else { 44 * $s }
        $ky = $r.Y + ($r.Height - $kb) / 2
        $g.FillPath($(if ($sel) { $brush.Amber } else { $brush.KeyBox }), (New-RoundPath ($r.X + 16 * $s) $ky $kb $kb (8 * $s)))
        $kf = if ($small) { $F.IKey } else { $F.Key }
        $sf = New-Object System.Drawing.StringFormat; $sf.Alignment = 'Center'; $sf.LineAlignment = 'Center'
        $g.DrawString($row.Key, $kf, $(if ($sel) { $brush.Dark } else { $brush.Text }),
                      [System.Drawing.RectangleF]::new($r.X + 16 * $s, $ky + 1 * $s, $kb, $kb), $sf)
        $tx = $r.X + 16 * $s + $kb + 20 * $s
        $tf = if ($small) { $F.ITitle } else { $F.Title }
        $uf = if ($install -or $kbd) { $F.ISub } else { $F.Sub }
        $clip = New-Object System.Drawing.StringFormat; $clip.Trimming = 'EllipsisCharacter'; $clip.FormatFlags = 'NoWrap'
        $tw = $r.Right - $tx - 12 * $s
        if ($row.Sub -and -not $Ui.Strip) {
            $th = $tf.GetHeight($g); $uh = $uf.GetHeight($g)
            $ty = $r.Y + ($r.Height - $th - $uh + 2 * $s) / 2
            $g.DrawString($row.Title, $tf, $brush.Text, [System.Drawing.RectangleF]::new($tx, $ty, $tw, $th), $clip)
            $g.DrawString($row.Sub, $uf, $brush.Grey, [System.Drawing.RectangleF]::new($tx, $ty + $th - 2 * $s, $tw, $uh), $clip)
        } else {
            $th = $tf.GetHeight($g)
            $g.DrawString((Get-RowTitle $row $Ui.Strip), $tf, $brush.Text, [System.Drawing.RectangleF]::new($tx, $r.Y + ($r.Height - $th) / 2, $tw, $th), $clip)
        }
    }
    if ($Ui.Top -gt 0 -or ($Ui.Top + $Ui.RowGeo.Count) -lt $nr) {
        $more = @(); if ($Ui.Top -gt 0) { $more += "$($Ui.Top) more above" }
        if (($Ui.Top + $Ui.RowGeo.Count) -lt $nr) { $more += "$($nr - $Ui.Top - $Ui.RowGeo.Count) more below" }
        $g.DrawString(($more -join ', '), $F.Hint, $brush.Dim, [single]($Ui.Pw - $pad - (Measure-W ($more -join ', ') $F.Hint)), [single]($Ui.MsgY - 8 * $s))
    }
    if ($Ui.Confirm) { $g.DrawString($Ui.Confirm.Text, $F.Sub, $brush.Amber, [System.Drawing.RectangleF]::new($pad, $Ui.MsgY, $Ui.Pw - 2 * $pad, 30 * $s + (Get-MsgExtra $s $Ui.Pw))) }
    elseif ($Ui.Message) {
        $g.DrawString($Ui.Message, $F.Sub, $brush.Amber, [System.Drawing.RectangleF]::new($pad, $Ui.MsgY, $Ui.Pw - 2 * $pad, 30 * $s + (Get-MsgExtra $s $Ui.Pw)))
    }
    elseif ($Ui.Strip -and $Ui.Sel -lt $nr -and $Ui.Rows[$Ui.Sel].Sub) {
        # the selected item's subtitle on its own line, left-aligned and full width (readable), Erlend 29 Nov
        $clip = New-Object System.Drawing.StringFormat; $clip.Trimming = 'EllipsisCharacter'; $clip.FormatFlags = 'NoWrap'
        $g.DrawString($Ui.Rows[$Ui.Sel].Sub, $F.ISub, $brush.Grey, [System.Drawing.RectangleF]::new($pad, $Ui.MsgY, $Ui.Pw - 2 * $pad, 26 * $s), $clip)
    }
    if ($Ui.Strip -and $Ui.BannerGeo) {
        # 307: the storage banner: an amber-edged box with a warning mark, two lines, and its two rounded buttons
        $bg = $Ui.BannerGeo
        $bp = New-RoundPath $bg.X $bg.Y $bg.Width $bg.Height (12 * $s)
        $g.FillPath((New-Object System.Drawing.SolidBrush $Col.Banner), $bp)
        $g.DrawPath((New-Object System.Drawing.Pen $Col.Amber, ([single](2 * $s))), $bp)
        $mx = $bg.X + 14 * $s; $my = $bg.Y + 14 * $s; $mw = 30 * $s
        $tri = New-Object System.Drawing.Drawing2D.GraphicsPath
        $tri.AddPolygon([System.Drawing.PointF[]]@([System.Drawing.PointF]::new($mx + $mw / 2, $my), [System.Drawing.PointF]::new($mx + $mw, $my + $mw * 0.9),
                                                   [System.Drawing.PointF]::new($mx, $my + $mw * 0.9)))
        $g.FillPath($brush.Amber, $tri)
        $sfm = New-Object System.Drawing.StringFormat; $sfm.Alignment = 'Center'; $sfm.LineAlignment = 'Center'
        $g.DrawString('!', $F.BTitle, $brush.Dark, [System.Drawing.RectangleF]::new($mx, $my + 4 * $s, $mw, $mw * 0.9), $sfm)
        $tx0 = $bg.X + 56 * $s
        $g.DrawString($Ui.StorageLines[0], $F.BTitle, $brush.Text, [single]$tx0, [single]($bg.Y + 12 * $s))
        $g.DrawString($Ui.StorageLines[1], $F.ISub, $brush.Grey, [single]$tx0, [single]($bg.Y + 40 * $s))
        foreach ($lg in $Ui.LinkGeo) {
            if (-not $lg[3]) { continue }
            $i = $lg[0]; $r = $lg[1]; $sel = ($i -eq $Ui.Sel)
            $rp = New-RoundPath $r.X $r.Y $r.Width $r.Height (8 * $s)
            $g.FillPath($(if ($sel) { $brush.Amber } else { $brush.Row }), $rp)
            $g.DrawPath((New-Object System.Drawing.Pen $Col.Amber, ([single](1.5 * $s))), $rp)
            $sfb = New-Object System.Drawing.StringFormat; $sfb.Alignment = 'Center'; $sfb.LineAlignment = 'Center'
            $g.DrawString($Ui.Links[$i - $nr].Text, $F.Link, $(if ($sel) { $brush.Dark } else { $brush.Text }), $r, $sfb)
        }
    }
    foreach ($lg in $Ui.LinkGeo) {
        if ($lg[3]) { continue }     # a banner button, drawn above
        $i = $lg[0]; $r = $lg[1]; $lx = $lg[2]
        $sel = ($i -eq $Ui.Sel)
        $text = $Ui.Links[$i - $nr].Text
        $g.DrawString($text, $F.Link, $(if ($sel) { $brush.Amber } else { $brush.Grey }), [single]$lx, [single]$Ui.LinkY,
                      [System.Drawing.StringFormat]::GenericTypographic)
        if ($sel) {
            $w = Measure-W $text $F.Link
            $g.FillRectangle($brush.Amber, [single]$lx, [single]($Ui.LinkY + 29 * $s), [single]$w, [single](2 * $s))
        }
    }
    # strip mode carries the context on its own subtitle line now, so it needs no extra hint; the install list and the
    # confirm screens keep theirs
    $hint = if ($Ui.Strip) { '' }
            elseif ($Ui.Confirm) { 'Enter: yes. Esc: no.' }
            elseif ($install -and $nr -eq 0) { 'Esc goes back.' }      # 306: nothing to start, so no "Enter to start"
            elseif ($install) { $InstallHintText }
            elseif ($kbd) { 'Arrow keys or numbers, Enter: switch. Esc goes back.' }
            else { 'Arrow keys or numbers, Enter: start.' }
    if (-not $hint) { }
    elseif ($Ui.HintRight) {
        # right-aligned, but never over the links on the same line (VM 28 Nov: Dossier's subtitle sat on "Hide menu");
        # too long for the room left after the last link = cut with an ellipsis
        $linkEnd = $pad
        foreach ($lg in $Ui.LinkGeo) { $e = $lg[2] + (Measure-W $Ui.Links[$lg[0] - $nr].Text $F.Link); if ($e -gt $linkEnd) { $linkEnd = $e } }
        $room = $Ui.Pw - $pad - ($linkEnd + 24 * $s)
        $hw = Measure-W $hint $F.Hint
        if ($hw -le $room) {
            $g.DrawString($hint, $F.Hint, $brush.Dim, [single]($Ui.Pw - $pad - $hw), [single]$Ui.HintY, [System.Drawing.StringFormat]::GenericTypographic)
        } elseif ($room -gt 40 * $s) {
            $clip = New-Object System.Drawing.StringFormat; $clip.Trimming = 'EllipsisCharacter'; $clip.FormatFlags = 'NoWrap'
            $g.DrawString($hint, $F.Hint, $brush.Dim, [System.Drawing.RectangleF]::new($linkEnd + 24 * $s, $Ui.HintY, $room, 30 * $s), $clip)
        }
    } else {
        $g.DrawString($hint, $F.Hint, $brush.Dim, [single]$pad, [single]$Ui.HintY, [System.Drawing.StringFormat]::GenericTypographic)
    }
}

function Get-Wall {
    # the desktop picture at screen size, as Cairo shows it (style Fill: scaled to cover, centred)
    $bmp = New-Object System.Drawing.Bitmap $Ui.ScreenW, $Ui.ScreenH
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.Clear((C 23 28 39))
    if (Test-Path $Background) {
        try {
            $img = [System.Drawing.Image]::FromFile($Background)
            $k = [Math]::Max($Ui.ScreenW / $img.Width, $Ui.ScreenH / $img.Height)
            $g.InterpolationMode = 'HighQualityBicubic'
            $g.DrawImage($img, [single](($Ui.ScreenW - $img.Width * $k) / 2), [single](($Ui.ScreenH - $img.Height * $k) / 2),
                         [single]($img.Width * $k), [single]($img.Height * $k))
            $img.Dispose()
        } catch { Write-MenuLog ('background: ' + $_.Exception.Message) }
    }
    $g.Dispose()
    return $bmp
}

function Hide-Panel {
    Write-MenuLog 'hide'
    $Ui.Confirm = $null; $Ui.Screen = 'main'; $Ui.Sel = 0; $Ui.Top = 0
    if ($Ui.Form) { $Ui.Form.Hide() } else { $Ui.Hidden = $true }
}

function Show-Panel {
    if (-not $Ui.Form) { return }
    $Ui.Screen = 'main'; $Ui.Sel = 0; $Ui.Top = 0; $Ui.Confirm = $null; $Ui.Message = ''
    Start-LockCheck        # 312: a drive unlocked (or plugged in) meanwhile; the timer redraws when the answer is in
    Update-Rows; Update-Layout
    $Ui.Form.Show();$Ui.Form.WindowState = 'Normal'; $Ui.Form.Activate(); $Ui.Form.BringToFront()
}

# ---- one panel only: a second start just brings the first one back ---------------------------------------------------
$created = $false
$mutex = New-Object System.Threading.Mutex($true, 'Local\IanitorMenu', [ref]$created)
$showEvent = New-Object System.Threading.EventWaitHandle($false, [System.Threading.EventResetMode]::AutoReset, 'Local\IanitorMenuShow')
if (-not $created -and -not $RenderPng) {
    [void]$showEvent.Set()
    return
}

$Ui.Linux = Find-GrubEntry
if ($Ui.Linux) { Write-MenuLog "GRUB entry: $($Ui.Linux.Guid) $($Ui.Linux.Desc) store $($Ui.Linux.Store)" } else { Write-MenuLog 'no GRUB entry: no Linux item' }
$Ui.Locked = Find-LockedVolume
if ($Ui.Locked) { Write-MenuLog ('BitLocker locked volumes: ' + ($Ui.Locked -join ', ')) } else { Write-MenuLog 'no locked BitLocker volume: no BitLocker item' }
$Ui.Kbd = Get-StickKeyboard

# ---- 307: a disk controller this PE has no driver for (Intel VMD / RST). The check is IanitorStorage.ps1 (group D2,
# beside the own tools); without that file nothing is shown. Dot-sourced here at script level so its functions stay.
$StorageLib = Join-Path $WebI 'IanitorStorage.ps1'
if (-not $ForceStorage -and (Test-Path -LiteralPath $StorageLib)) {
    try { . $StorageLib } catch { Write-MenuLog ('IanitorStorage.ps1 did not load: ' + $_.Exception.Message) }
}
function Update-StorageProblem {
    # sets $Ui.Storage (the problem, or $null) and the banner's two lines; redraws when the panel is up
    $p = $null
    if ($ForceStorage) { $p = @{ Text = 'test'; Devices = @('Intel RST VMD Controller 9A0B (test)') } }
    elseif (Get-Command Get-IanitorStorageProblem -ErrorAction SilentlyContinue) {
        try { $p = Get-IanitorStorageProblem } catch { Write-MenuLog ('storage check: ' + $_.Exception.Message) }
    }
    $Ui.Storage = $p
    $Ui.StorageLines = @("This PC's disk cannot be read yet: it needs a driver (Intel VMD / RST).", 'Windows may be on it. Load the driver to see it.')
    if ($p) { Write-MenuLog ('storage: ' + [string]$p.Text + ' | devices: ' + (@($p.Devices) -join '; ')) } else { Write-MenuLog 'storage: no problem found' }
    if ($Ui.Form) { Update-Rows; Update-Layout }
}
Update-StorageProblem

# ---- render mode (tests on a normal PC) ---------------------------------------------------------------------------
if ($RenderPng) {
    $Ui.ScreenW = if ($Width) { $Width } else { 1920 }; $Ui.ScreenH = if ($Height) { $Height } else { 1080 }
    Update-Rows; Update-Layout
    foreach ($k in @($TestKeys -split ',' | Where-Object { $_ })) { Write-MenuLog "key $k"; Invoke-Key $k.Trim() }
    $bmp = Get-Wall
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    if (-not $Ui.Hidden) {
        $g.TranslateTransform($Ui.Px, $Ui.Py)
        Draw-Panel $g
    }
    $g.Dispose()
    $bmp.Save($RenderPng, [System.Drawing.Imaging.ImageFormat]::Png)
    Write-Host "rendered $RenderPng ($($Ui.ScreenW) x $($Ui.ScreenH)), screen $($Ui.Screen), selected $($Ui.Sel), hidden $([bool]$Ui.Hidden)"
    return
}

# ---- boot mode: Cairo first ------------------------------------------------------------------------------------------
function Get-SpiMethod {
    # user32!SystemParametersInfoW(uint action, uint uiParam, IntPtr pvParam, uint fWinIni) -> bool, bound once with
    # Reflection.Emit (no compiler in WinPE). Cached in $Ui so the timer's re-apply does not leak a dynamic assembly on
    # every tick. The RECT is passed as an IntPtr to unmanaged memory, so no struct type is needed. Same method serves
    # SPI_GETWORKAREA (0x30) and SPI_SETWORKAREA (0x2F).
    if ($Ui.SpiWa) { return $Ui.SpiWa }
    $asm = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly((New-Object Reflection.AssemblyName 'IanitorSpiWa'), 'Run')
    $tb = $asm.DefineDynamicModule('IanitorSpiWa').DefineType('SpiWa', 'Public, Class')
    $m = $tb.DefinePInvokeMethod('SystemParametersInfoW', 'user32.dll', [Reflection.MethodAttributes]'Public, Static, PinvokeImpl',
        [Reflection.CallingConventions]::Standard, [bool], [Type[]]@([uint32], [uint32], [IntPtr], [uint32]),
        [Runtime.InteropServices.CallingConvention]::Winapi, [Runtime.InteropServices.CharSet]::Unicode)
    $m.SetImplementationFlags('PreserveSig')
    $Ui.SpiWa = $tb.CreateType().GetMethod('SystemParametersInfoW')
    return $Ui.SpiWa
}

function Set-LightFrameColors {
    # 1532B (Erlend, 4 Dec 2026): in the light theme the WHOLE classic colour set goes light. The build writes the dark set
    # into the DEFAULT hive (Build-Ianitor.ps1, "Setting the Ianitor colours"); here, at boot on the light theme, the same
    # elements are set to Ianitor Light's colours (owntools\IanitorTheme.ps1) with user32!SetSysColors, bound with
    # Reflection.Emit like the work-area call (no compiler in WinPE). Untried in classic mode (30 Nov, with the Aero
    # style still in, it did nothing): the log line tells. NON-FATAL: any failure is logged and the boot goes on.
    # index = COLOR_* number; the values follow the build's element list
    $set = [ordered]@{
        0 = '238 240 245'    # Scrollbar (the track; the thumb is ButtonFace)
        1 = '238 240 245'    # Background
        2 = '238 240 245'    # ActiveTitle
        3 = '245 246 250'    # InactiveTitle
        4 = '255 255 255'    # Menu
        5 = '255 255 255'    # Window
        6 = '185 191 204'    # WindowFrame
        7 = '29 35 48'       # MenuText
        8 = '29 35 48'       # WindowText
        9 = '29 35 48'       # TitleText
        10 = '217 221 231'   # ActiveBorder
        11 = '217 221 231'   # InactiveBorder
        12 = '238 240 245'   # AppWorkspace
        13 = '138 100 16'    # Hilight (gold)
        14 = '255 255 255'   # HilightText
        15 = '245 246 250'   # ButtonFace
        16 = '185 191 204'   # ButtonShadow
        17 = '154 161 176'   # GrayText
        18 = '29 35 48'      # ButtonText
        19 = '154 161 176'   # InactiveTitleText
        20 = '255 255 255'   # ButtonHilight
        21 = '154 161 176'   # ButtonDkShadow
        22 = '238 240 245'   # ButtonLight
        23 = '29 35 48'      # InfoText
        24 = '245 246 250'   # InfoWindow
        26 = '138 100 16'    # HotTrackingColor
        27 = '238 240 245'   # GradientActiveTitle
        28 = '245 246 250'   # GradientInactiveTitle
        29 = '138 100 16'    # MenuHilight
        30 = '245 246 250'   # MenuBar
    }
    $ok = $false
    try {
        $asm = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly((New-Object Reflection.AssemblyName 'IanitorSysCol'), 'Run')
        $tb = $asm.DefineDynamicModule('IanitorSysCol').DefineType('SysCol', 'Public, Class')
        $m = $tb.DefinePInvokeMethod('SetSysColors', 'user32.dll', [Reflection.MethodAttributes]'Public, Static, PinvokeImpl',
            [Reflection.CallingConventions]::Standard, [bool], [Type[]]@([int], [int[]], [int[]]),
            [Runtime.InteropServices.CallingConvention]::Winapi, [Runtime.InteropServices.CharSet]::Unicode)
        $m.SetImplementationFlags('PreserveSig')
        $fn = $tb.CreateType().GetMethod('SetSysColors')
        $idx = New-Object 'System.Collections.Generic.List[int]'; $rgb = New-Object 'System.Collections.Generic.List[int]'
        foreach ($e in $set.GetEnumerator()) {   # not $set[$k]: an int index on an ordered table is the POSITION
            $c = @([string]$e.Value -split ' ' | ForEach-Object { [int]$_ })
            $idx.Add([int]$e.Key); $rgb.Add([int]($c[0] -bor ($c[1] -shl 8) -bor ($c[2] -shl 16)))   # COLORREF = 0x00BBGGRR
        }
        $ok = [bool]$fn.Invoke($null, @([int]$idx.Count, $idx.ToArray(), $rgb.ToArray()))
    } catch { Write-MenuLog ('frame colours: ' + $_.Exception.Message) }
    Write-MenuLog ('frame colours set: ' + $ok + ' (light, ' + $set.Count + ' elements)')
}

function Set-WorkArea([int]$TopBar, [int]$DockBar) {
    # reserve the top menu bar and the bottom dock so a maximised window stops at the bars instead of under them (the
    # clip, VM 28 Nov). Cairo is not the shell here, so nothing reserves the work area. A one-shot at Cairo start did
    # not hold (the window still reached the top, VM 28-29 Nov): Cairo's own bars reset it just after we ran. So the
    # wanted heights are remembered here and Sync-WorkArea re-applies them from the panel timer whenever they are wiped.
    $Ui.WaTop = $TopBar; $Ui.WaDock = $DockBar
    [void](Sync-WorkArea $true)
}

function Sync-WorkArea([bool]$Force = $false) {
    # GET the current work area; SET it only when it is not the reserved rect, so WM_SETTINGCHANGE is not broadcast every
    # tick (that would flicker open apps). Returns $true when it re-applies. The log tells the cause: re-applying again
    # and again means something keeps resetting it (Cairo) and this is the fix; the work area reading correct while a
    # window still clips means that app maximises to the monitor, not the work area (then a window-nudge is the next step).
    if ($null -eq $Ui.WaTop) { return $false }
    try {
        $spi = Get-SpiMethod
        $sw = $Ui.ScreenW; $sh = $Ui.ScreenH
        if (-not $sw -or -not $sh) { $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds; $sw = $b.Width; $sh = $b.Height }
        $wantTop = [int]$Ui.WaTop; $wantBottom = $sh - [int]$Ui.WaDock
        $rect = [Runtime.InteropServices.Marshal]::AllocHGlobal(16)
        try {
            [void]$spi.Invoke($null, @([uint32]0x30, [uint32]0, $rect, [uint32]0))        # SPI_GETWORKAREA
            $curTop = [Runtime.InteropServices.Marshal]::ReadInt32($rect, 4)
            $curBottom = [Runtime.InteropServices.Marshal]::ReadInt32($rect, 12)
            if (-not $Force -and $curTop -eq $wantTop -and $curBottom -eq $wantBottom) { return $false }
            [Runtime.InteropServices.Marshal]::WriteInt32($rect, 0, 0)                    # left
            [Runtime.InteropServices.Marshal]::WriteInt32($rect, 4, $wantTop)             # top
            [Runtime.InteropServices.Marshal]::WriteInt32($rect, 8, $sw)                  # right
            [Runtime.InteropServices.Marshal]::WriteInt32($rect, 12, $wantBottom)         # bottom
            $ok = $spi.Invoke($null, @([uint32]0x2F, [uint32]0, $rect, [uint32]0x02))     # SPI_SETWORKAREA, SPIF_SENDCHANGE
            Write-MenuLog ("work area set 0,$wantTop - $sw,$wantBottom (was top=$curTop bottom=$curBottom, ok=$ok, force=$Force)")
            return $true
        } finally { [Runtime.InteropServices.Marshal]::FreeHGlobal($rect) }
    } catch { Write-MenuLog ('work area: ' + $_.Exception.Message); return $false }
}

function Get-WinMethods {
    # user32 GetWindowRect / IsWindowVisible / SetWindowPos, bound once with Reflection.Emit (no compiler in WinPE), cached
    # in $Ui like the work-area call. The RECT goes as an IntPtr to unmanaged memory, so no struct type is needed.
    if ($Ui.WinM) { return $Ui.WinM }
    $asm = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly((New-Object Reflection.AssemblyName 'IanitorWinPos'), 'Run')
    $tb = $asm.DefineDynamicModule('IanitorWinPos').DefineType('WinPos', 'Public, Class')
    $attr = [Reflection.MethodAttributes]'Public, Static, PinvokeImpl'
    $defs = @(
        @('GetWindowRect', [bool], [Type[]]@([IntPtr], [IntPtr])),
        @('IsWindowVisible', [bool], [Type[]]@([IntPtr])),
        @('SetWindowPos', [bool], [Type[]]@([IntPtr], [IntPtr], [int], [int], [int], [int], [uint32]))
    )
    foreach ($d in $defs) {
        $m = $tb.DefinePInvokeMethod($d[0], 'user32.dll', $attr, [Reflection.CallingConventions]::Standard, $d[1], $d[2],
            [Runtime.InteropServices.CallingConvention]::Winapi, [Runtime.InteropServices.CharSet]::Unicode)
        $m.SetImplementationFlags('PreserveSig')
    }
    $t = $tb.CreateType()
    $Ui.WinM = @{ Rect = $t.GetMethod('GetWindowRect'); Visible = $t.GetMethod('IsWindowVisible'); Pos = $t.GetMethod('SetWindowPos') }
    return $Ui.WinM
}

function Sync-FullScreenWindows {
    # Some programs draw their own window and maximise to the whole monitor, ignoring the reserved work area, so they sit
    # under Cairo's top bar and dock (VM 30 Nov: Partition Expert; Dossier's first launch). Decided A (Erlend, 30 Nov):
    # any program's main window that is full width and reaches under a bar is moved into the work area. Cairo's own
    # windows, the wallpaper and this panel are left alone; a normal maximised window already stops at the work area, so
    # it never matches. Logged once per window.
    if ($null -eq $Ui.WaTop) { return }
    try {
        $w = Get-WinMethods
        $sw = $Ui.ScreenW; $sh = $Ui.ScreenH
        if (-not $sw -or -not $sh) { $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds; $sw = $b.Width; $sh = $b.Height }
        if (-not $Ui.Nudged) { $Ui.Nudged = @{} }
        $rect = [Runtime.InteropServices.Marshal]::AllocHGlobal(16)
        try {
            foreach ($p in [System.Diagnostics.Process]::GetProcesses()) {
                try {
                    $h = $p.MainWindowHandle
                    # left alone: Cairo, this panel, and WallpaperHost (Windows' own wallpaper window, whole-screen on
                    # purpose: moving it left a black strip behind the dock, VM 30 Nov)
                    if ($h -eq [IntPtr]::Zero -or $p.Id -eq $PID -or $p.ProcessName -in @('Roda', 'WallpaperHost')) { continue }
                    if (-not $w.Visible.Invoke($null, @($h))) { continue }
                    if (-not $w.Rect.Invoke($null, @($h, $rect))) { continue }
                    $l = [Runtime.InteropServices.Marshal]::ReadInt32($rect, 0); $t = [Runtime.InteropServices.Marshal]::ReadInt32($rect, 4)
                    $r = [Runtime.InteropServices.Marshal]::ReadInt32($rect, 8); $bt = [Runtime.InteropServices.Marshal]::ReadInt32($rect, 12)
                    # full width (maximised-like) AND reaching under the top bar or the dock. Not only "the whole
                    # screen": Dossier's first window (VM 30 Nov) maximised under the top bar only, and was missed.
                    $top = [int]$Ui.WaTop; $hgt = $sh - $top - [int]$Ui.WaDock
                    if ($l -gt 0 -or $r -lt $sw) { continue }
                    # a normal maximised window sticks out by its invisible border (about 8 px) on every side: allow 12
                    if ($t -ge ($top - 12) -and $bt -le ($top + $hgt + 12)) { continue }
                    $ok = $w.Pos.Invoke($null, @($h, [IntPtr]::Zero, 0, $top, $sw, $hgt, [uint32]0x14))   # SWP_NOZORDER | SWP_NOACTIVATE
                    $key = [string]$h
                    if (-not $Ui.Nudged[$key]) {
                        $Ui.Nudged[$key] = $true
                        Write-MenuLog ("full-screen window moved into the work area: {0} ({1},{2}-{3},{4} -> 0,{5} {6}x{7}, ok={8})" -f $p.ProcessName, $l, $t, $r, $bt, $top, $sw, $hgt, $ok)
                    }
                } catch { }
            }
        } finally { [Runtime.InteropServices.Marshal]::FreeHGlobal($rect) }
    } catch { Write-MenuLog ('window check: ' + $_.Exception.Message) }
}

function Start-Roda {
    $exe = Join-Path $env:SystemDrive 'Program Files\Roda\Roda.exe'     # Roda 439A (2 Dec 2026)
    if (Get-Process -Name Roda -ErrorAction SilentlyContinue) { return }
    if (-not (Test-Path $exe)) { Write-MenuLog "no Roda at $exe"; return }
    # Cairo reads the shell folders (desktop, Places, icons) on a background thread; passing IShellFolder across needs
    # the shell's proxy DLL registered. Plain WinPE has neither (first VM run, 28 Nov: "Unable to cast COM object ...
    # to interface type IShellFolder", empty folders, blank dock icons). The build adds actxprxy.dll; register it here.
    $proxy = Join-Path $Sys 'actxprxy.dll'
    if (Test-Path $proxy) {
        $r = Start-Process -FilePath (Join-Path $Sys 'regsvr32.exe') -ArgumentList '/s', $proxy -Wait -PassThru
        Write-MenuLog "regsvr32 actxprxy.dll: exit $($r.ExitCode)"
    }
    # never turn the screen off: WinPE runs the Balanced plan, and in the Hyper-V VM the picture did not come back after
    # the screen went off (second VM run, 28 Nov: black and frozen after some idle minutes, VM still running)
    # 1 Dec 2026 (Erlend: "the biggest wait now is ... when the desktop background appears and until cairo is loaded"):
    # the five calls took 1 s each, one after the other, BEFORE Cairo (boot log 20:14:01-05). Cairo does not need them,
    # so they now run in ONE hidden cmd that is not waited for; its output goes to X:\ianitor-powercfg.log.
    try {
        $pc = Join-Path $Sys 'powercfg.exe'
        $pcLog = Join-Path $env:SystemDrive 'ianitor-powercfg.log'
        $pcSteps = @(@('/setactive 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c', '/change monitor-timeout-ac 0', '/change standby-timeout-ac 0',
                       '/change monitor-timeout-dc 0', '/change standby-timeout-dc 0') |
                     ForEach-Object { $pc + ' ' + $_ + ' >> ' + $pcLog + ' 2>&1 & echo powercfg ' + $_ + ': exit !errorlevel! >> ' + $pcLog })
        $pcCmd = '/c "' + ($pcSteps -join ' & ') + '"'
        Start-Process -FilePath (Join-Path $Sys 'cmd.exe') -ArgumentList ('/v:on ' + $pcCmd) -WindowStyle Hidden
        Write-MenuLog ('powercfg: 5 settings started in the background (log ' + $pcLog + ')')
    } catch { Write-MenuLog ('powercfg: ' + $_.Exception.Message) }
    # a heartbeat apart from this panel: a hidden cmd loop writes the time to <stick>\ianitorpe\logs\ianitor-heartbeat-<time>.txt every
    # 30 s. Third VM run (28 Nov): the panel's logs stopped reaching the stick 10 min after boot. If the heartbeat goes on
    # after the panel's log stops, only the panel stood still; if both stop, the whole PE (or its disk) did.
    try {
        $hbStick = Find-Stick
        # 293: ONE heartbeat per session. Restart Cairo calls this again; a second endless writer would keep the stick
        # busy (and "safe removal" would fail), so a running heartbeat is kept.
        $hbUp = $false
        if ($Ui.HbProc) { try { $hbUp = -not $Ui.HbProc.HasExited } catch { } }
        if ($hbUp) { Write-MenuLog ('heartbeat: already running (pid ' + $Ui.HbProc.Id + ')') }
        elseif ($hbStick) {
            $hbDir = Join-Path $hbStick 'ianitorpe\logs'
            New-Item -ItemType Directory -Force -Path $hbDir | Out-Null
            $hbFile = Join-Path $hbDir ('ianitor-heartbeat-' + $LogStamp + '.txt')
            $hbCmd = '/v:on /c "for /l %i in (0,0,1) do @(echo !date! !time!>>' + $hbFile + ' & ping -n 31 127.0.0.1 >nul)"'
            $Ui.HbProc = Start-Process -FilePath (Join-Path $Sys 'cmd.exe') -ArgumentList $hbCmd -WindowStyle Hidden -PassThru
            Write-MenuLog "heartbeat: $hbFile"
        } else { Write-MenuLog 'heartbeat: no stick found' }
    } catch { Write-MenuLog ('heartbeat: ' + $_.Exception.Message) }
    # desktop icons: the build writes them to the SYSTEM profile's Desktop, but Cairo showed none (second VM run). Copy
    # them to wherever the shell says this user's Desktop is, and log that place, before Cairo reads it.
    try {
        $dsk = [Environment]::GetFolderPath('Desktop')
        $src = Join-Path $Dir 'Desktop'
        Write-MenuLog "Desktop folder: '$dsk'; icons from $src"
        if ($dsk -and (Test-Path $src)) {
            New-Item -ItemType Directory -Force -Path $dsk | Out-Null
            Copy-Item (Join-Path $src '*.lnk') $dsk -Force
            Write-MenuLog ('Desktop now: ' + ((Get-ChildItem $dsk -Name) -join ', '))
        }
    } catch { Write-MenuLog ('desktop icons: ' + $_.Exception.Message) }
    # -RodaShell experiment build: a marker makes us launch Roda with /Shell=true, so it runs as the PE shell.
    # "Running as shell" = (GetShellWindow()==0 && !NoShell) || Shell; in the VM GetShellWindow() was non-zero, so only
    # the /Shell option forces it. Microsoft.Extensions.Configuration binds it as key=value (Cairo uses /restart=true).
    $cargs = @()
    if (Test-Path (Join-Path $env:SystemRoot 'ianitor-rodashell.flag')) { $cargs = @('/Shell=true'); Write-MenuLog 'Roda: /Shell=true (run as shell)' }
    # crash dump (1 Dec, keyboard list crash): .NET writes a dump with its own createdump.exe when the process dies of
    # a native fault, to the stick's logs folder. Set for Roda only (removed again after the start).
    $script:RodaDumpDir = $null
    if ($hbStick) {
        $script:RodaDumpDir = Join-Path $hbStick 'ianitorpe\logs'
        $env:DOTNET_DbgEnableMiniDump = '1'
        $env:DOTNET_DbgMiniDumpType = '2'
        $env:DOTNET_DbgMiniDumpName = Join-Path $script:RodaDumpDir 'roda-crash-%p.dmp'
        $env:DOTNET_CreateDumpDiagnostics = '1'
    }
    Write-MenuLog 'starting Roda'
    $script:RodaExitLogged = $false
    try {
        if ($cargs) { $script:RodaProc = Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) -ArgumentList $cargs -PassThru }
        else { $script:RodaProc = Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) -PassThru }
        $null = $script:RodaProc.Handle   # keep the handle, so ExitCode can be read after it ends
        Write-MenuLog ('Roda pid {0}; crash dumps to {1}' -f $script:RodaProc.Id, $script:RodaDumpDir)
    } finally {
        foreach ($n in 'DOTNET_DbgEnableMiniDump', 'DOTNET_DbgMiniDumpType', 'DOTNET_DbgMiniDumpName', 'DOTNET_CreateDumpDiagnostics') {
            Remove-Item ('Env:' + $n) -ErrorAction SilentlyContinue
        }
    }
    # wait (up to 20 s) until Cairo has a window, so the panel opens above its desktop
    for ($i = 0; $i -lt 40; $i++) {
        $p = Get-Process -Name Roda -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 }
        if ($p) { break }
        Start-Sleep -Milliseconds 500
    }
    Start-Sleep -Seconds 1
    # reserve the bar heights so maximised windows stop at them (tune if the gap is wrong: Cairo menu bar ~24, dock ~44
    # at 1024x768 / 100% DPI). Set after Cairo's bars exist, so it overrides whatever Cairo set.
    if ($InPE) { Set-WorkArea 24 44 }
}

function Start-LogCopy {
    # 289: the 30 s copy of the boot logs to <stick>\ianitorpe\logs runs in ONE hidden cmd that the panel does not wait
    # for, so a slow or busy stick no longer stops the window. The next copy starts only when the last one has ended.
    # The boot logs keep the one naming (67A): X:\ianitor-menu.log -> ianitor-menu-<session start>.txt; Roda's own
    # logs go to logs\roda under their own names (the Logs viewer lists them too; was logs\cairo before 439A).
    if ($Ui.CopyProc) { try { if (-not $Ui.CopyProc.HasExited) { return } } catch { } }
    if (-not $Ui.LogStick) { $Ui.LogStick = Find-Stick }
    if (-not $Ui.LogStick) { return }
    $to = Join-Path $Ui.LogStick 'ianitorpe\logs'
    $steps = New-Object System.Collections.Generic.List[string]
    $steps.Add('md "' + $to + '\roda" 2>nul')
    foreach ($lf in @($LogFile, (Join-Path $env:SystemDrive 'ianitor-notae.log'), (Join-Path $env:SystemDrive 'ianitor-notae-err.log'),
                      (Join-Path $env:SystemDrive 'ianitor-override.log'), (Join-Path $env:SystemDrive 'ianitor-wifi.log'))) {   # Wi-Fi (1 Dec): + the Wi-Fi boot log
        if (Test-Path -LiteralPath $lf) {
            $nm = [IO.Path]::GetFileNameWithoutExtension($lf) + '-' + $LogStamp + '.txt'
            $steps.Add('copy /y "' + $lf + '" "' + (Join-Path $to $nm) + '" >nul 2>&1')
        }
    }
    $rodaLogs = Join-Path $env:SystemRoot 'System32\config\systemprofile\AppData\Local\Roda\Logs'
    if (Test-Path -LiteralPath $rodaLogs) { $steps.Add('copy /y "' + $rodaLogs + '\*" "' + $to + '\roda\" >nul 2>&1') }
    $si = New-Object System.Diagnostics.ProcessStartInfo (Join-Path $Sys 'cmd.exe')
    $si.Arguments = '/c "' + ($steps -join ' & ') + '"'
    $si.UseShellExecute = $false; $si.CreateNoWindow = $true
    $Ui.CopyProc = [System.Diagnostics.Process]::Start($si)
}

function Start-Fallback {
    # the cmd menu, in its own window; when it closes, the panel is tried again
    Write-MenuLog 'fallback: ianitor-menu.cmd'
    $cmdMenu = Join-Path $Sys 'ianitor-menu.cmd'
    if (Test-Path $cmdMenu) { Start-Process -FilePath (Join-Path $Sys 'cmd.exe') -ArgumentList '/c', $cmdMenu, 'nobg' -Wait }
    else { Start-Process -FilePath (Join-Path $Sys 'cmd.exe') -ArgumentList '/k', 'title IanitorPE (menu missing)' -Wait }
}

function Show-Menu {
    [System.Windows.Forms.Application]::EnableVisualStyles()
    $scr = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $Ui.ScreenW = if ($Width) { $Width } else { $scr.Width }; $Ui.ScreenH = if ($Height) { $Height } else { $scr.Height }
    $Ui.Wall = Get-Wall
    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'IanitorPE'
    $form.FormBorderStyle = 'None'
    $form.StartPosition = 'Manual'
    $form.ShowInTaskbar = $true
    $form.KeyPreview = $true
    $form.BackColor = (C 23 28 39)
    $ico = Join-Path $Dir 'ianitor.ico'
    if (Test-Path $ico) { try { $form.Icon = New-Object System.Drawing.Icon $ico } catch { } }
    $form.GetType().GetProperty('DoubleBuffered', [Reflection.BindingFlags]'NonPublic,Instance').SetValue($form, $true, $null)
    $Ui.Form = $form
    if (-not $script:MenuErrOn) {
        # see SetUnhandledExceptionMode above: errors inside the panel land here, never in .NET's own box
        $script:MenuErrOn = $true
        [System.Windows.Forms.Application]::add_ThreadException({ param($s, $e) Invoke-MenuError $e.Exception })
    }
    Update-Rows; Update-Layout

    $form.Add_Paint({
        param($sender, $e)
        try {
            $e.Graphics.DrawImage($Ui.Wall, [System.Drawing.Rectangle]::new(0, 0, $Ui.Pw, $Ui.Ph),
                                  [System.Drawing.Rectangle]::new($Ui.Px, $Ui.Py, $Ui.Pw, $Ui.Ph), [System.Drawing.GraphicsUnit]::Pixel)
            Draw-Panel $e.Graphics
        } catch { Write-MenuLog ('paint: ' + $_.Exception.Message) }
    })
    $form.Add_KeyDown({
        param($sender, $e)
        try { Invoke-Key ([string]$e.KeyCode) } catch { Write-MenuLog ('key: ' + $_.Exception.Message) }
        $e.Handled = $true; $e.SuppressKeyPress = $true
    })
    $form.Add_MouseMove({
        param($sender, $e)
        $hit = $null
        foreach ($h in $Ui.Hits) { if ($h[1].Contains([single]$e.X, [single]$e.Y)) { $hit = $h[0]; break } }
        $form.Cursor = if ($null -ne $hit) { [System.Windows.Forms.Cursors]::Hand } else { [System.Windows.Forms.Cursors]::Default }
        if ($null -ne $hit -and $hit -ne $Ui.Sel) { $Ui.Sel = $hit; $form.Invalidate() }
    })
    $form.Add_MouseWheel({
        # 857C: the wheel scrolls a tile area that is too tall for the screen (one tile row per notch)
        param($sender, $e)
        try {
            if ($Ui.Screen -ne 'tools' -or -not $Ui.TileClip) { return }
            $step = 106 * (Get-Scale)
            $Ui.TileScroll = [Math]::Min($Ui.TileScrollMax, [Math]::Max(0, $Ui.TileScroll - [Math]::Sign($e.Delta) * $step))
            Update-Layout; $form.Invalidate()
        } catch { Write-MenuLog ('wheel: ' + $_.Exception.Message) }
    })
    $form.Add_MouseClick({
        param($sender, $e)
        if ($e.Button -ne 'Left') { return }
        foreach ($h in $Ui.Hits) {
            if ($h[1].Contains([single]$e.X, [single]$e.Y)) {
                $Ui.Sel = $h[0]
                try { Invoke-Key 'Enter' } catch { Write-MenuLog ('click: ' + $_.Exception.Message) }
                break
            }
        }
    })
    $form.Add_FormClosing({
        param($sender, $e)
        # Alt+F4 hides it (it is brought back by the doorway icon); only Windows closing it ends it
        if ($e.CloseReason -eq 'UserClosing' -and -not $Ui.Quit) { $e.Cancel = $true; Hide-Panel }
    })
    # a second start of this script (the doorway icon) sets the event: bring the panel back
    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 250
    # it also logs any stall: a tick more than 2 s late means this window's thread (or the whole PC) stood still
    # (second VM run, 28 Nov: the strip took no clicks for a while, then came back by itself)
    $Ui.LastTick = [DateTime]::Now
    $timer.Add_Tick({
        $now = [DateTime]::Now; $late = ($now - $Ui.LastTick).TotalSeconds; $Ui.LastTick = $now
        if ($late -gt 2) {
            $me = Get-Process -Id $PID
            Write-MenuLog ("stall: the panel stood still for {0:N1} s (this process: {1:N0} MB, CPU {2:N1} s)" -f $late, ($me.WorkingSet64 / 1MB), $me.CPU)
        }
        # keep the bars reserved EVERY tick (250 ms), not throttled to 2 s: Cairo intermittently resets the work area, and a
        # window maximised during the gap clips under the top bar (VM 29 Nov: the first Dossier launch clipped, the second
        # was clean - a timing race, not a fundamental fault; Dossier's own WM_GETMINMAXINFO clamp works once the area is
        # right). Sync-WorkArea GETs first and only SETs on a mismatch, so steady state is a cheap no-op (no re-broadcast,
        # no flicker); it writes only in the brief window right after Cairo wipes it, closing the clip gap to one tick.
        if ($InPE -and $null -ne $Ui.WaTop) { [void](Sync-WorkArea $false) }
        # a "Started ..." note fades after 6 s: it stayed up after the program was closed again (Erlend, 30 Nov)
        if ($Ui.Message -ne $Ui.MsgSeen) { $Ui.MsgSeen = $Ui.Message; $Ui.MsgAt = $now }
        elseif ($Ui.Message -like 'Started *' -and -not $Ui.Confirm -and ($now - $Ui.MsgAt).TotalSeconds -ge 6) {
            $Ui.Message = ''; $Ui.MsgSeen = ''; Update-Layout
        }
        # programs that maximise over the whole monitor (Partition Expert): moved into the work area, checked once a second
        if ($InPE -and (-not $Ui.LastWin -or ($now - $Ui.LastWin).TotalMilliseconds -ge 1000)) { $Ui.LastWin = $now; Sync-FullScreenWindows }
        # Cairo's exit code, once, when it ends (1 Dec: the keyboard list ends the process with no managed crash note;
        # the code says what killed it: C0000005 access violation, C00000FD stack overflow, C0000409 / 80131623 fail-fast)
        if ($script:RodaProc -and -not $script:RodaExitLogged) {
            try {
                if ($script:RodaProc.HasExited) {
                    $script:RodaExitLogged = $true
                    $code = $script:RodaProc.ExitCode
                    Write-MenuLog ('Roda ended: exit code {0} (0x{1:X8}), pid {2}' -f $code, $code, $script:RodaProc.Id)
                    if ($script:RodaDumpDir) {
                        $dumps = @(Get-ChildItem $script:RodaDumpDir -Filter '*-crash-*.dmp' -ErrorAction SilentlyContinue)
                        Write-MenuLog ('Roda crash dumps on the stick: ' + $dumps.Count)
                    }
                }
            } catch { Write-MenuLog ('Roda exit check: ' + $_.Exception.Message); $script:RodaExitLogged = $true }
        }
        # memory, every 30 s: WinPE has no page file, and the VM froze more than once (28 Nov); free RAM and the three
        # biggest processes say whether memory runs out
        if (-not $Ui.LastMem -or ($now - $Ui.LastMem).TotalSeconds -ge 30) {
            $Ui.LastMem = $now
            try {
                $os = Get-CimInstance Win32_OperatingSystem
                $top = Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 3 |
                       ForEach-Object { '{0} {1:N0} MB' -f $_.ProcessName, ($_.WorkingSet64 / 1MB) }
                Write-MenuLog ('memory: {0:N0} of {1:N0} MB free; biggest: {2}' -f ($os.FreePhysicalMemory / 1KB), ($os.TotalVisibleMemorySize / 1KB), ($top -join ', '))
            } catch { Write-MenuLog ('memory: ' + $_.Exception.Message) }
            # the logs to the stick (<stick>\ianitorpe\logs), so they outlive a frozen or restarted PE; X: is in memory.
            # The VM went black twice about 20 minutes after boot, CPU 0, memory fine (28 Nov): these show what ran last.
            if ($InPE) { try { Start-LogCopy } catch { Write-MenuLog ('log copy: ' + $_.Exception.Message) } }
        }
        # 312: the BitLocker re-check's answer (and a re-check after the unlock console closed)
        Update-LockCheck
        if ($showEvent.WaitOne(0)) { Write-MenuLog 'show (doorway)'; Show-Panel }
    })
    $timer.Start()
    # the first seconds on top, so Cairo's desktop coming up late does not cover the panel
    $form.TopMost = $true
    $t2 = New-Object System.Windows.Forms.Timer
    $t2.Interval = 3000
    $t2.Add_Tick({ $form.TopMost = $false; $form.Activate(); $t2.Stop() })
    $t2.Start()
    if ($AutoCloseSeconds -gt 0 -and $env:IANITOR_TEST_THROW) {
        # test hook: an error inside a timer tick, as a click or a paint would raise it; it must reach Invoke-MenuError
        # (log + message line), never .NET's own box, and the panel must still close on time
        $t4 = New-Object System.Windows.Forms.Timer; $t4.Interval = 300
        $t4.Add_Tick({ $t4.Stop(); throw ('test error from a timer tick: ' + $env:IANITOR_TEST_THROW) })
        $t4.Start()
    }
    if ($AutoCloseSeconds -gt 0) {
        $t3 = New-Object System.Windows.Forms.Timer
        $t3.Interval = $AutoCloseSeconds * 1000
        $t3.Add_Tick({
            if ($TestKeys) { foreach ($k in @($TestKeys -split ',' | Where-Object { $_ })) { Write-MenuLog "key $k"; Invoke-Key $k.Trim() } }
            $png = Join-Path $env:TEMP 'ianitor-menu-window.png'
            if ($form.Visible) {
                $b = New-Object System.Drawing.Bitmap $form.Width, $form.Height
                $form.DrawToBitmap($b, [System.Drawing.Rectangle]::new(0, 0, $form.Width, $form.Height)); $b.Save($png); $b.Dispose()
                Write-Host "window shot: $png"
            }
            $Ui.Quit = $true; $form.Close()
        })
        $t3.Start()
    }
    Write-MenuLog ("panel {0}x{1} at {2},{3} on {4}x{5}" -f $Ui.Pw, $Ui.Ph, $Ui.Px, $Ui.Py, $Ui.ScreenW, $Ui.ScreenH)
    [System.Windows.Forms.Application]::Run($form)
}

Write-MenuLog ("==== ianitor-menu.ps1 boot={0} pe={1} dryrun={2}" -f [bool]$Boot, $InPE, [bool]$DryRun)
if ($Boot) {
    # the stick's keyboard layout first, so Cairo and every program started after it get it
    try { [void](Set-Keyboard $Ui.Kbd) } catch { Write-MenuLog ('keyboard: ' + $_.Exception.Message) }
    # 303: a builder stick's keyboard.txt says the builder set the time zone in the image: keep that zone at boot
    $zoneByBuilder = $false
    try {
        $st0 = Find-Stick
        if ($st0) { $kf = Join-Path $st0 'ianitorpe\keyboard.txt'; if (Test-Path -LiteralPath $kf) { $zoneByBuilder = [bool](Select-String -LiteralPath $kf -SimpleMatch '# time zone set by the builder' -Quiet) } }
    } catch { }
    if ($zoneByBuilder) { Write-MenuLog 'time zone: kept as the builder set it' } else { Set-ZoneForKeyboard $Ui.Kbd }
    # 1532B: on the light theme the classic frames go light too, before Roda and every program start. NEW, NON-FATAL.
    if ($PanelTheme -eq 'light' -and $InPE) { Set-LightFrameColors }
    try { Start-Roda } catch { Write-MenuLog ('Roda: ' +$_.Exception.Message) }
    while ($true) {
        try { Show-Menu } catch { Write-MenuLog ('panel failed: ' + $_.Exception.Message + ' at ' + $_.InvocationInfo.PositionMessage) }
        $Ui.Form = $null; $Ui.Quit = $false
        Start-Fallback
    }
} else {
    try { Show-Menu } catch { Write-MenuLog ('panel failed: ' + $_.Exception.Message + ' at ' + $_.InvocationInfo.PositionMessage); throw }
}
