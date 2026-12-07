<#
  render-panel.ps1 - host test of the new Sensors panel WITHOUT LibreHardwareMonitor or a driver.
  Loads the real IanitorSensors.ps1 / IanitorLhm.ps1 from the repo's owntools, then replaces the data functions with
  SAMPLE data (not readings from any machine) so every state of the panel can be drawn on the laptop.
    -State Ready | NoLib | Installing | InstallFailed | NeedDriver | Driverless | Real
    Real = no fakes at all (on this laptop: no lib beside the tools, so the NoLib path with the real ACPI zones).
  Writes <state>.png beside this script. ASCII only.
#>
param([string]$State = 'Ready', [int]$Width = 760, [int]$Height = 900, [string]$Out = '', [int]$Scroll = 0, [int]$WaitMs = 0)
$script:RpScroll = $Scroll
$ErrorActionPreference = 'Stop'
# test mode: New-IanitorForm opens the window far off screen as well as transparent (tests never show a window; the
# Opacity 0 below alone left it transparent in the middle of the screen)
$env:IANITOR_TEST_OFFSCREEN = '1'
$tools = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'owntools'   # the repo's owntools
. (Join-Path $tools 'IanitorTheme.ps1')
. (Join-Path $tools 'IanitorCommon.ps1')
. (Join-Path $tools 'IanitorSensors.ps1')
if (-not $Out) { $Out = Join-Path $PSScriptRoot ($State + '.png') }

if ($State -ne 'Real') {
    function Get-AcpiTemps { return @(@{ Zone = '\_TZ.TZ00'; TempC = 41.0; Source = 'ACPI' }, @{ Zone = '\_TZ.TZ01'; TempC = 44.5; Source = 'ACPI' }) }
    function Initialize-IanitorLhm { param([switch]$AutoInstall) }   # keep the state set below
    function Update-IanitorLhmInstall { return $false }
    function S($id, $n, $t, $v, $mn, $mx) { [pscustomobject]@{ Id = $id; Name = $n; Type = $t; Value = $v; Min = $mn; Max = $mx } }
    function Get-LhmSnapshot {
        return @(
            [pscustomobject]@{ Id = '/intelcpu/0'; Name = 'Sample CPU (8 cores)'; Kind = 'cpu'; Sensors = @(
                (S 't0' 'CPU Package' 'Temperature' 84.0 45.0 87.0), (S 't1' 'Core Max' 'Temperature' 91.0 46.0 92.0),
                (S 't2' 'CPU Core #1' 'Temperature' 82.0 44.0 86.0), (S 't3' 'CPU Core #2' 'Temperature' 85.0 45.0 88.0),
                (S 'p0' 'CPU Package' 'Power' 28.4 3.1 35.0), (S 'c1' 'CPU Core #1' 'Clock' 3412 800 4610),
                (S 'c2' 'CPU Core #2' 'Clock' 3390 800 4590), (S 'l0' 'CPU Total' 'Load' 100 1 100)) },
            [pscustomobject]@{ Id = '/lpc/nct'; Name = 'Sample board - Sample Super I/O'; Kind = 'board'; Sensors = @(
                (S 'f1' 'CPU fan' 'Fan' 4210 0 4400), (S 'v1' 'Vcore' 'Voltage' 1.212 0.71 1.28), (S 'v2' '+12V' 'Voltage' 12.096 12.0 12.1),
                (S 'tb' 'System' 'Temperature' 44.0 38.0 45.0)) },
            [pscustomobject]@{ Id = '/ram'; Name = 'Total Memory'; Kind = 'memory'; Sensors = @((S 'm1' 'Memory' 'Load' 37.2 37.0 38.0)) },
            [pscustomobject]@{ Id = '/nvme/0'; Name = 'Sample NVMe 1 TB'; Kind = 'storage'; Sensors = @((S 'd1' 'Composite' 'Temperature' 62.0 58.0 63.0)) }
        )
    }
    $script:LhmState = $State
    switch ($State) {
        'Ready'         { $script:LhmComputer = 'sample'; $script:LhmDetail = 'PawnIO 2.2.0.0' }
        'InstallFailed' { $script:LhmDetail = 'The installer ended with code 5.' }
        'Driverless'    { $script:LhmComputer = 'sample' }
    }
}

$form = New-IanitorForm -Title 'Ianitor - Sensors & stress (render test)' -Width $Width -Height $Height
$panel = New-SensorsPanel -Owner $form
$form.Controls.Add($panel)
$form.ShowInTaskbar = $false; $form.Opacity = 0
$script:RpForm = $form; $script:RpOut = $Out
$script:RpShot = {
    & $script:SnApplyWidth
    & $script:SnRefresh
    [System.Windows.Forms.Application]::DoEvents()
    $script:SnRoot.AutoScrollPosition = New-Object System.Drawing.Point(0, $script:RpScroll)
    [System.Windows.Forms.Application]::DoEvents()
    $wd = $script:RpForm.ClientSize.Width; $ht = $script:RpForm.ClientSize.Height
    $bmp = New-Object System.Drawing.Bitmap($wd, $ht)
    $script:RpForm.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $wd, $ht)))
    $bmp.Save($script:RpOut, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
    $script:RpForm.Close()
}
if ($WaitMs -gt 0) {
    # let the panel's own timer run first (the real state machine), then draw
    $script:RpT = New-Object System.Windows.Forms.Timer; $script:RpT.Interval = $WaitMs
    $script:RpT.Add_Tick({ $script:RpT.Stop(); & $script:RpShot })
    $form.Add_Shown({ $script:RpT.Start() })
} else {
    $form.Add_Shown({ & $script:RpShot })
}
[void]$form.ShowDialog()
"wrote $Out  (state $script:LhmState; strip: $($script:SnStripText.Text))"
