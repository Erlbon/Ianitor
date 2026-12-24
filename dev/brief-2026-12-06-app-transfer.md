# Brief: App Transfer in Ianitor (6 Dec 2026 23:39)

## What the owner decided
- 4 Dec 2026, 1185A: Ianitor gets **App Transfer**, a tool of its own, working with W11PPI's software stage. Its tile
  is already in the IanitorPE menu, marked Planned (pe\panel\ianitor-menu.ps1, key `apptransfer`, "List this PC's
  programs, for the new Windows to install").
- 4 Dec 2026, answers 1370-1387: the hand-off format. The spec is `docs/app-transfer-handoff.md` in w11ppi
  (Erlbon/w11ppi main; read it with `git -C <w11ppi checkout> show origin/main:docs/app-transfer-handoff.md`, the local
  checkout is behind and must not be pulled or changed). It is "format 1". W11PPI's reader, wizard card and runner are
  built against it (commit 90c6a30). The answers file itself is on the laptop, not on this PC.
- 6 Dec 2026 23:38: the name is **App Transfer**, never "app mover". 24C on the 6 Dec w11ppi page (app mover inside
  Licence mover, programs.json) was asked without knowing 1185A and is REPLACED by it.

## The task
1. Build the App Transfer tool and its window, as the 4 Dec spec says: it reads this PC's programs (live, or a dead
   install's SOFTWARE hive in IanitorPE), matches them, lets the user see and change the ticks, and writes the hand-off
   folder `\w11ppi\app-transfer\<PC>-<date>\` with `<PC>-<date>.json` (format 1), the `.winget.json` and
   `Install these programs.cmd` on a W11PPI or Ianitor stick, exactly as the spec says (sections 1-5).
2. Reuse what was built today instead of starting over: the matching table `owntools\ianitor-apps.json` and the code in
   `owntools\IanitorAppMover.ps1` (commits 883f947, 209efb4). Move it into App Transfer and make it write format 1.
   Licence mover goes back to keys and the record: take out the programs.json part and its window section. Keep the
   tests (`tests\appmover`), renamed to App Transfer, and point them at format 1.
3. Take away the Planned mark on the tile when it works.
4. Write a format-1 hand-off for the test PC (live) into `<scratch>\app-transfer\handoff-test\` on the build machine, every row
   checked, and link it. Rules already decided: Greenshot is left out (Roda has a screen grabber); the Learning Machines
   apps (ArtCraft, GridCraft, PdfCraft, PhotoCraft, WordCraft), JustManager and Logi come out as "by hand"; drivers,
   runtimes and redistributables are left out.
5. Anything in the spec marked VERIFY, or a real choice the spec does not settle: a decision page (skill
   decision-page), numbered from Ianitor's own last question number. Do not re-ask anything 1370-1387 or 1185A decide.

Done means: the tile opens App Transfer; it writes a format-1 hand-off that w11ppi's reader accepts (check against the
spec and the reader in `git show origin/main:Deploy/AppTransfer-Lib.ps1`); Ianitor's tests pass; your own files are
committed and pushed on the branch that is checked out; links given to the owner.

## How to work (the owner's global rules apply; CLAUDE.md has them all)
- Another Ianitor session has uncommitted changes in this repo (Build-Ianitor.ps1, tests/builder/check.ps1 at 23:38).
  Do not touch, stage or commit those; commit only your own files, and if you must change one of them, ask first.
- Timestamps (date and local time from Get-Date) on records, handover entries, messages and status lines.
- Questions in plain text, last in the reply. Before asking anything, check the records for an answer.
- Edits with backslashes: Edit/Write tools, not heredocs. Syntax check and tests before every commit.
- Scratch in <scratch>\app-transfer on the build machine. No network shares without his approval.
- Your title says the project and what you do now. Roll over at about 250k with a handover; detach before archiving.
