<#
  ianitor-bootfix.ps1 - Ianitor "Boot repair" (decision 30 Nov 2026, A): for a Windows that will not start.

  v1 does two things, each shown first and asked for:
    1. Rebuild boot files: Windows' own bcdboot writes fresh boot files for the chosen Windows to its EFI partition
       (bcdboot <W>:\Windows /s <S>: /f UEFI). Fixes the common "no boot device" / "boot configuration data missing"
       cases. Other entries in the boot menu stay. UEFI only in v1; BIOS/MBR machines are named, not repaired.
    2. Check disk: chkdsk <W>: /f /x in its own window (file-system errors on the Windows drive).
  Not in plain WinPE, so not used: bootrec and Startup Repair (WinRE only), sfc. Offline DISM repair is a later round
  (it needs a source that matches the broken Windows).

  Modes:
    (none)            the window
    -Probe            list what it finds, to the console
    -DryRun           the window, but the commands are only written to the log, never run
    -RenderPng <f>    draw the window to a PNG and exit
  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1 + IanitorCommon.ps1. Log: <stick>\ianitorpe\logs\
  ianitor-bootfix-<time>.txt (67A); X:\ when there is no stick, copied to the stick when it is found.
#>
[CmdletBinding()]
param(
    [switch]$Probe,
    [switch]$DryRun,
    [string]$RenderPng
)

$ErrorActionPreference = 'Stop'
# the shared helpers first: the stick rule (300) and the saved-session check (310) are needed before the window
. "$PSScriptRoot\IanitorTheme.ps1"
. "$PSScriptRoot\IanitorCommon.ps1"
$EspGuid = '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'
$Sys = Join-Path $env:SystemRoot 'System32'
# one naming for Ianitor's own logs (67A, Erlend 30 Nov): <stick>\ianitorpe\logs\ianitor-bootfix-<time>.txt, straight on
# the stick when it is there; X: otherwise, copied to the stick when it turns up (Save-LogToStick)
$LogStamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$LogName = 'ianitor-bootfix-' + $LogStamp + '.txt'
$LogFile = Join-Path $env:SystemDrive $LogName
if (-not (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT')) { $LogFile = Join-Path $env:TEMP $LogName }
$st0 = Find-IanitorStick
if ($st0) {
    try { New-Item -ItemType Directory -Force -Path "$st0\ianitorpe\logs" | Out-Null; $LogFile = "$st0\ianitorpe\logs\$LogName" } catch { }
}

function Write-FixLog([string]$Text) {
    $line = (Get-Date -Format 'HH:mm:ss') + ' ' + $Text
    try { Add-Content -Path $LogFile -Value $line -Encoding UTF8 } catch { }
    if ($script:LogBox) { $script:LogBox.AppendText($line + "`r`n") }
    if ($Probe) { Write-Host $line }
}

function Get-FirmwareMode {
    # WinPE says it in the registry (1 = BIOS, 2 = UEFI); a normal Windows has the firmware_type variable
    try {
        $v = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control' -Name PEFirmwareType -ErrorAction Stop).PEFirmwareType
        if ($v -eq 2) { return 'UEFI' } elseif ($v -eq 1) { return 'BIOS' }
    } catch { }
    if ($env:firmware_type -eq 'UEFI') { return 'UEFI' }
    if ($env:firmware_type) { return 'BIOS' }
    return 'unknown'
}

function Find-StickRoot {
    # 300: the shared rule (\ianitorpe\stick.id or \w11ppi\stick.id)
    return (Find-IanitorStick)
}

function Get-LockedDrives {
    # BitLocker volumes the PE cannot read yet (en-US manage-bde output, as the panel parses it)
    $exe = Join-Path $Sys 'manage-bde.exe'
    if (-not (Test-Path $exe)) { return @() }
    try { $out = (& $exe -status 2>&1 | Out-String) } catch { return @() }
    $locked = @(); $cur = $null
    foreach ($line in ($out -split "`r?`n")) {
        $m = [regex]::Match($line, '^\s*Volume\s+([A-Za-z]):')
        if ($m.Success) { $cur = $m.Groups[1].Value; continue }
        if ($cur -and $line -match 'Lock Status:\s*Locked') { $locked += $cur; $cur = $null }
    }
    return @($locked | Select-Object -Unique)
}

function Get-WindowsInstalls {
    # every drive with \Windows\System32\config\SYSTEM, except X: (this PE) and the stick
    $list = @()
    foreach ($l in [char[]]'CDEFGHIJKLMNOPQRSTUVWYZ') {
        $root = "$($l):"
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
        $list += [pscustomobject]@{ Letter = $root; Name = $name; Version = $ver; Disk = $(if ($disk) { $disk.Number } else { $null })
                                    Style = $style; SizeGb = $sizeGb; Esp = $esp }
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

function Invoke-Logged([string]$Exe, [string[]]$ArgList) {
    Write-FixLog ('> ' + $Exe + ' ' + ($ArgList -join ' '))
    if ($DryRun) { Write-FixLog '  (dry run: not started)'; return 0 }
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

function Save-OldBcd($i, [string]$EspLetter) {
    # 282: keep a copy of the old boot store (dual-boot entries, the default) before bcdboot rewrites it:
    # <stick>\ianitorpe\logs\bcd-before-<time>-<W>.bak, or beside the log when there is no stick
    $src = $EspLetter + ':\EFI\Microsoft\Boot\BCD'
    if (-not (Test-Path -LiteralPath $src)) { Write-FixLog ('no old boot store at ' + $src + ' (that may be why Windows does not start)'); return }
    $dir = Split-Path -Parent $LogFile
    $st = Find-StickRoot
    if ($st) { $dir = Join-Path $st 'ianitorpe\logs' }
    $dest = Join-Path $dir ('bcd-before-' + $LogStamp + '-' + $i.Letter.TrimEnd(':') + '.bak')
    if ($DryRun) { Write-FixLog ('(dry run) would copy the old boot store ' + $src + ' to ' + $dest); return }
    try {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        Copy-Item -LiteralPath $src -Destination $dest -Force -ErrorAction Stop
        Write-FixLog ('old boot store kept: ' + $dest + ' (to go back: copy it over \EFI\Microsoft\Boot\BCD on the EFI partition)')
    } catch {
        # the copy is a safety net, not the repair: go on, but say so
        Write-FixLog ('could not keep a copy of the old boot store: ' + $_.Exception.Message)
    }
}

function Invoke-Rebuild($i) {
    # bcdboot needs the EFI partition as a drive letter; give it one for the run and take it away after
    $esp = $i.Esp
    $letter = if ($esp.DriveLetter) { [string]$esp.DriveLetter } else { '' }
    $added = $false
    try {
        if (-not $letter) {
            if ($DryRun) { $letter = 'S'; Write-FixLog "(dry run) would give the EFI partition a drive letter, shown as S:" }
            else {
                Add-PartitionAccessPath -DiskNumber $esp.DiskNumber -PartitionNumber $esp.PartitionNumber -AssignDriveLetter -ErrorAction Stop
                $letter = [string](Get-Partition -DiskNumber $esp.DiskNumber -PartitionNumber $esp.PartitionNumber).DriveLetter
                $added = $true
                Write-FixLog "the EFI partition got drive letter $($letter):"
            }
        }
        if (-not $letter) { Write-FixLog 'could not give the EFI partition a drive letter: nothing done'; return $false }
        Save-OldBcd $i $letter
        $code = Invoke-Logged (Join-Path $Sys 'bcdboot.exe') @(($i.Letter + '\Windows'), '/s', ($letter + ':'), '/f', 'UEFI')
        if ($code -eq 0) { Write-FixLog ('boot files rebuilt for ' + $i.Letter + '. Restart without the stick to try it.') }
        else { Write-FixLog 'bcdboot reported an error (see above).' }
        return ($code -eq 0)
    } catch {
        Write-FixLog ('error: ' + $_.Exception.Message); return $false
    } finally {
        if ($added) {
            try { Remove-PartitionAccessPath -DiskNumber $esp.DiskNumber -PartitionNumber $esp.PartitionNumber -AccessPath ($letter + ':\') -ErrorAction Stop; Write-FixLog "drive letter $($letter): removed again" }
            catch { Write-FixLog ("could not remove drive letter $($letter): " + $_.Exception.Message) }
        }
    }
}

function Invoke-CheckDisk($i) {
    # long-running and it talks to the user (dismount), so it gets its own console window
    $argsLine = '/c start "Check disk ' + $i.Letter + '" "' + (Join-Path $Sys 'cmd.exe') + '" /k chkdsk ' + $i.Letter + ' /f /x'
    Write-FixLog ('> cmd.exe ' + $argsLine)
    if ($DryRun) { Write-FixLog '  (dry run: not started)'; return }
    Start-Process -FilePath (Join-Path $Sys 'cmd.exe') -ArgumentList $argsLine
    Write-FixLog ('chkdsk started in its own window for ' + $i.Letter)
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

$Firmware = Get-FirmwareMode
$Installs = @(Get-WindowsInstalls)
$Locked = @(Get-LockedDrives)

if ($Probe) {
    'Firmware: ' + $Firmware
    'Windows installs: ' + $Installs.Count
    foreach ($i in $Installs) { '  {0}  {1} {2}  disk {3} ({4}), {5} GB  |  {6}' -f $i.Letter, $i.Name, $i.Version, $i.Disk, $i.Style, $i.SizeGb, (Format-EspText $i) }
    if ($Locked.Count) { 'Locked BitLocker drives: ' + (($Locked | ForEach-Object { $_ + ':' }) -join ' ') }
    return
}

# --- UI ---   (IanitorTheme.ps1 and IanitorCommon.ps1 are loaded at the top)

Write-FixLog ("==== boot repair: firmware $Firmware, $($Installs.Count) Windows install(s)" + $(if ($DryRun) { ', DRY RUN' } else { '' }))

$form = New-IanitorForm -Title 'Ianitor - Boot repair' -Width 700 -Height 650

$header = New-IanitorHeader -Text 'Boot repair'
$header.Location = New-Object System.Drawing.Point(20, 16)
$form.Controls.Add($header)

$subText = 'For a Windows that will not start. Each step shows what it will do and asks first.'
if ($Firmware -eq 'UEFI') { $subText += ' This PC starts in UEFI mode.' }
elseif ($Firmware -eq 'BIOS') { $subText += ' This PC starts in BIOS mode: rebuilding boot files is not in this version yet.' }
$sub = New-IanitorLabel -Text $subText -Dim
$sub.MaximumSize = New-Object System.Drawing.Size(660, 0)
$sub.Location = New-Object System.Drawing.Point(22, 48)
$form.Controls.Add($sub)

$panel = New-Object System.Windows.Forms.FlowLayoutPanel
$panel.Location = New-Object System.Drawing.Point(18, 92)
$panel.Size = New-Object System.Drawing.Size(664, 300)
$panel.FlowDirection = 'TopDown'
$panel.WrapContents = $false
$panel.AutoScroll = $true
$panel.BackColor = $IanitorTheme.Slate
$form.Controls.Add($panel)

if ($Installs.Count -eq 0) {
    $t = 'No Windows found on any drive.'
    if ($Locked.Count) { $t += ' Locked BitLocker drive(s): ' + (($Locked | ForEach-Object { $_ + ':' }) -join ' ') + '. Unlock them from the IanitorPE menu first, then open Boot repair again.' }
    $empty = New-IanitorLabel -Text $t -Dim
    $empty.MaximumSize = New-Object System.Drawing.Size(640, 0)
    $panel.Controls.Add($empty)
} else {
    foreach ($i in $Installs) {
        $card = New-IanitorCard -Width 636 -Height 112
        $title = New-IanitorLabel -Text ('{0} on {1}' -f $i.Name, $i.Letter) -Heading
        $title.ForeColor = $IanitorTheme.Amber
        $title.Location = New-Object System.Drawing.Point(14, 8)
        $card.Controls.Add($title)
        $info = New-IanitorLabel -Text ('Version {0}   Disk {1} ({2}), {3} GB' -f $i.Version, $i.Disk, $i.Style, $i.SizeGb) -Dim
        $info.Location = New-Object System.Drawing.Point(14, 32)
        $card.Controls.Add($info)
        $espL = New-IanitorLabel -Text (Format-EspText $i) -Dim
        $espL.Location = New-Object System.Drawing.Point(14, 52)
        $card.Controls.Add($espL)
        # 310: the red saved-session banner for this Windows, above its buttons
        $by0 = 76
        $ban = $null
        try { $ban = New-IanitorSavedSessionBanner -Root $i.Letter -Width 600 } catch { }
        if ($ban) {
            $ban.Location = New-Object System.Drawing.Point(14, $by0); $card.Controls.Add($ban)
            $by0 += $ban.GetPreferredSize((New-Object System.Drawing.Size(600, 0))).Height + 6
            $card.Height = $by0 + 36
        }

        $rb = New-IanitorButton -Text 'Rebuild boot files' -Width 160 -Height 28
        $rb.Location = New-Object System.Drawing.Point(14, $by0)
        $rb.Tag = $i
        $rb.Enabled = ($Firmware -eq 'UEFI' -and $null -ne $i.Esp)
        $rb.Add_Click({
            $it = $this.Tag
            $msg = "Rebuild the boot files for $($it.Name) on $($it.Letter)?`r`n`r`n" +
                   "Runs: bcdboot $($it.Letter)\Windows /s <EFI partition> /f UEFI`r`n" +
                   "($(Format-EspText $it))`r`n`r`n" +
                   "Windows' own tool writes fresh boot files and a boot menu entry for this Windows. Other entries in the boot menu stay."
            $r = [System.Windows.Forms.MessageBox]::Show($msg, 'Boot repair', 'YesNo', 'Question')
            if ($r -ne 'Yes') { Write-FixLog 'rebuild: cancelled'; return }
            if (-not (Confirm-IanitorSavedSession -Root $it.Letter -Owner $form)) { Write-FixLog 'rebuild: cancelled (saved Windows session kept)'; return }
            [void](Invoke-Rebuild $it); Save-LogToStick
        })
        $card.Controls.Add($rb)

        $cb = New-IanitorButton -Text 'Check disk' -Width 120 -Height 28
        $cb.Location = New-Object System.Drawing.Point(184, $by0)
        $cb.Tag = $i
        $cb.Add_Click({
            $it = $this.Tag
            $msg = "Check and fix the file system on $($it.Letter)?`r`n`r`n" +
                   "Runs: chkdsk $($it.Letter) /f /x in its own window.`r`n`r`n" +
                   'It can take a long time on a big or damaged disk. Leave the window open until it says it is done.'
            $r = [System.Windows.Forms.MessageBox]::Show($msg, 'Boot repair', 'YesNo', 'Question')
            if ($r -ne 'Yes') { Write-FixLog 'check disk: cancelled'; return }
            # chkdsk /f writes to the Windows drive itself
            if (-not (Confirm-IanitorSavedSession -Root $it.Letter -Owner $form)) { Write-FixLog 'check disk: cancelled (saved Windows session kept)'; return }
            Invoke-CheckDisk $it; Save-LogToStick
        })
        $card.Controls.Add($cb)
        $panel.Controls.Add($card)
    }
    if ($Locked.Count) {
        $lk = New-IanitorLabel -Text ('Also locked (BitLocker): ' + (($Locked | ForEach-Object { $_ + ':' }) -join ' ') + '. Unlock from the IanitorPE menu to see a Windows on it.') -Dim
        $lk.MaximumSize = New-Object System.Drawing.Size(640, 0)
        $panel.Controls.Add($lk)
    }
}

$logHead = New-IanitorLabel -Text 'What was done' -Heading
$logHead.Location = New-Object System.Drawing.Point(20, 402)
$form.Controls.Add($logHead)

$script:LogBox = New-Object System.Windows.Forms.TextBox
$LogBox.Multiline = $true
$LogBox.ReadOnly = $true
$LogBox.ScrollBars = 'Vertical'
$LogBox.Location = New-Object System.Drawing.Point(20, 428)
$LogBox.Size = New-Object System.Drawing.Size(660, 160)
$LogBox.BackColor = $IanitorTheme.SlateDark
$LogBox.ForeColor = $IanitorTheme.Text
$LogBox.BorderStyle = 'FixedSingle'
$LogBox.Font = (New-Object System.Drawing.Font('Consolas', 9))
$form.Controls.Add($LogBox)
Write-FixLog ('found: ' + $(if ($Installs.Count) { ($Installs | ForEach-Object { $_.Name + ' on ' + $_.Letter }) -join ', ' } else { 'no Windows' }))

$credit = New-IanitorCredit -Text "Uses Windows' own bcdboot and chkdsk. UEFI machines in this version; BIOS/MBR and offline system-file repair come later."
$credit.MaximumSize = New-Object System.Drawing.Size(660, 0)
$credit.Location = New-Object System.Drawing.Point(22, 596)
$form.Controls.Add($credit)

if ($RenderPng) {
    $form.ShowInTaskbar = $false
    $form.Opacity = 0
    $form.Add_Shown({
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

[void]$form.ShowDialog()
Save-LogToStick
