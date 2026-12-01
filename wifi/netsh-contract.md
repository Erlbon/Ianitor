# netsh Wi-Fi contract - backend <-> frontend (connect UI)

29 Nov 2026. Agreed interface between the **Wi-Fi backend** (this session: WLAN stack + driver) and the
**Wi-Fi frontend** (the themed connect panel, `ianitor-wifi-frontend`). Scope v1: **WPA2-Personal + open**.
Everything the UI does is plain `netsh wlan`; the backend guarantees that once Part A+B are up, these commands
work (the hardware pass is what proves it). No secret-handling: the user types their own key into their own panel.

The backend has already verified the files/registry closure; the frontend can build against this contract now and
drop in once the stack is up. **Nothing here needs admin beyond what the PE already runs as (SYSTEM).**

---

## 1. Is there an adapter, and its state

    netsh wlan show interfaces

Parse these labels (en-US PE; the backend's `notae-wifi-snippet.ps1` has a tested regex you can reuse):
- `Name`   - adapter name (null/absent => no WLAN adapter; show nothing / "no Wi-Fi hardware")
- `State`  - `disconnected` | `connected` | `connecting`
- `SSID`, `Signal` (e.g. `82%`), `Radio type` (`802.11ax`), `Channel` - when connected
- "There is no wireless interface on the system." => treat as no adapter.

## 2. Scan for networks

    netsh wlan show networks mode=bssid

Per network block: `SSID N : <name>` (empty name = hidden), `Authentication` (`WPA2-Personal`, `Open`,
`WPA3-Personal`...), `Encryption` (`CCMP`), and per-BSSID `Signal` (%) + `Channel`. Group BSSIDs under their SSID;
show the strongest signal. Sort by signal desc.

## 3. Connect

Open or WPA2-Personal needs a **profile** first, then connect. Build the profile XML (templates below), save to a
temp file, then:

    netsh wlan add profile filename="X:\Temp\<ssid>.xml" user=all
    netsh wlan connect name="<ssid>" ssid="<ssid>"

Poll `netsh wlan show interfaces` until `State : connected` (or a timeout ~15 s => failed: wrong key / out of range).
On connected, the IP arrives by DHCP (wpeinit already started the DHCP client); show it from the notae facts.

## 4. Disconnect / forget

    netsh wlan disconnect
    netsh wlan delete profile name="<ssid>"

---

## Profile XML templates (write as UTF-8, no BOM)

**WPA2-Personal** (`<keyMaterial>` = the user's passphrase; `protected=false` = plaintext key, which is correct for a
one-shot PE connect the user drives):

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

**Open** (no key):

    <?xml version="1.0"?>
    <WLANProfile xmlns="http://www.microsoft.com/networking/WLAN/profile/v1">
      <name>{SSID}</name>
      <SSIDConfig><SSID><name>{SSID}</name></SSID></SSIDConfig>
      <connectionType>ESS</connectionType>
      <connectionMode>manual</connectionMode>
      <MSM><security>
        <authEncryption>
          <authentication>open</authentication>
          <encryption>none</encryption>
          <useOneX>false</useOneX>
        </authEncryption>
      </security></MSM>
    </WLANProfile>

Escape `&<>` in the SSID/key for XML. For a **hidden** SSID add `<nonBroadcast>true</nonBroadcast>` inside
`<SSIDConfig>` (flagged for later; manual SSID entry in the UI).

---

## Flagged for later (NOT in v1), confirm on the hardware pass

- **WPA3-Personal (SAE)**: `<authentication>WPA3SAE</authentication>`. Needs the stack's SAE support - verify on
  real hardware; some adapters/driver combos only do WPA2 in a PE. The backend injects the full stack, so SAE
  *should* be there, but it is unproven.
- **Enterprise / 802.1X (EAP)**: out of scope v1. The backend ships EapHost + the EAP DLLs, so it is not blocked,
  but the UI work (certs, identity) is deferred.
- **Band/channel selection, roaming**: not needed for a rescue connect.
