<#
  tests\disksuite\test-disksuite.ps1 - checks the disk suite's shared parts (owntools\IanitorDiskShared.ps1 and
  owntools\IanitorDiskCard.ps1, 1421A-1429A): in-use notes (1426A, with the folder override and a dead process),
  the "what changed" lines (1428A), the one IanitorPE stick finder (253, Storage cmdlets replaced by stand-ins; also
  through Viper's Get-FgStickLetters / Get-FgDisks and Effigi's Get-EfStickDisks), the hand-off arguments (1427A),
  and a render smoke test of the card and the list (1425A folding). Section 5 and 6 also check the interface review's
  fixes: 1500 (folding on a refused disk, the hand-off rule), 1501 (-DiskKey), 1502 (the Windows line), 1503 (notes
  from a tool's own process), 1504 (the bar), 1505 (the Cannot be used list), 1506 (one invariant size format), 1507
  (one set of refusal words), 1509 (a wipe warned in red), 1511 (disks changed). No disk is read or written.
  Usage:  & '<repo>\tests\disksuite\test-disksuite.ps1' [-Work <folder>]   (default: a new folder under the user's
  temp folder, removed at the end unless -Keep). Exit code = number of failures. ASCII only.
#>
param([string]$Work = '', [switch]$Keep)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (-not $Work) { $Work = Join-Path ([IO.Path]::GetTempPath()) ('ianitor-disksuite-test-' + [guid]::NewGuid().ToString('N').Substring(0, 8)) }
New-Item -ItemType Directory -Force -Path $Work | Out-Null
$script:fails = 0; $script:passes = 0
function Check([string]$What, [bool]$Ok, [string]$Detail = '') {
    if ($Ok) { $script:passes++; Write-Host ('PASS ' + $What) } else { $script:fails++; Write-Host ('FAIL ' + $What + $(if ($Detail) { '  [' + $Detail + ']' } else { '' })) -ForegroundColor Red }
}

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
. (Join-Path $repo 'owntools\IanitorTheme.ps1')
. (Join-Path $repo 'owntools\IanitorCommon.ps1')
. (Join-Path $repo 'owntools\IanitorDiskShared.ps1')
. (Join-Path $repo 'owntools\IanitorDiskCard.ps1')

# ---------------------------------------------------------------------------
# 1. in-use notes (1426A)
# ---------------------------------------------------------------------------
$oldEnv = $env:IANITOR_INUSE_DIR
$env:IANITOR_INUSE_DIR = Join-Path $Work 'inuse'
Check '1a the folder follows IANITOR_INUSE_DIR' ((Get-IanitorInUseDir) -eq $env:IANITOR_INUSE_DIR)
$env:IANITOR_INUSE_DIR = $null   # removes it on both shells (PowerShell 7 keeps an empty variable for '')
Check '1b without it: under the temp folder' ((Get-IanitorInUseDir) -eq (Join-Path ([IO.Path]::GetTempPath()) 'ianitor-inuse'))
$env:IANITOR_INUSE_DIR = Join-Path $Work 'inuse'
$d3 = [pscustomobject]@{ Number = 3; UniqueId = 'UID-3'; Serial = 'WD-AAA111222' }
$f = Set-IanitorDiskInUse -Tool 'effigi' -Doing 'copying from this disk' -Writes $false -Disk $d3
Check '1c a note is one file per (disk, tool)' ((Test-Path -LiteralPath $f) -and ([IO.Path]::GetFileName($f) -eq 'disk3-effigi.json')) $f
$j = [IO.File]::ReadAllText($f) | ConvertFrom-Json
Check '1d the note holds tool, what, writes, number, UniqueId, serial, PID, start' ($j.Tool -eq 'effigi' -and $j.Doing -eq 'copying from this disk' -and $j.Writes -eq $false -and $j.Number -eq 3 -and $j.UniqueId -eq 'UID-3' -and $j.Serial -eq 'WD-AAA111222' -and $j.Pid -eq $PID -and $j.Since)
$n = @(Get-IanitorDiskInUse -Disk $d3)
Check '1e Get finds it for the disk' ($n.Count -eq 1 -and $n[0].Tool -eq 'effigi')
Check '1f ... not for another number' (@(Get-IanitorDiskInUse -Disk ([pscustomobject]@{ Number = 4; UniqueId = 'UID-3' })).Count -eq 0)
Check '1g ... not when the number is now another disk (UniqueId differs)' (@(Get-IanitorDiskInUse -Disk ([pscustomobject]@{ Number = 3; UniqueId = 'UID-OTHER' })).Count -eq 0)
Check '1h ... -ExceptProcessId leaves out our own' (@(Get-IanitorDiskInUse -Disk $d3 -ExceptProcessId $PID).Count -eq 0)
$hm = (Get-Date).ToString('HH:mm', [Globalization.CultureInfo]::InvariantCulture)
$tw = Get-IanitorInUseText -Disk $d3 -ForWriting $true
Check '1i the refusal text for a writing tool' ($tw -eq ('In use: Effigi is copying from this disk (since ' + $hm + '). Wait until it has finished.')) $tw
$tr = Get-IanitorInUseText -Disk $d3 -ForWriting $false
Check '1j the warning text for a reading tool' ($tr -like ('In use: Effigi is copying from this disk (since ' + $hm + '). You can go on*')) $tr
Check '1k a free disk: no text' ((Get-IanitorInUseText -Disk ([pscustomobject]@{ Number = 9 }) -ForWriting $true) -eq '')
Clear-IanitorDiskInUse -Tool 'effigi' -Number 3 -ProcessId ($PID + 1)
Check '1l Clear by another process leaves the note' (Test-Path -LiteralPath $f)
Clear-IanitorDiskInUse -Tool 'effigi' -Number 3
Check '1m Clear by its own process removes it' (-not (Test-Path -LiteralPath $f))
# a note of a process that has ended is dropped (and its file deleted)
$p = Start-Process -FilePath (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -ArgumentList @('-NoProfile', '-Command', 'exit 0') -WindowStyle Hidden -PassThru
$p.WaitForExit()
$fd = Set-IanitorDiskInUse -Tool 'footgun' -Doing 'wiping this disk' -Writes $true -Disk $d3 -ProcessId $p.Id
Check '1n a dead process''s note is not returned' (@(Get-IanitorDiskInUse -Disk $d3).Count -eq 0)
Check '1o ... and its file is deleted' (-not (Test-Path -LiteralPath $fd))
# a PID used again by a newer process: the note is older than the process
$fr = Set-IanitorDiskInUse -Tool 'testdisk' -Doing 'searching this disk' -Writes $false -Disk $d3 -Since (Get-Date).AddDays(-2)
Check '1p a note older than its process (PID used again) is dropped' (@(Get-IanitorDiskInUse -Disk $d3).Count -eq 0 -and -not (Test-Path -LiteralPath $fr))
$t2 = Get-IanitorInUseText -Disk $d3 -ForWriting $true -Notes @([pscustomobject]@{ Tool = 'footgun'; ToolName = 'Viper'; Doing = 'wiping this disk'; Writes = $true; Since = (Get-Date).AddDays(-1).ToString('o') })
Check '1q an older note says the day' ($t2 -match '\(since \d{1,2} [A-Z][a-z]{2} \d\d:\d\d\)') $t2
$env:IANITOR_INUSE_DIR = $oldEnv

# ---------------------------------------------------------------------------
# 2. what changed (1428A)
# ---------------------------------------------------------------------------
$before = @([pscustomobject]@{ Number = 0; Model = 'Samsung 980'; Size = 500GB; UniqueId = 'U0'; Partitions = @(1, 2, 3) },
            [pscustomobject]@{ Number = 2; Model = 'WD Blue'; Size = 1TB; UniqueId = 'U2'; Partitions = @(1) },
            [pscustomobject]@{ Number = 4; Model = 'Old stick'; Size = 8GB; UniqueId = 'U4'; Partitions = @(1); IsOffline = $false })
$after = @([pscustomobject]@{ Number = 0; Model = 'Samsung 980'; Size = 500GB; UniqueId = 'U0'; Partitions = @(1, 2, 3) },
           [pscustomobject]@{ Number = 2; Model = 'WD Blue'; Size = 1TB; UniqueId = 'U2'; Partitions = @(1, 2, 3) },
           [pscustomobject]@{ Number = 3; Model = 'SanDisk Ultra'; Size = 32GB; UniqueId = 'U3'; Partitions = @() })
$lines = @(Compare-IanitorDiskLists -Before $before -After $after)
Check '2a plugged in' ($lines -contains ('Disk 3 was plugged in (SanDisk Ultra, ' + (Format-IanitorDiskSize 32GB) + ')')) ($lines -join ' | ')
Check '2b partitions' ($lines -contains 'Disk 2 now has 3 partitions') ($lines -join ' | ')
Check '2c removed' ($lines -contains ('Disk 4 was removed (Old stick, ' + (Format-IanitorDiskSize 8GB) + ')')) ($lines -join ' | ')
Check '2d nothing else' ($lines.Count -eq 3) ($lines -join ' | ')
Check '2e the same list: no lines' (@(Compare-IanitorDiskLists -Before $before -After $before).Count -eq 0)
$l2 = @(Compare-IanitorDiskLists -Before @([pscustomobject]@{ Number = 1; UniqueId = 'A'; PartitionCount = 2; IsOffline = $false }) -After @([pscustomobject]@{ Number = 1; UniqueId = 'A'; PartitionCount = 1; IsOffline = $true }))
Check '2f one partition, offline' (($l2 -contains 'Disk 1 now has 1 partition') -and ($l2 -contains 'Disk 1 went offline')) ($l2 -join ' | ')

# ---------------------------------------------------------------------------
# 3. the IanitorPE stick finder (253), Storage cmdlets replaced by stand-ins
# ---------------------------------------------------------------------------
function Get-Partition {
    [CmdletBinding()] param($DiskNumber = $null, $DriveLetter = $null)
    $all = @([pscustomobject]@{ DiskNumber = 0; DriveLetter = 'D'; PartitionNumber = 1 },
             [pscustomobject]@{ DiskNumber = 4; DriveLetter = 'E'; PartitionNumber = 1 },
             [pscustomobject]@{ DiskNumber = 5; DriveLetter = 'F'; PartitionNumber = 1 },
             [pscustomobject]@{ DiskNumber = 6; DriveLetter = 'G'; PartitionNumber = 1 },
             [pscustomobject]@{ DiskNumber = 7; DriveLetter = 'X'; PartitionNumber = 1 })
    if ($DriveLetter) {
        if ($DriveLetter -eq 'F') { throw 'stale letter (test)' }   # disk 5: found only from its own partitions
        $hit = @($all | Where-Object { $_.DriveLetter -eq $DriveLetter }); if (-not $hit.Count) { throw 'no such letter (test)' }; return $hit
    }
    if ($null -ne $DiskNumber) { return @($all | Where-Object { $_.DiskNumber -eq $DiskNumber }) }
    return $all
}
$sf = Get-IanitorStickDisks -StickLetters @('E', 'F') -PeSourceLetter 'D'
Check '3a way 1: the stick letter''s disk' ($sf.Stick.ContainsKey(4))
Check '3b way 2: a stick letter on the disk''s own partitions' ($sf.Stick.ContainsKey(5))
Check '3c the PE source drive''s disk' ($sf.Source.ContainsKey(0))
Check '3d the disk holding X:' ($sf.Running.ContainsKey(7))
Check '3e an ordinary disk is none of them' (-not $sf.Stick.ContainsKey(6) -and -not $sf.Source.ContainsKey(6) -and -not $sf.Running.ContainsKey(6))
Check '3f Test-IanitorStickDisk' ((Test-IanitorStickDisk -Finder $sf -Number 4) -eq 'stick' -and (Test-IanitorStickDisk -Finder $sf -Number 0) -eq 'source' -and (Test-IanitorStickDisk -Finder $sf -Number 7) -eq 'running' -and (Test-IanitorStickDisk -Finder $sf -Number 6) -eq '')
Check '3g Test-IanitorStickDisk with the caller''s own letters' ((Test-IanitorStickDisk -Finder $sf -Number 9 -Letters @('f')) -eq 'stick')
$sf2 = Get-IanitorStickDisks -StickLetters @('E', 'F') -PeSourceLetter '' -NoPartitionScan
Check '3h -NoPartitionScan: way 1 only' ($sf2.Stick.ContainsKey(4) -and -not $sf2.Stick.ContainsKey(5) -and -not $sf2.Source.Count)
function Get-IanitorWinStickLetterHits { return @('E', 'F') }
function Get-IanitorWinPeSourceLetter { return 'D' }
Check '3i Get-IanitorStickLetters uses the letter scan' ((@(Get-IanitorStickLetters) -join ',') -eq 'E,F')
. (Join-Path $repo 'owntools\IanitorEffigi.ps1')
$ef = Get-EfStickDisks
Check '3j Effigi''s Get-EfStickDisks uses the shared finder (both ways, source, X:)' ($ef.ContainsKey(4) -and $ef.ContainsKey(5) -and $ef.ContainsKey(0) -and $ef.ContainsKey(7) -and -not $ef.ContainsKey(6)) (($ef.Keys | Sort-Object) -join ',')
Check '3j2 ... in the shared words (1507), the strongest reason per disk' ($ef[5] -eq 'This is the IanitorPE stick.' -and $ef[0] -eq 'IanitorPE was started from this disk.' -and $ef[7] -eq 'This disk holds the running IanitorPE (X:).') (($ef.Keys | Sort-Object | ForEach-Object { [string]$_ + '=' + $ef[$_] }) -join ' / ')
. (Join-Path $repo 'footgun\IanitorWipe.ps1')
Check '3k Viper loads the shared file' ($script:FgHaveShared)
Check '3l Viper''s Get-FgStickLetters = the shared letters' ((@(Get-FgStickLetters) -join ',') -eq 'E,F') (@(Get-FgStickLetters) -join ',')
function Test-FgIsPe { return $true }
function Open-IanitorProbeSource { throw 'no disk is read in this test' }
function Get-PhysicalDisk { return @() }
function Get-Volume { [CmdletBinding()] param([Parameter(ValueFromPipeline = $true)]$InputObject) process { throw 'no volume (test)' } }
function Get-Disk {
    [CmdletBinding()] param()
    foreach ($n in 0, 4, 5, 6) { [pscustomobject]@{ Number = $n; PartitionStyle = 'GPT'; NumberOfPartitions = 1; IsBoot = $false; IsSystem = $false; BusType = 'USB'; Size = [uint64]16GB; SerialNumber = ('SER00' + $n); FriendlyName = ('Test ' + $n); LogicalSectorSize = 512; UniqueId = ('U' + $n); Location = 'test'; OperationalStatus = 'Online'; IsReadOnly = $false } }
}
$fg = @(Get-FgDisks -NoProbe -NoHive)
$ref = @{}; foreach ($d in $fg) { $ref[$d.Number] = (@($d.Refuse) -join ' | ') }
Check '3m Viper refuses disk 4 (stick by letter) in the shared words (1507)' ($ref[4] -ceq (Get-IanitorWhy -Reason stick -Doing wipe)) $ref[4]
Check '3n Viper refuses disk 5 (stick letter on its own partitions)' ($ref[5] -match 'IanitorPE stick') $ref[5]
Check '3o Viper refuses disk 0 (the PE source) in the shared words (1507)' ($ref[0] -ceq (Get-IanitorWhy -Reason source -Doing wipe)) $ref[0]
Check '3p Viper does not refuse disk 6' ($ref[6] -eq '') $ref[6]
Remove-Item Function:\Get-Partition, Function:\Get-Disk, Function:\Get-PhysicalDisk, Function:\Get-Volume, Function:\Get-IanitorWinStickLetterHits, Function:\Get-IanitorWinPeSourceLetter -ErrorAction SilentlyContinue

# ---------------------------------------------------------------------------
# 4. hand-off arguments (1427A)
# ---------------------------------------------------------------------------
. (Join-Path $repo 'owntools\IanitorDiskShared.ps1')   # again: the Win functions back
$a = Get-IanitorDiskToolArgs -Tool 'effigi' -Disk 3 -From 'testdisk' -FromPid 4242
Check '4a Effigi: its script is found' ($a.Script -eq (Join-Path $repo 'owntools\ianitor-effigi.ps1')) $a.Script
Check '4b Effigi: -OldDisk N -From <sender> -FromPid P' (($a.Args -join ' ') -eq '-OldDisk 3 -From testdisk -FromPid 4242') ($a.Args -join ' ')
$a = Get-IanitorDiskToolArgs -Tool 'fakecheck' -Disk 5 -From 'disk-general' -FromPid 4242
Check '4c Fake drive check: -Disk N -From <sender> -FromPid P (part 2b)' (($a.Args -join ' ') -eq '-Disk 5 -From disk-general -FromPid 4242' -and -not $a.Dropped.Count) ($a.Args -join ' ')
$a = Get-IanitorDiskToolArgs -Tool 'footgun' -Disk 2 -From 'disk-general' -FromPid 4242
Check '4d Viper: found in footgun\ (repo fallback)' ($a.Script -eq (Join-Path $repo 'footgun\ianitor-footgun.ps1')) $a.Script
Check '4d2 Viper: -Disk N -From <sender> -FromPid P (1422A, part 2b)' (($a.Args -join ' ') -eq '-Disk 2 -From disk-general -FromPid 4242' -and -not $a.Dropped.Count) ($a.Args -join ' ')
$a = Get-IanitorDiskToolArgs -Tool 'footgun' -Disk 2 -DiskKey 'u:FAKE-2' -From 'disk-general' -FromPid 4242
Check '4d3 Viper takes -DiskKey now (1501): passed, not dropped' (($a.Args -join ' ') -eq '-Disk 2 -DiskKey u:FAKE-2 -From disk-general -FromPid 4242' -and -not ($a.Dropped -contains 'DiskKey')) (($a.Args -join ' ') + ' / dropped: ' + ($a.Dropped -join ','))
$fake = Join-Path $Work 'fake-tool.ps1'
[IO.File]::WriteAllText($fake, ('param([int]$Disk = -1, [string]$From = ' + "''" + ')' + "`r`n" + '"disk $Disk from $From"'))
$a = Get-IanitorDiskToolArgs -Tool 'testdisk' -Disk 7 -From 'effigi' -Script $fake
Check '4e a script that takes -Disk and -From gets both' (($a.Args -join ' ') -eq '-Disk 7 -From effigi' -and -not $a.Dropped.Count) ($a.Args -join ' ')
$a = Get-IanitorDiskToolArgs -Tool 'unformat' -Script $fake
Check '4f no disk: no arguments' ($a.Args.Count -eq 0)
Check '4g the way back''s button texts' ((Get-IanitorBackText 'testdisk') -eq 'Find lost partitions on the copy' -and (Get-IanitorBackText 'unformat') -eq 'Recover files from the copy' -and (Get-IanitorBackText 'disk-general') -eq 'Back to Disk Generalmajor' -and (Get-IanitorBackText 'footgun') -eq '')
Check '4h tool names' ((Get-IanitorDiskToolName 'disk-general') -eq 'Disk Generalmajor' -and (Get-IanitorDiskToolName 'fakecheck') -eq 'Litmus (fake drive check)')
$threw = $false; try { [void](Get-IanitorDiskToolArgs -Tool 'nosuchtool') } catch { $threw = $true }
Check '4i an unknown tool is refused' $threw

# ---------------------------------------------------------------------------
# 5. the card and the list: drawn (render smoke test)
# ---------------------------------------------------------------------------
$form = New-Object System.Windows.Forms.Form; $form.Width = 700; $form.Height = 900; $form.BackColor = $IanitorTheme.Slate
$list = New-Object System.Windows.Forms.Panel; $list.Location = New-Object System.Drawing.Point(10, 10); $list.Size = New-Object System.Drawing.Size(660, 860); $form.Controls.Add($list)
# Effigi's shape (Kind, IsNtfs, Fs) and Viper's (Type, FileSystem, Letter)
$efDisk = [pscustomobject]@{ Number = 1; Model = 'Old Disk WD10'; Size = [long]256MB; Bus = 'SATA'; Media = 'HDD'; Style = 'GPT'; DiskGuid = '2E76949D-0000-0000-0000-000000000000'; SectorSize = 512; Serial = 'WD-OLD123456'; SerialOk = $true; TableNote = ''
    Partitions = @([pscustomobject]@{ Offset = [long]1MB; Size = [long]32MB; Kind = 'efi'; IsNtfs = $false; Fs = 'FAT32'; Name = 'EFI system partition' }, [pscustomobject]@{ Offset = [long]50MB; Size = [long]150MB; Kind = 'data'; IsNtfs = $true; Fs = 'NTFS'; Name = 'Basic data partition' }) }
$fgDisk = [pscustomobject]@{ Number = 4; Model = 'SanDisk Ultra'; Size = [uint64]32GB; Bus = 'USB'; Media = ''; Style = 'MBR'; SectorSize = 512; Serial = '0000'; UniqueId = 'U4'
    Partitions = @([pscustomobject]@{ Number = 1; Letter = 'F'; Size = [uint64]30GB; Offset = [uint64]1MB; Type = 'IFS'; FileSystem = 'exFAT'; Label = 'PHOTOS' }) }
Check '5a the ID line (Effigi''s words)' ((Get-IanitorCardIdLine $efDisk) -eq 'GUID 2e76949d, 512-byte sectors, serial WD-OLD123456') (Get-IanitorCardIdLine $efDisk)
Check '5b the ID line without a usable serial' ((Get-IanitorCardIdLine $fgDisk) -like 'sig 00000000, 512-byte sectors, no usable serial') (Get-IanitorCardIdLine $fgDisk)
Check '5c partition text, Effigi''s shape' ((Get-IanitorPartText $efDisk.Partitions[1]) -eq ('Data NTFS  ' + (Format-IanitorDiskSize 150MB))) (Get-IanitorPartText $efDisk.Partitions[1])
Check '5d partition text, Viper''s shape' ((Get-IanitorPartText $fgDisk.Partitions[0]) -eq ('F: PHOTOS exFAT  ' + (Format-IanitorDiskSize 30GB))) (Get-IanitorPartText $fgDisk.Partitions[0])
# 2485A (9 Dec 2026): a partition whose file system was read says how much is free
$fgFree = [pscustomobject]@{ Number = 1; Letter = 'F'; Size = [uint64]30GB; Offset = [uint64]1MB; Type = 'IFS'; FileSystem = 'exFAT'; Label = 'PHOTOS'; FreeSpace = [uint64]12GB }
Check '5d2 ... with FreeSpace: "<size>, <free> free"' ((Get-IanitorPartText $fgFree) -eq ('F: PHOTOS exFAT  ' + (Format-IanitorDiskSize 30GB) + ', ' + (Format-IanitorDiskSize 12GB) + ' free')) (Get-IanitorPartText $fgFree)
$script:StripCalls = 0; $script:Clicked = $null
$btn = New-IanitorButton -Text 'Wipe this disk...' -Width 140 -Height 30
$card = New-IanitorDiskCard -Disk $efDisk -Width 640 -Lines @('A line of the tool''s own') -Warn @('In use: TestDisk-I is searching this disk (since 14:02). You can go on; both will be slower.') `
    -Buttons @($btn) -Chosen -Live -OnClick { param($t) $script:Clicked = $t } -Data @{ IsOld = $true } -StripPaint { param($c, $g, $t) $script:StripCalls++ }
$list.Controls.Add($card)
Check '5e the card''s tag: disk, chosen, data, strip' ($card.Tag.IdcCard -and $card.Tag.Disk -eq $efDisk -and $card.Tag.Chosen -and $card.Tag.IsOld -and $card.Tag.Strip -is [System.Windows.Forms.Control])
Check '5f the tool''s button is on the card' (@($card.Controls | Where-Object { $_ -is [System.Windows.Forms.FlowLayoutPanel] -and $_.Controls.Contains($btn) }).Count -eq 1)
$warnLab = @($card.Controls | Where-Object { $_ -is [System.Windows.Forms.Label] -and $_.Text -like 'In use:*' })
Check '5g the warning line is amber' ($warnLab.Count -eq 1 -and $warnLab[0].ForeColor.ToArgb() -eq $IanitorTheme.Warn.ToArgb())
Invoke-IanitorCardClick $card.Controls[1]
Check '5h a click on the card reaches OnClick with its tag' ($script:Clicked -and $script:Clicked.Disk -eq $efDisk)
$off = New-IanitorDiskCard -Disk $fgDisk -Width 640 -Why 'This is the IanitorPE stick. It cannot be wiped from here.' -Live -OnClick { param($t) $script:Clicked = 'off' }
$script:Clicked = $null; Invoke-IanitorCardClick $off
Check '5i a card that cannot be used is Off and not clickable' ($off.Tag.Off -and $null -eq $script:Clicked)
$map = New-Object System.Windows.Forms.Panel; $map.Height = 52
$own = New-IanitorDiskCard -Disk $fgDisk -Width 640 -Strip $map
Check '5j the tool''s own strip is used, its height kept' ($own.Tag.Strip -eq $map -and $map.Height -eq 52 -and $map.Width -eq 612)
$bmp = New-Object System.Drawing.Bitmap(660, 860); $form.Show(); [System.Windows.Forms.Application]::DoEvents()
$list.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, 660, 860)))
Check '5k the card draws, and the strip hook runs' ($script:StripCalls -gt 0)
$bmp.Save((Join-Path $Work 'card.png'), [System.Drawing.Imaging.ImageFormat]::Png)
# the list: usable cards, then one dim "Cannot be used:" label
$list.Controls.Clear()
$items = @(@{ Disk = $efDisk; Why = '' }, @{ Disk = $fgDisk; Why = 'This is the Ianitor stick you started from.' })
$mk = { param($it) New-IanitorDiskCard -Disk $it.Disk -Width 640 }
$y = Add-IanitorDiskList -List $list -Width 640 -Items $items -NewCard $mk
$labs = @($list.Controls | Where-Object { $_ -is [System.Windows.Forms.Label] })
Check '5l the list: one card and one "Cannot be used:" label' ($list.Controls.Count -eq 2 -and $labs.Count -eq 1 -and $labs[0].Text -like ('Cannot be used:*Disk 4  SanDisk Ultra (' + (Format-IanitorDiskSize 32GB) + '): This is the Ianitor stick you started from.')) ($labs | ForEach-Object { $_.Text })
Check '5m it returns the y under the last control' ($y -gt 0 -and $y -eq ($labs[0].Bottom + 8))
$list.Controls.Clear()
$y = Add-IanitorDiskList -List $list -Width 640 -Items @() -NewCard $mk -Empty 'No disk found.'
Check '5n nothing usable: the -Empty text' ($list.Controls.Count -eq 1 -and $list.Controls[0].Text -eq 'No disk found.')
# 1425A folded: only the chosen card and "Change disk..."
$list.Controls.Clear()
$d2 = [pscustomobject]@{ Number = 2; Model = 'New Disk SSD'; Size = [long]400MB; Bus = 'NVMe'; Partitions = @() }
$items = @(@{ Disk = $efDisk; Why = '' }, @{ Disk = $d2; Why = '' }, @{ Disk = $fgDisk; Why = 'the stick' })
$script:Unfolded = $false
$y = Add-IanitorDiskList -List $list -Width 640 -Items $items -NewCard $mk -Folded -ChosenNumber 2 -OnUnfold { $script:Unfolded = $true }
$btns = @($list.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] })
Check '5o folded: the chosen card and one "Change disk..." button, nothing else' ($list.Controls.Count -eq 2 -and $list.Controls[0].Tag.Disk -eq $d2 -and $btns.Count -eq 1 -and $btns[0].Text -eq 'Change disk...' -and $btns[0].Image)
$btns[0].PerformClick(); [System.Windows.Forms.Application]::DoEvents()
Check '5p "Change disk..." runs OnUnfold' $script:Unfolded
$list.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, 660, 860))); $bmp.Save((Join-Path $Work 'list-folded.png'), [System.Drawing.Imaging.ImageFormat]::Png)
$list.Controls.Clear()
$mkOff = { param($it) New-IanitorDiskCard -Disk $it.Disk -Width 640 -Why ([string]$it.Why) }
$y = Add-IanitorDiskList -List $list -Width 640 -Items $items -NewCard $mkOff -Folded -ChosenNumber 4 -Line 'Disk 4 cannot be wiped. It is the IanitorPE stick.' -LineBad
$cards = @($list.Controls | Where-Object { $_.Tag -is [hashtable] -and $_.Tag.ContainsKey('IdcCard') })
$lab0 = @($list.Controls | Where-Object { $_ -is [System.Windows.Forms.Label] })
Check '5q 1500: folded on a refused disk: its greyed card, "Change disk...", nothing else' ($cards.Count -eq 1 -and $cards[0].Tag.Disk -eq $fgDisk -and $cards[0].Tag.Off -and @($list.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] }).Count -eq 1 -and -not @($lab0 | Where-Object { $_.Text -like 'Cannot be used:*' }).Count)
Check '5q2 1500: the hand-off line on top, in red' ($lab0.Count -eq 1 -and $lab0[0].Text -like 'Disk 4 cannot be wiped.*' -and $lab0[0].ForeColor.ToArgb() -eq $IanitorTheme.Bad.ToArgb() -and $lab0[0].Top -lt $cards[0].Top)
$list.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, 660, 860))); $bmp.Save((Join-Path $Work 'list-folded-refused.png'), [System.Drawing.Imaging.ImageFormat]::Png)
$list.Controls.Clear()
$y = Add-IanitorDiskList -List $list -Width 640 -Items $items -NewCard $mk -Folded -ChosenNumber 9
Check '5q3 1500: not folded when the asked-for disk is not there' (@($list.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] }).Count -eq 0 -and $list.Controls.Count -eq 3)
# 1505: the Cannot be used list: the disk in normal text, the reason indented in TextOff, in use with a warning sign
$list.Controls.Clear()
$items = @(@{ Disk = $efDisk; Why = '' }, @{ Disk = $d2; Why = 'In use: Effigi is copying from this disk (since 16:29). Wait until it has finished.' }, @{ Disk = $fgDisk; Why = 'This is the IanitorPE stick.' })
$y = Add-IanitorDiskList -List $list -Width 640 -Items $items -NewCard $mk
$box = @($list.Controls | Where-Object { $_ -is [System.Windows.Forms.Label] -and $_.Text -like 'Cannot be used:*' })
Check '5s 1505: one Label keeps the whole list as its text (the tools'' tests read it)' ($box.Count -eq 1 -and $box[0].Text -like '*Disk 2  New Disk SSD (400 MB): In use: Effigi*' -and $box[0].Text -like '*Disk 4  SanDisk Ultra (*): This is the IanitorPE stick.') ($box | ForEach-Object { $_.Text })
$inner = @(); if ($box.Count) { $inner = @($box[0].Controls[0].Controls) }
$dl = @($inner | Where-Object { $_ -is [System.Windows.Forms.Label] -and $_.Text -like 'Disk 2  *' })
$rl = @($inner | Where-Object { $_ -is [System.Windows.Forms.Label] -and $_.Text -like 'In use:*' })
Check '5t 1505: the disk in normal text, its reason under it, indented, in TextOff' ($dl.Count -eq 1 -and $dl[0].ForeColor.ToArgb() -eq $IanitorTheme.Text.ToArgb() -and $rl.Count -eq 1 -and $rl[0].ForeColor.ToArgb() -eq $IanitorTheme.TextOff.ToArgb() -and $rl[0].Left -gt $dl[0].Left -and $rl[0].Top -ge $dl[0].Bottom)
Check '5u 1505: one warning sign, for the in-use reason only' (@($inner | Where-Object { $_ -is [System.Windows.Forms.PictureBox] }).Count -eq 1)
Check '5v 1505: the list covers its own text (what is seen is the children)' ($box.Count -and $box[0].Controls[0].Height -eq $box[0].Height -and $box[0].Controls[0].Width -eq $box[0].Width)
$list.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, 660, 860))); $bmp.Save((Join-Path $Work 'list-off.png'), [System.Drawing.Imaging.ImageFormat]::Png)
# 1502 1509: the Windows line and the red warning on a card
$list.Controls.Clear()
$c2 = New-IanitorDiskCard -Disk $efDisk -Width 640 -WindowsLine 'Windows found on C:, computer name SHOP-PC-07' -Danger @('Viper is wiping this disk (since 15:56): what you copy will be partly or wholly erased.') -Live -OnClick { param($t) $script:Clicked = $t }
$wl = @($c2.Controls | Where-Object { $_ -is [System.Windows.Forms.Label] -and $_.Text -like 'Windows found on C:*' })
$dg = @($c2.Controls | Where-Object { $_ -is [System.Windows.Forms.Label] -and $_.Text -like 'Viper is wiping*' })
Check '5w 1502: the card shows the Windows line in normal text' ($wl.Count -eq 1 -and $wl[0].ForeColor.ToArgb() -eq $IanitorTheme.Text.ToArgb())
Check '5x 1509: -Danger is red and the card stays usable' ($dg.Count -eq 1 -and $dg[0].ForeColor.ToArgb() -eq $IanitorTheme.Bad.ToArgb() -and -not $c2.Tag.Off)
$list.Controls.Add($c2); $list.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, 660, 860))); $bmp.Save((Join-Path $Work 'card-windows-danger.png'), [System.Drawing.Imaging.ImageFormat]::Png)
# 1504: the bar's colours and words
$exfat = [pscustomobject]@{ Number = 1; Letter = 'G'; Size = [uint64]62MB; Offset = [uint64]1MB; Type = 'Basic'; FileSystem = 'exFAT'; Label = '' }
$msr = [pscustomobject]@{ Offset = [long]1MB; Size = [long]16MB; Kind = 'msr'; IsNtfs = $false; Fs = ''; Name = 'Microsoft reserved' }
Check '5y 1504: a non-NTFS data partition has its own fill (not the faint line colour), and differs from NTFS' ((Get-IanitorPartColor $exfat).ToArgb() -ne $IanitorTheme.LineSoft.ToArgb() -and (Get-IanitorPartColor $exfat).ToArgb() -ne $IanitorTheme.Amber.ToArgb() -and (Get-IanitorPartColor $efDisk.Partitions[0]).ToArgb() -eq $IanitorTheme.Info.ToArgb())
Check '5z 1504: the MSR is a visible grey (not the card line colour)' ((Get-IanitorPartColor $msr).ToArgb() -eq $IanitorTheme.TextDim.ToArgb())
$sdisk = [pscustomobject]@{ Number = 5; Size = [long]100GB; Partitions = @([pscustomobject]@{ Offset = [long]1MB; Size = [long]100MB; Kind = 'efi' }, [pscustomobject]@{ Offset = [long]200MB; Size = [long]50GB; Kind = 'data'; IsNtfs = $true; Fs = 'NTFS' }) }
$segs = @(Get-IanitorStripSegments -Disk $sdisk)
Check '5za 1504: the pieces: two partitions and the free space after them (small gaps left out)' ($segs.Count -eq 3 -and -not $segs[0].Free -and -not $segs[1].Free -and $segs[2].Free -and [long]$segs[2].Offset -eq ([long]200MB + [long]50GB)) (($segs | ForEach-Object { [string]$_.Offset + '+' + [string]$_.Size + $(if ($_.Free) { 'F' }) }) -join ' ')
Check '5zb 1504: free space is named "free <size>"' ((Get-IanitorSegmentText $segs[2]) -eq ('free ' + (Format-IanitorDiskSize ([double]$segs[2].Size))))
$bar = New-Object System.Windows.Forms.Panel; $bar.Size = New-Object System.Drawing.Size(4000, 28)   # 1 px = 25 MB here
Check '5zc 1504: the tooltip names a narrow partition (the EFI at the start) and the free space' ((Get-IanitorStripTipAt $bar $sdisk 1) -like 'EFI*' -and (Get-IanitorStripTipAt $bar $sdisk 3990) -like 'free *') ((Get-IanitorStripTipAt $bar $sdisk 1) + ' / ' + (Get-IanitorStripTipAt $bar $sdisk 3990))
# a disk over 215 GB: [Math]::Max(<int>, <double>) took the Int32 overload and overflowed (the crash box in the Fake drive check window)
$big = [pscustomobject]@{ Number = 7; Model = 'Big test disk'; Size = [long]2TB; PartitionStyle = 'GPT'; Partitions = @([pscustomobject]@{ Offset = [long]1MB; Size = [long]100MB; Kind = 'efi' }, [pscustomobject]@{ Offset = [long]200MB; Size = [long]1TB; Kind = 'data'; IsNtfs = $true; Fs = 'NTFS' }) }
$bigErr = ''; $bigSegs = @()
try { $bigSegs = @(Get-IanitorStripSegments -Disk $big) } catch { $bigErr = $_.Exception.Message }
Check '5zd a 2 TB disk: the bar pieces are worked out without an overflow (two partitions and the free space)' ($bigErr -eq '' -and $bigSegs.Count -eq 3 -and $bigSegs[2].Free) $bigErr
$bigErr = ''
try {
    $bb = New-Object System.Drawing.Bitmap(600, 28); $bg2 = [System.Drawing.Graphics]::FromImage($bb)
    $bc = New-Object System.Windows.Forms.Panel; $bc.Size = New-Object System.Drawing.Size(600, 28)
    Invoke-IanitorStripPaint -Ctl $bc -G $bg2 -Disk $big; $bg2.Dispose(); $bb.Dispose()
    [void](Get-IanitorStripTipAt $bc $big 300)
    $list.Controls.Clear(); $cb = New-IanitorDiskCard -Disk $big -Width 640; $list.Controls.Add($cb)
    $list.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, 660, 860))); $bmp.Save((Join-Path $Work 'card-2tb.png'), [System.Drawing.Imaging.ImageFormat]::Png)
} catch { $bigErr = $_.Exception.Message }
Check '5ze a 2 TB disk: the bar paints, the tooltip works and the card draws without an error' ($bigErr -eq '' -and (Test-Path -LiteralPath (Join-Path $Work 'card-2tb.png'))) $bigErr
$bmp.Dispose(); $form.Close(); $form.Dispose()
Check '5r the pictures were written' ((Test-Path -LiteralPath (Join-Path $Work 'card.png')) -and (Test-Path -LiteralPath (Join-Path $Work 'list-folded.png')) -and (Test-Path -LiteralPath (Join-Path $Work 'list-off.png')))

# ---------------------------------------------------------------------------
# 6. the review's fixes in the shared logic (1500 1501 1502 1503 1506 1507 1509 1511)
# ---------------------------------------------------------------------------
# 1506: one size format, the same on a Norwegian PC
$cult = [Threading.Thread]::CurrentThread.CurrentCulture
[Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('nb-NO')
$s1 = Format-IanitorDiskSize 64023257088; $s2 = Format-IanitorDiskSize ([double]1.5TB); $s3 = Format-IanitorDiskSize 400MB; $s4 = Format-IanitorDiskSize -Bytes 2000398934016 -Decimal
. (Join-Path $repo 'owntools\IanitorEffigi.ps1')
$s5 = Format-EfSize 64023257088
[Threading.Thread]::CurrentThread.CurrentCulture = $cult
Check '6a 1506: invariant sizes with a dot on a nb-NO PC' ($s1 -eq '59.6 GB' -and $s2 -eq '1.5 TB' -and $s3 -eq '400 MB') ($s1 + ' / ' + $s2 + ' / ' + $s3)
Check '6b 1506: -Decimal for what is printed on a drive' ($s4 -eq '2.0 TB') $s4
Check '6c 1506: Effigi''s sizes are the shared ones' ($s5 -eq '59.6 GB') $s5
Check '6d 1506: the units note' ((Get-IanitorSizeUnitsNote 2000398934016) -eq 'Windows shows this as 1.8 TB (it counts 1 TB as 1024 GB).') (Get-IanitorSizeUnitsNote 2000398934016)
# 1507: one set of words
Check '6e 1507: the stick, the source, X:, always "the IanitorPE stick"' ((Get-IanitorWhy stick) -eq 'This is the IanitorPE stick.' -and (Get-IanitorStickWhy 'source') -eq 'IanitorPE was started from this disk.' -and (Get-IanitorStickWhy 'running') -eq 'This disk holds the running IanitorPE (X:).' -and (Get-IanitorStickWhy '') -eq '')
Check '6f 1507: the outside-the-PE sentence takes the tool''s verb' ((Get-IanitorWhy -Reason outside -Doing test) -eq 'Outside IanitorPE only virtual test disks (VHD/VHDX) can be tested.')
$l1 = Get-IanitorRefusalLine -Number 1 -Doing wipe -Why (Get-IanitorWhy stick)
$l2 = Get-IanitorRefusalLine -Number 6 -Doing test -Why 'In use: Effigi is copying from this disk (since 16:29). Wait until it has finished.'
$l3 = Get-IanitorRefusalLine -Number 2 -Doing copyto -Why 'Too small: 256 MB, the From disk is 300 MB. The To disk must be at least as big.'
Check '6g 1507: "Disk 1 cannot be wiped. It is the IanitorPE stick."' ($l1 -eq 'Disk 1 cannot be wiped. It is the IanitorPE stick.') $l1
Check '6h 1507: "Disk 6 cannot be tested now: Effigi is copying from it (since 16:29)."' ($l2 -eq 'Disk 6 cannot be tested now: Effigi is copying from it (since 16:29).') $l2
Check '6i 1507: a tool''s own reason joined the same way' ($l3 -eq 'Disk 2 cannot be copied to. Too small: 256 MB, the From disk is 300 MB. The To disk must be at least as big.') $l3
# 1500 1501: the hand-off rule
$hd = @([pscustomobject]@{ Number = 1; UniqueId = 'USBSTOR\DISK&VEN_X 1'; Model = 'A' }, [pscustomobject]@{ Number = 2; UniqueId = 'U2'; Model = 'B' }, [pscustomobject]@{ Number = 3; Serial = 'WD-WCC4 123456'; Size = 1000; Model = 'C' })
$why = { param($d) if ([int]$d.Number -eq 2) { Get-IanitorWhy stick } else { '' } }
$k1 = Get-IanitorDiskKeyArg $hd[0]; $k3 = Get-IanitorDiskKeyArg $hd[2]
Check '6j 1501: the key is one command-line word' ($k1 -notmatch '[\s"&\\]' -and $k3 -notmatch '\s' -and $k1 -ne $k3) ($k1 + ' / ' + $k3)
$h = Resolve-IanitorHandOff -Disks $hd -Number 1 -DiskKey $k1 -From 'disk-general' -Doing wipe -Why $why
Check '6k 1500: the right disk is chosen, folded, with the one note line' ($h.State -eq 'chosen' -and $h.Chosen -eq $hd[0] -and $h.Fold -and -not $h.Bad -and $h.Line -eq 'Disk 1 was chosen in Disk Generalmajor. Compare its card with the real drive. "Change disk..." shows the other disks.') $h.Line
$h = Resolve-IanitorHandOff -Disks $hd -Number 2 -From 'disk-general' -Doing wipe -Why $why
Check '6l 1500: a refused disk is NEVER chosen; folded on it, its reason, a red line' ($h.State -eq 'refused' -and $null -eq $h.Chosen -and $h.Fold -and $h.Bad -and $h.Why -eq 'This is the IanitorPE stick.' -and $h.Line -eq 'Disk 2 cannot be wiped. It is the IanitorPE stick.') $h.Line
$h = Resolve-IanitorHandOff -Disks $hd -Number 9 -From 'disk-general' -Why $why
Check '6m 1500: a missing disk: nothing chosen, not folded, one red line' ($h.State -eq 'missing' -and $null -eq $h.Chosen -and -not $h.Fold -and $h.Bad -and $h.Line -eq 'Disk 9 (asked for by Disk Generalmajor) is not here any more.') $h.Line
$h = Resolve-IanitorHandOff -Disks $hd -Number 1 -DiskKey $k3 -From 'disk-general' -Why $why
Check '6n 1501: another disk under the number is refused, and where the meant one is now is said' ($h.State -eq 'changed' -and $null -eq $h.Chosen -and $h.Fold -and $h.Bad -and $h.Why -eq 'Disk 1 is not the disk Disk Generalmajor meant any more (a disk was plugged in or out). It is disk 3 now.') $h.Why
$h = Resolve-IanitorHandOff -Disks $hd -Number 1 -DiskKey 'u:gone' -Why $why
Check '6o 1501: the meant disk gone, no sender named' ($h.State -eq 'changed' -and $h.Why -eq 'Disk 1 is not the disk you came with any more (a disk was plugged in or out).') $h.Why
$h = Resolve-IanitorHandOff -Disks $hd -Number 3 -Why $why
Check '6p 1501: without a key the number is enough (an older sender)' ($h.State -eq 'chosen' -and $h.Line -eq 'Disk 3 was chosen. Compare its card with the real drive. "Change disk..." shows the other disks.') $h.Line
Check '6q 1500: no -Disk: nothing' ((Resolve-IanitorHandOff -Disks $hd -Number -1).State -eq 'none')
# 1501: the key goes with the disk to a tool that takes it, and only there
$a = Get-IanitorDiskToolArgs -Tool 'effigi' -Disk 3 -DiskKey $k3 -From 'testdisk' -FromPid 4242
Check '6r 1501: Effigi gets -OldDisk N -DiskKey K' (($a.Args -join ' ') -eq ('-OldDisk 3 -DiskKey ' + $k3 + ' -From testdisk -FromPid 4242')) ($a.Args -join ' ')
[IO.File]::WriteAllText($fake, ('param([int]$Disk = -1, [string]$From = ' + "''" + ')' + "`r`n" + '"disk $Disk from $From"'))
$a = Get-IanitorDiskToolArgs -Tool 'testdisk' -Disk 7 -DiskKey 'u:x' -From 'effigi' -Script $fake
Check '6s 1501: a tool that does not declare -DiskKey gets nothing extra' (($a.Args -join ' ') -eq '-Disk 7 -From effigi' -and ($a.Dropped -contains 'DiskKey')) ($a.Args -join ' ')
$a = Get-IanitorDiskToolArgs -Tool 'effigi' -DiskKey 'u:x'
Check '6t 1501: no key without a disk' ($a.Args.Count -eq 0)
$a = Get-IanitorDiskToolArgs -Tool 'effigi' -Disk 1 -DiskKey 'u:a b"c'
Check '6u 1501: a key handed in raw is made one word too' (($a.Args -join ' ') -eq '-OldDisk 1 -DiskKey u:a_b_c') ($a.Args -join ' ')
# 1502: the Windows line
Check '6v 1502: the line, one and two Windows' ((Get-IanitorWindowsLine @([pscustomobject]@{ Letter = 'C'; ComputerName = 'SHOP-PC-07' })) -eq 'Windows found on C:, computer name SHOP-PC-07' -and (Get-IanitorWindowsLine @(@{ Letter = 'C'; ComputerName = '' }, @{ Letter = 'D'; ComputerName = 'B' })) -eq 'Windows found on C:; Windows found on D:, computer name B' -and (Get-IanitorWindowsLine @()) -eq '')
function Test-IanitorWinWindowsOn([string]$Letter) { return ($Letter -in @('C', 'D', 'X')) }
$script:HiveReads = 0
function Read-IanitorWinComputerName([string]$Letter) { $script:HiveReads++; return ('PC-' + $Letter) }
$wo = @(Get-IanitorWindowsOn -Letters @('c', 'D', 'E', 'X') -CacheKey 'u:TEST')
$wo2 = @(Get-IanitorWindowsOn -Letters @('C') -CacheKey 'u:TEST')
Check '6w 1502: Windows found on C: and D:, never X:, the hive read once per disk and letter' ($wo.Count -eq 2 -and $wo[0].Letter -eq 'C' -and $wo[0].ComputerName -eq 'PC-C' -and $wo[1].Letter -eq 'D' -and $wo2[0].ComputerName -eq 'PC-C' -and $script:HiveReads -eq 2) ([string]$script:HiveReads)
Check '6x 1502: -NoHive: the letters only' (@(Get-IanitorWindowsOn -Letters @('C') -CacheKey 'u:OTHER' -NoHive)[0].ComputerName -eq '' -and $script:HiveReads -eq 2)
Remove-Item Function:\Test-IanitorWinWindowsOn, Function:\Read-IanitorWinComputerName
. (Join-Path $repo 'owntools\IanitorDiskShared.ps1')
# 1503 1509 1511: notes from a tool's own process, the wipe warning, "disks changed"
$env:IANITOR_INUSE_DIR = Join-Path $Work 'inuse6'
$d8 = [pscustomobject]@{ Number = 8; UniqueId = 'U8' }
$seen = @(Invoke-IanitorDiskWork -Tool 'disk-general' -Disk $d8 -What 'format' -ScriptBlock { @(Get-IanitorDiskInUse -Disk $d8) })
Check '6y 1503: Invoke-IanitorDiskWork: the note while the block runs (writes, shared words), the block''s result back' ($seen.Count -eq 1 -and $seen[0].Tool -eq 'disk-general' -and $seen[0].Writes -eq $true -and $seen[0].Doing -eq 'formatting a partition on this disk')
Check '6z 1503: ... and gone afterwards' (@(Get-IanitorDiskInUse -Disk $d8).Count -eq 0)
$threw = $false; try { Invoke-IanitorDiskWork -Tool 'testdisk' -Disk $d8 -What 'writetable' -ScriptBlock { throw 'test' } } catch { $threw = $true }
Check '6za 1503: ... also when the block throws' ($threw -and @(Get-IanitorDiskInUse -Disk $d8).Count -eq 0)
$seen = @(Invoke-IanitorDiskWork -Tool 'testdisk' -Disk $d8 -What 'search' -ScriptBlock { @(Get-IanitorDiskInUse -Disk $d8) })
Check '6zb 1503: a search is a reading note' ($seen.Count -eq 1 -and $seen[0].Writes -eq $false -and $seen[0].Doing -eq 'searching this disk for lost partitions')
$hm = (Get-Date).ToString('HH:mm', [Globalization.CultureInfo]::InvariantCulture)
$wipe = @([pscustomobject]@{ Tool = 'footgun'; ToolName = 'Viper'; Doing = 'wiping this disk'; Writes = $true; Since = (Get-Date).ToString('o') })
$tw = Get-IanitorInUseText -Disk $d8 -ForWriting $false -Notes $wipe -ReadWord 'copy'
Check '6zc 1509: reading a disk being wiped says what it means' ($tw -eq ('Viper is wiping this disk (since ' + $hm + '): what you copy will be partly or wholly erased.') -and (Test-IanitorInUseWipe $wipe)) $tw
Check '6zd 1509: a writing tool still gets the plain refusal' ((Get-IanitorInUseText -Disk $d8 -ForWriting $true -Notes $wipe) -like 'In use: Viper is wiping this disk*Wait until it has finished.')
Check '6ze 1509: another note is no wipe' (-not (Test-IanitorInUseWipe @([pscustomobject]@{ Tool = 'effigi'; Doing = 'copying from this disk' })))
$t0 = (Get-Date).AddSeconds(-1)
Set-IanitorDisksChanged -Tool 'effigi' -Number 2
$ch = Get-IanitorDisksChanged -Since $t0
Check '6zf 1511: "disks changed" is written and read back' ($ch -and $ch.Tool -eq 'effigi' -and $ch.Number -eq 2)
Check '6zg 1511: ... not newer than a later time' ($null -eq (Get-IanitorDisksChanged -Since (Get-Date).AddSeconds(5)))
Check '6zh 1511: ... and it is not mistaken for an in-use note' (@(Get-IanitorDiskInUse).Count -eq 0 -and (Test-Path -LiteralPath (Join-Path $env:IANITOR_INUSE_DIR 'changed-disks.json')))
$env:IANITOR_INUSE_DIR = $oldEnv
Check '6zi 1508: closing or showing a process that is not there is harmless' ((Close-IanitorWinProcessWindow -ProcessId 999999 -WaitSeconds 0) -and -not (Show-IanitorWinProcessWindow -ProcessId 999999))

Write-Host ''
Write-Host ('passed: ' + $script:passes + '   failures: ' + $script:fails + '   work: ' + $Work)
if (-not $Keep -and -not $script:fails) { try { Remove-Item -LiteralPath $Work -Recurse -Force } catch { } }
exit $script:fails
