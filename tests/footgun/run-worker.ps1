# run-worker.ps1 - tests IanitorWipeWorker.ps1 on TEST FILES only (never a disk). Each case fills a file with a known
# "old data" text, runs the worker as the window would (a separate hidden PowerShell), then checks the result:
# the old text is gone, the status says what it should, the certificate exists and says the right result.
$ErrorActionPreference = 'Stop'
$here = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'footgun'   # the repo's footgun folder
$out = Join-Path $PSScriptRoot 'out'; New-Item -ItemType Directory -Force -Path $out | Out-Null
# 1426A: the "in use" notes go to a folder of this test (the workers inherit it), never the real one
$env:IANITOR_INUSE_DIR = Join-Path $out 'inuse'
if (Test-Path -LiteralPath $env:IANITOR_INUSE_DIR) { Remove-Item -LiteralPath $env:IANITOR_INUSE_DIR -Recurse -Force }
. (Join-Path $here 'IanitorWipe.ps1')

$size = [uint64](100MB + 3 * 512)   # not a multiple of the 16 MB block, to test the last partial block
$marker = [System.Text.Encoding]::ASCII.GetBytes('OLD DATA - must be gone after the wipe. ')

function New-OldFile([string]$Path) {
    $chunk = New-Object byte[] 1MB
    for ($i = 0; $i -lt $chunk.Length; $i += $marker.Length) { [Array]::Copy($marker, 0, $chunk, $i, [Math]::Min($marker.Length, $chunk.Length - $i)) }
    $fs = [System.IO.File]::Create($Path); $left = $size
    while ($left -gt 0) { $n = [int][Math]::Min([uint64]$chunk.Length, $left); $fs.Write($chunk, 0, $n); $left -= [uint64]$n }
    $fs.Dispose()
}

function Test-MarkerGone([string]$Path) {
    # reads the whole file in 1 MB pieces and looks for the marker text
    $fs = [System.IO.File]::OpenRead($Path); $buf = New-Object byte[] 1MB; $found = 0
    $needle = 'OLD DATA - must be gone'
    while (($n = $fs.Read($buf, 0, $buf.Length)) -gt 0) {
        $s = [System.Text.Encoding]::ASCII.GetString($buf, 0, $n)
        if ($s.Contains($needle)) { $found++ }
    }
    $len = $fs.Length; $fs.Dispose()
    return @{ Found = $found; Length = $len }
}

function Invoke-Case([string]$Name, [string]$Method, [switch]$Full, [switch]$Refuse, [switch]$Lie, [int]$StopAfterMs = 0, [string]$JobPath = '') {
    $target = Join-Path $out ($Name + '.bin'); New-OldFile $target
    # -JobPath: the job names this target instead of the test file (297: a device path must be refused in a test job;
    # the device named does not exist, and the worker must refuse it before it opens anything)
    $jobTarget = $target; if ($JobPath) { $jobTarget = $JobPath }
    $status = Join-Path $out ($Name + '.status.json'); $stop = Join-Path $out ($Name + '.stop'); $cert = Join-Path $out ($Name + '.cert.txt')
    foreach ($p in $status, $stop, $cert) { if (Test-Path $p) { Remove-Item $p -Force } }
    $job = [ordered]@{ Id = $Name; DiskNumber = 9; Path = $jobTarget; Fake = $true; FakeRefuse = [bool]$Refuse; FakeLie = [bool]$Lie; Size = $size
        SectorSize = 512; Method = $Method; FullCheck = [bool]$Full; UniqueId = 'FAKE-9'; Serial = 'TESTSERIAL123456'
        Model = 'Test file disk'; Bus = 'File'; Media = 'HDD'; PartitionsText = '1 partition: T: 100 MB NTFS "old"'
        WindowsText = @('T: "TESTPC"'); HiddenText = 'none (test file)'; Code = '123456'; CodeFromSerial = $true
        AtaPassword = ''; EraseMinutes = 0; Flbas = 0; StatusPath = $status; StopPath = $stop; CertPath = $cert }
    $jobFile = Join-Path $out ($Name + '.job.json'); ($job | ConvertTo-Json) | Set-Content -LiteralPath $jobFile -Encoding ASCII
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' }))
    $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $here 'IanitorWipeWorker.ps1') + '" -Job "' + $jobFile + '"'
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardError = $true
    $t0 = Get-Date
    # -StopAfterMs: the stop flag is there before the first block (100 MB is written in about a second now, too fast to
    # stop by timing); the worker must stop at its first check and say "not wiped"
    if ($StopAfterMs) { Set-Content -LiteralPath $stop -Value 'stop' }
    $p = [System.Diagnostics.Process]::Start($psi)
    # 1426A: while it runs, the worker's own "in use" note is there (Viper, wiping, its process)
    $note = Join-Path $env:IANITOR_INUSE_DIR 'disk9-footgun.json'; $seen = $false
    while (-not $p.HasExited) {
        if (-not $seen -and (Test-Path -LiteralPath $note)) { try { $n = Get-Content -LiteralPath $note -Raw | ConvertFrom-Json; $seen = ($n.Doing -eq 'wiping this disk' -and [bool]$n.Writes -and [int]$n.Pid -eq $p.Id) } catch { } }
        Start-Sleep -Milliseconds 40
    }
    $script:NoteSeen[$Name] = $seen
    $err = $p.StandardError.ReadToEnd(); $p.WaitForExit()
    $secs = ((Get-Date) - $t0).TotalSeconds
    $st = $null; try { $st = Get-Content -LiteralPath $status -Raw | ConvertFrom-Json } catch { }
    $gone = Test-MarkerGone $target
    $certText = ''; if (Test-Path $cert) { $certText = Get-Content -LiteralPath $cert -Raw }
    $certResult = ''; $m = [regex]::Match($certText, 'Result:\s+(.+)'); if ($m.Success) { $certResult = $m.Groups[1].Value.Trim() }
    if ($Full -and $certText -notmatch 'Full: every sector read back exactly as written') { $certResult = 'MISSING FULL CHECK LINE' }
    if ($certText -notmatch 'Fingerprint \(SHA-256\) of everything above this line: [0-9a-f]{64}') { $certResult = 'MISSING HASH LINE' }
    return [pscustomobject]@{ Case = $Name; Exit = $p.ExitCode; State = $st.State; Result = $certResult; OldLeft = $gone.Found
        LengthOk = ($gone.Length -eq [int64]$size); Secs = [Math]::Round($secs, 1); Message = $st.Message; Err = $err.Trim() }
}

$results = @()
$script:NoteSeen = @{}
$results += Invoke-Case 'random' 'random'
$results += Invoke-Case 'random-full' 'random' -Full
$results += Invoke-Case 'dod3' 'dod3'
$results += Invoke-Case 'fw-crypto' 'nvme-sanitize-crypto'
$results += Invoke-Case 'fw-block' 'ata-sanitize-block'
$results += Invoke-Case 'fw-refused' 'nvme-sanitize-crypto' -Refuse
$results += Invoke-Case 'stopped' 'dod3' -StopAfterMs 2500
$results += Invoke-Case 'fw-lies' 'ata-sanitize-crypto' -Lie
$results += Invoke-Case 'fake-device' 'random' -JobPath '\\.\PhysicalDrive97'
# 1426A: the test disk (disk 9, FAKE-9) is in use by another tool (a note with this test's own, live process)
$noteDisk = [pscustomobject]@{ Number = 9; UniqueId = 'FAKE-9'; Serial = 'TESTSERIAL123456' }
$left = @(Get-ChildItem -LiteralPath $env:IANITOR_INUSE_DIR -Filter 'disk*.json' -ErrorAction SilentlyContinue)
$noteFile = Set-IanitorDiskInUse -Tool 'effigi' -Doing 'copying from this disk' -Writes $false -Disk $noteDisk
$results += Invoke-Case 'in-use' 'random'
Remove-Item -LiteralPath $noteFile -Force
# a note for the same number but another disk (another unique id) does not stop it
$noteFile = Set-IanitorDiskInUse -Tool 'effigi' -Doing 'copying from this disk' -Writes $false -Disk ([pscustomobject]@{ Number = 9; UniqueId = 'OTHER-DISK'; Serial = '' })
$results += Invoke-Case 'in-use-other' 'random'
Remove-Item -LiteralPath $noteFile -Force

$expect = @{
    'random'      = @{ State = 'done';    Result = 'WIPED'; Old = 0 }
    'random-full' = @{ State = 'done';    Result = 'WIPED'; Old = 0 }
    'dod3'        = @{ State = 'done';    Result = 'WIPED'; Old = 0 }
    'fw-crypto'   = @{ State = 'done';    Result = 'WIPED'; Old = 0 }
    'fw-block'    = @{ State = 'done';    Result = 'WIPED'; Old = 0 }
    'fw-refused'  = @{ State = 'failed';  Result = 'NOT WIPED (the drive refused its own erase)'; Old = -1 }
    'stopped'     = @{ State = 'stopped'; Result = 'STOPPED - NOT WIPED'; Old = -1 }
    'fw-lies'     = @{ State = 'failed';  Result = 'NOT WIPED (the check found old data)'; Old = -1 }
    'fake-device' = @{ State = 'failed';  Result = 'NOT WIPED'; Old = -1 }
    'in-use'      = @{ State = 'failed';  Result = 'NOT WIPED'; Old = -1; Message = 'In use: Effigi is copying from this disk'; OldKept = $true }
    'in-use-other' = @{ State = 'done';   Result = 'WIPED'; Old = 0 }
}
$fail = 0
foreach ($r in $results) {
    $e = $expect[$r.Case]
    $ok = ($r.State -eq $e.State -and $r.Result -eq $e.Result -and $r.LengthOk -and ($e.Old -lt 0 -or $r.OldLeft -eq $e.Old))
    if ($e.Message -and ([string]$r.Message).IndexOf($e.Message) -lt 0) { $ok = $false }
    if ($e.OldKept -and $r.OldLeft -le 0) { $ok = $false }   # refused before anything was written
    if (-not $ok) { $fail++ }
    '{0,-12} {1,-5} state={2,-8} result="{3}" oldLeft={4} length={5} {6}s  {7}' -f $r.Case, $(if ($ok) { 'PASS' } else { 'FAIL' }), $r.State, $r.Result, $r.OldLeft, $r.LengthOk, $r.Secs, $r.Message
    if ($r.Err) { '   stderr: ' + $r.Err }
}
# 1426A: every worker removed its own note at the end (done, failed, stopped, refused)
$notes = @(Get-ChildItem -LiteralPath $env:IANITOR_INUSE_DIR -Filter 'disk*.json' -ErrorAction SilentlyContinue)
$ok = ($left.Count -eq 0 -and $notes.Count -eq 0)
if (-not $ok) { $fail++ }
'{0,-12} {1,-5} notes left after the earlier cases {2}, at the end {3}' -f 'in-use-note', $(if ($ok) { 'PASS' } else { 'FAIL' }), $left.Count, $notes.Count
# the note was there while the longer wipes ran (dod3 and the firmware cases take seconds); the refused one wrote none
$ok = ($script:NoteSeen['dod3'] -and $script:NoteSeen['fw-crypto'] -and -not $script:NoteSeen['in-use'])
if (-not $ok) { $fail++ }
'{0,-12} {1,-5} note seen while wiping: dod3 {2}, fw-crypto {3}; in-use (refused) {4}' -f 'in-use-own', $(if ($ok) { 'PASS' } else { 'FAIL' }), $script:NoteSeen['dod3'], $script:NoteSeen['fw-crypto'], $script:NoteSeen['in-use']
if ($fail) { "$fail FAILED"; exit 1 } else { 'ALL PASS' }
