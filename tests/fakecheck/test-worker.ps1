# test-worker.ps1 - runs IanitorFakeCheckWorker.ps1 end to end on test-FILE drives (never a real disk): probe, fill,
# fix (diskpart is not run for a test drive), restore from a journal, and the guard that a test job without a test
# file is refused. Everything is in a new folder under the system temp folder, removed at the end. Exit 0 = all passed.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$worker = Join-Path $repo 'owntools\IanitorFakeCheckWorker.ps1'
. (Join-Path $repo 'owntools\IanitorFakeCheck.ps1')
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('ianitor-fakecheck-worker-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
[void](New-Item -ItemType Directory -Path $tmp)
# 1426A: the "in use" notes go to this test's own folder (the workers inherit it)
$env:IANITOR_INUSE_DIR = Join-Path $tmp 'inuse'
$script:fail = 0; $script:ok = 0
function Check([string]$Name, [bool]$Pass, [string]$Detail = '') {
    if ($Pass) { $script:ok++; '{0,-4} {1}' -f 'OK', $Name } else { $script:fail++; '{0,-4} {1}  {2}' -f 'FAIL', $Name, $Detail }
}
function New-TestFile([string]$Name, [int64]$Bytes) {
    $p = Join-Path $tmp $Name; $b = New-Object byte[] $Bytes; (New-Object System.Random 3).NextBytes($b); [System.IO.File]::WriteAllBytes($p, $b); return $p
}
function Invoke-Job($Job) {
    $n = [guid]::NewGuid().ToString('N').Substring(0, 6)
    $Job.StatusPath = Join-Path $tmp ('status-' + $n + '.json'); $Job.StopPath = Join-Path $tmp ('stop-' + $n + '.flag')
    $Job.ReportDir = Join-Path $tmp 'reports'
    $jp = Join-Path $tmp ('job-' + $n + '.json'); ($Job | ConvertTo-Json -Depth 8) | Set-Content -LiteralPath $jp -Encoding ASCII
    & (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -NoProfile -ExecutionPolicy Bypass -File $worker -Job $jp | Out-Null
    return (Get-Content -LiteralPath $Job.StatusPath -Raw | ConvertFrom-Json)
}

try {
    # probe a "2 TB" stick that wraps at 64 MB
    $f = New-TestFile 'wrap.bin' 64MB; $h0 = (Get-FileHash $f).Hash
    $drive = @{ Number = 3; Serial = '4C5300012309'; Size = [int64]2000398934016; UniqueId = ''; Model = 'test'; Bus = 'USB'; Letter = 'F' }
    $wlog = Join-Path $tmp 'worker-wrap.log'
    $s = Invoke-Job @{ Mode = 'probe'; Drive = $drive; FakeMode = $true; Fake = @{ File = $f; Real = 64MB; Module = 64MB; Cache = 0 }; JournalPath = (Join-Path $tmp 'j-wrap.bin'); WorkerLog = $wlog; RunOn = 'Test PC' }
    Check 'worker probe: done, FAKE, 64 MB real' ($s.State -eq 'done' -and $s.Result.Verdict -eq 'fake' -and [int64]$s.Result.Real -eq 64MB) ($s.State + ' ' + $s.Message)
    # finding 2-3 (3 Dec round): places counted, a log line per step, the run-on from the job (no WMI in the worker)
    Check 'worker probe: places done / expected in the status' ([int]$s.Done -gt 0 -and [int]$s.Of -ge [int]$s.Done -and [int]$s.Pid -gt 0) ('Done ' + $s.Done + ' Of ' + $s.Of)
    $lt = ''; if (Test-Path -LiteralPath $wlog) { $lt = Get-Content -LiteralPath $wlog -Raw }
    Check 'worker probe: log has start, probe returned, closing, report, end' ($lt -match 'start: probe' -and $lt -match 'probe returned: fake' -and $lt -match 'closing the drive' -and $lt -match 'report saved' -and $lt -match 'end: done') $lt
    if ($s.Report) { Check 'worker probe: report "Run on" from the job' ((Get-Content -LiteralPath $s.Report -Raw) -match 'Run on:\s+Test PC') }
    Check 'worker probe: test file unchanged' ((Get-FileHash $f).Hash -eq $h0)
    Check 'worker probe: report saved by itself (807B)' ($s.Report -and (Test-Path -LiteralPath $s.Report)) $s.Report
    if ($s.Report) { $t = Get-Content -LiteralPath $s.Report -Raw; Check 'worker probe: report says FAKE and wraps' ($t -match 'VERDICT:\s+FAKE' -and $t -match 'Wraps at') }
    Check 'worker probe: journal removed' (-not (Test-Path -LiteralPath (Join-Path $tmp 'j-wrap.bin')))
    $probe = $s.Result

    # fill a small real stick
    $f2 = New-TestFile 'real.bin' 48MB
    $d2 = @{ Number = 5; Serial = 'SMALL'; Size = [int64]48MB; UniqueId = ''; Model = 'test'; Bus = 'USB'; Letter = 'T' }
    $s = Invoke-Job @{ Mode = 'fill'; Drive = $d2; FakeMode = $true; Fake = @{ File = $f2; Real = 48MB; Module = 0; Cache = 0 }; FileBytes = 4MB; Probe = @{ Verdict = 'real'; Claimed = 48MB; Real = 48MB } }
    Check 'worker fill: done, GOOD, full read-back' ($s.State -eq 'done' -and $s.Result.Verdict -eq 'good' -and $s.Result.FullRead) ($s.State + ' ' + $s.Message)
    Check 'worker fill: speeds in the result' ([double]$s.Result.WriteMBs -gt 0 -and [double]$s.Result.ReadMBs -gt 0)

    # stop a fill: the stop file is there before it starts
    $j = @{ Mode = 'fill'; Drive = $d2; FakeMode = $true; Fake = @{ File = $f2; Real = 48MB; Module = 0; Cache = 0 }; FileBytes = 4MB; Probe = @{ Verdict = 'real' } }
    $n = 'stoptest'; $j.StatusPath = Join-Path $tmp 'status-stop.json'; $j.StopPath = Join-Path $tmp 'stop-stop.flag'; $j.ReportDir = Join-Path $tmp 'reports'
    Set-Content -LiteralPath $j.StopPath -Value 'stop'
    $jp = Join-Path $tmp 'job-stop.json'; ($j | ConvertTo-Json -Depth 8) | Set-Content -LiteralPath $jp -Encoding ASCII
    & (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -NoProfile -ExecutionPolicy Bypass -File $worker -Job $jp | Out-Null
    $s = Get-Content -LiteralPath $j.StatusPath -Raw | ConvertFrom-Json
    Check 'worker fill: Stop gives "stopped"' ($s.State -eq 'stopped') $s.State

    # fix on a test drive: diskpart is not run, the plan is reported
    $s = Invoke-Job @{ Mode = 'fix'; Drive = $drive; FakeMode = $true; Fake = @{ File = $f; Real = 64MB; Module = 64MB; Cache = 0 }; Probe = $probe }
    Check 'worker fix (test drive): plan only, no diskpart' ($s.State -eq 'done' -and $s.Message -match 'diskpart was not run' -and $s.Message -match 'create partition primary size=62') $s.Message

    # restore from an interrupted probe's journal
    $f3 = New-TestFile 'restore.bin' 8MB; $h3 = (Get-FileHash $f3).Hash
    $dev = New-FcFakeDevice -Path $f3 -Claimed 8MB -Real 8MB
    $jpath = Join-Path $tmp 'j-crash.bin'; $J = New-FcJournal -Path $jpath -Claimed 8MB
    Add-FcJournal $J 65536 (Read-FcDevice $dev 65536 4096); Write-FcDevice $dev 65536 (New-Object byte[] 4096)
    Close-FcJournal $J; Close-FcDevice $dev
    $d3 = @{ Number = 7; Serial = 'R'; Size = [int64]8MB; UniqueId = ''; Model = 'test'; Bus = 'USB'; Letter = '' }
    $s = Invoke-Job @{ Mode = 'restore'; Drive = $d3; FakeMode = $true; Fake = @{ File = $f3; Real = 8MB; Module = 0; Cache = 0 }; JournalPath = $jpath }
    Check 'worker restore: done, bytes as before' ($s.State -eq 'done' -and (Get-FileHash $f3).Hash -eq $h3) ($s.State + ' ' + $s.Message)
    Check 'worker restore: journal renamed .done' ((Test-Path -LiteralPath ($jpath + '.done')) -and -not (Test-Path -LiteralPath $jpath))

    # a place that no longer keeps data: the job says how many blocks failed, and the journal stays for another try
    $f5 = New-TestFile 'restore-bad.bin' 8MB
    $dev = New-FcFakeDevice -Path $f5 -Claimed 8MB -Real 8MB
    $jbad = Join-Path $tmp 'j-bad.bin'; $J = New-FcJournal -Path $jbad -Claimed 8MB
    foreach ($o in 65536, 6MB) { Add-FcJournal $J $o (Read-FcDevice $dev $o 4096); Write-FcDevice $dev $o (New-Object byte[] 4096) }
    Close-FcJournal $J; Close-FcDevice $dev
    $fs = [System.IO.File]::Open($f5, 'Open'); $fs.SetLength(4MB); $fs.Dispose()   # it now loses everything past 4 MB
    $s = Invoke-Job @{ Mode = 'restore'; Drive = $d3; FakeMode = $true; Fake = @{ File = $f5; Real = 4MB; Module = 0; Cache = 0 }; JournalPath = $jbad }
    Check 'worker restore: a block that did not go back is a failure with its number' ($s.State -eq 'failed' -and $s.Message -match '^1 of 2 saved blocks did not' -and -not $s.Result.Ok) ($s.State + ' ' + $s.Message)
    Check 'worker restore: the journal stays for another try' ((Test-Path -LiteralPath $jbad) -and -not (Test-Path -LiteralPath ($jbad + '.done')))

    # a fake that wraps, interrupted in the middle of its probe: the files come back, and that counts as done
    $f6 = New-TestFile 'restore-wrap.bin' 8MB; $h6 = (Get-FileHash $f6).Hash
    $dev = New-FcFakeDevice -Path $f6 -Claimed 64MB -Real 8MB -Module 8MB
    $jwrap = Join-Path $tmp 'j-wrapcrash.bin'; $J = New-FcJournal -Path $jwrap -Claimed 64MB; $pat = New-FcPattern
    foreach ($o in 65536, (65536 + 8MB), (65536 + 16MB)) { Add-FcJournal $J $o (Read-FcDevice $dev $o 4096); Write-FcDevice $dev $o (Get-FcPatternBytes $pat $o 4096) }
    Close-FcJournal $J; Close-FcDevice $dev
    $d6 = @{ Number = 8; Serial = 'W'; Size = [int64]64MB; UniqueId = ''; Model = 'test'; Bus = 'USB'; Letter = '' }
    $s = Invoke-Job @{ Mode = 'restore'; Drive = $d6; FakeMode = $true; Fake = @{ File = $f6; Real = 8MB; Module = 8MB; Cache = 0 }; JournalPath = $jwrap }
    Check 'worker restore: a drive that wraps gets its files back and is done' ($s.State -eq 'done' -and (Get-FileHash $f6).Hash -eq $h6) ($s.State + ' ' + $s.Message)

    # guard: a test job with no test file never reaches a real disk
    $s = Invoke-Job @{ Mode = 'probe'; Drive = $drive; FakeMode = $true; Fake = $null; JournalPath = (Join-Path $tmp 'j-none.bin') }
    Check 'worker guard: test job without a test file is refused' ($s.State -eq 'failed' -and $s.Message -match 'never goes to a real disk') $s.Message

    # finding 3: an error nobody caught (here: the journal to put back is missing) still ends in 'failed', never 'running'
    $wlog2 = Join-Path $tmp 'worker-err.log'
    $s = Invoke-Job @{ Mode = 'restore'; Drive = $d2; FakeMode = $true; Fake = @{ File = $f2; Real = 48MB; Module = 0; Cache = 0 }; JournalPath = (Join-Path $tmp 'j-missing.bin'); WorkerLog = $wlog2 }
    Check 'worker: an uncaught error ends in "failed" with the message' ($s.State -eq 'failed' -and $s.Message -match 'stopped on an error') ($s.State + ' ' + $s.Message)
    Check 'worker: the error is in the log' ((Test-Path -LiteralPath $wlog2) -and ((Get-Content -LiteralPath $wlog2 -Raw) -match 'ERROR:'))

    # 1426A: every job above removed its own note at the end (done, stopped, failed, the error trap)
    Check 'worker in use: no note left after the jobs above' (@(Get-ChildItem -LiteralPath $env:IANITOR_INUSE_DIR -Filter 'disk*.json' -ErrorAction SilentlyContinue).Count -eq 0)
    # a drive another tool is using (a note with this test's own live process): nothing is written
    . (Join-Path $repo 'owntools\IanitorDiskShared.ps1')
    $f4 = New-TestFile 'inuse.bin' 64MB; $h4 = (Get-FileHash $f4).Hash
    $note = Set-IanitorDiskInUse -Tool 'effigi' -Doing 'copying from this disk' -Writes $false -Disk ([pscustomobject]@{ Number = 3; UniqueId = ''; Serial = '4C5300012309' })
    $s = Invoke-Job @{ Mode = 'probe'; Drive = $drive; FakeMode = $true; Fake = @{ File = $f4; Real = 64MB; Module = 64MB; Cache = 0 }; JournalPath = (Join-Path $tmp 'j-inuse.bin') }
    Check 'worker in use: refused, says by what, nothing written' ($s.State -eq 'failed' -and $s.Message -match 'Nothing was written\. In use: Effigi is copying from this disk' -and (Get-FileHash $f4).Hash -eq $h4) ($s.State + ' ' + $s.Message)
    Remove-Item -LiteralPath $note -Force
    # the same number, another drive (another serial): not stopped
    $note = Set-IanitorDiskInUse -Tool 'effigi' -Doing 'copying from this disk' -Writes $false -Disk ([pscustomobject]@{ Number = 3; UniqueId = ''; Serial = 'SOMEOTHERDRIVE' })
    $s = Invoke-Job @{ Mode = 'probe'; Drive = $drive; FakeMode = $true; Fake = @{ File = $f4; Real = 64MB; Module = 64MB; Cache = 0 }; JournalPath = (Join-Path $tmp 'j-inuse2.bin') }
    Check 'worker in use: a note for another drive on that number does not stop it' ($s.State -eq 'done') ($s.State + ' ' + $s.Message)
    Remove-Item -LiteralPath $note -Force
    # while a fill runs, its own note is there (the fake check, writing, its process)
    $j = @{ Mode = 'fill'; Drive = $d2; FakeMode = $true; Fake = @{ File = $f2; Real = 48MB; Module = 0; Cache = 0 }; FileBytes = 4MB; Probe = @{ Verdict = 'real' } }
    $j.StatusPath = Join-Path $tmp 'status-note.json'; $j.StopPath = Join-Path $tmp 'stop-note.flag'; $j.ReportDir = Join-Path $tmp 'reports'
    $jp = Join-Path $tmp 'job-note.json'; ($j | ConvertTo-Json -Depth 8) | Set-Content -LiteralPath $jp -Encoding ASCII
    $p = Start-Process -FilePath (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $worker + '"'), '-Job', ('"' + $jp + '"')) -WindowStyle Hidden -PassThru
    $nf = Join-Path $env:IANITOR_INUSE_DIR 'disk5-fakecheck.json'; $seen = $false
    while (-not $p.HasExited) {
        if (-not $seen -and (Test-Path -LiteralPath $nf)) { try { $n = Get-Content -LiteralPath $nf -Raw | ConvertFrom-Json; $seen = ([bool]$n.Writes -and [int]$n.Pid -eq $p.Id -and $n.Doing -like 'filling*') } catch { } }
        Start-Sleep -Milliseconds 30
    }
    Check 'worker in use: its own note while it works, gone at the end' ($seen -and -not (Test-Path -LiteralPath $nf)) ('seen ' + $seen)

    Check 'worker: no stray ".tmp" status file in the current folder' (-not (Test-Path -LiteralPath (Join-Path (Get-Location).Path '.tmp')))
    foreach ($p in @('owntools\IanitorFakeCheckWorker.ps1', 'owntools\ianitor-fakecheck.ps1')) {
        $src = [System.IO.File]::ReadAllText((Join-Path $repo $p)); $e = $null
        [void][System.Management.Automation.Language.Parser]::ParseInput($src, [ref]$null, [ref]$e)
        Check ($p + ': parses, ASCII only') ($e.Count -eq 0 -and -not ($src.ToCharArray() | Where-Object { [int]$_ -gt 126 }))
    }
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
''
('{0} OK, {1} failures' -f $script:ok, $script:fail)
if ($script:fail) { exit 1 } else { exit 0 }
