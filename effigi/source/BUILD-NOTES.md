# Build notes

All builds done 2026-12-02 (the ntfsprogs again 2026-12-31) on Windows 11, using MSYS2 (installed with
`winget install --id MSYS2.MSYS2`) at `C:\msys64`. Packages added with pacman:
`base-devel gcc make autoconf automake libtool pkg-config gettext-devel libgcrypt-devel libuuid-devel`
(MSYS env) and `mingw-w64-ucrt-x86_64-gcc mingw-w64-ucrt-x86_64-make mingw-w64-ucrt-x86_64-popt
mingw-w64-ucrt-x86_64-libiconv mingw-w64-ucrt-x86_64-gettext-runtime` (UCRT64 env).

## IMPORTANT environment gotcha

`C:\msys64\usr\bin\bash.exe -l` can default to `MSYSTEM=UCRT64` (native MinGW toolchain)
instead of `MSYSTEM=MSYS` (Cygwin-style toolchain, `gcc -dumpmachine` = `x86_64-pc-cygwin`).
Always set it explicitly:

```
MSYSTEM=MSYS   C:\msys64\usr\bin\bash.exe -lc "..."    # ddrescue, ntfsprogs
MSYSTEM=UCRT64 C:\msys64\usr\bin\bash.exe -lc "..."    # gptfdisk
```

In a Git Bash / Claude Bash tool, `MSYSTEM=MSYS ./usr/bin/bash.exe -lc "..."` from `C:\msys64`.

## ddrescue 1.30 (MSYS env, no patches)

- Source: https://ftp.gnu.org/gnu/ddrescue/ddrescue-1.30.tar.lz (the Savannah git URL and the
  gnu-mirror-unofficial GitHub mirror do not carry the source; the mirror only has docs).
- The tarball is lzip-compressed. 7-Zip cannot open it. Python can: strip the 6-byte header
  (`LZIP`, version, dict-size byte), decode the rest with `lzma.LZMADecompressor(format=FORMAT_RAW,
  filters=[{"id": FILTER_LZMA1, "dict_size": ds, "lc": 3, "lp": 0, "pb": 2}])`, then untar.
  dict size: `ds = 1 << (b & 31); ds -= (ds // 16) * ((b >> 5) & 7)` where `b` is byte 5.
- Build: `./configure && make -j12` in the MSYS env. It compiles cleanly because upstream has
  `__CYGWIN__` code in `non_posix.cc` (drive model/serial through DeviceIoControl) and `O_BINARY` handling.
- Native MinGW (UCRT64) fails: no `termios.h`, `sigaction`, `SIGHUP/SIGUSR1/SIGUSR2`, `fsync`.
  Patchable (about a day), not done.
- Runtime DLLs: `msys-2.0.dll`, `msys-stdc++-6.dll`, `msys-gcc_s-seh-1.dll` from `C:\msys64\usr\bin`.

## GPT fdisk 1.0.10.2 (UCRT64 env, one patch)

- Source: https://git.code.sf.net/p/gptfdisk/code, commit `e32052d3d62852008691d04aece64f4ac830a579`.
  Upstream ships `diskio-windows.cc`, `Makefile.mingw64`, `README.Windows`.
- Needs `popt`, which exists only for UCRT64 (not the old MINGW64 msvcrt env).
- Patch `<ianitor-tools>\patches\gptfdisk-1.0.10.2-mingw-stat64.patch`: remove
  `#define fstat64 fstat` and `#define stat64 stat` from `diskio.cc` and `diskio-windows.cc`.
  Current MinGW headers define `stat64` themselves, so the macros cause "redefinition of 'struct stat'".
- Build: `mingw32-make -f Makefile.mingw64 CXX=g++ -j12 gdisk sgdisk fixparts`
  with `PATH=/ucrt64/bin:$PATH`. Output: `gdisk64.exe sgdisk64.exe fixparts64.exe`, statically linked.

## ntfs-3g ntfsprogs 2026.12.17 (MSYS env, several workarounds)

- Source: https://github.com/tuxera/ntfs-3g, commit `54f904ce9ac2abcbc357bc67cebc9eb521f34279` (release 2026.12.17).
- 2026-12-31: moved here from ff38bd6 (2026.11.30). That version reads and writes NTFS-compressed files wrongly:
  past 4 GiB, a block that is stored uncompressed comes back as other bytes with no error (upstream issue 244), and
  a write can damage the file (issue 242; Ianitor only reads). `tests\testdisk\test-ntfs-compressed.ps1` shows the
  first fault with the old `ntfscat.exe` and passes with this one.
- The GitHub archive of the commit has the same source files as Tuxera's `ntfs-3g_ntfsprogs-2026.12.17.tgz`, which
  matches the SHA-256 that Tuxera publishes. The raw-device patch below applies to it unchanged.
- Built with gcc 16.2.0-1 and msys2-runtime 3.6.12-1. The sections below name the older tree (ff38bd6): they say how
  the patch was made and tested then. No raw disk was read or written with this build.
- `./autogen.sh` first (needs autoconf/automake/libtool). Build in a separate directory from a copy of
  the source tree.
- Native MinGW (UCRT64) fails (`pwd.h`, `uid_t`, `gid_t`, `fork`, `setsid`).
- Upstream's Windows backend `libntfs-3g/win32_io.c` is stale: with `--target` = cygwin/mingw,
  configure defines `WINDOWS` and selects it, and it clashes with current Windows headers
  (`GUID`, `BOOL`, `NTSTATUS` redefinitions). Avoid it by giving a non-Windows `--target`.
- Configure (inside `MSYSTEM=MSYS`):
  ```
  ../src_p/configure --target=x86_64-unknown-linux-gnu --disable-ntfs-3g --disable-mount-helper \
    --disable-mtab --disable-ldconfig --disable-library --enable-static --disable-shared \
    --disable-plugins --without-uuid --without-hd --disable-crypto --enable-ntfsprogs
  ```
  `--disable-plugins` is needed because there is no libdl.
- After configure, edit `config.h`: change `#define HAVE_WINDOWS_H 1` to `/* #undef HAVE_WINDOWS_H */`.
  Otherwise `ntfsprogs/utils.h` enables printf-wrapper macros (for native Windows builds) that fail on
  calls without varargs.
- `make -j12 LIBS=-lintl` (the link needs the gettext library).
- Runtime DLLs: `msys-2.0.dll`, `msys-intl-8.dll`, `msys-iconv-2.dll`.
- `autoreconf` with the installed autoconf 2.73 initially produced a syntax error in `configure`
  (the backslash-continued `AC_CHECK_FUNCS` list). Re-running `autoreconf -fi` on the copy resolved it.

## ntfs-3g raw-device fix ("Illegal seek"), 2026-12-03

- Fault (seen on another PC, msys-2.0.dll 3.6.12, host and WinPE): `ntfsresize --info -f /dev/sdb3` and
  `ntfsinfo -m -f /dev/sdb3` print "Error reading bootsector: Illegal seek" on every raw device.
  ddrescue reads the same device fine, and ntfsresize on an image works.
- Cause found in source: `<ianitor-tools>\src\ntfs-3g-ff38bd6-espipe\libntfs-3g\unix_io.c`,
  `ntfs_device_unix_io_pread()` (line 298, calls `pread()`) and `ntfs_device_unix_io_pwrite()`.
  `ntfs_pread()` in `device.c` line 222 goes through `dops->pread`. ddrescue uses `lseek()` + `read()`.
  The ESPIPE return of Cygwin's `pread()` on raw devices was first **inferred**. It is now reproduced without
  elevation: `/dev/zero` is also an msys device whose `pread()` gives ESPIPE, and the old
  `<ianitor-tools>\bin\ntfsinfo.exe -m -f /dev/zero` prints exactly "Error reading bootsector: Illegal seek".
  The patched builds get past it ("NTFS signature is missing"). A raw disk itself is still untested.
- Device size lookup (`ntfs_device_size_get()` in `device.c`) is written to use the `BLKGETSIZE64` ioctl,
  then fall back to a binary search with `seek` + `read` (no pread). **Correction after the 2026-12-03
  review:** in this msys build the `BLK*`/`HDIO_GETGEO` ioctl macros are not compiled in (they live in
  `<cygwin/fs.h>` and `<cygwin/hdreg.h>`, not `<linux/...>`), so the size always comes from the
  binary search, the sector size is assumed 512 and the partition start sector is unknown. The binary
  search treats a read error as end of device, so never run size queries on a failing source disk. The
  separate patch `<ianitor-tools>\patches\ntfs-3g-cygwin-rawdev.patch` (build in
  `<ianitor-tools>\bin-rawdev-fix\`) addresses this; the ESPIPE-only build in
  `<ianitor-tools>\bin-espipe-fix\` does not.
- Line endings: the ESPIPE patch and tree were first saved with CRLF (Windows git checkout), which makes
  the patch fail on an LF checkout. They were converted to LF on 2026-12-03.
- Fix: `<ianitor-tools>\patches\ntfs-3g-unix_io-espipe.patch`. On errno ESPIPE, pread/pwrite fall
  back to `lseek(SEEK_SET)` plus a read()/write() loop (retry on EINTR, stop on EOF or error). File
  access still uses the normal pread/pwrite path.
- Patched tree (source only): `<ianitor-tools>\src\ntfs-3g-ff38bd6-espipe\` (commit ff38bd6 plus
  this patch, already autoreconf'ed, so `configure` exists). Build exactly as in the ntfs-3g section above,
  in a separate build directory, `MSYSTEM=MSYS`.
- Output: `<ianitor-tools>\bin-espipe-fix\` (12 ntfsprogs exes + 3 msys DLLs). `<ianitor-tools>\bin\`
  is untouched.
- Tests (images only): 200 MB NTFS image made with mkntfs, 3 MB file added. `ntfsresize --info -f`,
  `ntfsinfo -m -f` and `ntfsfix -n` give byte-identical output from old and new build. New
  `ntfsresize -f -s 80000000` shrink: `ntfsfix -n` alternate boot sector OK, file identical via ntfscat.
  **The fallback branch itself has not run**: it needs a raw device. Pending a read-only test with
  `ntfsresize --info -f /dev/sdX<N>` and `ntfsinfo -m -f /dev/sdX<N>` on a healthy disk (elevated).
- Running these exes from inside an MSYS2 bash shell fails with exit 127 (two msys-2.0.dll copies). Run
  them from cmd, PowerShell or Git Bash with the DLLs next to the exes.

## ntfs-3g combined raw-device patch, 2026-12-03 (supersedes the ESPIPE-only patch)

- Patch: `<ianitor-tools>\patches\ntfs-3g-cygwin-rawdev.patch`, made against upstream commit ff38bd6, LF
  line endings, `patch -p1`. It replaces `<ianitor-tools>\patches\ntfs-3g-unix_io-espipe.patch`; do not apply both.
- Tree: `<ianitor-tools>\src\ntfs-3g-ff38bd6-rawdev\` (copy of the espipe tree with three files replaced; v2 below).
- Output: `<ianitor-tools>\bin-rawdev-fix\` (12 exes + 3 msys DLLs, DLL hashes identical to `bin\`).
- Built with the script `<ianitor-tools>\scripts\build-ntfsprogs.sh`, which applies every workaround from the
  ntfs-3g section above (`--target` trick, config.h `HAVE_WINDOWS_H` edit, `LIBS=-lintl`, DLL copy). Usage is in
  its header. The build has no compiler warnings in `unix_io.c` or `device.c`.
- Changes:
  1. `libntfs-3g/device.c`: under `__CYGWIN__`, include `<cygwin/fs.h>` and `<cygwin/hdreg.h>`, so
     `BLKGETSIZE64`, `BLKGETSIZE`, `BLKSSZGET` and `HDIO_GETGEO` are compiled in (checked with `gcc -E -dM`).
     Expected effect on a raw device: the size comes from the runtime instead of the single-byte binary search, the
     real sector size is used (4Kn disks), and mkntfs can find the partition start. **That the msys runtime
     answers these ioctls on raw disks is expected, not verified.** On image files the ioctls fail and the old
     binary search is used, as before.
  2. `libntfs-3g/unix_io.c`: one helper `ntfs_unix_io_seek_rw()` for both pread and pwrite fallbacks. It
     **saves and restores the file offset** (real pread/pwrite leave it alone; the ntfsprogs mix them with
     seek + read/write) and fails loudly if the offset cannot be restored. It is not thread-safe; the
     ntfsprogs are single-threaded (FUSE is disabled).
- Tests (2026-12-03, images and `/dev/zero`, no elevation):
  - 200 MB image with a 3 MB file: `ntfsresize --info -f`, `ntfsinfo -m -f`, `ntfsfix -n` output is
    byte-identical across `bin-espipe-fix`, `bin-rawdev-fix` and a forced-fallback build.
  - **Forced-fallback build** (test-only: `pread`/`pwrite` macro'd to always fail with ESPIPE, so every
    positioned I/O goes through the fallback; ntfsinfo made 30 fallback calls, the shrink 551, ntfsclone 103):
    ntfscp write + ntfscat read-back identical; `ntfsresize -f -s 80000000` result byte-identical to the
    normal build, `ntfsfix -n` OK, file identical; `ntfsclone -O` output byte-identical to the normal build,
    both files readable, `ntfsfix -n` OK.
  - The ESPIPE-only fallback (no offset restore), forced the same way, also gave byte-identical clone and shrink
    output. So the missing offset restore was fragile but did not cause a bug in these paths; the restore is a safeguard.
  - `/dev/zero`: old `bin\` gives "Illegal seek"; both patched builds read the boot sector and report
    "NTFS signature is missing".
- Done 2026-12-03 (elevated, VHDX, read-only): the ioctls answer on a raw device with exactly Windows' size, sector
  size and partition start, and the fallback ran 520 times. Log `<scratch>\vhdx-test\readonly-test.log`.

### v2, 2026-12-03: lock and dismount before writing

Why: the msys runtime locks a mounted volume when Windows refuses a raw write, then writes, but never dismounts it
(`winsup/cygwin/fhandler/floppy.cc`), so Windows keeps a stale cached view. Setting the disk Offline is no way out:
Windows then removes the partition devices (VHDX write test run 1).

3. `libntfs-3g/unix_io.c`, under `__CYGWIN__`: `ntfs_cygwin_is_partition()` (name is `/dev/sd<letters><digits>`) and
   `ntfs_cygwin_lock_dismount()`, which takes the handle with `_get_osfhandle()` and sends `FSCTL_LOCK_VOLUME`
   (0x00090018) then `FSCTL_DISMOUNT_VOLUME` (0x00090020). On failure it prints the Windows error, sets `EBUSY`, and
   the open fails. The lock is held until the fd is closed; Windows remounts from disk afterwards. `DeviceIoControl`
   and `GetLastError` are declared by hand (`<windows.h>` clashes with ntfs-3g types; DWORD = unsigned int).
   `ntfs_device_unix_io_open()` calls it for every block device opened read-write. A whole disk gets a warning only.
4. `ntfsprogs/ntfsclone.c` writes to its output device with a plain `open()`, not through libntfs-3g, so it gets the
   same call after `open(opt.output)` when the output is a block device (and refuses to write if the lock fails). It also
   now includes `<cygwin/fs.h>`, so `BLKGETSIZE64` works for the output device size (review item N2).

- Tests (images): v2 against v1 for `ntfsresize --info`, `ntfsinfo -m`, `ntfsfix -n`, shrink to 80,000,000,
  `ntfsclone`, `ntfslabel`: identical output and images. The repo-tree rebuild via the script is identical to the
  scratch build. v1 exes are kept only in the session scratchpad.
- **VHDX write test 2 passed** (2026-12-03, `<scratch>\vhdx-test\write-test2.log`): lock refused with a file
  open (Windows error 5, nothing written); with nothing open ntfslabel, shrink (+ chkdsk) and `ntfsclone --overwrite`
  worked and Windows showed the result at once; whole disk opens while Offline. Details in the review report
  `<scratch>\ianitor-tools-review-2026-12-03.md`. The stale-view demonstration with unpatched ddrescue was
  inconclusive; the re-run (`<scratch>\vhdx-test\write-test3-g.log`) showed no stale view: Windows saw the new
  data at once.

**2026-12-03: the v2 exes are now in `<ianitor-tools>\bin\`** (user's OK after the VHDX write tests).
`<ianitor-tools>\bin-espipe-fix\` was moved to the Recycle Bin; mentions of it above are history.

## libewf 20260924 (MSYS env, no patch), 2026-12-09

- Source: `libewf-experimental-20260924.tar.gz`, 2,681,717 bytes, SHA-256
  `e2da4fdb8999b855948863d1bcb11e9427af959e789093491ed94dca397905b5`, from the libyal/libewf GitHub
  release 20260924. The `.asc` signature (488 bytes) was fetched, **not checked** (it needs the author's key).
- Tools: MSYS2, `MSYSTEM=MSYS`, gcc 15.2.0, make 4.4.1, zlib-devel (the programs report zlib 1.4 inside, from
  MSYS2's zlib 1.4-1). No other package, no patch.
- Attempt 1, a separate build folder: **failed**. The tarball ships a stale `common/config.h` from the author's
  Linux machine; a separate build folder picks it up before its own, and `libcfile_file.c` then asks for `linux/fs.h`.
- Attempt 2, inside the unpacked tree (so configure overwrites that file): OK.
  `./configure --enable-static --disable-shared --enable-static-executables --disable-python --without-libfuse`,
  `make -j12`, `make install`. Two compiler warnings (unused variables), no errors.
- Configure's summary: zlib for deflate and Adler-32; MD5, SHA-1 and SHA-256 from libewf's own code (no OpenSSL);
  bzip2 no; UUID no; FUSE no; multi-threading yes.
- Taken, stripped, each needs only `msys-2.0.dll` and KERNEL32: `ewfacquire.exe` 3,722,752 bytes,
  `ewfexport.exe` 1,844,736, `ewfverify.exe` 1,776,640, `ewfinfo.exe` 1,728,000. Also built, not taken:
  ewfacquirestream, ewfdebug, ewfmount, ewfrecover.
- Tests (an 8 MiB raw file, a third of its 64 KiB blocks random):
  - raw to E01 (`-f encase6`, fast compression, case number, evidence number, examiner, description, notes): exit 0,
    `ewfinfo` shows all five texts as typed; `ewfexport -f raw` gives back the source byte for byte (`cmp`).
  - `ewfverify`: SUCCESS, exit 0. With one byte flipped in the E01: FAILURE, exit 1, naming the sectors.
  - split in 1 MiB parts (`-S 1MiB`): nine files `.E01` to `.E09`. With parts missing, `ewfverify` and `ewfexport`
    fail with exit 1 ("missing segment file"), but `ewfinfo` still answers with exit 0: its answer is no proof that
    an E01 is whole.
  - Ex01 (`-f encase7-v2`): written and read back byte for byte the same. `ewfinfo` says "no compression" for a file
    made with best compression, though the file is compressed (2,825,600 bytes for 8 MiB).
  - header bytes: an E01 starts `45 56 46 09 0D 0A FF 00`, an Ex01 `45 56 46 32 0D 0A 81 00`.
  - the file stores MD5 only. With `-d sha1 -d sha256` the tools work the others out and print them, but `ewfinfo`
    and `ewfverify` show "SHA256 hash stored in file: N/A" for both E01 and Ex01.
  - `ewfinfo` records "Operating system used: Cygwin" and "Software version used: 20260924" inside the file.
- **Not tested**: reading a real disk (`/dev/sdX`) with ewfacquire (needs an administrator); running in IanitorPE
  (a VM round); speed on a big disk; an E01 made by EnCase or FTK Imager.
- The 95 minutes between configure's start and end in attempt 2 are not explained (attempt 1's configure took 6
  minutes; not checked whether the laptop slept).
- Since 19 Dec 2026 `tools-manifest.json` pins a second build of the same source by the same steps, the one made for
  Spoke-Generalmajor (same four sizes, other hashes). With it `tests\effigi\test-effigi-e01.ps1` passed 56 of 56
  checks on image files, and the four programs made and read back E01 and Ex01 on a LiberNT live CD (amd64, BIOS, VM).

## Rebuild checklist

1. Install MSYS2 and the packages above.
2. Sources are kept in `<ianitor-tools>\src\` (ntfs-3g tree, ddrescue tarball, gptfdisk tree); upstream links are above.
3. ntfsprogs: `<ianitor-tools>\scripts\build-ntfsprogs.sh` (MSYSTEM=MSYS). ddrescue and gptfdisk: by hand, as above.
4. Copy the executables and the DLLs into a new folder, test, then into `<ianitor-tools>\bin\`.
5. Run the smoke tests in `<ianitor-tools>\docs\USAGE.md` (file images only).
