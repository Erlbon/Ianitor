# Developer builds (how Ianitor itself is tested)

Ianitor's own test builds go through the same builder and engine as a user's, never a separate script, so every test
round also tests what users get. The **Developer** section of the builder window holds:

- the build switches:
  - no Wi-Fi;
  - the stock Aero look;
  - RodaPE as the PE shell (an experiment);
  - the boot overlay that lets `\ianitorpe\override` on the stick replace PE scripts (the developer test loop, never in a
    user's build);
  - the planned tools in the IanitorPE menu, dimmed and marked "planned";
  - the test agent on COM1 (for test rounds in a virtual machine);
- local builds to use instead of downloads, for any tool (for example your own RodaPE publish folder);
- **Load settings...** and **Save settings as...**, so a test setup is one file. The engine reads that file
  without the window.

```powershell
powershell -File Build-Ianitor.ps1 -Settings <your test settings.json>
```

A release build refuses the boot overlay, the planned tools and the test agent. So does a stick that is given away.

The scripts in this folder run the VM test rounds. Their local folders come from ONE file,
`ianitor-dev-settings.json` (copy `ianitor-dev-settings.example.json` to start). `Run-IanitorVm.ps1 -BuilderStick`
boots what a user gets (a VHDX written by MakeWinPEMedia /UFD); `-FromIso` boots the ISO.

## Talking to the PE in a test VM

A developer build with **Test agent on COM1** ticked (`Run-Round2.ps1` ticks it) carries `ianitor-agent.ps1`. At
boot it gives the PE's serial port the name COM1 and answers on it. `Run-IanitorVm.ps1` connects the VM's COM1 to
the host pipe `\\.\pipe\<VmName>-com1`, so from the host:

```powershell
powershell -File dev\Invoke-IanitorAgent.ps1 -Op wait
powershell -File dev\Invoke-IanitorAgent.ps1 -Op run -Command "dir X:\"
powershell -File dev\Invoke-IanitorAgent.ps1 -Op screen -Out <file.png>
```

The other requests are `read` (a file from the PE), `windows` (its open windows) and `roda` (a question to Roda's
control channel; RodaPE has none yet). The serial cable loses a few bytes now and then, so answers come in pieces
with a checksum, and lost pieces are fetched again.

`Invoke-IanitorVmOutside.ps1` works from outside the VM, with nothing inside it: the VM's screen, typing, keys and
the mouse (click, right click, double click, drag, scroll). Each VM program has its own adapter in `vm-outside\`;
Hyper-V is the first. Run both from an elevated shell, like `Run-IanitorVm.ps1`.

## Round 1's helpers on the stick (`vm-tests\`)

`vm-tests\` keeps the helpers of VM round 1 (4 and 5 Dec 2026), as a record and a start for the next round. Each
`.cmd` is one part of that round, copied to `<stick>\t\` and run in the PE with nothing to type; its comment says
which part. Their results and logs go to `<stick>\t\` or `<stick>\ianitorpe\logs\`. `td.ps1` damages a 2 GB
scratch disk for TestDisk-I (it touches only that one disk, and saves every byte it overwrites first) and
`prtest.ps1` checks that PhotoRec runs in the PE; both are worth keeping for later rounds.
