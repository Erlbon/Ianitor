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

| Fake drive check (3 Dec, 800A-807B) | Linux f3 (f3probe, f3write/f3read, f3fix); H2testw / ValiDrive are closed | `ianitor-fakecheck.ps1` + `IanitorFakeCheck.ps1` (engine) + `IanitorFakeCheckWorker.ps1` (one job, hidden process); uses Footgun's `IanitorWipe.ps1` for the disk list and refusals | **BUILT**, host-tested on test-file fake sticks (`tests\fakecheck\`); VM round next |
| Recover formatted disk (3 Dec, 808A-819A) | RecuperaBit (GPL-3) for NTFS; PhotoRec second; DMDE dropped (818A) | `ianitor-unformat.ps1` (window) + `..\recuperabit\ianitor_unformat.py` (worker) + `..\recuperabit\engine\` (RecuperaBit, unchanged); a stick part in `\ianitorpe\recuperabit` | **BUILT**, host-tested on image copies (`tests\unformat\`); VM round next (raw disk reads untested) |

### ianitor-fakecheck.ps1

Is this USB stick or SD card really as big as it says? The method of f3 (Digirati, GPL-3), our own code (MIT).
- **Quick probe** (seconds): marker blocks at base + 2^k, then a binary search, then 16 spread checks; finds a drive
  that wraps round (writes past the real size land on the start) or drops what is written. Every block is read and
  saved first and put back afterwards, last saved first (801A), with a journal on the stick
  (`\ianitorpe\logs\fakecheck-journal-<serial>.bin`) until it is back; an interrupted probe offers "Put the saved
  blocks back". Volumes are locked and dismounted while it runs (removable sticks cannot go offline).
- **Fill test** (hours, only after the probe found the size real): 1 GiB test files whose every 4 KiB sector names
  its own place; each new file (16 chunks) and every earlier file (one chunk) is sampled as it goes (802A); stops at
  the first fault; else a full read-back: good / overwritten / changed, real write and read speeds. Test files
  removed at the end (802B).
- **Make it usable at the real size** (806B, fakes only): one MBR partition of the real size, FAT32 up to 32 GB, else
  exFAT (diskpart), after typing the confirm code (Footgun's rule: last 6 of the serial, else a made-up code).
- USB, SD and MMC only (803A; internal disks are not listed), plus virtual test disks. Footgun's refusals: never the
  IanitorPE stick, never the running system's disk, outside Ianitor only VHD/VHDX. The report goes to
  `<stick>\ianitorpe\reports\fakecheck-<serial>-<time>.txt` by itself after every job (807B), plus Save as.
- Test hooks: `-FakeDrives tests\fakecheck\fake-drives.json` (test files in the temp folder), `-RenderPng` with
  `-RenderState`, `-AutoJob probe|fill|fix` (runs a real job through the window), `-DryRun`, `-Probe`.

### ianitor-unformat.ps1

Recover formatted disk (3 Dec, 808A-819A): the files and folders back from an NTFS disk that was quick-formatted by
mistake. Our own window over RecuperaBit (Andrea Lazzarotto, GPL-3, pure Python, unchanged), PhotoRec as the second try.
- The worker `recuperabit\ianitor_unformat.py` (GPL-3 because it imports the engine) runs on PEroxide's embeddable
  Python: `probe` (partition table, file systems), `scan` (reads every sector, only READS the patient; state saved to
  `<stick>\ianitorpe\recovered\scans\<id>.state` every 15 s, `--resume` goes on), `tree` (tab-separated list),
  `restore` (exactly the ticked files; files it cannot restore get no empty placeholder and are named in the report).
  Raw disks are read in whole 4 KB blocks; an unreadable block is zeros and counted.
- One window, steps top to bottom: 1 Patient (SMART first: warning signs = "Copy it first" / "Scan it anyway"; SSD
  warned; no NTFS = "This is exFAT. This tool reads NTFS only." + PhotoRec), 2 Scan (bar, time left, Stop, go on after
  a restart), 3 What was found (tree with tick boxes, filter row All / Pictures / Documents / Video / Other with
  counts, "Lost folder N" with a hint, Tick all, Untick all, Find a name, Restore ticked), 4 Restore to (a new folder
  on the stick if it has room; Change; never the patient; report beside the files; Open in Dossier), 5 PhotoRec on
  the right partition with the common types, waited for until it has really finished, listed by kind.
- Test hooks: `-Images tests\unformat\images.json` (patients that are image files), `-RenderPng` + `-RenderState`
  + `-RenderTree`, `-RenderAll <folder>` (every state in one process), `-AutoJob scan|restore|photorec|all`,
  `-Python`, `-Worker`, `-PhotoRec`, `-WorkDir`, `-TargetDir`, `-Probe`.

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
