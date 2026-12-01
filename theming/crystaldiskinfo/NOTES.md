# CrystalDiskInfo theming - what is actually possible

Part of the Ianitor rescue-PE common graphical theme. Honest assessment; no ini keys
are invented here (several colour keys could not be confirmed without the staged binary,
so they are left to capture in the VM rather than guessed).

Staged binary: `DiskInfo64.exe` in the developer's local CrystalDiskInfo folder (`ToolPaths.crystaldiskinfo`)
(CrystalDiskInfo 9.9.5 Standard Edition, MIT, (C) 2008-2026 hiyohiyo).
Settings file (portable): `DiskInfo.ini` beside the exe.

## What the Standard Edition can and cannot do

- **Can:** `Function > Theme` switches between a few built-in region themes; `Function >
  Font` sets the UI font (can be set to **Calibri** for consistency). The health-state
  blocks are already colour-coded (blue/green = good, yellow = caution, red = bad), which
  is the valuable part and reads fine on any theme.
- **Cannot:** set an **arbitrary chrome colour** to the Ianitor slate `#171C27` / amber
  `#E8A33D`. The deeply-skinned look belongs to the Shizuku/Aoi/Kurei Kei editions (the ad
  editions we deliberately avoid). So Standard Edition will NOT match the palette pixel-for-
  pixel - it is a near-fit at best (Calibri + the darkest built-in theme), not a true skin.

## DECIDED Q40A (Erlend, 29 Nov): ship the best-effort near-fit now

Capture a real `DiskInfo.ini` (Calibri + darkest built-in theme) from the staged binary and
ship it; the real coherence comes later from the own health panel. Steps below.

## Near-term (cheap, honest)

1. On the staged `DiskInfo64.exe`: set Font = Calibri, pick the darkest-leaning built-in
   theme, turn off the update nag.
2. Copy the resulting `DiskInfo.ini` into this folder and ship it beside the exe at
   `X:\Program Files\CrystalDiskInfo\DiskInfo.ini`. That captures REAL keys, not guessed
   ones. (Do this in the VM pass that already has to confirm CDI's SMART reads in the PE -
   no extra boot; see findings.md "VM to verify: that SMART actually reads in the PE".)

(This was decision **Q40**; answered **A** - near-fit now.)

## The real coherence route (rebuild / reuse - see ../rebuild-plan.md)

CrystalDiskInfo is **MIT**, so unlike the closed black boxes we have two open routes to a
truly themed experience, both on the rebuild side of the plan:

- **Reuse its SMART engine** inside the planned Ianitor "components + temps + health" panel
  (decision 33C). The panel is ours, WinForms/native, so it wears the Ianitor theme by
  definition and shows the same at-a-glance health colours. This is the preferred end state
  and dissolves the chrome-colour problem entirely.
- **Rebuild CrystalDiskInfo from MIT source** to restyle its own chrome. Higher cost than
  reuse (it is an MFC/C++ app with a bespoke skinning system) for less payoff than folding
  its engine into our panel - noted in rebuild-plan.md as the lower-value option.

Until one of those exists, CDI stays a pragmatic near-fit (like DMDE / Partition Expert,
but open, so it is a *temporary* near-fit, not an accepted permanent exception).
