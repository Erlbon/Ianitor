"""Minimal read-only reader for offline registry hives (regf). Main thread, 1 Dec 2026.

Usage: python -I regdump.py <hive file> <key path> [<key path> ...]
Key paths are relative to the hive root, with backslashes, e.g. ControlSet001\\Services\\mpssvc
Prints the key's values and the names of its subkeys. Never writes anything.
"""
import struct
import sys

REG_TYPES = {0: 'NONE', 1: 'SZ', 2: 'EXPAND_SZ', 3: 'BINARY', 4: 'DWORD', 7: 'MULTI_SZ', 11: 'QWORD'}


class Hive:
    def __init__(self, path):
        with open(path, 'rb') as f:
            self.d = f.read()
        if self.d[:4] != b'regf':
            raise ValueError('not a regf hive')
        self.root = struct.unpack_from('<I', self.d, 0x24)[0]

    def cell(self, off):
        p = 0x1000 + off
        size = struct.unpack_from('<i', self.d, p)[0]
        return p + 4, abs(size) - 4

    def nk(self, off):
        p, _ = self.cell(off)
        if self.d[p:p + 2] != b'nk':
            raise ValueError('expected nk at %x' % off)
        flags = struct.unpack_from('<H', self.d, p + 2)[0]
        n_sub = struct.unpack_from('<I', self.d, p + 0x14)[0]
        sub_list = struct.unpack_from('<I', self.d, p + 0x1C)[0]
        n_val = struct.unpack_from('<I', self.d, p + 0x24)[0]
        val_list = struct.unpack_from('<I', self.d, p + 0x28)[0]
        name_len = struct.unpack_from('<H', self.d, p + 0x48)[0]
        raw = self.d[p + 0x4C:p + 0x4C + name_len]
        name = raw.decode('latin-1') if flags & 0x20 else raw.decode('utf-16-le')
        return {'name': name, 'n_sub': n_sub, 'sub_list': sub_list, 'n_val': n_val, 'val_list': val_list}

    def subkeys(self, k):
        out = []
        if k['n_sub'] == 0 or k['sub_list'] == 0xFFFFFFFF:
            return out
        self._walk_list(k['sub_list'], out)
        return out

    def _walk_list(self, off, out):
        p, _ = self.cell(off)
        sig = self.d[p:p + 2]
        n = struct.unpack_from('<H', self.d, p + 2)[0]
        if sig in (b'lf', b'lh'):
            for i in range(n):
                out.append(self.nk(struct.unpack_from('<I', self.d, p + 4 + i * 8)[0]))
        elif sig == b'li':
            for i in range(n):
                out.append(self.nk(struct.unpack_from('<I', self.d, p + 4 + i * 4)[0]))
        elif sig == b'ri':
            for i in range(n):
                self._walk_list(struct.unpack_from('<I', self.d, p + 4 + i * 4)[0], out)

    def values(self, k):
        out = []
        if k['n_val'] == 0 or k['val_list'] == 0xFFFFFFFF:
            return out
        lp, _ = self.cell(k['val_list'])
        for i in range(k['n_val']):
            vp, _ = self.cell(struct.unpack_from('<I', self.d, lp + i * 4)[0])
            if self.d[vp:vp + 2] != b'vk':
                continue
            nlen, dlen, doff, vtype, vflags = struct.unpack_from('<HIIIH', self.d, vp + 2)
            raw = self.d[vp + 0x14:vp + 0x14 + nlen]
            name = (raw.decode('latin-1') if vflags & 1 else raw.decode('utf-16-le')) or '(default)'
            if dlen & 0x80000000:
                data = struct.pack('<I', doff)[:dlen & 0x7FFFFFFF]
            else:
                dp, dsz = self.cell(doff)
                data = self.d[dp:dp + min(dlen, dsz)]
            out.append((name, vtype, data))
        return out

    def open(self, path):
        k = self.nk(self.root)
        for part in [x for x in path.split('\\') if x]:
            nxt = [s for s in self.subkeys(k) if s['name'].lower() == part.lower()]
            if not nxt:
                return None
            k = nxt[0]
        return k


def show(vtype, data):
    if vtype in (1, 2):
        return data.decode('utf-16-le', 'replace').rstrip('\x00')
    if vtype == 7:
        return ' | '.join(x for x in data.decode('utf-16-le', 'replace').split('\x00') if x)
    if vtype == 4 and len(data) >= 4:
        return '0x%x' % struct.unpack_from('<I', data)[0]
    return data[:32].hex()


def main():
    h = Hive(sys.argv[1])
    for path in sys.argv[2:]:
        k = h.open(path)
        print('[%s]' % path)
        if k is None:
            print('   (no such key)')
            continue
        for name, vtype, data in h.values(k):
            print('   %s (%s) = %s' % (name, REG_TYPES.get(vtype, vtype), show(vtype, data)))
        subs = [s['name'] for s in h.subkeys(k)]
        if subs:
            print('   subkeys: ' + ', '.join(subs[:40]) + (' ...' if len(subs) > 40 else ''))


if __name__ == '__main__':
    main()
