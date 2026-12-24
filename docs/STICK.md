# What is on the stick

This page explains the folders on an IanitorPE stick. The ISO file has the same folders.

Windows PE starts from the stick and then runs in the memory of the PC. Its drive X: is in memory, so files on X: are gone
when the PC restarts. Save your files on the stick or on another disk.

## The folder ianitorpe

| File or folder | What it is |
|---|---|
| `stick.id` | The tools use this file to find the stick. Do not delete it. |
| `whats-on-this-stick.txt` | A list of what this build has, and what it does not have. |
| `keyboard.txt` | The keyboard that IanitorPE starts with. |
| `drivers\storage` | Your own drivers for disks. |
| `drivers\net` | Your own drivers for network cards. |
| `drivers\wifi` | The Wi-Fi drivers from Windows. You can add your own. |
| `peroxide` | The program behind PEroxide dejunker. |
| `clamav` | The program behind Virus scan, and its signatures. |
| `recuperabit` | The program behind Salvage (recover formatted disk): RecuperaBit (GPL-3.0-or-later), with its source. |
| `logs`, `reports`, `keys`, `partbackups` and others | What the tools saved while you used the stick. |

If you ticked **Include the GPL source (for a stick you give away)**, the source of the GPL tools is there too.

> [!WARNING]
> Keep the stick in a safe place. The folder `keys` can hold Windows keys, BitLocker keys and Wi-Fi keys that Licence
> transfer saved. A person who has the stick can read them.

## Add your own drivers

Do this if IanitorPE does not see the disk or the network of a PC.

1. Get the driver for 64-bit Windows from the maker of the PC or the part.
2. Unzip it. You need the `.inf`, `.sys` and `.cat` files.
3. Put the stick in a Windows PC.
4. Make one folder for each driver in `ianitorpe\drivers\storage`, `ianitorpe\drivers\net` or `ianitorpe\drivers\wifi`.
5. Copy the files of the driver into its folder.
6. Start the broken PC from the stick. IanitorPE loads the drivers when it starts.

The builder can also put drivers into Windows PE itself. See [What to make](BUILDER.md#what-to-make).

## Update-IanitorStick.ps1

This file is not in a folder. It gets new virus signatures on a Windows PC with internet. It changes only the folder
`ianitorpe\clamav\db`. It is there only if Virus scan is in the build. See [Update the stick](../README.md#update-the-stick).
