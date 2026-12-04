# test-window.ps1 - the Fake drive check's window on the test drives (fake-drives.json; never a real drive): the
# shared disk list (1421A), -Disk N chosen and folded (1425A), a -Disk that cannot be tested stays refused and says
# why, and a drive another tool is using (1426A). Each case draws the window (-RenderPng) and writes what it shows
# (-DumpState). Everything is in a new folder under the system temp folder, removed at the end. Exit 0 = all passed.
param([string]$KeepRenders = '')   # a folder to copy the pictures to (optional)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$tool = Join-Path $repo 'owntools\ianitor-fakecheck.ps1'
$json = Join-Path $PSScriptRoot 'fake-drives.json'
. (Join-Path $repo 'owntools\IanitorDiskShared.ps1')
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('ianitor-fakecheck-window-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
[void](New-Item -ItemType Directory -Path $tmp)
$env:IANITOR_INUSE_DIR = Join-Path $tmp 'inuse'
$script:fail = 0; $script:ok = 0
function Check([string]$Name, [bool]$Pass, [string]$Detail = '') {
    if ($Pass) { $script:ok++; '{0,-4} {1}' -f 'OK', $Name } else { $script:fail++; '{0,-4} {1}  {2}' -f 'FAIL', $Name, $Detail }
}
function Show-Case([string]$Name, [string[]]$More = @()) {
    $png = Join-Path $tmp ('fc-' + $Name + '.png'); $txt = Join-Path $tmp ('fc-' + $Name + '.txt')
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $tool, '-FakeDrives', $json, '-RenderPng', $png, '-DumpState', $txt) + $More
    & (Join-Path $PSHOME 'powershell.exe') @a | Out-Null
    if ($KeepRenders -and (Test-Path -LiteralPath $png)) { Copy-Item -LiteralPath $png -Destination $KeepRenders -Force }
    $s = @{}
    if (Test-Path -LiteralPath $txt) { foreach ($l in [System.IO.File]::ReadAllLines($txt)) { $i = $l.IndexOf(': '); if ($i -gt 0) { $s[$l.Substring(0, $i)] = $l.Substring($i + 2) } } }
    else { $s['Error'] = $(if (Test-Path -LiteralPath ($png + '.error.txt')) { [System.IO.File]::ReadAllText($png + '.error.txt') } else { 'no state written' }) }
    return $s
}

try {
    $s = Show-Case 'list'
    Check 'no -Disk: the first drive that can be tested is chosen (disk 3)' ($s.Cur -eq '3' -and $s.Chosen -eq '3') ($s.Cur + ' ' + $s.Error)
    Check 'no -Disk: every drive that can be tested has a card, nothing folded' ($s.Cards -eq '3,4,5,6' -and $s.Change -eq 'False' -and $s.Folded -eq 'False') $s.Cards
    Check 'no -Disk: the stick is in the Cannot be used list, internal disks not at all' ($s.Off -match 'Disk 1 .*IanitorPE stick' -and $s.Off -notmatch 'Disk 0') $s.Off
    Check 'no -Disk: the probe, fill and report cards show' ($s.Sections -match 'Quick probe' -and $s.Sections -match 'Fill test' -and $s.Sections -match 'Report') $s.Sections

    $s = Show-Case 'disk5-folded' @('-Disk', '5', '-From', 'disk-general', '-FromPid', [string]$PID)
    Check '-Disk 5: disk 5 chosen, only its card and Change disk...' ($s.Cur -eq '5' -and $s.Cards -eq '5' -and $s.Chosen -eq '5' -and $s.Change -eq 'True' -and $s.Folded -eq 'True') ($s.Cur + ' / ' + $s.Cards + ' ' + $s.Error)
    Check '-Disk 5: no Cannot be used list while folded' (-not $s.Off) $s.Off
    Check '-Disk 5: the note says which, and from where' ($s.Note -match 'Disk 5 was chosen in Disk General') $s.Note

    $s = Show-Case 'disk1-refused' @('-Disk', '1')
    Check '-Disk 1 (the stick): not chosen, nothing folded' ($s.Cur -eq 'none' -and -not $s.Chosen -and $s.Change -eq 'False') ($s.Cur + ' ' + $s.Error)
    Check '-Disk 1: says why, and the stick stays in the Cannot be used list' ($s.Note -match 'Disk 1 cannot be tested: This is the IanitorPE stick' -and $s.Off -match 'Disk 1 ') $s.Note
    Check '-Disk 1: no probe or fill card (nothing to run)' ($s.Sections -notmatch 'Quick probe' -and $s.Sections -notmatch 'Fill test') $s.Sections
    Check '-Disk 1: the drives that can be tested still show' ($s.Cards -eq '3,4,5,6') $s.Cards

    $s = Show-Case 'disk9-missing' @('-Disk', '9')
    Check '-Disk 9 (not there): nothing chosen, says so' ($s.Cur -eq 'none' -and $s.Note -match 'Disk 9 was not found') $s.Note

    # 1426A: disk 6 in use by Effigi (a note with this test's own, live process)
    [void](Set-IanitorDiskInUse -Tool 'effigi' -Doing 'copying from this disk' -Writes $false -Disk ([pscustomobject]@{ Number = 6; UniqueId = ''; Serial = 'FAKE00000512' }))
    $s = Show-Case 'disk6-inuse' @('-Disk', '6')
    Check 'in use: -Disk 6 is not chosen, says by what' ($s.Cur -eq 'none' -and $s.Note -match 'Disk 6 cannot be tested: In use: Effigi is copying from this disk') ($s.Cur + ' / ' + $s.Note)
    Check 'in use: disk 6 has no card, it is in the Cannot be used list with its reason' ($s.Cards -eq '3,4,5' -and $s.Off -match 'Disk 6 .*In use: Effigi') ($s.Cards + ' / ' + $s.Off)
    [void](Set-IanitorDiskInUse -Tool 'disk-general' -Doing 'changing its partitions' -Writes $true -Disk ([pscustomobject]@{ Number = 3; UniqueId = ''; Serial = '4C5300012309' }))
    $s = Show-Case 'inuse-first'
    Check 'in use: without -Disk the first free drive is chosen (disk 4, not 3)' ($s.Cur -eq '4' -and $s.Off -match 'Disk 3 .*In use: Disk General is changing its partitions') ($s.Cur + ' / ' + $s.Off)
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
''
('{0} OK, {1} failures' -f $script:ok, $script:fail)
if ($script:fail) { exit 1 } else { exit 0 }
