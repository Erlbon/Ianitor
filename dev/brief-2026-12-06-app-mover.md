# Brief: the app mover in Licence mover (Ianitor), 6 Dec 2026

Written by the w11ppi thread that asked the owner questions 15-25 (record: the w11ppi decisions of 6 Dec 2026,
answers 24C and 25C; read them). The test PC is about to be reinstalled, and this tool makes the list its new Windows installs from.

## What the owner decided
- 24C: the app mover is part of **Licence mover** (owntools\ianitor-keyfinder.ps1), not a tool of its own. Licence mover
  already reads installed programs from the Uninstall keys, live or from a dead install's SOFTWARE hive
  (Get-InstalledPrograms, -Hive). New: each program is matched to a pinget id (the winget id) and, where there is one,
  to a w11ppi catalog id (<w11ppi>\Deploy\Packs\*.json), and Licence mover writes programs.json beside its record.
  w11ppi's wizard opens that file as a profile (another session builds that side). Later, not now: an "install these"
  button in Ianitor for people without w11ppi, on top of the same file.
- 25C: programs first. Settings recipes come later, one program at a time, the browsers first (Opera, Chrome, Edge:
  settings, history, accounts). For those, only write a plan now: passwords and site logins of Chromium browsers are
  encrypted for the Windows user and do not survive a new Windows; Chrome and Opera on the test PC sync, so the recipe is
  about history, bookmarks, settings and extensions. Any real choice in it goes on a decision page.
- 14A (from the first page, it is Ianitor's): check Ianitor's three pinget workarounds against the newest pinget, draft
  one issue per bug that remains, with a reproduction. Post nothing until the owner says yes to the exact text. Fix the
  stale upstream-table entry (it says v0.14.1; the builder pins v0.15.0).

## The programs.json format (shared with the w11ppi session; change it only by agreement)
```json
{
  "format": "ianitor-programs/1",
  "source": { "computer": "PC01", "windows": "Windows 11 Pro 26200", "read_from": "live", "date": "2026-12-06" },
  "programs": [
    { "name": "Mp3tag", "version": "3.36.1", "publisher": "Florian Heidenreich",
      "pinget": "FlorianHeidenreich.Mp3tag", "w11ppi": "mp3tag", "match": "exact", "note": "" }
  ]
}
```
`pinget`/`w11ppi` may be null; `match` is exact, guess or none. Leave out drivers, runtimes, redistributables, SDK
add-ons and updates (AMD, NVIDIA, Realtek, VC++ runtimes, .NET runtimes); say in the record what was left out.
The matching has to work in IanitorPE without internet (a table shipped with Ianitor), and may use pinget search when
it is there. Matching is the hard part: test it on this PC's real list.

## Done means
- Licence mover writes programs.json, live and from a hive, and shows the matches in its window (the mockup on the
  page: program found, package, "will install" / "by hand").
- Run on the test PC now (live): programs-<PC>.json in the build machine's scratch folder (app-mover), every row checked; give the owner the link.
  That file becomes w11ppi's profile of the test PC. Greenshot is left out (Roda has a screen grabber); the Learning
  Machines apps, JustManager and Logi come out as "by hand".
- Ianitor's own tests pass; committed on the branch that is checked out (do not ask about branches).
- 14A drafts in a file, linked, waiting for his yes. A short plan for the browser recipe.

## How to work (the owner's global rules apply; CLAUDE.md has them all)
- Other sessions work in this repo (Ianitor job 4). Touch only the files this needs; commit only them.
- Decision numbers: Ianitor's own sequence (find the last one in its records). Two or more choices: one decision page
  (skill decision-page). Questions in plain text, last in the reply.
- Edits with backslashes: Edit/Write tools, not heredocs. Syntax check and tests before every commit; git hooks as the
  repo has them.
- Scratch in the build machine's scratch folder (app-mover). No network shares without his approval.
- Roll over with a handover file at about 250k context.
