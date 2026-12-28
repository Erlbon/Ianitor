# test-libernt.ps1 - Ianitor on LiberNT amd64 (answers 2600B, 2601A, 2602B, 2603A, 2604A, 2607A2; Erlend 10 Dec 2026).
# No window, no real disk, no real chkdsk, nothing loaded into the registry:
#   1. 2607A2 the one live-system test (Test-IanitorWinLiveSystem): the MiniNT key OR "MININT" in SystemStartOptions,
#      fails closed; no second copy of the PE test is left in the repo
#   2. 2601A chkdsk repair: /f /x, and /f alone when chkdsk answers "Unknown argument: /x" (fake chkdsk .cmd files)
#   3. 2602B the verdict on LiberNT chkdsk's words, in the decided order; the warning line
#   4. 2600B the Storage stand-in (forced with IANITOR_STORAGE_STANDIN=1) on two image files, MBR with a logical
#      partition and GPT: Get-Disk, Get-Partition, Get-Volume, Get-PhysicalDisk, the not-found error, the writing
#      commands that change nothing and say so
#   5. 2603A the hive loader: key parsing, LiberNT reg.exe's answer recognised, the RegLoadKeyW path answers in words
#   6. 2604A Windows repair: the DISM steps are skipped with the reason when DISM has no /Image; the others are not
#   7. the power command: wpeutil where it exists, else shutdown.exe, else none
#   8. the live CD overlay (dev\New-IanitorLiberNtOverlay.ps1): the start entry and every listed file are there
#   9. LiberNT runtime parity checks (Task 4): Get-FgProbe SCSI->NVMe/ATA fallback, Get-MemoryStatus P/Invoke,
#      Get-IanitorLockedDrives manage-bde-absent path, ianitor-pwsh7.ps1 $PSHOME fallback, and VM smoke script parse/ASCII
#  10. the programs that ship on the stick are found on the CD's own drive too, and a real stick still wins
# Exit code = number of failures. Scratch only under the system temp folder, removed at the end. ASCII only.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$own = Join-Path $repo 'owntools'
$script:fails = 0
function Check([bool]$Ok, [string]$Name, [string]$Got = '') { if ($Ok) { Write-Host ('OK   ' + $Name) } else { Write-Host ('FAIL ' + $Name + '  ' + $Got); $script:fails++ } }
function Get-FunctionText([string]$File, [string]$Name) {
    # one function's source, cut out of a script with the parser (the script itself is not run)
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($File, [ref]$null, [ref]$null)
    $f = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $Name }, $true)
    if (-not $f) { throw ($Name + ' not found in ' + $File) }
    return $f.Extent.Text
}

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('ianitor-libernt-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
[void](New-Item -ItemType Directory -Path $tmp)
try {
    Write-Host '1. The live-system test (2607A2)'
    . (Join-Path $own 'IanitorLive.ps1')
    Check (Test-IanitorWinLiveSystem -HasMiniNt $true -StartOptions '') 'the MiniNT key alone: live'
    Check (Test-IanitorWinLiveSystem -HasMiniNt $false -StartOptions ' MININT RDRAMSIZE=64M KDWATCHDOG=0') 'LiberNT live CD start options (MININT first, no key): live'
    Check (Test-IanitorWinLiveSystem -HasMiniNt $false -StartOptions 'NOEXECUTE=OPTIN /MININT') '"/MININT" at the end: live'
    Check (-not (Test-IanitorWinLiveSystem -HasMiniNt $false -StartOptions ' NOEXECUTE=OPTIN  FVEBOOT=2621440')) 'an installed Windows: not live'
    Check (-not (Test-IanitorWinLiveSystem -HasMiniNt $false -StartOptions 'MININTX DEBUG')) 'MININTX is not MININT'
    Check (-not (Test-IanitorWinLiveSystem -HasMiniNt $false -StartOptions '')) 'no key and no options: not live (fails closed)'
    $so = ''; try { $so = [string](Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control' -Name 'SystemStartOptions' -ErrorAction Stop).SystemStartOptions } catch { }
    if ($so -match '(?i)(^|[\s/])MININT(\s|$)' -or (Test-Path -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT')) {
        Check (Test-IanitorWinLiveSystem) ('this system (a live system, start options "' + $so.Trim() + '"): live')   # WinPE or a LiberNT live CD
    } else { Check (-not (Test-IanitorWinLiveSystem)) 'this PC (a running Windows): not live' }
    $fwWant = @{ UEFI = 'UEFI'; Legacy = 'BIOS' }[[string]$env:firmware_type]
    if ($fwWant) { $fwGot = Get-IanitorFirmwareType; Check ($fwGot -eq $fwWant) 'the firmware type kernel32 gives is the one Windows says' $fwGot }
    $left = @(Get-ChildItem -LiteralPath $repo -Recurse -Include *.ps1 -File | Where-Object { $_.FullName -notmatch '\\tests\\' -and $_.Name -ne 'IanitorLive.ps1' } |
              Select-String -Pattern 'Control\\MiniNT|Test-IanitorWinIsPe' -List | ForEach-Object { $_.Path })
    Check ($left.Count -eq 0) 'no other copy of the PE test is left (one shared function)' ($left -join ', ')
    $wipe = [IO.File]::ReadAllText((Join-Path $repo 'footgun\IanitorWipe.ps1'))
    Check ($wipe -match 'function Test-FgIsPe[\s\S]{0,600}Test-IanitorWinLiveSystem') 'the wipe safety gate asks the shared function'
    $ds = [IO.File]::ReadAllText((Join-Path $own 'IanitorDiskShared.ps1'))
    Check ($ds -match "IanitorLive\.ps1") 'IanitorDiskShared.ps1 loads IanitorLive.ps1 (so the wipe worker, which loads only IanitorWipe.ps1, has it)'

    Write-Host '2. chkdsk repair: /f /x, then /f alone (2601A)'
    . (Join-Path $own 'IanitorChkdsk.ps1')
    $lnChk = Join-Path $tmp 'lnchk.cmd'
    # cmd's own string test, no find.exe (under Git Bash "find" is the Unix one: the pre-push hook)
    [IO.File]::WriteAllText($lnChk, ('@echo off' + "`r`n" + 'set "A=%*"' + "`r`n" + 'if not "%A:/x=%"=="%A%" (echo Unknown argument: /x& echo Usage: chkdsk.exe [drive:] [-F] [-V] [-R] [-C]& exit /b -1)' + "`r`n" +
        'echo ARGS %*' + "`r`n" + 'echo Deleted corrupt file record segment 1B.' + "`r`n" + 'echo No problems were found on the volume.' + "`r`n" + 'exit /b 0' + "`r`n"), (New-Object System.Text.ASCIIEncoding))
    $winChk = Join-Path $tmp 'winchk.cmd'
    [IO.File]::WriteAllText($winChk, ('@echo off' + "`r`n" + 'echo ARGS %*' + "`r`n" + 'echo Windows has made corrections to the file system.' + "`r`n" + 'exit /b 3' + "`r`n"), (New-Object System.Text.ASCIIEncoding))
    $r = Start-IanitorChkdsk -Letter 'T' -Repair -LogDir $tmp -Exe $lnChk
    [void]$r.Proc.WaitForExit(30000)
    $t = Read-IanitorChkdskText $r.Log
    Check ($t -match 'does not know /x' -and $t -match '(?m)^ARGS T: /f\s*$' -and $t -notmatch 'Unknown argument') 'LiberNT-like chkdsk: run again with /f only, one line says so, the refusal is replaced' $t
    Check ($r.Proc.ExitCode -eq 0) 'the exit code is the second run''s' ([string]$r.Proc.ExitCode)
    $r = Start-IanitorChkdsk -Letter 'T' -Repair -LogDir $tmp -Exe $winChk
    [void]$r.Proc.WaitForExit(30000)
    $t = Read-IanitorChkdskText $r.Log
    Check ($t -match 'ARGS T: /f /x' -and $t -notmatch 'does not know') 'Windows-like chkdsk: /f /x, run once, nothing added' $t
    Check ($r.Proc.ExitCode -eq 3) 'Windows-like chkdsk: its own exit code is kept' ([string]$r.Proc.ExitCode)
    $r = Start-IanitorChkdsk -Letter 'T' -LogDir $tmp -Exe $winChk
    [void]$r.Proc.WaitForExit(30000)
    Check ((Read-IanitorChkdskText $r.Log) -match '(?m)^ARGS T:\s*$') 'a read-only check: chkdsk T: with no switch, as before'

    Write-Host '3. The verdict on LiberNT chkdsk''s words (2602B)'
    $ro = [pscustomobject]@{ Letter = 'T'; Repair = $false; Stopped = $false }
    $fx = [pscustomobject]@{ Letter = 'T'; Repair = $true; Stopped = $false }
    $v = Get-IanitorChkdskVerdict $ro ("File record segment 1B is corrupt.`r`nProblems were found on the volume.") 0
    Check ($v.Result -eq 'found' -and $v.Kind -eq 'bad') 'read-only, "Problems were found on the volume." (exit 0): errors found' $v.Result
    $v = Get-IanitorChkdskVerdict $fx ("Deleted corrupt file record segment 1B.`r`nFreed clusters 0x326 to 0x32f`r`nNo problems were found on the volume.") 0
    Check ($v.Result -eq 'fixed' -and $v.Fixed -eq 1) 'repair that deleted a record and ends "No problems were found": fixed, not clean' ($v.Result + ' ' + $v.Fixed)
    $v = Get-IanitorChkdskVerdict $fx ("Corrected 1 bits in the MFT bitmap`r`nDeleted the index entry`r`nNo problems were found on the volume.") 0
    Check ($v.Result -eq 'fixed' -and $v.Fixed -eq 2) 'repair "Corrected ..." + "Deleted ...": fixed, two counted' ($v.Result + ' ' + $v.Fixed)
    $v = Get-IanitorChkdskVerdict $fx ("Corrected 1 bits in the MFT bitmap`r`nProblems were found on the volume.") 0
    Check ($v.Result -eq 'left') 'repair that still ends "Problems were found": errors left' $v.Result
    Check ((Get-IanitorChkdskVerdict $ro 'No problems were found on the volume.' 0).Result -eq 'clean') 'read-only "No problems were found on the volume.": clean'
    Check ((Get-IanitorChkdskVerdict $ro 'The volume could not be checked (status 0xc000014f)' -1).Result -eq 'unknown') 'a zeroed boot sector (exit -1): unknown, as before'
    Check ((Get-IanitorChkdskVerdict $ro 'Windows has scanned the file system and found no problems.' 0).Result -eq 'clean') 'Windows'' own phrase still matches first'
    Check ((Get-IanitorChkdskDeleteWarning) -eq 'This disk checker deletes a damaged file instead of repairing it. This cannot be undone. First copy the files you need to another disk.') 'the warning line is card 2602''s'
    $script:IanitorChkdskDeletes = $null
    Check ((Test-IanitorChkdskDeletesFiles -Exe $winChk) -eq $false) 'a chkdsk without the Chkdskx banner: no warning'
    $banner = Join-Path $tmp 'banner.cmd'
    [IO.File]::WriteAllText($banner, ('@echo off' + "`r`n" + 'echo Chkdskx v1.0.1 by Mark Russinovich, ReactOS adaptation' + "`r`n"), (New-Object System.Text.ASCIIEncoding))
    $script:IanitorChkdskDeletes = $null
    Check ((Test-IanitorChkdskDeletesFiles -Exe $banner) -eq $true) 'the Chkdskx banner: the warning is shown'
    $dg = [IO.File]::ReadAllText((Join-Path $own 'IanitorDisks.ps1')); $bf = [IO.File]::ReadAllText((Join-Path $own 'ianitor-bootfix.ps1'))
    Check ($dg.Contains('Get-IanitorChkdskDeleteWarning') -and $bf.Contains('Get-IanitorChkdskDeleteWarning')) 'Disk Generalmajor and Boot repair show the warning before a repair'

    Write-Host '4. The Storage stand-in (2600B)'
    $sec = 512
    $mbr = New-Object byte[] (8MB)
    $mbr[440] = 0x78; $mbr[441] = 0x56; $mbr[442] = 0x34; $mbr[443] = 0x12
    function Set-Entry([byte[]]$B, [int]$At, [int]$Type, [uint32]$Lba, [uint32]$Count, [bool]$Active = $false) {
        if ($Active) { $B[$At] = 0x80 }
        $B[$At + 4] = [byte]$Type
        [Array]::Copy([BitConverter]::GetBytes($Lba), 0, $B, $At + 8, 4); [Array]::Copy([BitConverter]::GetBytes($Count), 0, $B, $At + 12, 4)
    }
    Set-Entry $mbr 446 0x07 2048 2048 $true
    Set-Entry $mbr 462 0x05 4096 8192
    $mbr[510] = 0x55; $mbr[511] = 0xAA
    $ebr = 4096 * $sec
    Set-Entry $mbr ($ebr + 446) 0x0B 2048 1024
    $mbr[$ebr + 510] = 0x55; $mbr[$ebr + 511] = 0xAA
    $mbrImg = Join-Path $tmp 'mbr.img'; [IO.File]::WriteAllBytes($mbrImg, $mbr)
    $gpt = New-Object byte[] (8MB)
    Set-Entry $gpt 446 0xEE 1 16383
    $gpt[510] = 0x55; $gpt[511] = 0xAA
    [Array]::Copy([Text.Encoding]::ASCII.GetBytes('EFI PART'), 0, $gpt, 512, 8)
    $dguid = [Guid]'11111111-2222-3333-4444-555555555555'
    [Array]::Copy($dguid.ToByteArray(), 0, $gpt, 512 + 56, 16)
    [Array]::Copy([BitConverter]::GetBytes([uint64]2), 0, $gpt, 512 + 72, 8)
    [Array]::Copy([BitConverter]::GetBytes([uint32]128), 0, $gpt, 512 + 80, 4)
    [Array]::Copy([BitConverter]::GetBytes([uint32]128), 0, $gpt, 512 + 84, 4)
    $e0 = 1024
    [Array]::Copy(([Guid]'c12a7328-f81f-11d2-ba4b-00a0c93ec93b').ToByteArray(), 0, $gpt, $e0, 16)
    [Array]::Copy(([Guid]::NewGuid()).ToByteArray(), 0, $gpt, $e0 + 16, 16)
    [Array]::Copy([BitConverter]::GetBytes([uint64]2048), 0, $gpt, $e0 + 32, 8); [Array]::Copy([BitConverter]::GetBytes([uint64]4095), 0, $gpt, $e0 + 40, 8)
    $e1 = 1024 + 128
    [Array]::Copy(([Guid]'ebd0a0a2-b9e5-4433-87c0-68b6b72699c7').ToByteArray(), 0, $gpt, $e1, 16)
    [Array]::Copy(([Guid]::NewGuid()).ToByteArray(), 0, $gpt, $e1 + 16, 16)
    [Array]::Copy([BitConverter]::GetBytes([uint64]4096), 0, $gpt, $e1 + 32, 8); [Array]::Copy([BitConverter]::GetBytes([uint64]8191), 0, $gpt, $e1 + 40, 8)
    $gptImg = Join-Path $tmp 'gpt.img'; [IO.File]::WriteAllBytes($gptImg, $gpt)
    $mbrHash = (Get-FileHash -LiteralPath $mbrImg).Hash; $gptHash = (Get-FileHash -LiteralPath $gptImg).Hash

    $env:IANITOR_STORAGE_STANDIN = '1'; $env:IANITOR_STORAGE_STANDIN_DISKS = ($mbrImg + ';' + $gptImg)
    . (Join-Path $own 'IanitorStorageStandIn.ps1')
    Check (Test-IanitorStorageStandIn) 'forced: Get-Disk is the stand-in'
    $d = @(Get-Disk)
    Check ($d.Count -eq 2 -and $d[0].Number -eq 0 -and $d[1].Number -eq 1) 'two disks, numbered 0 and 1' ([string]$d.Count)
    Check ($d[0].PartitionStyle -eq 'MBR' -and $d[0].Signature -eq 0x12345678 -and $d[0].Size -eq 8MB -and $d[0].IanitorStandIn) 'disk 0: MBR, its signature, its size' ($d[0].PartitionStyle + ' ' + $d[0].Signature + ' ' + $d[0].Size)
    Check ($d[1].PartitionStyle -eq 'GPT' -and $d[1].Guid -eq '{11111111-2222-3333-4444-555555555555}' -and $d[1].HealthStatus -eq 'Unknown') 'disk 1: GPT, its disk GUID, health not guessed' ($d[1].PartitionStyle + ' ' + $d[1].Guid)
    $p0 = @(Get-Partition -DiskNumber 0)
    Check ($p0.Count -eq 3) 'disk 0: two primary entries and one logical partition' ([string]$p0.Count)
    Check ($p0[0].Type -eq 'IFS' -and $p0[0].IsActive -and $p0[0].Offset -eq 2048 * $sec -and $p0[0].Size -eq 2048 * $sec -and $p0[0].MbrType -eq 7) 'partition 1: NTFS type, active, offset and size' ($p0[0].Type + ' ' + $p0[0].Offset)
    Check ($p0[1].Type -eq 'Extended' -and $p0[2].Type -eq 'Logical' -and $p0[2].Offset -eq (4096 + 2048) * $sec -and $p0[2].Size -eq 1024 * $sec) 'the extended partition and the logical one inside it' ($p0[2].Type + ' ' + $p0[2].Offset)
    $p = Get-Partition -DiskNumber 1 -PartitionNumber 2
    Check ($p.Type -eq 'Basic' -and $p.GptType -eq '{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}' -and $p.Offset -eq 4096 * $sec -and $p.Size -eq 4096 * $sec) 'disk 1 partition 2: basic data, offset and size' ($p.Type + ' ' + $p.Offset + ' ' + $p.Size)
    Check ((Get-Partition -DiskNumber 1 -PartitionNumber 1).Type -eq 'System') 'disk 1 partition 1: the EFI system partition'
    Check (@(Get-Disk | Get-Partition).Count -eq 5) 'Get-Disk | Get-Partition: every partition of both disks'
    Check (@(Get-Disk -Number 1 | Get-Partition).Count -eq 2) 'Get-Disk -Number 1 | Get-Partition: that disk only'
    $err = ''; try { [void](Get-Disk -Number 9 -ErrorAction Stop) } catch { $err = $_.Exception.Message }
    Check ($err -match 'No MSFT_Disk objects found') 'a missing disk with -ErrorAction Stop: the not-found error' $err
    Check (@(Get-Partition -DriveLetter Q -ErrorAction SilentlyContinue).Count -eq 0) 'a letter that is not there, SilentlyContinue: nothing'
    Check (@(Get-Partition -DiskNumber 0 | Get-Volume).Count -eq 0) 'partitions without a letter | Get-Volume: nothing, no error'
    $sysL = ([string]$env:SystemDrive).Substring(0, 1)
    $vol = Get-Volume -DriveLetter $sysL
    Check ($vol -and [string]$vol.DriveLetter -eq $sysL -and $vol.Size -gt 0 -and $vol.FileSystem) 'Get-Volume -DriveLetter: the system drive, with size and file system' ([string]$vol.FileSystem)
    Check (@(Get-PhysicalDisk).Count -eq 2 -and (Get-PhysicalDisk)[0].DeviceId -eq '0' -and (Get-PhysicalDisk)[0].MediaType -eq 'Unspecified') 'Get-PhysicalDisk: one per disk, media type not guessed'
    foreach ($w in @('Remove-Partition', 'Resize-Partition', 'Set-Partition')) {
        $err = ''; try { & $w -DiskNumber 0 -IsOffline $false -Confirm:$false } catch { $err = $_.Exception.Message }
        Check ($err -eq ('There is no ' + $w + ' command on this system (it has no Windows Storage module), so nothing was changed.')) ($w + ': changes nothing and says so') $err
    }
    $err = ''; try { Set-Disk -Number 0 -IsOffline $true } catch { $err = $_.Exception.Message }
    Check ($err -match 'did not take disk 0 offline') 'Set-Disk: an image file cannot go offline, and it says so' $err
    # Set-Disk against a pretend LiberNT: what it asks of the volume and the disk, in which order
    $sd = & {
        function Open-IssDevice([string]$Path, [switch]$Write) { return @{ H = $Path; S = $null } }
        function Close-IssDevice($Dev) { $script:SdCalls += ('close ' + $Dev.H) }
        function Invoke-IssIoctl($Dev, [uint32]$Code, [int]$OutSize, [byte[]]$InBytes = @()) {
            $script:SdCalls += ('{0:X} {1}' -f $Code, $Dev.H)
            if ($Code -eq 0x90018 -and $script:SdBusy) { return $null }
            if ($Code -eq 0x7C0F4) { $script:SdSet = $InBytes; $script:SdOff = [bool]($InBytes[8] -band 1) }
            return , (New-Object byte[] $OutSize)
        }
        function Get-IssState([switch]$Fresh) {
            return @{ Disks = @([pscustomobject]@{ Number = 0; IsBoot = $script:SdBoot })
                Parts = @([pscustomobject]@{ DiskNumber = 0; DriveLetter = $(if ($script:SdOff) { [char]0 } else { [char]'T' }) }) }
        }
        foreach ($case in 'offline', 'busy', 'boot', 'online') {
            $script:SdCalls = @(); $script:SdSet = $null; $script:SdBusy = ($case -eq 'busy'); $script:SdBoot = ($case -eq 'boot'); $script:SdOff = ($case -eq 'online')
            $e = ''; try { Set-Disk -Number 0 -IsOffline ($case -ne 'online') } catch { $e = $_.Exception.Message }
            [pscustomobject]@{ Error = $e; Codes = (@($script:SdCalls | Where-Object { $_ -notlike 'close*' } | ForEach-Object { ($_ -split ' ')[0] }) -join ','); Set = $script:SdSet }
        }
    }
    Check (-not $sd[0].Error -and $sd[0].Codes -eq '90018,90020,7C0F4') 'Set-Disk offline: the volume is locked and closed before the disk goes offline' ($sd[0].Codes + ' ' + $sd[0].Error)
    Check ($sd[0].Set.Length -eq 40 -and $sd[0].Set[0] -eq 40 -and $sd[0].Set[4] -eq 0 -and $sd[0].Set[8] -eq 1 -and $sd[0].Set[16] -eq 1) 'Set-Disk offline: SET_DISK_ATTRIBUTES, not kept after a restart' ([string]$sd[0].Set)
    Check ($sd[1].Error -match 'T: is in use' -and -not $sd[1].Set) 'Set-Disk offline: a volume in use stops it, the disk stays online' $sd[1].Error
    Check ($sd[2].Error -match 'running from disk 0' -and -not $sd[2].Codes) 'Set-Disk offline: never the disk the system runs from' $sd[2].Error
    Check (-not $sd[3].Error -and $sd[3].Codes -eq '70140,70050,7C0F4' -and $sd[3].Set[8] -eq 0 -and $sd[3].Set[16] -eq 1) 'Set-Disk online: the partition table is read again first' ($sd[3].Codes + ' ' + $sd[3].Error)
    Check ($d[1].LargestFreeExtent -eq 3MB) 'Get-Disk: the largest free space, without the end a GPT disk keeps' ([string]$d[1].LargestFreeExtent)
    # Viper's "Make it usable" against a pretend LiberNT: a new table, one partition, a format
    $mu = & {
        function Open-IssDevice([string]$Path, [switch]$Write) { return @{ H = $Path; S = $null } }
        function Close-IssDevice($Dev) { }
        function Start-Sleep { }
        function Invoke-IssIoctl($Dev, [uint32]$Code, [int]$OutSize, [byte[]]$InBytes = @()) {
            if ($Code -eq 0x90018 -and $script:MuCase -eq 'busy') { return $null }
            if ($Code -eq 0x7C058) { $script:MuCreate = $InBytes; $script:MuStyle = $(if ($InBytes[0] -eq 1) { 'GPT' } else { 'MBR' }) }
            return , (New-Object byte[] $OutSize)
        }
        function Invoke-IssDiskpart([string[]]$Lines) {
            $script:MuLines += ($Lines -join '; ')
            if ($Lines[1] -like 'create*' -and $script:MuCase -ne 'nopart') { $script:MuPart = $true }
            if ($Lines[1] -like 'format*' -and $script:MuCase -ne 'nofmt') { $script:MuBoot = 9 }
        }
        function Read-IssBytes { return , [byte[]]@($script:MuBoot) }
        function Get-Volume { [pscustomobject]@{ FileSystem = 'NTFS' } }
        function Get-IssState([switch]$Fresh) {
            $parts = @([pscustomobject]@{ DiskNumber = 1; Offset = 1MB; DriveLetter = [char]'S'; IsBoot = $false })
            if ($script:MuPart) { $parts += [pscustomobject]@{ DiskNumber = 1; Offset = 9MB; DriveLetter = [char]'T'; IsBoot = $false } }
            return @{ Disks = @([pscustomobject]@{ Number = 1; Path = 'disk1'; PartitionStyle = $script:MuStyle; LargestFreeExtent = 254MB }); Parts = $parts }
        }
        foreach ($case in 'good', 'table', 'nopart', 'busy', 'nofmt') {
            $script:MuCase = $case; $script:MuCreate = $null; $script:MuLines = @(); $script:MuPart = $false; $script:MuBoot = 1; $script:MuStyle = $(if ($case -eq 'table') { 'MBR' } else { 'RAW' })
            $e = ''; try { Initialize-Disk -Number 1 -PartitionStyle GPT; $np = New-Partition -DiskNumber 1 -UseMaximumSize -AssignDriveLetter; [void](Format-Volume -Partition $np -FileSystem NTFS -Confirm:$false) } catch { $e = $_.Exception.Message }
            [pscustomobject]@{ Error = $e; Create = $script:MuCreate; Lines = ($script:MuLines -join ' | ') }
        }
    }
    Check (-not $mu[0].Error -and $mu[0].Lines -eq 'select disk 1; create partition primary size=254 | select volume T; format fs=NTFS quick') 'make it usable: one partition in the largest free space, and that one is formatted' ($mu[0].Lines + ' ' + $mu[0].Error)
    Check ($mu[0].Create.Length -eq 24 -and $mu[0].Create[0] -eq 1 -and $mu[0].Create[20] -eq 128) 'make it usable: a GPT table for 128 partitions' ([string]$mu[0].Create)
    Check ($mu[1].Error -match 'already has a partition table' -and -not $mu[1].Create) 'Initialize-Disk: a disk with a table keeps it' $mu[1].Error
    Check ($mu[2].Error -match 'could not make a partition' -and $mu[2].Lines -notmatch 'format') 'New-Partition: no new partition is an error, nothing is formatted' $mu[2].Error
    Check ($mu[3].Error -match 'T: is in use' -and $mu[3].Lines -notmatch 'format') 'Format-Volume: a volume in use is not formatted' $mu[3].Error
    Check ($mu[4].Error -match 'could not be formatted') 'Format-Volume: an unchanged first sector is an error' $mu[4].Error
    $state = & {
        function Invoke-IssIoctl($Dev, [uint32]$Code) { if ($Code -eq 0x700F0) { $b = New-Object byte[] 16; $b[8] = 3; return , $b }; return $null }
        (Get-IssState -Fresh).Disks[0]
    }
    Check ($state.IsOffline -and $state.IsReadOnly -and $state.OperationalStatus -eq 'Offline') 'Get-Disk: offline and read-only as the disk itself says' ($state.OperationalStatus)
    $script:IssCache = $null
    Check ((Get-FileHash -LiteralPath $mbrImg).Hash -eq $mbrHash -and (Get-FileHash -LiteralPath $gptImg).Hash -eq $gptHash) 'the image files are unchanged (read only)'
    # the bus: what the disk says itself comes before WMI, which says SCSI for an NVMe disk on LiberNT
    $scsi = [pscustomobject]@{ InterfaceType = 'SCSI' }
    $bus = & {
        function Invoke-IssIoctl { $b = New-Object byte[] 1024; $b[28] = $script:BusByte; return , $b }
        foreach ($v in 17, 0) { $script:BusByte = $v; Get-IssBus $null $scsi }
    }
    Check (($bus -join ',') -eq 'NVMe,SCSI') 'the bus: the disk''s own answer, WMI''s only when the disk does not know' ($bus -join ',')
    # the stick LiberNT started from: a third disk, the same as disk 1 but with the CD's label; a fourth with another CD's
    foreach ($nm in 'LiberNT', 'UBUNTU') {
        $cd = [byte[]]$gpt.Clone()
        [Array]::Copy([Text.Encoding]::ASCII.GetBytes('CD001'), 0, $cd, 32769, 5)
        [Array]::Copy([Text.Encoding]::ASCII.GetBytes($nm.PadRight(32)), 0, $cd, 32808, 32)
        [IO.File]::WriteAllBytes((Join-Path $tmp ($nm + '.img')), $cd)
    }
    $env:IANITOR_STORAGE_STANDIN_DISKS = (($mbrImg, $gptImg, (Join-Path $tmp 'LiberNT.img'), (Join-Path $tmp 'UBUNTU.img')) -join ';')
    $script:IssCache = $null
    . (Join-Path $own 'IanitorDiskShared.ps1')
    $f = Get-IanitorStickDisks -StickLetters @() -PeSourceLetter ''
    Check ((@($f.Stick.Keys) -join ',') -eq '2') 'only the disk with the LiberNT start CD on it is the IanitorPE stick' (@($f.Stick.Keys) -join ',')
    $ref = & { . (Join-Path $repo 'footgun\IanitorWipe.ps1'); function Test-FgIsPe { $true }; @(Get-FgDisks -NoProbe -NoHive) | ForEach-Object { [string]$_.Number + '=' + (@($_.Refuse) -join ' ') } }
    Check (($ref -join '|') -match '2=This is the IanitorPE stick\.' -and ($ref -join '|') -notmatch '[013]=This is') 'Viper refuses that disk, and not the others' ($ref -join '|')
    foreach ($n in @('Get-Disk', 'Get-Partition', 'Get-Volume', 'Get-PhysicalDisk', 'Update-HostStorageCache', 'Format-Volume', 'Initialize-Disk', 'New-Partition', 'Set-Disk', 'Remove-Partition',
                     'Resize-Partition', 'Set-Partition', 'Add-PartitionAccessPath', 'Remove-PartitionAccessPath', 'Get-PartitionSupportedSize', 'Mount-DiskImage', 'Dismount-DiskImage',
                     'Get-DiskImage', 'Get-StorageReliabilityCounter')) { Remove-Item -LiteralPath ('Function:\' + $n) -ErrorAction SilentlyContinue }
    $env:IANITOR_STORAGE_STANDIN = ''; $env:IANITOR_STORAGE_STANDIN_DISKS = ''
    $cm = [IO.File]::ReadAllText((Join-Path $own 'IanitorCommon.ps1'))
    Check ($cm.Contains('IanitorStorageStandIn.ps1') -and $ds.Contains('IanitorStorageStandIn.ps1') -and ([IO.File]::ReadAllText((Join-Path $repo 'Build-Ianitor.ps1'))).Contains("'IanitorStorageStandIn.ps1'")) 'loaded by IanitorCommon and IanitorDiskShared, copied by the build'

    Write-Host '5. The hive loader (2603A)'
    . (Join-Path $own 'IanitorRegLoad.ps1')
    $k = Split-IrlKey 'HKLM\IanitorSD'
    Check ($k -and $k.Sub -eq 'IanitorSD' -and $k.Root -eq [IntPtr]([int]-2147483646)) 'HKLM\<name>: HKEY_LOCAL_MACHINE and the name'
    Check ((Split-IrlKey 'HKU\Temp').Root -eq [IntPtr]([int]-2147483645)) 'HKU\<name>: HKEY_USERS'
    Check ($null -eq (Split-IrlKey 'HKCU\X')) 'any other root: refused'
    Check (Test-IrlNoSuchCommand 'reg: Invalid option [load]. Type "REG /?" for help.') 'LiberNT reg.exe''s answer is recognised (load)'
    Check (Test-IrlNoSuchCommand 'reg: Invalid option [unload]. Type "REG /?" for help.') '... and (unload)'
    Check (-not (Test-IrlNoSuchCommand 'ERROR: The process cannot access the file because it is being used by another process.')) 'a real reg load error is not taken for a missing command'
    foreach ($way in @('', '1')) {
        $env:IANITOR_REGLOAD_API = $way
        $wn = $(if ($way) { 'RegLoadKeyW' } else { 'reg.exe' })
        $r = Invoke-IanitorRegLoad -Key 'HKLM\IanitorLnTest' -File (Join-Path $tmp 'no-such-hive')
        Check (-not $r.Ok -and $r.Text -like 'The registry file is not there: *') ('a missing hive file: refused before ' + $wn + ' (which would make a new, empty hive)') $r.Text
        Check (-not (Test-Path 'HKLM:\IanitorLnTest') -and -not (Test-Path (Join-Path $tmp 'no-such-hive'))) 'nothing was loaded, and no file was made'
        # Windows' own SAM file: there, in use, and closed to a normal account
        $r = Invoke-IanitorRegLoad -Key 'HKLM\IanitorLnTest' -File (Join-Path $env:SystemRoot 'System32\config\SAM')
        Check (-not $r.Ok -and $r.Text -notlike 'The registry file is not there: *') ('a hive file this account may not see: not called missing (' + $wn + ')') $r.Text
    }
    $r = Invoke-IanitorRegUnload -Key 'HKLM\IanitorLnTest'
    Check (-not $r.Ok -and $r.Way -eq 'api' -and $r.Text -eq 'HKLM\IanitorLnTest is not loaded.') 'a key that is not loaded: not unloaded, says so in plain words' $r.Text
    $env:IANITOR_REGLOAD_API = ''
    Check ($cm -match 'function Mount-IanitorHive[\s\S]{0,700}Invoke-IanitorRegLoad' -and $cm -match 'function Dismount-IanitorHive[\s\S]{0,900}Invoke-IanitorRegUnload') 'Mount-/Dismount-IanitorHive use it (Startup doctor, App Transfer, Key finder, Peroxide, Windows repair)'
    Check ($ds -match 'function Read-IanitorWinComputerName[\s\S]{0,900}Invoke-IanitorRegLoad' -and $wipe -match 'function Read-FgComputerName[\s\S]{0,900}Invoke-IanitorRegLoad') 'the two computer-name readers use it'

    Write-Host '6. Windows repair without DISM servicing (2604A)'
    $wr = Join-Path $own 'ianitor-winrepair.ps1'
    $WrDismKinds = @('quick', 'scan', 'restore', 'revert')
    $WrNoDismText = "this system's DISM cannot do this (it has no /Image servicing)"
    $TestTool = $null; $Sys = Join-Path $tmp 'nosys'; [void](New-Item -ItemType Directory -Path $Sys)
    . ([scriptblock]::Create((Get-FunctionText $wr 'Test-WrDismCanService')))
    . ([scriptblock]::Create((Get-FunctionText $wr 'Test-WrStepSkip')))
    $script:WrTarget = @{ Root = $tmp + '\'; Letter = 'T' }; $script:WrMode = 'single:scan'; $script:WrVerdict = 'same'
    $script:WrDismOk = $null
    Check (-not (Test-WrDismCanService)) 'no dism.exe at all: the DISM steps cannot run'
    $script:WrDismOk = $null; $env:IANITOR_DISM_NO_IMAGE = '1'
    foreach ($kd in $WrDismKinds) { Check ((Test-WrStepSkip @{ Kind = $kd }) -eq ("Not run: this system's DISM cannot do this (it has no /Image servicing).")) ('DISM step ' + $kd + ': not run, with the reason') }
    Check ($null -eq (Test-WrStepSkip @{ Kind = 'disk' })) 'the disk check still runs'
    $env:IANITOR_DISM_NO_IMAGE = ''
    $wrText = [IO.File]::ReadAllText($wr)
    Check ($wrText -match 'function Set-WrButtons[\s\S]{0,500}Test-WrDismCanService' -and $wrText.Contains('WrNoDismLabel')) 'the buttons stay, greyed, with the reason beside them'

    Write-Host '7. The power command (no wpeutil assumption)'
    $Sys = Join-Path $tmp 'sys1'; [void](New-Item -ItemType Directory -Path $Sys)
    . ([scriptblock]::Create((Get-FunctionText (Join-Path $repo 'pe\panel\ianitor-menu.ps1') 'Get-PowerCommand')))
    Check ($null -eq (Get-PowerCommand 'restart' $Sys)) 'neither tool: none (the menu says to use the power button)'
    [IO.File]::WriteAllText((Join-Path $Sys 'shutdown.exe'), '')
    Check (((Get-PowerCommand 'restart' $Sys) -join ' ') -eq ((Join-Path $Sys 'shutdown.exe') + ' /r /t 0')) 'shutdown.exe only (LiberNT): shutdown /r /t 0'
    Check (((Get-PowerCommand 'shutdown' $Sys) -join ' ') -eq ((Join-Path $Sys 'shutdown.exe') + ' /s /t 0')) '... and /s for shutdown'
    [IO.File]::WriteAllText((Join-Path $Sys 'wpeutil.exe'), '')
    Check (((Get-PowerCommand 'restart' $Sys) -join ' ') -eq ((Join-Path $Sys 'wpeutil.exe') + ' reboot')) 'WinPE (wpeutil there): wpeutil reboot, as before'
    $cmdText = [IO.File]::ReadAllText((Join-Path $repo 'pe\panel\ianitor-menu.cmd'))
    Check ($cmdText -match 'wpeutil\.exe" \(wpeutil reboot\) else \(shutdown /r /t 0\)') 'the text menu: wpeutil where it exists, else shutdown'

    Write-Host '8. The live CD overlay'
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $fake = Join-Path $tmp 'pwshfake'; [void](New-Item -ItemType Directory -Path $fake)
    [IO.File]::WriteAllText((Join-Path $fake 'pwsh.exe'), 'x'); [IO.File]::WriteAllText((Join-Path $tmp 'icu.msi'), 'x')
    [IO.Compression.ZipFile]::CreateFromDirectory($fake, (Join-Path $tmp 'pwsh.zip'))
    $ov = Join-Path $tmp 'overlay'
    [void](& (Join-Path $repo 'dev\New-IanitorLiberNtOverlay.ps1') -PwshZip (Join-Path $tmp 'pwsh.zip') -IcuMsi (Join-Path $tmp 'icu.msi') -Out $ov)
    $lst = @([IO.File]::ReadAllLines((Join-Path $ov 'livecd-files.lst')))
    $need = 'Ianitor/libernt-start.vbs', 'Ianitor/libernt-start.cmd', 'Ianitor/libernt-progress.ps1', 'reactos/ianitor-rodashell.flag', 'Ianitor/pwsh/pwsh.exe', 'Ianitor/icu/icu.msi', 'Ianitor/LICENSE', 'reactos/system32/ianitor-menu.ps1', 'reactos/Web/Ianitor/IanitorLive.ps1'
    $miss = @($need | Where-Object { $lst -notcontains ($_ + '=root/' + $_) })
    Check ($miss.Count -eq 0) 'the list has the start script, PowerShell, ICU, the panel and the own tools' ($miss -join ', ')
    $gone = @($lst | Where-Object { -not (Test-Path -LiteralPath (Join-Path $ov ($_ -split '=', 2)[1])) })
    Check ($gone.Count -eq 0) 'every listed source exists, relative to the list' ($gone -join ', ')
    $inf = [IO.File]::ReadAllText((Join-Path $ov 'livecd-run.inf'))
    Check ($inf.Contains('HKCU,"SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon","Shell",0x00020000,"%SystemRoot%\system32\wscript.exe //B //NoLogo %SystemDrive%\Ianitor\libernt-start.vbs"') -and -not $inf.Contains('CurrentVersion\Run"')) 'Ianitor''s start is the shell, not a Run entry behind Explorer'
    # Explorer takes over when Roda ends. LiberNT's winlogon does not do that after exit code 1, so the panel does
    foreach ($fn in 'Get-ShellFallback', 'Sync-ShellFallback') { . ([scriptblock]::Create((Get-FunctionText (Join-Path $repo 'pe\panel\IanitorShellHost.ps1') $fn))) }
    $script:fbShell = $false; $script:fbStarted = 0
    function Test-ShellWindow { return $script:fbShell }
    function Write-MenuLog { }
    function Start-Process { $script:fbStarted++ }
    $oldDrive = $env:SystemDrive; $oldRoot = $env:SystemRoot
    $Sys = $tmp
    try {
        $env:SystemDrive = Join-Path $ov 'root'; $env:SystemRoot = Join-Path $ov 'root\reactos'
        foreach ($t in @(
                @('exit code 1, just now: it may be a sign-out', 1, 0, $false, 0), @('exit code 1', 1, 6, $false, 1), @('another exit code: first winlogon''s turn', 0, 0, $false, 0),
                @('another exit code and no shell after 20 s', 0, 21, $false, 1), @('a shell is there', 1, 6, $true, 0))) {
            $Ui = @{ ShellGone = [DateTime]::Now.AddSeconds(-$t[2]); ShellGoneCode = $t[1] }
            $script:fbShell = $t[3]; $script:fbStarted = 0
            Sync-ShellFallback; Sync-ShellFallback
            Check ($script:fbStarted -eq $t[4]) ('Roda ended, ' + $t[0] + ': Explorer started ' + $t[4] + ' times') $script:fbStarted
        }
        Remove-Item -LiteralPath (Join-Path $env:SystemRoot 'ianitor-rodashell.flag')
        $Ui = @{ ShellGone = [DateTime]::Now; ShellGoneCode = 1 }; $script:fbShell = $false; $script:fbStarted = 0
        Sync-ShellFallback
        Check ($script:fbStarted -eq 0) 'on the WinPE stick, where Roda is not the shell, nothing is started'
    } finally { $env:SystemDrive = $oldDrive; $env:SystemRoot = $oldRoot; Remove-Item function:Start-Process, function:Test-ShellWindow }
    # Erlend 26 Dec 2026: the LiberNT version calls itself Ianitor; IanitorPE is the Windows PE stick
    $pe = @(Get-ChildItem -LiteralPath (Join-Path $ov 'root') -Recurse -File | Where-Object { [IO.File]::ReadAllText($_.FullName).Contains('IanitorPE') } | ForEach-Object { $_.Name })
    Check ($pe.Count -eq 0 -and [IO.File]::ReadAllText((Join-Path $ov 'root\reactos\system32\ianitor-menu.ps1')).Contains("`$form.Text = 'Ianitor'")) 'nothing on the CD says IanitorPE; the panel is called Ianitor' ($pe -join ', ')
    Check ([IO.File]::ReadAllText((Join-Path $repo 'pe\panel\ianitor-menu.ps1')).Contains("`$form.Text = 'IanitorPE'")) 'the stick keeps the name IanitorPE'
    $logo = ([IO.File]::ReadAllLines((Join-Path $repo 'art\ianitor-logo.txt')) | ForEach-Object { "        '$_'" }) -join "`n"
    $notae = Join-Path $ov 'root\reactos\system32\ianitor-notae.ps1'; $bad = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($notae, [ref]$null, [ref]$bad)
    Check (@($bad).Count -eq 0 -and [IO.File]::ReadAllText($notae).Replace("`r`n", "`n").Contains("`$Banner = @(`n" + $logo + "`n    )")) 'the start console prints the logo without PE'
    # LiberNT cannot read shortcuts made on the build PC, so the CD lists them and its start script makes them there
    Check ($lst -contains 'Ianitor/libernt-shortcuts.ps1=root/Ianitor/libernt-shortcuts.ps1') 'the shortcut script is on the CD'
    Check ([IO.File]::ReadAllText((Join-Path $repo 'pe\libernt-start.cmd')).Contains('libernt-shortcuts.ps1')) 'the start script runs it'
    $scTo = Join-Path $tmp 'sc\Programs\Tool.lnk'; $scList = Join-Path $tmp 'shortcuts.txt'
    [IO.File]::WriteAllLines($scList, [string[]]@($scTo + '|C:\Windows\System32\wscript.exe|//B "a b.vbs" c.ps1|C:\Windows\System32|C:\Windows\System32\wscript.exe,0|7|Show it'))
    & (Join-Path $repo 'pe\libernt-shortcuts.ps1') -List $scList
    $sc = (New-Object -ComObject WScript.Shell).CreateShortcut($scTo)
    Check ($sc.TargetPath -eq 'C:\Windows\System32\wscript.exe' -and $sc.Arguments -eq '//B "a b.vbs" c.ps1' -and $sc.WindowStyle -eq 7 -and $sc.Description -eq 'Show it') 'a listed shortcut is made, with its arguments, window style and text'
    # the pinned RodaPE's RodaFind.exe has no icon, so its menu entry and its tile use ours
    . (Join-Path $repo 'IanitorBuild.ps1')
    [void](New-Item -ItemType Directory -Path (Join-Path $tmp 'ffroda'), (Join-Path $tmp 'ffprof\AppData\Roaming\Roda'))
    $links = @((Write-IbRodaMenus -Web (Join-Path $tmp 'ffweb') -RodaDir (Join-Path $tmp 'ffroda') -Prof (Join-Path $tmp 'ffprof') -PsExe 'pwsh.exe' -Manifest @() -Placed @{} -NewTool @{} -FindFiles $true).Links)
    $ff = @(@($links | Where-Object { $_ -like '*\Find files.lnk|*' }) -split '\|')
    Check ($ff[1] -eq 'X:\Program Files\Roda\RodaFind.exe' -and $ff[4] -eq 'X:\Windows\Web\Ianitor\ianitor-findfiles.ico,0' -and $lst -contains 'reactos/Web/Ianitor/ianitor-findfiles.ico=root/reactos/Web/Ianitor/ianitor-findfiles.ico') 'Find files is a shortcut with its icon, and the icon is on the CD' ($ff -join '|')
    # Roda hides LiberNT's Start button: LiberNT's own programs must be in Roda's menu, beside Ianitor's and each one once
    $prog = Join-Path $tmp 'Start Menu\Programs'; $rodaMenu = Join-Path $tmp 'AppConfig.xml'
    [void](New-Item -ItemType Directory -Path (Join-Path $prog 'Administrative Tools'), (Join-Path $prog 'Accessories\System Tools'))
    $wsh = New-Object -ComObject WScript.Shell
    foreach ($f in 'LntGet', 'Administrative Tools\Device Manager', 'Administrative Tools\Disk Management', 'Accessories\System Tools\Registry Editor') { $l = $wsh.CreateShortcut((Join-Path $prog ($f + '.lnk'))); $l.TargetPath = 'C:\Windows\System32\wscript.exe'; if ($f -eq 'LntGet') { $l.Arguments = 'gui' }; $l.Save() }
    [IO.File]::WriteAllText($rodaMenu, '<CategoryList><Category Name="Windows: Make it start" ShowInMenu="True" Type="0"><Application><Name>Registry Editor</Name><Path>X:\Windows\regedit.exe</Path><Target></Target></Application></Category><Category Name="Uncategorized" ShowInMenu="False" Type="2"></Category></CategoryList>')
    & (Join-Path $repo 'pe\libernt-shortcuts.ps1') -List $scList -Menu $rodaMenu -Programs $prog
    $m = [xml][IO.File]::ReadAllText($rodaMenu)
    $new = @($m.SelectNodes('//Category[starts-with(@Name, "LiberNT: ")]') | ForEach-Object { $_.GetAttribute('Name') + ' = ' + (@($_.SelectNodes('Application/Name') | ForEach-Object { $_.InnerText }) -join ', ') })
    Check (($new -join '; ') -eq 'LiberNT: Programs = Control Panel, LntGet; LiberNT: Administrative Tools = Device Manager, Disk Management') 'LiberNT programs are a column in Roda''s menu; one Ianitor has already is not there twice' ($new -join '; ')
    $at = @('LntGet', 'Device Manager' | ForEach-Object { $m.SelectSingleNode("//Application[Name='$_']/Path").InnerText })
    Check ($at[0] -eq (Join-Path $prog 'LntGet.lnk') -and $at[1] -eq 'C:\Windows\System32\wscript.exe') 'an entry points at the program, or at the shortcut when that has arguments' ($at -join ', ')
    Check ($m.SelectNodes('//Application').Count -eq 5 -and $m.FirstChild.Name -eq 'CategoryList') 'Ianitor''s own entries stay, and Roda still finds the list first in the file'
    Check (-not [IO.File]::ReadAllText((Join-Path $repo 'pe\libernt-start.cmd')).Contains('dwm')) 'the start script leaves LiberNT''s compositor on'
    # the panel draws the wallpaper behind itself, so the picture with this PC's facts must be there first
    $st = [IO.File]::ReadAllText((Join-Path $repo 'pe\libernt-start.cmd')); $wall = $st.IndexOf('ianitor-notae.ps1"')
    Check ($wall -gt 0 -and $wall -lt $st.IndexOf('ianitor-menu.ps1"')) 'the start script draws the wallpaper with the PC''s facts before the panel starts'
    Check ($lst -contains 'reactos/system32/ianitor-notae.ps1=root/reactos/system32/ianitor-notae.ps1' -and [IO.File]::ReadAllText((Join-Path $ov 'root\reactos\system32\ianitor-build.txt')) -match ' build \d{4}-\d\d-\d\d .* LiberNT$') 'the wallpaper script and its build line are on the CD'
    # Roda shows a wallpaper from memory while its file name stays the same, and can hold the file open: a redraw needs a new name
    $wallDir = Join-Path $tmp 'wall'; $draw = @{ Dir = (Join-Path $repo 'art'); Out = (Join-Path $wallDir 'desktop.png'); BuildFile = (Join-Path $tmp 'none.txt'); FontDir = (Join-Path $env:SystemRoot 'Fonts'); Width = 640; Height = 480; WaitForIpSeconds = 0 }
    & (Join-Path $repo 'pe\panel\ianitor-notae.ps1') @draw *> $null
    $first = @(Get-ChildItem -LiteralPath $wallDir -Filter '*.bmp')
    $held = [IO.File]::Open($first[0].FullName, 'Open', 'Read', 'Read')
    try { & (Join-Path $repo 'pe\panel\ianitor-notae.ps1') @draw *> $null } catch { } finally { $held.Dispose() }
    $second = @(Get-ChildItem -LiteralPath $wallDir -Filter '*.bmp' | Where-Object { $_.Name -ne $first[0].Name })
    Check ($first.Count -eq 1 -and $second.Count -eq 1 -and $second[0].Length -eq $first[0].Length) 'the desktop drawn again is a new wallpaper file, also while Roda holds the old one open'
    & (Join-Path $repo 'pe\panel\ianitor-notae.ps1') @draw *> $null
    $left = @(Get-ChildItem -LiteralPath $wallDir -Filter '*.bmp')
    Check ($left.Count -eq 1) 'old wallpaper files do not pile up in memory' ($left.Name -join ', ')
    # two manifest entries can name one folder (effigi-qemu and effigi-ewf): the second must land beside the first
    . ([scriptblock]::Create((Get-FunctionText (Join-Path $repo 'dev\New-IanitorLiberNtOverlay.ps1') 'Copy-OverlayTree')))
    $one = Join-Path $tmp 'tool1'; $two = Join-Path $tmp 'tool2'; $to = Join-Path $tmp 'shared\tool'
    [void](New-Item -ItemType Directory -Path (Join-Path $one 'sub'), $two)
    foreach ($f in (Join-Path $one 'a.exe'), (Join-Path $one 'sub\c.dll'), (Join-Path $two 'b.exe')) { [IO.File]::WriteAllText($f, 'x') }
    Copy-OverlayTree $one $to; Copy-OverlayTree $two $to
    $miss = @('a.exe', 'b.exe', 'sub\c.dll' | Where-Object { -not (Test-Path -LiteralPath (Join-Path $to $_)) })
    Check ($miss.Count -eq 0) 'two tools into one folder: side by side, none nested' ($miss -join ', ')

    Write-Host '9. LiberNT runtime parity & smoke checks (Task 4)'
    # 9a. Get-FgProbe SCSI -> NVMe -> ATA fallback (LiberNT reports NVMe/SATA drives as SCSI)
    . ([scriptblock]::Create((Get-FunctionText (Join-Path $repo 'footgun\IanitorWipe.ps1') 'Get-FgProbe')))
    $script:t4Opened = 0; $script:t4Nvme = 0; $script:t4Ata = 0; $script:t4NvmeOk = $true
    function Open-FgDevice([string]$Path) { $script:t4Opened++; return [pscustomobject]@{ Path = $Path } | Add-Member -PassThru -MemberType ScriptMethod -Name Dispose -Value { } }
    function Get-FgNvmeInfo($Handle) { $script:t4Nvme++; return @{ Ok = $script:t4NvmeOk; Kind = 'NVMe' } }
    function Get-FgAtaInfo($Handle) { $script:t4Ata++; return @{ Ok = $true; Kind = 'ATA' } }
    $pVirt = Get-FgProbe ([pscustomobject]@{ Number = 0; Bus = 'File Backed Virtual' })
    Check ($script:t4Opened -eq 0 -and $null -eq $pVirt.Nvme -and $null -eq $pVirt.Ata) 'Get-FgProbe skips file-backed virtual disks'
    $script:t4NvmeOk = $true; $script:t4Nvme = 0; $script:t4Ata = 0
    $pScsiNvme = Get-FgProbe ([pscustomobject]@{ Number = 1; Bus = 'SCSI' })
    Check ($pScsiNvme.Nvme -and $pScsiNvme.Nvme.Ok -and $script:t4Nvme -eq 1 -and $script:t4Ata -eq 0) 'Get-FgProbe SCSI tries NVMe first and stops on hit'
    $script:t4NvmeOk = $false; $script:t4Nvme = 0; $script:t4Ata = 0
    $pScsiAta = Get-FgProbe ([pscustomobject]@{ Number = 2; Bus = 'SCSI' })
    Check ($null -eq $pScsiAta.Nvme -and $pScsiAta.Ata -and $pScsiAta.Ata.Ok -and $script:t4Nvme -eq 1 -and $script:t4Ata -eq 1) 'Get-FgProbe SCSI falls back to ATA when NVMe identify fails'

    # 9b. Get-MemoryStatus (kernel32!GlobalMemoryStatusEx P/Invoke in pe\panel\IanitorShellHost.ps1)
    . ([scriptblock]::Create((Get-FunctionText (Join-Path $repo 'pe\panel\IanitorShellHost.ps1') 'Get-MemoryStatus')))
    $Ui = @{ MemStat = $null }
    $ms = Get-MemoryStatus
    Check ($null -ne $ms -and $ms.TotalMB -gt 0 -and $ms.FreeMB -gt 0 -and $ms.TotalMB -ge $ms.FreeMB) 'Get-MemoryStatus returns positive TotalMB and FreeMB via GlobalMemoryStatusEx' ("Total=$($ms.TotalMB) Free=$($ms.FreeMB)")

    # 9c. Get-IanitorLockedDrives manage-bde-absent fallback does not throw
    . (Join-Path $own 'IanitorCommon.ps1')
    $origSysRoot = $env:SystemRoot
    $ldErr = ''
    try {
        $env:SystemRoot = $tmp   # no System32\manage-bde.exe here
        $ld = @(Get-IanitorLockedDrives)
    } catch {
        $ldErr = $_.Exception.Message
    } finally {
        $env:SystemRoot = $origSysRoot
    }
    Check ([string]::IsNullOrEmpty($ldErr)) 'Get-IanitorLockedDrives falls back cleanly when manage-bde.exe is absent' $ldErr

    # 9d. ianitor-pwsh7.ps1 $PSHOME\pwsh.exe fallback under PowerShell 7
    $pw7Path = Join-Path $own 'ianitor-pwsh7.ps1'
    $pw7Src = [IO.File]::ReadAllText($pw7Path)
    Check ($pw7Src -match 'PSEdition\s*-eq\s*''Core''' -and $pw7Src -match "Join-Path\s+\`$PSHOME\s+'pwsh\.exe'") 'ianitor-pwsh7.ps1 has $PSHOME\pwsh.exe fallback for PowerShell 7 / LiberNT'
    if ($PSVersionTable.PSEdition -eq 'Core') {
        $foundPw7 = (& $pw7Path -Find | Out-String).Trim()
        Check (-not [string]::IsNullOrEmpty($foundPw7) -and (Test-Path -LiteralPath $foundPw7)) 'ianitor-pwsh7.ps1 -Find resolves a real pwsh.exe under PowerShell 7' $foundPw7
    }

    # 9e. VM smoke script exists, is ASCII, and parses cleanly
    $smokePath = Join-Path $repo 'dev\Test-IanitorLiberNtSmoke.ps1'
    Check (Test-Path -LiteralPath $smokePath) 'dev\Test-IanitorLiberNtSmoke.ps1 exists'
    if (Test-Path -LiteralPath $smokePath) {
        $sBytes = [IO.File]::ReadAllBytes($smokePath)
        Check (-not @($sBytes | Where-Object { $_ -gt 127 }).Count) 'dev\Test-IanitorLiberNtSmoke.ps1 is ASCII'
        $sErr = $null; [void][System.Management.Automation.Language.Parser]::ParseFile($smokePath, [ref]$null, [ref]$sErr)
        Check ($null -eq $sErr -or $sErr.Count -eq 0) 'dev\Test-IanitorLiberNtSmoke.ps1 parses with no errors' ($sErr -join '; ')
    }

    Write-Host '10. Programs on the CD (Find-IanitorPart)'
    . ([scriptblock]::Create((Get-FunctionText (Join-Path $own 'IanitorCommon.ps1') 'Find-IanitorPart')))
    foreach ($n in 'Find-PxStick', 'Get-PxLogDir', 'Find-PxEngine') { . ([scriptblock]::Create((Get-FunctionText (Join-Path $own 'ianitor-peroxide.ps1') $n))) }
    foreach ($n in 'Find-VsStick', 'Get-VsPaths') { . ([scriptblock]::Create((Get-FunctionText (Join-Path $own 'ianitor-virusscan.ps1') $n))) }
    foreach ($n in 'Get-UfPython', 'Get-UfWorker') { . ([scriptblock]::Create((Get-FunctionText (Join-Path $own 'ianitor-unformat.ps1') $n))) }
    $cd = Join-Path $tmp 'cd'; $st = Join-Path $tmp 'stick'
    foreach ($r in $cd, $st) {
        foreach ($f in 'peroxide\engine\python.exe', 'peroxide\engine\app\peroxide.py', 'recuperabit\ianitor_unformat.py', 'clamav\bin\clamscan.exe', 'clamav\conf\freshclam.conf') {
            [void](New-Item -ItemType File -Force -Path (Join-Path (Join-Path $r 'ianitorpe') $f))
        }
    }
    $EngineDir = ''; $LogDir = ''; $Engine = ''; $Database = ''; $Python = ''; $Worker = ''
    $script:t10Stick = $null; $script:t10Live = $true
    function Find-IanitorStick { return $script:t10Stick }
    function Test-IanitorLive { return $script:t10Live }
    function Get-VsLetters { return @() }
    $sysDrive = $env:SystemDrive
    try {
        $env:SystemDrive = $cd
        Check ((Find-PxEngine) -eq "$cd\ianitorpe\peroxide\engine") 'live CD, no stick: PEroxide finds its engine' (Find-PxEngine)
        Check ((Get-UfPython) -eq "$cd\ianitorpe\peroxide\engine\python.exe" -and (Get-UfWorker) -eq "$cd\ianitorpe\recuperabit\ianitor_unformat.py") 'live CD, no stick: Salvage finds its engine'
        $v = Get-VsPaths
        Check ($v.Bin -eq "$cd\ianitorpe\clamav\bin" -and $v.Conf -and $v.OnCd) 'live CD, no stick: Virus scan finds ClamAV' $v.Bin
        Check (-not $v.Stick -and (Get-PxLogDir) -eq "$cd\") 'live CD, no stick: the CD is not taken for a stick to save on' (Get-PxLogDir)
        $script:t10Stick = $st
        $v = Get-VsPaths
        Check ((Find-PxEngine) -eq "$st\ianitorpe\peroxide\engine" -and $v.Bin -eq "$st\ianitorpe\clamav\bin" -and -not $v.OnCd) 'live CD with a stick: the stick wins' $v.Bin
        $script:t10Stick = $null; $script:t10Live = $false
        Check ($null -eq (Find-IanitorPart 'peroxide\engine')) 'an installed Windows: its own drive is not searched'
    } finally { $env:SystemDrive = $sysDrive }

    Write-Host '11. the Hardware window lists network cards without a driver'
    $net = & {
        . (Join-Path $own 'IanitorHardware.ps1')
        $pci = @(   # name, id, class code, service, problem code (LiberNT gives none)
            @('Intel Ethernet', 'PCI\VEN_8086&DEV_100E&SUBSYS_1&REV_02\3&1', '0200', 'e1000e', $null),
            @('Ethernet controller', 'PCI\VEN_10EC&DEV_8125&SUBSYS_1&REV_05\3&2', '0200', $null, $null),
            @('Network Controller', 'PCI\VEN_14C3&DEV_7922&SUBSYS_1&REV_00\3&3', '0280', $null, 28),
            @('Realtek Wi-Fi 6', 'PCI\VEN_10EC&DEV_B852&SUBSYS_1&REV_00\3&4', '0280', 'rtw', $null),
            @('InfiniBand bus', 'PCI\VEN_15B3&DEV_1013&SUBSYS_1&REV_00\3&5', '0207', 'mlx5', 0),
            @('VGA display controller', 'PCI\VEN_1234&DEV_1111&SUBSYS_1&REV_02\3&6', '0300', $null, $null),
            @('802.11ac NIC', 'USB\VID_0BDA&PID_B812\1', '', $null, 28),
            @('USB Receiver', 'USB\VID_046D&PID_C52B\1', '', $null, $null))
        function Get-HwDeviceIds([string]$Id) { $c = @($pci | Where-Object { $_[1] -eq $Id })[0]; return @(($Id -split '&SUBSYS')[0] + '&CC_' + $c[2]) }
        function Get-HwCim([string]$Class) {
            if ($Class -eq 'Win32_NetworkAdapter') { [pscustomobject]@{ Name = $pci[0][0]; PNPDeviceID = $pci[0][1]; PhysicalAdapter = $true; Index = 1; NetConnectionStatus = 2 } }
            if ($Class -eq 'Win32_PnPEntity') { foreach ($c in $pci) { [pscustomobject]@{ Name = $c[0]; PNPDeviceID = $c[1]; Service = $c[3]; ConfigManagerErrorCode = $c[4] } } }
        }
        $list = Get-HwNetwork
        $list; $script:NetLine = (Get-HwLines ([pscustomobject]@{ Network = $list }))['network'][2]
    }
    $got = @($net | ForEach-Object { $_.Name + '=' + $_.Problem + '=' + $_.HardwareId }) -join '|'
    Check ($got -eq ('Intel Ethernet==|Realtek Ethernet controller=No driver=PCI\VEN_10EC&DEV_8125|MediaTek Network Controller (usually Wi-Fi)=No driver=PCI\VEN_14C3&DEV_7922|' +
        'Realtek Wi-Fi 6=Its driver does not start=PCI\VEN_10EC&DEV_B852|802.11ac NIC=No driver=USB\VID_0BDA&PID_B812')) 'working card once, then the cards without a working driver; no other device' $got
    Check ($script:NetLine -eq '4 without a working driver. Connected: Ethernet') 'the Summary says how many have no working driver' $script:NetLine
} finally {
    $env:IANITOR_STORAGE_STANDIN = ''; $env:IANITOR_STORAGE_STANDIN_DISKS = ''; $env:IANITOR_REGLOAD_API = ''; $env:IANITOR_DISM_NO_IMAGE = ''
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host ('failures: ' + $script:fails)
exit $script:fails
