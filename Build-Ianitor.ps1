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
$S = Read-IbSettings $Settings $PSScriptRoot
$bs = [string][char]92

# ---------------------------------------------------------------- places -------------------------------------------

$work = $S.WorkDir
$pe = Join-Path $work 'adkpe'
$mount = Join-Path $pe 'mount'
$wim = Join-Path $pe 'media\sources\boot.wim'
$logDir = Join-Path $work 'logs'
$script:Log = Join-Path $logDir ('ianitor-build-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')

function Get-IbSourceDir([string]$Name, [string]$Default) {
    # where Ianitor's own parts are: the settings' Sources (a dev checkout, the test folders) or the repo layout
    if ($S.Contains('Sources') -and $S.Sources -and $S.Sources.Contains($Name) -and $S.Sources[$Name]) { return [string]$S.Sources[$Name] }
    return (Join-Path $S.RepoRoot $Default)
}
$src = [ordered]@{
    Panel      = Get-IbSourceDir 'Panel' 'pe\panel'          # ianitor-menu.ps1 and the boot scripts
    OwnTools   = Get-IbSourceDir 'OwnTools' 'owntools'       # IanitorTheme, IanitorCommon and the own tools
    Theming    = Get-IbSourceDir 'Theming' 'theming'         # app skins (SumatraPDF settings, the Qt stylesheet)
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
    if ($S.ToolPaths -and $S.ToolPaths.Contains($Id) -and $S.ToolPaths[$Id]) { return [string]$S.ToolPaths[$Id] }
    if (-not $t.required -and -not (Test-IbToolWanted $t $S)) { return $null }
    if (-not $t.url) { return $null }
    $dir = Join-Path $work ('cache\tools\' + $Id)
    $file = Join-Path $dir ([IO.Path]::GetFileName(([Uri]$t.url).AbsolutePath))
    $out = Join-Path $dir 'unpacked'
    if ($Plan) { return $out }
    if (-not (Test-Path -LiteralPath $file)) { throw ($t.name + ' was not fetched (run the Tools step first): ' + $file) }
    if (-not (Test-Path -LiteralPath $out)) {
        New-Item -ItemType Directory -Force -Path $out | Out-Null
        switch ($t.unpack) {
            'zip'  { Expand-Archive -LiteralPath $file -DestinationPath $out -Force }
            'copy' { Copy-Item -LiteralPath $file -Destination $out }
            '7z'   {
                $zr = Join-Path (Get-IbToolDir '7zr') '7zr.exe'
                & $zr x -y ('-o' + $out) $file | Out-Null
                if ($LASTEXITCODE -ne 0) { throw ('7zr could not open ' + $file + ' (exit ' + $LASTEXITCODE + ')') }
            }
        }
    }
    return $out
}

# ---------------------------------------------------------------- output ------------------------------------------

function Write-Log([string]$Text) {
    try { if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Force -Path $logDir | Out-Null }; [IO.File]::AppendAllText($script:Log, ((Get-Date -Format 'HH:mm:ss') + ' ' + $Text + "`r`n")) } catch { }
    Write-IbOut $Text
}
$script:StageN = 0
$script:StageOf = 16
function Step([bool]$Safe, [string]$Text) {
    $script:StageN++
    Write-IbStage $script:StageN $script:StageOf $Safe $Text
    try { [IO.File]::AppendAllText($script:Log, ((Get-Date -Format 'HH:mm:ss') + ' == ' + $script:StageN + '. ' + $Text + "`r`n")) } catch { }
}
function Invoke-Dism([string[]]$A) {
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
function Use-IbHive([string]$Name, [string]$File, [scriptblock]$Body) {
    if ($Plan) { Write-Log ('   (would load ' + $File + ' as HKLM' + $bs + $Name + ')'); return }
    if ((Invoke-IbReg @('load', ('HKLM' + $bs + $Name), $File)) -ne 0) { throw ('reg load of ' + $File + ' failed (run elevated in your own admin shell)') }
    try { & $Body }
    finally {
        [gc]::Collect(); [gc]::WaitForPendingFinalizers()
        # up to 5 tries (Build-TestPe 3f/3g): a hive left loaded makes the commit fail
        $unl = $false
        foreach ($try in 1..5) { if ((Invoke-IbReg @('unload', ('HKLM' + $bs + $Name))) -eq 0) { $unl = $true; break }; Start-Sleep -Seconds 2 }
        if (-not $unl) { throw ('reg unload of HKLM' + $bs + $Name + ' failed - unload it by hand before the commit') }
    }
}

# ---------------------------------------------------------------- the build ---------------------------------------

$noWifi = [bool]$S.Options.NoWifi; $classic = -not [bool]$S.Options.Aero; $cairoShell = [bool]$S.Options.CairoShell
$mounted = $false; $isoMounted = $null
try {
    if (-not $Plan -and -not (Test-IbAdmin)) { throw 'not running as administrator (start it from Start-Builder.cmd or an admin shell)' }
    New-Item -ItemType Directory -Force -Path $logDir | Out-Null
    Write-Log ('Ianitor build, ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + $(if ($Plan) { ' - PLAN ONLY, nothing is changed' } else { '' }))
    Write-Log ('Settings: ' + $Settings + '; work: ' + $work + '; options: NoWifi=' + $noWifi + ' Aero=' + (-not $classic) + ' CairoShell=' + $cairoShell)
    $adk = Find-IbAdk
    if (-not $adk.Found -or -not $adk.PeFound) { throw 'the Windows ADK and its Windows PE add-on are needed' }
    Write-Log ('ADK ' + $adk.Version + ', PE add-on ' + $adk.PeVersion + $(if ($adk.Tested) { ' (tested)' } else { ' (not the tested ' + $IbAdkTested + ')' }))
    $ocs = Join-Path $adk.Root 'Windows Preinstallation Environment\amd64\WinPE_OCs'
    foreach ($k in $src.Keys) { Write-Log ('   ' + $k + ': ' + $src[$k] + $(if (Test-Path -LiteralPath $src[$k]) { '' } else { '   <- MISSING' })) }

    Step $true 'Finding the tools and the Windows image'
    $tools = [ordered]@{}
    foreach ($t in $manifest) {
        if ($t.helper) { continue }
        $d = Get-IbToolDir $t.id
        if ($d) { $tools[$t.id] = $d; Write-Log ('   ' + $t.name + ': ' + $d + $(if ($Plan -and -not (Test-Path -LiteralPath $d)) { '   <- not there yet' } else { '' })) }
        elseif ($t.required) { throw ($t.name + ' is needed: no download and no local build') }
        else { Write-Log ('   ' + $t.name + ': not in this build') }
    }
    $seven = Join-Path $tools['7zip'] '7z.exe'
    if (-not $Plan -and -not (Test-Path -LiteralPath $seven)) { throw ('7z.exe not found in ' + $tools['7zip']) }
    if ($S.Source.Kind -eq 'download') {
        if (-not $S.Source.Esd) { throw 'no Windows download chosen (open the builder and pick a language)' }
        $image = Join-Path $work ('cache\windows\' + $S.Source.Esd.Name)
    } else {
        $fs = Find-IbSourceImage $S.Source.Path
        if ($fs.Iso) {
            if ($Plan) { $image = $fs.Iso + ' (mounted at build time)' }
            else {
                $isoMounted = $fs.Iso
                $vol = Mount-DiskImage -ImagePath $fs.Iso -PassThru | Get-Volume
                $image = @('sources\install.esd', 'sources\install.wim' | ForEach-Object { ($vol.DriveLetter + ':' + $bs + $_) } | Where-Object { Test-Path -LiteralPath $_ })[0]
                if (-not $image) { throw ('no sources\install.esd or install.wim on ' + $fs.Iso) }
            }
        } elseif ($fs.Image) { $image = $fs.Image } else { throw ('the Windows source is not usable: ' + $S.Source.Path + ' (' + $fs.Note + ')') }
    }
    Write-Log ('   Windows image: ' + $image)
    $index = '1'
    if (-not $Plan) {
        # listing an ESD takes most of a minute: remember the answer per image file
        $ii = Get-Item -LiteralPath $image
        $key = $ii.FullName + '|' + $ii.Length + '|' + $ii.LastWriteTimeUtc.Ticks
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
    if (Test-Path -LiteralPath $pe) {
        if (Test-Path -LiteralPath (Join-Path $mount 'Windows')) { Invoke-Dism @('/Unmount-Image', ('/MountDir:' + $mount), '/Discard') }
        Invoke-Dism @('/Cleanup-Mountpoints')
        if (-not $Plan) { Remove-Item -LiteralPath $pe -Recurse -Force }
        Write-Log ('   ' + $(if ($Plan) { 'would remove ' } else { 'removed ' }) + $pe)
    }

    Step $true 'Copying Windows PE from the ADK (copype)'
    $cp = Join-Path $work 'copype-run.cmd'
    Write-CrlfFile $cp ('@echo off' + "`r`n" + 'call "' + $adk.Root + '\Deployment Tools\DandISetEnv.bat" >nul' + "`r`n" + 'copype amd64 "' + $pe + '"' + "`r`n")
    if (-not $Plan) {
        & cmd.exe /c $cp | ForEach-Object { Write-Log ('   ' + $_) }
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $wim)) { throw ('copype failed (exit ' + $LASTEXITCODE + ')') }
        Write-Log ('   boot.wim {0:n0} MB' -f ((Get-Item $wim).Length / 1MB))
    }

    Step $false 'Opening the image (DISM mount)'
    Invoke-Dism @('/Mount-Image', ('/ImageFile:' + $wim), '/Index:1', ('/MountDir:' + $mount))
    $mounted = -not $Plan
    $sys32 = Join-Path $mount 'Windows\System32'
    $pf = Join-Path $mount 'Program Files'

    Step $false 'Adding PowerShell, WMI, .NET and storage parts (DISM)'
    foreach ($oc in @('WinPE-WMI', 'WinPE-NetFX', 'WinPE-Scripting', 'WinPE-PowerShell', 'WinPE-StorageWMI',
                      'WinPE-DismCmdlets', 'WinPE-SecureStartup', 'WinPE-EnhancedStorage')) {
        Invoke-Dism @(('/Image:' + $mount), '/Add-Package', ('/PackagePath:' + $ocs + $bs + $oc + '.cab'))
        $lang = Join-Path $ocs ('en-us' + $bs + $oc + '_en-us.cab')
        if (Test-Path -LiteralPath $lang) { Invoke-Dism @(('/Image:' + $mount), '/Add-Package', ('/PackagePath:' + $lang)) }
    }

    Step $false 'Adding the RodaPE desktop'
    $cairoDir = Join-Path $pf 'Cairo'
    if (-not $Plan) { New-Item -ItemType Directory -Force -Path $cairoDir | Out-Null }
    Copy-IbTree $tools['rodape'] $cairoDir @('/XD', '$PLUGINSDIR', '/XF', '*.pdb')
    # the Ianitor shell theme (palette rule, 1 Dec 2026): Cairo loads <its folder>\Themes\Ianitor.xaml when settings.json
    # says Theme = Ianitor. Without the file the shell keeps Cairo's own look (and the keyboard list's white rows).
    $themeFile = $(if ($rodaThemeSrc) { $rodaThemeSrc } else { Join-Path $tools['rodape'] 'Themes\Ianitor.xaml' })
    $haveTheme = Test-Path -LiteralPath $themeFile
    if ($haveTheme) {
        if (-not $Plan) {
            New-Item -ItemType Directory -Force -Path (Join-Path $cairoDir 'Themes') | Out-Null
            Copy-Item -LiteralPath $themeFile -Destination (Join-Path $cairoDir 'Themes\Ianitor.xaml') -Force
        }
        Write-Log ('   shell theme: Themes\Ianitor.xaml from ' + $themeFile + ' (Theme = Ianitor)')
    } else { Write-Log ('   SHELL THEME MISSING (' + $themeFile + '): RodaPE keeps Cairo''s own look') }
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
            Copy-IbTree $tools[$id] (Join-Path $pf $t.pe.folder) @()
            if (-not $Plan -and -not (Test-Path -LiteralPath (Join-Path (Join-Path $pf $t.pe.folder) $t.pe.exe))) { throw ($t.name + ': ' + $t.pe.exe + ' is not at the top of ' + $tools[$id]) }
            Write-Log ('   ' + $t.name + ' -> X:\Program Files\' + $t.pe.folder)
        }
        $placed[$id] = $true
    }

    Step $false 'Adding the files Windows PE lacks, from the Windows image'
    # the DLL closure (Direct3D for Dossier's Qt, pdh for psutil, oledlg for Partition Expert, the COM proxy for the
    # desktop icons) out of the Windows image, never overwriting a PE file; dcomp.dll is left out (its newer copy needs
    # a win32u export the PE lacks: no desktop, VM 28 Nov)
    $peNames = $(if ($Plan) { @() } else { @(Get-ChildItem -LiteralPath $sys32 -File | ForEach-Object { $_.Name }) })
    $extra = Join-Path $work 'cache\pe-extra-dlls'
    $seed = @($(if ($S.Contains('ExtraDlls') -and $S.ExtraDlls) { $S.ExtraDlls } else {
        'actxprxy.dll', 'avrt.dll', 'comctl32.dll', 'CompPkgSup.dll', 'd2d1.dll', 'd3d10warp.dll', 'd3d11.dll', 'd3d11on12.dll',
        'D3D12.dll', 'd3d9.dll', 'D3DSCache.dll', 'DXCore.dll', 'dxgi.dll', 'mfplat.dll', 'Microsoft.Internal.WarpPal.dll',
        'msi.dll', 'oledlg.dll', 'OneCoreUAPCommonProxyStub.dll', 'pdh.dll', 'RTWorkQ.dll', 'shfolder.dll', 'wuceffects.dll' }))
    if (-not $Plan) {
        # reused while the Windows image, the seed list and the PE are the same (reading the ESD takes minutes)
        $img = Get-Item -LiteralPath $image
        $stamp = ($img.FullName + '|' + $img.Length + '|' + $img.LastWriteTimeUtc.Ticks + '|' + $index + '|' + ($seed -join ',') + '|' + $peNames.Count)
        $stampFile = Join-Path $extra 'ianitor-stamp.txt'
        if ((Test-Path -LiteralPath $stampFile) -and ([IO.File]::ReadAllText($stampFile) -eq $stamp)) {
            Write-Log '   the DLLs from the last build still fit (same Windows image): reused'
        } else {
            if (Test-Path -LiteralPath $extra) { Remove-Item -LiteralPath $extra -Recurse -Force }
            $c = Copy-IbDllClosure $seven $image $index $peNames $extra $seed
            Write-Log ('   collected ' + $c.Collected.Count + ' DLLs from the image' + $(if ($c.Missing.Count) { '; not in the image: ' + ($c.Missing -join ', ') } else { '' }))
            [IO.File]::WriteAllText($stampFile, $stamp)
        }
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
            if ($cairoShell) {
                if ((Invoke-IbReg @('add', ('HKLM' + $bs + 'IANITOR_SW\Microsoft\Windows NT\CurrentVersion\WinLogon'), '/v', 'Shell', '/t', 'REG_SZ', '/d', 'X:\Program Files\Cairo\CairoDesktop.exe', '/f')) -ne 0) { throw 'setting the WinLogon Shell failed' }
            }
        }
        if ($cairoShell) { [IO.File]::WriteAllText((Join-Path $mount 'Windows\ianitor-cairoshell.flag'), "1`r`n", (New-Object System.Text.UTF8Encoding($false))) }
    }

    Step $false $(if ($noWifi) { 'Wi-Fi: left out (NoWifi)' } else { 'Adding the Wi-Fi stack from the Windows image' })
    # a Wi-Fi failure must NOT stop the build (Build-TestPe, 1 Dec 2026): the build goes on as NoWifi (no Programs
    # entry, no boot step) and says so loudly; leftover WLAN files are harmless without the keys and the boot step
    if (-not $noWifi) { try {
        $closure = Join-Path $src.Wifi 'wlan-dll-closure'
        $peList = Join-Path $work 'cache\pe-system32.txt'
        if (-not $Plan) {
            [IO.File]::WriteAllLines($peList, [string[]]$peNames)
            if (-not (Test-Path -LiteralPath (Join-Path $closure 'wlansvc.dll'))) {
                # the Python-free DLL closure; Inject-WlanStack.ps1 then finds it filled and never calls Python
                $c = Copy-IbDllClosure $seven $image $index $peNames $closure @('wlansvc.dll', 'wlanapi.dll', 'wlanmsm.dll', 'wlansec.dll', 'onex.dll', 'wlancfg.dll', 'wlanhlp.dll', 'wlandlg.dll', 'wcmsvc.dll')
                Write-Log ('   WLAN DLL closure: ' + $c.Collected.Count + ' DLLs')
            }
            $inj = Join-Path $src.Wifi 'Inject-WlanStack.ps1'
            # -CollectTool must name an existing file; the closure is filled above, so it is never run
            & $inj -Mount $mount -Esd $image -Seven $seven -Backend $src.Wifi -PeList $peList -Index ([int]$(if ($index) { $index } else { 1 })) -CollectTool $PSCommandPath 6>&1 | ForEach-Object { Write-Log ('   ' + $_) }
        } else { Write-Log ('   Inject-WlanStack.ps1 from ' + $src.Wifi) }
        $webWifi = Join-Path $mount 'Windows\Web\Ianitor'
        if (-not $Plan) { New-Item -ItemType Directory -Force -Path $webWifi | Out-Null }
        Write-CrlfFile (Join-Path $webWifi 'ianitor-wifi.ps1') (Test-IbScript (Join-Path $src.OwnTools 'ianitor-wifi.ps1'))
        Write-CrlfFile (Join-Path $sys32 'ianitor-wifi-up.ps1') (Test-IbScript (Join-Path $src.Wifi 'ianitor-wifi-up.ps1'))
    } catch {
        Write-Log ('   WI-FI NOT IN THIS BUILD: ' + $_.Exception.Message + ' (the build goes on without Wi-Fi)')
        $noWifi = $true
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
            GrayText = '165 172 186'; Scrollbar = '30 37 53'   # Erlend 2 Dec 2026 (A): 130 grey was unreadable on ButtonFace; InfoWindow = '30 37 53'; InfoText = '220 220 220'
        }
        Use-IbHive 'IANITOR_DEF' $defHive {
            $bad = 0
            foreach ($k in $cols.Keys) { if ((Invoke-IbReg @('add', ('HKLM' + $bs + 'IANITOR_DEF\Control Panel\Colors'), '/v', $k, '/t', 'REG_SZ', '/d', $cols[$k], '/f')) -ne 0) { $bad++ } }
            if ($bad) { throw ($bad + ' colour value(s) failed to write') }
        }
        Write-Log ('   ' + $cols.Count + ' system colours in the DEFAULT hive')
    }
    if ($placed['sumatra']) {
        $sumSet = Join-Path $src.Theming 'sumatrapdf\SumatraPDF-settings.txt'
        $sumLocal = Join-Path $sys32 'config\systemprofile\AppData\Local\SumatraPDF'
        if (-not $Plan) {
            Copy-Item -LiteralPath $sumSet -Destination (Join-Path $pf 'SumatraPDF') -Force
            New-Item -ItemType Directory -Force -Path $sumLocal | Out-Null; Copy-Item -LiteralPath $sumSet -Destination $sumLocal -Force
        }
    }
    if ($placed['testdisk'] -and -not $Plan) { Copy-Item -LiteralPath (Join-Path $src.Theming 'qt\ianitor-qt.qss') -Destination (Join-Path $pf 'TestDisk') -Force }
    # 40A: CrystalDiskInfo's own settings, captured in the VM 2 Dec 2026 (Theme Dark, Calibri; portable: beside the exe).
    # NON-FATAL: a build without the file or without CrystalDiskInfo goes on.
    if ($placed['crystaldiskinfo']) {
        $cdiIni = Join-Path $src.Theming 'crystaldiskinfo\DiskInfo.ini'
        if (Test-Path -LiteralPath $cdiIni) {
            if (-not $Plan) { try { Copy-Item -LiteralPath $cdiIni -Destination (Join-Path $pf 'CrystalDiskInfo') -Force } catch { Write-Log ('   CrystalDiskInfo settings NOT copied: ' + $_.Exception.Message) } }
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

    Step $false 'Adding the desktop, the own tools and the menus'
    $prof = Join-Path $sys32 'config\systemprofile'
    $local = Join-Path $prof 'AppData\Local\Cairo Desktop'
    $web = Join-Path $mount 'Windows\Web\Ianitor'
    if (-not $Plan) { New-Item -ItemType Directory -Force -Path $local, (Join-Path $prof 'AppData\Roaming'), (Join-Path $prof 'Desktop'), $web | Out-Null }
    foreach ($f in @('background.png', 'background-2560.png', 'ianitor.ico')) {
        $p = Join-Path $src.Art $f
        if (-not (Test-Path -LiteralPath $p)) { throw ('missing ' + $p) }
        if (-not $Plan) { Copy-Item -LiteralPath $p -Destination $web -Force }
    }
    if (-not $Plan) { Copy-Item -LiteralPath (Join-Path $src.Art 'background.png') -Destination (Join-Path $web 'desktop.png') -Force }
    # Calibri: not in Windows PE; taken from the Windows image at build time (never shipped by us)
    if (-not $Plan) {
        foreach ($f in @('calibri.ttf', 'calibrib.ttf')) {
            $inner = $(if ($index) { $index + $bs } else { '' }) + 'Windows' + $bs + 'Fonts' + $bs + $f
            $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
            & $seven e -y ('-o' + $web) $image $inner 2>$null | Out-Null
            $ErrorActionPreference = $eap
            if (-not (Test-Path -LiteralPath (Join-Path $web $f))) { throw ($f + ' is not in the Windows image') }
        }
    }
    Write-Log '   background, icon, Calibri (from the Windows image)'
    # Calibri as a SYSTEM font too (Build-TestPe 3g, 1 Dec 2026): the shell theme's font is Calibri, and WinPE has neither
    # Calibri nor Arial (WPF's last resort), so the keyboard list's search box made WPF FailFast (dump cairo-crash-1768).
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
    } catch { Write-Log ('   CALIBRI NOT INSTALLED AS A SYSTEM FONT (the shell falls back to Segoe UI / Tahoma): ' + $_.Exception.Message) }
    $banner = Join-Path $src.OwnTools 'ianitor_train_pusher.png'
    if ((Test-Path -LiteralPath $banner) -and -not $Plan) { Copy-Item -LiteralPath $banner -Destination $web -Force }
    $own = @('IanitorTheme.ps1', 'IanitorCommon.ps1', 'ianitor-keyfinder.ps1', 'ianitor-minidump.ps1',
             'ianitor-disks-hardware.ps1', 'IanitorDisks.ps1', 'IanitorHealth.ps1', 'IanitorSensors.ps1',
             'ianitor-diskman.ps1', 'ianitor-health.ps1', 'ianitor-sensors.ps1', 'ianitor-bootfix.ps1', 'ianitor-aboutpe.ps1',
             'ianitor-docs.ps1', 'ianitor-changelog.ps1', 'ianitor-contact.ps1', 'ianitor-accountunlock.ps1',
             'ianitor-winrepair.ps1', 'ianitor-logs.ps1')
    foreach ($f in $own) { [void](Test-IbScript (Join-Path $src.OwnTools $f)); if (-not $Plan) { Copy-Item -LiteralPath (Join-Path $src.OwnTools $f) -Destination $web -Force } }
    [void](Test-IbScript (Join-Path $src.Samreset 'samreset.ps1')); if (-not $Plan) { Copy-Item -LiteralPath (Join-Path $src.Samreset 'samreset.ps1') -Destination $web -Force }
    foreach ($f in @('ianitor-footgun.ps1', 'IanitorWipe.ps1', 'IanitorWipeWorker.ps1')) { [void](Test-IbScript (Join-Path $src.Footgun $f)); if (-not $Plan) { Copy-Item -LiteralPath (Join-Path $src.Footgun $f) -Destination $web -Force } }
    Write-Log ('   own tools: ' + ($own.Count + 4) + ' files (with samreset and Footgun), all ASCII and parsing')
    # a tool's own icon (1 Dec 2026): <script name>.ico beside the script; the panel tile and the Programs entry use it.
    # NON-FATAL: without it the tool keeps the Ianitor doorway.
    foreach ($ic in @((Join-Path $src.Footgun 'ianitor-footgun.ico'))) {
        try { if (Test-Path -LiteralPath $ic) { if (-not $Plan) { Copy-Item -LiteralPath $ic -Destination $web -Force }; Write-Log ('   own icon: ' + (Split-Path $ic -Leaf)) } }
        catch { Write-Log ('   OWN ICON NOT IN THIS BUILD (' + $ic + '): ' + $_.Exception.Message) }
    }
    # the four new tools (212A, 1 Dec 2026): PEroxide dejunker, Virus scan (ClamAV), the detailed sensors (LibreHW)
    # and the Startup doctor. Never run against a real image yet, so NON-FATAL: a file that is missing or does not parse
    # stays out, and its menu entry and panel tile with it (the panel shows a tile only when its script is there).
    $newIn = @{}
    foreach ($f in @('IanitorLhm.ps1', 'IanitorQuarantine.ps1', 'ianitor-peroxide.ps1', 'ianitor-virusscan.ps1',
                     'ianitor-startupdoctor.ps1', 'IanitorStartupScan.ps1', 'IanitorHive.ps1',
                     'ianitor-hardware.ps1', 'IanitorHardware.ps1')) {   # + the Hardware tool (201A, 2 Dec 2026)
        try {
            $p = Join-Path $src.OwnTools $f
            [void](Test-IbScript $p)
            if (-not $Plan) { Copy-Item -LiteralPath $p -Destination $web -Force }
            $newIn[$f] = $true
        } catch { Write-Log ('   ' + $f + ' NOT IN THIS BUILD: ' + $_.Exception.Message) }
    }
    $newTool = @{
        peroxide = [bool]$newIn['ianitor-peroxide.ps1']
        virusscan = [bool]($newIn['ianitor-virusscan.ps1'] -and $newIn['IanitorQuarantine.ps1'])
        startupdoctor = [bool]($newIn['ianitor-startupdoctor.ps1'] -and $newIn['IanitorStartupScan.ps1'] -and $newIn['IanitorHive.ps1'] -and $newIn['IanitorQuarantine.ps1'])
        hardware = [bool]($newIn['ianitor-hardware.ps1'] -and $newIn['IanitorHardware.ps1'] -and $newIn['IanitorLhm.ps1'])
    }
    if (-not $newTool.hardware -and -not $Plan) { Remove-Item -LiteralPath (Join-Path $web 'ianitor-hardware.ps1') -Force -ErrorAction SilentlyContinue }
    if (-not $newTool.virusscan -and -not $Plan) { Remove-Item -LiteralPath (Join-Path $web 'ianitor-virusscan.ps1') -Force -ErrorAction SilentlyContinue }
    if (-not $newTool.startupdoctor -and -not $Plan) { Remove-Item -LiteralPath (Join-Path $web 'ianitor-startupdoctor.ps1') -Force -ErrorAction SilentlyContinue }
    Write-Log ('   new tools: PEroxide dejunker ' + $newTool.peroxide + ', Virus scan ' + $newTool.virusscan + ', Startup doctor ' + $newTool.startupdoctor + ', Hardware ' + $newTool.hardware + ', sensor engine ' + [bool]$newIn['IanitorLhm.ps1'])
    # LibreHardwareMonitorLib + the PawnIO installer (197A): flat into X:\Windows\Web\Ianitor\lhm, licences in lhm\licenses.
    # Nothing else: PawnIO installs itself at run time. Without them the Sensors tab keeps its ACPI view. NON-FATAL.
    try {
        if ($tools['lhm']) {
            $lhmFrom = $tools['lhm']
            $lhmLib = $(if (Test-Path -LiteralPath (Join-Path $lhmFrom 'lib')) { Join-Path $lhmFrom 'lib' } else { $lhmFrom })
            $lhmTo = Join-Path $web 'lhm'
            if ($Plan) { Write-Log ('   copy ' + $lhmLib + '\*.dll + PawnIO_setup.exe -> ' + $lhmTo) }
            else {
                $dlls = @(Get-ChildItem -LiteralPath $lhmLib -Filter '*.dll' -File)
                if (-not (@($dlls | Where-Object { $_.Name -eq 'LibreHardwareMonitorLib.dll' }).Count)) { throw ('LibreHardwareMonitorLib.dll is not in ' + $lhmLib) }
                New-Item -ItemType Directory -Force -Path $lhmTo | Out-Null
                foreach ($d in $dlls) { Copy-Item -LiteralPath $d.FullName -Destination $lhmTo -Force }
                $pawn = Join-Path $lhmFrom 'PawnIO_setup.exe'
                if (Test-Path -LiteralPath $pawn) { Copy-Item -LiteralPath $pawn -Destination $lhmTo -Force }
                else { Write-Log ('   PAWNIO INSTALLER MISSING (' + $pawn + '): the Sensors tab cannot install the sensor driver') }
                Write-Log ('   detailed sensors: ' + $dlls.Count + ' DLLs to X:\Windows\Web\Ianitor\lhm')
            }
            Copy-IbTree (Join-Path $S.RepoRoot 'lhm\licenses') (Join-Path $lhmTo 'licenses') @()
        } else { Write-Log '   detailed sensors (LibreHardwareMonitorLib): not in this build; the Sensors tab keeps its ACPI view' }
    } catch { Write-Log ('   DETAILED SENSORS NOT IN THIS BUILD: ' + $_.Exception.Message) }
    Save-IbText (Join-Path $sys32 'ianitor-build.txt') ('build {0}  {1}  WinPE {2}  (Build-Ianitor){3}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm'), [char]0x00B7, $adk.PeVersion, "`r`n")
    $cairoSettings = [ordered]@{ IsFirstRun = $false; DesktopBackgroundType = 'cairoImageWallpaper'
        CairoBackgroundImagePath = 'X:\Windows\Web\Ianitor\desktop.png'; CairoBackgroundImageStyle = 3
        DesktopDirectory = 'X:\Windows\Web\Ianitor\Desktop'; EnableDynamicDesktop = $false
        DesktopLabelPosition = 1   # an INTEGER (a string broke the whole file, VM 28 Nov)
        EnableMenuExtraVolume = $false; EnableMenuExtraActionCenter = $false; EnableMenuExtraSearch = $false
        TimeFormat = 'ddd d MMM yyyy  HH:mm' }
    if ($haveTheme) { $cairoSettings['Theme'] = 'Ianitor' }   # a string: the theme file name without .xaml
    Save-IbText (Join-Path $local 'settings.json') ($cairoSettings | ConvertTo-Json -Compress)
    # the Programs menu, layout B (Erlend, 1 Dec 2026: "Cairo - B"): the PANEL's groups. RodaPE splits a category name at
    # ": " into the section heading (one column each: Rescue, Temp Work, Install) and the group heading. Each tool once,
    # in its first panel group; entries only for tools that are in this build; empty groups are left out.
    $psExe = 'X:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'
    function Own([string]$Label, [string]$File) { return , @($Label, $psExe, ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "X:\Windows\Web\Ianitor\' + $File + '"')) }
    function Prog([string]$Id, [string]$Label, [string]$ExeArgs) {
        if (-not $placed[$Id]) { return $null }
        $t = Get-IbTool $Id
        return , @($Label, ('X:\Program Files\' + $t.pe.folder + $bs + $t.pe.exe), $ExeArgs)
    }
    $menuLnk = 'X:\Windows\Web\Ianitor\IanitorPE menu.lnk'
    $apps = [ordered]@{
        # 225A: Disks and Sensors are two tools (the file names stay); 201A: the Hardware tool takes over from Sensors
        # (its "Sensors and stress" page); without it in the build, the Sensors window keeps its entry
        'Rescue: Component and OS testing' = @((Own 'Disks' 'ianitor-disks-hardware.ps1'),
                               $(if ($newTool.hardware) { (Own 'Hardware' 'ianitor-hardware.ps1') } else { (Own 'Sensors' 'ianitor-sensors.ps1') }),
                               (Prog 'crystaldiskinfo' 'CrystalDiskInfo' ''),
                               (Own 'Minidump Reader' 'ianitor-minidump.ps1'), (Own 'Logs' 'ianitor-logs.ps1'))
        'Rescue: Data retrieval' = @((Prog 'dossier' 'Dossier' ''), (Prog 'dmde' 'DMDE' ''),
                               $(if ($placed['testdisk']) { , @('PhotoRec', 'X:\Program Files\TestDisk\qphotorec_win.exe', '-stylesheet "X:\Program Files\TestDisk\ianitor-qt.qss"') }),
                               (Own 'Rescue Record' 'ianitor-keyfinder.ps1'))
        'Rescue: Repair' = @((Prog 'testdisk' 'TestDisk' ''), @('Registry Editor', 'X:\Windows\regedit.exe'),
                               (Own 'Boot repair' 'ianitor-bootfix.ps1'), (Own 'Windows repair' 'ianitor-winrepair.ps1'),
                               # 212A: PEroxide dejunker after Windows repair (PEroxide wiring note); Virus scan and Startup
                               # doctor beside it until Erlend wants a group of their own
                               $(if ($newTool.peroxide) { (Own 'PEroxide dejunker' 'ianitor-peroxide.ps1') }),
                               $(if ($newTool.virusscan) { (Own 'Virus scan' 'ianitor-virusscan.ps1') }),
                               $(if ($newTool.startupdoctor) { (Own 'Startup doctor' 'ianitor-startupdoctor.ps1') }),
                               (Own 'Account unlock' 'ianitor-accountunlock.ps1'),
                               @('Command Prompt', 'X:\Windows\System32\cmd.exe'), @('PowerShell', $psExe))
        # Dossier's OWN notepad (29 Nov): `dossier edit <file>`; a file that does not exist opens empty
        'Temp Work: Files' = @((Prog 'dossier' 'Notepad (Dossier)' 'edit X:\untitled.txt'), (Prog 'sumatra' 'Sumatra PDF' ''))
        'Temp Work: Internet' = @()
        'Install' = @(@('IanitorPE menu', $menuLnk), (Prog 'macrorit' 'Partition Expert' ''), (Own 'Footgun (wipe a disk)' 'ianitor-footgun.ps1'))
        'About'            = @((Own 'What is this?' 'ianitor-aboutpe.ps1'), (Own 'Documentation' 'ianitor-docs.ps1'), (Own 'Changelog' 'ianitor-changelog.ps1'), (Own 'Contact' 'ianitor-contact.ps1'))
    }
    if (-not $noWifi) { $apps['Temp Work: Internet'] = @(, (Own 'Wi-Fi' 'ianitor-wifi.ps1')) }
    foreach ($c in @($apps.Keys)) { $apps[$c] = @($apps[$c] | Where-Object { $_ }) }
    foreach ($c in @($apps.Keys)) { if (@($apps[$c]).Count -eq 0) { $apps.Remove($c) } }
    # (-Plan builds the same lists and files, writes the text files to <work>\plan\ and makes no shortcuts)
    $ws = $null; if (-not $Plan) { $ws = New-Object -ComObject WScript.Shell }
    $progDir = Join-Path $web 'Programs'; if ($ws) { New-Item -ItemType Directory -Force -Path $progDir | Out-Null }
    if ($true) {
        foreach ($c in @($apps.Keys)) {
            $list = @()
            foreach ($a in $apps[$c]) {
                if ($a.Count -ge 3 -and $a[2]) {
                    # Cairo does not pass <Target> as arguments (VM 30 Nov): entries with arguments get a real .lnk
                    $base = ($a[0] -replace '[\\/:*?"<>|]', '').Trim()
                    if ($ws) {
                        $lnk = $ws.CreateShortcut((Join-Path $progDir ($base + '.lnk')))
                        $lnk.TargetPath = $a[1]; $lnk.Arguments = $a[2]; $lnk.WorkingDirectory = Split-Path $a[1]
                        if ($a[2] -match 'Web\\Ianitor\\(.+)\.ps1') {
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
        Save-IbText (Join-Path $cairoDir 'about-menu.txt') (($aboutTxt -join "`r`n") + "`r`n")
        $apps.Remove('About')
        # the left-most top-bar button (Erlend, 1 Dec 2026, 173B: the doorway + "Ianitor") opens the system menu; RodaPE
        # puts the lines of system-menu.txt (same format) at its top
        Save-IbText (Join-Path $cairoDir 'system-menu.txt') ((@('# RodaPE system menu, top entries (written by Build-Ianitor.ps1): Label|Target|Arguments', ('IanitorPE panel|' + $menuLnk)) -join "`r`n") + "`r`n")
        $esc = { param($s) [Security.SecurityElement]::Escape($s) }
        $x = @('<CategoryList>')   # NO xml declaration: Cairo takes ChildNodes[0] as the root (VM 28 Nov)
        foreach ($c in $apps.Keys) {
            $x += ('  <Category Name="' + (& $esc $c) + '" ShowInMenu="True" Type="0">')
            foreach ($a in $apps[$c]) { $x += ('    <Application AskAlwaysAdmin="False" AlwaysAdmin="False" AllowRunAsAdmin="False"><Name>' + (& $esc $a[0]) + '</Name><Path>' + (& $esc $a[1]) + '</Path><Target></Target></Application>') }
            $x += '  </Category>'
        }
        $x += '  <Category Name="Uncategorized" ShowInMenu="False" Type="2"></Category>'
        $x += '  <Category Name="Quick Launch" ShowInMenu="False" Type="3">', '  </Category>', '</CategoryList>'
        Save-IbText (Join-Path $prof 'AppData\Roaming\CairoAppConfig.xml') (($x -join "`r`n") + "`r`n")
    }
    if ($ws) {
        # the desktop: Dossier, Command prompt, PowerShell + the IanitorPE menu doorway
        $webDesk = Join-Path $web 'Desktop'; New-Item -ItemType Directory -Force -Path $webDesk | Out-Null
        $desk = @(@('Command prompt', 'X:\Windows\System32\cmd.exe'), @('PowerShell', $psExe))
        if ($placed['dossier']) { $desk = @(, @('Dossier', 'X:\Program Files\Dossier\dossier.exe')) + $desk }
        # NOT $s: PowerShell names ignore case, so $s IS the settings $S (it wiped $S in every real build until 1 Dec
        # 2026: the ISO and stick steps then read nothing and were skipped, and the stick parts step failed)
        foreach ($dk in $desk) {
            foreach ($d in @((Join-Path $prof 'Desktop'), $webDesk)) {
                $lnk = $ws.CreateShortcut((Join-Path $d ($dk[0] + '.lnk'))); $lnk.TargetPath = $dk[1]; $lnk.WorkingDirectory = Split-Path $dk[1]; $lnk.Save()
            }
        }
        foreach ($to in @((Join-Path $prof 'Desktop\IanitorPE menu.lnk'), (Join-Path $webDesk 'IanitorPE menu.lnk'), (Join-Path $web 'IanitorPE menu.lnk'))) {
            $lnk = $ws.CreateShortcut($to); $lnk.TargetPath = $psExe
            $lnk.Arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File X:\Windows\System32\ianitor-menu.ps1'
            $lnk.WorkingDirectory = 'X:\Windows\System32'; $lnk.IconLocation = 'X:\Windows\Web\Ianitor\ianitor.ico,0'; $lnk.WindowStyle = 7
            $lnk.Description = 'Show the IanitorPE menu'; $lnk.Save()
        }
    }
    Write-Log ('   menus: ' + (@($apps.Keys) -join ', ') + '; desktop: Dossier, Command prompt, PowerShell, IanitorPE menu')

    Step $false 'Adding the start scripts (winpeshl.ini, scratch space, time zone)'
    foreach ($f in @('ianitor-menu.ps1', 'ianitor-menu.cmd', 'ianitor-isotest.cmd', 'ianitor-dllprobe.ps1', 'ianitor-dllprobe.txt', 'ianitor-notae.ps1', 'ianitor-override.ps1', 'ianitor-check.ps1')) {
        Write-CrlfFile (Join-Path $sys32 $f) (Test-IbScript (Join-Path $src.Panel $f))
    }
    Write-CrlfFile (Join-Path $sys32 'w11ppi-start.cmd') (Test-IbScript $src.StartCmd)
    $ps = '%SYSTEMROOT%\System32\WindowsPowerShell\v1.0\powershell.exe'
    $wifiStep = $(if ($noWifi) { '' } else { $ps + ' -NoProfile -ExecutionPolicy Bypass -File %SYSTEMROOT%\System32\ianitor-wifi-up.ps1 >nul 2>&1 & ' })
    # network log (2 Dec, Erlend A): after the Wi-Fi start; it hands its 90 s wait to a hidden copy and returns at once.
    # NEW, so NON-FATAL: without the script the line stays as before.
    $netStep = ''
    try {
        Write-CrlfFile (Join-Path $sys32 'ianitor-netlog.ps1') (Test-IbScript (Join-Path $src.Panel 'ianitor-netlog.ps1'))
        $netStep = $ps + ' -NoProfile -ExecutionPolicy Bypass -File %SYSTEMROOT%\System32\ianitor-netlog.ps1 >nul 2>&1 & '
        Write-Log '   network log: ianitor-netlog.ps1 after the Wi-Fi start (stick \ianitorpe\logs\network-*.txt)'
    } catch { Write-Log ('   network log NOT in this build: ' + $_.Exception.Message) }
    $bgLine = '%SYSTEMROOT%\System32\cmd.exe, /c title Ianitor & ' + $ps + ' -NoProfile -ExecutionPolicy Bypass -File %SYSTEMROOT%\System32\ianitor-override.ps1 >nul 2>&1 & ' + $wifiStep + $netStep + $ps +' -NoProfile -ExecutionPolicy Bypass -File %SYSTEMROOT%\System32\ianitor-notae.ps1 2>> X:\ianitor-notae-err.log'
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
    } catch { Write-Log ('   FIREWALL SERVICE NOT DISABLED (it stays as it was): ' + $_.Exception.Message) }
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
    } catch { Write-Log ('   firewall answer file NOT written (firewall stays on): ' + $_.Exception.Message) }
    # boot watch (1 Dec 2026, the blue hang): wpeinit runs under ianitor-bootwatch.ps1 (timestamped lines, wpeinit.log +
    # setupapi logs to <stick>\ianitorpe\logs\boot every 15 s, goes on after 180 s); "|| wpeinit" runs the plain wpeinit
    # if the watch cannot start it. NON-FATAL: any problem here keeps the plain wpeinit line.
    $wpeLine = '%SYSTEMROOT%\System32\wpeinit.exe' + $wpeUnattend
    try {
        Write-CrlfFile (Join-Path $sys32 'ianitor-bootwatch.ps1') (Test-IbScript (Join-Path $src.Panel 'ianitor-bootwatch.ps1'))
        $wpeLine = '%SYSTEMROOT%\System32\cmd.exe, /c title Ianitor - starting Windows PE & ' + $ps + ' -NoProfile -ExecutionPolicy Bypass -File %SYSTEMROOT%\System32\ianitor-bootwatch.ps1 || %SYSTEMROOT%\System32\wpeinit.exe' + $wpeUnattend
        Write-Log '   boot watch: wpeinit runs under ianitor-bootwatch.ps1'
    } catch { Write-Log ('   boot watch NOT in this build, plain wpeinit: ' + $_.Exception.Message) }
    Write-CrlfFile (Join-Path $sys32 'winpeshl.ini') ('[LaunchApps]' + "`r`n" + $wpeLine + "`r`n" + $bgLine + "`r`n" + $menuLine + "`r`n")
    Invoke-Dism @(('/Image:' + $mount), '/Set-ScratchSpace:512')
    $tz = $(if ($S.Contains('TimeZone') -and $S.TimeZone) { [string]$S.TimeZone } else { 'W. Europe Standard Time' })
    Invoke-Dism @(('/Image:' + $mount), ('/Set-TimeZone:' + $tz))

    Step $false 'Saving the image (DISM unmount and commit)'
    Invoke-Dism @('/Unmount-Image', ('/MountDir:' + $mount), '/Commit')
    $mounted = $false
    if (-not $Plan) { Write-Log ('   boot.wim {0:n0} MB' -f ((Get-Item $wim).Length / 1MB)); Write-IbOut ('IANITOR-OUTPUT ' + $wim) }

    # the stick parts (212A): <output>\stick\ianitorpe\... = what goes on the stick's data partition beside the PE. NEW, so
    # NON-FATAL per part; ClamAV's signatures are never staged (the stick's own freshclam fetches them, 76C).
    $stage = Join-Path $S.OutputDir 'stick'
    $stickParts = @($tools.Keys | Where-Object { (Get-IbTool $_).stick })
    Step $true $(if ($stickParts.Count) { 'Staging the stick parts (' + ($stickParts -join ', ') + ')' } else { 'Stick parts: none in this build' })
    if ($stickParts.Count) {
        try {
            $stageIan = Join-Path $stage 'ianitorpe'
            if ((Test-Path -LiteralPath $stageIan) -and -not $Plan) { Remove-Item -LiteralPath $stageIan -Recurse -Force }
            Write-Log ('   ' + $(if ($Plan) { 'would stage in ' } else { 'staging in ' }) + $stage)
        } catch { Write-Log ('   OLD STICK PARTS NOT CLEARED: ' + $_.Exception.Message) }
        foreach ($id in $stickParts) {
            $t = Get-IbTool $id
            try {
                $xd = @('/XD', '.git', '__pycache__'); if ($id -eq 'clamav') { $xd += 'db' }   # never a local signature db
                Copy-IbTree $tools[$id] (Join-Path $stage $t.stick) $xd
                Write-Log ('   ' + $t.name + ' -> <stick>' + $bs + $t.stick)
            } catch { Write-Log ('   ' + $t.name + ' NOT ON THE STICK: ' + $_.Exception.Message) }
        }
        try {
            if ($stickParts -contains 'peroxide-engine' -or $stickParts -contains 'peroxide-source') {
                # our patch set beside BleachBit's source: together they are the Corresponding Source (GPL-3, section 6)
                Copy-IbTree (Join-Path $S.RepoRoot 'peroxide') (Join-Path $stage 'ianitorpe\peroxide\source\peroxide') @('/XD', '__pycache__')
            }
            if ($stickParts -contains 'clamav') {
                $fc = Join-Path $S.RepoRoot 'clamav\conf\freshclam.conf'
                if (-not (Test-Path -LiteralPath $fc)) { throw ('missing ' + $fc) }
                if (-not $Plan) { New-Item -ItemType Directory -Force -Path (Join-Path $stage 'ianitorpe\clamav\conf') | Out-Null; Copy-Item -LiteralPath $fc -Destination (Join-Path $stage 'ianitorpe\clamav\conf') -Force }
                Write-Log '   freshclam.conf -> <stick>\ianitorpe\clamav\conf (signatures: the stick fetches its own)'
            }
        } catch { Write-Log ('   STICK PART NOT STAGED: ' + $_.Exception.Message) }
        if (-not $Plan) { Write-IbOut ('IANITOR-OUTPUT ' + $stage) }
    }

    Step $true $(if ($S.Output.Iso) { 'Making the ISO (MakeWinPEMedia)' } else { 'ISO: not asked for' })
    if ($S.Output.Iso) {
        if (-not $Plan) { New-Item -ItemType Directory -Force -Path $S.OutputDir | Out-Null }
        $iso = Join-Path $S.OutputDir $S.Output.IsoName
        $mk = Join-Path $work 'makemedia-run.cmd'
        Write-CrlfFile $mk ('@echo off' + "`r`n" + 'call "' + $adk.Root + '\Deployment Tools\DandISetEnv.bat" >nul' + "`r`n" + 'MakeWinPEMedia /ISO /F "' + $pe + '" "' + $iso + '"' + "`r`n")
        if (-not $Plan) {
            & cmd.exe /c $mk | ForEach-Object { Write-Log ('   ' + $_) }
            if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $iso)) { throw ('MakeWinPEMedia /ISO failed (exit ' + $LASTEXITCODE + ')') }
            Copy-Item -LiteralPath $wim -Destination (Join-Path $S.OutputDir 'boot.wim') -Force
            Write-IbOut ('IANITOR-OUTPUT ' + $iso)
        } else { Write-Log ('   -> ' + $iso) }
    }

    $stick = $S.Output.Stick
    Step $false $(if ($stick) { 'Writing the USB stick (MakeWinPEMedia, erases it)' } else { 'USB stick: not asked for' })
    if ($stick) {
        # the disk must still be the one the user confirmed: same number, still USB, same serial
        $d = Get-Disk -Number $stick.Number -ErrorAction SilentlyContinue
        if (-not $d -or $d.BusType -ne 'USB' -or ([string]$d.SerialNumber).Trim() -ne [string]$stick.Serial -or $d.IsBoot -or $d.IsSystem) { throw ('disk ' + $stick.Number + ' is no longer the USB stick you confirmed; nothing was written to it') }
        $mk = Join-Path $work 'makemedia-ufd.cmd'
        Write-CrlfFile $mk ('@echo off' + "`r`n" + 'call "' + $adk.Root + '\Deployment Tools\DandISetEnv.bat" >nul' + "`r`n" + 'MakeWinPEMedia /UFD /F "' + $pe + '" ' + $stick.Letter + ':' + "`r`n")
        if (-not $Plan) {
            & cmd.exe /c $mk | ForEach-Object { Write-Log ('   ' + $_) }
            if ($LASTEXITCODE -ne 0) { throw ('MakeWinPEMedia /UFD failed (exit ' + $LASTEXITCODE + ')') }
            Write-IbOut ('IANITOR-OUTPUT ' + $stick.Letter + ':')
        }
        # the stick parts (212A) beside the PE; NEW, so NON-FATAL (the stick still boots without them)
        $stageIan = Join-Path $stage 'ianitorpe'
        if ($stickParts.Count) {
            try { Copy-IbTree $stageIan ($stick.Letter + ':' + $bs + 'ianitorpe') @(); Write-Log ('   stick parts -> ' + $stick.Letter + ':\ianitorpe') }
            catch { Write-Log ('   STICK PARTS NOT COPIED to ' + $stick.Letter + ': ' + $_.Exception.Message) }
        }
    }

    Write-Log ('Done' + $(if ($Plan) { ' (plan only)' } else { '' }) + '. Log: ' + $script:Log)
    Write-IbResult ok $(if ($Plan) { 'Plan checked: every input is in place.' } else { 'Ianitor is built: ' + $wim })
    $code = 0
} catch {
    Write-Log ('FAILED: ' + $_.Exception.Message)
    if ($mounted) {
        Write-Log 'discarding the open image'
        $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        & $adk.Dism '/Unmount-Image' ('/MountDir:' + $mount) '/Discard' 2>&1 | ForEach-Object { Write-Log ('   ' + $_) }
        $ErrorActionPreference = $eap
    }
    Write-IbResult fail ($_.Exception.Message + $(if ($mounted) { ' The image was discarded.' } else { '' }))
    $code = 1
} finally {
    if ($isoMounted) { try { Dismount-DiskImage -ImagePath $isoMounted | Out-Null } catch { } }
}
exit $code
