<#
  ianitor-footgun.ps1 - Viper, "Disk wiper" (1209): the Ianitor disk wipe tool (decisions Q130-141, Erlend 1 Dec 2026).

  The name says what it is: a tool that makes it easy to shoot yourself in the foot. So it is the most careful thing
  on the stick:
    - no disk is ever selected for you; each disk has its own card and its own Wipe button
    - the IanitorPE stick, the disk the PE started from and the running system are refused (and, outside the PE, every
      disk except a virtual test disk)
    - each card shows model, serial, size, bus, partitions and any Windows on it (with its computer name)
    - you type a code (the last 6 characters of the serial, or a made-up code), then a 10-second countdown with a big
      STOP; the worker checks again that it is the same disk right before it writes
    - every wipe is checked (a sample always, every sector when ticked) and leaves a certificate in <stick>\ianitorpe\logs
  Every action is a visible button; keys are only shortcuts.
  The disk suite (4 Dec 2026): the cards are the shared disk card and list (IanitorDiskCard.ps1, 1421A) with Viper's
  own lines, refusals and one Wipe button per card; a refused disk is in the dim "Cannot be used:" list with its reason.
  A disk another tool is using is refused and says by what (1426A); the worker writes its own "in use" note.

  Usage:
    ianitor-footgun.ps1                      the window: nothing chosen (Q130-141)
    ianitor-footgun.ps1 -Disk N [-DiskKey K] [-From <tool>] [-FromPid P]
                                             the window with disk N chosen and the others folded away behind "Change
                                             disk..." (Disk Generalmajor's "Wipe this disk...", 1422A 1425A). The Wipe button,
                                             the typed code, the countdown with STOP and the worker's checks are the
                                             same as always. A disk that is refused (or is not the disk the sender meant
                                             any more, -DiskKey) is never chosen: the list stays folded on its greyed
                                             card, with the reason (1500 1501).
    ianitor-footgun.ps1 -Probe               no UI: each disk, why it is refused or how it would be wiped (read-only)
    ianitor-footgun.ps1 -FakeDisks <json>    test disks whose targets are FILES (never a real disk)
    ianitor-footgun.ps1 -FakeDisks <json> -RenderPng <png> [-RenderState list|confirm|countdown|running|done|refused]
                        [-RenderDisk N] [-TestWidth W] [-TestHeight H]      draw the window to a PNG and exit

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1, IanitorCommon.ps1, IanitorDiskShared.ps1,
  IanitorDiskCard.ps1, IanitorWipe.ps1, IanitorWipeWorker.ps1.
#>
[CmdletBinding()]
param(
    [switch]$Probe,
    [string]$FakeDisks,
    [string]$RenderPng,
    [ValidateSet('list', 'confirm', 'countdown', 'running', 'done', 'refused')]
    [string]$RenderState = 'list',
    [int]$RenderDisk = -1,
    [int]$TestWidth = 0,
    [int]$TestHeight = 0,
    # 1422A: the disk Disk Generalmajor's "Wipe this disk..." came with (its number); -1 = nothing chosen (Q130-141)
    [int]$Disk = -1,
    # 1501: the disk's key (Get-IanitorDiskKeyArg) as the sender saw it; a different disk under that number is refused
    [string]$DiskKey = '',
    # the tool that opened Viper (Get-IanitorDiskToolArgs passes both); only named in the window's first line
    [string]$From = '',
    [int]$FromPid = 0,
    [string]$SelfTest,   # test only, needs -FakeDisks: clicks through the real window and writes the results here
    # test only: which -SelfTest run. flow = wipes on the test files; handoff = -Disk N chosen and folded; refused =
    # -Disk N on a refused disk; inuse = a disk another tool is using (the test writes the note first)
    [ValidateSet('flow', 'handoff', 'refused', 'inuse', 'changed')]
    [string]$SelfTestCase = 'flow'
)

$ErrorActionPreference = 'Stop'
# the shared theme sits beside this script in the PE; in the repo it is in ..\owntools (older layout: ..\ianitor-owntools)
$script:FgShared = $PSScriptRoot
foreach ($cand in @('owntools', 'ianitor-owntools')) {
    if (Test-Path (Join-Path $script:FgShared 'IanitorTheme.ps1')) { break }
    $script:FgShared = Join-Path (Split-Path -Parent $PSScriptRoot) $cand
}
. (Join-Path $script:FgShared 'IanitorTheme.ps1')
. (Join-Path $script:FgShared 'IanitorCommon.ps1')
# 535B: the shared read-only file-system probe (names ext4, ZFS, LUKS ... where Windows says "Unknown")
if (Test-Path -LiteralPath (Join-Path $script:FgShared 'IanitorProbe.ps1')) { . (Join-Path $script:FgShared 'IanitorProbe.ps1') }
. "$PSScriptRoot\IanitorWipe.ps1"
# 1421A: the shared disk card and list (window parts; it loads IanitorDiskShared.ps1 when IanitorWipe did not)
if (-not $Probe) { . (Join-Path $script:FgShared 'IanitorDiskCard.ps1') }

$script:FgHere = $PSScriptRoot
$script:FgFake = [bool]$FakeDisks

function Test-FgAdmin {
    try {
        $id = [System.Security.Principal.WindowsIdentity]::GetCurrent()
        return (New-Object System.Security.Principal.WindowsPrincipal($id)).IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { return $false }
}

function Get-FgAllDisks {
    # finding 5 (3 Dec 2026 round): each disk's own ID (GPT GUID / MBR signature) for its card, read with the list;
    # test disks get none (the host's IDs must not show on them)
    $script:FgIds = @{}
    if ($script:FgFake) { return @(Get-FgFakeDisks -Path $FakeDisks) }
    if (Get-Command Get-IanitorDiskIds -ErrorAction SilentlyContinue) { try { $script:FgIds = Get-IanitorDiskIds } catch { } }
    return @(Get-FgDisks)
}

# ---------------------------------------------------------------------------
# -Probe: read-only report
# ---------------------------------------------------------------------------

if ($Probe) {
    'Viper - disks (read-only report; nothing is written)'
    'In the PE: ' + (Test-FgIsPe) + '   elevated: ' + (Test-FgAdmin) + '   PE source drive: ' + (Get-FgPeSourceLetter)
    ''
    foreach ($d in (Get-FgAllDisks)) {
        (Get-FgDiskLine $d) + '   serial "' + $d.Serial + '"   media ' + $d.Media
        if (@($d.Refuse).Count) { foreach ($r in $d.Refuse) { '   REFUSED: ' + $r } ; ''; continue }
        $m = Get-FgMethods $d
        '   firmware erases: ' + $(if ($m.Firmware.Count) { ($m.Firmware | ForEach-Object { $_ + $(if ($m.Blocked.ContainsKey($_)) { ' (blocked: ' + $m.Blocked[$_] + ')' } else { '' }) }) -join ', ' } else { 'none found' })
        '   default: ' + $(if ($m.Default) { Get-FgMethodName $m.Default } else { '(none: the card explains and offers "Overwrite anyway")' })
        $hid = Get-FgHiddenArea $d
        if ($hid.Hpa) { '   HPA: ' + (Format-FgDiskSize $hid.Hpa) + ' hidden' }
        if ($hid.Dco) { '   DCO: ' + (Format-FgDiskSize $hid.Dco) + ' hidden' }
        if ($d.ProbeNote) { '   probe: ' + $d.ProbeNote }
        ''
    }
    return
}

# ---------------------------------------------------------------------------
# Drawing: the logo and the icons (all drawn in code, so nothing binary ships; same icon for the same thing)
# ---------------------------------------------------------------------------

$script:FgIconCache = @{}

function New-FgLogoBitmap {
    # the logo (Erlend 5 Dec 2026, 1662A, the wiper is named Viper): Effigi's amber disc with a snake's head on top of it, big and
    # low, covering a good part of the disc. Slate square, amber disc, teal head, as the other tools of Disk Generalmajor.
    # Drawn 8 times larger and scaled down, as the other own icons (art\Make-FamilyIcons.ps1 draws the rest of the family).
    param([int]$Size)
    $big = 8 * $Size; $b = New-Object System.Drawing.Bitmap($big, $big)
    $g = [System.Drawing.Graphics]::FromImage($b); $g.SmoothingMode = 'AntiAlias'; $g.PixelOffsetMode = 'HighQuality'
    $g.ScaleTransform($big / 100.0, $big / 100.0)
    $slate = [System.Drawing.Color]::FromArgb(255, 0x17, 0x1C, 0x27)
    $amT = [System.Drawing.Color]::FromArgb(255, 0xF6, 0xC7, 0x6A); $amB = [System.Drawing.Color]::FromArgb(255, 0xE8, 0xA3, 0x3D)
    $teT = [System.Drawing.Color]::FromArgb(255, 0x48, 0xF0, 0xD4); $teB = [System.Drawing.Color]::FromArgb(255, 0x1A, 0xAE, 0xB8)
    $cx = 50.0; $cy = 69.0; $r = 30.0
    $s = 1.35; $top = 10.0
    $dark = New-Object System.Drawing.SolidBrush $slate
    $disc = New-Object System.Drawing.Drawing2D.LinearGradientBrush ((New-Object System.Drawing.PointF(0, ($cy - $r))), (New-Object System.Drawing.PointF(0, ($cy + $r))), $amT, $amB)
    $head = New-Object System.Drawing.Drawing2D.LinearGradientBrush ((New-Object System.Drawing.PointF(0, $top)), (New-Object System.Drawing.PointF(0, ($top + 33 * $s))), $teT, $teB)
    $eye = New-Object System.Drawing.SolidBrush $amT
    try {
        $g.FillRectangle($dark, 0, 0, 100, 100)
        $g.FillEllipse($disc, [single]($cx - $r), [single]($cy - $r), [single](2 * $r), [single](2 * $r))
        $g.FillEllipse($dark, [single]($cx - 7), [single]($cy - 7), 14.0, 14.0)
        $g.FillEllipse($eye, [single]($cx - 4.8), [single]($cy - 4.8), 9.6, 9.6)
        $g.FillEllipse($dark, [single]($cx - 2.4), [single]($cy - 2.4), 4.8, 4.8)
        # the head, seen from the front: local points (u across, v down) scaled by 1.35 and set at the top of the disc
        $mk = { param($flat) $o = New-Object 'System.Collections.Generic.List[System.Drawing.PointF]'; for ($i = 0; $i -lt $flat.Count; $i += 2) { $o.Add((New-Object System.Drawing.PointF([single]($cx + $flat[$i] * $s), [single]($top + $flat[$i + 1] * $s)))) }; , $o.ToArray() }
        $g.FillPolygon($dark, (& $mk @(-22, 8, -12, -4, 12, -4, 22, 8, 16, 27, 7, 37, -7, 37, -16, 27)))
        $g.FillPolygon($head, (& $mk @(-18, 8, -10, 0, 10, 0, 18, 8, 13, 24, 5, 33, -5, 33, -13, 24)))
        foreach ($sg in -1, 1) {
            $g.FillEllipse($dark, [single]($cx + ($sg * 8.5 - 3.2) * $s), [single]($top + 8 * $s), [single](6.4 * $s), [single](8.5 * $s))
            $g.FillEllipse($eye, [single]($cx + ($sg * 8.5 - 1.4) * $s), [single]($top + 10.5 * $s), [single](2.8 * $s), [single](4.4 * $s))
        }
        $g.FillEllipse($dark, [single]($cx - 4.2 * $s), [single]($top + 26 * $s), [single](2.2 * $s), [single](2.6 * $s)); $g.FillEllipse($dark, [single]($cx + 2 * $s), [single]($top + 26 * $s), [single](2.2 * $s), [single](2.6 * $s))
    } finally {
        $dark.Dispose(); $disc.Dispose(); $head.Dispose(); $eye.Dispose(); $g.Dispose()
    }
    $bmp = New-Object System.Drawing.Bitmap($Size, $Size); $g2 = [System.Drawing.Graphics]::FromImage($bmp)
    $g2.InterpolationMode = 'HighQualityBicubic'; $g2.PixelOffsetMode = 'HighQuality'
    $g2.DrawImage($b, 0, 0, $Size, $Size); $g2.Dispose(); $b.Dispose()
    return $bmp
}

function New-FgIcon {
    # one small icon, drawn on a 16-unit grid. Kinds: disk serial parts windows method check warn bad ok stop log
    # refresh clock usable hidden info wipe close
    param([string]$Kind, [int]$Size = 16, $Color = $null)
    if ($null -eq $Color) { $Color = $IanitorTheme.Amber }
    $key = $Kind + ':' + $Size + ':' + $Color.ToArgb()
    if ($script:FgIconCache.ContainsKey($key)) { return $script:FgIconCache[$key] }
    if ($Kind -eq 'wipe') { $b = New-FgLogoBitmap $Size; $script:FgIconCache[$key] = $b; return $b }
    $bmp = New-Object System.Drawing.Bitmap($Size, $Size); $g = [System.Drawing.Graphics]::FromImage($bmp)
    if ($Kind -like 'role-*') {   # 533A: the partition roles, drawn by the shared IanitorCommon.ps1 (same icons as Disks)
        Invoke-IanitorRoleIcon -G $g -Role $Kind.Substring(5) -X 0 -Y 0 -Size $Size -Color $Color
        $g.Dispose(); $script:FgIconCache[$key] = $bmp; return $bmp
    }
    $g.SmoothingMode = 'AntiAlias'
    $k = $Size / 16.0
    $pen = New-Object System.Drawing.Pen($Color, [float][Math]::Max(1.2, 1.4 * $k)); $pen.LineJoin = 'Round'
    $br = New-Object System.Drawing.SolidBrush($Color)
    function P([double]$v) { return [float]($v * $k) }
    switch ($Kind) {
        'disk' {
            $g.DrawEllipse($pen, (P 2), (P 1.5), (P 12), (P 4)); $g.DrawLine($pen, (P 2), (P 3.5), (P 2), (P 12.5))
            $g.DrawLine($pen, (P 14), (P 3.5), (P 14), (P 12.5)); $g.DrawArc($pen, (P 2), (P 10.5), (P 12), (P 4), 0, 180)
        }
        'serial' { foreach ($x in 2, 4, 5.5, 8, 9.5, 12, 14) { $g.DrawLine($pen, (P $x), (P 3), (P $x), (P 13)) } }
        'parts' {
            $g.DrawRectangle($pen, (P 1), (P 4), (P 14), (P 8))
            $g.DrawLine($pen, (P 5), (P 4), (P 5), (P 12)); $g.DrawLine($pen, (P 11), (P 4), (P 11), (P 12))
        }
        'windows' {
            foreach ($q in @(@(2, 2), @(8.5, 2), @(2, 8.5), @(8.5, 8.5))) { $g.FillRectangle($br, (P $q[0]), (P $q[1]), (P 5.5), (P 5.5)) }
        }
        'method' {
            $g.DrawEllipse($pen, (P 4.5), (P 4.5), (P 7), (P 7))
            for ($a = 0; $a -lt 360; $a += 45) {
                $rad = $a * [Math]::PI / 180
                $g.DrawLine($pen, (P (8 + 4.2 * [Math]::Cos($rad))), (P (8 + 4.2 * [Math]::Sin($rad))), (P (8 + 7 * [Math]::Cos($rad))), (P (8 + 7 * [Math]::Sin($rad))))
            }
        }
        'check' { $g.DrawEllipse($pen, (P 2), (P 2), (P 8.5), (P 8.5)); $g.DrawLine($pen, (P 9.2), (P 9.2), (P 14), (P 14)) }
        'warn' {
            $pts = [System.Drawing.PointF[]]@((New-Object System.Drawing.PointF((P 8), (P 1.5))), (New-Object System.Drawing.PointF((P 15), (P 14.5))), (New-Object System.Drawing.PointF((P 1), (P 14.5))))
            $g.DrawPolygon($pen, $pts); $g.DrawLine($pen, (P 8), (P 6), (P 8), (P 10)); $g.FillEllipse($br, (P 7.2), (P 11.4), (P 1.6), (P 1.6))
        }
        'bad' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 5), (P 5), (P 11), (P 11)); $g.DrawLine($pen, (P 11), (P 5), (P 5), (P 11)) }
        'ok' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 4.5), (P 8.5), (P 7), (P 11)); $g.DrawLine($pen, (P 7), (P 11), (P 11.5), (P 5)) }
        'stop' { $g.FillRectangle($br, (P 3), (P 3), (P 10), (P 10)) }
        'log' {
            $g.DrawRectangle($pen, (P 3), (P 1.5), (P 10), (P 13))
            foreach ($y in 5, 8, 11) { $g.DrawLine($pen, (P 5), (P $y), (P 11), (P $y)) }
        }
        'refresh' {
            $g.DrawArc($pen, (P 2.5), (P 2.5), (P 11), (P 11), 30, 290)
            $g.DrawLine($pen, (P 13.5), (P 2.5), (P 13.5), (P 6.5)); $g.DrawLine($pen, (P 13.5), (P 6.5), (P 9.5), (P 6.5))
        }
        'clock' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 8), (P 4), (P 8), (P 8)); $g.DrawLine($pen, (P 8), (P 8), (P 11), (P 10)) }
        'usable' { $g.DrawRectangle($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 8), (P 4.5), (P 8), (P 11.5)); $g.DrawLine($pen, (P 4.5), (P 8), (P 11.5), (P 8)) }
        'hidden' { $pen.DashStyle = 'Dash'; $g.DrawRectangle($pen, (P 1.5), (P 3), (P 13), (P 10)); $pen.DashStyle = 'Solid'; $g.FillRectangle($br, (P 10), (P 3), (P 4.5), (P 10)) }
        'info' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 8), (P 7), (P 8), (P 12)); $g.FillEllipse($br, (P 7.2), (P 3.8), (P 1.6), (P 1.6)) }
        'close' { $g.DrawLine($pen, (P 3), (P 3), (P 13), (P 13)); $g.DrawLine($pen, (P 13), (P 3), (P 3), (P 13)) }
        'back' {   # 1522: an arrow pointing left
            $g.DrawLine($pen, (P 13.5), (P 8), (P 3), (P 8)); $g.DrawLine($pen, (P 7.5), (P 3.5), (P 3), (P 8)); $g.DrawLine($pen, (P 3), (P 8), (P 7.5), (P 12.5))
        }
    }
    $pen.Dispose(); $br.Dispose(); $g.Dispose()
    $script:FgIconCache[$key] = $bmp
    return $bmp
}

function New-FgRow {
    # an icon BESIDE its words (the Ianitor rule), wrapping to the given width. Returns the row panel.
    param([string]$Icon, [string]$Text, $Color = $null, $IconColor = $null, [switch]$Bold, [int]$Width = 600, $Font = $null)
    $row = New-Object System.Windows.Forms.Panel; $row.BackColor = $IanitorTheme.SlateRise
    $row.Margin = New-Object System.Windows.Forms.Padding(0, 2, 0, 2)
    $pic = New-Object System.Windows.Forms.PictureBox; $pic.Size = New-Object System.Drawing.Size(18, 18)
    $pic.Location = New-Object System.Drawing.Point(0, 2); $pic.SizeMode = 'CenterImage'
    $ic = $IconColor; if ($null -eq $ic) { if ($Color) { $ic = $Color } else { $ic = $IanitorTheme.Amber } }
    $pic.Image = New-FgIcon -Kind $Icon -Size 16 -Color $ic; $row.Controls.Add($pic)
    $l = New-IanitorLabel -Text $Text; $l.BackColor = $IanitorTheme.SlateRise
    if ($Font) { $l.Font = $Font } elseif ($Bold) { $l.Font = $IanitorTheme.UiFontBold }
    if ($Color) { $l.ForeColor = $Color }
    $l.Location = New-Object System.Drawing.Point(24, 0); $l.MaximumSize = New-Object System.Drawing.Size(([Math]::Max(120, $Width - 26)), 0)
    $row.Controls.Add($l)
    $row.Size = New-Object System.Drawing.Size($Width, ([Math]::Max(22, $l.PreferredSize.Height + 2)))
    $row.Tag = $l
    return $row
}

function New-FgButton {
    # a button with its icon beside the words
    param([string]$Text, [string]$Icon, [int]$Width = 0, [int]$Height = 32, $IconColor = $null)
    $b = New-IanitorButton -Text $Text -Width 100 -Height $Height
    $b.Image = New-FgIcon -Kind $Icon -Size 16 -Color $IconColor
    $b.ImageAlign = 'MiddleLeft'; $b.TextImageRelation = 'ImageBeforeText'; $b.Padding = New-Object System.Windows.Forms.Padding(6, 0, 6, 0)
    if ($Width -le 0) { $Width = [System.Windows.Forms.TextRenderer]::MeasureText($Text, $b.Font).Width + 48 }
    $b.Width = $Width
    $b.Margin = New-Object System.Windows.Forms.Padding(0, 4, 8, 4)
    return $b
}

function New-FgButtonRow {
    $f = New-Object System.Windows.Forms.FlowLayoutPanel
    $f.FlowDirection = 'LeftToRight'; $f.WrapContents = $true; $f.AutoSize = $true; $f.AutoSizeMode = 'GrowAndShrink'
    $f.BackColor = $IanitorTheme.SlateRise; $f.Margin = New-Object System.Windows.Forms.Padding(0, 2, 0, 2)
    return $f
}

# ---------------------------------------------------------------------------
# State: one entry per disk
# ---------------------------------------------------------------------------

$script:FgCards = @{}       # disk number -> state
$script:FgList = $null
$script:FgForm = $null
$script:FgWorkDir = $null
# 1422A 1425A: opened with -Disk N, that disk is chosen and the others are folded away until "Change disk..." is
# pressed. Chosen only means "shown on its own": the Wipe button, the typed code, the 10-second countdown with STOP and
# the worker's checks are the same as on any card. -1 = nothing chosen (Q130-141: from Viper's own tile).
$script:FgChosen = -1; $script:FgChosenKey = ''; $script:FgFolded = $false; $script:FgListW = 0
# 1500 1501: the first read asks Resolve-IanitorHandOff about -Disk (FgAsked). Chosen = FgChosen. A refused or changed
# disk is NEVER chosen, but the list stays folded on its greyed card (FgFoldNumber) with the reason.
$script:FgAsked = -1; $script:FgFirstRead = $true; $script:FgHand = $null; $script:FgFoldNumber = -1
$script:FgChosenWhy = ''; $script:FgChosenBad = $true
$script:FgIntroDefault = 'Pick the disk yourself. Compare the model, serial, size and partitions on its card with the real drive. Your IanitorPE stick never appears here. After you press Wipe you type a code and see a 10-second countdown with a STOP button.'
$script:FgTrash = New-Object System.Collections.ArrayList

function Get-FgWorkDir {
    if ($script:FgWorkDir) { return $script:FgWorkDir }
    # the job and status files: X:\Windows\Temp in the PE; on the build laptop the test folder beside the tool
    # (test\out\work, kept out of git; scratch stays in the developer's own scratch folder, Erlend's rule)
    $d = Join-Path $script:FgHere 'test\out\work'
    if (Test-FgIsPe) { $d = Join-Path $env:SystemRoot 'Temp\ianitor-footgun' }   # 2611A: the live system's own temp folder
    New-Item -ItemType Directory -Force -Path $d | Out-Null
    $script:FgWorkDir = $d; return $d
}

function Get-FgCertDir {
    if ($script:FgFake) { $d = Join-Path $script:FgHere 'test\out\certs'; New-Item -ItemType Directory -Force -Path $d | Out-Null; return $d }
    $d = Get-FgLogDir
    # outside the PE with no stick (a VHDX test on the build laptop) there is no X:, so the test folder is used
    if ($d -eq ($env:SystemDrive + '\') -and -not (Test-FgIsPe)) { $d = Join-Path $script:FgHere 'test\out\certs' }
    try { if (-not (Test-Path $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null } } catch { $d = $env:SystemDrive + '\' }
    return $d
}

function Test-FgCertKept {
    # 281: is the certificate kept after a restart? Not when it goes to X: (RAM). Test disks: kept when a stick is in.
    param([string]$Path)
    if ($script:FgFake) { return [bool](@(Get-FgStickLetters).Count) }
    return -not ([string]$Path -like 'X:*')
}
$script:FgNoStickText = 'No stick found: the certificate is written to X:, which is lost when the PC restarts. Copy the certificate off before restarting.'

function New-FgState($Disk) {
    $m = $null; if (@($Disk.Refuse).Count -eq 0) { $m = Get-FgMethods $Disk }
    $code = Get-FgConfirmCode $Disk.Serial
    return @{
        Disk = $Disk; Methods = $m; Method = $(if ($m) { $m.Default } else { '' }); FullCheck = $false
        Mode = 'idle'; Code = $code.Code; CodeFromSerial = $code.FromSerial; CountEnd = $null
        JobFile = ''; StatusPath = ''; StopPath = ''; CertPath = ''; Status = $null; Proc = $null
        Card = $null; Inner = $null; UiCode = $null; Typed = ''
        UiPhase = $null; UiBar = $null; UiInfo = $null; UiStop = $null; UiCount = $null; Note = ''
    }
}

function Get-FgInUseText($D) {
    # 1426A: '' = no other tool is using this disk; else "In use: Effigi is copying from this disk (since 14:02). Wait
    # until it has finished." Viper writes, so a disk in use is refused whether the other tool reads or writes.
    if (-not (Get-Command Get-IanitorInUseText -ErrorAction SilentlyContinue)) { return '' }
    try { return [string](Get-IanitorInUseText -Disk $D -ForWriting $true -ExceptProcessId $PID) } catch { return '' }
}

function Get-FgWhyDisk($D, [string]$Mode = 'idle') {
    # why this disk cannot be wiped, '' = it can. Viper's own refusals (Get-FgDisks) first, the strongest one (the
    # card list shows one reason per disk; -Probe lists them all); then a disk another tool is using (1426A). A card
    # whose wipe is counting down or running is Viper's own work and keeps its card.
    if (@($D.Refuse).Count) { return [string]@($D.Refuse)[0] }
    if ($Mode -in @('idle', 'confirm')) { return (Get-FgInUseText $D) }
    return ''
}

function Get-FgWhy($St) { return (Get-FgWhyDisk $St.Disk $St.Mode) }

function Get-FgHandText {
    # 1522: the header's first words when the disk was chosen by the sender (Disk Generalmajor): "Disk 2 was chosen in Disk
    # General. Compare the model, serial, size and partitions on its card with the real drive."
    return ('Disk ' + $script:FgChosen + ' was chosen' + $(if ($script:FgFrom) { ' in ' + $script:FgFrom } else { '' }) + '. Compare the model, serial, size and partitions on its card with the real drive.')
}

function Set-FgIntro {
    # the header text: the hand-off sentence only while a disk is chosen and folded (never "Pick the disk yourself" and
    # "Disk 2 was chosen" together, 1522); every other time the plain one
    if (-not $script:FgIntro) { return }
    if ($script:FgChosen -ge 0 -and $script:FgFolded) {
        $script:FgIntro.Text = (Get-FgHandText) + ' Your IanitorPE stick never appears here. After you press Wipe you type a code and see a 10-second countdown with a STOP button.'
    } else { $script:FgIntro.Text = $script:FgIntroDefault }
}

function Unfold-FgList {
    # nothing chosen, nothing folded: every disk shows (Q130-141)
    $script:FgChosen = -1; $script:FgChosenKey = ''; $script:FgFolded = $false; $script:FgFoldNumber = -1; $script:FgHand = $null
}

function Resolve-FgChosen {
    # after every read of the disks. FIRST read: Resolve-IanitorHandOff decides about -Disk N (-DiskKey K) (1500 1501):
    #   chosen  = the disk is chosen and the list folds on it; the status line says so;
    #   refused / changed = the disk is NEVER chosen, the list folds on its greyed card with the reason (status = the line);
    #   missing = every disk shows, a red line. A disk that is refused stays refused: there is no way around it (1422A).
    # LATER reads keep the old guard: a chosen disk must still be there, still the same disk (Get-IanitorDiskKey) and
    # still allowed; if not, nothing is chosen any more, every disk shows, and the status line says why.
    $script:FgChosenWhy = ''; $script:FgChosenBad = $true
    if ($script:FgFirstRead) {
        $script:FgFirstRead = $false
        if ($script:FgAsked -lt 0) { return }
        $all = @(foreach ($k in @($script:FgCards.Keys)) { $script:FgCards[$k].Disk })
        $h = Resolve-IanitorHandOff -Disks $all -Number $script:FgAsked -DiskKey $DiskKey -From $From -Doing wipe -Why { param($d) Get-FgWhyDisk $d 'idle' }
        $script:FgHand = $h
        $script:FgChosenWhy = [string]$h.Line; $script:FgChosenBad = [bool]$h.Bad
        if ($h.State -eq 'chosen') {
            # the header (Set-FgIntro, 1522) already says "Disk N was chosen in Disk Generalmajor. Compare ..."; the status line
            # does not say it a second time, only how to see the others
            $script:FgChosenWhy = '"Change disk..." shows the other disks.'; $script:FgChosenBad = $false
            $script:FgChosen = $h.Asked; $script:FgChosenKey = Get-IanitorDiskKey $h.Disk; $script:FgFolded = $true; $script:FgFoldNumber = $h.Asked
        } elseif ($h.State -in @('refused', 'changed')) {
            $script:FgChosenKey = Get-IanitorDiskKey $h.Disk; $script:FgFolded = $true; $script:FgFoldNumber = $h.Asked
        } else { $script:FgHand = $null }
        return
    }
    $why = ''
    $n = $script:FgChosen
    if ($n -ge 0) {
        $st = $script:FgCards[[string]$n]
        if (-not $st) { $why = 'Disk ' + $n + ' was not found. Pick the disk yourself.' }
        else {
            $key = Get-IanitorDiskKey $st.Disk
            if ($script:FgChosenKey -and $key -ne $script:FgChosenKey) { $why = 'Disk ' + $n + ' is not the disk you came with any more (a disk was plugged in or out). Pick the disk yourself.' }
            else {
                $script:FgChosenKey = $key
                $r = Get-FgWhy $st
                if ($r) { $why = (Get-IanitorRefusalLine -Number $n -Doing wipe -Why $r) + ' Pick the disk yourself.' }
            }
        }
    } elseif ($script:FgFolded -and $script:FgFoldNumber -ge 0) {
        # folded on a refused (or changed) disk: it stays so while it is still that disk and still refused
        $n = $script:FgFoldNumber
        $st = $script:FgCards[[string]$n]
        if (-not $st) { $why = 'Disk ' + $n + ' was not found. Pick the disk yourself.' }
        elseif ($script:FgChosenKey -and (Get-IanitorDiskKey $st.Disk) -ne $script:FgChosenKey) { $why = 'Disk ' + $n + ' is another disk now (a disk was plugged in or out). Pick the disk yourself.' }
        elseif ($script:FgHand -and $script:FgHand.State -eq 'changed') { }
        elseif (-not (Get-FgWhy $st)) { $why = 'Disk ' + $n + ' can be used now. Pick the disk yourself.' }   # never chosen for you
    }
    if ($why) { Unfold-FgList; $script:FgChosenWhy = $why }
}

function Update-FgDisks {
    # reread every disk; a disk with a wipe in progress keeps its state (its card is not rebuilt from scratch)
    $busy = @{}
    foreach ($k in @($script:FgCards.Keys)) { $st = $script:FgCards[$k]; if ($st.Mode -in @('countdown', 'running')) { $busy[$k] = $st } }
    # 289 (first step): reading the disks takes a moment; show the wait cursor (computer names are cached in IanitorWipe)
    $oldCur = [System.Windows.Forms.Cursor]::Current; [System.Windows.Forms.Cursor]::Current = [System.Windows.Forms.Cursors]::WaitCursor
    try { $disks = Get-FgAllDisks } finally { [System.Windows.Forms.Cursor]::Current = $oldCur }
    $new = @{}
    foreach ($d in $disks) {
        $key = [string]$d.Number
        if ($busy.ContainsKey($key)) { $new[$key] = $busy[$key] } else { $new[$key] = New-FgState $d }
    }
    $script:FgCards = $new
    Resolve-FgChosen
    Set-FgIntro
    Build-FgList
    if ($script:FgChosenWhy) { Set-FgStatus $script:FgChosenWhy -Bad:$script:FgChosenBad }
}

# ---------------------------------------------------------------------------
# Cards
# ---------------------------------------------------------------------------

function Get-FgCardWidth {
    # cards use the whole width of the page (the Ianitor rule); the page scrolls as one
    $w = 668
    if ($script:FgRoot) { $w = $script:FgRoot.ClientSize.Width - 40 }
    return [Math]::Max(408, $w)
}
function Get-FgInnerWidth { return ((Get-FgCardWidth) - 28) }

function Build-FgList {
    # 1421A: the shared list (IanitorDiskCard.ps1): a card per disk that can be wiped, then ONE dim "Cannot be used:"
    # list with one reason per refused disk. 1425A: with a chosen disk, only its card and "Change disk...".
    # The whole list is rebuilt on every change of a card's mode (a handful of disks: quick). The old controls are taken
    # out at once and disposed after the click that caused the rebuild has finished (its button may be among them).
    $l = $script:FgList
    $focus = ''
    foreach ($k in @($script:FgCards.Keys)) {
        $s = $script:FgCards[$k]
        if ($s.UiCode -and -not $s.UiCode.IsDisposed -and $s.UiCode.Focused) { $focus = $k }
    }
    $l.SuspendLayout()
    while ($l.Controls.Count) { $c = $l.Controls[0]; $l.Controls.Remove($c); [void]$script:FgTrash.Add($c) }
    foreach ($k in @($script:FgCards.Keys)) { $s = $script:FgCards[$k]; $s.Card = $null; $s.Inner = $null; $s.UiCode = $null }
    $items = @(foreach ($k in @($script:FgCards.Keys | Sort-Object { [int]$_ })) {
        $st = $script:FgCards[$k]
        $why = Get-FgWhy $st
        # 1501: the disk under the asked-for number is not the disk the sender meant: greyed, with that reason
        if (-not $why -and $script:FgHand -and $script:FgHand.State -eq 'changed' -and [int]$st.Disk.Number -eq $script:FgFoldNumber) { $why = [string]$script:FgHand.Why }
        @{ Disk = $st.Disk; Why = $why; State = $st }
    })
    $cw = Get-FgCardWidth; $script:FgListW = $cw
    $empty = $(if ($items.Count) { 'No disk can be wiped here (see why below).' } else { 'No disks found.' })
    # 1500: folded on the asked-for disk, chosen or not: a refused one is its greyed card (NewCard gets the item with its Why)
    $y = Add-IanitorDiskList -List $l -Width $cw -Items $items -Empty $empty -Folded:($script:FgFolded -and $script:FgFoldNumber -ge 0) -ChosenNumber $script:FgFoldNumber `
        -OnUnfold {
            # "Change disk...": every disk shows and nothing is chosen any more, as from Viper's own tile (Q130-141)
            Unfold-FgList; Set-FgIntro
            Build-FgList; Update-FgLayout
            Set-FgStatus 'Every disk is shown. Nothing is chosen: pick the disk yourself and compare its card with the real drive.'
        } `
        -NewCard { param($it) if ($it.Why) { New-FgOffCard $it.State $it.Why } else { New-FgCard $it.State } }
    $l.Size = New-Object System.Drawing.Size($cw, [Math]::Max(1, $y))
    $l.ResumeLayout()
    if ($focus -and $script:FgCards[$focus].UiCode) { $tb = $script:FgCards[$focus].UiCode; [void]$tb.Focus(); $tb.SelectionStart = $tb.Text.Length }
    if ($script:FgTrash.Count -and $script:FgForm -and $script:FgForm.IsHandleCreated) {
        [void]$script:FgForm.BeginInvoke([System.Windows.Forms.MethodInvoker] {
            foreach ($x in @($script:FgTrash)) { try { $x.Dispose() } catch { } }
            $script:FgTrash.Clear()
        })
    }
}

function Add-FgToCard($St, $Ctl) {
    $St.Inner.Controls.Add($Ctl)
}

function Build-FgCard($St) {
    # a card's mode changed (idle, confirm, countdown, running, finished): the list is drawn again
    Build-FgList
}

function Get-FgIdLine($D) {
    # the shared card's ID line in Viper's words: the disk's own ID (finding 5: two look-alike disks differ by it;
    # test disks get none, the host's IDs must not show on them), the sector size and the serial (compare it with the
    # drive's label)
    $bits = @()
    if ($script:FgIds -and $script:FgIds.ContainsKey([int]$D.Number)) { $bits += [string]$script:FgIds[[int]$D.Number].Short }
    $ss = [int]$D.SectorSize; if ($ss -le 0) { $ss = 512 }
    $bits += ([string]$ss + '-byte sectors')
    $sn = ([string]$D.Serial).Trim()
    $bits += $(if ($sn) { 'serial ' + $sn } else { 'serial: the disk reports none' })
    return ($bits -join ', ')
}

function Get-FgPartsLine($D) {
    $parts = @($D.Partitions)
    if ($parts.Count -eq 0) {
        $pt = 'No partitions (the disk is blank, or it is new)'
        # 535B: no partition table, but the whole disk can still be a ZFS / LUKS / RAID member
        if ($D.PSObject.Properties['WholeId'] -and $D.WholeId) { $pt = 'No partitions, but the whole disk is ' + (Get-IanitorIdWhat $D.WholeId) }
        return $pt
    }
    $bits = @(); foreach ($p in $parts) {
        $s = ''; if ($p.Letter) { $s = $p.Letter + ': ' }
        $s += (Format-FgDiskSize $p.Size); $nm = Get-FgPartName $p; if ($nm) { $s += ' ' + $nm }
        $lb = $p.Label; if (-not $lb -and $p.PSObject.Properties['Id'] -and $p.Id -and $p.Id.Role -ne 'member') { $lb = $p.Id.Label }
        if ($lb) { $s += ' "' + $lb + '"' }
        $bits += $s }
    return ($parts.Count.ToString() + ' partition' + $(if ($parts.Count -ne 1) { 's' } else { '' }) + ':  ' + ($bits -join ',  '))
}

function Get-FgStripText($P) {
    # a partition's words on the card's bar: letter, the file system (or what the probe found, 535B) and the size
    $t = @(); if ($P.Letter) { $t += ($P.Letter + ':') }
    $nm = Get-FgPartName $P; if ($nm) { $t += $nm }
    $fr = ''; if (Get-Command Get-IanitorFreeText -ErrorAction SilentlyContinue) { $fr = Get-IanitorFreeText $P; if ($fr) { $fr = ', ' + $fr } }   # 2485A
    return ((($t -join ' ').Trim()) + '  ' + (Format-FgDiskSize $P.Size) + $fr)
}

function Set-FgBack($Ctl, $Color) {
    # Viper's rows are drawn on the raised colour; on a chosen card (a lighter colour) they take the card's colour.
    # The progress bar (dark) and the code box keep theirs.
    if ($Ctl.BackColor -eq $IanitorTheme.SlateRise) { $Ctl.BackColor = $Color }
    foreach ($x in @($Ctl.Controls)) { Set-FgBack $x $Color }
}

function New-FgCard($St) {
    # one disk that can be wiped: the shared card (badge, model, size, the partition bar, the ID line) with Viper's own
    # rows under it (any Windows and its computer name, hidden areas, the method, the code, the countdown, the progress)
    # and its own buttons: ONE "Wipe this disk..." per card, nothing pre-selected
    $d = $St.Disk; $cw = Get-FgCardWidth; $W = Get-FgInnerWidth
    # 1521: the card in confirm, countdown or running has the frame and the edge too, in red (the one being wiped);
    # the hand-off's chosen card keeps the amber one
    $busy = ($St.Mode -in @('confirm', 'countdown', 'running'))
    $chosen = (($script:FgChosen -ge 0 -and [int]$d.Number -eq $script:FgChosen) -or $busy)
    $accent = $(if ($busy) { $IanitorTheme.Bad } else { $null })
    $back = $(if ($chosen) { $IanitorTheme.SlateSel } else { $IanitorTheme.SlateRise })
    $inner = New-Object System.Windows.Forms.FlowLayoutPanel
    $inner.FlowDirection = 'TopDown'; $inner.WrapContents = $false; $inner.AutoSize = $true; $inner.AutoSizeMode = 'GrowAndShrink'
    $inner.BackColor = $IanitorTheme.SlateRise; $inner.Margin = New-Object System.Windows.Forms.Padding(0)
    $St.Inner = $inner
    $St.UiPhase = $null; $St.UiBar = $null; $St.UiInfo = $null; $St.UiStop = $null; $St.UiCount = $null; $St.UiCode = $null
    switch ($St.Mode) {
        'idle'      { Add-FgIdleRows $St $W }
        'confirm'   { Add-FgConfirmRows $St $W }
        'countdown' { Add-FgCountdownRows $St $W }
        'running'   { Add-FgRunningRows $St $W }
        'finished'  { Add-FgFinishedRows $St $W }
    }
    Set-FgBack $inner $back
    # 1502: "Windows found on C:, computer name SHOP-PC-07" is the card's own line (normal text, the identity a tech
    # checks against the PC)
    $card = New-IanitorDiskCard -Disk $d -Width $cw -NoIdLine -Lines @((Get-FgIdLine $d), (Get-FgPartsLine $d)) -WindowsLine (Get-IanitorWindowsLine $d.Windows) -Buttons @($inner) `
        -Chosen:$chosen -Accent $accent -PartText { param($p) Get-FgStripText $p } -Data @{ FgNumber = [int]$d.Number }
    $St.Card = $card
    return $card
}

function New-FgOffCard($St, [string]$Why) {
    # a disk that cannot be wiped but is shown as a card: the folded one the sender asked for (1500), greyed, with its
    # reason in red. No buttons: nothing here can start a wipe.
    $d = $St.Disk; $cw = Get-FgCardWidth
    $St.Inner = $null; $St.UiCode = $null
    $card = New-IanitorDiskCard -Disk $d -Width $cw -NoIdLine -Lines @((Get-FgIdLine $d), (Get-FgPartsLine $d)) -WindowsLine (Get-IanitorWindowsLine $d.Windows) -Why $Why `
        -PartText { param($p) Get-FgStripText $p } -Data @{ FgNumber = [int]$d.Number }
    $St.Card = $card
    return $card
}

function Add-FgIdleRows($St, [int]$W) {
    $d = $St.Disk; $m = $St.Methods
    $hid = Get-FgHiddenArea $d
    if ($hid.Hpa -gt 0 -and -not $St.HpaUnhidden) {
        Add-FgToCard $St (New-FgRow -Icon 'hidden' -Text ('Hidden space: ' + (Format-FgDiskSize $hid.Hpa) + ' at the end of this disk (HPA). It will be wiped only if you press "Unhide it first". The unhide lasts until you switch the PC off.') -Color $IanitorTheme.Warn -Width $W)
        $br = New-FgButtonRow; $b = New-FgButton -Text 'Unhide it first' -Icon 'hidden'; $b.Tag = $d.Number
        $b.Add_Click({ param($s, $e) Invoke-FgUnhide ([int]$s.Tag) }); $br.Controls.Add($b); Add-FgToCard $St $br
    }
    if ($hid.Dco -gt 0) {
        Add-FgToCard $St (New-FgRow -Icon 'hidden' -Text ('Hidden space: ' + (Format-FgDiskSize $hid.Dco) + ' more (DCO). Viper cannot unhide this part, so it will NOT be wiped. This is written in the certificate.') -Color $IanitorTheme.Warn -Width $W)
    }
    if ($d.Ata -and $d.Ata.Ok -and $d.Ata.SecurityFrozen -and -not $St.Method) {
        Add-FgToCard $St (New-FgRow -Icon 'warn' -Text 'This drive is "frozen": the PC locked its own erase command at start-up. You can: (1) wipe it in another PC; (2) on a desktop PC, unplug the drive''s power cable and plug it in again while the PC is running, then press Check again (at your own risk: some motherboards react badly to this); or (3) overwrite it, below.' -Color $IanitorTheme.Warn -Width $W)
        $br = New-FgButtonRow; $b = New-FgButton -Text 'Check again' -Icon 'refresh'; $b.Add_Click({ Update-FgDisks }); $br.Controls.Add($b); Add-FgToCard $St $br
    }
    if ($m.IsFlash -and -not $St.Method) {
        $why = 'This drive did not offer its own erase.'
        if ($m.Notes -contains 'usb') { $why = 'The drive''s own erase does not work through this USB case.' }
        elseif ($m.Notes -contains 'all-blocked') { $why = 'This drive''s own erase is blocked (see above).' }
        Add-FgToCard $St (New-FgRow -Icon 'warn' -Text ($why + ' You can still overwrite it, but part of an SSD (its hidden spare space) is not reached, so some old data may survive. For a full erase, remove the drive from the case or try another PC.') -Color $IanitorTheme.Bad -Width $W)
        $br = New-FgButtonRow; $b = New-FgButton -Text 'Overwrite anyway' -Icon 'warn' -IconColor $IanitorTheme.Bad; $b.Tag = $d.Number
        $b.Add_Click({ param($s, $e) $st = $script:FgCards[[string]$s.Tag]; $st.Method = 'random-ssd'; Build-FgCard $st }); $br.Controls.Add($b); Add-FgToCard $St $br
        return
    }
    $mt = 'Wipe method:  ' + (Get-FgMethodName $St.Method)
    Add-FgToCard $St (New-FgRow -Icon 'method' -Text $mt -Width $W)
    if ($St.Method -eq 'random-ssd') { Add-FgToCard $St (New-FgRow -Icon 'warn' -Text 'Overwrite only: the hidden spare space inside the drive is not reached. The certificate says so.' -Color $IanitorTheme.Bad -Width $W) }
    if (Test-FgFirmwareMethod $St.Method) {
        Add-FgToCard $St (New-FgRow -Icon 'check' -Text 'Checked: Viper reads a sample of the disk before and after the erase; none of it may come back unchanged.' -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W)
    } else {
        $cb = New-Object System.Windows.Forms.CheckBox; $cb.Text = 'Check every sector afterwards (doubles the time). A sample is always checked.'
        $cb.AutoSize = $true; $cb.ForeColor = $IanitorTheme.Text; $cb.BackColor = $IanitorTheme.SlateRise; $cb.Checked = [bool]$St.FullCheck
        $cb.Tag = $St.Disk.Number; $cb.Margin = New-Object System.Windows.Forms.Padding(22, 2, 0, 2)
        $cb.Add_CheckedChanged({ param($s, $e) $script:FgCards[[string]$s.Tag].FullCheck = $s.Checked })
        Add-FgToCard $St $cb
    }
    # 1521: while ANY disk counts down, the other cards' Wipe buttons are greyed (one countdown on the screen at a time;
    # a running wipe does not grey them: wiping two disks in parallel stays possible)
    $other = Get-FgCountdownDisk
    if ($other -ge 0) {
        Add-FgToCard $St (New-FgRow -Icon 'clock' -Text ('Disk ' + $other + ' is counting down. Wipe is off here until that countdown ends or you press STOP.') -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W)
    }
    $br = New-FgButtonRow
    $wb = New-FgButton -Text 'Wipe this disk...' -Icon 'wipe' -Height 34; $wb.Tag = $d.Number
    $wb.Add_Click({ param($s, $e) Start-FgConfirm ([int]$s.Tag) }); $br.Controls.Add($wb)
    if ($other -ge 0) { $wb.Enabled = $false; $wb.ForeColor = $IanitorTheme.TextDim }
    $c = New-FgButton -Text 'Change method' -Icon 'method'; $c.Tag = $d.Number
    $c.Add_Click({ param($s, $e) Show-FgMethodMenu $s ([int]$s.Tag) }); $br.Controls.Add($c)
    Add-FgToCard $St $br
}

function Get-FgCountdownDisk {
    # the number of the disk whose 10-second countdown is running, -1 = none
    foreach ($k in @($script:FgCards.Keys)) { if ($script:FgCards[$k].Mode -eq 'countdown') { return [int]$script:FgCards[$k].Disk.Number } }
    return -1
}

function Show-FgCard($St) {
    # 1521: the page scrolls to the card that is being confirmed or counted down, so it cannot be off-screen
    try { if ($St -and $St.Card -and $script:FgRoot) { $script:FgRoot.ScrollControlIntoView($St.Card) } } catch { }
}

function Show-FgMethodMenu($Button, [int]$Num) {
    $st = $script:FgCards[[string]$Num]; $m = $st.Methods
    $menu = New-Object System.Windows.Forms.ContextMenuStrip
    $menu.BackColor = $IanitorTheme.SlateRise; $menu.ForeColor = $IanitorTheme.Text; $menu.Font = $IanitorTheme.UiFont
    $ids = @($m.Firmware) + @($m.Overwrite)
    foreach ($id in $ids) {
        $txt = Get-FgMethodName $id
        if ($m.Blocked.ContainsKey($id)) { $txt += '   (blocked: the drive is ' + $m.Blocked[$id] + ')' }
        if ($id -eq $st.Method) { $txt = $txt + '   (chosen)' }
        $item = $menu.Items.Add($txt)
        $item.Image = New-FgIcon -Kind $(if (Test-FgFirmwareMethod $id) { 'method' } elseif ($id -eq 'random-ssd') { 'warn' } else { 'wipe' }) -Size 16
        $item.Enabled = -not $m.Blocked.ContainsKey($id)
        $item.Tag = [string]$Num + '|' + $id
        $item.Add_Click({ param($s, $e) $p = ([string]$s.Tag).Split('|'); $c = $script:FgCards[$p[0]]; $c.Method = $p[1]; Build-FgCard $c; Update-FgLayout })
    }
    $menu.Show($Button, (New-Object System.Drawing.Point(0, $Button.Height)))
}

function Start-FgConfirm([int]$Num) {
    $st = $script:FgCards[[string]$Num]
    if (-not (Test-FgAdmin) -and -not $script:FgFake) { Set-FgStatus 'Viper needs an elevated session (in the PE it always has one).' -Bad; return }
    # 1426A: another tool may have started on this disk since the list was drawn
    $busy = Get-FgInUseText $st.Disk
    if ($busy) { Build-FgList; Update-FgLayout; Set-FgStatus (Get-IanitorRefusalLine -Number $Num -Doing wipe -Why $busy) -Bad; return }
    # 1521: no second wipe is confirmed while a countdown runs (the button is greyed; this is the same rule if it is called anyway)
    $cd = Get-FgCountdownDisk
    if ($cd -ge 0 -and $cd -ne $Num) { Set-FgStatus ('Disk ' + $cd + ' is counting down. Wait until it ends or press STOP there.') -Bad; return }
    $st.Mode = 'confirm'; $st.Typed = ''; Build-FgCard $st; Update-FgLayout
    Show-FgCard $st
    if ($st.UiCode) { [void]$st.UiCode.Focus() }
}

function Add-FgConfirmRows($St, [int]$W) {
    $d = $St.Disk
    Add-FgToCard $St (New-FgRow -Icon 'warn' -Text ('Wipe ' + (Get-FgDiskLine $d) + '? Every file on it will be erased. This cannot be undone. Method: ' + (Get-FgMethodName $St.Method) + '.') -Color $IanitorTheme.Bad -Bold -Width $W)
    # 535B / 534A: data Windows does not name (ext4, a ZFS pool member, LUKS ...) gets its own amber rows, role icon first
    foreach ($fl in @(Get-FgForeignLines $d)) {
        Add-FgToCard $St (New-FgRow -Icon ('role-' + $fl.Role) -Text (@($fl.Lines) -join '  ') -Color $IanitorTheme.Amber -Width $W)
    }
    if ($d.IdWeak) { Add-FgToCard $St (New-FgRow -Icon 'warn' -Text 'This disk reports no serial number. Viper knows it by its model, size and partitions. Do not plug disks in or out until the wipe has started.' -Color $IanitorTheme.Warn -Width $W) }
    if (-not (Test-FgCertKept (Get-FgCertDir))) { Add-FgToCard $St (New-FgRow -Icon 'log' -Text $script:FgNoStickText -Color $IanitorTheme.Warn -Width $W) }
    $how = 'To go ahead, type the last 6 characters of its serial (also on the drive''s label):'
    if (-not $St.CodeFromSerial) { $how = 'This disk has no usable serial. To go ahead, type this code:' }
    Add-FgToCard $St (New-FgRow -Icon 'serial' -Text ($how + '   ' + $St.Code) -Color $IanitorTheme.Gold -Width $W)
    $tb = New-Object System.Windows.Forms.TextBox
    $tb.Size = New-Object System.Drawing.Size(160, 26); $tb.Font = $IanitorTheme.MonoFont; $tb.CharacterCasing = 'Upper'
    $tb.BackColor = $IanitorTheme.SlateDark; $tb.ForeColor = $IanitorTheme.Text; $tb.BorderStyle = 'FixedSingle'
    $tb.Margin = New-Object System.Windows.Forms.Padding(24, 4, 0, 4); $tb.Tag = $d.Number
    $St.UiCode = $tb
    Add-FgToCard $St $tb
    $br = New-FgButtonRow
    $go = New-FgButton -Text 'Wipe this disk' -Icon 'wipe' -Height 34; $go.Tag = $d.Number; $go.Enabled = $false; $go.ForeColor = $IanitorTheme.TextDim
    $go.Add_Click({ param($s, $e) Start-FgCountdown ([int]$s.Tag) }); $br.Controls.Add($go)
    $cn = New-FgButton -Text 'Cancel' -Icon 'close'; $cn.Tag = $d.Number
    $cn.Add_Click({ param($s, $e) $c = $script:FgCards[[string]$s.Tag]; $c.Mode = 'idle'; Build-FgCard $c; Update-FgLayout }); $br.Controls.Add($cn)
    Add-FgToCard $St $br
    $tb.Add_TextChanged({
        param($s, $e)
        $c = $script:FgCards[[string]$s.Tag]
        $c.Typed = $s.Text   # kept, so a redraw of the list (another disk's wipe ending) does not lose what was typed
        $btn = $c.Inner.Controls | ForEach-Object { if ($_ -is [System.Windows.Forms.FlowLayoutPanel]) { $_.Controls } } | Where-Object { $_.Text -eq 'Wipe this disk' } | Select-Object -First 1
        if ($btn) {
            $ok = ($s.Text.Trim() -ceq $c.Code)
            $btn.Enabled = $ok
            if ($ok) { $btn.ForeColor = $IanitorTheme.Bad; $btn.FlatAppearance.BorderColor = $IanitorTheme.Bad } else { $btn.ForeColor = $IanitorTheme.TextDim; $btn.FlatAppearance.BorderColor = $IanitorTheme.Line }
        }
    })
    if ($St.Typed) { $tb.Text = $St.Typed }   # the same check as typing it: the button turns on only for the right code
}

function Start-FgCountdown([int]$Num) {
    $st = $script:FgCards[[string]$Num]
    $st.Mode = 'countdown'; $st.CountEnd = (Get-Date).AddSeconds(10)
    Build-FgCard $st; Update-FgLayout
    Show-FgCard $st
    $script:FgTimer.Start()
}

function Get-FgCountText($St, [int]$Left) {
    # 1521: "Wiping disk 0 (Samsung SSD 980 1TB, Windows SHOP-PC-07) in 7 seconds...": the model, and the computer name
    # of the Windows on it when it is known, so the last ten seconds show the disk by name
    $d = $St.Disk
    $bits = @(); $m = ([string]$d.Model).Trim(); if ($m) { $bits += $m }
    $cn = ''; foreach ($win in @($d.Windows)) { if (-not $cn -and ([string]$win.ComputerName).Trim()) { $cn = ([string]$win.ComputerName).Trim() } }
    if ($cn) { $bits += ('Windows ' + $cn) }
    $who = ''; if ($bits.Count) { $who = ' (' + ($bits -join ', ') + ')' }
    return ('Wiping disk ' + $d.Number + $who + ' in ' + $Left + ' second' + $(if ($Left -ne 1) { 's' } else { '' }) + '...')
}

function Add-FgCountdownRows($St, [int]$W) {
    $big = New-Object System.Drawing.Font('Calibri', 16, [System.Drawing.FontStyle]::Bold)
    $row = New-FgRow -Icon 'clock' -Text (Get-FgCountText $St 10) -Color $IanitorTheme.Amber -Width $W -Font $big
    $St.UiCount = $row.Tag
    Add-FgToCard $St $row
    $br = New-FgButtonRow
    $stop = New-FgButton -Text 'STOP' -Icon 'stop' -Width 200 -Height 48 -IconColor $IanitorTheme.Bad
    $stop.Font = $big; $stop.ForeColor = $IanitorTheme.Bad; $stop.FlatAppearance.BorderColor = $IanitorTheme.Bad; $stop.FlatAppearance.BorderSize = 2
    $stop.Tag = $St.Disk.Number
    $stop.Add_Click({ param($s, $e) $c = $script:FgCards[[string]$s.Tag]; if ($c.Mode -eq 'countdown') { $c.Mode = 'idle'; $c.Note = 'Stopped before anything was written.'; Build-FgCard $c; Update-FgLayout; Set-FgStatus ('Disk ' + $s.Tag + ': stopped in the countdown. Nothing was written.') -Good } })
    $br.Controls.Add($stop); Add-FgToCard $St $br
    Add-FgToCard $St (New-FgRow -Icon 'info' -Text 'Press STOP to stop. Nothing is written until the count reaches zero.' -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W)
}

function Start-FgWorker($St) {
    $d = $St.Disk
    # 1426A: the count reached zero; if another tool started on this disk meanwhile, nothing is written (the worker
    # checks the same again right before it writes)
    $busy = Get-FgInUseText $d
    if ($busy) {
        $St.Mode = 'idle'; $St.Note = ''
        Build-FgCard $St; Update-FgLayout
        Set-FgStatus ('Disk ' + $d.Number + ': NOT wiped, nothing was written. ' + $busy) -Bad
        return
    }
    $dir = Get-FgWorkDir
    $id = 'disk' + $d.Number + '-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
    $St.StatusPath = Join-Path $dir ($id + '.status.json'); $St.StopPath = Join-Path $dir ($id + '.stop'); $St.JobFile = Join-Path $dir ($id + '.job.json')
    $model = ($d.Model -replace '[^A-Za-z0-9]+', '-').Trim('-'); if ($model.Length -gt 30) { $model = $model.Substring(0, 30) }
    $St.CertPath = Join-Path (Get-FgCertDir) ('footgun-disk' + $d.Number + '-' + $model + '-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt')
    $parts = @(); foreach ($p in @($d.Partitions)) { $s = ''; if ($p.Letter) { $s = $p.Letter + ': ' }; $s += (Format-FgSize $p.Size) + ' ' + (Get-FgPartName $p); if ($p.Label) { $s += ' "' + $p.Label + '"' }; $parts += $s.Trim() }
    $ptext = 'no partitions'; if ($parts.Count) { $ptext = [string]$parts.Count + $(if ($parts.Count -eq 1) { ' partition: ' } else { ' partitions: ' }) + ($parts -join ', ') }
    $wins = @(); foreach ($win in @($d.Windows)) { $t = $win.Letter + ':'; if ($win.ComputerName) { $t += ' "' + $win.ComputerName + '"' }; $wins += $t }
    $hid = Get-FgHiddenArea $d
    $htext = 'none found'
    if (-not $d.Ata -or -not $d.Ata.Ok) { $htext = 'not checked (only SATA disks answering ATA commands can hide areas; NVMe has none)' }
    if ($hid.Hpa -gt 0) { if ($St.HpaUnhidden) { $htext = 'an HPA of ' + (Format-FgSize $hid.Hpa) + ' was unhidden for this wipe' } else { $htext = 'an HPA of ' + (Format-FgSize $hid.Hpa) + ' was NOT reached' } }
    if ($hid.Dco -gt 0) { $htext += '; a DCO hides ' + (Format-FgSize $hid.Dco) + ', NOT reached' }
    $pw = ''; if ($St.Method -like 'ata-secure*') { $pw = 'Viper' + (Get-Random -Minimum 1000 -Maximum 9999) }
    $em = 0; if ($d.Ata -and $d.Ata.Ok) { $em = $d.Ata.EraseMinutes; if ($St.Method -eq 'ata-secure-enhanced') { $em = $d.Ata.EnhancedEraseMinutes } }
    $flbas = -1; if ($d.Nvme -and $d.Nvme.Ok) { $flbas = $d.Nvme.Flbas }
    $job = [ordered]@{ Id = $id; DiskNumber = $d.Number; Path = $d.Path; Fake = [bool]$d.Fake; FakeRefuse = $false; FakeLie = $false
        Size = [uint64]$d.Size; SectorSize = $d.SectorSize; Method = $St.Method; FullCheck = [bool]$St.FullCheck
        UniqueId = $d.UniqueId; Serial = $d.Serial; Model = $d.Model; Bus = $d.Bus; Media = $d.Media
        Layout = [string]$d.Layout; IdWeak = [bool]$d.IdWeak
        PartitionsText = $ptext; WindowsText = $wins; HiddenText = $htext; Code = $St.Code; CodeFromSerial = [bool]$St.CodeFromSerial
        AtaPassword = $pw; EraseMinutes = $em; Flbas = $flbas; StatusPath = $St.StatusPath; StopPath = $St.StopPath; CertPath = $St.CertPath }
    if ($d.Fake -and $d.PSObject.Properties['FakeRefuse']) { $job.FakeRefuse = [bool]$d.FakeRefuse }
    ($job | ConvertTo-Json) | Set-Content -LiteralPath $St.JobFile -Encoding ASCII
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = Get-IanitorPsExe
    $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $script:FgHere 'IanitorWipeWorker.ps1') + '" -Job "' + $St.JobFile + '"'
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    try { $St.Proc = [System.Diagnostics.Process]::Start($psi) }
    catch { $St.Mode = 'idle'; Set-FgStatus ('Could not start the wipe: ' + $_.Exception.Message) -Bad; Build-FgCard $St; Update-FgLayout; return }
    $St.Mode = 'running'; $St.Status = $null
    Build-FgCard $St; Update-FgLayout
}

function Add-FgRunningRows($St, [int]$W) {
    $row = New-FgRow -Icon 'wipe' -Text ('Wiping: ' + (Get-FgMethodName $St.Method)) -Color $IanitorTheme.Amber -Bold -Width $W
    Add-FgToCard $St $row
    $ph = New-FgRow -Icon 'clock' -Text 'Starting...' -Width $W; $St.UiPhase = $ph.Tag; Add-FgToCard $St $ph
    $bar = New-Object System.Windows.Forms.Panel; $bar.Size = New-Object System.Drawing.Size(($W - 24), 12); $bar.BackColor = $IanitorTheme.SlateDark
    $bar.Margin = New-Object System.Windows.Forms.Padding(24, 4, 0, 4); $bar.Tag = 0
    $bar.Add_Paint({ param($s, $e)
        $pc = 0; try { $pc = [int]$s.Tag } catch { }
        $fw = [int]([Math]::Floor($s.Width * [Math]::Min(100, [Math]::Max(0, $pc)) / 100.0))
        if ($fw -gt 0) { $b = New-Object System.Drawing.SolidBrush($IanitorTheme.Amber); $e.Graphics.FillRectangle($b, 0, 0, $fw, $s.Height); $b.Dispose() } })
    $St.UiBar = $bar; Add-FgToCard $St $bar
    $info = New-FgRow -Icon 'info' -Text '' -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W; $St.UiInfo = $info.Tag; Add-FgToCard $St $info
    $br = New-FgButtonRow
    $stop = New-FgButton -Text ('Stop disk ' + $St.Disk.Number) -Icon 'stop' -IconColor $IanitorTheme.Bad; $stop.Tag = $St.Disk.Number
    $stop.Add_Click({ param($s, $e) Stop-FgWipe ([int]$s.Tag) })
    $br.Controls.Add($stop); $St.UiStop = $stop; Add-FgToCard $St $br
    if ($St.Status) { Update-FgRunning $St }
}

function Stop-FgWipe([int]$Num) {
    $st = $script:FgCards[[string]$Num]
    if ($st.Mode -ne 'running') { return }
    if (-not (Show-FgAsk -Title 'Stop the wipe' -Lines @(('Stop wiping disk ' + $Num + '?'), 'The disk will be partly overwritten and its files are probably damaged. It is NOT wiped: start again to finish. The certificate says so.') -OkText 'Stop the wipe' -CancelText 'Keep wiping')) { return }
    try { Set-Content -LiteralPath $st.StopPath -Value 'stop' -Encoding ASCII } catch { }
    if ($st.UiPhase) { $st.UiPhase.Text = 'Stopping at the next block...' }
}

function Read-FgStatus($St) {
    if (-not $St.StatusPath -or -not (Test-Path -LiteralPath $St.StatusPath)) { return $null }
    try { return (Get-Content -LiteralPath $St.StatusPath -Raw -ErrorAction Stop | ConvertFrom-Json) } catch { return $null }
}

function Update-FgRunning($St) {
    $s = $St.Status; if (-not $s) { return }
    if ($St.UiPhase) { $St.UiPhase.Text = [string]$s.Phase }
    if ($St.UiBar) { $St.UiBar.Tag = [int]$s.Pct; $St.UiBar.Invalidate() }
    if ($St.UiInfo) {
        $bits = @(([string]$s.Pct + '%'))
        $el = 0; if ($St.Proc) { try { $el = ((Get-Date) - $St.Proc.StartTime).TotalSeconds } catch { } }
        if ($el -gt 0) { $bits += ('running ' + (Format-FgDuration $el)) }
        if ([int]$s.Eta -ge 0) { $bits += ('about ' + (Format-FgDuration ([int]$s.Eta)) + ' left') }
        if ([int]$s.Speed -gt 0) { $bits += ([string]$s.Speed + ' MB/s') }
        $t = $bits -join ',  '
        if (-not $s.CanStop) { $t += '.  The drive is erasing itself: this cannot be stopped. Do not switch the PC off.' }
        $St.UiInfo.Text = $t
    }
    if ($St.UiStop) { $St.UiStop.Visible = [bool]$s.CanStop }
}

function Add-FgFinishedRows($St, [int]$W) {
    $s = $St.Status
    $state = ''; $msg = 'The wipe ended without a report.'; $res = ''
    if ($s) { $state = [string]$s.State; $msg = [string]$s.Message; $res = [string]$s.Result }
    $icon = 'bad'; $col = $IanitorTheme.Bad
    if ($state -eq 'done') { $icon = 'ok'; $col = $IanitorTheme.Good } elseif ($state -eq 'stopped') { $icon = 'warn'; $col = $IanitorTheme.Warn }
    Add-FgToCard $St (New-FgRow -Icon $icon -Text ($res + ':  ' + $msg) -Color $col -Bold -Width $W)
    if ($St.CertPath) {
        Add-FgToCard $St (New-FgRow -Icon 'log' -Text ('Certificate: ' + $St.CertPath) -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W)
        if (-not (Test-FgCertKept $St.CertPath)) { Add-FgToCard $St (New-FgRow -Icon 'warn' -Text $script:FgNoStickText -Color $IanitorTheme.Warn -Width $W) }
    }
    if ($St.Note) { Add-FgToCard $St (New-FgRow -Icon 'info' -Text $St.Note -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W) }
    $br = New-FgButtonRow
    $c = New-FgButton -Text 'Open the certificate' -Icon 'log'; $c.Tag = $St.Disk.Number
    $c.Add_Click({ param($x, $e) Open-FgCert ([int]$x.Tag) }); $br.Controls.Add($c)
    if ($state -eq 'done') {
        $u = New-FgButton -Text 'Make it usable' -Icon 'usable'; $u.Tag = $St.Disk.Number
        $u.Add_Click({ param($x, $e) Invoke-FgMakeUsable ([int]$x.Tag) }); $br.Controls.Add($u)
    }
    if ($s -and $s.Refused -and $St.Methods -and $St.Methods.IsFlash) {
        $o = New-FgButton -Text 'Overwrite anyway' -Icon 'warn' -IconColor $IanitorTheme.Bad; $o.Tag = $St.Disk.Number
        $o.Add_Click({ param($x, $e) $c2 = $script:FgCards[[string]$x.Tag]; $c2.Method = 'random-ssd'; $c2.Mode = 'idle'; Build-FgCard $c2; Update-FgLayout }); $br.Controls.Add($o)
    }
    # 1522: "Back to the disk list" with a back arrow (it was "Back" with the Look again arrow): the list shows every disk
    # again, nothing chosen, and is read afresh
    $a = New-FgButton -Text 'Back to the disk list' -Icon 'back'; $a.Tag = $St.Disk.Number
    $a.Add_Click({ param($x, $e) Unfold-FgList; Update-FgDisks; Update-FgLayout }); $br.Controls.Add($a)
    Add-FgToCard $St $br
}

function Open-FgCert([int]$Num) {
    $p = $script:FgCards[[string]$Num].CertPath
    if (-not $p -or -not (Test-Path -LiteralPath $p)) { Set-FgStatus 'The certificate is not there.' -Bad; return }
    $viewer = Join-Path $script:FgHere 'ianitor-logs.ps1'
    try {
        if (Test-Path $viewer) { Start-Process -FilePath (Get-IanitorPsExe) -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"' + $viewer + '"'), '-Open', ('"' + $p + '"')) | Out-Null }
        # Dossier's notepad when the viewer is not beside this tool (3 Dec); Microsoft Notepad only off the PE
        elseif (Test-Path 'X:\Program Files\Dossier\dossier.exe') { Start-Process -FilePath 'X:\Program Files\Dossier\dossier.exe' -ArgumentList @('edit', ('"' + $p + '"')) | Out-Null }
        else { Start-Process -FilePath 'notepad.exe' -ArgumentList @(('"' + $p + '"')) | Out-Null }
    } catch { Set-FgStatus ('Could not open the certificate: ' + $_.Exception.Message) -Bad }
}

function Invoke-FgMakeUsable([int]$Num) {
    # 139B: GPT + one empty NTFS partition named "Wiped <date>"
    $st = $script:FgCards[[string]$Num]; $d = $st.Disk
    if (-not (Show-FgAsk -Title 'Make it usable' -Lines @(('Disk ' + $Num + ' will be set up as one empty NTFS partition named "Wiped ' + (Get-Date -Format 'yyyy-MM-dd') + '" (GPT partition table).'), 'The disk is already wiped, so nothing more is lost.') -OkText 'Make it usable')) { return }
    $busy = Get-FgInUseText $d   # 1426A
    if ($busy) { Set-FgStatus ('Disk ' + $Num + ' was not changed. ' + $busy) -Bad; return }
    if ($d.Fake) { $st.Note = 'Test disk: a real disk would now get GPT + an empty NTFS partition.'; Build-FgCard $st; Update-FgLayout; return }
    try {
        $cur = @(Get-FgDisks -NoProbe -NoHive | Where-Object { $_.Number -eq $Num })[0]
        if (-not $cur) { Set-FgStatus ('Disk ' + $Num + ' is no longer present. Nothing was done.') -Bad; return }
        if (@($cur.Refuse).Count -gt 0) { Set-FgStatus ('Disk ' + $Num + ' is now refused (' + (@($cur.Refuse) -join '; ') + '). Nothing was done.') -Bad; return }
        if ($cur.UniqueId -ne $d.UniqueId -or $cur.Serial -ne $d.Serial -or $cur.Size -ne $d.Size -or $cur.Model -ne $d.Model -or $cur.Bus -ne $d.Bus) {
            Set-FgStatus ('Disk ' + $Num + ' is not the wiped disk any more. Nothing was done.') -Bad; return
        }
        $now = Get-Disk -Number $Num
        if ($now.OperationalStatus -match 'Offline') { Set-Disk -Number $Num -IsOffline $false }
        if ($now.PartitionStyle -eq 'RAW') { Initialize-Disk -Number $Num -PartitionStyle GPT }
        $np = New-Partition -DiskNumber $Num -UseMaximumSize -AssignDriveLetter
        Format-Volume -Partition $np -FileSystem NTFS -NewFileSystemLabel ('Wiped ' + (Get-Date -Format 'yyyy-MM-dd')) -Confirm:$false | Out-Null
        $st.Note = 'Made usable: one empty NTFS partition (GPT).'
        Build-FgCard $st; Update-FgLayout
    } catch { Set-FgStatus ('Could not make it usable: ' + $_.Exception.Message) -Bad }
}

function Invoke-FgUnhide([int]$Num) {
    # 138B: volatile unhide of an HPA
    $st = $script:FgCards[[string]$Num]; $d = $st.Disk; $hid = Get-FgHiddenArea $d
    if ($d.Fake) { $st.HpaUnhidden = $true; $st.Note = 'Test disk: the HPA would now be unhidden.'; Build-FgCard $st; Update-FgLayout; return }
    $h = $null
    try {
        $h = Open-FgDevice -Path $d.Path
        if (Set-FgAtaUnhideHpa -Handle $h -NativeSectors $hid.NativeSectors) {
            $h.Dispose(); $h = $null
            try { Update-HostStorageCache } catch { }
            Set-FgStatus ('Disk ' + $Num + ': the hidden area is visible until the PC is switched off. Its card now shows the full size.') -Good
            Update-FgDisks; $script:FgCards[[string]$Num].HpaUnhidden = $true; Build-FgCard $script:FgCards[[string]$Num]; Update-FgLayout
        } else { Set-FgStatus ('Disk ' + $Num + ' refused to unhide its hidden area.') -Bad }
    } catch { Set-FgStatus ('Could not unhide: ' + $_.Exception.Message) -Bad } finally { if ($h) { $h.Dispose() } }
}

function Show-FgAsk {
    # a themed yes/no with the words on the buttons
    param([string]$Title, [string[]]$Lines, [string]$OkText = 'OK', [string]$CancelText = 'Cancel')
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = $Title; $dlg.StartPosition = 'CenterParent'; $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.BackColor = $IanitorTheme.Slate; $dlg.ForeColor = $IanitorTheme.Text; $dlg.Font = $IanitorTheme.UiFont; Set-IanitorIcon $dlg
    Set-IanitorOffscreen $dlg
    $y = 16
    foreach ($ln in $Lines) {
        $l = New-IanitorLabel -Text $ln; $l.MaximumSize = New-Object System.Drawing.Size(440, 0); $l.Location = New-Object System.Drawing.Point(18, $y)
        $dlg.Controls.Add($l); $y += $l.PreferredSize.Height + 6
    }
    $ok = New-FgButton -Text $OkText -Icon 'ok'; $ok.Location = New-Object System.Drawing.Point(18, ($y + 10)); $ok.DialogResult = 'OK'
    $cn = New-FgButton -Text $CancelText -Icon 'close'; $cn.Location = New-Object System.Drawing.Point(($ok.Right + 10), ($y + 10)); $cn.DialogResult = 'Cancel'
    $dlg.Controls.Add($ok); $dlg.Controls.Add($cn); $dlg.CancelButton = $cn
    $dlg.ClientSize = New-Object System.Drawing.Size(480, ($y + 60))
    $r = $dlg.ShowDialog($script:FgForm); $dlg.Dispose()
    return ($r -eq [System.Windows.Forms.DialogResult]::OK)
}

# ---------------------------------------------------------------------------
# The timer: countdowns and running wipes
# ---------------------------------------------------------------------------

function Update-FgTick {
    $any = $false; $relayout = $false
    foreach ($k in @($script:FgCards.Keys)) {
        $st = $script:FgCards[$k]
        if ($st.Mode -eq 'countdown') {
            $any = $true
            $left = [int][Math]::Ceiling(($st.CountEnd - (Get-Date)).TotalSeconds)
            if ($left -le 0) { Start-FgWorker $st; $relayout = $true }
            elseif ($st.UiCount) { $st.UiCount.Text = (Get-FgCountText $st $left) }
        }
        elseif ($st.Mode -eq 'running') {
            $any = $true
            $s = Read-FgStatus $st
            if ($s) { $st.Status = $s }
            $ended = ($s -and $s.State -in @('done', 'failed', 'stopped'))
            $dead = ($st.Proc -and $st.Proc.HasExited)
            if ($ended -or $dead) {
                if ($dead -and -not $ended) { Start-Sleep -Milliseconds 300; $s2 = Read-FgStatus $st; if ($s2) { $st.Status = $s2 } }
                $st.Mode = 'finished'; Build-FgCard $st; $relayout = $true
                $res = 'ended'; if ($st.Status) { $res = [string]$st.Status.Result }
                Set-FgStatus ('Disk ' + $st.Disk.Number + ': ' + $res + '.') -Good:($st.Status -and $st.Status.State -eq 'done') -Bad:(-not $st.Status -or $st.Status.State -ne 'done')
            } else { Update-FgRunning $st }
        }
    }
    if ($relayout) { Update-FgLayout }
    if (-not $any) { $script:FgTimer.Stop() }
}

# ---------------------------------------------------------------------------
# The window
# ---------------------------------------------------------------------------

$script:FgStatus = $null
function Set-FgStatus([string]$Text, [switch]$Bad, [switch]$Good) {
    if (-not $script:FgStatus) { return }
    $script:FgStatus.Tag.Text = $Text
    $c = $IanitorTheme.TextDim; if ($Bad) { $c = $IanitorTheme.Bad } elseif ($Good) { $c = $IanitorTheme.Good }
    $script:FgStatus.Tag.ForeColor = $c
    $script:FgStatus.Visible = [bool]$Text
    Update-FgLayout
}

function Update-FgLayout {
    # one page: header, intro, buttons, status, the disk cards; widths follow the window
    if (-not $script:FgRoot) { return }
    $W = $script:FgRoot.ClientSize.Width - 40; if ($W -lt 400) { $W = 400 }
    $y = 14 + $script:FgRoot.AutoScrollPosition.Y   # 291: Locations are on screen, so a scrolled page must not jump to the top
    $script:FgHead.Location = New-Object System.Drawing.Point(18, $y); $y += $script:FgHead.Height + 6
    $script:FgIntro.MaximumSize = New-Object System.Drawing.Size($W, 0); $script:FgIntro.Location = New-Object System.Drawing.Point(20, $y); $y += $script:FgIntro.PreferredSize.Height + 8
    $script:FgTopBtns.Location = New-Object System.Drawing.Point(18, $y); $y += $script:FgTopBtns.PreferredSize.Height + 4
    if ($script:FgStatus.Visible) {
        $script:FgStatus.Width = $W; $script:FgStatus.Tag.MaximumSize = New-Object System.Drawing.Size(($W - 26), 0)
        $script:FgStatus.Height = [Math]::Max(22, $script:FgStatus.Tag.PreferredSize.Height + 2)
        $script:FgStatus.Location = New-Object System.Drawing.Point(20, $y); $y += $script:FgStatus.Height + 6
    }
    $script:FgSection.Location = New-Object System.Drawing.Point(20, $y); $y += $script:FgSection.Height + 4
    $script:FgList.Location = New-Object System.Drawing.Point(18, $y)
    if ((Get-FgCardWidth) -ne $script:FgListW) { Build-FgList }   # the cards follow the window's width
}

$fw = 900; $fh = 760; if ($TestWidth -gt 0) { $fw = $TestWidth }; if ($TestHeight -gt 0) { $fh = $TestHeight }
$form = New-IanitorForm -Title 'Ianitor - Viper (disk wiper)' -Width $fw -Height $fh   # 1209 (Erlend 4 Dec)
$form.MinimumSize = New-Object System.Drawing.Size(560, 420)
try {
    $icoBmp = New-FgLogoBitmap 32
    $pngMs = New-Object System.IO.MemoryStream
    $icoMs = New-Object System.IO.MemoryStream
    try {
        $icoBmp.Save($pngMs, [System.Drawing.Imaging.ImageFormat]::Png)
        $pngBytes = $pngMs.ToArray()
        $bw = New-Object System.IO.BinaryWriter($icoMs)
        $bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]1)
        $bw.Write([byte]32); $bw.Write([byte]32); $bw.Write([byte]0); $bw.Write([byte]0)
        $bw.Write([uint16]1); $bw.Write([uint16]32)
        $bw.Write([uint32]$pngBytes.Length); $bw.Write([uint32]22)
        $bw.Write($pngBytes); $bw.Flush()
        $icoMs.Position = 0
        $oldIco = $form.Icon
        $form.Icon = New-Object System.Drawing.Icon($icoMs)
        if ($oldIco) { $oldIco.Dispose() }
    } finally {
        $icoBmp.Dispose(); $pngMs.Dispose(); $icoMs.Dispose()
    }
} catch { }
$script:FgForm = $form
$page = New-IanitorScrollPage -Form $form
$script:FgRoot = $page.Root
[void](Add-IanitorPageFoot -Page $page -Form $form -Credit 'Viper erases a whole disk so nobody can read it again. It either writes over every part of the disk itself, or tells the drive to erase itself. One pass is enough. Every wipe is checked, and a certificate is saved on the stick.')

# header: the logo beside the name
$head = New-Object System.Windows.Forms.Panel; $head.BackColor = $IanitorTheme.Slate; $head.Size = New-Object System.Drawing.Size(600, 52)
$logo = New-Object System.Windows.Forms.PictureBox; $logo.Size = New-Object System.Drawing.Size(48, 48); $logo.Image = New-FgLogoBitmap 48
$logo.Location = New-Object System.Drawing.Point(0, 2); $head.Controls.Add($logo)
$h1 = New-IanitorHeader -Text 'Viper'; $h1.Location = New-Object System.Drawing.Point(58, 2); $head.Controls.Add($h1)
$h2 = New-IanitorLabel -Text 'Wipe a disk, so nothing on it can be read back.' -Dim; $h2.Location = New-Object System.Drawing.Point(60, 30); $head.Controls.Add($h2)
$script:FgHead = $head; $page.Root.Controls.Add($head)

$intro = New-IanitorLabel -Text $script:FgIntroDefault
$script:FgIntro = $intro; $page.Root.Controls.Add($intro)

$top = New-FgButtonRow; $top.BackColor = $IanitorTheme.Slate
$rb = New-FgButton -Text 'Look again' -Icon 'refresh'; $rb.Add_Click({ Update-FgDisks; Update-FgLayout; Set-FgStatus 'Looked again.' })
$top.Controls.Add($rb)
$script:FgTopBtns = $top; $page.Root.Controls.Add($top)

$status = New-FgRow -Icon 'info' -Text '' -Width 600; $status.BackColor = $IanitorTheme.Slate; $status.Tag.BackColor = $IanitorTheme.Slate
$status.Visible = $false; $script:FgStatus = $status; $page.Root.Controls.Add($status)

$sec = New-FgRow -Icon 'disk' -Text 'Disks' -Bold -Width 300; $sec.BackColor = $IanitorTheme.Slate; $sec.Tag.BackColor = $IanitorTheme.Slate
$sec.Tag.ForeColor = $IanitorTheme.WhiteWarm
$script:FgSection = $sec; $page.Root.Controls.Add($sec)

# the shared list places its cards itself (Add-IanitorDiskList), so a plain panel, sized by Build-FgList
$list = New-Object System.Windows.Forms.Panel; $list.BackColor = $IanitorTheme.Slate; $list.Location = New-Object System.Drawing.Point(18, 200)
$script:FgList = $list; $page.Root.Controls.Add($list)

$script:FgTimer = New-Object System.Windows.Forms.Timer; $script:FgTimer.Interval = 250
$script:FgTimer.Add_Tick({ Update-FgTick })

$form.Add_FormClosing({
    param($s, $e)
    $running = @($script:FgCards.Values | Where-Object { $_.Mode -in @('running', 'countdown') })
    if ($running.Count -and -not $RenderPng) {
        $cd = @($running | Where-Object { $_.Mode -eq 'countdown' })
        foreach ($c in $cd) { $c.Mode = 'idle' }   # closing during a countdown never starts that wipe
        $run = @($running | Where-Object { $_.Mode -eq 'running' })
        if ($run.Count) {
            if (-not (Show-FgAsk -Title 'Wipes are running' -Lines @(([string]$run.Count + $(if ($run.Count -eq 1) { ' wipe is still running.' } else { ' wipes are still running.' })), 'They carry on in the background and still write their certificates, but you will not see them finish. Do not switch the PC off.') -OkText 'Close anyway')) { $e.Cancel = $true }
        }
    }
    if (-not $e.Cancel) { $script:FgTimer.Stop() }
})
$page.Root.Add_Resize({ Update-FgLayout })

$script:FgFrom = $(if ($From) { Get-IanitorDiskToolName $From } else { '' })
$script:FgAsked = $Disk   # 1422A 1425A 1500: decided by Resolve-FgChosen on the first read (Resolve-IanitorHandOff)
Update-FgDisks
Update-FgLayout
if (-not (Test-FgAdmin) -and -not $script:FgFake) { Set-FgStatus 'This session is not elevated: disks can be looked at, not wiped. In the PE Viper always runs elevated.' -Bad }

# ---------------------------------------------------------------------------
# -RenderPng: put one card in a given state with made-up progress, draw, exit (tests only)
# ---------------------------------------------------------------------------

# an error in the window is logged and shown in the status line, never in .NET's own box (IanitorCommon.ps1)
Register-IanitorErrorCatch -Tool 'footgun' -Form $form -RenderPng $RenderPng -OnError { param($t) Set-FgStatus $t -Bad }

if ($RenderPng) {
    $form.ShowInTaskbar = $false
    $form.Add_Shown({
        $keys = @($script:FgCards.Keys | Where-Object { @($script:FgCards[$_].Disk.Refuse).Count -eq 0 } | Sort-Object { [int]$_ })
        $k = [string]$RenderDisk
        if (-not $script:FgCards.ContainsKey($k) -and $script:FgChosen -ge 0) { $k = [string]$script:FgChosen }
        if (-not $script:FgCards.ContainsKey($k) -and $keys.Count) { $k = $keys[0] }
        $st = $script:FgCards[$k]
        switch ($RenderState) {
            'confirm'   { $st.Mode = 'confirm'; $st.Typed = $st.Code.Substring(0, 4); Build-FgCard $st }
            'countdown' { $st.Mode = 'countdown'; Build-FgCard $st; $st.UiCount.Text = (Get-FgCountText $st 7) }
            'running'   { $st.Mode = 'running'; $st.Status = [pscustomobject]@{ State = 'writing'; Phase = 'Writing random data'; Pct = 41; Eta = 4500; Speed = 182; CanStop = $true; Message = ''; Result = ''; Refused = $false }; Build-FgCard $st }
            'done'      { $st.Mode = 'finished'; $st.CertPath = 'D:\ianitorpe\logs\footgun-disk' + $st.Disk.Number + '-example.txt'; $st.Status = [pscustomobject]@{ State = 'done'; Result = 'WIPED'; Message = 'Wiped in 0:42. Sample: 256 of 256 places held data before the erase; none of them came back unchanged. PASSED.'; Refused = $false }; Build-FgCard $st }
            'refused'   { $st.Mode = 'finished'; $st.CertPath = 'D:\ianitorpe\logs\footgun-disk' + $st.Disk.Number + '-example.txt'; $st.Status = [pscustomobject]@{ State = 'failed'; Result = 'NOT WIPED (the drive refused its own erase)'; Message = 'The drive refused Sanitize (The request is not supported, status 255).'; Refused = $true }; Build-FgCard $st }
        }
        Update-FgLayout
        [System.Windows.Forms.Application]::DoEvents()
        if (($RenderState -ne 'list' -or $RenderDisk -ge 0) -and $st.Card) { $page.Root.ScrollControlIntoView($st.Card); [System.Windows.Forms.Application]::DoEvents() }
        $wd = $form.Width; $ht = $form.Height   # the whole window, title bar included (DrawToBitmap draws from it)
        $bmp = New-Object System.Drawing.Bitmap($wd, $ht)
        $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $wd, $ht)))
        $bmp.Save($RenderPng, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose(); $form.Close()
    })
    [void]$form.ShowDialog(); "wrote $RenderPng"; return
}

# ---------------------------------------------------------------------------
# -SelfTest: clicks through the real window on the test disks (files) and writes PASS/FAIL lines (tests only)
# ---------------------------------------------------------------------------

if ($SelfTest -and $script:FgFake) {
    $script:StOut = New-Object System.Collections.Generic.List[string]
    $script:StStep = 0; $script:StWait = $null
    function Write-St([string]$Name, [bool]$Ok, [string]$Detail = '') { $script:StOut.Add(('{0,-4} {1}  {2}' -f $(if ($Ok) { 'PASS' } else { 'FAIL' }), $Name, $Detail)) }
    function Find-StButton($St, [string]$Text) {
        if (-not $St -or -not $St.Inner) { return $null }   # a refused disk has no card, so no buttons
        foreach ($c in @($St.Inner.Controls)) { if ($c -is [System.Windows.Forms.FlowLayoutPanel]) { foreach ($b in $c.Controls) { if ($b.Text -eq $Text) { return $b } } } }
        return $null
    }
    function Find-StBox($St) { return $St.UiCode }
    function Get-StCard([int]$N) { return $script:FgCards[[string]$N] }
    # the list as drawn: the disks that have a card, the "Cannot be used:" text, the "Change disk..." button
    function Get-StShown { return @(foreach ($c in @($script:FgList.Controls)) { if ($c.Tag -is [hashtable] -and $c.Tag.ContainsKey('IdcCard')) { [int]$c.Tag.FgNumber } }) }
    function Get-StOffText { foreach ($c in @($script:FgList.Controls)) { if ($c -is [System.Windows.Forms.Label] -and $c.Text -like 'Cannot be used:*') { return $c.Text } }; return '' }
    function Get-StChange { foreach ($c in @($script:FgList.Controls)) { if ($c -is [System.Windows.Forms.ButtonBase] -and $c.Text -eq 'Change disk...') { return $c } }; return $null }
    function Get-StChosenCards { return @(foreach ($c in @($script:FgList.Controls)) { if ($c.Tag -is [hashtable] -and $c.Tag.ContainsKey('IdcCard') -and $c.Tag.Chosen) { [int]$c.Tag.FgNumber } }) }
    function Get-StStatus { if ($script:FgStatus.Visible) { return [string]$script:FgStatus.Tag.Text }; return '' }
    function Get-StIntro { return [string]$script:FgIntro.Text }
    function Test-StOld([int]$N) { try { return [System.IO.File]::ReadAllText((Get-StCard $N).Disk.Path).Contains('OLD DATA - must be gone') } catch { return $false } }
    function Complete-St {
        $stTimer.Stop()
        $fails = @($script:StOut | Where-Object { $_ -like 'FAIL*' }).Count
        $script:StOut.Add($(if ($fails) { [string]$fails + ' FAILED' } else { 'ALL PASS' }))
        [System.IO.File]::WriteAllLines($SelfTest, $script:StOut)
        $form.Close()
    }
    function Start-StCountdown([int]$N) {
        # Wipe this disk... -> the code -> the countdown, as a person would; the count is stopped (or refused) later
        $st = Get-StCard $N
        $wb = Find-StButton $st 'Wipe this disk...'
        Write-St ('disk ' + $N + ': its own Wipe this disk... button') ($null -ne $wb)
        $wb.PerformClick()
        Write-St ('disk ' + $N + ': the confirm asks for the code') ($st.Mode -eq 'confirm' -and $null -ne (Find-StBox $st))
        $tb = Find-StBox $st; $go = Find-StButton $st 'Wipe this disk'
        $tb.Text = 'WRONG1'; $wrongOff = -not $go.Enabled
        $tb.Text = $st.Code; $rightOn = $go.Enabled
        Write-St ('disk ' + $N + ': Wipe stays off with a wrong code, on with the right one') ($wrongOff -and $rightOn) ('code ' + $st.Code)
        $go.PerformClick()
        Write-St ('disk ' + $N + ': the 10-second countdown started, with STOP') (($st.Mode -eq 'countdown') -and ($null -ne (Find-StButton $st 'STOP')))
    }
    function Invoke-StConfirm([int]$N) {
        $st = Get-StCard $N
        (Find-StButton $st 'Wipe this disk...').PerformClick()
        $tb = Find-StBox $st; $go = Find-StButton $st 'Wipe this disk'
        $tb.Text = 'WRONG1'; $wrongOff = -not $go.Enabled
        $tb.Text = $st.Code; $rightOn = $go.Enabled
        Write-St ('disk ' + $N + ': Wipe stays off with a wrong code, on with the right one') ($wrongOff -and $rightOn) ('code ' + $st.Code)
        $go.PerformClick()
        Write-St ('disk ' + $N + ': countdown started') ((Get-StCard $N).Mode -eq 'countdown')
    }
    $stTimer = New-Object System.Windows.Forms.Timer; $stTimer.Interval = 500
    $stTimer.Add_Tick({
        try {
            if ($SelfTestCase -eq 'handoff') {
                # opened as Disk Generalmajor's "Wipe this disk..." does: -Disk 2 (the HDD test disk)
                switch ($script:StStep) {
                    0 {
                        Write-St 'handoff: only the chosen disk has a card' (((Get-StShown) -join ',') -eq [string]$Disk) ((Get-StShown) -join ',')
                        Write-St 'handoff: its card is marked chosen' (((Get-StChosenCards) -join ',') -eq [string]$Disk)
                        Write-St 'handoff: Change disk... is there' ($null -ne (Get-StChange))
                        Write-St 'handoff: nothing started by itself (every card idle)' (@($script:FgCards.Values | Where-Object { $_.Mode -ne 'idle' }).Count -eq 0)
                        Write-St 'handoff: the status line says how to see the other disks (the header says which was chosen)' ((Get-StStatus) -match 'Change disk\.\.\." shows the other disks') (Get-StStatus)
                        Write-St 'handoff: the header (1522) says it was chosen, not "Pick the disk yourself"' (((Get-StIntro) -like ('Disk ' + $Disk + ' was chosen in Disk Generalmajor. Compare the model, serial, size and partitions on its card with the real drive.*')) -and ((Get-StIntro) -notmatch 'Pick the disk yourself')) (Get-StIntro)
                        $cc = (Get-StCard $Disk).Card.Tag
                        Write-St 'handoff: the chosen card keeps the amber frame (not the red of a wipe)' ($cc.Chosen -and $cc.Accent.ToArgb() -eq $IanitorTheme.Amber.ToArgb())
                        Start-StCountdown $Disk
                        $script:StWait = (Get-Date).AddSeconds(2); $script:StStep = 1
                    }
                    1 {
                        if ((Get-Date) -lt $script:StWait) { return }
                        $st = Get-StCard $Disk
                        (Find-StButton $st 'STOP').PerformClick()
                        Write-St 'handoff: STOP in the countdown returns to idle, no worker started' (($st.Mode -eq 'idle') -and (-not $st.StatusPath))
                        Write-St 'handoff: the test disk still holds its old data' (Test-StOld $Disk)
                        (Get-StChange).PerformClick()   # runs after this tick (BeginInvoke)
                        $script:StWait = (Get-Date).AddSeconds(1); $script:StStep = 2
                    }
                    2 {
                        if ((Get-Date) -lt $script:StWait) { return }
                        Write-St 'handoff: Change disk... shows every disk that can be wiped' (((Get-StShown) -join ',') -eq '0,2,3,4,5') ((Get-StShown) -join ',')
                        Write-St 'handoff: after Change disk... nothing is chosen' ((Get-StChosenCards).Count -eq 0 -and $script:FgChosen -eq -1)
                        Write-St 'handoff: Change disk... is gone' ($null -eq (Get-StChange))
                        Write-St 'handoff: after Change disk... the header is the plain one again' ((Get-StIntro) -match '^Pick the disk yourself') (Get-StIntro)
                        Write-St 'handoff: the stick is in the Cannot be used list' ((Get-StOffText) -match 'Disk 1 .*stick') (Get-StOffText)
                        Complete-St
                    }
                }
                return
            }
            if ($SelfTestCase -eq 'refused') {
                # -Disk 1 is the test stick: it must stay refused and NEVER be chosen (1500); the list stays folded on its
                # greyed card, with the reason; "Change disk..." then shows every disk that can be wiped
                switch ($script:StStep) {
                    0 {
                        Write-St 'refused: the refused disk is the one card shown, greyed, with no Wipe button' (((Get-StShown) -join ',') -eq [string]$Disk -and $null -eq (Find-StButton (Get-StCard $Disk) 'Wipe this disk...') -and (Get-StCard $Disk).Card.Tag.Off) ((Get-StShown) -join ',')
                        Write-St 'refused: folded (Change disk... is there)' ($null -ne (Get-StChange))
                        Write-St 'refused: nothing is chosen (no chosen card, no chosen number)' ((Get-StChosenCards).Count -eq 0 -and $script:FgChosen -eq -1)
                        Write-St 'refused: the window says why, in the shared words' ((Get-StStatus) -eq ('Disk ' + $Disk + ' cannot be wiped. It is the IanitorPE stick.')) (Get-StStatus)
                        Write-St 'refused: the intro does not say "Pick the disk yourself" and "was chosen" together' ((Get-StIntro) -notmatch 'was chosen') (Get-StIntro)
                        Write-St 'refused: every usable card is idle' (@($script:FgCards.Values | Where-Object { $_.Mode -ne 'idle' }).Count -eq 0)
                        (Get-StChange).PerformClick()   # runs after this tick (BeginInvoke)
                        $script:StWait = (Get-Date).AddSeconds(1); $script:StStep = 1
                    }
                    1 {
                        if ((Get-Date) -lt $script:StWait) { return }
                        Write-St 'refused: Change disk... shows every disk that can be wiped, nothing chosen' (((Get-StShown) -join ',') -eq '0,2,3,4,5' -and (Get-StChosenCards).Count -eq 0 -and $script:FgChosen -eq -1) ((Get-StShown) -join ',')
                        Write-St 'refused: the Cannot be used list names it' ((Get-StOffText) -match ('Disk ' + $Disk + ' .*stick')) (Get-StOffText)
                        Complete-St
                    }
                }
                return
            }
            if ($SelfTestCase -eq 'changed') {
                # -DiskKey of another disk: "not the disk Disk Generalmajor meant"; folded on its greyed card, never chosen
                Write-St 'changed: the disk is one greyed card with no Wipe button' (((Get-StShown) -join ',') -eq [string]$Disk -and $null -eq (Find-StButton (Get-StCard $Disk) 'Wipe this disk...') -and (Get-StCard $Disk).Card.Tag.Off) ((Get-StShown) -join ',')
                Write-St 'changed: folded, nothing chosen' ($null -ne (Get-StChange) -and (Get-StChosenCards).Count -eq 0 -and $script:FgChosen -eq -1)
                Write-St 'changed: the window says it is not the disk Disk Generalmajor meant' ((Get-StStatus) -match ('Disk ' + $Disk + ' is not the disk Disk Generalmajor meant any more')) (Get-StStatus)
                Complete-St; return
            }
            if ($SelfTestCase -eq 'inuse') {
                # the test wrote an in-use note for disk 2 (Effigi copying from it); -Disk 2 asks for that disk
                switch ($script:StStep) {
                    0 {
                        Write-St 'inuse: the disk in use is a greyed card with no Wipe button' (((Get-StShown) -join ',') -eq '2' -and $null -eq (Find-StButton (Get-StCard 2) 'Wipe this disk...') -and (Get-StCard 2).Card.Tag.Off) ((Get-StShown) -join ',')
                        Write-St 'inuse: its card says by what' (@((Get-StCard 2).Card.Controls | Where-Object { $_ -is [System.Windows.Forms.Label] -and $_.Text -match 'In use: Effigi is copying from this disk' }).Count -eq 1)
                        Write-St 'inuse: -Disk on it is refused (not chosen, but folded on it)' ($script:FgChosen -eq -1 -and $null -ne (Get-StChange))
                        Write-St 'inuse: the window says why' ((Get-StStatus) -match 'Disk 2 cannot be wiped now: Effigi is copying from it') (Get-StStatus)
                        (Get-StChange).PerformClick()   # runs after this tick (BeginInvoke)
                        $script:StWait = (Get-Date).AddSeconds(1); $script:StStep = 1
                    }
                    1 {
                        if ((Get-Date) -lt $script:StWait) { return }
                        # another tool starts on disk 0 during its countdown: the wipe must not start
                        Write-St 'inuse: the Cannot be used list says by what' ((Get-StOffText) -match 'Disk 2 .*In use: Effigi is copying from this disk') (Get-StOffText)
                        Start-StCountdown 0
                        [void](Set-IanitorDiskInUse -Tool 'disk-general' -Doing 'changing its partitions' -Writes $true -Disk (Get-StCard 0).Disk -ProcessId ([int]$env:IANITOR_TEST_PID))
                        $script:StWait = (Get-Date).AddSeconds(12); $script:StStep = 2
                    }
                    2 {
                        $st = Get-StCard 0
                        if ($st.Mode -eq 'countdown' -and (Get-Date) -lt $script:StWait) { return }
                        Write-St 'inuse: at zero the count gives up, no worker started' ($st.Mode -eq 'idle' -and -not $st.StatusPath) $st.Mode
                        Write-St 'inuse: the window says nothing was written, and why' ((Get-StStatus) -match 'Disk 0: NOT wiped, nothing was written\. In use: Disk Generalmajor') (Get-StStatus)
                        Write-St 'inuse: the test disk still holds its old data' (Test-StOld 0)
                        Write-St 'inuse: disk 0 is now in the Cannot be used list' ((Get-StOffText) -match 'Disk 0 .*In use: Disk Generalmajor') (Get-StOffText)
                        Complete-St
                    }
                }
                return
            }
            switch ($script:StStep) {
                0 {
                    Write-St 'stick card has no Wipe button' ($null -eq (Find-StButton (Get-StCard 1) 'Wipe this disk...'))
                    Write-St 'the stick is in the Cannot be used list with its reason' ((Get-StOffText) -match 'Disk 1 .*stick') (Get-StOffText)
                    Write-St 'nothing pre-selected (every usable card is idle)' (@($script:FgCards.Values | Where-Object { $_.Mode -ne 'idle' }).Count -eq 0)
                    Write-St 'no -Disk: no card chosen, nothing folded' ((Get-StChosenCards).Count -eq 0 -and $null -eq (Get-StChange) -and ((Get-StShown) -join ',') -eq '0,2,3,4,5') ((Get-StShown) -join ',')
                    Write-St 'USB SSD card offers Overwrite anyway, no Wipe' (($null -ne (Find-StButton (Get-StCard 4) 'Overwrite anyway')) -and ($null -eq (Find-StButton (Get-StCard 4) 'Wipe this disk...')))
                    Write-St 'frozen SSD card offers Check again' ($null -ne (Find-StButton (Get-StCard 3) 'Check again'))
                    Write-St 'HDD card offers Unhide it first' ($null -ne (Find-StButton (Get-StCard 2) 'Unhide it first'))
                    Invoke-StConfirm 2
                    # 1521: the card being counted down has the red frame; the other cards' Wipe is greyed; the text names the disk
                    $c2 = (Get-StCard 2).Card.Tag
                    Write-St '1521: the countdown card is framed in red (chosen look, Bad accent)' ($c2.Chosen -and $c2.Accent.ToArgb() -eq $IanitorTheme.Bad.ToArgb())
                    $w0 = Find-StButton (Get-StCard 0) 'Wipe this disk...'
                    Write-St '1521: during a countdown the other cards'' Wipe buttons are greyed' ($null -ne $w0 -and -not $w0.Enabled)
                    Start-FgConfirm 0
                    Write-St '1521: and a second confirm is refused even if called' ((Get-StCard 0).Mode -eq 'idle' -and (Get-StStatus) -match 'Disk 2 is counting down')
                    Write-St '1521: the countdown names the disk (model, Windows computer name)' ((Get-StCard 2).UiCount.Text -match '^Wiping disk 2 \(.+\) in \d+ seconds?\.\.\.$') ((Get-StCard 2).UiCount.Text)
                    $script:StWait = (Get-Date).AddSeconds(30); $script:StStep = 1
                }
                1 {
                    if ((Get-Date) -lt $script:StWait -and (Get-StCard 2).Mode -eq 'countdown') { return }
                    Write-St 'disk 2: the countdown ended and the wipe started' ((Get-StCard 2).Mode -in @('running', 'finished'))
                    # a running wipe does not grey the others: wiping in parallel stays possible
                    $w0 = Find-StButton (Get-StCard 0) 'Wipe this disk...'
                    Write-St '1521: during a RUNNING wipe the other Wipe buttons are on again' ($null -ne $w0 -and $w0.Enabled)
                    Invoke-StConfirm 0
                    $script:StWait = (Get-Date).AddSeconds(2); $script:StStep = 2
                }
                2 {
                    if ((Get-Date) -lt $script:StWait) { return }
                    $st0 = Get-StCard 0
                    (Find-StButton $st0 'STOP').PerformClick()
                    Write-St 'disk 0: STOP in the countdown returns to idle, no worker started' (($st0.Mode -eq 'idle') -and (-not $st0.StatusPath))
                    Invoke-StConfirm 5
                    $script:StWait = (Get-Date).AddSeconds(90); $script:StStep = 3
                }
                3 {
                    $a = Get-StCard 2; $b = Get-StCard 5
                    if (($a.Mode -ne 'finished' -or $b.Mode -ne 'finished') -and (Get-Date) -lt $script:StWait) { return }
                    Write-St 'disk 2 (HDD): wiped' ($a.Status -and $a.Status.State -eq 'done') ([string]$a.Status.Message)
                    Write-St 'disk 2: certificate written' ([bool]($a.CertPath -and (Test-Path -LiteralPath $a.CertPath))) $a.CertPath
                    $txt = ''; try { $txt = [System.IO.File]::ReadAllText($a.Disk.Path) } catch { }
                    Write-St 'disk 2: old data gone from the test file' (-not $txt.Contains('OLD DATA - must be gone'))
                    Write-St 'disk 5 (NVMe that refuses): NOT wiped, refused' ($b.Status -and $b.Status.State -eq 'failed' -and $b.Status.Refused) ([string]$b.Status.Message)
                    $ow = Find-StButton $b 'Overwrite anyway'
                    Write-St 'disk 5: offers Overwrite anyway after the refusal' ($null -ne $ow)
                    $ow.PerformClick()
                    Write-St 'disk 5: method is now overwrite only' ((Get-StCard 5).Method -eq 'random-ssd')
                    Invoke-StConfirm 5
                    $script:StWait = (Get-Date).AddSeconds(90); $script:StStep = 4
                }
                4 {
                    $b = Get-StCard 5
                    if ($b.Mode -ne 'finished' -and (Get-Date) -lt $script:StWait) { return }
                    Write-St 'disk 5: overwrite only finished' ($b.Status -and $b.Status.State -eq 'done') ([string]$b.Status.Message)
                    $ct = ''; if ($b.CertPath -and (Test-Path -LiteralPath $b.CertPath)) { $ct = [System.IO.File]::ReadAllText($b.CertPath) }
                    Write-St 'disk 5: certificate says spare cells NOT reached' ($ct -match 'Spare cells:\s+NOT reached')
                    Write-St 'disk 0: never touched (no old-data loss)' ([System.IO.File]::ReadAllText((Get-StCard 0).Disk.Path).Contains('OLD DATA - must be gone'))
                    Complete-St
                }
            }
        } catch {
            $script:StOut.Add('FAIL exception at step ' + $script:StStep + ': ' + $_.Exception.Message)
            $stTimer.Stop(); [System.IO.File]::WriteAllLines($SelfTest, $script:StOut); $form.Close()
        }
    })
    $form.Add_Shown({ $stTimer.Start() })
}

[void]$form.ShowDialog()
