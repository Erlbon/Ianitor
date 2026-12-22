param()
# 1856B: "Look at this PC" turns what it finds into the right findings, names a check that cannot run instead of failing,
# and finds nothing when nothing is wrong. Mocks stand in for the disks, BitLocker and fsutil; a temp folder is the fake
# Windows drive. No window. Exit 0 = all passed.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repo 'tests\common\TestFunctions.ps1')
. ([scriptblock]::Create((Get-IanitorFunctionText -Path (Join-Path $repo 'owntools\ianitor-lookpc.ps1') -Name 'New-LpFinding', 'Get-LpSteps', 'Invoke-LpLook')))
$script:Fail = 0
function Check([bool]$C, [string]$What) { if ($C) { Write-Host "  OK   $What" } else { $script:Fail++; Write-Host "  FAIL $What" -ForegroundColor Red } }

$work = Join-Path ([IO.Path]::GetTempPath()) ('IanitorLookTest-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
try {
    $root = $work + '\'
    New-Item -ItemType Directory -Force -Path (Join-Path $root 'Windows\System32\config'), (Join-Path $root 'Windows\Minidump') | Out-Null
    Set-Content -LiteralPath (Join-Path $root 'Windows\System32\config\SYSTEM') -Value 'x'

    $script:Roots = @($root); $script:Disks = @(); $script:Offline = @(); $script:Locked = @(); $script:Dirty = $false; $script:DiskThrows = $false
    function Get-LpRoots { return $script:Roots }
    function Get-PhysicalDisk { if ($script:DiskThrows) { throw 'no storage here' }; return $script:Disks }
    function Get-Disk { return $script:Offline }
    function Get-IanitorLockedDrives { return $script:Locked }
    function fsutil.exe { if ($script:Dirty) { 'Volume - X: is Dirty' } else { 'Volume - X: is NOT Dirty' } }

    $r = Invoke-LpLook $null
    Check ($r.Findings.Count -eq 0 -and $r.Skipped.Count -eq 0) 'a healthy PC with a Windows and no crash reports: nothing found'

    Set-Content -LiteralPath (Join-Path $root 'Windows\Minidump\a.dmp') -Value 'x'
    Set-Content -LiteralPath (Join-Path $root 'Windows\Minidump\b.dmp') -Value 'x'
    $r = Invoke-LpLook $null
    Check ($r.Findings.Count -eq 1 -and $r.Findings[0].Tool -eq 'dumps' -and $r.Findings[0].Text -like '*2 crash report*') 'two crash dumps: one finding that points at the Minidump reader'

    $script:Disks = @([pscustomobject]@{ DeviceId = '1'; FriendlyName = 'Test SSD'; HealthStatus = 'Warning' }, [pscustomobject]@{ DeviceId = '0'; FriendlyName = 'Fine disk'; HealthStatus = 'Healthy' })
    $script:Offline = @([pscustomobject]@{ Number = 2; IsOffline = $true })
    $script:Locked = @('D'); $script:Dirty = $true
    $r = Invoke-LpLook $null
    $tools = @($r.Findings | ForEach-Object { $_.Tool })
    Check (@($tools | Where-Object { $_ -eq 'disks' }).Count -eq 2 -and 'bitlock' -in $tools -and 'dumps' -in $tools -and 'boot' -in $tools) 'a warning disk, an offline disk, a locked drive, crash dumps and a dirty drive: each gets its own finding'
    Check (-not (@($r.Findings | ForEach-Object { $_.Text }) -join ' ').Contains('Fine disk')) 'a healthy disk is not mentioned'

    $script:DiskThrows = $true
    $r = Invoke-LpLook $null
    Check ($r.Skipped.Count -eq 1 -and $r.Skipped[0] -like '*disk health*' -and 'bitlock' -in @($r.Findings | ForEach-Object { $_.Tool })) 'a check that cannot run is named, and the other checks still report'

    $script:DiskThrows = $false; $script:Roots = @(); $script:Offline = @(); $script:Locked = @()
    $r = Invoke-LpLook $null
    Check (@($r.Findings | ForEach-Object { $_.Tool }) -contains 'salvage') 'no Windows on any disk: points at Salvage'
}
finally { if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue } }
if ($script:Fail) { Write-Host ("$script:Fail check(s) failed") -ForegroundColor Red; exit 1 }
Write-Host 'all passed'; exit 0
