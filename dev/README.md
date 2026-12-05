# Developer builds (how Ianitor itself is tested)

Ianitor's own test builds go through the same builder and engine as a user's, never a separate script, so every test
round also tests what users get. The **Developer** section of the builder window holds:
- the build switches: no Wi-Fi, the stock Aero look, RodaPE as the PE shell (an experiment), and the boot
  overlay that lets `\ianitorpe\override` on the stick replace PE scripts (the developer test loop; never in a
  user's build);
- local builds to use instead of downloads, for any tool (for example your own RodaPE publish folder);
- **Load settings...** and **Save settings as...**, so a test setup is one file. The engine reads that file
  without the window:

```powershell
powershell -File Build-Ianitor.ps1 -Settings <your test settings.json>
```

The scripts in this folder run the VM test rounds. Their local folders come from ONE file,
`ianitor-dev-settings.json` (copy `ianitor-dev-settings.example.json` to start). `Run-IanitorVm.ps1 -BuilderStick`
boots what a user gets (a VHDX written by MakeWinPEMedia /UFD); `-FromIso` boots the ISO.
