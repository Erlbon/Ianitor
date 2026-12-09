<#
  prtest.ps1 - VM round 1, part 7: does photorec_win.exe run at all in the PE? (TP1 gave "found 0 files" and no
  photorec.log was written, and step 2 offered only "The whole disk", so the partition read seems to fail too.)
  Starts PhotoRec the way PhotoRec-I does (/log /d <dir>\rec /cmd <device> options), which only lists partitions and
  recovers nothing, on the 256 MB disk (PRSRC), and TestDisk the same way for comparison. Prints exit codes (hex),
  the screen output and the log. Writes only under <stick>\ianitorpe\logs\prtest-<time>\. Nothing to type. ASCII only.
#>
param([switch]$CheckOnly, [int]$Round = 1)
$ErrorActionPreference = 'Continue'
$stick = Split-Path -Qualifier $PSScriptRoot
$root = Join-Path $stick ('ianitorpe\logs\prtest-' + (Get-Date -Format 'HHmmss'))
if ($CheckOnly) { $root = Join-Path $env:TEMP 'prtest-check' }
New-Item -ItemType Directory -Force -Path $root | Out-Null
$log = Join-Path $root 'prtest.txt'
function Out-Pt([string]$t) { Add-Content -LiteralPath $log -Value $t; Write-Host $t }
if ($CheckOnly) { Out-Pt 'check only: parsed, nothing run'; return }

$dir = 'X:\Program Files\TestDisk'
Out-Pt ('Files in ' + $dir + ':')
Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue | Sort-Object Name | ForEach-Object { Out-Pt ('  ' + $_.Name + '  ' + $_.Length) }

$d = @(Get-Disk | Where-Object { [long]$_.Size -eq 256MB })
$num = $(if ($d.Count -eq 1) { [int]$d[0].Number } else { -1 })
if ($num -lt 0) { Out-Pt ('No single 256 MB disk found (' + $d.Count + '); using disk 9.'); $num = 9 }
$dev = '/dev/sd' + [char](97 + $num)
Out-Pt ('256 MB disk = disk ' + $num + ' = ' + $dev)

function Invoke-Pt([string]$Exe, [string]$Name, [string[]]$A) {
    $wd = Join-Path $root $Name; New-Item -ItemType Directory -Force -Path $wd | Out-Null
    Out-Pt ''
    Out-Pt ('== ' + $Name + ': ' + $Exe + ' ' + ($A -join ' '))
    if (-not (Test-Path -LiteralPath $Exe)) { Out-Pt 'NOT FOUND'; return }
    $si = New-Object System.Diagnostics.ProcessStartInfo
    $si.FileName = $Exe; $si.Arguments = (($A | ForEach-Object { '"' + $_ + '"' }) -join ' ')
    $si.UseShellExecute = $false; $si.CreateNoWindow = $true; $si.WorkingDirectory = $wd
    $si.RedirectStandardOutput = $true; $si.RedirectStandardError = $true
    $si.EnvironmentVariables['__COMPAT_LAYER'] = 'RunAsInvoker'
    try { $p = [System.Diagnostics.Process]::Start($si) } catch { Out-Pt ('START FAILED: ' + $_.Exception.Message); return }
    $so = $p.StandardOutput.ReadToEndAsync(); $se = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit(120000)) { try { $p.Kill() } catch { }; Out-Pt 'did not end in 2 minutes (killed)' }
    $code = [int]$p.ExitCode
    Out-Pt ('exit code ' + $code + ' (0x' + $code.ToString('X8') + ')' + $(if ($code -eq -1073741515) { ' = a DLL is missing' } elseif ($code -eq -1073741701) { ' = wrong DLL version' } elseif ($code -eq -1073741819) { ' = crashed (access violation)' } else { '' }))
    $out = ([string]$so.Result + [string]$se.Result) -replace ([string][char]27 + '\[[0-9;?]*[A-Za-z]'), ''
    $lines = @($out -split "`r?`n" | Where-Object { $_.Trim() })
    Out-Pt ('screen: ' + $lines.Count + ' lines; last ones:')
    foreach ($l in ($lines | Select-Object -Last 6)) { $s = $l; if ($s.Length -gt 110) { $s = $s.Substring(0, 110) }; Out-Pt ('  | ' + $s) }
    $lg = Get-ChildItem -LiteralPath $wd -Filter '*.log' -File -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($lg) {
        Out-Pt ('log ' + $lg.Name + ', last lines:')
        foreach ($l in (Get-Content -LiteralPath $lg.FullName | Select-Object -Last 10)) { $s = [string]$l; if ($s.Length -gt 110) { $s = $s.Substring(0, 110) }; Out-Pt ('  | ' + $s) }
    } else { Out-Pt 'no log written' }
}

if ($Round -lt 2) {
    Invoke-Pt (Join-Path $dir 'photorec_win.exe') 'photorec' @('/log', '/d', (Join-Path (Join-Path $root 'photorec') 'rec'), '/cmd', $dev, 'options')
    Invoke-Pt (Join-Path $dir 'testdisk_win.exe') 'testdisk' @('/log', '/cmd', $dev, 'analyze')
} else {
    # round 2 (14:4x): /dev/sdX works. PhotoRec-I gives PhotoRec \\.\PhysicalDriveN instead (Get-PrDevice), and runs from
    # X:\Windows\Temp\ianitor-photorec: what did its own runs leave there?
    $pw = 'X:\Windows\Temp\ianitor-photorec'
    Out-Pt ''
    Out-Pt ('PhotoRec-I''s work folder ' + $pw + ':')
    $items = @(Get-ChildItem -LiteralPath $pw -Recurse -ErrorAction SilentlyContinue)
    if (-not $items.Count) { Out-Pt '  (empty or missing)' }
    foreach ($i in ($items | Select-Object -First 30)) { Out-Pt ('  ' + $i.FullName.Substring($pw.Length) + $(if (-not $i.PSIsContainer) { '  ' + $i.Length } else { '\' })) }
    try { Copy-Item -LiteralPath $pw -Destination (Join-Path $root 'ianitor-photorec') -Recurse -Force -ErrorAction Stop; Out-Pt '  (copied next to this log)' } catch { }
    foreach ($lg in @($items | Where-Object { $_.Name -eq 'photorec.log' } | Select-Object -First 2)) {
        Out-Pt ('  ' + $lg.FullName + ', last lines:')
        foreach ($l in (Get-Content -LiteralPath $lg.FullName | Select-Object -Last 8)) { $s = [string]$l; if ($s.Length -gt 108) { $s = $s.Substring(0, 108) }; Out-Pt ('    | ' + $s) }
    }
    $pd = '\\.\PhysicalDrive' + $num
    Invoke-Pt (Join-Path $dir 'photorec_win.exe') 'photorec-pd' @('/log', '/d', (Join-Path (Join-Path $root 'photorec-pd') 'rec'), '/cmd', $pd, 'options')
}
Out-Pt ''
Out-Pt ('Saved: ' + $log)
