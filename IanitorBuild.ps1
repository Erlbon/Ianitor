<#
  IanitorBuild.ps1 - the shared library behind the Ianitor builder (host side, full Windows, NOT the PE).
  Part of Ianitor. Licence: MIT (see LICENSE in the repo).

  Used by:
    - ianitor-builder.ps1 (the window), dot-sourced;
    - Build-Ianitor.ps1 (the build engine), dot-sourced or called as a command (below), so a build without the window
      fetches exactly the same files.

  What it does:
    - settings: one JSON file that says everything about a build (Read-IbSettings / Save-IbSettings);
    - facts about this PC: administrator, ADK + Windows PE add-on, free space, USB disks, pinget;
    - the Windows source: the user's own ISO / install.esd / install.wim, or Windows' own ESD from Microsoft's Media
      Creation Tool catalog (the user's own download from Microsoft; nothing of Microsoft's is shipped by us);
    - downloads with a hash check (SHA-256 for tools, SHA-1 for Microsoft's ESD, which is the hash its catalog gives);
    - the progress lines that the engine prints and the window reads (the "engine protocol", below).

  Command use (prints engine-protocol lines, exit 0 = done, 1 = failed):
    powershell -File IanitorBuild.ps1 -Do FetchEsd    -Settings <settings.json>
    powershell -File IanitorBuild.ps1 -Do FetchTools  -Settings <settings.json>
    powershell -File IanitorBuild.ps1 -Do FetchPinget -Settings <settings.json>
    powershell -File IanitorBuild.ps1 -Do Catalog     -Settings <settings.json>   (refresh the ESD catalog only)
    powershell -File IanitorBuild.ps1 -Do FetchSignatures -Settings <settings.json> (ClamAV signatures, this PC)

  Engine protocol: every line that starts with "IANITOR-" is for the window; all other lines are the raw output.
    IANITOR-STAGE <n> <of> <safe|unsafe> <plain words>   a new stage; "unsafe" = Stop is not offered
    IANITOR-PCT <0-100>                                    progress of the current stage
    IANITOR-OUTPUT <path>                                  a finished file (ISO, boot.wim)
    IANITOR-RESULT <ok|warn|fail> <plain words>            the last line of a run

  ASCII only. No paths of anyone's PC in here: every place comes from the settings.
#>
[CmdletBinding()]
# own variable names, so dot-sourcing this file never overwrites a caller's $Settings or $Do (it did, 1 Dec);
# -Do and -Settings still work on the command line
param([Alias('Do')][string]$IbDo, [Alias('Settings')][string]$IbSettingsPath)

# ---------------------------------------------------------------- constants ------------------------------------------

# The Media Creation Tool's Windows 11 catalog (a cab around an LZ-compressed products.xml). Checked 1 Dec 2026: it
# redirects to Products-Win11-24H2-6B.cab on download.microsoft.com.
$PSDefaultParameterValues['ConvertFrom-Json:DateKind'] = 'String'   # PowerShell 7 turns ISO times in JSON into DateTime; keep them as text, as 5.1 does (5.1 ignores this)
$IbCatalogUrl = 'https://go.microsoft.com/fwlink/?LinkId=2156292'
# Microsoft's own download hosts (286): the catalog must come from one of these over https (the ESDs have their SHA-1)
$IbMicrosoftHost = '(^|\.)microsoft\.com$'

# The ADK version the Ianitor build was tested with; a package manager installs this one.
$IbAdkTested = '10.1.26100.9457'
$IbAdkIds = @('Microsoft.WindowsADK', 'Microsoft.WindowsADK.WinPEAddon')
$IbAdkPage = 'https://learn.microsoft.com/windows-hardware/get-started/adk-install'
# the two installers pinget fetches for that version, as winget's manifests pin them (microsoft/winget-pkgs,
# manifests/m/Microsoft/WindowsADK[/WinPEAddon]/10.1.26100.9457, read 6 Dec 2026); sizes from download.microsoft.com.
# pinget checks the hash itself; tests\builder\check.ps1 fetches both through pinget and checks name and hash again.
$IbAdkInstallers = @{
    'Microsoft.WindowsADK'            = @{ Sha256 = 'ac6a930fdb5c2980ba5fefe606d47edaafcf5f647b4337411500d158ea77300f'; Size = 2233776 }
    'Microsoft.WindowsADK.WinPEAddon' = @{ Sha256 = 'd4de67acc83de253ccc941dd0590808d83726bdd8ea768a374a7beaff7949d6a'; Size = 1951784 }
}
# the one feature of each that the build uses (2A, 6 Dec 2026): Deployment Tools (DISM, oscdimg, DandISetEnv)
# and Windows PE (copype, MakeWinPEMedia, WinPE_OCs); each installer's own log file in <work>\logs
# what the two installers fetch for the features above (burn downloads only the chosen features' packages): the sums
# of the payloads' FileSize in each bundle's burn manifest for the packages it installed, ADK 10.1.26100.9457, checked
# against what landed in %ProgramData%\Package Cache on the test PC, 6 Dec 2026 (41.0 and 1,894.1 MB). Installed, the kit
# takes 2,158,894,054 bytes under Windows Kits\10\Assessment and Deployment Kit; the package cache keeps its copy.
$IbAdkPayload = @{ 'Microsoft.WindowsADK' = [int64]40741888; 'Microsoft.WindowsADK.WinPEAddon' = [int64]1984631646 }
$IbAdkInstalled = [int64]2158894054
$IbAdkFeatures = @{
    'Microsoft.WindowsADK'            = @{ Feature = 'OptionId.DeploymentTools'; Name = 'Deployment Tools'; Log = 'adk-setup.log' }
    'Microsoft.WindowsADK.WinPEAddon' = @{ Feature = 'OptionId.WindowsPreinstallationEnvironment'; Name = 'Windows PE'; Log = 'adk-winpe-setup.log' }
}

# Pinget (Devolutions, MIT): the portable winget-compatible client; the builder always uses it, never winget (913B).
# 0.15.0 (test PC job 2, 6 Dec 2026): 0.14.1 took the installer's file name from the URL, and Microsoft's fwlink for the
# ADK has none ("failed to replace ...\pinget-install\ with ...\.part"); 0.15.0 names it <id>.<version>.exe instead.
# 0.16.0 (31 Dec 2026): passes the --override value on unchanged, where 0.15.0 split it and joined it again.
# Each version has its own folder (cache\pinget\<version>), so a work folder that holds an older pinget never uses it.
$IbPinget = @{
    Version = '0.16.0'
    Url     = 'https://github.com/Devolutions/pinget/releases/download/v0.16.0/pinget-windows-x64.zip'
    Sha256  = '619f8969d562498e01a6e9e82acc26805acbab322dcd5f2ec2c2a12634ec9603'
    Size    = 7391385
}

# Job 4 (1844A-1850A, 6 Dec 2026): this PC's own Windows can be the Windows source when its system files are the
# same build as the ADK's Windows PE (10.0.26100.1, whatever the ADK's own version says): Windows 11 24H2 and 25H2.
$IbPeBuild = 26100
# the files an N edition lacks (Media Foundation) and the Wi-Fi message files a Windows without English (US) lacks: the
# build goes on without them and names them (1847A, 1848A)
$IbMediaDlls = @('mfplat.dll', 'RTWorkQ.dll')
$IbWifiMui = @('nwifi.sys.mui', 'ndisuio.sys.mui')

$IbEsdGuess = [int64](4.4GB)   # Windows 11 ESD before Microsoft's list is read (the page says "about"; the list has the exact size)
$IbMinFree = 20GB   # work folder: copype + mount + ESD (4.4 GB) + tools + ISO; generous on purpose

# ---------------------------------------------------------------- engine protocol ------------------------------------

# Messages go straight to stdout, never into the pipeline, so a function that prints progress can still return a value.
function Write-IbOut([string]$Text) { [Console]::Out.WriteLine($Text) }
function Write-IbStage([int]$N, [int]$Of, [bool]$Safe, [string]$Text) {
    Write-IbOut ('IANITOR-STAGE ' + $N + ' ' + $Of + ' ' + $(if ($Safe) { 'safe' } else { 'unsafe' }) + ' ' + $Text)
}
function Write-IbPct([double]$Pct) { Write-IbOut ('IANITOR-PCT ' + [int][Math]::Floor($Pct)) }
function Write-IbResult([string]$Kind, [string]$Text) { Write-IbOut ('IANITOR-RESULT ' + $Kind + ' ' + $Text) }

function ConvertFrom-IbLine([string]$Line) {
    # one output line -> @{ Kind = stage|pct|output|result|raw; ... }
    $m = [regex]::Match($Line, '^IANITOR-STAGE\s+(\d+)\s+(\d+)\s+(safe|unsafe)\s+(.*)$')
    if ($m.Success) { return @{ Kind = 'stage'; N = [int]$m.Groups[1].Value; Of = [int]$m.Groups[2].Value; Safe = ($m.Groups[3].Value -eq 'safe'); Text = $m.Groups[4].Value.Trim() } }
    $m = [regex]::Match($Line, '^IANITOR-PCT\s+(\d{1,3})\s*$')
    if ($m.Success) { return @{ Kind = 'pct'; Pct = [Math]::Min(100, [int]$m.Groups[1].Value) } }
    $m = [regex]::Match($Line, '^IANITOR-OUTPUT\s+(.+)$')
    if ($m.Success) { return @{ Kind = 'output'; Path = $m.Groups[1].Value.Trim() } }
    $m = [regex]::Match($Line, '^IANITOR-RESULT\s+(ok|warn|fail)\s*(.*)$')
    if ($m.Success) { return @{ Kind = 'result'; Result = $m.Groups[1].Value; Text = $m.Groups[2].Value.Trim() } }
    return @{ Kind = 'raw'; Text = $Line }
}

# ---------------------------------------------------------------- settings -------------------------------------------

# 6 Dec 2026: the Windows drive must not fill up. The work folder (downloads, Windows, the tools, the build, the ISO)
# goes on this PC's internal drive with the most free space that is not the Windows drive; the Windows drive only when
# the PC has no other. USB, SD and FireWire drives, mounted disk images and drives that are not NTFS (DISM mounts the PE
# image in the work folder) never count.
$IbNotInternalBus = @('USB', 'SD', 'MMC', '1394', 'File Backed Virtual')

function Get-IbLocalDrives {
    # this PC's fixed drives with a letter -> objects Letter ('D'), Free, Size, FileSystem, Bus ('' when Windows cannot say)
    $out = @()
    foreach ($v in @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction SilentlyContinue)) {
        $l = ([string]$v.DeviceID).Substring(0, 1).ToUpperInvariant()
        $bus = ''
        try { $p = @(Get-Partition -DriveLetter $l -ErrorAction Stop)[0]; $bus = [string](Get-Disk -Number $p.DiskNumber -ErrorAction Stop).BusType } catch { $bus = '' }
        $out += [pscustomobject]@{ Letter = $l; Free = [int64]$v.FreeSpace; Size = [int64]$v.Size; FileSystem = [string]$v.FileSystem; Bus = $bus }
    }
    return $out
}

function Select-IbWorkDrive($Drives, [string]$SystemDrive) {
    # -> @{ Letter; Why }. Pure, so the tests can give it made-up drives.
    $sys = $SystemDrive.Substring(0, 1).ToUpperInvariant()
    $other = @(@($Drives) | Where-Object { $_ -and ([string]$_.Letter).ToUpperInvariant() -ne $sys -and [string]$_.FileSystem -eq 'NTFS' -and $IbNotInternalBus -notcontains [string]$_.Bus } |
        Sort-Object { [int64]$_.Free } -Descending)
    if ($other.Count) {
        $d = $other[0]; $l = ([string]$d.Letter).ToUpperInvariant()
        return @{ Letter = $l; Why = ($l + ': is this PC' + [char]39 + 's internal drive with the most free space (' + (Format-IbSize ([int64]$d.Free)) + ' free). ' +
            'Drive ' + $sys + ': holds Windows, so the builder keeps its downloads and builds on another drive.') }
    }
    return @{ Letter = $sys; Why = ('Drive ' + $sys + ': holds Windows, but this PC has no other internal NTFS drive (USB and SD drives and mounted disk images do not count).') }
}

$script:IbWorkDefault = $null
function Get-IbDefaultWork {
    # -> @{ Dir; Letter; Why }: the suggested work folder, asked of Windows once per run
    if (-not $script:IbWorkDefault) {
        $sel = Select-IbWorkDrive @(Get-IbLocalDrives) $env:SystemDrive
        $script:IbWorkDefault = @{ Dir = ($sel.Letter + ':\IanitorBuild'); Letter = $sel.Letter; Why = $sel.Why }
    }
    return $script:IbWorkDefault
}

function New-IbSettings([string]$RepoRoot, [string]$WorkDir = '') {
    # the defaults for a first run; every place is under the work folder unless the user picks another. The work folder
    # is the one given, else the suggested one (Get-IbDefaultWork: not the Windows drive when the PC has another).
    $base = $(if ($WorkDir) { $WorkDir } else { (Get-IbDefaultWork).Dir })
    return [ordered]@{
        # 2 = job 4 (6 Dec 2026): this PC's own Windows is a source (Read-IbSettings moves an older file's "download" to it)
        SchemaVersion = 2
        RepoRoot      = $RepoRoot
        WorkDir       = $base
        # not Join-Path: it throws for a drive that is not there (a settings file can name an unplugged drive)
        OutputDir     = ($base.TrimEnd([char]92) + [char]92 + 'output')
        # Kind: thispc (this PC's own Windows; the default, 1844A: the builder falls back to download on a PC that does not
        # fit), download (Microsoft's ESD) or file (the user's own ISO / install.esd / install.wim)
        Source        = [ordered]@{ Kind = 'thispc'; Path = ''; Language = 'en-us'; Esd = $null }
        Tools         = [ordered]@{}
        ToolPaths     = [ordered]@{}   # tool id -> a local build folder used instead of the download (dogfood, dev builds)
        # the engine's build switches; DevOverride (256): bake ianitor-override.ps1 into the boot line (developer test loop)
        # GiveAway (1358B, 4 Dec 2026): the GPL source goes onto the stick only for a stick that is given away; off by default
        # ShowPlanned (1706A, 5 Dec 2026): the planned tiles show in the IanitorPE menu only in a developer build
        # DevAgent (1838A/1840A, 6 Dec 2026): the test agent on COM1 (ianitor-agent.ps1) for test rounds in a VM; the engine
        # refuses it in a release build (Test-IbReleaseSwitches)
        Options       = [ordered]@{ NoWifi = $false; Aero = $false; RodaShell = $false; DevOverride = $false; GiveAway = $false; ShowPlanned = $false; DevAgent = $false }
        # BootSigning (314): '2011' (older PCs) or '2023' (PCs with the 2023 Secure Boot certificate: MakeWinPEMedia /bootex)
        Output        = [ordered]@{ Iso = $true; IsoName = 'IanitorPE.iso'; Stick = $null; BootSigning = '2011' }
        Keyboard      = ''   # 303: the stick's keyboard (an id from the panel's list, e.g. no, us, de); '' = the panel's own default
        TimeZone      = ''   # 303: a Windows time zone id for /Set-TimeZone; '' = W. Europe Standard Time (the old default)
        ExtraDrivers  = ''   # 308: a folder of extra drivers (storage, network) added to boot.wim; '' = none
    }
}

function Test-IbSettingsValues($S) {
    # values that go into generated command lines must be plain (287): a settings file can be loaded by hand
    $bad = @()
    if ($S.Output.IsoName -and -not ([string]$S.Output.IsoName -match '^[A-Za-z0-9._ -]+\.iso$')) { $bad += ('ISO name "' + $S.Output.IsoName + '" (letters, digits, dot, dash, space; ends in .iso)') }
    if ($S.Output.Stick) {
        if (-not ([string]$S.Output.Stick.Letter -match '^[A-Za-z]$')) { $bad += ('stick letter "' + $S.Output.Stick.Letter + '" (one letter)') }
    }
    if ($S.Output.Contains('BootSigning') -and $S.Output.BootSigning -and -not ([string]$S.Output.BootSigning -match '^(2011|2023)$')) { $bad += ('boot signing "' + $S.Output.BootSigning + '" (2011 or 2023)') }
    if ($S.Contains('Keyboard') -and $S.Keyboard -and -not ([string]$S.Keyboard -match '^[a-z]{2}$|^[0-9a-fA-F]{4}:[0-9a-fA-F]{8}$')) { $bad += ('keyboard "' + $S.Keyboard + '"') }
    if ($S.Contains('TimeZone') -and $S.TimeZone -and -not ([string]$S.TimeZone -match '^[A-Za-z0-9 .()+-]+$')) { $bad += ('time zone "' + $S.TimeZone + '"') }
    return $bad
}

function Test-IbPathOnLetter([string]$Path, [string]$Letter) {
    # is this path on drive <Letter>:? (252) A share path or an empty one never is.
    if (-not $Path -or -not $Letter) { return $false }
    try { $r = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($Path)) } catch { return $false }
    return ($r -and $r.Length -ge 2 -and $r[1] -eq ':' -and $r.Substring(0, 1).ToUpperInvariant() -eq $Letter.Substring(0, 1).ToUpperInvariant())
}

function Get-IbDiskNumberOfPath([string]$Path) {
    # 2431: the number of the disk a path's drive letter lives on; -1 when it cannot be told (a share, no such drive)
    if (-not $Path) { return -1 }
    try {
        $r = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($Path))
        if (-not $r -or $r.Length -lt 2 -or $r[1] -ne ':') { return -1 }
        $part = Get-Partition -DriveLetter $r.Substring(0, 1) -ErrorAction Stop
        return [int]@($part)[0].DiskNumber
    } catch { return -1 }
}

function Test-IbPathOnStick([string]$Path, [string]$Letter, [int]$DiskNumber = -1) {
    # 2431: is this path on the stick that is erased? The same letter, or ANOTHER letter on the same disk (MakeWinPEMedia
    # /UFD erases the whole disk, so a second partition of the stick goes with it).
    if (Test-IbPathOnLetter $Path $Letter) { return $true }
    if ($DiskNumber -lt 0) { return $false }
    return ((Get-IbDiskNumberOfPath $Path) -eq $DiskNumber)
}

function Get-IbStickProblems($S, [string]$Letter, [switch]$WithAdvice, [int]$DiskNumber = -1) {
    # 252: the work folder, the output folder and the Windows source must not be on the stick that is erased
    # -WithAdvice (915B): each item also says what to do (the builder's "Still needed" list)
    # -DiskNumber (2431): the stick's disk number, so a folder on a second partition of the stick is found as well
    $p = @()
    if (-not $Letter) { return $p }
    $fix = $(if ($WithAdvice) { ': choose a folder on another drive' } else { '' })
    $fixFile = $(if ($WithAdvice) { ': choose a file on another drive' } else { '' })
    if (Test-IbPathOnStick $S.WorkDir $Letter $DiskNumber) { $p += ('the work folder is on the stick (' + $Letter + ':)' + $fix) }
    if (Test-IbPathOnStick $S.OutputDir $Letter $DiskNumber) { $p += ('the output folder is on the stick (' + $Letter + ':)' + $fix) }
    if ($S.Source.Kind -eq 'file' -and (Test-IbPathOnStick $S.Source.Path $Letter $DiskNumber)) { $p += ('the Windows file is on the stick (' + $Letter + ':)' + $fixFile) }
    if ($S.Contains('ExtraDrivers') -and (Test-IbPathOnStick $S.ExtraDrivers $Letter $DiskNumber)) { $p += ('the extra drivers folder is on the stick (' + $Letter + ':)' + $fix) }
    return $p
}

function Test-IbStickConfirmed($Stick, [datetime]$Now = (Get-Date), [double]$MaxHours = 12) {
    # 2432: the stick in a settings file counts only when the user typed the confirmation for THIS run a short time ago;
    # a stick left in a settings file from an old run is never erased by a later engine run. -> @{ Ok; Why }
    $c = $null
    if ($Stick -and $Stick.Contains('Confirmed')) { try { $c = [datetime]::Parse([string]$Stick['Confirmed'], [Globalization.CultureInfo]::InvariantCulture) } catch { $c = $null } }
    if (-not $c) { return @{ Ok = $false; Why = 'The USB stick in the settings was never confirmed' } }
    $age = ($Now - $c).TotalHours
    if ($age -gt $MaxHours -or $age -lt -1) { return @{ Ok = $false; Why = ('The USB stick was confirmed ' + [int][Math]::Abs($age) + ' hours ago, not for this build') } }
    return @{ Ok = $true; Why = '' }
}

function Test-IbForeignStickFolder([string]$OutputDir) {
    # Each build deletes <output>\stick. True: that folder holds files, and no build made it (a build always makes ianitorpe in it)
    $dir = Join-Path $OutputDir 'stick'
    if (-not (Test-Path -LiteralPath $dir)) { return $false }
    if (Test-Path -LiteralPath (Join-Path $dir 'ianitorpe')) { return $false }
    return (@(Get-ChildItem -LiteralPath $dir -Force -ErrorAction Stop).Count -gt 0)
}
function Get-IbWorkFolderProblem([string]$Path) {
    # 2456: DISM needs the work folder on a fixed NTFS drive of this PC, not on a share, a stick or an exFAT disk.
    # '' = fine or cannot be told (a drive that is not there yet); otherwise one plain sentence about the folder.
    if (-not $Path) { return '' }
    try { $full = [IO.Path]::GetFullPath($Path); $root = [IO.Path]::GetPathRoot($full) } catch { return 'is not a folder name Windows accepts' }
    if (-not $root -or $root.Length -lt 2 -or $root[1] -ne ':') { return 'is on a network share (use a drive of this PC)' }
    try {
        $di = New-Object System.IO.DriveInfo($root)
        if (-not $di.IsReady) { return '' }
        if ($di.DriveType -ne [System.IO.DriveType]::Fixed) { return ('is on a ' + ([string]$di.DriveType).ToLowerInvariant() + ' drive (use a fixed disk inside this PC)') }
        if ($di.DriveFormat -ne 'NTFS') { return ('is on a drive formatted as ' + $di.DriveFormat + ' (Windows needs NTFS for the build)') }
    } catch { return '' }
    return ''
}

function Test-IbStickNow($Stick) {
    # 251: right before MakeWinPEMedia /UFD. The disk must still be the one the user confirmed (number, USB, serial when it
    # has one, size, name), and the letter must still belong to a partition of THAT disk. -> @{ Ok; Why }
    $d = Get-Disk -Number $Stick.Number -ErrorAction SilentlyContinue
    # the reasons start with a capital and have no full stop: the engine adds what to do (1050A)
    if (-not $d) { return @{ Ok = $false; Why = ('Disk ' + $Stick.Number + ' is gone') } }
    if ($d.BusType -ne 'USB' -or $d.IsBoot -or $d.IsSystem) { return @{ Ok = $false; Why = ('Disk ' + $Stick.Number + ' is not a USB stick any more') } }
    if ([string]$Stick.Serial -and ([string]$d.SerialNumber).Trim() -ne [string]$Stick.Serial) { return @{ Ok = $false; Why = ('Disk ' + $Stick.Number + ' has another serial number') } }
    if ($Stick.Size -and [int64]$d.Size -ne [int64]$Stick.Size) { return @{ Ok = $false; Why = ('Disk ' + $Stick.Number + ' has another size') } }
    if ($Stick.Name -and [string]$d.FriendlyName -ne [string]$Stick.Name) { return @{ Ok = $false; Why = ('Disk ' + $Stick.Number + ' has another name') } }
    if (-not ([string]$Stick.Letter -match '^[A-Za-z]$')) { return @{ Ok = $false; Why = 'The stick has no drive letter' } }
    $part = Get-Partition -DriveLetter ([string]$Stick.Letter) -ErrorAction SilentlyContinue
    if (-not $part) { return @{ Ok = $false; Why = ('Drive ' + $Stick.Letter + ': is gone') } }
    if ([int]$part.DiskNumber -ne [int]$Stick.Number) { return @{ Ok = $false; Why = ('Drive ' + $Stick.Letter + ': is now on another disk') } }
    return @{ Ok = $true; Why = '' }
}

function ConvertTo-IbOrdered($o) {
    # PS 5.1 ConvertFrom-Json gives PSCustomObjects; the window wants plain hashtables it can change
    if ($null -eq $o) { return $null }
    if ($o -is [System.Management.Automation.PSCustomObject]) {
        $h = [ordered]@{}
        foreach ($p in $o.PSObject.Properties) { $h[$p.Name] = ConvertTo-IbOrdered $p.Value }
        return $h
    }
    if ($o -is [System.Collections.IEnumerable] -and $o -isnot [string]) { return @(foreach ($x in $o) { ConvertTo-IbOrdered $x }) }
    return $o
}

function Read-IbSettings([string]$Path, [string]$RepoRoot, [switch]$MustExist) {
    # -MustExist (272): the engine and the command mode never fall back to the defaults (the suggested work folder) for a
    # missing or mistyped file; the window does (its first run has no file yet)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) {
        if ($MustExist) { throw ('the settings file is not there: ' + $Path) }
        return (New-IbSettings $RepoRoot)
    }
    $j = ConvertTo-IbOrdered (Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json)
    $hasWork = ($j -is [System.Collections.Specialized.OrderedDictionary] -and $j['WorkDir'])
    if ($MustExist -and -not $hasWork) { throw ('the settings file names no WorkDir: ' + $Path) }
    # a file that names its work folder needs no suggested one (that asks Windows for the disks)
    $d = New-IbSettings $RepoRoot $(if ($hasWork) { [string]$j['WorkDir'] } else { '' })
    foreach ($k in @($j.Keys)) {
        # nested sections merge key by key, so an older settings file still gets every new default
        if ($d[$k] -is [System.Collections.Specialized.OrderedDictionary] -and $j[$k] -is [System.Collections.Specialized.OrderedDictionary]) {
            foreach ($kk in @($j[$k].Keys)) { $d[$k][$kk] = $j[$k][$kk] }
        } else { $d[$k] = $j[$k] }
    }
    # 2471: the option was called CairoShell once; an older file's value is read once into RodaShell, and the old key is
    # dropped (the next save writes only RodaShell)
    if ($d.Options.Contains('CairoShell')) {
        if (-not ($j['Options'] -is [System.Collections.Specialized.OrderedDictionary] -and $j['Options'].Contains('RodaShell'))) { $d.Options['RodaShell'] = [bool]$d.Options['CairoShell'] }
        $d.Options.Remove('CairoShell')
    }
    # 1844A (6 Dec 2026): this PC's own Windows is the default whenever the PC fits. A file saved before job 4
    # (SchemaVersion 1) says "download" only because that was the default then; it moves to this PC's Windows once, on
    # a PC that fits. "file" (the user's own ISO or image) was always a choice and stays. (The
    # old default, a download, was not clear to a user.)
    $jv = 1; if ($j -is [System.Collections.Specialized.OrderedDictionary] -and $j['SchemaVersion']) { $jv = [int]$j['SchemaVersion'] }
    if ($jv -lt 2 -and [string]$d.Source.Kind -eq 'download' -and (Test-IbThisPc (Get-IbThisPcFacts)).Fits) { $d.Source.Kind = 'thispc' }
    $d.SchemaVersion = 2
    if ($RepoRoot) { $d.RepoRoot = $RepoRoot }
    $bad = @(Test-IbSettingsValues $d)
    if ($bad.Count) { throw ('the settings file has values that are not allowed: ' + ($bad -join '; ')) }
    return $d
}

function Save-IbSettings($S, [string]$Path) {
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    [IO.File]::WriteAllText($Path, ($S | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding($false)))
}

# ---------------------------------------------------------------- facts about this PC --------------------------------

function Test-IbAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

$IbAdminSid = 'S-1-5-32-544'   # Administrators, by SID: the name is localized

function Protect-IbFolder([string]$Dir) {
    # The builder runs programs from this folder as administrator, and a new folder on C: or D: can be written by every
    # program of every user. Afterwards only administrators and Windows itself can change it; everyone can still read it.
    # What is in it already gets the same rights and owner (an owner can always give himself the rights back).
    # -> '' or, in plain words, why it could not be done.
    if (-not (Test-IbAdmin)) { return '' }   # without administrator rights nothing here runs as administrator
    try {
        New-Item -ItemType Directory -Force -Path $Dir | Out-Null
        $admins = New-Object Security.Principal.SecurityIdentifier($IbAdminSid)
        $top = New-Object Security.AccessControl.DirectorySecurity
        $top.SetAccessRuleProtection($true, $false); $top.SetOwner($admins)
        foreach ($r in @(@($IbAdminSid, 'FullControl'), @('S-1-5-18', 'FullControl'), @('S-1-5-32-545', 'ReadAndExecute'))) {
            $top.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule((New-Object Security.Principal.SecurityIdentifier($r[0])), $r[1], 'ContainerInherit, ObjectInherit', 'None', 'Allow')))
        }
        $todo = New-Object 'System.Collections.Generic.Queue[object]'
        $todo.Enqueue((Get-Item -LiteralPath $Dir -Force))
        $first = $true
        while ($todo.Count) {
            $i = $todo.Dequeue()
            # a link would lead the change to a folder that is not the builder's
            if ($i.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw ($i.FullName + ' is a link to another place. Delete the link, then try again') }
            if ($first) { $acl = $top; $first = $false }
            else {
                $acl = $(if ($i.PSIsContainer) { New-Object Security.AccessControl.DirectorySecurity } else { New-Object Security.AccessControl.FileSecurity })
                $acl.SetAccessRuleProtection($false, $false); $acl.SetOwner($admins)
            }
            # not Set-Acl: that one also writes the audit list, and stops without the right to do so
            if ($PSVersionTable.PSEdition -eq 'Core') { [System.IO.FileSystemAclExtensions]::SetAccessControl($i, $acl) } else { $i.SetAccessControl($acl) }
            if ($i.PSIsContainer) { foreach ($c in @(Get-ChildItem -LiteralPath $i.FullName -Force)) { $todo.Enqueue($c) } }
        }
        return ''
    } catch { return ('The folder ' + $Dir + ' could not be protected, so other programs on this PC can change the tools in it: ' + $_.Exception.Message.TrimEnd('.') + '.') }
}

function Get-IbKitsRoot {
    # the Windows Kits folder this PC has registered (the ADK's or the Windows SDK's), or $null
    try { $k = [string](Get-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows Kits\Installed Roots' -ErrorAction Stop).KitsRoot10; if ($k) { return $k } } catch { }
    return $null
}

function Select-IbAdkInstallPath([string]$WorkDir, [string]$KitsRoot, [string]$SystemDrive) {
    # "Do not fill up the os drive" (6 Dec 2026). Both of Microsoft's ADK installers take /installpath <path> (their own
    # help text, adksetup.exe and adkwinpesetup.exe 10.1.26100.9457, read on the test PC). The kit goes onto the work folder's
    # drive, beside the work folder and not in it, so removing the work folder never breaks the kit. '' = no switch,
    # the installer's own choice: the work folder is on the Windows drive (or a share), or this PC has a Windows Kits
    # folder already (the Windows SDK or an older ADK), which the installers detect and install into.
    if ($KitsRoot) { return '' }
    try { $root = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($WorkDir)) } catch { return '' }
    if (-not $root -or $root.Length -lt 2 -or $root[1] -ne ':') { return '' }
    if ($root.Substring(0, 1) -ieq $SystemDrive.Substring(0, 1)) { return '' }
    return ($root.Substring(0, 2) + '\Windows Kits\10')
}
function Get-IbAdkInstallPath([string]$WorkDir) { return (Select-IbAdkInstallPath $WorkDir (Get-IbKitsRoot) $env:SystemDrive) }

function Find-IbAdk {
    # -> @{ Found; Root; Version; PeFound; PeVersion; Copype; Dism; MakeMedia; Tested }
    $r = @{ Found = $false; Root = $null; Version = $null; PeFound = $false; PeVersion = $null; Tested = $false }
    $kits = Get-IbKitsRoot
    if (-not $kits) { $kits = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10' }
    $adk = Join-Path $kits 'Assessment and Deployment Kit'
    $r.Root = $adk
    $r.Dism = Join-Path $adk 'Deployment Tools\amd64\DISM\dism.exe'
    $r.Copype = Join-Path $adk 'Windows Preinstallation Environment\copype.cmd'
    $r.MakeMedia = Join-Path $adk 'Windows Preinstallation Environment\MakeWinPEMedia.cmd'
    $r.Found = Test-Path -LiteralPath $r.Dism
    $r.PeFound = (Test-Path -LiteralPath $r.Copype) -and (Test-Path -LiteralPath (Join-Path $adk 'Windows Preinstallation Environment\amd64\WinPE_OCs'))
    $keys = @('HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*')
    foreach ($e in @(Get-ItemProperty $keys -ErrorAction SilentlyContinue)) {
        if ($e.DisplayName -eq 'Windows Assessment and Deployment Kit') { $r.Version = $e.DisplayVersion }
        elseif ($e.DisplayName -like 'Windows Assessment and Deployment Kit Windows Preinstallation Environment*') { $r.PeVersion = $e.DisplayVersion }
    }
    $r.Tested = ($r.Version -eq $IbAdkTested) -and ($r.PeVersion -eq $IbAdkTested)
    return $r
}

function Get-IbPingetDir([string]$WorkDir) { return (Join-Path $WorkDir ('cache\pinget\' + $IbPinget.Version)) }

function Get-IbPingetEnv([string]$WorkDir) {
    # where pinget keeps things, all in the work folder and named on the page (6 Dec 2026): its index and settings
    # (PINGET_APPROOT, else the admin's hidden AppData\Local\Devolutions\Pinget) and the installers it downloads (TEMP)
    $adk = Join-Path $WorkDir 'cache\adk'
    return @{ TEMP = $adk; TMP = $adk; PINGET_APPROOT = (Join-Path $WorkDir 'cache\pinget\state') }
}

function Find-IbPackageManager([string]$WorkDir) {
    # 913B: always pinget, never winget. The pinned pinget already fetched into the work folder; else none (it can be
    # fetched). An older version in cache\pinget is never used.
    if ($WorkDir) {
        $p = Join-Path (Get-IbPingetDir $WorkDir) 'pinget.exe'
        if (Test-Path -LiteralPath $p) { return @{ Kind = 'pinget'; Exe = $p } }
    }
    return @{ Kind = 'none'; Exe = $null }
}

function Get-IbAdkSetupSwitches([string]$Id, [string]$WorkDir, [string]$InstallPath = '') {
    # what Microsoft's installer itself is told (6 Dec 2026, 2A: only what the build uses). Its own help lists
    # these switches; the feature ids come from the installers' built-in option lists (unpacked on the test PC). Without
    # /features, /quiet adds six extras the build never uses (ICD, Configuration Designer, Performance Toolkit, UE-V,
    # two App-V sequencers). /ceip off: no telemetry. /norestart: never restarts the PC. /log: the installer's own log
    # goes into the work folder's logs, not the admin's Temp.
    $f = $IbAdkFeatures[$Id]
    $log = Join-Path (Join-Path $WorkDir 'logs') ($f.Log)
    # /installpath (Select-IbAdkInstallPath): the kit on the work folder's drive, not the Windows drive
    $ip = $(if ($InstallPath) { ' /installpath "' + $InstallPath + '"' } else { '' })
    return ('/quiet /norestart /ceip off /features ' + $f.Feature + $ip + ' /log "' + $log + '"')
}

function Get-IbAdkInstallArgs([string]$Kind, [string]$Id, [string]$WorkDir, $InstallPath = $null) {
    # $InstallPath: $null = Get-IbAdkInstallPath (this PC); '' = no /installpath (the tests give it either way)
    # the install line for one ADK package, pinned to the tested version. --disable-interactivity: the job runs
    # hidden, so nothing may wait on a question. winget also needs --accept-source-agreements (pinget accepts
    # it and ignores it since 0.15.0; 0.14.1 refused it, checked 1 Dec 2026). --override replaces the manifest's "/quiet" with
    # Get-IbAdkSetupSwitches, as ONE argument: the line is joined with spaces, so it is quoted and its own quotes
    # escaped (\"); pinget passes it on as it is, and the installer splits it as Windows does.
    $a = @('install', '--id', $Id, '--exact', '--version', $IbAdkTested, '--silent', '--accept-package-agreements', '--disable-interactivity')
    $a += '--override'
    if ($null -eq $InstallPath) { $InstallPath = Get-IbAdkInstallPath $WorkDir }
    $a += ('"' + (Get-IbAdkSetupSwitches $Id $WorkDir ([string]$InstallPath)).Replace('"', '\"') + '"')
    if ($Kind -eq 'winget') { $a += '--accept-source-agreements' }
    return $a
}

function Get-IbAdkActivity([datetime]$Since, [string]$LogDir, [string]$LogPrefix, [string]$CacheRoot = '') {
    # what Microsoft's ADK installer is doing while pinget only says "Waiting for burn installer to finish": the
    # installers are burn bundles, and burn downloads every package into Windows' own package cache
    # (%ProgramData%\Package Cache, new files land in .unverified first, then move into a {GUID}v<version> folder),
    # not into the work folder, and writes one log per package it installs into our log folder (<prefix>_NNN_package_
    # <name>.log). Counted: files in the cache written since $Since, and the newest package log. First run on the test PC,
    # 6 Dec 2026: the PE add-on fetched gigabytes there with nothing on the page ("Big NO NO in my book").
    if (-not $CacheRoot) { $CacheRoot = Join-Path $env:ProgramData 'Package Cache' }
    $r = @{ Cache = $CacheRoot; Bytes = [long]0; Files = 0; Newest = $null; Package = '' }
    $edge = $Since.AddSeconds(-5)
    try {
        $root = New-Object System.IO.DirectoryInfo($CacheRoot)
        if ($root.Exists) {
            foreach ($d in $root.GetDirectories()) {
                if ($d.LastWriteTime -lt $edge -and $d.Name -ne '.unverified') { continue }
                foreach ($f in $d.GetFiles('*', [System.IO.SearchOption]::AllDirectories)) {
                    if ($f.LastWriteTime -lt $edge) { continue }
                    $r.Bytes += $f.Length; $r.Files++
                    if ($null -eq $r.Newest -or $f.LastWriteTime -gt $r.Newest) { $r.Newest = $f.LastWriteTime }
                }
            }
        }
    } catch { }
    try {
        $log = Get-ChildItem -LiteralPath $LogDir -File -Filter ($LogPrefix + '_*_package_*') -ErrorAction Stop |
            Where-Object { $_.LastWriteTime -ge $edge } | Sort-Object LastWriteTime | Select-Object -Last 1
        if ($log -and $log.Name -match '_\d+_package_(.+?)(_(x86|amd64|arm64))?(_[a-z]{2}_[a-z]{2})?\.(log|txt)$') {
            # WindowsPEwimsDesktopEditions -> Windows PE wims Desktop Editions; WindowsPEScripts -> Windows PE Scripts
            $n = ($Matches[1] -replace '_', ' ') -replace 'WindowsPE', 'Windows PE '
            $r.Package = (([regex]::Replace($n, '(?<=[a-z])(?=[A-Z])', ' ')) -replace '\s+', ' ').Trim()
        }
    } catch { }
    return $r
}

function Format-IbAdkActivity($A) {
    # one line for the run row: how much Microsoft's installer has fetched, where to, and what it installs now
    $t = $(if ($A.Files) { (Format-IbSize $A.Bytes) + ' fetched into ' + $A.Cache } else { 'Microsoft''s installer is starting; it fetches into ' + $A.Cache })
    if ($A.Package) { $t += '; installing: ' + $A.Package }
    return $t
}

function Get-IbFreeBytes([string]$Path) {
    try {
        $root = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($Path))
        return (New-Object System.IO.DriveInfo($root)).AvailableFreeSpace
    } catch { return $null }
}

function Get-IbUsbDisks {
    # USB disks only (never an internal disk, never the system disk), each with its first drive letter
    $out = @()
    foreach ($d in @(Get-Disk -ErrorAction SilentlyContinue | Where-Object { $_.BusType -eq 'USB' -and -not $_.IsBoot -and -not $_.IsSystem })) {
        $letters = @(Get-Partition -DiskNumber $d.Number -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter } | ForEach-Object { [string]$_.DriveLetter })
        $out += [ordered]@{ Number = [int]$d.Number; Name = [string]$d.FriendlyName; Size = [int64]$d.Size; Serial = ([string]$d.SerialNumber).Trim(); Letter = $(if ($letters.Count) { $letters[0] } else { '' }) }
    }
    return $out
}

function Get-IbKeyboards([string]$MenuPath) {
    # 303: the panel's own keyboard list (pe\panel\ianitor-menu.ps1, $Keyboards), so the builder offers exactly what the
    # PE knows -> @{ Id; Name; Code; Tz } per layout. English (US) alone when the file cannot be read.
    $out = @()
    try {
        $t = [IO.File]::ReadAllText($MenuPath)
        foreach ($m in [regex]::Matches($t, "@\{\s*Id\s*=\s*'([a-z]{2})';\s*Name\s*=\s*'([^']+)';\s*Code\s*=\s*'([0-9a-fA-F]{4}:[0-9a-fA-F]{8})';\s*Tz\s*=\s*'([^']*)'\s*\}")) {
            $out += @{ Id = $m.Groups[1].Value; Name = $m.Groups[2].Value; Code = $m.Groups[3].Value.ToLowerInvariant(); Tz = $m.Groups[4].Value }
        }
    } catch { }
    if (-not $out.Count) { $out = @(@{ Id = 'us'; Name = 'English (US)'; Code = '0409:00000409'; Tz = '' }) }
    return $out
}

function Get-IbPcKeyboard($Keyboards) {
    # 303: this PC's own keyboard as an id from the list; when it is not one of them, this PC's raw layout code
    # (the panel accepts a code like 0413:00020409; 2 Dec, 372B); 'us' only when nothing can be read
    $codes = @()
    try { foreach ($l in @(Get-WinUserLanguageList)) { foreach ($tip in @($l.InputMethodTips)) { if ($tip) { $codes += ([string]$tip).ToLowerInvariant() } } } } catch { }
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
        $kl = [System.Windows.Forms.InputLanguage]::DefaultInputLanguage.Culture.KeyboardLayoutId
        $codes = @(('{0:x4}:{0:x8}' -f $kl)) + $codes
    } catch { }
    foreach ($c in $codes) { $hit = @($Keyboards | Where-Object { $_.Code -eq $c })[0]; if ($hit) { return $hit.Id } }
    foreach ($c in $codes) { if ($c -match '^[0-9a-f]{4}:[0-9a-f]{8}$') { return $c } }
    return 'us'
}

function Get-IbSignatureState([string]$WorkDir) {
    # 316: the ClamAV signatures fetched on this PC (<work>\cache\clamav-db) -> @{ Count; Bytes; Date }
    $db = Join-Path $WorkDir 'cache\clamav-db'
    $f = @(Get-ChildItem -LiteralPath $db -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.cvd', '.cld', '.cud' })
    if (-not $f.Count) { return @{ Count = 0; Bytes = 0; Date = $null } }
    return @{ Count = $f.Count; Bytes = [int64](($f | Measure-Object Length -Sum).Sum); Date = ($f | Sort-Object LastWriteTime -Descending | Select-Object -First 1).LastWriteTime }
}

function Format-IbSize([double]$Bytes) {
    if ($Bytes -ge 1GB) { return ('{0:N1} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N0} MB' -f ($Bytes / 1MB)) }
    return ('{0:N0} KB' -f ($Bytes / 1KB))
}

# ---------------------------------------------------------------- the version ----------------------------------------
# Ianitor uses the Redactor scheme (5 Dec 2026): the date + that day's release number, "2026-12-05#01" in the
# app and "v2026-12-05-01" as the git tag. Only a release has a number: the file VERSION in the repo holds the newest
# release, and a build shows it only when it is built from exactly that release (HEAD is its tag and no tracked file is
# changed). Every other build says "development build". Releases are made with dev\New-IanitorRelease.ps1.
# A zip from GitHub has no .git. The file VERSION.source says what it was made from: git writes the commit and its names
# into it when it makes the zip (export-subst in .gitattributes). A release's zip has the release's tag there; the zip of
# main has not.

function Test-IbVersion([string]$Version) { return [bool]($Version -match '^\d{4}-\d{2}-\d{2}#\d{2,}$') }

function ConvertTo-IbTag([string]$Version) {
    if (-not (Test-IbVersion $Version)) { throw ('Not an Ianitor version (YYYY-MM-DD#NN): ' + $Version) }
    return ('v' + ($Version -replace '#', '-'))
}

function Get-IbNextVersion([string]$Stored, [datetime]$Today = (Get-Date)) {
    # Redactor's rule (version_bump.py): the same day counts up, a new day starts at #01, and the result is never older
    # than the stored one (a stored date later than today keeps its date and counts up).
    $day = $Today.ToString('yyyy-MM-dd')
    if ([string]::IsNullOrWhiteSpace($Stored)) { return ($day + '#01') }
    if (-not (Test-IbVersion $Stored)) { throw ('Not an Ianitor version (YYYY-MM-DD#NN): ' + $Stored) }
    $sd, $sc = $Stored -split '#'
    if ([string]::CompareOrdinal($sd, $day) -gt 0) { $day = $sd }
    $n = 1
    if ($sd -eq $day) { $n = [int]$sc + 1 }
    return ('{0}#{1:D2}' -f $day, $n)
}

function Read-IbVersion([string]$RepoRoot) {
    $p = Join-Path $RepoRoot 'VERSION'
    if (-not (Test-Path -LiteralPath $p)) { return '' }
    $v = ([string](Get-Content -LiteralPath $p -TotalCount 1)).Trim()
    if (Test-IbVersion $v) { return $v }
    return ''
}

function Get-IbVersionLabel([string]$RepoRoot) {
    # 'Ianitor 2026-12-05#01' for a release build, otherwise 'development build'.
    $v = Read-IbVersion $RepoRoot
    if (-not $v) { return 'development build' }
    if (-not (Test-Path -LiteralPath (Join-Path $RepoRoot '.git'))) {
        $src = Join-Path $RepoRoot 'VERSION.source'
        if (-not (Test-Path -LiteralPath $src)) { return ('Ianitor ' + $v) }   # a release's source zip from before VERSION.source
        # "names: HEAD -> main, tag: v2026-12-05-01": only the release's own tag makes it the release
        $names = @([regex]::Match([IO.File]::ReadAllText($src), '(?m)^names:([^\r\n]*)').Groups[1].Value -split ',' | ForEach-Object { $_.Trim() })
        if ($names -ccontains ('tag: ' + (ConvertTo-IbTag $v))) { return ('Ianitor ' + $v) }
        return 'development build'
    }
    $git = Get-Command git -ErrorAction SilentlyContinue
    if (-not $git) { return 'development build' }
    $ErrorActionPreference = 'Continue'   # this function only: git's own stderr must not stop a build
    try {
        $tags = @(& $git.Source -C $RepoRoot tag --points-at HEAD 2>$null)
        if ($LASTEXITCODE -ne 0 -or $tags -notcontains (ConvertTo-IbTag $v)) { return 'development build' }
        $changed = @(& $git.Source -C $RepoRoot status --porcelain --untracked-files=no 2>$null)
        if ($LASTEXITCODE -ne 0 -or $changed.Count) { return 'development build' }
        return ('Ianitor ' + $v)
    } catch { return 'development build' }
}

$IbReleaseRefuses = @('DevAgent', 'DevOverride', 'ShowPlanned')   # 1840A, 2430: Options that never go into a release or give-away build

function Test-IbReleaseSwitches($S, [string]$Label) {
    # 1840A (6 Dec 2026): a release build ($Label is 'Ianitor <version>', Get-IbVersionLabel) refuses the developer-only
    # switches: the test agent answers anyone on the PC's serial port, so it must never be on a real rescue stick.
    # 2430: a stick that is given away (GiveAway on) refuses them too, whatever the label (an untagged or edited checkout
    # is labelled "development build"); DevOverride runs scripts from the stick's override folder, ShowPlanned shows
    # planned tiles. Returns the names of those that are on; empty for a development build that is not given away.
    $release = ($Label -and $Label -ne 'development build')
    if (-not $release -and -not (Test-IbGiveAway $S)) { return @() }
    return @($IbReleaseRefuses | Where-Object { $S.Options -and $S.Options.Contains($_) -and [bool]$S.Options[$_] })
}

function Format-IbBuildLine([string]$Label, [datetime]$When, [string]$PeVersion) {
    return ('{0}  {1}  build {2}  {1}  WinPE {3}' -f $Label, [char]0x00B7, $When.ToString('yyyy-MM-dd HH:mm'), $PeVersion)
}

# ---------------------------------------------------------------- the Windows source ---------------------------------

function Read-IbCatalog([string]$XmlPath) {
    # products.xml -> one entry per distinct ESD file: Name, Language, Arch, Size, Sha1, Url, Kind (consumer|business), Build
    $x = New-Object System.Xml.XmlDocument
    $x.Load($XmlPath)
    $seen = @{}; $out = @()
    foreach ($f in @($x.SelectNodes('//File'))) {
        $name = [string]$f.FileName
        if (-not $name -or $seen.ContainsKey($name)) { continue }
        $seen[$name] = $true
        $kind = $(if ($name -match 'CLIENTBUSINESS') { 'business' } elseif ($name -match 'CLIENTCONSUMER') { 'consumer' } else { 'other' })
        $build = ''; $m = [regex]::Match($name, '^(\d{5}\.\d+)'); if ($m.Success) { $build = $m.Groups[1].Value }
        $out += [ordered]@{ Name = $name; Language = ([string]$f.LanguageCode).ToLowerInvariant(); LanguageName = [string]$f.Language
                            Arch = [string]$f.Architecture; Size = [int64]$f.Size; Sha1 = ([string]$f.Sha1).ToLowerInvariant()
                            Url = [string]$f.FilePath; Kind = $kind; Build = $build }
        # the catalog also carries generic product keys (<Key>): never read, never shown
    }
    return $out
}

function Select-IbEsd($Catalog, [string]$Language) {
    # the consumer (Home/Pro) x64 ESD for one language; en-us when that language is missing
    $want = $Language.ToLowerInvariant()
    foreach ($lang in @($want, 'en-us')) {
        $hit = @($Catalog | Where-Object { $_.Arch -eq 'x64' -and $_.Kind -eq 'consumer' -and $_.Language -eq $lang })
        if ($hit.Count) { return $hit[0] }
    }
    return $null
}

function Get-IbLanguages($Catalog) {
    $h = [ordered]@{}
    foreach ($e in @($Catalog | Where-Object { $_.Arch -eq 'x64' -and $_.Kind -eq 'consumer' } | Sort-Object { $_.LanguageName })) {
        if (-not $h.Contains($e.Language)) { $h[$e.Language] = $e.LanguageName }
    }
    return $h
}

function Expand-IbCab([string]$Cab, [string]$OutDir) {
    # the MCT cab holds one LZ-compressed products.xml; expand.exe keeps the cab's own name for it, so rename after
    New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
    $exp = Join-Path $env:SystemRoot 'System32\expand.exe'
    # 1040A: one plain message with the real fix (the catalog is reused until cache\catalog is deleted); the detail goes to the log
    $fix = "Microsoft's list of Windows downloads could not be opened (" + [IO.Path]::GetFileName($Cab) + ' may be damaged). Delete the folder cache\catalog in the work folder and press Build again.'
    & $exp $Cab '-F:*' $OutDir | Out-Null
    if ($LASTEXITCODE -ne 0) { Write-IbOut ('expand.exe failed on ' + $Cab + ' (exit ' + $LASTEXITCODE + ')'); throw $fix }
    $got = @(Get-ChildItem -LiteralPath $OutDir -File | Sort-Object Length -Descending)
    if (-not $got.Count) { Write-IbOut ('nothing came out of ' + $Cab); throw $fix }
    $xml = Join-Path $OutDir 'products.xml'
    if ($got[0].FullName -ne $xml) { Move-Item -LiteralPath $got[0].FullName -Destination $xml -Force }
    $head = [IO.File]::ReadAllText($xml).TrimStart().Substring(0, 5)
    if ($head -ne '<MCT>') { Write-IbOut ('products.xml from ' + $Cab + ' is not the catalog (starts with "' + $head + '")'); throw $fix }
    return $xml
}

function Get-IbThisPcFacts([string]$WinDir = $env:SystemRoot) {
    # what this PC's own Windows is, read from its files (the registry's ProductName is wrong on the test PC: "Windows 10 IoT
    # Enterprise LTSC 2024" on Windows 11 25H2). Plain facts only; Test-IbThisPc judges them. Reads, never writes.
    $f = [ordered]@{ WinDir = $WinDir; Is64Process = [Environment]::Is64BitProcess; Machine = ''; InstallationType = ''; CurrentBuild = ''
        Ubr = ''; DisplayVersion = ''; EditionId = ''; FileBuild = 0; FileVersion = ''; NoMedia = @(); NoMui = @(); WifiPackages = 0; WifiBytes = [int64]0 }
    try {
        $cv = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
        $f.InstallationType = [string]$cv.InstallationType; $f.CurrentBuild = [string]$cv.CurrentBuild; $f.Ubr = [string]$cv.UBR
        $f.DisplayVersion = [string]$cv.DisplayVersion; $f.EditionId = [string]$cv.EditionID
    } catch { }
    $sys = Join-Path $WinDir 'System32'
    $k = Join-Path $sys 'ntoskrnl.exe'
    if ($f.Is64Process -and (Test-Path -LiteralPath $k)) {
        try {
            $vi = (Get-Item -LiteralPath $k).VersionInfo
            $f.FileBuild = [int]$vi.FileBuildPart
            $f.FileVersion = ('{0}.{1}.{2}.{3}' -f $vi.FileMajorPart, $vi.FileMinorPart, $vi.FileBuildPart, $vi.FilePrivatePart)
            # the machine type in the kernel's own PE header: 8664 = x64, AA64 = ARM64 (an x64 program on ARM sees AMD64 in
            # PROCESSOR_ARCHITECTURE, so the variable cannot tell)
            $fs = [IO.File]::OpenRead($k)
            try { $b = New-Object byte[] 4096; [void]$fs.Read($b, 0, 4096) } finally { $fs.Dispose() }
            $m = [BitConverter]::ToUInt16($b, [int][BitConverter]::ToUInt32($b, 0x3C) + 4)
            $f.Machine = $(switch ($m) { 0x8664 { 'x64' } 0xAA64 { 'arm64' } 0x14C { 'x86' } default { ('{0:X4}' -f $m) } })
        } catch { }
    }
    $f.NoMedia = @($IbMediaDlls | Where-Object { -not (Test-Path -LiteralPath (Join-Path $sys $_)) })
    $f.NoMui = @($IbWifiMui | Where-Object { -not (Test-Path -LiteralPath (Join-Path $sys ('drivers\en-US\' + $_))) })
    # 1850A: the size of Windows' own Wi-Fi drivers on the stick, shown before the build (read in place, about a second)
    if (Get-Command Get-IbWifiDriverSize -ErrorAction SilentlyContinue) {
        try { $w = Get-IbWifiDriverSize (Split-Path -Parent $WinDir); $f.WifiPackages = $w.Packages; $f.WifiBytes = [int64]$w.Bytes } catch { }
    }
    return $f
}

function Test-IbThisPc($Facts) {
    # 1845A: can this PC's Windows be the source? -> @{ Fits; Why (plain words, with what to do instead); Name; Stamp }
    # Stamp (cache key of the build): build + update number, so a Windows Update gets a fresh set of files.
    $winName = $(if ([int]('0' + $Facts.CurrentBuild) -ge 22000) { 'Windows 11' } elseif ($Facts.CurrentBuild) { 'Windows 10' } else { 'Windows' })
    $name = $winName + $(if ($Facts.DisplayVersion) { ' ' + $Facts.DisplayVersion } else { '' }) + $(if ($Facts.EditionId) { ' (' + $Facts.EditionId + ')' } else { '' }) +
        ', build ' + $Facts.CurrentBuild + $(if ($Facts.Ubr) { '.' + $Facts.Ubr } else { '' })
    $r = @{ Fits = $false; Why = ''; Name = $name; Stamp = ([string]$Facts.CurrentBuild + '.' + [string]$Facts.Ubr) }
    $instead = ' Use the download or your own ISO.'
    if (-not $Facts.Is64Process) { $r.Why = 'The builder runs as a 32-bit program here, so it cannot read this PC' + [char]39 + 's own system files. Start it with Start-Builder.cmd.'; return $r }
    if ($Facts.Machine -ne 'x64') { $r.Why = 'This PC runs ' + $winName + ' for ' + $(if ($Facts.Machine) { $Facts.Machine.ToUpperInvariant() } else { 'an unknown processor' }) + '. IanitorPE needs the files of Windows 11 for x64.' + $instead; return $r }
    if ($Facts.InstallationType -and $Facts.InstallationType -ne 'Client') { $r.Why = 'This PC runs Windows Server (' + $Facts.InstallationType + '). IanitorPE needs the files of Windows 11 for PCs.' + $instead; return $r }
    if ([int]$Facts.FileBuild -ne $IbPeBuild) {
        $r.Why = 'This PC runs ' + $winName + ', build ' + $Facts.CurrentBuild + ' (its system files are build ' + $Facts.FileBuild + '). IanitorPE needs the files of Windows 11 24H2 or 25H2 (build ' + $IbPeBuild + '), the same build as its Windows PE.' + $instead
        return $r
    }
    $r.Fits = $true
    return $r
}

function Find-IbSourceImage([string]$Path) {
    # an ISO, a folder (an unpacked ISO) or an install.esd / install.wim -> @{ Image; Iso; Note }
    if (-not (Test-Path -LiteralPath $Path)) { return @{ Image = $null; Note = 'not found' } }
    $ext = [IO.Path]::GetExtension($Path).ToLowerInvariant()
    if ($ext -eq '.esd' -or $ext -eq '.wim') { return @{ Image = $Path; Iso = $null; Note = '' } }
    if ($ext -eq '.iso') { return @{ Image = $null; Iso = $Path; Note = 'mounted when the build starts' } }
    foreach ($n in @('sources\install.esd', 'sources\install.wim')) {
        $p = Join-Path $Path $n
        if (Test-Path -LiteralPath $p) { return @{ Image = $p; Iso = $null; Note = '' } }
    }
    return @{ Image = $null; Note = 'no sources\install.esd or install.wim in it' }
}

# ---------------------------------------------------------------- downloads ------------------------------------------

function Get-IbHashName([string]$Hash) { if ($Hash.Length -eq 40) { return 'SHA1' } return 'SHA256' }

function Test-IbFileHash([string]$Path, [string]$Hash) {
    if (-not (Test-Path -LiteralPath $Path) -or -not $Hash) { return $false }
    $got = (Get-FileHash -LiteralPath $Path -Algorithm (Get-IbHashName $Hash)).Hash
    return ($got -eq $Hash.ToUpperInvariant())
}

function Test-IbCachedFileOk([string]$Path, [string]$Hash) {
    # 2433: a cached download is fine when the file is there and, if the manifest pins a hash, it matches
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    if (-not $Hash) { return $true }
    return (Test-IbFileHash $Path $Hash)
}

function Test-IbHostOk([Uri]$Uri, [string]$HostPattern) {
    # an https address whose host matches the pattern (e.g. Microsoft's own download hosts)
    return ($Uri -and $Uri.Scheme -eq 'https' -and $Uri.Host -match $HostPattern)
}

function Save-IbDownload([string]$Url, [string]$To, [string]$Hash, [int64]$Size, [string]$HostPattern) {
    # -HostPattern: the final address (after redirects) must be https on a host that matches it, else nothing is kept
    # streams Url to To.part while hashing, prints IANITOR-PCT, checks the hash, then renames. A file already there with
    # the right hash is kept (no second download). Throws on any mismatch; the .part file is removed then.
    # 286: a hash that is given must be a real SHA-1 (40 hex) or SHA-256 (64 hex); an empty one is said out loud.
    if ($Hash -and -not ($Hash -match '^([0-9a-fA-F]{40}|[0-9a-fA-F]{64})$')) { throw ('not a SHA-1 or SHA-256 hash for ' + [IO.Path]::GetFileName($To) + ': "' + $Hash + '"') }
    if ($Hash -and (Test-IbFileHash $To $Hash)) { Write-IbOut ('Already here, hash checked: ' + $To); Write-IbPct 100; return }
    Add-Type -AssemblyName System.Net.Http -ErrorAction SilentlyContinue
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $dir = Split-Path -Parent $To
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $part = $To + '.part'
    $client = New-Object System.Net.Http.HttpClient
    $client.Timeout = [TimeSpan]::FromHours(6)
    $client.DefaultRequestHeaders.UserAgent.ParseAdd('IanitorBuilder/1.0')
    $algo = $null; if ($Hash) { $algo = [Security.Cryptography.HashAlgorithm]::Create((Get-IbHashName $Hash)) }
    $resp = $null; $in = $null; $out = $null
    try {
        $resp = $client.GetAsync($Url, [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()
        if (-not $resp.IsSuccessStatusCode) { throw ('The download failed (error ' + [int]$resp.StatusCode + ') for ' + $Url + '.') }
        if ($HostPattern) {
            $final = $resp.RequestMessage.RequestUri
            if (-not (Test-IbHostOk $final $HostPattern)) { Write-IbOut ('The download did not come from Microsoft over https (' + $final + '): not kept'); throw "The link did not lead to Microsoft's secure site, so nothing was kept." }
            Write-IbOut ('From ' + $final.Scheme + '://' + $final.Host + ' (checked)')
        }
        $total = $resp.Content.Headers.ContentLength
        if (-not $total) { $total = $Size }
        if ($Size -and $total -and $total -ne $Size) { Write-IbOut ('The server offers ' + $total + ' bytes, expected ' + $Size); throw 'The server sent a file of a different size than expected. Try again later.' }
        $in = $resp.Content.ReadAsStreamAsync().GetAwaiter().GetResult()
        $out = [IO.File]::Create($part)
        $buf = New-Object byte[] 1048576
        $done = [int64]0; $lastPct = -1
        while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) {
            $out.Write($buf, 0, $n)
            if ($algo) { [void]$algo.TransformBlock($buf, 0, $n, $null, 0) }
            $done += $n
            if ($total) {
                $pct = [int][Math]::Floor(100.0 * $done / $total)
                if ($pct -ne $lastPct) { Write-IbPct $pct; $lastPct = $pct }
            }
        }
        $out.Close(); $out = $null
        if ($algo) {
            [void]$algo.TransformFinalBlock($buf, 0, 0)
            $got = -join ($algo.Hash | ForEach-Object { $_.ToString('x2') })
            if ($got -ne $Hash.ToLowerInvariant()) {
                Write-IbOut ('Hash mismatch for ' + [IO.Path]::GetFileName($To) + ': got ' + $got + ', expected ' + $Hash.ToLowerInvariant())
                throw ('The file ' + [IO.Path]::GetFileName($To) + ' arrived damaged or changed, so the builder deleted it. Try again. If it happens twice, try another network: a filter possibly changes the download.')
            }
        }
        if (Test-Path -LiteralPath $To) { Remove-Item -LiteralPath $To -Force }
        Move-Item -LiteralPath $part -Destination $To
        if ($algo) { Write-IbOut ('Saved and hash checked: ' + $To + ' (' + (Format-IbSize $done) + ')') }
        else { Write-IbOut ('Saved, NOT hash checked (no hash given): ' + $To + ' (' + (Format-IbSize $done) + ')') }
    } catch {
        if ($out) { $out.Close() }
        if (Test-Path -LiteralPath $part) { Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue }
        throw
    } finally {
        if ($in) { $in.Dispose() }; if ($resp) { $resp.Dispose() }; $client.Dispose(); if ($algo) { $algo.Dispose() }
    }
}

# ---------------------------------------------------------------- the tools manifest ---------------------------------

function Read-IbManifest([string]$Path) {
    # tools-manifest.json -> list of tools: Id, Name, Licence, Closed, Default, Url, Sha256, Size, Page, Note
    $j = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
    return @(foreach ($t in $j.tools) { ConvertTo-IbOrdered $t })
}

function Get-IbRodaSettings {
    # RodaPE's settings on a live system, the same for the stick and the LiberNT CD
    return [ordered]@{ IsFirstRun = $false; EnableDynamicDesktop = $false
        DesktopLabelPosition = 1   # an INTEGER (a string broke the whole file, VM 28 Nov)
        EnableMenuExtraVolume = $false; EnableMenuExtraActionCenter = $false; EnableMenuExtraSearch = $false
        TimeFormat = 'ddd d MMM yyyy  HH:mm' }
}

function Save-IbText([string]$Path, [string]$Text) {
    # UTF-8 without BOM into the image; with -Plan into <work>\plan\ (to compare with a real build)
    $enc = New-Object System.Text.UTF8Encoding($false)
    if (-not $Plan) { [IO.File]::WriteAllText($Path, $Text, $enc); return }
    $pd = Join-Path $work 'plan'; New-Item -ItemType Directory -Force -Path $pd | Out-Null
    [IO.File]::WriteAllText((Join-Path $pd (Split-Path $Path -Leaf)), $Text, $enc)
}
function Get-IbRodaLauncher([string]$PsExe) {
    # ianitor-run.vbs: wscript.exe runs a PowerShell script through it with no console window (290)
    $vbs = @('Rem ianitor-run.vbs - written by Get-IbRodaLauncher (290): starts a PowerShell script with no console window.',
             'Rem Usage: wscript.exe ianitor-run.vbs <script.ps1> [arguments]',
             'Option Explicit',
             'Dim sh, a, i',
             'If WScript.Arguments.Count < 1 Then WScript.Quit 1',
             'a = ""',
             'For i = 1 To WScript.Arguments.Count - 1',
             '    a = a & " " & Chr(34) & WScript.Arguments(i) & Chr(34)',
             'Next',
             'Set sh = CreateObject("WScript.Shell")',
             ('sh.Run "' + $psExe + ' -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File " & Chr(34) & WScript.Arguments(0) & Chr(34) & a, 0, False'))
    return (($vbs -join "`r`n") + "`r`n")
}

function Get-IbOwnArgs([string]$Script, [string]$PsExe, [bool]$Quiet) {
    # -> @(exe, arguments) for an own script on the live system, windowless when the launcher is there
    if ($Quiet) { return , @('X:\Windows\System32\wscript.exe', ('//B //NoLogo "X:\Windows\Web\Ianitor\ianitor-run.vbs" "' + $Script + '"')) }
    return , @($PsExe, ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $Script + '"'))
}

function Write-IbRodaMenus {
    # Roda's Programs, About and system menus and their shortcuts, the same for the stick and the LiberNT CD. Paths on X:\
    # are the live system's; -Web, -RodaDir and -Prof are where they are written now. -Shell is WScript.Shell, or $null
    # to make no shortcuts (-Plan, and the LiberNT CD). -AlsoAt: more places for "IanitorPE menu.lnk" beside the one in -Web.
    # -> the menu groups, the own tools' names in them, and the shortcuts as lines
    param([string]$Web, [string]$RodaDir, [string]$Prof, [string]$PsExe, $Manifest, $Placed, $NewTool,
          [bool]$Quiet, [bool]$Wifi, [bool]$FindFiles, $Shell, [string[]]$AlsoAt = @())
    $bs = [string][char]92
    function Own([string]$Label, [string]$File) { $x = Get-IbOwnArgs ('X:\Windows\Web\Ianitor\' + $File) $PsExe $Quiet; return , @($Label, $x[0], $x[1]) }
    function Prog([string]$Id, [string]$Label, [string]$ExeArgs) {
        if (-not $Placed[$Id]) { return $null }
        $t = @($Manifest | Where-Object { $_.id -eq $Id })[0]
        return , @($Label, ('X:\Program Files\' + $t.pe.folder + $bs + $t.pe.exe), $ExeArgs)
    }
    $menuLnk = 'X:\Windows\Web\Ianitor\IanitorPE menu.lnk'
    $apps = [ordered]@{
        # Tile regroup (3-4 Dec 2026, 1167-1209): the panel's three tabs and their groups, each tool once (1205A).
        # 225A: Disk Generalmajor and Sensors are two tools (the file names stay); 201A: the Hardware tool takes over from
        # Sensors; without it in the build, the Sensors window keeps its entry. 1207J: Disks -> Disk Generalmajor.
        'Disks: Check or change the disk' = @((Own 'Disk Generalmajor' 'ianitor-disks-hardware.ps1'),
                               # 2483A: Disk space after Disk Generalmajor, as on the panel; WinDirStat beside it (its button there)
                               $(if ($NewTool.diskspace) { (Own 'Disk space' 'ianitor-diskspace.ps1') }),
                               (Prog 'windirstat' 'WinDirStat' ''),
                               (Prog 'crystaldiskinfo' 'CrystalDiskInfo' ''),
                               # 1210A/1211A: no Fake drive check entry; Disk Generalmajor opens it from a USB/SD disk
                               # 6 Dec 2026: Partition Expert is gone; Disk Generalmajor does its jobs
                               # 1398A: "TestDisk-I" in plain text (the menu cannot draw the raised "i")
                               $(if ($NewTool.testdisk) { (Own 'TestDisk-I' 'ianitor-testdisk.ps1') } else { (Prog 'testdisk' 'TestDisk' '') }),
                               (Own 'Viper (disk wiper)' 'ianitor-footgun.ps1'))   # 1209: "(disk wiper)" where the name stands alone
        'Disks: Get the files off it' = @((Prog 'dossier' 'Dossier' ''),
                               # 821A: Find files (RodaFind) after Dossier, as on the panel, when the RodaPE publish has it
                               # (with our icon: the RodaFind.exe in the pinned RodaPE has none)
                               $(if ($FindFiles) { , @('Find files', 'X:\Program Files\Roda\RodaFind.exe', '', 'ianitor-findfiles.ico') }),
                               $(if ($NewTool.effigi) { (Own 'Effigi (copy to a new disk)' 'ianitor-effigi.ps1') }),   # 860; Effigi's name on its tile and menu (4 Dec, A)
                               $(if ($NewTool.unformat) { (Own 'Salvage (recover formatted disk)' 'ianitor-unformat.ps1') }),
                               # 1430B: our build has no QPhotoRec; "PhotoRec-I" (our window) or the bare console PhotoRec
                               $(if ($NewTool.photorec) { (Own 'PhotoRec-I' 'ianitor-photorec.ps1') } elseif ($Placed['testdisk']) { , @('PhotoRec', 'X:\Program Files\TestDisk\photorec_win.exe', '') }))
        'Windows: Make it start and clean it' = @((Own 'Boot repair' 'ianitor-bootfix.ps1'), (Own 'Windows repair' 'ianitor-winrepair.ps1'),
                               $(if ($NewTool.startupdoctor) { (Own 'Startup doctor' 'ianitor-startupdoctor.ps1') }),
                               $(if ($NewTool.vigil) { (Own 'Vigil' 'ianitor-vigil.ps1') }),
                               $(if ($NewTool.virusscan) { (Own 'Virus scan' 'ianitor-virusscan.ps1') }),
                               $(if ($NewTool.peroxide) { (Own 'PEroxide dejunker' 'ianitor-peroxide.ps1') }),
                               (Own 'Account unlock' 'ianitor-accountunlock.ps1'), @('Registry Editor', 'X:\Windows\regedit.exe'),
                               (Own 'Minidump reader' 'ianitor-minidump.ps1'), (Own 'Logs' 'ianitor-logs.ps1'))
        # 1184J: Rescue record -> Licence mover -> Licence transfer (6 Dec 2026 23:39, to match App Transfer);
        # the IanitorPE menu entry opens the panel (Install Windows is there)
        'Windows: Put it on again' = @((Own 'Licence transfer' 'ianitor-keyfinder.ps1'),
                               $(if ($NewTool.apptransfer) { (Own 'App Transfer' 'ianitor-apptransfer.ps1') }),
                               @('IanitorPE menu', $menuLnk))
        'Hardware' = @($(if ($NewTool.hardware) { (Own 'Hardware' 'ianitor-hardware.ps1') } else { (Own 'Sensors' 'ianitor-sensors.ps1') }),
                               $(if ($NewTool.bios) { (Own 'BIOS settings' 'ianitor-bios.ps1') }))   # the LiberNT stick only
        # Programs menu only (1176B, 1188): Wi-Fi (and the network programs when they land), the consoles (42A), and
        # Dossier's OWN notepad (29 Nov: `dossier edit <file>`; a file that does not exist opens empty)
        'More: Internet' = @()
        'More: Files' = @(, (Prog 'dossier' 'Notepad (Dossier)' 'edit X:\untitled.txt'))
        # + PowerShell 7 from the stick when it is in the build (2393A, 7 Dec 2026)
        'More: Consoles' = @(@('Command Prompt', 'X:\Windows\System32\cmd.exe'), @('PowerShell', $PsExe),
                             $(if ($NewTool.pwsh7) { (Own 'PowerShell 7' 'ianitor-pwsh7.ps1') }))
        'About'            = @((Own 'What is this?' 'ianitor-aboutpe.ps1'), (Own 'Documentation' 'ianitor-docs.ps1'), (Own 'Changelog' 'ianitor-changelog.ps1'), (Own 'Contact' 'ianitor-contact.ps1'))
    }
    if ($Wifi) { $apps['More: Internet'] = @(, (Own 'Wi-Fi' 'ianitor-wifi.ps1')) }
    foreach ($c in @($apps.Keys)) { $apps[$c] = @($apps[$c] | Where-Object { $_ }) }
    foreach ($c in @($apps.Keys)) { if (@($apps[$c]).Count -eq 0) { $apps.Remove($c) } }
    # 302: the own tools in this build, by their menu names (for whats-on-this-stick.txt)
    # (PowerShell 7's launcher is ours, but the program is Microsoft's: it is listed under the other makers' programs)
    $inMenu = @(foreach ($c in @($apps.Keys)) { foreach ($a in $apps[$c]) { if (([string]$a[1] -match 'wscript\.exe$' -or [string]$a[2] -match 'Web\\Ianitor\\') -and $a[0] -ne 'PowerShell 7') { $a[0] } } })
    # (-Plan builds the same lists and files, writes the text files to <work>\plan\ and makes no shortcuts)
    # The shortcuts are made here, or with no -Shell only listed (-> Links, one per line: path|target|arguments|folder|icon|
    # window style|description) for a system that makes them itself: LiberNT's shell cannot read a shortcut made on a PC
    # that has no X: (an "Open With" box for "X:\,"), and starts the same shortcut made on LiberNT.
    $links = New-Object System.Collections.Generic.List[string]
    function Add-Link([string]$Rel, [string]$Target, [string]$Arguments, [string]$Dir, [string]$Icon, [int]$Style, [string]$Description, [string[]]$Also = @()) {
        $links.Add(('X:\Windows\Web\Ianitor\' + $Rel + '|' + $Target + '|' + $Arguments + '|' + $Dir + '|' + $Icon + '|' + $Style + '|' + $Description))
        if (-not $Shell) { return }
        foreach ($to in @(@((Join-Path $Web $Rel)) + $Also)) {
            New-Item -ItemType Directory -Force -Path (Split-Path $to) | Out-Null
            $lnk = $Shell.CreateShortcut($to); $lnk.TargetPath = $Target; $lnk.Arguments = $Arguments; $lnk.WorkingDirectory = $Dir
            $lnk.IconLocation = $Icon; $lnk.WindowStyle = $Style; $lnk.Description = $Description; $lnk.Save()
        }
    }
    foreach ($c in @($apps.Keys)) {
        $list = @()
        foreach ($a in $apps[$c]) {
            if ($a.Count -ge 3 -and ($a[2] -or $a[3])) {
                # Roda does not pass <Target> as arguments (VM 30 Nov): entries with arguments, or an icon file, get a real .lnk
                $base = ($a[0] -replace '[\\/:*?"<>|]', '').Trim()
                $icon = $(if ($a[3]) { 'X:\Windows\Web\Ianitor\' + $a[3] } else { $a[1] }) + ',0'; $style = 1
                if ($a[2] -match 'Web\\Ianitor\\([^\\"]+)\.ps1') {
                    # the tool's own icon when the build put one beside it (ianitor-footgun.ico), else the doorway
                    $ownIco = $Matches[1] + '.ico'
                    $icon = $(if (Test-Path -LiteralPath (Join-Path $Web $ownIco)) { 'X:\Windows\Web\Ianitor\' + $ownIco + ',0' } else { 'X:\Windows\Web\Ianitor\ianitor.ico,0' })
                    $style = 7
                }
                Add-Link ('Programs\' + $base + '.lnk') $a[1] $a[2] (Split-Path $a[1]) $icon $style ''
                $list += , @($a[0], ('X:\Windows\Web\Ianitor\Programs\' + $base + '.lnk'))
            } else { $list += , $a }
        }
        $apps[$c] = $list
    }
    # About is RodaPE's own top-level menu (about-menu.txt), so it leaves the Programs menu
    $aboutTxt = @('# RodaPE About menu (written by Write-IbRodaMenus): Label|Target|Arguments')
    foreach ($a in $apps['About']) { $aboutTxt += ($a[0] + '|' + $a[1]) }
    Save-IbText (Join-Path $RodaDir 'about-menu.txt') (($aboutTxt -join "`r`n") + "`r`n")
    $apps.Remove('About')
    # the left-most top-bar button (1 Dec 2026, 173B: the doorway + "Ianitor") opens the system menu; RodaPE
    # puts the lines of system-menu.txt (same format) at its top
    Save-IbText (Join-Path $RodaDir 'system-menu.txt') ((@('# RodaPE system menu, top entries (written by Write-IbRodaMenus): Label|Target|Arguments', ('IanitorPE menu|' + $menuLnk)) -join "`r`n") + "`r`n")
    $esc = { param($s) [Security.SecurityElement]::Escape($s) }
    $x = @('<CategoryList>')   # NO xml declaration: Roda takes ChildNodes[0] as the root (VM 28 Nov)
    foreach ($c in $apps.Keys) {
        $x += ('  <Category Name="' + (& $esc $c) + '" ShowInMenu="True" Type="0">')
        foreach ($a in $apps[$c]) { $x += ('    <Application AskAlwaysAdmin="False" AlwaysAdmin="False" AllowRunAsAdmin="False"><Name>' + (& $esc $a[0]) + '</Name><Path>' + (& $esc $a[1]) + '</Path><Target></Target></Application>') }
        $x += '  </Category>'
    }
    $x += '  <Category Name="Uncategorized" ShowInMenu="False" Type="2"></Category>'
    $x += '  <Category Name="Quick Launch" ShowInMenu="False" Type="3">', '  </Category>', '</CategoryList>'
    Save-IbText (Join-Path $Prof 'AppData\Roaming\Roda\AppConfig.xml') (($x -join "`r`n") + "`r`n")
    $mx = Get-IbOwnArgs 'X:\Windows\System32\ianitor-menu.ps1' $PsExe $Quiet
    Add-Link 'IanitorPE menu.lnk' $mx[0] $mx[1] 'X:\Windows\System32' 'X:\Windows\Web\Ianitor\ianitor.ico,0' 7 'Show the IanitorPE menu' $AlsoAt
    return @{ Menus = @($apps.Keys); Own = $inMenu; Links = @($links) }
}

function Get-IbPeFrom($Tool, [string]$Dir) {
    # 2480A (9 Dec 2026): the folder of a tool that goes into the PE: pe.from names a subfolder of the download (WinDirStat's
    # 7z holds x64, x86 and arm64; only x64 goes in). A local folder without that subfolder is used as it is.
    if ($Tool -and $Tool.pe -and $Tool.pe.from) {
        $sub = Join-Path $Dir ([string]$Tool.pe.from)
        if (Test-Path -LiteralPath $sub) { return $sub }
    }
    return $Dir
}

function Test-IbGiveAway($Settings) {
    # 1358B: "Include the GPL source (for a stick you give away)"; an older settings file without it = off
    return [bool]($Settings -and $Settings.Options -and $Settings.Options.GiveAway)
}

function Test-IbToolWanted($Tool, $Settings, $Manifest = $null) {
    # 1358B: a GPL source entry follows the one give-away switch, never a tick of its own
    # 2452: and only when its tool is wanted too (-Manifest finds the tool); without a manifest the switch alone decides
    if ($Tool.sourceOf) {
        if (-not (Test-IbGiveAway $Settings)) { return $false }
        if ($null -eq $Manifest) { return $true }
        $base = @($Manifest | Where-Object { $_.id -eq $Tool.sourceOf })[0]
        if (-not $base) { return $true }
        if ($Settings.ToolPaths -and $Settings.ToolPaths.Contains($base.id) -and $Settings.ToolPaths[$base.id]) { return $true }   # a local build is in the stick
        return [bool]($base.required -or (Test-IbToolWanted $base $Settings $Manifest))
    }
    if ($Settings.Tools -and $Settings.Tools.Contains($Tool.Id)) { return [bool]$Settings.Tools[$Tool.Id] }
    return [bool]$Tool.Default
}

function Get-IbPinProblems([string]$Dir, $Pins) {
    # a manifest "pin" (file name -> SHA-256) against a folder: one line per file that is missing or changed; none = all fine
    $bad = @()
    foreach ($n in @($Pins.Keys)) {
        $p = Join-Path $Dir $n
        if (-not (Test-Path -LiteralPath $p)) { $bad += ($n + ' missing'); continue }
        $h = (Get-FileHash -Algorithm SHA256 -LiteralPath $p).Hash.ToLowerInvariant()
        if ($h -ne ([string]$Pins[$n]).ToLowerInvariant()) { $bad += ($n + ' has another SHA-256 (' + $h.Substring(0, 12) + '...)') }
    }
    return $bad
}

function Get-IbGplGaps($Manifest, $In) {
    # 1317A (4 Dec 2026): every GPL or LGPL tool that ships needs its source with it: a manifest entry whose sourceOf is
    # its id, or gplSource (how else it is covered, e.g. our own program). $In = the ids in this build ($null = the
    # whole manifest); a source entry then counts only when it is in the build too. One @{ Id; Name; Known } per tool
    # without its source; Known = the tool's gplGap text (a gap already on the list, not yet fixed).
    $out = @()
    foreach ($t in @($Manifest | Where-Object { -not $_.helper -and -not $_.sourceOf -and [string]$_.licence -match '\b[AL]?GPL\b' })) {
        if ($null -ne $In -and @($In) -notcontains $t.id) { continue }
        if ($t.gplSource) { continue }
        $src = @($Manifest | Where-Object { $_.sourceOf -eq $t.id })
        if ($null -ne $In) { $src = @($src | Where-Object { @($In) -contains $_.id }) }
        if ($src.Count) { continue }
        $out += @{ Id = [string]$t.id; Name = [string]$t.name; Known = [string]$t.gplGap }
    }
    return $out
}

function Get-IbToolPlan($Manifest, $Settings) {
    # 302: per tool (helpers left out), in the tools file's order: @{ Id; Name; In; Why } - what a build with these
    # settings takes and what it leaves out, and why, in plain words. The engine's Get-IbToolDir follows the same rules.
    $out = @()
    foreach ($t in @($Manifest | Where-Object { -not $_.helper })) {
        # 1358B: the GPL source stays with the builder unless the stick is for giving away (before ToolPaths: a local
        # source folder does not put it on the stick either)
        if ($t.sourceOf -and -not (Test-IbGiveAway $Settings)) { $out += @{ Id = $t.id; Name = $t.name; In = $false; Why = 'source kept here' }; continue }
        $local =($Settings.Contains('ToolPaths') -and $Settings.ToolPaths -and $Settings.ToolPaths.Contains($t.id) -and $Settings.ToolPaths[$t.id])
        if ($local) { $out += @{ Id = $t.id; Name = $t.name; In = $true; Why = 'your local build' }; continue }
        if (-not $t.required -and -not (Test-IbToolWanted $t $Settings $Manifest)) { $out += @{ Id = $t.id; Name = $t.name; In = $false; Why = 'not ticked' }; continue }
        if (-not ($t.url -and $t.sha256)) { $out += @{ Id = $t.id; Name = $t.name; In = $false; Why = 'no download yet' }; continue }
        $out += @{ Id = $t.id; Name = $t.name; In = $true; Why = 'from its maker' }
    }
    return $out
}

function Get-IbBuildDownload($Manifest, $Settings, $Esd) {
    # what pressing Build will download, before it is pressed (6 Dec 2026: a user
    # must see the size of the downloads): every tool FetchTools takes (the same rules: a GPL source
    # only with the give-away switch, 1358B), the 7zr helper when a 7-Zip installer is opened, and Windows when it is
    # downloaded. A file already in the work folder at its pinned size is not counted.
    # -> @{ Bytes; Have; Tools; Windows; Unknown = names without a known size }
    $r = @{ Bytes = [int64]0; Have = [int64]0; Tools = [int64]0; Windows = [int64]0; WindowsGuess = $false; Unknown = @() }
    $isLocal = { param($id) $Settings.Contains('ToolPaths') -and $Settings.ToolPaths -and $Settings.ToolPaths.Contains($id) -and $Settings.ToolPaths[$id] }
    $need7zr = @($Manifest | Where-Object { $_.unpack -eq '7z' -and -not (& $isLocal $_.id) -and ($_.required -or (Test-IbToolWanted $_ $Settings $Manifest)) }).Count -gt 0
    foreach ($t in @($Manifest)) {
        $want = $(if ($t.helper) { $need7zr } else { $t.required -or (Test-IbToolWanted $t $Settings $Manifest) })
        if (-not $want -or (& $isLocal $t.id) -or -not ($t.url -and $t.sha256)) { continue }
        $size = [int64]$t.size
        if ($size -le 0) { $r.Unknown += [string]$t.name; continue }
        $f = Join-Path $Settings.WorkDir ('cache\tools\' + $t.id + '\' + [IO.Path]::GetFileName(([Uri]$t.url).AbsolutePath))
        $fi = Get-Item -LiteralPath $f -ErrorAction SilentlyContinue
        if ($fi -and $fi.Length -eq $size) { $r.Have += $size; continue }
        $r.Tools += $size
    }
    if ($Settings.Source.Kind -eq 'download') {
        if ($Esd -and [int64]$Esd.Size -gt 0) {
            $fi = Get-Item -LiteralPath (Join-Path $Settings.WorkDir ('cache\windows\' + $Esd.Name)) -ErrorAction SilentlyContinue
            if ($fi -and $fi.Length -eq [int64]$Esd.Size) { $r.Have += [int64]$Esd.Size } else { $r.Windows = [int64]$Esd.Size }
        } else { $r.Windows = $IbEsdGuess; $r.WindowsGuess = $true }
    }
    $r.Bytes = $r.Tools + $r.Windows
    return $r
}

function Get-IbToolOrigin($Tool) {
    # where a tool's download really comes from, in plain words: a file on Ianitor's own tools release never says "from
    # its maker" (6 Dec 2026). Some there are plain copies (CrystalDiskInfo), some our own assemblies (PEroxide's engine,
    # Effigi's ntfs tools); only ianitorBuild claims "our own build".
    if ([string]$Tool.url -like 'https://github.com/Erlbon/Ianitor/releases/*') {
        if ($Tool.ianitorBuild) { return 'Ianitor''s tools release (our own build)' }
        return 'Ianitor''s tools release'
    }
    return 'its maker'
}

function Format-IbToolPlan($Plan) {
    # -> one plain line: "The build will contain: A, B. Left out: C (no download available yet), D (not ticked: tick it above to add it)."
    # (1036A: it is true for an ISO-only build too, and the first reason says what to do)
    $in = @($Plan | Where-Object { $_.In } | ForEach-Object { $_.Name })
    $kept = @($Plan | Where-Object { -not $_.In -and $_.Why -eq 'source kept here' }).Count
    $out = @($Plan | Where-Object { -not $_.In -and $_.Why -ne 'source kept here' } | ForEach-Object {
        $why = [string]$_.Why
        if ($why -eq 'not ticked') { $why = 'not ticked: tick it above to add it' } elseif ($why -eq 'no download yet') { $why = 'no download available yet' }
        $_.Name + ' (' + $why + ')' })
    $t = $(if ($in.Count) { 'The build will contain: ' + ($in -join ', ') + '.' } else { 'The build will contain only the tools made by Ianitor.' })
    if ($out.Count) { $t += ' Left out: ' + ($out -join ', ') + '.' }
    # 1358B: one sentence for all the GPL source, not one "left out" per source
    if ($kept) { $t += ' The GPL source is not downloaded and not on the stick (for a stick you give away, tick "Include the GPL source").' }
    return $t
}

# ---------------------------------------------------------------- command mode ---------------------------------------

function Invoke-IbFetchEsd($S) {
    $src = $S.Source
    if ($src.Kind -ne 'download') { Write-IbOut 'Own Windows source chosen: nothing to download.'; Write-IbResult ok 'Nothing to download.'; return }
    $cache = Join-Path $S.WorkDir 'cache\windows'
    Write-IbStage 1 2 $true "Reading Microsoft's list of Windows downloads"
    $xml = Get-IbCatalogXml $S
    $cat = Read-IbCatalog $xml
    $e = Select-IbEsd $cat $src.Language
    if (-not $e) { Write-IbResult fail 'Microsoft has no Windows 11 download for this language. Choose another language, or use your own Windows file.'; exit 1 }
    # 286: never a download without its SHA-1 (an empty one would have been saved as "hash checked")
    if (-not ([string]$e.Sha1 -match '^[0-9a-f]{40}$')) { Write-IbResult fail ("Microsoft's download list has no check code for " + $e.Name + ', so the file was not downloaded. Try again later, or use your own Windows file.'); exit 1 }
    Write-IbOut ('Chosen: ' + $e.Name + ' (' + (Format-IbSize $e.Size) + ', SHA-1 ' + $e.Sha1 + ')')
    Write-IbStage 2 2 $true ('Downloading Windows ' + $e.Build + ' (' + $e.LanguageName + ', ' + (Format-IbSize $e.Size) + ') from Microsoft')
    # the ESD links in the catalog are plain http (dl.delivery.mp.microsoft.com): the SHA-1 from the https catalog guards them
    Save-IbDownload $e.Url (Join-Path $cache $e.Name) $e.Sha1 $e.Size
    Write-IbOut ('IANITOR-OUTPUT ' + (Join-Path $cache $e.Name))
    Write-IbResult ok ('Windows ' + $e.Build + ' downloaded and checked.')
}

function Get-IbCatalogXml($S) {
    # the catalog is fetched once per build folder and reused; delete cache\catalog to fetch it again
    $dir = Join-Path $S.WorkDir 'cache\catalog'
    $xml = Join-Path $dir 'x\products.xml'
    $cab = Join-Path $dir 'products.cab'
    if (Test-Path -LiteralPath $xml) { Write-IbOut ('Catalog already here: ' + $xml); return $xml }
    # 286: the catalog has no published hash, and the cab carries no Authenticode signature (checked 2 Dec 2026: NotSigned),
    # so it is trusted only when it came over HTTPS from a microsoft.com host, after every redirect
    Save-IbDownload $IbCatalogUrl $cab '' 0 $IbMicrosoftHost
    return (Expand-IbCab $cab (Join-Path $dir 'x'))
}

function Invoke-IbFetchTools($S) {
    $man = Read-IbManifest (Join-Path $S.RepoRoot 'tools-manifest.json')
    $isLocal = { param($id) $S.Contains('ToolPaths') -and $S.ToolPaths -and $S.ToolPaths.Contains($id) -and $S.ToolPaths[$id] }
    # 7zr (a helper) only when a 7-Zip installer will actually be downloaded and opened
    $need7zr = @($man | Where-Object { $_.unpack -eq '7z' -and -not (& $isLocal $_.id) -and ($_.required -or (Test-IbToolWanted $_ $S $man)) }).Count -gt 0
    $want = @($man | Where-Object { ($(if ($_.helper) { $need7zr } else { $_.required -or (Test-IbToolWanted $_ $S $man) })) })
    $i = 0; $skipped = @(); $failed = @(); $noDl = @()
    foreach ($t in $want) {
        $i++
        Write-IbStage $i $want.Count $true $(if (& $isLocal $t.Id) { 'Using your local build of ' + $t.Name } else { 'Downloading ' + $t.Name + ' from ' + (Get-IbToolOrigin $t) + $(if ([int64]$t.Size -gt 0) { ' (' + (Format-IbSize ([int64]$t.Size)) + ')' } else { '' }) })
        $local = $null; if ($S.Contains('ToolPaths') -and $S.ToolPaths -and $S.ToolPaths.Contains($t.Id)) { $local = [string]$S.ToolPaths[$t.Id] }
        if ($local) {
            if (Test-Path -LiteralPath $local) { Write-IbOut ($t.Name + ': using the local build in ' + $local); continue }
            Write-IbOut ($t.Name + ': the local build folder was not found: ' + $local); $failed += $t.Name; continue
        }
        if (-not $t.Url -or -not $t.Sha256) {
            if ($t.required) { Write-IbOut ($t.Name + ': no download yet and no local build chosen'); $noDl += $t.Name; continue }
            Write-IbOut ($t.Name + ': no download yet, left out'); $skipped += $t.Name; continue
        }
        $file = [IO.Path]::GetFileName(([Uri]$t.Url).AbsolutePath)
        try { Save-IbDownload $t.Url (Join-Path $S.WorkDir ('cache\tools\' + $t.Id + '\' + $file)) $t.Sha256 ([int64]$t.Size) }
        catch { Write-IbOut ($t.Name + ': ' + $_.Exception.Message); $failed += $t.Name }
    }
    # test PC first run (6 Dec 2026): a required tool with no download is not an internet problem; say what it is
    if ($noDl.Count) { Write-IbResult fail ('No download yet for: ' + ($noDl -join ', ') + '. The build needs it: choose your own build of it under Developer, Local builds.' + $(if ($failed.Count) { ' Could not download: ' + ($failed -join ', ') + '.' } else { '' })); exit 1 }
    if ($failed.Count) { Write-IbResult fail ('Could not download: ' + ($failed -join ', ') + '. Check the internet connection and press Build again. Open the log for the reason.'); exit 1 }
    if ($skipped.Count) { Write-IbResult warn ('Tools downloaded. These were left out because they have no download yet: ' + ($skipped -join ', ') + '.'); return }
    Write-IbResult ok 'All tools are downloaded and checked.'
}

function Get-IbFreshclam($S, $Tool) {
    # -> the path of freshclam.exe. Before the first build ClamAV is not here yet: it is downloaded, hash checked and
    # unpacked, each time: a program that was unpacked earlier can have been changed since, and it runs as administrator.
    # Throws, in plain words, when it cannot be had.
    if ($S.Contains('ToolPaths') -and $S.ToolPaths -and $S.ToolPaths.Contains('clamav') -and $S.ToolPaths['clamav']) {
        $fc = Join-Path ([string]$S.ToolPaths['clamav']) 'freshclam.exe'
        if (-not (Test-Path -LiteralPath $fc)) { throw ('Your local build of Virus scan has no freshclam.exe (' + $fc + '). Choose another folder under Developer, Local builds.') }
        return $fc
    }
    $dir = Join-Path $S.WorkDir 'cache\tools\clamav'
    $out = Join-Path $dir 'unpacked'
    $fc = Join-Path $out 'freshclam.exe'
    if (-not $Tool.url -or -not $Tool.sha256 -or $Tool.unpack -ne 'zip') { throw 'Virus scan has no download yet, so the signatures cannot be downloaded.' }
    $file = Join-Path $dir ([IO.Path]::GetFileName(([Uri]$Tool.url).AbsolutePath))
    Save-IbDownload $Tool.url $file $Tool.sha256 ([int64]$Tool.size)
    $tmp = Join-Path $dir 'unpacked.tmp'
    foreach ($d in @($tmp, $out)) { if (Test-Path -LiteralPath $d) { Remove-Item -LiteralPath $d -Recurse -Force } }
    Expand-Archive -LiteralPath $file -DestinationPath $tmp -Force
    Rename-Item -LiteralPath $tmp -NewName 'unpacked'
    if (-not (Test-Path -LiteralPath $fc)) { throw ('The download of Virus scan has no freshclam.exe (' + $file + ').') }
    return $fc
}

function Invoke-IbFetchSignatures($S) {
    # 316: the stick's own freshclam (the ClamAV this build ships) fetches the virus signatures on this PC into
    # <work>\cache\clamav-db; the next build puts them on the stick. Nothing of ClamAV's database is shipped by us (76C).
    $man = Read-IbManifest (Join-Path $S.RepoRoot 'tools-manifest.json')
    $t = @($man | Where-Object { $_.id -eq 'clamav' })[0]
    if (-not $t) { Write-IbResult fail 'Virus scan is not part of this Ianitor.'; exit 1 }
    Write-IbStage 1 2 $true ('Getting ' + $t.name + ', which downloads the signatures')
    $fc = Get-IbFreshclam $S $t   # a failure is reported by the command mode below
    $conf = Join-Path $S.RepoRoot 'clamav\conf\freshclam.conf'
    if (-not (Test-Path -LiteralPath $conf)) { Write-IbResult fail ('The ClamAV settings file is missing: ' + $conf + '. Unzip the builder again.'); exit 1 }
    $db = Join-Path $S.WorkDir 'cache\clamav-db'
    New-Item -ItemType Directory -Force -Path $db | Out-Null
    Write-IbStage 2 2 $true 'Downloading the virus database (about 250 MB the first time)'
    # PS 5.1: freshclam writes warnings to stderr; under 'Stop' a 2>&1 would throw on the first one
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    & $fc ('--config-file=' + $conf) ('--datadir=' + $db) 2>&1 | ForEach-Object { Write-IbOut ([string]$_) }
    $code = $LASTEXITCODE; $ErrorActionPreference = $eap
    $st = Get-IbSignatureState $S.WorkDir
    if ($code -ne 0 -or -not $st.Count) { Write-IbResult fail ('The virus database could not be downloaded (code ' + $code + '). Check that this PC is online, then try again. If it fails again, wait a few hours: the ClamAV servers limit how often one PC can download.'); exit 1 }
    Write-IbOut ('IANITOR-OUTPUT ' + $db)
    Write-IbResult ok ('Virus database ready (' + (Format-IbSize $st.Bytes) + '). The next build puts it on the stick.')
}

function Invoke-IbFetchPinget($S) {
    $dir = Get-IbPingetDir $S.WorkDir
    Write-IbStage 1 1 $true ('Downloading the helper that installs the Windows ADK (pinget ' + $IbPinget.Version + ', from Devolutions, MIT licence)')
    $zip = Join-Path $dir 'pinget-windows-x64.zip'
    Save-IbDownload $IbPinget.Url $zip $IbPinget.Sha256 $IbPinget.Size
    # unpacked afresh from the checked zip: what lay here can have been changed, and it runs as administrator
    Get-ChildItem -LiteralPath $dir -Force | Where-Object { $_.FullName -ne $zip } | Remove-Item -Recurse -Force
    Expand-Archive -LiteralPath $zip -DestinationPath $dir -Force
    $exe = Join-Path $dir 'pinget.exe'
    $sig = Get-AuthenticodeSignature -LiteralPath $exe
    if ($sig.Status -ne 'Valid') {
        # 2440: the exe must not stay behind: Find-IbPackageManager takes it by Test-Path alone
        try { Remove-Item -LiteralPath $exe -Force -ErrorAction Stop } catch { }
        Write-IbResult fail ('The helper pinget.exe has no valid digital signature (' + $sig.Status + '), so it was not used.'); exit 1 }
    Write-IbOut ('Signed by: ' + $sig.SignerCertificate.Subject)
    Write-IbResult ok ('pinget is ready: ' + $exe)
}

if ($IbDo) {
    $ErrorActionPreference = 'Stop'
    try {
        $S = Read-IbSettings $IbSettingsPath $PSScriptRoot -MustExist
        $open = Protect-IbFolder (Join-Path $S.WorkDir 'cache'); if ($open) { Write-IbOut ('WARNING: ' + $open) }
        switch ($IbDo) {
            'FetchEsd'    { Invoke-IbFetchEsd $S }
            'FetchTools'  { Invoke-IbFetchTools $S }
            'FetchPinget' { Invoke-IbFetchPinget $S }
            'FetchSignatures' { Invoke-IbFetchSignatures $S }
            'Catalog'     { $x = Get-IbCatalogXml $S; Write-IbOut ('IANITOR-OUTPUT ' + $x); Write-IbResult ok "Microsoft's list is ready." }
            default       { throw ('unknown -Do ' + $IbDo) }
        }
        exit 0
    } catch {
        Write-IbOut ('ERROR: ' + $_.Exception.Message)
        Write-IbResult fail $_.Exception.Message
        exit 1
    }
}
