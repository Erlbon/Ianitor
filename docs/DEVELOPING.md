# For developers

This page is for people who build Ianitor from the command line, change it or test it. To make a rescue stick, read the
[README](../README.md).

## The parts

- **IanitorPE**: the rescue stick, a Windows PE with a desktop, a menu sorted by problem, and the tools.
- **The builder**: the window and the engine in this repository. They make IanitorPE from the user's own ADK and Windows.
- **Our own tools**, each with its own name: see [`owntools\README.md`](../owntools/README.md).
- **RodaPE**: the desktop. It is the IanitorPE build of [Roda](https://github.com/Erlbon/Roda).

When we change an open-source tool from another maker, we send the repair back to that maker.

## Build from the command line

`Build-Ianitor.ps1` does the build, from the settings file that the window writes
(`<work folder>\ianitor-build-settings.json`).

> [!WARNING]
> Look at `Output.Stick` in the settings file before you run the engine. If it names a stick, the engine erases that
> stick, and you cannot get the files back. The engine accepts only a stick that was confirmed in the window in the last 12
> hours, and only if the same stick is still there.

Open PowerShell as administrator, and run these in this order:

1. Download Windows (only if you chose the download): `IanitorBuild.ps1 -Do FetchEsd`.
2. Download the tools: `IanitorBuild.ps1 -Do FetchTools`.
3. Build: `Build-Ianitor.ps1`.

```powershell
powershell -File IanitorBuild.ps1 -Do FetchEsd   -Settings <settings.json>
powershell -File IanitorBuild.ps1 -Do FetchTools -Settings <settings.json>
powershell -File Build-Ianitor.ps1 -Settings <settings.json>
```

`Build-Ianitor.ps1 -Settings <settings.json> -Plan` prints every step and checks every input. It needs no administrator
rights and makes no build. It writes only its log and its plan files in the work folder.

`Start-Builder.cmd -SettingsPath <settings.json>` opens the window with another settings file.

The **Developer** section of the window, and how Ianitor itself is tested: see [`dev\README.md`](../dev/README.md).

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
| `docs\` | the pages for users, this page, and `STYLE.md`: how we write Ianitor's text. `.vale.ini` and `.vale\` hold the checks for it |
| `dev\` | the developer's VM round scripts. Their local folders come from ONE file, `dev\ianitor-dev-settings.json`. `Run-IanitorVm.ps1 -BuilderStick` boots what a user gets (a VHDX written by MakeWinPEMedia /UFD; `-FromIso` boots the ISO) |

Nothing from Microsoft is in this repository. Programs of other makers are not in it either, except the source of RecuperaBit
and our patches. The engine takes the programs from the user's ADK, the
Windows image, the download links in `tools-manifest.json`, or local folders named in the settings (`ToolPaths`).

## Tests

- `tests\run-all.ps1 -Work <scratch folder>` runs the quick tests on Windows. The pre-push hook runs it.
- `tests\builder\check.ps1 -Work <scratch folder>` tests the builder and the engine. It also checks that every script in the
  repository parses and is ASCII.
- Switch the hooks on once for each clone: `git config core.hooksPath .githooks`.
- After a change to `tools-manifest.json`, run `dev\New-DownloadsPage.ps1`. It writes [DOWNLOADS.md](DOWNLOADS.md) again.

`CLAUDE.md` has the code rules. One of them: a test never puts a window on the screen.

## Text

[STYLE.md](STYLE.md) has the writing rules and the terms list. They apply to the documents and to the text in the windows.

## Versions and releases

A version is the date and a number, for example `2026-12-05#01`. Its tag is `v2026-12-05-01`. `dev\New-IanitorRelease.ps1`
makes a release. Every other build says "development build". This includes a build from the zip of `main`: git writes the
commit and its tags into `VERSION.source` when it makes a zip, and only the zip of a release has the
tag. A tools release has a tag such as `tools-2026-12-05`. It holds our own builds and copies of tools, and the builder downloads them from there.
