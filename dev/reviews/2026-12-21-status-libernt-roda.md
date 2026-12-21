# Status on 21 December 2026: Ianitor and Roda on LiberNT

This is a record of one day. It is not kept up to date.

## Merged

"Merged" does not say that a release has the change, or that a PC has it installed.

- Ianitor: menu look and new icons (#56), the CD overlay folder fix (#62), Roda's menus on the LiberNT CD (#73).
- Spoke-Indago: the icon of Find files (#7).
- LiberNT: tray icons on x64 (#2), the `GetPropW` crash fix (#3).
- Roda: icons on the status panel (#482), the tray on a narrow screen (#483), the left half of the menu bar (#484),
  tray balloons with no title (#479), balloon notices (#487), the test VM update script (#488), the wallpaper strip
  (#489), Settings off the screen (#491), the VM test watcher (#493), the window bar after a restart (#496).

## Test of Roda #487

The description of the pull request says that it was not tried. It was tried after the merge, on the VM `Roda-Test`,
with Roda `main` at `35230da6`. A test program raised balloons and recorded the notices that it got.

| Where the balloon was | Action | Notices |
|---|---|---|
| Status panel | Dismiss the alert | shown, hidden |
| Status panel | Press Open | shown, clicked |
| Status panel, do not disturb on | Dismiss the alert | shown, hidden |
| Menu bar | None | shown, timed out after 12 s |
| Menu bar | Press the close button | shown, hidden |
| Menu bar | Click the text | shown, clicked |

Not tried: a panel alert that expires by itself, a toast in Full Alert mode, more than one screen. A balloon that a
newer balloon replaces gets no closing notice.

## The CD image

`LiberNT-clang-amd64-release-master-640f7c5f5fa-ianitor-20261221-main-76770c0-getprop.iso`

It does not have the GPL source packages. Use it for tests only. Do not give it to other persons.

| Test | Result |
|---|---|
| QEMU, UEFI boot from USB | Done |
| Real PC | Started and ran, with the faults below |
| BIOS boot | Not tried |
| Debug and 32-bit builds | Not tried |

## Faults on the real PC

These are the user's reports. The causes are not confirmed.

- No driver for the Ethernet and the Wi-Fi on the mainboard.
- CrystalDiskInfo finds no disks.
- Disk space was still scanning after 141 s.
- Esc does not close a tool window. Each tool window must close on Esc.
- Parts of windows are not drawn again (TestDisk-I, Disk Generalmajor). `regedit` is the worst.
- Licence transfer shows the key as a row of the letter B.
- PEroxide says that its program is not on the stick.
- The sensor driver does not install (code 31).
- Disks show the bus type SCSI.
- Secure Boot lists are not read (error 203), and there is no State section.
- Command and Files in the Programs menu show as not installed.
- The boot page is plain.

The run log `RUNS.md` has the details. It is in the LiberNT work folder on the build machine, not in this repository.

## Also open

- In one QEMU run, the Roda bar and desktop disappeared. It is not confirmed that LiberNT #3 corrects this.
