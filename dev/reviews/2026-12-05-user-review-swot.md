# Ianitor: a review from a user's point of view (2026-12-05)

A critical review of Ianitor from the point of view of someone who finds it for the first time, with a SWOT and a
comparison of technicians and ordinary users. Written by Claude (Claude Code) from the repository as of commit
`1efd1d0`, the README and `tools-manifest.json`.

**About the web page:** there isn't one yet. `https://erlbon.github.io/ianitor/` returns **404**. The site repo has no
Ianitor page, on GitHub or in the local copy, and the Roda page says "Ianitor is not public yet". The README links to
that dead URL, and its first image (`art/screenshots/desktop-menu.png`) isn't in the repo either. So what a visitor
sees today is a broken link and a broken picture. This review uses the README as the landing page.

## Verdict

**It's interesting, not useless, but right now it's for technicians and enthusiasts.** The useful core is real: a
rescue stick that is clean on licences, has hash-checked downloads, is sorted by problem, and wraps hard tools
(ddrescue, TestDisk, PhotoRec, RecuperaBit) in plain-language windows with safety locks. Very few free Windows rescue
kits can say all of that.

For an ordinary user, the "build it yourself" step makes it nearly unusable as shipped. They need an ADK, about 20 GB
of disk, a 4.4 GB Windows download, admin rights and a Secure Boot decision. Most people looking for a rescue stick
want an ISO now, often from a second PC, while their own PC is broken.

## SWOT

### Strengths

- **Clean on licences.** Ianitor's own code is MIT, sources are shipped for the GPL parts, closed freeware is off by
  default, and no Microsoft code is redistributed. That's a real difference from Hiren's, Medicat and Strelec, which
  sit in a grey zone.
- **Downloads are checked against known hashes**, and pinget's signature is checked. That's trust you can explain.
- **The menu is sorted by problem** (Disks / Windows / Hardware), not by tool name. That's the right mental model.
- **Unusually strong safety design.** Wipes and stick writes need a typed confirmation, Startup doctor's changes can
  be undone, the virus quarantine has undo, and PEroxide shows a preview first.
- **Rare features with their own windows:** Effigi (ddrescue cloning a failing disk to a new one), Salvage
  (recovering a formatted disk), patched TestDisk and PhotoRec with simple front ends, Litmus (fake-drive check) and
  Licence mover.
- **It works offline.** Virus signatures go onto the stick, drivers can go in a folder, and Wi-Fi is injected.
- **It's tested:** each tool has its own tests and there's a VM boot test.
- **Choosing the 2023 Secure Boot certificate is timely,** because Microsoft's 2011 certificates are being phased out.

### Weaknesses

- **Building it is a wall:** about 20 GB, ADK, Windows image, admin rights, and 30+ minutes before the user has
  anything.
- **There's no public face:** private repo, 404 page, no screenshots, no demo video. People can't judge it before
  investing an hour.
- **The names are clever but hard to search and guess.** "Ianitor", "Disk Generalmajor", "Viper", "Effigi",
  "Litmus", "PEroxide", "Salvage", "-I" builds. Also, `ClearcodeHQ/ianitor` already shows up when you search GitHub
  for the name.
- **The README mixes audiences.** User steps, PowerShell commands, a file table and licence notes are all on one page.
- **It asks ordinary users questions they can't answer:** 2011 or 2023 Secure Boot, extra drivers, closed freeware.
- **It's made by one person in spare time.** A user rescuing their data wants to know the project will still be there
  next year.
- **The windows are written in PowerShell.** That's fine, but it can feel slow or less native than the C# or native
  tools in other rescue kits.

### Opportunities

- **Be the trustworthy, licence-clean alternative** for IT shops, schools and companies that can't put Hiren's or
  Medicat on their networks.
- **Windows 10 end of support** brings a wave of reinstalls and migrations. Licence mover and Effigi fit exactly.
- **The Secure Boot certificate change** will leave other rescue sticks that won't boot. Ianitor already has the
  answer.
- **Make the builder "one click":** detect Secure Boot automatically, hide the advanced settings, and offer a "make it
  on a friend's PC" guide.
- **Ventoy-friendly ISOs**, Reddit's r/techsupport and r/sysadmin, and YouTube demos of Effigi and Salvage would bring
  the first users.
- **Send fixes back upstream** (TestDisk, PhotoRec) to build credibility with the people who make those tools.

### Threats

- **Hiren's, Medicat and Sergei Strelec are free, ready-made and well known.** Most users won't care about the
  licence difference.
- **Builds break over time.** Pinned hashes and download URLs break when upstream makers update, and Microsoft
  changes the ADK. Every build failure costs users.
- **Antivirus false alarms.** Account unlock, Licence mover (Windows, Office and BitLocker keys) and SAM editing look
  like hacking tools. Defender may flag the builder or the stick.
- **The trend works against offline repair.** BitLocker on by default, Pluton and cloud reset make it harder.
- **Trust from strangers is hard to win:** an unknown developer's script asks for admin rights and writes to disks.
- **Burnout or maintenance load** for a solo maker.

## Technician vs. ordinary user

| | **Technician / power user** | **Ordinary user** |
|---|---|---|
| **First reaction** | "A legal Hiren's with ddrescue in a GUI? Interesting." | "I have to build it? Where do I download it?" |
| **The build** | A one-time chore, and an advantage (reproducible, auditable) | A deal-breaker; often their only PC is the broken one |
| **ADK and licence story** | Understood and appreciated | Not relevant; it reads like an excuse |
| **Secure Boot 2011/2023, drivers** | Useful knobs | Confusing; they will guess wrong |
| **Tool names** | Fun once learned; they still want the real tool names | Scary or puzzling: "Viper" or "Footgun" near my disk? |
| **Menu sorted by problem** | Nice | **The single best thing for them** |
| **Plain-language windows** | Speeds up the work, but they'll want the full console (luckily it's there) | Essential; it's what makes TestDisk usable at all |
| **Typed confirmations** | Slightly annoying, accepted | Life-saving |
| **Account unlock / key finder** | Routine shop work | Powerful, with a risk of misuse or alarm |
| **Most valuable tools** | Effigi, TestDisk-I, Startup doctor, offline virus scan, Licence mover | Boot repair, Salvage/PhotoRec ("get my photos back"), Windows repair |
| **Trust signals they need** | Source, hashes, changelog, licences: all there | Screenshots, a video, "who made this", reviews: all missing |
| **Would they use it today?** | **Yes, if they find it** | **No**, unless a tech friend builds the stick for them |

## Priority fixes

1. **Publish the page** with screenshots and a 60-second video. Until then, nothing else matters to outsiders.
2. **Split the README** into "What it is / Get it" (users) and "Build details / Files" (developers).
3. **Pick Secure Boot automatically** or give clear advice, and hide the advanced options behind "Advanced".
4. **Put plain names first:** "Copy a failing disk (Effigi)", not "Effigi". Drop "footgun" from anything a user can
   see.
5. **Say "ask a tech friend to build it"** openly. Position it as a stick for technicians to make and hand out.
6. **Ask antivirus vendors to clear the builder before launch**, since some tools look like hacking tools.
