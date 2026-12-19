# peroxide - "PEroxide dejunker" engine patch set

**This folder is GPL-3.0-or-later** (the licence text is `COPYING`, BleachBit's own). Its files import and extend
BleachBit 6.0.6, so they carry BleachBit's licence. The rest of Ianitor is MIT (see the repo's `LICENSE`).

- `peroxide.py` - the wrapper around BleachBit's engine: the patch set P1-P7 (see its header).
- `cleaners\peroxide_extra.xml` - our extra cleaners.
- `Winapp2.ini` is not kept here: the build fetches it (`winapp2` in `tools-manifest.json`) and puts it beside the
  engine's `peroxide.py`. It is the winapp2 project's community cleaning rules
  (<https://github.com/MoscaDotTo/Winapp2>), licensed CC BY-SA 4.0, shipped unchanged.
- `tools\assemble_proto.py` - builds the engine folder: python.org's embeddable Python, psutil, a trimmed pywin32,
  BleachBit's source at tag v6.0.6, plus the two files above and `COPYING`:
  `python -I peroxide\tools\assemble_proto.py <engine work folder> <BleachBit v6.0.6 source folder>`

The window that drives it, `owntools\ianitor-peroxide.ps1`, is Ianitor's own (MIT). The built engine (about 32 MB) and
BleachBit's source are not kept in git. The build takes them from the folders named in `ToolPaths` in your settings
(entries `peroxide-engine` and `peroxide-source` in `tools-manifest.json`). It puts both on the stick, with the source
beside the engine, as the GPL requires.
