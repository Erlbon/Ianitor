<#
  ianitor-photorec.ps1 - PhotoRec-I: PhotoRec in an Ianitor window. Dig deleted or lost files out of a disk by their
  content. Decisions (Erlend, 4 Dec 2026): 1430B no QPhotoRec, our window instead; 1435C a partition or the whole
  disk, and on a partition whose file system still works "only the free space" (the start there) or "everywhere";
  1436B tick boxes by kind, Pictures, Documents and Video ticked at the start, Music, Archives, "Everything PhotoRec
  knows"; 1437B the finds sorted afterwards into Pictures, Documents, Video, Music, Archives, Other, names kept;
  1438A a new folder on the stick (as Recover formatted disk 816A), Change for another disk, a clear stop when the
  target fills; 1439A one PhotoRec engine (IanitorPhotoRec.ps1) shared with Recover formatted disk's step 5.
  Settled by earlier rules: one window, steps top to bottom; SMART first ("Copy it first" / "Dig anyway"); the patient
  is only read and never a target; waited for until PhotoRec's last file is written (817A); "Open the full PhotoRec"
  in the foot; "PhotoRec" with a raised amber "i" where we draw the name, "PhotoRec-I" in plain text; Disk Generalmajor
  opens it with the disk chosen (-Disk n, 1420D).
  Skip small pictures (Erlend, 4 Dec 2026): 1462A under 100,000 pixels (width times height); 1463A no byte minimum;
  1464A ticked at the start; 1465A the words below; 1466A usable with Everything too; 1467A Recover formatted disk
  keeps no filter. JPG and PNG only (photorec-image-min.patch, upstream PR 214); a picture whose size cannot be read
  is kept.

  - The engine is PhotoRec from our build (upstream git 02941e1, 1460A) with the status patch and photorec-image-min.patch (upstream PR 214; testdisk\source\patches): a real percent, time
    left and a clean stop. CGSecurity's own build works too, without percent (the engine says how).
  - Outside the PE only image files.

  Modes:
    ianitor-photorec.ps1                   the window (-Disk <n>: that disk chosen at the start)
    Test only (never a real disk):
    -Images <json>        patients whose "disk" is an image file: [{Number, Model, Bus, Media, Serial, Health,
                          ReadUnc, Wear, Image, Size}]
    -RenderPng <png> [-RenderState <state>] [-RenderPatient N] [-TestWidth W] [-TestHeight H]   draw one state, exit
    -RenderAll <folder>   every state to <folder>\photorec-<state>.png in ONE process (needs -Images)
    -AutoJob dig|stop|again     (with -Images -RenderPng) digs with the real PhotoRec through the window (stop: stops it
                          after the first files; again: digs into a chosen folder, clicks "Dig again" and records the target) and writes <png>.json with what happened
    -PhotoRec <exe> -WorkDir <dir> -TargetDir <dir>

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1, IanitorCommon.ps1, IanitorHealth.ps1, IanitorWipe.ps1,
  IanitorTestDisk.ps1 (the full PhotoRec's console) and IanitorPhotoRec.ps1. ASCII only.
#>
[CmdletBinding()]
param(
    [int]$Disk = -1,
    [string]$Images,
    [string]$RenderPng,
    [ValidateSet('list', 'smartwarn', 'parts', 'whole', 'kinds', 'digging', 'done', 'full', 'auto')]
    [string]$RenderState = 'list',
    [string]$RenderAll,
    [int]$RenderPatient = -1,
    [int]$TestWidth = 0,
    [int]$TestHeight = 0,
    [ValidateSet('', 'dig', 'stop', 'again')]
    [string]$AutoJob = '',
    [string]$PhotoRec,
    [string]$WorkDir,
    [string]$TargetDir
)
if (($AutoJob -or $RenderAll) -and -not $Images) { throw '-AutoJob and -RenderAll are for tests: they need -Images.' }
if ($AutoJob -and -not $RenderPng) { throw '-AutoJob needs -RenderPng.' }

$ErrorActionPreference = 'Stop'
$script:PrShared = $PSScriptRoot
if (-not (Test-Path (Join-Path $script:PrShared 'IanitorTheme.ps1'))) { $script:PrShared = Join-Path (Split-Path -Parent $PSScriptRoot) 'owntools' }
. (Join-Path $script:PrShared 'IanitorTheme.ps1')
. (Join-Path $script:PrShared 'IanitorCommon.ps1')
$hl = Join-Path $script:PrShared 'IanitorHealth.ps1'; if (Test-Path -LiteralPath $hl) { . $hl }
. (Join-Path $script:PrShared 'IanitorTestDisk.ps1')
. (Join-Path $script:PrShared 'IanitorPhotoRec.ps1')
$wipeLib = Join-Path $PSScriptRoot 'IanitorWipe.ps1'
if (-not (Test-Path -LiteralPath $wipeLib)) { $wipeLib = Join-Path (Split-Path -Parent $PSScriptRoot) 'footgun\IanitorWipe.ps1' }
. $wipeLib

$script:Test = [bool]$Images
if ($Images) { $Images = (Resolve-Path -LiteralPath $Images).Path }
$script:IsPe = Test-FgIsPe
if (-not $WorkDir) { $WorkDir = $(if ($script:IsPe) { Join-Path $env:SystemRoot 'Temp\ianitor-photorec' } else { Join-Path ([System.IO.Path]::GetTempPath()) 'ianitor-photorec' }) }
$script:Work = $WorkDir
if (-not (Test-Path -LiteralPath $script:Work)) { [void](New-Item -ItemType Directory -Path $script:Work -Force) }
$script:Inv = [System.Globalization.CultureInfo]::InvariantCulture
$script:Exe = Get-PrExe $PhotoRec
$script:Title = 'PhotoRec-I'

# ---------------------------------------------------------------------------
# Small helpers
# ---------------------------------------------------------------------------

function Format-PrSize([double]$B) {
    if ($B -ge 1TB) { return ($B / 1TB).ToString('0.0', $script:Inv) + ' TB' }
    if ($B -ge 1GB) { return ($B / 1GB).ToString('0.0', $script:Inv) + ' GB' }
    if ($B -ge 1MB) { return ($B / 1MB).ToString('0', $script:Inv) + ' MB' }
    if ($B -ge 1KB) { return ([Math]::Round($B / 1KB)).ToString($script:Inv) + ' kB' }
    return ([int64]$B).ToString($script:Inv) + ' bytes'
}

function Format-PrLeft([int]$Sec) {
    if ($Sec -lt 0) { return '' }
    if ($Sec -lt 60) { return 'less than a minute left' }
    if ($Sec -lt 3600) { $m = [int][Math]::Ceiling($Sec / 60.0); return ('about ' + $m + ' minute' + $(if ($m -ne 1) { 's' } else { '' }) + ' left') }
    $h = [int][Math]::Floor($Sec / 3600); $m = [int][Math]::Round(($Sec % 3600) / 60.0)
    return ('about ' + $h + ' h ' + $m + ' min left')
}

function Get-PrSafeId([string]$T) { return (($T -replace '[^A-Za-z0-9._-]', '_') -replace '_+', '_').Trim('_') }
function Get-PrStick { $s = $null; try { $s = Find-IanitorStick } catch { }; return $s }

function Get-PrRecoveredRoot {
    if ($TargetDir) { return $TargetDir }
    if ($script:Test) { return (Join-Path $script:Work 'recovered') }
    $s = Get-PrStick
    if ($s) { return ($s + '\ianitorpe\recovered') }
    return ''
}

# ---------------------------------------------------------------------------
# Patients (as TestDisk-I)
# ---------------------------------------------------------------------------

$script:PrExtra = New-Object System.Collections.Generic.List[object]   # image files added with "Open an image file"

function New-PrImagePatient([string]$Path, [int]$Number, [string]$Model, [string]$Bus = 'Image', [string]$Media = '', [string]$Serial = '', [string]$Health = '', $ReadUnc = $null, $Wear = $null) {
    $len = [int64](Get-Item -LiteralPath $Path).Length
    return [pscustomobject]@{ Number = $Number; Model = $Model; Size = $len; Bus = $Bus; Media = $Media; Serial = $Serial
        Source = $Path; Kind = 'image'; Refuse = @(); Health = $Health; ReadUnc = $ReadUnc; Wear = $Wear; CountersOk = ($null -ne $ReadUnc)
        DiskId = $null; Parts = @(); Sector = 512; PrParts = $null; PrPartsErr = '' }
}

function Get-PrPatients {
    $out = New-Object System.Collections.Generic.List[object]
    if ($script:Test) {
        $entries = Get-Content -LiteralPath $Images -Raw | ConvertFrom-Json
        foreach ($e in $entries) {
            $p = New-PrImagePatient -Path ([string]$e.Image) -Number ([int]$e.Number) -Model ([string]$e.Model) -Bus ([string]$e.Bus) -Media ([string]$e.Media) -Serial ([string]$e.Serial) -Health ([string]$e.Health) -ReadUnc $e.ReadUnc -Wear $e.Wear
            if ($e.Size) { Add-Member -InputObject $p -NotePropertyName ShowSize -NotePropertyValue ([int64]$e.Size) }
            $out.Add($p)
        }
    } else {
        $health = @{}
        if (Get-Command Get-HealthModel -ErrorAction SilentlyContinue) { try { foreach ($h in @(Get-HealthModel)) { $health[[string]$h.Number] = $h } } catch { } }
        $ids = @{}; if (Get-Command Get-IanitorDiskIds -ErrorAction SilentlyContinue) { $ids = Get-IanitorDiskIds }
        foreach ($d in @(Get-FgDisks -NoProbe -NoHive)) {
            # Viper's refusals are for wiping; reading refuses only the stick, the running Ianitor and its source disk
            $ref = @(@($d.Refuse) | Where-Object { $_ -match 'IanitorPE stick|running Ianitor|started from this disk|could not be read|No media' } |
                     ForEach-Object { $_ -replace 'It cannot be wiped from here\.', 'PhotoRec-I does not dig in it.' -replace ', so Viper cannot tell', ', so this tool cannot tell' })
            if (-not $script:IsPe) { $ref += 'Outside Ianitor only image files can be used here: use "Open an image file".' }
            $h = $health[[string]$d.Number]
            $out.Add([pscustomobject]@{ Number = [int]$d.Number; Model = [string]$d.Model; Size = [int64]$d.Size; Bus = [string]$d.Bus
                Media = [string]$d.Media; Serial = [string]$d.Serial; Source = ('\\.\PhysicalDrive' + [int]$d.Number); Kind = 'disk'
                Refuse = $ref; Health = $(if ($h) { [string]$h.Health } else { '' }); ReadUnc = $(if ($h) { $h.ReadUnc } else { $null })
                Wear = $(if ($h) { $h.Wear } else { $null }); CountersOk = $(if ($h) { [bool]$h.CountersOk } else { $false })
                DiskId = $ids[[int]$d.Number]; Parts = @($d.Partitions); Sector = 512; PrParts = $null; PrPartsErr = '' })
        }
    }
    foreach ($x in $script:PrExtra) { $out.Add($x) }
    return $out.ToArray()
}

function Get-PrShowSize($P) { if ($P.PSObject.Properties['ShowSize']) { return [int64]$P.ShowSize }; return [int64]$P.Size }

function Get-PrPatientLine($P) {
    if ($P.Kind -eq 'image' -and -not $script:Test) { return ('Image ' + [System.IO.Path]::GetFileName($P.Source) + '  ' + (Format-PrSize $P.Size)) }
    if ($P.Kind -eq 'image') { return ('Disk ' + $P.Number + '  "' + $P.Model + '"  ' + (Format-PrSize (Get-PrShowSize $P)) + '  ' + $P.Bus) }
    return (Format-IanitorDiskLine -Number $P.Number -Model $P.Model -SizeText (Format-PrSize $P.Size) -Bus $P.Bus -Id $P.DiskId -Partitions $P.Parts -Serial ([string]$P.Serial))
}

function Get-PrHealth($P) {
    # as TestDisk-I (1393A) and Recover formatted disk (811B): plain words from SMART. Level ok | warn | unknown | image
    $lines = @()
    if ($P.Health -and $P.Health -notin @('Healthy', 'OK', 'Unknown')) { $lines += ('Windows reports this disk''s health as "' + $P.Health + '".') }
    if ($null -ne $P.ReadUnc -and [int]$P.ReadUnc -gt 0) { $lines += ([string]$P.ReadUnc + ' read errors the disk could not correct (SMART).') }
    if ($null -ne $P.Wear -and [int]$P.Wear -ge 90) { $lines += ([string]$P.Wear + ' % of its life is used (SMART).') }
    if ($lines.Count) { return @{ Level = 'warn'; Lines = $lines } }
    if ($P.Kind -eq 'image' -and -not $P.Health) { return @{ Level = 'image'; Lines = @('An image file: digging in it cannot harm a disk.') } }
    if (-not $P.Health -or $P.Health -eq 'Unknown') { return @{ Level = 'unknown'; Lines = @('Its health (SMART) could not be read. PhotoRec reads the whole place it digs in once.') } }
    $t = 'Health (SMART): no warning signs.'; if (-not $P.CountersOk) { $t = 'Health: Windows says healthy (the detailed SMART counters could not be read).' }
    return @{ Level = 'ok'; Lines = @($t) }
}

function Get-PrDev($P) { return (Get-PrDevice -Kind $P.Kind -Number $P.Number -Source $P.Source) }

function Get-PrPartLine($Q, [int]$Sector = 512) {
    # 'Partition 2, NTFS "NEWVOL"   496 MB' / 'Partition 3, unknown (lost or formatted)   12 GB'
    $t = 'Partition ' + $Q.No + ', '
    if ($Q.Fs) { $t += $Q.Fs } elseif ($Q.Type -match 'Reserved') { $t += $Q.Type } else { $t += 'unknown (lost or formatted)' }
    if ($Q.Label -and $Q.Label -ne $Q.PartName -and $Q.Label -ne 'Microsoft reserved partition') { $t += (' "' + $Q.Label + '"') }
    return ($t + '   ' + (Format-PrSize ([double]$Q.Size * $Sector)))
}

# ---------------------------------------------------------------------------
# Icons (16-unit grid; an icon beside every section and button)
# ---------------------------------------------------------------------------

$script:PrIcons = @{}
function New-PrIcon {
    param([string]$Kind, [int]$Size = 16, $Color = $null)
    if ($null -eq $Color) { $Color = $IanitorTheme.Amber }
    $key = $Kind + ':' + $Size + ':' + $Color.ToArgb()
    if ($script:PrIcons.ContainsKey($key)) { return $script:PrIcons[$key] }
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
        'carve' { $g.DrawLine($pen, (P 3), (P 13), (P 10), (P 6)); $g.DrawArc($pen, (P 6), (P 1.5), (P 9), (P 9), 200, 140) }
        'folder' { $g.DrawPolygon($pen, (Poly @(1.5, 3.5, 6, 3.5, 7.5, 5, 14.5, 5, 14.5, 13.5, 1.5, 13.5))) }
        'file' { $g.DrawPolygon($pen, (Poly @(3.5, 1.5, 9.5, 1.5, 12.5, 4.5, 12.5, 14.5, 3.5, 14.5))); $g.DrawLine($pen, (P 5.5), (P 8), (P 10.5), (P 8)); $g.DrawLine($pen, (P 5.5), (P 11), (P 10.5), (P 11)) }
        'picture' { $g.DrawRectangle($pen, (P 1.5), (P 2.5), (P 13), (P 11)); $g.DrawLines($pen, (Poly @(2, 12.5, 6, 7.5, 9, 10.5, 11, 8.5, 14, 12))); $g.FillEllipse($br, (P 10), (P 4.5), (P 2.2), (P 2.2)) }
        'video' { $g.DrawRectangle($pen, (P 1.5), (P 4), (P 9.5), (P 8)); $g.DrawPolygon($pen, (Poly @(11, 7, 14.5, 5, 14.5, 11, 11, 9))) }
        'music' { $g.DrawLine($pen, (P 6), (P 12), (P 6), (P 2.5)); $g.DrawLine($pen, (P 6), (P 2.5), (P 13), (P 1.5)); $g.DrawLine($pen, (P 13), (P 1.5), (P 13), (P 11)); $g.FillEllipse($br, (P 2.5), (P 10), (P 4), (P 3.5)); $g.FillEllipse($br, (P 9.5), (P 9), (P 4), (P 3.5)) }
        'archive' { $g.DrawRectangle($pen, (P 2), (P 5), (P 12), (P 9)); $g.DrawPolygon($pen, (Poly @(2, 5, 5, 2, 11, 2, 14, 5))); $g.DrawLine($pen, (P 8), (P 2), (P 8), (P 5)) }
        'all' { foreach ($y in 3, 7.5, 12) { $g.FillEllipse($br, (P 1.5), (P ($y - 1)), (P 2.2), (P 2.2)); $g.DrawLine($pen, (P 5.5), (P $y), (P 14.5), (P $y)) } }
        'tick' { $g.DrawRectangle($pen, (P 2), (P 2), (P 12), (P 12)); $g.DrawLine($pen, (P 4.5), (P 8.5), (P 7), (P 11)); $g.DrawLine($pen, (P 7), (P 11), (P 11.5), (P 5)) }
        'untick' { $g.DrawRectangle($pen, (P 2), (P 2), (P 12), (P 12)) }
        'radio' { $g.DrawEllipse($pen, (P 2), (P 2), (P 12), (P 12)); $g.FillEllipse($br, (P 5), (P 5), (P 6), (P 6)) }
        'unradio' { $g.DrawEllipse($pen, (P 2), (P 2), (P 12), (P 12)) }
        'copy' { $g.DrawRectangle($pen, (P 1.5), (P 4.5), (P 9), (P 10)); $g.DrawLines($pen, (Poly @(5, 4.5, 5, 1.5, 14.5, 1.5, 14.5, 11.5, 10.5, 11.5))) }
        'console' { $g.DrawRectangle($pen, (P 1.5), (P 2.5), (P 13), (P 11)); $g.DrawLines($pen, (Poly @(4, 6, 6.5, 8, 4, 10))); $g.DrawLine($pen, (P 8), (P 10.5), (P 12), (P 10.5)) }
        'ok' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 4.5), (P 8.5), (P 7), (P 11)); $g.DrawLine($pen, (P 7), (P 11), (P 11.5), (P 5)) }
        'bad' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 5), (P 5), (P 11), (P 11)); $g.DrawLine($pen, (P 11), (P 5), (P 5), (P 11)) }
        'warn' { $g.DrawPolygon($pen, (Poly @(8, 1.5, 15, 14.5, 1, 14.5))); $g.DrawLine($pen, (P 8), (P 6), (P 8), (P 10)); $g.FillEllipse($br, (P 7.2), (P 11.4), (P 1.6), (P 1.6)) }
        'info' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 8), (P 7), (P 8), (P 12)); $g.FillEllipse($br, (P 7.2), (P 3.8), (P 1.6), (P 1.6)) }
        'clock' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 8), (P 4), (P 8), (P 8)); $g.DrawLine($pen, (P 8), (P 8), (P 11), (P 10)) }
        'refresh' { $g.DrawArc($pen, (P 2.5), (P 2.5), (P 11), (P 11), 30, 290); $g.DrawLine($pen, (P 13.5), (P 2.5), (P 13.5), (P 6.5)); $g.DrawLine($pen, (P 13.5), (P 6.5), (P 9.5), (P 6.5)) }
        'stop' { $g.FillRectangle($br, (P 3), (P 3), (P 10), (P 10)) }
        'play' { $g.FillPolygon($br, (Poly @(4, 2.5, 13, 8, 4, 13.5))) }
        'change' { $g.DrawPolygon($pen, (Poly @(1.5, 3.5, 6, 3.5, 7.5, 5, 14.5, 5, 14.5, 13.5, 1.5, 13.5))); $g.DrawLine($pen, (P 5), (P 9.5), (P 11), (P 9.5)); $g.DrawLines($pen, (Poly @(9, 7.5, 11, 9.5, 9, 11.5))) }
    }
    $pen.Dispose(); $br.Dispose(); $g.Dispose()
    $script:PrIcons[$key] = $bmp
    return $bmp
}

# ---------------------------------------------------------------------------
# Building blocks (as TestDisk-I)
# ---------------------------------------------------------------------------

function Get-PrCardWidth { return [Math]::Max(420, $script:Page.Root.ClientSize.Width - 40) }

function New-PrRow {
    param([string]$Icon, [string]$Text, $Color = $null, $IconColor = $null, [switch]$Bold, [int]$Width = 0, [int]$Indent = 0)
    if ($Width -le 0) { $Width = (Get-PrCardWidth) - 28 }
    $row = New-Object System.Windows.Forms.Panel; $row.BackColor = $IanitorTheme.SlateRise
    $row.Margin = New-Object System.Windows.Forms.Padding($Indent, 2, 0, 2)
    $pic = New-Object System.Windows.Forms.PictureBox; $pic.Size = New-Object System.Drawing.Size(18, 18); $pic.Location = New-Object System.Drawing.Point(0, 1)
    if ($Icon) { if ($null -eq $IconColor) { $IconColor = $Color }; $pic.Image = New-PrIcon $Icon 16 $IconColor }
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

function New-PrButton {
    param([string]$Text, [string]$Icon, $IconColor = $null, [int]$Height = 32)
    $w = [System.Windows.Forms.TextRenderer]::MeasureText($Text, $IanitorTheme.UiFont).Width + 52
    $b = New-IanitorButton -Text $Text -Width $w -Height $Height
    if ($Icon) { $b.Image = New-PrIcon $Icon 16 $IconColor; $b.ImageAlign = 'MiddleLeft'; $b.TextImageRelation = 'ImageBeforeText' }
    $b.Padding = New-Object System.Windows.Forms.Padding(6, 0, 6, 0)
    $b.Margin = New-Object System.Windows.Forms.Padding(0, 4, 8, 4)
    return $b
}

function New-PrChoice {
    # a radio row or a tick box as a flat button: the icon says whether it is chosen
    param([string]$Text, [bool]$On, [switch]$Tick, [bool]$Enabled = $true)
    $ic = $(if ($Tick) { $(if ($On) { 'tick' } else { 'untick' }) } else { $(if ($On) { 'radio' } else { 'unradio' }) })
    $b = New-PrButton (' ' + $Text) $ic $(if ($On) { $IanitorTheme.Amber } else { $IanitorTheme.TextDim }) 30
    $b.FlatAppearance.BorderSize = 0; $b.BackColor = $IanitorTheme.SlateRise; $b.TextAlign = 'MiddleLeft'
    if ($On) { $b.ForeColor = $IanitorTheme.WhiteWarm }
    $b.Enabled = $Enabled
    return $b
}

function New-PrButtonRow([int]$Indent = 0, [switch]$Down) {
    $f = New-Object System.Windows.Forms.FlowLayoutPanel
    $f.FlowDirection = $(if ($Down) { 'TopDown' } else { 'LeftToRight' }); $f.WrapContents = (-not $Down); $f.AutoSize = $true; $f.AutoSizeMode = 'GrowAndShrink'
    $f.BackColor = $IanitorTheme.SlateRise; $f.Margin = New-Object System.Windows.Forms.Padding($Indent, 2, 0, 2)
    $f.MaximumSize = New-Object System.Drawing.Size(((Get-PrCardWidth) - 28 - $Indent), 0)
    return $f
}

function New-PrCard {
    param([string]$Title, [string]$Icon, [switch]$Off)
    $c = New-Object System.Windows.Forms.FlowLayoutPanel
    $c.FlowDirection = 'TopDown'; $c.WrapContents = $false; $c.AutoSize = $true; $c.AutoSizeMode = 'GrowAndShrink'
    $c.BackColor = $IanitorTheme.SlateRise; $c.Padding = New-Object System.Windows.Forms.Padding(14, 8, 12, 10)
    $c.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 10)
    $c.MinimumSize = New-Object System.Drawing.Size((Get-PrCardWidth), 0)
    $c.Tag = $(if ($Off) { $IanitorTheme.Line } else { $IanitorTheme.Amber })
    $c.Add_Paint({ param($s, $e) $b = New-Object System.Drawing.SolidBrush($s.Tag); $e.Graphics.FillRectangle($b, 0, 0, 3, $s.Height); $b.Dispose() })
    $tc = $(if ($Off) { $IanitorTheme.TextDim } else { $IanitorTheme.WhiteWarm }); $ic = $(if ($Off) { $IanitorTheme.TextDim } else { $IanitorTheme.Amber })
    $c.Controls.Add((New-PrRow -Icon $Icon -Text $Title -Bold -Color $tc -IconColor $ic))
    return $c
}

function New-PrBar([double]$Pct, [int]$W) {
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

# 1436B: the kinds as the window shows them; the first three ticked at the start
$script:PrKindRows = @(
    @{ Key = 'pictures'; Text = 'Pictures (jpg, png, gif, bmp, camera raw, psd)'; Icon = 'picture'; On = $true },
    @{ Key = 'documents'; Text = 'Documents (Word, Excel, PDF, text)'; Icon = 'file'; On = $true },
    @{ Key = 'video'; Text = 'Video'; Icon = 'video'; On = $true },
    @{ Key = 'music'; Text = 'Music'; Icon = 'music'; On = $false },
    @{ Key = 'archives'; Text = 'Archives (zip, 7z, rar)'; Icon = 'archive'; On = $false })

# 1462A: a picture under this many pixels is skipped when "Skip small pictures" is ticked (1464A: ticked at the start)
$script:PrSmallPixels = 100000
$script:PrSmallText = 'Skip small pictures: icons and thumbnails (under 100,000 pixels, jpg and png)'

$script:Pr = @{ Patients = @(); Cur = $null; Step = 'idle'; SmartOk = $false; Where = -1; FreeOnly = $true; Kinds = @{}; Everything = $false; SkipSmall = $true
                Target = ''; TargetWhy = ''; Job = $null; Result = $null; Sorted = $null; Note = ''; NoteBad = $false; DigWhy = '' }

function Reset-PrKinds { $script:Pr.Kinds = @{}; foreach ($k in $script:PrKindRows) { $script:Pr.Kinds[$k.Key] = [bool]$k.On }; $script:Pr.Everything = $false; $script:Pr.SkipSmall = $true }
Reset-PrKinds

function Get-PrParts {
    # PhotoRec's own list of the patient's partitions (one short PhotoRec run, cached on the patient)
    $p = $script:Pr.Cur
    if (-not $p -or @($p.Refuse).Count -or -not $script:Exe) { return @() }
    if ($null -eq $p.PrParts) {
        $old = [System.Windows.Forms.Cursor]::Current; [System.Windows.Forms.Cursor]::Current = [System.Windows.Forms.Cursors]::WaitCursor
        try { $r = Get-PrPartitions -Exe $script:Exe -Device (Get-PrDev $p) -Work $script:Work; $p.PrParts = @($r.Parts); $p.PrPartsErr = [string]$r.Error }
        catch { $p.PrParts = @(); $p.PrPartsErr = $_.Exception.Message }
        finally { [System.Windows.Forms.Cursor]::Current = $old }
    }
    return @($p.PrParts)
}

function Get-PrChosenPart {
    if ($script:Pr.Where -le 0) { return $null }
    return @(Get-PrParts | Where-Object { $_.No -eq $script:Pr.Where })[0]
}

function Set-PrDefaultWhere {
    # 1435C, as Recover formatted disk: the biggest partition with data at the start; free space on a working file
    # system, everywhere elsewhere. No partitions: the whole disk.
    $parts = @(Get-PrParts | Where-Object { $_.Type -notmatch 'Reserved|EFI System' })
    $withFs = @($parts | Where-Object { $_.Fs } | Sort-Object Size -Descending)
    $pick = $(if ($withFs.Count) { $withFs[0] } elseif ($parts.Count) { @($parts | Sort-Object Size -Descending)[0] } else { $null })
    $script:Pr.Where = $(if ($pick) { [int]$pick.No } else { 0 })
    $script:Pr.FreeOnly = [bool](Test-PrFreeSpaceOk $pick)
}

function Set-PrDefaultTarget {
    # 1438A as 816A: a new folder on the stick (<stick>\ianitorpe\recovered\<Disk>-<ddMM-HHmm>); Change = another disk
    $script:Pr.Target = ''; $script:Pr.TargetWhy = ''
    $root = Get-PrRecoveredRoot
    if (-not $root) { $script:Pr.TargetWhy = 'No Ianitor stick found to save to: press Change and pick another disk (not the one PhotoRec digs in).'; return }
    $p = $script:Pr.Cur; if (-not $p) { return }
    $name = $(if ($p.Kind -eq 'image') { [System.IO.Path]::GetFileNameWithoutExtension($p.Source) } else { 'Disk' + $p.Number })
    $script:Pr.Target = Join-Path $root ((Get-PrSafeId $name) + '-' + (Get-Date -Format 'ddMM-HHmm') + '-PhotoRec')
}

function Get-PrTargetFree {
    $t = $script:Pr.Target; if (-not $t) { return -1 }
    try { $di = New-Object System.IO.DriveInfo($t.Substring(0, 1)); if ($di.IsReady) { return [int64]$di.AvailableFreeSpace } } catch { }
    return -1
}

function Get-PrDiskOfPath([string]$Path) {
    try { $l = $Path.Substring(0, 1); return [int](@(Get-Partition -DriveLetter $l -ErrorAction Stop)[0].DiskNumber) } catch { return -1 }
}

function Select-PrTarget {
    $start = ''; if ($script:Pr.Target) { $start = Split-Path -Parent $script:Pr.Target }
    $f = Select-IanitorFolder -Owner $form -Title 'Where should the found files go?' -Note 'Not the disk PhotoRec digs in: that would overwrite the files you want back. A folder "PhotoRec-..." is made inside the one you pick.' -Start $start -NoX
    if (-not $f) { return }
    $p = $script:Pr.Cur
    $why = ''
    if ($f -match '^[Xx]:') { $why = 'X: is the running Ianitor in memory: it is gone at restart. Pick a real disk.' }
    elseif ($p.Kind -eq 'disk' -and (Get-PrDiskOfPath $f) -eq [int]$p.Number) { $why = 'That folder is on the disk PhotoRec digs in. Saving there would overwrite the files you want back. Pick another disk.' }
    elseif ($p.Kind -eq 'image' -and ([System.IO.Path]::GetFullPath($f)).StartsWith([System.IO.Path]::GetFullPath($p.Source), [System.StringComparison]::OrdinalIgnoreCase)) { $why = 'Pick a folder outside the image file.' }
    if ($why) { $script:Pr.Note = $why; $script:Pr.NoteBad = $true; Show-PrView; return }
    $name = $(if ($p.Kind -eq 'image') { [System.IO.Path]::GetFileNameWithoutExtension($p.Source) } else { 'Disk' + $p.Number })
    $script:Pr.Target = Join-Path $f ('PhotoRec-' + (Get-PrSafeId $name) + '-' + (Get-Date -Format 'ddMM-HHmm')); $script:Pr.TargetWhy = ''
    $script:Pr.Note = ''; $script:Pr.DigWhy = ''; Show-PrView
}

function Reset-PrPatient {
    $script:Pr.Step = 'idle'; $script:Pr.Job = $null; $script:Pr.SmartOk = $false; $script:Pr.Result = $null; $script:Pr.Sorted = $null
    $script:Pr.Note = ''; $script:Pr.NoteBad = $false; $script:Pr.DigWhy = ''
    Reset-PrKinds
    $p = $script:Pr.Cur
    if ($p -and -not @($p.Refuse).Count) {
        if (-not $script:Exe) { $script:Pr.Where = -1 } else { Set-PrDefaultWhere }
        Set-PrDefaultTarget
    } else { $script:Pr.Where = -1; $script:Pr.Target = '' }
    if ($p -and $p.PrPartsErr) { $script:Pr.Note = $p.PrPartsErr; $script:Pr.NoteBad = $true }
}

function Update-PrPatients {
    $cur = $null; if ($script:Pr.Cur) { $cur = $script:Pr.Cur.Source }
    $old = [System.Windows.Forms.Cursor]::Current; [System.Windows.Forms.Cursor]::Current = [System.Windows.Forms.Cursors]::WaitCursor
    $err = ''
    try { $script:Pr.Patients = @(Get-PrPatients) } catch { $script:Pr.Patients = @(); $err = ('Could not list the disks: ' + $_.Exception.Message) }
    finally { [System.Windows.Forms.Cursor]::Current = $old }
    $script:Combo.Items.Clear()
    foreach ($p in $script:Pr.Patients) {
        $t = Get-PrPatientLine $p
        if (@($p.Refuse).Count) { $t += '  (PhotoRec-I does not dig in it)' }
        [void]$script:Combo.Items.Add($t)
    }
    $mw = $script:Combo.Width
    foreach ($it in $script:Combo.Items) { $mw = [Math]::Max($mw, [System.Windows.Forms.TextRenderer]::MeasureText([string]$it, $IanitorTheme.UiFont).Width + 24) }
    $script:Combo.DropDownWidth = [Math]::Min(900, $mw)
    $pick = -1
    for ($i = 0; $i -lt $script:Pr.Patients.Count; $i++) {
        if ($cur -and $script:Pr.Patients[$i].Source -eq $cur) { $pick = $i }
        elseif (-not $cur -and $Disk -ge 0 -and $script:Pr.Patients[$i].Number -eq $Disk) { $pick = $i }
    }
    if ($pick -lt 0) { for ($i = 0; $i -lt $script:Pr.Patients.Count; $i++) { if (-not @($script:Pr.Patients[$i].Refuse).Count) { $pick = $i; break } } }
    if ($pick -lt 0 -and $script:Pr.Patients.Count) { $pick = 0 }
    $script:Muted = $true
    if ($pick -ge 0) { $script:Combo.SelectedIndex = $pick; $script:Pr.Cur = $script:Pr.Patients[$pick] } else { $script:Pr.Cur = $null }
    $script:Muted = $false
    Reset-PrPatient
    if ($err) { $script:Pr.Note = $err; $script:Pr.NoteBad = $true }
}

function Get-PrBusy { return ($script:Pr.Step -ne 'idle') }

function Get-PrChosenKinds { return @($script:PrKindRows | Where-Object { $script:Pr.Kinds[$_.Key] } | ForEach-Object { $_.Key }) }

function Get-PrMinPixels {
    # the minimum passed to PhotoRec: only when pictures are dug (Pictures or Everything, 1466A) and the box is ticked
    if ($script:Pr.SkipSmall -and ($script:Pr.Everything -or $script:Pr.Kinds['pictures'])) { return [int64]$script:PrSmallPixels }
    return [int64]0
}

function Get-PrGate {
    # '' when PhotoRec may start, else why not
    $p = $script:Pr.Cur
    if (-not $p -or @($p.Refuse).Count) { return 'PhotoRec-I does not dig in this disk.' }
    if (-not $script:Exe) { return 'PhotoRec is not on this stick (X:\Program Files\TestDisk). Make the stick again with the builder.' }
    $h = Get-PrHealth $p
    if ($h.Level -eq 'warn' -and -not $script:Pr.SmartOk) { return 'Choose "Copy it first" or "Dig anyway" in step 1.' }
    if ($script:Pr.Where -lt 0) { return 'Choose where PhotoRec digs (step 2).' }
    if (-not $script:Pr.Everything -and -not @(Get-PrChosenKinds).Count) { return 'Tick at least one kind of file (step 3).' }
    if (-not $script:Pr.Target) { return $(if ($script:Pr.TargetWhy) { $script:Pr.TargetWhy } else { 'Choose where the files go (step 4).' }) }
    return ''
}

# ---------------------------------------------------------------------------
# The run
# ---------------------------------------------------------------------------

$script:PrCannotSave = 'Cannot save there. Press Change and pick another disk.'
function Stop-PrRefused([string]$Why) {
    # shown beside the Dig button: a line above it pushed the button off screen, the note line at the top is scrolled away
    $script:Pr.Result = $null; $script:Pr.Sorted = $null
    $script:Pr.Note = ''; $script:Pr.DigWhy = $Why
    Show-PrView
}

function Start-PrDig {
    $why = Get-PrGate
    if ($why) { Stop-PrRefused $why; return }
    $p = $script:Pr.Cur
    $q = Get-PrChosenPart
    $free = ($script:Pr.FreeOnly -and (Test-PrFreeSpaceOk $q))
    $min = Get-PrMinPixels
    $cmd = $(if ($script:Pr.Everything) { Get-PrCommand -Part $script:Pr.Where -Everything -FreeOnly:$free -MinPixels $min } else { Get-PrCommand -Part $script:Pr.Where -Kinds (Get-PrChosenKinds) -FreeOnly:$free -MinPixels $min })
    $out = $script:Pr.Target
    if (Test-Path -LiteralPath $out) { $out = $out + '-' + (Get-Date -Format 'ss'); $script:Pr.Target = $out }
    try { New-Item -ItemType Directory -Force -Path $out | Out-Null }
    catch { Stop-PrRefused $script:PrCannotSave; return }
    if (Test-PrTargetWritable $out) { Stop-PrRefused $script:PrCannotSave; return }
    $script:Pr.Note = ''; $script:Pr.DigWhy = ''; $script:Pr.Result = $null; $script:Pr.Sorted = $null
    $script:Pr.Job = Start-PrJob -Exe $script:Exe -Device (Get-PrDev $p) -Command $cmd -Out $out -Work $script:Work
    Add-Member -InputObject $script:Pr.Job -NotePropertyName What -NotePropertyValue $(if ($script:Pr.Where -le 0) { 'the whole disk' } else { 'partition ' + $script:Pr.Where }) -Force
    Add-Member -InputObject $script:Pr.Job -NotePropertyName Free -NotePropertyValue $free -Force
    $script:Pr.Step = 'digging'
    $script:Timer.Start()
    Show-PrView
}

function Stop-PrDig {
    if ($script:Pr.Job) { Stop-PrJob $script:Pr.Job }
    Show-PrView
}

function Complete-PrDig {
    $j = $script:Pr.Job
    $script:Timer.Stop()
    $res = Get-PrResult $j
    $script:Pr.Step = 'sorting'; Show-PrView; [System.Windows.Forms.Application]::DoEvents()
    $sorted = $null
    if ($res.Total -gt 0) { try { $sorted = Move-PrSorted -Out $j.Out } catch { $script:Pr.Note = ('The files could not all be sorted: ' + $_.Exception.Message); $script:Pr.NoteBad = $true } }
    $script:Pr.Result = $res; $script:Pr.Sorted = $sorted
    $script:Pr.Step = 'idle'; $script:Pr.Job = $null
    Show-PrView
}

function Update-PrStatus {
    $j = $script:Pr.Job
    if (-not $j) { $script:Timer.Stop(); return }
    $script:PrTick++
    if ($script:PrTick % 2) { return }   # every second: PhotoRec writes its status line once a second
    $st = Update-PrJob $j
    if ($st -eq 'done') { Complete-PrDig; return }
    if ($script:ProgressRow) {
        $t = Get-PrBusyText $j
        if ($script:ProgressRow.Controls[1].Text -ne $t) { $script:ProgressRow.Controls[1].Text = $t }
        $pr = Get-PrProgress $j
        if ($script:ProgressBar -and $pr) { $bw = $script:ProgressBar.Width; $script:ProgressBar.Controls[0].Width = [int]($bw * [Math]::Min(100, $pr.Pct) / 100) }
    }
}

function Get-PrBusyText($J) {
    $n = [int]$J.Found
    $files = ([string]$n + ' file' + $(if ($n -ne 1) { 's' } else { '' }) + ' found')
    if ($J.State -eq 'finishing') { return ('PhotoRec has finished; waiting until its last files are written. ' + $files + '.') }
    if ($J.State -eq 'stopping') { return ('Stopping: PhotoRec finishes the file it is writing. ' + $files + '.') }
    $pr = Get-PrProgress $J
    $s = [int]((Get-Date) - $J.Started).TotalSeconds
    if (-not $pr) { return ('PhotoRec is digging in ' + $J.What + ', ' + $s + ' s. ' + $files + '.') }
    if ($pr.Phase -eq 'blocksize') { return ('Finding the block size from the first files, ' + $s + ' s.') }
    $t = 'Digging in ' + $J.What + $(if ($J.Free) { ' (free space)' } else { '' }) + ': ' + ([int][Math]::Floor($pr.Pct)) + ' %, ' + $files
    if ($pr.Pass -gt 1) { $t = 'Pass ' + $pr.Pass + '. ' + $t }
    $l = Format-PrLeft $pr.Left
    if ($l) { $t += ', ' + $l }
    return ($t + '.')
}

function Open-PrFolder([string]$Dir) {
    $dossier = 'X:\Program Files\Dossier\dossier.exe'
    try {
        if (Test-Path -LiteralPath $dossier) { Start-Process -FilePath $dossier -ArgumentList ('"' + $Dir.TrimEnd('\') + '\."') | Out-Null; return }
        if ($script:Test -and (Test-Path (Join-Path $env:SystemRoot 'explorer.exe'))) { Start-Process -FilePath (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList ('"' + $Dir + '"') | Out-Null; return }
    } catch { }
    $script:Pr.Note = ('No file manager here. The files are in ' + $Dir); $script:Pr.NoteBad = $false; Show-PrView
}

function Open-PrFull {
    if (-not $script:Exe) { $script:Pr.Note = 'PhotoRec is not on this stick.'; $script:Pr.NoteBad = $true; Show-PrView; return }
    if ($script:Test) { $script:Pr.Note = 'Test mode: the full PhotoRec is not opened.'; Show-PrView; return }
    $logDir = Join-Path $script:Work 'full'
    Start-TdConsole -Exe $script:Exe -Title $script:Title -LogDir $logDir
    $script:Pr.Note = 'The full PhotoRec is open in its own window. Its log goes to ' + $logDir + '.'; $script:Pr.NoteBad = $false
    Show-PrView
}

function Open-PrEffigi {
    $p = $script:Pr.Cur
    $e = Join-Path $PSScriptRoot 'ianitor-effigi.ps1'
    if ($script:Test -or -not (Test-Path -LiteralPath $e)) { $script:Pr.Note = 'Effigi (copy to a new disk) is not on this stick.'; $script:Pr.NoteBad = $true; Show-PrView; return }
    Start-Process -FilePath (Get-IanitorPsExe) -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"' + $e + '"'), '-OldDisk', [string]$p.Number) -WindowStyle Hidden
    $script:Pr.Note = 'Effigi is open: copy this disk to a healthy one, then dig in the copy here.'; $script:Pr.NoteBad = $false
    Show-PrView
}

# ---------------------------------------------------------------------------
# The page
# ---------------------------------------------------------------------------

function Show-PrView {
    $list = $script:List
    $list.SuspendLayout()
    $oldControls = @($list.Controls)
    $list.Controls.Clear()
    foreach ($oc in $oldControls) { try { $oc.Dispose() } catch { } }
    $script:ProgressRow = $null; $script:ProgressBar = $null
    $w = (Get-PrCardWidth) - 28
    $p = $script:Pr.Cur
    $busy = Get-PrBusy
    if ($script:Pr.Note) {
        $n = New-PrRow -Icon $(if ($script:Pr.NoteBad) { 'warn' } else { 'info' }) -Text $script:Pr.Note -Color $(if ($script:Pr.NoteBad) { $IanitorTheme.Bad } else { $IanitorTheme.Text }) -Width (Get-PrCardWidth)
        $n.BackColor = $IanitorTheme.Slate; $n.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 8); $list.Controls.Add($n)
    }

    # 1  Disk
    if (-not $p) {
        $c = New-PrCard -Title '1  Disk: none found' -Icon 'disk'
        $c.Controls.Add((New-PrRow -Icon 'info' -Text 'Connect the disk, wait a few seconds, then press "Look again". Or open an image file of it.' -Width $w))
        $list.Controls.Add($c); $list.ResumeLayout(); return
    }
    $c = New-PrCard -Title ('1  Disk: ' + (Get-PrPatientLine $p)) -Icon $(if ($p.Kind -eq 'image' -and -not $script:Test) { 'image' } else { 'disk' })
    if (@($p.Refuse).Count) {
        foreach ($why in @($p.Refuse)) { $c.Controls.Add((New-PrRow -Icon 'bad' -Text $why -Color $IanitorTheme.Bad -Width $w)) }
        $list.Controls.Add($c); $list.ResumeLayout(); return
    }
    $h = Get-PrHealth $p
    if ($h.Level -eq 'warn') {
        foreach ($t in $h.Lines) { $c.Controls.Add((New-PrRow -Icon 'warn' -Text $t -Color $IanitorTheme.Bad -Width $w)) }
        if (-not $script:Pr.SmartOk) {
            $c.Controls.Add((New-PrRow -Icon '' -Text 'This disk shows signs of failing. PhotoRec reads all of the place it digs in, which can make it worse. Copy it to a healthy disk first and dig in the copy.' -Width $w))
            $br = New-PrButtonRow 26
            $b = New-PrButton 'Copy it first (Effigi)' 'copy'; $b.Enabled = (-not $busy); $b.Add_Click({ Open-PrEffigi }); $br.Controls.Add($b)
            $b = New-PrButton 'Dig anyway' 'play' $IanitorTheme.Warn; $b.Enabled = (-not $busy); $b.Add_Click({ $script:Pr.SmartOk = $true; Show-PrView }); $br.Controls.Add($b)
            $c.Controls.Add($br)
        } else { $c.Controls.Add((New-PrRow -Icon 'info' -Text 'Digging anyway, as you chose.' -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $w)) }
    } else {
        $c.Controls.Add((New-PrRow -Icon 'heart' -Text ($h.Lines -join ' ') -Color $(if ($h.Level -eq 'ok') { $IanitorTheme.Good } else { $IanitorTheme.Text }) -IconColor $(if ($h.Level -eq 'ok') { $IanitorTheme.Good } else { $null }) -Width $w))
    }
    $c.Controls.Add((New-PrRow -Icon 'info' -Text 'PhotoRec only reads this disk. It finds files by their content and saves them without their names or folders.' -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $w))
    $list.Controls.Add($c)
    if (-not $script:Exe) {
        $c = New-PrCard -Title '2  Where PhotoRec digs' -Icon 'part' -Off
        $c.Controls.Add((New-PrRow -Icon 'bad' -Text 'PhotoRec is not on this stick (X:\Program Files\TestDisk). Make the stick again with the builder.' -Color $IanitorTheme.Bad -Width $w))
        $list.Controls.Add($c); $list.ResumeLayout(); return
    }

    # 2  Where (1435C)
    $parts = @(Get-PrParts)
    $c = New-PrCard -Title '2  Where PhotoRec digs' -Icon 'part'
    $rows = New-PrButtonRow 0 -Down
    foreach ($q in $parts) {
        $b = New-PrChoice (Get-PrPartLine $q) ($script:Pr.Where -eq $q.No) -Enabled (-not $busy); $b.Tag = [int]$q.No
        $b.Add_Click({ param($s, $e) $script:Pr.Where = [int]$s.Tag; $script:Pr.FreeOnly = [bool](Test-PrFreeSpaceOk (Get-PrChosenPart)); Show-PrView })
        $rows.Controls.Add($b)
    }
    $b = New-PrChoice ('The whole disk   ' + (Format-PrSize (Get-PrShowSize $p))) ($script:Pr.Where -eq 0) -Enabled (-not $busy); $b.Tag = 0
    $b.Add_Click({ param($s, $e) $script:Pr.Where = 0; $script:Pr.FreeOnly = $false; Show-PrView })
    $rows.Controls.Add($b)
    $c.Controls.Add($rows)
    $q = Get-PrChosenPart
    if (Test-PrFreeSpaceOk $q) {
        $fr = New-PrButtonRow 0
        $fl = New-IanitorLabel -Text 'Search:'; $fl.Margin = New-Object System.Windows.Forms.Padding(4, 9, 4, 0); $fl.BackColor = $IanitorTheme.SlateRise; $fr.Controls.Add($fl)
        $b = New-PrChoice 'only the free space (deleted files)' $script:Pr.FreeOnly -Enabled (-not $busy); $b.Add_Click({ $script:Pr.FreeOnly = $true; Show-PrView }); $fr.Controls.Add($b)
        $b = New-PrChoice 'everywhere' (-not $script:Pr.FreeOnly) -Enabled (-not $busy); $b.Add_Click({ $script:Pr.FreeOnly = $false; Show-PrView }); $fr.Controls.Add($b)
        $c.Controls.Add($fr)
        $c.Controls.Add((New-PrRow -Icon '' -Text $(if ($script:Pr.FreeOnly) { 'Its ' + $q.Fs + ' file system still works, so PhotoRec digs only in the space that no file uses now. Deleted files are in that space, and it is much faster on a full disk.' } else { 'Everywhere also finds the files that were not deleted (you get them as copies, without names).' }) -Color $IanitorTheme.TextDim -Width $w))
    } elseif ($script:Pr.Where -eq 0) {
        $c.Controls.Add((New-PrRow -Icon '' -Text 'The whole disk, everywhere: every partition and the space between them. The slowest, and it finds the most.' -Color $IanitorTheme.TextDim -Width $w))
    } else {
        $c.Controls.Add((New-PrRow -Icon '' -Text 'Its file system is lost or unknown, so PhotoRec digs everywhere in it.' -Color $IanitorTheme.TextDim -Width $w))
    }
    $list.Controls.Add($c)

    # 3  Kinds (1436B)
    $c = New-PrCard -Title '3  Which kinds of files' -Icon 'all'
    $kr = New-PrButtonRow 0
    foreach ($k in $script:PrKindRows) {
        $b = New-PrChoice $k.Text ([bool]$script:Pr.Kinds[$k.Key] -and -not $script:Pr.Everything) -Tick -Enabled (-not $busy -and -not $script:Pr.Everything); $b.Tag = $k.Key
        $b.Add_Click({ param($s, $e) $script:Pr.Kinds[[string]$s.Tag] = -not $script:Pr.Kinds[[string]$s.Tag]; Show-PrView })
        $kr.Controls.Add($b)
    }
    $b = New-PrChoice 'Everything PhotoRec knows' $script:Pr.Everything -Tick -Enabled (-not $busy)
    $b.Add_Click({ $script:Pr.Everything = -not $script:Pr.Everything; Show-PrView })
    $kr.Controls.Add($b)
    $c.Controls.Add($kr)
    # Skip small pictures (1462A-1466A): under the kinds, indented; usable when Pictures or Everything is ticked
    $pics = ($script:Pr.Everything -or $script:Pr.Kinds['pictures'])
    $sr = New-PrButtonRow 26
    $b = New-PrChoice $script:PrSmallText ($script:Pr.SkipSmall -and $pics) -Tick -Enabled (-not $busy -and $pics)
    $b.Add_Click({ $script:Pr.SkipSmall = -not $script:Pr.SkipSmall; Show-PrView })
    $sr.Controls.Add($b)
    $c.Controls.Add($sr)
    $c.Controls.Add((New-PrRow -Icon '' -Text $(if ($script:Pr.Everything) { 'All the several hundred types PhotoRec knows: slower, and many more files that are not real.' } else { 'With fewer kinds, the search is faster and finds fewer files that are not real.' }) -Color $IanitorTheme.TextDim -Width $w))
    $list.Controls.Add($c)

    # 4  Where the files go (1438A)
    $c = New-PrCard -Title '4  Where the files go' -Icon 'folder' -Off:(-not $script:Pr.Target)
    if ($script:Pr.Target) {
        $c.Controls.Add((New-PrRow -Icon 'folder' -Text $script:Pr.Target -Bold -Color $IanitorTheme.WhiteWarm -Width $w))
        $fs = Get-PrTargetFree
        if ($fs -eq 0) { $c.Controls.Add((New-PrRow -Icon 'warn' -Text 'There is no free space here (a full or read-only disk, such as the CD). Press Change and pick another disk.' -Bold -Color $IanitorTheme.Amber -Width $w)) }
        $c.Controls.Add((New-PrRow -Icon '' -Text ($(if ($fs -ge 0) { (Format-PrSize $fs) + ' free there. ' } else { '' }) + 'PhotoRec can find more than that; if the place fills up it stops, and the files saved so far stay.') -Color $IanitorTheme.TextDim -Width $w))
    } else {
        $c.Controls.Add((New-PrRow -Icon 'info' -Text $(if ($script:Pr.TargetWhy) { $script:Pr.TargetWhy } else { 'Choose where the files go.' }) -Width $w))
    }
    $br = New-PrButtonRow
    $b = New-PrButton 'Change...' 'change'; $b.Enabled = (-not $busy); $b.Add_Click({ Select-PrTarget }); $br.Controls.Add($b)
    $c.Controls.Add($br)
    $list.Controls.Add($c)

    # 5  Dig
    $gate = Get-PrGate
    $c = New-PrCard -Title '5  Dig' -Icon 'carve' -Off:([bool]$gate -and -not $busy -and -not $script:Pr.Result)
    if ($script:Pr.Step -in @('digging', 'sorting')) {
        $j = $script:Pr.Job
        $t = $(if ($script:Pr.Step -eq 'sorting') { 'Sorting the files into folders by kind.' } else { Get-PrBusyText $j })
        $script:ProgressRow = New-PrRow -Icon 'clock' -Text $t -Width $w; $c.Controls.Add($script:ProgressRow)
        $pr = $null; if ($j) { $pr = Get-PrProgress $j }
        $script:ProgressBar = New-PrBar $(if ($pr) { $pr.Pct } else { 0 }) $w; $c.Controls.Add($script:ProgressBar)
        if ($script:Pr.Step -eq 'digging') {
            $br = New-PrButtonRow 26
            $b = New-PrButton 'Stop' 'stop' $IanitorTheme.Bad; $b.Enabled = (-not $j.StopAsked); $b.Add_Click({ Stop-PrDig }); $br.Controls.Add($b); $c.Controls.Add($br)
        }
    } else {
        $res = $script:Pr.Result
        if ($res) {
            if ($res.Error) { $c.Controls.Add((New-PrRow -Icon 'bad' -Text $res.Error -Color $IanitorTheme.Bad -Width $w)) }
            else {
                $ok = ($res.Total -gt 0)
                $c.Controls.Add((New-PrRow -Icon $(if ($ok) { 'ok' } else { 'bad' }) -Text ('PhotoRec found ' + $res.Total + ' file' + $(if ($res.Total -ne 1) { 's' } else { '' }) + ', ' + (Format-PrSize $res.Bytes) + $(if ($res.Stopped -and -not $res.Full) { ' (stopped before the end)' } else { '' }) + '.') -Bold -Color $(if ($ok) { $IanitorTheme.Good } else { $IanitorTheme.Bad }) -IconColor $(if ($ok) { $IanitorTheme.Good } else { $IanitorTheme.Bad }) -Width $w))
                if ($res.Full) { $c.Controls.Add((New-PrRow -Icon 'warn' -Text ('The place the files go is full, so PhotoRec stopped before the end. The files found so far are saved. Press Change, pick a disk with more room, and dig again.') -Color $IanitorTheme.Bad -Width $w)) }
                if ($ok) {
                    $kn = $(if ($script:Pr.Sorted) { $script:Pr.Sorted.Kinds } else { $res.Kinds })
                    $parts2 = @(); foreach ($kk in $script:PrKindFolders.Keys) { $parts2 += ($script:PrKindFolders[$kk] + ' ' + [int]$kn[$kk]) }
                    $c.Controls.Add((New-PrRow -Icon 'picture' -Text ($parts2 -join ',  ') -Width $w))
                    $c.Controls.Add((New-PrRow -Icon 'folder' -Text ($res.Out + $(if ($script:Pr.Sorted) { '  (sorted into a folder for each kind; the names are PhotoRec''s)' } else { '' })) -Width $w))
                    $br = New-PrButtonRow; $b = New-PrButton 'Open in Dossier' 'folder'; $b.Add_Click({ Open-PrFolder ([string]$script:Pr.Result.Out) }); $br.Controls.Add($b); $c.Controls.Add($br)
                }
            }
        }
        if ($gate) { $c.Controls.Add((New-PrRow -Icon 'info' -Text $gate -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $w)) }
        elseif (-not $res) { $c.Controls.Add((New-PrRow -Icon '' -Text 'PhotoRec reads every sector of the place you chose once. On a big disk that takes hours; you can stop it, and the files found so far stay.' -Color $IanitorTheme.TextDim -Width $w)) }
        $br = New-PrButtonRow
        $b = New-PrButton $(if ($res) { 'Dig again' } else { 'Dig' }) 'carve'; $b.Enabled = (-not $gate -and -not $busy)
        if ($b.Enabled) { $b.FlatAppearance.BorderColor = $IanitorTheme.Amber }
        $b.Add_Click({ Start-PrDig }); $br.Controls.Add($b)
        if ($script:Pr.DigWhy) { $br.Controls.Add((New-PrRow -Icon 'warn' -Text $script:Pr.DigWhy -Color $IanitorTheme.Bad -Width ($w - $b.Width - 16))) }
        $c.Controls.Add($br)
    }
    $list.Controls.Add($c)
    $list.ResumeLayout()
}

# ---------------------------------------------------------------------------
# The window
# ---------------------------------------------------------------------------

$fw = 820; $fh = 820; if ($TestWidth -gt 0) { $fw = $TestWidth }; if ($TestHeight -gt 0) { $fh = $TestHeight }
$form = New-IanitorForm -Title ('Ianitor - ' + $script:Title) -Width $fw -Height $fh
$script:Page = New-IanitorScrollPage $form
$root = $script:Page.Root
# as TestDisk-I (1398A): "PhotoRec" with a small raised amber "i" (drawn, not a character: PE scripts are ASCII)
$h = New-IanitorHeader 'PhotoRec'; $h.Location = New-Object System.Drawing.Point(18, 12); $root.Controls.Add($h)
$mark = New-Object System.Windows.Forms.Label; $mark.Text = 'i'; $mark.AutoSize = $true; $mark.BackColor = [System.Drawing.Color]::Transparent
$mark.ForeColor = $IanitorTheme.Amber; $mark.Font = New-Object System.Drawing.Font($IanitorTheme.HeadFont.FontFamily, [float]([Math]::Max(8, $IanitorTheme.HeadFont.Size * 0.55)), [System.Drawing.FontStyle]::Bold)
$mark.Location = New-Object System.Drawing.Point(($h.Right - 2), 10); $root.Controls.Add($mark)
$h.Add_SizeChanged({ $mark.Location = New-Object System.Drawing.Point(($h.Right - 2), 10) }.GetNewClosure())
$sub = New-IanitorLabel -Text 'Digs in a disk (searches it) for deleted and lost files: pictures, documents, video and more. The disk is only read.' -Dim
$sub.Location = New-Object System.Drawing.Point(20, 46); $root.Controls.Add($sub)
$pick = New-Object System.Windows.Forms.PictureBox; $pick.Size = New-Object System.Drawing.Size(18, 18); $pick.Image = New-PrIcon 'disk' 16
$pick.Location = New-Object System.Drawing.Point(20, 82); $root.Controls.Add($pick)
$script:Combo = New-Object System.Windows.Forms.ComboBox; $script:Combo.DropDownStyle = 'DropDownList'; $script:Combo.Width = 400
$script:Combo.BackColor = $IanitorTheme.SlateDark; $script:Combo.ForeColor = $IanitorTheme.Text; $script:Combo.FlatStyle = 'Flat'
$script:Combo.Location = New-Object System.Drawing.Point(44, 79); $root.Controls.Add($script:Combo)
$script:Combo.DrawMode = 'OwnerDrawFixed'; $script:Combo.ItemHeight = 22
$script:Combo.Add_DrawItem({
    param($s, $e)
    if ($e.Index -lt 0) { return }
    $sel = (($e.State -band [System.Windows.Forms.DrawItemState]::Selected) -ne 0)
    $bg = $(if ($sel) { $IanitorTheme.SlateSel } else { $IanitorTheme.SlateDark })
    $b = New-Object System.Drawing.SolidBrush($bg); $e.Graphics.FillRectangle($b, $e.Bounds); $b.Dispose()
    $fg = $IanitorTheme.Text; if ([string]$s.Items[$e.Index] -match 'does not dig in it') { $fg = $IanitorTheme.TextOff }
    [System.Windows.Forms.TextRenderer]::DrawText($e.Graphics, [string]$s.Items[$e.Index], $IanitorTheme.UiFont, $e.Bounds, $fg, ([System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, EndEllipsis'))
})
$again = New-PrButton 'Look again' 'refresh'; $again.Location = New-Object System.Drawing.Point(454, 74); $root.Controls.Add($again)
$imgBtn = New-PrButton 'Open an image file...' 'image'; $imgBtn.Location = New-Object System.Drawing.Point(($again.Right + 4), 74); $root.Controls.Add($imgBtn)
$script:List = New-IanitorCardList -Y 120; $root.Controls.Add($script:List)
$credit = 'Engine: PhotoRec by Christophe Grenier (GPL 2), upstream code of 15 Nov 2026 (git 02941e1), built by Ianitor with a status patch and AIVensk''s small-pictures patch (their source is on the stick in ianitorpe\testdisk). The window is Ianitor''s own.'
[void](Add-IanitorPageFoot -Page $script:Page -Form $form -Credit $credit)
# "Open the full PhotoRec" in the foot, before the credit (as TestDisk-I)
$script:FootCredit = $script:Page.Foot.Controls[0]
$fullBtn = New-PrButton 'Open the full PhotoRec' 'console'; $script:Page.Foot.Controls.Add($fullBtn)
$fullBtn.Add_Click({ Open-PrFull })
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

$script:Muted = $false
$script:Combo.Add_SelectedIndexChanged({
    if ($script:Muted -or (Get-PrBusy)) { return }
    $i = $script:Combo.SelectedIndex
    if ($i -ge 0 -and $i -lt $script:Pr.Patients.Count) { $script:Pr.Cur = $script:Pr.Patients[$i]; Reset-PrPatient; Show-PrView }
})
$again.Add_Click({ if (Get-PrBusy) { return }; Update-PrPatients; Show-PrView })
$imgBtn.Add_Click({
    if (Get-PrBusy) { return }
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = 'Disk images (*.img;*.dd;*.raw;*.bin;*.001)|*.img;*.dd;*.raw;*.bin;*.001|All files (*.*)|*.*'
    $dlg.Title = 'An image (a sector-by-sector copy) of the disk'
    if ($dlg.ShowDialog() -ne 'OK') { return }
    if ($dlg.FileName -match '\.vhdx?$') { $script:Pr.Note = 'A .vhd or .vhdx is not a plain image. Attach it in Disk Generalmajor first; it then shows as a disk here.'; $script:Pr.NoteBad = $true; Show-PrView; return }
    $x = New-PrImagePatient -Path $dlg.FileName -Number (100 + $script:PrExtra.Count) -Model ([System.IO.Path]::GetFileName($dlg.FileName))
    $script:PrExtra.Add($x); $script:Pr.Cur = $x; Update-PrPatients; Show-PrView
})
$script:PrTick = 0
$script:Timer = New-Object System.Windows.Forms.Timer; $script:Timer.Interval = 500
$script:Timer.Add_Tick({ Update-PrStatus })
$script:LastW = 0
$form.Add_Resize({ $w = $script:Page.Root.ClientSize.Width; if ([Math]::Abs($w - $script:LastW) -gt 8) { $script:LastW = $w; Show-PrView } })
$form.Add_FormClosing({
    param($s, $e)
    if ($RenderPng -or $RenderAll) { return }
    if ($script:Pr.Step -eq 'sorting') { [void][System.Windows.Forms.MessageBox]::Show('The files are being sorted into folders. Wait a moment.', $script:Title); $e.Cancel = $true; return }
    if (Get-PrBusy) {
        $a = [System.Windows.Forms.MessageBox]::Show('PhotoRec is digging. Stop it and close? The files found so far stay.', $script:Title, 'YesNo', 'Question')
        if ($a -ne 'Yes') { $e.Cancel = $true; return }
        Stop-PrJob $script:Pr.Job -Now
    }
    $script:Timer.Stop()
})

$script:Auto = [bool]$AutoJob
Update-PrPatients
Show-PrView

# ---------------------------------------------------------------------------
# Renders (tests only): one state, or all of them in one process. The states use the REAL PhotoRec on the test images,
# except "full" (the message only).
# ---------------------------------------------------------------------------

function Invoke-PrWait([int]$Sec = 300) {
    $until = (Get-Date).AddSeconds($Sec)
    while ((Get-PrBusy) -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 100; [System.Windows.Forms.Application]::DoEvents() }
}

function Select-PrPatient([int]$Number) {
    for ($i = 0; $i -lt $script:Pr.Patients.Count; $i++) {
        if ($script:Pr.Patients[$i].Number -eq $Number) { $script:Muted = $true; $script:Combo.SelectedIndex = $i; $script:Pr.Cur = $script:Pr.Patients[$i]; $script:Muted = $false; Reset-PrPatient; return }
    }
}

function Set-PrRenderState([string]$State) {
    $n = @{ list = 1; smartwarn = 2; parts = 1; whole = 1; kinds = 1; digging = 1; done = 1; full = 1 }[$State]
    if ($RenderPatient -ge 0 -and $State -in @('list', 'auto')) { $n = $RenderPatient }
    Select-PrPatient $n
    switch ($State) {
        'whole'   { $script:Pr.Where = 0; $script:Pr.FreeOnly = $false }
        'kinds'   { $script:Pr.Kinds['music'] = $true; $script:Pr.Everything = $false }
        'digging' { $script:Pr.FreeOnly = $false; $script:Pr.Where = 0; $script:Pr.Everything = $true; Start-PrDig; $until = (Get-Date).AddSeconds(20); while ((Get-PrBusy) -and -not ($script:Pr.Job.Last -and $script:Pr.Job.Last.Phase -eq 'main') -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 100; [System.Windows.Forms.Application]::DoEvents() }; Update-PrStatus; Update-PrStatus }
        'done'    { $script:Pr.FreeOnly = $false; Start-PrDig; Invoke-PrWait }
        'full'    { $script:Pr.FreeOnly = $false; Start-PrDig; Invoke-PrWait; if ($script:Pr.Result) { $script:Pr.Result.Full = $true; $script:Pr.Result.Stopped = $true } }
    }
    Show-PrView
}

function Save-PrRender([string]$Png) {
    [System.Windows.Forms.Application]::DoEvents()
    $bmp = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
    $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
    $bmp.Save($Png, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
}

function Invoke-PrScrollTo([int]$Card) {
    $cards = @($script:List.Controls | Where-Object { $_ -is [System.Windows.Forms.FlowLayoutPanel] })
    if ($cards.Count -gt $Card) { $root.AutoScrollPosition = New-Object System.Drawing.Point(0, [Math]::Max(0, $script:List.Top + $cards[$Card].Top - 10)) }
}

# an error in the window is logged and shown in the note line, never in .NET's own box (IanitorCommon.ps1)
Register-IanitorErrorCatch -Tool 'photorec' -Form $form -RenderPng $(if ($RenderPng) { $RenderPng } elseif ($RenderAll) { Join-Path $RenderAll 'photorec' } else { '' }) -OnError { param($t) $script:Pr.Note = $t; $script:Pr.NoteBad = $true; Show-PrView }

if ($RenderPng -or $RenderAll) {
    $form.ShowInTaskbar = $false
    $form.Add_Shown({
      try {
        if ($RenderAll) {
            foreach ($st in @('list', 'smartwarn', 'whole', 'kinds', 'digging', 'done', 'full')) {
                $root.AutoScrollPosition = New-Object System.Drawing.Point(0, 0)
                Set-PrRenderState $st; [System.Windows.Forms.Application]::DoEvents()
                if ($st -in @('digging', 'done', 'full')) { Invoke-PrScrollTo 3 }
                Save-PrRender (Join-Path $RenderAll ('photorec-' + $st + '.png'))
                if ($st -eq 'digging') { Stop-PrDig; Invoke-PrWait 60 }
            }
        } elseif ($AutoJob) {
            Set-PrRenderState 'auto'
            $script:Pr.FreeOnly = $false
            # stop: the whole disk with everything, a run long enough to be stopped while it digs
            if ($AutoJob -eq 'stop') { $script:Pr.Where = 0; $script:Pr.Everything = $true }
            if ($AutoJob -eq 'again') { $script:Pr.Target = Join-Path $script:Work 'chosen\PhotoRec-chosen' }
            $firstTarget = $script:Pr.Target
            Start-PrDig
            if ($AutoJob -eq 'stop') {
                $until = (Get-Date).AddSeconds(60)
                while ((Get-PrBusy) -and [int]$script:Pr.Job.Found -lt 5 -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 100; [System.Windows.Forms.Application]::DoEvents() }
                $foundAtStop = $(if ($script:Pr.Job) { [int]$script:Pr.Job.Found } else { -1 })
                Stop-PrDig
            }
            Invoke-PrWait
            if ($AutoJob -eq 'again') {
                Show-PrView; [System.Windows.Forms.Application]::DoEvents()
                $walk = { param($c) foreach ($k in @($c.Controls)) { if ($k -is [System.Windows.Forms.Button] -and $k.Text -eq 'Dig again') { $k }; if ($k.Controls.Count) { & $walk $k } } }
                $btn = @(& $walk $script:List)[0]
                if ($btn) { $btn.PerformClick(); Invoke-PrWait }
            }
            $r = $script:Pr.Result
            $sum = [ordered]@{ Total = $(if ($r) { $r.Total } else { -1 }); Stopped = $(if ($r) { $r.Stopped } else { $false }); Error = $(if ($r) { $r.Error } else { '' })
                               Out = $(if ($r) { $r.Out } else { '' }); Sorted = $(if ($script:Pr.Sorted) { $script:Pr.Sorted.Moved } else { 0 })
                               Kinds = $(if ($script:Pr.Sorted) { $script:Pr.Sorted.Kinds } else { $null }); Note = $script:Pr.Note }
            if ($AutoJob -eq 'stop') { $sum.FoundAtStop = $foundAtStop }
            if ($AutoJob -eq 'again') {
                $sum.FirstTarget = $firstTarget; $sum.AgainTarget = $script:Pr.Target
                # then a dig that is refused (the target lies under a file), from the bottom of the page
                $blocker = Join-Path $script:Work 'not-a-folder.txt'; [System.IO.File]::WriteAllText($blocker, 'x')
                $script:Pr.Target = Join-Path $blocker 'sub'
                Show-PrView; Invoke-PrScrollTo 3; [System.Windows.Forms.Application]::DoEvents()
                @(& $walk $script:List)[0].PerformClick(); [System.Windows.Forms.Application]::DoEvents()
                $walkDig = { param($c) foreach ($k in @($c.Controls)) { if ($k -is [System.Windows.Forms.Button] -and $k.Text -eq 'Dig') { $k }; if ($k.Controls.Count) { & $walkDig $k } } }
                $rows = { param($c) foreach ($k in @($c.Controls)) { if ($k.Text -eq $script:Pr.DigWhy) { $k }; if ($k.Controls.Count) { & $rows $k } } }
                $row = @(& $rows $script:List)[0]
                $sum.RefusedNote = $script:Pr.DigWhy; $sum.RefusedKeptResult = [bool]$script:Pr.Result
                $seen = { param($k) [bool]($k -and $root.ClientRectangle.Contains($root.RectangleToClient($k.RectangleToScreen($k.ClientRectangle)))) }
                $sum.RefusedInView = ((& $seen $row) -and (& $seen @(& $walkDig $script:List)[0]))
            }
            [System.IO.File]::WriteAllText(($RenderPng + '.json'), ($sum | ConvertTo-Json -Depth 4))
            Show-PrView; [System.Windows.Forms.Application]::DoEvents(); Invoke-PrScrollTo 3
            Save-PrRender $RenderPng
        } else {
            Set-PrRenderState $RenderState; [System.Windows.Forms.Application]::DoEvents()
            if ($RenderState -in @('digging', 'done', 'full')) { Invoke-PrScrollTo 3 }
            Save-PrRender $RenderPng
            if (Get-PrBusy) { Stop-PrJob $script:Pr.Job -Now; Invoke-PrWait 30 }
        }
      } catch { $ep = $(if ($RenderPng) { $RenderPng } else { Join-Path $RenderAll 'photorec' }); [System.IO.File]::WriteAllText(($ep + '.error.txt'), ($_ | Out-String) + $_.ScriptStackTrace) }
      $form.Close()
    })
    [void]$form.ShowDialog(); if ($RenderAll) { "wrote $RenderAll" } else { "wrote $RenderPng" }; return
}

[void]$form.ShowDialog()
