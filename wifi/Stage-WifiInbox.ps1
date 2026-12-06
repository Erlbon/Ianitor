<#
  Stage-WifiInbox.ps1 - Ianitor Wi-Fi, 1 Dec 2026 (wiring thread); since job 4 (6 Dec 2026) a thin wrapper.
  NOT image servicing: only reads of the Windows source and file copies into -Backend and -Work, so it may run in any
  shell (no elevation needed).
  Usage: .\Stage-WifiInbox.ps1 -Esd <install.esd, install.wim, or a folder that holds Windows\> -Seven <7z.exe>
                               -Work <scratch folder> [-Backend <this wifi folder>] [-Index <n>]

  The build engine does all of this itself now, for every Windows source (Erlend 1849A, 1850A, 6 Dec 2026): it calls
  Save-IbWifiParts (IanitorPe.ps1) into its work folder and puts the drivers on the stick. This script is for a hand
  run of Inject-WlanStack.ps1 outside the engine: it fills -Backend the way that script expects. No Python any more
  (find_catalogs.py is ported: Find-IbCatalogs), and the catalogs are the newest that hold each file (it was one
  hard-coded update level, 10.0.26100.6584).

  Output:
    <Backend>\stick-drivers\ianitorpe\drivers\wifi\<package>\   copy to the stick (\ianitorpe\drivers\wifi)
    <Backend>\wlan-stack-files\                                the Native WiFi files, used by Inject-WlanStack.ps1
    <Backend>\wifi-cat\*.cat                                   the catalogs, used by Inject-WlanStack.ps1
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string]$Esd,
    [Parameter(Mandatory)] [string]$Seven,
    [string]$Backend = $PSScriptRoot,
    [Parameter(Mandatory)] [string]$Work,
    [int]$Index = 1
)
$ErrorActionPreference = 'Stop'
function Log($m) { Write-Host ("[stage] {0}" -f $m) }
foreach ($p in @($Esd, $Seven, $Backend)) { if (-not (Test-Path $p)) { throw "missing path: $p" } }
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'IanitorPe.ps1')

# 297: -Work is emptied, so only a folder this script made (its marker file inside) or an empty one is ever removed
$marker = '.ianitor-stage-wifi-work'
function Clear-StageWork {
    if (-not (Test-Path -LiteralPath $Work)) { return }
    $items = @(Get-ChildItem -LiteralPath $Work -Force)
    if ($items.Count -and -not (Test-Path -LiteralPath (Join-Path $Work $marker))) {
        throw "-Work $Work is not empty and was not made by this script: give an empty or new scratch folder"
    }
    Remove-Item -LiteralPath $Work -Recurse -Force
}
Clear-StageWork
New-Item -ItemType Directory -Force $Work | Out-Null
[IO.File]::WriteAllText((Join-Path $Work $marker), "scratch folder of Stage-WifiInbox.ps1; removed when it is done`r`n")
$folder = Test-Path -LiteralPath $Esd -PathType Container
Log ('reading the Wi-Fi parts from ' + $Esd + $(if ($folder) { ' (in place)' } else { ', image ' + $Index }) + '...')
$r = Save-IbWifiParts $Seven $Esd $(if ($folder) { '' } else { [string]$Index }) $Work
foreach ($l in $r.Log) { Log $l }

$cache = Join-Path $Backend 'wlan-stack-files'
if (Test-Path $cache) { Remove-Item $cache -Recurse -Force }
Copy-Item (Join-Path $Work 'stack') $cache -Recurse
$catOut = Join-Path $Backend 'wifi-cat'
if (Test-Path $catOut) { Remove-Item $catOut -Recurse -Force }
Copy-Item (Join-Path $Work 'cat') $catOut -Recurse
# only the inbox folders are replaced: an extra driver folder added by hand (e.g. the laptop's own Netwtw6e, 1 Dec) stays
$dest = Join-Path $Backend 'stick-drivers\ianitorpe\drivers\wifi'
New-Item -ItemType Directory -Force $dest | Out-Null
foreach ($d in @(Get-ChildItem -LiteralPath (Join-Path $Work 'drivers') -Directory)) {
    if (Test-Path (Join-Path $dest $d.Name)) { Remove-Item (Join-Path $dest $d.Name) -Recurse -Force }
    Copy-Item $d.FullName (Join-Path $dest $d.Name) -Recurse
}
[IO.File]::WriteAllText((Join-Path $dest 'README.txt'),
    ("Ianitor Wi-Fi drivers (Windows' own, from " + $Esd + "). Staged by Stage-WifiInbox.ps1.`r`n" +
     "ianitor-wifi-up.ps1 installs only the package whose INF names this PC's Wi-Fi hardware ID (pnputil /add-driver).`r`n" +
     "To add a driver that is not here: put its folder (INF + SYS + CAT, x64) beside these.`r`n"), [Text.Encoding]::ASCII)
if (@($r.NoMui).Count) { Log ('not in this Windows (Wi-Fi goes in without them): ' + (@($r.NoMui) -join ', ')) }
if (@($r.NoCatalog).Count) { Log ("in none of this Windows' catalogs (fine for a hand-added package with its own .cat; otherwise it cannot load under Secure Boot): " + (@($r.NoCatalog) -join ', ')) }
Log ("stick folder: {0} packages, {1:n0} MB -> {2}" -f $r.Packages, ($r.Bytes / 1MB), $dest)
Clear-StageWork
Log 'done'
