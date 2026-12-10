<#
  ianitor-unformat.ps1 - Salvage (recover formatted disk): get the files back from a disk that was formatted by mistake.
  Decisions 808A-819A (Erlend, 3 Dec 2026). One window, steps top to bottom (810A): 1 Patient, 2 Scan, 3 What was
  found, 4 Restore to, 5 Second try: PhotoRec.

  - The engine is RecuperaBit (GPL-3, pure Python, unchanged), driven by our worker <stick>\ianitorpe\recuperabit\
    ianitor_unformat.py on the stick's PEroxide Python (809A). The worker only ever READS the patient.
  - 811B: SMART first (Windows Storage API, IanitorHealth.ps1); warning signs = plain words + "Copy it first" /
    "Scan it anyway". 812A: an SSD is warned about, then scanned. 813B: a patient with no NTFS says what it is, with
    a PhotoRec button.
  - 814C: a tree with tick boxes, everything ticked at the start, a filter row All / Pictures / Documents / Video /
    Other with counts. 815A: folders whose names were lost are "Lost folder 1, 2 ..." with a hint of what is inside.
  - 816A: restored to a new folder on the stick (<stick>\ianitorpe\recovered\<Disk>-<ddMM-HHmm>) when it has room;
    Change = another disk; the patient itself is refused. Files the engine could not restore get NO empty file; they are
    named in red, and a report goes beside the files. Open in Dossier.
  - 817A: "Try PhotoRec for the rest": PhotoRec on the right partition, with the common file types only, waited for
    until it has really finished (its Windows build returns before its files are written), listed by kind.
  - 819A: progress, time left, Stop; the scan is saved on the stick as it goes; after a restart the window offers to
    go on from where it was.

  - Disk suite part 3 (4 Dec 2026): the disks are the shared cards and list (1421A, IanitorDiskCard.ps1); -Disk N
    [-DiskKey K] [-From tool] opens it on that disk (1519 built here: the shared hand-off check, 1500 1501, "Change
    disk..." 1425A); the scan, the restore and PhotoRec write an in-use note (1426A 1503: this window writes it with the
    PID of the process that does the work, so the Python worker needs no note code of its own); the restore refuses a
    target disk another tool is working on, and notes the target as written to; "Copy it first" opens Effigi with the
    disk and -From unformat (1427A 1508); the window closes cleanly on Effigi's close request (1508); sizes and refusal
    words are the shared ones (1506 1507).

  Modes:
    ianitor-unformat.ps1                         the window (-Disk <n> [-DiskKey <k>] [-From <tool>] [-FromPid <pid>])
    ianitor-unformat.ps1 -Probe                  no window: the patients and what is on them (read only)
    Test only (never a real disk):
    -Images <json>        patients whose "disk" is an image file: [{Number, Model, Bus, Media, Serial, Health,
                          ReadUnc, Wear, Image}]
    -RenderPng <png> [-RenderState ...] [-RenderTree <tree file>] [-RenderPatient N] [-TestWidth W] [-TestHeight H]
                          draw one made-up state and exit
    -RenderAll <folder>   draw every state to <folder>\unformat-<state>.png in ONE process (needs -Images, -RenderTree)
    -AutoJob scan|restore|photorec|all  (with -Images -RenderPng) runs the real worker / PhotoRec through the window,
                          waits for it and draws the result
    -Python <exe> -Worker <py> -PhotoRec <exe> -WorkDir <dir> -TargetDir <dir>

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1, IanitorCommon.ps1, IanitorHealth.ps1 and IanitorWipe.ps1
  (Viper's disk list). ASCII only.
#>
[CmdletBinding()]
param(
    [switch]$Probe,
    [string]$Images,
    [string]$RenderPng,
    [ValidateSet('list', 'smartwarn', 'ssd', 'nonntfs', 'resume', 'scanning', 'found', 'filtered', 'restoring', 'restored', 'photorec', 'photorecdone', 'auto', 'handoff')]
    [string]$RenderState = 'list',
    [string]$RenderTree,
    [string]$RenderAll,
    [int]$RenderPatient = -1,
    [int]$TestWidth = 0,
    [int]$TestHeight = 0,
    [ValidateSet('', 'scan', 'restore', 'photorec', 'all')]
    [string]$AutoJob = '',
    [string]$Python,
    [string]$Worker,
    [string]$PhotoRec,
    [string]$WorkDir,
    [string]$TargetDir,
    # 1519 1501: the disk to work on, and its key from the sender (Get-IanitorDiskKeyArg); another disk under that number
    # is refused
    [int]$Disk = -1,
    [string]$DiskKey = '',
    # 1427A 1508: the tool that sent the disk here (and its process, passed by Start-IanitorDiskTool)
    [ValidateSet('', 'disk-general', 'effigi', 'footgun', 'fakecheck', 'unformat', 'testdisk')]
    [string]$From = '',
    [int]$FromPid = 0,
    # test only (with -Images): a scan starts at once, so a test can ask the window to close while it runs
    [switch]$AutoScan
)
if (($AutoJob -or $RenderAll -or $AutoScan) -and -not $Images) { throw '-AutoJob, -AutoScan and -RenderAll are for tests: they need -Images.' }
if ($AutoJob -and -not $RenderPng) { throw '-AutoJob needs -RenderPng.' }

$ErrorActionPreference = 'Stop'
$script:UfShared = $PSScriptRoot
if (-not (Test-Path (Join-Path $script:UfShared 'IanitorTheme.ps1'))) { $script:UfShared = Join-Path (Split-Path -Parent $PSScriptRoot) 'owntools' }
. (Join-Path $script:UfShared 'IanitorTheme.ps1')
. (Join-Path $script:UfShared 'IanitorCommon.ps1')
. (Join-Path $script:UfShared 'IanitorDiskShared.ps1')   # 1421A 1426A 1427A: the disk suite's shared logic
. (Join-Path $script:UfShared 'IanitorDiskCard.ps1')     # 1421A 1425A: the shared disk card and list
$hl = Join-Path $script:UfShared 'IanitorHealth.ps1'; if (Test-Path -LiteralPath $hl) { . $hl }
$wipeLib = Join-Path $PSScriptRoot 'IanitorWipe.ps1'
if (-not (Test-Path -LiteralPath $wipeLib)) { $wipeLib = Join-Path (Split-Path -Parent $PSScriptRoot) 'footgun\IanitorWipe.ps1' }
. $wipeLib
# 1439A: the PhotoRec engine shared with PhotoRec-I (step 5). Without it step 5 says PhotoRec is not in this build.
$script:PrLib = Join-Path $script:UfShared 'IanitorPhotoRec.ps1'
if (Test-Path -LiteralPath $script:PrLib) { . $script:PrLib } else { $script:PrLib = '' }

$script:Test = [bool]$Images
if ($Images) { $Images = (Resolve-Path -LiteralPath $Images).Path }
$script:IsPe = Test-FgIsPe
if (-not $WorkDir) { $WorkDir = $(if ($script:IsPe) { Join-Path $env:SystemRoot 'Temp\ianitor-unformat' } else { Join-Path ([System.IO.Path]::GetTempPath()) 'ianitor-unformat' }) }
$script:Work = $WorkDir
if (-not (Test-Path -LiteralPath $script:Work)) { [void](New-Item -ItemType Directory -Path $script:Work -Force) }
$script:Inv = [System.Globalization.CultureInfo]::InvariantCulture

# ---------------------------------------------------------------------------
# Where things are
# ---------------------------------------------------------------------------

function Get-UfStick { $s = $null; try { $s = Find-IanitorStick } catch { }; return $s }

function Get-UfPython {
    if ($Python) { return $Python }
    $s = Get-UfStick
    if ($s) { $p = $s + '\ianitorpe\peroxide\engine\python.exe'; if (Test-Path -LiteralPath $p) { return $p } }
    $c = Get-Command python.exe -ErrorAction SilentlyContinue
    if ($c) { return $c.Source }
    return ''
}

function Get-UfWorker {
    if ($Worker) { return $Worker }
    $s = Get-UfStick
    if ($s) { $p = $s + '\ianitorpe\recuperabit\ianitor_unformat.py'; if (Test-Path -LiteralPath $p) { return $p } }
    $p = Join-Path (Split-Path -Parent $PSScriptRoot) 'recuperabit\ianitor_unformat.py'
    if (Test-Path -LiteralPath $p) { return $p }
    return ''
}

function Get-UfPhotoRec {
    if (-not $script:PrLib) { return '' }   # no engine, no step 5
    if ($PhotoRec) { return $PhotoRec }
    foreach ($p in @('X:\Program Files\TestDisk\photorec_win.exe')) { if (Test-Path -LiteralPath $p) { return $p } }
    return ''
}

function Get-UfScanDir {
    # 819A: the scan's save file lives on the stick, so it survives a restart
    if ($script:Test) { $d = Join-Path $script:Work 'scans' }
    else { $s = Get-UfStick; $d = $(if ($s) { $s + '\ianitorpe\recovered\scans' } else { Join-Path $script:Work 'scans' }) }
    if (-not (Test-Path -LiteralPath $d)) { try { [void](New-Item -ItemType Directory -Path $d -Force) } catch { } }
    return $d
}

function Get-UfRecoveredRoot {
    if ($TargetDir) { return $TargetDir }
    if ($script:Test) { return (Join-Path $script:Work 'recovered') }
    $s = Get-UfStick
    if ($s) { return ($s + '\ianitorpe\recovered') }
    return ''
}

# 1506: sizes only through the shared size function (binary units, a dot on every PC); the tool's own size function is gone

function Format-UfLeft($Sec) {
    if ($null -eq $Sec) { return 'working out the time left' }
    $s = [double]$Sec
    if ($s -lt 60) { return 'less than a minute left' }
    if ($s -lt 3600) { return ('about ' + [Math]::Ceiling($s / 60) + ' min left') }
    return ('about ' + [Math]::Floor($s / 3600) + ' h ' + [Math]::Round(($s % 3600) / 60) + ' min left')
}

function Get-UfSafeId([string]$T) { return (($T -replace '[^A-Za-z0-9._-]', '_') -replace '_+', '_').Trim('_') }

# ---------------------------------------------------------------------------
# Patients
# ---------------------------------------------------------------------------

$script:UfExtra = New-Object System.Collections.Generic.List[object]   # image files added with "Scan an image file"

function New-UfImagePatient([string]$Path, [int]$Number, [string]$Model, [string]$Bus = 'Image', [string]$Media = '', [string]$Serial = '', [string]$Health = '', $ReadUnc = $null, $Wear = $null) {
    $len = [int64](Get-Item -LiteralPath $Path).Length
    return [pscustomobject]@{ Number = $Number; Model = $Model; Size = $len; Bus = $Bus; Media = $Media; Serial = $Serial
        Source = $Path; Kind = 'image'; Refuse = @(); Health = $Health; ReadUnc = $ReadUnc; Wear = $Wear; CountersOk = ($null -ne $ReadUnc)
        Id = ('image-' + (Get-UfSafeId ([System.IO.Path]::GetFileName($Path) + $(if ($Serial) { '-' + $Serial } else { '' }))) + '-' + $len); Probe = $null; Card = $null }
}

function Convert-UfRefuse([string]$Text) {
    # 1507: Viper's refusal sentences (made for wiping) as the shared words; 'IanitorPE stick' stays the one name
    if ($Text -match 'IanitorPE stick') { return (Get-IanitorWhy -Reason stick) }
    if ($Text -match 'started from this disk') { return (Get-IanitorWhy -Reason source) }
    if ($Text -match 'running Ianitor') { return (Get-IanitorWhy -Reason running) }
    if ($Text -match 'No media|no card or disk') { return (Get-IanitorWhy -Reason nomedia) }
    return ($Text -replace ', so Viper cannot tell', ', so this tool cannot tell')
}

function Add-UfCard($P, $Ids = @{}, $Disk = $null) {
    # 1421A 1500: the disk as the shared card, the hand-off check and the in-use notes see it. A real image file has no
    # disk number to note or pass on; its card says what it is.
    $di = $null; if ($Ids -and $Ids.ContainsKey([int]$P.Number)) { $di = $Ids[[int]$P.Number] }
    $c = [pscustomobject]@{ Number = [int]$P.Number; Model = [string]$P.Model; Size = [int64]$P.Size; Serial = [string]$P.Serial; Bus = [string]$P.Bus
        Media = [string]$P.Media; UniqueId = $(if ($Disk) { [string]$Disk.UniqueId } else { '' }); Style = $(if ($di) { [string]$di.Style } else { '' })
        DiskGuid = $(if ($di) { [string]$di.Guid } else { '' }); Signature = $(if ($di) { $di.Signature } else { $null })
        SectorSize = $(if ($Disk -and [int]$Disk.SectorSize -gt 0) { [int]$Disk.SectorSize } else { 512 })
        Partitions = $(if ($P.PSObject.Properties['Parts']) { @($P.Parts) } else { @() })
        TableNote = $(if ($P.Kind -eq 'image' -and -not $script:Test) { 'image file' } else { '' }) }
    Add-Member -InputObject $P -NotePropertyName Card -NotePropertyValue $c -Force
}

function Get-UfDiskPatientId {
    # the patient's Id names its scan files. Finding 9 (3 Dec round): two disks with no serial and the same model and
    # size had ONE Id, so disk 5 showed disk 4's finished scan, and a restore would have read disk 5 at disk 4's file
    # places. Without a serial the Id is the disk's own ID (GPT GUID / MBR signature, which a quick format keeps) plus
    # a hash of the partition layout and Windows' unique id (and, for a disk with no table and no unique id, where it
    # is plugged in): what the tech sees in the list is what the tool matches on.
    param([string]$Serial, [string]$Model, [int64]$Size, $DiskId, [string]$Layout = '')
    if ($Serial.Trim()) { return ('disk-' + (Get-UfSafeId $Serial.Trim()) + '-' + $Size) }
    $key = 'raw'; $short = 'notable'; $uid = ''; $loc = ''
    if ($DiskId) { $key = [string]$DiskId.Key; $short = ([string]$DiskId.Short -replace '\s', ''); $uid = [string]$DiskId.UniqueId; $loc = [string]$DiskId.Location }
    $what = $key + '|' + $Layout + '|' + $uid; if ($key -eq 'raw' -and -not $uid) { $what += ('|' + $loc) }
    $md5 = [System.Security.Cryptography.MD5]::Create()
    $hx = -join ($md5.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($what)) | Select-Object -First 4 | ForEach-Object { $_.ToString('x2') })
    $md5.Dispose()
    return ('disk-' + (Get-UfSafeId $Model) + '-' + $Size + '-' + (Get-UfSafeId $short) + '-' + $hx)
}

function Get-UfDiskLine($P, [switch]$Tail) {
    # finding 5: the disk's own ID and layout, the same words in every Ianitor disk picker (IanitorCommon.ps1)
    if ($P.Kind -ne 'disk') { return '' }
    return (Format-IanitorDiskLine -Number $P.Number -Model $P.Model -SizeText (Format-IanitorDiskSize $P.Size) -Bus $P.Bus -Id $P.DiskId -Partitions $P.Parts -Serial ([string]$P.Serial) -Tail:$Tail)
}

function Get-UfPatients {
    $out = New-Object System.Collections.Generic.List[object]
    if ($script:Test) {
        $entries = Get-Content -LiteralPath $Images -Raw | ConvertFrom-Json
        foreach ($e in $entries) {
            $p = New-UfImagePatient -Path ([string]$e.Image) -Number ([int]$e.Number) -Model ([string]$e.Model) -Bus ([string]$e.Bus) -Media ([string]$e.Media) -Serial ([string]$e.Serial) -Health ([string]$e.Health) -ReadUnc $e.ReadUnc -Wear $e.Wear
            if ($e.Size) { $p.Size = [int64]$e.Size }   # a picture can claim a real-looking size
            # a test picture can name the stick / running / source disk by "Refuse" ('stick', 'source', 'running', 'nomedia')
            if ($e.Refuse) { $p.Refuse = @(@($e.Refuse) | ForEach-Object { $w = Get-IanitorWhy -Reason ([string]$_); if ($w) { $w } else { [string]$_ } }) }
            Add-UfCard $p
            $out.Add($p)
        }
    } else {
        $health = @{}
        if (Get-Command Get-HealthModel -ErrorAction SilentlyContinue) { try { foreach ($h in @(Get-HealthModel)) { $health[[string]$h.Number] = $h } } catch { } }
        $ids = @{}; if (Get-Command Get-IanitorDiskIds -ErrorAction SilentlyContinue) { $ids = Get-IanitorDiskIds }
        foreach ($d in @(Get-FgDisks -NoProbe -NoHive)) {
            # Viper's refusals are for wiping; reading refuses only the stick, the running Ianitor and its source disk
            $ref = @(@($d.Refuse) | Where-Object { $_ -match 'IanitorPE stick|running Ianitor|started from this disk|could not be read|No media' } | ForEach-Object { Convert-UfRefuse ([string]$_) })
            if (-not $script:IsPe) { $ref += 'Outside IanitorPE only image files can be scanned here: use "Scan an image file".' }
            $h = $health[[string]$d.Number]
            $di = $ids[[int]$d.Number]
            $pp = [pscustomobject]@{ Number = [int]$d.Number; Model = [string]$d.Model; Size = [int64]$d.Size; Bus = [string]$d.Bus
                Media = [string]$d.Media; Serial = [string]$d.Serial; Source = ('\\.\PhysicalDrive' + [int]$d.Number); Kind = 'disk'
                Refuse = $ref; Health = $(if ($h) { [string]$h.Health } else { '' }); ReadUnc = $(if ($h) { $h.ReadUnc } else { $null })
                Wear = $(if ($h) { $h.Wear } else { $null }); CountersOk = $(if ($h) { [bool]$h.CountersOk } else { $false })
                Id = (Get-UfDiskPatientId -Serial ([string]$d.Serial) -Model ([string]$d.Model) -Size ([int64]$d.Size) -DiskId $di -Layout (Get-FgLayoutKey $d))
                DiskId = $di; Parts = @($d.Partitions); Probe = $null; Card = $null }
            Add-UfCard $pp $ids $d
            $out.Add($pp)
        }
    }
    foreach ($x in $script:UfExtra) { $out.Add($x) }
    return $out.ToArray()
}

function Get-UfHealth($P) {
    # 811B: plain words from SMART (Windows Storage API). Level ok | warn | unknown
    $lines = @()
    if ($P.Health -and $P.Health -notin @('Healthy', 'OK')) { $lines += ('Windows reports this disk''s health as "' + $P.Health + '".') }
    if ($null -ne $P.ReadUnc -and [int]$P.ReadUnc -gt 0) { $lines += ([string]$P.ReadUnc + ' read errors the disk could not correct (SMART).') }
    if ($null -ne $P.Wear -and [int]$P.Wear -ge 90) { $lines += ([string]$P.Wear + ' % of its life is used (SMART).') }
    if ($lines.Count) { return @{ Level = 'warn'; Lines = $lines } }
    if ($P.Kind -eq 'image' -and -not $P.Health) { return @{ Level = 'image'; Lines = @('An image file: reading it cannot harm a disk.') } }
    if (-not $P.Health) { return @{ Level = 'unknown'; Lines = @('Its health (SMART) could not be read. A scan reads the whole disk once.') } }
    $t = 'Health (SMART): no warning signs.'; if (-not $P.CountersOk) { $t = 'Health: Windows says healthy (the detailed SMART counters could not be read).' }
    return @{ Level = 'ok'; Lines = @($t) }
}

# ---------------------------------------------------------------------------
# The worker
# ---------------------------------------------------------------------------

function Get-UfSizeArgs($P) { if ($P.Kind -eq 'disk') { return @('--size', [string][int64]$P.Size) }; return @() }

function Join-UfArgs([string[]]$A) {
    # one command line for ProcessStartInfo; quotes round every argument (a trailing backslash is doubled before it)
    return (($A | ForEach-Object { '"' + ($_ -replace '(\\+)$', '$1$1') + '"' }) -join ' ')
}

function Start-UfProcess([string]$Exe, [string[]]$A, [string]$Dir = '') {
    $si = New-Object System.Diagnostics.ProcessStartInfo
    $si.FileName = $Exe; $si.Arguments = (Join-UfArgs $A); $si.UseShellExecute = $false; $si.CreateNoWindow = $true
    if ($Dir) { $si.WorkingDirectory = $Dir }
    return [System.Diagnostics.Process]::Start($si)
}

function Invoke-UfProbe($P) {
    # the partition table and file systems: a few sectors, a second or two. Result cached on the patient.
    if ($P.Probe) { return $P.Probe }
    $py = Get-UfPython; $wk = Get-UfWorker
    if (-not $py -or -not $wk) { return [pscustomobject]@{ Error = 'The scan engine is not on this stick (peroxide\engine and recuperabit).'; partitions = @() } }
    $st = Join-Path $script:Work ('probe-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.json')
    $pr = Start-UfProcess $py (@('-I', $wk, 'probe', [string]$P.Source) + (Get-UfSizeArgs $P) + @('--status', $st))
    if (-not $pr.WaitForExit(30000)) { try { $pr.Kill() } catch { }; return [pscustomobject]@{ Error = 'Reading the partition table took too long.'; partitions = @() } }
    $r = $null; try { $r = (Get-Content -LiteralPath $st -Raw | ConvertFrom-Json) } catch { }
    Remove-Item -LiteralPath $st -Force -ErrorAction SilentlyContinue
    if (-not $r -or $r.state -ne 'done') { $m = 'unknown'; if ($r) { $m = [string]$r.message }; return [pscustomobject]@{ Error = ('The disk could not be read: ' + $m); partitions = @() } }
    $P.Probe = $r.result
    return $P.Probe
}

function Get-UfNtfsParts($Pr) { return @(@($Pr.partitions) | Where-Object { [string]$_.fs -eq 'NTFS' }) }

function Get-UfMainPart($Pr) {
    # the partition PhotoRec should dig in: the NTFS one, else the biggest with a file system or data on it
    $n = @(Get-UfNtfsParts $Pr | Sort-Object { [int64]$_.size } -Descending)
    if ($n.Count) { return $n[0] }
    $c = @(@($Pr.partitions) | Where-Object { [string]$_.fs -ne 'empty' -and [string]$_.type -notmatch 'reserved|EFI system' } | Sort-Object { [int64]$_.size } -Descending)
    if ($c.Count) { return $c[0] }
    return $null
}

function Get-UfStatePaths($P) {
    $d = Get-UfScanDir
    return @{ State = (Join-Path $d ($P.Id + '.state')); Side = (Join-Path $d ($P.Id + '.state.json')); Tree = (Join-Path $d ($P.Id + '.tree'))
              Owner = (Join-Path $d ($P.Id + '.owner.json')) }
}

function Get-UfOwnerKey($P) {
    # what the owner file must match: the disk's own ID and its layout (an image: its name and size, in the Id)
    if ($P.Kind -ne 'disk') { return '' }
    $k = ''; if ($P.DiskId) { $k = [string]$P.DiskId.Key }
    return ($k + '|' + (Get-FgLayoutKey ([pscustomobject]@{ Style = $(if ($P.DiskId) { [string]$P.DiskId.Style } else { '' }); Partitions = @($P.Parts) })))
}

function Save-UfOwner($P) {
    # finding 9: the scan files say whose they are; Get-UfSaved checks it before "Go on" or a saved tree is offered
    $sp = Get-UfStatePaths $P
    $o = [ordered]@{ id = [string]$P.Id; key = (Get-UfOwnerKey $P); model = [string]$P.Model; size = [int64]$P.Size; serial = [string]$P.Serial
                     short = $(if ($P.DiskId) { [string]$P.DiskId.Short } else { '' }); written = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') }
    try { [System.IO.File]::WriteAllText($sp.Owner, ($o | ConvertTo-Json -Compress), [System.Text.Encoding]::ASCII) } catch { }
}

function Test-UfOwner($P) {
    # '' when the saved scan files belong to this patient, else why not
    $sp = Get-UfStatePaths $P
    if (-not (Test-Path -LiteralPath $sp.Owner)) {
        # a scan saved before the owner file existed: trusted only when the Id comes from a serial number
        if ($P.Kind -eq 'disk' -and -not ([string]$P.Serial).Trim()) { return 'it was saved without the disk''s ID' }
        return ''
    }
    try { $o = Get-Content -LiteralPath $sp.Owner -Raw | ConvertFrom-Json } catch { return 'its owner file could not be read' }
    if ([string]$o.id -ne [string]$P.Id) { return 'it belongs to another disk' }
    if ([int64]$o.size -ne [int64]$P.Size) { return 'it belongs to a disk of another size' }
    # with a serial the serial decides (a new partition table on the same disk is still that disk); without one, the ID
    if ($P.Kind -eq 'disk' -and -not ([string]$P.Serial).Trim() -and [string]$o.key -ne (Get-UfOwnerKey $P)) { return 'the disk''s ID or layout is not the same' }
    return ''
}

function Get-UfSaved($P) {
    # 819A: a scan of this patient saved earlier (stopped or finished), or $null
    $sp = Get-UfStatePaths $P
    if (-not (Test-Path -LiteralPath $sp.Side) -or -not (Test-Path -LiteralPath $sp.State)) { return $null }
    try { $j = Get-Content -LiteralPath $sp.Side -Raw | ConvertFrom-Json } catch { return $null }
    if ([int64]$j.size -ne [int64]$P.Size) { return $null }
    if (Test-UfOwner $P) { return $null }
    return [pscustomobject]@{ Done = [bool]$j.done; Pct = [double]$j.pct; Saved = [string]$j.saved; HasTree = (Test-Path -LiteralPath $sp.Tree) }
}

# ---------------------------------------------------------------------------
# Icons (16-unit grid; an icon beside every section and button)
# ---------------------------------------------------------------------------

$script:UfIcons = @{}
function New-UfIcon {
    param([string]$Kind, [int]$Size = 16, $Color = $null)
    if ($null -eq $Color) { $Color = $IanitorTheme.Amber }
    $key = $Kind + ':' + $Size + ':' + $Color.ToArgb()
    if ($script:UfIcons.ContainsKey($key)) { return $script:UfIcons[$key] }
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
        'heart' { $g.DrawPolygon($pen, (Poly @(8, 14, 2, 8, 2, 4.5, 4.5, 2.5, 8, 5, 11.5, 2.5, 14, 4.5, 14, 8))) }
        'search' { $g.DrawEllipse($pen, (P 2), (P 2), (P 8.5), (P 8.5)); $g.DrawLine($pen, (P 9.5), (P 9.5), (P 14), (P 14)) }
        'folder' { $g.DrawPolygon($pen, (Poly @(1.5, 3.5, 6, 3.5, 7.5, 5, 14.5, 5, 14.5, 13.5, 1.5, 13.5))) }
        'lost' { $g.DrawPolygon($pen, (Poly @(1.5, 3.5, 6, 3.5, 7.5, 5, 14.5, 5, 14.5, 13.5, 1.5, 13.5))); $g.DrawArc($pen, (P 6), (P 6.5), (P 4), (P 3.5), 180, 220); $g.FillEllipse($br, (P 7.4), (P 11.2), (P 1.4), (P 1.4)) }
        'file' { $g.DrawPolygon($pen, (Poly @(3.5, 1.5, 9.5, 1.5, 12.5, 4.5, 12.5, 14.5, 3.5, 14.5))); $g.DrawLine($pen, (P 5.5), (P 8), (P 10.5), (P 8)); $g.DrawLine($pen, (P 5.5), (P 11), (P 10.5), (P 11)) }
        'picture' { $g.DrawRectangle($pen, (P 1.5), (P 2.5), (P 13), (P 11)); $g.DrawLines($pen, (Poly @(2, 12.5, 6, 7.5, 9, 10.5, 11, 8.5, 14, 12))); $g.FillEllipse($br, (P 10), (P 4.5), (P 2.2), (P 2.2)) }
        'video' { $g.DrawRectangle($pen, (P 1.5), (P 4), (P 9.5), (P 8)); $g.DrawPolygon($pen, (Poly @(11, 7, 14.5, 5, 14.5, 11, 11, 9))) }
        'other' { $g.DrawRectangle($pen, (P 2), (P 5), (P 12), (P 9)); $g.DrawPolygon($pen, (Poly @(2, 5, 5, 2, 11, 2, 14, 5))); $g.DrawLine($pen, (P 8), (P 2), (P 8), (P 5)) }
        'all' { foreach ($y in 3, 7.5, 12) { $g.FillEllipse($br, (P 1.5), (P ($y - 1)), (P 2.2), (P 2.2)); $g.DrawLine($pen, (P 5.5), (P $y), (P 14.5), (P $y)) } }
        'carve' { $g.DrawLine($pen, (P 3), (P 13), (P 10), (P 6)); $g.DrawArc($pen, (P 6), (P 1.5), (P 9), (P 9), 200, 140) }
        'save' { $g.DrawRectangle($pen, (P 2), (P 2), (P 12), (P 12)); $g.DrawRectangle($pen, (P 5), (P 2), (P 6), (P 4)); $g.DrawRectangle($pen, (P 4.5), (P 9), (P 7), (P 5)) }
        'ok' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 4.5), (P 8.5), (P 7), (P 11)); $g.DrawLine($pen, (P 7), (P 11), (P 11.5), (P 5)) }
        'bad' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 5), (P 5), (P 11), (P 11)); $g.DrawLine($pen, (P 11), (P 5), (P 5), (P 11)) }
        'warn' { $g.DrawPolygon($pen, (Poly @(8, 1.5, 15, 14.5, 1, 14.5))); $g.DrawLine($pen, (P 8), (P 6), (P 8), (P 10)); $g.FillEllipse($br, (P 7.2), (P 11.4), (P 1.6), (P 1.6)) }
        'info' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 8), (P 7), (P 8), (P 12)); $g.FillEllipse($br, (P 7.2), (P 3.8), (P 1.6), (P 1.6)) }
        'clock' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 8), (P 4), (P 8), (P 8)); $g.DrawLine($pen, (P 8), (P 8), (P 11), (P 10)) }
        'refresh' { $g.DrawArc($pen, (P 2.5), (P 2.5), (P 11), (P 11), 30, 290); $g.DrawLine($pen, (P 13.5), (P 2.5), (P 13.5), (P 6.5)); $g.DrawLine($pen, (P 13.5), (P 6.5), (P 9.5), (P 6.5)) }
        'stop' { $g.FillRectangle($br, (P 3), (P 3), (P 10), (P 10)) }
        'play' { $g.FillPolygon($br, (Poly @(4, 2.5, 13, 8, 4, 13.5))) }
        'tick' { $g.DrawRectangle($pen, (P 2), (P 2), (P 12), (P 12)); $g.DrawLine($pen, (P 4.5), (P 8.5), (P 7), (P 11)); $g.DrawLine($pen, (P 7), (P 11), (P 11.5), (P 5)) }
        'untick' { $g.DrawRectangle($pen, (P 2), (P 2), (P 12), (P 12)) }
        'copy' { $g.DrawRectangle($pen, (P 1.5), (P 4.5), (P 9), (P 10)); $g.DrawLines($pen, (Poly @(5, 4.5, 5, 1.5, 14.5, 1.5, 14.5, 11.5, 10.5, 11.5))) }
        'close' { $g.DrawLine($pen, (P 3), (P 3), (P 13), (P 13)); $g.DrawLine($pen, (P 13), (P 3), (P 3), (P 13)) }
    }
    $pen.Dispose(); $br.Dispose(); $g.Dispose()
    $script:UfIcons[$key] = $bmp
    return $bmp
}

# ---------------------------------------------------------------------------
# Building blocks (as the Fake drive check)
# ---------------------------------------------------------------------------

function Get-UfCardWidth { return [Math]::Max(420, $script:Page.Root.ClientSize.Width - 40) }

function New-UfRow {
    param([string]$Icon, [string]$Text, $Color = $null, $IconColor = $null, [switch]$Bold, [int]$Width = 0)
    if ($Width -le 0) { $Width = (Get-UfCardWidth) - 28 }
    $row = New-Object System.Windows.Forms.Panel; $row.BackColor = $IanitorTheme.SlateRise
    $row.Margin = New-Object System.Windows.Forms.Padding(0, 2, 0, 2)
    $pic = New-Object System.Windows.Forms.PictureBox; $pic.Size = New-Object System.Drawing.Size(18, 18); $pic.Location = New-Object System.Drawing.Point(0, 1)
    if ($Icon) { if ($null -eq $IconColor) { $IconColor = $Color }; $pic.Image = New-UfIcon $Icon 16 $IconColor }
    $lab = New-IanitorLabel -Text $Text
    if ($Bold) { $lab.Font = $IanitorTheme.UiFontBold }
    if ($Color) { $lab.ForeColor = $Color }
    $lab.MaximumSize = New-Object System.Drawing.Size(($Width - 26), 0); $lab.Location = New-Object System.Drawing.Point(26, 0)
    $h = $lab.GetPreferredSize((New-Object System.Drawing.Size(($Width - 26), 0))).Height
    $row.Size = New-Object System.Drawing.Size($Width, [Math]::Max(20, $h + 2))
    $row.Controls.Add($pic); $row.Controls.Add($lab)
    return $row
}

function New-UfButton {
    param([string]$Text, [string]$Icon, $IconColor = $null, [int]$Height = 32)
    $w = [System.Windows.Forms.TextRenderer]::MeasureText($Text, $IanitorTheme.UiFont).Width + 52
    $b = New-IanitorButton -Text $Text -Width $w -Height $Height
    if ($Icon) { $b.Image = New-UfIcon $Icon 16 $IconColor; $b.ImageAlign = 'MiddleLeft'; $b.TextImageRelation = 'ImageBeforeText' }
    $b.Padding = New-Object System.Windows.Forms.Padding(6, 0, 6, 0)
    $b.Margin = New-Object System.Windows.Forms.Padding(0, 4, 8, 4)
    return $b
}

function New-UfButtonRow {
    $f = New-Object System.Windows.Forms.FlowLayoutPanel
    $f.FlowDirection = 'LeftToRight'; $f.WrapContents = $true; $f.AutoSize = $true; $f.AutoSizeMode = 'GrowAndShrink'
    $f.BackColor = $IanitorTheme.SlateRise; $f.Margin = New-Object System.Windows.Forms.Padding(0, 2, 0, 2)
    $f.MaximumSize = New-Object System.Drawing.Size(((Get-UfCardWidth) - 28), 0)
    return $f
}

function New-UfCard {
    param([string]$Title, [string]$Icon, [switch]$Off)
    $c = New-Object System.Windows.Forms.FlowLayoutPanel
    $c.FlowDirection = 'TopDown'; $c.WrapContents = $false; $c.AutoSize = $true; $c.AutoSizeMode = 'GrowAndShrink'
    $c.BackColor = $IanitorTheme.SlateRise; $c.Padding = New-Object System.Windows.Forms.Padding(14, 8, 12, 10)
    $c.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 10)
    $c.MinimumSize = New-Object System.Drawing.Size((Get-UfCardWidth), 0)
    $bar = $(if ($Off) { $IanitorTheme.Line } else { $IanitorTheme.Amber })
    $c.Tag = $bar
    $c.Add_Paint({ param($s, $e) $b = New-Object System.Drawing.SolidBrush($s.Tag); $e.Graphics.FillRectangle($b, 0, 0, 3, $s.Height); $b.Dispose() })
    $tc = $(if ($Off) { $IanitorTheme.TextDim } else { $IanitorTheme.WhiteWarm }); $ic = $(if ($Off) { $IanitorTheme.TextDim } else { $IanitorTheme.Amber })
    $c.Controls.Add((New-UfRow -Icon $Icon -Text $Title -Bold -Color $tc -IconColor $ic))
    return $c
}

function New-UfBar([int]$Pct, [int]$W) {
    # a bar in the palette (the system ProgressBar is white and green)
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

$script:Uf = @{ Patients = @(); Cur = $null; Step = 'idle'; Job = $null; Status = $null; Note = ''; NoteBad = $false
                SmartOk = $false; ScanAnyway = $false; ScanResult = $null; Tree = $false; TreeBroken = $false; Filter = 'all'
                Target = ''; TargetWhy = ''; Restore = $null; Pr = $null; PrJob = $null; FindAt = -1
                # 1500 1501: what the hand-off came to (read once, at the first look); 1425A: the list folded on that disk
                Hand = $null; ReadOnce = $false; Folded = $false; EffigiProc = $null; Args = ''; PrNotes = @() }

# ---------------------------------------------------------------------------
# In use (1426A 1503): a scan, a restore and PhotoRec READ the formatted disk (a note, no refusal); the restore WRITES to
# the target disk (a writing note there; refused when another tool works on it). This window writes the notes, with the
# PID of the process that does the work (the Python worker; for PhotoRec this window's own PID, since PhotoRec's own
# process can end before its files are written), so the worker needs no note code and a note never outlives its work.
# ---------------------------------------------------------------------------

function Get-UfNoteDisk($P) {
    # the disk to note and to ask about; $null for a real image file (no disk number)
    if (-not $P -or ($P.Kind -eq 'image' -and -not $script:Test)) { return $null }
    return $P.Card
}

function Get-UfInUse($P, [bool]$ForWriting = $false) {
    # other tools' notes on this disk -> @{ Text; Wipe }. Our own (this window, our worker) are not "another tool"
    $r = @{ Text = ''; Wipe = $false }
    $d = Get-UfNoteDisk $P; if (-not $d) { return $r }
    try {
        $mine = @([int]$PID); if ($script:Uf.Job -and $script:Uf.Job.Proc) { try { $mine += [int]$script:Uf.Job.Proc.Id } catch { } }
        $notes = @(Get-IanitorDiskInUse -Disk $d | Where-Object { $mine -notcontains [int]$_.Pid })
        if ($notes.Count) { $r.Text = [string](Get-IanitorInUseText -Disk $d -ForWriting $ForWriting -Notes $notes -ReadWord 'recover'); $r.Wipe = (Test-IanitorInUseWipe $notes) }
    } catch { }
    return $r
}

function Get-UfTargetDisk([string]$Path) {
    # the disk that holds the restore folder, as the in-use notes need it; $null when it is not a local drive letter
    # (X:, a network place, nothing) or cannot be found. Never walks the network: a UNC path is not looked at.
    if (-not $Path) { return $null }
    if ($script:Test -and $env:IANITOR_TEST_TARGETDISK) { return [pscustomobject]@{ Number = [int]$env:IANITOR_TEST_TARGETDISK; UniqueId = ('test-target-' + $env:IANITOR_TEST_TARGETDISK); Serial = '' } }   # test hook: a pretend target disk
    if ($Path -notmatch '^[A-Za-z]:') { return $null }
    $l = $Path.Substring(0, 1).ToUpper(); if ($l -eq 'X') { return $null }
    try {
        $n = [int](@(Get-Partition -DriveLetter $l -ErrorAction Stop)[0].DiskNumber)
        $gd = Get-Disk -Number $n -ErrorAction Stop
        return [pscustomobject]@{ Number = $n; UniqueId = [string]$gd.UniqueId; Serial = ([string]$gd.SerialNumber).Trim() }
    } catch { return $null }
}

function Get-UfTargetBusy([string]$Path) {
    # '' = free to write to; else the line that says it is not, and by what (1426A)
    $td = Get-UfTargetDisk $Path; if (-not $td) { return '' }
    try {
        $mine = @([int]$PID); if ($script:Uf.Job -and $script:Uf.Job.Proc) { try { $mine += [int]$script:Uf.Job.Proc.Id } catch { } }
        $notes = @(Get-IanitorDiskInUse -Disk $td | Where-Object { $mine -notcontains [int]$_.Pid })
        if (-not $notes.Count) { return '' }
        return (Get-IanitorRefusalLine -Number ([int]$td.Number) -Doing 'use' -Why ([string](Get-IanitorInUseText -Disk $td -ForWriting $true -Notes $notes)))
    } catch { return '' }
}

function Set-UfNotes($Job, [string]$Reading, [string]$TargetPath = '', [int]$ProcessId = 0) {
    # the notes for a worker (or PhotoRec) just started: the formatted disk is read; the target disk, if there is one, written
    $pid2 = $ProcessId; if (-not $pid2 -and $Job.Proc) { try { $pid2 = [int]$Job.Proc.Id } catch { } }
    if ($pid2 -le 0) { return @() }
    $made = @()
    $d = Get-UfNoteDisk $script:Uf.Cur
    if ($d) { try { [void](Set-IanitorDiskInUse -Tool 'unformat' -Doing $Reading -Writes $false -Disk $d -ProcessId $pid2); $made += [pscustomobject]@{ Number = [int]$d.Number; Pid = $pid2 } } catch { } }
    $td = Get-UfTargetDisk $TargetPath
    if ($td -and (-not $d -or [int]$td.Number -ne [int]$d.Number)) {
        try { [void](Set-IanitorDiskInUse -Tool 'unformat' -Doing 'recovering files onto this disk' -Writes $true -Disk $td -ProcessId $pid2); $made += [pscustomobject]@{ Number = [int]$td.Number; Pid = $pid2 } } catch { }
    }
    return $made
}

function Clear-UfNotes($Made) {
    foreach ($m in @($Made)) { if ($m) { try { Clear-IanitorDiskInUse -Tool 'unformat' -Number ([int]$m.Number) -ProcessId ([int]$m.Pid) } catch { } } }
}

function Get-UfAnswer([string]$Text, [string]$Buttons = 'YesNo', [string]$Icon = 'Question') {
    # a question box; in a test run (-Images) $env:IANITOR_TEST_CLOSEANSWERS ('No,Yes': taken in order) answers it, so
    # no box stays open on the desktop
    if ($script:Test -and $env:IANITOR_TEST_CLOSEANSWERS) {
        $l = @($env:IANITOR_TEST_CLOSEANSWERS -split ','); $a = $l[0]
        $env:IANITOR_TEST_CLOSEANSWERS = ($l | Select-Object -Skip 1) -join ','
        if ($a) { return $a }
    }
    return [string][System.Windows.Forms.MessageBox]::Show($Text, 'Salvage (recover formatted disk)', $Buttons, $Icon)
}

function Get-UfWhy($P) {
    # why this disk cannot be the formatted disk ('' = it can): the first reason, in the shared words (1507)
    if (-not $P) { return '' }
    return [string](@(@($P.Refuse) | Where-Object { $_ }) + @(''))[0]
}

function Reset-UfPatient {
    $script:Uf.Step = 'idle'; $script:Uf.Status = $null; $script:Uf.Note = ''; $script:Uf.NoteBad = $false
    $script:Uf.SmartOk = $false; $script:Uf.ScanAnyway = $false; $script:Uf.ScanResult = $null; $script:Uf.Tree = $false; $script:Uf.TreeBroken = $false
    $script:Uf.Filter = 'all'; $script:Uf.Target = ''; $script:Uf.TargetWhy = ''; $script:Uf.Restore = $null; $script:Uf.Pr = $null
    $script:Uf.FindAt = -1
    $script:M = @{}; if ($script:TreeView) { $script:TreeView.Nodes.Clear() }
    $p = $script:Uf.Cur
    if ($p -and -not @($p.Refuse).Count -and -not $RenderPng) { [void](Invoke-UfProbe $p) }
}

function Get-UfPatientByNumber([int]$Number) { return @($script:Uf.Patients | Where-Object { [int]$_.Number -eq $Number })[0] }

function Update-UfPatients {
    $was = $script:Uf.Cur
    $first = -not $script:Uf.ReadOnce; $script:Uf.ReadOnce = $true
    $old = [System.Windows.Forms.Cursor]::Current; [System.Windows.Forms.Cursor]::Current = [System.Windows.Forms.Cursors]::WaitCursor
    $err = ''
    try { $script:Uf.Patients = @(Get-UfPatients) } catch { $script:Uf.Patients = @(); $err = ('Could not list the disks: ' + $_.Exception.Message) }
    finally { [System.Windows.Forms.Cursor]::Current = $old }
    $script:Uf.Cur = $null
    $notes = @()
    if ($first -and $Disk -ge 0) {
        # 1519 1500 1501: the one shared rule. A refused or changed disk is NEVER chosen: the list stays folded on its
        # greyed card with the reason, and the line says why. Missing: all disks, a red line, nothing chosen. Reading:
        # a disk in use by another tool is a warning on its card, not a reason to refuse it.
        $h = Resolve-IanitorHandOff -Disks @($script:Uf.Patients | ForEach-Object { $_.Card }) -Number $Disk -DiskKey $DiskKey -From $From -Doing 'search' `
            -Why { param($d) Get-UfWhy (Get-UfPatientByNumber ([int]$d.Number)) }
        $script:Uf.Hand = $h; $script:Uf.Folded = [bool]$h.Fold
        if ($h.Chosen) { $script:Uf.Cur = Get-UfPatientByNumber ([int]$h.Chosen.Number) }
    } elseif ($was) {
        # "Look again": kept only when it is still the same disk (the shared key) and still allowed; else a note
        $d = @($script:Uf.Patients | Where-Object { $_.Id -eq $was.Id })[0]
        if (-not $d) { $notes += ('Disk ' + $was.Number + ' is not here any more. Choose the disk again.') }
        elseif ($d.Kind -eq 'disk' -and (Get-IanitorDiskKey $d.Card) -ne (Get-IanitorDiskKey $was.Card)) { $notes += ('Disk ' + $d.Number + ' is another disk now (a disk was plugged in or out). Choose the disk again.') }
        elseif (Get-UfWhy $d) { $notes += (Get-IanitorRefusalLine -Number ([int]$d.Number) -Doing 'search' -Why (Get-UfWhy $d)) }
        else { $script:Uf.Cur = $d }
    }
    Reset-UfPatient
    if ($notes.Count) { $script:Uf.Note = ($notes -join ' '); $script:Uf.NoteBad = $true }
    if ($err) { $script:Uf.Note = $err; $script:Uf.NoteBad = $true }
}

function Select-UfCard($T) {
    # a click on a usable disk card (the shared list): that disk is the formatted disk
    if (-not $T -or $script:Uf.Step -in @('scanning', 'restoring', 'photorec')) { return }
    $p = Get-UfPatientByNumber ([int](Get-IanitorDiskProp $T.Disk 'Number'))
    if (-not $p -or (Get-UfWhy $p)) { return }
    $script:Uf.Cur = $p; $script:Uf.Folded = $true; Reset-UfPatient; Show-UfView
}

function Get-UfScanGate {
    # '' when the scan may start, else why not
    $p = $script:Uf.Cur
    if (-not $p -or @($p.Refuse).Count) { return 'This disk cannot be the formatted disk.' }
    if (-not (Get-UfPython) -or -not (Get-UfWorker)) { return 'The scan engine is not on this stick (ianitorpe\peroxide\engine and ianitorpe\recuperabit). Make the stick again with the builder.' }
    $h = Get-UfHealth $p
    if ($h.Level -eq 'warn' -and -not $script:Uf.SmartOk) { return 'Choose "Copy it first" or "Scan it anyway" above.' }
    $pr = $p.Probe
    if ($pr -and -not $pr.Error -and -not @(Get-UfNtfsParts $pr).Count -and -not $script:Uf.ScanAnyway) { return 'No NTFS on this disk: use PhotoRec below, or "Scan it anyway" above.' }
    return ''
}

# ---------------------------------------------------------------------------
# The tree model (814C, 815A): every node in $script:M by key "<partition>|<id>"; counts per kind kept on every folder
# ---------------------------------------------------------------------------

$script:Kinds = @('pictures', 'documents', 'video', 'other')
$script:M = @{}

function New-UfNode([string]$K, [string]$Par, [bool]$Dir, [int64]$Size, [string]$Time, [string]$Kind, [string]$Flags, [string]$Hint, [string]$Name, [string]$Pk, [string]$Id) {
    return @{ K = $K; Par = $Par; Dir = $Dir; Size = $Size; Time = $Time; Kind = $Kind; Flags = $Flags; Hint = $Hint; Name = $Name
              Pk = $Pk; Id = $Id; Kids = (New-Object System.Collections.Generic.List[string]); Tick = $true
              Cnt = @{ pictures = 0; documents = 0; video = 0; other = 0 }; Tck = @{ pictures = 0; documents = 0; video = 0; other = 0 }
              Byt = @{ pictures = [int64]0; documents = [int64]0; video = [int64]0; other = [int64]0 }; TByt = @{ pictures = [int64]0; documents = [int64]0; video = [int64]0; other = [int64]0 } }
}

function Import-UfTree([string]$Path) {
    $script:M = @{}
    $script:M['ROOT'] = New-UfNode 'ROOT' '' $true 0 '' '' '' '' '' '' ''
    $lines = [System.IO.File]::ReadAllLines($Path, [System.Text.Encoding]::UTF8)
    $parts = @($lines | Where-Object { $_.StartsWith("P`t") })
    $multi = ($parts.Count -gt 1)
    foreach ($l in $parts) {
        $f = $l.Split("`t")
        if ($multi) {
            $k = 'P|' + $f[1]
            $n = New-UfNode $k 'ROOT' $true 0 '' '' 'P' ([string]$f[6] + ' files') ([string]$f[2]) $f[1] ''
            $script:M[$k] = $n; $script:M['ROOT'].Kids.Add($k)
        }
    }
    foreach ($l in $lines) {
        if (-not $l.StartsWith("N`t")) { continue }
        $f = $l.Split("`t")
        if ($f.Count -lt 11) { continue }
        $pk = $f[1]; $k = $pk + '|' + $f[2]
        $par = $(if ($f[3] -eq '') { $(if ($multi) { 'P|' + $pk } else { 'ROOT' }) } else { $pk + '|' + $f[3] })
        if (-not $script:M.ContainsKey($par)) { $par = $(if ($multi) { 'P|' + $pk } else { 'ROOT' }) }
        $isDir = ($f[4] -eq 'd'); $sz = [int64]0; if ($f[5]) { $sz = [int64]$f[5] }
        $n = New-UfNode $k $par $isDir $sz $f[6] $f[7] $f[8] $f[9] $f[10] $pk $f[2]
        if (-not $script:M.ContainsKey($k)) { $script:M[$k] = $n; $script:M[$par].Kids.Add($k) }
    }
    # counts, everything ticked at the start (814C)
    foreach ($n in @($script:M.Values)) {
        if ($n.Dir) { continue }
        $kd = $n.Kind; if ($script:Kinds -notcontains $kd) { $kd = 'other'; $n.Kind = 'other' }
        $a = $n.Par; $guard = 0
        while ($a -and $script:M.ContainsKey($a) -and $guard -lt 4096) {
            $m = $script:M[$a]; $m.Cnt[$kd]++; $m.Tck[$kd]++; $m.Byt[$kd] += $n.Size; $m.TByt[$kd] += $n.Size
            $a = $m.Par; $guard++
        }
    }
    $script:Uf.Tree = $true
}

function Get-UfCount($N, [string]$Which, [switch]$Ticked, [switch]$Bytes) {
    $src = $(if ($Bytes) { $(if ($Ticked) { $N.TByt } else { $N.Byt }) } else { $(if ($Ticked) { $N.Tck } else { $N.Cnt }) })
    if ($Which -eq 'all') { $s = 0; foreach ($k in $script:Kinds) { $s += $src[$k] }; return $s }
    return $src[$Which]
}

function Test-UfShown($N) {
    if ($N.Dir) { return ((Get-UfCount $N $script:Uf.Filter) -gt 0) }
    return ($script:Uf.Filter -eq 'all' -or $N.Kind -eq $script:Uf.Filter)
}

function Set-UfFileTick($N, [bool]$V) {
    if ($N.Tick -eq $V) { return }
    $N.Tick = $V; $d = $(if ($V) { 1 } else { -1 })
    $a = $N.Par; $guard = 0
    while ($a -and $script:M.ContainsKey($a) -and $guard -lt 4096) {
        $m = $script:M[$a]; $m.Tck[$N.Kind] += $d; $m.TByt[$N.Kind] += ($d * $N.Size); $a = $m.Par; $guard++
    }
}

function Set-UfTick([string]$K, [bool]$V) {
    # a file, or every shown file under a folder
    $n = $script:M[$K]; if (-not $n) { return }
    if (-not $n.Dir) { Set-UfFileTick $n $V; return }
    $st = New-Object System.Collections.Generic.Stack[string]; $st.Push($K)
    while ($st.Count) {
        $x = $script:M[$st.Pop()]
        foreach ($c in $x.Kids) { $cn = $script:M[$c]; if ($cn.Dir) { $st.Push($c) } elseif (Test-UfShown $cn) { Set-UfFileTick $cn $V } }
    }
}

function Test-UfChecked($N) {
    if (-not $N.Dir) { return [bool]$N.Tick }
    $all = Get-UfCount $N $script:Uf.Filter; return ($all -gt 0 -and (Get-UfCount $N $script:Uf.Filter -Ticked) -eq $all)
}

function Get-UfSortedKids([string]$K) {
    $n = $script:M[$K]
    $kids = @(foreach ($c in $n.Kids) { $script:M[$c] })
    $rank = { param($x) if (-not $x.Dir) { 3 } elseif ($x.Flags -match 'L') { 2 } elseif ($x.Flags -eq 'P') { 0 } else { 1 } }
    return @($kids | Sort-Object @{ Expression = { & $rank $_ } }, @{ Expression = { if ($_.Flags -match 'L') { $num = 0; [void][int]::TryParse(($_.Name -replace '\D', ''), [ref]$num); $num } else { 0 } } }, @{ Expression = { $_.Name } })
}

function Get-UfNodeText($N) {
    if ($N.Flags -eq 'P') { return ($N.Name + '  (' + $N.Hint + ')') }
    if ($N.Flags -match 'L') {
        $t = $N.Name; if ($N.Hint) { $t += ('  (its name was lost; ' + $N.Hint + ')') }; return $t
    }
    if ($N.Dir) { return ($N.Name + '  (' + (Get-UfCount $N $script:Uf.Filter) + ')') }
    return $N.Name
}

function Add-UfTreeKids($Nodes, [string]$K) {
    foreach ($c in @(Get-UfSortedKids $K)) {
        if (-not (Test-UfShown $c)) { continue }
        $tn = New-Object System.Windows.Forms.TreeNode((Get-UfNodeText $c))
        $tn.Name = $c.K; $tn.Tag = $c.K; $tn.Checked = (Test-UfChecked $c)
        if ($c.Dir) { [void]$tn.Nodes.Add((New-Object System.Windows.Forms.TreeNode('...'))) }
        [void]$Nodes.Add($tn)
    }
}

function Show-UfTree {
    $tv = $script:TreeView
    $script:Muted = $true
    $tv.BeginUpdate(); $tv.Nodes.Clear()
    if ($script:Uf.Tree) {
        Add-UfTreeKids $tv.Nodes 'ROOT'
        if ($tv.Nodes.Count -le 3) { foreach ($n in $tv.Nodes) { $n.Expand() } }
    }
    $tv.EndUpdate()
    $script:Muted = $false
}

function Update-UfTreeChecks($Nodes) {
    foreach ($tn in $Nodes) {
        if (-not $tn.Tag) { continue }
        $n = $script:M[[string]$tn.Tag]
        $c = Test-UfChecked $n; if ($tn.Checked -ne $c) { $tn.Checked = $c }
        if ($n.Dir) { $tn.Text = (Get-UfNodeText $n) }
        if ($tn.Nodes.Count) { Update-UfTreeChecks $tn.Nodes }
    }
}

function Get-UfTickedLine {
    $r = $script:M['ROOT']; $f = $script:Uf.Filter
    $n = Get-UfCount $r $f -Ticked; $all = Get-UfCount $r $f; $b = Get-UfCount $r $f -Ticked -Bytes
    $t = ([string]$n + ' of ' + $all + ' files ticked, ' + (Format-IanitorDiskSize $b))
    if ($f -ne 'all') { $t += ('  (' + $f + ' only; Restore in 4 takes only what is shown)') }
    return $t
}

function Get-UfShownFiles {
    # every shown file in tree order (Find a name), and the ticked ones (Restore ticked)
    $out = New-Object System.Collections.Generic.List[object]
    $st = New-Object System.Collections.Generic.Stack[string]; $st.Push('ROOT')
    while ($st.Count) {
        $k = $st.Pop()
        $kids = @(Get-UfSortedKids $k); [array]::Reverse($kids)
        foreach ($c in $kids) { if (-not (Test-UfShown $c)) { continue }; if ($c.Dir) { $st.Push($c.K) } else { $out.Add($c) } }
    }
    return $out
}

function Find-UfName {
    $q = $script:FindBox.Text.Trim()
    if (-not $q -or -not $script:Uf.Tree) { return }
    $files = Get-UfShownFiles
    $hit = $null
    for ($i = 1; $i -le $files.Count; $i++) {
        $j = ($script:Uf.FindAt + $i) % $files.Count
        if ($files[$j].Name.IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $hit = $files[$j]; $script:Uf.FindAt = $j; break }
    }
    if (-not $hit) { $script:FindNote.Text = 'No file with "' + $q + '" in its name.'; return }
    $chain = New-Object System.Collections.Generic.List[string]; $a = $hit.K
    while ($a -and $a -ne 'ROOT') { $chain.Insert(0, $a); $a = $script:M[$a].Par }
    $nodes = $script:TreeView.Nodes; $tn = $null
    foreach ($k in $chain) {
        $found = @($nodes.Find($k, $false)); if (-not $found.Count) { break }
        $tn = $found[0]; if ($k -ne $hit.K) { $tn.Expand(); $nodes = $tn.Nodes }
    }
    if ($tn) { $script:TreeView.SelectedNode = $tn; $tn.EnsureVisible(); $script:TreeView.Focus() | Out-Null }
    $script:FindNote.Text = ('Found: ' + $hit.Name + '  (Find again for the next one)')
}

# ---------------------------------------------------------------------------
# The page
# ---------------------------------------------------------------------------

function Add-UfFilterRow($Card, [int]$W) {
    $br = New-UfButtonRow
    $r = $script:M['ROOT']
    foreach ($f in @(@('all', 'All', 'all'), @('pictures', 'Pictures', 'picture'), @('documents', 'Documents', 'file'), @('video', 'Video', 'video'), @('other', 'Other', 'other'))) {
        $b = New-UfButton ($f[1] + '  ' + (Get-UfCount $r $f[0])) $f[2]
        if ($script:Uf.Filter -eq $f[0]) { $b.BackColor = $IanitorTheme.SlateSel; $b.FlatAppearance.BorderColor = $IanitorTheme.Amber; $b.Font = $IanitorTheme.UiFontBold }
        $b.Tag = $f[0]
        $b.Add_Click({ param($s, $e) $script:Uf.Filter = [string]$s.Tag; $script:Uf.FindAt = -1; Show-UfTree; Show-UfView })
        $br.Controls.Add($b)
    }
    $Card.Controls.Add($br)
}

function Open-UfEffigi {
    # 1427A 1508: Effigi opens with this disk chosen and knows who sent it (-From unformat -FromPid <this window>), so when
    # the copy is done it offers "Recover files from the copy", asks this window to close and opens it again on the copy
    $p = $script:Uf.Cur
    $ea = Get-IanitorDiskToolArgs -Tool effigi -Disk ([int]$p.Number) -DiskKey (Get-IanitorDiskKeyArg $p.Card) -From unformat -FromPid $PID
    $script:Uf.Args = ($ea.Args -join ' ')
    if ($script:Test) { $script:Uf.Note = ('Test mode: Effigi is not opened. It would get: ' + $script:Uf.Args); $script:Uf.NoteBad = $false; Show-UfView; return }
    if (-not $ea.Script) { $script:Uf.Note = 'Effigi (copy to a new disk) is not on this stick.'; $script:Uf.NoteBad = $true; Show-UfView; return }
    $ep = $script:Uf.EffigiProc
    if ($ep) { $alive = $false; try { $alive = -not $ep.HasExited } catch { }; if ($alive -and (Show-IanitorWinProcessWindow -ProcessId ([int]$ep.Id))) { $script:Uf.Note = 'Effigi is already open.'; $script:Uf.NoteBad = $false; Show-UfView; return } }
    try { $script:Uf.EffigiProc = Start-IanitorDiskTool -Tool effigi -Disk ([int]$p.Number) -DiskKey (Get-IanitorDiskKeyArg $p.Card) -From unformat }
    catch { $script:Uf.Note = ('Effigi could not be opened: ' + $_.Exception.Message); $script:Uf.NoteBad = $true; Show-UfView; return }
    $script:Uf.Note = 'Effigi is open: copy this disk to a sound one, then recover the files from the copy here.'; $script:Uf.NoteBad = $false
    Show-UfView
}

function New-UfPatientCard($P, [string]$Why, [bool]$Chosen, [int]$W, [bool]$Live) {
    # one disk as the shared card (1421A) with this tool's lines: its health (811B), an SSD (812A), what is on it (813B), the
    # in-use warning of a reading tool (1426A: a scan only reads, so another tool on the disk is a warning, not a refusal;
    # a wipe is red, 1509), and on the chosen disk the "Copy it first" / "Scan it anyway" / PhotoRec buttons
    $busy = ($script:Uf.Step -in @('scanning', 'restoring', 'photorec'))
    $title = ''; $badge = ''; $kindLine = ''; $noId = $false; $lines = @(); $warn = @(); $danger = @(); $btns = @()
    if ($P.Kind -eq 'image' -and -not $script:Test) {
        $title = [System.IO.Path]::GetFileName([string]$P.Source) + '   ' + (Format-IanitorDiskSize ([double]$P.Size)); $badge = 'IMG'; $kindLine = 'Image file'; $noId = $true
        $lines = @('In ' + (Split-Path -Parent ([string]$P.Source)))
    }
    if (-not $Why) {
        $iu = Get-UfInUse $P $false
        if ($iu.Text) { if ($iu.Wipe) { $danger += $iu.Text } else { $warn += $iu.Text } }
        if ($Chosen) {
            $pr = $P.Probe
            # 811B SMART
            $h = Get-UfHealth $P
            if ($h.Level -eq 'warn') {
                $warn += @($h.Lines)
                if (-not $script:Uf.SmartOk) {
                    $warn += 'This disk may be failing. A scan reads the whole disk, and a failing disk can stop working at any read. Copy it to another disk first, then scan the copy.'
                    $b = New-UfButton 'Copy it first' 'copy'; $b.Enabled = (-not $busy); $b.Add_Click({ Open-UfEffigi }); $btns += $b
                    $b = New-UfButton 'Scan it anyway' 'play' $IanitorTheme.Warn; $b.Enabled = (-not $busy); $b.Add_Click({ $script:Uf.SmartOk = $true; Show-UfView }); $btns += $b
                } else { $lines += 'Scanning it anyway, as you chose.' }
            } else { $lines += ($h.Lines -join ' ') }
            # 812A SSD
            if ($P.Media -eq 'SSD') { $warn += 'This is an SSD. When an SSD is formatted, Windows tells it the whole disk is free, and it usually wipes it within seconds. The scan may find nothing: that is the SSD, not the tool.' }
            # what is on it (813B)
            if ($pr -and $pr.Error) { $danger += [string]$pr.Error }
            elseif ($pr) {
                foreach ($q in @($pr.partitions)) {
                    $fs = [string]$q.fs; if (-not $fs) { $fs = 'no file system this tool knows' } elseif ($fs -eq 'empty') { $fs = 'empty' }
                    $desc = ('Partition ' + $q.number + ': ' + $fs + ', ' + (Format-IanitorDiskSize ([double][int64]$q.size)))
                    if ($q.type -and [string]$q.type -notmatch '^0x|data$|whole disk') { $desc += (' (' + $q.type + ')') }
                    $lines += $desc
                }
                if (-not @($pr.partitions).Count) { $lines += 'No partitions and no file system that this tool knows.' }
                if (-not @(Get-UfNtfsParts $pr).Count) {
                    $mp = Get-UfMainPart $pr
                    $warn += $(if ($mp -and $mp.fs -and $mp.fs -ne 'empty') { 'This is ' + $mp.fs + '. This tool reads NTFS only.' } else { 'No NTFS found on this disk. This tool reads NTFS only.' })
                    $lines += 'PhotoRec (step 5) finds pictures and documents by their content, without names or folders. If the disk was NTFS before it was formatted, a scan may still find the old files.'
                    if (-not $script:Uf.ScanAnyway) {
                        $b = New-UfButton 'Try PhotoRec' 'carve'; $b.Enabled = (-not $busy -and [bool](Get-UfPhotoRec)); $b.Add_Click({ Start-UfPhotoRec }); $btns += $b
                        $b = New-UfButton 'Scan it anyway (it was NTFS before)' 'play'; $b.Enabled = (-not $busy); $b.Add_Click({ $script:Uf.ScanAnyway = $true; Show-UfView }); $btns += $b
                    }
                }
            }
        }
    }
    return (New-IanitorDiskCard -Disk $P.Card -Width $W -Title $title -Badge $badge -KindLine $kindLine -NoIdLine:$noId -Lines $lines -Warn $warn -Danger $danger `
        -Why $Why -Chosen:$Chosen -Live:$Live -OnClick { param($t) Select-UfCard $t } -Buttons $btns)
}

function New-UfDiskSection {
    # step 1: the shared list (1421A): usable disks as cards, the others in one dim "Cannot be used:" list; opened with -Disk
    # the asked-for disk alone and "Change disk..." (1425A); the hand-off's line on top (1500)
    $w = Get-UfCardWidth
    $sec = New-Object System.Windows.Forms.Panel; $sec.BackColor = $IanitorTheme.Slate; $sec.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 10)
    $hd = New-UfRow -Icon 'disk' -Text '1  The formatted disk' -Bold -Color $IanitorTheme.WhiteWarm -IconColor $IanitorTheme.Amber -Width 400
    $hd.BackColor = $IanitorTheme.Slate; $hd.Location = New-Object System.Drawing.Point(0, 0); $sec.Controls.Add($hd)
    $h = $script:Uf.Hand
    $hc = $(if ($script:Uf.Folded -and $h -and $h.State -eq 'changed') { [int]$h.Asked } else { -1 })
    $items = @()
    foreach ($q in @($script:Uf.Patients)) {
        $why = Get-UfWhy $q
        if ([int]$q.Number -eq $hc) { $why = [string]$h.Why }   # folded on a disk that is not the one the sender meant: greyed, with that reason
        $items += @{ Disk = $q.Card; Why = $why }
    }
    # folded (1425A) on the chosen disk, or on the asked-for one when it was refused or changed; after a click on a card
    # the list folds on that disk too, so the steps stay near the top ("Change disk..." shows the others again)
    $fold = $false; $foldN = -1
    if ($script:Uf.Folded) {
        if ($script:Uf.Cur) { $fold = $true; $foldN = [int]$script:Uf.Cur.Number }
        elseif ($h -and $h.Fold) { $fold = $true; $foldN = [int]$h.Asked }
    }
    $hLine = ''; $hBad = $false
    if ($h -and $h.Line) {
        $mine = ($script:Uf.Cur -and [int]$script:Uf.Cur.Number -eq [int]$h.Asked)
        if ((-not $script:Uf.Cur -and ($fold -or $h.Bad)) -or ($mine -and $fold)) { $hLine = [string]$h.Line; $hBad = [bool]$h.Bad }
    }
    $script:UfColW = $w; $script:UfColLive = ($script:Uf.Step -notin @('scanning', 'restoring', 'photorec'))
    $y = Add-IanitorDiskList -List $sec -Width $w -Items $items -Y 30 -Folded:$fold -ChosenNumber $foldN -Line $hLine -LineBad:$hBad `
        -Empty $(if ($items.Count) { 'No disk can be the formatted disk here.' } else { 'No disk found. Connect the disk that was formatted, wait a few seconds, then press "Look again". Or scan an image file of it.' }) `
        -OnUnfold { $script:Uf.Folded = $false; Show-UfView } `
        -NewCard {
            param($it)
            $q = Get-UfPatientByNumber ([int](Get-IanitorDiskProp $it.Disk 'Number'))
            $chosen = [bool]($script:Uf.Cur -and [int]$script:Uf.Cur.Number -eq [int]$q.Number)
            New-UfPatientCard -P $q -Why ([string]$it.Why) -Chosen $chosen -W $script:UfColW -Live $script:UfColLive
        }
    $sec.Size = New-Object System.Drawing.Size($w, [int]$y)
    return $sec
}

function Show-UfView {
    $list = $script:List
    $list.SuspendLayout()
    $list.Controls.Clear()
    $script:RestoreBtn = $null
    $w = (Get-UfCardWidth) - 28
    $p = $script:Uf.Cur
    $busy = ($script:Uf.Step -in @('scanning', 'restoring', 'photorec'))
    if ($script:Uf.Note) {
        $n = New-UfRow -Icon $(if ($script:Uf.NoteBad) { 'warn' } else { 'info' }) -Text $script:Uf.Note -Color $(if ($script:Uf.NoteBad) { $IanitorTheme.Bad } else { $IanitorTheme.Text }) -Width (Get-UfCardWidth)
        $n.BackColor = $IanitorTheme.Slate; $n.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 8); $list.Controls.Add($n)
    }
    # --- 1 the formatted disk: the shared cards and list (1421A), this tool's lines and buttons on the chosen one ---
    $list.Controls.Add((New-UfDiskSection))
    if (-not $p) {
        if (-not $script:Uf.Note -and -not ($script:Uf.Hand -and $script:Uf.Hand.Line)) { $hint = New-UfRow -Icon 'info' -Text 'Choose the disk that was formatted.' -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width (Get-UfCardWidth); $hint.BackColor = $IanitorTheme.Slate; $list.Controls.Add($hint) }
        $list.ResumeLayout(); return
    }
    $pr = $p.Probe
    if (Get-UfWhy $p) { $list.ResumeLayout(); return }

    # --- 2 scan ---
    $gate = Get-UfScanGate
    $c = New-UfCard -Title '2  Scan: look for the old files (reads only)' -Icon 'search' -Off:([bool]$gate -and -not $script:Uf.Tree)
    $saved = $null; if (-not $busy -and -not $script:Uf.Tree) { $saved = Get-UfSaved $p }
    if ($script:Uf.Step -eq 'scanning') {
        $s = $script:Uf.Status; $pct = 0; if ($s) { $pct = [int]$s.pct }
        $isTree = ($script:Uf.Job -and $script:Uf.Job.Mode -eq 'tree')
        if (-not $isTree) { $c.Controls.Add((New-UfBar $pct $w)) }
        $msg = 'Starting'; if ($s) { $msg = [string]$s.message; if ($s.phase -eq 'scan' -and -not $isTree) { $msg = ([string]$pct + ' %, ' + (Format-UfLeft $s.eta_s) + '. ' + $msg) } }
        $c.Controls.Add((New-UfRow -Icon 'clock' -Text $msg -Width $w))
        if ($s -and $s.bad_blocks -and [int]$s.bad_blocks -gt 0) { $c.Controls.Add((New-UfRow -Icon 'warn' -Text ([string]$s.bad_blocks + ' blocks could not be read (they count as empty). The disk is failing: stop and copy it first if you can.') -Color $IanitorTheme.Warn -Width $w)) }
        if ($isTree) { $c.Controls.Add((New-UfRow -Icon 'info' -Text 'Rebuilding the file list from the saved scan. The disk is not read again.' -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $w)) }
        else { $c.Controls.Add((New-UfRow -Icon 'save' -Text 'Saved on the stick as it goes: if the PC stops, pick this disk again and the scan goes on from there.' -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $w)) }
        $br = New-UfButtonRow; $b = New-UfButton 'Stop (keeps what was read)' 'stop' $IanitorTheme.Bad; $b.Add_Click({ Stop-UfJob }); $br.Controls.Add($b); $c.Controls.Add($br)
    } elseif ($script:Uf.Tree) {
        $r = $script:Uf.ScanResult
        $t = 'Scan finished.'
        if ($r) { $t = ('Found ' + $r.files + ' files in ' + @($r.partitions).Count + ' NTFS partition(s)' + $(if ($r.seconds) { ', in ' + (Format-FgDuration ([double]$r.seconds)) } else { '' }) + '.') }
        $c.Controls.Add((New-UfRow -Icon 'ok' -Text $t -Color $IanitorTheme.Good -Width $w))
        $br = New-UfButtonRow; $b = New-UfButton 'Scan again' 'refresh'; $b.Enabled = (-not $busy); $b.Add_Click({ Start-UfScan -Fresh }); $br.Controls.Add($b); $c.Controls.Add($br)
    } else {
        if ($saved -and -not $saved.Done) {
            $c.Controls.Add((New-UfRow -Icon 'save' -Text ('A scan of this disk was stopped at ' + $saved.Pct.ToString('0.#', $script:Inv) + ' % (saved ' + $saved.Saved + ').') -Bold -Width $w))
            $br = New-UfButtonRow
            $b = New-UfButton 'Go on from there' 'play'; $b.Enabled = (-not $gate); $b.Add_Click({ Start-UfScan -Resume }); $br.Controls.Add($b)
            $b = New-UfButton 'Start again' 'refresh'; $b.Enabled = (-not $gate); $b.Add_Click({ Start-UfScan -Fresh }); $br.Controls.Add($b)
            $c.Controls.Add($br)
        } elseif ($saved -and $saved.Done -and ($saved.HasTree -and -not $script:Uf.TreeBroken)) {
            $c.Controls.Add((New-UfRow -Icon 'save' -Text ('A finished scan of this disk is saved (' + $saved.Saved + ').') -Bold -Width $w))
            $br = New-UfButtonRow
            $b = New-UfButton 'Show what it found' 'folder'; $b.Add_Click({ Open-UfSavedTree }); $br.Controls.Add($b)
            $b = New-UfButton 'Scan again' 'refresh'; $b.Enabled = (-not $gate); $b.Add_Click({ Start-UfScan -Fresh }); $br.Controls.Add($b)
            $c.Controls.Add($br)
        } elseif ($saved -and $saved.Done) {
            # 1558A: a finished scan whose list is gone or cannot be read is rebuilt from the saved state, not scanned again
            $c.Controls.Add((New-UfRow -Icon 'save' -Text ('A finished scan of this disk is saved (' + $saved.Saved + ').') -Bold -Width $w))
            $c.Controls.Add((New-UfRow -Icon 'info' -Text 'Takes about a minute; the disk is not read again.' -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $w))
            $br = New-UfButtonRow
            $b = New-UfButton 'Rebuild the file list from the saved scan' 'refresh'; $b.Enabled = (-not $gate); $b.Add_Click({ Start-UfTreeRebuild }); $br.Controls.Add($b)
            $b = New-UfButton 'Scan again' 'refresh'; $b.Enabled = (-not $gate); $b.Add_Click({ Start-UfScan -Fresh }); $br.Controls.Add($b)
            $c.Controls.Add($br)
        } else {
            $c.Controls.Add((New-UfRow -Icon 'info' -Text ('Reads all ' + (Format-IanitorDiskSize $p.Size) + ' once and rebuilds the folders from what the format left. Nothing is written to the formatted disk. The time left shows once it runs.') -Width $w))
            if ($gate) { $c.Controls.Add((New-UfRow -Icon 'info' -Text $gate -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $w)) }
            $br = New-UfButtonRow; $b = New-UfButton 'Scan the disk' 'search'; $b.Enabled = (-not $gate -and -not $busy); $b.Add_Click({ Start-UfScan -Fresh }); $br.Controls.Add($b); $c.Controls.Add($br)
        }
    }
    $list.Controls.Add($c)

    # --- 3 what was found ---
    $c = New-UfCard -Title '3  What was found' -Icon 'folder' -Off:(-not $script:Uf.Tree)
    if (-not $script:Uf.Tree) {
        $c.Controls.Add((New-UfRow -Icon 'info' -Text 'The files and folders show here after the scan, all ticked.' -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $w))
    } else {
        Add-UfFilterRow $c $w
        $script:TreeView.Width = $w; $script:TreeView.Height = 330
        $c.Controls.Add($script:TreeView)
        $lostN = @($script:M.Values | Where-Object { $_.Flags -match 'L' }).Count
        if ($lostN) { $c.Controls.Add((New-UfRow -Icon 'lost' -Text 'A "Lost folder" held files whose folder name the format wiped. They stay together and are restored under that name; rename it afterwards.' -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $w)) }
        $script:TickLine = New-UfRow -Icon 'tick' -Text (Get-UfTickedLine) -Bold -Width $w
        $c.Controls.Add($script:TickLine)
        $br = New-UfButtonRow
        $b = New-UfButton 'Tick all' 'tick'; $b.Enabled = (-not $busy); $b.Add_Click({ Set-UfTick 'ROOT' $true; Update-UfAfterTick }); $br.Controls.Add($b)
        $b = New-UfButton 'Untick all' 'untick'; $b.Enabled = (-not $busy); $b.Add_Click({ Set-UfTick 'ROOT' $false; Update-UfAfterTick }); $br.Controls.Add($b)
        $script:FindBox.Margin = New-Object System.Windows.Forms.Padding(8, 8, 4, 4); $br.Controls.Add($script:FindBox)
        $b = New-UfButton 'Find a name' 'search'; $b.Add_Click({ Find-UfName }); $br.Controls.Add($b)
        $c.Controls.Add($br)
        $script:FindNote.MaximumSize = New-Object System.Drawing.Size($w, 0); $c.Controls.Add($script:FindNote)
    }
    $list.Controls.Add($c)

    # --- 4 restore to ---
    $c = New-UfCard -Title '4  Restore to' -Icon 'save' -Off:(-not $script:Uf.Tree)
    if ($script:Uf.Step -eq 'restoring') {
        $s = $script:Uf.Status; $pct = 0; if ($s) { $pct = [int]$s.pct }
        $c.Controls.Add((New-UfBar $pct $w))
        $c.Controls.Add((New-UfRow -Icon 'clock' -Text $(if ($s) { [string]$pct + ' %: ' + [string]$s.message } else { 'Starting' }) -Width $w))
        $br = New-UfButtonRow; $b = New-UfButton 'Stop' 'stop' $IanitorTheme.Bad; $b.Add_Click({ Stop-UfJob }); $br.Controls.Add($b); $c.Controls.Add($br)
    } else {
        if ($script:Uf.Target) {
            $free = ''; try { $di = New-Object System.IO.DriveInfo($script:Uf.Target.Substring(0, 1)); if ($di.IsReady) { $free = ' (' + (Format-IanitorDiskSize $di.AvailableFreeSpace) + ' free)' } } catch { }
            $c.Controls.Add((New-UfRow -Icon 'folder' -Text ($script:Uf.Target + $free) -Bold -Width $w))
        } else {
            $c.Controls.Add((New-UfRow -Icon 'warn' -Text $(if ($script:Uf.TargetWhy) { $script:Uf.TargetWhy } else { 'Choose where the files go: press Change.' }) -Color $IanitorTheme.Warn -Width $w))
        }
        $c.Controls.Add((New-UfRow -Icon 'info' -Text 'Never save onto the formatted disk itself: that would overwrite the files you want back.' -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $w))
        $br = New-UfButtonRow; $b = New-UfButton 'Change...' 'folder'; $b.Enabled = (-not $busy); $b.Add_Click({ Select-UfTarget }); $br.Controls.Add($b); $c.Controls.Add($br)
        # finding 8 (3 Dec round): tick in 3, choose the folder here, then restore from here - no going back to 3
        if ($script:Uf.Tree) {
            $br = New-UfButtonRow; $b = New-UfButton 'Restore' 'save' -Height 36; $b.Font = $IanitorTheme.UiFontBold
            $b.Add_Click({ Start-UfRestore }); $br.Controls.Add($b); $c.Controls.Add($br)
            $script:RestoreBtn = $b; Set-UfRestoreButton $busy
        }
        $rs = $script:Uf.Restore
        if ($rs) {
            $ok = ($rs.restored -gt 0)
            $c.Controls.Add((New-UfRow -Icon $(if ($ok) { 'ok' } else { 'bad' }) -Text ([string]$rs.restored + $(if ([int]$rs.restored -eq 1) { ' file restored, ' } else { ' files restored, ' }) + (Format-IanitorDiskSize ([double]$rs.bytes)) + $(if ($rs.stopped) { '. Stopped before the end.' } else { '.' })) -Bold -Color $(if ($ok) { $IanitorTheme.Good } else { $IanitorTheme.Bad }) -Width $w))
            $fl = @($rs.failed)
            if ($fl.Count) {
                $c.Controls.Add((New-UfRow -Icon 'bad' -Text ([string]$fl.Count + $(if ($fl.Count -eq 1) { ' file could not be restored (no empty file was left in its place):' } else { ' files could not be restored (no empty file was left in their place):' })) -Bold -Color $IanitorTheme.Bad -Width $w))
                foreach ($f in @($fl | Select-Object -First 8)) { $c.Controls.Add((New-UfRow -Icon 'bad' -Text ([string]$f.path + ': ' + [string]$f.why) -Color $IanitorTheme.Bad -Width $w)) }
                if ($fl.Count -gt 8) { $c.Controls.Add((New-UfRow -Icon 'bad' -Text ('and ' + ($fl.Count - 8) + ' more: see the report.') -Color $IanitorTheme.Bad -Width $w)) }
            }
            $dm = @($rs.damaged)
            if ($dm.Count) { $c.Controls.Add((New-UfRow -Icon 'warn' -Text ([string]$dm.Count + ' restored but may be damaged (parts could not be read): see the report.') -Color $IanitorTheme.Warn -Width $w)) }
            if ($rs.report) { $c.Controls.Add((New-UfRow -Icon 'save' -Text ('Report beside the files: ' + [string]$rs.report) -Width $w)) }
            $br = New-UfButtonRow
            $b = New-UfButton 'Open in Dossier' 'folder'; $b.Add_Click({ Open-UfFolder ([string]$script:Uf.Restore.out) }); $br.Controls.Add($b)
            $c.Controls.Add($br)
        }
    }
    $list.Controls.Add($c)

    # --- 5 PhotoRec (817A) ---
    $c = New-UfCard -Title '5  Second try: PhotoRec' -Icon 'carve'
    $prx = Get-UfPhotoRec
    if ($script:Uf.Step -eq 'photorec') {
        $j = $script:Uf.PrJob
        # the patched PhotoRec says how far it is (IanitorPhotoRec.ps1); the drawn test state is a plain hashtable
        $pg = $null; if ($j -isnot [hashtable]) { $pg = Get-PrProgress $j }
        $at = ''; if ($pg -and $pg.Phase -eq 'main') { $at = ', ' + [int][Math]::Floor($pg.Pct) + ' %'; if ($pg.Left -ge 0) { $at += ', ' + (Format-UfLeft $pg.Left) } }
        $c.Controls.Add((New-UfRow -Icon 'clock' -Text ('PhotoRec: searching partition ' + $j.Part + ' (' + $j.Found + $(if ([int]$j.Found -eq 1) { ' file' } else { ' files' }) + ' found' + $at + ')' + $(if ($j.Waiting) { '. It has stopped; waiting until its last files are written.' } else { '.' })) -Width $w))
        if ($pg) { $c.Controls.Add((New-UfBar ([int]$pg.Pct) $w)) }
        $br = New-UfButtonRow; $b = New-UfButton 'Stop PhotoRec' 'stop' $IanitorTheme.Bad; $b.Add_Click({ Stop-UfPhotoRec }); $br.Controls.Add($b); $c.Controls.Add($br)
    } else {
        $c.Controls.Add((New-UfRow -Icon 'info' -Text 'Second try for missing files. PhotoRec recognises file types by their content and saves them without names or folders.' -Width $w))
        $res = $script:Uf.Pr
        if ($res) {
            if ($res.Error) { $c.Controls.Add((New-UfRow -Icon 'bad' -Text $res.Error -Color $IanitorTheme.Bad -Width $w)) }
            else {
                $c.Controls.Add((New-UfRow -Icon $(if ($res.Total) { 'ok' } else { 'bad' }) -Text ('PhotoRec found ' + $res.Total + ' files, ' + (Format-IanitorDiskSize $res.Bytes) + $(if ($res.Stopped -and -not $res.Full) { ' (stopped before the end)' } else { '' }) + '.') -Bold -Color $(if ($res.Total) { $IanitorTheme.Good } else { $IanitorTheme.Bad }) -Width $w))
                if ($res.Full) { $c.Controls.Add((New-UfRow -Icon 'warn' -Text 'The place the files go is full, so PhotoRec stopped before the end. The files found so far are saved.' -Color $IanitorTheme.Bad -Width $w)) }
                $c.Controls.Add((New-UfRow -Icon 'picture' -Text ('Pictures ' + $res.Kinds.pictures + ',  documents ' + $res.Kinds.documents + ',  video ' + $res.Kinds.video + ',  other ' + $res.Kinds.other) -Width $w))
                $c.Controls.Add((New-UfRow -Icon 'folder' -Text ([string]$res.Out) -Width $w))
                $br = New-UfButtonRow; $b = New-UfButton 'Open in Dossier' 'folder'; $b.Add_Click({ Open-UfFolder ([string]$script:Uf.Pr.Out) }); $br.Controls.Add($b); $c.Controls.Add($br)
            }
        }
        if (-not $prx) { $c.Controls.Add((New-UfRow -Icon 'info' -Text 'PhotoRec is not in this build.' -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $w)) }
        $br = New-UfButtonRow; $b = New-UfButton 'Try PhotoRec for the rest' 'carve'
        $b.Enabled = (-not $busy -and [bool]$prx -and $pr -and -not $pr.Error -and [bool](Get-UfMainPart $pr)); $b.Add_Click({ Start-UfPhotoRec }); $br.Controls.Add($b); $c.Controls.Add($br)
    }
    $list.Controls.Add($c)
    $list.ResumeLayout()
}

function Set-UfRestoreButton([bool]$Busy = $false) {
    # finding 8: "Restore 544 files to E:\...", in card 4; its count follows the ticks in card 3
    $b = $script:RestoreBtn; if (-not $b -or $b.IsDisposed -or -not $script:M['ROOT']) { return }
    $nt = Get-UfCount $script:M['ROOT'] $script:Uf.Filter -Ticked
    $dest = [string]$script:Uf.Target
    if ($dest.Length -gt 60) { $dest = (Split-Path -Qualifier $dest) + '\...\' + (Split-Path -Leaf $dest) }
    $bt = $(if (-not $script:Uf.Target) { 'Restore the ticked files' } elseif ($nt -eq 0) { 'Nothing is ticked in 3' } else { 'Restore ' + $nt + ' file' + $(if ($nt -ne 1) { 's' } else { '' }) + ' to ' + $dest })
    $b.Text = $bt; $b.Width = [System.Windows.Forms.TextRenderer]::MeasureText($bt, $IanitorTheme.UiFontBold).Width + 56
    $b.Enabled = (-not $Busy -and [bool]$script:Uf.Target -and $nt -gt 0)
}

function Update-UfAfterTick {
    $script:Muted = $true
    Update-UfTreeChecks $script:TreeView.Nodes
    $script:Muted = $false
    Show-UfView
}

# ---------------------------------------------------------------------------
# Jobs: scan, restore
# ---------------------------------------------------------------------------

function Start-UfWorkerJob([string]$Mode, [string[]]$Rest) {
    $stamp = (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0, 4)
    $job = @{ Mode = $Mode; Status = (Join-Path $script:Work ('status-' + $stamp + '.json')); Stop = (Join-Path $script:Work ('stop-' + $stamp + '.flag'))
              Log = (Join-Path $script:Work ('worker-' + $stamp + '.log')); Proc = $null; Started = Get-Date }
    $p = $script:Uf.Cur
    $a = @('-I', (Get-UfWorker), $Mode, [string]$p.Source) + (Get-UfSizeArgs $p) + $Rest + @('--status', $job.Status, '--stop', $job.Stop, '--log', $job.Log)
    $job.Proc = Start-UfProcess (Get-UfPython) $a $script:Work
    $script:Uf.Job = $job; $script:Uf.Status = $null; $script:Uf.Note = ''
    # 1426A: the worker reads the formatted disk (a restore also writes the target disk): the notes carry its PID
    Clear-UfNotes $script:Uf.Notes
    $script:Uf.Notes = @(Set-UfNotes $job $(if ($Mode -eq 'restore') { 'recovering files from this disk' } else { (Get-IanitorDoingText 'search') }) $(if ($Mode -eq 'restore') { [string]$script:Uf.Target } else { '' }))
    $script:Timer.Start()
}

function Start-UfScan([switch]$Resume, [switch]$Fresh) {
    $p = $script:Uf.Cur; if (-not $p -or (Get-UfScanGate)) { return }
    $sp = Get-UfStatePaths $p
    if ($Resume -and -not (Get-UfSaved $p)) {
        # finding 9: never go on from a scan that is not this disk's
        $script:Uf.Note = ('The saved scan cannot be used for this disk (' + $(if (Test-UfOwner $p) { Test-UfOwner $p } else { 'it is gone' }) + '). Start the scan again.'); $script:Uf.NoteBad = $true
        Show-UfView; return
    }
    $script:Uf.TreeBroken = $false
    if ($Fresh) { foreach ($f in @($sp.State, $sp.Side, $sp.Tree, $sp.Owner)) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue } }
    Save-UfOwner $p
    $rest = @('--state', $sp.State, '--tree', $sp.Tree); if ($Resume) { $rest += '--resume' }
    $script:Uf.Tree = $false; $script:Uf.Restore = $null; $script:M = @{}; $script:TreeView.Nodes.Clear()
    $script:Uf.Step = 'scanning'
    if (-not $script:Test -and -not (Get-UfStick)) { $script:Uf.Note = 'No IanitorPE stick found: the scan is saved on X:, which is gone at restart.'; $script:Uf.NoteBad = $true }
    Start-UfWorkerJob 'scan' $rest
    Show-UfView
}

function Open-UfSavedTree {
    $p = $script:Uf.Cur; $sp = Get-UfStatePaths $p
    $why = Test-UfOwner $p
    if ($why) { $script:Uf.Note = ('The saved scan is not shown: ' + $why + '. Scan this disk again.'); $script:Uf.NoteBad = $true; Show-UfView; return }
    try { Import-UfTree $sp.Tree } catch { $script:Uf.TreeBroken = $true; $script:Uf.Note = ('The saved list could not be read: ' + $_.Exception.Message); $script:Uf.NoteBad = $true; Show-UfView; return }
    $script:Uf.ScanResult = $null; Set-UfDefaultTarget; Show-UfTree; Show-UfView
}

function Start-UfTreeRebuild {
    # 1558A: the worker's tree step rebuilds the list from the finished state file; the disk is not scanned again
    $p = $script:Uf.Cur; if (-not $p -or (Get-UfScanGate)) { return }
    $sp = Get-UfStatePaths $p
    if (-not (Get-UfSaved $p)) { $script:Uf.Note = 'The saved scan cannot be used for this disk. Start the scan again.'; $script:Uf.NoteBad = $true; Show-UfView; return }
    $script:Uf.Tree = $false; $script:Uf.Restore = $null; $script:M = @{}; $script:TreeView.Nodes.Clear()
    $script:Uf.Step = 'scanning'
    Start-UfWorkerJob 'tree' @('--state', $sp.State, '--tree', $sp.Tree)
    Show-UfView
}

function Set-UfDefaultTarget {
    # 816A: a new folder on the stick, if it has room for the ticked files
    $script:Uf.Target = ''; $script:Uf.TargetWhy = ''
    $root = Get-UfRecoveredRoot
    if (-not $root) { $script:Uf.TargetWhy = 'No Ianitor stick found to restore to: press Change and pick another disk (not the formatted disk).'; return }
    $p = $script:Uf.Cur
    $name = $(if ($p.Kind -eq 'image') { [System.IO.Path]::GetFileNameWithoutExtension($p.Source) } else { 'Disk' + $p.Number })
    $t = Join-Path $root ((Get-UfSafeId $name) + '-' + (Get-Date -Format 'ddMM-HHmm'))
    $need = [int64]0; if ($script:M['ROOT']) { $need = Get-UfCount $script:M['ROOT'] 'all' -Ticked -Bytes }
    try {
        $di = New-Object System.IO.DriveInfo($t.Substring(0, 1))
        if ($di.IsReady -and $di.AvailableFreeSpace -lt ($need + 64MB)) {
            $script:Uf.TargetWhy = ('The stick has ' + (Format-IanitorDiskSize $di.AvailableFreeSpace) + ' free; the ticked files need ' + (Format-IanitorDiskSize $need) + '. Press Change and pick another disk (not the formatted disk).'); return
        }
    } catch { }
    $busy = Get-UfTargetBusy $t
    if ($busy) { $script:Uf.TargetWhy = $busy + ' Press Change and pick another disk (not the formatted disk).'; return }
    $script:Uf.Target = $t
}

function Get-UfDiskOfPath([string]$Path) {
    try { $l = $Path.Substring(0, 1); return [int](@(Get-Partition -DriveLetter $l -ErrorAction Stop)[0].DiskNumber) } catch { return -1 }
}

function Select-UfTarget {
    # finding 6 (3 Dec round): Ianitor's own picker; the Windows one is empty in WinPE
    $start = ''; if ($script:Uf.Target) { $start = Split-Path -Parent $script:Uf.Target }
    $f = Select-IanitorFolder -Owner $form -Title 'Where should the recovered files go?' -Note 'Not the formatted disk: that would overwrite the files you want back. A folder "Recovered-..." is made inside the one you pick.' -Start $start -NoX
    if (-not $f) { return }
    $p = $script:Uf.Cur
    $why = ''
    if ($f -match '^[Xx]:') { $why = 'X: is the running Ianitor in memory: it is gone at restart. Pick a real disk.' }
    elseif ($p.Kind -eq 'disk' -and (Get-UfDiskOfPath $f) -eq [int]$p.Number) { $why = 'That folder is on the formatted disk itself. Saving there would overwrite the files you want back. Pick another disk.' }
    if (-not $why) { $why = Get-UfTargetBusy $f }
    if ($why) { $script:Uf.Note = $why; $script:Uf.NoteBad = $true; Show-UfView; return }
    $name = $(if ($p.Kind -eq 'image') { [System.IO.Path]::GetFileNameWithoutExtension($p.Source) } else { 'Disk' + $p.Number })
    $script:Uf.Target = Join-Path $f ('Recovered-' + (Get-UfSafeId $name) + '-' + (Get-Date -Format 'ddMM-HHmm')); $script:Uf.TargetWhy = ''
    $script:Uf.Note = ''; Show-UfView
}

function Start-UfRestore {
    if (-not $script:Uf.Target -or -not $script:Uf.Tree) { return }
    $files = @(Get-UfShownFiles | Where-Object { $_.Tick })
    if (-not $files.Count) { return }
    $busy = Get-UfTargetBusy $script:Uf.Target
    if ($busy) { $script:Uf.Note = $busy; $script:Uf.NoteBad = $true; Show-UfView; return }
    if (Test-Path -LiteralPath $script:Uf.Target) { $script:Uf.Target = $script:Uf.Target + '-' + (Get-Date -Format 'ss') }
    $sel = Join-Path $script:Work ('select-' + (Get-Date -Format 'HHmmss') + '.txt')
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($f in $files) { $lines.Add($f.Pk + "`t" + $f.Id) }
    [System.IO.File]::WriteAllLines($sel, $lines, (New-Object System.Text.UTF8Encoding($false)))
    $sp = Get-UfStatePaths $script:Uf.Cur
    $script:Uf.Step = 'restoring'; $script:Uf.Restore = $null
    Start-UfWorkerJob 'restore' @('--state', $sp.State, '--select', $sel, '--out', $script:Uf.Target, '--report', (Join-Path $script:Uf.Target 'recovery-report.txt'))
    Show-UfView
}

function Stop-UfJob {
    $j = $script:Uf.Job
    if ($j) { try { [System.IO.File]::WriteAllText($j.Stop, 'stop') } catch { } }
    $script:Uf.Note = 'Stopping...'; $script:Uf.NoteBad = $false; Show-UfView
}

function Update-UfStatus {
    if ($script:Uf.Step -eq 'photorec') { Update-UfPhotoRec; return }
    $j = $script:Uf.Job
    if (-not $j) { $script:Timer.Stop(); return }
    $s = $null
    # read with share Delete too, so the worker's os.replace of the status file never fails while it is open here (5 Dec 2026)
    if (Test-Path -LiteralPath $j.Status) {
        try {
            $fs = New-Object System.IO.FileStream($j.Status, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
            try { $sr = New-Object System.IO.StreamReader($fs, [Text.Encoding]::UTF8); $s = $sr.ReadToEnd() | ConvertFrom-Json } finally { $fs.Dispose() }
        } catch { $s = $null }
    }
    if ($s) { $script:Uf.Status = $s }
    $gone = $false; try { $gone = $j.Proc.HasExited } catch { $gone = $true }
    if ((-not $s -or $s.state -eq 'running') -and -not $gone) { Show-UfView; return }
    if ((-not $s -or $s.state -eq 'running') -and $gone) {
        $s = [pscustomobject]@{ state = 'failed'; message = ('The worker stopped without an answer. Its log: ' + $j.Log); result = $null }
    }
    $script:Timer.Stop()
    $script:Uf.Job = $null; $script:Uf.Step = 'idle'
    Clear-UfNotes $script:Uf.Notes; $script:Uf.Notes = @()
    if ($j.Mode -eq 'tree') {
        # 1558A: the list was rebuilt from the saved scan
        if ($s.state -eq 'done') {
            $script:Uf.ScanResult = $s.result; $script:Uf.Note = ''
            try { Import-UfTree (Get-UfStatePaths $script:Uf.Cur).Tree; $script:Uf.TreeBroken = $false; Set-UfDefaultTarget; Show-UfTree } catch { $script:Uf.TreeBroken = $true; $script:Uf.Note = ('The list of files could not be read: ' + $_.Exception.Message); $script:Uf.NoteBad = $true }
        } elseif ($s.state -eq 'stopped') { $script:Uf.Note = [string]$s.message; $script:Uf.NoteBad = $false }
        else { $script:Uf.TreeBroken = $true; $script:Uf.Note = ('The file list could not be rebuilt: ' + [string]$s.message + ' Scan this disk again.'); $script:Uf.NoteBad = $true }
    } elseif ($j.Mode -eq 'scan') {
        if ($s.state -eq 'done') {
            $script:Uf.ScanResult = $s.result; $script:Uf.Note = ''
            try { Import-UfTree (Get-UfStatePaths $script:Uf.Cur).Tree; Set-UfDefaultTarget; Show-UfTree } catch { $script:Uf.Note = ('The list of files could not be read: ' + $_.Exception.Message); $script:Uf.NoteBad = $true }
            if ($s.result -and [int]$s.result.files -eq 0) { $script:Uf.Note = 'The scan found no NTFS files on this disk. Try PhotoRec (step 5).'; $script:Uf.NoteBad = $true }
        } elseif ($s.state -eq 'stopped') { $script:Uf.Note = [string]$s.message; $script:Uf.NoteBad = $false }
        else { $script:Uf.Note = ('The scan failed: ' + [string]$s.message); $script:Uf.NoteBad = $true }
    } elseif ($j.Mode -eq 'restore') {
        if ($s.result) { $script:Uf.Restore = $s.result; $script:Uf.Note = '' }
        if ($s.state -eq 'failed') { $script:Uf.Note = ('The restore failed: ' + [string]$s.message); $script:Uf.NoteBad = $true }
    }
    Show-UfView
}

function Open-UfFolder([string]$Dir) {
    $dossier = 'X:\Program Files\Dossier\dossier.exe'
    try {
        if (Test-Path -LiteralPath $dossier) { Start-Process -FilePath $dossier -ArgumentList ('"' + $Dir.TrimEnd('\') + '\."') | Out-Null; return }
        if ($script:Test -and (Test-Path (Join-Path $env:SystemRoot 'explorer.exe'))) { Start-Process -FilePath (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList ('"' + $Dir + '"') | Out-Null; return }
    } catch { }
    $script:Uf.Note = ('No file manager here. The files are in ' + $Dir); $script:Uf.NoteBad = $false; Show-UfView
}

# ---------------------------------------------------------------------------
# PhotoRec (817A): the right partition, the common types, wait until it has really finished
# ---------------------------------------------------------------------------

# 1439A: the run itself is the shared PhotoRec engine (IanitorPhotoRec.ps1, as PhotoRec-I); this step keeps its own
# choice of types and partition. PhotoRec's own names for the file families (checked against photorec git 02941e1: a name it
# does not know stops it with "Syntax error in command line"; 'heic' is one). doc = old Office, zip = new Office/odt/zip,
# mov = mp4/mov/3gp, riff = avi, asf = wmv, tif = most camera raw files.
$script:PrTypes = @('jpg', 'png', 'gif', 'bmp', 'tif', 'psd', 'pdf', 'doc', 'zip', 'txt', 'mov', 'mkv', 'riff', 'asf', 'mpg')

function Get-UfPrOptions([int]$Part) { return (Get-PrCommand -Part $Part -Types $script:PrTypes) }

function Get-UfKindOfExt([string]$Ext) {
    # this step shows four kinds: music and archives count as other here
    $k = Get-PrKindOfExt $Ext
    if ($k -in @('music', 'archives')) { return 'other' }
    return $k
}

function Start-UfPhotoRec {
    $p = $script:Uf.Cur; $pr = $p.Probe
    $exe = Get-UfPhotoRec
    if (-not $exe -or -not $pr -or $pr.Error) { return }
    $mp = Get-UfMainPart $pr
    if (-not $mp) { $script:Uf.Note = 'No partition with data found for PhotoRec.'; $script:Uf.NoteBad = $true; Show-UfView; return }
    $base = $script:Uf.Target
    if (-not $base) { Set-UfDefaultTarget; $base = $script:Uf.Target }
    if (-not $base) { $script:Uf.Note = 'Choose where the files go first (step 4, Change).'; $script:Uf.NoteBad = $true; Show-UfView; return }
    if ($script:Uf.Restore -and $script:Uf.Restore.out) { $base = [string]$script:Uf.Restore.out }
    $out = Join-Path $base 'PhotoRec'
    if (Test-Path -LiteralPath $out) { $out = $out + '-' + (Get-Date -Format 'HHmmss') }
    [void](New-Item -ItemType Directory -Path $out -Force)
    $dev = Get-PrDevice -Kind $p.Kind -Number $(if ($p.Kind -eq 'disk') { [int]$p.Number } else { -1 }) -Source ([string]$p.Source)
    # it runs in its output folder, so photorec.log lands beside the files (Start-PrJob)
    $j = Start-PrJob -Exe $exe -Device $dev -Command (Get-UfPrOptions ([int]$mp.number)) -Out $out -Work $script:Work
    Add-Member -InputObject $j -NotePropertyName Part -NotePropertyValue ([int]$mp.number)
    Add-Member -InputObject $j -NotePropertyName Waiting -NotePropertyValue $false
    $script:Uf.PrJob = $j; $script:Uf.Pr = $null; $script:Uf.Step = 'photorec'; $script:Uf.Note = ''
    # 1426A: PhotoRec is a child of this window: the notes carry the window's PID
    Clear-UfNotes $script:Uf.PrNotes
    $script:Uf.PrNotes = @(Set-UfNotes $j (Get-IanitorDoingText 'search') ([string]$base) -ProcessId $PID)
    $script:PrTick = 0
    $script:Timer.Start()
    Show-UfView
}

function Update-UfPhotoRec {
    $j = $script:Uf.PrJob; if (-not $j) { return }
    $script:PrTick++
    if ($script:PrTick % 2) { return }   # every second: PhotoRec writes its status once a second; counting files costs
    # 817A: done only when no photorec_win runs and its last files are written (the engine knows how)
    $st = Update-PrJob $j
    $j.Waiting = ($st -in @('finishing', 'stopping'))
    if ($st -eq 'done') {
        $script:Timer.Stop()
        $r = Get-PrResult $j
        $kinds = @{ pictures = 0; documents = 0; video = 0; other = 0 }
        foreach ($f in @(Get-PrFoundFiles $j.Out)) { $kinds[(Get-UfKindOfExt $f.Extension)]++ }
        $res = @{ Total = $r.Total; Bytes = $r.Bytes; Kinds = $kinds; Out = $j.Out; Stopped = $r.Stopped; Full = $r.Full; Error = $r.Error }
        $script:Uf.Pr = $res; $script:Uf.PrJob = $null; $script:Uf.Step = 'idle'
        Clear-UfNotes $script:Uf.PrNotes; $script:Uf.PrNotes = @()
    }
    Show-UfView
}

function Stop-UfPhotoRec {
    param([switch]$Now)
    $j = $script:Uf.PrJob; if (-not $j) { return }
    if ($j -is [hashtable]) { return }   # a drawn state (tests), not a run
    Stop-PrJob $j -Now:$Now
    $script:Uf.Note = 'PhotoRec is stopping; the files it had found stay.'; $script:Uf.NoteBad = $false; Show-UfView
}

# ---------------------------------------------------------------------------
# -Probe: no window
# ---------------------------------------------------------------------------

if ($Probe) {
    foreach ($p in @(Get-UfPatients)) {
        $t = $(if ($p.Kind -eq 'image') { 'image ' + $p.Source } else { 'disk ' + $p.Number + '  ' + $p.Model + '  ' + $p.Bus }) + '  ' + (Format-IanitorDiskSize $p.Size)
        $t
        foreach ($r in @($p.Refuse)) { '    refused: ' + $r }
        if (-not @($p.Refuse).Count) {
            $h = Get-UfHealth $p; '    health: ' + $h.Level + ': ' + ($h.Lines -join ' ')
            $pr = Invoke-UfProbe $p
            if ($pr.Error) { '    ' + $pr.Error } else { foreach ($q in @($pr.partitions)) { '    partition ' + $q.number + ': ' + $q.fs + ', ' + (Format-IanitorDiskSize ([int64]$q.size)) + ', ' + $q.type } }
        }
    }
    return
}

# ---------------------------------------------------------------------------
# The window
# ---------------------------------------------------------------------------

$fw = 820; $fh = 760; if ($TestWidth -gt 0) { $fw = $TestWidth }; if ($TestHeight -gt 0) { $fh = $TestHeight }
$form = New-IanitorForm -Title 'Ianitor - Salvage (recover formatted disk)' -Width $fw -Height $fh
$script:Page = New-IanitorScrollPage $form
$root = $script:Page.Root
$h = New-IanitorHeader 'Salvage (recover formatted disk)'; $h.Location = New-Object System.Drawing.Point(18, 12); $root.Controls.Add($h)
$sub = New-IanitorLabel -Text 'Get the files back from a disk that was formatted by mistake. The disk is only read, never written.' -Dim
$sub.Location = New-Object System.Drawing.Point(20, 46); $root.Controls.Add($sub)
# 1421A: the disks are the shared cards in the list below (step 1); here only the two buttons
$again = New-UfButton 'Look again' 'refresh'; $again.Location = New-Object System.Drawing.Point(20, 74); $root.Controls.Add($again)
$imgBtn = New-UfButton 'Scan an image file...' 'image'; $imgBtn.Location = New-Object System.Drawing.Point(($again.Right + 4), 74); $root.Controls.Add($imgBtn)
$script:List = New-IanitorCardList -Y 120; $root.Controls.Add($script:List)
$credit = 'Engine: RecuperaBit by Andrea Lazzarotto (GPL-3; its source is on the stick in ianitorpe\recuperabit). PhotoRec by Christophe Grenier (GPL). The window and worker are Ianitor''s own.'
[void](Add-IanitorPageFoot -Page $script:Page -Form $form -Credit $credit)
# finding 7 (3 Dec round): no empty strip in the foot. The credit runs beside Close (not above it), and the bar is
# only as tall as the credit needs.
$script:FootCredit = $script:Page.Foot.Controls[0]
$fitFoot = {
    $ft = $script:Page.Foot; $cr = $script:FootCredit
    $cw = [Math]::Max(240, $ft.ClientSize.Width - 180)
    $cr.MaximumSize = New-Object System.Drawing.Size($cw, 0)
    $nh = [Math]::Max(52, $cr.GetPreferredSize((New-Object System.Drawing.Size($cw, 0))).Height + 20)
    if ($ft.Height -ne $nh) { $ft.Height = $nh }
    $cr.Location = New-Object System.Drawing.Point(22, [int](($ft.ClientSize.Height - $cr.Height) / 2))
}
& $fitFoot; $script:Page.Foot.Add_Resize($fitFoot)

# the tree: one control, kept across redraws (Show-UfView puts it back in card 3)
$script:TreeView = New-Object System.Windows.Forms.TreeView
$script:TreeView.CheckBoxes = $true; $script:TreeView.BackColor = $IanitorTheme.SlateDark; $script:TreeView.ForeColor = $IanitorTheme.Text
$script:TreeView.BorderStyle = 'None'; $script:TreeView.Font = $IanitorTheme.UiFont; $script:TreeView.ItemHeight = 22; $script:TreeView.HideSelection = $false
$script:TreeView.Margin = New-Object System.Windows.Forms.Padding(0, 4, 0, 4); $script:TreeView.LineColor = $IanitorTheme.LineSoft
$script:TreeView.DrawMode = 'OwnerDrawText'
$script:TreeView.Add_DrawNode({
    param($s, $e)
    $tn = $e.Node; if (-not $tn.Tag) { $e.DrawDefault = $true; return }
    $n = $script:M[[string]$tn.Tag]; if (-not $n) { $e.DrawDefault = $true; return }
    $g = $e.Graphics; $bd = $e.Bounds
    if ($bd.Width -le 0) { return }
    $sel = (($e.State -band [System.Windows.Forms.TreeNodeStates]::Selected) -ne 0)
    $wid = $s.ClientSize.Width
    $bg = $(if ($sel) { $IanitorTheme.SlateSel } else { $IanitorTheme.SlateDark })
    $b = New-Object System.Drawing.SolidBrush($bg); $g.FillRectangle($b, $bd.X, $bd.Y, ($wid - $bd.X), $bd.Height); $b.Dispose()
    $ico = $(if ($n.Flags -eq 'P') { 'disk' } elseif ($n.Flags -match 'L') { 'lost' } elseif ($n.Dir) { 'folder' } else { @{ pictures = 'picture'; documents = 'file'; video = 'video'; other = 'other' }[$n.Kind] })
    $icol = $(if ($n.Flags -match 'G') { $IanitorTheme.Bad } elseif ($n.Dir) { $IanitorTheme.Amber } else { $IanitorTheme.TextDim })
    $g.DrawImage((New-UfIcon $ico 16 $icol), ($bd.X + 1), ($bd.Y + 3))
    $fg = $(if ($n.Flags -match 'G') { $IanitorTheme.Bad } elseif ($n.Flags -match 'L') { $IanitorTheme.Gold } else { $IanitorTheme.Text })
    $nameW = [Math]::Max(40, $wid - $bd.X - 250)
    [System.Windows.Forms.TextRenderer]::DrawText($g, $tn.Text, $IanitorTheme.UiFont, (New-Object System.Drawing.Rectangle(($bd.X + 20), $bd.Y, $nameW, $bd.Height)), $fg, ([System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, EndEllipsis, NoPrefix'))
    $sz = $(if ($n.Dir) { Get-UfCount $n $script:Uf.Filter -Bytes } else { $n.Size })
    [System.Windows.Forms.TextRenderer]::DrawText($g, (Format-IanitorDiskSize $sz), $IanitorTheme.UiFont, (New-Object System.Drawing.Rectangle(($wid - 235), $bd.Y, 85, $bd.Height)), $IanitorTheme.TextDim, ([System.Windows.Forms.TextFormatFlags]'Right, VerticalCenter, NoPrefix'))
    if ($n.Time) { [System.Windows.Forms.TextRenderer]::DrawText($g, $n.Time, $IanitorTheme.UiFont, (New-Object System.Drawing.Rectangle(($wid - 140), $bd.Y, 136, $bd.Height)), $IanitorTheme.TextDim, ([System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, NoPrefix')) }
})
$script:TreeView.Add_BeforeExpand({
    param($s, $e)
    $tn = $e.Node
    if ($tn.Nodes.Count -eq 1 -and -not $tn.Nodes[0].Tag) {
        $script:Muted = $true; $s.BeginUpdate(); $tn.Nodes.Clear(); Add-UfTreeKids $tn.Nodes ([string]$tn.Tag); $s.EndUpdate(); $script:Muted = $false
    }
})
$script:TreeView.Add_AfterCheck({
    param($s, $e)
    if ($script:Muted -or -not $e.Node.Tag) { return }
    Set-UfTick ([string]$e.Node.Tag) $e.Node.Checked
    $script:Muted = $true; Update-UfTreeChecks $s.Nodes; $script:Muted = $false
    if ($script:TickLine) { $script:TickLine.Controls[1].Text = (Get-UfTickedLine) }
    Set-UfRestoreButton
})
$script:FindBox = New-Object System.Windows.Forms.TextBox; $script:FindBox.Width = 170; $script:FindBox.BackColor = $IanitorTheme.SlateDark; $script:FindBox.ForeColor = $IanitorTheme.Text
$script:FindBox.Add_KeyDown({ param($s, $e) if ($e.KeyCode -eq 'Return') { $e.SuppressKeyPress = $true; Find-UfName } })
$script:FindBox.Add_TextChanged({ $script:Uf.FindAt = -1 })
$script:FindNote = New-IanitorLabel -Text '' -Dim
$script:TickLine = $null

$script:Muted = $false
$again.Add_Click({ if ($script:Uf.Step -in @('scanning', 'restoring', 'photorec')) { return }; Update-UfPatients; Show-UfView })
$imgBtn.Add_Click({
    if ($script:Uf.Step -in @('scanning', 'restoring', 'photorec')) { return }
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = 'Disk images (*.img;*.dd;*.raw;*.bin;*.vhd;*.001)|*.img;*.dd;*.raw;*.bin;*.vhd;*.001|All files (*.*)|*.*'
    $dlg.Title = 'An image (a sector-by-sector copy) of the formatted disk'
    if ($dlg.ShowDialog() -ne 'OK') { return }
    if ($dlg.FileName -match '\.vhdx$') { $script:Uf.Note = 'A .vhdx is not a plain image. Attach it in Disk Management first; it then shows as a disk here.'; $script:Uf.NoteBad = $true; Show-UfView; return }
    $x = New-UfImagePatient -Path $dlg.FileName -Number (100 + $script:UfExtra.Count) -Model ([System.IO.Path]::GetFileName($dlg.FileName))
    Add-UfCard $x
    $script:UfExtra.Add($x); $script:Uf.Cur = $x; $script:Uf.Folded = $true; Update-UfPatients; Show-UfView
})
$script:Timer = New-Object System.Windows.Forms.Timer; $script:Timer.Interval = 500
$script:Timer.Add_Tick({ Update-UfStatus })
$script:LastW = 0
$form.Add_Resize({ $w = $script:Page.Root.ClientSize.Width; if ([Math]::Abs($w - $script:LastW) -gt 8) { $script:LastW = $w; Show-UfView } })
$form.Add_FormClosing({
    param($s, $e)
    if ($RenderPng -or $RenderAll) { return }
    # 1508: this is also what Effigi's close request ends up in (Close-IanitorWinProcessWindow = the window's own X):
    # idle = it closes; scanning / restoring / PhotoRec = "Stop it and close?", No cancels the close (Effigi then says it
    # did not close and opens no second Recover formatted disk)
    if ($script:Uf.Step -eq 'scanning') {
        $a = Get-UfAnswer 'A scan is running. Stop it and close? What it has read is saved, and you can carry on next time.'
        if ($a -ne 'Yes') { $e.Cancel = $true; return }
        Stop-UfJob
    } elseif ($script:Uf.Step -eq 'restoring') {
        $a = Get-UfAnswer 'Restoring is running. Stop it and close? Files already restored stay.'
        if ($a -ne 'Yes') { $e.Cancel = $true; return }
        Stop-UfJob
    } elseif ($script:Uf.Step -eq 'photorec') {
        $a = Get-UfAnswer 'PhotoRec is running. Stop it and close? Files already found stay.'
        if ($a -ne 'Yes') { $e.Cancel = $true; return }
        # the patched PhotoRec stops by itself once asked (it finishes its file); nothing watches an unpatched one after this
        $j = $script:Uf.PrJob
        Stop-UfPhotoRec -Now:($j -and $j -isnot [hashtable] -and -not $j.Patched)
    }
    $script:Timer.Stop()
})
$form.Add_FormClosed({
    # the worker's note carries the worker's PID: while it is still saving after a Stop, the disk stays noted as read, and the
    # note goes with the process (a note of a dead process is dropped). PhotoRec's carries this window's PID: removed now.
    $alive = @(@($script:Uf.Notes) | Where-Object { $_ -and (Get-Process -Id ([int]$_.Pid) -ErrorAction SilentlyContinue) })
    if (-not $alive.Count) { Clear-UfNotes $script:Uf.Notes }
    Clear-UfNotes $script:Uf.PrNotes
})

Update-UfPatients
Show-UfView
if ($AutoScan -and $script:Uf.Cur -and -not (Get-UfScanGate)) { Start-UfScan -Fresh }   # tests only: a scan already runs when the window opens

# ---------------------------------------------------------------------------
# Renders (tests only): one made-up state, or all of them in one process
# ---------------------------------------------------------------------------

function Get-UfAllText($Ctl) {
    # every label's text under a control, one per line (a test reads what the cards say)
    $out = @()
    foreach ($c in @($Ctl.Controls)) {
        if ($c -is [System.Windows.Forms.Label] -and $c.Text) { $out += ($c.Text -replace "`r`n", ' / ') }
        if ($c.Controls.Count) { $out += @(Get-UfAllText $c) }
    }
    return $out
}

function Write-UfInfo([string]$Png) {
    # tests only: what the window shows, as text beside the picture
    $h = $script:Uf.Hand
    $cards = @($script:List.Controls | ForEach-Object { if ($_ -is [System.Windows.Forms.Panel]) { @(Get-UfAllText $_) } })
    $lines = @(('HandState=' + $(if ($h) { $h.State } else { 'none' })), ('Chosen=' + $(if ($script:Uf.Cur) { $script:Uf.Cur.Number } else { 'none' })),
               ('Folded=' + [bool]($script:Uf.Folded -and ($script:Uf.Cur -or ($h -and $h.Fold)))), ('Line=' + $(if ($h) { $h.Line } else { '' })), ('Note=' + $script:Uf.Note),
               ('EffigiArgs=' + $script:Uf.Args), 'Text:') + $cards
    [System.IO.File]::WriteAllLines(($Png + '.info.txt'), [string[]]$lines)
}

function Set-UfRenderState([string]$State) {
    # resets to the chosen patient and dresses the window for one state
    if ($State -eq 'handoff') { Show-UfView; return }   # as it was opened (-Disk / -DiskKey / -From), nothing chosen for it
    $pick = $null
    if ($RenderPatient -ge 0) { $pick = Get-UfPatientByNumber $RenderPatient }
    $want = @{ smartwarn = 'smart'; ssd = 'ssd'; nonntfs = 'exfat' }[$State]
    if ($want) { $pick = @($script:Uf.Patients | Where-Object { [string]$_.Serial -eq $want })[0] }
    if (-not $pick -and -not $script:Uf.Cur) { $pick = @($script:Uf.Patients | Where-Object { -not (Get-UfWhy $_) })[0] }
    if ($pick) { $script:Uf.Cur = $pick }
    $script:Uf.Folded = ($State -ne 'list')   # the first picture shows the whole list; the others the chosen disk and "Change disk..."
    Reset-UfPatient
    $p = $script:Uf.Cur
    if (-not $p.Probe) { [void](Invoke-UfProbe $p) }
    $fakeTree = { if ($RenderTree) { Import-UfTree $RenderTree; $script:Uf.ScanResult = [pscustomobject]@{ files = (Get-UfCount $script:M['ROOT'] 'all'); partitions = @(1); seconds = 2.1 }; Set-UfDefaultTarget; Show-UfTree } }
    switch ($State) {
        'resume'    { $script:Uf.Note = '' ; $sp = Get-UfStatePaths $p; [System.IO.File]::WriteAllText($sp.Side, ('{"source":"x","size":' + [int64]$p.Size + ',"next_sector":1,"done":false,"started":"","elapsed":0,"saved":"2026-12-03 10:12:44","bad_blocks":0,"total":2,"pct":42.3}')); if (-not (Test-Path -LiteralPath $sp.State)) { [System.IO.File]::WriteAllText($sp.State, 'render') } }
        'scanning'  { $script:Uf.Step = 'scanning'; $script:Uf.Status = [pscustomobject]@{ phase = 'scan'; pct = 42; eta_s = 2110; message = '215 040 of 512 000 MB read'; bad_blocks = 0 } }
        'found'     { & $fakeTree }
        'filtered'  { & $fakeTree; $script:Uf.Filter = 'pictures'; Show-UfTree; foreach ($tn in $script:TreeView.Nodes) { $tn.Expand() } }
        'restoring' { & $fakeTree; $script:Uf.Step = 'restoring'; $script:Uf.Status = [pscustomobject]@{ phase = 'restore'; pct = 63; message = '351 of 559 files: Photos\Holiday 2025\IMG_1004.jpg' } }
        'restored'  { & $fakeTree; $script:Uf.Restore = [pscustomobject]@{ restored = 559; bytes = 93068918; stopped = $false; out = $script:Uf.Target; report = (Join-Path $script:Uf.Target 'recovery-report.txt')
                          failed = @([pscustomobject]@{ path = 'Lost folder 7\compressed-notes.txt'; why = 'NTFS-compressed (Ianitor cannot unpack these files yet)' }); damaged = @() } }
        'photorec'  { & $fakeTree; $script:Uf.Step = 'photorec'; $script:Uf.PrJob = @{ Part = 2; Found = 37; Waiting = $false } }
        'photorecdone' { $script:Uf.Pr = @{ Total = 55; Bytes = 9.4MB; Kinds = @{ pictures = 31; documents = 23; video = 0; other = 1 }; Out = 'E:\ianitorpe\recovered\Disk1-0312-1412\PhotoRec'; Stopped = $false; Error = '' } }
    }
    Show-UfView
}

function Save-UfRender([string]$Png) {
    [System.Windows.Forms.Application]::DoEvents()
    $wd = $form.Width; $ht = $form.Height
    $bmp = New-Object System.Drawing.Bitmap($wd, $ht)
    $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $wd, $ht)))
    $bmp.Save($Png, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
}

function Invoke-UfScrollTo([string]$Which) {
    # renders show the step that matters: scroll the page so that card is in view
    $i = @{ found = 2; filtered = 2; restoring = 3; restored = 3; photorec = 4; photorecdone = 4; auto = 2 }[$Which]
    if ($null -eq $i) { return }
    # the numbers count the disk list as card 0 (it is one panel, not a card of the page): step 3 = card 2
    $cards = @($script:List.Controls | Where-Object { $_ -is [System.Windows.Forms.FlowLayoutPanel] })
    $i = $i - 1
    if ($i -ge 0 -and $cards.Count -gt $i) { $root.AutoScrollPosition = New-Object System.Drawing.Point(0, [Math]::Max(0, $script:List.Top + $cards[$i].Top - 10)) }
}

# an error in the window is logged and shown in the note line, never in .NET's own box (IanitorCommon.ps1)
Register-IanitorErrorCatch -Tool 'unformat' -Form $form -RenderPng $(if ($RenderPng) { $RenderPng } elseif ($RenderAll) { Join-Path $RenderAll 'unformat' } else { '' }) -OnError { param($t) $script:Uf.Note = $t; $script:Uf.NoteBad = $true; Show-UfView }

if ($RenderPng -or $RenderAll) {
    $form.ShowInTaskbar = $false
    $form.Add_Shown({
      try {
        if ($RenderAll) {
            foreach ($st in @('list', 'smartwarn', 'ssd', 'nonntfs', 'resume', 'scanning', 'found', 'filtered', 'restoring', 'restored', 'photorec', 'photorecdone')) {
                $root.AutoScrollPosition = New-Object System.Drawing.Point(0, 0)
                Set-UfRenderState $st; [System.Windows.Forms.Application]::DoEvents(); Invoke-UfScrollTo $st
                Save-UfRender (Join-Path $RenderAll ('unformat-' + $st + '.png'))
                if ($st -eq 'resume') { $sp = Get-UfStatePaths $script:Uf.Cur; Remove-Item -LiteralPath $sp.Side, $sp.State -Force -ErrorAction SilentlyContinue }
            }
        } elseif ($AutoJob) {
            Set-UfRenderState 'list'
            $wait = { param($sec) $until = (Get-Date).AddSeconds($sec); while ($script:Uf.Step -ne 'idle' -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 100; [System.Windows.Forms.Application]::DoEvents() } }
            # tests: the notes the run leaves while it works (1426A), 'tool:Number:writes:doing' for each, read right after the start
            $seeNotes = { @(Get-ChildItem -LiteralPath (Get-IanitorInUseDir) -Filter 'disk*.json' -ErrorAction SilentlyContinue | ForEach-Object { try { $n = [IO.File]::ReadAllText($_.FullName) | ConvertFrom-Json; ([string]$n.Tool + ':' + [string]$n.Number + ':' + [string]$n.Writes + ':' + [string]$n.Doing) } catch { } }) -join ' | ' }
            $nt = [ordered]@{ Scan = ''; Restore = ''; After = '' }
            if ($AutoJob -in @('scan', 'restore', 'all')) { Start-UfScan -Fresh; $nt.Scan = & $seeNotes; & $wait 300 }
            if ($AutoJob -in @('restore', 'all')) { Start-UfRestore; $nt.Restore = & $seeNotes; & $wait 300 }
            if ($AutoJob -in @('photorec', 'all')) { Start-UfPhotoRec; & $wait 300 }
            $nt.After = & $seeNotes
            $sum = [ordered]@{ Notes = $nt; Scan = $script:Uf.ScanResult; Restore = $script:Uf.Restore; PhotoRec = $script:Uf.Pr; Target = $script:Uf.Target; TargetWhy = $script:Uf.TargetWhy; Note = $script:Uf.Note }
            [System.IO.File]::WriteAllText(($RenderPng + '.json'), ($sum | ConvertTo-Json -Depth 6))
            Show-UfView; [System.Windows.Forms.Application]::DoEvents()
            Invoke-UfScrollTo $(if ($AutoJob -eq 'photorec') { 'photorecdone' } elseif ($AutoJob -eq 'scan') { 'found' } else { 'restored' })
            Save-UfRender $RenderPng
        } else {
            Set-UfRenderState $RenderState; [System.Windows.Forms.Application]::DoEvents(); Invoke-UfScrollTo $RenderState
            if ($script:Test -and $env:IANITOR_TEST_COPYFIRST -and $script:Uf.Cur) { Open-UfEffigi }   # test hook: press "Copy it first"
            Save-UfRender $RenderPng
            Write-UfInfo $RenderPng
        }
      } catch { $ep = $(if ($RenderPng) { $RenderPng } else { Join-Path $RenderAll 'unformat' }); [System.IO.File]::WriteAllText(($ep + '.error.txt'), ($_ | Out-String) + $_.ScriptStackTrace) }
      $form.Close()
    })
    [void]$form.ShowDialog(); if ($RenderAll) { "wrote $RenderAll" } else { "wrote $RenderPng" }; return
}

[void]$form.ShowDialog()
