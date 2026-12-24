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

## Still open

- 1857A on a real managed PC (Group Policy and Intune records).
- 1858A: the window's three lines still use stand-in wording until the owner's 1384A wording is in.
- The runner on an Ianitor stick: the builder should copy W11PPI's runner (`Tools/Copy-Runner.ps1`) to `\w11ppi\runner`.
  Until then "Install these programs.cmd" works on a W11PPI stick only; the window says so after a save.
- W11PPI's catalogue on the stick, so the PE matches against the live catalogue instead of the table's ids.
- VERIFY (spec section 4): the winget import file's four `SourceDetails` values against a real `winget export`.
