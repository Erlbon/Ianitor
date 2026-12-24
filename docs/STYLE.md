# How we write Ianitor's text

Ianitor follows the writing rules of every Erlbon repository:
[STYLE.md in Erlbon/.github](https://github.com/Erlbon/.github/blob/main/STYLE.md). They are plain English, from the
writing rules of ASD-STE100 Simplified Technical English. This page adds Ianitor's own part.

Ianitor needs these rules more than most programs. Its users are technicians in many countries, and many of them read
English as a second language. Some of its steps destroy the data on a disk or change how a PC starts.

The rules apply to the text in the windows (labels, buttons, messages) and to the text files on the stick too.

## Who reads what

| Reader | Files | Rules |
|---|---|---|
| Users: people who build a stick and technicians who use it | `README.md`, `docs\`, the text in the windows, the text files on the stick | All the rules |
| Builders and developers | `CLAUDE.md`, `docs\DEVELOPING.md`, `dev\`, the `README.md` and notes in the tool folders (`owntools\`, `wifi\`, `theming\` and so on), `BUILD-NOTES.md` | Developer text |
| Other makers | licence texts, sources we ship (`recuperabit\engine\`) | Not ours: do not change them |

## Warnings in the windows

A warning in a window comes before the button that does the step. It has the amber colour (#E8A33D) and an icon,
because an icon helps a technician who reads little English.

## Words that are hard to translate

These add to the shared list (rule 10):

<!-- vale off -->
| Do not write | Write |
|---|---|
| a Windows | a Windows installation |
| put it on again | install it again |
| this PC's own Windows | the Windows on this PC |
<!-- vale on -->

The builder window uses "this PC's own Windows" as a name for one choice. That use is correct: write it in bold, as a
label (rule 5).

## Terms

<!-- vale off -->
| Use | Do not use | What it is |
|---|---|---|
| Ianitor | | the project |
| IanitorPE | Ianitor PE, Ianitor-PE | the rescue stick |
| the builder | | the window that makes IanitorPE |
| the work folder | | the folder for downloads, the build and the logs |
| the stick | the USB-stick, the key | the USB stick with IanitorPE |
| Windows PE | WinPE (in text) | Microsoft's small Windows that IanitorPE is built on |
| RodaPE | | the desktop of IanitorPE |
| Disk Generalmajor | Disk General | the disk tool |
| Viper (disk wiper) | Footgun | the tool that destroys all the data on a disk |
| Litmus (fake drive check) | | the check for fake USB sticks and SD cards |
| Salvage (recover formatted disk) | | the tool that gets files back from a formatted disk |
| Effigi | | the tool that copies a failing disk to a new one |
| TestDisk-I, PhotoRec-I | | our builds of TestDisk and PhotoRec, with our windows |
| PEroxide dejunker | | the cleaner, built on BleachBit |
| Wi-Fi | wifi, WiFi | (Microsoft's own name "Native WiFi" is correct) |
| BitLocker | Bitlocker | |
<!-- vale on -->

The first time a tool name comes in a text, give its job in brackets: "Viper (disk wiper)". After that, the name
alone is enough.

## Commit messages

As the shared rules say: `part: what changed (job numbers)`. The part is a tool name (`Virus scan`, `TestDisk-I`),
`builder`, `dev`, `docs`, `tools` or `README`. A release commit is `Release Ianitor <version> (tag <tag>)`.

## How the check works

The shared **Docs style** check runs on each pull request that changes Markdown. It adds notes to the changed lines,
and it never stops a merge. See "How the check works" in the shared STYLE.md.

- `.vale.ini` says which files are user text and which are developer text. Its `Packages` line names the version of
  the shared rules (the tag `style-v2`).
- Ianitor's own rules are in `.vale\styles\Ianitor\`: the terms above, and the words that are hard to translate.
- To check on your own PC: get Vale from vale.sh. In the repository folder, run `vale sync` once, then
  `vale README.md`.
- When a name changes, add it to the terms table above and to `.vale\styles\Ianitor\Terms.yml`.
