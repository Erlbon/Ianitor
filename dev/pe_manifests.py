"""pe_manifests.py - print the embedded side-by-side manifest (RT_MANIFEST = 24) of every .exe/.dll in a folder.

Usage: python -I pe_manifests.py <program folder>
Standard library only; reads files as data, runs nothing. Flags every <dependentAssembly> name, which is what an
ADK WinPE may lack (Microsoft.Windows.Common-Controls 6.0 broke Midnight Commander, 29 Nov).
Also lists files that have an external <name>.manifest next to them.
"""
import os
import re
import struct
import sys


def sections_of(data, pe):
    nsec = struct.unpack_from("<H", data, pe + 6)[0]
    opt_size = struct.unpack_from("<H", data, pe + 20)[0]
    sec = pe + 24 + opt_size
    out = []
    for i in range(nsec):
        s = sec + i * 40
        vsize, va, rsize, raw = struct.unpack_from("<IIII", data, s + 8)
        out.append((va, vsize, raw, rsize))
    return out


def rva_to_off(sections, rva):
    for va, vsize, raw, rsize in sections:
        if va <= rva < va + max(vsize, rsize):
            return rva - va + raw
    return None


def manifests(path):
    with open(path, "rb") as f:
        data = f.read()
    if data[:2] != b"MZ":
        return None
    pe = struct.unpack_from("<I", data, 0x3C)[0]
    if data[pe:pe + 4] != b"PE\0\0":
        return None
    opt = pe + 24
    magic = struct.unpack_from("<H", data, opt)[0]
    dd = opt + (112 if magic == 0x20B else 96)
    res_rva = struct.unpack_from("<I", data, dd + 2 * 8)[0]
    if not res_rva:
        return []
    secs = sections_of(data, pe)
    base = rva_to_off(secs, res_rva)
    if base is None:
        return []

    def entries(off):
        named, ids = struct.unpack_from("<HH", data, off + 12)
        for i in range(named + ids):
            name, target = struct.unpack_from("<II", data, off + 16 + i * 8)
            yield name, target

    found = []
    for type_id, t1 in entries(base):
        if type_id != 24 or not (t1 & 0x80000000):
            continue
        for _rid, t2 in entries(base + (t1 & 0x7FFFFFFF)):
            if not (t2 & 0x80000000):
                continue
            for _lang, t3 in entries(base + (t2 & 0x7FFFFFFF)):
                d_rva, d_size = struct.unpack_from("<II", data, base + t3)[:2]
                d_off = rva_to_off(secs, d_rva)
                if d_off is not None:
                    found.append(data[d_off:d_off + d_size].decode("utf-8", "replace"))
    return found


def main():
    folder = sys.argv[1]
    for root, _dirs, names in os.walk(folder):
        for n in sorted(names):
            p = os.path.join(root, n)
            rel = os.path.relpath(p, folder)
            if n.lower().endswith(".manifest"):
                print(f"EXTERNAL  {rel}")
                continue
            try:
                ms = manifests(p)
            except (struct.error, OSError):
                continue
            if ms is None:
                continue
            if not ms:
                print(f"none      {rel}")
                continue
            for m in ms:
                deps = re.findall(r"<dependentAssembly>.*?name=\"([^\"]+)\".*?version=\"([^\"]+)\"", m, re.S)
                level = re.findall(r"level=['\"]([^'\"]+)", m)
                utf8 = "UTF-8" if "activeCodePage" in m and "UTF-8" in m else ""
                dep_txt = "; ".join(f"{a} {b}" for a, b in deps) or "no dependentAssembly"
                flag = "DEPENDS " if deps else "ok      "
                print(f"{flag}  {rel}: {dep_txt}; level={','.join(level) or '-'} {utf8}")


if __name__ == "__main__":
    main()
