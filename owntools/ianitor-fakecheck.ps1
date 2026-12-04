<#
  ianitor-fakecheck.ps1 - Fake drive check: is this USB stick or SD card really as big as it says, and how much of it
  is good? So a technician does not copy a rescue onto a "2 TB" stick that really holds 32 GB.
  Decisions 800A-807B (Erlend, 3 Dec 2026): quick probe first (seconds, keeps the files), then an optional fill test
  (hours: checks every free byte and measures the real speeds), a "Make it usable at the real size" button for a fake,
  USB and SD only, the report saved to the stick by itself.

  Window only; the work is in IanitorFakeCheck.ps1 (engine) and IanitorFakeCheckWorker.ps1 (one job, hidden process).
  Method after f3 (Fight Flash Fraud, Digirati, GPL-3); our own code (MIT).

  Modes:
    ianitor-fakecheck.ps1                       the window
    ianitor-fakecheck.ps1 -Disk N               the window with disk N chosen (Disk General's "Fake drive check..." button)
    ianitor-fakecheck.ps1 -DryRun              the window; buttons that would write say what they would do instead
    ianitor-fakecheck.ps1 -FakeDrives <json>    test drives whose "disk" is a FILE in the temp folder (never a real drive)
    ianitor-fakecheck.ps1 -FakeDrives <json> -RenderPng <png> [-RenderState list|confirm|probing|fake|real|filling|
                          filldone|fixconfirm|refused] [-RenderDrive N] [-TestWidth W] [-TestHeight H]
                                                draw the window to a PNG and exit
    ianitor-fakecheck.ps1 -Probe                no window: the drives and why any is refused (read only)

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1, IanitorCommon.ps1, IanitorWipe.ps1 (Footgun's disk list
  and refusals), IanitorFakeCheck.ps1 and IanitorFakeCheckWorker.ps1.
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
    # 1210A/1211A: Disk General opens the check with this disk (its number) chosen; -1 = the first drive that can be tested
    [int]$Disk = -1,
    [int]$TestWidth = 0,
    [int]$TestHeight = 0,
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

$script:Fake = [bool]$FakeDrives
if ($FakeDrives) { $FakeDrives = (Resolve-Path -LiteralPath $FakeDrives).Path }
$script:IsPe = Test-FgIsPe
$script:Work = $(if ($script:IsPe) { 'X:\Windows\Temp\ianitor-fakecheck' } else { Join-Path ([System.IO.Path]::GetTempPath()) 'ianitor-fakecheck' })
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
    return 'X:\Windows\Temp\ianitor-fakecheck\reports'
}

function Get-FcJournalDir {
    if ($script:Fake) { return (Join-Path $script:Work 'journals') }
    $s = Get-FcStickRoot
    if ($s) { return ($s + '\ianitorpe\logs') }
    return 'X:\Windows\Temp\ianitor-fakecheck'
}

function Get-FcJournalFile($D) {
    $id = ([string]$D.Serial -replace '[^A-Za-z0-9]', ''); if (-not $id) { $id = 'disk' + $D.Number }
    return (Join-Path (Get-FcJournalDir) ('fakecheck-journal-' + $id + '.bin'))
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
    function Poly([double[]]$xy) { $pts = for ($i = 0; $i -lt $xy.Length; $i += 2) { New-Object System.Drawing.PointF((P $xy[$i]), (P $xy[$i + 1])) }; return [System.Drawing.PointF[]]$pts }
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
                Report = ''; Note = ''; NoteBad = $false; FixCode = ''; FixTyped = ''; Journal = ''
                Proc = $null; JobStart = $null; CloseAsked = $false; RunOn = $null }

function Reset-FcResults {
    $script:Fc.Probe = $null; $script:Fc.Fill = $null; $script:Fc.FixText = ''; $script:Fc.Step = 'idle'; $script:Fc.Status = $null
    $script:Fc.Report = ''; $script:Fc.Note = ''; $script:Fc.NoteBad = $false; $script:Fc.FixTyped = ''
    $d = $script:Fc.Cur
    $script:Fc.FixCode = ''; if ($d) { $script:Fc.FixCode = (Get-FgConfirmCode ([string]$d.Serial)).Code }
    $script:Fc.Journal = ''
    if ($d) { $jp = Get-FcJournalFile $d; if (Test-Path -LiteralPath $jp) { $script:Fc.Journal = $jp } }
}

function Update-FcDrives {
    $cur = $null; if ($script:Fc.Cur) { $cur = $script:Fc.Cur.Number } elseif ($Disk -ge 0) { $cur = $Disk }
    $old = [System.Windows.Forms.Cursor]::Current; [System.Windows.Forms.Cursor]::Current = [System.Windows.Forms.Cursors]::WaitCursor
    $err = ''
    try { $script:Fc.Drives = @(Get-FcDriveList) } catch { $script:Fc.Drives = @(); $err = ('Could not list the drives: ' + $_.Exception.Message) }
    finally { [System.Windows.Forms.Cursor]::Current = $old }
    $script:Combo.Items.Clear()
    foreach ($d in $script:Fc.Drives) {
        $t = ''; if ($d.Letter) { $t = $d.Letter + ':  ' }
        $t += ($d.Bus + ' "' + $d.Model + '"  says ' + (Format-FcSize $d.Size))
        if (@($d.Refuse).Count) { $t += '  (cannot be tested)' }
        [void]$script:Combo.Items.Add($t)
    }
    $pick = -1
    for ($i = 0; $i -lt $script:Fc.Drives.Count; $i++) { if ($null -ne $cur -and $script:Fc.Drives[$i].Number -eq $cur) { $pick = $i } }
    if ($pick -lt 0) { for ($i = 0; $i -lt $script:Fc.Drives.Count; $i++) { if (-not @($script:Fc.Drives[$i].Refuse).Count) { $pick = $i; break } } }
    if ($pick -lt 0 -and $script:Fc.Drives.Count) { $pick = 0 }
    $script:Muted = $true
    if ($pick -ge 0) { $script:Combo.SelectedIndex = $pick; $script:Fc.Cur = $script:Fc.Drives[$pick] } else { $script:Fc.Cur = $null }
    $script:Muted = $false
    Reset-FcResults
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

function Show-FcView {
    $list = $script:List
    $list.SuspendLayout()
    $list.Controls.Clear()
    $script:Live = $null
    $w = (Get-FcCardWidth) - 28
    $d = $script:Fc.Cur
    $busy = ($script:Fc.Step -in @('probing', 'filling', 'fixing', 'restoring'))
    if ($script:Fc.Note) {
        $n = New-FcRow -Icon $(if ($script:Fc.NoteBad) { 'warn' } else { 'info' }) -Text $script:Fc.Note -Color $(if ($script:Fc.NoteBad) { $IanitorTheme.Bad } else { $IanitorTheme.Text }) -Width ((Get-FcCardWidth))
        $n.BackColor = $IanitorTheme.Slate; $n.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 8); $list.Controls.Add($n)
    }
    if (-not $d) {
        $c = New-FcCard -Title 'No USB stick or SD card found' -Icon 'stick'
        $c.Controls.Add((New-FcRow -Icon 'info' -Text 'Plug in the USB stick or SD card to check, wait a few seconds, then press "Look again". Internal disks are not tested (USB and SD only).' -Width $w))
        $list.Controls.Add($c); $list.ResumeLayout(); return
    }

    # --- the drive ---
    $c = New-FcCard -Title ('Drive: disk ' + $d.Number + ', ' + $d.Model) -Icon 'stick'
    $c.Controls.Add((New-FcRow -Icon 'size' -Text ('Says it holds ' + (Format-FcSize $d.Size) + '  (' + ([int64]$d.Size).ToString('N0', [System.Globalization.CultureInfo]::InvariantCulture) + ' bytes), connected by ' + $d.Bus + '.') -Width $w))
    if ($d.Serial) { $c.Controls.Add((New-FcRow -Icon 'serial' -Text ('Serial ' + $d.Serial) -Width $w)) }
    if ($d.Letter) {
        $t = ('Volume ' + $d.Letter + ':'); if ($d.Free -ge 0) { $t += ('  ' + (Format-FcSize $d.Free) + ' free') }; if ($d.Used -ge 0) { $t += (', ' + (Format-FcSize $d.Used) + ' in use') }
        $c.Controls.Add((New-FcRow -Icon 'volume' -Text $t -Width $w))
    } else { $c.Controls.Add((New-FcRow -Icon 'volume' -Text 'No volume with a letter on it.' -Width $w)) }
    foreach ($r in @($d.Refuse)) { $c.Controls.Add((New-FcRow -Icon 'bad' -Text $r -Color $IanitorTheme.Bad -Width $w)) }
    if ($script:Fc.Journal -and -not @($d.Refuse).Count) {
        $c.Controls.Add((New-FcRow -Icon 'warn' -Text ('A quick probe on this drive was interrupted. The blocks it had saved are in ' + $script:Fc.Journal + '. Put them back before anything else.') -Color $IanitorTheme.Warn -Width $w))
        $br = New-FcButtonRow; $b = New-FcButton 'Put the saved blocks back' 'undo'; $b.Enabled = (-not $busy)
        $b.Add_Click({ Start-FcJob 'restore' }); $br.Controls.Add($b); $c.Controls.Add($br)
    }
    $list.Controls.Add($c)
    if (@($d.Refuse).Count) { $list.ResumeLayout(); return }

    # --- quick probe ---
    $c = New-FcCard -Title 'Quick probe: the real size (seconds)' -Icon 'probe'
    $p = $script:Fc.Probe
    if ($script:Fc.Step -eq 'confirm') {
        $c.Controls.Add((New-FcRow -Icon 'warn' -Text 'Keep the drive plugged in. The probe temporarily overwrites about 50 small areas, then restores them. If the probe is interrupted, open this tool again to restore them.' -Color $IanitorTheme.Warn -Width $w))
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
            $c.Controls.Add((New-FcRow -Icon 'info' -Text ('This makes one ' + $fx.FileSystem + ' partition of ' + (Format-FcSize ($fx.SizeMB * 1MB)) + ' (label "' + $fx.Label + '"), so nothing is written past the real size. The drive will still report ' + (Format-FcSize $d.Size) + '. The memory in fake drives often fails later, so never use this drive for a rescue.') -Width $w))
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
    $ps = Join-Path $PSHOME 'powershell.exe'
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
        'restore' { $script:Fc.Journal = ''; $script:Fc.Note = [string]$s.Message }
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
$form = New-IanitorForm -Title 'Ianitor - Fake drive check' -Width $fw -Height $fh
$script:Page = New-IanitorScrollPage $form
$root = $script:Page.Root
$h = New-IanitorHeader 'Fake drive check'; $h.Location = New-Object System.Drawing.Point(18, 12); $root.Controls.Add($h)
$sub = New-IanitorLabel -Text 'Is this USB stick or SD card as big as it says? Check it before you copy a rescue onto it.' -Dim
$sub.Location = New-Object System.Drawing.Point(20, 46); $root.Controls.Add($sub)
$pick = New-Object System.Windows.Forms.PictureBox; $pick.Size = New-Object System.Drawing.Size(18, 18); $pick.Image = New-FcIcon 'stick' 16
$pick.Location = New-Object System.Drawing.Point(20, 82); $root.Controls.Add($pick)
$script:Combo = New-Object System.Windows.Forms.ComboBox; $script:Combo.DropDownStyle = 'DropDownList'; $script:Combo.Width = 470
$script:Combo.BackColor = $IanitorTheme.SlateDark; $script:Combo.ForeColor = $IanitorTheme.Text; $script:Combo.FlatStyle = 'Flat'
$script:Combo.Location = New-Object System.Drawing.Point(44, 79); $root.Controls.Add($script:Combo)
# a DropDownList ignores BackColor: draw the items ourselves, in the palette
$script:Combo.DrawMode = 'OwnerDrawFixed'; $script:Combo.ItemHeight = 22
$script:Combo.Add_DrawItem({
    param($s, $e)
    if ($e.Index -lt 0) { return }
    $sel = (($e.State -band [System.Windows.Forms.DrawItemState]::Selected) -ne 0)
    $bg = $(if ($sel) { $IanitorTheme.SlateSel } else { $IanitorTheme.SlateDark })
    $b = New-Object System.Drawing.SolidBrush($bg); $e.Graphics.FillRectangle($b, $e.Bounds); $b.Dispose()
    $fg = $IanitorTheme.Text; if ([string]$s.Items[$e.Index] -match 'cannot be tested') { $fg = $IanitorTheme.TextOff }
    [System.Windows.Forms.TextRenderer]::DrawText($e.Graphics, [string]$s.Items[$e.Index], $IanitorTheme.UiFont, $e.Bounds, $fg, ([System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, EndEllipsis'))
})
$again = New-FcButton 'Look again' 'refresh'; $again.Location = New-Object System.Drawing.Point(526, 74); $root.Controls.Add($again)
$script:List = New-IanitorCardList -Y 120; $root.Controls.Add($script:List)
$credit = 'Method after f3 (Fight Flash Fraud) by Digirati; this is our own code. Only USB sticks and SD cards; never the IanitorPE stick or this PC''s own disks.'
if ($DryRun) { $credit = 'DRY RUN: nothing is written. ' + $credit }
[void](Add-IanitorPageFoot -Page $script:Page -Form $form -Credit $credit)

$script:Muted = $false
$script:Combo.Add_SelectedIndexChanged({
    if ($script:Muted) { return }
    if ($script:Fc.Step -in @('probing', 'filling', 'fixing', 'restoring')) { return }
    $i = $script:Combo.SelectedIndex
    if ($i -ge 0 -and $i -lt $script:Fc.Drives.Count) { $script:Fc.Cur = $script:Fc.Drives[$i]; Reset-FcResults; Show-FcView }
})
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
               'If it was writing test blocks, the blocks it saved stay in the journal on the stick; the next Fake drive check on this drive offers to put them back first. Do not use the drive before that.'
        $a = [System.Windows.Forms.MessageBox]::Show($msg, 'Fake drive check', 'YesNo', 'Warning', 'Button2')
        if ($a -ne 'Yes') { $e.Cancel = $true; return }
        if (-not (Test-FcWorkerGone)) { try { $script:Fc.Proc.Kill() } catch { } }
    }
    if ($script:Fc.Step -eq 'filling' -and -not $RenderPng) {
        $a = [System.Windows.Forms.MessageBox]::Show('A fill test is running. Stop it and remove the test files?', 'Fake drive check', 'YesNo', 'Question')
        if ($a -ne 'Yes') { $e.Cancel = $true; return }
        Stop-FcFill
    }
    $script:Timer.Stop()
})

Update-FcDrives
if (-not $script:IsPe -and -not $script:Fake) {
    $script:Fc.Note = 'Outside Ianitor only virtual test disks (VHD/VHDX) can be tested; a real stick is refused here.'
}
Show-FcView

# ---------------------------------------------------------------------------
# -RenderPng: one made-up state, drawn, exit (tests only)
# ---------------------------------------------------------------------------

if ($RenderPng) {
    $form.ShowInTaskbar = $false
    $form.Add_Shown({
      # an error here would open WinForms' own error box, which nobody sees in a render: write it beside the PNG
      try {
        if ($RenderDrive -ge 0) {
            for ($i = 0; $i -lt $script:Fc.Drives.Count; $i++) { if ($script:Fc.Drives[$i].Number -eq $RenderDrive) { $script:Combo.SelectedIndex = $i } }
        }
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
