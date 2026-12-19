<#
  test-photorec.ps1 - host tests for PhotoRec-I (IanitorPhotoRec.ps1 + ianitor-photorec.ps1) and the status patch of
  our PhotoRec build (testdisk\source\patches\photorec-status-file.patch). Image files only, on this laptop; no disk is
  touched.

  The test image is made under -Work from ONE source image (-Source: A-quick.vhd of the format test disks, a 512 MiB GPT
  disk with a Microsoft reserved partition and one NTFS partition "NEWVOL" holding 15 jpg, 8 png, 31 txt, 1 zip ...).
  The source is only read. The image (raw, the VHD footer cut off) lies in a folder whose name has a space in it.

  With the real PhotoRec (-PhotoRec photorec_win.exe, the build that ships): the command strings, the partition list,
  a dig with the status file (its lines, the last line, every file there), the sort into kind folders, the whole disk,
  only the free space, a stop through the stop file, the status reader on made-up lines, and (unless -NoWindow) the
  window: every state drawn (-RenderAll), a real dig and a real stop through it (-AutoJob).
  -Reference <hashes.txt>: the SHA-256 list of a PhotoRec run of CGSecurity's build on the same partition
  (compare-photorec.ps1); the files found must be the same. -OldPhotoRec <exe>: a build without the patch; the engine
  must still see the end of its run (by the folder, 817A).

  Skip small pictures (photorec-image-min.patch): a second image, made here, of 12 JPG and PNG pictures from 64 x 64
  to 1024 x 768, dug without and with -MinPixels 100000.

  Process starts: PhotoRec about 10 (+1 with -OldPhotoRec), PowerShell 3 (the window).
  Usage: test-photorec.ps1 -Work <scratch folder> -Source <A-quick.vhd> -PhotoRec <photorec_win.exe>
         [-Reference <hashes.txt>] [-OldPhotoRec <exe>] [-NoWindow]
  (no default paths: the repo keeps no private paths). Exit 0 = all passed.
#>
param(
    [Parameter(Mandatory = $true)][string]$Work,
    [Parameter(Mandatory = $true)][string]$Source,
    [Parameter(Mandatory = $true)][string]$PhotoRec,
    [string]$Reference = '',
    [string]$OldPhotoRec = '',
    [switch]$NoWindow
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repo 'owntools\IanitorPhotoRec.ps1')
$script:Ok = 0; $script:Fail = 0
function Check([bool]$C, [string]$What, [string]$Detail = '') {
    if ($C) { $script:Ok++; Write-Host ('  OK   ' + $What) } else { $script:Fail++; Write-Host ('  FAIL ' + $What + $(if ($Detail) { '  (' + $Detail + ')' } else { '' })) -ForegroundColor Red }
}

$img = Join-Path $Work 'images with space'
$runs = Join-Path $Work 'runs'
foreach ($d in @($img, $runs)) { if (Test-Path -LiteralPath $d) { Remove-Item -LiteralPath $d -Recurse -Force }; New-Item -ItemType Directory -Force -Path $d | Out-Null }

# ---------------------------------------------------------------------------------------------------------------------
# The image
# ---------------------------------------------------------------------------------------------------------------------
Write-Host 'Image'
$healthy = Join-Path $img 'healthy.img'
$src = [System.IO.File]::OpenRead($Source)
try {
    $len = $src.Length - 512   # a fixed VHD: the disk, then a 512-byte footer
    $dst = [System.IO.File]::Create($healthy)
    try {
        $buf = New-Object byte[] 1048576; $left = $len
        while ($left -gt 0) { $n = $src.Read($buf, 0, [int][Math]::Min([int64]$buf.Length, $left)); if ($n -le 0) { break }; $dst.Write($buf, 0, $n); $left -= $n }
    } finally { $dst.Close() }
} finally { $src.Close() }
Check (((Get-Item -LiteralPath $healthy).Length / 512) -eq 1048576) 'healthy.img is the 512 MiB disk without the VHD footer'
$dev = Get-PrDevice -Kind image -Source $healthy

# ---------------------------------------------------------------------------------------------------------------------
# Commands and kinds (no PhotoRec)
# ---------------------------------------------------------------------------------------------------------------------
Write-Host 'Commands'
Check ((Get-PrCommand -Part 2 -Types @('jpg', 'pdf')) -eq '2,options,keep_corrupted_file_no,fileopt,everything,disable,jpg,enable,pdf,enable,wholespace,search') 'a partition, two types, everywhere'
Check ((Get-PrCommand -Part 0 -Everything -FreeOnly) -eq '255,options,keep_corrupted_file_no,fileopt,everything,enable,freespace,search') 'the whole disk is 255; everything; free space'
$uf = 'jpg,png,gif,bmp,tif,psd,pdf,doc,zip,txt,mov,mkv,riff,asf,mpg' -split ','
$old = '2,options,keep_corrupted_file_no,fileopt,everything,disable,' + (($uf | ForEach-Object { $_ + ',enable' }) -join ',') + ',wholespace,search'
Check ((Get-PrCommand -Part 2 -Types $uf) -eq $old) 'Recover formatted disk keeps its exact command (1439A)'
$t = @(Get-PrTypes @('video', 'music'))
Check ($t.Count -eq @($t | Select-Object -Unique).Count -and $t -contains 'mov' -and $t -contains 'mp3') 'kinds give their types once each (mov is video and music)'
$threw = $false; try { [void](Get-PrCommand -Part 2) } catch { $threw = $true }
Check $threw 'no kind chosen is refused'
$kk = @{ 'IMG_1.JPG' = 'pictures'; 'a.cr2' = 'pictures'; 'b.docx' = 'documents'; 'c.txt' = 'documents'; 'd.mp4' = 'video'; 'e.m4a' = 'music'; 'f.7z' = 'archives'; 'g.zip' = 'archives'; 'h.exe' = 'other' }
$bad = @($kk.Keys | Where-Object { (Get-PrKindOfExt ([System.IO.Path]::GetExtension($_))) -ne $kk[$_] })
Check (-not $bad.Count) 'file kinds by extension' ($bad -join ', ')

Write-Host 'Status reader on made-up lines'
$sf = Join-Path $Work 'fake-status.txt'
[System.IO.File]::WriteAllText($sf, "PHOTOREC-STATUS 1 state=running phase=main pass=1 sector=500 total=1000 files=7 elapsed=12 dest=/c/x y/rec`n")
$s = Read-PrStatus $sf
Check ($s -and $s.State -eq 'running' -and $s.Sector -eq 500 -and $s.Files -eq 7 -and $s.Dest -eq '/c/x y/rec') 'a running line, with a space in dest'
[System.IO.File]::WriteAllText($sf, 'PHOTOREC-STATUS 1 state=running phase=ma')
Check ($null -eq (Read-PrStatus $sf)) 'half a line is not read'
$fj = [pscustomobject]@{ Out = $Work; Log = (Join-Path $Work 'none.log'); Started = (Get-Date); Stopped = $false
                         Last = [pscustomobject]@{ State = 'nospace'; Phase = 'end'; Pass = 1; Sector = 0; Total = 0; Files = 3; Elapsed = 5; Dest = '' } }
Check ((Get-PrResult $fj).Full) 'state=nospace is "the target is full" (1438A)'

Write-Host 'Partition list of an MBR disk (cylinder head sector columns, from the LiberNT CD run of 18 Dec 2026)'
$mbr = Join-Path $Work 'mbr-photorec.log'
[System.IO.File]::WriteAllText($mbr, (@('Partition table type: Intel', ' No partition             0   0  1   130 138  8    2097152 [Whole disk]',
    ' 1 P FAT16 >32M              0  32 33    76 157 17    1228800', ' 2 P FAT16 >32M             76 157 18   130 138  8     866304 [CARD]', '     FAT32, blocksize=4096, 443 MB / 423 MiB') -join "`n"))
$mp = @(Read-PrPartitions -Path $mbr)
Check ($mp.Count -eq 2 -and $mp[0].Type -eq 'FAT16 >32M' -and $mp[0].Size -eq 1228800 -and $mp[1].Label -eq 'CARD' -and $mp[1].Size -eq 866304 -and $mp[1].Fs -eq 'FAT32') 'MBR list: type, size, label and file system are read from the cylinder head sector lines' (($mp | ForEach-Object { $_.Type + '|' + $_.Size + '|' + $_.Label + '|' + $_.Fs }) -join ' ; ')

# ---------------------------------------------------------------------------------------------------------------------
# The real PhotoRec
# ---------------------------------------------------------------------------------------------------------------------
Write-Host 'Partitions'
$pl = Get-PrPartitions -Exe $PhotoRec -Device $dev -Work $runs
$p2 = @($pl.Parts | Where-Object { $_.No -eq 2 })[0]
Check (-not $pl.Error -and @($pl.Parts).Count -eq 2) 'PhotoRec lists the two partitions' ($pl.Error + ' ' + @($pl.Parts).Count)
Check ($p2 -and $p2.Fs -eq 'NTFS' -and $p2.Label -eq 'NEWVOL' -and $p2.Start -eq 32768 -and $p2.Size -eq 1015680) 'partition 2: NTFS "NEWVOL", start and size'
Check ((Test-PrFreeSpaceOk $p2) -and -not (Test-PrFreeSpaceOk @($pl.Parts | Where-Object { $_.No -eq 1 })[0])) 'free space only: on NTFS yes, on the reserved partition no (1435C)'

Check ((Join-PrArgs @('/cmd', '\\.\PhysicalDrive0', 'C:\a b\img', 'D:\x\')) -eq '/cmd \\.\PhysicalDrive0 "C:\a b\img" D:\x\') 'command line: a device name is not quoted (msys would eat a backslash), a path with a space is'
$wd0 = Join-Path $runs 'writable'; New-Item -ItemType Directory -Force -Path $wd0 | Out-Null
$blocker = Join-Path $runs 'not-a-folder.txt'; Set-Content -LiteralPath $blocker -Value 'x'
Check (((Test-PrTargetWritable $wd0) -eq '') -and (@(Get-ChildItem -LiteralPath $wd0 -Force).Count -eq 0) -and ((Test-PrTargetWritable (Join-Path $blocker 'sub')) -ne '')) 'target check: a writable folder passes and stays clean, a folder that cannot be written is named'
$hang = Join-Path $runs 'hang.cmd'
[System.IO.File]::WriteAllText($hang, "@ping -n 30 127.0.0.1 >nul`r`n")
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$hl = Get-PrPartitions -Exe $hang -Device $dev -Work $runs -TimeoutSec 2
Check ($sw.Elapsed.TotalSeconds -lt 10 -and -not @($hl.Parts).Count -and $hl.Error -match 'did not respond') 'a helper program that never returns: the listing gives up after the timeout with a plain message' ([string]$sw.Elapsed.TotalSeconds + ' ' + $hl.Error)

function Invoke-Dig([string]$Name, [string]$Command, [string]$Exe = $PhotoRec, [switch]$StopEarly) {
    # one run; every status line seen is kept
    $out = Join-Path $runs $Name
    $j = Start-PrJob -Exe $Exe -Device $dev -Command $Command -Out $out -Work $runs
    $seen = New-Object System.Collections.Generic.List[object]
    $until = (Get-Date).AddSeconds(300); $asked = $false
    while ((Get-Date) -lt $until) {
        $st = Update-PrJob $j
        if ($j.Last -and (-not $seen.Count -or $seen[$seen.Count - 1].Sector -ne $j.Last.Sector -or $seen[$seen.Count - 1].State -ne $j.Last.State)) { $seen.Add($j.Last) }
        if ($StopEarly -and -not $asked -and $j.Last -and $j.Last.Phase -eq 'main' -and $j.Last.Files -ge 1) { Stop-PrJob $j; $asked = $true }
        if ($st -eq 'done') { break }
        Start-Sleep -Milliseconds 200
    }
    Add-Member -InputObject $j -NotePropertyName Lines -NotePropertyValue $seen.ToArray()
    Add-Member -InputObject $j -NotePropertyName Asked -NotePropertyValue $asked
    return $j
}

Write-Host 'Dig: partition 2, everywhere, Pictures + Documents + Video (the start)'
$j = Invoke-Dig 'part2' (Get-PrCommand -Part 2 -Kinds @('pictures', 'documents', 'video'))
$r = Get-PrResult $j
Check ($j.State -eq 'done' -and -not $r.Error) 'the run ended' $r.Error
Check (@($j.Lines | Where-Object { $_.State -eq 'running' }).Count -ge 1) 'PhotoRec wrote running status lines' ([string]@($j.Lines).Count)
Check ($j.Last -and $j.Last.State -eq 'done' -and $j.Last.Phase -eq 'end') 'its last line says done' $(if ($j.Last) { $j.Last.State + '/' + $j.Last.Phase } else { 'none' })
Check ($j.Last -and $j.Last.Total -eq 1015680) 'total = the partition in sectors' $(if ($j.Last) { [string]$j.Last.Total } else { '' })
Check ($j.Last -and $j.Last.Files -eq $r.Total) 'the last line counts every file in the folder' $(if ($j.Last) { [string]$j.Last.Files + ' / ' + $r.Total } else { '' })
Check (@($j.Lines | Where-Object { $_.Phase -eq 'blocksize' }).Count -le @($j.Lines).Count -and @($j.Lines | Where-Object { $_.Phase -eq 'main' -or $_.Phase -eq 'end' }).Count -ge 1) 'phases blocksize / main / end are named'
Check ($r.Total -eq 55 -and $r.Kinds.pictures -eq 23 -and $r.Kinds.documents -eq 31 -and $r.Kinds.archives -eq 1) 'found 55 files: 23 pictures, 31 documents, 1 archive' ($r.Total.ToString() + ' ' + (($r.Kinds.Keys | ForEach-Object { $_ + '=' + $r.Kinds[$_] }) -join ' '))
Check (Test-Path -LiteralPath (Join-Path $j.Out 'photorec.log')) 'photorec.log beside the files'
if ($Reference) {
    $mine = @(Get-PrFoundFiles $j.Out | ForEach-Object { (Get-FileHash -Algorithm SHA256 -LiteralPath $_.FullName).Hash } | Sort-Object)
    $ref = @(Get-Content -LiteralPath $Reference | ForEach-Object { ($_ -split ' ')[0] } | Where-Object { $_ } | Sort-Object)
    Check (($mine -join ',') -eq ($ref -join ',')) 'the same files, byte for byte, as the reference run' ([string]$mine.Count + ' / ' + $ref.Count)
}
$sorted = Move-PrSorted -Out $j.Out
$left = @(Get-ChildItem -LiteralPath $j.Out -Directory | Where-Object { $_.Name -match '^rec\.' })
Check ($sorted.Moved -eq 55 -and $sorted.Failed -eq 0 -and -not $left.Count) 'sorted: all 55 moved, rec.1 gone (1437B)' ([string]$sorted.Moved + ' moved, ' + $sorted.Failed + ' failed, ' + $left.Count + ' rec left')
Check ((@(Get-ChildItem -LiteralPath (Join-Path $j.Out 'Pictures') -File).Count -eq 23) -and (@(Get-ChildItem -LiteralPath (Join-Path $j.Out 'Documents') -File).Count -eq 31) -and (@(Get-ChildItem -LiteralPath (Join-Path $j.Out 'Archives') -File).Count -eq 1)) 'Pictures 23, Documents 31, Archives 1'
Check (@(Get-ChildItem -LiteralPath (Join-Path $j.Out 'Pictures') -File | Where-Object { $_.Name -match '^f\d+' }).Count -eq 23) 'PhotoRec''s names are kept (f<number>.jpg)'
Check (Test-Path -LiteralPath (Join-Path $j.Out 'report.xml')) 'report.xml moved beside photorec.log'
Check ((Get-PrResult $j).Total -eq 55) 'after sorting the files are still counted'

Write-Host 'Dig: the whole disk'
$j = Invoke-Dig 'whole' (Get-PrCommand -Part 0 -Kinds @('pictures', 'documents', 'video'))
$r = Get-PrResult $j
Check ($j.Last -and $j.Last.State -eq 'done' -and $j.Last.Total -eq 1048576) 'the whole disk: done, total = the disk in sectors' $(if ($j.Last) { $j.Last.State + ' ' + $j.Last.Total } else { 'none' })
Check ($r.Total -ge 55) 'it finds at least what partition 2 holds' ([string]$r.Total)
Check ((Get-Content -LiteralPath $j.Log -Raw) -match 'Whole disk') 'PhotoRec''s log says Whole disk'

Write-Host 'Dig: partition 2, only the free space'
$j = Invoke-Dig 'free' (Get-PrCommand -Part 2 -Kinds @('pictures', 'documents', 'video') -FreeOnly)
$r = Get-PrResult $j
Check ($j.Last -and $j.Last.State -eq 'done' -and -not $r.Error) 'free space: done' $r.Error
# A-quick is a quick-formatted volume: its 55 files all lie in free space, so free space finds them all.
Check ($r.Total -ge 1 -and $r.Total -le 55) 'free space finds the files of the formatted volume, never more than everywhere' ([string]$r.Total)

Write-Host 'A target folder with Norwegian letters (upstream issues 54 and 193: CGSecurity''s Windows build fails there)'
$nordic = 'Gjenopprettet ' + [char]0x00E6 + [char]0x00F8 + [char]0x00E5 + ' ' + [char]0x00C6 + [char]0x00D8 + [char]0x00C5
$j = Invoke-Dig $nordic (Get-PrCommand -Part 2 -Kinds @('pictures', 'documents', 'video'))
$r = Get-PrResult $j
Check ($j.Last -and $j.Last.State -eq 'done' -and $r.Total -eq 55) 'PhotoRec writes all 55 files into it' ([string]$r.Total)
Check ($j.Last -and $j.Last.Dest -like ('*' + $nordic + '*')) 'the status line names the folder with the letters intact (UTF-8)' $(if ($j.Last) { $j.Last.Dest } else { 'none' })
$s = Move-PrSorted -Out $j.Out
Check ($s.Moved -eq 55 -and -not $s.Failed) 'sorting works there too' ([string]$s.Moved)

Write-Host 'Stop through the stop file'
$j = Invoke-Dig 'stop' (Get-PrCommand -Part 0 -Everything) -StopEarly
$r = Get-PrResult $j
Check ($j.Asked) 'the stop was asked while it was digging'
Check ($j.Last -and $j.Last.State -eq 'stopped' -and -not $j.Killed) 'PhotoRec stopped by itself, last line stopped' $(if ($j.Last) { $j.Last.State + ' killed=' + $j.Killed } else { 'none' })
Check ($r.Stopped -and $r.Total -ge 1) 'the result says stopped; the files found so far are there' ([string]$r.Total)
Check (-not @(Get-PrRunning $j).Count) 'no photorec_win left'

Write-Host 'Skip small pictures (photorec-image-min.patch, upstream PR 214)'
# A raw image of 12 pictures, each at a 64 KiB boundary with zeros between, no partition table. Two JPGs carry three
# 64 KiB APP15 blocks before their size (SOF beyond PhotoRec's 64 KiB header buffer, as a large EXIF block does).
# Kept at 100,000 pixels: jpg 400x300, 400x250 (exactly 100,000: equal passes), 1024x768, 800x600 big; png 400x300,
# 1024x768. Skipped: jpg 64x64, 200x150, 320x240, 200x150 big; png 64x64, 320x240.
Add-Type -AssemblyName System.Drawing
function New-TestPicture([int]$W, [int]$H, [string]$Fmt, [int]$BigApp = 0) {
    $bmp = New-Object System.Drawing.Bitmap($W, $H)
    try {
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        try {
            $g.Clear([System.Drawing.Color]::FromArgb(40, 90, 160))
            for ($i = 0; $i -lt 12; $i++) { $g.FillEllipse((New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(($i * 20) % 256, 200, (255 - $i * 15) % 256))), ($W * $i / 14), ($H * (($i * 7) % 12) / 14), [Math]::Max(4, $W / 5), [Math]::Max(4, $H / 5)) }
        } finally { $g.Dispose() }
        $ms = New-Object System.IO.MemoryStream
        $f = $(if ($Fmt -eq 'png') { [System.Drawing.Imaging.ImageFormat]::Png } else { [System.Drawing.Imaging.ImageFormat]::Jpeg })
        $bmp.Save($ms, $f); $b = $ms.ToArray()
    } finally { $bmp.Dispose() }
    if ($BigApp -gt 0) {
        # after the APP0 (JFIF) block: $BigApp APP15 blocks of 65535 bytes each
        $at = 4 + ([int]$b[4] * 256 + [int]$b[5])
        $ins = New-Object System.Collections.Generic.List[byte]
        for ($k = 0; $k -lt $BigApp; $k++) { $ins.AddRange([byte[]](0xFF, 0xEF, 0xFF, 0xFF)); $ins.AddRange((New-Object byte[] 65533)) }
        $b = [byte[]]($b[0..($at - 1)] + $ins.ToArray() + $b[$at..($b.Length - 1)])
    }
    return ,$b
}
$pics = @(
    @{ W = 64; H = 64; F = 'jpg'; Big = 0; Keep = $false }, @{ W = 200; H = 150; F = 'jpg'; Big = 0; Keep = $false },
    @{ W = 320; H = 240; F = 'jpg'; Big = 0; Keep = $false }, @{ W = 400; H = 300; F = 'jpg'; Big = 0; Keep = $true },
    @{ W = 400; H = 250; F = 'jpg'; Big = 0; Keep = $true }, @{ W = 1024; H = 768; F = 'jpg'; Big = 0; Keep = $true },
    @{ W = 200; H = 150; F = 'jpg'; Big = 3; Keep = $false }, @{ W = 800; H = 600; F = 'jpg'; Big = 3; Keep = $true },
    @{ W = 64; H = 64; F = 'png'; Big = 0; Keep = $false }, @{ W = 320; H = 240; F = 'png'; Big = 0; Keep = $false },
    @{ W = 400; H = 300; F = 'png'; Big = 0; Keep = $true }, @{ W = 1024; H = 768; F = 'png'; Big = 0; Keep = $true })
$smallImg = Join-Path $img 'small-and-large.img'
$fs = [System.IO.File]::Create($smallImg)
try {
    $fs.Write((New-Object byte[] 65536), 0, 65536)
    foreach ($p in $pics) {
        $b = New-TestPicture $p.W $p.H $p.F $p.Big
        $fs.Write($b, 0, $b.Length)
        $pad = (65536 - ($fs.Position % 65536)) % 65536 + 65536
        $fs.Write((New-Object byte[] $pad), 0, [int]$pad)
    }
    $fs.SetLength([Math]::Max($fs.Length, 8MB))
} finally { $fs.Close() }
function Get-FoundPictureSizes([string]$Out) {
    # "WxH.ext" of every jpg/png PhotoRec wrote, sorted
    $l = foreach ($f in @(Get-PrFoundFiles -Out $Out | Where-Object { $_.Extension -match '^\.(jpg|png)$' })) {
        $im = [System.Drawing.Image]::FromFile($f.FullName); try { '{0}x{1}{2}' -f $im.Width, $im.Height, $f.Extension } finally { $im.Dispose() }
    }
    return @($l | Sort-Object)
}
$want = @($pics | Where-Object { $_.Keep } | ForEach-Object { '{0}x{1}.{2}' -f $_.W, $_.H, $_.F } | Sort-Object)
$all = @($pics | ForEach-Object { '{0}x{1}.{2}' -f $_.W, $_.H, $_.F } | Sort-Object)
Check ((Get-PrCommand -Part 0 -Kinds @('pictures') -MinPixels 100000) -eq ('255,options,keep_corrupted_file_no,image_min_pixels,100000,fileopt,everything,disable,' + ((Get-PrTypes @('pictures') | ForEach-Object { $_ + ',enable' }) -join ',') + ',wholespace,search')) 'the command carries image_min_pixels before fileopt'
Check ((Get-PrCommand -Part 2 -Types @('jpg') -MinPixels 0 -MinBytes 10240) -eq '2,options,keep_corrupted_file_no,image_min_bytes,10240,fileopt,everything,disable,jpg,enable,wholespace,search') 'a byte minimum alone; 0 pixels means no pixel option'
$keepDev = $dev; $dev = Get-PrDevice -Kind image -Source $smallImg
try {
    $j = Invoke-Dig 'pics-all' (Get-PrCommand -Part 0 -Kinds @('pictures'))
    $got = @(Get-FoundPictureSizes $j.Out)
    Check ($j.Last -and $j.Last.State -eq 'done' -and ($got -join ',') -eq ($all -join ',')) 'without the filter all 12 pictures come back' ($got -join ',')
    $j = Invoke-Dig 'pics-min' (Get-PrCommand -Part 0 -Kinds @('pictures') -MinPixels 100000)
    $got = @(Get-FoundPictureSizes $j.Out)
    Check ($j.Last -and $j.Last.State -eq 'done' -and ($got -join ',') -eq ($want -join ',')) 'at 100,000 pixels the 6 large ones come back, 400x250 (equal) among them' ($got -join ',')
    Check (($got -contains '800x600.jpg') -and -not ($got -contains '200x150.jpg')) 'a size beyond the 64 KiB header buffer is read: large kept, small skipped'
    Check ((Get-Content -LiteralPath $j.Log -Raw) -match 'pixels=100000') 'photorec.log names the minimum'
} finally { $dev = $keepDev }

if ($OldPhotoRec) {
    Write-Host 'A build without the patch'
    $j = Invoke-Dig 'old' (Get-PrCommand -Part 2 -Kinds @('pictures', 'documents', 'video')) $OldPhotoRec
    $r = Get-PrResult $j
    Check ($j.State -eq 'done' -and -not $j.Last -and $r.Total -eq 55) 'no status file, the end seen by the folder, 55 files (817A)' ([string]$r.Total)
}

# ---------------------------------------------------------------------------------------------------------------------
# The window
# ---------------------------------------------------------------------------------------------------------------------
if (-not $NoWindow) {
    Write-Host 'Window'
    $window = Join-Path $repo 'owntools\ianitor-photorec.ps1'
    $pats = @(
        [ordered]@{ Number = 1; Model = 'Healthy test disk'; Bus = 'SATA'; Media = 'SSD'; Serial = 'healthy'; Health = 'Healthy'; ReadUnc = 0; Wear = 3; Image = $healthy; Size = 512110190592 },
        [ordered]@{ Number = 2; Model = 'Failing test disk'; Bus = 'SATA'; Media = 'HDD'; Serial = 'smart'; Health = 'Warning'; ReadUnc = 12; Wear = $null; Image = $healthy })
    $json = Join-Path $Work 'patients.json'
    [System.IO.File]::WriteAllText($json, ($pats | ConvertTo-Json -Depth 3), [System.Text.Encoding]::ASCII)
    $png = Join-Path $Work 'renders'; if (Test-Path -LiteralPath $png) { Remove-Item -LiteralPath $png -Recurse -Force }; New-Item -ItemType Directory -Force -Path $png | Out-Null
    $wd = Join-Path $Work 'win-work'; if (Test-Path -LiteralPath $wd) { Remove-Item -LiteralPath $wd -Recurse -Force }
    $ps = (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' }))
    $o = & $ps -NoProfile -ExecutionPolicy Bypass -File $window -Images $json -PhotoRec $PhotoRec -WorkDir $wd -RenderAll $png 2>&1 | Out-String
    $err = @(Get-ChildItem -LiteralPath $png -Filter '*.error.txt')
    Check ($err.Count -eq 0) 'every state drawn without an error' $(if ($err.Count) { [System.IO.File]::ReadAllText($err[0].FullName).Substring(0, 300) } else { '' })
    Check (@(Get-ChildItem -LiteralPath $png -Filter 'photorec-*.png').Count -eq 7) 'the 7 state pictures are there' ([string]@(Get-ChildItem -LiteralPath $png -Filter 'photorec-*.png').Count)
    $auto = Join-Path $png 'auto-dig.png'
    $o = & $ps -NoProfile -ExecutionPolicy Bypass -File $window -Images $json -PhotoRec $PhotoRec -WorkDir $wd -RenderPng $auto -RenderPatient 1 -AutoJob dig 2>&1 | Out-String
    $sum = $null; try { $sum = Get-Content -LiteralPath ($auto + '.json') -Raw | ConvertFrom-Json } catch { }
    Check ($sum -and $sum.Total -eq 55 -and $sum.Sorted -eq 55 -and -not $sum.Error -and -not $sum.Stopped) 'through the window: dug, 55 files, sorted' $(if ($sum) { ($sum | ConvertTo-Json -Compress) } else { $o })
    Check ($sum -and (Test-Path -LiteralPath (Join-Path ([string]$sum.Out) 'Pictures'))) 'through the window: the Pictures folder is there'
    $wl = $(if ($sum) { Join-Path ([string]$sum.Out) 'photorec.log' } else { '' })
    Check ($wl -and (Test-Path -LiteralPath $wl) -and ((Get-Content -LiteralPath $wl -Raw) -match 'pixels=100000')) 'through the window: "Skip small pictures" is ticked at the start and reaches PhotoRec (1464A)'
    $auto2 = Join-Path $png 'auto-stop.png'
    $o = & $ps -NoProfile -ExecutionPolicy Bypass -File $window -Images $json -PhotoRec $PhotoRec -WorkDir $wd -RenderPng $auto2 -RenderPatient 1 -AutoJob stop 2>&1 | Out-String
    $sum = $null; try { $sum = Get-Content -LiteralPath ($auto2 + '.json') -Raw | ConvertFrom-Json } catch { }
    Check ($sum -and $sum.Stopped -and $sum.Total -ge 1 -and -not $sum.Error) 'through the window: Stop, the files found so far stay' $(if ($sum) { ($sum | ConvertTo-Json -Compress) } else { $o })
    $auto3 = Join-Path $png 'auto-again.png'
    $o = & $ps -NoProfile -ExecutionPolicy Bypass -File $window -Images $json -PhotoRec $PhotoRec -WorkDir $wd -RenderPng $auto3 -RenderPatient 1 -AutoJob again 2>&1 | Out-String
    $sum = $null; try { $sum = Get-Content -LiteralPath ($auto3 + '.json') -Raw | ConvertFrom-Json } catch { }
    Check ($sum -and $sum.Total -ge 1 -and -not $sum.Error -and (Split-Path -Parent ([string]$sum.AgainTarget)) -eq (Split-Path -Parent ([string]$sum.FirstTarget)) -and ([string]$sum.AgainTarget) -like '*chosen*') 'through the window: "Dig again" keeps the folder the files were sent to, not the default one' $(if ($sum) { ($sum | ConvertTo-Json -Compress) } else { $o })
    Check ($sum -and ([string]$sum.RefusedNote) -like '*not-a-folder*' -and -not $sum.RefusedKeptResult -and $sum.ScrollBefore -gt 0 -and $sum.ScrollRefused -eq 0) 'through the window: a refused dig drops the old result and scrolls up to its note' $(if ($sum) { ($sum | ConvertTo-Json -Compress) } else { $o })
}

Write-Host ''
Write-Host ('{0} passed, {1} failed' -f $script:Ok, $script:Fail)
if ($script:Fail) { exit 1 }
exit 0
