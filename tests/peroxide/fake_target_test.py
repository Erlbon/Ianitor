r"""Aim the prototype engine at a FAKE offline Windows and preview every cleaner option. PREVIEW ONLY: nothing is
deleted. Reports every path the preview names that lies OUTSIDE the fake target (a leak = the engine would touch
the running system).
Usage: python -I fake_target_test.py <proto_dir>
"""
import os
import re
import subprocess
import sys


def touch(path, size=1024):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'wb') as f:
        f.write(b'x' * size)


def build_tree(t):
    u = os.path.join(t, 'Users', 'anna')
    files = [
        r'Users\anna\AppData\Local\Temp\junk1.tmp',
        r'Users\anna\AppData\Local\Temp\sub\junk2.tmp',
        r'Users\anna\AppData\Local\Google\Chrome\User Data\Default\Cache\Cache_Data\data_0',
        r'Users\anna\AppData\Local\Google\Chrome\User Data\Default\Code Cache\js\abc',
        r'Users\anna\AppData\Local\Microsoft\Edge\User Data\Default\Cache\Cache_Data\data_1',
        r'Users\anna\AppData\Roaming\Mozilla\Firefox\profiles.ini',
        r'Users\anna\AppData\Local\Mozilla\Firefox\Profiles\x.default\cache2\entries\E1',
        r'Users\anna\AppData\Local\Microsoft\Windows\Explorer\thumbcache_256.db',
        r'Users\anna\AppData\Local\Microsoft\Windows\WER\ReportArchive\r1\Report.wer',
        r'Users\anna\AppData\Local\CrashDumps\app.exe.123.dmp',
        r'Windows\Temp\wtemp.tmp',
        r'Windows\Prefetch\APP.EXE-1234.pf',
        r'Windows\Minidump\120126-1.dmp',
        r'Windows\MEMORY.DMP',
        r'Windows\setupact.log',
        r'Windows\Logs\CBS\CBS.log',
        r'Windows\SoftwareDistribution\Download\abc\update.cab',
        r'Windows\SoftwareDistribution\DataStore\DataStore.edb',
        r'Windows.old\Windows\notes.txt',
        r'$Recycle.Bin\S-1-5-21-1-2-3-1001\$RABC.txt',
        r'ProgramData\Microsoft\Windows\WER\ReportQueue\q1\Report.wer',
    ]
    for rel in files:
        touch(os.path.join(t, rel))
    for d in ['Program Files', 'Program Files (x86)', 'Users\\Public', 'Windows\\System32', 'Windows\\SysWOW64',
              'Users\\anna\\Documents', 'Users\\anna\\Music', 'Users\\anna\\Pictures', 'Users\\anna\\Videos',
              'Users\\anna\\AppData\\LocalLow']:
        os.makedirs(os.path.join(t, d), exist_ok=True)
    return u


def main():
    proto = os.path.abspath(sys.argv[1])
    t = os.path.join(proto, 'target', 'T')
    u = build_tree(t)
    env = dict(os.environ)
    env.update({
        'BLEACHBIT_TEST_OPTIONS_DIR': os.path.join(proto, 'options'),
        'USERPROFILE': u, 'HOMEDRIVE': t[:2], 'HOMEPATH': u[2:], 'HOME': u,
        'APPDATA': u + r'\AppData\Roaming', 'LOCALAPPDATA': u + r'\AppData\Local',
        'LocalAppDataLow': u + r'\AppData\LocalLow', 'TEMP': u + r'\AppData\Local\Temp',
        'TMP': u + r'\AppData\Local\Temp', 'USERNAME': 'anna',
        'documents': u + r'\Documents', 'music': u + r'\Music', 'pictures': u + r'\Pictures',
        'video': u + r'\Videos',
        'windir': t + r'\Windows', 'SystemRoot': t + r'\Windows', 'SystemDrive': t,
        'ProgramData': t + r'\ProgramData', 'ALLUSERSPROFILE': t + r'\ProgramData',
        'commonappdata': t + r'\ProgramData', 'PUBLIC': t + r'\Users\Public',
        'ProgramFiles': t + r'\Program Files', 'ProgramW6432': t + r'\Program Files',
        'ProgramFiles(x86)': t + r'\Program Files (x86)',
        'CommonProgramFiles': t + r'\Program Files\Common Files',
        'CommonProgramW6432': t + r'\Program Files\Common Files',
        'CommonProgramFiles(x86)': t + r'\Program Files (x86)\Common Files',
    })
    eng = os.path.join(proto, 'engine')
    py = os.path.join(eng, 'python.exe')
    app = os.path.join(eng, 'app', 'bleachbit.py')
    opts = subprocess.run([py, app, '--list-cleaners'], env=env, capture_output=True, text=True,
                          cwd=proto, timeout=300).stdout.split()
    # skip options that only matter for a running system or scan whole drives; preview is still harmless
    skip = {'system.empty_space', 'system.free_disk_space'}
    opts = [o for o in opts if o not in skip]
    r = subprocess.run([py, app, '--preview'] + opts, env=env, capture_output=True, text=True, cwd=proto,
                       timeout=900)
    out = r.stdout.splitlines()
    with open(os.path.join(proto, 'preview.txt'), 'w', encoding='utf-8') as f:
        f.write(r.stdout)
    with open(os.path.join(proto, 'preview.err'), 'w', encoding='utf-8') as f:
        f.write(r.stderr)
    inside, leaks, registry, other = [], [], [], []
    tl = t.lower()
    for ln in out:
        m = re.match(r'^(\w[\w ]*?)\s+(?:[\d.,]+\s?[kMGT]?B\s+)?([A-Za-z]:\\.*|HK\w+\\.*)$', ln.strip())
        if not m:
            other.append(ln)
            continue
        path = m.group(2)
        if path.upper().startswith('HK'):
            registry.append(ln)
        elif path.lower().startswith(tl):
            inside.append(ln)
        else:
            leaks.append(ln)
    print('options previewed:', len(opts), 'exit:', r.returncode)
    print('inside target:', len(inside), ' LEAKS outside:', len(leaks), ' registry lines:', len(registry))
    for ln in leaks[:40]:
        print('  LEAK', ln)
    print('--- inside (first 40)')
    for ln in inside[:40]:
        print('  ', ln.replace(t, 'T:'))
    print('--- other lines (first 15)')
    for ln in other[:15]:
        print('  ', ln)


if __name__ == '__main__':
    main()
