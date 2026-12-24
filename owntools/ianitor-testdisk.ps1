<#
  ianitor-testdisk.ps1 - TestDisk-I: TestDisk in an Ianitor window. Find lost partitions and write them back, and
  mend a broken boot sector. Decisions (Erlend, 4 Dec 2026): skin first, B or C later (ROADMAP.md in the study
  folder); 1390B the two guided jobs, the rest behind "Open the full TestDisk"; 1391A one window, steps top to bottom,
  the boot sector mend as a button on its find; 1392A a confirm box with the table now and after, where the backup
  goes, Write / Cancel; 1393A SMART first ("Copy it first" / "Search anyway"); 1394A on GPT our own mend from NTFS's
  backup boot sector, on MBR TestDisk's; 1395B the full TestDisk in a console in Ianitor colours, Consolas, larger;
  1396B tests on image files here plus one VM round; 1397A the GPL source follows Effigi's 1310/1317; 1398A the tile
  is still called TestDisk, with a small raised amber "i" where we draw the name, "TestDisk-I" in plain text.

  - The engine is TestDisk from our build (upstream git 02941e1, 1460A), unchanged, driven by IanitorTestDisk.ps1 (scripted /cmd mode, its log read back).
  - Before anything is written the disk's partition table is saved with IanitorPartBackup.ps1 (to the stick's
    \ianitorpe\partbackups); "Put the old table back" restores it. A disk that had no table has nothing to put back.
  - The stick itself, the running Ianitor and its source disk are never offered. Outside the PE only image files.
  - Disk suite part 3 (4 Dec 2026): the disks are the shared cards and list (1421A, IanitorDiskCard.ps1); opened with
    -Disk N [-DiskKey K] [-From tool] the hand-off is the shared check (1500 1501: Resolve-IanitorHandOff, "Change
    disk..." 1425A); the search writes an in-use note for the TestDisk process that reads the disk (1503), a table or
    boot-sector write a writing note and is refused on a disk another tool is working on (1426A); "Copy it first" opens
    Effigi with the disk and -From testdisk (1427A 1508); the window closes cleanly on Effigi's close request (1508);
    sizes and refusal words are the shared ones (1506 1507).

  Modes:
    ianitor-testdisk.ps1                   the window (-Disk <n> [-DiskKey <k>] [-From <tool>] [-FromPid <pid>]: that disk
                                           chosen at the start, the others folded behind "Change disk...")
    Test only (never a real disk):
    -Images <json>        patients whose "disk" is an image file: [{Number, Model, Bus, Media, Serial, Health,
                          ReadUnc, Wear, Image, Size}]
    -RenderPng <png> [-RenderState <state>] [-RenderPatient N] [-TestWidth W] [-TestHeight H]   draw one state, exit
    -RenderAll <folder>   every state to <folder>\testdisk-<state>.png in ONE process (needs -Images)
    -AutoJob write|mend|mendmft|rebuildbs|copyfiles   (with -Images -RenderPng) runs the real TestDisk through the window and writes
                          <png>.json with what happened
    -TestDisk <exe> -WorkDir <dir>

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1, IanitorCommon.ps1, IanitorHealth.ps1, IanitorWipe.ps1,
  IanitorPartBackup.ps1 and IanitorTestDisk.ps1. ASCII only.
#>
[CmdletBinding()]
param(
    [int]$Disk = -1,
    [string]$Images,
    [string]$RenderPng,
    [ValidateSet('list', 'smartwarn', 'searching', 'found', 'files', 'confirm', 'written', 'healthy', 'bootbad', 'nothing', 'auto', 'handoff')]
    [string]$RenderState = 'list',
    [string]$RenderAll,
    [int]$RenderPatient = -1,
    [int]$TestWidth = 0,
    [int]$TestHeight = 0,
    [ValidateSet('', 'write', 'mend', 'mendmft', 'rebuildbs', 'copyfiles')]
    [string]$AutoJob = '',
    [string]$TestDisk,
    [string]$WorkDir,
    # 1501: the -Disk's key from the sender (Get-IanitorDiskKeyArg); another disk under that number is refused
    [string]$DiskKey = '',
    # 1427A 1508: the tool that sent the disk here (and its process, passed by Start-IanitorDiskTool)
    [ValidateSet('', 'disk-general', 'effigi', 'footgun', 'fakecheck', 'unformat', 'testdisk')]
    [string]$From = '',
    [int]$FromPid = 0,
    # test only (with -Images): a search starts at once, so a test can ask the window to close while it runs
    [switch]$AutoSearch
)
if (($AutoJob -or $RenderAll -or $AutoSearch) -and -not $Images) { throw '-AutoJob, -AutoSearch and -RenderAll are for tests: they need -Images.' }
if ($AutoJob -and -not $RenderPng) { throw '-AutoJob needs -RenderPng.' }

$ErrorActionPreference = 'Stop'
$script:TdShared = $PSScriptRoot
if (-not (Test-Path (Join-Path $script:TdShared 'IanitorTheme.ps1'))) { $script:TdShared = Join-Path (Split-Path -Parent $PSScriptRoot) 'owntools' }
. (Join-Path $script:TdShared 'IanitorTheme.ps1')
. (Join-Path $script:TdShared 'IanitorCommon.ps1')
. (Join-Path $script:TdShared 'IanitorDiskShared.ps1')   # 1421A 1426A 1427A: the disk suite's shared logic
. (Join-Path $script:TdShared 'IanitorDiskCard.ps1')     # 1421A 1425A: the shared disk card and list
$hl = Join-Path $script:TdShared 'IanitorHealth.ps1'; if (Test-Path -LiteralPath $hl) { . $hl }
. (Join-Path $script:TdShared 'IanitorPartBackup.ps1')
. (Join-Path $script:TdShared 'IanitorTestDisk.ps1')
$ef = Join-Path $script:TdShared 'IanitorEffigi.ps1'; if (Test-Path -LiteralPath $ef) { try { . $ef } catch { } }   # 1563A: the every-byte copies Effigi made
$wipeLib = Join-Path $PSScriptRoot 'IanitorWipe.ps1'
if (-not (Test-Path -LiteralPath $wipeLib)) { $wipeLib = Join-Path (Split-Path -Parent $PSScriptRoot) 'footgun\IanitorWipe.ps1' }
. $wipeLib

$script:Test = [bool]$Images
if ($Images) { $Images = (Resolve-Path -LiteralPath $Images).Path }
$script:IsPe = Test-FgIsPe
if (-not $WorkDir) { $WorkDir = $(if ($script:IsPe) { Join-Path $env:SystemRoot 'Temp\ianitor-testdisk' } else { Join-Path ([System.IO.Path]::GetTempPath()) 'ianitor-testdisk' }) }
$script:Work = $WorkDir
if (-not (Test-Path -LiteralPath $script:Work)) { [void](New-Item -ItemType Directory -Path $script:Work -Force) }
$script:Inv = [System.Globalization.CultureInfo]::InvariantCulture
$script:Exe = Get-TdExe $TestDisk
$script:Title = 'TestDisk-I'

# an error inside the window must never raise .NET's own error box (Erlend 4 Dec: a SolidBrush box on the host; the
# Virus scan pattern of 1 Dec): it is written to the log and shown in the window's note line, and the window goes on.
# The mode must be set before the first control exists. The handler is added just before the window opens.
try { [System.Windows.Forms.Application]::SetUnhandledExceptionMode([System.Windows.Forms.UnhandledExceptionMode]::CatchException) } catch { }
$script:ErrorLog = ''
function Get-TdErrorLog {
    # <stick>\ianitorpe\logs\ianitor-testdisk-<time>.txt (67A); tests and no stick: the work folder
    if ($script:ErrorLog) { return $script:ErrorLog }
    $dir = $script:Work
    if (-not $script:Test) { $s = Get-TdStick; if ($s) { $dir = Join-Path ($s + '\') 'ianitorpe\logs' } }
    try { if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) } } catch { $dir = $script:Work }
    $script:ErrorLog = Join-Path $dir ('ianitor-testdisk-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt')
    return $script:ErrorLog
}
function Write-TdError($Err, [string]$Where) {
    $ex = $Err; if ($Err -is [System.Management.Automation.ErrorRecord]) { $ex = $Err.Exception }
    $msg = 'Unexpected error'; if ($Where) { $msg += ' (' + $Where + ')' }; $msg += ': ' + $ex.Message
    # an error in a paint comes back with every repaint: the same one within 2 s is neither logged nor shown again
    $now = Get-Date
    if ($script:TdLastErr -and $script:TdLastErr.Msg -eq $msg -and ($now - $script:TdLastErr.At).TotalSeconds -lt 2) { $script:TdLastErr.At = $now; return }
    $script:TdLastErr = @{ Msg = $msg; At = $now }
    $log = ''
    try {
        $log = Get-TdErrorLog
        $txt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ' ' + $msg + "`r`n" + $ex.ToString() + "`r`n"
        if ($Err -is [System.Management.Automation.ErrorRecord]) { $txt += $Err.ScriptStackTrace + "`r`n" }
        [System.IO.File]::AppendAllText($log, $txt + "`r`n")
    } catch { }
    try { [Console]::Error.WriteLine($msg) } catch { }
    try {
        $script:Td.Note = $msg + '. You can keep working.' + $(if ($log) { ' The details are in ' + $log + '.' } else { '' })
        $script:Td.NoteBad = $true
        Show-TdView
    } catch { }
}

# ---------------------------------------------------------------------------
# Small helpers
# ---------------------------------------------------------------------------

# 1506: sizes only through Format-IanitorDiskSize (binary units, a dot on every PC); the tool's own Format-TdSize is gone

function Get-TdStick { $s = $null; try { $s = Find-IanitorStick } catch { }; return $s }

function Get-TdPartText($P, [int]$Sector) {
    # 'NTFS  496 MB  "NEWVOL"  from 16 MB'
    $t = $(if ($P.Fs) { $P.Fs } else { $P.Type })
    $t += ('  ' + (Format-IanitorDiskSize ([double]$P.Size * $Sector)))
    if ($P.Label) { $t += ('  "' + $P.Label + '"') }
    $t += ('  from ' + (Format-IanitorDiskSize ([double]$P.Start * $Sector)))
    return $t
}

# ---------------------------------------------------------------------------
# Patients (as Recover formatted disk)
# ---------------------------------------------------------------------------

$script:TdExtra = New-Object System.Collections.Generic.List[object]   # image files added with "Open an image file"

function New-TdImagePatient([string]$Path, [int]$Number, [string]$Model, [string]$Bus = 'Image', [string]$Media = '', [string]$Serial = '', [string]$Health = '', $ReadUnc = $null, $Wear = $null) {
    $len = [int64](Get-Item -LiteralPath $Path).Length
    return [pscustomobject]@{ Number = $Number; Model = $Model; Size = $len; Bus = $Bus; Media = $Media; Serial = $Serial
        Source = $Path; Kind = 'image'; Refuse = @(); Health = $Health; ReadUnc = $ReadUnc; Wear = $Wear; CountersOk = ($null -ne $ReadUnc)
        DiskId = $null; Parts = @(); Sector = 512; Card = $null }
}

function Convert-TdRefuse([string]$Text) {
    # 1507: Viper's refusal sentences (made for wiping) as the shared words; 'IanitorPE stick' stays the one name
    if ($Text -match 'IanitorPE stick') { return (Get-IanitorWhy -Reason stick) }
    if ($Text -match 'started from this disk') { return (Get-IanitorWhy -Reason source) }
    if ($Text -match 'running Ianitor') { return (Get-IanitorWhy -Reason running) }
    if ($Text -match 'No media|no card or disk') { return (Get-IanitorWhy -Reason nomedia) }
    return ($Text -replace ', so Viper cannot tell', ', so this tool cannot tell')
}

function Add-TdCard($P, $Ids = @{}, $Disk = $null) {
    # 1421A 1500: the disk as the shared card, the hand-off check and the in-use notes see it (Number, Model, Size, Serial,
    # Bus, Media, UniqueId, Style, DiskGuid, Signature, SectorSize, Partitions). A real image file has no disk number to
    # note or pass on; its card says what it is.
    $size = [int64]$P.Size; if ($P.PSObject.Properties['ShowSize']) { $size = [int64]$P.ShowSize }
    $di = $null; if ($Ids -and $Ids.ContainsKey([int]$P.Number)) { $di = $Ids[[int]$P.Number] }
    $c = [pscustomobject]@{ Number = [int]$P.Number; Model = [string]$P.Model; Size = $size; Serial = [string]$P.Serial; Bus = [string]$P.Bus
        Media = [string]$P.Media; UniqueId = $(if ($Disk) { [string]$Disk.UniqueId } else { '' }); Style = $(if ($di) { [string]$di.Style } else { '' })
        DiskGuid = $(if ($di) { [string]$di.Guid } else { '' }); Signature = $(if ($di) { $di.Signature } else { $null })
        SectorSize = $(if ([int]$P.Sector -gt 0) { [int]$P.Sector } else { 512 }); Partitions = @($P.Parts)
        TableNote = $(if ($P.Kind -eq 'image' -and -not $script:Test) { 'image file' } else { '' }) }
    Add-Member -InputObject $P -NotePropertyName Card -NotePropertyValue $c -Force
}

function Get-TdPatients {
    $out = New-Object System.Collections.Generic.List[object]
    if ($script:Test) {
        $entries = Get-Content -LiteralPath $Images -Raw | ConvertFrom-Json
        foreach ($e in $entries) {
            $p = New-TdImagePatient -Path ([string]$e.Image) -Number ([int]$e.Number) -Model ([string]$e.Model) -Bus ([string]$e.Bus) -Media ([string]$e.Media) -Serial ([string]$e.Serial) -Health ([string]$e.Health) -ReadUnc $e.ReadUnc -Wear $e.Wear
            if ($e.Size) { Add-Member -InputObject $p -NotePropertyName ShowSize -NotePropertyValue ([int64]$e.Size) }
            # a test picture can name the stick / running / source disk by "Refuse" ('stick', 'source', 'running', 'nomedia')
            if ($e.Refuse) { $p.Refuse = @(@($e.Refuse) | ForEach-Object { $w = Get-IanitorWhy -Reason ([string]$_); if ($w) { $w } else { [string]$_ } }) }
            Add-TdCard $p
            $out.Add($p)
        }
    } else {
        $health = @{}
        if (Get-Command Get-HealthModel -ErrorAction SilentlyContinue) { try { foreach ($h in @(Get-HealthModel)) { $health[[string]$h.Number] = $h } } catch { } }
        $ids = @{}; if (Get-Command Get-IanitorDiskIds -ErrorAction SilentlyContinue) { $ids = Get-IanitorDiskIds }
        $sec = @{}; try { foreach ($d in @(Get-Disk -ErrorAction Stop)) { $sec[[int]$d.Number] = [int]$d.LogicalSectorSize } } catch { }
        foreach ($d in @(Get-FgDisks -NoProbe -NoHive)) {
            # Viper's refusals are for wiping; here only the stick, the running Ianitor and its source disk are refused
            $ref = @(@($d.Refuse) | Where-Object { $_ -match 'IanitorPE stick|running Ianitor|started from this disk|could not be read|No media' } | ForEach-Object { Convert-TdRefuse ([string]$_) })
            if (-not $script:IsPe) { $ref += 'Outside IanitorPE only image files can be used here: use "Open an image file".' }
            $h = $health[[string]$d.Number]
            $ss = 512; if ($sec[[int]$d.Number] -gt 0) { $ss = $sec[[int]$d.Number] }
            $pp = [pscustomobject]@{ Number = [int]$d.Number; Model = [string]$d.Model; Size = [int64]$d.Size; Bus = [string]$d.Bus
                Media = [string]$d.Media; Serial = [string]$d.Serial; Source = ('\\.\PhysicalDrive' + [int]$d.Number); Kind = 'disk'
                Refuse = $ref; Health = $(if ($h) { [string]$h.Health } else { '' }); ReadUnc = $(if ($h) { $h.ReadUnc } else { $null })
                Wear = $(if ($h) { $h.Wear } else { $null }); CountersOk = $(if ($h) { [bool]$h.CountersOk } else { $false })
                DiskId = $ids[[int]$d.Number]; Parts = @($d.Partitions); Sector = $ss; Card = $null }
            Add-TdCard $pp $ids $d
            $out.Add($pp)
        }
    }
    foreach ($x in $script:TdExtra) { $out.Add($x) }
    return $out.ToArray()
}

function Get-TdShowSize($P) { if ($P.PSObject.Properties['ShowSize']) { return [int64]$P.ShowSize }; return [int64]$P.Size }

function Get-TdPatientLine($P) {
    if ($P.Kind -eq 'image' -and -not $script:Test) { return ('Image ' + [System.IO.Path]::GetFileName($P.Source) + '  ' + (Format-IanitorDiskSize ([double]$P.Size))) }
    if ($P.Kind -eq 'image') { return ('Disk ' + $P.Number + '  "' + $P.Model + '"  ' + (Format-IanitorDiskSize ([double](Get-TdShowSize $P))) + '  ' + $P.Bus) }
    return (Format-IanitorDiskLine -Number $P.Number -Model $P.Model -SizeText (Format-IanitorDiskSize ([double]$P.Size)) -Bus $P.Bus -Id $P.DiskId -Partitions $P.Parts -Serial ([string]$P.Serial))
}

function Get-TdHealth($P) {
    # 1393A, as Recover formatted disk (811B): plain words from SMART. Level ok | warn | unknown | image
    $lines = @()
    if ($P.Health -and $P.Health -notin @('Healthy', 'OK')) { $lines += ('Windows reports this disk''s health as "' + $P.Health + '".') }
    if ($null -ne $P.ReadUnc -and [int]$P.ReadUnc -gt 0) { $lines += ([string]$P.ReadUnc + ' read errors the disk could not correct (SMART).') }
    if ($null -ne $P.Wear -and [int]$P.Wear -ge 90) { $lines += ([string]$P.Wear + ' % of its life is used (SMART).') }
    if ($lines.Count) { return @{ Level = 'warn'; Lines = $lines } }
    if ($P.Kind -eq 'image' -and -not $P.Health) { return @{ Level = 'image'; Lines = @('An image file: searching it cannot harm a disk.') } }
    if (-not $P.Health) { return @{ Level = 'unknown'; Lines = @('Its health (SMART) could not be read. A deeper search reads the whole disk once.') } }
    $t = 'Health (SMART): no warning signs.'; if (-not $P.CountersOk) { $t = 'Health: Windows says healthy (the detailed SMART counters could not be read).' }
    return @{ Level = 'ok'; Lines = @($t) }
}

function Get-TdDev($P) { return (Get-TdDevice -Kind $P.Kind -Number $P.Number -Source $P.Source) }

function Get-TdTableGuess($P) {
    # what kind of table the disk has or had: 'gpt' | 'mbr' | '' (no trace). A GPT header in sector 1 or the last
    # sector, or an MBR with a GPT-protective entry, is GPT; an MBR with entries is MBR.
    $s = $null
    try {
        $s = Open-PbStream -Target $P.Source
        $ss = [int]$P.Sector; if ($ss -le 0) { $ss = 512 }
        $b0 = Read-TdSector $s 0 $ss; $b1 = Read-TdSector $s 1 $ss
        $lastLba = [int64]([int64]$P.Size / $ss) - 1
        $bl = $null; if ($lastLba -gt 1) { try { $bl = Read-TdSector $s $lastLba $ss } catch { } }
        if ([System.Text.Encoding]::ASCII.GetString($b1, 0, 8) -eq 'EFI PART') { return 'gpt' }
        if ($bl -and [System.Text.Encoding]::ASCII.GetString($bl, 0, 8) -eq 'EFI PART') { return 'gpt' }
        if ($b0[510] -eq 0x55 -and $b0[511] -eq 0xAA) {
            $any = $false
            for ($i = 0; $i -lt 4; $i++) { $t = $b0[446 + 16 * $i + 4]; if ($t -eq 0xEE) { return 'gpt' }; if ($t -ne 0) { $any = $true } }
            if ($any) { return 'mbr' }
        }
        return ''
    } catch { return '' } finally { if ($s) { $s.Close() } }
}

# ---------------------------------------------------------------------------
# Icons (16-unit grid; an icon beside every section and button)
# ---------------------------------------------------------------------------

$script:TdIcons = @{}
function New-TdIcon {
    param([string]$Kind, [int]$Size = 16, $Color = $null)
    if ($null -eq $Color) { $Color = $IanitorTheme.Amber }
    $key = $Kind + ':' + $Size + ':' + $Color.ToArgb()
    if ($script:TdIcons.ContainsKey($key)) { return $script:TdIcons[$key] }
    $bmp = New-Object System.Drawing.Bitmap($Size, $Size); $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $k = $Size / 16.0
    $pen = New-Object System.Drawing.Pen($Color, [float][Math]::Max(1.2, 1.4 * $k)); $pen.LineJoin = 'Round'
    $br = New-Object System.Drawing.SolidBrush($Color)
    function P([double]$v) { return [float]($v * $k) }
    function Poly([double[]]$xy) { $pts = for ($i = 0; $i -lt $xy.Length; $i += 2) { New-Object System.Drawing.PointF((P $xy[$i]), (P $xy[$i + 1])) }; return ,([System.Drawing.PointF[]]$pts) }
    switch ($Kind) {
        'disk' { $g.DrawRectangle($pen, (P 1.5), (P 3.5), (P 13), (P 9)); $g.DrawLine($pen, (P 1.5), (P 9.5), (P 14.5), (P 9.5)); $g.FillEllipse($br, (P 11), (P 10.4), (P 1.8), (P 1.8)) }
        'image' { $g.DrawPolygon($pen, (Poly @(3, 1.5, 10, 1.5, 13, 4.5, 13, 14.5, 3, 14.5))); $g.DrawEllipse($pen, (P 5.5), (P 7), (P 5), (P 5)) }
        'part' { $g.DrawRectangle($pen, (P 1.5), (P 4.5), (P 13), (P 7)); $g.DrawLine($pen, (P 6), (P 4.5), (P 6), (P 11.5)); $g.FillRectangle($br, (P 1.5), (P 4.5), (P 4.5), (P 7)) }
        'heart' { $g.DrawPolygon($pen, (Poly @(8, 14, 2, 8, 2, 4.5, 4.5, 2.5, 8, 5, 11.5, 2.5, 14, 4.5, 14, 8))) }
        'search' { $g.DrawEllipse($pen, (P 2), (P 2), (P 8.5), (P 8.5)); $g.DrawLine($pen, (P 9.5), (P 9.5), (P 14), (P 14)) }
        'deeper' { $g.DrawEllipse($pen, (P 2), (P 2), (P 8.5), (P 8.5)); $g.DrawLine($pen, (P 9.5), (P 9.5), (P 14), (P 14)); $g.DrawLine($pen, (P 6.25), (P 4), (P 6.25), (P 8.5)); $g.DrawLine($pen, (P 4), (P 6.25), (P 8.5), (P 6.25)) }
        'folder' { $g.DrawPolygon($pen, (Poly @(1.5, 3.5, 6, 3.5, 7.5, 5, 14.5, 5, 14.5, 13.5, 1.5, 13.5))) }
        'file' { $g.DrawPolygon($pen, (Poly @(3.5, 1.5, 9.5, 1.5, 12.5, 4.5, 12.5, 14.5, 3.5, 14.5))); $g.DrawLine($pen, (P 5.5), (P 8), (P 10.5), (P 8)); $g.DrawLine($pen, (P 5.5), (P 11), (P 10.5), (P 11)) }
        'write' { $g.DrawLine($pen, (P 3), (P 13), (P 12), (P 4)); $g.DrawLine($pen, (P 10.5), (P 2.5), (P 13.5), (P 5.5)); $g.DrawLine($pen, (P 2), (P 14), (P 5), (P 13.5)) }
        'undo' { $g.DrawArc($pen, (P 3), (P 4), (P 11), (P 9), 180, 220); $g.DrawLine($pen, (P 3), (P 8.5), (P 3), (P 4)); $g.DrawLine($pen, (P 3), (P 8.5), (P 7), (P 8.5)) }
        'mend' { $g.DrawLine($pen, (P 3), (P 13), (P 9), (P 7)); $g.DrawEllipse($pen, (P 8), (P 2), (P 6), (P 6)); $g.DrawLine($pen, (P 11), (P 2), (P 11), (P 5)) }
        'copy' { $g.DrawRectangle($pen, (P 1.5), (P 4.5), (P 9), (P 10)); $g.DrawLines($pen, (Poly @(5, 4.5, 5, 1.5, 14.5, 1.5, 14.5, 11.5, 10.5, 11.5))) }
        'console' { $g.DrawRectangle($pen, (P 1.5), (P 2.5), (P 13), (P 11)); $g.DrawLines($pen, (Poly @(4, 6, 6.5, 8, 4, 10))); $g.DrawLine($pen, (P 8), (P 10.5), (P 12), (P 10.5)) }
        'ok' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 4.5), (P 8.5), (P 7), (P 11)); $g.DrawLine($pen, (P 7), (P 11), (P 11.5), (P 5)) }
        'bad' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 5), (P 5), (P 11), (P 11)); $g.DrawLine($pen, (P 11), (P 5), (P 5), (P 11)) }
        'warn' { $g.DrawPolygon($pen, (Poly @(8, 1.5, 15, 14.5, 1, 14.5))); $g.DrawLine($pen, (P 8), (P 6), (P 8), (P 10)); $g.FillEllipse($br, (P 7.2), (P 11.4), (P 1.6), (P 1.6)) }
        'info' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 8), (P 7), (P 8), (P 12)); $g.FillEllipse($br, (P 7.2), (P 3.8), (P 1.6), (P 1.6)) }
        'refresh' { $g.DrawArc($pen, (P 2.5), (P 2.5), (P 11), (P 11), 30, 290); $g.DrawLine($pen, (P 13.5), (P 2.5), (P 13.5), (P 6.5)); $g.DrawLine($pen, (P 13.5), (P 6.5), (P 9.5), (P 6.5)) }
        'stop' { $g.FillRectangle($br, (P 3), (P 3), (P 10), (P 10)) }
        'play' { $g.FillPolygon($br, (Poly @(4, 2.5, 13, 8, 4, 13.5))) }
        'save' { $g.DrawRectangle($pen, (P 2), (P 2), (P 12), (P 12)); $g.DrawRectangle($pen, (P 5), (P 2), (P 6), (P 4)); $g.DrawRectangle($pen, (P 4.5), (P 9), (P 7), (P 5)) }
    }
    $pen.Dispose(); $br.Dispose(); $g.Dispose()
    $script:TdIcons[$key] = $bmp
    return $bmp
}

# ---------------------------------------------------------------------------
# Building blocks (as Recover formatted disk)
# ---------------------------------------------------------------------------

function Get-TdCardWidth { return [Math]::Max(420, $script:Page.Root.ClientSize.Width - 40) }

function New-TdRow {
    param([string]$Icon, [string]$Text, $Color = $null, $IconColor = $null, [switch]$Bold, [int]$Width = 0, [int]$Indent = 0)
    if ($Width -le 0) { $Width = (Get-TdCardWidth) - 28 }
    $row = New-Object System.Windows.Forms.Panel; $row.BackColor = $IanitorTheme.SlateRise
    $row.Margin = New-Object System.Windows.Forms.Padding($Indent, 2, 0, 2)
    $pic = New-Object System.Windows.Forms.PictureBox; $pic.Size = New-Object System.Drawing.Size(18, 18); $pic.Location = New-Object System.Drawing.Point(0, 1)
    if ($Icon) { if ($null -eq $IconColor) { $IconColor = $Color }; $pic.Image = New-TdIcon $Icon 16 $IconColor }
    $lab = New-IanitorLabel -Text $Text
    if ($Bold) { $lab.Font = $IanitorTheme.UiFontBold }
    if ($Color) { $lab.ForeColor = $Color }
    $w = $Width - $Indent
    $lab.MaximumSize = New-Object System.Drawing.Size(($w - 26), 0); $lab.Location = New-Object System.Drawing.Point(26, 0)
    $h = $lab.GetPreferredSize((New-Object System.Drawing.Size(($w - 26), 0))).Height
    $row.Size = New-Object System.Drawing.Size($w, [Math]::Max(20, $h + 2))
    $row.Controls.Add($pic); $row.Controls.Add($lab)
    return $row
}

function New-TdTickRow($Item, [string]$Text, [int]$Width, [bool]$Enabled = $true) {
    # 1554A: a find with a tick box ("write this one")
    $row = New-Object System.Windows.Forms.Panel; $row.BackColor = $IanitorTheme.SlateRise
    $row.Margin = New-Object System.Windows.Forms.Padding(0, 2, 0, 2)
    $cb = New-Object System.Windows.Forms.CheckBox
    $cb.Text = $Text; $cb.AutoSize = $false; $cb.Size = New-Object System.Drawing.Size($Width, 22); $cb.Location = New-Object System.Drawing.Point(0, 0)
    $cb.FlatStyle = 'Flat'; $cb.BackColor = $IanitorTheme.SlateRise; $cb.ForeColor = $IanitorTheme.WhiteWarm; $cb.Font = $IanitorTheme.UiFontBold
    $cb.Checked = (Test-TdTicked $Item); $cb.Enabled = $Enabled; $cb.Tag = $Item.Key
    $cb.Add_CheckedChanged({ param($s, $e)
        if ([bool]$script:Td.Ticks[[string]$s.Tag] -ne $s.Checked) { $script:Td.Ticks[[string]$s.Tag] = $s.Checked; Show-TdView } })
    $row.Size = New-Object System.Drawing.Size($Width, 24); $row.Controls.Add($cb)
    return $row
}

function Get-TdFileKey($Fi, [string]$Store) { if ($Store -eq 'DelTicks') { return ([string]$Fi.Ino + '|' + [string]$Fi.Name) }; return [string]$Fi.Name }

function New-TdFileTick($Fi, [string]$Store, [int]$Width, [bool]$Enabled = $true) {
    # 1557B: a file or folder of a listing with a tick box ("copy this one"); the ticks live in $script:Td.<Store>
    $row = New-Object System.Windows.Forms.Panel; $row.BackColor = $IanitorTheme.SlateRise
    $row.Margin = New-Object System.Windows.Forms.Padding(26, 1, 0, 1)
    $cb = New-Object System.Windows.Forms.CheckBox
    $txt = $Fi.Name + $(if ($Fi.Dir) { '   (folder)' } else { '   ' + (Format-IanitorDiskSize ([double]$Fi.Size)) })
    $cb.Text = $txt; $cb.AutoSize = $false; $cb.Size = New-Object System.Drawing.Size($Width, 22); $cb.Location = New-Object System.Drawing.Point(0, 0)
    $cb.FlatStyle = 'Flat'; $cb.BackColor = $IanitorTheme.SlateRise; $cb.ForeColor = $(if ($Fi.Dir) { $IanitorTheme.Amber } else { $IanitorTheme.WhiteWarm })
    $k = Get-TdFileKey $Fi $Store
    if ($null -eq $script:Td[$Store]) { $script:Td[$Store] = @{} }
    $cb.Checked = [bool]$script:Td[$Store][$k]; $cb.Enabled = $Enabled; $cb.Tag = ($Store + '|' + $k)
    $cb.Add_CheckedChanged({ param($s, $e)
        $i = ([string]$s.Tag).IndexOf('|'); $st = ([string]$s.Tag).Substring(0, $i); $kk = ([string]$s.Tag).Substring($i + 1)
        if ([bool]$script:Td[$st][$kk] -ne $s.Checked) { $script:Td[$st][$kk] = $s.Checked; Show-TdView } })
    $row.Size = New-Object System.Drawing.Size(($Width + 26), 24); $row.Controls.Add($cb)
    return $row
}

function New-TdButton {
    param([string]$Text, [string]$Icon, $IconColor = $null, [int]$Height = 32)
    $w = [System.Windows.Forms.TextRenderer]::MeasureText($Text, $IanitorTheme.UiFont).Width + 52
    $b = New-IanitorButton -Text $Text -Width $w -Height $Height
    if ($Icon) { $b.Image = New-TdIcon $Icon 16 $IconColor; $b.ImageAlign = 'MiddleLeft'; $b.TextImageRelation = 'ImageBeforeText' }
    $b.Padding = New-Object System.Windows.Forms.Padding(6, 0, 6, 0)
    $b.Margin = New-Object System.Windows.Forms.Padding(0, 4, 8, 4)
    return $b
}

function New-TdButtonRow([int]$Indent = 0) {
    $f = New-Object System.Windows.Forms.FlowLayoutPanel
    $f.FlowDirection = 'LeftToRight'; $f.WrapContents = $true; $f.AutoSize = $true; $f.AutoSizeMode = 'GrowAndShrink'
    $f.BackColor = $IanitorTheme.SlateRise; $f.Margin = New-Object System.Windows.Forms.Padding($Indent, 2, 0, 2)
    $f.MaximumSize = New-Object System.Drawing.Size(((Get-TdCardWidth) - 28 - $Indent), 0)
    return $f
}

function New-TdCard {
    param([string]$Title, [string]$Icon, [switch]$Off)
    $c = New-Object System.Windows.Forms.FlowLayoutPanel
    $c.FlowDirection = 'TopDown'; $c.WrapContents = $false; $c.AutoSize = $true; $c.AutoSizeMode = 'GrowAndShrink'
    $c.BackColor = $IanitorTheme.SlateRise; $c.Padding = New-Object System.Windows.Forms.Padding(14, 8, 12, 10)
    $c.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 10)
    $c.MinimumSize = New-Object System.Drawing.Size((Get-TdCardWidth), 0)
    $c.Tag = $(if ($Off) { $IanitorTheme.Line } else { $IanitorTheme.Amber })
    $c.Add_Paint({ param($s, $e) $b = New-Object System.Drawing.SolidBrush($s.Tag); $e.Graphics.FillRectangle($b, 0, 0, 3, $s.Height); $b.Dispose() })
    $tc = $(if ($Off) { $IanitorTheme.TextDim } else { $IanitorTheme.WhiteWarm }); $ic = $(if ($Off) { $IanitorTheme.TextDim } else { $IanitorTheme.Amber })
    $c.Controls.Add((New-TdRow -Icon $Icon -Text $Title -Bold -Color $tc -IconColor $ic))
    return $c
}

function New-TdBar([int]$Pct, [int]$W) {
    $bw = [Math]::Min(560, $W - 26)
    $pb = New-Object System.Windows.Forms.Panel; $pb.Size = New-Object System.Drawing.Size($bw, 12); $pb.BackColor = $IanitorTheme.SlateDark
    $pb.Margin = New-Object System.Windows.Forms.Padding(26, 6, 0, 4)
    $fb = New-Object System.Windows.Forms.Panel; $fb.BackColor = $IanitorTheme.Amber; $fb.Location = New-Object System.Drawing.Point(0, 0)
    $fb.Size = New-Object System.Drawing.Size([int]($bw * [Math]::Max(0, [Math]::Min(100, $Pct)) / 100), 12); $pb.Controls.Add($fb)
    return $pb
}

# ---------------------------------------------------------------------------
# State
# ---------------------------------------------------------------------------

$script:Td = @{ Patients = @(); Cur = $null; Step = 'idle'; Job = $null; Table = 'gpt'; TableGuess = ''; SmartOk = $false
                Result = $null; Kind = ''; Seconds = 0; Files = $null; FilesFor = ''; Backup = $null; Done = $null; Note = ''; NoteBad = $false
                WentOffline = $false; Pending = $null; Boot = @{}
                # 1554A: a tick per find (Ticks: key -> bool), worked out once per search result (TickFor)
                TickFor = $null; TickPlan = @(); Ticks = @{}
                # 1500 1501: what the hand-off came to (read once, at the first look); 1425A: the list folded on that disk
                Hand = $null; ReadOnce = $false; Folded = $false; EffigiProc = $null; Args = '' }

# ---------------------------------------------------------------------------
# In use (1426A 1503): the search READS the disk (a note, no refusal), a write changes it (a writing note; refused when
# another tool works on the disk). The notes go with the TestDisk process that does the work.
# ---------------------------------------------------------------------------

function Get-TdNoteDisk($P) {
    # the disk to note and to ask about; $null for a real image file (no disk number)
    if (-not $P -or ($P.Kind -eq 'image' -and -not $script:Test)) { return $null }
    return $P.Card
}

function Get-TdInUse($P, [bool]$ForWriting) {
    # other tools' notes on this disk -> @{ Text; Wipe }. Our own (this process, our TestDisk run) are not "another tool"
    $r = @{ Text = ''; Wipe = $false }
    $d = Get-TdNoteDisk $P; if (-not $d) { return $r }
    try {
        $mine = @([int]$PID); if ($script:Td.Job -and $script:Td.Job.Proc) { try { $mine += [int]$script:Td.Job.Proc.Id } catch { } }
        $notes = @(Get-IanitorDiskInUse -Disk $d | Where-Object { $mine -notcontains [int]$_.Pid })
        if ($notes.Count) { $r.Text = [string](Get-IanitorInUseText -Disk $d -ForWriting $ForWriting -Notes $notes -ReadWord 'search'); $r.Wipe = (Test-IanitorInUseWipe $notes) }
    } catch { }
    return $r
}

function Get-TdWriteBusy($P) {
    # '' = free to write; else the line that says it is not, and by what (1426A)
    $iu = Get-TdInUse $P $true
    if (-not $iu.Text) { return '' }
    return (Get-IanitorRefusalLine -Number ([int]$P.Number) -Doing 'change' -Why $iu.Text)
}

function Set-TdRunNote([string]$Job) {
    # the note for the TestDisk process that was just started (it goes when that process ends)
    $p = $script:Td.Cur; $d = Get-TdNoteDisk $p; $j = $script:Td.Job
    if (-not $d -or -not $j -or -not $j.Proc) { return }
    $writes = ($Job -in @('write', 'writedeep', 'mendmbr', 'bsfix'))
    $doing = $(if ($Job -eq 'mendmbr') { 'mending a boot sector on this disk' } elseif ($Job -eq 'bsfix') { 'rebuilding a boot sector on this disk' } elseif ($writes) { Get-IanitorDoingText 'writetable' } else { Get-IanitorDoingText 'search' })
    try { [void](Set-IanitorDiskInUse -Tool 'testdisk' -Doing $doing -Writes $writes -Disk $d -ProcessId ([int]$j.Proc.Id)) } catch { }
}

function Clear-TdRunNote($J) {
    $p = $script:Td.Cur; $d = Get-TdNoteDisk $p
    if (-not $d -or -not $J -or -not $J.Proc) { return }
    try { Clear-IanitorDiskInUse -Tool 'testdisk' -Number ([int]$d.Number) -ProcessId ([int]$J.Proc.Id) } catch { }
}

function Invoke-TdDiskWork($Patient, [string]$What, [scriptblock]$Block) {
    # synchronous work in this process (our own boot-sector mend, putting the old table back): the writing note around it.
    # (The block sees its caller's variables, so no parameter here is called $P, $cur, $ss or $save.)
    $nd = Get-TdNoteDisk $Patient
    if (-not $nd) { return (& $Block) }
    return (Invoke-IanitorDiskWork -Tool 'testdisk' -Disk $nd -Doing $What -Writes $true -ScriptBlock $Block)
}

function Get-TdAnswer([string]$Text, [string]$Buttons = 'YesNo', [string]$Icon = 'Question') {
    # a question box; in a test run (-Images) $env:IANITOR_TEST_CLOSEANSWERS ('No,Yes': taken in order) answers it, so
    # no box stays open on the desktop
    if ($script:Test -and $env:IANITOR_TEST_CLOSEANSWERS) {
        $l = @($env:IANITOR_TEST_CLOSEANSWERS -split ','); $a = $l[0]
        $env:IANITOR_TEST_CLOSEANSWERS = ($l | Select-Object -Skip 1) -join ','
        if ($a) { return $a }
    }
    return [string][System.Windows.Forms.MessageBox]::Show($Text, $script:Title, $Buttons, $Icon)
}

function Get-TdWhy($P) {
    # why this disk cannot be used ('' = it can): the first reason, in the shared words (1507)
    if (-not $P) { return '' }
    return [string](@(@($P.Refuse) | Where-Object { $_ }) + @(''))[0]
}

function Reset-TdPatient {
    $script:Td.Step = 'idle'; $script:Td.Job = $null; $script:Td.SmartOk = $false; $script:Td.Result = $null; $script:Td.Kind = ''
    $script:Td.Files = $null; $script:Td.FilesFor = ''; $script:Td.Backup = $null; $script:Td.Done = $null; $script:Td.Note = ''
    $script:Td.NoteBad = $false; $script:Td.Pending = $null; $script:Td.Boot = @{}
    $script:Td.Deleted = $null; $script:Td.DeletedFor = ''; $script:Td.FileTicks = @{}; $script:Td.DelTicks = @{}
    $p = $script:Td.Cur
    $script:Td.TableGuess = ''; $script:Td.Table = 'gpt'
    if ($p -and -not @($p.Refuse).Count) {
        $g = Get-TdTableGuess $p
        $script:Td.TableGuess = $g; if ($g) { $script:Td.Table = $g }
    }
}

function Get-TdPatientByNumber([int]$Number) { return @($script:Td.Patients | Where-Object { [int]$_.Number -eq $Number })[0] }

function Update-TdPatients {
    $was = $script:Td.Cur
    $first = -not $script:Td.ReadOnce; $script:Td.ReadOnce = $true
    $old = [System.Windows.Forms.Cursor]::Current; [System.Windows.Forms.Cursor]::Current = [System.Windows.Forms.Cursors]::WaitCursor
    $err = ''
    try { $script:Td.Patients = @(Get-TdPatients) } catch { $script:Td.Patients = @(); $err = ('Could not list the disks: ' + $_.Exception.Message) }
    finally { [System.Windows.Forms.Cursor]::Current = $old }
    $script:Td.Cur = $null
    $notes = @()
    if ($first -and $Disk -ge 0) {
        # 1500 1501: the one shared rule. A refused or changed disk is NEVER chosen: the list stays folded on its greyed
        # card with the reason, and the line says why. Missing: all disks, a red line, nothing chosen.
        $h = Resolve-IanitorHandOff -Disks @($script:Td.Patients | ForEach-Object { $_.Card }) -Number $Disk -DiskKey $DiskKey -From $From -Doing 'search' `
            -Why { param($d) Get-TdWhy (Get-TdPatientByNumber ([int]$d.Number)) }
        $script:Td.Hand = $h; $script:Td.Folded = [bool]$h.Fold
        if ($h.Chosen) { $script:Td.Cur = Get-TdPatientByNumber ([int]$h.Chosen.Number) }
    } elseif ($was) {
        # "Look again": kept only when it is still the same disk (the shared key) and still allowed; else a note
        $d = @($script:Td.Patients | Where-Object { $_.Source -eq $was.Source })[0]
        if (-not $d) { $notes += ('Disk ' + $was.Number + ' is not here any more. Choose the disk again.') }
        elseif ($d.Kind -eq 'disk' -and (Get-IanitorDiskKey $d.Card) -ne (Get-IanitorDiskKey $was.Card)) { $notes += ('Disk ' + $d.Number + ' is another disk now (a disk was plugged in or out). Choose the disk again.') }
        elseif (Get-TdWhy $d) { $notes += (Get-IanitorRefusalLine -Number ([int]$d.Number) -Doing 'search' -Why (Get-TdWhy $d)) }
        else { $script:Td.Cur = $d }
    }
    Reset-TdPatient
    if ($notes.Count) { $script:Td.Note = ($notes -join ' '); $script:Td.NoteBad = $true }
    if ($err) { $script:Td.Note = $err; $script:Td.NoteBad = $true }
}

function Select-TdCard($T) {
    # a click on a usable disk card (the shared list): that disk is the one to work on
    if (-not $T -or (Get-TdBusy)) { return }
    $p = Get-TdPatientByNumber ([int](Get-IanitorDiskProp $T.Disk 'Number'))
    if (-not $p -or (Get-TdWhy $p)) { return }
    if ($script:Td.NoteBad) { $script:Td.Note = ''; $script:Td.NoteBad = $false }   # a "choose again" line is answered by choosing
    $script:Td.Cur = $p; $script:Td.Folded = $true; Reset-TdPatient; Show-TdView
}

function Get-TdBusy { return ($script:Td.Step -ne 'idle') }

function Get-TdSearchGate {
    # '' when a search may start, else why not
    $p = $script:Td.Cur
    if (-not $p -or @($p.Refuse).Count) { return 'TestDisk-I does not change this disk.' }
    if (-not $script:Exe) { return 'TestDisk is not on this stick (X:\Program Files\TestDisk). Make the stick again with the builder.' }
    if ((Get-TdDev $p) -eq '') { return 'TestDisk cannot reach this disk (disk numbers above 25).' }
    $h = Get-TdHealth $p
    if ($h.Level -eq 'warn' -and -not $script:Td.SmartOk) { return 'Choose "Copy it first" or "Search anyway" in step 1.' }
    return ''
}

function Get-TdMissing {
    # the proposed partitions that are not in the current table
    $r = $script:Td.Result; if (-not $r) { return @() }
    return @(@($r.Proposed) | Where-Object { $pp = $_; -not @(@($r.Current) | Where-Object { $_.Start -eq $pp.Start -and $_.Size -eq $pp.Size }).Count })
}

function Get-TdTickItems {
    # 1554A: Get-TdTickPlan's entries for the current result; the user's ticks live in $script:Td.Ticks
    $r = $script:Td.Result; if (-not $r) { return @() }
    if (-not [object]::ReferenceEquals($script:Td.TickFor, $r)) {
        $script:Td.TickPlan = @(Get-TdTickPlan -Result $r); $script:Td.Ticks = @{}
        foreach ($it in $script:Td.TickPlan) { $script:Td.Ticks[$it.Key] = $it.Tick }
        $script:Td.TickFor = $r
    }
    return @($script:Td.TickPlan)
}
function Test-TdTicked($Item) { return [bool]$script:Td.Ticks[$Item.Key] }
function Get-TdTickedMissing { return @(Get-TdTickItems | Where-Object { -not $_.InTable -and (Test-TdTicked $_) }) }
function Get-TdPlanned {
    # the partitions the table would hold after the write: the ones in it now, and the ticked finds
    return @(Get-TdTickItems | Where-Object { $_.InTable -or (Test-TdTicked $_) } | ForEach-Object { $_.Part })
}

function Get-TdDropped {
    # partitions in the current table that the proposed table would no longer hold
    $r = $script:Td.Result; if (-not $r) { return @() }
    $pl = @(Get-TdPlanned)
    return @(@($r.Current) | Where-Object { $cc = $_; -not @($pl | Where-Object { $_.Start -eq $cc.Start -and $_.Size -eq $cc.Size }).Count })
}

function Get-TdCurrentNo($P) {
    # the partition's number in the current table (TestDisk's "advanced,<n>"), or 0
    $r = $script:Td.Result; if (-not $r) { return 0 }
    $c = @(@($r.Current) | Where-Object { $_.Start -eq $P.Start -and $_.Size -eq $P.Size })
    if ($c.Count -and $c[0].No -gt 0) { return [int]$c[0].No }
    return 0
}

function Get-TdBootState($P) {
    # cached read-only check of a find's NTFS boot sector
    $k = [string]$P.Start + '/' + $P.Size
    if (-not $script:Td.Boot.ContainsKey($k)) {
        $ss = [int]$script:Td.Cur.Sector; if ($ss -le 0) { $ss = 512 }
        $script:Td.Boot[$k] = Get-TdNtfsBootState -Target $script:Td.Cur.Source -Start $P.Start -Length $P.Size -Sector $ss
    }
    return $script:Td.Boot[$k]
}

# ---------------------------------------------------------------------------
# Jobs
# ---------------------------------------------------------------------------

function Start-TdRun([string]$Job, [int]$Part = 1, [int[]]$Drop = @(), [string]$CopyDest = '', [string[]]$CopyPaths = @()) {
    $p = $script:Td.Cur
    $script:Td.Job = Start-TdJob -Exe $script:Exe -Device (Get-TdDev $p) -Job $Job -WorkRoot $script:Work -Table $script:Td.Table -Part $Part -Drop $Drop -CopyDest $CopyDest -CopyPaths $CopyPaths
    $script:Td.Step = $Job
    Set-TdRunNote $Job   # 1503: the note goes with the TestDisk process that reads (or writes) the disk
    $script:Timer.Start()
}

function Start-TdSearch([switch]$Deeper) {
    $why = Get-TdSearchGate
    if ($why) { $script:Td.Note = $why; $script:Td.NoteBad = $true; Show-TdView; return }
    $script:Td.Note = ''; $script:Td.Files = $null; $script:Td.FilesFor = ''; $script:Td.Done = $null; $script:Td.Boot = @{}
    $script:Td.Deleted = $null; $script:Td.DeletedFor = ''; $script:Td.FileTicks = @{}; $script:Td.DelTicks = @{}
    Start-TdRun $(if ($Deeper) { 'deeper' } else { 'quick' })
    Show-TdView
}

function Start-TdFiles($P) {
    # Show files: the first find before writing (TestDisk's scripted mode lists only that one), or a partition of the
    # current table by its number
    $no = Get-TdCurrentNo $P
    $script:Td.FilesFor = [string]$P.Start + '/' + $P.Size; $script:Td.Files = $null
    $script:Td.FileTicks = @{}; $script:Td.Deleted = $null; $script:Td.DeletedFor = ''; $script:Td.DelTicks = @{}
    if ($no -gt 0) { Start-TdRun 'partlist' $no } else { Start-TdRun $(if ($script:Td.Kind -eq 'deeper') { 'listdeep' } else { 'list' }) }
    Show-TdView
}

function Start-TdDeleted($P) {
    # 1557B: the deleted files of a partition of the current table (NTFS: TestDisk's undelete list; FAT and others: the
    # listing marks them). Nothing is written.
    $no = Get-TdCurrentNo $P
    if ($no -le 0 -or -not $script:Exe -or (Get-TdBusy)) { return }
    $script:Td.Note = ''; $script:Td.NoteBad = $false
    $script:Td.Deleted = $null; $script:Td.DeletedFor = [string]$P.Start + '/' + $P.Size; $script:Td.DelTicks = @{}
    $script:Td.Pending = [pscustomobject]@{ Part = $P }
    Start-TdRun $(if ($P.Fs -eq 'NTFS') { 'deleted' } else { 'deletedls' }) $no
    Show-TdView
}

function Get-TdCopyDest {
    # 1557B: the folder the copy goes to: the user picks it (tests: IANITOR_TEST_COPYDEST). Never on the disk being read.
    $cur = $script:Td.Cur
    if ($script:Test -or $script:Auto) { $d = [string]$env:IANITOR_TEST_COPYDEST }
    else { $d = [string](Select-IanitorFolder -Owner $form -Title 'Where should the files be copied?' -Note 'Pick a folder on another disk or on the stick, not on the disk being read. New folder makes one.' -NoX) }
    if (-not $d) { return '' }
    if ($cur.Kind -eq 'disk') {
        $dn = Get-TdDiskOfFolder -Folder $d
        if ($null -ne $dn -and [int]$dn -lt 0) { $script:Td.Note = 'Nothing was copied: could not tell which disk that folder is on. Pick a folder on a drive with a letter, on another disk or on the stick.'; $script:Td.NoteBad = $true; return '' }
        if ($null -ne $dn -and $dn -eq [int]$cur.Number) { $script:Td.Note = 'Nothing was copied: that folder is on the disk being read. Pick a folder on another disk or on the stick.'; $script:Td.NoteBad = $true; return '' }
    }
    return $d
}

function Start-TdCopy($P, [switch]$Deleted) {
    # 1557B: copy the ticked files (or ticked deleted files) to a folder; the disk read is not written
    if (Get-TdBusy) { return }
    $no = Get-TdCurrentNo $P
    $ntfsDel = ($Deleted -and $P.Fs -eq 'NTFS')
    if ($Deleted) {
        $sel = @(@($script:Td.Deleted) | Where-Object { $script:Td.DelTicks[(Get-TdFileKey $_ 'DelTicks')] })
        $paths = @($sel | ForEach-Object { if ($ntfsDel) { [string]$_.Ino } else { '/' + $_.Name } })
    } else {
        $sel = @(@($script:Td.Files) | Where-Object { $script:Td.FileTicks[(Get-TdFileKey $_ 'FileTicks')] })
        $paths = @($sel | ForEach-Object { '/' + $_.Name })
    }
    if (-not $sel.Count) { return }
    $dest = Get-TdCopyDest
    if (-not $dest) { Show-TdView; return }
    $script:Td.Note = ''; $script:Td.NoteBad = $false
    $job = $(if ($ntfsDel) { 'copydel' } elseif ($no -gt 0) { 'copypart' } elseif ($script:Td.Kind -eq 'deeper') { 'copydeep' } else { 'copyfirst' })
    $script:Td.Pending = [pscustomobject]@{ Dest = $dest; Count = $sel.Count; Deleted = [bool]$Deleted }
    Start-TdRun $job $no @() $dest $paths
    Show-TdView
}

function Get-TdCopyOffer {
    # 1563A: the exact copy of the chosen disk that is present now, or $null (tests: IANITOR_TEST_COPIESROOT names the folder)
    $p = $script:Td.Cur
    if (-not $p -or (Get-TdWhy $p)) { return $null }
    $root = $(if ($script:Test) { [string]$env:IANITOR_TEST_COPIESROOT } else { Get-EffigiCopiesRoot })
    if (-not $root) { return $null }
    try { return (Get-TdExactCopy -Patient $p -Others $script:Td.Patients -Root $root) } catch { return $null }
}

function Switch-TdToCopy($Offer) {
    # 1563A: the chosen disk becomes the copy (a disk, or an image file when the copy was made to one)
    if (-not $Offer -or (Get-TdBusy)) { return }
    try {
        if ($Offer.IsImage) {
            $x = New-TdImagePatient -Path ([string]$Offer.Target) -Number (100 + $script:TdExtra.Count) -Model ([System.IO.Path]::GetFileName([string]$Offer.Target))
            Add-TdCard $x; $script:TdExtra.Add($x); $script:Td.Patients = @($script:Td.Patients) + @($x); $script:Td.Cur = $x
        } else { $script:Td.Cur = $Offer.Target }
        $script:Td.Folded = $true; Reset-TdPatient
        $script:Td.Note = ('Searching the copy now (' + $Offer.Where + '); the original is not read again.'); $script:Td.NoteBad = $false
    } catch { $script:Td.Note = ('The copy could not be chosen: ' + $_.Exception.Message + '.'); $script:Td.NoteBad = $true }
    Show-TdView
}

function Get-TdBackupDir([switch]$AnyDisk) {
    # where the table backups go: the stick's \ianitorpe\partbackups; tests: under the work folder; no stick: a folder
    # the user picks (never X:, never on the disk being changed). -AnyDisk: for the full TestDisk, which can change any disk
    if ($script:Test) { return (Join-Path $script:Work 'partbackups') }
    $s = Get-TdStick
    if ($s) { return (Get-IanitorPartBackupDir -StickRoot ($s + '\')) }
    # checked each time: the folder picked for one disk can be on the disk that is chosen next
    if ($script:BackupDir -and -not (Get-TdBackupDirWhy $script:BackupDir)) { return $script:BackupDir }
    $script:BackupDir = ''
    while ($true) {
        $note = $(if ($AnyDisk) { 'No IanitorPE stick found. Pick a folder on a disk that you will not change in the full TestDisk.' } else { 'No IanitorPE stick found. Pick a folder on a disk that is not the one being changed.' })
        $p = [string](Select-IanitorFolder -Owner $form -Title 'Where should the partition-table backup go?' -Note $note -NoX)
        if (-not $p) { return '' }
        $why = Get-TdBackupDirWhy $p
        if (-not $why) { $script:BackupDir = $p; return $p }
        [void][System.Windows.Forms.MessageBox]::Show($why, $script:Title, 'OK', 'Warning')
    }
}

function Get-TdBackupDirWhy([string]$Folder) {
    # '' = a backup can go to this folder; else why not: a backup on the disk being changed can be lost with it
    $cur = $script:Td.Cur
    if (-not $cur -or $cur.Kind -ne 'disk') { return '' }
    $dn = Get-TdDiskOfFolder -Folder $Folder
    if ($null -eq $dn) { return '' }   # a network folder
    if ([int]$dn -lt 0) { return 'The program cannot tell which disk that folder is on. Pick a folder on a drive with a letter, on another disk.' }
    if ([int]$dn -eq [int]$cur.Number) { return 'That folder is on the disk being changed. Pick a folder on another disk.' }
    return ''
}

function Get-TdBackupLine {
    if ($script:Test) { return ('The table on the disk now is saved first, to ' + (Join-Path $script:Work 'partbackups') + '.') }
    $s = Get-TdStick
    if ($s) { return ('The table on the disk now is saved first, to ' + (Get-IanitorPartBackupDir -StickRoot ($s + '\')) + '.') }
    return 'The table on the disk now is saved first, to a folder you pick (no IanitorPE stick found).'
}

function Invoke-TdBackup([string]$Reason) {
    # @{ Go; Backup } - the table saved, or the user chose to go on without
    $dir = Get-TdBackupDir
    $msg = ''
    if (-not $dir) { $msg = 'no folder was chosen for it' }
    else {
        try { if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null } } catch { }
        $p = $script:Td.Cur
        $sg = Join-Path $PSScriptRoot 'effigi\sgdisk64.exe'; if (-not (Test-Path -LiteralPath $sg)) { $sg = '' }
        if ($p.Kind -eq 'image') { $r = Backup-IanitorPartTable -Path $p.Source -OutDir $dir -Reason $Reason -Sgdisk $sg -SectorSize ([int]$p.Sector) }
        else { $r = Backup-IanitorPartTable -DiskNumber $p.Number -OutDir $dir -Reason $Reason -Sgdisk $sg }
        if ($r.Ok) {
            $can = $false
            try { $chk = Test-IanitorPartBackup -Folder $r.Folder; $can = (@($chk.Info.Restore).Count -gt 0) } catch { }
            return @{ Go = $true; Backup = [pscustomobject]@{ Folder = $r.Folder; CanRestore = $can } }
        }
        $msg = (([string]$r.Message) -replace '^Partition table NOT saved:\s*', '').TrimEnd('.')
    }
    if ($script:Auto) { return @{ Go = $false; Backup = $null } }
    $a = [System.Windows.Forms.MessageBox]::Show(('The partition table could not be saved first (' + $msg + '). Without a saved copy, you cannot put the old table back if the write goes wrong. Continue without a backup?'), $script:Title, 'YesNo', 'Warning', 'Button2')
    if ($a -eq 'Yes') { return @{ Go = $true; Backup = $null } }
    return @{ Go = $false; Backup = $null }
}

function Start-TdWrite {
    $p = $script:Td.Cur; $r = $script:Td.Result
    if (-not $r -or -not @(Get-TdTickedMissing).Count) { return }
    # 1554A: two ticked partitions that overlap cannot both be in the table; a find left out must be one TestDisk can drop
    $ov = Get-TdOverlap @(Get-TdPlanned)
    if ($ov) { $script:Td.Note = ('Nothing was written: ' + $ov + ' overlap, so both cannot be in the table. Untick one of them.'); $script:Td.NoteBad = $true; Show-TdView; return }
    $left = @(Get-TdTickItems | Where-Object { -not $_.InTable -and -not (Test-TdTicked $_) })
    if (@($left | Where-Object { $_.DropNo -le 0 }).Count) { $script:Td.Note = 'Nothing was written: this TestDisk cannot leave a find out of the table. Tick every find, or use the full TestDisk.'; $script:Td.NoteBad = $true; Show-TdView; return }
    $dropNos = @($left | ForEach-Object { [int]$_.DropNo })
    # 1426A: a disk another tool is working on is not written (and the line says which tool)
    $busy = Get-TdWriteBusy $p
    if ($busy) { $script:Td.Note = ('Nothing was written. ' + $busy); $script:Td.NoteBad = $true; Show-TdView; return }
    if (-not $script:Auto) { if (-not (Show-TdConfirm)) { return } }
    $b = Invoke-TdBackup 'TestDisk-I: before writing the partition table'
    if (-not $b.Go) { $script:Td.Note = 'Nothing was written.'; $script:Td.NoteBad = $false; Show-TdView; return }
    $busy = Get-TdWriteBusy $p   # right before writing: the confirm and the backup took time
    if ($busy) { $script:Td.Note = ('Nothing was written. ' + $busy); $script:Td.NoteBad = $true; Show-TdView; return }
    $script:Td.Backup = $b.Backup
    $script:Td.Pending = [pscustomobject]@{ Proposed = @(Get-TdPlanned); Kind = $script:Td.Kind }
    try { $script:Td.WentOffline = $(if ($p.Kind -eq 'disk') { Enter-TdWrite $p.Number } else { $false }) }
    catch { $script:Td.Note = ('Nothing was written: ' + $_.Exception.Message); $script:Td.NoteBad = $true; Show-TdView; return }
    Start-TdRun $(if ($script:Td.Kind -eq 'deeper') { 'writedeep' } else { 'write' }) 1 $dropNos
    Show-TdView
}

function Start-TdMend($P) {
    $cur = $script:Td.Cur
    $ss = [int]$cur.Sector; if ($ss -le 0) { $ss = 512 }
    $name = $(if ($P.Label) { '"' + $P.Label + '"' } else { 'at ' + (Format-IanitorDiskSize ([double]$P.Start * $ss)) })
    $busy = Get-TdWriteBusy $cur
    if ($busy) { $script:Td.Note = ('Nothing was written. ' + $busy); $script:Td.NoteBad = $true; Show-TdView; return }
    $dir = Get-TdBackupDir
    if (-not $dir) { $script:Td.Note = 'Nothing was written: no folder was chosen for the saved sectors.'; $script:Td.NoteBad = $true; Show-TdView; return }
    $save = Join-Path $dir 'bootsectors'
    if (-not $script:Auto) {
        $a = [System.Windows.Forms.MessageBox]::Show(('Mend the boot sector of the NTFS partition ' + $name + ' on ' + (Get-TdPatientLine $cur) + '? NTFS keeps a backup copy of it in the last sector of the partition. That copy overwrites the broken boot sector. The broken one is saved first, as a file in ' + $save + '. No button here puts it back. The files on the partition are not changed.'), $script:Title, 'OKCancel', 'Question', 'Button2')
        if ($a -ne 'OK') { return }
    }
    if ($script:Td.Table -eq 'gpt' -or (Get-TdCurrentNo $P) -eq 0) {
        # 1394A: our own step (GPT; and any disk where TestDisk cannot reach the partition by number)
        $old = [System.Windows.Forms.Cursor]::Current; [System.Windows.Forms.Cursor]::Current = [System.Windows.Forms.Cursors]::WaitCursor
        try { $x = Invoke-TdDiskWork $cur 'mending a boot sector on this disk' { Repair-TdNtfsBoot -Target $cur.Source -Start $P.Start -Length $P.Size -Sector $ss -SaveDir $save -DiskNumber $(if ($cur.Kind -eq 'disk') { $cur.Number } else { -1 }) } }
        finally { [System.Windows.Forms.Cursor]::Current = $old }
        $script:Td.Boot = @{}
        $script:Td.Done = [pscustomobject]@{ Ok = [bool]$x.Ok; Text = [string]$x.Message; What = 'mend' }
        if ($x.Ok) { Start-TdRun 'quick' } else { Show-TdView }
        Show-TdView; return
    }
    # MBR: TestDisk's own boot menu (tested: advanced,<n>,boot,noconfirm,backupntfs)
    $saved = Join-Path $save ('bootsector-' + $P.Start + '-before-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.bin')
    try {
        New-Item -ItemType Directory -Force -Path $save | Out-Null
        $s = Open-PbStream -Target $cur.Source
        try { $before = Read-TdSector $s $P.Start $ss } finally { $s.Close() }
        [System.IO.File]::WriteAllBytes($saved, $before)
    } catch { $script:Td.Note = ('Nothing was written: the old boot sector could not be saved first (' + $_.Exception.Message + ').'); $script:Td.NoteBad = $true; Show-TdView; return }
    try { $script:Td.WentOffline = $(if ($cur.Kind -eq 'disk') { Enter-TdWrite $cur.Number } else { $false }) }
    catch { $script:Td.Note = ('Nothing was written: ' + $_.Exception.Message); $script:Td.NoteBad = $true; Show-TdView; return }
    $script:Td.Pending = [pscustomobject]@{ Mend = $P; Save = $saved }
    Start-TdRun 'mendmbr' (Get-TdCurrentNo $P)
    Show-TdView
}

function Test-TdMaybeNtfs($Q) {
    # a find or table entry whose boot sector is worth checking: NTFS, found by its backup boot sector, or a data partition
    # whose file system TestDisk could not tell (both boot sectors gone: GPT shows only "MS Data")
    if ($Q.Fs -eq 'NTFS' -or $Q.BackupBoot) { return $true }
    return [bool](-not $Q.Fs -and [string]$Q.Type -match 'MS Data|NTFS|Basic data')
}

function Has-TdPart($Parts, $P) { return [bool](@(@($Parts) | Where-Object { $_.Start -eq $P.Start -and $_.Size -eq $P.Size }).Count) }
function Get-TdBsKey($P) { return ('bs:' + [string]$P.Start + '/' + $P.Size) }
function Get-TdBsPlanCached($P) { $k = Get-TdBsKey $P; if ($script:Td.Boot.ContainsKey($k)) { return $script:Td.Boot[$k] }; return $null }
function Clear-TdBsPlan($P) { $k = Get-TdBsKey $P; if ($script:Td.Boot.ContainsKey($k)) { $script:Td.Boot.Remove($k) } }

function Start-TdBsRebuild($P) {
    # 1556A: TestDisk works out a new boot sector and lists the files with it; nothing is written (the plan is kept when
    # the run ends). The search of the partition for the MFT shows its progress and can be stopped.
    $no = Get-TdCurrentNo $P
    if ($no -le 0 -or -not $script:Exe) { $script:Td.Note = 'Nothing was written: TestDisk can only rebuild the boot sector of a partition that is in the partition table.'; $script:Td.NoteBad = $true; Show-TdView; return }
    if (Get-TdBusy) { return }
    $script:Td.Note = ''; $script:Td.NoteBad = $false
    Clear-TdBsPlan $P
    $script:Td.Pending = [pscustomobject]@{ Bs = $P }
    Start-TdRun 'bsdry' $no
    Show-TdView
}

function Start-TdBsWrite($P) {
    # 1556A: write what the dry run showed: the table saved first, the old boot sectors saved, the disk offline, then read back
    $cur = $script:Td.Cur
    $plan = Get-TdBsPlanCached $P
    if (-not $plan -or -not $plan.CanWrite) { return }
    $ss = [int]$cur.Sector; if ($ss -le 0) { $ss = 512 }
    $name = $(if ($P.Label) { '"' + $P.Label + '"' } else { 'at ' + (Format-IanitorDiskSize ([double]$P.Start * $ss)) })
    $no = Get-TdCurrentNo $P
    if ($no -le 0 -or -not $script:Exe) { $script:Td.Note = 'Nothing was written: the partition is not in the partition table.'; $script:Td.NoteBad = $true; Show-TdView; return }
    $busy = Get-TdWriteBusy $cur
    if ($busy) { $script:Td.Note = ('Nothing was written. ' + $busy); $script:Td.NoteBad = $true; Show-TdView; return }
    $dir = Get-TdBackupDir
    if (-not $dir) { $script:Td.Note = 'Nothing was written: no folder was chosen for the saved sectors.'; $script:Td.NoteBad = $true; Show-TdView; return }
    $save = Join-Path $dir 'bootsectors'
    if (-not $script:Auto) {
        $a = [System.Windows.Forms.MessageBox]::Show(($plan.Text + "`r`n`r`nWrite this boot sector and its backup copy to the partition " + $name + ' on ' + (Get-TdPatientLine $cur) + '? The partition table is saved first. The old boot sectors are saved as files in ' + $save + '. No button here puts them back. The disk goes offline during the write, and is checked after it.'), $script:Title, 'OKCancel', 'Question', 'Button2')
        if ($a -ne 'OK') { return }
    }
    $b = Invoke-TdBackup 'TestDisk-I: before rebuilding a boot sector'
    if (-not $b.Go) { $script:Td.Note = 'Nothing was written.'; $script:Td.NoteBad = $false; Show-TdView; return }
    $busy = Get-TdWriteBusy $cur
    if ($busy) { $script:Td.Note = ('Nothing was written. ' + $busy); $script:Td.NoteBad = $true; Show-TdView; return }
    $script:Td.Backup = $b.Backup
    try {
        [void](Save-TdBootSectors -Target $cur.Source -Start $P.Start -Length $P.Size -Sector $ss -SaveDir $save)
        $script:Td.WentOffline = $(if ($cur.Kind -eq 'disk') { Enter-TdWrite $cur.Number } else { $false })
    } catch { $script:Td.Note = ('Nothing was written: ' + $_.Exception.Message); $script:Td.NoteBad = $true; Show-TdView; return }
    $script:Td.Note = ''; $script:Td.NoteBad = $false
    $script:Td.Pending = [pscustomobject]@{ Bs = $P; Save = $save; Plan = $plan }
    Start-TdRun 'bsfix' $no
    Show-TdView
}

function Get-TdMftCached($P) {
    # 1553A: cached read-only look at a sound NTFS partition's MFT and its mirror (cleared with the boot cache)
    $k = 'mft:' + [string]$P.Start + '/' + $P.Size
    if (-not $script:Td.Boot.ContainsKey($k)) {
        $ss = [int]$script:Td.Cur.Sector; if ($ss -le 0) { $ss = 512 }
        $script:Td.Boot[$k] = Get-TdMftState -Target $script:Td.Cur.Source -Start $P.Start -Length $P.Size -Sector $ss
    }
    return $script:Td.Boot[$k]
}

function Start-TdMftMend($P) {
    # 1553A: dry run, then what it would copy and which copy it trusts, then the confirm; the table saved first
    $cur = $script:Td.Cur
    try {
        $ss = [int]$cur.Sector; if ($ss -le 0) { $ss = 512 }
        $name = $(if ($P.Label) { '"' + $P.Label + '"' } else { 'at ' + (Format-IanitorDiskSize ([double]$P.Start * $ss)) })
        $busy = Get-TdWriteBusy $cur
        if ($busy) { $script:Td.Note = ('Nothing was written. ' + $busy); $script:Td.NoteBad = $true; Show-TdView; return }
        $no = Get-TdCurrentNo $P
        if ($no -le 0 -or -not $script:Exe) { $script:Td.Note = 'Nothing was written: TestDisk can only mend the MFT of a partition that is in the partition table.'; $script:Td.NoteBad = $true; Show-TdView; return }
        $dir = Get-TdBackupDir
        if (-not $dir) { $script:Td.Note = 'Nothing was written: no folder was chosen for the saved copies.'; $script:Td.NoteBad = $true; Show-TdView; return }
        $save = Join-Path $dir 'mft'
        $tbl = $script:Td.Table
        $old = [System.Windows.Forms.Cursor]::Current; [System.Windows.Forms.Cursor]::Current = [System.Windows.Forms.Cursors]::WaitCursor
        try { $plan = Get-TdMftPlan -Exe $script:Exe -Device (Get-TdDev $cur) -WorkRoot $script:Work -Table $tbl -Part $no }
        finally { [System.Windows.Forms.Cursor]::Current = $old }
        if (-not $plan.CanFix) { $script:Td.Note = $plan.Text; $script:Td.NoteBad = $true; $script:Td.Boot = @{}; Show-TdView; return }
        if (-not $script:Auto) {
            $a = [System.Windows.Forms.MessageBox]::Show(($plan.Text + "`r`n`r`nMend the MFT of the NTFS partition " + $name + ' on ' + (Get-TdPatientLine $cur) + '? The partition table is saved first. Both MFT areas are saved as files in ' + $save + '. No button here puts them back. The disk goes offline during the write, and is checked after it.'), $script:Title, 'OKCancel', 'Question', 'Button2')
            if ($a -ne 'OK') { return }
        }
        $b = Invoke-TdBackup 'TestDisk-I: before mending the MFT'
        if (-not $b.Go) { $script:Td.Note = 'Nothing was written.'; $script:Td.NoteBad = $false; Show-TdView; return }
        $busy = Get-TdWriteBusy $cur
        if ($busy) { $script:Td.Note = ('Nothing was written. ' + $busy); $script:Td.NoteBad = $true; Show-TdView; return }
        $script:Td.Backup = $b.Backup
        $old = [System.Windows.Forms.Cursor]::Current; [System.Windows.Forms.Cursor]::Current = [System.Windows.Forms.Cursors]::WaitCursor
        try {
            $x = Invoke-TdDiskWork $cur 'mending the MFT on this disk' { Repair-TdMft -Exe $script:Exe -Device (Get-TdDev $cur) -WorkRoot $script:Work -Table $tbl -Part $no -Target $cur.Source -Start $P.Start -Length $P.Size -Sector $ss -Plan $plan -SaveDir $save -DiskNumber $(if ($cur.Kind -eq 'disk') { $cur.Number } else { -1 }) }
        } finally { [System.Windows.Forms.Cursor]::Current = $old }
        $script:Td.Boot = @{}
        if ($x.Ok) { $script:Td.Done = [pscustomobject]@{ Ok = $true; Text = [string]$x.Message; What = 'mendmft' }; $script:Td.Note = ''; $script:Td.NoteBad = $false }
        else { $script:Td.Note = [string]$x.Message; $script:Td.NoteBad = $true }
    } catch {
        $script:Td.Note = ('The MFT could not be mended: ' + $_.Exception.Message + '.'); $script:Td.NoteBad = $true
    }
    Show-TdView
}

function Start-TdUndo {
    $p = $script:Td.Cur; $b = $script:Td.Backup
    if (-not $b -or -not $b.CanRestore) { return }
    $busy = Get-TdWriteBusy $p
    if ($busy) { $script:Td.Note = ('Nothing was written. ' + $busy); $script:Td.NoteBad = $true; Show-TdView; return }
    $confirmed = $false
    if (-not $script:Auto) {
        if ($p.Kind -eq 'disk' -and -not ([string]$p.Serial).Trim()) {
            # 560A: a disk with no serial: the user types its size first
            $gb = [int][Math]::Round($p.Size / 1GB)
            $t = Read-TdTyped ('This disk reports no serial number, so Ianitor cannot be sure it is the same disk. Type its size in GB (' + $gb + ') to put the old table back.') ([string]$gb)
            if (-not $t) { return }
            $confirmed = $true
        } else {
            $a = [System.Windows.Forms.MessageBox]::Show(('Put the old partition table back on ' + (Get-TdPatientLine $p) + '? The table as it is now is saved first.'), $script:Title, 'OKCancel', 'Question', 'Button2')
            if ($a -ne 'OK') { return }
        }
    }
    $old = [System.Windows.Forms.Cursor]::Current; [System.Windows.Forms.Cursor]::Current = [System.Windows.Forms.Cursors]::WaitCursor
    try {
        $x = Invoke-TdDiskWork $p (Get-IanitorDoingText 'restore') {
            if ($p.Kind -eq 'image') { Restore-IanitorPartTable -Folder $b.Folder -Path $p.Source }
            else { Restore-IanitorPartTable -Folder $b.Folder -DiskNumber $p.Number -NoSerialConfirmed:$confirmed }
        }
    } finally { [System.Windows.Forms.Cursor]::Current = $old }
    $script:Td.Done = [pscustomobject]@{ Ok = [bool]$x.Ok; Text = [string]$x.Message; What = 'undo' }
    $script:Td.Backup = $null
    if ($x.Ok) { Start-TdRun 'quick' }
    Show-TdView
}

function Stop-TdRun {
    if ($script:Td.Job) { Stop-TdJob $script:Td.Job }
}

function Stop-TdFromButton {
    # a search is asked to stop and show what it found (1555A); other runs, and a search with no status file, are stopped hard
    $j = $script:Td.Job
    if (-not $j) { return }
    if ($script:Td.Step -in @('quick', 'deeper') -and $j.PSObject.Properties['Status']) { Request-TdStop $j } else { Stop-TdJob $j }
}

function Get-TdLogProblem([string]$Path) {
    # the first lines of a TestDisk log that look like an error ('' when none)
    try {
        $l = @(Get-Content -LiteralPath $Path -ErrorAction Stop | Where-Object { $_ -match "(?i)error|failed|can't|cannot|not valid|invalid|bad " } | Select-Object -First 2)
        return (($l | ForEach-Object { $_.Trim().TrimEnd('.') + '.' }) -join ' ')
    } catch { return '' }
}

function Complete-TdRun {
    # a run has ended: read its log and move on
    $j = $script:Td.Job; $state = Test-TdJob $j
    $script:Timer.Stop()
    Clear-TdRunNote $j
    $p = $script:Td.Cur
    if ($script:Td.Step -in @('write', 'writedeep', 'mendmbr', 'bsfix') -and $p.Kind -eq 'disk') { Exit-TdWrite $p.Number $script:Td.WentOffline; $script:Td.WentOffline = $false }
    $r = Read-TdLog -Path $j.Log
    $secs = [int]((Get-Date) - $j.Started).TotalSeconds
    $step = $script:Td.Step
    $askedStop = [bool]$j.StopAsked
    $script:Td.Step = 'idle'; $script:Td.Job = $null
    $why = ''
    if ($state -eq 'timeout') { $why = 'TestDisk took too long and was stopped.' }
    elseif ($state -eq 'stopped') { $why = 'Stopped.' }
    elseif ($r.SyntaxError -or -not $r.Exited) { $why = ('TestDisk did not finish as expected (' + (($r.Errors) -join ' ') + ' Its log: ' + $j.Log + ').') }
    switch ($step) {
        { $_ -in @('quick', 'deeper') } {
            if ($why) { $script:Td.Note = $why; $script:Td.NoteBad = ($state -ne 'stopped'); break }
            $script:Td.Result = $r; $script:Td.Kind = $step; $script:Td.Seconds = $secs
            if ($askedStop) { $script:Td.Note = 'You stopped the search early. This is what TestDisk had found so far. A partition further on the disk can be missing from the list.'; $script:Td.NoteBad = $false }
        }
        { $_ -in @('list', 'listdeep', 'partlist') } {
            if ($why) { $script:Td.Note = $why; $script:Td.NoteBad = ($state -ne 'stopped'); $script:Td.FilesFor = ''; break }
            $script:Td.Files = @($r.Files)
            if (-not @($r.Files).Count) {
                # an empty answer says so, and why when TestDisk's log has a reason (never silence)
                $prob = Get-TdLogProblem $j.Log
                $script:Td.Note = $(if ($prob) { 'TestDisk listed no files: ' + $prob + ' Its log: ' + $j.Log } else { 'TestDisk listed no files. The partition is empty, or TestDisk could not read it. Its log: ' + $j.Log })
                $script:Td.NoteBad = [bool]$prob
            }
        }
        { $_ -in @('deleted', 'deletedls') } {
            # 1557B: NTFS's undelete list is all candidates; for the others the listing's X lines are the deleted ones
            $pend = $script:Td.Pending; $script:Td.Pending = $null
            if ($why) { $script:Td.Note = $why; $script:Td.NoteBad = ($state -ne 'stopped'); $script:Td.DeletedFor = ''; break }
            $dd = @(); if ($step -eq 'deleted') { $dd = @(@($r.Files) + @($r.DeletedFiles) | Where-Object { $_ -and -not $_.Dir }) } else { $dd = @($r.DeletedFiles | Where-Object { $_ }) }
            $script:Td.Deleted = @($dd)   # an empty list stays a list (not $null): "none found" is an answer
        }
        { $_ -in @('copyfirst', 'copydeep', 'copypart', 'copydel') } {
            $pend = $script:Td.Pending; $script:Td.Pending = $null
            $cl = Read-TdCopyLog -Path $j.Log
            if ($state -in @('stopped', 'timeout')) { $script:Td.Note = ($why + ' It is possible that some files were already copied to ' + $pend.Dest + '.'); $script:Td.NoteBad = $false; break }
            if ($cl.NoList -or -not $cl.Done) { $script:Td.Note = ('Nothing was copied: TestDisk did not do the copy. ' + $why + ' Its log: ' + $j.Log); $script:Td.NoteBad = $true; break }
            $bad = $cl.Failed + $cl.NotFound
            $t = 'Copied ' + $cl.Ok + ' file' + $(if ($cl.Ok -ne 1) { 's' } else { '' }) + ' to ' + $pend.Dest + '.'
            if ($bad) { $t += ' ' + $bad + ' could not be copied' + $(if ($cl.Bad.Count) { ' (' + (($cl.Bad | Select-Object -First 5) -join ', ') + ')' } else { '' }) + '. Its log: ' + $j.Log }
            if ($pend.Deleted) { $t += ' A deleted file whose space was used again comes back damaged: open the copies to check them.' }
            $script:Td.Note = $t; $script:Td.NoteBad = [bool]$bad
        }
        { $_ -in @('write', 'writedeep') } {
            $ok = ($r.Wrote -and -not $why)
            $t = $(if ($ok) { 'TestDisk wrote the table. Reading the disk again to check it.' } else { 'The table was not written. ' + $why })
            if ($ok -and $script:Td.Table -eq 'gpt') {
                # 1434A: TestDisk leaves a wiped GPT's disk GUID at zero; give it a fresh one before the read-back
                $ss = [int]$p.Sector; if ($ss -le 0) { $ss = 512 }
                $sv = $(if ($script:Td.Backup -and $script:Td.Backup.Folder) { [string]$script:Td.Backup.Folder } else { '' })
                $gx = Set-TdGptDiskGuid -Target $p.Source -Sector $ss -SaveDir $sv -DiskNumber $(if ($p.Kind -eq 'disk') { $p.Number } else { -1 })
                $script:Td.GuidNote = $(if ($gx.Changed -or -not $gx.Ok) { [string]$gx.Message } else { '' })
            } else { $script:Td.GuidNote = '' }
            $script:Td.Done = [pscustomobject]@{ Ok = $ok; Text = $t; What = 'write'; Checked = $false }
            if ($ok) { Start-TdRun 'quick'; $script:Td.Step = 'verify' }
        }
        'verify' {
            $pend = $script:Td.Pending; $script:Td.Pending = $null
            if ($why) { $script:Td.Done = [pscustomobject]@{ Ok = $false; Text = ('TestDisk wrote the table, but the disk could not be read again to check it. ' + $why); What = 'write'; Checked = $false }; break }
            $script:Td.Result = $r; $script:Td.Kind = 'quick'; $script:Td.Seconds = $secs
            $miss = @(@($pend.Proposed) | Where-Object { $pp = $_; -not @(@($r.Current) | Where-Object { $_.Start -eq $pp.Start -and $_.Size -eq $pp.Size }).Count })
            if ($miss.Count) { $script:Td.Done = [pscustomobject]@{ Ok = $false; Text = ('TestDisk wrote a table, but read again it does not hold every partition it was to write (' + $miss.Count + ' missing). You can put the old table back.'); What = 'write'; Checked = $true } }
            else { $script:Td.Done = [pscustomobject]@{ Ok = $true; Text = 'Written and read back: the partition table now holds every partition TestDisk found. Restart the PC from its own disk to check that Windows sees them.'; What = 'write'; Checked = $true } }
            if ($script:Td.GuidNote) { $script:Td.Done.Text = $script:Td.Done.Text + ' ' + $script:Td.GuidNote }
        }
        'mendmbr' {
            $pend = $script:Td.Pending; $script:Td.Pending = $null; $script:Td.Boot = @{}
            $st = Get-TdBootState $pend.Mend
            if ($st.Primary -eq 'ok') { $script:Td.Done = [pscustomobject]@{ Ok = $true; Text = ('Boot sector mended from its backup copy (TestDisk) and checked. The old one is saved as ' + $pend.Save + '.'); What = 'mend' } }
            else { $script:Td.Done = [pscustomobject]@{ Ok = $false; Text = ('The boot sector is still not sound (' + $st.Why + '). ' + $why + ' The old one is saved as ' + $pend.Save + '. Use the full TestDisk.'); What = 'mend' } }
            Start-TdRun 'quick'
        }
        'bsdry' {
            # 1556A: what TestDisk worked out; nothing was written. The plan (with the files) is shown under the partition.
            $pend = $script:Td.Pending; $script:Td.Pending = $null
            if ($state -in @('stopped', 'timeout')) { $script:Td.Note = ($why + ' Nothing was written.'); $script:Td.NoteBad = $false; break }
            $ss = [int]$p.Sector; if ($ss -le 0) { $ss = 512 }
            $plan = Get-TdBsPlan -Path $j.Log -Sector $ss
            $script:Td.Boot[(Get-TdBsKey $pend.Bs)] = $plan
            if (-not $plan.CanWrite) { $script:Td.Note = ($plan.Text + ' Its log: ' + $j.Log); $script:Td.NoteBad = $true }
        }
        'bsfix' {
            $pend = $script:Td.Pending; $script:Td.Pending = $null; $script:Td.Boot = @{}
            $ss = [int]$p.Sector; if ($ss -le 0) { $ss = 512 }
            $st = Get-TdNtfsBootState -Target $p.Source -Start $pend.Bs.Start -Length $pend.Bs.Size -Sector $ss
            $lg = Read-TdBsLog -Path $j.Log
            if ($st.Primary -eq 'ok' -and $st.Backup -eq 'ok' -and $lg.Written) {
                $script:Td.Done = [pscustomobject]@{ Ok = $true; Text = ('Boot sector rebuilt and read back: it and its backup copy are sound now (' + $pend.Plan.Text.TrimEnd('.') + '). The old ones are saved in ' + $pend.Save + '.'); What = 'rebuildbs' }
            } else {
                $script:Td.Done = [pscustomobject]@{ Ok = $false; Text = ('The boot sector was not rebuilt: ' + $(if ($why) { $why } elseif ($st.Primary -ne 'ok') { 'it is still not sound (' + $st.Why + ').' } else { 'TestDisk did not say it wrote one.' }) + ' The old ones are saved in ' + $pend.Save + '. Use the full TestDisk.'); What = 'rebuildbs' }
            }
            Start-TdRun 'quick'
        }
    }
    Show-TdView
}

function Update-TdStatus {
    $j = $script:Td.Job
    if (-not $j) { $script:Timer.Stop(); return }
    if ((Test-TdJob $j) -ne 'running') { Complete-TdRun; return }
    if ($script:ProgressRow) {
        $pr = Get-TdProgress $j
        $t = Get-TdBusyText $pr
        if ($script:ProgressRow.Controls[1].Text -ne $t) { $script:ProgressRow.Controls[1].Text = $t }
        if ($script:ProgressBar -and $pr) { $bw = $script:ProgressBar.Width; $script:ProgressBar.Controls[0].Width = [int]($bw * [Math]::Min(100, $pr.Pct) / 100) }
    }
}

function Get-TdBusyText($Pr) {
    $s = [int]((Get-Date) - $script:Td.Job.Started).TotalSeconds
    $w = @{ quick = 'Quick search'; deeper = 'Deeper search (it reads the whole disk; this can take hours on a big disk)'; list = 'Reading the files of the first find'; listdeep = 'Searching deeper again, then reading the files of the first find'
            partlist = 'Reading the files'; write = 'Writing the partition table'; writedeep = 'Searching deeper again (as before), then writing the table'; verify = 'Reading the disk again to check the table'; mendmbr = 'Mending the boot sector (TestDisk)'
            bsdry = 'Working out a new boot sector (TestDisk); nothing is written'; bsfix = 'Writing the rebuilt boot sector (TestDisk)'
            deleted = 'Listing the deleted files (this reads the whole file index; nothing is written)'; deletedls = 'Listing the files, deleted ones included'
            copyfirst = 'Copying the ticked files (nothing is written to this disk)'; copydeep = 'Searching deeper again, then copying the ticked files'; copypart = 'Copying the ticked files (nothing is written to this disk)'; copydel = 'Copying the ticked deleted files (nothing is written to this disk)' }[$script:Td.Step]
    if ($Pr -and $Pr.Phase -eq 'rebuild-bs') {
        # 1556A: the search of the partition for the MFT: "Looking for the MFT: sector X of Y - time taken, about T left"
        $dot = ' ' + [char]0x00B7 + ' '
        $inv = [System.Globalization.CultureInfo]::InvariantCulture
        $t = $Pr.What + ': sector ' + $Pr.At.ToString('N0', $inv) + ' of ' + $Pr.Of.ToString('N0', $inv) + $dot + (Format-TdSpan $s)
        if ($Pr.Eta -ge 0 -and $Pr.State -eq 'running') { $t += ', about ' + (Format-TdSpan $Pr.Eta) + ' left' }
        return $t
    }
    if ($Pr -and $Pr.Found -ge 0 -and $script:Td.Step -in @('quick', 'deeper')) {
        # 1555A: "Searching deeper: sector X of Y - N partitions found so far - time taken, about T left"
        $dot = ' ' + [char]0x00B7 + ' '
        $inv = [System.Globalization.CultureInfo]::InvariantCulture
        $t = $Pr.What + ': sector ' + $Pr.At.ToString('N0', $inv) + ' of ' + $Pr.Of.ToString('N0', $inv) + $dot + $Pr.Found + ' partition' + $(if ($Pr.Found -ne 1) { 's' } else { '' }) + ' found so far' + $dot + (Format-TdSpan $s)
        if ($script:Td.Job.StopAsked) { $t += ', stopping' } elseif ($Pr.Eta -ge 0) { $t += ', about ' + (Format-TdSpan $Pr.Eta) + ' left' }
        return $t
    }
    $t = $w + ', ' + $s + ' s'
    if ($Pr) { $t += ('  -  ' + $Pr.Pct + ' %') }
    return $t
}

# ---------------------------------------------------------------------------
# The full TestDisk (1395B): its own console window in Ianitor colours, Consolas, larger
# ---------------------------------------------------------------------------

function Save-TdAllTables([string]$Dir) {
    # before the full TestDisk, which can write to any disk and saves nothing itself: the table of every disk in the list
    # -> @{ Saved; Failed }: the backup folders, and one line for each disk that could not be saved
    $saved = @(); $failed = @()
    $sg = Join-Path $PSScriptRoot 'effigi\sgdisk64.exe'; if (-not (Test-Path -LiteralPath $sg)) { $sg = '' }
    foreach ($p in @($script:Td.Patients | Where-Object { $_.Kind -eq 'disk' })) {
        try {
            $r = Backup-IanitorPartTable -DiskNumber ([int]$p.Number) -OutDir $Dir -Reason 'TestDisk-I: before the full TestDisk' -Sgdisk $sg
            if ($r.Ok) { $saved += [string]$r.Folder } else { $failed += ('Disk ' + $p.Number + ': ' + (([string]$r.Message) -replace '^Partition table NOT saved:\s*', '')) }
        } catch { $failed += ('Disk ' + $p.Number + ': ' + $_.Exception.Message) }
    }
    return @{ Saved = $saved; Failed = $failed }
}

function Confirm-TdFullNoBackup([string]$Why) {
    # No is the default
    return ([System.Windows.Forms.MessageBox]::Show(("The partition tables could not all be saved first:`r`n`r`n" + $Why + "`r`n`r`nThe full TestDisk can write to every disk. Without a saved copy, you cannot put an old table back if the write goes wrong. Open it without a backup?"), $script:Title, 'YesNo', 'Warning', 'Button2') -eq 'Yes')
}

function Open-TdFull {
    if (-not $script:Exe) { $script:Td.Note = 'TestDisk is not on this stick.'; $script:Td.NoteBad = $true; Show-TdView; return }
    if ($script:Test) { $script:Td.Note = 'Test mode: the full TestDisk is not opened.'; Show-TdView; return }
    if (Get-TdBusy) { return }
    $dir = Get-TdBackupDir -AnyDisk
    $b = @{ Saved = @(); Failed = @('No folder was chosen for the copies.') }
    if ($dir) {
        $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
        try { $b = Save-TdAllTables $dir } finally { $form.Cursor = [System.Windows.Forms.Cursors]::Default }
    }
    if ($b.Failed.Count -and -not (Confirm-TdFullNoBackup ($b.Failed -join "`r`n"))) {
        $script:Td.Note = 'The full TestDisk was not opened, because the partition tables could not all be saved first.'; $script:Td.NoteBad = $true; Show-TdView; return
    }
    # the console look and the start are in the engine (Start-TdConsole), shared with the full PhotoRec (1430B)
    $logDir = Join-Path $script:Work 'full'
    Start-TdConsole -Exe $script:Exe -Title $script:Title -LogDir $logDir
    $script:Td.Note = 'The full TestDisk is open in its own window. Its log goes to ' + $logDir + '.' + $(if ($b.Saved.Count) { ' The partition tables of ' + $b.Saved.Count + $(if ($b.Saved.Count -eq 1) { ' disk' } else { ' disks' }) + ' are saved in ' + $dir + '. Disk Generalmajor can put them back from an IanitorPE stick.' } else { '' }); $script:Td.NoteBad = $false
    Show-TdView
}

function Open-TdEffigi {
    # 1427A 1508: Effigi opens with this disk chosen and knows who sent it (-From testdisk -FromPid <this window>), so
    # when the copy is done it offers "Find lost partitions on the copy", asks this window to close and opens it again
    # on the copy
    $p = $script:Td.Cur
    $ea = Get-IanitorDiskToolArgs -Tool effigi -Disk ([int]$p.Number) -DiskKey (Get-IanitorDiskKeyArg $p.Card) -From testdisk -FromPid $PID
    $script:Td.Args = ($ea.Args -join ' ')
    if ($script:Test) { $script:Td.Note = ('Test mode: Effigi is not opened. It would get: ' + $script:Td.Args); Show-TdView; return }
    if (-not $ea.Script) { $script:Td.Note = 'Effigi (copy to a new disk) is not on this stick.'; $script:Td.NoteBad = $true; Show-TdView; return }
    # already open from here: bring it to the front, not a second one
    $ep = $script:Td.EffigiProc
    if ($ep) { $alive = $false; try { $alive = -not $ep.HasExited } catch { }; if ($alive -and (Show-IanitorWinProcessWindow -ProcessId ([int]$ep.Id))) { $script:Td.Note = 'Effigi is already open.'; $script:Td.NoteBad = $false; Show-TdView; return } }
    try { $script:Td.EffigiProc = Start-IanitorDiskTool -Tool effigi -Disk ([int]$p.Number) -DiskKey (Get-IanitorDiskKeyArg $p.Card) -From testdisk }
    catch { $script:Td.Note = ('Effigi could not be opened: ' + $_.Exception.Message); $script:Td.NoteBad = $true; Show-TdView; return }
    $script:Td.Note = 'Effigi is open: copy this disk to a healthy one, then search the copy here.'; $script:Td.NoteBad = $false
    Show-TdView
}

# ---------------------------------------------------------------------------
# Dialogs
# ---------------------------------------------------------------------------

function New-TdTableList([string]$Title, $Parts, [int]$Sector, $Mark = @()) {
    $lines = @()
    if (-not @($Parts).Count) { $lines += '(nothing)' }
    foreach ($q in @($Parts)) { $lines += (Get-TdPartText $q $Sector) }
    $l = New-IanitorLabel -Text ($Title + "`r`n" + ($lines -join "`r`n"))
    return $l
}

function Show-TdConfirm([switch]$Render, [string]$Png = '') {
    # 1392A: the table now and after, where the backup goes, Write / Cancel (Cancel is the default)
    $p = $script:Td.Cur; $r = $script:Td.Result
    $ss = [int]$p.Sector; if ($ss -le 0) { $ss = 512 }
    $f = New-IanitorForm -Title ($script:Title + ' - Write the partition table') -Width 640 -Height 400
    $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false
    # in test mode New-IanitorForm has put it off screen and out of the taskbar: leave that alone
    if (-not (Test-IanitorOffscreen)) { $f.StartPosition = $(if ($Render) { 'CenterScreen' } else { 'CenterParent' }); $f.ShowInTaskbar = [bool]$Render }
    $y = 16
    $ic = New-Object System.Windows.Forms.PictureBox; $ic.Size = New-Object System.Drawing.Size(20, 20); $ic.Image = New-TdIcon 'warn' 20 $IanitorTheme.Amber
    $ic.Location = New-Object System.Drawing.Point(18, ($y + 2)); $f.Controls.Add($ic)
    $h = New-IanitorLabel -Text ('Write a new partition table to disk ' + $(if ($p.Kind -eq 'image' -and -not $script:Test) { [System.IO.Path]::GetFileName($p.Source) } else { [string]$p.Number }) + '?') -Heading
    $h.Location = New-Object System.Drawing.Point(46, $y); $f.Controls.Add($h); $y += 34
    $now = New-IanitorLabel -Text 'Now on the disk' -Dim; $now.Location = New-Object System.Drawing.Point(20, $y); $f.Controls.Add($now)
    $aft = New-IanitorLabel -Text 'After writing' -Dim; $aft.Location = New-Object System.Drawing.Point(320, $y); $f.Controls.Add($aft); $y += 22
    $nl = @(); foreach ($q in @($r.Current)) { $nl += (Get-TdPartText $q $ss) }; if (-not $nl.Count) { $nl = @('no partitions') }
    $al = @(); foreach ($q in @(Get-TdPlanned)) { $al += (Get-TdPartText $q $ss) }
    $a = New-IanitorLabel -Text ($nl -join "`r`n"); $a.MaximumSize = New-Object System.Drawing.Size(290, 0); $a.Location = New-Object System.Drawing.Point(20, $y)
    if (-not @($r.Current).Count) { $a.ForeColor = $IanitorTheme.Bad }
    $f.Controls.Add($a)
    $b = New-IanitorLabel -Text ($al -join "`r`n"); $b.MaximumSize = New-Object System.Drawing.Size(300, 0); $b.Location = New-Object System.Drawing.Point(320, $y); $b.ForeColor = $IanitorTheme.WhiteWarm; $f.Controls.Add($b)
    $y += [Math]::Max($a.PreferredHeight, $b.PreferredHeight) + 16
    $drop = @(Get-TdDropped)
    if ($drop.Count) {
        $dl = New-IanitorLabel -Text ('No longer in the table after writing: ' + (($drop | ForEach-Object { Get-TdPartText $_ $ss }) -join '; ') + '. Its data stays on the disk, but Windows will not see it.')
        $dl.ForeColor = $IanitorTheme.Bad; $dl.MaximumSize = New-Object System.Drawing.Size(600, 0); $dl.Location = New-Object System.Drawing.Point(20, $y); $f.Controls.Add($dl); $y += $dl.PreferredHeight + 10
    }
    $txt = (Get-TdBackupLine) + ' The files themselves are not touched.'
    if ($script:Td.Kind -eq 'deeper') { $txt += ' The deeper search runs once more before TestDisk writes (it takes about as long as the first time).' }
    $bl = New-IanitorLabel -Text $txt -Dim; $bl.MaximumSize = New-Object System.Drawing.Size(600, 0); $bl.Location = New-Object System.Drawing.Point(20, $y); $f.Controls.Add($bl); $y += $bl.PreferredHeight + 18
    $go = New-TdButton 'Write' 'write'; $go.FlatAppearance.BorderColor = $IanitorTheme.Amber; $go.Location = New-Object System.Drawing.Point(20, $y); $go.DialogResult = 'OK'; $f.Controls.Add($go)
    $no = New-TdButton 'Cancel' ''; $no.Location = New-Object System.Drawing.Point(($go.Right + 8), $y); $no.DialogResult = 'Cancel'; $f.Controls.Add($no)
    $f.AcceptButton = $no; $f.CancelButton = $no
    $f.ClientSize = New-Object System.Drawing.Size(640, ($y + 52))
    if ($Render) {
        $f.Add_Shown({ [System.Windows.Forms.Application]::DoEvents()
            $bmp = New-Object System.Drawing.Bitmap($f.Width, $f.Height); $f.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $f.Width, $f.Height)))
            $bmp.Save($Png, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose(); $f.Close() }.GetNewClosure())
        [void]$f.ShowDialog(); $f.Dispose(); return $false
    }
    $ans = $f.ShowDialog($form); $f.Dispose()
    return ([string]$ans -eq 'OK')
}

function Read-TdTyped([string]$Text, [string]$Want) {
    # a typed confirm (560A): $true only when the user typed $Want
    $f = New-IanitorForm -Title $script:Title -Width 520 -Height 200
    $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false; $f.StartPosition = 'CenterParent'
    $l = New-IanitorLabel -Text $Text; $l.MaximumSize = New-Object System.Drawing.Size(480, 0); $l.Location = New-Object System.Drawing.Point(18, 16); $f.Controls.Add($l)
    $tb = New-Object System.Windows.Forms.TextBox; $tb.Location = New-Object System.Drawing.Point(18, 90); $tb.Width = 120
    $tb.BackColor = $IanitorTheme.SlateDark; $tb.ForeColor = $IanitorTheme.Text; $tb.BorderStyle = 'FixedSingle'; $f.Controls.Add($tb)
    $go = New-TdButton 'Put it back' 'undo'; $go.Location = New-Object System.Drawing.Point(18, 130); $go.DialogResult = 'OK'; $f.Controls.Add($go)
    $no = New-TdButton 'Cancel' ''; $no.Location = New-Object System.Drawing.Point(($go.Right + 8), 130); $no.DialogResult = 'Cancel'; $f.Controls.Add($no)
    $f.CancelButton = $no
    $ans = $f.ShowDialog($form); $typed = $tb.Text.Trim(); $f.Dispose()
    return ([string]$ans -eq 'OK' -and $typed -eq $Want)
}

# ---------------------------------------------------------------------------
# The page
# ---------------------------------------------------------------------------

function New-TdPatientCard($P, [string]$Why, [bool]$Chosen, [int]$W, [bool]$Live) {
    # one disk as the shared card (1421A) with this tool's lines: its health (1393A), the in-use warning of a reading tool
    # (1426A: a search only reads, so another tool on the disk is a warning, not a refusal; a wipe is red, 1509), and on
    # the chosen disk the "Copy it first" / "Search anyway" buttons
    $title = ''; $badge = ''; $kindLine = ''; $noId = $false; $lines = @(); $warn = @(); $danger = @(); $btns = @()
    if ($P.Kind -eq 'image' -and -not $script:Test) {
        $title = [System.IO.Path]::GetFileName([string]$P.Source) + '   ' + (Format-IanitorDiskSize ([double]$P.Size)); $badge = 'IMG'; $kindLine = 'Image file'; $noId = $true
        $lines = @('In ' + (Split-Path -Parent ([string]$P.Source)))
    }
    if (-not $Why) {
        $iu = Get-TdInUse $P $false
        if ($iu.Text) { if ($iu.Wipe) { $danger += $iu.Text } else { $warn += $iu.Text } }
        if ($Chosen) {
            $h = Get-TdHealth $P
            if ($h.Level -eq 'warn') {
                $warn += @($h.Lines)
                if (-not $script:Td.SmartOk) {
                    $warn += 'This disk shows signs of failing. A deeper search reads the whole disk, which can make it worse. Copy it to a healthy disk first and search the copy.'
                    $b = New-TdButton 'Copy it first (Effigi)' 'copy'; $b.Enabled = (-not (Get-TdBusy)); $b.Add_Click({ Open-TdEffigi }); $btns += $b
                    $b = New-TdButton 'Search anyway' 'play' $IanitorTheme.Warn; $b.Enabled = (-not (Get-TdBusy)); $b.Add_Click({ $script:Td.SmartOk = $true; Show-TdView }); $btns += $b
                } else { $lines += 'Searching it anyway, as you chose.' }
            } else { $lines += ($h.Lines -join ' ') }
        }
    }
    $c = New-IanitorDiskCard -Disk $P.Card -Width $W -Title $title -Badge $badge -KindLine $kindLine -NoIdLine:$noId -Lines $lines -Warn $warn -Danger $danger `
        -Why $Why -Chosen:$Chosen -Live:$Live -OnClick { param($t) Select-TdCard $t } -Buttons $btns
    return $c
}

function New-TdDiskSection {
    # step 1: the shared list (1421A): usable disks as cards, the others in one dim "Cannot be used:" list; opened with -Disk
    # the asked-for disk alone and "Change disk..." (1425A); the hand-off's line on top (1500)
    $w = Get-TdCardWidth
    $sec = New-Object System.Windows.Forms.Panel; $sec.BackColor = $IanitorTheme.Slate; $sec.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 10)
    $hd = New-TdRow -Icon 'disk' -Text '1  Disk' -Bold -Color $IanitorTheme.WhiteWarm -IconColor $IanitorTheme.Amber -Width 300
    $hd.BackColor = $IanitorTheme.Slate; $hd.Location = New-Object System.Drawing.Point(0, 0); $sec.Controls.Add($hd)
    $h = $script:Td.Hand
    $hc = $(if ($script:Td.Folded -and $h -and $h.State -eq 'changed') { [int]$h.Asked } else { -1 })
    $items = @()
    foreach ($q in @($script:Td.Patients)) {
        $why = Get-TdWhy $q
        if ([int]$q.Number -eq $hc) { $why = [string]$h.Why }   # folded on a disk that is not the one the sender meant: greyed, with that reason
        $items += @{ Disk = $q.Card; Why = $why }
    }
    # folded (1425A) on the chosen disk, or on the asked-for one when it was refused or changed; after a click on a card
    # the list folds on that disk too, so the steps stay near the top ("Change disk..." shows the others again)
    $fold = $false; $foldN = -1
    if ($script:Td.Folded) {
        if ($script:Td.Cur) { $fold = $true; $foldN = [int]$script:Td.Cur.Number }
        elseif ($h -and $h.Fold) { $fold = $true; $foldN = [int]$h.Asked }
    }
    $hLine = ''; $hBad = $false
    if ($h -and $h.Line) {
        $mine = ($script:Td.Cur -and [int]$script:Td.Cur.Number -eq [int]$h.Asked)
        if ((-not $script:Td.Cur -and ($fold -or $h.Bad)) -or ($mine -and $fold)) { $hLine = [string]$h.Line; $hBad = [bool]$h.Bad }
    }
    $script:TdColW = $w; $script:TdColLive = (-not (Get-TdBusy))
    $y = Add-IanitorDiskList -List $sec -Width $w -Items $items -Y 30 -Folded:$fold -ChosenNumber $foldN -Line $hLine -LineBad:$hBad `
        -Empty $(if ($items.Count) { 'No disk can be searched here.' } else { 'No disk found. Connect the disk, wait a few seconds, then press "Look again". Or open an image file of it.' }) `
        -OnUnfold { $script:Td.Folded = $false; Show-TdView } `
        -NewCard {
            param($it)
            $q = Get-TdPatientByNumber ([int](Get-IanitorDiskProp $it.Disk 'Number'))
            $chosen = [bool]($script:Td.Cur -and [int]$script:Td.Cur.Number -eq [int]$q.Number)
            New-TdPatientCard -P $q -Why ([string]$it.Why) -Chosen $chosen -W $script:TdColW -Live $script:TdColLive
        }
    $sec.Size = New-Object System.Drawing.Size($w, [int]$y)
    return $sec
}

function Show-TdView {
    $list = $script:List
    $list.SuspendLayout()
    $oldControls = @($list.Controls)
    $list.Controls.Clear()
    foreach ($oc in $oldControls) { try { $oc.Dispose() } catch { } }
    $script:ProgressRow = $null; $script:ProgressBar = $null
    $w = (Get-TdCardWidth) - 28
    $p = $script:Td.Cur
    $busy = Get-TdBusy
    $ss = 512; if ($p -and [int]$p.Sector -gt 0) { $ss = [int]$p.Sector }
    if ($script:Td.Note) {
        $n = New-TdRow -Icon $(if ($script:Td.NoteBad) { 'warn' } else { 'info' }) -Text $script:Td.Note -Color $(if ($script:Td.NoteBad) { $IanitorTheme.Bad } else { $IanitorTheme.Text }) -Width (Get-TdCardWidth)
        $n.BackColor = $IanitorTheme.Slate; $n.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 8); $list.Controls.Add($n)
    }

    # 1  Disk: the shared cards and list (1421A), the tool's own lines and buttons on the chosen one
    $list.Controls.Add((New-TdDiskSection))
    if (-not $p) {
        if (-not $script:Td.Note -and -not ($script:Td.Hand -and $script:Td.Hand.Line)) { $hint = New-TdRow -Icon 'info' -Text 'Choose the disk to search.' -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width (Get-TdCardWidth); $hint.BackColor = $IanitorTheme.Slate; $list.Controls.Add($hint) }
        $list.ResumeLayout(); return
    }
    if (Get-TdWhy $p) { $list.ResumeLayout(); return }

    # 1563A: an exact copy of this disk is here: say so, and offer to search it instead
    $offer = Get-TdCopyOffer
    if ($offer) {
        $made = Format-TdMade $offer.Made
        $ot = $(if ([long]$offer.Bad -gt 0) { 'A copy of this disk was made ' + $made + ' (' + $offer.Where + '), but some areas of it could not be read.' } else { 'An exact copy of this disk was made ' + $made + ' (' + $offer.Where + ').' })
        $r1 = New-TdRow -Icon 'ok' -Text $ot -Color $IanitorTheme.Good -IconColor $IanitorTheme.Good -Width (Get-TdCardWidth); $r1.BackColor = $IanitorTheme.Slate; $list.Controls.Add($r1)
        $ob = New-TdButtonRow 26; $ob.BackColor = $IanitorTheme.Slate
        $b = New-TdButton 'Search the copy instead' 'disk'; $b.Tag = $offer; $b.Enabled = (-not $busy); $b.Add_Click({ param($s, $e) Switch-TdToCopy $s.Tag }); $ob.Controls.Add($b); $list.Controls.Add($ob)
        $r2 = New-TdRow -Icon '' -Text 'Safer for a failing disk: it is not read again.' -Color $IanitorTheme.TextDim -Width (Get-TdCardWidth) -Indent 26; $r2.BackColor = $IanitorTheme.Slate; $list.Controls.Add($r2)
    }

    # 2  Search
    $gate = Get-TdSearchGate
    $c = New-TdCard -Title '2  Search' -Icon 'search' -Off:([bool]$gate -and -not $busy)
    $tr = New-TdButtonRow
    $tl = New-IanitorLabel -Text 'Table kind:'; $tl.Margin = New-Object System.Windows.Forms.Padding(26, 10, 6, 0); $tl.BackColor = $IanitorTheme.SlateRise; $tr.Controls.Add($tl)
    foreach ($k in @(@('gpt', 'GPT'), @('mbr', 'MBR'))) {
        $b = New-TdButton $k[1] '' $null 30; $b.Tag = $k[0]
        if ($script:Td.Table -eq $k[0]) { $b.BackColor = $IanitorTheme.SlateSel; $b.FlatAppearance.BorderColor = $IanitorTheme.Amber; $b.Font = $IanitorTheme.UiFontBold }
        $b.Enabled = (-not $busy)
        $b.Add_Click({ param($s, $e) if ($script:Td.Table -ne [string]$s.Tag) { $script:Td.Table = [string]$s.Tag; $script:Td.Result = $null; $script:Td.Files = $null; $script:Td.Done = $null }; Show-TdView })
        $tr.Controls.Add($b)
    }
    $c.Controls.Add($tr)
    $kt = $(switch ($script:Td.TableGuess) {
        'gpt' { 'The disk shows a GPT table (or a trace of one).' }
        'mbr' { 'The disk shows an MBR table.' }
        default { 'No trace of a table is left. Most PCs since 2012 use GPT. An older PC that starts without UEFI, or a disk from one, can use MBR.' } })
    $c.Controls.Add((New-TdRow -Icon '' -Text $kt -Color $IanitorTheme.TextDim -Width $w))
    if ($busy -and $script:Td.Step -in @('quick', 'deeper', 'list', 'listdeep', 'partlist', 'write', 'writedeep', 'verify', 'mendmbr', 'bsdry', 'bsfix', 'deleted', 'deletedls', 'copyfirst', 'copydeep', 'copypart', 'copydel')) {
        $pr = Get-TdProgress $script:Td.Job
        $script:ProgressRow = New-TdRow -Icon 'search' -Text (Get-TdBusyText $pr) -Width $w; $c.Controls.Add($script:ProgressRow)
        $script:ProgressBar = New-TdBar $(if ($pr) { $pr.Pct } else { 0 }) $w; $c.Controls.Add($script:ProgressBar)
        if ($script:Td.Step -in @('quick', 'deeper', 'list', 'listdeep', 'partlist', 'bsdry', 'deleted', 'deletedls', 'copyfirst', 'copydeep', 'copypart', 'copydel')) {
            $br = New-TdButtonRow 26
            $search = ($script:Td.Step -in @('quick', 'deeper'))
            $b = New-TdButton $(if ($search) { 'Stop and show what was found' } else { 'Stop' }) 'stop' $IanitorTheme.Bad
            $b.Enabled = -not ($search -and $script:Td.Job.StopAsked)
            $b.Add_Click({ Stop-TdFromButton; Show-TdView }); $br.Controls.Add($b); $c.Controls.Add($br)
        }
    } else {
        if ($gate) { $c.Controls.Add((New-TdRow -Icon 'info' -Text $gate -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $w)) }
        $br = New-TdButtonRow 26
        $b = New-TdButton 'Search' 'play'; $b.Enabled = (-not $gate); $b.Add_Click({ Start-TdSearch }); $br.Controls.Add($b)
        $b = New-TdButton 'Search deeper' 'deeper'; $b.Enabled = (-not $gate); $b.Add_Click({ Start-TdSearch -Deeper }); $br.Controls.Add($b)
        $c.Controls.Add($br)
        if ($script:Td.Result) {
            $kn = $(if ($script:Td.Kind -eq 'deeper') { 'Deeper search' } else { 'Quick search' })
            $c.Controls.Add((New-TdRow -Icon 'ok' -Text ($kn + ' done in ' + $script:Td.Seconds + ' s.') -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.Good -Width $w))
        } else {
            $c.Controls.Add((New-TdRow -Icon '' -Text 'Search takes seconds and finds most lost partitions. Search deeper reads the whole disk; use it when Search finds nothing or not all.' -Color $IanitorTheme.TextDim -Width $w))
        }
    }
    $list.Controls.Add($c)

    # 3  What was found
    $r = $script:Td.Result
    $c = New-TdCard -Title '3  What was found' -Icon 'part' -Off:(-not $r)
    if (-not $r) {
        $c.Controls.Add((New-TdRow -Icon '' -Text 'Press Search first.' -Color $IanitorTheme.TextDim -Width $w))
    } else {
        $miss = @(Get-TdMissing)
        # 1556A: a partition that is in the table but whose boot sector and backup are both gone is not found by the search
        # (TestDisk tells its file system by them), so it is not among the finds: show it here, with the rebuild
        $unread = @(@($r.Current) | Where-Object { $cp = $_; $cp.Start -ge 0 -and -not (Has-TdPart $r.Proposed $cp) -and (Test-TdMaybeNtfs $cp) -and (Get-TdBootState $cp).Primary -eq 'bad' -and (Get-TdBootState $cp).Backup -eq 'bad' })
        if ($unread.Count -and -not @($r.Proposed).Count) {
            $c.Controls.Add((New-TdRow -Icon 'info' -Text 'TestDisk found no partition that is missing. One in the table cannot be read, because its boot sector is gone:' -Width $w))
        } elseif (-not @($r.Proposed).Count) {
            $t = $(if ($script:Td.Kind -eq 'deeper') { 'TestDisk found no partitions, also with the deeper search. To get single files back, use PhotoRec, or try the full TestDisk.' } else { 'TestDisk found no partitions. Try "Search deeper", or the other table kind above.' })
            $c.Controls.Add((New-TdRow -Icon 'info' -Text $t -Width $w))
        } elseif (-not $miss.Count) {
            $c.Controls.Add((New-TdRow -Icon 'ok' -Text 'Nothing is missing: every partition TestDisk found is already in the table.' -Color $IanitorTheme.Good -IconColor $IanitorTheme.Good -Width $w))
        }
        $first = $true
        foreach ($q in (@($r.Proposed) + $unread)) {
            $inTable = [bool](Get-TdCurrentNo $q)
            $tk = @(Get-TdTickItems | Where-Object { $_.Key -eq ([string]$q.Start + '/' + $q.Size) })[0]
            if ($inTable -or -not $tk) { $c.Controls.Add((New-TdRow -Icon 'part' -Text (Get-TdPartText $q $ss) -Bold -Color $IanitorTheme.WhiteWarm -Width $w)) }
            else { $c.Controls.Add((New-TdTickRow $tk (Get-TdPartText $q $ss) $w (-not $busy))) }
            $lines = @()
            if ($inTable) { $c.Controls.Add((New-TdRow -Icon 'ok' -Text 'In the partition table.' -Color $IanitorTheme.Good -IconColor $IanitorTheme.Good -Width $w -Indent 26)) }
            elseif ($tk -and -not (Test-TdTicked $tk)) { $c.Controls.Add((New-TdRow -Icon 'warn' -Text $(if ($tk.Why) { $tk.Why } else { 'Left out: it will not be written. Tick it to write it.' }) -Color $IanitorTheme.Amber -Width $w -Indent 26)) }
            else { $c.Controls.Add((New-TdRow -Icon 'warn' -Text 'Missing from the partition table: step 4 writes it back.' -Color $IanitorTheme.Amber -Width $w -Indent 26)) }
            $boot = $null
            if (Test-TdMaybeNtfs $q) { $boot = Get-TdBootState $q }
            $br = New-TdButtonRow 26
            $canFiles = ($inTable -or $first)
            if ($boot -and $boot.Primary -eq 'bad' -and $boot.Backup -eq 'ok') {
                $c.Controls.Add((New-TdRow -Icon 'bad' -Text ('Its boot sector is broken (' + $boot.Why + '). NTFS''s backup copy of it is sound, so it can be mended.') -Color $IanitorTheme.Bad -Width $w -Indent 26))
                $canMend = ($script:Td.Table -eq 'gpt' -or $inTable)
                $b = New-TdButton 'Mend the boot sector' 'mend'; $b.Tag = $q; $b.Enabled = (-not $busy -and $canMend); $b.Add_Click({ param($s, $e) Start-TdMend $s.Tag }); $br.Controls.Add($b)
                if (-not $canMend) { $c.Controls.Add((New-TdRow -Icon 'info' -Text 'On an MBR disk write the table first (step 4); then it can be mended here.' -Color $IanitorTheme.TextDim -Width $w -Indent 26)) }
                $canFiles = $false   # TestDisk cannot read its files until the boot sector is sound
            } elseif ($boot -and $boot.Primary -eq 'bad') {
                # 1556A: TestDisk works out a new boot sector from the MFT; the files it makes readable are shown before it is written
                $bsp = Get-TdBsPlanCached $q
                $c.Controls.Add((New-TdRow -Icon 'bad' -Text 'Its boot sector is broken, and its backup copy too. TestDisk can work out a new one by looking for the MFT (the disk''s index of every file). You see the files it makes readable before anything is written.' -Color $IanitorTheme.Bad -Width $w -Indent 26))
                if ($bsp) {
                    $c.Controls.Add((New-TdRow -Icon $(if ($bsp.CanWrite) { 'ok' } else { 'bad' }) -Text $bsp.Text -Color $(if ($bsp.CanWrite) { $IanitorTheme.Good } else { $IanitorTheme.Bad }) -IconColor $(if ($bsp.CanWrite) { $IanitorTheme.Good } else { $IanitorTheme.Bad }) -Width $w -Indent 26))
                    foreach ($fi in (@($bsp.Files) | Sort-Object @{ Expression = { -not $_.Dir } }, Name | Select-Object -First 8)) {
                        $c.Controls.Add((New-TdRow -Icon $(if ($fi.Dir) { 'folder' } else { 'file' }) -Text ($fi.Name + $(if (-not $fi.Dir) { '   ' + (Format-IanitorDiskSize ([double]$fi.Size)) } else { '' })) -IconColor $(if ($fi.Dir) { $IanitorTheme.Amber } else { $IanitorTheme.TextDim }) -Width $w -Indent 52))
                    }
                    if (@($bsp.Files).Count -gt 8) { $c.Controls.Add((New-TdRow -Icon '' -Text ('and ' + (@($bsp.Files).Count - 8) + ' more at the top') -Color $IanitorTheme.TextDim -Width $w -Indent 52)) }
                    if ($bsp.CanWrite) {
                        $b = New-TdButton 'Write the rebuilt boot sector' 'write'; $b.Tag = $q; $b.Enabled = (-not $busy -and $inTable -and [bool]$script:Exe); $b.Add_Click({ param($s, $e) Start-TdBsWrite $s.Tag }); $br.Controls.Add($b)
                        $c.Controls.Add((New-TdRow -Icon 'info' -Text 'Nothing has been written yet. Writing puts the new boot sector and its backup copy on the partition; the partition table and the old boot sectors are saved first.' -Color $IanitorTheme.TextDim -Width $w -Indent 26))
                    }
                    $b = New-TdButton $(if ($bsp.CanWrite) { 'Leave it' } else { 'Close' }) 'stop'; $b.Tag = $q; $b.Enabled = (-not $busy); $b.Add_Click({ param($s, $e) Clear-TdBsPlan $s.Tag; Show-TdView }); $br.Controls.Add($b)
                } else {
                    $b = New-TdButton 'Rebuild the boot sector...' 'mend'; $b.Tag = $q; $b.Enabled = (-not $busy -and $inTable -and [bool]$script:Exe); $b.Add_Click({ param($s, $e) Start-TdBsRebuild $s.Tag }); $br.Controls.Add($b)
                    if (-not $inTable) { $c.Controls.Add((New-TdRow -Icon 'info' -Text 'Write the table first (step 4); then the boot sector can be rebuilt here.' -Color $IanitorTheme.TextDim -Width $w -Indent 26)) }
                }
                $canFiles = $false
            }
            if ($boot -and $boot.Primary -eq 'ok' -and $q.Fs -eq 'NTFS') {
                # 1553A: the MFT and its mirror copy differ
                $mft = Get-TdMftCached $q
                if ($mft.Ok -and $mft.Differ) {
                    $c.Controls.Add((New-TdRow -Icon 'bad' -Text 'The MFT (the disk''s index of every file) and its mirror copy differ. "Mend the MFT" checks which one is sound and shows what it would copy before it writes anything.' -Color $IanitorTheme.Bad -Width $w -Indent 26))
                    $b = New-TdButton 'Mend the MFT' 'mend'; $b.Tag = $q; $b.Enabled = (-not $busy -and $inTable -and [bool]$script:Exe); $b.Add_Click({ param($s, $e) Start-TdMftMend $s.Tag }); $br.Controls.Add($b)
                    if (-not $inTable) { $c.Controls.Add((New-TdRow -Icon 'info' -Text 'Write the table first (step 4); then the MFT can be mended here.' -Color $IanitorTheme.TextDim -Width $w -Indent 26)) }
                }
            }
            if ($canFiles) {
                $b = New-TdButton 'Show files' 'folder'; $b.Tag = $q; $b.Enabled = (-not $busy); $b.Add_Click({ param($s, $e) Start-TdFiles $s.Tag }); $br.Controls.Add($b)
                # 1557B: deleted files are listed from a partition of the current table (TestDisk reads it by its number)
                if ($inTable -and $script:Exe) { $b = New-TdButton 'Show deleted files' 'folder'; $b.Tag = $q; $b.Enabled = (-not $busy); $b.Add_Click({ param($s, $e) Start-TdDeleted $s.Tag }); $br.Controls.Add($b) }
            }
            if ($br.Controls.Count) { $c.Controls.Add($br) }
            $key = [string]$q.Start + '/' + $q.Size
            if ($script:Td.FilesFor -eq $key -and $null -ne $script:Td.Files) {
                $fl = @($script:Td.Files)
                if (-not $fl.Count) { $c.Controls.Add((New-TdRow -Icon 'info' -Text 'No files at the top of it (empty, or TestDisk could not read it).' -Color $IanitorTheme.TextDim -Width $w -Indent 26)) }
                # 1557B: a tick per file and folder; the ticked are copied to a folder of the user's choice (nothing is written to this disk)
                foreach ($fi in ($fl | Sort-Object @{ Expression = { -not $_.Dir } }, Name | Select-Object -First 40)) {
                    $c.Controls.Add((New-TdFileTick $fi 'FileTicks' ($w - 26) (-not $busy)))
                }
                if ($fl.Count -gt 40) { $c.Controls.Add((New-TdRow -Icon '' -Text ('and ' + ($fl.Count - 40) + ' more at the top (not shown here; the full TestDisk lists them)') -Color $IanitorTheme.TextDim -Width $w -Indent 26)) }
                if ($fl.Count) {
                    $nt = @($fl | Where-Object { $script:Td.FileTicks[(Get-TdFileKey $_ 'FileTicks')] }).Count
                    $br2 = New-TdButtonRow 26
                    $b = New-TdButton $(if ($nt) { 'Copy the ticked to... (' + $nt + ')' } else { 'Copy the ticked to...' }) 'folder'; $b.Tag = $q; $b.Enabled = (-not $busy -and $nt -gt 0); $b.Add_Click({ param($s, $e) Start-TdCopy $s.Tag }); $br2.Controls.Add($b)
                    $c.Controls.Add($br2)
                    $c.Controls.Add((New-TdRow -Icon 'info' -Text 'Nothing is written to this disk: the copy goes to a folder on another disk or on the stick.' -Color $IanitorTheme.TextDim -Width $w -Indent 26))
                }
            }
            if ($script:Td.DeletedFor -eq $key -and $null -ne $script:Td.Deleted) {
                $dl = @($script:Td.Deleted)
                if (-not $dl.Count) { $c.Controls.Add((New-TdRow -Icon 'info' -Text 'No deleted files were found on it (or TestDisk could not list them).' -Color $IanitorTheme.TextDim -Width $w -Indent 26)) }
                else {
                    $c.Controls.Add((New-TdRow -Icon 'info' -Text ('Deleted files (' + $dl.Count + '). A file whose space was used again comes back damaged; TestDisk cannot tell beforehand.') -Color $IanitorTheme.Amber -IconColor $IanitorTheme.Amber -Width $w -Indent 26))
                    foreach ($fi in ($dl | Sort-Object Name | Select-Object -First 40)) { $c.Controls.Add((New-TdFileTick $fi 'DelTicks' ($w - 26) (-not $busy))) }
                    if ($dl.Count -gt 40) { $c.Controls.Add((New-TdRow -Icon '' -Text ('and ' + ($dl.Count - 40) + ' more (not shown here)') -Color $IanitorTheme.TextDim -Width $w -Indent 26)) }
                    $nd = @($dl | Where-Object { $script:Td.DelTicks[(Get-TdFileKey $_ 'DelTicks')] }).Count
                    $br3 = New-TdButtonRow 26
                    $b = New-TdButton $(if ($nd) { 'Copy the ticked deleted files to... (' + $nd + ')' } else { 'Copy the ticked deleted files to...' }) 'folder'; $b.Tag = $q; $b.Enabled = (-not $busy -and $nd -gt 0); $b.Add_Click({ param($s, $e) Start-TdCopy $s.Tag -Deleted }); $br3.Controls.Add($b)
                    $c.Controls.Add($br3)
                }
            }
            if (-not ($script:Td.FilesFor -eq $key -and $null -ne $script:Td.Files) -and -not $canFiles -and -not $inTable -and -not $first -and -not ($boot -and $boot.Primary -eq 'bad')) {
                $c.Controls.Add((New-TdRow -Icon 'info' -Text 'Its files can be shown after the table is written (TestDisk lists only the first find before that).' -Color $IanitorTheme.TextDim -Width $w -Indent 26))
            }
            $first = $false
        }
        $never = @(@($r.Found) | Where-Object { $_.CannotRecover })
        if ($never.Count) {
            $c.Controls.Add((New-TdRow -Icon 'info' -Text ('Also seen, but not usable (it would end past the end of the disk): ' + (($never | ForEach-Object { Get-TdPartText $_ $ss }) -join '; ') + '. Often a leftover of an older layout.') -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $w))
        }
    }
    $list.Controls.Add($c)

    # 4  Write back
    $miss = @(Get-TdTickedMissing)
    $d = $script:Td.Done
    $c = New-TdCard -Title '4  Write back' -Icon 'write' -Off:(-not $miss.Count -and -not $d -and -not $script:Td.Backup)
    if ($d) {
        $c.Controls.Add((New-TdRow -Icon $(if ($d.Ok) { 'ok' } else { 'bad' }) -Text $d.Text -Color $(if ($d.Ok) { $IanitorTheme.Good } else { $IanitorTheme.Bad }) -IconColor $(if ($d.Ok) { $IanitorTheme.Good } else { $IanitorTheme.Bad }) -Width $w))
    }
    if ($script:Td.Backup) {
        $c.Controls.Add((New-TdRow -Icon 'save' -Text ('The table as it was before is saved in ' + $script:Td.Backup.Folder + '.') -Color $IanitorTheme.TextDim -Width $w))
        if (-not $script:Td.Backup.CanRestore) { $c.Controls.Add((New-TdRow -Icon 'info' -Text 'The disk had no partition table before, so there is no old table to put back.' -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $w)) }
    }
    if ($miss.Count) {
        $c.Controls.Add((New-TdRow -Icon '' -Text ((Get-TdBackupLine) + ' TestDisk then writes the table it found: ' + $miss.Count + ' partition' + $(if ($miss.Count -ne 1) { 's' } else { '' }) + ' back into it. The files are not touched.') -Color $IanitorTheme.TextDim -Width $w))
        if (@(Get-TdDropped).Count) { $c.Controls.Add((New-TdRow -Icon 'warn' -Text ('The new table would no longer hold ' + @(Get-TdDropped).Count + ' partition(s) that are in it now; the confirm box names them.') -Color $IanitorTheme.Amber -Width $w)) }
    } elseif (-not $d -and -not $script:Td.Backup) {
        $c.Controls.Add((New-TdRow -Icon '' -Text $(if (@(Get-TdMissing).Count) { 'Nothing is ticked: tick a partition above to write it.' } else { 'Nothing to write yet.' }) -Color $IanitorTheme.TextDim -Width $w))
    }
    $br = New-TdButtonRow
    $b = New-TdButton ('Write the ticked partition' + $(if ($miss.Count -ne 1) { 's' } else { '' }) + ' to the disk (' + $miss.Count + ')') 'write'; $b.Enabled = ($miss.Count -gt 0 -and -not $busy)
    if ($b.Enabled) { $b.FlatAppearance.BorderColor = $IanitorTheme.Amber }
    $b.Add_Click({ Start-TdWrite }); $br.Controls.Add($b)
    $b = New-TdButton 'Put the old table back' 'undo'; $b.Enabled = ([bool]$script:Td.Backup -and [bool]$script:Td.Backup.CanRestore -and -not $busy)
    $b.Add_Click({ Start-TdUndo }); $br.Controls.Add($b)
    $c.Controls.Add($br)
    $list.Controls.Add($c)
    $list.ResumeLayout()
}

# ---------------------------------------------------------------------------
# The window
# ---------------------------------------------------------------------------

$fw = 820; $fh = 760; if ($TestWidth -gt 0) { $fw = $TestWidth }; if ($TestHeight -gt 0) { $fh = $TestHeight }
$form = New-IanitorForm -Title ('Ianitor - ' + $script:Title) -Width $fw -Height $fh
$script:Page = New-IanitorScrollPage $form
$root = $script:Page.Root
# 1398A: "TestDisk" with a small raised amber "i" (drawn, not a character: PE scripts are ASCII)
$h = New-IanitorHeader 'TestDisk'; $h.Location = New-Object System.Drawing.Point(18, 12); $root.Controls.Add($h)
$mark = New-Object System.Windows.Forms.Label; $mark.Text = 'i'; $mark.AutoSize = $true; $mark.BackColor = [System.Drawing.Color]::Transparent
$mark.ForeColor = $IanitorTheme.Amber; $mark.Font = New-Object System.Drawing.Font($IanitorTheme.HeadFont.FontFamily, [float]([Math]::Max(8, $IanitorTheme.HeadFont.Size * 0.55)), [System.Drawing.FontStyle]::Bold)
$mark.Location = New-Object System.Drawing.Point(($h.Right - 2), 10); $root.Controls.Add($mark)
$h.Add_SizeChanged({ $mark.Location = New-Object System.Drawing.Point(($h.Right - 2), 10) }.GetNewClosure())
$sub = New-IanitorLabel -Text 'Find lost partitions and write them back, or mend a broken boot sector. Nothing is written until you confirm it.' -Dim
$sub.Location = New-Object System.Drawing.Point(20, 46); $root.Controls.Add($sub)
# 1421A: the disks are the shared cards in the list below (step 1); here only the two buttons
$again = New-TdButton 'Look again' 'refresh'; $again.Location = New-Object System.Drawing.Point(20, 74); $root.Controls.Add($again)
$imgBtn = New-TdButton 'Open an image file...' 'image'; $imgBtn.Location = New-Object System.Drawing.Point(($again.Right + 4), 74); $root.Controls.Add($imgBtn)
$script:List = New-IanitorCardList -Y 120; $root.Controls.Add($script:List)
$credit = 'Engine: TestDisk by Christophe Grenier (GPL 2), upstream code of 15 Nov 2026 (git 02941e1), built by Ianitor with some additional code patches: a GPT search fix and aids for this window (their source is on the stick in ianitorpe\testdisk). The window is Ianitor''s own.'
[void](Add-IanitorPageFoot -Page $script:Page -Form $form -Credit $credit)
# 1391A: "Open the full TestDisk" in the foot, before the credit
$script:FootCredit = $script:Page.Foot.Controls[0]
$fullBtn = New-TdButton 'Open the full TestDisk' 'console'; $script:Page.Foot.Controls.Add($fullBtn)
$fullBtn.Add_Click({ Open-TdFull })
$fitFoot = {
    $ft = $script:Page.Foot; $cr = $script:FootCredit
    $cx = 22 + $fullBtn.Width + 14
    $cw = [Math]::Max(200, $ft.ClientSize.Width - $cx - 160)
    $cr.AutoSize = $false
    $pref = $cr.GetPreferredSize((New-Object System.Drawing.Size($cw, 0)))
    $cr.Size = New-Object System.Drawing.Size($cw, $pref.Height)
    $nh = [Math]::Max(56, $pref.Height + 20)
    if ($ft.Height -ne $nh) { $ft.Height = $nh }
    $fullBtn.Location = New-Object System.Drawing.Point(22, [int](($ft.ClientSize.Height - $fullBtn.Height) / 2))
    $cr.Location = New-Object System.Drawing.Point($cx, [int](($ft.ClientSize.Height - $cr.Height) / 2))
}
& $fitFoot; $script:Page.Foot.Add_Resize($fitFoot)

$again.Add_Click({ if (Get-TdBusy) { return }; Update-TdPatients; Show-TdView })
$imgBtn.Add_Click({
    if (Get-TdBusy) { return }
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = 'Disk images (*.img;*.dd;*.raw;*.bin;*.001)|*.img;*.dd;*.raw;*.bin;*.001|All files (*.*)|*.*'
    $dlg.Title = 'An image (a sector-by-sector copy) of the disk'
    if ($dlg.ShowDialog() -ne 'OK') { return }
    if ($dlg.FileName -match '\.vhdx?$') { $script:Td.Note = 'A .vhd or .vhdx is not a plain image. Attach it in Disk Generalmajor first; it then shows as a disk here.'; $script:Td.NoteBad = $true; Show-TdView; return }
    $x = New-TdImagePatient -Path $dlg.FileName -Number (100 + $script:TdExtra.Count) -Model ([System.IO.Path]::GetFileName($dlg.FileName))
    Add-TdCard $x
    $script:TdExtra.Add($x); $script:Td.Cur = $x; $script:Td.Folded = $true; Update-TdPatients; Show-TdView
})
$script:Timer = New-Object System.Windows.Forms.Timer; $script:Timer.Interval = 400
$script:Timer.Add_Tick({ Update-TdStatus })
$script:LastW = 0
$form.Add_Resize({ $w = $script:Page.Root.ClientSize.Width; if ([Math]::Abs($w - $script:LastW) -gt 8) { $script:LastW = $w; Show-TdView } })
$form.Add_FormClosing({
    param($s, $e)
    if ($RenderPng -or $RenderAll) { return }
    # 1508: this is also what Effigi's close request ends up in (Close-IanitorWinProcessWindow = the window's own X):
    # idle = it closes; searching = "Stop it and close?", No cancels the close (Effigi then says it did not close and
    # opens no second TestDisk-I); a table write is never stopped half-way: the answer is always "wait"
    if ($script:Td.Step -in @('write', 'writedeep', 'mendmbr', 'verify')) {
        [void](Get-TdAnswer 'TestDisk is writing to the disk. Wait until it has finished, then close.' 'OK' 'Information')
        $e.Cancel = $true; return
    }
    if (Get-TdBusy) {
        $a = Get-TdAnswer 'A search is running. Stop it and close?' 'YesNo' 'Question'
        if ($a -ne 'Yes') { $e.Cancel = $true; return }
        $j = $script:Td.Job
        Stop-TdRun
        Clear-TdRunNote $j
    }
    $script:Timer.Stop()
})
$form.Add_FormClosed({ Clear-TdRunNote $script:Td.Job })

$script:Auto = [bool]$AutoJob
Update-TdPatients
Show-TdView
if ($AutoSearch -and $script:Td.Cur) { Start-TdSearch -Deeper }   # tests only: a search already runs when the window opens

# ---------------------------------------------------------------------------
# Renders (tests only): one state, or all of them in one process. The states use the REAL TestDisk on the test
# images, except "searching" (a run in progress is shown as it is drawn) and "written" (the message only).
# ---------------------------------------------------------------------------

function Invoke-TdWait([int]$Sec = 240) {
    $until = (Get-Date).AddSeconds($Sec)
    while ((Get-TdBusy) -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 100; [System.Windows.Forms.Application]::DoEvents(); if ($script:Td.Job -and (Test-TdJob $script:Td.Job) -ne 'running') { Complete-TdRun } }
}

function Select-TdPatient([int]$Number) {
    for ($i = 0; $i -lt $script:Td.Patients.Count; $i++) {
        if ($script:Td.Patients[$i].Number -eq $Number) { $script:Td.Cur = $script:Td.Patients[$i]; Reset-TdPatient; return }
    }
}

function Get-TdAllText($Ctl) {
    # every label's text under a control, one per line (a test reads what the cards say)
    $out = @()
    foreach ($c in @($Ctl.Controls)) {
        if ($c -is [System.Windows.Forms.Label] -and $c.Text) { $out += ($c.Text -replace "`r`n", ' / ') }
        if ($c -is [System.Windows.Forms.Button] -and $c.Text) { $out += ('[button] ' + $c.Text) }
        if ($c -is [System.Windows.Forms.CheckBox] -and $c.Text) { $out += ('[tick' + $(if ($c.Checked) { ' on' } else { '' }) + '] ' + $c.Text) }
        if ($c.Controls.Count) { $out += @(Get-TdAllText $c) }
    }
    return $out
}

function Write-TdInfo([string]$Png) {
    # tests only: what the window shows, as text beside the picture
    $h = $script:Td.Hand
    $cards = @($script:List.Controls | ForEach-Object { if ($_ -is [System.Windows.Forms.Panel]) { @(Get-TdAllText $_) } })
    $lines = @(('HandState=' + $(if ($h) { $h.State } else { 'none' })), ('Chosen=' + $(if ($script:Td.Cur) { $script:Td.Cur.Number } else { 'none' })),
               ('Folded=' + [bool]($script:Td.Folded -and $h -and $h.Fold)), ('Line=' + $(if ($h) { $h.Line } else { '' })), ('Note=' + $script:Td.Note),
               ('EffigiArgs=' + $script:Td.Args), 'Text:') + $cards
    [System.IO.File]::WriteAllLines(($Png + '.info.txt'), [string[]]$lines)
}

function Set-TdRenderState([string]$State) {
    if ($State -eq 'handoff') { Show-TdView; return }   # as it was opened (-Disk / -DiskKey / -From), nothing chosen for it
    $n = @{ list = 1; smartwarn = 2; searching = 1; found = 1; files = 1; confirm = 1; written = 1; healthy = 4; bootbad = 3; nothing = 1 }[$State]
    if ($RenderPatient -ge 0 -and $State -in @('list', 'auto')) { $n = $RenderPatient }
    Select-TdPatient $n
    $script:Td.Folded = ($State -ne 'list')   # the first picture shows the whole list; the others the chosen disk and "Change disk..."
    switch ($State) {
        'searching' { Start-TdSearch -Deeper; [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 900; Update-TdStatus; Show-TdView }
        'found'     { Start-TdSearch; Invoke-TdWait }
        'files'     { Start-TdSearch; Invoke-TdWait; Start-TdFiles @($script:Td.Result.Proposed)[0]; Invoke-TdWait }
        'confirm'   { Start-TdSearch; Invoke-TdWait }
        'written'   { Start-TdSearch; Invoke-TdWait
                      $script:Td.Backup = [pscustomobject]@{ Folder = (Join-Path $script:Work 'partbackups\20261204-140211-disk1-lostgpt'); CanRestore = $false }
                      $script:Td.Done = [pscustomobject]@{ Ok = $true; Text = 'Written and read back: the partition table now holds every partition TestDisk found. Restart the PC from its own disk to check that Windows sees them.'; What = 'write'; Checked = $true }
                      $script:Td.Result = [pscustomobject]@{ Current = @($script:Td.Result.Proposed | ForEach-Object { $x = $_.PSObject.Copy(); $x.No = 1; $x }); Proposed = @($script:Td.Result.Proposed); Found = @($script:Td.Result.Found) } }
        'healthy'   { Start-TdSearch; Invoke-TdWait }
        'bootbad'   { Start-TdSearch; Invoke-TdWait }
        'nothing'   { Start-TdSearch; Invoke-TdWait; $script:Td.Result = [pscustomobject]@{ Current = @(); Proposed = @(); Found = @() }; $script:Td.Kind = 'deeper' }
    }
    Show-TdView
}

function Save-TdRender([string]$Png) {
    [System.Windows.Forms.Application]::DoEvents()
    $bmp = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
    $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
    $bmp.Save($Png, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
}

function Invoke-TdScrollTo([int]$Card) {
    # card numbers count the disk list as card 0 (it is one panel, not a card of the page): step 3 = card 2
    $cards = @($script:List.Controls | Where-Object { $_ -is [System.Windows.Forms.FlowLayoutPanel] })
    $i = $Card - 1
    if ($i -ge 0 -and $cards.Count -gt $i) { $root.AutoScrollPosition = New-Object System.Drawing.Point(0, [Math]::Max(0, $script:List.Top + $cards[$i].Top - 10)) }
}

# see SetUnhandledExceptionMode above: any error in a click, a timer tick or a paint lands here, not in .NET's box.
# In a test run the window also closes, with the error beside the picture, so the test fails instead of hanging.
[System.Windows.Forms.Application]::add_ThreadException({
    param($s, $e)
    Write-TdError $e.Exception ''
    if ($RenderPng -or $RenderAll) {
        try { $ep = $(if ($RenderPng) { $RenderPng } else { Join-Path $RenderAll 'testdisk' }); [System.IO.File]::AppendAllText(($ep + '.error.txt'), $e.Exception.ToString() + "`r`n") } catch { }
        try { $form.Close() } catch { }
    }
})

if ($RenderPng -or $RenderAll) {
    $form.ShowInTaskbar = $false
    $form.Add_Shown({
      try {
        if ($RenderAll) {
            foreach ($st in @('list', 'smartwarn', 'searching', 'found', 'files', 'confirm', 'written', 'healthy', 'bootbad', 'nothing')) {
                $root.AutoScrollPosition = New-Object System.Drawing.Point(0, 0)
                Set-TdRenderState $st; [System.Windows.Forms.Application]::DoEvents()
                if ($st -eq 'searching') { Save-TdRender (Join-Path $RenderAll ('testdisk-' + $st + '.png')); Stop-TdRun; Invoke-TdWait 20; continue }
                if ($st -eq 'confirm') { [void](Show-TdConfirm -Render -Png (Join-Path $RenderAll 'testdisk-confirm.png')); continue }
                if ($st -in @('files', 'written', 'bootbad')) { Invoke-TdScrollTo 2 }
                Save-TdRender (Join-Path $RenderAll ('testdisk-' + $st + '.png'))
            }
        } elseif ($AutoJob) {
            Set-TdRenderState 'auto'
            # tests: what notes the run leaves while it works (1426A): 'tool:Number:writes' for each, read right after the start
            $seeNotes = { @(Get-ChildItem -LiteralPath (Get-IanitorInUseDir) -Filter 'disk*.json' -ErrorAction SilentlyContinue | ForEach-Object { try { $n = [IO.File]::ReadAllText($_.FullName) | ConvertFrom-Json; ([string]$n.Tool + ':' + [string]$n.Number + ':' + [string]$n.Writes + ':' + [string]$n.Doing) } catch { } }) -join ' | ' }
            Start-TdSearch; $dur1 = & $seeNotes; Invoke-TdWait
            $sum = [ordered]@{ Found = @(@($script:Td.Result.Proposed) | ForEach-Object { [string]$_.Start + '/' + $_.Size }) -join ' '; NotesSearch = $dur1; NotesAfterSearch = (& $seeNotes) }
            if ($AutoJob -eq 'write') {
                Start-TdWrite; $sum.NotesWrite = (& $seeNotes); Invoke-TdWait; $sum.NotesAfterWrite = (& $seeNotes)
                $sum.Wrote = [bool]($script:Td.Done -and $script:Td.Done.Ok -and $script:Td.Done.Checked)
                $sum.After = @(@($script:Td.Result.Current) | ForEach-Object { [string]$_.Start + '/' + $_.Size }) -join ' '
                $sum.Backup = $(if ($script:Td.Backup) { $script:Td.Backup.Folder } else { '' })
                # after the write "Show files" must list the partition's top folder (VM round 1: it showed nothing)
                $fq = @(@($script:Td.Result.Proposed) | Where-Object { $_.Fs -eq 'NTFS' -or (Get-TdCurrentNo $_) -gt 0 })[0]
                if ($fq) { Start-TdFiles $fq; Invoke-TdWait; $sum.FilesAfterWrite = @(@($script:Td.Files) | ForEach-Object { $_.Name }) -join ',' ; $sum.FilesShown = [bool]($script:Td.FilesFor -and $null -ne $script:Td.Files); $sum.FilesNote = $script:Td.Note }
            } elseif ($AutoJob -eq 'rebuildbs') {
                # 1556A: both boot sectors gone: dry run (files shown, nothing written), then the write, then read back
                $q = @((@($script:Td.Result.Proposed) + @($script:Td.Result.Current)) | Where-Object { (Test-TdMaybeNtfs $_) -and (Get-TdBootState $_).Primary -eq 'bad' -and (Get-TdBootState $_).Backup -eq 'bad' })[0]
                $sum.Shown = [bool]$q
                if ($q) {
                    Start-TdBsRebuild $q; $sum.BusyStep = $script:Td.Step; Invoke-TdWait
                    $pl = Get-TdBsPlanCached $q
                    $sum.PlanText = $(if ($pl) { $pl.Text } else { '' }); $sum.PlanFiles = $(if ($pl) { @(@($pl.Files) | ForEach-Object { $_.Name }) -join ',' } else { '' }); $sum.CanWrite = [bool]($pl -and $pl.CanWrite)
                    $sum.BootAfterDry = (Get-TdNtfsBootState -Target $script:Td.Cur.Source -Start $q.Start -Length $q.Size).Primary
                    if ($sum.CanWrite) { Start-TdBsWrite $q; Invoke-TdWait }
                    $sum.Rebuilt = [bool]($script:Td.Done -and $script:Td.Done.Ok -and $script:Td.Done.What -eq 'rebuildbs')
                    $sum.BootNow = (Get-TdNtfsBootState -Target $script:Td.Cur.Source -Start $q.Start -Length $q.Size).Primary
                }
            } elseif ($AutoJob -eq 'copyfiles') {
                # 1557B: Show files, tick a folder, copy it (IANITOR_TEST_COPYDEST is the destination), then Show deleted files
                $q = @(@($script:Td.Result.Proposed) | Where-Object { $_.Fs -eq 'NTFS' -or (Get-TdCurrentNo $_) -gt 0 })[0]
                $sum.Shown = [bool]$q
                if ($q) {
                    Start-TdFiles $q; Invoke-TdWait
                    $sum.Files = @(@($script:Td.Files) | ForEach-Object { $_.Name }) -join ','
                    $first = @($script:Td.Files | Where-Object { $_.Dir -and $_.Name -ne 'System Volume Information' })[0]
                    if ($first) { $script:Td.FileTicks[(Get-TdFileKey $first 'FileTicks')] = $true }
                    Show-TdView; $sum.ViewText = (@($script:List.Controls | ForEach-Object { if ($_ -is [System.Windows.Forms.Panel]) { @(Get-TdAllText $_) } }) -join "`n")
                    Start-TdCopy $q; $sum.CopyStep = $script:Td.Step; Invoke-TdWait
                    $sum.CopyNote = $script:Td.Note; $sum.CopyBad = [bool]$script:Td.NoteBad
                    $sum.Dest = @(Get-ChildItem -LiteralPath $env:IANITOR_TEST_COPYDEST -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object { $_.Name }) -join ','
                    Start-TdDeleted $q; $sum.DelStep = $script:Td.Step; Invoke-TdWait
                    $sum.DeletedCount = @($script:Td.Deleted | Where-Object { $_ }).Count; $sum.DeletedFor = $script:Td.DeletedFor
                    Show-TdView; $sum.ViewText2 = (@($script:List.Controls | ForEach-Object { if ($_ -is [System.Windows.Forms.Panel]) { @(Get-TdAllText $_) } }) -join "`n")
                }
            } elseif ($AutoJob -eq 'mendmft') {
                $q = @(@($script:Td.Result.Proposed) | Where-Object { $_.Fs -eq 'NTFS' })[0]
                $sum.Shown = [bool]($q -and (Get-TdMftCached $q).Differ)
                if ($sum.Shown) { Start-TdMftMend $q }
                $sum.MftMended = [bool]($script:Td.Done -and $script:Td.Done.Ok -and $script:Td.Done.What -eq 'mendmft')
                if ($q) { $sum.MftDiffer = [bool](Get-TdMftState -Target $script:Td.Cur.Source -Start $q.Start -Length $q.Size).Differ }
            } else {
                $q = @(@($script:Td.Result.Proposed) | Where-Object { $_.BackupBoot -or ((Get-TdBootState $_).Primary -eq 'bad') })[0]
                if ($q) { Start-TdMend $q; Invoke-TdWait }
                $sum.Mended = [bool]($script:Td.Done -and $script:Td.Done.Ok -and $script:Td.Done.What -eq 'mend')
                if ($q) { $sum.BootNow = (Get-TdNtfsBootState -Target $script:Td.Cur.Source -Start $q.Start -Length $q.Size).Primary }
            }
            $sum.Done = $(if ($script:Td.Done) { $script:Td.Done.Text } else { '' }); $sum.Note = $script:Td.Note
            [System.IO.File]::WriteAllText(($RenderPng + '.json'), ($sum | ConvertTo-Json -Depth 4))
            Show-TdView; [System.Windows.Forms.Application]::DoEvents(); Invoke-TdScrollTo 2
            Save-TdRender $RenderPng
        } else {
            Set-TdRenderState $RenderState; [System.Windows.Forms.Application]::DoEvents()
            if ($script:Test -and $env:IANITOR_TEST_COPYFIRST -and $script:Td.Cur) { Open-TdEffigi }   # test hook: press "Copy it first"
            if ($script:Test -and $env:IANITOR_TEST_THROW) {
                # test hook: an error inside a timer tick, as a click or a paint would raise it; it must reach the
                # handler (log + note line), never .NET's own box
                $script:TdThrow = New-Object System.Windows.Forms.Timer; $script:TdThrow.Interval = 50
                $script:TdThrow.Add_Tick({ $script:TdThrow.Stop(); throw ('test error from a timer tick: ' + $env:IANITOR_TEST_THROW) })
                $script:TdThrow.Start()
                $until = (Get-Date).AddSeconds(2); while ((Get-Date) -lt $until) { Start-Sleep -Milliseconds 50; [System.Windows.Forms.Application]::DoEvents() }
            }
            if ($RenderState -eq 'confirm') { [void](Show-TdConfirm -Render -Png $RenderPng) } else { Save-TdRender $RenderPng; Write-TdInfo $RenderPng }
            if (Get-TdBusy) { $j = $script:Td.Job; Stop-TdRun; Clear-TdRunNote $j }
        }
      } catch { $ep = $(if ($RenderPng) { $RenderPng } else { Join-Path $RenderAll 'testdisk' }); [System.IO.File]::WriteAllText(($ep + '.error.txt'), ($_ | Out-String) + $_.ScriptStackTrace) }
      $form.Close()
    })
    [void]$form.ShowDialog(); if ($RenderAll) { "wrote $RenderAll" } else { "wrote $RenderPng" }; return
}

[void]$form.ShowDialog()
