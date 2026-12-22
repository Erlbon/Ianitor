param()
# 1854A: the -Json switches of the read-only tools print valid JSON and show no window.
# Hardware runs on sample values (no real hardware read); Startup doctor reads the fake offline Windows the tests build.
# Exit 0 = all passed.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$ps = Join-Path $PSHOME 'powershell.exe'; if (-not (Test-Path -LiteralPath $ps)) { $ps = Join-Path $PSHOME 'pwsh.exe' }
$script:Fail = 0
function Check([bool]$C, [string]$What) { if ($C) { Write-Host "  OK   $What" } else { $script:Fail++; Write-Host "  FAIL $What" -ForegroundColor Red } }
function Invoke-Json([string]$Script, [string[]]$More) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $ps; $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $repo $Script) + '" ' + ($More -join ' ')
    $p = [System.Diagnostics.Process]::Start($psi)
    $o = $p.StandardOutput.ReadToEnd(); [void]$p.StandardError.ReadToEnd(); $p.WaitForExit()
    return @{ Out = $o; Code = $p.ExitCode }
}
$env:IANITOR_TEST_OFFSCREEN = '1'

$r = Invoke-Json 'owntools\ianitor-hardware.ps1' @('-Json', '-Sample')
$j = $null; try { $j = $r.Out | ConvertFrom-Json } catch { }
Check ($r.Code -eq 0 -and $j) 'Hardware -Json -Sample: exits 0 and prints JSON'
Check ($j -and $j.Model.Title -like '*sample*' -and $j.Model.Cpu.Cores -gt 0) 'Hardware JSON holds the model (title, CPU cores)'

$work = Join-Path ([IO.Path]::GetTempPath()) ('IanitorJsonTest-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
try {
    & (Join-Path $repo 'tests\startupdoctor\Build-FakeTree.ps1') -Root $work | Out-Null
    $fake = Join-Path $work 'fake'
    $r = Invoke-Json 'owntools\ianitor-startupdoctor.ps1' @('-Json', '-Target', ('"' + $fake + '"'), '-TestRegRoot', 'Software\IanitorStartupDoctorTest')
    $j = $null; try { $j = $r.Out | ConvertFrom-Json } catch { }
    Check ($r.Code -eq 0 -and $j) 'Startup doctor -Json: exits 0 and prints JSON'
    Check ($j -and @($j.Entries).Count -gt 0) 'Startup doctor JSON lists the fake Windows'' startup entries'
    Check ($j -and @($j.Entries | Where-Object { $_.Mark -notin @('fine', 'look', 'bad') }).Count -eq 0) 'every entry has a mark: fine, look or bad'
    $r2 = Invoke-Json 'owntools\ianitor-startupdoctor.ps1' @('-Json')
    Check ($r2.Code -ne 0) 'Startup doctor -Json without -Target stops with an error'
} finally {
    try { [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree('Software\IanitorStartupDoctorTest', $false) } catch { }
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
}
if ($script:Fail) { Write-Host ("$script:Fail check(s) failed") -ForegroundColor Red; exit 1 }
Write-Host 'all passed'; exit 0
