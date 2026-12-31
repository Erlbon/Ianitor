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
| Disk space | what fills a disk: a map of every folder and file. It only reads (see "Disk space" below) | `ianitor-diskspace.ps1` (engine: `IanitorDiskSpace.ps1`; tests: `..\tests\diskspace\test-diskspace.ps1`) |
| Hardware | the parts of this PC and live sensors | `ianitor-hardware.ps1` (helpers: `IanitorHardware.ps1`, `IanitorLhm.ps1`, `IanitorUefiVars.ps1`) |
| BIOS settings (LiberNT stick only) | read and change the settings of this PC's BIOS, without a visit to its setup screen. It suggests changes for speed or for stability, saves the old values first, and offers a test after the restart | `ianitor-bios.ps1` (helper: `IanitorBios.ps1`; engine: `uefisettings.exe`, see `..\uefisettings\`) |
| Minidump reader | read the crash dumps of a Windows installation that showed a blue screen, with a plain explanation of the stop code | `ianitor-minidump.ps1` |
| Logs | every log of Ianitor and of this PC's Windows in one place | `ianitor-logs.ps1` |
| Look at this PC | a quick read-only look (a disk that reports trouble or is offline, a locked BitLocker drive, crash reports, a drive not shut down cleanly) that points at the tools that fit; from the menu's "Look at this PC" link | `ianitor-lookpc.ps1` |
| Install Windows | start one of the Windows installers on the stick | `ianitor-install.ps1` |
| Licence transfer | save a text record of the PC (identity, Windows and Office keys, BitLocker keys, Wi-Fi profiles, installed programs) before a reinstall of this PC | `ianitor-keyfinder.ps1` |
| App Transfer | list the programs of this PC, match each one to a package, and write the hand-off that W11PPI installs from (see "App Transfer" below) | `ianitor-apptransfer.ps1` (engine: `IanitorAppTransfer.ps1`, table `ianitor-apps.json`; tests: `..\tests\apptransfer\test-apptransfer.ps1`) |
| Salvage (recover formatted disk) | get files back from an NTFS disk that was quick-formatted by mistake (RecuperaBit, then PhotoRec) | `ianitor-unformat.ps1` |
| PhotoRec-I (tile: "PhotoRec" with a small raised amber "i") | get files back by their content, from a partition or the whole disk (see "PhotoRec-I" below) | `ianitor-photorec.ps1` (engine, shared with Salvage (recover formatted disk): `IanitorPhotoRec.ps1`; tests: `..\tests\photorec\test-photorec.ps1`) |
| TestDisk-I (tile: "TestDisk" with a small raised amber "i") | find lost partitions and write them back, or repair a broken NTFS boot sector (see "TestDisk-I" below) | `ianitor-testdisk.ps1` (helpers: `IanitorTestDisk.ps1`, `IanitorPartBackup.ps1`; tests: `..\tests\testdisk\test-testdisk.ps1`) |
| Effigi (copy to a new disk) | copy a failing disk onto a new one with ddrescue and make the copy ready to start | `ianitor-effigi.ps1` (helpers: `IanitorEffigi.ps1`, `IanitorEffigiWorker.ps1`) |
| Litmus (fake drive check) (no menu entry: Disk Generalmajor's "Fake drive check..." button on a USB stick or SD card) | find out whether a USB stick or SD card is really as big as it says | `ianitor-fakecheck.ps1 -Disk N` (helpers: `IanitorFakeCheck.ps1`, `IanitorFakeCheckWorker.ps1`) |
| Unlock BitLocker | unlock an encrypted drive with its recovery key or password | `ianitor-bitlocker.ps1` |
| Boot repair | make new boot files for a Windows installation that will not start | `ianitor-bootfix.ps1` (helpers: `IanitorEfiBoot.ps1`, `IanitorUefiWrite.ps1`) |
| Windows repair | run DISM and SFC on an installed Windows | `ianitor-winrepair.ps1` |
| PEroxide dejunker | clean junk from an installed, offline Windows, after a preview and a typed confirm | `ianitor-peroxide.ps1` |
| Virus scan | scan an installed Windows with ClamAV | `ianitor-virusscan.ps1` (helper: `IanitorQuarantine.ps1`) |
| Vigil | check an installed Windows for spying programs and open doors; reads only | `ianitor-vigil.ps1` (helper: `IanitorVigil.ps1`; engine: `vigil.exe`) |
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

## Details

### Disk space

- `gdu` reads the disk. The window shows the names and sizes on the blocks; click a block to go in. The biggest folders and
  the kinds of file are beside it. Nothing there deletes (2480 mockup B/D, 2483A).
- A chain of single folders is one block (2516A). **Colour** switches the blocks between folders and kinds of file (2517B).
- There are also Find, Back, the biggest files of one kind, and Save list as text or CSV (2518A-2521A).
- "Open in WinDirStat" opens the other program. "Disk content" in Disk Generalmajor opens this window (2484B).
- `-Drive C:,D:` picks drives. `-Probe` prints instead of opening the window.

### App Transfer

- It reads the programs of the running Windows, or in IanitorPE the registry of a Windows installation that is not running.
  It reads each user's own list too.
- It matches each program to a package offline: the pinget id first, then the catalogue id of W11PPI.
- The technician can change the ticks, and pick installers for the rest.
- The hand-off goes to `\w11ppi\app-transfer\<PC>-<date>\` on the stick, in format 1 (1185A, 1370-1387). See
  `..\dev\app-transfer.md`. `-Out <drive>` writes it without the window.

### PhotoRec-I

- It searches the free space only, or everywhere, by kind of file. It saves into a new folder, and then sorts the files into
  Pictures, Documents, Video, Music, Archives and Other (1435C-1439A).
- Our window drives our PhotoRec build: upstream git 83b464b with our status patch, and the minimum picture size of upstream
  PR 214 for "Skip small pictures" (1462A-1467A).
- A button at the foot opens the full PhotoRec console.

### TestDisk-I

- Our window drives our TestDisk build with scripted runs (`/log /cmd`). The build is upstream git 83b464b with eight
  patches: the GPT phantom fix (1451), 1 MiB Quick Search on GPT (1456), aids for `/cmd` (1452, 1454, 1457, 1564A,
  1557B), and a copy that cannot leave the chosen folder.
- A button at the foot opens the full TestDisk console in the Ianitor colours. The partition table of every disk is saved
  first. If that fails, the window asks before it opens TestDisk.

## More

For how the build puts these files into the PE, read `Build-Ianitor.ps1`. The colour rules for the tools' own
windows are in `..\theming\`.
