r"""P7 + the developer and Teams caches: preview and clean a FAKE offline Windows with the real engine and a small
Winapp2.ini of our own. What must survive matters most: personal files, installed packages, sign-ins, and whatever a
link inside a cache folder points at.
Works on a copy of the engine with the repo's peroxide.py and peroxide_extra.xml, all in a temp folder.
Usage: python -I tests\peroxide\winapp2_caches_test.py <engine_dir>     exit 0 = passed (also with no engine: SKIP)
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile

REPO = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'peroxide')

L = r'Users\anna\AppData\Local' + '\\'
R = r'Users\anna\AppData\Roaming' + '\\'
TEAMS = L + r'Packages\MSTeams_8wekyb3d8bbwe\LocalCache\Microsoft\MSTeams\EBWebView\WV2Profile_tfw' + '\\'

# option id -> the file it must delete
GONE = {
    'peroxide.npm_cache': L + r'npm-cache\_cacache\content\a',
    'peroxide.nuget_cache': L + r'NuGet\v3-cache\x\list.dat',
    'peroxide.pip_cache': L + r'pip\cache\http\b',
    'peroxide.yarn_cache': L + r'Yarn\Berry\cache\p.zip',
    'peroxide.gradle_cache': r'Users\anna\.gradle\caches\modules-2\c.jar',
    'peroxide.teams_cache': TEAMS + r'Cache\Cache_Data\data_0',
    'winapp2_applications.good_app': L + r'GoodApp\Cache\good.bin',
}
KEEP = [
    r'Users\anna\.nuget\packages\pkg\1.0\pkg.dll',
    r'Users\anna\.gradle\gradle.properties',
    TEAMS + r'Network\Cookies',
    r'Users\anna\Documents\cache\letter.docx',
    R + r'Game\Cache\slot1',
    R + r'App\History\Cache\h',
    L + r'App\Data\d',
    L + r'Packages\P\LocalCache\Local\state',
]

INI = r'''
[Good App *]
Section=Applications
Detect=HKCU\Software\NotOnThisPC
FileKey1=%LocalAppData%\GoodApp\Cache|*|RECURSE
RegKey1=HKCU\Software\GoodApp

[Linked App *]
Section=Applications
FileKey1=%LocalAppData%\Linked\Cache|*|RECURSE

[Some Game Saves *]
Section=Applications
FileKey1=%AppData%\Game\Cache|*

[History Path *]
Section=Applications
FileKey1=%AppData%\App\History\Cache|*

[Outside App Data *]
Section=Applications
FileKey1=%UserProfile%\Documents\cache|*

[Climbs Out *]
Section=Applications
FileKey1=%LocalAppData%\Temp\..\..\..\Documents|*

[Not A Cache *]
Section=Applications
FileKey1=%LocalAppData%\App\Data|*

[Store App *]
Section=Applications
FileKey1=%LocalAppData%\Packages\P\LocalCache\Local|*

[One Bad Key *]
Section=Applications
FileKey1=%LocalAppData%\GoodApp\Cache|*
FileKey2=%LocalAppData%\App\Data|*

[Warned *]
Section=Applications
Warning=Careful
FileKey1=%LocalAppData%\Warned\Cache|*
'''


def touch(path):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'wb') as f:
        f.write(b'x' * 100)


def main():
    if os.name != 'nt' or len(sys.argv) < 2 or not os.path.isfile(os.path.join(sys.argv[1], 'python.exe')):
        print('SKIP  needs Windows and the prototype engine folder as argument')
        return 0
    with tempfile.TemporaryDirectory(prefix='px-winapp2-') as tmp:
        tmp = os.path.realpath(tmp)   # an 8.3 name in TEMP would look like a link
        engine = os.path.join(tmp, 'engine')
        shutil.copytree(sys.argv[1], engine)
        app = os.path.join(engine, 'app')
        shutil.copy2(os.path.join(REPO, 'peroxide.py'), app)
        shutil.copy2(os.path.join(REPO, 'cleaners', 'peroxide_extra.xml'), os.path.join(app, 'share', 'cleaners'))
        with open(os.path.join(app, 'Winapp2.ini'), 'w', encoding='ascii') as f:
            f.write(INI)
        t = os.path.join(tmp, 'T')
        for rel in list(GONE.values()) + KEEP:
            touch(os.path.join(t, rel))
        # a junction in a cache folder, pointing at documents INSIDE the target (the target guard alone allows it)
        link = os.path.join(t, L + r'Linked\Cache')
        os.makedirs(os.path.dirname(link))
        subprocess.run(['cmd', '/c', 'mklink', '/J', link, os.path.join(t, r'Users\anna\Documents\cache')],
                       capture_output=True, check=True)
        px = [os.path.join(engine, 'python.exe'), '-I', os.path.join(app, 'peroxide.py')]
        listed = {o['id']: o for o in json.loads(subprocess.run(px + ['list'], capture_output=True, text=True,
                                                                check=True).stdout)}
        community = sorted(i for i in listed if i.startswith('winapp2_'))
        checks = [
            ('only the safe rules are offered',
             community == ['winapp2_applications.good_app', 'winapp2_applications.linked_app']),
            ('community rules are unticked', not any(listed[i]['default'] for i in community)),
            ('only NuGet and Teams of the new caches are ticked',
             sorted(i for i in GONE if listed.get(i, {}).get('default'))
             == ['peroxide.nuget_cache', 'peroxide.teams_cache']),
        ]
        opts = ','.join(dict.fromkeys(list(GONE) + community))
        results = {}
        for mode in ('preview', 'clean'):
            out = os.path.join(tmp, mode + '.json')
            subprocess.run(px + ['run', '--target', t, '--mode', mode, '--opts', opts, '--work', os.path.join(tmp, mode),
                                 '--out', out, '--profile', 'S-1-5-21-1=' + os.path.join(t, r'Users\anna')],
                           capture_output=True, check=True)
            with open(out, encoding='utf-8') as f:
                results[mode] = json.load(f)
            if mode == 'preview':
                checks.append(('preview deletes nothing', all(os.path.exists(os.path.join(t, p)) for p in GONE.values())))
        found = results['preview']['options']
        checks += [
            ('preview finds every cache', all(found.get(i, {}).get('files', 0) > 0 for i in GONE)),
            ('clean ran without errors', results['clean']['errors'] == 0),
            ('the caches are gone', not any(os.path.exists(os.path.join(t, p)) for p in GONE.values())),
            ('everything else is still there', all(os.path.exists(os.path.join(t, p)) for p in KEEP)),
            ('the linked folder was refused', 'winapp2_applications.linked_app' in results['clean']['blocked']
             and 'winapp2_applications.linked_app' not in results['clean']['options']),
            ('no registry command was even made', 'HKCU' not in json.dumps(results['clean'])),
        ]
    fails = 0
    for what, ok in checks:
        print(('PASS  ' if ok else 'FAIL  ') + what)
        fails += not ok
    print('%d check(s) FAILED' % fails if fails else 'winapp2 and caches test passed')
    return 1 if fails else 0


if __name__ == '__main__':
    sys.exit(main())
