<#
  ianitor-effigi.ps1 - Effigi, "Copy to a new disk" (card 504): the window. A failing disk's used space is copied onto a
  new disk with GNU ddrescue, then the copy is made ready to start (new GUIDs, recovery partition to the end, C: grown,
  boot files). The old disk is only read.
  Decisions 510A (own window and tile), 511B + 524A (both disks always on screen at the top, one band below changes),
  516A (serial code, then a 10 s countdown with Stop), 517A (the same pair goes on from its map), 525A (the copy drawn
  on the old disk's bar), 526A (the old disk went quiet: let it cool, Go on), 860 (tile on the Data retrieval tab).
  VM run 1 (3 Dec): a copy that would go on says so, with the date it started, and offers "Start fresh".

  Window only; the work is in IanitorEffigi.ps1 (engine) and IanitorEffigiWorker.ps1 (one copy, hidden process).
  Our own code (MIT); the copy tools (GNU ddrescue, GPT fdisk, ntfs-3g) are GPL, and their full source is on a
  give-away stick (ianitorpe\effigi\source; licenses\SOURCE.txt beside the tools says so).

  Modes:
    ianitor-effigi.ps1 [-OldDisk N]              the window (Disks' "Copy to a new disk" button passes its disk)
    ianitor-effigi.ps1 -FakeJson <json>          test disks whose "disk" is an IMAGE FILE (Get-EffigiDisks -FakeJson)
    ianitor-effigi.ps1 -FakeJson <json> -RenderPng <png> [-RenderState pick|resume|confirm|countdown|copying|quiet|
                       done|failed|pick-image-to|pick-image-from|confirm-image|done-image|pick-everybyte|
                       confirm-everybyte|copying-everybyte|done-everybyte] [-OldDisk N] [-NewDisk N] [-EveryByte]
                       [-FakeVolumes <json>] [-TestWidth W] [-TestHeight H]
                                                 draw the window to a PNG and exit
    -FakeVolumes <json>                          TEST ONLY: volumes for image files (Get-EffigiVolumes -FakeJson)
  Image files (1350-1357, 4 Dec 2026): each column has a "Disk / Image file" switch (1355A). To image file = a
  volume, then the file's path (proposed, can be changed, 1351B) and its kind (VHDX or .img, 1357A). From image file =
  the images in \Effigi images\ on every volume, or "Other file ..." (1356A).
    ... -RenderPng <png> -AutoJob                TEST ONLY: runs a real copy of the fake disks through the window (job
                                                 file, worker, status file), waits for the end and draws the result
  -Bin / -NtfsBin: where the copy tools are (default: beside this file, then effigi\ beside it).
  Convert (1359-1365, 4 Dec 2026): both switches on Image file = qemu-img turns the image into another format (all six,
  1360A), then compares the two (1365A); the source is kept (1364A). A disk becomes .vhdx or .img only (1361A). A qcow2,
  vmdk or vdi file can be written to a disk: qemu-img writes it area by area as Effigi's plan says (1362C).
  -Qemu: qemu-img.exe (default: effigi\qemu\qemu-img.exe beside this file). Render states pick-convert,
  confirm-convert, converting, done-convert and pick-foreign-to-disk need a .qcow2 in \Effigi images\ of a test volume.

  E01 / Ex01 (2538A 2539B, 9 Dec 2026): E01 and Ex01 (experimental) are in the format picker, for a disk and for a
  convert; with one picked, two more pickers show (compression, part size) and the confirm step has four boxes (case
  number, evidence number, examiner, description) beside the notes box, none required. The examiner is remembered in
  effigi-examiner.txt in the copies folder on the stick. A disk goes into a raw working copy first, which is packed,
  read back and deleted (the worker); a stopped copy is found again by that working copy. .E01 / .Ex01 files can be
  the From image. -Ewf: the folder of ewfacquire, ewfexport, ewfverify and ewfinfo (default: effigi\ beside this
  file). Render states pick-e01-to, confirm-e01, packing-e01, done-e01, pick-convert-e01, and pick-e01-from (needs an
  .E01 in \Effigi images\ of a test volume).

  Compressed raw images (step 3 of the format work, 2540B 2541A 2542A, 9 Dec 2026): .img.gz, .img.xz and .img.zst (known
  by their first bytes) can be the From image: the job unpacks them into a raw working file after the room check, checks
  them as it unpacks, uses the file and deletes it. A .img.zst can be the result, for a disk and for a convert: a raw
  working copy, packed by zstd (level picker: Fast, Normal, Smallest), read back whole and checked, working copy
  deleted, a text report beside it. -Pack: the folder of zstd.exe and xz.exe (default: effigi\ beside this file).
  Render states pick-zst-to, confirm-zst, packing-zst, done-zst, pick-convert-zst, pick-from-<gz|xz|zst>.

  qemu-img's formats (step 2 of the format work, 2536B 2537A, 9 Dec 2026): as the From image, Parallels .hdd (and .hds),
  Apple .dmg, a split VMDK (its descriptor; the parts must sit beside it), and, as "experimental support", QED, qcow v1,
  bochs and cloop; each is known by its first bytes (a .dmg by its last 512), not by its ending. As a convert's result,
  a Parallels .hdd, a VMDK for ESXi (streamOptimized) and a fixed VHD for Azure, each labelled as not tried on the
  program it is meant for. Render states pick-from-<hdd|dmg|qed|qcow|bochs|cloop|vmdk> (an image of that format in
  \Effigi images\ as the From image) and pick-convert-<esxi|azure|hdd> (the first qcow2 converted into it).

  Clonezilla images (step 4 of the format work, 2543A, 9 Dec 2026, EXPERIMENTAL support): a Clonezilla image FOLDER
  (partclone images of the partitions, usually gzip/xz/zstd packed and split, plus disk-pt.sf, disk-mbr, gpt files) can
  be the From image: from "Clonezilla folder ..." under the image list, or listed from \Effigi images\. The job rebuilds
  the disk as a raw working file after the room check, checks every checksum in the images, uses the file and deletes
  it. Render state pick-from-clonezilla.

  Clonezilla write (step 6, 2550A-2553B, 10 Dec 2026, EXPERIMENTAL support): the result can be a Clonezilla image
  folder (name.clonezilla), a whole disk only: a raw working copy, written into one zstd-packed partclone image per
  partition (NTFS: used clusters only; any other file system whole as dd), read back with our own reader and compared
  with the raw copy, working copy deleted. Level picker as for .img.zst. Render states pick-clonezilla-to,
  packing-clonezilla, done-clonezilla.

  Disk suite (1421A-1429A, 4 Dec 2026): the disk cards and lists are the shared ones (IanitorDiskCard.ps1); opened
  with -OldDisk, the From column is folded to that disk with "Change disk..." (1425A); a To disk another tool is
  working on is refused and a From disk in use is warned about (1426A, the worker writes the notes);
    ianitor-effigi.ps1 -OldDisk N [-DiskKey K] -From <tool> [-FromPid P]
                                                 1427A: when the copy is done, one button back to <tool> (disk-general,
                                                 testdisk, unformat) on the copy; Start-IanitorDiskTool passes -FromPid
  The review's fixes (4 Dec 2026): 1500 the hand-off by the shared rule (Resolve-IanitorHandOff): a refused -OldDisk is
  never kept (its greyed card, folded, with "Change disk..." and a red line), a missing one says so; 1501 -DiskKey: a
  disk that is not the one the sender meant is refused; 1502 "Windows found on C:, computer name ..." on the To cards;
  1508 the sender still open is not opened a second time (asked to close first); 1509 a From disk being wiped is
  warned about in red; 1510 "Look again" keeps the From and To disks only when they are the same disks; 1511 the To
  card read again when done, "Back to Disk Generalmajor" brings it to the front and Effigi stays, and an image copy says
  why there is no button back. -RenderPng also writes <png>.info.txt (what was chosen and said) for the tests.
  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1, IanitorCommon.ps1, IanitorDiskShared.ps1,
  IanitorDiskCard.ps1, IanitorEffigi.ps1, IanitorEffigiWorker.ps1, IanitorPartBackup.ps1, IanitorProbe.ps1; the tools
  in X:\Windows\Web\Ianitor\effigi\.
#>
[CmdletBinding()]
param(
    [int]$OldDisk = -1,
    [int]$NewDisk = -1,
    [string]$FakeJson,
    [string]$Bin = '',
    [string]$NtfsBin = '',
    [string]$RenderPng,
    [ValidateSet('pick', 'resume', 'confirm', 'countdown', 'copying', 'quiet', 'done', 'failed', 'pick-image-to', 'pick-image-from', 'confirm-image', 'done-image',
                 'pick-convert', 'confirm-convert', 'converting', 'done-convert', 'pick-foreign-to-disk',
                 'pick-everybyte', 'confirm-everybyte', 'copying-everybyte', 'done-everybyte',
                 'pick-e01-to', 'confirm-e01', 'packing-e01', 'done-e01', 'pick-e01-from', 'pick-convert-e01',
                 'pick-from-hdd', 'pick-from-dmg', 'pick-from-qed', 'pick-from-qcow', 'pick-from-bochs', 'pick-from-cloop', 'pick-from-vmdk',
                 'pick-convert-esxi', 'pick-convert-azure', 'pick-convert-hdd', 'confirm-convert-esxi',
                 'pick-zst-to', 'confirm-zst', 'packing-zst', 'done-zst', 'pick-from-gz', 'pick-from-xz', 'pick-from-zst', 'pick-convert-zst', 'pick-clonezilla-to', 'packing-clonezilla', 'done-clonezilla', 'pick-from-clonezilla', 'pick-from-mrimgx')]
    [string]$RenderState = 'pick',
    [string]$FakeVolumes,
    [string]$Qemu = '',
    # the folder of zstd.exe and xz.exe (default: effigi\ beside this file)
    [string]$Pack = '',
    # the folder of img_to_vhdx.exe (Macrium's converter; default: effigi\ beside this file)
    [string]$Macrium = '',
    # the folder of the four E01 programs (default: effigi\ beside this file, where ddrescue is)
    [string]$Ewf = '',
    [int]$TestWidth = 0,
    [int]$TestHeight = 0,
    [switch]$AutoJob,
    # 1427A: the tool that sent the disk here ("Copy it first"); the done band offers one button back to it, on the copy.
    # -FromPid: the sender's process (Start-IanitorDiskTool passes it), so a sender still open is not opened twice.
    [ValidateSet('', 'disk-general', 'effigi', 'footgun', 'fakecheck', 'unformat', 'testdisk')]
    [string]$From = '',
    [int]$FromPid = 0,
    # 1501: the -OldDisk's key from the sender (Get-IanitorDiskKeyArg); another disk under that number is refused
    [string]$DiskKey = '',
    # 1455A: start with "Copy every byte (for TestDisk)" ticked (a sender that needs such a copy)
    [switch]$EveryByte
)
if ($AutoJob -and -not ($FakeJson -and $RenderPng)) { throw '-AutoJob is for tests: it needs -FakeJson and -RenderPng.' }

$ErrorActionPreference = 'Stop'
$script:EfShared = $PSScriptRoot
if (-not (Test-Path (Join-Path $script:EfShared 'IanitorTheme.ps1'))) { $script:EfShared = Join-Path (Split-Path -Parent $PSScriptRoot) 'owntools' }
. (Join-Path $script:EfShared 'IanitorTheme.ps1')
. (Join-Path $script:EfShared 'IanitorCommon.ps1')
. (Join-Path $script:EfShared 'IanitorDiskShared.ps1')   # 1421A 1426A 1427A: the disk suite's shared logic
. (Join-Path $script:EfShared 'IanitorDiskCard.ps1')     # 1421A 1425A: the shared disk card and list
. (Join-Path $PSScriptRoot 'IanitorEffigi.ps1')

if ($FakeJson) { $FakeJson = (Resolve-Path -LiteralPath $FakeJson).Path }
if ($FakeVolumes) { $FakeVolumes = (Resolve-Path -LiteralPath $FakeVolumes).Path }
$script:IsPe = Test-EfIsPe
$script:Work = $(if ($script:IsPe) { Join-Path $env:SystemRoot 'Temp\ianitor-effigi' } else { Join-Path ([System.IO.Path]::GetTempPath()) 'ianitor-effigi' })
if ($FakeJson) { $script:Work = Join-Path (Split-Path -Parent $FakeJson) 'effigi-window' }   # test disks: everything beside them
if (-not (Test-Path -LiteralPath $script:Work)) { [void](New-Item -ItemType Directory -Path $script:Work -Force) }
$script:EfToolsBin = $Bin; $script:EfToolsNtfs = $NtfsBin
if ($Qemu) { Set-EffigiQemu ((Resolve-Path -LiteralPath $Qemu).Path) }
$script:EfEwfBin = ''
if ($Ewf) { $script:EfEwfBin = (Resolve-Path -LiteralPath $Ewf).Path; Set-EffigiEwf $script:EfEwfBin }
$script:EfPackBin = ''
if ($Pack) { $script:EfPackBin = (Resolve-Path -LiteralPath $Pack).Path; Set-EffigiPack $script:EfPackBin }
$script:EfMrBin = ''
if ($Macrium) { $script:EfMrBin = (Resolve-Path -LiteralPath $Macrium).Path; Set-EffigiMr $script:EfMrBin }
if (-not $script:EfToolsBin -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'effigi\ddrescue.exe'))) { $script:EfToolsBin = Join-Path $PSScriptRoot 'effigi' }

# ---------------------------------------------------------------------------
# Icons (16-unit grid, drawn in the palette; every action has one)
# ---------------------------------------------------------------------------

$script:EfIcons = @{}
function New-EfIcon {
    param([string]$Kind, [int]$Size = 16, $Color = $null)
    if ($null -eq $Color) { $Color = $IanitorTheme.Amber }
    $key = $Kind + ':' + $Size + ':' + $Color.ToArgb()
    if ($script:EfIcons.ContainsKey($key)) { return $script:EfIcons[$key] }
    $bmp = New-Object System.Drawing.Bitmap($Size, $Size); $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $k = $Size / 16.0
    $pen = New-Object System.Drawing.Pen($Color, [float][Math]::Max(1.2, 1.4 * $k)); $pen.LineJoin = 'Round'
    $br = New-Object System.Drawing.SolidBrush($Color)
    function P([double]$v) { return [float]($v * $k) }
    function Poly([double[]]$xy) { $pts = for ($i = 0; $i -lt $xy.Length; $i += 2) { New-Object System.Drawing.PointF((P $xy[$i]), (P $xy[$i + 1])) }; return ,([System.Drawing.PointF[]]$pts) }
    switch ($Kind) {
        'disk' { $g.DrawRectangle($pen, (P 1.5), (P 4), (P 13), (P 8)); $g.FillEllipse($br, (P 11), (P 7), (P 2), (P 2)); $g.DrawLine($pen, (P 3.5), (P 8), (P 8), (P 8)) }
        'old' { $g.DrawRectangle($pen, (P 1.5), (P 4), (P 13), (P 8)); $g.DrawLine($pen, (P 4), (P 6.5), (P 7), (P 9.5)); $g.DrawLine($pen, (P 7), (P 6.5), (P 4), (P 9.5)) }
        'new' { $g.DrawRectangle($pen, (P 1.5), (P 4), (P 13), (P 8)); $g.DrawLine($pen, (P 5.5), (P 8), (P 10.5), (P 8)); $g.DrawLine($pen, (P 8), (P 5.5), (P 8), (P 10.5)) }
        'copy' { $g.DrawRectangle($pen, (P 1.5), (P 1.5), (P 8), (P 9)); $g.DrawRectangle($pen, (P 6.5), (P 5.5), (P 8), (P 9)) }
        'go' { $g.FillPolygon($br, (Poly @(4, 2, 13, 8, 4, 14))) }
        'next' { $g.DrawLine($pen, (P 2), (P 8), (P 13), (P 8)); $g.DrawLine($pen, (P 9), (P 4), (P 13), (P 8)); $g.DrawLine($pen, (P 9), (P 12), (P 13), (P 8)) }
        'back' { $g.DrawLine($pen, (P 14), (P 8), (P 3), (P 8)); $g.DrawLine($pen, (P 7), (P 4), (P 3), (P 8)); $g.DrawLine($pen, (P 7), (P 12), (P 3), (P 8)) }
        'ok' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 4.5), (P 8.5), (P 7), (P 11)); $g.DrawLine($pen, (P 7), (P 11), (P 11.5), (P 5)) }
        'bad' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 5), (P 5), (P 11), (P 11)); $g.DrawLine($pen, (P 11), (P 5), (P 5), (P 11)) }
        'warn' { $g.DrawPolygon($pen, (Poly @(8, 1.5, 15, 14.5, 1, 14.5))); $g.DrawLine($pen, (P 8), (P 6), (P 8), (P 10)); $g.FillEllipse($br, (P 7.2), (P 11.4), (P 1.6), (P 1.6)) }
        'info' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 8), (P 7), (P 8), (P 12)); $g.FillEllipse($br, (P 7.2), (P 3.8), (P 1.6), (P 1.6)) }
        'clock' { $g.DrawEllipse($pen, (P 1.5), (P 1.5), (P 13), (P 13)); $g.DrawLine($pen, (P 8), (P 4), (P 8), (P 8)); $g.DrawLine($pen, (P 8), (P 8), (P 11), (P 10)) }
        'stop' { $g.FillRectangle($br, (P 3), (P 3), (P 10), (P 10)) }
        'refresh' { $g.DrawArc($pen, (P 2.5), (P 2.5), (P 11), (P 11), 30, 290); $g.DrawLine($pen, (P 13.5), (P 2.5), (P 13.5), (P 6.5)); $g.DrawLine($pen, (P 13.5), (P 6.5), (P 9.5), (P 6.5)) }
        'fresh' { $g.DrawRectangle($pen, (P 2.5), (P 1.5), (P 11), (P 13)); $g.DrawLine($pen, (P 8), (P 5), (P 8), (P 11)); $g.DrawLine($pen, (P 5), (P 8), (P 11), (P 8)) }
        'folder' { $g.DrawPolygon($pen, (Poly @(1.5, 4, 6, 4, 7.5, 5.5, 14.5, 5.5, 14.5, 13, 1.5, 13))) }
        'log' { $g.DrawRectangle($pen, (P 3), (P 1.5), (P 10), (P 13)); foreach ($y in 5, 8, 11) { $g.DrawLine($pen, (P 5), (P $y), (P 11), (P $y)) } }
        'hidden' { $pen.DashStyle = 'Dash'; $g.DrawRectangle($pen, (P 2), (P 4), (P 12), (P 8)); $pen.DashStyle = 'Solid'; $g.DrawLine($pen, (P 5), (P 12), (P 11), (P 4)) }
        'key' { $g.DrawEllipse($pen, (P 1.5), (P 5), (P 6), (P 6)); $g.DrawLine($pen, (P 7.5), (P 8), (P 14.5), (P 8)); $g.DrawLine($pen, (P 12), (P 8), (P 12), (P 11)) }
        'snow' { foreach ($a in 0, 60, 120) { $r = $a * [Math]::PI / 180; $g.DrawLine($pen, (P (8 - 6.5 * [Math]::Cos($r))), (P (8 - 6.5 * [Math]::Sin($r))), (P (8 + 6.5 * [Math]::Cos($r))), (P (8 + 6.5 * [Math]::Sin($r)))) } }
    }
    $pen.Dispose(); $br.Dispose(); $g.Dispose()
    $script:EfIcons[$key] = $bmp
    return $bmp
}

# ---------------------------------------------------------------------------
# Building blocks (the Fake drive check's, in Effigi's names)
# ---------------------------------------------------------------------------

function Get-EfBandWidth { return [Math]::Max(420, $script:Page.Root.ClientSize.Width - 40) }

function New-EfRow {
    param([string]$Icon, [string]$Text, $Color = $null, $IconColor = $null, [switch]$Bold, [int]$Width = 0)
    if ($Width -le 0) { $Width = (Get-EfBandWidth) - 28 }
    $row = New-Object System.Windows.Forms.Panel; $row.BackColor = $IanitorTheme.SlateRise
    $row.Margin = New-Object System.Windows.Forms.Padding(0, 2, 0, 2)
    $pic = New-Object System.Windows.Forms.PictureBox; $pic.Size = New-Object System.Drawing.Size(18, 18); $pic.Location = New-Object System.Drawing.Point(0, 1)
    if ($Icon) { if ($null -eq $IconColor) { $IconColor = $Color }; $pic.Image = New-EfIcon $Icon 16 $IconColor }
    $lab = New-IanitorLabel -Text $Text
    if ($Bold) { $lab.Font = $IanitorTheme.UiFontBold }
    if ($Color) { $lab.ForeColor = $Color }
    $lab.MaximumSize = New-Object System.Drawing.Size(($Width - 26), 0); $lab.Location = New-Object System.Drawing.Point(26, 0)
    $h = $lab.GetPreferredSize((New-Object System.Drawing.Size(($Width - 26), 0))).Height
    $row.Size = New-Object System.Drawing.Size($Width, [Math]::Max(20, $h + 2))
    $row.Controls.Add($pic); $row.Controls.Add($lab)
    return $row
}

function Set-EfRowText($Row, [string]$Text) {
    $lab = $Row.Controls[1]
    if ($lab.Text -eq $Text) { return }
    $lab.Text = $Text
    $h = $lab.GetPreferredSize((New-Object System.Drawing.Size(($Row.Width - 26), 0))).Height
    $nh = [Math]::Max(20, $h + 2); if ($Row.Height -ne $nh) { $Row.Height = $nh }
}

function New-EfButton {
    param([string]$Text, [string]$Icon, $IconColor = $null, [int]$Height = 32, [switch]$Primary)
    $w = [System.Windows.Forms.TextRenderer]::MeasureText($Text, $IanitorTheme.UiFont).Width + 52
    $b = New-IanitorButton -Text $Text -Width $w -Height $Height
    if ($Primary) {
        # the accent fill with slate text (IanitorTheme: Amber = the primary button's fill, in both palettes)
        $b.BackColor = $IanitorTheme.Amber; $b.ForeColor = $IanitorTheme.Slate; $b.FlatAppearance.MouseOverBackColor = $IanitorTheme.AmberDim
        $b.FlatAppearance.BorderColor = $IanitorTheme.Amber
        if ($null -eq $IconColor) { $IconColor = $IanitorTheme.Slate }
    }
    if ($Icon) { $b.Image = New-EfIcon $Icon 16 $IconColor; $b.ImageAlign = 'MiddleLeft'; $b.TextImageRelation = 'ImageBeforeText' }
    $b.Padding = New-Object System.Windows.Forms.Padding(6, 0, 6, 0)
    $b.Margin = New-Object System.Windows.Forms.Padding(0, 4, 8, 4)
    return $b
}

function New-EfButtonRow {
    $f = New-Object System.Windows.Forms.FlowLayoutPanel
    $f.FlowDirection = 'LeftToRight'; $f.WrapContents = $true; $f.AutoSize = $true; $f.AutoSizeMode = 'GrowAndShrink'
    $f.BackColor = $IanitorTheme.SlateRise; $f.Margin = New-Object System.Windows.Forms.Padding(0, 4, 0, 2)
    $f.MaximumSize = New-Object System.Drawing.Size(((Get-EfBandWidth) - 28), 0)
    return $f
}

function New-EfBand {
    param([string]$Title, [string]$Icon)
    $c = New-Object System.Windows.Forms.FlowLayoutPanel
    $c.FlowDirection = 'TopDown'; $c.WrapContents = $false; $c.AutoSize = $true; $c.AutoSizeMode = 'GrowAndShrink'
    $c.BackColor = $IanitorTheme.SlateRise; $c.Padding = New-Object System.Windows.Forms.Padding(14, 8, 12, 10)
    $c.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 10)
    $c.MinimumSize = New-Object System.Drawing.Size((Get-EfBandWidth), 0)
    $c.Add_Paint({ param($s, $e) $b = New-Object System.Drawing.SolidBrush($IanitorTheme.Amber); $e.Graphics.FillRectangle($b, 0, 0, 3, $s.Height); $b.Dispose() })
    $c.Controls.Add((New-EfRow -Icon $Icon -Text $Title -Bold -Color $IanitorTheme.WhiteWarm -IconColor $IanitorTheme.Amber))
    return $c
}

function New-EfDoubleBuffered($Ctl) {
    try { [System.Windows.Forms.Control].GetProperty('DoubleBuffered', [System.Reflection.BindingFlags]'Instance, NonPublic').SetValue($Ctl, $true, $null) } catch { }
}

function Format-EfDuration([double]$Sec) {
    $s = [int][Math]::Max(0, $Sec)
    if ($s -lt 60) { return ([string]$s + ' s') }
    if ($s -lt 3600) { return ([string][int][Math]::Floor($s / 60) + ' min ' + [string]($s % 60) + ' s') }
    return ([string][int][Math]::Floor($s / 3600) + ' h ' + [string][int][Math]::Floor(($s % 3600) / 60) + ' min')
}

# ---------------------------------------------------------------------------
# State
# ---------------------------------------------------------------------------

$script:Ef = @{ Disks = @(); Old = $null; New = $null; Step = 'pick'; Resume = $null; Fresh = $false; Code = ''; Typed = ''
                Count = 10; Job = $null; Status = $null; Proc = $null; JobStart = $null; Note = ''; NoteBad = $false
                Blocks = @(); Domain = @(); MapRead = [DateTime]::MinValue; CloseAsked = $false
                # image files (1355A): which kind each column holds; the To image's volume, path and kind
                FromMode = 'disk'; ToMode = 'disk'; Volumes = @(); Images = @(); ToVol = $null; ToPath = ''; ToFormat = 'vhdx'; ToVariant = ''
                ToNeed = $null; FromWhy = ''
                # 1455A: "Copy every byte (for TestDisk)"
                EveryByte = [bool]$EveryByte
                # evidence basics (2528B 2530A, 138B): the second-read tick, the notes for the report, the From disk's hidden
                # space as read ('number' -> the reading), and the disks whose HPA was unhidden in this window
                Verify = $false; Notes = ''; Hidden = @{}; Unhidden = @{}
                # 2538A 2539B: an E01 result's two pickers and four boxes (Segment = a key of $script:EfEwfSegments)
                Ewf = @{ Compression = 'fast'; Segment = '2 GiB'; Case = ''; Evidence = ''; Examiner = ''; Description = '' }; ExaminerRead = $false
                # 2541A: a .zst result's one picker, its level (a key of $script:EfPackLevels)
                Pack = @{ Level = 'normal' }
                # 1425A: opened with a disk, the From column shows only that one until "Change disk..." is pressed
                FromFolded = ($OldDisk -ge 0)
                # 1500 1501: what the hand-off came to (Resolve-IanitorHandOff); read once, at the first look
                Hand = $null; ReadOnce = $false
                # 1502: 'Windows found on C:, computer name ...' per disk number
                WinLines = @{}
                # 1508: a sender Effigi opened again on the copy
                BackProc = $null }
$script:WinAttached = New-Object System.Collections.Generic.List[string]   # VHD/VHDX the window attached (read-only) to show
$script:Live = $null
$script:LiveTick = 0
$script:Muted = $false

function Get-EfRoot {
    # where copy folders live: the stick's \ianitorpe\copies (517A); test disks keep theirs in the work folder
    if ($FakeJson) { return (Join-Path (Split-Path -Parent $FakeJson) 'copies') }
    return (Get-EffigiCopiesRoot)
}

function Get-EfConfirmCode($Disk) {
    # 516A, Viper's rule (137C): the last 6 characters of a real serial; else a made-up code shown on the screen
    $s = ([string]$Disk.Serial -replace '[^A-Za-z0-9]', '').ToUpper()
    if (Get-EfSerialOk $Disk.Serial) { return @{ Code = $s.Substring($s.Length - 6); FromSerial = $true } }
    $abc = 'ACDEFHJKLMNPRTUVWXY3479'; $r = New-Object System.Random
    return @{ Code = (-join (1..6 | ForEach-Object { $abc[$r.Next($abc.Length)] })); FromSerial = $false }
}

function Get-EfDiskId($D) { return (ConvertTo-IanitorDiskId -Style ([string]$D.Style) -Guid ([string]$D.DiskGuid) -Signature $D.Signature) }

function Get-EfInUseText($Disk, [bool]$ForWriting) {
    # 1426A: another tool's note on this disk ('' = none). Image files have no disk number: never in use here.
    if (-not $Disk -or $Disk.ImageFile -or [int]$Disk.Number -lt 0) { return '' }
    if (-not (Get-Command Get-IanitorInUseText -ErrorAction SilentlyContinue)) { return '' }
    $mine = 0; if ($script:Ef.Proc) { try { $mine = [int]$script:Ef.Proc.Id } catch { } }
    try { return [string](Get-IanitorInUseText -Disk $Disk -ForWriting $ForWriting -ExceptProcessId $mine) } catch { return '' }
}

function Get-EfInUseInfo($Disk) {
    # the From disk (read): the warning, and whether it is a wipe (1509: then in red, "what you copy will be partly or
    # wholly erased"; the disk can still be chosen, 1426A) -> @{ Text; Wipe }
    $r = @{ Text = ''; Wipe = $false }
    if (-not $Disk -or $Disk.ImageFile -or [int]$Disk.Number -lt 0) { return $r }
    if (-not (Get-Command Get-IanitorDiskInUse -ErrorAction SilentlyContinue)) { return $r }
    $mine = 0; if ($script:Ef.Proc) { try { $mine = [int]$script:Ef.Proc.Id } catch { } }
    try {
        $notes = @(Get-IanitorDiskInUse -Disk $Disk -ExceptProcessId $mine)
        if ($notes.Count) { $r.Text = [string](Get-IanitorInUseText -Disk $Disk -ForWriting $false -Notes $notes -ReadWord 'copy'); $r.Wipe = (Test-IanitorInUseWipe $notes) }
    } catch { }
    return $r
}

function Get-EfDiskKey($Disk) {
    # 1510: what tells the disk again after a re-read (the shared key: UniqueId, else serial + size)
    if (Get-Command Get-IanitorDiskKey -ErrorAction SilentlyContinue) { return (Get-IanitorDiskKey $Disk) }
    return [string]$Disk.Identity
}

function Update-EfWinLines {
    # 1502: "Windows found on C:, computer name ..." for each disk (the shared reading, cached per disk). Test disks:
    # the JSON's own "Windows": [ { Letter, ComputerName } ]
    $script:Ef.WinLines = @{}
    if (-not (Get-Command Get-IanitorWindowsLine -ErrorAction SilentlyContinue)) { return }
    try {
        if ($FakeJson) {
            foreach ($f in (Get-Content -LiteralPath $FakeJson -Raw | ConvertFrom-Json)) { if ($f.Windows) { $script:Ef.WinLines[[int]$f.Number] = Get-IanitorWindowsLine @($f.Windows) } }
            return
        }
        $letters = Get-IanitorWinDiskLetters
        foreach ($d in $script:Ef.Disks) {
            $n = [int]$d.Number
            if ($d.IsImage -or -not $letters.ContainsKey($n)) { continue }
            # never the running system's hive (in use, and refused anyway)
            $w = @(Get-IanitorWindowsOn -Letters @($letters[$n]) -CacheKey (Get-EfDiskKey $d) -NoHive:([bool]($d.IsBoot -or $d.IsSystem)))
            if ($w.Count) { $script:Ef.WinLines[$n] = Get-IanitorWindowsLine $w }
        }
    } catch { }
}

function Get-EfNewChoices {
    # every disk, with why it cannot be the To disk ('' = it can); the From disk stays in the list, marked (Erlend 4 Dec)
    $out = @()
    foreach ($d in $script:Ef.Disks) {
        if ($script:Ef.Old -and $d.Number -eq $script:Ef.Old.Number) { $out += @{ Disk = $d; Why = 'This is the From disk.' }; continue }
        $why = ''
        # only the first reason (Erlend 4 Dec: the stick says it is the stick, not also that it is too small)
        if ($script:Ef.Old) { $why = [string](@(Test-EffigiNewDisk -Old $script:Ef.Old -New $d) + @(''))[0] } else { $why = [string](@($d.Refuse) + @(''))[0] }
        # 1426A: the To disk is written, so a disk another tool is working on is refused, and the text says by what
        if (-not $why) { $why = Get-EfInUseText $d $true }
        $out += @{ Disk = $d; Why = $why }
    }
    return $out
}

function Update-EfDisks {
    $script:Ef.Hidden = @{}   # the drive is asked again after "Look again"
    $script:Ef.Disks = @(Get-EffigiDisks -FakeJson $FakeJson)
    # volumes and images: test disks never look at this PC's own volumes
    $script:Ef.Volumes = @(); if ($FakeVolumes -or -not $FakeJson) { $script:Ef.Volumes = @(Get-EffigiVolumes -FakeJson $FakeVolumes) }
    $script:Ef.Images = @(Find-EffigiImages -Volumes $script:Ef.Volumes)
    if ($script:Ef.ToVol) { $script:Ef.ToVol = @($script:Ef.Volumes | Where-Object { $_.Letter -eq $script:Ef.ToVol.Letter })[0] }
    Update-EfWinLines
    $first = -not $script:Ef.ReadOnce; $script:Ef.ReadOnce = $true
    $notes = @()
    $oldWhy = { param($d) [string](@(Test-EffigiOldDisk $d) + @(''))[0] }
    if ($script:Ef.FromMode -eq 'disk') {
        if ($first -and $OldDisk -ge 0) {
            # 1500 1501: the one shared rule. A refused disk is NEVER kept as the From disk (it was: the stick, review
            # card 1500); the column stays folded on its greyed card with the reason, and the line says why.
            $h = Resolve-IanitorHandOff -Disks $script:Ef.Disks -Number $OldDisk -DiskKey $DiskKey -From $From -Doing 'copyfrom' -Why $oldWhy
            $script:Ef.Hand = $h; $script:Ef.Old = $h.Chosen; $script:Ef.FromFolded = [bool]$h.Fold
        } elseif ($script:Ef.Old) {
            # 1510: kept only when it is the same disk (the shared key), and still allowed
            $was = $script:Ef.Old; $script:Ef.Old = $null
            $d = @($script:Ef.Disks | Where-Object { $_.Number -eq $was.Number })[0]
            if (-not $d) { $notes += ('Disk ' + $was.Number + ' (the From disk) is not here any more. Choose the From disk again.') }
            elseif ((Get-EfDiskKey $d) -ne (Get-EfDiskKey $was)) { $notes += ('Disk ' + $was.Number + ' is another disk now (a disk was plugged in or out). Choose the From disk again.') }
            elseif (& $oldWhy $d) { $notes += (Get-IanitorRefusalLine -Number $d.Number -Doing 'copyfrom' -Why (& $oldWhy $d)) }
            else { $script:Ef.Old = $d }
        }
    }
    $keepNew = -1
    $wasNew = $script:Ef.New
    if ($first) { $keepNew = $NewDisk }
    elseif ($wasNew -and -not $wasNew.IsImageTarget) {
        # 1510: the To disk is erased: it is kept only when it is the same disk
        $d = @($script:Ef.Disks | Where-Object { $_.Number -eq $wasNew.Number })[0]
        if (-not $d) { $notes += ('Disk ' + $wasNew.Number + ' (the To disk) is not here any more. Choose the To disk again.') }
        elseif ((Get-EfDiskKey $d) -ne (Get-EfDiskKey $wasNew)) { $notes += ('Disk ' + $wasNew.Number + ' is another disk now (a disk was plugged in or out). Choose the To disk again.') }
        else { $keepNew = [int]$wasNew.Number }
    }
    $script:Ef.New = $null
    Set-EfChoices $keepNew
    if ($notes.Count) { $script:Ef.Note = ($notes -join ' '); $script:Ef.NoteBad = $true }
}

function Set-EfChoices([int]$KeepNew = -1) {
    # the To disk list for the chosen From disk; the To disk is kept when it is still in the list AND can be used
    # (1510: a disk refused now, e.g. another tool started on it, is not kept; the note says why)
    $script:NewChoices = @(Get-EfNewChoices)
    $script:Ef.New = $null; $script:Ef.NeedCache = @{}
    if ($script:Ef.ToMode -eq 'image') { Update-EfToImage }
    else {
        foreach ($c in $script:NewChoices) {
            if ($c.Disk.Number -ne $KeepNew) { continue }
            if (-not $c.Why) { $script:Ef.New = $c.Disk }
            elseif ($c.Why -ne 'This is the From disk.') { $script:Ef.Note = (Get-IanitorRefusalLine -Number $KeepNew -Doing 'copyto' -Why $c.Why); $script:Ef.NoteBad = $true }
        }
    }
    Update-EfResume
}

function Update-EfResume {
    # 517A + VM run 1: the copy folder of this pair, if any; the band says "going on from <date>" with Start fresh
    $script:Ef.Resume = $null; $script:Ef.Fresh = $false
    if (-not $script:Ef.Old -or -not $script:Ef.New -or (Test-EfConvert)) { return }   # a convert starts from the beginning
    # an E01 result: the copy folder is paired with the raw working copy, not with the .E01 (the worker's way)
    $rn = Get-EfResumeNew
    if ($rn.IsImageTarget -and -not (Test-Path -LiteralPath $rn.ImageFile)) { return }   # nothing to go on in
    try { $f = Find-EffigiCopyFolder -Root (Get-EfRoot) -Old $script:Ef.Old -New $rn -Mode $(if (Test-EfEveryByte) { 'every-byte' } else { 'used' }); if ($f) { $script:Ef.Resume = Get-EffigiCopyInfo $f } } catch { }
}

function Test-EfEveryByteOffered {
    # 1455A: "Copy every byte (for TestDisk)" is offered for a disk or a raw/VHD/VHDX image as the From side; not for a
    # convert, nor for a qcow2/vmdk/vdi file (qemu-img writes those whole anyway)
    $o = $script:Ef.Old
    return [bool]($o -and -not $o.QemuFormat -and -not (Test-EfConvert))
}

function Test-EfEveryByte { return [bool]($script:Ef.EveryByte -and (Test-EfEveryByteOffered)) }

function Get-EfHidden($Disk) {
    # 138B, 1457A: the From disk's hidden space (HPA / DCO) as Viper reads it, once per disk (read-only questions to
    # the drive). Cached by disk number; "Look again" (Update-EfDisks) forgets it. A disk that is not the From disk is not asked.
    if (-not $Disk) { return $null }
    $k = [int]$Disk.Number; if ($Disk.ImageFile) { $k = -1 }
    if ($script:Ef.Hidden.ContainsKey($k) -and $script:Ef.Hidden[$k].Size -eq [long]$Disk.Size) { return $script:Ef.Hidden[$k].Reading }
    $rd = Get-EffigiHidden $Disk
    $script:Ef.Hidden[$k] = @{ Size = [long]$Disk.Size; Reading = $rd }
    return $rd
}

function Invoke-EfUnhide {
    # 138B: "Unhide it first": the volatile unhide of an HPA on the From disk, then the disks are read again so the card
    # shows the full size
    $o = $script:Ef.Old
    if (-not $o) { return }
    $hid = Get-EfHidden $o
    $r = Invoke-EffigiUnhide -Disk $o -Hidden $hid
    if ($r.Ok) { $script:Ef.Unhidden[[int]$o.Number] = $true; $script:Ef.Hidden = @{} }
    Update-EfDisks
    $script:Ef.Note = [string]$r.Message; $script:Ef.NoteBad = (-not $r.Ok)
    Show-EfAll
}

function Set-EfEveryByte([bool]$On) {
    # the tick changes what is copied, the room an image needs and which earlier copy can go on
    $script:Ef.EveryByte = $On; $script:Ef.NeedCache = @{}
    if ($script:Ef.ToMode -eq 'image') { Update-EfToImage }
    Update-EfResume
    Show-EfAll
}

# ---------------------------------------------------------------------------
# Image files (1350-1357)
# ---------------------------------------------------------------------------

function Test-EfConvert {
    # 1359A: an image file on both sides = a convert by qemu-img
    return [bool]($script:Ef.ToMode -eq 'image' -and $script:Ef.FromMode -eq 'image' -and $script:Ef.Old -and $script:Ef.Old.ImageFile)
}

function Get-EfFormats {
    # the formats the To image can have: all six for a convert (1360A), .vhdx and .img for a disk (1361A); E01 and
    # Ex01 for both (9 Dec 2026)
    if (Test-EfConvert) { return @($script:EfFormats + $script:EfEwf + $script:EfPackedTo) }
    return @(@('vhdx', 'img') + $script:EfEwf + $script:EfPackedTo)
}

function Get-EfExt([string]$Format) {
    # the ending a format's file gets (libewf writes .E01 and .Ex01 itself, in these letters); a zstd file is "the zstd file" in a sentence
    if ($Format -eq 'e01') { return 'E01' }; if ($Format -eq 'ex01') { return 'Ex01' }
    if ($Format -eq 'zst') { return 'zstd file' }
    if ($Format -eq 'clonezilla') { return 'Clonezilla image folder' }
    return $Format
}

function Get-EfToFormat {
    # the format of the image the To side will make: by the path's ending when it has one, else the picked button
    if ($script:Ef.ToMode -ne 'image') { return '' }
    if ($script:Ef.ToPath) { $f = Get-EfImageFormat $script:Ef.ToPath; if ($f) { return $f } }
    return [string]$script:Ef.ToFormat
}

function Get-EfToVariant {
    # 2537A: 'esxi' / 'azure' when a convert's result is picked as that special kind (and its format still matches), else ''
    $v = [string]$script:Ef.ToVariant
    if ($v -and (Test-EfConvert) -and $script:Ef.ToMode -eq 'image' -and (Get-EfToFormat) -eq (Get-EfVariantFormat $v)) { return $v }
    return ''
}

function Test-EfEwfTo { return [bool]((Get-EfToFormat) -in $script:EfEwf) }

# 2541A: a .zst result goes the E01 way (a raw working copy, packed, read back whole, working copy deleted)
function Test-EfPackTo { return [bool]((Get-EfToFormat) -in $script:EfPackedTo) }
function Test-EfWorkTo { return [bool]((Test-EfEwfTo) -or (Test-EfPackTo)) }

function Test-EfPackDirect {
    # a convert into a .zst whose source is a raw image or an E01: packed as it is, no qemu-img and no working copy
    # (an E01 and a gzip / xz / zstd source are unpacked into a raw file by the job first)
    $o = $script:Ef.Old
    return [bool]((Test-EfConvert) -and (Test-EfPackTo) -and ($o.EwfFormat -or $o.PackedFormat -or $o.CzFormat -or [string]$o.ImageFormat -eq 'img'))
}

function Set-EfPackLevel([string]$Level) {
    if ($script:Ef.Step -ne 'pick' -or [string]$script:Ef.Pack.Level -eq $Level) { return }
    $script:Ef.Pack.Level = $Level
    Show-EfAll
}

function Get-EfEwfSegBytes {
    # 2539B: the picked part size in bytes
    $b = $script:EfEwfSegments[[string]$script:Ef.Ewf.Segment]
    if (-not $b) { $b = [long]2147483648 }
    return [long]$b
}

function Test-EfEwfDirect {
    # a convert into an E01 whose source is a raw image or an E01: packed as it is, no qemu-img and no working copy
    $o = $script:Ef.Old
    return [bool]((Test-EfConvert) -and (Test-EfEwfTo) -and ($o.EwfFormat -or $o.PackedFormat -or $o.CzFormat -or [string]$o.ImageFormat -eq 'img'))
}

function Get-EfResumeNew {
    # what a copy folder is paired with on the To side: the To object itself, or, for an E01 or .zst result, the raw working
    # copy beside it (Get-EffigiEwfWorkingPath / Get-EffigiPackWorkingPath; the worker copies into that and packs it afterwards)
    $n = $script:Ef.New
    if ($n -and $n.IsImageTarget -and $script:Ef.Old -and (Get-EfImageFormat ([string]$n.ImageFile)) -in $script:EfEwf) {
        try { return (New-EffigiImageStub -Old $script:Ef.Old -Path (Get-EffigiEwfWorkingPath ([string]$n.ImageFile))) } catch { }
    }
    if ($n -and $n.IsImageTarget -and $script:Ef.Old -and (Get-EfImageFormat ([string]$n.ImageFile)) -in $script:EfPackedTo) {
        try { return (New-EffigiImageStub -Old $script:Ef.Old -Path (Get-EffigiPackWorkingPath ([string]$n.ImageFile))) } catch { }
    }
    return $n
}

function Get-EfEwfLeftover($Old, $Vol, [string]$Format) {
    # the E01 (or .zst) name of a stopped copy of this From disk on this volume (its raw working copy is still there and
    # has a copy folder), so the same name is proposed again and the copy goes on; '' = none
    try {
        $dir = Join-Path ([string]$Vol.Root) $script:EfImageDir
        if (-not (Test-Path -LiteralPath $dir)) { return '' }
        $mode = $(if (Test-EfEveryByte) { 'every-byte' } else { 'used' })
        foreach ($f in @(Get-ChildItem -LiteralPath $dir -File -Filter '*.effigi-working.img' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)) {
            $e = Join-Path $dir ($f.Name.Substring(0, $f.Name.Length - '.effigi-working.img'.Length) + '.' + $(if ($Format -eq 'zst') { 'img.zst' } elseif ($Format -eq 'clonezilla') { 'clonezilla' } else { (Get-EfExt $Format) }))
            if ($Format -in $script:EfPackedTo) { if (Test-Path -LiteralPath $e) { continue } } elseif (@(Get-EffigiEwfSegments $e).Count) { continue }
            if (Find-EffigiCopyFolder -Root (Get-EfRoot) -Old $Old -New (New-EffigiImageStub -Old $Old -Path $f.FullName) -Mode $mode) { return $e }
        }
    } catch { }
    return ''
}

function Get-EfExaminerFile {
    # 2538A: the examiner typed last time, kept on the stick (the PE's registry does not last): a one-line text file
    $r = ''; try { $r = [string](Get-EfRoot) } catch { }
    if (-not $r) { return '' }
    return (Join-Path $r 'effigi-examiner.txt')
}

function Read-EfExaminer {
    if ($script:Ef.ExaminerRead) { return }
    $script:Ef.ExaminerRead = $true
    try { $f = Get-EfExaminerFile; if ($f -and (Test-Path -LiteralPath $f)) { $t = ([string](@(Get-Content -LiteralPath $f -TotalCount 1) + @(''))[0]).Trim(); if ($t.Length -gt 200) { $t = $t.Substring(0, 200) }; if (-not $script:Ef.Ewf.Examiner) { $script:Ef.Ewf.Examiner = $t } } } catch { }
}

function Save-EfExaminer {
    # NON-FATAL: a stick that cannot be written only means the name is typed again next time
    try {
        $f = Get-EfExaminerFile; if (-not $f) { return }
        $d = Split-Path -Parent $f; if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
        [IO.File]::WriteAllText($f, (ConvertTo-EfAscii ([string]$script:Ef.Ewf.Examiner).Trim()), (New-Object Text.ASCIIEncoding))
    } catch { }
}

function Set-EfEwfOpt([string]$Name, [string]$Value) {
    # 2539B: one of the two E01 pickers; the room needed and the FAT32 rule follow
    if ($script:Ef.Step -ne 'pick' -or [string]$script:Ef.Ewf[$Name] -eq $Value) { return }
    $script:Ef.Ewf[$Name] = $Value; $script:Ef.NeedCache = @{}
    Update-EfToImage; Update-EfResume
    Show-EfAll
}

function Get-EfNeed([string]$Format, [string]$FileSystem) {
    # the room the image takes, estimated before the copy reads the used space (the worker checks it exactly);
    # a convert: qemu-img's own count (1363A). An E01: the raw working copy (Work, 0 = none) plus the E01 itself, an
    # upper bound (Get-EffigiEwfNeed), as the worker counts it.
    if (-not $script:Ef.Old) { return $null }
    if (-not $script:Ef.NeedCache) { $script:Ef.NeedCache = @{} }
    $cv = Test-EfConvert; $eb = Test-EfEveryByte
    $ew = ($Format -in $script:EfEwf); $comp = [string]$script:Ef.Ewf.Compression
    $vr = Get-EfToVariant
    $pk = ($Format -in $script:EfPackedTo)
    $k = $Format + '|' + $FileSystem + '|' + $cv + '|' + $eb + '|' + $(if ($ew) { $comp } else { '' }) + '|' + $vr
    if (-not $script:Ef.NeedCache.ContainsKey($k)) {
        $o = $script:Ef.Old; $size = [long]$o.Size
        if ($pk -and $cv -and ($o.EwfFormat -or $o.PackedFormat -or $o.CzFormat -or [string]$o.ImageFormat -eq 'img')) {
            $script:Ef.NeedCache[$k] = @{ Bytes = (Get-EffigiPackNeed -DiskSize $size); Exact = $false; Work = [long]0 }
        } elseif ($pk) {
            if ($cv) { $w = Get-EffigiConvertNeed -Path ([string]$o.ImageFile) -Format 'img' -FileSystem $FileSystem }
            else { $w = Get-EffigiImageNeed -Old $o -Format 'img' -FileSystem $FileSystem -EveryByte:$eb }
            $script:Ef.NeedCache[$k] = @{ Bytes = ([long]$w.Bytes + (Get-EffigiPackNeed -DiskSize $size -DataBytes ([long]$w.Bytes))); Exact = $false; Work = [long]$w.Bytes }
        } elseif ($ew -and $cv -and ($o.EwfFormat -or $o.CzFormat -or [string]$o.ImageFormat -eq 'img')) {
            $script:Ef.NeedCache[$k] = @{ Bytes = (Get-EffigiEwfNeed -DiskSize $size -Compression $comp); Exact = $false; Work = [long]0 }
        } elseif ($ew) {
            if ($cv) { $w = Get-EffigiConvertNeed -Path ([string]$o.ImageFile) -Format 'img' -FileSystem $FileSystem }
            else { $w = Get-EffigiImageNeed -Old $o -Format 'img' -FileSystem $FileSystem -EveryByte:$eb }
            $script:Ef.NeedCache[$k] = @{ Bytes = ([long]$w.Bytes + (Get-EffigiEwfNeed -DiskSize $size -DataBytes ([long]$w.Bytes) -Compression $comp)); Exact = $false; Work = [long]$w.Bytes }
        }
        elseif ($cv) { $script:Ef.NeedCache[$k] = Get-EffigiConvertNeed -Path ([string]$script:Ef.Old.ImageFile) -Format $Format -FileSystem $FileSystem -Variant $vr }
        else { $script:Ef.NeedCache[$k] = Get-EffigiImageNeed -Old $script:Ef.Old -Format $Format -FileSystem $FileSystem -EveryByte:$eb }
    }
    return $script:Ef.NeedCache[$k]
}

function Update-EfToImage {
    # the image the copy will make: the path proposed on the chosen volume (1351B) until it is typed over
    $script:Ef.New = $null; $script:Ef.ToNeed = $null
    $o = $script:Ef.Old; $v = $script:Ef.ToVol
    # 1361A: a format only a convert can make goes back to VHDX when the From side is a disk
    if ((Get-EfFormats) -notcontains $script:Ef.ToFormat) {
        $script:Ef.ToFormat = 'vhdx'; $script:Ef.ToVariant = ''
        if ($script:Ef.ToPath) { $script:Ef.ToPath = [IO.Path]::ChangeExtension($script:Ef.ToPath, 'vhdx') }
    }
    if (-not $o -or -not $v) { return }
    if (-not $script:Ef.ToPath -or $script:Ef.ToPathAuto) {
        # an E01 whose copy was stopped: its own name again, so the copy goes on in its raw working copy
        $left = ''; if (($script:Ef.ToFormat -in $script:EfEwf -or $script:Ef.ToFormat -in $script:EfPackedTo) -and -not (Test-EfConvert)) { $left = Get-EfEwfLeftover $o $v $script:Ef.ToFormat }
        $script:Ef.ToPath = $(if ($left) { $left } else { Get-EffigiImagePath -Old $o -Volume $v -Format $script:Ef.ToFormat }); $script:Ef.ToPathAuto = $true
    }
    $script:Ef.ToNeed = Get-EfNeed $script:Ef.ToFormat ([string]$v.FileSystem)
    try { $script:Ef.New = New-EffigiImageStub -Old $o -Path $script:Ef.ToPath } catch { $script:Ef.New = $null }
}

function Get-EfVolWhy($Vol) {
    # why this volume cannot hold the image (the first reason only), '' = it can
    $o = $script:Ef.Old
    if (-not $o) { return [string](@(Test-EffigiImageTarget -Old (New-Object psobject -Property @{ Number = -9; ImageFile = ''; Size = 0 }) -Path (Join-Path ([string]$Vol.Root) 'x.vhdx') -Volumes @($Vol)) + @(''))[0] }
    $p = Get-EffigiImagePath -Old $o -Volume $Vol -Format $script:Ef.ToFormat
    $need = Get-EfNeed $script:Ef.ToFormat ([string]$Vol.FileSystem)
    return [string](@(Test-EffigiImageTarget -Old $o -Path $p -Volumes $script:Ef.Volumes -Need $(if ($need) { $need.Bytes } else { 0 }) -AnyFormat:(Test-EfConvert) -SegmentBytes (Get-EfEwfSegBytes)) + @(''))[0]
}

function Get-EfPairWhy {
    # every reason the chosen pair cannot be copied (disk or image on either side)
    $o = $script:Ef.Old; $n = $script:Ef.New
    if (-not $o -or -not $n) { return @() }
    $why = @(Test-EffigiOldDisk $o) + @(Test-EffigiNewDisk -Old $o -New $n)
    if ($n.IsImageTarget) {
        $cv = Test-EfConvert
        $going = [bool]($script:Ef.Resume -and -not $script:Ef.Fresh -and -not $cv)   # a convert never goes on
        $need = $(if ($script:Ef.ToNeed) { [long]$script:Ef.ToNeed.Bytes } else { 0 })
        $why += @(Test-EffigiImageTarget -Old $o -Path $n.ImageFile -Volumes $script:Ef.Volumes -Need $need -GoingOn:$going -AnyFormat:$cv -SegmentBytes (Get-EfEwfSegBytes))
    }
    return @($why | Select-Object -Unique)
}

function Get-EfName($D) {
    # how a disk or an image is named in a sentence
    if ($D.ImageFile) { return ('the image file ' + [IO.Path]::GetFileName([string]$D.ImageFile)) }
    return ('disk ' + $D.Number + ' (' + $D.Model + ')')
}

function Clear-EfWinImages {
    foreach ($p in @($script:WinAttached)) { try { [void](Dismount-EffigiImage -Path $p) } catch { } }
    $script:WinAttached.Clear()
}

function Select-EfImage([string]$Path) {
    # 1356A: an image file as the From disk. A VHD/VHDX is attached read-only to read its partitions.
    if ($script:Ef.Step -ne 'pick') { return }
    Clear-EfWinImages
    $src = Get-EffigiImageSource -Path $Path
    $keep = $(if ($script:Ef.New -and -not $script:Ef.New.IsImageTarget) { $script:Ef.New.Number } else { -1 })
    if ($src -is [string]) { $script:Ef.Old = $null; $script:Ef.Note = ([IO.Path]::GetFileName($Path) + ': ' + $src); $script:Ef.NoteBad = $true }
    else { $script:Ef.Old = $src; $script:Ef.Note = ''; if ($src.ImageAttached) { $script:WinAttached.Add($src.ImageFile) } }
    Set-EfChoices $keep
    Show-EfAll
}

function Open-EfOtherImage {
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Title = 'Effigi: the image file to copy from'
    $dlg.Filter = 'Disk images (*.vhdx;*.vhd;*.img;*.qcow2;*.vmdk;*.vdi;*.hdd;*.hds;*.dmg;*.qed;*.qcow;*.E01;*.Ex01;*.mrimgx;*.gz;*.xz;*.zst;*.raw;*.dd;*.bin;*.iso)|*.vhdx;*.vhd;*.img;*.qcow2;*.vmdk;*.vdi;*.hdd;*.hds;*.dmg;*.qed;*.qcow;*.E01;*.Ex01;*.mrimgx;*.gz;*.xz;*.zst;*.raw;*.dd;*.bin;*.iso|All files (*.*)|*.*'
    if ($dlg.ShowDialog($script:Form) -eq 'OK') { Select-EfImage $dlg.FileName }
}

function Open-EfClonezillaFolder {
    # 2543A: a Clonezilla image is a folder (one partclone image per partition, and the files that describe the disk)
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = 'Effigi: the Clonezilla image folder to copy from (the folder that holds disk-pt.sf and the ...-ptcl-img... files)'
    $dlg.ShowNewFolderButton = $false
    if ($dlg.ShowDialog($script:Form) -eq 'OK') { Select-EfImage $dlg.SelectedPath }
}

function Set-EfMode([bool]$IsOld, [string]$Mode) {
    # the Disk / Image file switch (1355A); only while picking
    if ($script:Ef.Step -ne 'pick') { return }
    if ($IsOld) {
        if ($script:Ef.FromMode -eq $Mode) { return }
        Clear-EfWinImages
        $script:Ef.FromMode = $Mode; $script:Ef.Old = $null
    } else {
        if ($script:Ef.ToMode -eq $Mode) { return }
        $script:Ef.ToMode = $Mode; $script:Ef.New = $null
    }
    $script:Ef.Note = ''
    Set-EfChoices -1
    Show-EfAll
}

function Select-EfVolume($Vol) {
    if ($script:Ef.Step -ne 'pick') { return }
    $script:Ef.ToVol = $Vol; $script:Ef.ToPathAuto = $true
    Update-EfToImage; Update-EfResume
    Show-EfAll
}

function Set-EfFormat([string]$Format, [string]$Variant = '') {
    # $Variant (2537A): 'esxi' (a VMDK) or 'azure' (a VHD), or '' for the plain format
    if ($script:Ef.Step -ne 'pick' -or ($script:Ef.ToFormat -eq $Format -and [string]$script:Ef.ToVariant -eq $Variant)) { return }
    $script:Ef.ToFormat = $Format; $script:Ef.ToVariant = $Variant; $script:Ef.NeedCache = @{}
    if ($script:Ef.ToPath) { $script:Ef.ToPath = [IO.Path]::ChangeExtension($script:Ef.ToPath, (Get-EfExt $Format)) }
    Update-EfToImage; Update-EfResume
    Show-EfAll
}

function Set-EfImagePath([string]$Path) {
    # the path box typed in: the band follows at once; the volume cards follow when the box is left
    $script:Ef.ToPath = $Path.Trim(); $script:Ef.ToPathAuto = $false
    $f = Get-EfImageFormat $script:Ef.ToPath; if ($f -and (Get-EfFormats) -contains $f) { $script:Ef.ToFormat = $f }
    if ($script:Ef.ToVariant -and $f -ne (Get-EfVariantFormat ([string]$script:Ef.ToVariant))) { $script:Ef.ToVariant = '' }
    $o = $script:Ef.Old
    $script:Ef.New = $null
    if ($o -and $script:Ef.ToPath) { try { $script:Ef.New = New-EffigiImageStub -Old $o -Path $script:Ef.ToPath } catch { } }
    $v = $null; if ($script:Ef.ToPath) { $v = Get-EffigiVolumeOf -Path $script:Ef.ToPath -Volumes $script:Ef.Volumes }
    if ($v) { $script:Ef.ToNeed = Get-EfNeed $script:Ef.ToFormat ([string]$v.FileSystem) }
    Update-EfResume
    Show-EfBand
}

# ---------------------------------------------------------------------------
# The two disk cards at the top (511B: both always on screen)
# ---------------------------------------------------------------------------

function Invoke-EfCopyStrip($Ctl, $G, $T) {
    # the shared card's bar (IanitorDiskCard.ps1) is the disk; on the chosen From disk the copy is drawn over it (525A):
    # copied green, unreadable red, still to copy grey; parts not copied (free NTFS space, gaps) stay as they are
    $Disk = $T.Disk
    if (-not ($T.IsOld -and $T.Chosen) -or -not $Disk -or [long]$Disk.Size -le 0) { return }
    $w = $Ctl.ClientSize.Width; $h = $Ctl.ClientSize.Height
    $scale = [double]$w / [double]$Disk.Size
    if (@($script:Ef.Domain).Count) {
        # the copy strip along the bottom of the bar
        $sy = $h - 7
        $todo = New-Object System.Drawing.SolidBrush($IanitorTheme.TextFaint); $good = New-Object System.Drawing.SolidBrush($IanitorTheme.Good); $bad = New-Object System.Drawing.SolidBrush($IanitorTheme.Bad)
        foreach ($d in $script:Ef.Domain) { $G.FillRectangle($todo, [int]([double]$d[0] * $scale), $sy, [Math]::Max(1, [int]([double]$d[1] * $scale)), 6) }
        foreach ($b in $script:Ef.Blocks) {
            $br = $null; if ($b[2] -eq '+') { $br = $good } elseif ($b[2] -eq '-' -or $b[2] -eq '/' -or $b[2] -eq '*') { $br = $bad }
            if (-not $br) { continue }
            foreach ($d in $script:Ef.Domain) {
                $a = [Math]::Max([long]$b[0], [long]$d[0]); $z = [Math]::Min([long]$b[0] + [long]$b[1], [long]$d[0] + [long]$d[1])
                if ($z -gt $a) { $G.FillRectangle($br, [int]([double]$a * $scale), $sy, [Math]::Max(1, [int]([double]($z - $a) * $scale)), 6) }
            }
        }
        $todo.Dispose(); $good.Dispose(); $bad.Dispose()
    }
}

function Get-EfAccent([bool]$IsOld) {
    # Erlend 4 Dec 2026: the logo's colours. From disk = amber, To disk = teal.
    if ($IsOld) { return $IanitorTheme.Amber }
    return $script:EfTeal
}

function New-EfColumnHead([bool]$IsOld) {
    # the heading over a column of disk cards: the kind of disk in its own colour, and what happens to it
    $p = New-Object System.Windows.Forms.Panel; $p.Height = 26; $p.BackColor = $IanitorTheme.Slate
    $p.Tag = $IsOld
    $p.Add_Paint({ param($s, $e) $b = New-Object System.Drawing.SolidBrush((Get-EfAccent ([bool]$s.Tag))); $e.Graphics.FillRectangle($b, 0, 4, 4, 18); $b.Dispose() })
    $t = New-IanitorLabel -Text $(if ($IsOld) { 'From disk' } else { 'To disk' }) -Heading
    $t.ForeColor = (Get-EfAccent $IsOld); $t.Location = New-Object System.Drawing.Point(12, 2); $p.Controls.Add($t)
    $d = New-IanitorLabel -Text $(if ($IsOld) { 'only read, never changed' } else { 'everything on it will be erased' }) -Dim
    $p.Controls.Add($d)
    # 1355A: the Disk / Image file switch, at the right end of the heading
    $sw = New-Object System.Windows.Forms.FlowLayoutPanel; $sw.FlowDirection = 'LeftToRight'; $sw.WrapContents = $false
    $sw.AutoSize = $true; $sw.AutoSizeMode = 'GrowAndShrink'; $sw.BackColor = $IanitorTheme.Slate; $sw.Margin = New-Object System.Windows.Forms.Padding(0)
    foreach ($m in @(@('disk', 'Disk'), @('image', 'Image file'))) {
        $b = New-Object System.Windows.Forms.Button; $b.Text = $m[1]; $b.Tag = @{ IsOld = $IsOld; Mode = $m[0] }
        $b.FlatStyle = 'Flat'; $b.Font = $IanitorTheme.UiFont; $b.Height = 24; $b.Margin = New-Object System.Windows.Forms.Padding(0)
        $b.Width = [System.Windows.Forms.TextRenderer]::MeasureText($m[1], $IanitorTheme.UiFont).Width + 18
        $b.FlatAppearance.BorderColor = $IanitorTheme.Line; $b.Cursor = [System.Windows.Forms.Cursors]::Hand
        $b.Add_Click({ param($s, $e) Set-EfMode ([bool]$s.Tag.IsOld) ([string]$s.Tag.Mode) })
        $sw.Controls.Add($b)
    }
    $p.Controls.Add($sw)
    $p.Add_Layout({
        param($s, $e)
        $s.Controls[1].Location = New-Object System.Drawing.Point(($s.Controls[0].Right + 8), 6)
        $s.Controls[2].Location = New-Object System.Drawing.Point(($s.Width - $s.Controls[2].Width - 2), 1)
        # the dim words give way to the switch when the column is narrow
        $s.Controls[1].Visible = ($s.Controls[1].Right -lt $s.Controls[2].Left - 6)
    })
    return $p
}

function Update-EfHead($Head, [bool]$IsOld) {
    # the heading follows the switch (1355A)
    $img = $(if ($IsOld) { $script:Ef.FromMode -eq 'image' } else { $script:Ef.ToMode -eq 'image' })
    $Head.Controls[0].Text = $(if ($IsOld) { $(if ($img) { 'From image file' } else { 'From disk' }) } else { $(if ($img) { 'To image file' } else { 'To disk' }) })
    $Head.Controls[1].Text = $(if ($IsOld) { 'only read, never changed' } elseif ($img) { 'a new file; nothing else on the volume changes' } else { 'everything on it will be erased' })
    $live = ($script:Ef.Step -eq 'pick')
    foreach ($b in $Head.Controls[2].Controls) {
        $on = ($b.Tag.Mode -eq $(if ($img) { 'image' } else { 'disk' }))
        $b.BackColor = $(if ($on) { (Get-EfAccent $IsOld) } else { $IanitorTheme.SlateRise })
        $b.ForeColor = $(if ($on) { $IanitorTheme.Slate } elseif ($live) { $IanitorTheme.Text } else { $IanitorTheme.TextOff })
        $b.FlatAppearance.MouseOverBackColor = $b.BackColor
        $b.Enabled = ($live -or $on)
    }
    $Head.PerformLayout()
}

function New-EfPickCard($Disk, [bool]$IsOld, [string]$Why, [bool]$Chosen, [int]$W, [bool]$Live) {
    # one disk as a card (511B side by side, Erlend 4 Dec): its kind, number, model, size; its partitions as a bar;
    # its size, sectors, ID and serial; why it cannot be used, in red. A click anywhere on a usable card picks it.
    # 1421A: the shared card (IanitorDiskCard.ps1); Effigi adds its lines, the in-use warning (1426A), its accent and
    # the copy drawn over the From disk's bar
    $off = [bool]$Why
    $accent = Get-EfAccent $IsOld
    $title = ''; $badge = ''; $kindLine = ''; $noId = $false; $lines = @(); $warn = @()
    if ($Disk.ImageFile) {
        $badge = $(if ($Disk.ImageFormat -eq 'img') { 'IMG' } elseif ($Disk.CzFormat) { 'CZ' } else { ([string]$Disk.ImageFormat).ToUpper() })
        $ewfK = ([string]$Disk.ImageFormat -in $script:EfEwf)
        $pkK = ([string]$Disk.ImageFormat -in $script:EfPacked)
        $kindLine = $(if ($Disk.ImageFormat -eq 'img') { 'Image file, raw (.img)' } elseif ($pkK) { 'Image file, ' + (Get-EfFormatText $Disk.ImageFormat) } elseif ($ewfK) { 'Image file, ' + (Get-EfFormatText $Disk.ImageFormat) } elseif ($Disk.QemuFormat -or [string]$Disk.ImageFormat -in $script:EfForeign) { 'Image file, ' + (Get-EfFormatText $Disk.ImageFormat) } else { 'Image file, ' + ([string]$Disk.ImageFormat).ToUpper() + ' (opens in Windows)' })
        if ($Disk.CzFormat) { $kindLine = 'Image folder, ' + (Get-EfFormatText 'clonezilla') }
        $title = [IO.Path]::GetFileName(([string]$Disk.ImageFile).TrimEnd('\')) + '   ' + (Format-EfSize $Disk.Size)
        $noId = $true
        $lines = @('In ' + (Split-Path -Parent ([string]$Disk.ImageFile)))
        $cvT = ($Disk.IsImageTarget -and (Test-EfConvert))
        if ($cvT -and $script:Ef.Step -notin @('pick', 'confirm', 'countdown')) { $lines += 'qemu-img writes the convert into this file.' }
        elseif ($cvT) { $lines += 'A new file, made when the convert starts.' }
        elseif ($Disk.IsImageTarget -and $ewfK -and $script:Ef.Step -notin @('pick', 'confirm', 'countdown')) { $lines += 'The copy goes into a raw working copy first, which is then packed into this file and checked.' }
        elseif ($Disk.IsImageTarget -and $ewfK) { $lines += $(if (Test-Path -LiteralPath (Get-EffigiEwfWorkingPath ([string]$Disk.ImageFile))) { 'The raw working copy a stopped copy left is there: the copy goes on in it, then it is packed into this file.' } else { 'A new file, made from a raw working copy when the copy is done.' }) }
        elseif ($Disk.IsImageTarget -and $pkK -and $script:Ef.Step -notin @('pick', 'confirm', 'countdown')) { $lines += 'The copy goes into a raw working copy first, which is then packed into this file and checked.' }
        elseif ($Disk.IsImageTarget -and $pkK) { $lines += $(if (Test-Path -LiteralPath (Get-EffigiPackWorkingPath ([string]$Disk.ImageFile))) { 'The raw working copy a stopped copy left is there: the copy goes on in it, then it is packed into this file.' } else { 'A new file, made from a raw working copy when the copy is done.' }) }
        elseif ($Disk.IsImageTarget -and $script:Ef.Step -notin @('pick', 'confirm', 'countdown')) { $lines += 'The copy is written into this file.' }
        elseif ($Disk.IsImageTarget) { $lines += $(if (Test-Path -LiteralPath $Disk.ImageFile) { 'The file a stopped copy left: the copy goes on in it.' } else { 'A new file, made when the copy starts.' }) }
        else { $lines += ('A disk of ' + (Format-EfSize $Disk.Size) + ', ' + $Disk.SectorSize + '-byte sectors' + $(if (@($Disk.Partitions).Count) { ', ' + (Get-EfDiskId $Disk).Short } else { '' })) }
        # an E01 as the From image: what is written inside it (as ewfinfo reads it)
        if ($Disk.Ewf -and -not $Disk.IsImageTarget) {
            $in = @(); foreach ($k in @(@('Case', 'case number '), @('Evidence', 'evidence number '), @('Examiner', 'examiner '))) { if ([string]$Disk.Ewf.($k[0])) { $in += ($k[1] + [string]$Disk.Ewf.($k[0])) } }
            $lines += $(if ($in.Count) { 'Inside: ' + ($in -join ', ') + '.' } else { 'Inside: no case number, evidence number or examiner.' })
            $lines += $(if ([string]$Disk.Ewf.Md5) { 'MD5 stored inside: ' + [string]$Disk.Ewf.Md5 } else { 'No MD5 is stored inside.' })
        }
        if ($Disk.MrFormat -and -not $Disk.IsImageTarget) {
            $lines += ('Macrium Reflect X image; the disk inside is ' + (Format-EfSize $Disk.Size) + '. Experimental support: Effigi has only read Macrium''s own demo image so far.')
            foreach ($mn in @($Disk.MrNotes)) { $lines += [string]$mn }
        }
        if ($Disk.CzFormat -and -not $Disk.IsImageTarget) { $lines += ('Partclone images of one disk; the disk inside is ' + (Format-EfSize $Disk.Size) + '. Experimental support: not yet tried on a real Clonezilla image.') }
        # a gzip / xz / zstd image as the From image: the disk inside is shown, the file is unpacked by the job
        if ($Disk.PackedFormat -and -not $Disk.IsImageTarget) { $lines += ('Compressed file of ' + (Format-EfSize ([double](Get-Item -LiteralPath ([string]$Disk.ImageFile)).Length)) + '; the disk inside is ' + (Format-EfSize $Disk.Size) + '.') }
    } elseif (-not $off) {
        $np = @($Disk.Partitions).Count
        if ($Disk.TableNote) { $lines += $Disk.TableNote }
        elseif (-not $IsOld -and $script:Ef.Step -eq 'done' -and $Chosen) {
            # 1511: read again when the copy was done, so the card shows the copy, not the empty disk it was
            $lines += $(if ($np) { 'It now holds the copy: ' + $(if ($np -eq 1) { '1 partition.' } else { [string]$np + ' partitions.' }) } else { 'Its partitions could not be read yet. Press Pick other disks, then Look again.' })
        }
        elseif (-not $IsOld -and $np) { $lines += $(if ($np -eq 1) { 'It holds 1 partition now; the copy replaces it.' } else { 'It holds ' + $np + ' partitions now; the copy replaces them.' }) }
    }
    # 1426A: the From disk is only read, so another tool on it is a warning (the To disk is refused: Get-EfNewChoices);
    # 1509: a wipe on it is said in red, with what it means for the copy
    $danger = @()
    if ($IsOld -and -not $Disk.ImageFile -and $script:Ef.Step -eq 'pick') { $iu = Get-EfInUseInfo $Disk; if ($iu.Text) { if ($iu.Wipe) { $danger += $iu.Text } else { $warn += $iu.Text } } }
    # 138B 1457A, NIST DI-RM-05: the From disk's hidden space, as Viper reads it, on the From card (only the chosen one is asked)
    if ($IsOld -and $Chosen -and -not $Disk.ImageFile -and -not $off -and $script:Ef.Step -eq 'pick') {
        foreach ($hl in @(Get-EffigiHiddenLines (Get-EfHidden $Disk) $false)) { if ($hl.Kind -eq 'warn') { $warn += $hl.Text } else { $lines += $hl.Text } }
    }
    # 1502: on the To side (it is erased) the Windows on the disk and its computer name
    $winLine = ''; if (-not $IsOld -and -not $Disk.ImageFile -and $script:Ef.WinLines.ContainsKey([int]$Disk.Number)) { $winLine = [string]$script:Ef.WinLines[[int]$Disk.Number] }
    $c = New-IanitorDiskCard -Disk $Disk -Width $W -Title $title -Badge $badge -KindLine $kindLine -NoIdLine:$noId -Lines $lines -Warn $warn -Danger $danger `
        -WindowsLine $winLine -Why $Why -Accent $accent -Chosen:$Chosen -Live:$Live -OnClick { param($t) Select-EfPick $t } -Data @{ IsOld = $IsOld } `
        -StripPaint { param($ctl, $g, $t) Invoke-EfCopyStrip $ctl $g $t }
    if ($IsOld -and $Chosen) { $script:OldBar = $c.Tag.Strip }
    return $c
}

function New-EfSmallCard {
    # a volume (To image file) or an image (From image file) as a card, in the pick cards' style: a badge, a title,
    # dim lines; a click picks it (Select-EfPick dispatches on Tag.Kind)
    param([hashtable]$Tag, [string]$Badge, [string]$Title, [string[]]$Lines, [bool]$IsOld, [bool]$Chosen, [int]$W)
    $accent = Get-EfAccent $IsOld
    $Tag.Chosen = $Chosen; $Tag.Accent = $accent; $Tag.IsOld = $IsOld
    $c = New-Object System.Windows.Forms.Panel; $c.Width = $W; $c.Tag = $Tag
    $c.BackColor = $(if ($Chosen) { Get-IanitorChosenBack $accent } else { $IanitorTheme.SlateRise })
    $c.Add_Paint({
        param($s, $e)
        $t = $s.Tag
        Invoke-IanitorChosenEdge $e.Graphics $s $(if ($t.Chosen) { $t.Accent } else { $IanitorTheme.Line }) ([bool]$t.Chosen)   # the shared chosen look
    })
    $pic = New-Object System.Windows.Forms.Panel; $pic.Size = New-Object System.Drawing.Size(52, 22); $pic.Location = New-Object System.Drawing.Point(14, 8)
    $pic.BackColor = [System.Drawing.Color]::Transparent; $pic.Tag = @{ Badge = $Badge; Color = $accent }
    $pic.Add_Paint({ param($s, $e) Invoke-IanitorDiskBadge -G $e.Graphics -Text $s.Tag.Badge -X 1 -Y 1 -W 50 -H 20 -Color $s.Tag.Color })
    $c.Controls.Add($pic)
    $tl = New-IanitorLabel -Text $Title -Heading; $tl.AutoSize = $true; $tl.MaximumSize = New-Object System.Drawing.Size(($W - 90), 0); $tl.Location = New-Object System.Drawing.Point(74, 8)
    $c.Controls.Add($tl)
    $y = [Math]::Max(34, $tl.Bottom + 2)
    $il = New-IanitorLabel -Text ($Lines -join "`r`n") -Dim; $il.AutoSize = $true; $il.MaximumSize = New-Object System.Drawing.Size(($W - 88), 0); $il.Location = New-Object System.Drawing.Point(74, $y)
    $c.Controls.Add($il); $c.Height = $il.Bottom + 10
    $c.Cursor = [System.Windows.Forms.Cursors]::Hand
    $pick = { param($s, $e) $script:PendingPick = $script:CardTags[[int]$s.Name]; [void]$script:Form.BeginInvoke([System.Windows.Forms.MethodInvoker] { Select-EfPick $script:PendingPick }) }
    [void]$script:CardTags.Add($Tag); $n = [string]($script:CardTags.Count - 1)
    foreach ($x in @($c) + @($c.Controls)) { $x.Name = $n; $x.Cursor = [System.Windows.Forms.Cursors]::Hand; $x.Add_Click($pick) }
    return $c
}

function Add-EfImageFileBox($List, [int]$Y, [int]$W) {
    # under the chosen volume: the file's path (proposed, can be changed: 1351B), its kind (1357A) and the room it takes
    $lab = New-IanitorLabel -Text 'Image file (you can change the folder and the name):' -Dim; $lab.AutoSize = $true; $lab.Location = New-Object System.Drawing.Point(4, $Y); $List.Controls.Add($lab)
    $Y = $lab.Bottom + 3
    $tb = New-Object System.Windows.Forms.TextBox; $tb.Width = $W - 8; $tb.Location = New-Object System.Drawing.Point(4, $Y)
    $tb.BackColor = $IanitorTheme.SlateDark; $tb.ForeColor = $IanitorTheme.Text; $tb.Font = $IanitorTheme.UiFont; $tb.BorderStyle = 'FixedSingle'
    $tb.Text = [string]$script:Ef.ToPath
    $tb.Add_TextChanged({ param($s, $e) if ($s.Focused) { Set-EfImagePath $s.Text } })
    $tb.Add_Leave({ param($s, $e) $v = Get-EffigiVolumeOf -Path $script:Ef.ToPath -Volumes $script:Ef.Volumes; if ($v -and (-not $script:Ef.ToVol -or $v.Letter -ne $script:Ef.ToVol.Letter)) { $script:Ef.ToVol = $v; [void]$script:Form.BeginInvoke([System.Windows.Forms.MethodInvoker] { Show-EfAll }) } })
    $List.Controls.Add($tb); $Y = $tb.Bottom + 6
    # the six formats (1360A), each with what it opens in; from a disk only .vhdx and .img can be picked (1361A)
    $x = 4; $allowed = @(Get-EfFormats); $cv = Test-EfConvert
    $shown = @($(if ($cv -or ($script:Ef.Old -and -not $script:Ef.Old.ImageFile)) { $script:EfFormats } else { @('vhdx', 'img') }) + $script:EfEwf + $script:EfPackedTo)
    # 2537A: after vmdk and vhd, the two special results ("esxi" = a VMDK for ESXi, "azure" = a fixed VHD for Azure), a convert only;
    # entries are 'format' or 'format|variant'
    if ($cv) { $shown = @($shown | ForEach-Object { $_; if ($_ -eq 'vmdk') { 'vmdk|esxi' }; if ($_ -eq 'vhd') { 'vhd|azure' } }) }
    foreach ($k in $shown) {
        $kp = ([string]$k).Split('|'); $kf = $kp[0]; $kv = $(if ($kp.Count -gt 1) { $kp[1] } else { '' })
        $txt = $(if ($kv -or $kf -eq 'hdd') { Get-EfVariantText $kv $kf } else { Get-EfFormatText $kf })
        $b = New-Object System.Windows.Forms.Button; $b.Text = $txt; $b.Tag = $k; $b.FlatStyle = 'Flat'; $b.Font = $IanitorTheme.UiFont
        $b.Size = New-Object System.Drawing.Size(([System.Windows.Forms.TextRenderer]::MeasureText($txt, $IanitorTheme.UiFont).Width + 18), 28)
        if ($x + $b.Width -gt $W -and $x -gt 4) { $x = 4; $Y += 34 }   # a narrow column: the next one goes under
        $b.Location = New-Object System.Drawing.Point($x, $Y); $x += $b.Width + 6
        $on = ($script:Ef.ToFormat -eq $kf -and [string](Get-EfToVariant) -eq $kv); $can = ($allowed -contains $kf)
        $b.BackColor = $(if ($on) { $script:EfTeal } else { $IanitorTheme.SlateRise }); $b.ForeColor = $(if ($on) { $IanitorTheme.Slate } elseif ($can) { $IanitorTheme.Text } else { $IanitorTheme.TextOff })
        $b.FlatAppearance.BorderColor = $IanitorTheme.Line; $b.FlatAppearance.MouseOverBackColor = $b.BackColor
        if ($can) { $b.Cursor = [System.Windows.Forms.Cursors]::Hand; $b.Add_Click({ param($s, $e) $tp = ([string]$s.Tag).Split('|'); Set-EfFormat $tp[0] $(if ($tp.Count -gt 1) { $tp[1] } else { '' }) }) } else { $b.Enabled = $false }
        $List.Controls.Add($b)
    }
    $Y += 34
    if (-not $cv -and $shown.Count -gt 4) {
        $hl = New-IanitorLabel -Text 'VHD, qcow2, vmdk and vdi: copy the disk into a .vhdx first, then convert that file (From and To both on Image file).' -Dim
        $hl.AutoSize = $true; $hl.MaximumSize = New-Object System.Drawing.Size(($W - 8), 0); $hl.Location = New-Object System.Drawing.Point(4, $Y); $List.Controls.Add($hl); $Y = $hl.Bottom + 6
    }
    $ew = ($script:Ef.ToFormat -in $script:EfEwf)
    if ($ew) {
        # 2539B: the two pickers an E01 has, and only an E01: compression, and the size of its parts
        foreach ($pk in @(@('Compression', 'Compression:', @(@('none', 'None'), @('fast', 'Fast'), @('best', 'Best'))), @('Segment', 'Parts of at most:', @($script:EfEwfSegments.Keys | ForEach-Object { , @([string]$_, [string]$_) })))) {
            $pl = New-IanitorLabel -Text $pk[1] -Dim; $pl.AutoSize = $true; $pl.Location = New-Object System.Drawing.Point(4, ($Y + 5)); $List.Controls.Add($pl)
            $x = [Math]::Max(118, $pl.Right + 6)
            foreach ($op in $pk[2]) {
                $b = New-Object System.Windows.Forms.Button; $b.Text = $op[1]; $b.Tag = @{ Name = $pk[0]; Value = $op[0] }; $b.FlatStyle = 'Flat'; $b.Font = $IanitorTheme.UiFont
                $b.Size = New-Object System.Drawing.Size(([System.Windows.Forms.TextRenderer]::MeasureText($op[1], $IanitorTheme.UiFont).Width + 18), 28)
                if ($x + $b.Width -gt $W -and $x -gt 118) { $x = 118; $Y += 34 }
                $b.Location = New-Object System.Drawing.Point($x, $Y); $x += $b.Width + 6
                $on = ([string]$script:Ef.Ewf[$pk[0]] -eq $op[0])
                $b.BackColor = $(if ($on) { $script:EfTeal } else { $IanitorTheme.SlateRise }); $b.ForeColor = $(if ($on) { $IanitorTheme.Slate } else { $IanitorTheme.Text })
                $b.FlatAppearance.BorderColor = $IanitorTheme.Line; $b.FlatAppearance.MouseOverBackColor = $b.BackColor; $b.Cursor = [System.Windows.Forms.Cursors]::Hand
                $b.Add_Click({ param($s, $e) Set-EfEwfOpt ([string]$s.Tag.Name) ([string]$s.Tag.Value) })
                $List.Controls.Add($b)
            }
            $Y += 34
        }
        if ($script:Ef.ToFormat -eq 'ex01') {
            $xl = New-IanitorLabel -Text 'Ex01 is experimental: the program that writes it (libewf) calls its Ex01 writing work in progress. Use E01 unless Ex01 is asked for.' -Dim
            $xl.ForeColor = $IanitorTheme.Warn; $xl.AutoSize = $true; $xl.MaximumSize = New-Object System.Drawing.Size(($W - 8), 0); $xl.Location = New-Object System.Drawing.Point(4, $Y); $List.Controls.Add($xl); $Y = $xl.Bottom + 6
        }
    }
    $pkt = ($script:Ef.ToFormat -in $script:EfPackedTo)
    if ($pkt) {
        # 2541A: a .zst result's one picker, its level (zstd 1, 3 and 19; all cores)
        $pl = New-IanitorLabel -Text 'Compression:' -Dim; $pl.AutoSize = $true; $pl.Location = New-Object System.Drawing.Point(4, ($Y + 5)); $List.Controls.Add($pl)
        $x = [Math]::Max(118, $pl.Right + 6)
        foreach ($op in @(@('fast', 'Fast'), @('normal', 'Normal'), @('best', 'Smallest (slow)'))) {
            $b = New-Object System.Windows.Forms.Button; $b.Text = $op[1]; $b.Tag = [string]$op[0]; $b.FlatStyle = 'Flat'; $b.Font = $IanitorTheme.UiFont
            $b.Size = New-Object System.Drawing.Size(([System.Windows.Forms.TextRenderer]::MeasureText($op[1], $IanitorTheme.UiFont).Width + 18), 28)
            if ($x + $b.Width -gt $W -and $x -gt 118) { $x = 118; $Y += 34 }
            $b.Location = New-Object System.Drawing.Point($x, $Y); $x += $b.Width + 6
            $on = ([string]$script:Ef.Pack.Level -eq $op[0])
            $b.BackColor = $(if ($on) { $script:EfTeal } else { $IanitorTheme.SlateRise }); $b.ForeColor = $(if ($on) { $IanitorTheme.Slate } else { $IanitorTheme.Text })
            $b.FlatAppearance.BorderColor = $IanitorTheme.Line; $b.FlatAppearance.MouseOverBackColor = $b.BackColor; $b.Cursor = [System.Windows.Forms.Cursors]::Hand
            $b.Add_Click({ param($s, $e) Set-EfPackLevel ([string]$s.Tag) })
            $List.Controls.Add($b)
        }
        $Y += 34
    }
    $nd = $script:Ef.ToNeed
    $txt = $(if ($nd -and ($ew -or $pkt)) { 'Needs up to ' + (Format-EfSize $nd.Bytes) + ' on ' + (Get-EfVolumeName $script:Ef.ToVol) + ' (' + (Format-EfSize $script:Ef.ToVol.Free) + ' free): ' + $(if ([long]$nd.Work -gt 0) { 'the raw working copy (' + (Format-EfSize $nd.Work) + ') and the ' + (Get-EfExt $script:Ef.ToFormat) + ' made from it. The working copy is deleted once the ' + (Get-EfExt $script:Ef.ToFormat) + ' is checked.' } else { 'the ' + (Get-EfExt $script:Ef.ToFormat) + ' itself. With compression it usually takes less.' }) }
             elseif ($nd -and $cv) { 'Needs about ' + (Format-EfSize $nd.Bytes) + ' on ' + (Get-EfVolumeName $script:Ef.ToVol) + ' (' + (Format-EfSize $script:Ef.ToVol.Free) + ' free)' + $(if ($nd.Exact) { '.' } else { ': the data in the source and room for the format''s own tables.' }) }
             elseif ($nd) { 'Needs about ' + (Format-EfSize $nd.Bytes) + ' on ' + (Get-EfVolumeName $script:Ef.ToVol) + ' (' + (Format-EfSize $script:Ef.ToVol.Free) + ' free). The copy checks it again once it has read what is used.' } else { 'Pick the From disk first: the room the image needs is then shown here.' })
    $nl = New-IanitorLabel -Text $txt -Dim; $nl.AutoSize = $true; $nl.MaximumSize = New-Object System.Drawing.Size(($W - 8), 0); $nl.Location = New-Object System.Drawing.Point(4, $Y)
    $List.Controls.Add($nl)
    return ($nl.Bottom + 8)
}

function Invoke-EfArrowPaint($Ctl, $G) {
    # one thick arrow pointing from the From column to the To column, amber fading into teal, with "copies to" under it
    $G.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $w = [single]$Ctl.Width; if ($w -lt 30) { return }
    $cy = [single]([Math]::Min(([Math]::Max(60, $Ctl.Height / 2)), 150))
    $x0 = [single]6; $x1 = [single]($w - 6); $hl = [single]([Math]::Min(26, $w * 0.45)); $sh = [single]9; $hh = [single]22
    $pts = [System.Drawing.PointF[]]@(
        (New-Object System.Drawing.PointF($x0, ($cy - $sh))), (New-Object System.Drawing.PointF(($x1 - $hl), ($cy - $sh))),
        (New-Object System.Drawing.PointF(($x1 - $hl), ($cy - $hh))), (New-Object System.Drawing.PointF($x1, $cy)),
        (New-Object System.Drawing.PointF(($x1 - $hl), ($cy + $hh))), (New-Object System.Drawing.PointF(($x1 - $hl), ($cy + $sh))),
        (New-Object System.Drawing.PointF($x0, ($cy + $sh))))
    # amber: it is the From disk's data that moves (Erlend 4 Dec)
    $b = New-Object System.Drawing.SolidBrush($IanitorTheme.Amber)
    $G.FillPolygon($b, $pts); $b.Dispose()
    $f = New-Object System.Drawing.Font('Segoe UI', 8.5); $tb = New-Object System.Drawing.SolidBrush($IanitorTheme.TextDim)
    $sf = New-Object System.Drawing.StringFormat; $sf.Alignment = [System.Drawing.StringAlignment]::Center
    $G.DrawString($(if (Test-EfConvert) { 'converts to' } else { 'copies to' }), $f, $tb, (New-Object System.Drawing.RectangleF(0, ($cy + $hh + 4), $w, 20)), $sf)
    $f.Dispose(); $tb.Dispose(); $sf.Dispose()
}

function Select-EfPick($T) {
    if (-not $T -or $script:Ef.Step -ne 'pick') { return }
    if ($T.Kind -eq 'volume') { Select-EfVolume $T.Vol; return }
    if ($T.Kind -eq 'image') { Select-EfImage ([string]$T.Path); return }
    if ($T.Kind -eq 'other') { Open-EfOtherImage; return }
    if ($script:Ef.NoteBad) { $script:Ef.Note = '' }   # a "choose again" line is answered by choosing
    if ($T.IsOld) {
        $keep = $(if ($script:Ef.New -and $script:Ef.New.Number -ne $T.Disk.Number) { $script:Ef.New.Number } else { -1 })
        $script:Ef.Old = $T.Disk
        Set-EfChoices $keep
    } else {
        $script:Ef.New = $T.Disk
        Update-EfResume
    }
    Show-EfAll
}

function Update-EfLists {
    # both columns rebuilt from the disks (on a pick, a step change or a resize; never on a timer tick). While picking,
    # every disk shows; from the confirm step on, only the two chosen ones, so the copy's bar is easy to follow.
    $script:OldBar = $null; $script:CardTags = New-Object System.Collections.ArrayList
    $live = ($script:Ef.Step -eq 'pick')
    # the arrow and its gap only from the confirm step on, when just the two chosen disks show (Erlend 4 Dec)
    $gap = $(if ($live) { 14 } else { 76 })
    $w = $script:Page.Root.ClientSize.Width - 36; $cw = [int](($w - $gap) / 2)
    $x0 = 18; $x1 = 18 + $cw + $gap; $top = 80
    $script:FromHead.Location = New-Object System.Drawing.Point($x0, $top); $script:FromHead.Width = $cw
    $script:ToHead.Location = New-Object System.Drawing.Point($x1, $top); $script:ToHead.Width = $cw
    Update-EfHead $script:FromHead $true; Update-EfHead $script:ToHead $false
    $bottom = $top + 32
    foreach ($col in @(@($script:FromList, $true, $x0), @($script:ToList, $false, $x1))) {
        $list = $col[0]; $isOld = $col[1]
        $list.SuspendLayout()
        while ($list.Controls.Count) { $k = $list.Controls[0]; $list.Controls.Remove($k); $k.Dispose() }
        $imgLive = ($live -and $(if ($isOld) { $script:Ef.FromMode -eq 'image' } else { $script:Ef.ToMode -eq 'image' }))
        if ($imgLive) { $y = Add-EfImageColumn -List $list -IsOld $isOld -W $cw } else {
        $items = @()
        if ($isOld) {
            # 1501: while folded on a disk that is not the one the sender meant, its card is greyed with that reason
            $hc = $(if ($script:Ef.FromFolded -and $script:Ef.Hand -and $script:Ef.Hand.State -eq 'changed') { [int]$script:Ef.Hand.Asked } else { -1 })
            if ($live) { foreach ($d in $script:Ef.Disks) { $items += @{ Disk = $d; Why = $(if ([int]$d.Number -eq $hc) { [string]$script:Ef.Hand.Why } else { [string](@(Test-EffigiOldDisk $d) + @(''))[0] }) } } }
            elseif ($script:Ef.Old) { $items += @{ Disk = $script:Ef.Old; Why = '' } }
        } else {
            if ($live) { foreach ($ch in $script:NewChoices) { $items += @{ Disk = $ch.Disk; Why = [string]$ch.Why } } }
            elseif ($script:Ef.New) { $items += @{ Disk = $script:Ef.New; Why = '' } }
        }
        # 1421A: the shared list (IanitorDiskCard.ps1): usable disks as cards, the others in one dim list under the
        # column, one reason each (Erlend 4 Dec, A). 1425A: opened with -OldDisk, the From column shows only that disk
        # and "Change disk..." until it is pressed.
        $hasOff = [bool]@($items | Where-Object { $_.Why }).Count
        # 1509: every To disk busy: say that waiting will do, and which disks
        $busy = @($items | Where-Object { [string]$_.Why -like 'In use:*' } | ForEach-Object { [int]$_.Disk.Number })
        $busyMsg = $(if ($busy.Count -eq 1) { 'disk ' + $busy[0] + ' is in use' } elseif ($busy.Count) { 'disks ' + ((@($busy[0..($busy.Count - 2)]) -join ', ') + ' and ' + $busy[-1]) + ' are in use' } else { '' })
        $msg = $(if ($isOld -and -not $hasOff) { 'No disk found. Plug one in and press Look again.' } elseif ($isOld) { 'No disk can be copied from.' } elseif ($busyMsg) { 'No disk is free to copy to now: ' + $busyMsg + ' (see below). Wait, or plug in another disk and press Look again.' } elseif ($script:Ef.Disks.Count -le 1) { 'Only one disk was found. Plug in the disk to copy to, then press Look again.' } else { 'No disk left to copy to. Plug one in and press Look again.' })
        # 1425A 1500: folded on the disk asked for, also when it is refused (its greyed card, the reason, "Change
        # disk..."); the hand-off's line on top while folded, or while nothing could be chosen
        $h = $script:Ef.Hand
        $fold = ($isOld -and $live -and $script:Ef.FromMode -eq 'disk' -and $script:Ef.FromFolded -and $h -and $h.Fold)
        $foldN = $(if ($fold) { [int]$h.Asked } elseif ($script:Ef.Old) { [int]$script:Ef.Old.Number } else { -1 })
        $hLine = ''; $hBad = $false
        if ($isOld -and $live -and $script:Ef.FromMode -eq 'disk' -and $h -and $h.Line -and ($fold -or ($h.Bad -and -not $script:Ef.Old))) { $hLine = [string]$h.Line; $hBad = [bool]$h.Bad }
        $script:EfColOld = $isOld; $script:EfColW = $cw; $script:EfColLive = $live
        $y = Add-IanitorDiskList -List $list -Width $cw -Items $items -Empty $msg -Folded:$fold -ChosenNumber $foldN -Line $hLine -LineBad:$hBad `
            -OnUnfold { $script:Ef.FromFolded = $false; Show-EfAll } `
            -NewCard {
                param($it)
                $d = $it.Disk; $o = $script:EfColOld
                $chosen = $(if ($o) { [bool]($script:Ef.Old -and $script:Ef.Old.Number -eq $d.Number) } else { [bool]($script:Ef.New -and $script:Ef.New.Number -eq $d.Number) })
                New-EfPickCard -Disk $d -IsOld $o -Why $it.Why -Chosen $chosen -W $script:EfColW -Live $script:EfColLive
            }
        }   # end of the disk cards
        $list.Location = New-Object System.Drawing.Point($col[2], ($top + 32)); $list.Size = New-Object System.Drawing.Size($cw, [Math]::Max(1, $y))
        $list.ResumeLayout()
        $bottom = [Math]::Max($bottom, $top + 32 + $y)
    }
    $script:Arrow.Location = New-Object System.Drawing.Point(($x0 + $cw + 4), $top); $script:Arrow.Size = New-Object System.Drawing.Size(($gap - 8), [Math]::Max(80, $bottom - $top))
    $script:Arrow.Visible = (-not $live); $script:Arrow.Invalidate()
    $script:Band.Location = New-Object System.Drawing.Point(18, ($bottom + 6))
}

function Add-EfImageColumn($List, [bool]$IsOld, [int]$W) {
    # a column switched to Image file, while picking. From: the images found (1356A) and "Other file ...". To: the
    # volumes, the chosen one's file box (1351B, 1357A); volumes that cannot be used in one dim list, one reason each.
    $y = 0
    $add = { param($ctl) $ctl.Location = New-Object System.Drawing.Point(0, $y); $List.Controls.Add($ctl); $y += $ctl.Height + 8 }
    if ($IsOld) {
        $off = @()
        foreach ($im in $script:Ef.Images) {
            if ($im.Why) { $off += $im; continue }
            $chosen = [bool]($script:Ef.Old -and $script:Ef.Old.ImageFile -and ([string]$script:Ef.Old.ImageFile).ToLowerInvariant() -eq ([string]$im.Path).ToLowerInvariant())
            $lines = @((Get-EfVolumeName $im.Volume) + ', a disk of ' + (Format-EfSize $im.DiskSize) + ', the file takes ' + (Format-EfSize $im.FileSize))
            . $add (New-EfSmallCard -Tag @{ Kind = 'image'; Path = $im.Path } -Badge $(if ($im.Format -eq 'img') { 'IMG' } elseif ($im.Format -eq 'clonezilla') { 'CZ' } else { ([string]$im.Format).ToUpper() }) -Title $im.Name -Lines $lines -IsOld $true -Chosen $chosen -W $W)
        }
        if ($script:Ef.Old -and $script:Ef.Old.ImageFile -and -not @($script:Ef.Images | Where-Object { ([string]$_.Path).ToLowerInvariant() -eq ([string]$script:Ef.Old.ImageFile).ToLowerInvariant() }).Count) {
            # picked with Other file: it shows too
            . $add (New-EfSmallCard -Tag @{ Kind = 'image'; Path = $script:Ef.Old.ImageFile } -Badge $(if ($script:Ef.Old.ImageFormat -eq 'img') { 'IMG' } elseif ($script:Ef.Old.CzFormat) { 'CZ' } else { ([string]$script:Ef.Old.ImageFormat).ToUpper() }) -Title $(if ($script:Ef.Old.CzFormat) { [string]$script:Ef.Old.Model } else { [IO.Path]::GetFileNameWithoutExtension([string]$script:Ef.Old.ImageFile) }) -Lines @(('In ' + (Split-Path -Parent ([string]$script:Ef.Old.ImageFile)) + ', a disk of ' + (Format-EfSize $script:Ef.Old.Size))) -IsOld $true -Chosen $true -W $W)
        }
        if (-not @($script:Ef.Images).Count -and -not $script:Ef.Old) {
            $l = New-IanitorLabel -Text ('No image found in \' + $script:EfImageDir + '\ on any volume. Press Other file to pick one somewhere else.') -Dim
            $l.AutoSize = $true; $l.MaximumSize = New-Object System.Drawing.Size($W, 0); . $add $l
        }
        $ob = New-EfButton 'Other file ...' 'folder'; $ob.Add_Click({ Open-EfOtherImage }); . $add $ob
        $cb = New-EfButton 'Clonezilla folder ...' 'folder'; $cb.Add_Click({ Open-EfClonezillaFolder }); . $add $cb   # 2543A
        if ($off.Count) {
            $l = New-IanitorLabel -Text ('Cannot be used:' + "`r`n" + ((@($off | ForEach-Object { $_.Name + ': ' + $_.Why })) -join "`r`n")) -Dim
            $l.AutoSize = $true; $l.MaximumSize = New-Object System.Drawing.Size(($W - 8), 0); . $add $l
        }
        return $y
    }
    $off = @()
    foreach ($v in $script:Ef.Volumes) {
        $why = Get-EfVolWhy $v
        $chosen = [bool]($script:Ef.ToVol -and $script:Ef.ToVol.Letter -eq $v.Letter)
        if ($why -and -not $chosen) { $off += , @($v, $why); continue }
        $lines = @((Format-EfSize $v.Free) + ' free of ' + (Format-EfSize $v.Size) + $(if ($v.IsStick) { ', on the IanitorPE stick' } else { '' }))
        if ($chosen -and $why) { $lines += $why }
        . $add (New-EfSmallCard -Tag @{ Kind = 'volume'; Vol = $v } -Badge ([string]$v.FileSystem) -Title (Get-EfVolumeName $v) -Lines $lines -IsOld $false -Chosen $chosen -W $W)
        if ($chosen) { $y = Add-EfImageFileBox $List $y $W }
    }
    if (-not @($script:Ef.Volumes).Count) {
        $l = New-IanitorLabel -Text 'No volume with a drive letter was found. Plug in a disk with room for the image, then press Look again.' -Dim
        $l.AutoSize = $true; $l.MaximumSize = New-Object System.Drawing.Size($W, 0); . $add $l
    }
    if ($off.Count) {
        $l = New-IanitorLabel -Text ('Cannot be used:' + "`r`n" + ((@($off | ForEach-Object { (Get-EfVolumeName $_[0]) + ': ' + $_[1] })) -join "`r`n")) -Dim
        $l.AutoSize = $true; $l.MaximumSize = New-Object System.Drawing.Size(($W - 8), 0); . $add $l
    }
    return $y
}

function Update-EfTopLayout { Update-EfLists }

function Update-EfTop {
    Update-EfLists
    $script:Again.Enabled = ($script:Ef.Step -eq 'pick')
}

# ---------------------------------------------------------------------------
# The band (one card below the disks; rebuilt when the step changes, never on a timer tick)
# ---------------------------------------------------------------------------

function Get-EfPlanPreview {
    # what will be copied, from the partition table alone (the old disk is not read before Go; the used space is read
    # once when the copy starts, 513B): 527A order
    $o = $script:Ef.Old; $n = $script:Ef.New
    $rows = @()
    # 1455A: one area, the whole disk
    if (Test-EfEveryByte) { return @('1. The whole disk, every byte, ' + (Format-EfSize $o.Size) + ': the partitions with their empty space, and everything between and after them, where TestDisk looks for lost partitions.') }
    $parts = @(@($o.Partitions) | Sort-Object Offset)
    if (-not $parts.Count) { return @('The From disk has no partition table that can be read: the whole disk is copied, ' + (Format-EfSize $o.Size) + '.') }
    $win = @($parts | Where-Object { $_.Kind -eq 'data' -and $_.IsNtfs } | Sort-Object Size -Descending)
    $order = @(); if ($win.Count) { $order += $win[0] }
    $order += @($parts | Where-Object { $_.Kind -eq 'efi' }); $order += @($parts | Where-Object { $_.Kind -eq 'recovery' })
    $order += @($parts | Where-Object { $order -notcontains $_ })
    $last = $parts[$parts.Count - 1]
    $moves = ($o.Style -eq 'GPT' -and $last.Kind -eq 'recovery' -and [long]$n.Size -gt [long]$o.Size -and $parts.Count -gt 1 -and -not $n.IsImageTarget)
    $i = 0
    foreach ($p in $order) {
        $i++
        $what = $(if ($o.MrFormat) { 'copied whole, from the VHDX made of the Macrium image' } elseif ($o.CzFormat) { 'copied whole, from the disk rebuilt out of the Clonezilla image' } elseif ($o.QemuFormat) { 'copied whole, read from the ' + $o.QemuFormat + ' file by qemu-img' } elseif ($o.EwfFormat) { $(if ($p.Fs) { $p.Fs + ': ' } else { '' }) + 'copied whole, from the unpacked ' + (Get-EfExt $o.EwfFormat) } elseif ($o.PackedFormat) { 'copied whole, from the unpacked ' + ([string]$o.PackedFormat) + ' file' } elseif ($p.IsNtfs -and $o.WholeOnly) { 'NTFS in a .img file: copied whole' } elseif ($p.IsNtfs) { 'NTFS: only the used space' } elseif ($p.Kind -eq 'msr') { 'copied whole' } elseif ($p.Fs) { $p.Fs + ': copied whole' } else { 'copied whole' })
        if ($moves -and $p.Index -eq $last.Index) { $what += ', to the end of the To disk' }
        $rows += ([string]$i + '. ' + (Get-EfPartLabel $p) + ', ' + (Format-EfSize $p.Size) + ': ' + $what)
    }
    return $rows
}

function Get-EfEwfRows {
    # what happens when an E01 / Ex01 is read or made, in plain words, for the pick band (dim info rows)
    $o = $script:Ef.Old; $rows = @()
    if ($o -and $o.EwfFormat) { $rows += ('The ' + (Get-EfExt $o.EwfFormat) + ' is first unpacked into a raw working file of ' + (Format-EfSize $o.Size) + ' (beside it, beside the result, or on the stick: wherever there is room) and checked against the MD5 stored inside it. The working file is deleted when the job has ended; the ' + (Get-EfExt $o.EwfFormat) + ' itself is only read.') }
    if ($o -and $o.MrFormat) { $rows += ('The Macrium image is first made into a VHDX file by Macrium''s own converter (about ' + (Format-EfSize ([double]$o.MrNeed)) + ' for this image: an estimate, the VHDX only takes what is written, up to ' + (Format-EfSize $o.Size) + '), in a folder of its own beside the image, beside the result, or on the stick: wherever there is room. That needs administrator rights (IanitorPE has them). The VHDX is deleted when the job has ended; the Macrium files themselves are only read. Experimental support: Effigi has only read Macrium''s own demo image so far.') }
    if ($o -and $o.CzFormat) { $rows += ('The Clonezilla image is first rebuilt as a raw disk file of ' + (Format-EfSize $o.Size) + ' (beside the image folder, beside the result, or on the stick: wherever there is room), and every checksum in its partclone images is checked as it is read. The working file is deleted when the job has ended; the image folder itself is only read. Experimental support: Effigi has not yet read an image made by a real Clonezilla.') }
    if ($o -and $o.PackedFormat) { $rows += ('The ' + ([string]$o.PackedFormat) + ' file is first unpacked into a raw working file of ' + (Format-EfSize $o.Size) + ' (beside it, beside the result, or on the stick: wherever there is room), and its own checksums are checked as it is unpacked. The working file is deleted when the job has ended; the compressed file itself is only read.') }
    if ((Test-EfConvert) -and $script:Ef.ToMode -eq 'image') {
        # 2537A: a result Effigi has not tried on the program it is meant for says so
        $vt = Get-EfVariantText (Get-EfToVariant) (Get-EfToFormat)
        if ($vt) { $rows += ('Experimental: Effigi makes this file with qemu-img and reads it back, but has not tried it on ' + $(if ((Get-EfToVariant) -eq 'esxi') { 'ESXi' } elseif ((Get-EfToVariant) -eq 'azure') { 'Azure' } else { 'Parallels' }) + '.') }
    }
    if (Test-EfEwfTo) {
        $x = Get-EfExt (Get-EfToFormat)
        if (Test-EfEwfDirect) { $rows += ('The ' + $x + ' is packed straight from the source, then read back whole and checked. A text report is written beside it.') }
        else { $rows += ('The ' + $(if (Test-EfConvert) { 'convert' } else { 'copy' }) + ' goes into a raw working copy first. That is packed into the ' + $x + ', the ' + $x + ' is read back whole and checked, and only then is the working copy deleted. A text report is written beside the ' + $x + '.') }
        if (-not (Test-EfConvert) -and -not (Test-EfEveryByte)) { $rows += ('Only the used space is copied, so the ' + $x + ' holds zeros where the disk is empty and its hash is not the disk''s own. For an evidence copy, tick Copy every byte.') }
    }
    if ((Test-EfPackTo) -and (Get-EfToFormat) -eq 'clonezilla') {
        # 2550A-2553B: a Clonezilla image folder, written from a raw working copy
        if (Test-EfPackDirect) { $rows += 'The Clonezilla image folder is written straight from the source (a compressed source is unpacked into a raw working file first), then read back with Effigi''s own reader and every used block compared with the raw copy.' }
        else { $rows += ('The ' + $(if (Test-EfConvert) { 'convert' } else { 'copy' }) + ' goes into a raw working copy first. That is written into the Clonezilla image folder (one zstd-packed image per partition; NTFS partitions hold their used clusters only, every other file system is saved whole), the folder is read back and checked against the raw copy, and only then is the working copy deleted.') }
        $rows += 'Experimental support: the folder is built to the format Clonezilla restores, but a real Clonezilla has not yet restored one made by Effigi.'
        if (-not (Test-EfConvert) -and -not (Test-EfEveryByte)) { $rows += 'Only the used space is copied, so the image holds zeros where the disk is empty. For an evidence copy, tick Copy every byte.' }
    }
    elseif (Test-EfPackTo) {
        if (Test-EfPackDirect) { $rows += 'The zstd file is packed straight from the source (a compressed source is unpacked into a raw working file first), then read back whole and checked. A text report is written beside it.' }
        else { $rows += ('The ' + $(if (Test-EfConvert) { 'convert' } else { 'copy' }) + ' goes into a raw working copy first. That is packed into the zstd file, the zstd file is read back whole and checked, and only then is the working copy deleted. A text report is written beside the zstd file.') }
        if (-not (Test-EfConvert) -and -not (Test-EfEveryByte)) { $rows += 'Only the used space is copied, so the zstd file holds zeros where the disk is empty and its hash is not the disk''s own. For an evidence copy, tick Copy every byte.' }
    }
    return $rows
}

function Add-EfNotesBox($Band, [int]$W) {
    # 2530A: ONE box, "Notes for the report", on the confirm step before the serial code; never required. For an
    # every-byte copy (the one that gets a report) and for an E01 (the notes are stored inside it).
    # 2538A: an E01 result has four more boxes beside it (case number, evidence number, examiner, description), never
    # required; the examiner is the one typed last time (Read-EfExaminer). What is typed goes into the job as written.
    $ew = Test-EfEwfTo
    if (-not (Test-EfEveryByte) -and -not $ew) { return }
    $mk = {
        param([string]$Name, [string]$Text)
        $t = New-Object System.Windows.Forms.TextBox
        $t.BackColor = $IanitorTheme.SlateDark; $t.ForeColor = $IanitorTheme.Text; $t.Font = $IanitorTheme.UiFont; $t.BorderStyle = 'FixedSingle'
        $t.Name = $Name; $t.Text = $Text
        return $t
    }
    if (-not $ew) {
        $Band.Controls.Add((New-EfRow -Icon 'log' -Text 'Notes for the report (case number, who handed in the disk, anything the report needs to say). Not required.' -Bold -Width $W))
        $tb = & $mk 'NotesBox' ([string]$script:Ef.Notes)
        $tb.Multiline = $true; $tb.AcceptsReturn = $true; $tb.ScrollBars = 'Vertical'; $tb.Width = [Math]::Min(620, $W - 26); $tb.Height = 64
        $tb.Margin = New-Object System.Windows.Forms.Padding(26, 2, 0, 6)
        $tb.Add_TextChanged({ param($s, $e) $script:Ef.Notes = [string]$s.Text })
        $Band.Controls.Add($tb)
        return
    }
    Read-EfExaminer
    $x = Get-EfExt (Get-EfToFormat)
    $Band.Controls.Add((New-EfRow -Icon 'log' -Text ('Stored inside the ' + $x + ' and in its report. None of these is required.') -Bold -Width $W))
    $pw = [Math]::Min(900, $W - 26); $wide = ($pw -ge 600)
    $p = New-Object System.Windows.Forms.Panel; $p.BackColor = $IanitorTheme.SlateRise; $p.Margin = New-Object System.Windows.Forms.Padding(26, 2, 0, 6)
    $y = 0
    foreach ($f in @(@('Case', 'Case number'), @('Evidence', 'Evidence number'), @('Examiner', 'Examiner'), @('Description', 'Description'))) {
        $l = New-IanitorLabel -Text $f[1] -Dim; $l.AutoSize = $true; $l.Location = New-Object System.Drawing.Point(0, ($y + 3)); $p.Controls.Add($l)
        $t = & $mk ('Ewf' + $f[0]) ([string]$script:Ef.Ewf[$f[0]])
        $t.MaxLength = 200; $t.Tag = $f[0]; $t.Location = New-Object System.Drawing.Point(124, $y); $t.Width = $(if ($wide) { 220 } else { [Math]::Max(120, $pw - 126) })
        $t.Add_TextChanged({ param($s, $e) $script:Ef.Ewf[[string]$s.Tag] = [string]$s.Text })
        $p.Controls.Add($t); $y += 28
    }
    $nx = $(if ($wide) { 362 } else { 0 }); $ny = $(if ($wide) { 0 } else { $y + 4 })
    $nl = New-IanitorLabel -Text 'Notes' -Dim; $nl.AutoSize = $true; $nl.Location = New-Object System.Drawing.Point($nx, ($ny + 3)); $p.Controls.Add($nl)
    $tb = & $mk 'NotesBox' ([string]$script:Ef.Notes)
    $tb.Multiline = $true; $tb.AcceptsReturn = $true; $tb.ScrollBars = 'Vertical'; $tb.MaxLength = 1000
    $tb.Location = New-Object System.Drawing.Point(($nx + 52), $ny); $tb.Size = New-Object System.Drawing.Size(($pw - $nx - 54), $(if ($wide) { $y - 4 } else { 64 }))
    $tb.Add_TextChanged({ param($s, $e) $script:Ef.Notes = [string]$s.Text })
    $p.Controls.Add($tb)
    $p.Size = New-Object System.Drawing.Size($pw, $(if ($wide) { $y } else { $ny + 68 }))
    $Band.Controls.Add($p)
}

function Show-EfBand {
    $script:Live = $null
    $band = $script:Band
    $band.SuspendLayout()
    try {
        while ($band.Controls.Count) { $x = $band.Controls[0]; $band.Controls.Remove($x); $x.Dispose() }
        $o = $script:Ef.Old; $n = $script:Ef.New; $W = (Get-EfBandWidth) - 28
        $step = $script:Ef.Step
        switch ($step) {
            'pick' {
                $cv = Test-EfConvert
                $c = New-EfBand $(if ($cv) { 'What will be made' } else { 'What will be copied' }) 'copy'
                # 1455A: the every-byte tick, first in the band (it decides what the rows below say), for a disk or a
                # raw/VHD/VHDX image as the From side
                if (Test-EfEveryByteOffered) {
                    $cb = New-Object System.Windows.Forms.CheckBox
                    $cb.Text = 'Copy every byte (for TestDisk, or as evidence)'; $cb.AutoSize = $true; $cb.FlatStyle = 'Flat'
                    $cb.ForeColor = $IanitorTheme.Text; $cb.BackColor = $IanitorTheme.SlateRise; $cb.Font = $IanitorTheme.UiFontBold
                    $cb.Margin = New-Object System.Windows.Forms.Padding(0, 2, 0, 0); $cb.Checked = [bool]$script:Ef.EveryByte
                    $cb.Add_CheckedChanged({ param($s, $e) Set-EfEveryByte ([bool]$s.Checked) })
                    $c.Controls.Add($cb)
                    $room = $(if ($o) { ' The To ' + $(if ($script:Ef.ToMode -eq 'image') { 'image' } else { 'disk' }) + ' needs room for all ' + (Format-EfSize $o.Size) + '.' } else { '' })
                    $ebt = $(if ($script:Ef.EveryByte) { 'The whole disk is read, also its empty space, so TestDisk can look for lost partitions on the copy. The copy gets SHA-256 and MD5 hashes and a text report. Slower than a used-space copy.' + $room } else { 'Tick this to look for lost partitions on the copy with TestDisk, or to use the copy as evidence (hashes and a text report). A used-space copy leaves out the empty space, and lost partitions are found there.' })
                    $c.Controls.Add((New-EfRow -Icon 'info' -Text $ebt -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W))
                    if ($script:Ef.EveryByte) {
                        # 2528B: the second read, off unless asked for
                        $vb = New-Object System.Windows.Forms.CheckBox
                        $vb.Text = 'Afterwards, compare the copy with the From disk (reads the From disk a second time)'; $vb.AutoSize = $true; $vb.FlatStyle = 'Flat'
                        $vb.ForeColor = $IanitorTheme.Text; $vb.BackColor = $IanitorTheme.SlateRise; $vb.Font = $IanitorTheme.UiFont
                        $vb.Margin = New-Object System.Windows.Forms.Padding(26, 2, 0, 0); $vb.Checked = [bool]$script:Ef.Verify
                        $vb.Add_CheckedChanged({ param($s, $e) $script:Ef.Verify = [bool]$s.Checked })
                        $c.Controls.Add($vb)
                        $c.Controls.Add((New-EfRow -Icon 'info' -Text 'Runs only if every part of the disk could be read. A failing disk is never read twice.' -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W))
                    }
                }
                # 138B 1457A: hidden space on the From disk (HPA / DCO), with Viper's "Unhide it first" for an HPA
                if ($o -and -not $o.ImageFile -and -not $o.QemuFormat) {
                    $hid = Get-EfHidden $o
                    foreach ($hl in @(Get-EffigiHiddenLines $hid $false)) { $c.Controls.Add((New-EfRow -Icon $(if ($hl.Kind -eq 'warn') { 'warn' } elseif ($hl.Kind -eq 'ok') { 'ok' } else { 'info' }) -Text $hl.Text -Color $(if ($hl.Kind -eq 'warn') { $IanitorTheme.Warn } else { $IanitorTheme.TextDim }) -IconColor $(if ($hl.Kind -eq 'warn') { $IanitorTheme.Warn } elseif ($hl.Kind -eq 'ok') { $IanitorTheme.Good } else { $IanitorTheme.TextDim }) -Width $W)) }
                    if ($hid -and [uint64]$hid.Hpa -gt 0) {
                        $ub = New-EfButton 'Unhide it first' 'hidden'
                        $ub.Add_Click({ Invoke-EfUnhide })
                        $ubr = New-EfButtonRow; $ubr.Controls.Add($ub); $c.Controls.Add($ubr)
                    }
                }
                if ($cv -and $n -and -not @(Get-EfPairWhy).Count) {
                    # 1359A: a convert, in the same screen
                    $tf = Get-EfImageFormat $n.ImageFile
                    if ((Test-EfEwfDirect) -or (Test-EfPackDirect)) {
                        $c.Controls.Add((New-EfRow -Icon '' -Text ('1. ' + [IO.Path]::GetFileName([string]$o.ImageFile) + ' (' + ([string]$o.ImageFormat).ToUpper() + ', a disk of ' + (Format-EfSize $o.Size) + ') is packed into ' + [IO.Path]::GetFileName([string]$n.ImageFile) + ' (' + (Get-EfFormatText $tf) + ').') -Width $W))
                        $c.Controls.Add((New-EfRow -Icon '' -Text '2. The result is read back whole: every block against its checksum, and its hash against the hash of what went in.' -Width $W))
                    } else {
                        $c.Controls.Add((New-EfRow -Icon '' -Text ('1. qemu-img converts ' + [IO.Path]::GetFileName([string]$o.ImageFile) + ' (' + ([string]$o.ImageFormat).ToUpper() + ', a disk of ' + (Format-EfSize $o.Size) + ') into ' + $(if ($tf -in $script:EfEwf -or $tf -in $script:EfPackedTo) { 'a raw working copy' } else { [IO.Path]::GetFileName([string]$n.ImageFile) + ' (' + (Get-EfFormatText $tf) + ')' }) + '.') -Width $W))
                        $c.Controls.Add((New-EfRow -Icon '' -Text '2. The two files are compared, byte for byte: the result must hold the same disk as the source. This takes about as long as the convert.' -Width $W))
                        if ($tf -in $script:EfEwf -or $tf -in $script:EfPackedTo) { $c.Controls.Add((New-EfRow -Icon '' -Text ('3. The working copy is packed into ' + [IO.Path]::GetFileName([string]$n.ImageFile) + ' (' + (Get-EfFormatText $tf) + '), which is read back whole and checked.') -Width $W)) }
                    }
                    foreach ($er in @(Get-EfEwfRows)) { $c.Controls.Add((New-EfRow -Icon 'info' -Text $er -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W)) }
                    $c.Controls.Add((New-EfRow -Icon 'info' -Text 'The source file is only read and is kept. Nothing inside the disk is changed: the result keeps its disk IDs and partitions.' -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W))
                } elseif (-not $o -or -not $n) {
                    $left = $(if ($script:Ef.FromMode -eq 'image') { 'the image file to copy from on the left' } else { 'the From disk on the left' })
                    $right = $(if ($script:Ef.ToMode -eq 'image') { 'the volume for the image file on the right' } else { 'the To disk on the right' })
                    $c.Controls.Add((New-EfRow -Icon 'info' -Text ('Pick ' + $left + ' and ' + $right + '. Both stay on screen the whole time. Each column''s switch (Disk / Image file) copies into, or from, an image file instead of a disk.') -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W))
                } else {
                    $why = @(Get-EfPairWhy)
                    if ($why.Count) {
                        foreach ($y in $why) { $c.Controls.Add((New-EfRow -Icon 'bad' -Text $y -Color $IanitorTheme.Bad -Width $W)) }
                    } else {
                        foreach ($r in (Get-EfPlanPreview)) { $c.Controls.Add((New-EfRow -Icon '' -Text $r -Width $W)) }
                        # 1354A: an image is the From disk exactly; the other steps run when it is written to a disk
                        if ($o.QemuFormat) { $c.Controls.Add((New-EfRow -Icon 'info' -Text ('qemu-img writes each area of the ' + $o.QemuFormat + ' file onto the To disk, then each area is compared with the file. The whole of each partition is written, also its empty space.') -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W)) }
                        $after = $(if (Test-EfEveryByte) { 'Afterwards: nothing is changed on the copy. It keeps the From disk''s own disk IDs and partition table, byte for byte, and nothing is grown or moved.' + $(if ($n.IsImageTarget) { '' } else { ' The To disk stays hidden from Windows (offline), so Windows does not write to it; TestDisk reads it as it is.' }) + ' The areas that could not be read are listed.' } elseif ($n.IsImageTarget) { 'Afterwards: the image''s partition table is checked and any damaged files are listed. Nothing inside the image is changed: it keeps the From disk''s own disk IDs. A new disk ID, a bigger Windows partition and start files come when the image is written to a disk.' } else { 'Afterwards: a new disk ID (so Windows does not hide the copy), the Windows partition made bigger, start files written, and a list of any damaged files.' })
                        $c.Controls.Add((New-EfRow -Icon 'info' -Text $after -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W))
                        foreach ($er in @(Get-EfEwfRows)) { $c.Controls.Add((New-EfRow -Icon 'info' -Text $er -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W)) }
                        $rs = $script:Ef.Resume
                        if ($rs -and -not $script:Ef.Fresh) {
                            $when = $(if ($rs.Made) { $rs.Made.ToString('d MMM yyyy HH:mm', [System.Globalization.CultureInfo]::InvariantCulture) } else { 'an earlier date' })
                            if ($rs.Done) { $t = 'You copied these two disks before (started ' + $when + '): ' + (Format-EfSize $rs.Rescued) + ' copied, ' + (Format-EfSize $rs.Bad) + ' unreadable. The copy will now only finish the last steps. To copy everything again, press Start fresh. Its copy folder: ' + $rs.Folder }
                            else {
                                $whenAt = $(if ($rs.Made) { $rs.Made.ToString('d MMM yyyy', [System.Globalization.CultureInfo]::InvariantCulture) + ' at ' + $rs.Made.ToString('HH:mm', [System.Globalization.CultureInfo]::InvariantCulture) } else { 'an earlier date' })
                                $t = 'A copy of these two disks was started on ' + $whenAt + ' and is ' + $rs.Pct + '% done (' + (Format-EfSize $rs.Rescued) + ' copied, ' + (Format-EfSize $rs.Bad) + ' unreadable). It will go on from there. Not the same disks? Press Start fresh. Its copy folder: ' + $rs.Folder
                            }
                            $c.Controls.Add((New-EfRow -Icon 'warn' -Text $t -Color $IanitorTheme.Warn -Width $W))
                        } elseif ($rs -and $script:Ef.Fresh) {
                            $c.Controls.Add((New-EfRow -Icon 'fresh' -Text 'Starting fresh: a new folder is used. The old progress stays on the stick.' -Width $W))
                        }
                    }
                }
                $br = New-EfButtonRow
                $nx = New-EfButton 'Next: check and confirm' 'next' -Primary
                $nx.Enabled = ($o -and $n -and -not @(Get-EfPairWhy).Count)
                $nx.Add_Click({ $cc = Get-EfConfirmCode $script:Ef.New; $script:Ef.Code = $cc.Code; $script:Ef.CodeFromSerial = $cc.FromSerial; $script:Ef.Typed = ''; $script:Ef.Step = 'confirm'; Show-EfAll })
                $br.Controls.Add($nx)
                if ($script:Ef.Resume) {
                    if ($script:Ef.Fresh) { $b = New-EfButton 'Go on from the earlier copy' 'back'; $b.Add_Click({ $script:Ef.Fresh = $false; Show-EfAll }) }
                    else { $b = New-EfButton 'Start fresh' 'fresh'; $b.Add_Click({ $script:Ef.Fresh = $true; Show-EfAll }) }
                    $br.Controls.Add($b)
                }
                $c.Controls.Add($br)
                $band.Controls.Add($c)
            }
            'confirm' {
              if ($n.IsImageTarget) {
                # a new file erases nothing: no code to type (516A is for a disk that is overwritten); the countdown stays
                $cv = Test-EfConvert
                $c = New-EfBand $(if ($cv) { 'Confirm the convert' } else { 'Confirm the image file' }) 'key'
                $vol = Get-EffigiVolumeOf -Path $n.ImageFile -Volumes $script:Ef.Volumes
                $going = [bool]($script:Ef.Resume -and -not $script:Ef.Fresh)
                $t = $(if ($cv) { 'qemu-img makes ' + $n.ImageFile + $(if ($vol) { ' on ' + (Get-EfVolumeName $vol) } else { '' }) + $(if ($script:Ef.ToNeed) { ', about ' + (Format-EfSize $script:Ef.ToNeed.Bytes) } else { '' }) + ', and then compares it with the source. Nothing else on that volume is changed.' } elseif ($going) { 'The copy goes on in ' + $n.ImageFile + '.' } else { 'The image file ' + $n.ImageFile + ' will be made' + $(if ($vol) { ' on ' + (Get-EfVolumeName $vol) } else { '' }) + $(if ($script:Ef.ToNeed) { ', about ' + (Format-EfSize $script:Ef.ToNeed.Bytes) } else { '' }) + '. Nothing else on that volume is changed.' })
                if (Test-EfEwfTo) {
                    # an E01: what is made, by way of what, and the room for both (the worker checks it again)
                    $x = Get-EfExt (Get-EfToFormat); $wp = Get-EffigiEwfWorkingPath ([string]$n.ImageFile)
                    $room = $(if ($script:Ef.ToNeed) { ', up to ' + (Format-EfSize $script:Ef.ToNeed.Bytes) + $(if ([long]$script:Ef.ToNeed.Work -gt 0) { ' while the raw working copy is there too' } else { '' }) } else { '' })
                    $t = $(if ($going) { 'The copy goes on in the raw working copy ' + $wp + ', which is then packed into ' + $n.ImageFile + ' and checked.' } elseif (Test-EfEwfDirect) { 'The ' + $x + ' file ' + $n.ImageFile + ' will be made' + $(if ($vol) { ' on ' + (Get-EfVolumeName $vol) } else { '' }) + $room + ', then read back and checked. Nothing else on that volume is changed.' } else { 'The ' + $x + ' file ' + $n.ImageFile + ' will be made' + $(if ($vol) { ' on ' + (Get-EfVolumeName $vol) } else { '' }) + $room + ': first a raw working copy, which is packed into the ' + $x + ', checked and then deleted. Nothing else on that volume is changed.' })
                    $t += (' Compression: ' + [string]$script:Ef.Ewf.Compression + '; parts of at most: ' + $(if ([string]$script:Ef.Ewf.Segment -eq 'One file') { 'any size (one file)' } else { [string]$script:Ef.Ewf.Segment }) + '.')
                }
                if ((Test-EfPackTo) -and (Get-EfToFormat) -eq 'clonezilla') {
                    # a Clonezilla image folder: what is made, by way of what, and the room for both (the worker checks it again)
                    $wp = Get-EffigiPackWorkingPath ([string]$n.ImageFile)
                    $room = $(if ($script:Ef.ToNeed) { ', up to ' + (Format-EfSize $script:Ef.ToNeed.Bytes) + $(if ([long]$script:Ef.ToNeed.Work -gt 0) { ' while the raw working copy is there too' } else { '' }) } else { '' })
                    $t = $(if ($going) { 'The copy goes on in the raw working copy ' + $wp + ', which is then written into the Clonezilla image folder ' + $n.ImageFile + ' and checked.' } elseif (Test-EfPackDirect) { 'The Clonezilla image folder ' + $n.ImageFile + ' will be made' + $(if ($vol) { ' on ' + (Get-EfVolumeName $vol) } else { '' }) + $room + ', then read back and checked. Nothing else on that volume is changed.' } else { 'The Clonezilla image folder ' + $n.ImageFile + ' will be made' + $(if ($vol) { ' on ' + (Get-EfVolumeName $vol) } else { '' }) + $room + ': first a raw working copy, which is written into the folder, checked and then deleted. Nothing else on that volume is changed.' })
                    $t += (' Compression: ' + $(if ($script:Ef.Pack.Level -eq 'best') { 'smallest (slow)' } else { [string]$script:Ef.Pack.Level }) + '. Experimental support: not yet restored by a real Clonezilla.')
                }
                elseif (Test-EfPackTo) {
                    # a zstd file: what is made, by way of what, and the room for both (the worker checks it again)
                    $wp = Get-EffigiPackWorkingPath ([string]$n.ImageFile)
                    $room = $(if ($script:Ef.ToNeed) { ', up to ' + (Format-EfSize $script:Ef.ToNeed.Bytes) + $(if ([long]$script:Ef.ToNeed.Work -gt 0) { ' while the raw working copy is there too' } else { '' }) } else { '' })
                    $t = $(if ($going) { 'The copy goes on in the raw working copy ' + $wp + ', which is then packed into ' + $n.ImageFile + ' and checked.' } elseif (Test-EfPackDirect) { 'The zstd file ' + $n.ImageFile + ' will be made' + $(if ($vol) { ' on ' + (Get-EfVolumeName $vol) } else { '' }) + $room + ', then read back and checked. Nothing else on that volume is changed.' } else { 'The zstd file ' + $n.ImageFile + ' will be made' + $(if ($vol) { ' on ' + (Get-EfVolumeName $vol) } else { '' }) + $room + ': first a raw working copy, which is packed into the zstd file, checked and then deleted. Nothing else on that volume is changed.' })
                    $t += (' Compression: ' + $(if ($script:Ef.Pack.Level -eq 'best') { 'smallest (slow)' } else { [string]$script:Ef.Pack.Level }) + '.')
                }
                if (Test-EfEveryByte) { $t += ' Every byte of the From disk goes into it (for TestDisk), and nothing in it is changed afterwards.' }
                $c.Controls.Add((New-EfRow -Icon 'info' -Text ($t + ' ' + (Get-EfName $o).Substring(0, 1).ToUpper() + (Get-EfName $o).Substring(1) + ' itself is only read.') -Width $W))
                Add-EfNotesBox $c $W
                $br = New-EfButtonRow
                $go = New-EfButton $(if ($cv) { 'Convert' } elseif ($going) { 'Go on with the image' } elseif (Test-EfWorkTo) { 'Make the ' + (Get-EfExt (Get-EfToFormat)) } else { 'Make the image' }) 'go' -Primary
                $go.Add_Click({ $script:Ef.Count = 10; $script:Ef.Step = 'countdown'; Show-EfAll; $script:CountTimer.Start() })
                $bk = New-EfButton 'Back' 'back'; $bk.Add_Click({ $script:Ef.Step = 'pick'; Show-EfAll })
                $br.Controls.Add($go); $br.Controls.Add($bk); $c.Controls.Add($br)
                $band.Controls.Add($c)
                $script:FocusMe = $go
                break
              }
                $c = New-EfBand 'Confirm the To disk' 'key'
                $c.Controls.Add((New-EfRow -Icon 'warn' -Text ('Everything on disk ' + $n.Number + ' (' + $n.Model + ', ' + (Format-EfSize $n.Size) + ', ' + (Get-EfDiskId $n).Short + ') will be erased and overwritten with ' + $(if (Test-EfEveryByte) { 'every byte of ' } else { 'a copy of ' }) + (Get-EfName $o) + '. This cannot be undone. ' + (Get-EfName $o).Substring(0, 1).ToUpper() + (Get-EfName $o).Substring(1) + ' itself is not changed.') -Color $IanitorTheme.Warn -Width $W))
                Add-EfNotesBox $c $W
                $how = $(if ($script:Ef.CodeFromSerial) { 'Type the last 6 characters of the To disk''s serial number: ' } else { 'This disk has no usable serial number. Type this code: ' })
                $c.Controls.Add((New-EfRow -Icon 'key' -Text ($how + $script:Ef.Code) -Bold -Width $W))
                $br = New-EfButtonRow
                $tb = New-Object System.Windows.Forms.TextBox; $tb.Width = 140; $tb.CharacterCasing = 'Upper'; $tb.MaxLength = 6
                $tb.BackColor = $IanitorTheme.SlateDark; $tb.ForeColor = $IanitorTheme.Text; $tb.Font = $IanitorTheme.MonoFont; $tb.BorderStyle = 'FixedSingle'
                $tb.Margin = New-Object System.Windows.Forms.Padding(0, 7, 8, 4); $tb.Text = $script:Ef.Typed
                $go = New-EfButton 'Copy' 'go' -Primary; $go.Enabled = ($script:Ef.Typed -eq $script:Ef.Code)
                $tb.Tag = $go
                $tb.Add_TextChanged({ param($s, $e) $script:Ef.Typed = $s.Text; $s.Tag.Enabled = ($s.Text -eq $script:Ef.Code) })
                $go.Add_Click({ $script:Ef.Count = 10; $script:Ef.Step = 'countdown'; Show-EfAll; $script:CountTimer.Start() })
                $bk = New-EfButton 'Back' 'back'; $bk.Add_Click({ $script:Ef.Step = 'pick'; Show-EfAll })
                $br.Controls.Add($tb); $br.Controls.Add($go); $br.Controls.Add($bk)
                $c.Controls.Add($br)
                $band.Controls.Add($c)
                $script:FocusMe = $tb
            }
            'countdown' {
                $c = New-EfBand $(if (Test-EfConvert) { 'Starting the convert' } else { 'Starting the copy' }) 'clock'
                $row = New-EfRow -Icon 'clock' -Text ' ' -Bold -Width $W; $c.Controls.Add($row)
                $nm = Get-EfName $o
                $c.Controls.Add((New-EfRow -Icon '' -Text ($nm.Substring(0, 1).ToUpper() + $nm.Substring(1) + $(if ($n.IsImageTarget) { ' into ' } else { ' onto ' }) + (Get-EfName $n) + '. Press Stop if this is wrong; nothing has been written yet.') -Color $IanitorTheme.TextDim -Width $W))
                $script:Ef.CountWord = $(if (Test-EfConvert) { 'convert' } else { 'copy' })
                $br = New-EfButtonRow
                $st = New-EfButton 'Stop' 'stop' -IconColor $IanitorTheme.Bad -Height 40; $st.Add_Click({ $script:CountTimer.Stop(); $script:Ef.Step = 'pick'; Show-EfAll })
                $br.Controls.Add($st); $c.Controls.Add($br)
                $band.Controls.Add($c)
                $script:Live = @{ Count = $row }
                Update-EfLive
            }
            'copying' {
                $cv = Test-EfConvert
                $c = New-EfBand $(if ($cv) { 'Converting' } else { 'Copying' }) 'copy'
                $bw = [Math]::Min(620, $W - 26)
                $pb = New-Object System.Windows.Forms.Panel; $pb.Size = New-Object System.Drawing.Size($bw, 12); $pb.BackColor = $IanitorTheme.SlateDark
                $pb.Margin = New-Object System.Windows.Forms.Padding(26, 6, 0, 4); New-EfDoubleBuffered $pb
                $pb.Add_Paint({
                    param($s, $e)
                    $lv = $script:Live; if (-not $lv) { return }
                    $br = New-Object System.Drawing.SolidBrush($IanitorTheme.Amber)
                    if ($lv.Frac -lt 0) { $bl = [int]($s.Width / 5); $x = (($script:LiveTick * [int]($s.Width / 12)) % ($s.Width + $bl)) - $bl; $e.Graphics.FillRectangle($br, $x, 0, $bl, $s.Height) }
                    else { $e.Graphics.FillRectangle($br, 0, 0, [int]($s.Width * [Math]::Min(1.0, $lv.Frac)), $s.Height) }
                    $br.Dispose()
                })
                $c.Controls.Add($pb)
                $main = New-EfRow -Icon 'copy' -Text ' ' -Width $W; $c.Controls.Add($main)
                $amt = New-EfRow -Icon 'disk' -Text ' ' -Width $W; $c.Controls.Add($amt)
                $time = New-EfRow -Icon 'clock' -Text ' ' -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W; $c.Controls.Add($time)
                $hint = $(if ($cv) { 'qemu-img reads the source and writes the new file, then reads both to compare them. The source is not changed.' } elseif ((Test-EfEveryByte) -and -not $n.IsImageTarget) { 'The bar on the From side shows the copy: green copied, red unreadable, grey still to do. Every byte is read, so this takes longer than a used-space copy. The To disk is hidden from Windows (offline) now and stays so afterwards, so nothing writes to the copy TestDisk is to search.' } elseif ($n.IsImageTarget) { 'The bar on the From side shows the copy: green copied, red unreadable, grey still to do. The image file grows as the copy goes on.' } else { 'The bar on the From side shows the copy: green copied, red unreadable, grey still to do. While copying, the To disk is hidden from Windows (set offline). It comes back when the copy is finished.' })
                $c.Controls.Add((New-EfRow -Icon 'info' -Text $hint -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W))
                $br = New-EfButtonRow
                $st = New-EfButton $(if ($cv) { 'Stop (deletes the new file)' } else { 'Stop and keep what is copied' }) 'stop' -IconColor $IanitorTheme.Bad; $st.Add_Click({ Stop-EfJob })
                $br.Controls.Add($st); $c.Controls.Add($br)
                $band.Controls.Add($c)
                $script:Live = @{ Bar = $pb; Main = $main; Amount = $amt; Time = $time; Frac = -1.0; Convert = $cv }
                Update-EfLive
            }
            default {
                # quiet | stopped | done | failed: the end of a run
                $s = $script:Ef.Status
                $cv = Test-EfConvert
                $title = @{ quiet = 'The From disk stopped answering'; stopped = 'Stopped'; done = $(if ($cv) { 'The convert is ready' } else { 'The copy is ready' }); failed = $(if ($cv) { 'The convert did not finish' } else { 'The copy did not finish' }) }[$step]
                $icon = @{ quiet = 'snow'; stopped = 'stop'; done = 'ok'; failed = 'bad' }[$step]
                $c = New-EfBand $title $icon
                $col = @{ quiet = $IanitorTheme.Warn; stopped = $IanitorTheme.Text; done = $IanitorTheme.Good; failed = $IanitorTheme.Bad }[$step]
                if ($s -and $s.Message) { $c.Controls.Add((New-EfRow -Icon '' -Text ([string]$s.Message) -Color $col -Width $W)) }
                if ($step -eq 'quiet') { $c.Controls.Add((New-EfRow -Icon 'snow' -Text 'The From disk has stopped answering. Unplug it, let it cool for some minutes and plug it in again. Then press Go on. What was already copied is kept.' -Width $W)) }
                foreach ($x in @($(if ($s) { $s.Steps } else { @() }))) {
                    if (-not $x) { continue }
                    $ok = [bool]$x.Ok
                    $c.Controls.Add((New-EfRow -Icon $(if ($ok) { 'ok' } else { 'bad' }) -Text ([string]$x.Step + $(if (([string]$x.Step).EndsWith(':')) { ' ' } else { ': ' }) + [string]$x.Message) -Color $(if ($ok) { $IanitorTheme.Text } else { $IanitorTheme.Bad }) -IconColor $(if ($ok) { $IanitorTheme.Good } else { $IanitorTheme.Bad }) -Width $W))
                }
                $folder = $(if ($s -and $s.Folder) { [string]$s.Folder } else { '' })
                # an E01 is there only once it is packed and checked (done); until then the raw working copy is what is kept
                $ewT = [bool]($n -and $n.IsImageTarget -and ((Get-EfImageFormat ([string]$n.ImageFile)) -in $script:EfEwf -or (Get-EfImageFormat ([string]$n.ImageFile)) -in $script:EfPackedTo))
                if ($ewT -and $step -eq 'done') { $c.Controls.Add((New-EfRow -Icon 'disk' -Text ('Saved as: ' + $(if ($s -and $s.Image) { [string]$s.Image } else { [string]$n.ImageFile })) -Width $W)) }
                elseif ($ewT) { $wp = $(if ((Get-EfImageFormat ([string]$n.ImageFile)) -in $script:EfPackedTo) { Get-EffigiPackWorkingPath ([string]$n.ImageFile) } else { Get-EffigiEwfWorkingPath ([string]$n.ImageFile) }); if (Test-Path -LiteralPath $wp) { $c.Controls.Add((New-EfRow -Icon 'disk' -Text ('The raw working copy is kept: ' + $wp + '. Go on finishes it and packs it into ' + [IO.Path]::GetFileName([string]$n.ImageFile) + '.') -Width $W)) } }
                elseif ($n -and $n.IsImageTarget -and $step -ne 'failed') { $c.Controls.Add((New-EfRow -Icon 'disk' -Text ('Saved as: ' + $n.ImageFile) -Width $W)) }
                if ($folder) { $c.Controls.Add((New-EfRow -Icon 'folder' -Text ($(if ($cv) { 'Log folder: ' } else { 'Copy folder (progress, log, partition table backups): ' }) + $folder) -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W)) }
                $br = New-EfButtonRow
                # 1427A: one button back to the tool that sent the disk here, on the copy (first: it is the next step)
                if ($step -eq 'done') { $bt = Get-EfBackText; if ($bt) { $b = New-EfButton $bt $(if ($From -eq 'disk-general') { 'back' } else { 'next' }) -Primary; $b.Add_Click({ Invoke-EfBack }); $br.Controls.Add($b) } }
                # 1511: an image copy for a tool that only works on disks: say why there is no button back
                $nb = Get-EfNoBackText; if ($step -eq 'done' -and $nb) { $c.Controls.Add((New-EfRow -Icon 'info' -Text $nb -Color $IanitorTheme.TextDim -IconColor $IanitorTheme.TextDim -Width $W)) }
                # a convert cannot go on: it starts again from the beginning
                if ($step -in @('quiet', 'stopped')) { $b = New-EfButton $(if ($cv) { 'Convert again' } else { 'Go on' }) 'go' -Primary; $b.Add_Click({ Start-EfJob }); $br.Controls.Add($b) }
                # DI-RO-17: the text report of an every-byte copy
                if ($s -and $s.Report -and (Test-Path -LiteralPath ([string]$s.Report))) { $b = New-EfButton 'Open the report' 'log'; $b.Tag = [string]$s.Report; $b.Add_Click({ param($snd, $ev) Open-EfFile $snd.Tag }); $br.Controls.Add($b) }
                # 2538A: the text report that sits beside every E01 Effigi makes
                if ($s -and $s.E01Report -and (Test-Path -LiteralPath ([string]$s.E01Report))) { $b = New-EfButton ('Open the ' + $(if ([string]$s.E01Report -match '\.Ex01\.effigi') { 'Ex01' } else { 'E01' }) + ' report') 'log'; $b.Tag = [string]$s.E01Report; $b.Add_Click({ param($snd, $ev) Open-EfFile $snd.Tag }); $br.Controls.Add($b) }
                # 2541A: the text report that sits beside every zstd file Effigi makes
                if ($s -and $s.PackReport -and (Test-Path -LiteralPath ([string]$s.PackReport))) { $b = New-EfButton 'Open the zstd report' 'log'; $b.Tag = [string]$s.PackReport; $b.Add_Click({ param($snd, $ev) Open-EfFile $snd.Tag }); $br.Controls.Add($b) }
                if ($folder -and (Test-Path -LiteralPath (Join-Path $folder 'unreadable-areas.txt'))) { $b = New-EfButton 'Unread areas' 'log'; $b.Tag = (Join-Path $folder 'unreadable-areas.txt'); $b.Add_Click({ param($snd, $ev) Open-EfFile $snd.Tag }); $br.Controls.Add($b) }
                if ($folder -and (Test-Path -LiteralPath (Join-Path $folder 'unreadable-files.txt'))) { $b = New-EfButton 'Files hit by unreadable parts' 'log'; $b.Tag = (Join-Path $folder 'unreadable-files.txt'); $b.Add_Click({ param($snd, $ev) Open-EfFile $snd.Tag }); $br.Controls.Add($b) }
                if ($folder -and (Test-Path -LiteralPath (Join-Path $folder 'effigi.log'))) { $b = New-EfButton 'Open the log' 'log'; $b.Tag = (Join-Path $folder 'effigi.log'); $b.Add_Click({ param($snd, $ev) Open-EfFile $snd.Tag }); $br.Controls.Add($b) }
                $b = New-EfButton 'Pick other disks' 'back'; $b.Add_Click({ $script:Ef.Step = 'pick'; $script:Ef.Status = $null; $script:Ef.Domain = @(); $script:Ef.Blocks = @(); Update-EfDisks; Show-EfAll }); $br.Controls.Add($b)
                $c.Controls.Add($br)
                $band.Controls.Add($c)
            }
        }
        if ($script:Ef.Note) { $band.Controls.Add((New-EfRow -Icon $(if ($script:Ef.NoteBad) { 'warn' } else { 'info' }) -Text $script:Ef.Note -Color $(if ($script:Ef.NoteBad) { $IanitorTheme.Warn } else { $IanitorTheme.TextDim }) -Width ((Get-EfBandWidth) - 4))) }
    } finally { $band.ResumeLayout() }
}

function Get-EfBackText {
    # 1427A: the done band's button back to the sender ('' = none). Into an image file: TestDisk-I and Recover formatted
    # disk work on disks, so no button; Disk Generalmajor is still offered (it opens with nothing chosen).
    if (-not $From) { return '' }
    $t = Get-IanitorBackText $From
    if (-not $t -or -not $script:Ef.New) { return '' }
    if (($script:Ef.New.IsImageTarget -or (Test-EfConvert)) -and $From -ne 'disk-general') { return '' }
    return $t
}

function Get-EfNoBackText {
    # 1511: the dim line in place of the button, when the copy went into an image file for a tool that works on disks
    if ($From -notin @('testdisk', 'unformat') -or -not $script:Ef.New) { return '' }
    if (-not ($script:Ef.New.IsImageTarget -or (Test-EfConvert))) { return '' }
    $name = Get-IanitorDiskToolName $From
    $f = $(if ($script:Ef.New.ImageFile) { [string]$script:Ef.New.ImageFile } else { '' })
    if ($f -match '\.vhdx?$') { return ($name + ' works on disks, not image files: attach the ' + [IO.Path]::GetExtension($f) + ' in Disk Generalmajor, or copy to a disk instead.') }
    return ($name + ' works on disks, not image files: copy to a disk instead.')
}

function Get-EfBackPlan {
    # 1508 1511: what the done band's button does -> @{ Action = front | ask | start | none; Pid; Disk; Text }.
    # front: Disk Generalmajor (it sent us here) is still open: it comes to the front, Effigi stays open with its report.
    # ask:   the sender (TestDisk-I, Recover formatted disk) is still open, on the failing original: never a second
    #        one beside it (two look-alike windows, one on the disk the copy protects); it is asked to close first.
    # start: the sender is not open (any more): it is opened with the copy chosen.
    $n = $script:Ef.New
    $disk = $(if ($n -and -not $n.IsImageTarget) { [int]$n.Number } else { -1 })
    $p = @{ Action = 'none'; Pid = 0; Disk = $disk; Text = '' }
    if (-not $From) { return $p }
    $name = Get-IanitorDiskToolName $From
    $alive = $false; $pid2 = 0
    if ($script:Ef.BackProc) { try { if (-not $script:Ef.BackProc.HasExited) { $alive = $true; $pid2 = [int]$script:Ef.BackProc.Id } } catch { } }
    if (-not $alive -and $FromPid -gt 0 -and (Test-IanitorProcessAlive -ProcessId $FromPid)) { $alive = $true; $pid2 = $FromPid }
    $p.Pid = $pid2
    if ($alive -and ($From -eq 'disk-general' -or ($script:Ef.BackProc -and $pid2 -eq [int]$script:Ef.BackProc.Id))) { $p.Action = 'front'; return $p }
    if ($alive) {
        $on = $(if ($script:Ef.Old -and -not $script:Ef.Old.ImageFile) { ' on disk ' + $script:Ef.Old.Number } else { '' })
        $p.Action = 'ask'
        $p.Text = $name + ' is still open' + $on + '. Close it and open it on the copy' + $(if ($disk -ge 0) { ' (disk ' + $disk + ')' } else { '' }) + '?'
        return $p
    }
    $p.Action = 'start'
    return $p
}

function Invoke-EfBack {
    $p = Get-EfBackPlan
    $name = Get-IanitorDiskToolName $From
    $disk = [int]$p.Disk
    $key = $(if ($disk -ge 0 -and (Get-Command Get-IanitorDiskKeyArg -ErrorAction SilentlyContinue)) { Get-IanitorDiskKeyArg $script:Ef.New } else { '' })
    if ($FakeJson) { $script:Ef.Note = ('Test disks: ' + $name + ' is not opened (' + $p.Action + $(if ($p.Text) { ': ' + $p.Text } else { '' }) + '; it would get disk ' + $disk + ').'); $script:Ef.NoteBad = $false; Show-EfBand; return }
    if ($p.Action -eq 'front') {
        # 1511: Effigi stays open, so the copy folder and the list of damaged files stay on screen; the worker has told
        # Disk Generalmajor the To disk changed (Set-IanitorDisksChanged)
        $ok = Show-IanitorWinProcessWindow -ProcessId $p.Pid
        $script:Ef.Note = $(if ($ok) { $name + ' is in front again. Effigi stays open here with its report.' } else { $name + ' is still open behind this window. Effigi stays open here with its report.' }); $script:Ef.NoteBad = $false
        Show-EfBand; return
    }
    if ($p.Action -eq 'ask') {
        $a = [System.Windows.Forms.MessageBox]::Show($p.Text, 'Effigi', 'YesNo', 'Question', 'Button1')
        if ($a -ne 'Yes') {
            [void](Show-IanitorWinProcessWindow -ProcessId $p.Pid)
            $script:Ef.Note = ($name + ' is still open on the original disk. Choose disk ' + $disk + ', the copy, there, or close it and press the button again.'); $script:Ef.NoteBad = $true
            Show-EfBand; return
        }
        if (-not (Close-IanitorWinProcessWindow -ProcessId $p.Pid -WaitSeconds 15)) {
            $script:Ef.Note = ($name + ' did not close (it can still be working). Let it finish or stop it, close it, then press the button again.'); $script:Ef.NoteBad = $true
            Show-EfBand; return
        }
    }
    try {
        $script:Ef.BackProc = Start-IanitorDiskTool -Tool $From -Disk $disk -DiskKey $key
        $script:Ef.Note = ($name + ' is open' + $(if ($disk -ge 0) { ' with disk ' + $disk + ', the copy, chosen.' } else { '.' })); $script:Ef.NoteBad = $false
    } catch { $script:Ef.Note = ($name + ' did not start: ' + $_.Exception.Message); $script:Ef.NoteBad = $true }
    Show-EfBand
}

function Show-EfAll {
    Update-EfTop
    Show-EfBand
    if ($script:FocusMe) { try { $script:FocusMe.Focus() } catch { }; $script:FocusMe = $null }
}

function Open-EfFile([string]$Path) {
    # .txt / .log open in the PE's text viewer (Dossier, df3a1a5); outside the PE in the default program
    try { Invoke-Item -LiteralPath $Path } catch { $script:Ef.Note = ('Could not open ' + $Path + ': ' + $_.Exception.Message); $script:Ef.NoteBad = $true; Show-EfBand }
}

# ---------------------------------------------------------------------------
# The live parts (text and bars only; findings 1-2 of the 3 Dec round)
# ---------------------------------------------------------------------------

function Update-EfMap {
    # the copy map for the old disk's bar, read at most once a second
    $s = $script:Ef.Status
    if (-not $s -or -not $s.Map) { return }
    if (((Get-Date) - $script:Ef.MapRead).TotalMilliseconds -lt 1000) { return }
    $script:Ef.MapRead = Get-Date
    try {
        if ($s.DomainFile -and -not @($script:Ef.Domain).Count) { $script:Ef.Domain = @((Read-EffigiMap ([string]$s.DomainFile)).Blocks | Where-Object { $_[2] -eq '+' } | ForEach-Object { , @([long]$_[0], [long]$_[1]) }) }
        $script:Ef.Blocks = @((Read-EffigiMap ([string]$s.Map)).Blocks)
    } catch { }
    if ($script:OldBar) { $script:OldBar.Invalidate() }
}

function Update-EfLive {
    $lv = $script:Live; if (-not $lv) { return }
    if ($script:Ef.Step -eq 'countdown') { Set-EfRowText $lv.Count ('The ' + $(if ($script:Ef.CountWord) { $script:Ef.CountWord } else { 'copy' }) + ' starts in ' + $script:Ef.Count + ' s.'); return }
    $s = $script:Ef.Status
    $ph = 'Getting ready'; $area = ''; $pct = 0; $dom = [long]0
    if ($s) { if ($s.Phase) { $ph = [string]$s.Phase }; $area = [string]$s.Area; $pct = [int]$s.Pct; $dom = [long]$s.Domain }
    $lv.Frac = $(if ($dom -gt 0) { [Math]::Max(0, [Math]::Min(100, $pct)) / 100.0 } else { -1.0 })
    $t = $ph; if ($area) { $t += (': ' + $area) }; if ($dom -gt 0) { $t += ('  (' + $pct + '%)') }
    Set-EfRowText $lv.Main $t
    # the E01 steps (the worker's phases): unpacking a From E01, packing the result, reading it back
    $ewWord = $(if ($ph -like 'Unpacking*') { ' unpacked' } elseif ($ph -like 'Packing*') { ' packed' } elseif ($ph -like 'Writing the Clonezilla*') { ' written' } elseif ($ph -like 'Checking the E*' -or $ph -like 'Checking the zstd*' -or $ph -like 'Checking the Clonezilla*' -or $ph -like 'Reading the raw copy to check*') { ' read back and checked' } else { '' })
    if ($s -and $dom -gt 0 -and $ewWord) { Set-EfRowText $lv.Amount ((Format-EfSize $s.Rescued) + ' of ' + (Format-EfSize $dom) + $ewWord) }
    elseif ($s -and $dom -gt 0 -and $lv.Convert) { Set-EfRowText $lv.Amount ((Format-EfSize $s.Rescued) + ' of ' + (Format-EfSize $dom) + $(if ($ph -eq 'Comparing') { ' compared' } else { ' converted' })) }
    elseif ($s -and $dom -gt 0 -and $script:Ef.Old -and $script:Ef.Old.QemuFormat) { Set-EfRowText $lv.Amount ((Format-EfSize $s.Rescued) + ' of ' + (Format-EfSize $dom) + $(if ($ph -eq 'Comparing') { ' written; now comparing each area' } else { ' written' })) }
    elseif ($lv.Convert) { Set-EfRowText $lv.Amount 'qemu-img is starting' }
    elseif ($s -and $dom -gt 0) { Set-EfRowText $lv.Amount ((Format-EfSize $s.Rescued) + ' of ' + (Format-EfSize $dom) + ' copied, ' + (Format-EfSize $s.Bad) + ' unreadable') }
    else { Set-EfRowText $lv.Amount 'Reading what is used on the From disk (once; it is kept on the stick)' }
    $tt = 'Running'
    if ($script:Ef.JobStart) { $tt = ('Running for ' + (Format-EfDuration ((Get-Date) - $script:Ef.JobStart).TotalSeconds)) }
    if ($s -and $s.Updated) {
        $quiet = 0; try { $quiet = ((Get-Date) - [DateTime]::Parse([string]$s.Updated, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime()).TotalSeconds } catch { }
        if ($quiet -gt 60) { $tt += ('. No word from the copy for ' + (Format-EfDuration $quiet) + '; a slow area on a failing disk can take this long.') }
    }
    Set-EfRowText $lv.Time $tt
    $lv.Bar.Invalidate()
}

# ---------------------------------------------------------------------------
# The job
# ---------------------------------------------------------------------------

function Start-EfJob {
    $o = $script:Ef.Old; $n = $script:Ef.New
    if (-not $o -or -not $n) { return }
    $root = Get-EfRoot
    if (-not $root) { $script:Ef.Note = 'The IanitorPE stick was not found. The copy saves its progress and logs on the stick, so it cannot start without it. Plug the stick in and press Look again.'; $script:Ef.NoteBad = $true; $script:Ef.Step = 'pick'; Show-EfAll; return }
    $stamp = (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0, 4)
    # a resumed run: the new disk as it is now (its table is the copied one) is what the worker must find
    $job = [ordered]@{
        OldNumber = $o.Number; NewNumber = $n.Number; OldIdentity = [string]$o.Identity; NewIdentity = [string]$n.Identity
        Notes = $(if ((Test-EfEveryByte) -or (Test-EfEwfTo)) { [string]$script:Ef.Notes } else { '' }); Verify = [bool]((Test-EfEveryByte) -and $script:Ef.Verify); Unhidden = [bool]($o -and -not $o.ImageFile -and $script:Ef.Unhidden.ContainsKey([int]$o.Number))
        CopiesRoot = $root; Fresh = [bool]$script:Ef.Fresh; EveryByte = (Test-EfEveryByte); Bin = [string]$script:EfToolsBin; NtfsBin = [string]$script:EfToolsNtfs
        StatusPath = (Join-Path $script:Work ('status-' + $stamp + '.json')); StopPath = (Join-Path $script:Work ('stop-' + $stamp + '.flag'))
        Phase = 'all'; FakeJson = [string]$FakeJson; FakeVolumes = [string]$FakeVolumes
        # image files (1350-1357): the worker opens them itself (a VHDX is attached for the copy, then detached)
        OldImage = $(if ($o.ImageFile) { [string]$o.ImageFile } else { '' }); NewImage = $(if ($n.IsImageTarget) { [string]$n.ImageFile } else { '' })
        Qemu = (Get-EffigiQemu)   # 1359-1365: converting, and a qcow2/vmdk/vdi written to a disk
        ToVariant = $(if ($n.IsImageTarget) { Get-EfToVariant } else { '' })   # 2537A: a vmdk for ESXi, a VHD for Azure
    }
    if ($o.ImageFile) { $job.OldNumber = -1 }
    if ($n.IsImageTarget) { $job.NewNumber = -1 }
    # E01 / Ex01: the two pickers and the four boxes (2538A 2539B) for an E01 result; where the E01 programs are
    if (Test-EfEwfTo) {
        Read-EfExaminer   # normally read on the confirm step already
        $e = $script:Ef.Ewf
        $job.Ewf = [ordered]@{ Compression = [string]$e.Compression; SegmentBytes = (Get-EfEwfSegBytes); Case = [string]$e.Case; Evidence = [string]$e.Evidence; Examiner = [string]$e.Examiner; Description = [string]$e.Description }
        Save-EfExaminer
    }
    if ($script:EfEwfBin) { $job.EwfBin = [string]$script:EfEwfBin }
    # 2541A: a .zst result's level; where zstd.exe and xz.exe are (a gzip / xz / zstd From image needs them too)
    if (Test-EfPackTo) { $job.Pack = [ordered]@{ Level = [string]$script:Ef.Pack.Level } }
    if ($script:EfPackBin) { $job.PackBin = [string]$script:EfPackBin }
    # 2544A: where img_to_vhdx.exe is (a Macrium From image needs it); MacriumFakeVhdx = a test hook of the window tests
    if ($script:EfMrBin) { $job.MrBin = [string]$script:EfMrBin }
    if ($env:IANITOR_TEST_MR_FAKE_VHDX) { $job.MrFakeVhdx = [string]$env:IANITOR_TEST_MR_FAKE_VHDX }
    # the window's read-only attach is let go: the worker attaches the image itself
    Clear-EfWinImages
    $jp = Join-Path $script:Work ('job-' + $stamp + '.json')
    ($job | ConvertTo-Json -Depth 4) | Set-Content -LiteralPath $jp -Encoding ASCII
    $script:Ef.Job = $job; $script:Ef.Status = $null; $script:Ef.Note = ''; $script:Ef.Domain = @(); $script:Ef.Blocks = @()
    $script:Ef.JobStart = Get-Date; $script:Ef.CloseAsked = $false; $script:Ef.Fresh = $false
    $script:Ef.Step = 'copying'
    $worker = Join-Path $PSScriptRoot 'IanitorEffigiWorker.ps1'
    $ps = Get-IanitorPsExe
    $script:Ef.Proc = Start-Process -FilePath $ps -WindowStyle Hidden -PassThru -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $worker + '"'), '-Job', ('"' + $jp + '"'))
    $script:Timer.Start()
    Show-EfAll
}

function Stop-EfJob {
    if ($script:Ef.Job) { try { [System.IO.File]::WriteAllText($script:Ef.Job.StopPath, 'stop') } catch { } }
    $script:Ef.Note = $(if (Test-EfConvert) { 'Stopping the convert. The incomplete new file will be deleted.' } elseif ($script:Ef.Old -and $script:Ef.Old.QemuFormat) { 'Stopping. The areas already written are kept.' } else { 'Stopping the copy. What is already copied is kept.' }); $script:Ef.NoteBad = $false
    Show-EfBand
}

function Test-EfWorkerGone {
    $p = $script:Ef.Proc
    if (-not $p) { return $false }
    try { return $p.HasExited } catch { return $false }
}

function Update-EfStatus {
    $job = $script:Ef.Job
    if (-not $job) { return }
    $script:LiveTick++
    $gone = Test-EfWorkerGone
    $s = $null
    if (Test-Path -LiteralPath $job.StatusPath) { try { $s = Get-Content -LiteralPath $job.StatusPath -Raw | ConvertFrom-Json } catch { $s = $null } }
    if ($s) { $script:Ef.Status = $s }
    Update-EfMap
    if (-not $s -or $s.State -eq 'running') {
        if (-not $gone) { Update-EfLive; return }
        $code = ''; try { $code = [string]$script:Ef.Proc.ExitCode } catch { }
        $bits = @(); if ($code) { $bits += ('error code ' + $code) }; if ($s -and $s.Phase) { $bits += ('while: ' + [string]$s.Phase) }
        $why = 'The copy stopped unexpectedly' + $(if ($bits.Count) { ' (' + ($bits -join ', ') + ')' } else { '' })
        $why += '. What was copied is kept. To go on, press Pick other disks, choose the same two disks again and press Next.'
        $s = [pscustomobject]@{ State = 'failed'; Message = $why; Folder = $(if ($s) { $s.Folder } else { '' }); Steps = @(); Map = $(if ($s) { $s.Map } else { '' }) }
        $script:Ef.Status = $s
    }
    $script:Timer.Stop()
    $script:Ef.MapRead = [DateTime]::MinValue; Update-EfMap
    $script:Ef.Step = $(if ([string]$s.State -in @('done', 'failed', 'stopped', 'quiet')) { [string]$s.State } else { 'failed' })
    $script:Ef.Job = $null; $script:Ef.Proc = $null; $script:Ef.Note = ''
    if ($script:Ef.Step -eq 'done' -and $script:Ef.New -and -not $script:Ef.New.IsImageTarget) {
        # 1511: the new disk read again (test disks too): its card shows the copy's partitions, not "Empty"
        try { $nn = @(Get-EffigiDisks -FakeJson $FakeJson | Where-Object { $_.Number -eq $script:Ef.New.Number })[0]; if ($nn) { $script:Ef.New = $nn } } catch { }
    }
    Show-EfAll
}

# ---------------------------------------------------------------------------
# The window
# ---------------------------------------------------------------------------

$fw = 1000; $fh = 720; if ($TestWidth -gt 0) { $fw = $TestWidth }; if ($TestHeight -gt 0) { $fh = $TestHeight }
$form = New-IanitorForm -Title 'Ianitor - Effigi (copy to a new disk)' -Width $fw -Height $fh   # Erlend 4 Dec, A: the name first, as Viper
$script:Page = New-IanitorScrollPage $form
$root = $script:Page.Root
$h = New-IanitorHeader 'Effigi'; $h.Location = New-Object System.Drawing.Point(18, 12); $root.Controls.Add($h)
$sub = New-IanitorLabel -Text 'Effigi copies all the partitions from one disk onto another, creating a copy. The From disk is not changed.' -Dim   # Erlend 4 Dec
$sub.Location = New-Object System.Drawing.Point(20, 46); $root.Controls.Add($sub)
$script:Form = $form
# the logo's teal for the To disk (Erlend 4 Dec); a darker one on the light theme, so it reads on white
$script:EfTeal = $(if ($IanitorThemeName -eq 'light') { New-IanitorColor 0x12 0x7A 0x75 } else { New-IanitorColor 0x31 0xD0 0xC6 })
$script:CardTags = New-Object System.Collections.ArrayList
$script:Again = New-EfButton 'Look again' 'refresh'; $root.Controls.Add($script:Again)
$script:FromHead = New-EfColumnHead $true; $root.Controls.Add($script:FromHead)
$script:ToHead = New-EfColumnHead $false; $root.Controls.Add($script:ToHead)
$script:FromList = New-Object System.Windows.Forms.Panel; $script:FromList.BackColor = $IanitorTheme.Slate; $root.Controls.Add($script:FromList)
$script:ToList = New-Object System.Windows.Forms.Panel; $script:ToList.BackColor = $IanitorTheme.Slate; $root.Controls.Add($script:ToList)
# a gap between the columns with one big arrow, From colour to To colour, so the direction of the copy cannot be missed (Erlend 4 Dec)
$script:Arrow = New-Object System.Windows.Forms.Panel; $script:Arrow.BackColor = $IanitorTheme.Slate; New-EfDoubleBuffered $script:Arrow
$script:Arrow.Add_Paint({ param($s, $e) Invoke-EfArrowPaint $s $e.Graphics })
$root.Controls.Add($script:Arrow)
$script:Band = New-IanitorCardList -Y 246; $script:Band.Location = New-Object System.Drawing.Point(18, 246); $root.Controls.Add($script:Band)
$credit = 'Effigi is an open-source disk cloning tool, made by porting GPL Linux utilities (GNU ddrescue, GPT fdisk and ntfs-3g) to Windows. Effigi''s own interface code is offered under the MIT licence. Each copy keeps its progress file, log and partition table backups in \ianitorpe\copies on the stick.'   # Erlend's wording, 4 Dec; "GPL" opens the licences folder
if ($FakeJson) { $credit = 'TEST DISKS: image files, no real disk is touched. ' + $credit }
$openLicences = {
    $dir = Join-Path $PSScriptRoot 'effigi\licenses'
    $dossier = 'X:\Program Files\Dossier\dossier.exe'
    try {
        if ((Test-Path -LiteralPath $dir) -and (Test-Path -LiteralPath $dossier)) { Start-Process -FilePath $dossier -ArgumentList ('"' + $dir + '\."') | Out-Null; return }
        if (Test-Path -LiteralPath $dir) { Invoke-Item -LiteralPath $dir; return }
    } catch { }
    [void][System.Windows.Forms.MessageBox]::Show(('The licence files are not in this build (' + $dir + ').'), 'Effigi', 'OK', 'Information')
}
[void](Add-IanitorPageFoot -Page $script:Page -Form $form -Credit $credit -LinkText 'GPL' -LinkAction $openLicences)

$placeAgain = { $script:Again.Location = New-Object System.Drawing.Point(($script:Page.Root.ClientSize.Width - $script:Again.Width - 18), 14) }
$script:Again.Add_Click({ $script:Ef.Note = ''; Update-EfDisks; Show-EfAll })
$script:Timer = New-Object System.Windows.Forms.Timer; $script:Timer.Interval = 500
$script:Timer.Add_Tick({ Update-EfStatus })
$script:CountTimer = New-Object System.Windows.Forms.Timer; $script:CountTimer.Interval = 1000
$script:CountTimer.Add_Tick({
    $script:Ef.Count--
    if ($script:Ef.Count -le 0) { $script:CountTimer.Stop(); Start-EfJob; return }
    Update-EfLive
})
$script:LastW = 0
$form.Add_Resize({
    $w = $script:Page.Root.ClientSize.Width
    & $placeAgain
    if ([Math]::Abs($w - $script:LastW) -gt 8) { $script:LastW = $w; Update-EfTopLayout; Show-EfAll }
})
$form.Add_FormClosing({
    param($s, $e)
    if ($RenderPng) { return }
    if ($script:Ef.Step -eq 'countdown') { $script:CountTimer.Stop(); return }
    if ($script:Ef.Step -eq 'copying' -and -not (Test-EfWorkerGone)) {
        $a = [System.Windows.Forms.MessageBox]::Show(('A copy is running. Stop it and close the window?' + "`r`n`r`n" + 'What is already copied is kept. Open Effigi again and choose the same two disks to go on.'), 'Effigi','YesNo', 'Question', 'Button2')
        if ($a -ne 'Yes') { $e.Cancel = $true; return }
        if ($script:Ef.Job) { try { [System.IO.File]::WriteAllText($script:Ef.Job.StopPath, 'stop') } catch { } }
    }
    $script:Timer.Stop()
})
$form.Add_FormClosed({ Clear-EfWinImages })

Update-EfTopLayout; & $placeAgain
Update-EfDisks
if (-not $script:IsPe -and -not $FakeJson -and -not $script:Ef.Note) { $script:Ef.Note = (Get-EfWords 'outside' 'copyto') }
Show-EfAll

# ---------------------------------------------------------------------------
# -RenderPng: one made-up state, drawn, exit (tests only)
# ---------------------------------------------------------------------------

# an error in the window is logged and shown in the note line, never in .NET's own box (IanitorCommon.ps1)
Register-IanitorErrorCatch -Tool 'effigi' -Form $form -RenderPng $RenderPng -OnError { param($t) $script:Ef.Note = $t; $script:Ef.NoteBad = $true; Show-EfAll }

if ($RenderPng) {
    $form.ShowInTaskbar = $false
    $form.Add_Shown({
      try {
        Update-EfTopLayout; & $placeAgain
        # the image states (1355A): a column switched to Image file, its first usable volume or image picked
        $rstate = $RenderState
        # 1455A: the every-byte states are the disk states with the tick on
        if ($rstate -like '*-everybyte') {
            $script:Ef.EveryByte = $true; $script:Ef.NeedCache = @{}; Update-EfResume
            $rstate = @{ 'pick-everybyte' = 'pick'; 'confirm-everybyte' = 'confirm'; 'copying-everybyte' = 'copying'; 'done-everybyte' = 'done-everybyte' }[$rstate]
        }
        if ($rstate -in @('pick-image-to', 'confirm-image', 'done-image')) {
            $script:Ef.ToMode = 'image'; $script:Ef.NeedCache = @{}
            $script:Ef.ToVol = @($script:Ef.Volumes | Where-Object { -not (Get-EfVolWhy $_) })[0]
            Set-EfChoices -1
            $rstate = @{ 'pick-image-to' = 'pick'; 'confirm-image' = 'confirm'; 'done-image' = 'done-image' }[$rstate]
        } elseif ($rstate -in @('pick-e01-to', 'confirm-e01', 'packing-e01', 'done-e01')) {
            # E01 as the result of a disk copy: the To column on Image file, E01 picked, the first usable volume
            $script:Ef.ToMode = 'image'; $script:Ef.ToFormat = 'e01'; $script:Ef.NeedCache = @{}
            $script:Ef.ToVol = @($script:Ef.Volumes | Where-Object { -not (Get-EfVolWhy $_) })[0]
            Set-EfChoices -1
            $rstate = @{ 'pick-e01-to' = 'pick'; 'confirm-e01' = 'confirm'; 'packing-e01' = 'packing-e01'; 'done-e01' = 'done-e01' }[$rstate]
        } elseif ($rstate -in @('pick-zst-to', 'confirm-zst', 'packing-zst', 'done-zst')) {
            # 2541A: a .zst as the result of a disk copy: the To column on Image file, zstd picked, the first usable volume
            $script:Ef.ToMode = 'image'; $script:Ef.ToFormat = 'zst'; $script:Ef.NeedCache = @{}
            $script:Ef.ToVol = @($script:Ef.Volumes | Where-Object { -not (Get-EfVolWhy $_) })[0]
            Set-EfChoices -1
            $rstate = @{ 'pick-zst-to' = 'pick'; 'confirm-zst' = 'confirm'; 'packing-zst' = 'packing-zst'; 'done-zst' = 'done-zst' }[$rstate]
        } elseif ($rstate -in @('pick-clonezilla-to', 'packing-clonezilla', 'done-clonezilla')) {
            # 2550A-2553B: a Clonezilla image folder as the result of a disk copy
            $script:Ef.ToMode = 'image'; $script:Ef.ToFormat = 'clonezilla'; $script:Ef.NeedCache = @{}
            $script:Ef.ToVol = @($script:Ef.Volumes | Where-Object { -not (Get-EfVolWhy $_) })[0]
            Set-EfChoices -1
            $rstate = @{ 'pick-clonezilla-to' = 'pick'; 'packing-clonezilla' = 'packing-clonezilla'; 'done-clonezilla' = 'done-clonezilla' }[$rstate]
        } elseif ($rstate -eq 'pick-convert-zst') {
            # the first raw image packed into a .zst
            $script:Ef.FromMode = 'image'
            $im = @($script:Ef.Images | Where-Object { -not $_.Why -and $_.Format -eq 'img' })[0]
            if ($im) { $src = Get-EffigiImageSource -Path $im.Path -NoAttach; if ($src -isnot [string]) { $script:Ef.Old = $src } }
            $script:Ef.ToMode = 'image'; $script:Ef.ToFormat = 'zst'; $script:Ef.NeedCache = @{}
            $script:Ef.ToVol = @($script:Ef.Volumes | Where-Object { -not (Get-EfVolWhy $_) })[0]
            Set-EfChoices -1
            $rstate = 'pick'
        } elseif ($rstate -in @('pick-e01-from', 'pick-convert-e01')) {
            # an .E01 in \Effigi images\ as the From image, onto a disk; or the first raw image packed into an E01
            $script:Ef.FromMode = 'image'; $want = $(if ($rstate -eq 'pick-e01-from') { 'e01' } else { 'img' })
            $im = @($script:Ef.Images | Where-Object { -not $_.Why -and $_.Format -eq $want })[0]
            if ($im) { $src = Get-EffigiImageSource -Path $im.Path -NoAttach; if ($src -isnot [string]) { $script:Ef.Old = $src } }
            if ($rstate -eq 'pick-convert-e01') {
                $script:Ef.ToMode = 'image'; $script:Ef.ToFormat = 'e01'; $script:Ef.NeedCache = @{}
                $script:Ef.ToVol = @($script:Ef.Volumes | Where-Object { -not (Get-EfVolWhy $_) })[0]
                Set-EfChoices -1
            } else { Set-EfChoices $NewDisk }
            $rstate = 'pick'
        } elseif ($rstate -like 'pick-from-*') {
            # 2536B: the first image of that format in \Effigi images\ as the From image, onto a disk
            $want = $rstate.Substring('pick-from-'.Length); $script:Ef.FromMode = 'image'
            $im = @($script:Ef.Images | Where-Object { -not $_.Why -and $_.Format -eq $want })[0]
            if ($im) { $src = Get-EffigiImageSource -Path $im.Path -NoAttach; if ($src -isnot [string]) { $script:Ef.Old = $src } }
            Set-EfChoices $NewDisk; $rstate = 'pick'
        } elseif ($rstate -in @('pick-convert-esxi', 'pick-convert-azure', 'pick-convert-hdd', 'confirm-convert-esxi')) {
            # 2537A: the first qcow2 converted into a vmdk for ESXi, a fixed VHD for Azure, or a Parallels .hdd
            $script:Ef.FromMode = 'image'
            $im = @($script:Ef.Images | Where-Object { -not $_.Why -and $_.Format -eq 'qcow2' })[0]
            if ($im) { $src = Get-EffigiImageSource -Path $im.Path -NoAttach; if ($src -isnot [string]) { $script:Ef.Old = $src } }
            $script:Ef.ToMode = 'image'; $script:Ef.NeedCache = @{}
            switch ($rstate) { 'pick-convert-esxi' { $script:Ef.ToFormat = 'vmdk'; $script:Ef.ToVariant = 'esxi' } 'confirm-convert-esxi' { $script:Ef.ToFormat = 'vmdk'; $script:Ef.ToVariant = 'esxi' } 'pick-convert-azure' { $script:Ef.ToFormat = 'vhd'; $script:Ef.ToVariant = 'azure' } default { $script:Ef.ToFormat = 'hdd'; $script:Ef.ToVariant = '' } }
            $script:Ef.ToVol = @($script:Ef.Volumes | Where-Object { -not (Get-EfVolWhy $_) })[0]
            Set-EfChoices -1
            if ($rstate -eq 'confirm-convert-esxi') { $script:Ef.Step = 'confirm'; $rstate = 'none' } else { $rstate = 'pick' }
        } elseif ($rstate -eq 'pick-image-from') {
            $script:Ef.FromMode = 'image'
            $im = @($script:Ef.Images | Where-Object { -not $_.Why })[0]
            if ($im) { $src = Get-EffigiImageSource -Path $im.Path -NoAttach; if ($src -isnot [string]) { $script:Ef.Old = $src } }
            Set-EfChoices $NewDisk; $rstate = 'pick'
        } elseif ($rstate -in @('pick-convert', 'confirm-convert', 'converting', 'done-convert', 'pick-foreign-to-disk')) {
            # 1359-1365: the first qcow2 in the image list is the source (a convert to VHDX; or written to a disk)
            $script:Ef.FromMode = 'image'
            $im = @($script:Ef.Images | Where-Object { -not $_.Why -and $_.Format -eq 'qcow2' })[0]
            if ($im) { $src = Get-EffigiImageSource -Path $im.Path -NoAttach; if ($src -isnot [string]) { $script:Ef.Old = $src } }
            if ($rstate -eq 'pick-foreign-to-disk') { Set-EfChoices $NewDisk; $rstate = 'pick' }
            else {
                $script:Ef.ToMode = 'image'; $script:Ef.ToFormat = 'vhdx'; $script:Ef.NeedCache = @{}
                $script:Ef.ToVol = @($script:Ef.Volumes | Where-Object { -not (Get-EfVolWhy $_) })[0]
                Set-EfChoices -1
                $sz = $(if ($script:Ef.Old) { [long]$script:Ef.Old.Size } else { [long]0 })
                switch ($rstate) {
                    'pick-convert' { $rstate = 'pick' }
                    'confirm-convert' { $script:Ef.Step = 'confirm'; $rstate = 'none' }
                    'converting' {
                        $script:Ef.Step = 'copying'; $script:Ef.JobStart = (Get-Date).AddSeconds(-95); $rstate = 'none'
                        $script:Ef.Status = [pscustomobject]@{ Phase = 'Converting'; Area = 'qcow2 to vhdx'; Pct = 42; Rescued = [long]($sz * 0.42); Bad = 0; Domain = $sz; Updated = (Get-Date).ToString('o') }
                    }
                    'done-convert' {
                        $script:Ef.Step = 'done'; $rstate = 'none'
                        $cs = @(@{ Step = 'Converted'; Ok = $true; Message = 'into vhdx (VHDX: Windows and Hyper-V); the file takes 182 MB' }, @{ Step = 'Compared'; Ok = $true; Message = 'the result holds the same disk as the source, byte for byte' }, @{ Step = 'Source file'; Ok = $true; Message = 'kept, not changed' })
                        $script:Ef.Status = [pscustomobject]@{ State = 'done'; Message = 'Converted into vhdx and compared: the result holds the same disk as the source. The source file is kept.'; Folder = ((Get-EfRoot) + '\20261204-1530-convert-proxmox-vm101'); Steps = $cs }
                    }
                }
            }
        }
        if ($AutoJob) {
            Start-EfJob
            $until = (Get-Date).AddSeconds(300)
            while ($script:Ef.Step -eq 'copying' -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 100; [System.Windows.Forms.Application]::DoEvents() }
            [System.IO.File]::WriteAllText(($RenderPng + '.state.txt'), ($script:Ef.Step + "`r`n" + $(if ($script:Ef.Status) { [string]$script:Ef.Status.Message } else { '' })))
        } elseif ($script:Ef.Old -and $script:Ef.New) {
            $o = $script:Ef.Old; $dom = @(); foreach ($p in @($o.Partitions)) { if ($p.Kind -ne 'msr') { $dom += , @([long]$p.Offset, [long][Math]::Max([long]$script:EfMiB, [long]($p.Size * $(if ($p.IsNtfs) { 0.45 } else { 1 })))) } }
            $tot = [long]0; foreach ($d in $dom) { $tot += $d[1] }
            $fakeSteps = @(@{ Step = 'New disk ID'; Ok = $true; Message = 'done' }, @{ Step = 'Recovery partition moved to the end of the disk'; Ok = $true; Message = 'done' },
                           @{ Step = 'Partition table check'; Ok = $true; Message = 'no problems found' }, @{ Step = 'Disk switched on'; Ok = $true; Message = 'done' },
                           @{ Step = 'Windows partition made bigger'; Ok = $true; Message = '237.9 GB to 930.3 GB' }, @{ Step = 'Start files written'; Ok = $true; Message = 'done' },
                           @{ Step = 'Damaged files'; Ok = $true; Message = '2 files (list in unreadable-files.txt)' })
            $folder = (Get-EfRoot) + '\20261203-1712-WD10EZEX123456-S6PNNX0T401234'
            switch ($rstate) {
                'done-image' {
                    $script:Ef.Domain = $dom; $script:Ef.Blocks = @($dom | ForEach-Object { , @($_[0], $_[1], '+') }); $script:Ef.Step = 'done'
                    $imgSteps = @(@{ Step = 'Partition table check'; Ok = $true; Message = 'no problems found' }, @{ Step = 'Image file'; Ok = $true; Message = 'an exact copy of the From disk (disk IDs not changed)' },
                                  @{ Step = 'Damaged files'; Ok = $true; Message = 'Every byte that was to be copied was read.' })
                    $script:Ef.Status = [pscustomobject]@{ State = 'done'; Message = ((Format-EfSize $tot) + ' copied.'); Folder = $folder; Steps = $imgSteps }
                }
                'done-everybyte' {
                    $whole = [long]$o.Size
                    $script:Ef.Domain = @(, @([long]0, $whole)); $script:Ef.Blocks = @(@([long]0, [long]($whole / 2), '+'), @([long]($whole / 2), [long]65536, '-'), @([long]($whole / 2 + 65536), [long]($whole / 2 - 65536), '+'))
                    $script:Ef.Step = 'done'
                    $ebSteps = @(@{ Step = 'Unreadable spots filled'; Ok = $true; Message = '64 KB in 1 spot filled with zeros on the To disk' },
                                 @{ Step = 'Hashes of the copy'; Ok = $true; Message = 'SHA-256 and MD5 of the whole copy (in the report)' },
                                 @{ Step = 'Copy kept exactly'; Ok = $true; Message = 'every byte as it was read from the From disk; nothing was changed on the copy afterwards' },
                                 @{ Step = 'Disk kept hidden from Windows'; Ok = $true; Message = 'it stays offline, so Windows does not write to it; TestDisk reads it as it is' },
                                 @{ Step = 'Unread areas'; Ok = $true; Message = '64 KB in 1 area (list in unreadable-areas.txt)' },
                                 @{ Step = 'Damaged files'; Ok = $true; Message = '1 file (list in unreadable-files.txt)' })
                    $script:Ef.Status = [pscustomobject]@{ State = 'done'; Message = ((Format-EfSize ($whole - 65536)) + ' copied. 64 KB could not be read: press Files hit by unreadable parts to see which files are damaged.'); Folder = $folder; Steps = $ebSteps }
                }
                'packing-e01' {
                    $script:Ef.Domain = $dom; $script:Ef.Blocks = @($dom | ForEach-Object { , @($_[0], $_[1], '+') }); $script:Ef.Step = 'copying'; $script:Ef.JobStart = (Get-Date).AddSeconds(-612)
                    $script:Ef.Status = [pscustomobject]@{ Phase = 'Packing into E01'; Area = [IO.Path]::GetFileName([string]$script:Ef.New.ImageFile); Pct = 37; Rescued = [long]($o.Size * 0.37); Bad = 0; Domain = [long]$o.Size; Updated = (Get-Date).ToString('o') }
                }
                'done-e01' {
                    $script:Ef.Domain = $dom; $script:Ef.Blocks = @($dom | ForEach-Object { , @($_[0], $_[1], '+') }); $script:Ef.Step = 'done'
                    # a stand-in report file, so the button shows (the real one is written by the worker beside the E01)
                    $rp = Join-Path $script:Work 'render-e01-report.txt'; [IO.File]::WriteAllText($rp, 'EFFIGI E01 REPORT (test render)')
                    $e01Steps = @(@{ Step = 'Partition table check'; Ok = $true; Message = 'no problems found' }, @{ Step = 'Damaged files'; Ok = $true; Message = 'Every byte that was to be copied was read.' },
                                  @{ Step = 'Packed into E01'; Ok = $true; Message = '1 file(s), compression fast' },
                                  @{ Step = 'Checked the E01'; Ok = $true; Message = 'read back whole: SHA-256 9f2c...41ab is what went in; MD5 stored inside 5d41402abc4b2a76b9719d911017c592' },
                                  @{ Step = 'Raw working copy'; Ok = $true; Message = 'deleted' })
                    $script:Ef.Status = [pscustomobject]@{ State = 'done'; Message = ((Format-EfSize $tot) + ' copied. Packed into E01 (1 file(s), 61 MB) and read back: it holds the same disk. MD5 inside the file: 5d41402abc4b2a76b9719d911017c592. The SHA-256 is in the report beside it.'); Folder = $folder; Steps = $e01Steps; Image = [string]$script:Ef.New.ImageFile; E01Report = $rp }
                }
                'packing-zst' {
                    $script:Ef.Domain = $dom; $script:Ef.Blocks = @($dom | ForEach-Object { , @($_[0], $_[1], '+') }); $script:Ef.Step = 'copying'; $script:Ef.JobStart = (Get-Date).AddSeconds(-340)
                    $script:Ef.Status = [pscustomobject]@{ Phase = 'Packing into zstd'; Area = [IO.Path]::GetFileName([string]$script:Ef.New.ImageFile); Pct = 37; Rescued = [long]($o.Size * 0.37); Bad = 0; Domain = [long]$o.Size; Updated = (Get-Date).ToString('o') }
                }
                'done-zst' {
                    $script:Ef.Domain = $dom; $script:Ef.Blocks = @($dom | ForEach-Object { , @($_[0], $_[1], '+') }); $script:Ef.Step = 'done'
                    $rp = Join-Path $script:Work 'render-zstd-report.txt'; [IO.File]::WriteAllText($rp, 'EFFIGI ZSTD REPORT (test render)')
                    $zSteps = @(@{ Step = 'Partition table check'; Ok = $true; Message = 'no problems found' }, @{ Step = 'Damaged files'; Ok = $true; Message = 'Every byte that was to be copied was read.' },
                                @{ Step = 'Packed into zstd'; Ok = $true; Message = '61 MB, level normal' },
                                @{ Step = 'Checked the zstd file'; Ok = $true; Message = 'read back whole: it unpacks to the same bytes, SHA-256 9f2c...41ab, the same as what went in' },
                                @{ Step = 'Raw working copy'; Ok = $true; Message = 'deleted' })
                    $script:Ef.Status = [pscustomobject]@{ State = 'done'; Message = ((Format-EfSize $tot) + ' copied. Packed into zstd (61 MB) and read back: it holds the same disk. SHA-256 of the disk inside: 9f2c...41ab. The report is beside the file.'); Folder = $folder; Steps = $zSteps; Image = [string]$script:Ef.New.ImageFile; PackReport = $rp }
                }
                'packing-clonezilla' {
                    $script:Ef.Domain = $dom; $script:Ef.Blocks = @($dom | ForEach-Object { , @($_[0], $_[1], '+') }); $script:Ef.Step = 'copying'; $script:Ef.JobStart = (Get-Date).AddSeconds(-340)
                    $script:Ef.Status = [pscustomobject]@{ Phase = 'Writing the Clonezilla image'; Area = [IO.Path]::GetFileName([string]$script:Ef.New.ImageFile); Pct = 37; Rescued = [long]($o.Size * 0.37); Bad = 0; Domain = [long]$o.Size; Updated = (Get-Date).ToString('o') }
                }
                'done-clonezilla' {
                    $script:Ef.Domain = $dom; $script:Ef.Blocks = @($dom | ForEach-Object { , @($_[0], $_[1], '+') }); $script:Ef.Step = 'done'
                    $cSteps = @(@{ Step = 'Partition table check'; Ok = $true; Message = 'no problems found' }, @{ Step = 'Damaged files'; Ok = $true; Message = 'Every byte that was to be copied was read.' },
                                @{ Step = 'Written as a Clonezilla image'; Ok = $true; Message = '61 MB in 2 partition image(s), zstd level 3' },
                                @{ Step = 'Checked the Clonezilla image'; Ok = $true; Message = 'read back with Effigi''s own reader (every checksum) and every block equal to the raw copy' },
                                @{ Step = 'Raw working copy'; Ok = $true; Message = 'deleted' })
                    $script:Ef.Status = [pscustomobject]@{ State = 'done'; Message = ((Format-EfSize $tot) + ' copied. Written as a Clonezilla image folder (61 MB) and read back: every block equals the raw copy. Experimental support: not yet restored by a real Clonezilla.'); Folder = $folder; Steps = $cSteps; Image = [string]$script:Ef.New.ImageFile }
                }
                'resume' { $script:Ef.Resume = @{ Folder = $folder; Made = (Get-Date).AddHours(-3); Pct = 43; Rescued = [long]($tot * 0.43); Bad = [long]65536; Done = $false } }
                'confirm' { $cc = Get-EfConfirmCode $script:Ef.New; $script:Ef.Code = $cc.Code; $script:Ef.CodeFromSerial = $cc.FromSerial; $script:Ef.Typed = $cc.Code.Substring(0, 3); $script:Ef.Step = 'confirm' }
                'countdown' { $script:Ef.Count = 7; $script:Ef.Step = 'countdown' }
                'copying' {
                    $script:Ef.Domain = $dom; $bl = @()
                    foreach ($d in $dom) { $cut = [long]($d[1] * 0.6); $bl += , @($d[0], $cut, '+'); $bl += , @(($d[0] + $cut), [long]([Math]::Max([double]65536, $d[1] * 0.01)), '-') }
                    $script:Ef.Blocks = $bl; $script:Ef.Step = 'copying'; $script:Ef.JobStart = (Get-Date).AddSeconds(-2471)
                    $script:Ef.Status = [pscustomobject]@{ Phase = 'Copying'; Area = 'Partition 3 (Data, NTFS)'; Pct = 58; Rescued = [long]($tot * 0.57); Bad = [long]1310720; Domain = $tot; Updated = (Get-Date).ToString('o') }
                }
                'quiet' { $script:Ef.Domain = $dom; $script:Ef.Blocks = @(, @($dom[0][0], [long]($dom[0][1] * 0.3), '+')); $script:Ef.Step = 'quiet'; $script:Ef.Status = [pscustomobject]@{ State = 'quiet'; Message = 'The From disk stopped answering. Let it cool for some minutes, then press Go on: the copy goes on from where it stopped.'; Folder = $folder; Steps = @() } }
                'done' {
                    # 1511: the To disk as the re-read after the copy finds it (made up here: the From disk's partitions)
                    if (-not $script:Ef.New.IsImageTarget) { $script:Ef.New.Partitions = @($o.Partitions); $script:Ef.New.Style = $o.Style; $script:Ef.New.TableNote = '' }
                    $script:Ef.Domain = $dom; $script:Ef.Blocks = @($dom | ForEach-Object { , @($_[0], $_[1], '+') }); $script:Ef.Step = 'done'; $script:Ef.Status = [pscustomobject]@{ State = 'done'; Message = ((Format-EfSize $tot) + ' copied. 64 KB could not be read: press Files hit by unreadable parts to see which files are damaged.'); Folder = $folder; Steps = $fakeSteps } }
                'failed' { $script:Ef.Step = 'failed'; $script:Ef.Status = [pscustomobject]@{ State = 'failed'; Message = 'Disk 2 changed since it was picked (was a disk plugged in or out?). Nothing was done.'; Folder = ''; Steps = @() } }
            }
        }
        Show-EfAll
        [System.Windows.Forms.Application]::DoEvents()
        # for the tests: what was chosen and said (1500-1511)
        $col = {
            param($l)
            @(foreach ($k in @($l.Controls)) {
                if ($k.Tag -is [hashtable] -and $k.Tag.ContainsKey('IdcCard')) { 'card ' + [string]$k.Tag.Disk.Number + $(if ($k.Tag.Off) { ' off' } else { '' }) + $(if ($k.Tag.Chosen) { ' chosen' } else { '' }) }
                elseif ($k -is [System.Windows.Forms.Button]) { 'button ' + $k.Text }
                elseif ($k -is [System.Windows.Forms.Label]) { 'text ' + ($k.Text -replace "`r`n", ' | ') }
            }) -join ' || '
        }
        $bp = Get-EfBackPlan
        # the band's buttons and named boxes, for the tests
        $bandAll = New-Object System.Collections.Generic.List[string]
        $walk = { param($ctl) foreach ($k in @($ctl.Controls)) { if ($k -is [System.Windows.Forms.Button]) { $bandAll.Add('button ' + $k.Text) } elseif ($k -is [System.Windows.Forms.TextBox] -and $k.Name) { $bandAll.Add('box ' + $k.Name + '=' + ($k.Text -replace '[\r\n]+', ' ')) }; if ($k.Controls.Count) { & $walk $k } } }
        & $walk $script:Band
        $nd = $script:Ef.ToNeed
        $info = @(('ewf=' + (Get-EfToFormat) + ' | ' + [string]$script:Ef.Ewf.Compression + ' | ' + [string]$script:Ef.Ewf.Segment + ' | need ' + $(if ($nd) { [string]$nd.Bytes + ' work ' + [string]$nd.Work } else { '-' })),
                  ('pack=' + [string](Test-EfPackTo) + ' | ' + [string]$script:Ef.Pack.Level + ' | direct ' + [string](Test-EfPackDirect)),
                  ('formats=' + (@(Get-EfFormats) -join ',')), ('variant=' + (Get-EfToVariant)), ('rows=' + (@(Get-EfEwfRows) -join ' / ')),('oldformat=' + $(if ($script:Ef.Old) { [string]$script:Ef.Old.ImageFormat } else { '-' })),('topath=' + [string]$script:Ef.ToPath), ('step=' + [string]$script:Ef.Step),
                  ('resume=' + $(if ($script:Ef.Resume) { [string]$script:Ef.Resume.Folder } else { '-' })), ('band=' + ($bandAll.ToArray() -join ' || ')),('old=' + $(if ($script:Ef.Old) { [string]$script:Ef.Old.Number } else { '-' })), ('new=' + $(if ($script:Ef.New -and -not $script:Ef.New.IsImageTarget) { [string]$script:Ef.New.Number } else { '-' })),
                  ('hand=' + $(if ($script:Ef.Hand) { [string]$script:Ef.Hand.State + ' | ' + [string]$script:Ef.Hand.Line } else { '-' })), ('note=' + [string]$script:Ef.Note),
                  ('everybyte=' + [string](Test-EfEveryByte) + ' offered ' + [string](Test-EfEveryByteOffered) + $(if ($script:Ef.Job) { ' job ' + [string]$script:Ef.Job.EveryByte } else { '' })),
                  ('back=' + (Get-EfBackText)), ('plan=' + $bp.Action + ' | ' + $bp.Text), ('noback=' + (Get-EfNoBackText)),
                  ('from=' + (& $col $script:FromList)), ('to=' + (& $col $script:ToList)),
                  ('win=' + ((@($script:Ef.WinLines.Keys | Sort-Object | ForEach-Object { [string]$_ + ': ' + $script:Ef.WinLines[$_] })) -join ' | ')))
        [System.IO.File]::WriteAllText(($RenderPng + '.info.txt'), ($info -join "`r`n"))
        $wd = $form.Width; $ht = $form.Height
        $bmp = New-Object System.Drawing.Bitmap($wd, $ht)
        $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $wd, $ht)))
        $bmp.Save($RenderPng, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
      } catch { [System.IO.File]::WriteAllText(($RenderPng + '.error.txt'), ($_ | Out-String) + $_.ScriptStackTrace) }
      $form.Close()
    })
    [void]$form.ShowDialog(); "wrote $RenderPng"; return
}

[void]$form.ShowDialog()
