# libernt-progress.ps1 - the start's progress below the door of the wallpaper, until the panel is there. The text stands where
# LiberNT's start screen has "Ianitor" and "Starting LiberNT" (BOOTDOOR_* in its bootdoor.h), so nothing moves when it
# takes over. -File holds one line, the step to show; the window closes when -File is gone. ASCII only.
param([Parameter(Mandatory)][string]$File, [int]$LimitSeconds = 300)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing

function Get-ProgressLayout([int]$Width, [int]$Height) {
    # LiberNT's BootDoorLayoutScreen: the middle of the door, and the two lines in parts of 382 of the screen's height
    $picture = [Math]::Min([Math]::Max($Height, [Math]::Floor($Width * 9 / 16)), [Math]::Floor($Height * 8 / 5))
    $middle = [Math]::Floor($Width / 2) + [Math]::Floor(($picture * 52 + 112) / 225)
    $half = [Math]::Min($Width - $middle, [Math]::Floor($Height * 0.45))
    return @{ Left = [int]($middle - $half); Width = [int](2 * $half); Top = [int][Math]::Floor($Height * 308 / 382)
        TextTop = [int][Math]::Floor($Height * 338 / 382); Bottom = [int][Math]::Floor($Height * 357 / 382)
        NameSize = [int][Math]::Floor($Height * 24 / 382); TextSize = [Math]::Max(14, [int][Math]::Floor($Height * 14 / 382)) }
}

$screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
$at = Get-ProgressLayout $screen.Width $screen.Height
$form = New-Object System.Windows.Forms.Form
$form.FormBorderStyle = 'None'; $form.StartPosition = 'Manual'; $form.ShowInTaskbar = $false; $form.Text = 'Ianitor is starting'
$form.Bounds = New-Object System.Drawing.Rectangle $at.Left, $at.Top, $at.Width, ($at.Bottom - $at.Top + 4)
$form.BackColor = [System.Drawing.ColorTranslator]::FromHtml('#171C27')
if ($env:IANITOR_TEST_OFFSCREEN) { $form.Location = New-Object System.Drawing.Point -20000, -20000; $form.Opacity = 0 }
foreach ($l in @(@('Ianitor', '#E6E9EF', $at.NameSize, 0, ($at.TextTop - $at.Top)), @('', '#A5ACBA', $at.TextSize, ($at.TextTop - $at.Top), ($at.Bottom - $at.TextTop + 4)))) {
    $label = New-Object System.Windows.Forms.Label
    $label.AutoSize = $false; $label.TextAlign = 'TopCenter'; $label.UseMnemonic = $false; $label.Text = $l[0]
    $label.ForeColor = [System.Drawing.ColorTranslator]::FromHtml($l[1])
    $label.Font = New-Object System.Drawing.Font 'Calibri', ([single]$l[2]), ([System.Drawing.FontStyle]::Regular), ([System.Drawing.GraphicsUnit]::Pixel)
    $label.Bounds = New-Object System.Drawing.Rectangle 0, $l[3], $at.Width, $l[4]
    $form.Controls.Add($label)
}
$until = (Get-Date).AddSeconds($LimitSeconds)
$show = {
    if (-not (Test-Path -LiteralPath $File) -or (Get-Date) -gt $until) { $form.Close(); return }
    $step = Get-Content -LiteralPath $File -TotalCount 1 -ErrorAction SilentlyContinue
    if ($step -and $step -ne $label.Text) { $label.Text = $step }
}
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 200
$timer.Add_Tick($show)
$form.Add_Shown($show)
$timer.Start()
[System.Windows.Forms.Application]::Run($form)
