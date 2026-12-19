<#
  IanitorPhotoRec.ps1 - the PhotoRec engine shared by PhotoRec-I (ianitor-photorec.ps1) and Recover formatted disk's
  step 5 (ianitor-unformat.ps1), 1439A: one file, so a fix lands in both.

  PURE LIBRARY - dot-source it; no window code, runs nothing on load. PowerShell 5.1, ASCII only.

  How PhotoRec is driven:
  - PhotoRec from our own build (upstream git 02941e1, testdisk\source\patches\photorec-status-file.patch) runs in its scripted mode,
    "photorec_win.exe /log /d <out>\rec /cmd <device> <commands>", in its output folder, so photorec.log lands beside
    the files. The files go to <out>\rec.1, rec.2 ... (500 to a folder).
  - The patch: with PHOTOREC_STATUS_FILE set (Start-PrJob sets it for the child only) PhotoRec writes one status line
    about once a second (pass, phase, sector of total, files found, seconds) and a last line when every file is closed
    (done / stopped / nospace / noaccess). If <file>.stop exists it stops as after Ctrl+C: it finishes the file it is
    writing and quits, with no question on the console. A full target ends the run (nospace) instead of asking.
  - Without the patch (CGSecurity's own build) it still works the old way (817A): files are counted in the folder,
    done = no photorec_win left AND the folder unchanged for 3 checks; Stop kills it.
  - Only the type names in $script:PrKindTypes are used: each is one of PhotoRec's own, in git 02941e1 (a name it does not know
    stops it with "Syntax error in command line").

  Get-PrExe [-Exe p]                         photorec_win.exe on the stick, or ''
  Get-PrDevice -Kind disk|image -Number -Source   \\.\PhysicalDriveN (PhotoRec's own Windows name) or the image's path
  Get-PrTypes -Kinds <names>                 the PhotoRec type names for kinds (pictures documents video music archives)
  Get-PrCommand -Part n [-Kinds k | -Types t | -Everything] [-FreeOnly] [-Table gpt|mbr|''] [-MinPixels n] [-MinBytes n]
                                             the /cmd string (-MinPixels/-MinBytes: skip small JPG/PNG, photorec-image-min.patch)
  Read-PrPartitions -Path <photorec.log>     the partitions PhotoRec saw: No (its number for /cmd), Type, Start, Size, Fs, Label
  Test-PrFreeSpaceOk <part>                  1435C: "only the free space" possible (a file system PhotoRec can read)
  Get-PrPartitions -Exe -Device -Work        runs PhotoRec once to list them (no search), -> @{ Parts; Error }
  Start-PrJob -Exe -Device -Command -Out -Work   -> job; Update-PrJob (state), Get-PrProgress, Stop-PrJob
  Read-PrStatus -Path                        the status line as an object, or $null
  Get-PrKindOfExt -Ext                       pictures | documents | video | music | archives | other
  Get-PrFoundFiles -Out                      the files PhotoRec wrote (rec.* folders), without its own log files
  Get-PrResult -Job                          Total, Bytes, Kinds, Out, Stopped, Full, Error (when the job is done)
  Move-PrSorted -Out                         1437B: rec.* into Pictures, Documents, Video, Music, Archives, Other
#>

$script:PrInv = [System.Globalization.CultureInfo]::InvariantCulture

# 1436B: the kinds and PhotoRec's type names for them. mov covers mp4/m4a/3gp, riff covers avi/wav, asf covers
# wmv/wma, zip covers docx/xlsx/odt and zip, txt covers rtf/html/csv/xml, tif covers most camera raw files.
$script:PrKindTypes = [ordered]@{
    pictures  = @('jpg', 'png', 'gif', 'bmp', 'tif', 'psd', 'raf', 'crw', 'orf', 'rw2', 'mrw', 'x3f')
    documents = @('pdf', 'doc', 'zip', 'txt')
    video     = @('mov', 'mkv', 'riff', 'asf', 'mpg', 'flv')
    music     = @('mp3', 'flac', 'ogg', 'aif', 'ape', 'wv', 'amr', 'ra', 'mov', 'riff', 'asf')
    archives  = @('zip', '7z', 'rar', 'gz', 'bz2', 'xz', 'tar', 'cab', 'lzh', 'arj')
}
# 1437B: the folder each kind is sorted into
$script:PrKindFolders = [ordered]@{ pictures = 'Pictures'; documents = 'Documents'; video = 'Video'; music = 'Music'; archives = 'Archives'; other = 'Other' }
# PhotoRec's own files in its output folder: never counted as found, never sorted
$script:PrOwnFiles = @('photorec.log', 'photorec.ses', 'report.xml')
$script:PrStatusName = 'photorec-status.txt'

function Get-PrExe([string]$Exe = '') {
    if ($Exe -and (Test-Path -LiteralPath $Exe)) { return $Exe }
    foreach ($p in @((Join-Path $env:SystemDrive 'Program Files\TestDisk\photorec_win.exe'), 'X:\Program Files\TestDisk\photorec_win.exe')) {
        if (Test-Path -LiteralPath $p) { return $p }
    }
    return ''
}

function Get-PrDevice {
    # PhotoRec's Windows build lists disks as \\.\PhysicalDriveN; an image file goes by its full path
    param([string]$Kind, [int]$Number = -1, [string]$Source = '')
    if ($Kind -eq 'image') { return [System.IO.Path]::GetFullPath($Source) }
    if ($Number -lt 0) { return '' }
    return ('\\.\PhysicalDrive' + $Number)
}

function Get-PrTypes([string[]]$Kinds) {
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($k in @($Kinds)) {
        if (-not $script:PrKindTypes.Contains($k)) { throw ('No such kind of file: "' + $k + '".') }
        foreach ($t in $script:PrKindTypes[$k]) { if (-not $out.Contains($t)) { $out.Add($t) } }
    }
    return $out.ToArray()
}

function Get-PrCommand {
    # the /cmd string: [table,]<part>,options,keep_corrupted_file_no,fileopt,(everything,enable | everything,disable,
    # <type>,enable ...),freespace|wholespace,search. Part = PhotoRec's own number of the partition (Read-PrPartitions).
    # -MinPixels / -MinBytes (0 = off): skip small pictures, JPG and PNG only, with photorec-image-min.patch (upstream
    # PR 214): options,...,image_min_pixels,N,image_min_bytes,N. A picture whose size cannot be read is kept.
    param([Parameter(Mandatory = $true)][int]$Part, [string[]]$Kinds = @(), [string[]]$Types = @(), [switch]$Everything,
          [switch]$FreeOnly, [string]$Table = '', [int64]$MinPixels = 0, [int64]$MinBytes = 0)
    $o = @()
    if ($Table -eq 'gpt') { $o += 'partition_gpt' } elseif ($Table -eq 'mbr') { $o += 'partition_i386' }
    # 0 = the whole disk: PhotoRec numbers it 255 (NO_ORDER, src/common.h), and it is the first entry of its list
    $o += @($(if ($Part -le 0) { '255' } else { [string]$Part }), 'options', 'keep_corrupted_file_no')
    if ($MinPixels -gt 0) { $o += @('image_min_pixels', [string]$MinPixels) }
    if ($MinBytes -gt 0) { $o += @('image_min_bytes', [string]$MinBytes) }
    $o += 'fileopt'
    if ($Everything) { $o += @('everything', 'enable') }
    else {
        $ts = @($Types); if (-not $ts.Count) { $ts = @(Get-PrTypes $Kinds) }
        if (-not $ts.Count) { throw 'No kind of file chosen.' }
        $o += @('everything', 'disable')
        foreach ($t in $ts) { $o += @($t, 'enable') }
    }
    $o += @($(if ($FreeOnly) { 'freespace' } else { 'wholespace' }), 'search')
    return ($o -join ',')
}

function Join-PrArgs([string[]]$A) {
    # one command line for ProcessStartInfo; quotes only round an argument that needs them (a trailing backslash is doubled
    # before it). Quoted, the msys runtime of our PhotoRec turns \\.\PhysicalDrive0 into \.\PhysicalDrive0: no such device.
    return (($A | ForEach-Object { if ($_ -eq '' -or $_ -match '[\s"]') { '"' + ($_ -replace '(\\+)$', '$1$1') + '"' } else { $_ } }) -join ' ')
}

function Start-PrProcess([string]$Exe, [string[]]$A, [string]$Dir, [hashtable]$Env = @{}) {
    $si = New-Object System.Diagnostics.ProcessStartInfo
    $si.FileName = $Exe; $si.Arguments = (Join-PrArgs $A); $si.UseShellExecute = $false; $si.CreateNoWindow = $true
    $si.WorkingDirectory = $Dir
    # photorec_win.exe asks for elevation in its manifest. In the PE everything runs as administrator already; on the
    # laptop (tests on image files) RunAsInvoker lets it start without.
    $si.EnvironmentVariables['__COMPAT_LAYER'] = 'RunAsInvoker'
    foreach ($k in $Env.Keys) { $si.EnvironmentVariables[$k] = [string]$Env[$k] }
    return [System.Diagnostics.Process]::Start($si)
}

# ---------------------------------------------------------------------------------------------------------------------
# The partitions, as PhotoRec numbers them
# ---------------------------------------------------------------------------------------------------------------------

function Read-PrPartitions {
    # photorec.log lists every partition it saw, after the disk line, e.g.
    #   'Partition table type (auto): EFI GPT'
    #   ' 1 P MS Reserved                   34      32767      32734 [Microsoft reserved partition]'
    #   ' 2 P MS Data                    32768    1048447    1015680 [NEWVOL]'
    # and a whole-disk line (number 0). PhotoRec's own number is what /cmd wants. -> @(...) No, Type, Start, End, Size, Label
    param([Parameter(Mandatory = $true)][string]$Path)
    $out = New-Object System.Collections.Generic.List[object]
    if (-not (Test-Path -LiteralPath $Path)) { return @() }
    $lines = @()
    for ($try = 0; $try -lt 15 -and -not $lines.Count; $try++) {
        try { $fs = [System.IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite'); try { $lines = (New-Object System.IO.StreamReader($fs)).ReadToEnd() -split "`r?`n" } finally { $fs.Close() } }
        catch { Start-Sleep -Milliseconds 200 }
    }
    $table = ''; $last = $null
    foreach ($l in $lines) {
        if ($l -match '^Partition table type(?: \(auto\))?: (.+)$') { $table = $Matches[1].Trim(); continue }
        # the file system line under a partition: '     NTFS, blocksize=4096, 520 MB / 495 MiB'
        $fm = [regex]::Match($l, '^\s{3,}(NTFS|FAT12|FAT16|FAT32|exFAT|ext2|ext3|ext4|HFS\+?|ReFS|Btrfs|XFS)\b')
        if ($fm.Success -and $last) { if (-not $last.Fs) { $last.Fs = $fm.Groups[1].Value }; continue }
        $m = [regex]::Match($l, '^\s*(\d+)\s+([*PLED])\s+(\S.*?)\s+(\d+)\s+(\d+)\s+(\d+)(\s+\[.*\])?\s*$')
        # an MBR disk lists cylinder head sector for start and end, then the size: ' 1 P FAT16 >32M  0 32 33  76 157 17  1228800'.
        # Start and End in sectors are not in that line (-1); nothing reads them.
        $chs = [regex]::Match($l, '^\s*(\d+)\s+([*PLED])\s+(\S.*?)\s+\d+\s+\d+\s+\d+\s+\d+\s+\d+\s+\d+\s+(\d+)(\s+\[.*\])?\s*$')
        $isChs = $chs.Success
        if ($isChs) { $m = $chs }
        if (-not $m.Success) { if ($l.Trim() -and $l -notmatch '^\s') { $last = $null }; continue }
        $no = [int]$m.Groups[1].Value
        $dup = @($out | Where-Object { $_.No -eq $no })
        if ($dup.Count) { $last = $dup[0]; continue }
        $label = ''; $pname = ''
        $br = $m.Groups[$(if ($isChs) { 5 } else { 7 })].Value.Trim()
        if ($br) {
            $parts = @([regex]::Matches($br, '\[([^\]]*)\]') | ForEach-Object { $_.Groups[1].Value })
            if ($parts.Count -ge 2) { $pname = $parts[0]; $label = $parts[$parts.Count - 1] } elseif ($parts.Count -eq 1) { $label = $parts[0] }
        }
        $last = [pscustomobject]@{ No = $no; Status = $m.Groups[2].Value; Type = $m.Groups[3].Value.Trim(); Start = $(if ($isChs) { [int64]-1 } else { [int64]$m.Groups[4].Value })
                                   End = $(if ($isChs) { [int64]-1 } else { [int64]$m.Groups[5].Value }); Size = [int64]$m.Groups[$(if ($isChs) { 4 } else { 6 })].Value; Label = $label; PartName = $pname; Table = $table; Fs = '' }
        $out.Add($last)
    }
    return $out.ToArray()
}

function Test-PrFreeSpaceOk($P) {
    # 1435C: "only the free space" needs a file system PhotoRec can read the used space of (photorec.c remove_used_space)
    return ($P -and [string]$P.Fs -in @('NTFS', 'FAT12', 'FAT16', 'FAT32', 'exFAT', 'ext2', 'ext3', 'ext4'))
}

function Get-PrPartitions {
    # one short PhotoRec run that lists the partitions and searches nothing ("<device>" + a command that only picks the
    # whole disk and leaves). -> @{ Parts; Error; Log }
    param([Parameter(Mandatory = $true)][string]$Exe, [Parameter(Mandatory = $true)][string]$Device, [Parameter(Mandatory = $true)][string]$Work, [int]$TimeoutSec = 15)
    $dir = Join-Path $Work ('list-' + (Get-Date -Format 'HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0, 4))
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $log = Join-Path $dir 'photorec.log'
    $p = Start-PrProcess $Exe @('/log', '/d', (Join-Path $dir 'rec'), '/cmd', $Device, 'options') $dir
    # this runs before the window is shown: on a system where the helper never returns the window must still open
    if (-not $p.WaitForExit($TimeoutSec * 1000)) { try { $p.Kill() } catch { }; return @{ Parts = @(); Error = 'The PhotoRec helper program did not respond on this system, so the partitions cannot be listed.'; Log = $log } }
    $parts = @(Read-PrPartitions -Path $log)
    $err = ''
    if (-not $parts.Count) {
        $lt = ''; try { $lt = [System.IO.File]::ReadAllText($log) } catch { }
        if ($lt -match 'Unable to open|No harddisk found') { $err = 'PhotoRec could not open the disk.' } else { $err = 'PhotoRec saw no partitions on it.' }
    }
    return @{ Parts = $parts; Error = $err; Log = $log }
}

# ---------------------------------------------------------------------------------------------------------------------
# A run
# ---------------------------------------------------------------------------------------------------------------------

function Start-PrJob {
    # one PhotoRec run. $Out: the output folder (made here; photorec.log goes there too). $Work: where the status file
    # and the stop file live (not the target: a full target must not stop the status). Returns the job.
    param([Parameter(Mandatory = $true)][string]$Exe, [Parameter(Mandatory = $true)][string]$Device,
          [Parameter(Mandatory = $true)][string]$Command, [Parameter(Mandatory = $true)][string]$Out,
          [Parameter(Mandatory = $true)][string]$Work)
    New-Item -ItemType Directory -Force -Path $Out | Out-Null
    $sd = Join-Path $Work ('status-' + (Get-Date -Format 'HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0, 4))
    New-Item -ItemType Directory -Force -Path $sd | Out-Null
    $st = Join-Path $sd $script:PrStatusName
    $started = Get-Date
    $p = Start-PrProcess $Exe @('/log', '/d', (Join-Path $Out 'rec'), '/cmd', $Device, $Command) $Out @{ PHOTOREC_STATUS_FILE = $st }
    return [pscustomobject]@{ Proc = $p; Out = $Out; Status = $st; StopFile = ($st + '.stop'); Log = (Join-Path $Out 'photorec.log')
                              Device = $Device; Command = $Command; Started = $started; State = 'running'; Last = $null
                              Found = 0; Seen = ''; Same = 0; StopAsked = $null; Stopped = $false; Killed = $false
                              PhaseKey = ''; PhaseAt = $started; PhaseSector = [int64]0; Patched = $false }
}

function Read-PrStatus([string]$Path) {
    # 'PHOTOREC-STATUS 1 state=running phase=main pass=1 sector=123 total=1015680 files=12 elapsed=30 dest=/x/rec'
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $null }
    $t = ''
    try {
        $fs = [System.IO.File]::Open($Path, 'Open', 'Read', ([System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete))
        try { $t = (New-Object System.IO.StreamReader($fs)).ReadToEnd() } finally { $fs.Close() }
    } catch { return $null }
    $m = [regex]::Match($t, '^PHOTOREC-STATUS 1 state=(\S+) phase=(\S+) pass=(\d+) sector=(\d+) total=(\d+) files=(\d+) elapsed=(\d+) dest=(.*?)\r?\n')
    if (-not $m.Success) { return $null }
    return [pscustomobject]@{ State = $m.Groups[1].Value; Phase = $m.Groups[2].Value; Pass = [int]$m.Groups[3].Value
                              Sector = [int64]$m.Groups[4].Value; Total = [int64]$m.Groups[5].Value; Files = [int]$m.Groups[6].Value
                              Elapsed = [int64]$m.Groups[7].Value; Dest = $m.Groups[8].Value }
}

function Get-PrRunning($J) {
    # every photorec_win started since the job began (a Cygwin program can hand over to a second process)
    $mine = @()
    try { if (-not $J.Proc.HasExited) { $mine += $J.Proc } } catch { }
    $others = @(Get-Process photorec_win -ErrorAction SilentlyContinue | Where-Object { try { $_.StartTime -ge $J.Started.AddSeconds(-2) } catch { $true } })
    foreach ($o in $others) { if (-not @($mine | Where-Object { $_.Id -eq $o.Id }).Count) { $mine += $o } }
    return $mine
}

function Get-PrFoundFiles([string]$Out) {
    # the files PhotoRec wrote: in its rec.N folders (and, after sorting, the kind folders), not its own log files
    if (-not (Test-Path -LiteralPath $Out)) { return @() }
    $dirs = @(Get-ChildItem -LiteralPath $Out -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^rec\.\d+$' -or $script:PrKindFolders.Values -contains $_.Name })
    $files = @()
    foreach ($d in $dirs) { $files += @(Get-ChildItem -LiteralPath $d.FullName -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $script:PrOwnFiles -notcontains $_.Name.ToLower() }) }
    return $files
}

function Update-PrJob($J) {
    # call about once a second. -> 'running' | 'stopping' | 'finishing' | 'done'
    # finishing = no PhotoRec left, waiting until its files are all there (817A)
    if ($J.State -eq 'done') { return 'done' }
    $s = Read-PrStatus $J.Status
    if ($s) { $J.Last = $s; $J.Patched = $true; $J.Found = $s.Files }
    $running = @(Get-PrRunning $J).Count
    if ($J.StopAsked -and $running -and ((Get-Date) - $J.StopAsked).TotalSeconds -gt 45) {
        # it did not stop by itself (the old build has no stop file): kill it
        foreach ($pp in @(Get-PrRunning $J)) { try { $pp.Kill() } catch { } }
        $J.Killed = $true; $running = 0
    }
    if ($running) { $J.State = $(if ($J.StopAsked) { 'stopping' } else { 'running' }); return $J.State }
    $final = ($s -and $s.State -ne 'running')
    if ($final) { $J.State = 'done'; return 'done' }
    # no final line (an unpatched build, a kill, a crash): the folder must stay the same for 3 checks
    $files = @(Get-PrFoundFiles $J.Out)
    if (-not $J.Patched) { $J.Found = $files.Count }
    $now = ('{0}/{1}' -f $files.Count, ($files | Measure-Object Length -Sum).Sum)
    if ($now -eq $J.Seen) { $J.Same++ } else { $J.Same = 0 }
    $J.Seen = $now
    if ($J.Same -ge 3) { $J.State = 'done'; return 'done' }
    $J.State = 'finishing'; return 'finishing'
}

function Get-PrProgress($J) {
    # -> @{ Pct; Left (seconds, or -1); Phase; Pass; Files; Elapsed } from the status line, or $null (no patch / not yet)
    $s = $J.Last
    if (-not $s) { return $null }
    $key = $s.Phase + '/' + $s.Pass
    if ($key -ne $J.PhaseKey) { $J.PhaseKey = $key; $J.PhaseAt = Get-Date; $J.PhaseSector = $s.Sector }
    $pct = 0.0; if ($s.Total -gt 0) { $pct = [Math]::Min(100.0, 100.0 * $s.Sector / $s.Total) }
    $left = -1
    $secs = ((Get-Date) - $J.PhaseAt).TotalSeconds
    $done = $s.Sector - $J.PhaseSector
    if ($s.Phase -eq 'main' -and $secs -ge 5 -and $done -gt 0) { $left = [int](($s.Total - $s.Sector) * $secs / $done) }
    return [pscustomobject]@{ Pct = $pct; Left = $left; Phase = $s.Phase; Pass = $s.Pass; Files = $s.Files; Elapsed = $s.Elapsed }
}

function Stop-PrJob {
    # the patched PhotoRec stops by itself when the stop file appears (it finishes the file it is writing); the old
    # build is killed at once (it has no stop file), or any build with -Now; Update-PrJob kills one that is still there 45 s later
    param($J, [switch]$Now)
    if (-not $J -or $J.State -eq 'done') { return }
    $J.Stopped = $true
    if (-not $J.StopAsked) { $J.StopAsked = Get-Date; try { [System.IO.File]::WriteAllText($J.StopFile, 'stop') } catch { } }
    if ($Now -or (-not $J.Patched -and ((Get-Date) - $J.Started).TotalSeconds -gt 10)) { foreach ($pp in @(Get-PrRunning $J)) { try { $pp.Kill() } catch { } }; $J.Killed = $true }
}

# ---------------------------------------------------------------------------------------------------------------------
# What was found
# ---------------------------------------------------------------------------------------------------------------------

function Get-PrKindOfExt([string]$Ext) {
    $e = $Ext.TrimStart('.').ToLower()
    if ($e -in @('jpg', 'jpeg', 'png', 'gif', 'bmp', 'tif', 'tiff', 'psd', 'cr2', 'cr3', 'nef', 'arw', 'dng', 'orf', 'rw2', 'raf', 'crw', 'mrw', 'x3f', 'pef', 'srw', 'heic', 'webp')) { return 'pictures' }
    if ($e -in @('doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'odt', 'ods', 'odp', 'odg', 'pdf', 'txt', 'rtf', 'csv', 'html', 'htm', 'xml', 'wpd', 'pub', 'vsd', 'msg', 'eml')) { return 'documents' }
    if ($e -in @('mov', 'mp4', 'm4v', '3gp', '3g2', 'avi', 'mkv', 'wmv', 'asf', 'mpg', 'mpeg', 'm2ts', 'ts', 'webm', 'flv')) { return 'video' }
    if ($e -in @('mp3', 'flac', 'ogg', 'oga', 'opus', 'wav', 'm4a', 'm4b', 'wma', 'aif', 'aiff', 'ape', 'wv', 'amr', 'ra', 'mid')) { return 'music' }
    if ($e -in @('zip', '7z', 'rar', 'gz', 'tgz', 'bz2', 'xz', 'tar', 'cab', 'lzh', 'arj')) { return 'archives' }
    return 'other'
}

function Test-PrTargetWritable([string]$Dir) {
    # '' when a file can be written in $Dir, else why not. PhotoRec itself says nothing when it finds no file to write.
    $f = Join-Path $Dir ('.ianitor-write-test-' + [guid]::NewGuid().ToString('N'))
    try { [System.IO.File]::WriteAllText($f, 'x'); Remove-Item -LiteralPath $f -Force; return '' }
    catch { return $_.Exception.Message }
}

function Get-PrResult($J) {
    # when Update-PrJob says done: what it found and how it ended. Full = the target filled up (1438A).
    $files = @(Get-PrFoundFiles $J.Out)
    $kinds = [ordered]@{}; foreach ($k in $script:PrKindFolders.Keys) { $kinds[$k] = 0 }
    foreach ($f in $files) { $kinds[(Get-PrKindOfExt $f.Extension)]++ }
    $res = [pscustomobject]@{ Total = $files.Count; Bytes = [double](($files | Measure-Object Length -Sum).Sum); Kinds = $kinds; Out = $J.Out
                              Stopped = [bool]$J.Stopped; Full = $false; Error = ''; Seconds = [int]((Get-Date) - $J.Started).TotalSeconds }
    if ($J.Last) {
        if ($J.Last.State -eq 'nospace') { $res.Full = $true }
        elseif ($J.Last.State -eq 'noaccess') { $res.Error = ('PhotoRec could not write in ' + $J.Out + '.') }
        elseif ($J.Last.State -eq 'stopped') { $res.Stopped = $true }
    }
    if (Test-Path -LiteralPath $J.Log) {
        $lt = ''; try { $lt = [System.IO.File]::ReadAllText($J.Log) } catch { }
        if ($lt -match 'Syntax error in command line') { $res.Error = ('PhotoRec did not accept its settings (see ' + $J.Log + '). Nothing was searched.') }
        elseif ($lt -match 'Unable to open|No harddisk found') { $res.Error = ('PhotoRec could not open the disk (see ' + $J.Log + ').') }
        elseif (-not $J.Last -and $lt -match 'Cannot create file|No space left') { $res.Full = $true }
    }
    return $res
}

function Move-PrSorted {
    # 1437B: move what PhotoRec wrote (rec.1, rec.2 ...) into Pictures, Documents, Video, Music, Archives, Other under
    # $Out, names kept (a clash gets " (2)"). report.xml goes to $Out beside photorec.log. Empty rec.N folders are removed.
    # -> @{ Moved; Kinds; Failed }
    param([Parameter(Mandatory = $true)][string]$Out)
    $kinds = [ordered]@{}; foreach ($k in $script:PrKindFolders.Keys) { $kinds[$k] = 0 }
    $moved = 0; $failed = 0
    $recs = @(Get-ChildItem -LiteralPath $Out -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^rec\.\d+$' } | Sort-Object { [int]($_.Name -replace '^rec\.', '') })
    foreach ($d in $recs) {
        foreach ($f in @(Get-ChildItem -LiteralPath $d.FullName -Recurse -File -ErrorAction SilentlyContinue)) {
            $low = $f.Name.ToLower()
            if ($low -eq 'report.xml') {
                $to = Join-Path $Out $(if ($d.Name -eq 'rec.1') { 'report.xml' } else { 'report-' + $d.Name + '.xml' })
                try { Move-Item -LiteralPath $f.FullName -Destination $to -Force } catch { $failed++ }
                continue
            }
            if ($script:PrOwnFiles -contains $low) { continue }
            $k = Get-PrKindOfExt $f.Extension
            $dir = Join-Path $Out $script:PrKindFolders[$k]
            if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
            $to = Join-Path $dir $f.Name
            $n = 2
            while (Test-Path -LiteralPath $to) { $to = Join-Path $dir ([System.IO.Path]::GetFileNameWithoutExtension($f.Name) + ' (' + $n + ')' + $f.Extension); $n++ }
            try { Move-Item -LiteralPath $f.FullName -Destination $to; $moved++; $kinds[$k]++ } catch { $failed++ }
        }
        if (-not @(Get-ChildItem -LiteralPath $d.FullName -Recurse -File -ErrorAction SilentlyContinue).Count) { try { Remove-Item -LiteralPath $d.FullName -Recurse -Force } catch { } }
    }
    return @{ Moved = $moved; Kinds = $kinds; Failed = $failed }
}
