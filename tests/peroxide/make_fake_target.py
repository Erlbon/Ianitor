r"""Build a FAKE offline Windows for testing PEroxide and its front-end on the host. Nothing outside <dir> is made,
except the decoy folder <dir>\..\outside (a junction inside the target points there: the guard must block it).
Usage: python -I make_fake_target.py <dir>      (<dir> becomes the target root, e.g. ...\target\T)
"""
import os
import shutil
import subprocess
import sys


def touch(path, size=1024):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'wb') as f:
        f.write(b'x' * size)


FILES = [
    (r'Users\anna\AppData\Local\Temp\junk1.tmp', 300000),
    (r'Users\anna\AppData\Local\Temp\sub\junk2.tmp', 2000),
    (r'Users\anna\AppData\Local\Google\Chrome\User Data\Default\Cache\Cache_Data\data_0', 900000),
    (r'Users\anna\AppData\Local\Google\Chrome\User Data\Default\Code Cache\js\abc', 40000),
    (r'Users\anna\AppData\Local\Google\Chrome\User Data\Default\Cookies', 5000),
    (r'Users\anna\AppData\Local\Microsoft\Edge\User Data\Default\Cache\Cache_Data\data_1', 700000),
    (r'Users\anna\AppData\Roaming\Mozilla\Firefox\profiles.ini', 100),
    (r'Users\anna\AppData\Local\Mozilla\Firefox\Profiles\x.default\cache2\entries\E1', 500000),
    (r'Users\anna\AppData\Local\Microsoft\Windows\Explorer\thumbcache_256.db', 80000),
    (r'Users\anna\AppData\Local\Microsoft\Windows\WER\ReportArchive\r1\Report.wer', 3000),
    (r'Users\anna\AppData\Local\CrashDumps\app.exe.123.dmp', 250000),
    (r'Users\anna\AppData\Local\D3DSCache\abc\shader.idx', 60000),
    (r'Users\anna\AppData\Local\NVIDIA\DXCache\x.nvph', 120000),
    (r'Users\anna\Documents\KEEP-letter.docx', 1000),
    (r'Users\bob\AppData\Local\Temp\bob.tmp', 150000),
    (r'Users\bob\AppData\Local\Microsoft\Edge\User Data\Default\Cache\Cache_Data\data_9', 400000),
    (r'Users\Default\AppData\Local\Temp\KEEP-default.tmp', 1000),
    (r'Windows\Temp\wtemp.tmp', 200000),
    (r'Windows\Prefetch\APP.EXE-1234.pf', 1000),
    (r'Windows\Minidump\120126-01.dmp', 300000),
    (r'Windows\MEMORY.DMP', 2000000),
    (r'Windows\LiveKernelReports\WATCHDOG\WD-1.dmp', 400000),
    (r'Windows\setupact.log', 5000),
    (r'Windows\Logs\CBS\CBS.log', 600000),
    (r'Windows\Logs\CBS\CbsPersist_20261101.cab', 900000),
    (r'Windows\Logs\DISM\dism.log', 100000),
    (r'Windows\SoftwareDistribution\Download\abc\update.cab', 3000000),
    (r'Windows\SoftwareDistribution\DataStore\KEEP-DataStore.edb', 1000),
    (r'Windows\ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache\a\b.bin',
     1500000),
    (r'Windows\System32\KEEP-kernel.dll', 1000),
    (r'Windows.old\Windows\notes.txt', 4000000),
    (r'$Recycle.Bin\S-1-5-21-1-2-3-1001\$RABC.txt', 700000),
    (r'$Recycle.Bin\S-1-5-21-1-2-3-1001\desktop.ini', 100),
    (r'ProgramData\Microsoft\Windows\WER\ReportQueue\q1\Report.wer', 3000),
    (r'ProgramData\NVIDIA Corporation\Installer2\Display.Driver\x.dll', 2500000),
    (r'pagefile.sys', 3000000),
    (r'swapfile.sys', 200000),
]


def main():
    t = os.path.abspath(sys.argv[1])
    if os.path.exists(t):
        subprocess.run(['cmd', '/c', 'rmdir', '/s', '/q', t])
    for rel, size in FILES:
        touch(os.path.join(t, rel), size)
    # hiberfil.sys with a saved-session signature at the start (as after a hibernate)
    with open(os.path.join(t, 'hiberfil.sys'), 'wb') as f:
        f.write(b'HIBR' + b'\0' * 2000000)
    for d in ['Program Files', 'Program Files (x86)', 'Users\\Public', 'Windows\\SysWOW64', 'Windows\\System32\\config',
              'Users\\anna\\AppData\\LocalLow', 'Users\\bob\\AppData\\LocalLow']:
        os.makedirs(os.path.join(t, d), exist_ok=True)
    touch(os.path.join(t, 'Windows', 'System32', 'ntoskrnl.exe'), 100)
    # a junction INSIDE anna's temp that points OUTSIDE the target: the guard must refuse what lies behind it
    outside = os.path.join(os.path.dirname(t), 'outside')
    if os.path.exists(outside):
        shutil.rmtree(outside)
    touch(os.path.join(outside, 'DECOY-must-survive.txt'), 1000)
    link = os.path.join(t, r'Users\anna\AppData\Local\Temp\escape')
    subprocess.run(['cmd', '/c', 'mklink', '/J', link, outside], capture_output=True)
    print('fake target:', t, 'junction made:', os.path.isdir(link))


if __name__ == '__main__':
    main()
