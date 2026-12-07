# test-window.ps1 - the Fake drive check's window on the test drives (fake-drives.json; never a real drive): the
# shared disk list (1421A), -Disk N chosen and folded (1425A), a -Disk that cannot be tested (or whose -DiskKey differs)
# is never chosen: folded on its greyed card with the reason (1500 1501), the decimal units of the card (1523), and a
# drive another tool is using (1426A). Each case draws the window (-RenderPng) and writes what it shows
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
    # every window runs with a timeout: a hung window or a crash box is killed here, never left on the desktop
    $quoted = @($a | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } })
    $proc = Start-Process -FilePath (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -ArgumentList $quoted -PassThru -WindowStyle Hidden
    if (-not $proc.WaitForExit(90000)) { try { $proc.Kill() } catch { }; $script:fail++; 'FAIL  the ' + $Name + ' window did not finish in 90 s and was closed' }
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
    # 1523: the card in the drive's own (decimal) units, and what Windows shows said once
    Check '1523: the title says 2.0 TB, like the lines under it' ($s.CardText -match 'Disk 3:.*SanDisk Extreme 2TB \(test\)   2\.0 TB') $s.CardText
    Check '1523: "Says it holds 2.0 TB" and the units note, once on the card' ($s.CardText -match 'Says it holds 2\.0 TB' -and $s.CardText -match 'Windows shows this as 1\.8 TB \(it counts 1 TB as 1024 GB\)\.') $s.CardText
    Check '1523: the Kingston: 62.7 GB in the title, "Windows shows this as 58.4 GB"' ($s.CardText -match 'Disk 4:.*Kingston DataTraveler 64GB \(test\)   62\.7 GB' -and $s.CardText -match 'Windows shows this as 58\.4 GB \(it counts 1 GB as 1024 MB\)') $s.CardText

    $s = Show-Case 'disk5-folded' @('-Disk', '5', '-From', 'disk-general', '-FromPid', [string]$PID)
    Check '-Disk 5: disk 5 chosen, only its card and Change disk...' ($s.Cur -eq '5' -and $s.Cards -eq '5' -and $s.Chosen -eq '5' -and $s.Change -eq 'True' -and $s.Folded -eq 'True') ($s.Cur + ' / ' + $s.Cards + ' ' + $s.Error)
    Check '-Disk 5: no Cannot be used list while folded' (-not $s.Off) $s.Off
    Check '-Disk 5: the note says which, and from where' ($s.Note -match 'Disk 5 was chosen in Disk Generalmajor') $s.Note

    # 1500 1501: a -Disk that cannot be tested is never chosen; the list stays folded on its greyed card, with the reason
    $s = Show-Case 'disk1-refused' @('-Disk', '1', '-From', 'disk-general')
    Check '-Disk 1 (the stick): not chosen, folded on its greyed card' ($s.Cur -eq 'none' -and -not $s.Chosen -and $s.Cards -eq '1' -and $s.Greyed -eq '1' -and $s.Change -eq 'True' -and $s.Folded -eq 'True') ($s.Cur + ' / ' + $s.Cards + ' ' + $s.Error)
    Check '-Disk 1: says why, in the shared words (1507)' ($s.Note -ceq 'Disk 1 cannot be tested. It is the IanitorPE stick.') $s.Note
    Check '-Disk 1: the greyed card shows the reason' ($s.CardText -match 'This is the IanitorPE stick\.') $s.CardText
    Check '-Disk 1: no probe or fill card (nothing to run)' ($s.Sections -notmatch 'Quick probe' -and $s.Sections -notmatch 'Fill test') $s.Sections

    $s = Show-Case 'disk9-missing' @('-Disk', '9', '-From', 'disk-general')
    Check '-Disk 9 (not there): nothing chosen, every drive shows, says so' ($s.Cur -eq 'none' -and $s.Cards -eq '3,4,5,6' -and $s.Folded -eq 'False' -and $s.Note -ceq 'Disk 9 (asked for by Disk Generalmajor) is not here any more.') ($s.Cur + ' / ' + $s.Cards + ' / ' + $s.Note)

    # 1501: the disk key of another drive under that number: not the drive the sender meant; folded on its greyed card
    $s = Show-Case 'disk5-changed' @('-Disk', '5', '-DiskKey', 'u:another', '-From', 'disk-general')
    Check '-DiskKey of another drive: not chosen, folded on the greyed card, says so' ($s.Cur -eq 'none' -and $s.Cards -eq '5' -and $s.Greyed -eq '5' -and $s.Folded -eq 'True' -and $s.Note -match '^Disk 5 is not the disk Disk Generalmajor meant any more') ($s.Cur + ' / ' + $s.Cards + ' / ' + $s.Note)
    $s = Show-Case 'disk5-key' @('-Disk', '5', '-DiskKey', 's:SMALL0000096_100663296', '-From', 'disk-general')
    Check '-DiskKey of this very drive: chosen as before' ($s.Cur -eq '5' -and $s.Chosen -eq '5' -and $s.Folded -eq 'True') ($s.Cur + ' / ' + $s.Note)

    # 1426A: disk 6 in use by Effigi (a note with this test's own, live process)
    [void](Set-IanitorDiskInUse -Tool 'effigi' -Doing 'copying from this disk' -Writes $false -Disk ([pscustomobject]@{ Number = 6; UniqueId = ''; Serial = 'FAKE00000512' }))
    $s = Show-Case 'disk6-inuse' @('-Disk', '6')
    Check 'in use: -Disk 6 is not chosen, says by what (1507 words)' ($s.Cur -eq 'none' -and $s.Note -match '^Disk 6 cannot be tested now: Effigi is copying from it \(since ') ($s.Cur + ' / ' + $s.Note)
    Check 'in use: disk 6 is the one greyed card, with its reason' ($s.Cards -eq '6' -and $s.Greyed -eq '6' -and $s.CardText -match 'In use: Effigi is copying from this disk' -and $s.Folded -eq 'True') ($s.Cards + ' / ' + $s.CardText)
    [void](Set-IanitorDiskInUse -Tool 'disk-general' -Doing 'changing its partitions' -Writes $true -Disk ([pscustomobject]@{ Number = 3; UniqueId = ''; Serial = '4C5300012309' }))
    $s = Show-Case 'inuse-first'
    Check 'in use: without -Disk the first free drive is chosen (disk 4, not 3)' ($s.Cur -eq '4' -and $s.Off -match 'Disk 3 .*In use: Disk Generalmajor is changing its partitions') ($s.Cur + ' / ' + $s.Off)
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
''
('{0} OK, {1} failures' -f $script:ok, $script:fail)
if ($script:fail) { exit 1 } else { exit 0 }
