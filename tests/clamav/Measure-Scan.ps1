# Measure-Scan.ps1 - run clamscan once, sample its memory every 250 ms, report load + scan time and peak RAM.
# Test tool for the Ianitor ClamAV prototype. ASCII only. Runs on the laptop and in the PE.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File Measure-Scan.ps1 -Engine <dir> -Database <dir> -Target <dir>
#        [-ExtraDb <dir>] [-Pua] [-Report <file>]
param(
    [Parameter(Mandatory = $true)][string]$Engine,
    [Parameter(Mandatory = $true)][string]$Database,
    [Parameter(Mandatory = $true)][string]$Target,
    [string]$ExtraDb = '',
    [switch]$Pua,
    [string]$Report = ''
)
$ErrorActionPreference = 'Stop'
$clam = Join-Path $Engine 'clamscan.exe'
$log = [IO.Path]::GetTempFileName()
$argList = @("--database=$Database")
if ($ExtraDb) { $argList += "--database=$ExtraDb" }
$argList += @('--recursive', '--infected', '--stdout', "--log=$log")
if ($Pua) { $argList += '--detect-pua=yes' }
$argList += $Target
$quoted = $argList | ForEach-Object { '"' + $_ + '"' }

$free0 = (Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory * 1KB
$sw = [Diagnostics.Stopwatch]::StartNew()
$p = Start-Process -FilePath $clam -ArgumentList $quoted -PassThru -WindowStyle Hidden `
    -RedirectStandardOutput ($log + '.out') -RedirectStandardError ($log + '.err')
$null = $p.Handle   # keep the handle open, or ExitCode reads empty after exit
$peak = 0
while (-not $p.HasExited) {
    try { $p.Refresh(); if ($p.WorkingSet64 -gt $peak) { $peak = $p.WorkingSet64 } } catch { }
    Start-Sleep -Milliseconds 250
}
$sw.Stop()
try { if ($p.PeakWorkingSet64 -gt $peak) { $peak = $p.PeakWorkingSet64 } } catch { }

$lines = @()
$lines += 'Ianitor ClamAV measure ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
$lines += 'Engine: ' + (& $clam --version)
$lines += 'Machine: ' + $env:PROCESSOR_ARCHITECTURE + ', free RAM before: ' + [math]::Round($free0 / 1MB) + ' MB'
$lines += 'Exit code: ' + $p.ExitCode + '  (0 = clean, 1 = found, 2 = error)'
$lines += 'Wall time: ' + [math]::Round($sw.Elapsed.TotalSeconds, 1) + ' s'
$lines += 'Peak working set: ' + [math]::Round($peak / 1MB) + ' MB'
$lines += '--- clamscan log ---'
if (Test-Path $log) { $lines += Get-Content -LiteralPath $log -Encoding UTF8 }
if (Test-Path ($log + '.err')) { $e = Get-Content -LiteralPath ($log + '.err'); if ($e) { $lines += '--- stderr ---'; $lines += $e } }
$lines | ForEach-Object { Write-Output $_ }
if ($Report) { $lines | Out-File -LiteralPath $Report -Encoding utf8 }
Remove-Item -LiteralPath $log, ($log + '.out'), ($log + '.err') -ErrorAction SilentlyContinue
