<#
  ianitor-bootfix.ps1 - Ianitor "Boot repair" (decision 30 Nov 2026, A): for a Windows that will not start.

  v1 does two things, each shown first and asked for:
    1. Rebuild boot files: Windows' own bcdboot writes fresh boot files for the chosen Windows to its EFI partition
       (bcdboot <W>:\Windows /s <S>: /f UEFI). Fixes the common "no boot device" / "boot configuration data missing"
       cases. Other entries in the boot menu stay. 1560A: a BIOS/MBR PC is repaired too: bcdboot <W>:\Windows /f BIOS
       /s <active partition>, then the MBR start code with bootsect /nt60 <S>: /mbr /force - only when bootsect.exe is
       in the PE's System32 (it is NOT in WinPE or in the Windows image the build reads, so a stock stick does the BCD
       part only and says so), and only after the disk's first sector and table are saved (IanitorPartBackup.ps1).
    2. Check disk: chkdsk <W>: /f /x, run hidden INSIDE this window (1559A) with a progress line, a plain verdict ("No
       problems found on C:", "Fixed N problems", "Errors left") and "Show the full report"; the runner and the verdict
       are Disk Generalmajor's, shared in IanitorChkdsk.ps1.
  Not in plain WinPE, so not used: bootrec and Startup Repair (WinRE only), sfc. Offline DISM repair is a later round
  (it needs a source that matches the broken Windows).

    3. Firmware boot entries (550C-556A, 2 Dec 2026): the PC's own UEFI boot menu (Boot####, BootOrder, BootNext),
       each entry decoded to disk / partition / file and flagged (stale, duplicate, this stick, off). Move up / down,
       turn off / on, delete, boot this next once; all clicks are collected and written with one Apply after a
       Now / After dialog, a backup on the stick first and a read-back after. Restore from a backup. Engine:
       IanitorEfiBoot.ps1 (read only) + IanitorUefiVars.ps1 (shared reader) + IanitorUefiWrite.ps1 (the writer).

  Modes:
    (none)            the window
    -Probe            list what it finds, to the console (reads only)
    -DryRun           the window, but the commands are only written to the log, never run
    -RenderPng <f>    draw the window to a PNG and exit
    -Sample           made-up firmware entries instead of this PC's (with -RenderPng, or to try the buttons: nothing
                      is ever written in this mode)
  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1 + IanitorCommon.ps1. Log: <stick>\ianitorpe\logs\
  ianitor-bootfix-<time>.txt (67A); X:\ when there is no stick, copied to the stick when it is found.
#>
[CmdletBinding()]
param(
    [switch]$Probe,
    [switch]$DryRun,
    [string]$RenderPng,
    [switch]$Sample
)

$ErrorActionPreference = 'Stop'
# the shared helpers first: the stick rule (300) and the saved-session check (310) are needed before the window
. "$PSScriptRoot\IanitorTheme.ps1"
. "$PSScriptRoot\IanitorCommon.ps1"
# 1559A: Check disk runs inside the window, with Disk Generalmajor's chkdsk runner and verdict (optional: an image without
# the file still gets the rest of Boot repair, and says so when Check disk is pressed)
if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'IanitorChkdsk.ps1')) { . (Join-Path $PSScriptRoot 'IanitorChkdsk.ps1') }
# 1560A: the partition-table backup saved before the MBR start code is written (optional: without it the MBR is not written)
if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'IanitorPartBackup.ps1')) { . (Join-Path $PSScriptRoot 'IanitorPartBackup.ps1') }
# firmware boot entries (550C): optional - an image without these files still gets the rest of Boot repair
$script:EbLoaded = ''
try {
    foreach ($f in @('IanitorUefiVars.ps1', 'IanitorEfiBoot.ps1', 'IanitorUefiWrite.ps1')) {
        $p = Join-Path $PSScriptRoot $f
        if (-not (Test-Path -LiteralPath $p)) { throw ($f + ' is not in this build') }
        . $p
    }
} catch { $script:EbLoaded = $_.Exception.Message }
$EspGuid = '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'
$Sys = Join-Path $env:SystemRoot 'System32'
# one naming for Ianitor's own logs (67A, Erlend 30 Nov): <stick>\ianitorpe\logs\ianitor-bootfix-<time>.txt, straight on
# the stick when it is there; X: otherwise, copied to the stick when it turns up (Save-LogToStick)
$LogStamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$LogName = 'ianitor-bootfix-' + $LogStamp + '.txt'
$LogFile = Join-Path $env:SystemDrive $LogName
if (-not (Test-IanitorLive)) { $LogFile = Join-Path $env:TEMP $LogName }   # 2607A2: WinPE or a LiberNT live CD
$st0 = Find-IanitorStick
if ($st0) {
    try { New-Item -ItemType Directory -Force -Path "$st0\ianitorpe\logs" | Out-Null; $LogFile = "$st0\ianitorpe\logs\$LogName" } catch { }
}

# lines written before the "What was done" box exists (the firmware card reads first) wait here and go into the box
# when it is made (VM round 3 Dec: "firmware entries as this PC came in, saved" was only in the file)
$script:EarlyLog = New-Object System.Collections.Generic.List[string]

function Write-FixLog([string]$Text) {
    $line = (Get-Date -Format 'HH:mm:ss') + ' ' + $Text
    try { Add-Content -Path $LogFile -Value $line -Encoding UTF8 } catch { }
    if ($script:LogBox) { $script:LogBox.AppendText($line + "`r`n") } else { $script:EarlyLog.Add($line) }
    if ($Probe) { Write-Host $line }
}

function Find-StickRoot {
    # 300: the shared rule (\ianitorpe\stick.id or \w11ppi\stick.id)
    return (Find-IanitorStick)
}

function Test-BfFolderKept([string]$Folder) {
    # $false = the folder is in this PE's memory (its own system drive), so what is in it is lost at shutdown
    return ([bool]$Folder -and -not $Folder.StartsWith(([string]$env:SystemDrive + '\'), [StringComparison]::OrdinalIgnoreCase))
}

function Get-BfKeepDir([string]$OnStick, [string]$What) {
    # the folder for a copy that must outlive a restart: the stick's, else a folder on another drive that the user picks
    # (asked once per window; X: is memory). '' = no stick and nothing picked: the caller asks before it writes.
    $st = Find-StickRoot
    if ($st) { return (Join-Path $st $OnStick) }
    if ($DryRun -or -not (Test-IanitorLive)) { return (Split-Path -Parent $LogFile) }
    if ($script:BfKeep -and (Test-Path -LiteralPath $script:BfKeep)) { return $script:BfKeep }
    $script:BfKeep = ''
    $p = [string](Select-IanitorFolder -Owner $form -Title ('Where should the copy of ' + $What + ' go?') -Note 'No IanitorPE stick was found. Pick a folder on a USB drive or on a disk of this PC. You need this copy if the repair goes wrong.' -NoX)
    if (-not (Test-BfFolderKept $p)) { return '' }
    $script:BfKeep = $p
    return $p
}

function Get-LockedDrives {
    # BitLocker volumes the live system cannot read yet (manage-bde.exe or raw -FVE-FS- fallback on LiberNT)
    return @(Get-IanitorLockedDrives)
}

function Get-BfPartId([int]$Disk, [int]$Part) {
    # what tells a partition again: a disk number can go to another disk when one is plugged in or out. '' = not there
    try {
        $d = Get-Disk -Number $Disk -ErrorAction Stop
        $p = Get-Partition -DiskNumber $Disk -PartitionNumber $Part -ErrorAction Stop
        return (@($d.UniqueId, $d.SerialNumber, $d.Size, $d.PartitionStyle, $d.Guid, $d.Signature, $p.Offset, $p.Size, $p.Guid) -join '|')
    } catch { return '' }
}

function Test-BfLetterMoved([string]$Letter, [string]$Id) {
    # right before a write: is this drive letter still on the partition that the window found? $true = no, or not known
    if (-not $Id) { return $true }
    try { Update-HostStorageCache -ErrorAction SilentlyContinue } catch { }   # on LiberNT the last answer is kept for 3 s
    try { $p = Get-Partition -DriveLetter $Letter.TrimEnd(':') -ErrorAction Stop } catch { return $true }
    return ((Get-BfPartId $p.DiskNumber $p.PartitionNumber) -ne $Id)
}

function Test-BfMoved($i, $Part, [string]$BootLetter) {
    # the same for everything a rebuild uses: this Windows and its boot partition, which can have no letter yet
    if (Test-BfLetterMoved $i.Letter $i.WinId) { return $true }
    if ($BootLetter -and (Test-BfLetterMoved $BootLetter $i.BootId)) { return $true }
    return (-not $i.BootId -or (Get-BfPartId $Part.DiskNumber $Part.PartitionNumber) -ne $i.BootId)
}

function Write-BfMoved($i, [string]$Did) {
    if (-not $i.WinId) { Write-FixLog ($Did + ': Boot repair cannot see which disk ' + $i.Letter + ' is on.'); return }
    Write-FixLog ($Did + ': the disks are not the same as when this window opened, or they can no longer be read. Close Boot repair, open it again and look at the list.')
}

function Confirm-BfSession($i, [string]$What) {
    # the saved-session question can delete hiberfil.sys, and it can wait for a long time: the disk is checked after the answer
    $same = { if (Test-BfLetterMoved $i.Letter $i.WinId) { Write-BfMoved $i ($What + ': stopped, nothing was changed'); return $false }; return $true }
    if (Confirm-IanitorSavedSession -Root $i.Letter -Owner $form -Before $same) { return $true }
    Write-FixLog ($What + ': cancelled (saved Windows session kept)')
    return $false
}

function Get-WindowsInstalls {
    # every drive with \Windows\System32\config\SYSTEM, except X: (this PE), the stick, and the running host's own drive
    $list = @()
    $live = $false; try { $live = [bool](Test-IanitorLive) } catch { $live = $false }
    $sysDrv = if ($env:SystemDrive) { $env:SystemDrive.TrimEnd('\').ToUpper() } else { '' }
    foreach ($l in [char[]]'CDEFGHIJKLMNOPQRSTUVWYZ') {
        $root = "$($l):"
        if (-not $live -and $sysDrv -and $root -eq $sysDrv) { continue }
        # the config folder + the kernel (the SYSTEM hive itself is locked on a running Windows, which only matters for
        # tests on a normal PC; in the PE nothing has it open)
        if (-not ((Test-Path "$root\Windows\System32\config" -ErrorAction SilentlyContinue) -and
                  (Test-Path "$root\Windows\System32\ntoskrnl.exe" -ErrorAction SilentlyContinue))) { continue }
        if ((Test-Path "$root\w11ppi") -or (Test-Path "$root\ianitorpe\stick.id")) { continue }
        $ver = ''; $name = 'Windows'
        try {
            $vi = (Get-Item "$root\Windows\System32\ntoskrnl.exe").VersionInfo
            $ver = $vi.ProductVersion
            $build = [int]($vi.ProductBuildPart)
            if ($build -ge 22000) { $name = 'Windows 11' } elseif ($build -ge 10240) { $name = 'Windows 10' }
        } catch { }
        $disk = $null; $part = $null; $style = ''; $sizeGb = 0
        try {
            $part = Get-Partition -DriveLetter $l -ErrorAction Stop
            $disk = Get-Disk -Number $part.DiskNumber -ErrorAction Stop
            $style = [string]$disk.PartitionStyle
            $sizeGb = [Math]::Round($part.Size / 1GB)
        } catch { }
        $esp = $null
        if ($disk) {
            $esp = @(Get-Partition -DiskNumber $disk.Number -ErrorAction SilentlyContinue | Where-Object { $_.GptType -eq $EspGuid })[0]
        }
        # 1560A: a BIOS PC starts from the ACTIVE partition of an MBR disk
        $active = $null
        if ($disk -and $style -eq 'MBR') {
            $active = @(Get-Partition -DiskNumber $disk.Number -ErrorAction SilentlyContinue | Where-Object { $_.IsActive })[0]
        }
        $boot = $(if ($esp) { $esp } else { $active })
        $list += [pscustomobject]@{ Letter = $root; Name = $name; Version = $ver; Disk = $(if ($disk) { $disk.Number } else { $null })
                                    Style = $style; SizeGb = $sizeGb; Esp = $esp; Active = $active
                                    WinId = $(if ($disk) { Get-BfPartId $disk.Number $part.PartitionNumber } else { '' })
                                    BootId = $(if ($boot) { Get-BfPartId $boot.DiskNumber $boot.PartitionNumber } else { '' }) }
    }
    return $list
}

function Format-EspText($i) {
    if (-not $i.Esp) {
        if ($i.Style -eq 'MBR') { return 'MBR disk: no EFI partition (a BIOS-style disk)' }
        return 'No EFI partition found on this disk'
    }
    $s = 'EFI partition: disk {0}, partition {1} ({2:N0} MB)' -f $i.Esp.DiskNumber, $i.Esp.PartitionNumber, ($i.Esp.Size / 1MB)
    if ($i.Esp.DriveLetter) { $s += ', ' + $i.Esp.DriveLetter + ':' }
    return $s
}

function Format-BootPartText($i, [string]$Fw) {
    # 1560A: what the rebuild writes to, by start mode: the EFI partition (UEFI) or the active partition (BIOS / MBR)
    if ($Fw -ne 'BIOS') { return (Format-EspText $i) }
    if ($i.Style -ne 'MBR') { return 'GPT disk: a BIOS PC cannot start from it' }
    if (-not $i.Active) { return 'MBR disk with no active partition' }
    $s = 'Active partition: disk {0}, partition {1} ({2:N0} MB)' -f $i.Active.DiskNumber, $i.Active.PartitionNumber, ($i.Active.Size / 1MB)
    if ($i.Active.DriveLetter) { $s += ', ' + $i.Active.DriveLetter + ':' }
    return $s
}

function Get-BfBootsect {
    # 1560A: bootsect.exe writes the MBR start code. It is NOT in WinPE's own files nor in the Windows image the build
    # reads (it comes with the ADK / a Windows setup disc), so a stick has it only if it was put in System32 by hand
    $p = Join-Path $Sys 'bootsect.exe'
    if (Test-Path -LiteralPath $p) { return $p }
    return ''
}

function Test-BfBcdboot {
    # LiberNT has a bcdboot.exe of its own that only says "not yet supported" (LiberNT 0addb5c901c, 23 Dec 2026)
    $p = Join-Path $Sys 'bcdboot.exe'
    return ((Test-Path -LiteralPath $p) -and (Get-Item -LiteralPath $p).VersionInfo.FileDescription -notlike 'LiberNT*')
}

function Get-BfRebuildPlan($i, [string]$Fw) {
    # 1560A: where bcdboot writes and with which /f, or why it cannot be done on this PC
    if (-not (Test-BfBcdboot)) {
        return @{ Ok = $false; Why = 'This live system does not include Windows bcdboot.exe, so boot files cannot be rebuilt here.' }
    }
    if ($Fw -eq 'UEFI') {
        if (-not $i.Esp) { return @{ Ok = $false; Why = 'No EFI partition was found on this disk.' } }
        return @{ Ok = $true; Mode = 'UEFI'; Part = $i.Esp; PartName = 'EFI partition'; OldBcd = 'EFI\Microsoft\Boot\BCD'; Flag = 'UEFI' }
    }
    if ($Fw -eq 'BIOS') {
        if ($i.Style -ne 'MBR') { return @{ Ok = $false; Why = 'This PC starts in BIOS mode, but this Windows is on a GPT disk, which a BIOS PC cannot start from.' } }
        if (-not $i.Active) { return @{ Ok = $false; Why = 'This MBR disk has no active partition, which a BIOS PC needs in order to start.' } }
        return @{ Ok = $true; Mode = 'BIOS'; Part = $i.Active; PartName = 'active partition'; OldBcd = 'Boot\BCD'; Flag = 'BIOS' }
    }
    return @{ Ok = $false; Why = 'The start mode of this PC (UEFI or BIOS) could not be read.' }
}

function Get-BfRebuildMessage($it, [string]$Fw) {
    $plan = Get-BfRebuildPlan $it $Fw
    $m = "Rebuild the boot files for $($it.Name) on $($it.Letter)?`r`n`r`n"
    if ($plan.Mode -eq 'BIOS') {
        $m += "Windows' own tool (bcdboot) will write new BIOS boot files to the active partition ($(Format-BootPartText $it $Fw)).`r`n`r`n"
        if (Get-BfBootsect) { $m += "It will also write the standard Windows start code to the disk's first sector (the MBR). The disk's partition table and first sector are saved first.`r`n`r`n" }
        else { $m += "bootsect.exe is not on this stick, so only the boot configuration (BCD) is rebuilt. The start code in the disk's first sector (the MBR) is NOT rewritten.`r`n`r`n" }
    } else {
        $m += "Windows' own tool (bcdboot) will write new boot files to the EFI partition ($(Format-EspText $it)).`r`n`r`n"
    }
    return ($m + 'Boot repair copies the old boot settings first. If the copy fails, it stops and asks you. The log names the copy and says how to put it back. Other boot menu entries stay.')
}

function Save-BfMbr($i) {
    # 1560A: backup before the MBR start code is written: the shared partition-table backup (first MiB of the disk with
    # the MBR, the table and every extended record), in Get-BfKeepDir's folder. False = no backup, so no write.
    $dir = Get-BfKeepDir 'ianitorpe\partbackups' 'the partition table'
    if (-not $dir) { Write-FixLog ('no folder was chosen for a copy of the first sector of disk ' + $i.Disk + ': the MBR start code is not written'); return $false }
    if ($DryRun) { Write-FixLog ('(dry run) would save the first sector and the partition table of disk ' + $i.Disk + ' to ' + $dir); return $true }
    if (-not (Get-Command Backup-IanitorPartTable -ErrorAction SilentlyContinue)) { Write-FixLog 'the partition-table backup helper is not in this build: the MBR start code is not written'; return $false }
    try {
        $r = Backup-IanitorPartTable -DiskNumber ([int]$i.Disk) -OutDir $dir -Reason 'before Boot repair writes the MBR start code'
        if ($r.Ok) { Write-FixLog ('The first sector and partition table of disk ' + $i.Disk + ' are saved: ' + $r.Folder); return $true }
        Write-FixLog ('could not save the first sector of disk ' + $i.Disk + ': ' + $r.Message + ' - the MBR start code is not written'); return $false
    } catch { Write-FixLog ('could not save the first sector of disk ' + $i.Disk + ': ' + $_.Exception.Message + ' - the MBR start code is not written'); return $false }
}

function Invoke-Logged([string]$Exe, [string[]]$ArgList) {
    Write-FixLog ('> ' + $Exe + ' ' + ($ArgList -join ' '))
    if ($DryRun) { Write-FixLog '  (dry run: not started)'; return 0 }
    if (-not $Exe -or (-not (Test-Path -LiteralPath $Exe) -and -not (Get-Command -Name $Exe -CommandType Application -ErrorAction SilentlyContinue))) {
        Write-FixLog ('  not found on this system: ' + $Exe)
        Write-FixLog '  exit -1'
        return -1
    }
    # 282: under 'Stop' the first stderr line of a native program throws in PowerShell 5.1, and the rest of its words
    # and its exit code are lost - exactly what is needed when a repair fails
    $ErrorActionPreference = 'Continue'
    $code = -1
    try {
        $lines = @(& $Exe @ArgList 2>&1 | ForEach-Object { [string]$_ })
        $code = $LASTEXITCODE
        foreach ($ln in $lines) { if ($ln.Trim()) { Write-FixLog ('  ' + $ln.Trim()) } }
    } catch { Write-FixLog ('  could not run it: ' + $_.Exception.Message) }
    Write-FixLog ('  exit ' + $code)
    return $code
}

function Save-OldBcd($i, [string]$EspLetter, [string]$Rel = 'EFI\Microsoft\Boot\BCD') {
    # 282: keep a copy of the old boot store (dual-boot entries, the default) before bcdboot rewrites it:
    # <stick>\ianitorpe\logs\bcd-before-<time>-<W>.bak, or in the folder the user picks when there is no stick
    # (1560A: $Rel is Boot\BCD on a BIOS PC's active partition)
    # -> @{ State; Why }: 'saved' (also a dry run), 'none' (there is no old store to copy: a normal reason to repair) or
    # 'failed' (there is one, or that cannot be told, and it was not copied: the caller asks before it goes on)
    $src = $EspLetter + ':\' + $Rel
    # GetAttributes, not Test-Path: Test-Path also says "not there" for a file that is there but cannot be read
    try { [void][System.IO.File]::GetAttributes($src) }
    catch {
        $ex = $_.Exception; while ($ex.InnerException) { $ex = $ex.InnerException }
        if ($ex -is [System.IO.FileNotFoundException] -or $ex -is [System.IO.DirectoryNotFoundException]) {
            Write-FixLog ('no old boot store at ' + $src + ' (this can be the reason why Windows does not start)')
            return @{ State = 'none'; Why = '' }
        }
        Write-FixLog ('could not read the old boot store ' + $src + ': ' + $ex.Message)
        return @{ State = 'failed'; Why = $ex.Message }
    }
    $dir = Get-BfKeepDir 'ianitorpe\logs' 'the old boot settings'
    if (-not $dir) {
        Write-FixLog 'no folder was chosen for the copy of the old boot settings'
        return @{ State = 'failed'; Why = 'no IanitorPE stick was found and no folder was chosen.' }
    }
    $base = 'bcd-before-' + $LogStamp + '-' + $i.Letter.TrimEnd(':')
    $dest = Join-Path $dir ($base + '.bak')
    # a second rebuild in the same window never overwrites the first copy: that one holds the original settings
    $n = 2; while (Test-Path -LiteralPath $dest) { $dest = Join-Path $dir ($base + '-' + $n + '.bak'); $n++ }
    if ($DryRun) { Write-FixLog ('(dry run) would copy the old boot store ' + $src + ' to ' + $dest); return @{ State = 'saved'; Why = '' } }
    try {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        Copy-Item -LiteralPath $src -Destination $dest -Force -ErrorAction Stop
        Write-FixLog ('A copy of the old boot settings is saved: ' + $dest + '. To go back, copy it over \' + $Rel + ' on the ' + $(if ($Rel -like 'EFI*') { 'EFI' } else { 'active' }) + ' partition.')
        return @{ State = 'saved'; Why = '' }
    } catch {
        $why = $_.Exception.Message
        Write-FixLog ('could not keep a copy of the old boot store: ' + $why)
        try { if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Force -ErrorAction Stop } } catch { }   # half a copy is no copy
        return @{ State = 'failed'; Why = $why }
    }
}

function Confirm-BfNoCopy([string]$Why) {
    # the old boot settings are there but could not be copied: $true = the user goes on without a copy. No is the default.
    $m = "The old boot settings (BCD) could not be copied: $Why`r`n`r`n" +
         "Without a copy, you cannot put the old boot settings back if the repair goes wrong. If the old settings are damaged, this copy can never work, and only a rebuild helps.`r`n`r`n" +
         'Rebuild the boot files without a copy? No stops here and changes nothing.'
    return ([System.Windows.Forms.MessageBox]::Show($m, 'Boot repair', 'YesNo', 'Warning', 'Button2') -eq 'Yes')
}

function Invoke-Rebuild($i) {
    # bcdboot needs the boot partition as a drive letter; give it one for the run and take it away after.
    # UEFI: the EFI partition (/f UEFI). 1560A, BIOS / MBR: the active partition (/f BIOS), then the MBR start code with
    # bootsect when the stick has it; the same backup-first steps (old BCD, and the first sector before bootsect)
    $live = $false; try { $live = [bool](Test-IanitorLive) } catch { $live = $false }
    if (-not $DryRun -and -not $live) { Write-FixLog 'rebuild: refused outside a live Ianitor system (use -DryRun on a normal Windows PC)'; return $false }
    $plan = Get-BfRebuildPlan $i $Firmware
    if (-not $plan.Ok) { Write-FixLog ('rebuild: ' + $plan.Why); return $false }
    $esp = $plan.Part
    $what = $plan.PartName
    $letter = if ($esp.DriveLetter -and ([string]$esp.DriveLetter) -match '^[A-Za-z]$') { [string]$esp.DriveLetter } else { '' }
    if (Test-BfMoved $i $esp $letter) { Write-BfMoved $i 'rebuild: stopped, nothing was changed'; return $false }
    $added = $false
    $real = $letter   # what the check below looks at: the S: of a dry run is not a drive
    try {
        if (-not $letter) {
            if ($DryRun) { $letter = 'S'; $real = ''; Write-FixLog "(dry run) would give the $what a drive letter, shown as S:" }
            else {
                Add-PartitionAccessPath -DiskNumber $esp.DiskNumber -PartitionNumber $esp.PartitionNumber -AssignDriveLetter -ErrorAction Stop
                $dl = (Get-Partition -DiskNumber $esp.DiskNumber -PartitionNumber $esp.PartitionNumber).DriveLetter
                $letter = if ($dl -and ([string]$dl) -match '^[A-Za-z]$') { [string]$dl } else { '' }
                $real = $letter
                if ($letter) {
                    $added = $true
                    Write-FixLog "the $what got drive letter $($letter):"
                }
            }
        }
        if (-not $letter -or $letter -notmatch '^[A-Za-z]$') { Write-FixLog "could not give the $what a drive letter: nothing done"; return $false }
        $copy = Save-OldBcd $i $letter $plan.OldBcd
        if (@('saved', 'none') -notcontains $copy.State) {
            if (-not (Confirm-BfNoCopy ([string]$copy.Why))) {
                Write-FixLog 'rebuild: stopped, because the old boot settings could not be copied. The boot files were not changed.'
                return $false
            }
            Write-FixLog 'rebuild: you chose to go on without a copy of the old boot settings'
        }
        $bootsect = ''
        if ($plan.Mode -eq 'BIOS') {
            $bootsect = Get-BfBootsect
            # the first sector is saved BEFORE anything is written; no backup, no MBR write (the BCD part still goes on)
            if ($bootsect -and -not (Save-BfMbr $i)) { $bootsect = '' }
        }
        # again: the questions above can have waited for a long time
        if (Test-BfMoved $i $esp $real) { Write-BfMoved $i 'rebuild: stopped, the boot files were not changed'; return $false }
        $code = Invoke-Logged (Join-Path $Sys 'bcdboot.exe') @(($i.Letter + '\Windows'), '/s', ($letter + ':'), '/f', $plan.Flag)
        if ($code -ne 0) { Write-FixLog 'bcdboot reported an error (see above).'; return $false }
        if ($plan.Mode -eq 'BIOS') {
            if ($bootsect) {
                if (Test-BfMoved $i $esp $real) { Write-BfMoved $i 'the boot configuration was rebuilt, but the MBR start code was not written'; return $false }
                $code2 = Invoke-Logged $bootsect @('/nt60', ($letter + ':'), '/mbr', '/force')
                if ($code2 -ne 0) { Write-FixLog 'bootsect reported an error (see above): the boot configuration was rebuilt, but it is not certain that the MBR start code was written.'; return $false }
                Write-FixLog ('boot files and MBR start code rebuilt for ' + $i.Letter + '. Restart without the stick to try it.')
            } else {
                Write-FixLog ('boot configuration (BCD) rebuilt for ' + $i.Letter + '. The MBR start code was NOT rewritten (bootsect.exe is not on this stick, or the first sector could not be saved). Restart without the stick to try it.')
            }
        } else { Write-FixLog ('boot files rebuilt for ' + $i.Letter + '. Restart without the stick to try it.') }
        return $true
    } catch {
        Write-FixLog ('error: ' + $_.Exception.Message); return $false
    } finally {
        if ($added) {
            try { Remove-PartitionAccessPath -DiskNumber $esp.DiskNumber -PartitionNumber $esp.PartitionNumber -AccessPath ($letter + ':\') -ErrorAction Stop; Write-FixLog "drive letter $($letter): removed again" }
            catch { Write-FixLog ("could not remove drive letter $($letter): " + $_.Exception.Message) }
        }
    }
}

# ---- 1559A: Check disk runs inside this window (the runner and the verdict are Disk Generalmajor's: IanitorChkdsk.ps1) ----

$script:BfChk = $null
$script:BfLastLog = ''

function Set-BfRun([string]$Text, $Color, [bool]$Report) {
    # the one line under the cards: what the check is doing, then its verdict
    $script:BfRunText.Text = $Text; $script:BfRunText.ForeColor = $Color
    $script:BfRunBtn.Visible = $Report
    $script:BfRunPanel.Visible = $true
    Set-BfLayout
}

function Get-BfChkdskWords($V, [string]$Letter) {
    # the shared verdict (Result) in Boot repair's own plain words
    $L = $Letter.TrimEnd(':') + ':'
    switch ($V.Result) {
        'clean' { return @{ Text = ('No problems found on ' + $L); Kind = 'good' } }
        'ok'    { return @{ Text = ('No problems found on ' + $L); Kind = 'good' } }
        'fixed' {
            $n = [int]$V.Fixed
            if ($n -gt 1) { return @{ Text = ('Fixed ' + $n + ' problems on ' + $L); Kind = 'good' } }
            if ($n -eq 1) { return @{ Text = ('Fixed 1 problem on ' + $L); Kind = 'good' } }
            return @{ Text = ('Fixed the problems found on ' + $L); Kind = 'good' }
        }
        'left'  { return @{ Text = ('Errors left on ' + $L + ' Save your important files elsewhere now.'); Kind = 'bad' } }
        'found' { return @{ Text = ('Errors left on ' + $L + ' Save your important files elsewhere now.'); Kind = 'bad' } }
        default { return @{ Text = [string]$V.Text; Kind = [string]$V.Kind } }
    }
}

function Start-BfChkdsk($i) {
    if ($script:BfChk) { Write-FixLog 'check disk: one is already running, wait for it to finish'; return $false }
    $live = $false; try { $live = [bool](Test-IanitorLive) } catch { $live = $false }
    if (-not $DryRun -and -not $live) { Write-FixLog 'check disk: refused outside a live Ianitor system (use -DryRun on a normal Windows PC)'; return $false }
    $letter = $i.Letter.TrimEnd(':')
    if (Test-BfLetterMoved $letter $i.WinId) { Write-BfMoved $i 'check disk: stopped, nothing was changed'; return $false }
    Write-FixLog ('> chkdsk ' + $letter + ': /f /x   (runs inside this window, no separate console; /f alone if this chkdsk does not know /x)')
    if ($DryRun) { Write-FixLog '  (dry run: not started)'; return $true }
    if (-not (Get-Command Start-IanitorChkdsk -ErrorAction SilentlyContinue)) { Write-FixLog 'check disk: IanitorChkdsk.ps1 is not in this build, so chkdsk cannot be run here'; return $false }
    $dir = Split-Path -Parent $LogFile
    try {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        $script:BfChk = Start-IanitorChkdsk -Letter $letter -Repair -LogDir $dir
    } catch { Write-FixLog ('could not start chkdsk: ' + $_.Exception.Message); return $false }
    $script:BfLastLog = $script:BfChk.Log
    Write-FixLog ('chkdsk started for ' + $i.Letter + '; its full report is ' + $script:BfLastLog)
    Set-BfRun ('Check disk on ' + $letter + ': starting...  Repairs cannot be stopped: let it finish and do not switch the PC off.') $IanitorTheme.Text $false
    $script:BfTimer.Start()
    return $true
}

function Update-BfChkdsk {
    # the timer tick: a progress line while chkdsk runs, the plain verdict when it ends
    $c = $script:BfChk
    if (-not $c) { $script:BfTimer.Stop(); return }
    $text = Read-IanitorChkdskText $c.Log
    $el = (Get-Date) - $c.Start
    $els = ('{0}:{1:00}' -f [int][Math]::Floor($el.TotalMinutes), $el.Seconds)
    if (-not $c.Proc.HasExited) {
        $st = Get-IanitorChkdskState $text
        $parts = @('Check disk on ' + $c.Letter + ':')
        if ($st.Stage) { $parts += $st.Stage } else { $parts += 'starting' }
        if ($st.Pct -ge 0) { $parts += ([string]$st.Pct + '%') }
        $parts += ('running ' + $els)
        Set-BfRun (($parts -join '  -  ') + '.  Do not switch the PC off.') $IanitorTheme.Text $false
        return
    }
    $script:BfTimer.Stop()
    $code = -1; try { $code = [int]$c.Proc.ExitCode } catch { }
    $text = Read-IanitorChkdskText $c.Log
    $v = Get-IanitorChkdskVerdict $c $text $code
    $w = Get-BfChkdskWords $v $c.Letter
    $col = switch ($w.Kind) { 'good' { $IanitorTheme.Good } 'bad' { $IanitorTheme.Bad } 'warn' { $IanitorTheme.Warn } default { $IanitorTheme.Text } }
    Set-BfRun ($w.Text + '  (took ' + $els + ')') $col $true
    Write-FixLog ('check disk: ' + $w.Text + ' (chkdsk exit ' + $code + ', ' + $els + '). Full report: ' + $c.Log)
    $script:BfChk = $null
    Save-LogToStick
}

function Open-BfReport {
    # the Logs viewer at chkdsk's own text (69A); Dossier's or Microsoft's notepad when the viewer is not beside this tool
    $p = $script:BfLastLog
    if (-not $p -or -not (Test-Path -LiteralPath $p)) { Write-FixLog 'the chkdsk report is not there any more'; return }
    $viewer = Join-Path $PSScriptRoot 'ianitor-logs.ps1'
    try {
        if (Test-Path $viewer) { Start-Process -FilePath (Get-IanitorPsExe) -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"' + $viewer + '"'), '-Open', ('"' + $p + '"')) | Out-Null }
        elseif (Test-Path 'X:\Program Files\Dossier\dossier.exe') { Start-Process -FilePath 'X:\Program Files\Dossier\dossier.exe' -ArgumentList @('edit', ('"' + $p + '"')) | Out-Null }
        else { Start-Process -FilePath 'notepad.exe' -ArgumentList @(('"' + $p + '"')) | Out-Null }
    } catch { Write-FixLog ('could not open the report: ' + $_.Exception.Message) }
}

function Save-LogToStick {
    $st = Find-StickRoot
    if (-not $st) { return }
    try {
        $to = Join-Path $st 'ianitorpe\logs'
        if ((Split-Path $LogFile) -eq $to) { return }   # already written there
        New-Item -ItemType Directory -Force -Path $to | Out-Null
        if (Test-Path $LogFile) { Copy-Item $LogFile (Join-Path $to $LogName) -Force }
    } catch { }
}

# ---------------------------------------------------------------- firmware boot entries (550C-556A) ----------------

$script:Eb = @{ State = $null; Parts = $null; Stick = $null; Plan = $null; List = $null; Pc = ''; BackupDir = '' }

function Get-EbBackupDir {
    # 555B: <stick>\ianitorpe\backups; with no stick beside the log (X: is lost at shutdown: said in the log)
    $st = Find-StickRoot
    if ($st) { return (Join-Path $st 'ianitorpe\backups') }
    if ($script:BfKeep -and (Test-Path -LiteralPath $script:BfKeep)) { return $script:BfKeep }
    return (Join-Path (Split-Path -Parent $LogFile) 'ianitorpe-backups')
}

function Set-EbKeptDir {
    # before the firmware entries are changed: a backup folder that outlives a restart, with the copies made so far in it.
    # $false = only memory is left, and the user did not want to go on with that
    $was = [string]$script:Eb.BackupDir
    $live = $false; try { $live = [bool](Test-IanitorLive) } catch { $live = $false }
    if (-not $live) { return $true }
    $to = Get-BfKeepDir 'ianitorpe\backups' 'the firmware boot entries'
    if (-not $to) {
        Write-FixLog 'firmware entries: no folder was chosen for the copy, so it stays in memory (X:)'
        return (Confirm-EbMemoryOnly)
    }
    if ($was -and $was -ne $to -and -not (Test-BfFolderKept $was) -and (Test-Path -LiteralPath $was)) {
        New-Item -ItemType Directory -Force -Path $to | Out-Null
        foreach ($f in @(Get-ChildItem -LiteralPath $was -Filter 'efiboot-*.json')) { Copy-Item -LiteralPath $f.FullName -Destination $to -Force -ErrorAction Stop }
    }
    $script:Eb.BackupDir = $to
    return $true
}

function Confirm-EbMemoryOnly {
    # No is the default
    $m = "The copy of the firmware boot entries is only in memory, so it is lost when the PC is switched off or restarted.`r`n`r`n" +
         "If the PC then does not start, you cannot put the old entries back.`r`n`r`n" +
         'Change the entries anyway? No stops here and changes nothing.'
    return ([System.Windows.Forms.MessageBox]::Show($m, 'Boot repair', 'YesNo', 'Warning', 'Button2') -eq 'Yes')
}

function Read-EbFirmware {
    # (re)reads the firmware (or the made-up PC) and starts a fresh plan; nothing is written here except the
    # one-time full backup of this PC's entries (555B: a file on the stick, reading only)
    if ($Sample) {
        $s = New-EfiSampleState
        $script:Eb.State = $s.State; $script:Eb.Parts = $s.Partitions; $script:Eb.Stick = $s.StickDisk; $script:Eb.Pc = 'SAMPLE'
    } else {
        $script:Eb.State = Get-EfiBootState
        $script:Eb.Parts = Get-EfiPartitionTable
        $script:Eb.Stick = $null
        $st = Find-StickRoot
        if ($st) { try { $script:Eb.Stick = [int](Get-Partition -DriveLetter $st.Substring(0, 1) -ErrorAction Stop).DiskNumber } catch { } }
        if (-not $script:Eb.Pc) { $script:Eb.Pc = Get-EfiPcId }
    }
    $script:Eb.BackupDir = Get-EbBackupDir
    if ($script:Eb.State.Ok) {
        $script:Eb.List = Resolve-EfiBootEntries $script:Eb.State $script:Eb.Parts $script:Eb.Stick
        $script:Eb.Plan = New-EfiPlan $script:Eb.State
        if (-not $Sample -and -not $Probe -and -not $RenderPng -and -not (Test-EfiFullBackupExists $script:Eb.BackupDir $script:Eb.Pc)) {
            try {
                $p = Save-EfiBackup (ConvertTo-EfiBackup $script:Eb.State 'full' $script:Eb.Pc) $script:Eb.BackupDir
                Write-FixLog ('firmware entries as this PC came in, saved: ' + $p)
                if (-not (Find-StickRoot)) { Write-FixLog '  No IanitorPE stick was found, so the copy is saved in memory (X:) and will be lost when the PC is switched off. Before a change, Boot repair asks for a folder to keep it in.' }
            } catch { Write-FixLog ('could not save the firmware entries: ' + $_.Exception.Message) }
        }
    } else { $script:Eb.List = $null; $script:Eb.Plan = $null }
}

function Get-EbEntry([int]$Number) {
    foreach ($e in $script:Eb.List) { if ($e.Number -eq $Number) { return $e } }
    return $null
}

function Format-EbStatusText {
    $s = $script:Eb.State
    $cur = 'unknown'
    if ($null -ne $s.Current) { $ce = Get-EbEntry $s.Current; $cur = (Format-EbBootName $s.Current) + $(if ($ce) { ' (' + (Get-EfiEntryTitle $ce) + ')' } else { '' }) }
    $nx = 'none'
    if ($null -ne $s.Next) { $nx = Format-EbBootName $s.Next }
    $to = 'not set'
    if ($null -ne $s.Timeout) { $to = [string]$s.Timeout + ' s' }
    return ('Started from: ' + $cur + '.   Wait at the boot menu: ' + $to + '.   Next start only: ' + $nx + '.')
}

function Write-EbListToLog([string]$Head) {
    # the entries as the firmware holds them, into the log (the VM round reads them from the stick's logs)
    if (-not $script:Eb.State -or -not $script:Eb.State.Ok) { return }
    Write-FixLog ($Head + ' ' + (Format-EbStatusText) + ' BootOrder: ' + ((@($script:Eb.State.Order) | ForEach-Object { Format-EbBootName $_ }) -join ', '))
    foreach ($e in $script:Eb.List) {
        Write-FixLog ('  ' + $e.Name + '  ' + (Get-EfiEntryTitle $e) + '  |  ' + $e.Where + $(if ($e.FileText) { '  ' + $e.FileText } else { '' }) +
                      '  |  ' + (Get-EfiFlagText $e.Flags) + $(if ($e.Option) { '  |  ' + $e.Option.PathText } else { '' }))
    }
}

function Show-EbProbe {
    'Firmware boot entries:'
    if ($script:EbLoaded) { '  not available: ' + $script:EbLoaded; return }
    Read-EbFirmware
    if (-not $script:Eb.State.Ok) { '  ' + $script:Eb.State.ErrorText; return }
    '  ' + (Format-EbStatusText)
    '  BootOrder: ' + ((@($script:Eb.State.Order) | ForEach-Object { Format-EbBootName $_ }) -join ', ')
    foreach ($e in $script:Eb.List) {
        $pos = $script:Eb.State.Order.IndexOf($e.Number)
        '  {0,-3} {1}  {2,-28} {3}{4}  [{5}]' -f $(if ($pos -ge 0) { [string]($pos + 1) } else { '-' }), $e.Name, (Get-EfiEntryTitle $e), $e.Where,
            $(if ($e.FileText) { '  ' + $e.FileText } else { '' }), (Get-EfiFlagText $e.Flags)
        if ($e.Option -and $e.Option.PathText) { '        ' + $e.Option.PathText }
    }
}

$Firmware = Get-IanitorFirmwareType
if (-not $Firmware) { $Firmware = 'unknown' }
$Installs = @(Get-WindowsInstalls)
$Locked = @(Get-LockedDrives)

if ($Probe) {
    'Firmware: ' + $Firmware
    'Windows installs: ' + $Installs.Count
    foreach ($i in $Installs) { '  {0}  {1} {2}  disk {3} ({4}), {5} GB  |  {6}' -f $i.Letter, $i.Name, $i.Version, $i.Disk, $i.Style, $i.SizeGb, (Format-BootPartText $i $Firmware) }
    if ($Locked.Count) { 'Locked BitLocker drives: ' + (($Locked | ForEach-Object { $_ + ':' }) -join ' ') }
    Show-EbProbe
    return
}

# --- UI ---   (IanitorTheme.ps1 and IanitorCommon.ps1 are loaded at the top)

Write-FixLog ("==== boot repair: firmware $Firmware, $($Installs.Count) Windows install" + $(if ($Installs.Count -eq 1) { '' } else { 's' }) +$(if ($DryRun) { ', DRY RUN' } else { '' }))

$form = New-IanitorForm -Title 'Ianitor - Boot repair' -Width 900 -Height 700

$header = New-IanitorHeader -Text 'Boot repair'
$header.Location = New-Object System.Drawing.Point(20, 16)
$form.Controls.Add($header)

$subText = 'For a Windows installation that does not start. Each step shows what it will do and asks first.'
if ($Firmware -ne 'unknown') { $subText += " This PC starts in $Firmware mode." }
if (-not (Test-BfBcdboot)) { $subText += "`r`nBoot files cannot be rebuilt here: this live system does not include Windows bcdboot.exe." }
elseif ($Firmware -eq 'BIOS') {
    $subText += ' The boot files are rebuilt on the active partition of an MBR disk'
    if (Get-BfBootsect) { $subText += ', with the MBR start code.' } else { $subText += ' (bootsect.exe is not on this stick, so the MBR start code is not rewritten).' }
}
$sub = New-IanitorLabel -Text $subText -Dim
$sub.MaximumSize = New-Object System.Drawing.Size(860, 0)
$sub.Location = New-Object System.Drawing.Point(22, 48)
$form.Controls.Add($sub)

$panel = New-Object System.Windows.Forms.FlowLayoutPanel
$panel.Location = New-Object System.Drawing.Point(18, 92)
$panel.Size = New-Object System.Drawing.Size(864, 410)
$panel.FlowDirection = 'TopDown'
$panel.WrapContents = $false
$panel.AutoScroll = $true
$panel.BackColor = $IanitorTheme.Slate
$form.Controls.Add($panel)

if ($Installs.Count -eq 0) {
    $t = 'No Windows found on any drive.'
    if ($Locked.Count) { $t += $(if ($Locked.Count -eq 1) { ' Locked BitLocker drive: ' } else { ' Locked BitLocker drives: ' }) +(($Locked | ForEach-Object { $_ + ':' }) -join ' ') + '. Unlock them from the IanitorPE menu first, then open Boot repair again.' }
    $empty = New-IanitorLabel -Text $t -Dim
    $empty.MaximumSize = New-Object System.Drawing.Size(840, 0)
    $panel.Controls.Add($empty)
} else {
    foreach ($i in $Installs) {
        $card = New-IanitorCard -Width 836 -Height 112
        $title = New-IanitorLabel -Text ('{0} on {1}' -f $i.Name, $i.Letter) -Heading
        $title.ForeColor = $IanitorTheme.Amber
        $title.Location = New-Object System.Drawing.Point(14, 8)
        $card.Controls.Add($title)
        $info = New-IanitorLabel -Text ('Version {0}   Disk {1} ({2}), {3} GB' -f $i.Version, $i.Disk, $i.Style, $i.SizeGb) -Dim
        $info.Location = New-Object System.Drawing.Point(14, 32)
        $card.Controls.Add($info)
        $espL = New-IanitorLabel -Text (Format-BootPartText $i $Firmware) -Dim
        $espL.Location = New-Object System.Drawing.Point(14, 52)
        $card.Controls.Add($espL)
        # 310: the red saved-session banner for this Windows, above its buttons
        $by0 = 76
        $ban = $null
        try { $ban = New-IanitorSavedSessionBanner -Root $i.Letter -Width 800 } catch { }
        if ($ban) {
            $ban.Location = New-Object System.Drawing.Point(14, $by0); $card.Controls.Add($ban)
            $by0 += $ban.GetPreferredSize((New-Object System.Drawing.Size(800, 0))).Height + 6
            $card.Height = $by0 + 36
        }

        $rb = New-IanitorButton -Text 'Rebuild boot files' -Width 160 -Height 28
        $rb.Location = New-Object System.Drawing.Point(14, $by0)
        $rb.Tag = $i
        # 1560A: UEFI (EFI partition) and BIOS / MBR (active partition); the reason when it cannot be done is the tooltip
        $rPlan = Get-BfRebuildPlan $i $Firmware
        $rb.Enabled = [bool]$rPlan.Ok
        if (-not $rPlan.Ok) { (New-Object System.Windows.Forms.ToolTip).SetToolTip($rb, [string]$rPlan.Why) }
        $rb.Add_Click({
            $it = $this.Tag
            $msg = Get-BfRebuildMessage $it $Firmware
            $r =[System.Windows.Forms.MessageBox]::Show($msg, 'Boot repair', 'YesNo', 'Question')
            if ($r -ne 'Yes') { Write-FixLog 'rebuild: cancelled'; return }
            if (-not (Confirm-BfSession $it 'rebuild')) { return }
            [void](Invoke-Rebuild $it); Save-LogToStick
        })
        $card.Controls.Add($rb)

        $cb = New-IanitorButton -Text 'Repair disk' -Width 120 -Height 28
        $cb.Location = New-Object System.Drawing.Point(184, $by0)
        $cb.Tag = $i
        $cb.Add_Click({
            $it = $this.Tag
            $msg = "Repair the file system on $($it.Letter)?`r`n`r`n" +
                   "Windows' check tool (chkdsk) will fix errors on this drive. It can move damaged files into a folder named FOUND.000, and some files can be lost. This cannot be undone. If the disk is failing, first copy your files to another disk.`r`n`r`n" +
                   'It can take hours. Do not stop it. Its progress shows in this window. Leave the window open until it says it is done.'
            # 2602B: LiberNT's chkdsk deletes a damaged file instead of repairing it: say so first
            if (-not $DryRun -and (Get-Command Test-IanitorChkdskDeletesFiles -ErrorAction SilentlyContinue) -and (Test-IanitorChkdskDeletesFiles)) {
                $msg = (Get-IanitorChkdskDeleteWarning) + "`r`n`r`n" + $msg }
            $r = [System.Windows.Forms.MessageBox]::Show($msg, 'Boot repair', 'YesNo', 'Question')
            if ($r -ne 'Yes') { Write-FixLog 'check disk: cancelled'; return }
            # chkdsk /f writes to the Windows drive itself
            if (-not (Confirm-BfSession $it 'check disk')) { return }
            [void](Start-BfChkdsk $it); Save-LogToStick
        })
        $card.Controls.Add($cb)
        $panel.Controls.Add($card)
    }
    if ($Locked.Count) {
        $lk = New-IanitorLabel -Text ('Also locked (BitLocker): ' + (($Locked | ForEach-Object { $_ + ':' }) -join ' ') + '. Unlock it from the IanitorPE menu to see if Windows is on it.') -Dim
        $lk.MaximumSize = New-Object System.Drawing.Size(840, 0)
        $panel.Controls.Add($lk)
    }
}

# ---- firmware boot entries card (553A: below the Windows cards, above What was done) ----

function New-BfIconImg([string]$Kind, [int]$Size = 16, $Color = $null) {
    # small line icons for the buttons (an icon on everything; same style as the section icons)
    if (-not $Color) { $Color = $IanitorTheme.Text }
    $bmp = New-Object System.Drawing.Bitmap($Size, $Size)
    $g = [System.Drawing.Graphics]::FromImage($bmp); $g.SmoothingMode = 'AntiAlias'
    $pen = New-Object System.Drawing.Pen($Color, 1.6)
    $k = $Size / 16.0
    $L = { param($a, $b, $c, $d) $g.DrawLine($pen, [float]($a * $k), [float]($b * $k), [float]($c * $k), [float]($d * $k)) }
    switch ($Kind) {
        'up'      { & $L 8 14 8 2; & $L 3 7 8 2; & $L 13 7 8 2 }
        'down'    { & $L 8 2 8 14; & $L 3 9 8 14; & $L 13 9 8 14 }
        'power'   { $g.DrawArc($pen, [float](3 * $k), [float](3 * $k), [float](10 * $k), [float](10 * $k), -50, 280); & $L 8 1 8 8 }
        'trash'   { $g.DrawRectangle($pen, [float](4 * $k), [float](5 * $k), [float](8 * $k), [float](9 * $k)); & $L 2 4 14 4; & $L 6 2 10 2; & $L 7 7 7 12; & $L 9 7 9 12 }
        'next'    { & $L 4 3 10 8; & $L 10 8 4 13; & $L 4 13 4 3; & $L 12 3 12 13 }
        'info'    { $g.DrawEllipse($pen, [float](1.5 * $k), [float](1.5 * $k), [float](13 * $k), [float](13 * $k)); & $L 8 7 8 12; & $L 8 4.5 8 5 }
        'restore' { $g.DrawArc($pen, [float](3 * $k), [float](3 * $k), [float](10 * $k), [float](10 * $k), 200, 280); & $L 3 3 3.5 7; & $L 3.5 7 7.5 6.5 }
        'undo'    { $g.DrawArc($pen, [float](4 * $k), [float](4 * $k), [float](10 * $k), [float](8 * $k), 180, 200); & $L 4 8 2 5; & $L 4 8 7 6 }
        'apply'   { & $L 2.5 8.5 6.5 12.5; & $L 6.5 12.5 13.5 3.5 }
        'chip'    {
            $g.DrawRectangle($pen, [float](4 * $k), [float](4 * $k), [float](8 * $k), [float](8 * $k))
            foreach ($v in @(6, 8, 10)) { & $L $v 1 $v 4; & $L $v 12 $v 15; & $L 1 $v 4 $v; & $L 12 $v 15 $v }
        }
    }
    $pen.Dispose(); $g.Dispose()
    return $bmp
}

function New-BfButton([string]$Text, [string]$Icon, [int]$Width, [switch]$Amber) {
    $b = New-IanitorButton -Text $Text -Width $Width -Height 28
    $col = $IanitorTheme.Text
    if ($Amber) { $col = $IanitorTheme.Amber; $b.FlatAppearance.BorderColor = $IanitorTheme.Amber; $b.ForeColor = $IanitorTheme.Amber; $b.Font = $IanitorTheme.UiFontBold }
    $b.Image = New-BfIconImg $Icon 16 $col
    $b.ImageAlign = 'MiddleLeft'; $b.TextImageRelation = 'ImageBeforeText'
    $b.Padding = New-Object System.Windows.Forms.Padding(6, 0, 4, 0)
    return $b
}

function Update-EbList {
    # rows from the plan: what the firmware will hold after Apply; pending changes in amber, deletions in red
    $lv = $script:EbLv
    if (-not $lv) { return }
    $keep = $null
    if ($lv.SelectedItems.Count) { $keep = [int]$lv.SelectedItems[0].Tag }
    $script:EbMute = $true
    $lv.BeginUpdate(); $lv.Items.Clear()
    $s = $script:Eb.State; $pl = $script:Eb.Plan
    $rows = New-Object System.Collections.Generic.List[int]
    foreach ($n in $pl.Order) { $rows.Add($n) }
    foreach ($e in $script:Eb.List) { if (-not $rows.Contains($e.Number)) { $rows.Add($e.Number) } }
    $pos = 0
    foreach ($n in $rows) {
        $e = Get-EbEntry $n
        if (-not $e) { continue }
        $del = $pl.Delete.Contains($n)
        $inOrder = $pl.Order.Contains($n)
        $p = '-'
        if ($inOrder -and -not $del) { $pos++; $p = [string]$pos }
        $flags = New-Object System.Collections.Generic.List[string]
        foreach ($f in $e.Flags) { if ($f -ne 'off') { $flags.Add((Get-EfiFlagText $f)) } }
        $act = $true; if ($pl.Active.ContainsKey($n)) { $act = [bool]$pl.Active[$n] }
        if (-not $act) { $flags.Insert(0, 'off') }
        if ($del) { $flags.Insert(0, 'TO BE DELETED') }
        if ($pl.Next -eq $n) { $flags.Insert(0, 'next start') }
        $it = New-Object System.Windows.Forms.ListViewItem($p)
        [void]$it.SubItems.Add((Get-EfiEntryTitle $e))
        [void]$it.SubItems.Add($e.Where)
        [void]$it.SubItems.Add($e.FileText)
        [void]$it.SubItems.Add(($flags -join ', '))
        $it.Tag = $n
        $changed = $false
        if ($e.Option -and -not $e.Option.Error -and $act -ne [bool]$e.Option.Active) { $changed = $true }
        if ($inOrder -and $s.Order.IndexOf($n) -ne $pl.Order.IndexOf($n)) { $changed = $true }
        if (($pl.Next -eq $n) -ne ($s.Next -eq $n)) { $changed = $true }
        if ($del) { $it.ForeColor = $IanitorTheme.Bad }
        elseif ($changed) { $it.ForeColor = $IanitorTheme.Amber }
        elseif ($e.Flags -contains 'stale' -or $e.Flags -contains 'missing' -or $e.Flags -contains 'unreadable') { $it.ForeColor = $IanitorTheme.Warn }
        elseif (-not $act -or -not $inOrder) { $it.ForeColor = $IanitorTheme.TextDim }
        [void]$lv.Items.Add($it)
        if ($null -ne $keep -and $keep -eq $n) { $it.Selected = $true }
    }
    $lv.EndUpdate()
    $script:EbMute = $false
    Update-EbButtons
}

function Update-EbButtons {
    $b = $script:EbBtn
    if (-not $b) { return }
    $ops = Get-EfiPlanChanges $script:Eb.State $script:Eb.Plan
    $b.Apply.Text = $(if ($ops.Count) { 'Apply ' + $ops.Count + $(if ($ops.Count -eq 1) { ' change...' } else { ' changes...' }) } else { 'Apply...' })
    $b.Apply.Enabled = ($ops.Count -gt 0)
    $b.Undo.Enabled = ($ops.Count -gt 0)
    $sel = $null
    if ($script:EbLv.SelectedItems.Count) { $sel = [int]$script:EbLv.SelectedItems[0].Tag }
    $tip = $script:EbTip
    foreach ($k in @('Up', 'Down', 'Active', 'Delete', 'Next', 'Details')) { $b[$k].Enabled = $false; $tip.SetToolTip($b[$k], '') }
    $b.Active.Text = 'Turn off'; $b.Delete.Text = 'Delete'; $b.Next.Text = 'Boot from this next time only'
    # WinForms shows no tooltip on a greyed button (VM round 3 Dec), so the reason is also written under the buttons
    $whys = New-Object System.Collections.Generic.List[string]
    try {
        if ($null -eq $sel) { return }
        Set-EbButtonsFor $b $sel $tip $whys
    } finally {
        if ($script:EbWhy) { $script:EbWhy.Text = $(if ($whys.Count) { ($whys | Select-Object -Unique) -join '  ' } else { '' }) }
    }
}

function Set-EbButtonsFor($b, $sel, $tip, $whys) {
    $pl = $script:Eb.Plan; $e = Get-EbEntry $sel
    $del = $pl.Delete.Contains($sel)
    $i = $pl.Order.IndexOf($sel)
    $b.Details.Enabled = $true
    $b.Up.Enabled = ($i -gt 0 -and -not $del)
    $b.Down.Enabled = ($i -ge 0 -and $i -lt ($pl.Order.Count - 1) -and -not $del)
    if ($e -and $e.Option -and -not $e.Option.Error -and -not $del) {
        $act = [bool]$pl.Active[$sel]
        $b.Active.Text = $(if ($act) { 'Turn off' } else { 'Turn on' })
        $why = $(if ($act) { Test-EfiGuard $script:Eb.State $sel 'off' } else { '' })
        $b.Active.Enabled = (-not $why); if ($why) { $tip.SetToolTip($b.Active, $why); $whys.Add($why) }
    }
    if ($del) { $b.Delete.Text = 'Keep entry'; $b.Delete.Enabled = $true }
    else {
        $why = Test-EfiGuard $script:Eb.State $sel 'delete'
        $b.Delete.Enabled = (-not $why); if ($why) { $tip.SetToolTip($b.Delete, $why); $whys.Add($why) }
    }
    if ($pl.Next -eq $sel) { $b.Next.Text = 'Remove one-time start';$b.Next.Enabled = $true }
    else {
        $b.Next.Enabled = ($i -ge 0 -and -not $del)
        if ($i -lt 0) { $t = 'Only an entry in the boot order can be picked for the next start.'; $tip.SetToolTip($b.Next, $t); $whys.Add($t) }
    }
}

function Show-EbDetails {
    if (-not $script:EbLv.SelectedItems.Count) { return }
    $e = Get-EbEntry ([int]$script:EbLv.SelectedItems[0].Tag)
    $t = $e.Name + '   ' + (Get-EfiEntryTitle $e) + "`r`n`r`n"
    if ($e.Option) {
        $o = $e.Option
        $t += ('Attributes: 0x{0:X8} ({1}{2})' -f $o.Attributes, $(if ($o.Active) { 'on' } else { 'off' }), $(if ($o.Hidden) { ', hidden' } else { '' })) + "`r`n"
        $t += 'Where: ' + $e.Where + "`r`n"
        if ($e.FileText) { $t += 'File: ' + $e.FileText + "`r`n" }
        $hd = @($o.Nodes | Where-Object { $_.Kind -eq 'hd' })[0]
        if ($hd -and $hd.Guid) { $t += 'Partition GUID: ' + $hd.Guid + "`r`n" }
        $t += "`r`nDevice path:`r`n" + $o.PathText + "`r`n"
        if ($o.OptionalData) { $t += "`r`nExtra data: " + $o.OptionalData.Length + ' bytes' + $(if ($o.IsWindows) { ' (Windows Boot Manager: points into the BCD)' } else { '' }) + "`r`n" }
        if ($o.Error) { $t += "`r`nCannot be read (" + $o.Error + ")`r`n" }
    }
    $t += "`r`nFlags: " + $(if ($e.Flags.Count) { Get-EfiFlagText $e.Flags } else { 'none' })
    [void][System.Windows.Forms.MessageBox]::Show($t, 'Firmware boot entry', 'OK', 'Information')
}

function Invoke-EbApply {
    $s = $script:Eb.State; $pl = $script:Eb.Plan
    $ops = Get-EfiPlanChanges $s $pl
    if (-not $ops.Count) { return }
    $msg = "Change the PC's firmware boot entries?`r`n`r`n" + (Format-EfiPlanText $s $pl) + "`r`n`r`n" +
           'The current entries are saved first. "Restore from a backup..." puts them back. Without an IanitorPE stick, Boot repair asks you where to keep the copy. ' +
           'Warning: after a wrong change, some PCs do not start. Press Yes only if you are sure.'
    $r = [System.Windows.Forms.MessageBox]::Show($msg, 'Boot repair - firmware boot entries', 'YesNo', 'Warning')
    if ($r -ne 'Yes') { Write-FixLog 'firmware entries: cancelled'; return }
    $dry = ($DryRun -or $Sample)
    $live = $false; try { $live = [bool](Test-IanitorLive) } catch { $live = $false }
    if (-not $dry -and -not $live) {
        Write-FixLog 'firmware entries: refused outside a live Ianitor system (use -DryRun on a normal Windows PC)'
        [void][System.Windows.Forms.MessageBox]::Show('Firmware boot entries can only be changed from a live Ianitor system. Nothing was written.', 'Boot repair', 'OK', 'Warning'); return
    }
    Write-FixLog ('firmware entries: ' + (($ops | ForEach-Object { $_.Text }) -join '; ') + $(if ($Sample) { ' (made-up PC: nothing is written)' } else { '' }))
    # 555B: backup first - the boot order and every entry this change touches
    $touch = @($ops | Where-Object { $null -ne $_.Number } | ForEach-Object { Format-EbBootName $_.Number })
    if ($dry) { Write-FixLog ('(dry run) would save the old entries to ' + $script:Eb.BackupDir) }
    else {
        try {
            if (-not (Set-EbKeptDir)) { Write-FixLog 'firmware entries: stopped, nothing changed'; return }
            $p = Save-EfiBackup (ConvertTo-EfiBackup $s 'before-change' $script:Eb.Pc $touch) $script:Eb.BackupDir; Write-FixLog ('old entries saved: ' + $p)
        }
        catch {
            Write-FixLog ('could not save the old entries: ' + $_.Exception.Message + ' - nothing changed')
            [void][System.Windows.Forms.MessageBox]::Show('The backup could not be saved, so nothing was changed. Check that the stick or the drive you picked is plugged in and has free space, then try again.', 'Boot repair', 'OK', 'Error'); return
        }
    }
    # bcdedit's ids for the entries (550C); on a live system without bcdedit.exe (LiberNT / 2607A2), write UEFI variables
    # directly via SetFirmwareEnvironmentVariableExW instead of failing.
    $needMap = [bool](@($ops | Where-Object { $_.Op -ne 'active' }).Count)
    $hasBcd = Test-Path -LiteralPath (Join-Path $Sys 'bcdedit.exe')
    $direct = $false
    $map = @{}
    if ($needMap) {
        if (-not $hasBcd -and -not $Sample) {
            $direct = $true
            Write-FixLog 'firmware entries: bcdedit.exe is not on this live system; writing UEFI firmware variables directly'
        } else {
            $m = $null
            if ($Sample) { $m = [pscustomobject]@{ Ok = $false; Error = 'made-up PC'; Map = @{} } } else { $m = Get-EfiBcdMap -State $s }
            if ($m.Ok) { $map = $m.Map }
            elseif ($dry) {
                Write-FixLog ('(dry run) bcdedit ids not read (' + $m.Error + '); shown as {id of Boot####}')
                foreach ($n in $s.Order) { $map[$n] = '{id of ' + (Format-EbBootName $n) + '}' }
            } else {
                Write-FixLog ('bcdedit and the firmware do not agree: ' + $m.Error)
                [void][System.Windows.Forms.MessageBox]::Show($m.Error, 'Boot repair - nothing changed', 'OK', 'Warning'); return
            }
        }
    }
    $runner = { param($Exe, [string[]]$ArgList) if ($dry) { Write-FixLog ('> ' + $Exe + ' ' + ($ArgList -join ' ')); Write-FixLog '  (dry run: not started)'; 0 } else { Invoke-Logged $Exe $ArgList } }
    $fail = Invoke-EfiPlanChanges -State $s -Ops $ops -Map $map -Runner $runner -DryRun:$dry -Direct:$direct -Log { param($t) Write-FixLog $t }
    if ($dry) { Write-FixLog 'firmware entries: dry run done, nothing written'; Save-LogToStick; return }
    # read back what the firmware really holds now
    $want = $pl
    Read-EbFirmware
    $diff = @()
    # VM round 3 Dec 16:10: @(...) around it wrapped the returned list as ONE item, so an empty read-back counted as a
    # difference ("Not everything was taken ... System.Collections.Generic.List`1[System.String]")
    if ($script:Eb.State.Ok) { $diff = [string[]](Compare-EfiPlanResult $want $script:Eb.State) }
    foreach ($f in $fail) { Write-FixLog ('  failed: ' + $f) }
    Write-EbListToLog 'firmware entries now:'
    if (-not $fail.Count -and -not $diff.Count) { Write-FixLog 'firmware entries: read back, all as asked' }
    else {
        foreach ($d in $diff) { Write-FixLog ('  read back: ' + $d) }
        [void][System.Windows.Forms.MessageBox]::Show(('The PC did not accept every change:' + "`r`n`r`n" + ((@($fail) + $diff) -join "`r`n") + "`r`n`r`nThe list now shows what the PC holds. To go back, use `"Restore from a backup...`"."), 'Boot repair', 'OK', 'Warning')
    }
    Update-EbCard; Save-LogToStick
}

function Invoke-EbRestore {
    # VM round 3 Dec 16:21: piped straight on, the returned list went down the pipe as ONE item, so every backup
    # became one "pick" and the restore read all files' hex joined (ToByte: "Could not find any recognizable digits")
    $bk = Get-EfiBackups $script:Eb.BackupDir
    $all = @($bk | Where-Object { $_.Pc -eq $script:Eb.Pc })
    if (-not $Sample -and -not (Find-StickRoot) -and -not $script:BfKeep) {
        # no stick: the copies from before a restart are in the folder that was picked then
        $p = [string](Select-IanitorFolder -Owner $form -Title 'Where is the copy of the firmware boot entries?' -Note 'No IanitorPE stick was found. Pick the folder that you chose when the copy was made. Press Cancel to use the copy from this session.' -NoX)
        if ($p) { $bk = Get-EfiBackups $p; $all = @($bk | Where-Object { $_.Pc -eq $script:Eb.Pc }); $script:BfKeep = $p; $script:Eb.BackupDir = $p }
    }
    if (-not $all.Count) { [void][System.Windows.Forms.MessageBox]::Show(('No backup of this PC''s firmware entries in ' + $script:Eb.BackupDir + '.'), 'Restore', 'OK', 'Information'); return }
    $dlg = New-IanitorForm -Title 'Restore firmware boot entries' -Width 520 -Height 300
    $dlg.MinimumSize = [System.Drawing.Size]::Empty; $dlg.ClientSize = New-Object System.Drawing.Size(520, 300)
    $lb0 = New-IanitorLabel -Text ('Backups of this PC (' + $script:Eb.Pc + '), newest first:') ; $lb0.Location = New-Object System.Drawing.Point(16, 14); $dlg.Controls.Add($lb0)
    $lst = New-Object System.Windows.Forms.ListBox
    $lst.Location = New-Object System.Drawing.Point(16, 40); $lst.Size = New-Object System.Drawing.Size(488, 200)
    $lst.BackColor = $IanitorTheme.SlateDark; $lst.ForeColor = $IanitorTheme.Text; $lst.BorderStyle = 'FixedSingle'
    foreach ($b in $all) { [void]$lst.Items.Add(('{0}   {1}   {2} entr{3}' -f $b.Taken, $(if ($b.Kind -eq 'full') { 'as the PC came in' } else { 'before a change' }), $b.Count, $(if ($b.Count -eq 1) { 'y' } else { 'ies' }))) }
    $lst.SelectedIndex = 0
    $dlg.Controls.Add($lst)
    $ok = New-BfButton 'Restore...' 'restore' 120 -Amber; $ok.Location = New-Object System.Drawing.Point(254, 254); $ok.DialogResult = 'OK'; $dlg.Controls.Add($ok)
    $no = New-BfButton 'Cancel' 'undo' 120; $no.Location = New-Object System.Drawing.Point(384, 254); $no.DialogResult = 'Cancel'; $dlg.Controls.Add($no)
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $no
    if ($dlg.ShowDialog() -ne 'OK' -or $lst.SelectedIndex -lt 0) { return }
    $pick = $all[$lst.SelectedIndex]
    $names = New-Object System.Collections.Generic.List[string]
    foreach ($en in @($pick.Data.Entries)) {
        $o = ConvertFrom-EfiLoadOption (ConvertFrom-EbHex ([string]$en.Hex))
        $names.Add('  ' + $en.Name + '  ' + $(if ($o.Error) { '(broken, skipped)' } else { $o.Description }))
    }
    $ord = ''
    if ($pick.Data.BootOrder) { $ord = ((ConvertFrom-EfiBootOrder (ConvertFrom-EbHex ([string]$pick.Data.BootOrder))) | ForEach-Object { Format-EbBootName $_ }) -join ', ' }
    $msg = "Write these entries back exactly as saved on " + $pick.Taken + "?`r`n`r`n" + ($names -join "`r`n") + "`r`n`r`nBoot order: " + $ord +
           "`r`n`r`nEntries made after the backup stay. The entries as they are now are saved first. After a wrong change, some PCs do not start."
    if ([System.Windows.Forms.MessageBox]::Show($msg, 'Restore firmware boot entries', 'YesNo', 'Warning') -ne 'Yes') { Write-FixLog 'restore: cancelled'; return }
    $dry = ($DryRun -or $Sample)
    $live = $false; try { $live = [bool](Test-IanitorLive) } catch { $live = $false }
    if (-not $dry -and -not $live) {
        Write-FixLog 'restore: refused outside a live Ianitor system (use -DryRun on a normal Windows PC)'
        [void][System.Windows.Forms.MessageBox]::Show('Firmware boot entries can only be restored from a live Ianitor system. Nothing was written.', 'Boot repair', 'OK', 'Warning'); return
    }
    Write-FixLog ('restore from ' + $pick.Path)
    if (-not $dry) {
        try {
            if (-not (Set-EbKeptDir)) { Write-FixLog 'restore: stopped, nothing restored'; return }
            $p = Save-EfiBackup (ConvertTo-EfiBackup $script:Eb.State 'full' $script:Eb.Pc) $script:Eb.BackupDir; Write-FixLog ('entries before the restore saved: ' + $p)
        }
        catch { Write-FixLog ('could not save the entries first: ' + $_.Exception.Message + ' - nothing restored'); return }
    }
    $fail = Restore-EfiBackup -Backup $pick.Data -DryRun:$dry -Log { param($t) Write-FixLog $t }
    foreach ($f in $fail) { Write-FixLog ('  ' + $f) }
    if (-not $dry) { Read-EbFirmware; Update-EbCard; Write-EbListToLog 'firmware entries now:' }
    Write-FixLog $(if ($fail.Count) { 'restore: done with problems (above)' } elseif ($dry) { 'restore: dry run, nothing written' } else { 'restore: done' })
    Save-LogToStick
}

function Update-EbCard {
    if ($script:EbStatus -and $script:Eb.State -and $script:Eb.State.Ok) { $script:EbStatus.Text = Format-EbStatusText }
    if ($script:Eb.Plan) { Update-EbList }
}

$fwCard = New-IanitorCard -Width 836 -Height 74
$fwIcon = New-Object System.Windows.Forms.PictureBox
$fwIcon.Size = New-Object System.Drawing.Size(22, 22); $fwIcon.Location = New-Object System.Drawing.Point(12, 8)
$fwIcon.Image = New-BfIconImg 'chip' 22 $IanitorTheme.Amber; $fwIcon.BackColor = [System.Drawing.Color]::Transparent
$fwCard.Controls.Add($fwIcon)
$fwTitle = New-IanitorLabel -Text "Firmware boot entries (the PC's own boot menu)" -Heading
$fwTitle.ForeColor = $IanitorTheme.Amber
$fwTitle.Location = New-Object System.Drawing.Point(40, 9)
$fwCard.Controls.Add($fwTitle)
$fwMsg = ''
if ($script:EbLoaded) { $fwMsg = 'Not in this build: ' + $script:EbLoaded }
elseif ($Firmware -eq 'BIOS' -and -not $Sample) { $fwMsg = 'This PC started in BIOS mode: it has no firmware boot entries.' }
else {
    Read-EbFirmware
    if (-not $script:Eb.State.Ok) { $fwMsg = $script:Eb.State.ErrorText; Write-FixLog ('firmware entries: ' + $fwMsg) }
    else { Write-EbListToLog 'firmware entries:' }
}
if ($fwMsg) {
    $fwL = New-IanitorLabel -Text $fwMsg -Dim
    $fwL.MaximumSize = New-Object System.Drawing.Size(800, 0)
    $fwL.Location = New-Object System.Drawing.Point(14, 38)
    $fwCard.Controls.Add($fwL)
} else {
    $script:EbStatus = New-IanitorLabel -Text (Format-EbStatusText) -Dim
    $script:EbStatus.Location = New-Object System.Drawing.Point(14, 36)
    $fwCard.Controls.Add($script:EbStatus)
    $lv = New-Object System.Windows.Forms.ListView
    $lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.HideSelection = $false; $lv.MultiSelect = $false
    $lv.BackColor = $IanitorTheme.SlateDark; $lv.ForeColor = $IanitorTheme.Text; $lv.BorderStyle = 'FixedSingle'
    $lv.Font = $IanitorTheme.UiFont; $lv.HeaderStyle = 'Nonclickable'
    foreach ($c in @(@('#', 28), @('Entry', 160), @('Where it points', 232), @('File', 138), @('Flags', 232))) { [void]$lv.Columns.Add($c[0], $c[1]) }
    $lv.Location = New-Object System.Drawing.Point(14, 58); $lv.Size = New-Object System.Drawing.Size(808, 150)
    $script:EbLv = $lv
    $script:EbTip = New-Object System.Windows.Forms.ToolTip
    $fwCard.Controls.Add($lv)
    $script:EbBtn = @{
        Up = (New-BfButton 'Up' 'up' 70); Down = (New-BfButton 'Down' 'down' 84); Active = (New-BfButton 'Turn off' 'power' 104)
        Delete = (New-BfButton 'Delete' 'trash' 92); Next = (New-BfButton 'Boot from this next time only' 'next' 240)
        Details = (New-BfButton 'Details' 'info' 92); Restore = (New-BfButton 'Restore from a backup...' 'restore' 196)
        Undo = (New-BfButton 'Undo all changes' 'undo' 150); Apply = (New-BfButton 'Apply...' 'apply' 170 -Amber)
    }
    $x = 14
    foreach ($k in @('Up', 'Down', 'Active', 'Delete', 'Next')) { $script:EbBtn[$k].Location = New-Object System.Drawing.Point($x, 216); $x += $script:EbBtn[$k].Width + 8; $fwCard.Controls.Add($script:EbBtn[$k]) }
    $x = 14
    foreach ($k in @('Details', 'Restore', 'Undo', 'Apply')) { $script:EbBtn[$k].Location = New-Object System.Drawing.Point($x, 250); $x += $script:EbBtn[$k].Width + 8; $fwCard.Controls.Add($script:EbBtn[$k]) }
    $script:EbBtn.Up.Add_Click({ $n = [int]$script:EbLv.SelectedItems[0].Tag; if (Move-EfiPlanEntry $script:Eb.Plan $n -1) { Update-EbList } })
    $script:EbBtn.Down.Add_Click({ $n = [int]$script:EbLv.SelectedItems[0].Tag; if (Move-EfiPlanEntry $script:Eb.Plan $n 1) { Update-EbList } })
    $script:EbBtn.Active.Add_Click({ $n = [int]$script:EbLv.SelectedItems[0].Tag; $script:Eb.Plan.Active[$n] = -not [bool]$script:Eb.Plan.Active[$n]; Update-EbList })
    $script:EbBtn.Delete.Add_Click({
        $n = [int]$script:EbLv.SelectedItems[0].Tag
        if ($script:Eb.Plan.Delete.Contains($n)) { [void]$script:Eb.Plan.Delete.Remove($n) }
        else { $script:Eb.Plan.Delete.Add($n); if ($script:Eb.Plan.Next -eq $n) { $script:Eb.Plan.Next = $script:Eb.State.Next; if ($script:Eb.Plan.Next -eq $n) { $script:Eb.Plan.Next = $null } } }
        Update-EbList
    })
    $script:EbBtn.Next.Add_Click({
        $n = [int]$script:EbLv.SelectedItems[0].Tag
        if ($script:Eb.Plan.Next -eq $n) { $script:Eb.Plan.Next = $null } else { $script:Eb.Plan.Next = $n }
        Update-EbList
    })
    $script:EbBtn.Details.Add_Click({ Show-EbDetails })
    $script:EbBtn.Restore.Add_Click({ Invoke-EbRestore })
    $script:EbBtn.Undo.Add_Click({ $script:Eb.Plan = New-EfiPlan $script:Eb.State; Update-EbList })
    $script:EbBtn.Apply.Add_Click({ Invoke-EbApply })
    $lv.Add_SelectedIndexChanged({ if (-not $script:EbMute) { Update-EbButtons } })
    $lv.Add_DoubleClick({ Show-EbDetails })
    $script:EbWhy = New-IanitorLabel -Text '' -Dim
    $script:EbWhy.MaximumSize = New-Object System.Drawing.Size(808, 0)
    $script:EbWhy.Location = New-Object System.Drawing.Point(14, 284)
    $fwCard.Controls.Add($script:EbWhy)
    $fwCard.Height = 312
    if ($Sample -and $RenderPng) { $script:Eb.Plan.Delete.Add(4); $script:Eb.Plan.Active[1] = $false }   # the picture shows two clicks waiting
    Update-EbList
    if ($Sample -and $lv.Items.Count -gt 2) { $lv.Items[$(if ($RenderPng) { 2 } else { 1 })].Selected = $true }   # the picture: the start entry, greyed buttons + why
}
if ($fwMsg) { $fwCard.Height = 38 + 22 * [Math]::Max(1, [Math]::Ceiling($fwMsg.Length / 95)) + 10 }
$panel.Controls.Add($fwCard)

# a bar between the cards and the log: drag it to give the log more room (Erlend, VM round 3 Dec: "these log windows
# are not resizable. They need to be, at least vertically"); a taller window gives the room to the log
$split = New-Object System.Windows.Forms.Panel
$split.Cursor = [System.Windows.Forms.Cursors]::HSplit
$split.BackColor = $IanitorTheme.Slate
$split.Add_Paint({
    param($s, $e)
    $pen = New-Object System.Drawing.Pen($IanitorTheme.LineSoft, 2)
    $cx = [int]($s.Width / 2); $cy = [int]($s.Height / 2)
    $e.Graphics.DrawLine($pen, ($cx - 24), $cy, ($cx + 24), $cy)
    $pen.Dispose()
})
$form.Controls.Add($split)

$logHead = New-IanitorLabel -Text 'What was done' -Heading
$form.Controls.Add($logHead)

$script:LogBox = New-Object System.Windows.Forms.TextBox
$LogBox.Multiline = $true
$LogBox.ReadOnly = $true
$LogBox.ScrollBars = 'Vertical'
$LogBox.BackColor = $IanitorTheme.SlateDark
$LogBox.ForeColor = $IanitorTheme.Text
$LogBox.BorderStyle = 'FixedSingle'
$LogBox.Font = (New-Object System.Drawing.Font('Consolas', 9))
$form.Controls.Add($LogBox)
foreach ($l in $script:EarlyLog) { $LogBox.AppendText($l + "`r`n") }
$script:EarlyLog.Clear()
Write-FixLog ('found: ' + $(if ($Installs.Count) { ($Installs | ForEach-Object { $_.Name + ' on ' + $_.Letter }) -join ', ' } else { 'no Windows' }))

$credit = New-IanitorCredit -Text "Built on Windows' own bcdboot, chkdsk and bcdedit."
$form.Controls.Add($credit)

# 1559A: the disk check runs in this window; its progress line, then its plain verdict and "Show the full report"
$script:BfRunPanel = New-Object System.Windows.Forms.Panel
$script:BfRunPanel.BackColor = $IanitorTheme.SlateRise; $script:BfRunPanel.Visible = $false
$script:BfRunText = New-IanitorLabel -Text ''
$script:BfRunText.Location = New-Object System.Drawing.Point(10, 8)
$script:BfRunPanel.Controls.Add($script:BfRunText)
$script:BfRunBtn = New-IanitorButton -Text 'Show the full report' -Width 170 -Height 28
$script:BfRunBtn.Visible = $false
$script:BfRunBtn.Add_Click({ Open-BfReport })
$script:BfRunPanel.Controls.Add($script:BfRunBtn)
$form.Controls.Add($script:BfRunPanel)
# 1851A: the "What was done" text with the private details hidden, for a forum or a bug report
$script:BfHideBtn = New-IanitorButton -Text 'Copy, details hidden' -Width 170 -Height 24
$script:BfHideBtn.Add_Click({ $r = Copy-IanitorMasked -Text $LogBox.Text; Write-FixLog $r.Text })
$form.Controls.Add($script:BfHideBtn)
$script:BfTimer = New-Object System.Windows.Forms.Timer
$script:BfTimer.Interval = 1000
$script:BfTimer.Add_Tick({ Update-BfChkdsk })

# the cards keep the height the bar gives them; the log takes the rest; the credit sits at the bottom in full
# (at 1024x768 its second line was cut off)
$script:PanelH = 410
function Set-BfLayout {
    $cw = $form.ClientSize.Width; $ch = $form.ClientSize.Height
    if ($cw -lt 200 -or $ch -lt 200) { return }
    $credit.MaximumSize = New-Object System.Drawing.Size(($cw - 40), 0)
    $cy = $ch - $credit.GetPreferredSize((New-Object System.Drawing.Size(($cw - 40), 0))).Height - 8
    $rh = 0; if ($script:BfRunPanel -and $script:BfRunPanel.Visible) { $rh = 38 }   # 1559A: the disk check's line, between the cards and the log
    $max = $cy - 92 - 8 - 26 - 60 - 8 - $rh    # the log box keeps at least 60 px
    $ph = [Math]::Max(150, [Math]::Min($script:PanelH, $max))
    $panel.Size = New-Object System.Drawing.Size(($cw - 36), $ph)
    $split.Location = New-Object System.Drawing.Point(18, (92 + $ph)); $split.Size = New-Object System.Drawing.Size(($cw - 36), 8)
    if ($rh) {
        $script:BfRunPanel.Location = New-Object System.Drawing.Point(18, (92 + $ph + 8)); $script:BfRunPanel.Size = New-Object System.Drawing.Size(($cw - 36), 34)
        $script:BfRunBtn.Location = New-Object System.Drawing.Point(($cw - 36 - $script:BfRunBtn.Width - 4), 3)
        $script:BfRunText.MaximumSize = New-Object System.Drawing.Size(($cw - 36 - $script:BfRunBtn.Width - 24), 0)
    }
    $logHead.Location = New-Object System.Drawing.Point(20, (92 + $ph + 8 + $rh))
    $script:BfHideBtn.Location = New-Object System.Drawing.Point(($cw - 20 - $script:BfHideBtn.Width), (92 + $ph + 8 + $rh - 1))
    $ly = 92 + $ph + 8 + $rh + 26
    $LogBox.Location = New-Object System.Drawing.Point(20, $ly)
    $LogBox.Size = New-Object System.Drawing.Size(($cw - 40), [Math]::Max(40, $cy - 8 - $ly))
    $credit.Location = New-Object System.Drawing.Point(22, $cy)
}
$script:SplitFrom = $null
$split.Add_MouseDown({ param($s, $e) if ($e.Button -eq 'Left') { $script:SplitFrom = @([System.Windows.Forms.Control]::MousePosition.Y, $panel.Height) } })
$split.Add_MouseMove({
    param($s, $e)
    if ($null -eq $script:SplitFrom -or $e.Button -ne 'Left') { return }
    $script:PanelH = $script:SplitFrom[1] + ([System.Windows.Forms.Control]::MousePosition.Y - $script:SplitFrom[0])
    Set-BfLayout
})
$split.Add_MouseUp({ $script:SplitFrom = $null; $script:PanelH = $panel.Height })
$form.Add_Resize({ Set-BfLayout })
$form.Add_FormClosing({ param($s, $e) if (-not (Confirm-IanitorChkdskClose $script:BfChk)) { $e.Cancel = $true } })
Set-BfLayout

# an error in the window is logged and shown in a bar at its foot, never in .NET's own box (IanitorCommon.ps1)
Register-IanitorErrorCatch -Tool 'bootfix' -Form $form -RenderPng $RenderPng

if ($RenderPng) {
    $form.ShowInTaskbar = $false
    $form.Opacity = 0
    $form.Add_Shown({
        if ($Sample) { $panel.ScrollControlIntoView($fwCard) }   # the picture is about the firmware card
        $bmp = New-Object System.Drawing.Bitmap($form.ClientSize.Width, $form.ClientSize.Height)
        $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $form.ClientSize.Width, $form.ClientSize.Height)))
        $bmp.Save($RenderPng, [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
        $form.Close()
    })
    [void]$form.ShowDialog()
    "wrote $RenderPng"
    return
}

if ($Sample) { $form.Add_Shown({ $panel.ScrollControlIntoView($fwCard) }) }   # -Sample is for trying the firmware card
[void]$form.ShowDialog()
Save-LogToStick
