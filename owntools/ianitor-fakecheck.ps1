<#
  ianitor-fakecheck.ps1 - Litmus (fake drive check): is this USB stick or SD card really as big as it says, and how much of it
  is good? So a technician does not copy a rescue onto a "2 TB" stick that really holds 32 GB.
  Decisions 800A-807B (Erlend, 3 Dec 2026): quick probe first (seconds, keeps the files), then an optional fill test
  (hours: checks every free byte and measures the real speeds), a "Make it usable at the real size" button for a fake,
  USB and SD only, the report saved to the stick by itself.

  Window only; the work is in IanitorFakeCheck.ps1 (engine) and IanitorFakeCheckWorker.ps1 (one job, hidden process).
  Method after f3 (Fight Flash Fraud, Digirati, GPL-3); our own code (MIT).

  The drives are the disk suite's shared cards and list (IanitorDiskCard.ps1, 1421A): a card per drive that can be
  tested (click one to choose it), then one dim "Cannot be used:" list with one reason each. A drive another tool is
  using cannot be tested and says by what; the worker writes its own "in use" note while it works (1426A).

  Modes:
    ianitor-fakecheck.ps1                       the window, the first drive that can be tested chosen
    ianitor-fakecheck.ps1 -Disk N [-DiskKey K]  the window with disk N chosen and the others folded away behind "Change
                                                disk..." (Disk Generalmajor's "Fake drive check..." button, 1425A). A drive
                                                that cannot be tested (or is not the disk the sender meant any more,
                                                -DiskKey) is never chosen: the list stays folded on its greyed card with
                                                the reason (1500 1501)
    ianitor-fakecheck.ps1 -DryRun              the window; buttons that would write say what they would do instead
    ianitor-fakecheck.ps1 -FakeDrives <json>    test drives whose "disk" is a FILE in the temp folder (never a real drive)
    ianitor-fakecheck.ps1 -FakeDrives <json> -RenderPng <png> [-RenderState list|confirm|probing|fake|real|filling|
                          filldone|fixconfirm|refused] [-RenderDrive N] [-TestWidth W] [-TestHeight H]
                                                draw the window to a PNG and exit
    ianitor-fakecheck.ps1 -Probe                no window: the drives and why any is refused (read only)

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1, IanitorCommon.ps1, IanitorDiskShared.ps1,
  IanitorDiskCard.ps1, IanitorWipe.ps1 (Viper's disk list and refusals), IanitorFakeCheck.ps1 and
  IanitorFakeCheckWorker.ps1.
#>
[CmdletBinding()]
param(
    [switch]$Probe,
    [switch]$DryRun,
    [string]$FakeDrives,
    [string]$RenderPng,
    [ValidateSet('list', 'confirm', 'probing', 'fake', 'real', 'filling', 'filldone', 'fixconfirm', 'refused')]
    [string]$RenderState = 'list',
    [int]$RenderDrive = -1,
    # 1210A/1211A: Disk Generalmajor opens the check with this disk (its number) chosen; -1 = the first drive that can be tested
    [int]$Disk = -1,
    # 1501: the disk's key (Get-IanitorDiskKeyArg) as the sender saw it; a different drive under that number is refused
    [string]$DiskKey = '',
    # the tool that opened the check (Get-IanitorDiskToolArgs passes both); only named in the window's first line
    [string]$From = '',
    [int]$FromPid = 0,
    [int]$TestWidth = 0,
    [int]$TestHeight = 0,
    # test only, with -RenderPng: after drawing, write what the window shows (chosen drive, cards, the Cannot be used
    # list, the note) to this file, one "Name: value" line each
    [string]$DumpState = '',
    # test only, needs -FakeDrives and -RenderPng: runs this job through the real window (job file, worker, status
    # file), waits for it to finish and draws the result
    [ValidateSet('', 'probe', 'fill', 'fix')]
    [string]$AutoJob = ''
)
if ($AutoJob -and -not ($FakeDrives -and $RenderPng)) { throw '-AutoJob is for tests: it needs -FakeDrives and -RenderPng.' }

$ErrorActionPreference = 'Stop'
$script:FcShared = $PSScriptRoot
if (-not (Test-Path (Join-Path $script:FcShared 'IanitorTheme.ps1'))) { $script:FcShared = Join-Path (Split-Path -Parent $PSScriptRoot) 'owntools' }
. (Join-Path $script:FcShared 'IanitorTheme.ps1')
. (Join-Path $script:FcShared 'IanitorCommon.ps1')
. (Join-Path $PSScriptRoot 'IanitorFakeCheck.ps1')
$wipeLib = Join-Path $PSScriptRoot 'IanitorWipe.ps1'
if (-not (Test-Path -LiteralPath $wipeLib)) { $wipeLib = Join-Path (Split-Path -Parent $PSScriptRoot) 'footgun\IanitorWipe.ps1' }
. $wipeLib
# 1421A: the shared disk card and list (window parts; it loads IanitorDiskShared.ps1 when IanitorWipe did not)
if (-not $Probe) { . (Join-Path $script:FcShared 'IanitorDiskCard.ps1') }

$script:Fake = [bool]$FakeDrives
if ($FakeDrives) { $FakeDrives = (Resolve-Path -LiteralPath $FakeDrives).Path }
$script:IsPe = Test-FgIsPe
$script:Work = $(if ($script:IsPe) { Join-Path $env:SystemRoot 'Temp\ianitor-fakecheck' } else { Join-Path ([System.IO.Path]::GetTempPath()) 'ianitor-fakecheck' })
if (-not (Test-Path -LiteralPath $script:Work)) { [void](New-Item -ItemType Directory -Path $script:Work -Force) }

# ---------------------------------------------------------------------------
# Drives
# ---------------------------------------------------------------------------

function Get-FcStickRoot {
    $s = $null; try { $s = Find-IanitorStick -Fresh } catch { }
    return $s
}

function Get-FcReportDir {
    if ($script:Fake) { return (Join-Path $script:Work 'reports') }
    $s = Get-FcStickRoot
    if ($s) { return ($s + '\ianitorpe\reports') }
    return (Join-Path $script:Work 'reports')   # 2611A
}

function Get-FcJournalDir {
    if ($script:Fake) { return (Join-Path $script:Work 'journals') }
    $s = Get-FcStickRoot
    if ($s) { return ($s + '\ianitorpe\logs') }
    if ($script:JournalDir) { return $script:JournalDir }
    return $script:Work   # 2611A
}

# With no stick, a live system has only its own memory, which a power cut empties, and then the old data of the probed
# places is gone. The probe then keeps its journal on a drive the user picks, always in this folder of it, so that
# the tool finds it there again after a restart.
$script:JournalDir = ''
$script:JournalFolder = 'ianitor-litmus'

function Test-FcNeedsJournalDrive { return ($script:IsPe -and -not $script:Fake -and -not (Get-FcStickRoot)) }

function Get-FcOtherDrives($D) {
    # the roots of the drives that can keep the journal: not the drive under test, and not a live system's own (in memory)
    $not = @([string]$D.Letter) + @($D.Partitions | ForEach-Object { [string]$_.Letter }) + @('X')
    if ($script:IsPe) { $not += ([string]$env:SystemDrive).TrimEnd(':') }
    foreach ($v in [System.IO.DriveInfo]::GetDrives()) {
        if ('Fixed', 'Removable' -notcontains [string]$v.DriveType) { continue }
        if ($not -contains $v.Name.Substring(0, 1)) { continue }
        if ($v.IsReady) { $v.Name }
    }
}

function Select-FcJournalDir($D) {
    # asks for the drive and sets $script:JournalDir; returns why the probe cannot start, or ''
    $script:JournalDir = ''
    $roots = @(Get-FcOtherDrives $D)
    if (-not $roots.Count) { return 'The probe was not started: it needs another drive for a copy of the old data. Plug in the IanitorPE stick or another drive and try again.' }
    $p = [string](Select-IanitorFolder -Owner $form -Title 'Which drive keeps a copy of the old data?' -Note ('Choose any place on a drive that is not the one being tested. The copy goes to the folder ' + $script:JournalFolder + ' on that drive.') -NoX)
    if (-not $p) { return 'The probe was not started: no drive was chosen for the copy of the old data.' }
    $root = $roots | Where-Object { $p.StartsWith($_, [System.StringComparison]::OrdinalIgnoreCase) } | Select-Object -First 1
    if (-not $root) { return ('The probe was not started: the copy of the old data cannot be kept in ' + $p + '. Choose a disk or stick that is not the one being tested.') }
    $dir = Join-Path $root $script:JournalFolder
    try {
        [void][System.IO.Directory]::CreateDirectory($dir)
        $t = Join-Path $dir 'write-test.tmp'; [System.IO.File]::WriteAllText($t, 'test'); [System.IO.File]::Delete($t)
    } catch { return ('The probe was not started: nothing can be written to ' + $dir + '. ' + $_.Exception.Message) }
    $script:JournalDir = $dir
    return ''
}

function Get-FcJournalFile($D) {
    $id = ([string]$D.Serial -replace '[^A-Za-z0-9]', ''); if (-not $id) { $id = 'disk' + $D.Number }
    $name = 'fakecheck-journal-' + $id + '.bin'
    $file = Join-Path (Get-FcJournalDir) $name
    if ($script:Fake -or (Test-Path -LiteralPath $file)) { return $file }
    foreach ($r in @(Get-FcOtherDrives $D)) {
        $f = Join-Path (Join-Path $r $script:JournalFolder) $name
        if (Test-Path -LiteralPath $f) { return $f }   # an interrupted probe left it there
    }
    return $file
}

function Get-FcDriveList {
    $out = New-Object System.Collections.Generic.List[object]
    if ($script:Fake) {
        # PS 5.1: @(... | ConvertFrom-Json) keeps a JSON array as ONE item; a variable unrolls it
        $entries = Get-Content -LiteralPath $FakeDrives -Raw | ConvertFrom-Json
        foreach ($e in $entries) {
            if ($script:FcBuses -notcontains [string]$e.Bus) { continue }   # 803A, as for real drives
            $file = ''
            # RenderOnly: a drive for pictures (a real-looking size); no test file is made, and no job can start on it
            if ($e.Fake -and -not $e.Fake.RenderOnly) {
                $file = Join-Path $script:Work ('fake-disk' + $e.Number + '.bin')
                if (-not (Test-Path -LiteralPath $file) -or (Get-Item -LiteralPath $file).Length -ne [int64]$e.Fake.Real) {
                    $fs = [System.IO.File]::Open($file, 'Create'); $fs.SetLength([int64]$e.Fake.Real); $fs.Dispose()
                }
            }
            $d = [pscustomobject]@{ Number = [int]$e.Number; Model = [string]$e.Model; Serial = [string]$e.Serial; Size = [int64]$e.Size
                Bus = [string]$e.Bus; UniqueId = ''; IsReadOnly = [bool]$e.ReadOnly; Refuse = @($e.Refuse | Where-Object { $_ })
                Partitions = @(@{ Letter = [string]$e.Letter; Size = [int64]$e.Size }); Letter = [string]$e.Letter
                Free = [int64]$e.Free; Used = [int64]$e.Used
                Fake = $(if ($e.Fake) { @{ File = $file; Real = [int64]$e.Fake.Real; Module = [int64]$e.Fake.Module; Cache = [int]$e.Fake.Cache } } else { $null }) }
            $out.Add((Add-FcRefusals $d))
        }
        return $out.ToArray()
    }
    foreach ($d in @(Get-FgDisks -NoProbe -NoHive)) {
        if ($script:FcBuses -notcontains [string]$d.Bus) { continue }   # 803A: internal disks are not in the list
        $d = Add-FcRefusals $d
        $l = Get-FcVolumeLetter $d
        $free = [int64]-1; $used = [int64]-1
        if ($l) { try { $di = New-Object System.IO.DriveInfo($l); if ($di.IsReady) { $free = $di.AvailableFreeSpace; $used = $di.TotalSize - $di.TotalFreeSpace } } catch { } }
        $d | Add-Member -NotePropertyName Letter -NotePropertyValue $l -Force
        $d | Add-Member -NotePropertyName Free -NotePropertyValue $free -Force
        $d | Add-Member -NotePropertyName Used -NotePropertyValue $used -Force
        $d | Add-Member -NotePropertyName Fake -NotePropertyValue $null -Force
        $out.Add($d)
    }
    return $out.ToArray()
}

if ($Probe) {
    foreach ($d in @(Get-FcDriveList)) {
        $t = ('disk ' + $d.Number + '  ' + $d.Model + '  ' + $d.Bus + '  says ' + (Format-FcSize $d.Size))
        if ($d.Letter) { $t += ('  ' + $d.Letter + ':') }
        $t
        foreach ($r in @($d.Refuse)) { '    refused: ' + $r }
    }
    return
}

# ---------------------------------------------------------------------------
# Icons (a 16-unit grid; an icon beside every section, for technicians with little English)
# ---------------------------------------------------------------------------

$script:FcIcons = @{}
function New-FcIcon {
    param([string]$Kind, [int]$Size = 16, $Color = $null)
    if ($null -eq $Color) { $Color = $IanitorTheme.Amber }
    $key = $Kind + ':' + $Size + ':' + $Color.ToArgb()
    if ($script:FcIcons.ContainsKey($key)) { return $script:FcIcons[$key] }
    $bmp = New-Object System.Drawing.Bitmap($Size, $Size); $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $k = $Size / 16.0
    $pen = New-Object System.Drawing.Pen($Color, [float][Math]::Max(1.2, 1.4 * $k)); $pen.LineJoin = 'Round'
    $br = New-Object System.Drawing.SolidBrush($Color)
    function P([double]$v) { return [float]($v * $k) }
    function Poly([double[]]$xy) { $pts = for ($i = 0; $i -lt $xy.Length; $i += 2) { New-Object System.Drawing.PointF((P $xy[$i]), (P $xy[$i + 1])) }; return ,([System.Drawing.PointF[]]$pts) }
    switch ($Kind) {
        'stick' {   # a USB stick: body and plug
            $g.DrawRectangle($pen, (P 2), (P 5), (P 9), (P 6)); $g.DrawRectangle($pen, (P 11), (P 6.5), (P 3.5), (P 3))
        }
        'size' {    # a ruler
            $g.DrawRectangle($pen, (P 1), (P 5), (P 14), (P 6))
            foreach ($x in 4, 7, 10, 13) { $g.DrawLine($pen, (P $x), (P 5), (P $x), (P 8)) }
        }
        'probe' { $g.FillPolygon($br, (Poly @(9, 1, 3, 9, 7.5, 9, 6, 15, 13, 6.5, 8.5, 6.5, 10, 1))) }   # a bolt: seconds
        'fill' { foreach ($y in 2, 6.5, 11) { $g.DrawRectangle($pen, (P 2), (P $y), (P 12), (P 3)) }; $g.FillRectangle($br, (P 2), (P 11), (P 12), (P 3)) }
        'serial' { foreach ($x in 2, 4, 5.5, 8, 9.5, 12, 14) { $g.DrawLine($pen, (P $x), (P 3), (P $x), (P 13)) } }
        'volume' { $g.DrawEllipse($pen, (P 2), (P 1.5), (P 12), (P 4)); $g.DrawLine($pen, (P 2), (P 3.5), (P 2), (P 12.5)); $g.DrawLine($pen, (P 14), (P 3.5), (P 14), (P 12.5)); $g.DrawArc($pen, (P 2), (P 10.5), (P 12), (P 4), 0, 180) }
        'ok' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 4.5), (P 8.5), (P 7), (P 11)); $g.DrawLine($pen, (P 7), (P 11), (P 11.5), (P 5)) }
        'bad' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 5), (P 5), (P 11), (P 11)); $g.DrawLine($pen, (P 11), (P 5), (P 5), (P 11)) }
        'warn' { $g.DrawPolygon($pen, (Poly @(8, 1.5, 15, 14.5, 1, 14.5))); $g.DrawLine($pen, (P 8), (P 6), (P 8), (P 10)); $g.FillEllipse($br, (P 7.2), (P 11.4), (P 1.6), (P 1.6)) }
        'info' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 8), (P 7), (P 8), (P 12)); $g.FillEllipse($br, (P 7.2), (P 3.8), (P 1.6), (P 1.6)) }
        'clock' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 8), (P 4), (P 8), (P 8)); $g.DrawLine($pen, (P 8), (P 8), (P 11), (P 10)) }
        'speed' { $g.DrawArc($pen, (P 1.5), (P 3), (P 13), (P 13), 180, 180); $g.DrawLine($pen, (P 8), (P 9.5), (P 12), (P 5)); $g.FillEllipse($br, (P 6.8), (P 8.3), (P 2.4), (P 2.4)) }
        'save' { $g.DrawRectangle($pen, (P 2), (P 2), (P 12), (P 12)); $g.DrawRectangle($pen, (P 5), (P 2), (P 6), (P 4)); $g.DrawRectangle($pen, (P 4.5), (P 9), (P 7), (P 5)) }
        'refresh' { $g.DrawArc($pen, (P 2.5), (P 2.5), (P 11), (P 11), 30, 290); $g.DrawLine($pen, (P 13.5), (P 2.5), (P 13.5), (P 6.5)); $g.DrawLine($pen, (P 13.5), (P 6.5), (P 9.5), (P 6.5)) }
        'stop' { $g.FillRectangle($br, (P 3), (P 3), (P 10), (P 10)) }
        'fix' { $g.DrawRectangle($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 8), (P 4.5), (P 8), (P 11.5)); $g.DrawLine($pen, (P 4.5), (P 8), (P 11.5), (P 8)) }
        'undo' { $g.DrawArc($pen, (P 3), (P 4), (P 10), (P 9), 270, 220); $g.DrawLine($pen, (P 8), (P 4), (P 3.5), (P 4)); $g.DrawLine($pen, (P 3.5), (P 4), (P 5.5), (P 1.5)); $g.DrawLine($pen, (P 3.5), (P 4), (P 5.5), (P 6.5)) }
        'close' { $g.DrawLine($pen, (P 3), (P 3), (P 13), (P 13)); $g.DrawLine($pen, (P 13), (P 3), (P 3), (P 13)) }
    }
    $pen.Dispose(); $br.Dispose(); $g.Dispose()
    $script:FcIcons[$key] = $bmp
    return $bmp
}

# ---------------------------------------------------------------------------
# Building blocks
# ---------------------------------------------------------------------------

function Get-FcCardWidth { return [Math]::Max(380, $script:Page.Root.ClientSize.Width - 40) }

function New-FcRow {
    param([string]$Icon, [string]$Text, $Color = $null, $IconColor = $null, [switch]$Bold, [int]$Width = 0)
    if ($Width -le 0) { $Width = (Get-FcCardWidth) - 28 }
    $row = New-Object System.Windows.Forms.Panel; $row.BackColor = $IanitorTheme.SlateRise
    $row.Margin = New-Object System.Windows.Forms.Padding(0, 2, 0, 2)
    $pic = New-Object System.Windows.Forms.PictureBox; $pic.Size = New-Object System.Drawing.Size(18, 18); $pic.Location = New-Object System.Drawing.Point(0, 1)
    if ($Icon) { if ($null -eq $IconColor) { $IconColor = $Color }; $pic.Image = New-FcIcon $Icon 16 $IconColor }
    $lab = New-IanitorLabel -Text $Text
    if ($Bold) { $lab.Font = $IanitorTheme.UiFontBold }
    if ($Color) { $lab.ForeColor = $Color }
    $lab.MaximumSize = New-Object System.Drawing.Size(($Width - 26), 0); $lab.Location = New-Object System.Drawing.Point(26, 0)
    $h = $lab.GetPreferredSize((New-Object System.Drawing.Size(($Width - 26), 0))).Height
    $row.Size = New-Object System.Drawing.Size($Width, [Math]::Max(20, $h + 2))
    $row.Controls.Add($pic); $row.Controls.Add($lab)
    return $row
}

function New-FcButton {
    param([string]$Text, [string]$Icon, $IconColor = $null, [int]$Height = 32)
    $w = [System.Windows.Forms.TextRenderer]::MeasureText($Text, $IanitorTheme.UiFont).Width + 52
    $b = New-IanitorButton -Text $Text -Width $w -Height $Height
    if ($Icon) { $b.Image = New-FcIcon $Icon 16 $IconColor; $b.ImageAlign = 'MiddleLeft'; $b.TextImageRelation = 'ImageBeforeText' }
    $b.Padding = New-Object System.Windows.Forms.Padding(6, 0, 6, 0)
    $b.Margin = New-Object System.Windows.Forms.Padding(0, 4, 8, 4)
    return $b
}

function New-FcButtonRow {
    $f = New-Object System.Windows.Forms.FlowLayoutPanel
    $f.FlowDirection = 'LeftToRight'; $f.WrapContents = $true; $f.AutoSize = $true; $f.AutoSizeMode = 'GrowAndShrink'
    $f.BackColor = $IanitorTheme.SlateRise; $f.Margin = New-Object System.Windows.Forms.Padding(0, 2, 0, 2)
    $f.MaximumSize = New-Object System.Drawing.Size(((Get-FcCardWidth) - 28), 0)
    return $f
}

function Set-FcRowText($Row, [string]$Text) {
    # changes a New-FcRow's text in place (and its height, when the text wraps to more or fewer lines)
    $lab = $Row.Controls[1]
    if ($lab.Text -eq $Text) { return }
    $lab.Text = $Text
    $h = $lab.GetPreferredSize((New-Object System.Drawing.Size(($Row.Width - 26), 0))).Height
    $nh = [Math]::Max(20, $h + 2); if ($Row.Height -ne $nh) { $Row.Height = $nh }
}

# ---------------------------------------------------------------------------
# The live block while a job runs (findings 1-2, 3 Dec round): built once by Show-FcView, then only its text and its
# bar change, twice a second. The bar is our own (the system ProgressBar is white and green); with nothing counted
# yet it runs as a moving block, so the window always shows that something happens.
# ---------------------------------------------------------------------------

$script:Live = $null
$script:LiveTick = 0

function Add-FcLiveRows($Card, [int]$W, [bool]$Fill) {
    $bw = [Math]::Min(520, $W - 26)
    $pb = New-Object System.Windows.Forms.Panel; $pb.Size = New-Object System.Drawing.Size($bw, 12); $pb.BackColor = $IanitorTheme.SlateDark
    $pb.Margin = New-Object System.Windows.Forms.Padding(26, 6, 0, 4)
    # double buffered, so the moving block does not flicker (DoubleBuffered is protected: set it by reflection)
    try { [System.Windows.Forms.Control].GetProperty('DoubleBuffered', [System.Reflection.BindingFlags]'Instance, NonPublic').SetValue($pb, $true, $null) } catch { }
    $pb.Add_Paint({
        param($s, $e)
        $lv = $script:Live; if (-not $lv) { return }
        $br = New-Object System.Drawing.SolidBrush($IanitorTheme.Amber)
        if ($lv.Frac -lt 0) {
            $bl = [int]($s.Width / 5); $x = (($script:LiveTick * [int]($s.Width / 12)) % ($s.Width + $bl)) - $bl
            $e.Graphics.FillRectangle($br, $x, 0, $bl, $s.Height)
        } else { $e.Graphics.FillRectangle($br, 0, 0, [int]($s.Width * [Math]::Min(1.0, $lv.Frac)), $s.Height) }
        $br.Dispose()
    })
    $Card.Controls.Add($pb)
    $main = New-FcRow -Icon 'clock' -Text ' ' -Width $W; $Card.Controls.Add($main)
    $speed = $null
    if ($Fill) { $speed = New-FcRow -Icon 'speed' -Text ' ' -Width $W; $Card.Controls.Add($speed) }
    $time = New-FcRow -Icon 'info' -Text ' ' -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W; $Card.Controls.Add($time)
    $script:Live = @{ Bar = $pb; Main = $main; Speed = $speed; Time = $time; Fill = $Fill; Frac = -1.0 }
    Update-FcLive
}

function Update-FcLive {
    $lv = $script:Live; if (-not $lv) { return }
    $s = $script:Fc.Status
    $ph = $(if ($lv.Fill) { 'Starting the fill test' } else { 'Starting the probe' }); $msg = ''
    if ($s) { if ($s.Phase) { $ph = [string]$s.Phase }; $msg = [string]$s.Message }
    if ($lv.Fill) {
        $pct = 0; if ($s) { $pct = [Math]::Max(0, [Math]::Min(100, [int]$s.Pct)) }
        $lv.Frac = $(if ($s -and [string]$s.Phase -match 'Writing|Reading') { $pct / 100.0 } else { -1.0 })
        $t = $ph; if ($msg) { $t += (': ' + $msg) }; if ($lv.Frac -ge 0) { $t += ('  (' + $pct + ' %)') }
        Set-FcRowText $lv.Main $t
        $wm = 0; $rm = 0; if ($s) { $wm = $s.WriteMBs; $rm = $s.ReadMBs }
        Set-FcRowText $lv.Speed ('Writes at ' + $wm + ' MB/s, reads at ' + $rm + ' MB/s')
    } else {
        $done = 0; $of = 0; if ($s) { $done = [int]$s.Done; $of = [int]$s.Of }
        $lv.Frac = $(if ($of -gt 0) { [Math]::Min(0.97, $done / [double]$of) } else { -1.0 })
        $t = $ph; if ($of -gt 0) { $t += (': place ' + $done + ' of about ' + $of) }
        if ($msg) { $t += ('. ' + $msg) }
        Set-FcRowText $lv.Main $t
    }
    $tt = 'Running'
    if ($script:Fc.JobStart) { $tt = ('Running for ' + (Format-FcDuration ((Get-Date) - $script:Fc.JobStart).TotalSeconds)) }
    # a worker that has not written for a while: say so (finding 3), and Close lets go after a warning (finding 4)
    if ($s -and $s.Updated) {
        $quiet = 0; try { $quiet = ((Get-Date) - [DateTime]::Parse([string]$s.Updated, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime()).TotalSeconds } catch { }
        if ($quiet -gt 60) { $tt += ('. No word from the check for ' + (Format-FcDuration $quiet) + '; if it stays like this, press Close twice to stop it.') }
    }
    Set-FcRowText $lv.Time $tt
    $lv.Bar.Invalidate()
}

function New-FcCard {
    param([string]$Title, [string]$Icon)
    $c = New-Object System.Windows.Forms.FlowLayoutPanel
    $c.FlowDirection = 'TopDown'; $c.WrapContents = $false; $c.AutoSize = $true; $c.AutoSizeMode = 'GrowAndShrink'
    $c.BackColor = $IanitorTheme.SlateRise; $c.Padding = New-Object System.Windows.Forms.Padding(14, 8, 12, 10)
    $c.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 10)
    $c.MinimumSize = New-Object System.Drawing.Size((Get-FcCardWidth), 0)
    $c.Add_Paint({ param($s, $e) $b = New-Object System.Drawing.SolidBrush($IanitorTheme.Amber); $e.Graphics.FillRectangle($b, 0, 0, 3, $s.Height); $b.Dispose() })
    $c.Controls.Add((New-FcRow -Icon $Icon -Text $Title -Bold -Color $IanitorTheme.WhiteWarm -IconColor $IanitorTheme.Amber))
    return $c
}

# ---------------------------------------------------------------------------
# State
# ---------------------------------------------------------------------------

$script:Fc = @{ Drives = @(); Cur = $null; Probe = $null; Fill = $null; FixText = ''; Step = 'idle'; Job = $null; Status = $null
                Report = ''; Note = ''; NoteBad = $false; FixCode = ''; FixTyped = ''; Journal = ''; PutBackFailed = $false
                Proc = $null; JobStart = $null; CloseAsked = $false; RunOn = $null
                # 1425A: opened with -Disk N, only that drive's card shows until "Change disk..."; DiskDone = -Disk handled
                Folded = $false; DiskDone = $false
                # 1500 1501: the drive the list is folded on (chosen, or refused / changed and then greyed, never chosen),
                # its key, and Resolve-IanitorHandOff's answer of the first read
                FoldNumber = -1; FoldKey = ''; Hand = $null }

function Test-FcBusy { return ($script:Fc.Step -in @('probing', 'filling', 'fixing', 'restoring')) }

function Get-FcInUseText($D) {
    # 1426A: '' = no other tool is using the drive. Every job here writes (the probe writes test blocks and puts them
    # back, the fill test fills it, the fix erases it), so a drive in use is refused, reading or writing. The worker of
    # this window's own job is not "another tool".
    if (-not $D -or -not (Get-Command Get-IanitorInUseText -ErrorAction SilentlyContinue)) { return '' }
    $except = $PID; if ($script:Fc.Proc) { try { $except = [int]$script:Fc.Proc.Id } catch { } }
    try { return [string](Get-IanitorInUseText -Disk $D -ForWriting $true -ExceptProcessId $except) } catch { return '' }
}

function Get-FcWhy($D) {
    # why this drive cannot be tested, '' = it can: Viper's and this tool's refusals (the first, strongest one; -Probe
    # lists them all), then a drive another tool is using. The drive of a running job keeps its card.
    if (@($D.Refuse).Count) { return [string]@($D.Refuse)[0] }
    if ((Test-FcBusy) -and $script:Fc.Cur -and $script:Fc.Cur.Number -eq $D.Number) { return '' }
    return (Get-FcInUseText $D)
}

function Select-FcDrive([int]$Number) {
    # a click on a drive's card: that drive is the one tested (never while a job runs)
    if (Test-FcBusy) { return }
    $d = $script:Fc.Drives | Where-Object { $_.Number -eq $Number } | Select-Object -First 1
    if (-not $d -or (Get-FcWhy $d)) { return }
    if ($script:Fc.Cur -and $script:Fc.Cur.Number -eq $Number) { return }
    $script:Fc.Cur = $d; Reset-FcResults; Show-FcView
}

function Reset-FcResults {
    $script:Fc.Probe = $null; $script:Fc.Fill = $null; $script:Fc.FixText = ''; $script:Fc.Step = 'idle'; $script:Fc.Status = $null
    $script:Fc.Report = ''; $script:Fc.Note = ''; $script:Fc.NoteBad = $false; $script:Fc.FixTyped = ''
    $d = $script:Fc.Cur
    $script:Fc.FixCode = ''; if ($d) { $script:Fc.FixCode = (Get-FgConfirmCode ([string]$d.Serial)).Code }
    $script:Fc.Journal = ''; $script:Fc.PutBackFailed = $false
    if ($d) { $jp = Get-FcJournalFile $d; if (Test-Path -LiteralPath $jp) { $script:Fc.Journal = $jp } }
}

function Skip-FcJournal {
    # the user goes on although some saved blocks did not go back: their copy stays, under a name no probe writes to
    $to = $script:Fc.Journal + '.kept-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
    try {
        Move-Item -LiteralPath $script:Fc.Journal -Destination $to -ErrorAction Stop
        $script:Fc.Journal = ''; $script:Fc.PutBackFailed = $false
        $script:Fc.Note = ('The saved blocks stay in ' + $to + '. Files on this drive can be damaged.'); $script:Fc.NoteBad = $true
    } catch { $script:Fc.Note = ('The saved blocks could not be set aside: ' + $_.Exception.Message); $script:Fc.NoteBad = $true }
    Show-FcView
}

function Update-FcDrives {
    # reads the drives again; the chosen one stays chosen when it is still there and can still be tested. The FIRST time,
    # -Disk N (-DiskKey K) is decided by Resolve-IanitorHandOff (1500 1501): chosen = chosen and folded (1425A); refused or
    # changed = NEVER chosen, the list stays folded on its greyed card with the reason; missing = every drive shows, a red
    # line. Without -Disk the first drive that can be tested is chosen (1210A/1211A; review card 1524 leaves this as it is).
    $first = -not $script:Fc.DiskDone; $script:Fc.DiskDone = $true
    $cur = $null; $curKey = ''
    if ($script:Fc.Cur) { $cur = $script:Fc.Cur.Number; $curKey = Get-IanitorDiskKey $script:Fc.Cur }
    $old = [System.Windows.Forms.Cursor]::Current; [System.Windows.Forms.Cursor]::Current = [System.Windows.Forms.Cursors]::WaitCursor
    $err = ''
    try { $script:Fc.Drives = @(Get-FcDriveList) } catch { $script:Fc.Drives = @(); $err = ('Could not list the drives: ' + $_.Exception.Message) }
    finally { [System.Windows.Forms.Cursor]::Current = $old }
    $pick = $null; $why = ''; $line = ''; $lineBad = $true; $stay = $false
    if ($first -and $Disk -ge 0) {
        $h = Resolve-IanitorHandOff -Disks $script:Fc.Drives -Number $Disk -DiskKey $DiskKey -From $From -Doing test -Why { param($d) Get-FcWhy $d }
        $line = [string]$h.Line; $lineBad = [bool]$h.Bad
        if ($h.State -eq 'chosen') { $pick = $h.Chosen; $script:Fc.Folded = $true; $script:Fc.FoldNumber = [int]$h.Asked; $script:Fc.FoldKey = [string]$h.Key; $script:Fc.Hand = $h }
        elseif ($h.State -in @('refused', 'changed')) { $stay = $true; $script:Fc.Folded = $true; $script:Fc.FoldNumber = [int]$h.Asked; $script:Fc.FoldKey = [string]$h.Key; $script:Fc.Hand = $h }
        else { $stay = $true }   # missing: every drive shows, nothing chosen, no automatic pick
    } elseif ($null -ne $cur) {
        # a later read: the chosen drive must still be there, still the same drive and still allowed
        $d = $script:Fc.Drives | Where-Object { $_.Number -eq $cur } | Select-Object -First 1
        if (-not $d) { $why = ('Disk ' + $cur + ' is no longer there. Choose the drive yourself.') }
        elseif ($curKey -and (Get-IanitorDiskKey $d) -ne $curKey) { $why = 'Disk ' + $cur + ' is another drive now (a drive was plugged in or out). Choose the drive yourself.' }
        else {
            $r = Get-FcWhy $d
            if ($r) { $why = (Get-IanitorRefusalLine -Number $cur -Doing test -Why $r) + ' Choose the drive yourself.' } else { $pick = $d }
        }
        if (-not $pick) { $script:Fc.Folded = $false; $script:Fc.FoldNumber = -1; $script:Fc.Hand = $null }
    } elseif ($script:Fc.Folded -and $script:Fc.FoldNumber -ge 0) {
        # folded on a refused (or changed) drive: it stays so while it is still that drive and still refused; it is never chosen for you
        $n = $script:Fc.FoldNumber
        $d = $script:Fc.Drives | Where-Object { $_.Number -eq $n } | Select-Object -First 1
        if (-not $d) { $why = ('Disk ' + $n + ' is no longer there. Choose the drive yourself.') }
        elseif ($script:Fc.FoldKey -and (Get-IanitorDiskKey $d) -ne $script:Fc.FoldKey) { $why = 'Disk ' + $n + ' is another drive now (a drive was plugged in or out). Choose the drive yourself.' }
        elseif ($script:Fc.Hand -and $script:Fc.Hand.State -eq 'changed') { $stay = $true }
        elseif (-not (Get-FcWhy $d)) { $why = 'Disk ' + $n + ' can be tested now. Choose the drive yourself.' }
        else { $stay = $true }
        if (-not $stay) { $script:Fc.Folded = $false; $script:Fc.FoldNumber = -1; $script:Fc.Hand = $null }
    }
    if (-not $pick -and -not $why -and -not $stay) {
        foreach ($d in $script:Fc.Drives) { if (-not (Get-FcWhy $d)) { $pick = $d; break } }
    }
    $script:Fc.Cur = $pick
    Reset-FcResults
    if ($why) { $script:Fc.Note = $why; $script:Fc.NoteBad = $true }
    elseif ($line) { $script:Fc.Note = $line; $script:Fc.NoteBad = $lineBad }
    if ($err) { $script:Fc.Note = $err; $script:Fc.NoteBad = $true }
}

function Get-FcFillGate {
    # '' when the fill test may start, else why not (802: greyed on a fake)
    $d = $script:Fc.Cur
    if (-not $d -or @($d.Refuse).Count) { return 'This drive cannot be tested.' }
    if (-not $d.Letter) { return 'This drive has no volume with a letter, so there is no free space to fill. The quick probe works on it.' }
    $p = $script:Fc.Probe
    if (-not $p) { return 'Run the quick probe first: on a fake drive the fill test would overwrite the files on it.' }
    if ($p.Verdict -ne 'real') { return 'Not on this drive: the probe found it is not what it says, and the fill test would only overwrite its files.' }
    return ''
}

# ---------------------------------------------------------------------------
# The page
# ---------------------------------------------------------------------------

function Get-FcPartText($P) {
    # 1523: the bar's words in the drive's own units (what is printed on it): 'F:  2.0 TB'
    $l = [string](Get-IanitorDiskProp $P 'Letter'); $fs = [string](Get-IanitorDiskProp $P 'FileSystem')
    $t = @(); if ($l) { $t += ($l + ':') }; if ($fs) { $t += $fs }
    if (-not $t.Count) { $t += 'Drive' }
    return (($t -join ' ') + '  ' + (Format-FcSize ([double](Get-IanitorDiskProp $P 'Size'))))
}

function New-FcDriveCard($D, [string]$Why = '') {
    # one drive that can be tested: the shared card (badge, model, size, the bar) with this tool's lines. Not chosen and
    # no job running: a click chooses it. The chosen one carries the interrupted-probe warning and its button. With -Why
    # it is the greyed card of a drive that cannot be tested (the folded one the sender asked for, 1500): no click, no buttons.
    # 1523: the title, the bar and the lines all use the drive's own units (decimal, as printed on it), and the card says once
    # what Windows shows instead ("Windows shows this as 1.8 TB (it counts 1 TB as 1024 GB).").
    $chosen = [bool]($script:Fc.Cur -and $script:Fc.Cur.Number -eq $D.Number -and -not $Why)
    $busy = Test-FcBusy
    $lines = @(('Says it holds ' + (Format-FcSize $D.Size) + '  (' + ([int64]$D.Size).ToString('N0', [System.Globalization.CultureInfo]::InvariantCulture) + ' bytes), connected by ' + $D.Bus + '.'))
    if ([double]$D.Size -ge 1e6) { $lines += (Get-IanitorSizeUnitsNote ([double]$D.Size)) }
    $title = 'Disk ' + $D.Number + '   ' + ([string]$D.Model).Trim() + '   ' + (Format-FcSize $D.Size)
    if ($D.Serial) { $lines += ('Serial ' + $D.Serial) }
    if ($D.Letter) {
        $t = ('Volume ' + $D.Letter + ':'); if ($D.Free -ge 0) { $t += ('  ' + (Format-FcSize $D.Free) + ' free') }; if ($D.Used -ge 0) { $t += (', ' + (Format-FcSize $D.Used) + ' in use') }
        $lines += $t
    } else { $lines += 'No volume with a letter on it.' }
    $warn = @(); $buttons = @()
    if ($chosen -and $script:Fc.Journal) {
        $warn += ('A quick probe on this drive was interrupted. The blocks it had saved are in ' + $script:Fc.Journal + '. Put them back before anything else.')
        $b = New-FcButton 'Put the saved blocks back' 'undo'; $b.Enabled = (-not $busy)
        $b.Add_Click({ Start-FcJob 'restore' }); $buttons += $b
        if ($script:Fc.PutBackFailed) {
            # a fake drive can have places that never keep anything: without this the probe would stay closed for ever
            $b = New-FcButton 'Go on without them' 'close'; $b.Enabled = (-not $busy)
            $b.Add_Click({ Skip-FcJournal }); $buttons += $b
        }
    }
    return (New-IanitorDiskCard -Disk $D -Width (Get-FcCardWidth) -Title $title -NoIdLine -Lines $lines -Warn $warn -Buttons $buttons -Chosen:$chosen -Why $Why `
        -Live:(-not $busy -and -not $chosen -and -not $Why) -OnClick { param($tag) Select-FcDrive ([int]$tag.Disk.Number) } -PartText { param($p) Get-FcPartText $p } -Data @{ FcNumber = [int]$D.Number })
}

function Show-FcView {
    $list = $script:List
    $list.SuspendLayout()
    $list.Controls.Clear()
    $script:Live = $null
    $w = (Get-FcCardWidth) - 28
    $d = $script:Fc.Cur
    $busy = Test-FcBusy
    if ($script:Fc.Note) {
        $n = New-FcRow -Icon $(if ($script:Fc.NoteBad) { 'warn' } else { 'info' }) -Text $script:Fc.Note -Color $(if ($script:Fc.NoteBad) { $IanitorTheme.Bad } else { $IanitorTheme.Text }) -Width ((Get-FcCardWidth))
        $n.BackColor = $IanitorTheme.Slate; $n.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 8); $list.Controls.Add($n)
    }

    # --- the drives (1421A): a card per drive that can be tested, the chosen one marked; the others in one dim list ---
    $curWhy = ''; if ($d) { $curWhy = Get-FcWhy $d }
    $items = @(foreach ($x in $script:Fc.Drives) {
        $xw = Get-FcWhy $x
        # 1501: the drive under the asked-for number is not the one the sender meant: greyed, with that reason
        if (-not $xw -and $script:Fc.Hand -and $script:Fc.Hand.State -eq 'changed' -and [int]$x.Number -eq $script:Fc.FoldNumber) { $xw = [string]$script:Fc.Hand.Why }
        @{ Disk = $x; Why = $xw }
    })
    $dl = New-Object System.Windows.Forms.Panel; $dl.BackColor = $IanitorTheme.Slate; $dl.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 6)
    $script:FcDriveList = $dl
    $empty = $(if ($script:Fc.Drives.Count) { 'No drive here can be tested (see why below). Plug in another USB stick or SD card, wait a few seconds, then press "Look again".' }
               else { 'No USB stick or SD card found. Plug in the one to check, wait a few seconds, then press "Look again". Internal disks are not tested (USB and SD only).' })
    $y = Add-IanitorDiskList -List $dl -Width (Get-FcCardWidth) -Items $items -Empty $empty -Folded:($script:Fc.Folded -and $script:Fc.FoldNumber -ge 0) -ChosenNumber $script:Fc.FoldNumber `
        -OnUnfold { $script:Fc.Folded = $false; $script:Fc.FoldNumber = -1; $script:Fc.Hand = $null; Show-FcView } `
        -NewCard { param($it) New-FcDriveCard $it.Disk ([string]$it.Why) }
    $dl.Size = New-Object System.Drawing.Size((Get-FcCardWidth), [Math]::Max(1, $y))
    $list.Controls.Add($dl)
    if (-not $d) { $list.ResumeLayout(); return }
    if ($curWhy) {
        # another tool started on the chosen drive since it was chosen: nothing can run on it now (1426A)
        $list.Controls.Add((New-FcRow -Icon 'bad' -Text (Get-IanitorRefusalLine -Number ([int]$d.Number) -Doing test -Why $curWhy) -Color $IanitorTheme.Bad -Width (Get-FcCardWidth)))
        $list.ResumeLayout(); return
    }

    # --- quick probe ---
    $c = New-FcCard -Title 'Quick probe: the real size (seconds)' -Icon 'probe'
    $p = $script:Fc.Probe
    if ($script:Fc.Step -eq 'confirm') {
        $c.Controls.Add((New-FcRow -Icon 'warn' -Text 'Keep the drive plugged in. The probe overwrites about 50 small areas of it for a short time, then puts the old data back. If the probe is interrupted, open this tool again and let it put the data back. Do not use the drive or restart the PC before that.' -Color $IanitorTheme.Warn -Width $w))
        if (Test-FcNeedsJournalDrive) { $c.Controls.Add((New-FcRow -Icon 'warn' -Text 'No IanitorPE stick found. The tool first asks you for another drive, and keeps a copy of the old data there until the probe ends. After an interrupted probe, plug in that drive too.' -Color $IanitorTheme.Warn -Width $w)) }
        $br = New-FcButtonRow
        $b = New-FcButton 'Start the probe' 'probe'; $b.Add_Click({ Start-FcJob 'probe' }); $br.Controls.Add($b)
        $b = New-FcButton 'Cancel' 'close'; $b.Add_Click({ $script:Fc.Step = 'idle'; Show-FcView }); $br.Controls.Add($b)
        $c.Controls.Add($br)
    } elseif ($script:Fc.Step -eq 'probing') {
        # findings 1-2: a bar and live rows, changed in place by Update-FcLive (no rebuild per tick, so no flashing)
        Add-FcLiveRows $c $w $false
    } else {
        if (-not $p) { $c.Controls.Add((New-FcRow -Icon 'info' -Text 'Writes test blocks at chosen places and reads them back, to find how much the drive really holds. The files on it stay.' -Width $w)) }
        else {
            $good = ($p.Verdict -eq 'real')
            $c.Controls.Add((New-FcRow -Icon $(if ($good) { 'ok' } else { 'bad' }) -Text (Get-FcVerdictText $p $null) -Bold -Color $(if ($good) { $IanitorTheme.Good } else { $IanitorTheme.Bad }) -Width $w))
            if ($p.Verdict -in @('fake', 'damaged', 'real')) { $c.Controls.Add((New-FcRow -Icon 'size' -Text ('Real size: about ' + (Format-FcSize $p.Real) + ' of the ' + (Format-FcSize $p.Claimed) + ' it says.') -Width $w)) }
            if ($p.Kind -eq 'wrap') { $c.Controls.Add((New-FcRow -Icon 'warn' -Text ('It wraps round at ' + (Format-FcSize $p.Module) + ': what is written past that lands on top of the start, over the files already there.') -Color $IanitorTheme.Warn -Width $w)) }
            elseif ($p.Kind -eq 'drop' -and $p.Verdict -ne 'real') { $c.Controls.Add((New-FcRow -Icon 'warn' -Text 'What is written past the real size is lost.' -Color $IanitorTheme.Warn -Width $w)) }
            $c.Controls.Add((New-FcRow -Icon $(if ($p.Restored) { 'ok' } else { 'warn' }) -Text ('Files on the drive: ' + $p.RestoreNote + '  (' + $p.Tests + ' places in ' + (Format-FcDuration $p.Seconds) + ')') -Color $(if ($p.Restored) { $IanitorTheme.Text } else { $IanitorTheme.Warn }) -Width $w))
        }
        $br = New-FcButtonRow
        $b = New-FcButton $(if ($p) { 'Probe again' } else { 'Probe the size (seconds)' }) 'probe'; $b.Enabled = (-not $busy -and -not $script:Fc.Journal)
        $b.Add_Click({ $script:Fc.Step = 'confirm'; Show-FcView }); $br.Controls.Add($b)
        $c.Controls.Add($br)
    }
    $list.Controls.Add($c)

    # --- fill test ---
    $c = New-FcCard -Title 'Fill test: every free byte, and the real speeds (hours)' -Icon 'fill'
    $f = $script:Fc.Fill
    if ($script:Fc.Step -eq 'filling') {
        Add-FcLiveRows $c $w $true
        $br = New-FcButtonRow; $b = New-FcButton 'Stop (removes the test files)' 'stop' $IanitorTheme.Bad
        $b.Add_Click({ Stop-FcFill }); $br.Controls.Add($b); $c.Controls.Add($br)
    } else {
        $gate = Get-FcFillGate
        if ($f) {
            $good = ($f.Verdict -eq 'good')
            $c.Controls.Add((New-FcRow -Icon $(if ($good) { 'ok' } elseif ($f.Verdict -eq 'bad') { 'bad' } else { 'warn' }) -Text (Get-FcVerdictText $null $f) -Bold -Color $(if ($good) { $IanitorTheme.Good } elseif ($f.Verdict -eq 'bad') { $IanitorTheme.Bad } else { $IanitorTheme.Warn }) -Width $w))
            if ($f.FullRead) {
                $ov = $(if ([int64]$f.Over -gt 0) { (Format-FcSize $f.Over) + ' overwritten' } else { 'nothing overwritten' })
                $ch = $(if ([int64]$f.Changed -gt 0) { (Format-FcSize $f.Changed) + ' changed' } else { 'nothing changed' })
                $c.Controls.Add((New-FcRow -Icon 'fill' -Text ('Read back: ' + (Format-FcSize $f.Good) + ' good, ' + $ov + ', ' + $ch + '.') -Width $w))
            }
            if ($f.FirstBad -ge 0) { $c.Controls.Add((New-FcRow -Icon 'warn' -Text ('Bad from about ' + (Format-FcSize $f.FirstBad) + ' into the test data.') -Color $IanitorTheme.Warn -Width $w)) }
            $sp = ('Wrote ' + (Format-FcSize $f.Written) + ' at ' + $f.WriteMBs + ' MB/s'); if ($f.FullRead) { $sp += (', read at ' + $f.ReadMBs + ' MB/s') }
            $c.Controls.Add((New-FcRow -Icon 'speed' -Text ($sp + ', in ' + (Format-FcDuration $f.Seconds) + '. Test files removed.') -Width $w))
        } else {
            $t = 'Fills the free space with test files, checks each one as it goes and stops at the first fault; then reads it all back. The test files are removed at the end.'
            if ($d.Free -gt 0) { $t += (' ' + (Format-FcSize $d.Free) + ' free: about ' + (Format-FcDuration ($d.Free / 10MB * 1.5)) + ' at 10 MB/s.') }
            $c.Controls.Add((New-FcRow -Icon 'info' -Text $t -Width $w))
        }
        if ($gate) { $c.Controls.Add((New-FcRow -Icon 'info' -Text $gate -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $w)) }
        $br = New-FcButtonRow; $b = New-FcButton $(if ($f) { 'Fill test again' } else { 'Fill and read back (hours)' }) 'fill'
        $b.Enabled = (-not $gate -and -not $busy); $b.Add_Click({ Start-FcJob 'fill' }); $br.Controls.Add($b); $c.Controls.Add($br)
    }
    $list.Controls.Add($c)

    # --- make it usable (806B), only for a fake ---
    if ($p -and $p.Verdict -eq 'fake') {
        $fx = $null; try { $fx = Get-FcFixPlan -DiskNumber $d.Number -RealBytes $p.Real } catch { }
        $c = New-FcCard -Title 'Make it usable at the real size' -Icon 'fix'
        if ($script:Fc.FixText) {
            $c.Controls.Add((New-FcRow -Icon 'ok' -Text $script:Fc.FixText -Width $w))
        } elseif ($script:Fc.Step -eq 'fixing') {
            $c.Controls.Add((New-FcRow -Icon 'clock' -Text 'Making the partition and formatting it...' -Width $w))
        } elseif ($fx) {
            $c.Controls.Add((New-FcRow -Icon 'info' -Text ('This makes one ' + $fx.FileSystem + ' partition of ' + (Format-FcSize ($fx.SizeMB * 1MB)) + ' (label "' + $fx.Label + '"), so nothing is written past the real size. The drive still reports ' + (Format-FcSize $d.Size) + '. The memory in fake drives often fails later, so never use this drive for a rescue.') -Width $w))
            $c.Controls.Add((New-FcRow -Icon 'warn' -Text ('Everything on disk ' + $d.Number + $(if ($d.Letter) { ' (' + $d.Letter + ':)' } else { '' }) + ' will be erased. This cannot be undone.') -Color $IanitorTheme.Bad -IconColor $IanitorTheme.Bad -Width $w))
            if ($script:Fc.Step -eq 'fixconfirm') {
                $c.Controls.Add((New-FcRow -Icon 'info' -Text ('Type ' + $script:Fc.FixCode + ' to continue.') -Bold -Width $w))
                $br = New-FcButtonRow
                $tb = New-Object System.Windows.Forms.TextBox; $tb.Width = 140; $tb.Font = $IanitorTheme.UiFontBold; $tb.CharacterCasing = 'Upper'
                $tb.BackColor = $IanitorTheme.SlateDark; $tb.ForeColor = $IanitorTheme.Text; $tb.Margin = New-Object System.Windows.Forms.Padding(26, 8, 8, 4)
                # the button goes in Tag BEFORE the text is set: setting Text fires TextChanged
                $go = New-FcButton 'Erase and make usable' 'fix' $IanitorTheme.Bad
                $tb.Tag = $go
                $tb.Add_TextChanged({ param($s, $e) $script:Fc.FixTyped = $s.Text; if ($s.Tag) { $s.Tag.Enabled = ($s.Text -eq $script:Fc.FixCode) } })
                $tb.Text = $script:Fc.FixTyped
                $go.Enabled = ($tb.Text -eq $script:Fc.FixCode)
                $go.Add_Click({ Start-FcJob 'fix' })
                $cn = New-FcButton 'Cancel' 'close'; $cn.Add_Click({ $script:Fc.Step = 'idle'; $script:Fc.FixTyped = ''; Show-FcView })
                $br.Controls.Add($tb); $br.Controls.Add($go); $br.Controls.Add($cn); $c.Controls.Add($br)
            } else {
                $br = New-FcButtonRow; $b = New-FcButton 'Make it usable at the real size' 'fix'; $b.Enabled = (-not $busy)
                $b.Add_Click({ $script:Fc.Step = 'fixconfirm'; $script:Fc.FixTyped = ''; Show-FcView }); $br.Controls.Add($b); $c.Controls.Add($br)
            }
        }
        $list.Controls.Add($c)
    }

    # --- report (807B) ---
    $c = New-FcCard -Title 'Report' -Icon 'save'
    if ($script:Fc.Report) { $c.Controls.Add((New-FcRow -Icon 'ok' -Text ('Saved by itself: ' + $script:Fc.Report) -Width $w)) }
    else { $c.Controls.Add((New-FcRow -Icon 'info' -Text ('Each test''s report is saved by itself to ' + (Get-FcReportDir) + '.') -Width $w)) }
    if (-not $script:Fake -and -not (Get-FcStickRoot)) { $c.Controls.Add((New-FcRow -Icon 'warn' -Text 'No IanitorPE stick found: reports go to X:, which is gone at restart. Use Save report as.' -Color $IanitorTheme.Warn -Width $w)) }
    $br = New-FcButtonRow; $b = New-FcButton 'Save report as...' 'save'; $b.Enabled = [bool]($script:Fc.Probe -or $script:Fc.Fill)
    $b.Add_Click({ Save-FcReportAs }); $br.Controls.Add($b); $c.Controls.Add($br)
    $list.Controls.Add($c)
    $list.ResumeLayout()
}

# ---------------------------------------------------------------------------
# Jobs
# ---------------------------------------------------------------------------

function Start-FcJob([string]$Mode) {
    $d = $script:Fc.Cur
    if (-not $d) { return }
    if ($script:Fake -and -not ($d.Fake -and $d.Fake.File)) {
        $script:Fc.Note = 'This test drive is for pictures only (it has no test file), so nothing can run on it.'; $script:Fc.NoteBad = $true
        $script:Fc.Step = 'idle'; Show-FcView; return
    }
    # 1426A: another tool may have started on this drive since it was chosen (the worker asks again before it writes)
    $busy = Get-FcInUseText $d
    if ($busy) { $script:Fc.Note = ('Nothing was started on disk ' + $d.Number + '. ' + $busy); $script:Fc.NoteBad = $true; $script:Fc.Step = 'idle'; Show-FcView; return }
    if ($Mode -eq 'probe' -and -not $DryRun -and (Test-FcNeedsJournalDrive)) {
        $why = Select-FcJournalDir $d
        if ($why) { $script:Fc.Note = $why; $script:Fc.NoteBad = $true; $script:Fc.Step = 'idle'; Show-FcView; return }
    }
    $stamp = (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0, 4)   # two jobs can start in one second
    $job = [ordered]@{
        Mode = $Mode
        Drive = [ordered]@{ Number = $d.Number; Serial = [string]$d.Serial; Size = [int64]$d.Size; UniqueId = [string]$d.UniqueId; Model = [string]$d.Model; Bus = [string]$d.Bus; Letter = [string]$d.Letter }
        Fake = $d.Fake
        FakeMode = $script:Fake
        StatusPath = (Join-Path $script:Work ('status-' + $stamp + '.json'))
        StopPath = (Join-Path $script:Work ('stop-' + $stamp + '.flag'))
        ReportDir = (Get-FcReportDir)
        JournalPath = $(if ($Mode -eq 'restore') { $script:Fc.Journal } else { Get-FcJournalFile $d })
        Probe = $script:Fc.Probe
        FileBytes = $(if ($d.Fake) { [int64]4MB } else { [int64]1GB })
        WorkerLog = (Join-Path (Get-FcJournalDir) ('fakecheck-worker-' + $stamp + '.log'))
        RunOn = (Get-FcRunOn)
    }
    if ($DryRun) {
        $what = @{ probe = 'probe the real size of'; fill = 'fill-test the free space of'; fix = 'erase and make usable at the real size'; restore = 'put the saved blocks back on' }[$Mode]
        $script:Fc.Note = ('Dry run: would ' + $what + ' disk ' + $d.Number + ' (' + $d.Model + '). Nothing was written.'); $script:Fc.NoteBad = $false
        $script:Fc.Step = 'idle'; Show-FcView; return
    }
    $jd = Split-Path -Parent ([string]$job.JournalPath)
    if ($jd -and -not (Test-Path -LiteralPath $jd)) { try { [void](New-Item -ItemType Directory -Path $jd -Force) } catch { } }
    $jp = Join-Path $script:Work ('job-' + $stamp + '.json')
    ($job | ConvertTo-Json -Depth 8) | Set-Content -LiteralPath $jp -Encoding ASCII
    $script:Fc.Job = $job; $script:Fc.Status = $null; $script:Fc.Note = ''
    $script:Fc.JobStart = Get-Date; $script:Fc.CloseAsked = $false
    $script:Fc.Step = @{ probe = 'probing'; fill = 'filling'; fix = 'fixing'; restore = 'restoring' }[$Mode]
    $worker = Join-Path $PSScriptRoot 'IanitorFakeCheckWorker.ps1'
    $ps = Get-IanitorPsExe
    # -PassThru: the window watches the process, so a worker that dies is noticed (finding 3)
    $script:Fc.Proc = Start-Process -FilePath $ps -WindowStyle Hidden -PassThru -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $worker + '"'), '-Job', ('"' + $jp + '"'))
    $script:Timer.Start()
    Show-FcView
}

function Get-FcRunOn {
    # the PC's maker and model for the report, asked once here (with a time limit) and handed to the worker
    if ($null -ne $script:Fc.RunOn) { return $script:Fc.RunOn }
    $script:Fc.RunOn = ''
    if (-not $script:Fake) {
        try { $cs = Get-CimInstance Win32_ComputerSystem -OperationTimeoutSec 10 -ErrorAction Stop; $script:Fc.RunOn = ([string]$cs.Manufacturer + ' ' + [string]$cs.Model).Trim() } catch { }
    }
    return $script:Fc.RunOn
}

function Test-FcWorkerGone {
    # true when the worker process has ended (read BEFORE the status file: a worker writes its last status, then ends)
    $p = $script:Fc.Proc
    if (-not $p) { return $false }
    try { return $p.HasExited } catch { return $false }
}

function Stop-FcFill {
    if ($script:Fc.Job) { try { [System.IO.File]::WriteAllText($script:Fc.Job.StopPath, 'stop') } catch { } }
    $script:Fc.Note = 'Stopping: the test files are being removed.'; Show-FcView
}

function Update-FcStatus {
    $job = $script:Fc.Job
    if (-not $job) { return }
    $script:LiveTick++
    $gone = Test-FcWorkerGone
    $s = $null
    if (Test-Path -LiteralPath $job.StatusPath) { try { $s = Get-Content -LiteralPath $job.StatusPath -Raw | ConvertFrom-Json } catch { $s = $null } }
    if ($s) { $script:Fc.Status = $s }
    if (-not $s -or $s.State -eq 'running') {
        if (-not $gone) {
            # findings 1-2: only the live block changes; the cards are not rebuilt
            if ($script:Live) { Update-FcLive }
            return
        }
        # finding 3: the worker ended without a last word (it died, or was stopped): do not wait for ever
        $code = ''; try { $code = [string]$script:Fc.Proc.ExitCode } catch { }
        $bits = @(); if ($code) { $bits += ('error code ' + $code) }; if ($s -and $s.Phase) { $bits += ('while "' + [string]$s.Phase + '"') }
        $why = ('The check stopped before it finished' + $(if ($bits.Count) { ' (' + ($bits -join ', ') + ')' } else { '' }) + '.')
        $why += ' If the quick probe was running, unplug and plug in the drive and open this tool again: it offers to put the saved blocks back.'
        if ($job.WorkerLog -and (Test-Path -LiteralPath $job.WorkerLog)) { $why += (' Its log: ' + $job.WorkerLog) }
        $s = [pscustomobject]@{ State = 'failed'; Message = $why; Report = $(if ($s) { $s.Report } else { '' }); Result = $null }
        $script:Fc.Status = $s
    }
    $script:Timer.Stop()
    $mode = [string]$job.Mode
    if ($s.Report) { $script:Fc.Report = [string]$s.Report }
    switch ($mode) {
        'probe' { if ($s.Result) { $script:Fc.Probe = $s.Result } }
        'fill' { if ($s.Result) { $script:Fc.Fill = $s.Result } }
        'fix' { if ($s.Result) { $script:Fc.FixText = [string]$s.Result.Text } }
        'restore' { $script:Fc.Journal = ''; $script:Fc.Note = [string]$s.Message; $script:Fc.PutBackFailed = [bool]($s.State -eq 'failed' -and $s.Result) }
    }
    if ($s.State -eq 'failed' -and $mode -ne 'restore') { $script:Fc.Note = [string]$s.Message; $script:Fc.NoteBad = $true }
    if ($mode -eq 'restore' -and $s.State -eq 'failed') { $script:Fc.NoteBad = $true }
    if ($script:Fc.Cur) { $jf = Get-FcJournalFile $script:Fc.Cur; if (Test-Path -LiteralPath $jf) { $script:Fc.Journal = $jf } }
    $script:Fc.Step = 'idle'; $script:Fc.Job = $null; $script:Fc.Proc = $null; $script:Fc.CloseAsked = $false
    Show-FcView
}

function Save-FcReportAs {
    $dlg = New-Object System.Windows.Forms.SaveFileDialog
    $dlg.Filter = 'Text file (*.txt)|*.txt'; $dlg.FileName = (Get-FcReportName $script:Fc.Cur)
    if ($dlg.ShowDialog() -ne 'OK') { return }
    try {
        [System.IO.File]::WriteAllText($dlg.FileName, (Format-FcReport -Drive $script:Fc.Cur -Probe $script:Fc.Probe -Fill $script:Fc.Fill -Fix $script:Fc.FixText), [System.Text.Encoding]::ASCII)
        $script:Fc.Note = ('Report saved to ' + $dlg.FileName); $script:Fc.NoteBad = $false
    } catch { $script:Fc.Note = ('Could not save: ' + $_.Exception.Message); $script:Fc.NoteBad = $true }
    Show-FcView
}

# ---------------------------------------------------------------------------
# The window
# ---------------------------------------------------------------------------

$fw = 780; $fh = 680; if ($TestWidth -gt 0) { $fw = $TestWidth }; if ($TestHeight -gt 0) { $fh = $TestHeight }
$form = New-IanitorForm -Title 'Ianitor - Litmus (fake drive check)' -Width $fw -Height $fh
$script:Page = New-IanitorScrollPage $form
$root = $script:Page.Root
$h = New-IanitorHeader 'Litmus (fake drive check)'; $h.Location = New-Object System.Drawing.Point(18, 12); $root.Controls.Add($h)
$sub = New-IanitorLabel -Text 'Is this USB stick or SD card as big as it says? Check it before you copy a rescue onto it.' -Dim
$sub.Location = New-Object System.Drawing.Point(20, 46); $root.Controls.Add($sub)
# 1421A: the drives are cards in the list below (the shared disk list), no longer a drop-down
$again = New-FcButton 'Look again' 'refresh'; $again.Location = New-Object System.Drawing.Point(18, 74); $root.Controls.Add($again)
$script:List = New-IanitorCardList -Y 120; $root.Controls.Add($script:List)
$credit = 'Method after f3 (Fight Flash Fraud) by Digirati; this is our own code. Only USB sticks and SD cards; never the IanitorPE stick or this PC''s own disks.'
if ($DryRun) { $credit = 'DRY RUN: nothing is written. ' + $credit }
[void](Add-IanitorPageFoot -Page $script:Page -Form $form -Credit $credit)

$again.Add_Click({ if ($script:Fc.Step -in @('probing', 'filling', 'fixing', 'restoring')) { return }; Update-FcDrives; Show-FcView })
$script:Timer = New-Object System.Windows.Forms.Timer; $script:Timer.Interval = 250
$script:Timer.Add_Tick({ Update-FcStatus })
$script:LastW = 0
$form.Add_Resize({ $w = $script:Page.Root.ClientSize.Width; if ([Math]::Abs($w - $script:LastW) -gt 8) { $script:LastW = $w; Show-FcView } })
$form.Add_FormClosing({
    param($s, $e)
    if ($RenderPng) { return }   # a render's made-up "running" state must still close
    if ($script:Fc.Step -in @('probing', 'fixing', 'restoring')) {
        # finding 4: a hung worker must not trap the window. The first Close waits; the second asks, then stops it.
        if (-not $script:Fc.CloseAsked) {
            $e.Cancel = $true; $script:Fc.CloseAsked = $true
            $script:Fc.Note = 'Wait: the drive is being written to. This takes seconds. If it does not end, press Close again to stop it.'; $script:Fc.NoteBad = $true
            Show-FcView; return
        }
        $msg = 'The check has not ended. Stop it and close the window?' + "`r`n`r`n" +
               'If it was writing test blocks, some of the old data on the drive is not back yet. Litmus keeps that data in a journal file. The next Litmus check of this drive offers to put it back. Do not use the drive or restart the PC before that.'
        $a = [System.Windows.Forms.MessageBox]::Show($msg, 'Litmus (fake drive check)', 'YesNo', 'Warning', 'Button2')
        if ($a -ne 'Yes') { $e.Cancel = $true; return }
        if (-not (Test-FcWorkerGone)) { try { $script:Fc.Proc.Kill() } catch { } }
    }
    if ($script:Fc.Step -eq 'filling' -and -not $RenderPng) {
        $a = [System.Windows.Forms.MessageBox]::Show('A fill test is running. Stop it and remove the test files?', 'Litmus (fake drive check)', 'YesNo', 'Question')
        if ($a -ne 'Yes') { $e.Cancel = $true; return }
        Stop-FcFill
    }
    $script:Timer.Stop()
})

Update-FcDrives
if (-not $script:IsPe -and -not $script:Fake) {
    $script:Fc.Note = ((Get-IanitorWhy -Reason outside -Doing test) + ' A real stick is refused here.')   # 1507
}
Show-FcView

# ---------------------------------------------------------------------------
# -RenderPng: one made-up state, drawn, exit (tests only)
# ---------------------------------------------------------------------------

# an error in the window is logged and shown in the card's note line, never in .NET's own box (IanitorCommon.ps1)
Register-IanitorErrorCatch -Tool 'fakecheck' -Form $form -RenderPng $RenderPng -OnError { param($t) $script:Fc.Note = $t; $script:Fc.NoteBad = $true; Show-FcView }

if ($RenderPng) {
    $form.ShowInTaskbar = $false
    $form.Add_Shown({
      # an error here would open WinForms' own error box, which nobody sees in a render: write it beside the PNG
      try {
        if ($RenderDrive -ge 0) { Select-FcDrive $RenderDrive }   # as a click on its card (a refused drive stays unchosen)
        $d = $script:Fc.Cur
        if ($AutoJob) {
            # the probe first (a fill or a fix needs its result), each through Start-FcJob and the worker
            $steps = @('probe'); if ($AutoJob -ne 'probe') { $steps += $AutoJob }
            foreach ($st in $steps) {
                Start-FcJob $st
                $until = (Get-Date).AddSeconds(120)
                while ($script:Fc.Step -ne 'idle' -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 100; [System.Windows.Forms.Application]::DoEvents() }
            }
            $RenderState = 'auto'
        }
        $fakeProbe =[pscustomobject]@{ Verdict = 'fake'; Claimed = [int64]$d.Size; Real = [int64]31914983424; Kind = 'wrap'; Module = [int64]34359738368; Tests = 47; Seconds = 6.4; Restored = $true; RestoreNote = 'Put back 49 saved blocks; all read back the same.'; Log = @() }
        $realProbe = [pscustomobject]@{ Verdict = 'real'; Claimed = [int64]$d.Size; Real = [int64]$d.Size; Kind = ''; Module = [int64]0; Tests = 58; Seconds = 4.9; Restored = $true; RestoreNote = 'Put back 60 saved blocks; all read back the same.'; Log = @() }
        switch ($RenderState) {
            'confirm'    { $script:Fc.Step = 'confirm' }
            'probing'    { $script:Fc.Step = 'probing'; $script:Fc.JobStart = (Get-Date).AddSeconds(-8); $script:Fc.Status = [pscustomobject]@{ Phase = 'Probing the real size'; Done = 21; Of = 43; Message = 'Nothing written at 64.4 GB could be read back.'; Updated = (Get-Date).ToString('o') } }
            'fake'       { $script:Fc.Probe = $fakeProbe; $script:Fc.Report = (Get-FcReportDir) + '\fakecheck-4C5300012309-20261203-101500.txt' }
            'fixconfirm' { $script:Fc.Probe = $fakeProbe; $script:Fc.Step = 'fixconfirm'; $script:Fc.FixTyped = $script:Fc.FixCode.Substring(0, 3) }
            'real'       { $script:Fc.Probe = $realProbe }
            'filling'    { $script:Fc.Probe = $realProbe; $script:Fc.Step = 'filling'; $script:Fc.JobStart = (Get-Date).AddSeconds(-1712); $script:Fc.Status = [pscustomobject]@{ Phase = 'Writing and checking'; Pct = 38; Message = '23.8 GB of 62.6 GB'; WriteMBs = 18.4; ReadMBs = 61.2 } }
            'filldone'   { $script:Fc.Probe = $realProbe; $script:Fc.Fill = [pscustomobject]@{ Verdict = 'good'; Written = [int64]62600000000; Good = [int64]62600000000; Over = 0; Changed = 0; FirstBad = -1; FullRead = $true; WriteMBs = 18.2; ReadMBs = 60.7; Seconds = 4430 }; $script:Fc.Report = (Get-FcReportDir) + '\fakecheck-2117E59AB3C1-20261203-140200.txt' }
        }
        Show-FcView
        [System.Windows.Forms.Application]::DoEvents()
        $script:Page.Root.AutoScrollPosition = New-Object System.Drawing.Point(0, 0)   # the picture from the top
        [System.Windows.Forms.Application]::DoEvents()
        if ($DumpState) {
            # test only: what the window shows, for tests\fakecheck\test-window.ps1
            $cards = @(); $chosen = @(); $off = ''; $change = $false; $cardText = @(); $greyed = @()
            foreach ($c in @($script:FcDriveList.Controls)) {
                if ($c.Tag -is [hashtable] -and $c.Tag.ContainsKey('IdcCard')) {
                    $cards += [int]$c.Tag.FcNumber; if ($c.Tag.Chosen) { $chosen += [int]$c.Tag.FcNumber }; if ($c.Tag.Off) { $greyed += [int]$c.Tag.FcNumber }
                    $cardText += (('Disk ' + $c.Tag.FcNumber + ': ') + ((@($c.Controls | Where-Object { $_ -is [System.Windows.Forms.Label] } | ForEach-Object { $_.Text -replace "`r`n", ' / ' })) -join ' / '))
                }
                elseif ($c -is [System.Windows.Forms.Label] -and $c.Text -like 'Cannot be used:*') { $off = ($c.Text -replace "`r`n", ' | ') }
                elseif ($c -is [System.Windows.Forms.ButtonBase] -and $c.Text -eq 'Change disk...') { $change = $true }
            }
            $sections = @(foreach ($c in @($script:List.Controls)) { if ($c -is [System.Windows.Forms.FlowLayoutPanel] -and $c.Controls.Count) { $c.Controls[0].Controls[1].Text } })
            $rows = @(foreach ($c in @($script:List.Controls)) { if (-not ($c -is [System.Windows.Forms.FlowLayoutPanel]) -and $c -ne $script:FcDriveList -and $c.Controls.Count -ge 2) { $c.Controls[1].Text } })
            $sections += @($rows | ForEach-Object { 'row: ' + $_ })
            $dump = @(('Cur: ' + $(if ($script:Fc.Cur) { [string]$script:Fc.Cur.Number } else { 'none' })), ('Folded: ' + $script:Fc.Folded), ('Cards: ' + ($cards -join ',')),
                      ('Chosen: ' + ($chosen -join ',')), ('Greyed: ' + ($greyed -join ',')), ('CardText: ' + ($cardText -join ' || ')), ('Change: ' + $change), ('Off: ' + $off), ('Note: ' + $script:Fc.Note), ('Sections: ' + ($sections -join ' | ')),
                      ('Scroll: ' + (-$script:Page.Root.AutoScrollPosition.Y) + ' list at ' + $script:List.Top + ' drives at ' + $script:FcDriveList.Top + ' height ' + $script:FcDriveList.Height), ('Focus: ' + $(if ($form.ActiveControl) { [string]$form.ActiveControl.Text } else { '' })))
            [System.IO.File]::WriteAllLines($DumpState, [string[]]$dump)
        }
        $wd = $form.Width; $ht = $form.Height
        $bmp = New-Object System.Drawing.Bitmap($wd, $ht)
        $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $wd, $ht)))
        $bmp.Save($RenderPng, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
      } catch { [System.IO.File]::WriteAllText(($RenderPng + '.error.txt'), ($_ | Out-String) + $_.ScriptStackTrace) }
      $form.Close()
    })
    [void]$form.ShowDialog(); "wrote $RenderPng"; return
}

[void]$form.ShowDialog()
