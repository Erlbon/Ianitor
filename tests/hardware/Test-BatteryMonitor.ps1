# Test-BatteryMonitor.ps1 - host test for the battery and monitor rows of the Hardware tool.
# Made-up device answers, then a read of this PC (read only). Opens no window. Exit code = number of failures. ASCII only.
$ErrorActionPreference = 'Stop'
$repo = Split-Path (Split-Path $PSScriptRoot)
. (Join-Path $repo 'owntools\IanitorCommon.ps1')
. (Join-Path $repo 'owntools\IanitorHardware.ps1')

$script:fail = 0
function Check([string]$Name, [bool]$Ok, [string]$Detail = '') {
    if ($Ok) { Write-Host ('ok   ' + $Name) } else { $script:fail++; Write-Host ('FAIL ' + $Name + $(if ($Detail) { ' - ' + $Detail } else { '' })) }
}
function Get-Fact($Facts, [string]$Label) { foreach ($f in $Facts) { if ($f[0] -eq $Label) { return $f[1] } } }

function New-BatteryBytes([uint32]$Caps, [uint32]$Design, [uint32]$Full, [uint32]$Cycles) {
    $b = New-Object byte[] 36
    [BitConverter]::GetBytes($Caps).CopyTo($b, 0); [BitConverter]::GetBytes($Design).CopyTo($b, 12)
    [BitConverter]::GetBytes($Full).CopyTo($b, 16); [BitConverter]::GetBytes($Cycles).CopyTo($b, 32)
    return , $b
}
$sys = [uint32]2147483648; $unknown = [uint32]::MaxValue

$b = ConvertFrom-HwBattery (New-BatteryBytes $sys 60000 45000 161)
Check 'worn battery: 25 %' ($b.WearPct -eq 25) ([string]$b.WearPct)
$f = Get-HwBatteryFacts $b
Check 'full charge now and new' ((Get-Fact $f 'Full charge') -eq '45.0 Wh now, 60.0 Wh when new') (Get-Fact $f 'Full charge')
Check 'wear row' ((Get-Fact $f 'Wear') -eq '25 %') (Get-Fact $f 'Wear')
Check 'cycles row' ((Get-Fact $f 'Charge cycles') -eq '161')
$b = ConvertFrom-HwBattery (New-BatteryBytes $sys 60000 61000 0)
Check 'holds more than when new: 0 %, not a negative number' ($b.WearPct -eq 0) ([string]$b.WearPct)
Check 'cycle count 0 = not counted, no row' ($null -eq (Get-Fact (Get-HwBatteryFacts $b) 'Charge cycles'))
$b = ConvertFrom-HwBattery (New-BatteryBytes $sys $unknown 45000 5)
Check 'unknown capacity when new: no wear is invented' ($null -eq $b.WearPct -and $null -eq (Get-Fact (Get-HwBatteryFacts $b) 'Wear'))
$b = ConvertFrom-HwBattery (New-BatteryBytes ([uint32]3221225472) 100 80 0)
Check 'relative units: wear, but no Wh' ($b.WearPct -eq 20 -and $null -eq (Get-Fact (Get-HwBatteryFacts $b) 'Full charge'))
Check 'not the PC''s own battery (a UPS): left out' ($null -eq (ConvertFrom-HwBattery (New-BatteryBytes 0 60000 45000 1)))

function New-Edid([string]$Name, [string]$Serial, [int]$Week, [int]$Year) {
    $e = New-Object byte[] 128
    for ($i = 1; $i -le 6; $i++) { $e[$i] = 255 }
    $e[8] = 0x10; $e[9] = 0xAC; $e[10] = 0x18; $e[11] = 0x42   # 10AC = DEL
    $e[16] = $Week; $e[17] = $Year - 1990
    $at = 54
    foreach ($d in @(@(0xFC, $Name), @(0xFF, $Serial))) {
        if (-not $d[1]) { continue }
        $e[$at + 3] = $d[0]
        $t = [Text.Encoding]::ASCII.GetBytes(($d[1] + [char]10).PadRight(13).Substring(0, 13)); $t.CopyTo($e, $at + 5); $at += 18
    }
    return , $e
}
$m = ConvertFrom-HwEdid (New-Edid 'DELL U2720Q' 'ABC1234' 12 2021)
Check 'monitor maker, name, serial' ($m.Maker -eq 'Dell' -and $m.Name -eq 'DELL U2720Q' -and $m.Serial -eq 'ABC1234') ($m | Out-String)
Check 'monitor made' ($m.Made -eq '2021, week 12') $m.Made
Check 'model year (week byte 255)' ((ConvertFrom-HwEdid (New-Edid 'X' '' 255 2024)).Made -eq '2024 (model year)')
$m = ConvertFrom-HwEdid (New-Edid '' '' 0 2024)
Check 'no name, no serial: nothing is invented' ($null -eq $m.Name -and $null -eq $m.Serial -and $m.Made -eq '2024')
Check 'not monitor data' ($null -eq (ConvertFrom-HwEdid (New-Object byte[] 128)) -and $null -eq (ConvertFrom-HwEdid ([byte[]]@(0, 255))))

# the report shows the rows, and "details hidden" hides a monitor's serial number
$s = Get-HwSampleModel
$r = Format-HwReport $s $null ''
Check 'report has battery and monitor' ($r -match '(?m)^BATTERY\r?$' -and $r -match 'Wear +\d+ %' -and $r -match 'MON-SAMPLE')
Check 'hidden: the monitor serial number' ((ConvertTo-IanitorMasked -Text $r) -notmatch 'MON-SAMPLE')
$s.Batteries = @(); $s.Monitors = @()
Check 'desktop PC: no battery part in the report' ((Format-HwReport $s $null '') -notmatch 'BATTERY')

# this PC (read only)
foreach ($b in @(Get-HwBatteries)) {
    Write-Host ('     battery: ' + ((Get-HwBatteryFacts $b | ForEach-Object { $_[0] + ' ' + $_[1] }) -join '; '))
    Check 'this PC: wear is 0-100 or unknown' ($null -eq $b.WearPct -or ($b.WearPct -ge 0 -and $b.WearPct -le 100))
}
foreach ($m in @(Get-HwMonitors)) { Write-Host ('     monitor: ' + $m.Name + ', ' + $m.Maker + ', made ' + $m.Made) }

Write-Host ('{0} failure(s)' -f $script:fail)
exit $script:fail
