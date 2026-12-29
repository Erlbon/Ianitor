# test-bootfix-bios.ps1 - 1560A: Boot repair rebuilds the boot files on a BIOS / MBR PC too.
# Everything runs on MOCKS: Boot repair's own functions are cut out of ianitor-bootfix.ps1 and the programs they would
# start (bcdboot, bootsect), the partition cmdlets and the backup helper are replaced by recorders. Nothing here can
# touch a disk or this PC's own boot: no real bcdboot / bootsect / Add-PartitionAccessPath is ever called.
#   1. the plan: UEFI as before; BIOS needs an MBR disk with an active partition; the refusal words
#   2. BIOS with bootsect: old BCD saved, first sector saved, THEN bcdboot /f BIOS /s <active>, then bootsect /nt60 /mbr
#   3. BIOS without bootsect (the build's case): BCD part only, and the window and log say so
#   4. no first-sector backup = no MBR write; a failed bcdboot = no bootsect; the UEFI path is unchanged
#   5. the build: bootsect is in no list the build copies (so a stock stick takes branch 3)
# Exit code = number of failures. Scratch only under the system temp folder, removed at the end. ASCII only.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repo 'tests\common\TestFunctions.ps1')
$script:fails = 0
function Check([bool]$Ok, [string]$Name, [string]$Got = '') { if ($Ok) { Write-Host ('OK   ' + $Name) } else { Write-Host ('FAIL ' + $Name + '  ' + $Got); $script:fails++ } }

$win = Join-Path $repo 'owntools\ianitor-bootfix.ps1'
. ([scriptblock]::Create((Get-IanitorFunctionText -Path $win -Name 'Format-EspText', 'Format-BootPartText', 'Get-BfBootsect', 'Test-BfBcdboot', 'Get-BfRebuildPlan', 'Get-BfRebuildMessage', 'Save-BfMbr', 'Invoke-Rebuild', 'Get-BfKeepDir', 'Test-BfFolderKept')))

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('ianitor-bfbios-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
[void](New-Item -ItemType Directory -Path $tmp)
try {
    $Sys = Join-Path $tmp 'sys32'; [void](New-Item -ItemType Directory -Path $Sys)
    $LogFile = Join-Path $tmp 'ianitor-bootfix-test.txt'
    $DryRun = $false
    $Firmware = 'BIOS'
    $script:Evt = New-Object System.Collections.Generic.List[string]   # what was called, in order
    $script:LogL = New-Object System.Collections.Generic.List[string]
    $script:Codes = @{ bcdboot = 0; bootsect = 0 }
    $script:BackupOk = $true
    $script:Stick = $null; $script:BfKeep = ''; $form = $null; $script:Pick = Join-Path $tmp 'picked\partbackups'
    $script:MockLive = $true
    function Select-IanitorFolder { param($Owner, $Title, $Note, [switch]$NoX) return $script:Pick }
    function Test-IanitorLive { return $script:MockLive }
    function Write-FixLog([string]$T) { $script:LogL.Add($T) }
    function Find-StickRoot { return $script:Stick }
    function Invoke-Logged([string]$Exe, [string[]]$ArgList) {
        $n = [System.IO.Path]::GetFileNameWithoutExtension($Exe)
        $script:Evt.Add($n + ' ' + ($ArgList -join ' '))
        return [int]$script:Codes[$n]
    }
    function Save-OldBcd($i, [string]$EspLetter, [string]$Rel = '') { $script:Evt.Add('oldbcd ' + $EspLetter + ':\' + $Rel); return @{ State = 'saved'; Why = '' } }
    function Backup-IanitorPartTable { param([int]$DiskNumber, [string]$OutDir, [string]$Reason)
        $script:Evt.Add('mbrbackup disk' + $DiskNumber + ' ' + $OutDir)
        if ($script:BackupOk) { return @{ Ok = $true; Folder = (Join-Path $OutDir 'f1'); Message = '' } } else { return @{ Ok = $false; Folder = ''; Message = 'disk busy' } } }
    function Add-PartitionAccessPath { param($DiskNumber, $PartitionNumber, [switch]$AssignDriveLetter, $ErrorAction) $script:Evt.Add('addletter ' + $DiskNumber + '/' + $PartitionNumber) }
    function Remove-PartitionAccessPath { param($DiskNumber, $PartitionNumber, $AccessPath, $ErrorAction) $script:Evt.Add('removeletter ' + $AccessPath) }
    function Get-Partition { param($DiskNumber, $PartitionNumber, $ErrorAction) return [pscustomobject]@{ DriveLetter = 'S' } }
    function Test-BfMoved { return $false }   # test-bootfix-bcdcopy.ps1 tests it
    function Reset-Case { $script:Evt.Clear(); $script:LogL.Clear(); $script:Codes = @{ bcdboot = 0; bootsect = 0 }; $script:BackupOk = $true }
    function New-Install([string]$Style, $Active, $Esp) { return [pscustomobject]@{ Letter = 'D:'; Name = 'Windows 10'; Version = '10'; Disk = 1; Style = $Style; SizeGb = 100; Esp = $Esp; Active = $Active } }
    $act = [pscustomobject]@{ DiskNumber = 1; PartitionNumber = 1; Size = 500MB; DriveLetter = 'E' }
    $actNoLetter = [pscustomobject]@{ DiskNumber = 1; PartitionNumber = 1; Size = 500MB; DriveLetter = '' }
    $esp = [pscustomobject]@{ DiskNumber = 2; PartitionNumber = 1; Size = 100MB; DriveLetter = 'F' }
    $bootsectExe = Join-Path $Sys 'bootsect.exe'
    $bcdbootExe = Join-Path $Sys 'bcdboot.exe'
    [System.IO.File]::WriteAllText($bcdbootExe, 'x')

    Write-Host '1. The plan'
    $p = Get-BfRebuildPlan (New-Install 'MBR' $act $null) 'BIOS'
    Check ($p.Ok -and $p.Mode -eq 'BIOS' -and $p.Flag -eq 'BIOS' -and $p.OldBcd -eq 'Boot\BCD' -and $p.Part -eq $act) 'BIOS + MBR + active partition: bcdboot /f BIOS on the active partition, old store Boot\BCD'
    $p = Get-BfRebuildPlan (New-Install 'GPT' $null $esp) 'BIOS'
    Check (-not $p.Ok -and $p.Why -like '*GPT*cannot start*') 'BIOS PC, GPT disk: refused, in words' $p.Why
    $p = Get-BfRebuildPlan (New-Install 'MBR' $null $null) 'BIOS'
    Check (-not $p.Ok -and $p.Why -like '*no active partition*') 'BIOS PC, MBR disk with no active partition: refused, in words' $p.Why
    $p = Get-BfRebuildPlan (New-Install 'GPT' $null $esp) 'UEFI'
    Check ($p.Ok -and $p.Flag -eq 'UEFI' -and $p.OldBcd -eq 'EFI\Microsoft\Boot\BCD' -and $p.Part -eq $esp) 'UEFI as before: /f UEFI on the EFI partition'
    Check (-not (Get-BfRebuildPlan (New-Install 'GPT' $null $null) 'UEFI').Ok) 'UEFI with no EFI partition: refused'
    Check (-not (Get-BfRebuildPlan (New-Install 'MBR' $act $null) 'unknown').Ok) 'start mode unknown: refused'
    # Windows PowerShell builds it: PowerShell 7's Add-Type writes no version text into the file
    [System.IO.File]::WriteAllText((Join-Path $tmp 'stub.cs'), '[assembly: System.Reflection.AssemblyTitle("LiberNT Boot File Creation Tool")] public class BfStub { }')
    & powershell.exe -NoProfile -Command "Add-Type -Path '$tmp\stub.cs' -OutputAssembly '$tmp\stub.dll'"
    Copy-Item -LiteralPath (Join-Path $tmp 'stub.dll') -Destination $bcdbootExe -Force
    $p = Get-BfRebuildPlan (New-Install 'GPT' $null $esp) 'UEFI'
    Check (-not $p.Ok -and $p.Why -like '*Windows bcdboot.exe*') "LiberNT's own bcdboot, which cannot write boot files: refused, in words" $p.Why
    [System.IO.File]::WriteAllText($bcdbootExe, 'x')
    Check ((Format-BootPartText (New-Install 'MBR' $act $null) 'BIOS') -eq 'Active partition: disk 1, partition 1 (500 MB), E:') 'the card line names the active partition' (Format-BootPartText (New-Install 'MBR' $act $null) 'BIOS')

    Write-Host '2. BIOS with bootsect in the PE'
    [System.IO.File]::WriteAllText($bootsectExe, 'x')
    Check ((Get-BfBootsect) -eq $bootsectExe) 'bootsect.exe found in System32'
    Reset-Case
    $inst = New-Install 'MBR' $act $null
    Check ((Get-BfRebuildMessage $inst 'BIOS') -like '*start code*first sector*saved first*') 'the confirm text names the MBR write and the backup'
    $ok = Invoke-Rebuild $inst
    Check ($ok -eq $true) 'rebuild reports success'
    $ev = @($script:Evt)
    Check ($ev.Count -eq 4) 'four steps: old BCD, first sector, bcdboot, bootsect' ($ev -join ' | ')
    Check ($ev[0] -eq 'oldbcd E:\Boot\BCD') 'step 1: the old BCD of the ACTIVE partition is saved first' $ev[0]
    Check ($ev[1] -like 'mbrbackup disk1 *partbackups') 'step 2: the first sector and table of the Windows disk are saved BEFORE any write' $ev[1]
    Check ($ev[2] -eq 'bcdboot D:\Windows /s E: /f BIOS') 'step 3: bcdboot D:\Windows /s <active> /f BIOS' $ev[2]
    Check ($ev[3] -eq 'bootsect /nt60 E: /mbr /force') 'step 4: bootsect /nt60 <active> /mbr /force, last' $ev[3]
    Check (@($script:LogL | Where-Object { $_ -like 'boot files and MBR start code rebuilt for D:*' }).Count -eq 1) 'the log says both parts were done'
    Check (-not ($ev | Where-Object { $_ -like 'addletter*' })) 'the active partition had a letter: none added'

    Write-Host '3. BIOS without bootsect (what a stock stick has)'
    Remove-Item -LiteralPath $bootsectExe -Force
    Check ((Get-BfBootsect) -eq '') 'no bootsect.exe'
    Reset-Case
    Check ((Get-BfRebuildMessage $inst 'BIOS') -like '*bootsect.exe is not on this stick*NOT rewritten*') 'the confirm text says the MBR start code is not rewritten'
    $ok = Invoke-Rebuild $inst
    $ev = @($script:Evt)
    Check ($ok -eq $true -and $ev.Count -eq 2 -and $ev[0] -eq 'oldbcd E:\Boot\BCD' -and $ev[1] -eq 'bcdboot D:\Windows /s E: /f BIOS') 'BCD part only: old BCD saved, bcdboot /f BIOS; no MBR backup, no bootsect' ($ev -join ' | ')
    Check (@($script:LogL | Where-Object { $_ -like '*MBR start code was NOT rewritten*' }).Count -eq 1) 'the log says the MBR start code was not rewritten'

    Write-Host '4. Safety branches'
    [System.IO.File]::WriteAllText($bootsectExe, 'x')
    Reset-Case; $script:BackupOk = $false
    $ok = Invoke-Rebuild $inst
    $ev = @($script:Evt)
    Check ($ok -eq $true -and -not ($ev | Where-Object { $_ -like 'bootsect*' }) -and ($ev | Where-Object { $_ -like 'bcdboot*' })) 'first sector not saved: the MBR is NOT written, the BCD part still goes on' ($ev -join ' | ')
    Check (@($script:LogL | Where-Object { $_ -like '*could not save the first sector*MBR start code is not written*' }).Count -eq 1) 'the log says why'
    Reset-Case; $script:Codes.bcdboot = 5
    $ok = Invoke-Rebuild $inst
    Check ($ok -eq $false -and -not (@($script:Evt) | Where-Object { $_ -like 'bootsect*' })) 'bcdboot failed: bootsect is never run' (@($script:Evt) -join ' | ')
    Reset-Case; $script:Codes.bootsect = 1
    $ok = Invoke-Rebuild $inst
    Check ($ok -eq $false -and @($script:LogL | Where-Object { $_ -like 'bootsect reported an error*' }).Count -eq 1) 'bootsect failed: reported, not called success'
    Reset-Case
    $ok = Invoke-Rebuild (New-Install 'GPT' $null $esp)
    Check ($ok -eq $false -and $script:Evt.Count -eq 0 -and @($script:LogL | Where-Object { $_ -like 'rebuild: *GPT*' }).Count -eq 1) 'BIOS PC with a GPT disk: nothing run, said why'
    Reset-Case; $script:Stick = Join-Path $tmp 'stick'
    $null = Save-BfMbr $inst
    Check (@($script:Evt | Where-Object { $_ -eq ('mbrbackup disk1 ' + (Join-Path $script:Stick 'ianitorpe\partbackups')) }).Count -eq 1) 'the first-sector backup goes to the stick when there is one'
    $script:Stick = $null
    Reset-Case; $DryRun = $true
    $ok = Save-BfMbr $inst
    Check ($ok -and $script:Evt.Count -eq 0 -and @($script:LogL | Where-Object { $_ -like '(dry run) would save*' }).Count -eq 1) 'dry run: logged, nothing saved'
    $DryRun = $false
    Reset-Case; $Firmware = 'BIOS'
    $ok = Invoke-Rebuild (New-Install 'MBR' $actNoLetter $null)
    $ev = @($script:Evt)
    Check ($ev[0] -eq 'addletter 1/1' -and $ev[1] -eq 'oldbcd S:\Boot\BCD' -and $ev[-1] -eq 'removeletter S:\') 'active partition without a letter: gets one for the run, loses it after'

    Write-Host '   UEFI path unchanged'
    Reset-Case; $Firmware = 'UEFI'
    $ok = Invoke-Rebuild (New-Install 'GPT' $null $esp)
    $ev = @($script:Evt)
    Check ($ok -eq $true -and $ev.Count -eq 2 -and $ev[0] -eq 'oldbcd F:\EFI\Microsoft\Boot\BCD' -and $ev[1] -eq 'bcdboot D:\Windows /s F: /f UEFI') 'UEFI: old store, then bcdboot /f UEFI on the EFI partition; no MBR step' ($ev -join ' | ')
    Check ((Get-BfRebuildMessage (New-Install 'GPT' $null $esp) 'UEFI') -like '*EFI partition (EFI partition*') 'UEFI confirm text as before'

    Write-Host '5. The build'
    $b = [System.IO.File]::ReadAllText((Join-Path $repo 'Build-Ianitor.ps1')) + [System.IO.File]::ReadAllText((Join-Path $repo 'IanitorPe.ps1')) + [System.IO.File]::ReadAllText((Join-Path $repo 'tools-manifest.json'))
    Check (-not ($b -match '(?i)bootsect')) 'no build file copies bootsect.exe: a stock stick does the BCD part and says so'
    $src = [System.IO.File]::ReadAllText($win)
    Check (-not ($src.Contains('cannot rebuild boot files on this PC'))) 'the old "cannot rebuild boot files on this PC" line is gone'

    Write-Host '6. No bcdboot.exe (2607A2 / LiberNT)'
    Remove-Item -LiteralPath $bcdbootExe -Force
    $pNoBcd = Get-BfRebuildPlan (New-Install 'GPT' $null $esp) 'UEFI'
    Check (-not $pNoBcd.Ok -and $pNoBcd.Why -like '*bcdboot.exe*') 'no bcdboot.exe: plan refused in plain words' $pNoBcd.Why
    Reset-Case; $Firmware = 'UEFI'
    $okNoBcd = Invoke-Rebuild (New-Install 'GPT' $null $esp)
    Check ($okNoBcd -eq $false -and $script:Evt.Count -eq 0) 'no bcdboot.exe: rebuild runs nothing' ($script:Evt -join ' | ')
    . ([scriptblock]::Create((Get-IanitorFunctionText -Path $win -Name 'Invoke-Logged')))
    $null = & cmd.exe /c exit 0
    $missCode = Invoke-Logged (Join-Path $Sys 'bcdboot.exe') @('D:\Windows', '/s', 'F:', '/f', 'UEFI')
    Check ($missCode -eq -1) 'Invoke-Logged missing exe returns -1 (never stale LASTEXITCODE 0)' ('got ' + $missCode)

    Write-Host '7. Outside live system (fail closed)'
    [System.IO.File]::WriteAllText($bcdbootExe, 'x')
    $script:MockLive = $false
    Reset-Case; $Firmware = 'UEFI'
    $okNotLive = Invoke-Rebuild (New-Install 'GPT' $null $esp)
    Check ($okNotLive -eq $false -and $script:Evt.Count -eq 0) 'outside live system: rebuild refuses and runs nothing' ($script:Evt -join ' | ')
    $script:MockLive = $true
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
Write-Host ('failures: ' + $script:fails)
exit $script:fails
