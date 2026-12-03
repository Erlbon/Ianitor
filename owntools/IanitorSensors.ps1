# PURE LIBRARY - dot-source this (defines the functions, runs no UI). The standalone
# window / -Probe / -RenderPng launcher is ianitor-sensors.ps1; the "Disks & hardware"
# shell hosts New-SensorsPanel as its third tab.
#
# IanitorSensors.ps1 - Ianitor sensors & CPU-stress panel (decision 33C, the driver-gated side
# of the health panel).
#
# Degrade-gracefully design (never silently):
#   - DETAILED sensors (per-core temps, voltages, fans, clocks, power, load) come from LibreHardwareMonitorLib
#       (MPL-2.0) with the PawnIO driver, through IanitorLhm.ps1 (LibreHW feature thread, 1 Dec 2026; step zero passed
#       in the PE: PawnIO installs silently and runs with Secure Boot on). In the PE the driver installs on its own the
#       first time this tab is shown (RAM only, gone at reboot); on a normal Windows only with the "Install sensor driver"
#       button. A strip at the top always says which state it is in.
#   - Temperatures from the ACPI thermal zones via the OS need NO driver:
#       Win32_PerfFormattedData_Counters_ThermalZoneInformation (works unelevated) and, under a
#       SYSTEM session, MSAcpi_ThermalZoneTemperature (more zones). They show in every state.
#   - The CPU stress test is pure user-mode (spins worker runspaces) and ALWAYS works; the live
#       temperature climbing beside it is the real read-out (the hottest CPU sensor when LHM is on).

if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'IanitorLhm.ps1')) { . (Join-Path $PSScriptRoot 'IanitorLhm.ps1') }

# Decision 198 default A: in the PE the sensor driver installs on its own at the first view of the tab.
$script:LhmAutoInstallInPe = $true

# ---------------------------------------------------------------------------
# Temperature sources
# ---------------------------------------------------------------------------

function Get-AcpiTemps {
    # returns an array of @{ Zone=<label>; TempC=<double>; Source='ACPI' }, best-effort, no driver.
    $out = @()
    # 1) Perf-counter thermal zone - driver-free, works unelevated
    try {
        $tz = Get-CimInstance -ClassName Win32_PerfFormattedData_Counters_ThermalZoneInformation -ErrorAction Stop
        foreach ($z in @($tz)) {
            $c = $null
            if ($z.HighPrecisionTemperature -gt 0) { $c = [math]::Round(($z.HighPrecisionTemperature / 10.0) - 273.15, 1) }
            elseif ($z.Temperature -gt 0)          { $c = [math]::Round($z.Temperature - 273.15, 1) }
            if ($null -ne $c -and $c -gt -50 -and $c -lt 150) {
                $name = [string]$z.Name; if (-not $name) { $name = 'Thermal zone' }
                $out += @{ Zone = $name; TempC = $c; Source = 'ACPI' }
            }
        }
    } catch {}
    # 2) MSAcpi thermal zone - more zones, needs a SYSTEM session (root/wmi)
    if (@($out).Count -eq 0) {
        try {
            $ms = Get-CimInstance -Namespace root/wmi -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction Stop
            foreach ($z in @($ms)) {
                $c = [math]::Round(($z.CurrentTemperature / 10.0) - 273.15, 1)
                if ($c -gt -50 -and $c -lt 150) {
                    $name = [string]$z.InstanceName; if (-not $name) { $name = 'Thermal zone' }
                    $out += @{ Zone = $name; TempC = $c; Source = 'ACPI' }
                }
            }
        } catch {}
    }
    return $out
}

function Get-SensorTemps {
    # ACPI zones + (when the sensor driver is already installed) every LHM temperature. Used by -Probe / -Save; it
    # never installs the driver itself.
    $out = @(Get-AcpiTemps)
    if (Get-Command Open-IanitorLhm -ErrorAction SilentlyContinue) {
        if (-not $script:LhmComputer -and (Get-PawnIoVersion) -and (Find-IanitorLhm)) { Open-IanitorLhm }
        if ($script:LhmComputer) {
            foreach ($g in @(Get-LhmSnapshot)) {
                foreach ($s in $g.Sensors) {
                    if ($s.Type -eq 'Temperature' -and $null -ne $s.Value) {
                        $out += @{ Zone = ($g.Name + ' - ' + $s.Name); TempC = [math]::Round([double]$s.Value, 1); Source = 'LHM' }
                    }
                }
            }
        }
    }
    return $out
}

function Get-TempColourName {
    param([double]$C)
    if ($C -ge 90) { return 'Bad' }
    if ($C -ge 80) { return 'Warn' }
    return 'Text'
}

function Format-SensorReport {
    param($Temps)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('Ianitor - sensors')
    [void]$sb.AppendLine('Saved: ' + (Get-Date -Format 'yyyy-MM-dd HH:mm'))
    [void]$sb.AppendLine('CPU logical cores: ' + [Environment]::ProcessorCount)
    [void]$sb.AppendLine('')
    if (@($Temps).Count -eq 0) {
        [void]$sb.AppendLine('No temperature sensor readable (no ACPI thermal zone, no sensor driver).')
    } else {
        foreach ($t in $Temps) { [void]$sb.AppendLine([string]::Format([System.Globalization.CultureInfo]::InvariantCulture, '   {0}: {1} C  ({2})', $t.Zone, $t.TempC, $t.Source)) }
    }
    [void]$sb.AppendLine('')
    if ((Get-Command Format-LhmReport -ErrorAction SilentlyContinue) -and $script:LhmComputer) {
        [void]$sb.AppendLine((Format-LhmReport -Snap (Get-LhmSnapshot)))
    }
    [void]$sb.AppendLine('Sources: ACPI thermal zones via the OS (driver-free); detailed sensors from LibreHardwareMonitorLib')
    [void]$sb.AppendLine('(MPL-2.0, github.com/LibreHardwareMonitor) with the PawnIO driver (GPL-2.0, pawnio.eu), when installed.')
    return $sb.ToString()
}

# ---------------------------------------------------------------------------
# CPU stress (user-mode worker runspaces; always works, no driver)
# ---------------------------------------------------------------------------

$script:SnStress = $null   # @{ Workers; Sync; Started; Count } when running

# 292: the stress test stops by itself after 10 minutes, and at once when the CPU reaches 100 C (a rescue tool for weak
# PCs: a dead fan must not cook the CPU while nobody watches). The workers also stop on their own a little after the
# time limit, even if the window hangs.
$script:SnStressMaxSec = 600
$script:SnStressMaxC = 100

function Get-IanitorStressLimit {
    # '' while the test may go on; else why it must stop now (plain words). $TempC: the hottest CPU reading, or $null.
    param($TempC = $null)
    if (-not $script:SnStress) { return '' }
    if ($null -ne $TempC -and [double]$TempC -ge $script:SnStressMaxC) {
        return ([string]::Format([System.Globalization.CultureInfo]::InvariantCulture, 'The stress test stopped itself: the CPU reached {0:0} C. Let it cool down and check the cooler and fan.', [double]$TempC))
    }
    if (((Get-Date) - $script:SnStress.Started).TotalSeconds -ge $script:SnStressMaxSec) {
        return ('The stress test stopped by itself after ' + [int]($script:SnStressMaxSec / 60) + ' minutes (the time limit). Start it again for another run.')
    }
    return ''
}

function Start-IanitorStress {
    param([int]$Threads = 0)
    if ($script:SnStress) { return }
    $n = $Threads
    if ($n -le 0) { $n = [Environment]::ProcessorCount }
    $sync = [hashtable]::Synchronized(@{ Stop = $false; Until = [DateTime]::UtcNow.AddSeconds($script:SnStressMaxSec + 30).Ticks })
    $workers = @()
    for ($i = 0; $i -lt $n; $i++) {
        $rs = [runspacefactory]::CreateRunspace(); $rs.Open()
        $rs.SessionStateProxy.SetVariable('sync', $sync)
        $ps = [powershell]::Create(); $ps.Runspace = $rs
        [void]$ps.AddScript('$x = 0.0; while (-not $sync.Stop -and [DateTime]::UtcNow.Ticks -lt $sync.Until) { for ($j = 0; $j -lt 200000; $j++) { $x += [math]::Sqrt($j + 1) } }')
        $handle = $ps.BeginInvoke()
        $workers += [pscustomobject]@{ PS = $ps; RS = $rs; Handle = $handle }
    }
    $script:SnStress = @{ Workers = $workers; Sync = $sync; Started = (Get-Date); Count = $n }
}

function Stop-IanitorStress {
    if (-not $script:SnStress) { return }
    $script:SnStress.Sync.Stop = $true
    foreach ($w in $script:SnStress.Workers) {
        try { $w.PS.EndInvoke($w.Handle) } catch {}
        try { $w.PS.Dispose() } catch {}
        try { $w.RS.Close(); $w.RS.Dispose() } catch {}
    }
    $script:SnStress = $null
}

function Test-IanitorStressing { return ($null -ne $script:SnStress) }

function Format-IanitorStressStatus {
    # 1084: "Running on 4 threads, 12 seconds. It stops by itself after 10 minutes or at 100 C." (one text for both windows)
    param([int]$Threads, [int]$Seconds)
    if ($Seconds -lt 60) { $t = [string]$Seconds + $(if ($Seconds -eq 1) { ' second' } else { ' seconds' }) }
    else { $t = [string][int][Math]::Floor($Seconds / 60) + ' min ' + [string]($Seconds % 60) + ' s' }
    return ('Running on ' + $Threads + ' threads, ' + $t + '. It stops by itself after ' + [int]($script:SnStressMaxSec / 60) + ' minutes or at ' + $script:SnStressMaxC + ' C.')
}

# ---------------------------------------------------------------------------
# Icons (own line drawings, the same set as the hardware-tool mockups; drawn with GDI+, nothing to ship)
# ---------------------------------------------------------------------------

function New-SnIcon {
    param([string]$Kind, [int]$Size = 18, $Color = $IanitorTheme.Amber)
    $bmp = New-Object System.Drawing.Bitmap($Size, $Size)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $g.ScaleTransform(($Size / 24.0), ($Size / 24.0))
    $p = New-Object System.Drawing.Pen($Color, 1.8)
    $p.StartCap = 'Round'; $p.EndCap = 'Round'; $p.LineJoin = 'Round'
    $L = { param($a, $b, $c, $d) $g.DrawLine($p, [single]$a, [single]$b, [single]$c, [single]$d) }
    switch ($Kind) {
        'cpu' {
            $g.DrawRectangle($p, 6, 6, 12, 12); $g.DrawRectangle($p, 9.5, 9.5, 5, 5)
            foreach ($v in 9, 15) { & $L $v 2 $v 6; & $L $v 18 $v 22; & $L 2 $v 6 $v; & $L 18 $v 22 $v }
        }
        'board' {
            $g.DrawRectangle($p, 3, 3, 18, 18); $g.DrawRectangle($p, 7, 7, 5, 5)
            & $L 15 7 17 7; & $L 15 10 17 10; & $L 7 16 17 16; & $L 12 12 12 16; & $L 17 12 17 16
        }
        'memory' {
            $g.DrawRectangle($p, 2, 7, 20, 9)
            foreach ($v in 6, 10, 14, 18) { & $L $v 10 $v 13 }
            foreach ($v in 5, 9, 15, 19) { & $L $v 16 $v 19 }
        }
        'gpu' { $g.DrawRectangle($p, 2, 4, 20, 13); & $L 8 21 16 21; & $L 12 17 12 21 }
        'storage' {
            $g.DrawEllipse($p, 4, 3, 16, 6); & $L 4 6 4 18; & $L 20 6 20 18
            $g.DrawArc($p, 4, 15, 16, 6, 0, 180); $g.DrawArc($p, 4, 9, 16, 6, 0, 180)
        }
        'temp' { $g.DrawRectangle($p, 10, 2, 4, 12); $g.DrawEllipse($p, 8, 13, 8, 8); & $L 12 8 12 16 }
        'fan' {
            $g.DrawEllipse($p, 10, 10, 4, 4)
            $g.DrawEllipse($p, 10.5, 2, 5, 8); $g.DrawEllipse($p, 14, 10.5, 8, 5)
            $g.DrawEllipse($p, 8.5, 14, 5, 8); $g.DrawEllipse($p, 2, 8.5, 8, 5)
        }
        'battery' { $g.DrawRectangle($p, 2, 7, 18, 10); $g.DrawRectangle($p, 20, 10, 2, 4); & $L 6 10 6 14; & $L 10 10 10 14 }
        'flame' {
            $pts = [System.Drawing.PointF[]]@(
                (New-Object System.Drawing.PointF(12, 22)), (New-Object System.Drawing.PointF(6, 17)),
                (New-Object System.Drawing.PointF(7, 10)), (New-Object System.Drawing.PointF(10, 12)),
                (New-Object System.Drawing.PointF(11, 6)), (New-Object System.Drawing.PointF(14, 2)),
                (New-Object System.Drawing.PointF(15, 9)), (New-Object System.Drawing.PointF(18, 12)),
                (New-Object System.Drawing.PointF(18, 17)))
            $g.DrawClosedCurve($p, $pts, 0.4, [System.Drawing.Drawing2D.FillMode]::Alternate)
        }
        'chip' { $g.DrawRectangle($p, 4, 4, 16, 16); & $L 8 9 16 9; & $L 8 12 16 12; & $L 8 15 13 15 }
        default { $g.DrawRectangle($p, 4, 4, 16, 16) }
    }
    $p.Dispose(); $g.Dispose()
    return $bmp
}

function New-SnIconBox {
    param([string]$Kind, [int]$Size = 18, $Color = $IanitorTheme.Amber)
    $pb = New-Object System.Windows.Forms.PictureBox
    $pb.Size = New-Object System.Drawing.Size($Size, $Size)
    $pb.Image = New-SnIcon -Kind $Kind -Size $Size -Color $Color
    $pb.BackColor = [System.Drawing.Color]::Transparent
    $pb.Margin = New-Object System.Windows.Forms.Padding(0, 3, 8, 0)
    return $pb
}

# ---------------------------------------------------------------------------
# Panel (embeddable)
# ---------------------------------------------------------------------------

function New-SensorsPanel {
    param($Owner)
    . "$PSScriptRoot\IanitorTheme.ps1"
    . "$PSScriptRoot\IanitorCommon.ps1"

    # The timer and the buttons reach their controls through $script: variables, NOT .GetNewClosure(): a closure runs in
    # its own module scope, where a plain block could not see the panel's controls ("You cannot call a method on a
    # null-valued expression" every 1.5 s, VM 30 Nov, even on the Disks tab). Same pattern as IanitorDisks.ps1.
    $script:SnMaxTemp = $null
    $script:SnSig = ''
    $script:SnCells = @{}
    $script:SnWide = New-Object System.Collections.ArrayList    # controls whose Width follows the page
    $script:SnWrap = New-Object System.Collections.ArrayList    # labels whose MaximumSize follows the page

    $root = New-Object System.Windows.Forms.Panel
    $root.Dock = 'Fill'; $root.BackColor = $IanitorTheme.Slate; $root.AutoScroll = $true
    $script:SnRoot = $root

    # the page: one column that grows; the panel scrolls as one (no inner scroll boxes)
    $page = New-Object System.Windows.Forms.FlowLayoutPanel
    $page.FlowDirection = 'TopDown'; $page.WrapContents = $false
    $page.AutoSize = $true; $page.AutoSizeMode = 'GrowAndShrink'
    $page.Location = New-Object System.Drawing.Point(20, 14); $page.BackColor = $IanitorTheme.Slate
    $root.Controls.Add($page)

    $header = New-IanitorHeader -Text 'Sensors and stress'
    $header.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 6); [void]$page.Controls.Add($header)

    $sub = New-IanitorLabel -Text 'Live temperatures, fan speeds, voltages and clock speeds, plus a CPU stress test. Basic temperatures need no driver. Detailed sensors need the PawnIO driver.' -Dim
    $sub.Margin = New-Object System.Windows.Forms.Padding(2, 0, 0, 10); [void]$page.Controls.Add($sub); [void]$script:SnWrap.Add($sub)

    # --- driver strip: a dot, plain words, and a button whenever there is something to do ---
    $strip = New-Object System.Windows.Forms.Panel
    $strip.BackColor = $IanitorTheme.SlateRise; $strip.Height = 48
    $strip.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 14)
    $dot = New-Object System.Windows.Forms.Panel
    $dot.Size = New-Object System.Drawing.Size(14, 14); $dot.Location = New-Object System.Drawing.Point(14, 18); $dot.BackColor = $IanitorTheme.SlateRise
    $script:SnDotColor = $IanitorTheme.TextDim
    $dot.Add_Paint({
        param($s, $e)
        $e.Graphics.SmoothingMode = 'AntiAlias'
        $br = New-Object System.Drawing.SolidBrush($script:SnDotColor)
        $e.Graphics.FillEllipse($br, 1, 1, 11, 11); $br.Dispose()
    })
    $stripText = New-IanitorLabel -Text 'Looking for the sensor driver ...'
    $stripText.Location = New-Object System.Drawing.Point(36, 13)
    $installBtn = New-IanitorButton -Text 'Install sensor driver' -Width 170 -Height 30
    $installBtn.Visible = $false
    $strip.Controls.AddRange(@($dot, $stripText, $installBtn))
    [void]$page.Controls.Add($strip); [void]$script:SnWide.Add($strip)
    $script:SnStrip = $strip; $script:SnDot = $dot; $script:SnStripText = $stripText; $script:SnInstallBtn = $installBtn

    # --- sensors: one block per component ---
    $sensHead = New-Object System.Windows.Forms.FlowLayoutPanel
    $sensHead.AutoSize = $true; $sensHead.AutoSizeMode = 'GrowAndShrink'; $sensHead.WrapContents = $false; $sensHead.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 6)
    $sensHead.Controls.Add((New-SnIconBox -Kind 'temp'))
    $sensHead.Controls.Add((New-IanitorLabel -Text 'Sensors' -Heading))
    [void]$page.Controls.Add($sensHead)

    $sensBox = New-Object System.Windows.Forms.FlowLayoutPanel
    $sensBox.FlowDirection = 'TopDown'; $sensBox.WrapContents = $false
    $sensBox.AutoSize = $true; $sensBox.AutoSizeMode = 'GrowAndShrink'; $sensBox.BackColor = $IanitorTheme.Slate
    $sensBox.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 12)
    [void]$page.Controls.Add($sensBox)
    $script:SnSensBox = $sensBox

    # --- stress ---
    $stressHead = New-Object System.Windows.Forms.FlowLayoutPanel
    $stressHead.AutoSize = $true; $stressHead.AutoSizeMode = 'GrowAndShrink'; $stressHead.WrapContents = $false; $stressHead.Margin = New-Object System.Windows.Forms.Padding(0, 6, 0, 4)
    $stressHead.Controls.Add((New-SnIconBox -Kind 'flame'))
    $stressHead.Controls.Add((New-IanitorLabel -Text ('CPU stress test   (' + [Environment]::ProcessorCount + ' threads)') -Heading))
    [void]$page.Controls.Add($stressHead)

    $stressInfo = New-IanitorLabel -Text 'Loads every thread to make temperatures rise so you can watch them and spot throttling or a failing cooler. Stop any time; it stops by itself after 10 minutes, or when the CPU reaches 100 C.' -Dim
    $stressInfo.Margin = New-Object System.Windows.Forms.Padding(2, 0, 0, 8); [void]$page.Controls.Add($stressInfo); [void]$script:SnWrap.Add($stressInfo)

    $btnRow = New-Object System.Windows.Forms.FlowLayoutPanel
    # 291: AutoSizeMode GrowAndShrink on the three AutoSize rows (GrowOnly kept 200x100 and covered what was below)
    $btnRow.AutoSize = $true; $btnRow.AutoSizeMode = 'GrowAndShrink'; $btnRow.WrapContents = $false; $btnRow.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 8)
    $startBtn = New-IanitorButton -Text 'Start stress test' -Width 150 -Height 30
    $stopBtn = New-IanitorButton -Text 'Stop' -Width 100 -Height 30
    $stopBtn.Enabled = $false; $stopBtn.ForeColor = $IanitorTheme.TextDim
    $copyBtn = New-IanitorButton -Text 'Copy as text' -Width 130 -Height 30
    foreach ($b in @($startBtn, $stopBtn, $copyBtn)) { $b.Margin = New-Object System.Windows.Forms.Padding(0, 0, 10, 0); $btnRow.Controls.Add($b) }
    [void]$page.Controls.Add($btnRow)

    $stressStat = New-IanitorLabel -Text 'Idle.' -Dim
    $stressStat.Margin = New-Object System.Windows.Forms.Padding(2, 0, 0, 16); [void]$page.Controls.Add($stressStat); [void]$script:SnWrap.Add($stressStat)

    $credit = New-IanitorCredit -Text 'Detailed sensors: LibreHardwareMonitorLib 0.9.6 (MPL-2.0, source: github.com/LibreHardwareMonitor/LibreHardwareMonitor) with the PawnIO driver (GPL-2.0, pawnio.eu). Thermal zones: ACPI via the OS. Stress: user-mode worker threads.'
    $credit.Margin = New-Object System.Windows.Forms.Padding(2, 0, 0, 12); [void]$page.Controls.Add($credit); [void]$script:SnWrap.Add($credit)

    $script:SnStressStat = $stressStat; $script:SnStartBtn = $startBtn; $script:SnStopBtn = $stopBtn

    # --- width: everything follows the panel's width ---
    $script:SnApplyWidth = {
        $w = [Math]::Max(480, $script:SnRoot.ClientSize.Width - 44)
        $flip = ($script:SnPageW -and (($script:SnPageW -lt 660) -ne ($w -lt 660)))
        $script:SnPageW = $w
        foreach ($c in $script:SnWrap) { $c.MaximumSize = New-Object System.Drawing.Size($w, 0) }
        foreach ($c in $script:SnWide) { $c.Width = $w }
        & $script:SnLayoutStrip
        if ($flip -and $script:SnRefresh) { $script:SnSig = ''; & $script:SnRefresh }   # narrow <-> wide: rebuild the tables
    }
    $script:SnLayoutStrip = {
        $w = $script:SnStrip.Width
        $btnW = 0; if ($script:SnInstallBtn.Visible) { $btnW = $script:SnInstallBtn.Width + 16 }
        $script:SnStripText.MaximumSize = New-Object System.Drawing.Size([Math]::Max(200, $w - 50 - $btnW), 0)
        $h = [Math]::Max(48, $script:SnStripText.PreferredHeight + 26)
        $script:SnStrip.Height = $h
        $script:SnDot.Top = [int](($h - 14) / 2)
        $script:SnStripText.Top = [int](($h - $script:SnStripText.Height) / 2)
        $script:SnInstallBtn.Location = New-Object System.Drawing.Point(($w - $script:SnInstallBtn.Width - 12), [int](($h - 30) / 2))
    }
    $root.Add_Resize({ & $script:SnApplyWidth })

    # --- the driver strip's words for each state ---
    $script:SnShowState = {
        $st = 'Unknown'; $det = ''
        if (Get-Command Initialize-IanitorLhm -ErrorAction SilentlyContinue) { $st = $script:LhmState; $det = $script:LhmDetail }
        else { $st = 'NoLib' }
        $col = $IanitorTheme.TextDim; $txt = ''; $btn = ''
        switch ($st) {
            'Unknown'       { $txt = 'Looking for the sensor driver ...' }
            'Installing'    { $col = $IanitorTheme.Warn; $txt = 'Installing the sensor driver. It stays only until you restart.' }
            'Ready'         { $col = $IanitorTheme.Good; $txt = 'Detailed sensors on: LibreHardwareMonitor with the PawnIO driver (' + $det + '). Updated every 2 seconds.' }
            'NeedDriver'    { $col = $IanitorTheme.Warn; $btn = 'Install sensor driver'
                              $txt = 'Detailed sensors need the PawnIO driver, which is not installed on this Windows. The button installs it (administrator rights needed; it stays installed until you remove it in Apps).' }
            'InstallFailed' { $col = $IanitorTheme.Bad; $btn = 'Try again'
                              $txt = 'The sensor driver did not install. ' + $det + ' Only the thermal zones below are shown.' }
            'Driverless'    { $col = $IanitorTheme.Warn
                              $txt = 'The sensor driver is not available, so only the sensors Windows gives without it are shown (disks, memory, some graphics cards).' }
            'LibFailed'     { $col = $IanitorTheme.Bad; $txt = 'The sensor program did not start: ' + $det + ' Only the thermal zones below are shown.' }
            default         { $txt = 'Detailed sensors are not in this stick. Temperatures from Windows are still shown.' }
        }
        $script:SnDotColor = $col; $script:SnDot.Invalidate()
        $script:SnStripText.Text = $txt
        if ($btn) { $script:SnInstallBtn.Text = $btn; $script:SnInstallBtn.Visible = $true } else { $script:SnInstallBtn.Visible = $false }
        & $script:SnLayoutStrip
    }

    # --- one table per component; rebuilt only when the set of sensors changes, otherwise only the numbers change ---
    $script:SnNewCell = {
        param([string]$Text, [switch]$Right, [switch]$Mono, [switch]$Dim, [switch]$Bold)
        $l = New-IanitorLabel -Text $Text
        if ($Mono) { $l.Font = $IanitorTheme.MonoFont }
        if ($Bold) { $l.Font = $IanitorTheme.UiFontBold; $l.ForeColor = $IanitorTheme.WhiteWarm }
        if ($Dim)  { $l.ForeColor = $IanitorTheme.TextDim }
        $l.AutoSize = $false; $l.Dock = 'Fill'; $l.Margin = New-Object System.Windows.Forms.Padding(0)
        if ($Right) { $l.TextAlign = 'MiddleRight' } else { $l.TextAlign = 'MiddleLeft' }
        return $l
    }
    $script:SnBuild = {
        param($Groups)
        $box = $script:SnSensBox
        $box.SuspendLayout()
        foreach ($c in @($box.Controls)) { [void]$script:SnWide.Remove($c); $c.Dispose() }
        $box.Controls.Clear(); $script:SnCells = @{}
        if (@($Groups).Count -eq 0) {
            $none = New-IanitorLabel -Text 'No sensor can be read here. In a virtual machine this is normal: Hyper-V has no temperature or fan sensors.' -Dim
            $none.MaximumSize = New-Object System.Drawing.Size($script:SnPageW, 0); [void]$box.Controls.Add($none)
        }
        foreach ($g in @($Groups)) {
            $rows = @($g.Sensors).Count
            $t = New-Object System.Windows.Forms.TableLayoutPanel
            $t.ColumnCount = 5; $t.RowCount = $rows + 1
            # narrow page (under 660 px): the Kind and Min columns go (Now and Max stay) and the numbers get less room,
            # so the names stay readable (Erlend 249A, 2 Dec 2026)
            $kindW = 110; $valW = 118; $minW = 118
            if ($script:SnPageW -lt 660) { $kindW = 0; $valW = 92; $minW = 0 }
            [void]$t.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 100)))
            [void]$t.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Absolute', $kindW)))
            [void]$t.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Absolute', $valW)))
            [void]$t.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Absolute', $minW)))
            [void]$t.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Absolute', $valW)))
            for ($r = 0; $r -le $rows; $r++) { [void]$t.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Absolute', 25))) }
            $t.Width = $script:SnPageW; $t.Height = ($rows + 1) * 25 + 8
            $t.BackColor = $IanitorTheme.SlateRise; $t.Padding = New-Object System.Windows.Forms.Padding(12, 2, 12, 4)
            $t.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 10)
            # header row: icon + component name, then the column names
            $hd = New-Object System.Windows.Forms.FlowLayoutPanel
            $hd.WrapContents = $false; $hd.Dock = 'Fill'; $hd.Margin = New-Object System.Windows.Forms.Padding(0)
            $hd.Controls.Add((New-SnIconBox -Kind $g.Kind -Size 18))
            $nl = & $script:SnNewCell $g.Name -Bold; $nl.AutoSize = $true; $nl.Dock = 'None'; $nl.Margin = New-Object System.Windows.Forms.Padding(0, 3, 0, 0)
            $hd.Controls.Add($nl)
            $t.Controls.Add($hd, 0, 0); $t.SetColumnSpan($hd, 2)     # a long component name may run over the Kind column
            $t.Controls.Add((& $script:SnNewCell 'Now' -Right -Dim), 2, 0)
            $t.Controls.Add((& $script:SnNewCell 'Min' -Right -Dim), 3, 0)
            $t.Controls.Add((& $script:SnNewCell 'Max' -Right -Dim), 4, 0)
            $r = 1
            foreach ($s in $g.Sensors) {
                $t.Controls.Add((& $script:SnNewCell $s.Name), 0, $r)
                $t.Controls.Add((& $script:SnNewCell (Get-SnKindWord $s.Type) -Dim), 1, $r)
                $now = & $script:SnNewCell '' -Right -Mono; $mn = & $script:SnNewCell '' -Right -Mono -Dim; $mx = & $script:SnNewCell '' -Right -Mono -Dim
                $t.Controls.Add($now, 2, $r); $t.Controls.Add($mn, 3, $r); $t.Controls.Add($mx, 4, $r)
                $script:SnCells[$g.Id + '|' + $s.Id] = @{ Now = $now; Min = $mn; Max = $mx; Type = $s.Type }
                $r++
            }
            [void]$box.Controls.Add($t); [void]$script:SnWide.Add($t)
        }
        $box.ResumeLayout()
    }
    $script:SnFill = {
        param($Groups)
        foreach ($g in @($Groups)) {
            foreach ($s in $g.Sensors) {
                $c = $script:SnCells[$g.Id + '|' + $s.Id]; if (-not $c) { continue }
                $a = Format-SnValue $s.Type $s.Value; if ($c.Now.Text -ne $a) { $c.Now.Text = $a }
                $b = Format-SnValue $s.Type $s.Min;   if ($c.Min.Text -ne $b) { $c.Min.Text = $b }
                $d = Format-SnValue $s.Type $s.Max;   if ($c.Max.Text -ne $d) { $c.Max.Text = $d }
                if ($s.Type -eq 'Temperature' -and $null -ne $s.Value) {
                    switch (Get-TempColourName ([double]$s.Value)) {
                        'Bad'   { $c.Now.ForeColor = $IanitorTheme.Bad }
                        'Warn'  { $c.Now.ForeColor = $IanitorTheme.Warn }
                        default { $c.Now.ForeColor = $IanitorTheme.Text }
                    }
                }
            }
        }
    }

    # --- one refresh: ACPI zones always, LHM groups when open ---
    $script:SnRefresh = {
        $groups = @()
        if ($script:LhmComputer) { $groups += @(Get-LhmSnapshot) }
        $acpi = @(Get-AcpiTemps)
        if ($acpi.Count -gt 0) {
            $ss = @(); $i = 0
            foreach ($z in $acpi) { $ss += [pscustomobject]@{ Id = ('acpi' + $i); Name = $z.Zone; Type = 'Temperature'; Value = $z.TempC; Min = $null; Max = $null }; $i++ }
            $groups += [pscustomobject]@{ Id = 'acpi'; Name = 'Thermal zones (ACPI, no driver)'; Kind = 'temp'; Sensors = $ss }
        }
        $sig = (@($groups | ForEach-Object { $g = $_; $g.Id + ':' + (@($g.Sensors | ForEach-Object { $_.Id }) -join ',') }) -join ';')
        if ($sig -ne $script:SnSig -or $script:SnSensBox.Controls.Count -eq 0) { & $script:SnBuild $groups; $script:SnSig = $sig }
        & $script:SnFill $groups
        # the stress read-out: hottest CPU sensor when LHM gives one, else the hottest thermal zone
        $pk = $null
        if (Get-Command Get-LhmCpuPeak -ErrorAction SilentlyContinue) { $pk = Get-LhmCpuPeak $groups }
        if ($null -eq $pk) { foreach ($z in $acpi) { if ($null -eq $pk -or $z.TempC -gt $pk) { $pk = $z.TempC } } }
        $script:SnNowTemp = $pk
        if ($null -ne $pk -and ($null -eq $script:SnMaxTemp -or $pk -gt $script:SnMaxTemp)) { $script:SnMaxTemp = $pk }
    }

    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 300                                    # the first tick comes quickly; then every 2 s
    $script:SnTimer = $timer
    $timer.Add_Tick({
        if (-not $script:SnRoot.Visible) {                   # another tab is showing: no sensor work, but the time limit holds (292)
            if (Test-IanitorStressing) { $why = Get-IanitorStressLimit; if ($why) { & $script:SnStopStress $why } }
            return
        }
        if ($script:SnTimer.Interval -ne 2000) { $script:SnTimer.Interval = 2000 }
        if (Get-Command Initialize-IanitorLhm -ErrorAction SilentlyContinue) {
            if ($script:LhmState -eq 'Unknown') {
                Initialize-IanitorLhm -AutoInstall:((Test-IanitorInPe) -and $script:LhmAutoInstallInPe)
                & $script:SnShowState
                $script:SnRoot.AutoScrollPosition = New-Object System.Drawing.Point(0, 0)   # focus on a lower button scrolled it down
            } elseif ($script:LhmState -eq 'Installing') {
                if (Update-IanitorLhmInstall) { & $script:SnShowState }
            }
        }
        & $script:SnRefresh
        if (Test-IanitorStressing) {
            $el = [int]((Get-Date) - $script:SnStress.Started).TotalSeconds
            $mx = ''
            if ($null -ne $script:SnNowTemp) { $mx = '   now ' + $script:SnNowTemp + ' C' }
            if ($null -ne $script:SnMaxTemp) { $mx += '   peak ' + $script:SnMaxTemp + ' C' }
            $script:SnStressStat.ForeColor = $IanitorTheme.Warn
            $script:SnStressStat.Text = ((Format-IanitorStressStatus -Threads $script:SnStress.Count -Seconds $el) + $mx)
            $why = Get-IanitorStressLimit $script:SnNowTemp      # 292
            if ($why) { & $script:SnStopStress $why }
        }
    })

    # one way to stop, for the button and for the limits (292). $Why: '' when the user pressed Stop.
    $script:SnOwner = $Owner
    $script:SnOwnerTitle = $(if ($Owner) { [string]$Owner.Text } else { '' })
    $script:SnStopStress = {
        param([string]$Why)
        Stop-IanitorStress
        $script:SnStartBtn.Enabled = $true; $script:SnStartBtn.ForeColor = $IanitorTheme.Text
        $script:SnStopBtn.Enabled = $false; $script:SnStopBtn.ForeColor = $IanitorTheme.TextDim
        if ($script:SnOwner) { $script:SnOwner.Text = $script:SnOwnerTitle }
        $pk = ''; if ($null -ne $script:SnMaxTemp) { $pk = '   peak was ' + $script:SnMaxTemp + ' C' }
        if ($Why) {
            $script:SnStressStat.ForeColor = $IanitorTheme.Bad; $script:SnStressStat.Text = $Why + $pk
            [void][System.Windows.Forms.MessageBox]::Show($Why, 'Stress test stopped')
        } else { $script:SnStressStat.ForeColor = $IanitorTheme.TextDim; $script:SnStressStat.Text = 'Stopped.' + $pk }
    }

    $installBtn.Add_Click({
        $script:SnInstallBtn.Visible = $false
        Start-IanitorPawnIoInstall
        & $script:SnShowState
    })

    $startBtn.Add_Click({
        Start-IanitorStress
        $script:SnMaxTemp = $null
        $script:SnStartBtn.Enabled = $false; $script:SnStartBtn.ForeColor = $IanitorTheme.TextDim
        $script:SnStopBtn.Enabled = $true; $script:SnStopBtn.ForeColor = $IanitorTheme.Text
        $script:SnStressStat.ForeColor = $IanitorTheme.Warn; $script:SnStressStat.Text = 'Starting...'
        if ($script:SnOwner) { $script:SnOwner.Text = $script:SnOwnerTitle + '  [Stress test is running]' }   # 292: seen from the taskbar too
    })

    $stopBtn.Add_Click({ & $script:SnStopStress '' })

    $copyBtn.Add_Click({
        if (Set-IanitorClipboard -Text (Format-SensorReport -Temps (Get-SensorTemps))) { $script:SnStressStat.Text = 'Sensor report copied.' }
    })

    # make sure stress stops, the timer dies and the library closes with the window
    if ($Owner) {
        $Owner.Add_FormClosing({
            try { Stop-IanitorStress } catch {}
            try { $script:SnTimer.Stop() } catch {}
            if (Get-Command Close-IanitorLhm -ErrorAction SilentlyContinue) { try { Close-IanitorLhm } catch {} }
        })
    }

    & $script:SnApplyWidth
    & $script:SnShowState
    & $script:SnRefresh
    $timer.Start()
    $root | Add-Member -NotePropertyName IanitorTimer -NotePropertyValue $timer -Force
    return $root
}

function Get-SnKindWord {
    param([string]$Type)
    switch ($Type) {
        'Temperature' { return 'Temperature' }
        'Fan'         { return 'Fan speed' }
        'Voltage'     { return 'Voltage' }
        'Current'     { return 'Current' }
        'Power'       { return 'Power' }
        'Clock'       { return 'Clock' }
        'Load'        { return 'Load' }
        'Control'     { return 'Fan control' }
        'Level'       { return 'Level' }
        'Flow'        { return 'Flow' }
        default       { return $Type }
    }
}

function Format-SnValue {
    param([string]$Type, $V)
    if (Get-Command Format-LhmValue -ErrorAction SilentlyContinue) { return (Format-LhmValue $Type $V) }
    if ($null -eq $V) { return '-' }
    return [string]::Format([System.Globalization.CultureInfo]::InvariantCulture, '{0:0.0} C', [double]$V)
}

# End of IanitorSensors.ps1 library.
