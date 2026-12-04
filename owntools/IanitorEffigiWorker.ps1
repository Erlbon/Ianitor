<#
  IanitorEffigiWorker.ps1 - Effigi's worker: ONE copy of ONE old disk to ONE new disk, in its own hidden PowerShell
  process, so the window stays responsive through a copy of hours (Footgun's and the Fake drive check's pattern).
  PowerShell 5.1, ASCII only.

  -Job <file.json>:
    OldNumber, NewNumber    the disks as picked (with OldIdentity / NewIdentity: the worker stops if either changed)
    CopiesRoot              where copy folders live (<stick>\ianitorpe\copies); the folder of the same pair is used
                            again (517A), else a new one
    Fresh                   true = a new copy folder even when this pair has one (the window's "Start fresh")
    Bin, NtfsBin            the tools (Get-EffigiTools)
    StatusPath, StopPath    status out (JSON, rewritten about twice a second), Stop in (the file appears = stop and
                            keep what is copied)
    Phase                   'all' (default) | 'copy' (stop after the copy) | 'after' (only the steps after a copy)
    TimeoutSec              526A (0 = none). PROVISIONAL default 300 s until the test sets it.
    OldImage                an image file as the From disk instead of OldNumber (1356A: image to disk, image to image)
    NewImage                the image file to copy INTO instead of NewNumber (.vhdx or .img, 1350B / 1357A). It is made
                            when the used space is known and there is room (Test-EffigiImageTarget); a stopped copy goes
                            on in the same file. A VHD/VHDX is attached for the copy and detached at the end.
    FakeJson                TEST ONLY: disks from a JSON file of image files (Get-EffigiDisks -FakeJson)
    FakeVolumes             TEST ONLY: volumes from a JSON file (Get-EffigiVolumes -FakeJson), for the room check
    TestBadMap, MaxRate     TEST ONLY: ddrescue test mode (these areas fail to read) and a read-rate cap (to test Stop)
  Status: State (running | done | failed | stopped | quiet), Phase, Area, Pct, Rescued, Bad, Domain, Message, Folder,
  Map, DomainFile, Steps (after-copy results), Plan (areas with names and sizes), Updated.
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

function Write-Log([string]$s) {
    $line = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  ' + $s
    if ($script:LogFile) { try { [IO.File]::AppendAllText($script:LogFile, $line + "`r`n", (New-Object Text.ASCIIEncoding)) } catch { } }
}

$script:Attached = New-Object System.Collections.Generic.List[string]   # images this run attached: detached on every way out

function Close-EfImages {
    foreach ($p in @($script:Attached)) { $d = Dismount-EffigiImage -Path $p; Write-Log ('image: ' + $d.Message) }
    $script:Attached.Clear()
}

function Exit-EfJob([string]$State, [string]$Msg) {
    Close-EfImages
    $script:St.State = $State; $script:St.Message = $Msg
    Write-Log ('END ' + $State + ': ' + $Msg)
    Write-Status -Force
    exit 0
}

function Test-StopAsked { return ([string]$script:Wj.StopPath -and (Test-Path -LiteralPath ([string]$script:Wj.StopPath))) }

function Update-Progress($Plan, [string]$Map) {
    $p = Get-EffigiProgress -Map $Map -DomainFile $Plan.DomainFile -Areas $Plan.Areas
    $script:St.Pct = $p.Pct; $script:St.Rescued = $p.Rescued; $script:St.Bad = $p.Bad; $script:St.Domain = $p.Domain
    return $p
}

try {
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
    # the new disk as the window read it when Go was pressed (a resumed copy: as it is now, with the copied table)
    $newSame = (-not [string]$script:Wj.NewIdentity) -or ($new.Identity -eq [string]$script:Wj.NewIdentity)

    # ---- the copy folder: the same pair again goes on from its map (517A)
    $root = [string]$script:Wj.CopiesRoot
    if (-not $root) { $root = Get-EffigiCopiesRoot }
    if (-not $root) { Exit-EfJob 'failed' 'The Ianitor stick was not found. The copy saves its progress and logs on the stick, so it cannot start without it. Plug the stick in and press Look again.' }
    if (-not (Test-Path -LiteralPath $root)) { New-Item -ItemType Directory -Force -Path $root | Out-Null }
    # Fresh = the window's "Start fresh": a new folder even when this pair has one (two look-alike disks without a
    # serial can match an old copy folder: VM run 1, 3 Dec)
    $folder = ''
    if (-not [bool]$script:Wj.Fresh) { $folder = Find-EffigiCopyFolder -Root $root -Old $old -New $new }
    if ($newImg -and -not (Test-Path -LiteralPath $new.ImageFile)) { $folder = '' }   # the image is gone: nothing to go on in
    $resumed = [bool]$folder
    if (-not $newSame) { Exit-EfJob 'failed' ('Disk ' + $new.Number + ' is not the To disk that was picked. Nothing was done.') }
    if (-not $folder) { $folder = New-EffigiCopyFolder -Root $root -Old $old -New $new }
    $script:LogFile = Join-Path $folder 'effigi.log'
    $script:St.Folder = $folder
    Write-Log ('START phase ' + $phase + $(if ($resumed) { ', going on in this folder' } else { '' }) + '. Old: disk ' + $old.Number + ' ' + $old.Model + ' ' + $old.Serial + ' ' + $old.Size + ' bytes ' + $old.Style + '. New: disk ' + $new.Number + ' ' + $new.Model + ' ' + $new.Serial + ' ' + $new.Size + ' bytes.')
    foreach ($k in @('Ddrescue', 'Sgdisk', 'NtfsCat', 'NtfsCluster')) { if ($tools.$k) { Write-Log ('tool ' + $k + ' ' + $tools.$k + ' sha256 ' + (Get-FileHash -Algorithm SHA256 -LiteralPath $tools.$k).Hash) } }
    $why = @(Test-EffigiNewDisk -Old $old -New $new)
    if ($why.Count) { Exit-EfJob 'failed' ($why -join ' ') }
    $real = @($old); if (-not $newImg) { $real += $new }   # an image target is checked once it is made
    foreach ($d in $real) { $w = Test-EffigiStillSame $d; if ($w) { Exit-EfJob 'failed' $w } }

    # ---- /dev/sdX of both, checked before every run (563A)
    $script:St.Phase = 'Checking that the disks are the ones you picked'; Write-Status -Force
    foreach ($d in $real) {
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
            if (@(Get-ChildItem -LiteralPath $tb -Directory -ErrorAction SilentlyContinue | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName ('effigi-' + $(if ($d -eq $old) { 'old' } else { 'new' }) + '.txt')) }).Count) { continue }
            if ($d.IsImage) { $b = Backup-IanitorPartTable -Path $d.Target -OutDir $tb -Reason ('Effigi: ' + $pair[1]) -Sgdisk $tools.Sgdisk -SectorSize $d.SectorSize }
            else { $b = Backup-IanitorPartTable -DiskNumber $d.Number -OutDir $tb -Reason ('Effigi: ' + $pair[1]) -Sgdisk $tools.Sgdisk }
            Write-Log ('table backup (' + $pair[1] + '): ' + $b.Message)
            if (-not $b.Ok) { Exit-EfJob 'failed' ('The partition table of disk ' + $d.Number + ' could not be saved: ' + $b.Message + ' Nothing was copied.') }
            [IO.File]::WriteAllText((Join-Path $b.Folder ('effigi-' + $(if ($d -eq $old) { 'old' } else { 'new' }) + '.txt')), $pair[1], (New-Object Text.ASCIIEncoding))
        }
    }

    # ---- the plan ($Bitmap read once and kept: a second run reads it from the folder)
    $script:St.Phase = 'Finding the used space'; Write-Status -Force
    $plan = Get-EffigiPlan -Old $old -New $new -Tools $tools -Folder $folder
    Write-Log ('plan: ' + $plan.Message)
    foreach ($a in $plan.Areas) { Write-Log ('  area ' + $a.Name + ': in ' + $a.InPos + '+' + $a.Size + ' -> out ' + $a.OutPos + ', ' + $a.Note) }
    foreach ($n in $plan.Notes) { Write-Log ('  note: ' + $n) }
    if (-not $plan.Ok) { Exit-EfJob 'failed' $plan.Message }
    $script:St.DomainFile = $plan.DomainFile
    $script:St.Plan = @($plan.Areas | ForEach-Object { @{ Name = $_.Name; InPos = $_.InPos; Size = $_.Size; OutPos = $_.OutPos; Used = $_.Used; Note = $_.Note } })
    [IO.File]::WriteAllText((Join-Path $folder 'plan.json'), (@{ Areas = $script:St.Plan; Notes = @($plan.Notes); RecoveryMove = $plan.RecoveryMove; DomainBytes = $plan.DomainBytes } | ConvertTo-Json -Depth 5), (New-Object Text.ASCIIEncoding))

    # ---- an image target: the room check with the used space now known, then the file is made (or taken again)
    if ($newImg) {
        $script:St.Phase = 'Making the image file'; Write-Status -Force
        $vols = @(Get-EffigiVolumes -FakeJson ([string]$script:Wj.FakeVolumes))
        $vol = Get-EffigiVolumeOf -Path $new.ImageFile -Volumes $vols
        $goingOn = (Test-Path -LiteralPath $new.ImageFile)
        $need = Get-EffigiImageNeed -Old $old -Plan $plan -Format $new.ImageFormat -FileSystem $(if ($vol) { [string]$vol.FileSystem } else { '' })
        Write-Log ('image ' + $new.ImageFile + ': needs ' + $need.Bytes + ' bytes' + $(if ($vol) { ', ' + $vol.Free + ' free on ' + (Get-EfVolumeName $vol) } else { '' }) + $(if ($goingOn) { ', going on in the file there' } else { '' }))
        $why = @(Test-EffigiImageTarget -Old $old -Path $new.ImageFile -Volumes $vols -Need $need.Bytes -GoingOn:$goingOn)
        if ($why.Count) { Exit-EfJob 'failed' (($why -join ' ') + ' Nothing was written.') }
        $made = Open-EffigiImageTarget -Old $old -Path $new.ImageFile
        if ($made -is [string]) { Exit-EfJob 'failed' $made }
        $new = $made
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
                Write-Log ('  exit ' + $code + $(if ($err.Trim()) { ': ' + (($err.Trim() -split "`n") | Select-Object -Last 3) -join ' / ' } else { '' }))
                if ($stopped) { Exit-EfJob 'stopped' 'Stopped. What was copied is kept. To go on, press Go on. The To disk stays hidden from Windows until the copy is finished.' }
                if ($err -match 'imeout') { Exit-EfJob 'quiet' 'The From disk stopped answering. Let it cool, then press Go on: the copy goes on from where it stopped.' }
                if ($code -ne 0) { Exit-EfJob 'failed' ('The copy stopped with an error on ' + $a.Name + '. Open the log for the details, then pick the same two disks again to go on.') }
            }
        }
        $p = Update-Progress $plan $map
        Write-Log ('copy done: ' + $p.Rescued + ' bytes copied, ' + $p.Bad + ' bytes unreadable, ' + $p.Todo + ' bytes not tried')
        if ($phase -eq 'copy') { Exit-EfJob 'done' ((Format-EfSize $p.Rescued) + ' copied.' + $(if ([long]$p.Bad -gt 0) { ' ' + (Format-EfSize $p.Bad) + ' could not be read.' } else { '' })) }
    }

    # ---- after the copy (on the new disk only)
    $script:St.Phase = 'Getting ready to copy'; $script:St.Area = ''; Write-Status -Force
    $steps = Invoke-EffigiAfter -Old $old -New $new -Plan $plan -Tools $tools -Folder $folder -Map $map -Log { param($s) Write-Log $s }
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
    try { Close-EfImages } catch { }
    $script:St.State = 'failed'; $script:St.Message = ('The copy stopped with an error: ' + ([string]$_.Exception.Message).TrimEnd('.') + '. Open the log for the details.'); Write-Status -Force
    exit 1
}
