r"""1593 (P6): a file another process holds open must be SKIPPED on an offline target, never booked with
MoveFileExW(DELAY_UNTIL_REBOOT) (that would book it in the PE, not in the offline Windows).
Runs the real peroxide.py child inside the prototype engine on a fake target in a temp folder; the locked file
sits in $Recycle.Bin and is held open with share mode 0. A probe replaces kernel32.MoveFileExW, so nothing is ever
really scheduled, and the test fails if the probe is called.
Usage: python -I tests\peroxide\locked_file_test.py <engine_dir> [peroxide.py to test]     exit 0 = passed (also when there is no engine/Windows: SKIP)
"""
import ctypes
import json
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, '..', '..', 'peroxide', 'peroxide.py')

# runs in the engine's Python: the real child, plus a probe on kernel32.MoveFileExW
DRIVER = r'''
import importlib.util, json, os, sys
spec = importlib.util.spec_from_file_location('px', sys.argv[1])
px = importlib.util.module_from_spec(spec)
spec.loader.exec_module(px)
import ctypes
calls = []
def probe(*a):
    calls.append(str(a[0]))
    return 1
ctypes.windll.kernel32.MoveFileExW = probe
target, work = sys.argv[2], sys.argv[3]
profile = os.path.join(target, 'Users', 'anna')
os.environ.update(px.target_env(target, profile))
os.environ['BLEACHBIT_TEST_OPTIONS_DIR'] = os.path.join(work, 'options')
os.makedirs(os.environ['BLEACHBIT_TEST_OPTIONS_DIR'], exist_ok=True)
px.child([target, 'clean', 'peroxide.recycle_bin', os.path.join(work, 'items.tsv')])
sys.stdout.write(json.dumps({'movefileex_calls': calls}) + '\n')
'''


def hold_open(path):
    """Open path with share mode 0 so a delete fails with error 32 (sharing violation)."""
    k32 = ctypes.WinDLL('kernel32', use_last_error=True)
    k32.CreateFileW.restype = ctypes.c_void_p
    k32.CreateFileW.argtypes = [ctypes.c_wchar_p, ctypes.c_uint32, ctypes.c_uint32, ctypes.c_void_p,
                                ctypes.c_uint32, ctypes.c_uint32, ctypes.c_void_p]
    k32.CloseHandle.argtypes = [ctypes.c_void_p]
    h = k32.CreateFileW(path, 0x80000000, 0, None, 3, 0x80, None)   # GENERIC_READ, no share, OPEN_EXISTING
    if h in (None, ctypes.c_void_p(-1).value):
        raise OSError('could not hold %s open' % path)
    return k32, h


def main():
    if os.name != 'nt' or len(sys.argv) < 2 or not os.path.isfile(os.path.join(sys.argv[1], 'python.exe')):
        print('SKIP  needs Windows and the prototype engine folder as argument')
        return 0
    engine = os.path.abspath(sys.argv[1])
    src = os.path.abspath(sys.argv[2]) if len(sys.argv) > 2 else os.path.abspath(SRC)   # 2nd arg: test an older copy
    fails = 0
    with tempfile.TemporaryDirectory(prefix='px-locked-') as tmp:
        t = os.path.join(tmp, 'T')
        rb = os.path.join(t, '$Recycle.Bin', 'S-1-5-21-1-2-3-1001')
        os.makedirs(rb)
        os.makedirs(os.path.join(t, 'Users', 'anna'))
        locked = os.path.join(rb, '$RLOCKED.bin')
        free = os.path.join(rb, '$RFREE.bin')
        for p in (locked, free):
            with open(p, 'wb') as f:
                f.write(b'x' * 4096)
        driver = os.path.join(tmp, 'driver.py')
        with open(driver, 'w', encoding='utf-8') as f:
            f.write(DRIVER)
        work = os.path.join(tmp, 'work')
        os.makedirs(work)
        k32, h = hold_open(locked)
        try:
            r = subprocess.run([os.path.join(engine, 'python.exe'), '-I', driver, src, t, work],
                               capture_output=True, text=True, cwd=work)
        finally:
            k32.CloseHandle(h)
        info = {}
        for ln in r.stdout.splitlines():
            if ln.startswith('{'):
                info.update(json.loads(ln))
        rows = {}
        tsv = os.path.join(work, 'items.tsv')
        if os.path.exists(tsv):
            with open(tsv, encoding='utf-8') as f:
                for ln in f:
                    parts = ln.rstrip('\n').split('\t')
                    if len(parts) >= 5:
                        rows[os.path.basename(parts[4])] = parts
        norm = os.path.normcase
        lrow = rows.get('$RLOCKED.bin')
        frow = rows.get('$RFREE.bin')
        checks = [
            ('the child ran', r.returncode == 0 and 'skipped' in info),
            ('MoveFileExW was never called', info.get('movefileex_calls') == []),
            ('the locked file is reported as skipped', [norm(p) for p in info.get('skipped', [])] == [norm(locked)]),
            ('the locked file is still there', os.path.exists(locked)),
            ('the free file was deleted', not os.path.exists(free)),
            ('locked row counts 0 bytes and 0 files', lrow is not None and lrow[1] == '0' and lrow[2] == '0'),
            ('free row counts 1 file', frow is not None and frow[2] == '1'),
        ]
        if r.returncode != 0:
            print(r.stderr[-1500:])
    for what, ok in checks:
        print(('PASS  ' if ok else 'FAIL  ') + what)
        if not ok:
            fails += 1
    if fails:
        print('%d check(s) FAILED' % fails)
        return 1
    print('locked-file test passed')
    return 0


if __name__ == '__main__':
    sys.exit(main())
