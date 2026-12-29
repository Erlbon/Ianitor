param([string]$Python)
# Pins ianitor_evtx_dump.py: it reads a binary .evtx WITHOUT the Windows Event Log API (what the Logs window falls
# back to on LiberNT, which cannot read event logs through Get-WinEvent), filters by level and time, and skips records
# it cannot parse instead of failing the whole log. The fixtures are python-evtx's own Apache-2.0 sample logs
# (tests\evtx\SOURCE.txt); system.evtx has a fixed, known set of events, so the counts below are exact. Exit 0 = passed.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$worker = Join-Path $repo 'evtx\ianitor_evtx_dump.py'
$good = Join-Path $PSScriptRoot 'system.evtx'
$bad = Join-Path $PSScriptRoot 'dns_log_malformed.evtx'

$script:Fail = 0
function Check([bool]$C, [string]$What) { if ($C) { Write-Host "  OK   $What" } else { $script:Fail++; Write-Host "  FAIL $What" -ForegroundColor Red } }

if (-not $Python) {
    $eng = [string]$env:IANITOR_PEROXIDE_ENGINE
    if ($eng -and (Test-Path -LiteralPath (Join-Path $eng 'python.exe'))) { $Python = Join-Path $eng 'python.exe' }
}
if (-not $Python) {
    foreach ($n in 'python.exe', 'python3.exe') { $c = Get-Command $n -ErrorAction SilentlyContinue; if ($c) { $Python = $c.Source; break } }
}
if (-not $Python -or -not (Test-Path -LiteralPath $Python)) {
    Write-Host 'SKIP: no Python interpreter to run the pure-Python parser (pass -Python <python.exe>, e.g. the stick engine)'
    exit 0
}

function Invoke-Dump([string]$File, [string[]]$More) {
    # returns @{ Records = <array or $null>; Code; Err }. Captures stdout (JSON) and stderr separately, no window.
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Python; $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.Arguments = '-I "' + $worker + '" "' + $File + '" ' + ($More -join ' ')
    $p = [System.Diagnostics.Process]::Start($psi)
    $out = $p.StandardOutput.ReadToEnd(); $err = $p.StandardError.ReadToEnd(); $p.WaitForExit()
    # ConvertFrom-Json sends a JSON array down the pipeline as one object, so assign first, then @() counts its items
    $rec = $null; try { $rec = $out | ConvertFrom-Json } catch { }
    return @{ Records = $rec; Code = $p.ExitCode; Err = $err }
}

Write-Host '1. system.evtx: a known log reads end to end without the Windows Event Log API'
$all = Invoke-Dump $good @('--max', '5000')
Check ($all.Code -eq 0) 'the reader exits 0'
Check ($null -ne $all.Records -and $all.Records.Count -eq 1601) ('every record read: 1601 (got ' + @($all.Records).Count + ')')
$first = @($all.Records)[0]
Check ($null -ne $first -and ($first.PSObject.Properties.Name -contains 't') -and ($first.PSObject.Properties.Name -contains 'l') `
        -and ($first.PSObject.Properties.Name -contains 'p') -and ($first.PSObject.Properties.Name -contains 'i') `
        -and ($first.PSObject.Properties.Name -contains 'd')) 'each record carries time, level, provider, id and data'
Check (@($all.Records | Where-Object { $_.l -isnot [int] -and $null -ne $_.l }).Count -eq 0 -and ($first.i -is [int])) 'level and id come back as numbers'

Write-Host '2. the level filter keeps only the asked-for severities'
$e = Invoke-Dump $good @('--levels', '1,2')
$ew = Invoke-Dump $good @('--levels', '1,2,3')
Check (@($e.Records).Count -eq 10) ('errors and critical only: 10 (got ' + @($e.Records).Count + ')')
Check (@($ew.Records).Count -eq 15) ('plus warnings: 15 (got ' + @($ew.Records).Count + ')')
Check (@($e.Records | Where-Object { $_.l -notin @(1, 2) }).Count -eq 0) 'nothing outside the asked-for levels slips through'

Write-Host '3. the time filter compares in UTC'
$fut = Invoke-Dump $good @('--levels', '1,2', '--since', '2099-01-01T00:00:00Z')
$past = Invoke-Dump $good @('--levels', '1,2', '--since', '2000-01-01T00:00:00Z')
Check (@($fut.Records).Count -eq 0) 'a cutoff in the future keeps nothing'
Check (@($past.Records).Count -eq 10) 'a cutoff in the past keeps all 10'

Write-Host '4. --max keeps only the newest N'
$cap = Invoke-Dump $good @('--max', '3')
Check (@($cap.Records).Count -eq 3) ('--max 3 returns 3 (got ' + @($cap.Records).Count + ')')

Write-Host '5. a damaged log still yields its good records instead of failing'
$dmg = Invoke-Dump $bad @()
Check ($dmg.Code -eq 0) 'the reader exits 0 on a log with unreadable records'
Check (@($dmg.Records).Count -ge 1) ('it returns the records it could read (got ' + @($dmg.Records).Count + ')')
Check ($dmg.Err -match 'unreadable' -and $dmg.Err -notmatch '0 unreadable') 'it reports the records it had to skip'

Write-Host '6. Get-LgPyEvents (the Logs tool glue) shapes the records like Get-WinEvent'
. (Join-Path $repo 'tests\common\TestFunctions.ps1')
. ([scriptblock]::Create((Get-IanitorFunctionText -Path (Join-Path $repo 'owntools\ianitor-logs.ps1') -Name 'Get-LgPyEvents')))
# inject the interpreter and worker the function would otherwise find on the stick
function Find-IanitorPart([string]$Rel) { if ($Rel -like '*python.exe') { return $Python } elseif ($Rel -like '*ianitor_evtx_dump.py') { return $worker } return $null }
$ge = @(Get-LgPyEvents $good '1,2' '' 2000)
Check (@($ge).Count -eq 10) ('Get-LgPyEvents returns the 10 errors/critical (got ' + @($ge).Count + ')')
$one = @($ge)[0]
Check ($null -ne $one -and $one.Level -is [int] -and $one.Id -is [int] -and $one.ProviderName -is [string] `
        -and ($one.TimeCreated -is [datetime]) -and ($null -ne $one.Properties)) 'each record has Level/Id/ProviderName/TimeCreated/Properties, typed like Get-WinEvent'
Check ($null -eq $one.Message) 'Message is left $null so the tool builds the data line itself'
Check (@($ge)[0].TimeCreated -ge @($ge)[-1].TimeCreated) 'records come back newest first, as Get-WinEvent gives them'

Write-Host '7. the slow read is driven without blocking the UI thread, and the scan line shows an elapsed time'
# a $Tick makes Get-LgPyEvents drain the worker with ReadToEndAsync and pump between reads; same events must come back
$gt = @(Get-LgPyEvents $good '1,2' '' 2000 { })
Check (@($gt).Count -eq 10) ('the non-blocking (ticked) read returns the same 10 events (got ' + @($gt).Count + ')')
. ([scriptblock]::Create((Get-IanitorFunctionText -Path (Join-Path $repo 'owntools\ianitor-logs.ps1') -Name 'Get-LgScanLabel')))
$l0 = Get-LgScanLabel 'Reading' 0
Check ($l0 -match '\(0 s\)' -and $l0 -match '\.') 'the scan line shows the seconds so far and a dot'
Check ((Get-LgScanLabel 'Reading' 90) -match '1 min 30 s') 'past a minute it reads as minutes and seconds'
Check ((Get-LgScanLabel 'R' 1) -ne (Get-LgScanLabel 'R' 2) -and (Get-LgScanLabel 'R' 3) -match 'R\.  ') 'the dots cycle 1-2-3 so the line keeps moving'

Write-Host '8. what is picked while a log is being read is shown when the read has ended'
. ([scriptblock]::Create((Get-IanitorFunctionText -Path (Join-Path $repo 'owntools\ianitor-logs.ps1') -Name 'Show-LgEvents')))
Add-Type -AssemblyName System.Windows.Forms
foreach ($n in 'Set-LgTools', 'Show-LgScanTick', 'Get-LgEventVerdict', 'Format-LgWhen', 'Format-LgSize', 'Set-LgVerdict', 'Set-LgView', 'Set-LgNode', 'Set-LgCodesLine', 'Update-LgCard') { Set-Item "function:$n" { } }
function Read-LgEvents($Path, $Mode) { $script:Reads += "$Path $Mode"; if ($script:During) { $d = $script:During; $script:During = $null; & $d }; return @{ Lines = @(); Count = 0 } }
function Show-LgItem($It) { $script:LgCur = $It; Show-LgEvents $It }
$LgModes = @(@('errors7', 'Errors'), @('all', 'Everything'))
$cVerdict = @{}; $cMeta = @{}; $form = @{ Visible = $true }; $cbMode = @{ SelectedIndex = 0 }
$sys = @{ Path = 'System' }; $app = @{ Path = 'Application' }
$tree = @{ SelectedNode = @{ Tag = $sys } }; $script:LgScanning = $false; $script:LgMode = 'errors7'
$script:Reads = @(); $script:During = { $tree.SelectedNode = @{ Tag = $app } }
Show-LgItem $sys
Check (($script:Reads -join ', ') -eq 'System errors7, Application errors7') ('another log: ' + ($script:Reads -join ', '))
$script:Reads = @(); $script:During = { $cbMode.SelectedIndex = 1 }
Show-LgItem $app
Check (($script:Reads -join ', ') -eq 'Application errors7, Application all') ('another choice of events: ' + ($script:Reads -join ', '))

Write-Host '9. a full, damaged or half-written log: the newest events, and a word about what is missing'
. ([scriptblock]::Create((Get-IanitorFunctionText -Path (Join-Path $repo 'owntools\ianitor-logs.ps1') -Name 'Read-LgEvents', 'Get-LgEventVerdict', 'Get-LgShort', 'Get-LgCount')))
$LgEvents = @{}; $LgSerious = @(); $Inv = [System.Globalization.CultureInfo]::InvariantCulture
function Get-WinEvent { throw 'no event log service here' }   # as on LiberNT
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('ianitor-evtx-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
[void](New-Item -ItemType Directory -Path $tmp)
function New-Log([scriptblock]$Change) {
    $b = [System.IO.File]::ReadAllBytes($good); & $Change $b
    $p = Join-Path $tmp ([guid]::NewGuid().ToString('N') + '.evtx'); [System.IO.File]::WriteAllBytes($p, $b); return $p
}
function Set-Int([byte[]]$B, [int]$At, [uint32]$Value) { [Array]::Copy([BitConverter]::GetBytes($Value), 0, $B, $At, 4) }
try {
    # a full log goes on at its start: 9 chunks of 64 KB, here moved round by 5
    $wrapped = New-Log { param($b) $old = $b.Clone(); for ($i = 0; $i -lt 9; $i++) { [Array]::Copy($old, 0x1000 + 0x10000 * (($i + 5) % 9), $b, 0x1000 + 0x10000 * $i, 0x10000) } }
    $want = @((Invoke-Dump $good @('--max', '100')).Records); $got = @((Invoke-Dump $wrapped @('--max', '100')).Records)
    Check ((($got | ForEach-Object { $_.t }) -join ' ') -eq (($want | ForEach-Object { $_.t }) -join ' ')) ('a full log: the newest 100, in the right order (last one ' + $got[-1].t + ')')
    # after a power cut the file header does not know the last chunks yet; without the "in use" mark they are leftovers
    $cut = New-Log { param($b) $b[42] = 6 }
    Check ((Invoke-Dump $cut @('--max', '5000')).Records.Count -eq 1601) 'after a power cut: also the events that the file header does not know yet'
    $clean = New-Log { param($b) $b[42] = 6; $b[120] = 0 }
    Check ((Invoke-Dump $clean @('--max', '5000')).Records.Count -lt 1601) 'a log that was closed well: what is past its end is old, and stays out'
    # one bad length in the first record of chunk 5 must not hide the other records of that chunk
    $one = New-Log { param($b) Set-Int $b (0x1000 + 0x10000 * 4 + 0x200 + 4) 0xFFFFFF }
    $r = Invoke-Dump $one @('--max', '5000')
    Check ($r.Records.Count -eq 1600 -and $r.Err -match ' 1 unreadable') ('one bad record costs one record (got ' + $r.Records.Count + ')')
    # a string of chunk 1 that points to itself: python-evtx never comes back from it
    $loop = New-Log { param($b) for ($k = 0; $k -lt 64; $k++) { $o = [BitConverter]::ToInt32($b, 0x1000 + 0x80 + 4 * $k); if ($o) { Set-Int $b (0x1000 + $o) $o; break } } }
    $psi = New-Object System.Diagnostics.ProcessStartInfo $Python, ('-I "' + $worker + '" "' + $loop + '" --max 5000')
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi); $o = $p.StandardOutput.ReadToEndAsync(); $e = $p.StandardError.ReadToEndAsync()
    $ended = $p.WaitForExit(120000); if (-not $ended) { $p.Kill(); $p.WaitForExit() }
    $rec = $null; if ($ended) { $rec = $o.Result | ConvertFrom-Json }
    Check ($ended -and $rec.Count -gt 1300) ('a chunk that never ends is left, the others are read (got ' + @($rec).Count + ')')
    # and the window says it
    $r = Read-LgEvents $one 'all'
    Check ($r.Count -eq 1600 -and (Get-LgEventVerdict $r).Text -match '1 place in this event log could not be read') ('the window says it: ' + (Get-LgEventVerdict $r).Text)
    $r = Read-LgEvents $good 'all'
    Check ($r.Count -eq 1601 -and (Get-LgEventVerdict $r).Text -notmatch 'could not be read') 'a good log: no such line'
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force }

if ($script:Fail) { Write-Host ("$script:Fail check(s) failed") -ForegroundColor Red; exit 1 }
Write-Host 'all passed'; exit 0
