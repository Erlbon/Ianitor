<#
  ianitor-check.ps1 - one-click checks inside the PE, so nothing has to be typed into the VM (Hyper-V gives WinPE no
  shared clipboard, and "Type clipboard text" did not type in the 30 Nov VM). Started from the panel's F8 test row
  "Run checks". Writes <stick>\ianitorpe\logs\ianitor-check-<time>.txt (else X:\); Run-IanitorVm.ps1 -Logs
  brings it home. READ-ONLY: changes nothing on any disk or boot menu.
  It never writes secrets: the key finder runs, but only "ran / failed" and its error text are kept, not its output.
#>
$ErrorActionPreference = 'Continue'
$sys = Join-Path $env:SystemRoot 'System32'
$web = Join-Path $env:SystemRoot 'Web\Ianitor'
$ps = Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })   # the running shell (rule of Get-IanitorPsExe, IanitorTheme.ps1)
$out = New-Object System.Collections.Generic.List[string]
function Add-Line([string]$t) { $out.Add($t); Write-Host $t }
function Add-Head([string]$t) { Add-Line ''; Add-Line ('== ' + $t) }

function Find-CheckStick {
    # 300: the panel's rule (Find-Stick in ianitor-menu.ps1): \ianitorpe\stick.id or \w11ppi\stick.id; never X: or a
    # network drive; C: last
    $drives = @()
    try { $drives = @([System.IO.DriveInfo]::GetDrives()) } catch { }
    $order = @($drives | Where-Object { $_.Name -notlike 'C*' }) + @($drives | Where-Object { $_.Name -like 'C*' })
    foreach ($d in $order) {
        try {
            $l = $d.Name.Substring(0, 1).ToUpper()
            if ($l -eq 'X' -or $d.DriveType -eq [System.IO.DriveType]::Network -or -not $d.IsReady) { continue }
            foreach ($m in @('ianitorpe\stick.id', 'w11ppi\stick.id')) { if ([System.IO.File]::Exists($d.Name + $m)) { return $l + ':' } }
        } catch { }
    }
    return $null
}
$stick = Find-CheckStick

Add-Line ('ianitor-check  ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
$bt = Join-Path $sys 'ianitor-build.txt'
if (Test-Path $bt) { Add-Line ('build: ' + (Get-Content $bt -TotalCount 1)) }
Add-Line ('stick data partition: ' + $(if ($stick) { $stick } else { 'not found' }))

Add-Head 'drives'
foreach ($l in [char[]]'CDEFGHIJKLMNOPQRSTUVWXYZ') {
    $r = "$($l):\"
    if (-not (Test-Path $r)) { continue }
    $marks = @()
    foreach ($p in @('ianitorpe\stick.id', 'w11ppi\stick.id', 'w11ppi\boot.wim', 'sources\boot.wim','EFI\Microsoft\Boot\BCD', 'EFI\Microsoft\Boot\memtest.efi', 'EFI\Microsoft\Boot\en-US\memtest.efi.mui', 'Windows\System32\ntoskrnl.exe')) {
        if (Test-Path (Join-Path $r $p)) { $marks += $p }
    }
    $fs = ''; try { $v = Get-Volume -DriveLetter $l -ErrorAction Stop; $fs = '{0} {1} {2:N1} GB' -f $v.FileSystemLabel, $v.FileSystem, ($v.Size / 1GB) } catch { }
    Add-Line ('{0}:  {1}  | {2}' -f $l, $fs, ($marks -join ', '))
}

Add-Head 'stick boot menu (read only)'
$bootPart = $null
# the panel's rule (Find-StickBootPart): the stick's own drive when it holds the boot menu (a builder stick,
# \sources\boot.wim), else a W11PPI boot partition (\w11ppi\boot.wim); never C: or X:
if ($stick -and (Test-Path "$stick\EFI\Microsoft\Boot\BCD") -and ((Test-Path "$stick\sources\boot.wim") -or (Test-Path "$stick\w11ppi\boot.wim"))) { $bootPart = $stick }
if (-not $bootPart) { foreach ($l in [char[]]'DEFGHIJKLMNOPQRSTUVWYZ') { if ((Test-Path "$($l):\EFI\Microsoft\Boot\BCD") -and (Test-Path "$($l):\w11ppi\boot.wim")) { $bootPart = "$($l):"; break } } }
if ($bootPart) {
    $bcd = Join-Path $sys 'bcdedit.exe'
    if (Test-Path -LiteralPath $bcd) {
        $r = & $bcd /store "$bootPart\EFI\Microsoft\Boot\BCD" /enum '{memdiag}' 2>&1 | Out-String
        Add-Line ("{memdiag} in the stick's menu (exit $LASTEXITCODE):")
        foreach ($ln in ($r.Trim() -split "`r?`n")) { Add-Line ('  ' + $ln) }
        $r = & $bcd /store "$bootPart\EFI\Microsoft\Boot\BCD" /enum '{bootmgr}' 2>&1 | Out-String
        Add-Line ("{bootmgr} (exit $LASTEXITCODE):")
        foreach ($ln in ($r.Trim() -split "`r?`n")) { Add-Line ('  ' + $ln) }
    } else {
        Add-Line 'bcdedit.exe is not on this live system; stick boot menu check skipped'
    }
} else { Add-Line 'the stick boot partition has NO drive letter (no stick drive with \EFI\Microsoft\Boot\BCD + \sources\boot.wim, no drive with \EFI\Microsoft\Boot\BCD + \w11ppi\boot.wim)' }

Add-Head 'keyboard'
$kbds = @(Get-ChildItem $sys -Filter 'kbd*.dll' -ErrorAction SilentlyContinue)
Add-Line ('layout DLLs in System32: ' + $kbds.Count + '; kbdno.dll ' + $(if (Test-Path (Join-Path $sys 'kbdno.dll')) { 'present' } else { 'MISSING' }) +
          '; kbdus.dll ' + $(if (Test-Path (Join-Path $sys 'kbdus.dll')) { 'present' } else { 'MISSING' }))
try { $pre = Get-ItemProperty 'HKCU:\Keyboard Layout\Preload' -ErrorAction Stop; Add-Line ('HKCU Preload: ' + (($pre.PSObject.Properties | Where-Object { $_.Name -match '^\d+$' } | ForEach-Object { $_.Name + '=' + $_.Value }) -join ', ')) } catch { Add-Line 'HKCU Preload: none' }
$kt = if ($stick) { Join-Path $stick 'ianitorpe\keyboard.txt' } else { $null }
Add-Line ('stick keyboard.txt: ' + $(if ($kt -and (Test-Path $kt)) { (Get-Content $kt | Where-Object { $_ -and $_ -notmatch '^#' }) -join ' ' } else { 'none (Norwegian default)' }))

Add-Head 'time zone'
try { $tz = Get-TimeZone; Add-Line ('zone: ' + $tz.Id + ' (UTC offset ' + $tz.BaseUtcOffset + ')') } catch { Add-Line ('zone: unreadable: ' + $_.Exception.Message) }
Add-Line ('local ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  UTC ' + ([DateTime]::UtcNow.ToString('yyyy-MM-dd HH:mm:ss')))
$tzk = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Time Zones'
Add-Line ('Time Zones registry key: ' + $(if (Test-Path $tzk) { @(Get-ChildItem $tzk).Count.ToString() + ' zones' } else { 'MISSING' }))

Add-Head 'Roda menu: entries with launch arguments'
$cfg = Join-Path $sys 'config\systemprofile\AppData\Roaming\Roda\AppConfig.xml'
if (Test-Path $cfg) {
    try {
        [xml]$x = Get-Content $cfg -Raw
        foreach ($a in $x.SelectNodes('//Application')) { if ($a.Target) { Add-Line ('{0}: Path={1} | Target={2}' -f $a.Name, $a.Path, $a.Target) } }
    } catch { Add-Line ('could not read: ' + $_.Exception.Message) }
} else { Add-Line "not found: $cfg" }

Add-Head 'running PowerShell command lines (powershell.exe and pwsh.exe)'
foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" -ErrorAction SilentlyContinue)) { Add-Line ('{0} {1}: {2}' -f $p.Name, $p.ProcessId, $p.CommandLine) }

Add-Head 'own tools (run headless)'
function Test-OwnTool([string]$File, [string[]]$ToolArgs, [switch]$Quiet) {
    $f = Join-Path $web $File
    if (-not (Test-Path $f)) { Add-Line "$File : not in this build"; return }
    $txt = & $ps -NoProfile -ExecutionPolicy Bypass -File $f @ToolArgs 2>&1 | Out-String
    $code = $LASTEXITCODE
    $errs = @($txt -split "`r?`n" | Where-Object { $_ -match '(?i)exception|error|cannot|not recognized|failed' })
    if ($Quiet) {
        # the key finder: its output holds keys, so keep only whether it ran and any error lines (no values)
        Add-Line ('{0} {1}: exit {2}, {3} lines of output (not kept: may hold keys)' -f $File, ($ToolArgs -join ' '), $code, (@($txt -split "`r?`n").Count))
    } else {
        Add-Line ('{0} {1}: exit {2}' -f $File, ($ToolArgs -join ' '), $code)
        foreach ($ln in ($txt.Trim() -split "`r?`n" | Select-Object -First 25)) { Add-Line ('  ' + $ln) }
    }
    foreach ($e in ($errs | Select-Object -First 8)) { if ($Quiet) { Add-Line ('  ERROR LINE: ' + ($e -replace '[A-Z0-9]{5}(-[A-Z0-9]{5}){4}', '<key>')) } }
}
Test-OwnTool 'ianitor-keyfinder.ps1' @('-Probe') -Quiet
Test-OwnTool 'ianitor-minidump.ps1' @('-Probe')
Test-OwnTool 'ianitor-lookpc.ps1' @('-Probe')
Test-OwnTool 'ianitor-disks-hardware.ps1' @('-Probe')
Test-OwnTool 'ianitor-bootfix.ps1' @('-Probe')
# App Transfer (1185A): reads the installed Windows' programs and matches them; prints names and packages only
Test-OwnTool 'ianitor-apptransfer.ps1' @('-Probe')
# Logs (30 Nov, 62-69): every log found + its verdict; the event-log lines show whether this PE can read .evtx (63A)
Test-OwnTool 'ianitor-logs.ps1' @('-Probe')

# one naming for Ianitor's own logs (67A, Erlend 30 Nov): ianitor-check-<time>.txt
$cname = 'ianitor-check-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt'
$dest = if ($stick) { Join-Path $stick ('ianitorpe\logs\' + $cname) } else { Join-Path $env:SystemDrive $cname }
try {
    New-Item -ItemType Directory -Force -Path (Split-Path $dest) | Out-Null
    [IO.File]::WriteAllLines($dest, $out)
    Add-Line ''; Add-Line "written: $dest"
} catch { Add-Line ('could not write ' + $dest + ': ' + $_.Exception.Message) }
Add-Line 'Done. Close this window; then Run-IanitorVm.ps1 -Logs on the PC brings the file home.'
