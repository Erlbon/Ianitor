# test-diskid.ps1 - host tests for findings 5 and 9 of the 3 Dec 2026 PE round: the disk short ID line shared by
# every disk picker (IanitorCommon.ps1), and Recover formatted disk's patient Id and owner check for disks with no
# serial (ianitor-unformat.ps1). No disk is touched: the functions are taken out of the window script and fed
# made-up disks. Scratch goes to a new folder under the system temp folder, removed at the end. Exit 0 = all passed.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repo 'owntools\IanitorCommon.ps1')
. (Join-Path $repo 'footgun\IanitorWipe.ps1')
. (Join-Path $repo 'owntools\IanitorDiskShared.ps1')   # Format-IanitorDiskSize (1506) replaced Format-UfSize
$script:ok = 0; $script:fail = 0
function Check([string]$Name, [bool]$Pass, [string]$Detail = '') {
    if ($Pass) { $script:ok++; '{0,-4} {1}' -f 'OK', $Name } else { $script:fail++; '{0,-4} {1}  {2}' -f 'FAIL', $Name, $Detail }
}

# the window's own functions, without its window
$src = [System.IO.File]::ReadAllText((Join-Path $repo 'owntools\ianitor-unformat.ps1'))
$ast = [System.Management.Automation.Language.Parser]::ParseInput($src, [ref]$null, [ref]$null)
$want = @('Get-UfSafeId','Get-UfDiskPatientId', 'Get-UfDiskLine', 'Get-UfStatePaths', 'Get-UfOwnerKey', 'Save-UfOwner', 'Test-UfOwner', 'Get-UfSaved')
foreach ($f in $ast.FindAll({ param($a) $a -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $false)) {
    if ($want -contains $f.Name) { . ([scriptblock]::Create($f.Extent.Text)) }
}
$script:Inv = [System.Globalization.CultureInfo]::InvariantCulture
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('ianitor-diskid-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
[void](New-Item -ItemType Directory -Path $tmp)
function Get-UfScanDir { return $tmp }

try {
    # --- the short ID (finding 5) ---
    $g = ConvertTo-IanitorDiskId -Style 'GPT' -Guid '{3F2A9C1E-1111-2222-3333-444455556666}'
    Check 'GPT: "GUID" + first 8 hex' ($g.Short -eq 'GUID 3f2a9c1e' -and $g.Key -eq 'gpt-3f2a9c1e-1111-2222-3333-444455556666') $g.Short
    $m = ConvertTo-IanitorDiskId -Style 'MBR' -Signature ([uint32]0x1E131E13)
    Check 'MBR: "sig" + the signature in hex' ($m.Short -eq 'sig 1e131e13' -and $m.Key -eq 'mbr-1e131e13') $m.Short
    $r = ConvertTo-IanitorDiskId -Style 'RAW'
    Check 'no table: "no table"' ($r.Short -eq 'no table' -and $r.Key -eq 'raw') $r.Short
    $parts = @([pscustomobject]@{ Label = 'SYSTEM'; FileSystem = 'FAT32' }, [pscustomobject]@{ Label = ''; FileSystem = '' }, [pscustomobject]@{ Label = 'WINDOWS'; FileSystem = 'NTFS' }, [pscustomobject]@{ Label = 'Recovery'; FileSystem = 'NTFS' })
    $lay = Format-IanitorDiskLayout -Style 'GPT' -Partitions $parts
    Check 'layout: style, count, first three, "1 more"' ($lay -eq 'GPT, 4 partitions: SYSTEM FAT32, no file system, WINDOWS NTFS, 1 more') $lay
    Check 'layout: one partition, no plural' ((Format-IanitorDiskLayout -Style 'MBR' -Partitions @([pscustomobject]@{ Label = 'DATA'; FileSystem = 'NTFS' })) -eq 'MBR, 1 partition: DATA NTFS')
    Check 'layout: none' ((Format-IanitorDiskLayout -Style 'RAW' -Partitions @()) -eq 'no partitions')
    $line = Format-IanitorDiskLine -Number 4 -Model 'Msft Virtual Disk' -SizeText '512.0 MB' -Bus 'SAS' -Id $g -Partitions @([pscustomobject]@{ Label = 'DATA'; FileSystem = 'NTFS' })
    Check 'picker line: the ID right after the number' ($line -eq 'Disk 4  GUID 3f2a9c1e  "Msft Virtual Disk"  512.0 MB  SAS  GPT, 1 partition: DATA NTFS') $line
    $line2 = Format-IanitorDiskLine -Number 1 -Model 'X' -Id $m -Partitions @() -Serial 'WD-WCC6Y1KPA1F3'
    Check 'picker line: last 4 of the serial' ($line2 -match 'serial \.\.\.A1F3$') $line2

    # --- the patient Id (finding 9) ---
    $lay4 = 'GPT|1@1048576+535822336'
    $g5 = ConvertTo-IanitorDiskId -Style 'GPT' -Guid '{9B00D1E5-AAAA-BBBB-CCCC-DDDDEEEEFFFF}'
    $id4 = Get-UfDiskPatientId -Serial '' -Model 'Msft Virtual Disk' -Size 536870912 -DiskId $g -Layout $lay4
    $id5 = Get-UfDiskPatientId -Serial '' -Model 'Msft Virtual Disk' -Size 536870912 -DiskId $g5 -Layout $lay4
    Check 'no serial, same model + size, other GUID: other Id' ($id4 -ne $id5) ($id4 + ' / ' + $id5)
    Check 'no serial: the Id is the same each time' ($id4 -eq (Get-UfDiskPatientId -Serial '' -Model 'Msft Virtual Disk' -Size 536870912 -DiskId $g -Layout $lay4))
    Check 'no serial: the short ID is in the Id (the file names say which disk)' ($id4 -match 'GUID3f2a9c1e') $id4
    $idL = Get-UfDiskPatientId -Serial '' -Model 'Msft Virtual Disk' -Size 536870912 -DiskId $g -Layout 'GPT|1@1048576+1000'
    Check 'no serial: same GUID, other layout: other Id' ($id4 -ne $idL)
    $r1 = ConvertTo-IanitorDiskId -Style 'RAW' -Location 'port 1'; $r2 = ConvertTo-IanitorDiskId -Style 'RAW' -Location 'port 2'
    Check 'no serial, no table, no unique id: told apart by where they are plugged in' ((Get-UfDiskPatientId -Serial '' -Model 'M' -Size 1 -DiskId $r1) -ne (Get-UfDiskPatientId -Serial '' -Model 'M' -Size 1 -DiskId $r2))
    Check 'with a serial: the Id as before' ((Get-UfDiskPatientId -Serial 'ABC 123' -Model 'M' -Size 5 -DiskId $g) -eq 'disk-ABC_123-5')

    # --- the owner check ---
    $p4 = [pscustomobject]@{ Kind = 'disk'; Id = $id4; Size = [int64]536870912; Serial = ''; Model = 'Msft Virtual Disk'; DiskId = $g
                             Parts = @([pscustomobject]@{ Number = 1; Offset = 1048576; Size = 535822336 }) }
    $sp = Get-UfStatePaths $p4
    [System.IO.File]::WriteAllText($sp.Side, '{"size":536870912,"done":true,"pct":100,"saved":"2026-12-03 15:00:00"}'); [System.IO.File]::WriteAllText($sp.State, 'x'); [System.IO.File]::WriteAllText($sp.Tree, 'x')
    Check 'no owner file, no serial: the saved scan is not offered' ($null -eq (Get-UfSaved $p4))
    Save-UfOwner $p4
    Check 'owner file written: the saved scan is offered' ($null -ne (Get-UfSaved $p4) -and -not (Test-UfOwner $p4))
    $o = Get-Content -LiteralPath $sp.Owner -Raw | ConvertFrom-Json; $o.key = 'gpt-someone-else'
    [System.IO.File]::WriteAllText($sp.Owner, ($o | ConvertTo-Json -Compress))
    Check 'owner file of another disk ID: refused, with the reason' ($null -eq (Get-UfSaved $p4) -and (Test-UfOwner $p4) -match 'not the same') (Test-UfOwner $p4)
    $ps = [pscustomobject]@{ Kind = 'disk'; Id = 'disk-SER1-5'; Size = [int64]5; Serial = 'SER1'; Model = 'M'; DiskId = $g; Parts = @() }
    $sp2 = Get-UfStatePaths $ps
    [System.IO.File]::WriteAllText($sp2.Side, '{"size":5,"done":false,"pct":40,"saved":"x"}'); [System.IO.File]::WriteAllText($sp2.State, 'x')
    Check 'with a serial, a scan saved before owner files: still offered' ($null -ne (Get-UfSaved $ps))

    foreach ($p in @('owntools\IanitorCommon.ps1', 'owntools\ianitor-unformat.ps1')) {
        $t = [System.IO.File]::ReadAllText((Join-Path $repo $p)); $e = $null
        [void][System.Management.Automation.Language.Parser]::ParseInput($t, [ref]$null, [ref]$e)
        Check ($p + ': parses, ASCII only') ($e.Count -eq 0 -and -not ($t.ToCharArray() | Where-Object { [int]$_ -gt 126 }))
    }
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
''
('{0} OK, {1} failures' -f $script:ok, $script:fail)
if ($script:fail) { exit 1 } else { exit 0 }
