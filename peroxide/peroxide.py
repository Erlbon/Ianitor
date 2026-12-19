r"""PEroxide engine wrapper (Ianitor feature thread, 1 Dec 2026). GPL-3.0-or-later, like BleachBit it drives.

Runs BleachBit 6.0.6 (unchanged, in app\bleachbit) against an OFFLINE Windows from the IanitorPE.
Decisions 70A (marked patch set), 71B (no registry deletes), 73A (space only), 74A (own front-end).

PEROXIDE PATCH SET (all here, nothing in BleachBit's own files is edited):
  P1  The target is offline: no program "is running" (BleachBit would ask the PE's process list).
  P2  Guard: every BleachBit command must name a path that resolves INSIDE the target root. Commands with no
      path (registry, recycle bin via the shell, DNS, clipboard, external programs such as taskkill/explorer,
      shell refresh) and paths that leave the target (junctions, the PE's own folders) are blocked and reported.
  P3  Allow list: only the space-only options in ALLOWED (73A) and the community rules P7 admits.
      system.updates (it deletes Windows.old and the whole SoftwareDistribution and calls the PE's service manager), system.recycle_bin (the PE's bins),
      system.clipboard, system.dns_cache, system.muicache, system.memory_dump (the front-end offers the
      Minidump reader first), privacy items (cookies, history, passwords, sessions) are never run.
  P4  Our own cleaner file peroxide_extra.xml: update download cache, Delivery Optimization, CBS/DISM logs,
      shader caches, recycle bin of the target drive, NVIDIA installer leftovers, developer and Teams caches.
  P5  Per profile: one child process per user profile (by SID), with the environment aimed at that profile
      and the target Windows; the parent merges the results and drops paths already counted.
  P6  A locked file is SKIPPED, never scheduled. BleachBit's Command.Delete falls back to
      Windows.delete_locked_file (MoveFileExW, delay until reboot) when a delete fails with error 32. In the PE
      that would book the delete in the PE's own registry (PendingFileRenameOperations of the RAM disk), not in
      the offline Windows, so it would never happen and the item would be reported as deleted. We replace that
      function with one that records the path; the item is reported as skipped (n_deleted 0, size 0).
  P7  Community rules from a Winapp2.ini beside this file (CC BY-SA 4.0, github.com/MoscaDotTo/Winapp2), only
      those winapp2_ok admits: cache, temp, log and crash dump folders inside app data, nothing that sounds
      personal, no registry keys, never through a link. All unticked. No Winapp2.ini: no community rules.
      The filter's idea and word lists are ported from Kestrel's Winapp2.cs (MIT, (c) 2026 mustafamelihcetin,
      github.com/mustafamelihcetin/kestrel-app).

Usage (python -I):
  peroxide.py list                         JSON list of the allowed options (id, cleaner, label, note, default)
  peroxide.py run --target D:\ --mode preview|clean --opts a.b,c.d --profile S-1-5-21-...=D:\Users\anna
                  [--profile ...] --work <dir> --out <result.json>
  peroxide.py run --live --mode preview|clean --opts a.b,c.d --work <dir> --out <result.json>
                  [--target C:\] [--profile ...]
     Progress goes to stdout as JSON lines; the merged result to --out.
     --live runs against the running OS (keeps BleachBit's is_process_running check, uses the live environment,
     and skips .NET single-file extraction folders under Temp\.net so running .NET apps are never broken).
"""
import configparser
import json
import os
import re
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
WINAPP2 = os.path.join(HERE, 'Winapp2.ini')

# P3: the space-only options PEroxide may run, with the front-end's grouping and default tick.
# Format: option id -> (group, default_on, note). Anything not listed here never runs.
ALLOWED = {
    'system.tmp': ('Windows', True, 'Temporary files of each user and of Windows'),
    'system.logs': ('Windows', True, 'Old Windows logs and error reports'),
    'peroxide.update_download': ('Windows', True, 'Windows Update downloads (Windows downloads them again if needed)'),
    'peroxide.delivery_optimization': ('Windows', True, 'Delivery Optimization cache (files shared between PCs for updates)'),
    'peroxide.cbs_logs': ('Windows', True, 'Windows servicing logs (CBS, DISM)'),
    'peroxide.recycle_bin': ('Windows', False, "Recycle Bin (people's deleted files; you cannot get them back)"),
    'peroxide.shader_cache': ('Programs', True, 'Graphics shader caches (rebuilt by the driver)'),
    'peroxide.nvidia_installer': ('Programs', False, 'NVIDIA installer leftovers; a driver reinstall downloads them again'),
    'peroxide.npm_cache': ('Programs', False, 'npm cache (developers; downloaded again, needs a network)'),
    'peroxide.nuget_cache': ('Programs', True, 'NuGet web cache (installed packages are kept)'),
    'peroxide.pip_cache': ('Programs', False, 'pip (Python) cache (developers; downloaded or built again)'),
    'peroxide.yarn_cache': ('Programs', False, 'Yarn cache (developers; downloaded again, needs a network)'),
    'peroxide.gradle_cache': ('Programs', False, 'Gradle caches (developers; a large download again)'),
    'peroxide.teams_cache': ('Programs', True, 'Microsoft Teams cache'),
    'windows_explorer.thumbnails': ('Windows', True, 'Thumbnail cache (rebuilt by Explorer)'),
    'windows_defender.temp': ('Windows', True, 'Defender temporary files and old definition downloads'),
    'windows_defender.backup': ('Windows', False, "Defender's old virus definitions (kept to roll back)"),
    'windows_defender.logs': ('Windows', True, 'Defender logs'),
    'microsoft_edge.cache': ('Browsers', True, 'Edge cache'),
    'google_chrome.cache': ('Browsers', True, 'Chrome cache'),
    'brave.cache': ('Browsers', True, 'Brave cache'),
    'vivaldi.cache': ('Browsers', True, 'Vivaldi cache'),
    'opera.cache': ('Browsers', True, 'Opera cache'),
    'chromium.cache': ('Browsers', True, 'Chromium cache'),
    'firefox.cache': ('Browsers', True, 'Firefox cache'),
    'waterfox.cache': ('Browsers', True, 'Waterfox cache'),
    'librewolf.cache': ('Browsers', True, 'LibreWolf cache'),
    'palemoon.cache': ('Browsers', True, 'Pale Moon cache'),
    'seamonkey.cache': ('Browsers', True, 'SeaMonkey cache'),
    'thunderbird.cache': ('Programs', True, 'Thunderbird cache'),
    'zen.cache': ('Browsers', True, 'Zen cache'),
    'helium.cache': ('Browsers', True, 'Helium cache'),
    'internet_explorer.cache': ('Browsers', True, 'Internet Explorer cache (INetCache)'),
    'internet_explorer.logs': ('Browsers', True, 'Internet Explorer logs'),
    'microsoft_edge.crash_reports': ('Browsers', True, 'Edge crash reports'),
    'google_chrome.crash_reports': ('Browsers', True, 'Chrome crash reports'),
    'brave.crash_reports': ('Browsers', True, 'Brave crash reports'),
    'vivaldi.crash_reports': ('Browsers', True, 'Vivaldi crash reports'),
    'opera.crash_reports': ('Browsers', True, 'Opera crash reports'),
    'chromium.crash_reports': ('Browsers', True, 'Chromium crash reports'),
    'firefox.crash_reports': ('Browsers', True, 'Firefox crash reports'),
    'discord.cache': ('Programs', True, 'Discord cache'),
    'slack.cache': ('Programs', True, 'Slack cache'),
    'zoom.cache': ('Programs', True, 'Zoom cache'),
    'zoom.logs': ('Programs', True, 'Zoom logs'),
    'vlc.memory_dump': ('Programs', False, 'VLC crash dumps'),
    'adobe_reader.cache': ('Programs', True, 'Adobe Reader cache'),
    'adobe_reader.tmp': ('Programs', True, 'Adobe Reader temporary files'),
    'java.cache': ('Programs', True, 'Java cache'),
    'flash.cache': ('Programs', True, 'Flash cache'),
    'gimp.cache': ('Programs', True, 'GIMP cache'),
    'gimp.tmp': ('Programs', True, 'GIMP temporary files'),
    'openoffice.cache': ('Programs', True, 'OpenOffice cache'),
    'google_earth.temporary_files': ('Programs', True, 'Google Earth temporary files'),
    'vscode.cache': ('Programs', True, 'VS Code cache'),
    'vscode.logs': ('Programs', True, 'VS Code logs'),
    'vscode.crash_reports': ('Programs', True, 'VS Code crash reports'),
    'claude.cache': ('Programs', True, 'Claude desktop app cache'),
    'claude.logs': ('Programs', True, 'Claude desktop app logs'),
    'microsoft_office.debug_logs': ('Programs', True, 'Office debug logs'),
    'winrar.temp': ('Programs', True, 'WinRAR temporary files'),
    'windows_media_player.cache': ('Programs', True, 'Windows Media Player cache'),
    'docker.cache': ('Programs', False, 'Docker cache'),
    'docker.logs': ('Programs', True, 'Docker logs'),
    'gpodder.cache': ('Programs', True, 'gPodder cache'),
    'pidgin.cache': ('Programs', True, 'Pidgin cache'),
    'teamviewer.logs': ('Programs', True, 'TeamViewer logs'),
}


# ------------------------------------------------------------------ P7: community rules ------------------------------
# The filter below is ported from Kestrel's Winapp2.cs (github.com/mustafamelihcetin/kestrel-app), under this licence:
#
#   MIT License
#
#   Copyright (c) 2026 mustafamelihcetin
#
#   Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated
#   documentation files (the "Software"), to deal in the Software without restriction, including without limitation
#   the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and
#   to permit persons to whom the Software is furnished to do so, subject to the following conditions:
#
#   The above copyright notice and this permission notice shall be included in all copies or substantial portions
#   of the Software.
#
#   THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO
#   THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
#   AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF
#   CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
#   DEALINGS IN THE SOFTWARE.

# a cache, temp, log or dump folder, by one folder name in its path
W2_CACHE = re.compile(r'cache|thumbnail|temporary|minidump|crash[ _-]?(dump|report|pad|log)|(debug|error)[ _-]?logs?'
                      r'|(^|[ _-])(logs?|temp|tmp|dumps?)$|^(temp|tmp|logs?)[ _-]files?$|^crash(es)?$')
# these say "cache" and are not: a Store app's LocalCache holds its whole profile, Package Cache holds installers
W2_NOT_CACHE = ('localcache', 'package cache')
W2_PERSONAL = re.compile(r'download|save|backup|cookie|history|session|password|bookmark|favorite|recent|mru|login'
                         r'|profile|document|setting|config|chat|messenger|message|mail|visited|wallet|vault|autofill', re.I)
# app data only, and at least one named folder deep
W2_ROOT = re.compile(r'^%(LocalAppData|AppData|LocalLowAppData|ProgramData|CommonAppData|Temp)%\\([^\\*?].*)$', re.I)


def winapp2_ok(name, rule):
    """True when a Winapp2 section (name, its lower-cased keys) may be offered. One bad FileKey drops the rule."""
    if W2_PERSONAL.search(name) or 'warning' in rule:
        return False
    file_keys = [v.strip() for k, v in rule.items() if k.startswith('filekey')]
    for v in file_keys:
        parts = v.split('|')
        m = W2_ROOT.match(parts[0])
        # no other variable, no way up, no path inside the file pattern
        if not m or W2_PERSONAL.search(v) or v.count('%') != 2 or '$' in v or '..' in v or '\\' in ''.join(parts[1:]):
            return False
        folders = m.group(2).lower().split('\\')
        if m.group(1).lower() != 'temp' and not any(W2_CACHE.search(f) for f in folders if f not in W2_NOT_CACHE):
            return False
    return bool(file_keys)


def winapp2_cleaners():
    """The admitted rules as BleachBit cleaners {id: Cleaner}."""
    if not os.path.isfile(WINAPP2):
        return {}
    from bleachbit.Bootstrap import bootstrap
    bootstrap()
    from bleachbit import Winapp
    try:
        ini = Winapp.Winapp(WINAPP2, load_now=False)
    except (configparser.Error, UnicodeError):
        return {}   # a damaged file costs the community rules, never the built-in items
    for name in ini.parser.sections():
        if not winapp2_ok(name, ini.parser[name]):
            ini.parser.remove_section(name)
            continue
        for key in ini.parser.options(name):
            if key.startswith('regkey'):   # 71B
                ini.parser.remove_option(name, key)
    # BleachBit would ask the registry of the running system (the PE's) whether the app is there; a rule whose folders
    # are missing finds nothing anyway
    ini.detect = lambda section: True
    list(ini.load_sections())
    return {c.id: c for c in ini.get_cleaners()}


def target_env(target, profile):
    """Environment variables that aim BleachBit at the offline Windows and one profile (P5)."""
    t = target.rstrip('\\')
    u = profile.rstrip('\\')
    env = {
        'USERPROFILE': u, 'HOMEDRIVE': t[:2], 'HOMEPATH': u[2:], 'HOME': u,
        'APPDATA': u + r'\AppData\Roaming', 'LOCALAPPDATA': u + r'\AppData\Local',
        'LocalAppDataLow': u + r'\AppData\LocalLow', 'TEMP': u + r'\AppData\Local\Temp',
        'TMP': u + r'\AppData\Local\Temp', 'USERNAME': os.path.basename(u),
        'documents': u + r'\Documents', 'music': u + r'\Music', 'pictures': u + r'\Pictures',
        'video': u + r'\Videos',
        'windir': t + r'\Windows', 'WinDir': t + r'\Windows', 'SystemRoot': t + r'\Windows', 'SystemDrive': t,
        'ProgramData': t + r'\ProgramData', 'ALLUSERSPROFILE': t + r'\ProgramData',
        'commonappdata': t + r'\ProgramData', 'PUBLIC': t + r'\Users\Public',
        'ProgramFiles': t + r'\Program Files', 'ProgramW6432': t + r'\Program Files',
        'ProgramFiles(x86)': t + r'\Program Files (x86)',
        'CommonProgramFiles': t + r'\Program Files\Common Files',
        'CommonProgramW6432': t + r'\Program Files\Common Files',
        'CommonProgramFiles(x86)': t + r'\Program Files (x86)\Common Files',
        'PROCESSOR_ARCHITECTURE': 'AMD64',
    }
    return env


PROGRESS = []   # the run's progress file (<work>\progress.jsonl), read by the front-end while it runs


def emit(obj):
    line = json.dumps(obj) + '\n'
    sys.stdout.write(line)
    sys.stdout.flush()
    if PROGRESS:
        with open(PROGRESS[0], 'a', encoding='utf-8') as f:
            f.write(line)


# ------------------------------------------------------------------ child: one profile, inside BleachBit -----------

def is_dotnet_extract(p):
    """True when p is inside a .NET single-file extraction cache (Temp\\.net\\...), which must never be deleted live."""
    if not p:
        return False
    norm = p.replace('/', '\\').lower()
    return '\\temp\\.net\\' in norm or norm.endswith('\\temp\\.net') or '\\tmp\\.net\\' in norm or norm.endswith('\\tmp\\.net')


def child(argv):
    target, mode, opts_csv, tsv_path = argv[0], argv[1], argv[2], argv[3]
    live = (len(argv) > 4 and argv[4] == 'live')
    really = (mode == 'clean')
    root = os.path.normcase(os.path.abspath(target)).rstrip('\\/') + os.sep
    blocked = []
    dir_ok = {}

    def strip_ext(p):
        if p.startswith('\\\\?\\'):
            p = p[4:]
        return p

    def inside(p):
        if not p:
            return False
        p = strip_ext(p)
        if live and is_dotnet_extract(p):
            return False
        n = os.path.normcase(os.path.abspath(p))
        if not n.startswith(root):
            return False
        # the folder the item sits in must also RESOLVE inside the target (a junction could point anywhere)
        d = os.path.dirname(n)
        ok = dir_ok.get(d)
        if ok is None:
            try:
                r = os.path.normcase(os.path.realpath(d)).rstrip('\\/') + os.sep
                ok = r.startswith(root) or (r.rstrip('\\/') + os.sep) == root
            except OSError:
                ok = False
            dir_ok[d] = ok
        return ok

    def through_link(p):
        d = os.path.dirname(os.path.abspath(strip_ext(p)))
        return os.path.normcase(os.path.realpath(d)) != os.path.normcase(d)

    # Winapp2's own name for this folder; BleachBit does not set it
    os.environ['LocalLowAppData'] = os.environ['USERPROFILE'] + r'\AppData\LocalLow'

    from bleachbit.Bootstrap import bootstrap
    bootstrap()
    from bleachbit import Cleaner, Worker

    # P1: an offline Windows runs nothing; in --live mode keep BleachBit's real is_process_running check
    if not live:
        Cleaner.Cleaner.is_process_running = lambda self: False

    # P6: a locked file on an offline target is skipped, not scheduled for the PE's next reboot
    skipped = []
    skipped_keys = set()

    def skip_locked_file(pathname):
        skipped.append(strip_ext(str(pathname)))
        skipped_keys.add(os.path.normcase(strip_ext(str(pathname))))

    import bleachbit.Windows as bb_windows
    bb_windows.delete_locked_file = skip_locked_file

    out = open(tsv_path, 'w', encoding='utf-8', newline='\n')

    class Recorder:
        """Wraps one BleachBit command: records what it reports."""

        def __init__(self, cmd, opt):
            self.cmd = cmd
            self.opt = opt
            self.path = getattr(cmd, 'path', None)

        def __str__(self):
            return str(self.cmd)

        def execute(self, really_delete):
            for ret in self.cmd.execute(really_delete):
                if isinstance(ret, dict):
                    if os.path.normcase(strip_ext(str(ret.get('path') or ''))) in skipped_keys:
                        ret['n_deleted'] = 0
                        ret['size'] = 0
                        ret['label'] = 'Skipped (locked)'
                    size = ret.get('size')
                    out.write('%s\t%s\t%d\t%s\t%s\n' % (
                        self.opt, size if isinstance(size, int) else -1, ret.get('n_deleted', 0),
                        (ret.get('label') or '').replace('\t', ' '), (ret.get('path') or '').replace('\t', ' ')))
                yield ret

    orig_execute = Worker.Worker.execute

    last_item = []

    def note_item(opt):
        # the front-end's progress bar: item k of N when an item's first command starts. k is the item's place in the run
        # order (cleaners in the order first met, their options in order), not a count of the items that had commands:
        # an app that is not installed has none, and a count would stop at 30 % and then jump to done.
        path = os.environ.get('PEROXIDE_PROGRESS')
        if not path or last_item[-1:] == [opt]:
            return
        last_item[:] = [opt]
        order = [c + '.' + i for c in ops for i in ops[c]]
        if opt in order:
            with open(path, 'a', encoding='utf-8') as f:
                f.write(json.dumps({'ev': 'item', 'n': order.index(opt) + 1, 'of': len(order), 'id': opt}) + '\n')

    def guarded_execute(self, cmd, operation_option):
        note_item(operation_option)
        # P2: refuse anything that does not name a path inside the target
        p = getattr(cmd, 'path', None)
        # P7: a community rule stays in the folder it names: a link could lead from a cache to someone's documents
        if not inside(p) or (operation_option.startswith('winapp2_') and through_link(p)):
            blocked.append([operation_option, str(cmd)[:300]])
            return
        yield from orig_execute(self, Recorder(cmd, operation_option), operation_option)

    Worker.Worker.execute = guarded_execute

    list(Cleaner.register_cleaners())
    community = winapp2_cleaners()
    Cleaner.backends.update(community)
    admitted = set(c + '.' + i for c in community for i, _name in community[c].get_options())
    ops = {}
    # community rules run last: a path that a built-in item also finds is counted under the built-in one
    for o in sorted((x for x in opts_csv.split(',') if x), key=lambda x: x.startswith('winapp2_')):
        if o not in ALLOWED and o not in admitted:
            blocked.append([o, 'not on the PEroxide allow list'])
            continue
        c, i = o.split('.', 1)
        if c in Cleaner.backends and i in dict(Cleaner.backends[c].get_options()):
            ops.setdefault(c, []).append(i)

    class Quiet:
        def append_text(self, msg, tag=None):
            pass

        def update_progress_bar(self, status):
            pass

        def update_total_size(self, size):
            pass

        def update_item_size(self, op, opid, size):
            pass

        def worker_done(self, worker, really_delete):
            pass

    errors = 0
    if ops:
        w = Worker.Worker(Quiet(), really, ops)
        for _r in w.run():
            pass
        errors = w.total_errors
    out.close()
    sys.stdout.write(json.dumps({'blocked': blocked, 'skipped': skipped, 'errors': errors, 'ran': sorted(
        c + '.' + i for c in ops for i in ops[c])}) + '\n')


# ------------------------------------------------------------------ parent ------------------------------------------

def list_options():
    # straight from the allow list: BleachBit itself would hide cleaners whose folders do not exist in the PE
    options = [{'id': oid, 'group': g, 'default': on, 'note': note} for oid, (g, on, note) in ALLOWED.items()]
    # BleachBit keeps its settings in APPDATA unless told otherwise
    os.environ.setdefault('BLEACHBIT_TEST_OPTIONS_DIR', os.path.join(tempfile.gettempdir(), 'ianitor-peroxide', 'options'))
    for cid, cleaner in winapp2_cleaners().items():
        options += [{'id': cid + '.' + oid, 'group': 'Community rules (Winapp2)', 'default': False,
                     'note': name + ' (community rule)'} for oid, name in cleaner.get_options()]
    return options


def run(args):
    live = bool(args.get('live'))
    target = args.get('target')
    if not target:
        target = (os.environ.get('SystemDrive', 'C:') + '\\') if os.name == 'nt' else '/'
    work = args['work']
    os.makedirs(work, exist_ok=True)
    PROGRESS[:] = [os.path.join(work, 'progress.jsonl')]
    if os.path.exists(PROGRESS[0]):
        os.remove(PROGRESS[0])
    profiles = args['profile'] or []
    if not profiles:
        if live:
            cur_home = os.environ.get('USERPROFILE') or os.environ.get('HOME') or os.path.expanduser('~')
            profiles = ['live=' + cur_home]
        else:
            # no profile known: aim the user variables at a folder that does not exist, so only machine-wide items run
            profiles = ['none=' + os.path.join(target, 'PEroxide-no-profile')]
    merged = {}
    seen = set()
    blocked = {}
    skipped = []        # P6: locked files left alone (never scheduled for the PE's reboot)
    errors = 0
    item_errors = 0
    failed_users = []   # 283: a user whose child crashed is named, not silently left out of the total
    t0 = time.time()
    py = sys.executable
    for n, spec in enumerate(profiles):
        sid, _sep, ppath = spec.partition('=')
        emit({'ev': 'profile', 'n': n + 1, 'of': len(profiles), 'sid': sid, 'path': ppath})
        env = dict(os.environ)
        if not live:
            env.update(target_env(target, ppath))
        env['BLEACHBIT_TEST_OPTIONS_DIR'] = os.path.join(work, 'options')
        env['PEROXIDE_PROGRESS'] = PROGRESS[0]
        tsv = os.path.join(work, 'items-%d.tsv' % n)
        cmd_argv = [py, '-I', os.path.abspath(__file__), 'child', target, args['mode'], args['opts'], tsv]
        if live:
            cmd_argv.append('live')
        r = subprocess.run(cmd_argv, env=env, capture_output=True, text=True, cwd=work)
        with open(os.path.join(work, 'child-%d.err' % n), 'w', encoding='utf-8') as f:
            f.write(r.stderr)
        info = {}
        for ln in r.stdout.splitlines():
            if ln.startswith('{'):
                try:
                    info = json.loads(ln)
                except ValueError:
                    pass
        if r.returncode != 0 or not info:
            emit({'ev': 'error', 'sid': sid, 'code': r.returncode, 'text': r.stderr[-800:]})
            errors += 1
            failed_users.append({'sid': sid, 'path': ppath, 'code': r.returncode, 'log': 'child-%d.err' % n})
            continue
        errors += info.get('errors', 0)
        item_errors += info.get('errors', 0)
        skipped.extend(info.get('skipped', []))
        skipped_keys = set(os.path.normcase(p) for p in skipped)
        for b in info.get('blocked', []):
            blocked.setdefault(b[0], set()).add(b[1])
        if os.path.exists(tsv):
            with open(tsv, encoding='utf-8') as f:
                for ln in f:
                    parts = ln.rstrip('\n').split('\t')
                    if len(parts) < 5:
                        continue
                    opt, size, ndel, _label, path = parts[0], int(parts[1]), int(parts[2]), parts[3], parts[4]
                    key = os.path.normcase(path)
                    if key in seen:
                        continue
                    seen.add(key)
                    m = merged.setdefault(opt, {'bytes': 0, 'files': 0, 'unknown': 0, 'sample': []})
                    if size >= 0:
                        m['bytes'] += size
                    else:
                        m['unknown'] += 1
                    m['files'] += ndel
                    # 2441: a file that was in use and left alone is not an example of what was cleaned
                    if len(m['sample']) < 5 and key not in skipped_keys:
                        m['sample'].append(path)
        emit({'ev': 'profile_done', 'n': n + 1, 'sid': sid})
    result = {'target': target, 'mode': args['mode'], 'live': live, 'seconds': round(time.time() - t0, 1), 'errors': errors,
              'item_errors': item_errors, 'failed_users': failed_users, 'skipped_locked': skipped, 'options': merged, 'blocked': {k: sorted(v) for k, v in blocked.items()},
              'total_bytes': sum(m['bytes'] for m in merged.values())}
    with open(args['out'], 'w', encoding='utf-8') as f:
        json.dump(result, f, indent=1)
    emit({'ev': 'done', 'total_bytes': result['total_bytes'], 'errors': errors})


def parse(argv):
    a = {'profile': [], 'live': False}
    i = 0
    while i < len(argv):
        k = argv[i]
        if k == '--live':
            a['live'] = True
            i += 1
        elif k.startswith('--') and i + 1 < len(argv):
            name = k[2:]
            if name == 'profile':
                a['profile'].append(argv[i + 1])
            else:
                a[name] = argv[i + 1]
            i += 2
        else:
            i += 1
    return a


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    cmd = sys.argv[1]
    if cmd == 'child':
        child(sys.argv[2:])
        return 0
    if cmd == 'list':
        print(json.dumps(list_options(), indent=1))
        return 0
    if cmd == 'run':
        a = parse(sys.argv[2:])
        req = ('mode', 'opts', 'work', 'out') if a.get('live') else ('target', 'mode', 'opts', 'work', 'out')
        for k in req:
            if k not in a:
                print('missing --' + k)
                return 2
        if a['mode'] not in ('preview', 'clean'):
            print('mode must be preview or clean')
            return 2
        run(a)
        return 0
    print(__doc__)
    return 2


if __name__ == '__main__':
    sys.path.insert(0, HERE)
    sys.exit(main())
