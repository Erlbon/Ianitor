<#
  ianitor-minidump.ps1 - Ianitor minidump reader (replaces NirSoft BlueScreenView; decision 31A).

  Reads the dead system's crash dumps (the small kernel dumps in \Windows\Minidump) and shows
  the BUGCHECK (stop) code + name + the four parameters + when it crashed. Parses the public
  DUMP_HEADER format directly (no debugger, no symbols, self-contained). Credits the dump format.

  Scope note: v1 reports the bugcheck code/name/params/time - the first questions in a post-mortem.
  Faulting-MODULE attribution ("caused by driver") needs a stack/symbol walk and is a later pass;
  the stop code + parameters are what you search on meanwhile.

  Usage:
    ianitor-minidump.ps1                    # window; reads \Windows\Minidump on every drive except X:
    ianitor-minidump.ps1 -DumpPath <dir|f>  # a dead box's folder, e.g. D:\Windows\Minidump
    ianitor-minidump.ps1 -Probe             # no UI: print a line per dump
    ianitor-minidump.ps1 -Save <path>       # no UI: write a text summary
    ianitor-minidump.ps1 -RenderPng <f>     # draw the window to a PNG and exit

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1 + IanitorCommon.ps1.
#>
[CmdletBinding()]
param(
    [string]$DumpPath,
    [switch]$Probe,
    [string]$RenderPng,
    [string]$Save
)

$ErrorActionPreference = 'Stop'

# bugcheck knowledge base: code -> name, a plain-language explanation, and the likely cause /
# what to try. Covers the stop codes you actually see; unknown codes fall back to a lookup hint.
$Bugchecks = @{
    0x0A  = @{ Name = 'IRQL_NOT_LESS_OR_EQUAL'; Explain = 'Kernel code or a driver touched memory at an interrupt level that forbids it.'; Likely = 'Almost always a faulty or incompatible driver - a recently installed or updated driver is the first suspect.' }
    0x1E  = @{ Name = 'KMODE_EXCEPTION_NOT_HANDLED'; Explain = 'A kernel-mode program caused an error Windows could not handle.'; Likely = 'Usually a driver; sometimes faulty RAM. Check recently changed drivers, then test memory.' }
    0x24  = @{ Name = 'NTFS_FILE_SYSTEM'; Explain = 'A fault occurred inside the NTFS file-system driver.'; Likely = 'Often a failing disk or a damaged file system. Open Disks to look at the disk health, then run a disk check.' }
    0x3B  = @{ Name = 'SYSTEM_SERVICE_EXCEPTION'; Explain = 'An error happened while Windows was running a system call.'; Likely = 'Usually a driver (often graphics) or a corrupted system file. Update drivers, then run Windows repair.' }
    0x50  = @{ Name = 'PAGE_FAULT_IN_NONPAGED_AREA'; Explain = 'Something referenced memory that does not exist.'; Likely = 'Faulty RAM is the usual cause; also bad drivers or antivirus. Run a memory test.' }
    0x7A  = @{ Name = 'KERNEL_DATA_INPAGE_ERROR'; Explain = 'Windows could not read a page of data from the disk into memory.'; Likely = 'Usually a failing disk or a bad cable or connection. Open Disks to look at the disk health, and check the cable.' }
    0x7E  = @{ Name = 'SYSTEM_THREAD_EXCEPTION_NOT_HANDLED'; Explain = 'A system thread hit an error that nothing handled.'; Likely = 'Usually a driver. Update or roll back drivers that were installed or updated recently.' }
    0x7F  = @{ Name = 'UNEXPECTED_KERNEL_MODE_TRAP'; Explain = 'The CPU hit a trap the kernel did not expect (often a double fault).'; Likely = 'Often hardware: RAM, overheating or overclocking; sometimes a driver.' }
    0x9F  = @{ Name = 'DRIVER_POWER_STATE_FAILURE'; Explain = 'A driver did not handle a power change (sleep or resume) correctly.'; Likely = 'A driver mishandled sleep - often network, USB or graphics. Update those drivers.' }
    0xC2  = @{ Name = 'BAD_POOL_CALLER'; Explain = 'A driver made an illegal memory-pool request.'; Likely = 'A buggy driver. Identify recently installed or updated drivers.' }
    0xC5  = @{ Name = 'DRIVER_CORRUPTED_EXPOOL'; Explain = 'A driver corrupted kernel memory.'; Likely = 'A faulty driver, or bad RAM. Test memory and review recent drivers.' }
    0xD1  = @{ Name = 'DRIVER_IRQL_NOT_LESS_OR_EQUAL'; Explain = 'A driver accessed memory at too high an interrupt level.'; Likely = 'A specific driver is at fault - often network or graphics; the dump usually points at it.' }
    0xE2  = @{ Name = 'MANUALLY_INITIATED_CRASH'; Explain = 'Someone deliberately triggered this crash (with a key combination or a debugger).'; Likely = 'Not a fault - it was forced on purpose.' }
    0xEF  = @{ Name = 'CRITICAL_PROCESS_DIED'; Explain = 'A process Windows needs in order to run stopped unexpectedly.'; Likely = 'Corrupted system files or a bad driver. Run Windows repair. Sometimes the disk is damaged.' }
    0xF4  = @{ Name = 'CRITICAL_OBJECT_TERMINATION'; Explain = 'A critical system process or thread ended.'; Likely = 'Often a failing disk (cannot read system files) or corruption. Open Disks to look at the disk health.' }
    0xFC  = @{ Name = 'ATTEMPTED_EXECUTE_OF_NOEXECUTE_MEMORY'; Explain = 'Code tried to run from memory marked non-executable.'; Likely = 'Usually a driver bug.' }
    0x101 = @{ Name = 'CLOCK_WATCHDOG_TIMEOUT'; Explain = 'A CPU core stopped responding to interrupts.'; Likely = 'Hardware or CPU: overclocking, firmware, or a failing processor; sometimes a driver.' }
    0x109 = @{ Name = 'CRITICAL_STRUCTURE_CORRUPTION'; Explain = 'Protected kernel code or data was found corrupted.'; Likely = 'A driver corrupting memory, or bad RAM. Test memory; review drivers.' }
    0x119 = @{ Name = 'VIDEO_SCHEDULER_INTERNAL_ERROR'; Explain = 'The graphics scheduler hit a fatal error.'; Likely = 'Graphics driver or GPU. Update or roll back the display driver.' }
    0x124 = @{ Name = 'WHEA_UNCORRECTABLE_ERROR'; Explain = 'The hardware itself reported a fatal error to Windows.'; Likely = 'Hardware: CPU, RAM, overheating or overclocking. Check temperatures and test components - rarely a driver.' }
    0x133 = @{ Name = 'DPC_WATCHDOG_VIOLATION'; Explain = 'A driver or the system stayed too long at high priority, so Windows stopped itself.'; Likely = 'Often an old storage driver or SSD firmware. Update storage/chipset drivers and SSD firmware.' }
    0x139 = @{ Name = 'KERNEL_SECURITY_CHECK_FAILURE'; Explain = 'Windows detected memory corruption and stopped to protect itself.'; Likely = 'A driver corrupted a structure, or bad RAM. Update drivers; test memory.' }
    0x1A  = @{ Name = 'MEMORY_MANAGEMENT'; Explain = 'The memory manager found an illegal state.'; Likely = 'Frequently faulty RAM; also drivers. Run a memory test.' }
}

# documented parameter meanings per code (shown beside each P value). Omitted codes show raw params.
$ParamHints = @{
    0x0A  = @('Memory address referenced', 'IRQL at the time', 'Access (0 = read, 1 = write)', 'Instruction / driver address')
    0xD1  = @('Memory address referenced', 'IRQL at the time', 'Access (0 = read, 1 = write)', 'Instruction / driver address')
    0x50  = @('Memory address referenced', 'Access (0 = read, 1 = write)', 'Instruction address', 'Reserved')
    0x1E  = @('Exception code', 'Address where it occurred', 'Parameter 0', 'Parameter 1')
    0x3B  = @('Exception code', 'Address where it occurred', 'Context record address', 'Reserved')
    0x7E  = @('Exception code', 'Address where it occurred', 'Exception record', 'Context record')
    0x7A  = @('Lock type / status', 'I/O status code', 'Page file offset', 'Faulting address')
    0x133 = @('0 = overall timeout, 1 = single DPC', 'Watchdog time / DPC count', 'Reserved', 'Reserved')
    0x124 = @('Error source (0 = machine check)', 'WHEA error-record address', 'MCi_STATUS high bits', 'MCi_STATUS low bits')
    0x139 = @('Corruption type (list)', 'Trap frame address', 'Exception record', 'Reserved')
    0x9F  = @('Power-transition subcode', 'Device/driver object', 'Varies by subcode', 'Varies by subcode')
    0xEF  = @('The dying process object', 'Reserved', 'Reserved', 'Reserved')
    0xF4  = @('Terminated object type', 'Object address', 'Process/thread', 'Status / reason')
}

# 262: every key as [uint32], so a stop code above 0x7FFFFFFF (0xC000021A) is looked up instead of throwing
$t = @{}; foreach ($k in $Bugchecks.Keys) { $t[[uint32]$k] = $Bugchecks[$k] }; $Bugchecks = $t
$Bugchecks[[uint32]3221226010] =@{ Name = 'WINLOGON_FATAL_ERROR'; Explain = 'A core Windows sign-in process (winlogon or csrss) failed.'; Likely = 'Damaged system files, a bad update or a broken user-mode driver. Run Windows repair (DISM and SFC); undo the last update.' }   # 0xC000021A
$t = @{}; foreach ($k in $ParamHints.Keys) { $t[[uint32]$k] = $ParamHints[$k] }; $ParamHints = $t
Remove-Variable t

function Get-BugcheckInfo {
    param([uint32]$Code)
    if ($Bugchecks.ContainsKey([uint32]$Code)) { return $Bugchecks[[uint32]$Code] }
    return @{ Name = 'Unrecognised stop code'; Explain = 'This stop code is not in the built-in list.'; Likely = ('Look it up: search the web for "' + ('0x{0:X8}' -f $Code) + ' bugcheck".') }
}

function Get-ParamLines {
    param([uint32]$Code, [string[]]$Hex)
    $labels = $null
    if ($ParamHints.ContainsKey([uint32]$Code)) { $labels = $ParamHints[[uint32]$Code] }
    $lines = @()
    for ($i = 0; $i -lt 4; $i++) {
        $lab = ''
        if ($labels -and $i -lt $labels.Count) { $lab = '   ' + $labels[$i] }
        $lines += ('P{0} = {1}{2}' -f ($i + 1), $Hex[$i], $lab)
    }
    return $lines
}

# decode the very common ACCESS_VIOLATION exception code where it appears as P1
$NtStatusHints = @{
    '0xC0000005' = 'ACCESS_VIOLATION (bad memory access)'
    '0xC0000006' = 'IN_PAGE_ERROR (could not read from disk)'
    '0x80000003' = 'BREAKPOINT'
    '0xC000001D' = 'ILLEGAL_INSTRUCTION'
}

function Read-Minidump {
    param([string]$Path)
    # 262: only the header (0x60 bytes) is read; a MEMORY.DMP of many GB is never loaded into RAM
    $b = New-Object byte[] 0x60
    $n = 0
    try {
        $fs = New-Object System.IO.FileStream($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try { while ($n -lt 0x60) { $r = $fs.Read($b, $n, 0x60 - $n); if ($r -le 0) { break }; $n += $r } } finally { $fs.Close() }
    } catch { return $null }
    if ($n -lt 0x60) { return $null }
    if ([System.Text.Encoding]::ASCII.GetString($b, 0, 4) -ne 'PAGE') { return $null }
    $kind = [System.Text.Encoding]::ASCII.GetString($b, 4, 4)
    if ($kind -eq 'DU64') {
        $bc = [System.BitConverter]::ToUInt32($b, 0x38)
        $p1 = [System.BitConverter]::ToUInt64($b, 0x40)
        $p2 = [System.BitConverter]::ToUInt64($b, 0x48)
        $p3 = [System.BitConverter]::ToUInt64($b, 0x50)
        $p4 = [System.BitConverter]::ToUInt64($b, 0x58)
        $arch = 'x64'
    } elseif ($kind -eq 'DUMP') {
        $bc = [System.BitConverter]::ToUInt32($b, 0x38)
        $p1 = [System.BitConverter]::ToUInt32($b, 0x3C)
        $p2 = [System.BitConverter]::ToUInt32($b, 0x40)
        $p3 = [System.BitConverter]::ToUInt32($b, 0x44)
        $p4 = [System.BitConverter]::ToUInt32($b, 0x48)
        $arch = 'x86'
    } else { return $null }
    $when = $null
    try { $when = (Get-Item -LiteralPath $Path).LastWriteTime } catch {}
    $info = Get-BugcheckInfo $bc
    $hex = @(('0x{0:X}' -f $p1), ('0x{0:X}' -f $p2), ('0x{0:X}' -f $p3), ('0x{0:X}' -f $p4))
    return [pscustomobject]@{
        File = Split-Path -Leaf $Path
        When = $when
        Arch = $arch
        Code = $bc
        CodeHex = ('0x{0:X8}' -f $bc)
        Name = $info.Name
        Explain = $info.Explain
        Likely = $info.Likely
        ParamLines = (Get-ParamLines $bc $hex)
        Params = ($hex -join '  ')
    }
}

function Get-DumpSearchUrl {
    param($Dump)
    $q = $Dump.CodeHex + ' ' + $Dump.Name + ' bugcheck'
    return 'https://www.bing.com/search?q=' + [uri]::EscapeDataString($q)
}

function Get-DumpFolders {
    # -DumpPath wins. Otherwise EVERY drive's \Windows\Minidump, except the PE's own X: - in the PE there are never dumps
    # under X: (Erlend, 30 Nov: "There will never be dumps under X. That is a bad default value"). On a normal PC (tests)
    # this includes the running Windows' C:.
    if ($DumpPath) { return @($DumpPath) }
    # 298: the drives Windows knows (DriveInfo), local and ready ones only; never a network drive, never X:
    $list = @()
    $drives = @()
    try { $drives = @([System.IO.DriveInfo]::GetDrives()) } catch { }
    foreach ($d in $drives) {
        try {
            $l = $d.Name.Substring(0, 1).ToUpperInvariant()
            if ($l -eq 'X' -or $l -eq 'A' -or $l -eq 'B') { continue }
            if ($d.DriveType -eq [System.IO.DriveType]::Network -or $d.DriveType -eq [System.IO.DriveType]::NoRootDirectory -or -not $d.IsReady) { continue }
            $p = "$($l):\Windows\Minidump"
            if (Test-Path -LiteralPath $p -PathType Container) { $list += $p }
        } catch { }
    }
    return $list
}

$script:DumpErrors = @()

function Get-Dumps {
    $files = @()
    foreach ($src in (Get-DumpFolders)) {
        if (Test-Path -LiteralPath $src -PathType Leaf) { $files += $src }
        elseif (Test-Path -LiteralPath $src -PathType Container) {
            $files += @(Get-ChildItem -LiteralPath $src -Filter *.dmp -File -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
        }
    }
    $out = @()
    $script:DumpErrors = @()
    foreach ($f in $files) {
        # 262: one dump that cannot be read never hides the others
        try {
            $d = Read-Minidump -Path $f
            # with several disks, say which one: "D:  Minidump\113024-1234-01.dmp"
            if ($d) { $d.File = ((Split-Path -Qualifier $f) + '  ' + $d.File); $out += $d }
        } catch { $script:DumpErrors += ($f + ': ' + $_.Exception.Message) }
    }
    return @($out | Sort-Object { if ($_.When) { $_.When } else { [datetime]::MinValue } } -Descending)
}

function Format-DumpReport {
    param($Dumps, [string]$Source)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('Ianitor - Minidump reader')
    [void]$sb.AppendLine('Saved:  ' + (Get-Date -Format 'yyyy-MM-dd HH:mm'))
    [void]$sb.AppendLine('Source: ' + $Source)
    [void]$sb.AppendLine('Dumps:  ' + (@($Dumps).Count))
    foreach ($e in $script:DumpErrors) { [void]$sb.AppendLine('Not readable: ' + $e) }
    [void]$sb.AppendLine('')
    foreach ($d in $Dumps) {
        $w = ''
        if ($d.When) { $w = $d.When.ToString('yyyy-MM-dd HH:mm') }
        [void]$sb.AppendLine($d.File + '  ' + $w + '  ' + $d.Arch)
        [void]$sb.AppendLine('   Bugcheck ' + $d.CodeHex + '  ' + $d.Name)
        [void]$sb.AppendLine('   ' + $d.Explain)
        [void]$sb.AppendLine('   Most likely cause: ' + $d.Likely)
        foreach ($pl in $d.ParamLines) { [void]$sb.AppendLine('   ' + $pl) }
        [void]$sb.AppendLine('   More: ' + (Get-DumpSearchUrl $d))
        [void]$sb.AppendLine('')
    }
    [void]$sb.AppendLine('Read by the Ianitor Minidump reader. It reads the crash file directly, with no debugger. It shows the stop code and what it usually means. It does not name the driver that caused the crash.')
    return $sb.ToString()
}

function Resolve-DumpSource {
    $f = @(Get-DumpFolders)
    if ($f.Count) { return ($f -join ', ') }
    return 'no \Windows\Minidump on any drive'
}

# --- Save mode ---
if ($Save) {
    $src = Resolve-DumpSource
    $ok = $false
    try {
        (Format-DumpReport -Dumps (Get-Dumps) -Source $src) | Out-File -FilePath $Save -Encoding UTF8
        $ok = $true
    } catch {}
    if ($ok) { "wrote $Save" } else { "FAILED to write $Save" }
    return
}

# --- Probe mode ---
if ($Probe) {
    $d = Get-Dumps
    'Source: {0}' -f (Resolve-DumpSource)
    'Dumps: {0}' -f (@($d).Count)
    foreach ($e in $script:DumpErrors) { 'Not readable: ' + $e }
    $d | ForEach-Object {
        $w = ''
        if ($_.When) { $w = $_.When.ToString('yyyy-MM-dd HH:mm') }
        ''
        '{0}  {1}  {2} {3}' -f $_.File, $w, $_.CodeHex, $_.Name
        '   ' + $_.Explain
        '   Most likely cause: ' + $_.Likely
    }
    return
}

# --- UI ---
. "$PSScriptRoot\IanitorTheme.ps1"
. "$PSScriptRoot\IanitorCommon.ps1"

$source = Resolve-DumpSource
$dumps = Get-Dumps
$count = @($dumps).Count

$panelH = 430
# 318: the window title is the tile's name
$form = New-IanitorForm -Title 'Ianitor - Minidump reader' -Width 700 -Height (76 + $panelH + 152)

$header = New-IanitorHeader -Text 'Minidump reader'
$header.Location = New-Object System.Drawing.Point(20, 16)
$form.Controls.Add($header)

$subText = 'What stopped the machine. Source: ' + $source
if ($script:DumpErrors.Count) { $subText += '   (' + $script:DumpErrors.Count + ' dump file' + $(if ($script:DumpErrors.Count -eq 1) { '' } else { 's' }) + ' could not be read; Save summary lists them)' }
$sub = New-IanitorLabel -Text $subText -Dim
$sub.MaximumSize = New-Object System.Drawing.Size(660, 0)
$sub.Location = New-Object System.Drawing.Point(22, 48)
$form.Controls.Add($sub)

$panel = New-Object System.Windows.Forms.FlowLayoutPanel
$panel.Location = New-Object System.Drawing.Point(18, 76)
$panel.Size = New-Object System.Drawing.Size(664, $panelH)
$panel.FlowDirection = 'TopDown'
$panel.WrapContents = $false
$panel.AutoScroll = $true
$panel.BackColor = $IanitorTheme.Slate
$form.Controls.Add($panel)

if ($count -eq 0) {
    $empty = New-IanitorLabel -Text 'No crash dumps found. Ianitor looked in \Windows\Minidump on every drive. If a drive is locked with BitLocker, use the Unlock BitLocker tile first. Windows saves these small dumps only if small memory dumps are switched on in its settings.' -Dim
    $empty.MaximumSize = New-Object System.Drawing.Size(640, 0)
    $panel.Controls.Add($empty)
} else {
    foreach ($d in $dumps) {
        $card = New-IanitorCard -Width 636 -Height 200
        $cy = 8

        $title = New-IanitorLabel -Text ($d.CodeHex + '   ' + $d.Name) -Heading
        $title.ForeColor = $IanitorTheme.Amber
        $title.Location = New-Object System.Drawing.Point(14, $cy)
        $card.Controls.Add($title)

        # Search-web button (top-right); falls back to clipboard if no browser in the PE
        $srch = New-IanitorButton -Text 'Search web' -Width 108 -Height 26
        $srch.Location = New-Object System.Drawing.Point(508, 8)
        $thisUrl = Get-DumpSearchUrl $d
        $srch.Add_Click({
            try { Start-Process $thisUrl; $this.Text = 'Opened' }
            catch {
                if (Set-IanitorClipboard $thisUrl) { $this.Text = 'Address copied: paste it in a browser' } else { $this.Text = 'No browser, could not copy' }
            }
            # the longer states need room: the button grows to the left and keeps its right edge
            $nw = [Math]::Max(108, [System.Windows.Forms.TextRenderer]::MeasureText($this.Text, $this.Font).Width + 24)
            $this.Left = $this.Right - $nw; $this.Width = $nw
        }.GetNewClosure())
        $card.Controls.Add($srch)
        $cy += 30

        $exp = New-IanitorLabel -Text $d.Explain
        $exp.MaximumSize = New-Object System.Drawing.Size(600, 0)
        $exp.Location = New-Object System.Drawing.Point(14, $cy)
        $card.Controls.Add($exp)
        $cy += $exp.PreferredSize.Height + 4

        $lik = New-IanitorLabel -Text ('Most likely cause: ' + $d.Likely)
        $lik.ForeColor = $IanitorTheme.Gold
        $lik.MaximumSize = New-Object System.Drawing.Size(600, 0)
        $lik.Location = New-Object System.Drawing.Point(14, $cy)
        $card.Controls.Add($lik)
        $cy += $lik.PreferredSize.Height + 6

        $w = ''
        if ($d.When) { $w = $d.When.ToString('yyyy-MM-dd HH:mm') }
        $meta = New-IanitorLabel -Text ($d.File + '   ' + $w + '   ' + $d.Arch) -Dim
        $meta.Font = (New-Object System.Drawing.Font('Calibri', 9))
        $meta.Location = New-Object System.Drawing.Point(14, $cy)
        $card.Controls.Add($meta)
        $cy += 20

        foreach ($pl in $d.ParamLines) {
            $pll = New-IanitorLabel -Text $pl -Mono
            $pll.Font = (New-Object System.Drawing.Font('Consolas', 9))
            $pll.ForeColor = $IanitorTheme.TextDim
            $pll.Location = New-Object System.Drawing.Point(14, $cy)
            $card.Controls.Add($pll)
            $cy += 17
        }

        $card.Height = $cy + 10
        $card.Width = 636
        $panel.Controls.Add($card)
    }
}

# 300: the shared stick rule (\ianitorpe\stick.id or \w11ppi\stick.id)
$stick = $null
$sl = Find-IanitorStick
if ($sl) { $stick = $sl + '\' }

$by = 76 + $panelH + 10
$status = New-IanitorLabel -Text '' -Dim
$status.MaximumSize = New-Object System.Drawing.Size(640, 0)
$status.Location = New-Object System.Drawing.Point(22, ($by + 38))

$saveBtn = New-IanitorButton -Text 'Save summary...' -Width 140 -Height 28
$saveBtn.Location = New-Object System.Drawing.Point(20, $by)
$saveBtn.Add_Click({
    try {
        $dlg = New-Object System.Windows.Forms.SaveFileDialog
        $dlg.Title = 'Save crash-dump summary'
        $dlg.Filter = 'Text file (*.txt)|*.txt'
        $dlg.FileName = 'crash-dumps.txt'
        if ($stick) { $dlg.InitialDirectory = $stick }
        if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            (Format-DumpReport -Dumps $dumps -Source $source) | Out-File -FilePath $dlg.FileName -Encoding UTF8
            $status.Text = 'Saved to ' + $dlg.FileName
        }
    } catch { $status.ForeColor = $IanitorTheme.Bad; $status.Text = 'Could not save the report. Pick another folder, or another drive.' }
}.GetNewClosure())
$form.Controls.Add($saveBtn)
$form.Controls.Add($status)

$credit = New-IanitorCredit -Text 'Reads the crash file directly, with no debugger. It shows the stop code and what it usually means. It does not name the driver that caused the crash.'
$credit.MaximumSize = New-Object System.Drawing.Size(650, 0)
$credit.Location = New-Object System.Drawing.Point(22, ($by + 70))
$form.Controls.Add($credit)

# an error in the window is logged and shown in a bar at its foot, never in .NET's own box (IanitorCommon.ps1)
Register-IanitorErrorCatch -Tool 'minidump' -Form $form -RenderPng $RenderPng

if ($RenderPng) {
    $form.ShowInTaskbar = $false
    $form.Opacity = 0
    $form.Add_Shown({
        $wd = $form.ClientSize.Width
        $ht = $by + 134
        $bmp = New-Object System.Drawing.Bitmap($wd, $ht)
        $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $wd, $ht)))
        $bmp.Save($RenderPng, [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
        $form.Close()
    }.GetNewClosure())
    [void]$form.ShowDialog()
    "wrote $RenderPng"
    return
}

[void]$form.ShowDialog()
