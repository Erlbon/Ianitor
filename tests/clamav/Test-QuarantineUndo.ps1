# Test-QuarantineUndo.ps1 - the shared quarantine on a COPY of tests\clamav\fake-target in a temp folder (296):
# quarantine the marker files, put them back with Undo (same SHA-256, permissions, attributes), delete for good, refuse
# to overwrite, and the failure paths of cards 259 (record first, attributes back, numbering) and 260 (another drive
# letter). Exit code = number of failures. Test tool, fake tree only; ASCII only.
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'owntools\IanitorQuarantine.ps1')
$tmpBase = Join-Path ([IO.Path]::GetTempPath()) ('ianitor-qtest-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $tmpBase | Out-Null
$fail = 0
function Test-It([string]$Name, [bool]$Ok) { if (-not $Ok) { $script:fail++ }; ('{0}  {1}' -f $(if ($Ok) { 'OK  ' } else { 'FAIL' }), $Name) }
try {
    $root = Join-Path $tmpBase 'target'
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'fake-target') -Destination $root -Recurse
    $root = $root + '\'
    Remove-Item -LiteralPath (Join-Path $root 'IanitorQuarantine') -Recurse -Force -ErrorAction SilentlyContinue

    # 1. quarantine every marker, then Undo all
    $files = @(Get-ChildItem -LiteralPath $root -Recurse -File -Filter '*marker*')
    $hidden = $files[0].FullName
    (Get-Item -LiteralPath $hidden -Force).Attributes = 'Hidden, ReadOnly'
    $before = @{}
    foreach ($f in $files) { $before[$f.FullName] = @((Get-FileHash -LiteralPath $f.FullName).Hash, (Get-Acl -LiteralPath $f.FullName).Sddl, [string](Get-Item -LiteralPath $f.FullName -Force).Attributes) }
    $b = New-IqBatch $root
    $moved = 0
    foreach ($f in $files) { $m = Move-IqToQuarantine -Path $f.FullName -Batch $b -Threat 'Test.Marker' -Tool 'test'; if ($m.Ok) { $moved++ } }
    Test-It ('moved ' + $moved + ' of ' + $files.Count) ($moved -eq $files.Count)
    $items = @(Get-IqItems $root)
    Test-It ('records: ' + $items.Count) ($items.Count -eq $files.Count)
    Test-It 'RelPath kept in each record' (@($items | Where-Object { -not ([IO.File]::ReadAllText($_.Json) -match '"RelPath":\s*"[^"]') }).Count -eq 0)
    foreach ($q in $items) {
        $r = Restore-IqItem $q
        $p = $q.OriginalPath
        $ok = $r.Ok -and (Test-Path -LiteralPath $p)
        if ($ok) {
            $w = $before[$p]
            $ok = ((Get-FileHash -LiteralPath $p).Hash -eq $w[0]) -and ((Get-Acl -LiteralPath $p).Sddl -eq $w[1]) -and ([string](Get-Item -LiteralPath $p -Force).Attributes -eq $w[2])
        }
        Test-It ('put back ' + $p.Substring($root.Length) + ' ' + $r.Error) $ok
    }
    Test-It 'quarantine empty after Undo' (@(Get-IqItems $root).Count -eq 0)

    # 2. delete for good
    $tmp = Join-Path $root 'ProgramData\OldApp\delete-me.txt'
    'throwaway' | Out-File -LiteralPath $tmp -Encoding ascii
    $b = New-IqBatch $root
    $m = Move-IqToQuarantine -Path $tmp -Batch $b -Threat 'Test.Delete' -Tool 'test'
    $d = Remove-IqItem (@(Get-IqItems $root) | Where-Object { $_.OriginalPath -eq $tmp })[0]
    Test-It 'delete for good' ($m.Ok -and $d.Ok -and -not (Test-Path -LiteralPath $tmp) -and -not (Test-Path -LiteralPath $b))

    # 3. Undo must refuse to overwrite a file that appeared at the original place
    $tmp2 = Join-Path $root 'ProgramData\OldApp\refuse.txt'
    'one' | Out-File -LiteralPath $tmp2 -Encoding ascii
    $b2 = New-IqBatch $root
    $null = Move-IqToQuarantine -Path $tmp2 -Batch $b2 -Threat 'Test.Refuse' -Tool 'test'
    'two' | Out-File -LiteralPath $tmp2 -Encoding ascii
    $q2 = (@(Get-IqItems $root) | Where-Object { $_.OriginalPath -eq $tmp2 })[0]
    $r2 = Restore-IqItem $q2
    Test-It 'refuses to overwrite' ((-not $r2.Ok) -and ((Get-Content -LiteralPath $tmp2) -eq 'two'))
    $null = Remove-IqItem $q2; Remove-Item -LiteralPath $tmp2 -Force

    # 4. (259) the record cannot be written: the file stays where it is, with its attributes
    $f4 = Join-Path $root 'ProgramData\OldApp\stay.txt'
    'stay' | Out-File -LiteralPath $f4 -Encoding ascii
    (Get-Item -LiteralPath $f4 -Force).Attributes = 'Hidden, ReadOnly'
    $m4 = Move-IqToQuarantine -Path $f4 -Batch (Join-Path $root 'IanitorQuarantine\no-such-batch') -Threat 'Test.NoRecord' -Tool 'test'
    $a4 = [string](Get-Item -LiteralPath $f4 -Force).Attributes
    Test-It ('no record = not moved (' + $m4.Error + ')') ((-not $m4.Ok) -and (Test-Path -LiteralPath $f4) -and $a4 -match 'Hidden' -and $a4 -match 'ReadOnly')

    # 5. (259) the move fails (the file is held open): attributes back, no record left behind
    $b5 = New-IqBatch $root
    $fs = [IO.File]::Open($f4, 'Open', 'Read', 'None')
    try { $m5 = Move-IqToQuarantine -Path $f4 -Batch $b5 -Threat 'Test.Locked' -Tool 'test' } finally { $fs.Close() }
    $a5 = [string](Get-Item -LiteralPath $f4 -Force).Attributes
    Test-It ('failed move: not moved (' + $m5.Error + ')') ((-not $m5.Ok) -and (Test-Path -LiteralPath $f4))
    Test-It ('failed move: attributes back (' + $a5 + ')') ($a5 -match 'Hidden' -and $a5 -match 'ReadOnly')
    Test-It 'failed move: no record left' (@(Get-ChildItem -LiteralPath $b5 -Filter '*.json').Count -eq 0)
    (Get-Item -LiteralPath $f4 -Force).Attributes = 'Normal'

    # 6. (259) numbering from the highest number, never overwriting: a stray 001 without its record
    'stray' | Out-File -LiteralPath (Join-Path $b5 '001-same.txt.quarantined') -Encoding ascii
    $s1 = Join-Path $root 'ProgramData\OldApp\same.txt'; $s2 = Join-Path $root 'Users\Oyvind\Desktop\same.txt'
    'first' | Out-File -LiteralPath $s1 -Encoding ascii; 'second' | Out-File -LiteralPath $s2 -Encoding ascii
    $n1 = Move-IqToQuarantine -Path $s1 -Batch $b5 -Threat 'Test.Same' -Tool 'test'
    $n2 = Move-IqToQuarantine -Path $s2 -Batch $b5 -Threat 'Test.Same' -Tool 'test'
    Test-It ('numbered past the stray: ' + $n1.Item.File + ', ' + $n2.Item.File) ($n1.Ok -and $n2.Ok -and $n1.Item.File -like '002-*' -and $n2.Item.File -like '003-*')
    Test-It 'stray file untouched' ((Get-Content -LiteralPath (Join-Path $b5 '001-same.txt.quarantined')) -eq 'stray')
    Remove-Item -LiteralPath (Join-Path $b5 '001-same.txt.quarantined') -Force

    # 7. (260) the same Windows on another letter next boot: simulated by moving the whole target folder
    $root2 = (Join-Path $tmpBase 'target-next-boot') + '\'
    Move-Item -LiteralPath $root.TrimEnd('\') -Destination $root2.TrimEnd('\')
    $items7 = @(Get-IqItems $root2)
    Test-It ('records follow the root: ' + $items7.Count) ($items7.Count -eq 2 -and @($items7 | Where-Object { -not $_.OriginalPath.StartsWith($root2) }).Count -eq 0)
    foreach ($q in $items7) { $r7 = Restore-IqItem $q; Test-It ('put back on the new root: ' + $q.OriginalPath.Substring($root2.Length) + ' ' + $r7.Error) ($r7.Ok -and (Test-Path -LiteralPath $q.OriginalPath)) }
    Test-It 'nothing created at the old root' (-not (Test-Path -LiteralPath $root))

    # 8. (260) an older record (full path only) from another letter is refused
    $b8 = New-IqBatch $root2
    'old' | Out-File -LiteralPath (Join-Path $b8 '001-old.txt.quarantined') -Encoding ascii
    $oldRec = [ordered]@{ OriginalPath = 'Q:\Users\Somebody\old.txt'; Size = 4; Sha256 = ''; Threat = 'Test.Old'; Tool = 'test'; When = '2026-11-30 10:00:00'; File = '001-old.txt.quarantined'; IsFolder = $false }
    ($oldRec | ConvertTo-Json) | Out-File -LiteralPath (Join-Path $b8 '001-old.txt.json') -Encoding utf8
    $q8 = (@(Get-IqItems $root2) | Where-Object { $_.Threat -eq 'Test.Old' })[0]
    $r8 = Restore-IqItem $q8
    Test-It ('old record on another letter refused (' + $r8.Error + ')') ($q8.Moved -and -not $r8.Ok -and -not (Test-Path -LiteralPath 'Q:\Users\Somebody'))
    $null = Remove-IqItem $q8

    # 9. a record whose file never moved (crash between record and move): Put back just drops the record
    $b9 = New-IqBatch $root2
    $f9 = Join-Path $root2 'ProgramData\OldApp\never-moved.txt'
    'here' | Out-File -LiteralPath $f9 -Encoding ascii
    $rec9 = [ordered]@{ OriginalPath = $f9; RelPath = 'ProgramData\OldApp\never-moved.txt'; RootAtMove = $root2; Size = 6
                        Sha256 = (Get-FileHash -LiteralPath $f9).Hash; Threat = 'Test.Crash'; Tool = 'test'; When = '2026-12-02 10:00:00'
                        File = '001-never-moved.txt.quarantined'; IsFolder = $false }
    ($rec9 | ConvertTo-Json) | Out-File -LiteralPath (Join-Path $b9 '001-never-moved.txt.json') -Encoding utf8
    $q9 = (@(Get-IqItems $root2) | Where-Object { $_.Threat -eq 'Test.Crash' })[0]
    $r9 = Restore-IqItem $q9
    Test-It ('record without a moved file is cleared (' + $r9.Error + ')') ($r9.Ok -and (Test-Path -LiteralPath $f9) -and -not (Test-Path -LiteralPath $q9.Json))
    Test-It 'quarantine empty at the end' (@(Get-IqItems $root2).Count -eq 0)
} catch {
    $fail++; 'FAIL  unexpected: ' + $_.Exception.Message + ' at line ' + $_.InvocationInfo.ScriptLineNumber
} finally {
    Remove-Item -LiteralPath $tmpBase -Recurse -Force -ErrorAction SilentlyContinue
}
'FAILURES: ' + $fail
exit $fail
