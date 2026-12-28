# Handover: Ianitor on LiberNT amd64, moving to another PC (11 Dec 2026, 15:45)

Written on the laptop for the work to go on on the new PC with another client. Everything below was measured or
decided on the laptop up to 11 Dec 2026 15:45. `<scratch>` means the laptop's Claude scratch folder (under Temp).
Nothing there is in git unless this file says so.

**Updated on the new PC, 13 Dec 2026:** the partition-type fix is verified, LiberNT work stays on our fork for now, and
a LiberNT live CD with Ianitor inside starts the panel by itself (all below). Since that day `<scratch>` also means
the unpacked copy of the scratch folder on the new PC; what was made there is only on the new PC.

## Our head goals

These are the owner's words or decisions, with dates.

1. **A free rescue OS under Ianitor.** It replaces the x64 WinPE under Ianitor/RodaPE. It is a rescue OS, not a
   desktop OS: "a perfectly acceptable use. Launching a full-scale Desktop OS, perhaps less so" (7 Dec 2026).
2. **LiberNT is the base, amd64 only.** "We have discarded ReactOS and are using LiberNT" and "i386 is not
   interesting to us" (10 Dec 2026). LiberNT: https://github.com/LiberNT/LiberNT, our fork
   https://github.com/Erlbon/LiberNT. Never work on i386. Platform choices (x86/x64, BIOS/UEFI, build flavour)
   are the owner's, asked first, never filed as facts.
3. **Not tied to the WinPE model.** "with LiberNT, there is no rationale why we should keep to a PE instance"
   (2607A, 10 Dec 2026). Ianitor's changes for LiberNT must not assume a PE (no wpeutil, winpeshl or wpeinit).
4. **What the rescue OS must run** is what our programs need: .NET, PowerShell 7, WinForms, WPF, Roda and
   Ianitor (recorded 7 Dec 2026 for the earlier fork; it is still the yardstick).
5. **Our own fast project, fixes offered back.** We never wait on upstream. A bug fix we make is offered to
   LiberNT as a pull request with a test that pins Windows 11's behaviour, AI use disclosed, and only posted after
   the owner's yes for that one report or PR (1461A).
   For now nothing is offered upstream: "fork only for now, it is still a PoC" (13 Dec 2026).

## Where things stand

### Ianitor (this repo)

- The LiberNT changes 2600-2607 are in main through PR #23, PR #26 and PR #27. The quick tests pass on the LiberNT
  amd64 live CD under BIOS and UEFI (10 Dec 2026). The host test is `tests\libernt\test-libernt.ps1`.
- Left from 2611A (work and log folders follow the system drive): `owntools\IanitorDiskSpace.ps1` line 630 skips
  the RAM disk only when the system drive is X:, and `IanitorTheme.ps1` line 36 (both copies) checks X: for Roda
  settings. Not fixed yet.
- On the new PC, 13 Dec (amd64 release live CD of cac80a73, QEMU WHPX, Ianitor 002189a), BIOS and UEFI: the quick tests
  4 passed, 0 failed, 1 skipped (peroxide, no Python), 17:56 to 18:01; the branch checks for 2600-2607
  (`branchtest.ps1`, blank 256 MB disk) 26 OK, 0 failed, 18:04 to 18:06.

### Ianitor inside a LiberNT live CD (13 Dec, PR #34)

- `dev\New-IanitorLiberNtOverlay.ps1 -PwshZip <zip> -IcuMsi <msi> -Out <new folder>` writes the files, a file list
  and a registry INF. Add to the release live CD's configure line (below)
  `-DLIVECD_EXTRA_FILE_LIST=<Out>/livecd-files.lst -DLIVECD_EXTRA_REGISTRY_INF=<Out>/livecd-run.inf`, then
  `ninja -C <outdir> liberntiso`. A WSL build reads the folder through `/mnt`. LiberNT's source is not changed.
- **Roda is the shell** since 28 Dec 2026, so Explorer's desktop no longer shows before Ianitor. The user's `Shell` value
  runs `pe\libernt-start.vbs`, which runs `pe\libernt-start.cmd` without a console: ICU is installed (PowerShell cannot
  start before that, so it is a `.cmd`), `pe\libernt-progress.ps1` shows the steps below the door, the menus' shortcuts
  are made, and the panel starts Roda. The panel starts Explorer when no shell is left: 5 s after exit code 1, for
  which LiberNT's winlogon starts none, and 20 s after any other. "Restart desktop" brings Roda back.
- This needs a LiberNT that opens folder windows while another program is the shell. Before that fix they never appear.
- **The compositor (`dwm`) stays on** since 23 Dec 2026. From 13 to 23 Dec the script switched it off, because the
  screen stopped at its first frame with the LiberNT of that time. LiberNT 71376d482bb does not do that. With the
  compositor off, Roda's lower bar is not drawn, and its Programs menu redraws as a whole at each mouse move (it flickers).
- **LiberNT's own programs:** Explorer's Start menu is not there while Roda is the shell. `pe\libernt-shortcuts.ps1` puts
  the shortcuts from LiberNT's Start menu folder, and its Control Panel, in a LiberNT column of Roda's Programs menu.
  Roda draws the desktop icons (`EnableDesktop`); This PC, Network and the browser are shortcuts from the same script.
- **Sign-out does nothing** on the live CD, and a shut down after it does not work either (28 Dec, `shutdown /l`; a
  comment in LiberNT's winlogon says so too). Roda's menu there does not offer it.
- The CD built at 19:41 (391 MB, 261 MB without Ianitor) started the panel by itself at 19:42 (BIOS) and 19:45
  (UEFI), screen live, about 1,150 MB of 2 GB free with the panel running. From a second CD the panel opened Disk
  Generalmajor (18:29 and 18:55).
- Seen on LiberNT: setting the keyboard layout fails; setting the time zone fails (no `PrivilegeCheck` entry point);
  some text in Disk Generalmajor is cut off (Calibri is not on the CD; that this is the cause is not checked); the
  panel still shows "Restart desktop".
- 16 Dec, the built CD with a blank 1 GB disk (NTFS and FAT32 partitions), BIOS, 20:34 to 20:44: all 21 own tools
  opened a window and none exited; the disk tools show both partitions. No action was run. Seen: headings and lines
  are cut off in every window; the log text in Logs is too dark to read; PhotoRec warns that the disk is failing when
  its health is only "Unknown"; PEroxide shows an error and empty names with no Windows on the disk. Disk space,
  PhotoRec, Virus scan, PEroxide and Vigil say their program is not on the CD.
- Keyboard layout: fixed in `ianitor-menu.ps1` (LiberNT refuses `SPIF_UPDATEINIFILE`); checked in the VM at 20:46,
  a new program then gets Norwegian. Not yet on a built CD. Time zone: still fails, the fault is LiberNT's
  (`api-ms-win-downlevel-advapi32-l1-1-1` leads to `kernel32.dll`, which has no `PrivilegeCheck`).
- 17 Dec, cut-off text: the CD has no Calibri, LiberNT used Microsoft Sans Serif, whose bold draws 15 to 29 % wider
  than the label measures. The overlay now substitutes Source Sans Pro (which LiberNT has) in the CD's registry. CD
  rebuilt (`...cac80a737a9-ianitor-20261217.iso`, has the keyboard fix too) and measured in the VM: the substitution
  works, headings are whole. Bold lines still overflow by about 4 px, so some lose their last character. LiberNT's
  Setup window also came up over the tools during the run.
- 17 Dec, that window: LiberNT's `userinit` starts Setup on every live CD (seen 2.5 minutes after login).
  `libernt-start.cmd` now waits for `userinit` to end and closes the Setup started at that moment. Checked in the VM
  (CD `...-ianitor-20261217b.iso`): the automatic one was closed, and one started as the desktop icon does it stayed.
- VM scripts added on the new PC in `<scratch>\libernt-census\loop-amd64`: `inner-live-quick.cmd`,
  `inner-live-autostart.cmd` (starts nothing, reports what started by itself), `inner-live-libernt-start.cmd`,
  `panel.ps1`, `screentest.ps1` (counts different screenshots); `run.ps1` and `vm.ps1` got `-Vga`. The runs are in
  `RUNS.md`.
- The laptop's `build-payloads.ps1` deletes the whole `payloads-amd64` folder before it writes.
- 27 Dec, BIOS settings (`owntools\ianitor-bios.ps1`, only on the LiberNT stick): it needs LiberNT from
  our fork's `master`, whose loader puts the list of settings in the registry. Built CD in a VM with UEFI and made-up
  settings, 23:03 to 23:07: opened from its tile, one value changed, read back, and put back from the saved copy. The same
  CD starts with an old BIOS too. **Not tested on a real PC.** Known limit: a BIOS can accept a value and ignore it (AMD
  boards keep some settings in a second place, the APCB, which this tool does not write).
- 28 Dec, BIOS tuning and MemTest86+ (cards 4430 to 4435): the same tool has a Tuning view, and the first start after a
  change shows what the BIOS kept. `check-bios-<PC>.json` in `ianitorpe\backups` holds the change until it is answered.
  The memory test needs LiberNT from our fork's `master` (since 28 Dec): build with `BOOTLOADER_MEMORY_TEST` (the overlay
  script says how). Ianitor sets the UEFI variable `LiberNTBootOnce` to the id of the entry, and LiberNT's boot manager
  deletes it and starts that entry once. The firmware must start the stick again, so put the stick first in the boot
  order. MemTest86+ is GPL-2.0. Its source: <https://memtest.org/download/v9.20/mt86plus_9.20.src.zip>.
  Tried in a VM on 28 Dec with a made-up BIOS (the last CD's system with these scripts and a new boot part): write,
  restart, the check, the processor test, one start of the memory test, Keep, and the old value back. With 1.5 GB of
  memory the processor test crashed (PowerShell 7 got no memory for its heap); with 2.5 GB it ran. Not tried: a real
  PC.
- 28 Dec, the first full CD with every tool (`-ToolsCache`) and the memory test: Ianitor `ff19255`, our LiberNT fork
  `25df32adf6e`, built in WSL 10:25 to 11:11, 785 MB. Its `boot.wim`, which is loaded into memory, is 718 MB. Tried in a VM
  (UEFI, 4 GB, made-up BIOS) 11:13 to 11:18: Roda and the full menu start; BIOS settings shows its suggestion;
  `qemu-img` makes and reads a qcow2 file; `ddrescue` prints its version; the source files, `SOURCES.md` and Effigi's
  `SOURCE.txt` are there; the memory test starts once, and the CD starts normally after it. Seen: the tile of Disk
  Generalmajor cuts off its last line when the tab has all its tiles. Not tried: a real PC, a USB stick, a PC with
  little memory. That CD does not have the licence texts that the overlay script adds since then.
- 28 Dec, the BIOS window, round two (seven flaws in its look). The window now draws its rows, tick boxes, arrows and the
  scroll bar of the settings list itself: LiberNT's own scroll bar stays partly white under its handle, also with the
  theme `DarkMode_Explorer`. The menu list has a line "Not written yet" with the changes that wait. Tried in a VM (the CD
  of 28 Dec with these scripts copied over its own) 12:42 to 13:01: mouse, wheel and keyboard, a list of choices, scrolling with
  all three, one write, a restart, and the check after it. Not tried: a real PC, dragging the bar, a BIOS with
  hundreds of settings.

### Space tally: the GPL and LGPL sources

The sources are not on the stick while we test, and "we are not putting out a stick that has more code than programs on
it" (Erlend, 28 Dec). `docs/SOURCES.md` links to each source, and the overlay script puts that page on the CD.

**On the CD (Erlend, 28 Dec: "for the ones that has no sources, we can include the sources unless they are
gigantic"):** the source of the seven parts without an official GitHub repository, 51.1 MB in `boot\source`: gettext 32.0
(two versions), libiconv 10.2 (two versions), libunistring 4.8, GMP 2.1, libtasn1 1.7, GPT fdisk 0.2, ddrescue 0.1. The
folder is in `boot`, because LiberNT's build packs the other folders into `boot.wim`, which is loaded into memory. With
`-ToolsCache` only.

This is what all the sources would take, as packed files. Update the table and that page when a GPL or LGPL part comes in, goes
out or gets a new version. 1 MB = 1,000,000 bytes.

| Source of | MB | Where the size comes from |
|---|---:|---|
| LiberNT itself | 227.6 | measured 28 Dec: our fork at `1c06d634759`, `git archive` with gzip |
| qemu-img and its libraries | 170.0 | `tools-manifest.json` |
| ClamAV | 45.7 | `tools-manifest.json` |
| Effigi tools (ddrescue, GPT fdisk, ntfs-3g, MSYS2 runtime) | 35.7 | `tools-manifest.json` |
| TestDisk and PhotoRec | 24.4 | `tools-manifest.json` |
| BleachBit (PEroxide) | 4.7 | `tools-manifest.json` |
| libewf | 2.6 | `tools-manifest.json` |
| Dossier | 1.9 | measured 28 Dec: `git archive` with gzip |
| libbde | 1.7 | `tools-manifest.json` |
| 7-Zip | 1.6 | `tools-manifest.json` |
| PawnIO and its modules | 1.1 | `tools-manifest.json` |
| WinDirStat | 1.0 | `tools-manifest.json` |
| MemTest86+ | 0.5 | the download on memtest.org |
| **Total** | **518.5** | |

### LiberNT fork (https://github.com/Erlbon/LiberNT)

- **Partition type after a format: verified on amd64, fork only.** Branch `fmifs-parttype`, commit cac80a73, on
  LiberNT master aa987f18.
  - Problem: a partition formatted as NTFS, FAT32 or FAT keeps type 0x06.
  - Windows 11, measured by the owner on a 64 MB MBR VHD (10 Dec, 22:57 and 23:08): FormatEx itself sets NTFS 0x07,
    FAT32 0x0C, FAT 0x0E (exFAT 0x07; LiberNT has no exFAT formatter). diskpart's format and format.com do the same.
  - The change: `dll/win32/fmifs/format.c` sets the type after a good format; `base/system/diskpart/format.c`
    now formats through FormatEx (it called the file system DLL directly); the test
    `modules/rostests/apitests/fmifs/FormatEx.c` checks FAT32, FAT and NTFS through FormatEx and FAT32 and NTFS
    through `diskpart.exe`.
  - Runs on the new PC, 13 Dec, amd64 release live CD, QEMU WHPX, 64 MB blank disk, `fmifs_apitest FormatEx`:
    old CD 47834c28f94, BIOS, 15:56: 68 tests, 5 failures (all 0x06). CD of cac80a73, BIOS 17:11 and UEFI 17:12:
    68 tests, 0 failures. A fresh diskpart read 07 after diskpart's NTFS format and 0C after
    `format.com /FS:FAT32`. To repeat: `run.ps1 -Payload <payload> -Launcher launcher-live.cmd
    -Inner inner-live-fmifs.cmd -BootIso <CD> -DataDiskMB 64` (add `-Uefi`); the payload holds `fmifs_apitest.exe`
    and `COMMIT.txt`.
  - cppcheck 2.19.0: nothing in either `format.c`; in `FormatEx.c` only `intToPointerCast` on the
    `INVALID_HANDLE_VALUE` comparisons.
  - A pull request text is drafted (`<scratch>\libernt-fork-test\pr-body-fmifs.md`) and not posted.
  - Open if it is ever offered upstream: not built for i386 or arm64; `fmifs_apitest` not run on Windows 11; not
    built on a newer master (513 commits ahead on 13 Dec, merges without conflicts); what Windows 11 does to other
    partition types such as 0x27 is not measured, and the fix replaces any type on an MBR disk; LiberNT's
    CONTRIBUTING.md asks for a real e-mail on commits, ours use the GitHub no-reply address.
- **reg load / reg unload: waiting.** Branch `reg-load` d5dc7d04 adds both to reg.exe, with a test; booted 10 Dec
  (old CD fails 10 of 45, new CD 48 of 48, BIOS and UEFI); matches Windows 11. The owner: "Can't this wait until we see
  if he reacts?" LiberNT already has two open PRs for it, #2329 and #2340. Post nothing; look at those two again
  when he asks.
- **Branches `ci-reg-load` and `ci-fmifs`** carry a trimmed GitHub build file. They are fork-only, never for
  upstream. `ci-fmifs` also has three empty "retrigger" commits from 11 Dec.
- **Issues already posted to LiberNT** after the owner's yes (10 Dec): #2319 (reg.exe has no load/unload) and
  #2321 (dism.exe has no /Image servicing).

### No GitHub builds

GitHub stopped running workflows on the fork on 11 Dec ("Workflows are not currently being run on this fork due to
the scale of GitHub Actions usage"). Five builds of about an hour each in ten hours did it. The owner: "I have said
before that private repos can never run CI, due to this." So LiberNT is built **locally** from now on (see below),
and GitHub Actions is not used for it.

## What to download and set up on the new PC

1. **Git, GitHub CLI (`gh`) and Windows PowerShell 5.1** (in Windows). Log `gh` in as Erlbon. Python 3 for the
   small helper steps.
2. **Clone this repo** (Erlbon/Ianitor) and switch its hooks on: `git config core.hooksPath .githooks`. The
   pre-push hook runs `tests\run-all.ps1`.
3. **Clone the fork:** `git clone https://github.com/Erlbon/LiberNT` and fetch the branches `fmifs-parttype`,
   `reg-load`, `ci-fmifs`, `ci-reg-load`. Add upstream: `git remote add upstream https://github.com/LiberNT/LiberNT`.
   Fork commits use the owner's GitHub no-reply address, never a real email.
4. **A LiberNT build machine: Ubuntu 26.04 in WSL 2** (set up on the new PC 13 Dec). Keep the WSL disk off the system
   drive (`wsl --manage Ubuntu --move <folder>`). The steps follow the fork's `.github/workflows/build.yml`:
   - `apt-get install build-essential cmake ninja-build flex bison ccache wget xz-utils tar python3-mako
     python3-yaml python3-packaging glslang-tools msitools cppcheck`. Without `build-essential` a fresh Ubuntu has
     `pcc` as `cc` and `configure.sh` fails on `stdio.h`; delete the half-made output folder before trying again;
   - RosBE: `sh rosbe-unix-bootstrap.sh` from https://github.com/LiberNT/libernt-build-toolchain (installs to
     `~/.local/opt/rosbe`, 3.6 GB), then `. ~/.local/opt/rosbe/rosbe-env.sh`;
   - when the build runs without a terminal that is being read (a background job of an AI client), first
     `export REACTOS_NESTED_BUILD_MIRROR=1`; otherwise the live CD build hangs writing progress to `/dev/tty`;
   - live CD (release): `./configure.sh --release --clang -a amd64 -DREACTOS_TARGET_NT=0xA00
     -DBOOTLOADER_WIM_RAMDISK=ON -DENABLE_LNTWEB=ON -DBOOTLOADER_DEBUG_PORT=FILE -DENABLE_RDPSERVER=ON
     -DRDPSERVER_FROM_SOURCE=ON -DENABLE_CCACHE=1`, then `ninja -C <outdir> submodules` and
     `ninja -C <outdir> liberntiso` (about half an hour on the new PC, 2.5 GB output folder);
   - tests (debug): `./configure.sh --clang -a amd64 -DREACTOS_TARGET_NT=0xA00 -DENABLE_ROSTESTS=1
     -DENABLE_CCACHE=1`, then `ninja -C <outdir> submodules` and `ninja -C <outdir> fmifs fmifs_apitest diskpart`
     (about a minute after configure).
5. **QEMU for Windows with WHPX.** Switch on the Windows feature "Windows Hypervisor Platform". The QEMU that Roda
   installs for itself is the laptop's version (11.1.93, with `edk2-x86_64-code.fd` for UEFI): point `$q` in
   `vm.ps1` at its folder. `mkisofs.exe` can be cross-built from LiberNT's `sdk/tools/mkisofs` with RosBE's
   MinGW-GCC: a small CMake project that defines `add_host_tool` as `add_executable`, adds that folder, links
   statically, and takes only `libernt/buildno.h` from the build tree. KVM inside WSL2 does NOT run LiberNT amd64
   (tested 10 Dec: "KVM: entry failed, hardware error 0x0"), so VM runs stay on WHPX.
6. **Copy from the laptop** (none of it is in git). All of it is packed in one zip on the laptop,
   the carry-over zip in `<scratch>`, with a read-me; on the new PC it unpacks into the scratch folder there
   (D:, not C:):
   - the VM harness, `<scratch>\libernt-census\loop-amd64` (134 KB): `run.ps1`, `vm.ps1`, `qmp.ps1`,
     `launcher-live.cmd` and the `inner-live-*.cmd` files. Since 12 Dec its scripts find every path from their own
     folder, so the scratch folder can be on any drive as long as the layout is kept. QEMU and `mkisofs.exe` are
     expected under `<scratch>\defenestrator\` (see the read-me);
   - the notes: `<scratch>\ianitor-libernt-notes\HANDOVER.md`, `<scratch>\libernt-census\HANDOVER.md` and `RUNS.md`;
   - the Windows 11 measurements: `<scratch>\diskpart-type\` (scripts and results) and
     `<scratch>\libernt-fork-test\win11-baseline.*`;
   - the draft PR text for reg load: `<scratch>\libernt-fork-test\pr-body-upstream.md`, and the other two PRs'
     diffs in `others\`;
   - the old CD (the "unfixed" reference): `LiberNT-clang-amd64-release-47834c28f94.iso` in
     `<scratch>\libernt-census\img-amd64-live\`. The fixed CDs can be rebuilt.
   - The owner's rules for the AI client: `%USERPROFILE%\.claude\CLAUDE.md` and the memory folder, if the new client
     is Claude Code; otherwise read the rules list at the end of this file.
7. **Downloads for the payloads:**
   - PowerShell 7.7.0 x64 (zip, .NET 11.0.0) from https://github.com/PowerShell/PowerShell/releases;
   - full ICU for LiberNT: `gh release download icu-72.1-1 -R LiberNT/LiberNT`, the amd64 zip and MSI. Without
     it no .NET program starts on the stock CD.

## Next steps

Done on the new PC on 13 Dec: the local build, the new test failing on the old CD and passing on the new one (BIOS and
UEFI), cppcheck, the pull request draft, and the start chain (2610) as far as the live CD above.

Open, the owner's call: a USB stick and real hardware (also whether the compositor has to be off there); the tools
opened on the built CD, the disk tools against a disk; the keyboard layout, the time zone, the cut-off text and the
"Restart desktop" tile; Wi-Fi, the network log and the agent at boot (not in the start script); a drive that
reports device number 0xFFFFFFFF.

## Rules that come with the work

- amd64 only. Every result names its platform (amd64, BIOS or UEFI, which CD).
- No GitHub Actions for this work; build and test locally.
- Ianitor tests never show a window. Every action has a button; keys are only shortcuts.
- No drive paths in any file of this repo (`tests\builder\check.ps1` refuses them, and so does the pre-push hook).
- LiberNT's AGENTS.md: smallest change, a test that pins Windows 11's behaviour and fails on the unfixed code, no
  comments in code diffs, cppcheck on the changed files, commit subject `[COMPONENT]` with a Problem/Why/How body,
  no sleeps or timeouts in tests, never invent behaviour.
- Nothing is posted upstream (issue, PR, comment) without the owner's yes for that one item.
- Ask the owner before merging a pull request; on his yes, merge it and pull main.
- Every report carries clock times, read from the clock.
