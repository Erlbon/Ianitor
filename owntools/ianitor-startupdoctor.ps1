<#
  ianitor-startupdoctor.ps1 - "Startup doctor": what starts automatically on an INSTALLED (not running) Windows, from
  the IanitorPE, with a mark and plain-words reasons for each entry, and a reversible Turn off (feature thread,
  1 Dec 2026). The adware tool of Ianitor (adware research, 1 Dec): ClamAV answers "is this file known-bad", this
  answers "what starts, from where, and does it look right".

  Decisions: 181A places (Run/RunOnce for the machine and every user, startup folders, services, scheduled tasks,
  Winlogon, IFEO, AppInit, browsers: Chrome, Edge, Firefox extensions, search engine, start page, policies, proxy);
  182A marks Looks fine / Look at this / Suspicious with reasons, no score shown, unknown never reads as bad; 183A our
  own list of places from Microsoft's and MITRE's pages; 184A generic facts only, no adware-name list; 78A the shared
  quarantine on the target's own disk, with Undo.

  - Reads the target's registry FILES directly (IanitorHive.ps1); nothing is mounted to read them.
  - Turn off never deletes: a registry value is moved out (kept for Undo), a service or driver is set to Disabled, a
    file goes to the shared quarantine. Before the first change to a registry file it is copied to
    <target>\IanitorQuarantine\StartupDoctor\hive-backups\. Writes use Windows' own reg load (PE, admin).

  Usage:
    ianitor-startupdoctor.ps1                     # the window
    ianitor-startupdoctor.ps1 -Json -Target D:\   # no window: what starts on the Windows on D:, as JSON (reads only)
    Test only: -Target <dir> (read this folder as if it were a Windows, e.g. the fake tree), -TestRegRoot <HKCU subkey>
    (Turn off / Undo write there instead of reg load), -LogDir <dir>, -Filter look|bad|all, -Select <text> (select the
    first row whose name contains it), -TurnOff (turn the selected row off without asking), -Height <px>,
    -RenderPng <file> (draw the window to a PNG and exit).

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1, IanitorCommon.ps1, IanitorQuarantine.ps1, IanitorHive.ps1
  and IanitorStartupScan.ps1. ASCII only.
#>
[CmdletBinding()]
param([switch]$Json, [string]$Target, [string]$TestRegRoot, [string]$LogDir, [string]$Filter = 'look', [string]$Select, [switch]$TurnOff,
      [int]$Height = 820, [string]$RenderPng)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\IanitorTheme.ps1"
. "$PSScriptRoot\IanitorCommon.ps1"
. "$PSScriptRoot\IanitorQuarantine.ps1"
. "$PSScriptRoot\IanitorHive.ps1"
. "$PSScriptRoot\IanitorStartupScan.ps1"
[System.Windows.Forms.Application]::SetUnhandledExceptionMode([System.Windows.Forms.UnhandledExceptionMode]::CatchException)

# 1854A: no window. The scan of the Windows at -Target (a drive such as D:\ or a folder) as JSON on the console. Reads only.
if ($Json) {
    if (-not $Target) { throw '-Json needs -Target, the drive or folder of the Windows to read, for example -Target D:\' }
    $jctx = New-SdContext (Resolve-Path -LiteralPath $Target).Path $TestRegRoot
    $jlist = Invoke-SdScan $jctx $null
    [pscustomobject]@{ Target = $jctx.Root; Entries = @($jlist | Select-Object Id, Cat, Where, Name, Command, File, Mark, Reasons, Notes); Notes = @($jctx.Notes) } | ConvertTo-Json -Depth 5
    return
}

# ---------------------------------------------------------------- targets (as Virus scan) -----------------------------

function Get-SdLetters {
    $out = @()
    foreach ($d in [System.IO.DriveInfo]::GetDrives()) {
        try { if ($d.DriveType -eq 'Network' -or -not $d.IsReady) { continue } } catch { continue }
        $l = $d.Name.Substring(0, 1).ToUpperInvariant()
        if ($l -ne 'X' -and $l -ne 'A' -and $l -ne 'B') { $out += $l }
    }
    return $out
}

function Find-SdStick {
    # 300: the shared rule (builder sticks hold \ianitorpe\stick.id, W11PPI sticks \w11ppi\stick.id)
    return (Find-IanitorStick)
}

function Get-SdLockedDrives {
    return @(Get-IanitorLockedDrives)
}

function Find-SdTargets {
    $list = @()
    if ($Target) {
        $r = (Resolve-Path -LiteralPath $Target).Path.TrimEnd('\') + '\'
        $list += [pscustomobject]@{ Letter = 'T'; Root = $r; Name = 'Test target ' + $r; Short = 'the test target' }
        return , $list
    }
    $stick = Find-SdStick
    foreach ($l in @(Get-SdLetters)) {
        if ($stick -and "$($l):" -eq $stick) { continue }
        $ok = $false
        try { $ok = (Test-Path "$($l):\Windows\System32\config\SOFTWARE") -and (Test-Path "$($l):\Windows\System32\ntoskrnl.exe") } catch { }
        if (-not $ok -or (Test-Path "$($l):\w11ppi")) { continue }
        $build = 0
        try { $build = [int](Get-Item "$($l):\Windows\System32\ntoskrnl.exe").VersionInfo.ProductBuildPart } catch { }
        $name = 'Windows'; if ($build -ge 22000) { $name = 'Windows 11' } elseif ($build -ge 10240) { $name = 'Windows 10' }
        $list += [pscustomobject]@{ Letter = [string]$l; Root = "$($l):\"; Name = ($name + ' on ' + $l + ':' + $(if ($build) { ' (build ' + $build + ')' } else { '' })); Short = ('Windows on ' + $l + ':') }
    }
    return , $list
}

function Get-SdLogDir {
    if ($LogDir) { return $LogDir }
    $s = Find-SdStick
    if ($s) { return "$s\ianitorpe\logs" }
    return ($env:SystemDrive + '\')   # 2611A
}

# ---------------------------------------------------------------- state ----------------------------------------------

$script:SdTargets = @()
$script:SdTarget = $null
$script:SdCtx = $null
$script:SdList = @()
$script:SdFilter = $Filter
$script:SdLog = $null
$script:SdBusy = $false

# ---------------------------------------------------------------- small UI helpers -----------------------------------

function New-SdIcon([string]$Kind) {
    # line icons beside every section title (helps techs who read English poorly; same drawings as Virus scan)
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
            'box'     { $g.DrawRectangle($pen, 3, 8, 18, 13); $g.DrawLine($pen, 3, 8, 7, 3); $g.DrawLine($pen, 21, 8, 17, 3); $g.DrawLine($pen, 7, 3, 17, 3); $g.DrawLine($pen, 9, 14, 15, 14) }
        }
        $pen.Dispose(); $amb.Dispose()
    })
    return $p
}

function New-SdTitle([string]$Kind, [string]$Text) {
    $row = New-Object System.Windows.Forms.Panel
    $row.Height = 30; $row.BackColor = $IanitorTheme.Slate
    $ic = New-SdIcon $Kind; $ic.Location = New-Object System.Drawing.Point(0, 3); $row.Controls.Add($ic)
    $l = New-IanitorLabel -Text $Text -Heading
    $l.Font = (New-Object System.Drawing.Font('Calibri', 13, [System.Drawing.FontStyle]::Bold))
    $l.Location = New-Object System.Drawing.Point(32, 3); $row.Controls.Add($l)
    return $row
}

function New-SdButton([string]$Text, [scriptblock]$OnClick, [switch]$Primary) {
    $b = New-IanitorButton -Text $Text -Width 10 -Height 30
    $b.AutoSize = $true; $b.AutoSizeMode = 'GrowAndShrink'; $b.MinimumSize = New-Object System.Drawing.Size(96, 30)
    $b.Padding = New-Object System.Windows.Forms.Padding(8, 0, 8, 0)
    $b.Margin = New-Object System.Windows.Forms.Padding(0, 2, 8, 4)
    if ($Primary) { $b.FlatAppearance.BorderColor = $IanitorTheme.Amber; $b.ForeColor = $IanitorTheme.Amber; $b.Font = $IanitorTheme.UiFontBold }
    $b.Add_Click($OnClick)
    return $b
}

function Set-SdPicked($Btn, [bool]$On) {
    if ($On) { $Btn.FlatAppearance.BorderColor = $IanitorTheme.Amber; $Btn.ForeColor = $IanitorTheme.Amber; $Btn.BackColor = $IanitorTheme.SlateSel }
    else { $Btn.FlatAppearance.BorderColor = $IanitorTheme.Line; $Btn.ForeColor = $IanitorTheme.Text; $Btn.BackColor = $IanitorTheme.SlateRise }
}

function New-SdRow {
    $f = New-Object System.Windows.Forms.FlowLayoutPanel
    $f.WrapContents = $true; $f.BackColor = $IanitorTheme.Slate; $f.AutoSize = $true; $f.AutoSizeMode = 'GrowAndShrink'
    return $f
}

function New-SdList([string[]]$Cols, [int[]]$Widths) {
    $lv = New-Object System.Windows.Forms.ListView
    $lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.HideSelection = $false; $lv.MultiSelect = $false
    $lv.BackColor = $IanitorTheme.SlateDark; $lv.ForeColor = $IanitorTheme.Text; $lv.BorderStyle = 'FixedSingle'
    $lv.Font = $IanitorTheme.UiFont; $lv.ShowGroups = $true; $lv.HeaderStyle = 'Nonclickable'
    for ($i = 0; $i -lt $Cols.Count; $i++) { [void]$lv.Columns.Add($Cols[$i], $Widths[$i]) }
    return $lv
}

function Set-SdStatus([string]$Text, [string]$Kind, [string]$Warn = '') {
    # 1134: a warning (the registry file could not be closed) gets its own red line under the green or red result line
    $script:SdStatus.Text = $Text
    $script:SdWarn.Text = $Warn; $script:SdWarn.Visible = [bool]$Warn
    $script:SdStatus.ForeColor = switch ($Kind) { 'good' { $IanitorTheme.Good } 'warn' { $IanitorTheme.Warn } 'bad' { $IanitorTheme.Bad } default { $IanitorTheme.TextDim } }
    Update-SdLayout
}

function Show-SdConfirm([string]$Title, [string[]]$Lines, [string]$OkText) {
    $d = New-IanitorForm -Title $Title -Width 600 -Height 260
    $d.FormBorderStyle = 'FixedDialog'; $d.MaximizeBox = $false; $d.MinimizeBox = $false; $d.StartPosition = 'CenterParent'
    $d.MinimumSize = [System.Drawing.Size]::Empty   # New-IanitorForm's 320 px minimum left an empty area under the buttons (VM 2 Dec 10:44)
    $y = 18
    foreach ($ln in $Lines) {
        $l = New-IanitorLabel -Text $ln; $l.MaximumSize = New-Object System.Drawing.Size(560, 0)
        $l.Location = New-Object System.Drawing.Point(20, $y); $d.Controls.Add($l)
        $y += $l.GetPreferredSize((New-Object System.Drawing.Size(560, 0))).Height + 8
    }
    $ok = New-IanitorButton -Text $OkText -Width 170 -Height 32; $ok.DialogResult = 'OK'
    $ok.FlatAppearance.BorderColor = $IanitorTheme.Amber; $ok.ForeColor = $IanitorTheme.Amber
    $no = New-IanitorButton -Text 'Cancel' -Width 110 -Height 32; $no.DialogResult = 'Cancel'
    $ok.Location = New-Object System.Drawing.Point(20, ($y + 8)); $no.Location = New-Object System.Drawing.Point(200, ($y + 8))
    $d.Controls.Add($ok); $d.Controls.Add($no); $d.AcceptButton = $no; $d.CancelButton = $no
    $d.ClientSize = New-Object System.Drawing.Size(600, ($y + 56))
    return ($d.ShowDialog($form) -eq 'OK')
}

# ---------------------------------------------------------------- the window -----------------------------------------

$form = New-IanitorForm -Title 'Ianitor - Startup doctor' -Width 1000 -Height $Height
$form.MinimumSize = New-Object System.Drawing.Size(760, 560)
$form.KeyPreview = $true
$page = New-IanitorScrollPage $form
$root = $page.Root
$script:SdStack = New-Object System.Collections.ArrayList

function Add-SdStack($Ctl, [int]$Gap = 8, [switch]$Full) {
    $root.Controls.Add($Ctl); [void]$script:SdStack.Add(@{ C = $Ctl; Gap = $Gap; Full = [bool]$Full })
}

Add-SdStack (New-IanitorHeader -Text 'Startup doctor') 4
# 319: what to press, first
$steps = New-IanitorLabel -Text '1. Pick the Windows.  2. Look at the marked rows.'
$steps.Font = $IanitorTheme.UiFontBold
Add-SdStack $steps 4 -Full
Add-SdStack (New-IanitorLabel -Text ('What starts by itself on an installed Windows: programs, services, scheduled tasks, sign-in ' +
    'settings and browser add-ons. Each entry gets a mark with the reasons in plain words. A mark is a hint, not a verdict: ' +
    '"Look at this" means check it, not that it is bad. Nothing is deleted for good. Turn off can be undone with Undo.') -Dim) 14 -Full

# 1. which Windows
Add-SdStack (New-SdTitle 'windows' 'Which Windows') 2 -Full
$script:SdWhere = New-IanitorLabel -Text 'Looking for installed Windows...' -Dim
Add-SdStack $script:SdWhere 4 -Full
$script:SdTargetRow = New-SdRow
Add-SdStack $script:SdTargetRow 12 -Full
# 310: a red line when the chosen Windows holds a saved session (Fast startup or Hibernate); filled by Set-SdTarget
$script:SdBanner = New-IanitorLabel -Text ''
$script:SdBanner.ForeColor = $IanitorTheme.Bad; $script:SdBanner.Font = $IanitorTheme.UiFontBold; $script:SdBanner.Visible = $false
Add-SdStack $script:SdBanner 12 -Full

# 2. reading
Add-SdStack (New-SdTitle 'search' 'Read the startup list') 2 -Full
$script:SdRunRow = New-SdRow
$btnRead = New-SdButton 'Read again' { Start-SdScan } -Primary
$script:SdTip = New-Object System.Windows.Forms.ToolTip
$script:SdTip.SetToolTip($btnRead, 'Shortcut: F5')
$btnLog = New-SdButton 'Open the log' { Open-SdLog }; $btnLog.Enabled = $false
$btnLogHide = New-SdButton 'Copy the log, details hidden' { Copy-SdLogHidden }; $btnLogHide.Enabled = $false
foreach ($b in @($btnRead, $btnLog, $btnLogHide)) { $script:SdRunRow.Controls.Add($b) }
Add-SdStack $script:SdRunRow 4 -Full
$script:SdStage = New-IanitorLabel -Text 'Not read yet.' -Heading
Add-SdStack $script:SdStage 4 -Full
$script:SdNotes = New-IanitorLabel -Text '' -Dim
$script:SdNotes.ForeColor = $IanitorTheme.Warn
Add-SdStack $script:SdNotes 12 -Full

# 3. the list
Add-SdStack (New-SdTitle 'list' 'What starts') 2 -Full
$script:SdFilterRow = New-SdRow
$btnFLook = New-SdButton 'Look at this + Suspicious' { Set-SdFilter 'look' }
$btnFBad = New-SdButton 'Suspicious only' { Set-SdFilter 'bad' }
$btnFAll = New-SdButton 'Everything' { Set-SdFilter 'all' }
foreach ($b in @($btnFLook, $btnFBad, $btnFAll)) { $script:SdFilterRow.Controls.Add($b) }
Add-SdStack $script:SdFilterRow 4 -Full
$script:SdListText = New-IanitorLabel -Text '' -Dim
Add-SdStack $script:SdListText 4 -Full
$script:SdLv = New-SdList @('Mark', 'Name', 'Where', 'Starts') @(110, 230, 270, 330)
$script:SdLv.Tag = 3   # the column that takes the spare width
$script:SdLv.Add_SelectedIndexChanged({
    # while Show-SdList rebuilds the list (after Turn off / Undo) the page must not jump (VM 2 Dec 10:03)
    if ($script:SdRebuilding) { return }
    Show-SdDetail
    # the reasons sit below the list: scroll the page just enough to show them and the action buttons
    if ($script:SdLv.SelectedItems.Count) { $root.ScrollControlIntoView($script:SdActRow); Update-SdLayout }
})
Add-SdStack $script:SdLv 12 -Full

# 4. the selected entry
Add-SdStack (New-SdTitle 'info' 'Selected entry') 2 -Full
$script:SdDetail = New-IanitorLabel -Text 'Click a row in the list.' -Dim
Add-SdStack $script:SdDetail 6 -Full
$script:SdActRow = New-SdRow
$btnOff = New-SdButton 'Turn off...' { Invoke-SdTurnOffUi } -Primary
$btnShow = New-SdButton 'Show in folder' { Show-SdInFolder }
$btnCopy = New-SdButton 'Copy name' { Copy-SdName }
$script:SdTip.SetToolTip($btnCopy, 'Shortcut: Ctrl+C')
foreach ($b in @($btnOff, $btnShow, $btnCopy)) { $script:SdActRow.Controls.Add($b) }
Add-SdStack $script:SdActRow 12 -Full

# 5. what was turned off
Add-SdStack (New-SdTitle 'box' 'Turned off by the Startup doctor') 2 -Full
$script:SdUText = New-IanitorLabel -Text '' -Dim
Add-SdStack $script:SdUText 4 -Full
$script:SdU = New-SdList @('What', 'When', 'Where', 'Done') @(300, 150, 260, 230)
$script:SdU.ShowGroups = $false; $script:SdU.Visible = $false; $script:SdU.Tag = 0
Add-SdStack $script:SdU 4 -Full
$script:SdURow = New-SdRow
$btnUndo = New-SdButton 'Undo (put back)' { Invoke-SdUndoUi }
$script:SdURow.Controls.Add($btnUndo); $script:SdURow.Visible = $false
Add-SdStack $script:SdURow 12 -Full

$script:SdStatus = New-IanitorLabel -Text '' -Dim
Add-SdStack $script:SdStatus 4 -Full
$script:SdWarn = New-IanitorLabel -Text ''
$script:SdWarn.ForeColor = $IanitorTheme.Bad; $script:SdWarn.Font = $IanitorTheme.UiFontBold; $script:SdWarn.Visible = $false
Add-SdStack $script:SdWarn 8 -Full

$credit = ('Reading the startup list does not change anything. Turn off and Undo change registry files, after saving a copy first. ' +
    'Shut Windows down fully first (no Fast startup or hibernation) and unlock BitLocker.')
$closeBtn = Add-IanitorPageFoot -Page $page -Form $form -Credit $credit

function Update-SdLayout {
    $w = [Math]::Max(400, $root.ClientSize.Width - 44)
    $y = 14 + $root.AutoScrollPosition.Y
    foreach ($s in $script:SdStack) {
        $c = $s.C
        if (-not $c.Visible) { continue }
        if ($s.Full) {
            if ($c -is [System.Windows.Forms.Label]) { $c.MaximumSize = New-Object System.Drawing.Size($w, 0) }
            elseif ($c -is [System.Windows.Forms.FlowLayoutPanel]) { $c.MaximumSize = New-Object System.Drawing.Size($w, 0); $c.MinimumSize = New-Object System.Drawing.Size($w, 0) }
            else { $c.Width = $w }
        }
        if ($c -is [System.Windows.Forms.ListView]) {
            $max = $(if ($c -eq $script:SdLv) { 10 } else { 6 })
            $rows = [Math]::Max(3, [Math]::Min($max, $c.Items.Count + @($c.Groups | Where-Object { $_.Items.Count }).Count))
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
$form.Add_Resize({ Update-SdLayout })

# ---------------------------------------------------------------- targets and reading --------------------------------

function Show-SdTargets {
    if ($script:SdBusy) { return }   # 276: never switch Windows during a scan or a change
    $script:SdTargets = Find-SdTargets
    $script:SdTargetRow.Controls.Clear()
    $locked = @(); if (-not $Target) { $locked = @(Get-SdLockedDrives) }
    if (-not $script:SdTargets.Count) {
        $t = 'No installed Windows found on the disks.'
        if ($locked.Count) { $t += ' Locked by BitLocker: ' + (($locked | ForEach-Object { $_ + ':' }) -join ', ') + '. Unlock it first: open Unlock BitLocker in the IanitorPE menu. Then press Look again.' }
        $script:SdWhere.Text = $t; $script:SdWhere.ForeColor = $IanitorTheme.Warn
    } else {
        $t = 'Pick the Windows to check.'
        if ($locked.Count) { $t += ' Also found, locked by BitLocker (cannot be read until unlocked): ' + (($locked | ForEach-Object { $_ + ':' }) -join ', ') + '.' }
        $script:SdWhere.Text = $t; $script:SdWhere.ForeColor = $IanitorTheme.TextDim
        foreach ($tg in $script:SdTargets) {
            $b = New-SdButton $tg.Name { param($s, $e) Set-SdTarget (@($script:SdTargets | Where-Object { $_.Root -eq $s.Tag })[0]) }
            $b.Tag = $tg.Root; $script:SdTargetRow.Controls.Add($b)
        }
    }
    $script:SdTargetRow.Controls.Add((New-SdButton 'Look again' { Show-SdTargets }))
    Update-SdLayout
    if ($script:SdTargets.Count) { Set-SdTarget $script:SdTargets[0] } else { $script:SdTarget = $null; Set-SdButtons }
}

function Set-SdTarget($t) {
    if ($script:SdBusy) { return }   # 276
    $script:SdTarget = $t
    foreach ($b in $script:SdTargetRow.Controls) { if ($b.Tag) { Set-SdPicked $b ($b.Tag -eq $t.Root) } }
    $script:SdCtx = New-SdContext $t.Root $TestRegRoot
    $script:SdLog = $null
    # 310: the saved-session banner for this Windows (Fast startup or Hibernate)
    $script:SdBanner.Visible = $false; $script:SdBanner.Text = ''
    $bn = $null; try { $bn = New-IanitorSavedSessionBanner -Root $t.Root -Width 900 } catch { }
    if ($bn) { $script:SdBanner.Text = $bn.Text; $script:SdBanner.Visible = $true; $bn.Dispose() }
    Update-SdLayout
    Start-SdScan
}

function Confirm-SdSession([switch]$Quiet) {
    # 310/265: before the first Turn off or Undo write to this Windows; $true to go on
    $ok = $false
    try { $ok = Confirm-IanitorSavedSession -Root $script:SdTarget.Root -Owner $form -Quiet:$Quiet } catch { $ok = $false }
    if ($ok -and $script:SdBanner.Visible) {
        $bn = $null; try { $bn = New-IanitorSavedSessionBanner -Root $script:SdTarget.Root -Width 900 } catch { }
        if (-not $bn) { $script:SdBanner.Visible = $false; Update-SdLayout } else { $bn.Dispose() }
    }
    return $ok
}

function Set-SdButtons {
    $has = $null -ne $script:SdTarget
    $btnRead.Enabled = $has -and -not $script:SdBusy
    $btnLog.Enabled = [bool]$script:SdLog
    $btnLogHide.Enabled = [bool]$script:SdLog
    $e = Get-SdSelected -Quiet
    $btnOff.Enabled = $e -and -not $e.Done -and $e.Action.Kind -ne 'none' -and -not $script:SdBusy
    $btnShow.Enabled = [bool]$e; $btnCopy.Enabled = [bool]$e
    $btnUndo.Enabled = -not $script:SdBusy
    # 276: the Windows buttons and Look again wait while a scan or a change runs
    foreach ($b in $script:SdTargetRow.Controls) { $b.Enabled = -not $script:SdBusy }
}

function Start-SdScan {
    if (-not $script:SdTarget -or $script:SdBusy) { return }
    $script:SdBusy = $true; Set-SdButtons
    $script:SdStage.Text = 'Reading ' + $script:SdTarget.Short + '...'; $script:SdStage.ForeColor = $IanitorTheme.WhiteWarm
    $form.Cursor = 'WaitCursor'; $form.Refresh()
    $t0 = Get-Date
    # $msg $null: no new text, only let the window breathe (289)
    $prog = { param($msg) if ($null -ne $msg) { $script:SdStage.Text = $msg; $script:SdStage.Refresh() }; [System.Windows.Forms.Application]::DoEvents() }
    try { $script:SdList = Invoke-SdScan $script:SdCtx $prog }
    catch { $script:SdList = @(); Set-SdStatus ('Could not read this Windows: ' + $_.Exception.Message) 'bad' }
    $form.Cursor = 'Default'
    $sec = [int]((Get-Date) - $t0).TotalSeconds
    $nb = @($script:SdList | Where-Object { $_.Mark -eq 'bad' }).Count
    $nl = @($script:SdList | Where-Object { $_.Mark -eq 'look' }).Count
    $script:SdStage.Text = ('Read ' + $script:SdList.Count + ' entries in ' + $sec + ' s: ' + $nb + ' Suspicious, ' + $nl + ' Look at this, ' +
                            ($script:SdList.Count - $nb - $nl) + ' Looks fine. Nothing has been changed.')
    $script:SdStage.ForeColor = $(if ($nb) { $IanitorTheme.Bad } elseif ($nl) { $IanitorTheme.Warn } else { $IanitorTheme.Good })
    $notes = @($script:SdCtx.Notes)
    if (-not @($script:SdCtx.Users).Count) { $notes += 'No user profiles were found: only entries for all users are shown.' }
    $script:SdNotes.Text = ($notes -join "`r`n"); $script:SdNotes.Visible = [bool]$notes.Count
    $script:SdBusy = $false
    Write-SdScanLog
    Show-SdList; Show-SdUndoList
    Set-SdButtons
}

function Write-SdScanLog {
    try {
        $dir = Get-SdLogDir
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        if (-not $script:SdLog) { $script:SdLog = Join-Path $dir ('ianitor-startupdoctor-' + $script:SdTarget.Letter + '-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt') }
        $lines = @('', ('==== Startup doctor ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ' - ' + $script:SdTarget.Name + ' (' + $script:SdTarget.Root + ')'), $script:SdStage.Text)
        foreach ($n in $script:SdCtx.Notes) { $lines += ('NOTE: ' + $n) }
        foreach ($m in @('bad', 'look', 'fine')) { foreach ($e in @($script:SdList | Where-Object { $_.Mark -eq $m })) { $lines += (Format-SdEntryText $e) } }
        Add-Content -LiteralPath $script:SdLog -Value $lines -Encoding UTF8
    } catch { Set-SdStatus ('The log could not be written: ' + $_.Exception.Message) 'warn' }
}

function Add-SdLog([string]$Text) {
    if (-not $script:SdLog) { return }
    try { Add-Content -LiteralPath $script:SdLog -Value ('[' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '] ' + $Text) -Encoding UTF8 } catch { }
}

# ---------------------------------------------------------------- list, filter, detail -------------------------------

$SdCats = @('Run keys (programs started at sign-in)', 'Startup folders', 'Scheduled tasks', 'Services and drivers', 'Sign-in settings (Winlogon)', 'Program hijacks (IFEO: a program replaced by another)', 'AppInit DLLs (code loaded into other programs)', 'Browsers (add-ons and settings)', 'Proxy and hosts')

function Set-SdFilter([string]$F) { $script:SdFilter = $F; Show-SdList }

function Show-SdList {
    $lv = $script:SdLv
    $keep = $null; $sel = Get-SdSelected -Quiet; if ($sel) { $keep = $sel.Id }
    $script:SdRebuilding = $true
    $lv.BeginUpdate(); $lv.Items.Clear(); $lv.Groups.Clear()
    $show =@($script:SdList | Where-Object { $script:SdFilter -eq 'all' -or ($script:SdFilter -eq 'look' -and $_.Mark -ne 'fine') -or ($script:SdFilter -eq 'bad' -and $_.Mark -eq 'bad') })
    $rank = @{ bad = 0; look = 1; fine = 2 }
    foreach ($cat in $SdCats) {
        $es = @($show | Where-Object { $_.Cat -eq $cat })
        if (-not $es.Count) { continue }
        $nb = @($es | Where-Object { $_.Mark -eq 'bad' }).Count
        $g = New-Object System.Windows.Forms.ListViewGroup($cat, ($cat + '  (' + $es.Count + $(if ($nb) { ', ' + $nb + ' Suspicious' } else { '' }) + ')'))
        [void]$lv.Groups.Add($g)
        foreach ($e in @($es | Sort-Object @{ E = { $rank[$_.Mark] } }, Name)) {
            $it = New-Object System.Windows.Forms.ListViewItem($(if ($e.Done) { 'Turned off' } else { Get-SdMarkText $e.Mark }))
            [void]$it.SubItems.Add($e.Name); [void]$it.SubItems.Add($e.Where)
            [void]$it.SubItems.Add($(if ($e.Command) { $e.Command } else { $e.File }))
            $it.Group = $g; $it.Tag = $e
            if ($e.Done) { $it.ForeColor = $IanitorTheme.TextFaint }
            elseif ($e.Mark -eq 'bad') { $it.ForeColor = $IanitorTheme.Bad }
            elseif ($e.Mark -eq 'look') { $it.ForeColor = $IanitorTheme.Warn }
            else { $it.ForeColor = $IanitorTheme.Good }
            [void]$lv.Items.Add($it)
            if ($keep -and $e.Id -eq $keep) { $it.Selected = $true }
        }
    }
    $lv.EndUpdate()
    if ($lv.SelectedItems.Count) { $lv.SelectedItems[0].EnsureVisible() }
    $script:SdRebuilding = $false   # ListView raises SelectedIndexChanged at once (SendMessage), so it is muted above
    $nAll = @($script:SdList).Count
    $nLook = @($script:SdList | Where-Object { $_.Mark -ne 'fine' }).Count
    $nBad = @($script:SdList | Where-Object { $_.Mark -eq 'bad' }).Count
    $btnFLook.Text = 'Look at this + Suspicious (' + $nLook + ')'; $btnFBad.Text = 'Suspicious only (' + $nBad + ')'; $btnFAll.Text = 'Everything (' + $nAll + ')'
    Set-SdPicked $btnFLook ($script:SdFilter -eq 'look'); Set-SdPicked $btnFBad ($script:SdFilter -eq 'bad'); Set-SdPicked $btnFAll ($script:SdFilter -eq 'all')
    if (-not $nAll) { $script:SdListText.Text = 'Nothing read yet.' }
    elseif (-not $show.Count) { $script:SdListText.Text = 'Nothing to show with this filter: everything here Looks fine. Click Everything to see it all.' }
    else { $script:SdListText.Text = ('Showing ' + $show.Count + ' of ' + $nAll + '. Click a row to see why it got its mark.' + $(if ($script:SdFilter -ne 'all') { ' Windows'' own entries that look fine are under Everything.' } else { '' })) }
    $lv.Visible = $show.Count -gt 0
    Update-SdLayout
    Show-SdDetail
}

function Get-SdSelected([switch]$Quiet) {
    if ($script:SdLv.SelectedItems.Count) { return $script:SdLv.SelectedItems[0].Tag }
    if (-not $Quiet) { Set-SdStatus 'Click a row in the list first.' 'warn' }
    return $null
}

function Show-SdDetail {
    $e = Get-SdSelected -Quiet
    if (-not $e) { $script:SdDetail.Text = 'Click a row in the list.'; $script:SdDetail.ForeColor = $IanitorTheme.TextDim; Set-SdButtons; Update-SdLayout; return }
    $head = (Get-SdMarkText $e.Mark).ToUpperInvariant(); if ($e.Done) { $head = 'TURNED OFF (was ' + (Get-SdMarkText $e.Mark) + ')' }
    $t = @(($head + ':  ' + $e.Name + '   (' + $e.Where + ')'))
    if ($e.Command) { $t += ('Starts:  ' + $e.Command) }
    if ($e.File -and $e.File -ne $e.Command) { $t += ('File:  ' + $e.File) }
    if ($e.Reasons.Count) { $t += 'Why:'; foreach ($r in $e.Reasons) { $t += ('  - ' + $r) } }
    if ($e.Notes.Count) { $t += 'Also:'; foreach ($n in $e.Notes) { $t += ('  . ' + $n) } }
    if ($e.Done) { $t += ('Done: ' + $e.Done + '. Undo is in "Turned off by the Startup doctor" below.') }
    elseif ($e.Action.Kind -ne 'none') { $t += ('Turn off will ' + $e.Action.Text + '.') }
    else { $t += 'This entry cannot be turned off from here.' }
    if ($e.Advice) { $t += $e.Advice }
    $script:SdDetail.Text = ($t -join "`r`n")
    $script:SdDetail.ForeColor = $IanitorTheme.Text
    Set-SdButtons; Update-SdLayout
}

# ---------------------------------------------------------------- actions --------------------------------------------

function Invoke-SdTurnOffUi([switch]$NoAsk) {
    $e = Get-SdSelected; if (-not $e) { return }
    if ($e.Done -or $e.Action.Kind -eq 'none') { return }
    $lines = @(('Turn off "' + $e.Name + '" on ' + $(if ([string]$script:SdTarget.Short -like 'Windows on *') { 'the ' } else { '' }) + $script:SdTarget.Short + '?'), ('This will ' + $e.Action.Text + '.'))
    if ($e.Mark -eq 'fine') { $lines += 'Careful: this entry Looks fine. Turning off Windows'' own entries or a needed program can stop things working.' }
    if ($e.Action.Boot) { $lines += 'Careful: this driver starts with Windows. If Windows needs it, Windows will not start. Then start the Startup doctor from the stick again and press Undo (put back).' }
    if ($e.Action.Kind -in 'regvalue', 'setvalues', 'service', 'task') { $lines += 'A copy of the registry file is saved first in IanitorQuarantine\StartupDoctor\hive-backups on that disk.' }
    if ($script:SdBusy) { return }
    if (-not $NoAsk -and -not (Show-SdConfirm 'Turn off' $lines 'Turn off')) { Set-SdStatus 'Cancelled: nothing was changed.' ''; return }
    if (-not (Confirm-SdSession -Quiet:$NoAsk)) { Set-SdStatus 'Cancelled. This Windows still has a saved session (Fast startup or hibernation), so nothing was changed.' 'warn'; return }
    $script:SdBusy = $true; Set-SdButtons; $form.Cursor = 'WaitCursor'
    $r = $null
    try { $r = Invoke-SdTurnOff $script:SdCtx $e }
    finally { $form.Cursor = 'Default'; $script:SdBusy = $false }
    if ($r.Ok) {
        $e.Done = $r.Text
        Add-SdLog ('Turned off: ' + $e.Cat + ' | ' + $e.Where + ' | ' + $e.Name + ' -> ' + $r.Text)
        if ($r.Warn) { Add-SdLog ('WARNING: ' + $r.Warn); Set-SdStatus ('Turned off "' + $e.Name + '": ' + $r.Text + '.') 'good' $r.Warn }
        else { Set-SdStatus ('Turned off "' + $e.Name + '": ' + $r.Text + '. Undo is below.') 'good' }
    } else {
        Add-SdLog ('Turn off FAILED: ' + $e.Cat + ' | ' + $e.Name + ': ' + $r.Error)
        Set-SdStatus ('Not turned off: ' + $r.Error) 'bad' $(if ($r.Warn) { [string]$r.Warn } else { '' })
    }
    Show-SdList; Show-SdUndoList
}

function Show-SdUndoList {
    $lv = $script:SdU
    $lv.BeginUpdate(); $lv.Items.Clear()
    $items = @(); if ($script:SdTarget) { $items = @(Get-SdUndoItems $script:SdTarget.Root) }
    foreach ($u in $items) {
        $it = New-Object System.Windows.Forms.ListViewItem([string]$u.Title)
        [void]$it.SubItems.Add([string]$u.When); [void]$it.SubItems.Add([string]$u.Where); [void]$it.SubItems.Add([string]$u.Text)
        $it.Tag = $u; [void]$lv.Items.Add($it)
    }
    $lv.EndUpdate()
    $lv.Visible = $items.Count -gt 0; $script:SdURow.Visible = $items.Count -gt 0
    if (-not $script:SdTarget) { $script:SdUText.Text = 'Pick a Windows installation first.' }
    elseif ($items.Count) { $script:SdUText.Text = ('You turned off ' + $(if ($items.Count -eq 1) { '1 entry' } else { $items.Count.ToString() + ' entries' }) + ' on ' + ([string]$script:SdTarget.Short -replace '^Windows on ', '') + '. Select one and press Undo (put back).') }
    else { $script:SdUText.Text = 'Nothing turned off on ' + $script:SdTarget.Short + '.' }
    Update-SdLayout
}

function Invoke-SdUndoUi {
    if (-not $script:SdU.SelectedItems.Count) { Set-SdStatus 'Click a row in the Turned off list first.' 'warn'; return }
    if ($script:SdBusy) { return }   # 289: one change at a time
    $u = $script:SdU.SelectedItems[0].Tag
    if (-not (Confirm-SdSession)) { Set-SdStatus 'Cancelled. This Windows still has a saved session (Fast startup or hibernation), so nothing was changed.' 'warn'; return }
    $script:SdBusy = $true; Set-SdButtons; $form.Cursor = 'WaitCursor'
    $r = $null
    try { $r = Invoke-SdUndo $script:SdCtx $u }
    finally { $form.Cursor = 'Default'; $script:SdBusy = $false }
    if ($r.Ok) {
        Add-SdLog ('Undo: ' + $u.Title + ' (' + $u.Where + ')')
        foreach ($e in $script:SdList) { if (($e.Cat + ': ' + $e.Name) -eq $u.Title -and $e.Where -eq $u.Where) { $e.Done = '' } }
        if ($r.Warn) { Add-SdLog ('WARNING: ' + $r.Warn); Set-SdStatus ('Put back: ' + $u.Title + '.') 'good' $r.Warn }
        else { Set-SdStatus ('Put back: ' + $u.Title + '.') 'good' }
    } else {
        Add-SdLog ('Undo FAILED: ' + $u.Title + ': ' + $r.Error)
        Set-SdStatus ('Not put back: ' + $r.Error) 'bad' $(if ($r.Warn) { [string]$r.Warn } else { '' })
    }
    Show-SdList; Show-SdUndoList; Set-SdButtons
}

function Show-SdInFolder {
    $e = Get-SdSelected; if (-not $e) { return }
    $p = [string]$(if ($e.File) { $e.File } else { $e.Command })
    if (-not $p.Trim()) { Set-SdStatus 'Nothing to show: this entry has no file or folder.' 'warn'; return }   # 295
    $dir = $p
    try { if (-not (Test-Path -LiteralPath $p -PathType Container)) { $dir = Split-Path -Parent $p } } catch { $dir = '' }
    $there = $false; if ($dir) { try { $there = Test-Path -LiteralPath $dir } catch { } }
    if (-not $there) { Set-SdStatus ('The folder is not there: ' + $(if ($dir) { $dir } else { $p })) 'warn'; return }
    $dossier = 'X:\Program Files\Dossier\dossier.exe'
    try {
        if (Test-Path $dossier) { Start-Process -FilePath $dossier -ArgumentList ('"' + $dir + '"') | Out-Null; return }
        if (Test-Path (Join-Path $env:SystemRoot 'explorer.exe')) { Start-Process -FilePath (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList ('"' + $dir + '"') | Out-Null; return }
    } catch { }
    if (Set-IanitorClipboard $dir) { Set-SdStatus ('No file manager here; the folder path is copied: ' + $dir) '' } else { Set-SdStatus ('Folder: ' + $dir) '' }
}

function Copy-SdName {
    $e = Get-SdSelected; if (-not $e) { return }
    $n = $e.Name; if ($e.File) { $n += '  ' + [IO.Path]::GetFileName($e.File) }
    if (Set-IanitorClipboard $n) { Set-SdStatus ('Copied "' + $n + '" - search for it on another device to read what it is.') 'good' }
}

function Copy-SdLogHidden {
    if (-not $script:SdLog -or -not (Test-Path $script:SdLog)) { Set-SdStatus 'No log yet.' 'warn'; return }
    $r = Copy-IanitorMasked -Text ([IO.File]::ReadAllText($script:SdLog))
    Set-SdStatus $r.Text $(if ($r.Ok) { 'good' } else { 'warn' })
    if ($r.Ok) {
        # the status line sits at the foot of this long page, out of sight at 1024 px (first VM round): say it on the button too
        $btnLogHide.Text = 'Copied, details hidden'
        $tm = New-Object System.Windows.Forms.Timer; $tm.Interval = 3000
        $tm.Add_Tick({ $btnLogHide.Text = 'Copy the log, details hidden'; $this.Stop(); $this.Dispose() })
        $tm.Start()
    }
}

function Open-SdLog {
    if (-not $script:SdLog -or -not (Test-Path $script:SdLog)) { Set-SdStatus 'No log yet.' 'warn'; return }
    $viewer = Join-Path $PSScriptRoot 'ianitor-logs.ps1'
    try {
        if (Test-Path $viewer) {
            Start-Process -FilePath (Get-IanitorPsExe) -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"' + $viewer + '"'), '-Open', ('"' + $script:SdLog + '"')) | Out-Null
        # Dossier's notepad when the viewer is not beside this tool (3 Dec); Microsoft Notepad only off the PE
        } elseif (Test-Path 'X:\Program Files\Dossier\dossier.exe') { Start-Process -FilePath 'X:\Program Files\Dossier\dossier.exe' -ArgumentList @('edit', ('"' + $script:SdLog + '"')) | Out-Null
        } else { Start-Process -FilePath 'notepad.exe' -ArgumentList ('"' + $script:SdLog + '"') | Out-Null }
    } catch { Set-SdStatus ('Could not open the log: ' + $_.Exception.Message) 'warn' }
}

# ---------------------------------------------------------------- start ----------------------------------------------

[System.Windows.Forms.Application]::add_ThreadException({
    param($s, $e)
    $msg = 'Unexpected error: ' + $e.Exception.Message
    try { [Console]::Error.WriteLine($msg + "`r`n" + $e.Exception.ToString()) } catch { }
    try { Add-SdLog $msg } catch { }
    try { Set-SdStatus ($msg + '. You can keep working. The error is in the log.') 'bad' } catch { }
    if ($RenderPng) { try { $form.Close() } catch { } }
})

# keys are shortcuts only; every action has its button
$form.Add_KeyDown({
    param($s, $e)
    if ($e.KeyCode -eq 'F5') { Start-SdScan; $e.Handled = $true }
    elseif ($e.Control -and $e.KeyCode -eq 'C' -and $script:SdLv.Focused) { Copy-SdName; $e.Handled = $true }
})

$form.Add_Shown({
    Update-SdLayout
    Show-SdTargets
    if ($Select) {
        foreach ($it in $script:SdLv.Items) { if ($it.Tag.Name -like ('*' + $Select + '*')) { $it.Selected = $true; $it.EnsureVisible(); break } }
        Show-SdDetail
        if ($TurnOff) { Invoke-SdTurnOffUi -NoAsk }
    }
    if ($RenderPng) {
        $form.Refresh(); [System.Windows.Forms.Application]::DoEvents()
        # DrawToBitmap draws the whole window, title bar included, so the bitmap is the window's outer size
        $bmp = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
        $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
        $bmp.Save($RenderPng, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
        [Console]::WriteLine('render: ' + $script:SdStage.Text + ' | ' + $script:SdStatus.Text)
        $form.Close()
    }
})
[void]$form.ShowDialog()
