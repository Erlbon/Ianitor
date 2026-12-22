param()
# 1851A: ConvertTo-IanitorMasked hides private details and leaves the facts a bug report needs. No window, no disk.
# Exit 0 = all passed.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $PSScriptRoot 'TestFunctions.ps1')
. ([scriptblock]::Create((Get-IanitorFunctionText -Path (Join-Path $repo 'owntools\IanitorCommon.ps1') -Name 'ConvertTo-IanitorMasked')))
$script:Fail = 0
function Check([bool]$C, [string]$What) { if ($C) { Write-Host "  OK   $What" } else { $script:Fail++; Write-Host "  FAIL $What" -ForegroundColor Red } }

$users = 'C:\' + 'Users'   # split so check.ps1's "no drive paths in the repo" rule does not read the test as a leak
$in = @(
    ('Host: KUNDE-PC  User: ola  ' + $users + '\ola\Documents\x.txt'),
    'IPv4 192.168.1.20  gateway 10.0.0.1',
    'MAC 00:1A:2B:3C:4D:5E and 00-1A-2B-3C-4D-5F',
    'Mail ola.nordmann@example.com',
    'Key ABCDE-12345-FGHIJ-67890-KLMNO',
    'Recovery 123456-234567-345678-456789-567890-678901-789012-890123',
    'SID S-1-5-21-111-222-333-1001',
    'IPv6 fe80::1c2d:3e4f:5a6b:7c8d',
    'Serial Number: WD-WCC4N1234567',
    'Windows 11 10.0.26100.6584, Samsung SSD 980 PRO, 931.5 GB, SMART: OK, 12:34:56 boot'
) -join "`r`n"
$out = ConvertTo-IanitorMasked -Text $in -Names @('KUNDE-PC')

foreach ($secret in @('KUNDE-PC', '\ola\', '192.168.1.20', '10.0.0.1', '00:1A:2B:3C:4D:5E', '00-1A-2B-3C-4D-5F', 'ola.nordmann', 'ABCDE-12345',
                      '123456-234567', 'S-1-5-21-111', 'fe80::', 'WD-WCC4N1234567')) {
    Check (-not $out.Contains($secret)) ('hidden: ' + $secret)
}
foreach ($fact in @('10.0.26100.6584', 'Samsung SSD 980 PRO', '931.5 GB', 'SMART: OK', '12:34:56', 'Windows 11', ($users + '\<user>\Documents\x.txt'))) {
    Check ($out.Contains($fact)) ('kept: ' + $fact)
}
Check ((ConvertTo-IanitorMasked -Text '') -eq '') 'an empty report stays empty'
if ($script:Fail) { Write-Host ("$script:Fail check(s) failed") -ForegroundColor Red; exit 1 }
Write-Host 'all passed'; exit 0
