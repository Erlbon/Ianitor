# New-IanitorLiberNtOverlay.ps1 - puts Ianitor into a LiberNT live CD without changing LiberNT's source.
# Writes <Out>\root (the files, laid out as on the CD), <Out>\livecd-files.lst and <Out>\livecd-run.inf. Then build
# LiberNT with -DLIVECD_EXTRA_FILE_LIST=<Out>/livecd-files.lst -DLIVECD_EXTRA_REGISTRY_INF=<Out>/livecd-run.inf
# and, with -ToolsCache, "-DBOOTLOADER_MEMORY_TEST=<Out>/root/Program Files/MemTest86+/memtest.efi"
#   -PwshZip  PowerShell 7 win-x64 zip     -IcuMsi  LiberNT's amd64 ICU MSI     -Out  a new folder
#   -ToolsCache  a folder: also puts every tool of tools-manifest.json on the CD, laid out as in the PE (downloads, hash
#   checked, into <ToolsCache>\<id>), and the source of the parts without an official repository on GitHub (boot\source).
#   SOURCES.md on the CD links to the source of the others.
# Lists use relative paths, so a build in WSL reads them through /mnt. ASCII only.
param([Parameter(Mandatory)][string]$PwshZip, [Parameter(Mandatory)][string]$IcuMsi, [Parameter(Mandatory)][string]$Out, [string]$ToolsCache)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'IanitorBuild.ps1')
if (Test-Path -LiteralPath $Out) { throw "-Out exists already: $Out" }
$Out = (New-Item -ItemType Directory -Path $Out).FullName
$root = Join-Path $Out 'root'

# "reactos" is what the LiberNT build calls the Windows folder
$web = Join-Path $root 'reactos\Web\Ianitor'
$sys = Join-Path $root 'reactos\system32'
$own = Join-Path $root 'Ianitor'
New-Item -ItemType Directory -Path $web, $sys, (Join-Path $own 'icu'), (Join-Path $own 'pwsh') | Out-Null
Copy-Item -Path (Join-Path $repo 'owntools\*') -Destination $web -Recurse
foreach ($f in 'samreset\samreset.ps1', 'footgun\IanitorWipe.ps1', 'footgun\IanitorWipeWorker.ps1',
    'footgun\ianitor-footgun.ps1', 'footgun\ianitor-footgun.ico', 'art\ianitor.ico', 'art\ianitor-icon.png',
    'art\background.png') { Copy-Item -LiteralPath (Join-Path $repo $f) -Destination $web }
Copy-Item -LiteralPath (Join-Path $repo 'art\background.png') -Destination (Join-Path $web 'desktop.png')
Copy-Item -Path (Join-Path $repo 'pe\panel\*') -Destination $sys
# the start console's banner without the stick's "PE" (Erlend's logo, 26 Dec 2026)
$notae = Join-Path $sys 'ianitor-notae.ps1'
$logo = ([IO.File]::ReadAllLines((Join-Path $repo 'art\ianitor-logo.txt')) | ForEach-Object { "        '$_'" }) -join "`r`n"
$text = [IO.File]::ReadAllText($notae)
$banner = [regex]::Match($text, '(?s)(?<=\$Banner = @\(\r?\n).*?(?=\r?\n    \))')
if (-not $banner.Success) { throw 'no banner in ianitor-notae.ps1' }
[IO.File]::WriteAllText($notae, $text.Remove($banner.Index, $banner.Length).Insert($banner.Index, $logo))
[IO.File]::WriteAllText((Join-Path $sys 'ianitor-build.txt'), ('{0}  {1}  build {2:yyyy-MM-dd HH:mm}  {1}  LiberNT' -f (Get-IbVersionLabel $repo), [char]0x00B7, (Get-Date)))
Copy-Item -LiteralPath (Join-Path $repo 'pe\libernt-start.vbs'), (Join-Path $repo 'pe\libernt-start.cmd'), (Join-Path $repo 'pe\libernt-progress.ps1'), (Join-Path $repo 'pe\libernt-shortcuts.ps1'), (Join-Path $repo 'LICENSE'), (Join-Path $repo 'docs\SOURCES.md') -Destination $own
Copy-Item -LiteralPath $IcuMsi -Destination (Join-Path $own 'icu')
Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::ExtractToDirectory((Resolve-Path -LiteralPath $PwshZip).Path, (Join-Path $own 'pwsh'))

function Copy-OverlayTree([string]$From, [string]$To) {
    # the contents, not the folder: two tools can share a destination, and Copy-Item would nest the second one in it
    New-Item -ItemType Directory -Force -Path $To | Out-Null
    Get-ChildItem -LiteralPath $From -Force | Copy-Item -Destination $To -Recurse -Force
}
if ($ToolsCache) {
    $manifest = @(Read-IbManifest (Join-Path $repo 'tools-manifest.json'))
    # the CD's own RodaPE: the stick's has no fixes for LiberNT, and does not show the Recycle Bin on its desktop
    $roda = @($manifest | Where-Object { $_.id -eq 'rodape' })[0]
    $roda.url = 'https://github.com/Erlbon/Roda/releases/download/rodape-0.4.1637/rodape-0.4.1637-x64.zip'
    $roda.sha256 = '555b471d3aaa9b715b873b22e462a2acbbcfee794f6feecea426b63b84bebe64'; $roda.size = 74403121
    $pf = Join-Path $root 'Program Files'
    $placed = @{}
    $stick = Join-Path $root 'ianitorpe'
    foreach ($t in $manifest) {
        # pwsh7 is here already; a source entry or one with no download is not a program
        if ($t.helper -or $t.sourceOf -or -not $t.url -or $t.id -eq 'pwsh7') { continue }
        $dir = Join-Path $ToolsCache $t.id
        $file = Join-Path $dir ([IO.Path]::GetFileName(([Uri]$t.url).AbsolutePath))
        Save-IbDownload $t.url $file $t.sha256 ([int64]$t.size)
        $un = Join-Path $dir ('unpacked-' + $t.sha256.Substring(0, 12))
        if (-not (Test-Path -LiteralPath $un)) {
            New-Item -ItemType Directory -Path $un | Out-Null
            switch ($t.unpack) {
                'zip'  { Expand-Archive -LiteralPath $file -DestinationPath $un -Force }
                'copy' { Copy-Item -LiteralPath $file -Destination $un }
                '7z'   {
                    $zr = Join-Path $ToolsCache '7zr\7zr.exe'
                    if (-not (Test-Path -LiteralPath $zr)) { $z = @($manifest | Where-Object { $_.id -eq '7zr' })[0]; Save-IbDownload $z.url $zr $z.sha256 ([int64]$z.size) }
                    & $zr x -y ('-o' + $un) $file | Out-Null
                    if ($LASTEXITCODE -ne 0) { throw ('7zr could not open ' + $file) }
                }
            }
        }
        if ($t.pe -and $t.pe.folder -eq 'system32') {
            foreach ($f in '7z.exe', '7z.dll') { Copy-Item -LiteralPath (Join-Path $un $f) -Destination $sys }
            New-Item -ItemType Directory -Force -Path (Join-Path $stick '7zip') | Out-Null
            Copy-Item -LiteralPath (Join-Path $un 'License.txt') -Destination (Join-Path $stick '7zip')
        } elseif ($t.pe) {
            Copy-OverlayTree (Get-IbPeFrom $t $un) (Join-Path $pf $t.pe.folder)
            $placed[$t.id] = $true
        } elseif ($t.stick) {
            Copy-OverlayTree $un (Join-Path $root $t.stick)
        } elseif ($t.id -eq 'lhm') {
            # flat in lhm\, where IanitorLhm looks. The DLLs in the zip are for Windows PowerShell and fail in the CD's
            # PowerShell 7, so the CD gets the .NET 10 files of the same versions; PowerShell has the System.* ones itself
            $to = Join-Path $web 'lhm'
            New-Item -ItemType Directory -Force -Path $to | Out-Null
            Copy-Item -LiteralPath (Join-Path $un 'PawnIO_setup.exe') -Destination $to
            foreach ($p in @(
                    @('LibreHardwareMonitorLib', '0.9.6', 'runtimes/win-x64/lib/net10.0', '60db5e0d9135f4658b385cae139d3b9eaeac0a8e867d322d20b5dbe4c4039197'),
                    @('DiskInfoToolkit', '1.1.2', 'lib/net10.0', 'a997f0b3701e20b2ab9296e07ee4f74f877e75015277fb6bd314ade1e2c4db13'),
                    @('RAMSPDToolkit-NDD', '1.4.2', 'lib/net10.0', '57c893824a68c71538055f242586616d4205a671c300897c21b2a6f88270ce64'),
                    @('BlackSharp.Core', '1.0.7', 'lib/net10.0', '4f713fe18ee7c85a7c49f28309adaa815714333326aa81fd4d4a81619ecaa0ab'),
                    @('HidSharp', '2.6.4', 'lib/netstandard2.0', 'cf55d4b4d7b42dc1d8496b7b592ba00d1ecd48a70bc07bd8dabd3e9976d108e7'))) {
                $name = $p[0].ToLowerInvariant()
                $pkg = Join-Path $dir ($name + '.' + $p[1] + '.nupkg')
                Save-IbDownload ('https://api.nuget.org/v3-flatcontainer/{0}/{1}/{0}.{1}.nupkg' -f $name, $p[1]) $pkg $p[3]
                $zip = [IO.Compression.ZipFile]::OpenRead($pkg)
                try { [IO.Compression.ZipFileExtensions]::ExtractToFile($zip.GetEntry($p[2] + '/' + $p[0] + '.dll'), (Join-Path $to ($p[0] + '.dll'))) } finally { $zip.Dispose() }
            }
        } elseif ($t.web) {
            Copy-OverlayTree $un (Join-Path $web $t.web)
        }
    }
    # the source of the parts that have no official repository on GitHub (docs\SOURCES.md). In boot\, because LiberNT's
    # build packs the other folders into boot.wim, which is loaded into memory
    $srcTo = Join-Path $root 'boot\source'
    New-Item -ItemType Directory -Path $srcTo | Out-Null
    foreach ($s in @(
            @('effigi-source', @('ddrescue-1.30.tar.lz', 'gptfdisk-1.0.10.2-e32052d.tar.gz', 'libiconv-1.19.1-1.src.tar.zst', 'gettext-0.22.5-1.src.tar.zst')),
            @('effigi-qemu-source', @('mingw-w64-gettext-1.0-1.src.tar.zst', 'mingw-w64-gmp-6.3.0-2.src.tar.zst', 'mingw-w64-libiconv-1.19-1.src.tar.zst',
                'mingw-w64-libtasn1-4.21.0-1.src.tar.zst', 'mingw-w64-libunistring-1.4.2-1.src.tar.zst')))) {
        $t = @($manifest | Where-Object { $_.id -eq $s[0] })[0]
        $file = Join-Path $ToolsCache ($t.id + '\' + $t.id + '.zip')
        Save-IbDownload $t.url $file $t.sha256 ([int64]$t.size)
        $zip = [IO.Compression.ZipFile]::OpenRead($file)
        try { foreach ($n in $s[1]) { [IO.Compression.ZipFileExtensions]::ExtractToFile($zip.GetEntry($n), (Join-Path $srcTo $n)) } } finally { $zip.Dispose() }
    }
    # uefisettings, for BIOS settings: our build, which finds the list that only LiberNT keeps (uefisettings\README.md)
    $uefi = Join-Path $ToolsCache 'uefisettings\uefisettings.exe'
    Save-IbDownload 'https://github.com/Erlbon/Ianitor/releases/download/tools-2026-12-27/uefisettings.exe' $uefi '5c4d84466ee0466a67e7445471145da1e7974d4f4b4ffd257ac1b5d3029f1a83' 3868672
    $uefiTo = Join-Path $pf 'UefiSettings'
    New-Item -ItemType Directory -Force -Path $uefiTo | Out-Null
    Copy-Item -LiteralPath $uefi, (Join-Path $repo 'uefisettings\LICENSE.txt') -Destination $uefiTo
    # MemTest86+: LiberNT's boot menu starts it, and the BIOS settings tool and the Memory test tile ask for it
    $mt = Join-Path $ToolsCache 'memtest\mt86plus_9.20.binaries.zip'
    Save-IbDownload 'https://memtest.org/download/v9.20/mt86plus_9.20.binaries.zip' $mt '343618e528bc8960c29a99eed86a35b78f39f39cf15ca21395e4876b26e5b3e3' 500857
    $mtTo = Join-Path $pf 'MemTest86+'
    New-Item -ItemType Directory -Force -Path $mtTo | Out-Null
    $zip = [IO.Compression.ZipFile]::OpenRead($mt)
    # the unsigned one: the signed one has a wrong image checksum, and LiberNT's boot manager refuses that
    try { [IO.Compression.ZipFileExtensions]::ExtractToFile($zip.GetEntry('mt86p_920_x86_64_unsigned'), (Join-Path $mtTo 'memtest.efi')) } finally { $zip.Dispose() }
    # the licence texts that the downloads do not have (the GPL is one text for every program that uses it)
    Copy-OverlayTree (Join-Path $repo 'effigi\licenses') (Join-Path $web 'effigi\licenses')
    Copy-OverlayTree (Join-Path $repo 'lhm\licenses') (Join-Path $web 'lhm\licenses')
    Copy-OverlayTree (Join-Path $repo 'bitlocker\licenses') (Join-Path $stick 'bitlocker\licenses')
    foreach ($l in @(
            @('theming\gdu\LICENSE.md', 'gdu\LICENSE.md'), @('theming\vigil\LICENSE.txt', 'Vigil\LICENSE.txt'),
            @('theming\vigil\THIRD-PARTY-NOTICES.md', 'Vigil\THIRD-PARTY-NOTICES.md'), @('theming\vigil\LICENSE.txt', 'Roda\LICENSE.txt'),
            @('effigi\licenses\GPLv3.txt', 'Dossier\LICENSE.txt'), @('effigi\licenses\GPLv3.txt', 'WinDirStat\LICENSE.txt'),
            @('effigi\licenses\ddrescue-GPL.txt', 'MemTest86+\LICENSE.txt'))) {
        Copy-Item -LiteralPath (Join-Path $repo $l[0]) -Destination (Join-Path $pf $l[1])
    }
    # Roda, which the panel starts: the settings it runs with on the stick, so no first-run welcome
    $rodaLocal = Join-Path $sys 'config\systemprofile\AppData\Local\Roda'
    New-Item -ItemType Directory -Force -Path $rodaLocal | Out-Null
    $rodaSettings = Get-IbRodaSettings
    $rodaSettings['Theme'] = 'Ianitor'
    $rodaSettings['MenuBrandText'] = 'Ianitor'   # without it, Roda's menu button says IanitorPE
    $rodaSettings['EnableDesktop'] = $true   # Roda is the shell here, so nothing else draws the desktop icons
    [IO.File]::WriteAllText((Join-Path $rodaLocal 'settings.json'), ($rodaSettings | ConvertTo-Json -Compress))
    # and its menus, the same as on the stick, with the CD's PowerShell
    $psExe = 'X:\Ianitor\pwsh\pwsh.exe'
    $prof = Join-Path $sys 'config\systemprofile'
    New-Item -ItemType Directory -Force -Path (Join-Path $prof 'AppData\Roaming\Roda') | Out-Null
    [IO.File]::WriteAllText((Join-Path $web 'ianitor-run.vbs'), (Get-IbRodaLauncher $psExe), [Text.Encoding]::ASCII)
    $newTool = @{ peroxide = $true; virusscan = $true; startupdoctor = $true; hardware = $true; unformat = $true
        apptransfer = $true; effigi = (Test-Path -LiteralPath (Join-Path $web 'effigi\ddrescue.exe')); pwsh7 = $false; bios = $true; vigil = [bool]$placed['vigil']
        testdisk = [bool]$placed['testdisk']; photorec = [bool]$placed['testdisk']
        diskspace = [bool]($placed['gdu'] -or $placed['windirstat']) }
    $rodaDir = Join-Path $pf 'Roda'
    # (its shortcuts are only listed: LiberNT's shell cannot read ones made here, so libernt-shortcuts.ps1 makes them at the start)
    $menus = Write-IbRodaMenus -Web $web -RodaDir $rodaDir -Prof $prof -PsExe $psExe -Manifest $manifest -Placed $placed -NewTool $newTool `
        -Quiet $true -Wifi $false -FindFiles (Test-Path -LiteralPath (Join-Path $rodaDir 'RodaFind.exe')) -Shell $null
    [IO.File]::WriteAllLines((Join-Path $own 'shortcuts.txt'), [string[]]$menus.Links)
    # LiberNT's stand-ins for Calibri, Segoe UI and Tahoma have no U+25CF, WPF's password dot: a network key typed in Roda was invisible
    foreach ($theme in (Get-ChildItem -LiteralPath (Join-Path $rodaDir 'Themes') -Filter *.xaml).FullName) {
        $xaml = [IO.File]::ReadAllText($theme)
        $end = $xaml.LastIndexOf('</ResourceDictionary>')
        if ($end -lt 0) { throw "not a theme: $theme" }
        [IO.File]::WriteAllText($theme, $xaml.Insert($end, "    <Style TargetType=`"PasswordBox`"><Setter Property=`"PasswordChar`" Value=`"&#x2022;`" /></Style>`r`n"), [Text.Encoding]::UTF8)
    }
    # what Build-Ianitor stages beside them on the stick: the id the tools find the stick by, and our own parts
    New-Item -ItemType Directory -Force -Path $stick | Out-Null
    [IO.File]::WriteAllText((Join-Path $stick 'stick.id'), "IanitorPE stick, made by the LiberNT overlay`r`n")
    Copy-OverlayTree (Join-Path $repo 'recuperabit') (Join-Path $stick 'recuperabit')
    Copy-OverlayTree (Join-Path $repo 'evtx') (Join-Path $stick 'evtx')
    Copy-OverlayTree (Join-Path $repo 'peroxide') (Join-Path $stick 'peroxide\source\peroxide')
    New-Item -ItemType Directory -Path (Join-Path $stick 'clamav\conf') -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $repo 'clamav\conf\freshclam.conf') -Destination (Join-Path $stick 'clamav\conf')
}

[IO.File]::WriteAllText((Join-Path $root 'reactos\ianitor-rodashell.flag'), '')   # the panel starts Roda as the shell
# "IanitorPE" is the Windows PE stick; this system calls itself Ianitor. Latin-1 keeps every other byte as it is
$latin1 = [Text.Encoding]::GetEncoding(28591)
foreach ($f in Get-ChildItem -Path $root -Recurse -File -Include *.ps1, *.cmd, *.txt, *.xml, *.xaml, *.py, *.md, *.id) {
    $t = $latin1.GetString([IO.File]::ReadAllBytes($f.FullName))
    if ($t.Contains('IanitorPE')) { [IO.File]::WriteAllBytes($f.FullName, $latin1.GetBytes($t.Replace('IanitorPE', 'Ianitor'))) }
}

$list = foreach ($f in Get-ChildItem -LiteralPath $root -Recurse -File) {
    $rel = $f.FullName.Substring($root.Length + 1).Replace('\', '/')
    "$rel=root/$rel"
}
# CMake cannot carry these in a list, and the CD build leaves non-ASCII names behind: stop instead of losing a file
$odd = @($list | Where-Object { $_ -match '[;\[\]]|[^\x20-\x7E]' })
if ($odd) { throw ('file names the CD list cannot carry: ' + ($odd -join ', ')) }
[IO.File]::WriteAllLines((Join-Path $Out 'livecd-files.lst'), [string[]]$list)
[IO.File]::WriteAllLines((Join-Path $Out 'livecd-run.inf'), [string[]]@(
    '[Version]'
    'Signature = "$Windows NT$"'
    '[AddReg]'
    # LiberNT has no Calibri; its stand-in draws bold wider than the labels measure, and text is cut off
    'HKLM,"SOFTWARE\Microsoft\Windows NT\CurrentVersion\FontSubstitutes","Calibri",0x00000000,"Source Sans Pro"'
    # the user's shell: Ianitor's start, which ends in Roda as the shell. LiberNT's Explorer never opens its desktop first
    'HKCU,"SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon","Shell",0x00020000,"%SystemRoot%\system32\wscript.exe //B //NoLogo %SystemDrive%\Ianitor\libernt-start.vbs"'
    # Ianitor's own background from the first sign-in on, so LiberNT's blue one is not seen before the PC's facts are drawn
    'HKCU,"Control Panel\Desktop","Wallpaper",0x00020000,"%SystemRoot%\Web\Ianitor\desktop.png"'
))
'{0} files, {1:N0} MB, in {2}' -f @($list).Count, ((Get-ChildItem -LiteralPath $root -Recurse -File | Measure-Object Length -Sum).Sum / 1MB), $Out
