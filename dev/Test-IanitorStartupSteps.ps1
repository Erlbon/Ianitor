# Test-IanitorStartupSteps.ps1 - which start-up step of Viper, Litmus and Effigi never returns (LiberNT CD, 18 Dec 2026).
# Each step runs in its own hidden PowerShell with a time limit; a step that does not finish is killed and shown as HUNG.
# Reads only: no disk is written, no window is shown. Run it from a console on the CD or on any PC; send back the lines.
#   -Dir      folder with the scripts: IanitorWipe.ps1, IanitorEffigi.ps1, ianitor-fakecheck.ps1 may sit in it, in <Dir>\owntools
#             or in <Dir>\footgun (default: the repo, found from this file)
#   -Limit    seconds a step may take (default 30)
# ASCII only.
param([string]$Dir = '', [int]$Limit = 30)
$ErrorActionPreference = 'Stop'
if (-not $Dir) { $Dir = Split-Path -Parent $PSScriptRoot }

function Find-Script([string]$Name) {
    foreach ($d in @($Dir, (Join-Path $Dir 'owntools'), (Join-Path $Dir 'footgun'))) {
        $p = Join-Path $d $Name
        if (Test-Path -LiteralPath $p) { return (Get-Item -LiteralPath $p).FullName }
    }
    return
}
$wipe = Find-Script 'IanitorWipe.ps1'
$effigi = Find-Script 'IanitorEffigi.ps1'
$fake = Find-Script 'ianitor-fakecheck.ps1'
$ps = Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('ianitor-steps-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $tmp | Out-Null

function Invoke-Step([string]$Name, [string]$Code, [string[]]$Needs = @()) {
    $script:LastOut = ''
    foreach ($n in $Needs) { if (-not $n) { Write-Host ('SKIP  ' + $Name + '  (a script file is not here)'); return '' } }
    $f = Join-Path $tmp ([guid]::NewGuid().ToString('N').Substring(0, 6) + '.ps1')
    $out = $f + '.out'
    [IO.File]::WriteAllText($f, ("`$ErrorActionPreference = 'Stop'`r`n" + $Code + "`r`n"))
    $si = New-Object System.Diagnostics.ProcessStartInfo
    $si.FileName = $ps; $si.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $f + '"'
    $si.UseShellExecute = $false; $si.CreateNoWindow = $true
    $si.RedirectStandardOutput = $true; $si.RedirectStandardError = $true
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $p = [Diagnostics.Process]::Start($si)
    $o = $p.StandardOutput.ReadToEndAsync(); $e = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($Limit * 1000)) {
        try { $p.Kill() } catch { }
        Write-Host ('HUNG  {0}  (no answer in {1} s, killed)' -f $Name, $Limit) -ForegroundColor Red
        return
    }
    $p.WaitForExit()
    $said = ([string]$o.Result + ' ' + [string]$e.Result).Trim() -replace '\s+', ' '
    if ($said.Length -gt 200) { $said = $said.Substring(0, 200) + '...' }
    Write-Host ('{0}  {1}  ({2:n1} s, exit {3})  {4}' -f $(if ($p.ExitCode -eq 0) { 'OK  ' } else { 'FAIL' }), $Name, $sw.Elapsed.TotalSeconds, $p.ExitCode, $said)
    $script:LastOut = [string]$o.Result
}

Write-Host ('Dir: ' + $Dir + '   limit: ' + $Limit + ' s   shell: ' + $ps)
Write-Host ('wipe=' + $wipe + '  effigi=' + $effigi + '  fakecheck=' + $fake)

# the Windows storage commands every disk list uses
Invoke-Step 'Get-Disk' '(@(Get-Disk).Count).ToString() + " disks"'
Invoke-Step 'Get-Partition' '(@(Get-Partition).Count).ToString() + " partitions"'
Invoke-Step 'Get-Volume' '(@(Get-Volume).Count).ToString() + " volumes"'
Invoke-Step 'Get-PhysicalDisk' '(@(Get-PhysicalDisk).Count).ToString() + " physical disks"'
Invoke-Step 'DriveInfo.IsReady, every drive' '($(foreach ($d in [IO.DriveInfo]::GetDrives()) { $d.Name + "=" + $d.IsReady }) -join " ")'

# Viper's start-up, in pieces
$load = '. "' + $wipe + '"' + "`r`n"
Invoke-Step 'Viper: load IanitorWipe.ps1' ($load + '"loaded"') @($wipe)
Invoke-Step 'Viper: native class (Reflection.Emit), no disk' ($load + '[void](Initialize-FgNative); "built"') @($wipe)
Invoke-Step 'Litmus/PhotoRec/TestDisk list: Get-FgDisks -NoProbe -NoHive' ($load + '$d = @(Get-FgDisks -NoProbe -NoHive); foreach ($x in $d) { "DISK " + $x.Number + " " + $x.Bus }') @($wipe)
$diskText = $script:LastOut
Invoke-Step 'Litmus: ianitor-fakecheck.ps1 -Probe (its own list, no window)' ('& "' + $fake + '" -Probe') @($fake, $wipe)

# Viper's identify probe, one disk at a time (this is the step that opens a disk and sends ATA/NVMe commands). The disks
# come from Viper's own list, not Get-Disk: the LiberNT CD has no Storage module.
$disks = @([regex]::Matches($diskText, 'DISK (\d+) (\S*)') | ForEach-Object { [pscustomobject]@{ Number = [int]$_.Groups[1].Value; BusType = $_.Groups[2].Value } })
if (-not $disks.Count) { Write-Host 'SKIP  per-disk steps  (the disk list above gave no disk)' }
foreach ($d in $disks) {
    $n = [int]$d.Number
    $tag = ('disk ' + $n + ' (' + [string]$d.BusType + ')')
    Invoke-Step ('Viper: open \\.\PhysicalDrive' + $n + ' read/write, ' + $tag) ($load + '$h = Open-FgDevice -Path "\\.\PhysicalDrive' + $n + '"; $h.Dispose(); "opened"') @($wipe)
    Invoke-Step ('Viper: Get-FgProbe (identify), ' + $tag) ($load + '$x = Get-FgDisks -NoHive | Where-Object { $_.Number -eq ' + $n + ' }; "probe note: " + $x.ProbeNote') @($wipe)
    Invoke-Step ('Effigi: hidden space (HPA/DCO), ' + $tag) ($load + '. "' + $effigi + '"' + "`r`n" + '$x = Get-FgDisks -NoProbe -NoHive | Where-Object { $_.Number -eq ' + $n + ' }; $r = Get-EffigiHidden $x; "checked=" + $r.Checked + " " + $r.Note') @($wipe, $effigi)
}
Invoke-Step 'Effigi: load IanitorEffigi.ps1 and list its disks' ($load + '. "' + $effigi + '"' + "`r`n" + '$d = @(Get-EffigiDisks); "$($d.Count) disks"') @($wipe, $effigi)

Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
Write-Host 'Done. A HUNG line is a step that never returns on this system; the first HUNG line of a tool is the cause to look at.'
