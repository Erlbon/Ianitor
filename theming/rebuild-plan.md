# Ianitor theming - the rebuild / build-our-own side (plan, not built)

29 Nov 2026. Companion to the skin files in this folder. Covers the tools that CANNOT be
skinned and so must be rebuilt or replaced by our own, each wearing the Ianitor theme
natively and crediting its upstream. All of this is already decided in `findings.md` /
`functions-reuse-plan.md`; this doc pulls the own-tool side together through the theming
lens and pins the shared palette they all use. No code is written here.

**Shared rule for every own-tool below:** build on `palette\IanitorTheme.ps1` (WinForms/GDI+)
or `palette\ianitor-palette.json` (anything else) so the whole PE reads as one system, and
put a one-line upstream credit in the About/footer ("SMART engine: CrystalDiskInfo (MIT);
sensors: LibreHardwareMonitorLib (MPL-2.0)" etc.). "Reuse openly and visibly, never silently."

---

## Why these are rebuilt, not skinned

| Tool today | Problem | Replacement | Decision |
|---|---|---|---|
| NirSoft **ProduKey** | closed, unskinnable, AV-flagged (PUA), bundling-restricted | **own key-finder** | 32B |
| NirSoft **BlueScreenView** | same family, same problems | **own minidump reader** | 31A |
| **CrystalDiskInfo** chrome | MIT but bespoke MFC skin; Std Edition can't take arbitrary colours | **reuse its SMART engine** in our panel (preferred) / rebuild from source (lower value) | 33C |
| **LibreHardwareMonitor** default UI | "not pleasing"; cluttered | **own front end** on LibreHardwareMonitorLib | 28A / 33C |
| **diskpart** GUI wish | diskpart is CLOSED - can't take its code | **own disk GUI on the Windows Storage API** | 29 Nov follow-up |
| DMDE | closed freeware, no source | **removed** (gone from the build since 5975454; it was the accepted exception, 29C) | 29C, then 5975454 |
| Macrorit Partition Expert | closed freeware, no source | **removed** 6 Dec 2026 (the owner "a"): no download, and Disk Generalmajor does its jobs | 29C, then 6 Dec |

---

## 1. Own key-finder (replaces ProduKey) - decided 32B, "build now"

- **What:** read the firmware/OEM key from ACPI `MSDM` table and the installed Windows'
  `DigitalProductId` from its OFFLINE registry hive (`SOFTWARE\Microsoft\Windows NT\
  CurrentVersion`). No secret-recovery, no cracking (deliberately - Defender-safe).
- **Stack:** PowerShell + WinForms (reads MSDM via `Get-CimInstance
  SoftwareLicensingService` / raw table; decodes DigitalProductId with the known algorithm).
  Small, PE-native, already-present APIs.
- **Theme:** WinForms window on `IanitorTheme.ps1`. A card per found key (firmware / each
  installed Windows on each disk), amber heading, copy button.
- **Credit:** none needed (own algorithm/public format), but note the DigitalProductId
  decode is a long-public method.
- **Effort:** small-medium. **Theming cost on top: trivial** (dot-source the palette).

## 2. Own minidump reader (replaces BlueScreenView) - decided 31A

- **What:** read `C:\Windows\Minidump\*.dmp` on the wreck: bugcheck code + parameters,
  the faulting module/driver, timestamp. Enough to answer "what killed this box".
- **Stack:** parse the minidump header/streams directly (documented MINIDUMP format), or
  shell `cdb`/`kd` if the Debugging Tools are ever on the PE (they are not now - direct
  parse keeps it self-contained). PowerShell + a small struct reader, WinForms list.
- **Theme:** WinForms on `IanitorTheme.ps1`; a table (dump, bugcheck name, module) with the
  Ianitor header style; `bad` red for the bugcheck cell.
- **Credit:** "Minidump format: Microsoft (public)." Bugcheck-code names table credited.
- **Effort:** medium (the struct parse is the work). **Theming cost: trivial.**

## 3. Unified "components + temps + health" panel - decided 33C (driver-gated)

The big-ticket own-tool, the clearest expression of the common theme. Build in this order:

- **Step 0 (gate):** one VM pass - does a WinRing0-style ring-0 sensor driver load in plain
  ADK WinPE under Secure Boot? (Same gate HWiNFO/LHM both face.) Build the UI only after.
- **SMART side (always works, build first):** reuse **CrystalDiskInfo's MIT SMART engine**
  (or `smartctl` from smartmontools, 34A, as the data source) -> disk list with the health
  colour (good/caution/bad from the palette), temp, hours, reallocated sectors.
- **Sensors side (only if the driver loads):** **LibreHardwareMonitorLib** (MPL-2.0) tree of
  CPU/board/GPU temps + voltages. If no driver, this pane says so and the panel is SMART-only
  (degrade gracefully, never silently - findings.md).
- **Stress side (separate piece):** own CPU-load generator with live temps beside it (LHM only
  reads). GPU stress out of scope in a PE.
- **Theme:** WinForms/WPF native on the palette - amber section headers, slate cards, the
  status colours. This is where the theme shows best.
- **Credit:** CrystalDiskInfo (MIT) + LibreHardwareMonitorLib (MPL-2.0) + smartmontools (GPL,
  if used) named in the About.
- **Effort:** large (it is three tools in one). **Theming cost: native, no extra.**

## 4. Own disk-management GUI on the Windows Storage API - 29 Nov follow-up

- **What:** the "GUI for diskpart" wish, done right. diskpart is closed, so build on the
  **Storage Management WMI provider** already in the PE (WinPE-StorageWMI): `Get-Disk`,
  `Get-Partition`, `New-Partition`, `Format-Volume`, `Set-Partition` (MSFT_Disk /
  MSFT_Partition / MSFT_Volume). Create / resize / format / set-active / assign-letter.
- **Stack:** PowerShell + WinForms over the Storage cmdlets. PE-native, no CLI-scraping.
- **Theme:** WinForms on the palette; a disk/partition map bar (slate segments, amber for the
  selected partition), an action strip.
- **Credit:** none (OS API); the only partition tool on the stick since Partition Expert went (6 Dec 2026).
- **Effort:** medium-large. **Theming cost: trivial.** Would dovetail with panel #3 into one
  "disks & hardware" surface.

## 5. CrystalDiskInfo rebuild-from-source - the lower-value option (part of 33C)

- CrystalDiskInfo is **MIT**, so rebuilding to restyle its chrome is legal and possible, BUT:
  it is a bespoke **MFC/C++** app with its own skin system; restyling the chrome to slate/
  amber is real C++ work (dialog templates, custom draw) for a result that is still "a themed
  CrystalDiskInfo", not an Ianitor-native panel.
- **Verdict:** prefer **reuse of just its SMART engine** inside panel #3 (same MIT grant,
  far more payoff, native theme). Keep the full rebuild on record only as a fallback if we
  ever want CDI's exact UI but themed. **Effort if ever done: large** (C++/MFC build + restyle).

---

## Sequencing (fits findings.md 36A)

1. **Now / cheap:** the skin pass in this folder (Notepad++, Qt qss; Sumatra's skin went with SumatraPDF, 1402B) - config only.
2. **Decided, build-own, small-first:** key-finder (#1), then minidump reader (#2) - both
   clear the NirSoft black boxes from the public build.
3. **Driver-gated, bigger:** the health panel (#3), SMART side first, sensors if the driver
   loads; disk GUI (#4) can share its frame.
4. CDI from-source (#5): only if reuse ever proves not enough.

Everything here carries the Ianitor theme by construction (own code on the shared palette),
which is the whole point of replacing the closed black boxes rather than tolerating them.
