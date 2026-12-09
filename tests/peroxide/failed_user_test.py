r"""283: a user whose per-profile child crashes must be NAMED in the result (failed_users), and item errors are
counted apart from it (item_errors). No BleachBit needed: the child processes are faked.
Usage: python -I tests\peroxide\failed_user_test.py      exit 0 = passed
"""
import importlib.util
import json
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, '..', '..', 'peroxide', 'peroxide.py')


def load():
    spec = importlib.util.spec_from_file_location('peroxide_under_test', SRC)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def main():
    px = load()

    def fake_run(cmd, env=None, capture_output=True, text=True, cwd=None):
        tsv = cmd[-1]
        if env['USERPROFILE'].endswith('bad'):
            return subprocess.CompletedProcess(cmd, 3, '', 'Traceback: something broke\n')
        with open(tsv, 'w', encoding='utf-8') as f:
            f.write('system.tmp\t1000\t1\tDelete\t' + env['USERPROFILE'] + '\\AppData\\Local\\Temp\\a.tmp\n')
            # 2441: a file in use is left alone: it counts 0, and must not become a sample of what was cleaned
            f.write('system.tmp\t0\t0\tDelete\t' + env['USERPROFILE'] + '\\AppData\\Local\\Temp\\locked.tmp\n')
        skipped = [env['USERPROFILE'] + '\\AppData\\Local\\Temp\\locked.tmp']
        return subprocess.CompletedProcess(cmd, 0, json.dumps({'blocked': [], 'errors': 2, 'ran': [], 'skipped': skipped}) + '\n', '')

    px.subprocess.run = fake_run
    fails = 0
    with tempfile.TemporaryDirectory() as tmp:
        work = os.path.join(tmp, 'work')
        out = os.path.join(tmp, 'result.json')
        target = os.path.join(tmp, 'T') + '\\'
        args = {'target': target, 'mode': 'preview', 'opts': 'system.tmp', 'work': work, 'out': out,
                'profile': ['S-1-5-21-1-good=' + os.path.join(tmp, 'T', 'Users', 'good'),
                            'S-1-5-21-2-bad=' + os.path.join(tmp, 'T', 'Users', 'bad')]}
        saved = sys.stdout
        sys.stdout = open(os.devnull, 'w')
        try:
            px.run(args)
        finally:
            sys.stdout.close()
            sys.stdout = saved
        with open(out, encoding='utf-8') as f:
            res = json.load(f)
    checks = [
        ('the crashed user is named', [u['sid'] for u in res.get('failed_users', [])] == ['S-1-5-21-2-bad']),
        ('its exit code and log are kept', res['failed_users'][0]['code'] == 3 and res['failed_users'][0]['log'] == 'child-1.err'),
        ('item errors counted apart', res.get('item_errors') == 2),
        ('errors is still the sum', res.get('errors') == 3),
        ('the good user is in the total', res.get('total_bytes') == 1000),
        ('the skipped file is listed', len(res.get('skipped_locked', [])) == 1),
        ('the skipped file is not a sample', not any('locked.tmp' in s for s in res['options']['system.tmp']['sample'])),
        ('the cleaned file is a sample', any('a.tmp' in s for s in res['options']['system.tmp']['sample'])),
    ]
    for what, ok in checks:
        print(('PASS  ' if ok else 'FAIL  ') + what)
        if not ok:
            fails += 1
    if fails:
        print('%d check(s) FAILED' % fails)
        return 1
    print('failed-user test passed')
    return 0


if __name__ == '__main__':
    sys.exit(main())
