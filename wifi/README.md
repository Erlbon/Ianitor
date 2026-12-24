# Wi-Fi in IanitorPE

Notes for people who build or test Ianitor. They are not for users of the stick. Terms: **the Wi-Fi stack** is
Windows' own WLAN service and drivers that the build puts into the PE; **the Wi-Fi tool** is the window in the PE
(`owntools\ianitor-wifi.ps1`, menu name "Wi-Fi") that scans and connects.

Anything made from Microsoft's files is made from the chosen Windows source at build time and is not kept in git.
Since 6 Dec 2026 the build engine makes all of it itself, in its work folder (`cache\wifi`). It does this for every source:
this PC's own Windows, a download or your own file. Nothing is made by hand and nothing needs Python. The engine makes:

- the DLL closure and the Native WiFi files;
- Windows' own Wi-Fi drivers for the stick (`<stick>\ianitorpe\drivers\wifi`);
- the catalogs that sign them (`Save-IbWifiParts` and `Find-IbCatalogs` in `IanitorPe.ps1`);
- the service keys, read from this PC's registry each build (`New-IbWlanServiceReg`, without any PC's own adapter state).

## What is in this folder

| File | What it does |
|---|---|
| `Inject-WlanStack.ps1` | puts the Wi-Fi stack into a mounted PE image (the build runs it in its Wi-Fi step and names every part) |
| `ianitor-wifi-up.ps1` | the boot step: installs the Wi-Fi driver, then starts the WLAN service |
| `notae-wifi-snippet.ps1` | `Get-WifiFacts` and `Format-WifiNotaeLine` for the facts panel at the top of the PE |
| `Stage-WifiInbox.ps1` | only for a hand run of the injector outside the build: fills `wlan-stack-files\`, `wifi-cat\` and the stick's driver folder here, the way the build does in its work folder |

## What the injector does

`Inject-WlanStack.ps1` takes a matching Windows 11 26100 source (an `install.esd` / `install.wim`, or a folder that
holds `Windows\`: this PC's own system drive) and an already mounted PE image, and adds:

- **The DLLs.** Seed list: wlansvc, wlanapi, wlanmsm, wlansec, onex, wlancfg, wlanhlp, wlandlg, wcmsvc. With their
  dependencies that is about 33 DLLs the PE lacks. The build checks every one against the PE's own DLLs (`Test-IbPeLoadable`)
  and leaves out, by name, any that asks for a function the PE does not have. On the test PC (26100.9974, 6 Dec 2026) none
  failed. None imports or forwards to `dxcore.dll`; an older note here named a Miracast forwarder to it, but the files of the
  test PC have none. The build now leaves out `dxcore.dll`: its 26100.9818 copy needs eight `win32u.dll` functions that
  the 26100.1 PE lacks.
- **The service dependency Wcmsvc.** WlanSvc depends on NativeWifiP, RpcSs, Ndisuio and Wcmsvc, so the Windows
  Connection Manager (`wcmsvc.dll`) is included. EapHost is loaded only for 802.1X.
- **The drivers, by file and registry, not by DISM.** They are Microsoft inbox drivers (`nwifi.sys`, `ndisuio.sys`,
  `vwififlt.sys`; `vwifibus.sys` and `vwifimp.sys` for SoftAP, dropped with `-SkipSoftAp`). The script copies the
  `.sys`, `.mui` and INF to their image paths and imports the service keys.
- **The registry.** The service keys (`-ServiceReg`, made by the build from this PC's registry) go into the offline
  SYSTEM hive, key by key. The script also appends svchost group
  membership in SOFTWARE (`LocalSystemNetworkRestricted` gets wlansvc, `LocalServiceNetworkRestricted` gets wcmsvc,
  `netsvcs` gets EapHost).

The script does not mount or unmount the image: the caller owns the mount. Run it from an elevated PowerShell window.
Loading offline hives fails with error 87 in a process that was not started elevated by you.

## The boot step

`ianitor-wifi-up.ps1` runs from `winpeshl.ini` after `wpeinit`. It starts the driver installer
(`W11DI.exe -Packs <stick>\ianitorpe\drivers -Headless -Mode Missing`) and then `net start wlansvc`. `pnputil.exe`
and `drvload.exe` are both in the PE. The driver pack and `W11DI.exe` live on the stick, not in the PE file.

W11DI targets .NET Framework 4.8 and uses WMI (`System.Management`), which WinPE-NetFx may not carry. Test it first
in a normal VM (no Wi-Fi needed): if it starts and writes its report, keep net48. If it fails on a missing
assembly, retarget it to a self-contained net8 single file.

## Testing on real hardware

Hyper-V has no Wi-Fi to pass through, so this path is proven only on a physical laptop, with Secure Boot on.
Prefer a common chip that the driver pack covers (an Intel AX2xx is the easiest first target).

Before the pass: a PE built with the injector, `ianitor-wifi-up.ps1` in System32 and in `winpeshl.ini`, a network
driver pack in `<stick>\ianitorpe\drivers\` (build its index once with `W11DI.exe -Packs <folder> -Index`) and
`W11DI.exe` in `<stick>\ianitorpe\tools\W11DI\` with `7z.exe` beside it.

Checklist, in order:

1. Radio on: the Wi-Fi is enabled in the firmware, with no airplane-mode or Fn block.
2. Boot the stick with Secure Boot on. Reach the RodaPE desktop as usual.
3. Driver: read `X:\ianitor-wifi.log` and `<stick>\ianitorpe\logs\wifi-drivers.json`. W11DI exits 0 or 3010 and lists a
   Wi-Fi driver as installed. `Get-PnpDevice -Class Net` shows the Wi-Fi adapter started. This is the biggest unknown:
   binding a Wi-Fi miniport at run time in a PE.
4. Service: `sc query wlansvc` is RUNNING; `wcmsvc`, `ndisuio` and `nativewifip` are started too. If WlanSvc fails,
   the log names the missing dependency.
5. Interface: `netsh wlan show interfaces` shows an interface with `State : disconnected`.
6. Scan: `netsh wlan show networks mode=bssid` lists real networks with signal and authentication.
7. Connect to a WPA2-Personal network (see the commands below): `State : connected`.
8. Internet: `ping 1.1.1.1`, then a DNS name; DHCP gave an IP (`ipconfig`). The facts panel shows the Wi-Fi line.
9. WPA3: if the access point offers it, try a `WPA3SAE` profile and record pass or fail.

What a failure means:

- Step 3 fails (no adapter binds): the driver side. Try the W11DI window (`W11DI-Gui.exe`) by hand, try another pack,
  and remember that Secure Boot needs a signed pack. A USB tether or USB Ethernet adapter works without the Wi-Fi stack.
- Step 3 passes and step 4 fails: the service closure. The missing dependency is named in the service error and in
  `X:\ianitor-wifi.log`. Most likely a svchost group or a missing service DLL.
- Step 4 passes and step 5 is empty: `nwifi.sys` or `vwififlt.sys` is not binding on top of the adapter. Check that
  they are in `System32\drivers` and that the `NativeWifiP` and `vwififlt` services exist.

When you report, say which steps passed, on which chip, and the exact failure text of any that did not. A VM cannot
show that Wi-Fi works.

## The netsh commands the Wi-Fi tool uses

Everything the Wi-Fi tool does is plain `netsh wlan`. Version 1 handles WPA2-Personal and open networks. The user types
their own key into the tool; the tool stores nothing.

**Adapter and state**

    netsh wlan show interfaces

Labels to read: `Name` (absent means no adapter; the tool shows nothing), `State` (`disconnected`, `connected`,
`connecting`), and when connected `SSID`, `Signal`, `Radio type`, `Channel`. "There is no wireless interface on the
system." also means no adapter. The PE is en-US, so the labels are English.

**Scan**

    netsh wlan show networks mode=bssid

Each network block has `SSID N : <name>` (empty name = hidden), `Authentication` and `Encryption`, and per access
point `Signal` and `Channel`. Group access points under their SSID, show the strongest signal, sort by signal.

**Connect.** Write a profile (templates below) to a temp file, then:

    netsh wlan add profile filename="X:\Temp\<ssid>.xml" user=all
    netsh wlan connect name="<ssid>" ssid="<ssid>"

Poll `netsh wlan show interfaces` until `State : connected`, or give up after about 15 seconds (wrong key or out of
range). The IP arrives by DHCP: `wpeinit` has already started the DHCP client.

**Disconnect and forget**

    netsh wlan disconnect
    netsh wlan delete profile name="<ssid>"

**Profile XML** (write as UTF-8 without BOM; escape `&`, `<` and `>` in the name and key). WPA2-Personal, where
`<keyMaterial>` is the user's passphrase:

    <?xml version="1.0"?>
    <WLANProfile xmlns="http://www.microsoft.com/networking/WLAN/profile/v1">
      <name>{SSID}</name>
      <SSIDConfig><SSID><name>{SSID}</name></SSID></SSIDConfig>
      <connectionType>ESS</connectionType>
      <connectionMode>manual</connectionMode>
      <MSM><security>
        <authEncryption>
          <authentication>WPA2PSK</authentication>
          <encryption>AES</encryption>
          <useOneX>false</useOneX>
        </authEncryption>
        <sharedKey>
          <keyType>passPhrase</keyType>
          <protected>false</protected>
          <keyMaterial>{KEY}</keyMaterial>
        </sharedKey>
      </security></MSM>
    </WLANProfile>

Open network (no key): the same file, with `<authentication>open</authentication>`, `<encryption>none</encryption>`
and no `<sharedKey>` block. For a hidden network add `<nonBroadcast>true</nonBroadcast>` inside `<SSIDConfig>`.

Not in version 1, and to be confirmed on real hardware: WPA3-Personal (`<authentication>WPA3SAE</authentication>`),
enterprise 802.1X (EapHost and the EAP DLLs are included, but the window for certificates and identity is not built),
and band, channel or roaming choices.
