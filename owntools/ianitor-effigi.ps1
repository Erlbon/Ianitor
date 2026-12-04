<#
  ianitor-effigi.ps1 - Effigi, "Copy to a new disk" (card 504): the window. A failing disk's used space is copied onto a
  new disk with GNU ddrescue, then the copy is made ready to start (new GUIDs, recovery partition to the end, C: grown,
  boot files). The old disk is only read.
  Decisions 510A (own window and tile), 511B + 524A (both disks always on screen at the top, one band below changes),
  516A (serial code, then a 10 s countdown with Stop), 517A (the same pair goes on from its map), 525A (the copy drawn
  on the old disk's bar), 526A (the old disk went quiet: let it cool, Go on), 860 (tile on the Data retrieval tab).
  VM run 1 (3 Dec): a copy that would go on says so, with the date it started, and offers "Start fresh".

  Window only; the work is in IanitorEffigi.ps1 (engine) and IanitorEffigiWorker.ps1 (one copy, hidden process).
  Our own code (MIT); the copy tools (GNU ddrescue, GPT fdisk, ntfs-3g) are GPL, and their full source is on the stick
  (ianitorpe\effigi\source; licenses\SOURCE.txt beside the tools says so).

  Modes:
    ianitor-effigi.ps1 [-OldDisk N]              the window (Disks' "Copy to a new disk" button passes its disk)
    ianitor-effigi.ps1 -FakeJson <json>          test disks whose "disk" is an IMAGE FILE (Get-EffigiDisks -FakeJson)
    ianitor-effigi.ps1 -FakeJson <json> -RenderPng <png> [-RenderState pick|resume|confirm|countdown|copying|quiet|
                       done|failed] [-OldDisk N] [-NewDisk N] [-TestWidth W] [-TestHeight H]
                                                 draw the window to a PNG and exit
    ... -RenderPng <png> -AutoJob                TEST ONLY: runs a real copy of the fake disks through the window (job
                                                 file, worker, status file), waits for the end and draws the result
  -Bin / -NtfsBin: where the copy tools are (default: beside this file, then effigi\ beside it).

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1, IanitorCommon.ps1, IanitorEffigi.ps1,
  IanitorEffigiWorker.ps1, IanitorPartBackup.ps1, IanitorProbe.ps1; the tools in X:\Windows\Web\Ianitor\effigi\.
#>
[CmdletBinding()]
param(
    [int]$OldDisk = -1,
    [int]$NewDisk = -1,
    [string]$FakeJson,
    [string]$Bin = '',
    [string]$NtfsBin = '',
    [string]$RenderPng,
    [ValidateSet('pick', 'resume', 'confirm', 'countdown', 'copying', 'quiet', 'done', 'failed')]
    [string]$RenderState = 'pick',
    [int]$TestWidth = 0,
    [int]$TestHeight = 0,
    [switch]$AutoJob
)
if ($AutoJob -and -not ($FakeJson -and $RenderPng)) { throw '-AutoJob is for tests: it needs -FakeJson and -RenderPng.' }

$ErrorActionPreference = 'Stop'
$script:EfShared = $PSScriptRoot
if (-not (Test-Path (Join-Path $script:EfShared 'IanitorTheme.ps1'))) { $script:EfShared = Join-Path (Split-Path -Parent $PSScriptRoot) 'owntools' }
. (Join-Path $script:EfShared 'IanitorTheme.ps1')
. (Join-Path $script:EfShared 'IanitorCommon.ps1')
. (Join-Path $PSScriptRoot 'IanitorEffigi.ps1')

if ($FakeJson) { $FakeJson = (Resolve-Path -LiteralPath $FakeJson).Path }
$script:IsPe = Test-EfIsPe
$script:Work = $(if ($script:IsPe) { 'X:\Windows\Temp\ianitor-effigi' } else { Join-Path ([System.IO.Path]::GetTempPath()) 'ianitor-effigi' })
if ($FakeJson) { $script:Work = Join-Path (Split-Path -Parent $FakeJson) 'effigi-window' }   # test disks: everything beside them
if (-not (Test-Path -LiteralPath $script:Work)) { [void](New-Item -ItemType Directory -Path $script:Work -Force) }
$script:EfToolsBin = $Bin; $script:EfToolsNtfs = $NtfsBin
if (-not $script:EfToolsBin -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'effigi\ddrescue.exe'))) { $script:EfToolsBin = Join-Path $PSScriptRoot 'effigi' }

# ---------------------------------------------------------------------------
# Icons (16-unit grid, drawn in the palette; every action has one)
# ---------------------------------------------------------------------------

$script:EfIcons = @{}
function New-EfIcon {
    param([string]$Kind, [int]$Size = 16, $Color = $null)
    if ($null -eq $Color) { $Color = $IanitorTheme.Amber }
    $key = $Kind + ':' + $Size + ':' + $Color.ToArgb()
    if ($script:EfIcons.ContainsKey($key)) { return $script:EfIcons[$key] }
    $bmp = New-Object System.Drawing.Bitmap($Size, $Size); $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $k = $Size / 16.0
    $pen = New-Object System.Drawing.Pen($Color, [float][Math]::Max(1.2, 1.4 * $k)); $pen.LineJoin = 'Round'
    $br = New-Object System.Drawing.SolidBrush($Color)
    function P([double]$v) { return [float]($v * $k) }
    function Poly([double[]]$xy) { $pts = for ($i = 0; $i -lt $xy.Length; $i += 2) { New-Object System.Drawing.PointF((P $xy[$i]), (P $xy[$i + 1])) }; return [System.Drawing.PointF[]]$pts }
    switch ($Kind) {
        'disk' { $g.DrawRectangle($pen, (P 1.5), (P 4), (P 13), (P 8)); $g.FillEllipse($br, (P 11), (P 7), (P 2), (P 2)); $g.DrawLine($pen, (P 3.5), (P 8), (P 8), (P 8)) }
        'old' { $g.DrawRectangle($pen, (P 1.5), (P 4), (P 13), (P 8)); $g.DrawLine($pen, (P 4), (P 6.5), (P 7), (P 9.5)); $g.DrawLine($pen, (P 7), (P 6.5), (P 4), (P 9.5)) }
        'new' { $g.DrawRectangle($pen, (P 1.5), (P 4), (P 13), (P 8)); $g.DrawLine($pen, (P 5.5), (P 8), (P 10.5), (P 8)); $g.DrawLine($pen, (P 8), (P 5.5), (P 8), (P 10.5)) }
        'copy' { $g.DrawRectangle($pen, (P 1.5), (P 1.5), (P 8), (P 9)); $g.DrawRectangle($pen, (P 6.5), (P 5.5), (P 8), (P 9)) }
        'go' { $g.FillPolygon($br, (Poly @(4, 2, 13, 8, 4, 14))) }
        'next' { $g.DrawLine($pen, (P 2), (P 8), (P 13), (P 8)); $g.DrawLine($pen, (P 9), (P 4), (P 13), (P 8)); $g.DrawLine($pen, (P 9), (P 12), (P 13), (P 8)) }
        'back' { $g.DrawLine($pen, (P 14), (P 8), (P 3), (P 8)); $g.DrawLine($pen, (P 7), (P 4), (P 3), (P 8)); $g.DrawLine($pen, (P 7), (P 12), (P 3), (P 8)) }
        'ok' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 4.5), (P 8.5), (P 7), (P 11)); $g.DrawLine($pen, (P 7), (P 11), (P 11.5), (P 5)) }
        'bad' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 5), (P 5), (P 11), (P 11)); $g.DrawLine($pen, (P 11), (P 5), (P 5), (P 11)) }
        'warn' { $g.DrawPolygon($pen, (Poly @(8, 1.5, 15, 14.5, 1, 14.5))); $g.DrawLine($pen, (P 8), (P 6), (P 8), (P 10)); $g.FillEllipse($br, (P 7.2), (P 11.4), (P 1.6), (P 1.6)) }
        'info' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 8), (P 7), (P 8), (P 12)); $g.FillEllipse($br, (P 7.2), (P 3.8), (P 1.6), (P 1.6)) }
        'clock' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 8), (P 4), (P 8), (P 8)); $g.DrawLine($pen, (P 8), (P 8), (P 11), (P 10)) }
        'stop' { $g.FillRectangle($br, (P 3), (P 3), (P 10), (P 10)) }
        'refresh' { $g.DrawArc($pen, (P 2.5), (P 2.5), (P 11), (P 11), 30, 290); $g.DrawLine($pen, (P 13.5), (P 2.5), (P 13.5), (P 6.5)); $g.DrawLine($pen, (P 13.5), (P 6.5), (P 9.5), (P 6.5)) }
        'fresh' { $g.DrawRectangle($pen, (P 2.5), (P 1.5), (P 11), (P 13)); $g.DrawLine($pen, (P 8), (P 5), (P 8), (P 11)); $g.DrawLine($pen, (P 5), (P 8), (P 11), (P 8)) }
        'folder' { $g.DrawPolygon($pen, (Poly @(1.5, 4, 6, 4, 7.5, 5.5, 14.5, 5.5, 14.5, 13, 1.5, 13))) }
        'log' { $g.DrawRectangle($pen, (P 3), (P 1.5), (P 10), (P 13)); foreach ($y in 5, 8, 11) { $g.DrawLine($pen, (P 5), (P $y), (P 11), (P $y)) } }
        'key' { $g.DrawEllipse($pen, (P 1.5), (P 5), (P 6), (P 6)); $g.DrawLine($pen, (P 7.5), (P 8), (P 14.5), (P 8)); $g.DrawLine($pen, (P 12), (P 8), (P 12), (P 11)) }
        'snow' { foreach ($a in 0, 60, 120) { $r = $a * [Math]::PI / 180; $g.DrawLine($pen, (P (8 - 6.5 * [Math]::Cos($r))), (P (8 - 6.5 * [Math]::Sin($r))), (P (8 + 6.5 * [Math]::Cos($r))), (P (8 + 6.5 * [Math]::Sin($r)))) } }
    }
    $pen.Dispose(); $br.Dispose(); $g.Dispose()
    $script:EfIcons[$key] = $bmp
    return $bmp
}

# ---------------------------------------------------------------------------
# Building blocks (the Fake drive check's, in Effigi's names)
# ---------------------------------------------------------------------------

function Get-EfBandWidth { return [Math]::Max(420, $script:Page.Root.ClientSize.Width - 40) }

function New-EfRow {
    param([string]$Icon, [string]$Text, $Color = $null, $IconColor = $null, [switch]$Bold, [int]$Width = 0)
    if ($Width -le 0) { $Width = (Get-EfBandWidth) - 28 }
    $row = New-Object System.Windows.Forms.Panel; $row.BackColor = $IanitorTheme.SlateRise
    $row.Margin = New-Object System.Windows.Forms.Padding(0, 2, 0, 2)
    $pic = New-Object System.Windows.Forms.PictureBox; $pic.Size = New-Object System.Drawing.Size(18, 18); $pic.Location = New-Object System.Drawing.Point(0, 1)
    if ($Icon) { if ($null -eq $IconColor) { $IconColor = $Color }; $pic.Image = New-EfIcon $Icon 16 $IconColor }
    $lab = New-IanitorLabel -Text $Text
    if ($Bold) { $lab.Font = $IanitorTheme.UiFontBold }
    if ($Color) { $lab.ForeColor = $Color }
    $lab.MaximumSize = New-Object System.Drawing.Size(($Width - 26), 0); $lab.Location = New-Object System.Drawing.Point(26, 0)
    $h = $lab.GetPreferredSize((New-Object System.Drawing.Size(($Width - 26), 0))).Height
    $row.Size = New-Object System.Drawing.Size($Width, [Math]::Max(20, $h + 2))
    $row.Controls.Add($pic); $row.Controls.Add($lab)
    return $row
}

function Set-EfRowText($Row, [string]$Text) {
    $lab = $Row.Controls[1]
    if ($lab.Text -eq $Text) { return }
    $lab.Text = $Text
    $h = $lab.GetPreferredSize((New-Object System.Drawing.Size(($Row.Width - 26), 0))).Height
    $nh = [Math]::Max(20, $h + 2); if ($Row.Height -ne $nh) { $Row.Height = $nh }
}

function New-EfButton {
    param([string]$Text, [string]$Icon, $IconColor = $null, [int]$Height = 32, [switch]$Primary)
    $w = [System.Windows.Forms.TextRenderer]::MeasureText($Text, $IanitorTheme.UiFont).Width + 52
    $b = New-IanitorButton -Text $Text -Width $w -Height $Height
    if ($Primary) {
        # the accent fill with slate text (IanitorTheme: Amber = the primary button's fill, in both palettes)
        $b.BackColor = $IanitorTheme.Amber; $b.ForeColor = $IanitorTheme.Slate; $b.FlatAppearance.MouseOverBackColor = $IanitorTheme.AmberDim
        $b.FlatAppearance.BorderColor = $IanitorTheme.Amber
        if ($null -eq $IconColor) { $IconColor = $IanitorTheme.Slate }
    }
    if ($Icon) { $b.Image = New-EfIcon $Icon 16 $IconColor; $b.ImageAlign = 'MiddleLeft'; $b.TextImageRelation = 'ImageBeforeText' }
    $b.Padding = New-Object System.Windows.Forms.Padding(6, 0, 6, 0)
    $b.Margin = New-Object System.Windows.Forms.Padding(0, 4, 8, 4)
    return $b
}

function New-EfButtonRow {
    $f = New-Object System.Windows.Forms.FlowLayoutPanel
    $f.FlowDirection = 'LeftToRight'; $f.WrapContents = $true; $f.AutoSize = $true; $f.AutoSizeMode = 'GrowAndShrink'
    $f.BackColor = $IanitorTheme.SlateRise; $f.Margin = New-Object System.Windows.Forms.Padding(0, 4, 0, 2)
    $f.MaximumSize = New-Object System.Drawing.Size(((Get-EfBandWidth) - 28), 0)
    return $f
}

function New-EfBand {
    param([string]$Title, [string]$Icon)
    $c = New-Object System.Windows.Forms.FlowLayoutPanel
    $c.FlowDirection = 'TopDown'; $c.WrapContents = $false; $c.AutoSize = $true; $c.AutoSizeMode = 'GrowAndShrink'
    $c.BackColor = $IanitorTheme.SlateRise; $c.Padding = New-Object System.Windows.Forms.Padding(14, 8, 12, 10)
    $c.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 10)
    $c.MinimumSize = New-Object System.Drawing.Size((Get-EfBandWidth), 0)
    $c.Add_Paint({ param($s, $e) $b = New-Object System.Drawing.SolidBrush($IanitorTheme.Amber); $e.Graphics.FillRectangle($b, 0, 0, 3, $s.Height); $b.Dispose() })
    $c.Controls.Add((New-EfRow -Icon $Icon -Text $Title -Bold -Color $IanitorTheme.WhiteWarm -IconColor $IanitorTheme.Amber))
    return $c
}

function New-EfDoubleBuffered($Ctl) {
    try { [System.Windows.Forms.Control].GetProperty('DoubleBuffered', [System.Reflection.BindingFlags]'Instance, NonPublic').SetValue($Ctl, $true, $null) } catch { }
}

function Format-EfDuration([double]$Sec) {
    $s = [int][Math]::Max(0, $Sec)
    if ($s -lt 60) { return ([string]$s + ' s') }
    if ($s -lt 3600) { return ([string][int][Math]::Floor($s / 60) + ' min ' + [string]($s % 60) + ' s') }
    return ([string][int][Math]::Floor($s / 3600) + ' h ' + [string][int][Math]::Floor(($s % 3600) / 60) + ' min')
}

# ---------------------------------------------------------------------------
# State
# ---------------------------------------------------------------------------

$script:Ef = @{ Disks = @(); Old = $null; New = $null; Step = 'pick'; Resume = $null; Fresh = $false; Code = ''; Typed = ''
                Count = 10; Job = $null; Status = $null; Proc = $null; JobStart = $null; Note = ''; NoteBad = $false
                Blocks = @(); Domain = @(); MapRead = [DateTime]::MinValue; CloseAsked = $false }
$script:Live = $null
$script:LiveTick = 0
$script:Muted = $false

function Get-EfRoot {
    # where copy folders live: the stick's \ianitorpe\copies (517A); test disks keep theirs in the work folder
    if ($FakeJson) { return (Join-Path (Split-Path -Parent $FakeJson) 'copies') }
    return (Get-EffigiCopiesRoot)
}

function Get-EfConfirmCode($Disk) {
    # 516A, Footgun's rule (137C): the last 6 characters of a real serial; else a made-up code shown on the screen
    $s = ([string]$Disk.Serial -replace '[^A-Za-z0-9]', '').ToUpper()
    if (Get-EfSerialOk $Disk.Serial) { return @{ Code = $s.Substring($s.Length - 6); FromSerial = $true } }
    $abc = 'ACDEFHJKLMNPRTUVWXY3479'; $r = New-Object System.Random
    return @{ Code = (-join (1..6 | ForEach-Object { $abc[$r.Next($abc.Length)] })); FromSerial = $false }
}

function Get-EfDiskId($D) { return (ConvertTo-IanitorDiskId -Style ([string]$D.Style) -Guid ([string]$D.DiskGuid) -Signature $D.Signature) }

function Get-EfNewChoices {
    # every disk, with why it cannot be the To disk ('' = it can); the From disk stays in the list, marked (Erlend 4 Dec)
    $out = @()
    foreach ($d in $script:Ef.Disks) {
        if ($script:Ef.Old -and $d.Number -eq $script:Ef.Old.Number) { $out += @{ Disk = $d; Why = 'This is the From disk.' }; continue }
        $why = ''
        # only the first reason (Erlend 4 Dec: the stick says it is the stick, not also that it is too small)
        if ($script:Ef.Old) { $why = [string](@(Test-EffigiNewDisk -Old $script:Ef.Old -New $d) + @(''))[0] } else { $why = [string](@($d.Refuse) + @(''))[0] }
        $out += @{ Disk = $d; Why = $why }
    }
    return $out
}

function Update-EfDisks {
    $script:Ef.Disks = @(Get-EffigiDisks -FakeJson $FakeJson)
    $keepOld = $(if ($script:Ef.Old) { $script:Ef.Old.Number } else { $OldDisk })
    $keepNew = $(if ($script:Ef.New) { $script:Ef.New.Number } else { $NewDisk })
    $script:Ef.Old = @($script:Ef.Disks | Where-Object { $_.Number -eq $keepOld })[0]
    $script:Ef.New = $null
    Set-EfChoices $keepNew
}

function Set-EfChoices([int]$KeepNew = -1) {
    # the To disk list for the chosen From disk; the To disk is kept when it is still in the list
    $script:NewChoices = @(Get-EfNewChoices)
    $script:Ef.New = $null
    foreach ($c in $script:NewChoices) { if ($c.Disk.Number -eq $KeepNew) { $script:Ef.New = $c.Disk } }
    Update-EfResume
}

function Update-EfResume {
    # 517A + VM run 1: the copy folder of this pair, if any; the band says "going on from <date>" with Start fresh
    $script:Ef.Resume = $null; $script:Ef.Fresh = $false
    if (-not $script:Ef.Old -or -not $script:Ef.New) { return }
    try { $f = Find-EffigiCopyFolder -Root (Get-EfRoot) -Old $script:Ef.Old -New $script:Ef.New; if ($f) { $script:Ef.Resume = Get-EffigiCopyInfo $f } } catch { }
}

# ---------------------------------------------------------------------------
# The two disk cards at the top (511B: both always on screen)
# ---------------------------------------------------------------------------

function Get-EfBarColor($Part) {
    switch ([string]$Part.Kind) {
        'efi' { return $IanitorTheme.Info }
        'msr' { return $IanitorTheme.Line }
        'recovery' { return $IanitorTheme.Gold }
        default { if ($Part.IsNtfs) { return $IanitorTheme.Amber } else { return $IanitorTheme.LineSoft } }
    }
}

function Get-EfPartShort($Part) {
    $k = @{ efi = 'EFI'; msr = 'MSR'; recovery = 'Recovery'; data = ''; extended = 'Extended'; dynamic = 'Dynamic'; other = '' }[[string]$Part.Kind]
    $n = ([string]$Part.Name).Trim(); $fs = [string]$Part.Fs
    $t = $(if ($k) { $k } elseif ($n -and $n -notmatch '^Basic data') { $n } else { 'Data' })
    if ($fs -and $fs -ne $k -and -not ($k -and $fs -like ($k + '*'))) { $t += (' ' + $fs) }
    return ($t + '  ' + (Format-EfSize $Part.Size))
}

function Invoke-EfBarPaint($Ctl, $G, $Disk, [bool]$IsOld, [bool]$Off = $false) {
    # the disk as a bar: partitions by place and size; on the From disk the copy drawn over it (525A): copied green,
    # unreadable red, still to copy grey; parts not copied (free NTFS space, gaps) stay as they are. -Off: greyed.
    $w = $Ctl.ClientSize.Width; $h = $Ctl.ClientSize.Height
    $bg = New-Object System.Drawing.SolidBrush($IanitorTheme.SlateDark); $G.FillRectangle($bg, 0, 0, $w, $h); $bg.Dispose()
    if (-not $Disk -or [long]$Disk.Size -le 0) { return }
    $scale = [double]$w / [double]$Disk.Size
    $font = New-Object System.Drawing.Font('Calibri', 9)
    if (-not @($Disk.Partitions).Count) {
        [System.Windows.Forms.TextRenderer]::DrawText($G, $(if ($Disk.TableNote) { 'No partitions that can be read' } else { 'Empty' }), $font, (New-Object System.Drawing.Rectangle(4, 0, ($w - 8), $h)), $IanitorTheme.TextDim, ([System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, EndEllipsis, SingleLine'))
    }
    foreach ($p in @($Disk.Partitions)) {
        $x = [int]([double]$p.Offset * $scale); $pw = [Math]::Max(2, [int]([double]$p.Size * $scale))
        $c = $(if ($Off) { $IanitorTheme.TextFaint } else { Get-EfBarColor $p })
        $br = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(70, $c.R, $c.G, $c.B)); $G.FillRectangle($br, $x, 0, $pw, $h); $br.Dispose()
        $pen = New-Object System.Drawing.Pen($c, 1); $G.DrawRectangle($pen, $x, 0, [Math]::Max(1, $pw - 1), $h - 1); $pen.Dispose()
        if ($pw -gt 50) {
            $r = New-Object System.Drawing.Rectangle(($x + 3), 0, ($pw - 6), ($h - 8))
            [System.Windows.Forms.TextRenderer]::DrawText($G, (Get-EfPartShort $p), $font, $r, $(if ($Off) { $IanitorTheme.TextFaint } else { $IanitorTheme.Text }), ([System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, EndEllipsis, SingleLine'))
        }
    }
    if ($IsOld -and @($script:Ef.Domain).Count) {
        # the copy strip along the bottom of the bar
        $sy = $h - 7
        $todo = New-Object System.Drawing.SolidBrush($IanitorTheme.TextFaint); $good = New-Object System.Drawing.SolidBrush($IanitorTheme.Good); $bad = New-Object System.Drawing.SolidBrush($IanitorTheme.Bad)
        foreach ($d in $script:Ef.Domain) { $G.FillRectangle($todo, [int]([double]$d[0] * $scale), $sy, [Math]::Max(1, [int]([double]$d[1] * $scale)), 6) }
        foreach ($b in $script:Ef.Blocks) {
            $br = $null; if ($b[2] -eq '+') { $br = $good } elseif ($b[2] -eq '-' -or $b[2] -eq '/' -or $b[2] -eq '*') { $br = $bad }
            if (-not $br) { continue }
            foreach ($d in $script:Ef.Domain) {
                $a = [Math]::Max([long]$b[0], [long]$d[0]); $z = [Math]::Min([long]$b[0] + [long]$b[1], [long]$d[0] + [long]$d[1])
                if ($z -gt $a) { $G.FillRectangle($br, [int]([double]$a * $scale), $sy, [Math]::Max(1, [int]([double]($z - $a) * $scale)), 6) }
            }
        }
        $todo.Dispose(); $good.Dispose(); $bad.Dispose()
    }
    $font.Dispose()
}

function Get-EfAccent([bool]$IsOld) {
    # Erlend 4 Dec 2026: the logo's colours. From disk = amber, To disk = teal.
    if ($IsOld) { return $IanitorTheme.Amber }
    return $script:EfTeal
}

function New-EfColumnHead([bool]$IsOld) {
    # the heading over a column of disk cards: the kind of disk in its own colour, and what happens to it
    $p = New-Object System.Windows.Forms.Panel; $p.Height = 26; $p.BackColor = $IanitorTheme.Slate
    $p.Tag = $IsOld
    $p.Add_Paint({ param($s, $e) $b = New-Object System.Drawing.SolidBrush((Get-EfAccent ([bool]$s.Tag))); $e.Graphics.FillRectangle($b, 0, 4, 4, 18); $b.Dispose() })
    $t = New-IanitorLabel -Text $(if ($IsOld) { 'From disk' } else { 'To disk' }) -Heading
    $t.ForeColor = (Get-EfAccent $IsOld); $t.Location = New-Object System.Drawing.Point(12, 2); $p.Controls.Add($t)
    $d = New-IanitorLabel -Text $(if ($IsOld) { 'only read, never changed' } else { 'everything on it will be erased' }) -Dim
    $p.Controls.Add($d)
    $p.Add_Layout({ param($s, $e) $s.Controls[1].Location = New-Object System.Drawing.Point(($s.Controls[0].Right + 8), 6) })
    return $p
}

function New-EfPickCard($Disk, [bool]$IsOld, [string]$Why, [bool]$Chosen, [int]$W, [bool]$Live) {
    # one disk as a card (511B side by side, Erlend 4 Dec): its kind, number, model, size; its partitions as a bar;
    # its size, sectors, ID and serial; why it cannot be used, in red. A click anywhere on a usable card picks it.
    $off = [bool]$Why
    $accent = Get-EfAccent $IsOld
    $tag = @{ Disk = $Disk; IsOld = $IsOld; Off = $off; Chosen = $Chosen; Accent = $accent }
    $c = New-Object System.Windows.Forms.Panel; $c.Width = $W; $c.Tag = $tag
    $c.BackColor = $(if ($Chosen) { $IanitorTheme.SlateSel } else { $IanitorTheme.SlateRise })
    $c.Add_Paint({
        param($s, $e)
        $t = $s.Tag
        # the edge (Erlend 4 Dec): chosen = the column's colour, cannot be chosen = red, otherwise a plain line
        $col = $(if ($t.Chosen) { $t.Accent } elseif ($t.Off) { $IanitorTheme.Bad } else { $IanitorTheme.Line })
        $b = New-Object System.Drawing.SolidBrush($col); $e.Graphics.FillRectangle($b, 0, 0, $(if ($t.Chosen -or $t.Off) { 5 } else { 3 }), $s.Height); $b.Dispose()
        if ($t.Chosen) { $pen = New-Object System.Drawing.Pen($t.Accent, 1); $e.Graphics.DrawRectangle($pen, 0, 0, ($s.Width - 1), ($s.Height - 1)); $pen.Dispose() }
    })
    $kind = Get-IanitorDiskKind -Bus ([string]$Disk.Bus) -Media ([string]$Disk.Media)
    # the kind as a text badge: HDD, SSD, NVMe, USB, SD, VHD (Erlend 4 Dec)
    $pic = New-Object System.Windows.Forms.Panel; $pic.Size = New-Object System.Drawing.Size(52, 22); $pic.Location = New-Object System.Drawing.Point(14, 8)
    $pic.BackColor = [System.Drawing.Color]::Transparent
    $pic.Tag = @{ Badge = $kind.Badge; Color = $(if ($off) { $IanitorTheme.TextFaint } else { $accent }) }
    $pic.Add_Paint({ param($s, $e) Invoke-IanitorDiskBadge -G $e.Graphics -Text $s.Tag.Badge -X 1 -Y 1 -W 50 -H 20 -Color $s.Tag.Color })
    $c.Controls.Add($pic)
    $title = New-IanitorLabel -Text ('Disk ' + $Disk.Number + '   ' + ([string]$Disk.Model).Trim() + '   ' + (Format-EfSize $Disk.Size)) -Heading
    $title.ForeColor = $(if ($off) { $IanitorTheme.TextOff } else { $IanitorTheme.Text })
    $title.AutoSize = $true; $title.MaximumSize = New-Object System.Drawing.Size(($W - 90), 0); $title.Location = New-Object System.Drawing.Point(74, 8)
    $c.Controls.Add($title)
    $y = [Math]::Max(34, $title.Bottom + 2)
    $kl = New-IanitorLabel -Text $kind.Label -Dim; $kl.Location = New-Object System.Drawing.Point(74, $y); $c.Controls.Add($kl)
    $y = $kl.Bottom + 6
    $bar = New-Object System.Windows.Forms.Panel; $bar.Location = New-Object System.Drawing.Point(14, $y); $bar.Size = New-Object System.Drawing.Size(($W - 28), 28)
    New-EfDoubleBuffered $bar; $bar.Tag = $tag
    $bar.Add_Paint({ param($s, $e) $t = $s.Tag; Invoke-EfBarPaint $s $e.Graphics $t.Disk ($t.IsOld -and $t.Chosen) $t.Off })
    $c.Controls.Add($bar)
    if ($IsOld -and $Chosen) { $script:OldBar = $bar }
    $y = $bar.Bottom + 6
    $lines = @((Get-EfDiskId $Disk).Short + ', ' + $Disk.SectorSize + '-byte sectors' + $(if ($Disk.SerialOk) { ', serial ' + $Disk.Serial } else { ', no usable serial' }))
    if (-not $off) {
        if ($Disk.TableNote) { $lines += $Disk.TableNote }
        elseif (-not $IsOld -and @($Disk.Partitions).Count) { $lines += $(if (@($Disk.Partitions).Count -eq 1) { 'It holds 1 partition now; the copy replaces it.' } else { 'It holds ' + @($Disk.Partitions).Count + ' partitions now; the copy replaces them.' }) }
    }
    $info = New-IanitorLabel -Text ($lines -join "`r`n") -Dim
    $info.AutoSize = $true; $info.MaximumSize = New-Object System.Drawing.Size(($W - 28), 0); $info.Location = New-Object System.Drawing.Point(14, $y)
    $c.Controls.Add($info); $y = $info.Bottom + 2
    if ($off) {
        $wl = New-IanitorLabel -Text $Why; $wl.ForeColor = $IanitorTheme.Bad
        $wl.AutoSize = $true; $wl.MaximumSize = New-Object System.Drawing.Size(($W - 28), 0); $wl.Location = New-Object System.Drawing.Point(14, $y)
        $c.Controls.Add($wl); $y = $wl.Bottom + 2
    }
    $c.Height = $y + 10
    if ($Live -and -not $off) {
        $c.Cursor = [System.Windows.Forms.Cursors]::Hand
        $pick = { param($s, $e) $script:PendingPick = $script:CardTags[[int]$s.Name]; [void]$script:Form.BeginInvoke([System.Windows.Forms.MethodInvoker] { Select-EfPick $script:PendingPick }) }
        [void]$script:CardTags.Add($tag); $n = [string]($script:CardTags.Count - 1)
        foreach ($x in @($c) + @($c.Controls)) { $x.Name = $n; $x.Cursor = [System.Windows.Forms.Cursors]::Hand; $x.Add_Click($pick) }
    }
    return $c
}

function Invoke-EfArrowPaint($Ctl, $G) {
    # one thick arrow pointing from the From column to the To column, amber fading into teal, with "copies to" under it
    $G.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $w = [single]$Ctl.Width; if ($w -lt 30) { return }
    $cy = [single]([Math]::Min(([Math]::Max(60, $Ctl.Height / 2)), 150))
    $x0 = [single]6; $x1 = [single]($w - 6); $hl = [single]([Math]::Min(26, $w * 0.45)); $sh = [single]9; $hh = [single]22
    $pts = [System.Drawing.PointF[]]@(
        (New-Object System.Drawing.PointF($x0, ($cy - $sh))), (New-Object System.Drawing.PointF(($x1 - $hl), ($cy - $sh))),
        (New-Object System.Drawing.PointF(($x1 - $hl), ($cy - $hh))), (New-Object System.Drawing.PointF($x1, $cy)),
        (New-Object System.Drawing.PointF(($x1 - $hl), ($cy + $hh))), (New-Object System.Drawing.PointF(($x1 - $hl), ($cy + $sh))),
        (New-Object System.Drawing.PointF($x0, ($cy + $sh))))
    # amber: it is the From disk's data that moves (Erlend 4 Dec)
    $b = New-Object System.Drawing.SolidBrush($IanitorTheme.Amber)
    $G.FillPolygon($b, $pts); $b.Dispose()
    $f = New-Object System.Drawing.Font('Segoe UI', 8.5); $tb = New-Object System.Drawing.SolidBrush($IanitorTheme.TextDim)
    $sf = New-Object System.Drawing.StringFormat; $sf.Alignment = [System.Drawing.StringAlignment]::Center
    $G.DrawString('copies to', $f, $tb, (New-Object System.Drawing.RectangleF(0, ($cy + $hh + 4), $w, 20)), $sf)
    $f.Dispose(); $tb.Dispose(); $sf.Dispose()
}

function Select-EfPick($T) {
    if (-not $T -or $script:Ef.Step -ne 'pick') { return }
    if ($T.IsOld) {
        $keep = $(if ($script:Ef.New -and $script:Ef.New.Number -ne $T.Disk.Number) { $script:Ef.New.Number } else { -1 })
        $script:Ef.Old = $T.Disk
        Set-EfChoices $keep
    } else {
        $script:Ef.New = $T.Disk
        Update-EfResume
    }
    Show-EfAll
}

function Update-EfLists {
    # both columns rebuilt from the disks (on a pick, a step change or a resize; never on a timer tick). While picking,
    # every disk shows; from the confirm step on, only the two chosen ones, so the copy's bar is easy to follow.
    $script:OldBar = $null; $script:CardTags = New-Object System.Collections.ArrayList
    $live = ($script:Ef.Step -eq 'pick')
    # the arrow and its gap only from the confirm step on, when just the two chosen disks show (Erlend 4 Dec)
    $gap = $(if ($live) { 14 } else { 76 })
    $w = $script:Page.Root.ClientSize.Width - 36; $cw = [int](($w - $gap) / 2)
    $x0 = 18; $x1 = 18 + $cw + $gap; $top = 80
    $script:FromHead.Location = New-Object System.Drawing.Point($x0, $top); $script:FromHead.Width = $cw
    $script:ToHead.Location = New-Object System.Drawing.Point($x1, $top); $script:ToHead.Width = $cw
    $script:FromHead.PerformLayout(); $script:ToHead.PerformLayout()
    $bottom = $top + 32
    foreach ($col in @(@($script:FromList, $true, $x0), @($script:ToList, $false, $x1))) {
        $list = $col[0]; $isOld = $col[1]
        $list.SuspendLayout()
        while ($list.Controls.Count) { $k = $list.Controls[0]; $list.Controls.Remove($k); $k.Dispose() }
        $items = @()
        if ($isOld) {
            if ($live) { foreach ($d in $script:Ef.Disks) { $items += , @($d, [string](@(Test-EffigiOldDisk $d) + @(''))[0]) } }
            elseif ($script:Ef.Old) { $items += , @($script:Ef.Old, '') }
        } else {
            if ($live) { foreach ($ch in $script:NewChoices) { $items += , @($ch.Disk, [string]$ch.Why) } }
            elseif ($script:Ef.New) { $items += , @($script:Ef.New, '') }
        }
        # disks that cannot be picked are not cards; one dim list under the column names them and why (Erlend 4 Dec, A)
        $offItems = @($items | Where-Object { $_[1] }); $items = @($items | Where-Object { -not $_[1] })
        $y = 0
        if (-not $items.Count) {
            $msg = $(if ($isOld -and -not $offItems.Count) { 'No disk found. Plug one in and press Look again.' } elseif ($isOld) { 'No disk can be copied from.' } elseif ($script:Ef.Disks.Count -le 1) { 'Only one disk was found. Plug in the disk to copy to, then press Look again.' } else { 'No disk left to copy to. Plug one in and press Look again.' })
            $l = New-IanitorLabel -Text $msg -Dim; $l.AutoSize = $true; $l.MaximumSize = New-Object System.Drawing.Size($cw, 0); $l.Location = New-Object System.Drawing.Point(4, 4)
            $list.Controls.Add($l); $y = $l.Bottom + 8
        }
        foreach ($it in $items) {
            $d = $it[0]
            $chosen = $(if ($isOld) { [bool]($script:Ef.Old -and $script:Ef.Old.Number -eq $d.Number) } else { [bool]($script:Ef.New -and $script:Ef.New.Number -eq $d.Number) })
            $card = New-EfPickCard -Disk $d -IsOld $isOld -Why $it[1] -Chosen $chosen -W $cw -Live $live
            $card.Location = New-Object System.Drawing.Point(0, $y); $list.Controls.Add($card); $y += $card.Height + 8
        }
        if ($offItems.Count) {
            $txt = 'Cannot be used:' + "`r`n" + ((@($offItems | ForEach-Object { 'Disk ' + $_[0].Number + '  ' + ([string]$_[0].Model).Trim() + ' (' + (Format-EfSize $_[0].Size) + '): ' + $_[1] })) -join "`r`n")
            $l = New-IanitorLabel -Text $txt -Dim; $l.AutoSize = $true; $l.MaximumSize = New-Object System.Drawing.Size(($cw - 8), 0); $l.Location = New-Object System.Drawing.Point(4, ($y + 2))
            $list.Controls.Add($l); $y = $l.Bottom + 8
        }
        $list.Location = New-Object System.Drawing.Point($col[2], ($top + 32)); $list.Size = New-Object System.Drawing.Size($cw, [Math]::Max(1, $y))
        $list.ResumeLayout()
        $bottom = [Math]::Max($bottom, $top + 32 + $y)
    }
    $script:Arrow.Location = New-Object System.Drawing.Point(($x0 + $cw + 4), $top); $script:Arrow.Size = New-Object System.Drawing.Size(($gap - 8), [Math]::Max(80, $bottom - $top))
    $script:Arrow.Visible = (-not $live); $script:Arrow.Invalidate()
    $script:Band.Location = New-Object System.Drawing.Point(18, ($bottom + 6))
}

function Update-EfTopLayout { Update-EfLists }

function Update-EfTop {
    Update-EfLists
    $script:Again.Enabled = ($script:Ef.Step -eq 'pick')
}

# ---------------------------------------------------------------------------
# The band (one card below the disks; rebuilt when the step changes, never on a timer tick)
# ---------------------------------------------------------------------------

function Get-EfPlanPreview {
    # what will be copied, from the partition table alone (the old disk is not read before Go; the used space is read
    # once when the copy starts, 513B): 527A order
    $o = $script:Ef.Old; $n = $script:Ef.New
    $rows = @()
    $parts = @(@($o.Partitions) | Sort-Object Offset)
    if (-not $parts.Count) { return @('The From disk has no partition table that can be read: the whole disk is copied, ' + (Format-EfSize $o.Size) + '.') }
    $win = @($parts | Where-Object { $_.Kind -eq 'data' -and $_.IsNtfs } | Sort-Object Size -Descending)
    $order = @(); if ($win.Count) { $order += $win[0] }
    $order += @($parts | Where-Object { $_.Kind -eq 'efi' }); $order += @($parts | Where-Object { $_.Kind -eq 'recovery' })
    $order += @($parts | Where-Object { $order -notcontains $_ })
    $last = $parts[$parts.Count - 1]
    $moves = ($o.Style -eq 'GPT' -and $last.Kind -eq 'recovery' -and [long]$n.Size -gt [long]$o.Size -and $parts.Count -gt 1)
    $i = 0
    foreach ($p in $order) {
        $i++
        $what = $(if ($p.IsNtfs) { 'NTFS: only the used space' } elseif ($p.Kind -eq 'msr') { 'copied whole' } elseif ($p.Fs) { $p.Fs + ': copied whole' } else { 'copied whole' })
        if ($moves -and $p.Index -eq $last.Index) { $what += ', to the end of the To disk' }
        $rows += ([string]$i + '. ' + (Get-EfPartLabel $p) + ', ' + (Format-EfSize $p.Size) + ': ' + $what)
    }
    return $rows
}

function Show-EfBand {
    $script:Live = $null
    $band = $script:Band
    $band.SuspendLayout()
    try {
        while ($band.Controls.Count) { $x = $band.Controls[0]; $band.Controls.Remove($x); $x.Dispose() }
        $o = $script:Ef.Old; $n = $script:Ef.New; $W = (Get-EfBandWidth) - 28
        $step = $script:Ef.Step
        switch ($step) {
            'pick' {
                $c = New-EfBand 'What will be copied' 'copy'
                if (-not $o -or -not $n) {
                    $c.Controls.Add((New-EfRow -Icon 'info' -Text 'Pick the From disk on the left and the To disk on the right. Both stay on screen the whole time.' -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W))
                } else {
                    $why = @(Test-EffigiOldDisk $o) + @(Test-EffigiNewDisk -Old $o -New $n)
                    if ($why.Count) {
                        foreach ($y in $why) { $c.Controls.Add((New-EfRow -Icon 'bad' -Text $y -Color $IanitorTheme.Bad -Width $W)) }
                    } else {
                        foreach ($r in (Get-EfPlanPreview)) { $c.Controls.Add((New-EfRow -Icon '' -Text $r -Width $W)) }
                        $c.Controls.Add((New-EfRow -Icon 'info' -Text 'Afterwards: a new disk ID (so Windows does not hide the copy), the Windows partition made bigger, start files written, and a list of any damaged files.' -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W))
                        $rs = $script:Ef.Resume
                        if ($rs -and -not $script:Ef.Fresh) {
                            $when = $(if ($rs.Made) { $rs.Made.ToString('d MMM yyyy HH:mm', [System.Globalization.CultureInfo]::InvariantCulture) } else { 'an earlier date' })
                            if ($rs.Done) { $t = 'You copied these two disks before (started ' + $when + '): ' + (Format-EfSize $rs.Rescued) + ' copied, ' + (Format-EfSize $rs.Bad) + ' unreadable. The copy will now only finish the last steps. To copy everything again, press Start fresh. Its copy folder: ' + $rs.Folder }
                            else {
                                $whenAt = $(if ($rs.Made) { $rs.Made.ToString('d MMM yyyy', [System.Globalization.CultureInfo]::InvariantCulture) + ' at ' + $rs.Made.ToString('HH:mm', [System.Globalization.CultureInfo]::InvariantCulture) } else { 'an earlier date' })
                                $t = 'A copy of these two disks was started on ' + $whenAt + ' and is ' + $rs.Pct + '% done (' + (Format-EfSize $rs.Rescued) + ' copied, ' + (Format-EfSize $rs.Bad) + ' unreadable). It will go on from there. Not the same disks? Press Start fresh. Its copy folder: ' + $rs.Folder
                            }
                            $c.Controls.Add((New-EfRow -Icon 'warn' -Text $t -Color $IanitorTheme.Warn -Width $W))
                        } elseif ($rs -and $script:Ef.Fresh) {
                            $c.Controls.Add((New-EfRow -Icon 'fresh' -Text 'Starting fresh: a new folder is used. The old progress stays on the stick.' -Width $W))
                        }
                    }
                }
                $br = New-EfButtonRow
                $nx = New-EfButton 'Next: check and confirm' 'next' -Primary
                $nx.Enabled = ($o -and $n -and -not (@(Test-EffigiOldDisk $o) + @(Test-EffigiNewDisk -Old $o -New $n)).Count)
                $nx.Add_Click({ $cc = Get-EfConfirmCode $script:Ef.New; $script:Ef.Code = $cc.Code; $script:Ef.CodeFromSerial = $cc.FromSerial; $script:Ef.Typed = ''; $script:Ef.Step = 'confirm'; Show-EfAll })
                $br.Controls.Add($nx)
                if ($script:Ef.Resume) {
                    if ($script:Ef.Fresh) { $b = New-EfButton 'Go on from the earlier copy' 'back'; $b.Add_Click({ $script:Ef.Fresh = $false; Show-EfAll }) }
                    else { $b = New-EfButton 'Start fresh' 'fresh'; $b.Add_Click({ $script:Ef.Fresh = $true; Show-EfAll }) }
                    $br.Controls.Add($b)
                }
                $c.Controls.Add($br)
                $band.Controls.Add($c)
            }
            'confirm' {
                $c = New-EfBand 'Confirm the To disk' 'key'
                $c.Controls.Add((New-EfRow -Icon 'warn' -Text ('Everything on disk ' + $n.Number + ' (' + $n.Model + ', ' + (Format-EfSize $n.Size) + ', ' + (Get-EfDiskId $n).Short + ') will be erased and overwritten with a copy of disk ' + $o.Number + '. This cannot be undone. Disk ' + $o.Number + ' itself is not changed.') -Color $IanitorTheme.Warn -Width $W))
                $how = $(if ($script:Ef.CodeFromSerial) { 'Type the last 6 characters of the To disk''s serial number: ' } else { 'This disk has no usable serial number. Type this code: ' })
                $c.Controls.Add((New-EfRow -Icon 'key' -Text ($how + $script:Ef.Code) -Bold -Width $W))
                $br = New-EfButtonRow
                $tb = New-Object System.Windows.Forms.TextBox; $tb.Width = 140; $tb.CharacterCasing = 'Upper'; $tb.MaxLength = 6
                $tb.BackColor = $IanitorTheme.SlateDark; $tb.ForeColor = $IanitorTheme.Text; $tb.Font = $IanitorTheme.MonoFont; $tb.BorderStyle = 'FixedSingle'
                $tb.Margin = New-Object System.Windows.Forms.Padding(0, 7, 8, 4); $tb.Text = $script:Ef.Typed
                $go = New-EfButton 'Copy' 'go' -Primary; $go.Enabled = ($script:Ef.Typed -eq $script:Ef.Code)
                $tb.Tag = $go
                $tb.Add_TextChanged({ param($s, $e) $script:Ef.Typed = $s.Text; $s.Tag.Enabled = ($s.Text -eq $script:Ef.Code) })
                $go.Add_Click({ $script:Ef.Count = 10; $script:Ef.Step = 'countdown'; Show-EfAll; $script:CountTimer.Start() })
                $bk = New-EfButton 'Back' 'back'; $bk.Add_Click({ $script:Ef.Step = 'pick'; Show-EfAll })
                $br.Controls.Add($tb); $br.Controls.Add($go); $br.Controls.Add($bk)
                $c.Controls.Add($br)
                $band.Controls.Add($c)
                $script:FocusMe = $tb
            }
            'countdown' {
                $c = New-EfBand 'Starting the copy' 'clock'
                $row = New-EfRow -Icon 'clock' -Text ' ' -Bold -Width $W; $c.Controls.Add($row)
                $c.Controls.Add((New-EfRow -Icon '' -Text ('Disk ' + $o.Number + ' (' + $o.Model + ') onto disk ' + $n.Number + ' (' + $n.Model + '). Press Stop if this is wrong; nothing has been written yet.') -Color $IanitorTheme.TextDim -Width $W))
                $br = New-EfButtonRow
                $st = New-EfButton 'Stop' 'stop' -IconColor $IanitorTheme.Bad -Height 40; $st.Add_Click({ $script:CountTimer.Stop(); $script:Ef.Step = 'pick'; Show-EfAll })
                $br.Controls.Add($st); $c.Controls.Add($br)
                $band.Controls.Add($c)
                $script:Live = @{ Count = $row }
                Update-EfLive
            }
            'copying' {
                $c = New-EfBand 'Copying' 'copy'
                $bw = [Math]::Min(620, $W - 26)
                $pb = New-Object System.Windows.Forms.Panel; $pb.Size = New-Object System.Drawing.Size($bw, 12); $pb.BackColor = $IanitorTheme.SlateDark
                $pb.Margin = New-Object System.Windows.Forms.Padding(26, 6, 0, 4); New-EfDoubleBuffered $pb
                $pb.Add_Paint({
                    param($s, $e)
                    $lv = $script:Live; if (-not $lv) { return }
                    $br = New-Object System.Drawing.SolidBrush($IanitorTheme.Amber)
                    if ($lv.Frac -lt 0) { $bl = [int]($s.Width / 5); $x = (($script:LiveTick * [int]($s.Width / 12)) % ($s.Width + $bl)) - $bl; $e.Graphics.FillRectangle($br, $x, 0, $bl, $s.Height) }
                    else { $e.Graphics.FillRectangle($br, 0, 0, [int]($s.Width * [Math]::Min(1.0, $lv.Frac)), $s.Height) }
                    $br.Dispose()
                })
                $c.Controls.Add($pb)
                $main = New-EfRow -Icon 'copy' -Text ' ' -Width $W; $c.Controls.Add($main)
                $amt = New-EfRow -Icon 'disk' -Text ' ' -Width $W; $c.Controls.Add($amt)
                $time = New-EfRow -Icon 'clock' -Text ' ' -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W; $c.Controls.Add($time)
                $c.Controls.Add((New-EfRow -Icon 'info' -Text 'The bar on the From disk shows the copy: green copied, red unreadable, grey still to do. While copying, the To disk is hidden from Windows (set offline). It comes back when the copy is finished.' -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W))
                $br = New-EfButtonRow
                $st = New-EfButton 'Stop and keep what is copied' 'stop' -IconColor $IanitorTheme.Bad; $st.Add_Click({ Stop-EfJob })
                $br.Controls.Add($st); $c.Controls.Add($br)
                $band.Controls.Add($c)
                $script:Live = @{ Bar = $pb; Main = $main; Amount = $amt; Time = $time; Frac = -1.0 }
                Update-EfLive
            }
            default {
                # quiet | stopped | done | failed: the end of a run
                $s = $script:Ef.Status
                $title = @{ quiet = 'The From disk stopped answering'; stopped = 'Stopped'; done = 'The copy is ready'; failed = 'The copy did not finish' }[$step]
                $icon = @{ quiet = 'snow'; stopped = 'stop'; done = 'ok'; failed = 'bad' }[$step]
                $c = New-EfBand $title $icon
                $col = @{ quiet = $IanitorTheme.Warn; stopped = $IanitorTheme.Text; done = $IanitorTheme.Good; failed = $IanitorTheme.Bad }[$step]
                if ($s -and $s.Message) { $c.Controls.Add((New-EfRow -Icon '' -Text ([string]$s.Message) -Color $col -Width $W)) }
                if ($step -eq 'quiet') { $c.Controls.Add((New-EfRow -Icon 'snow' -Text 'The From disk has stopped answering. Let it rest for a while, plug it in again, then press Go on. What was already copied is kept.' -Width $W)) }
                foreach ($x in @($(if ($s) { $s.Steps } else { @() }))) {
                    if (-not $x) { continue }
                    $ok = [bool]$x.Ok
                    $c.Controls.Add((New-EfRow -Icon $(if ($ok) { 'ok' } else { 'bad' }) -Text ([string]$x.Step + $(if (([string]$x.Step).EndsWith(':')) { ' ' } else { ': ' }) + [string]$x.Message) -Color $(if ($ok) { $IanitorTheme.Text } else { $IanitorTheme.Bad }) -IconColor $(if ($ok) { $IanitorTheme.Good } else { $IanitorTheme.Bad }) -Width $W))
                }
                $folder = $(if ($s -and $s.Folder) { [string]$s.Folder } else { '' })
                if ($folder) { $c.Controls.Add((New-EfRow -Icon 'folder' -Text ('Copy folder (progress, log, partition table backups): ' + $folder) -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W)) }
                $br = New-EfButtonRow
                if ($step -in @('quiet', 'stopped')) { $b = New-EfButton 'Go on' 'go' -Primary; $b.Add_Click({ Start-EfJob }); $br.Controls.Add($b) }
                if ($folder -and (Test-Path -LiteralPath (Join-Path $folder 'unreadable-files.txt'))) { $b = New-EfButton 'Files hit by unreadable parts' 'log'; $b.Tag = (Join-Path $folder 'unreadable-files.txt'); $b.Add_Click({ param($snd, $ev) Open-EfFile $snd.Tag }); $br.Controls.Add($b) }
                if ($folder -and (Test-Path -LiteralPath (Join-Path $folder 'effigi.log'))) { $b = New-EfButton 'Open the log' 'log'; $b.Tag = (Join-Path $folder 'effigi.log'); $b.Add_Click({ param($snd, $ev) Open-EfFile $snd.Tag }); $br.Controls.Add($b) }
                $b = New-EfButton 'Pick other disks' 'back'; $b.Add_Click({ $script:Ef.Step = 'pick'; $script:Ef.Status = $null; $script:Ef.Domain = @(); $script:Ef.Blocks = @(); Update-EfDisks; Show-EfAll }); $br.Controls.Add($b)
                $c.Controls.Add($br)
                $band.Controls.Add($c)
            }
        }
        if ($script:Ef.Note) { $band.Controls.Add((New-EfRow -Icon $(if ($script:Ef.NoteBad) { 'warn' } else { 'info' }) -Text $script:Ef.Note -Color $(if ($script:Ef.NoteBad) { $IanitorTheme.Warn } else { $IanitorTheme.TextDim }) -Width ((Get-EfBandWidth) - 4))) }
    } finally { $band.ResumeLayout() }
}

function Show-EfAll {
    Update-EfTop
    Show-EfBand
    if ($script:FocusMe) { try { $script:FocusMe.Focus() } catch { }; $script:FocusMe = $null }
}

function Open-EfFile([string]$Path) {
    # .txt / .log open in the PE's text viewer (Dossier, df3a1a5); outside the PE in the default program
    try { Invoke-Item -LiteralPath $Path } catch { $script:Ef.Note = ('Could not open ' + $Path + ': ' + $_.Exception.Message); $script:Ef.NoteBad = $true; Show-EfBand }
}

# ---------------------------------------------------------------------------
# The live parts (text and bars only; findings 1-2 of the 3 Dec round)
# ---------------------------------------------------------------------------

function Update-EfMap {
    # the copy map for the old disk's bar, read at most once a second
    $s = $script:Ef.Status
    if (-not $s -or -not $s.Map) { return }
    if (((Get-Date) - $script:Ef.MapRead).TotalMilliseconds -lt 1000) { return }
    $script:Ef.MapRead = Get-Date
    try {
        if ($s.DomainFile -and -not @($script:Ef.Domain).Count) { $script:Ef.Domain = @((Read-EffigiMap ([string]$s.DomainFile)).Blocks | Where-Object { $_[2] -eq '+' } | ForEach-Object { , @([long]$_[0], [long]$_[1]) }) }
        $script:Ef.Blocks = @((Read-EffigiMap ([string]$s.Map)).Blocks)
    } catch { }
    if ($script:OldBar) { $script:OldBar.Invalidate() }
}

function Update-EfLive {
    $lv = $script:Live; if (-not $lv) { return }
    if ($script:Ef.Step -eq 'countdown') { Set-EfRowText $lv.Count ('The copy starts in ' + $script:Ef.Count + ' s.'); return }
    $s = $script:Ef.Status
    $ph = 'Getting ready'; $area = ''; $pct = 0; $dom = [long]0
    if ($s) { if ($s.Phase) { $ph = [string]$s.Phase }; $area = [string]$s.Area; $pct = [int]$s.Pct; $dom = [long]$s.Domain }
    $lv.Frac = $(if ($dom -gt 0) { [Math]::Max(0, [Math]::Min(100, $pct)) / 100.0 } else { -1.0 })
    $t = $ph; if ($area) { $t += (': ' + $area) }; if ($dom -gt 0) { $t += ('  (' + $pct + '%)') }
    Set-EfRowText $lv.Main $t
    if ($s -and $dom -gt 0) { Set-EfRowText $lv.Amount ((Format-EfSize $s.Rescued) + ' of ' + (Format-EfSize $dom) + ' copied, ' + (Format-EfSize $s.Bad) + ' unreadable') }
    else { Set-EfRowText $lv.Amount 'Reading what is used on the From disk (once; it is kept on the stick)' }
    $tt = 'Running'
    if ($script:Ef.JobStart) { $tt = ('Running for ' + (Format-EfDuration ((Get-Date) - $script:Ef.JobStart).TotalSeconds)) }
    if ($s -and $s.Updated) {
        $quiet = 0; try { $quiet = ((Get-Date) - [DateTime]::Parse([string]$s.Updated, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime()).TotalSeconds } catch { }
        if ($quiet -gt 60) { $tt += ('. No word from the copy for ' + (Format-EfDuration $quiet) + '; a slow area on a failing disk can take this long.') }
    }
    Set-EfRowText $lv.Time $tt
    $lv.Bar.Invalidate()
}

# ---------------------------------------------------------------------------
# The job
# ---------------------------------------------------------------------------

function Start-EfJob {
    $o = $script:Ef.Old; $n = $script:Ef.New
    if (-not $o -or -not $n) { return }
    $root = Get-EfRoot
    if (-not $root) { $script:Ef.Note = 'The Ianitor stick was not found. The copy saves its progress and logs on the stick, so it cannot start without it. Plug the stick in and press Look again.'; $script:Ef.NoteBad = $true; $script:Ef.Step = 'pick'; Show-EfAll; return }
    $stamp = (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0, 4)
    # a resumed run: the new disk as it is now (its table is the copied one) is what the worker must find
    $job = [ordered]@{
        OldNumber = $o.Number; NewNumber = $n.Number; OldIdentity = [string]$o.Identity; NewIdentity = [string]$n.Identity
        CopiesRoot = $root; Fresh = [bool]$script:Ef.Fresh; Bin = [string]$script:EfToolsBin; NtfsBin = [string]$script:EfToolsNtfs
        StatusPath = (Join-Path $script:Work ('status-' + $stamp + '.json')); StopPath = (Join-Path $script:Work ('stop-' + $stamp + '.flag'))
        Phase = 'all'; FakeJson = [string]$FakeJson
    }
    $jp = Join-Path $script:Work ('job-' + $stamp + '.json')
    ($job | ConvertTo-Json -Depth 4) | Set-Content -LiteralPath $jp -Encoding ASCII
    $script:Ef.Job = $job; $script:Ef.Status = $null; $script:Ef.Note = ''; $script:Ef.Domain = @(); $script:Ef.Blocks = @()
    $script:Ef.JobStart = Get-Date; $script:Ef.CloseAsked = $false; $script:Ef.Fresh = $false
    $script:Ef.Step = 'copying'
    $worker = Join-Path $PSScriptRoot 'IanitorEffigiWorker.ps1'
    $ps = Join-Path $PSHOME 'powershell.exe'
    $script:Ef.Proc = Start-Process -FilePath $ps -WindowStyle Hidden -PassThru -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $worker + '"'), '-Job', ('"' + $jp + '"'))
    $script:Timer.Start()
    Show-EfAll
}

function Stop-EfJob {
    if ($script:Ef.Job) { try { [System.IO.File]::WriteAllText($script:Ef.Job.StopPath, 'stop') } catch { } }
    $script:Ef.Note = 'Stopping the copy. What is already copied is kept.'; $script:Ef.NoteBad = $false
    Show-EfBand
}

function Test-EfWorkerGone {
    $p = $script:Ef.Proc
    if (-not $p) { return $false }
    try { return $p.HasExited } catch { return $false }
}

function Update-EfStatus {
    $job = $script:Ef.Job
    if (-not $job) { return }
    $script:LiveTick++
    $gone = Test-EfWorkerGone
    $s = $null
    if (Test-Path -LiteralPath $job.StatusPath) { try { $s = Get-Content -LiteralPath $job.StatusPath -Raw | ConvertFrom-Json } catch { $s = $null } }
    if ($s) { $script:Ef.Status = $s }
    Update-EfMap
    if (-not $s -or $s.State -eq 'running') {
        if (-not $gone) { Update-EfLive; return }
        $code = ''; try { $code = [string]$script:Ef.Proc.ExitCode } catch { }
        $bits = @(); if ($code) { $bits += ('error code ' + $code) }; if ($s -and $s.Phase) { $bits += ('while: ' + [string]$s.Phase) }
        $why = 'The copy stopped unexpectedly' + $(if ($bits.Count) { ' (' + ($bits -join ', ') + ')' } else { '' })
        $why += '. What was copied is kept. To go on, press Pick other disks, choose the same two disks again and press Next.'
        $s = [pscustomobject]@{ State = 'failed'; Message = $why; Folder = $(if ($s) { $s.Folder } else { '' }); Steps = @(); Map = $(if ($s) { $s.Map } else { '' }) }
        $script:Ef.Status = $s
    }
    $script:Timer.Stop()
    $script:Ef.MapRead = [DateTime]::MinValue; Update-EfMap
    $script:Ef.Step = $(if ([string]$s.State -in @('done', 'failed', 'stopped', 'quiet')) { [string]$s.State } else { 'failed' })
    $script:Ef.Job = $null; $script:Ef.Proc = $null; $script:Ef.Note = ''
    if ($script:Ef.Step -eq 'done' -and $script:Ef.New -and -not $FakeJson) {
        # the new disk read again: its bar shows the copy's partitions
        try { $nn = @(Get-EffigiDisks | Where-Object { $_.Number -eq $script:Ef.New.Number })[0]; if ($nn) { $script:Ef.New = $nn } } catch { }
    }
    Show-EfAll
}

# ---------------------------------------------------------------------------
# The window
# ---------------------------------------------------------------------------

$fw = 1000; $fh = 720; if ($TestWidth -gt 0) { $fw = $TestWidth }; if ($TestHeight -gt 0) { $fh = $TestHeight }
$form = New-IanitorForm -Title 'Ianitor - Effigi (copy to a new disk)' -Width $fw -Height $fh   # Erlend 4 Dec, A: the name first, as Footgun
$script:Page = New-IanitorScrollPage $form
$root = $script:Page.Root
$h = New-IanitorHeader 'Effigi'; $h.Location = New-Object System.Drawing.Point(18, 12); $root.Controls.Add($h)
$sub = New-IanitorLabel -Text 'Effigi copies all the partitions from one disk onto another, creating a copy. The From disk is not changed.' -Dim   # Erlend 4 Dec
$sub.Location = New-Object System.Drawing.Point(20, 46); $root.Controls.Add($sub)
$script:Form = $form
# the logo's teal for the To disk (Erlend 4 Dec); a darker one on the light theme, so it reads on white
$script:EfTeal = $(if ($IanitorThemeName -eq 'light') { New-IanitorColor 0x12 0x7A 0x75 } else { New-IanitorColor 0x31 0xD0 0xC6 })
$script:CardTags = New-Object System.Collections.ArrayList
$script:Again = New-EfButton 'Look again' 'refresh'; $root.Controls.Add($script:Again)
$script:FromHead = New-EfColumnHead $true; $root.Controls.Add($script:FromHead)
$script:ToHead = New-EfColumnHead $false; $root.Controls.Add($script:ToHead)
$script:FromList = New-Object System.Windows.Forms.Panel; $script:FromList.BackColor = $IanitorTheme.Slate; $root.Controls.Add($script:FromList)
$script:ToList = New-Object System.Windows.Forms.Panel; $script:ToList.BackColor = $IanitorTheme.Slate; $root.Controls.Add($script:ToList)
# a gap between the columns with one big arrow, From colour to To colour, so the direction of the copy cannot be missed (Erlend 4 Dec)
$script:Arrow = New-Object System.Windows.Forms.Panel; $script:Arrow.BackColor = $IanitorTheme.Slate; New-EfDoubleBuffered $script:Arrow
$script:Arrow.Add_Paint({ param($s, $e) Invoke-EfArrowPaint $s $e.Graphics })
$root.Controls.Add($script:Arrow)
$script:Band = New-IanitorCardList -Y 246; $script:Band.Location = New-Object System.Drawing.Point(18, 246); $root.Controls.Add($script:Band)
$credit = 'Effigi is an open-source disk cloning tool, made by porting GPL Linux utilities (GNU ddrescue, GPT fdisk and ntfs-3g) to Windows. Effigi''s own interface code is offered under the MIT licence. Each copy keeps its progress file, log and partition table backups in \ianitorpe\copies on the stick.'   # Erlend's wording, 4 Dec; "GPL" opens the licences folder
if ($FakeJson) { $credit = 'TEST DISKS: image files, no real disk is touched. ' + $credit }
$openLicences = {
    $dir = Join-Path $PSScriptRoot 'effigi\licenses'
    $dossier = 'X:\Program Files\Dossier\dossier.exe'
    try {
        if ((Test-Path -LiteralPath $dir) -and (Test-Path -LiteralPath $dossier)) { Start-Process -FilePath $dossier -ArgumentList ('"' + $dir + '\."') | Out-Null; return }
        if (Test-Path -LiteralPath $dir) { Invoke-Item -LiteralPath $dir; return }
    } catch { }
    [void][System.Windows.Forms.MessageBox]::Show(('The licence files are not in this build (' + $dir + ').'), 'Effigi', 'OK', 'Information')
}
[void](Add-IanitorPageFoot -Page $script:Page -Form $form -Credit $credit -LinkText 'GPL' -LinkAction $openLicences)

$placeAgain = { $script:Again.Location = New-Object System.Drawing.Point(($script:Page.Root.ClientSize.Width - $script:Again.Width - 18), 14) }
$script:Again.Add_Click({ $script:Ef.Note = ''; Update-EfDisks; Show-EfAll })
$script:Timer = New-Object System.Windows.Forms.Timer; $script:Timer.Interval = 500
$script:Timer.Add_Tick({ Update-EfStatus })
$script:CountTimer = New-Object System.Windows.Forms.Timer; $script:CountTimer.Interval = 1000
$script:CountTimer.Add_Tick({
    $script:Ef.Count--
    if ($script:Ef.Count -le 0) { $script:CountTimer.Stop(); Start-EfJob; return }
    Update-EfLive
})
$script:LastW = 0
$form.Add_Resize({
    $w = $script:Page.Root.ClientSize.Width
    & $placeAgain
    if ([Math]::Abs($w - $script:LastW) -gt 8) { $script:LastW = $w; Update-EfTopLayout; Show-EfAll }
})
$form.Add_FormClosing({
    param($s, $e)
    if ($RenderPng) { return }
    if ($script:Ef.Step -eq 'countdown') { $script:CountTimer.Stop(); return }
    if ($script:Ef.Step -eq 'copying' -and -not (Test-EfWorkerGone)) {
        $a = [System.Windows.Forms.MessageBox]::Show(('A copy is running. Stop it and close the window?' + "`r`n`r`n" + 'What is already copied is kept. Open Effigi again and choose the same two disks to go on.'), 'Effigi','YesNo', 'Question', 'Button2')
        if ($a -ne 'Yes') { $e.Cancel = $true; return }
        if ($script:Ef.Job) { try { [System.IO.File]::WriteAllText($script:Ef.Job.StopPath, 'stop') } catch { } }
    }
    $script:Timer.Stop()
})

Update-EfTopLayout; & $placeAgain
Update-EfDisks
if (-not $script:IsPe -and -not $FakeJson) { $script:Ef.Note = 'Outside Ianitor only virtual test disks (VHD/VHDX) can be the To disk.' }
Show-EfAll

# ---------------------------------------------------------------------------
# -RenderPng: one made-up state, drawn, exit (tests only)
# ---------------------------------------------------------------------------

if ($RenderPng) {
    $form.ShowInTaskbar = $false
    $form.Add_Shown({
      try {
        Update-EfTopLayout; & $placeAgain
        if ($AutoJob) {
            Start-EfJob
            $until = (Get-Date).AddSeconds(300)
            while ($script:Ef.Step -eq 'copying' -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 100; [System.Windows.Forms.Application]::DoEvents() }
            [System.IO.File]::WriteAllText(($RenderPng + '.state.txt'), ($script:Ef.Step + "`r`n" + $(if ($script:Ef.Status) { [string]$script:Ef.Status.Message } else { '' })))
        } elseif ($script:Ef.Old -and $script:Ef.New) {
            $o = $script:Ef.Old; $dom = @(); foreach ($p in @($o.Partitions)) { if ($p.Kind -ne 'msr') { $dom += , @([long]$p.Offset, [long][Math]::Max($script:EfMiB, [long]($p.Size * $(if ($p.IsNtfs) { 0.45 } else { 1 })))) } }
            $tot = [long]0; foreach ($d in $dom) { $tot += $d[1] }
            $fakeSteps = @(@{ Step = 'New disk ID'; Ok = $true; Message = 'done' }, @{ Step = 'Recovery partition moved to the end of the disk'; Ok = $true; Message = 'done' },
                           @{ Step = 'Partition table check'; Ok = $true; Message = 'no problems found' }, @{ Step = 'Disk switched on'; Ok = $true; Message = 'done' },
                           @{ Step = 'Windows partition made bigger'; Ok = $true; Message = '237.9 GB to 930.3 GB' }, @{ Step = 'Start files written'; Ok = $true; Message = 'done' },
                           @{ Step = 'Damaged files'; Ok = $true; Message = '2 files (list in unreadable-files.txt)' })
            $folder = (Get-EfRoot) + '\20261203-1712-WD10EZEX123456-S6PNNX0T401234'
            switch ($RenderState) {
                'resume' { $script:Ef.Resume = @{ Folder = $folder; Made = (Get-Date).AddHours(-3); Pct = 43; Rescued = [long]($tot * 0.43); Bad = [long]65536; Done = $false } }
                'confirm' { $cc = Get-EfConfirmCode $script:Ef.New; $script:Ef.Code = $cc.Code; $script:Ef.CodeFromSerial = $cc.FromSerial; $script:Ef.Typed = $cc.Code.Substring(0, 3); $script:Ef.Step = 'confirm' }
                'countdown' { $script:Ef.Count = 7; $script:Ef.Step = 'countdown' }
                'copying' {
                    $script:Ef.Domain = $dom; $bl = @()
                    foreach ($d in $dom) { $cut = [long]($d[1] * 0.6); $bl += , @($d[0], $cut, '+'); $bl += , @(($d[0] + $cut), [long]([Math]::Max(65536, $d[1] * 0.01)), '-') }
                    $script:Ef.Blocks = $bl; $script:Ef.Step = 'copying'; $script:Ef.JobStart = (Get-Date).AddSeconds(-2471)
                    $script:Ef.Status = [pscustomobject]@{ Phase = 'Copying'; Area = 'Partition 3 (Data, NTFS)'; Pct = 58; Rescued = [long]($tot * 0.57); Bad = [long]1310720; Domain = $tot; Updated = (Get-Date).ToString('o') }
                }
                'quiet' { $script:Ef.Domain = $dom; $script:Ef.Blocks = @(, @($dom[0][0], [long]($dom[0][1] * 0.3), '+')); $script:Ef.Step = 'quiet'; $script:Ef.Status = [pscustomobject]@{ State = 'quiet'; Message = 'The From disk stopped answering. Let it cool, then press Go on: the copy goes on from where it stopped.'; Folder = $folder; Steps = @() } }
                'done' { $script:Ef.Domain = $dom; $script:Ef.Blocks = @($dom | ForEach-Object { , @($_[0], $_[1], '+') }); $script:Ef.Step = 'done'; $script:Ef.Status = [pscustomobject]@{ State = 'done'; Message = ((Format-EfSize $tot) + ' copied. 64 KB could not be read: press Files hit by unreadable parts to see which files are damaged.'); Folder = $folder; Steps = $fakeSteps } }
                'failed' { $script:Ef.Step = 'failed'; $script:Ef.Status = [pscustomobject]@{ State = 'failed'; Message = 'Disk 2 changed since it was picked (was a disk plugged in or out?). Nothing was done.'; Folder = ''; Steps = @() } }
            }
        }
        Show-EfAll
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
