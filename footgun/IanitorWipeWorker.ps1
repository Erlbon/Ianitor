<#
  IanitorWipeWorker.ps1 - Viper's worker: ONE wipe of ONE disk, in its own hidden PowerShell process, so the window
  stays responsive and several disks can be wiped at once (136B).

  Started by ianitor-footgun.ps1 with -Job <file.json>. It talks back through two small files:
    StatusPath  JSON it rewrites about twice a second: State (preparing, writing, erasing, checking, done, failed,
                stopped), Phase, Pct, Done, Total, Speed, Eta, Message, CanStop, Cert, Result
    StopPath    if this file appears, an overwrite stops at the next block (a firmware erase cannot be stopped once the
                drive has it; the window hides Stop then)
  It writes the certificate (the wipe log on the stick) when it starts (Result RUNNING, so a power cut still leaves a
  record) and again at the end, whatever happened.

  Safety in here, again, right before anything is written: the disk number must still be the same disk (unique id,
  serial, size, model, connection and partition layout as confirmed), and it must not have become the stick, the PE's
  source or the running system. The disk must go offline, or nothing is written; the identity is checked once more
  right before the disk is opened. A FAKE job writes only to its test file, never to a device path.
  1426A (4 Dec 2026): the worker writes the disk suite's "in use" note (IanitorDiskShared.ps1: Viper is wiping this
  disk) when it starts and removes it when it ends, whatever happened; a disk another tool is using is NOT wiped, checked
  at the start and again with each same-disk check (also the last one, right before the disk is opened).
#>
param([Parameter(Mandatory = $true)][string]$Job)

$PSDefaultParameterValues['ConvertFrom-Json:DateKind'] = 'String'   # PowerShell 7 turns ISO times in JSON into DateTime; keep them as text, as 5.1 does (5.1 ignores this)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\IanitorWipe.ps1"

$J = Get-Content -LiteralPath $Job -Raw | ConvertFrom-Json
$script:St = [ordered]@{ State = 'preparing'; Phase = 'Getting ready'; Pct = 0; Done = 0; Total = 0; Speed = 0; Eta = -1
                         Message = ''; CanStop = $true; Cert = [string]$J.CertPath; Result = ''; Refused = $false; Updated = '' }
$script:LastStatus = [DateTime]::MinValue
$script:Log = New-Object System.Collections.Generic.List[string]
$script:Started = Get-Date

function Write-Status([switch]$Force) {
    $now = Get-Date
    if (-not $Force -and ($now - $script:LastStatus).TotalMilliseconds -lt 400) { return }
    $script:LastStatus = $now
    $script:St.Updated = $now.ToString('o')
    $tmp = $J.StatusPath + '.tmp'
    try {
        ($script:St | ConvertTo-Json -Compress) | Set-Content -LiteralPath $tmp -Encoding ASCII
        Move-Item -LiteralPath $tmp -Destination $J.StatusPath -Force
    } catch { }
}

function Add-Log([string]$Text) { $script:Log.Add(((Get-Date -Format 'HH:mm:ss') + '  ' + $Text)) }

function Test-Stop { return (Test-Path -LiteralPath $J.StopPath) }

# ---------------------------------------------------------------------------
# The certificate (the wipe log on the stick)
# ---------------------------------------------------------------------------

function Get-RunOn {
    $s = ''
    try { $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop; $s = ([string]$cs.Manufacturer + ' ' + [string]$cs.Model).Trim() } catch { }
    try { $b = Get-CimInstance Win32_BIOS -ErrorAction Stop; if ($b.SerialNumber) { $s += ', serial ' + ([string]$b.SerialNumber).Trim() } } catch { }
    return $s
}
$script:RunOn = Get-RunOn

function Write-Certificate([string]$Result) {
    $L = New-Object System.Collections.Generic.List[string]
    $L.Add('FOOTGUN WIPE CERTIFICATE - IanitorPE rescue stick')
    $L.Add('==============================================')
    $L.Add('Result:          ' + $Result)
    $L.Add('')
    $L.Add('THE DISK')
    $L.Add('  Model:         ' + $J.Model)
    $L.Add('  Serial:        ' + $(if ($J.Serial) { $J.Serial } else { '(the disk reports none)' }))
    $L.Add('  Size:          ' + (Format-FgSize ([double]$J.Size)) + ' (' + (Format-FgNum ([double]$J.Size)) + ' bytes)')
    $L.Add('  Connection:    ' + $J.Bus + $(if ($J.Media) { ', ' + $J.Media } else { '' }))
    $L.Add('  Disk number:   ' + $J.DiskNumber + ' (at the time of the wipe)')
    if ($J.UniqueId) { $L.Add('  Unique id:     ' + $J.UniqueId) }
    $L.Add('  Before:        ' + $J.PartitionsText)
    foreach ($w in @($J.WindowsText)) { if ($w) { $L.Add('  Windows found: ' + $w) } }
    $L.Add('')
    $L.Add('THE WIPE')
    $L.Add('  Method:        ' + (Get-FgMethodName $J.Method) + '  [' + $J.Method + ']')
    if ($J.Method -eq 'random-ssd') { $L.Add('  Spare cells:   NOT reached. The drive refused its own erase; an overwrite reaches every sector Windows can see, not the drive''s spare cells.') }
    if (Test-FgFirmwareMethod $J.Method) { $L.Add('  How:           the drive was told to erase itself; Viper cannot see inside the drive, so the check below is what proves it.') }
    if ($J.Method -like 'ata-secure*') { $L.Add('  Temporary drive password (only needed if the erase did not finish): ' + $J.AtaPassword) }
    $L.Add('  Hidden areas:  ' + $J.HiddenText)
    $L.Add('  Confirmed by:  typing ' + $(if ($J.CodeFromSerial) { 'the last 6 characters of the serial' } else { 'a random code shown on screen' }) + ' (' + $J.Code + '), then a 10-second countdown')
    $L.Add('  Started:       ' + $script:Started.ToString('yyyy-MM-dd HH:mm:ss'))
    if ($Result -ne 'RUNNING') {
        $end = Get-Date
        $L.Add('  Finished:      ' + $end.ToString('yyyy-MM-dd HH:mm:ss') + '  (took ' + (Format-FgDuration ($end - $script:Started).TotalSeconds) + ')')
    }
    $L.Add('')
    $L.Add('THE CHECK')
    foreach ($c in $script:CheckLines) { $L.Add('  ' + $c) }
    if ($script:CheckLines.Count -eq 0) { $L.Add('  (not run yet)') }
    $L.Add('')
    $L.Add('WHAT HAPPENED')
    foreach ($logLine in $script:Log) { $L.Add('  ' + $logLine) }   # not $l: PowerShell names ignore case, $l is $L
    $L.Add('')
    $L.Add('Run on:          ' + $script:RunOn)
    $L.Add('Tool:            Viper, part of Ianitor. The random data cannot be recreated: its key existed only in memory.')
    if ($J.Fake) { $L.Add('TEST RUN:        the target was a test file, not a disk: ' + $J.Path) }
    $body = ($L -join "`r`n")
    $sha = New-Object System.Security.Cryptography.SHA256Managed
    $hash = ($sha.ComputeHash([System.Text.Encoding]::ASCII.GetBytes($body)) | ForEach-Object { $_.ToString('x2') }) -join ''
    $body += "`r`n" + 'Fingerprint (SHA-256) of everything above this line: ' + $hash + '. If any text above is changed, the fingerprint no longer matches.' + "`r`n"
    try {
        $dir = Split-Path -Parent $J.CertPath; if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        [System.IO.File]::WriteAllText($J.CertPath, $body, [System.Text.Encoding]::ASCII)
    } catch { $script:St.Message = 'The certificate could not be written: ' + $_.Exception.Message }
}

$script:CheckLines = New-Object System.Collections.Generic.List[string]

function Complete-Wipe([string]$State, [string]$Result, [string]$Message) {
    $script:St.State = $State; $script:St.Result = $Result; $script:St.Message = $Message; $script:St.CanStop = $false
    Add-Log $Message
    Write-Certificate $Result
    Clear-InUse
    Write-Status -Force
}

# ---------------------------------------------------------------------------
# 1426A: the "in use" note (IanitorDiskShared.ps1, loaded by IanitorWipe.ps1; a build without it has no notes)
# ---------------------------------------------------------------------------

$script:InUseOn = $false
$script:InUseDisk = [pscustomobject]@{ Number = [int]$J.DiskNumber; UniqueId = [string]$J.UniqueId; Serial = [string]$J.Serial }

function Set-InUse {
    if (-not (Get-Command Set-IanitorDiskInUse -ErrorAction SilentlyContinue)) { return }
    try { [void](Set-IanitorDiskInUse -Tool 'footgun' -Doing 'wiping this disk' -Writes $true -Disk $script:InUseDisk); $script:InUseOn = $true }
    catch { Add-Log ('Could not write the "in use" note: ' + $_.Exception.Message) }
}

function Clear-InUse {
    if (-not $script:InUseOn) { return }
    try { Clear-IanitorDiskInUse -Tool 'footgun' -Number ([int]$J.DiskNumber) } catch { }
    $script:InUseOn = $false
}

function Test-InUse {
    # '' = no other tool is using the disk; else why it is NOT wiped
    if (-not (Get-Command Get-IanitorInUseText -ErrorAction SilentlyContinue)) { return '' }
    $t = ''
    try { $t = [string](Get-IanitorInUseText -Disk $script:InUseDisk -ForWriting $true -ExceptProcessId $PID) } catch { $t = '' }
    if ($t) { return ('Disk ' + $J.DiskNumber + ': ' + $t + ' NOT WIPED, nothing written.') }
    return ''
}

# ---------------------------------------------------------------------------
# Identity and safety, right before writing
# ---------------------------------------------------------------------------

function Test-StillSameDisk([switch]$IdentityOnly) {
    # 254: the disk under this number must still be the confirmed one: unique id, serial, size, model, bus and the
    # partition layout stored in the job. -IdentityOnly is the last check right before the disk is opened (it is offline
    # by then, so its letters are gone and the stick/source refusals cannot be worked out again; they were checked just
    # before it went offline). 1426A: and no other tool may be using it (test disks too).
    $busy = Test-InUse
    if ($busy) { return $busy }
    if ($J.Fake) { return '' }
    $now = @(Get-FgDisks -NoProbe -NoHive | Where-Object { $_.Number -eq [int]$J.DiskNumber })
    if ($now.Count -eq 0) { return 'Disk ' + $J.DiskNumber + ' is gone. NOT WIPED, nothing written.' }
    $d = $now[0]
    $diff = @()
    if ([string]$d.UniqueId -ne [string]$J.UniqueId) { $diff += 'unique id' }
    if ([string]$d.Serial -ne [string]$J.Serial) { $diff += 'serial' }
    if ([uint64]$d.Size -ne [uint64]$J.Size) { $diff += 'size' }
    if ($J.PSObject.Properties['Model'] -and ([string]$d.Model -ne [string]$J.Model)) { $diff += 'model' }
    if ($J.PSObject.Properties['Bus'] -and ([string]$d.Bus -ne [string]$J.Bus)) { $diff += 'connection' }
    if ($J.PSObject.Properties['Layout'] -and [string]$J.Layout) {
        if ($d.PartsFailed) {
            # an offline disk may not list its partitions; then the layout cannot be compared again (it was just before)
            if ($IdentityOnly) { Add-Log 'The partition layout could not be read again while the disk is offline; it matched just before.' } else { $diff += 'partitions (could not be read)' }
        } elseif ([string]$d.Layout -ne [string]$J.Layout) { $diff += 'partition layout' }
    }
    if ($diff.Count) {
        return ('Disk ' + $J.DiskNumber + ' is not the disk you confirmed any more (' + ($diff -join ', ') + ' changed: a disk was plugged in or out). NOT WIPED, nothing written.')
    }
    if (-not $IdentityOnly -and @($d.Refuse).Count) { return (@($d.Refuse)[0] + ' NOT WIPED, nothing written.') }
    return ''
}

function Set-DiskOffline([bool]$Off) {
    # 254: returns @{ Ok; Why }. Taking the disk offline closes its volumes, so nothing else writes to it while it is
    # wiped; a disk that did not go offline is NOT wiped (the caller stops).
    if ($J.Fake) { return @{ Ok = $true; Why = '' } }
    try {
        if ($Off) {
            $d = Get-Disk -Number $J.DiskNumber -ErrorAction Stop
            if ($d.IsReadOnly) { Set-Disk -Number $J.DiskNumber -IsReadOnly $false -ErrorAction Stop; Add-Log 'Cleared the disk''s read-only flag.' }
            if (-not $d.IsOffline -and $d.OperationalStatus -notmatch 'Offline') { Set-Disk -Number $J.DiskNumber -IsOffline $true -ErrorAction Stop }
            $d2 = Get-Disk -Number $J.DiskNumber -ErrorAction Stop
            if (-not ($d2.IsOffline -or $d2.OperationalStatus -match 'Offline')) { return @{ Ok = $false; Why = 'Windows did not take the disk offline (it still says ' + [string]$d2.OperationalStatus + ').' } }
            Add-Log 'Took the disk offline (its volumes are closed, so nothing else can write to it).'
        } else {
            Set-Disk -Number $J.DiskNumber -IsOffline $false -ErrorAction Stop; Add-Log 'Brought the disk back online.'
        }
        return @{ Ok = $true; Why = '' }
    } catch {
        Add-Log ('Could not change the disk''s online state: ' + $_.Exception.Message)
        return @{ Ok = $false; Why = $_.Exception.Message }
    }
}

function Test-TargetPath {
    # 297: a test (fake) job writes only to a FILE, never to a device path; a real job only to its own disk number
    $p = [string]$J.Path
    $isDevice = ($p -match '^\\\\[.?]\\' -or $p -match 'PhysicalDrive' -or $p -match '^\\\\\?\\GLOBALROOT')
    if ($J.Fake) {
        if (-not $p) { return 'The test job names no target file. NOT WIPED, nothing written.' }
        if ($isDevice) { return ('A test job may only write to a file, and this one names a device (' + $p + '). NOT WIPED, nothing written.') }
        return ''
    }
    if ($p -ne ('\\.\PhysicalDrive' + [int]$J.DiskNumber)) { return ('The job''s target ' + $p + ' is not disk ' + $J.DiskNumber + '. NOT WIPED, nothing written.') }
    return ''
}

# ---------------------------------------------------------------------------
# Overwrite (130B random, 131B DoD 3-pass) and its check (135A)
# ---------------------------------------------------------------------------

function Get-Fill([string]$Pass, $Stream, [uint64]$Index, [byte[]]$Buf, [byte[]]$Zero, [byte[]]$Ones) {
    switch ($Pass) {
        # ",$x" keeps each 16 MB array whole; a bare return would send it out byte by byte (very slow)
        'zero' { return ,$Zero }
        'ones' { return ,$Ones }
        default { Get-FgStreamBlock -Stream $Stream -Index $Index -Out $Buf; return ,$Buf }
    }
}

function Invoke-Overwrite($Fs, [uint64]$Size) {
    $B = 16MB
    $passes = @('random'); if ($J.Method -eq 'dod3') { $passes = @('zero', 'ones', 'random') }
    $stream = New-FgStream -BlockSize $B
    $buf = New-Object byte[] $B; $zero = New-Object byte[] $B; $ones = New-FgFilled -Length $B -Value 0xFF
    $total = [uint64]$Size * [uint64]$passes.Count
    if ($J.FullCheck) { $total += $Size }
    $script:St.Total = $total
    $doneAll = [uint64]0; $t0 = Get-Date
    $pi = 0
    foreach ($pass in $passes) {
        $pi++
        $script:St.State = 'writing'
        $what = switch ($pass) { 'zero' { 'zeros' } 'ones' { 'ones (FF)' } default { 'random data' } }
        $script:St.Phase = 'Writing ' + $what + $(if ($passes.Count -gt 1) { ' (pass ' + $pi + ' of ' + $passes.Count + ')' } else { '' })
        Add-Log ('Pass ' + $pi + ': writing ' + $what + ' over all ' + (Format-FgNum ([double]$Size)) + ' bytes.')
        $Fs.Position = 0
        $pos = [uint64]0; $k = [uint64]0
        while ($pos -lt $Size) {
            if (Test-Stop) { return 'stopped' }
            $n = [int][Math]::Min([uint64]$B, $Size - $pos)
            $data = Get-Fill $pass $stream $k $buf $zero $ones
            $Fs.Write($data, 0, $n)
            $pos += [uint64]$n; $k++; $doneAll += [uint64]$n
            $el = ((Get-Date) - $t0).TotalSeconds
            $script:St.Done = $doneAll; $script:St.Pct = [int][Math]::Floor($doneAll * 100.0 / $total)
            if ($el -gt 0.5) { $script:St.Speed = [int]($doneAll / $el / 1MB); $script:St.Eta = [int](($total - $doneAll) / ($doneAll / $el)) }
            Write-Status
        }
        $Fs.Flush()
        Add-Log ('Pass ' + $pi + ' done.')
    }
    # the check: the sample always, every sector when ticked; both against the last pass (random)
    $script:St.State = 'checking'; $script:St.CanStop = $true
    $rd = New-Object byte[] $B
    $plan = Get-FgSamplePlan -Size $Size
    $script:St.Phase = 'Checking a sample (' + $plan.Count + ' places)'; Write-Status -Force
    $bad = 0
    foreach ($o in $plan) {
        if (Test-Stop) { return 'stopped' }
        $len = [int][Math]::Min([uint64]1MB, $Size - $o)
        $k = [uint64][Math]::Floor($o / $B); $within = [int]($o - $k * $B)
        Get-FgStreamBlock -Stream $stream -Index $k -Out $buf
        $Fs.Position = [int64]$o; $got = Read-Exact $Fs $rd $len
        $exp = New-Object byte[] $len; [Array]::Copy($buf, $within, $exp, 0, $len)
        if ($got -ne $len -or -not (Test-FgSame $rd $exp $len)) { $bad++ }
    }
    if ($bad -eq 0) { $script:CheckLines.Add('Sample: ' + $plan.Count + ' places of 1 MB spread over the whole disk read back exactly as written. PASSED.') }
    else { $script:CheckLines.Add('Sample: ' + $bad + ' of ' + $plan.Count + ' places did NOT read back as written. FAILED.') }
    Add-Log ('Sample check: ' + ($plan.Count - $bad) + ' of ' + $plan.Count + ' places matched.')
    if ($J.FullCheck) {
        $script:St.Phase = 'Checking every sector'
        $Fs.Position = 0; $pos = [uint64]0; $k = [uint64]0; $badBlocks = 0
        while ($pos -lt $Size) {
            if (Test-Stop) { return 'stopped' }
            $n = [int][Math]::Min([uint64]$B, $Size - $pos)
            Get-FgStreamBlock -Stream $stream -Index $k -Out $buf
            $got = Read-Exact $Fs $rd $n
            if ($got -ne $n -or -not (Test-FgSame $rd $buf $n)) { $badBlocks++ }
            $pos += [uint64]$n; $k++; $doneAll += [uint64]$n
            $el = ((Get-Date) - $t0).TotalSeconds
            $script:St.Done = $doneAll; $script:St.Pct = [int][Math]::Floor($doneAll * 100.0 / $total)
            if ($el -gt 0.5) { $script:St.Speed = [int]($doneAll / $el / 1MB); $script:St.Eta = [int](($total - $doneAll) / ($doneAll / $el)) }
            Write-Status
        }
        if ($badBlocks -eq 0) { $script:CheckLines.Add('Full: every sector read back exactly as written. PASSED.') }
        else { $script:CheckLines.Add('Full: ' + $badBlocks + ' blocks of 16 MB did NOT read back as written. FAILED.') }
        Add-Log ('Full check: ' + $badBlocks + ' blocks differed.')
        $bad += $badBlocks
    }
    if ($bad) { return 'checkfailed' }
    return 'ok'
}

function Read-Exact($Fs, [byte[]]$Buf, [int]$Len) {
    $got = 0
    while ($got -lt $Len) { $r = $Fs.Read($Buf, $got, $Len - $got); if ($r -le 0) { break }; $got += $r }
    return $got
}

# ---------------------------------------------------------------------------
# Firmware erase (133A) and its before/after sample (135A)
# ---------------------------------------------------------------------------

function Read-Samples($Fs, [uint64]$Size) {
    $plan = Get-FgSamplePlan -Size $Size
    $sha = New-Object System.Security.Cryptography.SHA256Managed
    $rd = New-Object byte[] 1MB
    $res = @()
    foreach ($o in $plan) {
        $len = [int][Math]::Min([uint64]1MB, $Size - $o)
        $Fs.Position = [int64]$o; $got = Read-Exact $Fs $rd $len
        $res += [pscustomobject]@{ Offset = $o; Hash = [Convert]::ToBase64String($sha.ComputeHash($rd, 0, $got)); Uniform = (Test-FgUniform $rd $got) }
    }
    return $res
}

function Invoke-FakeFirmware($Fs, [uint64]$Size) {
    # test only: pretend to be a drive erasing itself (a few seconds of progress), then put noise or zeros in the file
    if ($J.FakeRefuse) { return @{ Ok = $false; Why = 'The drive refused the command (test: FakeRefuse).' } }
    if ($J.FakeLie) { return @{ Ok = $true } }   # test: a drive that says "done" and erased nothing; the check must catch it
    for ($p = 0; $p -le 100; $p += 10) { $script:St.Pct = 10 + [int]($p * 0.8); $script:St.Phase = 'The drive is erasing itself (' + $p + '%)'; Write-Status -Force; Start-Sleep -Milliseconds 300 }
    $B = 16MB; $Fs.Position = 0; $pos = [uint64]0
    $s = New-FgStream -BlockSize $B; $buf = New-Object byte[] $B; $zero = New-Object byte[] $B; $k = [uint64]0
    while ($pos -lt $Size) {
        $n = [int][Math]::Min([uint64]$B, $Size - $pos)
        if ($J.Method -like '*crypto*' -or $J.Method -eq 'nvme-reinit') { Get-FgStreamBlock -Stream $s -Index $k -Out $buf; $Fs.Write($buf, 0, $n) } else { $Fs.Write($zero, 0, $n) }
        $pos += [uint64]$n; $k++
    }
    $Fs.Flush()
    return @{ Ok = $true }
}

function Wait-Sanitize($H, [string]$Kind) {
    # poll the drive's own progress every 2 s until it says done or failed; no time limit (block erase of a big SSD
    # can take a while), but a drive that stops answering for 10 minutes is reported
    $silent = 0
    while ($true) {
        Start-Sleep -Seconds 2
        if ($Kind -eq 'nvme') { $s = Get-FgNvmeSanitizeStatus -Handle $H } else { $s = Get-FgAtaSanitizeStatus -Handle $H }
        if (-not $s.Ok) { $silent += 2; if ($silent -ge 600) { return @{ Ok = $false; Why = 'The drive stopped answering about its progress for 10 minutes.' } }; continue }
        $silent = 0
        if ($s.Failed) { return @{ Ok = $false; Why = 'The drive reports that its sanitize FAILED.' } }
        if ($s.Done -and -not $s.InProgress) { return @{ Ok = $true } }
        $script:St.Pct = 10 + [int]($s.Pct * 0.8); $script:St.Phase = 'The drive is erasing itself (' + $s.Pct + '%)'
        $el = ((Get-Date) - $script:Started).TotalSeconds; if ($s.Pct -gt 2) { $script:St.Eta = [int]($el * (100 - $s.Pct) / $s.Pct) }
        Write-Status
    }
}

function Invoke-Firmware($H, [uint64]$Size) {
    $m = $J.Method
    Add-Log ('Sending the drive its own erase: ' + (Get-FgMethodName $m) + '.')
    $script:St.State = 'erasing'; $script:St.CanStop = $false; $script:St.Phase = 'The drive is erasing itself'; $script:St.Pct = 10
    Write-Status -Force
    switch ($m) {
        'nvme-sanitize-crypto' { $r = Start-FgNvmeSanitize -Handle $H -Kind crypto; if (-not $r.Ok) { return @{ Ok = $false; Why = 'The drive refused its own erase (Sanitize): ' + (Get-FgErrorText $r.Err) + ' (status ' + $r.ReturnStatus + '). The disk is NOT wiped.' } }; return (Wait-Sanitize $H 'nvme') }
        'nvme-sanitize-block'  { $r = Start-FgNvmeSanitize -Handle $H -Kind block;  if (-not $r.Ok) { return @{ Ok = $false; Why = 'The drive refused its own erase (Sanitize): ' + (Get-FgErrorText $r.Err) + ' (status ' + $r.ReturnStatus + '). The disk is NOT wiped.' } }; return (Wait-Sanitize $H 'nvme') }
        'nvme-format-crypto'   { $r = Invoke-FgNvmeFormat -Handle $H -Kind crypto -Flbas ([int]$J.Flbas); if (-not $r.Ok) { return @{ Ok = $false; Why = 'The drive refused Format (' + (Get-FgErrorText $r.Err) + ', status ' + $r.ReturnStatus + ').' } }; return @{ Ok = $true } }
        'nvme-format-erase'    { $r = Invoke-FgNvmeFormat -Handle $H -Kind erase -Flbas ([int]$J.Flbas);  if (-not $r.Ok) { return @{ Ok = $false; Why = 'The drive refused Format (' + (Get-FgErrorText $r.Err) + ', status ' + $r.ReturnStatus + ').' } }; return @{ Ok = $true } }
        'nvme-reinit'          { $r = Invoke-FgReinitializeMedia -Handle $H; if (-not $r.Ok) { return @{ Ok = $false; Why = 'Windows could not pass the crypto erase on (' + (Get-FgErrorText $r.Err) + ').' } }; return @{ Ok = $true } }
        'ata-sanitize-crypto'  { $r = Start-FgAtaSanitize -Handle $H -Kind crypto; if (-not $r.Ok) { return @{ Ok = $false; Why = 'The drive refused its own erase (Sanitize) (status ' + $r.Status + ', error ' + $r.Error + '). The disk is NOT wiped.' } }; return (Wait-Sanitize $H 'ata') }
        'ata-sanitize-block'   { $r = Start-FgAtaSanitize -Handle $H -Kind block;  if (-not $r.Ok) { return @{ Ok = $false; Why = 'The drive refused its own erase (Sanitize) (status ' + $r.Status + ', error ' + $r.Error + '). The disk is NOT wiped.' } }; return (Wait-Sanitize $H 'ata') }
        { $_ -like 'ata-secure*' } {
            $mins = [int]$J.EraseMinutes; if ($mins -le 0) { $mins = 120 }
            $script:St.Phase = 'The drive is erasing itself (it does not report progress; it said about ' + $mins + ' minutes)'
            $script:St.Eta = $mins * 60; Write-Status -Force
            $r = Invoke-FgAtaSecureErase -Handle $H -Enhanced:($m -eq 'ata-secure-enhanced') -Password $J.AtaPassword -TimeoutSec ([Math]::Max(600, $mins * 60 * 2))
            if (-not $r.Ok) {
                $why = 'The drive refused Secure Erase at "' + $r.Step + '" (status ' + $r.Status + ').'
                if ($r.PasswordSet) {
                    if (Unlock-FgAtaPassword -Handle $H -Password $J.AtaPassword) { $why += ' The temporary password was removed again.' }
                    else { $why += ' The drive is now locked with the password "' + $J.AtaPassword + '" (also written in the certificate). You need this password to use the disk again. Keep it.' }
                }
                return @{ Ok = $false; Why = $why }
            }
            return @{ Ok = $true }
        }
    }
    return @{ Ok = $false; Why = 'Unknown method ' + $m }
}

# ---------------------------------------------------------------------------
# Run
# ---------------------------------------------------------------------------

$fs = $null; $h = $null
try {
    Add-Log ('Viper started: ' + (Get-FgMethodName $J.Method) + $(if ($J.FullCheck) { ', full check ticked' } else { '' }) + '.')
    Write-Certificate 'RUNNING (if this line is still here, the wipe never finished: treat the disk as NOT wiped)'
    Write-Status -Force
    # 1426A: another tool on this disk? Asked before the note is written (a note of an earlier Viper run on the same
    # disk has the same file name) and again after it (two tools starting at once both see each other and both stop)
    $why = Test-InUse
    if ($why) { $script:CheckLines.Add('Not run: nothing was written.'); Complete-Wipe -State 'failed' 'NOT WIPED' $why; exit 1 }
    Set-InUse
    $why = Test-TargetPath
    if ($why) { $script:CheckLines.Add('Not run: nothing was written.'); Complete-Wipe -State 'failed' 'NOT WIPED' $why; exit 1 }
    $why = Test-StillSameDisk
    if ($why) { $script:CheckLines.Add('Not run: nothing was written.'); Complete-Wipe -State 'failed' 'NOT WIPED' $why; exit 1 }
    if ($J.IdWeak) { Add-Log 'This disk reports no serial and no unique id: it was matched by model, connection, size and partition layout, checked again right before it was opened.' }
    $off = Set-DiskOffline $true
    if (-not $off.Ok) {
        [void](Set-DiskOffline $false)
        $script:CheckLines.Add('Not run: nothing was written.')
        Complete-Wipe -State 'failed' 'NOT WIPED' ('The disk could not be taken offline (' + $off.Why + '), so other programs could still write to it. NOT WIPED, nothing written.')
        exit 1
    }
    # 254: the last check, right before the disk is opened
    $why = Test-StillSameDisk -IdentityOnly
    if ($why) { [void](Set-DiskOffline $false); $script:CheckLines.Add('Not run: nothing was written.'); Complete-Wipe -State 'failed' 'NOT WIPED' $why; exit 1 }
    $size = [uint64]$J.Size
    if ($J.Fake) {
        if (-not (Test-Path -LiteralPath $J.Path)) { $f = [System.IO.File]::Create($J.Path); $f.SetLength([int64]$size); $f.Dispose() }
        $h = Open-FgDevice -Path $J.Path
    } else {
        $h = Open-FgDevice -Path $J.Path
        $len = Get-FgDiskLength -Handle $h
        if ($len -gt 0 -and $len -ne $size) { Add-Log ('Windows now reports ' + (Format-FgNum ([double]$len)) + ' bytes (the card said ' + (Format-FgNum ([double]$size)) + '); the wipe uses the new size.'); $size = $len }
    }
    $fs = New-Object System.IO.FileStream($h, [System.IO.FileAccess]::ReadWrite, 1, $false)
    if (Test-FgFirmwareMethod $J.Method) {
        $script:St.Phase = 'Reading a sample before the erase'; Write-Status -Force
        $before = Read-Samples $fs $size
        if (Test-Stop) { [void](Set-DiskOffline $false); Complete-Wipe -State 'stopped' 'STOPPED BEFORE ANYTHING WAS WRITTEN' 'Stopped before the drive was told to erase. Nothing was changed.'; exit 0 }
        if ($J.Fake) { $r = Invoke-FakeFirmware $fs $size } else { $r = Invoke-Firmware $h $size }
        if (-not $r.Ok) {
            $script:CheckLines.Add('Not run: the erase did not happen.')
            [void](Set-DiskOffline $false)
            $script:St.Refused = $true
            Complete-Wipe -State 'failed' 'NOT WIPED (the drive refused its own erase)' $r.Why
            exit 1
        }
        Add-Log 'The drive says the erase is done.'
        $script:St.State = 'checking'; $script:St.Phase = 'Reading the same sample after the erase'; $script:St.Pct = 92; Write-Status -Force
        # a fresh handle, so nothing cached from before can answer
        $fs.Dispose(); $h.Dispose(); $h = Open-FgDevice -Path $J.Path; $fs = New-Object System.IO.FileStream($h, [System.IO.FileAccess]::ReadWrite, 1, $false)
        $after = Read-Samples $fs $size
        $meaningful = 0; $unchanged = 0
        for ($i = 0; $i -lt $before.Count; $i++) {
            if ($before[$i].Uniform) { continue }
            $meaningful++
            if ($before[$i].Hash -eq $after[$i].Hash) { $unchanged++ }
        }
        if ($meaningful -eq 0) {
            $script:CheckLines.Add('Sample: all ' + $before.Count + ' places were already empty before the erase, so the check cannot tell; the drive reported success.')
        } elseif ($unchanged -eq 0) {
            $script:CheckLines.Add('Sample: ' + $meaningful + ' of ' + $before.Count + ' places held data before the erase; none of them came back unchanged. PASSED.')
        } else {
            $script:CheckLines.Add('Sample: ' + $unchanged + ' of ' + $meaningful + ' places that held data came back UNCHANGED. FAILED: the drive did not really erase.')
        }
        Add-Log ('Sample check: ' + $meaningful + ' places held data, ' + $unchanged + ' unchanged.')
        [void](Set-DiskOffline $false)
        if ($unchanged -gt 0) { Complete-Wipe -State 'failed' 'NOT WIPED (the check found old data)' 'The drive said it erased, but the check found old data. Treat the disk as NOT wiped.'; exit 1 }
        $script:St.Pct = 100
        Complete-Wipe -State 'done' 'WIPED' ('Wiped in ' + (Format-FgDuration ((Get-Date) - $script:Started).TotalSeconds) + '. ' + $script:CheckLines[0])
        exit 0
    }
    $res = Invoke-Overwrite $fs $size
    $fs.Flush()
    [void](Set-DiskOffline $false)
    switch ($res) {
        'stopped' { $script:CheckLines.Add('Not run: stopped.'); Complete-Wipe -State 'stopped' 'STOPPED - NOT WIPED' 'Stopped by you. The disk is partly overwritten: treat it as NOT wiped.' }
        'checkfailed' { Complete-Wipe -State 'failed' 'NOT WIPED (the check failed)' 'The check found places that did not read back as written. The disk may be failing. Treat it as NOT wiped.' }
        default { $script:St.Pct = 100; Complete-Wipe -State 'done' 'WIPED' ('Wiped in ' + (Format-FgDuration ((Get-Date) - $script:Started).TotalSeconds) + '. ' + $script:CheckLines[0]) }
    }
} catch {
    try { [void](Set-DiskOffline $false) } catch { }
    Complete-Wipe -State 'failed' 'NOT WIPED (an error stopped it)' ('Stopped by an error: ' + $_.Exception.Message)
    exit 1
} finally {
    if ($fs) { try { $fs.Dispose() } catch { } }
    if ($h) { try { $h.Dispose() } catch { } }
    Clear-InUse   # 1426A: also when stopped or failed (Complete-Wipe has usually done it already)
}
