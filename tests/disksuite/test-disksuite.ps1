<#
  tests\disksuite\test-disksuite.ps1 - checks the disk suite's shared parts (owntools\IanitorDiskShared.ps1 and
  owntools\IanitorDiskCard.ps1, 1421A-1429A): in-use notes (1426A, with the folder override and a dead process),
  the "what changed" lines (1428A), the one IanitorPE stick finder (253, Storage cmdlets replaced by stand-ins; also
  through Footgun's Get-FgStickLetters / Get-FgDisks and Effigi's Get-EfStickDisks), the hand-off arguments (1427A),
  and a render smoke test of the card and the list (1425A folding). No disk is read or written.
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
$env:IANITOR_INUSE_DIR = ''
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
$p = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList @('-NoProfile', '-Command', 'exit 0') -WindowStyle Hidden -PassThru
$p.WaitForExit()
$fd = Set-IanitorDiskInUse -Tool 'footgun' -Doing 'wiping this disk' -Writes $true -Disk $d3 -ProcessId $p.Id
Check '1n a dead process''s note is not returned' (@(Get-IanitorDiskInUse -Disk $d3).Count -eq 0)
Check '1o ... and its file is deleted' (-not (Test-Path -LiteralPath $fd))
# a PID used again by a newer process: the note is older than the process
$fr = Set-IanitorDiskInUse -Tool 'testdisk' -Doing 'searching this disk' -Writes $false -Disk $d3 -Since (Get-Date).AddDays(-2)
Check '1p a note older than its process (PID used again) is dropped' (@(Get-IanitorDiskInUse -Disk $d3).Count -eq 0 -and -not (Test-Path -LiteralPath $fr))
$t2 = Get-IanitorInUseText -Disk $d3 -ForWriting $true -Notes @([pscustomobject]@{ Tool = 'footgun'; ToolName = 'Footgun'; Doing = 'wiping this disk'; Writes = $true; Since = (Get-Date).AddDays(-1).ToString('o') })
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
Check '3j Effigi''s Get-EfStickDisks uses the shared finder (both ways, source, X:)' ($ef.ContainsKey(4) -and $ef.ContainsKey(5) -and $ef.ContainsKey(0) -and $ef.ContainsKey(7) -and -not $ef.ContainsKey(6) -and $ef[5] -eq 'This is the Ianitor stick you started from.') (($ef.Keys | Sort-Object) -join ',')
. (Join-Path $repo 'footgun\IanitorWipe.ps1')
Check '3k Footgun loads the shared file' ($script:FgHaveShared)
Check '3l Footgun''s Get-FgStickLetters = the shared letters' ((@(Get-FgStickLetters) -join ',') -eq 'E,F') (@(Get-FgStickLetters) -join ',')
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
Check '3m Footgun refuses disk 4 (stick by letter) in its own words' ($ref[4] -match 'This is the IanitorPE stick\. It cannot be wiped from here\.') $ref[4]
Check '3n Footgun refuses disk 5 (stick letter on its own partitions)' ($ref[5] -match 'IanitorPE stick') $ref[5]
Check '3o Footgun refuses disk 0 (the PE source) in its own words' ($ref[0] -match 'Ianitor was started from this disk') $ref[0]
Check '3p Footgun does not refuse disk 6' ($ref[6] -eq '') $ref[6]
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
Check '4d Footgun: found in footgun\ (repo fallback)' ($a.Script -eq (Join-Path $repo 'footgun\ianitor-footgun.ps1')) $a.Script
Check '4d2 Footgun: -Disk N -From <sender> -FromPid P (1422A, part 2b)' (($a.Args -join ' ') -eq '-Disk 2 -From disk-general -FromPid 4242' -and -not $a.Dropped.Count) ($a.Args -join ' ')
$fake = Join-Path $Work 'fake-tool.ps1'
[IO.File]::WriteAllText($fake, ('param([int]$Disk = -1, [string]$From = ' + "''" + ')' + "`r`n" + '"disk $Disk from $From"'))
$a = Get-IanitorDiskToolArgs -Tool 'testdisk' -Disk 7 -From 'effigi' -Script $fake
Check '4e a script that takes -Disk and -From gets both' (($a.Args -join ' ') -eq '-Disk 7 -From effigi' -and -not $a.Dropped.Count) ($a.Args -join ' ')
$a = Get-IanitorDiskToolArgs -Tool 'unformat' -Script $fake
Check '4f no disk: no arguments' ($a.Args.Count -eq 0)
Check '4g the way back''s button texts' ((Get-IanitorBackText 'testdisk') -eq 'Find lost partitions on the copy' -and (Get-IanitorBackText 'unformat') -eq 'Recover files from the copy' -and (Get-IanitorBackText 'disk-general') -eq 'Back to Disk General' -and (Get-IanitorBackText 'footgun') -eq '')
Check '4h tool names' ((Get-IanitorDiskToolName 'disk-general') -eq 'Disk General' -and (Get-IanitorDiskToolName 'fakecheck') -eq 'Fake drive check')
$threw = $false; try { [void](Get-IanitorDiskToolArgs -Tool 'nosuchtool') } catch { $threw = $true }
Check '4i an unknown tool is refused' $threw

# ---------------------------------------------------------------------------
# 5. the card and the list: drawn (render smoke test)
# ---------------------------------------------------------------------------
$form = New-Object System.Windows.Forms.Form; $form.Width = 700; $form.Height = 900; $form.BackColor = $IanitorTheme.Slate
$list = New-Object System.Windows.Forms.Panel; $list.Location = New-Object System.Drawing.Point(10, 10); $list.Size = New-Object System.Drawing.Size(660, 860); $form.Controls.Add($list)
# Effigi's shape (Kind, IsNtfs, Fs) and Footgun's (Type, FileSystem, Letter)
$efDisk = [pscustomobject]@{ Number = 1; Model = 'Old Disk WD10'; Size = [long]256MB; Bus = 'SATA'; Media = 'HDD'; Style = 'GPT'; DiskGuid = '2E76949D-0000-0000-0000-000000000000'; SectorSize = 512; Serial = 'WD-OLD123456'; SerialOk = $true; TableNote = ''
    Partitions = @([pscustomobject]@{ Offset = [long]1MB; Size = [long]32MB; Kind = 'efi'; IsNtfs = $false; Fs = 'FAT32'; Name = 'EFI system partition' }, [pscustomobject]@{ Offset = [long]50MB; Size = [long]150MB; Kind = 'data'; IsNtfs = $true; Fs = 'NTFS'; Name = 'Basic data partition' }) }
$fgDisk = [pscustomobject]@{ Number = 4; Model = 'SanDisk Ultra'; Size = [uint64]32GB; Bus = 'USB'; Media = ''; Style = 'MBR'; SectorSize = 512; Serial = '0000'; UniqueId = 'U4'
    Partitions = @([pscustomobject]@{ Number = 1; Letter = 'F'; Size = [uint64]30GB; Offset = [uint64]1MB; Type = 'IFS'; FileSystem = 'exFAT'; Label = 'PHOTOS' }) }
Check '5a the ID line (Effigi''s words)' ((Get-IanitorCardIdLine $efDisk) -eq 'GUID 2e76949d, 512-byte sectors, serial WD-OLD123456') (Get-IanitorCardIdLine $efDisk)
Check '5b the ID line without a usable serial' ((Get-IanitorCardIdLine $fgDisk) -like 'sig 00000000, 512-byte sectors, no usable serial') (Get-IanitorCardIdLine $fgDisk)
Check '5c partition text, Effigi''s shape' ((Get-IanitorPartText $efDisk.Partitions[1]) -eq ('Data NTFS  ' + (Format-IanitorDiskSize 150MB))) (Get-IanitorPartText $efDisk.Partitions[1])
Check '5d partition text, Footgun''s shape' ((Get-IanitorPartText $fgDisk.Partitions[0]) -eq ('F: PHOTOS exFAT  ' + (Format-IanitorDiskSize 30GB))) (Get-IanitorPartText $fgDisk.Partitions[0])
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
$y = Add-IanitorDiskList -List $list -Width 640 -Items $items -NewCard $mk -Folded -ChosenNumber 4
Check '5q not folded when the chosen disk cannot be used' (@($list.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] }).Count -eq 0 -and $list.Controls.Count -eq 3)
$bmp.Dispose(); $form.Close(); $form.Dispose()
Check '5r the pictures were written' ((Test-Path -LiteralPath (Join-Path $Work 'card.png')) -and (Test-Path -LiteralPath (Join-Path $Work 'list-folded.png')))

Write-Host ''
Write-Host ('passed: ' + $script:passes + '   failures: ' + $script:fails + '   work: ' + $Work)
if (-not $Keep -and -not $script:fails) { try { Remove-Item -LiteralPath $Work -Recurse -Force } catch { } }
exit $script:fails
