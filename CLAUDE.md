# Rules for working on this repository (Claude and other helpers)

These are the code rules of the Ianitor repo. The owner's working rules (how to ask questions, decision pages,
records) live outside the repo.

## Tests never put a window on the screen
- No flashes, no consoles, no refreshing test windows. Ever.
- Every window is built with `New-IanitorForm` (`owntools\IanitorCommon.ps1`). In test mode (`-RenderPng`,
  `-RenderAll`, or `IANITOR_TEST_OFFSCREEN=1`) it opens off screen at -20000,-20000, Opacity 0, not in the taskbar.
  Pictures use `DrawToBitmap`, never `CopyFromScreen`.
- A form made with `New-Object System.Windows.Forms.Form` must do the same in test mode. A test that drives a window
  without `-RenderPng` sets `$env:IANITOR_TEST_OFFSCREEN = '1'`.
- Child processes in tests: `Start-Process -WindowStyle Hidden`, or ProcessStartInfo with `CreateNoWindow`.
  `powershell.exe -WindowStyle Hidden` on its own still flashes a console.
- Any window a test still shows is a bug: fix it before the commit.

## Every action has a button
Keys are shortcuts only; no function key is ever the only way to do something.

## Scripts that run in Windows PE
- ASCII only. Parse-check every changed script and check it is ASCII.
- A build step that has never run against a real image is non-fatal.
- Groups by SID, never by name.

## Before every commit
- Run `tests\builder\check.ps1` with a full `-Work` path and look at its real exit code (never pipe it into something
  that hides the exit code). The pre-commit hook (`git config core.hooksPath .githooks`) only parses the staged files; the pre-push hook runs the check.
- No drive paths of the build machine in any file (not its temp folders, not its user profile); write "on the build machine"
  or a placeholder such as `<repo>`. check.ps1 refuses them, and the pre-push hook then blocks every push.
- Commit only your own files, by name. Commit messages go through a file (`git commit -F <file>`).
- Text with backslashes is written with an editor tool, not through a shell heredoc or echo (the backslashes turn
  into line breaks).

## Look and words
- Palette: slate #171C27, slate-dark #12171F, slate-rise #1E2535, line #313B4F, amber #E8A33D, text #E6E9EF, greyed
  text #A5ACBA. Calibri. An icon on everything (it helps technicians with weak English). Corners cut at 45 degrees, never rounded; thin double lines
  after headings and round a panel; what can be pressed looks raised; amber means selection, status or an alert, not
  decoration (Roda's design rules, 19 Dec 2026).
- Ianitor = the project, and the name the LiberNT CD shows; IanitorPE = the rescue stick. Nothing of ours is named after the shell Roda was forked from.
- Docs, window text and commit messages follow `docs\STYLE.md` (plain English, the STE writing rules, the terms list).

## Versions
Date + daily release number, only on releases: "2026-12-05#01" in the app, tag `v2026-12-05-01`, made with
`dev\New-IanitorRelease.ps1`. Every other build says "development build". Tools releases use tags `tools-YYYY-MM-DD`.
