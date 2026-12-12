# Handover: Ianitor on LiberNT amd64, moving to erbo3b (11 Dec 2026, 15:45)

Written on the laptop for the work to go on on erbo3b with another client. Everything below was measured or
decided on the laptop up to 11 Dec 2026 15:45. `<scratch>` means the laptop's Claude scratch folder (under Temp).
Nothing there is in git unless this file says so.

## Our head goals

These are Erlend's words or decisions, with dates.

1. **A free rescue OS under Ianitor.** It replaces the x64 WinPE under Ianitor/RodaPE. It is a rescue OS, not a
   desktop OS: "a perfectly acceptable use. Launching a full-scale Desktop OS, perhaps less so" (7 Dec 2026).
2. **LiberNT is the base, amd64 only.** "We have discarded ReactOS and are using LiberNT" and "i386 is not
   interesting to us" (10 Dec 2026). LiberNT: https://github.com/LiberNT/LiberNT, our fork
   https://github.com/Erlbon/LiberNT. Never work on i386. Platform choices (x86/x64, BIOS/UEFI, build flavour)
   are Erlend's, asked first, never filed as facts.
3. **Not tied to the WinPE model.** "with LiberNT, there is no rationale why we should keep to a PE instance"
   (2607A, 10 Dec 2026). Ianitor's changes for LiberNT must not assume a PE (no wpeutil, winpeshl or wpeinit).
4. **What the rescue OS must run** is what our programs need: .NET, PowerShell 7, WinForms, WPF, Roda and
   Ianitor (recorded 7 Dec 2026 for the earlier fork; it is still the yardstick).
5. **Our own fast project, fixes offered back.** We never wait on upstream. A bug fix we make is offered to
   LiberNT as a pull request with a test that pins Windows 11's behaviour, AI use disclosed, and only posted after
   Erlend's yes for that one report or PR (1461A).

## Where things stand

### Ianitor (this repo)

- The LiberNT changes 2600-2607 are in main through PR #23, PR #26 and PR #27. The quick tests pass on the LiberNT
  amd64 live CD under BIOS and UEFI (10 Dec 2026). The host test is `tests\libernt\test-libernt.ps1`.
- Left from 2611A (work and log folders follow the system drive): `owntools\IanitorDiskSpace.ps1` line 630 skips
  the RAM disk only when the system drive is X:, and `IanitorTheme.ps1` line 36 (both copies) checks X: for Roda
  settings. Not fixed yet.

### LiberNT fork (https://github.com/Erlbon/LiberNT)

- **Partition type after a format: built, NOT verified.** Branch `fmifs-parttype`, commit cac80a73, on LiberNT
  master aa987f18.
  - Problem: a partition formatted as NTFS, FAT32 or FAT keeps type 0x06.
  - Windows 11, measured by Erlend on a 64 MB MBR VHD (10 Dec, 22:57 and 23:08): FormatEx itself sets NTFS 0x07,
    FAT32 0x0C, FAT 0x0E (exFAT 0x07; LiberNT has no exFAT formatter). diskpart's format and format.com do the same.
  - The change: `dll/win32/fmifs/format.c` sets the type after a good format; `base/system/diskpart/format.c`
    now formats through FormatEx (it called the file system DLL directly); the test
    `modules/rostests/apitests/fmifs/FormatEx.c` checks FAT32, FAT and NTFS through FormatEx and FAT32 and NTFS
    through `diskpart.exe`.
  - The previous version (fmifs only, commit 2d278ebc on `ci-fmifs`) was booted on 11 Dec, 13:47-13:49: old CD
    3 failures (all 0x06), new CD 50 checks, 0 failures. That run showed diskpart's own format still left 0x06,
    which cac80a73 fixes. cac80a73 itself was never built.
- **reg load / reg unload: waiting.** Branch `reg-load` d5dc7d04 adds both to reg.exe, with a test; booted 10 Dec
  (old CD fails 10 of 45, new CD 48 of 48, BIOS and UEFI); matches Windows 11. Erlend: "Can't this wait until we see
  if he reacts?" LiberNT already has two open PRs for it, #2329 and #2340. Post nothing; look at those two again
  when he asks.
- **Branches `ci-reg-load` and `ci-fmifs`** carry a trimmed GitHub build file. They are fork-only, never for
  upstream. `ci-fmifs` also has three empty "retrigger" commits from 11 Dec.
- **Issues already posted to LiberNT** after Erlend's yes (10 Dec): #2319 (reg.exe has no load/unload) and
  #2321 (dism.exe has no /Image servicing).

### No GitHub builds

GitHub stopped running workflows on the fork on 11 Dec ("Workflows are not currently being run on this fork due to
the scale of GitHub Actions usage"). Five builds of about an hour each in ten hours did it. Erlend: "I have said
before that private repos can never run CI, due to this." So LiberNT is built **locally** from now on (see below),
and GitHub Actions is not used for it.

## What to download and set up on erbo3b

1. **Git, GitHub CLI (`gh`) and Windows PowerShell 5.1** (in Windows). Log `gh` in as Erlbon. Python 3 for the
   small helper steps.
2. **Clone this repo** (Erlbon/Ianitor) and switch its hooks on: `git config core.hooksPath .githooks`. The
   pre-push hook runs `tests\run-all.ps1`.
3. **Clone the fork:** `git clone https://github.com/Erlbon/LiberNT` and fetch the branches `fmifs-parttype`,
   `reg-load`, `ci-fmifs`, `ci-reg-load`. Add upstream: `git remote add upstream https://github.com/LiberNT/LiberNT`.
   Fork commits use Erlend's GitHub no-reply address, never a real email.
4. **A LiberNT build machine (Linux, or Ubuntu in WSL):** not tried yet on any of our machines. It is the same as
   the fork's `.github/workflows/build.yml`:
   - `apt-get install cmake ninja-build flex bison ccache wget xz-utils tar python3-mako python3-yaml
     python3-packaging glslang-tools msitools` (plus `cppcheck` for the AGENTS.md check);
   - RosBE: `sh rosbe-unix-bootstrap.sh` from https://github.com/LiberNT/libernt-build-toolchain (installs to
     `~/.local/opt/rosbe`), then `. ~/.local/opt/rosbe/rosbe-env.sh`;
   - live CD (release): `./configure.sh --release --clang -a amd64 -DREACTOS_TARGET_NT=0xA00
     -DBOOTLOADER_WIM_RAMDISK=ON -DENABLE_LNTWEB=ON -DBOOTLOADER_DEBUG_PORT=FILE -DENABLE_RDPSERVER=ON
     -DRDPSERVER_FROM_SOURCE=ON -DENABLE_CCACHE=1`, then `ninja -C <outdir> submodules` and
     `ninja -C <outdir> liberntiso`;
   - tests (debug): `./configure.sh --clang -a amd64 -DREACTOS_TARGET_NT=0xA00 -DENABLE_ROSTESTS=1
     -DENABLE_CCACHE=1`, then `ninja -C <outdir> submodules` and `ninja -C <outdir> fmifs fmifs_apitest diskpart`.
   Disk space and build time are not measured.
5. **QEMU for Windows with WHPX.** Switch on the Windows feature "Windows Hypervisor Platform". The laptop used
   QEMU 11.1.93 (1.2 GB folder, with `edk2-x86_64-code.fd` for UEFI) and a `mkisofs.exe`. KVM inside WSL2 does NOT
   run LiberNT amd64 (tested 10 Dec: "KVM: entry failed, hardware error 0x0"), so VM runs stay on WHPX.
6. **Copy from the laptop** (none of it is in git). All of it is packed in one zip on the laptop,
   `<scratch>\erbo3b-carry\erbo3b-carry.zip`, with a read-me; on erbo3b it unpacks into the scratch folder there
   (D:, not C:):
   - the VM harness, `<scratch>\libernt-census\loop-amd64` (134 KB): `run.ps1`, `vm.ps1`, `qmp.ps1`,
     `launcher-live.cmd` and the `inner-live-*.cmd` files. Since 12 Dec its scripts find every path from their own
     folder, so the scratch folder can be on any drive as long as the layout is kept. QEMU and `mkisofs.exe` are
     expected under `<scratch>\defenestrator\` (see the read-me);
   - the notes: `<scratch>\ianitor-libernt-notes\HANDOVER.md`, `<scratch>\libernt-census\HANDOVER.md` and `RUNS.md`;
   - the Windows 11 measurements: `<scratch>\diskpart-type\` (scripts and results) and
     `<scratch>\libernt-fork-test\win11-baseline.*`;
   - the draft PR text for reg load: `<scratch>\libernt-fork-test\pr-body-upstream.md`, and the other two PRs'
     diffs in `others\`;
   - the old CD (the "unfixed" reference): `LiberNT-clang-amd64-release-47834c28f94.iso` in
     `<scratch>\libernt-census\img-amd64-live\`. The fixed CDs can be rebuilt.
   - Erlend's rules for the AI client: `%USERPROFILE%\.claude\CLAUDE.md` and the memory folder, if the new client
     is Claude Code; otherwise read the rules list at the end of this file.
7. **Downloads for the payloads:**
   - PowerShell 7.7.0 x64 (zip, .NET 11.0.0) from https://github.com/PowerShell/PowerShell/releases;
   - full ICU for LiberNT: `gh release download icu-72.1-1 -R LiberNT/LiberNT`, the amd64 zip and MSI. Without
     it no .NET program starts on the stock CD.

## Next steps, in order

1. Set up the local LiberNT build (step 4) and build the debug test targets of `fmifs-parttype`.
2. Run the new FormatEx test on the old CD 47834c28f94: it must fail. Command:
   `run.ps1 -Payload <payload> -Launcher launcher-live.cmd -Inner inner-live-fmifs.cmd -BootIso <old CD>
   -DataDiskMB 64` (64 MB, the size measured on Windows). The payload holds `fmifs_apitest.exe` and `COMMIT.txt`.
3. Build the live CD of `fmifs-parttype` and run the same test: it must pass, BIOS and UEFI (`-Uefi`). A fresh
   diskpart must read type 07 after diskpart's own format and after format.com.
4. cppcheck on the three changed files (the recipe in LiberNT's AGENTS.md).
5. Draft the LiberNT pull request (`fmifs-parttype` into LiberNT master): what was booted, the Windows 11
   comparison, cppcheck, AI use disclosed. Post only on Erlend's yes.
6. Open, Erlend's call: the start chain on LiberNT (2610, with the job that puts Ianitor into a LiberNT image);
   real hardware or a USB stick; Ianitor's own windows on LiberNT; a drive that reports device number 0xFFFFFFFF.

## Rules that come with the work

- amd64 only. Every result names its platform (amd64, BIOS or UEFI, which CD).
- No GitHub Actions for this work; build and test locally.
- Ianitor tests never show a window. Every action has a button; keys are only shortcuts.
- No drive paths in any file of this repo (`tests\builder\check.ps1` refuses them, and so does the pre-push hook).
- LiberNT's AGENTS.md: smallest change, a test that pins Windows 11's behaviour and fails on the unfixed code, no
  comments in code diffs, cppcheck on the changed files, commit subject `[COMPONENT]` with a Problem/Why/How body,
  no sleeps or timeouts in tests, never invent behaviour.
- Nothing is posted upstream (issue, PR, comment) without Erlend's yes for that one item.
- Ask Erlend before merging a pull request; on his yes, merge it and pull main.
- Every report carries clock times, read from the clock.
