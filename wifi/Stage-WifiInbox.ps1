<#
  Stage-WifiInbox.ps1 - Ianitor Wi-Fi, 1 Dec 2026 (wiring thread). NOT image servicing: only 7-Zip reads of the
  install.esd and file copies into -Backend and -Work, so it may run in any shell (no elevation needed).
  Usage: .\Stage-WifiInbox.ps1 -Esd <install.esd> -Seven <7z.exe> -Work <scratch folder> [-Backend <this wifi folder>]

  Why: plain WinPE has no Wi-Fi hardware drivers, and the 29 Nov plan (W11DI + an SDI pack) has neither W11DI on the
  stick nor a pack. The SAME LTSC image the PE takes its DLLs from (26200.6584, index 1) carries Microsoft's inbox
  Wi-Fi miniport drivers (Intel netwtw02-10/netwew/netwns/netwsw/netwbw, Realtek rtwlan*, Qualcomm/Atheros, Broadcom,
  Marvell, Ralink). This stages them for the STICK (about 215 MB: too big for the RAM-loaded boot.wim).

  All these drivers and the Native WiFi filters (nwifi, vwififlt, vwifibus, ...) are CATALOG-signed only (no
  embedded signature; checked 1 Dec), so the PE also needs the catalogs that hold their hashes. find_catalogs.py
  finds them; Inject-WlanStack.ps1 puts them in the image's CatRoot at build time.

  Output:
    <Backend>\stick-drivers\ianitorpe\drivers\wifi\<package>\   copy to the stick's NTFS partition (\ianitorpe\drivers\wifi)
    <Backend>\wifi-cat\*.cat                                   used by Inject-WlanStack.ps1 at build time
    <Backend>\wifi-cat-map.txt                                 file -> catalog(s), for the record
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
$I = "$Index"
$fr = "$I\Windows\System32\DriverStore\FileRepository"

# --- 1. every DriverStore INF, to find the Wi-Fi miniports (*IfType = 71, IF_TYPE_IEEE80211) -----------------------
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
Log 'reading the DriverStore INFs from the esd...'
& $Seven x -y ("-o" + (Join-Path $Work 'infs')) $Esd "$fr\*\*.inf" | Out-Null
if ($LASTEXITCODE -ne 0) { throw "7z failed reading INFs (exit $LASTEXITCODE)" }
$infRoot = Join-Path $Work "infs\$fr"
# netvwifimp = the virtual (SoftAP) miniport, wnetvsc = Hyper-V: not hardware Wi-Fi
$pkgs = @(Get-ChildItem $infRoot -Recurse -File -Filter *.inf |
          Where-Object { Select-String -LiteralPath $_.FullName -Pattern '^\s*\*IfType\s*=\s*71' -Quiet } |
          ForEach-Object { $_.Directory.Name } | Sort-Object -Unique |
          Where-Object { $_ -notmatch '^(netvwifimp|wnetvsc)\.inf_' })
Log "Wi-Fi miniport packages: $($pkgs.Count)"

# --- 2. extract those packages + the Native WiFi pieces --------------------------------------------------------------
$pat = @($pkgs | ForEach-Object { "$fr\$_\*" })
& $Seven x -y ("-o" + (Join-Path $Work 'pkgs')) $Esd @pat | Out-Null
if ($LASTEXITCODE -ne 0) { throw "7z failed extracting the packages (exit $LASTEXITCODE)" }
$stack = Join-Path $Work 'stack'
$stackFiles = @("$I\Windows\System32\drivers\nwifi.sys", "$I\Windows\System32\drivers\ndisuio.sys",
                "$I\Windows\System32\drivers\vwififlt.sys", "$I\Windows\System32\drivers\WdiWiFi.sys",
                "$fr\netvwifibus.inf_amd64_ab4e111fe8221178\vwifibus.sys", "$fr\netvwifimp.inf_amd64_f582fa38c522282e\vwifimp.sys",
                "$I\Windows\INF\netnwifi.inf", "$I\Windows\INF\netvwififlt.inf", "$I\Windows\INF\ndisuio.inf",
                "$I\Windows\INF\netvwifibus.inf", "$I\Windows\INF\netvwifimp.inf")
& $Seven e -y ("-o" + $stack) $Esd @stackFiles | Out-Null
if ($LASTEXITCODE -ne 0) { throw "7z failed extracting the stack files (exit $LASTEXITCODE)" }
# the build-time cache for Inject-WlanStack.ps1 (one 7-Zip pass here instead of a dozen over the solid esd during the
# build); the .mui files are only needed there, so they are added to the cache after the catalog list is made
$cache = Join-Path $Backend 'wlan-stack-files'
if (Test-Path $cache) { Remove-Item $cache -Recurse -Force }
New-Item -ItemType Directory -Force $cache | Out-Null
Copy-Item (Join-Path $stack '*') $cache -Force
& $Seven e -y ("-o" + $cache) $Esd "$I\Windows\System32\drivers\en-US\nwifi.sys.mui" "$I\Windows\System32\drivers\en-US\ndisuio.sys.mui" | Out-Null
if ($LASTEXITCODE -ne 0) { throw "7z failed extracting the .mui files (exit $LASTEXITCODE)" }

# --- 3. the stick folder: one folder per package, plus vwifibus.sys beside each miniport ----------------------------
# Every miniport INF does Include=netvwifibus.inf + Needs=VWiFiBus.CopyFiles, which copies vwifibus.sys into the
# package's own store folder (DIRID 13). Full Windows resolves that from the inbox netvwifibus package; the PE has no
# DriverStore record of it, so a copy beside each miniport lets the install find the file in the package itself.
$dest = Join-Path $Backend 'stick-drivers\ianitorpe\drivers\wifi'
# only the inbox folders are replaced: an extra driver folder added by hand (e.g. this laptop's own Netwtw6e, 1 Dec) stays
New-Item -ItemType Directory -Force $dest | Out-Null
foreach ($p in $pkgs) {
    $src = Join-Path $Work "pkgs\$fr\$p"
    if (Test-Path (Join-Path $dest $p)) { Remove-Item (Join-Path $dest $p) -Recurse -Force }
    Copy-Item $src (Join-Path $dest $p) -Recurse -Force
    Copy-Item (Join-Path $stack 'vwifibus.sys') (Join-Path $dest $p) -Force
}
$mb = (Get-ChildItem $dest -Recurse -File | Measure-Object Length -Sum).Sum / 1MB
Log ("stick folder: {0} packages, {1:n0} MB -> {2}" -f $pkgs.Count, $mb, $dest)
[IO.File]::WriteAllText((Join-Path $dest 'README.txt'),
    ("Ianitor Wi-Fi drivers (inbox, from the LTSC install.esd 26200.6584 index $Index). Staged by Stage-WifiInbox.ps1.`r`n" +
     "ianitor-wifi-up.ps1 installs only the package whose INF names this PC's Wi-Fi hardware ID (pnputil /add-driver).`r`n" +
     "To add a driver that is not here: put its folder (INF + SYS + CAT, x64) beside these.`r`n"), [Text.Encoding]::ASCII)

# --- 4. which catalogs sign them ------------------------------------------------------------------------------------
$catDir = Join-Path $Work 'catroot'
& $Seven e -y ("-o" + $catDir) $Esd "$I\Windows\System32\CatRoot\{F750E6C3-38EE-11D1-85E5-00C04FC295EE}\*.cat" | Out-Null
if ($LASTEXITCODE -ne 0) { throw "7z failed extracting CatRoot (exit $LASTEXITCODE)" }
$targets = @(Get-ChildItem $stack -File | ForEach-Object { $_.FullName }) +
           @(Get-ChildItem $dest -Recurse -File -Include *.sys, *.inf, *.dll | ForEach-Object { $_.FullName })
$map = Join-Path $Backend 'wifi-cat-map.txt'
$argFile = Join-Path $Work 'targets.txt'
[IO.File]::WriteAllLines($argFile, [string[]]$targets, [Text.UTF8Encoding]::new($false))
& py -3 -I (Join-Path $Backend 'find_catalogs.py') $catDir $map ('@' + $argFile) | Out-Null
if ($LASTEXITCODE -ne 0) { throw "find_catalogs.py failed (exit $LASTEXITCODE)" }
$need = @{}; $missing = @()
foreach ($line in Get-Content $map) {
    $parts = $line -split "`t"
    if ($parts.Count -lt 2) { continue }
    if ($parts[1] -eq 'NOT FOUND') { $missing += $parts[0]; continue }
    $hits = @($parts[1] -split '\|')
    $cur = @($hits | Where-Object { $_ -match '10\.0\.26100\.6584\.cat$' })   # the image's own update level first
    if (-not $cur.Count) { $cur = $hits }
    foreach ($c in $cur) { $need[$c] = $true }
}
$catOut = Join-Path $Backend 'wifi-cat'
if (Test-Path $catOut) { Remove-Item $catOut -Recurse -Force }
New-Item -ItemType Directory -Force $catOut | Out-Null
foreach ($c in $need.Keys) { Copy-Item (Join-Path $catDir $c) $catOut -Force }
$ck = (Get-ChildItem $catOut -File | Measure-Object Length -Sum).Sum / 1KB
Log ("catalogs needed: {0} ({1:n0} KB) -> {2}" -f $need.Count, $ck, $catOut)
# the copies of vwifibus.sys are the same file each time; a missing hash elsewhere is worth knowing
$missing = @($missing | Sort-Object -Unique)
if ($missing.Count) { Log ("not in the esd's catalogs (fine for a hand-added package with its own .cat, e.g. Netwtw6e; otherwise it cannot load under Secure Boot): " + ($missing -join ', ')) }
Clear-StageWork
Log 'done'
