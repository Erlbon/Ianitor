<#
  tests\diskgeneral\test-diskgeneral.ps1 - Disk Generalmajor as the disk suite's hub (1424B part 2a, 4 Dec 2026; phase 2, the
  review cards 1500-1518): the hub buttons and their refusals (1422A 1425A 1507 1513 1514 1515), the in-use refusal of
  Disk Generalmajor's own changes and the note it writes while it works (1426A 1503), the re-read when a tool it opened ends,
  when a tool says "a disk was changed" or when a disk comes or goes (1428A 1511), what changed as one line per disk
  (1516), the hand-off arguments and the four states of a disk handed over (1500 1501), and the window itself with test
  disks (-FakeDisks; no disk is read or written): the shared cards with the Windows line (1502), the folded list, the two
  button groups with an icon on every button (1517), the hub always there (1515), the chosen card in view (1512), the
  window tall enough (1518).
  Every window test runs in its own process with a timeout; one that hangs is killed and counted as a failure.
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

$oldEnv = $env:IANITOR_INUSE_DIR
$env:IANITOR_INUSE_DIR = Join-Path $Work 'inuse'   # never the user's real notes folder
# 2484B: the Disk space GUI is not found here (the hub counts below are without it), unless a case names one
$oldDsp = $env:IANITOR_DISKSPACE
$env:IANITOR_DISKSPACE = Join-Path $Work 'no-diskspace.ps1'

$GB = 1073741824; $MB = 1048576
function New-TestDisk([int]$N, [string]$Name, [string]$Bus, [string]$Uid, [object[]]$Parts = @(), [double]$Size = 0) {
    if (-not $Size) { $Size = 32 * $GB }
    [pscustomobject]@{ Number = $N; Name = $Name; Model = $Name; Size = [uint64]$Size; Style = 'MBR'; BusType = $Bus; Bus = $Bus; UniqueId = $Uid
                       Serial = ('SER' + $Uid + '0000'); IsBoot = $false; IsSystem = $false; IsOffline = $false; IsReadOnly = $false; Partitions = @($Parts) }
}
$pE = [pscustomobject]@{ Number = 1; Letter = 'E'; Offset = $MB; Size = 30 * $GB }
$pF = [pscustomobject]@{ Number = 1; Letter = 'F'; Offset = $MB; Size = 30 * $GB }
$pH = [pscustomobject]@{ Number = 2; Letter = 'H'; Offset = (31 * $GB); Size = 1 * $GB }
$ssd = New-TestDisk 0 'SSD (test)' 'SATA' 'U0' @([pscustomobject]@{ Number = 3; Letter = 'C'; Offset = $MB; Size = 400 * $GB }) (500 * $GB)
$ssd.IsBoot = $true; $ssd.IsSystem = $true
$stick = New-TestDisk 1 'Stick (test)' 'USB' 'U1' @($pE)
$usb = New-TestDisk 2 'Data stick (test)' 'USB' 'U2' @($pF)
$reader = New-TestDisk 3 'SD reader (test)' 'SD' 'U3' @() 0.0
$reader.Size = [uint64]0
$finder = @{ Letters = @('E'); PeSource = ''; Stick = @{}; Source = @{}; Running = @{} }
$stickWhy = 'This is the IanitorPE stick.'

# ---------------------------------------------------------------------------
# 1. the hub's refusals (1507: the shared words; WHAT is refused is what each tool refuses)
# ---------------------------------------------------------------------------
Check '1a wipe: the stick (by its letter) is refused, in the shared words' ((Get-DmHubWhy -Disk $stick -Tool 'footgun' -Finder $finder) -eq $stickWhy) (Get-DmHubWhy -Disk $stick -Tool 'footgun' -Finder $finder)
Check '1b wipe: the disk the system started from' ((Get-DmHubWhy -Disk $ssd -Tool 'footgun' -Finder $finder) -eq 'This is the disk the running Windows started from.')
Check '1c wipe: a plain USB stick may be wiped' ((Get-DmHubWhy -Disk $usb -Tool 'footgun' -Finder $finder) -eq '')
Check '1d wipe outside IanitorPE: only VHDs (Viper''s rule)' ((Get-DmHubWhy -Disk $usb -Tool 'footgun' -Finder $finder -IsPe $false) -eq 'Outside IanitorPE only virtual test disks (VHD/VHDX) can be wiped.')
$src = @{ Letters = @(); PeSource = 'F'; Stick = @{}; Source = @{}; Running = @{} }
Check '1e wipe: the drive IanitorPE was started from' ((Get-DmHubWhy -Disk $usb -Tool 'footgun' -Finder $src) -eq 'IanitorPE was started from this disk.')
Check '1f wipe: a card reader with no card' ((Get-DmHubWhy -Disk $reader -Tool 'footgun' -Finder $finder) -eq 'There is no card or disk in this drive.')
Check '1g fake check: never the stick (the check would fill it), "the IanitorPE stick"' ((Get-DmHubWhy -Disk $stick -Tool 'fakecheck' -Finder $finder) -eq $stickWhy)
Check '1h find lost partitions: the stick may be read' ((Get-DmHubWhy -Disk $stick -Tool 'testdisk' -Finder $finder) -eq '')
Check '1i copy: the system disk is not refused here (Effigi says so itself when it opens)' ((Get-DmHubWhy -Disk $ssd -Tool 'effigi' -Finder $finder) -eq '')
Check '1j copy: greyed on the stick (1513), Effigi''s own reason' ((Get-DmHubWhy -Disk $stick -Tool 'effigi' -Finder $finder) -eq $stickWhy)
Check '1k copy: greyed on the disk IanitorPE was started from' ((Get-DmHubWhy -Disk $usb -Tool 'effigi' -Finder $src) -eq 'IanitorPE was started from this disk.')
Check '1l copy: a card reader with no card' ((Get-DmHubWhy -Disk $reader -Tool 'effigi' -Finder $finder) -eq 'There is no card or disk in this drive.')
Check '1m no refusal says "cannot be wiped from here" or "No media" any more (1507)' ((Get-DmHubWhy -Disk $reader -Tool 'testdisk' -Finder $finder) -eq 'There is no card or disk in this drive.')

# ---------------------------------------------------------------------------
# 2. the hub buttons: order, the fake check only on USB / SD, only tools that are there, always shown (1515)
# ---------------------------------------------------------------------------
$all = { param($t) $true }
$h = @(Get-DmHubTools -Disk $usb -Finder $finder -Has $all)
Check '2a a USB stick: six buttons in the row''s order, Disk content first (2484B), Wipe last' ((@($h | ForEach-Object { $_.Tool }) -join ',') -eq 'diskspace,effigi,fakecheck,testdisk,unformat,footgun') (@($h | ForEach-Object { $_.Tool }) -join ',')
Check '2b their texts' ((@($h | ForEach-Object { $_.Text }) -join '|') -eq 'Disk content...|Copy to a new disk...|Fake drive check...|Find lost partitions...|Recover formatted disk...|Wipe this disk...')
Check '2c each has an icon' (@($h | Where-Object { -not $_.Icon }).Count -eq 0)
$h = @(Get-DmHubTools -Disk $ssd -Finder $finder -Has $all)
Check '2d a SATA disk: no fake check' (-not @($h | Where-Object { $_.Tool -eq 'fakecheck' }).Count -and $h.Count -eq 5)
Check '2e the wipe on the system disk carries its refusal and the one-line words' ((@($h | Where-Object { $_.Tool -eq 'footgun' })[0].Why) -like 'This is the disk the running Windows*' -and (@($h | Where-Object { $_.Tool -eq 'footgun' })[0].Line) -eq 'Disk 0 cannot be wiped. It is the disk the running Windows started from.') (@($h | Where-Object { $_.Tool -eq 'footgun' })[0].Line)
$h = @(Get-DmHubTools -Disk $usb -Finder $finder -Has { param($t) $t -ne 'unformat' })
Check '2f a tool not on this stick gets no button' (-not @($h | Where-Object { $_.Tool -eq 'unformat' }).Count -and $h.Count -eq 5)
$h = @(Get-DmHubTools -Disk $usb -Finder $finder)
Check '2g in the repo every hub tool is found (Disk space named away: no Disk content button)' ($h.Count -eq 5 -and -not @($h | Where-Object { $_.Tool -eq 'diskspace' }).Count) (@($h | ForEach-Object { $_.Tool }) -join ',')
$env:IANITOR_DISKSPACE = ''
$h = @(Get-DmHubTools -Disk $usb -Finder $finder)
Check '2g2 ... and without that, the repo''s ianitor-diskspace.ps1 beside IanitorDisks.ps1 is found: Disk content first' ((Get-DmDiskSpaceScript) -eq (Join-Path $repo 'owntools\ianitor-diskspace.ps1') -and $h.Count -eq 6 -and $h[0].Tool -eq 'diskspace') (Get-DmDiskSpaceScript)
$env:IANITOR_DISKSPACE = Join-Path $Work 'no-diskspace.ps1'
Check '2h the status after opening a tool that takes -Disk' ((Get-DmHubOpenText -Tool 'effigi' -Number 2) -eq 'Effigi is open with disk 2 chosen. Disk Generalmajor reads the disks again when it closes.')
Check '2i ... and one that does not take it yet (the status depends on what was DROPPED)' ((Get-DmHubOpenText -Tool 'unformat' -Number 2 -Dropped @('Disk', 'DiskKey', 'From')) -like 'Salvage (recover formatted disk) is open: choose disk 2 there.*')
Check '2i2 ... a tool that takes -Disk but not -DiskKey yet still opens with the disk chosen' ((Get-DmHubOpenText -Tool 'testdisk' -Number 2 -Dropped @('DiskKey', 'From', 'FromPid')) -like 'TestDisk-I is open with disk 2 chosen.*')
Check '2i3 ... and after part 3 (nothing dropped)' ((Get-DmHubOpenText -Tool 'unformat' -Number 2 -Dropped @()) -like 'Salvage (recover formatted disk) is open with disk 2 chosen.*')
$h = @(Get-DmHubTools -Disk $null -Has $all)
Check '2j with no disk: all six, each greyed "Choose a disk first" (1515)' ($h.Count -eq 6 -and @($h | Where-Object { $_.Why -eq 'Choose a disk first' }).Count -eq 6 -and $h[5].Tool -eq 'footgun') (@($h | ForEach-Object { $_.Why }) -join ',')
$h = @(Get-DmHubTools -Disk $stick -Finder $finder -Has $all)
Check '2k on the stick: copy, fake check and wipe greyed with their own refusal line; find and recover lit' ((@($h | Where-Object { $_.Why } | ForEach-Object { $_.Tool }) -join ',') -eq 'effigi,fakecheck,footgun' -and (@($h | Where-Object { $_.Tool -eq 'effigi' })[0].Line) -eq 'Disk 1 cannot be copied. It is the IanitorPE stick.' -and (@($h | Where-Object { $_.Tool -eq 'fakecheck' })[0].Line) -eq 'Disk 1 cannot be tested. It is the IanitorPE stick.') (@($h | ForEach-Object { $_.Line }) -join ' / ')
$offWhy = 'This is the IanitorPE stick: Ianitor writes its logs and certificates there.'
Check '2l the stick: Take offline, Set read-only, New partition and Initialise greyed (1514)' ((@('offline', 'readonly', 'newpart', 'init' | ForEach-Object { Get-DmDiskActionWhy -Disk $stick -Action $_ -Finder $finder }) | Where-Object { $_ -eq $offWhy }).Count -eq 4)
Check '2m ... Restore partition table stays lit on the stick, so do Bring online and Clear read-only' ((Get-DmDiskActionWhy -Disk $stick -Action 'restore' -Finder $finder) -eq '' -and (Get-DmDiskActionWhy -Disk $stick -Action 'online' -Finder $finder) -eq '' -and (Get-DmDiskActionWhy -Disk $stick -Action 'clearro' -Finder $finder) -eq '')
Check '2n another disk: all lit' ((Get-DmDiskActionWhy -Disk $usb -Action 'offline' -Finder $finder) -eq '' -and (Get-DmDiskActionWhy -Disk $usb -Action 'newpart' -Finder $finder) -eq '')

# 2484B (9 Dec 2026): Disk content (the Disk space GUI) on the clicked partition, else every lettered partition of the disk
$two = New-TestDisk 4 'Two parts (test)' 'SATA' 'U4' @($pF, $pH, [pscustomobject]@{ Number = 3; Letter = ''; Offset = (32 * $GB); Size = 100 * $MB })
$noLetters = New-TestDisk 5 'No letters (test)' 'SATA' 'U5' @([pscustomobject]@{ Number = 1; Letter = ''; Offset = $MB; Size = 30 * $GB })
Check '2o Disk content, nothing clicked: every partition with a letter, as roots' ((@(Get-DmDiskContentTargets -Disk $two) -join ' ') -eq 'F:\ H:\') (@(Get-DmDiskContentTargets -Disk $two) -join ' ')
Check '2p ... partition 2 clicked: only H:' ((@(Get-DmDiskContentTargets -Disk $two -PartNumber 2) -join ' ') -eq 'H:\')
Check '2q ... a clicked partition with no letter: the whole disk again' ((@(Get-DmDiskContentTargets -Disk $two -PartNumber 3) -join ' ') -eq 'F:\ H:\')
Check '2r ... a disk with no letter at all: nothing, and the button is greyed with what to do' (-not @(Get-DmDiskContentTargets -Disk $noLetters).Count -and (Get-DmHubWhy -Disk $noLetters -Tool 'diskspace' -Finder $finder) -eq 'No partition on this disk has a drive letter. Click one and press Assign letter first.')
Check '2s ... it only reads: lit on the stick and on the system disk, greyed on an empty card reader' ((Get-DmHubWhy -Disk $stick -Tool 'diskspace' -Finder $finder) -eq '' -and (Get-DmHubWhy -Disk $ssd -Tool 'diskspace' -Finder $finder) -eq '' -and (Get-DmHubWhy -Disk $reader -Tool 'diskspace' -Finder $finder) -eq 'There is no card or disk in this drive.')
Check '2t the status says what it shows and that it only reads' ((Get-DmDiskContentText -Number 4 -Roots @('F:\', 'H:\')) -eq 'Disk space is open on F: and H: (disk 4). It only reads: nothing there deletes.' -and (Get-DmDiskContentText -Number 0 -Roots @('C:\')) -like 'Disk space is open on C: (disk 0).*') (Get-DmDiskContentText -Number 4 -Roots @('F:\', 'H:\'))
Check '2t2 ... the GUI gets the letters as one -Drive argument' ((@(Get-DmDiskContentArgs @('F:\', 'H:\')) -join ' ') -eq '-Drive F:,H:') (@(Get-DmDiskContentArgs @('F:\', 'H:\')) -join ' ')
Check '2u Disk space not here (IANITOR_DISKSPACE names no file): no button, and Get-DmDiskSpaceScript says so' ((Get-DmDiskSpaceScript) -eq '' -and -not @(Get-DmHubTools -Disk $usb -Finder $finder | Where-Object { $_.Tool -eq 'diskspace' }).Count)
$standIn = Join-Path $Work 'ianitor-diskspace.ps1'; [IO.File]::WriteAllText($standIn, '# a stand-in, never started')
$env:IANITOR_DISKSPACE = $standIn
Check '2v ... Disk space here: the button comes first' ((Get-DmDiskSpaceScript) -eq $standIn -and @(Get-DmHubTools -Disk $usb -Finder $finder)[0].Tool -eq 'diskspace')
$env:IANITOR_DISKSPACE = Join-Path $Work 'no-diskspace.ps1'
$code = [IO.File]::ReadAllText((Join-Path $repo 'owntools\IanitorDisks.ps1'))
Check '2w Start-DmHubTool sends diskspace to Start-DmDiskContent, which takes the clicked partition only on this disk' ($code -match "if \(\`$Tool -eq 'diskspace'\) \{ Start-DmDiskContent \`$Disk; return \}" -and $code -match '\[int\]\$script:DmSelDisk -eq \[int\]\$Disk\.Number\) \{ \$script:DmSelPart \}')

# 2485A: how much is free, in the report and on the shared bar text
Check '2x free text from FreeSpace; none without it' ((Get-IanitorFreeText ([pscustomobject]@{ FreeSpace = [uint64](12 * $GB) })) -eq ((Format-IanitorDiskSize (12 * $GB)) + ' free') -and (Get-IanitorFreeText $pF) -eq '' -and (Get-IanitorFreeText ([pscustomobject]@{ FreeSpace = $null })) -eq '')
$pFree = [pscustomobject]@{ Number = 1; Letter = 'C'; Offset = $MB; Size = [uint64](400 * $GB); Type = 'Basic'; FileSystem = 'NTFS'; Label = 'Windows'; FreeSpace = [uint64](31 * $GB); IsActive = $false; Id = $null; Foreign = $false }
$rep = Format-DiskReport @([pscustomobject]@{ Number = 0; Name = 'SSD (test)'; Size = [uint64](500 * $GB); Style = 'GPT'; Health = 'Healthy'; IsOffline = $false; IsReadOnly = $false; Partitions = @($pFree); Id = $null })
Check '2y the report names the free space of a partition' ($rep -match ('Part 1  C:  .*\(' + [regex]::Escape((Format-IanitorDiskSize (31 * $GB))) + ' free\)')) (($rep -split "`n") | Where-Object { $_ -match 'Part 1' })

# ---------------------------------------------------------------------------
# 3. the hand-off (1425A 1427A 1501): what Start-IanitorDiskTool passes
# ---------------------------------------------------------------------------
$a = Get-IanitorDiskToolArgs -Tool 'effigi' -Disk 2 -From 'disk-general' -FromPid 4242
Check '3a Effigi gets -OldDisk, -From disk-general and our PID (its Back to Disk Generalmajor)' (($a.Args -join ' ') -eq '-OldDisk 2 -From disk-general -FromPid 4242') ($a.Args -join ' ')
$a = Get-IanitorDiskToolArgs -Tool 'disk-general' -Disk 3
Check '3b Disk Generalmajor takes -Disk (Effigi''s Back opens it with the copy chosen)' (($a.Args -join ' ') -eq '-Disk 3' -and -not @($a.Dropped).Count) ($a.Args -join ' ')
$a = Get-IanitorDiskToolArgs -Tool 'disk-general' -Disk 3 -DiskKey 'U3' -From 'effigi'
Check '3b2 ... and -DiskKey and -From (1501: another disk under that number is not chosen)' (($a.Args -join ' ') -eq '-Disk 3 -DiskKey U3 -From effigi' -and -not @($a.Dropped).Count) (($a.Args -join ' ') + ' dropped ' + ($a.Dropped -join ','))
$a = Get-IanitorDiskToolArgs -Tool 'testdisk' -Disk 2 -From 'disk-general' -FromPid 4242
Check '3c TestDisk-I gets -Disk 2' (@($a.Args)[0] -eq '-Disk' -and @($a.Args)[1] -eq '2') ($a.Args -join ' ')
$a = Get-IanitorDiskToolArgs -Tool 'effigi' -Disk 2 -DiskKey (Get-IanitorDiskKeyArg $usb) -From 'disk-general' -FromPid 4242
Check '3d Effigi gets the key of the disk with its number (1501)' (($a.Args -join ' ') -eq '-OldDisk 2 -DiskKey u:U2 -From disk-general -FromPid 4242') ($a.Args -join ' ')
$code = [IO.File]::ReadAllText((Join-Path $repo 'owntools\IanitorDisks.ps1'))
Check '3e Start-DmHubTool passes -DiskKey (Get-IanitorDiskKeyArg) to both Get-IanitorDiskToolArgs and Start-IanitorDiskTool' ($code -match 'Get-IanitorDiskToolArgs -Tool \$Tool -Disk \(\[int\]\$Disk\.Number\) -DiskKey \$key' -and $code -match 'Start-IanitorDiskTool -Tool \$Tool -Disk \(\[int\]\$Disk\.Number\) -DiskKey \$key' -and $code -match '\$key = Get-IanitorDiskKeyArg \$Disk')

# a real window (off the screen) opened through the launcher every hub button uses, which reports whether it is visible
$winPs = Join-Path $Work 'hub-window.ps1'; $winOut = Join-Path $Work 'hub-window.txt'
[IO.File]::WriteAllText($winPs, @'
param([string]$Out)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -Namespace T -Name U -MemberDefinition '[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool IsWindowVisible(System.IntPtr h);'
$f = New-Object System.Windows.Forms.Form
$f.StartPosition = 'Manual'; $f.Location = New-Object System.Drawing.Point(-30000, -30000)
$t = New-Object System.Windows.Forms.Timer; $t.Interval = 100
$t.Add_Tick({ $t.Stop(); [IO.File]::WriteAllText($Out, [string][T.U]::IsWindowVisible($f.Handle)); $f.Close() })
$f.Add_Load({ $t.Start() })
[void]$f.ShowDialog()
'@)
$p = Start-IanitorWinScript -Script $winPs -Arguments @('-Out', ('"' + $winOut + '"'))
if (-not $p.WaitForExit(60000)) { $p.Kill() }
$seen = $(if (Test-Path -LiteralPath $winOut) { [IO.File]::ReadAllText($winOut) } else { 'no answer' })
Check '3f the window of a tool opened from the hub is visible' ($seen -eq 'True') $seen

# ---------------------------------------------------------------------------
# 4. what changed (1428A 1516)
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
$usb4b = New-TestDisk 4 'Data stick (test)' 'USB' 'U2' @($pF, $pH)
$extra = New-TestDisk 5 'Extra (test)' 'USB' 'U5' @($pE)
$ln = @(Get-DmChangeLines -Before @($ssd, $stick, $usb, $reader) -After @($ssd, $stick, $usb4b, $extra))
Check '4k one line per disk with its model, the renumbering FIRST (1516)' ($ln.Count -eq 3 -and $ln[0] -eq 'Disk 4 (Data stick (test)): was disk 2, now 2 partitions') ($ln -join ' / ')
Check '4l ... then a disk plugged in (model, size), then one removed' ($ln[1] -eq 'Disk 5 (Extra (test), 32.0 GB): was plugged in' -and $ln[2] -eq 'Disk 3 (SD reader (test)): was removed') ($ln -join ' / ')
$t = Get-DmChangeText -Before @($ssd, $stick, $usb, $reader) -After @($ssd, $stick, $usb4b, $extra) -Why 'Viper has closed.'
Check '4m the status line counts them and points to the list' ($t -eq 'Viper has closed. Disks read again: 3 changes, listed at the top.') $t
$rd2 = New-TestDisk 3 'SD reader (test)' 'SD' 'U3' @($pF) (29.7 * $GB)
$ln = @(Get-DmChangeLines -Before @($reader) -After @($rd2))
Check '4n a card put in: one line' ($ln.Count -eq 1 -and $ln[0] -eq 'Disk 3 (SD reader (test)): now 1 partition, now holds a card or disk of 29.7 GB') ($ln -join ' / ')
$off = New-TestDisk 2 'Data stick (test)' 'USB' 'U2' @($pF); $off.IsOffline = $true
$ln = @(Get-DmChangeLines -Before @($usb) -After @($off))
Check '4o offline / online' ($ln.Count -eq 1 -and $ln[0] -eq 'Disk 2 (Data stick (test)): went offline' -and (@(Get-DmChangeLines -Before @($off) -After @($usb))[0]) -eq 'Disk 2 (Data stick (test)): is online again') ($ln -join ' / ')
Check '4p nothing changed: no lines' (@(Get-DmChangeLines -Before @($ssd, $usb) -After @($ssd, $usb)).Count -eq 0)

# ---------------------------------------------------------------------------
# 5. in use (1426A 1513 1503): refusals before the click and right before the change, and the note Disk Generalmajor writes
# ---------------------------------------------------------------------------
$other = Start-Process -FilePath (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -WindowStyle Hidden -PassThru -ArgumentList @('-NoProfile', '-Command', 'Start-Sleep -Seconds 120')
Start-Sleep -Milliseconds 300
try {
    Check '5a a free disk: no refusal' ((Get-DmInUseRefusal $usb) -eq '')
    [void](Set-IanitorDiskInUse -Tool 'effigi' -Doing 'copying from this disk' -Writes $false -Disk $usb -ProcessId $other.Id)
    $r = Get-DmInUseRefusal $usb
    Check '5b in use by Effigi: refused in the shared one-line words, says by what and since when (1507)' ($r -like 'Disk 2 cannot be changed now: Effigi is copying from it (since *).') $r
    Check '5c the card''s line' ((Get-DmInUseLine $usb) -like 'In use: Effigi is copying from this disk*')
    Check '5d another disk is not affected' ((Get-DmInUseRefusal $stick) -eq '')
    $script:DmFake = 'test'
    $x = Invoke-DiskAction { throw 'must not run' } 'done' -Disk $usb
    Check '5e Invoke-DiskAction refuses right before the change' (-not $x.Ok -and $x.Msg -like 'Disk 2 cannot be changed now: Effigi is copying*') $x.Msg
    $x = Invoke-DmTableChange -Action { throw 'must not run' } -OkMsg 'done' -Disk $usb -Reason 'test'
    Check '5f a table change is refused before its backup' (-not $x.Ok -and $x.Msg -like 'Disk 2 cannot be changed now: Effigi is copying*') $x.Msg
    $script:DmFake = $null
    [void](Set-IanitorDiskInUse -Tool 'testdisk' -Doing 'reading this disk' -Writes $false -Disk $stick)
    Check '5g a note of this process itself does not refuse' ((Get-DmInUseRefusal $stick) -eq '')
    Clear-IanitorDiskInUse -Tool 'testdisk' -Number 1
    # 1513: the hub and the disk actions, greyed BEFORE the click
    $h = @(Get-DmHubTools -Disk $usb -Finder $finder -Has $all)
    $w = @($h | Where-Object { $_.Why } | ForEach-Object { $_.Tool }) -join ','
    Check '5h in use by Effigi (reading): wipe and fake check greyed, copy / find / recover stay lit' ($w -eq 'fakecheck,footgun') $w
    Check '5i ... the wipe says why in the shared line' ((@($h | Where-Object { $_.Tool -eq 'footgun' })[0].Line) -like 'Disk 2 cannot be wiped now: Effigi is copying from it (since *).') (@($h | Where-Object { $_.Tool -eq 'footgun' })[0].Line)
    Check '5j every writing disk action is greyed with the In use text' (@('offline', 'readonly', 'newpart', 'init', 'restore', 'online', 'clearro', 'partwrite' | Where-Object { (Get-DmDiskActionWhy -Disk $usb -Action $_ -Finder $finder) -like 'In use: Effigi is copying from this disk (since *). Wait until it has finished.' }).Count -eq 8)
    Clear-IanitorDiskInUse -Tool 'effigi' -Number 2 -Force

    # 1503: Disk Generalmajor writes its own note while it works, and removes it at the end (also when the change throws)
    $orig = ${function:Test-DmStillSame}
    ${function:Test-DmStillSame} = { '' }   # the test disk is not a real Get-Disk
    $script:Seen = $null
    $x = Invoke-DiskAction { $script:Seen = @(Get-IanitorDiskInUse -Disk $usb) } 'done' -Disk $usb -What 'format'
    Check '5k the change ran, with a note in place' ($x.Ok -and @($script:Seen).Count -eq 1) ([string]@($script:Seen).Count + ' ' + $x.Msg)
    Check '5l ... Disk Generalmajor''s, in the shared words, writing' ($script:Seen[0].Tool -eq 'disk-general' -and $script:Seen[0].Doing -eq 'formatting a partition on this disk' -and [bool]$script:Seen[0].Writes) ($script:Seen[0] | Out-String)
    Check '5m ... removed at the end' (@(Get-IanitorDiskInUse -Disk $usb).Count -eq 0)
    $x = Invoke-DiskAction { throw 'boom' } 'done' -Disk $usb -What 'resize'
    Check '5n a change that throws: Failed, and the note is removed too' (-not $x.Ok -and $x.Msg -eq 'Failed: boom' -and @(Get-IanitorDiskInUse -Disk $usb).Count -eq 0) $x.Msg
    $script:Seen = $null
    $x = Invoke-DiskAction { $script:Seen = @(Get-IanitorDiskInUse -Disk $usb) } 'done' -Disk $usb -Doing 'bringing this disk online'
    Check '5o -Doing gives the note its own words' ($script:Seen[0].Doing -eq 'bringing this disk online')
    ${function:Test-DmStillSame} = $orig
    $src2 = [IO.File]::ReadAllText((Join-Path $repo 'owntools\IanitorDisks.ps1'))
    $whats = @(foreach ($wn in @('format', 'resize', 'delete', 'newpart', 'init', 'offline', 'readonly', 'restore')) { if ($src2 -notmatch ("-What '" + $wn + "'")) { $wn } })
    Check '5q every action names its work: format resize delete newpart init offline readonly restore' ($whats.Count -eq 0) ($whats -join ',')
    Check '5r chkdsk /f writes its note with the child process (Start-DmChkdsk -Disk)' ($src2 -match 'Set-IanitorDiskInUse -Tool ''disk-general'' -Doing \(Get-IanitorDoingText ''chkdsk''\) -Writes \$true -Disk \$Disk -ProcessId \$proc\.Id' -and $src2 -match 'Start-DmChkdsk -Letter \$Part\.Letter -Repair -Disk \$Disk')
    Check '5s the "own notes (none today)" remark is gone' ($src2 -notmatch 'none today')

    # ---------------------------------------------------------------------------
    # 6. the window with test disks (renders; nothing is read or written). Every window runs with a timeout.
    # ---------------------------------------------------------------------------
    $fake = @(
        [ordered]@{ Number = 0; Name = 'SSD (test)'; Size = 500 * $GB; Style = 'GPT'; BusType = 'SATA'; Media = 'SSD'; UniqueId = 'U0'; Serial = 'S5Y1NX0T123456'; IsBoot = $true; IsSystem = $true; LargestFree = 0; WindowsLine = 'Windows found on C:, computer name SHOP-PC-07'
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
    $script:Hung = @()
    function Invoke-Win([string]$Script, [string[]]$More, [int]$Seconds = 90) {
        # a window in its own process, output to a file, killed when it does not end in time (a hung one or a crash box)
        $n = [guid]::NewGuid().ToString('N').Substring(0, 8); $so = Join-Path $Work ('out-' + $n + '.txt'); $se = Join-Path $Work ('err-' + $n + '.txt')
        $q = @($More | ForEach-Object { if ($_ -match '\s|\.\.\.') { '"' + $_ + '"' } else { $_ } })
        $p = Start-Process -FilePath (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -WindowStyle Hidden -PassThru -RedirectStandardOutput $so -RedirectStandardError $se `
            -ArgumentList (@('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $Script + '"')) + $q)
        if (-not $p.WaitForExit($Seconds * 1000)) { try { $p.Kill() } catch { }; $script:Hung += (Split-Path -Leaf $Script) + ' ' + ($More -join ' ') }
        $lines = @(); foreach ($f in @($so, $se)) { if (Test-Path -LiteralPath $f) { $lines += @(Get-Content -LiteralPath $f | ForEach-Object { [string]$_ }) } }
        return $lines
    }
    function Invoke-Dg([string[]]$More) { return (Invoke-Win $dg (@('-FakeDisks', $json) + $More)) }
    function Get-Line($Out, [string]$Head) { $l = @($Out | Where-Object { $_ -like ($Head + ': *') } | Select-Object -First 1); if ($l.Count) { return $l[0].Substring($Head.Length + 2) }; return '' }

    $png = Join-Path $Work 'stick.png'
    $o = Invoke-Dg @('-RenderPng', $png, '-Select', '1:0')
    Check '6a the window draws (the stick chosen)' ((Test-Path -LiteralPath $png) -and (Get-Item -LiteralPath $png).Length -gt 8000) ($o -join ' / ')
    $b = Get-Line $o 'buttons'
    Check '6b on the stick: copy, fake check, wipe, offline, read-only, new partition greyed; find, recover, restore lit' ($b -like '*Take offline (greyed)*' -and $b -like '*Set read-only (greyed)*' -and $b -like '*New partition (greyed)*' -and $b -like '*Restore partition table... |*' -and $b -like '*Copy to a new disk... (greyed)*' -and $b -like '*Fake drive check... (greyed)*' -and $b -like '*Find lost partitions... |*' -and $b -like '*Recover formatted disk... |*' -and $b -like '*Wipe this disk... (greyed)*') $b
    $dt = Get-Line $o 'detail'
    Check '6c the selection line names the disk (number, model, size, table), the reasons are the shared words (1512 1507 1514)' ($dt -like 'Disk 1 selected (whole disk): Stick (test), 32.0 GB, MBR*' -and $dt -like '*Disk 1 cannot be wiped. It is the IanitorPE stick.*' -and $dt -like '*Take offline, Set read-only, New partition: This is the IanitorPE stick: Ianitor writes its logs and certificates there.*') $dt
    Check '6d the empty card reader is no card (it goes to "Cannot be used")' ((Get-Line $o 'cards') -eq '0,1,2') (Get-Line $o 'cards')
    Check '6d2 two groups, in this order (1517)' ((Get-Line $o 'groups') -eq 'This disk | Open another tool with this disk') (Get-Line $o 'groups')
    Check '6d3 an icon on every button (1517)' ($b -notlike '*NO ICON*') $b
    Check '6d4 the card says Windows is on disk 0 (1502)' ((Get-Line $o 'windows') -eq 'disk 0: Windows found on C:, computer name SHOP-PC-07') (Get-Line $o 'windows')
    $m = [regex]::Match((Get-Line $o 'size'), '^(\d+)x(\d+)$'); $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $wantH = [Math]::Min(960, $wa.Height - 56)
    Check '6d5 the window is tall (1518): 820 or more where the screen allows it, else the screen''s height less the panel' ($m.Success -and (([int]$m.Groups[2].Value -ge 800) -or ($wa.Height -lt 876)) -and [int]$m.Groups[2].Value -le $wantH) ((Get-Line $o 'size') + ' working area ' + $wa.Height)
    $o = Invoke-Dg @('-RenderPng', (Join-Path $Work 'usb.png'), '-Select', '2:0')
    $b = Get-Line $o 'buttons'
    $hubRx = '(Copy to a new disk|Fake drive check|Find lost partitions|Recover formatted disk|Wipe this disk)\.\.\.'
    Check '6e on a data stick: all five hub buttons, none greyed, Wipe last' (([regex]::Matches($b, $hubRx)).Count -eq 5 -and $b -notmatch ($hubRx + ' \(greyed\)') -and $b -like '*Wipe this disk...') $b
    Check '6e2 the selection line has number, model, size (1512), and the chosen card is in view' ((Get-Line $o 'detail') -eq 'Disk 2 selected (whole disk): Data stick (test), 64.0 GB, MBR' -and (Get-Line $o 'chosen card') -match '^top (\d+) bottom (\d+) of (\d+)$' -and [int]$Matches[1] -ge 0 -and [int]$Matches[2] -le [int]$Matches[3]) ((Get-Line $o 'detail') + ' / ' + (Get-Line $o 'chosen card'))
    $o = Invoke-Dg @('-RenderPng', (Join-Path $Work 'system.png'), '-Select', '0:0')
    $b = Get-Line $o 'buttons'
    Check '6f on the system SSD: no fake check, the wipe greyed, the table actions lit' ($b -notlike '*Fake drive check*' -and $b -like '*Wipe this disk... (greyed)*' -and $b -like '*Take offline |*') $b
    $o = Invoke-Dg @('-RenderPng', (Join-Path $Work 'part.png'), '-Select', '0:3')
    $b = Get-Line $o 'buttons'
    Check '6g a partition chosen: its own buttons AND the hub row (1515), in two groups' ($b -like 'Check disk*' -and $b -like '*Copy to a new disk...*' -and $b -like '*Wipe this disk...*' -and (Get-Line $o 'groups') -eq 'This partition | Open another tool with disk 0' -and $b -notlike '*NO ICON*') ($b + ' / ' + (Get-Line $o 'groups'))
    Check '6g2 the partition line names disk, partition, model' ((Get-Line $o 'detail') -like 'Disk 0, partition 3 (SSD (test)):  C:  *' ) (Get-Line $o 'detail')
    $o = Invoke-Dg @('-RenderPng', (Join-Path $Work 'none.png'))
    $b = Get-Line $o 'buttons'
    Check '6h nothing chosen: the five hub buttons are there, greyed, with an icon (1515)' (([regex]::Matches($b, $hubRx + ' \(greyed\)')).Count -eq 5 -and $b -notlike '*NO ICON*' -and (Get-Line $o 'groups') -like 'Open another tool with a disk (choose a disk first)') $b
    $o = Invoke-Dg @('-RenderPng', (Join-Path $Work 'folded.png'), '-Disk', '2')
    Check '6i -Disk 2: that card alone, chosen (1425A), with the one note line' ((Get-Line $o 'cards') -eq '2' -and (Get-Line $o 'detail') -like 'Disk 2 selected (whole disk)*' -and (Get-Line $o 'handoff') -eq 'chosen | Disk 2 was chosen. Compare its card with the real drive. "Change disk..." shows the other disks.') ((Get-Line $o 'cards') + ' / ' + (Get-Line $o 'handoff'))
    $o = Invoke-Dg @('-RenderPng', (Join-Path $Work 'folded2.png'), '-Disk', '2', '-DiskKey', 'u:U2', '-From', 'effigi')
    Check '6i2 -Disk 2 -DiskKey (the right key) -From effigi: chosen, "chosen in Effigi"' ((Get-Line $o 'cards') -eq '2' -and (Get-Line $o 'handoff') -like 'chosen | Disk 2 was chosen in Effigi.*') (Get-Line $o 'handoff')
    $o = Invoke-Dg @('-RenderPng', (Join-Path $Work 'changed.png'), '-Disk', '2', '-DiskKey', 'SOME-OTHER-DISK', '-From', 'effigi')
    Check '6j another disk under the number (1501): NOT chosen, folded on its greyed card, the reason in red' ((Get-Line $o 'cards') -eq '2' -and (Get-Line $o 'detail') -like 'Nothing selected*' -and (Get-Line $o 'handoff') -eq 'changed | Disk 2 is not the disk Effigi meant any more (a disk was plugged in or out).' -and ([regex]::Matches((Get-Line $o 'buttons'), '\(greyed\)')).Count -eq 5) ((Get-Line $o 'cards') + ' / ' + (Get-Line $o 'handoff'))
    $o = Invoke-Dg @('-RenderPng', (Join-Path $Work 'refused.png'), '-Disk', '3', '-From', 'effigi')
    Check '6k a disk that cannot be used (no card): folded on its greyed card, not chosen, the one-line refusal (1500 1507)' ((Get-Line $o 'cards') -eq '3' -and (Get-Line $o 'detail') -like 'Nothing selected*' -and (Get-Line $o 'handoff') -eq 'refused | Disk 3 cannot be used. There is no card or disk in this drive.') ((Get-Line $o 'cards') + ' / ' + (Get-Line $o 'handoff'))
    $o = Invoke-Dg @('-RenderPng', (Join-Path $Work 'missing.png'), '-Disk', '9', '-From', 'effigi')
    Check '6l a disk that is not there: every disk, nothing chosen, the red line' ((Get-Line $o 'cards') -eq '0,1,2' -and (Get-Line $o 'detail') -like 'Nothing selected*' -and (Get-Line $o 'handoff') -eq 'missing | Disk 9 (asked for by Effigi) is not here any more.') ((Get-Line $o 'cards') + ' / ' + (Get-Line $o 'handoff'))
    $o = Invoke-Dg @('-RenderPng', (Join-Path $Work 'change.png'), '-Select', '2:0', '-RenderChange', $json2)
    $st = Get-Line $o 'after status'
    Check '6m a disk renumbered: the status counts the changes (1428A)' ($st -eq 'Disks read again: 2 changes, listed at the top.') $st
    $ch = Get-Line $o 'after changes'
    Check '6m2 ... and the list at the top has the time and one line per disk, the renumbering first (1516)' ($ch -match '^Disks read again at \d\d:\d\d: / Disk 4 \(Data stick \(test\)\): was disk 2 / Disk 3 \(SD reader \(test\)\): was removed') $ch
    Check '6n ... and the chosen disk is still chosen, under its new number' ((Get-Line $o 'after chosen') -eq '4') (Get-Line $o 'after chosen')
    Check '6o ... the after picture is drawn' ((Test-Path -LiteralPath (Join-Path $Work 'change-after.png')))

    # the in-use refusal before a confirm, through the real button (ianitor-diskman.ps1 -RenderConfirm clicks it)
    [void](Set-IanitorDiskInUse -Tool 'effigi' -Doing 'copying from this disk' -Writes $false -Disk ([pscustomobject]@{ Number = 0; UniqueId = 'U0'; Serial = 'S5Y1NX0T123456' }) -ProcessId $other.Id)
    $dm = Join-Path $repo 'owntools\ianitor-diskman.ps1'
    $cpng = Join-Path $Work 'confirm.png'
    $o = Invoke-Win $dm @('-FakeDisks', $json, '-RenderPng', (Join-Path $Work 'dm.png'), '-Select', '0:3', '-RenderConfirm', $cpng, '-Click', 'Delete...')
    $l = @($o | Where-Object { $_ -like 'after Delete...:*' }) -join ''
    Check '6p Delete on a disk in use: the button is greyed, so no confirm opens (the handler''s own refusal is 5e / 5f)' ($l -like 'after Delete...:*' -and -not (Test-Path -LiteralPath $cpng)) $l
    $o = Invoke-Dg @('-RenderPng', (Join-Path $Work 'inuse.png'), '-Select', '0:3')
    Check '6q the in-use partition actions are greyed BEFORE the click (1513), Check disk stays lit' ((Get-Line $o 'buttons') -like 'Check disk |*Repair disk... (greyed)*Format... (greyed)*Delete... (greyed)*' -and (Get-Line $o 'detail') -like '*Repair disk, Change letter, Remove letter, Format, Resize, Delete: In use: Effigi is copying from this disk*') ((Get-Line $o 'buttons') + ' / ' + (Get-Line $o 'detail'))
    $o = Invoke-Dg @('-RenderPng', (Join-Path $Work 'inuse2.png'), '-Select', '0:0')
    Check '6r the in-use whole disk: offline / read-only / restore greyed, wipe greyed, copy lit (reading)' ((Get-Line $o 'buttons') -like '*Take offline (greyed)*Set read-only (greyed)*Restore partition table... (greyed)*Copy to a new disk... |*Wipe this disk... (greyed)*') (Get-Line $o 'buttons')
    Check '6s no window test hung or crashed (each ran with a timeout)' ($script:Hung.Count -eq 0) ($script:Hung -join '; ')

    # ---------------------------------------------------------------------------
    # 7. the watch (1428A 1511), in this process: a tool that ended, a tool that changed a disk, a disk that came or went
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
    Check '7c2 the list at the top says nothing changed, with the time' ($script:DmChange -and @($script:DmChange.Lines).Count -eq 0 -and $script:DmChangeBox.Controls.Count -gt 0)
    Set-DmStatus ''
    $script:DmTick = 0; Update-DmWatch
    Check '7d nothing changed: no new line (odd tick, no Get-Disk look)' ($script:DmStatus.Text -eq '') $script:DmStatus.Text
    $script:DmFake = [IO.Path]::GetFullPath($json2)   # another file: another signature, as when a disk comes or goes
    $script:DmTick = 1; Update-DmWatch
    Check '7e a disk came or went: the status counts what changed' ($script:DmStatus.Text -eq 'Disks read again: 2 changes, listed at the top.') $script:DmStatus.Text
    Check '7e2 ... and the list holds one line per disk, the renumbering first' (@($script:DmChange.Lines).Count -eq 2 -and $script:DmChange.Lines[0] -like 'Disk 4 (Data stick (test)): was disk 2*') ($script:DmChange.Lines -join ' / ')
    Check '7f the chosen disk followed to disk 4' ($script:DmSelDisk -eq 4) ([string]$script:DmSelDisk)
    Check '7g the cards are built again' ((@($script:DmCards.Keys | Sort-Object) -join ',') -eq '0,1,4') (@($script:DmCards.Keys | Sort-Object) -join ',')
    Check '7h the chosen card has the gold edge' ([bool]$script:DmCards['4'].Tag.Chosen -and -not [bool]$script:DmCards['0'].Tag.Chosen)
    $script:DmTick = 1; Set-DmStatus ''; Update-DmWatch
    Check '7i read once: the next look finds nothing new' ($script:DmStatus.Text -eq '') $script:DmStatus.Text
    Check '7i2 ... and the list stays until the next re-read' (@($script:DmChange.Lines).Count -eq 2)
    # Erlend 5 Dec, the easter egg: the same card a third time in a row gets one grey line under it; another card or a
    # re-read takes it away
    $eggText = '[Logic - Easy: Success] Yes, this is the disk you clicked twice already.'
    # (disk 0 = the system disk of the fake set; disk 1 = the IanitorPE stick, which never gets the line)
    Step-DmClickEgg 0; Step-DmClickEgg 0
    Check '7v two clicks on one card: no line yet' ($null -eq $script:DmEggLabel)
    Step-DmClickEgg 0
    $eggAt = $(if ($script:DmEggLabel) { $script:DmList.Controls.GetChildIndex($script:DmEggLabel) } else { -1 })
    $cardAt = $script:DmList.Controls.GetChildIndex($script:DmCards['0'])
    Check '7v2 the third click: the line, right under that card, in TextOff grey' ($script:DmEggLabel -and $script:DmEggLabel.Text -eq $eggText -and $eggAt -eq ($cardAt + 1) -and $script:DmEggLabel.ForeColor -eq $IanitorTheme.TextOff) ('label ' + [bool]$script:DmEggLabel + ', at ' + $eggAt + ', card at ' + $cardAt)
    Step-DmClickEgg 4
    Check '7v3 a click on another card takes it away' ($null -eq $script:DmEggLabel -and -not @($script:DmList.Controls | Where-Object { $_.Text -eq $eggText }).Count)
    Check '7v4 the IanitorPE stick is disk 1 here' ((Test-IanitorStickDisk -Finder $script:DmFinder -Number 1) -eq 'stick')
    Step-DmClickEgg 1; Step-DmClickEgg 1; Step-DmClickEgg 1
    Check '7v5 ... and its card never gets the line' ($null -eq $script:DmEggLabel -and -not @($script:DmList.Controls | Where-Object { $_.Text -eq $eggText }).Count)
    Step-DmClickEgg 0; Step-DmClickEgg 0; Step-DmClickEgg 0; Build-DmList
    Check '7v6 a re-read takes it away' ($null -eq $script:DmEggLabel -and -not @($script:DmList.Controls | Where-Object { $_.Text -eq $eggText }).Count)
    # 1511: Effigi stays open after a copy and writes "a disk was changed"; Disk Generalmajor reads again once
    Start-Sleep -Milliseconds 120
    Set-IanitorDisksChanged -Tool 'effigi' -Number 4
    $script:DmTick = 1; Update-DmWatch
    Check '7j a newer "disk changed" note: read again, says who and which disk' ($script:DmStatus.Text -like 'Effigi changed disk 4. Disks read again: nothing changed.') $script:DmStatus.Text
    Check '7k ... only once' ($null -eq (Get-IanitorDisksChanged -Since $script:DmLastRead))
    Set-DmStatus ''; $script:DmTick = 1; Update-DmWatch
    Check '7l the next look finds nothing' ($script:DmStatus.Text -eq '') $script:DmStatus.Text
    Check '7m an older note than the last read does not read again' ($null -eq (Get-IanitorDisksChanged -Since (Get-Date).AddMinutes(1)))

    # 1503: chkdsk /f is a CHILD process: its note carries the child's PID and goes away when the check has ended
    $logDir = Join-Path $Work 'chklogs'; New-Item -ItemType Directory -Force -Path $logDir | Out-Null
    function Get-DmLogDir { return $logDir }
    $chk = Join-Path $Work 'fakechk.cmd'
    [IO.File]::WriteAllText($chk, ("@echo off`r`nping -n 3 127.0.0.1 >nul`r`necho Windows has scanned the file system and found no problems.`r`nexit /b 0`r`n"), (New-Object Text.ASCIIEncoding))
    $script:DmChkExe = $chk
    $d4 = @($script:DmDisks | Where-Object { $_.Number -eq 4 })[0]
    $lg = Start-DmChkdsk -Letter 'F' -Repair -Disk $d4
    $notes = @(Get-IanitorDiskInUse -Disk $d4)
    Check '7n a repair is running: a note, Disk Generalmajor''s, with the child''s PID, in the shared words' ($lg -and $notes.Count -eq 1 -and $notes[0].Tool -eq 'disk-general' -and [int]$notes[0].Pid -eq [int]$script:DmChk.Proc.Id -and $notes[0].Doing -eq 'repairing a partition on this disk (chkdsk /f)' -and [bool]$notes[0].Writes) ($notes | Out-String)
    Check '7o ... and another tool would be refused (it sees an In use text)' ((Get-IanitorInUseText -Disk $d4 -ForWriting $true) -like 'In use: Disk Generalmajor is repairing a partition on this disk*')
    $t0 = Get-Date
    while ($script:DmChk -and ((Get-Date) - $t0).TotalSeconds -lt 25) { Start-Sleep -Milliseconds 400; Update-DmChkdsk }
    Check '7p the check ended: its note is removed' (-not $script:DmChk -and @(Get-IanitorDiskInUse -Disk $d4).Count -eq 0 -and -not (Test-Path -LiteralPath (Get-IanitorInUseFile 'disk-general' 4))) ([string]@(Get-IanitorDiskInUse -Disk $d4).Count)
    $script:DmChkExe = $null
    $script:DmFake = $null
    $panel.Dispose()

    # 1500 1501 in this process: the four states of a disk handed over
    $script:DmFake = [IO.Path]::GetFullPath($json)
    $p1 = New-DiskPanel -Owner $null -Disk 2 -DiskKey 'u:U2' -From 'effigi'
    Check '7q the right disk: chosen and folded' ($script:DmHand.State -eq 'chosen' -and $script:DmSelDisk -eq 2 -and $script:DmFoldTo -eq 2 -and (@($script:DmCards.Keys) -join ',') -eq '2'); $p1.Dispose()
    $p1 = New-DiskPanel -Owner $null -Disk 2 -DiskKey 'NOT-U2' -From 'effigi'
    Check '7r another disk under the number: never chosen, folded, greyed card with the reason' ($script:DmHand.State -eq 'changed' -and $null -eq $script:DmSelDisk -and $script:DmFoldTo -eq 2 -and $script:DmCards['2'].Tag.Off -and @($script:DmActions.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] -and $_.Enabled }).Count -eq 0); $p1.Dispose()
    $p1 = New-DiskPanel -Owner $null -Disk 3 -From 'effigi'
    Check '7s a refused disk (no card): never chosen, folded on its greyed card' ($script:DmHand.State -eq 'refused' -and $null -eq $script:DmSelDisk -and $script:DmFoldTo -eq 3 -and $script:DmCards['3'].Tag.Off); $p1.Dispose()
    $p1 = New-DiskPanel -Owner $null -Disk 9
    Check '7t a missing disk: nothing chosen, not folded, every card' ($script:DmHand.State -eq 'missing' -and $null -eq $script:DmSelDisk -and $script:DmFoldTo -eq -1 -and (@($script:DmCards.Keys | Sort-Object) -join ',') -eq '0,1,2'); $p1.Dispose()
    $p1 = New-DiskPanel -Owner $null
    Check '7u no disk asked for: the plain list' ($script:DmHand -eq $null -and $null -eq $script:DmSelDisk -and $script:DmFoldTo -eq -1); $p1.Dispose()
    $script:DmFake = $null
} finally {
    try { Stop-Process -Id $other.Id -Force -ErrorAction Stop } catch { }
    $env:IANITOR_INUSE_DIR = $oldEnv
    $env:IANITOR_DISKSPACE = $oldDsp
    $script:DmFake = $null; $script:DmChkExe = $null
}

# sizes and words: nothing of the old forms is left in the file (1506 1507)
$code = [IO.File]::ReadAllText((Join-Path $repo 'owntools\IanitorDisks.ps1'))
Check '8a no Format-DmSize and no own N0/N1 size format in IanitorDisks.ps1 (1506)' ($code -notmatch 'Format-DmSize' -and $code -notmatch "\{0:N[01]\} (GB|MB|TB)")
Check '8b the old refusal words are gone (1507)' ($code -notmatch 'cannot be wiped from here' -and $code -notmatch 'No media in this drive' -and $code -notmatch 'the check would fill it' -and $code -notmatch 'was not changed\. ')
$menu = [IO.File]::ReadAllText((Join-Path $repo 'pe\panel\ianitor-menu.ps1'))
Check '8c the tile says where to start (1515)' ($menu.Contains("'Start here: disks, partitions, health and the disk tools'"))

# ASCII and parse of the files this part changed
foreach ($f in @('owntools\IanitorDisks.ps1', 'owntools\ianitor-disks-hardware.ps1', 'pe\panel\ianitor-menu.ps1', 'tests\diskgeneral\test-diskgeneral.ps1')) {
    $p = Join-Path $repo $f
    $bytes = [IO.File]::ReadAllBytes($p)
    Check ('9 ' + $f + ' is ASCII') (-not @($bytes | Where-Object { $_ -gt 127 }).Count)
    $err = $null; [void][System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$null, [ref]$err)
    Check ('9 ' + $f + ' parses') (-not @($err).Count)
}

if (-not $Keep) { try { Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction Stop } catch { } }
Write-Host ('{0} passed, {1} failed' -f $script:passes, $script:fails)
exit $script:fails
