# New-IanitorLiberNtOverlay.ps1 - puts Ianitor into a LiberNT live CD without changing LiberNT's source.
# Writes <Out>\root (the files, laid out as on the CD), <Out>\livecd-files.lst and <Out>\livecd-run.inf. Then build
# LiberNT with -DLIVECD_EXTRA_FILE_LIST=<Out>/livecd-files.lst -DLIVECD_EXTRA_REGISTRY_INF=<Out>/livecd-run.inf
#   -PwshZip  PowerShell 7 win-x64 zip     -IcuMsi  LiberNT's amd64 ICU MSI     -Out  a new folder
# Lists use relative paths, so a build in WSL reads them through /mnt. ASCII only.
param([Parameter(Mandatory)][string]$PwshZip, [Parameter(Mandatory)][string]$IcuMsi, [Parameter(Mandatory)][string]$Out)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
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
Copy-Item -LiteralPath (Join-Path $repo 'pe\libernt-start.cmd'), (Join-Path $repo 'LICENSE') -Destination $own
Copy-Item -LiteralPath $IcuMsi -Destination (Join-Path $own 'icu')
Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::ExtractToDirectory((Resolve-Path -LiteralPath $PwshZip).Path, (Join-Path $own 'pwsh'))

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
    'HKCU,"SOFTWARE\Microsoft\Windows\CurrentVersion\Run","Ianitor",0x00020000,"%SystemRoot%\system32\cmd.exe /c %SystemDrive%\Ianitor\libernt-start.cmd"'
))
'{0} files, {1:N0} MB, in {2}' -f @($list).Count, ((Get-ChildItem -LiteralPath $root -Recurse -File | Measure-Object Length -Sum).Sum / 1MB), $Out
