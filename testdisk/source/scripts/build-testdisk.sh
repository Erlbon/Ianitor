#!/bin/bash
# Build TestDisk and PhotoRec for Windows with the MSYS (Cygwin-style) toolchain, from pinned source.
# The TestDisk source is upstream's git code at commit 83b464b (26 Dec 2026, version 7.3-WIP).
#
# Run from Git Bash / the Claude Bash tool:
#   MSYSTEM=MSYS /c/msys64/usr/bin/bash.exe -l <repo>/testdisk/source/scripts/build-testdisk.sh ARCHIVES BUILD OUT
# or from a Windows prompt:
#   set MSYSTEM=MSYS
#   C:\msys64\usr\bin\bash.exe -l <repo>/testdisk/source/scripts/build-testdisk.sh ARCHIVES BUILD OUT
#
#   ARCHIVES folder with the four pinned source archives (names and SHA-256 below)
#   BUILD    new or empty folder for the build (scratch space)
#   OUT      new folder that receives testdisk_win.exe, photorec_win.exe, fidentify_win.exe, the MSYS2 DLLs they
#            need and the terminfo entry 63/cygwin
#
# Why the MSYS toolchain (x86_64-pc-msys, a Cygwin fork) and not MinGW: TestDisk-I names disks /dev/sda, /dev/sdb ...
# the way CGSecurity's own Cygwin build does, and the MSYS runtime is the one Effigi's tools already ship.
#
# Libraries, each chosen on purpose (BUILD-NOTES.md says why):
#   ntfs-3g    our pinned tree (the one Effigi ships), static: NTFS file listing and undelete
#   e2fsprogs  1.47.4, static libext2fs + libcom_err + libuuid: ext2/3/4 listing, and real GUIDs when TestDisk
#              writes a GPT entry (CGSecurity's Cygwin build has no uuid library)
#   libjpeg-turbo 3.2.2, static, no SIMD: PhotoRec checks recovered JPEGs
#   ncurses, zlib, libiconv: MSYS2's own packages, linked as DLLs
#   libewf: left out (E01 forensic images; not needed on a rescue stick)
#   Qt (QPhotoRec): not built here; it needs the MinGW toolchain
#
# Our patches (../patches/*.patch, in name order) are applied to the TestDisk source with patch -p1:
#   photorec-image-min.patch    upstream PR 214 by AIVensk: minimum picture width, height, pixels and bytes for
#                               JPG and PNG (options,image_min_width,N,...). All 0 by default, so nothing changes.
#   photorec-status-file.patch  PhotoRec writes a status line to the file PHOTOREC_STATUS_FILE names, and stops
#                               when <file>.stop appears (for PhotoRec-I). Nothing changes without the variable.
#   testdisk-01-gpt-phantoms.patch    (1451) no phantom NTFS finds on GPT; backup boot sectors in the disk's sector size
#   testdisk-02-gpt-quick-1mib.patch  (1456) Quick Search on GPT steps 1 MiB, plus each table partition's last sector
#                                     and the GPT's last usable sector (backup boot sectors); Deeper still every sector
#   testdisk-03-status-command.patch  (1452) /cmd status,N,S sets a found partition's status before write
#   testdisk-04-status-file.patch     (1454) TESTDISK_STATUS_FILE: a status line during the search, <file>.stop stops it
#   testdisk-05-repairmft-cmd.patch   (1457) /cmd repairmft logs the repair it would make; noconfirm,repairmft makes it
#   testdisk-06-gpt-boot-menu.patch   (1564A) /cmd reaches the NTFS boot sector menu on GPT: boot,rebuildbs,list / ...,write
#   testdisk-07-copy-chosen.patch     (1557B) /cmd copychosen, undeletechosen: copy the paths in TESTDISK_COPY_LIST to
#                                     TESTDISK_COPY_DEST
#   testdisk-08-copy-stays-in-folder.patch    a name such as "..\x" cannot lead a copy out of the chosen folder
#   testdisk-09-long-image-path.patch the disk line in the log keeps its geometry when the path of an image is long
#
# A newer upstream commit: put its GitHub archive in ARCHIVES and set TD_ARCHIVE to its name and TD_SHA256 to its
# SHA-256 (or change the two defaults below). A git snapshot (no ./configure in it) gets autoreconf -fi first.
#
# Every workaround in BUILD-NOTES.md is applied here, so the notes and this script must stay in step.
set -euo pipefail
PATCHES=$(cd "$(dirname "$0")/../patches" && pwd)

if [ $# -ne 3 ]; then
	echo "usage: $0 ARCHIVES BUILD OUT" >&2
	exit 2
fi
ARCH=$(cygpath -u "$1")
BUILD=$(cygpath -u "$2")
OUT=$(cygpath -u "$3")

case "$(gcc -dumpmachine)" in
	x86_64-pc-msys|x86_64-pc-cygwin) ;;
	*) echo "wrong toolchain ($(gcc -dumpmachine)): run with MSYSTEM=MSYS" >&2; exit 1 ;;
esac
for d in "$BUILD" "$OUT"; do
	if [ -e "$d" ] && [ -n "$(ls -A "$d")" ]; then
		echo "$d exists and is not empty; give a new folder" >&2
		exit 1
	fi
done

# The pinned source (SHA-256). testdisk: GitHub's archive of commit 83b464bba51cbe6b8737494e53361926cbde3abf
# (https://codeload.github.com/cgsecurity/testdisk/tar.gz/<commit>, saved as testdisk-83b464b.tar.gz; our own sum, as
# there is no published one for a commit). e2fsprogs: kernel.org's sha256sums.asc. libjpeg-turbo: the sum in MSYS2's
# mingw-w64-libjpeg-turbo PKGBUILD. ntfs-3g: Effigi's pin.
TD_ARCHIVE=${TD_ARCHIVE:-testdisk-83b464b.tar.gz}
TD_SHA256=${TD_SHA256:-41f706c206f907afca5374942de474b0ecf8483c714ca8349486248b4eb8da87}
PINS="$TD_SHA256  $TD_ARCHIVE
fd5bf388cbdbe006a3d3b318d983b2948382440acc85a87f1e7d108653e8db0b  e2fsprogs-1.47.4.tar.xz
6d47c2b56790451c118a7a5d6a905c7a0f0ca51ba7adeaf5321f576d95ed385a  libjpeg-turbo-3.2.2.tar.gz
07c747a5b0b38582af77f9ab13ffd3c9c8b448a24c884ff87d12531407a00d2e  ntfs-3g-54f904c-rawdev.tar.gz"
(cd "$ARCH" && echo "$PINS" | sha256sum -c --quiet -) || { echo "a source archive is missing or does not match its pin" >&2; exit 1; }

mkdir -p "$BUILD" "$OUT"
DEPS="$BUILD/deps"
mkdir -p "$BUILD/src" "$DEPS"
cd "$BUILD/src"
mkdir testdisk && tar -xaf "$ARCH/$TD_ARCHIVE" -C testdisk --strip-components=1
echo "patches ..."
for p in "$PATCHES"/*.patch; do
	echo "  $(basename "$p")"
	patch -p1 -d testdisk --forward --batch < "$p" > "$BUILD/patch-$(basename "$p").log" 2>&1 ||
		{ echo "$(basename "$p") does not apply:" >&2; cat "$BUILD/patch-$(basename "$p").log" >&2; exit 1; }
done
if [ ! -x testdisk/configure ]; then
	echo "autoreconf (git snapshot) ..."
	(cd testdisk && autoreconf -fi) > "$BUILD/autoreconf.log" 2>&1 || { echo "autoreconf failed:" >&2; tail -40 "$BUILD/autoreconf.log" >&2; exit 1; }
fi
# RELEASE-NOTES is a symlink to a file later in the archive, which MSYS tar cannot make; not needed for the build
tar -xJf "$ARCH/e2fsprogs-1.47.4.tar.xz" --exclude=e2fsprogs-1.47.4/RELEASE-NOTES
tar -xzf "$ARCH/libjpeg-turbo-3.2.2.tar.gz"
mkdir ntfs-3g && tar -xzf "$ARCH/ntfs-3g-54f904c-rawdev.tar.gz" -C ntfs-3g --strip-components=1
NJ=$(nproc)
LOG="$BUILD/logs"
mkdir -p "$LOG"
fail() { echo "$1 failed; the end of $2:" >&2; tail -40 "$2" >&2; exit 1; }

# --- libjpeg-turbo: static, no SIMD (no nasm), no TurboJPEG API ----------------------------------------------------
echo "libjpeg-turbo ..."
mkdir -p "$BUILD/b-jpeg" && cd "$BUILD/b-jpeg"
cmake -G "Unix Makefiles" "$BUILD/src/libjpeg-turbo-3.2.2" -DCMAKE_BUILD_TYPE=Release \
	-DCMAKE_INSTALL_PREFIX="$DEPS" -DCMAKE_INSTALL_LIBDIR=lib -DENABLE_SHARED=OFF -DENABLE_STATIC=ON \
	-DWITH_SIMD=OFF -DWITH_TURBOJPEG=OFF -DWITH_TOOLS=OFF -DWITH_TESTS=OFF > "$LOG/jpeg.log" 2>&1 || fail "libjpeg-turbo configure" "$LOG/jpeg.log"
make -j"$NJ" install >> "$LOG/jpeg.log" 2>&1 || fail "libjpeg-turbo build" "$LOG/jpeg.log"

# --- e2fsprogs: only the libraries TestDisk links (ext2fs, com_err, uuid), static ---------------------------------
# lib/ext2fs/getsize.c takes its Windows branch under __CYGWIN__ and calls _get_osfhandle without <io.h>: forced in.
echo "e2fsprogs ..."
mkdir -p "$BUILD/b-e2fs" && cd "$BUILD/b-e2fs"
"$BUILD/src/e2fsprogs-1.47.4/configure" --prefix="$DEPS" --disable-nls --disable-elf-shlibs --disable-bsd-shlibs \
	--enable-libuuid --enable-libblkid --disable-uuidd --disable-fsck --disable-e2initrd-helper --disable-defrag \
	--disable-debugfs --disable-imager --disable-resizer --disable-fuse2fs --disable-tdb --without-libarchive \
	CFLAGS="-O2 -include io.h" > "$LOG/e2fs.log" 2>&1 || fail "e2fsprogs configure" "$LOG/e2fs.log"
make -j"$NJ" libs >> "$LOG/e2fs.log" 2>&1 || fail "e2fsprogs build" "$LOG/e2fs.log"
make install-libs >> "$LOG/e2fs.log" 2>&1 || fail "e2fsprogs install" "$LOG/e2fs.log"

# --- libntfs-3g: static library and headers from our pinned tree --------------------------------------------------
echo "ntfs-3g ..."
mkdir -p "$BUILD/b-ntfs" && cd "$BUILD/b-ntfs"
# A non-Windows --target keeps configure away from the stale libntfs-3g/win32_io.c backend (as for Effigi).
"$BUILD/src/ntfs-3g/configure" --prefix="$DEPS" --target=x86_64-unknown-linux-gnu \
	--disable-ntfs-3g --disable-ntfsprogs --disable-mount-helper --disable-mtab --disable-ldconfig \
	--enable-library --enable-static --disable-shared --disable-plugins \
	--without-uuid --without-hd --disable-crypto > "$LOG/ntfs.log" 2>&1 || fail "ntfs-3g configure" "$LOG/ntfs.log"
sed -i 's|^#define HAVE_WINDOWS_H 1$|/* #undef HAVE_WINDOWS_H */|' config.h
make -j"$NJ" -C include >> "$LOG/ntfs.log" 2>&1 || fail "ntfs-3g headers" "$LOG/ntfs.log"
make -j"$NJ" -C libntfs-3g >> "$LOG/ntfs.log" 2>&1 || fail "ntfs-3g build" "$LOG/ntfs.log"
make -C include install >> "$LOG/ntfs.log" 2>&1 || fail "ntfs-3g install headers" "$LOG/ntfs.log"
# rootlibdir = libdir: the install hook would otherwise move a (non-existent) .so to /lib and fail
make -C libntfs-3g install rootlibdir="$DEPS/lib" >> "$LOG/ntfs.log" 2>&1 || fail "ntfs-3g install" "$LOG/ntfs.log"

# --- TestDisk / PhotoRec ------------------------------------------------------------------------------------------
echo "testdisk ..."
mkdir -p "$BUILD/b-td" && cd "$BUILD/b-td"
"$BUILD/src/testdisk/configure" --disable-qt --without-ewf --without-reiserfs --without-ntfs \
	--with-ntfs3g-includes="$DEPS/include" --with-ntfs3g-lib="$DEPS/lib" \
	--with-ext2fs-includes="$DEPS/include" --with-ext2fs-lib="$DEPS/lib" \
	--with-com_err-includes="$DEPS/include" --with-com_err-lib="$DEPS/lib" \
	--with-jpeg-includes="$DEPS/include" --with-jpeg-lib="$DEPS/lib" \
	CPPFLAGS="-I$DEPS/include" LDFLAGS="-L$DEPS/lib -static-libgcc" \
	> "$LOG/td.log" 2>&1 || fail "testdisk configure" "$LOG/td.log"
# libiconv as a DLL: upstream's configure (gettext's AM_ICONV, since Aug 2026) does not know an MSYS host's import
# libraries and writes MSYS2's static /usr/lib/libiconv.a into the link lines, which put libiconv inside our exes
# (+1 MB each, LGPL code linked in). Link msys-iconv-2.dll instead: the DLL Effigi ships, with its source.
if grep -q '/usr/lib/libiconv\.a' src/Makefile; then
	sed -i 's|/usr/lib/libiconv\.a|-liconv|g' src/Makefile
fi
make -j"$NJ" >> "$LOG/td.log" 2>&1 || fail "testdisk build" "$LOG/td.log"
# without uuid_generate, new GPT entries and headers would get a zero GUID, with no error
grep -q '^#define HAVE_UUID_GENERATE 1' config.h || { echo "testdisk was configured without uuid_generate" >&2; exit 1; }
# the exes must load msys-iconv-2.dll, not carry libiconv inside
# (objdump's output into a variable first: with pipefail, grep -q closing the pipe early would fail the line)
IMPORTS=$(objdump -p src/photorec.exe)
case "$IMPORTS" in
	*msys-iconv-2.dll*) ;;
	*) echo "photorec.exe does not use msys-iconv-2.dll" >&2; exit 1 ;;
esac

for p in testdisk photorec fidentify; do
	cp "src/$p.exe" "$OUT/${p}_win.exe"
	strip "$OUT/${p}_win.exe"
done
mkdir -p "$OUT/63"
cp /usr/share/terminfo/63/cygwin "$OUT/63/cygwin"

# The DLLs: whatever the exes import from /usr/bin, nothing else.
for e in "$OUT"/*.exe; do
	objdump -p "$e" | sed -n 's/^.*DLL Name: \(msys-.*\.dll\)$/\1/p'
done | sort -u > "$BUILD/dlls.txt"
while read -r d; do cp "/usr/bin/$d" "$OUT/"; done < "$BUILD/dlls.txt"
# a DLL's own imports (msys-intl needs msys-iconv, and so on), one more round
for d in $(cat "$BUILD/dlls.txt"); do objdump -p "/usr/bin/$d" | sed -n 's/^.*DLL Name: \(msys-.*\.dll\)$/\1/p'; done | sort -u |
	while read -r d; do [ -e "$OUT/$d" ] || cp "/usr/bin/$d" "$OUT/"; done

grep -E '^(#define (HAVE_LIB|HAVE_UUID|HAVE_EXT2FS|HAVE_NTFS|HAVE_JPEG|HAVE_ZLIB|HAVE_ICONV))' "$BUILD/b-td/config.h" > "$BUILD/features.txt" || true
echo "built into $OUT:"
ls -l "$OUT"
cat "$BUILD/features.txt"
