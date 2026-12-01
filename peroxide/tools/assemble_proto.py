r"""Assemble the PEroxide prototype engine folder from the three downloads + BleachBit source.
Usage: python -I assemble_proto.py <proto_dir> <bleachbit_src_dir>
Result: <proto_dir>\engine\ = embeddable Python + site-packages (pywin32, psutil) + bleachbit package + cleaners.
Never runs anything from the downloads; only unzips and copies.
"""
import glob
import os
import shutil
import sys
import zipfile


def main():
    proto, src = sys.argv[1], sys.argv[2]
    eng = os.path.join(proto, 'engine')
    if os.path.exists(eng):
        shutil.rmtree(eng)
    os.makedirs(eng)
    with zipfile.ZipFile(glob.glob(os.path.join(proto, 'dl-python', '*.zip'))[0]) as z:
        z.extractall(eng)
    sp = os.path.join(eng, 'Lib', 'site-packages')
    os.makedirs(sp)
    for whl in glob.glob(os.path.join(proto, 'dl-*', '*.whl')):
        with zipfile.ZipFile(whl) as z:
            z.extractall(sp)
    # pywin32's two core DLLs must be findable by the loader: put them next to python.exe
    for dll in glob.glob(os.path.join(sp, 'pywin32_system32', '*.dll')):
        shutil.copy2(dll, eng)
    # the ._pth file of the embeddable Python fixes sys.path; add site-packages, the pywin32 folders and the app root
    pth = glob.glob(os.path.join(eng, 'python3*._pth'))[0]
    base = os.path.basename(pth)[:-5]
    lines = [base + '.zip', '.', 'Lib\\site-packages', 'Lib\\site-packages\\win32',
             'Lib\\site-packages\\win32\\lib', 'Lib\\site-packages\\Pythonwin', 'app', 'import site']
    with open(pth, 'w', encoding='ascii', newline='\r\n') as f:
        f.write('\n'.join(lines) + '\n')
    # trim pywin32 parts BleachBit never imports (they also need DLLs the PE lacks: mfc140u, msvcp140, dsound,
    # query). Kept: win32 (win32api, win32file, win32security, win32service...), win32com + win32comext\shell.
    for rel in ['pythonwin', 'win32\\Demos', 'win32\\test', 'win32\\scripts', 'win32com\\demos', 'win32com\\test',
                'win32comext\\directsound', 'win32comext\\mapi', 'win32comext\\ifilter', 'win32comext\\adsi',
                'win32comext\\axdebug', 'win32comext\\axscript', 'win32comext\\axcontrol', 'win32comext\\bits',
                'win32comext\\taskscheduler', 'win32comext\\internet', 'win32comext\\authorization',
                'win32comext\\propsys', 'adodbapi', 'isapi']:
        p = os.path.join(sp, rel)
        if os.path.isdir(p):
            shutil.rmtree(p)
    for root, dirs, _files in os.walk(eng):
        for d in list(dirs):
            if d == '__pycache__':
                shutil.rmtree(os.path.join(root, d))
                dirs.remove(d)
    app = os.path.join(eng, 'app')
    shutil.copytree(os.path.join(src, 'bleachbit'), os.path.join(app, 'bleachbit'))
    shutil.copy2(os.path.join(src, 'bleachbit.py'), app)
    shutil.copytree(os.path.join(src, 'cleaners'), os.path.join(app, 'share', 'cleaners'))
    # PEroxide's own parts (wrapper + extra cleaner file), from the repo's peroxide folder (this tools folder's parent)
    own = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    shutil.copy2(os.path.join(own, 'peroxide.py'), app)
    shutil.copy2(os.path.join(own, 'cleaners', 'peroxide_extra.xml'), os.path.join(app, 'share', 'cleaners'))
    for lic in ('COPYING', 'README.md'):
        if os.path.exists(os.path.join(src, lic)):
            shutil.copy2(os.path.join(src, lic), app)
    total = 0
    for root, _d, files in os.walk(eng):
        for fn in files:
            total += os.path.getsize(os.path.join(root, fn))
    print('engine folder:', eng, 'bytes:', total)


if __name__ == '__main__':
    main()
