<#
  ianitor-footgun.ps1 - Footgun, "Wipe a disk": the Ianitor disk wipe tool (decisions Q130-141, Erlend 1 Dec 2026).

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

  Usage:
    ianitor-footgun.ps1                      the window
    ianitor-footgun.ps1 -Probe               no UI: each disk, why it is refused or how it would be wiped (read-only)
    ianitor-footgun.ps1 -FakeDisks <json>    test disks whose targets are FILES (never a real disk)
    ianitor-footgun.ps1 -FakeDisks <json> -RenderPng <png> [-RenderState list|confirm|countdown|running|done|refused]
                        [-RenderDisk N] [-TestWidth W] [-TestHeight H]      draw the window to a PNG and exit

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1, IanitorCommon.ps1, IanitorWipe.ps1, IanitorWipeWorker.ps1.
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
    [string]$SelfTest    # test only, needs -FakeDisks: clicks through the real window and writes the results here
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
    'Footgun - disks (read-only report; nothing is written)'
    'In the PE: ' + (Test-FgIsPe) + '   elevated: ' + (Test-FgAdmin) + '   PE source drive: ' + (Get-FgPeSourceLetter)
    ''
    foreach ($d in (Get-FgAllDisks)) {
        (Get-FgDiskLine $d) + '   serial "' + $d.Serial + '"   media ' + $d.Media
        if (@($d.Refuse).Count) { foreach ($r in $d.Refuse) { '   REFUSED: ' + $r } ; ''; continue }
        $m = Get-FgMethods $d
        '   firmware erases: ' + $(if ($m.Firmware.Count) { ($m.Firmware | ForEach-Object { $_ + $(if ($m.Blocked.ContainsKey($_)) { ' (blocked: ' + $m.Blocked[$_] + ')' } else { '' }) }) -join ', ' } else { 'none found' })
        '   default: ' + $(if ($m.Default) { Get-FgMethodName $m.Default } else { '(none: the card explains and offers "Overwrite anyway")' })
        $hid = Get-FgHiddenArea $d
        if ($hid.Hpa) { '   HPA: ' + (Format-FgSize $hid.Hpa) + ' hidden' }
        if ($hid.Dco) { '   DCO: ' + (Format-FgSize $hid.Dco) + ' hidden' }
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
    # logo B (Erlend, 1 Dec: "We have to go B" + crosshairs around the whole boot): a boot inside the crosshairs
    param([int]$Size)
    $bmp = New-Object System.Drawing.Bitmap($Size, $Size); $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $k = $Size / 100.0; $pw = [float][Math]::Max(1.0, 3.6 * $k)
    $ring = New-Object System.Drawing.Pen($IanitorTheme.Bad, $pw)
    $g.DrawEllipse($ring, [float](10 * $k), [float](10 * $k), [float](80 * $k), [float](80 * $k))
    foreach ($t in @(@(50, 2, 50, 20), @(50, 80, 50, 98), @(2, 50, 20, 50), @(80, 50, 98, 50))) {
        $g.DrawLine($ring, [float]($t[0] * $k), [float]($t[1] * $k), [float]($t[2] * $k), [float]($t[3] * $k))
    }
    $pts = @(@(33, 24), @(50, 24), @(50, 50), @(66, 54), @(72, 60), @(72, 70), @(29, 70), @(29, 57), @(33, 44))
    $pf = New-Object 'System.Drawing.PointF[]' $pts.Count
    for ($i = 0; $i -lt $pts.Count; $i++) { $pf[$i] = New-Object System.Drawing.PointF(([float]($pts[$i][0] * $k)), ([float]($pts[$i][1] * $k))) }
    $fill = New-Object System.Drawing.SolidBrush($IanitorTheme.SlateRise)
    $bp = New-Object System.Drawing.Pen($IanitorTheme.Amber, $pw); $bp.LineJoin = 'Round'
    $g.FillPolygon($fill, $pf); $g.DrawPolygon($bp, $pf)
    $g.DrawLine($bp, [float](29 * $k), [float](65 * $k), [float](72 * $k), [float](65 * $k))
    $db = New-Object System.Drawing.SolidBrush($IanitorTheme.Bad); $r = [float][Math]::Max(1.2, 3.2 * $k)
    $g.FillEllipse($db, [float](62 * $k - $r), [float](60 * $k - $r), [float](2 * $r), [float](2 * $r))
    $ring.Dispose(); $fill.Dispose(); $bp.Dispose(); $db.Dispose(); $g.Dispose()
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

function Get-FgWorkDir {
    if ($script:FgWorkDir) { return $script:FgWorkDir }
    # the job and status files: X:\Windows\Temp in the PE; on the build laptop the test folder beside the tool
    # (test\out\work, kept out of git; scratch stays in the developer's own scratch folder, Erlend's rule)
    $d = Join-Path $script:FgHere 'test\out\work'
    if (Test-FgIsPe) { $d = 'X:\Windows\Temp\ianitor-footgun' }
    New-Item -ItemType Directory -Force -Path $d | Out-Null
    $script:FgWorkDir = $d; return $d
}

function Get-FgCertDir {
    if ($script:FgFake) { $d = Join-Path $script:FgHere 'test\out\certs'; New-Item -ItemType Directory -Force -Path $d | Out-Null; return $d }
    $d = Get-FgLogDir
    # outside the PE with no stick (a VHDX test on the build laptop) there is no X:, so the test folder is used
    if ($d -eq 'X:\' -and -not (Test-FgIsPe)) { $d = Join-Path $script:FgHere 'test\out\certs' }
    try { if (-not (Test-Path $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null } } catch { $d = 'X:\' }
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
        Card = $null; UiPhase = $null; UiBar = $null; UiInfo = $null; UiStop = $null; UiCount = $null; Note = ''
    }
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
    Build-FgList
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
    $l = $script:FgList
    $l.SuspendLayout(); $l.Controls.Clear()
    $keys = @($script:FgCards.Keys | Sort-Object { [int]$_ })
    if ($keys.Count -eq 0) { $l.Controls.Add((New-FgRow -Icon 'info' -Text 'No disks found.' -Width (Get-FgInnerWidth))) }
    foreach ($k in $keys) {
        $st = $script:FgCards[$k]
        $card = New-IanitorCard -Width (Get-FgCardWidth) -Height 60
        $card.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 10)
        $st.Card = $card
        Build-FgCard $st
        $l.Controls.Add($card)
    }
    $l.ResumeLayout()
}

function Add-FgToCard($St, $Ctl) {
    $inner = $St.Card.Tag
    $inner.Controls.Add($Ctl)
}

function Build-FgCard($St) {
    # (re)builds one card for its current mode: idle, confirm, countdown, running, finished
    $card = $St.Card; $d = $St.Disk; $W = (Get-FgInnerWidth)
    $card.SuspendLayout(); $card.Controls.Clear()
    $card.Width = Get-FgCardWidth
    $inner = New-Object System.Windows.Forms.FlowLayoutPanel
    $inner.FlowDirection = 'TopDown'; $inner.WrapContents = $false; $inner.AutoSize = $true; $inner.AutoSizeMode = 'GrowAndShrink'
    $inner.BackColor = $IanitorTheme.SlateRise; $inner.Location = New-Object System.Drawing.Point(14, 8)
    $card.Tag = $inner; $card.Controls.Add($inner)
    $St.UiPhase = $null; $St.UiBar = $null; $St.UiInfo = $null; $St.UiStop = $null; $St.UiCount = $null
    $refused = (@($d.Refuse).Count -gt 0)

    # --- what the disk is (always shown) ---
    $kind = $d.Bus; if ($d.Media -and $d.Media -ne 'Unspecified') { $kind = $kind + ' ' + $d.Media }
    $titleCol = $IanitorTheme.Amber; if ($refused) { $titleCol = $IanitorTheme.TextDim }
    # finding 5: the disk's own ID right after its number, so two look-alike disks (same model, size, no serial) differ
    $sid = ''; if ($script:FgIds -and $script:FgIds.ContainsKey([int]$d.Number)) { $sid = '    ' + $script:FgIds[[int]$d.Number].Short }
    Add-FgToCard $St (New-FgRow -Icon 'disk' -Text ('Disk {0}{4}    {1}    {2}    {3}' -f $d.Number, $d.Model, (Format-FgSize $d.Size), $kind, $sid) -Color $titleCol -IconColor $titleCol -Bold -Width $W)
    $sn = $d.Serial; if (-not $sn) { $sn = '(the disk reports none)' }
    Add-FgToCard $St (New-FgRow -Icon 'serial' -Text ('Serial ' + $sn) -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W)
    $parts = @($d.Partitions)
    if ($parts.Count -eq 0) {
        $pt = 'No partitions (the disk is blank, or it is new)'
        # 535B: no partition table, but the whole disk can still be a ZFS / LUKS / RAID member
        if ($d.PSObject.Properties['WholeId'] -and $d.WholeId) { $pt = 'No partitions, but the whole disk is ' + (Get-IanitorIdWhat $d.WholeId) }
    }
    else {
        $bits = @(); foreach ($p in $parts) {
            $s = ''; if ($p.Letter) { $s = $p.Letter + ': ' }
            $s += (Format-FgSize $p.Size); $nm = Get-FgPartName $p; if ($nm) { $s += ' ' + $nm }
            $lb = $p.Label; if (-not $lb -and $p.PSObject.Properties['Id'] -and $p.Id -and $p.Id.Role -ne 'member') { $lb = $p.Id.Label }
            if ($lb) { $s += ' "' + $lb + '"' }
            $bits += $s }
        $pt = $parts.Count.ToString() + ' partition' + $(if ($parts.Count -ne 1) { 's' } else { '' }) + ':  ' + ($bits -join ',  ')
    }
    Add-FgToCard $St (New-FgRow -Icon 'parts' -Text $pt -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W)
    foreach ($win in @($d.Windows)) {   # not $w: PowerShell names ignore case, and $W is the width
        $t = 'Windows found on ' + $win.Letter + ':'; if ($win.ComputerName) { $t += '    computer name ' + $win.ComputerName }
        Add-FgToCard $St (New-FgRow -Icon 'windows' -Text $t -Color $IanitorTheme.Gold -IconColor $IanitorTheme.Info -Width $W)
    }
    if ($refused) {
        foreach ($r in $d.Refuse) { Add-FgToCard $St (New-FgRow -Icon 'bad' -Text $r -Color $IanitorTheme.Bad -Width $W) }
        Complete-FgCard $St; return
    }
    switch ($St.Mode) {
        'idle'      { Add-FgIdleRows $St $W }
        'confirm'   { Add-FgConfirmRows $St $W }
        'countdown' { Add-FgCountdownRows $St $W }
        'running'   { Add-FgRunningRows $St $W }
        'finished'  { Add-FgFinishedRows $St $W }
    }
    Complete-FgCard $St
}

function Complete-FgCard($St) {
    $inner = $St.Card.Tag
    $St.Card.Height = $inner.PreferredSize.Height + 18
    $St.Card.ResumeLayout()
}

function Add-FgIdleRows($St, [int]$W) {
    $d = $St.Disk; $m = $St.Methods
    $hid = Get-FgHiddenArea $d
    if ($hid.Hpa -gt 0 -and -not $St.HpaUnhidden) {
        Add-FgToCard $St (New-FgRow -Icon 'hidden' -Text ('This disk hides ' + (Format-FgSize $hid.Hpa) + ' at its end (an HPA). The wipe will not reach it unless it is unhidden first. Unhiding lasts until the PC is switched off; nothing on the disk is changed for good.') -Color $IanitorTheme.Warn -Width $W)
        $br = New-FgButtonRow; $b = New-FgButton -Text 'Unhide it first' -Icon 'hidden'; $b.Tag = $d.Number
        $b.Add_Click({ param($s, $e) Invoke-FgUnhide ([int]$s.Tag) }); $br.Controls.Add($b); Add-FgToCard $St $br
    }
    if ($hid.Dco -gt 0) {
        Add-FgToCard $St (New-FgRow -Icon 'hidden' -Text ('This disk also hides ' + (Format-FgSize $hid.Dco) + ' with a DCO, a setting that makes it report itself smaller. Footgun does not change it (that change is permanent), so the wipe does not reach that part. The certificate says so.') -Color $IanitorTheme.Warn -Width $W)
    }
    if ($d.Ata -and $d.Ata.Ok -and $d.Ata.SecurityFrozen -and -not $St.Method) {
        Add-FgToCard $St (New-FgRow -Icon 'warn' -Text 'This drive is "frozen": the PC''s firmware locked its Secure Erase when the PC started. Ways out: wipe it in another PC; on a desktop, unplug the drive''s POWER cable and plug it back in while the PC runs (at your own risk: some boards dislike it), then press Check again; or overwrite it (below).' -Color $IanitorTheme.Warn -Width $W)
        $br = New-FgButtonRow; $b = New-FgButton -Text 'Check again' -Icon 'refresh'; $b.Add_Click({ Update-FgDisks }); $br.Controls.Add($b); Add-FgToCard $St $br
    }
    if ($m.IsFlash -and -not $St.Method) {
        $why = 'This drive did not offer its own erase.'
        if ($m.Notes -contains 'usb') { $why = 'This drive sits in a USB box, and most USB boxes do not pass the drive''s own erase command on.' }
        elseif ($m.Notes -contains 'all-blocked') { $why = 'This drive''s own erase is blocked (see above).' }
        Add-FgToCard $St (New-FgRow -Icon 'warn' -Text ($why + ' An overwrite reaches every sector Windows can see, but not the spare cells an SSD keeps for itself, so old data can survive there. The certificate will say so. Better: take the drive out of the box, or try another PC.') -Color $IanitorTheme.Bad -Width $W)
        $br = New-FgButtonRow; $b = New-FgButton -Text 'Overwrite anyway' -Icon 'warn' -IconColor $IanitorTheme.Bad; $b.Tag = $d.Number
        $b.Add_Click({ param($s, $e) $st = $script:FgCards[[string]$s.Tag]; $st.Method = 'random-ssd'; Build-FgCard $st }); $br.Controls.Add($b); Add-FgToCard $St $br
        return
    }
    $mt = 'Wipe method:  ' + (Get-FgMethodName $St.Method)
    Add-FgToCard $St (New-FgRow -Icon 'method' -Text $mt -Width $W)
    if ($St.Method -eq 'random-ssd') { Add-FgToCard $St (New-FgRow -Icon 'warn' -Text 'Overwrite only: the spare cells inside the drive are not reached. The certificate says so.' -Color $IanitorTheme.Bad -Width $W) }
    if (Test-FgFirmwareMethod $St.Method) {
        Add-FgToCard $St (New-FgRow -Icon 'check' -Text 'Checked: Footgun reads a sample of the disk before and after the erase; none of it may come back unchanged.' -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W)
    } else {
        $cb = New-Object System.Windows.Forms.CheckBox; $cb.Text = 'Check every sector afterwards (doubles the time). A sample is always checked.'
        $cb.AutoSize = $true; $cb.ForeColor = $IanitorTheme.Text; $cb.BackColor = $IanitorTheme.SlateRise; $cb.Checked = [bool]$St.FullCheck
        $cb.Tag = $St.Disk.Number; $cb.Margin = New-Object System.Windows.Forms.Padding(22, 2, 0, 2)
        $cb.Add_CheckedChanged({ param($s, $e) $script:FgCards[[string]$s.Tag].FullCheck = $s.Checked })
        Add-FgToCard $St $cb
    }
    $br = New-FgButtonRow
    $wb = New-FgButton -Text 'Wipe this disk...' -Icon 'wipe' -Height 34; $wb.Tag = $d.Number
    $wb.Add_Click({ param($s, $e) Start-FgConfirm ([int]$s.Tag) }); $br.Controls.Add($wb)
    $c = New-FgButton -Text 'Change method' -Icon 'method'; $c.Tag = $d.Number
    $c.Add_Click({ param($s, $e) Show-FgMethodMenu $s ([int]$s.Tag) }); $br.Controls.Add($c)
    Add-FgToCard $St $br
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
    if (-not (Test-FgAdmin) -and -not $script:FgFake) { Set-FgStatus 'Footgun needs an elevated session (in the PE it always has one).' -Bad; return }
    $st.Mode = 'confirm'; Build-FgCard $st; Update-FgLayout
    $tb = $st.Card.Tag.Controls | Where-Object { $_ -is [System.Windows.Forms.TextBox] } | Select-Object -First 1
    if ($tb) { [void]$tb.Focus() }
}

function Add-FgConfirmRows($St, [int]$W) {
    $d = $St.Disk
    Add-FgToCard $St (New-FgRow -Icon 'warn' -Text ('Wipe ' + (Get-FgDiskLine $d) + '?  Everything on it is lost for good. Method: ' + (Get-FgMethodName $St.Method) + '.') -Color $IanitorTheme.Bad -Bold -Width $W)
    # 535B / 534A: data Windows does not name (ext4, a ZFS pool member, LUKS ...) gets its own amber rows, role icon first
    foreach ($fl in @(Get-FgForeignLines $d)) {
        Add-FgToCard $St (New-FgRow -Icon ('role-' + $fl.Role) -Text (@($fl.Lines) -join '  ') -Color $IanitorTheme.Amber -Width $W)
    }
    if ($d.IdWeak) { Add-FgToCard $St (New-FgRow -Icon 'warn' -Text 'This disk reports no serial number. Footgun knows it by its model, size and partitions. Do not plug disks in or out until the wipe has started.' -Color $IanitorTheme.Warn -Width $W) }
    if (-not (Test-FgCertKept (Get-FgCertDir))) { Add-FgToCard $St (New-FgRow -Icon 'log' -Text $script:FgNoStickText -Color $IanitorTheme.Warn -Width $W) }
    $how = 'To go ahead, type the last 6 characters of its serial (also on the drive''s label):'
    if (-not $St.CodeFromSerial) { $how = 'This disk has no usable serial. To go ahead, type this code:' }
    Add-FgToCard $St (New-FgRow -Icon 'serial' -Text ($how + '   ' + $St.Code) -Color $IanitorTheme.Gold -Width $W)
    $tb = New-Object System.Windows.Forms.TextBox
    $tb.Size = New-Object System.Drawing.Size(160, 26); $tb.Font = $IanitorTheme.MonoFont; $tb.CharacterCasing = 'Upper'
    $tb.BackColor = $IanitorTheme.SlateDark; $tb.ForeColor = $IanitorTheme.Text; $tb.BorderStyle = 'FixedSingle'
    $tb.Margin = New-Object System.Windows.Forms.Padding(24, 4, 0, 4); $tb.Tag = $d.Number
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
        $btn = $c.Card.Tag.Controls | ForEach-Object { if ($_ -is [System.Windows.Forms.FlowLayoutPanel]) { $_.Controls } } | Where-Object { $_.Text -eq 'Wipe this disk' } | Select-Object -First 1
        if ($btn) {
            $ok = ($s.Text.Trim() -ceq $c.Code)
            $btn.Enabled = $ok
            if ($ok) { $btn.ForeColor = $IanitorTheme.Bad; $btn.FlatAppearance.BorderColor = $IanitorTheme.Bad } else { $btn.ForeColor = $IanitorTheme.TextDim; $btn.FlatAppearance.BorderColor = $IanitorTheme.Line }
        }
    })
}

function Start-FgCountdown([int]$Num) {
    $st = $script:FgCards[[string]$Num]
    $st.Mode = 'countdown'; $st.CountEnd = (Get-Date).AddSeconds(10)
    Build-FgCard $st; Update-FgLayout
    $script:FgTimer.Start()
}

function Add-FgCountdownRows($St, [int]$W) {
    $big = New-Object System.Drawing.Font('Calibri', 16, [System.Drawing.FontStyle]::Bold)
    $row = New-FgRow -Icon 'clock' -Text ('Wiping disk ' + $St.Disk.Number + ' in 10 seconds...') -Color $IanitorTheme.Amber -Width $W -Font $big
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
    $dir = Get-FgWorkDir
    $id = 'disk' + $d.Number + '-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
    $St.StatusPath = Join-Path $dir ($id + '.status.json'); $St.StopPath = Join-Path $dir ($id + '.stop'); $St.JobFile = Join-Path $dir ($id + '.job.json')
    $model = ($d.Model -replace '[^A-Za-z0-9]+', '-').Trim('-'); if ($model.Length -gt 30) { $model = $model.Substring(0, 30) }
    $St.CertPath = Join-Path (Get-FgCertDir) ('footgun-disk' + $d.Number + '-' + $model + '-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt')
    $parts = @(); foreach ($p in @($d.Partitions)) { $s = ''; if ($p.Letter) { $s = $p.Letter + ': ' }; $s += (Format-FgSize $p.Size) + ' ' + (Get-FgPartName $p); if ($p.Label) { $s += ' "' + $p.Label + '"' }; $parts += $s.Trim() }
    $ptext = 'no partitions'; if ($parts.Count) { $ptext = [string]$parts.Count + ' partition(s): ' + ($parts -join ', ') }
    $wins = @(); foreach ($win in @($d.Windows)) { $t = $win.Letter + ':'; if ($win.ComputerName) { $t += ' "' + $win.ComputerName + '"' }; $wins += $t }
    $hid = Get-FgHiddenArea $d
    $htext = 'none found'
    if (-not $d.Ata -or -not $d.Ata.Ok) { $htext = 'not checked (only SATA disks answering ATA commands can hide areas; NVMe has none)' }
    if ($hid.Hpa -gt 0) { if ($St.HpaUnhidden) { $htext = 'an HPA of ' + (Format-FgSize $hid.Hpa) + ' was unhidden for this wipe' } else { $htext = 'an HPA of ' + (Format-FgSize $hid.Hpa) + ' was NOT reached' } }
    if ($hid.Dco -gt 0) { $htext += '; a DCO hides ' + (Format-FgSize $hid.Dco) + ', NOT reached' }
    $pw = ''; if ($St.Method -like 'ata-secure*') { $pw = 'Footgun' + (Get-Random -Minimum 1000 -Maximum 9999) }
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
    $psi.FileName = 'powershell.exe'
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
    if (-not (Show-FgAsk -Title 'Stop the wipe' -Lines @(('Stop wiping disk ' + $Num + '?'), 'The disk will be partly overwritten: treat it as NOT wiped. The certificate says so.') -OkText 'Stop the wipe')) { return }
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
        $u = New-FgButton -Text 'Make it usable (GPT + empty NTFS)' -Icon 'usable'; $u.Tag = $St.Disk.Number
        $u.Add_Click({ param($x, $e) Invoke-FgMakeUsable ([int]$x.Tag) }); $br.Controls.Add($u)
    }
    if ($s -and $s.Refused -and $St.Methods -and $St.Methods.IsFlash) {
        $o = New-FgButton -Text 'Overwrite anyway' -Icon 'warn' -IconColor $IanitorTheme.Bad; $o.Tag = $St.Disk.Number
        $o.Add_Click({ param($x, $e) $c2 = $script:FgCards[[string]$x.Tag]; $c2.Method = 'random-ssd'; $c2.Mode = 'idle'; Build-FgCard $c2; Update-FgLayout }); $br.Controls.Add($o)
    }
    $a = New-FgButton -Text 'Back to the disk' -Icon 'refresh'; $a.Tag = $St.Disk.Number
    $a.Add_Click({ param($x, $e) Update-FgDisks; Update-FgLayout }); $br.Controls.Add($a)
    Add-FgToCard $St $br
}

function Open-FgCert([int]$Num) {
    $p = $script:FgCards[[string]$Num].CertPath
    if (-not $p -or -not (Test-Path -LiteralPath $p)) { Set-FgStatus 'The certificate is not there.' -Bad; return }
    $viewer = Join-Path $script:FgHere 'ianitor-logs.ps1'
    try {
        if (Test-Path $viewer) { Start-Process -FilePath 'powershell.exe' -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"' + $viewer + '"'), '-Open', ('"' + $p + '"')) | Out-Null }
        # Dossier's notepad when the viewer is not beside this tool (3 Dec); Microsoft Notepad only off the PE
        elseif (Test-Path 'X:\Program Files\Dossier\dossier.exe') { Start-Process -FilePath 'X:\Program Files\Dossier\dossier.exe' -ArgumentList @('edit', ('"' + $p + '"')) | Out-Null }
        else { Start-Process -FilePath 'notepad.exe' -ArgumentList @(('"' + $p + '"')) | Out-Null }
    } catch { Set-FgStatus ('Could not open the certificate: ' + $_.Exception.Message) -Bad }
}

function Invoke-FgMakeUsable([int]$Num) {
    # 139B: GPT + one empty NTFS partition named "Wiped <date>"
    $st = $script:FgCards[[string]$Num]; $d = $st.Disk
    if (-not (Show-FgAsk -Title 'Make it usable' -Lines @(('Disk ' + $Num + ' gets a GPT partition table and one empty NTFS partition named "Wiped ' + (Get-Date -Format 'yyyy-MM-dd') + '".'), 'Only the new, empty layout is written.') -OkText 'Make it usable')) { return }
    if ($d.Fake) { $st.Note = 'Test disk: a real disk would now get GPT + an empty NTFS partition.'; Build-FgCard $st; Update-FgLayout; return }
    try {
        $now = Get-Disk -Number $Num
        if ($now.UniqueId -ne $d.UniqueId) { Set-FgStatus ('Disk ' + $Num + ' is not the wiped disk any more. Nothing was done.') -Bad; return }
        if ($now.OperationalStatus -match 'Offline') { Set-Disk -Number $Num -IsOffline $false }
        if ($now.PartitionStyle -eq 'RAW') { Initialize-Disk -Number $Num -PartitionStyle GPT }
        $np = New-Partition -DiskNumber $Num -UseMaximumSize -AssignDriveLetter
        Format-Volume -Partition $np -FileSystem NTFS -NewFileSystemLabel ('Wiped ' + (Get-Date -Format 'yyyy-MM-dd')) -Confirm:$false | Out-Null
        $st.Note = 'Made usable: GPT + an empty NTFS partition.'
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
    param([string]$Title, [string[]]$Lines, [string]$OkText = 'OK')
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = $Title; $dlg.StartPosition = 'CenterParent'; $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.BackColor = $IanitorTheme.Slate; $dlg.ForeColor = $IanitorTheme.Text; $dlg.Font = $IanitorTheme.UiFont; Set-IanitorIcon $dlg
    $y = 16
    foreach ($ln in $Lines) {
        $l = New-IanitorLabel -Text $ln; $l.MaximumSize = New-Object System.Drawing.Size(440, 0); $l.Location = New-Object System.Drawing.Point(18, $y)
        $dlg.Controls.Add($l); $y += $l.PreferredSize.Height + 6
    }
    $ok = New-FgButton -Text $OkText -Icon 'ok'; $ok.Location = New-Object System.Drawing.Point(18, ($y + 10)); $ok.DialogResult = 'OK'
    $cn = New-FgButton -Text 'Cancel' -Icon 'close'; $cn.Location = New-Object System.Drawing.Point(($ok.Right + 10), ($y + 10)); $cn.DialogResult = 'Cancel'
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
            elseif ($st.UiCount) { $st.UiCount.Text = 'Wiping disk ' + $st.Disk.Number + ' in ' + $left + ' second' + $(if ($left -ne 1) { 's' } else { '' }) + '...' }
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
    $cw = Get-FgCardWidth
    foreach ($c in @($script:FgList.Controls)) {
        if ($c.Tag -is [System.Windows.Forms.FlowLayoutPanel] -and $c.Width -ne $cw) {
            $num = $null; foreach ($k in $script:FgCards.Keys) { if ($script:FgCards[$k].Card -eq $c) { $num = $k } }
            if ($num) { Build-FgCard $script:FgCards[$num] }
        }
    }
}

$fw = 900; $fh = 760; if ($TestWidth -gt 0) { $fw = $TestWidth }; if ($TestHeight -gt 0) { $fh = $TestHeight }
$form = New-IanitorForm -Title 'Ianitor - Footgun (wipe a disk)' -Width $fw -Height $fh
$form.MinimumSize = New-Object System.Drawing.Size(560, 420)
try { $form.Icon = [System.Drawing.Icon]::FromHandle((New-FgLogoBitmap 32).GetHicon()) } catch { }
$script:FgForm = $form
$page = New-IanitorScrollPage -Form $form
$script:FgRoot = $page.Root
[void](Add-IanitorPageFoot -Page $page -Form $form -Credit 'Footgun writes over the whole disk itself, or tells the drive to erase itself (SSDs and NVMe drives keep spare cells an overwrite never reaches). One pass is enough today (NIST SP 800-88, revision 2). Every wipe is checked and leaves a certificate on the stick.')

# header: the logo beside the name
$head = New-Object System.Windows.Forms.Panel; $head.BackColor = $IanitorTheme.Slate; $head.Size = New-Object System.Drawing.Size(600, 52)
$logo = New-Object System.Windows.Forms.PictureBox; $logo.Size = New-Object System.Drawing.Size(48, 48); $logo.Image = New-FgLogoBitmap 48
$logo.Location = New-Object System.Drawing.Point(0, 2); $head.Controls.Add($logo)
$h1 = New-IanitorHeader -Text 'Footgun'; $h1.Location = New-Object System.Drawing.Point(58, 2); $head.Controls.Add($h1)
$h2 = New-IanitorLabel -Text 'Wipe a disk, so nothing on it can be read back.' -Dim; $h2.Location = New-Object System.Drawing.Point(60, 30); $head.Controls.Add($h2)
$script:FgHead = $head; $page.Root.Controls.Add($head)

$intro = New-IanitorLabel -Text 'Nothing is selected for you. Read every line on a disk''s card before you press its Wipe button: the model, the serial (also printed on the drive''s label), the size, the partitions and any Windows on it. The IanitorPE stick is never offered. You then type a code and get 10 seconds to change your mind.'
$script:FgIntro = $intro; $page.Root.Controls.Add($intro)

$top = New-FgButtonRow; $top.BackColor = $IanitorTheme.Slate
$rb = New-FgButton -Text 'Look for disks again' -Icon 'refresh'; $rb.Add_Click({ Update-FgDisks; Update-FgLayout; Set-FgStatus 'Disks read again.' })
$top.Controls.Add($rb)
$script:FgTopBtns = $top; $page.Root.Controls.Add($top)

$status = New-FgRow -Icon 'info' -Text '' -Width 600; $status.BackColor = $IanitorTheme.Slate; $status.Tag.BackColor = $IanitorTheme.Slate
$status.Visible = $false; $script:FgStatus = $status; $page.Root.Controls.Add($status)

$sec = New-FgRow -Icon 'disk' -Text 'Disks' -Bold -Width 300; $sec.BackColor = $IanitorTheme.Slate; $sec.Tag.BackColor = $IanitorTheme.Slate
$sec.Tag.ForeColor = $IanitorTheme.WhiteWarm
$script:FgSection = $sec; $page.Root.Controls.Add($sec)

$list = New-IanitorCardList -Y 200; $script:FgList = $list; $page.Root.Controls.Add($list)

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
            if (-not (Show-FgAsk -Title 'Wipes are running' -Lines @(([string]$run.Count + ' wipe(s) are still running.'), 'They carry on in the background and still write their certificates, but you will not see them finish. Do not switch the PC off.') -OkText 'Close anyway')) { $e.Cancel = $true }
        }
    }
    if (-not $e.Cancel) { $script:FgTimer.Stop() }
})
$page.Root.Add_Resize({ Update-FgLayout })

Update-FgDisks
Update-FgLayout
if (-not (Test-FgAdmin) -and -not $script:FgFake) { Set-FgStatus 'This session is not elevated: disks can be looked at, not wiped. In the PE Footgun always runs elevated.' -Bad }

# ---------------------------------------------------------------------------
# -RenderPng: put one card in a given state with made-up progress, draw, exit (tests only)
# ---------------------------------------------------------------------------

if ($RenderPng) {
    $form.ShowInTaskbar = $false
    $form.Add_Shown({
        $keys = @($script:FgCards.Keys | Where-Object { @($script:FgCards[$_].Disk.Refuse).Count -eq 0 } | Sort-Object { [int]$_ })
        $k = [string]$RenderDisk; if (-not $script:FgCards.ContainsKey($k) -and $keys.Count) { $k = $keys[0] }
        $st = $script:FgCards[$k]
        switch ($RenderState) {
            'confirm'   { $st.Mode = 'confirm'; Build-FgCard $st; $tb = $st.Card.Tag.Controls | Where-Object { $_ -is [System.Windows.Forms.TextBox] } | Select-Object -First 1; if ($tb) { $tb.Text = $st.Code.Substring(0, 4) } }
            'countdown' { $st.Mode = 'countdown'; Build-FgCard $st; $st.UiCount.Text = 'Wiping disk ' + $st.Disk.Number + ' in 7 seconds...' }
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
        foreach ($c in @($St.Card.Tag.Controls)) { if ($c -is [System.Windows.Forms.FlowLayoutPanel]) { foreach ($b in $c.Controls) { if ($b.Text -eq $Text) { return $b } } } }
        return $null
    }
    function Find-StBox($St) { return ($St.Card.Tag.Controls | Where-Object { $_ -is [System.Windows.Forms.TextBox] } | Select-Object -First 1) }
    function Get-StCard([int]$N) { return $script:FgCards[[string]$N] }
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
            switch ($script:StStep) {
                0 {
                    Write-St 'stick card has no Wipe button' ($null -eq (Find-StButton (Get-StCard 1) 'Wipe this disk...'))
                    Write-St 'nothing pre-selected (every usable card is idle)' (@($script:FgCards.Values | Where-Object { $_.Mode -ne 'idle' }).Count -eq 0)
                    Write-St 'USB SSD card offers Overwrite anyway, no Wipe' (($null -ne (Find-StButton (Get-StCard 4) 'Overwrite anyway')) -and ($null -eq (Find-StButton (Get-StCard 4) 'Wipe this disk...')))
                    Write-St 'frozen SSD card offers Check again' ($null -ne (Find-StButton (Get-StCard 3) 'Check again'))
                    Write-St 'HDD card offers Unhide it first' ($null -ne (Find-StButton (Get-StCard 2) 'Unhide it first'))
                    Invoke-StConfirm 2; Invoke-StConfirm 0; Invoke-StConfirm 5
                    $script:StWait = (Get-Date).AddSeconds(2); $script:StStep = 1
                }
                1 {
                    if ((Get-Date) -lt $script:StWait) { return }
                    $st0 = Get-StCard 0
                    (Find-StButton $st0 'STOP').PerformClick()
                    Write-St 'disk 0: STOP in the countdown returns to idle, no worker started' (($st0.Mode -eq 'idle') -and (-not $st0.StatusPath))
                    $script:StWait = (Get-Date).AddSeconds(90); $script:StStep = 2
                }
                2 {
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
                    $script:StWait = (Get-Date).AddSeconds(90); $script:StStep = 3
                }
                3 {
                    $b = Get-StCard 5
                    if ($b.Mode -ne 'finished' -and (Get-Date) -lt $script:StWait) { return }
                    Write-St 'disk 5: overwrite only finished' ($b.Status -and $b.Status.State -eq 'done') ([string]$b.Status.Message)
                    $ct = ''; if ($b.CertPath -and (Test-Path -LiteralPath $b.CertPath)) { $ct = [System.IO.File]::ReadAllText($b.CertPath) }
                    Write-St 'disk 5: certificate says spare cells NOT reached' ($ct -match 'Spare cells:\s+NOT reached')
                    Write-St 'disk 0: never touched (no old-data loss)' ([System.IO.File]::ReadAllText((Get-StCard 0).Disk.Path).Contains('OLD DATA - must be gone'))
                    $stTimer.Stop()
                    $fails = @($script:StOut | Where-Object { $_ -like 'FAIL*' }).Count
                    $script:StOut.Add($(if ($fails) { [string]$fails + ' FAILED' } else { 'ALL PASS' }))
                    [System.IO.File]::WriteAllLines($SelfTest, $script:StOut)
                    $form.Close()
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
