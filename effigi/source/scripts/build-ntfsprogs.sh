#!/bin/bash
# Build the ntfs-3g ntfsprogs for Windows with the MSYS (Cygwin-style) toolchain.
#
# Run from a normal Windows prompt (not from inside an MSYS2 shell):
#   set MSYSTEM=MSYS
#   C:\msys64\usr\bin\bash.exe -l <ianitor-tools>/scripts/build-ntfsprogs.sh SRC BUILD OUT
# or from Git Bash / the Claude Bash tool:
#   MSYSTEM=MSYS /c/msys64/usr/bin/bash.exe -l <ianitor-tools>/scripts/build-ntfsprogs.sh SRC BUILD OUT
#
#   SRC   ntfs-3g source tree that already has ./configure (e.g. <ianitor-tools>/src/ntfs-3g-ff38bd6-rawdev)
#   BUILD empty or new directory for the out-of-tree build (scratch space)
#   OUT   new directory that receives the 12 exes and their 3 msys DLLs
#
# Every workaround from <ianitor-tools>\docs\BUILD-NOTES.md is applied here, so the
# notes and this script must stay in step.
set -euo pipefail

if [ $# -ne 3 ]; then
	echo "usage: $0 SRC BUILD OUT" >&2
	exit 2
fi
SRC=$(cygpath -u "$1")
BUILD=$(cygpath -u "$2")
OUT=$(cygpath -u "$3")

if [ "$(gcc -dumpmachine)" != "x86_64-pc-cygwin" ] && [ "$(gcc -dumpmachine)" != "x86_64-pc-msys" ]; then
	echo "wrong toolchain ($(gcc -dumpmachine)): run with MSYSTEM=MSYS" >&2
	exit 1
fi
[ -x "$SRC/configure" ] || { echo "no configure in $SRC (run autoreconf -fi on a copy first)" >&2; exit 1; }
if [ -e "$OUT" ] && [ -n "$(ls -A "$OUT")" ]; then
	echo "$OUT exists and is not empty; give a new directory" >&2
	exit 1
fi
mkdir -p "$BUILD" "$OUT"
cd "$BUILD"

# A non-Windows --target keeps configure away from the stale libntfs-3g/win32_io.c backend.
"$SRC/configure" --target=x86_64-unknown-linux-gnu \
	--disable-ntfs-3g --disable-mount-helper --disable-mtab --disable-ldconfig \
	--disable-library --enable-static --disable-shared --disable-plugins \
	--without-uuid --without-hd --disable-crypto --enable-ntfsprogs > configure.log 2>&1

# windows.h is visible to the msys compiler, but ntfsprogs/utils.h then enables printf
# wrappers meant for native Windows builds, which break the build.
sed -i 's|^#define HAVE_WINDOWS_H 1$|/* #undef HAVE_WINDOWS_H */|' config.h
if grep -q '^#define HAVE_WINDOWS_H' config.h; then
	echo "could not disable HAVE_WINDOWS_H in config.h" >&2
	exit 1
fi

make -j"$(nproc)" LIBS=-lintl > make.log 2>&1 || { tail -30 make.log >&2; exit 1; }

for t in mkntfs ntfscat ntfsclone ntfscluster ntfscmp ntfscp ntfsfix ntfsinfo ntfslabel ntfsls ntfsresize ntfsundelete; do
	cp "ntfsprogs/$t.exe" "$OUT/"
done
for d in msys-2.0.dll msys-intl-8.dll msys-iconv-2.dll; do
	cp "/usr/bin/$d" "$OUT/"
done
echo "built into $OUT:"
ls "$OUT"
