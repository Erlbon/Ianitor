#!/bin/bash
# Make the stick's TestDisk folder from our build (build-testdisk.sh's OUT folder).
#
#   MSYSTEM=MSYS /c/msys64/usr/bin/bash.exe -l <repo>/testdisk/source/scripts/assemble-testdisk.sh BUILT EFFIGI REPO DEST
#
#   BUILT    build-testdisk.sh's OUT folder
#   EFFIGI   Effigi's local tools folder (bin\ and licenses\): the MSYS2 runtime DLLs Effigi ships
#            (msys-2.0.dll 3.6.12-1, msys-iconv-2.dll 1.19.1-1, msys-intl-8.dll 0.22.5-1, if the build needs them;
#            TestDisk needs no msys-intl) and their licence texts.
#            Their source is already pinned in the manifest, so TestDisk uses the very same files, not the ones the
#            build machine happens to have. Checked against the SHA-256 below.
#   REPO     the Ianitor repo (for testdisk\licenses)
#   DEST     new folder: what goes to X:\Program Files\TestDisk
set -euo pipefail
if [ $# -ne 4 ]; then
	echo "usage: $0 BUILT EFFIGI REPO DEST" >&2
	exit 2
fi
BUILT=$(cygpath -u "$1")
EF=$(cygpath -u "$2")
REPO=$(cygpath -u "$3")
DEST=$(cygpath -u "$4")
if [ -e "$DEST" ] && [ -n "$(ls -A "$DEST")" ]; then
	echo "$DEST exists and is not empty; give a new folder" >&2
	exit 1
fi
PINS="d5983eccf5ac3340bc35774f68e576ea1735eb01e7a7578d9bfb30e8b065a5e2  bin/msys-2.0.dll
26245bdadc04ef282ec7f64a434cb0390a1965da9c2e329cad546926c0510e36  bin/msys-iconv-2.dll
50f7de0c712d867ddca2c9eb8562ca6ee2d69e120e798ec6126ad29dd1ed5402  bin/msys-intl-8.dll
e3a994d82e644b03a792a930f574002658412f62407f5fee083f2555c5f23118  licenses/msys2-runtime-LGPLv3.txt
32434afcc8666ba060e111d715bfdb6c2d5dd8a35fa4d3ab8ad67d8f850d2f2b  licenses/libiconv-gettext-LGPLv2.1.txt
7b68cf0b207372601942d7f35b10217e218fe449c0c8bbac20533aa0b0594646  licenses/ntfs-3g-LGPL.txt"
(cd "$EF" && echo "$PINS" | sha256sum -c --quiet -) || { echo "Effigi's runtime files are missing or changed" >&2; exit 1; }

mkdir -p "$DEST/licenses"
cp "$BUILT"/*.exe "$DEST/"
cp -r "$BUILT/63" "$DEST/"
# every msys DLL the build put beside the exes; the three whose source Effigi pins come from EFFIGI instead
for d in "$BUILT"/msys-*.dll; do
	n=$(basename "$d")
	case "$n" in
		msys-2.0.dll|msys-iconv-2.dll|msys-intl-8.dll) cp "$EF/bin/$n" "$DEST/" ;;
		*) cp "$d" "$DEST/" ;;
	esac
done
# everything an exe or DLL imports must be there
missing=$(for d in "$DEST"/msys-*.dll "$DEST"/*.exe; do
	objdump -p "$d" | sed -n 's/^.*DLL Name: \(msys-.*\.dll\)$/\1/p'
done | sort -u | while read -r n; do [ -e "$DEST/$n" ] || echo "$n"; done)
if [ -n "$missing" ]; then
	echo "imported but not there: $missing" >&2
	exit 1
fi
cp "$REPO"/testdisk/licenses/* "$DEST/licenses/"
for f in msys2-runtime-LGPLv3.txt libiconv-gettext-LGPLv2.1.txt ntfs-3g-LGPL.txt; do cp "$EF/licenses/$f" "$DEST/licenses/"; done
echo "assembled $DEST:"
ls -l "$DEST"
