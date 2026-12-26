<#
  ianitor-winrepair.ps1 - "Windows repair": DISM and SFC on an INSTALLED Windows, run from the IanitorPE
  (Erlend, 30 Nov 2026: "let us start to gui dism/sfc"; decision page questions 54-61, answers 54B 55B 56B 57B 58B 59A
  60A 61A).

  - Finds the installed Windows on the attached disks (never X: or the stick); more than one = pick one.
  - Repair source (55B): the stick's installers (win\*\sources\install.wim/.esd, sources\install.*), edition matched,
    plus "Choose another source..." for any install.wim/.esd or an ISO (mounted by the tool).
  - Build check (56B): exact build = fine; same family, other patch level = warn and allow; other version = refuse.
  - Check and repair Windows (59A): disk check (chkdsk, read-only) -> DISM ScanHealth -> RestoreHealth if the scan found
    damage -> SFC. "Check only" runs the read-only steps. One typed drive letter before the first write.
    Advanced: every single step, plus Cancel unfinished updates (RevertPendingActions, 57B).
  - SFC (54B): the TARGET's own Windows\System32\sfc.exe in offline mode; nothing of Microsoft's is shipped. If it does
    not run inside the PE the tool says so; DISM covers the component store.
  - Runs inside the tool (58B): progress bar read from the tool's output, a plain-words result per step, "Show DISM's
    own output" for the raw text; everything logged to <stick>\ianitorpe\logs (X:\ fallback).
  - DISM scratch (60A): <target>\Ianitor-scratch (removed afterwards); the stick when the target has < 4 GB free.

  Usage:
    ianitor-winrepair.ps1                     # the window
    ianitor-winrepair.ps1 -RenderPng <f>      # draw the window to a PNG and exit (test)
    Test only: -TestTool <fake.ps1> runs every step through that script instead of the real exe (first argument = the
    exe's name); -AutoRun check|repair starts a run when the window opens; -TestConfirm answers confirms itself;
    -LogDir <dir> overrides the log folder.
    -Target <letter> (D, D: or D:\) starts with the Windows on that drive chosen (Virus scan's "Repair with Windows
    repair" button passes it; 212A, 1 Dec 2026). When that drive holds no Windows, nothing is chosen and the tool says
    so (284). Without -Target: the first one found.

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1 + IanitorCommon.ps1. ASCII only.
#>
[CmdletBinding()]
param([string]$RenderPng, [string]$TestTool, [string]$AutoRun, [switch]$TestConfirm, [string]$LogDir, [string]$Target)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\IanitorTheme.ps1"
. "$PSScriptRoot\IanitorCommon.ps1"

$Sys = Join-Path $env:SystemRoot 'System32'
$WrMinScratch = 4GB

# ---------------------------------------------------------------- facts about the PC ----------------------------------

function Get-WrLocalLetters {
    # drive letters of local drives only: never look at a network drive (Erlend's rule), never X: (this PE)
    $out = @()
    foreach ($d in [System.IO.DriveInfo]::GetDrives()) {
        try { if ($d.DriveType -eq 'Network' -or -not $d.IsReady) { continue } } catch { continue }
        $l = $d.Name.Substring(0, 1).ToUpperInvariant()
        if ($l -ne 'X' -and $l -ne 'A' -and $l -ne 'B') { $out += $l }
    }
    return $out
}

function Find-WrStick {
    # 300: the shared rule (\ianitorpe\stick.id or \w11ppi\stick.id)
    return (Find-IanitorStick)
}

$script:WrHiveStuck = $false   # 268: a hive this tool loaded could not be unloaded

function Get-WrLabelHeight($Label, [int]$Width) {
    return $Label.GetPreferredSize((New-Object System.Drawing.Size($Width, 0))).Height
}

function Get-WrLogDir {
    # the IanitorPE stick's \ianitorpe\logs, else X:\ (as CHKDSK and Save report in Disks)
    if ($LogDir) { return $LogDir }
    $s = Find-WrStick
    if ($s) { return "$s\ianitorpe\logs" }
    return ($env:SystemDrive + '\')   # 2611A
}

function Get-WrLockedDrives {
    # BitLocker volumes the live system cannot read yet (manage-bde.exe or raw -FVE-FS- fallback on LiberNT)
    return @(Get-IanitorLockedDrives)
}

function Get-WrEditionName([string]$Id) {
    switch ($Id) {
        'Core' { 'Home' } 'CoreN' { 'Home N' } 'CoreSingleLanguage' { 'Home Single Language' }
        'Professional' { 'Pro' } 'ProfessionalN' { 'Pro N' } 'ProfessionalWorkstation' { 'Pro for Workstations' }
        'ProfessionalEducation' { 'Pro Education' } 'Education' { 'Education' } 'Enterprise' { 'Enterprise' }
        'EnterpriseS' { 'Enterprise LTSC' } 'IoTEnterpriseS' { 'IoT Enterprise LTSC' }
        default { $Id }
    }
}

function Get-WrFamily([int]$Build) {
    # builds that share one servicing branch (an enablement package turns one into the next), so their components match
    if ($Build -ge 19041 -and $Build -le 19045) { return 19041 }
    if ($Build -eq 22621 -or $Build -eq 22631) { return 22621 }
    if ($Build -eq 26100 -or $Build -eq 26200) { return 26100 }
    return $Build
}

function Get-WrFamilyName([int]$Build) {
    switch (Get-WrFamily $Build) {
        19041 { 'Windows 10 (20H1 to 22H2)' } 22000 { 'Windows 11 21H2' } 22621 { 'Windows 11 22H2/23H2' }
        26100 { 'Windows 11 24H2/25H2' } default { 'build ' + $Build }
    }
}

function Read-WrVersion([string]$Root) {
    # edition, build and patch level from the target's own SOFTWARE hive (reg.exe, so no handle stays open), else the
    # kernel's file version
    $ErrorActionPreference = 'Continue'
    $info = @{ Edition = ''; Build = 0; Ubr = 0; Display = '' }
    $key = 'HKLM\IanitorWR'
    $hive = Join-Path $Root 'Windows\System32\config\SOFTWARE'
    $loaded = $false
    try {
        # 268: the shared mount (a stale HKLM\IanitorWR from a killed run is unloaded first; throws on failure)
        try { Mount-IanitorHive -Name 'IanitorWR' -File $hive -ReadOnly; $loaded = $true } catch { $loaded = $false }
        if ($loaded) {
            $out = & reg.exe query "$key\Microsoft\Windows NT\CurrentVersion" 2>&1 | Out-String
            foreach ($ln in ($out -split "`r?`n")) {
                $m = [regex]::Match($ln, '^\s+(\S+)\s+REG_\w+\s+(.*)$')
                if (-not $m.Success) { continue }
                $v = $m.Groups[2].Value.Trim()
                switch ($m.Groups[1].Value) {
                    'EditionID'      { $info.Edition = $v }
                    'CurrentBuild'   { try { $info.Build = [int]$v } catch { } }
                    'UBR'            { try { $info.Ubr = [Convert]::ToInt32(($v -replace '^0x', ''), 16) } catch { } }
                    'DisplayVersion' { $info.Display = $v }
                }
            }
        }
    } catch { } finally {
        if ($loaded -and -not (Dismount-IanitorHive 'IanitorWR')) {
            # 268: never quiet about a hive left open on the patient's disk
            $script:WrHiveStuck = $true
            try { Write-WrLog ('HKLM\IanitorWR (' + $hive + ') could not be unloaded') } catch { }
        }
    }
    if (-not $info.Build) {
        try {
            $vi = (Get-Item (Join-Path $Root 'Windows\System32\ntoskrnl.exe')).VersionInfo
            $info.Build = [int]$vi.ProductBuildPart; $info.Ubr = [int]$vi.ProductPrivatePart
        } catch { }
    }
    return $info
}

function Find-WrInstalls {
    # every drive with \Windows\System32\config + ntoskrnl.exe, except X: (this PE) and the stick (as Boot repair)
    $list = @()
    foreach ($l in @(Get-WrLocalLetters)) {
        $root = "$($l):\"
        $ok = $false
        try { $ok = (Test-Path "$($l):\Windows\System32\config") -and (Test-Path "$($l):\Windows\System32\ntoskrnl.exe") } catch { $ok = $false }
        if (-not $ok) { continue }
        if ((Test-Path "$($l):\w11ppi") -or (Test-Path "$($l):\ianitorpe\stick.id")) { continue }
        $v = Read-WrVersion $root
        $name = 'Windows'
        if ($v.Build -ge 22000) { $name = 'Windows 11' } elseif ($v.Build -ge 10240) { $name = 'Windows 10' }
        if ($v.Edition) { $name += ' ' + (Get-WrEditionName $v.Edition) }
        if ($v.Display) { $name += ' ' + $v.Display }
        $disk = $null
        try { $disk = (Get-Partition -DriveLetter $l -ErrorAction Stop).DiskNumber } catch { }
        $list += [pscustomobject]@{ Letter = [string]$l; Root = $root; Name = $name; Edition = $v.Edition
                                    Build = $v.Build; Ubr = $v.Ubr; Disk = $disk }
    }
    return , $list
}

function Format-WrTarget($t) {
    $s = $t.Name + ', build ' + $t.Build + '.' + $t.Ubr + ', on ' + $t.Letter + ':'
    if ($null -ne $t.Disk) { $s += ' (disk ' + $t.Disk + ')' }
    return $s
}

# ---------------------------------------------------------------- repair sources --------------------------------------

function Get-WrStickSourceFiles {
    $s = Find-WrStick
    if (-not $s) { return @() }
    $files = @()
    $dirs = @("$s\sources") + @(Get-ChildItem -LiteralPath "$s\win" -Directory -ErrorAction SilentlyContinue |
                                ForEach-Object { Join-Path $_.FullName 'sources' })
    foreach ($d in $dirs) {
        foreach ($n in @('install.wim', 'install.esd')) {
            $p = Join-Path $d $n
            if (Test-Path -LiteralPath $p) { $files += $p }
        }
    }
    return $files
}

function Read-WrSource([string]$Path) {
    # every image in one install.wim/.esd: index, edition, build, patch level
    $out = @()
    $kind = 'wim'; if ($Path -match '\.esd$') { $kind = 'esd' }
    $all = @(Get-WindowsImage -ImagePath $Path -ErrorAction Stop)
    $k = 0
    foreach ($img in $all) {
        $k++
        # 289: one Get-WindowsImage per index of an .esd can take long; let the window paint between them
        if ($script:WrStatus) { try { Set-WrStatus ('Reading the repair source ' + $Path + ': image ' + $k + ' of ' + $all.Count + ' ...') ''; [System.Windows.Forms.Application]::DoEvents() } catch { } }
        try {
            $d = Get-WindowsImage -ImagePath $Path -Index $img.ImageIndex -ErrorAction Stop
            $ver = [version]$d.Version
            $ubr = $ver.Revision; if ($ubr -le 0) { $ubr = [int]$d.SPBuild }
            $out += [pscustomobject]@{ Path = $Path; Kind = $kind; Index = [int]$img.ImageIndex; Name = $img.ImageName
                                       Edition = [string]$d.EditionId; Build = [int]$ver.Build; Ubr = [int]$ubr }
        } catch { }
    }
    return $out
}

function Select-WrSource($Target, $Images) {
    # best image for this Windows: same family only; then same build, the exact patch level (component versions matter
    # more to DISM than the edition), the same edition, and the nearest patch level
    $best = $null; $bestScore = -1
    foreach ($i in @($Images)) {
        if ((Get-WrFamily $i.Build) -ne (Get-WrFamily $Target.Build)) { continue }
        $score = 1000000
        if ($i.Build -eq $Target.Build) { $score += 200000 }
        if ($i.Build -eq $Target.Build -and $i.Ubr -eq $Target.Ubr) { $score += 150000 }
        if ($i.Edition -eq $Target.Edition) { $score += 100000 }
        $score -= [Math]::Min(99999, [Math]::Abs($i.Ubr - $Target.Ubr))
        if ($score -gt $bestScore) { $best = $i; $bestScore = $score }
    }
    return $best
}

function Get-WrVerdict($Target, $Src) {
    if (-not $Src) { return 'none' }
    if ((Get-WrFamily $Src.Build) -ne (Get-WrFamily $Target.Build)) { return 'other' }
    if ($Src.Build -eq $Target.Build -and $Src.Ubr -eq $Target.Ubr) { return 'exact' }
    return 'patch'
}

# ---------------------------------------------------------------- state -----------------------------------------------

$script:WrTargets = @()      # installed Windows found
$script:WrTarget = $null     # the one being repaired
$script:WrImages = @()       # every image read from the candidate sources
$script:WrSource = $null     # the chosen image
$script:WrVerdict = 'none'   # exact | patch | other | none
$script:WrMountedIso = $null
$script:WrPreferPath = $null # a source file the user chose (Choose another source)
$script:WrPlan = @()         # steps of the current run
$script:WrIdx = -1
$script:WrProc = $null
$script:WrReaders = @()
$script:WrRunning = $false
$script:WrConfirmed = $false
$script:WrNeedRepair = $false
$script:WrStoreBad = $false
$script:WrRunLog = $null
$script:WrScratch = $null
$script:WrLine = ''          # the output line being built (progress lines overwrite it with a carriage return)
$script:WrCr = $false
$script:WrOut = $null        # StringBuilder: the current step's output
$script:WrStepStart = $null
$script:WrStopped = $false

# ---------------------------------------------------------------- the window ------------------------------------------

$form = New-IanitorForm -Title 'Ianitor - Windows repair' -Width 860 -Height 680
$form.MinimumSize = New-Object System.Drawing.Size(700, 560)

$top = New-Object System.Windows.Forms.Panel; $top.Dock = 'Top'; $top.Height = 220; $top.BackColor = $IanitorTheme.Slate
$mid = New-Object System.Windows.Forms.Panel; $mid.Dock = 'Fill'; $mid.BackColor = $IanitorTheme.Slate
$mid.Padding = New-Object System.Windows.Forms.Padding(18, 0, 18, 6)
$bottom = New-Object System.Windows.Forms.Panel; $bottom.Dock = 'Bottom'; $bottom.Height = 112; $bottom.BackColor = $IanitorTheme.Slate
$form.Controls.Add($bottom); $form.Controls.Add($top); $form.Controls.Add($mid); $mid.BringToFront()

$head = New-IanitorHeader -Text 'Windows repair'
$head.Location = New-Object System.Drawing.Point(22, 14); $top.Controls.Add($head)
$closeBtn = New-IanitorButton -Text 'Close' -Width 100 -Height 30
$closeBtn.Add_Click({ $form.Close() }); $top.Controls.Add($closeBtn)

$script:WrWhere = New-IanitorLabel -Text 'Looking for installed Windows...' -Dim
$top.Controls.Add($script:WrWhere)
# 310: the red saved-session banner for the chosen Windows (a hidden placeholder until one is needed)
$script:WrSession = New-IanitorLabel -Text ''; $script:WrSession.Visible = $false
$top.Controls.Add($script:WrSession)

$script:WrTargetRow = New-Object System.Windows.Forms.FlowLayoutPanel
$script:WrTargetRow.WrapContents = $true; $script:WrTargetRow.BackColor = $IanitorTheme.Slate
$top.Controls.Add($script:WrTargetRow)

$script:WrSrcLabel = New-IanitorLabel -Text 'Repair source: looking on the stick...' -Dim
$top.Controls.Add($script:WrSrcLabel)

function New-WrButton([string]$Text, [int]$Width, [scriptblock]$OnClick, [switch]$Primary) {
    $b = New-IanitorButton -Text $Text -Width $Width -Height 30
    $b.Margin = New-Object System.Windows.Forms.Padding(2, 2, 6, 4)
    if ($Primary) { $b.FlatAppearance.BorderColor = $IanitorTheme.Amber; $b.ForeColor = $IanitorTheme.Amber; $b.Font = $IanitorTheme.UiFontBold }
    $b.Add_Click($OnClick)
    return $b
}

$script:WrMainRow = New-Object System.Windows.Forms.FlowLayoutPanel
$script:WrMainRow.WrapContents = $true; $script:WrMainRow.BackColor = $IanitorTheme.Slate
$top.Controls.Add($script:WrMainRow)
$script:WrAdvRow = New-Object System.Windows.Forms.FlowLayoutPanel
$script:WrAdvRow.WrapContents = $true; $script:WrAdvRow.BackColor = $IanitorTheme.Slate; $script:WrAdvRow.Visible = $false
$top.Controls.Add($script:WrAdvRow)

$btnRepairAll = New-WrButton 'Check and repair Windows' 220 { Start-WrRun 'repair' } -Primary
$btnCheckAll = New-WrButton 'Check only (no changes)' 190 { Start-WrRun 'check' }
$btnAdvanced = New-WrButton 'Advanced  v' 110 { Switch-WrAdvanced }
$btnSource = New-WrButton 'Choose another source...' 190 { Select-WrOtherSource }
foreach ($b in @($btnRepairAll, $btnCheckAll, $btnAdvanced, $btnSource)) { $script:WrMainRow.Controls.Add($b) }

$advDefs = @(@('Disk check', 'disk'), @('Quick DISM check', 'quick'), @('Full DISM check', 'scan'), @('DISM repair...', 'restore'),
             @('SFC check', 'sfccheck'), @('SFC repair...', 'sfcfix'), @('Cancel unfinished updates...', 'revert'))
foreach ($d in $advDefs) {
    $b = New-WrButton $d[0] 10 { param($s, $e) Start-WrRun ('single:' + $s.Tag) }
    $b.AutoSize = $true; $b.AutoSizeMode = 'GrowOnly'; $b.MinimumSize = New-Object System.Drawing.Size(96, 30); $b.Tag = $d[1]
    $script:WrAdvRow.Controls.Add($b)
}
# 2604A: the reason the DISM buttons are grey, at the end of the row (shown by Set-WrButtons only when they are)
$script:WrNoDismLabel = New-IanitorLabel -Text ('DISM steps: ' + "this system's DISM cannot do this (it has no /Image servicing)") -Dim
$script:WrNoDismLabel.ForeColor = $IanitorTheme.Warn; $script:WrNoDismLabel.Margin = New-Object System.Windows.Forms.Padding(6, 9, 6, 4)
$script:WrNoDismLabel.Visible = $false
$script:WrAdvRow.Controls.Add($script:WrNoDismLabel)

# middle: one row per step, then DISM's own output (hidden until asked for)
$script:WrSteps = New-Object System.Windows.Forms.FlowLayoutPanel
$script:WrSteps.Dock = 'Top'; $script:WrSteps.FlowDirection = 'TopDown'; $script:WrSteps.WrapContents = $false
$script:WrSteps.AutoSize = $true; $script:WrSteps.AutoSizeMode = 'GrowAndShrink'; $script:WrSteps.BackColor = $IanitorTheme.Slate
$script:WrRaw = New-Object System.Windows.Forms.TextBox
$script:WrRaw.Multiline = $true; $script:WrRaw.ReadOnly = $true; $script:WrRaw.ScrollBars = 'Vertical'; $script:WrRaw.WordWrap = $false
$script:WrRaw.Dock = 'Fill'; $script:WrRaw.BackColor = $IanitorTheme.SlateDark; $script:WrRaw.ForeColor = $IanitorTheme.Text
$script:WrRaw.Font = (New-Object System.Drawing.Font('Consolas', 9)); $script:WrRaw.BorderStyle = 'FixedSingle'; $script:WrRaw.Visible = $false
$mid.Controls.Add($script:WrSteps); $mid.Controls.Add($script:WrRaw); $script:WrRaw.BringToFront()

$script:WrIdle = New-IanitorLabel -Text ('Check and repair Windows runs the usual order: a disk check, a full DISM scan, the repair if the ' +
    'scan found damage, then SFC. It asks you to type the drive letter before the first change. Check only runs the ' +
    'read-only steps. The single steps are under Advanced.') -Dim
$script:WrSteps.Controls.Add($script:WrIdle)

# bottom: status, buttons, footnote
$script:WrStatus = New-IanitorLabel -Text '' -Dim
$script:WrStatus.Location = New-Object System.Drawing.Point(22, 6); $bottom.Controls.Add($script:WrStatus)
$script:WrBotRow = New-Object System.Windows.Forms.FlowLayoutPanel
$script:WrBotRow.Location = New-Object System.Drawing.Point(18, 30); $script:WrBotRow.Height = 38; $script:WrBotRow.BackColor = $IanitorTheme.Slate
$bottom.Controls.Add($script:WrBotRow)
$btnRaw = New-WrButton "Show DISM's own output" 200 { Switch-WrRaw }
$btnStop = New-WrButton 'Stop' 90 { Stop-WrStep }; $btnStop.Enabled = $false
$btnDisks = New-WrButton 'Open Disks' 190 { Open-WrDisks }; $btnDisks.Visible = $false
$btnLogs = New-WrButton 'Open the log' 120 { Open-WrLog }; $btnLogs.Visible = $false
foreach ($b in @($btnRaw, $btnStop, $btnDisks, $btnLogs)) { $script:WrBotRow.Controls.Add($b) }
$foot = New-IanitorCredit -Text ('Shut Windows down fully first (no Fast startup or hibernation) and unlock BitLocker. DISM repairs ' +
    "Windows' store of system components from a clean copy; SFC then checks the system files against it. Logs: " + (Get-WrLogDir))
$foot.Location = New-Object System.Drawing.Point(22, 74); $bottom.Controls.Add($foot)

function Update-WrLayout {
    $w = $top.ClientSize.Width
    $closeBtn.Location = New-Object System.Drawing.Point(($w - 124), 12)
    $y = 48
    $script:WrWhere.MaximumSize = New-Object System.Drawing.Size(($w - 44), 0)
    $script:WrWhere.Location = New-Object System.Drawing.Point(22, $y); $y += (Get-WrLabelHeight $script:WrWhere ($w - 44)) + 6
    if ($script:WrSession.Visible) {
        $script:WrSession.MaximumSize = New-Object System.Drawing.Size(($w - 44), 0)
        $script:WrSession.Location = New-Object System.Drawing.Point(22, $y); $y += (Get-WrLabelHeight $script:WrSession ($w - 44)) + 6
    }
    foreach ($row in @($script:WrTargetRow)) {
        if ($row.Controls.Count -gt 0) {
            $row.Visible = $true; $row.Width = $w - 36
            $row.Height = $row.GetPreferredSize((New-Object System.Drawing.Size(($w - 36), 0))).Height
            $row.Location = New-Object System.Drawing.Point(18, $y); $y += $row.Height + 4
        } else { $row.Visible = $false }
    }
    $script:WrSrcLabel.MaximumSize = New-Object System.Drawing.Size(($w - 44), 0)
    $script:WrSrcLabel.Location = New-Object System.Drawing.Point(22, $y); $y += (Get-WrLabelHeight $script:WrSrcLabel ($w - 44)) + 10
    foreach ($row in @($script:WrMainRow, $script:WrAdvRow)) {
        if ($row -eq $script:WrAdvRow -and -not $script:WrAdvOpen) { $row.Visible = $false; continue }
        $row.Visible = $true; $row.Width = $w - 36
        $row.Height = $row.GetPreferredSize((New-Object System.Drawing.Size(($w - 36), 0))).Height
        $row.Location = New-Object System.Drawing.Point(18, $y); $y += $row.Height + 2
    }
    $top.Height = $y + 8
    $mw = $mid.ClientSize.Width - 36
    if ($mw -gt 200) {
        $script:WrIdle.MaximumSize = New-Object System.Drawing.Size($mw, 0)
        foreach ($c in $script:WrSteps.Controls) { if ($c -is [System.Windows.Forms.Panel]) { Set-WrRowWidth $c $mw } }
    }
    $bw = $bottom.ClientSize.Width
    # bottom bar from the top down: status (0-3 lines), the buttons, the footnote; the bar grows to fit
    $y = 6
    $script:WrStatus.MaximumSize = New-Object System.Drawing.Size(($bw - 44), 0)
    $script:WrStatus.Location = New-Object System.Drawing.Point(22, $y)
    if ($script:WrStatus.Text) { $y += (Get-WrLabelHeight $script:WrStatus ($bw - 44)) + 4 }
    $script:WrBotRow.Width = $bw - 36
    $script:WrBotRow.Height = $script:WrBotRow.GetPreferredSize((New-Object System.Drawing.Size(($bw - 36), 0))).Height
    $script:WrBotRow.Location = New-Object System.Drawing.Point(18, $y); $y += $script:WrBotRow.Height + 4
    $foot.MaximumSize = New-Object System.Drawing.Size(($bw - 44), 0)
    $foot.Location = New-Object System.Drawing.Point(22, $y); $y += (Get-WrLabelHeight $foot ($bw - 44)) + 8
    $bottom.Height = $y
}
$script:WrAdvOpen = $false

function Switch-WrAdvanced {
    $script:WrAdvOpen = -not $script:WrAdvOpen
    $btnAdvanced.Text = $(if ($script:WrAdvOpen) { 'Advanced  ^' } else { 'Advanced  v' })
    Update-WrLayout
}

function Switch-WrRaw {
    $script:WrRaw.Visible = -not $script:WrRaw.Visible
    $btnRaw.Text = $(if ($script:WrRaw.Visible) { "Hide DISM's own output" } else { "Show DISM's own output" })
}

function Set-WrStatus([string]$Text, [string]$Kind) {
    $script:WrStatus.Text = $Text
    $script:WrStatus.ForeColor = switch ($Kind) { 'good' { $IanitorTheme.Good } 'bad' { $IanitorTheme.Bad } 'warn' { $IanitorTheme.Warn } default { $IanitorTheme.TextDim } }
    Update-WrLayout
}

# ---------------------------------------------------------------- dialogs ---------------------------------------------

function Show-WrPrompt([string]$Title, [string[]]$Lines, [string]$OkText, [string]$Default) {
    # a themed question with a text box; returns the text typed, or $null on Cancel
    $dlg = New-Object System.Windows.Forms.Form; Set-IanitorOffscreen $dlg   # tests: never on screen
    $dlg.Text = $Title; $dlg.FormBorderStyle = 'FixedDialog'; $dlg.StartPosition = 'CenterParent'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.BackColor = $IanitorTheme.Slate; $dlg.ForeColor = $IanitorTheme.Text; $dlg.Font = $IanitorTheme.UiFont; Set-IanitorIcon $dlg
    $y = 14
    foreach ($ln in $Lines) {
        $l = New-IanitorLabel -Text $ln; $l.MaximumSize = New-Object System.Drawing.Size(468, 0)
        $l.Location = New-Object System.Drawing.Point(16, $y); $dlg.Controls.Add($l); $y += (Get-WrLabelHeight $l 468) + 8
    }
    $tb = New-Object System.Windows.Forms.TextBox
    $tb.BackColor = $IanitorTheme.SlateRise; $tb.ForeColor = $IanitorTheme.Text; $tb.BorderStyle = 'FixedSingle'
    $tb.Location = New-Object System.Drawing.Point(16, ($y + 2)); $tb.Size = New-Object System.Drawing.Size(468, 24)
    if ($Default) { $tb.Text = $Default }
    $dlg.Controls.Add($tb); $y += 40
    $ok = New-IanitorButton -Text $OkText -Width 110 -Height 30; $ok.Location = New-Object System.Drawing.Point(374, $y)
    $cancel = New-IanitorButton -Text 'Cancel' -Width 90 -Height 30; $cancel.Location = New-Object System.Drawing.Point(274, $y)
    $ok.DialogResult = 'OK'; $cancel.DialogResult = 'Cancel'
    $dlg.Controls.Add($ok); $dlg.Controls.Add($cancel); $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    $dlg.ClientSize = New-Object System.Drawing.Size(500, ($y + 44))
    $r = $dlg.ShowDialog($form)
    $text = $tb.Text.Trim(); $dlg.Dispose()
    if ($r -ne 'OK') { return $null }
    return $text
}

function Confirm-WrType([string]$Title, [string[]]$Lines, [string]$Want, [string]$OkText) {
    if ($TestConfirm) { return $true }
    $t = Show-WrPrompt $Title ($Lines + @('Type the drive letter ' + $Want + ' to confirm.')) $OkText ''
    return ($null -ne $t -and $t.TrimEnd(':').ToUpperInvariant() -eq $Want.ToUpperInvariant())
}

function Show-WrInfo([string]$Title, [string[]]$Lines) {
    $dlg = New-Object System.Windows.Forms.Form; Set-IanitorOffscreen $dlg   # tests: never on screen
    $dlg.Text = $Title; $dlg.FormBorderStyle = 'FixedDialog'; $dlg.StartPosition = 'CenterParent'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.BackColor = $IanitorTheme.Slate; $dlg.ForeColor = $IanitorTheme.Text; $dlg.Font = $IanitorTheme.UiFont; Set-IanitorIcon $dlg
    $y = 14
    foreach ($ln in $Lines) {
        $l = New-IanitorLabel -Text $ln; $l.MaximumSize = New-Object System.Drawing.Size(468, 0)
        $l.Location = New-Object System.Drawing.Point(16, $y); $dlg.Controls.Add($l); $y += (Get-WrLabelHeight $l 468) + 8
    }
    $ok = New-IanitorButton -Text 'OK' -Width 100 -Height 30; $ok.Location = New-Object System.Drawing.Point(384, ($y + 6))
    $ok.DialogResult = 'OK'; $dlg.Controls.Add($ok); $dlg.AcceptButton = $ok; $dlg.CancelButton = $ok
    $dlg.ClientSize = New-Object System.Drawing.Size(500, ($y + 50))
    [void]$dlg.ShowDialog($form); $dlg.Dispose()
}

# ---------------------------------------------------------------- targets and sources ---------------------------------

function Set-WrSessionBanner {
    # 310: swap the banner for the chosen Windows' own, or a hidden placeholder
    $new = $null
    if ($script:WrTarget) { try { $new = New-IanitorSavedSessionBanner -Root $script:WrTarget.Root -Width 780 } catch { } }
    if (-not $new) { $new = New-IanitorLabel -Text ''; $new.Visible = $false }
    $old = $script:WrSession
    $top.Controls.Remove($old); $old.Dispose()
    $top.Controls.Add($new); $script:WrSession = $new
}

function Set-WrTarget($t) {
    $script:WrTarget = $t
    Set-WrSessionBanner
    $script:WrWhere.Text = 'Repairing: ' + (Format-WrTarget $t)
    $script:WrWhere.ForeColor = $IanitorTheme.Text
    foreach ($c in $script:WrTargetRow.Controls) {
        if ($c.Tag -is [string] -and $c.Tag.Length -eq 1) {
            $c.ForeColor = $(if ($c.Tag -eq $t.Letter) { $IanitorTheme.Amber } else { $IanitorTheme.Text })
        }
    }
    Update-WrSource
}

function Update-WrSource {
    $t = $script:WrTarget
    if (-not $t) { $script:WrSrcLabel.Text = ''; Update-WrLayout; return }
    # the stick's sources are read only once there is a Windows to repair (VM 1 Dec: reading the .esd took about a
    # minute at start-up, with the window frozen, on a PC with no Windows at all)
    if (-not $script:WrSourcesRead) {
        $script:WrSrcLabel.Text = 'Repair source: looking on the stick...'; $script:WrSrcLabel.ForeColor = $IanitorTheme.TextDim
        Update-WrLayout; [System.Windows.Forms.Application]::DoEvents()
        Find-WrSources; $script:WrSourcesRead = $true
    }
    # a source the user chose wins when it fits; otherwise the best of everything read
    $script:WrSource = $null
    if ($script:WrPreferPath) { $script:WrSource = Select-WrSource $t @($script:WrImages | Where-Object { $_.Path -eq $script:WrPreferPath }) }
    if (-not $script:WrSource) { $script:WrSource = Select-WrSource $t $script:WrImages }
    $script:WrVerdict = Get-WrVerdict $t $script:WrSource
    $s = $script:WrSource
    $want = (Get-WrFamilyName $t.Build) + ' (build ' + $t.Build + ')'
    switch ($script:WrVerdict) {
        'exact' {
            $script:WrSrcLabel.Text = 'Repair source: ' + $s.Path + ', ' + (Get-WrEditionName $s.Edition) + ' (image ' + $s.Index + '), build ' +
                $s.Build + '.' + $s.Ubr + ' - matches this Windows exactly.'
            $script:WrSrcLabel.ForeColor = $IanitorTheme.Good }
        'patch' {
            $script:WrSrcLabel.Text = 'Repair source: ' + $s.Path + ', ' + (Get-WrEditionName $s.Edition) + ' (image ' + $s.Index + '), build ' +
                $s.Build + '.' + $s.Ubr + '. Same version as this Windows, other patch level (' + $t.Build + '.' + $t.Ubr + '): the repair usually ' +
                'works; if DISM cannot find some files, use a source with build ' + $t.Build + '.' + $t.Ubr + '.'
            $script:WrSrcLabel.ForeColor = $IanitorTheme.Warn }
        default {
            $have = @($script:WrImages | ForEach-Object { [string]$_.Build } | Select-Object -Unique)
            if ($have.Count -gt 0) {
                $nsrc = @($script:WrImages | ForEach-Object { [string]$_.Path } | Select-Object -Unique).Count
                $script:WrSrcLabel.Text = 'No usable repair source: ' + $(if ($nsrc -eq 1) { 'the source found holds' } else { 'the sources found hold' }) + ' build ' + ($have -join ', ') + ', but this Windows is ' + $want +
                    '. Repair needs an installer of the same version: use Choose another source. The checks work without one.'
            } else {
                $script:WrSrcLabel.Text = 'No repair source found on the stick (win\<name>\sources\install.wim or .esd). Use Choose another source ' +
                    'for an install.wim, .esd or ISO of ' + $want + '. The checks work without one.'
            }
            $script:WrSrcLabel.ForeColor = $IanitorTheme.Warn }
    }
    Update-WrLayout
}

function Find-WrSources {
    $script:WrImages = @()
    foreach ($f in @(Get-WrStickSourceFiles)) {
        Set-WrStatus ('Reading the repair source ' + $f + ' ...') ''
        [System.Windows.Forms.Application]::DoEvents()
        try { $script:WrImages += @(Read-WrSource $f) } catch { Set-WrStatus ('Could not read ' + $f + '. ' + $_.Exception.Message) 'warn' }
    }
    Set-WrStatus '' ''
}

function Mount-WrIso([string]$Iso) {
    # attach the ISO and return its sources\install.wim/.esd (the Install route attaches ISOs the same way)
    $ErrorActionPreference = 'Continue'
    $img = Get-DiskImage -ImagePath $Iso -ErrorAction SilentlyContinue
    if (-not $img -or -not $img.Attached) { $img = Mount-DiskImage -ImagePath $Iso -PassThru -ErrorAction Stop; $script:WrMountedIso = $Iso }
    $letter = $null
    for ($i = 0; $i -lt 20 -and -not $letter; $i++) {
        $letter = (Get-DiskImage -ImagePath $Iso | Get-Volume -ErrorAction SilentlyContinue).DriveLetter
        if (-not $letter) { Start-Sleep -Milliseconds 500 }
    }
    if (-not $letter) { throw 'The ISO did not get a drive letter. Try another ISO, or copy install.wim off it first.' }
    foreach ($n in @('install.wim', 'install.esd')) { $p = "$($letter):\sources\$n"; if (Test-Path $p) { return $p } }
    throw 'There is no sources\install.wim or install.esd in the ISO. Try another ISO.'
}

function Select-WrOtherSource {
    if ($script:WrRunning) { return }
    $start = Find-WrStick
    if ($start -and (Test-Path "$start\iso")) { $start = "$start\iso" } elseif (-not $start) { $start = $env:SystemDrive + '\' }
    $path = $null
    try {
        $dlg = New-Object System.Windows.Forms.OpenFileDialog
        $dlg.Title = 'Choose a repair source'; $dlg.Filter = 'Windows installer (install.wim, install.esd, ISO)|*.wim;*.esd;*.iso|All files|*.*'
        if (Test-Path $start) { $dlg.InitialDirectory = $start }
        if ($dlg.ShowDialog($form) -eq 'OK') { $path = $dlg.FileName } else { return }
    } catch {
        # the PE's common dialog may not open (it failed for Save report): ask for the path instead
        $path = Show-WrPrompt 'Choose a repair source' @('Type the full path of an install.wim, install.esd or ISO file:') 'Use' ''
        if (-not $path) { return }
    }
    try {
        $file = $path
        if ($path -match '\.iso$') { Set-WrStatus ('Opening ' + $path + ' ...') ''; [System.Windows.Forms.Application]::DoEvents(); $file = Mount-WrIso $path }
        Set-WrStatus ('Reading ' + $file + ' ...') ''; [System.Windows.Forms.Application]::DoEvents()
        $imgs = @(Read-WrSource $file)
        if ($imgs.Count -eq 0) { throw 'There are no Windows images in it. Try another file.' }
        $script:WrImages = $imgs + @($script:WrImages | Where-Object { $_.Path -ne $file })
        $script:WrPreferPath = $file
        Update-WrSource
        Set-WrStatus ('Read ' + $imgs.Count + $(if ($imgs.Count -eq 1) { ' image' } else { ' images' }) + ' from ' + $file + '.') 'good'
    } catch { Set-WrStatus ('Could not read ' + $path + '. ' + $_.Exception.Message) 'bad' }
}

function Find-WrTargetsUi {
    $script:WrTargetRow.Controls.Clear()
    $script:WrHiveStuck = $false
    $script:WrTargets = Find-WrInstalls
    $locked = @(Get-WrLockedDrives)
    # 284: a -Target from another tool that is not found chooses NOTHING (never quietly another Windows)
    $want = ''; $hit = @()
    if ($Target) {
        $want = ([string]$Target).Trim().TrimEnd('\').TrimEnd(':').ToUpperInvariant()
        $hit = @($script:WrTargets | Where-Object { ([string]$_.Letter).ToUpperInvariant() -eq $want })
    }
    $missing = $Target -and -not $hit.Count -and @($script:WrTargets).Count -gt 0
    if (@($script:WrTargets).Count -gt 1 -or $missing) {
        foreach ($t in $script:WrTargets) {
            $b = New-WrButton ('Windows on ' + $t.Letter + ':') 150 { param($s, $e) Set-WrTarget (@($script:WrTargets | Where-Object { $_.Letter -eq $s.Tag })[0]) }
            $b.Tag = $t.Letter; $script:WrTargetRow.Controls.Add($b)
        }
    }
    $again = New-WrButton 'Look again' 110 { Find-WrTargetsUi }; $again.Tag = 0
    $script:WrTargetRow.Controls.Add($again)
    if (@($script:WrTargets).Count -eq 0) {
        $script:WrTarget = $null; Set-WrSessionBanner
        $msg = 'No installed Windows found on the disks.'
        if ($locked.Count) { $msg += ' Locked by BitLocker: ' + (($locked | ForEach-Object { $_ + ':' }) -join ', ') + '. Unlock it first: open Unlock BitLocker in the IanitorPE menu. Then press Look again.' }
        $script:WrWhere.Text = $msg; $script:WrWhere.ForeColor = $IanitorTheme.Warn
        $script:WrSrcLabel.Text = ''
        Set-WrButtons
        Update-WrLayout
        return
    }
    if ($missing) {
        $script:WrTarget = $null; Set-WrSessionBanner
        $script:WrWhere.Text = ('The Windows on ' + $want + ': was not found (the tool that opened this asked for it). Found: ' +
            ((@($script:WrTargets) | ForEach-Object { $_.Letter + ':' }) -join ', ') + '. Pick the one to repair, or Look again.')
        $script:WrWhere.ForeColor = $IanitorTheme.Warn
        $script:WrSrcLabel.Text = ''
    } else {
        $first = $script:WrTargets[0]
        if ($hit.Count) { $first = $hit[0] }   # -Target from another tool (Virus scan): that Windows
        Set-WrTarget $first
    }
    $notes = @()
    if ($locked.Count) { $notes += ('Also on this PC, locked by BitLocker: ' +(($locked | ForEach-Object { $_ + ':' }) -join ', ') + '. To repair the Windows installation on it, unlock it first.') }
    if ($script:WrHiveStuck) { $notes += 'A registry file of this Windows is still open. Do not remove the disk yet. Restart this rescue system (IanitorPE) first.' }
    if ($notes.Count) { Set-WrStatus ($notes -join '  ') $(if ($script:WrHiveStuck) { 'bad' } else { 'warn' }) }
    Set-WrButtons
    Update-WrLayout
}

# ---------------------------------------------------------------- steps -----------------------------------------------

function Get-WrDismArgs([string]$Op) {
    $t = $script:WrTarget
    $a = '/Image:' + $t.Root + ' /Cleanup-Image /' + $Op + ' "/LogPath:' + (Join-Path (Get-WrLogDir) ('ianitor-dism-' + $t.Letter + '-' + $script:WrStamp + '.log')) + '"'
    if ($script:WrScratch) { $a += ' "/ScratchDir:' + $script:WrScratch + '"' }
    return $a
}

function Get-WrSfcExe { return (Join-Path $script:WrTarget.Root 'Windows\System32\sfc.exe') }

$WrDismKinds = @('quick', 'scan', 'restore', 'revert')
$WrNoDismText = "this system's DISM cannot do this (it has no /Image servicing)"
function Test-WrDismCanService {
    # 2604A (Erlend 10 Dec 2026): LiberNT's dism.exe has WIM commands only, no /Image and no /Cleanup-Image (measured
    # 10 Dec 2026 on its amd64 live CD). Asked once with "dism /?" (hidden, at most 10 s), cached. $true when the help
    # names /Image, or when the question itself fails (then the steps run and say what DISM answered, as before).
    # IANITOR_DISM_NO_IMAGE=1 = act as if it has none (tests). -TestTool runs never start the real dism.
    if ($null -ne $script:WrDismOk) { return $script:WrDismOk }
    if ($env:IANITOR_DISM_NO_IMAGE -eq '1') { $script:WrDismOk = $false; return $false }
    if ($TestTool) { $script:WrDismOk = $true; return $true }
    $exe = Join-Path $Sys 'dism.exe'
    if (-not (Test-Path -LiteralPath $exe)) { $script:WrDismOk = $false; return $false }
    # LiberNT's dism lists /Image in its help but answers "unavailable in LiberNT DISM" (error 50; real PC, 26 Dec 2026)
    if (Test-IrlLiberNt) { $script:WrDismOk = $false; return $false }
    $ok = $true
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $exe; $psi.Arguments = '/?'
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $o = $p.StandardOutput.ReadToEndAsync(); $e = $p.StandardError.ReadToEndAsync()
        if ($p.WaitForExit(10000)) {
            $txt = [string]$o.Result + [string]$e.Result
            # "Error: 740" (not elevated) tells nothing about servicing: then keep the buttons as before
            $ok = [bool]($txt -match '(?i)/Image' -or $txt -match '(?i)Error:\s*740|elevat')
        }
        else { try { $p.Kill() } catch { } }
    } catch { $ok = $true }
    $script:WrDismOk = $ok
    return $ok
}

function New-WrStep([string]$Kind) {
    $t = $script:WrTarget
    $L = $t.Letter
    switch ($Kind) {
        'disk' { return @{ Kind = 'disk'; Title = 'Disk check (chkdsk ' + $L + ':, read-only)'; Exe = (Join-Path $Sys 'chkdsk.exe'); Args = ($L + ':'); Write = $false } }
        'quick' { return @{ Kind = 'quick'; Title = 'Quick check (DISM CheckHealth)'; Exe = (Join-Path $Sys 'dism.exe'); Args = { Get-WrDismArgs 'CheckHealth' }; Write = $false } }
        'scan' { return @{ Kind = 'scan'; Title = 'Full scan of the component store (DISM ScanHealth)'; Exe = (Join-Path $Sys 'dism.exe'); Args = { Get-WrDismArgs 'ScanHealth' }; Write = $false } }
        'restore' { return @{ Kind = 'restore'; Title = 'Repair the component store (DISM RestoreHealth)'; Exe = (Join-Path $Sys 'dism.exe'); Write = $true
                              Args = { $s = $script:WrSource; (Get-WrDismArgs 'RestoreHealth') + ' "/Source:' + $s.Kind + ':' + $s.Path + ':' + $s.Index + '" /LimitAccess' } } }
        'revert' { return @{ Kind = 'revert'; Title = 'Cancel unfinished updates (DISM RevertPendingActions)'; Exe = (Join-Path $Sys 'dism.exe'); Args = { Get-WrDismArgs 'RevertPendingActions' }; Write = $true } }
        'sfccheck' { return @{ Kind = 'sfccheck'; Title = 'SFC check of the system files (read-only)'; Exe = (Get-WrSfcExe); Unicode = $true; Write = $false
                               Args = { '/verifyonly /offbootdir=' + $script:WrTarget.Root + ' /offwindir=' + $script:WrTarget.Root + 'Windows /offlogfile=' + (Join-Path (Get-WrLogDir) ('ianitor-sfc-' + $script:WrTarget.Letter + '-' + $script:WrStamp + '.txt')) } } }
        'sfcfix' { return @{ Kind = 'sfcfix'; Title = 'SFC repair of the system files'; Exe = (Get-WrSfcExe); Unicode = $true; Write = $true
                             Args = { '/scannow /offbootdir=' + $script:WrTarget.Root + ' /offwindir=' + $script:WrTarget.Root + 'Windows /offlogfile=' + (Join-Path (Get-WrLogDir) ('ianitor-sfc-' + $script:WrTarget.Letter + '-' + $script:WrStamp + '.txt')) } } }
    }
}

function Format-WrCode([int]$Code) { return ('0x{0:X8}' -f $Code) }

function Test-WrStepSkip($Step) {
    # a reason not to run this step now, or $null
    if ($WrDismKinds -contains $Step.Kind -and -not (Test-WrDismCanService)) { return ('Not run: ' + $WrNoDismText + '.') }   # 2604A
    # Windows' own sfc.exe does not start on LiberNT: an "Entry Point Not Found" box holds up the run (26 Dec 2026)
    if ($Step.Kind -like 'sfc*' -and (Test-IrlLiberNt)) { return 'Not run: SFC cannot run from this rescue system. Run "sfc /scannow" inside Windows later.' }
    switch ($Step.Kind) {
        'restore' {
            if ($script:WrMode -eq 'repair' -and -not $script:WrNeedRepair) { return 'Not needed: the scan found no damage.' }
            if ($script:WrVerdict -eq 'other' -or $script:WrVerdict -eq 'none') {
                $script:WrStoreBad = $true
                return 'Not run: no repair source of the same Windows version (see Repair source above; Choose another source).'
            }
        }
        'revert' {
            if (-not (Test-Path (Join-Path $script:WrTarget.Root 'Windows\WinSxS\pending.xml'))) { return 'Nothing to undo: no unfinished updates (no Windows\WinSxS\pending.xml).' }
        }
        { $_ -eq 'sfccheck' -or $_ -eq 'sfcfix' } {
            if (-not (Test-Path $Step.Exe)) { return 'Not run: this Windows has no sfc.exe. DISM covers the component store.' }
            if ($script:WrStoreBad) { return 'Not run: SFC copies from the component store, which is still damaged. Repair it first.' }
        }
    }
    return $null
}

function Get-WrJudgement($Step, [int]$Code, [string]$Text) {
    # the plain-words result of one step: Kind good | found | bad | info; Stop ends a guided run
    $r = @{ Kind = 'info'; Text = ''; Stop = $false }
    switch ($Step.Kind) {
        'disk' {
            if ($Code -eq 0 -and $Text -notmatch '(?im)found problems|errors found|^\s*Problems were found') { $r.Kind = 'good'; $r.Text = 'No file system problems found.' }
            elseif ($Code -eq 2) { $r.Kind = 'good'; $r.Text = 'No errors; chkdsk suggests a small clean-up (harmless).' }
            else {
                $r.Kind = 'bad'; $r.Stop = $true; $btnDisks.Visible = $true
                Write-WrLog ('chkdsk exit code ' + $Code)
                $r.Text = 'The disk check found file system errors. Repair the disk first: open Disks, select ' + $script:WrTarget.Letter +
                          ':, press Repair disk. Then run this again.'
            }
        }
        { $_ -eq 'quick' -or $_ -eq 'scan' } {
            if ($Text -match 'No component store corruption detected') { $r.Kind = 'good'; $r.Text = 'The component store is healthy.' }
            elseif ($Text -match 'component store is repairable') { $r.Kind = 'found'; $r.Text = 'The component store is damaged and can be repaired.'; $script:WrNeedRepair = $true }
            elseif ($Text -match 'cannot be repaired') {
                $r.Kind = 'bad'; $r.Stop = $true; $script:WrStoreBad = $true
                $r.Text = 'The part of Windows that holds clean copies of its files is too damaged for DISM to fix. Next step: a repair install from inside Windows (keeps your files), or a new install (erases them). First copy your files to another disk.'
            } elseif ($Code -ne 0) { $r.Kind = 'bad'; $r.Stop = $true; $r.Text = 'DISM stopped with error ' + (Format-WrCode $Code) + '. See DISM''s own output and the log.' }
            else { $r.Kind = 'info'; $r.Text = 'Finished; DISM gave no verdict. See its own output.' }
        }
        'restore' {
            if ($Code -eq 0) { $r.Kind = 'good'; $r.Text = 'Repaired. The component store is healthy again.'; $script:WrNeedRepair = $false; $script:WrStoreBad = $false }
            elseif ((Format-WrCode $Code) -eq '0x800F081F') {
                $r.Kind = 'bad'; $r.Stop = $true; $script:WrStoreBad = $true
                $r.Text = 'DISM could not find the files it needs in the source (0x800F081F). Use a source with build ' + $script:WrTarget.Build + '.' +
                          $script:WrTarget.Ubr + ' (Choose another source) and run DISM repair again.'
            } else { $r.Kind = 'bad'; $r.Stop = $true; $script:WrStoreBad = $true; $r.Text = 'The repair failed with error ' + (Format-WrCode $Code) + '. See DISM''s own output and the log.' }
        }
        'revert' {
            if ($Code -eq 0) { $r.Kind = 'good'; $r.Text = 'The unfinished updates were undone. Start Windows normally; Windows Update will offer them again.' }
            else { $r.Kind = 'bad'; $r.Text = 'Cancelling the updates failed with error ' + (Format-WrCode $Code) + '. See DISM''s own output and the log.' }
        }
        { $_ -eq 'sfccheck' -or $_ -eq 'sfcfix' } {
            if ($Text -match 'did not find any integrity violations') { $r.Kind = 'good'; $r.Text = 'The system files are intact.' }
            elseif ($Text -match 'successfully repaired') { $r.Kind = 'good'; $r.Text = 'SFC found damaged system files and repaired them.' }
            elseif ($Text -match 'unable to fix') { $r.Kind = 'bad'; $r.Text = 'SFC found damaged system files it could not fix. The details are in the SFC log on the stick.' }
            elseif ($Text -match 'found integrity violations|found corrupt') { $r.Kind = 'found'; $r.Text = 'SFC found damaged system files. SFC repair (or Check and repair Windows) fixes them.' }
            else {
                # 54B fallback: the target's own sfc.exe did not work inside the PE
                $r.Kind = 'info'
                Write-WrLog ('SFC could not run here, exit code ' + $Code)
                $r.Text = 'SFC could not run from this rescue system. Run "sfc /scannow" inside Windows later.'
            }
        }
    }
    return $r
}

# ---------------------------------------------------------------- step rows -------------------------------------------

function Set-WrRowWidth($Row, [int]$W) {
    $Row.Width = $W
    $res = $Row.Controls['res']; $bar = $Row.Controls['bar']
    $res.MaximumSize = New-Object System.Drawing.Size(($W - 30), 0)
    $y = $res.Top + (Get-WrLabelHeight $res ($W - 30)) + 4
    $bar.Width = $W - 30; $bar.Top = $y
    if ($bar.Visible) { $y = $bar.Bottom + 4 }
    $Row.Height = [Math]::Max(52, $y + 4)
}

function New-WrRow([string]$Title) {
    $mw = [Math]::Max(400, $mid.ClientSize.Width - 36)
    $row = New-IanitorCard -Width $mw -Height 52
    $row.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 6)
    $t = New-IanitorLabel -Text $Title -Heading; $t.Name = 'title'; $t.Location = New-Object System.Drawing.Point(14, 6); $row.Controls.Add($t)
    $res = New-IanitorLabel -Text 'Waiting' -Dim; $res.Name = 'res'; $res.Location = New-Object System.Drawing.Point(14, 28); $row.Controls.Add($res)
    $bar = New-Object System.Windows.Forms.ProgressBar
    $bar.Name = 'bar'; $bar.Location = New-Object System.Drawing.Point(14, 52); $bar.Size = New-Object System.Drawing.Size(($mw - 30), 10)
    $bar.Style = 'Marquee'; $bar.MarqueeAnimationSpeed = 30; $bar.Visible = $false; $row.Controls.Add($bar)
    Set-WrRowWidth $row $mw
    return $row
}

function Set-WrRow($Row, [string]$Text, [string]$Kind, [switch]$Bar) {
    $res = $Row.Controls['res']
    $res.Text = $Text
    $res.ForeColor = switch ($Kind) { 'good' { $IanitorTheme.Good } 'found' { $IanitorTheme.Warn } 'bad' { $IanitorTheme.Bad } 'run' { $IanitorTheme.Text } default { $IanitorTheme.TextDim } }
    $Row.Controls['bar'].Visible = [bool]$Bar
    Set-WrRowWidth $Row $Row.Width
}

# ---------------------------------------------------------------- the runner ------------------------------------------

function Write-WrLog([string]$Text) {
    if (-not $script:WrRunLog) { return }
    try { [IO.File]::AppendAllText($script:WrRunLog, $Text + "`r`n") } catch { }
}

function Set-WrButtons {
    $idle = -not $script:WrRunning
    $has = [bool]$script:WrTarget
    $btnRepairAll.Enabled = $idle -and $has; $btnCheckAll.Enabled = $idle -and $has
    $dismOk = Test-WrDismCanService      # 2604A: the DISM buttons stay, greyed, with the reason beside them
    $btnSource.Enabled = $idle -and $has -and $dismOk
    foreach ($c in $script:WrAdvRow.Controls) {
        if ($c -is [System.Windows.Forms.Label]) { $c.Visible = -not $dismOk; continue }
        $c.Enabled = $idle -and $has -and ($dismOk -or -not ($WrDismKinds -contains [string]$c.Tag))
    }
    foreach ($c in $script:WrTargetRow.Controls) { $c.Enabled = $idle }
}

function Get-WrScratchDir {
    # 60A: on the target (fast, DISM writes there anyway), the stick when the target is short of space, X: last
    if ($TestTool) { $c = Join-Path (Get-WrLogDir) 'scratch'; New-Item -ItemType Directory -Force -Path $c | Out-Null; return $c }   # tests never write to a real C:\
    $cands = @(($script:WrTarget.Root + 'Ianitor-scratch'))
    $s = Find-WrStick; if ($s) { $cands += "$s\ianitorpe\scratch" }
    foreach ($c in $cands) {
        try {
            $free = (New-Object System.IO.DriveInfo($c.Substring(0, 1))).AvailableFreeSpace
            if ($free -ge $WrMinScratch) { New-Item -ItemType Directory -Force -Path $c | Out-Null; return $c }
        } catch { }
    }
    $xs = Join-Path $env:SystemDrive 'ianitor-scratch'   # 2611A: the system drive (X: in WinPE and on a LiberNT live CD)
    try { New-Item -ItemType Directory -Force -Path $xs | Out-Null; return $xs } catch { return $null }
}

function Start-WrRun([string]$Mode) {
    if ($script:WrRunning -or -not $script:WrTarget) { return }
    $kinds = switch -Regex ($Mode) {
        '^repair$' { @('disk', 'scan', 'restore', 'sfcfix') }
        '^check$' { @('disk', 'scan', 'sfccheck') }
        '^single:(.*)$' { @($Matches[1]) }
    }
    $script:WrMode = $Mode
    $plan = @(foreach ($k in $kinds) { New-WrStep $k })
    # single write steps confirm before anything starts (their own warning); guided runs confirm before the first write
    $script:WrConfirmed = $false
    if ($Mode -like 'single:*' -and $plan[0].Write) {
        $why = Test-WrStepSkip $plan[0]
        if ($why) { Show-WrInfo $plan[0].Title @($why); return }
        if (-not (Confirm-WrWrite $plan[0].Kind)) { Set-WrStatus 'Cancelled: nothing was changed.' ''; return }
    }
    $script:WrNeedRepair = $false; $script:WrStoreBad = $false; $script:WrStopped = $false
    $script:WrStamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $dir = Get-WrLogDir
    try { if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null } } catch { $script:LogDir = $env:SystemDrive + '\'; $dir = $script:LogDir }
    $script:WrRunLog = Join-Path $dir ('ianitor-winrepair-' + $script:WrTarget.Letter + '-' + $script:WrStamp + '.txt')
    Write-WrLog ('Ianitor Windows repair, ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ', run: ' + $Mode)
    Write-WrLog ('Target: ' + (Format-WrTarget $script:WrTarget))
    Write-WrLog ('Source: ' + $script:WrSrcLabel.Text)
    if (-not (Test-WrDismCanService)) {
        # 2604A: say which steps cannot run before the first one starts (and before any letter is asked for)
        $skip = @($plan | Where-Object { $WrDismKinds -contains $_.Kind } | ForEach-Object { $_.Title })
        if ($skip.Count) {
            Write-WrLog ('Not run on this system (' + $WrNoDismText + '): ' + ($skip -join '; '))
            Set-WrStatus ('This run skips ' + $skip.Count + ' DISM step(s): ' + $WrNoDismText + '.') 'warn'
        }
    }
    $script:WrScratch = $null
    # not made when DISM cannot run: LiberNT's chkdsk takes a folder made just before it for an error
    if (@($plan | Where-Object { $_.Exe -match 'dism\.exe$' }).Count -and (Test-WrDismCanService)) { $script:WrScratch = Get-WrScratchDir; Write-WrLog ('Scratch: ' + $script:WrScratch) }
    $script:WrSteps.Controls.Clear()
    foreach ($p in $plan) { $p.Row = New-WrRow $p.Title; $script:WrSteps.Controls.Add($p.Row) }
    $script:WrRaw.Clear()
    $script:WrPlan = $plan; $script:WrIdx = -1; $script:WrRunning = $true
    $btnDisks.Visible = $false; $btnLogs.Visible = $true
    Set-WrButtons
    Start-WrNext
}

function Confirm-WrWrite([string]$Kind) {
    $t = $script:WrTarget
    $L = $t.Letter
    $desc = $t.Name + ', build ' + $t.Build + '.' + $t.Ubr
    if ($null -ne $t.Disk) { $desc += ', disk ' + $t.Disk }
    # the DISM-only "DISM repair..." step does not run SFC; the full "Check and repair" run does
    $what = $(if ($script:WrMode -eq 'repair') { 'It replaces damaged system files with clean copies from the repair source. This cannot be undone.' }
              else { 'DISM repairs the part of Windows that holds clean copies of its files, using the repair source. This cannot be undone.' })
    $lines = switch ($Kind) {
        'revert' { @(('Cancel unfinished updates on ' + (Format-WrTarget $t) + '.'),
                     'Use this only when Windows is stuck on "Working on updates" or restarts in a loop after an update. It removes the updates that are not completely installed. This cannot be undone, but Windows Update offers them again later.',
                     'Do not use it on a Windows installation that starts normally.') }
        'sfcfix' { @(('SFC will replace damaged system files on ' + (Format-WrTarget $t) + '. This cannot be undone.'), 'Shut Windows down fully first (no Fast startup or hibernation).') }
        default { @(('Windows repair will change the Windows on ' + $L + ': (' + $desc + '). ' + $what),
                    'Shut Windows down fully first (no Fast startup or hibernation). If the disk is failing, first copy your files to another disk.') }
    }
    $ok = Confirm-WrType 'Confirm the repair' $lines $L 'Repair'
    # 310: a saved session (Fast startup, Hibernate) is discarded or the write is not made; tests with -TestTool never
    # write to a real Windows, so they skip it
    if ($ok -and -not $TestTool) {
        if (-not (Confirm-IanitorSavedSession -Root $t.Root -Owner $form)) { Write-WrLog 'Not confirmed: the saved Windows session was kept.'; return $false }
    }
    if ($ok) { $script:WrConfirmed = $true; Write-WrLog ('Confirmed by typing ' + $L + '.') }
    return $ok
}

function Start-WrNext {
    $script:WrIdx++
    if ($script:WrIdx -ge $script:WrPlan.Count) { Stop-WrRun ''; return }
    $step = $script:WrPlan[$script:WrIdx]
    $why = Test-WrStepSkip $step
    if ($why) {
        Set-WrRow $step.Row $why 'dim'; Write-WrLog ('== ' + $step.Title + ': ' + $why)
        Start-WrNext; return
    }
    if ($step.Write -and -not $script:WrConfirmed) {
        if (-not (Confirm-WrWrite $step.Kind)) {
            for ($i = $script:WrIdx; $i -lt $script:WrPlan.Count; $i++) { Set-WrRow $script:WrPlan[$i].Row 'Not run: the change was not confirmed.' 'dim' }
            Stop-WrRun 'Stopped before the first change: nothing was changed.'; return
        }
    }
    $args1 = $step.Args; if ($args1 -is [scriptblock]) { $args1 = [string](& $args1) }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    if ($TestTool) {
        $psi.FileName = Get-IanitorPsExe
        $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $TestTool + '" ' + [IO.Path]::GetFileName($step.Exe) + ' ' + $args1
    } else { $psi.FileName = $step.Exe; $psi.Arguments = $args1 }
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    Write-WrLog ''; Write-WrLog ('== ' + $step.Title); Write-WrLog ('> ' + $psi.FileName + ' ' + $psi.Arguments)
    $script:WrRaw.AppendText('> ' + [IO.Path]::GetFileName($step.Exe) + ' ' + $args1 + "`r`n")
    try { $script:WrProc = [System.Diagnostics.Process]::Start($psi) }
    catch {
        $msg = 'Could not start: ' + $_.Exception.Message
        Write-WrLog $msg
        if ($step.Kind -like 'sfc*') { Set-WrRow $step.Row 'SFC could not run from this rescue system. Run "sfc /scannow" inside Windows later.' 'dim'; Start-WrNext }
        else { Set-WrRow $step.Row $msg 'bad'; Stop-WrRun $msg }
        return
    }
    $enc = [Text.Encoding]::GetEncoding([Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage)
    if ($step.Unicode -and -not $TestTool) { $enc = [Text.Encoding]::Unicode }   # sfc writes UTF-16 when redirected
    $script:WrReaders = @(
        @{ S = $script:WrProc.StandardOutput.BaseStream; Buf = (New-Object byte[] 4096); Task = $null; Done = $false; Dec = $enc.GetDecoder() },
        @{ S = $script:WrProc.StandardError.BaseStream; Buf = (New-Object byte[] 4096); Task = $null; Done = $false; Dec = $enc.GetDecoder() })
    $script:WrOut = New-Object System.Text.StringBuilder
    $script:WrLine = ''; $script:WrCr = $false
    $script:WrStepStart = Get-Date
    Set-WrRow $step.Row 'Running...' 'run' -Bar
    $btnStop.Enabled = -not $step.Write
    Set-WrStatus ('Step ' + ($script:WrIdx + 1) + ' of ' + $script:WrPlan.Count + ': ' + $step.Title +
                  $(if ($step.Write) { '. This step changes Windows: it cannot be stopped safely, let it finish.' } else { '' })) ''
    $script:WrTimer.Start()
}

function Add-WrText([string]$s) {
    foreach ($ch in $s.ToCharArray()) {
        if ($ch -eq "`n") {
            $line = $script:WrLine.TrimEnd()
            [void]$script:WrOut.AppendLine($line)
            Write-WrLog $line
            if ($line) { $script:WrRaw.AppendText($line + "`r`n") }
            $script:WrLine = ''; $script:WrCr = $false
        } elseif ($ch -eq "`r") { $script:WrCr = $true }
        else {
            if ($script:WrCr) { [void]$script:WrOut.Append($script:WrLine + ' '); $script:WrLine = ''; $script:WrCr = $false }
            if ($ch -ne [char]0) { $script:WrLine += $ch }
        }
    }
}

function Update-WrProgress {
    $step = $script:WrPlan[$script:WrIdx]
    $bar = $step.Row.Controls['bar']
    $seen = $script:WrLine
    if (-not ($seen -match '%')) { $tail = $script:WrOut.ToString(); if ($tail.Length -gt 400) { $tail = $tail.Substring($tail.Length - 400) }; $seen = $tail }
    $pct = $null
    $m = [regex]::Match($seen, 'Total:\s*(\d{1,3})\s*%')
    if ($m.Success) { $pct = [double]$m.Groups[1].Value }
    else {
        $ms = [regex]::Matches($seen, '(\d{1,3}(?:[.,]\d+)?)\s*%')
        if ($ms.Count) { $pct = [double]($ms[$ms.Count - 1].Groups[1].Value -replace ',', '.') }
    }
    $mins = [int]((Get-Date) - $script:WrStepStart).TotalMinutes
    $since = $(if ($mins -lt 1) { 'under a minute so far' } else { [string]$mins + ' min so far' })
    if ($null -ne $pct -and $pct -le 100) {
        if ($bar.Style -ne 'Continuous') { $bar.Style = 'Continuous'; $bar.Maximum = 1000 }
        $bar.Value = [int]($pct * 10)
        $step.Row.Controls['res'].Text = ('Running: ' + $pct + '%  -  ' + $since)
    } else { $step.Row.Controls['res'].Text = ('Running  -  ' + $since) }
}

function Invoke-WrTick {
    if (-not $script:WrProc) { $script:WrTimer.Stop(); return }
    foreach ($r in $script:WrReaders) {
        if ($r.Done) { continue }
        try {
            if ($null -eq $r.Task) { $r.Task = $r.S.ReadAsync($r.Buf, 0, $r.Buf.Length) }
            while ($r.Task.IsCompleted) {
                $n = $r.Task.Result
                if ($n -le 0) { $r.Done = $true; break }
                $chars = New-Object char[] ($r.Dec.GetCharCount($r.Buf, 0, $n))
                [void]$r.Dec.GetChars($r.Buf, 0, $n, $chars, 0)
                Add-WrText (New-Object string (, $chars))
                $r.Task = $r.S.ReadAsync($r.Buf, 0, $r.Buf.Length)
            }
        } catch { $r.Done = $true }
    }
    Update-WrProgress
    $done = @($script:WrReaders | Where-Object { -not $_.Done }).Count -eq 0
    if ($done -and $script:WrProc.HasExited) { $script:WrTimer.Stop(); Complete-WrStep }
}

function Complete-WrStep {
    $step = $script:WrPlan[$script:WrIdx]
    if ($script:WrLine) { Add-WrText "`n" }
    $code = 0; try { $code = $script:WrProc.ExitCode } catch { }
    $script:WrProc.Dispose(); $script:WrProc = $null
    $btnStop.Enabled = $false
    Write-WrLog ('exit ' + $code + ' (' + (Format-WrCode $code) + ')')
    if ($script:WrStopped) {
        Set-WrRow $step.Row 'Stopped by you.' 'dim'
        for ($i = $script:WrIdx + 1; $i -lt $script:WrPlan.Count; $i++) { Set-WrRow $script:WrPlan[$i].Row 'Not run.' 'dim' }
        Stop-WrRun 'Stopped. Nothing was changed by the stopped step (it was read-only).'; return
    }
    $j = Get-WrJudgement $step $code $script:WrOut.ToString()
    Set-WrRow $step.Row $j.Text $j.Kind
    Write-WrLog ('Result: ' + $j.Text)
    if ($j.Stop -and $script:WrIdx -lt $script:WrPlan.Count - 1) {
        for ($i = $script:WrIdx + 1; $i -lt $script:WrPlan.Count; $i++) { Set-WrRow $script:WrPlan[$i].Row 'Not run: an earlier step needs attention first.' 'dim' }
        Stop-WrRun $j.Text; return
    }
    Start-WrNext
}

function Stop-WrStep {
    $step = $null; if ($script:WrIdx -ge 0 -and $script:WrIdx -lt $script:WrPlan.Count) { $step = $script:WrPlan[$script:WrIdx] }
    if (-not $script:WrProc -or -not $step -or $step.Write) { return }
    $script:WrStopped = $true
    Stop-WrTree $script:WrProc
}

function Stop-WrTree($Proc) {
    # 275: end a step with everything it started (DISM runs DismHost.exe), .Kill() when taskkill is missing
    if (-not $Proc) { return }
    try { if ($Proc.HasExited) { return } } catch { return }
    $tk = Join-Path $Sys 'taskkill.exe'
    if (Test-Path -LiteralPath $tk) {
        try {
            $kp = New-Object System.Diagnostics.ProcessStartInfo
            $kp.FileName = $tk; $kp.Arguments = ('/T /F /PID ' + [string]$Proc.Id)
            $kp.UseShellExecute = $false; $kp.CreateNoWindow = $true
            $k = [System.Diagnostics.Process]::Start($kp); [void]$k.WaitForExit(5000); $k.Dispose()
        } catch { }
    }
    try { if (-not $Proc.HasExited) { $Proc.Kill() } } catch { }
}

function Remove-WrScratch {
    # 275: <target>\Ianitor-scratch (or the stick's) goes, also when the window is closed during a step
    if ($script:WrScratch -and $script:WrScratch -notmatch '^X:' -and (Test-Path -LiteralPath $script:WrScratch)) {
        try { Remove-Item -LiteralPath $script:WrScratch -Recurse -Force -ErrorAction Stop; $script:WrScratch = $null }
        catch { Write-WrLog ('Scratch not removed: ' + $script:WrScratch) }
    }
}

function Stop-WrRun([string]$Why) {
    $script:WrRunning = $false
    $btnStop.Enabled = $false
    Remove-WrScratch
    $kinds = @($script:WrPlan | ForEach-Object { $_.Row.Controls['res'].ForeColor })
    if ($Why) { Set-WrStatus ($Why + '  Log: ' + $script:WrRunLog) 'warn' }
    elseif ($kinds -contains $IanitorTheme.Bad) { Set-WrStatus ('Finished, with a problem (see the red line). Log: ' + $script:WrRunLog) 'bad' }
    elseif ($kinds -contains $IanitorTheme.Warn) { Set-WrStatus ('Finished: damage found (see the amber line). Log: ' + $script:WrRunLog) 'warn' }
    else { Set-WrStatus ('Finished. Log: ' + $script:WrRunLog) 'good' }
    Write-WrLog ''; Write-WrLog ('End: ' + $script:WrStatus.Text)
    Set-WrButtons
}

function Open-WrDisks {
    $p = Join-Path $PSScriptRoot 'ianitor-disks-hardware.ps1'
    if (Test-Path $p) { Start-Process -FilePath (Get-IanitorPsExe) -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"' + $p + '"')) | Out-Null }
    else { Set-WrStatus 'Disks is missing from this stick. Open it from the IanitorPE menu, or make the stick again.' 'warn' }
}

function Open-WrLog {
    if ($script:WrRunLog -and (Test-Path $script:WrRunLog)) {
        # the Logs viewer at this log (69A, Erlend 30 Nov); Dossier's notepad only when the viewer is not beside this tool
        $viewer = Join-Path $PSScriptRoot 'ianitor-logs.ps1'
        $dossier = 'X:\Program Files\Dossier\dossier.exe'
        try {
            if (Test-Path $viewer) {
                Start-Process -FilePath (Get-IanitorPsExe) -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"' + $viewer + '"'), '-Open', ('"' + $script:WrRunLog + '"')) | Out-Null
            } elseif (Test-Path $dossier) { Start-Process -FilePath $dossier -ArgumentList @('edit', ('"' + $script:WrRunLog + '"')) | Out-Null }
            else { Start-Process -FilePath 'notepad.exe' -ArgumentList @(('"' + $script:WrRunLog + '"')) | Out-Null }
        } catch { Set-WrStatus ('Could not open the log: ' + $_.Exception.Message) 'bad' }
    }
}

$script:WrTimer = New-Object System.Windows.Forms.Timer
$script:WrTimer.Interval = 250
$script:WrTimer.Add_Tick({ Invoke-WrTick })

$form.Add_FormClosing({
    param($s, $e)
    if ($script:WrRunning -and $script:WrProc) {
        $step = $script:WrPlan[$script:WrIdx]
        if ($step.Write) {
            $e.Cancel = $true
            Set-WrStatus 'A step that changes Windows is running. Let it finish before you close this window. If you stop it, it can leave Windows damaged.' 'bad'
            return
        }
        $script:WrTimer.Stop()
        Stop-WrTree $script:WrProc
        try { [void]$script:WrProc.WaitForExit(5000) } catch { }   # its files in the scratch folder are let go
    }
})
$form.Add_FormClosed({
    Remove-WrScratch
    if ($script:WrMountedIso) { try { Dismount-DiskImage -ImagePath $script:WrMountedIso | Out-Null } catch { } }
})
$form.Add_Resize({ Update-WrLayout })

# an error in the window is logged and shown in the status line, never in .NET's own box (IanitorCommon.ps1)
Register-IanitorErrorCatch -Tool 'winrepair' -Form $form -RenderPng $RenderPng -LogDir $LogDir -OnError { param($t) Set-WrStatus $t 'bad' }

$form.Add_Shown({
    Update-WrLayout
    [System.Windows.Forms.Application]::DoEvents()
    Find-WrTargetsUi   # reads the stick's repair sources itself, once a Windows is found (Update-WrSource)
    if ($AutoRun -and $script:WrTarget) {
        Start-WrRun $AutoRun
        while ($script:WrRunning) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 50 }
    }
    if ($RenderPng) {
        if ($AutoRun) { $script:WrRaw.Visible = $true }
        $wd = $form.Width; $ht = $form.Height   # the whole window, frame included (ClientSize cropped the bottom)
        $bmp = New-Object System.Drawing.Bitmap($wd, $ht)
        $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $wd, $ht)))
        $bmp.Save($RenderPng, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose(); $form.Close()
    }
})

if ($RenderPng) { $form.ShowInTaskbar = $false }
Set-WrButtons
[void]$form.ShowDialog()
if ($RenderPng) { "wrote $RenderPng" }
