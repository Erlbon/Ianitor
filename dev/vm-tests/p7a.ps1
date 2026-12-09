<#
  p7a.ps1 - VM round, part 7a: Boot repair round 2 WITHOUT hands (Erlend 4 Dec: "everything should be scripted").
  Runs a copy of the PE's own X:\Windows\Web\Ianitor\ianitor-bootfix.ps1 (written next to it as p7-bootfix.ps1) with
  three small changes, so the real window code runs and drives itself:
    - every MessageBox is answered Yes / OK by itself, and its text is written to the p7a log
    - the restore dialog picks the OLDEST "as the PC came in" backup
    - when the window is shown, a timer clicks through the steps and saves a picture after each
  Steps: 1 open (log box lines), 2 select the start entry (greyed buttons + why line), 3 drag bar (log taller),
  4 restore "as the PC came in", 5 delete EFI Network + start entry to the top, 6 Apply. Then the window closes.
  Results: <stick>\ianitorpe\logs\p7a-<time>.txt and p7a-<time>-<n>.png, plus Boot repair's own ianitor-bootfix-*.txt.
  Writes to the firmware (restore, delete, order): VM ONLY.
#>
param([string]$Source = 'X:\Windows\Web\Ianitor\ianitor-bootfix.ps1', [switch]$CheckOnly)
$ErrorActionPreference = 'Stop'
$src = $Source
$dst = Join-Path (Split-Path -Parent $src) 'p7-bootfix.ps1'
$stick = Split-Path -Qualifier $PSScriptRoot
$logs = Join-Path $stick 'ianitorpe\logs'
if ($CheckOnly) { $logs = Join-Path $env:TEMP 'p7a-check' }   # a host check never writes outside its temp folder
New-Item -ItemType Directory -Force -Path $logs | Out-Null
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$base = Join-Path $logs ('p7a-' + $stamp)
$log = $base + '.txt'
function Out-P7([string]$t) { $l = (Get-Date -Format 'HH:mm:ss') + ' ' + $t; Add-Content -LiteralPath $log -Value $l; Write-Host $l }

if (-not (Test-Path -LiteralPath $src)) { Out-P7 ('FAIL: ' + $src + ' not found'); Read-Host 'Press Enter'; return }
$text = [IO.File]::ReadAllText($src)

# 1. the message boxes answer themselves
$box = @'
$script:P7Log = $env:P7LOG
function P7Note([string]$t, [string]$c = 'p7a') {
    $l = (Get-Date -Format 'HH:mm:ss') + ' [' + $c + '] ' + ($t -replace "`r?`n", ' / ')
    Add-Content -LiteralPath $script:P7Log -Value $l
}
# called as $script:P7Box.Invoke(text, title, buttons, icon) in place of MessageBox.Show: logs it, answers Yes / OK
$script:P7Box = { param($t, $c, $b, $i) P7Note ([string]$t) ('BOX ' + [string]$c); if ([string]$b -match 'Yes') { 'Yes' } else { 'OK' } }
$ErrorActionPreference = 'Stop'
'@
$anchor0 = '$ErrorActionPreference = ''Stop'''
$i0 = $text.IndexOf($anchor0)
if ($i0 -lt 0) { Out-P7 'FAIL: anchor 0 (ErrorActionPreference) not found'; Read-Host 'Press Enter'; return }
$text = $text.Substring(0, $i0) + $box + $text.Substring($i0 + $anchor0.Length)
$n1 = ([regex]::Matches($text, [regex]::Escape('[System.Windows.Forms.MessageBox]::Show('))).Count
$text = $text.Replace('[System.Windows.Forms.MessageBox]::Show(', '$script:P7Box.Invoke(')

# 2. the restore dialog picks the oldest "as the PC came in" backup ($all is newest first)
$anchor2 = 'if ($dlg.ShowDialog() -ne ''OK'' -or $lst.SelectedIndex -lt 0) { return }'
$pick = '$ix = -1; for ($q = $all.Count - 1; $q -ge 0; $q--) { if ($all[$q].Kind -eq ''full'') { $ix = $q; break } }; P7Note (''restore list: '' + ($lst.Items -join '' | '') + '' -> picks '' + $ix); if ($ix -lt 0) { return }; $lst.SelectedIndex = $ix'
if ($text.IndexOf($anchor2) -lt 0) { Out-P7 'FAIL: anchor 2 (restore dialog) not found'; Read-Host 'Press Enter'; return }
$text = $text.Replace($anchor2, $pick)

# 3. the steps, on a timer once the window is up
$steps = @'
$script:P7n = 0
$script:P7Base = $env:P7BASE
function Save-P7Shot([string]$What) {
    $script:P7n++
    try { $panel.ScrollControlIntoView($fwCard) } catch { }
    $form.Refresh()
    $bmp = New-Object System.Drawing.Bitmap($form.ClientSize.Width, $form.ClientSize.Height)
    $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $form.ClientSize.Width, $form.ClientSize.Height)))
    $f = $script:P7Base + '-' + $script:P7n + '.png'
    $bmp.Save($f, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
    P7Note (('picture ' + $script:P7n + ' (' + $What + '): ' + $f))
}
function Select-P7Entry([int]$N) {
    foreach ($it in $script:EbLv.Items) { if ([int]$it.Tag -eq $N) { $it.Selected = $true; $it.EnsureVisible(); return $true } }
    return $false
}
function Get-P7Network {
    foreach ($n in $script:Eb.Plan.Order) { $e = Get-EbEntry $n; if ($e -and $e.Option -and $e.Option.Description -like '*Network*') { return $n } }
    foreach ($it in $script:EbLv.Items) { $e = Get-EbEntry ([int]$it.Tag); if ($e -and $e.Option -and $e.Option.Description -like '*Network*') { return [int]$it.Tag } }
    return $null
}
$script:P7Step = 0
$script:P7Timer = New-Object System.Windows.Forms.Timer
$script:P7Timer.Interval = 2500
$script:P7Timer.Add_Tick({
    $script:P7Timer.Stop()
    $script:P7Step++
    try {
        switch ($script:P7Step) {
            1 { Save-P7Shot 'open: the log box should start with the saved-backup line and the entry list' }
            2 {
                if (-not $script:EbLv) { P7Note ('no firmware card (see Boot repair log)') 'p7a FAIL'; $form.Close(); return }
                $cur = $script:Eb.State.Current
                P7Note (('start entry: Boot{0:X4}; selected: {1}' -f $cur, (Select-P7Entry $cur)))
                P7Note (('buttons: Delete enabled=' + $script:EbBtn.Delete.Enabled + ', Turn off enabled=' + $script:EbBtn.Active.Enabled + ', why line="' + $script:EbWhy.Text + '"'))
                Save-P7Shot 'start entry selected: Delete and Turn off greyed, the why line under them'
            }
            3 {
                $h0 = $LogBox.Height
                $script:PanelH = [Math]::Max(150, $panel.Height - 140); Set-BfLayout
                P7Note (('drag bar: log box height ' + $h0 + ' -> ' + $LogBox.Height))
                Save-P7Shot 'bar moved up: the log box taller'
                $script:PanelH = 410; Set-BfLayout
            }
            4 { Invoke-EbRestore; Save-P7Shot 'after the restore' }
            5 {
                $net = Get-P7Network
                if ($null -eq $net) { P7Note ('EFI Network not found in the list') }
                else { [void](Select-P7Entry $net); $script:EbBtn.Delete.PerformClick(); P7Note (('EFI Network = Boot{0:X4}, marked for delete' -f $net)) }
                $cur = $script:Eb.State.Current
                [void](Select-P7Entry $cur)
                $k = 0; while ($script:EbBtn.Up.Enabled -and $k -lt 10) { $script:EbBtn.Up.PerformClick(); [void](Select-P7Entry $cur); $k++ }
                P7Note (('start entry moved up ' + $k + ' time(s); plan order: ' + (($script:Eb.Plan.Order | ForEach-Object { 'Boot{0:X4}' -f $_ }) -join ', ')))
                Save-P7Shot 'plan: EFI Network to delete, the start entry first'
            }
            6 { Invoke-EbApply; Save-P7Shot 'after Apply (read back)' }
            default { P7Note ('done, closing the window'); $form.Close(); return }
        }
    } catch { P7Note (('step ' + $script:P7Step + ' ERROR: ' + $_.Exception.Message)) 'p7a FAIL' }
    $script:P7Timer.Start()
})
$form.Add_Shown({ $script:P7Timer.Start() })
'@
$anchor3 = 'if ($Sample) { $form.Add_Shown({ $panel.ScrollControlIntoView($fwCard) }) }'
if ($text.IndexOf($anchor3) -lt 0) { Out-P7 'FAIL: anchor 3 (window shown) not found'; Read-Host 'Press Enter'; return }
$text = $text.Replace($anchor3, ($steps + "`r`n" + $anchor3))

$perr = $null
[void][System.Management.Automation.Language.Parser]::ParseInput($text, [ref]$null, [ref]$perr)
if ($perr.Count) { Out-P7 ('FAIL: the changed copy does not parse: ' + $perr[0].Message + ' line ' + $perr[0].Extent.StartLineNumber); Read-Host 'Press Enter'; return }
if ($CheckOnly) { $dst = Join-Path $env:TEMP 'p7-bootfix-check.ps1'; [IO.File]::WriteAllText($dst, $text); Out-P7 ('check only: ' + $n1 + ' boxes, all anchors found, parses; ' + $dst); return }
[IO.File]::WriteAllText($dst, $text, (New-Object System.Text.UTF8Encoding($false)))
Out-P7 ('p7a: ' + $n1 + ' message boxes answer themselves; copy at ' + $dst)
Out-P7 'p7a: Boot repair opens and clicks through 6 steps by itself (about 20 s). Do not touch it.'

$env:P7LOG = $log
$env:P7BASE = $base
# Boot repair runs in its own powershell -File, as the menu starts it. Called with & from here it ran in this script's
# scope, not the global one, and New-IanitorCard's paint closure (.GetNewClosure(), IanitorCommon.ps1) could not see
# $IanitorTheme: "SolidBrush" red-cross boxes (round 1, 5 Dec 22:55 and 23:35). The copy talks back only through
# $env:P7LOG / $env:P7BASE, which the child inherits.
$ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
& $ps -NoProfile -ExecutionPolicy Bypass -STA -File $dst
Out-P7 'p7a: Boot repair closed.'
Get-Content -LiteralPath $log | Select-String -Pattern 'FAIL|ERROR|BOX \[Boot repair\]|did not accept|Not everything' | ForEach-Object { Write-Host $_.Line -ForegroundColor Yellow }
Out-P7 ('p7a: done. Log ' + $log)
Read-Host 'Press Enter to close'
