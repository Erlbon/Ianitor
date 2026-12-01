"""Read a Windows minidump without a debugger: exception record, module list, and per thread the modules whose
addresses appear on its stack (top first) - a crude stack view. Usage: python -I read_dump.py <file.dmp> [thread-id]"""
import struct
import sys


def u32(b, o):
    return struct.unpack_from('<I', b, o)[0]


def u64(b, o):
    return struct.unpack_from('<Q', b, o)[0]


def read_str(b, rva):
    n = u32(b, rva)
    return b[rva + 4:rva + 4 + n].decode('utf-16-le', 'replace')


def main():
    path = sys.argv[1]
    want_tid = int(sys.argv[2]) if len(sys.argv) > 2 else None
    b = open(path, 'rb').read()
    if b[:4] != b'MDMP':
        print('not a minidump')
        return
    nstreams, dir_rva = u32(b, 8), u32(b, 12)
    streams = {}
    for i in range(nstreams):
        o = dir_rva + i * 12
        st, size, rva = u32(b, o), u32(b, o + 4), u32(b, o + 8)
        streams.setdefault(st, []).append((size, rva))
    print('streams:', sorted(streams))

    # modules (stream 4)
    mods = []
    if 4 in streams:
        size, rva = streams[4][0]
        n = u32(b, rva)
        for i in range(n):
            o = rva + 4 + i * 108
            base, msize = u64(b, o), u32(b, o + 8)
            name = read_str(b, u32(b, o + 20))
            mods.append((base, base + msize, name.split(chr(92))[-1]))
    mods.sort()
    print('modules:', len(mods))

    def mod_of(addr):
        for lo, hi, name in mods:
            if lo <= addr < hi:
                return name, addr - lo
        return None, 0

    # memory ranges (stream 9 = Memory64List, 5 = MemoryList) to read stacks
    ranges = []
    if 9 in streams:
        size, rva = streams[9][0]
        n, base_rva = u64(b, rva), u64(b, rva + 8)
        cur = base_rva
        for i in range(n):
            start, dsize = u64(b, rva + 16 + i * 16), u64(b, rva + 24 + i * 16)
            ranges.append((start, dsize, cur))
            cur += dsize
    if 5 in streams:
        size, rva = streams[5][0]
        n = u32(b, rva)
        for i in range(n):
            o = rva + 4 + i * 16
            start, dsize, drva = u64(b, o), u32(b, o + 8), u32(b, o + 12)
            ranges.append((start, dsize, drva))

    def read_mem(addr, n):
        for start, dsize, frva in ranges:
            if start <= addr and addr + n <= start + dsize:
                o = frva + (addr - start)
                return b[o:o + n]
        return None

    # exception (stream 6)
    exc_tid = None
    if 6 in streams:
        size, rva = streams[6][0]
        exc_tid = u32(b, rva)
        er = rva + 8
        code, flags, addr = u32(b, er), u32(b, er + 4), u64(b, er + 16)
        nparams = u32(b, er + 24)
        params = [u64(b, er + 32 + 8 * k) for k in range(min(nparams, 4))]
        m, off = mod_of(addr)
        print('EXCEPTION thread %d code 0x%08X flags %d at 0x%X (%s+0x%X) params %s' % (
            exc_tid, code, flags, addr, m, off, [hex(p) for p in params]))
    else:
        print('no exception stream')

    # threads (stream 3) with a stack scan
    if 3 in streams:
        size, rva = streams[3][0]
        n = u32(b, rva)
        print('threads:', n)
        for i in range(n):
            o = rva + 4 + i * 48
            tid = u32(b, o)
            stack_start, stack_size, stack_rva = u64(b, o + 24), u32(b, o + 32), u32(b, o + 36)
            if want_tid is not None and tid != want_tid:
                continue
            if want_tid is None and exc_tid is not None and tid != exc_tid and i > 0:
                pass
            ctx_size, ctx_rva = u32(b, o + 40), u32(b, o + 44)
            rip = u64(b, ctx_rva + 0xF8) if ctx_size >= 0x100 else 0
            rsp = u64(b, ctx_rva + 0x98) if ctx_size >= 0x100 else 0
            m, off = mod_of(rip)
            print('=== thread %d rip 0x%X (%s+0x%X) rsp 0x%X' % (tid, rip, m, off, rsp))
            data = read_mem(stack_start, stack_size) or b[stack_rva:stack_rva + stack_size]
            if rsp and stack_start <= rsp < stack_start + stack_size:
                data = data[rsp - stack_start:]
            hits = []
            for k in range(0, len(data) - 7, 8):
                v = u64(data, k)
                m, off = mod_of(v)
                if m:
                    hits.append('%s+0x%X' % (m, off))
            tag = ' (EXCEPTION THREAD)' if tid == exc_tid else ''
            limit = 60 if (tid == exc_tid or want_tid is not None or i == 0) else 12
            print('--- thread %d%s, stack %d bytes, %d module hits; first %d:' % (tid, tag, stack_size, len(hits), limit))
            for h in hits[:limit]:
                print('   ', h)


if __name__ == '__main__':
    main()
