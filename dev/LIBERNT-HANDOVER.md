# Ianitor on LiberNT: how it works and how to build it

For developers. Ianitor on LiberNT is a live CD without Windows PE. It is an alpha, and there is no download.
"Tried" below always names where: a virtual machine (VM) or a real PC. Dates are the days of the tests.

## Goals

1. A free rescue system under Ianitor, in place of Windows PE. It is a rescue system, not a desktop system.
2. The base is [LiberNT](https://github.com/LiberNT/LiberNT), amd64 only. Our changes are in
   [our fork](https://github.com/Erlbon/LiberNT).
3. Ianitor's changes for LiberNT must not assume Windows PE (no `wpeutil`, `winpeshl` or `wpeinit`).
4. LiberNT must run what our programs need: .NET, PowerShell 7, WinForms, WPF, Roda and Ianitor.

## How the live CD works

- `dev\New-IanitorLiberNtOverlay.ps1 -PwshZip <zip> -IcuMsi <msi> -Out <new folder>` writes the files, a file list
  and a registry INF. Add to the release live CD's configure line (below)
  `-DLIVECD_EXTRA_FILE_LIST=<Out>/livecd-files.lst -DLIVECD_EXTRA_REGISTRY_INF=<Out>/livecd-run.inf`, then
  `ninja -C <outdir> liberntiso`. A WSL build reads the folder through `/mnt`. LiberNT's source is not changed.
- **Roda is the shell** since 28 Dec 2026, so Explorer's desktop does not show before Ianitor. The user's `Shell` value
  runs `pe\libernt-start.vbs`, which runs `pe\libernt-start.cmd` without a console. That script installs ICU (PowerShell
  cannot start before that, so it is a `.cmd`), shows the steps with `pe\libernt-progress.ps1`, makes the menus' shortcuts
  and starts the panel. The panel starts Roda. When no shell is left, the panel starts Explorer: 5 s after exit code 1,
  for which LiberNT's winlogon starts none, and 20 s after any other. "Restart desktop" brings Roda back.
- This needs a LiberNT that opens folder windows while another program is the shell. Before that fix they never appear.
- **The compositor (`dwm`) stays on.** With the compositor off, Roda's lower bar is not drawn, and its Programs menu
  flickers.
- **LiberNT's own programs:** `pe\libernt-shortcuts.ps1` puts the shortcuts from LiberNT's Start menu folder, and its
  Control Panel, in a LiberNT column of Roda's Programs menu.
- **LiberNT's Setup** starts on every live CD. `libernt-start.cmd` waits for `userinit` to end and closes the Setup that
  started at that moment.
- **Text:** the CD has no Calibri. The overlay puts Source Sans Pro, which LiberNT has, in its place in the registry.
- **The size:** the first CD with every tool (`-ToolsCache`, 28 Dec) was 785 MB. Its `boot.wim`, which is loaded into
  memory, was 718 MB.

### BIOS settings and the memory test

- `owntools\ianitor-bios.ps1` is only on the LiberNT stick. It needs LiberNT from our fork's `master`, whose loader puts
  the list of settings in the registry.
- The first start after a change shows what the BIOS kept. `check-bios-<PC>.json` in `ianitorpe\backups` holds the change
  until it is answered.
- A BIOS can accept a value and ignore it. AMD boards keep some settings in a second place, the APCB, which this tool
  does not write.
- The memory test needs LiberNT from our fork's `master`, built with `BOOTLOADER_MEMORY_TEST` (the overlay script says
  how). Ianitor sets the UEFI variable `LiberNTBootOnce` to the id of the entry. LiberNT's boot manager deletes it and
  starts that entry once. The firmware must start the stick again, so put the stick first in the boot order.
- MemTest86+ is GPL-2.0. Its source: <https://memtest.org/download/v9.20/mt86plus_9.20.src.zip>.

### Known limits

- Sign-out does nothing on the live CD, and a shut down after it does not work either.
- Setting the time zone fails: `api-ms-win-downlevel-advapi32-l1-1-1` leads to `kernel32.dll`, which has no
  `PrivilegeCheck`. The fault is LiberNT's.
- Some bold lines are about 4 px too wide, so they can lose their last character.
- The processor test crashed in a VM with 1.5 GB of memory. With 2.5 GB it ran.
- `owntools\IanitorDiskSpace.ps1` skips the RAM disk only when the system drive is X:, and `IanitorTheme.ps1` (both
  copies) checks X: for Roda's settings.
- The host test is `tests\libernt\test-libernt.ps1`.

## The GPL and LGPL sources

[docs/SOURCES.md](../docs/SOURCES.md) links to each source, and the overlay script puts that page on the CD. Most sources are
not on the CD, because they would take more room than the programs.

**On the CD:** the source of the seven parts without an official GitHub repository, 51.1 MB in `boot\source`: gettext 32.0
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

## Build LiberNT

Build in Ubuntu 26.04 in WSL 2. The steps follow the fork's `.github/workflows/build.yml`:

1. Install the packages: `apt-get install build-essential cmake ninja-build flex bison ccache wget xz-utils tar
   python3-mako python3-yaml python3-packaging glslang-tools msitools cppcheck`. Without `build-essential` a fresh Ubuntu
   has `pcc` as `cc`, and `configure.sh` fails on `stdio.h`. Then delete the half-made output folder before you try again.
2. Install RosBE: `sh rosbe-unix-bootstrap.sh` from <https://github.com/LiberNT/libernt-build-toolchain>. It goes to
   `~/.local/opt/rosbe` (3.6 GB). Then run `. ~/.local/opt/rosbe/rosbe-env.sh`.
3. For a build without a terminal (a background job), run `export REACTOS_NESTED_BUILD_MIRROR=1` first. Otherwise the live
   CD build hangs when it writes its progress to `/dev/tty`.
4. Live CD (release): `./configure.sh --release --clang -a amd64 -DREACTOS_TARGET_NT=0xA00
   -DBOOTLOADER_WIM_RAMDISK=ON -DENABLE_LNTWEB=ON -DBOOTLOADER_DEBUG_PORT=FILE -DENABLE_RDPSERVER=ON
   -DRDPSERVER_FROM_SOURCE=ON -DENABLE_CCACHE=1`, then `ninja -C <outdir> submodules` and
   `ninja -C <outdir> liberntiso`. The output folder takes 2.5 GB.
5. Tests (debug): `./configure.sh --clang -a amd64 -DREACTOS_TARGET_NT=0xA00 -DENABLE_ROSTESTS=1
   -DENABLE_CCACHE=1`, then `ninja -C <outdir> submodules` and `ninja -C <outdir> fmifs fmifs_apitest diskpart`.

The overlay also needs these downloads:

- PowerShell 7.7.0 x64 (zip) from <https://github.com/PowerShell/PowerShell/releases>.
- The full ICU for LiberNT: `gh release download icu-72.1-1 -R LiberNT/LiberNT`, the amd64 zip and MSI. Without it no .NET
  program starts on the CD.

## Test in a VM

Use QEMU for Windows with WHPX (the Windows feature "Windows Hypervisor Platform"). KVM inside WSL 2 does not run LiberNT
amd64 (tried 10 Dec: "KVM: entry failed, hardware error 0x0").

## Changes for LiberNT itself

- Each result names its platform: amd64, BIOS or UEFI, and which CD.
- Follow LiberNT's `AGENTS.md`: the smallest change, a test that pins the behaviour of Windows 11 and fails on the old code,
  and cppcheck on the changed files.
- **Partition type after a format** (branch `fmifs-parttype` of our fork, not offered to LiberNT): a partition formatted as
  NTFS, FAT32 or FAT kept type 0x06. Windows 11 sets NTFS 0x07, FAT32 0x0C and FAT 0x0E. The branch does the same, in
  `dll/win32/fmifs/format.c`, and `diskpart` now formats through FormatEx. The test `fmifs_apitest FormatEx` had 5 failures
  before and 0 after (13 Dec, VM, BIOS and UEFI).
- Our reports to LiberNT: [#2319](https://github.com/LiberNT/LiberNT/issues/2319) (`reg.exe` had no load or unload; closed
  as done on 13 Dec) and [#2321](https://github.com/LiberNT/LiberNT/issues/2321) (`dism.exe` has no `/Image` servicing;
  open on 30 Dec).
