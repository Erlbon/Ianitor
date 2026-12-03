<#
  ianitor-effigi.ps1 - Effigi, "Copy to a new disk" (card 504): the window. A failing disk's used space is copied onto a
  new disk with GNU ddrescue, then the copy is made ready to start (new GUIDs, recovery partition to the end, C: grown,
  boot files). The old disk is only read.
  Decisions 510A (own window and tile), 511B + 524A (both disks always on screen at the top, one band below changes),
  516A (serial code, then a 10 s countdown with Stop), 517A (the same pair goes on from its map), 525A (the copy drawn
  on the old disk's bar), 526A (the old disk went quiet: let it cool, Go on), 860 (tile on the Data retrieval tab).
  VM run 1 (3 Dec): a copy that would go on says so, with the date it started, and offers "Start fresh".

  Window only; the work is in IanitorEffigi.ps1 (engine) and IanitorEffigiWorker.ps1 (one copy, hidden process).
  Our own code (MIT); the copy tools (GNU ddrescue, GPT fdisk, ntfs-3g) are GPL and ship with their source offer.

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

function Get-EfDiskText($D) {
    # the picker line (the shared one, findings 5 and 9): number, short ID, model, size, bus, layout, serial
    $parts = @(@($D.Partitions) | ForEach-Object { @{ Label = [string]$_.Name; FileSystem = [string]$_.Fs } })
    return (Format-IanitorDiskLine -Number $D.Number -Model $D.Model -SizeText (Format-EfSize $D.Size) -Bus $D.Bus -Id (Get-EfDiskId $D) -Partitions $parts -Serial $D.Serial)
}

function Get-EfNewChoices {
    # every disk but the old one, with why it cannot be the new disk ('' = it can)
    $out = @()
    foreach ($d in $script:Ef.Disks) {
        if ($script:Ef.Old -and $d.Number -eq $script:Ef.Old.Number) { continue }
        $why = ''
        if ($script:Ef.Old) { $why = (@(Test-EffigiNewDisk -Old $script:Ef.Old -New $d) -join ' ') } else { $why = (@($d.Refuse) -join ' ') }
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
    Fill-EfCombos $keepNew
}

function Fill-EfCombos([int]$KeepNew = -1) {
    $script:Muted = $true
    try {
        $script:OldCombo.Items.Clear()
        [void]$script:OldCombo.Items.Add('Pick the old disk (the one to copy)...')
        foreach ($d in $script:Ef.Disks) {
            $t = Get-EfDiskText $d; $why = @(Test-EffigiOldDisk $d)
            if ($why.Count) { $t += ('   - cannot be copied: ' + ($why -join ' ')) }
            [void]$script:OldCombo.Items.Add($t)
        }
        $i = 0; if ($script:Ef.Old) { for ($j = 0; $j -lt $script:Ef.Disks.Count; $j++) { if ($script:Ef.Disks[$j].Number -eq $script:Ef.Old.Number) { $i = $j + 1 } } }
        $script:OldCombo.SelectedIndex = $i
        $script:NewChoices = @(Get-EfNewChoices)
        $script:NewCombo.Items.Clear()
        [void]$script:NewCombo.Items.Add('Pick the new disk (everything on it will be erased)...')
        foreach ($c in $script:NewChoices) {
            $t = Get-EfDiskText $c.Disk
            if ($c.Why) { $t += ('   - cannot be the new disk: ' + $c.Why) }
            [void]$script:NewCombo.Items.Add($t)
        }
        $i = 0
        for ($j = 0; $j -lt $script:NewChoices.Count; $j++) { if ($script:NewChoices[$j].Disk.Number -eq $KeepNew) { $i = $j + 1 } }
        $script:NewCombo.SelectedIndex = $i
        $script:Ef.New = $(if ($i -gt 0) { $script:NewChoices[$i - 1].Disk } else { $null })
    } finally { $script:Muted = $false }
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

function Invoke-EfBarPaint($Ctl, $G, $Disk, [bool]$IsOld) {
    # the disk as a bar: partitions by place and size; on the old disk the copy drawn over it (525A): copied green,
    # unreadable red, still to copy grey; parts not copied (free NTFS space, gaps) stay as they are
    $w = $Ctl.ClientSize.Width; $h = $Ctl.ClientSize.Height
    $bg = New-Object System.Drawing.SolidBrush($IanitorTheme.SlateDark); $G.FillRectangle($bg, 0, 0, $w, $h); $bg.Dispose()
    if (-not $Disk -or [long]$Disk.Size -le 0) { return }
    $scale = [double]$w / [double]$Disk.Size
    $font = New-Object System.Drawing.Font('Calibri', 9)
    foreach ($p in @($Disk.Partitions)) {
        $x = [int]([double]$p.Offset * $scale); $pw = [Math]::Max(2, [int]([double]$p.Size * $scale))
        $c = Get-EfBarColor $p
        $br = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(70, $c.R, $c.G, $c.B)); $G.FillRectangle($br, $x, 0, $pw, $h); $br.Dispose()
        $pen = New-Object System.Drawing.Pen($c, 1); $G.DrawRectangle($pen, $x, 0, [Math]::Max(1, $pw - 1), $h - 1); $pen.Dispose()
        if ($pw -gt 50) {
            $r = New-Object System.Drawing.Rectangle(($x + 3), 0, ($pw - 6), ($h - 8))
            [System.Windows.Forms.TextRenderer]::DrawText($G, (Get-EfPartShort $p), $font, $r, $IanitorTheme.Text, ([System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, EndEllipsis, SingleLine'))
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

function New-EfDiskCard([bool]$IsOld) {
    $c = New-Object System.Windows.Forms.Panel; $c.BackColor = $IanitorTheme.SlateRise
    $c.Add_Paint({ param($s, $e) $b = New-Object System.Drawing.SolidBrush($IanitorTheme.Amber); $e.Graphics.FillRectangle($b, 0, 0, 3, $s.Height); $b.Dispose() })
    $pic = New-Object System.Windows.Forms.PictureBox; $pic.Size = New-Object System.Drawing.Size(18, 18); $pic.Location = New-Object System.Drawing.Point(14, 10)
    $pic.Image = New-EfIcon $(if ($IsOld) { 'old' } else { 'new' }) 16; $c.Controls.Add($pic)
    $t = New-IanitorLabel -Text $(if ($IsOld) { 'Old disk: only read' } else { 'New disk: everything on it will be erased' }) -Heading
    $t.Location = New-Object System.Drawing.Point(38, 9); $c.Controls.Add($t)
    $cb = New-Object System.Windows.Forms.ComboBox; $cb.DropDownStyle = 'DropDownList'; $cb.FlatStyle = 'Flat'
    $cb.BackColor = $IanitorTheme.SlateDark; $cb.ForeColor = $IanitorTheme.Text; $cb.Location = New-Object System.Drawing.Point(14, 36)
    $cb.DrawMode = 'OwnerDrawFixed'; $cb.ItemHeight = 22
    $cb.Add_DrawItem({
        param($s, $e)
        if ($e.Index -lt 0) { return }
        $sel = (($e.State -band [System.Windows.Forms.DrawItemState]::Selected) -ne 0)
        $b = New-Object System.Drawing.SolidBrush($(if ($sel) { $IanitorTheme.SlateSel } else { $IanitorTheme.SlateDark })); $e.Graphics.FillRectangle($b, $e.Bounds); $b.Dispose()
        $txt = [string]$s.Items[$e.Index]
        $fg = $IanitorTheme.Text; if ($e.Index -eq 0 -or $txt -match '   - cannot ') { $fg = $IanitorTheme.TextOff }
        [System.Windows.Forms.TextRenderer]::DrawText($e.Graphics, $txt, $IanitorTheme.UiFont, $e.Bounds, $fg, ([System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, EndEllipsis, SingleLine'))
    })
    # the open list as wide as its longest line (finding 5)
    $cb.Add_DropDown({ param($s, $e) $m = $s.Width; foreach ($it in $s.Items) { $m = [Math]::Max($m, [System.Windows.Forms.TextRenderer]::MeasureText([string]$it, $IanitorTheme.UiFont).Width + 24) }; $s.DropDownWidth = [Math]::Min($m, 1200) })
    $c.Controls.Add($cb)
    $info = New-IanitorLabel -Text ' ' -Dim; $info.Location = New-Object System.Drawing.Point(14, 66); $c.Controls.Add($info)
    $bar = New-Object System.Windows.Forms.Panel; $bar.Location = New-Object System.Drawing.Point(14, 112); $bar.Height = 30
    New-EfDoubleBuffered $bar
    if ($IsOld) { $bar.Add_Paint({ param($s, $e) Invoke-EfBarPaint $s $e.Graphics $script:Ef.Old $true }) }
    else { $bar.Add_Paint({ param($s, $e) Invoke-EfBarPaint $s $e.Graphics $script:Ef.New $false }) }
    $c.Controls.Add($bar)
    return @{ Card = $c; Combo = $cb; Info = $info; Bar = $bar }
}

function Set-EfCardInfo($Card, $Disk, [bool]$IsOld) {
    if (-not $Disk) { $Card.Info.Text = $(if ($IsOld) { 'The failing disk. It is read once and never changed.' } else { 'At least as big as the old disk, with the same sector size.' }); $Card.Info.ForeColor = $IanitorTheme.TextDim; return }
    $lines = @()
    $lines += ((Format-EfSize $Disk.Size) + ', ' + $Disk.SectorSize + '-byte sectors, ' + (Get-EfDiskId $Disk).Short + $(if ($Disk.SerialOk) { ', serial ' + $Disk.Serial } else { ', no usable serial' }))
    $why = $(if ($IsOld) { @(Test-EffigiOldDisk $Disk) } elseif ($script:Ef.Old) { @(Test-EffigiNewDisk -Old $script:Ef.Old -New $Disk) } else { @() })
    if ($why.Count) { $lines += ($why -join ' '); $Card.Info.ForeColor = $IanitorTheme.Bad }
    else {
        $Card.Info.ForeColor = $IanitorTheme.TextDim
        if ($Disk.TableNote) { $lines += $Disk.TableNote }
        elseif (-not $IsOld -and @($Disk.Partitions).Count) { $lines += $(if (@($Disk.Partitions).Count -eq 1) { 'It holds 1 partition now; the copy replaces it.' } else { 'It holds ' + @($Disk.Partitions).Count + ' partitions now; the copy replaces them.' }) }
        elseif (-not $IsOld) { $lines += 'Empty.' }
    }
    $Card.Info.Text = ($lines -join "`r`n")
}

function Update-EfTopLayout {
    $w = $script:Page.Root.ClientSize.Width - 36
    $cw = [int](($w - 12) / 2)
    foreach ($pair in @(@($script:OldCard, 18), @($script:NewCard, (18 + $cw + 12)))) {
        $k = $pair[0]
        $k.Card.Location = New-Object System.Drawing.Point($pair[1], 80); $k.Card.Size = New-Object System.Drawing.Size($cw, 154)
        $k.Combo.Width = $cw - 28; $k.Info.MaximumSize = New-Object System.Drawing.Size(($cw - 28), 44); $k.Bar.Width = $cw - 28
    }
    $script:Band.Location = New-Object System.Drawing.Point(18, 246)
}

function Update-EfTop {
    Set-EfCardInfo $script:OldCard $script:Ef.Old $true
    Set-EfCardInfo $script:NewCard $script:Ef.New $false
    $busy = ($script:Ef.Step -in @('countdown', 'copying'))
    $script:OldCombo.Enabled = (-not $busy -and $script:Ef.Step -ne 'confirm'); $script:NewCombo.Enabled = $script:OldCombo.Enabled; $script:Again.Enabled = $script:OldCombo.Enabled
    $script:OldCard.Bar.Invalidate(); $script:NewCard.Bar.Invalidate()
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
    if (-not $parts.Count) { return @('The old disk has no partition table that can be read: the whole disk is copied, ' + (Format-EfSize $o.Size) + '.') }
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
        if ($moves -and $p.Index -eq $last.Index) { $what += ', to the end of the new disk' }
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
                    $c.Controls.Add((New-EfRow -Icon 'info' -Text 'Pick the old disk and the new disk above. Both stay on screen the whole time, so you always see which is which.' -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W))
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
                $c = New-EfBand 'Confirm the new disk' 'key'
                $c.Controls.Add((New-EfRow -Icon 'warn' -Text ('Everything on disk ' + $n.Number + ' (' + $n.Model + ', ' + (Format-EfSize $n.Size) + ', ' + (Get-EfDiskId $n).Short + ') will be erased and overwritten with a copy of disk ' + $o.Number + '. This cannot be undone. Disk ' + $o.Number + ' itself is not changed.') -Color $IanitorTheme.Warn -Width $W))
                $how = $(if ($script:Ef.CodeFromSerial) { 'Type the last 6 characters of the new disk''s serial number: ' } else { 'This disk has no usable serial number. Type this code: ' })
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
                $c.Controls.Add((New-EfRow -Icon 'info' -Text 'The bar under the old disk shows the copy: green copied, red unreadable, grey still to do. While copying, the new disk is hidden from Windows (set offline). It comes back when the copy is finished.' -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W))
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
                $title = @{ quiet = 'The old disk stopped answering'; stopped = 'Stopped'; done = 'The copy is ready'; failed = 'The copy did not finish' }[$step]
                $icon = @{ quiet = 'snow'; stopped = 'stop'; done = 'ok'; failed = 'bad' }[$step]
                $c = New-EfBand $title $icon
                $col = @{ quiet = $IanitorTheme.Warn; stopped = $IanitorTheme.Text; done = $IanitorTheme.Good; failed = $IanitorTheme.Bad }[$step]
                if ($s -and $s.Message) { $c.Controls.Add((New-EfRow -Icon '' -Text ([string]$s.Message) -Color $col -Width $W)) }
                if ($step -eq 'quiet') { $c.Controls.Add((New-EfRow -Icon 'snow' -Text 'The old disk has stopped answering. Let it rest for a while, plug it in again, then press Go on. What was already copied is kept.' -Width $W)) }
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
    $script:OldCard.Bar.Invalidate()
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
    else { Set-EfRowText $lv.Amount 'Reading what is used on the old disk (once; it is kept on the stick)' }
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
$form = New-IanitorForm -Title 'Ianitor - Copy to a new disk (Effigi)' -Width $fw -Height $fh
$script:Page = New-IanitorScrollPage $form
$root = $script:Page.Root
$h = New-IanitorHeader 'Copy to a new disk'; $h.Location = New-Object System.Drawing.Point(18, 12); $root.Controls.Add($h)
$sub = New-IanitorLabel -Text 'This tool copies a failing disk onto a new disk and makes the new disk ready to start Windows. The old disk is not changed.' -Dim
$sub.Location = New-Object System.Drawing.Point(20, 46); $root.Controls.Add($sub)
$script:Again = New-EfButton 'Look again' 'refresh'; $root.Controls.Add($script:Again)
$script:OldCard = New-EfDiskCard $true; $root.Controls.Add($script:OldCard.Card); $script:OldCombo = $script:OldCard.Combo
$script:NewCard = New-EfDiskCard $false; $root.Controls.Add($script:NewCard.Card); $script:NewCombo = $script:NewCard.Combo
$script:Band = New-IanitorCardList -Y 246; $script:Band.Location = New-Object System.Drawing.Point(18, 246); $root.Controls.Add($script:Band)
$credit = 'Effigi is our own code (MIT). It drives GNU ddrescue, GPT fdisk (sgdisk) and ntfs-3g (GPL; their source offer is on the stick). The progress, log and partition table backups of every copy are kept in \ianitorpe\copies on the stick.'
if ($FakeJson) { $credit = 'TEST DISKS: image files, no real disk is touched. ' + $credit }
[void](Add-IanitorPageFoot -Page $script:Page -Form $form -Credit $credit)

$placeAgain = { $script:Again.Location = New-Object System.Drawing.Point(($script:Page.Root.ClientSize.Width - $script:Again.Width - 18), 14) }
$script:OldCombo.Add_SelectedIndexChanged({
    if ($script:Muted) { return }
    $i = $script:OldCombo.SelectedIndex
    $script:Ef.Old = $(if ($i -gt 0) { $script:Ef.Disks[$i - 1] } else { $null })
    $keep = $(if ($script:Ef.New) { $script:Ef.New.Number } else { -1 })
    Fill-EfCombos $keep; Show-EfAll
})
$script:NewCombo.Add_SelectedIndexChanged({
    if ($script:Muted) { return }
    $i = $script:NewCombo.SelectedIndex
    $script:Ef.New = $(if ($i -gt 0) { $script:NewChoices[$i - 1].Disk } else { $null })
    Update-EfResume; Show-EfAll
})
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
        $a = [System.Windows.Forms.MessageBox]::Show(('A copy is running. Stop it and close the window?' + "`r`n`r`n" + 'What is already copied is kept. Open Copy to a new disk again and choose the same two disks to go on.'), 'Copy to a new disk', 'YesNo', 'Question', 'Button2')
        if ($a -ne 'Yes') { $e.Cancel = $true; return }
        if ($script:Ef.Job) { try { [System.IO.File]::WriteAllText($script:Ef.Job.StopPath, 'stop') } catch { } }
    }
    $script:Timer.Stop()
})

Update-EfTopLayout; & $placeAgain
Update-EfDisks
if (-not $script:IsPe -and -not $FakeJson) { $script:Ef.Note = 'Outside Ianitor only virtual test disks (VHD/VHDX) can be the new disk.' }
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
                'quiet' { $script:Ef.Domain = $dom; $script:Ef.Blocks = @(, @($dom[0][0], [long]($dom[0][1] * 0.3), '+')); $script:Ef.Step = 'quiet'; $script:Ef.Status = [pscustomobject]@{ State = 'quiet'; Message = 'The old disk stopped answering. Let it cool, then press Go on: the copy goes on from where it stopped.'; Folder = $folder; Steps = @() } }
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
