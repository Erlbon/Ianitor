<#
  tests\diskgeneral\test-diskgeneral.ps1 - Disk General as the disk suite's hub (1424B part 2a, 4 Dec 2026): the hub
  buttons and their refusals (1422A 1425A), the in-use refusal of Disk General's own changes (1426A), the re-read when
  a tool it opened ends or a disk comes or goes (1428A: the cheap Get-Disk signature, the chosen disk followed to its
  new number, the "what changed" line), the hand-off arguments Effigi's "Back to Disk General" relies on, and the
  window itself with test disks (-FakeDisks; no disk is read or written): the shared cards, the folded list (-Disk N),
  the greyed buttons on the stick, the in-use refusal before a confirm.
  Usage:  & '<repo>\tests\diskgeneral\test-diskgeneral.ps1' [-Work <folder>] [-Keep]   (default: a new folder under
  the user's temp folder, removed at the end unless -Keep). Exit code = number of failures. ASCII only.
#>
param([string]$Work = '', [switch]$Keep)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (-not $Work) { $Work = Join-Path ([IO.Path]::GetTempPath()) ('ianitor-diskgeneral-test-' + [guid]::NewGuid().ToString('N').Substring(0, 8)) }
New-Item -ItemType Directory -Force -Path $Work | Out-Null
$script:fails = 0; $script:passes = 0
function Check([string]$What, [bool]$Ok, [string]$Detail = '') {
    if ($Ok) { $script:passes++; Write-Host ('PASS ' + $What) } else { $script:fails++; Write-Host ('FAIL ' + $What + $(if ($Detail) { '  [' + $Detail + ']' } else { '' })) -ForegroundColor Red }
}

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
. (Join-Path $repo 'owntools\IanitorTheme.ps1')
. (Join-Path $repo 'owntools\IanitorCommon.ps1')
. (Join-Path $repo 'owntools\IanitorDisks.ps1')

$GB = 1073741824; $MB = 1048576
function New-TestDisk([int]$N, [string]$Name, [string]$Bus, [string]$Uid, [object[]]$Parts = @(), [double]$Size = 0) {
    if (-not $Size) { $Size = 32 * $GB }
    [pscustomobject]@{ Number = $N; Name = $Name; Model = $Name; Size = [uint64]$Size; Style = 'MBR'; BusType = $Bus; Bus = $Bus; UniqueId = $Uid
                       Serial = ('SER' + $Uid + '0000'); IsBoot = $false; IsSystem = $false; IsOffline = $false; IsReadOnly = $false; Partitions = @($Parts) }
}
$pE = [pscustomobject]@{ Number = 1; Letter = 'E'; Offset = $MB; Size = 30 * $GB }
$pF = [pscustomobject]@{ Number = 1; Letter = 'F'; Offset = $MB; Size = 30 * $GB }
$ssd = New-TestDisk 0 'SSD (test)' 'SATA' 'U0' @([pscustomobject]@{ Number = 3; Letter = 'C'; Offset = $MB; Size = 400 * $GB }) (500 * $GB)
$ssd.IsBoot = $true; $ssd.IsSystem = $true
$stick = New-TestDisk 1 'Stick (test)' 'USB' 'U1' @($pE)
$usb = New-TestDisk 2 'Data stick (test)' 'USB' 'U2' @($pF)
$reader = New-TestDisk 3 'SD reader (test)' 'SD' 'U3' @() 0.0
$reader.Size = [uint64]0
$finder = @{ Letters = @('E'); PeSource = ''; Stick = @{}; Source = @{}; Running = @{} }

# ---------------------------------------------------------------------------
# 1. the hub's refusals (Footgun's own words for the wipe)
# ---------------------------------------------------------------------------
Check '1a wipe: the stick (by its letter) is refused' ((Get-DmHubWhy -Disk $stick -Tool 'footgun' -Finder $finder) -eq 'This is the IanitorPE stick. It cannot be wiped from here.')
Check '1b wipe: the disk the system started from' ((Get-DmHubWhy -Disk $ssd -Tool 'footgun' -Finder $finder) -eq 'This is the disk the running system started from.')
Check '1c wipe: a plain USB stick may be wiped' ((Get-DmHubWhy -Disk $usb -Tool 'footgun' -Finder $finder) -eq '')
Check '1d wipe outside Ianitor: only VHDs (Footgun''s rule)' ((Get-DmHubWhy -Disk $usb -Tool 'footgun' -Finder $finder -IsPe $false) -like 'Outside Ianitor only virtual*')
$src = @{ Letters = @(); PeSource = 'F'; Stick = @{}; Source = @{}; Running = @{} }
Check '1e wipe: the drive Ianitor was started from' ((Get-DmHubWhy -Disk $usb -Tool 'footgun' -Finder $src) -like 'Ianitor was started from this disk*')
Check '1f wipe: a card reader with no card' ((Get-DmHubWhy -Disk $reader -Tool 'footgun' -Finder $finder) -eq 'No media in this drive.')
Check '1g fake check: never the stick' ((Get-DmHubWhy -Disk $stick -Tool 'fakecheck' -Finder $finder) -like 'This is the IanitorPE stick*')
Check '1h find lost partitions: the stick may be read' ((Get-DmHubWhy -Disk $stick -Tool 'testdisk' -Finder $finder) -eq '')
Check '1i copy: the system disk may be copied' ((Get-DmHubWhy -Disk $ssd -Tool 'effigi' -Finder $finder) -eq '')

# ---------------------------------------------------------------------------
# 2. the hub buttons: order, the fake check only on USB / SD, only tools that are there
# ---------------------------------------------------------------------------
$all = { param($t) $true }
$h = @(Get-DmHubTools -Disk $usb -Finder $finder -Has $all)
Check '2a a USB stick: five buttons in the row''s order' ((@($h | ForEach-Object { $_.Tool }) -join ',') -eq 'effigi,fakecheck,testdisk,unformat,footgun') (@($h | ForEach-Object { $_.Tool }) -join ',')
Check '2b their texts' ((@($h | ForEach-Object { $_.Text }) -join '|') -eq 'Copy to a new disk...|Fake drive check...|Find lost partitions...|Recover formatted disk...|Wipe this disk...')
Check '2c each has an icon' (@($h | Where-Object { -not $_.Icon }).Count -eq 0)
$h = @(Get-DmHubTools -Disk $ssd -Finder $finder -Has $all)
Check '2d a SATA disk: no fake check' (-not @($h | Where-Object { $_.Tool -eq 'fakecheck' }).Count -and $h.Count -eq 4)
Check '2e the wipe on the system disk carries its refusal' ((@($h | Where-Object { $_.Tool -eq 'footgun' })[0].Why) -like 'This is the disk the running system*')
$h = @(Get-DmHubTools -Disk $usb -Finder $finder -Has { param($t) $t -ne 'unformat' })
Check '2f a tool not on this stick gets no button' (-not @($h | Where-Object { $_.Tool -eq 'unformat' }).Count -and $h.Count -eq 4)
$h = @(Get-DmHubTools -Disk $usb -Finder $finder)
Check '2g in the repo every hub tool is found' ($h.Count -eq 5) (@($h | ForEach-Object { $_.Tool }) -join ',')
Check '2h the status after opening a tool that takes -Disk' ((Get-DmHubOpenText -Tool 'effigi' -Number 2) -eq 'Effigi is open with disk 2 chosen. Disk General reads the disks again when it closes.')
Check '2i ... and one that does not take it yet' ((Get-DmHubOpenText -Tool 'unformat' -Number 2 -Dropped @('Disk', 'From')) -like 'Recover formatted disk is open: choose disk 2 there.*')

# ---------------------------------------------------------------------------
# 3. the hand-off (1425A 1427A): what Start-IanitorDiskTool passes
# ---------------------------------------------------------------------------
$a = Get-IanitorDiskToolArgs -Tool 'effigi' -Disk 2 -From 'disk-general' -FromPid 4242
Check '3a Effigi gets -OldDisk, -From disk-general and our PID (its Back to Disk General)' (($a.Args -join ' ') -eq '-OldDisk 2 -From disk-general -FromPid 4242') ($a.Args -join ' ')
$a = Get-IanitorDiskToolArgs -Tool 'disk-general' -Disk 3
Check '3b Disk General now takes -Disk (Effigi''s Back opens it with the copy chosen)' (($a.Args -join ' ') -eq '-Disk 3' -and -not @($a.Dropped).Count) ($a.Args -join ' ')
$a = Get-IanitorDiskToolArgs -Tool 'testdisk' -Disk 2 -From 'disk-general' -FromPid 4242
Check '3c TestDisk-I gets -Disk 2' (@($a.Args)[0] -eq '-Disk' -and @($a.Args)[1] -eq '2') ($a.Args -join ' ')

# ---------------------------------------------------------------------------
# 4. what changed (1428A)
# ---------------------------------------------------------------------------
$gd = @([pscustomobject]@{ Number = 0; UniqueId = 'U0'; Size = 100; NumberOfPartitions = 3; OperationalStatus = 'Online'; PartitionStyle = 'GPT' },
        [pscustomobject]@{ Number = 1; UniqueId = 'U1'; Size = 200; NumberOfPartitions = 1; OperationalStatus = 'Online'; PartitionStyle = 'MBR' })
$s1 = ConvertTo-DmDiskSignature $gd
Check '4a the same disks give the same signature' ($s1 -eq (ConvertTo-DmDiskSignature @($gd[1], $gd[0])))
$gd2 = @($gd[0], [pscustomobject]@{ Number = 1; UniqueId = 'U1'; Size = 200; NumberOfPartitions = 2; OperationalStatus = 'Online'; PartitionStyle = 'MBR' })
Check '4b a new partition changes it' ($s1 -ne (ConvertTo-DmDiskSignature $gd2))
$gd3 = @($gd[0], [pscustomobject]@{ Number = 1; UniqueId = 'U1'; Size = 200; NumberOfPartitions = 1; OperationalStatus = 'Offline'; PartitionStyle = 'MBR' })
Check '4c going offline changes it' ($s1 -ne (ConvertTo-DmDiskSignature $gd3))
Check '4d a disk plugged in changes it' ($s1 -ne (ConvertTo-DmDiskSignature (@($gd) + @([pscustomobject]@{ Number = 2; UniqueId = 'U2'; Size = 300; NumberOfPartitions = 0; OperationalStatus = 'Online'; PartitionStyle = 'RAW' }))))
Check '4e the model''s shape works too (Partitions, IsOffline, Style)' ((ConvertTo-DmDiskSignature @($stick)) -eq ('1|U1|' + [string](32 * $GB) + '|1|False|MBR'))
$usb4 = New-TestDisk 4 'Data stick (test)' 'USB' 'U2' @($pF)
Check '4f the chosen disk is followed to its new number' ((Resolve-DmChosen -Before @($ssd, $stick, $usb) -After @($ssd, $stick, $usb4) -Number 2) -eq 4)
Check '4g a chosen disk that is gone: nothing chosen' ((Resolve-DmChosen -Before @($ssd, $stick, $usb) -After @($ssd, $stick) -Number 2) -eq -1)
Check '4h nothing chosen stays so' ((Resolve-DmChosen -Before @($ssd) -After @($ssd) -Number -1) -eq -1)
Check '4i a tool closed and nothing changed' ((Get-DmChangeText -Before @($ssd, $usb) -After @($ssd, $usb) -Why 'Effigi has closed.') -eq 'Effigi has closed. Disks read again: nothing changed.')
Check '4j only a detail changed and no reason given: no line' ((Get-DmChangeText -Before @($ssd) -After @($ssd)) -eq '')
$t = Get-DmChangeText -Before @($ssd, $usb) -After @($ssd, $stick, $usb4) -Why 'Footgun has closed.'
Check '4k plugged in and renumbered, in one line' ($t -like 'Footgun has closed. *Disk 1 was plugged in (Stick (test), 32.0 GB)*Disk 2 is now disk 4*' -or $t -like 'Footgun has closed. *Disk 1 was plugged in (Stick (test), 32,0 GB)*Disk 2 is now disk 4*') $t

# ---------------------------------------------------------------------------
# 5. in use (1426A): Disk General's changes refuse a disk another tool is using
# ---------------------------------------------------------------------------
$oldEnv = $env:IANITOR_INUSE_DIR
$env:IANITOR_INUSE_DIR = Join-Path $Work 'inuse'
$other = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -WindowStyle Hidden -PassThru -ArgumentList @('-NoProfile', '-Command', 'Start-Sleep -Seconds 120')
Start-Sleep -Milliseconds 300
try {
    Check '5a a free disk: no refusal' ((Get-DmInUseRefusal $usb) -eq '')
    [void](Set-IanitorDiskInUse -Tool 'effigi' -Doing 'copying from this disk' -Writes $false -Disk $usb -ProcessId $other.Id)
    $r = Get-DmInUseRefusal $usb
    Check '5b in use by Effigi: refused, says by what' ($r -like 'Disk 2 was not changed. In use: Effigi is copying from this disk (since *). Wait until it has finished.') $r
    Check '5c the card''s line' ((Get-DmInUseLine $usb) -like 'In use: Effigi is copying from this disk*')
    Check '5d another disk is not affected' ((Get-DmInUseRefusal $stick) -eq '')
    $script:DmFake = 'test'
    $x = Invoke-DiskAction { throw 'must not run' } 'done' -Disk $usb
    Check '5e Invoke-DiskAction refuses right before the change' (-not $x.Ok -and $x.Msg -like 'Disk 2 was not changed. In use:*') $x.Msg
    $x = Invoke-DmTableChange -Action { throw 'must not run' } -OkMsg 'done' -Disk $usb -Reason 'test'
    Check '5f a table change is refused before its backup' (-not $x.Ok -and $x.Msg -like 'Disk 2 was not changed. In use:*') $x.Msg
    $script:DmFake = $null
    [void](Set-IanitorDiskInUse -Tool 'testdisk' -Doing 'reading this disk' -Writes $false -Disk $stick)
    Check '5g a note of this process itself does not refuse' ((Get-DmInUseRefusal $stick) -eq '')
    Clear-IanitorDiskInUse -Tool 'testdisk' -Number 1

    # ---------------------------------------------------------------------------
    # 6. the window with test disks (renders; nothing is read or written)
    # ---------------------------------------------------------------------------
    $fake = @(
        [ordered]@{ Number = 0; Name = 'SSD (test)'; Size = 500 * $GB; Style = 'GPT'; BusType = 'SATA'; Media = 'SSD'; UniqueId = 'U0'; Serial = 'S5Y1NX0T123456'; IsBoot = $true; IsSystem = $true; LargestFree = 0
                    Partitions = @([ordered]@{ Number = 1; Offset = $MB; Size = 260 * $MB; Type = 'System'; FileSystem = 'FAT32' }, [ordered]@{ Number = 3; Offset = 300 * $MB; Size = 400 * $GB; Type = 'Basic'; FileSystem = 'NTFS'; Label = 'Windows'; Letter = 'C' }) },
        [ordered]@{ Number = 1; Name = 'Stick (test)'; Size = 32 * $GB; Style = 'MBR'; BusType = 'USB'; UniqueId = 'U1'; Serial = '4C5300012308'; Stick = $true; LargestFree = 0
                    Partitions = @([ordered]@{ Number = 1; Offset = $MB; Size = 30 * $GB; Type = 'IFS'; FileSystem = 'NTFS'; Label = 'IANITORPE'; Letter = 'E' }) },
        [ordered]@{ Number = 2; Name = 'Data stick (test)'; Size = 64 * $GB; Style = 'MBR'; BusType = 'USB'; UniqueId = 'U2'; Serial = '60A44C3FA1B2'; LargestFree = 0
                    Partitions = @([ordered]@{ Number = 1; Offset = $MB; Size = 60 * $GB; Type = 'IFS'; FileSystem = 'exFAT'; Label = 'PHOTOS'; Letter = 'F' }) },
        [ordered]@{ Number = 3; Name = 'SD reader (test)'; Size = 0; Style = 'RAW'; BusType = 'SD'; UniqueId = 'U3'; Serial = ''; LargestFree = 0; Partitions = @() })
    $after = @($fake[0], $fake[1],
        [ordered]@{ Number = 4; Name = 'Data stick (test)'; Size = 64 * $GB; Style = 'MBR'; BusType = 'USB'; UniqueId = 'U2'; Serial = '60A44C3FA1B2'; LargestFree = 0
                    Partitions = @([ordered]@{ Number = 1; Offset = $MB; Size = 60 * $GB; Type = 'IFS'; FileSystem = 'exFAT'; Label = 'PHOTOS'; Letter = 'F' }) })
    $json = Join-Path $Work 'disks.json'; $json2 = Join-Path $Work 'disks-after.json'
    (ConvertTo-Json -InputObject $fake -Depth 6) | Out-File -FilePath $json -Encoding ASCII
    (ConvertTo-Json -InputObject $after -Depth 6) | Out-File -FilePath $json2 -Encoding ASCII
    $dg = Join-Path $repo 'owntools\ianitor-disks-hardware.ps1'
    function Invoke-Dg([string[]]$More) { return (@(& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $dg -FakeDisks $json @More 2>&1) | ForEach-Object { [string]$_ }) }
    function Get-Line($Out, [string]$Head) { $l = @($Out | Where-Object { $_ -like ($Head + ': *') } | Select-Object -First 1); if ($l.Count) { return $l[0].Substring($Head.Length + 2) }; return '' }

    $png = Join-Path $Work 'stick.png'
    $o = Invoke-Dg @('-RenderPng', $png, '-Select', '1:0')
    Check '6a the window draws (the stick chosen)' ((Test-Path -LiteralPath $png) -and (Get-Item -LiteralPath $png).Length -gt 8000) ($o -join ' / ')
    $b = Get-Line $o 'buttons'
    Check '6b on the stick: wipe and fake check greyed, the others there' ($b -like '*Copy to a new disk...*' -and $b -like '*Fake drive check... (greyed)*' -and $b -like '*Find lost partitions...*' -and $b -like '*Recover formatted disk...*' -and $b -like '*Wipe this disk... (greyed)*') $b
    Check '6c the detail line says why' ((Get-Line $o 'detail') -like '*Wipe this disk: This is the IanitorPE stick. It cannot be wiped from here.*') (Get-Line $o 'detail')
    Check '6d the empty card reader is no card (it goes to "Cannot be used")' ((Get-Line $o 'cards') -eq '0,1,2') (Get-Line $o 'cards')
    $o = Invoke-Dg @('-RenderPng', (Join-Path $Work 'usb.png'), '-Select', '2:0')
    $b = Get-Line $o 'buttons'
    $hubRx = '(Copy to a new disk|Fake drive check|Find lost partitions|Recover formatted disk|Wipe this disk)\.\.\.'
    Check '6e on a data stick: all five, none greyed' (([regex]::Matches($b, $hubRx)).Count -eq 5 -and $b -notmatch ($hubRx + ' \(greyed\)')) $b
    $o = Invoke-Dg @('-RenderPng', (Join-Path $Work 'system.png'), '-Select', '0:0')
    $b = Get-Line $o 'buttons'
    Check '6f on the system SSD: no fake check, the wipe greyed' ($b -notlike '*Fake drive check*' -and $b -like '*Wipe this disk... (greyed)*') $b
    $o = Invoke-Dg @('-RenderPng', (Join-Path $Work 'part.png'), '-Select', '0:3')
    Check '6g a partition chosen: its own buttons, no hub row' ((Get-Line $o 'buttons') -like 'Check disk*' -and (Get-Line $o 'buttons') -notlike '*Wipe*') (Get-Line $o 'buttons')
    $o = Invoke-Dg @('-RenderPng', (Join-Path $Work 'folded.png'), '-Disk', '2')
    Check '6h -Disk 2: that card alone, chosen (1425A)' ((Get-Line $o 'cards') -eq '2' -and (Get-Line $o 'detail') -like 'Disk 2 selected (whole disk)*') ((Get-Line $o 'cards') + ' / ' + (Get-Line $o 'detail'))
    $o = Invoke-Dg @('-RenderPng', (Join-Path $Work 'change.png'), '-Select', '2:0', '-RenderChange', $json2)
    $st = Get-Line $o 'after status'
    Check '6i a disk renumbered: the status says so (1428A)' ($st -like '*Disk 2 is now disk 4*' -and $st -like '*Disk 3 was removed*') $st
    Check '6j ... and the chosen disk is still chosen, under its new number' ((Get-Line $o 'after chosen') -eq '4') (Get-Line $o 'after chosen')
    Check '6k ... the after picture is drawn' ((Test-Path -LiteralPath (Join-Path $Work 'change-after.png')))

    # the in-use refusal before a confirm, through the real button (ianitor-diskman.ps1 -RenderConfirm clicks it)
    [void](Set-IanitorDiskInUse -Tool 'effigi' -Doing 'copying from this disk' -Writes $false -Disk ([pscustomobject]@{ Number = 0; UniqueId = 'U0'; Serial = 'S5Y1NX0T123456' }) -ProcessId $other.Id)
    $dm = Join-Path $repo 'owntools\ianitor-diskman.ps1'
    $cpng = Join-Path $Work 'confirm.png'
    $o = @(& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $dm -FakeDisks $json -RenderPng (Join-Path $Work 'dm.png') -Select '0:3' -RenderConfirm $cpng -Click 'Delete...' 2>&1) | ForEach-Object { [string]$_ }
    $l = @($o | Where-Object { $_ -like 'after Delete...:*' }) -join ''
    Check '6l Delete on a disk in use: refused before the confirm, says by what' ($l -like '*Disk 0 was not changed. In use: Effigi is copying from this disk*' -and -not (Test-Path -LiteralPath $cpng)) $l
    $o = Invoke-Dg @('-RenderPng', (Join-Path $Work 'inuse.png'), '-Disk', '0')
    Check '6m the in-use card draws' ((Test-Path -LiteralPath (Join-Path $Work 'inuse.png')))

    # ---------------------------------------------------------------------------
    # 7. the watch (1428A), in this process: a tool that ended, then a disk that came or went
    # ---------------------------------------------------------------------------
    Clear-IanitorDiskInUse -Tool 'effigi' -Number 0 -Force; Clear-IanitorDiskInUse -Tool 'effigi' -Number 2 -Force
    $script:DmFake = [IO.Path]::GetFullPath($json)
    $panel = New-DiskPanel -Owner $null
    $script:DmIsAdmin = $true
    $script:DmSelDisk = 2; Update-DmSelection
    [void]$script:DmWatch.Add(@{ Proc = [pscustomobject]@{ HasExited = $true }; Tool = 'effigi'; Disk = 2 })
    Update-DmWatch
    Check '7a a tool that ended: read again, said so' ($script:DmStatus.Text -eq 'Effigi has closed. Disks read again: nothing changed.') $script:DmStatus.Text
    Check '7b ... and no longer watched' ($script:DmWatch.Count -eq 0)
    Check '7c the chosen disk stays chosen' ($script:DmSelDisk -eq 2)
    Set-DmStatus ''
    $script:DmTick = 0; Update-DmWatch
    Check '7d nothing changed: no new line (odd tick, no Get-Disk look)' ($script:DmStatus.Text -eq '') $script:DmStatus.Text
    $script:DmFake = [IO.Path]::GetFullPath($json2)   # another file: another signature, as when a disk comes or goes
    $script:DmTick = 1; Update-DmWatch
    Check '7e a disk came or went: the status says what changed' ($script:DmStatus.Text -like '*Disk 2 is now disk 4*') $script:DmStatus.Text
    Check '7f the chosen disk followed to disk 4' ($script:DmSelDisk -eq 4) ([string]$script:DmSelDisk)
    Check '7g the cards are built again' ((@($script:DmCards.Keys | Sort-Object) -join ',') -eq '0,1,4') (@($script:DmCards.Keys | Sort-Object) -join ',')
    Check '7h the chosen card has the gold edge' ([bool]$script:DmCards['4'].Tag.Chosen -and -not [bool]$script:DmCards['0'].Tag.Chosen)
    $script:DmTick = 1; Set-DmStatus ''; Update-DmWatch
    Check '7i read once: the next look finds nothing new' ($script:DmStatus.Text -eq '') $script:DmStatus.Text
    $script:DmFake = $null
    $panel.Dispose()
} finally {
    try { Stop-Process -Id $other.Id -Force -ErrorAction Stop } catch { }
    $env:IANITOR_INUSE_DIR = $oldEnv
}

# ASCII and parse of the files this part changed
foreach ($f in @('owntools\IanitorDisks.ps1', 'owntools\ianitor-disks-hardware.ps1', 'tests\diskgeneral\test-diskgeneral.ps1')) {
    $p = Join-Path $repo $f
    $bytes = [IO.File]::ReadAllBytes($p)
    Check ('8 ' + $f + ' is ASCII') (-not @($bytes | Where-Object { $_ -gt 127 }).Count)
    $err = $null; [void][System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$null, [ref]$err)
    Check ('8 ' + $f + ' parses') (-not @($err).Count)
}

if (-not $Keep) { try { Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction Stop } catch { } }
Write-Host ('{0} passed, {1} failed' -f $script:passes, $script:fails)
exit $script:fails
