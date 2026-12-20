<#
  IanitorEffigiFormats.ps1 - Effigi extended image-format engines (E01/Ex01, packed gz/xz/zst,
  Clonezilla read/write, and Macrium Reflect). PURE LIBRARY: dot-sourced by IanitorEffigi.ps1;
  runs nothing on load and has no window code. PowerShell 5.1, ASCII only.
#>

# ---------------------------------------------------------------------------
# E01 / Ex01 (Expert Witness, EnCase), 9 Dec 2026: 2531A step 3, 2538A, 2539B. The tools are our own build of libewf
# 20260924 from source (effigi\source\BUILD.txt, its libewf section): ewfacquire packs a raw file into an E01, ewfexport unpacks one,
# ewfverify reads one back, ewfinfo tells what is in one. They are msys programs and take /cygdrive/c/... paths only
# (libewf reads C:\... as a relative name: tested 9 Dec). An E01 is recognised by its first bytes, never by its
# ending alone. Tested: the file itself stores MD5 only; SHA-256 is worked out and goes in the report.
# A disk becomes an E01 by way of a raw working copy (ddrescue as always), which is then packed (Erlend, 9 Dec).
# An E01 as the From image is unpacked to a raw working file first (2542A's way).
# ---------------------------------------------------------------------------

$script:EfEwfDir = ''
$script:EfNoEwf = 'The E01 programs (ewfacquire, ewfexport, ewfverify, ewfinfo) are missing from this stick, so E01 files cannot be used. Make the stick again with the Ianitor builder.'
$script:EfEwfOneFile = [long]1125899906842624   # "one file": a segment size no disk reaches (1 PiB; tested 9 Dec)
$script:EfEwfSegments = [ordered]@{ '650 MiB' = [long]681574400; '2 GiB' = [long]2147483648; '4 GiB' = [long]4294967296; 'One file' = $script:EfEwfOneFile }

function Set-EffigiEwf([string]$Dir) { $script:EfEwfDir = $Dir }

function Get-EffigiEwfTools {
    # where the four E01 programs are: the folder set with Set-EffigiEwf, else beside this file (effigi\, where
    # ddrescue and msys-2.0.dll are). @{ Ok; Dir; Acquire; Export; Verify; Info }
    $t = [ordered]@{ Ok = $false; Dir = ''; Acquire = ''; Export = ''; Verify = ''; Info = '' }
    foreach ($d in @($script:EfEwfDir, (Join-Path $PSScriptRoot 'effigi'), (Join-Path $PSScriptRoot 'effigi\ewf'))) {
        if (-not $d -or -not (Test-Path -LiteralPath (Join-Path $d 'ewfacquire.exe'))) { continue }
        $all = $true
        foreach ($k in @(@('Acquire', 'ewfacquire.exe'), @('Export', 'ewfexport.exe'), @('Verify', 'ewfverify.exe'), @('Info', 'ewfinfo.exe'))) {
            $p = Join-Path $d $k[1]
            if (Test-Path -LiteralPath $p) { $t[$k[0]] = (Get-Item -LiteralPath $p).FullName } else { $all = $false }
        }
        if ($all) { $t.Ok = $true; $t.Dir = (Get-Item -LiteralPath $d).FullName; break }
    }
    return [pscustomobject]$t
}

function ConvertTo-EfMsysPath([string]$Path) {
    # C:\a\b -> /cygdrive/c/a/b, the only kind of full path libewf's programs open. '' = no drive letter (a share).
    $full = ''; try { $full = [IO.Path]::GetFullPath($Path) } catch { return '' }
    if ($full -notmatch '^([A-Za-z]):\\(.*)$') { return '' }
    return ('/cygdrive/' + $Matches[1].ToLowerInvariant() + '/' + ($Matches[2] -replace '\\', '/'))
}

function Get-EfHeaderKind([string]$Path) {
    # what a file IS by its first eight bytes, whatever its name says: e01 | ex01 | l01 | lx01 | '' (none of these).
    # (qemu-img calls an E01 "raw" without complaint: FORMATS.md, tested 9 Dec.) Never opens a disk (\\.\...).
    if (-not $Path -or $Path.StartsWith('\\.\')) { return '' }
    # 2536B: also Parallels (hdd), QED, qcow v1, bochs and cloop by their first bytes, and an Apple .dmg by its trailer
    # (the last 512 bytes start with "koly"); an encrypted dmg is 'dmg-encrypted'. A qcow2 file is NOT looked at here.
    $b = New-Object byte[] 512; $n = 0; $tail = $null
    try {
        if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return '' }
        $fs = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
        try {
            $n = $fs.Read($b, 0, 512)
            if ($fs.Length -ge 1024) { $tail = New-Object byte[] 512; [void]$fs.Seek(-512, 'End'); if ($fs.Read($tail, 0, 512) -ne 512) { $tail = $null } }
        } finally { $fs.Close() }
    } catch { return '' }
    if ($n -lt 8) { return '' }
    # 2544A: a Macrium Reflect X file ends in MACRIUM_FILE; it STARTS with a zstd frame, so this comes before the zstd test
    if ($tail -and [Text.Encoding]::ASCII.GetString($tail, 500, 12) -ceq 'MACRIUM_FILE') { return 'mrimgx' }
    # 2541A: gzip (1F 8B 08), xz (FD 37 7A 58 5A 00) and zstd (28 B5 2F FD) by their first bytes, under any name
    if ($b[0] -eq 0x1F -and $b[1] -eq 0x8B -and $b[2] -eq 0x08) { return 'gz' }
    if ($b[0] -eq 0xFD -and $b[1] -eq 0x37 -and $b[2] -eq 0x7A -and $b[3] -eq 0x58 -and $b[4] -eq 0x5A -and $b[5] -eq 0) { return 'xz' }
    if ($b[0] -eq 0x28 -and $b[1] -eq 0xB5 -and $b[2] -eq 0x2F -and $b[3] -eq 0xFD) { return 'zst' }
    $a = [Text.Encoding]::ASCII
    switch (([BitConverter]::ToString($b, 0, 8)) -replace '-', '') {
        '455646090D0AFF00' { return 'e01' }
        '455646320D0A8100' { return 'ex01' }
        '4C5646090D0AFF00' { return 'l01' }
        '4C4546320D0A8100' { return 'lx01' }
    }
    if ($n -ge 16) {
        $h16 = $a.GetString($b, 0, 16)
        if ($h16 -ceq 'WithoutFreeSpace' -or $h16 -ceq 'WithouFreSpacExt') { return 'hdd' }
    }
    if ($b[0] -eq 0x51 -and $b[1] -eq 0x45 -and $b[2] -eq 0x44 -and $b[3] -eq 0) { return 'qed' }
    if ($b[0] -eq 0x51 -and $b[1] -eq 0x46 -and $b[2] -eq 0x49 -and $b[3] -eq 0xFB -and $b[4] -eq 0 -and $b[5] -eq 0 -and $b[6] -eq 0 -and $b[7] -eq 1) { return 'qcow' }   # version 1 (qcow2 is 2 or 3)
    if ($n -ge 64 -and $a.GetString($b, 0, 22) -ceq 'Bochs Virtual HD Image') { return 'bochs' }
    if ($n -ge 80 -and $a.GetString($b, 0, 37) -ceq ('#!/bin/sh' + "`n" + '#V2.0 Format' + "`n" + 'modprobe cloop')) { return 'cloop' }
    if ($tail -and $a.GetString($tail, 0, 4) -ceq 'koly') {
        if ($a.GetString($b, 0, 8) -ceq 'encrcdsa') { return 'dmg-encrypted' }
        return 'dmg'
    }
    return ''
}

function Get-EfSourceFormat([string]$Path) {
    # the format of a file that is READ: an E01, Ex01, Parallels, dmg, QED, qcow v1, bochs or cloop by its bytes under
    # any name, else by the name. An encrypted dmg is kept as 'dmg' (Get-EffigiImageInfo says why it cannot be read).
    if (Test-EfCzDir $Path) { return 'clonezilla' }   # 2543A: a folder with partclone images
    $k = Get-EfHeaderKind $Path
    if ($k -in $script:EfEwf -or $k -in $script:EfByHeader -or $k -in $script:EfPacked) { return $k }
    if ($k -eq 'dmg-encrypted') { return 'dmg' }
    return (Get-EfImageFormat $Path)
}

function Get-EfEwfSaid([string]$Text) {
    # what an E01 program printed, in plain words: the hashes, and the reason when it failed. Bad = it could not read
    # some of the data: libewf's programs say so, go on without it and may still end with code 0 (ewfexport does).
    $r = @{ Md5 = ''; Sha256 = ''; StoredMd5 = ''; Why = ''; Bad = [bool]($Text -match 'Sector validation errors:|Read errors during export:|Errors reading device:') }
    if ($Text -match 'MD5 hash calculated over data:\s+([0-9a-fA-F]{32})') { $r.Md5 = $Matches[1].ToLowerInvariant() }
    if ($Text -match 'SHA256 hash calculated over data:\s+([0-9a-fA-F]{64})') { $r.Sha256 = $Matches[1].ToLowerInvariant() }
    if ($Text -match 'MD5 hash stored in file:\s+([0-9a-fA-F]{32})') { $r.StoredMd5 = $Matches[1].ToLowerInvariant() }
    if ($Text -match 'missing segment file') { $r.Why = 'a part of this E01 is missing (its files .E01, .E02 and so on must all sit in the same folder)' }
    elseif ($Text -match 'Sector validation errors|Read errors during export') { $r.Why = 'the E01 is damaged: some of its blocks fail their own checksum' }
    elseif ($Text -match 'Errors reading device') { $r.Why = 'some of what was to go into it could not be read' }
    elseif ($Text -match 'invalid filenames|no such file') { $r.Why = 'the file could not be opened' }
    else {
        $l = @(($Text -replace "`r", '') -split "`n" | Where-Object { $_ -match '\S' -and $_ -notmatch '^(ewf\w+ \d+|Status:|\s)' })
        if ($l.Count) { $r.Why = ([string]$l[0]).Trim().TrimEnd('.') }
    }
    return $r
}

function Get-EffigiEwfInfo {
    # what ewfinfo says about an E01 / Ex01: @{ Ok; Message; DiskSize; SectorSize; Md5; FormatText; Compression; Case;
    # Evidence; Examiner; Description; Notes; Acquired; Software }. NOT proof that every part is there: ewfinfo answers
    # with parts missing (tested 9 Dec); reading it (ewfexport, ewfverify) is the proof.
    param([Parameter(Mandatory = $true)][string]$Path)
    $i = @{ Ok = $false; Message = ''; DiskSize = [long]0; SectorSize = 512; Md5 = ''; FormatText = ''; Compression = ''; Case = ''; Evidence = ''
            Examiner = ''; Description = ''; Notes = ''; Acquired = ''; Software = '' }
    $t = Get-EffigiEwfTools
    if (-not $t.Ok) { $i.Message = $script:EfNoEwf; return $i }
    $mp = ConvertTo-EfMsysPath $Path
    if (-not $mp) { $i.Message = 'An E01 must be on a drive with a letter (not a network share).'; return $i }
    $r = Invoke-EfNative $t.Info @($mp)
    if ($r.Code -ne 0) { $i.Message = ('This E01 cannot be read: ' + (Get-EfEwfSaid $r.Text).Why + '.'); return $i }
    $map = @{ 'Case number' = 'Case'; 'Evidence number' = 'Evidence'; 'Examiner name' = 'Examiner'; 'Description' = 'Description'; 'Notes' = 'Notes'
              'Acquisition date' = 'Acquired'; 'Software version used' = 'Software'; 'File format' = 'FormatText'; 'Compression level' = 'Compression'; 'MD5' = 'Md5' }
    foreach ($ln in $r.Out) {
        if ($ln -notmatch '^\s+([A-Za-z0-9 ]+?):\s*(.*)$') { continue }
        $k = $Matches[1].Trim(); $v = $Matches[2].Trim()
        if ($map.ContainsKey($k)) { $i[$map[$k]] = $v }
        elseif ($k -eq 'Bytes per sector') { $i.SectorSize = [int]$v }
        elseif ($k -eq 'Media size' -and $v -match '\((\d+) bytes\)') { $i.DiskSize = [long]$Matches[1] }
    }
    $i.Md5 = ([string]$i.Md5).ToLowerInvariant()
    $i.Ok = ($i.DiskSize -gt 0)
    if (-not $i.Ok) { $i.Message = 'This E01 holds no disk Effigi can read.' }
    return $i
}

function Read-EfEwfBytes([string]$Path, [long]$Offset, [int]$Count) {
    # bytes of the disk inside an E01 / Ex01, read by ewfexport into a small temporary file
    $t = Get-EffigiEwfTools; if (-not $t.Ok) { throw $script:EfNoEwf }
    $base = Join-Path ([IO.Path]::GetTempPath()) ('effigi-ewf-' + [guid]::NewGuid().ToString('N'))
    try {
        $r = Invoke-EfNative $t.Export @('-u', '-q', '-f', 'raw', '-o', [string]$Offset, '-B', [string]$Count, '-t', (ConvertTo-EfMsysPath $base), (ConvertTo-EfMsysPath $Path))
        if ($r.Code -ne 0 -or (Get-EfEwfSaid $r.Text).Bad -or -not (Test-Path -LiteralPath ($base + '.raw'))) { throw ('The E01 ' + $Path + ' could not be read: ' + (Get-EfEwfSaid $r.Text).Why + '.') }
        return ,([IO.File]::ReadAllBytes($base + '.raw'))
    } finally { foreach ($x in @('.raw', '.raw.info')) { if (Test-Path -LiteralPath ($base + $x)) { Remove-Item -LiteralPath ($base + $x) -Force -ErrorAction SilentlyContinue } } }
}

function Get-EffigiEwfSegments([string]$First) {
    # every file of one E01 / Ex01: name.E01, .E02 ... (.Ex01, .Ex02 ...), in order. $First need not exist.
    $dir = Split-Path -Parent $First; $base = [IO.Path]::GetFileNameWithoutExtension($First)
    # .E01 to .E99, then .EAA to .EZZ (776 parts; beyond that libewf goes on with .FAA, which Effigi does not follow)
    $rx = $(if ((Get-EfImageFormat $First) -eq 'ex01') { '^\.Ex(\d\d|[A-Z]{2})$' } else { '^\.E(\d\d|(?!XE)[A-Z]{2})$' })
    if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { return @() }
    return @(Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue | Where-Object { $_.BaseName -eq $base -and $_.Extension -match $rx } | Sort-Object Name | ForEach-Object { $_.FullName })
}

function Get-EffigiEwfWorkingPath([string]$First) {
    # the raw working copy a job fills before it is packed into the E01 at $First (deleted once the E01 is proved)
    $full = [IO.Path]::GetFullPath($First)
    return [IO.Path]::Combine([IO.Path]::GetDirectoryName($full), ([IO.Path]::GetFileNameWithoutExtension($full) + '.effigi-working.img'))
}

function ConvertTo-EfEwfText([string]$s, [int]$Max = 200) {
    # a text box's words as one ASCII line that is safe inside a quoted argument
    $x = ((ConvertTo-EfAscii ([string]$s)) -replace '[\r\n\t]+', ' / ' -replace '"', "'").Trim().Trim('/').Trim()
    if ($x.EndsWith('\')) { $x += ' ' }
    if ($x.Length -gt $Max) { $x = $x.Substring(0, $Max) }
    return $x
}

function Get-EffigiEwfPackArgs {
    # ewfacquire: a raw file into an E01 (encase6) or Ex01 (encase7-v2). -Opt: @{ Compression none|fast|best;
    # SegmentBytes; Case; Evidence; Examiner; Description; Notes } (2538A: none required; 2539B). One string, quoted,
    # for Start-Process: an empty box must still be passed (as ""), or libewf writes its own filler word.
    param([Parameter(Mandatory = $true)][string]$From, [Parameter(Mandatory = $true)][string]$To, $Opt, [int]$SectorSize = 512)
    $comp = [string]$Opt.Compression; if ($comp -notin @('none', 'fast', 'best')) { $comp = 'fast' }
    $seg = [long]0; try { $seg = [long]$Opt.SegmentBytes } catch { }
    if ($seg -lt 1MB) { $seg = [long]2147483648 }
    $full = [IO.Path]::GetFullPath($To)
    $target = [IO.Path]::Combine([IO.Path]::GetDirectoryName($full), [IO.Path]::GetFileNameWithoutExtension($full))
    $q = { param([string]$v) '"' + $v + '"' }
    $a = @('-u', '-f', $(if ((Get-EfImageFormat $To) -eq 'ex01') { 'encase7-v2' } else { 'encase6' }), '-c', ('deflate:' + $comp), '-d', 'sha256',
           '-m', 'fixed', '-M', 'physical', '-P', [string]$SectorSize, '-S', [string]$seg)
    foreach ($k in @(@('-C', 'Case'), @('-E', 'Evidence'), @('-e', 'Examiner'), @('-D', 'Description'), @('-N', 'Notes'))) {
        $a += @($k[0], (& $q (ConvertTo-EfEwfText ([string]$Opt.($k[1])) $(if ($k[1] -eq 'Notes') { 1000 } else { 200 }))))
    }
    $a += @('-t', (& $q (ConvertTo-EfMsysPath $target)), (& $q (ConvertTo-EfMsysPath $From)))
    return ($a -join ' ')
}

function Get-EffigiEwfVerifyArgs([string]$First) { return ('-d sha256 "' + (ConvertTo-EfMsysPath $First) + '"') }

function Get-EffigiEwfUnpackArgs([string]$First, [string]$ToRaw) {
    # ewfexport: the whole disk inside an E01 into ONE raw file. $ToRaw must end in .raw (ewfexport adds that itself).
    $base = $ToRaw.Substring(0, $ToRaw.Length - 4)
    return ('-u -f raw -S ' + $script:EfEwfOneFile + ' -t "' + (ConvertTo-EfMsysPath $base) + '" "' + (ConvertTo-EfMsysPath $First) + '"')
}

function Start-EffigiEwf {
    # starts one of the E01 programs hidden; the worker polls it (as for qemu-img). Output to <OutBase>.out.txt / .err.txt
    param([string]$Exe, [string]$ArgLine, [string]$OutBase)
    $p = Start-Process -FilePath $Exe -ArgumentList $ArgLine -NoNewWindow -PassThru -RedirectStandardOutput ($OutBase + '.out.txt') -RedirectStandardError ($OutBase + '.err.txt')
    $null = $p.Handle
    return $p
}

function Read-EffigiEwfPct([string]$OutBase) {
    # the last "Status: at 42%" or "Status: at 8.3%" an E01 program printed, 0..100. ewfexport prints it on stderr.
    foreach ($x in @('.out.txt', '.err.txt')) {
        $t = ''; try { $fs = [IO.File]::Open(($OutBase + $x), 'Open', 'Read', 'ReadWrite'); try { $t = (New-Object IO.StreamReader($fs)).ReadToEnd() } finally { $fs.Close() } } catch { continue }
        $m = [regex]::Matches($t, 'Status: at (\d+(?:\.\d+)?)%')
        if ($m.Count) { return [double]$m[$m.Count - 1].Groups[1].Value }
    }
    return 0.0
}

function Get-EffigiEwfNeed {
    # the room an E01 may take, in bytes: without compression the whole disk; with it, at most the data that goes in
    # (-DataBytes, what the raw copy holds), each plus 1 % and 1 MiB for its tables. An upper bound, never too little.
    param([long]$DiskSize, [long]$DataBytes = -1, [string]$Compression = 'fast')
    $d = $DiskSize; if ($Compression -ne 'none' -and $DataBytes -ge 0 -and $DataBytes -lt $DiskSize) { $d = $DataBytes }
    return [long]($d + [math]::Ceiling($d / 100) + 1MB)
}

function Get-EfEwfToolLine([string]$Exe) {
    if (-not $Exe -or -not (Test-Path -LiteralPath $Exe)) { return 'not found' }
    $v = ''; try { $v = ([string](@((Invoke-EfNative $Exe @('-V')).Out | Where-Object { $_ -match '\S' })[0])).Trim() } catch { }
    return ($v + ', sha256 ' + (Get-FileHash -Algorithm SHA256 -LiteralPath $Exe).Hash)
}

function Get-EffigiEwfReportLines {
    # the E01 part of a report. $R: @{ First; Files; Bytes; Kind e01|ex01; Info (Get-EffigiEwfInfo); Compression;
    # SegmentBytes; Md5; Sha256; Verified; From; ToolLines }
    param($R)
    $L = @()
    $L += ('  File:           ' + $R.First + $(if (@($R.Files).Count -gt 1) { ' and ' + (@($R.Files).Count - 1) + ' more part(s), to ' + [IO.Path]::GetFileName([string]@($R.Files)[-1]) } else { '' }))
    $L += ('  Size on disk:   ' + $R.Bytes + ' bytes (' + (Format-EfSize ([double]$R.Bytes)) + ') in ' + @($R.Files).Count + ' file(s)')
    $L += ('  Format:         ' + $(if ($R.Kind -eq 'ex01') { 'Ex01 (EnCase 7, version 2). EXPERIMENTAL: libewf calls its Ex01 writing work in progress.' } else { 'E01 (EnCase 6)' }))
    $L += ('  Made from:      ' + $R.From)
    $L += ('  Compression:    ' + $R.Compression + '; parts of at most ' + $(if ([long]$R.SegmentBytes -ge $script:EfEwfOneFile) { 'any size (one file)' } else { (Format-EfSize ([double]$R.SegmentBytes)) }))
    $L += ('  Disk inside:    ' + $R.Info.DiskSize + ' bytes, ' + $R.Info.SectorSize + '-byte sectors')
    $none = '(left empty)'
    $L += ('  Case number:    ' + $(if ($R.Info.Case) { $R.Info.Case } else { $none }))
    $L += ('  Evidence number: ' + $(if ($R.Info.Evidence) { $R.Info.Evidence } else { $none }))
    $L += ('  Examiner:       ' + $(if ($R.Info.Examiner) { $R.Info.Examiner } else { $none }))
    $L += ('  Description:    ' + $(if ($R.Info.Description) { $R.Info.Description } else { $none }))
    $L += ('  Notes:          ' + $(if ($R.Info.Notes) { $R.Info.Notes } else { $none }))
    $L += '  (These five are stored inside the E01, as read back from it.)'
    $L += ('  MD5, stored inside the E01:  ' + $(if ($R.Info.Md5) { $R.Info.Md5 } else { '(none)' }))
    $L += ('  SHA-256 of the disk inside:  ' + $R.Sha256 + ' (in this report only: the E01 format as libewf writes it stores MD5 alone)')
    $L += ('  Checked:        ' + $R.Verified)
    foreach ($t in @($R.ToolLines)) { $L += ('  Tool:           ' + $t) }
    return $L
}

function New-EffigiEwfReportText {
    # the text report that goes beside every E01 Effigi makes (2538A): what is inside, the hashes, how it was checked
    param($R, [string]$Started = '', [string]$Ended = '')
    $L = @('EFFIGI E01 REPORT', '=================', 'Made by Effigi in IanitorPE. This is a plain text file; the numbers are exact.', '')
    if ($Started) { $L += ('  Started:        ' + $Started) }
    if ($Ended) { $L += ('  Ended:          ' + $Ended) }
    $L += @(Get-EffigiEwfReportLines $R)
    $L += ''
    $L += 'The E01 tools are libewf 20260924, built from source by the Ianitor project (its author marks the release experimental).'
    return (ConvertTo-EfAscii ((($L -join "`r`n") + "`r`n")))
}

# ---------------------------------------------------------------------------
# Compressed raw images (2540B step 3; 2541A, 2542A; 9 Dec 2026)
# Read: gzip (.NET's GZipStream, no program), xz and zstd (xz.exe / zstd.exe, run hidden, their stdout read as a
# stream). Known by their first bytes, not by the ending alone. A compressed From image is unpacked into a temporary
# raw file by the worker (after the room check), checked, used and deleted. Written: zstd only, as a result: the disk
# goes into a raw file as for any .img, which is then packed (zstd -T0), read back whole (the decompressed bytes
# hashed and compared with the raw file's hash) and the raw working file is deleted (the E01 way).
# No C# (the PE has no compiler for Add-Type): plain .NET calls; an all-zero 1 MiB chunk is skipped with two Linq
# calls instead of a byte loop.
# ---------------------------------------------------------------------------

$script:EfPackDir = ''
$script:EfNoZstd = 'zstd.exe is missing from this stick, so .zst files cannot be read or made. Make the stick again with the Ianitor builder.'
$script:EfNoXz = 'xz.exe is missing from this stick, so .xz files cannot be read. Make the stick again with the Ianitor builder.'
$script:EfPackLevels = [ordered]@{ fast = 1; normal = 3; best = 19 }   # the zstd level behind each button
$script:EfPackSizeCache = @{}

function Set-EffigiPack([string]$Dir) { $script:EfPackDir = $Dir }

function Get-EffigiPackTools {
    # where zstd.exe and xz.exe are: the folder set with Set-EffigiPack, else beside this file (effigi\, effigi\pack).
    # '' = not there. (gzip needs no program.)
    $t = [ordered]@{ Dir = ''; Zstd = ''; Xz = '' }
    foreach ($d in @($script:EfPackDir, (Join-Path $PSScriptRoot 'effigi'), (Join-Path $PSScriptRoot 'effigi\pack'))) {
        if (-not $d) { continue }
        foreach ($k in @(@('Zstd', 'zstd.exe'), @('Xz', 'xz.exe'))) {
            if ($t[$k[0]]) { continue }
            $p = Join-Path $d $k[1]
            if (Test-Path -LiteralPath $p) { $t[$k[0]] = (Get-Item -LiteralPath $p).FullName; if (-not $t.Dir) { $t.Dir = (Get-Item -LiteralPath $d).FullName } }
        }
    }
    return [pscustomobject]$t
}

function Get-EfPackedMagicText([string]$Kind) {
    return @{ gz = 'a gzip file starts with the bytes 1F 8B 08'; xz = 'an xz file starts with FD 37 7A 58 5A 00'; zst = 'a zstd file starts with 28 B5 2F FD' }[$Kind]
}

function Open-EfPackedStream {
    # the decompressed bytes of a gzip / xz / zstd file as a stream: @{ Stream; File; Proc }. Throws the reason.
    param([string]$Path, [string]$Kind)
    if ($Kind -eq 'gz') {
        $fs = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
        try { $gz = New-Object IO.Compression.GZipStream($fs, [IO.Compression.CompressionMode]::Decompress) } catch { $fs.Close(); throw }
        return @{ Stream = $gz; File = $fs; Proc = $null }
    }
    $t = Get-EffigiPackTools
    $exe = $(if ($Kind -eq 'zst') { $t.Zstd } else { $t.Xz })
    if (-not $exe) { throw $(if ($Kind -eq 'zst') { $script:EfNoZstd } else { $script:EfNoXz }) }
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.Arguments = $(if ($Kind -eq 'zst') { '-d -c -q --long=31 -- "' + $Path + '"' } else { '-d -c -q -- "' + $Path + '"' })
    $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
    $p = [Diagnostics.Process]::Start($psi)
    return @{ Stream = $p.StandardOutput.BaseStream; File = $null; Proc = $p }
}

function Close-EfPackedStream {
    # closes what Open-EfPackedStream opened. -Abort: the reading stopped early (the program is ended). @{ Code; Err }
    param($S, [switch]$Abort)
    $r = @{ Code = 0; Err = '' }
    try { $S.Stream.Close() } catch { }
    if ($S.File) { try { $S.File.Close() } catch { } }
    if ($S.Proc) {
        $p = $S.Proc
        try { if (-not $p.HasExited) { if ($Abort) { $p.Kill() } else { [void]$p.WaitForExit(5000); if (-not $p.HasExited) { $p.Kill() } } } } catch { }
        try { $p.WaitForExit() } catch { }
        try { $r.Code = $p.ExitCode } catch { }
        try { $r.Err = ([string]$p.StandardError.ReadToEnd()).Trim() } catch { }
        try { $p.Dispose() } catch { }
    }
    return $r
}

function Read-EfPackedBytes([string]$Path, [long]$Offset, [int]$Count) {
    # bytes of the disk inside a gzip / xz / zstd file, from its start: the stream is read as far as needed and then
    # ended. Far into a big image this would mean unpacking it all, so it is refused beyond 512 MiB.
    $kind = Get-EfSourceFormat $Path
    if ($Offset + $Count -gt 536870912) { throw 'That part of a compressed image is too far in to read without unpacking it.' }
    $s = Open-EfPackedStream $Path $kind
    try {
        $skip = $Offset; $tmp = New-Object byte[] 1048576
        while ($skip -gt 0) { $r = $s.Stream.Read($tmp, 0, [int][math]::Min($skip, $tmp.Length)); if ($r -le 0) { return ,(New-Object byte[] 0) }; $skip -= $r }
        $out = New-Object byte[] $Count; $n = 0
        while ($n -lt $Count) { $r = $s.Stream.Read($out, $n, $Count - $n); if ($r -le 0) { break }; $n += $r }
        if ($n -lt $Count) { $c = New-Object byte[] $n; [Array]::Copy($out, $c, $n); $out = $c }
        return ,$out
    } finally { [void](Close-EfPackedStream $s -Abort) }
}

function New-EfUnpack {
    # a reading pass over a stream: into a file ($Dst, all-zero 1 MiB chunks left as holes) and/or its SHA-256
    param($Src, $Dst = $null, [bool]$Hash = $true)
    return @{ Src = $Src; Dst = $Dst; Sha = $(if ($Hash) { [Security.Cryptography.SHA256]::Create() } else { $null })
              Buf = (New-Object byte[] 1048576); Longs = (New-Object long[] 131072); Done = [long]0; Pending = [long]0; Eof = $false }
}

function Step-EfUnpack($U, [long]$Max) {
    # reads about $Max more bytes (1 MiB at a time); $U.Done counts the bytes read so far
    $start = [long]$U.Done
    while (-not $U.Eof -and ([long]$U.Done - $start) -lt $Max) {
        $n = 0
        while ($n -lt $U.Buf.Length) { $r = $U.Src.Read($U.Buf, $n, $U.Buf.Length - $n); if ($r -le 0) { $U.Eof = $true; break }; $n += $r }
        if ($n -eq 0) { break }
        if ($U.Sha) { [void]$U.Sha.TransformBlock($U.Buf, 0, $n, $null, 0) }
        if ($U.Dst) {
            $zero = $false
            if ($n -eq $U.Buf.Length) {
                [Buffer]::BlockCopy($U.Buf, 0, $U.Longs, 0, $n)
                $zero = (([Linq.Enumerable]::Max([long[]]$U.Longs) -eq 0) -and ([Linq.Enumerable]::Min([long[]]$U.Longs) -eq 0))
            }
            if ($zero) { $U.Pending = [long]$U.Pending + $n }
            else {
                if ([long]$U.Pending -gt 0) { [void]$U.Dst.Seek([long]$U.Pending, [IO.SeekOrigin]::Current); $U.Pending = [long]0 }
                $U.Dst.Write($U.Buf, 0, $n)
            }
        }
        $U.Done = [long]$U.Done + $n
    }
}

function Complete-EfUnpack($U) {
    # the end of a pass: the file gets its length; returns the SHA-256 ('' when no hash was asked for)
    $h = ''
    if ($U.Sha) { [void]$U.Sha.TransformFinalBlock((New-Object byte[] 0), 0, 0); $h = ([BitConverter]::ToString($U.Sha.Hash) -replace '-', '').ToLowerInvariant() }
    if ($U.Dst) { $U.Dst.SetLength([long]$U.Done); $U.Dst.Flush() }
    return $h
}

function Invoke-EfStreamPass {
    # runs a pass to its end: -OnProgress gets the bytes read so far; -ShouldStop true = stop (returns $false)
    param($U, [scriptblock]$OnProgress, [scriptblock]$ShouldStop)
    while (-not $U.Eof) {
        Step-EfUnpack $U 33554432
        if ($OnProgress) { & $OnProgress ([long]$U.Done) }
        if ($ShouldStop -and (& $ShouldStop)) { return $false }
    }
    return $true
}

function Get-EfPackReason([string]$Kind, $Closed, [string]$Fallback) {
    $e = ([string]$Closed.Err); if ($e.Length -gt 200) { $e = $e.Substring(0, 200) }
    if ($e) { return $e }
    return $Fallback
}

function Invoke-EffigiUnpack {
    # a gzip / xz / zstd file unpacked into a raw file (-To; '' = nothing written, only counted and hashed). The pass
    # checks the file's own checksums (gzip CRC, xz CRC/SHA, zstd XXH64). @{ Ok; Stopped; Bytes; Sha256; Message }.
    # The half file is NOT deleted here (the caller knows what to do with it).
    param([Parameter(Mandatory = $true)][string]$From, [string]$Kind = '', [string]$To = '', [scriptblock]$OnProgress, [scriptblock]$ShouldStop)
    $r = @{ Ok = $false; Stopped = $false; Bytes = [long]0; Sha256 = ''; Message = '' }
    if (-not $Kind) { $Kind = Get-EfSourceFormat $From }
    $s = $null; $dst = $null; $u = $null; $closed = $null
    try {
        if ($To) {
            [IO.File]::WriteAllBytes($To, (New-Object byte[] 0))
            try { [void](Set-EfSparse $To) } catch { }   # NTFS: the holes take no room
            $dst = [IO.File]::Open($To, 'Open', 'ReadWrite', 'Read')
        }
        $s = Open-EfPackedStream $From $Kind
        $u = New-EfUnpack $s.Stream $dst $true
        $done = Invoke-EfStreamPass $u $OnProgress $ShouldStop
        if (-not $done) { $r.Stopped = $true; $r.Bytes = [long]$u.Done; return $r }
        $r.Sha256 = Complete-EfUnpack $u; $r.Bytes = [long]$u.Done
        $closed = Close-EfPackedStream $s; $s = $null
        if ([int]$closed.Code -ne 0) { $r.Message = ('the file is damaged or is not a valid ' + $Kind + ' file (' + (Get-EfPackReason $Kind $closed 'the program stopped with an error') + ')'); return $r }
        $r.Ok = $true
    } catch {
        $m = [string]$_.Exception.Message
        if ($s -and $s.Proc) { $closed = Close-EfPackedStream $s -Abort; $s = $null; if ($closed.Err) { $m = $closed.Err } }
        $r.Message = ('the file is damaged or cannot be unpacked (' + $m.TrimEnd('.') + ')')
    } finally {
        if ($s) { [void](Close-EfPackedStream $s -Abort) }
        if ($dst) { try { $dst.Close() } catch { } }
    }
    return $r
}

function Get-EffigiFileSha256 {
    # SHA-256 of a whole file, read once. @{ Ok; Stopped; Sha256; Bytes; Message }
    param([Parameter(Mandatory = $true)][string]$Path, [scriptblock]$OnProgress, [scriptblock]$ShouldStop)
    $r = @{ Ok = $false; Stopped = $false; Sha256 = ''; Bytes = [long]0; Message = '' }
    $fs = $null
    try {
        $fs = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
        $u = New-EfUnpack $fs $null $true
        if (-not (Invoke-EfStreamPass $u $OnProgress $ShouldStop)) { $r.Stopped = $true; $r.Bytes = [long]$u.Done; return $r }
        $r.Sha256 = Complete-EfUnpack $u; $r.Bytes = [long]$u.Done; $r.Ok = $true
    } catch { $r.Message = [string]$_.Exception.Message } finally { if ($fs) { $fs.Close() } }
    return $r
}

function Get-EfPackedSize {
    # how big the disk inside a compressed file is. xz and zstd store it (read with their own listing); gzip stores
    # it mod 4 GiB (exact when no larger size is possible); else the file is read through once. Cached by file.
    # @{ Ok; Size; Exact; Message }
    param([string]$Path, [string]$Kind)
    $fi = Get-Item -LiteralPath $Path
    $key = $fi.FullName.ToLowerInvariant() + '|' + $fi.Length + '|' + $fi.LastWriteTimeUtc.Ticks + '|' + $Kind
    if ($script:EfPackSizeCache.ContainsKey($key)) { return $script:EfPackSizeCache[$key] }
    $r = @{ Ok = $false; Size = [long]0; Exact = $false; Message = '' }
    $t = Get-EffigiPackTools
    if ($Kind -eq 'xz') {
        $o = Invoke-EfNative $t.Xz @('--robot', '--list', $Path)
        if ($o.Code -eq 0) { foreach ($ln in $o.Out) { $f = ([string]$ln) -split "`t"; if ($f[0] -eq 'totals' -and $f.Count -ge 5 -and $f[4] -match '^\d+$' -and [long]$f[4] -gt 0) { $r.Size = [long]$f[4]; $r.Exact = $true; $r.Ok = $true } } }
    } elseif ($Kind -eq 'zst') {
        $o = Invoke-EfNative $t.Zstd @('-lv', $Path)
        if ($o.Code -eq 0 -and $o.Text -match 'Decompressed Size:[^\(]*\((\d+) B\)' -and [long]$Matches[1] -gt 0) { $r.Size = [long]$Matches[1]; $r.Exact = $true; $r.Ok = $true }
    } else {
        $isize = [long]0
        try {
            $fs = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
            try { if ($fs.Length -ge 22) { $b = New-Object byte[] 4; [void]$fs.Seek(-4, [IO.SeekOrigin]::End); [void]$fs.Read($b, 0, 4); $isize = [long][BitConverter]::ToUInt32($b, 0) } } finally { $fs.Close() }
        } catch { }
        # deflate cannot make more than about 1032 bytes from one: when the next possible size (isize + 4 GiB) is more than that, isize is the size
        if ($isize -gt 0 -and ($isize + 4294967296) -gt ([double]$fi.Length * 1032)) { $r.Size = $isize; $r.Exact = $true; $r.Ok = $true }
    }
    if (-not $r.Ok) {
        # the size is not stored (or not certain): read the file through once
        $c = Invoke-EffigiUnpack -From $Path -Kind $Kind
        if (-not $c.Ok) { $r.Message = ('This compressed file cannot be read: ' + $c.Message + '.'); return $r }
        $r.Size = [long]$c.Bytes; $r.Exact = $true; $r.Ok = ($r.Size -gt 0)
        if (-not $r.Ok) { $r.Message = 'This compressed file holds nothing.'; return $r }
    }
    $script:EfPackSizeCache[$key] = $r
    return $r
}

function Get-EffigiPackedInfo {
    # what a gzip / xz / zstd raw image holds: @{ Ok; Message; DiskSize; Exact }. An archive (tar) is refused.
    param([Parameter(Mandatory = $true)][string]$Path, [Parameter(Mandatory = $true)][string]$Kind)
    $r = @{ Ok = $false; Message = ''; DiskSize = [long]0; Exact = $false }
    $tarMsg = 'This is a compressed archive (tar), not a compressed disk image. Effigi cannot use it.'
    if ([IO.Path]::GetFileName($Path) -match '(?i)\.(tar|tgz|txz|tzst|tbz2?)(\.(gz|xz|zst))?$') { $r.Message = $tarMsg; return $r }
    $t = Get-EffigiPackTools
    if ($Kind -eq 'zst' -and -not $t.Zstd) { $r.Message = $script:EfNoZstd; return $r }
    if ($Kind -eq 'xz' -and -not $t.Xz) { $r.Message = $script:EfNoXz; return $r }
    $head = $null
    try { $head = Read-EfPackedBytes $Path 0 512 } catch { $r.Message = ('This compressed file cannot be read: ' + ([string]$_.Exception.Message).TrimEnd('.') + '.'); return $r }
    if ($head.Length -lt 512) { $r.Message = 'This compressed file holds less than one sector: it is not a disk image.'; return $r }
    if ([Text.Encoding]::ASCII.GetString($head, 257, 5) -ceq 'ustar') { $r.Message = $tarMsg; return $r }
    $z = Get-EfPackedSize $Path $Kind
    if (-not $z.Ok) { $r.Message = $z.Message; return $r }
    if ($z.Size % 512 -ne 0) { $r.Message = ('The disk inside is ' + $z.Size + ' bytes, which is not a whole number of 512-byte sectors. It is not a disk image Effigi can use.'); return $r }
    $r.DiskSize = [long]$z.Size; $r.Exact = [bool]$z.Exact; $r.Ok = $true
    return $r
}

function Get-EffigiPackWorkingPath([string]$Zst) {
    # the raw working file a job fills before it is packed into the .zst at $Zst: name.img.zst -> name.effigi-working.img
    $full = [IO.Path]::GetFullPath($Zst)
    $base = [IO.Path]::GetFileNameWithoutExtension($full)
    if ($base -match '(?i)\.img$') { $base = $base.Substring(0, $base.Length - 4) }
    return [IO.Path]::Combine([IO.Path]::GetDirectoryName($full), ($base + '.effigi-working.img'))
}

function Get-EffigiPackUnpackedPath([string]$Packed, [string]$Dir) {
    # where a compressed From image is unpacked to: name.effigi-unpacked.raw
    $base = [IO.Path]::GetFileNameWithoutExtension($Packed)
    if ($base -match '(?i)\.img$') { $base = $base.Substring(0, $base.Length - 4) }
    return (Join-Path $Dir ($base + '.effigi-unpacked.raw'))
}

function Get-EffigiPackArgs {
    # zstd: a raw file into a .zst. All cores (-T0), the picked level; --progress makes it print its percent to stderr
    # even when that is not a console; the file's own XXH64 checksum is on (zstd's default). One string for Start-Process.
    param([Parameter(Mandatory = $true)][string]$From, [Parameter(Mandatory = $true)][string]$To, [string]$Level = 'normal')
    $n = $script:EfPackLevels[$Level]; if (-not $n) { $n = 3 }
    # -o goes before "--": after "--" zstd takes every word as an input file name. -f: never stop to ask on stdin
    # (zstd asks before it overwrites a file, and a hidden zstd that asks waits for ever); the worker has already
    # checked that the result name is free, so the only file -f can overwrite is our own half file.
    return ('--progress -f -T0 -' + $n + ' -o "' + $To + '" -- "' + $From + '"')
}

function Start-EffigiPack {
    # starts zstd hidden, output to <OutBase>.out.txt / .err.txt; the worker polls it
    param([string]$Exe, [string]$ArgLine, [string]$OutBase)
    $p = Start-Process -FilePath $Exe -ArgumentList $ArgLine -NoNewWindow -PassThru -RedirectStandardOutput ($OutBase + '.out.txt') -RedirectStandardError ($OutBase + '.err.txt')
    $null = $p.Handle
    return $p
}

function Read-EffigiPackPct([string]$OutBase) {
    # the last "==> 42%" zstd printed, 0..100
    $t = ''; try { $fs = [IO.File]::Open(($OutBase + '.err.txt'), 'Open', 'Read', 'ReadWrite'); try { $t = (New-Object IO.StreamReader($fs)).ReadToEnd() } finally { $fs.Close() } } catch { return 0.0 }
    $m = [regex]::Matches($t, '==>\s*(\d+)%')
    if (-not $m.Count) { return 0.0 }
    return [double]$m[$m.Count - 1].Groups[1].Value
}

function Get-EffigiPackNeed {
    # the room a .zst may take, in bytes: at most the data that goes in (zstd stores what it cannot shrink, plus a
    # little), plus 1 % and 1 MiB. An upper bound, never too little.
    param([long]$DiskSize, [long]$DataBytes = -1)
    $d = $DiskSize; if ($DataBytes -ge 0 -and $DataBytes -lt $DiskSize) { $d = $DataBytes }
    return [long]($d + [math]::Ceiling($d / 100) + 1MB)
}

function Get-EfPackToolLine([string]$Exe) {
    if (-not $Exe -or -not (Test-Path -LiteralPath $Exe)) { return 'not found' }
    $v = ''; try { $v = ([string](@((Invoke-EfNative $Exe @('-V')).Out | Where-Object { $_ -match '\S' })[0])).Trim() } catch { }
    return ($v + ', sha256 ' + (Get-FileHash -Algorithm SHA256 -LiteralPath $Exe).Hash)
}

function New-EffigiPackReportText {
    # the text report beside every .zst Effigi makes. $R: @{ File; Bytes; From; Level; Sha256; Size; Verified; ToolLines }
    param($R, [string]$Started = '', [string]$Ended = '')
    $L = @('EFFIGI ZSTD REPORT', '==================', 'Made by Effigi in IanitorPE. This is a plain text file; the numbers are exact.', '')
    if ($Started) { $L += ('  Started:        ' + $Started) }
    if ($Ended) { $L += ('  Ended:          ' + $Ended) }
    $L += ('  File:           ' + $R.File)
    $L += ('  Size on disk:   ' + $R.Bytes + ' bytes (' + (Format-EfSize ([double]$R.Bytes)) + ')')
    $L += '  Format:         zstd (a compressed raw disk image; unpack it with zstd -d to get the raw .img)'
    $L += ('  Made from:      ' + $R.From)
    $L += ('  Level:          ' + $R.Level + ' (zstd level ' + $script:EfPackLevels[[string]$R.Level] + ', all cores)')
    $L += ('  Disk inside:    ' + $R.Size + ' bytes')
    $L += ('  SHA-256 of the disk inside:  ' + $R.Sha256)
    $L += ('  Checked:        ' + $R.Verified)
    foreach ($t in @($R.ToolLines)) { $L += ('  Tool:           ' + $t) }
    return (ConvertTo-EfAscii ((($L -join "`r`n") + "`r`n")))
}

# ---------------------------------------------------------------------------------------------------------------
# Clonezilla images (2543A). A Clonezilla image is a folder: one partclone image per partition (image format 0002,
# usually gzip / xz / zstd packed and split into parts name.aa, name.ab ...) and small files that describe the disk
# (sda-pt.sf, sda-mbr, sda-gpt-1st, sda-gpt-2nd ...). Effigi reads it with its own reader of the PUBLISHED layout of
# partclone image format 0002 (partclone's IMAGE_FORMATS.md and header file); nothing of partclone's code is used.
# The disk is rebuilt as a raw working file (the way a gzip / E01 From image is unpacked), every checksum in the
# images is checked, and the job then runs on that file. Read only. EXPERIMENTAL: not yet read against a real
# Clonezilla image.
# ---------------------------------------------------------------------------------------------------------------
$script:EfCzComps = @('gz', 'xz', 'zst')                                                       # compressions that are read
$script:EfCzOtherComps = @('bz2', 'lzo', 'lz4', 'lzma', 'lzip', 'lrz', 'zxc', 'kanzi')         # known, not read
$script:EfCzNoRead = 'Clonezilla images are read as experimental support: Effigi has not yet read an image made by a real Clonezilla.'
$script:EfCrcShift = @{}
$script:EfCzMask = [long]4294967295

function Get-EfCzPartName([string]$Name) {
    # sda1.ext4-ptcl-img.gz.aa -> @{ Dev; Fs; Comp; Seq; Bad }. $null: not a partition image name.
    if ($Name -notmatch '^(?<dev>[^.]+)\.(?<fs>[^.]+)-ptcl-img(?:\.(?<rest>.+))?$') { return $null }
    $o = @{ Dev = $Matches['dev']; Fs = $Matches['fs']; Comp = 'none'; Seq = ''; Bad = ''; Name = $Name }
    $rest = [string]$Matches['rest']
    if ($rest) {
        $t = @($rest.Split('.')); $i = 0
        if ($t[0] -in $script:EfCzComps -or $t[0] -in $script:EfCzOtherComps) { $o.Comp = $t[0]; $i = 1 }
        elseif ($t[0] -notmatch '^[a-z]{2}$') { $o.Comp = $t[0]; $o.Bad = ('a compression Effigi does not know (.' + $t[0] + ')'); return $o }
        if ($t.Count -gt ($i + 1)) { $o.Bad = ('a file name Effigi does not understand (' + $Name + ')'); return $o }
        if ($t.Count -eq ($i + 1)) { if ($t[$i] -match '^[a-z]{2}$') { $o.Seq = $t[$i] } else { $o.Bad = ('a file name Effigi does not understand (' + $Name + ')'); return $o } }
        if ($o.Comp -in $script:EfCzOtherComps) { $o.Bad = ('a .' + $o.Comp + ' compression, which Effigi does not read (it reads gzip, xz and zstd)') }
    }
    return $o
}

function Test-EfCzDir([string]$Path) {
    # a folder that looks like a Clonezilla image: a partition table file or parts/disk, and a partclone image
    try {
        if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Container)) { return $false }
        $n = @(Get-ChildItem -LiteralPath $Path -File -ErrorAction Stop | ForEach-Object { $_.Name })
        $img = @($n | Where-Object { $_ -match '-ptcl-img' })
        if (-not $img.Count) { return $false }
        return [bool](@($n | Where-Object { $_ -match '-pt\.sf$' -or $_ -ceq 'parts' -or $_ -ceq 'disk' }).Count)
    } catch { return $false }
}

function Get-EfCzSeqIndex([string]$Seq) { return (([int][char]$Seq[0] - 97) * 26 + ([int][char]$Seq[1] - 97)) }

function Get-EffigiCzInfo {
    # what a Clonezilla image folder holds: @{ Ok; Message; Disk; Label; Sector; DiskSize; Parts; Table; Notes; Files; PackedBytes; JoinNeed }
    param([Parameter(Mandatory = $true)][string]$Dir)
    $r = @{ Ok = $false; Message = ''; Dir = ''; Disk = ''; Label = ''; Sector = 512; DiskSize = [long]0; Parts = @(); Table = @(); Notes = @(); Files = @{}; PackedBytes = [long]0; JoinNeed = [long]0; LastLba = [long]0 }
    if (-not (Test-Path -LiteralPath $Dir -PathType Container)) { $r.Message = 'The folder is not there.'; return $r }
    $r.Dir = (Get-Item -LiteralPath $Dir).FullName
    $files = @(Get-ChildItem -LiteralPath $r.Dir -File)
    $ptf = @($files | Where-Object { $_.Name -match '-pt\.sf$' })
    if (-not $ptf.Count) { $r.Message = 'This folder has no partition table file (disk-pt.sf), so it is not a Clonezilla image of a whole disk. Effigi reads whole-disk images (savedisk) only.'; return $r }
    if ($ptf.Count -gt 1) { $r.Message = 'This Clonezilla image holds more than one disk (' + (($ptf | ForEach-Object { $_.Name }) -join ', ') + '). Effigi reads images of one disk.'; return $r }
    $disk = $ptf[0].Name.Substring(0, $ptf[0].Name.Length - 6); $r.Disk = $disk
    # ---- the partition table (an sfdisk dump)
    $sf = [IO.File]::ReadAllText($ptf[0].FullName)
    if ($sf -match '(?m)^label:\s*(\w+)') { $r.Label = $Matches[1].ToLowerInvariant() }
    if ($sf -match '(?m)^sector-size:\s*(\d+)') { $r.Sector = [int]$Matches[1] }
    if ($sf -match '(?m)^last-lba:\s*(\d+)') { $r.LastLba = [long]$Matches[1] }
    if ($r.Label -notin @('dos', 'gpt')) { $r.Message = 'The partition table is of a kind Effigi does not read (' + $(if ($r.Label) { $r.Label } else { 'unknown' }) + '). It reads DOS (MBR) and GPT.'; return $r }
    if ($r.Sector -lt 512 -or $r.Sector % 512) { $r.Message = ('The sector size in the partition table is ' + $r.Sector + ', which Effigi cannot use.'); return $r }
    $tab = @()
    foreach ($ln in ($sf -split "`n")) {
        if ($ln -match '^\s*/dev/(\S+)\s*:\s*(.*)$') {
            $nm = $Matches[1]; $rest = $Matches[2]
            if ($rest -match 'start=\s*(\d+)' ) { $st = [long]$Matches[1] } else { continue }
            if ($rest -match 'size=\s*(\d+)') { $sz = [long]$Matches[1] } else { continue }
            $ty = ''; if ($rest -match 'type=\s*([^,\s]+)') { $ty = $Matches[1] }
            $no = 0; if ($nm -match '(\d+)$') { $no = [int]$Matches[1] }
            $tab += [pscustomobject]@{ Dev = $nm; No = $no; Start = $st; Size = $sz; Type = $ty; Boot = ($rest -match 'bootable') }
        }
    }
    if (-not $tab.Count) { $r.Message = 'The partition table file lists no partitions.'; return $r }
    $r.Table = $tab
    # ---- the partition images
    $by = @{}
    foreach ($f in $files) {
        $pn = Get-EfCzPartName $f.Name
        if (-not $pn) { continue }
        if ($pn.Bad) { $r.Message = ($pn.Dev + ' is in ' + $pn.Bad + '. Nothing can be read from this image.'); return $r }
        $k = $pn.Dev + '|' + $pn.Fs + '|' + $pn.Comp
        if (-not $by.ContainsKey($k)) { $by[$k] = @{ Dev = $pn.Dev; Fs = $pn.Fs; Comp = $pn.Comp; Items = @() } }
        $by[$k].Items += [pscustomobject]@{ Seq = [string]$pn.Seq; Idx = $(if ($pn.Seq) { Get-EfCzSeqIndex $pn.Seq } else { 0 }); File = $f }
    }
    $devs = @{}; foreach ($k in $by.Keys) { if ($devs.ContainsKey($by[$k].Dev)) { $r.Message = ('There is more than one image for ' + $by[$k].Dev + '.'); return $r }; $devs[$by[$k].Dev] = 1 }
    if (-not $by.Count) { $r.Message = 'This folder has no partclone image files (name.fs-ptcl-img...).'; return $r }
    $parts = @()
    foreach ($k in @($by.Keys | Sort-Object)) {
        $g = $by[$k]; $items = @($g.Items)
        $withSeq = @($items | Where-Object { $_.Seq }); $noSeq = @($items | Where-Object { -not $_.Seq })
        if ($withSeq.Count -and $noSeq.Count) { $r.Message = ('The image of ' + $g.Dev + ' is a mix of a whole file and parts.'); return $r }
        if ($noSeq.Count -gt 1) { $r.Message = ('There is more than one file for the image of ' + $g.Dev + '.'); return $r }
        $sorted = @($items | Sort-Object -Property Idx)
        if ($withSeq.Count) {
            for ($i = 0; $i -lt $sorted.Count; $i++) {
                if ([int]$sorted[$i].Idx -ne $i) { $r.Message = ('A part of the image of ' + $g.Dev + ' is missing: after ' + $(if ($i) { $sorted[$i - 1].File.Name } else { 'nothing' }) + ' comes ' + $sorted[$i].File.Name + '.'); return $r }
            }
        }
        $row = @($tab | Where-Object { $_.Dev -ceq $g.Dev })[0]
        if (-not $row) { $r.Message = ('There is an image of ' + $g.Dev + ', but the partition table has no such partition (a logical volume, or an image of something else). Effigi cannot place it on the disk.'); return $r }
        $bytes = [long]0; foreach ($s in $sorted) { $bytes += [long]$s.File.Length }
        $r.PackedBytes += $bytes
        if ($sorted.Count -gt 1 -and $g.Comp -ne 'none' -and $bytes -gt $r.JoinNeed) { $r.JoinNeed = $bytes }
        $parts += [pscustomobject]@{ Dev = $g.Dev; Fs = $g.Fs; Comp = $g.Comp; Files = @($sorted | ForEach-Object { $_.File.FullName }); Bytes = $bytes; Start = [long]$row.Start; Size = [long]$row.Size; No = $row.No }
    }
    $r.Parts = @($parts | Sort-Object { [long]$_.Start })
    $withImg = @{}; foreach ($p in $r.Parts) { $withImg[$p.Dev] = 1 }
    foreach ($t in $tab) { if (-not $withImg.ContainsKey($t.Dev)) { $r.Notes += ($t.Dev + ' has no image (swap, extended or skipped): it is left empty') } }
    # ---- the files that describe the disk
    foreach ($kv in @(@('Mbr', ($disk + '-mbr')), @('Gpt1', ($disk + '-gpt-1st')), @('Gpt2', ($disk + '-gpt-2nd')), @('Hidden', ($disk + '-hidden-data-after-mbr')), @('Parted', ($disk + '-pt.parted')))) {
        $f = @($files | Where-Object { $_.Name -ceq $kv[1] })[0]
        if ($f) { $r.Files[$kv[0]] = $f.FullName }
    }
    if ($r.Label -eq 'dos' -and -not $r.Files.Mbr) { $r.Message = ('This image has no ' + $disk + '-mbr file, so the partition table of the disk cannot be rebuilt.'); return $r }
    if ($r.Label -eq 'gpt' -and -not $r.Files.Gpt1) { $r.Message = ('This GPT image has no ' + $disk + '-gpt-1st file, so the partition table of the disk cannot be rebuilt.'); return $r }
    if ($r.Label -eq 'gpt' -and -not $r.Files.Gpt2) { $r.Notes += ('no ' + $disk + '-gpt-2nd: the backup copy of the GPT at the end of the disk is not rebuilt') }
    # ---- the size of the disk
    $ss = [long]$r.Sector; $end = [long]0
    foreach ($t in $tab) { if (([long]$t.Start + [long]$t.Size) -gt $end) { $end = [long]$t.Start + [long]$t.Size } }
    $secs = $end
    if ($r.Label -eq 'gpt') { $secs = [Math]::Max($end + 33, $r.LastLba + 34) }
    if ($r.Files.Parted) {
        try { $pt = [IO.File]::ReadAllText($r.Files.Parted); if ($pt -match '(?m)^Disk\s+/dev/\S+:\s*(\d+)s') { if ([long]$Matches[1] -gt $secs) { $secs = [long]$Matches[1] } } } catch { }
    }
    $r.DiskSize = [long]($secs * $ss)
    foreach ($k in @('Mbr', 'Gpt1', 'Gpt2', 'Hidden')) {
        if ($r.Files[$k]) {
            $len = [long](Get-Item -LiteralPath $r.Files[$k]).Length
            $firstStart = [long]($r.Parts | ForEach-Object { $_.Start } | Measure-Object -Minimum).Minimum
            if ($k -eq 'Mbr' -and $len -gt 512) { $r.Message = ($disk + '-mbr is ' + $len + ' bytes: more than one sector.'); return $r }
            if ($k -in @('Gpt1', 'Gpt2', 'Hidden') -and $len -gt ($ss * [Math]::Max(34, $firstStart))) { $r.Message = ($r.Files[$k] + ' is larger than the space before the first partition.'); return $r }
            if ($len -gt $r.DiskSize) { $r.Message = ($r.Files[$k] + ' is larger than the disk.'); return $r }
        }
    }
    $r.Ok = $true
    return $r
}

function Get-EfCrc0([byte[]]$Buf, [int]$Off, [long]$Count) {
    # the plain CRC-32 (zlib's crc32 of the bytes from 0) of a range. .NET's own gzip code computes it as the
    # trailer of a gzip file; written "stored" (no compression) it is fast. No compiler needed.
    $ms = New-Object IO.MemoryStream
    $gz = New-Object IO.Compression.GZipStream($ms, [IO.Compression.CompressionLevel]::NoCompression, $true)
    $done = [long]0
    while ($done -lt $Count) {
        $n = [int][Math]::Min(4194304, $Count - $done)
        $gz.Write($Buf, [int]($Off + $done), $n); $done += $n
        if ($ms.Length -gt 8388608) { $ms.SetLength(0) }
    }
    $gz.Close()
    $a = $ms.ToArray()
    return [long][BitConverter]::ToUInt32($a, $a.Length - 8)
}

function Get-EfCrcTimes([long[]]$Mat, [long]$Vec) {
    $s = [long]0; $i = 0
    while ($Vec -ne 0) { if ($Vec -band 1) { $s = $s -bxor $Mat[$i] }; $Vec = $Vec -shr 1; $i++ }
    return $s
}

function Get-EfCrcShiftSlow([long]$Crc, [long]$Len) {
    # the CRC of $Crc followed by $Len zero bytes (zlib's crc32_combine without its last xor)
    if ($Len -le 0) { return $Crc }
    $odd = New-Object 'long[]' 32; $even = New-Object 'long[]' 32
    $odd[0] = [long]3988292384; $row = [long]1
    for ($n = 1; $n -lt 32; $n++) { $odd[$n] = $row; $row = $row -shl 1 }
    for ($n = 0; $n -lt 32; $n++) { $even[$n] = Get-EfCrcTimes $odd $odd[$n] }
    for ($n = 0; $n -lt 32; $n++) { $odd[$n] = Get-EfCrcTimes $even $even[$n] }
    do {
        for ($n = 0; $n -lt 32; $n++) { $even[$n] = Get-EfCrcTimes $odd $odd[$n] }
        if ($Len -band 1) { $Crc = Get-EfCrcTimes $even $Crc }
        $Len = $Len -shr 1
        if ($Len -eq 0) { break }
        for ($n = 0; $n -lt 32; $n++) { $odd[$n] = Get-EfCrcTimes $even $even[$n] }
        if ($Len -band 1) { $Crc = Get-EfCrcTimes $odd $Crc }
        $Len = $Len -shr 1
    } while ($Len -ne 0)
    return $Crc
}

function Get-EfCrcShift([long]$Crc, [long]$Len) {
    # the same, fast for a length used again and again: the operator for that length is worked out once
    if (-not $script:EfCrcShift.ContainsKey($Len)) {
        $m = New-Object 'long[]' 32
        for ($i = 0; $i -lt 32; $i++) { $m[$i] = Get-EfCrcShiftSlow ([long]1 -shl $i) $Len }
        $script:EfCrcShift[$Len] = $m
    }
    return (Get-EfCrcTimes $script:EfCrcShift[$Len] $Crc)
}

function Open-EfCzSource($P, [string]$JoinDir) {
    # the bytes of one partition image, unpacked: parts of a gzip / xz / zstd image are joined into one file first
    $s = @{ Kind = [string]$P.Comp; Files = @($P.Files); Idx = 0; Cur = $null; S = $null; Join = '' }
    if ($s.Kind -eq 'none') { return $s }
    $path = $s.Files[0]
    if ($s.Files.Count -gt 1) {
        $dir = $JoinDir; if (-not $dir) { $dir = [IO.Path]::GetTempPath() }
        $s.Join = Join-Path $dir ($P.Dev + '.effigi-join.tmp'); $path = $s.Join
        $o = [IO.File]::Create($s.Join)
        try {
            $buf = New-Object byte[] 4194304
            foreach ($f in $s.Files) {
                $i = [IO.File]::Open($f, 'Open', 'Read', 'ReadWrite')
                try { while (($n = $i.Read($buf, 0, $buf.Length)) -gt 0) { $o.Write($buf, 0, $n) } } finally { $i.Close() }
            }
        } finally { $o.Close() }
    }
    try { $s.S = Open-EfPackedStream $path $s.Kind } catch { Close-EfCzSource $s -Abort | Out-Null; throw }
    return $s
}

function Read-EfCzBytes($Src, [byte[]]$Buf, [int]$Off, [int]$Count) {
    $n = 0
    while ($n -lt $Count) {
        if ($Src.Kind -eq 'none') {
            if (-not $Src.Cur) { if ($Src.Idx -ge $Src.Files.Count) { break }; $Src.Cur = [IO.File]::Open($Src.Files[$Src.Idx], 'Open', 'Read', 'ReadWrite'); $Src.Idx++ }
            $r = $Src.Cur.Read($Buf, ($Off + $n), ($Count - $n))
            if ($r -le 0) { $Src.Cur.Close(); $Src.Cur = $null; continue }
        } else {
            $r = $Src.S.Stream.Read($Buf, ($Off + $n), ($Count - $n))
            if ($r -le 0) { break }
        }
        $n += $r
    }
    return $n
}

function Close-EfCzSource($Src, [switch]$Abort) {
    # @{ Code; Err } of the unpacking program (0 for gzip / none)
    $r = @{ Code = 0; Err = '' }
    if ($Src.Cur) { try { $Src.Cur.Close() } catch { } }
    if ($Src.S) { $r = Close-EfPackedStream $Src.S -Abort:$Abort }
    if ($Src.Join -and (Test-Path -LiteralPath $Src.Join)) { try { Remove-Item -LiteralPath $Src.Join -Force } catch { } }
    return $r
}

function Get-EfCzRuns([byte[]]$Bm, [long]$Total) {
    # the runs of used blocks in a partclone bitmap (one bit a block, the lowest bit first): @{ Start; Len; Used }
    $st = New-Object 'Collections.Generic.List[long]'; $ln = New-Object 'Collections.Generic.List[long]'
    $in = $false; $rs = [long]0; $used = [long]0
    for ($bi = 0; $bi -lt $Bm.Length; $bi++) {
        $b = $Bm[$bi]
        if ($b -eq 0) { if ($in) { $e = [long]$bi * 8; $st.Add($rs); $ln.Add($e - $rs); $used += ($e - $rs); $in = $false }; continue }
        if ($b -eq 255) { if (-not $in) { $rs = [long]$bi * 8; $in = $true }; continue }
        for ($k = 0; $k -lt 8; $k++) {
            $idx = [long]$bi * 8 + $k
            if (($b -shr $k) -band 1) { if (-not $in) { $rs = $idx; $in = $true } }
            elseif ($in) { $st.Add($rs); $ln.Add($idx - $rs); $used += ($idx - $rs); $in = $false }
        }
    }
    if ($in) { $e = [long]$Bm.Length * 8; $st.Add($rs); $ln.Add($e - $rs); $used += ($e - $rs) }
    # bits past the last block are not blocks
    $over = [long]0
    if ($st.Count -and ($st[$st.Count - 1] + $ln[$ln.Count - 1]) -gt $Total) {
        $last = $st.Count - 1; $over = ($st[$last] + $ln[$last]) - $Total
        if ($over -ge $ln[$last]) { $over = $ln[$last]; $st.RemoveAt($last); $ln.RemoveAt($last) } else { $ln[$last] = $ln[$last] - $over }
        $used -= $over
    }
    return @{ Start = $st; Len = $ln; Used = $used }
}

function Restore-EfCzPartition {
    # one partclone image (format 0002) written into the raw file at the partition's start, every checksum checked.
    # @{ Ok; Stopped; Message; Fs; Ver; Total; Used; BlockSize; Strips; NoLastSum }
    # -Cmp (2550A-2553B, a Clonezilla image Effigi has just written): nothing is written; every used block is compared with
    # the same bytes of the raw file -Cmp (a read stream) instead
    param($P, $Dst, [long]$PartBytes, [string]$JoinDir, [scriptblock]$OnProgress, [scriptblock]$ShouldStop, $Cmp = $null)
    $r = @{ Ok = $false; Stopped = $false; Message = ''; Fs = ''; Ver = ''; Total = [long]0; Used = [long]0; BlockSize = 0; Strips = [long]0; NoLastSum = $false }
    $src = $null; $clean = $false; $M = $script:EfCzMask
    try {
        $src = Open-EfCzSource $P $JoinDir
        $h = New-Object byte[] 110
        if ((Read-EfCzBytes $src $h 0 110) -lt 110) { $r.Message = 'the image is too short to be a partclone image'; return $r }
        $a = [Text.Encoding]::ASCII
        if ($a.GetString($h, 0, 15) -cne 'partclone-image') { $r.Message = 'it does not start as a partclone image (it may be packed with something Effigi does not read, or damaged)'; return $r }
        $ver = $a.GetString($h, 30, 4)
        if ($ver -ne '0002') { $r.Message = ('it is partclone image format ' + $ver + '; Effigi reads format 0002 (partclone 0.3.0 and newer)'); return $r }
        $r.Ver = $a.GetString($h, 16, 14).TrimEnd([char]0).Trim()
        if ([BitConverter]::ToUInt16($h, 34) -ne 0xC0DE) { $r.Message = 'the image was made on a big-endian computer, which Effigi does not read'; return $r }
        $stored = [long][BitConverter]::ToUInt32($h, 106)
        if ($stored -ne ((-bnot (Get-EfCrc0 $h 0 106)) -band $M)) { $r.Message = 'the header of the image fails its checksum (the image is damaged)'; return $r }
        $r.Fs = $a.GetString($h, 36, 16).TrimEnd([char]0).Trim()
        $total = [long][BitConverter]::ToUInt64($h, 60); $usedHdr = [long][BitConverter]::ToUInt64($h, 76); $bs = [long][BitConverter]::ToUInt32($h, 84)
        $csm = [int][BitConverter]::ToUInt16($h, 96); $csz = [int][BitConverter]::ToUInt16($h, 98); $bpc = [long][BitConverter]::ToUInt32($h, 100)
        $reseed = [int]$h[104]; $bmode = [int]$h[105]
        $r.Total = $total; $r.Used = $usedHdr; $r.BlockSize = [int]$bs
        if ($bs -lt 512 -or $bs -gt 4194304 -or $total -lt 1) { $r.Message = ('the header holds numbers that make no sense (block size ' + $bs + ', ' + $total + ' blocks)'); return $r }
        if ($total * $bs -gt $PartBytes) { $r.Message = ('the file system in the image (' + (Format-EfSize ([double]($total * $bs))) + ') is larger than the partition it belongs to (' + (Format-EfSize ([double]$PartBytes)) + ')'); return $r }
        if ($bmode -ne 1) { $r.Message = ('its bitmap is stored in a way (mode ' + $bmode + ') that Effigi does not read'); return $r }
        if ($csm -eq 0x30 -or $csm -eq 0x31) { $r.Message = 'its blocks carry XXH checksums (a newer partclone setting), which Effigi does not read yet'; return $r }
        if ($csm -ne 0 -and ($csm -ne 0x20 -or $csz -ne 4)) { $r.Message = ('its blocks carry checksums of a kind (' + $csm + ') that Effigi does not read'); return $r }
        if ($csm -eq 0x20 -and ($bpc -lt 1 -or $bpc * $bs -gt 67108864)) { $r.Message = ('the checksum strips are of a size (' + $bpc + ' blocks) that Effigi does not read'); return $r }
        if ($csm -eq 0) { $bpc = [Math]::Max(1, [Math]::Min(256, [long](1048576 / $bs))) }
        $bmLen = [long][Math]::Ceiling($total / 8.0)
        if ($bmLen -gt 1073741824) { $r.Message = 'the bitmap is too big'; return $r }
        $bm = New-Object byte[] $bmLen
        if ((Read-EfCzBytes $src $bm 0 ([int]$bmLen)) -lt $bmLen) { $r.Message = 'the image ends inside its bitmap'; return $r }
        $c4 = New-Object byte[] 4
        if ((Read-EfCzBytes $src $c4 0 4) -lt 4) { $r.Message = 'the image ends after its bitmap'; return $r }
        if ([long][BitConverter]::ToUInt32($c4, 0) -ne ((-bnot (Get-EfCrc0 $bm 0 $bmLen)) -band $M)) { $r.Message = 'the bitmap of the image fails its checksum (the image is damaged, and cannot be restored)'; return $r }
        $runs = Get-EfCzRuns $bm $total
        if ([long]$runs.Used -ne $usedHdr) { $r.Message = ('the bitmap marks ' + $runs.Used + ' blocks as used, but the header says ' + $usedHdr + ' (the image is damaged)'); return $r }
        $base = [long]$P.Start * [long]$P.Sector
        $buf = New-Object byte[] ([int]($bpc * $bs))
        $remaining = [long]$usedHdr; $ri = 0; $rpos = [long]0; $prev = $M; $strip = [long]0; $lastReport = [long]0
        $shiftLen = [long]($bpc * $bs)
        while ($remaining -gt 0) {
            $n = [Math]::Min($bpc, $remaining); $bytes = [int]($n * $bs)
            if ((Read-EfCzBytes $src $buf 0 $bytes) -lt $bytes) { $r.Message = ('the image ends early (inside strip ' + $strip + ', ' + $remaining + ' used blocks were still to come)'); return $r }
            if ($csm -eq 0x20) {
                $got = Read-EfCzBytes $src $c4 0 4
                if ($got -lt 4 -and $n -lt $bpc -and $got -eq 0) { $r.NoLastSum = $true }
                elseif ($got -lt 4) { $r.Message = ('the image ends early (inside the checksum of strip ' + $strip + ')'); return $r }
                else {
                    $c0 = Get-EfCrc0 $buf 0 $bytes
                    if ($reseed -eq 1 -or $strip -eq 0) { $z = $c0 } else { $z = ((Get-EfCrcShift ((-bnot $prev) -band $M) ([long]$bytes)) -bxor $c0) }
                    $want = ((-bnot $z) -band $M)
                    if ($reseed -ne 1) { $prev = $want }
                    if ([long][BitConverter]::ToUInt32($c4, 0) -ne $want) { $r.Message = ('strip ' + $strip + ' (' + $n + ' blocks after ' + ($usedHdr - $remaining) + ' used blocks) fails its checksum: the image is damaged'); return $r }
                }
            }
            $off = 0; $left = $n
            while ($left -gt 0) {
                $take = [Math]::Min($left, [long]$runs.Len[$ri] - $rpos)
                if ($Cmp) {
                    $want = [int]($take * $bs); $cb = New-Object byte[] $want; $got = 0
                    [void]$Cmp.Seek($base + ([long]$runs.Start[$ri] + $rpos) * $bs, [IO.SeekOrigin]::Begin)
                    while ($got -lt $want) { $k = $Cmp.Read($cb, $got, ($want - $got)); if ($k -le 0) { break }; $got += $k }
                    $sha = [Security.Cryptography.SHA256]::Create()
                    if ($got -lt $want -or [BitConverter]::ToString($sha.ComputeHash($cb)) -ne [BitConverter]::ToString($sha.ComputeHash($buf, [int]($off * $bs), $want))) { $r.Message = ('strip ' + $strip + ' differs from the raw copy it was made from (' + $n + ' blocks after ' + ($usedHdr - $remaining) + ' used blocks)'); return $r }
                } else {
                    [void]$Dst.Seek($base + ([long]$runs.Start[$ri] + $rpos) * $bs, [IO.SeekOrigin]::Begin)
                    $Dst.Write($buf, [int]($off * $bs), [int]($take * $bs))
                }
                $off += $take; $left -= $take; $rpos += $take
                if ($rpos -ge [long]$runs.Len[$ri]) { $ri++; $rpos = 0 }
            }
            $remaining -= $n; $strip++
            $pos = $base + ([long]$(if ($ri -lt $runs.Start.Count) { $runs.Start[$ri] + $rpos } else { $total })) * $bs
            if (($pos - $lastReport) -ge 33554432 -or $remaining -le 0) {
                $lastReport = $pos
                if ($OnProgress) { & $OnProgress $pos }
                if ($ShouldStop -and (& $ShouldStop)) { $r.Stopped = $true; return $r }
            }
        }
        $r.Strips = $strip
        # the stream is read to its end so the unpacking program can check its own checksum
        $drain = New-Object byte[] 65536
        while ((Read-EfCzBytes $src $drain 0 65536) -gt 0) { }
        $closed = Close-EfCzSource $src; $clean = $true; $src = $null
        if ([int]$closed.Code -ne 0) { $r.Message = ('the packed file is damaged (' + $(if ($closed.Err) { ([string]$closed.Err).Trim() } else { 'the unpacking program stopped with an error' }) + ')'); return $r }
        $r.Ok = $true
    } catch {
        $r.Message = ('the image cannot be read (' + ([string]$_.Exception.Message).TrimEnd('.') + ')')
    } finally {
        if ($src) { [void](Close-EfCzSource $src -Abort) }
    }
    return $r
}

function Get-EfCzEbrs($Info) {
    # the extended boot records of a DOS disk's logical partitions: they are not in the files Clonezilla keeps, so
    # they are made from the partition table. @( @{ Lba; Bytes } )
    $out = @()
    $ext = @($Info.Table | Where-Object { $_.Type -in @('5', 'f', '85') -and $_.No -le 4 })[0]
    if (-not $ext) { return $out }
    $log = @($Info.Table | Where-Object { $_.No -ge 5 } | Sort-Object { [long]$_.Start })
    if (-not $log.Count) { return $out }
    $pos = @(); $prevEnd = [long]$ext.Start
    for ($k = 0; $k -lt $log.Count; $k++) {
        $gap = $(if ($k -eq 0) { [long]$log[0].Start - [long]$ext.Start } else { [Math]::Min(2048, [long]$log[$k].Start - $prevEnd) })
        if ($gap -lt 1) { $gap = 1 }
        $pos += ([long]$log[$k].Start - $gap); $prevEnd = [long]$log[$k].Start + [long]$log[$k].Size
    }
    for ($k = 0; $k -lt $log.Count; $k++) {
        $b = New-Object byte[] 512
        $ty = [Convert]::ToByte(([string]$log[$k].Type), 16)
        $e = 446; $b[$e + 1] = 0xFE; $b[$e + 2] = 0xFF; $b[$e + 3] = 0xFF; $b[$e + 4] = $ty; $b[$e + 5] = 0xFE; $b[$e + 6] = 0xFF; $b[$e + 7] = 0xFF
        [BitConverter]::GetBytes([uint32]([long]$log[$k].Start - $pos[$k])).CopyTo($b, $e + 8); [BitConverter]::GetBytes([uint32][long]$log[$k].Size).CopyTo($b, $e + 12)
        if ($k + 1 -lt $log.Count) {
            $e = 462; $b[$e + 1] = 0xFE; $b[$e + 2] = 0xFF; $b[$e + 3] = 0xFF; $b[$e + 4] = 0x05; $b[$e + 5] = 0xFE; $b[$e + 6] = 0xFF; $b[$e + 7] = 0xFF
            [BitConverter]::GetBytes([uint32]($pos[$k + 1] - [long]$ext.Start)).CopyTo($b, $e + 8)
            [BitConverter]::GetBytes([uint32](([long]$log[$k + 1].Start + [long]$log[$k + 1].Size) - $pos[$k + 1])).CopyTo($b, $e + 12)
        }
        $b[510] = 0x55; $b[511] = 0xAA
        $out += @{ Lba = $pos[$k]; Bytes = $b }
    }
    return $out
}

function Get-EfCzMbr($Info) {
    # the first sector of a DOS disk: the file Clonezilla saved; when that is only the 446 bytes of code, the four
    # primary entries are made from the partition table
    $b = New-Object byte[] 512
    $f = [IO.File]::ReadAllBytes($Info.Files.Mbr)
    [Array]::Copy($f, $b, [Math]::Min(512, $f.Length))
    if ($f.Length -lt 512) {
        foreach ($t in @($Info.Table | Where-Object { $_.No -ge 1 -and $_.No -le 4 })) {
            $e = 446 + 16 * ($t.No - 1)
            $b[$e] = $(if ($t.Boot) { 0x80 } else { 0 }); $b[$e + 1] = 0xFE; $b[$e + 2] = 0xFF; $b[$e + 3] = 0xFF
            $b[$e + 4] = [Convert]::ToByte(([string]$t.Type), 16); $b[$e + 5] = 0xFE; $b[$e + 6] = 0xFF; $b[$e + 7] = 0xFF
            [BitConverter]::GetBytes([uint32][long]$t.Start).CopyTo($b, $e + 8); [BitConverter]::GetBytes([uint32][long]$t.Size).CopyTo($b, $e + 12)
        }
        $b[510] = 0x55; $b[511] = 0xAA
    }
    return $b
}

function Get-EffigiCzNeed {
    # the room a Clonezilla From image needs while it is read: the raw working file, and the biggest joined packed image
    param([Parameter(Mandatory = $true)]$Info)
    return [long]($Info.DiskSize + $Info.JoinNeed + 1MB)
}

function Get-EffigiCzUnpackedPath([string]$Dir, [string]$Where) {
    # where a Clonezilla image is rebuilt as a raw file: name.effigi-unpacked.raw
    $leaf = [IO.Path]::GetFileName(([IO.Path]::GetFullPath($Dir)).TrimEnd('\'))
    if (-not $leaf) { $leaf = 'clonezilla' }
    $leaf = ($leaf -replace '[^A-Za-z0-9 ._-]', '_')
    return (Join-Path $Where ($leaf + '.effigi-unpacked.raw'))
}

function Get-EffigiCzMark($Info) {
    # what the image folder looked like when its raw file was made: the file names, sizes and times
    $s = ''; foreach ($p in $Info.Parts) { foreach ($f in $p.Files) { $i = Get-Item -LiteralPath $f; $s += ($i.Name + ':' + $i.Length + ':' + $i.LastWriteTimeUtc.Ticks + ';') } }
    foreach ($k in @($Info.Files.Keys | Sort-Object)) { $i = Get-Item -LiteralPath $Info.Files[$k]; $s += ($i.Name + ':' + $i.Length + ':' + $i.LastWriteTimeUtc.Ticks + ';') }
    $h = [Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::ASCII.GetBytes($s))
    return ([string]$Info.DiskSize + ' ' + ([BitConverter]::ToString($h) -replace '-', '').ToLowerInvariant())
}

function Invoke-EffigiCzBuild {
    # a Clonezilla image folder rebuilt as a raw disk file (-To). @{ Ok; Stopped; Bytes; Message; Lines }. The half
    # file is NOT deleted here (the caller knows what to do with it).
    param([Parameter(Mandatory = $true)][string]$Dir, [Parameter(Mandatory = $true)][string]$To, [string]$JoinDir = '', [scriptblock]$OnProgress, [scriptblock]$ShouldStop)
    $r = @{ Ok = $false; Stopped = $false; Bytes = [long]0; Message = ''; Lines = @() }
    $info = Get-EffigiCzInfo $Dir
    if (-not $info.Ok) { $r.Message = $info.Message; return $r }
    $size = [long]$info.DiskSize; $ss = [long]$info.Sector
    $dst = $null
    try {
        [IO.File]::WriteAllBytes($To, (New-Object byte[] 0))
        try { [void](Set-EfSparse $To) } catch { }
        $dst = [IO.File]::Open($To, 'Open', 'ReadWrite', 'Read')
        $dst.SetLength($size)
        $put = { param([byte[]]$B, [long]$At) [void]$dst.Seek($At, [IO.SeekOrigin]::Begin); $dst.Write($B, 0, $B.Length) }
        # the first sectors and the hidden data, then the partitions, then the backup GPT at the end
        if ($info.Label -eq 'dos') {
            & $put (Get-EfCzMbr $info) 0
            if ($info.Files.Hidden) { & $put ([IO.File]::ReadAllBytes($info.Files.Hidden)) $ss }
            foreach ($e in @(Get-EfCzEbrs $info)) {
                $cur = New-Object byte[] 512; [void]$dst.Seek([long]$e.Lba * $ss, [IO.SeekOrigin]::Begin); [void]$dst.Read($cur, 0, 512)
                if (-not (@($cur | Where-Object { $_ -ne 0 }).Count)) { & $put $e.Bytes ([long]$e.Lba * $ss) }
            }
        } else {
            if ($info.Files.Hidden) { & $put ([IO.File]::ReadAllBytes($info.Files.Hidden)) $ss }
            & $put ([IO.File]::ReadAllBytes($info.Files.Gpt1)) 0
            if ($info.Files.Gpt2) { $g2 = [IO.File]::ReadAllBytes($info.Files.Gpt2); & $put $g2 ($size - $g2.Length) }
        }
        $r.Lines += ('Clonezilla image ' + $info.Dir + ': disk ' + $info.Disk + ', ' + $info.Label.ToUpper() + ', ' + $size + ' bytes, ' + $info.Parts.Count + ' partition image(s)')
        foreach ($n in $info.Notes) { $r.Lines += ('  note: ' + $n) }
        foreach ($p in $info.Parts) {
            $P2 = [pscustomobject]@{ Dev = $p.Dev; Comp = $p.Comp; Files = $p.Files; Start = $p.Start; Sector = $ss }
            $pr = Restore-EfCzPartition $P2 $dst ([long]$p.Size * $ss) $JoinDir $OnProgress $ShouldStop
            if ($pr.Stopped) { $r.Stopped = $true; return $r }
            if (-not $pr.Ok) { $r.Message = ('The image of ' + $p.Dev + ' (' + [IO.Path]::GetFileName([string]$p.Files[0]) + '): ' + $pr.Message); return $r }
            $r.Lines += ('  ' + $p.Dev + ': ' + $pr.Fs + ', partclone ' + $pr.Ver + ', ' + $pr.Used + ' of ' + $pr.Total + ' blocks of ' + $pr.BlockSize + ' bytes, ' + $pr.Strips + ' checksum strips ok' + $(if ($pr.NoLastSum) { ' (no checksum after the last short strip)' } else { '' }))
        }
        $dst.Flush(); $r.Bytes = [long]$dst.Length; $r.Ok = $true
    } catch {
        $r.Message = ('The Clonezilla image cannot be rebuilt (' + ([string]$_.Exception.Message).TrimEnd('.') + ')')
    } finally { if ($dst) { try { $dst.Close() } catch { } } }
    return $r
}

# ---------------------------------------------------------------------------------------------------------------
# Macrium Reflect X images (2544A, step 5 of 2540B). A .mrimgx image is turned into a VHDX by img_to_vhdx.exe, which is
# Macrium's own demonstration program (MIT licence, github.com/macrium/mrimgx_file_layout, src/IMG_TO_VHDX.md), built
# from its published source. It creates a dynamic VHDX, attaches it as a disk (needs an administrator: the PE is one) and
# restores the image onto that disk. Effigi runs it hidden with -k (the disk ID is left as it was; no waiting for a key),
# takes the VHDX as the From image from there on, and deletes it when the job has ended. A .mrimgx is known by its LAST
# 12 bytes (MACRIUM_FILE), not by its name or its first bytes: the first bytes are a zstd frame, so a .mrimgx must be
# tested before a .zst. Information (disk size, kind of backup, encryption, chain) comes from the tool's -j output (the
# JSON in the image), run with RunAsInvoker so that it needs no administrator.
# Experimental support: written from the published layout and checked on Macrium's own demo image (one partition).
# ---------------------------------------------------------------------------------------------------------------

$script:EfMrDir = ''
$script:EfNoMr = 'img_to_vhdx.exe (Macrium''s own converter) is missing from this stick, so Macrium Reflect X images (.mrimgx) cannot be read. Make the stick again with the Ianitor builder.'
$script:EfMrNoRead = 'Macrium images are read as experimental support: Effigi has only read Macrium''s own demo image so far.'

function Set-EffigiMr([string]$Dir) { $script:EfMrDir = $Dir }

function Get-EffigiMrTool {
    # where img_to_vhdx.exe is: the folder set with Set-EffigiMr, else beside this file (effigi\, effigi\macrium). '' = not there.
    foreach ($d in @($script:EfMrDir, (Join-Path $PSScriptRoot 'effigi'), (Join-Path $PSScriptRoot 'effigi\macrium'))) {
        if (-not $d) { continue }
        $p = Join-Path $d 'img_to_vhdx.exe'
        if (Test-Path -LiteralPath $p) { return (Get-Item -LiteralPath $p).FullName }
    }
    return ''
}

function Test-EfIsAdmin {
    try { return ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) } catch { return $false }
}

function Test-EfMrFooter([string]$Path) {
    # the last 20 bytes of a Macrium Reflect X file: an 8-byte offset and the 12 bytes MACRIUM_FILE. $true = it is one.
    try {
        if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
        $fs = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
        try {
            if ($fs.Length -lt 64) { return $false }
            [void]$fs.Seek(-12, 'End'); $b = New-Object byte[] 12
            if ($fs.Read($b, 0, 12) -ne 12) { return $false }
            return ([Text.Encoding]::ASCII.GetString($b, 0, 12) -ceq 'MACRIUM_FILE')
        } finally { $fs.Close() }
    } catch { return $false }
}

function Invoke-EfMrJson {
    # img_to_vhdx.exe <file> -j, hidden, as the user who runs it (RunAsInvoker: the JSON needs no administrator).
    # @{ Ok; Json (the object); Text; Err; Code }
    param([Parameter(Mandatory = $true)][string]$Exe, [Parameter(Mandatory = $true)][string]$Path)
    $r = @{ Ok = $false; Json = $null; Text = ''; Err = ''; Code = -1 }
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $Exe; $psi.Arguments = ('"' + $Path + '" -j')
    $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $psi.EnvironmentVariables['__COMPAT_LAYER'] = 'RunAsInvoker'
    $p = $null
    try {
        $p = [Diagnostics.Process]::Start($psi)
        $errT = $p.StandardError.ReadToEndAsync()
        $out = $p.StandardOutput.ReadToEnd()
        if (-not $p.WaitForExit(120000)) { try { $p.Kill() } catch { } ; $r.Err = 'it did not answer in two minutes'; return $r }
        $r.Code = $p.ExitCode; $r.Text = $out
        try { $r.Err = ([string]$errT.Result).Trim() } catch { }
        $a = $out.IndexOf('{'); $z = $out.LastIndexOf('}')
        if ($a -ge 0 -and $z -gt $a) { try { $r.Json = ConvertFrom-Json -InputObject $out.Substring($a, $z - $a + 1); $r.Ok = $true } catch { $r.Err = ('its answer could not be read (' + $_.Exception.Message + ')') } }
    } catch { $r.Err = [string]$_.Exception.Message } finally { if ($p) { try { $p.Dispose() } catch { } } }
    return $r
}

function Get-EffigiMrInfo {
    # what a Macrium Reflect X image holds: @{ Ok; Message; DiskSize; SectorSize; DiskNumber; Disks; BackupType; Increment;
    # Version; Files (the image's own files, this one first); Missing (earlier images of a chain that are not beside it);
    # UsedBytes (what the file systems use, from the image's own numbers); FileBytes; Notes }. NOT proof that every block
    # reads: the restore is.
    param([Parameter(Mandatory = $true)][string]$Path)
    $r = @{ Ok = $false; Message = ''; DiskSize = [long]0; SectorSize = 512; DiskNumber = -1; Disks = 1; BackupType = ''; Increment = 0; Version = ''
            Files = @(); Missing = @(); UsedBytes = [long]0; FileBytes = [long]0; Notes = @() }
    if ([IO.Path]::GetExtension($Path) -match '(?i)^\.mrbakx$') { $r.Message = 'This is a Macrium File and Folder backup (.mrbakx): it holds files, not a disk, so Effigi cannot use it.'; return $r }
    if (-not (Test-EfMrFooter $Path)) { $r.Message = 'This file ends in .mrimgx but is not a Macrium Reflect X image (its last 12 bytes are not MACRIUM_FILE). It may be damaged or cut short. Effigi cannot use it.'; return $r }
    $exe = Get-EffigiMrTool
    if (-not $exe) { $r.Message = $script:EfNoMr; return $r }
    $j = Invoke-EfMrJson $exe $Path
    if (-not $j.Ok) {
        $why = (($j.Err + ' ' + $j.Text) -replace '\s+', ' ').Trim()
        if ($why -match '(?i)password|encrypt|decrypt') { $r.Message = 'This Macrium image is encrypted. Effigi cannot ask for its password yet: restore it in Macrium Reflect X, or make an unencrypted image, first.'; return $r }
        if ($why -match '(?i)version|not supported|unsupported|invalid') { $r.Message = ('The Macrium converter cannot read this image (' + $why.Substring(0, [math]::Min(160, $why.Length)) + '). Macrium''s open layout is for Reflect X; images from Reflect 8 and earlier (.mrimg) are not readable.'); return $r }
        $r.Message = ('The Macrium converter cannot read this image' + $(if ($why) { ' (' + $why.Substring(0, [math]::Min(160, $why.Length)) + ')' } else { '' }) + '.'); return $r
    }
    $js = $j.Json
    try {
        if ($js._encryption -and $js._encryption.enable) { $r.Message = 'This Macrium image is encrypted. Effigi cannot ask for its password yet: restore it in Macrium Reflect X, or make an unencrypted image, first.'; return $r }
        $h = $js._header
        $r.BackupType = [string]$h.backup_type; $r.Increment = [int]$h.increment_number; $r.Disks = [int]$h.imaged_disks_count
        $mr = $js._auxiliary_data.macrium_reflect; if ($mr) { $r.Version = ('v' + [string]$mr.file_version + '.' + [string]$mr.build) }
        if ([string]$js._auxiliary_data.backup_definition.file_type -eq 'files' -or [string]$h.backup_format -eq 'files') { $r.Message = 'This Macrium backup holds files, not a disk, so Effigi cannot use it.'; return $r }
        if ($h.split_file) { $r.Message = 'This is a part of a split Macrium image, but not the last one. Pick the LAST file of the split image (the converter reads the others from the same folder).'; return $r }
        $disks = @($js.disks)
        if (-not $disks.Count) { $r.Message = 'This Macrium image holds no disk.'; return $r }
        $d = $disks[0]
        $r.DiskNumber = [int]$d._header.disk_number
        $r.DiskSize = [long]$d._geometry.disk_size; $r.SectorSize = [int]$d._geometry.bytes_per_sector
        if ($r.SectorSize -lt 512) { $r.SectorSize = 512 }
        if ($disks.Count -gt 1) { $r.Notes += ('The image holds ' + $disks.Count + ' disks; Effigi takes disk ' + $r.DiskNumber + ', the first.') }
        $dir = Split-Path -Parent ([IO.Path]::GetFullPath($Path)); $me = [IO.Path]::GetFileName($Path)
        $files = @{}; $files[$me] = $true
        foreach ($p in @($d.partitions)) {
            $fsx = $p._file_system; $len = [long]$p._geometry.length
            if ($fsx -and [long]$fsx.total_clusters -gt 0 -and [long]$fsx.sectors_per_cluster -gt 0) {
                $used = ([long]$fsx.total_clusters - [long]$fsx.free_clusters) * [long]$fsx.sectors_per_cluster * [long]$r.SectorSize
                $r.UsedBytes += [long][math]::Min($used, $len)
            } else { $r.UsedBytes += $len }
            # only an incremental or a differential image builds on earlier files (the names in a full image's own history
            # are not reliable: Macrium's demo image lists its own name with another ending)
            if ($r.BackupType -in @('incremental', 'differential') -or $r.Increment -gt 0) {
                foreach ($f in @($p._header.file_history)) { if ($f -and $f.file_name) { $files[[IO.Path]::GetFileName(([string]$f.file_name -replace '/', '\'))] = $true } }
            }
        }
        foreach ($n in @($files.Keys | Sort-Object)) {
            $fp = Join-Path $dir $n
            if (-not (Test-Path -LiteralPath $fp -PathType Leaf) -and $n -match '(?i)\.mrimg$') { $fp = Join-Path $dir ($n + 'x') }   # an old name without the x
            if (Test-Path -LiteralPath $fp -PathType Leaf) { if ($n -ne $me) { $r.Files += $fp } ; $r.FileBytes += [long](Get-Item -LiteralPath $fp).Length } else { $r.Missing += $n }
        }
        $r.Files = @($Path) + @($r.Files)
    } catch { $r.Message = ('The Macrium image could not be read (' + ([string]$_.Exception.Message).TrimEnd('.') + ').'); return $r }
    if ($r.Missing.Count) {
        $kind = $(if ($r.BackupType -in @('incremental', 'differential')) { 'a ' + $r.BackupType + ' backup' } else { 'one of a set' })
        $r.Message = ('This Macrium image is ' + $kind + ', and the image file(s) it builds on are not in the same folder: ' + (($r.Missing | Select-Object -First 4) -join ', ') + $(if ($r.Missing.Count -gt 4) { ' and more' } else { '' }) + '. Put the whole set in one folder and pick the newest file.')
        return $r
    }
    if ($r.DiskSize -le 0) { $r.Message = 'The Macrium image holds a disk of no size.'; return $r }
    $r.Ok = $true
    return $r
}

function Get-EffigiMrNeed {
    # the room the VHDX working file may take: what the file systems use plus a fifth and 768 MiB (the VHDX is dynamic: it
    # only takes what is written, in blocks), never more than the whole disk plus 64 MiB. An ESTIMATE, not an upper bound:
    # data scattered over the whole disk can take more; the job then stops in plain words and deletes the half file.
    param([Parameter(Mandatory = $true)]$Info)
    $need = [long]([double]$Info.UsedBytes * 1.2) + 768MB
    return [long][math]::Min($need, [long]$Info.DiskSize + 64MB)
}

function Get-EffigiMrWorkDir([string]$Image, [string]$Where) {
    # a folder of its own, made new for the converter (it DELETES a .vhdx of the same name in its output folder, so it never
    # writes beside the user's files): name.effigi-macrium\
    $leaf = ([IO.Path]::GetFileNameWithoutExtension($Image) -replace '[^A-Za-z0-9 ._-]', '_')
    return [IO.Path]::Combine($Where, ($leaf + '.effigi-macrium'))
}

function Get-EffigiMrMark($Info, [string]$Path) {
    $s = [string]$Info.DiskSize + ' ' + [string]$Info.DiskNumber
    foreach ($f in @($Info.Files)) { $i = Get-Item -LiteralPath $f; $s += (' ' + $i.Name + ':' + $i.Length + ':' + $i.LastWriteTimeUtc.Ticks) }
    return $s
}

function Get-EffigiMrArgs {
    # img_to_vhdx.exe arguments: the file, -k (disk ID unchanged, no waiting for a key), -d (the disk), -o (the folder)
    param([Parameter(Mandatory = $true)][string]$Image, [Parameter(Mandatory = $true)][string]$OutDir, [int]$Disk = -1)
    return ('"' + $Image + '" -k ' + $(if ($Disk -ge 0) { '-d ' + $Disk + ' ' } else { '' }) + '-o "' + $OutDir + '"')
}

function Start-EffigiMr {
    # starts the converter hidden; output to <OutBase>.out.txt / .err.txt (stdin from an empty file: it never waits for a key)
    param([string]$Exe, [string]$ArgLine, [string]$OutBase)
    [IO.File]::WriteAllText(($OutBase + '.in.txt'), '', (New-Object Text.ASCIIEncoding))
    $p = Start-Process -FilePath $Exe -ArgumentList $ArgLine -NoNewWindow -PassThru -RedirectStandardInput ($OutBase + '.in.txt') -RedirectStandardOutput ($OutBase + '.out.txt') -RedirectStandardError ($OutBase + '.err.txt')
    $null = $p.Handle
    return $p
}

function Read-EffigiMrPct([string]$OutBase) {
    # the last "42%" the converter printed, 0..100
    $t = ''; try { $fs = [IO.File]::Open(($OutBase + '.out.txt'), 'Open', 'Read', 'ReadWrite'); try { $t = (New-Object IO.StreamReader($fs)).ReadToEnd() } finally { $fs.Close() } } catch { return 0.0 }
    $m = [regex]::Matches($t, '(\d{1,3})%')
    if (-not $m.Count) { return 0.0 }
    return [double][math]::Min(100, [double]$m[$m.Count - 1].Groups[1].Value)
}

function Get-EfMrWhy([string]$Text) {
    # what the converter said when it failed, in plain words
    $t = ($Text -replace '[\r\n]+', ' ' -replace '\s+', ' ').Trim()
    if ($t -match 'Failed to write to file') { return 'Windows refused the converter access to the new disk (security software on this computer can do that)' }
    if ($t -match '(?i)password|decrypt') { return 'the image is encrypted' }
    if ($t -match '(?i)access is denied|elevat|administrator') { return 'the converter needs administrator rights' }
    $l = @(($Text -replace "`r", '') -split "`n" | Where-Object { $_ -match '\S' -and $_ -notmatch '^\s*Progress:' -and $_ -notmatch '^[=\s]*$' -and $_ -notmatch 'DISCLAIMER|demonstration|warranty|Use this software|It shows how' })
    if ($l.Count) { return ([string]$l[$l.Count - 1]).Trim().TrimEnd('.') }
    return 'no reason was given'
}

# ---------------------------------------------------------------------------------------------------------------
# Clonezilla images WRITTEN (2540B step 6; answers 2550A 2551A 2552B 2553B). A finished raw copy of a disk (the working
# file every E01 and .zst result goes through) becomes a Clonezilla folder: one partclone image (format 0002, a CRC-32
# after every strip of blocks) per partition, packed with zstd, and the small files that describe the disk. An NTFS
# partition holds its used clusters only (its own $Bitmap, read here from the raw file); every other partition, and
# anything Effigi does not know, is saved whole as "dd". One file per image; split at about 4 GB only when the result
# volume is FAT32. The finished folder is read back with Effigi's own reader and compared with the raw copy before the
# job counts as done. EXPERIMENTAL: no real Clonezilla has restored one yet (the small files follow the documents that
# were found, which disagree on some details).
# ---------------------------------------------------------------------------------------------------------------
$script:EfCzSplitBytes = [long]4290772992
$script:EfCzWriteNote = 'Clonezilla images are written as experimental support: a real Clonezilla has not yet restored one made by Effigi.'
$script:EfCzDiskName = 'sda'

function Set-EfCzU32([byte[]]$B, [int]$At, [long]$V) { [BitConverter]::GetBytes([uint32]$V).CopyTo($B, $At) }

function Get-EfCzNtfsBitmap {
    # the $Bitmap (MFT record 6) of the NTFS volume at -Offset in a raw file: @{ Ok; Message; Bits; Clusters; ClusterSize }.
    # Read by Effigi itself (no ntfscat: that cannot be given an offset inside a file).
    param([string]$Target, [long]$Offset, [int]$Sector = 512)
    $r = @{ Ok = $false; Message = ''; Bits = $null; Clusters = [long]0; ClusterSize = 0 }
    try {
        $b = Read-EfBytes $Target $Offset ([Math]::Max(512, $Sector))
        if ($b.Length -lt 512 -or [Text.Encoding]::ASCII.GetString($b, 3, 8) -cne 'NTFS    ') { $r.Message = 'no NTFS boot sector'; return $r }
        $bps = [int][BitConverter]::ToUInt16($b, 11); $spcRaw = [int]$b[13]
        $spc = $(if ($spcRaw -gt 128) { [int][Math]::Pow(2, 256 - $spcRaw) } else { $spcRaw })
        if ($bps -lt 256 -or $spc -lt 1) { $r.Message = 'the NTFS boot sector holds numbers that make no sense'; return $r }
        $cs = [long]$bps * $spc
        $clusters = [long][Math]::Floor([double][BitConverter]::ToUInt64($b, 0x28) / $spc)
        $mftLcn = [long][BitConverter]::ToUInt64($b, 0x30)
        $cpr = [int]$b[0x40]; if ($cpr -ge 128) { $cpr -= 256 }
        $rec = $(if ($cpr -gt 0) { [long]$cpr * $cs } else { [long][Math]::Pow(2, -$cpr) })
        if ($clusters -lt 1 -or $rec -lt 512 -or $rec -gt 65536) { $r.Message = 'the NTFS boot sector holds numbers that make no sense'; return $r }
        $m = Read-EfBytes $Target ($Offset + $mftLcn * $cs + 6 * $rec) ([int]$rec)
        if ($m.Length -lt $rec -or [Text.Encoding]::ASCII.GetString($m, 0, 4) -cne 'FILE') { $r.Message = 'MFT record 6 ($Bitmap) is not readable'; return $r }
        $usaOff = [int][BitConverter]::ToUInt16($m, 4); $usaN = [int][BitConverter]::ToUInt16($m, 6)
        for ($i = 1; $i -lt $usaN; $i++) {
            $e = $i * 512 - 2; if ($e + 2 -gt $rec -or $usaOff + 2 * $i + 2 -gt $rec) { break }
            $m[$e] = $m[$usaOff + 2 * $i]; $m[$e + 1] = $m[$usaOff + 2 * $i + 1]
        }
        $ao = [int][BitConverter]::ToUInt16($m, 20); $list = @(); $found = $false
        while ($ao + 24 -le $rec) {
            $type = [long][BitConverter]::ToUInt32($m, $ao); if ($type -eq 4294967295) { break }
            $alen = [int][BitConverter]::ToUInt32($m, $ao + 4); if ($alen -lt 24 -or $ao + $alen -gt $rec) { break }
            if ($type -eq 0x80 -and $m[$ao + 9] -eq 0) {
                if ($m[$ao + 8] -eq 0) { $r.Message = '$Bitmap is stored inside its record (not a bitmap Effigi expects)'; return $r }
                $p = $ao + [int][BitConverter]::ToUInt16($m, $ao + 32); $end = $ao + $alen; $lcn = [long]0
                while ($p -lt $end -and $m[$p] -ne 0) {
                    $h = [int]$m[$p]; $ls = $h -band 15; $os = $h -shr 4; $p++
                    if ($ls -lt 1 -or $ls -gt 8 -or $os -gt 8 -or $p + $ls + $os -gt $end) { $r.Message = '$Bitmap has a run list Effigi cannot read'; return $r }
                    $len = [long]0; for ($k = 0; $k -lt $ls; $k++) { $len = $len -bor ([long]$m[$p + $k] -shl (8 * $k)) }; $p += $ls
                    if ($os -gt 0) {
                        $off = [long]0; for ($k = 0; $k -lt $os; $k++) { $off = $off -bor ([long]$m[$p + $k] -shl (8 * $k)) }
                        if ($os -lt 8 -and ($m[$p + $os - 1] -band 0x80)) { $off = $off - ([long]1 -shl (8 * $os)) }
                        $p += $os; $lcn += $off; $list += , @($lcn, $len)
                    } else { $list += , @([long]-1, $len) }
                }
                $found = $true; break
            }
            $ao += $alen
        }
        if (-not $found -or -not $list.Count) { $r.Message = '$Bitmap has no data runs'; return $r }
        $need = [long][Math]::Ceiling($clusters / 8.0)
        $bits = New-Object byte[] $need; $pos = [long]0
        foreach ($ru in $list) {
            if ($pos -ge $need) { break }
            $take = [Math]::Min([long]$ru[1] * $cs, $need - $pos); $done = [long]0
            if ([long]$ru[0] -ge 0) {
                while ($done -lt $take) {
                    $n = [int][Math]::Min([long]16777216, $take - $done)
                    $chunk = Read-EfBytes $Target ($Offset + [long]$ru[0] * $cs + $done) $n
                    if ($chunk.Length -lt $n) { $r.Message = '$Bitmap could not be read to its end'; return $r }
                    [Array]::Copy($chunk, 0, $bits, ($pos + $done), $n); $done += $n
                }
            }
            $pos += $take
        }
        if ($pos -lt $need) { $r.Message = '$Bitmap is shorter than the volume'; return $r }
        $r.Bits = $bits; $r.Clusters = $clusters; $r.ClusterSize = [int]$cs; $r.Ok = $true
    } catch { $r.Message = ('$Bitmap could not be read (' + ([string]$_.Exception.Message).TrimEnd('.') + ')') }
    return $r
}

function Write-EfCzPtclStream {
    # one partition as a partclone image, format 0002 (CRC-32 after every strip, a fresh seed for each), into $Out.
    # -Kind 'ntfs' (the used clusters of -Bits) or 'dd' (every block). @{ Ok; Stopped; Message; Fs; Total; Used; BlockSize }
    param([IO.Stream]$Raw, [long]$PartOff, [long]$PartSize, [int]$Sector, [string]$Kind, $Bits, [long]$Clusters, [int]$ClusterSize, [IO.Stream]$Out, [scriptblock]$OnProgress, [scriptblock]$ShouldStop)
    $r = @{ Ok = $false; Stopped = $false; Message = ''; Fs = ''; Total = [long]0; Used = [long]0; BlockSize = 0 }
    $M = $script:EfCzMask
    if ($Kind -eq 'ntfs') { $fs = 'NTFS'; $bs = [int]$ClusterSize; $total = [long]$Clusters; $bm = [byte[]]$Bits }
    else { $fs = 'raw'; $bs = [int]$Sector; $total = [long][Math]::Floor($PartSize / $Sector); $bm = New-Object byte[] ([int][Math]::Ceiling($total / 8.0)); for ($i = 0; $i -lt $bm.Length; $i++) { $bm[$i] = 255 } }
    if ($total * $bs -gt $PartSize) { $r.Message = 'the file system is larger than its partition'; return $r }
    $bmLen = [int][Math]::Ceiling($total / 8.0)
    if ($bm.Length -ne $bmLen) { $t = New-Object byte[] $bmLen; [Array]::Copy($bm, $t, [Math]::Min($bm.Length, $bmLen)); $bm = $t }
    if (($total % 8) -ne 0) { $bm[$bmLen - 1] = [byte]($bm[$bmLen - 1] -band ((1 -shl [int]($total % 8)) - 1)) }   # bits past the last block are not blocks
    $runs = Get-EfCzRuns $bm $total
    $used = [long]$runs.Used
    $bpc = [long][Math]::Max(1, [Math]::Floor(1048576 / $bs))
    $h = New-Object byte[] 110; $a = [Text.Encoding]::ASCII
    $a.GetBytes('partclone-image').CopyTo($h, 0); $a.GetBytes('0.3.27').CopyTo($h, 16); $a.GetBytes('0002').CopyTo($h, 30)
    $h[34] = 0xDE; $h[35] = 0xC0
    $a.GetBytes($fs).CopyTo($h, 36)
    [BitConverter]::GetBytes([uint64]$PartSize).CopyTo($h, 52); [BitConverter]::GetBytes([uint64]$total).CopyTo($h, 60)
    [BitConverter]::GetBytes([uint64]$used).CopyTo($h, 68); [BitConverter]::GetBytes([uint64]$used).CopyTo($h, 76)
    Set-EfCzU32 $h 84 $bs; Set-EfCzU32 $h 88 18
    [BitConverter]::GetBytes([uint16]2).CopyTo($h, 92); [BitConverter]::GetBytes([uint16]64).CopyTo($h, 94)
    [BitConverter]::GetBytes([uint16]0x20).CopyTo($h, 96); [BitConverter]::GetBytes([uint16]4).CopyTo($h, 98)
    Set-EfCzU32 $h 100 $bpc; $h[104] = 1; $h[105] = 1
    Set-EfCzU32 $h 106 ((-bnot (Get-EfCrc0 $h 0 106)) -band $M)
    $Out.Write($h, 0, 110); $Out.Write($bm, 0, $bmLen)
    $c4 = New-Object byte[] 4; Set-EfCzU32 $c4 0 ((-bnot (Get-EfCrc0 $bm 0 $bmLen)) -band $M); $Out.Write($c4, 0, 4)
    $buf = New-Object byte[] ([int]($bpc * $bs))
    $remaining = $used; $ri = 0; $rpos = [long]0; $last = [long]0
    while ($remaining -gt 0) {
        $n = [Math]::Min($bpc, $remaining); $filled = [long]0
        while ($filled -lt $n) {
            $take = [Math]::Min($n - $filled, [long]$runs.Len[$ri] - $rpos)
            [void]$Raw.Seek($PartOff + ([long]$runs.Start[$ri] + $rpos) * $bs, [IO.SeekOrigin]::Begin)
            $want = [int]($take * $bs); $got = 0
            while ($got -lt $want) { $k = $Raw.Read($buf, [int]($filled * $bs + $got), ($want - $got)); if ($k -le 0) { $r.Message = 'the raw copy ends early (it is shorter than its partition table says)'; return $r }; $got += $k }
            $filled += $take; $rpos += $take
            if ($rpos -ge [long]$runs.Len[$ri]) { $ri++; $rpos = 0 }
        }
        $bytes = [int]($n * $bs)
        $Out.Write($buf, 0, $bytes)
        Set-EfCzU32 $c4 0 ((-bnot (Get-EfCrc0 $buf 0 $bytes)) -band $M); $Out.Write($c4, 0, 4)
        $remaining -= $n
        $pos = $PartOff + ([long]$(if ($ri -lt $runs.Start.Count) { $runs.Start[$ri] + $rpos } else { $total })) * $bs
        if (($pos - $last) -ge 33554432 -or $remaining -le 0) {
            $last = $pos
            if ($OnProgress) { & $OnProgress $pos }
            if ($ShouldStop -and (& $ShouldStop)) { $r.Stopped = $true; return $r }
        }
    }
    $r.Fs = $fs; $r.Total = $total; $r.Used = $used; $r.BlockSize = $bs; $r.Ok = $true
    return $r
}

function Start-EfCzSink {
    # zstd reading its input from us (stdin) and its output going into the part files by a thread of its own, so that
    # neither pipe can block the other: @{ Proc; In; Ps; Async; Info; ErrTask }. -Split 0 = one file named -Name; else
    # -Name.aa, -Name.ab ... of -Split bytes.
    param([string]$Zstd, [int]$Level, [string]$Dir, [string]$Name, [long]$Split)
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $Zstd; $psi.Arguments = ('-q -c -T0 -' + $Level + ' --no-progress')
    $psi.UseShellExecute = $false; $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
    # Windows PowerShell's .NET takes the console's input encoding for the pipe's writer, and a UTF-8 console puts a
    # byte order mark in front of the first byte: so the console's input encoding is a BOM-less UTF-8 for the moment
    $oldEnc = $null; try { $oldEnc = [Console]::InputEncoding; [Console]::InputEncoding = New-Object Text.UTF8Encoding($false) } catch { }
    try { $p = [Diagnostics.Process]::Start($psi) } finally { try { if ($oldEnc) { [Console]::InputEncoding = $oldEnc } } catch { } }
    $info =[hashtable]::Synchronized(@{ Files = (New-Object Collections.ArrayList); Bytes = [long]0; Error = ''; Done = $false })
    $ps = [powershell]::Create()
    [void]$ps.AddScript({
        param($Src, $Dir, $Name, $Split, $Info)
        $buf = New-Object byte[] 1048576; $idx = 0; $cur = $null; $inPart = [long]0; $total = [long]0
        try {
            while (($n = $Src.Read($buf, 0, $buf.Length)) -gt 0) {
                $off = 0
                while ($n -gt 0) {
                    if (-not $cur) {
                        $fname = $Name; if ($Split -gt 0) { $fname = $Name + '.' + [string][char](97 + [int][Math]::Floor($idx / 26)) + [string][char](97 + ($idx % 26)) }
                        $full = [IO.Path]::Combine($Dir, $fname); $cur = [IO.File]::Create($full); [void]$Info.Files.Add($full); $idx++; $inPart = [long]0
                    }
                    $room = $(if ($Split -gt 0) { $Split - $inPart } else { [long]$n })
                    $take = [int][Math]::Min([long]$n, $room)
                    $cur.Write($buf, $off, $take); $off += $take; $n -= $take; $inPart += $take; $total += $take
                    if ($Split -gt 0 -and $inPart -ge $Split) { $cur.Close(); $cur = $null }
                }
            }
            $Info.Bytes = $total
        } catch { $Info.Error = [string]$_.Exception.Message } finally { if ($cur) { $cur.Close() }; $Info.Done = $true }
    }).AddArgument($p.StandardOutput.BaseStream).AddArgument($Dir).AddArgument($Name).AddArgument($Split).AddArgument($info)
    $async = $ps.BeginInvoke()
    $et = $p.StandardError.ReadToEndAsync()
    return @{ Proc = $p; In = $p.StandardInput.BaseStream; Ps = $ps; Async = $async; Info = $info; ErrTask = $et }
}

function Close-EfCzSink($S, [switch]$Abort) {
    # ends the input, waits for zstd and the copier. @{ Code; Err; Bytes; Files }
    $r = @{ Code = 0; Err = ''; Bytes = [long]0; Files = @() }
    try { if ($Abort) { try { $S.Proc.Kill() } catch { } }; $S.In.Close() } catch { }
    try { $S.Proc.WaitForExit() } catch { }
    for ($i = 0; $i -lt 6000 -and -not $S.Info.Done; $i++) { Start-Sleep -Milliseconds 20 }
    try { [void]$S.Ps.EndInvoke($S.Async) } catch { }
    try { $S.Ps.Dispose() } catch { }
    try { $r.Code = $S.Proc.ExitCode } catch { }
    try { $r.Err = ([string]$S.ErrTask.Result).Trim() } catch { }
    if ($S.Info.Error) { if ($r.Code -eq 0) { $r.Code = 1 }; $r.Err = (($r.Err + ' ' + $S.Info.Error).Trim()) }
    $r.Bytes = [long]$S.Info.Bytes; $r.Files = @($S.Info.Files)
    try { $S.Proc.Dispose() } catch { }
    return $r
}

function Get-EfCzPtSf($Tab, [long]$DiskSize, [int]$Sector, [string]$Disk) {
    # the sfdisk dump (disk-pt.sf) of the partition table
    $ss = [long]$Sector; $secs = [long]($DiskSize / $ss); $L = @()
    if ($Tab.Style -eq 'GPT') {
        $L += 'label: gpt'; $L += ('label-id: ' + $Tab.DiskGuid); $L += ('device: /dev/' + $Disk); $L += 'unit: sectors'
        $L += 'first-lba: 34'; $L += ('last-lba: ' + ($secs - 34)); $L += ('sector-size: ' + $Sector); $L += ''
        foreach ($p in $Tab.Partitions) {
            $L += ('/dev/' + $Disk + $p.Index + ' : start=' + ([long]($p.Offset / $ss)) + ', size=' + ([long]($p.Size / $ss)) + ', type=' + $p.TypeGuid + ', uuid=' + $p.PartGuid + $(if ($p.Name) { ', name="' + ($p.Name -replace '[^\x20-\x7E]', '_' -replace '"', '_') + '"' } else { '' }))
        }
    } else {
        $L += 'label: dos'; $L += ('label-id: 0x' + ('{0:x8}' -f [long]$Tab.Signature)); $L += ('device: /dev/' + $Disk); $L += 'unit: sectors'; $L += ('sector-size: ' + $Sector); $L += ''
        foreach ($p in $Tab.Partitions) {
            $L += ('/dev/' + $Disk + $p.Index + ' : start=' + ([long]($p.Offset / $ss)) + ', size=' + ([long]($p.Size / $ss)) + ', type=' + ('{0:x}' -f [int]$p.MbrType) + $(if ($p.Active) { ', bootable' } else { '' }))
        }
    }
    return ((($L -join "`n") + "`n"))
}

function Invoke-EffigiCzWrite {
    # a raw disk file as a Clonezilla image folder (-To, which must not exist). On a stop or a failure the half folder is
    # deleted. @{ Ok; Stopped; Message; Lines; Bytes; Files; Parts }
    param([Parameter(Mandatory = $true)][string]$Raw, [Parameter(Mandatory = $true)][string]$To, [string]$Level = 'normal', [int]$Sector = 512, [long]$SplitBytes = 0,
          [scriptblock]$OnProgress, [scriptblock]$ShouldStop, [string]$Zstd = '')
    $r = @{ Ok = $false; Stopped = $false; Message = ''; Lines = @(); Bytes = [long]0; Files = @(); Parts = @() }
    if (-not $Zstd) { $Zstd = (Get-EffigiPackTools).Zstd }
    if (-not $Zstd) { $r.Message = $script:EfNoZstd; return $r }
    if (-not (Test-Path -LiteralPath $Raw)) { $r.Message = ('The raw copy to pack is not there: ' + $Raw + '.'); return $r }
    if (Test-Path -LiteralPath $To) { $r.Message = 'A folder or file with this name is already there. Change the name.'; return $r }
    $lv = $script:EfPackLevels[$Level]; if (-not $lv) { $lv = 3 }
    $disk = $script:EfCzDiskName
    $size = [long](Get-Item -LiteralPath $Raw).Length
    $made = $false; $src = $null; $sink = $null
    try {
        $tab = Read-EffigiTable -Target $Raw -Size $size -Sector $Sector
        if ($tab.Style -eq 'RAW' -or -not @($tab.Partitions).Count) { $r.Message = 'This disk has no partition table Effigi can read (GPT or MBR with at least one partition), so it cannot be written as a Clonezilla image of a disk.'; return $r }
        New-Item -ItemType Directory -Path $To -ErrorAction Stop | Out-Null; $made = $true
        $src = [IO.File]::Open($Raw, 'Open', 'Read', 'ReadWrite')
        $r.Lines += ('Clonezilla image ' + $To + ': ' + $tab.Style + ' disk of ' + $size + ' bytes, ' + @($tab.Partitions).Count + ' partition(s), zstd level ' + $lv)
        $names = @()
        foreach ($p in $tab.Partitions) {
            $dev = $disk + $p.Index
            if ([long]$p.Size -lt $Sector) { $r.Lines += ('  ' + $dev + ': empty partition, no image'); continue }
            $kind = 'dd'; $bm = $null; $why = ''
            if ($p.Kind -eq 'extended') { $why = 'an extended partition, saved whole' }
            else {
                $boot = Read-EfBytes $Raw ([long]$p.Offset) 512
                if ($boot.Length -ge 11 -and [Text.Encoding]::ASCII.GetString($boot, 3, 8) -ceq 'NTFS    ') {
                    $bm = Get-EfCzNtfsBitmap -Target $Raw -Offset ([long]$p.Offset) -Sector $Sector
                    if ($bm.Ok -and [long]$bm.Clusters * $bm.ClusterSize -le [long]$p.Size) { $kind = 'ntfs' } else { $why = ('NTFS, but ' + $(if ($bm.Message) { $bm.Message } else { 'the volume is larger than its partition' }) + ': saved whole') }
                } else { $why = 'not NTFS (or not known): saved whole' }
            }
            $fsn = $(if ($kind -eq 'ntfs') { 'ntfs' } else { 'dd' })
            $name = $dev + '.' + $fsn + '-ptcl-img.zst'
            $sink = Start-EfCzSink $Zstd $lv $To $name $SplitBytes
            $base = [long]$p.Offset
            $prog = $(if ($OnProgress) { $OnProgress } else { $null })
            $w = Write-EfCzPtclStream -Raw $src -PartOff ([long]$p.Offset) -PartSize ([long]$p.Size) -Sector $Sector -Kind $kind -Bits $(if ($bm) { $bm.Bits } else { $null }) -Clusters $(if ($bm) { [long]$bm.Clusters } else { [long]0 }) -ClusterSize $(if ($bm) { [int]$bm.ClusterSize } else { 0 }) -Out $sink.In -OnProgress $prog -ShouldStop $ShouldStop
            if ($w.Stopped) { [void](Close-EfCzSink $sink -Abort); $sink = $null; $r.Stopped = $true; return $r }
            if (-not $w.Ok) { [void](Close-EfCzSink $sink -Abort); $sink = $null; $r.Message = ('The image of ' + $dev + ' could not be made: ' + $w.Message + '.'); return $r }
            $c = Close-EfCzSink $sink; $sink = $null
            if ([int]$c.Code -ne 0) { $r.Message = ('zstd could not pack the image of ' + $dev + ': ' + $(if ($c.Err) { $c.Err } else { 'it stopped with an error' }) + '.'); return $r }
            if ($SplitBytes -le 0 -and $c.Files.Count -ne 1) { $r.Message = ('zstd made ' + $c.Files.Count + ' files for ' + $dev + ' instead of one.'); return $r }
            $r.Bytes += [long]$c.Bytes; $r.Files += @($c.Files); $names += $dev
            $r.Parts += [pscustomobject]@{ Dev = $dev; Fs = $fsn; Used = [long]$w.Used; Total = [long]$w.Total; BlockSize = [int]$w.BlockSize; Packed = [long]$c.Bytes }
            $r.Lines += ('  ' + $dev + ': ' + $fsn + $(if ($why) { ' (' + $why + ')' } else { '' }) + ', ' + $w.Used + ' of ' + $w.Total + ' blocks of ' + $w.BlockSize + ' bytes, packed to ' + $c.Bytes + ' bytes in ' + $c.Files.Count + ' file(s)')
        }
        if (-not $names.Count) { $r.Message = 'No partition could be written.'; return $r }
        # ---- the small files (2553B)
        $enc = New-Object Text.ASCIIEncoding
        $put = { param([string]$N, [string]$T) [IO.File]::WriteAllText([IO.Path]::Combine($To, $N), $T, $enc) }
        $putb = { param([string]$N, [byte[]]$B) [IO.File]::WriteAllBytes([IO.Path]::Combine($To, $N), $B) }
        $first = [long]($tab.Partitions | ForEach-Object { $_.Offset } | Measure-Object -Minimum).Minimum
        $ss = [long]$Sector
        & $put ($disk + '-pt.sf') (Get-EfCzPtSf $tab $size $Sector $disk)
        & $put ($disk + '-pt.parted') ("Model: Effigi (experimental)`nDisk /dev/" + $disk + ': ' + [long]($size / $ss) + "s`nSector size (logical/physical): " + $Sector + 'B/' + $Sector + "B`nPartition Table: " + $(if ($tab.Style -eq 'GPT') { 'gpt' } else { 'msdos' }) + "`n")
        & $put 'parts' (($names -join ' ') + "`n")
        & $put 'disk' ($disk + "`n")
        & $put 'dev-fs.list' ("# <Device name> <File system>`n" + ((@($r.Parts) | ForEach-Object { '/dev/' + $_.Dev + ' ' + $(if ($_.Fs -eq 'dd') { 'raw' } else { $_.Fs }) }) -join "`n") + "`n")
        & $put 'blkdev.list' ('# NAME SIZE TYPE' + "`n" + '/dev/' + $disk + ' ' + $size + " disk`n" + ((@($tab.Partitions) | ForEach-Object { '/dev/' + $disk + $_.Index + ' ' + $_.Size + ' part' }) -join "`n") + "`n")
        & $put 'blkid.list' ((@($tab.Partitions) | ForEach-Object { '/dev/' + $disk + $_.Index + ': ' + $(if ($_.PartGuid) { 'PARTUUID="' + $_.PartGuid.ToLowerInvariant() + '"' } else { '' }) }) -join "`n") + "`n"
        & $put 'clonezilla-img' ("Clonezilla-style image folder made by Effigi in IanitorPE (experimental support: not yet restored by a real Clonezilla).`n")
        & $put 'Info-saved-by-cmd.txt' ("Made by Effigi (IanitorPE), not by Clonezilla. Each partition is a partclone image (format 0002, CRC-32 strips) packed with zstd. NTFS partitions hold their used clusters only; everything else is saved whole as dd.`nEXPERIMENTAL: a real Clonezilla has not yet restored this folder.`n")
        $f0 = [IO.File]::Open($Raw, 'Open', 'Read', 'ReadWrite')
        try {
            $rd = { param([long]$At, [int]$N) $b = New-Object byte[] $N; [void]$f0.Seek($At, [IO.SeekOrigin]::Begin); $got = 0; while ($got -lt $N) { $k = $f0.Read($b, $got, ($N - $got)); if ($k -le 0) { break }; $got += $k }; return , $b }
            if ($tab.Style -eq 'GPT') {
                & $putb ($disk + '-gpt-1st') (& $rd 0 ([int](34 * $ss)))
                & $putb ($disk + '-gpt-2nd') (& $rd ($size - 33 * $ss) ([int](33 * $ss)))
            } else {
                & $putb ($disk + '-mbr') (& $rd 0 512)
                if ($first -gt $ss -and $first -le (2048 * $ss)) { & $putb ($disk + '-hidden-data-after-mbr') (& $rd $ss ([int]($first - $ss))) }
            }
        } finally { $f0.Close() }
        $r.Files = @(Get-ChildItem -LiteralPath $To -File | ForEach-Object { $_.FullName })
        $r.Ok = $true
    } catch { $r.Message = ('The Clonezilla image could not be made (' + ([string]$_.Exception.Message).TrimEnd('.') + ')') }
    finally {
        if ($sink) { try { [void](Close-EfCzSink $sink -Abort) } catch { } }
        if ($src) { try { $src.Close() } catch { } }
        if (-not $r.Ok -and $made -and (Test-Path -LiteralPath $To)) { try { Remove-Item -LiteralPath $To -Recurse -Force -ErrorAction Stop } catch { $r.Message = ($r.Message + ' The half folder could not be deleted: ' + $To) } }
    }
    return $r
}

function Test-EffigiCzWritten {
    # the folder just written, read back with Effigi's own reader (every checksum, unpacked) and compared with the raw
    # copy it came from. @{ Ok; Stopped; Message; Lines }
    param([Parameter(Mandatory = $true)][string]$Folder, [Parameter(Mandatory = $true)][string]$Raw, [string]$JoinDir = '', [scriptblock]$OnProgress, [scriptblock]$ShouldStop)
    $r = @{ Ok = $false; Stopped = $false; Message = ''; Lines = @() }
    $size = [long](Get-Item -LiteralPath $Raw).Length
    $info = Get-EffigiCzInfo $Folder
    if (-not $info.Ok) { $r.Message = ('the folder cannot be read back: ' + $info.Message); return $r }
    if ([long]$info.DiskSize -ne $size) { $r.Message = ('the folder says a disk of ' + $info.DiskSize + ' bytes, the raw copy is ' + $size); return $r }
    $cmp = $null
    try {
        $cmp = [IO.File]::Open($Raw, 'Open', 'Read', 'ReadWrite')
        $ss = [long]$info.Sector
        # the small files against the raw copy
        foreach ($k in @('Mbr', 'Gpt1', 'Hidden')) {
            if (-not $info.Files[$k]) { continue }
            $b = [IO.File]::ReadAllBytes($info.Files[$k]); $x = New-Object byte[] $b.Length
            [void]$cmp.Seek($(if ($k -eq 'Hidden') { $ss } else { 0 }), [IO.SeekOrigin]::Begin); [void]$cmp.Read($x, 0, $x.Length)
            if ([BitConverter]::ToString($b) -ne [BitConverter]::ToString($x)) { $r.Message = ('the file ' + [IO.Path]::GetFileName([string]$info.Files[$k]) + ' differs from the start of the raw copy'); return $r }
        }
        if ($info.Files.Gpt2) {
            $b = [IO.File]::ReadAllBytes($info.Files.Gpt2); $x = New-Object byte[] $b.Length
            [void]$cmp.Seek($size - $b.Length, [IO.SeekOrigin]::Begin); [void]$cmp.Read($x, 0, $x.Length)
            if ([BitConverter]::ToString($b) -ne [BitConverter]::ToString($x)) { $r.Message = 'the backup GPT file differs from the end of the raw copy'; return $r }
        }
        foreach ($p in $info.Parts) {
            $P2 = [pscustomobject]@{ Dev = $p.Dev; Comp = $p.Comp; Files = $p.Files; Start = $p.Start; Sector = $ss }
            $pr = Restore-EfCzPartition $P2 $null ([long]$p.Size * $ss) $JoinDir $OnProgress $ShouldStop $cmp
            if ($pr.Stopped) { $r.Stopped = $true; return $r }
            if (-not $pr.Ok) { $r.Message = ('the image of ' + $p.Dev + ': ' + $pr.Message); return $r }
            $r.Lines += ('  ' + $p.Dev + ': ' + $pr.Fs + ', ' + $pr.Used + ' of ' + $pr.Total + ' blocks read back and equal to the raw copy, ' + $pr.Strips + ' checksum strips ok')
        }
        $r.Ok = $true
    } catch { $r.Message = ('the folder could not be compared (' + ([string]$_.Exception.Message).TrimEnd('.') + ')') }
    finally { if ($cmp) { try { $cmp.Close() } catch { } } }
    return $r
}

# End of IanitorEffigi.ps1 library.
