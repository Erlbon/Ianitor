# Test-NetRates.ps1 - host test for the Summary's live network down/up numbers (Erlend 3 Dec 2026, option 1).
# Reads this PC's own adapters (read only: interface byte counters); no files, no network traffic of its own.
# Exit code = number of failures. ASCII only.
$ErrorActionPreference = 'Stop'
$repo = Split-Path (Split-Path $PSScriptRoot)
. (Join-Path $repo 'owntools\IanitorHardware.ps1')

$script:fail = 0
function Check([string]$Name, [bool]$Ok, [string]$Detail = '') {
    if ($Ok) { Write-Host ('ok   ' + $Name) } else { $script:fail++; Write-Host ('FAIL ' + $Name + $(if ($Detail) { ' - ' + $Detail } else { '' })) }
}

# formatting: bytes per second shown as bits per second
Check 'rate kbit' ((Format-HwRate 1000) -eq '8 kbit/s') (Format-HwRate 1000)
Check 'rate Mbit' ((Format-HwRate 362500) -eq '2.9 Mbit/s') (Format-HwRate 362500)
Check 'rate Gbit' ((Format-HwRate 1.25e8) -eq '1.0 Gbit/s') (Format-HwRate 1.25e8)
Check 'rate zero' ((Format-HwRate 0) -eq '0 kbit/s') (Format-HwRate 0)

# summary lines: two word lines on the network row, none without rates
$b = Get-HwSummaryBars $null $null $null $null @() $null -Net @{ Down = 362500; Up = 20000 }
Check 'network row has Down and Up' ($b.ContainsKey('network') -and @($b['network']).Count -eq 2 -and $b['network'][0].L -eq 'Down' -and $b['network'][1].L -eq 'Up') ($b['network'] | Out-String)
Check 'network lines have no bar' ($null -eq $b['network'][0].P -and $b['network'][0].Kind -eq 'rate')
$b = Get-HwSummaryBars $null $null $null $null @() $null
Check 'no rates, no network lines' (-not $b.ContainsKey('network'))

# no connected adapter: nothing
$script:HwNetLast = $null
Check 'no adapters gives null' ($null -eq (Get-HwNetRates @()))
Check 'unknown MAC gives null' ($null -eq (Get-HwNetRates @([pscustomobject]@{ Connected = $true; Mac = '02:00:00:00:00:01' })))

# this PC: the first call only samples, the second gives numbers
$net = @(Get-HwNetwork | Where-Object { $_.Connected })
if ($net.Count) {
    $script:HwNetLast = $null
    $r1 = Get-HwNetRates $net
    Check 'first sample returns null' ($null -eq $r1)
    Start-Sleep -Milliseconds 1500
    $r2 = Get-HwNetRates $net
    Check 'second sample has rates' ($r2 -and $r2.Down -ge 0 -and $r2.Up -ge 0) ($r2 | Out-String)
    if ($r2) { Write-Host ('     this PC: down ' + (Format-HwRate $r2.Down) + ', up ' + (Format-HwRate $r2.Up)) }
} else { Write-Host 'skip live sample: no connected physical adapter on this PC' }

Write-Host ('{0} failure(s)' -f $script:fail)
exit $script:fail
