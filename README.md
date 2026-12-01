# Ianitor builder

Make your own IanitorPE rescue stick on your own Windows PC.

## Why there is no ready-made ISO

Ianitor is built on Windows PE from Microsoft's Windows ADK. The ADK's licence allows Windows PE to be used
for installing and recovering Windows, and it does not allow the ADK to be published or handed on for others
to copy. So every user builds Ianitor from their own copy of the ADK. The builder fetches the other tools from
their makers when you build, and checks each download against a pinned hash.

## What you need

- Windows 10 or 11, x64, and administrator rights.
- About 20 GB free for the work folder.
- An internet connection for the first build.
- The Windows ADK and its Windows PE add-on. The builder installs them for you with winget, or with
  [pinget](https://github.com/Devolutions/pinget) (Devolutions, MIT) on a PC without winget. You can also
  install them yourself from
  [Microsoft's ADK page](https://learn.microsoft.com/windows-hardware/get-started/adk-install).
  Ianitor is tested with version 10.1.26100.9457.
- A Windows image. Ianitor takes the Wi-Fi parts and a few files that Windows PE lacks from it. You can choose
  your own Windows 11 ISO, install.esd or install.wim. Or let the builder download Windows' own ESD from
  Microsoft (about 4.4 GB, through the Media Creation Tool's catalog, checked against Microsoft's own SHA-1).

## How to build

1. Double-click `Start-Builder.cmd`. Windows asks once for administrator rights.
2. Work down the page. Each line shows a mark when it is ready:
   - This PC
   - Windows source
   - Tools: closed freeware is off until you tick it, because its licence is yours to accept
   - Folders
   - What to make: the ISO is always made, and you can also write a USB stick
3. Press **Build Ianitor**. The run shows each step in plain words, with a percentage, the time taken and a
   bar.
   - **Stop** is offered only while stopping is safe, for example during downloads.
   - **Open the log** opens the builder's log in the work folder.
   - Writing a USB stick erases it. You type the stick's letter to confirm before anything is written.

The build itself is done by `Build-Ianitor.ps1`, from the settings file the window writes
(`<work folder>\ianitor-build-settings.json`). You can run it without the window:

```powershell
powershell -File IanitorBuild.ps1 -Do FetchEsd   -Settings <settings.json>
powershell -File IanitorBuild.ps1 -Do FetchTools -Settings <settings.json>
powershell -File Build-Ianitor.ps1 -Settings <settings.json>
```

## Developer builds (how Ianitor itself is tested)

Ianitor's own test builds go through this same builder and engine, never a separate script, so every test
round also tests what users get. The **Developer** section of the window holds:
- the build switches: no Wi-Fi, the stock Aero look, and RodaPE as the PE shell (an experiment);
- local builds to use instead of downloads, for any tool (for example your own RodaPE publish folder);
- **Load settings...** and **Save settings as...**, so a test setup is one file. The engine reads that file
  without the window:

```powershell
powershell -File Build-Ianitor.ps1 -Settings <your test settings.json>
```

## Files

| File or folder | What it is |
|---|---|
| `ianitor-builder.ps1` | the window |
| `Build-Ianitor.ps1` | the engine: makes the PE from one settings file |
| `IanitorBuild.ps1` | the shared library: settings, checks, the Windows catalog, hash-checked downloads, the engine's progress lines |
| `IanitorPe.ps1` | image helpers for the engine: import tables, the DLLs Windows PE lacks, COM proxy keys, driver catalogs, offline service keys (no Python needed) |
| `tools-manifest.json` | other people's tools: maker's URL, pinned hash, licence, on or off by default, where they go |
| `Start-Builder.cmd` | starts the window with administrator rights |
| `pe\` | `pe\panel\` = the IanitorPE panel and boot scripts; `pe\w11ppi-start.cmd` = the start script |
| `owntools\` | Ianitor's own tool windows and their shared modules (`IanitorTheme.ps1`, `IanitorCommon.ps1`, `IanitorQuarantine.ps1`, ...) |
| `peroxide\` | "PEroxide dejunker": our patch set for BleachBit. **This folder is GPL-3.0-or-later** (`peroxide\COPYING`) |
| `clamav\` | our `freshclam.conf` for Virus scan (ClamAV itself is fetched, never kept here) |
| `lhm\licenses\` | licence texts for LibreHardwareMonitorLib and PawnIO (shipped beside their DLLs) |
| `theming\`, `art\` | app skins, the palette, background pictures and the icon |
| `footgun\`, `samreset\` | the disk wipe and the Account unlock engine |
| `wifi\` | the Wi-Fi injector and boot step. Its build inputs are made from your own Windows image and are not in git |
| `tests\` | `tests\builder\check.ps1` (engine tests) and each tool's host tests |
| `dev\` | the developer's VM round scripts. Their local folders come from ONE file, `dev\ianitor-dev-settings.json` |

Nothing from Microsoft and no other maker's program is in this repository: the engine takes them from your ADK, your
Windows image, the tools' own download links (`tools-manifest.json`) or local folders named in the settings
(`ToolPaths`).

## Credits

- Windows PE, DISM and the ADK: Microsoft, from your own installation.
- pinget: Devolutions, MIT.
- PEroxide is built on BleachBit (GPL-3.0-or-later); Virus scan runs ClamAV (GPL-2.0); the sensors use
  LibreHardwareMonitorLib (MPL-2.0) and PawnIO (GPL-2.0).
- Each tool's maker and licence is listed in `tools-manifest.json` and shown in the window.

Ianitor's own code is under the MIT licence (`LICENSE`), except the `peroxide\` folder, which is GPL-3.0-or-later.
