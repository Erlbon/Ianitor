# test-bootfix-bcdcopy.ps1 - Boot repair copies the old boot settings (BCD) before bcdboot rewrites them. No old BCD: it goes
# on. A copy that fails: it asks, and "No" changes nothing. Boot repair's own functions run on mocks and scratch files; no
# bcdboot, no partition cmdlet and no window. Exit code = number of failures. ASCII only.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$script:fails = 0
function Check([bool]$Ok, [string]$Name, [string]$Got = '') { if ($Ok) { Write-Host ('OK   ' + $Name) } else { Write-Host ('FAIL ' + $Name + '  ' + $Got); $script:fails++ } }
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('ianitor-t-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
[void](New-Item -ItemType Directory -Path $tmp)
. (Join-Path $repo 'tests\common\TestFunctions.ps1')
$win = Join-Path $repo 'owntools\ianitor-bootfix.ps1'
. ([scriptblock]::Create((Get-IanitorFunctionText -Path $win -Name 'Save-OldBcd', 'Get-BfKeepDir', 'Test-BfFolderKept', 'Set-EbKeptDir', 'Get-BfRebuildPlan', 'Get-BfRebuildMessage', 'Format-EspText', 'Format-BootPartText', 'Invoke-Rebuild')))
try {
    $Sys = $tmp; $DryRun = $false; $Firmware = 'UEFI'; $LogStamp = '20261224-120000'
    $script:LogL = New-Object System.Collections.Generic.List[string]
    $script:Evt = New-Object System.Collections.Generic.List[string]
    $script:Answer = $false; $script:Stick = Join-Path $tmp 'stick'
    $LogFile = Join-Path $tmp 'log.txt'
    function Write-FixLog([string]$T) { $script:LogL.Add($T) }
    function Find-StickRoot { return $script:Stick }
    function Test-IanitorLive { return $true }
    function Test-BfBcdboot { return $true }
    function Invoke-Logged([string]$Exe, [string[]]$ArgList) { $script:Evt.Add('bcdboot'); return 0 }
    function Confirm-BfNoCopy([string]$Why) { $script:Evt.Add('ask ' + $Why); return $script:Answer }
    $esp = [pscustomobject]@{ DiskNumber = 1; PartitionNumber = 1; Size = 100MB; DriveLetter = 'F' }
    $inst = [pscustomobject]@{ Letter = 'D:'; Name = 'Windows 11'; Version = '11'; Disk = 1; Style = 'GPT'; SizeGb = 100; Esp = $esp; Active = $null }

    Write-Host '1. The copy itself'
    # the "drive" is a scratch folder: Save-OldBcd puts ":\" between its letter and the path, so read the source text once
    $body = (Get-IanitorFunctionText -Path $win -Name 'Save-OldBcd').Replace('$EspLetter + '':\'' + $Rel', 'Join-Path $EspLetter $Rel')
    Check ($body.Contains('Join-Path $EspLetter $Rel')) 'the source line is where the test expects it'
    . ([scriptblock]::Create($body.Replace('function Save-OldBcd', 'function Save-TestBcd')))
    $drv = Join-Path $tmp 'drv'; [void](New-Item -ItemType Directory -Path $drv)
    Check ((Save-TestBcd $inst $drv 'BCD').State -eq 'none') 'no BCD: none, not a failed copy'
    Check ((Save-TestBcd $inst $drv (Join-Path 'Boot' 'BCD')).State -eq 'none') 'no Boot folder either: none'
    [System.IO.File]::WriteAllText((Join-Path $drv 'BCD'), 'first')
    Check ((Save-TestBcd $inst $drv 'BCD').State -eq 'saved') 'a BCD that can be copied: saved'
    [System.IO.File]::WriteAllText((Join-Path $drv 'BCD'), 'second')
    Check ((Save-TestBcd $inst $drv 'BCD').State -eq 'saved') 'a second rebuild: saved too'
    $baks = @(Get-ChildItem -LiteralPath (Join-Path $script:Stick 'ianitorpe\logs') -Filter 'bcd-before-*.bak' | Sort-Object { $_.Name.Length })
    Check ($baks.Count -eq 2 -and [System.IO.File]::ReadAllText($baks[0].FullName) -eq 'first' -and [System.IO.File]::ReadAllText($baks[1].FullName) -eq 'second') 'the first copy is not overwritten' ([string]$baks.Count)
    $file = Join-Path $tmp 'a-file'; [System.IO.File]::WriteAllText($file, 'x'); $script:Stick = $file   # a "stick" that takes no folder
    $r = Save-TestBcd $inst $drv 'BCD'
    Check ($r.State -eq 'failed' -and $r.Why) 'a copy that cannot be written: failed, with the reason' ($r | Out-String)

    Write-Host '1b. No stick: a folder that outlives a restart'
    $script:Stick = $null; $script:BfKeep = ''; $form = $null; $oldDrive = $env:SystemDrive; $env:SystemDrive = 'X:'
    try {
        $script:Picks = 0; $script:Pick = ''
        function Select-IanitorFolder { param($Owner, $Title, $Note, [switch]$NoX) if (-not $NoX) { throw 'X: is offered' }; $script:Picks++; return $script:Pick }
        $r = Save-TestBcd $inst $drv 'BCD'
        Check ($r.State -eq 'failed' -and $r.Why -like '*no folder was chosen*') 'nothing picked: failed, so the caller asks' ($r | Out-String)
        $script:Pick = 'X:\copies'
        Check ((Save-TestBcd $inst $drv 'BCD').State -eq 'failed') 'a folder on X: is not taken'
        $script:Pick = Join-Path $tmp 'kept'; [void](New-Item -ItemType Directory -Path $script:Pick); $script:Picks = 0
        Check ((Save-TestBcd $inst $drv 'BCD').State -eq 'saved' -and @(Get-ChildItem -LiteralPath $script:Pick -Filter 'bcd-before-*.bak').Count -eq 1) 'a picked folder gets the copy'
        $null = Save-TestBcd $inst $drv 'BCD'
        Check ($script:Picks -eq 1) 'the folder is asked for once' ([string]$script:Picks)

        # the firmware entries: copies made in memory move to the picked folder before a change
        $env:SystemDrive = Join-Path $tmp 'mem'
        $mem = $env:SystemDrive + '\b'; [void](New-Item -ItemType Directory -Force -Path $mem); [System.IO.File]::WriteAllText((Join-Path $mem 'efiboot-pc-1-full.json'), '{}')
        function Confirm-EbMemoryOnly { $script:Asked++; return $script:Answer }
        $script:Asked = 0; $script:Eb = @{ BackupDir = $mem }
        Check ((Set-EbKeptDir) -and $script:Eb.BackupDir -eq $script:Pick -and (Test-Path -LiteralPath (Join-Path $script:Pick 'efiboot-pc-1-full.json')) -and $script:Asked -eq 0) 'firmware entries: the copy as the PC came in is kept too' $script:Eb.BackupDir
        $script:BfKeep = ''; $script:Pick = ''; $script:Eb = @{ BackupDir = $mem }; $script:Answer = $false
        Check (-not (Set-EbKeptDir) -and $script:Asked -eq 1) 'firmware entries: nothing picked: it asks, and No stops'
        $script:Answer = $true
        Check ((Set-EbKeptDir) -and $script:Eb.BackupDir -eq $mem) 'firmware entries: Yes goes on with the copy in memory'
        $script:Answer = $false
    } finally { $env:SystemDrive = $oldDrive }
    Check ((Get-IanitorFunctionText -Path $win -Name 'Confirm-EbMemoryOnly') -match "'YesNo', 'Warning', 'Button2'") 'that question has No as its default'

    Write-Host '2. The rebuild'
    function Test-BfMoved { return $false }
    function Save-OldBcd($i, [string]$EspLetter, [string]$Rel = '') { return @{ State = $script:State; Why = 'the disk is full' } }
    foreach ($c in @(@('saved', $false, $true, 'bcdboot'), @('none', $false, $true, 'bcdboot'), @('failed', $false, $false, 'ask the disk is full'), @('failed', $true, $true, 'ask the disk is full|bcdboot'))) {
        $script:State = $c[0]; $script:Answer = $c[1]; $script:Evt.Clear(); $script:LogL.Clear()
        $ok = Invoke-Rebuild $inst
        Check ($ok -eq $c[2] -and ($script:Evt -join '|') -eq $c[3]) ('copy ' + $c[0] + ', answer ' + $c[1] + ': ' + $c[3]) ([string]$ok + ' ' + ($script:Evt -join '|'))
        if ($c[0] -eq 'failed' -and -not $c[1]) { Check (@($script:LogL | Where-Object { $_ -like '*stopped*were not changed*' }).Count -eq 1) 'the log says that it stopped and changed nothing' }
    }

    Write-Host '3. Another disk has the number now'
    # made-up disks: number -> the disk that has it. Partition 1 = boot (F:), partition 3 = Windows (D:)
    foreach ($n in 'Get-BfPartId', 'Test-BfLetterMoved', 'Test-BfMoved', 'Write-BfMoved', 'Confirm-BfSession') { try { . ([scriptblock]::Create((Get-IanitorFunctionText -Path $win -Name $n))) } catch { } }
    $script:Disks = @{ 1 = 'A'; 2 = 'B' }; $script:On = @{ F = @(1, 1); D = @(1, 3) }
    function Update-HostStorageCache { }   # never this PC's own
    function Get-Disk { param($Number, $ErrorAction) if (-not $script:Disks[[int]$Number]) { throw 'no such disk' }; return [pscustomobject]@{ Number = $Number; UniqueId = 'same-enclosure'; SerialNumber = $script:Disks[[int]$Number]; Size = 500GB; PartitionStyle = 'GPT'; Guid = 'g'; Signature = $null } }
    function Get-Partition { param($DiskNumber, $PartitionNumber, $DriveLetter, $ErrorAction)
        if ($DriveLetter) { $DiskNumber = $script:On[[string]$DriveLetter][0]; $PartitionNumber = $script:On[[string]$DriveLetter][1] }
        return [pscustomobject]@{ DiskNumber = $DiskNumber; PartitionNumber = $PartitionNumber; Offset = 1MB * $PartitionNumber; Size = 100MB; Guid = 'p' + $PartitionNumber } }
    if (Get-Command Get-BfPartId -ErrorAction SilentlyContinue) { $inst | Add-Member WinId (Get-BfPartId 1 3); $inst | Add-Member BootId (Get-BfPartId 1 1) }
    function Save-OldBcd($i, [string]$EspLetter, [string]$Rel = '') { $script:Evt.Add('copy'); & $script:While; return @{ State = 'none'; Why = '' } }
    $script:While = { }
    foreach ($c in @(
        @('nothing changed', { }, { }, 'copy|bcdboot', $true),
        @('another disk with number 1', { $script:Disks[1] = 'C' }, { }, '', $false),
        @('disk 1 is gone', { $script:Disks.Remove(1) }, { }, '', $false),
        @('the disk changes while a question waits', { }, { $script:Disks[1] = 'C' }, 'copy', $false),
        @('the boot letter is on another disk now', { $script:On['F'] = @(2, 1) }, { }, '', $false),
        @('the Windows letter is on another disk now', { $script:On['D'] = @(2, 3) }, { }, '', $false))) {
        $script:Disks = @{ 1 = 'A'; 2 = 'B' }; $script:On = @{ F = @(1, 1); D = @(1, 3) }
        $script:Evt.Clear(); $script:LogL.Clear(); & $c[1]; $script:While = $c[2]
        $ok = Invoke-Rebuild $inst
        Check ($ok -eq $c[4] -and ($script:Evt -join '|') -eq $c[3]) $c[0] ([string]$ok + ' ' + ($script:Evt -join '|'))
        if (-not $c[4]) { Check (@($script:LogL | Where-Object { $_ -like 'rebuild: stopped*open it again*' }).Count -eq 1) '  the log says why and what to do' }
    }

    Write-Host '3b. The saved session (hiberfil.sys) is only deleted on the disk that the window showed'
    # the real question with a made-up form: the disk can change while it waits, and the answer is always "Discard"
    Add-Type -AssemblyName System.Drawing
    . ([scriptblock]::Create((Get-IanitorFunctionText -Path (Join-Path $repo 'owntools\IanitorCommon.ps1') -Name 'Confirm-IanitorSavedSession')))
    function New-TestControl { return [pscustomobject]@{ MinimumSize = 0; MaximumSize = 0; FormBorderStyle = 0; MaximizeBox = 0; MinimizeBox = 0; ForeColor = 0; Location = 0; DialogResult = 0; AcceptButton = 0; CancelButton = 0
        FlatAppearance = [pscustomobject]@{ BorderColor = 0 }; Controls = (New-Object 'System.Collections.Generic.List[object]') } }
    function New-IanitorLabel { param($Text, [switch]$Heading) return (New-TestControl) }
    function New-IanitorButton { param($Text, $Width, $Height) return (New-TestControl) }
    function New-IanitorForm { param($Title, $Width, $Height)
        $f = New-TestControl
        $f | Add-Member -MemberType ScriptMethod -Name ShowDialog -Value { & $script:While; return 'OK' }
        $f | Add-Member -MemberType ScriptMethod -Name Dispose -Value { }
        return $f }
    $hib = Join-Path $tmp 'hiberfil.sys'
    function Get-IanitorSavedSession([string]$Root) { return @{ State = 'session'; Hiberfil = $hib } }
    function Get-IanitorSavedSessionText($S) { return 'saved session' }
    $form = $null; $IanitorTheme = @{ Bad = 0 }
    foreach ($c in @(@('nothing changed', { }, $true), @('the Windows letter goes to another disk while the question waits', { $script:On['D'] = @(2, 3) }, $false))) {
        $script:Disks = @{ 1 = 'A'; 2 = 'B' }; $script:On = @{ F = @(1, 1); D = @(1, 3) }; $script:IcSessionOk = @{}
        [System.IO.File]::WriteAllText($hib, 'HIBR'); $script:LogL.Clear(); $script:While = $c[1]
        $ok = Confirm-BfSession $inst 'check disk'
        Check ($ok -eq $c[2] -and (Test-Path -LiteralPath $hib) -ne $c[2]) $c[0] ([string]$ok + ' ' + ($script:LogL -join ' | '))
        if (-not $c[2]) { Check (@($script:LogL | Where-Object { $_ -like 'check disk: stopped, nothing was changed*open it again*' }).Count -eq 1) '  the log says why and what to do' }
    }
    Check (@([regex]::Matches([System.IO.File]::ReadAllText($win), 'Confirm-IanitorSavedSession -Root')).Count -eq 1) 'both buttons ask through that check'
    $ask = Get-IanitorFunctionText -Path $win -Name 'Confirm-BfNoCopy'
    Check ($ask -match "'YesNo', 'Warning', 'Button2'") 'the question has No as its default'
    Check ((Get-BfRebuildMessage $inst 'UEFI') -like '*If the copy fails, it stops and asks you.*') 'the first question says so'
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
Write-Host ('failures: ' + $script:fails)
exit $script:fails
