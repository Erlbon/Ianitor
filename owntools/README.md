# Ianitor own-tools

29 Nov 2026. The build-our-own tools that replace the closed black boxes and carry the
Ianitor theme natively (crediting upstream). Decided in the project's decision record
(findings) and `functions-reuse-plan.md`; theming + rebuild plan in this repo's `theming\`.

**Approach (Erlend, 29 Nov): build standalone, smallest-first, consolidation-ready.** Don't
pre-architect one monolith on paper; build each tool on the SHARED foundation so folding them
into one themed hub later is cheap, and let the VM/PE realities decide when and in what
language to merge. Each tool dot-sources `IanitorTheme.ps1` + `IanitorCommon.ps1`, so they
look identical and share plumbing.

## Shared foundation

| File | Role | PE placement |
|---|---|---|
| `IanitorTheme.ps1` | palette as .NET colours (copy of ianitor-theming\palette\...) | `X:\Windows\Web\Ianitor\IanitorTheme.ps1` |
| `IanitorCommon.ps1` | themed WinForms helpers (form, header, label, button, card, clipboard, credit) | `X:\Windows\Web\Ianitor\IanitorCommon.ps1` |

## Tools

| Tool | Replaces | File | Status |
|---|---|---|---|
| Key-finder + rescue record | NirSoft ProduKey (32B) | `ianitor-keyfinder.ps1` | **BUILT**, tested on this laptop |
| Minidump reader | NirSoft BlueScreenView (31A) | `ianitor-minidump.ps1` | **BUILT**, parser tested on synthetic dumps |
| Boot repair | Startup Repair / bootrec (WinRE only, not in plain WinPE) | `ianitor-bootfix.ps1` | **BUILT** 30 Nov: bcdboot rebuild + chkdsk, UEFI only; laptop dry-run tested, VM run needs a test Windows |
| Disks & hardware (one window, tabs Disks / Health / Sensors) | the "GUI for diskpart" on the Storage API; LHM UI / CDI SMART (33C) | `ianitor-disks-hardware.ps1` + `IanitorDisks.ps1` (+ `IanitorProbe.ps1`: names ext4, ZFS, LUKS ... read-only, like blkid; also used by Footgun), `IanitorHealth.ps1`, `IanitorSensors.ps1` (thin launchers `ianitor-diskman.ps1`, `ianitor-health.ps1`, `ianitor-sensors.ps1`) | **BUILT**, not yet wired into the build; sensors beyond ACPI zones wait on the driver test (33C) |

### ianitor-keyfinder.ps1

Reads your own machine's own Windows licence for a clean reinstall:
- **Firmware (OEM/MSDM) key** via the licensed `SoftwareLicensingService.OA3xOriginalProductKey`.
- **Installed Windows key** from `DigitalProductId` (long-public decode, handles Win8+), from the
  LIVE registry, or an **OFFLINE SOFTWARE hive** (`-Hive <path>`) on a dead install.

No activation bypass, no key generation, no crypto, no secret/password recovery - single-purpose
on purpose (lower AV-heuristic surface than NirSoft; Defender-safe by design, decision 32B).

- **Rescue record (Save; X: is gone at restart):** a text record saved off-box for a
  post-mortem / rebuild, holding: PC identity (name / make / model / serial, from WMI), **keys**
  (firmware + Windows), **BitLocker recovery key(s)**, **Wi-Fi profiles**, and the **installed-
  programs list** (from the Uninstall registry keys - 110 on this laptop in test). Two buttons:
  **Save to stick** (writes `<stick>\ianitorpe\keys\<PC>-rescue.txt` directly - auto-detects the
  stick, PE-robust, no dialog) and **Save as...** (SaveFileDialog for a network drive / any
  location). Plaintext, opt-in. `-Save <path>` does the same headless (tested).
  - **BitLocker:** recovery passwords for ACCESSIBLE volumes via Get-BitLockerVolume, else
    manage-bde parsing (works in the PE against an attached/unlocked disk; a LOCKED volume
    can't yield its own key, by design).
  - **Wi-Fi: LIVE OS ONLY.** `netsh wlan ... key=clear` reads the RUNNING system's profiles; in
    a rescue PE that's the PE (empty). The dead box's profiles are DPAPI-encrypted XML, not
    recovered here - so Wi-Fi capture is for making the record on the live box before wipe. en-US
    match (the PE is en-US).
  - **UI shows COUNTS only** for programs / BitLocker / Wi-Fi - the secret values live only in
    the saved file, never on screen (so a screenshot carries no BitLocker/Wi-Fi secret).
  - **Office keys: ADDED.** Legacy MSI Office -> full key via DigitalProductId (same decode;
    works live and offline -Hive). Modern Click-to-Run -> last-5 + edition + status via OSPP.VBS
    (LIVE OS ONLY; needs cscript/WinPE-Scripting; no full key exists for C2R - honest label
    "(last 5)", no Copy button on partials). Tested on this laptop: OSPP found two C2R licenses
    with last-5 + status; no legacy MSI present (so no full Office key, which is correct for C2R).

### ianitor-minidump.ps1

Replaces NirSoft BlueScreenView (31A). Reads the small kernel dumps in `\Windows\Minidump` and
shows the **bugcheck (stop) code + name + the four parameters + crash time**, by parsing the
public DUMP_HEADER format directly (no debugger, no symbols, self-contained). Credits the format.

- **Explains, not just numbers:** a built-in knowledge base of ~23 common stop codes gives a
  plain-language **explanation** + **likely cause / what to try**, and **labels each parameter**
  (e.g. 0x0A P1 = referenced address, P2 = IRQL, P3 = 0 read/1 write). Unknown codes fall back to
  a "search the web" hint. Every dump also has a **Search web** button (opens a Bing search for
  the code + name; in a browserless PE it copies the search URL to the clipboard instead).
- **Scope v1:** bugcheck code/name/params/time + explanation. **Faulting-MODULE attribution
  ("caused by driver") is a later pass** (needs a stack/symbol walk); the stop code + explanation
  are what you act on meanwhile. Honestly labelled in the UI.
- **Modes:** default window (reads `%SystemRoot%\Minidump`); `-DumpPath <dir|file>` for a dead
  box's folder (e.g. `D:\Windows\Minidump`); `-Probe` (console); `-Save <path>` (text summary);
  `-RenderPng <f>`. Save button in the UI too.
- **PE placement:** `X:\Windows\Web\Ianitor\ianitor-minidump.ps1`; menu entry
  `powershell -WindowStyle Hidden -File ...\ianitor-minidump.ps1`. Category: System & Keys.
  BlueScreenView is **not shipped** (replaced). Handles x64 (PAGEDU64) and x86 (PAGEDUMP) headers.
- **Tested (this laptop):** parses clean; the parser read synthetic x64 dumps correctly (bugcheck
  0x0A IRQL_NOT_LESS_OR_EQUAL and 0x133 DPC_WATCHDOG_VIOLATION, params, time); themed UI renders
  (minidump-preview.png). No real crashes on this box, so a VM/real-dump pass is the next check.
- **Modes:** default = themed window; `-Probe` prints keys (testing); `-RenderPng <f>` draws the
  window to a PNG; `-Hive <path>` adds a dead install's SOFTWARE hive; `-Save <path>` writes the
  report with no UI.
- **PE placement:** `X:\Windows\Web\Ianitor\ianitor-keyfinder.ps1`; a Programs-menu / desktop
  entry runs `powershell -WindowStyle Hidden -File X:\Windows\Web\Ianitor\ianitor-keyfinder.ps1`.
  Category: System & Keys. It is the replacement for ProduKey - **ProduKey is not shipped** (32B).
- **Tested (this laptop, PS 5.1):** all three scripts parse; firmware key reads + decodes; live
  key reads (shows BBBBB-... on this volume/KMS Enterprise box, which is correct - no retail key
  is stored). Themed UI renders (keyfinder-preview.png).
- **VM-gated:** the OFFLINE `-Hive` path uses `reg load`, which hits Windows error 87 for elevated
  processes Claude starts on this laptop (findings.md). Test the offline path in the VM or in
  Erlend's own admin shell. Roadmap: auto-scan disks for `\Windows\System32\config\SOFTWARE`
  (shared disk-enum plumbing, lands with the disk GUI).

Preview: `keyfinder-preview.png` (contains this laptop's own firmware key - local only, do not
circulate).
