# Ianitor - Code Review Impressions & Gap-Closing Roadmap (2026-12-19)

Snapshot taken after the full read-only code review of `owntools/`, `pe/`, `samreset/`, and `footgun/`, and the four follow-up PRs merged into `main`:
- **#59**: Critical & High fixes (`2607A2` `bcdboot`/`bcdedit` + stale `$LASTEXITCODE` guards, `ianitor-install.ps1` StrictMode fix, fail-closed live-system write guards in Boot repair / `IanitorUefiWrite.ps1`, 4Kn GPT alignment in `IanitorEffigi.ps1`, BitLocker FVE copy fallback, Viper `UniqueId` guard, atomic `samreset.ps1` save, `Set-IatPicked` `-SilentArgs`, GDI+ caching/disposal, and `pe/panel/IanitorShellHost.ps1` extraction).
- **#60** (PR A): LiberNT `2607A2` disk & tool parity (SCSI -> NVMe/ATA identify probe, 48-bit DCO mask, `ianitor-pwsh7.ps1` `$PSHOME` fallback, shared `Get-IanitorLockedDrives` across 6 owntools, `diskpart`/`bcdedit`/`pwsh` CLI guards).
- **#61** (PR B): PowerShell state & resource hygiene (`ianitor-override.ps1` `-ErrorAction Stop`, `ianitor-virusscan.ps1` Runspace disposal, `Select-IanitorFolder` / `storage-about` / `ianitor-footgun.ps1` GDI+ cleanup, `IanitorEffigiWorker.ps1` `-join` precedence).
- **#63** (PR C): Menu watchdog `GlobalMemoryStatusEx` P/Invoke (no WMI UI-thread stalls, disposed `Process` handles) and `pe/panel/IanitorKeyboard.ps1` extraction.

---

## 1. Impressions of the Project

### Code maturity
Surprisingly battle-hardened where it hurts most; uneven in the seams where it grew fast.
- **Strong areas:**
  - *Failure-mode discipline*: comments cite real VM and hardware failures, and the code defends against real-world traps (dirty SAM hives via `seq1 -ne seq2`, Fast Startup / saved Windows sessions, first-sector and BCD backups before any write, `UniqueId` + stick-disk double-checks before wiping, `Reflection.Emit` P/Invoke with no `csc.exe`, off-screen test rendering with zero window flashes).
  - *Build and verification hygiene*: pinned SHA-256 hashes in `tools-manifest.json`, zero proprietary assets in git, ASCII enforcement, private-path checks, and fast pre-push verification (`tests/builder/check.ps1` + `tests/run-all.ps1`).
  - *Clean-room and GPL discipline*: thin, patch-minimal upstream forks (`TestDisk`, `PhotoRec`, `ntfs-3g`, `BleachBit`/PEroxide, `RecuperaBit`) with source shipping wired into the builder.
- **Areas still catching up:**
  - *Large single-file UI/engine scripts*: `IanitorEffigi.ps1` (~274 KB), `ianitor-effigi.ps1` (~176 KB), `ianitor-testdisk.ps1` (~131 KB), and `ianitor-unformat.ps1` (~112 KB) carry a wide blast radius per edit, and several tests scrape script source text directly rather than calling exported functions.
  - *PS 5.1 vs PS 7 boundary*: subtle runtime differences (`$ErrorActionPreference = 'Stop'` with native `2>&1`, `[NullString]::Value` vs `$null`, `StrictMode` array unrolling) still need conscious testing on both runtimes.

### Functionality
Unusually cohesive for a rescue toolkit - it feels like a technician's bench rather than a grab-bag of utilities.
- Organizing the menu around *problems* (Disks / Windows / Hardware) with plain-English explanations, pre-flight refusals, and automatic "before" backups (`SAM.samreset.bak`, `bcd-before-*.bak`, partition-table backups, wipe certificates) is Ianitor's strongest differentiator.
- Broad, practical coverage built over battle-tested CLI engines without reinventing them: Effigi, Disk Generalmajor + Litmus, Viper, TestDisk-I, PhotoRec-I, Salvage, Dossier, BitLocker detection/unlock, Boot repair (UEFI + BIOS/MBR), Windows repair, Startup doctor, PEroxide dejunker, ClamAV with quarantine + undo, Account unlock, Minidump reader, Licence transfer, App Transfer, and Hardware/Sensors.

### Biggest gaps
1. **LiberNT (`2607A2`) functional parity on Windows-repair tools:**
   - *UEFI NVRAM & BCD*: without `bcdboot.exe` / `bcdedit.exe` on LiberNT, Boot repair and Effigi now fail/skip safely, but technicians still cannot edit UEFI boot order or rebuild a Windows BCD on LiberNT.
   - *BitLocker unlock*: raw `-FVE-FS-` detection + Key ID readout works on LiberNT, but actually unlocking/reading files from a locked BitLocker volume still requires `manage-bde.exe` (WinPE only).
   - *Windows servicing*: `DISM /Image` / `sfc` / `chkdsk` steps degrade on LiberNT where WinPE had Microsoft's servicing stack.
2. **Automated live-boot verification on LiberNT:**
   - WinPE has deep VM-round coverage; LiberNT's storage stand-in (`IanitorStorageStandIn.ps1`), keyboard switching (`SPI_SETDEFAULTINPUTLANG`), and driver loading still need a repeatable live-CD smoke test pass.
3. **4Kn disk test coverage:**
   - 512e is well-exercised, and 4Kn GPT reads in Effigi and FVE metadata fallback in BitLocker are now hardened, but there is no automated 4Kn VHDX regression pass across Effigi, TestDisk-I, PhotoRec-I, and Viper.
4. **Monolithic Effigi scripts:**
   - `IanitorEffigi.ps1` (~3,800 lines) mixes pure binary/image parsers (GPT/MBR, E01, Clonezilla, Macrium, qemu-img) with live disk-cloning orchestration.

### Future opportunities
1. **100% `bcdedit`-free UEFI boot-order editing on LiberNT** using `SetFirmwareEnvironmentVariableExW` already present in `IanitorUefiWrite.ps1`.
2. **Read-only BitLocker file rescue on LiberNT** pairing the raw `-FVE-FS-` detector with a pinned open-source reader (`libbde` CLI / `bdeinfo` + `bdemount` or equivalent).
3. **Per-machine Rescue Case Folder / Job Report** grouping a single PC's hardware snapshot, SMART/Litmus results, Effigi map/log, BitLocker Key IDs, SAM backup, and wipe certificate.
4. **Distributable offline-first LiberNT ISO**: closing the BitLocker-unlock + UEFI-NVRAM + storage-driver gaps turns Ianitor into a legally clean, drop-in, ready-to-flash rescue OS.

---

## 2. Concrete Tasks to Close the Gaps

### Task 1 (P0 - LiberNT Parity): Native UEFI NVRAM edits without `bcdedit.exe`
- **Goal:** Make Boot repair -> Firmware boot entries (reorder, `BootNext`, delete, active toggle, restore) work on LiberNT when `bcdedit.exe` is absent.
- **Files:** `owntools/IanitorUefiWrite.ps1`, `owntools/ianitor-bootfix.ps1`, `tests/efiboot/test-efiboot.ps1`.
- **Implementation steps:**
  1. In `Invoke-EfiPlanChanges`, detect whether `bcdedit.exe` is present (or `$Map` is empty because `bcdedit.exe` is absent on LiberNT).
  2. When `bcdedit.exe` is absent, route all four operations through `Write-UwVariable` (which already handles `Boot####` active-bit writes and restore):
     - `delete`: write empty `byte[]` to `Boot####` (after enforcing `BootCurrent` guard) and remove the entry from `BootOrder`.
     - `order`: write `ConvertTo-EfiBootOrderBytes $op.Value` to `BootOrder`.
     - `next`: write `[BitConverter]::GetBytes([uint16]$op.Number)` to `BootNext`.
     - `clearnext`: write empty `byte[]` to `BootNext`.
  3. In `ianitor-bootfix.ps1` `Invoke-EbApply`, skip `Get-EfiBcdMap` when `bcdedit.exe` is absent and log that changes are written directly via UEFI firmware variables (keeping the existing backup-first + read-back verification untouched).
- **Acceptance criteria:**
  - On WinPE (where `bcdedit.exe` exists), existing `bcdedit` path is unchanged.
  - On LiberNT (no `bcdedit.exe`), reorder, delete, `BootNext`, and restore succeed with backup-first and read-back verification.
  - `tests/efiboot/test-efiboot.ps1` covers direct-NVRAM recorder tests for `order`, `delete`, `next`, `clearnext`, and `BootCurrent` refusal.

### Task 2 (P0 - LiberNT Parity): Read-only BitLocker file rescue on LiberNT
- **Goal:** Let a technician on LiberNT enter a 48-digit recovery key (already detected and Key-ID-matched by `owntools/ianitor-bitlocker.ps1`) and rescue files from a BitLocker volume without `manage-bde.exe`.
- **Files:** `tools-manifest.json`, `owntools/ianitor-bitlocker.ps1`, `dev/New-IanitorLiberNtOverlay.ps1`, `tests/bitlocker/test-bitlocker.ps1`.
- **Implementation steps:**
  1. Evaluate and pin a clean-room, open-source Windows CLI build of `libbde` (LGPL-3.0-or-later) or `dislocker` / `bde-decrypt` (keep source shipping in `tools-manifest.json`).
  2. Add a read-only rescue mode in `ianitor-bitlocker.ps1` when `manage-bde.exe` is absent: validate the 48-digit recovery key, open the volume read-only, and either expose/extract files to a chosen target folder or stream a decrypted raw image for Effigi/Dossier.
  3. Preserve the current clear message when neither `manage-bde.exe` nor the open-source helper is present on the stick.
- **Acceptance criteria:**
  - Entering a valid 48-digit key on LiberNT unlocks/reads a test BitLocker volume without writing to the source volume.
  - Wrong key fails cleanly in plain English with retry prompt.
  - Source archive and licence are wired into `tools-manifest.json` and pass `tests/builder/check.ps1`.

### Task 3 (P1 - Safety & Hardware): 4Kn synthetic VHDX regression suite
- **Goal:** Guarantee that 4Kn (`LogicalSectorSize = 4096`) disks never fail with `ERROR_INVALID_PARAMETER` (87) or miscalculate partition offsets/sizes across disk tools.
- **Files:** `tests/effigi/test-effigi-4kn.ps1` (new), `tests/run-all.ps1` (if host-safe), plus any fixes found in `owntools/IanitorEffigi.ps1`, `owntools/IanitorPartBackup.ps1`, `owntools/ianitor-bitlocker.ps1`, `owntools/IanitorTestDisk.ps1`, `owntools/IanitorPhotoRec.ps1`.
- **Implementation steps:**
  1. Build a small synthetic raw 4Kn disk image in `$env:TEMP` (no admin/VHDX mount required) with a valid 4096-byte-sector GPT header, non-4096-multiple entry array (e.g., 16 entries x 128 bytes = 2048 bytes), and an NTFS/FAT/BitLocker boot sector at LBA 6.
  2. Run `Read-EffigiTable`, `Backup-IanitorPartTable` parsers, and `Read-BdeBootSector` / `Read-BdeMetadataBlock` against the 4Kn image with a sector-alignment-enforcing stream wrapper (throws `IOException` if offset or length is not a multiple of 4096).
  3. Fix any remaining 512-byte hardcoded alignment or size assumptions surfaced by the test.
- **Acceptance criteria:**
  - Test runs without admin rights, puts no window on screen, and fails immediately if any read is not 4096-byte aligned.
  - Exit code 0 on both Windows PowerShell 5.1 and PowerShell 7.

### Task 4 (P1 - LiberNT Quality): Automated LiberNT live-CD smoke test pass
- **Goal:** Turn the manual LiberNT checks (`IanitorStorageStandIn.ps1`, `IanitorRegLoad.ps1`, `Set-Keyboard` via `SPI_SETDEFAULTINPUTLANG`, `Get-FgProbe` SCSI -> NVMe/ATA, `Get-IanitorLockedDrives`, `ianitor-pwsh7.ps1`) into a repeatable VM smoke test.
- **Files:** `tests/libernt/test-libernt.ps1`, `dev/vm-tests/` (new LiberNT smoke script using `Invoke-IanitorAgent.ps1`).
- **Implementation steps:**
  1. Add host-level mock tests in `tests/libernt/test-libernt.ps1` for:
     - `Get-IanitorLockedDrives` fallback when `manage-bde.exe` is absent.
     - `Get-FgProbe` SCSI -> NVMe -> ATA fallback order and `$isFlash` classification.
     - `ianitor-pwsh7.ps1` `$PSHOME\pwsh.exe` fallback under `pwsh`.
     - `Get-MemoryStatus` returning positive `TotalMB` and `FreeMB`.
  2. Add a scripted VM smoke check that boots the LiberNT overlay ISO, runs the agent ping, verifies `Test-IanitorWinLiveSystem` is `$true`, checks `Get-Disk` via `IanitorStorageStandIn.ps1`, and verifies `ianitor-menu.ps1` starts without errors in `ianitor-menu.log`.
- **Acceptance criteria:**
  - Host portion passes in `tests/run-all.ps1` on both PS 5.1 and PS 7.
  - VM smoke script produces a pass/fail summary with zero manual clicks.

### Task 5 (P2 - Maintainability): Split `IanitorEffigi.ps1` pure parsers from live execution
- **Goal:** Reduce the blast radius of edits in `owntools/IanitorEffigi.ps1` (~3,800 lines) by extracting pure, side-effect-free parsers into focused library files (matching the `IanitorShellHost.ps1` / `IanitorKeyboard.ps1` pattern).
- **Files:** `owntools/IanitorEffigi.ps1`, new `owntools/IanitorEffigiFormats.ps1` (E01, Clonezilla, Macrium, packed xz/zstd, qemu-img readers), `Build-Ianitor.ps1` (if owntools are listed explicitly; verify copy rule), `tests/effigi/*.ps1`.
- **Implementation steps:**
  1. Verify how `Build-Ianitor.ps1` and `dev/New-IanitorLiberNtOverlay.ps1` copy `owntools\*.ps1`.
  2. Extract the read-only image-format parsers (E01, Clonezilla, Macrium, packed) into `owntools/IanitorEffigiFormats.ps1` with no top-level `param()` block and pure ASCII.
  3. Dot-source `IanitorEffigiFormats.ps1` from `IanitorEffigi.ps1`.
- **Acceptance criteria:**
  - All `tests/effigi/test-effigi*.ps1` suites and `tests/builder/check.ps1` pass with 0 failures.
  - `IanitorEffigi.ps1` drops by ~1,000+ lines with zero behavioral change.

### Task 6 (P2 - Technician UX): Optional per-PC Rescue Case Folder
- **Goal:** Allow a technician to group all artifacts from one repair job (logs, hardware report, Effigi map/report, SAM backup, BCD backup, wipe certificate, App Transfer hand-off) into `<stick>\ianitorpe\cases\<PC>-<date>\` with one click.
- **Files:** `owntools/IanitorCommon.ps1` (`Get-IanitorCaseDir`), `pe/panel/ianitor-menu.ps1` (optional "Start job / Export report" action), and incremental adoption in tools that call `Find-IanitorStick`.
- **Implementation steps:**
  1. Add a lightweight session marker (`<stick>\ianitorpe\active-case.txt` or env var `IANITOR_CASE_DIR`) read by `Get-IanitorLogDir` / `Get-IanitorCaseDir` in `IanitorCommon.ps1`, defaulting to existing `<stick>\ianitorpe\logs` when no case is active (zero breaking change).
  2. Add a small "Export job folder" action that collects the session's logs and summaries into a single readable folder with an index file.
- **Acceptance criteria:**
  - Existing default paths (`<stick>\ianitorpe\logs\...`) remain unchanged when no case is started.
  - When a case is active, new logs/backups/certificates land cleanly inside the case folder.

### Task 7 (P1 - Security Hardening): SAM password detector & BitLocker unlock hardening
- **Goal:** Close security and accuracy gaps in `samreset/samreset.ps1` and `owntools/ianitor-bitlocker.ps1`.
- **Files:** `samreset/samreset.ps1`, `owntools/ianitor-bitlocker.ps1`, `tests/samreset/test-samreset.ps1`, `tests/bitlocker/test-bitlocker.ps1`.
- **Implementation steps:**
  1. **SAM (`samreset/samreset.ps1`):**
     - Audit `Get-Accounts` blank-password detection (`$a.Blank = ($ntlen -eq 0)`) against modern Windows AES revision-2 SAM `V` structures (which can hold a non-zero header even for an empty password).
     - In `Set-BlankPassword`, zero the old LM/NT hash payload bytes inside the `V` value in addition to clearing `V_LM_LEN` / `V_NT_LEN`, so old encrypted hash bytes are not left behind as residue.
     - Document/surface cleanup guidance for `SAM.samreset.bak` on the target disk once the technician confirms login succeeded.
  2. **BitLocker (`owntools/ianitor-bitlocker.ps1`):**
     - Avoid echoing the 48-digit recovery key to console scrollback and avoid passing `-RecoveryPassword $key` on the `manage-bde.exe` command line where process arguments are visible (prefer `manage-bde`'s interactive prompt or stdin handling where supported, matching the `-Password` branch).
     - Check `$LASTEXITCODE -eq 0` alongside output text instead of relying only on English string matching (`$r -match 'successfully unlocked|unlocked\.'`).
     - In raw `-FVE-FS-` mode (`Find-LockedVolume`), do not treat a `HasClearKey` (suspended / waiting-for-activation) volume as locked.
- **Acceptance criteria:**
  - `test-samreset.ps1` verifies old hash bytes are zeroed on blanking and AES-rev2 empty-hash headers are classified accurately.
  - `test-bitlocker.ps1` verifies `HasClearKey` volumes are excluded from `Find-LockedVolume` and exit-code checks do not depend on English locale strings.

