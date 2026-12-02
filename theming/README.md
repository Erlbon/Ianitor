# Ianitor theming - skin files + rebuild plan

29 Nov 2026. Produced by the theming side-session, split off from the main PE build. The
PARENT session owns `Build-TestPe.ps1` and `test\*.ps1`; **this folder does not touch
those** - it produces drop-in theme files and says where each belongs. The parent wires
them in (or they can be tested first via the stick-override, see below).

Goal (Erlend's vision, findings.md 29 Nov): one common graphical theme across the whole PE -
**dark slate `#171C27` + amber `#E8A33D`, Calibri, the doorway motif**. Two strategies per
app: **SKIN** the ones that support it; **rebuild / build-our-own** (crediting upstream) the
ones that don't. Palette source of truth: `palette\ianitor-palette.json` (derived from the
wallpaper `make_background.py`).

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
| white-warm | `#FFF6E2` | headings / brightest text |
| text | `#E6E9EF` | default foreground |
| text-dim | `#8A93A3` | comments, muted, line numbers |
| good / info / bad | `#7FB98A` / `#6AB0C4` / `#D9776B` | status |

Font: **Calibri** for chrome/UI and all own-tool windows; a **monospace** (Consolas if
present, else the app default) for code/editor areas - never force Calibri on code.

## SKIN files (ready to drop in)

| File | App | Goes to | Notes |
|---|---|---|---|
| `notepad++\Ianitor.xml` | Notepad++ 8.9.9.1 | `<npp>\themes\Ianitor.xml` | + set `config.xml` `stylerTheme` path to make it default (below). Valid XML, confirmed. |
| `sumatrapdf\SumatraPDF-settings.txt` | SumatraPDF 3.5.2 | beside `SumatraPDF.exe` | `Theme = Dark` chrome; document-invert is a one-line toggle (**Q39**). |
| `qt\ianitor-qt.qss` | qphotorec (PhotoRec Qt GUI) | `<testdisk>\ianitor-qt.qss` | launch `qphotorec_win.exe -stylesheet <path>` (**Q41** - confirm the exe honours the arg in the VM). TestDisk's own TUI is console, not Qt - not themed. |
| `crystaldiskinfo\NOTES.md` | CrystalDiskInfo 9.9.5 | - | Std Edition can't take arbitrary chrome colours; capture a real `DiskInfo.ini` (Calibri + dark built-in theme) from the staged binary (**Q40**). Real coherence = the own health panel. |
| `palette\IanitorTheme.ps1` | own-tools (WinForms) | `X:\Windows\Web\Ianitor\IanitorTheme.ps1` | dot-source for ianitor-menu.ps1 + every own-tool. Parse-checked. |
| `palette\ianitor-palette.json` | everything | reference | single source of truth for the palette. |

### Notepad++ default-theme wiring (for the parent)

Ship `themes\Ianitor.xml`, then in `<npp>\config.xml` set the styler theme so it opens themed
without the user picking it in Style Configurator:

```xml
<GUIConfig name="stylerTheme" path="X:\Program Files\Notepad++\themes\Ianitor.xml" />
```

(If the portable build has no `config.xml` yet, ship a minimal one that carries only this
line; Notepad++ fills the rest. Alternatively, Build-TestPe copies `Ianitor.xml` and sets the
path - parent's call on exact placement. **This folder does not edit Build-TestPe.ps1.**)

## REBUILD / build-our-own side

See **`rebuild-plan.md`** - the own-tools that carry the theme natively (key-finder, minidump
reader, the components+temps+health panel, the Storage-API disk GUI) and where CrystalDiskInfo
could be rebuilt from MIT source vs. just reusing its engine. All decided (31A/32B/33C/28A),
none built yet.

## Midnight Commander skin - MOOT for now

The planned `ianitor` S-Lang skin is **deferred**: mc was DROPPED on 29 Nov (a WinPE
side-by-side / Common-Controls 6.0 crash, not a theming issue). If a console file commander
returns later (far2l is the first candidate), revisit a skin then.

## Testing a skin without a full rebuild (stick-override)

Per findings.md "Stick-override dev loop": the PE overlays scripts/config from
`<stick>\ianitorpe\override\` at boot. A theme file that lands via a copied script or a config
the override already handles (`AppConfig.xml` / `settings.json`, Roda's) can be tried with a
reboot, not a rebuild. For the tool skins here (which live beside each tool's exe under
`Program Files\`), the override currently copies `*.ps1`/`*.cmd` into System32 only - so the
cleanest test is still the parent's build copying these files to each tool folder, OR a small
override script that copies them into place at boot. Parent's call.

## Decisions (Q39-Q41) - ANSWERED by Erlend, 29 Nov: 39A 40A 41A

Page: `index.html` in this folder (continued from the project's Q38).

- **Q39A** - SumatraPDF: dark chrome, **faithful documents** (InvertColors OFF). Shipped file
  already reflects this.
- **Q40A** - CrystalDiskInfo: **best-effort near-fit now** - capture a real `DiskInfo.ini`
  (Calibri + darkest built-in theme) from the staged binary in the SMART-check VM pass.
- **Q41A** - qphotorec: **launch with `-stylesheet`** first; fall back to a Fusion-override
  launcher only if the VM shows the arg is ignored.

All three matched the recommendations and the shipped files already carry them.
