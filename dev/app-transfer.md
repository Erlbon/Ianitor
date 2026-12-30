# App Transfer: Ianitor's side of the hand-off (6 Dec 2026)

App Transfer (the owner 1185A, 4 Dec 2026) lists the programs of the old Windows and writes a hand-off that W11PPI installs
from on the new one. The format is W11PPI's spec, `docs/app-transfer-handoff.md` in Erlbon/w11ppi ("format 1", answers
1370-1387); W11PPI's reader is `Deploy/AppTransfer-Lib.ps1` there. This page says how Ianitor fills it in. It replaces
the "app mover" inside Licence mover (24C, 6 Dec; the tool is called Licence transfer since 6 Dec 23:39), whose `programs.json` is gone; its matching lives on here.

## Files

| What | File |
|---|---|
| Window and command line (tile `apptransfer` on the Windows tab) | `owntools/ianitor-apptransfer.ps1` |
| Engine: reading, matching, writing format 1 | `owntools/IanitorAppTransfer.ps1` |
| Ianitor's matching table (offline, hand-checked pinget ids) | `owntools/ianitor-apps.json` |
| Tests (no window on screen; runs W11PPI's reader from origin/main when a w11ppi checkout is beside the repo, or `IANITOR_W11PPI`) | `tests/apptransfer/test-apptransfer.ps1` |

Command line: `ianitor-apptransfer.ps1 -Out <drive or folder> [-Catalog <W11PPI Deploy\Packs>] [-Overrides <json>] [-Pinget <exe>] [-Hive <SOFTWARE>] [-Pc <name>]`; `-Probe` prints the rows.

## What it reads

- The running Windows: the machine's Uninstall keys (64- and 32-bit), this user's own list (HKCU; the other users'
  lists are closed while Windows runs, and the window says so), the app-package store.
- In IanitorPE: the first installed Windows (C: first) or `-Hive`: its SOFTWARE hive, each user's `NTUSER.DAT` (opened
  in turn), the computer name from its SYSTEM hive. `user` in the list = the profile folder's name (1374A).
- `managed_by` (1383A): a device-management enrolment with a user or a server (`SOFTWARE\Microsoft\Enrollments`,
  readable offline); Windows' own "Deploy/Cloud/Local Authority" enrolments do not count. Live only: the domain the
  PC is joined to.
- `organisation` (1857A, the owner 6 Dec 2026): programs the organisation put there, from records Windows keeps (also
  offline): Group Policy's managed installs (`...\Group Policy\AppMgmt`, deployment name and MSI product code) and
  Intune's MSI installs (`EnterpriseDesktopAppManagement\<SID>\MSI\<product code>`). A program whose Uninstall key is
  one of those codes, or whose name is a deployment name, goes to `organisation` (name, publisher, was), never a row.
  Intune's Win32 installs keep no names: they are only counted, and the window and `-Probe` say how many.
  NOT YET TRIED ON A REAL MANAGED PC (the owner offers two).

## How each program is written

1. One PC's overrides file (`-Overrides`) first: `leave_out` and `by_hand`.
2. Ianitor's table: a pinget (winget) id and W11PPI's catalogue id, or `leave`.
3. pinget's own match, when asked ("Ask pinget too", the running Windows only): `match: "likely"`, unticked.
4. Nothing: `not_matched` (W11PPI searches online, then "install by hand"), or the technician picks an installer
   (`manager: "local"`, `id: "installers\<file>"`, `match: "picked"`; no switches = `interactive: true`, 1381C).

The package (the owner 6 Dec 2026: W11PPI installs with pinget):
- a pinget id that the catalogue entry carries (or no catalogue entry): `manager: "winget"`, `id: <pinget id>`, the
  catalogue's other ids in `sources` (e.g. `{ "choco": "googlechrome" }`). The spec's `winget` means pinget first
  (1387A), and W11PPI ticks the catalogue box through `sources`, also in the pinget catalogue (`winget` read as `pinget`);
- a catalogue entry with no winget (pinget) id at all: the catalogue's own `manager` and `id` (1372B), the pinget id
  in `sources.winget`;
- a catalogue entry with a different pinget id (another Python line, say): not the catalogue's program; the PC's own
  line is written as an extra row (1855A, the owner 6 Dec 2026);
- a catalogue entry switched off (`"enabled": false`) starts unticked, with a note;
- no catalogue given (`-Catalog` left out): the table's W11PPI id is written as a Chocolatey id.

`match: "sure"` starts ticked, `likely` unticked (1375A); the file keeps the technician's ticks.

## Additions to the spec (readers ignore unknown fields)

- `note` on packages and `not_matched` entries: plain English from the table or the overrides.
- `not_moved[].why` is `runtime`, `driver`, `maker`, `update` or **`other`** (parts of Windows or of another program,
  SDK add-ons, the owner's own leave-outs); `not_moved[].detail` has the full reason.

## The users' files (not built in Ianitor yet)

App Transfer writes the program list only. W11PPI's own reader ("Read this PC") also copies the users' files into the
same hand-off folder, and a reader in Windows PE must write the same copy (2360D, 1385A). The spec is section 9 of
W11PPI's `docs/app-transfer-handoff.md`; when the two differ, the spec is right. This is the part a writer needs, as of
30 Dec 2026.

```
\w11ppi\app-transfer\<PC>-<yyyy-MM-dd>[-<n>]\
    <PC>-<yyyy-MM-dd>.data.json    the file list
    data\<user>\<key>\             one folder per copied item of an old user
    data\@pc\<key>\                one folder per copied item of the PC itself (found folders, Public)
    data\robocopy.log              every file robocopy copied or skipped
```

- `<user>` is the old user's name made safe for a folder name. When two profiles get the same name, the second one's
  folder has a number after it: write the real folder in the user's `folder` field, and always read it from there.
- The file list is UTF-8 without BOM. Its format field is `data_format` (now `1`), not `format`. It has `from_pc`,
  `read_on`, `written_by`, `programs`, `copied_with`, `shadow_copy`, `check`, `dossier`, `users`, `pc`, `left_out` and
  `notes`.

An item in `users[].items` or `pc.items`:

| Field | Meaning |
|---|---|
| `key` | the folder name under `data\<user>\`; unique per user |
| `kind` | `folder` (a user's own folder), `known` (Outlook files, signatures, fonts and the like), `appdata` (a program's AppData (Roaming) folder), `onedrive` (never copied), `profile` (another folder of the profile, or the files directly in it), `found` (a folder at the top of a disk, or the files there), `public` |
| `label`, `source` | what the window calls it; the folder on the old PC |
| `target` | where it goes on the new PC: a path that starts with a token such as `{Documents}`, `{Profile}` (the new user's profile folder) or `{Drive:X}` |
| `ticked`, `why` | copied or only listed, and why it is not ticked |
| `bytes`, `files` | size and file count when read |
| `replace`, `only`, `skip_dirs`, `skip_files`, `unreadable` | optional: replace a file of the same name; copy only these patterns; leave out these folders; leave out these files (`ntuser.*`); how many files or folders could not be read |
| `copied` | after the copy: `robocopy` (exit code), `check` (`dossier` or `count-and-size`), `ok`, `files`, `bytes`, `detail` |

What the reader must list, so that no folder is left behind without a word:
- Ticked: the user's own folders (Desktop, Documents and so on) and the known places.
- Unticked: AppData (Roaming) by program, folders at the top of each fixed disk, Public's folders with files.
- Unticked too: every other folder of the profile (`profile-<name>`; `.ssh` and the like are named as private), the
  files directly in the profile (`profile-files`) and the files at the top of a disk (`found-<letter>-files`).
- Shown but not copied: `AppData\Local` (`appdata-local`).

Report honestly in `copied` and `unreadable`: W11PPI's checklist uses them to say "keep the copy" when something did
not come over whole. It offers to wipe the copy only when nothing is reported.

## Still open

- The users' files: a reader for Windows PE (section above).
- 1857A on a real managed PC (Group Policy and Intune records).
- 1858A: the window's three lines still use stand-in wording until the owner's 1384A wording is in.
- The runner on an Ianitor stick: the builder should copy W11PPI's runner (`Tools/Copy-Runner.ps1`) to `\w11ppi\runner`.
  Until then "Install these programs.cmd" works on a W11PPI stick only; the window says so after a save.
- W11PPI's catalogue on the stick, so the PE matches against the live catalogue instead of the table's ids.
- VERIFY (spec section 4): the winget import file's four `SourceDetails` values against a real `winget export`.
