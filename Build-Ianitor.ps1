<#
  Build-Ianitor.ps1 - the Ianitor build engine: makes the Ianitor WinPE from the user's own ADK, a Windows image and
  the tools, all named in one settings file. Part of Ianitor. Licence: MIT.

  The ONE engine (decision 166A, 1 Dec 2026): the builder window (ianitor-builder.ps1) writes the settings and runs
  this; the Ianitor test builds run it too, with their own settings file (dogfood). Step for step it does what the
  test script Build-TestPe.ps1 did on 1 Dec 2026, with every place taken from the settings and no Python:
    copype -> mount -> optional components -> RodaPE -> classic look + Ianitor colours -> tools -> DLLs Windows PE
    lacks + COM proxy keys (from the Windows image) -> Wi-Fi -> app theming, art, own tools, menus, desktop ->
    start scripts, winpeshl.ini, scratch space, time zone -> unmount + commit -> stick parts -> ISO -> USB stick.
  Stick parts (212A, 1 Dec 2026): tools that live on the stick's data partition, not in boot.wim (manifest "stick": the
  PEroxide engine + its source, ClamAV + its source, our freshclam.conf) are staged in <output>\stick\; a USB stick
  written by this engine gets them copied on, and the dev VM round (dev\Run-IanitorVm.ps1) copies them to the VM stick.

  Usage (elevated):  Build-Ianitor.ps1 -Settings <settings.json>
                     Build-Ianitor.ps1 -Settings <settings.json> -Plan   (no admin, changes nothing: prints every
                                                                          step and checks every input)
  Prints the engine protocol of IanitorBuild.ps1 (IANITOR-STAGE / -PCT / -OUTPUT / -RESULT). Exit 0 = done, 1 = failed.
  Log: <work>\logs\ianitor-build-<time>.log. ASCII only.
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Settings, [switch]$Plan)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'IanitorBuild.ps1')
. (Join-Path $PSScriptRoot 'IanitorPe.ps1')
# 272: a missing or mistyped settings file (or one with no WorkDir) stops here; it never becomes C:\IanitorBuild
try { $S = Read-IbSettings $Settings $PSScriptRoot -MustExist }
catch { Write-IbResult fail ('Not started: ' + $_.Exception.Message); exit 1 }
$bs = [string][char]92
# 273: every part that was left out or failed without stopping the build; the run then ends "warn" and lists them
$script:Notes = New-Object System.Collections.Generic.List[string]

# ---------------------------------------------------------------- places -------------------------------------------

$work = $S.WorkDir
$pe = Join-Path $work 'adkpe'
$mount = Join-Path $pe 'mount'
$wim = Join-Path $pe 'media\sources\boot.wim'
$logDir = Join-Path $work 'logs'
# "Do not fill up the os drive" (6 Dec 2026): what DISM, 7-Zip and the Wi-Fi injector write to TEMP, DISM's scratch
# space above all, goes into the work folder too, not into the admin's Temp on the Windows drive
$tmpDir = Join-Path $work 'temp'
$script:Log =Join-Path $logDir ('ianitor-build-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')

function Get-IbSourceDir([string]$Name, [string]$Default) {
    # where Ianitor's own parts are: the settings' Sources (a dev checkout, the test folders) or the repo layout
    if ($S.Contains('Sources') -and $S.Sources -and $S.Sources.Contains($Name) -and $S.Sources[$Name]) { return [string]$S.Sources[$Name] }
    return (Join-Path $S.RepoRoot $Default)
}
$src = [ordered]@{
    Panel      = Get-IbSourceDir 'Panel' 'pe\panel'          # ianitor-menu.ps1 and the boot scripts
    OwnTools   = Get-IbSourceDir 'OwnTools' 'owntools'       # IanitorTheme, IanitorCommon and the own tools
    Theming    = Get-IbSourceDir 'Theming' 'theming'         # app skins (the Qt stylesheet, CrystalDiskInfo's theme)
    Art        = Get-IbSourceDir 'Art' 'art'                 # background pictures, ianitor.ico
    Footgun    = Get-IbSourceDir 'Footgun' 'footgun'
    Samreset   = Get-IbSourceDir 'Samreset' 'samreset'       # samreset.ps1, the Account unlock engine
    Wifi       = Get-IbSourceDir 'Wifi' 'wifi'               # Inject-WlanStack.ps1, ianitor-wifi-up.ps1, catalogs, keys
    StartCmd   = Get-IbSourceDir 'StartCmd' 'pe\w11ppi-start.cmd'
}
# the RodaPE shell theme (1 Dec 2026): a dev build names the source file in Sources.RodaTheme; otherwise it comes with
# RodaPE itself (<rodape>\Themes\Ianitor.xaml, once the RodaPE publish carries it)
$rodaThemeSrc = $(if ($S.Contains('Sources') -and $S.Sources -and $S.Sources.Contains('RodaTheme') -and $S.Sources['RodaTheme']) { [string]$S.Sources['RodaTheme'] } else { $null })

$manifest = @(Read-IbManifest (Join-Path $S.RepoRoot 'tools-manifest.json'))
function Get-IbTool([string]$Id) { return @($manifest | Where-Object { $_.id -eq $Id })[0] }

function Get-IbToolDir([string]$Id) {
    # the folder the build copies a tool from: the user's local build (ToolPaths), else the download, unpacked once into
    # <work>\cache\tools\<id>\unpacked. $null = the tool is not in this build.
    $t = Get-IbTool $Id
    if (-not $t) { return $null }
    if ($t.sourceOf -and -not $giveAway) { return $null }   # 1358B: the GPL source stays with the builder (even a local folder)
    if ($S.ToolPaths -and $S.ToolPaths.Contains($Id) -and $S.ToolPaths[$Id]) { return [string]$S.ToolPaths[$Id] }
    if (-not $t.required -and -not (Test-IbToolWanted $t $S $manifest)) { return $null }
    if (-not $t.url) { return $null }
    $dir = Join-Path $work ('cache\tools\' + $Id)
    $file = Join-Path $dir ([IO.Path]::GetFileName(([Uri]$t.url).AbsolutePath))
    $out = Join-Path $dir 'unpacked'
    if ($Plan) { return $out }
    if (-not (Test-Path -LiteralPath $file)) { throw ($t.name + ' was not downloaded yet. Run the Tools step first (' + $file + ').') }
    # 274: the folder is trusted only with a stamp of the download it came from (a new version with the same file name,
    # or an unpack that was stopped half-way, is unpacked again); the unpack goes to unpacked.tmp and is renamed when whole
    $stampFile = Join-Path $dir 'unpacked-from.txt'
    $want = ([string]$t.sha256 + '|' + [IO.Path]::GetFileName($file))
    $have = $(if (Test-Path -LiteralPath $stampFile) { [IO.File]::ReadAllText($stampFile).Trim() } else { '' })
    if ((Test-Path -LiteralPath $out) -and $have -ne $want) { Remove-Item -LiteralPath $out -Recurse -Force }
    if (-not (Test-Path -LiteralPath $out)) {
        # 2433: the zip in the cache is checked just before it is unpacked: a tool zip keeps its name across releases, and a
        # damaged or old one must not be unpacked and stamped with the new hash
        if (-not (Test-IbCachedFileOk $file ([string]$t.sha256))) { throw ($t.name + ' is not downloaded or damaged (' + $file + '). Run the Tools step again.') }
        $tmp = Join-Path $dir 'unpacked.tmp'
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
        New-Item -ItemType Directory -Force -Path $tmp | Out-Null
        switch ($t.unpack) {
            'zip'  { Expand-Archive -LiteralPath $file -DestinationPath $tmp -Force }
            'copy' { Copy-Item -LiteralPath $file -Destination $tmp }
            '7z'   {
                $zr = Join-Path (Get-IbToolDir '7zr') '7zr.exe'
                & $zr x -y ('-o' + $tmp) $file | Out-Null
                if ($LASTEXITCODE -ne 0) { throw ('7zr could not open ' + $file + ' (exit ' + $LASTEXITCODE + ')') }
            }
        }
        Rename-Item -LiteralPath $tmp -NewName 'unpacked'
        [IO.File]::WriteAllText($stampFile, $want)
    }
    return $out
}

# ---------------------------------------------------------------- output ------------------------------------------

function Write-Log([string]$Text) {
    try { if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Force -Path $logDir | Out-Null }; [IO.File]::AppendAllText($script:Log, ((Get-Date -Format 'HH:mm:ss') + ' ' + $Text + "`r`n")) } catch { }
    Write-IbOut $Text
}
function Add-IbNote([string]$Text) {
    # a part that is left out or failed without stopping the build (273): logged, and listed again at the end
    Write-Log ('   ' + $Text)
    $script:Notes.Add($Text)
}
$script:StageN = 0
$script:StageOf = 16
function Step([bool]$Safe, [string]$Text) {
    $script:StageN++
    Write-IbStage $script:StageN $script:StageOf $Safe $Text
    try { [IO.File]::AppendAllText($script:Log, ((Get-Date -Format 'HH:mm:ss') + ' == ' + $script:StageN + '. ' + $Text + "`r`n")) } catch { }
}
function Invoke-Dism([string[]]$A) {
    # image servicing gets its scratch folder in the work folder (DISM's own default is under TEMP)
    if (@($A | Where-Object { $_ -match '^/(Image:|Mount-Image)' }).Count) { $A = @($A) + @('/ScratchDir:' + $tmpDir) }
    Write-Log ('dism ' + ($A -join ' '))
    if ($Plan) { return }
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    & $adk.Dism @A 2>&1 | ForEach-Object {
        $l = [string]$_
        $m = [regex]::Match($l, '(\d{1,3}(?:[.,]\d)?)%')
        if ($m.Success) { Write-IbPct ([double]($m.Groups[1].Value -replace ',', '.')) } elseif ($l.Trim()) { Write-Log ('   ' + $l.Trim()) }
    }
    $code = $LASTEXITCODE; $ErrorActionPreference = $eap
    if ($code -ne 0) { throw ('DISM failed (exit ' + $code + '): ' + ($A -join ' ')) }
}
function Write-CrlfFile([string]$Path, [string]$Text) {
    $c = ($Text -replace "`r`n", "`n") -replace "`n", "`r`n"
    if (-not $Plan) { [IO.File]::WriteAllText($Path, $c, [Text.Encoding]::ASCII); return }
    # -Plan writes the generated text files to <work>\plan\ instead, so they can be compared with a real build
    $pd = Join-Path $work 'plan'; New-Item -ItemType Directory -Force -Path $pd | Out-Null
    [IO.File]::WriteAllText((Join-Path $pd (Split-Path $Path -Leaf)), $c, [Text.Encoding]::ASCII)
}
function Save-IbText([string]$Path, [string]$Text) {
    # UTF-8 without BOM into the image; with -Plan into <work>\plan\ (to compare with a real build)
    $enc = New-Object System.Text.UTF8Encoding($false)
    if (-not $Plan) { [IO.File]::WriteAllText($Path, $Text, $enc); return }
    $pd = Join-Path $work 'plan'; New-Item -ItemType Directory -Force -Path $pd | Out-Null
    [IO.File]::WriteAllText((Join-Path $pd (Split-Path $Path -Leaf)), $Text, $enc)
}
function Test-IbScript([string]$Path) {
    # an own script goes into the PE only if it is ASCII and parses (a broken panel leaves the PE without its menu)
    if (-not (Test-Path -LiteralPath $Path)) { throw ('missing: ' + $Path) }
    $t = [IO.File]::ReadAllText($Path)
    if ($t -match '[^\x00-\x7F]') { throw ($Path + ' has non-ASCII characters') }
    if ($Path -like '*.ps1') {
        $e = $null; [void][System.Management.Automation.Language.Parser]::ParseInput($t, [ref]$null, [ref]$e)
        if ($e.Count) { throw ($Path + ' does not parse: ' + $e[0].Message + ' (line ' + $e[0].Extent.StartLineNumber + ')') }
    }
    return $t
}
function Invoke-IbCmd([string]$Name, [string]$Body, [hashtable]$Vars) {
    # 287: a generated .cmd names its paths only as %IB_...% variables, set here for the child; cmd reads them as Unicode,
    # so a folder with a Norwegian letter (or a quote) reaches copype and MakeWinPEMedia unchanged. -> exit code
    $f = Join-Path $work $Name
    Write-CrlfFile $f ('@echo off' + "`r`n" + 'call "%IB_ADK%\Deployment Tools\DandISetEnv.bat" >nul' + "`r`n" + $Body + "`r`n")
    foreach ($k in $Vars.Keys) { Write-Log ('   ' + $k + '=' + $Vars[$k]) }
    if ($Plan) { return 0 }
    $old = @{}
    foreach ($k in @($Vars.Keys) + @('IB_ADK')) { $old[$k] = [Environment]::GetEnvironmentVariable($k, 'Process') }
    try {
        [Environment]::SetEnvironmentVariable('IB_ADK', $adk.Root, 'Process')
        foreach ($k in $Vars.Keys) { [Environment]::SetEnvironmentVariable($k, [string]$Vars[$k], 'Process') }
        & cmd.exe /c $f | ForEach-Object { Write-Log ('   ' + $_) }
        return $LASTEXITCODE
    } finally {
        # a variable that was not there before is removed again: on PowerShell 7 (.NET 9 and later) setting it to
        # $null or '' leaves an empty variable behind instead of removing it
        foreach ($k in $old.Keys) {
            if ($null -eq $old[$k]) { Remove-Item -LiteralPath ('Env:' + $k) -ErrorAction SilentlyContinue }
            else { [Environment]::SetEnvironmentVariable($k, $old[$k], 'Process') }
        }
    }
}
function Copy-IbTree([string]$From, [string]$To, [string[]]$More) {
    if ($Plan) { Write-Log ('   copy ' + $From + ' -> ' + $To); return }
    $a = @($From, $To, '/E', '/NFL', '/NDL', '/NJH', '/NJS', '/NP') + @($More)
    & robocopy.exe @a | Out-Null
    if ($LASTEXITCODE -ge 8) { throw ('robocopy failed for ' + $From + ' (exit ' + $LASTEXITCODE + ')') }
}
function Invoke-IbReg([string[]]$A) {
    # reg.exe prints a localized success line on stderr; judge by the exit code only (Build-TestPe's lesson, 28 Nov)
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    & reg.exe @A 2>$null | Out-Null
    $c = $LASTEXITCODE; $ErrorActionPreference = $eap
    return $c
}
function Test-IbHiveLoaded([string]$Name) { return ((Invoke-IbReg @('query', ('HKLM' + $bs + $Name))) -eq 0) }
function Dismount-IbHive([string]$Name) {
    # up to 5 tries (Build-TestPe 3f/3g): a hive left loaded makes the commit and the discard fail. -> $true when gone.
    foreach ($try in 1..5) {
        [gc]::Collect(); [gc]::WaitForPendingFinalizers()
        if (-not (Test-IbHiveLoaded $Name)) { return $true }
        if ((Invoke-IbReg @('unload', ('HKLM' + $bs + $Name))) -eq 0) { return $true }
        Start-Sleep -Seconds 2
    }
    return (-not (Test-IbHiveLoaded $Name))
}
function Get-IbLoadedHives {
    # our own image hives still loaded (a killed run, a failed step): HKLM\IANITOR_*
    return @(Get-ChildItem -LiteralPath 'Registry::HKEY_LOCAL_MACHINE' -ErrorAction SilentlyContinue | ForEach-Object { $_.PSChildName } | Where-Object { $_ -like 'IANITOR_*' })
}
function Clear-IbHives([string]$Why) {
    # 268/271: unload every HKLM\IANITOR_* hive that is still there; throws when one stays (DISM cannot commit or discard then)
    foreach ($h in @(Get-IbLoadedHives)) {
        if (Dismount-IbHive $h) { Write-Log ('   unloaded HKLM' + $bs + $h + ' (' + $Why + ')') }
        else { throw ('HKLM' + $bs + $h + ' is still loaded (' + $Why + ') and could not be unloaded. Restart this PC, then build again.') }
    }
}
function Use-IbHive([string]$Name, [string]$File, [scriptblock]$Body) {
    if ($Plan) { Write-Log ('   (would load ' + $File + ' as HKLM' + $bs + $Name + ')'); return }
    # 268: a hive of the same name left by a killed run is unloaded first
    if ((Test-IbHiveLoaded $Name) -and -not (Dismount-IbHive $Name)) { throw ('HKLM' + $bs + $Name + ' is still loaded from an earlier run and could not be unloaded. Restart this PC, then build again.') }
    $rc = Invoke-IbReg @('load', ('HKLM' + $bs + $Name), $File)
    if ($rc -ne 0) {
        # the elevation hint only when it really is elevation (the engine checks for admin at the start)
        $hint = $(if (-not (Test-IbAdmin)) { ' - run it elevated' } else { ' - the hive file may be in use; close other tools and build again' })
        throw ('reg load of ' + $File + ' failed (exit ' + $rc + ')' + $hint)
    }
    try { & $Body }
    finally {
        if (-not (Dismount-IbHive $Name)) { throw ('reg unload of HKLM' + $bs + $Name + ' failed. Restart this PC, then build again.') }
    }
}

# ---------------------------------------------------------------- the build ---------------------------------------

$noWifi = [bool]$S.Options.NoWifi; $classic = -not [bool]$S.Options.Aero; $rodaShell = [bool]$S.Options.RodaShell
$devOverride = [bool]$S.Options.DevOverride   # 256: the boot overlay from \ianitorpe\override only in developer builds
$showPlanned = [bool]$S.Options.ShowPlanned   # 1706A: planned tiles in the IanitorPE menu only in developer builds
$devAgent = [bool]$S.Options.DevAgent         # 1838A/1840A: the test agent on COM1 only in developer builds, never in a release
$bootSign = $(if ([string]$S.Output.BootSigning -eq '2023') { '2023' } else { '2011' })   # 314
$giveAway = Test-IbGiveAway $S   # 1358B: the GPL source goes onto the stick only for a stick that is given away
$ocNames = @('WinPE-WMI', 'WinPE-NetFX', 'WinPE-Scripting', 'WinPE-PowerShell', 'WinPE-StorageWMI',
             'WinPE-DismCmdlets', 'WinPE-SecureStartup', 'WinPE-EnhancedStorage')
$mounted = $false; $isoMounted = $null
try {
    if (-not $Plan -and -not (Test-IbAdmin)) { throw 'Run the builder as administrator: start it with Start-Builder.cmd.' }
    New-Item -ItemType Directory -Force -Path $logDir | Out-Null
    New-Item -ItemType Directory -Force -Path $tmpDir | Out-Null
    $env:TEMP = $tmpDir; $env:TMP = $tmpDir
    Write-Log ('Ianitor build, ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + $(if ($Plan) { ' - PLAN ONLY, nothing is changed' } else { '' }))
    Write-Log ('Temporary files (DISM scratch, unpacking): ' + $tmpDir)
    Write-Log ('Settings: ' + $Settings + '; work: ' + $work + '; options: NoWifi=' + $noWifi + ' Aero=' + (-not $classic) + ' RodaShell=' + $rodaShell + ' DevOverride=' + $devOverride + ' ShowPlanned=' + $showPlanned + ' DevAgent=' + $devAgent + ' BootSigning=' + $bootSign + ' GiveAway=' + $giveAway)
    # 1840A: a release build never carries a developer-only switch (the test agent would answer on any PC's serial port)
    $relLabel = Get-IbVersionLabel $S.RepoRoot
    $relOn = @(Test-IbReleaseSwitches $S $relLabel)
    if ($relOn.Count) {
        $relWhy = $(if ($relLabel -and $relLabel -ne 'development build') { 'This is a release (' + $relLabel + ')' } else { 'This stick is given away ("Include the GPL source" is ticked)' })
        throw ($relWhy + '; it is never built with ' + ($relOn -join ', ') + ' on. Untick it under Developer, or build from a development checkout for your own use.')
    }
    # 2456: the work folder must be one DISM can use (a fixed NTFS drive of this PC), found now and not at step 4
    $wfProblem = Get-IbWorkFolderProblem $work
    if ($wfProblem) { throw ('The work folder ' + $work + ' ' + $wfProblem + '. Choose another work folder.') }
    # 252: nothing the build reads or writes may sit on the stick that step 16 erases
    if ($S.Output.Stick) {
        # 2432: a stick left in an old settings file is never erased: the confirmation must be recent
        $conf = Test-IbStickConfirmed $S.Output.Stick
        if (-not $conf.Ok) { throw ($conf.Why + '. Nothing was erased. Choose the stick in the builder and confirm it again.') }
        $onStick = @(Get-IbStickProblems $S ([string]$S.Output.Stick.Letter) -DiskNumber ([int]$S.Output.Stick.Number))
        if ($onStick.Count) { throw ('Stopped before anything was erased. These files or folders are on the USB stick you chose to erase: ' + ($onStick -join '; ') + '. Move them to another drive, or pick another stick.') }
    }
    $adk = Find-IbAdk
    if (-not $adk.Found -or -not $adk.PeFound) { throw 'the Windows ADK and its Windows PE add-on are needed' }
    Write-Log ('ADK ' + $adk.Version + ', PE add-on ' + $adk.PeVersion + $(if ($adk.Tested) { ' (tested)' } else { ' (not the tested ' + $IbAdkTested + ')' }))
    $ocs = Join-Path $adk.Root 'Windows Preinstallation Environment\amd64\WinPE_OCs'
    foreach ($k in $src.Keys) { if (Test-Path -LiteralPath $src[$k]) { Write-Log ('   ' + $k + ': ' + $src[$k]) } else { Add-IbNote ($k + ' was not found: ' + $src[$k] + '. Check that its folder is still there.') } }
    if ($Plan) {
        # 273: what a real build would trip on, found now (the optional components the DISM step adds)
        foreach ($oc in $ocNames) { if (-not (Test-Path -LiteralPath (Join-Path $ocs ($oc + '.cab')))) { Add-IbNote ('The Windows PE add-on is missing a part (' + $oc + '.cab in ' + $ocs + '). Install the add-on again.') } }
    }

    Step $true 'Finding the tools and the Windows image'
    $tools = [ordered]@{}
    foreach ($t in $manifest) {
        if ($t.helper) { continue }
        $d = Get-IbToolDir $t.id
        if ($d) {
            $tools[$t.id] = $d
            $there = Test-Path -LiteralPath $d
            Write-Log ('   ' + $t.name + ': ' + $d + $(if ($Plan -and -not $there) { '   <- not there yet' } else { '' }))
            # 273: a local folder that is there but lacks the tool's program is found now, not at step 7
            if ($Plan -and $there -and $t.pe -and $t.pe.exe -and $t.pe.folder -ne 'system32' -and -not (Test-Path -LiteralPath (Join-Path (Get-IbPeFrom $t $d) $t.pe.exe))) { Add-IbNote ($t.name + ' is incomplete: ' + $t.pe.exe + ' was not found in ' + $d + '. Check that you unpacked the whole download.') }
        }
        elseif ($t.required) { throw ($t.name + ' has no download and no local folder was chosen. Tick another source or choose a folder.') }
        else { Write-Log ('   ' + $t.name + ': not in this build') }
    }
    # 1317A / 1314B: a GPL or LGPL tool whose source is not in this build still goes in, with a note at the end.
    # 1358B: without "Include the GPL source" that is every GPL tool, by choice: one plain note instead of one per tool
    $gaps = @(Get-IbGplGaps $manifest @($tools.Keys))
    if (-not $giveAway) {
        if ($gaps.Count) { Add-IbNote ('The GPL source is not on this stick, so it is for your own use. Before you give a stick to anyone, build it again with "Include the GPL source" ticked (What to make).') }
    } else {
        foreach ($g in $gaps) { Add-IbNote ('No GPL source in this build for: ' + $g.Name + '. Do not give this stick to anyone else until it has it.') }
    }
    $seven = Join-Path $tools['7zip'] '7z.exe'
    if (-not (Test-Path -LiteralPath $seven)) {
        if (-not $Plan) { throw ('7z.exe was not found in ' + $tools['7zip'] + '.') }
        if (Test-Path -LiteralPath $tools['7zip']) { Add-IbNote ('7-Zip is incomplete: 7z.exe was not found in ' + $tools['7zip'] + '. Check that you unpacked the whole download.') }
    }
    $thisPc = $null
    if ($S.Source.Kind -eq 'thispc') {
        # job 4 (1844A, 6 Dec 2026): this PC's own Windows, read in place from its system drive (no download, no hive load,
        # no shadow copy); only when its system files are the PE's build (1845A)
        $thisPc = Test-IbThisPc (Get-IbThisPcFacts)
        if (-not $thisPc.Fits) {
            if ($Plan) { Add-IbNote ('This PC' + [char]39 + 's Windows cannot be the Windows source: ' + $thisPc.Why) }
            else { throw ('This PC' + [char]39 + 's Windows cannot be the Windows source. ' + $thisPc.Why) }
        }
        $image = Split-Path -Parent $env:SystemRoot
        Write-Log ('   Windows source: this PC' + [char]39 + 's own Windows (' + $env:SystemRoot + '), ' + $thisPc.Name)
    } elseif ($S.Source.Kind -eq 'download') {
        $esd = $S.Source.Esd
        if (-not $esd) {
            # 270: the window saves no choice when Microsoft's list was not read yet; the download job then picked the ESD
            # from the list it fetched, so the engine picks the same one from that list
            $catXml = Join-Path $work 'cache\catalog\x\products.xml'
            if (Test-Path -LiteralPath $catXml) { $esd = Select-IbEsd @(Read-IbCatalog $catXml) ([string]$S.Source.Language) }
        }
        if ($esd) { $image = Join-Path $work ('cache\windows\' + $esd.Name) }
        elseif ($Plan) { $image = $null; Write-Log ('   Windows download: chosen from Microsoft' + [char]39 + 's list when the build runs (' + $S.Source.Language + ')') }
        else { throw ('no Windows download chosen and Microsoft' + [char]39 + 's list is not in the work folder (open the builder and pick a language)') }
        if ($image -and -not $Plan -and -not (Test-Path -LiteralPath $image)) { throw ('the Windows download is not in the work folder: ' + $image) }
    } else {
        $fs = Find-IbSourceImage $S.Source.Path
        if ($fs.Iso) {
            if ($Plan) { $image = $fs.Iso + ' (mounted at build time)' }
            else {
                $isoMounted = $fs.Iso
                $vol = Mount-DiskImage -ImagePath $fs.Iso -PassThru | Get-Volume
                $image = @('sources\install.esd', 'sources\install.wim' | ForEach-Object { ($vol.DriveLetter + ':' + $bs + $_) } | Where-Object { Test-Path -LiteralPath $_ })[0]
                if (-not $image) { throw ($fs.Iso + ' has no Windows installation file (install.esd or install.wim).') }
            }
        } elseif ($fs.Image) { $image = $fs.Image } else { throw ('The chosen Windows file cannot be used: ' + $S.Source.Path + ' (' + $fs.Note + '). Choose an ISO, install.esd or install.wim.') }
    }
    Write-Log ('   Windows image: ' + $image)
    $index = '1'
    if ($thisPc) {
        $index = ''
        # the caches below are kept per Windows build and update number (a Windows Update gives a fresh set)
        $imgStamp = 'this PC|' + $thisPc.Stamp
    } elseif (-not $Plan) {
        # listing an ESD takes most of a minute: remember the answer per image file
        $ii = Get-Item -LiteralPath $image
        $key = $ii.FullName + '|' + $ii.Length + '|' + $ii.LastWriteTimeUtc.Ticks
        $imgStamp = $key
        $idxFile = Join-Path $work 'cache\image-index.txt'
        $hit = $null
        if (Test-Path -LiteralPath $idxFile) { $l = [IO.File]::ReadAllLines($idxFile); if ($l.Count -ge 2 -and $l[0] -eq $key) { $hit = $l[1] } }
        if ($null -ne $hit) { $index = $hit } else {
            $index = Find-IbImageIndex $seven $image
            New-Item -ItemType Directory -Force -Path (Split-Path $idxFile) | Out-Null
            [IO.File]::WriteAllLines($idxFile, [string[]]@($key, $index))
        }
        Write-Log ('   Windows is image ' + $(if ($index) { $index } else { '(the only one)' }) + ' in it')
    }

    Step $true 'Clearing the last build'
    # 268: hives left loaded by a killed run block the discard and the next load
    if ($Plan) { foreach ($h in @(Get-IbLoadedHives)) { Write-Log ('   would unload HKLM' + $bs + $h + ' (left by an earlier run)') } }
    else { Clear-IbHives 'left by an earlier run' }
    if (Test-Path -LiteralPath $pe) {
        if (Test-Path -LiteralPath (Join-Path $mount 'Windows')) { Invoke-Dism @('/Unmount-Image', ('/MountDir:' + $mount), '/Discard') }
        Invoke-Dism @('/Cleanup-Mountpoints')
        if (-not $Plan) { Remove-Item -LiteralPath $pe -Recurse -Force }
        Write-Log ('   ' + $(if ($Plan) { 'would remove ' } else { 'removed ' }) + $pe)
    }

    Step $true 'Copying Windows PE from the ADK (copype)'
    $rc = Invoke-IbCmd 'copype-run.cmd' 'copype amd64 "%IB_PE%"' @{ IB_PE = $pe }
    if (-not $Plan) {
        if ($rc -ne 0 -or -not (Test-Path -LiteralPath $wim)) { throw ('copype failed (exit ' + $rc + ')') }
        Write-Log ('   boot.wim {0:n0} MB' -f ((Get-Item $wim).Length / 1MB))
    }

    Step $false 'Opening the PE file (DISM)'
    Invoke-Dism @('/Mount-Image', ('/ImageFile:' + $wim), '/Index:1', ('/MountDir:' + $mount))
    $mounted = -not $Plan
    $sys32 = Join-Path $mount 'Windows\System32'
    $pf = Join-Path $mount 'Program Files'

    Step $false 'Adding PowerShell, WMI, .NET and storage parts (DISM)'
    foreach ($oc in $ocNames) {
        Invoke-Dism @(('/Image:' + $mount), '/Add-Package', ('/PackagePath:' + $ocs + $bs + $oc + '.cab'))
        $lang = Join-Path $ocs ('en-us' + $bs + $oc + '_en-us.cab')
        if (Test-Path -LiteralPath $lang) { Invoke-Dism @(('/Image:' + $mount), '/Add-Package', ('/PackagePath:' + $lang)) }
    }

    Step $false 'Adding the RodaPE desktop'
    $rodaDir = Join-Path $pf 'Roda'     # Roda 439A (2 Dec 2026): X:\Program Files\Roda\Roda.exe
    if (-not $Plan) { New-Item -ItemType Directory -Force -Path $rodaDir | Out-Null }
    Copy-IbTree $tools['rodape'] $rodaDir @('/XD', '$PLUGINSDIR', '/XF', '*.pdb')
    # the Ianitor shell theme (palette rule, 1 Dec 2026): Roda loads <its folder>\Themes\Ianitor.xaml when settings.json
    # says Theme = Ianitor. Without the file the shell keeps Roda's own look (and the keyboard list's white rows).
    $themeFile = $(if ($rodaThemeSrc) { $rodaThemeSrc } else { Join-Path $tools['rodape'] 'Themes\Ianitor.xaml' })
    $haveTheme = Test-Path -LiteralPath $themeFile
    # Roda 1883B (6 Dec 2026): from RodaPE 0.4.560 on, Ianitor's colours are Roda's own Dark (Themes\Dark.xaml) and there is
    # no Ianitor.xaml. The saved name "Ianitor" still means Dark in the PE build, and with it RodaPE shows the doorway and
    # "IanitorPE" on the menu bar (ThemeNames.BrandFor), so Theme = Ianitor stays and nothing is copied.
    $rodaOwnDark = $(if (-not $haveTheme -and -not $rodaThemeSrc) { Test-Path -LiteralPath (Join-Path $tools['rodape'] 'Themes\Dark.xaml') } else { $false })
    if ($rodaOwnDark) {
        $haveTheme = $true
        Write-Log '   shell theme: RodaPE''s own Dark (Ianitor''s colours since Roda 1883B; Theme = Ianitor)'
    } elseif ($haveTheme) {
        if (-not $Plan) {
            New-Item -ItemType Directory -Force -Path (Join-Path $rodaDir 'Themes') | Out-Null
            Copy-Item -LiteralPath $themeFile -Destination (Join-Path $rodaDir 'Themes\Ianitor.xaml') -Force
        }
        Write-Log ('   shell theme: Themes\Ianitor.xaml from ' + $themeFile + ' (Theme = Ianitor)')
    } else { Add-IbNote ('The Ianitor colours for RodaPE were not found (' + $themeFile + '). RodaPE keeps its own look.') }
    if ($classic) {
        # the classic look: leave out the Aero style file (Windows falls back to classic and draws with the system colours)
        $aero = Join-Path $mount 'Windows\resources\Themes\aero'
        if (-not $Plan) {
            $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
            takeown.exe /f $aero /r /d Y /a 2>$null | Out-Null
            icacls.exe $aero /grant '*S-1-5-32-544:F' /t 2>$null | Out-Null   # Administrators BY SID: the name is localized
            attrib.exe -r (Join-Path $aero '*') /s 2>$null | Out-Null
            $ErrorActionPreference = $eap
            Remove-Item -LiteralPath (Join-Path $aero 'aero.msstyles') -Force
            $vsc = Join-Path $aero 'VSCache'; if (Test-Path -LiteralPath $vsc) { Get-ChildItem $vsc -File | Remove-Item -Force }
        }
        Write-Log '   classic look: aero.msstyles + VSCache left out'
    }

    Step $false 'Adding the tools'
    $placed = @{}
    foreach ($id in @($tools.Keys)) {
        $t = Get-IbTool $id
        if ($id -eq 'rodape' -or -not $t.pe) { continue }
        if ($t.pe.folder -eq 'system32') {
            foreach ($f in @('7z.exe', '7z.dll')) { if (-not $Plan) { Copy-Item -LiteralPath (Join-Path $tools[$id] $f) -Destination $sys32 -Force } }
            Write-Log ('   ' + $t.name + ': 7z.exe + 7z.dll to System32')
        } else {
            $from = Get-IbPeFrom $t $tools[$id]   # 2480A: pe.from = one subfolder of the download (WinDirStat's x64)
            Copy-IbTree $from (Join-Path $pf $t.pe.folder) @()
            if (-not $Plan -and -not (Test-Path -LiteralPath (Join-Path (Join-Path $pf $t.pe.folder) $t.pe.exe))) { throw ($t.name + ': ' + $t.pe.exe + ' is not at the top of ' + $from) }
            Write-Log ('   ' + $t.name + ' -> X:\Program Files\' + $t.pe.folder)
        }
        $placed[$id] = $true
    }

    $fromWord = $(if ($thisPc) { 'from this PC' + [char]39 + 's Windows' } else { 'from the Windows image' })
    function Get-IbLeftOutLines([string]$Folder) {
        # 1846A (job 4, 6 Dec 2026): every DLL the build adds is checked against the PE, for every source; one that cannot
        # load in this PE is taken out of the folder and named (the lines go into the notes at the end of the build)
        $lines = @()
        $chk = Test-IbPeLoadable $Folder $sys32
        foreach ($o in @($chk.Out)) {
            $p = Join-Path $Folder $o.Dll
            $v = ''; try { $v = [string](Get-Item -LiteralPath $p).VersionInfo.FileVersion } catch { }
            Remove-Item -LiteralPath $p -Force
            $lines += ('Left out: ' + $o.Dll + ' ' + $fromWord + $(if ($v) { ' (' + $v + ')' } else { '' }) + ': ' + $o.Why + '.')
            if (@($o.Functions).Count) { Write-Log ('   ' + $o.Dll + ' needs: ' + (@($o.Functions) -join ', ')) }
        }
        foreach ($d in @($chk.Delay)) { Write-Log ('   ' + $d) }
        return $lines
    }

    Step $false ('Adding the files Windows PE lacks, ' + $fromWord)
    # the DLL closure (Direct3D for Dossier's Qt, pdh for psutil, oledlg (was for Partition Expert, removed 6 Dec 2026; kept, a common OLE dialog DLL), the COM proxy for the
    # desktop icons) out of the Windows image, never overwriting a PE file; dcomp.dll is left out (its newer copy needs
    # a win32u export the PE lacks: no desktop, VM 28 Nov; since job 4 the check below finds it by itself)
    $peNames = $(if ($Plan) { @() } else { @(Get-ChildItem -LiteralPath $sys32 -File | ForEach-Object { $_.Name }) })
    $extra = Join-Path $work 'cache\pe-extra-dlls'
    $seed = @($(if ($S.Contains('ExtraDlls') -and $S.ExtraDlls) { $S.ExtraDlls } else {
        'actxprxy.dll', 'avrt.dll', 'comctl32.dll', 'CompPkgSup.dll', 'd2d1.dll', 'd3d10warp.dll', 'd3d11.dll', 'd3d11on12.dll',
        'D3D12.dll', 'd3d9.dll', 'D3DSCache.dll', 'DXCore.dll', 'dxgi.dll', 'mfplat.dll', 'Microsoft.Internal.WarpPal.dll',
        'msi.dll', 'oledlg.dll', 'OneCoreUAPCommonProxyStub.dll', 'pdh.dll', 'RTWorkQ.dll', 'shfolder.dll', 'wuceffects.dll' }))
    if (-not $Plan) {
        # reused while the Windows source, the seed list and the PE are the same (reading the ESD takes minutes); the notes
        # of the run that made them are kept beside them and given again
        $stamp = ($imgStamp + '|' + $index + '|' + ($seed -join ',') + '|' + $peNames.Count + '|checked')
        $stampFile = Join-Path $extra 'ianitor-stamp.txt'
        $notesFile = Join-Path $extra 'ianitor-notes.txt'
        if ((Test-Path -LiteralPath $stampFile) -and (Test-Path -LiteralPath $notesFile) -and ([IO.File]::ReadAllText($stampFile) -eq $stamp)) {
            Write-Log '   the DLLs from the last build still fit (same Windows source): reused'
        } else {
            if (Test-Path -LiteralPath $extra) { Remove-Item -LiteralPath $extra -Recurse -Force }
            $c = Copy-IbDllClosure $seven $image $index $peNames $extra $seed
            Write-Log ('   collected ' + $c.Collected.Count + ' DLLs ' + $fromWord + $(if ($c.Missing.Count) { '; not there: ' + ($c.Missing -join ', ') } else { '' }))
            $lines = @()
            # 1847A: a DLL of the starting list that this Windows lacks is named (an N edition has no Media Foundation)
            $gone = @($seed | Where-Object { $c.Missing -contains $_ })
            if ($gone.Count) {
                $media = @($gone | Where-Object { $IbMediaDlls -contains $_ }).Count -gt 0
                $lines += ('Not in this Windows, so not in IanitorPE: ' + ($gone -join ', ') + $(if ($media) { ' (Media Foundation: an N edition of Windows has it only with the Media Feature Pack)' } else { '' }) + '.')
            }
            $lines += @(Get-IbLeftOutLines $extra)
            [IO.File]::WriteAllLines($notesFile, [string[]]$lines)
            [IO.File]::WriteAllText($stampFile, $stamp)
        }
        foreach ($l in @([IO.File]::ReadAllLines($notesFile) | Where-Object { $_ })) { Add-IbNote $l }
        $added = 0
        foreach ($f in @(Get-ChildItem -LiteralPath $extra -Filter '*.dll' -File | Where-Object { $_.Name -ne 'dcomp.dll' })) {
            $to = Join-Path $sys32 $f.Name
            if (-not (Test-Path -LiteralPath $to)) { Copy-Item -LiteralPath $f.FullName -Destination $to; $added++ }
        }
        Write-Log ('   added to System32: ' + $added)
        # the COM proxy keys for the shell interfaces, into the image's SOFTWARE hive (the hive file is read first)
        $swHive = Join-Path $sys32 'config\SOFTWARE'
        $proxyReg = Join-Path $work 'cache\onecoreuap-proxy.reg'
        $r = New-IbProxyReg $swHive $proxyReg ('HKEY_LOCAL_MACHINE' + $bs + 'IANITOR_SW')
        Write-Log ('   proxy keys: ' + $r.Written + ' interfaces (' + $r.Already + ' already in the PE)')
        Use-IbHive 'IANITOR_SW' $swHive {
            if ((Invoke-IbReg @('import', $proxyReg)) -ne 0) { throw ('importing ' + $proxyReg + ' failed') }
            if ((Invoke-IbReg @('query', ('HKLM' + $bs + 'IANITOR_SW\Classes\Interface\{000214E6-0000-0000-C000-000000000046}\ProxyStubClsid32'), '/ve')) -ne 0) { throw 'the IShellFolder proxy key is missing after the import' }
            if ($rodaShell) {
                if ((Invoke-IbReg @('add', ('HKLM' + $bs + 'IANITOR_SW\Microsoft\Windows NT\CurrentVersion\WinLogon'), '/v', 'Shell', '/t', 'REG_SZ', '/d', 'X:\Program Files\Roda\Roda.exe', '/f')) -ne 0) { throw 'setting the WinLogon Shell failed' }
            }
        }
        if ($rodaShell) { [IO.File]::WriteAllText((Join-Path $mount 'Windows\ianitor-rodashell.flag'), "1`r`n", (New-Object System.Text.UTF8Encoding($false))) }
    }

    Step $false $(if ($noWifi) { 'Wi-Fi left out (your setting)' } else { 'Adding the Wi-Fi stack ' + $fromWord })
    # a Wi-Fi failure must NOT stop the build (Build-TestPe, 1 Dec 2026): the build goes on as NoWifi (no Programs
    # entry, no boot step) and says so loudly; leftover WLAN files are harmless without the keys and the boot step
    # Job 4 (1849A, 6 Dec 2026): every Wi-Fi part is made here, for every source, into the work folder (until then the
    # catalogs, the driver files and the service keys were made by hand into the repo's wifi folder, so a clean clone had
    # no Wi-Fi): the DLL closure, the Native WiFi drivers, Windows' own Wi-Fi drivers for the stick (1850A) and the
    # catalogs that sign them come from the chosen source (cache\wifi, kept per source like the DLLs above); the
    # services' keys come from this PC's registry, fresh each build.
    $wifiDrivers = $null
    if (-not $noWifi) { try {
        $wifiCache = Join-Path $work 'cache\wifi'
        $closure = Join-Path $wifiCache 'dlls'
        $peList = Join-Path $work 'cache\pe-system32.txt'
        if (-not $Plan) {
            [IO.File]::WriteAllLines($peList, [string[]]$peNames)
            $wStamp = ($imgStamp + '|' + $index + '|' + $peNames.Count + '|wifi-parts-2')
            $wStampFile = Join-Path $wifiCache 'ianitor-stamp.txt'
            $wNotes = Join-Path $wifiCache 'ianitor-notes.txt'
            $wFits = (Test-Path -LiteralPath (Join-Path $closure 'wlansvc.dll')) -and (Test-Path -LiteralPath (Join-Path $wifiCache 'stack\nwifi.sys')) -and
                     (Test-Path -LiteralPath $wNotes) -and (Test-Path -LiteralPath $wStampFile) -and ([IO.File]::ReadAllText($wStampFile) -eq $wStamp)
            if (-not $wFits) {
                if (Test-Path -LiteralPath $wifiCache) { Remove-Item -LiteralPath $wifiCache -Recurse -Force }
                New-Item -ItemType Directory -Force -Path $wifiCache | Out-Null
                # the Python-free DLL closure; Inject-WlanStack.ps1 then finds it filled and never calls Python
                $c = Copy-IbDllClosure $seven $image $index $peNames $closure @('wlansvc.dll', 'wlanapi.dll', 'wlanmsm.dll', 'wlansec.dll', 'onex.dll', 'wlancfg.dll', 'wlanhlp.dll', 'wlandlg.dll', 'wcmsvc.dll')
                Write-Log ('   WLAN DLL closure: ' + $c.Collected.Count + ' DLLs ' + $fromWord + $(if ($c.Missing.Count) { '; not there: ' + ($c.Missing -join ', ') } else { '' }))
                $lines = @(Get-IbLeftOutLines $closure)
                if (-not (Test-Path -LiteralPath (Join-Path $closure 'wlansvc.dll'))) { throw ('this Windows has no usable wlansvc.dll (the Wireless LAN service)') }
                Write-Log ('   reading the Wi-Fi drivers and the catalogs that sign them ' + $fromWord + ' (about half a minute)')
                $wp = Save-IbWifiParts $seven $image $index $wifiCache
                foreach ($l in @($wp.Log)) { Write-Log ('   ' + $l) }
                # 1848A: a Windows without English (US) has no en-US message files; Wi-Fi goes in without them
                if (@($wp.NoMui).Count) { $lines += ('Wi-Fi went in without its English (US) message files (' + (@($wp.NoMui) -join ', ') + '): this Windows has none. Wi-Fi works; only the text of its event messages is missing.') }
                [IO.File]::WriteAllLines($wNotes, [string[]]$lines)
                [IO.File]::WriteAllText($wStampFile, $wStamp)
            } else { Write-Log '   the Wi-Fi parts from the last build still fit (same Windows source): reused' }
            foreach ($l in @([IO.File]::ReadAllLines($wNotes) | Where-Object { $_ })) { Add-IbNote $l }
            $sr = New-IbWlanServiceReg $wifiCache
            Write-Log ('   Wi-Fi service keys from this PC' + [char]39 + 's registry: ' + (@($sr.Report) -join '; '))
            # 2455: the service keys always come from THIS PC's registry; with another Windows source on a PC of another build
            # the drivers and the keys do not fit, and it shows first at boot on a real laptop
            if (-not $thisPc) {
                $pcBuild = 0; try { $pcBuild = [int](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop).CurrentBuildNumber } catch { }
                if ($pcBuild -and $pcBuild -ne $IbPeBuild) { Add-IbNote ('The Wi-Fi service keys come from this PC' + [char]39 + 's Windows (build ' + $pcBuild + '), but the Wi-Fi drivers come from the Windows you chose (build ' + $IbPeBuild + '). Test Wi-Fi on a real laptop before you trust this stick for it.') }
            }
            $inj = Join-Path $src.Wifi 'Inject-WlanStack.ps1'
            # -CollectTool must name an existing file; the closure is filled above, so it is never run
            & $inj -Mount $mount -Esd $image -Seven $seven -Backend $src.Wifi -PeList $peList -Index ([int]$(if ($index) { $index } else { 1 })) -CollectTool $PSCommandPath `
                -Closure $closure -StackFiles (Join-Path $wifiCache 'stack') -Catalogs (Join-Path $wifiCache 'cat') -ServiceReg $sr.Reg -Scratch (Join-Path $wifiCache 'reg-split') 6>&1 | ForEach-Object { Write-Log ('   ' + $_) }
            $wifiDrivers = Join-Path $wifiCache 'drivers'
        } else {
            Write-Log ('   Inject-WlanStack.ps1 from ' + $src.Wifi + '; the Wi-Fi parts are read ' + $fromWord + ' when the build runs, the service keys from this PC' + [char]39 + 's registry')
            if ($thisPc) { $ws = Get-IbWifiDriverSize $image; Write-Log ('   Windows'' own Wi-Fi drivers for the stick: ' + $ws.Packages + ' packages, ' + (Format-IbSize $ws.Bytes)) }
        }
        $webWifi = Join-Path $mount 'Windows\Web\Ianitor'
        if (-not $Plan) { New-Item -ItemType Directory -Force -Path $webWifi | Out-Null }
        Write-CrlfFile (Join-Path $webWifi 'ianitor-wifi.ps1') (Test-IbScript (Join-Path $src.OwnTools 'ianitor-wifi.ps1'))
        Write-CrlfFile (Join-Path $sys32 'ianitor-wifi-up.ps1') (Test-IbScript (Join-Path $src.Wifi 'ianitor-wifi-up.ps1'))
    } catch {
        Add-IbNote ('Wi-Fi is not in this build (' + $_.Exception.Message + '). The build went on without it.')
        $noWifi = $true
        # 271: a failed Wi-Fi step can leave its hive loaded; the commit would then fail. Unload it, or stop here.
        if (-not $Plan) { Clear-IbHives 'after the failed Wi-Fi step' }
    } }

    Step $false 'Setting the Ianitor colours and the app skins'
    $defHive = Join-Path $sys32 'config\DEFAULT'
    if ($classic) {
        $cols = [ordered]@{
            ActiveTitle = '30 37 53'; GradientActiveTitle = '30 37 53'; TitleText = '232 163 61'
            InactiveTitle = '18 23 31'; GradientInactiveTitle = '18 23 31'; InactiveTitleText = '150 150 150'
            ActiveBorder = '49 59 79'; InactiveBorder = '49 59 79'; WindowFrame = '49 59 79'
            ButtonFace = '30 37 53'; ButtonText = '220 220 220'; ButtonShadow = '18 23 31'; ButtonDkShadow = '12 15 20'
            ButtonHilight = '49 59 79'; ButtonLight = '49 59 79'; ButtonAlternateFace = '30 37 53'
            Window = '23 28 39'; WindowText = '220 220 220'; AppWorkspace = '23 28 39'; Background = '18 23 31'
            Menu = '23 28 39'; MenuText = '220 220 220'; MenuBar = '23 28 39'; MenuHilight = '232 163 61'
            Hilight = '232 163 61'; HilightText = '18 23 31'; HotTrackingColor = '232 163 61'
            # GrayText: Erlend 2 Dec 2026 (A), 130 grey was unreadable on ButtonFace. (269: this comment once sat in the middle
            # of the line below and turned InfoWindow and InfoText into a comment.)
            # Scrollbar: the track is slate-dark, so the thumb (ButtonFace) stands out from it (Erlend 4 Dec, A; it was the
            # same 30 37 53 as the thumb)
            GrayText = '165 172 186'; Scrollbar = '18 23 31'; InfoWindow = '30 37 53'; InfoText = '220 220 220'
        }
        # Window sizes and fonts for the classic frames every program gets in WinPE (Erlend 4 Dec, A): wider scrollbars,
        # taller title bars and menus, Calibri in title bars, menus, message boxes and status bars. Sizes are in twips,
        # negative (-15 = 1 px at 96 dpi). Fonts are LOGFONTW, 92 bytes. Calibri is added to the PE later in this build;
        # if it is missing, Windows falls back to its own font. NEW, so NON-FATAL.
        $metrics = [ordered]@{ ScrollWidth = '-300'; ScrollHeight = '-300'; CaptionHeight = '-420'; CaptionWidth = '-420'
            SmCaptionHeight = '-330'; SmCaptionWidth = '-330'; MenuHeight = '-360'; MenuWidth = '-360' }
        $logFont = {
            param([int]$Px, [int]$Weight)
            $b = New-Object byte[] 92
            [BitConverter]::GetBytes([int](-$Px)).CopyTo($b, 0); [BitConverter]::GetBytes($Weight).CopyTo($b, 16)
            $b[23] = 1; $b[26] = 5   # DEFAULT_CHARSET, CLEARTYPE_QUALITY
            [Text.Encoding]::Unicode.GetBytes('Calibri').CopyTo($b, 28)
            ($b | ForEach-Object { $_.ToString('X2') }) -join ''
        }
        $fontVals = [ordered]@{ CaptionFont = (& $logFont 15 700); SmCaptionFont = (& $logFont 14 700); MenuFont = (& $logFont 15 400)
            MessageFont = (& $logFont 15 400); StatusFont = (& $logFont 14 400) }
        Use-IbHive 'IANITOR_DEF' $defHive {
            $bad = 0
            foreach ($k in $cols.Keys) { if ((Invoke-IbReg @('add', ('HKLM' + $bs + 'IANITOR_DEF\Control Panel\Colors'), '/v', $k, '/t', 'REG_SZ', '/d', $cols[$k], '/f')) -ne 0) { $bad++ } }
            if ($bad) { throw ([string]$bad + ' colour value(s) failed to write') }
            $wm = 'HKLM' + $bs + 'IANITOR_DEF\Control Panel\Desktop\WindowMetrics'; $mBad = 0
            foreach ($k in $metrics.Keys) { if ((Invoke-IbReg @('add', $wm, '/v', $k, '/t', 'REG_SZ', '/d', $metrics[$k], '/f')) -ne 0) { $mBad++ } }
            foreach ($k in $fontVals.Keys) { if ((Invoke-IbReg @('add', $wm, '/v', $k, '/t', 'REG_BINARY', '/d', $fontVals[$k], '/f')) -ne 0) { $mBad++ } }
            if ($mBad) { Add-IbNote ([string]$mBad + ' window size or font value(s) could not be written. Windows uses its own sizes for those; the build went on.') }
            else { Write-Log ('   ' + ($metrics.Count + $fontVals.Count) + ' window sizes and fonts (WindowMetrics) in the DEFAULT hive') }
        }
        Write-Log ('   ' + $cols.Count + ' system colours in the DEFAULT hive')
    }
    # 1430B (4 Dec 2026): our TestDisk build has no QPhotoRec, so no Qt stylesheet goes with it.
    # 1402B (4 Dec 2026): SumatraPDF is off the stick, so its skin is gone too (removed 6 Dec 2026; Dossier opens PDFs).
    # 40A: CrystalDiskInfo's own settings, captured in the VM 2 Dec 2026 (Theme Dark, Calibri; portable: beside the exe).
    # NON-FATAL: a build without the file or without CrystalDiskInfo goes on.
    if ($placed['crystaldiskinfo']) {
        $cdiIni = Join-Path $src.Theming 'crystaldiskinfo\DiskInfo.ini'
        if (Test-Path -LiteralPath $cdiIni) {
            if (-not $Plan) { try { Copy-Item -LiteralPath $cdiIni -Destination (Join-Path $pf 'CrystalDiskInfo') -Force } catch { Add-IbNote ('CrystalDiskInfo settings NOT COPIED: ' + $_.Exception.Message) } }
            Write-Log '   CrystalDiskInfo: DiskInfo.ini (dark theme, Calibri)'
        }
        # 2 Dec A: own theme "Ianitor" = the Dark theme's pictures + theme.ini with readable ButtonText (Dark has black
        # button text on our dark button face). Only when it is made does DiskInfo.ini switch to it; else Dark stays.
        $cdiThemeIni = Join-Path $src.Theming 'crystaldiskinfo\theme-ianitor.ini'
        $cdiDark = Join-Path $pf 'CrystalDiskInfo\CdiResource\themes\Dark'
        if ((Test-Path -LiteralPath $cdiThemeIni) -and -not $Plan) {
            try {
                if (-not (Test-Path -LiteralPath $cdiDark)) { throw 'no CdiResource\themes\Dark in the placed CrystalDiskInfo' }
                $cdiOwn = Join-Path $pf 'CrystalDiskInfo\CdiResource\themes\Ianitor'
                New-Item -ItemType Directory -Force -Path $cdiOwn | Out-Null
                Copy-Item -Path (Join-Path $cdiDark '*') -Destination $cdiOwn -Force
                Get-Content -LiteralPath $cdiThemeIni | Set-Content -LiteralPath (Join-Path $cdiOwn 'theme.ini') -Encoding ASCII
                $cdiShip = Join-Path $pf 'CrystalDiskInfo\DiskInfo.ini'
                if (Test-Path -LiteralPath $cdiShip) {
                    (Get-Content -LiteralPath $cdiShip) -replace '^Theme=.*$', 'Theme="Ianitor"' | Set-Content -LiteralPath $cdiShip -Encoding ASCII
                }
                Write-Log '   CrystalDiskInfo: own theme Ianitor (Dark + readable button text)'
            } catch { Write-Log ('   CrystalDiskInfo theme Ianitor NOT made (Dark stays): ' + $_.Exception.Message) }
        }
    }
    # 2480A (9 Dec 2026): WinDirStat's settings beside it. An INI there makes it portable (settings in that file, never the
    # registry); it holds dark mode, no elevation prompt (the PE runs as administrator) and every delete question on.
    # NON-FATAL: without the file WinDirStat runs with its own defaults (which ask before deleting too).
    if ($placed['windirstat']) {
        $wdsIni = Join-Path $src.Theming 'windirstat\WinDirStat.ini'
        if (Test-Path -LiteralPath $wdsIni) {
            if (-not $Plan) { try { Copy-Item -LiteralPath $wdsIni -Destination (Join-Path $pf 'WinDirStat') -Force } catch { Add-IbNote ('WinDirStat settings NOT COPIED: ' + $_.Exception.Message) } }
            Write-Log '   WinDirStat: WinDirStat.ini (portable, dark, every delete question on)'
        } else { Add-IbNote ('WinDirStat settings were not found (' + $wdsIni + '); it runs with its own defaults.') }
    }
    # 2506-2515 (9 Dec 2026): vigil.exe is the program only; the Apache-2.0 licence and the third-party notices of
    # Spoke-Vigil (the registry reader it is built with) go beside it. NON-FATAL.
    if ($placed['vigil']) {
        foreach ($vf in @('LICENSE.txt', 'THIRD-PARTY-NOTICES.md')) {
            $vSrc = Join-Path $src.Theming ('vigil\' + $vf)
            if (Test-Path -LiteralPath $vSrc) {
                if (-not $Plan) { try { Copy-Item -LiteralPath $vSrc -Destination (Join-Path $pf 'Vigil') -Force } catch { Add-IbNote ('Vigil ' + $vf + ' NOT COPIED: ' + $_.Exception.Message) } }
                Write-Log ('   Vigil: ' + $vf + ' beside it')
            } else { Add-IbNote ('Missing: Vigil''s ' + $vf + ' (' + $vSrc + '). Add it before you give this stick to someone.') }
        }
    }
    # 2486A (9 Dec 2026): gdu's release zip holds the program only; its MIT licence goes beside it. NON-FATAL.
    if ($placed['gdu']) {
        $gduLic = Join-Path $src.Theming 'gdu\LICENSE.md'
        if (Test-Path -LiteralPath $gduLic) {
            if (-not $Plan) { try { Copy-Item -LiteralPath $gduLic -Destination (Join-Path $pf 'gdu') -Force } catch { Add-IbNote ('gdu licence NOT COPIED: ' + $_.Exception.Message) } }
            Write-Log '   gdu: LICENSE.md (MIT) beside it'
        } else { Add-IbNote ('Missing: gdu''s licence (' + $gduLic + '). Add it before you give this stick to someone.') }
    }

    Step $false 'Adding the desktop, the own tools and the menus'
    $prof = Join-Path $sys32 'config\systemprofile'
    # Roda 439A (2 Dec 2026): settings in Local\Roda, the Programs menu in Roaming\Roda\AppConfig.xml
    $local = Join-Path $prof 'AppData\Local\Roda'
    $web = Join-Path $mount 'Windows\Web\Ianitor'
    if (-not $Plan) { New-Item -ItemType Directory -Force -Path $local, (Join-Path $prof 'AppData\Roaming\Roda'), (Join-Path $prof 'Desktop'), $web | Out-Null }
    foreach ($f in @('background.png', 'background-2560.png', 'background-light.png', 'background-light-2560.png', 'ianitor.ico')) {   # light: 858B
        $p = Join-Path $src.Art $f
        if (-not (Test-Path -LiteralPath $p)) { throw ('missing ' + $p) }
        if (-not $Plan) { Copy-Item -LiteralPath $p -Destination $web -Force }
    }
    if (-not $Plan) { Copy-Item -LiteralPath (Join-Path $src.Art 'background.png') -Destination (Join-Path $web 'desktop.png') -Force }
    # Calibri: not in Windows PE; taken from the Windows image at build time (never shipped by us)
    if (-not $Plan) {
        foreach ($f in @('calibri.ttf', 'calibrib.ttf')) {
            # Copy-IbImageFile reads a folder source (this PC's Windows) in place and an image through 7-Zip
            if (-not (Copy-IbImageFile $seven $image $index ('Windows' + $bs + 'Fonts' + $bs + $f) $web)) { throw ($f + ' is not in the Windows ' + $(if ($thisPc) { 'of this PC' } else { 'image' })) }
        }
    }
    Write-Log ('   background, icon, Calibri (from ' + $(if ($thisPc) { 'this PC' + [char]39 + 's Windows' } else { 'the Windows image' }) + ')')
    # Calibri as a SYSTEM font too (Build-TestPe 3g, 1 Dec 2026): the shell theme's font is Calibri, and WinPE has neither
    # Calibri nor Arial (WPF's last resort), so the keyboard list's search box made WPF FailFast (a shell crash dump, 1768).
    # The theme names fallbacks (Segoe UI, Tahoma); this makes Calibri itself available. NEW, so NON-FATAL.
    try {
        $fonts = @(@('calibri.ttf', 'Calibri (TrueType)'), @('calibrib.ttf', 'Calibri Bold (TrueType)'))
        if (-not $Plan) { foreach ($fo in $fonts) { Copy-Item -LiteralPath (Join-Path $web $fo[0]) -Destination (Join-Path $mount ('Windows\Fonts\' + $fo[0])) -Force } }
        Use-IbHive 'IANITOR_FONT' (Join-Path $sys32 'config\SOFTWARE') {
            foreach ($fo in $fonts) {
                if ((Invoke-IbReg @('add', ('HKLM' + $bs + 'IANITOR_FONT\Microsoft\Windows NT\CurrentVersion\Fonts'), '/v', $fo[1], '/t', 'REG_SZ', '/d', $fo[0], '/f')) -ne 0) { throw ('reg add of the font entry ' + $fo[1] + ' failed') }
            }
        }
        Write-Log '   fonts: calibri.ttf + calibrib.ttf in Windows\Fonts and registered (the shell theme font)'
    } catch { Add-IbNote ('Left out: Calibri as a system font; the desktop uses a plain font instead (' + $_.Exception.Message + ').') }
    $banner = Join-Path $src.OwnTools 'ianitor_train_pusher.png'
    if ((Test-Path -LiteralPath $banner) -and -not $Plan) { Copy-Item -LiteralPath $banner -Destination $web -Force }
    $own = @('IanitorTheme.ps1', 'IanitorCommon.ps1', 'ianitor-keyfinder.ps1', 'ianitor-minidump.ps1',
             'ianitor-disks-hardware.ps1', 'IanitorDisks.ps1', 'IanitorProbe.ps1', 'IanitorHealth.ps1', 'IanitorSensors.ps1',
             'ianitor-diskman.ps1', 'ianitor-health.ps1', 'ianitor-sensors.ps1', 'ianitor-bootfix.ps1', 'ianitor-aboutpe.ps1',
             'ianitor-docs.ps1', 'ianitor-changelog.ps1', 'ianitor-contact.ps1', 'ianitor-accountunlock.ps1',
             'ianitor-winrepair.ps1', 'ianitor-logs.ps1', 'ianitor-bitlocker.ps1', 'ianitor-install.ps1')
    foreach ($f in $own) { [void](Test-IbScript (Join-Path $src.OwnTools $f)); if (-not $Plan) { Copy-Item -LiteralPath (Join-Path $src.OwnTools $f) -Destination $web -Force } }
    [void](Test-IbScript (Join-Path $src.Samreset 'samreset.ps1')); if (-not $Plan) { Copy-Item -LiteralPath (Join-Path $src.Samreset 'samreset.ps1') -Destination $web -Force }
    foreach ($f in @('ianitor-footgun.ps1', 'IanitorWipe.ps1', 'IanitorWipeWorker.ps1')) { [void](Test-IbScript (Join-Path $src.Footgun $f)); if (-not $Plan) { Copy-Item -LiteralPath (Join-Path $src.Footgun $f) -Destination $web -Force } }
    Write-Log ('   own tools: ' + ($own.Count + 4) + ' files (with samreset and Viper), all ASCII and parsing')
    # own helper scripts that newer tools use (IanitorStorage.ps1, 2 Dec 2026): copied when they are there and parse.
    # NON-FATAL and quiet when absent (an older checkout has no such file).
    # (App Transfer's engine, once Licence mover's app mover, is a new tool below; its table, ianitor-apps.json, just below)
    foreach ($f in @('IanitorLive.ps1', 'IanitorStorageStandIn.ps1', 'IanitorRegLoad.ps1', 'IanitorStorage.ps1', 'IanitorPartBackup.ps1', 'IanitorDiskShared.ps1', 'IanitorDiskCard.ps1', 'IanitorChkdsk.ps1')) {   # + Disks' partition-table backup (536A), the shared disk parts (1421A), the live-system test (2607A2), the Storage stand-in (2600B), the hive loader (2603A)
        $p = Join-Path $src.OwnTools $f
        if (-not (Test-Path -LiteralPath $p)) { continue }
        try { [void](Test-IbScript $p); if (-not $Plan) { Copy-Item -LiteralPath $p -Destination $web -Force }; Write-Log ('   own helper: ' + $f) }
        catch { Add-IbNote ($f + ' NOT IN THIS BUILD: ' + $_.Exception.Message) }
    }
    # App Transfer's table (24C, 1185A): data, not a script; App Transfer matches nothing without it (and says so)
    $amTable = Join-Path $src.OwnTools 'ianitor-apps.json'
    if (Test-Path -LiteralPath $amTable) {
        try { $null = Get-Content -LiteralPath $amTable -Raw | ConvertFrom-Json; if (-not $Plan) { Copy-Item -LiteralPath $amTable -Destination $web -Force }; Write-Log '   own helper: ianitor-apps.json (App Transfer''s table)' }
        catch { Add-IbNote ('ianitor-apps.json NOT IN THIS BUILD: ' + $_.Exception.Message) }
    }
    # the four new tools (212A, 1 Dec 2026): PEroxide dejunker, Virus scan (ClamAV), the detailed sensors (LibreHW)
    # and the Startup doctor. Never run against a real image yet, so NON-FATAL: a file that is missing or does not parse
    # stays out, and its menu entry and panel tile with it (the panel shows a tile only when its script is there).
    $newIn = @{}
    foreach ($f in @('IanitorLhm.ps1', 'IanitorQuarantine.ps1', 'ianitor-peroxide.ps1', 'ianitor-virusscan.ps1',
                     'ianitor-startupdoctor.ps1', 'IanitorStartupScan.ps1', 'IanitorHive.ps1',
                     'ianitor-hardware.ps1', 'IanitorHardware.ps1',      # + the Hardware tool (201A, 2 Dec 2026)
                     'IanitorUefiVars.ps1',      # read-only UEFI variables: Hardware's Secure Boot check (730A)
                     'IanitorEfiBoot.ps1', 'IanitorUefiWrite.ps1',      # Boot repair's firmware boot entries (550C)
                     'ianitor-fakecheck.ps1', 'IanitorFakeCheck.ps1', 'IanitorFakeCheckWorker.ps1',   # Litmus (fake drive check) (800A)
                     'ianitor-unformat.ps1',      # Salvage (recover formatted disk) (808A); its engine is a stick part (recuperabit)
                     'ianitor-testdisk.ps1', 'IanitorTestDisk.ps1',   # TestDisk-I, our window over TestDisk (1390-1398)
                     'ianitor-photorec.ps1', 'IanitorPhotoRec.ps1',   # PhotoRec-I (1430B, 1435-1439); its engine is shared with Salvage (recover formatted disk) (1439A)
                     'ianitor-effigi.ps1', 'IanitorEffigi.ps1', 'IanitorEffigiFormats.ps1', 'IanitorEffigiWorker.ps1',   # Effigi, Copy to a new disk (504)
                     'ianitor-apptransfer.ps1', 'IanitorAppTransfer.ps1',   # App Transfer, the programs list for W11PPI (1185A)
                     'ianitor-diskspace.ps1', 'IanitorDiskSpace.ps1',   # Disk space, our map over gdu (2480 mockup B/D, 2486A)
                     'ianitor-vigil.ps1', 'IanitorVigil.ps1')) {   # Vigil, our window over vigil.exe (Spoke-Vigil, 2506-2515)
        try {
            $p = Join-Path $src.OwnTools $f
            [void](Test-IbScript $p)
            if (-not $Plan) { Copy-Item -LiteralPath $p -Destination $web -Force }
            $newIn[$f] = $true
        } catch { Add-IbNote ($f + ' NOT IN THIS BUILD: ' + $_.Exception.Message) }
    }
    # Effigi's copy tools (card 504): exactly the files pinned in tools-manifest.json ("pin": name -> SHA-256), from the
    # local ianitor-tools build (ToolPaths 'effigi-tools'), into X:\Windows\Web\Ianitor\effigi, licences beside them.
    # A missing or changed file leaves Effigi out (tile and menu entry too). NON-FATAL.
    $effigiTools = $false
    try {
        $et = Get-IbTool 'effigi-tools'
        if ($et -and $tools['effigi-tools']) {
            $etFrom = $tools['effigi-tools']; $etTo = Join-Path $web 'effigi'
            $pins = $et.pin
            $bad = @(Get-IbPinProblems $etFrom $pins)
            if ($bad.Count) { throw ('not the pinned files in ' + $etFrom + ': ' + ($bad -join '; ')) }
            if (-not $Plan) {
                New-Item -ItemType Directory -Force -Path $etTo | Out-Null
                foreach ($n in @($pins.Keys)) { Copy-Item -LiteralPath (Join-Path $etFrom $n) -Destination $etTo -Force }
                # a local ianitor-tools build keeps its own licences beside bin; they go in first when they are there
                $lic = Join-Path (Split-Path -Parent $etFrom) 'licenses'
                if (Test-Path -LiteralPath $lic) { Copy-IbTree $lic (Join-Path $etTo 'licenses') @() }
            }
            # 1316A + 6 Dec 2026: the repo's effigi\licenses holds the whole set (every licence text of the shipped files,
            # SOURCE.txt, the notices of what sgdisk64 has built in), so a build from the download has them too
            $repoLic = Join-Path $S.RepoRoot 'effigi\licenses'
            if (-not (Test-Path -LiteralPath (Join-Path $repoLic 'ddrescue-GPL.txt'))) { Add-IbNote ('Missing: the licence files for Copy to a new disk (' + $repoLic + '). Add them before you give this stick to someone.') }
            Copy-IbTree $repoLic (Join-Path $etTo 'licenses') @('/XD', 'qemu')
            $effigiTools = $true
            Write-Log ('   Effigi copy tools: ' + @($pins.Keys).Count + ' pinned files from ' + $etFrom + ' to X:\Windows\Web\Ianitor\effigi, every SHA-256 checked')
        } else { Write-Log '   Effigi copy tools: not in this build (no local ianitor-tools folder); Copy to a new disk is left out' }
    } catch { Add-IbNote ('Left out: Copy to a new disk (' + $_.Exception.Message + ').') }
    # Effigi's image converter (1357A): qemu-img and its DLLs, exactly the pinned files (ToolPaths 'effigi-qemu'), into
    # X:\Windows\Web\Ianitor\effigi\qemu, a folder of its own (MinGW DLLs, never beside the MSYS2 ones above), licences
    # beside them. Missing or changed: only the converter is left out. NON-FATAL.
    try {
        $eq = Get-IbTool 'effigi-qemu'
        if ($effigiTools -and $eq -and $tools['effigi-qemu']) {
            $eqFrom = $tools['effigi-qemu']; $eqTo = Join-Path $web 'effigi\qemu'
            $bad = @(Get-IbPinProblems $eqFrom $eq.pin)
            if ($bad.Count) { throw ('not the pinned files in ' + $eqFrom + ': ' + ($bad -join '; ')) }
            if (-not $Plan) {
                New-Item -ItemType Directory -Force -Path $eqTo | Out-Null
                foreach ($n in @($eq.pin.Keys)) { Copy-Item -LiteralPath (Join-Path $eqFrom $n) -Destination $eqTo -Force }
                # a local build's licences beside bin first; then the repo's effigi\licenses\qemu (6 Dec 2026: every
                # licence text of qemu-img and its 31 DLLs, so a build from the download has them too)
                $lic = Join-Path (Split-Path -Parent $eqFrom) 'licenses'
                if (Test-Path -LiteralPath $lic) { Copy-IbTree $lic (Join-Path $eqTo 'licenses') @() }
                $repoLic = Join-Path $S.RepoRoot 'effigi\licenses\qemu'
                if (Test-Path -LiteralPath $repoLic) { Copy-IbTree $repoLic (Join-Path $eqTo 'licenses') @() }
                elseif (-not (Test-Path -LiteralPath $lic)) { Add-IbNote ('Missing: the licence files for the image converter (qemu-img), not found in ' + $repoLic + '. Add them before you give this stick to someone.') }
            }
            Write-Log ('   Effigi image converter: ' + @($eq.pin.Keys).Count + ' pinned files from ' + $eqFrom + ' to X:\Windows\Web\Ianitor\effigi\qemu, every SHA-256 checked')
        } else { Write-Log '   Effigi image converter (qemu-img): not in this build' }
    } catch { Add-IbNote ('Left out: the image converter for Copy to a new disk (' + $_.Exception.Message + ').') }
    # Effigi's E01 programs (9 Dec 2026): ewfacquire, ewfexport, ewfverify and ewfinfo, our own build of libewf, exactly
    # the pinned files (ToolPaths 'effigi-ewf'), into X:\Windows\Web\Ianitor\effigi beside ddrescue (they are MSYS2
    # programs and share its msys-2.0.dll). Their licences are in the repo's effigi\licenses\libewf, copied above.
    # Missing or changed: only E01 and Ex01 are left out (Effigi says so when one is picked). NON-FATAL; this step has
    # not run against a real image yet.
    try {
        $ee = Get-IbTool 'effigi-ewf'
        if ($effigiTools -and $ee -and $tools['effigi-ewf']) {
            $eeFrom = $tools['effigi-ewf']; $eeTo = Join-Path $web 'effigi'
            $bad = @(Get-IbPinProblems $eeFrom $ee.pin)
            if ($bad.Count) { throw ('not the pinned files in ' + $eeFrom + ': ' + ($bad -join '; ')) }
            if (-not $Plan) {
                New-Item -ItemType Directory -Force -Path $eeTo | Out-Null
                foreach ($n in @($ee.pin.Keys)) { Copy-Item -LiteralPath (Join-Path $eeFrom $n) -Destination $eeTo -Force }
            }
            Write-Log ('   Effigi E01 programs: ' + @($ee.pin.Keys).Count + ' pinned files from ' + $eeFrom + ' to X:\Windows\Web\Ianitor\effigi, every SHA-256 checked')
        } else { Write-Log '   Effigi E01 programs (libewf): not in this build' }
    } catch { Add-IbNote ('Left out: E01 and Ex01 files in Copy to a new disk (' + $_.Exception.Message + ').') }
    # Effigi's compressed raw programs (2548A, 9 Dec 2026): zstd.exe and xz.exe, the authors' own Windows builds, exactly
    # the pinned files (ToolPaths 'effigi-pack'), into X:\Windows\Web\Ianitor\effigi\pack, where Effigi looks for them.
    # Their licences are in the repo's effigi\licenses\pack, copied with the other Effigi licences. Missing or changed:
    # only .xz and .zst are left out (Effigi greys them out with the reason; gzip needs no program). NON-FATAL; this step
    # has not run against a real image yet.
    try {
        $ep = Get-IbTool 'effigi-pack'
        if ($effigiTools -and $ep -and $tools['effigi-pack']) {
            $epFrom = $tools['effigi-pack']; $epTo = Join-Path $web 'effigi\pack'
            $bad = @(Get-IbPinProblems $epFrom $ep.pin)
            if ($bad.Count) { throw ('not the pinned files in ' + $epFrom + ': ' + ($bad -join '; ')) }
            if (-not $Plan) {
                New-Item -ItemType Directory -Force -Path $epTo | Out-Null
                foreach ($n in @($ep.pin.Keys)) { Copy-Item -LiteralPath (Join-Path $epFrom $n) -Destination $epTo -Force }
            }
            Write-Log ('   Effigi zstd and xz: ' + @($ep.pin.Keys).Count + ' pinned files from ' + $epFrom + ' to X:\Windows\Web\Ianitor\effigi\pack, every SHA-256 checked')
        } else { Write-Log '   Effigi zstd and xz: not in this build' }
    } catch { Add-IbNote ('Left out: .xz and .zst images in Copy to a new disk (' + $_.Exception.Message + ').') }
    # Effigi's Macrium Reflect X reader (2544A, 10 Dec 2026): img_to_vhdx.exe, Macrium's own program built from its source,
    # exactly the pinned file (ToolPaths 'effigi-macrium'), into X:\Windows\Web\Ianitor\effigi\macrium, where Effigi looks
    # for it. Its licences are in the repo's effigi\licenses\macrium. Missing or changed: only .mrimgx images are left out
    # (Effigi says why). NON-FATAL; this step has not run against a real image yet.
    try {
        $em = Get-IbTool 'effigi-macrium'
        if ($effigiTools -and $em -and $tools['effigi-macrium']) {
            $emFrom = $tools['effigi-macrium']; $emTo = Join-Path $web 'effigi\macrium'
            $bad = @(Get-IbPinProblems $emFrom $em.pin)
            if ($bad.Count) { throw ('not the pinned file in ' + $emFrom + ': ' + ($bad -join '; ')) }
            if (-not $Plan) {
                New-Item -ItemType Directory -Force -Path $emTo | Out-Null
                foreach ($n in @($em.pin.Keys)) { Copy-Item -LiteralPath (Join-Path $emFrom $n) -Destination $emTo -Force }
            }
            Write-Log ('   Effigi Macrium reader: ' + @($em.pin.Keys).Count + ' pinned file from ' + $emFrom + ' to X:\Windows\Web\Ianitor\effigi\macrium, SHA-256 checked')
        } else { Write-Log '   Effigi Macrium reader: not in this build' }
    } catch { Add-IbNote ('Left out: Macrium Reflect X images (.mrimgx) in Copy to a new disk (' + $_.Exception.Message + ').') }
    # a tool's own icon (1 Dec 2026, 300): <script name>.ico beside its script (owntools, footgun); the panel tile and the
    # Programs entry use it. Every .ico that lies beside a script the build copied goes in. NON-FATAL: without it the
    # tool keeps the Ianitor doorway.
    # Every owntools\*.ico goes in, also one with no script beside it (ianitor-memtest.ico: the panel's memory test tile).
    $icoFrom = New-Object System.Collections.Generic.List[string]
    foreach ($d in @($src.OwnTools, $src.Footgun)) {
        foreach ($i in @(Get-ChildItem -LiteralPath $d -Filter '*.ico' -File -ErrorAction SilentlyContinue)) { if (-not $icoFrom.Contains($i.FullName)) { $icoFrom.Add($i.FullName) } }
    }
    foreach ($ic in $icoFrom) {
        try { if (-not $Plan) { Copy-Item -LiteralPath $ic -Destination $web -Force }; Write-Log ('   own icon: ' + (Split-Path $ic -Leaf)) }
        catch { Add-IbNote ('OWN ICON NOT IN THIS BUILD (' + $ic + '): ' + $_.Exception.Message) }
    }
    # the Contact page's QR code (911, 27B; 3 Dec 2026): a copy of erlbon-brand\contact\erlbon-contact-qr-128.png (the
    # brand repo is the master; never edit it here). NON-FATAL: without it the Contact page shows the text only.
    $qr = Join-Path $src.OwnTools 'erlbon-contact-qr-128.png'
    if (Test-Path -LiteralPath $qr) {
        try { if (-not $Plan) { Copy-Item -LiteralPath $qr -Destination $web -Force }; Write-Log '   Contact QR code: erlbon-contact-qr-128.png' }
        catch { Add-IbNote ('The QR code for the Contact page was not copied (' + $_.Exception.Message + '). The page shows the address only.') }
    }
    $newTool = @{
        peroxide = [bool]$newIn['ianitor-peroxide.ps1']
        virusscan = [bool]($newIn['ianitor-virusscan.ps1'] -and $newIn['IanitorQuarantine.ps1'])
        startupdoctor = [bool]($newIn['ianitor-startupdoctor.ps1'] -and $newIn['IanitorStartupScan.ps1'] -and $newIn['IanitorHive.ps1'] -and $newIn['IanitorQuarantine.ps1'])
        hardware = [bool]($newIn['ianitor-hardware.ps1'] -and $newIn['IanitorHardware.ps1'] -and $newIn['IanitorLhm.ps1'])
        # Fake drive check (800A): window + engine + worker; it also needs Viper's IanitorWipe.ps1 (copied above)
        fakecheck = [bool]($newIn['ianitor-fakecheck.ps1'] -and $newIn['IanitorFakeCheck.ps1'] -and $newIn['IanitorFakeCheckWorker.ps1'])
        # Recover formatted disk (808A): the window here; the worker + RecuperaBit go on the stick (needs PEroxide's Python)
        unformat = [bool]($newIn['ianitor-unformat.ps1'] -and (Test-Path -LiteralPath (Join-Path $S.RepoRoot 'recuperabit\ianitor_unformat.py')))
        # Effigi (504): window + engine + worker + the pinned copy tools (IanitorPartBackup / IanitorProbe are helpers above)
        effigi = [bool]($newIn['ianitor-effigi.ps1'] -and $newIn['IanitorEffigi.ps1'] -and $newIn['IanitorEffigiFormats.ps1'] -and $newIn['IanitorEffigiWorker.ps1'] -and $effigiTools)
        # App Transfer (1185A): window + engine. 2446: it loads the offline hives through IanitorCommon (reg load), never IanitorHive.ps1
        apptransfer = [bool]($newIn['ianitor-apptransfer.ps1'] -and $newIn['IanitorAppTransfer.ps1'])
        # Disk space (2480 mockup B/D, 2483A): window + engine; it reads with gdu, WinDirStat one button away, so at
        # least one of the two must be in this build
        diskspace = [bool]($newIn['ianitor-diskspace.ps1'] -and $newIn['IanitorDiskSpace.ps1'] -and ($placed['gdu'] -or $placed['windirstat']))
        # Vigil (2506-2515): window + engine, and vigil.exe itself placed in the PE (no vigil.exe: no tile)
        vigil = [bool]($newIn['ianitor-vigil.ps1'] -and $newIn['IanitorVigil.ps1'] -and $placed['vigil'])
    }
    if (-not $newTool.vigil -and -not $Plan) {
        Remove-Item -LiteralPath (Join-Path $web 'ianitor-vigil.ps1') -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath (Join-Path $web 'IanitorVigil.ps1') -Force -ErrorAction SilentlyContinue
    }
    if (-not $newTool.diskspace -and -not $Plan) { Remove-Item -LiteralPath (Join-Path $web 'ianitor-diskspace.ps1') -Force -ErrorAction SilentlyContinue }
    if (-not $newTool.apptransfer -and -not $Plan) { Remove-Item -LiteralPath (Join-Path $web 'ianitor-apptransfer.ps1') -Force -ErrorAction SilentlyContinue }
    # TestDisk-I (1398A): our window drives the unchanged TestDisk, so it needs TestDisk itself and the table backup helper;
    # without our window the panel and the menu keep the bare TestDisk console
    $newTool.testdisk = [bool]($newIn['ianitor-testdisk.ps1'] -and $newIn['IanitorTestDisk.ps1'] -and $placed['testdisk'] -and
                               (Test-Path -LiteralPath (Join-Path $src.OwnTools 'IanitorPartBackup.ps1')))
    if (-not $newTool.testdisk -and -not $Plan) { Remove-Item -LiteralPath (Join-Path $web 'ianitor-testdisk.ps1') -Force -ErrorAction SilentlyContinue }
    # PhotoRec-I: the same, over PhotoRec from the same TestDisk folder; without it the bare console PhotoRec (1430B)
    $newTool.photorec = [bool]($newIn['ianitor-photorec.ps1'] -and $newIn['IanitorPhotoRec.ps1'] -and $newIn['IanitorTestDisk.ps1'] -and $placed['testdisk'])
    if (-not $newTool.photorec -and -not $Plan) { Remove-Item -LiteralPath (Join-Path $web 'ianitor-photorec.ps1') -Force -ErrorAction SilentlyContinue }
    if (-not $newTool.effigi -and -not $Plan) { Remove-Item -LiteralPath (Join-Path $web 'ianitor-effigi.ps1') -Force -ErrorAction SilentlyContinue }
    if (-not $newTool.unformat -and -not $Plan) { Remove-Item -LiteralPath (Join-Path $web 'ianitor-unformat.ps1') -Force -ErrorAction SilentlyContinue }
    if (-not $newTool.fakecheck -and -not $Plan) { Remove-Item -LiteralPath (Join-Path $web 'ianitor-fakecheck.ps1') -Force -ErrorAction SilentlyContinue }
    if (-not $newTool.hardware -and -not $Plan) { Remove-Item -LiteralPath (Join-Path $web 'ianitor-hardware.ps1') -Force -ErrorAction SilentlyContinue }
    if (-not $newTool.virusscan -and -not $Plan) { Remove-Item -LiteralPath (Join-Path $web 'ianitor-virusscan.ps1') -Force -ErrorAction SilentlyContinue }
    if (-not $newTool.startupdoctor -and -not $Plan) { Remove-Item -LiteralPath (Join-Path $web 'ianitor-startupdoctor.ps1') -Force -ErrorAction SilentlyContinue }
    Write-Log ('   new tools: PEroxide dejunker ' + $newTool.peroxide + ', Virus scan ' + $newTool.virusscan + ', Startup doctor ' + $newTool.startupdoctor + ', Vigil ' + $newTool.vigil + ', Hardware ' + $newTool.hardware + ', sensor engine ' + [bool]$newIn['IanitorLhm.ps1'])
    # PowerShell 7 beside 5.1 (the PowerShell 7 side track, step 3; Erlend 7 Dec 2026, 2390B 2392A 2393A): pwsh 7 itself
    # is a stick part (manifest pwsh7, unticked by default). Its launcher ianitor-pwsh7.ps1 finds it on the stick and
    # opens its console; Programs, More: Consoles and the desktop get "PowerShell 7" only when the tool is in this build.
    # 5.1 stays the shell of the panel and every tool. NEW, so NON-FATAL.
    $newTool.pwsh7 = $false
    if ($tools.Contains('pwsh7')) {
        try {
            $p = Join-Path $src.OwnTools 'ianitor-pwsh7.ps1'
            [void](Test-IbScript $p)
            if (-not $Plan) {
                Copy-Item -LiteralPath $p -Destination $web -Force
                # pwsh.exe's own icon beside the launcher (ianitor-pwsh7.ico), so its entries look like PowerShell 7
                try {
                    Add-Type -AssemblyName System.Drawing
                    $ico = [System.Drawing.Icon]::ExtractAssociatedIcon((Join-Path $tools['pwsh7'] 'pwsh.exe'))
                    $fs = [System.IO.File]::Create((Join-Path $web 'ianitor-pwsh7.ico'))
                    try { $ico.Save($fs) } finally { $fs.Dispose(); $ico.Dispose() }
                } catch { Write-Log ('   PowerShell 7: its icon was not taken (' + $_.Exception.Message + '); its entries show the doorway') }
            }
            $newTool.pwsh7 = $true
            Write-Log '   PowerShell 7: launcher ianitor-pwsh7.ps1 (a console from <stick>\ianitorpe\pwsh7; 5.1 stays the default)'
        } catch { Add-IbNote ('Left out: the PowerShell 7 entries (' + $_.Exception.Message + '). PowerShell 7 itself is still on the stick, in \ianitorpe\pwsh7.') }
    }
    # LibreHardwareMonitorLib + the PawnIO installer (197A): flat into X:\Windows\Web\Ianitor\lhm, licences in lhm\licenses.
    # Nothing else: PawnIO installs itself at run time. Without them the Sensors tab keeps its ACPI view. NON-FATAL.
    try {
        if ($tools['lhm']) {
            $lhmFrom = $tools['lhm']
            $lhmLib = $(if (Test-Path -LiteralPath (Join-Path $lhmFrom 'lib')) { Join-Path $lhmFrom 'lib' } else { $lhmFrom })
            $lhmTo = Join-Path $web 'lhm'
            if ($Plan) {
                Write-Log ('   copy ' + $lhmLib + '\*.dll + PawnIO_setup.exe -> ' + $lhmTo)
                if ((Test-Path -LiteralPath $lhmFrom) -and -not (Test-Path -LiteralPath (Join-Path $lhmLib 'LibreHardwareMonitorLib.dll'))) { Add-IbNote ('Hardware sensors are incomplete: LibreHardwareMonitorLib.dll was not found in ' + $lhmLib + '. Check that you unpacked the whole download.') }
            }
            else {
                $dlls = @(Get-ChildItem -LiteralPath $lhmLib -Filter '*.dll' -File)
                if (-not (@($dlls | Where-Object { $_.Name -eq 'LibreHardwareMonitorLib.dll' }).Count)) { throw ('LibreHardwareMonitorLib.dll is not in ' + $lhmLib) }
                New-Item -ItemType Directory -Force -Path $lhmTo | Out-Null
                foreach ($d in $dlls) { Copy-Item -LiteralPath $d.FullName -Destination $lhmTo -Force }
                $pawn = Join-Path $lhmFrom 'PawnIO_setup.exe'
                if (Test-Path -LiteralPath $pawn) { Copy-Item -LiteralPath $pawn -Destination $lhmTo -Force }
                else { Add-IbNote ('Left out: sensor driver installer (file missing: ' + $pawn + ').') }
                Write-Log ('   detailed sensors: ' + $dlls.Count + ' DLLs to X:\Windows\Web\Ianitor\lhm')
            }
            Copy-IbTree (Join-Path $S.RepoRoot 'lhm\licenses') (Join-Path $lhmTo 'licenses') @()
        } else { Write-Log '   detailed sensors (LibreHardwareMonitorLib): not in this build; the Sensors tab keeps its ACPI view' }
    } catch { Add-IbNote ('Left out: hardware sensors (' + $_.Exception.Message + ').') }
    Save-IbText (Join-Path $sys32 'ianitor-build.txt') ((Format-IbBuildLine (Get-IbVersionLabel $S.RepoRoot) (Get-Date) $adk.PeVersion) + "`r`n")
    # 1706A (Erlend, 5 Dec 2026): a user build hides the planned tiles; the Developer switch ShowPlanned leaves this flag,
    # and the IanitorPE menu shows them (dimmed, marked "planned") only when it is there
    if ($showPlanned) { Save-IbText (Join-Path $sys32 'ianitor-showplanned.flag') "1`r`n"; Write-Log '   planned tiles: shown (developer build)' }
    else { Write-Log '   planned tiles: hidden' }
    $rodaSettings = [ordered]@{ IsFirstRun = $false; DesktopBackgroundType = 'cairoImageWallpaper'
        CairoBackgroundImagePath = 'X:\Windows\Web\Ianitor\desktop.png'; CairoBackgroundImageStyle = 3
        DesktopDirectory = 'X:\Windows\Web\Ianitor\Desktop'; EnableDynamicDesktop = $false
        DesktopLabelPosition = 1   # an INTEGER (a string broke the whole file, VM 28 Nov)
        EnableMenuExtraVolume = $false; EnableMenuExtraActionCenter = $false; EnableMenuExtraSearch = $false
        TimeFormat = 'ddd d MMM yyyy  HH:mm' }
    if ($haveTheme) { $rodaSettings['Theme'] = 'Ianitor' }   # a string: the theme file name without .xaml
    Save-IbText (Join-Path $local 'settings.json') ($rodaSettings | ConvertTo-Json -Compress)
    # the Programs menu, layout B (Erlend, 1 Dec 2026: "B"): the PANEL's groups. RodaPE splits a category name at
    # ": " into the section heading (one column each: Disks, Windows, Hardware, More) and the group heading. Each tool once,
    # in its first panel group; entries only for tools that are in this build; empty groups are left out.
    $psExe = 'X:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'
    # 290: Roda has no console, so "powershell -WindowStyle Hidden" drew a console and then hid it (a flash) for every
    # Programs entry and the doorway. A tiny .vbs run by wscript.exe (in the PE: WinPE-Scripting) starts PowerShell with
    # window style 0 instead. NON-FATAL: without it the entries keep the plain PowerShell line.
    $wsExe = 'X:\Windows\System32\wscript.exe'
    $runVbs = 'X:\Windows\Web\Ianitor\ianitor-run.vbs'
    $quiet = $false
    try {
        if (-not $Plan -and -not (Test-Path -LiteralPath (Join-Path $sys32 'wscript.exe'))) { throw 'wscript.exe is not in the image' }
        $vbs = @('Rem ianitor-run.vbs - written by Build-Ianitor.ps1 (290): starts a PowerShell script with no console window.',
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
        Write-CrlfFile (Join-Path $web 'ianitor-run.vbs') (($vbs -join "`r`n") + "`r`n")
        $quiet = $true
        Write-Log '   Programs entries and the doorway start through ianitor-run.vbs (no console flash)'
    } catch { Add-IbNote ('Left out: the quiet start; some tools may show a console window when started (' + $_.Exception.Message + ').') }
    function Get-IbOwnArgs([string]$Script) {
        # -> @(exe, arguments) for an own script, windowless when the launcher is in the build
        if ($quiet) { return , @($wsExe, ('//B //NoLogo "' + $runVbs + '" "' + $Script + '"')) }
        return , @($psExe, ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $Script + '"'))
    }
    function Own([string]$Label, [string]$File) { $x = Get-IbOwnArgs ('X:\Windows\Web\Ianitor\' + $File); return , @($Label, $x[0], $x[1]) }
    function Prog([string]$Id, [string]$Label, [string]$ExeArgs) {
        if (-not $placed[$Id]) { return $null }
        $t = Get-IbTool $Id
        return , @($Label, ('X:\Program Files\' + $t.pe.folder + $bs + $t.pe.exe), $ExeArgs)
    }
    $menuLnk = 'X:\Windows\Web\Ianitor\IanitorPE menu.lnk'
    $apps = [ordered]@{
        # Tile regroup (Erlend 3-4 Dec 2026, 1167-1209): the panel's three tabs and their groups, each tool once (1205A).
        # 225A: Disk Generalmajor and Sensors are two tools (the file names stay); 201A: the Hardware tool takes over from
        # Sensors; without it in the build, the Sensors window keeps its entry. 1207J: Disks -> Disk Generalmajor.
        'Disks: Check or change the disk' = @((Own 'Disk Generalmajor' 'ianitor-disks-hardware.ps1'),
                               # 2483A: Disk space after Disk Generalmajor, as on the panel; WinDirStat beside it (its button there)
                               $(if ($newTool.diskspace) { (Own 'Disk space' 'ianitor-diskspace.ps1') }),
                               (Prog 'windirstat' 'WinDirStat' ''),
                               (Prog 'crystaldiskinfo' 'CrystalDiskInfo' ''),
                               # 1210A/1211A: no Fake drive check entry; Disk Generalmajor opens it from a USB/SD disk
                               # 6 Dec 2026, Erlend "a": Partition Expert is gone; Disk Generalmajor does its jobs
                               # 1398A: "TestDisk-I" in plain text (the menu cannot draw the raised "i")
                               $(if ($newTool.testdisk) { (Own 'TestDisk-I' 'ianitor-testdisk.ps1') } else { (Prog 'testdisk' 'TestDisk' '') }),
                               (Own 'Viper (disk wiper)' 'ianitor-footgun.ps1'))   # 1209: "(disk wiper)" where the name stands alone
        'Disks: Get the files off it' = @((Prog 'dossier' 'Dossier' ''),
                               # 821A: Find files (RodaFind) after Dossier, as on the panel, when the RodaPE publish has it
                               $(if ($Plan -or (Test-Path -LiteralPath (Join-Path $rodaDir 'RodaFind.exe'))) { , @('Find files', 'X:\Program Files\Roda\RodaFind.exe', '') }),
                               $(if ($newTool.effigi) { (Own 'Effigi (copy to a new disk)' 'ianitor-effigi.ps1') }),   # 860; Effigi's name on its tile and menu (Erlend 4 Dec, A)
                               $(if ($newTool.unformat) { (Own 'Salvage (recover formatted disk)' 'ianitor-unformat.ps1') }),
                               # 1430B: our build has no QPhotoRec; "PhotoRec-I" (our window) or the bare console PhotoRec
                               $(if ($newTool.photorec) { (Own 'PhotoRec-I' 'ianitor-photorec.ps1') } elseif ($placed['testdisk']) { , @('PhotoRec', 'X:\Program Files\TestDisk\photorec_win.exe', '') }))
        'Windows: Make it start and clean it' = @((Own 'Boot repair' 'ianitor-bootfix.ps1'), (Own 'Windows repair' 'ianitor-winrepair.ps1'),
                               $(if ($newTool.startupdoctor) { (Own 'Startup doctor' 'ianitor-startupdoctor.ps1') }),
                               $(if ($newTool.vigil) { (Own 'Vigil' 'ianitor-vigil.ps1') }),
                               $(if ($newTool.virusscan) { (Own 'Virus scan' 'ianitor-virusscan.ps1') }),
                               $(if ($newTool.peroxide) { (Own 'PEroxide dejunker' 'ianitor-peroxide.ps1') }),
                               (Own 'Account unlock' 'ianitor-accountunlock.ps1'), @('Registry Editor', 'X:\Windows\regedit.exe'),
                               (Own 'Minidump reader' 'ianitor-minidump.ps1'), (Own 'Logs' 'ianitor-logs.ps1'))
        # 1184J: Rescue record -> Licence mover -> Licence transfer (Erlend 6 Dec 2026 23:39, to match App Transfer);
        # the IanitorPE menu entry opens the panel (Install Windows is there)
        'Windows: Put it on again' = @((Own 'Licence transfer' 'ianitor-keyfinder.ps1'),
                               $(if ($newTool.apptransfer) { (Own 'App Transfer' 'ianitor-apptransfer.ps1') }),
                               @('IanitorPE menu', $menuLnk))
        'Hardware' = @(, $(if ($newTool.hardware) { (Own 'Hardware' 'ianitor-hardware.ps1') } else { (Own 'Sensors' 'ianitor-sensors.ps1') }))
        # Programs menu only (1176B, 1188): Wi-Fi (and the network programs when they land), the consoles (42A), and
        # Dossier's OWN notepad (29 Nov: `dossier edit <file>`; a file that does not exist opens empty)
        'More: Internet' = @()
        'More: Files' = @(, (Prog 'dossier' 'Notepad (Dossier)' 'edit X:\untitled.txt'))
        # + PowerShell 7 from the stick when it is in the build (2393A, 7 Dec 2026)
        'More: Consoles' = @(@('Command Prompt', 'X:\Windows\System32\cmd.exe'), @('PowerShell', $psExe),
                             $(if ($newTool.pwsh7) { (Own 'PowerShell 7' 'ianitor-pwsh7.ps1') }))
        'About'            = @((Own 'What is this?' 'ianitor-aboutpe.ps1'), (Own 'Documentation' 'ianitor-docs.ps1'), (Own 'Changelog' 'ianitor-changelog.ps1'), (Own 'Contact' 'ianitor-contact.ps1'))
    }
    if (-not $noWifi) { $apps['More: Internet'] = @(, (Own 'Wi-Fi' 'ianitor-wifi.ps1')) }
    foreach ($c in @($apps.Keys)) { $apps[$c] = @($apps[$c] | Where-Object { $_ }) }
    foreach ($c in @($apps.Keys)) { if (@($apps[$c]).Count -eq 0) { $apps.Remove($c) } }
    # 302: the own tools in this build, by their menu names (for whats-on-this-stick.txt)
    # (PowerShell 7's launcher is ours, but the program is Microsoft's: it is listed under the other makers' programs)
    $inMenu = @(foreach ($c in @($apps.Keys)) { foreach ($a in $apps[$c]) { if (([string]$a[1] -match 'wscript\.exe$' -or [string]$a[2] -match 'Web\\Ianitor\\') -and $a[0] -ne 'PowerShell 7') { $a[0] } } })
    # (-Plan builds the same lists and files, writes the text files to <work>\plan\ and makes no shortcuts)
    $ws = $null; if (-not $Plan) { $ws = New-Object -ComObject WScript.Shell }
    $progDir = Join-Path $web 'Programs'; if ($ws) { New-Item -ItemType Directory -Force -Path $progDir | Out-Null }
    if ($true) {
        foreach ($c in @($apps.Keys)) {
            $list = @()
            foreach ($a in $apps[$c]) {
                if ($a.Count -ge 3 -and $a[2]) {
                    # Roda does not pass <Target> as arguments (VM 30 Nov): entries with arguments get a real .lnk
                    $base = ($a[0] -replace '[\\/:*?"<>|]', '').Trim()
                    if ($ws) {
                        $lnk = $ws.CreateShortcut((Join-Path $progDir ($base + '.lnk')))
                        $lnk.TargetPath = $a[1]; $lnk.Arguments = $a[2]; $lnk.WorkingDirectory = Split-Path $a[1]
                        if ($a[2] -match 'Web\\Ianitor\\([^\\"]+)\.ps1') {
                            # the tool's own icon when the build put one beside it (ianitor-footgun.ico), else the doorway
                            $ownIco = $Matches[1] + '.ico'
                            $lnk.IconLocation = $(if (Test-Path -LiteralPath (Join-Path $web $ownIco)) { 'X:\Windows\Web\Ianitor\' + $ownIco + ',0' } else { 'X:\Windows\Web\Ianitor\ianitor.ico,0' })
                            $lnk.WindowStyle = 7
                        } else { $lnk.IconLocation = ($a[1] + ',0') }
                        $lnk.Save()
                    }
                    $list += , @($a[0], ('X:\Windows\Web\Ianitor\Programs\' + $base + '.lnk'))
                } else { $list += , $a }
            }
            $apps[$c] = $list
        }
        # About is RodaPE's own top-level menu (about-menu.txt), so it leaves the Programs menu
        $aboutTxt = @('# RodaPE About menu (written by Build-Ianitor.ps1): Label|Target|Arguments')
        foreach ($a in $apps['About']) { $aboutTxt += ($a[0] + '|' + $a[1]) }
        Save-IbText (Join-Path $rodaDir 'about-menu.txt') (($aboutTxt -join "`r`n") + "`r`n")
        $apps.Remove('About')
        # the left-most top-bar button (Erlend, 1 Dec 2026, 173B: the doorway + "Ianitor") opens the system menu; RodaPE
        # puts the lines of system-menu.txt (same format) at its top
        Save-IbText (Join-Path $rodaDir 'system-menu.txt') ((@('# RodaPE system menu, top entries (written by Build-Ianitor.ps1): Label|Target|Arguments', ('IanitorPE menu|' + $menuLnk)) -join "`r`n") + "`r`n")
        $esc = { param($s) [Security.SecurityElement]::Escape($s) }
        $x = @('<CategoryList>')   # NO xml declaration: Roda takes ChildNodes[0] as the root (VM 28 Nov)
        foreach ($c in $apps.Keys) {
            $x += ('  <Category Name="' + (& $esc $c) + '" ShowInMenu="True" Type="0">')
            foreach ($a in $apps[$c]) { $x += ('    <Application AskAlwaysAdmin="False" AlwaysAdmin="False" AllowRunAsAdmin="False"><Name>' + (& $esc $a[0]) + '</Name><Path>' + (& $esc $a[1]) + '</Path><Target></Target></Application>') }
            $x += '  </Category>'
        }
        $x += '  <Category Name="Uncategorized" ShowInMenu="False" Type="2"></Category>'
        $x += '  <Category Name="Quick Launch" ShowInMenu="False" Type="3">', '  </Category>', '</CategoryList>'
        Save-IbText (Join-Path $prof 'AppData\Roaming\Roda\AppConfig.xml') (($x -join "`r`n") + "`r`n")
    }
    if ($ws) {
        # the desktop: Dossier, Command prompt, PowerShell + the IanitorPE menu doorway
        $webDesk = Join-Path $web 'Desktop'; New-Item -ItemType Directory -Force -Path $webDesk | Out-Null
        $desk = @(@('Command prompt', 'X:\Windows\System32\cmd.exe'), @('PowerShell', $psExe))
        if ($placed['dossier']) { $desk = @(, @('Dossier', 'X:\Program Files\Dossier\dossier.exe')) + $desk }
        # + PowerShell 7 from the stick (2393A): label, launcher, arguments, icon
        if ($newTool.pwsh7) {
            $p7 = Own 'PowerShell 7' 'ianitor-pwsh7.ps1'
            $p7Ico = $(if (Test-Path -LiteralPath (Join-Path $web 'ianitor-pwsh7.ico')) { 'X:\Windows\Web\Ianitor\ianitor-pwsh7.ico,0' } else { 'X:\Windows\Web\Ianitor\ianitor.ico,0' })
            $desk += , @($p7[0], $p7[1], $p7[2], $p7Ico)
        }
        # NOT $s: PowerShell names ignore case, so $s IS the settings $S (it wiped $S in every real build until 1 Dec
        # 2026: the ISO and stick steps then read nothing and were skipped, and the stick parts step failed)
        foreach ($dk in $desk) {
            foreach ($d in @((Join-Path $prof 'Desktop'), $webDesk)) {
                $lnk = $ws.CreateShortcut((Join-Path $d ($dk[0] + '.lnk'))); $lnk.TargetPath = $dk[1]; $lnk.WorkingDirectory = Split-Path $dk[1]
                if ($dk.Count -ge 4) { $lnk.Arguments = $dk[2]; $lnk.IconLocation = $dk[3]; $lnk.WindowStyle = 7 }
                $lnk.Save()
            }
        }
        foreach ($to in @((Join-Path $prof 'Desktop\IanitorPE menu.lnk'), (Join-Path $webDesk 'IanitorPE menu.lnk'), (Join-Path $web 'IanitorPE menu.lnk'))) {
            $mx = Get-IbOwnArgs 'X:\Windows\System32\ianitor-menu.ps1'
            $lnk = $ws.CreateShortcut($to); $lnk.TargetPath = $mx[0]
            $lnk.Arguments = $mx[1]
            $lnk.WorkingDirectory = 'X:\Windows\System32'; $lnk.IconLocation = 'X:\Windows\Web\Ianitor\ianitor.ico,0'; $lnk.WindowStyle = 7
            $lnk.Description = 'Show the IanitorPE menu'; $lnk.Save()
        }
    }
    Write-Log ('   menus: ' + (@($apps.Keys) -join ', ') + '; desktop: Dossier, Command prompt, PowerShell, ' + $(if ($newTool.pwsh7) { 'PowerShell 7, ' } else { '' }) + 'IanitorPE menu')
    # Files open in Dossier (Erlend, 3 Dec 2026, B): WinPE's own handlers are Microsoft Notepad and nothing for pictures.
    # Dossier writes its own keys (Dossier decisions 98A-105A, build 2026-12-03#01 on): the build runs the dossier.exe it
    # copies in, on this PC, as `dossier register <groups> --machine --default --exe <its X: path> --reg-file ... --root
    # HKEY_LOCAL_MACHINE\IANITOR_ASSOC` and imports that file into the image's SOFTWARE hive. Its groups: pictures
    # (`dossier view`), text incl. .inf and .ps1 (`dossier edit`), documents and spreadsheets (`dossier view`, the F3
    # viewer alone), and PDF (SumatraPDF is off the stick, 1402B; it had the PDFs until 6 Dec 2026). A Dossier
    # older than 2026-12-03#01 has no `register` (on it the word would start the window), so its build number is asked first;
    # an older one gets the pictures and text groups written here, as before. NEW, so NON-FATAL: without it the PE keeps its
    # own handlers.
    if ($placed['dossier']) {
        try {
            $q = [string][char]34
            $regEsc = { param($v) $v.Replace($bs, $bs + $bs).Replace($q, $bs + $q) }
            $peExe = { param($id) $t = Get-IbTool $id; 'X:\Program Files\' + $t.pe.folder + $bs + $t.pe.exe }
            $assoc = @()                        # groups written by hand below: an older Dossier's two
            $checked = @()                      # ProgIDs whose open command must be there after the import
            $dossierReg = $null
            if ($placed['dossier']) {
                $dExe = & $peExe 'dossier'
                $hostExe = Join-Path $tools['dossier'] (Get-IbTool 'dossier').pe.exe
                $dVer = ''
                if (-not $Plan) {
                    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'      # a native program's stderr is no error here
                    $dVer = (& $hostExe --version 2>$null | Out-String).Trim()
                    $ErrorActionPreference = $eap
                }
                if ($dVer -match 'build (\d{4}-\d\d-\d\d#\d\d)' -and [string]::CompareOrdinal($Matches[1], '2026-12-03#01') -ge 0) {
                    $groups = @('picture', 'text', 'document', 'sheet', 'pdf')
                    $dossierReg = Join-Path $work 'cache\dossier-register.reg'
                    New-Item -ItemType Directory -Force -Path (Split-Path $dossierReg) | Out-Null
                    Remove-Item -LiteralPath $dossierReg -Force -ErrorAction SilentlyContinue
                    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
                    $said = (& $hostExe register @groups --machine --default --exe $dExe --reg-file $dossierReg --root ('HKEY_LOCAL_MACHINE' + $bs + 'IANITOR_ASSOC') 2>&1 | Out-String)
                    $dRc = $LASTEXITCODE; $ErrorActionPreference = $eap
                    if ($dRc -ne 0 -or -not (Test-Path -LiteralPath $dossierReg)) { throw ('dossier register failed (' + $dRc + '): ' + $said.Trim()) }
                    $ids = @{ picture = 'Dossier.Picture'; text = 'Dossier.Text'; document = 'Dossier.Document'; sheet = 'Dossier.Sheet'; pdf = 'Dossier.PDF' }
                    $checked += @($groups | ForEach-Object { $ids[$_] })
                    foreach ($l in ($said.Trim() -split "`r?`n")) { if ($l) { Write-Log ('   ' + $l.Trim()) } }
                } elseif (-not $Plan) {
                    Write-Log ('   Dossier ' + $(if ($dVer) { $dVer } else { '(no version)' }) + ' is older than 2026-12-03#01 (no dossier register): its pictures and text written here')
                    $assoc += @{ Id = 'Dossier.Picture'; Name = 'Dossier Picture Viewer'; Exe = $dExe; Verb = 'view '
                                 Ext = @('.jpg', '.jpeg', '.png', '.gif', '.webp', '.bmp', '.tif', '.tiff', '.heic', '.svg') }
                    $assoc += @{ Id = 'Dossier.Text'; Name = 'Dossier Notepad'; Exe = $dExe; Verb = 'edit '
                                 Ext = @('.txt', '.md', '.log', '.ini', '.cfg', '.json', '.xml', '.yaml', '.yml', '.csv', '.inf', '.ps1') }
                }
            }
            $checked += @($assoc | ForEach-Object { $_.Id })
            $root = 'HKEY_LOCAL_MACHINE' + $bs + 'IANITOR_ASSOC' + $bs + 'Classes'
            $rl = @('Windows Registry Editor Version 5.00', '')
            foreach ($g in $assoc) {
                $k = $root + $bs + $g.Id
                $rl += ('[' + $k + ']'), ('@="' + $g.Name + '"'), ('"FriendlyTypeName"="' + $g.Name + '"'), ''
                $rl += ('[' + $k + $bs + 'DefaultIcon]'), ('@="' + (& $regEsc ($q + $g.Exe + $q + ',0')) + '"'), ''
                $rl += ('[' + $k + $bs + 'shell]'), '@="open"', ''
                $rl += ('[' + $k + $bs + 'shell' + $bs + 'open' + $bs + 'command]'), ('@="' + (& $regEsc ($q + $g.Exe + $q + ' ' + $g.Verb + $q + '%1' + $q)) + '"'), ''
                foreach ($e in $g.Ext) { $rl += ('[' + $root + $bs + $e + ']'), ('@="' + $g.Id + '"'), '' }
            }
            $assocReg = Join-Path $work 'cache\dossier-assoc.reg'
            New-Item -ItemType Directory -Force -Path (Split-Path $assocReg) | Out-Null
            [IO.File]::WriteAllText($assocReg, (($rl -join "`r`n") + "`r`n"), (New-Object System.Text.UnicodeEncoding($false, $true)))
            Use-IbHive 'IANITOR_ASSOC' (Join-Path $sys32 'config\SOFTWARE') {
                foreach ($f in @($dossierReg, $(if ($assoc.Count) { $assocReg })) | Where-Object { $_ }) {
                    if ((Invoke-IbReg @('import', $f)) -ne 0) { throw ('importing ' + $f + ' failed') }
                }
                foreach ($id in $checked) {
                    if ((Invoke-IbReg @('query', ('HKLM' + $bs + 'IANITOR_ASSOC\Classes\' + $id + '\shell\open\command'), '/ve')) -ne 0) { throw ('the ' + $id + ' open command is missing after the import') }
                }
            }
            foreach ($g in $assoc) { Write-Log ('   ' + $g.Name + ': ' + ($g.Ext -join ' ')) }
        } catch { Add-IbNote ('Text files open in Windows Notepad, not in Dossier (' + $_.Exception.Message + ').') }
    }

    Step $false 'Adding the start scripts and the time zone'
    # 256: ianitor-override.ps1 replaces PE scripts from any drive's \ianitorpe\override at boot. That is the developer
    # loop (Run-IanitorVm.ps1 -Override), so it is baked in only when the settings ask for it (Options.DevOverride,
    # the builder's Developer section); a user's build never runs it.
    $bootFiles = @('ianitor-menu.ps1', 'IanitorShellHost.ps1', 'IanitorKeyboard.ps1', 'ianitor-menu.cmd', 'ianitor-isotest.cmd', 'ianitor-dllprobe.ps1', 'ianitor-dllprobe.txt', 'ianitor-notae.ps1', 'ianitor-check.ps1')
    if ($devOverride) { $bootFiles += 'ianitor-override.ps1' }
    foreach ($f in $bootFiles) {
        Write-CrlfFile (Join-Path $sys32 $f) (Test-IbScript (Join-Path $src.Panel $f))
    }
    Write-CrlfFile (Join-Path $sys32 'w11ppi-start.cmd') (Test-IbScript $src.StartCmd)
    $ps = '%SYSTEMROOT%\System32\WindowsPowerShell\v1.0\powershell.exe'
    $wifiStep = $(if ($noWifi) { '' } else { $ps + ' -NoProfile -ExecutionPolicy Bypass -File %SYSTEMROOT%\System32\ianitor-wifi-up.ps1 >nul 2>&1 & ' })
    $ovStep = $(if ($devOverride) { $ps + ' -NoProfile -ExecutionPolicy Bypass -File %SYSTEMROOT%\System32\ianitor-override.ps1 >nul 2>&1 & ' } else { '' })
    Write-Log ('   boot overlay (\ianitorpe\override): ' + $(if ($devOverride) { 'ON (developer build)' } else { 'off' }))
    # 1838A/1840A: the test agent (ianitor-agent.ps1) names COM1 and answers a test round on the host over the VM's serial
    # cable. Only with Options.DevAgent (the builder's Developer section); a release build refuses it (above). It hands
    # itself to a hidden copy and returns at once. NEW, so NON-FATAL: without the script the line stays as before.
    $agStep = ''
    if ($devAgent) {
        try {
            Write-CrlfFile (Join-Path $sys32 'ianitor-agent.ps1') (Test-IbScript (Join-Path $src.Panel 'ianitor-agent.ps1'))
            $agStep = $ps + ' -NoProfile -ExecutionPolicy Bypass -File %SYSTEMROOT%\System32\ianitor-agent.ps1 >nul 2>&1 & '
            Write-Log '   test agent (COM1): ON (developer build)'
        } catch { Add-IbNote ('Left out: the test agent on COM1 (' + $_.Exception.Message + ').') }
    } else { Write-Log '   test agent (COM1): off' }
    # network log (2 Dec, Erlend A): after the Wi-Fi start; it hands its 90 s wait to a hidden copy and returns at once.
    # NEW, so NON-FATAL: without the script the line stays as before.
    $netStep = ''
    try {
        Write-CrlfFile (Join-Path $sys32 'ianitor-netlog.ps1') (Test-IbScript (Join-Path $src.Panel 'ianitor-netlog.ps1'))
        $netStep = $ps + ' -NoProfile -ExecutionPolicy Bypass -File %SYSTEMROOT%\System32\ianitor-netlog.ps1 >nul 2>&1 & '
        Write-Log '   network log: ianitor-netlog.ps1 after the Wi-Fi start (stick \ianitorpe\logs\network-*.txt)'
    } catch { Write-Log ('   network log NOT in this build: ' + $_.Exception.Message) }
    $bgLine = '%SYSTEMROOT%\System32\cmd.exe, /c title IanitorPE & ' + $ovStep + $agStep + $wifiStep + $netStep + $ps + ' -NoProfile -ExecutionPolicy Bypass -File %SYSTEMROOT%\System32\ianitor-notae.ps1 2>> X:\ianitor-notae-err.log'
    $menuLine = $ps + ', -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command "try { & X:\Windows\System32\ianitor-menu.ps1 -Boot } catch { } ; while ($true) { Start-Process -Wait X:\Windows\System32\cmd.exe ''/c X:\Windows\System32\ianitor-menu.cmd nobg'' }"'
    # Firewall OFF (Erlend, 1 Dec 2026, 174B): wpeinit sat 300 s on the mpssvc start. Two parts, both NEW, so NON-FATAL:
    # mpssvc Start = 4 in the SYSTEM hive (wpeinit starts it BEFORE it reads the answer file, so the answer file alone did
    # not help), and X:\Unattend.xml with EnableFirewall=false on the wpeinit line. Network stays on.
    try {
        Use-IbHive 'IANITOR_FW' (Join-Path $sys32 'config\SYSTEM') {
            $fwKey = 'HKLM' + $bs + 'IANITOR_FW\ControlSet001\Services\mpssvc'
            if ((Invoke-IbReg @('query', $fwKey, '/v', 'Start')) -ne 0) { throw 'no mpssvc service key in the image' }
            if ((Invoke-IbReg @('add', $fwKey, '/v', 'Start', '/t', 'REG_DWORD', '/d', '4', '/f')) -ne 0) { throw 'reg add mpssvc Start=4 failed' }
        }
        Write-Log '   firewall: mpssvc Start = 4 (disabled; 174B)'
    } catch { Add-IbNote ('Not set: the Windows firewall could not be switched off; it stays as it was (' + $_.Exception.Message + ').') }
    $wpeUnattend = ''
    try {
        $ua = @('<?xml version="1.0" encoding="utf-8"?>',
                '<unattend xmlns="urn:schemas-microsoft-com:unattend">',
                '  <settings pass="windowsPE">',
                '    <component name="Microsoft-Windows-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">',
                '      <EnableFirewall>false</EnableFirewall>',
                '      <EnableNetwork>true</EnableNetwork>',
                '    </component>',
                '  </settings>',
                '</unattend>')
        Write-CrlfFile (Join-Path $mount 'Unattend.xml') (($ua -join "`r`n") + "`r`n")
        $wpeUnattend = ' -unattend:X:\Unattend.xml'
        Write-Log '   firewall: X:\Unattend.xml EnableFirewall=false'
    } catch { Add-IbNote ('Not set: the start-up setting that turns the firewall off; the firewall stays on (' + $_.Exception.Message + ').') }
    # boot watch (1 Dec 2026, the blue hang): wpeinit runs under ianitor-bootwatch.ps1 (timestamped lines, wpeinit.log +
    # setupapi logs to <stick>\ianitorpe\logs\boot every 15 s, goes on after 180 s); "|| wpeinit" runs the plain wpeinit
    # if the watch cannot start it. NON-FATAL: any problem here keeps the plain wpeinit line.
    $wpeLine = '%SYSTEMROOT%\System32\wpeinit.exe' + $wpeUnattend
    try {
        Write-CrlfFile (Join-Path $sys32 'ianitor-bootwatch.ps1') (Test-IbScript (Join-Path $src.Panel 'ianitor-bootwatch.ps1'))
        $wpeLine = '%SYSTEMROOT%\System32\cmd.exe, /c title Windows PE - Launching IanitorPE & ' + $ps + ' -NoProfile -ExecutionPolicy Bypass -File %SYSTEMROOT%\System32\ianitor-bootwatch.ps1 || %SYSTEMROOT%\System32\wpeinit.exe' + $wpeUnattend
        Write-Log '   boot watch: wpeinit runs under ianitor-bootwatch.ps1'
    } catch { Add-IbNote ('Left out: the start-up log watcher; the PE starts the plain way (' + $_.Exception.Message + ').') }
    Write-CrlfFile (Join-Path $sys32 'winpeshl.ini') ('[LaunchApps]' + "`r`n" + $wpeLine + "`r`n" + $bgLine + "`r`n" + $menuLine + "`r`n")
    Invoke-Dism @(('/Image:' + $mount), '/Set-ScratchSpace:512')
    # 303: the builder sets the zone (default: the build PC's own); an older settings file keeps W. Europe
    $tz = $(if ($S.Contains('TimeZone') -and $S.TimeZone) { [string]$S.TimeZone } else { 'W. Europe Standard Time' })
    Invoke-Dism @(('/Image:' + $mount), ('/Set-TimeZone:' + $tz))
    # 308: extra drivers (a tech's folder of storage / RAID / VMD / network drivers) into boot.wim, so a disk that needs its
    # driver is there before the tools start. NEW, so NON-FATAL: a driver DISM refuses (unsigned, wrong platform) is logged.
    $xdrv = $(if ($S.Contains('ExtraDrivers') -and $S.ExtraDrivers) { [string]$S.ExtraDrivers } else { '' })
    if ($xdrv) {
        try {
            if (-not (Test-Path -LiteralPath $xdrv)) { throw ('the folder is not there: ' + $xdrv) }
            $nInf = @(Get-ChildItem -LiteralPath $xdrv -Recurse -Filter '*.inf' -File -ErrorAction SilentlyContinue).Count
            if (-not $nInf) { throw ('no .inf file in ' + $xdrv) }
            Write-Log ('   extra drivers: ' + $nInf + ' .inf file(s) from ' + $xdrv)
            Invoke-Dism @(('/Image:' + $mount), '/Add-Driver', ('/Driver:' + $xdrv), '/Recurse')
        } catch { Add-IbNote ('Left out: the extra drivers (' + $_.Exception.Message + ').') }
    }

    Step $false 'Saving the PE file (DISM)'
    Invoke-Dism @('/Unmount-Image', ('/MountDir:' + $mount), '/Commit')
    $mounted = $false
    if (-not $Plan) { Write-Log ('   boot.wim {0:n0} MB' -f ((Get-Item $wim).Length / 1MB)); Write-IbOut ('IANITOR-OUTPUT ' + $wim) }

    # the stick files (212A, 300): <output>\stick\ = what goes beside the PE, on the stick's data partition and in the ISO:
    # \ianitorpe\stick.id (the tools find the stick by it), the stick parts (PEroxide engine + source, ClamAV + source +
    # freshclam.conf), keyboard.txt, the empty driver folders, whats-on-this-stick.txt, and Update-IanitorStick.ps1 at the
    # root. NEW, so NON-FATAL per part. ClamAV's signatures go on only when the user fetched them on this PC with the
    # stick's own freshclam ("Get virus signatures now", 316); nothing of ClamAV's database is shipped by us (76C).
    $stage = Join-Path $S.OutputDir 'stick'
    $stageIan = Join-Path $stage 'ianitorpe'
    $stickParts = @($tools.Keys | Where-Object { (Get-IbTool $_).stick })
    Step $true ('Staging the stick files' + $(if ($stickParts.Count) { ' (' + ($stickParts -join ', ') + ')' } else { '' }))
    function Save-IbStageText([string]$Rel, [string]$Text) {
        # ASCII text into the stage; -Plan writes it under <work>\plan\stick\ instead
        $base = $(if ($Plan) { Join-Path $work 'plan\stick' } else { $stage })
        $to = Join-Path $base $Rel
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $to) | Out-Null
        [IO.File]::WriteAllText($to, (($Text -replace "`r`n", "`n") -replace "`n", "`r`n"), [Text.Encoding]::ASCII)
    }
    try {
        if ((Test-Path -LiteralPath $stage) -and -not $Plan) { Remove-Item -LiteralPath $stage -Recurse -Force }
        if (-not $Plan) { New-Item -ItemType Directory -Force -Path $stageIan | Out-Null }
        Write-Log ('   ' + $(if ($Plan) { 'would stage in ' } else { 'staging in ' }) + $stage)
    } catch { Add-IbNote ('Not done: the old stick files were not cleared (' + $_.Exception.Message + ').') }
    $built = Get-Date -Format 'yyyy-MM-dd HH:mm'
    try { Save-IbStageText 'ianitorpe\stick.id' ('IanitorPE stick, made by the builder ' + $built + "`r`n"); Write-Log '   stick.id -> <stick>\ianitorpe\stick.id' }
    catch { Add-IbNote ('The file stick.id could not be written, so the tools may not find the stick (' + $_.Exception.Message + ').') }
    foreach ($id in $stickParts) {
        $t = Get-IbTool $id
        try {
            if ($t.pin) {
                # a pinned part (effigi-source): exactly the pinned files, each SHA-256 checked
                $bad = @(Get-IbPinProblems $tools[$id] $t.pin)
                if ($bad.Count) { throw ('not the pinned files in ' + $tools[$id] + ': ' + ($bad -join '; ')) }
                $pinTo = Join-Path $stage $t.stick
                if ($Plan) { Write-Log ('   copy ' + @($t.pin.Keys).Count + ' pinned files ' + $tools[$id] + ' -> ' + $pinTo) }
                else {
                    New-Item -ItemType Directory -Force -Path $pinTo | Out-Null
                    foreach ($n in @($t.pin.Keys)) { Copy-Item -LiteralPath (Join-Path $tools[$id] $n) -Destination $pinTo -Force }
                }
            } else {
                $xd = @('/XD', '.git', '__pycache__'); if ($id -eq 'clamav') { $xd += 'db' }   # never a local signature db
                Copy-IbTree $tools[$id] (Join-Path $stage $t.stick) $xd
            }
            # 1315C: our patches, build script and BUILD.txt beside the pinned upstream source
            if ($id -eq 'effigi-source') { Copy-IbTree (Join-Path $S.RepoRoot 'effigi\source') (Join-Path $stage ($t.stick + '\ianitor')) @() }
            # 1433A: TestDisk's build scripts, notes and BUILD.txt beside its pinned source, the same way
            if ($id -eq 'testdisk-source') { Copy-IbTree (Join-Path $S.RepoRoot 'testdisk\source') (Join-Path $stage ($t.stick + '\ianitor')) @() }
            Write-Log ('   ' + $t.name + ' -> <stick>' + $bs + $t.stick)
        } catch { Add-IbNote ('Left out: ' + $t.name + ' is not on the stick (' + $_.Exception.Message + ').') }
    }
    # 1317A: 7-Zip's own licence text (only 7z.exe and 7z.dll go into System32) in <stick>\ianitorpe\7zip, beside its
    # source when that is there; 1358B: also on a stick without the source (the licence must go with the program)
    if ($tools['7zip']) {
        try {
            $sevenLic = Join-Path $tools['7zip'] 'License.txt'
            if ($Plan) { Write-Log ('   copy ' + $sevenLic + ' -> <stick>\ianitorpe\7zip') }
            elseif (Test-Path -LiteralPath $sevenLic) {
                New-Item -ItemType Directory -Force -Path (Join-Path $stageIan '7zip') | Out-Null
                Copy-Item -LiteralPath $sevenLic -Destination (Join-Path $stageIan '7zip') -Force
            } else { Add-IbNote ('Missing: 7-Zip''s License.txt, not found in ' + $tools['7zip'] + '.') }
        } catch { Add-IbNote ('Missing: 7-Zip''s License.txt on the stick (' + $_.Exception.Message + ').') }
    }
    if ($newTool.unformat) {
        # 808A: Recover formatted disk's worker + RecuperaBit (GPL-3; the unchanged source is the engine itself, with its
        # LICENSE and SOURCE.txt) -> <stick>\ianitorpe\recuperabit. It runs on PEroxide's Python. NEW, so NON-FATAL.
        try {
            Copy-IbTree (Join-Path $S.RepoRoot 'recuperabit') (Join-Path $stage 'ianitorpe\recuperabit') @('/XD', '__pycache__')
            Write-Log ('   Salvage (recover formatted disk): worker + RecuperaBit -> <stick>\ianitorpe\recuperabit' + $(if ($stickParts -contains 'peroxide-engine') { '' } else { ' (NO PEroxide Python in this build: the tool will say its engine is missing)' }))
        } catch { Add-IbNote ('Salvage (recover formatted disk) is not on the stick (' + $_.Exception.Message + ').') }
    }
    $sigDate = $null
    try {
        if ($stickParts -contains 'peroxide-engine' -or $stickParts -contains 'peroxide-source') {
            # our patch set beside BleachBit's source: together they are the Corresponding Source (GPL-3, section 6)
            Copy-IbTree (Join-Path $S.RepoRoot 'peroxide') (Join-Path $stage 'ianitorpe\peroxide\source\peroxide') @('/XD', '__pycache__')
        }
        if ($stickParts -contains 'clamav') {
            $fc = Join-Path $S.RepoRoot 'clamav\conf\freshclam.conf'
            if (-not (Test-Path -LiteralPath $fc)) { throw ('missing ' + $fc) }
            if (-not $Plan) { New-Item -ItemType Directory -Force -Path (Join-Path $stage 'ianitorpe\clamav\conf') | Out-Null; Copy-Item -LiteralPath $fc -Destination (Join-Path $stage 'ianitorpe\clamav\conf') -Force }
            Write-Log '   freshclam.conf -> <stick>\ianitorpe\clamav\conf'
            # 316: the signatures the user fetched on this PC (builder: Get virus signatures now)
            $sigDb = Join-Path $work 'cache\clamav-db'
            $sigFiles = @(Get-ChildItem -LiteralPath $sigDb -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.cvd', '.cld', '.cud' })
            if ($sigFiles.Count) {
                Copy-IbTree $sigDb (Join-Path $stage 'ianitorpe\clamav\db') @()
                $sigDate = ($sigFiles | Sort-Object LastWriteTime -Descending | Select-Object -First 1).LastWriteTime.ToString('yyyy-MM-dd')
                Write-Log ('   virus signatures from ' + $sigDate + ' -> <stick>\ianitorpe\clamav\db')
            } else { Write-Log '   virus signatures: none fetched on this PC (Virus scan fetches them in the PE when it has a network)' }
            $upd = Join-Path $S.RepoRoot 'Update-IanitorStick.ps1'
            if (Test-Path -LiteralPath $upd) {
                [void](Test-IbScript $upd)
                if (-not $Plan) { Copy-Item -LiteralPath $upd -Destination $stage -Force }
                Write-Log '   Update-IanitorStick.ps1 -> <stick>\ (virus signatures on any Windows PC)'
            }
        }
    } catch { Add-IbNote ('Left out: a part for the stick was not staged (' + $_.Exception.Message + ').') }
    # 303: the stick's keyboard, in the panel's own format (ianitor-menu.ps1, Save-StickKeyboard)
    if ($S.Contains('Keyboard') -and $S.Keyboard) {
        try {
            # the panel keeps the builder's zone at boot when this comment line is there (it then does not follow the keyboard)
            $tzStick = $(if ($S.Contains('TimeZone') -and $S.TimeZone) { [string]$S.TimeZone } else { 'W. Europe Standard Time' })
            Save-IbStageText 'ianitorpe\keyboard.txt' ('# Ianitor keyboard layout: no, us, uk, se, dk, fi, de, fr, or a code like 0414:00000414' + "`r`n" + '# time zone set by the builder: ' + $tzStick + "`r`n" + [string]$S.Keyboard + "`r`n")
            Write-Log ('   keyboard.txt: ' + $S.Keyboard)
        } catch { Add-IbNote ('Not set: keyboard on the stick (' + $_.Exception.Message + ').') }
    }
    # 308: empty driver folders for the tech's own drivers; the PE loads them at boot like the Wi-Fi ones
    try {
        Save-IbStageText 'ianitorpe\drivers\storage\readme.txt' ("Put storage drivers here (for example Intel RST / VMD, RAID, NVMe).`r`nUse one folder per driver. Each folder holds the driver's .inf, .sys and .cat files (64-bit). Ianitor loads them when it starts, so a disk that needs the driver then shows up. Add drivers before you boot.`r`n")
        Save-IbStageText 'ianitorpe\drivers\net\readme.txt' ("Put network (cable) drivers here, one folder per driver (64-bit .inf, .sys and .cat files).`r`nIanitor loads them when it starts. Wi-Fi drivers go in the folder \ianitorpe\drivers\wifi.`r`n")
    } catch { Add-IbNote ('Not made: the driver folders on the stick (' + $_.Exception.Message + ').') }
    # 1850A (job 4, 6 Dec 2026): Windows' own Wi-Fi drivers, read from the Windows source in the Wi-Fi step, go onto the
    # stick (beside the PE, not in the RAM-loaded boot.wim); ianitor-wifi-up.ps1 installs the one that names the PC's card
    if (-not $noWifi) {
        try {
            if ($Plan) { Write-Log ('   Windows'' own Wi-Fi drivers -> <stick>\ianitorpe\drivers\wifi (read ' + $fromWord + ' when the build runs)') }
            elseif (-not ($wifiDrivers -and (Test-Path -LiteralPath $wifiDrivers))) { throw 'the Wi-Fi step made none' }
            else {
                Copy-IbTree $wifiDrivers (Join-Path $stageIan 'drivers\wifi') @()
                $wn = @(Get-ChildItem -LiteralPath $wifiDrivers -Directory).Count
                $wb = [int64](@(Get-ChildItem -LiteralPath $wifiDrivers -Recurse -File | ForEach-Object { $_.Length }) | Measure-Object -Sum).Sum
                Write-Log ('   Windows'' own Wi-Fi drivers -> <stick>\ianitorpe\drivers\wifi: ' + $wn + ' packages, ' + (Format-IbSize $wb))
            }
            Save-IbStageText 'ianitorpe\drivers\wifi\README.txt' ("Windows' own Wi-Fi drivers, put here by the Ianitor builder " + $fromWord + ".`r`n" +
                "IanitorPE installs only the package whose INF names the PC's Wi-Fi card (ianitor-wifi-up.ps1, pnputil).`r`n" +
                "To add a driver that is not here: put its folder (64-bit .inf, .sys and .cat files) beside these.`r`n")
        } catch { Add-IbNote ('Not on the stick: the Wi-Fi drivers (' + $_.Exception.Message + '). IanitorPE then has Wi-Fi but no driver for the Wi-Fi card; put one in \ianitorpe\drivers\wifi.') }
    }
    # 302: what is on this stick and what is not, in plain words (the build log has it too; About can show the file)
    try {
        $have = New-Object System.Collections.Generic.List[string]; $not = New-Object System.Collections.Generic.List[string]
        foreach ($r in @(Get-IbToolPlan $manifest $S)) {
            if ($tools.Contains($r.Id)) { $have.Add($r.Name) }
            else {
                $why = $(if ($r.In) { 'not added because of an error: see the build log' } elseif ($r.Why -eq 'not ticked') { 'you did not tick it' } elseif ($r.Why -eq 'no download yet') { 'no download available yet' } else { [string]$r.Why })
                $not.Add($r.Name + ' (' + $why + ')')
            }
        }
        # 1043A: the keyboard by its plain name, the code kept for technicians
        $kbId = $(if ($S.Keyboard) { [string]$S.Keyboard } else { 'no' })
        $kbName = $(if ($kbId -eq 'no') { 'Norwegian' } else { '' })
        try { $kbHit = @(Get-IbKeyboards (Join-Path $src.Panel 'ianitor-menu.ps1') | Where-Object { $_.Id -eq $kbId -or $_.Code -eq $kbId })[0]; if ($kbHit) { $kbName = [string]$kbHit.Name } } catch { }
        $kbText = $(if ($kbName) { $kbName + ' (code ' + $kbId + ')' } else { 'code ' + $kbId })
        $w = @(('IanitorPE, built ' + $built + ' by the Ianitor builder (Windows PE ' + $adk.PeVersion + ')'), '',
               'On this stick:', ('  Programs from other makers: ' + ($have -join ', ')), ("  Ianitor's own tools: " + ($inMenu -join ', ')),
               ('  Wi-Fi: ' + $(if ($noWifi) { 'not included' } else { 'included, with Windows'' own Wi-Fi drivers in \ianitorpe\drivers\wifi' })),
               ('  Keyboard: ' + $kbText + '. Time zone: ' + $tz),
               ('  Virus signatures: ' + $(if ($sigDate) { 'from ' + $sigDate + ' (Virus scan can update them)' } elseif ($stickParts -contains 'clamav') { 'none yet: Virus scan needs a network to fetch them' } else { 'no Virus scan in this build' })),
               ('  Secure Boot: ' + $(if ($bootSign -eq '2023') { 'works on PCs that trust the 2023 Microsoft certificate' } else { 'works on older PCs' })),
               ('  Extra drivers: ' + $(if ($xdrv) { $xdrv } else { 'none' })), '',
               'Left out of this stick:')
        if ($not.Count) { foreach ($n in $not) { $w += ('  ' + $n) } } else { $w += '  nothing' }
        if ($stickParts -contains 'clamav') { $w += @('', 'To get the latest virus definitions, plug the stick into a Windows PC that is online. Open the stick, right-click Update-IanitorStick.ps1 and choose Run with PowerShell.') }
        $whats = ($w -join "`r`n") + "`r`n"
        Save-IbStageText 'ianitorpe\whats-on-this-stick.txt' $whats
        foreach ($l in $w) { Write-Log ('   | ' + $l) }
    } catch { Add-IbNote ('Not written: the list of what is on the stick (' + $_.Exception.Message + ').') }
    if (-not $Plan) { Write-IbOut ('IANITOR-OUTPUT ' + $stage) }
    # 300: the stick files go into the media folder too, so the ISO carries them and /UFD copies them with the PE
    $stageInMedia = $false
    if ($S.Output.Iso -or $S.Output.Stick) {
        try {
            if (-not $Plan -and -not (Test-Path -LiteralPath $stage)) { throw ('nothing staged in ' + $stage) }
            Copy-IbTree $stage (Join-Path $pe 'media') @()
            $stageInMedia = $true
            Write-Log '   stick files -> the media folder (in the ISO and on a written stick)'
        } catch { Add-IbNote ('Not copied: the stick files could not be put into the ISO (' + $_.Exception.Message + ').') }
    }
    # 314: /bootex makes media with the 2023-signed boot manager (ADK 10.1.26100.2454 and later)
    $bootex = $(if ($bootSign -eq '2023') { ' /bootex' } else { '' })

    Step $true $(if ($S.Output.Iso) { 'Making the ISO (MakeWinPEMedia)' } else { 'ISO: not asked for' })
    if ($S.Output.Iso) {
        if (-not $Plan) { New-Item -ItemType Directory -Force -Path $S.OutputDir | Out-Null }
        $iso = Join-Path $S.OutputDir $S.Output.IsoName
        $rc = Invoke-IbCmd 'makemedia-run.cmd' ('MakeWinPEMedia /ISO /F' + $bootex + ' "%IB_PE%" "%IB_ISO%"') @{ IB_PE = $pe; IB_ISO = $iso }
        if (-not $Plan) {
            if ($rc -ne 0 -or -not (Test-Path -LiteralPath $iso)) { throw ('MakeWinPEMedia /ISO failed (exit ' + $rc + ')' + $(if ($bootex) { '; this ADK may not know /bootex (2023 signing)' } else { '' })) }
            Copy-Item -LiteralPath $wim -Destination (Join-Path $S.OutputDir 'boot.wim') -Force
            Write-IbOut ('IANITOR-OUTPUT ' + $iso)
        } else { Write-Log ('   -> ' + $iso) }
    }

    $stick = $S.Output.Stick
    Step $false $(if ($stick) { 'Writing the USB stick (MakeWinPEMedia, erases it)' } else { 'USB stick: not asked for' })
    if ($stick) {
        # 251: right before writing, the disk must still be the one the user confirmed (number, USB, serial, size, name)
        # and the letter must still be on THAT disk: /UFD erases whatever letter it is given
        $now = Test-IbStickNow $stick
        if (-not $now.Ok) {
            if ($Plan) { Add-IbNote ('The USB stick check failed: ' + $now.Why + ' (a real build would stop here).') }
            else { throw ($now.Why + '. The USB stick was not changed. Close this message, choose the stick again in the builder and confirm it.') }
        }
        $rc = Invoke-IbCmd 'makemedia-ufd.cmd' ('MakeWinPEMedia /UFD /F' + $bootex + ' "%IB_PE%" %IB_LETTER%:') @{ IB_PE = $pe; IB_LETTER = ([string]$stick.Letter).ToUpperInvariant() }
        if (-not $Plan) {
            if ($rc -ne 0) { throw ('MakeWinPEMedia /UFD failed (exit ' + $rc + ')') }
            Write-IbOut ('IANITOR-OUTPUT ' + $stick.Letter + ':')
        }
        # the stick files beside the PE when they did not go in with the media; NON-FATAL (the stick still boots)
        if (-not $stageInMedia) {
            try { Copy-IbTree $stage ($stick.Letter + ':' + $bs) @(); Write-Log ('   stick files -> ' + $stick.Letter + ':\') }
            catch { Add-IbNote ('Not copied: the stick files could not be copied to ' + $stick.Letter + ': (' + $_.Exception.Message + ').') }
        }
    }

    Write-Log ('Done' + $(if ($Plan) { ' (plan only)' } else { '' }) + '. Log: ' + $script:Log)
    if ($script:Notes.Count) {
        # 273: amber in the builder, with the parts that did not go in
        Write-Log ('NOTES (' + $script:Notes.Count + '):'); foreach ($n in $script:Notes) { Write-Log ('   - ' + $n) }
        $first = @($script:Notes | Select-Object -First 3) -join '; '
        $more = $(if ($script:Notes.Count -gt 3) { ' and ' + ($script:Notes.Count - 3) + ' more (see the log)' } else { '' })
        Write-IbResult warn ($(if ($Plan) { 'Plan checked what it can see, with notes: ' } else { 'Ianitor is built, but not everything went in: ' }) + $first + $more)
    } else {
        # 1052A: name what was asked for (the ISO, the stick), not the internal boot.wim
        $made = @()
        if ($S.Output.Iso) { $made += ('ISO ' + (Join-Path $S.OutputDir $S.Output.IsoName)) }
        if ($S.Output.Stick) { $made += ('on the USB stick ' + $S.Output.Stick.Letter + ':') }
        $readyText = $(if ($made.Count) { 'Ianitor is ready: ' + ($made -join ' and ') } else { 'Ianitor is ready (the PE file is in ' + $pe + ')' })
        Write-IbResult ok $(if ($Plan) { 'Plan checked what it can see; nothing to note.' } else { $readyText })
    }
    $code = 0
} catch {
    Write-Log ('FAILED: ' + $_.Exception.Message + $(if ($_.InvocationInfo) { ' (Build-Ianitor.ps1 line ' + $_.InvocationInfo.ScriptLineNumber + ')' } else { '' }))
    $tail = ''
    if ($mounted) {
        # 271: a hive still loaded makes the discard fail; "discarded" is said only when DISM says so
        try { Clear-IbHives 'before the discard' } catch { Write-Log ('   ' + $_.Exception.Message) }
        Write-Log 'discarding the open image'
        $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        & $adk.Dism '/Unmount-Image' ('/MountDir:' + $mount) '/Discard' 2>&1 | ForEach-Object { Write-Log ('   ' + $_) }
        $dc = $LASTEXITCODE; $ErrorActionPreference = $eap
        $tail = $(if ($dc -eq 0) { ' The half-built PE file was removed. You can build again.' } else { ' The half-built PE file could not be removed (DISM error ' + $dc + '). Restart this PC before you build again.' })
    }
    Write-IbResult fail ($_.Exception.Message + $tail)
    $code = 1
} finally {
    if ($isoMounted) { try { Dismount-DiskImage -ImagePath $isoMounted | Out-Null } catch { } }
}
exit $code
