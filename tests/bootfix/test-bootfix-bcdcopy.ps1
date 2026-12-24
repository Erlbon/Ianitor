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
. ([scriptblock]::Create((Get-IanitorFunctionText -Path $win -Name 'Save-OldBcd', 'Get-BfRebuildPlan', 'Get-BfRebuildMessage', 'Format-EspText', 'Format-BootPartText', 'Invoke-Rebuild')))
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
