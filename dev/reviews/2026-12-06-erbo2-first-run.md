# First run on erbo2 as a new standard user (2026-12-06)

Release v2026-12-05-01 (source zip), run on erbo2 as the new standard account `IanitorTest`, started with `runas` so
Erlend's own session stayed signed in. Erlend answered the admin prompt with his own account. erbo2 had never built
Ianitor: no ADK, no Windows PE add-on, no pinget. The run stopped at the ADK. Every later step was then checked by
reading the code and testing the links (the sanity check), so this list covers the whole path to a stick.

Timings come from the test's own run log (kept on the build machine) and the builder's own log
`<work>\logs\ianitor-builder-20261206-111759.txt` (the work folder was the default, `C:\IanitorBuild`).

## Rule for every job below (Erlend, 2026-12-06)

**If it does something, it shows it. Never do invisible things.** Every download, folder, install and file the
builder touches is shown on the page before or while it happens: what, from where, to where, how big.

## How far the real run got

| Time | Step | Took | Result |
|---|---|---|---|
| 11:16:20 | Source zip downloaded (2.3 MB) | 8 s | ok (see "Not tested" below) |
| 11:17:03 | Extract all, download mark kept | 12 s | ok: 274 files, `Start-Builder.cmd` carries the mark |
| 11:17:15 | Double-click `Start-Builder.cmd`, admin prompt | ~40 s to the window | the window opened |
| 11:17:59 | "Install the ADK": fetch pinget 0.14.1 | 4 s | ok: hash and Devolutions signature checked |
| 11:18:03 | pinget installs ADK 10.1.26100.9457 | 13 s | **FAILED**, exit 1 |

## The whole path, step by step

| # | Step | State on a clean PC |
|---|---|---|
| 1 | Choose the work and output folders | **Too late on the page.** Already used before the user sees them |
| 2 | Install the ADK and the PE add-on | **Blocked.** pinget fails on Microsoft's link (job 2) |
| 3 | Choose the Windows source | Works (Microsoft's catalog link answers), but **this PC's own Windows is never offered** (job 4) |
| 4 | Download the tools | **Blocked.** 15 of 20 tools have no download, and RodaPE is required (job 3; fixed on 2026-12-06) |
| 5 | Build the PE and the ISO | Not reachable: needs step 4 |
| 6 | Write the USB stick | Not reachable. The checks look sound: a typed letter, and a stick with no letter is never offered |

## Jobs for erbo2, in order

1. **Folders first.** (Done on 2026-12-06: Folders is the first section, nothing is written before the user picks or
   accepts the work folder, pinget downloads into `<work>\cache\adk`, the error file goes to the work folder's logs.)
   The work and output folders must be one of the very first things on the page, before
   "Install the ADK". Today the page shows Folders below the ADK and the tool list, and the first click already writes
   to `C:\IanitorBuild` (settings, pinget), which the user never chose. pinget then downloads the ADK installer into
   the elevated admin's own Temp folder (`<admin's Temp>\pinget-install\`), which the page never
   mentions. Fix: folders at the top (or asked on first start), with every download going into the chosen work folder
   and shown as it happens. Also `ianitor-builder-error.txt` goes to Temp
   (`ianitor-builder.ps1:40`); it belongs in the work folder's logs, or at least needs its path shown.
2. **The ADK install fails on a clean PC.** (Done on 2026-12-06: pinget 0.15.0 names a fwlink download
   `<id>.<version>.exe`, so the builder now pins 0.15.0, in a folder per version (`cache\pinget\<version>`), with its
   package index in `cache\pinget\state` (PINGET_APPROOT). Only what the build uses is installed: the ADK's
   Deployment Tools and Windows PE (`/features`), telemetry off, the installers' logs in `<work>\logs`. Tested on
   erbo2 through the builder's button: ADK 10.1.26100.9457 in 52 s and the PE add-on in 5 min, both exit 0, no
   restart. `check.ps1` downloads both installers through pinget once and checks their hashes and the command line.
   Found while testing: Microsoft's installers put their packages in `C:\ProgramData\Package Cache`, not the work
   folder: 39 MB for the Deployment Tools, 1.8 GB for Windows PE, and the kit takes 2.0 GB under Windows Kits\10.
   The page now names those sizes and places before the button is pressed, and while it runs the row shows how much
   has arrived there and which package installs now; before, it showed only "Waiting for burn installer to finish"
   for minutes. Every download on the page now names its size: each tool, the GPL source on the give-away switch,
   Windows, and a total by Build.)
   pinget resolves the ADK to `https://go.microsoft.com/fwlink/?linkid=2289980`,
   then stops with
   `failed to replace ...\pinget-install\ with ...\pinget-install\.part: The system cannot find the path specified (os error 3)`.
   Both paths end in `pinget-install\` with no file name, so pinget seems to take the installer's name from the URL,
   and a fwlink URL has none. The PE add-on (`Microsoft.WindowsADK.WinPEAddon`) is installed the same way and is likely
   to fail the same way. It never showed on the laptop, because the ADK was already installed there. Check with pinget
   alone, then fix it or report it upstream to Devolutions. The builder needs a way round it until then: download the
   two installers itself into the work folder (hash-checked, shown), or link to Microsoft's ADK page.
3. **Every tool that should be on the stick needs a download.** (Done on 2026-12-06: every default or required tool
   is pinned, and `check.ps1` now fails if one has no https download with a sha256 and a size. RodaPE comes from its
   first release, the pre-release `rodape-0.4.532` on Erlbon/Roda. The 13 laptop builds and upstream mirrors, plus a
   new `testdisk-source.zip` of its six pinned archives, are on the tools release `tools-2026-12-05`. Tested on
   erbo2: the builder's Tools step downloaded the new RodaPE zip and passed every hash, and both new zips unpack with
   their pins intact. The missing licence texts are in the repo now: `effigi\licenses` (Effigi's tools) and
   `effigi\licenses\qemu` (qemu-img and all 31 DLLs, with `INDEX.txt`). The engine now says "No download yet for: X"
   instead of blaming the internet. Left for the Roda thread: the RodaPE zip has 5 entries with backslashes in
   their names (`Themes\...`; Expand-Archive copes, but the zip format wants `/`), and 17 .pdb files (0.5 MB).)
   15 of the 20 entries in `tools-manifest.json` have
   `url: null`:
   - **Our own builds**, which need a GitHub release each and a pin (url, sha256, size): RodaPE desktop
     (**required**), TestDisk-I and PhotoRec-I (+ source), PEroxide engine (+ source), Effigi tools, Effigi qemu
     (+ sources).
   - **Upstream downloads**, which need a pin to the maker's own file: CrystalDiskInfo, ClamAV 1.4.7 (+ source),
     LibreHardwareMonitor (+ source).
   - **Off by default:** SumatraPDF and Macrorit, see job 5.

   Since RodaPE is required, **no stranger can build at all.** The Build button stays off and says "Still needed: a
   local build of RodaPE desktop (Developer, Local builds: Choose folder...)", which no stranger has. (Corrected: an
   earlier version of this list said Build stays on and fails only after the Windows download. `Get-IbMissing`
   already checks required tools.) There's one wrong message left in the engine: if a required tool is missing when
   "Download the tools" runs (only from the command line), it says "**Check the internet connection**", and the
   internet is not the problem. Fix: pin every tool that should be present.
4. **Offer this PC's own Windows as the source.** The builder never looks at the running Windows, and never looks for
   an ISO already on the disk. Its only options are downloading Windows from Microsoft (about 4.4 GB) or picking an
   ISO, install.esd or install.wim by hand. It only takes the Wi-Fi stack and a few DLLs that Windows PE lacks, and
   those are in `C:\Windows`. erbo2 runs build 26200.9974, on the same 24H2 base as ADK 10.1.26100. Check first: do the
   files from a running, serviced Windows work in this PE (versions, servicing level)? Is there an edition this must
   refuse? If they do, "Use this PC's Windows" saves the biggest download, and it's the same licence case as the user's
   own ISO.
5. **SumatraPDF: remove it, or keep it on purpose.** (SumatraPDF done on 2026-12-06 under 1402B: gone from the
   tools file, the menus, the PE menu's program list, the file types (PDFs open in Dossier), the skin folder and the
   dev example settings. Macrorit Partition Expert went the same day, Erlend "a": out of the tools file, the menus and
   the builder; Disk Generalmajor's blocked shrink now says how to do it in the installed Windows, and Check disk and
   Boot repair no longer send users to it.) It was never removed. On 4 December (1402B) it was only switched
   off by default (its source is about 70 MB, and Dossier opens PDFs), so it still shows as an unticked box with no
   download. If it's retired, remove it from `tools-manifest.json`, the menu (`Build-Ianitor.ps1:840`, "More: Files"),
   the PDF file type (commit df3a1a5 sends PDFs to Sumatra; move them to Dossier), the colour settings
   (`theming\sumatrapdf`) and `Build-Ianitor.ps1:530-537`. The same question goes for Macrorit (closed, off by
   default, no download).

## Not tested in this run

- **Downloading the zip in a browser.** Claude downloaded it as Erlend and added the download mark by hand, matching
  Edge's. The repo was made public during the test, so no sign-in was needed.
- **A real first Windows sign-in and Explorer double-click.** `runas` and a script stood in for both, going through
  the same Windows routes (the zip folder handler and ShellExecute).
- **Steps 3 to 6.** These were checked from the code and the links only, not run.
- **Dev tools on erbo2.** Python, Git, Node, .NET, GitHub CLI and Chocolatey are installed for every user. The builder
  does not call any of them.

## Left on erbo2 by the test

The `IanitorTest` account and its profile, the test's log and script folder, and `C:\IanitorBuild`
(settings and pinget). Keep them for the next run, or remove them when the test is finished.
