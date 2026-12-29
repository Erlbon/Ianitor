<#
  ianitor-logs.ps1 - "Logs": every log from Ianitor and this PC's Windows, in one place (Erlend, 30 Nov 2026: "We need
  to display all the logs the tools produce in a cohesive manner. That is one of the worst part of Windows. finding,
  browsing and understanding the logs"; decision page questions 62-69, answers 62C 63A 64C 65C 66A 67A 68A 69A).

  - 62C: Ianitor's own logs (the stick's ianitor\logs, and X: for this session), this PE's own system logs, and the
    installed Windows' logs (event logs, CBS, DISM, Setup/Panther, Startup Repair, driver installs, crash reports).
  - 63A: the installed Windows' event logs (.evtx) are read with Get-WinEvent -Path: System and Application, errors and
    critical events of the last 7 days first, any log and any level on request. Where the PE cannot read them through
    Get-WinEvent (LiberNT, whose event log API is incomplete), it reads the .evtx binary itself (evtx\ianitor_evtx_dump.py).
  - 64C: a card on top of each log (what it is, who writes it, when, the verdict pulled out, Next error) and a table of
    common error codes and event IDs in plain words (in the card, and as a tooltip over a code in the text).
  - 65C: the list on the left, grouped by where the logs come from, newest first, with an error count; the log on the
    right. (A Timeline tab comes later.)
  - 66A: the last 2 MB of a big log at once, with "Load the whole file".
  - 68A: "Save a bundle": the chosen logs copied to one dated folder on the stick, with a summary file on top.
  - Read-only: it never changes a log. The one exception (313): "Clear customer files from this stick" lists and
    deletes what is in <stick>\ianitorpe\logs, \reports, \bundles and \copies, after DELETE is typed. Local drives only: never a network drive.

  Usage:
    ianitor-logs.ps1                      # the window
    ianitor-logs.ps1 -Open <path>         # the window, at that log (the tools' "Open the log" buttons use this)
    ianitor-logs.ps1 -Probe               # list every log found, with its verdict, to the console (the Checks tile)
    ianitor-logs.ps1 -RenderPng <f>       # draw the window to a PNG and exit (test)
    Test only: -TestStick <dir> / -TestPe <dir> / -TestWindows <dir> stand in for the stick, X: and an installed Windows
    (no real drive is looked at when any is given); -TestBundle <dir> saves the default bundle there; -TestMode <mode>
    and -TestNext pick the event-log mode and press Next error before rendering; -TestClear (with -TestStick only)
    clears the fake stick's customer files without asking.

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1 + IanitorCommon.ps1. ASCII only.
#>
[CmdletBinding()]
param([string]$Open, [switch]$Probe, [string]$RenderPng, [string]$TestStick, [string]$TestPe, [string]$TestWindows,
      [string]$TestBundle, [string]$TestMode, [switch]$TestNext, [int]$TestWidth, [switch]$TestClear)

$ErrorActionPreference = 'Stop'
if (-not $Probe) {
    . "$PSScriptRoot\IanitorTheme.ps1"
    . "$PSScriptRoot\IanitorCommon.ps1"
}

# 2607A2: THE live-system test (WinPE or a LiberNT live CD); -Probe loads no IanitorCommon, so the small file directly.
# Fails closed: without it, not live.
if (-not (Get-Command Test-IanitorWinLiveSystem -ErrorAction SilentlyContinue) -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'IanitorLive.ps1'))) { . "$PSScriptRoot\IanitorLive.ps1" }
$InPE = $(try { [bool](Test-IanitorWinLiveSystem) } catch { $false })
$LgTest = [bool]($TestStick -or $TestPe -or $TestWindows)
$LgTail = 2MB             # 66A: the newest 2 MB first
$LgWholeCap = 64MB        # "Load the whole file" stops here: the PE has no page file
$LgBundleTail = 20MB      # a bundle copies the last 20 MB of a log bigger than 50 MB
$LgBundleWhole = 50MB
$LgCountMax = 512KB       # error counts in the list for logs up to this size; bigger ones are counted when opened
$LgColourCap = 1500       # coloured lines per log (colouring is slow in a RichTextBox); Next error still sees them all
$Dot = ' ' + [string][char]0x00B7 + ' '
$Inv = [System.Globalization.CultureInfo]::InvariantCulture

# ---------------------------------------------------------------- plain words: codes and events (64C) ------------------

# @(code, stop-code name or '', plain words). Grows over time; keep each to one sentence.
$LgCodeDefs = @(
    @('0x800F081F', '', 'the repair source does not have the files needed: use a source of the same Windows build and edition'),
    @('0x800F0906', '', 'Windows could not download the repair files (no internet, or a WSUS server in the way)'),
    @('0x800F0907', '', 'a policy forbids downloading repair files from Windows Update'),
    @('0x800F0922', '', "an update's installer failed: often too little space on the system or EFI partition, or a VPN or .NET problem"),
    @('0x800F0831', '', 'a package the update needs is missing from the component store (often from an earlier update)'),
    @('0x800F0950', '', '.NET Framework 3.5 could not be installed: its source files are missing'),
    @('0x800F0954', '', 'a feature could not be added: the PC asks a WSUS server that does not have it'),
    @('0x800F0203', '', 'no driver was found that fits this device'),
    @('0xE0000203', '', 'no driver was found that fits this device'),
    @('0x80073712', '', "Windows' component store is damaged: run Windows repair (DISM)"),
    @('0x80073701', '', 'a component the update needs is missing from the store: repair with DISM, then try the update again'),
    @('0x80070002', '', 'a file was not found'),
    @('0x80070003', '', 'a folder was not found'),
    @('0x80070005', '', 'access denied: no permission, or the file is protected or in use'),
    @('0x8007000D', '', 'the data is invalid: often a damaged file or download'),
    @('0x80070017', '', 'the disk returned unreadable data: a bad sector, or a failing disk or cable'),
    @('0x8007001F', '', 'a device stopped working during the operation'),
    @('0x80070020', '', 'the file is in use by another program'),
    @('0x80070057', '', 'a wrong parameter was passed (often an outdated tool or a typing error)'),
    @('0x80070070', '', 'the disk is full'),
    @('0x800700C1', '', 'not a valid program for this Windows (32/64-bit mix-up, or a damaged file)'),
    @('0x80070422', '', 'a needed service is disabled (often Windows Update or BITS)'),
    @('0x80070490', '', 'an expected item was not found; with updates it usually means a damaged component store'),
    @('0x800704C7', '', 'the operation was cancelled'),
    @('0x800705B4', '', 'the operation timed out'),
    @('0x8007045D', '', 'a read or write failed on the device: suspect the disk, its cable or the USB stick'),
    @('0x80070643', '', 'an installer failed (MSI error 1603)'),
    @('0x8007025D', '', 'data could not be unpacked: often a damaged installer or USB stick, or faulty RAM'),
    @('0x80240017', '', 'the update does not apply to this Windows'),
    @('0x8024402C', '', 'Windows Update could not reach its server (proxy or DNS)'),
    @('0x80244022', '', 'the update server was busy (HTTP 503): try later'),
    @('0x80240034', '', 'an update download failed'),
    @('0x80300024', '', 'Setup cannot install to the chosen partition (the disk layout or the BIOS/UEFI mode does not fit)'),
    @('0xC1900101', '', 'the upgrade rolled back because of a driver: update or remove drivers (often storage, graphics or antivirus)'),
    @('0xC1900107', '', "an earlier upgrade's clean-up is pending: restart Windows and try again"),
    @('0xC1900200', '', 'the PC does not meet the minimum requirements for this Windows'),
    @('0xC1900204', '', 'this upgrade path is not supported (the edition, language or 32/64-bit differ)'),
    @('0xC1900208', '', 'an incompatible program blocks the upgrade (often antivirus)'),
    @('0xC190020E', '', 'not enough free disk space for the upgrade'),
    @('0xC000021A', '', 'a core Windows process (Winlogon or CSRSS) failed: often damaged system files or a bad update'),
    @('0xC0000034', '', 'a file Windows needs to start was not found (often the boot configuration)'),
    @('0xC000000F', '', 'the boot configuration (BCD) is missing or damaged: Boot repair rebuilds it'),
    @('0xC0000225', '', 'the boot configuration or the boot disk could not be reached: try Boot repair'),
    @('0xC000000E', '', 'the boot device was not found'),
    @('0xC0000098', '', 'a file needed to start Windows is missing or damaged'),
    @('0xC0000005', '', 'a program crashed because it read memory that is not its own (access violation)'),
    @('0xC0000142', '', 'a program could not start (a DLL failed to initialise)'),
    @('0xC0000185', '', 'the disk did not answer: the disk, its cable or the controller'),
    @('0x0000000A', 'IRQL_NOT_LESS_OR_EQUAL', 'blue screen: a driver used memory that is not its own; the usual cause is a new driver or faulty RAM'),
    @('0x00000019', 'BAD_POOL_HEADER', 'blue screen: damaged kernel memory, from a driver or faulty RAM'),
    @('0x0000001A', 'MEMORY_MANAGEMENT', 'blue screen: memory management failed; test the RAM (Memory test)'),
    @('0x0000001E', 'KMODE_EXCEPTION_NOT_HANDLED', 'blue screen: a driver crashed'),
    @('0x00000024', 'NTFS_FILE_SYSTEM', 'blue screen: the file system is damaged; run a disk check'),
    @('0x0000003B', 'SYSTEM_SERVICE_EXCEPTION', 'blue screen: a driver or system part crashed (often graphics or antivirus)'),
    @('0x00000050', 'PAGE_FAULT_IN_NONPAGED_AREA', 'blue screen: invalid memory was used; faulty RAM, a bad driver or a damaged disk'),
    @('0x0000007B', 'INACCESSIBLE_BOOT_DEVICE', 'blue screen: Windows could not read its own disk while starting (storage driver, a changed SATA/RAID mode in the BIOS, or a damaged disk)'),
    @('0x0000007E', 'SYSTEM_THREAD_EXCEPTION_NOT_HANDLED', 'blue screen: a driver crashed'),
    @('0x0000009F', 'DRIVER_POWER_STATE_FAILURE', 'blue screen: a driver failed at sleep, wake or shutdown'),
    @('0x000000D1', 'DRIVER_IRQL_NOT_LESS_OR_EQUAL', 'blue screen: a driver (often network or storage) used memory that is not its own'),
    @('0x000000ED', 'UNMOUNTABLE_BOOT_VOLUME', 'blue screen: the Windows drive could not be mounted; disk check, then Boot repair'),
    @('0x000000EF', 'CRITICAL_PROCESS_DIED', 'blue screen: a process Windows cannot live without stopped (damaged system files or disk)'),
    @('0x000000F4', 'CRITICAL_OBJECT_TERMINATION', 'blue screen: a vital process ended, often because the disk stopped answering'),
    @('0x00000116', 'VIDEO_TDR_FAILURE', 'blue screen: the graphics driver stopped responding and could not be reset'),
    @('0x00000124', 'WHEA_UNCORRECTABLE_ERROR', 'blue screen: the hardware reported a fatal error (CPU, RAM, overheating or overclocking)'),
    @('0x00000133', 'DPC_WATCHDOG_VIOLATION', 'blue screen: a driver or disk firmware hung too long (often an SSD or its driver)'),
    @('0x00000139', 'KERNEL_SECURITY_CHECK_FAILURE', 'blue screen: Windows found damaged data in memory (a driver, or faulty RAM)')
)
$LgCodes = @{}
$LgCodeNames = New-Object System.Collections.Generic.List[string]
foreach ($d in $LgCodeDefs) {
    $txt = $d[2]
    if ($d[1]) { $txt = $d[1] + ': ' + $txt; $LgCodes[$d[1]] = $d[0] + ' ' + $txt; $LgCodeNames.Add($d[1]) }
    $LgCodes[$d[0]] = $txt
}
$RxCode = New-Object System.Text.RegularExpressions.Regex(('\b(?:0x[0-9A-Fa-f]{8}|[8Cc][0-9A-Fa-f]{7}|' + ($LgCodeNames -join '|') + ')\b'))

# event IDs: "provider without Microsoft-Windows-|id" -> plain words
$LgEvents = @{
    'Kernel-Power|41' = 'Windows restarted without shutting down cleanly: power loss, a crash, a hang or the power button held in'
    'EventLog|6008' = 'the previous shutdown was unexpected (look at the events just before it)'
    'WER-SystemErrorReporting|1001' = 'Windows crashed with a blue screen; the bugcheck code says why (the Minidump reader reads the crash report)'
    'BugCheck|1001' = 'Windows crashed with a blue screen; the bugcheck code says why (the Minidump reader reads the crash report)'
    'disk|7' = 'the disk has a bad block: back up the data and check the disk health'
    'disk|11' = 'the disk controller reported an error: the cable, the port or the disk itself'
    'disk|51' = 'an error while paging to the disk: suspect the disk or its cable'
    'disk|153' = 'a read or write had to be retried: the disk or its cable can be failing'
    'Ntfs|55' = 'the file system is damaged: run a disk check'
    'Ntfs|98' = 'the volume was marked as needing a disk check'
    'storahci|129' = 'the disk stopped answering and was reset: the cable, the port, the disk or its driver'
    'stornvme|129' = 'the NVMe drive stopped answering and was reset'
    'stornvme|11' = 'the NVMe drive reported a controller error'
    'volmgr|161' = 'the crash report could not be written (page file too small or missing)'
    'WHEA-Logger|17' = 'a corrected hardware error (often PCI Express): harmless once, a pattern points at a device or slot'
    'WHEA-Logger|18' = 'a fatal hardware error: CPU, RAM, overheating or overclocking'
    'WHEA-Logger|19' = 'a corrected CPU cache or memory error: often heat or overclocking'
    'WHEA-Logger|47' = 'a corrected memory error: test the RAM'
    'Service Control Manager|7000' = 'a service failed to start'
    'Service Control Manager|7001' = 'a service did not start because another one it needs failed'
    'Service Control Manager|7009' = 'a service took too long to start'
    'Service Control Manager|7011' = 'a service took too long to answer'
    'Service Control Manager|7023' = 'a service stopped with an error'
    'Service Control Manager|7024' = 'a service stopped with a service-specific error'
    'Service Control Manager|7026' = 'a boot or system driver failed to load'
    'Service Control Manager|7031' = 'a service crashed (Windows can start it again)'
    'Service Control Manager|7034' = 'a service crashed'
    'Application Error|1000' = 'a program crashed; the message names the faulting program or DLL'
    'Application Hang|1002' = 'a program stopped responding and was closed'
    '.NET Runtime|1026' = 'a .NET program crashed with an unhandled exception'
    'WindowsUpdateClient|20' = 'a Windows update failed to install; the error code says why'
    'Kernel-PnP|219' = 'a driver for a device failed to load (often harmless at start-up)'
    'Display|4101' = 'the graphics driver stopped responding and recovered'
    'DistributedCOM|10016' = 'a permissions note Windows logs all the time: harmless'
    'DistributedCOM|10010' = 'a program did not register with DCOM in time: usually harmless'
    'Kernel-Processor-Power|37' = 'the firmware slowed the CPU down, often because of heat or power limits'
    'Resource-Exhaustion-Detector|2004' = 'Windows ran low on memory; the message names the biggest users'
    'User Profiles Service|1511' = "Windows could not load the user's profile and used a temporary one"
}
$LgSerious = @('Kernel-Power|41', 'WER-SystemErrorReporting|1001', 'BugCheck|1001', 'disk|7', 'disk|51', 'disk|153', 'Ntfs|55',
               'WHEA-Logger|18', 'storahci|129', 'stornvme|129')

function Get-LgCodeText([string]$Word) {
    # plain words for one error code or stop-code name, or ''
    if (-not $Word) { return '' }
    $k = $Word
    if ($k -match '^[8Cc][0-9A-Fa-f]{7}$') { $k = '0x' + $k }
    if ($k -match '^0x[0-9A-Fa-f]{8}$') { $k = '0x' + $k.Substring(2).ToUpperInvariant() }
    if ($LgCodes.ContainsKey($k)) {
        $t = $LgCodes[$k]
        if ($k -notmatch '^0x') { return $t }
        return ($k + ': ' + $t)
    }
    return ''
}

# ---------------------------------------------------------------- reading a log ----------------------------------------

# level column: "2026-11-30 21:40:01, Info" (CBS/DISM/Panther) or "[11/30/2026 9:40:22 PM] Info:" (Cairo, VM 1 Dec)
$RxLevel = New-Object System.Text.RegularExpressions.Regex('^(?:\d{4}-\d\d-\d\d[ T]\d\d:\d\d:\d\d(?:\.\d+)?,?|\[\d{1,2}/\d{1,2}/\d{4} \d{1,2}:\d\d:\d\d(?: [AP]M)?\])\s+(Info|Information|Warning|Warn|Error|Critical|Fatal|Debug|Verbose|Perf|Trace)\b', 'IgnoreCase')
$RxOk = New-Object System.Text.RegularExpressions.Regex('\b(?:no|0|zero|without) (?:errors?|problems|integrity violations|corrupt\w*)\b|\berrors?\s*[:=]\s*0\b|\b(?:did not find|found no)\b', 'IgnoreCase')
$RxErr = New-Object System.Text.RegularExpressions.Regex('\b(?:error|errors|failed|failure|fatal|corrupt|corrupted|corruption|cannot|could not|unable to|exception|denied)\b|^\s*!!!|\b0x[8c][0-9a-f]{7}\b', 'IgnoreCase')
$RxWarn = New-Object System.Text.RegularExpressions.Regex('\b(?:warning|warnings|warn)\b|^\s*!\s', 'IgnoreCase')
$RxCand = New-Object System.Text.RegularExpressions.Regex('^[^\n]*?(?:error|fail|fatal|corrupt|cannot|could not|unable to|exception|denied|warn|critical|^[ \t]*!|0x[8c][0-9a-f]{7})[^\n]*$', 'IgnoreCase, Multiline')

# known harmless lines that carry an error word (VM 1 Dec: chkdsk "no problems" yet 1 red line)
#  - chkdsk in WinPE: no event log service, so it cannot file its report there (status 50 = not supported)
#  - chkdsk on a volume in use: its own caution that errors may be reported without corruption
$RxHarmless = New-Object System.Text.RegularExpressions.Regex('Unable to obtain a handle to the event log|Failed to transfer logged messages to the event log|might report errors when no corruption is present', 'IgnoreCase')

function Get-LgLineClass([string]$Line) {
    if ($RxHarmless.IsMatch($Line)) { return '' }
    # 'err', 'warn' or '' for one line. Logs with a level column (CBS, DISM, Panther, the event lines here) are judged by
    # that column alone: CBS writes "Failed" in a great many harmless Info lines.
    $m = $RxLevel.Match($Line)
    if ($m.Success) {
        switch ($m.Groups[1].Value.ToLowerInvariant()) { 'error' { return 'err' } 'critical' { return 'err' } 'fatal' { return 'err' } 'warning' { return 'warn' } 'warn' { return 'warn' } default { return '' } }
    }
    if ($RxOk.IsMatch($Line)) { return '' }
    if ($RxErr.IsMatch($Line)) { return 'err' }
    if ($RxWarn.IsMatch($Line)) { return 'warn' }
    return ''
}

function Get-LgMarks([string]$Plain) {
    # where the error and warning lines are (char index + length in $Plain, which has \n line ends only)
    $m = @{ ErrIdx = New-Object System.Collections.Generic.List[int]; ErrLen = New-Object System.Collections.Generic.List[int]
            WarnIdx = New-Object System.Collections.Generic.List[int]; WarnLen = New-Object System.Collections.Generic.List[int] }
    if (-not $Plain) { return $m }
    $n = 0
    foreach ($c in $RxCand.Matches($Plain)) {
        $n++; if ($n -gt 60000) { break }
        $cls = Get-LgLineClass $c.Value
        if ($cls -eq 'err') { $m.ErrIdx.Add($c.Index); $m.ErrLen.Add($c.Length) }
        elseif ($cls -eq 'warn') { $m.WarnIdx.Add($c.Index); $m.WarnLen.Add($c.Length) }
    }
    return $m
}

function Get-LgCodesFound([string]$Plain) {
    # the known codes in a text: count per code, and their places (for colouring)
    $r = @{ Counts = @{}; Idx = New-Object System.Collections.Generic.List[int]; Len = New-Object System.Collections.Generic.List[int] }
    if (-not $Plain) { return $r }
    foreach ($c in $RxCode.Matches($Plain)) {
        $t = Get-LgCodeText $c.Value
        if (-not $t) { continue }
        $k = $c.Value; if ($k -match '^[8Cc][0-9A-Fa-f]{7}$') { $k = '0x' + $k }
        if ($k -match '^0x') { $k = '0x' + $k.Substring(2).ToUpperInvariant() }
        if ($r.Counts.ContainsKey($k)) { $r.Counts[$k]++ } else { $r.Counts[$k] = 1 }
        $r.Idx.Add($c.Index); $r.Len.Add($c.Length)
    }
    return $r
}

function Read-LgText([string]$Path, [long]$Max) {
    # the text of a log, or its last $Max bytes (0 = all). Opened shared, so a log being written can still be read.
    $fs = New-Object System.IO.FileStream($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, ([System.IO.FileShare]'ReadWrite, Delete'))
    try {
        $len = $fs.Length
        $head = New-Object byte[] 4
        $n = $fs.Read($head, 0, 4)
        $enc = [System.Text.Encoding]::UTF8; $bom = 0; $wide = $false
        if ($n -ge 2 -and $head[0] -eq 0xFF -and $head[1] -eq 0xFE) { $enc = [System.Text.Encoding]::Unicode; $bom = 2; $wide = $true }
        elseif ($n -ge 2 -and $head[0] -eq 0xFE -and $head[1] -eq 0xFF) { $enc = [System.Text.Encoding]::BigEndianUnicode; $bom = 2; $wide = $true }
        elseif ($n -ge 3 -and $head[0] -eq 0xEF -and $head[1] -eq 0xBB -and $head[2] -eq 0xBF) { $bom = 3 }
        elseif ($n -ge 4 -and $head[0] -ne 0 -and $head[1] -eq 0 -and $head[3] -eq 0) { $enc = [System.Text.Encoding]::Unicode; $wide = $true }
        $start = [long]$bom; $trunc = $false
        if ($Max -gt 0 -and ($len - $bom) -gt $Max) {
            $start = $len - $Max; $trunc = $true
            if ($wide -and (($start - $bom) % 2) -ne 0) { $start++ }
        }
        $count = [int]($len - $start)
        $buf = New-Object byte[] $count
        $fs.Position = $start
        $got = 0
        while ($got -lt $count) { $r = $fs.Read($buf, $got, $count - $got); if ($r -le 0) { break }; $got += $r }
        $text = $enc.GetString($buf, 0, $got)
        if ($trunc) { $nl = $text.IndexOf("`n"); if ($nl -ge 0 -and $nl -lt 65536) { $text = $text.Substring($nl + 1) } }
        return @{ Text = $text; Truncated = $trunc; Size = $len; Shown = [long]$got }
    } finally { $fs.Dispose() }
}

function ConvertTo-LgPlain([string]$Text) {
    # \n line ends only, so character places match the RichTextBox's
    if (-not $Text) { return '' }
    return $Text.Replace("`r`n", "`n").Replace("`r", "`n").Replace([string][char]0, '')
}

function Get-LgCount([int64]$N, [string]$Noun) {
    # "1 item" / "3 items": a real singular or plural from the count
    return ([string]$N + ' ' + $Noun + $(if ($N -eq 1) { '' } else { 's' }))
}

function Get-LgShort([string]$s, [int]$Max) {
    $s = ($s -replace '\s+', ' ').Trim()
    if ($s.Length -gt $Max) { $s = $s.Substring(0, $Max - 3) + '...' }
    return $s
}

function Get-LgLines([string]$Plain, [string]$Pattern) {
    $o = New-Object System.Collections.Generic.List[string]
    if (-not $Plain) { return , $o }
    foreach ($m in [regex]::Matches($Plain, ('(?im)^[^\n]*(?:' + $Pattern + ')[^\n]*$'))) { $o.Add($m.Value.Trim()) }
    return , $o
}

function Add-LgCodeWords($V) {
    # a verdict that quotes a known code gets its plain words
    foreach ($c in $RxCode.Matches($V.Text)) {
        $t = Get-LgCodeText $c.Value
        if ($t) { $V.Text += ' (' + $t + ')'; break }
    }
    return $V
}

function Get-LgVerdict($Item, [string]$Plain, $Marks, [bool]$Trunc) {
    # the one line that matters, pulled out of the log: @{ Text; Kind = good|warn|bad|info }
    $n = $Item.FileName.ToLowerInvariant()
    $where = ''; if ($Trunc) { $where = ' (in the newest part shown)' }
    if (-not $Plain.Trim()) { return @{ Text = 'Empty: nothing was written to this log.'; Kind = 'good' } }
    if ($n -match '^ianitor-winrepair') {
        $l = Get-LgLines $Plain '^End:'
        if ($l.Count) {
            $t = ($l[$l.Count - 1] -replace '^End:\s*', '')
            $k = 'info'; if ((Get-LgLineClass $t) -eq 'err' -or $t -match '(?i)stopped|damage') { $k = 'bad' } elseif ($t -match '(?i)^finished') { $k = 'good' }
            return (Add-LgCodeWords @{ Text = 'Windows repair: ' + $t; Kind = $k })
        }
        return @{ Text = 'This run did not reach its end (closed, stopped, or the PE stopped).'; Kind = 'warn' }
    }
    if ($n -match '^ianitor-sfc') {
        if ($Plain -match '(?i)did not find any integrity violations') { return @{ Text = 'SFC: no damaged system files.'; Kind = 'good' } }
        if ($Plain -match '(?i)found corrupt files and successfully repaired') { return @{ Text = 'SFC: it found damaged system files and repaired them.'; Kind = 'good' } }
        if ($Plain -match '(?i)found corrupt files but was unable to fix') { return @{ Text = 'SFC: it found damaged system files and could not repair some of them. Repair the component store with DISM first, then run SFC again.'; Kind = 'bad' } }
        if ($Plain -match '(?i)could not perform the requested operation') { return @{ Text = 'SFC could not run its check.'; Kind = 'bad' } }
        if ($Plain -match '(?i)repair pending') { return @{ Text = 'SFC: a repair is pending; Windows finishes it at the next start.'; Kind = 'warn' } }
    }
    if ($n -match '^ianitor-chkdsk') {
        if ($Plain -match '(?i)made corrections to the file system') { return @{ Text = 'Disk check: it found problems and fixed them.'; Kind = 'good' } }
        if ($Plain -match '(?i)found no problems') { return @{ Text = 'Disk check: no problems.'; Kind = 'good' } }
        if ($Plain -match '(?i)found problems') { return @{ Text = 'Disk check: it found problems with the file system. Run the check again with repair.'; Kind = 'bad' } }
    }
    if ($n -match '^(ianitor-)?heartbeat') {
        $ls = @($Plain.Trim() -split "`n")
        return @{ Text = 'The last time stamp: ' + $ls[$ls.Count - 1].Trim() + '. If Windows PE stopped responding, it was after this.'; Kind = 'info' }
    }
    if ($n -eq 'cbs.log') {
        $cant = Get-LgLines $Plain '\[SR\] Cannot repair member file'
        if ($cant.Count) { return @{ Text = ('SFC could not repair ' + (Get-LgCount $cant.Count 'system file') + $where + '. The last: ' + (Get-LgShort ($cant[$cant.Count - 1] -replace '^.*\[SR\]\s*', '') 140)); Kind = 'bad' } }
        $rep = Get-LgLines $Plain '\[SR\] Repair(ing|ed)'
        if ($rep.Count) { return @{ Text = ('SFC repaired ' + (Get-LgCount $rep.Count 'system file') + $where + '.'); Kind = 'good' } }
    }
    if ($n -eq 'srttrail.txt') {
        $mc = [regex]::Matches($Plain, '(?im)^Root cause found:\s*\n-*\s*\n([^\n]+)')
        $res = Get-LgLines $Plain '^Result:'
        if ($mc.Count) {
            $t = 'Startup Repair found the cause: ' + (Get-LgShort $mc[$mc.Count - 1].Groups[1].Value 160)
            if ($res.Count) { $t += ' Its repair: ' + ($res[$res.Count - 1] -replace '^Result:\s*', '') }
            $k = 'bad'; if ($res.Count -and $res[$res.Count - 1] -match '(?i)completed successfully') { $k = 'warn' }
            return @{ Text = $t; Kind = $k }
        }
        if ($Plain -match '(?i)no root cause|could not detect a problem') { return @{ Text = 'Startup Repair found no cause.'; Kind = 'warn' } }
    }
    if ($n -eq 'setuperr.log') {
        $ls = @($Plain.Trim() -split "`n" | Where-Object { $_.Trim() })
        return (Add-LgCodeWords @{ Text = ('Setup wrote ' + (Get-LgCount $ls.Count 'error line') + '. The first: ' + (Get-LgShort $ls[0] 160)); Kind = 'bad' })
    }
    if ($n -like 'setupapi*.log') {
        $bad = Get-LgLines $Plain '^\s*!!!'
        if ($bad.Count -eq 0) { return @{ Text = 'No failed driver install' + $where + '.'; Kind = 'good' } }
        return (Add-LgCodeWords @{ Text = ((Get-LgCount $bad.Count 'failed driver step') + $where + '. The last: ' + (Get-LgShort ($bad[$bad.Count - 1] -replace '^\s*!!!\s*', '') 150)); Kind = 'bad' })
    }
    # every other log: count the error lines and quote the last one
    $e = $Marks.ErrIdx.Count; $w = $Marks.WarnIdx.Count
    if ($e -eq 0 -and $w -eq 0) { return @{ Text = 'No error or warning lines' + $where + '.'; Kind = 'good' } }
    if ($e -eq 0) { return @{ Text = ('No error lines; ' + (Get-LgCount $w 'warning') + $where + '.'); Kind = 'warn' } }
    $last = $Plain.Substring($Marks.ErrIdx[$e - 1], $Marks.ErrLen[$e - 1])
    $last = $last -replace '^\d{4}-\d\d-\d\d[ T][\d:.]+,?\s+(Error|Critical)\s+', ''
    $t = (Get-LgCount $e 'error line')
    if ($w) { $t += (', ' + (Get-LgCount $w 'warning')) }
    $t += $where + '. The last: ' + (Get-LgShort $last 160)
    return (Add-LgCodeWords @{ Text = $t; Kind = 'bad' })
}

# ---------------------------------------------------------------- event logs (63A) ------------------------------------

$LgModes = @(@('errors7', 'Errors and critical, last 7 days'), @('warn30', 'Errors and warnings, last 30 days'), @('all', 'Everything, the newest 3000'))

function Get-LgPyEvents([string]$Path, [string]$Levels, [string]$Since, [int]$Max, [scriptblock]$Tick = $null) {
    # Read an .evtx WITHOUT the Windows Event Log API, for a PE that cannot (LiberNT): run ianitor_evtx_dump.py on the
    # stick's Python. Returns event-like objects NEWEST first, so Read-LgEvents' [array]::Reverse puts them oldest first
    # as Get-WinEvent does, or @() with $script:LgPyErr set. Message is left $null so Read-LgEvents builds the data line:
    # this reader cannot resolve a provider's message text (that needs the provider's DLLs on the installed Windows).
    # $script:LgPyBad = how many places in the log it could not read.
    $script:LgPyErr = $null; $script:LgPyBad = 0
    $hasFind = [bool](Get-Command Find-IanitorPart -ErrorAction SilentlyContinue)
    $py = if ($hasFind) { Find-IanitorPart 'peroxide\engine\python.exe' } else { $null }
    if (-not $py) { $c = Get-Command python.exe -ErrorAction SilentlyContinue; if ($c) { $py = $c.Source } }
    $worker = if ($hasFind) { Find-IanitorPart 'evtx\ianitor_evtx_dump.py' } else { $null }
    if (-not $worker) { $p = Join-Path (Split-Path -Parent $PSScriptRoot) 'evtx\ianitor_evtx_dump.py'; if (Test-Path -LiteralPath $p) { $worker = $p } }
    if (-not $py -or -not $worker) { $script:LgPyErr = 'this PE has no .evtx reader (the Python engine is missing from the stick).'; return @() }
    $a = '-I "' + $worker + '" "' + $Path + '" --max ' + $Max
    if ($Levels) { $a += ' --levels ' + $Levels }
    if ($Since) { $a += ' --since ' + $Since }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $py; $psi.Arguments = $a; $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $out = ''
    try {
        $proc = New-Object System.Diagnostics.Process; $proc.StartInfo = $psi; [void]$proc.Start()
        if ($Tick) {
            # keep the window alive while the pure-Python reader parses a large .evtx: ReadToEndAsync drains both pipes
            # from a thread-pool thread (so the child never stalls on a full pipe), and $Tick repaints the elapsed-time
            # line on this thread until stdout reaches end of file. Without this the UI thread blocks and looks hung.
            $outTask = $proc.StandardOutput.ReadToEndAsync(); $errTask = $proc.StandardError.ReadToEndAsync()
            while (-not $outTask.IsCompleted) { & $Tick; Start-Sleep -Milliseconds 150 }
            $proc.WaitForExit(); $out = $outTask.Result; $said = $errTask.Result
        } else {
            $errTask = $proc.StandardError.ReadToEndAsync(); $out = $proc.StandardOutput.ReadToEnd(); $proc.WaitForExit(); $said = $errTask.Result
        }
        if ($said -match '(\d+) unreadable') { $script:LgPyBad = [int]$Matches[1] }
        if ($proc.ExitCode -ne 0) { $script:LgPyErr = 'the .evtx reader failed (exit ' + $proc.ExitCode + ').'; return @() }
    } catch { $script:LgPyErr = 'the .evtx reader could not be started: ' + $_.Exception.Message; return @() }
    $recs = $null; try { $recs = $out | ConvertFrom-Json } catch { $script:LgPyErr = 'the .evtx reader returned no readable events.'; return @() }
    $recs = @($recs)
    if (-not $recs.Count) { return @() }
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $objs = New-Object System.Collections.Generic.List[object]
    foreach ($rec in $recs) {
        $when = $null
        if ($rec.t) { try { $when = [System.DateTimeOffset]::Parse([string]$rec.t, $inv).LocalDateTime } catch { } }
        $props = @(foreach ($d in @($rec.d)) { [pscustomobject]@{ Value = [string]$d } })
        $objs.Add([pscustomobject]@{
                Level = [int]$rec.l; ProviderName = [string]$rec.p; Id = [int]$rec.i
                TimeCreated = $when; Message = $null; Properties = $props })
    }
    $objs.Reverse()   # python gives oldest first; Read-LgEvents reverses again to oldest first, matching Get-WinEvent
    return $objs.ToArray()
}

function Read-LgEvents([string]$Path, [string]$Mode, [scriptblock]$Tick = $null) {
    # a binary .evtx of the installed Windows, read with Get-WinEvent -Path, as text lines (oldest first). When this PE
    # cannot read it through Get-WinEvent (LiberNT), Get-LgPyEvents reads the .evtx binary itself (no Windows API).
    $r = @{ Lines = New-Object System.Collections.Generic.List[string]; Note = ''; Error = $null; Stats = @{}; Crit = 0; Err = 0; Warn = 0
            Count = 0; First = $null; Last = $null; Bad = '' }
    $fh = @{ Path = $Path }; $max = 2000
    switch ($Mode) {
        'warn30' { $fh.Level = @(1, 2, 3); $fh.StartTime = (Get-Date).AddDays(-30); $max = 3000 }
        'all'    { $max = 3000 }
        default  { $fh.Level = @(1, 2); $fh.StartTime = (Get-Date).AddDays(-7) }
    }
    $ev = @()
    $winErr = $null
    try { $ev = @(Get-WinEvent -FilterHashtable $fh -MaxEvents $max -ErrorAction Stop) }
    catch { if ($_.FullyQualifiedErrorId -notlike 'NoMatchingEventsFound*') { $winErr = $_.Exception.Message } }
    if ($ev.Count -eq 0 -and $Mode -ne 'all' -and -not $winErr) {
        # a PC that has been dead a while: the newest errors of any age
        $fh.Remove('StartTime')
        try { $ev = @(Get-WinEvent -FilterHashtable $fh -MaxEvents 300 -ErrorAction Stop) }
        catch { if ($_.FullyQualifiedErrorId -notlike 'NoMatchingEventsFound*') { $winErr = $_.Exception.Message } }
        if ($ev.Count) { $r.Note = 'Nothing in the chosen days, so these are the newest ' + $ev.Count + ' of any age.' }
    }
    if (-not $ev.Count) {
        # Get-WinEvent read nothing. On a PE whose Windows Event Log API is incomplete (LiberNT, 26 Dec 2026) a filter
        # only reports "nothing matched", so -Path -MaxEvents 1 is the real read test; when it too reads nothing from a
        # log that holds events, read the .evtx binary ourselves (Get-LgPyEvents, no Windows API).
        $canRead = $false
        if (-not $winErr) {
            try { $null = Get-WinEvent -Path $Path -MaxEvents 1 -ErrorAction Stop; $canRead = $true }
            catch { if ($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*') { $canRead = $true } else { $winErr = $_.Exception.Message } }
        }
        if (-not $canRead) {
            $lv = switch ($Mode) { 'warn30' { '1,2,3' } 'all' { '' } default { '1,2' } }
            $days = switch ($Mode) { 'warn30' { 30 } 'all' { 0 } default { 7 } }
            $since = if ($days) { (Get-Date).ToUniversalTime().AddDays(-$days).ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture) } else { '' }
            $ev = @(Get-LgPyEvents $Path $lv $since $max $Tick)
            if (-not $ev.Count -and $Mode -ne 'all' -and -not $script:LgPyErr) {
                $ev = @(Get-LgPyEvents $Path $lv '' 300 $Tick)
                if ($ev.Count) { $r.Note = 'Nothing in the chosen days, so these are the newest ' + $ev.Count + ' of any age.' }
            }
            if ($script:LgPyBad) { $r.Bad = (Get-LgCount $script:LgPyBad 'place') + ' in this event log could not be read, so events can be missing here.' }
            if (-not $ev.Count) {
                $r.Error = if ($script:LgPyErr) { $script:LgPyErr } elseif ($winErr) { $winErr } else { 'the event log could not be read' }
                if ($r.Bad) { $r.Error = $r.Error.TrimEnd('.') + '. ' + $r.Bad }
                return $r
            }
        }
    }
    [array]::Reverse($ev)
    $noText = @{}   # providers whose message text this PE cannot build (their DLLs live on the installed Windows)
    foreach ($e in $ev) {
        $lv = switch ([int]$e.Level) { 1 { 'Critical' } 2 { 'Error' } 3 { 'Warning' } 5 { 'Verbose' } default { 'Info' } }
        switch ([int]$e.Level) { 1 { $r.Crit++ } 2 { $r.Err++ } 3 { $r.Warn++ } }
        $prov = [string]$e.ProviderName
        $short = $prov -replace '^Microsoft-Windows-', ''
        $msg = $null
        if (-not $noText.ContainsKey($prov)) { try { $msg = $e.Message } catch { } ; if (-not $msg) { $noText[$prov] = $true } }
        if (-not $msg) { try { $msg = 'Data: ' + ((@($e.Properties) | ForEach-Object { [string]$_.Value }) -join ', ') } catch { $msg = '' } }
        $msg = Get-LgShort ([string]$msg) 300
        $key = $short + '|' + $e.Id
        $words = $LgEvents[$key]
        $when = ''
        if ($e.TimeCreated) { $when = $e.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss', $Inv); if (-not $r.First) { $r.First = $e.TimeCreated }; $r.Last = $e.TimeCreated }
        $line = $when + '  ' + $lv.PadRight(8) + '  ' + $short + ' ' + $e.Id + '  ' + $msg
        if ($words) { $line += '  [Ianitor: ' + $words + ']' }
        $r.Lines.Add($line)
        if ([int]$e.Level -le 2 -and [int]$e.Level -ge 1) {
            if ($r.Stats.ContainsKey($key)) { $r.Stats[$key].Count++ } else { $r.Stats[$key] = @{ Key = $key; Count = 1; Msg = (Get-LgShort $msg 90); Words = $words } }
        }
        $r.Count++
    }
    return $r
}

function Get-LgEventVerdict($R) {
    if ($R.Error) {
        return @{ Text = ('This PE could not read this event log: ' + $R.Error + ' Save a bundle copies the .evtx file; it opens in Event Viewer on any working Windows PC.'); Kind = 'bad' }
    }
    if ($R.Count -eq 0) { return @{ Text = 'No events of the chosen kind.'; Kind = 'good' } }
    $bad = $R.Crit + $R.Err
    $gap = $(if ($R.Bad) { ' ' + $R.Bad } else { '' })
    if ($bad -eq 0) { return @{ Text = ('No errors or critical events; ' + (Get-LgCount $R.Warn 'warning') + '.' + $gap); Kind = 'warn' } }
    $span = ''
    if ($R.First -and $R.Last) { $span = ' between ' + (Format-LgWhen $R.First) + ' and ' + (Format-LgWhen $R.Last) }
    $t = (Get-LgCount $bad 'error and critical event') + $span + '.'
    if ($R.Crit) { $t = $R.Crit.ToString() + ' critical, ' + $t }
    $top = @($R.Stats.Values | Sort-Object { $_.Count } -Descending | Select-Object -First 3)
    $parts = @()
    foreach ($s in $top) {
        $p = ($s.Key -replace '\|', ' ') + ' (' + $s.Count + 'x)'
        if ($s.Words) { $p += ': ' + $s.Words } else { $p += ': ' + $s.Msg }
        $parts += $p
    }
    $t += $gap
    if ($parts.Count) { $t += ' Most frequent: ' + ($parts -join '; ') + '.' }
    $k = 'warn'
    if ($R.Crit) { $k = 'bad' }
    foreach ($s in $R.Stats.Keys) { if ($LgSerious -contains $s) { $k = 'bad' } }
    return @{ Text = $t; Kind = $k }
}

# ---------------------------------------------------------------- finding the logs (62C) ------------------------------

# file name pattern -> @(name, what it is, who writes it). {0} = the drive letter in the name.
$LgKnown = @(
    @('^ianitor-winrepair-([a-z])-', 'Windows repair {0}:', 'The Windows repair run: every step, the result of each, and how it ended.', "Ianitor's Windows repair"),
    @('^ianitor-dism-([a-z])-', 'DISM detail {0}:', "DISM's own detailed log of a Windows repair run.", 'DISM, started by Windows repair'),
    @('^ianitor-sfc-([a-z])-', 'SFC {0}:', "System File Checker's report from a Windows repair run.", 'SFC, started by Windows repair'),
    @('^ianitor-chkdsk-([a-z])-', 'Disk check {0}:', 'A disk check (chkdsk) of one drive.', 'chkdsk, started by Disks'),
    @('^ianitor-disks-', 'Disks report', 'The disks, partitions and drive health, as saved from Disks.', "Ianitor's Disks"),
    @('^ianitor-check', 'Checks', 'The Checks tile: a test of this PE and its tools.', "Ianitor's Checks"),
    @('^ianitor-menu', 'Menu', "The IanitorPE menu's own log: start-up, every click, and free memory every 30 seconds.", 'The IanitorPE menu'),
    @('^ianitor-notae-err', 'Startup errors', 'Error text from the start-up sequence (usually empty).', 'The start-up sequence'),
    @('^ianitor-notae', 'Startup', 'The start-up sequence: the splash, finding the stick, starting the desktop.', 'The start-up sequence'),
    @('^ianitor-override', 'Stick override', 'The boot step that lets the stick replace files in this PE.', 'The stick-override step at boot'),
    @('^ianitor-bootfix', 'Boot repair', "Boot repair's log: the boot files it rebuilt and the disk checks it ran.", "Ianitor's Boot repair"),
    @('^(ianitor-)?heartbeat', 'Heartbeat', 'A time stamp every 30 seconds while this PE runs: the last line says when it stopped.', 'The IanitorPE menu'),
    @('^(ianitor-)?install', 'Install Windows', 'Install Windows: which installer ran, with what answers, and how it ended.', "Ianitor's Install Windows"),
    @('^cbs\.log$', 'CBS.log', "Component-Based Servicing: every update and repair of Windows' system components, and SFC's results.", 'Windows Update, DISM and SFC'),
    @('^dism\.log$', 'DISM log', 'Every DISM run: updates, features and repairs of the component store.', 'DISM'),
    @('^setupact\.log$', 'Setup, all steps', 'Windows Setup: every step of an install or upgrade.', 'Windows Setup'),
    @('^setuperr\.log$', 'Setup errors', "Windows Setup's errors only: empty means Setup recorded no error.", 'Windows Setup'),
    @('^srttrail\.txt$', 'Startup Repair', "Startup Repair's report: what it tested, the cause it found and what it tried.", 'Startup Repair (Windows RE)'),
    @('^setupapi\.dev\.log$', 'Driver installs', 'Every driver install on this Windows; "!!!" marks a failure.', 'Windows Plug and Play'),
    @('^setupapi\.offline\.log$', 'Drivers added offline', 'Drivers added to this Windows from outside (by DISM or the installer).', 'Windows Plug and Play'),
    @('^wpeinit\.log$', 'PE start-up (wpeinit)', 'The PE starting up: drivers, network and the start script.', 'wpeinit'),
    @('roda|cairo', 'Roda desktop', "The Roda desktop's own log.", 'Roda desktop')
)

function Get-LgInfo([string]$FileName) {
    $low = $FileName.ToLowerInvariant()
    foreach ($k in $LgKnown) {
        $m = [regex]::Match($low, $k[0])
        if ($m.Success) {
            $name = $k[1]
            if ($m.Groups.Count -gt 1 -and $m.Groups[1].Success -and $name -match '\{0\}') { $name = $name.Replace('{0}', $m.Groups[1].Value.ToUpperInvariant()) }
            return @{ Name = $name; About = $k[2]; Writer = $k[3] }
        }
    }
    return @{ Name = $FileName; About = 'A log file.'; Writer = 'not known' }
}

function Format-LgWhen($T) {
    if (-not $T) { return '' }
    $d = $T.Date; $today = (Get-Date).Date
    if ($d -eq $today) { return 'today ' + $T.ToString('HH:mm', $Inv) }
    if ($d -eq $today.AddDays(-1)) { return 'yesterday ' + $T.ToString('HH:mm', $Inv) }
    return $T.ToString('d MMM yyyy HH:mm', $Inv)
}

function Format-LgSize([double]$B) {
    if ($B -ge 1GB) { return ('{0:0.0} GB' -f ($B / 1GB)) }
    if ($B -ge 1MB) { return ('{0:0.0} MB' -f ($B / 1MB)) }
    if ($B -ge 1KB) { return ('{0:0} KB' -f ($B / 1KB)) }
    return ([string][long]$B + ' bytes')
}

function Get-LgLetters {
    # local drives only: never a network drive (Erlend's rule)
    $out = @()
    foreach ($d in [System.IO.DriveInfo]::GetDrives()) {
        try { if ($d.DriveType -eq 'Network' -or -not $d.IsReady) { continue } } catch { continue }
        $l = $d.Name.Substring(0, 1).ToUpperInvariant()
        if ($l -ne 'A' -and $l -ne 'B') { $out += $l }
    }
    return $out
}

function Find-LgStick {
    if ($TestStick) { return $TestStick.TrimEnd('\') }
    if ($LgTest) { return $null }
    # 300: the shared rule (IanitorCommon, cached 15 s); -Probe does not load IanitorCommon, so it asks the same way
    if (Get-Command Find-IanitorStick -ErrorAction SilentlyContinue) { return (Find-IanitorStick) }
    foreach ($l in @(Get-LgLetters)) {
        if ($l -ne 'X' -and ((Test-Path "$($l):\ianitorpe\stick.id") -or (Test-Path "$($l):\w11ppi\stick.id"))) { return "$($l):" }
    }
    return $null
}

function Get-LgPeRoot {
    if ($TestPe) { return $TestPe.TrimEnd('\') }
    if ($LgTest -or -not $InPE) { return $null }
    return $env:SystemDrive.TrimEnd('\')
}

function Find-LgWindows {
    $list = @()
    if ($TestWindows) { return @([pscustomobject]@{ Letter = 'T'; Root = $TestWindows.TrimEnd('\'); Title = 'Windows in the test folder (T:)' }) }
    if ($LgTest) { return $list }
    $stick = Find-LgStick
    foreach ($l in @(Get-LgLetters)) {
        if ($InPE -and $l -eq 'X') { continue }
        if ($stick -and "$($l):" -eq $stick) { continue }
        $ok = $false
        try { $ok = Test-Path "$($l):\Windows\System32\config" } catch { }
        if ($ok) { $list += [pscustomobject]@{ Letter = $l; Root = "$($l):"; Title = "Windows on $($l):" } }
    }
    return $list
}

function New-LgItem([string]$Path, [string]$Kind, [string]$Name, [string]$About, [string]$Writer) {
    try { $fi = Get-Item -LiteralPath $Path -Force -ErrorAction Stop } catch { return $null }
    $info = Get-LgInfo $fi.Name
    if (-not $Name) { $Name = $info.Name }
    if (-not $About) { $About = $info.About }
    if (-not $Writer) { $Writer = $info.Writer }
    $size = 0; $time = $fi.LastWriteTime
    if ($fi.PSIsContainer) {
        $dumps = @(Get-ChildItem -LiteralPath $fi.FullName -Filter '*.dmp' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
        if ($dumps.Count -eq 0) { return $null }
        $size = $dumps.Count; $time = $dumps[0].LastWriteTime
    } else { $size = [long]$fi.Length }
    return [pscustomobject]@{ Kind = $Kind; Path = $fi.FullName; FileName = $fi.Name; Name = $Name; About = $About; Writer = $Writer
                              Time = $time; Size = $size; Errors = -1; Node = $null; Prefix = ''; Short = ''; Children = $null; Default = $false }
}

function New-LgGroup([string]$Name, [string]$About, [string]$Prefix, [string]$Short) {
    return [pscustomobject]@{ Kind = 'group'; Name = $Name; About = $About; Prefix = $Prefix; Short = $Short
                              Items = (New-Object System.Collections.ArrayList); Node = $null; Children = $null
                              Default = $false }  # VM 1 Dec 14:20: Add-LgTo sets .Default on the nested 'Other event logs' group
}

function Add-LgTo($Group, $Item, [bool]$Default) {
    if (-not $Item) { return }
    $Item.Prefix = $Group.Prefix; $Item.Short = $Group.Short; $Item.Default = $Default
    [void]$Group.Items.Add($Item)
}

function Measure-LgItem($It) {
    # error count for the list, for logs small enough to read at once
    if ($It.Kind -ne 'text' -or $It.Size -gt $LgCountMax) { return }
    try { $r = Read-LgText $It.Path 0; $It.Errors = (Get-LgMarks (ConvertTo-LgPlain $r.Text)).ErrIdx.Count } catch { }
}

function Find-LgAll {
    $groups = New-Object System.Collections.ArrayList
    # Ianitor's own logs on the stick (67A)
    $stick = Find-LgStick
    $sg = New-LgGroup 'Ianitor on the stick' '' '' 'Stick'
    if ($stick) {
        $sg.Name = "Ianitor on the stick ($stick)"
        $sg.About = "Ianitor's own logs, kept on the stick in $stick\ianitorpe\logs. They outlive a restart."
        $files = @(Get-ChildItem -LiteralPath "$stick\ianitorpe\logs" -File -Recurse -Depth 1 -ErrorAction SilentlyContinue)
        $old = Join-Path $stick 'ianitorpe\install-log.txt'
        if (Test-Path -LiteralPath $old) { $files += Get-Item -LiteralPath $old }
        foreach ($f in @($files | Sort-Object LastWriteTime -Descending)) {
            # the Roda logs are copied into logs\roda\ (logs\cairo\ on sticks from before 439A) under their own date names
            # (VM 1 Dec: showed as a bare "11-30-2026.log")
            if ($f.Directory.Name -in @('roda', 'cairo')) {
                Add-LgTo $sg (New-LgItem $f.FullName 'text' ('Roda desktop ' + $f.BaseName) "The Roda desktop's own log, copied to the stick." 'Roda desktop') $true
            } else { Add-LgTo $sg (New-LgItem $f.FullName 'text') $true }
        }
    } else {
        $sg.About = 'No IanitorPE stick was found (a drive with \ianitorpe\stick.id or \w11ppi\stick.id). Until it is plugged in, Ianitor keeps its logs on X:, which is lost at restart.'
    }
    [void]$groups.Add($sg)
    $pe = Get-LgPeRoot
    if ($pe) {
        # this session's own logs on X: (the boot logs start here; the menu copies them to the stick, 67A)
        $xg = New-LgGroup 'This Ianitor session (X:, lost at restart)' ("Ianitor's logs of this session on $pe\. They are copied to the stick while it is plugged in; anything left only here is lost at restart.") 'X-' 'X:'
        $files = @(Get-ChildItem -LiteralPath "$pe\" -File -Filter 'ianitor-*' -ErrorAction SilentlyContinue | Where-Object { $_.Extension -match '^\.(log|txt)$' })
        foreach ($f in @($files | Sort-Object LastWriteTime -Descending)) { Add-LgTo $xg (New-LgItem $f.FullName 'text') $true }
        [void]$groups.Add($xg)
        # the PE's own system logs (62B/C)
        $pg = New-LgGroup "This PE's own logs" 'The logs of this rescue system itself: useful when a part of Ianitor does not work.' 'PE-' 'PE'
        foreach ($rel in @('Windows\System32\wpeinit.log', 'Windows\Logs\DISM\dism.log', 'Windows\Logs\CBS\CBS.log', 'Windows\Panther\setupact.log',
                           'Windows\Panther\setuperr.log', 'Windows\INF\setupapi.dev.log', 'Windows\INF\setupapi.offline.log')) {
            $p = Join-Path $pe $rel
            if (Test-Path -LiteralPath $p) { Add-LgTo $pg (New-LgItem $p 'text') $false }
        }
        $rodaLogs = Join-Path $pe 'Windows\System32\config\systemprofile\AppData\Local\Roda\Logs'     # Roda 439A
        foreach ($f in @(Get-ChildItem -LiteralPath $rodaLogs -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)) {
            Add-LgTo $pg (New-LgItem $f.FullName 'text' ('Roda desktop ' + $f.BaseName) "The Roda desktop's own log." 'Roda desktop') $false
        }
        [void]$groups.Add($pg)
    }
    # the installed Windows (62C)
    foreach ($w in @(Find-LgWindows)) {
        $r = $w.Root
        $wg = New-LgGroup $w.Title ("The logs of the Windows installed on $($w.Letter):. Windows writes them; Ianitor only reads them.") ($w.Letter + '-') ($w.Letter + ':')
        $ev = Join-Path $r 'Windows\System32\winevt\Logs'
        Add-LgTo $wg (New-LgItem (Join-Path $ev 'System.evtx') 'evtx' 'System events' "Windows' System event log: crashes, unexpected restarts, disk and driver errors, services that failed." 'Windows (the event log service)') $true
        Add-LgTo $wg (New-LgItem (Join-Path $ev 'Application.evtx') 'evtx' 'Application events' 'Programs that crashed or hung, and other program errors.' 'Windows and the programs on it') $true
        $plan = @(
            @('Windows\System32\LogFiles\Srt\SrtTrail.txt', '', $true), @('Windows\Logs\CBS\CBS.log', '', $true), @('Windows\Logs\DISM\dism.log', '', $true),
            @('Windows\Panther\setupact.log', '', $true), @('Windows\Panther\setuperr.log', '', $true),
            @('$WINDOWS.~BT\Sources\Panther\setupact.log', 'Failed upgrade, all steps', $true), @('$WINDOWS.~BT\Sources\Panther\setuperr.log', 'Failed upgrade, errors', $true),
            @('$WINDOWS.~BT\Sources\Rollback\setupact.log', 'Upgrade rollback', $true),
            @('Windows\INF\setupapi.dev.log', '', $true), @('Windows\INF\setupapi.offline.log', '', $false))
        foreach ($p in $plan) {
            $f = Join-Path $r $p[0]
            if (Test-Path -LiteralPath $f) { Add-LgTo $wg (New-LgItem $f 'text' $p[1]) $p[2] }
        }
        Add-LgTo $wg (New-LgItem (Join-Path $r 'Windows\Minidump') 'dumps' 'Crash reports' 'The small crash reports Windows writes at a blue screen. The Minidump reader explains them.' 'Windows, at a blue screen') $true
        # every other event log with something in it (an empty .evtx is 68 KB)
        $other = New-LgGroup 'Other event logs' 'The rest of the event logs, for when you know what you are looking for.' $wg.Prefix $wg.Short
        foreach ($f in @(Get-ChildItem -LiteralPath $ev -Filter '*.evtx' -File -ErrorAction SilentlyContinue | Where-Object { $_.Length -gt 69632 -and $_.Name -notmatch '^(System|Application)\.evtx$' } | Sort-Object Name)) {
            $nm = $f.BaseName -replace '%4', '/'
            Add-LgTo $other (New-LgItem $f.FullName 'evtx' $nm 'One of Windows'' event logs.' 'Windows') $false
        }
        if ($other.Items.Count) { $other.Name = 'Other event logs (' + $other.Items.Count + ')'; Add-LgTo $wg $other $false }
        [void]$groups.Add($wg)
    }
    foreach ($g in $groups) {
        foreach ($it in $g.Items) {
            Measure-LgItem $it
            if (-not $Probe) { [System.Windows.Forms.Application]::DoEvents() }   # 289: the window paints while logs are counted
        }
    }
    # 68A + Erlend 1 Dec ("a"): an X: log the menu has already copied to the stick (same name, same size) is left
    # unticked for the bundle, so it is not bundled twice. It stays in the list; a live X: log that has grown since
    # the copy differs in size and stays ticked.
    if ($xg -and $sg.Items.Count) {
        foreach ($it in $xg.Items) {
            foreach ($s in $sg.Items) { if ($s.Name -eq $it.Name -and $s.Size -eq $it.Size) { $it.Default = $false; break } }
        }
    }
    return $groups
}

function Get-LgNodeText($It) {
    if ($It.Kind -eq 'group') { return $It.Name }
    $t = $It.Name + $Dot + (Format-LgWhen $It.Time)
    if ($It.Kind -eq 'dumps') { return $t + $Dot + (Get-LgCount $It.Size 'report') }
    if ($It.Errors -gt 0) { $t += $Dot + (Get-LgCount $It.Errors 'error') }
    elseif ($It.Errors -eq 0) { $t += $Dot + 'ok' }
    elseif ($It.Kind -eq 'text' -and $It.Size -gt $LgCountMax) { $t += $Dot + (Format-LgSize $It.Size) }
    return $t
}

function Get-LgAllItems {
    # every log, flattened (the bundle list)
    $o = New-Object System.Collections.ArrayList
    foreach ($g in $script:LgGroups) {
        foreach ($it in $g.Items) {
            if ($it.Kind -eq 'group') { foreach ($c in $it.Items) { [void]$o.Add($c) } } else { [void]$o.Add($it) }
        }
    }
    return , $o
}

# ---------------------------------------------------------------- the bundle (68A) ------------------------------------

function Copy-LgFile([string]$Src, [string]$Dst, [long]$Tail) {
    $in = New-Object System.IO.FileStream($Src, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, ([System.IO.FileShare]'ReadWrite, Delete'))
    try {
        if ($Tail -gt 0 -and $in.Length -gt $Tail) { $in.Position = $in.Length - $Tail }
        $out = [System.IO.File]::Create($Dst)
        try { $in.CopyTo($out) } finally { $out.Dispose() }
    } finally { $in.Dispose() }
}

function Get-LgSafeName([string]$s) { return (($s -replace '[\\/:*?"<>|]', '-') -replace '\s+', '-') }

function Save-LgBundle($Items, [string]$Dest, [scriptblock]$Say) {
    New-Item -ItemType Directory -Force -Path $Dest | Out-Null
    $sum = New-Object System.Text.StringBuilder
    [void]$sum.AppendLine('Ianitor log bundle')
    [void]$sum.AppendLine('Saved ' + (Get-Date).ToString('yyyy-MM-dd HH:mm', $Inv) + " by Ianitor's Logs. These are copies; the original logs were not changed.")
    [void]$sum.AppendLine('Start with the verdicts below. The .evtx files open in Event Viewer on any Windows PC (Action, Open Saved Log).')
    [void]$sum.AppendLine('')
    $n = 0
    foreach ($it in $Items) {
        if ($Say) { & $Say ('Copying ' + $it.Name + ' ...') }
        try {
            $base = $it.Prefix + $it.FileName
            [void]$sum.AppendLine(('== ' + $it.Short + ' ' + $it.Name))
            [void]$sum.AppendLine(('   What:  ' + $it.About))
            [void]$sum.AppendLine(('   From:  ' + $it.Path + '  (' + (Format-LgWhen $it.Time) + ')'))
            if ($it.Kind -eq 'text') {
                $tail = 0; if ($it.Size -gt $LgBundleWhole) { $tail = $LgBundleTail; $base = $it.Prefix + [IO.Path]::GetFileNameWithoutExtension($it.FileName) + '-last-20MB' + [IO.Path]::GetExtension($it.FileName) }
                Copy-LgFile $it.Path (Join-Path $Dest $base) $tail; $n++
                $r = Read-LgText $it.Path $LgTail; $pl = ConvertTo-LgPlain $r.Text
                $v = Get-LgVerdict $it $pl (Get-LgMarks $pl) $r.Truncated
                [void]$sum.AppendLine(('   File:  ' + $base + $(if ($tail) { '  (the last 20 MB of ' + (Format-LgSize $it.Size) + ')' } else { '' })))
                [void]$sum.AppendLine(('   Verdict: ' + $v.Text))
            } elseif ($it.Kind -eq 'evtx') {
                $evBase = $it.Prefix + (Get-LgSafeName $it.Name)
                Copy-LgFile $it.Path (Join-Path $Dest ($evBase + '.evtx')) 0; $n++
                $r = Read-LgEvents $it.Path 'errors7'
                $v = Get-LgEventVerdict $r
                if (-not $r.Error) {
                    $txt = 'Errors and critical events, ' + $(if ($r.Note) { $r.Note } else { 'the last 7 days' }) + $(if ($r.Bad) { "`r`n" + $r.Bad }) + "`r`n`r`n" + (($r.Lines) -join "`r`n")
                    [IO.File]::WriteAllText((Join-Path $Dest ($evBase + '-errors.txt')), $txt); $n++
                    [void]$sum.AppendLine(('   Files: ' + $evBase + '.evtx, and its errors as text in ' + $evBase + '-errors.txt'))
                } else { [void]$sum.AppendLine(('   File:  ' + $evBase + '.evtx')) }
                [void]$sum.AppendLine(('   Verdict: ' + $v.Text))
            } elseif ($it.Kind -eq 'dumps') {
                $dd = Join-Path $Dest ($it.Prefix + 'Minidump'); New-Item -ItemType Directory -Force -Path $dd | Out-Null
                foreach ($f in @(Get-ChildItem -LiteralPath $it.Path -Filter '*.dmp' -File -ErrorAction SilentlyContinue)) { Copy-LgFile $f.FullName (Join-Path $dd $f.Name) 0; $n++ }
                [void]$sum.AppendLine(('   Folder: ' + $it.Prefix + 'Minidump  (' + (Get-LgCount $it.Size 'crash report') + '; open them with the Minidump reader or WinDbg)'))
            }
        } catch { [void]$sum.AppendLine(('   Could not copy: ' + $_.Exception.Message)) }
        [void]$sum.AppendLine('')
    }
    [IO.File]::WriteAllText((Join-Path $Dest '00-summary.txt'), $sum.ToString())
    return $n
}

function Get-LgBundleDir {
    $stamp = (Get-Date).ToString('yyyyMMdd-HHmm', $Inv)
    $s = Find-LgStick
    if ($s) { return (Join-Path $s ('ianitorpe\bundles\logs-' + $stamp)) }
    $pe = Get-LgPeRoot; if (-not $pe) { $pe = $env:TEMP }
    return (Join-Path $pe ('ianitor-bundle-' + $stamp))
}

# ---------------------------------------------------------------- customer files on the stick (313) ------------------

$LgCustomerDirs = @('logs', 'reports', 'bundles', 'copies')   # under <stick>\ianitorpe\ (bundles and copies too: Erlend, 2 Dec, 360B)

function Get-LgCustomerFiles {
    # 313: every file under <stick>\ianitorpe\logs and \reports (a junction inside is never followed)
    $out = New-Object System.Collections.ArrayList
    $s = Find-LgStick
    if (-not $s) { return , $out }
    foreach ($sub in $LgCustomerDirs) {
        $top = Join-Path $s ('ianitorpe\' + $sub)
        if (-not (Test-Path -LiteralPath $top -PathType Container)) { continue }
        $dirs = New-Object System.Collections.Stack; $dirs.Push($top)
        while ($dirs.Count) {
            $d = New-Object System.IO.DirectoryInfo ($dirs.Pop())
            try {
                foreach ($f in $d.GetFiles()) { [void]$out.Add($f) }
                foreach ($c in $d.GetDirectories()) { if (-not ($c.Attributes -band [IO.FileAttributes]::ReparsePoint)) { $dirs.Push($c.FullName) } }
            } catch { }
        }
    }
    return , $out
}

function Remove-LgCustomerFiles($Files) {
    # deletes the listed files, then the empty folders under logs and reports (never those two folders themselves).
    # Returns @{ Deleted; Failed (list of "path: why") }
    $r = @{ Deleted = 0; Failed = (New-Object System.Collections.ArrayList) }
    foreach ($f in $Files) {
        try {
            $f.Refresh()
            if ($f.Attributes -band [IO.FileAttributes]::ReadOnly) { $f.Attributes = [IO.FileAttributes]::Normal }
            $f.Delete(); $r.Deleted++
        } catch { [void]$r.Failed.Add($f.FullName + ': ' + $_.Exception.Message) }
    }
    $s = Find-LgStick
    if ($s) {
        foreach ($sub in $LgCustomerDirs) {
            $top = Join-Path $s ('ianitorpe\' + $sub)
            if (-not (Test-Path -LiteralPath $top -PathType Container)) { continue }
            $all = New-Object System.Collections.ArrayList
            $dirs = New-Object System.Collections.Stack; $dirs.Push($top)
            while ($dirs.Count) {
                $d = New-Object System.IO.DirectoryInfo ($dirs.Pop())
                try { foreach ($c in $d.GetDirectories()) { if (-not ($c.Attributes -band [IO.FileAttributes]::ReparsePoint)) { [void]$all.Add($c); $dirs.Push($c.FullName) } } } catch { }
            }
            foreach ($d in @($all | Sort-Object { $_.FullName.Length } -Descending)) {
                try { if (-not @($d.GetFileSystemInfos()).Count) { $d.Delete() } } catch { }
            }
        }
    }
    return $r
}

# ---------------------------------------------------------------- probe (the Checks tile) -----------------------------

if ($Probe) {
    $script:LgGroups = Find-LgAll
    foreach ($g in $script:LgGroups) {
        '== ' + $g.Name + ' (' + $g.Items.Count + ')'
        foreach ($it in $g.Items) {
            $list = @($it); if ($it.Kind -eq 'group') { $list = @($it.Items) }
            foreach ($x in $list) {
                $v = $null
                try {
                    if ($x.Kind -eq 'text') { $r = Read-LgText $x.Path $LgTail; $pl = ConvertTo-LgPlain $r.Text; $v = Get-LgVerdict $x $pl (Get-LgMarks $pl) $r.Truncated }
                    elseif ($x.Kind -eq 'evtx' -and $x.Default) { $v = Get-LgEventVerdict (Read-LgEvents $x.Path 'errors7') }
                } catch { $v = @{ Text = 'could not read: ' + $_.Exception.Message; Kind = 'bad' } }
                $line = '  ' + (Get-LgNodeText $x) + '  [' + $x.Path + ']'
                if ($v) { $line += "`r`n      " + $v.Kind + ': ' + $v.Text }
                $line
            }
        }
    }
    if ($TestBundle) { $all = Get-LgAllItems; $n = Save-LgBundle @($all | Where-Object { $_.Default }) $TestBundle $null; "bundle: $n file(s) in $TestBundle" }
    return
}

# ---------------------------------------------------------------- the window -------------------------------------------

$script:LgGroups = @()
$script:LgCur = $null
$script:LgPlain = ''
$script:LgMarks = $null
$script:LgTipWord = $null
$script:LgMode = 'errors7'
$script:LgModeBusy = $false
$script:LgScanning = $false
$script:LgScanSw = $null
$script:LgOpened = $null

$form = New-IanitorForm -Title 'Ianitor - Logs' -Width 1180 -Height 760
$form.MinimumSize = New-Object System.Drawing.Size(960, 620)

$top = New-Object System.Windows.Forms.Panel; $top.Dock = 'Top'; $top.Height = 116; $top.BackColor = $IanitorTheme.Slate
$bottom = New-Object System.Windows.Forms.Panel; $bottom.Dock = 'Bottom'; $bottom.Height = 34; $bottom.BackColor = $IanitorTheme.Slate
$mid = New-Object System.Windows.Forms.Panel; $mid.Dock = 'Fill'; $mid.BackColor = $IanitorTheme.Slate
$mid.Padding = New-Object System.Windows.Forms.Padding(18, 0, 18, 4)
$form.Controls.Add($mid); $form.Controls.Add($bottom); $form.Controls.Add($top)

$head = New-IanitorHeader -Text 'Logs'
$head.Location = New-Object System.Drawing.Point(22, 14); $top.Controls.Add($head)
$closeBtn = New-IanitorButton -Text 'Close' -Width 100 -Height 30
$closeBtn.Add_Click({ $form.Close() }); $top.Controls.Add($closeBtn)
$sub = New-IanitorLabel -Text ("Every log from Ianitor and this PC's Windows, in one place. Pick one on the left: the card says what it is " +
    'and what went wrong; Next error jumps to each error.') -Dim
$sub.Location = New-Object System.Drawing.Point(22, 48); $top.Controls.Add($sub)

function New-LgButton([string]$Text, [int]$Width, [scriptblock]$OnClick, [switch]$Primary) {
    $b = New-IanitorButton -Text $Text -Width $Width -Height 30
    $b.Margin = New-Object System.Windows.Forms.Padding(2, 2, 6, 4)
    $b.AutoSize = $true; $b.AutoSizeMode = 'GrowOnly'; $b.MinimumSize = New-Object System.Drawing.Size($Width, 30)
    if ($Primary) { $b.FlatAppearance.BorderColor = $IanitorTheme.Amber; $b.ForeColor = $IanitorTheme.Amber; $b.Font = $IanitorTheme.UiFontBold }
    $b.Add_Click($OnClick)
    return $b
}

$topRow = New-Object System.Windows.Forms.FlowLayoutPanel
$topRow.Location = New-Object System.Drawing.Point(18, 76); $topRow.Height = 36; $topRow.BackColor = $IanitorTheme.Slate; $topRow.WrapContents = $false
$top.Controls.Add($topRow)
$btnBundle = New-LgButton 'Save a bundle...' 150 { Show-LgBundle } -Primary
$btnAgain = New-LgButton 'Refresh' 110 { Update-LgList }
$btnOpen = New-LgButton 'Open file...' 130 { Open-LgFile }

function New-LgTrashIcon {
    # a small bin for the Clear button (an icon on everything)
    $bmp = New-Object System.Drawing.Bitmap(16, 16)
    $g = [System.Drawing.Graphics]::FromImage($bmp); $g.SmoothingMode = 'AntiAlias'
    $pen = New-Object System.Drawing.Pen($IanitorTheme.Amber, 1.6)
    $g.DrawLine($pen, 2, 4, 14, 4); $g.DrawLine($pen, 6, 4, 6, 1.5); $g.DrawLine($pen, 6, 1.5, 10, 1.5); $g.DrawLine($pen, 10, 1.5, 10, 4)
    $g.DrawRectangle($pen, 4, 5, 8, 9); $g.DrawLine($pen, 6.8, 7, 6.8, 12); $g.DrawLine($pen, 9.2, 7, 9.2, 12)
    $pen.Dispose(); $g.Dispose()
    return $bmp
}
# 313: customer files (logs, reports, keys) pile up on the tech's stick; this clears them after a typed confirm
$btnClear = New-LgButton 'Clear customer files...' 230 { Show-LgClear }
$btnClear.Image = New-LgTrashIcon; $btnClear.ImageAlign = 'MiddleLeft'; $btnClear.TextImageRelation = 'ImageBeforeText'
foreach ($b in @($btnBundle, $btnAgain, $btnOpen, $btnClear)) { $topRow.Controls.Add($b) }

$foot = New-IanitorCredit -Text ''
$foot.Location = New-Object System.Drawing.Point(22, 8); $bottom.Controls.Add($foot)

# middle: the list | the card + the log
$split = New-Object System.Windows.Forms.SplitContainer
$split.Dock = 'Fill'; $split.Orientation = 'Vertical'; $split.BackColor = $IanitorTheme.Line; $split.SplitterWidth = 6
$split.Panel1.BackColor = $IanitorTheme.SlateDark; $split.Panel2.BackColor = $IanitorTheme.Slate; $split.FixedPanel = 'Panel1'
$mid.Controls.Add($split)

$tree = New-Object System.Windows.Forms.TreeView
$tree.Dock = 'Fill'; $tree.BackColor = $IanitorTheme.SlateDark; $tree.ForeColor = $IanitorTheme.Text; $tree.BorderStyle = 'None'
$tree.Font = $IanitorTheme.UiFont; $tree.ItemHeight = 26; $tree.ShowLines = $false; $tree.HideSelection = $false; $tree.FullRowSelect = $false
$tree.DrawMode = 'OwnerDrawText'
$tree.Add_DrawNode({
    param($s, $e)
    $n = $e.Node; if (-not $n) { return }
    $sel = ($e.State -band [System.Windows.Forms.TreeNodeStates]::Selected) -ne 0
    $bg = $IanitorTheme.SlateDark; if ($sel) { $bg = $IanitorTheme.SlateSel }
    # the whole row from the text to the right edge (a bold group name is wider than the bounds WinForms measured)
    $r = New-Object System.Drawing.Rectangle($e.Bounds.X, $e.Bounds.Y, [Math]::Max(10, $s.ClientSize.Width - $e.Bounds.X), $e.Bounds.Height)
    $b = New-Object System.Drawing.SolidBrush($bg); $e.Graphics.FillRectangle($b, $r); $b.Dispose()
    $font = $n.NodeFont; if (-not $font) { $font = $s.Font }
    $fc = $n.ForeColor; if ($fc.IsEmpty) { $fc = $IanitorTheme.Text }
    [System.Windows.Forms.TextRenderer]::DrawText($e.Graphics, $n.Text, $font, $r, $fc, [System.Windows.Forms.TextFormatFlags]'VerticalCenter, Left, NoPrefix, SingleLine, EndEllipsis')
})
$tree.Add_AfterSelect({ param($s, $e) if ($script:LgScanning) { return } if ($e.Node -and $e.Node.Tag) { Show-LgItem $e.Node.Tag } })
$split.Panel1.Padding = New-Object System.Windows.Forms.Padding(6, 6, 0, 6)
$split.Panel1.Controls.Add($tree)

# the card (64B/C)
$card = New-Object System.Windows.Forms.Panel
$card.Dock = 'Top'; $card.Height = 200; $card.BackColor = $IanitorTheme.SlateRise
$card.Add_Paint({ param($s, $e) $br = New-Object System.Drawing.SolidBrush($IanitorTheme.Amber); $e.Graphics.FillRectangle($br, 0, 0, 3, $s.Height); $br.Dispose() })
$gap = New-Object System.Windows.Forms.Panel; $gap.Dock = 'Top'; $gap.Height = 8; $gap.BackColor = $IanitorTheme.Slate
$rtb = New-Object System.Windows.Forms.RichTextBox
$rtb.Dock = 'Fill'; $rtb.ReadOnly = $true; $rtb.WordWrap = $false; $rtb.DetectUrls = $false; $rtb.HideSelection = $false
$rtb.BackColor = $IanitorTheme.SlateDark; $rtb.ForeColor = $IanitorTheme.Text; $rtb.BorderStyle = 'None'
$rtb.Font = New-Object System.Drawing.Font('Consolas', 10); $rtb.ScrollBars = 'Both'
$split.Panel2.Padding = New-Object System.Windows.Forms.Padding(8, 0, 0, 0)
$split.Panel2.Controls.Add($rtb); $split.Panel2.Controls.Add($gap); $split.Panel2.Controls.Add($card)

$cTitle = New-IanitorLabel -Text '' -Heading; $cTitle.Font = New-Object System.Drawing.Font('Calibri', 14, [System.Drawing.FontStyle]::Bold)
$cAbout = New-IanitorLabel -Text ''
$cMeta = New-IanitorLabel -Text '' -Dim
$cVerdict = New-IanitorLabel -Text '' -Heading
$cCodes = New-IanitorLabel -Text ''; $cCodes.ForeColor = $IanitorTheme.Gold
$cLine = New-IanitorLabel -Text '' -Dim
foreach ($l in @($cTitle, $cAbout, $cMeta, $cVerdict, $cCodes, $cLine)) { $l.BackColor = $IanitorTheme.SlateRise; $card.Controls.Add($l) }
$cTools = New-Object System.Windows.Forms.FlowLayoutPanel
$cTools.BackColor = $IanitorTheme.SlateRise; $cTools.WrapContents = $true
$card.Controls.Add($cTools)

$btnPrev = New-LgButton 'Previous error' 120 { Move-LgError -1 }
$btnNext = New-LgButton 'Next error' 110 { Move-LgError 1 } -Primary
$tbFind = New-Object System.Windows.Forms.TextBox
$tbFind.Width = 170; $tbFind.BackColor = $IanitorTheme.SlateDark; $tbFind.ForeColor = $IanitorTheme.Text; $tbFind.BorderStyle = 'FixedSingle'
$tbFind.Margin = New-Object System.Windows.Forms.Padding(8, 6, 4, 4)
$tbFind.Add_KeyDown({ param($s, $e) if ($e.KeyCode -eq 'Enter') { $e.SuppressKeyPress = $true; Find-LgText } })
$btnFind = New-LgButton 'Find' 70 { Find-LgText }
$btnWhole = New-LgButton 'Load the whole file' 160 { Show-LgText $script:LgCur $true }
$btnCopy = New-LgButton 'Save a copy...' 130 { Save-LgCopy }
$btnHide = New-LgButton 'Copy, details hidden' 170 { Copy-LgHidden }
$btnDumps = New-LgButton 'Open the Minidump reader' 210 { Open-LgMinidump } -Primary
$cbMode = New-Object System.Windows.Forms.ComboBox
$cbMode.DropDownStyle = 'DropDownList'; $cbMode.FlatStyle = 'Flat'; $cbMode.Width = 290
$cbMode.BackColor = $IanitorTheme.SlateDark; $cbMode.ForeColor = $IanitorTheme.Text; $cbMode.Margin = New-Object System.Windows.Forms.Padding(8, 5, 4, 4)
foreach ($m in $LgModes) { [void]$cbMode.Items.Add($m[1]) }
$cbMode.SelectedIndex = 0
$cbMode.Add_SelectedIndexChanged({
    if ($script:LgModeBusy -or $script:LgScanning) { return }
    $script:LgMode = $LgModes[$cbMode.SelectedIndex][0]
    if ($script:LgCur -and $script:LgCur.Kind -eq 'evtx') { Show-LgEvents $script:LgCur }
})
foreach ($c in @($btnNext, $btnPrev, $tbFind, $btnFind, $cbMode, $btnWhole, $btnCopy, $btnHide, $btnDumps)) { $cTools.Controls.Add($c) }

$tip = New-Object System.Windows.Forms.ToolTip
$tip.AutoPopDelay = 20000; $tip.InitialDelay = 300
$rtb.Add_MouseMove({ param($s, $e) Update-LgTip $e.Location })

function Get-LgLabelHeight($Label, [int]$Width) {
    return $Label.GetPreferredSize((New-Object System.Drawing.Size($Width, 0))).Height
}

function Update-LgLayout {
    $w = $top.ClientSize.Width
    $closeBtn.Location = New-Object System.Drawing.Point(($w - 124), 12)
    $sub.MaximumSize = New-Object System.Drawing.Size(($w - 44), 0)
    # the button row sits under the intro, however many lines it wraps to (VM 1 Dec: 2 lines ran into the buttons)
    $subH = Get-LgLabelHeight $sub ($w - 44)
    $rowY = 48 + $subH + 6
    $topRow.Location = New-Object System.Drawing.Point(18, $rowY)
    $topRow.Width = $w - 36
    $want = $rowY + $topRow.Height + 4
    if ($top.Height -ne $want) { $top.Height = $want }
    $foot.MaximumSize = New-Object System.Drawing.Size(($bottom.ClientSize.Width - 44), 0)
    Update-LgCard
}

function Update-LgCard {
    $cw = $card.ClientSize.Width - 34
    if ($cw -lt 200) { return }
    $y = 10
    foreach ($l in @($cTitle, $cAbout, $cMeta, $cVerdict, $cCodes)) {
        if (-not $l.Text) { $l.Visible = $false; continue }
        $l.Visible = $true
        $l.MaximumSize = New-Object System.Drawing.Size($cw, 0)
        $l.Location = New-Object System.Drawing.Point(18, $y); $y += (Get-LgLabelHeight $l $cw) + 4
    }
    if ($script:LgToolsOn) {
        $cTools.Width = $cw + 8
        $cTools.Height = $cTools.GetPreferredSize((New-Object System.Drawing.Size(($cw + 8), 0))).Height
        $cTools.Location = New-Object System.Drawing.Point(14, ($y + 2)); $cTools.Visible = $true; $y += $cTools.Height + 4
    } else { $cTools.Visible = $false }
    if ($cLine.Text) {
        $cLine.Visible = $true; $cLine.MaximumSize = New-Object System.Drawing.Size($cw, 0)
        $cLine.Location = New-Object System.Drawing.Point(18, $y); $y += (Get-LgLabelHeight $cLine $cw) + 4
    } else { $cLine.Visible = $false }
    $card.Height = $y + 8
}

function Set-LgLine([string]$Text, [string]$Kind) {
    $cLine.Text = $Text
    $cLine.ForeColor = switch ($Kind) { 'good' { $IanitorTheme.Good } 'bad' { $IanitorTheme.Bad } 'warn' { $IanitorTheme.Warn } default { $IanitorTheme.TextDim } }
    Update-LgCard
}

function Set-LgVerdict($V) {
    $cVerdict.Text = $V.Text
    $cVerdict.ForeColor = switch ($V.Kind) { 'good' { $IanitorTheme.Good } 'bad' { $IanitorTheme.Bad } 'warn' { $IanitorTheme.Warn } default { $IanitorTheme.Info } }
}

function Set-LgTools([string]$Kind, [bool]$Trunc) {
    $isLog = ($Kind -eq 'text' -or $Kind -eq 'evtx')
    foreach ($c in @($btnPrev, $btnNext, $tbFind, $btnFind, $btnCopy, $btnHide)) { $c.Visible = $isLog }
    $btnWhole.Visible = ($Kind -eq 'text' -and $Trunc)
    $cbMode.Visible = ($Kind -eq 'evtx')
    $btnDumps.Visible = ($Kind -eq 'dumps')
    # remembered here: a child of a hidden panel always reports Visible = false, so Update-LgCard cannot ask the buttons
    # (VM 1 Dec: once the row had been hidden it never came back - no Next error / Find / Save a copy)
    $script:LgToolsOn = ($isLog -or $Kind -eq 'dumps')
}

function Set-LgCodesLine {
    $c = $script:LgCodesFound
    if (-not $c -or $c.Counts.Count -eq 0) { $cCodes.Text = ''; return }
    $parts = @(); $said = 0
    foreach ($k in @($c.Counts.Keys | Sort-Object { $c.Counts[$_] } -Descending)) {
        if ($cVerdict.Text.Contains($LgCodes[$k])) { $said++; continue }   # the verdict already explains it
        if ($parts.Count -lt 4) { $parts += ($k + ' (' + $c.Counts[$k] + 'x): ' + ($LgCodes[$k])) }
    }
    if ($parts.Count -eq 0) { $cCodes.Text = ''; return }
    $more = ''; $rest = $c.Counts.Count - $said - $parts.Count
    if ($rest -gt 0) { $more = ' ... and ' + $rest + ' more (hover over a code in the text).' }
    $label = 'Codes in this log: '; if ($said) { $label = 'Other codes in this log: ' }
    $cCodes.Text = $label + ($parts -join '; ') + '.' + $more
}

function Set-LgView([string]$Plain) {
    # the text into the box, error lines red, warnings amber, known codes gold
    $script:LgPlain = $Plain; $script:LgTipWord = $null
    # coloured in a box that is never shown (selecting in the visible one scrolled it sideways), then handed over as RTF
    $w = New-Object System.Windows.Forms.RichTextBox
    $w.Font = $rtb.Font; $w.ForeColor = $IanitorTheme.Text; $w.WordWrap = $false; $w.DetectUrls = $false
    $w.Text = $Plain
    $w.SelectAll(); $w.SelectionColor = $IanitorTheme.Text   # an RTF with no colour is drawn black by the box, dark on the dark window
    $m = Get-LgMarks $Plain
    # the newest lines are coloured first-hand: the view opens at the end
    for ($i = [Math]::Max(0, $m.ErrIdx.Count - $LgColourCap); $i -lt $m.ErrIdx.Count; $i++) { $w.Select($m.ErrIdx[$i], $m.ErrLen[$i]); $w.SelectionColor = $IanitorTheme.Bad }
    for ($i = [Math]::Max(0, $m.WarnIdx.Count - $LgColourCap); $i -lt $m.WarnIdx.Count; $i++) { $w.Select($m.WarnIdx[$i], $m.WarnLen[$i]); $w.SelectionColor = $IanitorTheme.Warn }
    $c = Get-LgCodesFound $Plain
    for ($i = [Math]::Max(0, $c.Idx.Count - $LgColourCap); $i -lt $c.Idx.Count; $i++) { $w.Select($c.Idx[$i], $c.Len[$i]); $w.SelectionColor = $IanitorTheme.Gold }
    $rtb.Clear()
    $rtb.Rtf = $w.Rtf
    $w.Dispose()
    # to the start of the last line (the end of a long line would scroll the view sideways)
    # (a plain selection scrolls the box; .NET's ScrollToCaret pushed it sideways to the end of a long line)
    $last = $Plain.LastIndexOf("`n") + 1
    $rtb.Select(0, 0); $rtb.Select($last, 0)
    $script:LgFresh = $true   # Next error from here starts at the top, Previous error at the bottom
    $script:LgMarks = $m; $script:LgCodesFound = $c
    return $m
}

function Set-LgNode($It) {
    if (-not $It.Node) { return }
    $It.Node.Text = Get-LgNodeText $It
    if ($It.Errors -gt 0) { $It.Node.ForeColor = $IanitorTheme.Bad } else { $It.Node.ForeColor = $IanitorTheme.Text }
}

function Show-LgItem($It) {
    $script:LgCur = $It
    $cTitle.Text = $It.Name; $cAbout.Text = $It.About; $cMeta.Text = ''; $cVerdict.Text = ''; $cCodes.Text = ''; $cLine.Text = ''
    $script:LgCodesFound = $null; $script:LgMarks = $null
    switch ($It.Kind) {
        'group' {
            Set-LgTools 'group' $false
            $lines = @()
            foreach ($c in $It.Items) { $lines += (Get-LgNodeText $c) }
            if ($lines.Count -eq 0) { $lines = @('(no logs here)') }
            $cMeta.Text = (Get-LgCount $It.Items.Count 'item') + '. Pick one on the left.'
            [void](Set-LgView ($lines -join "`n"))
            $rtb.Select(0, 0)
            Update-LgCard
        }
        'text'  { Show-LgText $It $false }
        'evtx'  { Show-LgEvents $It }
        'dumps' {
            Set-LgTools 'dumps' $false
            $cMeta.Text = 'Written by: ' + $It.Writer + '.  Where: ' + $It.Path
            $files = @(Get-ChildItem -LiteralPath $It.Path -Filter '*.dmp' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
            Set-LgVerdict @{ Text = ((Get-LgCount $files.Count 'crash report') + '; the newest from ' + (Format-LgWhen $It.Time) + '. The Minidump reader shows the stop code and what it usually means.'); Kind = 'warn' }
            [void](Set-LgView (($files | ForEach-Object { (Format-LgWhen $_.LastWriteTime) + '   ' + $_.Name + '   ' + (Format-LgSize $_.Length) }) -join "`n"))
            $rtb.Select(0, 0)
            Update-LgCard
        }
    }
}

function Show-LgText($It, [bool]$Whole) {
    if (-not $It) { return }
    Set-LgTools 'text' $false
    $cMeta.Text = 'Reading ' + $It.Path + ' ...'; Update-LgCard; [System.Windows.Forms.Application]::DoEvents()
    $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    try {
        $max = $LgTail; if ($Whole) { $max = $LgWholeCap }
        try { $r = Read-LgText $It.Path $max }
        catch {
            $cMeta.Text = 'Where: ' + $It.Path
            Set-LgVerdict @{ Text = ('Could not read this log: ' + $_.Exception.Message); Kind = 'bad' }
            [void](Set-LgView ''); Update-LgCard; return
        }
        $plain = ConvertTo-LgPlain $r.Text
        $m = Set-LgView $plain
        $It.Errors = $m.ErrIdx.Count; Set-LgNode $It
        $meta = 'Written by: ' + $It.Writer + '.  Last written: ' + (Format-LgWhen $It.Time) + '.  Size: ' + (Format-LgSize $r.Size)
        if ($r.Truncated) {
            if ($Whole) { $meta += ', too big for this window: showing the last ' + (Format-LgSize $r.Shown) + '. Save a bundle copies more' }
            else { $meta += ', showing the newest ' + (Format-LgSize $r.Shown) }
        }
        $cMeta.Text = $meta + '.  Where: ' + $It.Path
        Set-LgVerdict (Get-LgVerdict $It $plain $m $r.Truncated)
        Set-LgCodesLine
        Set-LgTools 'text' ($r.Truncated -and -not $Whole)
        if ($m.ErrIdx.Count) { Set-LgLine ((Get-LgCount $m.ErrIdx.Count 'error line') + ' in red, ' + (Get-LgCount $m.WarnIdx.Count 'warning') + ' in amber. The view opens at the newest lines; Next error starts from the top.') '' }
        Update-LgCard
    } finally { $form.Cursor = [System.Windows.Forms.Cursors]::Default }
}

function Get-LgScanLabel([string]$Base, [int]$Seconds) {
    # the live "scanning" line: an animated run of dots (1-3, so a long read never looks frozen) and the time so far.
    $dots = ('.' * (1 + ($Seconds % 3))).PadRight(3)
    $t = if ($Seconds -lt 60) { "$Seconds s" } else { '{0} min {1:00} s' -f [int][math]::Floor($Seconds / 60), ($Seconds % 60) }
    return "$Base$dots  ($t)"
}

function Show-LgScanTick([string]$Base) {
    # repaint the scan line from the UI thread; called before a slow read and between reads of the worker's output.
    $cMeta.Text = Get-LgScanLabel $Base ([int]$script:LgScanSw.Elapsed.TotalSeconds)
    Update-LgCard; [System.Windows.Forms.Application]::DoEvents()
}

function Show-LgEvents($It) {
    if ($script:LgScanning) { return }   # what is picked during a read is shown when it has ended, see the end
    Set-LgTools 'evtx' $false
    $script:LgModeBusy = $true
    for ($i = 0; $i -lt $LgModes.Count; $i++) { if ($LgModes[$i][0] -eq $script:LgMode) { $cbMode.SelectedIndex = $i } }
    $script:LgModeBusy = $false
    $cVerdict.Text = ''
    $script:LgScanSw = [System.Diagnostics.Stopwatch]::StartNew()
    $base = 'Reading the event log (this can take a moment)'
    Show-LgScanTick $base
    $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    $script:LgScanning = $true
    try {
        $r = Read-LgEvents $It.Path $script:LgMode { Show-LgScanTick $base }
        $v = Get-LgEventVerdict $r
        $cMeta.Text = 'Written by: ' + $It.Writer + '.  Last written: ' + (Format-LgWhen $It.Time) + '.  Size: ' + (Format-LgSize $It.Size) +
                      '.  Shown: ' + $LgModes[$cbMode.SelectedIndex][1].ToLowerInvariant() + ', oldest first.  Where: ' + $It.Path
        if ($r.Note) { $cMeta.Text += '  ' + $r.Note }
        Set-LgVerdict $v
        $text = ($r.Lines -join "`n")
        if ($r.Error) { $text = 'The event log could not be read in this PE.' + "`n`n" + $r.Error }
        $m = Set-LgView $text
        if (-not $r.Error) { $It.Errors = $r.Crit + $r.Err; Set-LgNode $It }
        Set-LgCodesLine
        if ($r.Count) { Set-LgLine ((Get-LgCount $r.Count 'event') + '. [Ianitor: ...] after an event says what it means in plain words. Choose more above.') '' }
        Update-LgCard
    } finally { $form.Cursor = [System.Windows.Forms.Cursors]::Default; $script:LgScanning = $false }
    if (-not $form.Visible) { return }   # closed during the read
    $mode = $LgModes[$cbMode.SelectedIndex][0]
    $newMode = $mode -ne $script:LgMode
    $script:LgMode = $mode
    $node = $tree.SelectedNode
    if ($node -and $node.Tag -and $node.Tag -ne $It) { Show-LgItem $node.Tag }
    elseif ($newMode) { Show-LgEvents $It }
}

function Move-LgError([int]$Dir) {
    $m = $script:LgMarks
    if (-not $m -or $m.ErrIdx.Count -eq 0) { Set-LgLine 'No error lines in what is shown.' 'good'; return }
    $cur = $rtb.SelectionStart; $cnt = $m.ErrIdx.Count; $pick = -1
    if ($script:LgFresh) { if ($Dir -gt 0) { $cur = -1 } else { $cur = $rtb.TextLength + 1 } }
    $script:LgFresh = $false
    if ($Dir -gt 0) {
        for ($i = 0; $i -lt $cnt; $i++) { if ($m.ErrIdx[$i] -gt $cur) { $pick = $i; break } }
        if ($pick -lt 0) { $pick = 0 }
    } else {
        for ($i = $cnt - 1; $i -ge 0; $i--) { if ($m.ErrIdx[$i] -lt $cur) { $pick = $i; break } }
        if ($pick -lt 0) { $pick = $cnt - 1 }
    }
    $idx = $m.ErrIdx[$pick]; $len = $m.ErrLen[$pick]
    # mark the line, but no wider than the box shows: the box scrolls to where the selection ends
    $cw = [Math]::Max(1, [System.Windows.Forms.TextRenderer]::MeasureText('0000000000', $rtb.Font).Width / 10.0)
    $vis = [Math]::Max(10, [int](($rtb.ClientSize.Width - 30) / $cw))
    $rtb.Select($idx, 0); $rtb.Select($idx, [Math]::Min($len, $vis))
    $t = 'Error ' + ($pick + 1) + ' of ' + $cnt + ', line ' + ($rtb.GetLineFromCharIndex($idx) + 1) + '.'
    $line = $script:LgPlain.Substring($idx, $len)
    foreach ($c in $RxCode.Matches($line)) { $w = Get-LgCodeText $c.Value; if ($w) { $t += '  ' + $w + '.'; break } }
    Set-LgLine $t 'bad'
}

function Find-LgText {
    $s = $tbFind.Text
    if (-not $s -or -not $script:LgPlain) { return }
    $start = $rtb.SelectionStart + [Math]::Max(1, $rtb.SelectionLength)
    if ($start -ge $rtb.TextLength) { $start = 0 }
    $i = $rtb.Find($s, $start, [System.Windows.Forms.RichTextBoxFinds]::None)
    if ($i -lt 0 -and $start -gt 0) { $i = $rtb.Find($s, 0, [System.Windows.Forms.RichTextBoxFinds]::None) }
    if ($i -lt 0) { Set-LgLine ('"' + $s + '" is not in what is shown.') 'warn'; return }
    Set-LgLine ('"' + $s + '" found on line ' + ($rtb.GetLineFromCharIndex($i) + 1) + '. Find again for the next one.') ''
}

function Update-LgTip($Pt) {
    $p = $script:LgPlain
    if (-not $p) { return }
    $i = $rtb.GetCharIndexFromPosition($Pt)
    if ($i -lt 0 -or $i -ge $p.Length) { return }
    $a = $i; while ($a -gt 0 -and ([char]::IsLetterOrDigit($p[$a - 1]) -or $p[$a - 1] -eq '_')) { $a-- }
    $b = $i; while ($b -lt $p.Length -and ([char]::IsLetterOrDigit($p[$b]) -or $p[$b] -eq '_') -and ($b - $a) -lt 64) { $b++ }
    $w = ''; if ($b -gt $a) { $w = $p.Substring($a, $b - $a) }
    if ($w -eq $script:LgTipWord) { return }
    $script:LgTipWord = $w
    $tip.SetToolTip($rtb, (Get-LgCodeText $w))
}

# ---------------------------------------------------------------- dialogs ---------------------------------------------

function Show-LgPrompt([string]$Title, [string[]]$Lines, [string]$OkText, [string]$Default) {
    $dlg = New-Object System.Windows.Forms.Form; Set-IanitorOffscreen $dlg   # tests: never on screen
    $dlg.Text = $Title; $dlg.FormBorderStyle = 'FixedDialog'; $dlg.StartPosition = 'CenterParent'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.BackColor = $IanitorTheme.Slate; $dlg.ForeColor = $IanitorTheme.Text; $dlg.Font = $IanitorTheme.UiFont; Set-IanitorIcon $dlg
    $y = 14
    foreach ($ln in $Lines) {
        $l = New-IanitorLabel -Text $ln; $l.MaximumSize = New-Object System.Drawing.Size(468, 0)
        $l.Location = New-Object System.Drawing.Point(16, $y); $dlg.Controls.Add($l); $y += (Get-LgLabelHeight $l 468) + 8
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

function Show-LgBundle {
    $all = Get-LgAllItems
    if ($all.Count -eq 0) { Set-LgLine 'No logs were found, so there is nothing to bundle.' 'warn'; return }
    $dlg = New-Object System.Windows.Forms.Form; Set-IanitorOffscreen $dlg   # tests: never on screen
    $dlg.Text = 'Save a bundle'; $dlg.FormBorderStyle = 'FixedDialog'; $dlg.StartPosition = 'CenterParent'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.BackColor = $IanitorTheme.Slate; $dlg.ForeColor = $IanitorTheme.Text; $dlg.Font = $IanitorTheme.UiFont; Set-IanitorIcon $dlg
    $intro = New-IanitorLabel -Text ('Saves the selected logs and a summary (00-summary.txt) in a new dated folder. ' +
        'Originals stay as they are. Big logs (over 50 MB): last 20 MB only.')
    $intro.MaximumSize = New-Object System.Drawing.Size(628, 0); $intro.Location = New-Object System.Drawing.Point(16, 14); $dlg.Controls.Add($intro)
    $y = 14 + (Get-LgLabelHeight $intro 628) + 10
    $list = New-Object System.Windows.Forms.CheckedListBox
    $list.CheckOnClick = $true; $list.IntegralHeight = $false; $list.BorderStyle = 'FixedSingle'
    $list.BackColor = $IanitorTheme.SlateDark; $list.ForeColor = $IanitorTheme.Text
    $list.Location = New-Object System.Drawing.Point(16, $y); $list.Size = New-Object System.Drawing.Size(628, 300)
    foreach ($it in $all) {
        $sz = ''; if ($it.Kind -ne 'dumps') { $sz = $Dot + (Format-LgSize $it.Size) } else { $sz = $Dot + (Get-LgCount $it.Size 'report') }
        [void]$list.Items.Add(($it.Short + '  ' + $it.Name + $Dot + (Format-LgWhen $it.Time) + $sz), [bool]$it.Default)
    }
    $dlg.Controls.Add($list); $y += 308
    $bAll = New-IanitorButton -Text 'Tick all' -Width 90 -Height 28; $bAll.Location = New-Object System.Drawing.Point(16, $y)
    $bNone = New-IanitorButton -Text 'Untick all' -Width 100 -Height 28; $bNone.Location = New-Object System.Drawing.Point(112, $y)
    $bAll.Add_Click({ for ($i = 0; $i -lt $list.Items.Count; $i++) { $list.SetItemChecked($i, $true) } }.GetNewClosure())
    $bNone.Add_Click({ for ($i = 0; $i -lt $list.Items.Count; $i++) { $list.SetItemChecked($i, $false) } }.GetNewClosure())
    $dlg.Controls.Add($bAll); $dlg.Controls.Add($bNone); $y += 40
    $dest = Get-LgBundleDir
    $note = 'The folder:'
    if (-not (Find-LgStick)) { $note = 'No stick found. Do not save to X:, it is erased at restart. Type a folder on another drive.' }
    $lab = New-IanitorLabel -Text $note -Dim; $lab.MaximumSize = New-Object System.Drawing.Size(628, 0)
    $lab.Location = New-Object System.Drawing.Point(16, $y); $dlg.Controls.Add($lab); $y += (Get-LgLabelHeight $lab 628) + 4
    $tb = New-Object System.Windows.Forms.TextBox
    $tb.BackColor = $IanitorTheme.SlateRise; $tb.ForeColor = $IanitorTheme.Text; $tb.BorderStyle = 'FixedSingle'; $tb.Text = $dest
    $tb.Location = New-Object System.Drawing.Point(16, $y); $tb.Size = New-Object System.Drawing.Size(628, 24); $dlg.Controls.Add($tb); $y += 40
    $ok = New-IanitorButton -Text 'Save bundle' -Width 150 -Height 30; $ok.Location = New-Object System.Drawing.Point(494, $y)
    $ok.FlatAppearance.BorderColor = $IanitorTheme.Amber; $ok.ForeColor = $IanitorTheme.Amber
    $cancel = New-IanitorButton -Text 'Cancel' -Width 90 -Height 30; $cancel.Location = New-Object System.Drawing.Point(394, $y)
    $ok.DialogResult = 'OK'; $cancel.DialogResult = 'Cancel'
    $dlg.Controls.Add($ok); $dlg.Controls.Add($cancel); $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    $dlg.ClientSize = New-Object System.Drawing.Size(660, ($y + 46))
    $r = $dlg.ShowDialog($form)
    $chosen = @(); for ($i = 0; $i -lt $list.Items.Count; $i++) { if ($list.GetItemChecked($i)) { $chosen += $all[$i] } }
    $to = $tb.Text.Trim(); $dlg.Dispose()
    if ($r -ne 'OK') { return }
    if ($chosen.Count -eq 0) { Set-LgLine 'Nothing was ticked, so no bundle was saved.' 'warn'; return }
    if (-not $to) { Set-LgLine 'No folder was given, so no bundle was saved.' 'warn'; return }
    $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    try {
        $n = Save-LgBundle $chosen $to { param($t) Set-LgLine $t ''; [System.Windows.Forms.Application]::DoEvents() }
        Set-LgLine ('Bundle saved: ' + (Get-LgCount $n 'file') + ' in ' + $to + ', with 00-summary.txt on top.') 'good'
    } catch { Set-LgLine ('Could not save the bundle: ' + $_.Exception.Message) 'bad' }
    finally { $form.Cursor = [System.Windows.Forms.Cursors]::Default }
}

function Show-LgClear {
    # 313: list what is in <stick>\ianitorpe\logs and \reports, delete it after "DELETE" is typed
    $s = Find-LgStick
    if (-not $s) { Set-LgLine 'No IanitorPE stick was found, so there is nothing to clear.' 'warn'; return }
    $files = Get-LgCustomerFiles
    if ($files.Count -eq 0) { Set-LgLine ('Nothing to clear: ' + $s + '\ianitorpe\logs, \reports, \bundles and \copies are empty.') 'good'; return }
    $total = [long]0; foreach ($f in $files) { $total += $f.Length }
    $dlg = New-Object System.Windows.Forms.Form; Set-IanitorOffscreen $dlg   # tests: never on screen
    $dlg.Text = 'Clear customer files'; $dlg.FormBorderStyle = 'FixedDialog'; $dlg.StartPosition = 'CenterParent'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.BackColor = $IanitorTheme.Slate; $dlg.ForeColor = $IanitorTheme.Text; $dlg.Font = $IanitorTheme.UiFont; Set-IanitorIcon $dlg
    $intro = New-IanitorLabel -Text ('These ' + $files.Count + ' file' + $(if ($files.Count -eq 1) { '' } else { 's' }) + ' (' + (Format-LgSize $total) +
        ') are on your stick in ' + $s + '\ianitorpe, in logs, reports, bundles and copies. They include logs, reports and saved keys from the PCs you used it on. ' +
        'Deleting them cannot be undone. Nothing on those PCs is changed.')
    $intro.MaximumSize = New-Object System.Drawing.Size(628, 0); $intro.Location = New-Object System.Drawing.Point(16, 14); $dlg.Controls.Add($intro)
    $y = 14 + (Get-LgLabelHeight $intro 628) + 10
    $list = New-Object System.Windows.Forms.ListBox
    $list.IntegralHeight = $false; $list.BorderStyle = 'FixedSingle'; $list.HorizontalScrollbar = $true
    $list.BackColor = $IanitorTheme.SlateDark; $list.ForeColor = $IanitorTheme.Text
    $list.Location = New-Object System.Drawing.Point(16, $y); $list.Size = New-Object System.Drawing.Size(628, 260)
    $base = (Join-Path $s 'ianitorpe').Length + 1
    foreach ($f in @($files | Sort-Object FullName)) { [void]$list.Items.Add(($f.FullName.Substring($base) + $Dot + (Format-LgSize $f.Length) + $Dot + (Format-LgWhen $f.LastWriteTime))) }
    $dlg.Controls.Add($list); $y += 268
    $lab = New-IanitorLabel -Text 'Type DELETE to confirm.'; $lab.Location = New-Object System.Drawing.Point(16, $y); $dlg.Controls.Add($lab); $y += 24
    $tb = New-Object System.Windows.Forms.TextBox
    $tb.BackColor = $IanitorTheme.SlateRise; $tb.ForeColor = $IanitorTheme.Text; $tb.BorderStyle = 'FixedSingle'
    $tb.Location = New-Object System.Drawing.Point(16, $y); $tb.Size = New-Object System.Drawing.Size(240, 24); $dlg.Controls.Add($tb); $y += 40
    $ok = New-IanitorButton -Text 'Clear these files' -Width 160 -Height 30; $ok.Location = New-Object System.Drawing.Point(484, $y)
    $ok.FlatAppearance.BorderColor = $IanitorTheme.Bad; $ok.ForeColor = $IanitorTheme.Bad
    $ok.Image = New-LgTrashIcon; $ok.ImageAlign = 'MiddleLeft'; $ok.TextImageRelation = 'ImageBeforeText'
    $cancel = New-IanitorButton -Text 'Cancel' -Width 90 -Height 30; $cancel.Location = New-Object System.Drawing.Point(384, $y)
    $ok.DialogResult = 'OK'; $cancel.DialogResult = 'Cancel'
    $dlg.Controls.Add($ok); $dlg.Controls.Add($cancel); $dlg.AcceptButton = $cancel; $dlg.CancelButton = $cancel
    $dlg.ClientSize = New-Object System.Drawing.Size(660, ($y + 46))
    $r = $dlg.ShowDialog($form)
    $typed = $tb.Text.Trim(); $dlg.Dispose()
    if ($r -ne 'OK') { Set-LgLine 'Cancelled: nothing was deleted.' ''; return }
    if ($typed.ToUpperInvariant() -ne 'DELETE') { Set-LgLine 'Nothing was deleted: DELETE was not typed.' 'warn'; return }
    Invoke-LgClear $files
}

function Invoke-LgClear($Files) {
    $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    try { $res = Remove-LgCustomerFiles $Files } finally { $form.Cursor = [System.Windows.Forms.Cursors]::Default }
    $script:LgCur = $null
    Update-LgList
    if ($res.Failed.Count) {
        Set-LgLine ('Deleted ' + $res.Deleted + ' file' + $(if ($res.Deleted -eq 1) { '' } else { 's' }) + '. Not deleted (in use?): ' + (($res.Failed | Select-Object -First 3) -join '; ') +
                    $(if ($res.Failed.Count -gt 3) { ' and ' + ($res.Failed.Count - 3) + ' more' } else { '' })) 'warn'
    } else { Set-LgLine ('Deleted ' + $res.Deleted + ' customer file' + $(if ($res.Deleted -eq 1) { '' } else { 's' }) + ' from the stick.') 'good' }
    [Console]::WriteLine('clear: deleted ' + $res.Deleted + ', failed ' + $res.Failed.Count)
}

function Copy-LgHidden {
    $r = Copy-IanitorMasked -Text $script:LgPlain
    Set-LgLine $r.Text $(if ($r.Ok) { 'good' } else { 'warn' })
}

function Save-LgCopy {
    $it = $script:LgCur
    if (-not $it -or ($it.Kind -ne 'text' -and $it.Kind -ne 'evtx')) { return }
    $s = Find-LgStick
    $dir = $env:SystemDrive + '\'; if ($s) { $dir = "$s\ianitorpe\copies" } elseif (-not (Get-LgPeRoot)) { $dir = $env:TEMP }
    $name = $it.Prefix + $it.FileName
    if ($it.Kind -eq 'evtx') { $name = $it.Prefix + (Get-LgSafeName $it.Name) + '-' + $script:LgMode + '.txt' }
    $path = $null
    try {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        $dlg = New-Object System.Windows.Forms.SaveFileDialog
        $dlg.Title = 'Save a copy of this log'; $dlg.InitialDirectory = $dir; $dlg.FileName = $name; $dlg.Filter = 'All files|*.*'
        if ($dlg.ShowDialog($form) -eq 'OK') { $path = $dlg.FileName } else { return }
    } catch {
        # the PE's common dialog may not open (it failed for Save report in Disks): ask for the path instead
        $path = Show-LgPrompt 'Save a copy' @('Save a copy of this log as:') 'Save' (Join-Path $dir $name)
        if (-not $path) { return }
    }
    try {
        New-Item -ItemType Directory -Force -Path (Split-Path $path) | Out-Null
        if ($it.Kind -eq 'evtx') { [IO.File]::WriteAllText($path, $script:LgPlain.Replace("`n", "`r`n")) }
        else { Copy-LgFile $it.Path $path 0 }
        Set-LgLine ('Saved a copy: ' + $path) 'good'
    } catch { Set-LgLine ('Could not save the copy: ' + $_.Exception.Message) 'bad' }
}

function Open-LgMinidump {
    $it = $script:LgCur
    $p = Join-Path $PSScriptRoot 'ianitor-minidump.ps1'
    if (-not (Test-Path $p)) { Set-LgLine 'The Minidump reader file is missing from this stick. Try the Minidump reader tile in the menu. If it is not there, build the stick again.' 'warn'; return }
    Start-Process -FilePath (Get-IanitorPsExe) -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"' + $p + '"'), '-DumpPath', ('"' + $it.Path + '"')) | Out-Null
    Set-LgLine 'The Minidump reader is opening.' 'good'
}

function Add-LgOpened([string]$Path) {
    # a log that is not in the list (Open a file..., or -Open of another path): a group "Opened" at the top
    $kind = 'text'
    if ($Path -match '\.evtx$') { $kind = 'evtx' } elseif (Test-Path -LiteralPath $Path -PathType Container) { $kind = 'dumps' }
    $it = New-LgItem $Path $kind
    if (-not $it) { return $null }
    if ($kind -eq 'evtx') { $it.Name = [IO.Path]::GetFileNameWithoutExtension($Path) -replace '%4', '/'; $it.About = 'An event log file.'; $it.Writer = 'Windows' }
    if (-not $script:LgOpened) { $script:LgOpened = New-LgGroup 'Opened' 'Logs opened by name.' 'Opened-' 'Opened' }
    Add-LgTo $script:LgOpened $it $true
    Measure-LgItem $it
    return $it
}

function Open-LgFile {
    $start = Find-LgStick
    if ($start) { $start = "$start\ianitorpe\logs" } else { $start = Get-LgPeRoot; if (-not $start) { $start = $env:TEMP } }
    $path = $null
    try {
        $dlg = New-Object System.Windows.Forms.OpenFileDialog
        $dlg.Title = 'Open a log'; $dlg.Filter = 'Logs (*.log, *.txt, *.evtx)|*.log;*.txt;*.evtx|All files|*.*'
        if (Test-Path $start) { $dlg.InitialDirectory = $start }
        if ($dlg.ShowDialog($form) -eq 'OK') { $path = $dlg.FileName } else { return }
    } catch {
        $path = Show-LgPrompt 'Open a log' @('Type the full path of a log file (.log, .txt or .evtx):') 'Open' ''
        if (-not $path) { return }
    }
    $it = Add-LgOpened $path
    if (-not $it) { Set-LgLine ('Could not open ' + $path) 'bad'; return }
    Build-LgTree
    if ($it.Node) { $tree.SelectedNode = $it.Node }
}

# ---------------------------------------------------------------- the list --------------------------------------------

function New-LgNode($It) {
    $n = New-Object System.Windows.Forms.TreeNode((Get-LgNodeText $It))
    $n.Tag = $It; $It.Node = $n
    if ($It.Kind -eq 'group') {
        $n.NodeFont = $IanitorTheme.UiFontBold; $n.ForeColor = $IanitorTheme.Amber
        foreach ($c in $It.Items) { [void]$n.Nodes.Add((New-LgNode $c)) }
    } elseif ($It.Errors -gt 0) { $n.ForeColor = $IanitorTheme.Bad }
    return $n
}

function Build-LgTree {
    $tree.BeginUpdate()
    $tree.Nodes.Clear()
    $gs = @($script:LgGroups); if ($script:LgOpened) { $gs = @($script:LgOpened) + $gs }
    foreach ($g in $gs) {
        $n = New-LgNode $g
        [void]$tree.Nodes.Add($n); $n.Expand()
        foreach ($c in $n.Nodes) { if ($c.Tag.Kind -eq 'group') { $c.Collapse() } }
    }
    $tree.EndUpdate()
    $s = Find-LgStick
    $where = 'no IanitorPE stick found'; if ($s) { $where = "$s\ianitorpe\logs" }
    $foot.Text = ('Nothing here changes a log; only "Clear customer files" deletes, after you type DELETE. Ianitor''s own logs: ' + $where +
                  '. Hover over an error code in the text to read what it means.')
    $btnClear.Enabled = [bool]$s
}

function Find-LgItemByPath([string]$Path) {
    $full = $Path
    try { $full = [IO.Path]::GetFullPath($Path) } catch { }
    foreach ($it in (Get-LgAllItems)) { if ($it.Path -eq $full) { return $it } }
    if ($script:LgOpened) { foreach ($it in $script:LgOpened.Items) { if ($it.Path -eq $full) { return $it } } }
    return $null
}

function Update-LgList {
    $keep = $null; if ($script:LgCur -and $script:LgCur.Kind -ne 'group') { $keep = $script:LgCur.Path }
    $cTitle.Text = 'Looking for logs ...'; $cAbout.Text = ''; $cMeta.Text = ''; $cVerdict.Text = ''; $cCodes.Text = ''; $cLine.Text = ''
    Set-LgTools 'group' $false; Update-LgCard
    [System.Windows.Forms.Application]::DoEvents()
    $script:LgGroups = @(Find-LgAll)
    Build-LgTree
    $pick = $null
    if ($keep) { $pick = Find-LgItemByPath $keep }
    if (-not $pick) {
        foreach ($g in $script:LgGroups) { if ($g.Items.Count) { $pick = $g.Items[0]; break } }
    }
    if ($pick -and $pick.Node) { $tree.SelectedNode = $pick.Node }
    elseif ($tree.Nodes.Count) { $tree.SelectedNode = $tree.Nodes[0] }
}

function Save-LgPng([string]$File) {
    # the window as it is on screen (a RichTextBox draws nothing into DrawToBitmap)
    for ($i = 0; $i -lt 5; $i++) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 120 }
    $b = $form.Bounds
    $bmp = New-Object System.Drawing.Bitmap($b.Width, $b.Height)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $done = $false
    try {
        # PrintWindow asks the window itself to paint (the screen may be locked, and a RichTextBox draws nothing into
        # DrawToBitmap). Test only: this needs Add-Type, which the PE may not have.
        Add-Type -Namespace IanitorLg -Name Pw -MemberDefinition '[DllImport("user32.dll")] public static extern bool PrintWindow(System.IntPtr hwnd, System.IntPtr hdc, uint flags);'
        $hdc = $g.GetHdc()
        try { $done = [IanitorLg.Pw]::PrintWindow($form.Handle, $hdc, 2) } finally { $g.ReleaseHdc($hdc) }
    } catch { }
    if (-not $done) { $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $b.Width, $b.Height))) }
    $g.Dispose()
    $bmp.Save($File, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
}

$form.Add_Resize({ Update-LgLayout })
$card.Add_Resize({ Update-LgCard })

# an error in the window is logged and shown in a bar at its foot, never in .NET's own box (IanitorCommon.ps1)
Register-IanitorErrorCatch -Tool 'logs' -Form $form -RenderPng $RenderPng

$form.Add_Shown({
    try { $split.SplitterDistance = 400 } catch { }
    Update-LgLayout
    [System.Windows.Forms.Application]::DoEvents()
    if ($TestMode) { $script:LgMode = $TestMode }
    $script:LgGroups = @(Find-LgAll)
    $pick = $null
    if ($Open) {
        $pick = Find-LgItemByPath $Open
        if (-not $pick -and (Test-Path -LiteralPath $Open)) { $pick = Add-LgOpened $Open }
    }
    Build-LgTree
    if (-not $pick) { foreach ($g in $script:LgGroups) { if ($g.Items.Count) { $pick = $g.Items[0]; break } } }
    if ($pick -and $pick.Node) { $tree.SelectedNode = $pick.Node } elseif ($tree.Nodes.Count) { $tree.SelectedNode = $tree.Nodes[0] }
    if ($Open -and -not (Find-LgItemByPath $Open)) { Set-LgLine ('Could not find the log ' + $Open + '.') 'warn' }
    if ($TestBundle) {
        $all = Get-LgAllItems
        $n = Save-LgBundle @($all | Where-Object { $_.Default }) $TestBundle $null
        Set-LgLine ('Bundle saved: ' + (Get-LgCount $n 'file') + ' in ' + $TestBundle + ', with 00-summary.txt on top.') 'good'
    }
    if ($TestNext) { Move-LgError 1 }
    if ($TestClear -and $TestStick) { Invoke-LgClear (Get-LgCustomerFiles) }   # test only: no confirm, fake stick only
    if ($RenderPng) { Save-LgPng $RenderPng; $form.Close() }
})

if ($RenderPng) { $form.ShowInTaskbar = $false; $form.TopMost = $true; $form.StartPosition = 'Manual'; $form.Location = New-Object System.Drawing.Point(40, 40) }
if ($TestWidth -gt 0) { $form.Width = $TestWidth }   # test: render at the VM's narrower width
[void]$form.ShowDialog()
if ($RenderPng) { "wrote $RenderPng" }
