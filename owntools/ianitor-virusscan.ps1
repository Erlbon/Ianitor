<#
  ianitor-virusscan.ps1 - "Virus scan": scan an INSTALLED Windows for viruses and unwanted programs with ClamAV, from
  the IanitorPE (feature thread, 1-2 Dec 2026). Decisions: 75B (ClamAV 1.4 LTS), 76C (signatures refreshed on the
  host now, Update button in the PE when there is network), 77B (PUA on for Quick, off for Full), 78A (quarantine on the
  target's own disk, with Undo, shared with the Startup doctor), 176B (every PUA hit's Authenticode signature is
  checked; Microsoft-signed = "probably a false alarm", never quarantined by default).

  - ClamAV (clamscan.exe, unchanged, GPL-2) runs as its own hidden process; this window reads its output on a timer,
    so it stays alive during a scan that can take hours. A second background runspace counts the files for the %.
  - Engine and signatures live on the stick: <stick>\ianitorpe\clamav\bin, \db, \conf (the letter is found, never fixed).
  - Never deletes by default. A hit is reported; Quarantine moves it to <target>\IanitorQuarantine with Undo; a hit on a
    Windows system file is sent to Windows repair (DISM + SFC put back Microsoft's clean copy) before any quarantine.

  Usage:
    ianitor-virusscan.ps1                         # the window
    Test only: -Engine <dir> -Database <dir> (instead of the stick's), -Target <dir> (scan this folder as if it were a
    Windows, e.g. a fake tree), -LogDir <dir>, -AutoScan quick|full (start when the window opens),
    -RenderPng <file> (draw the window to a PNG when the scan has finished, or at once without -AutoScan, and exit).

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1, IanitorCommon.ps1 and IanitorQuarantine.ps1. ASCII only.
#>
[CmdletBinding()]
param([string]$Engine, [string]$Database, [string]$Target, [string]$LogDir, [string]$AutoScan, [string]$RenderPng,
      [int]$TestHeight, [switch]$TestQuarantine, [switch]$TestUpdate)
# -TestUpdate: press Update signatures when the window opens, render when freshclam has finished.
# test only: -TestHeight <px> makes the window that tall for a render; -TestQuarantine quarantines the ticked hits
# after the scan without asking (fake target only), so the render shows the quarantine list.

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\IanitorTheme.ps1"
. "$PSScriptRoot\IanitorCommon.ps1"
. "$PSScriptRoot\IanitorQuarantine.ps1"

# an error inside the window must never raise .NET's JIT/crash dialog (seen on the host 1 Dec): it is logged and
# shown in the status line (handler added below). The mode must be set before the first control exists.
[System.Windows.Forms.Application]::SetUnhandledExceptionMode([System.Windows.Forms.UnhandledExceptionMode]::CatchException)

$VsNeedFreeMB = 1300       # clamscan peaked at ~1.0-1.2 GB in the VM (1 Dec)
$VsOldDays = 7              # 76C: warn when the signatures are older than this

# ---------------------------------------------------------------- facts about the PC ----------------------------------

function Get-VsLetters {
    # local drives only (never a network drive, never X: = this PE)
    $out = @()
    foreach ($d in [System.IO.DriveInfo]::GetDrives()) {
        try { if ($d.DriveType -eq 'Network' -or -not $d.IsReady) { continue } } catch { continue }
        $l = $d.Name.Substring(0, 1).ToUpperInvariant()
        if ($l -ne 'X' -and $l -ne 'A' -and $l -ne 'B') { $out += $l }
    }
    return $out
}

function Find-VsStick {
    # the IanitorPE stick's data partition (300: the shared rule, \ianitorpe\stick.id or \w11ppi\stick.id); a stick
    # with only \ianitorpe\clamav (no stick.id) is still accepted
    $s = Find-IanitorStick
    if ($s) { return $s }
    foreach ($l in @(Get-VsLetters)) { if (Test-Path "$($l):\ianitorpe\clamav\bin\clamscan.exe") { return "$($l):" } }
    return $null
}

function Get-VsPaths {
    $s = Find-VsStick
    $p = @{ Stick = $s; Bin = $Engine; Db = $Database; Conf = $null; Logs = $LogDir; OnCd = $false }
    $cv = $(if ($s) { "$s\ianitorpe\clamav" } else { $null })
    if (-not $cv -or -not (Test-Path -LiteralPath "$cv\bin\clamscan.exe")) {
        $exe = Find-IanitorPart 'clamav\bin\clamscan.exe'   # a LiberNT CD carries ClamAV on its own drive
        if ($exe) { $cv = Split-Path -Parent (Split-Path -Parent $exe); $p.OnCd = $true }
    }
    if (-not $p.Bin -and $cv) { $p.Bin = "$cv\bin" }
    if (-not $p.Db -and $cv) { $p.Db = "$cv\db" }
    if ($p.Bin) {
        foreach ($c in @((Join-Path (Split-Path -Parent $p.Bin) 'conf\freshclam.conf'), (Join-Path $p.Bin 'freshclam.conf'))) {
            if (Test-Path -LiteralPath $c) { $p.Conf = $c; break }
        }
    }
    if (-not $p.Logs) { if ($s) { $p.Logs = "$s\ianitorpe\logs" } else { $p.Logs = $env:SystemDrive + '\' } }
    return $p
}

function Get-VsLockedDrives {
    # BitLocker volumes the live system cannot read yet (manage-bde.exe or raw -FVE-FS- fallback on LiberNT)
    return @(Get-IanitorLockedDrives)
}

function Find-VsTargets {
    # every drive with an installed Windows, except X: and the stick; -Target adds a test folder
    $list = @()
    if ($Target) {
        $r = (Resolve-Path -LiteralPath $Target).Path.TrimEnd('\') + '\'
        $list += [pscustomobject]@{ Letter = 'T'; Root = $r; Name = 'Test target ' + $r; Short = 'Test target' }
    }
    $stick = Find-VsStick
    foreach ($l in @(Get-VsLetters)) {
        if ($stick -and "$($l):" -eq $stick) { continue }
        $ok = $false
        try { $ok = (Test-Path "$($l):\Windows\System32\config") -and (Test-Path "$($l):\Windows\System32\ntoskrnl.exe") } catch { }
        if (-not $ok -or (Test-Path "$($l):\w11ppi") -or (Test-Path "$($l):\ianitorpe\stick.id")) { continue }
        $build = 0
        try { $build = [int](Get-Item "$($l):\Windows\System32\ntoskrnl.exe").VersionInfo.ProductBuildPart } catch { }
        $name = 'Windows'
        if ($build -ge 22000) { $name = 'Windows 11' } elseif ($build -ge 10240) { $name = 'Windows 10' }
        $used = ''
        try { $di = New-Object System.IO.DriveInfo "$($l):"; $used = ', ' + (Format-VsSize ($di.TotalSize - $di.TotalFreeSpace)) + ' used' } catch { }
        $list += [pscustomobject]@{ Letter = [string]$l; Root = "$($l):\"; Name = ($name + ' on ' + $l + ':' + $used + $(if ($build) { ' (build ' + $build + ')' } else { '' }))
                                    Short = ('Windows on ' + $l + ':') }
    }
    return , $list
}

function Format-VsSize([double]$B) {
    if ($B -ge 1GB) { return ('{0:N1} GB' -f ($B / 1GB)) }
    if ($B -ge 1MB) { return ('{0:N0} MB' -f ($B / 1MB)) }
    if ($B -ge 1KB) { return ('{0:N0} KB' -f ($B / 1KB)) }
    return ([string][int64]$B + ' bytes')
}

function Format-VsCount([int]$N, [string]$One, [string]$Many = '') {
    # 295: "1 file", "3 files"
    if (-not $Many) { $Many = $One + 's' }
    return ([string]$N + ' ' + $(if ($N -eq 1) { $One } else { $Many }))
}

function Format-VsBad($Bad) {
    # "x.exe: some error." -> "x.exe (some error)", joined with "; "
    return ((@($Bad) | ForEach-Object { $m = [regex]::Match([string]$_, '^(.*?): (.*)$'); if ($m.Success) { $m.Groups[1].Value + ' (' + $m.Groups[2].Value.TrimEnd('.') + ')' } else { [string]$_ } }) -join '; ')
}

# 267: a hit inside one of these is reported on the WHOLE file (a mailbox, an archive, a disk image, an installer
# package): such a row is not ticked by default, and the confirm says the whole file moves
$VsContainerExt = @('.zip', '.7z', '.rar', '.cab', '.tar', '.gz', '.tgz', '.bz2', '.xz', '.iso', '.img', '.vhd', '.vhdx',
                    '.wim', '.esd', '.pst', '.ost', '.mbox', '.eml', '.msg', '.msi', '.msix', '.appx', '.jar', '.apk', '.dmg')

function Test-VsContainer([string]$Path) {
    try { return ($VsContainerExt -contains ([IO.Path]::GetExtension($Path).ToLowerInvariant())) } catch { return $false }
}

function Format-VsTime([double]$Sec) {
    $t = [TimeSpan]::FromSeconds([Math]::Max(0, $Sec))
    if ($t.TotalHours -ge 1) { return ('{0}:{1:D2}:{2:D2}' -f [int][Math]::Floor($t.TotalHours), $t.Minutes, $t.Seconds) }
    return ('{0}:{1:D2}' -f $t.Minutes, $t.Seconds)
}

function Read-VsSigInfo([string]$Db) {
    # date and version from the 512-byte header of daily.cvd/cld: "ClamAV-VDB:01 Dec 2026 05-32 -0500:28198:..."
    $info = @{ Found = $false; Date = $null; Version = ''; Files = 0 }
    if (-not $Db -or -not (Test-Path -LiteralPath $Db)) { return $info }
    $info.Files = @(Get-ChildItem -LiteralPath $Db -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.cvd', '.cld' }).Count
    foreach ($n in @('daily.cld', 'daily.cvd')) {
        $p = Join-Path $Db $n
        if (-not (Test-Path -LiteralPath $p)) { continue }
        try {
            $fs = [IO.File]::OpenRead($p); $buf = New-Object byte[] 512; [void]$fs.Read($buf, 0, 512); $fs.Close()
            $h = [Text.Encoding]::ASCII.GetString($buf)
            $parts = $h.Split(':')
            if ($parts[0] -eq 'ClamAV-VDB') {
                $info.Found = $true; $info.Version = $parts[2]
                $m = [regex]::Match($parts[1], '(\d{1,2}) (\w{3}) (\d{4})')
                if ($m.Success) { $info.Date = [datetime]::ParseExact(($m.Groups[1].Value.PadLeft(2, '0') + ' ' + $m.Groups[2].Value + ' ' + $m.Groups[3].Value), 'dd MMM yyyy', [Globalization.CultureInfo]::InvariantCulture) }
                break
            }
        } catch { }
    }
    return $info
}

function Get-VsFreeMB {
    try { return [int]((Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).FreePhysicalMemory / 1024) } catch { return -1 }
}

function Test-VsNetwork {
    try { return [System.Net.NetworkInformation.NetworkInterface]::GetIsNetworkAvailable() } catch { return $false }
}

# ---------------------------------------------------------------- what to scan ----------------------------------------

function Get-VsQuickFolders([string]$Root) {
    # where adware, droppers and the files that start with Windows live (Quick). Program Files is in Full.
    $out = @()
    foreach ($u in @(Get-ChildItem -LiteralPath (Join-Path $Root 'Users') -Directory -Force -ErrorAction SilentlyContinue)) {
        if ($u.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }   # 'All Users', 'Default User' links
        foreach ($sub in @('AppData', 'Downloads', 'Desktop')) {
            $p = Join-Path $u.FullName $sub
            if (Test-Path -LiteralPath $p) { $out += $p }
        }
    }
    foreach ($rel in @('ProgramData', 'Windows\Temp', 'Windows\System32\Tasks', 'Windows\Tasks')) {
        $p = Join-Path $Root $rel
        if (Test-Path -LiteralPath $p) { $out += $p }
    }
    return $out
}

function ConvertTo-VsRegex([string]$s) {
    # POSIX-style escape for clamscan's --exclude-dir / --exclude (it matches the full path)
    $sb = New-Object System.Text.StringBuilder
    foreach ($ch in $s.ToCharArray()) {
        if ('\.^$|()[]{}*+?'.IndexOf($ch) -ge 0) { [void]$sb.Append([char]92) }
        [void]$sb.Append($ch)
    }
    return $sb.ToString()
}

function Get-VsExcludes([string]$Root) {
    # never: the quarantine, System Volume Information, WinSxS (huge, signed; DISM checks it), the page/hibernation files
    $r = ConvertTo-VsRegex $Root
    $sep = ConvertTo-VsRegex '\'
    return @{
        Dirs  = @(('^' + $r + 'IanitorQuarantine'), ('^' + $r + 'System Volume Information'), ('^' + $r + 'Windows' + $sep + 'WinSxS'))
        Files = @(('^' + $r + '(pagefile|hiberfil|swapfile)' + (ConvertTo-VsRegex '.') + 'sys$'))
    }
}

# ---------------------------------------------------------------- state -----------------------------------------------

$script:VsPaths = Get-VsPaths
$script:VsTargets = @()
$script:VsTarget = $null
$script:VsKind = 'quick'            # quick | full | folder
$script:VsProc = $null
$script:VsReaders = @()
$script:VsLine = ''
$script:VsScanned = 0
$script:VsFoundLive = 0
$script:VsSkipped = 0
$script:VsFirstFile = $null
$script:VsStart = $null
$script:VsStopped = $false
$script:VsLog = $null
$script:VsCurDir = ''
$script:VsHits = @()
$script:VsCount = $null             # synchronized hashtable filled by the counting runspace
$script:VsCountPs = $null
$script:VsFresh = $null             # freshclam process
$script:VsFreshOut = $null
$script:VsRendered = $false
$script:VsComplete = $false         # 266: the last scan ended with ClamAV's own summary (exit 0 or 1)
$script:VsBusy = $false             # 289: a quarantine, Put back or Delete is running
$script:VsFreshStopped = $false     # 275: Stop pressed during a signature update

# ---------------------------------------------------------------- small UI helpers ------------------------------------

function New-VsIcon([string]$Kind) {
    # small line icons beside every section title (helps techs who read English poorly; same look as Disks' cylinder)
    $p = New-Object System.Windows.Forms.Panel
    $p.Size = New-Object System.Drawing.Size(24, 24); $p.BackColor = $IanitorTheme.Slate; $p.Tag = $Kind
    $p.Add_Paint({
        param($s, $e)
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
        $pen = New-Object System.Drawing.Pen($IanitorTheme.Amber, 2)
        switch ($s.Tag) {
            'windows' { foreach ($r in @(@(3, 3), @(13, 3), @(3, 13), @(13, 13))) { $g.DrawRectangle($pen, $r[0], $r[1], 8, 8) } }
            'search'  { $g.DrawEllipse($pen, 3, 3, 12, 12); $g.DrawLine($pen, 14, 14, 21, 21) }
            'shield'  { $pts = @((New-Object System.Drawing.Point(12, 2)), (New-Object System.Drawing.Point(21, 6)), (New-Object System.Drawing.Point(19, 15)),
                                 (New-Object System.Drawing.Point(12, 22)), (New-Object System.Drawing.Point(5, 15)), (New-Object System.Drawing.Point(3, 6)))
                        $g.DrawPolygon($pen, [System.Drawing.Point[]]$pts) }
            'scan'    { $g.DrawEllipse($pen, 2, 2, 20, 20); $g.DrawLine($pen, 12, 12, 19, 6); $g.FillEllipse((New-Object System.Drawing.SolidBrush($IanitorTheme.Amber)), 10, 10, 4, 4) }
            'list'    { foreach ($y in @(5, 12, 19)) { $g.DrawLine($pen, 3, $y, 5, $y); $g.DrawLine($pen, 9, $y, 21, $y) } }
            'box'     { $g.DrawRectangle($pen, 3, 8, 18, 13); $g.DrawLine($pen, 3, 8, 7, 3); $g.DrawLine($pen, 21, 8, 17, 3); $g.DrawLine($pen, 7, 3, 17, 3); $g.DrawLine($pen, 9, 14, 15, 14) }
        }
        $pen.Dispose()
    })
    return $p
}

function New-VsTitle([string]$Kind, [string]$Text) {
    # a section title row: icon + bold words
    $row = New-Object System.Windows.Forms.Panel
    $row.Height = 30; $row.BackColor = $IanitorTheme.Slate
    $ic = New-VsIcon $Kind; $ic.Location = New-Object System.Drawing.Point(0, 3); $row.Controls.Add($ic)
    $l = New-IanitorLabel -Text $Text -Heading
    $l.Font = (New-Object System.Drawing.Font('Calibri', 13, [System.Drawing.FontStyle]::Bold))
    $l.Location = New-Object System.Drawing.Point(32, 3); $row.Controls.Add($l)
    return $row
}

function New-VsButton([string]$Text, [scriptblock]$OnClick, [switch]$Primary) {
    $b = New-IanitorButton -Text $Text -Width 10 -Height 30
    $b.AutoSize = $true; $b.AutoSizeMode = 'GrowAndShrink'; $b.MinimumSize = New-Object System.Drawing.Size(96, 30)
    $b.Padding = New-Object System.Windows.Forms.Padding(8, 0, 8, 0)
    $b.Margin = New-Object System.Windows.Forms.Padding(0, 2, 8, 4)
    if ($Primary) { $b.FlatAppearance.BorderColor = $IanitorTheme.Amber; $b.ForeColor = $IanitorTheme.Amber; $b.Font = $IanitorTheme.UiFontBold }
    $b.Add_Click($OnClick)
    return $b
}

function Set-VsPicked($Btn, [bool]$On) {
    if ($On) { $Btn.FlatAppearance.BorderColor = $IanitorTheme.Amber; $Btn.ForeColor = $IanitorTheme.Amber; $Btn.BackColor = $IanitorTheme.SlateSel }
    else { $Btn.FlatAppearance.BorderColor = $IanitorTheme.Line; $Btn.ForeColor = $IanitorTheme.Text; $Btn.BackColor = $IanitorTheme.SlateRise }
}

function New-VsRow {
    $f = New-Object System.Windows.Forms.FlowLayoutPanel
    $f.WrapContents = $true; $f.BackColor = $IanitorTheme.Slate; $f.AutoSize = $true; $f.AutoSizeMode = 'GrowAndShrink'
    return $f
}

function New-VsList([string[]]$Cols, [int[]]$Widths, [switch]$Checks) {
    $lv = New-Object System.Windows.Forms.ListView
    $lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.HideSelection = $false; $lv.CheckBoxes = [bool]$Checks
    $lv.BackColor = $IanitorTheme.SlateDark; $lv.ForeColor = $IanitorTheme.Text; $lv.BorderStyle = 'FixedSingle'
    $lv.Font = $IanitorTheme.UiFont; $lv.ShowGroups = $true; $lv.HeaderStyle = 'Nonclickable'; $lv.ShowItemToolTips = $true
    for ($i = 0; $i -lt $Cols.Count; $i++) { [void]$lv.Columns.Add($Cols[$i], $Widths[$i]) }
    return $lv
}

function Set-VsStatus([string]$Text, [string]$Kind) {
    $script:VsStatus.Text = $Text
    $script:VsStatus.ForeColor = switch ($Kind) { 'good' { $IanitorTheme.Good } 'warn' { $IanitorTheme.Warn } 'bad' { $IanitorTheme.Bad } default { $IanitorTheme.TextDim } }
    Update-VsLayout
}

function Show-VsConfirm([string]$Title, [string[]]$Lines, [string]$OkText) {
    if ($script:VsAutoYes) { return $true }   # test only (-TestQuarantine)
    $d = New-IanitorForm -Title $Title -Width 560 -Height 260
    $d.FormBorderStyle = 'FixedDialog'; $d.MaximizeBox = $false; $d.MinimizeBox = $false; $d.StartPosition = 'CenterParent'
    $d.MinimumSize = [System.Drawing.Size]::Empty   # New-IanitorForm's 320 px minimum left an empty area under the buttons (VM 2 Dec 10:44)
    $y = 18
    foreach ($ln in $Lines) {
        $l = New-IanitorLabel -Text $ln; $l.MaximumSize = New-Object System.Drawing.Size(520, 0)
        $l.Location = New-Object System.Drawing.Point(20, $y); $d.Controls.Add($l)
        $y += $l.GetPreferredSize((New-Object System.Drawing.Size(520, 0))).Height + 8
    }
    $ok = New-IanitorButton -Text $OkText -Width 170 -Height 32; $ok.DialogResult = 'OK'
    $ok.FlatAppearance.BorderColor = $IanitorTheme.Amber; $ok.ForeColor = $IanitorTheme.Amber
    $no = New-IanitorButton -Text 'Cancel' -Width 110 -Height 32; $no.DialogResult = 'Cancel'
    $ok.Location = New-Object System.Drawing.Point(20, ($y + 8)); $no.Location = New-Object System.Drawing.Point(200, ($y + 8))
    $d.Controls.Add($ok); $d.Controls.Add($no); $d.AcceptButton = $no; $d.CancelButton = $no
    $d.ClientSize = New-Object System.Drawing.Size(560, ($y + 56))
    return ($d.ShowDialog($form) -eq 'OK')
}

function Get-VsMovedChoiceText($Items) {
    # 1562A: the lines of the "drive letter changed" box, and what the first button says (testable: no window)
    $its = @($Items)
    $first = $its[0]
    $same = ($its.Count -gt 0)
    foreach ($q in $its) { if (-not $q.SameFolderPath -or $q.NewLetter -ne $first.NewLetter) { $same = $false } }
    $lines = @((Get-IqMovedText $first))
    if ($its.Count -gt 1) { $lines += ((Format-VsCount $its.Count 'file') + ' were quarantined that way. Your choice goes for all of them.') }
    $lines += 'Ianitor will not guess where a file belongs, so choose:'
    $btn = 'Put it back on ' + [string]$first.NewLetter + ': (same folder)'
    if (-not $first.NewLetter) { $btn = 'Put it back in the same folder' }
    return @{ Lines = $lines; SameText = $btn; SameOk = $same; FolderText = 'Put it back in a folder I choose...' }
}

function Show-VsMovedChoice($Items) {
    # 1562A: two buttons instead of a refusal. Returns 'SameFolder', 'Folder' or '' (cancelled).
    if ($script:VsMovedAnswer) { return [string]$script:VsMovedAnswer }   # test only
    $t = Get-VsMovedChoiceText $Items
    $d = New-IanitorForm -Title 'Put back: the drive letter changed' -Width 600 -Height 260
    $d.FormBorderStyle = 'FixedDialog'; $d.MaximizeBox = $false; $d.MinimizeBox = $false; $d.StartPosition = 'CenterParent'
    $d.MinimumSize = [System.Drawing.Size]::Empty
    $y = 18
    foreach ($ln in $t.Lines) {
        $l = New-IanitorLabel -Text $ln; $l.MaximumSize = New-Object System.Drawing.Size(560, 0)
        $l.Location = New-Object System.Drawing.Point(20, $y); $d.Controls.Add($l)
        $y += $l.GetPreferredSize((New-Object System.Drawing.Size(560, 0))).Height + 8
    }
    $b1 = New-IanitorButton -Text $t.SameText -Width 270 -Height 32; $b1.DialogResult = 'Yes'; $b1.Enabled = [bool]$t.SameOk
    $b1.FlatAppearance.BorderColor = $IanitorTheme.Amber; $b1.ForeColor = $IanitorTheme.Amber
    $b2 = New-IanitorButton -Text $t.FolderText -Width 260 -Height 32; $b2.DialogResult = 'No'
    $cn = New-IanitorButton -Text 'Cancel' -Width 110 -Height 32; $cn.DialogResult = 'Cancel'
    $b1.Location = New-Object System.Drawing.Point(20, ($y + 8)); $b2.Location = New-Object System.Drawing.Point(300, ($y + 8)); $cn.Location = New-Object System.Drawing.Point(20, ($y + 48))
    $d.Controls.Add($b1); $d.Controls.Add($b2); $d.Controls.Add($cn); $d.AcceptButton = $cn; $d.CancelButton = $cn
    $d.ClientSize = New-Object System.Drawing.Size(600, ($y + 96))
    $res = $d.ShowDialog($form)
    if ($res -eq 'Yes') { return 'SameFolder' }
    if ($res -eq 'No') { return 'Folder' }
    return ''
}

function Get-VsMovedFolder {
    # 1562A: the folder the user chooses for the "folder I choose" button (Ianitor's own picker; the Windows one is empty in WinPE)
    if ($script:VsMovedFolder) { return [string]$script:VsMovedFolder }   # test only
    $f = Select-IanitorFolder -Owner $form -Title 'Where should the file go?' -Note 'The quarantined file is put in the folder you pick, under its own name.' -NoX
    return [string]$f
}

# ---------------------------------------------------------------- the window ------------------------------------------

$form = New-IanitorForm -Title 'Ianitor - Virus scan' -Width 940 -Height 760
$form.MinimumSize = New-Object System.Drawing.Size(720, 560)
if ($TestHeight -gt 0) { $form.ClientSize = New-Object System.Drawing.Size(940, $TestHeight) }
$script:VsAutoYes = $false
$page = New-IanitorScrollPage $form
$root = $page.Root
$script:VsStack = New-Object System.Collections.ArrayList   # @{ C = control; Gap = px; Full = $true/$false }

function Add-VsStack($Ctl, [int]$Gap = 8, [switch]$Full) {
    $root.Controls.Add($Ctl); [void]$script:VsStack.Add(@{ C = $Ctl; Gap = $Gap; Full = [bool]$Full })
}

$head = New-IanitorHeader -Text 'Virus scan'
Add-VsStack $head 4
# 319: what to press first, in one short bold line; the explanation follows, dim
$steps = New-IanitorLabel -Text '1. Pick the Windows.  2. Press Quick scan.'
$steps.Font = $IanitorTheme.UiFontBold
Add-VsStack $steps 4 -Full
$before = New-IanitorLabel -Text 'Before you start: shut Windows down fully (not Fast startup or hibernation) and unlock BitLocker.'
$before.ForeColor = $IanitorTheme.Warn
Add-VsStack $before 4 -Full
$intro =New-IanitorLabel -Text ('Looks for viruses, trojans and unwanted programs (adware, toolbars) on an installed Windows, with ' +
    "ClamAV and its signatures. Nothing is deleted: you see what was found first, then choose. Quarantine moves a file to the " +
    "Windows disk's own IanitorQuarantine folder, where it cannot run, and Undo puts it back.") -Dim
Add-VsStack $intro 14 -Full

# 1. which Windows
Add-VsStack (New-VsTitle 'windows' 'Which Windows') 2 -Full
$script:VsWhere = New-IanitorLabel -Text 'Looking for installed Windows...' -Dim
Add-VsStack $script:VsWhere 4 -Full
$script:VsTargetRow = New-VsRow
Add-VsStack $script:VsTargetRow 12 -Full
# 310: the red saved-session banner for the chosen Windows (a placeholder until one is needed; see Set-VsSessionBanner)
$script:VsSessionIx = $script:VsStack.Count
$script:VsSession = New-IanitorLabel -Text ''; $script:VsSession.Visible = $false
Add-VsStack $script:VsSession 12 -Full

# 2. what to scan
Add-VsStack (New-VsTitle 'search' 'What to scan') 2 -Full
# Erlend 2 Dec 2026 (A): the three buttons START the scan; there is no separate Start button. The unwanted-programs
# tick sits above them, so it is set before the click. Untouched, it follows 77B (on for Quick, off for Full and a
# folder); once he ticks or unticks it, his choice wins.
$script:VsPua = New-Object System.Windows.Forms.CheckBox
$script:VsPua.Text = 'Include unwanted programs (adware, toolbars). More false alarms are possible. Default: on for Quick scan, off for Full scan and Scan a folder.'
$script:VsPua.AutoSize = $true; $script:VsPua.ForeColor = $IanitorTheme.Text; $script:VsPua.BackColor = $IanitorTheme.Slate
$script:VsPua.FlatStyle = 'Flat'; $script:VsPua.Font = $IanitorTheme.UiFont; $script:VsPua.Checked = $true
$script:VsPuaTouched = $false
$script:VsPua.Add_Click({ $script:VsPuaTouched = $true })
Add-VsStack $script:VsPua 6
$script:VsKindRow = New-VsRow
$btnQuick = New-VsButton 'Quick scan' { Start-VsKindScan 'quick' } -Primary
$btnFull = New-VsButton 'Full scan (whole disk)' { Start-VsKindScan 'full' } -Primary
$btnFolder = New-VsButton 'Scan a folder...' { Select-VsFolder } -Primary
foreach ($b in @($btnQuick, $btnFull, $btnFolder)) { $script:VsKindRow.Controls.Add($b) }
Add-VsStack $script:VsKindRow 2 -Full
$script:VsKindText = New-IanitorLabel -Text '' -Dim
Add-VsStack $script:VsKindText 12 -Full
$script:VsFolder = $null

# 3. signatures
Add-VsStack (New-VsTitle 'shield' 'Signatures') 2 -Full
$script:VsSigText = New-IanitorLabel -Text '' -Dim
Add-VsStack $script:VsSigText 2 -Full
$script:VsSigRow = New-VsRow
$btnUpdate = New-VsButton 'Update signatures' { Start-VsUpdate }
$script:VsSigRow.Controls.Add($btnUpdate)
$script:VsSigNote = New-IanitorLabel -Text '' -Dim
$script:VsSigNote.Margin = New-Object System.Windows.Forms.Padding(0, 8, 0, 0)
$script:VsSigNote.MaximumSize = New-Object System.Drawing.Size(700, 0)
$script:VsSigRow.Controls.Add($script:VsSigNote)
Add-VsStack $script:VsSigRow 12 -Full

# 4. scan
Add-VsStack (New-VsTitle 'scan' 'Progress') 2 -Full
$script:VsRunRow = New-VsRow
$btnStop = New-VsButton 'Stop' { Stop-VsScan }; $btnStop.Enabled = $false
$btnLog = New-VsButton 'Open the log' { Open-VsLog }; $btnLog.Enabled = $false
foreach ($b in @($btnStop, $btnLog)) { $script:VsRunRow.Controls.Add($b) }
Add-VsStack $script:VsRunRow 4 -Full
$script:VsStage = New-IanitorLabel -Text 'Not started.' -Heading
Add-VsStack $script:VsStage 4 -Full
$script:VsBar = New-Object System.Windows.Forms.ProgressBar
$script:VsBar.Height = 16; $script:VsBar.Style = 'Continuous'; $script:VsBar.Maximum = 1000
Add-VsStack $script:VsBar 4 -Full
$script:VsDetail = New-IanitorLabel -Text '' -Dim
Add-VsStack $script:VsDetail 12 -Full

# 5. results
Add-VsStack (New-VsTitle 'list' 'What was found') 2 -Full
$script:VsResText = New-IanitorLabel -Text 'Nothing yet: start a scan.' -Dim
Add-VsStack $script:VsResText 4 -Full
$script:VsRes = New-VsList @('File (inside that Windows)', 'Found', 'Signature', 'Size') @(380, 270, 200, 80) -Checks
$script:VsRes.Visible = $false
Add-VsStack $script:VsRes 4 -Full
$script:VsResRow = New-VsRow
$btnQuar = New-VsButton 'Quarantine ticked' { Invoke-VsQuarantine } -Primary
$btnSame = New-VsButton 'Tick all with this name' { Select-VsSameThreat }
$btnNone = New-VsButton 'Untick all' { foreach ($i in $script:VsRes.Items) { $i.Checked = $false } }
$btnRepair = New-VsButton 'Repair with Windows repair' { Open-VsRepair }
$btnShow = New-VsButton 'Show in folder' { Show-VsInFolder }
$btnCopy = New-VsButton 'Copy name' { Copy-VsName }
foreach ($b in @($btnQuar, $btnSame, $btnNone, $btnRepair, $btnShow, $btnCopy)) { $script:VsResRow.Controls.Add($b) }
$script:VsResRow.Visible = $false
Add-VsStack $script:VsResRow 12 -Full

# 6. quarantine
Add-VsStack (New-VsTitle 'box' 'Quarantine on this Windows') 2 -Full
$script:VsQText = New-IanitorLabel -Text '' -Dim
Add-VsStack $script:VsQText 4 -Full
$script:VsQ = New-VsList @('Moved', 'Original file (inside that Windows)', 'Found', 'By') @(150, 400, 260, 90)
$script:VsQ.ShowGroups = $false; $script:VsQ.Visible = $false; $script:VsQ.Tag = [int]1
Add-VsStack $script:VsQ 4 -Full
$script:VsQRow = New-VsRow
$btnUndo = New-VsButton 'Undo (put back)' { Invoke-VsUndo }
$btnDel = New-VsButton 'Delete for good...' { Invoke-VsDelete }
foreach ($b in @($btnUndo, $btnDel)) { $script:VsQRow.Controls.Add($b) }
$script:VsQRow.Visible = $false
Add-VsStack $script:VsQRow 12 -Full

$script:VsStatus = New-IanitorLabel -Text '' -Dim
Add-VsStack $script:VsStatus 8 -Full

$credit = ('ClamAV 1.4 (GPL-2, Cisco Talos) runs unchanged as its own program; signatures are ClamAV''s, fetched by its ' +
    'freshclam. Logs: ' + $script:VsPaths.Logs)
$closeBtn = Add-IanitorPageFoot -Page $page -Form $form -Credit $credit

function Update-VsLayout {
    $w = [Math]::Max(400, $root.ClientSize.Width - 44)
    $y = 14 + $root.AutoScrollPosition.Y
    foreach ($s in $script:VsStack) {
        $c = $s.C
        if (-not $c.Visible) { continue }
        if ($s.Full) {
            if ($c -is [System.Windows.Forms.Label]) { $c.MaximumSize = New-Object System.Drawing.Size($w, 0) }
            elseif ($c -is [System.Windows.Forms.FlowLayoutPanel]) { $c.MaximumSize = New-Object System.Drawing.Size($w, 0); $c.MinimumSize = New-Object System.Drawing.Size($w, 0) }
            else { $c.Width = $w }
        }
        if ($c -is [System.Windows.Forms.ListView]) {
            $rows = [Math]::Max(3, [Math]::Min(14, $c.Items.Count + @($c.Groups | Where-Object { $_.Items.Count }).Count))
            $c.Height = 30 + $rows * 24
            $grow = 0; if ($c.Tag -is [int]) { $grow = $c.Tag }   # the column that takes the spare width
            $fixed = 0; for ($i = 0; $i -lt $c.Columns.Count; $i++) { if ($i -ne $grow) { $fixed += $c.Columns[$i].Width } }
            $c.Columns[$grow].Width = [Math]::Max(200, $w - $fixed - 26)
        }
        $c.Location = New-Object System.Drawing.Point(22, $y)
        $h = $c.Height
        if ($c -is [System.Windows.Forms.FlowLayoutPanel]) { $h = $c.GetPreferredSize((New-Object System.Drawing.Size($w, 0))).Height }
        $y += $h + $s.Gap
    }
}
$form.Add_Resize({ Update-VsLayout })

# ---------------------------------------------------------------- targets, kind, signatures ---------------------------

function Show-VsTargets {
    $script:VsTargets = Find-VsTargets
    $script:VsTargetRow.Controls.Clear()
    $locked = @(Get-VsLockedDrives)
    if (-not $script:VsTargets.Count) {
        $t = 'No installed Windows found on the disks.'
        if ($locked.Count) { $t += ' Locked by BitLocker: ' + (($locked | ForEach-Object { $_ + ':' }) -join ', ') + '. Unlock it first: open Unlock BitLocker in the IanitorPE menu. Then press Look again.' }
        $script:VsWhere.Text = $t; $script:VsWhere.ForeColor = $IanitorTheme.Warn
    } else {
        $t = 'Pick the Windows to scan.'
        if ($locked.Count) { $t += ' Also found, locked by BitLocker (cannot be scanned until unlocked): ' + (($locked | ForEach-Object { $_ + ':' }) -join ', ') + '.' }
        $script:VsWhere.Text = $t; $script:VsWhere.ForeColor = $IanitorTheme.TextDim
        foreach ($tg in $script:VsTargets) {
            $b = New-VsButton $tg.Name { param($s, $e) Set-VsTarget (@($script:VsTargets | Where-Object { $_.Root -eq $s.Tag })[0]) }
            $b.Tag = $tg.Root; $script:VsTargetRow.Controls.Add($b)
        }
    }
    $script:VsTargetRow.Controls.Add((New-VsButton 'Look again' { Show-VsTargets }))
    if ($script:VsTargets.Count) { Set-VsTarget $script:VsTargets[0] } else { $script:VsTarget = $null; Set-VsSessionBanner; Set-VsButtons }
    Update-VsLayout
}

function Set-VsSessionBanner {
    # 310: swap the banner for the chosen Windows' own (or a hidden placeholder when it was shut down fully)
    $old = $script:VsSession
    $new = $null
    if ($script:VsTarget) { try { $new = New-IanitorSavedSessionBanner -Root $script:VsTarget.Root -Width 860 } catch { } }
    if (-not $new) { $new = New-IanitorLabel -Text ''; $new.Visible = $false }
    $root.Controls.Remove($old); $old.Dispose()
    $root.Controls.Add($new)
    $script:VsStack[$script:VsSessionIx].C = $new
    $script:VsSession = $new
}

function Set-VsTarget($t) {
    $script:VsTarget = $t
    foreach ($b in $script:VsTargetRow.Controls) { if ($b.Tag) { Set-VsPicked $b ($b.Tag -eq $t.Root) } }
    Set-VsSessionBanner
    Show-VsKindOverview
    Show-VsQuarantine
    Set-VsButtons
}

function Show-VsKindOverview {
    # before a scan: what each of the three buttons does (each one starts at once)
    $n = 0; if ($script:VsTarget) { $n = @(Get-VsQuickFolders $script:VsTarget.Root).Count }
    $script:VsKindText.Text = ('Each button starts at once. Quick: where adware and malware usually sit (' + $n + ' folders), usually ' +
        'minutes to an hour. Full: the whole Windows disk, many hours. Scan a folder: you pick it first. Stop is under Progress.')
    Update-VsLayout
}

function Start-VsKindScan([string]$Kind) {
    Set-VsKind $Kind
    Start-VsScan
}

function Set-VsKind([string]$Kind) {
    $script:VsKind = $Kind
    if (-not $script:VsPuaTouched) { $script:VsPua.Checked = ($Kind -eq 'quick') }   # 77B: on for Quick, off for Full (and a folder)
    $t = $script:VsTarget
    switch ($Kind) {
        'quick' {
            $n = 0; if ($t) { $n = @(Get-VsQuickFolders $t.Root).Count }
            $script:VsKindText.Text = ('Quick: where adware and malware usually sit - every user''s AppData, Downloads and Desktop, ' +
                'ProgramData, Windows\Temp and the scheduled tasks (' + $n + ' folders). Usually minutes to an hour.')
        }
        'full' {
            $script:VsKindText.Text = ('Full: the whole Windows disk, including Program Files and the Windows folder (but not the update store ' +
                'WinSxS, the page file or the quarantine). It also finds old viruses that infect programs. It is slow: ' +
                'a disk with 50 GB used can take many hours. Leave it running.')
        }
        'folder' {
            $script:VsKindText.Text = ('One folder: ' + $(if ($script:VsFolder) { $script:VsFolder } else { '(none picked yet)' }))
        }
    }
    Update-VsLayout
}

function Select-VsFolder {
    $start = $(if ($script:VsTarget) { $script:VsTarget.Root } else { '' })
    $picked = $null
    try {
        # finding 6 (3 Dec round): Ianitor's own picker (IanitorCommon.ps1); the Windows one is empty in WinPE
        $picked = Select-IanitorFolder -Owner $form -Title 'Pick the folder to scan' -Note 'Every file in it and below it is scanned.' -Start $start
    } catch {
        Set-VsStatus ('The folder picker did not open here (' + $_.Exception.Message + ').') 'warn'
    }
    if ($picked) { $script:VsFolder = $picked; Start-VsKindScan 'folder' }
}

function Show-VsSigs {
    $p = $script:VsPaths
    $haveEngine = $p.Bin -and (Test-Path -LiteralPath (Join-Path $p.Bin 'clamscan.exe'))
    $si = Read-VsSigInfo $p.Db
    if (-not $haveEngine) {
        $script:VsSigText.Text = ('ClamAV is not on this stick (looked for \ianitorpe\clamav\bin\clamscan.exe' +
            $(if ($p.Stick) { ' on ' + $p.Stick } else { '; no IanitorPE stick found' }) + '). Make the stick again in the builder with ClamAV included.')
        $script:VsSigText.ForeColor = $IanitorTheme.Bad
    } elseif (-not $si.Found -and $p.OnCd) {
        $script:VsSigText.Text = 'This CD has no virus list. Connect this PC to the internet and press Update signatures below. The list is kept in memory, so it is lost at restart.'
        $script:VsSigText.ForeColor = $IanitorTheme.Bad
    } elseif (-not $si.Found) {
        $script:VsSigText.Text = ('The virus list on the stick is empty (' + $p.Db + '). Press Update signatures below, or on a PC with ' +
            'internet use "Get virus signatures now" in the Ianitor builder.')
        $script:VsSigText.ForeColor = $IanitorTheme.Bad
    } else {
        $age = $null; if ($si.Date) { $age = [int][Math]::Floor(((Get-Date).Date - $si.Date.Date).TotalDays) }
        $t = 'Signatures from ' + $(if ($si.Date) { $si.Date.ToString('d MMM yyyy', [Globalization.CultureInfo]::InvariantCulture) } else { 'an unknown date' }) +
             ' (daily version ' + $si.Version + ')'
        if ($null -ne $age) { $t += ', ' + $age + ' day' + $(if ($age -eq 1) { '' } else { 's' }) + ' old.' } else { $t += '.' }
        if ($null -ne $age -and $age -gt $VsOldDays) { $t += ' That is old: new malware is missing from them. Update them below, or on a PC with internet with "Get virus signatures now" in the Ianitor builder.'; $script:VsSigText.ForeColor = $IanitorTheme.Warn }
        else { $script:VsSigText.ForeColor = $IanitorTheme.Good }
        $script:VsSigText.Text = $t
    }
    $net = Test-VsNetwork
    $btnUpdate.Enabled = $haveEngine -and $net -and $p.Conf -and -not $script:VsProc -and -not $script:VsFresh -and -not $script:VsBusy
    if (-not $net -and $p.OnCd) { $script:VsSigNote.Text = 'No network. Connect this PC to the internet first.' }
    elseif (-not $net) { $script:VsSigNote.Text = ('No network. Connect this PC, or update the virus list on any PC with internet with ' +
                                                '"Get virus signatures now" in the Ianitor builder.') }
    elseif (-not $p.Conf) { $script:VsSigNote.Text = 'The update settings file is missing on the stick. Make the stick again.' }
    elseif (-not $script:VsFresh -and -not $si.Found) { $script:VsSigNote.Text = 'The first time, this downloads the whole virus list. It can take a while.' }
    elseif (-not $script:VsFresh) { $script:VsSigNote.Text = 'Downloads only what changed (usually a few MB).' }
    Update-VsLayout
    return ($haveEngine -and $si.Found)
}

function Set-VsButtons {
    # 289: VsBusy = a quarantine, Put back or Delete is running (its loop lets the window paint between files)
    $busy = [bool]$script:VsProc -or [bool]$script:VsFresh -or [bool]$script:VsBusy
    $btnStop.Enabled = [bool]$script:VsProc -or [bool]$script:VsFresh   # 275: Stop also ends a signature update
    foreach ($b in @($btnQuick, $btnFull, $btnFolder)) { $b.Enabled = (-not $busy) -and [bool]$script:VsTarget }
    foreach ($b in $script:VsTargetRow.Controls) { $b.Enabled = -not $busy }
    foreach ($b in @($btnQuar, $btnUndo, $btnDel)) { $b.Enabled = -not $busy }
    $script:VsPua.Enabled = -not $busy
}

# ---------------------------------------------------------------- the scan --------------------------------------------

function Get-VsScanRoots {
    $t = $script:VsTarget
    switch ($script:VsKind) {
        'quick' { return @(Get-VsQuickFolders $t.Root) }
        'full' { return @($t.Root) }
        'folder' { return @($script:VsFolder) }
    }
}

function Stop-VsCount {
    if ($script:VsCount) { $script:VsCount.Stop = $true }
    if ($script:VsCountPs) {
        try { [void]$script:VsCountPs.BeginStop($null, $null) } catch { }
        try { $script:VsCountPs.Dispose() } catch { }
        $script:VsCountPs = $null
    }
}

function Start-VsCount([string[]]$Roots, $Ex) {
    # counts files (and bytes) of the scan in a background runspace, so the bar can show a percentage
    Stop-VsCount
    $script:VsCount = [hashtable]::Synchronized(@{ Files = 0; Bytes = [long]0; Done = $false; Stop = $false })
    $ps = [PowerShell]::Create()
    [void]$ps.AddScript({
        param($Roots, $DirRx, $FileRx, $Sync)
        try {
            $dirs = New-Object System.Collections.Stack
            foreach ($r in $Roots) { $dirs.Push($r) }
            $drx = @($DirRx | ForEach-Object { New-Object regex ($_, 'IgnoreCase') })
            $frx = @($FileRx | ForEach-Object { New-Object regex ($_, 'IgnoreCase') })
            while ($dirs.Count -and -not $Sync.Stop) {
                $d = $dirs.Pop()
                try {
                    $di = New-Object System.IO.DirectoryInfo $d
                    foreach ($f in $di.EnumerateFiles()) {
                        $skip = $false; foreach ($x in $frx) { if ($x.IsMatch($f.FullName)) { $skip = $true } }
                        if (-not $skip) { $Sync.Files++; $Sync.Bytes += $f.Length }
                    }
                    foreach ($s in $di.EnumerateDirectories()) {
                        if ($s.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
                        $skip = $false; foreach ($x in $drx) { if ($x.IsMatch($s.FullName)) { $skip = $true } }
                        if (-not $skip) { $dirs.Push($s.FullName) }
                    }
                } catch { }
            }
        } finally {
            $Sync.Done = $true
        }
    }).AddArgument($Roots).AddArgument($Ex.Dirs).AddArgument($Ex.Files).AddArgument($script:VsCount)
    $script:VsCountPs = $ps
    [void]$ps.BeginInvoke()
}

function Start-VsScan {
    if ($script:VsProc -or -not $script:VsTarget) { return }
    if (-not (Show-VsSigs)) { Set-VsStatus 'Cannot scan: ClamAV or its signatures are missing (see Signatures).' 'bad'; return }
    $free = Get-VsFreeMB
    if ($free -ge 0 -and $free -lt $VsNeedFreeMB) {
        Set-VsStatus ('Not enough free memory: ClamAV needs about 1.2 GB for its signatures, and this PC has ' + $free +
                      ' MB free. Close other programs and try again.') 'bad'
        return
    }
    $roots = @(Get-VsScanRoots | Where-Object { $_ -and (Test-Path -LiteralPath $_) })
    if (-not $roots.Count) { Set-VsStatus 'Nothing to scan: none of the folders exist on this Windows.' 'warn'; return }
    $p = $script:VsPaths
    $dir = $p.Logs
    try { if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null } } catch { $dir = $env:SystemDrive + '\' }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $script:VsLog = Join-Path $dir ('ianitor-virusscan-' + $script:VsTarget.Letter + '-' + $stamp + '.txt')
    $ex = Get-VsExcludes $script:VsTarget.Root
    $a = @(('--database=' + $p.Db), '--recursive', ('--log=' + $script:VsLog), '--max-dir-recursion=30')
    if ($script:VsPua.Checked) { $a += '--detect-pua=yes' }
    foreach ($x in $ex.Dirs) { $a += ('--exclude-dir=' + $x) }
    foreach ($x in $ex.Files) { $a += ('--exclude=' + $x) }
    $a += $roots
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = Join-Path $p.Bin 'clamscan.exe'
    $psi.Arguments = (($a | ForEach-Object { '"' + ($_ -replace '\\$', '\\') + '"' }) -join ' ')
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.WorkingDirectory = $p.Bin
    try { $script:VsProc = [System.Diagnostics.Process]::Start($psi) }
    catch { Set-VsStatus ('ClamAV did not start: ' + $_.Exception.Message) 'bad'; return }
    $enc = New-Object System.Text.UTF8Encoding($false)
    $script:VsReaders = @(
        @{ S = $script:VsProc.StandardOutput.BaseStream; Buf = (New-Object byte[] 8192); Task = $null; Done = $false; Dec = $enc.GetDecoder(); Line = ''; Err = $false },
        @{ S = $script:VsProc.StandardError.BaseStream; Buf = (New-Object byte[] 8192); Task = $null; Done = $false; Dec = $enc.GetDecoder(); Line = ''; Err = $true })
    $script:VsScanned = 0; $script:VsFoundLive = 0; $script:VsSkipped = 0; $script:VsFirstFile = $null; $script:VsCurDir = ''
    $script:VsStart = Get-Date; $script:VsStopped = $false
    Start-VsCount $roots $ex
    $script:VsRes.Items.Clear(); $script:VsRes.Groups.Clear(); $script:VsRes.Visible = $false; $script:VsResRow.Visible = $false
    $script:VsResText.Text = 'Scanning...'; $script:VsResText.ForeColor = $IanitorTheme.TextDim
    $script:VsBar.Style = 'Marquee'; $script:VsBar.MarqueeAnimationSpeed = 30
    $script:VsStage.Text = 'Loading ClamAV''s signatures (about 3.6 million; takes 10-60 seconds)...'
    $script:VsStage.ForeColor = $IanitorTheme.WhiteWarm
    $script:VsDetail.Text = ($script:VsTarget.Short + ', ' + $(switch ($script:VsKind) { 'quick' { 'Quick scan' } 'full' { 'Full scan' } default { 'one folder' } }) +
                             $(if ($script:VsPua.Checked) { ', unwanted programs included' } else { '' }) + '. Log: ' + $script:VsLog)
    $btnLog.Enabled = $true
    Set-VsStatus '' ''
    Set-VsButtons; Show-VsSigs | Out-Null
    $script:VsTimer.Start()
}

function Add-VsLine([string]$Line, [bool]$Err) {
    if (-not $Line) { return }
    if ($Err) { return }   # stderr: loading bars and LibClamAV warnings; the log keeps what matters
    $m = [regex]::Match($Line, '^(.*): (\S.*) FOUND$')
    if ($m.Success) { $script:VsFoundLive++; $script:VsScanned++; Set-VsCurDir $m.Groups[1].Value; return }
    if ($Line -match '^WARNING: Can''t open file ') { $script:VsSkipped++; return }
    $m = [regex]::Match($Line, '^(.*): (OK|Empty file|Excluded|Symbolic link)$')
    if ($m.Success) {
        if (-not $script:VsFirstFile) { $script:VsFirstFile = Get-Date }
        $script:VsScanned++; Set-VsCurDir $m.Groups[1].Value
    }
}

function Set-VsCurDir([string]$Path) {
    $script:VsCurDir = $Path
    if (-not $script:VsFirstFile) { $script:VsFirstFile = Get-Date }
}

function Invoke-VsTick {
    if ($script:VsFresh) { Invoke-VsFreshTick; return }
    if (-not $script:VsProc) { $script:VsTimer.Stop(); return }
    foreach ($r in $script:VsReaders) {
        if ($r.Done) { continue }
        try {
            if ($null -eq $r.Task) { $r.Task = $r.S.ReadAsync($r.Buf, 0, $r.Buf.Length) }
            while ($r.Task.IsCompleted) {
                $n = $r.Task.Result
                if ($n -le 0) { $r.Done = $true; break }
                $chars = New-Object char[] ($r.Dec.GetCharCount($r.Buf, 0, $n))
                [void]$r.Dec.GetChars($r.Buf, 0, $n, $chars, 0)
                $text = $r.Line + (New-Object string (, $chars))
                $parts = $text -split "`r?`n|`r"
                for ($i = 0; $i -lt $parts.Count - 1; $i++) { Add-VsLine $parts[$i] $r.Err }
                $r.Line = $parts[$parts.Count - 1]
                $r.Task = $r.S.ReadAsync($r.Buf, 0, $r.Buf.Length)
            }
        } catch { $r.Done = $true }
    }
    Update-VsProgress
    $open = @($script:VsReaders | Where-Object { -not $_.Done }).Count
    if ($open -eq 0 -and $script:VsProc.HasExited) { $script:VsTimer.Stop(); Complete-VsScan }
}

function Update-VsProgress {
    $el = ((Get-Date) - $script:VsStart).TotalSeconds
    $c = $script:VsCount
    if (-not $script:VsFirstFile) {
        $script:VsDetail.Text = ('Elapsed ' + (Format-VsTime $el) + '.  Counting the files to scan: ' + ('{0:N0}' -f $c.Files) + ' so far.')
        return
    }
    $script:VsStage.Text = 'Scanning...'
    $parts = @(('{0:N0}' -f $script:VsScanned) + $(if ($c.Done) { ' of ' + ('{0:N0}' -f $c.Files) } else { '' }) + ' files')
    $parts += ([string]$script:VsFoundLive + ' found')
    if ($script:VsSkipped) { $parts += ([string]$script:VsSkipped + ' could not be opened') }
    $parts += ('elapsed ' + (Format-VsTime $el))
    if ($c.Done -and $c.Files -gt 0) {
        if ($script:VsBar.Style -ne 'Continuous') { $script:VsBar.Style = 'Continuous' }
        $frac = [Math]::Min(1.0, $script:VsScanned / [double]$c.Files)
        $script:VsBar.Value = [int]($frac * 1000)
        $scanSec = ((Get-Date) - $script:VsFirstFile).TotalSeconds
        if ($frac -gt 0.02 -and $scanSec -gt 20) { $parts += ('about ' + (Format-VsTime ($scanSec / $frac - $scanSec)) + ' left') }
    }
    $cur = $script:VsCurDir
    try { $cur = Split-Path -Parent $cur } catch { }
    if ($cur.Length -gt 110) { $cur = '...' + $cur.Substring($cur.Length - 107) }
    $script:VsDetail.Text = (($parts -join ',  ') + "`r`nNow in: " + $cur)
}

function Stop-VsTree($Proc) {
    # 275: end a child program with everything it started (taskkill /T), .Kill() when taskkill is missing
    if (-not $Proc) { return }
    try { if ($Proc.HasExited) { return } } catch { return }
    $tk = Join-Path $env:SystemRoot 'System32\taskkill.exe'
    if (Test-Path -LiteralPath $tk) {
        try {
            $kp = New-Object System.Diagnostics.ProcessStartInfo
            $kp.FileName = $tk; $kp.Arguments = ('/T /F /PID ' + [string]$Proc.Id)
            $kp.UseShellExecute = $false; $kp.CreateNoWindow = $true
            $k = [System.Diagnostics.Process]::Start($kp)
            [void]$k.WaitForExit(5000); $k.Dispose()
        } catch { }
    }
    try { if (-not $Proc.HasExited) { $Proc.Kill() } } catch { }
}

function Stop-VsScan {
    if ($script:VsFresh) { $script:VsFreshStopped = $true; Stop-VsTree $script:VsFresh; return }
    if (-not $script:VsProc) { return }
    $script:VsStopped = $true
    Stop-VsTree $script:VsProc
    # a stopped scan left a log with only clamscan's dashes line (VM 2 Dec 09:22 and 10:44): say so in it
    try { [void]$script:VsProc.WaitForExit(3000) } catch { }
    Add-VsReport 'Scan stopped before the end (Stop, or the window was closed). Nothing was changed.'
}

function Get-VsSigner([string]$Path) {
    # 176B: the Authenticode signature of a hit. Catalog-signed Windows files cannot be checked offline unless the PE
    # itself knows the same file (its own catalogs), so those come back "not checkable here", never "Microsoft-signed".
    try {
        $s = Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop
        $subj = ''; if ($s.SignerCertificate) { $subj = [string]$s.SignerCertificate.Subject }
        $cn = ''; $m = [regex]::Match($subj, 'CN=("[^"]+"|[^,]+)'); if ($m.Success) { $cn = $m.Groups[1].Value.Trim('"') }
        switch ([string]$s.Status) {
            'Valid' {
                if ($subj -match 'O=Microsoft Corporation') { return @{ Kind = 'ms'; Text = 'Signed by Microsoft' } }
                return @{ Kind = 'signed'; Text = ('Signed by ' + $cn) }
            }
            'NotSigned' { return @{ Kind = 'none'; Text = 'Not signed' } }
            'UnknownError' { return @{ Kind = 'none'; Text = 'Not signed (not a program)' } }
            'HashMismatch' { return @{ Kind = 'broken'; Text = 'Signature broken: file was changed' } }
            default { return @{ Kind = 'other'; Text = 'Signature not checked' } }
        }
    } catch { return @{ Kind = 'other'; Text = 'Signature not checked' } }
}

function Test-VsSystemPath([string]$Path, [string]$Root) {
    # a Windows system file: under <root>Windows\ but not Windows\Temp (malware likes Temp)
    $w = Join-Path $Root 'Windows\'
    if (-not $Path.StartsWith($w, [StringComparison]::OrdinalIgnoreCase)) { return $false }
    return -not $Path.StartsWith((Join-Path $Root 'Windows\Temp\'), [StringComparison]::OrdinalIgnoreCase)
}

function Read-VsHits([string]$Log, [string]$Root) {
    # the hits from ClamAV's own log (UTF-8), each classified and signature-checked (hits only)
    $hits = @()
    if (-not (Test-Path -LiteralPath $Log)) { return , $hits }
    $lines = [IO.File]::ReadAllLines($Log, [Text.Encoding]::UTF8)
    $seen = 0
    foreach ($ln in $lines) {
        $m = [regex]::Match($ln, '^(.*): (\S.*) FOUND$')
        if (-not $m.Success) { continue }
        $seen++
        if ($script:VsStage -and ($seen % 5) -eq 1) {
            # 289: a signature check per hit can take a while on many hits; let the window paint
            $script:VsStage.Text = 'Checking the signatures of the found files (' + $seen + ')...'
            [System.Windows.Forms.Application]::DoEvents()
        }
        $path = $m.Groups[1].Value; $threat = $m.Groups[2].Value
        $exists = Test-Path -LiteralPath $path
        $size = 0; if ($exists) { try { $size = (Get-Item -LiteralPath $path -Force).Length } catch { } }
        $sig = @{ Kind = 'other'; Text = 'File not found any more' }
        if ($exists) { $sig = Get-VsSigner $path }
        $pua = $threat -like 'PUA.*'
        $sys = Test-VsSystemPath $path $Root
        $group = 'malware'
        if ($pua -and $sig.Kind -eq 'ms') { $group = 'msfalse' }
        elseif ($sys) { $group = 'system' }
        elseif ($pua) { $group = 'pua' }
        $hits += [pscustomobject]@{ Path = $path; Threat = $threat; Pua = $pua; System = $sys; Group = $group
                                    Sig = $sig.Text; SigKind = $sig.Kind; Size = $size; Exists = $exists; Done = ''
                                    Container = (Test-VsContainer $path) }
    }
    return , $hits
}

function Get-VsSummary([string]$Log) {
    $s = @{ Scanned = ''; Errors = ''; Data = ''; Time = '' }
    if (-not (Test-Path -LiteralPath $Log)) { return $s }
    foreach ($ln in [IO.File]::ReadAllLines($Log, [Text.Encoding]::UTF8)) {
        if ($ln -match '^Scanned files: (\d+)') { $s.Scanned = $Matches[1] }
        elseif ($ln -match '^Total errors: (\d+)') { $s.Errors = $Matches[1] }
        elseif ($ln -match '^Data scanned: (.+)$') { $s.Data = $Matches[1] }
        elseif ($ln -match '^Time: [\d.]+ sec \((.+)\)') { $s.Time = $Matches[1] }
    }
    return $s
}

function Complete-VsScan {
    $code = -1; try { $code = $script:VsProc.ExitCode } catch { }
    try { $script:VsProc.Dispose() } catch { }
    $script:VsProc = $null
    Stop-VsCount
    $script:VsBar.Style = 'Continuous'
    $sum = Get-VsSummary $script:VsLog
    $script:VsHits = Read-VsHits $script:VsLog $script:VsTarget.Root
    $n = $script:VsHits.Count
    $tail = ''
    if ($sum.Scanned) { $tail = ('{0:N0}' -f [int]$sum.Scanned) + ' files' + $(if ($sum.Data) { ', ' + $sum.Data } else { '' }) + $(if ($sum.Time) { ', ' + $sum.Time } else { '' }) + '.' }
    if ($sum.Errors -and [int]$sum.Errors -gt 0) { $tail += ' ' + (Format-VsCount ([int]$sum.Errors) 'file could' 'files could') + ' not be opened (in use or no access; listed in the log).' }
    # 266: finished only with exit 0 (clean) or 1 (found) AND ClamAV's own summary in the log. A crash or an
    # out-of-memory kill gives another code and no summary: never "nothing found".
    $complete = ($code -eq 0 -or $code -eq 1) -and [bool]$sum.Scanned
    $script:VsComplete = $complete -and -not $script:VsStopped
    if ($script:VsStopped) {
        $script:VsStage.Text = 'Stopped by you. What was found until then is below.'; $script:VsStage.ForeColor = $IanitorTheme.Warn
    } elseif (-not $complete) {
        $script:VsStage.Text = ('The scan did not finish. Results so far are below, but the rest of the disk was not checked. Log: ' + $script:VsLog)
        $script:VsStage.ForeColor = $IanitorTheme.Bad
        Add-VsReport ('ClamAV ended with exit ' + $code + $(if ($sum.Scanned) { '' } else { ' and no summary' }) + ': scan NOT complete')
    } elseif ($n) {
        $script:VsStage.Text = 'Finished: ' + $n + ' file' + $(if ($n -eq 1) { '' } else { 's' }) + ' found. Nothing has been changed yet.'
        $script:VsStage.ForeColor = $IanitorTheme.Warn; $script:VsBar.Value = 1000
    } else {
        $script:VsStage.Text = 'Finished: nothing found.'; $script:VsStage.ForeColor = $IanitorTheme.Good; $script:VsBar.Value = 1000
    }
    $script:VsDetail.Text = $tail + "`r`nLog: " + $script:VsLog
    Show-VsHits
    Set-VsButtons; Show-VsSigs | Out-Null
    Update-VsLayout
    if ($TestQuarantine -and $Target) { $script:VsAutoYes = $true; Invoke-VsQuarantine; $script:VsAutoYes = $false }
    if ($RenderPng -and -not $script:VsRendered) { Save-VsPng }
}

$VsGroupText = [ordered]@{
    system  = 'Windows system files: repair them first with Windows repair (quarantine could stop Windows from starting)'
    malware = 'Viruses and malware: quarantine them'
    pua     = 'Unwanted programs (adware, toolbars): can be a false alarm, check the names'
    msfalse = 'Signed by Microsoft: probably a false alarm (not ticked)'
}

function Show-VsHits {
    $lv = $script:VsRes
    $lv.BeginUpdate(); $lv.Items.Clear(); $lv.Groups.Clear()
    $counts = @{}
    foreach ($k in $VsGroupText.Keys) {
        $hs = @($script:VsHits | Where-Object { $_.Group -eq $k })
        if (-not $hs.Count) { continue }
        $names = @($hs | Select-Object -ExpandProperty Threat -Unique)
        $g = New-Object System.Windows.Forms.ListViewGroup($k, ($VsGroupText[$k] + '  (' + $hs.Count + ' file' + $(if ($hs.Count -eq 1) { '' } else { 's' }) +
                                                                 $(if ($names.Count -gt 1) { ', ' + $names.Count + ' names' } else { '' }) + ')'))
        [void]$lv.Groups.Add($g); $counts[$k] = $hs.Count
        # group by threat name inside the group, biggest first: a file infector shows as one run of many rows
        $order = @($hs | Group-Object Threat | Sort-Object Count -Descending)
        foreach ($grp in $order) {
            foreach ($h in @($grp.Group | Sort-Object Path)) {
                # the path inside the Windows (the root is in the section above); the full path is in the log
                $shown = [string]$h.Path
                $rt = $script:VsTarget.Root
                if ($shown.StartsWith($rt, [StringComparison]::OrdinalIgnoreCase)) { $shown = $shown.Substring($rt.Length) }
                $it = New-Object System.Windows.Forms.ListViewItem($shown)
                $it.ToolTipText = [string]$h.Path
                $c2 = ([string]$h.Threat -replace '\.UNOFFICIAL$', ''); if ($grp.Count -gt 1) { $c2 += '  (x' + $grp.Count + ')' }
                $c3 = [string]$h.Sig; if ($h.Container) { $c3 = 'Inside an archive: the whole file moves' }
                if ($h.Done) { $c3 = [string]$h.Done }
                $c4 = '-'; if ($h.Exists) { $c4 = [string](Format-VsSize $h.Size) }
                [void]$it.SubItems.Add($c2); [void]$it.SubItems.Add($c3); [void]$it.SubItems.Add($c4)
                $it.Group = $g; $it.Tag = $h
                # 267: an archive, mailbox or disk image is never ticked by default (the whole file would move)
                $it.Checked = ($k -eq 'malware' -or $k -eq 'pua') -and $h.Exists -and -not $h.Done -and -not $h.Container
                if ($h.Done) { $it.ForeColor = $IanitorTheme.TextDim }
                elseif ($k -eq 'system' -or $k -eq 'malware') { $it.ForeColor = $IanitorTheme.Bad }
                elseif ($k -eq 'pua') { $it.ForeColor = $IanitorTheme.Warn }
                else { $it.ForeColor = $IanitorTheme.TextDim }
                [void]$lv.Items.Add($it)
            }
        }
    }
    $lv.EndUpdate()
    $n = $script:VsHits.Count
    $lv.Visible = $n -gt 0; $script:VsResRow.Visible = $n -gt 0
    $btnRepair.Visible = $counts.ContainsKey('system')
    if (-not $n) {
        $script:VsResText.Text = $(if (-not $script:VsLog) { 'Nothing yet: start a scan.' }
                                   elseif ($script:VsComplete) { 'Nothing found.' }
                                   else { 'Nothing found until the scan ended, but it did NOT cover everything.' })
        $script:VsResText.ForeColor = $(if ($script:VsLog -and -not $script:VsComplete) { $IanitorTheme.Warn } else { $IanitorTheme.TextDim })
    } else {
        $t = 'Ticked rows are quarantined when you click Quarantine ticked. Viruses and unwanted programs are ticked; Windows system files, files signed by Microsoft and archives or mailboxes are not.'
        if (@($script:VsHits | Where-Object { $_.Container }).Count) { $t += ' A hit inside an archive or mailbox (.zip, .pst, ...) is in one file in it, but quarantine moves the WHOLE file.' }
        if ($counts.ContainsKey('system')) { $t += ' For system files, Repair with Windows repair puts back Microsoft''s clean copy; scan again afterwards.' }
        if (@($script:VsHits | Where-Object { $_.Pua -and $_.SigKind -in 'none', 'other' -and $_.System }).Count) {
            $t += ' "Not signed" on a Windows file usually means only that this tool cannot check its signature here.'
        }
        $script:VsResText.Text = $t; $script:VsResText.ForeColor = $IanitorTheme.Text
    }
    Update-VsLayout
}

function Get-VsSelectedHit {
    if ($script:VsRes.SelectedItems.Count) { return $script:VsRes.SelectedItems[0].Tag }
    Set-VsStatus 'Click a row first.' 'warn'
    return $null
}

function Select-VsSameThreat {
    $h = Get-VsSelectedHit; if (-not $h) { return }
    foreach ($i in $script:VsRes.Items) { if ($i.Tag.Threat -eq $h.Threat -and -not $i.Tag.Done -and $i.Tag.Exists) { $i.Checked = $true } }
}

function Invoke-VsQuarantine {
    $items = @($script:VsRes.CheckedItems | ForEach-Object { $_ })
    if (-not $items.Count) { Set-VsStatus 'Nothing ticked.' 'warn'; return }
    $risky = @($items | Where-Object { $_.Tag.Group -in 'system', 'msfalse' })
    $boxes = @($items | Where-Object { $_.Tag.Container })
    $lines = @(('Move ' + (Format-VsCount $items.Count 'file') + ' to ' + (Get-IqRoot $script:VsTarget.Root) + '?'),
               'They cannot run there. Undo (put back) restores them with their permissions.')
    if ($boxes.Count) {
        $lines += ('Note: ' + (Format-VsCount $boxes.Count 'of them is an archive or mailbox' 'of them are archives or mailboxes') +
                   ' (.zip, .pst, ...). The hit is one file inside, but the WHOLE file holding it is moved, with everything else in it.')
    }
    if ($risky.Count) {
        $lines += ('Careful: ' + $risky.Count + ' of them ' + $(if ($risky.Count -eq 1) { 'is a Windows system file or a Microsoft-signed file' } else { 'are Windows system files or Microsoft-signed files' }) +
                   '. It is possible that Windows does not start without ' + $(if ($risky.Count -eq 1) { 'it' } else { 'them' }) + '. For system files, Repair with Windows repair is the safer way.')
    }
    if (-not (Show-VsConfirm 'Quarantine' $lines 'Quarantine')) { Set-VsStatus 'Cancelled: nothing was moved.' ''; return }
    # 310: a Windows with a saved session (Fast startup, Hibernate) is asked about before the first write
    if (-not (Confirm-IanitorSavedSession -Root $script:VsTarget.Root -Owner $form -Quiet:$script:VsAutoYes)) { Set-VsStatus 'Cancelled. This Windows still has a saved session (Fast startup or hibernation), so nothing was moved.' ''; return }
    $batch = $null
    try { $batch = New-IqBatch $script:VsTarget.Root } catch { Set-VsStatus ('Could not create the quarantine folder: ' + $_.Exception.Message) 'bad'; return }
    $ok = 0; $bad = @(); $i = 0
    $script:VsBusy = $true; Set-VsButtons
    try {
        foreach ($it in $items) {
            $h = $it.Tag; $i++
            Set-VsStatus ('Moving ' + $i + ' of ' + $items.Count + ': ' + [IO.Path]::GetFileName($h.Path)) ''
            [System.Windows.Forms.Application]::DoEvents()   # 289: the window paints between files
            $r = Move-IqToQuarantine -Path $h.Path -Batch $batch -Threat $h.Threat -Tool 'Virus scan'
            if ($r.Ok) { $ok++; $h.Done = 'quarantined' } else { $bad += ([IO.Path]::GetFileName($h.Path) + ': ' + $r.Error) }
        }
    } finally { $script:VsBusy = $false; Set-VsButtons }
    Remove-IqEmptyBatch $batch
    Update-VsStageQ
    Add-VsReport ('Quarantined ' + (Format-VsCount $ok 'file') + ' to ' + $batch + $(if ($bad.Count) { '; failed: ' + ($bad -join '; ') } else { '' }))
    Show-VsHits; Show-VsQuarantine
    if ($bad.Count) { Set-VsStatus ('Quarantined ' + (Format-VsCount $ok 'file') + '. ' + (Format-VsCount $bad.Count 'file was' 'files were') + ' not moved: ' + (Format-VsBad $bad) + '.') 'warn' }
    else { Set-VsStatus ('Quarantined ' + (Format-VsCount $ok 'file') + '. Undo (put back) is in the Quarantine section.') 'good' }
}

function Add-VsReport([string]$Text) {
    if (-not $script:VsLog) { return }
    try { Add-Content -LiteralPath $script:VsLog -Value ('[Ianitor ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '] ' + $Text) -Encoding UTF8 } catch { }
}

function Show-VsQuarantine {
    $lv = $script:VsQ
    $lv.BeginUpdate(); $lv.Items.Clear()
    $items = @()
    if ($script:VsTarget) { $items = @(Get-IqItems $script:VsTarget.Root) }
    foreach ($q in $items) {
        $it = New-Object System.Windows.Forms.ListViewItem([string]$q.When)
        $op = [string]$q.OriginalPath
        if ($op.StartsWith($script:VsTarget.Root, [StringComparison]::OrdinalIgnoreCase)) { $op = $op.Substring($script:VsTarget.Root.Length) }
        [void]$it.SubItems.Add($op); [void]$it.SubItems.Add(([string]$q.Threat -replace '\.UNOFFICIAL$', '')); [void]$it.SubItems.Add([string]$q.Tool)
        $it.ToolTipText = [string]$q.OriginalPath
        $it.Tag = $q; if (-not $q.Present) { $it.ForeColor = $IanitorTheme.Bad }
        if ($q.Moved) { $it.ForeColor = $IanitorTheme.Warn; $it.ToolTipText = ('Quarantined when this Windows had another letter: ' + [string]$q.RecordedPath) }
        [void]$lv.Items.Add($it)
    }
    $lv.EndUpdate()
    $lv.Visible = $items.Count -gt 0; $script:VsQRow.Visible = $items.Count -gt 0
    if (-not $script:VsTarget) { $script:VsQText.Text = 'Pick a Windows installation first.' }
    elseif ($items.Count) { $script:VsQText.Text = ((Format-VsCount $items.Count 'file') + $(if ($items.Count -eq 1) { ' is' } else { ' are' }) + ' in quarantine on ' + ([string]$script:VsTarget.Short -replace '^Windows on ', '') + '. Select one, then choose Undo (put back) or Delete for good.') }
    else { $script:VsQText.Text = ('Nothing in quarantine on ' + $script:VsTarget.Short + '.') }
    Update-VsLayout
}

function Get-VsSelectedQ {
    if ($script:VsQ.SelectedItems.Count) { return @($script:VsQ.SelectedItems | ForEach-Object { $_.Tag }) }
    Set-VsStatus 'Click a row in the quarantine list first.' 'warn'
    return @()
}

function Update-VsStageQ {
    # the stage line after a quarantine or an Undo: how many of this scan's files are in quarantine now
    $n = $script:VsHits.Count
    $nq = @($script:VsHits | Where-Object { $_.Done -eq 'quarantined' }).Count
    $t = $(if ($script:VsComplete) { 'Finished: ' } else { 'Scan NOT complete: ' }) + (Format-VsCount $n 'file') + ' found'
    if ($nq) { $t += '; ' + $nq + ' quarantined so far (Undo below).' } else { $t += '. Nothing has been changed yet.' }
    $script:VsStage.Text = $t
}

function Invoke-VsUndo {
    $sel = @(Get-VsSelectedQ); if (-not $sel.Count) { return }
    # 1562A: files quarantined when this Windows had another drive letter: ask where they go (two buttons), never guess
    $mode = ''; $toFolder = ''
    $moved = @($sel | Where-Object { $_.Moved })
    if ($moved.Count) {
        $mode = Show-VsMovedChoice $moved
        if (-not $mode) { Set-VsStatus 'Cancelled: nothing was put back.' ''; return }
        if ($mode -eq 'Folder') {
            $toFolder = Get-VsMovedFolder
            if (-not $toFolder) { Set-VsStatus 'Cancelled: nothing was put back.' ''; return }
        }
    }
    # 310: Put back writes into the Windows too
    if (-not (Confirm-IanitorSavedSession -Root $script:VsTarget.Root -Owner $form)) { Set-VsStatus 'Cancelled. This Windows still has a saved session (Fast startup or hibernation), so nothing was put back.' ''; return }
    $ok = 0; $bad = @()
    $script:VsBusy = $true; Set-VsButtons
    try {
        foreach ($q in $sel) {
            [System.Windows.Forms.Application]::DoEvents()   # 289
            $r = $(if ($q.Moved) { Restore-IqItem $q $mode $toFolder } else { Restore-IqItem $q })
            if ($r.Ok) {
                $ok++; Add-VsReport ('Put back: ' + $(if ($r.Dest) { $r.Dest } else { $q.OriginalPath }))
                # the found row goes back to its signature (VM 2 Dec 07:30: it still said "quarantined" after Undo)
                foreach ($h in @($script:VsHits | Where-Object { $_.Done -eq 'quarantined' -and [string]$_.Path -ieq [string]$q.OriginalPath })) { $h.Done = '' }
            } else { $bad += ([IO.Path]::GetFileName($q.OriginalPath) + ': ' + $r.Error) }
        }
    } finally { $script:VsBusy = $false; Set-VsButtons }
    if ($script:VsHits.Count) { Update-VsStageQ; Show-VsHits }
    Show-VsQuarantine
    if ($bad.Count) { Set-VsStatus ('Put back ' + (Format-VsCount $ok 'file') + '. ' + (Format-VsCount $bad.Count 'file was' 'files were') + ' not put back: ' + (Format-VsBad $bad) + '.') 'warn' } else { Set-VsStatus ('Put back ' + (Format-VsCount $ok 'file') + '.') 'good' }
}

function Invoke-VsDelete {
    $sel = @(Get-VsSelectedQ); if (-not $sel.Count) { return }
    $lines = @(('Delete ' + (Format-VsCount $sel.Count 'file') + ' for good from the quarantine of the ' + $script:VsTarget.Short + '?'), 'This cannot be undone. If you are not sure, keep them in quarantine: they cannot run there.')
    if (-not (Show-VsConfirm 'Delete for good' $lines 'Delete for good')) { Set-VsStatus 'Cancelled: nothing was deleted.' ''; return }
    if (-not (Confirm-IanitorSavedSession -Root $script:VsTarget.Root -Owner $form)) { Set-VsStatus 'Cancelled. This Windows still has a saved session (Fast startup or hibernation), so nothing was deleted.' ''; return }
    $ok = 0; $bad = @()
    $script:VsBusy = $true; Set-VsButtons
    try {
        foreach ($q in $sel) {
            [System.Windows.Forms.Application]::DoEvents()   # 289
            $r = Remove-IqItem $q
            if ($r.Ok) { $ok++; Add-VsReport ('Deleted from quarantine: ' + $q.OriginalPath) } else { $bad += ([IO.Path]::GetFileName($q.OriginalPath) + ': ' + $r.Error) }
        }
    } finally { $script:VsBusy = $false; Set-VsButtons }
    Show-VsQuarantine
    if ($bad.Count) { Set-VsStatus ('Deleted ' + (Format-VsCount $ok 'file') + '. ' + (Format-VsCount $bad.Count 'file was' 'files were') + ' not deleted: ' + (Format-VsBad $bad) + '.') 'warn' } else { Set-VsStatus ('Deleted ' + (Format-VsCount $ok 'file') + '.') 'good' }
}

function Open-VsRepair {
    $p = Join-Path $PSScriptRoot 'ianitor-winrepair.ps1'
    if (-not (Test-Path $p)) { Set-VsStatus 'Windows repair is missing from this stick. Open it from the IanitorPE menu, or make the stick again.' 'warn'; return }
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"' + $p + '"'))
    # the main thread adds -Target <letter> to Windows repair (wiring note); pass it only when the tool knows it
    try { if ((Get-Content -LiteralPath $p -TotalCount 40 | Out-String) -match 'param\([^)]*\$Target') { $a += @('-Target', $script:VsTarget.Letter) } } catch { }
    Start-Process -FilePath (Get-IanitorPsExe) -WindowStyle Hidden -ArgumentList $a | Out-Null
    Set-VsStatus ('Windows repair opened. Run "Check and repair Windows" on ' + $script:VsTarget.Short + ', then scan again here.') ''
}

function Show-VsInFolder {
    $h = Get-VsSelectedHit; if (-not $h) { return }
    $dir = Split-Path -Parent $h.Path
    $dossier = 'X:\Program Files\Dossier\dossier.exe'
    try {
        if (Test-Path $dossier) { Start-Process -FilePath $dossier -ArgumentList ('"' + $dir + '"') | Out-Null; return }
        if (Test-Path (Join-Path $env:SystemRoot 'explorer.exe')) { Start-Process -FilePath (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList ('/select,"' + $h.Path + '"') | Out-Null; return }
    } catch { }
    if (Set-IanitorClipboard $dir) { Set-VsStatus ('No file manager here; the folder path is copied: ' + $dir) '' } else { Set-VsStatus ('Folder: ' + $dir) '' }
}

function Copy-VsName {
    $h = Get-VsSelectedHit; if (-not $h) { return }
    if (Set-IanitorClipboard $h.Threat) { Set-VsStatus ('Copied "' + $h.Threat + '" - search for it on another device to read what it is.') 'good' }
}

function Open-VsLog {
    if (-not $script:VsLog -or -not (Test-Path $script:VsLog)) { Set-VsStatus 'No log yet.' 'warn'; return }
    $viewer = Join-Path $PSScriptRoot 'ianitor-logs.ps1'
    try {
        if (Test-Path $viewer) {
            Start-Process -FilePath (Get-IanitorPsExe) -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"' + $viewer + '"'), '-Open', ('"' + $script:VsLog + '"')) | Out-Null
        # Dossier's notepad when the viewer is not beside this tool (3 Dec); Microsoft Notepad only off the PE
        } elseif (Test-Path 'X:\Program Files\Dossier\dossier.exe') { Start-Process -FilePath 'X:\Program Files\Dossier\dossier.exe' -ArgumentList @('edit', ('"' + $script:VsLog + '"')) | Out-Null
        } else { Start-Process -FilePath 'notepad.exe' -ArgumentList ('"' + $script:VsLog + '"') | Out-Null }
    } catch { Set-VsStatus ('Could not open the log: ' + $_.Exception.Message) 'warn' }
}

# ---------------------------------------------------------------- signatures update -----------------------------------

# Why did freshclam fail? Reads its own output (and log text) for the HTTP code. Returns 'blocked' (403), 'ratelimit' (429)
# or 'other'. The cooldown state, freshclam.dat, is written by freshclam into --datadir = the stick's db folder, so a
# cooldown survives a reboot (the PE X: drive is a RAM disk; the stick is not).
function Get-VsFreshFailure([string]$Text) {
    if ($Text -match '(?i)\b429\b|too many requests|retry-after|cool-?down') { return 'ratelimit' }
    if ($Text -match '(?i)\b403\b|forbidden') { return 'blocked' }
    return 'other'
}

function Get-VsFreshLogSince([string]$Path, [long]$Start) {
    # 2457: only the text this run appended to the freshclam log (from byte $Start on), never an older run's lines
    try {
        if (-not (Test-Path -LiteralPath $Path)) { return '' }
        $fs = [System.IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
        try {
            if ($Start -lt 0 -or $Start -gt $fs.Length) { $Start = 0 }   # the file was replaced or shortened: all of it is new
            [void]$fs.Seek($Start, 'Begin')
            $sr = New-Object System.IO.StreamReader($fs)
            return $sr.ReadToEnd()
        } finally { $fs.Dispose() }
    } catch { return '' }
}

function Get-VsFreshFailureMessage([string]$Kind) {
    $tail = ' Pressing Update again at once makes the block longer. Try later (a day is safe) or from another network. The old signatures are kept.'
    if ($Kind -eq 'blocked') { return 'The ClamAV download service refused this address (HTTP 403). This is usually a blocked location, not a broken network.' + $tail }
    if ($Kind -eq 'ratelimit') { return 'The ClamAV download service is rate-limiting this address (HTTP 429): a cooldown is running.' + $tail }
    return 'Could not update. Check the network, then press Update signatures again. The old signatures are kept.'
}

function Start-VsUpdate {
    $p = $script:VsPaths
    if ($script:VsProc -or $script:VsFresh -or -not $p.Conf) { return }
    if (-not (Test-Path -LiteralPath $p.Db)) { try { [void](New-Item -ItemType Directory -Path $p.Db -Force) } catch { } }   # the CD has no db folder
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = Join-Path $p.Bin 'freshclam.exe'
    $psi.Arguments = ('"--config-file=' + $p.Conf + '" "--datadir=' + $p.Db + '" "--log=' + (Join-Path $p.Logs 'ianitor-freshclam.txt') + '"')
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.WorkingDirectory = $p.Bin
    # 2457: where the log ends now; only what freshclam writes after this point is read when it fails
    $script:VsFreshLogPos = 0
    try { $lf0 = Join-Path $p.Logs 'ianitor-freshclam.txt'; if (Test-Path -LiteralPath $lf0) { $script:VsFreshLogPos = (Get-Item -LiteralPath $lf0).Length } } catch { }
    try { $script:VsFresh = [System.Diagnostics.Process]::Start($psi) } catch { Set-VsStatus ('The update did not start: ' + $_.Exception.Message) 'bad'; return }
    $script:VsFreshOut = New-Object System.Text.StringBuilder
    $script:VsFreshTasks = @($script:VsFresh.StandardOutput.ReadToEndAsync(), $script:VsFresh.StandardError.ReadToEndAsync())
    $script:VsFreshStart = Get-Date
    $script:VsSigNote.Text = 'Updating... (Stop under Progress ends it)'
    $script:VsFreshStopped = $false
    Set-VsButtons; $btnUpdate.Enabled = $false
    $script:VsTimer.Start()
}

function Invoke-VsFreshTick {
    $el = [int]((Get-Date) - $script:VsFreshStart).TotalSeconds
    if (-not $script:VsFresh.HasExited) { $script:VsSigNote.Text = 'Updating... ' + $el + ' s'; return }
    $script:VsTimer.Stop()
    $code = $script:VsFresh.ExitCode
    $out = ''; try { $out = $script:VsFreshTasks[0].Result + "`n" + $script:VsFreshTasks[1].Result } catch { }
    $script:VsFresh.Dispose(); $script:VsFresh = $null
    $last = @($out -split "`r?`n|`r" | Where-Object { $_ -match 'updated|up-to-date|ERROR|Can''t|failed' } | Select-Object -Last 2) -join ' '
    $changed = @($out -split "`r?`n|`r" | Where-Object { $_ -match ' updated \(version' }).Count
    if ($script:VsFreshStopped) { $script:VsFreshStopped = $false; Set-VsStatus 'Update stopped by you. The old signatures are kept.' 'warn' }
    elseif ($code -eq 0 -and -not $changed) { Set-VsStatus 'Signatures checked: they are already up to date.' 'good' }
    elseif ($code -eq 0) { Set-VsStatus ('Signatures updated (' + $changed + ' file' + $(if ($changed -eq 1) { '' } else { 's' }) + ').') 'good' }
    else {
        $logText = ''
        try { $logText = Get-VsFreshLogSince (Join-Path $script:VsPaths.Logs 'ianitor-freshclam.txt') ([long]$script:VsFreshLogPos) } catch { }
        # live output first; this run's log lines (never an older run's) only when the output names no cause
        $kind = Get-VsFreshFailure $out
        if ($kind -eq 'other') { $kind = Get-VsFreshFailure $logText }
        Set-VsStatus (Get-VsFreshFailureMessage $kind) 'warn'
    }
    Show-VsSigs | Out-Null; Set-VsButtons
    if ($TestUpdate -and $RenderPng) { [Console]::WriteLine('update: ' + $script:VsStatus.Text); Save-VsPng }
}

# ---------------------------------------------------------------- start -----------------------------------------------

[System.Windows.Forms.Application]::add_ThreadException({
    param($s, $e)
    $msg = 'Unexpected error: ' + $e.Exception.Message
    try { [Console]::Error.WriteLine($msg + "`r`n" + $e.Exception.ToString()) } catch { }
    try { Add-VsReport $msg } catch { }
    try { Set-VsStatus ($msg + '. You can keep working. The error is in the log.') 'bad' } catch { }
    if ($RenderPng) { try { $form.Close() } catch { } }
})

$script:VsTimer = New-Object System.Windows.Forms.Timer
$script:VsTimer.Interval = 300
$script:VsTimer.Add_Tick({ Invoke-VsTick })

function Save-VsPng {
    $script:VsRendered = $true
    $form.Refresh(); [System.Windows.Forms.Application]::DoEvents()
    $root.AutoScrollPosition = New-Object System.Drawing.Point(0, 0); Update-VsLayout
    $bmp = New-Object System.Drawing.Bitmap($form.ClientSize.Width, $form.ClientSize.Height)
    $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $form.ClientSize.Width, $form.ClientSize.Height)))
    $bmp.Save($RenderPng, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
    $form.Close()
}

$form.Add_Shown({
    Show-VsTargets
    Show-VsSigs | Out-Null
    Set-VsButtons
    Update-VsLayout
    if ($AutoScan) { Start-VsKindScan $AutoScan }
    if ($TestUpdate) { Start-VsUpdate; if ($script:VsFresh) { return } }
    if ($RenderPng -and -not $script:VsProc) { [Console]::WriteLine('render: ' + $script:VsStatus.Text + ' | ' + $script:VsSigText.Text); Save-VsPng }
})
$form.Add_FormClosing({
    param($s, $e)
    if ($script:VsBusy -and -not $RenderPng) {
        # 289: never close half-way through moving files
        Set-VsStatus 'Wait: files are being moved. Close again when it has finished.' 'warn'; $e.Cancel = $true; return
    }
    if ($script:VsProc -and -not $RenderPng) {
        if (-not (Show-VsConfirm 'Stop the scan?' @('A scan is still running. Closing stops it; what was found so far is in the log.') 'Stop and close')) { $e.Cancel = $true; return }
        Stop-VsScan
    }
    if ($script:VsProc) { Stop-VsTree $script:VsProc }
    # 275: a signature update running when the window closes is ended too (it would keep writing into the stick's db)
    if ($script:VsFresh) { Stop-VsTree $script:VsFresh }
    Stop-VsCount
})
[void]$form.ShowDialog()
