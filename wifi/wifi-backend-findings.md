# Ianitor Wi-Fi backend - findings and hand-over

29 Nov 2026. Session: Wi-Fi BACKEND (scope: spec parts A, B, E, F, G). Desk work against the 26100 `install.esd`
and the live registry; **nothing was built or booted** (the build services an image -> Erlend/ianitor-tools runs it;
and the whole Wi-Fi path is hardware-gated, see G). All scripts parse clean, ASCII-only.

Spec: `wifi-support-spec.md` (the own-tools Wi-Fi spec, kept with the project's records). Method reused: the proven
DLL-collection + offline-hive pipeline from the project's decision record (findings).

## Deliverables (all in this `wifi\` folder; the Microsoft-derived ones are made from your own image and kept out of git)
- **`Inject-WlanStack.ps1`** - Part A + F(reg): injects the WLAN stack into a mounted PE image. Run ELEVATED by
  Erlend / from Build-TestPe while mounted. Does NOT touch Build-TestPe.ps1.
- **`wlan-services.reg`** - the WLAN service/registry keys for an OFFLINE SYSTEM hive (`HKLM\IANITOR_SYS\ControlSet001`).
- **`make-offline-wlan-reg.py`** - regenerates that .reg from `reg-raw\*.reg` (exported service keys).
- **`ianitor-wifi-up.ps1`** - Part B + F(boot): W11DI driver install at boot + `net start wlansvc`. winpeshl step.
- **`notae-wifi-snippet.ps1`** - Part F: `Get-WifiFacts` / `Format-WifiNotaeLine` for the notae facts panel.
- **`netsh-contract.md`** - the backend<->frontend netsh interface (scan/connect/profile XML). For `ianitor-wifi-frontend`.
- **`real-hardware-test-plan.md`** - the spec-G physical-laptop pass.
- `wlan-dll-closure\` - the 32 verified WLAN DLLs (collect_pe_dlls output). `esd_list.txt` - the image file index.

## PART A - the WLAN stack (DERIVED + VERIFIED, as far as desk work allows)

Source = the developer's Windows `install.esd` (26100, LTSC) **index 1**, base **10.0.26100.1591** - same 26100 code
base as the PE (boot.wim 26100.1), so no version-skew like the dcomp/win32u issue.

**DLL closure (clean).** `collect_pe_dlls.py` from seed {wlansvc, wlanapi, wlanmsm, wlansec, onex, wlancfg, wlanhlp,
wlandlg, wcmsvc} -> **32 DLLs** that the PE lacks. Verified with ALL THREE project checks against `pe-sys32`:
- `pe_funcs_check.py` -> **clean** (no missing functions; the dcomp-class entry-point check passes).
- `apiset_check.py` -> **clean** (0 missing API-set contracts of 974).
- `forwarder_check.py` -> one flag: `WiFiDisplay.dll` + `wlancfg.dll` forward a **Miracast** function
  (`D3DKMTNetDispQueryMiracastDisplayDeviceSupport`) to **`dxcore.dll`** - which the PE **already ships**
  (`pe-extra-dlls\DXCore.dll`, added for Cairo). So it resolves; `wlancfg` imports it delay-loaded anyway. Not a problem.
- Dropped: `azureattestmanager/normal.dll` (health-attestation, live in a subdir, delay-loaded -> falls back quietly,
  like dcomp). `L2SecHC.dll` - **does not exist in 26100** (removed by Microsoft; not a dependency of the current stack).

**Key correction to the spec's component list:** WlanSvc's real `DependOnService` (read from the live registry) is
**[NativeWifiP, RpcSs, Ndisuio, Wcmsvc]** - it needs **Wcmsvc (Windows Connection Manager)**, which the spec did not
list and which the PE lacks. `wcmsvc.dll` + closure is included. EapHost is NOT a direct WlanSvc dependency (loaded on
demand for 802.1X only), so it is not blocking for WPA2-Personal.

**Drivers (file+registry method, NOT DISM /Add-Driver).** These are Microsoft **inbox** drivers: the `.sys` live in
`System32\drivers`, catalogs in `CatRoot`, so DISM /Add-Driver's INF+sys+cat-in-one-folder model does not fit. The
script copies the `.sys`+`.mui`+INF to their image paths and imports the service keys - the documented Win10PESE/Gandalf
approach. Drivers: **nwifi.sys** (NativeWifiP), **ndisuio.sys** (Ndisuio), **vwififlt.sys** (vwififlt) for STA connect;
**vwifibus.sys**/**vwifimp.sys** (SoftAP/hosted network) optional (`-SkipSoftAp` drops them). `vwifimp` has no service
key (PnP-enumerated by vwifibus).

**Registry (into the offline hives).** `wlan-services.reg` imports WlanSvc/Wcmsvc/EapHost + NativeWifiP/Ndisuio/
vwififlt/vwifibus service keys into SYSTEM (machine-specific `NativeWifiP\Parameters\Adapters` stripped). The script
also APPENDS svchost group membership into SOFTWARE (`LocalSystemNetworkRestricted+=wlansvc`,
`LocalServiceNetworkRestricted+=wcmsvc`, `netsvcs+=EapHost`) - svchost still validates group membership even with `-s`.

## PART B - the hardware driver = W11DI + SDI pack on the stick (wired, one .NET decision)

`ianitor-wifi-up.ps1` runs `W11DI.exe -Packs <stick>\ianitorpe\drivers -Headless -Mode Missing` at boot; **pnputil.exe
and drvload.exe are both in the PE** (verified), so the binding mechanism is present. Pack + W11DI live on the stick,
off the RAM-loaded WIM.

**The .NET decision (my recommendation): test net48-on-WinPE-NetFx first, fall back to self-contained net8.**
- WinPE-NetFx IS added to this PE (4.8), and PowerShell+WinForms already run in it, so net48 is *plausibly* enough.
- BUT W11DI targets **net48** and **uses `System.Management` (WMI) in `Device.cs`**, and `System.Management.dll` is NOT
  guaranteed in WinPE-NetFx's GAC. So it is a real risk, not a certainty.
- **Cheapest path:** Step 0 of the test plan is VM-testable (no Wi-Fi needed) - just run W11DI headless in the PE. If it
  launches and writes its report, keep net48. If it throws on a missing assembly, **retarget W11DI to self-contained
  `net8.0-windows` single-file** (the spec's fallback, exactly how Cairo runs; add the `System.Management` NuGet for the
  WMI bits). We own W11DI - a build-config change, not a rewrite. This is a W11DI-repo task, flagged, not done here.

## PART E - checks: done (see Part A). The service-dependency closure walk is in `wifi-backend-findings` above
(WlanSvc -> NativeWifiP/RpcSs/Ndisuio/Wcmsvc -> Wcmsvc -> RpcSs/NSI/WinHttpAutoProxySvc; NSI+winhttp already in PE).

## PART F - boot + notae + menu
- Boot: `ianitor-wifi-up.ps1` (winpeshl, after wpeinit/override, before notae/panel). **Coordinate placement with
  ianitor-tools** (they own winpeshl/Build-TestPe) - do not edit Build-TestPe here.
- notae: `notae-wifi-snippet.ps1` -> for ianitor-notae.ps1. Shows "Wi-Fi: <SSID> <signal> <radio>" or "adapter present,
  not connected", nothing when no adapter (like the Tailscale line).
- Menu "Connect Wi-Fi": the **frontend** session builds the panel on `netsh-contract.md`; shown when a WLAN interface
  exists (conditional item, like Linux/BitLocker). Network-round ordering: Wi-Fi/Ethernet link is the FOUNDATION,
  before Tailscale and FreeRDP/Pluteus.

## PART G - the gate: REAL HARDWARE. `real-hardware-test-plan.md`.
Hyper-V has no Wi-Fi, so this is the one tool that cannot ride the VM loop. **What is proven on desk:** the file +
API-set + forwarder + service-dependency closures are complete and consistent for 26100. **What is NOT proven and can
only be shown on a physical laptop (Secure Boot on):** that pnputil binds a Wi-Fi miniport in the PE (#1 unknown), that
WlanSvc starts, that nwifi binds on top, and that it scans + associates. Plan for a real-hardware pass.

## Open items / hand-over
1. **ianitor-tools** (local_bc6a39df...): call `Inject-WlanStack.ps1 -Mount $mount -Esd <esd> ...` inside Build-TestPe
   while the image is mounted (after its DLL/proxy step); add the `ianitor-wifi-up.ps1` winpeshl line; fold the notae
   snippet in; add the conditional "Connect Wi-Fi" menu item. Also run **Step 0** (W11DI headless launch) in the next
   VM round.
2. **ianitor-wifi-frontend**: build the connect panel on `netsh-contract.md`.
3. **W11DI owner**: hold for Step 0's result; retarget to self-contained net8 only if net48 fails in the PE.
4. **Erlend**: the real-hardware pass (G) with a supported Wi-Fi chip + a signed SDI network pack on the stick.
