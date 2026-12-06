<#
  Run-IanitorVm.ps1 - one Hyper-V run: Ianitor's test PE (the engine's boot.wim, Run-Round2.ps1) as the stick's shared
  WinPE; its menu offers Cairo, Setup from an ISO FILE (Mount-DiskImage, else diskpart), and W11PPI's folder install.
  Run ELEVATED (one UAC prompt). Its own VM and folder; W11PPI's w11ppi-stick-test VM is not touched.
  1. a 40 GB dynamic VHDX becomes the "stick": W11PPI's New-UsbStick.ps1 -AllowVirtualDisk builds it from the LTSC ISO
  2. the shared WinPE (boot partition \w11ppi\boot.wim) is replaced by Ianitor's boot.wim
  3. data partition: \iso\<the ISO>, \iso\autounattend.xml (W11PPI's, from win\<name>\), \iso\oem\ (W11PPI's $OEM$ content)
     plus \iso\oem\$1\Deploy\IANITOR-ISO-ROUTE-MARKER.txt. The win\<name>\ marker is NOT written, so the marker on C: can
     only come through Setup's /m option.
  4. VM ianitor-test: generation 2, Secure Boot ON (Windows template), TPM, 6 GB, stick first, empty 80 GB disk; vmconnect opens.
     COM1 goes on \\.\pipe\<VmName>-com1 (1837B), where a developer build's test agent answers (dev\Invoke-IanitorAgent.ps1)
  In the PE, menu choice 2 (ianitor-isotest.cmd) attaches the ISO and runs <ISO>\setup.exe /unattend:... /m:... ; log on the
  stick in \ianitor-test\log.txt. Run log: <Dev.VmRoot>\run.log.
  5. (212A, 1 Dec 2026) the engine's stick parts (<OutputDir>\stick\ianitor: PEroxide engine + source, ClamAV + source +
     freshclam.conf) go onto the data partition, then the stick's OWN freshclam fetches the signatures (76C), starting
     from the host's copy of the last round's (<WorkDir>\cache\clamav-db, so only the diffs are downloaded). NON-FATAL.
  -Remove deletes the VM and <Dev.VmRoot> but KEEPS os.vhdx (the throwaway Windows installed on it survives
  rebuilds; Erlend's rule: minimise VM reinstalls, 1 Dec). -RemoveWindows with -Remove deletes os.vhdx too.
  Places: dev\ianitor-dev-settings.json (216A), through IanitorDev.ps1.
  -BuilderStick (301): boots what a USER gets instead of the W11PPI stick: a 8 GB VHDX written like a USB stick by the
  ADK's own MakeWinPEMedia /UFD from the engine's media folder (<WorkDir>\adkpe\media, which holds the stick files
  since 300), or with -FromIso the engine's ISO (<OutputDir>\<IsoName>) as the VM's DVD. Run -Remove first.
#>
param([switch]$Remove, [switch]$RemoveWindows, [switch]$NoPause, [switch]$Logs, [switch]$Override, [switch]$BuilderStick, [switch]$FromIso)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'IanitorDev.ps1')
$name = $IdVmName
$root = $IdVmRoot

# 1 Dec (Erlend: "Those closed VM windows turns invisible. We need a better way to round them off"): a closed vmconnect
# window leaves its process running, hidden (four of them held ~0.4 GB). This script is elevated like the consoles it
# started, so it closes every old console for this VM before it does anything else and before it opens a new one.
function Close-OldConsoles {
    $old = @(Get-CimInstance Win32_Process -Filter "Name='vmconnect.exe'" -ErrorAction SilentlyContinue |
             Where-Object { $_.CommandLine -match ('\b' + [regex]::Escape($name) + '\b') })
    foreach ($p in $old) { Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue }
    if ($old.Count) { Write-Host ("Closed {0} old console window(s) for {1}." -f $old.Count, $name) }
}
Close-OldConsoles

function Add-TestScripts([string]$Data) {
    # Erlend 4 Dec 17:10: "as automated as possible". The VM round's per-part scripts (dev\vm-tests\p1.cmd ...) go to
    # <stick>\t, so in the PE he types only E:\t\p1. Dev rounds only: the engine never ships them. NON-FATAL.
    $from = Join-Path $PSScriptRoot 'vm-tests'
    if (-not (Test-Path -LiteralPath $from)) { Write-Host ('No VM test scripts (' + $from + ')') -ForegroundColor Yellow; return }
    $to = Join-Path $Data 't'
    New-Item -ItemType Directory -Force -Path $to | Out-Null
    $copied = New-Object System.Collections.Generic.List[string]
    foreach ($f in (Get-ChildItem -LiteralPath $from -File | Where-Object { $_.Extension -in '.cmd', '.ps1', '.txt' })) {
        if ($f.Extension -eq '.ps1') {   # never put a non-parsing script on the stick
            $perr = $null
            [void][System.Management.Automation.Language.Parser]::ParseInput([IO.File]::ReadAllText($f.FullName), [ref]$null, [ref]$perr)
            if ($perr.Count) { Write-Host ("SKIP {0}: does not parse ({1})" -f $f.Name, $perr[0].Message) -ForegroundColor Yellow; continue }
        }
        Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $to $f.Name) -Force
        $copied.Add($f.Name)
    }
    Write-Host ('VM test scripts copied to {0}: {1}' -f $to, ($copied -join ', '))
}

# Logs live OUTSIDE vmtest (1 Dec 2026): -Remove deletes vmtest, and the 19:56 round took logs-172858 and its crash dump
# with it. Save-StickLogs copies the stick's \ianitorpe\logs to vmlogs\logs-<date-time><tag>; the VM must be off.
$logRoot = $IdLogRoot
function Save-StickLogs([string]$Tag) {
    $stick = Join-Path $root 'stick.vhdx'
    # a -BuilderStick round boots the builder's own stick instead (3 Dec 2026: test rounds use the builder's output)
    if (-not (Test-Path $stick)) { $stick = Join-Path $root 'builder-stick.vhdx' }
    if (-not (Test-Path $stick)) { return $null }
    $to = Join-Path $logRoot ('logs-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + $Tag)
    $disk = Mount-VHD -Path $stick -ReadOnly -Passthru | Get-Disk
    try {
        $src = @(Get-Partition -DiskNumber $disk.Number | Where-Object { $_.DriveLetter } |
                 ForEach-Object { "$($_.DriveLetter):\ianitorpe\logs" } | Where-Object { Test-Path $_ })[0]
        if (-not $src) { Write-Host 'No \ianitorpe\logs on the stick.' -ForegroundColor Yellow; return $null }
        New-Item -ItemType Directory -Force -Path $to | Out-Null
        Copy-Item (Join-Path $src '*') $to -Recurse -Force
    } finally { Dismount-VHD -Path $stick }
    return $to
}

if ($Logs) {
    # -Logs: turn the test VM off (it is a throwaway test PE; used when it has frozen), mount the stick read-only and copy
    # the logs the panel writes to it every 30 s (\ianitorpe\logs) to vmlogs\logs-<date-time>, then print the checks
    # (Show-IanitorLogs.ps1). The VM stays, turned off.
    $to = Join-Path $logRoot ('logs-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
    New-Item -ItemType Directory -Force -Path $to | Out-Null
    # before turning it off: the VM's own screen (Cairo's clock in the corner says whether the PE still ran) and Hyper-V's
    # numbers. 28 Nov: the panel's logs stopped reaching the stick 10 min after boot while Erlend was away; was it frozen?
    $vm = Get-VM -Name $name -ErrorAction SilentlyContinue
    if ($vm) {
        ("host time {0}`r`nstate {1}  uptime {2}  CPU {3} %  memory demand {4:N0} MB  assigned {5:N0} MB  heartbeat {6}" -f
            (Get-Date -Format 'HH:mm:ss'), $vm.State, $vm.Uptime, $vm.CPUUsage, ($vm.MemoryDemand / 1MB), ($vm.MemoryAssigned / 1MB), $vm.Heartbeat) |
            Set-Content (Join-Path $to 'vm-state.txt') -Encoding UTF8
        try {
            $ns = 'root\virtualization\v2'
            $cs = Get-CimInstance -Namespace $ns -ClassName Msvm_ComputerSystem -Filter "ElementName='$name'"
            $sd = Get-CimAssociatedInstance -InputObject $cs -ResultClassName Msvm_VirtualSystemSettingData |
                  Where-Object { $_.VirtualSystemType -eq 'Microsoft:Hyper-V:System:Realized' }
            $svc = Get-CimInstance -Namespace $ns -ClassName Msvm_VirtualSystemManagementService
            $w = 1024; $h = 768
            $r = Invoke-CimMethod -InputObject $svc -MethodName GetVirtualSystemThumbnailImage -Arguments @{ TargetSystem = $sd; WidthPixels = [uint16]$w; HeightPixels = [uint16]$h }
            Add-Type -AssemblyName System.Drawing
            $bmp = New-Object System.Drawing.Bitmap $w, $h, ([System.Drawing.Imaging.PixelFormat]::Format16bppRgb565)
            $bd = $bmp.LockBits((New-Object System.Drawing.Rectangle 0, 0, $w, $h), 'WriteOnly', $bmp.PixelFormat)
            for ($y = 0; $y -lt $h; $y++) { [Runtime.InteropServices.Marshal]::Copy([byte[]]$r.ImageData, $y * $w * 2, [IntPtr]($bd.Scan0.ToInt64() + $y * $bd.Stride), $w * 2) }
            $bmp.UnlockBits($bd); $bmp.Save((Join-Path $to 'vm-screen.png'), [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
            Write-Host "VM screen saved: $(Join-Path $to 'vm-screen.png')"
        } catch { Write-Host ('VM screen not saved: ' + $_.Exception.Message) -ForegroundColor Yellow }
        Stop-VM -Name $name -TurnOff -Force -ErrorAction SilentlyContinue
    }
    $got = Save-StickLogs ''
    if ($got) {
        # one folder per round: the screen + state files written above go in beside the stick's logs
        if ($got -ne $to) {
            foreach ($f in @(Get-ChildItem $to -File)) { Move-Item $f.FullName $got -Force }
            Remove-Item $to -Recurse -Force -ErrorAction SilentlyContinue
        }
        Write-Host "Logs copied to $got"
        try { & (Join-Path $PSScriptRoot 'Show-IanitorLogs.ps1') -Path $got } catch { Write-Host ('Show-IanitorLogs failed: ' + $_.Exception.Message) -ForegroundColor Yellow }
    }
    if (-not $NoPause) { Write-Host 'Press Enter to close this window.'; [void](Read-Host) }
    return
}
if ($Override) {
    # dev loop: push the repo's current pe\panel\*.ps1 / *.cmd to the stick's \ianitorpe\override\, where the PE's ianitor-override.ps1
    # overlays them at boot - panel/script tweaks WITHOUT a PE rebuild (needs the override mechanism baked once first). Turns
    # the VM off (to mount the VHD r/w), copies, and starts it again. Menu-XML regen is not pushed yet - that rides a rebuild
    # until -Override learns to generate Roda's AppConfig.xml (a host-only follow-up; the PE already picks it up if present).
    $stick = Join-Path $root 'stick.vhdx'
    $test = $IdPanel
    if (-not (Test-Path $stick)) { Write-Host "no $stick - run a full build first (Run-Round2.ps1)" -ForegroundColor Red; return }
    $vm = Get-VM -Name $name -ErrorAction SilentlyContinue
    if ($vm -and $vm.State -ne 'Off') { Write-Host 'Turning the VM off to update the stick ...'; Stop-VM -Name $name -TurnOff -Force }
    $disk = Mount-VHD -Path $stick -Passthru | Get-Disk
    try {
        $data = @(Get-Partition -DiskNumber $disk.Number | Where-Object { $_.DriveLetter } |
                  ForEach-Object { "$($_.DriveLetter):\" } | Where-Object { Test-Path (Join-Path $_ 'w11ppi\stick.id') })[0]
        if (-not $data) { throw 'data partition (w11ppi\stick.id) not found on the stick' }
        $ov = Join-Path $data 'ianitorpe\override'
        New-Item -ItemType Directory -Force -Path $ov | Out-Null
        $copied = @()
        foreach ($f in (Get-ChildItem $test -File | Where-Object { $_.Extension -in '.ps1', '.cmd' })) {
            if ($f.Extension -eq '.ps1') {   # never push a non-parsing script to the stick
                $perr = $null
                [void][System.Management.Automation.Language.Parser]::ParseInput([IO.File]::ReadAllText($f.FullName), [ref]$null, [ref]$perr)
                if ($perr.Count) { Write-Host ("SKIP {0}: does not parse ({1})" -f $f.Name, $perr[0].Message) -ForegroundColor Yellow; continue }
            }
            Copy-Item $f.FullName (Join-Path $ov $f.Name) -Force
            $copied += $f.Name
        }
        Write-Host ("Override pushed to {0}:`r`n  {1}" -f $ov, ($copied -join ', '))
        # the VM test scripts ride along, so a fixed p<N>.cmd needs no rebuild either
        try { Add-TestScripts $data } catch { Write-Host ('VM TEST SCRIPTS NOT COPIED: ' + $_.Exception.Message) -ForegroundColor Yellow }
    } finally { Dismount-VHD -Path $stick }
    if (Get-VM -Name $name -ErrorAction SilentlyContinue) {
        # the stick first, every time (1 Dec: os.vhdx's Windows Boot Manager moves itself to the front whenever the VM's
        # Windows has run, and the PE test then boots Windows instead - "superannoying")
        try {
            $stickDrive = Get-VMHardDiskDrive -VMName $name | Where-Object Path -like '*stick.vhdx'
            if ($stickDrive) { Set-VMFirmware -VMName $name -FirstBootDevice $stickDrive; Write-Host 'Boot order: the stick first.' }
        } catch { Write-Host ('Could not set the stick first: ' + $_.Exception.Message) -ForegroundColor Yellow }
        Start-VM -Name $name
        Start-Process vmconnect.exe -ArgumentList 'localhost', $name | Out-Null
        Write-Host "VM $name started with the override."
    } else { Write-Host "No VM $name yet - run Run-Round2.ps1 to create it." -ForegroundColor Yellow }
    if (-not $NoPause) { Write-Host 'Press Enter to close this window.'; [void](Read-Host) }
    return
}
$iso = [string]$IdDev.InstallIso
$repo = [string]$IdDev.W11ppiRepo
$peWimPath = $IdPeWim   # the engine's boot.wim (<WorkDir>\adkpe\media\sources\boot.wim)

function Add-StickParts([string]$Data) {
    # 212A: the engine's staged stick parts, then the stick's own freshclam. NON-FATAL: the PE boots without them.
    $from = Join-Path $IdStage 'ianitorpe'
    if (-not (Test-Path -LiteralPath $from)) { Write-Host ('No stick parts staged (' + $from + '): PEroxide dejunker and Virus scan will say their engine is missing.') -ForegroundColor Yellow; return }
    & robocopy.exe $from (Join-Path $Data 'ianitorpe') /E /NFL /NDL /NJH /NJS /NP | Out-Null
    if ($LASTEXITCODE -ge 8) { Write-Host ('STICK PARTS NOT COPIED (robocopy exit ' + $LASTEXITCODE + ')') -ForegroundColor Yellow; return }
    $mb = (Get-ChildItem (Join-Path $Data 'ianitorpe') -Recurse -File | Measure-Object Length -Sum).Sum / 1MB
    Write-Host ('Stick parts copied to {0}ianitor ({1:n0} MB): {2}' -f $Data, $mb, ((Get-ChildItem $from -Directory | ForEach-Object Name) -join ', '))
    $fc = Join-Path $Data 'ianitorpe\clamav\bin\freshclam.exe'
    if (-not (Test-Path -LiteralPath $fc)) { return }
    $db = Join-Path $Data 'ianitorpe\clamav\db'
    New-Item -ItemType Directory -Force -Path $db | Out-Null
    try {
        if (Test-Path -LiteralPath $IdClamDbCache) { & robocopy.exe $IdClamDbCache $db /E /NFL /NDL /NJH /NJS /NP | Out-Null }
        Write-Host ('{0} freshclam (the stick''s own) fetches the ClamAV signatures ...' -f (Get-Date -Format 'HH:mm:ss'))
        $conf = Join-Path $Data 'ianitorpe\clamav\conf\freshclam.conf'
        # PS 5.1: stderr through 2>&1 under 'Stop' would throw on freshclam's first warning line
        $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        & $fc ('--config-file=' + $conf) ('--datadir=' + $db) 2>&1 | ForEach-Object { Write-Host ('   ' + $_) }
        $code = $LASTEXITCODE; $ErrorActionPreference = $eap
        if ($code -ne 0) { Write-Host ('SIGNATURES NOT UPDATED (freshclam exit ' + $code + '): Virus scan will say so; its Update button can try again in the PE') -ForegroundColor Yellow }
        else {
            New-Item -ItemType Directory -Force -Path $IdClamDbCache | Out-Null
            & robocopy.exe $db $IdClamDbCache /MIR /NFL /NDL /NJH /NJS /NP | Out-Null
            Write-Host ('{0} signatures on the stick (host copy kept for the next round: {1})' -f (Get-Date -Format 'HH:mm:ss'), $IdClamDbCache)
        }
    } catch { Write-Host ('SIGNATURES NOT FETCHED: ' + $_.Exception.Message) -ForegroundColor Yellow }
}

function Assert-VmRoot {
    # 297: -Remove deletes this folder, so it must look like the VM folder of the dev settings and nothing bigger:
    # a full path, not a drive root, at least two levels deep, a leaf name with "vm" in it (the example: <work>\vmtest)
    $full = $null; try { $full = [IO.Path]::GetFullPath($root) } catch { }
    $leaf = $(if ($full) { Split-Path -Leaf $full.TrimEnd([char]92) } else { '' })
    $depth = $(if ($full) { @($full.TrimEnd([char]92).Split([char]92) | Where-Object { $_ }).Count } else { 0 })
    if (-not $full -or $root -notmatch '^[A-Za-z]:' -or $depth -lt 3 -or $leaf -notmatch '(?i)vm') {
        throw ("Dev.VmRoot '" + $root + "' does not look like a VM folder (full path, 2+ folders deep, 'vm' in its name): nothing removed")
    }
}
function Assert-VhdDisk($Disk, [string]$Vhd) {
    # 297: the disk about to be written must really be this VHDX, never a real disk that got the same number
    $loc = [string]$Disk.Location
    if ($Disk.BusType -ne 'File Backed Virtual' -or [IO.Path]::GetFullPath($loc) -ne [IO.Path]::GetFullPath($Vhd)) {
        throw ("disk " + $Disk.Number + " is not " + $Vhd + " (bus " + $Disk.BusType + ", location " + $loc + "): nothing written")
    }
}

if ($Remove) {
    Assert-VmRoot
    if (Get-VM -Name $name -ErrorAction SilentlyContinue) { Stop-VM -Name $name -TurnOff -Force -ErrorAction SilentlyContinue }
    foreach ($v in @(Get-ChildItem $root -Filter *.vhdx -ErrorAction SilentlyContinue)) { Dismount-VHD -Path $v.FullName -ErrorAction SilentlyContinue }
    # the last round's logs are kept before the stick goes (1 Dec 2026: a -Remove took a crash dump with it)
    try { $kept = Save-StickLogs '-before-remove'; if ($kept) { Write-Host "Last round's logs kept in $kept" } }
    catch { Write-Host ('Logs not kept: ' + $_.Exception.Message) -ForegroundColor Yellow }
    if (Get-VM -Name $name -ErrorAction SilentlyContinue) { Remove-VM -Name $name -Force }
    $osDisk = Join-Path $root 'os.vhdx'
    # 297: errors are shown, and "Removed" is said only when the files are really gone
    if ($RemoveWindows -or -not (Test-Path -LiteralPath $osDisk)) {
        if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction Continue }
        if (Test-Path -LiteralPath $root) { Write-Host "NOT everything in $root could be removed (see the errors above)" -ForegroundColor Red }
        else { Write-Host "Removed $name and $root" }
    } else {
        Get-ChildItem -LiteralPath $root -Force | Where-Object { $_.FullName -ne $osDisk } |
            Remove-Item -Recurse -Force -ErrorAction Continue
        $left = @(Get-ChildItem -LiteralPath $root -Force | Where-Object { $_.FullName -ne $osDisk })
        if ($left.Count) { Write-Host ("NOT removed: " + (($left | ForEach-Object Name) -join ', ') + " (see the errors above)") -ForegroundColor Red }
        else { Write-Host "Removed $name and $root, kept $osDisk (the installed Windows; -Remove -RemoveWindows deletes it)" }
    }
    return
}

function Set-TestVmCom1 {
    # 1837B/1841C: COM1 on the host pipe \\.\pipe\<VmName>-com1 before the VM starts (Hyper-V takes it only while the VM
    # is off). A developer build's test agent answers there; dev\Invoke-IanitorAgent.ps1 is the host end. NON-FATAL.
    try {
        Set-VMComPort -VMName $name -Number 1 -Path ('\\.\pipe\' + $IdCom1Pipe)
        Write-Host ('COM1 -> \\.\pipe\' + $IdCom1Pipe + ' (dev\Invoke-IanitorAgent.ps1 -Op wait)')
    } catch { Write-Host ('COM1 NOT ON A PIPE: ' + $_.Exception.Message) -ForegroundColor Yellow }
}

function Start-TestVm($FirstBoot) {
    # the VM itself (as in step 4 below): generation 2, Secure Boot (Windows template), TPM, 4 GB, the kept os.vhdx
    $os = Join-Path $root 'os.vhdx'
    if (Test-Path -LiteralPath $os) { Write-Host "Reusing $os (the Windows installed on it is kept)" }
    else { New-VHD -Path $os -SizeBytes 80GB -Dynamic | Out-Null }
    New-VM -Name $name -Generation 2 -MemoryStartupBytes 4GB -VHDPath $os -SwitchName 'Default Switch' -Path $root | Out-Null
    Set-VMProcessor -VMName $name -Count 2
    Set-VMMemory -VMName $name -DynamicMemoryEnabled $false -StartupBytes 4GB
    $dev = & $FirstBoot
    Set-VMFirmware -VMName $name -EnableSecureBoot On -SecureBootTemplate MicrosoftWindows -FirstBootDevice $dev
    Set-VMKeyProtector -VMName $name -NewLocalKeyProtector
    Enable-VMTPM -VMName $name
    Set-VM -Name $name -CheckpointType Standard -AutomaticCheckpointsEnabled $false
    Set-TestVmCom1
    Start-VM -Name $name
    Start-Process vmconnect.exe -ArgumentList 'localhost', $name | Out-Null
}

if ($BuilderStick) {
    New-Item -ItemType Directory -Force -Path $root | Out-Null
    Start-Transcript -Path (Join-Path $root 'run.log') -Append | Out-Null
    try {
        if (Get-VM -Name $name -ErrorAction SilentlyContinue) { throw "a VM called $name already exists: run with -Remove first" }
        $freeGB = (Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory).AvailableMBytes / 1KB
        if ($freeGB -lt 4.5) { throw ("only {0:n1} GB available; the VM needs 4 GB" -f $freeGB) }
        if ($FromIso) {
            $isoName = $(if ($IdSettings.Output -and $IdSettings.Output.IsoName) { [string]$IdSettings.Output.IsoName } else { 'IanitorPE.iso' })
            $bIso = Join-Path ([string]$IdSettings.OutputDir) $isoName
            if (-not (Test-Path -LiteralPath $bIso)) { throw "no $bIso : build with the ISO ticked first (Run-Round2.ps1 -Iso, or the builder)" }
            Write-Host ("Booting the builder's ISO: {0} ({1:n0} MB)" -f $bIso, ((Get-Item $bIso).Length / 1MB))
            Start-TestVm { Add-VMDvdDrive -VMName $name -Path $bIso -Passthru }
        } else {
            $media = Join-Path $IdWork 'adkpe\media'
            if (-not (Test-Path -LiteralPath (Join-Path $media 'sources\boot.wim'))) { throw "no $media\sources\boot.wim : run a build first (Run-Round2.ps1)" }
            $bStick = Join-Path $root 'builder-stick.vhdx'
            if (Test-Path -LiteralPath $bStick) { throw "$bStick exists from an earlier run: run with -Remove first" }
            New-VHD -Path $bStick -SizeBytes 8GB -Dynamic | Out-Null
            $disk = Mount-VHD -Path $bStick -Passthru | Get-Disk
            try {
                Assert-VhdDisk $disk $bStick
                # the shape MakeWinPEMedia /UFD expects on a stick: MBR, one active FAT32 partition with a letter
                Initialize-Disk -Number $disk.Number -PartitionStyle MBR
                $part = New-Partition -DiskNumber $disk.Number -UseMaximumSize -IsActive -AssignDriveLetter
                Format-Volume -Partition $part -FileSystem FAT32 -NewFileSystemLabel 'IANITORPE' -Confirm:$false | Out-Null
                $letter = [string](Get-Partition -DiskNumber $disk.Number -PartitionNumber $part.PartitionNumber).DriveLetter
                if (-not ($letter -match '^[A-Za-z]$')) { throw 'the VHDX partition got no drive letter' }
                Assert-VhdDisk (Get-Disk -Number (Get-Partition -DriveLetter $letter).DiskNumber) $bStick
                # the ADK's own stick writer, as the engine runs it (paths only as variables, 287)
                $adkRoot = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\Assessment and Deployment Kit'
                try { $kits = (Get-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows Kits\Installed Roots' -ErrorAction Stop).KitsRoot10; if ($kits) { $adkRoot = Join-Path $kits 'Assessment and Deployment Kit' } } catch { }
                $bootex = $(if ($IdSettings.Output -and [string]$IdSettings.Output.BootSigning -eq '2023') { ' /bootex' } else { '' })
                $cmdFile = Join-Path $root 'makemedia-vm.cmd'
                [IO.File]::WriteAllText($cmdFile, ('@echo off' + "`r`n" + 'call "%IB_ADK%\Deployment Tools\DandISetEnv.bat" >nul' + "`r`n" + 'MakeWinPEMedia /UFD /F' + $bootex + ' "%IB_PE%" %IB_LETTER%:' + "`r`n"), [Text.Encoding]::ASCII)
                $env:IB_ADK = $adkRoot; $env:IB_PE = (Split-Path -Parent $media); $env:IB_LETTER = $letter
                Write-Host ("{0} MakeWinPEMedia /UFD{1} -> {2}: (the VHDX) ..." -f (Get-Date -Format 'HH:mm:ss'), $bootex, $letter)
                & cmd.exe /c $cmdFile
                if ($LASTEXITCODE -ne 0) { throw "MakeWinPEMedia /UFD failed (exit $LASTEXITCODE)" }
                $ok = Test-Path -LiteralPath ($letter + ':\ianitorpe\stick.id')
                Write-Host ('Builder stick written; \ianitorpe\stick.id ' + $(if ($ok) { 'is on it' } else { 'is MISSING (a build before 300?)' })) -ForegroundColor $(if ($ok) { 'Green' } else { 'Yellow' })
                try { Add-TestScripts ($letter + ':\') } catch { Write-Host ('VM TEST SCRIPTS NOT COPIED: ' + $_.Exception.Message) -ForegroundColor Yellow }
            } finally { Dismount-VHD -Path $bStick }
            Start-TestVm { Add-VMHardDiskDrive -VMName $name -Path $bStick -Passthru }
        }
        Write-Host "`nVM $name started from the builder's own output (Secure Boot on). The PE should start straight into Ianitor."
    } catch {
        Write-Host ("FAILED: " + $_.Exception.Message) -ForegroundColor Red
    } finally { Stop-Transcript | Out-Null }
    if (-not $NoPause) { Write-Host 'Press Enter to close this window.'; [void](Read-Host) }
    return
}

New-Item -ItemType Directory -Force -Path $root | Out-Null
Start-Transcript -Path (Join-Path $root 'run.log') -Append | Out-Null
try {
    if (Get-VM -Name $name -ErrorAction SilentlyContinue) { throw "a VM called $name already exists: run with -Remove first" }
    if (-not (Test-Path -LiteralPath $iso)) { throw "ISO not found: $iso" }
    $peWim = Get-Item -LiteralPath $peWimPath -ErrorAction SilentlyContinue
    if (-not $peWim) { throw "no $peWimPath : run Run-Round2.ps1 (the engine build) first" }
    Write-Host ("Ianitor WIM: {0} ({1:n0} MB, {2})" -f $peWim.FullName, ($peWim.Length / 1MB), $peWim.LastWriteTime)
    # the boot partition holds boot files (~0.1 GB) + this WIM; FAT32 file limit is 4 GB
    $bootGB = [int][Math]::Ceiling(($peWim.Length + 300MB) / 1GB)
    if ($bootGB -lt 1) { $bootGB = 1 }
    Write-Host "Boot partition: $bootGB GB"
    # "available" counts the standby cache too, which Windows hands back on demand (free alone undercounts it)
    $freeGB = (Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory).AvailableMBytes / 1KB
    Write-Host ("Available memory: {0:n1} GB" -f $freeGB)
    if ($freeGB -lt 4.5) { throw ("only {0:n1} GB available; the VM needs 4 GB: stop another VM or close something and run again" -f $freeGB) }

    # 1. the stick
    $stick = Join-Path $root 'stick.vhdx'
    if (Test-Path $stick) { throw "$stick exists from an earlier run: run with -Remove first" }
    New-VHD -Path $stick -SizeBytes 40GB -Dynamic | Out-Null
    $disk = Mount-VHD -Path $stick -Passthru | Get-Disk
    Write-Host "Stick VHDX mounted as disk $($disk.Number)"
    try {
        Assert-VhdDisk $disk $stick   # 297: New-UsbStick -Yes erases the disk number it is given
        # Ianitor's WinPE goes on as the shared WinPE, with the menu line "Ianitor - rescue and install Windows" (30 Nov)
        & (Join-Path $repo 'Tools\New-UsbStick.ps1') -Disk $disk.Number -Iso $iso -AllowVirtualDisk -Yes -BootSizeGB $bootGB -RescuePe $peWim.FullName
        if ($LASTEXITCODE -ne 0) { throw "New-UsbStick.ps1 failed (exit $LASTEXITCODE)" }
        $roots = @(Get-Partition -DiskNumber $disk.Number | Where-Object { $_.DriveLetter } | ForEach-Object { "$($_.DriveLetter):\" })
        $boot = @($roots | Where-Object { Test-Path (Join-Path $_ 'EFI\Microsoft\Boot\BCD') })[0]
        $data = @($roots | Where-Object { Test-Path (Join-Path $_ 'w11ppi\stick.id') })[0]
        if (-not $boot -or -not $data) { throw "boot or data partition not found on the stick ($($roots -join ', '))" }

        # 2. Ianitor is the shared WinPE (New-UsbStick -RescuePe put it there); check it is ours
        $shared = Join-Path $boot 'w11ppi\boot.wim'
        if ((Get-Item $shared).Length -ne $peWim.Length) { throw "the stick's shared WinPE is not Ianitor's ($shared)" }
        Write-Host ("Boot partition free after copy: {0:n0} MB" -f ((Get-Volume -DriveLetter $boot[0]).SizeRemaining / 1MB))

        # 3. the ISO route
        $win = @(Get-ChildItem (Join-Path $data 'win') -Directory)[0].FullName
        $isoDir = Join-Path $data 'iso'
        New-Item -ItemType Directory -Force -Path $isoDir | Out-Null
        Write-Host "Copying the ISO to $isoDir ..."
        Copy-Item -LiteralPath $iso -Destination $isoDir
        Copy-Item -LiteralPath (Join-Path $win 'autounattend.xml') -Destination (Join-Path $isoDir 'autounattend.xml')
        $oem = Join-Path $isoDir 'oem'
        New-Item -ItemType Directory -Force -Path $oem | Out-Null
        Copy-Item -Path (Join-Path $win 'sources\$OEM$\*') -Destination $oem -Recurse -Force
        $dep = Join-Path $oem '$1\Deploy'
        New-Item -ItemType Directory -Force -Path $dep | Out-Null
        Set-Content -LiteralPath (Join-Path $dep 'IANITOR-ISO-ROUTE-MARKER.txt') -Value ('written by Run-IanitorVm.ps1 ' + (Get-Date -Format s)) -Encoding ASCII
        Write-Host "Marker written to $dep"
        Get-ChildItem $isoDir | Format-Table Name, Length -AutoSize | Out-String | Write-Host

        # 5. the stick parts (212A) + the stick's own ClamAV signatures; never stops the round
        try { Add-StickParts $data } catch { Write-Host ('STICK PARTS NOT COPIED: ' + $_.Exception.Message) -ForegroundColor Yellow }
        try { Add-TestScripts $data } catch { Write-Host ('VM TEST SCRIPTS NOT COPIED: ' + $_.Exception.Message) -ForegroundColor Yellow }
    } finally { Dismount-VHD -Path $stick }

    # 4. the VM
    $os = Join-Path $root 'os.vhdx'
    if (Test-Path -LiteralPath $os) { Write-Host "Reusing $os (the Windows installed on it is kept)" }
    else { New-VHD -Path $os -SizeBytes 80GB -Dynamic | Out-Null }
    New-VM -Name $name -Generation 2 -MemoryStartupBytes 4GB -VHDPath $os -SwitchName 'Default Switch' -Path $root | Out-Null
    Set-VMProcessor -VMName $name -Count 2
    Set-VMMemory -VMName $name -DynamicMemoryEnabled $false -StartupBytes 4GB
    $stickDrive = Add-VMHardDiskDrive -VMName $name -Path $stick -Passthru
    Set-VMFirmware -VMName $name -EnableSecureBoot On -SecureBootTemplate MicrosoftWindows -FirstBootDevice $stickDrive
    Set-VMKeyProtector -VMName $name -NewLocalKeyProtector
    Enable-VMTPM -VMName $name
    Set-VM -Name $name -CheckpointType Standard -AutomaticCheckpointsEnabled $false
    Set-TestVmCom1
    Start-VM -Name $name
    $vc = Start-Process vmconnect.exe -ArgumentList 'localhost', $name -PassThru
    # it opened behind the other windows in every run (28 Nov): a fresh elevated window lands behind, and focus-stealing
    # prevention blocks AppActivate. Minimize-then-restore gives the window foreground rights, then
    # SetForegroundWindow/BringWindowToTop take (this script is elevated, same integrity as vmconnect).
    for ($i = 0; $i -lt 20 -and $vc.MainWindowHandle -eq 0; $i++) { Start-Sleep -Milliseconds 500; $vc.Refresh() }
    try {
        if (-not ('VmFg' -as [type])) {
            Add-Type -Namespace '' -Name VmFg -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool ShowWindow(System.IntPtr h, int c);
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool SetForegroundWindow(System.IntPtr h);
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool BringWindowToTop(System.IntPtr h);
'@
        }
        $h = $vc.MainWindowHandle
        if ($h -ne [IntPtr]::Zero) {
            [void][VmFg]::ShowWindow($h, 6)    # SW_MINIMIZE
            Start-Sleep -Milliseconds 150
            [void][VmFg]::ShowWindow($h, 9)    # SW_RESTORE
            [void][VmFg]::BringWindowToTop($h)
            [void][VmFg]::SetForegroundWindow($h)
        }
    } catch { }
    Write-Host "`nVM $name started (Secure Boot on). Pick the Ianitor line; the Ianitor test menu should open: 1 = Cairo, 2 = ISO route test."
    Write-Host 'Setup asks for the disk: pick the 80 GB one (the other disk is the stick).'
} catch {
    Write-Host ("FAILED: " + $_.Exception.Message) -ForegroundColor Red
} finally {
    Stop-Transcript | Out-Null
}
if (-not $NoPause) { Write-Host 'Press Enter to close this window.'; [void](Read-Host) }
