<#
  IanitorEffigiWorker.ps1 - Effigi's worker: ONE copy of ONE old disk to ONE new disk, in its own hidden PowerShell
  process, so the window stays responsive through a copy of hours (Viper's and the Fake drive check's pattern).
  PowerShell 5.1, ASCII only.

  -Job <file.json>:
    OldNumber, NewNumber    the disks as picked (with OldIdentity / NewIdentity: the worker stops if either changed)
    CopiesRoot              where copy folders live (<stick>\ianitorpe\copies); the folder of the same pair is used
                            again (517A), else a new one
    Fresh                   true = a new copy folder even when this pair has one (the window's "Start fresh")
    EveryByte               1455A: true = copy every byte of the From disk, also its empty space (for TestDisk); the
                            copy is never changed afterwards (1470A). Its copy folder is marked Mode every-byte.
    Bin, NtfsBin            the tools (Get-EffigiTools)
    StatusPath, StopPath    status out (JSON, rewritten about twice a second), Stop in (the file appears = stop and
                            keep what is copied)
    Phase                   'all' (default) | 'copy' (stop after the copy) | 'after' (only the steps after a copy)
    TimeoutSec              526A (0 = none). PROVISIONAL default 300 s until the test sets it.
    OldImage                an image file as the From disk instead of OldNumber (1356A: image to disk, image to image)
    NewImage                the image file to copy INTO instead of NewNumber (.vhdx or .img, 1350B / 1357A). It is made
                            when the used space is known and there is room (Test-EffigiImageTarget); a stopped copy goes
                            on in the same file. A VHD/VHDX is attached for the copy and detached at the end.
    Notes                   2530A: the person's "Notes for the report" (text, may be empty); goes into the report as written
    Verify                  2528B: true = after the copy, read the From disk a second time and compare it with the copy
                            (only when the copy ended with nothing unreadable; 513B: a failing disk is never read twice)
    Unhidden                true = the window unhid an HPA on the From disk before this job (the report says so)
    FakeJson                TEST ONLY: disks from a JSON file of image files (Get-EffigiDisks -FakeJson)
    FakeVolumes             TEST ONLY: volumes from a JSON file (Get-EffigiVolumes -FakeJson), for the room check
    TestBadMap, MaxRate     TEST ONLY: ddrescue test mode (these areas fail to read) and a read-rate cap (to test Stop)
  Status: State (running | done | failed | stopped | quiet), Phase, Area, Pct, Rescued, Bad, Domain, Message, Folder,
  Map, DomainFile, Steps (after-copy results), Plan (areas with names and sizes), Report (the text report's path,
  every-byte copies only), Updated.
  Evidence (2526B-2532A, 9 Dec 2026): the From disk is set read-only in Windows for the job and set back at the end;
  hidden space is read as Viper reads it; a job that ends with unreadable parts fills them with zeros on the To disk
  (2529A); an every-byte copy is read once more on the To side for SHA-256 and MD5, optionally compared with a second
  read of the From disk, and ends with a text report (copy folder, beside an image, the stick's logs).
  quiet = ddrescue gave up because the old disk stopped answering (526A): "let it cool, Go on" starts the same job
  again and it goes on from the map.

  Order: same disks? -> /dev/sdX check of both (563A) -> copy folder -> table backups of both disks (IanitorPartBackup)
  -> plan ($Bitmap once, domain map) -> ddrescue -n per area in plan order -> ddrescue -r3 per area -> after steps.
  Everything is logged to <copy folder>\effigi.log.
#>
param([Parameter(Mandatory = $true)][string]$Job)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'IanitorEffigi.ps1')

$script:Wj = Get-Content -LiteralPath $Job -Raw | ConvertFrom-Json
$script:St = [ordered]@{ State = 'running'; Phase = 'Getting ready'; Area = ''; Pct = 0; Rescued = 0; Bad = 0; Domain = 0
                         Message = ''; Folder = ''; Map = ''; DomainFile = ''; Steps = @(); Plan = @(); Updated = '' }
$script:LastStatus = [DateTime]::MinValue
$script:LogFile = ''

function Write-Status([switch]$Force) {
    $now = Get-Date
    if (-not $Force -and ($now - $script:LastStatus).TotalMilliseconds -lt 400) { return }
    $script:LastStatus = $now; $script:St.Updated = $now.ToString('o')
    $tmp = [string]$script:Wj.StatusPath + '.tmp'
    try {
        [IO.File]::WriteAllText($tmp, ($script:St | ConvertTo-Json -Compress -Depth 6), (New-Object Text.ASCIIEncoding))
        Move-Item -LiteralPath $tmp -Destination ([string]$script:Wj.StatusPath) -Force
    } catch { }
}

$script:LogHeld = New-Object System.Collections.Generic.List[string]   # lines written before the job has its folder (the E01 steps come first)

function Write-Log([string]$s) {
    $line = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  ' + $s
    if (-not $script:LogFile) { $script:LogHeld.Add($line); return }
    try {
        if ($script:LogHeld.Count) { [IO.File]::AppendAllText($script:LogFile, (($script:LogHeld.ToArray() -join "`r`n") + "`r`n"), (New-Object Text.ASCIIEncoding)); $script:LogHeld.Clear() }
        [IO.File]::AppendAllText($script:LogFile, $line + "`r`n", (New-Object Text.ASCIIEncoding))
    } catch { }
}

$script:Attached = New-Object System.Collections.Generic.List[string]   # images this run attached: detached on every way out

function Close-EfImages {
    foreach ($p in @($script:Attached)) { $d = Dismount-EffigiImage -Path $p; Write-Log ('image: ' + $d.Message) }
    $script:Attached.Clear()
}

$script:InUse = New-Object System.Collections.Generic.List[int]   # disks this run wrote an in-use note for (1426A)

function Set-EfInUse($Disk, [string]$Doing, [bool]$Writes) {
    # 1426A: the shared note (IanitorDiskShared.ps1) that this disk is in use; real disks only (an image file has no
    # disk number other tools see). NON-FATAL: without the shared file no note is written.
    if (-not $Disk -or $Disk.ImageFile -or [int]$Disk.Number -lt 0) { return }
    if (-not (Get-Command Set-IanitorDiskInUse -ErrorAction SilentlyContinue)) { return }
    try { [void](Set-IanitorDiskInUse -Tool 'effigi' -Doing $Doing -Writes $Writes -Disk $Disk); $script:InUse.Add([int]$Disk.Number); Write-Log ('in-use note: disk ' + $Disk.Number + ', ' + $Doing) } catch { Write-Log ('in-use note not written: ' + $_.Exception.Message) }
}

function Clear-EfInUse {
    foreach ($n in @($script:InUse)) { try { Clear-IanitorDiskInUse -Tool 'effigi' -Number $n } catch { } }
    $script:InUse.Clear()
}

$script:RO = $null     # what Set-EffigiOldReadOnly did to the From disk (set back on every way out)
$script:Filled = $false
# the evidence table of this job (New-EffigiReportText reads it); Enabled = an every-byte copy, which gets hashes and a report
$script:Ev = @{ Enabled = $false; Notes = [string]$script:Wj.Notes; Started = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); Ended = ''; State = ''; Message = ''
                EveryByte = [bool]$script:Wj.EveryByte; Old = $null; New = $null; OldImage = [string]$script:Wj.OldImage; NewImage = [string]$script:Wj.NewImage
                ToolLines = @(); ReadOnly = $null; Restore = $null; Hidden = $null; Unhidden = [bool]$script:Wj.Unhidden; BadRuns = @(); BadBytes = [long]0
                Fill = $null; Hashes = $null; Verify = $null; Folder = ''; Map = ''; DomainFile = ''; Tools = $null }

function Write-EfReport([string]$State, [string]$Msg) {
    # DI-RO-17: the report, once the job has ended with a result (done or failed); NON-FATAL
    $ev = $script:Ev
    if (-not $ev.Enabled -or -not $ev.Folder -or -not $ev.Old -or -not $ev.New) { return }
    try {
        $ev.State = $State; $ev.Message = $Msg; $ev.Ended = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        if ($ev.Map -and $ev.DomainFile -and (Test-Path -LiteralPath $ev.Map)) {
            $ur = @(Get-EffigiUnreadRuns -Map $ev.Map -DomainFile $ev.DomainFile)
            $ev.BadRuns = $ur; $b = [long]0; foreach ($r in $ur) { $b += ([long]$r[1] - [long]$r[0]) }; $ev.BadBytes = $b
        }
        $t = $ev.Tools
        if ($t) { $ev.ToolLines = @((Get-EfToolLine $t.Ddrescue 'ddrescue'), (Get-EfToolLine $t.Sgdisk 'sgdisk64')) }
        $root = [string]$script:Wj.CopiesRoot; if (-not $root) { $root = Get-EffigiCopiesRoot }
        $p = Write-EffigiReport -Ev $ev -Folder $ev.Folder -CopiesRoot $root -Image $(if ($ev.NewImage) { $ev.NewImage } else { '' })
        $script:St.Report = $p
        Write-Log ('report: ' + $p)
    } catch { Write-Log ('report NOT written: ' + $_.Exception.Message) }
}

function Restore-EfReadOnly {
    if (-not $script:RO) { return '' }
    $rs = Restore-EffigiOldReadOnly $script:RO
    Write-Log ('From disk read-only, at the end: ' + $rs.Message)
    $script:Ev.Restore = $rs; $script:RO = $null
    if ($rs.Ok) { return '' } else { return $rs.Message }
}

function Exit-EfJob([string]$State, [string]$Msg) {
    # an E01 result: the finished raw copy is packed, read back and checked before the job counts as done
    if ($State -eq 'done' -and $script:Ewf.Dst -and -not $script:Ewf.Done) {
        $script:Ewf.Done = $true
        $pk = @{ State = 'failed'; Message = '' }
        try { $pk = Invoke-EfEwfPack $Msg } catch { Write-Log ('ERROR while packing: ' + $_.Exception.Message + ' (line ' + $_.InvocationInfo.ScriptLineNumber + ')'); $pk.Message = ('The E01 could not be made: ' + ([string]$_.Exception.Message).TrimEnd('.') + '.') }
        $State = $pk.State; $Msg = $pk.Message
    }
    # a .zst result: the same way (packed, read back whole, checked)
    if ($State -eq 'done' -and $script:Pk.Dst -and -not $script:Pk.Done) {
        $script:Pk.Done = $true
        $pk = @{ State = 'failed'; Message = '' }
        if ((Get-EfImageFormat $script:Pk.Dst) -eq 'clonezilla') {
            # 2550A-2553B: a Clonezilla image folder
            try { $pk = Invoke-EfCzPack $Msg } catch { Write-Log ('ERROR while writing the Clonezilla image: ' + $_.Exception.Message + ' (line ' + $_.InvocationInfo.ScriptLineNumber + ')'); $pk.Message = ('The Clonezilla image could not be made: ' + ([string]$_.Exception.Message).TrimEnd('.') + '.') }
        } else {
            try { $pk = Invoke-EfZstPack $Msg } catch { Write-Log ('ERROR while packing: ' + $_.Exception.Message + ' (line ' + $_.InvocationInfo.ScriptLineNumber + ')'); $pk.Message = ('The zstd file could not be made: ' + ([string]$_.Exception.Message).TrimEnd('.') + '.') }
        }
        $State = $pk.State; $Msg = $pk.Message
    }
    Remove-EfEwfTemps $State
    Remove-EfPackTemps $State
    Clear-EfInUse
    $roWarn = Restore-EfReadOnly
    if ($roWarn) { $Msg = ($Msg.TrimEnd() + ' Warning: ' + $roWarn) }
    Close-EfImages
    Remove-EfMrTemps $State   # after the VHDX is detached
    # 1511: a tool still open beside Effigi (Disk Generalmajor) is told that the To disk may have changed, so it reads the
    # disks again (Get-IanitorDisksChanged); NON-FATAL
    if ([int]$script:Wj.NewNumber -ge 0 -and -not [string]$script:Wj.FakeJson -and (Get-Command Set-IanitorDisksChanged -ErrorAction SilentlyContinue)) { try { Set-IanitorDisksChanged -Tool 'effigi' -Number ([int]$script:Wj.NewNumber) } catch { } }
    $script:St.State = $State; $script:St.Message = $Msg
    Write-Log ('END ' + $State + ': ' + $Msg)
    if ($State -in @('done', 'failed')) { Write-EfReport $State $Msg }
    Write-Status -Force
    exit 0
}

function Test-StopAsked { return ([string]$script:Wj.StopPath -and (Test-Path -LiteralPath ([string]$script:Wj.StopPath))) }

function Wait-EfQemu($Proc, [string]$Base, [scriptblock]$OnTick) {
    # polls qemu-img until it ends or Stop is asked (then kills it). @{ Stopped; Code; Err (its last lines) }
    $stopped = $false
    while (-not $Proc.HasExited) {
        Start-Sleep -Milliseconds 400
        & $OnTick (Read-EffigiQemuPct $Base); Write-Status
        if (Test-StopAsked) { try { Stop-Process -Id $Proc.Id -Force } catch { }; $stopped = $true; break }
    }
    try { $Proc.WaitForExit() } catch { }
    $code = $null; try { $code = $Proc.ExitCode } catch { }
    $err = ''; foreach ($x in @(($Base + '.err.txt'), ($Base + '.out.txt'))) { try { $err += [IO.File]::ReadAllText($x) } catch { } }
    $last = ((@(($err -replace '\r', "`n") -split "`n") | Where-Object { $_ -match '\S' -and $_ -notmatch '^\s*\(\d' }) | Select-Object -Last 3) -join ' / '
    return @{ Stopped = $stopped; Code = $code; Err = $last.Trim() }
}

function Remove-EfHalfFile([string]$Path) {
    for ($i = 0; $i -lt 10 -and (Test-Path -LiteralPath $Path); $i++) { try { Remove-Item -LiteralPath $Path -Force -ErrorAction Stop } catch { Start-Sleep -Milliseconds 300 } }
    Write-Log ('half file ' + $Path + $(if (Test-Path -LiteralPath $Path) { ' could NOT be deleted' } else { ' deleted' }))
}

# ---------------------------------------------------------------------------
# E01 / Ex01 (9 Dec 2026). An E01 as the From image is unpacked into a raw working file first, and the job then runs
# on that file (2542A's way). An E01 as the result: the job runs into a raw working file as for any .img, and when it
# is done the file is packed into the E01, the E01 is read back and checked, and the working file is deleted.
# Job fields: Ewf = @{ Compression none|fast|best; SegmentBytes; Case; Evidence; Examiner; Description } (2538A,
# 2539B; Notes is the job's own Notes), EwfBin = the folder of the four E01 programs (else the stick's).
# ---------------------------------------------------------------------------
$script:Ewf = @{ Src = ''; SrcTemp = ''; SrcInfo = $null; Dst = ''; DstTemp = ''; PackFrom = ''; IsConvert = $false; Done = $false; Tools = $null; Work = '' }

function Set-EfJobValue([string]$Name, $Value) { $script:Wj | Add-Member -NotePropertyName $Name -NotePropertyValue $Value -Force }

function Wait-EfEwf($Proc, [string]$Base, [scriptblock]$OnTick) {
    # polls an E01 program until it ends or Stop is asked (then kills it). @{ Stopped; Code; Text; Said }
    $stopped = $false
    while (-not $Proc.HasExited) {
        Start-Sleep -Milliseconds 400
        & $OnTick (Read-EffigiEwfPct $Base); Write-Status
        if (Test-StopAsked) { try { Stop-Process -Id $Proc.Id -Force } catch { }; $stopped = $true; break }
    }
    try { $Proc.WaitForExit() } catch { }
    $code = $null; try { $code = $Proc.ExitCode } catch { }
    $txt = ''; foreach ($x in @(($Base + '.out.txt'), ($Base + '.err.txt'))) { try { $txt += [IO.File]::ReadAllText($x) + "`n" } catch { } }
    $said = Get-EfEwfSaid $txt
    return @{ Stopped = $stopped; Code = $code; Text = $txt; Said = $said; Failed = [bool]($code -ne 0 -or $said.Bad) }
}

function Get-EfFreeAt([string]$Dir, $Vols) {
    # the free bytes where a working file would go; -1 = it cannot be written there
    if (-not $Dir -or -not (Test-Path -LiteralPath $Dir)) { return [long]-1 }
    $v = Get-EffigiVolumeOf -Path (Join-Path $Dir 'x') -Volumes $Vols
    if ($v) { if ($v.IsReadOnly) { return [long]-1 }; return [long]$v.Free }
    try {
        $probe = Join-Path $Dir ('effigi-probe-' + $PID + '.tmp'); [IO.File]::WriteAllText($probe, 'x'); Remove-Item -LiteralPath $probe -Force
        return [long](New-Object IO.DriveInfo ([IO.Path]::GetPathRoot([IO.Path]::GetFullPath($Dir)))).AvailableFreeSpace
    } catch { return [long]-1 }
}

function Initialize-EfEwfJob {
    $o = [string]$script:Wj.OldImage; $n = [string]$script:Wj.NewImage
    $srcKind = ''; if ($o) { $srcKind = Get-EfSourceFormat $o }
    $dstIs = [bool]($n -and (Get-EfImageFormat $n) -in $script:EfEwf)
    if ($srcKind -notin $script:EfEwf -and -not $dstIs) { return }
    if ([string]$script:Wj.EwfBin) { Set-EffigiEwf ([string]$script:Wj.EwfBin) }
    $t = Get-EffigiEwfTools
    if (-not $t.Ok) { Exit-EfJob 'failed' ($script:EfNoEwf + ' Nothing was written.') }
    $script:Ewf.Tools = $t
    $script:Ewf.Work = Join-Path ([IO.Path]::GetTempPath()) ('effigi-ewf-job-' + $PID)
    New-Item -ItemType Directory -Force -Path $script:Ewf.Work | Out-Null
    foreach ($k in @('Acquire', 'Export', 'Verify', 'Info')) { Write-Log ('tool ' + [IO.Path]::GetFileName($t.$k) + ' ' + $t.$k + ' sha256 ' + (Get-FileHash -Algorithm SHA256 -LiteralPath $t.$k).Hash) }
    $vols = @(Get-EffigiVolumes -FakeJson ([string]$script:Wj.FakeVolumes))
    $root = [string]$script:Wj.CopiesRoot; if (-not $root) { $root = Get-EffigiCopiesRoot }

    if ($srcKind -in $script:EfEwf) {
        $o = [IO.Path]::GetFullPath($o)
        $script:St.Phase = 'Checking the E01'; Write-Status -Force
        if ([string]$script:Wj.OldIdentity -and [string]$script:Wj.OldIdentity -ne ('image:' + $o.ToLowerInvariant())) { Exit-EfJob 'failed' 'This is not the From image that was picked. Nothing was done.' }
        $info = Get-EffigiImageInfo $o
        if (-not $info.Ok) { Exit-EfJob 'failed' ('The From image cannot be read: ' + $info.Message + ' Nothing was done.') }
        $size = [long]$info.DiskSize
        $name = [IO.Path]::GetFileNameWithoutExtension($o) + '.effigi-unpacked.raw'
        $dirs = @(); foreach ($d in @((Split-Path -Parent $o), $(if ($n) { Split-Path -Parent ([IO.Path]::GetFullPath($n)) } else { '' }), $root)) { if ($d -and $dirs -notcontains $d) { $dirs += $d } }
        $mark = ([string]$size + ' ' + [string]$info.Ewf.Md5)
        $tmp = ''
        foreach ($d in $dirs) {
            $p = Join-Path $d $name
            if ((Test-Path -LiteralPath $p) -and (Test-Path -LiteralPath ($p + '.ok')) -and (Get-Item -LiteralPath $p).Length -eq $size -and ([IO.File]::ReadAllText($p + '.ok')).Trim() -eq $mark) { $tmp = $p; break }
        }
        if ($tmp) { Write-Log ('E01 ' + $o + ': the raw working file of an earlier run is used again, ' + $tmp) }
        else {
            foreach ($d in $dirs) { if (-not (Test-Path -LiteralPath $d)) { try { New-Item -ItemType Directory -Force -Path $d | Out-Null } catch { } }; if ((Get-EfFreeAt $d $vols) -ge ($size + 1MB)) { $tmp = Join-Path $d $name; break } }
            if (-not $tmp) { Exit-EfJob 'failed' ('Too little room. To read an E01, Effigi first unpacks it into a raw working file of ' + (Format-EfSize $size) + ', and there is no room for that beside the E01' + $(if ($n) { ', beside the result' } else { '' }) + ' or on the stick. Nothing was written.') }
            foreach ($x in @($tmp, ($tmp + '.ok'), ($tmp + '.info'))) { if (Test-Path -LiteralPath $x) { Remove-Item -LiteralPath $x -Force -ErrorAction SilentlyContinue } }
            $script:St.Phase = 'Unpacking the E01'; $script:St.Area = [IO.Path]::GetFileName($o); $script:St.Domain = $size; $script:St.Pct = 0; $script:St.Rescued = 0; Write-Status -Force
            $line = Get-EffigiEwfUnpackArgs $o $tmp
            Write-Log ('ewfexport ' + $line)
            $base = Join-Path $script:Ewf.Work 'ewf-unpack'
            $r = Wait-EfEwf (Start-EffigiEwf $t.Export $line $base) $base { param($pct) $script:St.Pct = [int][math]::Floor($pct); $script:St.Rescued = [long]($size * $pct / 100) }
            Write-Log ('  exit ' + $r.Code + ', MD5 of what was read ' + $r.Said.Md5 + $(if ($r.Failed) { ': ' + $r.Said.Why } else { '' }))
            if (Test-Path -LiteralPath ($tmp + '.info')) { Remove-Item -LiteralPath ($tmp + '.info') -Force -ErrorAction SilentlyContinue }
            if ($r.Stopped) { Remove-EfHalfFile $tmp; Exit-EfJob 'stopped' 'Stopped while unpacking the E01. The incomplete working file was deleted; nothing else was changed. Press Next to start again.' }
            if ($r.Failed -or -not (Test-Path -LiteralPath $tmp)) { Remove-EfHalfFile $tmp; Exit-EfJob 'failed' ('The E01 could not be unpacked: ' + $r.Said.Why + '. Nothing else was written.') }
            if ((Get-Item -LiteralPath $tmp).Length -ne $size) { Remove-EfHalfFile $tmp; Exit-EfJob 'failed' ('The E01 gave ' + (Get-Item -LiteralPath $tmp).Length + ' bytes, but says it holds a disk of ' + $size + '. It is not used. Nothing else was written.') }
            if ($info.Ewf.Md5 -and $r.Said.Md5 -ne [string]$info.Ewf.Md5) { Remove-EfHalfFile $tmp; Exit-EfJob 'failed' ('The E01 is damaged: what it holds gives MD5 ' + $r.Said.Md5 + ', but the MD5 stored inside it is ' + $info.Ewf.Md5 + '. It is not used. Nothing else was written.') }
            [IO.File]::WriteAllText(($tmp + '.ok'), $mark, (New-Object Text.ASCIIEncoding))
            Write-Log ('E01 unpacked into ' + $tmp + ': ' + $size + ' bytes' + $(if ($info.Ewf.Md5) { ', the MD5 stored inside the E01 matches (' + $info.Ewf.Md5 + ')' } else { ', the E01 stores no MD5 to check against' }))
        }
        $script:Ewf.Src = $o; $script:Ewf.SrcTemp = $tmp; $script:Ewf.SrcInfo = $info
        Set-EfJobValue 'OldImage' $tmp; Set-EfJobValue 'OldIdentity' ''
    }

    if ($dstIs) {
        $n = [IO.Path]::GetFullPath($n)
        if (@(Get-EffigiEwfSegments $n).Count) { Exit-EfJob 'failed' 'An E01 with this name is already there. Change the name. Nothing was written.' }
        $script:Ewf.Dst = $n; $script:Ewf.IsConvert = [bool][string]$script:Wj.OldImage
        $from = [string]$script:Wj.OldImage
        if ($from -and (Get-EfSourceFormat $from) -eq 'img') { $script:Ewf.PackFrom = [IO.Path]::GetFullPath($from) }   # a raw file is packed as it is
        else {
            $script:Ewf.DstTemp = Get-EffigiEwfWorkingPath $n; $script:Ewf.PackFrom = $script:Ewf.DstTemp
            Set-EfJobValue 'NewImage' $script:Ewf.DstTemp; Set-EfJobValue 'NewIdentity' ''
            Write-Log ('E01 result ' + $n + ': the copy goes into the raw working file ' + $script:Ewf.DstTemp + ' first, which is then packed')
        }
    }
}

function Get-EfEwfOpt {
    $w = $script:Wj.Ewf
    $o = @{ Compression = 'fast'; SegmentBytes = [long]2147483648; Case = ''; Evidence = ''; Examiner = ''; Description = ''; Notes = [string]$script:Wj.Notes }
    if ($w) {
        if ([string]$w.Compression -in @('none', 'fast', 'best')) { $o.Compression = [string]$w.Compression }
        try { if ([long]$w.SegmentBytes -ge 1MB) { $o.SegmentBytes = [long]$w.SegmentBytes } } catch { }
        foreach ($k in @('Case', 'Evidence', 'Examiner', 'Description')) { $o[$k] = [string]$w.$k }
    }
    return $o
}

function Remove-EfEwfTemps([string]$State) {
    # the unpacked working file of an E01 source: deleted once the job has a result; kept for Go on after a stop
    $e = $script:Ewf
    if ($e.SrcTemp -and $State -in @('done', 'failed')) { foreach ($x in @($e.SrcTemp, ($e.SrcTemp + '.ok'))) { if (Test-Path -LiteralPath $x) { Remove-EfHalfFile $x } } }
    if ($e.Work -and (Test-Path -LiteralPath $e.Work)) {
        if ($script:St.Folder -and (Test-Path -LiteralPath ([string]$script:St.Folder))) { foreach ($f in @(Get-ChildItem -LiteralPath $e.Work -File -ErrorAction SilentlyContinue)) { try { Copy-Item -LiteralPath $f.FullName -Destination (Join-Path ([string]$script:St.Folder) $f.Name) -Force } catch { } } }
        try { Remove-Item -LiteralPath $e.Work -Recurse -Force -ErrorAction SilentlyContinue } catch { }
    }
}

function Invoke-EfEwfPack([string]$Msg) {
    # the finished raw copy into the E01, then the E01 read back. @{ State; Message }
    $e = $script:Ewf; $t = $e.Tools; $dst = $e.Dst; $from = $e.PackFrom; $o = Get-EfEwfOpt
    $kind = Get-EfImageFormat $dst; $word = $(if ($kind -eq 'ex01') { 'Ex01' } else { 'E01' })
    if ($e.IsConvert -and $e.DstTemp) { $Msg = 'Converted into a raw working file and compared with the source.' }
    $work = [string]$script:St.Folder; if (-not $work -or -not (Test-Path -LiteralPath $work)) { $work = $e.Work }
    Close-EfImages
    if (-not (Test-Path -LiteralPath $from)) { return @{ State = 'failed'; Message = ('The raw copy to pack is not there: ' + $from + '.') } }
    $size = [long](Get-Item -LiteralPath $from).Length
    $sector = 512; if ($script:Ev.Old -and [int]$script:Ev.Old.SectorSize -gt 0) { $sector = [int]$script:Ev.Old.SectorSize } elseif ($e.SrcInfo -and [int]$e.SrcInfo.SectorSize -gt 0) { $sector = [int]$e.SrcInfo.SectorSize }
    $steps = @($script:St.Steps)
    $clean = { foreach ($s in @(Get-EffigiEwfSegments $dst)) { Remove-EfHalfFile $s } }
    $drop = { if ($e.IsConvert -and $e.DstTemp -and (Test-Path -LiteralPath $e.DstTemp)) { Remove-EfHalfFile $e.DstTemp } }
    $again = $(if ($e.IsConvert) { 'Press Next to start again.' } else { 'The raw working copy is kept (' + $e.DstTemp + '): pick the same From disk and the same file name again and press Next, and Effigi packs it without copying the disk again.' })
    $dir = Split-Path -Parent $dst; if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }

    $script:St.Phase = ('Packing into ' + $word); $script:St.Area = [IO.Path]::GetFileName($dst); $script:St.Domain = $size; $script:St.Pct = 0; $script:St.Rescued = 0; Write-Status -Force
    $line = Get-EffigiEwfPackArgs -From $from -To $dst -Opt $o -SectorSize $sector
    Write-Log ('ewfacquire ' + $line)
    $base = Join-Path $work 'ewf-pack'
    $r = Wait-EfEwf (Start-EffigiEwf $t.Acquire $line $base) $base { param($pct) $script:St.Pct = [int][math]::Floor($pct); $script:St.Rescued = [long]($size * $pct / 100) }
    Write-Log ('  exit ' + $r.Code + ', MD5 ' + $r.Said.Md5 + ', SHA-256 ' + $r.Said.Sha256 + $(if ($r.Failed) { ': ' + $r.Said.Why } else { '' }))
    if ($r.Stopped) { & $clean; & $drop; return @{ State = 'stopped'; Message = ('Stopped while packing. The incomplete ' + $word + ' was deleted. ' + $again) } }
    if ($r.Failed -or -not $r.Said.Sha256) { & $clean; & $drop; return @{ State = 'failed'; Message = ('The ' + $word + ' could not be made: ' + $r.Said.Why + '. The incomplete file was deleted. ' + $again) } }
    $files = @(Get-EffigiEwfSegments $dst)
    if (-not $files.Count) { & $drop; return @{ State = 'failed'; Message = ('ewfacquire said it was done, but no ' + $word + ' file is there. ' + $again) } }
    $first = $files[0]
    $steps += @{ Step = ('Packed into ' + $word); Ok = $true; Message = ($files.Count.ToString() + ' file(s), compression ' + $o.Compression) }

    # ---- read back: every block against its own checksum, the MD5 stored inside, and the SHA-256 of what went in
    $script:St.Phase = ('Checking the ' + $word); $script:St.Pct = 0; $script:St.Rescued = 0; Write-Status -Force
    $vl = Get-EffigiEwfVerifyArgs $first
    Write-Log ('ewfverify ' + $vl)
    $base = Join-Path $work 'ewf-verify'
    $v = Wait-EfEwf (Start-EffigiEwf $t.Verify $vl $base) $base { param($pct) $script:St.Pct = [int][math]::Floor($pct); $script:St.Rescued = [long]($size * $pct / 100) }
    Write-Log ('  exit ' + $v.Code + ', SHA-256 of what the ' + $word + ' holds ' + $v.Said.Sha256 + $(if ($v.Failed) { ': ' + $v.Said.Why } else { '' }))
    if ($v.Stopped) { & $clean; & $drop; return @{ State = 'stopped'; Message = ('Stopped while checking. The ' + $word + ' was not proved, so it was deleted. ' + $again) } }
    $bad = ''
    if ($v.Failed) { $bad = ('reading it back failed: ' + $v.Said.Why) }
    elseif ($v.Said.Sha256 -ne $r.Said.Sha256) { $bad = ('it holds SHA-256 ' + $v.Said.Sha256 + ', but ' + $r.Said.Sha256 + ' went in') }
    elseif ($script:Ev.Hashes -and $script:Ev.Hashes.Ok -and ([string]$script:Ev.Hashes.Sha256).ToLowerInvariant() -ne $v.Said.Sha256) { $bad = ('it holds SHA-256 ' + $v.Said.Sha256 + ', but the copy''s own hash is ' + $script:Ev.Hashes.Sha256) }
    if ($bad) {
        $script:St.Steps = @($steps + @(@{ Step = ('Checked the ' + $word); Ok = $false; Message = $bad }))
        return @{ State = 'failed'; Message = ('The ' + $word + ' is not right: ' + $bad + '. Do not use it. It was kept at ' + $first + ' for a check' + $(if ($e.DstTemp) { ', and the raw working copy at ' + $e.DstTemp } else { '' }) + '.') }
    }
    $info = Get-EffigiEwfInfo $first
    $bytes = [long]0; foreach ($f in $files) { $bytes += [long](Get-Item -LiteralPath $f).Length }
    $steps += @{ Step = ('Checked the ' + $word); Ok = $true; Message = ('read back whole: SHA-256 ' + $v.Said.Sha256 + ' is what went in; MD5 stored inside ' + $info.Md5) }
    if ($e.DstTemp -and (Test-Path -LiteralPath $e.DstTemp)) {
        Remove-EfHalfFile $e.DstTemp
        foreach ($x in @(($e.DstTemp + '.effigi-report.txt'))) { if (Test-Path -LiteralPath $x) { Remove-Item -LiteralPath $x -Force -ErrorAction SilentlyContinue } }
        $steps += @{ Step = 'Raw working copy'; Ok = (-not (Test-Path -LiteralPath $e.DstTemp)); Message = $(if (Test-Path -LiteralPath $e.DstTemp) { 'could NOT be deleted: ' + $e.DstTemp } else { 'deleted' }) }
    }
    $rep = @{ First = $first; Files = $files; Bytes = $bytes; Kind = $kind; Info = $info; Compression = $o.Compression; SegmentBytes = $o.SegmentBytes
              Md5 = $r.Said.Md5; Sha256 = $v.Said.Sha256; From = $(if ($e.Src) { $e.Src } elseif ($script:Ev.Old -and -not $script:Ev.OldImage) { 'disk ' + $script:Ev.Old.Number + ' ' + $script:Ev.Old.Model + ' ' + $script:Ev.Old.Serial + ', by way of a raw working copy' } else { [string]$script:Wj.OldImage })
              Verified = ('read back whole by ewfverify: every block passed its checksum, the MD5 stored inside matches, and the SHA-256 equals that of the data that went in' + $(if ($script:Ev.Hashes -and $script:Ev.Hashes.Ok) { ' and the hash of the copy above' } else { '' }) + '.')
              ToolLines = @((Get-EfEwfToolLine $t.Acquire), (Get-EfEwfToolLine $t.Verify)) }
    $script:Ev.Ewf = $rep; $script:Ev.NewImage = $first; $script:St.Image = $first
    try {
        $txt = New-EffigiEwfReportText -R $rep -Started ([string]$script:Ev.Started) -Ended (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        $enc = New-Object Text.ASCIIEncoding
        [IO.File]::WriteAllText(($first + '.effigi-e01.txt'), $txt, $enc)
        if ($work) { [IO.File]::WriteAllText((Join-Path $work 'effigi-e01-report.txt'), $txt, $enc) }
        $script:St.E01Report = ($first + '.effigi-e01.txt')
        Write-Log ('E01 report: ' + $first + '.effigi-e01.txt')
    } catch { Write-Log ('E01 report NOT written: ' + $_.Exception.Message) }
    $script:St.Steps = @($steps); $script:St.Pct = 100; $script:St.Rescued = $size
    $m = ($(if ($Msg) { $Msg.TrimEnd() + ' ' } else { '' }) + 'Packed into ' + $word + ' (' + $files.Count + ' file(s), ' + (Format-EfSize ([double]$bytes)) + ') and read back: it holds the same disk. MD5 inside the file: ' + $info.Md5 + '. The SHA-256 is in the report beside it.')
    if ($kind -eq 'ex01') { $m += ' Ex01 writing is experimental.' }
    return @{ State = 'done'; Message = $m }
}

# ---------------------------------------------------------------------------
# Compressed raw: gzip / xz / zstd (2540B step 3; 2541A, 2542A; 9 Dec 2026). A compressed From image is unpacked into a
# raw working file after the room check (beside it, beside the result, or on the stick), checked against its own
# checksums and its stated size, used, and deleted when the job has ended. A .zst result: the job runs into a raw
# working file as for any .img, which is then packed (zstd), read back whole and checked; then the raw file is deleted.
# Job fields: Pack = @{ Level = fast|normal|best }, PackBin = the folder of zstd.exe and xz.exe (else the stick's).
# ---------------------------------------------------------------------------
$script:Pk = @{ Src = ''; SrcTemp = ''; SrcInfo = $null; SrcSha = ''; Dst = ''; DstTemp = ''; PackFrom = ''; IsConvert = $false; Done = $false; Tools = $null; Work = '' }

function Get-EfPackWork {
    if (-not $script:Pk.Work) {
        $script:Pk.Work = Join-Path ([IO.Path]::GetTempPath()) ('effigi-pack-job-' + $PID)
        New-Item -ItemType Directory -Force -Path $script:Pk.Work | Out-Null
    }
    return $script:Pk.Work
}

function Get-EfPackLevel {
    $l = 'normal'; try { if ($script:Wj.Pack -and [string]$script:Wj.Pack.Level -in @('fast', 'normal', 'best')) { $l = [string]$script:Wj.Pack.Level } } catch { }
    return $l
}

function Wait-EfPack($Proc, [string]$Base, [scriptblock]$OnTick) {
    # polls zstd until it ends or Stop is asked (then kills it). @{ Stopped; Code; Text }
    $stopped = $false
    while (-not $Proc.HasExited) {
        Start-Sleep -Milliseconds 400
        & $OnTick (Read-EffigiPackPct $Base); Write-Status
        if (Test-StopAsked) { try { Stop-Process -Id $Proc.Id -Force } catch { }; $stopped = $true; break }
    }
    try { $Proc.WaitForExit() } catch { }
    $code = $null; try { $code = $Proc.ExitCode } catch { }
    $txt = ''; foreach ($x in @(($Base + '.err.txt'), ($Base + '.out.txt'))) { try { $txt += [IO.File]::ReadAllText($x) + "`n" } catch { } }
    $why = ((@(($txt -replace "`r", "`n") -split "`n") | Where-Object { $_ -match '\S' -and $_ -notmatch '==>|^\s*Read:|^\*\*\*|%\s+\(' }) | Select-Object -Last 2) -join ' / '
    return @{ Stopped = $stopped; Code = $code; Text = $txt; Why = $why.Trim() }
}

function Initialize-EfPackSource {
    # a gzip / xz / zstd image as the From image: unpacked into a raw working file; the job then runs on that file
    $o = [string]$script:Wj.OldImage; $n = [string]$script:Wj.NewImage
    if (-not $o) { return }
    $kind = Get-EfSourceFormat $o
    if ($kind -notin $script:EfPacked) { return }
    if ([string]$script:Wj.PackBin) { Set-EffigiPack ([string]$script:Wj.PackBin) }
    $word = @{ gz = 'gzip'; xz = 'xz'; zst = 'zstd' }[$kind]
    $o = [IO.Path]::GetFullPath($o)
    $vols = @(Get-EffigiVolumes -FakeJson ([string]$script:Wj.FakeVolumes))
    $root = [string]$script:Wj.CopiesRoot; if (-not $root) { $root = Get-EffigiCopiesRoot }
    $script:St.Phase = ('Checking the ' + $word + ' file'); Write-Status -Force
    if ([string]$script:Wj.OldIdentity -and [string]$script:Wj.OldIdentity -ne ('image:' + $o.ToLowerInvariant())) { Exit-EfJob 'failed' 'This is not the From image that was picked. Nothing was done.' }
    $info = Get-EffigiImageInfo $o
    if (-not $info.Ok) { Exit-EfJob 'failed' ('The From image cannot be read: ' + $info.Message + ' Nothing was done.') }
    $size = [long]$info.DiskSize
    $fi = Get-Item -LiteralPath $o
    $mark = ([string]$size + ' ' + [string]$fi.Length + ' ' + [string]$fi.LastWriteTimeUtc.Ticks)
    $dirs = @(); foreach ($d in @((Split-Path -Parent $o), $(if ($n) { Split-Path -Parent ([IO.Path]::GetFullPath($n)) } else { '' }), $root)) { if ($d -and $dirs -notcontains $d) { $dirs += $d } }
    $tmp = ''
    foreach ($d in $dirs) {
        $p = Get-EffigiPackUnpackedPath $o $d
        if ((Test-Path -LiteralPath $p) -and (Test-Path -LiteralPath ($p + '.ok')) -and (Get-Item -LiteralPath $p).Length -eq $size -and ([IO.File]::ReadAllText($p + '.ok')).Trim() -eq $mark) { $tmp = $p; break }
    }
    if ($tmp) { Write-Log ($word + ' ' + $o + ': the raw working file of an earlier run is used again, ' + $tmp) }
    else {
        # the room check comes first (2542A): the whole disk, as a raw file, plus a little
        foreach ($d in $dirs) { if (-not (Test-Path -LiteralPath $d)) { try { New-Item -ItemType Directory -Force -Path $d | Out-Null } catch { } }; if ((Get-EfFreeAt $d $vols) -ge ($size + 1MB)) { $tmp = Get-EffigiPackUnpackedPath $o $d; break } }
        if (-not $tmp) { Exit-EfJob 'failed' ('Too little room. To read a ' + $word + ' image, Effigi first unpacks it into a raw working file of ' + (Format-EfSize $size) + ', and there is no room for that beside the ' + $word + ' file' + $(if ($n) { ', beside the result' } else { '' }) + ' or on the stick. Nothing was written.') }
        foreach ($x in @($tmp, ($tmp + '.ok'))) { if (Test-Path -LiteralPath $x) { Remove-Item -LiteralPath $x -Force -ErrorAction SilentlyContinue } }
        $script:St.Phase = ('Unpacking the ' + $word + ' file'); $script:St.Area = [IO.Path]::GetFileName($o); $script:St.Domain = $size; $script:St.Pct = 0; $script:St.Rescued = 0; Write-Status -Force
        Write-Log ('unpacking ' + $o + ' (' + $word + ') into ' + $tmp)
        $r = Invoke-EffigiUnpack -From $o -Kind $kind -To $tmp -OnProgress { param($d) $script:St.Rescued = $d; $script:St.Pct = [int][math]::Min(100, [math]::Floor(100.0 * $d / [math]::Max(1, $size))); Write-Status } -ShouldStop { Test-StopAsked }
        Write-Log ('  ok ' + $r.Ok + ', ' + $r.Bytes + ' bytes, SHA-256 ' + $r.Sha256 + $(if ($r.Message) { ': ' + $r.Message } else { '' }))
        if ($r.Stopped) { Remove-EfHalfFile $tmp; Exit-EfJob 'stopped' ('Stopped while unpacking the ' + $word + ' file. The incomplete working file was deleted; nothing else was changed. Press Next to start again.') }
        if (-not $r.Ok) { Remove-EfHalfFile $tmp; Exit-EfJob 'failed' ('The ' + $word + ' file could not be unpacked: ' + $r.Message + '. Nothing else was written.') }
        if ([long]$r.Bytes -ne $size -or (Get-Item -LiteralPath $tmp).Length -ne $size) { Remove-EfHalfFile $tmp; Exit-EfJob 'failed' ('The ' + $word + ' file holds ' + $r.Bytes + ' bytes, but its size was read as ' + $size + '. It is not used. Nothing else was written.') }
        [IO.File]::WriteAllText(($tmp + '.ok'), $mark, (New-Object Text.ASCIIEncoding))
        $script:Pk.SrcSha = [string]$r.Sha256
        Write-Log ($word + ' unpacked into ' + $tmp + ': ' + $size + ' bytes, its own checksums passed, SHA-256 of the disk inside ' + $r.Sha256)
    }
    $script:Pk.Src = $o; $script:Pk.SrcTemp = $tmp; $script:Pk.SrcInfo = $info
    Set-EfJobValue 'OldImage' $tmp; Set-EfJobValue 'OldIdentity' ''
}

function Initialize-EfCzSource {
    # a Clonezilla image folder as the From image (2543A): the disk is rebuilt as a raw working file (after the room
    # check; every checksum in the partclone images is checked); the job then runs on that file
    $o = [string]$script:Wj.OldImage; $n = [string]$script:Wj.NewImage
    if (-not $o) { return }
    if ((Get-EfSourceFormat $o) -ne 'clonezilla') { return }
    if ([string]$script:Wj.PackBin) { Set-EffigiPack ([string]$script:Wj.PackBin) }
    $o = ([IO.Path]::GetFullPath($o)).TrimEnd('\')
    $vols = @(Get-EffigiVolumes -FakeJson ([string]$script:Wj.FakeVolumes))
    $root = [string]$script:Wj.CopiesRoot; if (-not $root) { $root = Get-EffigiCopiesRoot }
    $script:St.Phase = 'Checking the Clonezilla image'; Write-Status -Force
    if ([string]$script:Wj.OldIdentity -and [string]$script:Wj.OldIdentity -ne ('image:' + $o.ToLowerInvariant())) { Exit-EfJob 'failed' 'This is not the From image that was picked. Nothing was done.' }
    $info = Get-EffigiCzInfo $o
    if (-not $info.Ok) { Exit-EfJob 'failed' ('The From image cannot be read: ' + $info.Message + ' Nothing was done.') }
    $size = [long]$info.DiskSize
    $mark = Get-EffigiCzMark $info
    $need = Get-EffigiCzNeed $info
    # never inside the image folder itself: beside it, beside the result, or on the stick
    $dirs = @(); foreach ($d in @((Split-Path -Parent $o), $(if ($n) { Split-Path -Parent ([IO.Path]::GetFullPath($n)) } else { '' }), $root)) { if ($d -and $dirs -notcontains $d) { $dirs += $d } }
    $tmp = ''
    foreach ($d in $dirs) {
        $p = Get-EffigiCzUnpackedPath $o $d
        if ((Test-Path -LiteralPath $p) -and (Test-Path -LiteralPath ($p + '.ok')) -and (Get-Item -LiteralPath $p).Length -eq $size -and ([IO.File]::ReadAllText($p + '.ok')).Trim() -eq $mark) { $tmp = $p; break }
    }
    if ($tmp) { Write-Log ('Clonezilla ' + $o + ': the raw working file of an earlier run is used again, ' + $tmp) }
    else {
        foreach ($d in $dirs) { if (-not (Test-Path -LiteralPath $d)) { try { New-Item -ItemType Directory -Force -Path $d | Out-Null } catch { } }; if ((Get-EfFreeAt $d $vols) -ge $need) { $tmp = Get-EffigiCzUnpackedPath $o $d; break } }
        if (-not $tmp) { Exit-EfJob 'failed' ('Too little room. To read a Clonezilla image, Effigi first rebuilds the disk as a raw working file of ' + (Format-EfSize $size) + $(if ($info.JoinNeed) { ' (and joins the biggest packed partition, ' + (Format-EfSize ([double]$info.JoinNeed)) + ', for a moment)' } else { '' }) + ', and there is no room for that beside the image folder' + $(if ($n) { ', beside the result' } else { '' }) + ' or on the stick. Nothing was written.') }
        foreach ($x in @($tmp, ($tmp + '.ok'))) { if (Test-Path -LiteralPath $x) { Remove-Item -LiteralPath $x -Force -ErrorAction SilentlyContinue } }
        $script:St.Phase = 'Rebuilding the disk from the Clonezilla image'; $script:St.Area = [IO.Path]::GetFileName($o); $script:St.Domain = $size; $script:St.Pct = 0; $script:St.Rescued = 0; Write-Status -Force
        Write-Log ('rebuilding ' + $o + ' (Clonezilla, experimental) into ' + $tmp)
        $r = Invoke-EffigiCzBuild -Dir $o -To $tmp -JoinDir (Split-Path -Parent $tmp) -OnProgress { param($d) $script:St.Rescued = $d; $script:St.Pct = [int][math]::Min(100, [math]::Floor(100.0 * $d / [math]::Max(1, $size))); Write-Status } -ShouldStop { Test-StopAsked }
        foreach ($l in @($r.Lines)) { Write-Log $l }
        Write-Log ('  ok ' + $r.Ok + ', ' + $r.Bytes + ' bytes' + $(if ($r.Message) { ': ' + $r.Message } else { '' }))
        if ($r.Stopped) { Remove-EfHalfFile $tmp; Exit-EfJob 'stopped' 'Stopped while rebuilding the disk from the Clonezilla image. The incomplete working file was deleted; nothing else was changed. Press Next to start again.' }
        if (-not $r.Ok) { Remove-EfHalfFile $tmp; Exit-EfJob 'failed' ('The Clonezilla image could not be read: ' + $r.Message + ' Nothing else was written.') }
        if ((Get-Item -LiteralPath $tmp).Length -ne $size) { Remove-EfHalfFile $tmp; Exit-EfJob 'failed' ('The rebuilt disk is ' + (Get-Item -LiteralPath $tmp).Length + ' bytes, but ' + $size + ' were expected. It is not used. Nothing else was written.') }
        [IO.File]::WriteAllText(($tmp + '.ok'), $mark, (New-Object Text.ASCIIEncoding))
        Write-Log ('Clonezilla image rebuilt as ' + $tmp + ': ' + $size + ' bytes, every checksum in the partclone images passed (experimental support: no real Clonezilla image has been read by Effigi yet)')
    }
    $script:Pk.Src = $o; $script:Pk.SrcTemp = $tmp; $script:Pk.SrcInfo = $info
    Set-EfJobValue 'OldImage' $tmp; Set-EfJobValue 'OldIdentity' ''
}

# ---------------------------------------------------------------------------
# Macrium Reflect X (2544A, experimental support). A .mrimgx as the From image is made into a VHDX by Macrium's own
# img_to_vhdx.exe (after the room check), in a folder of its own beside the image / beside the result / on the stick;
# the job then runs on that VHDX like on any VHDX (attached read-only, copied whole) and the folder is deleted when the
# job has ended (done or failed; kept after a stop, so Go on does not convert again). Job fields: MrBin = the folder of
# img_to_vhdx.exe (else the stick's); MrFakeVhdx = a TEST hook: this VHDX is copied instead of running the converter.
# ---------------------------------------------------------------------------
$script:Mr = @{ Src = ''; Dir = ''; Vhdx = ''; Work = '' }

function Wait-EfMr($Proc, [string]$Base, [scriptblock]$OnTick) {
    # polls the converter until it ends or Stop is asked (then kills it). @{ Stopped; Code; Text; Why }
    $stopped = $false
    while (-not $Proc.HasExited) {
        Start-Sleep -Milliseconds 400
        & $OnTick (Read-EffigiMrPct $Base); Write-Status
        if (Test-StopAsked) { try { Stop-Process -Id $Proc.Id -Force } catch { }; $stopped = $true; break }
    }
    try { $Proc.WaitForExit() } catch { }
    $code = $null; try { $code = $Proc.ExitCode } catch { }
    $txt = ''; foreach ($x in @(($Base + '.err.txt'), ($Base + '.out.txt'))) { try { $txt += [IO.File]::ReadAllText($x) + "`n" } catch { } }
    return @{ Stopped = $stopped; Code = $code; Text = $txt; Why = (Get-EfMrWhy $txt) }
}

function Remove-EfMrDir([string]$Dir) {
    for ($i = 0; $i -lt 10 -and $Dir -and (Test-Path -LiteralPath $Dir); $i++) { try { Remove-Item -LiteralPath $Dir -Recurse -Force -ErrorAction Stop } catch { Start-Sleep -Milliseconds 400 } }
    if ($Dir) { Write-Log ('Macrium working folder ' + $Dir + $(if (Test-Path -LiteralPath $Dir) { ' could NOT be deleted' } else { ' deleted' })) }
}

function Initialize-EfMrSource {
    $o = [string]$script:Wj.OldImage; $n = [string]$script:Wj.NewImage
    if (-not $o) { return }
    if ((Get-EfSourceFormat $o) -ne 'mrimgx') { return }
    if ([string]$script:Wj.MrBin) { Set-EffigiMr ([string]$script:Wj.MrBin) }
    $o = [IO.Path]::GetFullPath($o)
    $vols = @(Get-EffigiVolumes -FakeJson ([string]$script:Wj.FakeVolumes))
    $root = [string]$script:Wj.CopiesRoot; if (-not $root) { $root = Get-EffigiCopiesRoot }
    $script:St.Phase = 'Checking the Macrium image'; Write-Status -Force
    if ([string]$script:Wj.OldIdentity -and [string]$script:Wj.OldIdentity -ne ('image:' + $o.ToLowerInvariant())) { Exit-EfJob 'failed' 'This is not the From image that was picked. Nothing was done.' }
    $info = Get-EffigiImageInfo $o
    if (-not $info.Ok) { Exit-EfJob 'failed' ('The From image cannot be read: ' + $info.Message + ' Nothing was done.') }
    $mi = $info.Mr; $size = [long]$info.DiskSize
    $fake = [string]$script:Wj.MrFakeVhdx
    $exe = Get-EffigiMrTool
    if (-not $fake) {
        if (-not $exe) { Exit-EfJob 'failed' ($script:EfNoMr + ' Nothing was written.') }
        if (-not (Test-EfIsAdmin)) { Exit-EfJob 'failed' 'Macrium''s converter has to attach a virtual disk, and that needs administrator rights. Run Effigi as an administrator (IanitorPE always is). Nothing was written.' }
        Write-Log ('tool img_to_vhdx.exe ' + $exe + ' sha256 ' + (Get-FileHash -Algorithm SHA256 -LiteralPath $exe).Hash)
    }
    $need = Get-EffigiMrNeed $mi
    Write-Log ('Macrium Reflect X image ' + $o + ': ' + $mi.Version + ', ' + $mi.BackupType + ', disk ' + $mi.DiskNumber + ' of ' + $size + ' bytes, ' + @($mi.Files).Count + ' file(s); the VHDX needs about ' + $need + ' bytes (experimental support)')
    $mark = Get-EffigiMrMark $mi $o
    $leaf = [IO.Path]::GetFileName($o)
    $vname = $(if ($leaf -match '(?i)\.mrimgx$') { $leaf.Substring(0, $leaf.Length - 7) } else { $leaf }) + '.vhdx'
    $dirs = @(); foreach ($d in @((Split-Path -Parent $o), $(if ($n) { Split-Path -Parent ([IO.Path]::GetFullPath($n)) } else { '' }), $root)) { if ($d -and $dirs -notcontains $d) { $dirs += $d } }
    $dir = ''; $vhdx = ''
    foreach ($d in $dirs) {
        $wd = Get-EffigiMrWorkDir $o $d; $p = Join-Path $wd $vname
        if ((Test-Path -LiteralPath $p) -and (Test-Path -LiteralPath ($wd + '\.ok')) -and ([IO.File]::ReadAllText($wd + '\.ok')).Trim() -eq $mark) { $dir = $wd; $vhdx = $p; break }
    }
    if ($vhdx) { Write-Log ('Macrium ' + $o + ': the VHDX of an earlier run is used again, ' + $vhdx) }
    else {
        foreach ($d in $dirs) { if (-not (Test-Path -LiteralPath $d)) { try { New-Item -ItemType Directory -Force -Path $d | Out-Null } catch { } }; if ((Get-EfFreeAt $d $vols) -ge $need) { $dir = Get-EffigiMrWorkDir $o $d; break } }
        if (-not $dir) { Exit-EfJob 'failed' ('Too little room. To read a Macrium image, Effigi first makes a VHDX file of it, which takes about ' + (Format-EfSize $need) + ' for this image (an estimate: the VHDX only takes what is written, up to the whole disk of ' + (Format-EfSize $size) + '), and there is no room for that beside the image' + $(if ($n) { ', beside the result' } else { '' }) + ' or on the stick. Nothing was written.') }
        if (Test-Path -LiteralPath $dir) { Remove-EfMrDir $dir }
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        $script:Mr.Dir = $dir
        $script:St.Phase = 'Making a VHDX of the Macrium image'; $script:St.Area = $leaf; $script:St.Domain = $size; $script:St.Pct = 0; $script:St.Rescued = 0; Write-Status -Force
        if ($fake) {
            Write-Log ('Macrium (test hook): copying ' + $fake + ' as the VHDX instead of running the converter')
            Copy-Item -LiteralPath $fake -Destination (Join-Path $dir $vname) -Force
        } else {
            $script:Mr.Work = Join-Path ([IO.Path]::GetTempPath()) ('effigi-mr-job-' + $PID); New-Item -ItemType Directory -Force -Path $script:Mr.Work | Out-Null
            $line = Get-EffigiMrArgs -Image $o -OutDir $dir -Disk ([int]$mi.DiskNumber)
            Write-Log ('img_to_vhdx.exe ' + $line + '  (Macrium Reflect X ' + $mi.Version + ', ' + $mi.BackupType + ', experimental support)')
            $base = Join-Path $script:Mr.Work 'img_to_vhdx'
            $r = Wait-EfMr (Start-EffigiMr $exe $line $base) $base { param($pct) $script:St.Pct = [int][math]::Floor($pct); $script:St.Rescued = [long]($size * $pct / 100) }
            Write-Log ('  exit ' + $r.Code + $(if ($r.Code -ne 0) { ': ' + $r.Why } else { '' }))
            if ($r.Stopped) { Remove-EfMrDir $dir; Exit-EfJob 'stopped' 'Stopped while making a VHDX of the Macrium image. The incomplete VHDX was deleted; nothing else was changed. Press Next to start again.' }
            if ($r.Code -ne 0 -or $r.Text -notmatch 'Restore successful') { Remove-EfMrDir $dir; Exit-EfJob 'failed' ('The Macrium image could not be turned into a VHDX: ' + $r.Why + '. The incomplete VHDX was deleted. Nothing else was written.') }
            # the converter names its file after the image; one that does not end in .mrimgx keeps its name: make it .vhdx
            $made = @(Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne '.ok' })
            if ($made.Count -ne 1) { Remove-EfMrDir $dir; Exit-EfJob 'failed' ('The converter said it was done, but its folder holds ' + $made.Count + ' files instead of one VHDX. Nothing else was written.') }
            if ($made[0].Name -ne $vname) { Rename-Item -LiteralPath $made[0].FullName -NewName $vname }
        }
        $vhdx = Join-Path $dir $vname
        if (-not (Test-Path -LiteralPath $vhdx)) { Remove-EfMrDir $dir; Exit-EfJob 'failed' 'The VHDX of the Macrium image is not there. Nothing else was written.' }
        $vi = Get-EffigiImageInfo $vhdx
        if (-not $vi.Ok -or [long]$vi.DiskSize -ne $size) { Remove-EfMrDir $dir; Exit-EfJob 'failed' ('The VHDX made of the Macrium image holds a disk of ' + $vi.DiskSize + ' bytes' + $(if ($vi.Message) { ' (' + $vi.Message + ')' } else { '' }) + ', but the image says ' + $size + '. It is not used. Nothing else was written.') }
        [IO.File]::WriteAllText(($dir + '\.ok'), $mark, (New-Object Text.ASCIIEncoding))
        Write-Log ('Macrium image made into ' + $vhdx + ': a disk of ' + $size + ' bytes, the file takes ' + (Get-Item -LiteralPath $vhdx).Length + ' bytes (experimental support: the converter reports no checksum, so the VHDX is not proved against the image)')
    }
    $script:Mr.Src = $o; $script:Mr.Dir = $dir; $script:Mr.Vhdx = $vhdx
    Set-EfJobValue 'OldImage' $vhdx; Set-EfJobValue 'OldIdentity' ''
}

function Remove-EfMrTemps([string]$State) {
    # the VHDX folder of a Macrium source: deleted once the job has a result (after the VHDX is detached); kept after a stop
    $e = $script:Mr
    if ($e.Dir -and $State -in @('done', 'failed')) { Remove-EfMrDir $e.Dir }
    if ($e.Work -and (Test-Path -LiteralPath $e.Work)) {
        if ($script:St.Folder -and (Test-Path -LiteralPath ([string]$script:St.Folder))) { foreach ($f in @(Get-ChildItem -LiteralPath $e.Work -File -Filter '*.out.txt' -ErrorAction SilentlyContinue)) { try { Copy-Item -LiteralPath $f.FullName -Destination (Join-Path ([string]$script:St.Folder) 'img_to_vhdx-output.txt') -Force } catch { } } }
        try { Remove-Item -LiteralPath $e.Work -Recurse -Force -ErrorAction SilentlyContinue } catch { }
    }
}

function Initialize-EfPackDest {
    # a .zst result: the copy goes into a raw working file first (a raw source file is packed as it is)
    $n = [string]$script:Wj.NewImage
    if (-not $n -or (Get-EfImageFormat $n) -notin $script:EfPackedTo) { return }
    if ([string]$script:Wj.PackBin) { Set-EffigiPack ([string]$script:Wj.PackBin) }
    $t = Get-EffigiPackTools
    if (-not $t.Zstd) { Exit-EfJob 'failed' ($script:EfNoZstd + ' Nothing was written.') }
    $script:Pk.Tools = $t
    Write-Log ('tool zstd.exe ' + $t.Zstd + ' sha256 ' + (Get-FileHash -Algorithm SHA256 -LiteralPath $t.Zstd).Hash)
    $n = [IO.Path]::GetFullPath($n)
    if (Test-Path -LiteralPath $n) { Exit-EfJob 'failed' 'A file with this name is already there. Change the name. Nothing was written.' }
    $script:Pk.Dst = $n; $script:Pk.IsConvert = [bool][string]$script:Wj.OldImage
    $from = [string]$script:Wj.OldImage
    if ($from -and (Get-EfSourceFormat $from) -eq 'img') { $script:Pk.PackFrom = [IO.Path]::GetFullPath($from) }   # a raw file is packed as it is
    else {
        $script:Pk.DstTemp = Get-EffigiPackWorkingPath $n; $script:Pk.PackFrom = $script:Pk.DstTemp
        Set-EfJobValue 'NewImage' $script:Pk.DstTemp; Set-EfJobValue 'NewIdentity' ''
        Write-Log ('zstd result ' + $n + ': the copy goes into the raw working file ' + $script:Pk.DstTemp + ' first, which is then packed')
    }
}

function Remove-EfPackTemps([string]$State) {
    # the unpacked working file of a compressed source: deleted once the job has a result; kept for Go on after a stop
    $e = $script:Pk
    if ($e.SrcTemp -and $State -in @('done', 'failed')) { foreach ($x in @($e.SrcTemp, ($e.SrcTemp + '.ok'))) { if (Test-Path -LiteralPath $x) { Remove-EfHalfFile $x } } }
    if ($e.Work -and (Test-Path -LiteralPath $e.Work)) {
        if ($script:St.Folder -and (Test-Path -LiteralPath ([string]$script:St.Folder))) { foreach ($f in @(Get-ChildItem -LiteralPath $e.Work -File -ErrorAction SilentlyContinue)) { try { Copy-Item -LiteralPath $f.FullName -Destination (Join-Path ([string]$script:St.Folder) $f.Name) -Force } catch { } } }
        try { Remove-Item -LiteralPath $e.Work -Recurse -Force -ErrorAction SilentlyContinue } catch { }
    }
}

function Invoke-EfZstPack([string]$Msg) {
    # the finished raw copy into the .zst, then the .zst read back whole. @{ State; Message }
    $e = $script:Pk; $t = $e.Tools; $dst = $e.Dst; $from = $e.PackFrom; $level = Get-EfPackLevel
    if ($e.IsConvert -and $e.DstTemp) { $Msg = 'Converted into a raw working file and compared with the source.' }
    $work = Get-EfPackWork
    Close-EfImages
    if (-not (Test-Path -LiteralPath $from)) { return @{ State = 'failed'; Message = ('The raw copy to pack is not there: ' + $from + '.') } }
    $size = [long](Get-Item -LiteralPath $from).Length
    $steps = @($script:St.Steps)
    $clean = { if (Test-Path -LiteralPath $dst) { Remove-EfHalfFile $dst } }
    $drop = { if ($e.IsConvert -and $e.DstTemp -and (Test-Path -LiteralPath $e.DstTemp)) { Remove-EfHalfFile $e.DstTemp } }
    $again = $(if ($e.IsConvert) { 'Press Next to start again.' } else { 'The raw working copy is kept (' + $e.DstTemp + '): pick the same From disk and the same file name again and press Next, and Effigi packs it without copying the disk again.' })
    $dir = Split-Path -Parent $dst; if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $prog = { param($d) $script:St.Rescued = $d; $script:St.Pct = [int][math]::Min(100, [math]::Floor(100.0 * $d / [math]::Max(1, $size))); Write-Status }

    # ---- pack
    $script:St.Phase = 'Packing into zstd'; $script:St.Area = [IO.Path]::GetFileName($dst); $script:St.Domain = $size; $script:St.Pct = 0; $script:St.Rescued = 0; Write-Status -Force
    $line = Get-EffigiPackArgs -From $from -To $dst -Level $level
    Write-Log ('zstd ' + $line)
    $base = Join-Path $work 'zstd-pack'
    $r = Wait-EfPack (Start-EffigiPack $t.Zstd $line $base) $base { param($pct) $script:St.Pct = [int][math]::Floor($pct); $script:St.Rescued = [long]($size * $pct / 100) }
    Write-Log ('  exit ' + $r.Code + $(if ($r.Code -ne 0) { ': ' + $r.Why } else { '' }))
    if ($r.Stopped) { & $clean; & $drop; return @{ State = 'stopped'; Message = ('Stopped while packing. The incomplete zstd file was deleted. ' + $again) } }
    if ($r.Code -ne 0 -or -not (Test-Path -LiteralPath $dst)) { & $clean; & $drop; return @{ State = 'failed'; Message = ('The zstd file could not be made: ' + $r.Why + '. The incomplete file was deleted. ' + $again) } }
    $bytes = [long](Get-Item -LiteralPath $dst).Length
    $steps += @{ Step = 'Packed into zstd'; Ok = $true; Message = ((Format-EfSize ([double]$bytes)) + ', level ' + $level) }

    # ---- read back: the raw file's SHA-256, then the SHA-256 of what the .zst unpacks to (zstd also checks its own checksum)
    $script:St.Phase = 'Reading the raw copy to check the zstd file'; $script:St.Pct = 0; $script:St.Rescued = 0; Write-Status -Force
    $rawHash = Get-EffigiFileSha256 -Path $from -OnProgress $prog -ShouldStop { Test-StopAsked }
    if ($rawHash.Stopped) { & $clean; & $drop; return @{ State = 'stopped'; Message = ('Stopped while checking. The zstd file was not proved, so it was deleted. ' + $again) } }
    $script:St.Phase = 'Checking the zstd file'; $script:St.Pct = 0; $script:St.Rescued = 0; Write-Status -Force
    $back = Invoke-EffigiUnpack -From $dst -Kind 'zst' -OnProgress $prog -ShouldStop { Test-StopAsked }
    Write-Log ('  raw SHA-256 ' + $rawHash.Sha256 + '; the zstd file unpacks to ' + $back.Bytes + ' bytes, SHA-256 ' + $back.Sha256 + $(if (-not $back.Ok) { ': ' + $back.Message } else { '' }))
    if ($back.Stopped) { & $clean; & $drop; return @{ State = 'stopped'; Message = ('Stopped while checking. The zstd file was not proved, so it was deleted. ' + $again) } }
    $bad = ''
    if (-not $rawHash.Ok) { $bad = ('the raw copy could not be read for its hash: ' + $rawHash.Message) }
    elseif (-not $back.Ok) { $bad = ('reading it back failed: ' + $back.Message) }
    elseif ([long]$back.Bytes -ne $size) { $bad = ('it unpacks to ' + $back.Bytes + ' bytes, but ' + $size + ' went in') }
    elseif ($back.Sha256 -ne $rawHash.Sha256) { $bad = ('it holds SHA-256 ' + $back.Sha256 + ', but ' + $rawHash.Sha256 + ' went in') }
    elseif ($script:Ev.Hashes -and $script:Ev.Hashes.Ok -and ([long]$script:Ev.Hashes.Bytes -eq $size) -and ([string]$script:Ev.Hashes.Sha256).ToLowerInvariant() -ne $back.Sha256) { $bad = ('it holds SHA-256 ' + $back.Sha256 + ', but the copy''s own hash is ' + $script:Ev.Hashes.Sha256) }
    if ($bad) {
        $script:St.Steps = @($steps + @(@{ Step = 'Checked the zstd file'; Ok = $false; Message = $bad }))
        return @{ State = 'failed'; Message = ('The zstd file is not right: ' + $bad + '. Do not use it. It was kept at ' + $dst + ' for a check' + $(if ($e.DstTemp) { ', and the raw working copy at ' + $e.DstTemp } else { '' }) + '.') }
    }
    $steps += @{ Step = 'Checked the zstd file'; Ok = $true; Message = ('read back whole: it unpacks to ' + $size + ' bytes with SHA-256 ' + $back.Sha256 + ', the same as what went in') }
    if ($e.DstTemp -and (Test-Path -LiteralPath $e.DstTemp)) {
        Remove-EfHalfFile $e.DstTemp
        foreach ($x in @(($e.DstTemp + '.effigi-report.txt'))) { if (Test-Path -LiteralPath $x) { Remove-Item -LiteralPath $x -Force -ErrorAction SilentlyContinue } }
        $steps += @{ Step = 'Raw working copy'; Ok = (-not (Test-Path -LiteralPath $e.DstTemp)); Message = $(if (Test-Path -LiteralPath $e.DstTemp) { 'could NOT be deleted: ' + $e.DstTemp } else { 'deleted' }) }
    }
    $rep = @{ File = $dst; Bytes = $bytes; Level = $level; Sha256 = $back.Sha256; Size = $size
              From = $(if ($e.Src) { $e.Src } elseif ($script:Ev.Old -and -not $script:Ev.OldImage) { 'disk ' + $script:Ev.Old.Number + ' ' + $script:Ev.Old.Model + ' ' + $script:Ev.Old.Serial + ', by way of a raw working copy' } else { [string]$script:Wj.OldImage })
              Verified = ('read back whole: the zstd file unpacks to the same bytes, SHA-256 ' + $back.Sha256 + ', equal to that of the raw data that went in' + $(if ($script:Ev.Hashes -and $script:Ev.Hashes.Ok) { ' and to the hash of the copy' } else { '' }) + '; zstd''s own checksum passed.')
              ToolLines = @((Get-EfPackToolLine $t.Zstd)) }
    $script:Ev.NewImage = $dst; $script:St.Image = $dst
    try {
        $txt = New-EffigiPackReportText -R $rep -Started ([string]$script:Ev.Started) -Ended (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        $enc = New-Object Text.ASCIIEncoding
        [IO.File]::WriteAllText(($dst + '.effigi-zstd.txt'), $txt, $enc)
        if ($work) { [IO.File]::WriteAllText((Join-Path $work 'effigi-zstd-report.txt'), $txt, $enc) }
        $script:St.PackReport = ($dst + '.effigi-zstd.txt')
        Write-Log ('zstd report: ' + $dst + '.effigi-zstd.txt')
    } catch { Write-Log ('zstd report NOT written: ' + $_.Exception.Message) }
    $script:St.Steps = @($steps); $script:St.Pct = 100; $script:St.Rescued = $size
    $m = ($(if ($Msg) { $Msg.TrimEnd() + ' ' } else { '' }) + 'Packed into zstd (' + (Format-EfSize ([double]$bytes)) + ') and read back: it holds the same disk. SHA-256 of the disk inside: ' + $back.Sha256 + '. The report is beside the file.')
    return @{ State = 'done'; Message = $m }
}

function Invoke-EfCzPack([string]$Msg) {
    # 2550A-2553B: the finished raw copy into a Clonezilla image folder, then the folder read back (every checksum) and
    # compared with the raw copy. @{ State; Message }
    $e = $script:Pk; $dst = $e.Dst; $from = $e.PackFrom; $level = Get-EfPackLevel
    if ($e.IsConvert -and $e.DstTemp) { $Msg = 'Converted into a raw working file and compared with the source.' }
    $work = Get-EfPackWork
    Close-EfImages
    if (-not (Test-Path -LiteralPath $from)) { return @{ State = 'failed'; Message = ('The raw copy to write is not there: ' + $from + '.') } }
    $size = [long](Get-Item -LiteralPath $from).Length
    $steps = @($script:St.Steps)
    $drop = { if ($e.IsConvert -and $e.DstTemp -and (Test-Path -LiteralPath $e.DstTemp)) { Remove-EfHalfFile $e.DstTemp } }
    $again = $(if ($e.IsConvert) { 'Press Next to start again.' } else { 'The raw working copy is kept (' + $e.DstTemp + '): pick the same From disk and the same name again and press Next, and Effigi writes the image without copying the disk again.' })
    $dir = Split-Path -Parent $dst; if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $prog = { param($d) $script:St.Rescued = $d; $script:St.Pct = [int][math]::Min(100, [math]::Floor(100.0 * $d / [math]::Max(1, $size))); Write-Status }
    $vols = @(Get-EffigiVolumes -FakeJson ([string]$script:Wj.FakeVolumes)); $vol = Get-EffigiVolumeOf -Path $dst -Volumes $vols
    $split = [long]0; if ($vol -and [string]$vol.FileSystem -match '^FAT(32)?$') { $split = [long]$script:EfCzSplitBytes }
    $sec = 512; if ($script:Ev.Old -and $script:Ev.Old.SectorSize) { $sec = [int]$script:Ev.Old.SectorSize }
    Write-Log ('Clonezilla result ' + $dst + ' from ' + $from + ': zstd level ' + $script:EfPackLevels[$level] + ', ' + $(if ($split) { 'split at ' + $split + ' bytes (FAT32)' } else { 'one file per partition' }) + '; ' + $script:EfCzWriteNote)

    $script:St.Phase = 'Writing the Clonezilla image'; $script:St.Area = [IO.Path]::GetFileName($dst); $script:St.Domain = $size; $script:St.Pct = 0; $script:St.Rescued = 0; Write-Status -Force
    $w = Invoke-EffigiCzWrite -Raw $from -To $dst -Level $level -Sector $sec -SplitBytes $split -OnProgress $prog -ShouldStop { Test-StopAsked } -Zstd $e.Tools.Zstd
    foreach ($ln in $w.Lines) { Write-Log $ln }
    if ($w.Stopped) { & $drop; return @{ State = 'stopped'; Message = ('Stopped while writing the Clonezilla image. The half folder was deleted. ' + $again) } }
    if (-not $w.Ok) { & $drop; return @{ State = 'failed'; Message = ($w.Message + ' The half folder was deleted. ' + $again) } }
    $steps += @{ Step = 'Written as a Clonezilla image'; Ok = $true; Message = ((Format-EfSize ([double]$w.Bytes)) + ' in ' + @($w.Parts).Count + ' partition image(s), zstd level ' + $script:EfPackLevels[$level]) }

    $script:St.Phase = 'Checking the Clonezilla image'; $script:St.Pct = 0; $script:St.Rescued = 0; Write-Status -Force
    $t = Test-EffigiCzWritten -Folder $dst -Raw $from -JoinDir $work -OnProgress $prog -ShouldStop { Test-StopAsked }
    foreach ($ln in $t.Lines) { Write-Log $ln }
    if ($t.Stopped) { if (Test-Path -LiteralPath $dst) { Remove-Item -LiteralPath $dst -Recurse -Force -ErrorAction SilentlyContinue }; & $drop; return @{ State = 'stopped'; Message = ('Stopped while checking. The image was not proved, so it was deleted. ' + $again) } }
    if (-not $t.Ok) {
        $script:St.Steps = @($steps + @(@{ Step = 'Checked the Clonezilla image'; Ok = $false; Message = $t.Message }))
        return @{ State = 'failed'; Message = ('The Clonezilla image is not right: ' + $t.Message + '. Do not use it. It was kept at ' + $dst + ' for a check' + $(if ($e.DstTemp) { ', and the raw working copy at ' + $e.DstTemp } else { '' }) + '.') }
    }
    $steps += @{ Step = 'Checked the Clonezilla image'; Ok = $true; Message = 'read back with Effigi''s own reader (every checksum) and every block equal to the raw copy' }
    if ($e.DstTemp -and (Test-Path -LiteralPath $e.DstTemp)) {
        Remove-EfHalfFile $e.DstTemp
        foreach ($x in @(($e.DstTemp + '.effigi-report.txt'))) { if (Test-Path -LiteralPath $x) { Remove-Item -LiteralPath $x -Force -ErrorAction SilentlyContinue } }
        $steps += @{ Step = 'Raw working copy'; Ok = (-not (Test-Path -LiteralPath $e.DstTemp)); Message = $(if (Test-Path -LiteralPath $e.DstTemp) { 'could NOT be deleted: ' + $e.DstTemp } else { 'deleted' }) }
    }
    $script:Ev.NewImage = $dst; $script:St.Image = $dst
    $script:St.Steps = @($steps); $script:St.Pct = 100; $script:St.Rescued = $size
    $m = ($(if ($Msg) { $Msg.TrimEnd() + ' ' } else { '' }) + 'Written as a Clonezilla image (' + (Format-EfSize ([double]$w.Bytes)) + ') and read back: every block equals the raw copy. ' + $script:EfCzWriteNote)
    return @{ State = 'done'; Message = $m }
}

function Invoke-EfConvertJob {
    # 1359A: both columns on Image file = a convert by qemu-img, the whole image into another format (1360A).
    # The source is only read and kept (1364A); the result is compared with it, byte for byte (1365A); Stop deletes
    # the half file (a convert cannot go on). No copy folder of a pair: the log goes in <copies>\<time>-convert-<name>.
    $from = [IO.Path]::GetFullPath([string]$script:Wj.OldImage); $to = [IO.Path]::GetFullPath([string]$script:Wj.NewImage)
    $script:St.Phase = 'Checking the image file'; $script:St.Image = $to; Write-Status -Force
    $root = [string]$script:Wj.CopiesRoot; if (-not $root) { $root = Get-EffigiCopiesRoot }
    if (-not $root) { Exit-EfJob 'failed' 'The IanitorPE stick was not found. The convert keeps its log on the stick, so it cannot start without it. Plug the stick in and press Look again.' }
    $folder = Join-Path $root ((Get-Date -Format 'yyyyMMdd-HHmmss') + '-convert-' + (Get-EfSafeName ([IO.Path]::GetFileNameWithoutExtension($from))))
    New-Item -ItemType Directory -Force -Path $folder | Out-Null
    $script:LogFile = Join-Path $folder 'effigi.log'; $script:St.Folder = $folder
    Write-Log ('START convert ' + $from + ' -> ' + $to)
    $direct = [bool](($script:Ewf.Dst -and -not $script:Ewf.DstTemp) -or ($script:Pk.Dst -and -not $script:Pk.DstTemp))   # a raw file straight into an E01 or .zst: no qemu-img
    $q = Get-EffigiQemu
    if (-not $q -and -not $direct) { Exit-EfJob 'failed' ($script:EfNoQemu + ' Nothing was written.') }
    if ($q) { Write-Log ('tool qemu-img ' + $q + ' sha256 ' + (Get-FileHash -Algorithm SHA256 -LiteralPath $q).Hash) }
    $info = Get-EffigiImageInfo $from
    if (-not $info.Ok) { Exit-EfJob 'failed' ('The From image cannot be read: ' + $info.Message + ' Nothing was written.') }
    $tf = Get-EfImageFormat $to
    $vols = @(Get-EffigiVolumes -FakeJson ([string]$script:Wj.FakeVolumes))
    $vol = Get-EffigiVolumeOf -Path $to -Volumes $vols
    if ($direct) { $need = @{ Bytes = [long]0; Exact = $false } }
    else { $need = Get-EffigiConvertNeed -Path $from -Format $tf -FileSystem $(if ($vol) { [string]$vol.FileSystem } else { 'NTFS' }) -Variant ([string]$script:Wj.ToVariant) }
    if ($script:Ewf.Dst) {
        # the E01 itself, on top of the raw working file (when there is one)
        $eo = Get-EfEwfOpt
        $need.Bytes = [long]$need.Bytes + (Get-EffigiEwfNeed -DiskSize ([long]$info.DiskSize) -DataBytes $(if ($direct) { [long]-1 } else { [long]$need.Bytes }) -Compression $eo.Compression)
        $need.Exact = $false
    }
    if ($script:Pk.Dst) {
        # the .zst itself, on top of the raw working file (when there is one)
        $need.Bytes = [long]$need.Bytes + (Get-EffigiPackNeed -DiskSize ([long]$info.DiskSize) -DataBytes $(if ($direct) { [long]-1 } else { [long]$need.Bytes }))
        $need.Exact = $false
    }
    Write-Log ('source: ' + $info.Format + ', a disk of ' + $info.DiskSize + ' bytes; the result (' + $tf + ') needs ' + $need.Bytes + ' bytes' + $(if ($vol) { ', ' + $vol.Free + ' free on ' + (Get-EfVolumeName $vol) } else { '' }))
    $src = [pscustomobject]@{ Number = -2; ImageFile = $from; Size = [long]$info.DiskSize }
    $why = @(Test-EffigiImageTarget -Old $src -Path $to -Volumes $vols -Need $need.Bytes -AnyFormat -SegmentBytes $(if ($direct) { [long](Get-EfEwfOpt).SegmentBytes } else { [long]0 }) -Variant ([string]$script:Wj.ToVariant))
    if ($why.Count) { Exit-EfJob 'failed' (($why -join ' ') + ' Nothing was written.') }
    $dir = Split-Path -Parent $to; if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $size = [long]$info.DiskSize; $script:St.Domain = $size
    if ($direct) {
        $script:St.Steps = @(@{ Step = 'Source file'; Ok = $true; Message = 'a raw image: packed as it is, kept, not changed' })
        Exit-EfJob 'done' ''   # the pack, the read-back and the report happen on the way out
    }

    # ---- the convert
    $script:St.Phase = 'Converting'; $script:St.Area = ($info.Format + ' to ' + $tf); Write-Status -Force
    $a = Get-EffigiConvertArgs -From $from -To $to -Rate ([string]$script:Wj.MaxRate) -Variant ([string]$script:Wj.ToVariant)
    Write-Log ('qemu-img ' + ($a -join ' '))
    $base = Join-Path $folder 'qemu-convert'
    $r = Wait-EfQemu (Start-EffigiQemu -Arguments $a -OutBase $base) $base { param($pct) $script:St.Pct = [int][math]::Floor($pct); $script:St.Rescued = [long]($size * $pct / 100) }
    Write-Log ('  exit ' + $r.Code + $(if ($r.Err) { ': ' + $r.Err } else { '' }))
    if ($r.Stopped) { Remove-EfHalfFile $to; Exit-EfJob 'stopped' 'Stopped. The incomplete file was deleted; nothing else was changed. A convert cannot go on from where it stopped: press Next to start it again.' }
    if ($r.Code -ne 0) { Remove-EfHalfFile $to; Exit-EfJob 'failed' ('qemu-img could not convert the image' + $(if ($r.Err) { ': ' + $r.Err } else { '' }) + '. The incomplete file was deleted.') }
    $made = (Get-Item -LiteralPath $to).Length
    $steps = @(@{ Step = 'Converted'; Ok = $true; Message = ('into ' + $tf + ' (' + (Get-EfFormatText $tf) + '); the file takes ' + (Format-EfSize $made)) })

    # ---- 1365A: compared with the source, byte for byte
    $script:St.Phase = 'Comparing'; $script:St.Pct = 0; $script:St.Rescued = 0; Write-Status -Force
    # the result's disk must be exactly as big as the source's: qemu-img compare forgives a bigger one (the extra is
    # zeros), and its strict mode (-s) also fails on blocks stored differently with the same bytes (4 Dec test)
    $ri = Get-EffigiImageInfo $to
    Write-Log ('result: a disk of ' + $ri.DiskSize + ' bytes' + $(if ($ri.Message) { ' (' + $ri.Message + ')' } else { '' }))
    if (-not $ri.Ok -or [long]$ri.DiskSize -ne $size) {
        $script:St.Steps = @($steps + @(@{ Step = 'Compared'; Ok = $false; Message = ('the result holds a disk of ' + $ri.DiskSize + ' bytes, the source ' + $size) }))
        Exit-EfJob 'failed' ('The result holds a disk of a different size (' + $ri.DiskSize + ' bytes, the source ' + $size + '). Do not use it. It was kept at ' + $to + ' for a check.')
    }
    $c = @('compare', '-p', '-f', (Get-EfQemuFormat $info.Format), '-F', (Get-EfQemuFormat $tf), $from, $to)
    Write-Log ('qemu-img ' + ($c -join ' '))
    $base = Join-Path $folder 'qemu-compare'
    $r = Wait-EfQemu (Start-EffigiQemu -Arguments $c -OutBase $base) $base { param($pct) $script:St.Pct = [int][math]::Floor($pct); $script:St.Rescued = [long]($size * $pct / 100) }
    $said = ''; try { $said = (([IO.File]::ReadAllText($base + '.out.txt')) -replace '\(\d+(\.\d+)?/100%\)', '' -replace '\s+', ' ').Trim() } catch { }
    Write-Log ('  exit ' + $r.Code + ': ' + $said + $(if ($r.Err) { ' / ' + $r.Err } else { '' }))
    if ($r.Stopped) { Remove-EfHalfFile $to; Exit-EfJob 'stopped' 'Stopped while comparing. The result was not proved, so the half-checked file was deleted. Press Next to convert it again.' }
    if ($r.Code -eq 1) {
        $script:St.Steps = @($steps + @(@{ Step = 'Compared'; Ok = $false; Message = ('the result differs from the source: ' + $said) }))
        Exit-EfJob 'failed' ('The result differs from the source (' + $said + '). Do not use it. It was kept at ' + $to + ' for a check.')
    }
    if ($r.Code -ne 0) {
        $script:St.Steps = @($steps + @(@{ Step = 'Compared'; Ok = $false; Message = ('qemu-img could not compare the two files: ' + $r.Err) }))
        Exit-EfJob 'failed' ('The result could not be compared with the source (' + $r.Err + '). Do not trust it until it has been compared.')
    }
    $script:St.Pct = 100; $script:St.Rescued = $size
    $script:St.Steps = @($steps + @(@{ Step = 'Compared'; Ok = $true; Message = 'the result holds the same disk as the source, byte for byte' }), @{ Step = 'Source file'; Ok = $true; Message = 'kept, not changed' })
    Exit-EfJob 'done' ('Converted into ' + $tf + ' and compared: the result holds the same disk as the source. The source file is kept.')
}

function Invoke-EfEvidence($old, $new, $plan, $tools, [string]$folder, [string]$map, $p) {
    # after the copy, before anything else is written: 2529A the zeros in the unreadable spots (every kind of copy), then,
    # for an every-byte copy only, 2528B the hashes of the copy from one read of the To side, and the offered second
    # read of the From disk. Returns @( @{ Step; Ok; Message } ). A stop asked while reading ends the job as stopped.
    $steps = New-Object System.Collections.Generic.List[object]
    $ev = $script:Ev
    $bad = [long]$p.Bad
    if ($bad -gt 0 -and -not $old.QemuFormat) {
        $script:St.Phase = 'Filling the unreadable spots with zeros'; $script:St.Area = ''; Write-Status -Force
        $f = Invoke-EffigiFill -Old $old -New $new -Plan $plan -Tools $tools -Map $map -Folder $folder -Log { param($s) Write-Log $s }
        $ev.Fill = $f; $script:Filled = [bool]$f.Ok
        Write-Log ('zero fill: ' + $f.Message)
        $steps.Add(@{ Step = 'Unreadable spots filled'; Ok = [bool]$f.Ok; Message = $f.Message })
    } else { $ev.Fill = @{ Ok = $true; Message = 'nothing unreadable: nothing to fill' } }
    if (-not $ev.Enabled) { return $steps.ToArray() }

    $script:HashTotal = [long]$old.Size
    $script:St.Phase = 'Reading the copy to make its hashes'; $script:St.Area = ''; $script:St.Domain = $script:HashTotal; $script:St.Pct = 0; $script:St.Rescued = 0; Write-Status -Force
    $h = Get-EffigiHashes -Target ([string]$new.Target) -Length $script:HashTotal `
        -OnProgress { param($d) $script:St.Rescued = $d; $script:St.Pct = [int][math]::Floor(100.0 * $d / [math]::Max(1, $script:HashTotal)); Write-Status } -ShouldStop { Test-StopAsked }
    if ($h.Stopped) { Exit-EfJob 'stopped' 'Stopped while reading the copy for its hashes. The copy is kept; press Go on to make them.' }
    $ev.Hashes = $h
    if ($h.Ok) {
        Write-Log ('hashes of the copy (first ' + $h.Bytes + ' bytes of the To side): SHA-256 ' + $h.Sha256 + ', MD5 ' + $(if ($h.Md5) { $h.Md5 } else { '(not available)' }))
        $steps.Add(@{ Step = 'Hashes of the copy'; Ok = $true; Message = ('SHA-256 ' + $h.Sha256 + $(if ($h.Md5) { ', MD5 ' + $h.Md5 } else { '' }) + ' (in the report)') })
    } else {
        Write-Log ('hashes NOT made: ' + $h.Message)
        $steps.Add(@{ Step = 'Hashes of the copy'; Ok = $false; Message = ('could not be made: ' + $h.Message) })
    }
    if ([bool]$script:Wj.Verify) {
        $vo = Test-EffigiVerifyOffered -Old $old -BadBytes $bad
        if (-not $vo.Ok) { $ev.Verify = @{ Done = $false; Ok = $true; Message = ('not done: ' + $vo.Why + '.') } }
        elseif (-not $h.Ok) { $ev.Verify = @{ Done = $false; Ok = $false; Message = 'not done: the copy''s own hashes could not be made.' } }
        else {
            $script:St.Phase = 'Reading the From disk a second time'; $script:St.Pct = 0; $script:St.Rescued = 0; Write-Status -Force
            $h2 = Get-EffigiHashes -Target ([string]$old.Target) -Length $script:HashTotal `
                -OnProgress { param($d) $script:St.Rescued = $d; $script:St.Pct = [int][math]::Floor(100.0 * $d / [math]::Max(1, $script:HashTotal)); Write-Status } -ShouldStop { Test-StopAsked }
            if ($h2.Stopped) { Exit-EfJob 'stopped' 'Stopped while reading the From disk a second time. The copy and its hashes are kept; press Go on to compare again.' }
            if (-not $h2.Ok) { $ev.Verify = @{ Done = $false; Ok = $false; Message = ('not done: the From disk could not be read a second time (' + $h2.Message + ').') } }
            else {
                $same = ($h2.Sha256 -eq $h.Sha256 -and (-not $h.Md5 -or $h2.Md5 -eq $h.Md5))
                $ev.Verify = @{ Done = $true; Ok = $same; Message = $(if ($same) { 'done: the From disk was read a second time and gives the same SHA-256 and MD5 as the copy (SHA-256 ' + $h2.Sha256 + ').' } else { 'done: the From disk gives a DIFFERENT result than the copy (From SHA-256 ' + $h2.Sha256 + ', copy ' + $h.Sha256 + '). Do not use this copy as evidence.' }) }
            }
        }
        Write-Log ('second read: ' + $ev.Verify.Message)
        $steps.Add(@{ Step = 'Second read of the From disk'; Ok = [bool]$ev.Verify.Ok; Message = $ev.Verify.Message })
    }
    return $steps.ToArray()
}

function Update-Progress($Plan, [string]$Map) {
    $p = Get-EffigiProgress -Map $Map -DomainFile $Plan.DomainFile -Areas $Plan.Areas
    $script:St.Pct = $p.Pct; $script:St.Rescued = $p.Rescued; $script:St.Bad = $p.Bad; $script:St.Domain = $p.Domain
    return $p
}

try {
    if ([string]$script:Wj.Qemu) { Set-EffigiQemu ([string]$script:Wj.Qemu) }
    Initialize-EfPackSource   # a gzip / xz / zstd image as the From image is unpacked into a raw working file
    Initialize-EfCzSource   # a Clonezilla image folder as the From image is rebuilt as a raw working file
    Initialize-EfMrSource   # a Macrium Reflect X image as the From image is made into a VHDX (the job then runs on that)
    Initialize-EfEwfJob   # an E01 as the From image is unpacked; an E01 as the result gets its raw working file
    Initialize-EfPackDest   # a .zst as the result gets its raw working file (a raw source is packed as it is)
    if ([string]$script:Wj.PackBin) { Set-EffigiPack ([string]$script:Wj.PackBin) }
    if ([string]$script:Wj.OldImage -and [string]$script:Wj.NewImage) { Invoke-EfConvertJob }   # ends the job
    $fake = [string]$script:Wj.FakeJson
    $tools = Get-EffigiTools -Bin ([string]$script:Wj.Bin) -NtfsBin ([string]$script:Wj.NtfsBin)
    if (-not $tools.Ok) { Exit-EfJob 'failed' ('The copy programs are missing from this stick (' + (($tools.Missing | ForEach-Object { ([string]$_).ToLower() }) -join ', ') + '). Make the stick again with the Ianitor builder.') }
    $timeout = $script:EfTimeoutSec; if ($null -ne $script:Wj.TimeoutSec) { $timeout = [int]$script:Wj.TimeoutSec }
    $phase = [string]$script:Wj.Phase; if (-not $phase) { $phase = 'all' }

    # ---- the same two disks as picked
    $script:St.Phase = 'Checking the disks'; Write-Status -Force
    $disks = @(Get-EffigiDisks -FakeJson $fake)
    $oldImg = [string]$script:Wj.OldImage; $newImg = [string]$script:Wj.NewImage
    if ($oldImg) {
        $old = Get-EffigiImageSource -Path $oldImg
        if ($old -is [string]) { Exit-EfJob 'failed' ('The From image cannot be read: ' + $old + ' Nothing was done.') }
        if ($old.ImageAttached) { $script:Attached.Add($old.ImageFile) }
    } else { $old = @($disks | Where-Object { $_.Number -eq [int]$script:Wj.OldNumber })[0] }
    # an image target is a stub until there is room for it (made after the plan, below)
    if ($newImg -and $old) { $new = New-EffigiImageStub -Old $old -Path $newImg }
    else { $new = @($disks | Where-Object { $_.Number -eq [int]$script:Wj.NewNumber })[0] }
    if (-not $old -or -not $new) { Exit-EfJob 'failed' 'The From disk or the To disk is no longer there. Nothing was done.' }
    $script:St.Image = $(if ($newImg) { $new.ImageFile } else { '' })
    if ([string]$script:Wj.OldIdentity -and $old.Identity -ne [string]$script:Wj.OldIdentity) { Exit-EfJob 'failed' ('Disk ' + $old.Number + ' is not the From disk that was picked. Nothing was done.') }

    # ---- the copy folder: the same pair again goes on from its map (517A)
    $root = [string]$script:Wj.CopiesRoot
    if (-not $root) { $root = Get-EffigiCopiesRoot }
    if (-not $root) { Exit-EfJob 'failed' 'The IanitorPE stick was not found. The copy saves its progress and logs on the stick, so it cannot start without it. Plug the stick in and press Look again.' }
    if (-not (Test-Path -LiteralPath $root)) { New-Item -ItemType Directory -Force -Path $root | Out-Null }
    # Fresh = the window's "Start fresh": a new folder even when this pair has one (two look-alike disks without a
    # serial can match an old copy folder: VM run 1, 3 Dec)
    $folder = ''
    $mode = $(if ([bool]$script:Wj.EveryByte) { 'every-byte' } else { 'used' })
    if (-not [bool]$script:Wj.Fresh) { $folder = Find-EffigiCopyFolder -Root $root -Old $old -New $new -Mode $mode }
    if ($newImg -and -not (Test-Path -LiteralPath $new.ImageFile)) { $folder = '' }   # the image is gone: nothing to go on in
    $resumed = [bool]$folder
    # the To disk as the window read it at pick time; a pair that goes on in its folder: also with the copied table
    # already on it (Go on after Stop or quiet, VM test 4 Dec)
    $newSame = Test-EffigiSameTo -Picked ([string]$script:Wj.NewIdentity) -New $new -Old $old -Resumed:$resumed
    if (-not $newSame) { Exit-EfJob 'failed' ('Disk ' + $new.Number + ' is not the To disk that was picked. Nothing was done.') }
    if (-not $folder) { $folder = New-EffigiCopyFolder -Root $root -Old $old -New $new -Mode $mode }
    $script:LogFile = Join-Path $folder 'effigi.log'
    $script:St.Folder = $folder
    # evidence: an every-byte copy gets hashes and a report (2527B); the table the report reads
    $script:Ev.Enabled = ($mode -eq 'every-byte' -and -not $old.QemuFormat)
    $script:Ev.Old = $old; $script:Ev.New = $new; $script:Ev.Folder = $folder; $script:Ev.Tools = $tools
    Write-Log ('START phase ' + $phase + ', mode ' + $mode + $(if ($resumed) { ', going on in this folder' } else { '' }) + '. Old: disk ' + $old.Number + ' ' + $old.Model + ' ' + $old.Serial + ' ' + $old.Size + ' bytes ' + $old.Style + '. New: disk ' + $new.Number + ' ' + $new.Model + ' ' + $new.Serial + ' ' + $new.Size + ' bytes.')
    foreach ($k in @('Ddrescue', 'Sgdisk', 'NtfsCat', 'NtfsCluster')) { if ($tools.$k) { Write-Log ('tool ' + $k + ' ' + $tools.$k + ' sha256 ' + (Get-FileHash -Algorithm SHA256 -LiteralPath $tools.$k).Hash) } }
    $why = @(Test-EffigiNewDisk -Old $old -New $new)
    if ($why.Count) { Exit-EfJob 'failed' ($why -join ' ') }
    $real = @($old); if (-not $newImg) { $real += $new }   # an image target is checked once it is made
    foreach ($d in $real) { $w = Test-EffigiStillSame $d; if ($w) { Exit-EfJob 'failed' $w } }
    # 1426A: the To disk is written: another tool working on it stops the copy here, before anything is written (the
    # window refused it already; this is the same check right before the work). Then this run's notes.
    if (-not $newImg -and (Get-Command Get-IanitorInUseText -ErrorAction SilentlyContinue)) {
        $iu = ''; try { $iu = [string](Get-IanitorInUseText -Disk $new -ForWriting $true -ExceptProcessId $PID) } catch { }
        if ($iu) { Exit-EfJob 'failed' ($iu + ' Nothing was done.') }
    }
    if (-not $oldImg) { Set-EfInUse $old 'copying from this disk' $false }
    if (-not $newImg) { Set-EfInUse $new $(if ($old.QemuFormat) { 'writing an image file onto this disk' } else { 'copying onto this disk' }) $true }

    # ---- evidence: hidden space as Viper reads it (DI-RM-05; asked BEFORE the disk is set read-only, the drive questions
    # need a read/write handle), then the From disk read-only in Windows for the length of the job (DI-RO-18)
    $script:St.Phase = 'Checking the From disk for hidden space'; Write-Status -Force
    $script:Ev.Hidden = Get-EffigiHidden $old
    foreach ($ln in @(Get-EffigiHiddenLines $script:Ev.Hidden ([bool]$oldImg))) { Write-Log ('hidden space: ' + $ln.Text) }
    $ro = Set-EffigiOldReadOnly $old
    Write-Log ('From disk read-only: ' + $ro.Message)
    if ($ro.Ok) { $script:RO = $ro; $script:Ev.ReadOnly = $ro }
    else { $script:Ev.ReadOnly = @{ Ok = $false; Changed = $false; Message = ('NOT set read-only: ' + $ro.Message + '. Effigi''s own tools only read the From disk, but Windows was not stopped from writing to it.') } }

    # ---- /dev/sdX of both, checked before every run (563A)
    $script:St.Phase = 'Checking that the disks are the ones you picked'; Write-Status -Force
    foreach ($d in $real) {
        # a qcow2, vmdk or vdi file is read by qemu-img, never by ddrescue: there is no device name to check
        if ($d.QemuFormat) { Write-Log ('device check: not needed, ' + $d.ImageFile + ' is read by qemu-img'); continue }
        $c = Test-EffigiDeviceMap -Disk $d -Tools $tools -WorkDir $folder
        Write-Log ('device check: ' + $c.Message)
        if (-not $c.Ok) { Exit-EfJob 'failed' $c.Message }
    }

    $map = Join-Path $folder 'copy.map'
    $script:St.Map = $map
    if ($phase -ne 'after') {
        # ---- both tables saved before anything is written (the new disk's own, too: the copy replaces it)
        $tb = Join-Path $folder 'tables'
        if (-not (Test-Path -LiteralPath $tb)) { New-Item -ItemType Directory -Force -Path $tb | Out-Null }
        $script:St.Phase = 'Saving the partition tables'; Write-Status -Force
        foreach ($pair in @(@($old, 'old disk, before the copy'), @($new, 'new disk, before the copy'))) {
            $d = $pair[0]
            if ($d.IsImageTarget) { continue }   # an image Effigi makes holds nothing before the copy
            if ($d.QemuFormat) { Write-Log ('table backup (' + $pair[1] + '): not needed, the image file is only read and stays as it is'); continue }
            if (@(Get-ChildItem -LiteralPath $tb -Directory -ErrorAction SilentlyContinue | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName ('effigi-' + $(if ($d -eq $old) { 'old' } else { 'new' }) + '.txt')) }).Count) { continue }
            if ($d.IsImage) { $b = Backup-IanitorPartTable -Path $d.Target -OutDir $tb -Reason ('Effigi: ' + $pair[1]) -Sgdisk $tools.Sgdisk -SectorSize $d.SectorSize }
            else { $b = Backup-IanitorPartTable -DiskNumber $d.Number -OutDir $tb -Reason ('Effigi: ' + $pair[1]) -Sgdisk $tools.Sgdisk }
            Write-Log ('table backup (' + $pair[1] + '): ' + $b.Message)
            if (-not $b.Ok) { Exit-EfJob 'failed' ('The partition table of disk ' + $d.Number + ' could not be saved: ' + $b.Message + ' Nothing was copied.') }
            [IO.File]::WriteAllText((Join-Path $b.Folder ('effigi-' + $(if ($d -eq $old) { 'old' } else { 'new' }) + '.txt')), $pair[1], (New-Object Text.ASCIIEncoding))
        }
    }

    # ---- the plan ($Bitmap read once and kept: a second run reads it from the folder)
    $script:St.Phase = $(if ($mode -eq 'every-byte') { 'Getting ready to copy every byte' } else { 'Finding the used space' }); Write-Status -Force
    $plan = Get-EffigiPlan -Old $old -New $new -Tools $tools -Folder $folder -EveryByte:($mode -eq 'every-byte')
    Write-Log ('plan: ' + $plan.Message)
    foreach ($a in $plan.Areas) { Write-Log ('  area ' + $a.Name + ': in ' + $a.InPos + '+' + $a.Size + ' -> out ' + $a.OutPos + ', ' + $a.Note) }
    foreach ($n in $plan.Notes) { Write-Log ('  note: ' + $n) }
    if (-not $plan.Ok) { Exit-EfJob 'failed' $plan.Message }
    $script:St.DomainFile = $plan.DomainFile
    $script:Ev.Map = $map; $script:Ev.DomainFile = $plan.DomainFile
    $script:St.Plan = @($plan.Areas | ForEach-Object { @{ Name = $_.Name; InPos = $_.InPos; Size = $_.Size; OutPos = $_.OutPos; Used = $_.Used; Note = $_.Note } })
    [IO.File]::WriteAllText((Join-Path $folder 'plan.json'), (@{ Areas = $script:St.Plan; Notes = @($plan.Notes); RecoveryMove = $plan.RecoveryMove; DomainBytes = $plan.DomainBytes; EveryByte = [bool]$plan.EveryByte } | ConvertTo-Json -Depth 5), (New-Object Text.ASCIIEncoding))

    # ---- an image target: the room check with the used space now known, then the file is made (or taken again)
    if ($newImg) {
        $script:St.Phase = 'Making the image file'; Write-Status -Force
        $vols = @(Get-EffigiVolumes -FakeJson ([string]$script:Wj.FakeVolumes))
        $vol = Get-EffigiVolumeOf -Path $new.ImageFile -Volumes $vols
        $goingOn = (Test-Path -LiteralPath $new.ImageFile)
        $need = Get-EffigiImageNeed -Old $old -Plan $plan -Format $new.ImageFormat -FileSystem $(if ($vol) { [string]$vol.FileSystem } else { '' })
        # an E01 result: room for the E01 itself on top of the raw working copy, until the E01 is proved
        if ($script:Ewf.Dst) { $need.Bytes = [long]$need.Bytes + (Get-EffigiEwfNeed -DiskSize ([long]$old.Size) -DataBytes ([long]$need.Bytes) -Compression (Get-EfEwfOpt).Compression) }
        if ($script:Pk.Dst) { $need.Bytes = [long]$need.Bytes + (Get-EffigiPackNeed -DiskSize ([long]$old.Size) -DataBytes ([long]$need.Bytes)) }
        Write-Log ('image ' + $new.ImageFile + ': needs ' + $need.Bytes + ' bytes' + $(if ($vol) { ', ' + $vol.Free + ' free on ' + (Get-EfVolumeName $vol) } else { '' }) + $(if ($goingOn) { ', going on in the file there' } else { '' }))
        $why = @(Test-EffigiImageTarget -Old $old -Path $new.ImageFile -Volumes $vols -Need $need.Bytes -GoingOn:$goingOn)
        if ($why.Count) { Exit-EfJob 'failed' (($why -join ' ') + ' Nothing was written.') }
        $made = Open-EffigiImageTarget -Old $old -Path $new.ImageFile
        if ($made -is [string]) { Exit-EfJob 'failed' $made }
        $new = $made; $script:Ev.New = $new
        if ($new.ImageAttached) { $script:Attached.Add($new.ImageFile) }
        Write-Log ('image ready: ' + $(if ($new.ImageAttached) { 'attached as disk ' + $new.Number } else { 'raw file' }))
        $w = Test-EffigiStillSame $new; if ($w) { Exit-EfJob 'failed' $w }
        $c = Test-EffigiDeviceMap -Disk $new -Tools $tools -WorkDir $folder
        Write-Log ('device check: ' + $c.Message)
        if (-not $c.Ok) { Exit-EfJob 'failed' $c.Message }
    }

    if ($phase -ne 'after') {
        # ---- nothing on the new disk mounted while ddrescue writes (HANDOVER item 1); stays offline if stopped
        $script:St.Phase = 'Taking the To disk offline'; Write-Status -Force
        $off = Set-EffigiNewDiskOffline $new
        Write-Log ('new disk offline: ' + $off.Message)
        if (-not $off.Ok) { Exit-EfJob 'failed' $off.Message }
        if ($old.QemuFormat) {
            # ---- 1362C: a qcow2, vmdk or vdi file onto the disk, by qemu-img, area by area as the plan says (the
            # recovery partition to the end like any copy). Areas written are listed in qemu-done.txt: Go on skips
            # them; the area that was stopped is written again from its start. The map (copy.map) marks them copied.
            $doneFile = Join-Path $folder 'qemu-done.txt'
            $done = @(); if (Test-Path -LiteralPath $doneFile) { $done = @(Get-Content -LiteralPath $doneFile | Where-Object { $_ }) }
            $doneAreas = New-Object System.Collections.Generic.List[object]
            foreach ($a in $plan.Areas) { if ($done -contains ([string]$a.InPos + '+' + [string]$a.Size)) { $doneAreas.Add($a) } }
            $total = [long]$plan.DomainBytes; $script:St.Domain = $total
            $sumDone = { $t = [long]0; foreach ($x in $doneAreas) { $t += [long]$x.Size }; $t }
            [void](Write-EffigiDomain -Areas $doneAreas.ToArray() -DiskSize $old.Size -File $map)
            $i = 0
            foreach ($a in $plan.Areas) {
                $i++
                $key = [string]$a.InPos + '+' + [string]$a.Size
                if ($done -contains $key) { Write-Log ('area ' + $a.Name + ': already written, skipped'); continue }
                if (Test-StopAsked) { Exit-EfJob 'stopped' 'Stopped. The areas written so far are kept; press Go on to write the rest.' }
                $script:St.Phase = 'Writing'; $script:St.Area = $a.Name; Write-Status -Force
                $base0 = & $sumDone
                $qa = Get-EffigiAreaArgs -Old $old -New $new -Area $a -Rate ([string]$script:Wj.MaxRate)
                Write-Log ('qemu-img ' + ($qa -join ' '))
                $base = Join-Path $folder ('qemu-write-' + $i)
                $sz = [long]$a.Size
                $r = Wait-EfQemu (Start-EffigiQemu -Arguments $qa -OutBase $base) $base { param($pct) $script:St.Rescued = [long]($base0 + $sz * $pct / 100); $script:St.Pct = $(if ($total -gt 0) { [int][math]::Floor(100.0 * $script:St.Rescued / $total) } else { 0 }) }
                Write-Log ('  exit ' + $r.Code + $(if ($r.Err) { ': ' + $r.Err } else { '' }))
                if ($r.Stopped) { $script:St.Rescued = $base0; Exit-EfJob 'stopped' 'Stopped. The areas written so far are kept; press Go on to write the rest (the area that was stopped is written again from its start). The To disk stays hidden from Windows until it is finished.' }
                if ($r.Code -ne 0) { Exit-EfJob 'failed' ('qemu-img could not write ' + $a.Name + $(if ($r.Err) { ': ' + $r.Err } else { '' }) + '. Open the log for the details.') }
                [IO.File]::AppendAllText($doneFile, $key + "`r`n", (New-Object Text.ASCIIEncoding))
                $doneAreas.Add($a); $done += $key
                [void](Write-EffigiDomain -Areas $doneAreas.ToArray() -DiskSize $old.Size -File $map)
                $script:St.Rescued = & $sumDone; Write-Status -Force
            }
            # ---- 1365A: every area compared with the image, before anything else is changed on the disk
            $i = 0; $cmpOk = 0
            foreach ($a in $plan.Areas) {
                $i++
                if (Test-StopAsked) { Exit-EfJob 'stopped' 'Stopped while comparing. Everything is written; press Go on to compare it and finish.' }
                $script:St.Phase = 'Comparing'; $script:St.Area = $a.Name; Write-Status -Force
                $qa = Get-EffigiAreaArgs -Old $old -New $new -Area $a -Compare
                Write-Log ('qemu-img ' + ($qa -join ' '))
                $base = Join-Path $folder ('qemu-compare-' + $i)
                $r = Wait-EfQemu (Start-EffigiQemu -Arguments $qa -OutBase $base) $base { param($pct) }
                $said = ''; try { $said = (([IO.File]::ReadAllText($base + '.out.txt')) -replace '\(\d+(\.\d+)?/100%\)', '' -replace '\s+', ' ').Trim() } catch { }
                Write-Log ('  compare exit ' + $r.Code + ': ' + $said + $(if ($r.Err) { ' / ' + $r.Err } else { '' }))
                if ($r.Stopped) { Exit-EfJob 'stopped' 'Stopped while comparing. Everything is written; press Go on to compare it and finish.' }
                if ($r.Code -ne 0) {
                    # what was written does not match: written again from its start on Go on
                    $keep = @(Get-Content -LiteralPath $doneFile | Where-Object { $_ -and $_ -ne ([string]$a.InPos + '+' + [string]$a.Size) })
                    [IO.File]::WriteAllLines($doneFile, [string[]]$keep, (New-Object Text.ASCIIEncoding))
                    Exit-EfJob 'failed' ($a.Name + ' on the To disk is not the same as in the image' + $(if ($said) { ' (' + $said + ')' } else { '' }) + '. Press Go on to write it again, or open the log.')
                }
                $cmpOk++
            }
            $script:St.Compared = @{ Step = 'Compared'; Ok = $true; Message = ('all ' + $cmpOk + ' areas on the To disk are the same as in the image, byte for byte') }
            $script:St.Pct = 100; $script:St.Rescued = $total
            Write-Log ('written by qemu-img: ' + $total + ' bytes in ' + $plan.Areas.Count + ' areas, all compared')
            if ($phase -eq 'copy') { Exit-EfJob 'done' ((Format-EfSize $total) + ' written.') }
        } else {
        # ---- the copy: the fast pass over every area in plan order, then the retries (512A)
        foreach ($pass in @('Fast', 'Retry')) {
            $i = 0
            foreach ($a in $plan.Areas) {
                $i++
                $p = Update-Progress $plan $map
                $mine = @($p.Areas | Where-Object { $_.Name -eq $a.Name })[0]
                if ($mine -and $mine.Todo -le 0 -and ($pass -eq 'Fast' -or $mine.Bad -le 0)) { continue }
                if (Test-StopAsked) { Exit-EfJob 'stopped' 'Stopped. What was copied is kept. To go on, press Go on. The To disk stays hidden from Windows until the copy is finished.' }
                $script:St.Phase = $(if ($pass -eq 'Fast') { 'Copying' } else { 'Trying the unreadable parts again' })
                $script:St.Area = $a.Name; Write-Status -Force
                $base = Join-Path $folder ('ddrescue-' + $pass.ToLower() + '-' + $i)
                $args2 = Get-EffigiDdrescueArgs -Old $old -New $new -Area $a -Pass $pass -Map $map -Domain $plan.DomainFile -EventLog ($base + '.events.txt') `
                    -TimeoutSec $timeout -TestBadMap ([string]$script:Wj.TestBadMap) -MaxRate ([string]$script:Wj.MaxRate)
                Write-Log ('ddrescue ' + ($args2 -join ' '))
                $proc = Start-EffigiDdrescue -Tools $tools -Arguments $args2 -OutBase $base
                $stopped = $false
                while (-not $proc.HasExited) {
                    Start-Sleep -Milliseconds 500
                    [void](Update-Progress $plan $map); Write-Status
                    if (Test-StopAsked) { try { Stop-Process -Id $proc.Id -Force } catch { }; $stopped = $true; break }
                }
                try { $proc.WaitForExit() } catch { }
                $code = $null; try { $code = $proc.ExitCode } catch { }
                $err = ''; foreach ($x in @(($base + '.err.txt'), ($base + '.out.txt'))) { try { $err += [IO.File]::ReadAllText($x) } catch { } }
                [void](Update-Progress $plan $map)
                Write-Log ('  exit ' + $code + $(if ($err.Trim()) { ': ' + ((($err.Trim() -split "`n") | Select-Object -Last 3) -join ' / ') } else { '' }))
                if ($stopped) { Exit-EfJob 'stopped' 'Stopped. What was copied is kept. To go on, press Go on. The To disk stays hidden from Windows until the copy is finished.' }
                if ($err -match 'imeout') { Exit-EfJob 'quiet' 'The From disk stopped answering. Let it cool for some minutes, then press Go on: the copy goes on from where it stopped.' }
                if ($code -ne 0) { Exit-EfJob 'failed' ('The copy stopped with an error on ' + $a.Name + '. Open the log for the details, then pick the same two disks again to go on.') }
            }
        }
        $p = Update-Progress $plan $map
        Write-Log ('copy done: ' + $p.Rescued + ' bytes copied, ' + $p.Bad + ' bytes unreadable, ' + $p.Todo + ' bytes not tried')
        # 2529A zero fill, 2528B hashes and the second read; before the after-steps write anything else
        $script:EvSteps = @(Invoke-EfEvidence $old $new $plan $tools $folder $map $p)
        if ($phase -eq 'copy') {
            $script:St.Steps = @($script:EvSteps); $ef = @($script:EvSteps | Where-Object { -not $_.Ok })
            if ($ef.Count) { Exit-EfJob 'failed' ('The data was copied, but these steps failed: ' + (($ef | ForEach-Object { $_.Step }) -join ', ') + '.') }
            Exit-EfJob 'done' ((Format-EfSize $p.Rescued) + ' copied.' + $(if ([long]$p.Bad -gt 0) { ' ' + (Format-EfSize $p.Bad) + ' could not be read.' } else { '' }))
        }
        }   # end of the ddrescue copy
    }

    # ---- after the copy (on the new disk only)
    $script:St.Phase = 'Getting ready to copy'; $script:St.Area = ''; Write-Status -Force
    $steps = Invoke-EffigiAfter -Old $old -New $new -Plan $plan -Tools $tools -Folder $folder -Map $map -Log { param($s) Write-Log $s } -Filled:$script:Filled
    if ($old.QemuFormat -and $script:St.Compared) { $steps = @($script:St.Compared) + @($steps) }
    if ($script:EvSteps) { $steps = @($script:EvSteps) + @($steps) }
    $script:St.Steps = @($steps)
    if (-not $newImg) {
        $newAfter = @(Get-EffigiDisks -FakeJson $fake | Where-Object { $_.Number -eq $new.Number })[0]
        if ($newAfter) { Set-EffigiPairNewIdentity $folder $newAfter }
    }
    $p = Update-Progress $plan $map
    $failed = @($steps | Where-Object { -not $_.Ok })
    if ($failed.Count) { Exit-EfJob 'failed' ('The data was copied (' + (Format-EfSize $p.Rescued) + ' copied, ' + (Format-EfSize $p.Bad) + ' could not be read), but these steps failed: ' + (($failed | ForEach-Object { $_.Step }) -join ', ') + '. Press Open the log to see why.') }
    Exit-EfJob 'done' ((Format-EfSize $p.Rescued) + ' copied.' + $(if ([long]$p.Bad -gt 0) { ' ' + (Format-EfSize $p.Bad) + ' could not be read: press Files hit by unreadable parts to see which files are damaged.' } else { '' }))
} catch {
    $m = $_.Exception.Message + ' (line ' + $_.InvocationInfo.ScriptLineNumber + ')'
    Write-Log ('ERROR ' + $m)
    try { Clear-EfInUse } catch { }
    try { [void](Restore-EfReadOnly) } catch { }
    try { Close-EfImages } catch { }
    try { Remove-EfEwfTemps 'failed' } catch { }   # an E01's unpacked working file and the job's temp folder
    $script:St.State = 'failed'; $script:St.Message = ('The copy stopped with an error: ' + ([string]$_.Exception.Message).TrimEnd('.') + '. Open the log for the details.'); Write-Status -Force
    exit 1
}
