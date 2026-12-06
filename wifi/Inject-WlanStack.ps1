<#
  Inject-WlanStack.ps1 - PART A + F(registry) of the Ianitor Wi-Fi backend.

  Injects Windows' OWN WLAN stack (WLAN AutoConfig + Native WiFi + the DLL closure + service/registry keys)
  from a matching 26100 install.esd into an OFFLINE, already-mounted WinPE image. Mirrors the proven
  Build-TestPe DLL + proxy-reg pipeline (collect_pe_dlls.py, reg load/import/unload with 2>$null + exit codes).

  RUN ELEVATED, from an elevated PowerShell window (or from a build script while the image is mounted):
  offline-hive loads fail with error 87 for elevated processes Claude starts here (findings "Hive-loading trap").

  It does NOT mount/unmount the image and does NOT touch Build-TestPe.ps1 - the caller owns the mount. Pass the
  mount path (Build-TestPe's $mount). Everything it needs is extracted from the esd at build time (no pre-staged
  binaries), so it doubles as the public build step.

  Usage (standalone, image already mounted at <mount>):
    .\Inject-WlanStack.ps1 -Mount <mountDir> -Esd <install.esd> -Seven <7z.exe> `
        -Backend <this wifi folder> -PeList <list of the PE's System32 file names> -CollectTool <any existing file>
  -Esd may also be a folder that holds Windows\ (this PC's own system drive, read in place: job 4, 6 Dec 2026).

  Or from the engine (same process, image mounted): Build-Ianitor.ps1 calls it in its Wi-Fi step with every parameter,
  and since job 4 (1849A, 6 Dec 2026) makes every part itself, for every source, in its work folder: -Closure,
  -StackFiles, -Catalogs and -ServiceReg name them, -Scratch is where the keys are split. Without them the parts are
  looked for in -Backend, where Stage-WifiInbox.ps1 puts them (wlan-dll-closure, wlan-stack-files, wifi-cat,
  wlan-services.reg).

  THE GATE (spec G): none of this can be proven in Hyper-V (no Wi-Fi to pass through). Whether WlanSvc starts,
  pnputil binds a Wi-Fi miniport and it associates must be proven on a PHYSICAL laptop (see README.md, "Testing on real hardware").
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string]$Mount,
    [Parameter(Mandatory)] [string]$Esd,
    [Parameter(Mandatory)] [string]$Seven,
    [string]$Backend = $PSScriptRoot,
    [Parameter(Mandatory)] [string]$PeList,
    [int]$Index = 1,
    [Parameter(Mandatory)] [string]$CollectTool,
    [switch]$SkipSoftAp,   # drop vwifibus/vwifimp (virtual-WiFi / hosted-network); keep STA connect only
    [string]$Closure = (Join-Path $Backend 'wlan-dll-closure'),   # the WLAN DLL closure (Copy-IbDllClosure)
    [string]$StackFiles = (Join-Path $Backend 'wlan-stack-files'), # the Native WiFi files, flat (Save-IbWifiParts \stack)
    [string]$Catalogs = (Join-Path $Backend 'wifi-cat'),           # the catalogs that sign them (Save-IbWifiParts \cat)
    [string]$ServiceReg = (Join-Path $Backend 'wlan-services.reg'),# the services' keys (New-IbWlanServiceReg)
    [string]$Scratch = (Join-Path $Backend 'reg-split')            # emptied and used to import the keys one by one
)

$ErrorActionPreference = 'Stop'
function Log($m) { Write-Host ("[wlan] {0}" -f $m) }
function Close-WlanHive([string]$Name) {
    # 271: up to 5 tries with the .NET handles released first (one try left the hive loaded and the commit then failed);
    # -> $true when HKLM\<Name> is gone. Runs with ErrorActionPreference Continue (reg.exe writes to stderr).
    foreach ($try in 1..5) {
        [gc]::Collect(); [gc]::WaitForPendingFinalizers()
        reg.exe unload ('HKLM\' + $Name) 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0) { return $true }
        reg.exe query ('HKLM\' + $Name) 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) { return $true }
        Start-Sleep -Seconds 2
    }
    return $false
}

foreach ($p in @($Mount, $Esd, $Seven, $Backend, $PeList, $CollectTool)) {
    if (-not (Test-Path $p)) { throw "missing path: $p" }
}
$sys32   = Join-Path $Mount 'Windows\System32'
$drivers = Join-Path $sys32 'drivers'
$inf     = Join-Path $Mount 'Windows\INF'
if (-not (Test-Path $sys32)) { throw "not a mounted image (no System32): $Mount" }

# --- 1. DLL closure: collect from the esd if not already present, then copy into System32 (skip existing) -----------
$closure = $Closure
if (-not (Test-Path (Join-Path $closure 'wlansvc.dll'))) {
    Log 'collecting WLAN DLL closure from the esd (collect_pe_dlls.py)...'
    New-Item -ItemType Directory -Force $closure | Out-Null
    $seed = @('wlansvc.dll','wlanapi.dll','wlanmsm.dll','wlansec.dll','onex.dll','wlancfg.dll','wlanhlp.dll','wlandlg.dll','wcmsvc.dll')
    & py -3 -I $CollectTool $Seven $Esd $Index $PeList $closure @seed
    if ($LASTEXITCODE -ne 0) { throw "collect_pe_dlls.py failed (exit $LASTEXITCODE)" }
}
$added = 0
foreach ($f in Get-ChildItem $closure -Filter *.dll) {
    $to = Join-Path $sys32 $f.Name
    if (-not (Test-Path $to)) { Copy-Item $f.FullName $to; $added++ }   # never overwrite a file the PE already has
}
Log "WLAN DLLs added to System32: $added (of $((Get-ChildItem $closure -Filter *.dll).Count) in the closure)"

# --- 2. Native WiFi / NDIS drivers: extract the .sys + .mui + INF from the esd to their image paths ------------------
# inbox drivers keep the .sys in System32\drivers (not the DriverStore repo) and are catalog-signed via CatRoot.
$tmp = Join-Path $env:TEMP ('wlaninj_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force $tmp | Out-Null
$cache = $StackFiles   # Wi-Fi (1 Dec): filled from the same source (since job 4 by the engine, Save-IbWifiParts)
$folderSrc = Test-Path -LiteralPath $Esd -PathType Container   # job 4: this PC's own system drive, read in place
$script:kept = @(); $script:absent = @()
function Extract([string]$inner, [string]$destDir, [switch]$Optional) {
    $leaf = Split-Path $inner -Leaf
    # 1 Dec (main thread): the build failed with "access denied" on drivers\ndisuio.sys - ADK WinPE ships it, owned by
    # TrustedInstaller. Same rule as the DLLs above: never overwrite a file the PE already has (its own catalogs sign it).
    if (Test-Path (Join-Path $destDir $leaf)) { $script:kept += $leaf; return }
    $hit = Join-Path $cache $leaf
    $src = $null
    if (Test-Path $hit) { $src = $hit }   # Wi-Fi (1 Dec): no 7-Zip pass
    elseif ($inner -match 'FileRepository') {
        # the DriverStore folder's name ends in a hash that differs between Windows builds (job 4): only the staged copy
        throw "missing $hit : the engine stages it (Save-IbWifiParts), or run Stage-WifiInbox.ps1 first"
    } elseif ($folderSrc) {
        $p = Join-Path $Esd ($inner -replace '^\d+\\', '')
        if (Test-Path -LiteralPath $p) { $src = $p }
    } else {
        & $Seven e -y ("-o" + $tmp) $Esd $inner | Out-Null
        $p = Join-Path $tmp $leaf
        if (Test-Path $p) { $src = $p }
    }
    if (-not $src) {
        # 1848A (job 4): a Windows without English (US) has no en-US message files; Wi-Fi goes in without them
        if ($Optional) { $script:absent += $leaf; return }
        throw "not in this Windows: $inner"
    }
    New-Item -ItemType Directory -Force $destDir | Out-Null
    Copy-Item $src (Join-Path $destDir $leaf) -Force
    if ($src.StartsWith($tmp)) { Remove-Item $src -Force }
}
$I = "$Index"
Extract "$I\Windows\System32\drivers\nwifi.sys"     $drivers
Extract "$I\Windows\System32\drivers\ndisuio.sys"   $drivers
Extract "$I\Windows\System32\drivers\vwififlt.sys"  $drivers
Extract "$I\Windows\System32\drivers\en-US\nwifi.sys.mui"   (Join-Path $drivers 'en-US') -Optional
Extract "$I\Windows\System32\drivers\en-US\ndisuio.sys.mui" (Join-Path $drivers 'en-US') -Optional
foreach ($n in 'netnwifi.inf','ndisuio.inf','netvwififlt.inf') {
    Extract "$I\Windows\INF\$n" $inf
}
# Wi-Fi (1 Dec): vwifibus is NOT optional - every inbox Wi-Fi miniport INF does Include=netvwifibus.inf +
# Needs=VWiFiBus.*, so it always ships; -SkipSoftAp now drops only the SoftAP miniport vwifimp. WdiWiFi.sys (the WDI
# class driver, named by the Marvell INF) ships too; it is small and only loads when a driver asks for it.
# 1 Dec (main thread): the build may NOT create folders in DriverStore\FileRepository (Administrators have no rights
# there; the 12:3x build failed "access denied"). So vwifibus.sys/vwifimp.sys go to System32\drivers, and step 3 points
# the vwifibus service's ImagePath there instead of at the FileRepository folder the full-Windows export names.
Extract "$I\Windows\System32\DriverStore\FileRepository\netvwifibus.inf_amd64_*\vwifibus.sys" $drivers
Extract "$I\Windows\INF\netvwifibus.inf" $inf
Extract "$I\Windows\System32\drivers\WdiWiFi.sys" $drivers
if (-not $SkipSoftAp) {
    Extract "$I\Windows\System32\DriverStore\FileRepository\netvwifimp.inf_amd64_*\vwifimp.sys"   $drivers
    Extract "$I\Windows\INF\netvwifimp.inf" $inf
    Log 'native wifi drivers placed: nwifi, ndisuio, vwififlt, vwifibus, WdiWiFi, vwifimp (+INFs)'
} else {
    Log 'native wifi drivers placed: nwifi, ndisuio, vwififlt, vwifibus, WdiWiFi (+INFs) - SoftAP miniport skipped'
}
if ($script:kept.Count) { Log ('kept the PE''s own copy (not overwritten): ' + ($script:kept -join ', ')) }
if ($script:absent.Count) { Log ('not in this Windows, Wi-Fi goes in without them: ' + ($script:absent -join ', ')) }
Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue

# --- 2b. Wi-Fi (1 Dec): the CATALOGS. nwifi/vwififlt/vwifibus/ndisuio and every inbox Wi-Fi miniport are catalog-signed
# only (no embedded signature; Get-AuthenticodeSignature, 1 Dec), and the PE's own catalogs are 26100.1, so without the
# 26200.6584 catalogs that hold their hashes, code integrity refuses them under Secure Boot. The engine picks
# them by hash from the same source (Save-IbWifiParts, the newest catalog that holds each file; job 4, 6 Dec 2026). They go to CatRoot (read by code integrity at boot) and to Web\Ianitor\wifi\cat,
# where ianitor-wifi-up.ps1 registers them in the catalog database at boot (pnputil/netcfg check INFs through it).
$catSrc = $Catalogs
if (-not (Test-Path (Join-Path $catSrc '*.cat'))) { throw "missing $catSrc\*.cat : the engine makes them (Save-IbWifiParts), or run Stage-WifiInbox.ps1 first" }
$catRoot = Join-Path $sys32 'CatRoot\{F750E6C3-38EE-11D1-85E5-00C04FC295EE}'
$catRun  = Join-Path $Mount 'Windows\Web\Ianitor\wifi\cat'
New-Item -ItemType Directory -Force $catRoot, $catRun | Out-Null
$nc = 0
foreach ($c in Get-ChildItem $catSrc -Filter *.cat) {
    if (-not (Test-Path (Join-Path $catRoot $c.Name))) { Copy-Item $c.FullName $catRoot; $nc++ }
    Copy-Item $c.FullName $catRun -Force
}
Log "catalogs: $nc added to CatRoot, $((Get-ChildItem $catRun -Filter *.cat).Count) staged in Web\Ianitor\wifi\cat"

# --- 3. Service / registry keys into the OFFLINE SYSTEM hive (reg load/import/unload; 2>$null + exit codes) ---------
$reg = $ServiceReg
if (-not (Test-Path $reg)) { throw "missing $reg : the engine makes it from this PC's registry (New-IbWlanServiceReg)" }
$sysHive = Join-Path $sys32 'config\SYSTEM'
$eapWas = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
reg.exe load 'HKLM\IANITOR_SYS' $sysHive 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) { $ErrorActionPreference = $eapWas; throw "reg load of the PE SYSTEM hive failed (exit $LASTEXITCODE) - run it from an elevated PowerShell window" }
try {
    # 1 Dec (main thread): one reg import of the whole file returned exit 1 (some key could not be written - most likely a
    # key the PE already ships, such as the Ndisuio service, which is locked like ndisuio.sys). Import key by key instead:
    # a key that fails is logged and the PE's own copy is kept; the build fails only if a key Wi-Fi needs is missing.
    $regText = [IO.File]::ReadAllText($reg)
    $splitDir = $Scratch
    if (Test-Path $splitDir) { Remove-Item $splitDir -Recurse -Force }
    New-Item -ItemType Directory -Force $splitDir | Out-Null
    $blocks = @([regex]::Split($regText, '(?m)^(?=\[)') | Where-Object { $_ -match '^\[' })
    $failedKeys = @(); $k = 0
    foreach ($b in $blocks) {
        $k++
        $one = Join-Path $splitDir ('key{0:D4}.reg' -f $k)
        [IO.File]::WriteAllText($one, "Windows Registry Editor Version 5.00`r`n`r`n" + $b.TrimEnd() + "`r`n`r`n", [Text.Encoding]::Unicode)
        reg.exe import $one 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) { $failedKeys += (($b -split "`r?`n")[0]).Trim() }
    }
    Log ("registry: {0} keys imported, {1} kept as the PE had them" -f ($blocks.Count - $failedKeys.Count), $failedKeys.Count)
    foreach ($fk in $failedKeys) { Log ('   not written (PE key kept): ' + $fk) }
    $imp = 0
    $missing = @()
    foreach ($s in 'WlanSvc', 'Wcmsvc', 'EapHost', 'NativeWifiP', 'Ndisuio', 'vwififlt', 'vwifibus') {
        reg.exe query "HKLM\IANITOR_SYS\ControlSet001\Services\$s" /v ImagePath 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) { $missing += $s }
    }
    if ($missing.Count) { Log ('   MISSING service keys: ' + ($missing -join ', ')); $imp = 1 }
    reg.exe query 'HKLM\IANITOR_SYS\ControlSet001\Services\WlanSvc' /v Start 2>$null | Out-Null
    $wlanOk = ($LASTEXITCODE -eq 0)
    # 1 Dec (main thread), the 5-minute blue screen: wpeinit.log showed "Spent 300219ms installing network components"
    # and "Service mpssvc start: 0x5b4" (timed out) on every boot since Wi-Fi came in. The import made the Wi-Fi parts
    # start AT BOOT, before wpeinit: vwififlt Start=1 (an NDIS filter loaded with no netcfg binding yet), WlanSvc and
    # Wcmsvc Start=2, and EapHost Type 0x10 (own process) where the PE runs netsvcs shared (0x20). Plain WinPE has none
    # of these at boot. ianitor-wifi-up.ps1 already does the boot-time part itself, AFTER wpeinit: netcfg installs and
    # binds the filters, then "sc config wlansvc start= auto" + "net start wlansvc" (SCM pulls in Wcmsvc). So the
    # image gets them demand-start (3) and EapHost back to the PE's shared type. Not fatal: a failure is logged only.
    foreach ($fix in @(@('vwififlt', 'Start', 3), @('WlanSvc', 'Start', 3), @('Wcmsvc', 'Start', 3), @('EapHost', 'Type', 0x20))) {
        reg.exe add ('HKLM\IANITOR_SYS\ControlSet001\Services\' + $fix[0]) /v $fix[1] /t REG_DWORD /d $fix[2] /f 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0) { Log ('   boot-time fix: {0} {1} = {2}' -f $fix[0], $fix[1], $fix[2]) }
        else { Log ('   boot-time fix FAILED (left as imported): {0} {1}' -f $fix[0], $fix[1]) }
    }
    # 1 Dec (main thread): vwifibus.sys lives in System32\drivers in the PE (see step 2), not in FileRepository
    reg.exe add 'HKLM\IANITOR_SYS\ControlSet001\Services\vwifibus' /v ImagePath /t REG_EXPAND_SZ /d '\SystemRoot\System32\drivers\vwifibus.sys' /f 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) { $imp = 99 }
} finally {
    $unl = Close-WlanHive 'IANITOR_SYS'; $ErrorActionPreference = $eapWas
}
if (-not $unl) { throw 'reg unload of the PE SYSTEM hive failed' }
if ($imp -ne 0 -or -not $wlanOk) { throw "importing $reg failed (missing service keys: $($missing -join ', '); vwifibus ImagePath set: $($imp -ne 99); WlanSvc key present: $wlanOk)" }
Log 'WLAN service keys imported into SYSTEM hive (WlanSvc/Wcmsvc/EapHost + NativeWifiP/Ndisuio/vwififlt/vwifibus); demand-start in the image, ianitor-wifi-up.ps1 starts them after wpeinit'

# --- 4. svchost group membership into the OFFLINE SOFTWARE hive (APPEND to REG_MULTI_SZ) ---------------------------
# svchost -k <group> -s <svc> still validates <svc> is a member of <group>, so each service must be listed.
$swHive = Join-Path $sys32 'config\SOFTWARE'
$ErrorActionPreference = 'Continue'
reg.exe load 'HKLM\IANITOR_SW' $swHive 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) { $ErrorActionPreference = $eapWas; throw "reg load of the PE SOFTWARE hive failed (exit $LASTEXITCODE)" }
try {
    # 271: this step runs with ErrorActionPreference Continue (for reg.exe), so every cmdlet says -ErrorAction Stop: a failed
    # write must fail the Wi-Fi step here, not be logged as done and fail only at boot
    $svc = 'HKLM:\IANITOR_SW\Microsoft\Windows NT\CurrentVersion\Svchost'
    if (-not (Test-Path $svc)) { New-Item -Path $svc -Force -ErrorAction Stop | Out-Null }
    $groups = @{ 'LocalSystemNetworkRestricted' = 'wlansvc'; 'LocalServiceNetworkRestricted' = 'wcmsvc'; 'netsvcs' = 'EapHost' }
    foreach ($g in $groups.Keys) {
        $cur = @()
        $v = (Get-ItemProperty -Path $svc -Name $g -ErrorAction SilentlyContinue).$g   # a group that is not there yet is fine
        if ($v) { $cur = @($v) }
        if ($cur -notcontains $groups[$g]) {
            Set-ItemProperty -Path $svc -Name $g -Value ([string[]]($cur + $groups[$g])) -Type MultiString -ErrorAction Stop
            $back = @((Get-ItemProperty -Path $svc -Name $g -ErrorAction Stop).$g)
            if ($back -notcontains $groups[$g]) { throw ("svchost group $g does not list $($groups[$g]) after the write") }
            Log "svchost group $g += $($groups[$g])"
        } else {
            Log "svchost group $g already lists $($groups[$g])"
        }
    }
} finally {
    $unl2 = Close-WlanHive 'IANITOR_SW'; $ErrorActionPreference = $eapWas
}
if (-not $unl2) { throw 'reg unload of the PE SOFTWARE hive failed' }

Log 'DONE. Part A (WLAN stack) injected. At boot ianitor-wifi-up.ps1 does the rest (catalog db, netcfg filters, driver, wlansvc)'
Log 'and the REAL-HARDWARE pass (spec G) - this cannot be validated in the Hyper-V VM.'
