<#
  IanitorHealth.ps1 - Ianitor drive-health (SMART) panel, decision 33C (SMART side; the live
  sensors and the stress test are the Sensors tool, ianitor-sensors.ps1).

  Dual role:
    - DOT-SOURCED as a library: defines Get-HealthModel / Format-HealthReport / New-HealthPanel.
      The "Disks & hardware" shell (ianitor-disks-hardware.ps1) calls New-HealthPanel to host it
      as a tab. (Decision B, 29 Nov: build the health panel embeddable and pair it with the disk
      manager in one window.)
    - RUN DIRECTLY: a standalone window / -Probe / -Save / -RenderPng, like the other own-tools.

  SMART source: the Windows Storage API already in the PE - Get-PhysicalDisk (health, media, bus)
  + Get-StorageReliabilityCounter (temperature, power-on hours, wear, uncorrected errors). No
  external binary. The reliability counters need an elevated / SYSTEM session (they run as SYSTEM
  in the PE); without it the panel degrades gracefully to health + size + bus and says so.

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1 + IanitorCommon.ps1.
#>
# PURE LIBRARY - dot-source this (defines the functions, runs no UI). The standalone
# window / -Probe / -Save / -RenderPng launcher is ianitor-health.ps1.

# ---------------------------------------------------------------------------
# Data layer
# ---------------------------------------------------------------------------

function Format-HealthHours {
    param([int]$Hours)
    if ($Hours -le 0) { return '-' }
    $days = [math]::Floor($Hours / 24)
    if ($Hours -ge 8760) { return ('{0:N1} years  ({1:N0} h)' -f ($Hours / 8760.0), $Hours) }
    return ('{0} days  ({1} h)' -f $days, $Hours)
}

function Format-HealthSize {
    param([double]$Bytes)
    if ($Bytes -ge 1TB) { return ('{0:N1} TB' -f ($Bytes / 1TB)) }
    if ($Bytes -ge 1GB) { return ('{0:N0} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -gt 0)   { return ('{0:N0} MB' -f ($Bytes / 1MB)) }
    return '-'
}

function Get-HealthModel {
    # array of per-disk health objects, purely read
    $out = @()
    $disks = @()
    try { $disks = @(Get-PhysicalDisk -ErrorAction Stop) } catch { return @() }
    # 295: by disk NUMBER (as text, disk 10 came before disk 2)
    foreach ($d in ($disks | Sort-Object { $n = 0; if ([int]::TryParse([string]$_.DeviceId, [ref]$n)) { $n } else { [int]::MaxValue } })) {
        $temp = $null; $tempMax = $null; $hours = $null; $wear = $null
        $readUnc = $null; $writeUnc = $null; $countersOk = $false
        try {
            $rc = $d | Get-StorageReliabilityCounter -ErrorAction Stop
            if ($rc) {
                $countersOk = $true
                if ($null -ne $rc.Temperature)            { $temp = [int]$rc.Temperature }
                if ($null -ne $rc.TemperatureMax)         { $tempMax = [int]$rc.TemperatureMax }
                if ($null -ne $rc.PowerOnHours)           { $hours = [int]$rc.PowerOnHours }
                if ($null -ne $rc.Wear)                   { $wear = [int]$rc.Wear }
                if ($null -ne $rc.ReadErrorsUncorrected)  { $readUnc = [int]$rc.ReadErrorsUncorrected }
                if ($null -ne $rc.WriteErrorsUncorrected) { $writeUnc = [int]$rc.WriteErrorsUncorrected }
            }
        } catch { $countersOk = $false }
        $num = $null
        try { $num = [int]$d.DeviceId } catch { $num = $d.DeviceId }
        $out += [pscustomobject]@{
            Number     = $num
            Name       = [string]$d.FriendlyName
            Media      = [string]$d.MediaType
            Bus        = [string]$d.BusType
            Health     = [string]$d.HealthStatus
            Size       = [double]$d.Size
            Temp       = $temp
            TempMax    = $tempMax
            PowerOnH   = $hours
            Wear       = $wear
            ReadUnc    = $readUnc
            WriteUnc   = $writeUnc
            CountersOk = $countersOk
        }
    }
    return $out
}

function Format-HealthReport {
    param($Model)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('Ianitor - disk health (SMART)')
    [void]$sb.AppendLine('Saved: ' + (Get-Date -Format 'yyyy-MM-dd HH:mm'))
    [void]$sb.AppendLine('Disks: ' + (@($Model).Count))
    [void]$sb.AppendLine('')
    foreach ($h in $Model) {
        [void]$sb.AppendLine(('Disk {0}  {1}  {2}  {3}  health={4}' -f $h.Number, $h.Name, (Format-HealthSize $h.Size), $h.Bus, $h.Health))
        if ($h.CountersOk) {
            if ($null -ne $h.Temp)     { [void]$sb.AppendLine('   Temperature: ' + $h.Temp + ' C') }
            if ($null -ne $h.PowerOnH) { [void]$sb.AppendLine('   Power on:    ' + (Format-HealthHours $h.PowerOnH)) }
            if ($null -ne $h.Wear)     { [void]$sb.AppendLine('   Life used:   ' + $h.Wear + ' %') }
            if ($null -ne $h.ReadUnc)  { [void]$sb.AppendLine('   Uncorrected read/write errors: ' + $h.ReadUnc + ' / ' + $h.WriteUnc) }
        } else {
            [void]$sb.AppendLine('   (temperature, hours of use and wear can be read only in IanitorPE, or in a window started as administrator)')
        }
        [void]$sb.AppendLine('')
    }
    [void]$sb.AppendLine('Health data comes from Windows itself (the Storage API). Nothing is changed.')
    return $sb.ToString()
}

# ---------------------------------------------------------------------------
# Panel (embeddable). Returns a Dock=Fill panel; -Owner parents dialogs.
# ---------------------------------------------------------------------------

function New-HealthPanel {
    param($Owner)
    . "$PSScriptRoot\IanitorTheme.ps1"
    . "$PSScriptRoot\IanitorCommon.ps1"

    $root = New-Object System.Windows.Forms.Panel
    $root.Dock = 'Fill'
    $root.BackColor = $IanitorTheme.Slate

    # Layout by docking (the 28 Nov absolute-Y + Bottom-anchor footer landed below the visible window; see IanitorDisks).
    $bottom = New-Object System.Windows.Forms.Panel
    $bottom.Dock = 'Bottom'; $bottom.Height = 76; $bottom.BackColor = $IanitorTheme.Slate

    $status = New-IanitorLabel -Text '' -Dim
    $status.MaximumSize = New-Object System.Drawing.Size(700, 0)
    $status.Location = New-Object System.Drawing.Point(22, 6)
    $bottom.Controls.Add($status)

    # 295: the "a later addition" note is gone: the live sensors and the stress test are the Sensors tool now
    $credit = New-IanitorCredit -Text 'Health data comes from Windows itself (the Storage API). Nothing is changed.'
    $credit.MaximumSize = New-Object System.Drawing.Size(710, 0)
    $credit.Location = New-Object System.Drawing.Point(22, 34)
    $bottom.Controls.Add($credit)
    $root.Controls.Add($bottom)

    $top = New-Object System.Windows.Forms.Panel
    $top.Dock = 'Top'; $top.Height = 88; $top.BackColor = $IanitorTheme.Slate

    $header = New-IanitorHeader -Text 'Disk health (SMART)'
    $header.Location = New-Object System.Drawing.Point(20, 14)
    $top.Controls.Add($header)

    $sub = New-IanitorLabel -Text 'Disk condition. Temperature, hours of use and wear can be read only in IanitorPE, or in a window started as administrator.' -Dim
    $sub.MaximumSize = New-Object System.Drawing.Size(710, 0)
    $sub.Location = New-Object System.Drawing.Point(22, 44)
    $top.Controls.Add($sub)
    $root.Controls.Add($top)

    $list = New-Object System.Windows.Forms.FlowLayoutPanel
    $list.Dock = 'Fill'
    $list.FlowDirection = 'TopDown'
    $list.WrapContents = $false
    $list.AutoScroll = $true
    $list.Padding = New-Object System.Windows.Forms.Padding(14, 2, 4, 4)
    $list.BackColor = $IanitorTheme.Slate
    $root.Controls.Add($list)
    $list.BringToFront()

    $colourFor = {
        param($h)
        # 263: anchored - "Unhealthy" contains "healthy", and painted a failing disk green
        switch -Regex ($h) {
            '^Healthy$'   { $IanitorTheme.Good; break }
            '^Warning$'   { $IanitorTheme.Warn; break }
            '^Unhealthy$' { $IanitorTheme.Bad;  break }
            default     { $IanitorTheme.TextDim }
        }
    }

    $buildCards = {
        param($model)
        $list.SuspendLayout()
        $list.Controls.Clear()
        if (@($model).Count -eq 0) {
            $list.Controls.Add((New-IanitorLabel -Text 'No disks found.' -Dim))
            $list.ResumeLayout(); return
        }
        foreach ($h in $model) {
            $card = New-IanitorCard -Width 664 -Height 120
            $cy = 8
            $name = $h.Name; if (-not $name) { $name = 'Disk ' + $h.Number }
            $title = New-IanitorLabel -Text ('Disk {0}   {1}   {2}   {3}' -f $h.Number, $name, (Format-HealthSize $h.Size), $h.Bus) -Heading
            $title.ForeColor = $IanitorTheme.Amber
            $title.Location = New-Object System.Drawing.Point(14, $cy)
            $card.Controls.Add($title)

            $hl = New-IanitorLabel -Text $h.Health -Heading
            $hl.ForeColor = (& $colourFor $h.Health)
            $hl.Location = New-Object System.Drawing.Point(540, $cy)
            $card.Controls.Add($hl)
            $cy += 26

            if ($h.CountersOk) {
                $rows = @()
                if ($null -ne $h.Temp)     { $tc = 'Text'; if ($h.Temp -ge 70) { $tc = 'Bad' } elseif ($h.Temp -ge 55) { $tc = 'Warn' }; $rows += @(,@(('Temperature:   ' + $h.Temp + ' C'), $tc)) }
                if ($null -ne $h.PowerOnH) { $rows += @(,@(('Power on:      ' + (Format-HealthHours $h.PowerOnH)), 'Text')) }
                if ($null -ne $h.Wear)     { $wc = 'Text'; if ($h.Wear -ge 90) { $wc = 'Bad' } elseif ($h.Wear -ge 70) { $wc = 'Warn' }; $rows += @(,@(('Life used:     ' + $h.Wear + ' %'), $wc)) }
                if ($null -ne $h.ReadUnc) {
                    $ec = 'Good'; if (($h.ReadUnc + $h.WriteUnc) -gt 0) { $ec = 'Bad' }
                    $rows += @(,@(('Uncorrected errors (r/w): ' + $h.ReadUnc + ' / ' + $h.WriteUnc), $ec))
                }
                foreach ($r in $rows) {
                    $rl = New-IanitorLabel -Text $r[0] -Mono
                    $rl.Font = (New-Object System.Drawing.Font('Consolas', 10))
                    switch ($r[1]) {
                        'Bad'  { $rl.ForeColor = $IanitorTheme.Bad }
                        'Warn' { $rl.ForeColor = $IanitorTheme.Warn }
                        'Good' { $rl.ForeColor = $IanitorTheme.Good }
                        default { $rl.ForeColor = $IanitorTheme.Text }
                    }
                    $rl.Location = New-Object System.Drawing.Point(16, $cy)
                    $card.Controls.Add($rl)
                    $cy += 19
                }
            } else {
                $dl = New-IanitorLabel -Text 'Temperature, hours of use and wear can be read only in IanitorPE, or in a window started as administrator.' -Dim
                $dl.MaximumSize = New-Object System.Drawing.Size(630, 0)
                $dl.Location = New-Object System.Drawing.Point(16, $cy)
                $card.Controls.Add($dl)
                $cy += $dl.PreferredSize.Height + 4
            }
            $card.Height = $cy + 10
            $card.Width = 664
            $list.Controls.Add($card)
        }
        $list.ResumeLayout()
    }

    $refreshBtn = New-IanitorButton -Text 'Refresh' -Width 100 -Height 28
    $refreshBtn.Location = New-Object System.Drawing.Point(500, 14)
    $refreshBtn.Anchor = 'Top,Right'
    $refreshBtn.Add_Click({ & $buildCards (Get-HealthModel); $status.Text = ('Read again at ' + (Get-Date).ToString('HH:mm') + '.') }.GetNewClosure())
    $root.Controls.Add($refreshBtn)

    $saveBtn = New-IanitorButton -Text 'Save report...' -Width 120 -Height 28
    $saveBtn.Location = New-Object System.Drawing.Point(604, 14)
    $saveBtn.Anchor = 'Top,Right'
    $saveBtn.Add_Click({
        try {
            $dlg = New-Object System.Windows.Forms.SaveFileDialog
            $dlg.Title = 'Save disk health report'; $dlg.Filter = 'Text file (*.txt)|*.txt'; $dlg.FileName = 'disk-health.txt'
            if ($dlg.ShowDialog($Owner) -eq [System.Windows.Forms.DialogResult]::OK) {
                (Format-HealthReport -Model (Get-HealthModel)) | Out-File -FilePath $dlg.FileName -Encoding UTF8
                $status.ForeColor = $IanitorTheme.Good; $status.Text = 'Saved to ' + $dlg.FileName
            }
        } catch { $status.ForeColor = $IanitorTheme.Bad; $status.Text = 'Could not save the report. Pick another folder, or another drive.' }
    }.GetNewClosure())
    $root.Controls.Add($saveBtn)

    & $buildCards (Get-HealthModel)
    return $root
}

# End of IanitorHealth.ps1 library.
