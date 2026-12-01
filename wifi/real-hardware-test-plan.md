# Wi-Fi backend - real-hardware test plan (spec gate G)

**Hyper-V has no Wi-Fi to pass through, so NONE of the Wi-Fi path can be validated in the usual test VM.** This is
the one tool in Ianitor that must be proven on a physical laptop. Secure Boot ON throughout (the whole point is that
it works as a real rescue stick). Prefer a common chip the SDI pack covers (Intel AX2xx is the easiest first target).

## Prerequisites on the stick before the pass
- A PE built with `Inject-WlanStack.ps1` run against the mounted image (Part A in).
- `ianitor-wifi-up.ps1` placed in System32 and wired into winpeshl after wpeinit (ianitor-tools).
- `<stick>\ianitorpe\drivers\` = an SDI/SDIO **network** pack (Intel/Realtek/Qualcomm/MediaTek). Build the W11DI index
  once: `W11DI.exe -Packs <stick>\ianitorpe\drivers -Index`.
- `<stick>\ianitorpe\tools\W11DI\W11DI.exe` (+ 7z.exe beside it, or 7z in Program Files). See the .NET note below.

## Step 0 - does W11DI even run in the PE (this part IS VM-testable; do it first, no Wi-Fi needed)
ianitor-tools can test this in the normal VM round: put W11DI + a tiny pack on the stick, boot, and run
`W11DI.exe -Packs ... -Headless -Mode Missing -Report ...`.
- PASS: it launches and writes the report => WinPE-NetFx 4.8 is enough; keep net48.
- FAIL with a missing-assembly error (likely `System.Management` - W11DI uses WMI in Device.cs): retarget W11DI to
  **self-contained net8.0-windows** single-file (the spec's fallback, how Cairo runs). See hand-over for the decision.

## The hardware pass (checklist, in order)
1. **Radio on.** BIOS WLAN enabled, no airplane/Fn block. (No rfkill UI in a PE - note it if a laptop gates the radio.)
2. **Boot the stick, Secure Boot on.** Reach the Cairo desktop as usual.
3. **Driver bind (Part B).** Read `X:\ianitor-wifi.log` and `<stick>\ianitorpe\logs\wifi-drivers.json`:
   - W11DI exit 0/3010, and a Wi-Fi driver listed as installed.
   - `pnputil /enum-devices /class Net` (or Device: `Get-PnpDevice -Class Net`) shows the Wi-Fi miniport **started**
     (no yellow bang). This is **the #1 unknown**: pnputil binding a Wi-Fi miniport in a PE at runtime.
4. **Service (Part F).** `sc query wlansvc` => RUNNING; `sc query wcmsvc` / `sc query ndisuio` / `sc query nativewifip`
   started too (SCM pulled them in). If WlanSvc fails to start, the log says which dependency is missing.
5. **Interface up.** `netsh wlan show interfaces` => an interface, `State : disconnected`.
6. **Scan.** `netsh wlan show networks mode=bssid` => real SSIDs with signal/auth.
7. **Connect (WPA2-Personal).** Add a profile + `netsh wlan connect` (see netsh-contract.md) => `State : connected`.
8. **Internet.** `ping 1.1.1.1`, then a DNS name; DHCP gave an IP (`ipconfig`). notae shows the Wi-Fi line.
9. **WPA3 (if the AP offers it).** Try a `WPA3SAE` profile - record pass/fail (flagged-for-later either way).

## What each outcome means
- **Everything 3-8 passes:** the backend is done; the frontend connect panel drops in on this contract.
- **3 fails (no miniport binds):** the driver side. Try the W11DI GUI (`W11DI-Gui.exe`) manually; try a different pack;
  check Secure Boot isn't blocking an unsigned driver (W11DI already hides unsigned - so a *signed* pack is needed).
  Fallback that needs NO WLAN stack at all: USB tether / USB-Ethernet (wpeinit DHCPs those).
- **3 passes but 4 fails (WlanSvc won't start):** the registry/service closure - the missing dependency is named in
  the SCM error + `X:\ianitor-wifi.log`. Most likely a svchost group or a missing service DLL; re-check Part A.
- **4 passes but 5 empty (service up, no interface):** nwifi/vwififlt not binding on top of the miniport - the Native
  WiFi plumbing. Check nwifi.sys/vwififlt.sys are in `drivers\` and `NativeWifiP`/`vwififlt` services exist.

## State clearly in the report back
Which of 0-9 passed, on which chip, and the exact failure text for any that did not. Do not report "Wi-Fi works"
off the VM - the VM cannot show it.
