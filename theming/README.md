# Ianitor theming: colours and skin files

One common look across the whole PE: **dark slate `#171C27` and amber `#E8A33D`, Calibri, the doorway motif**.
Ianitor's own tool windows carry the look themselves. The other people's tools that can take a skin get a skin
file that the builder copies in.

The palette is kept in `palette\ianitor-palette.json`. `palette\IanitorTheme.ps1` is the same palette as .NET colours
for the tool windows.

## Palette tokens

| token | hex | role |
|---|---|---|
| slate | `#171C27` | window background |
| slate-dark | `#121722` | panels, gutters, title bars, inactive |
| slate-rise | `#1E2535` | cards, inputs, current line |
| slate-sel | `#2A3344` | selection, hover |
| line | `#313B4F` | borders, separators |
| amber | `#E8A33D` | caret, keywords, headings, active tab, focus |
| amber-dim | `#B8812F` | pressed |
| gold | `#F6C76A` | strings, secondary accent, links |
| white-warm | `#FFF6E2` | headings, brightest text |
| text | `#E6E9EF` | default foreground |
| text-dim | `#8A93A3` | comments, muted, line numbers |
| good / info / bad | `#7FB98A` / `#6AB0C4` / `#D9776B` | status |

### Ianitor Light

A tool window follows the theme picked in Roda Settings. With "Ianitor Light" it uses the `colors_light` set of
`palette\ianitor-palette.json` (same token names and roles, read once when the window opens): window `#FFFFFF`,
panels `#EEF0F5`, cards `#F5F6FA`, borders `#D9DDE7`, text `#1D2330`, muted text `#636B7D`, and a darker gold
accent `#8A6410` (the amber `#E8A33D` is too pale on white). Anything else gives the dark palette above.
`IANITOR_THEME=light|dark` overrides the pick.

Font: **Calibri** for the window chrome and all tool windows. Code and editor areas use a monospace font (Consolas
if present, else the app default); never force Calibri on code.

## Skin files

| File | App | Where the build puts it | Notes |
|---|---|---|---|
| `qt\ianitor-qt.qss` | (not used since 1430B, 4 Dec 2026: our own TestDisk build has no QPhotoRec; PhotoRec is console PhotoRec under our window, PhotoRec-I, whose "Open the full PhotoRec" uses the console look below) | - | kept for a later Qt build. TestDisk itself is a console program: its guided jobs run in our own window (`owntools\ianitor-testdisk.ps1`, 1398A), and "Open the full TestDisk" there sets the console's colours, Consolas font and window size under `HKCU\Console\TestDisk-I` before it starts (1395B). TestDisk draws its selected line in reverse video, so that line shows light text with slate letters, not amber. |
| `crystaldiskinfo\DiskInfo.ini`, `crystaldiskinfo\theme-ianitor.ini` | CrystalDiskInfo | beside `DiskInfo64.exe` | Calibri and a dark theme; the builder makes an "Ianitor" theme from the Dark one with readable button text. `NOTES.md` has the details. |
| `palette\IanitorTheme.ps1` | Ianitor's own tools | `X:\Windows\Web\Ianitor\IanitorTheme.ps1` | the palette for the tool windows |
| `palette\ianitor-palette.json` | everything | reference | the single source of the palette |

## Own tools

The tools Ianitor makes itself (Minidump reader, Disk Generalmajor, Hardware and the rest) use the palette directly. The list is
in `..\owntools\README.md`. `rebuild-plan.md` has the background on which tools Ianitor builds itself and why.

## Where the build uses these files

`Build-Ianitor.ps1`, in the steps "Setting the Ianitor colours and the app skins" and "Adding the desktop, the own
tools and the menus". It copies the skin files only for tools that are in the build, and a missing skin file is
named in the build's amber note.
