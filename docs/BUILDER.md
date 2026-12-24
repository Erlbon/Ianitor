# The builder window

This page explains each section of the Ianitor builder. To build a stick step by step, read the
[README](../README.md#build-the-stick).

Work from the top of the window to the bottom. Each line shows a mark when it is ready.

## Folders

- **Work folder**: the place for the downloads, the build, its temporary files and the logs. It needs about 20 GB.
- **Output folder**: the place for the finished files. These are `IanitorPE.iso`, `boot.wim` and the folder `stick`.

The builder suggests a folder `IanitorBuild`. It chooses the drive in the PC that has the most free space and does not hold
Windows. If the PC has no other drive, it suggests the Windows drive.

The builder downloads and writes nothing before you press **Use this folder** or choose another folder. It remembers your
choice in the file `builder-work-folder.txt`, beside the builder. Do not choose a folder on the USB
stick, because the build erases the stick.

> [!WARNING]
> Do not keep your own files in the folder `stick` in the output folder. Each build deletes that folder and makes it
> again. Each build also replaces `IanitorPE.iso` and `boot.wim`. You cannot get the old files back.

If a folder `stick` is there that the builder did not make, the build stops and changes nothing in it.

## This PC

- Administrator rights: the builder needs them for the Windows PE tools and to write the stick. `Start-Builder.cmd` asks
  for them.
- **Windows ADK** and **Windows PE add-on**: Microsoft's tools to make Windows PE. **Install the ADK and PE add-on** is
  there only if one of them is missing.

The builder installs the ADK with [pinget](https://github.com/Devolutions/pinget) (Devolutions, MIT licence). It downloads
pinget and checks its digital signature. It never uses winget. The window shows the size and place of each download.

The ADK goes onto the drive of the work folder, if the PC does not have it yet. Microsoft's installers also keep about 1.9 GB
on the Windows drive.

You can also install the ADK yourself, from
[Microsoft's ADK page](https://learn.microsoft.com/windows-hardware/get-started/adk-install). Ianitor is tested with version
10.1.26100.9457.

## Windows source

Windows PE does not have all the files that Ianitor needs. The build copies the Wi-Fi parts, the Wi-Fi drivers from Microsoft
and some other files from a Windows 11 installation. You have three choices:

| Choice | What it does |
|---|---|
| **Use this PC's Windows** | Copies the files from your own Windows. There is no Windows download. The PC must have Windows 11 24H2 or 25H2 (x64). |
| **Download Windows from Microsoft** | Downloads about 4.4 GB, and checks the file against the SHA-1 in Microsoft's list. **Get Microsoft's list** shows the languages and the exact size. |
| **Use my own Windows 11 ISO, install.esd or install.wim** | Uses the file that you choose. |

The build checks each program file from Windows against Windows PE. If a file cannot load there, the build leaves it out and
names it at the end.

## Tools

Tick the tools that you want. The line of each tool shows its licence and the size of its download.

- The builder checks each file against its known fingerprint (SHA-256). See
  [What the build downloads](DOWNLOADS.md).
- Closed freeware is off until you tick it, because you must accept its licence yourself.
- A tool with "no download yet" is not in the build.
- PowerShell 7 is off until you tick it.

## What to make

- **ISO file**: the builder always makes it.
- **Also make a USB stick**: tick this, and choose the stick in the list. The list shows only USB disks.
- **Include the GPL source (for a stick you give away)**: tick this if other people get the stick. Without the source, the
  stick is for your own use only.
- **Keyboard on the stick** and **Time zone**: at first, these are the same as on your PC.
- **Secure Boot signing**: 2011 or 2023. Not sure? Keep 2011. See [Secure Boot](../README.md#secure-boot).
- **Extra drivers (optional)**: a folder with storage or network drivers (`.inf`, `.sys` and `.cat` files, x64). The build
  adds them to Windows PE. Use this if IanitorPE does not see a disk or a network.

> [!WARNING]
> Copy the files on the USB stick to another disk before you build. Writing the stick erases everything on it, on all its
> partitions. You cannot get the files back.

Before the build starts, the builder shows the name and size of the stick. You must type its drive letter. Just before it
writes, the builder checks that the same stick is still there. If not, it stops and does not change the stick.

### Virus signatures

Virus scan needs signatures to find viruses. If you put them on the stick, Virus scan works on a PC without a network:

1. Tick **Virus scan**.
2. Press **Get virus signatures now**. The first time, the builder also downloads ClamAV, the program that gets the
   signatures. The signatures are about 250 MB.
3. Build the stick. The build puts the signatures on the stick.

After the first build, there is a shorter way: run `Update-IanitorStick.ps1` from the stick. See
[Update the stick](../README.md#update-the-stick).

## Developer

This section is for people who build and test Ianitor itself. Do not change anything here for a normal stick. See
[For developers](DEVELOPING.md).

## Build

Two lines above **Build Ianitor** say what the build will contain and how much it will download. If the button is grey, the
line beside it says what is still needed.

During the build, the window shows each step, a percentage, the time and a bar.

- **Stop** works only while it is safe to stop, for example during a download.
- **Open the log** opens the log of the builder.
- **Show the build's own output** shows the technical text.
- **Open the output folder** opens the folder with the ISO file.

The line at the end is green, amber or red:

- Green: everything is in the build.
- Amber: the build is finished, with notes. A note says for example that a part is missing.
- Red: the build stopped. See [If the build stops](../README.md#if-the-build-stops).

The logs are in the folder `logs` in the work folder. `ianitor-builder-<time>.txt` is the log of the window, and
`ianitor-build-<time>.log` is the log of the build.
