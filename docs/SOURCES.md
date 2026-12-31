# Where the source code is

The stick has programs with a GPL, LGPL or MPL licence. This page says where their source code is. Each link goes to the
version that is on the stick. The source of a part without an official repository on GitHub is on the stick itself.

When you change a version in `tools-manifest.json`, change it here too.

## The system

| Part | Licence | Source on GitHub |
|---|---|---|
| LiberNT, our fork | GPL-3.0, with parts from ReactOS under GPL-2.0-or-later | [Erlbon/LiberNT](https://github.com/Erlbon/LiberNT) |
| Memory test: MemTest86+ 9.20 | GPL-2.0 | [memtest86plus/memtest86plus](https://github.com/memtest86plus/memtest86plus/tree/v9.20) |

## The tools

| Part | Licence | Source on GitHub |
|---|---|---|
| 7-Zip 26.07 | LGPL-2.1, with the unRAR restriction | [ip7z/7zip](https://github.com/ip7z/7zip/tree/26.07) |
| BitLocker: libbde 20260916 | LGPL-3.0-or-later | [libyal/libbde](https://github.com/libyal/libbde/tree/20260916) |
| Dossier | GPL-3.0-or-later | [Erlbon/dossier](https://github.com/Erlbon/dossier/tree/v2026-11-23-04) |
| Hardware: LibreHardwareMonitor 0.9.6 | MPL-2.0 | [LibreHardwareMonitor/LibreHardwareMonitor](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor/tree/v0.9.6) |
| Hardware: DiskInfoToolkit 1.1.2 | MPL-2.0 | [Blacktempel/DiskInfoToolkit](https://github.com/Blacktempel/DiskInfoToolkit/tree/25319eae5781e75bcf141e844ceab2afe94d40ea) |
| Hardware: RAMSPDToolkit 1.4.2 | MPL-2.0 | [Blacktempel/RAMSPDToolkit](https://github.com/Blacktempel/RAMSPDToolkit/tree/3b47b960e0830fef344624ad5e389675d5f0a1ce) |
| Hardware: BlackSharp.Core 1.0.7 | MPL-2.0 | [Blacktempel/BlackSharp](https://github.com/Blacktempel/BlackSharp/tree/c70b735c6cec123ee8a046ac4a0bc6c606f52cf0) |
| Hardware: PawnIO 2.2.0, with its part PawnPP (MPL-2.0) | GPL-2.0 | [namazso/PawnIO](https://github.com/namazso/PawnIO/tree/2.2.0) |
| Hardware: PawnIO modules 0.2.2 | LGPL-2.1 | [namazso/PawnIO.Modules](https://github.com/namazso/PawnIO.Modules/tree/0.2.2) |
| PEroxide: BleachBit 6.0.6 | GPL-3.0-or-later | [bleachbit/bleachbit](https://github.com/bleachbit/bleachbit/tree/v6.0.6), our part: [peroxide](https://github.com/Erlbon/Ianitor/tree/main/peroxide) |
| Salvage: RecuperaBit 1.1.6 | GPL-3.0-or-later | [Lazza/RecuperaBit](https://github.com/Lazza/RecuperaBit/tree/90930dc8e104bb2198c1596004d355066d314d4b) |
| TestDisk and PhotoRec, git 83b464b | GPL-2.0 | [cgsecurity/testdisk](https://github.com/cgsecurity/testdisk/tree/83b464bba51cbe6b8737494e53361926cbde3abf), our changes: [testdisk/source](https://github.com/Erlbon/Ianitor/tree/main/testdisk/source) |
| In TestDisk: libext2fs, from e2fsprogs 1.47.4 | LGPL-2.0 | [tytso/e2fsprogs](https://github.com/tytso/e2fsprogs/tree/v1.47.4) |
| Virus scan: ClamAV 1.4.7 | GPL-2.0 | [Cisco-Talos/clamav](https://github.com/Cisco-Talos/clamav/tree/clamav-1.4.7) |
| WinDirStat 2.9.3 | GPL-3.0-or-later | [windirstat/windirstat](https://github.com/windirstat/windirstat/tree/release/v2.9.3) |

## Effigi

Our changes to these programs, and how we build them: [effigi/source](https://github.com/Erlbon/Ianitor/tree/main/effigi/source).

| Part | Licence | Source on GitHub |
|---|---|---|
| ntfs-3g, git 54f904c (also in TestDisk) | GPL-2.0, LGPL-2.0 | [tuxera/ntfs-3g](https://github.com/tuxera/ntfs-3g/tree/54f904ce9ac2abcbc357bc67cebc9eb521f34279) |
| MSYS2 runtime 3.6.12 (also in TestDisk) | LGPL-3.0 | [msys2/msys2-runtime](https://github.com/msys2/msys2-runtime/tree/msys2-3.6.12) |
| libewf 20260924 | LGPL-3.0-or-later | [libyal/libewf](https://github.com/libyal/libewf/tree/20260924) |
| qemu-img, from QEMU 11.0.1 | GPL-2.0-or-later | [qemu/qemu](https://github.com/qemu/qemu/tree/v11.0.1) |
| In qemu-img: GLib 2.88.1 | LGPL-2.1-or-later | [GNOME/glib](https://github.com/GNOME/glib/tree/2.88.1) |
| In qemu-img: GnuTLS 3.8.13 | LGPL-2.1-or-later | [gnutls/gnutls](https://github.com/gnutls/gnutls/tree/3.8.13) |
| In qemu-img: Nettle 3.10.2 | LGPL-3.0-or-later or GPL-2.0-or-later | [gnutls/nettle](https://github.com/gnutls/nettle/tree/nettle_3.10.2_release_20250626) |
| In qemu-img: libidn2 2.3.8 | LGPL-3.0-or-later or GPL-2.0-or-later | [libidn/libidn2](https://github.com/libidn/libidn2/tree/v2.3.8) |
| In qemu-img: libssh 0.12.0 | LGPL-2.1-or-later | [libssh/libssh-mirror](https://github.com/libssh/libssh-mirror/tree/libssh-0.12.0) |
| In qemu-img: libnfs 6.0.2 | LGPL-2.1-or-later | [sahlberg/libnfs](https://github.com/sahlberg/libnfs/tree/libnfs-6.0.2) |

### Parts without an official repository on GitHub

The makers of these parts work in other places. The source of these parts is on the stick, in the folder `boot\source`
(51 MB). Our release on GitHub has it too, in one of two packages:

- **Copy tools:** [effigi-source.zip](https://github.com/Erlbon/Ianitor/releases/download/tools-2026-12-05/effigi-source.zip) (36 MB)
- **qemu-img:** [effigi-qemu-source.zip](https://github.com/Erlbon/Ianitor/releases/download/tools-2026-12-05/effigi-qemu-source.zip) (170 MB)

| Part | Licence | Package | The maker's page |
|---|---|---|---|
| GNU ddrescue 1.30 | GPL-2.0-or-later | Copy tools | [gnu.org](https://www.gnu.org/software/ddrescue/) |
| GPT fdisk 1.0.10.2 | GPL-2.0 | Copy tools | [SourceForge](https://sourceforge.net/projects/gptfdisk/) |
| libiconv 1.19.1 and 1.19 | LGPL-2.1-or-later | Copy tools, qemu-img | [gnu.org](https://www.gnu.org/software/libiconv/) |
| gettext 0.22.5 and 1.0 | LGPL-2.1-or-later | Copy tools, qemu-img | [gnu.org](https://www.gnu.org/software/gettext/) |
| GMP 6.3.0 | LGPL-3.0-or-later or GPL-2.0-or-later | qemu-img | [gmplib.org](https://gmplib.org/) |
| libunistring 1.4.2 | LGPL-3.0-or-later or GPL-3.0-or-later | qemu-img | [gnu.org](https://www.gnu.org/software/libunistring/) |
| libtasn1 4.21.0 | LGPL-2.1-or-later | qemu-img | [GitLab](https://gitlab.com/gnutls/libtasn1) (the copy on GitHub does not have this version) |
