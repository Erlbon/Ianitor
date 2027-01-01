# TestDisk build notes

Our own build of TestDisk, PhotoRec and fidentify, made 2027-01-01 on Windows 11 with MSYS2, from
upstream's source with eleven patches (below): two to PhotoRec (upstream PR 214's minimum picture size, and our status
file) and nine to TestDisk (1451, 1452, 1454, 1456, 1457, 1564A, 1557B, and 08 and 09 without a number). The script `scripts/build-testdisk.sh` does every step
below; these notes say why.

## Which TestDisk (1460A)

Upstream's git code at commit 83b464b (26 Dec 2026, version string 7.3-WIP), not the 7.2 release of 22 Feb 2024.
Upstream has one line of development (master) and no maintenance branch: no fix made since Feb 2024 reaches 7.2,
and no date for 7.3 is known. Since 7.2 there are 86 commits: among them bounds checks when reading NTFS attributes
(Aug 2026), a fix for PhotoRec's free-space search on NTFS (Apr 2025), new file types and better size detection.
The owner: "We have downloaded, we have built the code. We know it is safe, and if something happens, we can develop it
further ourselves." The comparison (dates, sizes, features, test results) was a report on the build machine, outside this repo.

31 Dec 2026: moved from 02941e1 to 83b464b, six commits later. They fix our issues 221 (libuuid), 222 and 223, and
issue 134; correct a byte order test (216); and handle file names that contain `/` or `\` (83b464b, see "Names that
lead out of the chosen folder" below). In the same build ntfs-3g went from 2026.11.30 to 2026.12.17, because the older one reads
NTFS-compressed files wrongly past 4 GiB (see "Tested").

A newer upstream commit: put its GitHub archive in ARCHIVES and set `TD_ARCHIVE=<its name> TD_SHA256=<its sum>`
before the script (or change the two defaults in it). A git snapshot has no `configure`; the script runs
`autoreconf -fi` first. Then run every test again before it goes on a stick.

## Toolchain

MSYS environment (`gcc -dumpmachine` = `x86_64-pc-msys`, a Cygwin fork), not MinGW:

- TestDisk-I (`owntools\IanitorTestDisk.ps1`) names disks `/dev/sda`, `/dev/sdb` ... the way CGSecurity's own
  Cygwin build does. A MinGW build would want `\\.\PhysicalDriveN` and other code paths.
- The MSYS runtime (`msys-2.0.dll`) is the one Effigi's tools already ship, with its source.

Packages (pacman, MSYS environment): `gcc make autoconf automake libtool pkgconf ncurses-devel zlib-devel
libiconv-devel gettext-devel patch tar bzip2 xz cmake`. Versions used on 31 Dec 2026: gcc 16.2.0-1,
msys2-runtime 3.6.12-1, ncurses 6.6-2, zlib 1.4-1, libiconv 1.19.1-1, cmake 4.5.1-2.

Run it with `MSYSTEM=MSYS` set explicitly (see Effigi's notes: a login shell may default to UCRT64):

```
MSYSTEM=MSYS /c/msys64/usr/bin/bash.exe -l <repo>/testdisk/source/scripts/build-testdisk.sh ARCHIVES BUILD OUT
```

Never edit the script while it runs: bash reads it as it goes, and a run on 4 Dec failed that way.

## Pinned source

| Archive | SHA-256 | Checked against |
|---|---|---|
| testdisk-83b464b.tar.gz | 41f706c2...486248b4eb8da87 | our own sum of GitHub's archive of the commit (codeload.github.com); a commit has no published sum, and the folder name in it says 83b464b |
| e2fsprogs-1.47.4.tar.xz | fd5bf388...0108653e8db0b | kernel.org sha256sums.asc (v1.47.4) |
| libjpeg-turbo-3.2.2.tar.gz | 6d47c2b5...5321f576d95ed385a | GitHub's digest and MSYS2's mingw-w64-libjpeg-turbo PKGBUILD |
| ntfs-3g-54f904c-rawdev.tar.gz | 07c747a5...d12531407a00d2e | Effigi's pin (our patched tree) |

The full sums are in the script.

## Our patches

The script applies `patches/*.patch` with `patch -p1` in name order, right after unpacking and before autoreconf
and configure: the two PhotoRec patches, then testdisk-01 to testdisk-09. The two PhotoRec patches touch different
parts of `src/phrecn.c` and apply in either order; testdisk-01 to 08 touch none of PhotoRec's files, and
testdisk-09 changes one length in `src/common.h`, which all three programs use. 08 and 09 were made against 83b464b;
the other nine were made against 02941e1 and apply to 83b464b with no offset or fuzz.

### photorec-image-min.patch: skip small pictures (upstream PR 214)

Taken unchanged from upstream pull request 214 by AIVensk (https://github.com/cgsecurity/testdisk/pull/214,
commit 454b66e, 28 Sep 2026, for issue 167; GPL 2 or later); the author is credited in the patch header. Its
`tests/` folder (Python and C tests for Linux) and the top `Makefile.am` lines that list them are left out.

- Four minimums for JPG and PNG, each 0 = off: `image_min_width`, `image_min_height`, `image_min_pixels` (width
  times height) and `image_min_bytes`; a picture must meet every one that is set, and equal passes. Set in `/cmd`
  inside `options` (`options,...,image_min_pixels,100000,...`), in the curses Options screen, and saved in the
  session. `photorec.log` names them: `Image minimums (0 disables): width=0, height=0, pixels=100000, bytes=0`.
- New files `src/image_filter.c/.h` (reads the size from the JPG markers or the PNG IHDR, up to 16 MiB of reads
  and 65536 markers) and `src/pimage.c/.h` (called before the file is created, and again on the recovered file
  after PhotoRec's own check has trimmed it). Hooks in `photorec_check_header.h`, `photorec.c` (file_finish_aux),
  `phbf.c`, `poptions.c`, `phcli.c`, `phrecn.c`, `sessionp.c`, `phmain.c`, `qphotorec.cpp`, `src/Makefile.am`.
- A picture whose size cannot be read (damaged, or past the probe's limits) is **kept**. Other file kinds are not
  touched.
- Why 214 and not PR 206 (mfaizanchaki, the other open one): 206 skips a JPG or PNG whose size it cannot find in
  the first header buffer (so a camera photo with a large EXIF block could be lost), and it changes how
  `jpg_get_size()` reads every JPG even with the filter off. 214 leaves PhotoRec's default path as it was.
- PhotoRec-I (`owntools\ianitor-photorec.ps1`, step 3) passes `image_min_pixels,100000` when "Skip small pictures"
  is ticked (the owner 4 Dec: 1462A-1466A). Recover formatted disk passes no minimum (1467A).

### photorec-status-file.patch: the status file for PhotoRec-I

`patches/photorec-status-file.patch` (4 Dec 2026), Ianitor's own. It exists so PhotoRec-I (`owntools\ianitor-photorec.ps1`) can show a real percent and time left,
stop PhotoRec cleanly, and never leave a question waiting on a console nobody sees. Nothing changes unless the
environment variable `PHOTOREC_STATUS_FILE` names a file; the full PhotoRec (from the menu or "Open the full
PhotoRec") runs without it, as upstream's.

- `src/phnc.c`: `photorec_status_file()` writes one line to `<file>.tmp` and renames it over `<file>`, so a reader
  sees a whole line or the previous one:
  `PHOTOREC-STATUS 1 state=S phase=P pass=N sector=X total=Y files=F elapsed=E dest=D`.
  state: running, done, stopped, nospace, noaccess. phase: blocksize, unformat, main, bruteforce, save-everything,
  end. sector/total: the position in the partition (or whole disk), in sectors. Called from
  `photorec_progressbar()`, which PhotoRec already calls about once a second in every pass. The last line (not
  running) is retried for up to 2 s in case a reader holds the file. `photorec_status_stop()`: when `<file>.stop`
  exists it sets `need_to_stop`, the flag Ctrl+C sets, so PhotoRec finishes the file it is writing, saves its
  session and quits.
- `src/phrecn.c`: a line at the start of each pass; the last line after every file and `report.xml` are closed;
  and with the variable set, a full target (ENOSPC), a folder it cannot write (EACCES) and a failed session save
  end the run instead of opening a question on the console.
- `src/fat_unformat.c`: the FAT unformat pass draws its own progress; it gets the same line and stop check.
- `src/phnc.h`: the three declarations.

The patch is made against commit 02941e1.
Upstream's own `/logjson <file>` (Sep 2025) writes progress as JSON lines, but cannot stop PhotoRec from outside and
leaves the console questions in, so the patch stays; PhotoRec-I does not use /logjson.

### The nine TestDisk patches (01 to 05 on 4 Dec 2026, 06 and 07 on 5 Dec 2026, 08 on 31 Dec 2026, 09 on 1 Jan 2027, Ianitor's own)

Written by the TestDisk study thread on the owner's answers 1451, 1452, 1454, 1456 and 1457; the measurements behind
them are in that thread's report (the testdisk-analysis REPORT.md and pw\TEST-RESULTS.md on the build machine,
outside this repo). Each patch's header says what it changes and why. GPL 2 or later.

- `testdisk-01-gpt-phantoms.patch` (1451, a bug fix, also for upstream under 1461A): on GPT every sector is read
  both as a boot sector and as a backup boot sector, so one NTFS sector was found twice, and `init_structure()`
  then marked both overlapping finds deleted: the real partition was left out (a Windows layout got an empty
  table). After the search, of two same-type, same-size finds sharing one sector, the one not on a 1 MiB boundary
  is dropped and logged ("Ignored: shares its boot sector with ..."). The FAT32, exFAT, NTFS and HFS backup boot
  sector positions are counted in the disk's sector size, not 512 bytes (4096-byte disks). `src/godmode.c`,
  `src/next.c`.
- `testdisk-02-gpt-quick-1mib.patch` (1456): Quick Search on GPT steps 1 MiB instead of every sector, and in each MiB
  also visits the backup boot sectors and the ext2/3/4 group 3 superblock of a partition on that boundary. It also
  visits, and tests as an NTFS or HFS backup, the last sector of each partition in the current table and the
  GPT's last usable sector: the first version missed a partition that runs to the end of the disk (not a MiB
  multiple) with a damaged boot sector, and test-testdisk's bootbad-gpt case failed; this one finds it by its
  backup. Still only found by Deeper Search: a partition ending off the grid somewhere else whose table entry is
  gone and whose boot sector is damaged. Deeper Search still looks at every sector. `src/godmode.c`, `src/next.c`.
- `testdisk-03-status-command.patch` (1452): `/cmd` `status,N,S` in the analyse step sets the Nth found partition to
  P, *, L, E or D (only what the arrow keys could give it); the list is logged as `structure N S ...` lines after
  each change (they do not start with a number, so readers of `interface_write()`'s table never take them for
  it). `src/intrface.c`.
- `testdisk-04-status-file.patch` (1454): the same shape as PhotoRec's: with `TESTDISK_STATUS_FILE` set, one line
  `TESTDISK-STATUS 1 state=S phase=P sector=X total=Y found=F elapsed=E` about once a second during the search
  (phase quick or deeper) and the MFT search of Rebuild BS (rebuild-bs), and a stop when `<file>.stop` exists.
  `src/godmode.c`, `src/godmode.h`, `src/ntfs_adv.c`.
- `testdisk-05-repairmft-cmd.patch` (1457): in `/cmd`, `repairmft` logs the two areas and the repair it would make
  and writes nothing; `noconfirm,repairmft` makes it; no message waits for a key; when the copies cannot be told
  apart, `/cmd` never writes. `src/ntfs_fix.c`, `src/ntfs_fix.h`, `src/tntfs.c`.

- `testdisk-06-gpt-boot-menu.patch` (1564A, 5 Dec 2026): on GPT a partition is only "Microsoft basic data", so
  `advanced,<n>,boot` did nothing in `/cmd` when the NTFS boot sector was broken. Now `boot,rebuildbs,list` logs what
  it rebuilt and the files and writes nothing, and `boot,rebuildbs,noconfirm,write` writes the rebuilt boot sector
  and its backup, on GPT as on MBR. `src/adv.c`, `src/ntfs_adv.c`.
- `testdisk-07-copy-chosen.patch` (1557B, 5 Dec 2026): `/cmd` `copychosen` after `list` copies the paths named in the
  file `TESTDISK_COPY_LIST` (one per line) to the folder `TESTDISK_COPY_DEST`, folders with everything below them;
  `undeletechosen` in the NTFS undelete menu does the same for deleted files (inode or name). The log says what became
  of each path. Nothing is written to the disk read. `src/askloc.c`, `src/dir.c`, `src/dir.h`, `src/dirpart.c`,
  `src/ntfs_udl.c`.
- `testdisk-08-copy-stays-in-folder.patch` (31 Dec 2026): a file name on the disk read cannot lead a copy or an undelete
  out of the chosen folder. `src/dir.c`.
- `testdisk-09-long-image-path.patch` (1 Jan 2027): the disk line in the log had room for 128 bytes, so a long image path
  cut off the geometry at its end, and TestDisk-I showed a wrong start for a partition in an MBR image (sector 69 instead
  of 32768). It now has room for the longest path. `src/common.h`.

TestDisk-I uses 05 (Mend the MFT), 04 (progress, Stop), 06 (Rebuild the boot sector) and 07 (copy the ticked files);
03 it does not use yet. Without their commands or variables they change nothing. 01 and 02 change every search on GPT,
and 08 changes every copy of a file with such a name.

## Libraries, and why each

- **ncurses** (MSYS2 package, DLL): TestDisk's whole interface. MIT licence. TestDisk sets TERMINFO_DIRS to its
  own folder, so the terminfo entry `63/cygwin` (from MSYS2's ncurses) goes beside the exe.
- **ntfs-3g** (our pinned tree, static `libntfs-3g.a`): listing and copying files on NTFS ("Show files"),
  NTFS undelete. CGSecurity's Windows build uses the old ntfsprogs 2.0.0 libntfs instead; libntfs-3g is the
  maintained one and is already on the stick with its source. LGPL 2.
- **e2fsprogs 1.47.4** (static `libext2fs.a`, `libcom_err.a`, `libuuid.a`): listing ext2/3/4 partitions, and
  `libuuid` gives TestDisk real GUIDs when it writes a GPT entry or header.
  CGSecurity's build has ext2fs 1.45.3 and no uuid. libext2fs LGPL 2, libuuid BSD, com_err MIT.
- **libjpeg-turbo 3.2.2** (static, no SIMD so no nasm, no TurboJPEG API): PhotoRec checks recovered JPEGs with
  it. CGSecurity's build has libjpeg-turbo 1.5.3. BSD-style / IJG.
- **zlib, libiconv** (MSYS2 packages, DLLs): as in CGSecurity's build.
- **libewf: left out.** It reads E01/EWF forensic images. A rescue stick works on real disks and raw images.
- **reiserfs: left out**, as in CGSecurity's build.
- **Qt (QPhotoRec): not built here.** It needs the MinGW toolchain and Qt; a separate step.

## Workarounds

1. **e2fsprogs RELEASE-NOTES**: a symlink to a file further on in the archive; MSYS tar cannot make it and
   stops. Excluded on unpacking (not part of the build).
2. **e2fsprogs getsize.c**: under `__CYGWIN__` it takes a Windows branch that calls `_get_osfhandle` without
   including `<io.h>` (an error with gcc 15). Built with `CFLAGS="-O2 -include io.h"`. TestDisk reads ext2
   through its own I/O, so this path is not used by it.
3. **ntfs-3g**: as for Effigi, `--target=x86_64-unknown-linux-gnu` keeps configure away from the stale
   `win32_io.c` backend, and `HAVE_WINDOWS_H` is taken out of `config.h`. Installed with
   `rootlibdir=<libdir>`, or the install hook tries to move a shared library to `/lib` and fails.
4. `-static-libgcc`: no `msys-gcc_s-seh-1.dll` needed for these C programs.
5. **libiconv as a DLL**: since Aug 2026 upstream's configure finds iconv with gettext's AM_ICONV macros. Their
   host table does not know MSYS (`acl_cv_shlibext=so`), so they miss the import library `libiconv.dll.a` and
   write MSYS2's static `/usr/lib/libiconv.a` into the link lines: libiconv (LGPL) inside each exe, about 1 MB more
   each. The script changes that path to `-liconv` in `src/Makefile` after configure, so the exes load
   msys-iconv-2.dll (the DLL Effigi ships, with its source), and checks the import with
   objdump. Setting `acl_cv_shlibext=dll.a` for configure did not help.

The older workaround for libuuid (`LIBS=-luuid`) is gone: upstream fixed the check in `configure.ac` (our issue 221).
The script stops when `config.h` has no `HAVE_UUID_GENERATE`, because without it new GPT entries get a zero GUID and
nothing says so.

## Names that lead out of the chosen folder

A disk can hold a file name such as `..\..\x.txt` or `../../x.txt`, although Windows does not make one. TestDisk put
such a name into the path it writes to, and the file landed outside the chosen folder. Upstream's 83b464b replaces a `/`
in the names that it lists from ext2/3/4 and ReiserFS, and more characters in FAT names. It does not change NTFS names,
and a `\` in an ext name stays.

`testdisk-08-copy-stays-in-folder.patch` cleans the path in the functions that open the local file, so it does not matter
which file system the name comes from. A `\` becomes `_`, and `..` becomes `__`. A `/` stays, so a copy and an
undelete keep the folders of a file.
Two names that differ only in these characters become one name in the copy, and the later file replaces the earlier one.

## The runtime that ships

Built against msys2-runtime 3.6.12-1 and libiconv 1.19.1-1, and shipped with the same msys-2.0.dll and
msys-iconv-2.dll, which are the ones that Effigi ships (`assemble-testdisk.sh`, checked by SHA-256). No msys-intl-8.dll is
needed. The assembled folder is about 8.0 MB (CGSecurity's console part: about 19.2 MB). photorec_win.exe is
1.48 MB, testdisk_win.exe 0.94 MB, fidentify_win.exe 0.65 MB.

## Tested (31 Dec 2026 and 1 Jan 2027, on image files only)

The build of commit 83b464b with the patches up to testdisk-08, and then with testdisk-09 too, made by the script as it stands, then assembled.

- `tests\testdisk\test-ntfs-compressed.ps1`: a compressed NTFS file of 4 GiB + 2 MiB with blocks stored uncompressed,
  read by `ntfscat.exe` and copied by TestDisk (`copychosen`). This build: 0 failures. The same patches on 02941e1 with
  ntfs-3g ff38bd6, and Effigi's older `ntfscat.exe`: 6 failures. Both copy the file with other bytes past 4 GiB and
  report no error.
- `tests\testdisk\test-testdisk.ps1`: 164 passed, 0 failed. It now also checks that a partition that TestDisk writes has
  its own GUID, and that files named `..\..\u.b` and `../../s.b` stay in the chosen folder when they are copied or
  undeleted. The build without testdisk-08 fails these three name checks: the files land two folders up.
- 1 Jan 2027: testdisk-08 changed. Its first version turned the `/` between folders into `_` in the NTFS undelete, so
  `/docs/2026/letter.txt` came back as `_docs_2026/letter.txt`. The `testdisk.zip` on tools-2026-12-31 has that version;
  the one on tools-2027-01-01 has the corrected patch.
  The two tests below and above this line ran again on the new build, with the same counts. The undelete check now also
  looks at the folder, and fails with that zip. The compressed-file test did not run again.
- 1 Jan 2027, with testdisk-09: the TestDisk and PhotoRec tests ran again, with the same counts. The `lost-mbr.img` and
  `write-mbr.img` of the TestDisk test are now in a folder with a long name. Without the patch, two checks on them fail.
  The compressed-file test did not run again.
- `tests\photorec\test-photorec.ps1`: 57 passed, 0 failed. The files found are byte for byte those of the build that
  the stick had before (tools-2026-12-05).
- The original format test disks were not on the build machine. These two tests ran on stand-ins made for this run: the
  same partition layout and the same counts of files, but other files.
- Not tested: names of this kind on FAT, exFAT and ext, real disks, the stick, LiberNT, a compressed file through NTFS undelete (`undeletechosen`), and
  `tests\unformat\test-unformat.ps1`, which needs the original disks.

## Tested before (4 Dec 2026, on image files only)

The build of commit 02941e1 with both patches (image-min and status file), made from clean folders by the script
as it stands (no overrides), then assembled. The numbers below are from that build; the earlier build with the
status patch alone gave the same results, with 45 PhotoRec checks.

- `tests\photorec\test-photorec.ps1`, skip small pictures: a raw image made by the test, 12 JPG and PNG pictures
  from 64 x 64 to 1024 x 768, two of them with three 64 KiB APP15 blocks before the size (past PhotoRec's 64 KiB
  header buffer). Without a minimum all 12 come back; with `image_min_pixels,100000` exactly the 6 at or over
  100,000 pixels (400 x 250 = 100,000 passes), the large picture with the late size among them and the small one
  with the late size skipped. photorec.log names the minimum. Through the window, the ticked box reaches PhotoRec.
- `tests\builder\check.ps1`: exit 0, 0 failures.
- With all seven patches (the five TestDisk ones added, 4 Dec, evening): test-testdisk 68 passed, 0 failed (more
  tests than below: the disk suite's additions), test-photorec 52/0, test-unformat 47 OK/0, check.ps1 0 failures.
  bootbad-gpt (an NTFS partition to the end of the disk with a damaged boot sector) is found "using backup sector"
  by Quick Search, which the first version of patch 02 missed. The study thread's 12 sparse GPT/MBR/4K/off-grid
  images give the right table on every one, Quick Search on GPT in 2.3-2.6 s (8-17 s without patch 02); the
  off-grid partition with a lost table is found by Deeper Search. Real disks: not tested.

- `tests\testdisk\test-testdisk.ps1`: 48 passed, 0 failed. Among them: the MBR write is byte for byte the same as
  CGSecurity's official build's. The GPT write differs only where it should: the partition's unique GUID is a
  fresh one (the official build writes zeros there), plus the CRCs. The disk GUID after a wiped GPT is a fresh
  one too (1434A, done by TestDisk-I, as TestDisk copies the old header's GUID).
- `tests\photorec\test-photorec.ps1` (PhotoRec-I's engine and window): 52 passed, 0 failed. Among them:
  - the status line updates about once a second, and the last line says `done` and counts every file in the folder;
  - partition 2 gives the same 55 files byte for byte as the official build (with no minimum set, the image-min
    patch changes nothing);
  - the whole disk is order 255, and its total is the disk in sectors;
  - a stop file ends the run as `stopped`, with no kill;
  - a target folder named with Norwegian letters works, and the status line names it intact (UTF-8);
  - an unpatched build still ends cleanly (no status file, the end seen by the folder).
- `tests\unformat\test-unformat.ps1` (Recover formatted disk, whose step 5 runs on the same PhotoRec engine):
  30 OK, 0 failed.
- On the whole image with every file type, the 7.2 release and 02941e1 recover the same 5343 files, byte for byte.
- Not tested: a target that really fills up (ENOSPC). Only the reading of a made-up `state=nospace` line is tested.
