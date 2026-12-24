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
    function Save-OldBcd($i, [string]$EspLetter, [string]$Rel = '') { return @{ State = $script:State; Why = 'the disk is full' } }
    foreach ($c in @(@('saved', $false, $true, 'bcdboot'), @('none', $false, $true, 'bcdboot'), @('failed', $false, $false, 'ask the disk is full'), @('failed', $true, $true, 'ask the disk is full|bcdboot'))) {
        $script:State = $c[0]; $script:Answer = $c[1]; $script:Evt.Clear(); $script:LogL.Clear()
        $ok = Invoke-Rebuild $inst
        Check ($ok -eq $c[2] -and ($script:Evt -join '|') -eq $c[3]) ('copy ' + $c[0] + ', answer ' + $c[1] + ': ' + $c[3]) ([string]$ok + ' ' + ($script:Evt -join '|'))
        if ($c[0] -eq 'failed' -and -not $c[1]) { Check (@($script:LogL | Where-Object { $_ -like '*stopped*were not changed*' }).Count -eq 1) 'the log says that it stopped and changed nothing' }
    }
    $ask = Get-IanitorFunctionText -Path $win -Name 'Confirm-BfNoCopy'
    Check ($ask -match "'YesNo', 'Warning', 'Button2'") 'the question has No as its default'
    Check ((Get-BfRebuildMessage $inst 'UEFI') -like '*If the copy fails, it stops and asks you.*') 'the first question says so'
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
Write-Host ('failures: ' + $script:fails)
exit $script:fails
