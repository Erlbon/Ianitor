<#
  IanitorDiskCard.ps1 - the disk suite's shared WINDOW parts (1421A 1425A, 4 Dec 2026): one disk card in Effigi's look
  (taken from Effigi's New-EfPickCard and Invoke-EfBarPaint), its partition strip, and the list of cards with the one
  dim "Cannot be used:" list and the folded mode. WinForms; PowerShell 5.1, ASCII only.
  Needs IanitorTheme.ps1 and IanitorCommon.ps1 first (New-IanitorLabel, New-IanitorButton, Get-IanitorDiskKind,
  Invoke-IanitorDiskBadge, ConvertTo-IanitorDiskId); loads IanitorDiskShared.ps1 itself when it is not loaded yet.
  Dot-source it at the TOP LEVEL of the tool's script (its event handlers call functions by name).
  Ships at X:\Windows\Web\Ianitor\ beside IanitorCommon.ps1 (in the repo: owntools\).

  API
  ---
  New-IanitorDiskCard -Disk <d> -Width <px>
        [-Title <text>]       default 'Disk N   <model>   <size>'
        [-KindLine <text>]    default Get-IanitorDiskKind's label (the badge's word)
        [-Badge <text>]       default Get-IanitorDiskKind's badge (HDD, SSD, NVMe, USB, SD, VHD)
        [-NoIdLine]           leave out the ID line ('GUID 1a2b3c4d, 512-byte sectors, serial ...'; Get-IanitorCardIdLine)
        [-Lines <text[]>]     the tool's own dim lines, under the ID line
        [-Warn <text[]>]      amber lines with a warning sign (the in-use warning of a reading tool, 1426A)
        [-Why <text>]         red: why it cannot be used (makes the card Off unless -Off is given)
        [-Off <bool>]         greyed, red edge, not clickable
        [-Buttons <Control[]>] a row of the tool's buttons at the bottom
        [-Accent <Color>]     the edge and badge colour when chosen (default amber)
        [-Chosen] [-Live]     chosen = the accent edge and frame; Live = a click on a usable card runs -OnClick
        [-OnClick <scriptblock>] called as & $OnClick <card tag> after the click (BeginInvoke: it may rebuild the list)
        [-Data <hashtable>]   extra keys copied into the card's tag (e.g. @{ IsOld = $true })
        [-Strip <Control>]    the tool's own strip instead of the bar (Disk General's clickable partition map); its
                              height is kept, its width set to the card's
        [-StripPaint <scriptblock>] called after the bar is drawn: & $StripPaint <control> <Graphics> <card tag>
                              (Effigi draws its copy progress over the bar here)
        [-PartText <scriptblock>] a partition's text on the bar: & $PartText <partition>
      -> the card (a Panel). Its Tag: @{ IdcCard; Disk; Off; Chosen; Accent; Live; Strip (the strip control);
         OnClick; ... -Data keys }.
  Invoke-IanitorStripPaint -Ctl <control> -G <Graphics> -Disk <d> [-Off] [-PartText <sb>]
        the bar: partitions by place and size, coloured by kind (EFI blue, MSR grey, recovery gold, NTFS amber)
  Get-IanitorPartColor <part>, Get-IanitorPartText <part>, Get-IanitorCardIdLine <disk>
        partitions in Effigi's shape (Kind, IsNtfs, Fs, Name) or in Footgun's / Disk General's (Type, FileSystem,
        Label, Letter) both work
  Add-IanitorDiskList -List <Panel> -Width <px> -Items <@{ Disk; Why }[]> -NewCard <scriptblock> [-Y <px>]
        [-Empty <text>] [-Folded] [-ChosenNumber <n>] [-OnUnfold <scriptblock>] [-OffText <scriptblock>]
        adds to -List from -Y: a card per usable item (& $NewCard <item>; Why = '' is usable), then one dim
        "Cannot be used:" label with one line each (& $OffText <item>; default 'Disk N  <model> (<size>): <why>'), or
        -Empty when nothing is usable. -Folded (1425A): only the chosen usable disk's card and a "Change disk..."
        button that runs -OnUnfold (BeginInvoke); not folded when the chosen disk is not a usable item.
        -> the y under the last control.
  New-IanitorCardIcon -Kind <change|warn|disk> [-Size 16] [-Color]
#>

if (-not (Get-Command Format-IanitorDiskSize -ErrorAction SilentlyContinue)) { . (Join-Path $PSScriptRoot 'IanitorDiskShared.ps1') }

$script:IdcIcons = @{}
function New-IanitorCardIcon {
    param([string]$Kind, [int]$Size = 16, $Color = $null)
    if ($null -eq $Color) { $Color = $IanitorTheme.Amber }
    $key = $Kind + ':' + $Size + ':' + $Color.ToArgb()
    if ($script:IdcIcons.ContainsKey($key)) { return $script:IdcIcons[$key] }
    $bmp = New-Object System.Drawing.Bitmap($Size, $Size); $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $k = $Size / 16.0
    $pen = New-Object System.Drawing.Pen($Color, [float][Math]::Max(1.2, 1.4 * $k)); $pen.LineJoin = 'Round'
    $br = New-Object System.Drawing.SolidBrush($Color)
    $P = { param([double]$v) [float]($v * $k) }
    switch ($Kind) {
        'disk' { $g.DrawRectangle($pen, (& $P 1.5), (& $P 4), (& $P 13), (& $P 8)); $g.FillEllipse($br, (& $P 11), (& $P 7), (& $P 2), (& $P 2)); $g.DrawLine($pen, (& $P 3.5), (& $P 8), (& $P 8), (& $P 8)) }
        'warn' {
            $pts = [System.Drawing.PointF[]]@((New-Object System.Drawing.PointF((& $P 8), (& $P 1.5))), (New-Object System.Drawing.PointF((& $P 15), (& $P 14.5))), (New-Object System.Drawing.PointF((& $P 1), (& $P 14.5))))
            $g.DrawPolygon($pen, $pts); $g.DrawLine($pen, (& $P 8), (& $P 6), (& $P 8), (& $P 10)); $g.FillEllipse($br, (& $P 7.2), (& $P 11.4), (& $P 1.6), (& $P 1.6))
        }
        'change' {
            # two arrows, one each way: pick another disk
            $g.DrawLine($pen, (& $P 2), (& $P 5), (& $P 13), (& $P 5)); $g.DrawLine($pen, (& $P 10), (& $P 2), (& $P 13), (& $P 5)); $g.DrawLine($pen, (& $P 10), (& $P 8), (& $P 13), (& $P 5))
            $g.DrawLine($pen, (& $P 14), (& $P 11), (& $P 3), (& $P 11)); $g.DrawLine($pen, (& $P 6), (& $P 8), (& $P 3), (& $P 11)); $g.DrawLine($pen, (& $P 6), (& $P 14), (& $P 3), (& $P 11))
        }
    }
    $pen.Dispose(); $br.Dispose(); $g.Dispose()
    $script:IdcIcons[$key] = $bmp
    return $bmp
}

function Get-IanitorPartColor($Part) {
    $kind = [string](Get-IanitorDiskProp $Part 'Kind')
    if (-not $kind) {
        # Footgun's / Disk General's shape: Windows' type name and file system
        $t = [string](Get-IanitorDiskProp $Part 'Type')
        $kind = $(if ($t -match '^System|EFI') { 'efi' } elseif ($t -match '^Reserved|MSR') { 'msr' } elseif ($t -match '^Recovery') { 'recovery' } else { 'data' })
        if ($kind -eq 'data' -and [string](Get-IanitorDiskProp $Part 'FileSystem') -eq 'NTFS') { return $IanitorTheme.Amber }
    }
    switch ($kind) {
        'efi' { return $IanitorTheme.Info }
        'msr' { return $IanitorTheme.Line }
        'recovery' { return $IanitorTheme.Gold }
        default { if ([bool](Get-IanitorDiskProp $Part 'IsNtfs')) { return $IanitorTheme.Amber } else { return $IanitorTheme.LineSoft } }
    }
}

function Get-IanitorPartText($Part) {
    $size = Format-IanitorDiskSize ([double](Get-IanitorDiskProp $Part 'Size'))
    $kind = [string](Get-IanitorDiskProp $Part 'Kind')
    if ($kind) {
        # Effigi's shape
        $k = @{ efi = 'EFI'; msr = 'MSR'; recovery = 'Recovery'; data = ''; extended = 'Extended'; dynamic = 'Dynamic'; other = '' }[$kind]
        $n = ([string](Get-IanitorDiskProp $Part 'Name')).Trim(); $fs = [string](Get-IanitorDiskProp $Part 'Fs')
        $t = $(if ($k) { $k } elseif ($n -and $n -notmatch '^Basic data') { $n } else { 'Data' })
        if ($fs -and $fs -ne $k -and -not ($k -and $fs -like ($k + '*'))) { $t += (' ' + $fs) }
        return ($t + '  ' + $size)
    }
    $l = [string](Get-IanitorDiskProp $Part 'Letter'); $lab = ([string](Get-IanitorDiskProp $Part 'Label')).Trim()
    $fs = [string](Get-IanitorDiskProp $Part 'FileSystem')
    $id = Get-IanitorDiskProp $Part 'Id'
    if (-not $fs -and $id) { $fs = [string](Get-IanitorDiskProp $id 'Name') }
    $t = @(); if ($l) { $t += ($l + ':') }; if ($lab) { $t += $lab }; if ($fs) { $t += $fs }
    if (-not $t.Count) { $t += [string](Get-IanitorDiskProp $Part 'Type') }
    return ((($t -join ' ').Trim()) + '  ' + $size)
}

function Invoke-IanitorStripPaint {
    param($Ctl, $G, $Disk, [bool]$Off = $false, [scriptblock]$PartText = $null)
    $w = $Ctl.ClientSize.Width; $h = $Ctl.ClientSize.Height
    $bg = New-Object System.Drawing.SolidBrush($IanitorTheme.SlateDark); $G.FillRectangle($bg, 0, 0, $w, $h); $bg.Dispose()
    $size = [double](Get-IanitorDiskProp $Disk 'Size')
    if (-not $Disk -or $size -le 0) { return }
    $scale = [double]$w / $size
    $font = New-Object System.Drawing.Font('Calibri', 9)
    $parts = @(@(Get-IanitorDiskProp $Disk 'Partitions') | Where-Object { $_ })
    if (-not $parts.Count) {
        [System.Windows.Forms.TextRenderer]::DrawText($G, $(if (Get-IanitorDiskProp $Disk 'TableNote') { 'No partitions that can be read' } else { 'Empty' }), $font, (New-Object System.Drawing.Rectangle(4, 0, ($w - 8), $h)), $IanitorTheme.TextDim, ([System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, EndEllipsis, SingleLine'))
    }
    foreach ($p in $parts) {
        $x = [int]([double]$p.Offset * $scale); $pw = [Math]::Max(2, [int]([double]$p.Size * $scale))
        $c = $(if ($Off) { $IanitorTheme.TextFaint } else { Get-IanitorPartColor $p })
        $br = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(70, $c.R, $c.G, $c.B)); $G.FillRectangle($br, $x, 0, $pw, $h); $br.Dispose()
        $pen = New-Object System.Drawing.Pen($c, 1); $G.DrawRectangle($pen, $x, 0, [Math]::Max(1, $pw - 1), $h - 1); $pen.Dispose()
        if ($pw -gt 50) {
            $r = New-Object System.Drawing.Rectangle(($x + 3), 0, ($pw - 6), ($h - 8))
            $txt = $(if ($PartText) { [string](& $PartText $p) } else { Get-IanitorPartText $p })
            [System.Windows.Forms.TextRenderer]::DrawText($G, $txt, $font, $r, $(if ($Off) { $IanitorTheme.TextFaint } else { $IanitorTheme.Text }), ([System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, EndEllipsis, SingleLine'))
        }
    }
    $font.Dispose()
}

function Get-IanitorCardIdLine($Disk) {
    # 'GUID 1a2b3c4d, 512-byte sectors, serial WD-123456' (Effigi's line)
    $guid = [string](Get-IanitorDiskProp $Disk 'DiskGuid'); if (-not $guid) { $guid = [string](Get-IanitorDiskProp $Disk 'Guid') }
    $id = ConvertTo-IanitorDiskId -Style ([string](Get-IanitorDiskProp $Disk 'Style')) -Guid $guid -Signature (Get-IanitorDiskProp $Disk 'Signature')
    $ss = Get-IanitorDiskProp $Disk 'SectorSize'; if (-not $ss) { $ss = 512 }
    $ok = Get-IanitorDiskProp $Disk 'SerialOk'; if ($null -eq $ok) { $ok = Test-IanitorSerialOk ([string](Get-IanitorDiskProp $Disk 'Serial')) }
    return ($id.Short + ', ' + $ss + '-byte sectors' + $(if ($ok) { ', serial ' + ([string](Get-IanitorDiskProp $Disk 'Serial')).Trim() } else { ', no usable serial' }))
}

function Invoke-IanitorCardClick($Sender) {
    # a click anywhere on a live card: the card's tag to its OnClick, after the click (the list may be rebuilt)
    $c = $Sender
    while ($c -and -not ($c.Tag -is [hashtable] -and $c.Tag.ContainsKey('IdcCard'))) { $c = $c.Parent }
    if (-not $c -or -not $c.Tag.OnClick -or -not $c.Tag.Live -or $c.Tag.Off) { return }
    $script:IdcPending = $c.Tag
    $f = $c.FindForm()
    if ($f -and $f.IsHandleCreated) { [void]$f.BeginInvoke([System.Windows.Forms.MethodInvoker] { & $script:IdcPending.OnClick $script:IdcPending }) }
    else { & $script:IdcPending.OnClick $script:IdcPending }
}

function New-IanitorDiskCard {
    param([Parameter(Mandatory = $true)]$Disk, [Parameter(Mandatory = $true)][int]$Width,
          [string]$Title = '', [string]$KindLine = '', [string]$Badge = '', [switch]$NoIdLine, [string[]]$Lines = @(),
          [string[]]$Warn = @(), [string]$Why = '', $Off = $null, [System.Windows.Forms.Control[]]$Buttons = @(),
          $Accent = $null, [switch]$Chosen, [switch]$Live, [scriptblock]$OnClick = $null, [hashtable]$Data = @{},
          [System.Windows.Forms.Control]$Strip = $null, [scriptblock]$StripPaint = $null, [scriptblock]$PartText = $null)
    $W = $Width
    $isOff = $(if ($null -ne $Off) { [bool]$Off } else { [bool]$Why })
    if ($null -eq $Accent) { $Accent = $IanitorTheme.Amber }
    $tag = @{ IdcCard = $true; Disk = $Disk; Off = $isOff; Chosen = [bool]$Chosen; Accent = $Accent; Live = [bool]$Live; OnClick = $OnClick
              StripPaint = $StripPaint; PartText = $PartText; Strip = $null }
    foreach ($k in @($Data.Keys)) { $tag[$k] = $Data[$k] }
    $c = New-Object System.Windows.Forms.Panel; $c.Width = $W; $c.Tag = $tag
    $c.BackColor = $(if ($Chosen) { $IanitorTheme.SlateSel } else { $IanitorTheme.SlateRise })
    $c.Add_Paint({
        param($s, $e)
        $t = $s.Tag
        # the edge: chosen = the accent, cannot be chosen = red, otherwise a plain line
        $col = $(if ($t.Chosen) { $t.Accent } elseif ($t.Off) { $IanitorTheme.Bad } else { $IanitorTheme.Line })
        $b = New-Object System.Drawing.SolidBrush($col); $e.Graphics.FillRectangle($b, 0, 0, $(if ($t.Chosen -or $t.Off) { 5 } else { 3 }), $s.Height); $b.Dispose()
        if ($t.Chosen) { $pen = New-Object System.Drawing.Pen($t.Accent, 1); $e.Graphics.DrawRectangle($pen, 0, 0, ($s.Width - 1), ($s.Height - 1)); $pen.Dispose() }
    })
    $kind = Get-IanitorDiskKind -Bus ([string](Get-IanitorDiskProp $Disk 'Bus')) -Media ([string](Get-IanitorDiskProp $Disk 'Media'))
    if (-not $Badge) { $Badge = [string]$kind.Badge }
    if (-not $KindLine) { $KindLine = [string]$kind.Label }
    $pic = New-Object System.Windows.Forms.Panel; $pic.Size = New-Object System.Drawing.Size(52, 22); $pic.Location = New-Object System.Drawing.Point(14, 8)
    $pic.BackColor = [System.Drawing.Color]::Transparent
    $pic.Tag = @{ Badge = $Badge; Color = $(if ($isOff) { $IanitorTheme.TextFaint } else { $Accent }) }
    $pic.Add_Paint({ param($s, $e) Invoke-IanitorDiskBadge -G $e.Graphics -Text $s.Tag.Badge -X 1 -Y 1 -W 50 -H 20 -Color $s.Tag.Color })
    $c.Controls.Add($pic)
    if (-not $Title) { $Title = 'Disk ' + (Get-IanitorDiskProp $Disk 'Number') + '   ' + ([string](Get-IanitorDiskProp $Disk 'Model')).Trim() + '   ' + (Format-IanitorDiskSize ([double](Get-IanitorDiskProp $Disk 'Size'))) }
    $tl = New-IanitorLabel -Text $Title -Heading   # not $title: names ignore case ($Title is the parameter)
    $tl.ForeColor = $(if ($isOff) { $IanitorTheme.TextOff } else { $IanitorTheme.Text })
    $tl.AutoSize = $true; $tl.MaximumSize = New-Object System.Drawing.Size(($W - 90), 0); $tl.Location = New-Object System.Drawing.Point(74, 8)
    $c.Controls.Add($tl)
    $y = [Math]::Max(34, $tl.Bottom + 2)
    $kl = New-IanitorLabel -Text $KindLine -Dim; $kl.Location = New-Object System.Drawing.Point(74, $y); $c.Controls.Add($kl)
    $y = $kl.Bottom + 6
    if ($Strip) {
        $bar = $Strip; $bar.Location = New-Object System.Drawing.Point(14, $y); $bar.Width = ($W - 28)
    } else {
        $bar = New-Object System.Windows.Forms.Panel; $bar.Location = New-Object System.Drawing.Point(14, $y); $bar.Size = New-Object System.Drawing.Size(($W - 28), 28)
        try { [System.Windows.Forms.Control].GetProperty('DoubleBuffered', [System.Reflection.BindingFlags]'Instance, NonPublic').SetValue($bar, $true, $null) } catch { }
        $bar.Tag = $tag
        $bar.Add_Paint({
            param($s, $e)
            $t = $s.Tag
            Invoke-IanitorStripPaint -Ctl $s -G $e.Graphics -Disk $t.Disk -Off $t.Off -PartText $t.PartText
            if ($t.StripPaint) { & $t.StripPaint $s $e.Graphics $t }
        })
    }
    $c.Controls.Add($bar); $tag.Strip = $bar
    $y = $bar.Bottom + 6
    $all = @(); if (-not $NoIdLine) { $all += (Get-IanitorCardIdLine $Disk) }
    $all += @($Lines | Where-Object { $_ })
    if ($all.Count) {
        $info = New-IanitorLabel -Text ($all -join "`r`n") -Dim
        $info.AutoSize = $true; $info.MaximumSize = New-Object System.Drawing.Size(($W - 28), 0); $info.Location = New-Object System.Drawing.Point(14, $y)
        $c.Controls.Add($info); $y = $info.Bottom + 2
    }
    foreach ($wt in @($Warn | Where-Object { $_ })) {
        $wp = New-Object System.Windows.Forms.PictureBox; $wp.Size = New-Object System.Drawing.Size(16, 16); $wp.Location = New-Object System.Drawing.Point(14, ($y + 2))
        $wp.Image = New-IanitorCardIcon 'warn' 16 $IanitorTheme.Warn; $wp.BackColor = [System.Drawing.Color]::Transparent
        $wl = New-IanitorLabel -Text $wt; $wl.ForeColor = $IanitorTheme.Warn
        $wl.AutoSize = $true; $wl.MaximumSize = New-Object System.Drawing.Size(($W - 50), 0); $wl.Location = New-Object System.Drawing.Point(36, $y)
        $c.Controls.Add($wp); $c.Controls.Add($wl); $y = $wl.Bottom + 2
    }
    if ($isOff -and $Why) {
        $wl = New-IanitorLabel -Text $Why; $wl.ForeColor = $IanitorTheme.Bad
        $wl.AutoSize = $true; $wl.MaximumSize = New-Object System.Drawing.Size(($W - 28), 0); $wl.Location = New-Object System.Drawing.Point(14, $y)
        $c.Controls.Add($wl); $y = $wl.Bottom + 2
    }
    if (@($Buttons).Count) {
        $row = New-Object System.Windows.Forms.FlowLayoutPanel
        $row.FlowDirection = 'LeftToRight'; $row.WrapContents = $true; $row.AutoSize = $true; $row.AutoSizeMode = 'GrowAndShrink'
        $row.BackColor = [System.Drawing.Color]::Transparent; $row.MaximumSize = New-Object System.Drawing.Size(($W - 28), 0)
        $row.Location = New-Object System.Drawing.Point(14, ($y + 4))
        foreach ($b in $Buttons) { $row.Controls.Add($b) }
        $c.Controls.Add($row); $y = $row.Bottom + 2
    }
    $c.Height = $y + 10
    if ($Live -and -not $isOff -and $OnClick) {
        $c.Cursor = [System.Windows.Forms.Cursors]::Hand
        foreach ($x in @($c) + @($c.Controls)) {
            if ($x -is [System.Windows.Forms.ButtonBase] -or $x -is [System.Windows.Forms.FlowLayoutPanel]) { continue }   # the tool's buttons keep their own clicks
            if ($x -eq $Strip) { continue }   # the tool's own strip handles its own clicks
            $x.Cursor = [System.Windows.Forms.Cursors]::Hand
            $x.Add_Click({ param($s, $e) Invoke-IanitorCardClick $s })
        }
    }
    return $c
}

function Add-IanitorDiskList {
    param([Parameter(Mandatory = $true)]$List, [Parameter(Mandatory = $true)][int]$Width, $Items = @(),
          [Parameter(Mandatory = $true)][scriptblock]$NewCard, [int]$Y = 0, [string]$Empty = '', [switch]$Folded,
          [int]$ChosenNumber = -1, [scriptblock]$OnUnfold = $null, [scriptblock]$OffText = $null)
    $Items = @($Items | Where-Object { $_ })
    $usable = @($Items | Where-Object { -not [string](Get-IanitorDiskProp $_ 'Why') })
    $off = @($Items | Where-Object { [string](Get-IanitorDiskProp $_ 'Why') })
    $y = $Y
    $fold = $false
    if ($Folded -and $ChosenNumber -ge 0) {
        $mine = @($usable | Where-Object { [int](Get-IanitorDiskProp (Get-IanitorDiskProp $_ 'Disk') 'Number') -eq $ChosenNumber })
        if ($mine.Count) { $fold = $true; $usable = @($mine[0]) }
    }
    if (-not $usable.Count -and $Empty) {
        $l = New-IanitorLabel -Text $Empty -Dim; $l.AutoSize = $true; $l.MaximumSize = New-Object System.Drawing.Size($Width, 0); $l.Location = New-Object System.Drawing.Point(4, ($y + 4))
        $List.Controls.Add($l); $y = $l.Bottom + 8
    }
    foreach ($it in $usable) {
        $card = & $NewCard $it
        $card.Location = New-Object System.Drawing.Point(0, $y); $List.Controls.Add($card); $y += $card.Height + 8
    }
    if ($fold) {
        # 1425A: the others folded away; one button unfolds them
        $txt = 'Change disk...'
        $b = New-IanitorButton -Text $txt -Width ([System.Windows.Forms.TextRenderer]::MeasureText($txt, $IanitorTheme.UiFont).Width + 52) -Height 32
        $b.Image = New-IanitorCardIcon 'change' 16; $b.ImageAlign = 'MiddleLeft'; $b.TextImageRelation = 'ImageBeforeText'
        $b.Padding = New-Object System.Windows.Forms.Padding(6, 0, 6, 0)
        $b.Location = New-Object System.Drawing.Point(0, $y); $b.Tag = $OnUnfold
        $b.Add_Click({ param($s, $e) $script:IdcUnfold = $s.Tag; if (-not $script:IdcUnfold) { return }; $f = $s.FindForm(); if ($f -and $f.IsHandleCreated) { [void]$f.BeginInvoke([System.Windows.Forms.MethodInvoker] { & $script:IdcUnfold }) } else { & $script:IdcUnfold } })
        $List.Controls.Add($b); $y = $b.Bottom + 8
        return $y
    }
    if ($off.Count) {
        $lines = @(foreach ($it in $off) {
            if ($OffText) { [string](& $OffText $it) } else {
                $d = Get-IanitorDiskProp $it 'Disk'
                'Disk ' + (Get-IanitorDiskProp $d 'Number') + '  ' + ([string](Get-IanitorDiskProp $d 'Model')).Trim() + ' (' + (Format-IanitorDiskSize ([double](Get-IanitorDiskProp $d 'Size'))) + '): ' + [string](Get-IanitorDiskProp $it 'Why')
            }
        })
        $l = New-IanitorLabel -Text ('Cannot be used:' + "`r`n" + ($lines -join "`r`n")) -Dim
        $l.AutoSize = $true; $l.MaximumSize = New-Object System.Drawing.Size(($Width - 8), 0); $l.Location = New-Object System.Drawing.Point(4, ($y + 2))
        $List.Controls.Add($l); $y = $l.Bottom + 8
    }
    return $y
}
