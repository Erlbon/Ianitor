# What the build downloads and how it is checked

This page is made from `tools-manifest.json` by `dev\New-DownloadsPage.ps1`. Do not edit it by hand.

This table lists the tools that the builder downloads for the stick.

**How the builder checks a file.** It compares each file with the SHA-256 fingerprint in the table. It does not use a file
that does not match.

**Where the files come from.** The column "From" has the address. Some addresses are the release page of the maker.
Others are a release of this project (Erlbon/Ianitor), which holds our own builds and copies of tools. The fingerprint
proves that the file is the one that we tested.

**What "not pinned yet" means.** The tool has no address and no fingerprint yet. The builder leaves it out, and says so at
the end of the build.

**Closed freeware** is off until you tick it in the builder, because you must accept its licence yourself.

Windows PE, DISM and the Windows files are not in this list. They come from your own ADK and your own Windows image.
The builder also downloads pinget from its maker, Devolutions, if it must install the ADK. It checks that file too.

| Tool | Licence | Closed freeware | On by default | From | SHA-256 | Size |
|---|---|---|---|---|---|---|
| RodaPE desktop | Apache-2.0 | no | yes | [github.com](https://github.com/Erlbon/Roda/releases/download/rodape-0.4.532/rodape-0.4.532-x64.zip) | `92295d3beb89a215133e1128c9684117b1eac2a8f14b540d4f1732f7175ef23a` | 62.2 MB |
| Dossier (file manager) | GPL-3.0-or-later | no | yes | [github.com](https://github.com/Erlbon/dossier/releases/download/v2026-11-23-04/dossier.exe) | `5b55c0225b045c12a92333c2e4246775b872492776f665ee07937d93ec1fcb06` | 61.8 MB |
| Quadrum (remote desktop and VNC) | Apache-2.0 | no | yes | [github.com](https://github.com/Erlbon/Spoke-Quadrum/releases/download/v0.1.10/Spoke-Quadrum-0.1.10-win-x64.zip) | `385943e885d2b544cd694b8f6f0139a049e7d1dc071f0ec5ee796e43428ca0ba` | 86.5 MB |
| 7-Zip's small 7zr (opens the 7-Zip installer at build time) | LGPL-2.1 | no | yes | [github.com](https://github.com/ip7z/7zip/releases/download/26.07/7zr.exe) | `62eaefc9b69b9e9946438f552ba465521988c10611ed5e703e6bbb15747f2beb` | 0.6 MB |
| 7-Zip | LGPL-2.1 (+ unRAR restriction) | no | yes | [github.com](https://github.com/ip7z/7zip/releases/download/26.07/7z2607-x64.exe) | `8e060d5a418d7f546bfe731676c8eccf7955f529f17b15a33bf4059200c37e49` | 1.6 MB |
| 7-Zip 26.07 source (LGPL Corresponding Source) | LGPL-2.1 (+ unRAR restriction) | no | yes | [github.com](https://github.com/ip7z/7zip/releases/download/26.07/7z2607-src.7z) | `15ffd4ddbb2e161c2e42c620bedd5683767612694e8ff2599c464cbbfdead5c0` | 1.5 MB |
| TestDisk and PhotoRec | GPL-2.0 | no | yes | [github.com](https://github.com/Erlbon/Ianitor/releases/download/tools-2027-01-01b/testdisk.zip) | `df89a0b5f7552ad3263190a373a3895ce0b59e3a70434ed15a6076bcfaa0e6aa` | 3.5 MB |
| TestDisk and PhotoRec: source (GPL Corresponding Source) | GPL-2.0-or-later (TestDisk), LGPL-2.0 (libext2fs, libntfs-3g), LGPL (msys2 runtime, libiconv) | no | yes | [github.com](https://github.com/Erlbon/Ianitor/releases/download/tools-2026-12-31/testdisk-source.zip) | `14e5781b5e714e1bbf97468237b133a4962cc945c164f4616a6eb30d913633d8` | 23.3 MB |
| CrystalDiskInfo | MIT | no | yes | [github.com](https://github.com/Erlbon/Ianitor/releases/download/tools-2026-12-05/crystaldiskinfo.zip) | `9e50bb216589105b4554d0c046925af40362c81f31f97fc716820d07a73af17b` | 8.3 MB |
| WinDirStat (disk space map) | GPL-3.0-or-later | no | yes | [github.com](https://github.com/windirstat/windirstat/releases/download/release/v2.9.3/WinDirStat.7z) | `e0509718e588ffae76e93f3db6bebaba48b93fa1b9972275de85876229806977` | 2.4 MB |
| WinDirStat 2.9.3 source (GPL Corresponding Source) | GPL-3.0-or-later | no | yes | [github.com](https://github.com/windirstat/windirstat/archive/refs/tags/release/v2.9.3.zip) | `cb8c3c89a53d659c5c736a667af2b21f63a95e9e614d68e95027b19fd28df410` | 0.9 MB |
| gdu (the Disk space map's engine) | MIT | no | yes | [github.com](https://github.com/Erlbon/gdu/releases/download/ianitor-2026-12-23/gdu.exe) | `a695cea480827572d107eb5232d5dd0c6baf4be2e59d72c71c25ed36bb375dd0` | 19.1 MB |
| Vigil (spyware and open-door check, Spoke-Vigil) | Apache-2.0 | no | yes | [github.com](https://github.com/Erlbon/Ianitor/releases/download/tools-2026-12-09/vigil.exe) | `3f20277c92ed1a697aa60add0748fc90bf33e4c38aadec836a3d9e30ef542b9a` | 36.0 MB |
| PEroxide dejunker (BleachBit and Python) | GPL-3.0-or-later (BleachBit), PSF (Python), MIT/BSD (pywin32, psutil) | no | yes | [github.com](https://github.com/Erlbon/Ianitor/releases/download/tools-2026-12-31/peroxide-engine.zip) | `faad8dc1f0567c731e030365588f3b01f0903d5cdbe133ccdc3c98b8e76091f8` | 15.8 MB |
| BleachBit 6.0.6 source (GPL Corresponding Source for PEroxide) | GPL-3.0-or-later | no | yes | [github.com](https://github.com/Erlbon/Ianitor/releases/download/tools-2026-12-05/peroxide-source.zip) | `61d8e17ad44a42c4a00b62373f7516f053090da4878496a5415272e57939195a` | 4.5 MB |
| PEroxide community rules (Winapp2) | CC-BY-SA-4.0 (the winapp2 project) | no | yes | [raw.githubusercontent.com](https://raw.githubusercontent.com/MoscaDotTo/Winapp2/f967330a5cf0e701954fb51726e85722d0d36487/Winapp2.ini) | `bf106ca3b4205e6b1b18f802cbaae430b67a5cd6591cf64dc293757ec78f60e9` | 1.7 MB |
| Virus scan (ClamAV 1.4.7) | GPL-2.0 | no | yes | [github.com](https://github.com/Erlbon/Ianitor/releases/download/tools-2026-12-05/clamav.zip) | `ef5a7fa84530152644f01359e8c122d558271392d4de38c5a7431367a971934d` | 18.9 MB |
| ClamAV 1.4.7 source files (GPL Corresponding Source) | GPL-2.0 | no | yes | [github.com](https://github.com/Erlbon/Ianitor/releases/download/tools-2026-12-05/clamav-source.zip) | `80fdc6cef2c640b516741c4065ea1616ea62482b8a02b808bf6076af469e4284` | 43.6 MB |
| Hardware sensors (LibreHardwareMonitor and PawnIO) | MPL-2.0 (LHM), GPL-2.0 (PawnIO), LGPL-2.1 (PawnIO modules inside LHM), MIT/Apache-2.0 (helpers) | no | yes | [github.com](https://github.com/Erlbon/Ianitor/releases/download/tools-2026-12-05/lhm.zip) | `547cb84d3191122f4452bfb0c46d326f7ebabd80c31d619b5502a0e2bc9037c5` | 5.1 MB |
| PawnIO source (GPL Corresponding Source for the sensor driver and its modules) | GPL-2.0 (PawnIO driver), LGPL-2.1 (PawnIO.Modules), MPL-2.0 (PawnPP) | no | yes | [github.com](https://github.com/Erlbon/Ianitor/releases/download/tools-2026-12-05/lhm-source.zip) | `904c3dff31db488d91b5a0433512a7203f71dbd2c33af76dd045a9f2101acfe4` | 1.1 MB |
| Effigi disk copier (ddrescue, sgdisk, ntfs-3g) | GPL-2.0-or-later (ddrescue), GPL-2.0 (GPT fdisk, ntfs-3g), LGPL (msys2 runtime, libiconv) | no | yes | [github.com](https://github.com/Erlbon/Ianitor/releases/download/tools-2026-12-31/effigi-tools.zip) | `c81639c065707a12fb966bc701e6955de91e774cb72f3e3a94f5c42ebd3d905a` | 15.3 MB |
| Effigi disk copier: source (GPL Corresponding Source) | GPL-2.0-or-later (ddrescue), GPL-2.0 (GPT fdisk, ntfs-3g), LGPL (msys2 runtime, libiconv, gettext) | no | yes | [github.com](https://github.com/Erlbon/Ianitor/releases/download/tools-2026-12-31/effigi-source.zip) | `5afd1ac8a3d45895dc301c4330520f8c503ce16fd42cec04cda350a408d7444c` | 34.1 MB |
| Effigi E01 and Ex01 tools (libewf: ewfacquire, ewfexport, ewfverify, ewfinfo) | LGPL-3.0-or-later (libewf and its ewftools), zlib (zlib, linked in), LGPL (msys2 runtime, already carried by effigi-tools) | no | yes | [github.com](https://github.com/Erlbon/Ianitor/releases/download/tools-2026-12-09/effigi-ewf.zip) | `cdc0b0eb75a6098a61acb09ff1dd62b241a9244dbcf774ba119d7192481c3190` | 2.9 MB |
| Effigi compressed raw tools (zstd.exe, xz.exe) | BSD-3-Clause (zstd; dual BSD/GPL-2.0, carried under BSD), 0BSD (XZ Utils), MinGW-w64 runtime licences (linked into xz.exe) | no | yes | not pinned yet | - | - |
| Effigi Macrium Reflect X reader (img_to_vhdx.exe) | MIT (Macrium's img_to_vhdx), with Zstandard (BSD), OpenSSL 3.2.1 (Apache-2.0), zlib and nlohmann/json (MIT) linked in | no | yes | not pinned yet | - | - |
| Effigi E01 and Ex01 tools: source (LGPL Corresponding Source) | LGPL-3.0-or-later (libewf), zlib (zlib is not shipped as source here) | no | yes | [github.com](https://github.com/Erlbon/Ianitor/releases/download/tools-2026-12-09/effigi-ewf-source.zip) | `617761ea3baf5dfa762c9fcae6c430384133e825648fd6dc940c78101fabc5b1` | 2.4 MB |
| Image converter for Effigi (qemu-img) | GPL-2.0 (qemu-img), LGPL (glib2, gnutls, nettle, gmp, libiconv, libidn2, gettext, libnfs, libssh, libtasn1, libunistring), MIT/BSD/Apache/zlib (the other DLLs) | no | yes | [github.com](https://github.com/Erlbon/Ianitor/releases/download/tools-2026-12-05/effigi-qemu.zip) | `96dcd8b64bfea0d8d65044cb332bf3db577863672e0fdf22365669de8a7c6bd4` | 11.0 MB |
| Image converter for Effigi: source (GPL/LGPL Corresponding Source) | GPL-2.0 (qemu), LGPL (glib2, gnutls, nettle, gmp, libiconv, libidn2, gettext, libnfs, libssh, libtasn1, libunistring) | no | yes | [github.com](https://github.com/Erlbon/Ianitor/releases/download/tools-2026-12-05/effigi-qemu-source.zip) | `a5f037dc2afbe1f4de0de30f835093a84bd2c6b23fb3d1858529778a05baa7ae` | 162.1 MB |
| PowerShell 7.7 | MIT | no | no | [github.com](https://github.com/PowerShell/PowerShell/releases/download/v7.7.1/PowerShell-7.7.1-win-x64.zip) | `8f4c3878c8da9a5a599c23294fd585ab3c4269a4ec140cf18b7904cdca132a48` | 110.1 MB |
| BitLocker read-only rescue (libbde / bdeexport) | LGPL-3.0-or-later | no | yes | [github.com](https://github.com/Erlbon/Ianitor/releases/download/tools-2026-12-20/bdeexport.exe) | `c6d155f004ed6695ace670f7e16066888d34c4ec3c08e198934f3b252c226cef` | 0.9 MB |
| libbde 20260916 source (LGPL Corresponding Source for bdeexport) | LGPL-3.0-or-later | no | yes | [github.com](https://github.com/Erlbon/Ianitor/releases/download/tools-2026-12-20/libbde-alpha-20260916.tar.gz) | `22a27c81f7e8a513235c18d642889b690fefd34aa5ee687929103be62246da68` | 1.6 MB |
