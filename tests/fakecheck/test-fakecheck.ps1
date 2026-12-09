# test-fakecheck.ps1 - host tests for the Fake drive check's engine (owntools\IanitorFakeCheck.ps1), decisions 800A-807B.
# Only FILES are written: fake sticks are test files in a new folder under the system temp folder, removed at the end.
# No real drive is opened. Exit code 0 = all passed.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repo 'owntools\IanitorDiskShared.ps1')   # 1506: Format-FcSize is the shared format, decimal (the worker and the window load it too)
. (Join-Path $repo 'owntools\IanitorFakeCheck.ps1')

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('ianitor-fakecheck-test-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
[void](New-Item -ItemType Directory -Path $tmp)
$script:fail = 0; $script:ok = 0
function Check([string]$Name, [bool]$Pass, [string]$Detail = '') {
    if ($Pass) { $script:ok++; '{0,-4} {1}' -f 'OK', $Name } else { $script:fail++; '{0,-4} {1}  {2}' -f 'FAIL', $Name, $Detail }
}
function New-Filled([string]$Name, [int64]$Bytes) {
    # a test file full of random bytes, so "the files stay" can be checked byte for byte
    $p = Join-Path $tmp $Name
    $b = New-Object byte[] $Bytes; (New-Object System.Random 7).NextBytes($b); [System.IO.File]::WriteAllBytes($p, $b)
    return $p
}
function Get-Hash([string]$Path) { return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }

try {
    # ---- quick probe ----
    $cases = @(
        @{ Name = 'real 64 MB stick'; Claimed = 64MB; Real = 64MB; Module = 0; Cache = 0; Verdict = 'real'; Want = 64MB; Kind = '' },
        @{ Name = '"2 GB" that wraps at 32 MB'; Claimed = 2GB; Real = 32MB; Module = 32MB; Cache = 0; Verdict = 'fake'; Want = 32MB; Kind = 'wrap' },
        @{ Name = '"1 GB" that drops past 48 MB'; Claimed = 1GB; Real = 48MB; Module = 0; Cache = 0; Verdict = 'fake'; Want = 48MB; Kind = 'drop' },
        @{ Name = '"512 MB" wrapping at 64 MB, 40 MB real'; Claimed = 512MB; Real = 40MB; Module = 64MB; Cache = 0; Verdict = 'fake'; Want = 40MB; Kind = 'wrap' },
        @{ Name = '"1 GB" drop at 24 MB with a 64-block cache'; Claimed = 1GB; Real = 24MB; Module = 0; Cache = 64; Verdict = 'fake'; Want = 24MB; Kind = 'drop' },
        @{ Name = '"2 TB" that wraps at 32 MB'; Claimed = 2TB; Real = 32MB; Module = 32MB; Cache = 0; Verdict = 'fake'; Want = 32MB; Kind = 'wrap' }
    )
    $n = 0
    foreach ($c in $cases) {
        $n++
        $f = New-Filled ('probe' + $n + '.bin') $c.Real
        $before = Get-Hash $f
        $jp = Join-Path $tmp ('probe' + $n + '.journal')
        $dev = New-FcFakeDevice -Path $f -Claimed $c.Claimed -Real $c.Real -Module $c.Module -CacheBlocks $c.Cache
        $r = Invoke-FcProbe -Dev $dev -JournalPath $jp
        Close-FcDevice $dev
        Check ($c.Name + ': verdict ' + $c.Verdict) ($r.Verdict -eq $c.Verdict) ('got ' + $r.Verdict + ' / ' + ($r.Log -join ' | '))
        Check ($c.Name + ': real size ' + (Format-FcSize $c.Want)) ($r.Real -eq $c.Want) ('got ' + $r.Real)
        if ($c.Kind) { Check ($c.Name + ': kind ' + $c.Kind) ($r.Kind -eq $c.Kind) ('got ' + $r.Kind) }
        Check ($c.Name + ': files unchanged, byte for byte') ((Get-Hash $f) -eq $before)
        Check ($c.Name + ': the put-back check agrees') ([bool]$r.Restored) $r.RestoreNote
        Check ($c.Name + ': journal removed after a good put-back') (-not (Test-Path -LiteralPath $jp))
        Check ($c.Name + ': under 120 tests') ($r.Tests -lt 120) ('tests ' + $r.Tests)
    }

    # broken: loses everything past 32 KiB, so not even the base block at 64 KiB stays
    $f = New-Filled 'broken.bin' 32KB
    $dev = New-FcFakeDevice -Path $f -Claimed 64MB -Real 32KB
    $r = Invoke-FcProbe -Dev $dev; Close-FcDevice $dev
    Check 'a drive that keeps nothing is "broken"' ($r.Verdict -eq 'broken') $r.Verdict
    Check 'broken: the saved blocks are still put back' ($r.RestoreNote -match 'Put back') $r.RestoreNote

    # journal written and read back; restore from it puts the original bytes back
    $f = New-Filled 'journal.bin' 8MB
    $before = Get-Hash $f
    $dev = New-FcFakeDevice -Path $f -Claimed 8MB -Real 8MB
    $jp = Join-Path $tmp 'crash.journal'
    $J = New-FcJournal -Path $jp -Claimed 8MB
    foreach ($off in @([int64]65536, [int64]1MB, [int64]65536)) {
        Add-FcJournal $J $off (Read-FcDevice $dev $off 4096)
        Write-FcDevice $dev $off (New-Object byte[] 4096)
    }
    Close-FcJournal $J; Close-FcDevice $dev   # as if the PC lost power here
    Check 'journal: the file changed after the writes' ((Get-Hash $f) -ne $before)
    $jr = Read-FcJournal $jp
    Check 'journal: three records read back' ($jr.Items.Count -eq 3 -and -not $jr.Torn) ([string]$jr.Items.Count)
    $dev = New-FcFakeDevice -Path $f -Claimed 8MB -Real 8MB
    $rr = Restore-FcJournal -Dev $dev -Items $jr.Items; Close-FcDevice $dev
    Check 'journal: put back from the file, bytes as before' ((Get-Hash $f) -eq $before -and $rr.Mismatch -eq 0)
    # a torn last record is noticed and the whole ones are kept
    $bytes = [System.IO.File]::ReadAllBytes($jp); [System.IO.File]::WriteAllBytes($jp, $bytes[0..($bytes.Length - 100)])
    $jr = Read-FcJournal $jp
    Check 'journal: a cut-off last record is marked torn, two kept' ($jr.Torn -and $jr.Items.Count -eq 2)

    # ---- fill test on fake volumes ----
    $f = New-Filled 'fillgood.bin' 48MB
    $dev = New-FcFakeDevice -Path $f -Claimed 48MB -Real 48MB
    $vol = New-FcFakeVolume $dev
    $r = Invoke-FcFill -Store $vol -FileBytes 8MB -Chunk 1MB -Margin 2MB
    Close-FcDevice $dev
    Check 'fill, real 48 MB: good' ($r.Verdict -eq 'good') ($r.Verdict + ' ' + ($r.Log -join ' | '))
    Check 'fill, real 48 MB: every byte read back good' ($r.FullRead -and $r.Good -eq $r.Total -and $r.Total -eq 45MB) ('good ' + $r.Good + ' of ' + $r.Total)
    Check 'fill: file count' ($r.Files -eq 6) ([string]$r.Files)

    $f = New-Filled 'fillwrap.bin' 32MB
    $dev = New-FcFakeDevice -Path $f -Claimed 256MB -Real 32MB -Module 32MB
    $vol = New-FcFakeVolume $dev
    $prog = New-Object System.Collections.Generic.List[string]
    $r = Invoke-FcFill -Store $vol -FileBytes 8MB -Chunk 1MB -Margin 2MB -Progress { param($p) $prog.Add($p.Phase) }
    Close-FcDevice $dev
    Check 'fill, "256 MB" wrapping at 32 MB: bad' ($r.Verdict -eq 'bad') ($r.Verdict + ' ' + ($r.Log -join ' | '))
    Check 'fill, wrap: stopped early (no full read-back)' (-not $r.FullRead -and $r.Written -le 48MB) ('written ' + $r.Written)
    Check 'fill, wrap: the fault is named as overwritten data' ($r.OverFrom -ge 0) ([string]$r.OverFrom)
    Check 'fill, wrap: bad from inside the first 32 MB of test data' ($r.FirstBad -ge 0 -and $r.FirstBad -lt 32MB) ([string]$r.FirstBad)
    Check 'fill: progress was reported' ($prog.Count -gt 0)

    $f = New-Filled 'filldrop.bin' 20MB
    $dev = New-FcFakeDevice -Path $f -Claimed 128MB -Real 20MB
    $vol = New-FcFakeVolume $dev
    $r = Invoke-FcFill -Store $vol -FileBytes 8MB -Chunk 1MB -Margin 2MB
    Close-FcDevice $dev
    Check 'fill, drop past 20 MB: bad, found while writing' ($r.Verdict -eq 'bad' -and -not $r.FullRead) $r.Verdict
    Check 'fill, drop: bad from about 19 MB (20 MB less the 1 MB file area)' ($r.FirstBad -eq 19MB) ([string]$r.FirstBad)

    # 802A: with 128 chunks per file only 16 are sampled as it goes; a drop is still caught while writing
    $f = New-Filled 'filldrop2.bin' 20MB
    $dev = New-FcFakeDevice -Path $f -Claimed 128MB -Real 20MB
    $vol = New-FcFakeVolume $dev
    $script:reads = 0
    $r = Invoke-FcFill -Store $vol -FileBytes 8MB -Chunk 64KB -Margin 2MB
    Close-FcDevice $dev
    Check 'fill, samples (802A): drop still found while writing' ($r.Verdict -eq 'bad' -and -not $r.FullRead) $r.Verdict
    Check 'fill, samples (802A): bad place within one sample gap of 19 MB' ($r.FirstBad -ge 19MB -and $r.FirstBad -le (19MB + 8MB / 15 + 64KB)) ([string]$r.FirstBad)
    Check 'fill, samples (802A): read while writing is a small part of what was written' ($r.ReadSec -le $r.WriteSec + 1) ('read ' + $r.ReadSec + ' s, write ' + $r.WriteSec + ' s')

    # stop
    $f = New-Filled 'fillstop.bin' 32MB
    $dev = New-FcFakeDevice -Path $f -Claimed 32MB -Real 32MB
    $vol = New-FcFakeVolume $dev
    $script:calls = 0
    $r = Invoke-FcFill -Store $vol -FileBytes 4MB -Chunk 1MB -Margin 2MB -StopCheck { $script:calls++; return ($script:calls -gt 2) }
    Close-FcDevice $dev
    Check 'fill: Stop stops it' ($r.Verdict -eq 'stopped' -and $r.Files -eq 2) ($r.Verdict + ' files ' + $r.Files)

    # ---- fill test on a real folder (unbuffered files on this laptop's temp folder) ----
    $root = Join-Path $tmp 'vol'; [void](New-Item -ItemType Directory -Path $root)
    $st = New-FcFolderStore -Root $root
    $r = Invoke-FcFill -Store $st -FileBytes 4MB -Chunk 1MB -Margin 0 -Limit 10MB
    Close-FcStore $st
    Check 'fill, real folder: good' ($r.Verdict -eq 'good' -and $r.Good -eq 10MB) ($r.Verdict + ' ' + $r.Good + ' ' + ($r.Log -join ' | '))
    Check 'fill, real folder: three files written and removed' ($r.Files -eq 3 -and $r.Removed -eq 3)
    Check 'fill, real folder: the IanitorFakeCheck folder is gone' (-not (Test-Path -LiteralPath (Join-Path $root 'IanitorFakeCheck')))
    Check 'fill, real folder: speeds measured' ($r.WriteMBs -gt 0 -and $r.ReadMBs -gt 0) ('w ' + $r.WriteMBs + ' r ' + $r.ReadMBs)

    # ---- pattern ----
    $pat = New-FcPattern
    $a = Get-FcPatternBytes $pat 8192 8192; $b = Get-FcPatternBytes $pat 8192 8192; $c2 = Get-FcPatternBytes $pat 16384 8192
    Check 'pattern: the same place gives the same bytes' (Compare-FcFast $a $b)
    Check 'pattern: another place gives other bytes' (-not (Compare-FcFast $a $c2))
    Check 'pattern: each sector names its own place' ((Get-FcStamp $a 0 $pat) -eq 8192 -and (Get-FcStamp $a 4096 $pat) -eq 12288)
    $m = Measure-FcChunk -Got $c2 -Want $a -Pos 8192 -Pat $pat
    Check 'measure: another place''s data counts as overwritten' ($m.Over -eq 8192 -and $m.OverFrom -eq 16384 -and $m.FirstBad -eq 8192)
    $m = Measure-FcChunk -Got (New-Object byte[] 8192) -Want $a -Pos 8192 -Pat $pat
    Check 'measure: zeros count as changed' ($m.Changed -eq 8192 -and $m.Over -eq 0)

    # ---- make usable (806B), report (807B), drives (803A) ----
    $p = Get-FcFixPlan -DiskNumber 3 -RealBytes 31900000000
    Check 'fix: FAT32 at 31.9 GB, MBR, the right disk' ($p.FileSystem -eq 'FAT32' -and $p.Script -match 'select disk 3' -and $p.Script -match 'convert mbr' -and $p.Label -eq 'REAL31GB') $p.Script
    $p = Get-FcFixPlan -DiskNumber 2 -RealBytes 64000000000
    Check 'fix: exFAT at 64 GB' ($p.FileSystem -eq 'EXFAT')
    $drive = [pscustomobject]@{ Number = 3; Model = 'SanDisk Extreme (test)'; Serial = '4C5300012309'; Size = [int64]2TB; Bus = 'USB' }
    $probe = [pscustomobject]@{ Verdict = 'fake'; Claimed = [int64]2TB; Real = [int64]32MB; Kind = 'wrap'; Module = [int64]32MB; Tests = 40; Seconds = 3.2; RestoreNote = 'Put back 42 saved blocks; all read back the same.'; Log = @('x') }
    $txt = Format-FcReport -Drive $drive -Probe $probe -Fill $null -Fix $null
    Check 'report: verdict FAKE with both sizes' ($txt -match 'VERDICT:\s+FAKE' -and $txt -match '2\.2 TB' -and $txt -match '34 MB')
    Check 'report: ASCII only' (-not ($txt.ToCharArray() | Where-Object { [int]$_ -gt 126 -and [int]$_ -ne 13 -and [int]$_ -ne 10 }))
    # Erlend 5 Dec: the easter egg is the last line of a fake verdict's report, and only there
    $egg = 'Thought internalised: The stick lied about its size. You will never trust a 2 TB stick for 9 euros again.'
    Check 'report: fake verdict ends with the internalised thought' ((($txt -split "`r`n") | Select-Object -Last 1) -eq $egg)
    $realTxt = Format-FcReport -Drive $drive -Probe ([pscustomobject]@{ Verdict = 'real'; Claimed = [int64]$drive.Size; Real = [int64]$drive.Size; Kind = ''; Module = [int64]0; Tests = 3; Seconds = 1; Restored = $true; RestoreNote = 'Put back 3 saved blocks; all read back the same.'; Log = @() }) -Fill $null -Fix $null
    Check 'report: no internalised thought on a real verdict' (-not $realTxt.Contains('Thought internalised'))
    Check 'report name' ((Get-FcReportName $drive) -match '^fakecheck-4C5300012309-\d{8}-\d{6}\.txt$')
    $d1 = Add-FcRefusals ([pscustomobject]@{ Bus = 'SATA'; IsReadOnly = $false; Refuse = @() })
    $d2 = Add-FcRefusals ([pscustomobject]@{ Bus = 'USB'; IsReadOnly = $false; Refuse = @() })
    $d3 = Add-FcRefusals ([pscustomobject]@{ Bus = 'SD'; IsReadOnly = $true; Refuse = @() })
    Check 'drives: an internal SATA disk is refused' (@($d1.Refuse).Count -eq 1)
    Check 'drives: a USB stick is not' (@($d2.Refuse).Count -eq 0)
    Check 'drives: a write-protected SD card is refused' (@($d3.Refuse).Count -eq 1)
    $letter = Get-FcVolumeLetter ([pscustomobject]@{ Partitions = @(@{ Letter = 'F'; Size = 100MB }, @{ Letter = 'G'; Size = 30GB }, @{ Letter = ''; Size = 90GB }) })
    Check 'fill test uses the largest volume with a letter' ($letter -eq 'G')

    $src = [System.IO.File]::ReadAllText((Join-Path $repo 'owntools\IanitorFakeCheck.ps1'))
    Check 'engine: ASCII only' (-not ($src.ToCharArray() | Where-Object { [int]$_ -gt 126 }))
    Check 'engine: no window code' ($src -notmatch 'System\.Windows\.Forms')
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
''
('{0} OK, {1} failures' -f $script:ok, $script:fail)
if ($script:fail) { exit 1 } else { exit 0 }
