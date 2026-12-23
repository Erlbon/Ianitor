# Ianitor

Ianitor is a project of rescue and repair tools for Windows PCs. Its biggest part is **IanitorPE**: a Windows rescue
stick that boots a PC from USB, runs in memory, and helps you test, repair and rescue it when its own Windows will not
start. You make IanitorPE yourself, on your own Windows PC, with the builder in this repository.

Webpage: [erlbon.github.io/ianitor](https://erlbon.github.io/ianitor/)

## The parts of Ianitor

- **IanitorPE**: the rescue stick (Windows PE with a desktop, a menu sorted by problem, and the tools below).
- **The builder**: the window and engine in this repository that make IanitorPE from your own ADK and Windows image.
- **Our own tools**, each with its own name: Disk Generalmajor (disks at a glance, with Litmus, the fake drive check),
  Viper (disk wiper), Salvage (recover a formatted disk), Effigi (copy a failing disk to a new one),
  TestDisk-I and PhotoRec-I (our patched builds of TestDisk and PhotoRec, with their own windows),
  PEroxide dejunker (built on BleachBit), Boot repair, Windows repair, Startup doctor, Account unlock, Hardware,
  Minidump reader, Licence transfer and App Transfer.
- **RodaPE**: the desktop. It is the IanitorPE build of [Roda](https://github.com/Erlbon/Roda), our fork of an
  open-source desktop (credited below).

Where we change other people's open-source tools, we send the fixes back to their makers.

## What is on the stick

The IanitorPE menu has three tabs, sorted by the problem you have:

- **Disks**: check or change a disk (Disk Generalmajor, CrystalDiskInfo, TestDisk-I, Viper) and get the
  files off it (Unlock BitLocker, Dossier, Find files, Effigi, Salvage, PhotoRec-I).
- **Windows**: make it start and clean it (Boot repair, Windows repair, Startup doctor, Virus scan, PEroxide dejunker,
  Account unlock, Registry Editor, Minidump reader, Logs) and put it on again (Licence transfer, App Transfer, Install Windows).
- **Hardware**: Hardware (sensors and parts) and Memory test.

Every tool is open source, or at least free. A closed freeware tool is off until you tick it in the builder.

## Why there is no ready-made ISO

Ianitor is built on Windows PE from Microsoft's Windows ADK. The ADK's licence allows Windows PE to be used
for installing and recovering Windows, and it does not allow the ADK to be published or handed on for others
to copy. So every user builds Ianitor from their own copy of the ADK. The builder downloads the other tools from
their makers when you build, and checks each file with its known hash (a fingerprint).

## What you need

- Windows 10 or 11, x64, and administrator rights.
- About 20 GB free for the work folder.
- An internet connection for the first build.
- The Windows ADK and its Windows PE add-on. The builder installs them for you with
  [pinget](https://github.com/Devolutions/pinget) (Devolutions, MIT licence). It always uses pinget, never
  winget: it downloads pinget first and checks its signature. You can also install them yourself from
  [Microsoft's ADK page](https://learn.microsoft.com/windows-hardware/get-started/adk-install).
  Ianitor is tested with version 10.1.26100.9457.
- A Windows. Ianitor takes the Wi-Fi parts, Windows' own Wi-Fi drivers for the stick and a few files that Windows PE
  lacks from it. On Windows 11 24H2 or 25H2 (x64) the builder uses this PC's own Windows: nothing to download. Elsewhere,
  choose your own Windows 11 ISO, install.esd or install.wim, or let the builder download Windows' own ESD from
  Microsoft (about 4.4 GB, through the Media Creation Tool's catalog, checked against Microsoft's own SHA-1).
  Every file the build adds is checked against the PE; one that cannot load in it is left out and named at the end.

## How to build

1. Double-click `Start-Builder.cmd`. Windows asks once for administrator rights.
2. Work down the page. Each line shows a mark when it is ready:
   - Folders, first: the work folder, where every download, the build, its temporary files and the logs go (about
     20 GB), and the output folder for the ISO. The builder suggests `IanitorBuild` on the internal drive with the
     most free space that is not the Windows drive, and uses the Windows drive only on a PC that has no other. Nothing
     is downloaded or written until you press **Use this folder** or choose another one. The builder remembers your
     choice in `builder-work-folder.txt` beside it. When it installs the ADK, the kit goes onto the work folder's
     drive too; only Microsoft's package cache (about 1.9 GB) stays on the Windows drive.
   - This PC: the Windows ADK and its Windows PE add-on. **Install the ADK** downloads their installers into the
     work folder (`cache\adk`).
   - Windows source
   - Tools: closed freeware is off until you tick it, because its licence is yours to accept
   - What to make: the ISO is always made, and you can also make a USB stick. Here you also choose:
     - the keyboard on the stick and the time zone (both start as this PC's own);
     - Secure Boot signing: 2011 (older PCs, the default) or 2023 (PCs with Microsoft's 2023 Secure Boot
       certificate). Not sure? Keep 2011. If a PC will not start the stick, make a new stick with 2023;
     - extra drivers (optional): a folder of storage or network drivers that goes into the PE itself;
     - **Get virus signatures now**: the stick's own ClamAV fetches them on this PC, so Virus scan works on a
       PC with no network.
3. Above **Build Ianitor** one line says what the build will contain and what is left out, and why. Press
   **Build Ianitor**. The run shows each step in plain words, with a percentage, the time taken and a bar.
   If a part could not go in, the run ends amber and names it.
   - **Stop** is offered only while stopping is safe, for example during downloads.
   - **Open the log** opens the builder's log in the work folder.
   - Writing to the USB stick erases everything on it. This cannot be undone. Before anything is written, you must
     type the stick's letter.

The build itself is done by `Build-Ianitor.ps1`, from the settings file the window writes
(`<work folder>\ianitor-build-settings.json`). Open PowerShell as administrator and run these in this order:
1. Download Windows (only if you do not use your own file): `IanitorBuild.ps1 -Do FetchEsd`.
2. Download the tools: `IanitorBuild.ps1 -Do FetchTools`.
3. Build: `Build-Ianitor.ps1`.

```powershell
powershell -File IanitorBuild.ps1 -Do FetchEsd   -Settings <settings.json>
powershell -File IanitorBuild.ps1 -Do FetchTools -Settings <settings.json>
powershell -File Build-Ianitor.ps1 -Settings <settings.json>
```

## On the stick

Beside the PE, the stick (and the ISO) carries a folder `\ianitorpe`:
- `stick.id`: how the tools in the PE find the stick (for logs, reports and saved keys);
- `whats-on-this-stick.txt`: what this build has and what it left out;
- `keyboard.txt`: the keyboard the PE starts with;
- `drivers\storage` and `drivers\net`: put your own drivers here (one folder per driver, with its .inf, .sys
  and .cat); the PE loads them when it starts;
- the PEroxide engine and ClamAV with their source code, when they are in the build;
- `recuperabit`: the engine of Salvage (recover formatted disk) (RecuperaBit, GPL-3.0-or-later, with its source).

`Update-IanitorStick.ps1` at the stick's root fetches fresh virus signatures on any Windows PC with internet:
right-click it, **Run with PowerShell**.

## Developer builds

How Ianitor itself is tested, and the builder's **Developer** section: see [`dev\README.md`](dev/README.md).

## Files

| File or folder | What it is |
|---|---|
| `ianitor-builder.ps1` | the window |
| `Build-Ianitor.ps1` | the engine: makes the PE from one settings file |
| `IanitorBuild.ps1` | the shared library: settings, checks, the Windows catalog, hash-checked downloads, the engine's progress lines |
| `IanitorPe.ps1` | image helpers for the engine: import tables, the DLLs Windows PE lacks, COM proxy keys, driver catalogs, offline service keys (no Python needed) |
| `tools-manifest.json` | other people's tools: maker's URL, known hash, licence, on or off by default, where they go |
| `Start-Builder.cmd`, `Start-Builder.ps1` | start the window with administrator rights |
| `Update-IanitorStick.ps1` | copied to the stick's root: fresh virus signatures on any Windows PC |
| `pe\` | `pe\panel\` = the IanitorPE menu and boot scripts; `pe\w11ppi-start.cmd` = the start script |
| `owntools\` | Ianitor's own tool windows and their shared modules (`IanitorTheme.ps1`, `IanitorCommon.ps1`, `IanitorQuarantine.ps1`, ...) |
| `peroxide\` | "PEroxide dejunker": our patch set for BleachBit. **This folder is GPL-3.0-or-later** (`peroxide\COPYING`) |
| `clamav\` | our `freshclam.conf` for Virus scan (ClamAV itself is fetched, never kept here) |
| `lhm\licenses\` | licence texts for LibreHardwareMonitorLib and PawnIO (shipped beside their DLLs) |
| `theming\`, `art\` | app skins, the palette, background pictures and the icon |
| `footgun\`, `samreset\` | the engines of Viper (disk wipe) and Account unlock |
| `recuperabit\` | the Salvage (recover formatted disk) worker and RecuperaBit's source |
| `wifi\` | the Wi-Fi injector and boot step. Its build inputs are made from your own Windows image and are not in git |
| `tests\` | `tests\builder\check.ps1` (engine tests) and each tool's host tests |
| `docs\` | `STYLE.md`: how we write Ianitor's text. `.vale.ini` and `.vale\` hold the checks for it |
| `dev\` | the developer's VM round scripts. Their local folders come from ONE file, `dev\ianitor-dev-settings.json`. `Run-IanitorVm.ps1 -BuilderStick` boots what a user gets (a VHDX written by MakeWinPEMedia /UFD; `-FromIso` boots the ISO) |

Nothing from Microsoft and no other maker's program is in this repository: the engine takes them from your ADK, your
Windows image, the tools' own download links (`tools-manifest.json`) or local folders named in the settings
(`ToolPaths`).

## Credits

- Windows PE, DISM and the ADK: Microsoft, from your own installation.
- pinget: Devolutions, MIT.
- PEroxide's community rules are [Winapp2](https://github.com/MoscaDotTo/Winapp2) (CC BY-SA 4.0); the filter that
  decides which are offered comes from [Kestrel](https://github.com/mustafamelihcetin/kestrel-app) (MIT).
- PEroxide is built on BleachBit (GPL-3.0-or-later); Virus scan runs ClamAV (GPL-2.0); the sensors use
  LibreHardwareMonitorLib (MPL-2.0) and PawnIO (GPL-2.0); Salvage (recover formatted disk) is built on RecuperaBit
  (Andrea Lazzarotto, GPL-3.0-or-later).
- TestDisk-I and PhotoRec-I are our builds of TestDisk and PhotoRec (Christophe Grenier, GPL-2.0) with our
  patches. Effigi uses GNU ddrescue (GPL-3.0), GPT fdisk's sgdisk (Rod Smith, GPL-2.0) and ntfs-3g's ntfsclone and
  ntfsresize (GPL-2.0), and qemu-img (GPL-2.0) to convert images. Their sources ship on every stick that has them.
- The desktop, RodaPE, is built from [Roda](https://github.com/Erlbon/Roda), a fork of the
  [Cairo Desktop Environment](https://github.com/cairoshell/cairoshell) (Apache-2.0).
- Each tool's maker and licence is listed in `tools-manifest.json` and shown in the window.

## Licence

Ianitor's own code is under the MIT licence (`LICENSE`), except the `peroxide\` folder, which is GPL-3.0-or-later.
Our patches in `testdisk\source` and `effigi\source` carry the licence of the program they change, and
`recuperabit\engine` is RecuperaBit's own source (GPL-3.0-or-later).

## Contact

<!-- erlbon-contact:start block -->
**Questions, ideas and bug reports**

Write to [erlbon@proton.me](mailto:erlbon@proton.me). Say which version you have (Help > About) and what you did; a debug log helps, where the app has one.
Have a GitHub account? You can also open an issue at [github.com/Erlbon/Ianitor/issues](https://github.com/Erlbon/Ianitor/issues).

**Security problems**

Please do not post them in public. Write to [erlbon@proton.me](mailto:erlbon@proton.me).
Or use "Report a vulnerability" on the Security tab of the app's GitHub repository; only the maker sees it.

**Who answers**

Erlbon software is made by one person in spare time. Expect an answer in days, not hours.
<!-- erlbon-contact:end -->

---

<a href="https://erlbon.github.io"><picture><source media="(prefers-color-scheme: dark)" srcset="art/erlbon/erlbon-solid-white.svg"><img src="art/erlbon/erlbon-solid-black.svg" alt="erlbon" width="32" height="32"></picture></a>
[Made by erlbon](https://erlbon.github.io)
