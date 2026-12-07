<#
  ianitor-wifi-up.ps1 - the Ianitor Wi-Fi boot step (backend parts B + F). Rewritten 1 Dec 2026 (Wi-Fi wiring thread).
  ASCII only. Never blocks the boot: winpeshl calls it inside the splash console, it starts a hidden copy of itself
  (-Worker) and returns at once; the worker does the slow parts while notae and the panel come up.

  The worker, in order (each step logged to X:\ianitor-wifi.log; the panel copies that log to the stick):
   1. catalogs: start CryptSvc and register the Wi-Fi catalogs from X:\Windows\Web\Ianitor\wifi\cat in the catalog
      database (pnputil and netcfg check inbox INFs through it). The build already put them in CatRoot for code integrity.
   2. NDIS filters: netcfg installs the Native WiFi filter (MS_NativeWifiP), the virtual Wi-Fi filter (ms_vwifi) and the
      NDIS user-mode I/O protocol (MS_NDISUIO). They are NDIS lightweight filters/protocols: a service key alone does
      not make NDIS attach them.
   3. hardware driver: the PC's devices without a driver are matched by hardware ID against the inbox Wi-Fi packages on
      the stick (<stick>\ianitorpe\drivers\wifi\, put there by the builder since 6 Dec 2026); only a package whose INF names the device is
      installed (pnputil /add-driver /install). W11DI with an SDI pack still runs after it when it is on the stick.
   4. WLAN AutoConfig: net start wlansvc (SCM pulls in Wcmsvc, Ndisuio, NativeWifiP); no sc.exe in WinPE (278).
   5. a diagnostic report on the stick: <stick>\ianitorpe\logs\ianitor-wifi-diag-<time>.txt (+ setupapi.dev.log copy).

  Manual re-run in the PE (a console): powershell -NoProfile -ExecutionPolicy Bypass -File X:\Windows\System32\ianitor-wifi-up.ps1 -Foreground
  THE GATE (spec G): whether the driver binds and associates can only be proven on a PHYSICAL x64 PC.
#>
[CmdletBinding()]
param(
    [string]$Log = 'X:\ianitor-wifi.log',
    [int]$DriverTimeoutSec = 180,
    [switch]$Worker,
    [switch]$Foreground
)

$ErrorActionPreference = 'Continue'
if (-not $Worker -and -not $Foreground) {
    # the boot call: hand the work to a hidden copy and return, so the splash and the panel are not held up
    $ps = Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })   # the running shell (rule of Get-IanitorPsExe, IanitorTheme.ps1)
    try {
        Start-Process -FilePath $ps -WindowStyle Hidden -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $PSCommandPath + '" -Worker')
    } catch { try { Add-Content -Path $Log -Value ('could not start the Wi-Fi worker: ' + $_.Exception.Message) -Encoding ascii } catch { } }
    exit 0
}

$Stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$Sys = Join-Path $env:SystemRoot 'System32'
function WLog($m) {
    $line = ('{0}  {1}' -f (Get-Date -Format 'HH:mm:ss'), $m)
    try { Add-Content -Path $Log -Value $line -Encoding ascii } catch { }
    if ($Foreground) { Write-Host $line }
}
function Run-Native([string]$Exe, [string[]]$ArgList) {
    # run a console tool, log its exit code and output (trimmed), return the exit code. 278: a tool that is not in this
    # PE is logged as "missing" (-1), and $LASTEXITCODE is cleared first, so a stale code from the call before is never
    # logged as this one's
    if (-not (Test-Path -LiteralPath $Exe)) { WLog ("{0} {1} -> missing (not in this PE)" -f (Split-Path $Exe -Leaf), ($ArgList -join ' ')); return -1 }
    $global:LASTEXITCODE = $null
    $out = & $Exe @ArgList 2>&1 | Out-String
    $code = $LASTEXITCODE
    WLog ("{0} {1} -> exit {2}" -f (Split-Path $Exe -Leaf), ($ArgList -join ' '), $code)
    foreach ($l in ($out -split "`r?`n")) { if ($l.Trim()) { WLog ('    ' + $l.Trim()) } }
    return $code
}
WLog "ianitor-wifi-up start (worker; build $((Get-Content (Join-Path $Sys 'ianitor-build.txt') -ErrorAction SilentlyContinue) -join ' '))"

# --- the stick: the panel's rule (Find-Stick in ianitor-menu.ps1, 300): \ianitorpe\stick.id or \w11ppi\stick.id; never
# X: or a network drive; C: last. Else a drive (not C:) with \ianitorpe\drivers, as before ---------------------------
function Find-WifiStick {
    $drives = @()
    try { $drives = @([System.IO.DriveInfo]::GetDrives()) } catch { }
    $order = @($drives | Where-Object { $_.Name -notlike 'C*' }) + @($drives | Where-Object { $_.Name -like 'C*' })
    foreach ($d in $order) {
        try {
            $l = $d.Name.Substring(0, 1).ToUpper()
            if ($l -eq 'X' -or $d.DriveType -eq [System.IO.DriveType]::Network -or -not $d.IsReady) { continue }
            foreach ($m in @('ianitorpe\stick.id', 'w11ppi\stick.id')) { if ([System.IO.File]::Exists($d.Name + $m)) { return $l + ':' } }
        } catch { }
    }
    foreach ($d in $order) {
        try {
            $l = $d.Name.Substring(0, 1).ToUpper()
            if ($l -eq 'X' -or $l -eq 'C' -or $d.DriveType -eq [System.IO.DriveType]::Network -or -not $d.IsReady) { continue }
            if ([System.IO.Directory]::Exists($d.Name + 'ianitorpe\drivers')) { return $l + ':' }
        } catch { }
    }
    return $null
}
$stick = Find-WifiStick
WLog ("stick: " + $(if ($stick) { $stick } else { 'not found' }))

# --- 1. catalogs into the catalog database --------------------------------------------------------------------------
$catDir = Join-Path $env:SystemRoot 'Web\Ianitor\wifi\cat'
[void](Run-Native (Join-Path $Sys 'net.exe') @('start', 'cryptsvc'))
$cats = @(Get-ChildItem $catDir -Filter *.cat -ErrorAction SilentlyContinue)
if (-not $cats.Count) { WLog "no catalogs in $catDir - the build did not run Inject-WlanStack" }
else {
    try {
        # P/Invoke without Add-Type (no C# compiler needed): a dynamic type with wintrust's catalog-admin calls
        $ab = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly((New-Object System.Reflection.AssemblyName 'IanitorCat'), [System.Reflection.Emit.AssemblyBuilderAccess]::Run)
        $tb = $ab.DefineDynamicModule('IanitorCat').DefineType('IanitorCatApi', 'Public, Class, Sealed')
        $defs = @(
            @('CryptCATAdminAcquireContext', [bool], [Type[]]@([IntPtr].MakeByRefType(), [IntPtr], [int])),
            @('CryptCATAdminAddCatalog', [IntPtr], [Type[]]@([IntPtr], [string], [string], [int])),
            @('CryptCATAdminReleaseCatalogContext', [bool], [Type[]]@([IntPtr], [IntPtr], [int])),
            @('CryptCATAdminReleaseContext', [bool], [Type[]]@([IntPtr], [int])))
        foreach ($d in $defs) {
            $m = $tb.DefinePInvokeMethod($d[0], 'wintrust.dll', [System.Reflection.MethodAttributes]'Public, Static, PinvokeImpl',
                 [System.Reflection.CallingConventions]::Standard, $d[1], $d[2], [System.Runtime.InteropServices.CallingConvention]::Winapi,
                 [System.Runtime.InteropServices.CharSet]::Unicode)
            $m.SetImplementationFlags([System.Reflection.MethodImplAttributes]::PreserveSig)
        }
        $api = $tb.CreateType()
        $h = [IntPtr]::Zero
        if (-not $api::CryptCATAdminAcquireContext([ref]$h, [IntPtr]::Zero, 0)) { WLog 'catalogs: CryptCATAdminAcquireContext failed' }
        else {
            $ok = 0; $bad = @()
            foreach ($c in $cats) {
                $ci = $api::CryptCATAdminAddCatalog($h, $c.FullName, $c.Name, 0)
                if ($ci -ne [IntPtr]::Zero) { $ok++; [void]$api::CryptCATAdminReleaseCatalogContext($h, $ci, 0) } else { $bad += $c.Name }
            }
            [void]$api::CryptCATAdminReleaseContext($h, 0)
            WLog ("catalogs: {0} of {1} registered{2}" -f $ok, $cats.Count, $(if ($bad.Count) { '; FAILED: ' + ($bad -join ', ') } else { '' }))
        }
    } catch { WLog ('catalogs: registration failed: ' + $_.Exception.Message) }
}

# --- 2. the NDIS filters and protocol (netcfg) ----------------------------------------------------------------------
$infDir = Join-Path $env:SystemRoot 'INF'
foreach ($c in @(@('netvwififlt.inf', 's', 'ms_vwifi'), @('netnwifi.inf', 's', 'MS_NativeWifiP'), @('ndisuio.inf', 'p', 'MS_NDISUIO'))) {
    $inf = Join-Path $infDir $c[0]
    if (-not (Test-Path $inf)) { WLog "netcfg: $inf missing - skipped"; continue }
    [void](Run-Native (Join-Path $Sys 'netcfg.exe') @('-l', $inf, '-c', $c[1], '-i', $c[2]))
}

# --- 3. the hardware driver: inbox Wi-Fi packages on the stick, matched by hardware ID ------------------------------
$devs = @()
try { $devs = @(Get-CimInstance Win32_PnPEntity -ErrorAction Stop) } catch { WLog ('Win32_PnPEntity: ' + $_.Exception.Message) }
$need = @($devs | Where-Object { $_.ConfigManagerErrorCode -ne 0 -and $_.DeviceID -match '^(PCI|USB|SDIO)\\' })
WLog "devices with a problem (PCI/USB/SDIO): $($need.Count)"
foreach ($d in $need) { WLog ("    code {0}  {1}  [{2}]" -f $d.ConfigManagerErrorCode, $d.Name, ((@($d.HardwareID) | Select-Object -First 2) -join ' | ')) }
foreach ($d in @($devs | Where-Object { $_.PNPClass -eq 'Net' })) { WLog ("    net: {0}  code {1}  [{2}]" -f $d.Name, $d.ConfigManagerErrorCode, (@($d.HardwareID) | Select-Object -First 1)) }
$pkRoot = if ($stick) { Join-Path $stick 'ianitorpe\drivers\wifi' } else { $null }
$installed = 0
if (-not $pkRoot -or -not (Test-Path $pkRoot)) { WLog "no inbox Wi-Fi packages at $pkRoot (the builder puts Windows' own Wi-Fi drivers there; a stick made before 6 Dec 2026 has none)" }
elseif ($need.Count) {
    $infs = @(Get-ChildItem $pkRoot -Recurse -File -Filter *.inf -ErrorAction SilentlyContinue)   # -File: the package FOLDERS are named *.inf_amd64_* too
    $texts = @{}; foreach ($f in $infs) { try { $texts[$f.FullName] = [IO.File]::ReadAllText($f.FullName) } catch { } }
    $done = @{}
    foreach ($d in $need) {
        $ids = @(@($d.HardwareID) + @($d.CompatibleID) | Where-Object { $_ -and $_ -notmatch '&CC_|^PCI\\CC_|^USB\\Class_' })
        $hit = $null
        foreach ($id in $ids) {                                   # most specific ID first, as Windows lists them
            $rx = [regex]::Escape($id) + '(?![&\w])'
            foreach ($f in $infs) { if ($texts[$f.FullName] -and [regex]::IsMatch($texts[$f.FullName], $rx, 'IgnoreCase')) { $hit = $f; break } }
            if ($hit) { WLog ("match: {0} -> {1} (by {2})" -f $d.Name, $hit.Directory.Name, $id); break }
        }
        if ($hit -and -not $done[$hit.FullName]) {
            $done[$hit.FullName] = $true
            $code = Run-Native (Join-Path $Sys 'pnputil.exe') @('/add-driver', $hit.FullName, '/install')
            if ($code -eq 0 -or $code -eq 3010) { $installed++ }
        }
    }
    if (-not $done.Count) { WLog 'no inbox Wi-Fi package names any of these devices (a newer chip: see the README in drivers\wifi)' }
}

# W11DI + an SDI pack, when they are on the stick (the 29 Nov route; optional now)
if ($stick) {
    $w11di = @((Join-Path $stick 'ianitorpe\tools\W11DI\W11DI.exe'), 'X:\Program Files\W11DI\W11DI.exe') | Where-Object { Test-Path $_ } | Select-Object -First 1
    $packs = Join-Path $stick 'ianitorpe\drivers'
    if ($w11di) {
        $report = Join-Path $stick ('ianitorpe\logs\ianitor-wifi-w11di-' + $Stamp + '.json')
        WLog "W11DI: $w11di -Packs $packs -Headless -Mode Missing"
        try {
            $p = Start-Process -FilePath $w11di -ArgumentList @('-Packs', "`"$packs`"", '-Headless', '-Mode', 'Missing', '-Report', "`"$report`"") -PassThru -WindowStyle Hidden
            if (-not $p.WaitForExit($DriverTimeoutSec * 1000)) { WLog 'W11DI still running after the timeout - leaving it' }
            else { WLog "W11DI exit $($p.ExitCode) (0 done, 1 some failed, 2 could not run, 3010 reboot-needed)" }
        } catch { WLog "W11DI launch failed: $($_.Exception.Message)" }
    } else { WLog 'W11DI not on the stick - skipped (the inbox packages above are the route)' }
}
if ($installed) { Start-Sleep -Seconds 3 }   # let the miniport start and the filters attach

# --- 4. WLAN AutoConfig ---------------------------------------------------------------------------------------------
# 278: sc.exe is not in WinPE. The start type is read from the registry (2 auto, 3 demand, 4 disabled); only a disabled
# service is set to demand, since net start then starts it either way.
$wlanKey = 'HKLM:\SYSTEM\CurrentControlSet\Services\WlanSvc'
try {
    $st0 = (Get-ItemProperty -LiteralPath $wlanKey -Name Start -ErrorAction Stop).Start
    WLog "wlansvc start type: $st0 (2 auto, 3 demand, 4 disabled)"
    if ($st0 -eq 4) { Set-ItemProperty -LiteralPath $wlanKey -Name Start -Value 3 -Type DWord -ErrorAction Stop; WLog 'wlansvc was disabled: set to demand (3)' }
} catch { WLog ('wlansvc start type: ' + $_.Exception.Message) }
[void](Run-Native (Join-Path $Sys 'net.exe') @('start', 'wlansvc'))
Start-Sleep -Seconds 2
$ifs = & (Join-Path $Sys 'netsh.exe') wlan show interfaces 2>&1
if ($LASTEXITCODE -eq 0 -and ($ifs -join "`n") -match '(?m)^\s*Name\s*:') {
    $name  = ($ifs | Select-String -Pattern '^\s*Name\s*:\s*(.+)$' | Select-Object -First 1).Matches[0].Groups[1].Value
    $state = ($ifs | Select-String -Pattern '^\s*State\s*:\s*(.+)$' | Select-Object -First 1).Matches[0].Groups[1].Value
    WLog "RESULT: WLAN interface present: '$name' state=$state"
} else {
    WLog "RESULT: no WLAN interface (no driver bound, or no Wi-Fi hardware). netsh: $(($ifs | Select-Object -First 1))"
}

# --- 5. the diagnostic report on the stick --------------------------------------------------------------------------
if ($stick) {
    try {
        $ld = Join-Path $stick 'ianitorpe\logs'
        New-Item -ItemType Directory -Force -Path $ld | Out-Null
        $rep = Join-Path $ld ('ianitor-wifi-diag-' + $Stamp + '.txt')
        $r = New-Object System.Collections.Generic.List[string]
        $r.Add("Ianitor Wi-Fi diagnostics  $(Get-Date -Format 's')")
        # 278: no sc.exe in WinPE (the old "sc query" lines threw and this report was never written): each service's
        # state from Win32_Service (Win32_SystemDriver for the drivers) and its Start value from the registry
        $svcState = @{}
        try { foreach ($o in @(Get-CimInstance Win32_Service -ErrorAction Stop) + @(Get-CimInstance Win32_SystemDriver -ErrorAction Stop)) { $svcState[$o.Name.ToLowerInvariant()] = $o } } catch { $r.Add('services: ' + $_.Exception.Message) }
        $r.Add(''); $r.Add('== services (state from WMI, start type from the registry: 0 boot, 1 system, 2 auto, 3 demand, 4 disabled)')
        foreach ($s in 'cryptsvc', 'wlansvc', 'wcmsvc', 'ndisuio', 'nativewifip', 'vwififlt', 'vwifibus', 'eaphost') {
            $start = 'no service key'
            try { $start = [string](Get-ItemProperty -LiteralPath ('HKLM:\SYSTEM\CurrentControlSet\Services\' + $s) -Name Start -ErrorAction Stop).Start } catch { }
            $o = $svcState[$s]
            $r.Add(('{0,-12} start {1,-14} state {2}' -f $s, $start, $(if ($o) { [string]$o.State } else { 'not listed by WMI' })))
        }
        # each tool on its own: one that is missing or fails adds a line and the report goes on (278)
        $cmds = @(
            @('netsh.exe', @('wlan', 'show', 'drivers')), @('netsh.exe', @('wlan', 'show', 'interfaces')),
            @('netsh.exe', @('wlan', 'show', 'networks', 'mode=bssid')),
            @('pnputil.exe', @('/enum-devices', '/class', 'Net')), @('pnputil.exe', @('/enum-devices', '/problem')),
            @('ipconfig.exe', @('/all')))
        foreach ($c in $cmds) {
            $exe = Join-Path $Sys $c[0]
            $r.Add(''); $r.Add(('== {0} {1}' -f [IO.Path]::GetFileNameWithoutExtension($c[0]), ($c[1] -join ' ')))
            if (-not (Test-Path -LiteralPath $exe)) { $r.Add('missing: not in this PE'); continue }
            try { $ca = $c[1]; (& $exe @ca 2>&1) | ForEach-Object { $r.Add([string]$_) } } catch { $r.Add('failed: ' + $_.Exception.Message) }
        }
        $r.Add(''); $r.Add('== this log'); Get-Content $Log -ErrorAction SilentlyContinue | ForEach-Object { $r.Add($_) }
        [IO.File]::WriteAllLines($rep, [string[]]$r, [Text.Encoding]::ASCII)
        foreach ($sl in 'setupapi.dev.log', 'setupapi.app.log') {
            $src = Join-Path $infDir $sl
            if (Test-Path $src) { Copy-Item $src (Join-Path $ld ('ianitor-wifi-' + [IO.Path]::GetFileNameWithoutExtension($sl) + '-' + $Stamp + '.txt')) -Force -ErrorAction SilentlyContinue }
        }
        WLog "diagnostics written: $rep"
    } catch { WLog ('diagnostics: ' + $_.Exception.Message) }
}
WLog 'ianitor-wifi-up done'
