# Ianitor's own tools

These are the tool windows Ianitor makes itself. The builder copies them into the PE (`X:\Windows\Web\Ianitor`), and
the IanitorPE menu starts them. Each one uses the shared look and helpers below.

Start any of them in the PE with:

```
powershell -NoProfile -ExecutionPolicy Bypass -File X:\Windows\Web\Ianitor\<file>
```

## Shared files

| File | What it does |
|---|---|
| `IanitorTheme.ps1` | the Ianitor colours and fonts |
| `IanitorCommon.ps1` | the shared window parts: form, header, label, button, card, clipboard, credit line |

## The tools

| Menu name | What it is for | Start file |
|---|---|---|
| Disk Generalmajor | list the disks and partitions, see their health (SMART), and do simple disk jobs | `ianitor-disks-hardware.ps1` (helpers: `IanitorDisks.ps1`, `IanitorHealth.ps1`, `IanitorProbe.ps1`, `IanitorStorage.ps1`, `IanitorPartBackup.ps1`) |
| Disk space | what fills a disk: a treemap of every folder and file, names and sizes on the blocks, click to go in, the biggest folders and the file types beside it; reads only, nothing there deletes (2480 mockup B/D, 2483A). A chain of single folders is one block (2516A); Colour switches the blocks between folders and kinds of file (2517B); Find, Back, a click on a kind of file for its biggest files, and Save list as text or CSV (2518A-2521A). gdu reads the disk; "Open in WinDirStat" for its own view. Also Disk Generalmajor's "Disk content" button (2484B). `-Drive C:,D:` picks drives, `-Probe` prints instead of opening | `ianitor-diskspace.ps1` (engine: `IanitorDiskSpace.ps1`; tests: `..\tests\diskspace\test-diskspace.ps1`) |
| Hardware | the parts of this PC and live sensors | `ianitor-hardware.ps1` (helpers: `IanitorHardware.ps1`, `IanitorLhm.ps1`, `IanitorUefiVars.ps1`) |
| Minidump reader | read the crash dumps of a Windows that blue-screened, with a plain explanation of the stop code | `ianitor-minidump.ps1` |
| Logs | every log of Ianitor and of this PC's Windows in one place | `ianitor-logs.ps1` |
| Look at this PC | a quick read-only look (a disk that reports trouble or is offline, a locked BitLocker drive, crash reports, a drive not shut down cleanly) that points at the tools that fit; from the menu's "Look at this PC" link | `ianitor-lookpc.ps1` |
| Licence transfer | save a text record of the PC (identity, Windows and Office keys, BitLocker keys, Wi-Fi profiles, installed programs) before a reinstall of this PC | `ianitor-keyfinder.ps1` |
| App Transfer | list this PC's programs (the running Windows, or a dead install's registry in IanitorPE, each user's own list too), match each to a package offline (pinget id first, else W11PPI's catalogue id), let the technician change the ticks and pick installers for the rest, and write the hand-off W11PPI installs from: `\w11ppi\app-transfer\<PC>-<date>\` on the stick, format 1 (1185A, 1370-1387; `dev\app-transfer.md`). `-Out <drive>` writes it without the window | `ianitor-apptransfer.ps1` (engine: `IanitorAppTransfer.ps1`, table `ianitor-apps.json`; tests: `..\tests\apptransfer\test-apptransfer.ps1`) |
| Salvage (recover formatted disk) | get files back from an NTFS disk that was quick-formatted by mistake (RecuperaBit, then PhotoRec) | `ianitor-unformat.ps1` |
| PhotoRec-I (tile: "PhotoRec" with a small raised amber "i") | dig files back by their content from a partition or the whole disk (free space only or everywhere), by kind, into a new folder, sorted afterwards into Pictures, Documents, Video, Music, Archives, Other (1435C-1439A); our window drives our PhotoRec build (upstream git 02941e1 with our status patch and upstream PR 214's minimum picture size, for "Skip small pictures", 1462A-1467A), and its foot opens the full PhotoRec console | `ianitor-photorec.ps1` (engine, shared with Salvage (recover formatted disk): `IanitorPhotoRec.ps1`; tests: `..\tests\photorec\test-photorec.ps1`) |
| TestDisk-I (tile: "TestDisk" with a small raised amber "i") | find lost partitions and write them back, or mend a broken NTFS boot sector; our window drives our TestDisk build (upstream git 02941e1, 1460A, with five patches: the GPT phantom fix 1451, 1 MiB Quick Search on GPT 1456, and /cmd aids 1452, 1454, 1457) by scripted runs (`/log /cmd`), and its foot opens the full TestDisk console in Ianitor colours | `ianitor-testdisk.ps1` (helpers: `IanitorTestDisk.ps1`, `IanitorPartBackup.ps1`; tests: `..\tests\testdisk\test-testdisk.ps1`) |
| Effigi (copy to a new disk) | copy a failing disk onto a new one with ddrescue and make the copy ready to start | `ianitor-effigi.ps1` (helpers: `IanitorEffigi.ps1`, `IanitorEffigiWorker.ps1`) |
| Litmus (fake drive check) (no menu entry: Disk Generalmajor's "Fake drive check..." button on a USB stick or SD card) | find out whether a USB stick or SD card is really as big as it says | `ianitor-fakecheck.ps1 -Disk N` (helpers: `IanitorFakeCheck.ps1`, `IanitorFakeCheckWorker.ps1`) |
| Boot repair | rebuild the boot files of a Windows that will not start | `ianitor-bootfix.ps1` (helpers: `IanitorEfiBoot.ps1`, `IanitorUefiWrite.ps1`) |
| Windows repair | run DISM and SFC on an installed Windows | `ianitor-winrepair.ps1` |
| PEroxide dejunker | clean junk from an installed, offline Windows, after a preview and a typed confirm | `ianitor-peroxide.ps1` |
| Virus scan | scan an installed Windows with ClamAV | `ianitor-virusscan.ps1` (helper: `IanitorQuarantine.ps1`) |
| Startup doctor | list what starts automatically on an installed Windows, and turn entries off (reversible) | `ianitor-startupdoctor.ps1` (helpers: `IanitorStartupScan.ps1`, `IanitorHive.ps1`) |
| Account unlock | blank a password, unlock or enable a local account on an installed Windows | `ianitor-accountunlock.ps1` (engine: `..\samreset\`) |
| Viper (disk wiper) | wipe a disk safely, with a typed confirm | `..\footgun\ianitor-footgun.ps1` |
| Wi-Fi | connect the PE to a Wi-Fi network | `ianitor-wifi.ps1` (boot step and injector: `..\wifi\`) |
| What is this? | explains Windows PE in plain words | `ianitor-aboutpe.ps1` |
| Documentation | what Ianitor is and how to use it | `ianitor-docs.ps1` |
| Changelog | what has changed in Ianitor | `ianitor-changelog.ps1` |
| Contact | who made Ianitor and how to get in touch | `ianitor-contact.ps1` |

`ianitor-diskman.ps1`, `ianitor-health.ps1` and `ianitor-sensors.ps1` are older launchers that open the Disk Generalmajor and
Sensors views. The build gives each tool a tile or menu entry only when all of its files are there.

For how the build puts these files into the PE, read `Build-Ianitor.ps1`. The colour rules for the tools' own
windows are in `..\theming\`.
