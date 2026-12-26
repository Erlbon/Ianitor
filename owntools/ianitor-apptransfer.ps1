<#
  ianitor-apptransfer.ps1 - App Transfer (Erlend 1185A, 4 Dec 2026): list this PC's programs for the new Windows.

  Reads the installed programs of a Windows (the running one, or in IanitorPE a dead install's registry files),
  matches each to a package (IanitorAppTransfer.ps1 + ianitor-apps.json, offline), lets the technician change the
  ticks and pick installer files for what has no package, and writes the hand-off W11PPI reads (format 1, W11PPI's
  docs/app-transfer-handoff.md): \w11ppi\app-transfer\<PC>-<date>\ on the stick.

  Usage:
    ianitor-apptransfer.ps1                     # the window
    ianitor-apptransfer.ps1 -Hive <SOFTWARE>    # read a dead install's SOFTWARE hive (its users' NTUSER.DAT too)
    ianitor-apptransfer.ps1 -Probe              # no window: print the rows
    ianitor-apptransfer.ps1 -Out <drive or folder>   # no window: write the hand-off under <Out>\w11ppi\app-transfer
        [-Catalog <W11PPI Deploy\Packs>]        #   match against W11PPI's catalogue
        [-Overrides <json>]                     #   one PC's own choices: programs left out or installed by hand
        [-Pinget <pinget.exe>]                  #   also ask pinget (live Windows only; it downloads the winget index if it has none)
        [-Pc <name>]                            #   the PC's name in the hand-off (default: the read Windows' computer name)
    ianitor-apptransfer.ps1 -RenderPng <f>      # draw the window to a PNG and exit (tests; off screen)

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1 + IanitorCommon.ps1. ASCII only.
#>
[CmdletBinding()]
param(
    [string]$Hive,
    [switch]$Probe,
    [string]$Out,
    [string]$Catalog,
    [string]$Overrides,
    [string]$Pinget,
    [string]$Pc,
    [string]$RenderPng
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\IanitorTheme.ps1"
. "$PSScriptRoot\IanitorCommon.ps1"
. "$PSScriptRoot\IanitorAppTransfer.ps1"
$ErrorActionPreference = 'Stop'
$AtUnloadText = 'A registry file of this Windows is still open. Do not remove the disk yet. Restart this rescue system (IanitorPE) first.'

function Get-AtLogPath {
    # 2448: this tool's log, ianitor-apptransfer-<date>.txt: on the stick's ianitorpe\logs, in test mode in TEMP
    if ($script:AtLogFile) { return $script:AtLogFile }
    $dir = ''
    if (-not (Test-IanitorOffscreen)) { try { $st0 = Find-IanitorStick; if ($st0) { $dir = Join-Path ($st0 + '\') 'ianitorpe\logs' } } catch { } }
    if (-not $dir) { $dir = [System.IO.Path]::GetTempPath() }
    try { if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) } } catch { $dir = [System.IO.Path]::GetTempPath() }
    $script:AtLogFile = Join-Path $dir ('ianitor-apptransfer-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt')
    return $script:AtLogFile
}

function Write-AtLog([string]$Text) {
    # one line in the tool's log; never throws
    try { [System.IO.File]::AppendAllText((Get-AtLogPath), (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ' ' + $Text + "`r`n") } catch { }
}

function Read-AtOfflineName([string]$SystemHive) {
    # the old PC's computer name from its SYSTEM hive (in the PE the running name is the PE's own MININT-...)
    if (-not (Test-Path -LiteralPath $SystemHive)) { return $null }
    $m = 'IANITOR_ATS'; $n = $null
    try { Mount-IanitorHive -Name $m -File $SystemHive -ReadOnly } catch { return $null }
    try {
        # 2449: the set in use (SYSTEM\Select\Current) first, then 001, 002
        $sets = @()
        $selK = "HKLM:\$m\Select"
        if (Test-Path -LiteralPath $selK) {
            try { $cur = [int](Get-ItemProperty -LiteralPath $selK -ErrorAction Stop).Current; if ($cur -gt 0) { $sets += ('ControlSet{0:D3}' -f $cur) } } catch { }
        }
        foreach ($cs in @($sets + @('ControlSet001', 'ControlSet002') | Select-Object -Unique)) {
            $k = "HKLM:\$m\$cs\Control\ComputerName\ComputerName"
            if (Test-Path -LiteralPath $k) { $n = [string](Get-ItemProperty -LiteralPath $k -ErrorAction Stop).ComputerName; if ($n) { break } }
        }
    } catch { }
    $ok = $false; try { $ok = Dismount-IanitorHive $m } catch { }
    if (-not $ok) { $script:AtWarn = $AtUnloadText }
    return $n
}

function Get-AtSource {
    # what to read: -Hive; in the PE the first installed Windows (C: first); else the running Windows.
    # Returns @{ Programs; Appx; Windows; ManagedBy; Pc; ReadFrom; Live; UserNote; Problem; Others }
    $s = [pscustomobject]@{ Programs = @(); Appx = @(); Windows = $null; ManagedBy = $null; Pc = $env:COMPUTERNAME; ReadFrom = 'This Windows (running)'
                            Live = $true; UserNote = ''; Problem = ''; Others = @(); Org = $null }
    $inPe = Test-IanitorLive   # 2607A2: WinPE or a LiberNT live CD (IanitorCommon.ps1)
    $hivePath = $Hive
    if (-not $hivePath -and $inPe) {
        $found = @()
        foreach ($d in @([System.IO.DriveInfo]::GetDrives() | Where-Object { $_.IsReady -and $_.DriveType -eq 'Fixed' } | Sort-Object Name)) {
            $l = $d.Name.Substring(0, 1).ToUpperInvariant()
            if ($l -eq 'X') { continue }
            $sw = $d.Name + 'Windows\System32\config\SOFTWARE'
            if (Test-Path -LiteralPath $sw) { $found += , @($l, $sw) }
        }
        if (-not $found.Count) { $s.Problem = 'No installed Windows found on this PC''s disks.'; $s.Live = $false; $s.ReadFrom = 'nothing'; return $s }
        $hivePath = $found[0][1]; $s.Others = @($found | Select-Object -Skip 1 | ForEach-Object { $_[0] + ':' })
    }
    if (-not $hivePath) {
        $s.Programs = @(Get-IatInstalledPrograms -Root 'HKLM:\SOFTWARE') + @(Get-IatInstalledPrograms -Root 'HKCU:\Software' -User $env:USERNAME)
        try { $s.Appx = @(Get-IatAppxPrograms -Root 'HKLM:\SOFTWARE' -Live) } catch { }
        $s.Windows = Get-IatWindowsName -Root 'HKLM:\SOFTWARE'
        $s.ManagedBy = Get-IatManagedBy -Root 'HKLM:\SOFTWARE' -Live
        try { $s.Org = Get-IatOrgRecords -Root 'HKLM:\SOFTWARE' } catch { }
        $s.UserNote = 'Programs installed for one user only: read for ' + $env:USERNAME + ' only (the other users'' lists are closed while Windows runs).'
        return $s
    }
    $s.Live = $false
    try { $hivePath = [System.IO.Path]::GetFullPath($hivePath) } catch { }
    # 2450: the Users folder is taken only when the file really sits in <drive>\Windows\System32\config
    $usersRoot = $null
    if ($hivePath -match '(?i)^(?<root>.+?)\\Windows\\System32\\config\\SOFTWARE$') { $usersRoot = $Matches['root'].TrimEnd('\') + '\Users' }
    $s.ReadFrom = 'Windows on ' + $(try { Split-Path -Qualifier $hivePath } catch { $hivePath })
    if (-not (Test-Path -LiteralPath $hivePath)) { $s.Problem = 'The registry file is not there: ' + $hivePath; return $s }
    $m = 'IANITOR_AT'
    $badMsg = 'Could not read the Windows registry on this disk. Is the disk locked by BitLocker?'
    try { Mount-IanitorHive -Name $m -File $hivePath -ReadOnly } catch { Write-AtLog ('Mount of ' + $hivePath + ' failed: ' + $_.Exception.Message); $s.Problem = $badMsg + ' (The real message is in ' + (Get-AtLogPath) + '.)'; return $s }
    try {
        $s.Programs = @(Get-IatInstalledPrograms -Root "HKLM:\$m")
        try { $s.Appx = @(Get-IatAppxPrograms -Root "HKLM:\$m") } catch { }
        $s.Windows = Get-IatWindowsName -Root "HKLM:\$m"
        $s.ManagedBy = Get-IatManagedBy -Root "HKLM:\$m"
        try { $s.Org = Get-IatOrgRecords -Root "HKLM:\$m" } catch { }
    } catch { Write-AtLog ('Reading ' + $hivePath + ' failed: ' + $_.Exception.Message); $s.Problem = $badMsg + ' (The real message is in ' + (Get-AtLogPath) + '.)' }
    $ok = $false; try { $ok = Dismount-IanitorHive $m } catch { }
    # 2445: the old PC's name is read before any return, so the hand-off never carries the PE's own MININT-... name
    $n = Read-AtOfflineName (Join-Path (Split-Path -Parent $hivePath) 'SYSTEM')
    $s.Pc = $(if ($n) { $n } else { 'PC' })
    if (-not $ok) {
        $script:AtWarn = $AtUnloadText
        $s.UserNote = 'The lists of programs installed for one user only were not read (the registry file would not close).'
        return $s
    }
    if ($s.Problem) { return $s }
    if (-not $usersRoot) {
        $s.UserNote = 'The lists of programs installed for one user only were not read: this file is not in a Windows folder (Windows\System32\config), so its users are not known.'
        return $s
    }
    # programs installed for one user only sit in that user's NTUSER.DAT (1374A): each loaded (reg load) in turn
    $users = $usersRoot
    $skipped = @()
    if (Test-Path -LiteralPath $users) {
        foreach ($u in @(Get-ChildItem -LiteralPath $users -Directory -ErrorAction SilentlyContinue)) {
            if (@('Default', 'Default User', 'Public', 'All Users') -contains $u.Name) { continue }
            $nt = Join-Path $u.FullName 'NTUSER.DAT'
            if (-not (Test-Path -LiteralPath $nt)) { continue }
            $um = 'IANITOR_ATU'
            try { Mount-IanitorHive -Name $um -File $nt -ReadOnly } catch { Write-AtLog ('Mount of ' + $nt + ' failed: ' + $_.Exception.Message); $skipped += $u.Name; continue }
            try { $s.Programs += @(Get-IatInstalledPrograms -Root "HKLM:\$um\Software" -User $u.Name) } catch { Write-AtLog ('Reading ' + $nt + ' failed: ' + $_.Exception.Message); $skipped += $u.Name }
            $ok = $false; try { $ok = Dismount-IanitorHive $um } catch { }
            if (-not $ok) { $script:AtWarn = $AtUnloadText; break }
        }
    }
    if ($skipped.Count) { $s.UserNote = 'Programs installed for one user only could not be read for: ' + ($skipped -join ', ') + '.' }
    return $s
}

function Find-AtPinget {
    # pinget for "Ask pinget too": on the PATH, or where W11PPI puts it for all users
    $c = Get-Command pinget.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { return $c.Source }
    if ($env:ProgramFiles) { $p = Join-Path $env:ProgramFiles 'pinget\pinget.exe'; if (Test-Path -LiteralPath $p) { return $p } }
    return $null
}

function Get-AtMatches {
    # match the programs; -PingetExe also asks pinget (the running Windows only)
    param($Src, [string]$PingetExe)
    $table = Get-IatTable
    $ov = Get-IatOverrides -Path $Overrides
    $cat = @(Get-IatCatalog -PacksDir $Catalog)
    $map = @{}
    if ($PingetExe -and $Src.Live) { $map = Invoke-IatPingetList -Exe $PingetExe }
    $r = Resolve-IatPrograms -Programs (@($Src.Programs) + @($Src.Appx)) -Table $table -Overrides $ov -Catalog $cat -PingetMap $map -Org $Src.Org
    $r | Add-Member -NotePropertyName TableMissing -NotePropertyValue (-not $table) -Force
    $r | Add-Member -NotePropertyName PingetAsked -NotePropertyValue ([bool]$map.Count) -Force
    return $r
}

function Copy-AtChoices {
    # 2443: "Ask pinget too" builds a new result; the ticks changed by hand and the installers picked so far are
    # carried over to the new rows, matched by program (found name + user)
    param($Old, $New)
    $by = @{}
    foreach ($o in @($Old.Rows)) { $by[([string]$o.found).ToLowerInvariant() + '|' + [string]$o.user] = $o }
    foreach ($r in @($New.Rows)) {
        $k = ([string]$r.found).ToLowerInvariant() + '|' + [string]$r.user
        if (-not $by.ContainsKey($k)) { continue }
        $o = $by[$k]
        if ($o.file) {
            foreach ($f in @('file', 'args', 'interactive', 'manager', 'id', 'sources', 'match', 'ticked')) { $r.$f = $o.$f }
        } elseif ($o.manager -and $r.manager) {
            $r.ticked = [bool]$o.ticked
        }
    }
    return $New
}

function Save-AtHandoff {
    # writes the hand-off under $Root (a stick or a folder); returns Save-IatHandoff's answer
    param([string]$Root, $Src, $Res, [string]$PcName)
    $now = Get-Date
    $hf = Get-IatHandoffFolder -Root $Root -Pc $PcName -When $now
    $h = ConvertTo-IatHandoff -FromPc $PcName -Windows $Src.Windows -ManagedBy $Src.ManagedBy -Rows $Res.Rows -LeftOut $Res.LeftOut -When $now -Organisation $Res.Organisation
    return (Save-IatHandoff -Folder $hf.Folder -Base $hf.Base -Handoff $h -Rows $Res.Rows -When $now)
}

function Get-AtSavedText($Saved, [string]$Root) {
    # the status line after a save: where it went, and whether the runner is beside it
    if (-not $Saved.Ok) { return ('Could not write the list: ' + $Saved.Problem) }
    $t = 'Saved to ' + $Saved.Folder + '. W11PPI ticks these programs when it installs the new Windows'
    if (Test-Path -LiteralPath (Join-Path $Root 'w11ppi\runner\Install-Programs.ps1')) { $t += '; on a finished Windows, run "Install these programs.cmd" from that folder.' }
    else { $t += '. "Install these programs.cmd" needs W11PPI''s runner, which is on a W11PPI stick, not on this one.' }
    return $t
}

$script:AtWarn = $null
$src = Get-AtSource
if ($Pc) { $src.Pc = $Pc }
$res = Get-AtMatches -Src $src -PingetExe $Pinget

# --- no window: print, or write the hand-off ---
if ($Probe -or $Out) {
    if ($src.Problem) { $src.Problem; exit 1 }
    ('{0}: {1} ({2}), managed by: {3}' -f $src.ReadFrom, $src.Pc, $src.Windows, $(if ($src.ManagedBy) { $src.ManagedBy } else { 'nobody' }))
    foreach ($r in @($res.Rows)) {
        '{0,-5} {1,-34} {2,-44} {3,-7} {4}' -f $(if ($r.ticked) { '[x]' } else { '[ ]' }), ($r.name + $(if ($r.user) { ' (' + $r.user + '''s)' } else { '' })), (Get-IatPackageText $r), $r.match, (Get-IatOnNewPc $r)
    }
    'Left out: ' + (@($res.LeftOut | ForEach-Object { $_.Name + ' (' + $_.Why + ')' }) -join '; ')
    if ($res.Unlisted) { 'App packages not in the table (not listed): ' + $res.Unlisted }
    if (@($res.Organisation).Count) { 'The organisation''s (shown, never ticked): ' + (@($res.Organisation | ForEach-Object { $_.name + ' (' + $_.by + ')' }) -join '; ') }
    if ($src.Org -and $src.Org.Win32) { 'Intune also installed ' + $src.Org.Win32 + ' program(s) it keeps no names for: they are listed with the rest.' }
    if ($src.UserNote) { $src.UserNote }
    if ($res.TableMissing) { 'Ianitor''s program table (ianitor-apps.json) is missing: nothing could be matched.' }
    if ($Out) {
        $sv = Save-AtHandoff -Root $Out -Src $src -Res $res -PcName $src.Pc
        if ($sv.Ok) { 'wrote ' + $sv.List; 'wrote ' + $sv.Winget; 'wrote ' + $sv.Cmd } else { 'FAILED: ' + $sv.Problem; exit 1 }
    }
    if ($script:AtWarn) { $script:AtWarn }
    return
}

# --- the window ---
$stick = Find-IanitorStick
$W = 760
$form = New-IanitorForm -Title 'Ianitor - App Transfer' -Width $W -Height 760
$page = New-Object System.Windows.Forms.Panel
$page.Dock = 'Fill'; $page.AutoScroll = $true; $page.BackColor = $IanitorTheme.Slate
$form.Controls.Add($page)

$header = New-IanitorHeader -Text 'App Transfer'
$header.Location = New-Object System.Drawing.Point(20, 16)
$page.Controls.Add($header)

# 1384A: three short lines, each with an icon (they help technicians with weak English)
$AtIcon = {
    param($G, [string]$Kind)
    $G.SmoothingMode = 'AntiAlias'
    $am = New-Object System.Drawing.SolidBrush $IanitorTheme.Amber
    $pen = New-Object System.Drawing.Pen $IanitorTheme.Amber, 2.4
    $pen.StartCap = 'Round'; $pen.EndCap = 'Round'; $pen.LineJoin = 'Round'
    switch ($Kind) {
        'list' { foreach ($i in 0..2) { $G.FillEllipse($am, 2, (4 + 7 * $i), 4, 4); $G.DrawLine($pen, 10, (6 + 7 * $i), 21, (6 + 7 * $i)) } }
        'tick' { $G.DrawRectangle($pen, 2, 2, 19, 19); $G.DrawLines($pen, [System.Drawing.Point[]]@((New-Object System.Drawing.Point(6, 12)), (New-Object System.Drawing.Point(10, 16)), (New-Object System.Drawing.Point(17, 7)))) }
        'stick' { $G.DrawRectangle($pen, 6, 9, 12, 13); $G.FillRectangle($am, 8, 2, 8, 6); $G.DrawLine($pen, 10, 14, 14, 14) }
    }
    $am.Dispose(); $pen.Dispose()
}
$lines = @(
    @('list', ('Reads the programs of ' + $(if ($src.Live) { 'this Windows' } else { 'the old Windows (' + $src.ReadFrom + ')' }) + '.')),
    @('tick', 'Tick what the new Windows should get. Programs with no package: install them by hand, or pick their installer.'),
    @('stick', 'Saves the list on the stick. W11PPI installs the ticked programs on the new Windows.')
)
$y = 56
foreach ($ln in $lines) {
    $ic = New-Object System.Windows.Forms.PictureBox
    $ic.Size = New-Object System.Drawing.Size(24, 24); $ic.Location = New-Object System.Drawing.Point(22, $y)
    $ic.BackColor = [System.Drawing.Color]::Transparent
    $kind = $ln[0]
    $ic.Add_Paint({ param($s, $e) & $AtIcon $e.Graphics $kind }.GetNewClosure())
    $page.Controls.Add($ic)
    $l = New-IanitorLabel -Text $ln[1]
    $l.MaximumSize = New-Object System.Drawing.Size(($W - 90), 0)
    $l.Location = New-Object System.Drawing.Point(54, ($y + 2))
    $page.Controls.Add($l)
    $y = [Math]::Max($ic.Bottom, $l.Bottom) + 6
}

$srcText = $src.ReadFrom + ': ' + $src.Pc + $(if ($src.Windows) { ', ' + $src.Windows } else { '' })
if ($src.ManagedBy) { $srcText += '. Managed by ' + $src.ManagedBy + ': its own programs come from the organisation.' }
if (@($src.Others).Count) { $srcText += '  Other Windows on this PC: ' + (@($src.Others) -join ', ') + ' (start App Transfer with -Hive to read one of them).' }
$srcLine = New-IanitorLabel -Text $srcText -Dim
$srcLine.MaximumSize = New-Object System.Drawing.Size(($W - 44), 0)
$srcLine.Location = New-Object System.Drawing.Point(22, ($y + 4))
$page.Controls.Add($srcLine)
$y = $srcLine.Bottom + 10

if ($src.Problem) {
    $pl = New-IanitorLabel -Text ('! ' + $src.Problem)
    $pl.ForeColor = $IanitorTheme.Bad; $pl.Font = $IanitorTheme.UiFontBold
    $pl.Location = New-Object System.Drawing.Point(22, $y)
    $page.Controls.Add($pl)
    $y = $pl.Bottom + 10
}

$lv = New-Object System.Windows.Forms.ListView
$lv.View = 'Details'; $lv.CheckBoxes = $true; $lv.FullRowSelect = $true; $lv.HideSelection = $false; $lv.MultiSelect = $false
$lv.BackColor = $IanitorTheme.SlateDark; $lv.ForeColor = $IanitorTheme.Text; $lv.BorderStyle = 'FixedSingle'
$lv.Font = $IanitorTheme.UiFont; $lv.HeaderStyle = 'Nonclickable'; $lv.ShowItemToolTips = $true
[void]$lv.Columns.Add('Program', 250); [void]$lv.Columns.Add('Was', 90); [void]$lv.Columns.Add('Package', 250); [void]$lv.Columns.Add('On the new PC', 116)
$lv.Size = New-Object System.Drawing.Size(($W - 40), 300)
$lv.Location = New-Object System.Drawing.Point(20, $y)
$page.Controls.Add($lv)
$y = $lv.Bottom + 6

$sum = New-IanitorLabel -Text '' -Dim
$sum.MaximumSize = New-Object System.Drawing.Size(($W - 44), 0)
$sum.Location = New-Object System.Drawing.Point(22, $y)
$page.Controls.Add($sum)

$st = @{ Res = $res; Filling = $false }
$fill = {
    $st.Filling = $true
    $lv.BeginUpdate(); $lv.Items.Clear()
    foreach ($r in @($st.Res.Rows)) {
        $nm = $r.name + $(if ($r.user) { ' (' + $r.user + '''s)' } else { '' })
        $it = New-Object System.Windows.Forms.ListViewItem([string]$nm)
        [void]$it.SubItems.Add([string]$r.was); [void]$it.SubItems.Add((Get-IatPackageText $r)); [void]$it.SubItems.Add((Get-IatOnNewPc $r))
        $it.Checked = [bool]$r.ticked
        $it.Tag = $r
        $it.UseItemStyleForSubItems = $false
        $it.SubItems[3].ForeColor = $(switch ($r.match) { 'sure' { $IanitorTheme.Good } 'likely' { $IanitorTheme.Warn } 'picked' { $IanitorTheme.Info } default { $IanitorTheme.Gold } })
        if (-not $r.manager) { $it.ForeColor = $IanitorTheme.TextDim }
        $tip = @()
        if ($r.found -and $r.found -ne $r.name) { $tip += 'Found as: ' + $r.found }
        if ($r.note) { $tip += $r.note }
        if (-not $r.manager) { $tip += 'No package found. W11PPI searches for it online; else install it by hand, or pick its installer below.' }
        $it.ToolTipText = ($tip -join "`r`n")
        [void]$lv.Items.Add($it)
    }
    $lv.EndUpdate()
    $rows = @($st.Res.Rows)
    $t = ('{0} ticked, {1} with a package left unticked, {2} by hand. Left out: {3} (drivers, runtimes, parts of other programs; listed in the file, folded away).' -f `
        @($rows | Where-Object { $_.ticked }).Count, @($rows | Where-Object { $_.manager -and -not $_.ticked }).Count, @($rows | Where-Object { -not $_.manager }).Count, @($st.Res.LeftOut).Count)
    if ($st.Res.Unlisted) { $t += ' ' + $st.Res.Unlisted + ' Store app packages without a known package are left out.' }
    if (@($st.Res.Organisation).Count) { $t += ' ' + @($st.Res.Organisation).Count + ' put there by the organisation: listed in the file as theirs, never ticked.' }
    if ($src.Org -and $src.Org.Win32) { $t += ' Intune also installed ' + $src.Org.Win32 + ' program(s) it keeps no names for: check those rows.' }
    if ($st.Res.PingetAsked) { $t += ' pinget was asked about the rest: its matches say "check it" and start unticked.' }
    if ($src.UserNote) { $t += ' ' + $src.UserNote }
    if ($st.Res.TableMissing) { $t = 'Ianitor''s program table (ianitor-apps.json) is missing, so nothing could be matched.' }
    $sum.Text = $t
    $st.Filling = $false
}.GetNewClosure()
# a program with no package cannot be ticked (pick its installer first); every other tick is the technician's
$lv.Add_ItemCheck({
    param($s, $e)
    if ($st.Filling) { return }
    $r = $lv.Items[$e.Index].Tag
    if (-not $r.manager) { $e.NewValue = 'Unchecked'; return }
    $r.ticked = ($e.NewValue -eq 'Checked')
}.GetNewClosure())
# the count line follows the ticks without redrawing the list
$fill2 = {
    $rows = @($st.Res.Rows)
    $sum.Text = ($sum.Text -replace '^\d+ ticked, \d+ with a package left unticked', ('{0} ticked, {1} with a package left unticked' -f @($rows | Where-Object { $_.ticked }).Count, @($rows | Where-Object { $_.manager -and -not $_.ticked }).Count))
}.GetNewClosure()
$lv.Add_ItemChecked({ param($s, $e) if (-not $st.Filling) { $e.Item.SubItems[3].Text = (Get-IatOnNewPc $e.Item.Tag); & $fill2 } }.GetNewClosure())
& $fill
$y = $sum.Bottom + 10

# buttons on the list: every action has a button
$bAll = New-IanitorButton -Text 'Tick all sure' -Width 120 -Height 28
$bAll.Location = New-Object System.Drawing.Point(20, $y)
$bAll.Add_Click({ foreach ($r in @($st.Res.Rows)) { if ($r.manager -and -not $r.off) { $r.ticked = ($r.match -eq 'sure' -or $r.match -eq 'picked') } }; & $fill }.GetNewClosure())
$bNone = New-IanitorButton -Text 'Untick all' -Width 100 -Height 28
$bNone.Location = New-Object System.Drawing.Point(150, $y)
$bNone.Add_Click({ foreach ($r in @($st.Res.Rows)) { $r.ticked = $false }; & $fill }.GetNewClosure())
$page.Controls.Add($bAll); $page.Controls.Add($bNone)
$y = $bAll.Bottom + 10

# 1381C: an installer file for a program with no package; its silent switches, or none (then it "needs you")
$pickHead = New-IanitorLabel -Text 'Installer for the chosen program (no package found)' -Heading
$pickHead.Location = New-Object System.Drawing.Point(22, $y)
$page.Controls.Add($pickHead)
$y = $pickHead.Bottom + 6
$swLbl = New-IanitorLabel -Text 'Silent switches:' -Dim
$swLbl.Location = New-Object System.Drawing.Point(22, ($y + 4))
$swBox = New-Object System.Windows.Forms.TextBox
$swBox.Font = $IanitorTheme.UiFont; $swBox.BackColor = $IanitorTheme.SlateRise; $swBox.ForeColor = $IanitorTheme.Text; $swBox.BorderStyle = 'FixedSingle'
$swBox.Size = New-Object System.Drawing.Size(140, 26); $swBox.Location = New-Object System.Drawing.Point(130, $y)
$bPick = New-IanitorButton -Text 'Pick installer...' -Width 140 -Height 28
$bPick.Location = New-Object System.Drawing.Point(284, ($y - 1))
$pickNote = New-IanitorLabel -Text 'Empty switches: someone clicks through it on the new PC (it runs last and says "needs you").' -Dim
$pickNote.MaximumSize = New-Object System.Drawing.Size(($W - 470), 0)
$pickNote.Location = New-Object System.Drawing.Point(434, $y)
$page.Controls.Add($swLbl); $page.Controls.Add($swBox); $page.Controls.Add($bPick); $page.Controls.Add($pickNote)
$y = [Math]::Max($bPick.Bottom, $pickNote.Bottom) + 12

$status = New-IanitorLabel -Text '' -Dim
$status.MaximumSize = New-Object System.Drawing.Size(($W - 44), 0)
$bPick.Add_Click({
    if ($lv.SelectedItems.Count -ne 1) { $status.ForeColor = $IanitorTheme.Warn; $status.Text = 'Choose a program in the list first.'; return }
    $r = $lv.SelectedItems[0].Tag
    if ($r.manager -and $r.manager -ne 'local') { $status.ForeColor = $IanitorTheme.Warn; $status.Text = $r.name + ' has a package already; an installer is only for programs with none.'; return }
    try {
        $dlg = New-Object System.Windows.Forms.OpenFileDialog
        $dlg.Title = 'The installer for ' + $r.name
        $dlg.Filter = 'Installers (*.exe;*.msi)|*.exe;*.msi|All files (*.*)|*.*'
        if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            Set-IatPicked -Row $r -File $dlg.FileName -SilentArgs $swBox.Text -Rows @($st.Res.Rows)
            & $fill
            $status.ForeColor = $IanitorTheme.TextDim; $status.Text = $r.name + ': ' + $dlg.FileName + ' is copied into the list''s folder when you save.'
        }
    } catch { $status.ForeColor = $IanitorTheme.Bad; $status.Text = 'The file window does not open here.' }
}.GetNewClosure())

# "Ask pinget too": only on the running Windows, and only when pinget is on this PC; it says what it downloads
$pgExe = $(if ($src.Live) { $(if ($Pinget) { $Pinget } else { Find-AtPinget }) } else { $null })
if ($pgExe) {
    $askPg = New-IanitorButton -Text 'Ask pinget too' -Width 140 -Height 28
    $askPg.Location = New-Object System.Drawing.Point(20, $y)
    $askNote = New-IanitorLabel -Text ('Matches the programs with no package using pinget (' + $pgExe + '). pinget downloads the winget package index into its own folder if it has none.') -Dim
    $askNote.MaximumSize = New-Object System.Drawing.Size(($W - 210), 0)
    $askNote.Location = New-Object System.Drawing.Point(170, ($y + 2))
    $askPg.Add_Click({
        $this.Enabled = $false; $this.Text = 'Asking pinget...'
        [System.Windows.Forms.Application]::DoEvents()
        $st.Res = Copy-AtChoices -Old $st.Res -New (Get-AtMatches -Src $src -PingetExe $pgExe)
        & $fill
        $this.Text = 'pinget asked'
    }.GetNewClosure())
    $page.Controls.Add($askPg); $page.Controls.Add($askNote)
    $y = [Math]::Max($askPg.Bottom, $askNote.Bottom) + 12
}

if ($script:AtWarn) {
    $hw = New-IanitorLabel -Text ('! ' + $script:AtWarn)
    $hw.ForeColor = $IanitorTheme.Bad; $hw.Font = $IanitorTheme.UiFontBold
    $hw.MaximumSize = New-Object System.Drawing.Size(($W - 44), 0); $hw.Location = New-Object System.Drawing.Point(22, $y)
    $page.Controls.Add($hw)
    $y = $hw.Bottom + 10
}

# save: on the stick (W11PPI reads hand-offs only on a W11PPI or Ianitor stick), or in a folder
$saveTo = {
    param([string]$Root)
    $sv = Save-AtHandoff -Root $Root -Src $src -Res $st.Res -PcName $src.Pc
    $status.ForeColor = $(if ($sv.Ok) { $IanitorTheme.TextDim } else { $IanitorTheme.Bad })
    $status.Text = Get-AtSavedText $sv $Root
}.GetNewClosure()
$bFolder = New-IanitorButton -Text 'Save in a folder...' -Width 160 -Height 28
if ($stick) {
    $bStick = New-IanitorButton -Text ('Save to stick (' + $stick + ')') -Width 180 -Height 28
    $bStick.Location = New-Object System.Drawing.Point(20, $y)
    $bStick.Add_Click({ & $saveTo ($stick + '\') }.GetNewClosure())
    $page.Controls.Add($bStick)
    $bFolder.Location = New-Object System.Drawing.Point(210, $y)
} else {
    $bFolder.Location = New-Object System.Drawing.Point(20, $y)
    $status.Text = 'No W11PPI or Ianitor stick found. W11PPI reads the list only from such a stick: plug one in, or save in a folder and copy it to \w11ppi\app-transfer on the stick later.'
}
$bFolder.Add_Click({
    $f = Select-IanitorFolder -Owner $form -Title 'Where to save the list' -Note 'The list goes into <folder>\w11ppi\app-transfer\<PC>-<date>. Not the old PC''s own disk.' -NoX
    if ($f) { & $saveTo $f }
}.GetNewClosure())
$page.Controls.Add($bFolder)
$status.Location = New-Object System.Drawing.Point(22, ($y + 38))
$page.Controls.Add($status)
if ($src.Problem) { foreach ($b in @($bFolder, $bStick)) { if ($b) { $b.Enabled = $false } } }

$credit = New-IanitorCredit -Text 'Reads the programs list of Windows (the Uninstall keys and the app-package store); saves nothing on the old disk. The old Windows'' registry files are loaded to be read (Windows may tidy a file that was not shut down cleanly). The list is plain text (format 1 of W11PPI''s App Transfer).'
$credit.MaximumSize = New-Object System.Drawing.Size(($W - 44), 0)
$credit.Location = New-Object System.Drawing.Point(22, ($y + 92))
$page.Controls.Add($credit)
$form.ClientSize = New-Object System.Drawing.Size($W, [Math]::Min(($credit.Bottom + 16), 900))

Register-IanitorErrorCatch -Tool 'apptransfer' -Form $form -RenderPng $RenderPng

if ($RenderPng) {
    $form.Add_Shown({
        $w = $form.ClientSize.Width
        $h = $credit.Bottom + 16
        $form.ClientSize = New-Object System.Drawing.Size($w, $h)
        $bmp = New-Object System.Drawing.Bitmap($w, $h)
        $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $w, $h)))
        $bmp.Save($RenderPng, [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
        $form.Close()
    }.GetNewClosure())
    [void]$form.ShowDialog()
    "wrote $RenderPng"
    return
}

[void]$form.ShowDialog()
