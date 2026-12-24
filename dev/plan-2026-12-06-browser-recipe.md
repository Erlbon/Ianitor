# Plan: the browser settings recipe (the owner 25C, later), 6 Dec 2026

25C: programs first (done: Licence mover writes programs.json); settings later, one program at a time, the browsers
first: Opera, Chrome, Edge. This is only the plan. Every real choice in it goes on a decision page before anything is
built.

## What a Chromium browser keeps, and what can travel

All three are Chromium. Each profile is one folder:

| Browser | Profile folder (per user) |
| --- | --- |
| Chrome | `%LOCALAPPDATA%\Google\Chrome\User Data\<Default, Profile 1, ...>` (+ `Local State` one level up) |
| Edge | `%LOCALAPPDATA%\Microsoft\Edge\User Data\<Default, ...>` (+ `Local State`) |
| Opera | `%APPDATA%\Opera Software\Opera Stable` (settings, bookmarks, history) and `%LOCALAPPDATA%\Opera Software\Opera Stable` (cache only) |

| In the profile | Travels to a new Windows? |
| --- | --- |
| `Bookmarks` (JSON) | yes, plain file |
| `History`, `Favicons`, `Top Sites` (SQLite) | yes, plain files |
| `Preferences` (JSON) | yes |
| `Secure Preferences` | partly: its settings are signed with a key tied to the PC, so on a new PC Chrome may reset the protected ones (start page, search engine, extension list) and say "settings were changed". To test. |
| `Extensions`, `Local Extension Settings`, `Extension State` | yes; extensions from the store also come back by sync |
| `Sessions` / `Current Tabs` (open tabs) | yes, while the browser is closed |
| `Login Data` (passwords), `Cookies` (site logins), cards in `Web Data` | **no**: encrypted for the Windows user (DPAPI, and app-bound encryption in Chrome and Edge). A new Windows cannot read them. Passwords come back only by sync or an export. |

Chrome and Opera on the test PC are signed in and sync (25C note), so passwords, bookmarks, extensions and settings come back
by themselves. The recipe matters for **history** (synced only when "History" is on in the sync settings), the
settings that are not synced, open tabs, and Edge if it is not signed in.

## Steps (each one small, each one shown before it copies anything)

1. **Read-only survey on a live PC** (no copying): which browsers and profiles there are, their sizes, whether each is
   signed in and which sync types are on (from `Preferences`), the browser version. Licence mover shows it.
2. **Decision page** (numbers from Ianitor's sequence). Expected questions: which files (bookmarks + history + settings,
   or the whole profile minus the encrypted stores); whether to copy history even when sync has it; Edge without
   sign-in; where the copy goes (beside the record, on the stick, on the data drive).
3. **Save**: Licence mover copies the chosen files beside its record (`<PC>-browsers-<date>\Chrome\Default\...`), live
   or from a dead disk in IanitorPE (the profile folders are under `<drive>\Users\<name>\AppData`). The browser must be
   closed on a live PC (SQLite files are locked while it runs); the tool says so and waits.
4. **Put back** on the new Windows, before the browser's first start (else it makes a fresh profile first): w11ppi's
   first logon step, or an Ianitor button. Only into an empty or fresh profile; never over a profile in use.
5. **Test in the VM** with a real Chrome, Opera and Edge profile: history, bookmarks, extensions and settings after
   the move; what Secure Preferences resets.

programs.json does not change for this; the browser copy is a folder of its own beside the record. If w11ppi is to put
it back, that is a new agreement with the w11ppi session.

## Before the wipe of the test PC (now, no code)

Nothing above exists yet. If the owner wants his history kept from this install, the simplest safe step is to copy the
three profile folders (table above) with the browsers closed, along with the rest of the backup. The recipe can use
that copy later.
