<#
  ianitor-vigil.ps1 - "Vigil": check an INSTALLED (switched-off) Windows for spying programs and open doors, from the
  IanitorPE. The window calls vigil.exe (Spoke-Vigil, the engine Roda and Ianitor share; decided 9 Dec 2026, cards
  2506-2515) in the background and shows what it found: grouped by area ("Ways into this PC" first), each finding with
  its mark (Looks fine / Look at this / Suspicious; Known for what the caller set up itself), the reason in plain
  words, where it was seen and the public page it comes from, plus what Vigil could not read.

  READ ONLY. Vigil only reads the Windows it checks, and so does this window: the only buttons are Check, Copy report
  and Save report. The Startup doctor stays its own tile and its own scan (2514A: it is ported to Vigil later).

  Usage:
    ianitor-vigil.ps1                       # the window
    Test only: -Target <dir> (read this folder as if it were a Windows, e.g. a fake tree), -LogDir <dir> (where the
    report is saved), -Select <text> (select the first finding whose title contains it), -Height <px>,
    -SaveReport <file> (with -RenderPng: press Save report, to that file), -RenderPng <file> (run the check, draw the
    window to a PNG, say what it shows, exit). IANITOR_VIGIL names another vigil.exe (tests).

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1, IanitorCommon.ps1 and IanitorVigil.ps1; vigil.exe is at
  X:\Program Files\Vigil\vigil.exe (tools-manifest.json, id vigil). ASCII only.
#>
[CmdletBinding()]
param([string]$Target, [string]$LogDir, [string]$Select, [int]$Height = 820, [string]$SaveReport, [string]$RenderPng)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\IanitorTheme.ps1"
. "$PSScriptRoot\IanitorCommon.ps1"
. "$PSScriptRoot\IanitorVigil.ps1"
[System.Windows.Forms.Application]::SetUnhandledExceptionMode([System.Windows.Forms.UnhandledExceptionMode]::CatchException)

# ---------------------------------------------------------------- state ----------------------------------------------

$script:VgTargets = @()
$script:VgTarget = $null
$script:VgRun = $null        # the running vigil.exe (Start-VgRun)
$script:VgEnd = $null        # how the last run ended (@{ Exit; Out; Err; TimedOut })
$script:VgResult = $null     # the last JSON, read
$script:VgBusy = $false
$script:VgTmp = Join-Path ([System.IO.Path]::GetTempPath()) ('ianitor-vigil-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$script:VgSaved = ''
$script:VgTimer = New-Object System.Windows.Forms.Timer
$script:VgTimer.Interval = 200

# ---------------------------------------------------------------- small UI helpers -----------------------------------

function New-VgIcon([string]$Kind) {
    # line icons beside every section title (helps techs who read English poorly; the same drawings as the Startup doctor)
    $p = New-Object System.Windows.Forms.Panel
    $p.Size = New-Object System.Drawing.Size(24, 24); $p.BackColor = $IanitorTheme.Slate; $p.Tag = $Kind
    $p.Add_Paint({
        param($s, $e)
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
        $pen = New-Object System.Drawing.Pen($IanitorTheme.Amber, 2)
        $amb = New-Object System.Drawing.SolidBrush($IanitorTheme.Amber)
        switch ($s.Tag) {
            'windows' { foreach ($r in @(@(3, 3), @(13, 3), @(3, 13), @(13, 13))) { $g.DrawRectangle($pen, $r[0], $r[1], 8, 8) } }
            'search'  { $g.DrawEllipse($pen, 3, 3, 12, 12); $g.DrawLine($pen, 14, 14, 21, 21) }
            'list'    { foreach ($y in @(5, 12, 19)) { $g.DrawLine($pen, 3, $y, 5, $y); $g.DrawLine($pen, 9, $y, 21, $y) } }
            'info'    { $g.DrawEllipse($pen, 2, 2, 20, 20); $g.FillEllipse($amb, 10, 6, 4, 4); $g.DrawLine($pen, 12, 12, 12, 18) }
            'eye'     { $g.DrawArc($pen, 2, 6, 20, 12, 180, 180); $g.DrawArc($pen, 2, 6, 20, 12, 0, 180); $g.FillEllipse($amb, 9, 9, 6, 6) }
        }
        $pen.Dispose(); $amb.Dispose()
    })
    return $p
}

function New-VgTitle([string]$Kind, [string]$Text) {
    $row = New-Object System.Windows.Forms.Panel
    $row.Height = 30; $row.BackColor = $IanitorTheme.Slate
    $ic = New-VgIcon $Kind; $ic.Location = New-Object System.Drawing.Point(0, 3); $row.Controls.Add($ic)
    $l = New-IanitorLabel -Text $Text -Heading
    $l.Font = (New-Object System.Drawing.Font('Calibri', 13, [System.Drawing.FontStyle]::Bold))
    $l.Location = New-Object System.Drawing.Point(32, 3); $row.Controls.Add($l)
    return $row
}

function New-VgButton([string]$Text, [scriptblock]$OnClick, [switch]$Primary) {
    $b = New-IanitorButton -Text $Text -Width 10 -Height 30
    $b.AutoSize = $true; $b.AutoSizeMode = 'GrowAndShrink'; $b.MinimumSize = New-Object System.Drawing.Size(96, 30)
    $b.Padding = New-Object System.Windows.Forms.Padding(8, 0, 8, 0)
    $b.Margin = New-Object System.Windows.Forms.Padding(0, 2, 8, 4)
    if ($Primary) { $b.FlatAppearance.BorderColor = $IanitorTheme.Amber; $b.ForeColor = $IanitorTheme.Amber; $b.Font = $IanitorTheme.UiFontBold }
    $b.Add_Click($OnClick)
    return $b
}

function Set-VgPicked($Btn, [bool]$On) {
    if ($On) { $Btn.FlatAppearance.BorderColor = $IanitorTheme.Amber; $Btn.ForeColor = $IanitorTheme.Amber; $Btn.BackColor = $IanitorTheme.SlateSel }
    else { $Btn.FlatAppearance.BorderColor = $IanitorTheme.Line; $Btn.ForeColor = $IanitorTheme.Text; $Btn.BackColor = $IanitorTheme.SlateRise }
}

function New-VgRow {
    $f = New-Object System.Windows.Forms.FlowLayoutPanel
    $f.WrapContents = $true; $f.BackColor = $IanitorTheme.Slate; $f.AutoSize = $true; $f.AutoSizeMode = 'GrowAndShrink'
    return $f
}

function Set-VgStatus([string]$Text, [string]$Kind) {
    $script:VgStatus.Text = $Text
    $script:VgStatus.ForeColor = switch ($Kind) { 'good' { $IanitorTheme.Good } 'warn' { $IanitorTheme.Warn } 'bad' { $IanitorTheme.Bad } default { $IanitorTheme.TextDim } }
    Update-VgLayout
}

# ---------------------------------------------------------------- the window -----------------------------------------

$form = New-IanitorForm -Title 'Ianitor - Vigil' -Width 1000 -Height $Height
$form.MinimumSize = New-Object System.Drawing.Size(760, 560)
$form.KeyPreview = $true
$page = New-IanitorScrollPage $form
$root = $page.Root
$script:VgStack = New-Object System.Collections.ArrayList

function Add-VgStack($Ctl, [int]$Gap = 8, [switch]$Full) {
    $root.Controls.Add($Ctl); [void]$script:VgStack.Add(@{ C = $Ctl; Gap = $Gap; Full = [bool]$Full })
}

Add-VgStack (New-IanitorHeader -Text 'Vigil') 4
$steps = New-IanitorLabel -Text '1. Pick the Windows.  2. Press Check.  3. Read the marks.'
$steps.Font = $IanitorTheme.UiFontBold
Add-VgStack $steps 4 -Full
Add-VgStack (New-IanitorLabel -Text ('Checks an installed Windows that is not running for programs that spy on its user (keyloggers, "employee" and "parental" monitors, ' +
    'stalkerware), for ways into the PC from outside (remote-control programs, Remote Desktop, an SSH server, shared folders) ' +
    'and for added root certificates. A mark is a hint, not a verdict: "Look at this" means check it, not that it is bad. ' +
    'Vigil only reads; nothing on the Windows is changed.') -Dim) 14 -Full

# 1. which Windows
Add-VgStack (New-VgTitle 'windows' 'Which Windows') 2 -Full
$script:VgWhere = New-IanitorLabel -Text 'Looking for installed Windows...' -Dim
Add-VgStack $script:VgWhere 4 -Full
$script:VgTargetRow = New-VgRow
Add-VgStack $script:VgTargetRow 8 -Full
$script:VgSession = New-IanitorLabel -Text '' -Dim
$script:VgSession.ForeColor = $IanitorTheme.Warn; $script:VgSession.Visible = $false
Add-VgStack $script:VgSession 12 -Full

# 2. the check
Add-VgStack (New-VgTitle 'eye' 'Check it') 2 -Full
$script:VgRunRow = New-VgRow
$btnCheck = New-VgButton 'Check now' { Start-VgCheck } -Primary
$script:VgTip = New-Object System.Windows.Forms.ToolTip
$script:VgTip.SetToolTip($btnCheck, 'Shortcut: F5')
$btnCopy = New-VgButton 'Copy report' { Copy-VgReport }
$btnSave = New-VgButton 'Save report' { Save-VgReport }
foreach ($b in @($btnCheck, $btnCopy, $btnSave)) { $script:VgRunRow.Controls.Add($b) }
Add-VgStack $script:VgRunRow 4 -Full
$script:VgStage = New-IanitorLabel -Text 'Not checked yet.' -Heading
Add-VgStack $script:VgStage 4 -Full
$script:VgStatus = New-IanitorLabel -Text '' -Dim
Add-VgStack $script:VgStatus 4 -Full
# vigil.exe's own message, shown as it is (exit code 10 and every other case)
$script:VgErrHead = New-IanitorLabel -Text 'What Vigil said (its error text):' -Heading
$script:VgErrHead.Visible = $false
Add-VgStack $script:VgErrHead 2 -Full
$script:VgErr = New-IanitorLabel -Text '' -Mono
$script:VgErr.ForeColor = $IanitorTheme.Bad; $script:VgErr.Visible = $false
Add-VgStack $script:VgErr 12 -Full

# 3. what it found
Add-VgStack (New-VgTitle 'list' 'What Vigil found') 2 -Full
$script:VgListText = New-IanitorLabel -Text '' -Dim
Add-VgStack $script:VgListText 4 -Full
$script:VgLv = New-Object System.Windows.Forms.ListView
$lv = $script:VgLv
$lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.HideSelection = $false; $lv.MultiSelect = $false
$lv.BackColor = $IanitorTheme.SlateDark; $lv.ForeColor = $IanitorTheme.Text; $lv.BorderStyle = 'FixedSingle'
$lv.Font = $IanitorTheme.UiFont; $lv.ShowGroups = $true; $lv.HeaderStyle = 'Nonclickable'
foreach ($c in @(@('Mark', 140), @('What', 460), @('Where', 330))) { [void]$lv.Columns.Add($c[0], $c[1]) }
$lv.Tag = 1   # the column that takes the spare width
$lv.Add_SelectedIndexChanged({
    if ($script:VgRebuilding) { return }
    Show-VgDetail
    if ($script:VgLv.SelectedItems.Count) { $root.ScrollControlIntoView($script:VgDetail); Update-VgLayout }
})
Add-VgStack $lv 12 -Full

# 4. the selected finding
Add-VgStack (New-VgTitle 'info' 'Selected finding') 2 -Full
$script:VgDetail = New-IanitorLabel -Text 'Click a row in the list.' -Dim
Add-VgStack $script:VgDetail 12 -Full

# 5. what could not be read
Add-VgStack (New-VgTitle 'search' 'What Vigil could not read') 2 -Full
$script:VgNotes = New-IanitorLabel -Text 'Nothing yet.' -Dim
Add-VgStack $script:VgNotes 12 -Full

$credit = ('Vigil (Spoke-Vigil, Apache-2.0) runs as its own program, vigil.exe, and only reads. Its lists carry the public page ' +
    'every entry comes from. Shut Windows down fully first (no Fast startup or hibernation) and unlock BitLocker.')
$closeBtn = Add-IanitorPageFoot -Page $page -Form $form -Credit $credit

function Update-VgLayout {
    $w = [Math]::Max(400, $root.ClientSize.Width - 44)
    $y = 14 + $root.AutoScrollPosition.Y
    foreach ($s in $script:VgStack) {
        $c = $s.C
        if (-not $c.Visible) { continue }
        if ($s.Full) {
            if ($c -is [System.Windows.Forms.Label]) { $c.MaximumSize = New-Object System.Drawing.Size($w, 0) }
            elseif ($c -is [System.Windows.Forms.FlowLayoutPanel]) { $c.MaximumSize = New-Object System.Drawing.Size($w, 0); $c.MinimumSize = New-Object System.Drawing.Size($w, 0) }
            else { $c.Width = $w }
        }
        if ($c -is [System.Windows.Forms.ListView]) {
            $rows = [Math]::Max(3, [Math]::Min(12, $c.Items.Count + @($c.Groups | Where-Object { $_.Items.Count }).Count))
            $c.Height = 30 + $rows * 24
            $fill = [int]$c.Tag
            $fixed = 0; for ($i = 0; $i -lt $c.Columns.Count; $i++) { if ($i -ne $fill) { $fixed += $c.Columns[$i].Width } }
            $c.Columns[$fill].Width = [Math]::Max(200, $w - $fixed - 26)
        }
        $c.Location = New-Object System.Drawing.Point(22, $y)
        $h = $c.Height
        if ($c -is [System.Windows.Forms.FlowLayoutPanel]) { $h = $c.GetPreferredSize((New-Object System.Drawing.Size($w, 0))).Height }
        $y += $h + $s.Gap
    }
}
$form.Add_Resize({ Update-VgLayout })

# ---------------------------------------------------------------- targets --------------------------------------------

function Show-VgTargets {
    if ($script:VgBusy) { return }   # never switch Windows during a check
    $script:VgTargets = Find-VgTargets -Test $Target
    $script:VgTargetRow.Controls.Clear()
    $locked = @(); if (-not $Target) { $locked = @(Get-VgLockedDrives) }
    $lockText = ''
    if ($locked.Count) { $lockText = ' Locked by BitLocker (cannot be read until unlocked): ' + (($locked | ForEach-Object { $_ + ':' }) -join ', ') + '. Open Unlock BitLocker in the IanitorPE menu first, then press Look again.' }
    if (-not $script:VgTargets.Count) {
        $script:VgWhere.Text = ('No installed Windows found on the disks.' + $lockText); $script:VgWhere.ForeColor = $IanitorTheme.Warn
    } else {
        $script:VgWhere.Text = ('Pick the Windows to check.' + $lockText); $script:VgWhere.ForeColor = $IanitorTheme.TextDim
        foreach ($tg in $script:VgTargets) {
            $b = New-VgButton $tg.Name { param($s, $e) Set-VgTarget (@($script:VgTargets | Where-Object { $_.Root -eq $s.Tag })[0]) }
            $b.Tag = $tg.Root; $script:VgTargetRow.Controls.Add($b)
        }
    }
    $script:VgTargetRow.Controls.Add((New-VgButton 'Look again' { Show-VgTargets }))
    Update-VgLayout
    if ($script:VgTargets.Count) { Set-VgTarget $script:VgTargets[0] } else { $script:VgTarget = $null; Set-VgButtons }
}

function Set-VgTarget($t) {
    if ($script:VgBusy) { return }
    $script:VgTarget = $t
    foreach ($b in $script:VgTargetRow.Controls) { if ($b.Tag) { Set-VgPicked $b ($b.Tag -eq $t.Root) } }
    # a Windows with a saved session (Fast startup or Hibernate): what Vigil reads may be older than what ran
    $script:VgSession.Visible = $false; $script:VgSession.Text = ''
    try {
        $ss = Get-IanitorSavedSession $t.Root
        if ($ss.State -eq 'session' -or $ss.State -eq 'unknown') {
            $script:VgSession.Text = '! Windows was not shut down completely (a saved session, hiberfil.sys). What Vigil reads can be older than what was running. For the most exact check, start Windows, shut it down fully (hold Shift while clicking Shut down), and check again.'
            $script:VgSession.Visible = $true
        }
    } catch { }
    Set-VgButtons; Update-VgLayout
}

function Set-VgButtons {
    $has = ($null -ne $script:VgTarget) -and ($script:VgExe -ne '')
    $btnCheck.Enabled = $has -and -not $script:VgBusy
    $btnCopy.Enabled = ($null -ne $script:VgResult -or $null -ne $script:VgEnd) -and -not $script:VgBusy
    $btnSave.Enabled = $btnCopy.Enabled
    foreach ($b in $script:VgTargetRow.Controls) { $b.Enabled = -not $script:VgBusy }
}

# ---------------------------------------------------------------- the run --------------------------------------------

function Start-VgCheck {
    if (-not $script:VgTarget -or $script:VgBusy) { return }
    $exe = Get-VgExe
    $script:VgExe = $exe
    if (-not $exe) {
        Set-VgStatus ('vigil.exe is not on this stick (looked for ' + (Join-Path $env:SystemDrive 'Program Files\Vigil\vigil.exe') + '). Make the stick again in the builder with Vigil included.') 'bad'
        Set-VgButtons; return
    }
    New-Item -ItemType Directory -Force -Path $script:VgTmp | Out-Null
    $json = Join-Path $script:VgTmp ('vigil-' + (Get-Date -Format 'HHmmss') + '.json')
    $script:VgResult = $null; $script:VgEnd = $null; $script:VgSaved = ''
    $script:VgErr.Visible = $false; $script:VgErrHead.Visible = $false
    $script:VgBusy = $true; Set-VgButtons
    $script:VgStage.Text = 'Checking ' + $script:VgTarget.Short + '... (Vigil reads the registry files, this can take a minute)'
    $script:VgStage.ForeColor = $IanitorTheme.WhiteWarm
    Set-VgStatus '' ''
    $form.Cursor = 'WaitCursor'
    try { $script:VgRun = Start-VgRun -Exe $exe -Target $script:VgTarget.Root -Json $json }
    catch {
        $script:VgBusy = $false; $form.Cursor = 'Default'
        Set-VgStatus ('vigil.exe did not start: ' + $_.Exception.Message) 'bad'
        $script:VgStage.Text = 'The check did not run.'; $script:VgStage.ForeColor = $IanitorTheme.Bad
        Set-VgButtons; return
    }
    $script:VgTimer.Start()
}

function Step-VgRun {
    if (-not $script:VgRun) { return }
    $p = $script:VgRun.Proc
    $secs = [int]((Get-Date) - $script:VgRun.Started).TotalSeconds
    if (-not $p.HasExited) {
        if ($secs -gt 600) { try { $p.Kill() } catch { }; [void]$p.WaitForExit(5000); Complete-VgRun $true }
        else { $script:VgStage.Text = 'Checking ' + $script:VgTarget.Short + '... ' + $secs + ' s' }
        return
    }
    Complete-VgRun $false
}

function Complete-VgRun([bool]$TimedOut) {
    $script:VgTimer.Stop()
    $form.Cursor = 'Default'
    $run = $script:VgRun
    $secs = [int]((Get-Date) - $run.Started).TotalSeconds
    $end = Get-VgRunEnd $run $TimedOut
    $script:VgEnd = $end
    $script:VgRun = $null
    $script:VgBusy = $false
    # exit 0, 1 and 2 come with a result file; 10 (could not run), a timeout or anything else is shown plainly
    $res = $null; $readErr = ''
    if ($end.Exit -in 0, 1, 2) {
        try { $res = Read-VgResult $run.Json } catch { $readErr = $_.Exception.Message }
    }
    $script:VgResult = $res
    if ($end.Err.Trim()) {
        $script:VgErr.Text = $end.Err.Trim(); $script:VgErr.Visible = $true; $script:VgErrHead.Visible = $true
    }
    if ($res) {
        $script:VgStage.Text = ('Checked ' + $script:VgTarget.Short + ' in ' + $secs + ' s: ' + (Get-VgSummary $res) + ' Nothing has been changed.')
        $script:VgStage.ForeColor = $(if ($end.Exit -eq 2) { $IanitorTheme.Bad } elseif ($end.Exit -eq 1) { $IanitorTheme.Warn } else { $IanitorTheme.Good })
        Set-VgStatus (Get-VgExitText $end.Exit $end.Err) $(if ($end.Exit -eq 2) { 'bad' } elseif ($end.Exit -eq 1) { 'warn' } else { 'good' })
    } else {
        $script:VgStage.Text = 'The check did not finish. Nothing has been changed.'; $script:VgStage.ForeColor = $IanitorTheme.Bad
        $why = Get-VgExitText $end.Exit $end.Err
        if ($readErr) { $why += ' ' + $readErr }
        Set-VgStatus $why 'bad'
    }
    Show-VgList
    Set-VgButtons
    # every run leaves its report beside the other logs (the stick's ianitorpe\logs), as the other tools do
    Save-VgReport -Quiet
}

# ---------------------------------------------------------------- list and detail ------------------------------------

function Show-VgList {
    $lv = $script:VgLv
    $script:VgRebuilding = $true
    $lv.BeginUpdate(); $lv.Items.Clear(); $lv.Groups.Clear()
    $n = 0
    if ($script:VgResult) {
        foreach ($g in @(Get-VgGroups $script:VgResult.Findings)) {
            $head = $g.Area + '  (' + @($g.Items).Count + $(if ($g.Bad) { ', ' + $g.Bad + ' Suspicious' } elseif ($g.Look) { ', ' + $g.Look + ' Look at this' } else { '' }) + ')'
            $grp = New-Object System.Windows.Forms.ListViewGroup($g.Area, $head)
            [void]$lv.Groups.Add($grp)
            foreach ($f in $g.Items) {
                $it = New-Object System.Windows.Forms.ListViewItem(((Get-VgMarkIcon $f.Mark) + '  ' + (Get-VgMarkText $f.Mark)))
                [void]$it.SubItems.Add($f.Title); [void]$it.SubItems.Add($f.Where)
                $it.Group = $grp; $it.Tag = $f
                $it.ForeColor = switch ($f.Mark) { 'bad' { $IanitorTheme.Bad } 'look' { $IanitorTheme.Warn } 'known' { $IanitorTheme.TextDim } default { $IanitorTheme.Good } }
                [void]$lv.Items.Add($it); $n++
            }
        }
    }
    $lv.EndUpdate()
    $script:VgRebuilding = $false
    if ($script:VgResult) {
        $script:VgListText.Text = $(if ($n) { ('Found ' + $n + '. "Ways into this PC" come first. Click a row to see why it got its mark.') } else { 'Nothing found: Vigil saw none of the things it knows to look for.' })
        $nt = @($script:VgResult.Notes)
        $script:VgNotes.Text = $(if ($nt.Count) { (($nt | ForEach-Object { '- ' + $_ }) -join "`r`n") } else { 'Nothing: everything Vigil needed could be read.' })
        $script:VgNotes.ForeColor = $(if ($nt.Count) { $IanitorTheme.Warn } else { $IanitorTheme.TextDim })
    } else {
        $script:VgListText.Text = $(if ($script:VgEnd) { 'No findings: the check did not finish (see above).' } else { 'Nothing checked yet.' })
        $script:VgNotes.Text = 'Nothing yet.'; $script:VgNotes.ForeColor = $IanitorTheme.TextDim
    }
    $lv.Visible = $n -gt 0
    Update-VgLayout
    Show-VgDetail
}

function Get-VgSelected {
    if ($script:VgLv.SelectedItems.Count) { return $script:VgLv.SelectedItems[0].Tag }
    return $null
}

function Show-VgDetail {
    $f = Get-VgSelected
    if (-not $f) { $script:VgDetail.Text = 'Click a row in the list.'; $script:VgDetail.ForeColor = $IanitorTheme.TextDim; Update-VgLayout; return }
    $t = @(((Get-VgMarkIcon $f.Mark) + '  ' + (Get-VgMarkText $f.Mark).ToUpperInvariant() + ':  ' + $f.Title + '   (' + $f.Area + ')'))
    if ($f.Reason) { $t += 'Why:'; $t += ('  ' + $f.Reason) }
    if ($f.Where) { $t += ('Where it was seen:  ' + $f.Where) }
    if ($f.Source) { $t += ('Source (the public page behind this entry):  ' + $f.Source) }
    $script:VgDetail.Text = ($t -join "`r`n")
    $script:VgDetail.ForeColor = $IanitorTheme.Text
    Update-VgLayout
}

# ---------------------------------------------------------------- Copy and Save report -------------------------------

function Get-VgReportText {
    return (Format-VgReport $script:VgResult $script:VgEnd $(if ($script:VgTarget) { $script:VgTarget.Name + ' (' + $script:VgTarget.Root + ')' } else { '' }))
}

function Copy-VgReport {
    if (-not $script:VgResult -and -not $script:VgEnd) { Set-VgStatus 'Nothing to copy yet: press Check now first.' 'warn'; return }
    if (Set-IanitorClipboard (Get-VgReportText)) { Set-VgStatus 'The report is copied. Paste it into a message or a note.' 'good' }
    else { Set-VgStatus 'The report could not be copied here. Press Save report instead.' 'warn' }
}

function Save-VgReport([switch]$Quiet) {
    if (-not $script:VgResult -and -not $script:VgEnd) { if (-not $Quiet) { Set-VgStatus 'Nothing to save yet: press Check now first.' 'warn' }; return }
    try {
        $path = $SaveReport
        if (-not $path -or $Quiet) {
            $dir = Get-VgLogDir $LogDir
            if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
            if (-not $script:VgSavedFile) { $script:VgSavedFile = Join-Path $dir ('ianitor-vigil-' + $script:VgTarget.Letter + '-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt') }
            $path = $script:VgSavedFile
        }
        [System.IO.File]::WriteAllText($path, (Get-VgReportText), (New-Object System.Text.UTF8Encoding($true)))
        $script:VgSaved = $path
        if (-not $Quiet) { Set-VgStatus ('The report is saved: ' + $path) 'good' }
    } catch { Set-VgStatus ('The report could not be saved: ' + $_.Exception.Message) 'warn' }
}

# ---------------------------------------------------------------- start ----------------------------------------------

$script:VgTimer.Add_Tick({ Step-VgRun })
$script:VgExe = Get-VgExe
$script:VgSavedFile = ''

$form.Add_FormClosed({
    $script:VgTimer.Stop()
    if ($script:VgRun -and $script:VgRun.Proc) { try { if (-not $script:VgRun.Proc.HasExited) { $script:VgRun.Proc.Kill() } } catch { } }
    try { if (Test-Path -LiteralPath $script:VgTmp) { Remove-Item -LiteralPath $script:VgTmp -Recurse -Force -ErrorAction Stop } } catch { }
})

# keys are shortcuts only; every action has its button
$form.Add_KeyDown({
    param($s, $e)
    if ($e.KeyCode -eq 'F5') { Start-VgCheck; $e.Handled = $true }
})

Register-IanitorErrorCatch -Tool 'vigil' -Form $form -OnError { param($t) Set-VgStatus $t 'bad' } -RenderPng $RenderPng -LogDir $LogDir

function Save-VgPng([string]$Path) {
    # DrawToBitmap draws the window itself, never the screen
    $bmp = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
    $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
    $bmp.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
}

$form.Add_Shown({
    Update-VgLayout
    Show-VgTargets
    if (-not $script:VgExe) {
        $script:VgStage.Text = 'vigil.exe is not here.'; $script:VgStage.ForeColor = $IanitorTheme.Bad
        Set-VgStatus ('vigil.exe was not found (looked for ' + (Join-Path $env:SystemDrive 'Program Files\Vigil\vigil.exe') + '). Make the stick again in the builder with Vigil included.') 'bad'
    }
    if ($RenderPng) {
        # test: run the check to its end here, draw, say what is shown, close
        if ($script:VgExe -and $script:VgTarget) { Start-VgCheck }
        $until = (Get-Date).AddMinutes(5)
        while ($script:VgBusy -and (Get-Date) -lt $until) { Step-VgRun; [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 50 }
        if ($Select) {
            foreach ($it in $script:VgLv.Items) { if ($it.Tag.Title -like ('*' + $Select + '*')) { $it.Selected = $true; $it.EnsureVisible(); break } }
            Show-VgDetail
        }
        if ($SaveReport) { Save-VgReport }
        $form.Refresh(); [System.Windows.Forms.Application]::DoEvents()
        Save-VgPng $RenderPng
        ('stage: ' + $script:VgStage.Text) | Out-Host
        ('status: ' + $script:VgStatus.Text) | Out-Host
        ('error text: ' + $(if ($script:VgErr.Visible) { $script:VgErr.Text } else { '(none)' })) | Out-Host
        ('groups: ' + (@($script:VgLv.Groups | ForEach-Object { $_.Header }) -join ' | ')) | Out-Host
        ('rows: ' + (@($script:VgLv.Items | ForEach-Object { $_.Group.Name + ' / ' + $_.Text + ' / ' + $_.SubItems[1].Text }) -join ' || ')) | Out-Host
        ('detail: ' + ($script:VgDetail.Text -replace "`r?`n", ' / ')) | Out-Host
        ('notes: ' + ($script:VgNotes.Text -replace "`r?`n", ' / ')) | Out-Host
        ('buttons: ' + (@($script:VgRunRow.Controls | ForEach-Object { $_.Text + $(if ($_.Enabled) { '' } else { ' (greyed)' }) }) -join ' | ')) | Out-Host
        ('saved: ' + $script:VgSaved) | Out-Host
        ('size: ' + $form.ClientSize.Width + 'x' + $form.ClientSize.Height) | Out-Host
        $form.Close()
    }
})

if ($RenderPng) { $form.ShowInTaskbar = $false; $form.Opacity = 0; [void]$form.ShowDialog(); 'wrote ' + $RenderPng | Out-Host; return }
[void]$form.ShowDialog()
