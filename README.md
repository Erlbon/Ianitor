# Ianitor

Windows will not start? A disk is failing? Files are gone? **IanitorPE** is a USB rescue stick. You start the PC from the
stick, and it helps you repair Windows or save your files. You build the stick yourself, with the Ianitor builder.

Website: [erlbon.github.io/ianitor](https://erlbon.github.io/ianitor/), with pictures, questions and answers.

> [!NOTE]
> Ianitor is a pre-release. Use it only on a PC where a fault does no serious harm.

## Download

**[Download the builder (zip)](https://github.com/Erlbon/Ianitor/archive/refs/heads/main.zip)**. This is the newest code
from the branch `main`.

- Do not build with version 2026-12-05#01 from the releases page. Its tools list has no download address for RodaPE, the
  desktop of the stick, so its build stops.
- There is no ISO to download. IanitorPE is built on Windows PE from the Microsoft ADK. The ADK licence does not let
  anyone publish Windows PE. So you build IanitorPE from your own copy of the ADK.

## What it can do

IanitorPE has a desktop and a menu. The menu has three tabs, sorted by problem:

- **Disks**, to check or change a disk: Disk Generalmajor (shows all disks), Disk space (what fills a disk),
  CrystalDiskInfo (disk health), TestDisk-I (finds lost partitions) and Viper (disk wiper). Disk Generalmajor also opens
  Litmus, which finds fake USB sticks.
- **Disks**, to get your files back: Unlock BitLocker, Dossier (file manager), Find files, Effigi (copies a failing disk),
  Salvage (recover formatted disk) and PhotoRec-I (finds lost photos and documents).
- **Windows**, to make it start and clean it: Boot repair, Windows repair, Startup doctor, Vigil (looks for spying
  programs), Virus scan, PEroxide dejunker, Account unlock, Registry Editor, Minidump reader and Logs.
- **Windows**, to install it again: Licence transfer, App Transfer and Install Windows.
- **Hardware**: Hardware (parts and sensors) and Memory test.

Every tool is open source, or at least free. The [website](https://erlbon.github.io/ianitor/) says what each tool does and
what it can destroy.

App Transfer makes a list for [W11PPI](https://github.com/Erlbon/w11ppi), our Windows installer (pre-release).

## What you need

- A PC that works, with Windows 10 or 11 (x64).
- Administrator rights on that PC.
- About 20 GB of free space, on an NTFS drive inside the PC.
- An internet connection for the first build.
- A USB stick with nothing on it that you want to keep.

The builder installs the Windows ADK and its Windows PE add-on for you. It also needs files from Windows 11. It takes them
from your PC if that has Windows 11 24H2 or 25H2. If not, it downloads Windows from Microsoft (about 4.4 GB), or you
choose your own ISO file.

## Build the stick

> [!WARNING]
> Copy the files on the USB stick to another disk before you start. Writing the stick erases everything on it, on all its
> partitions. You cannot get the files back.

1. Unzip the file that you downloaded.
2. Double-click `Start-Builder.cmd`.
3. If Windows warns you that the file came from the internet, choose to run it.
4. When Windows asks for administrator rights, answer **Yes**.
5. Under **Folders**, press **Use this folder**, or choose another work folder. Before that, the builder downloads nothing.
6. Under **This PC**, press **Install the ADK and PE add-on** if the button is there.
7. Work from the top of the window to the bottom. Each line shows a mark when it is ready.
8. Put the USB stick in the PC. Under **What to make**, tick **Also make a USB stick**.
9. Choose the correct stick in the list. If it is not in the list, press **Look again**.
10. Press **Build Ianitor**.
11. Read the question about the USB stick. Compare the name and the size with your stick.
12. Type the drive letter of the stick, and press **Erase and build**.

The builder erases the stick in the last step of the build. To keep the stick as it is, press **Cancel** in step 12.
If you do not tick the USB stick, the builder makes only an ISO file.

When the build is finished, the line at the end is green or amber. Amber means that there are notes: read them. One note is
normal: it says that the source of the GPL tools is not on the stick. To give the stick to other people, first tick
**Include the GPL source (for a stick you give away)** and build again.

[The builder window](docs/BUILDER.md) explains each section, with the keyboard, extra drivers and virus signatures.

## Start a PC from the stick

1. Switch the PC off.
2. Put the stick in the PC.
3. Switch the PC on, and immediately press the key for the boot menu. This is often F12, Esc, F2 or Del.
4. Choose the USB stick.

> [!WARNING]
> Copy your important files to another disk before you change a disk or repair Windows. Many tools are in beta. Make sure
> that you chose the correct disk. Viper, Effigi, Install Windows, a format and the repair in Litmus destroy data that
> nobody can get back. [See what each tool can erase](https://erlbon.github.io/ianitor/#erase).

## Secure Boot

IanitorPE starts with Secure Boot on. Microsoft has two certificates for this, from 2011 and from 2023. The builder uses
2011 if you do not change it.

If a PC does not start the stick:

1. In the builder, under **What to make**, set **Secure Boot signing** to **2023 (updated PCs)**.
2. Build the stick again. This erases the stick.

## Update the stick

**New virus signatures.** This does not erase the stick:

1. Put the stick in a Windows PC with internet.
2. Open the stick.
3. Right-click `Update-IanitorStick.ps1`, and choose **Run with PowerShell**.
4. Wait until the window says **Done**.

**New tools.** You must build the stick again.

> [!WARNING]
> Copy the folder `ianitorpe` from the stick to another disk before you build again. The build erases the stick. That
> folder holds what the tools saved: logs, reports, Windows keys, partition backups and your own drivers.

1. Download the newest builder, and unzip it in a new folder.
2. Build the stick with the same work folder. The builder uses the files that it downloaded before.

[What is on the stick](docs/STICK.md) says what each folder is for.

## If the build stops

The red line in the window says what went wrong. Then:

1. Do what the red line says.
2. Press **Build Ianitor** again. The builder keeps the finished downloads.
3. If it stops again, press **Open the log** and read the last lines.

| Problem | What to do |
|---|---|
| **Build Ianitor** is grey | Read the line beside it. It says what is still needed. |
| A download fails | Check the internet connection. Try again later, or on another network. |
| A download arrives damaged | Try again. The builder never uses a file that does not match its known fingerprint. |
| The builder refuses the work folder | Choose a folder on an NTFS drive inside the PC. A USB drive or a network folder does not work. |
| The message says that a file is still loaded, or that the PE file could not be removed | Restart the PC. Then build again. |
| The builder cannot write the stick | Do not use that stick to start a PC. Try again, or use another stick. |
| **Stop** is grey | Wait. The builder cannot stop safely in this step. |

If you do not find the answer, [write to us](#contact). Send the log. It is in the folder `logs` in your work folder.
Say that you use the newest code from `main`, and on which day you downloaded it.

## In development: Ianitor on LiberNT

We also work on a version of Ianitor without Windows PE: a live CD with [LiberNT](https://github.com/LiberNT/LiberNT), a
free operating system that is compatible with Windows. The goal is a disc that everyone can download, copy and share.

**It is an alpha, and there is no download yet.** To repair a PC today, build the stick with Windows PE.

- The CD starts the desktop and the menu of Ianitor.
- Some tools do less there. For example, Boot repair cannot make new boot files, Windows repair cannot run DISM and
  SFC, and Disk Generalmajor cannot resize or delete partitions.
- The scripts are in this repository, in the folder `dev`. Our changes to LiberNT are in
  [our fork](https://github.com/Erlbon/LiberNT).

LiberNT is a separate project. Its makers do not make or support Ianitor. If Ianitor has a fault, [write to us](#contact),
not to them.

## More pages

- [The builder window](docs/BUILDER.md): each section and choice.
- [What is on the stick](docs/STICK.md): the folders, and your own drivers.
- [What the build downloads](docs/DOWNLOADS.md): each tool, its address, licence and fingerprint.
- [Where the source code is](docs/SOURCES.md): a link for each GPL, LGPL and MPL part.
- [Security](SECURITY.md): how to report a security problem.
- [For developers](docs/DEVELOPING.md): build from the command line, the files, tests and writing rules.

## Licence

Our own code has the MIT licence (`LICENSE`). These parts have the licence of the program that they change or come from:

- The folder `peroxide` is GPL-3.0-or-later.
- The folder `recuperabit/engine` is the source of RecuperaBit (GPL-3.0-or-later).
- Our patches in `testdisk/source` and `effigi/source` have the licence of the program that they change.

## Credits

- Windows PE, DISM and the ADK: Microsoft, from your own installation.
- The desktop, RodaPE, comes from [Roda](https://github.com/Erlbon/Roda). Roda is a fork of the
  [Cairo Desktop Environment](https://github.com/cairoshell/cairoshell) (Apache-2.0).
- TestDisk-I and PhotoRec-I: TestDisk and PhotoRec by Christophe Grenier (GPL-2.0), with our patches.
- Salvage: RecuperaBit by Andrea Lazzarotto (GPL-3.0-or-later).
- Effigi: GNU ddrescue (GPL-2.0-or-later), sgdisk from GPT fdisk by Rod Smith (GPL-2.0), ntfscat and ntfscluster from
  ntfs-3g (GPL-2.0).
- Disk images in Effigi: qemu-img (GPL-2.0) and the libewf tools (LGPL-3.0-or-later).
- Disk space: gdu (MIT) and WinDirStat (GPL-3.0-or-later).
- Disk health: CrystalDiskInfo (MIT).
- BitLocker rescue: libbde (LGPL-3.0-or-later).
- Archives: 7-Zip (LGPL-2.1, with the unRAR restriction).
- PEroxide dejunker: BleachBit (GPL-3.0-or-later). Its community rules are
  [Winapp2](https://github.com/MoscaDotTo/Winapp2) (CC BY-SA 4.0). The filter that chooses the rules comes from
  [Kestrel](https://github.com/mustafamelihcetin/kestrel-app) (MIT).
- Virus scan: ClamAV (GPL-2.0).
- Hardware sensors: LibreHardwareMonitorLib (MPL-2.0) and PawnIO (GPL-2.0).
- The ADK installer: [pinget](https://github.com/Devolutions/pinget) by Devolutions (MIT).

The builder window and `tools-manifest.json` list the maker and licence of every tool. When we repair a tool, we send the
repair to its makers.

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
