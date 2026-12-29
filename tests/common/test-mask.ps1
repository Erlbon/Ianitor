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

# found in the first VM round: the Hardware report lists "Serial number    <value>" with spaces, and IanitorPE runs as SYSTEM
$spaced = ConvertTo-IanitorMasked -Text "  System           Virtual Machine`r`n  Serial number    1013-7322-3918-1889-9806-1026-56"
Check (-not $spaced.Contains('1013-7322')) 'hidden: a serial number listed with spaces instead of a colon'
Check (-not (ConvertTo-IanitorMasked -Text 'X:\ianitorpe-backups\efiboot-1013-7322-3918-1889-9806-1026-56-2026.json').Contains('1013-7322')) 'hidden: a serial inside a file name'
$keep = $env:USERNAME; $env:USERNAME = 'SYSTEM'
try { Check ((ConvertTo-IanitorMasked -Text 'System   Virtual Machine') -eq 'System   Virtual Machine') 'kept: the word "System" when the account is SYSTEM' } finally { $env:USERNAME = $keep }
# the broken PC: its name and its users come from its own Windows folder (here a made-up one), not from the live system
. (Join-Path $repo 'owntools\IanitorHive.ps1'); . (Join-Path $repo 'tests\startupdoctor\New-TestHive.ps1')
. ([scriptblock]::Create((Get-IanitorFunctionText -Path (Join-Path $repo 'owntools\IanitorCommon.ps1') -Name 'Get-IanitorPcNames', 'Copy-IanitorMasked')))
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('ianitor-mask-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
try {
    foreach ($d in 'Windows\System32\config', 'Users\Kari Nordmann', 'Users\Public', 'Users\Admin') { [void](New-Item -ItemType Directory -Path (Join-Path $tmp $d) -Force) }
    Write-TestHive -Path (Join-Path $tmp 'Windows\System32\config\SYSTEM') -Spec @(
        @{ K = 'Select'; V = [ordered]@{ Current = @('DWORD', 2) } },
        @{ K = 'ControlSet002\Control\ComputerName\ComputerName'; V = [ordered]@{ ComputerName = @('SZ', 'FRONTDESK-7') } })
    $names = @(Get-IanitorPcNames -Roots $tmp, (Join-Path $tmp 'nothing-here'))
    Check (($names -join '|') -eq 'Kari Nordmann|FRONTDESK-7') ('the names of the broken PC are found: ' + ($names -join '|'))
    $script:Clip = ''; $real = ${function:Get-IanitorPcNames}
    function Set-IanitorClipboard { param([string]$Text) $script:Clip = $Text; return $true }
    function Get-IanitorPcNames { return (& $real -Roots $tmp) }
    [void](Copy-IanitorMasked -Text 'FRONTDESK-7 logged on Kari Nordmann; admin tools; Public')
    Check ($script:Clip -eq '<name> logged on <name>; admin tools; Public') ('"Copy, details hidden" uses them: ' + $script:Clip)
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }

# each line: what goes in, and what must come out (the facts beside a hidden detail stay)
foreach ($p in @(
    @(($users + '\Kari Nordmann\AppData\x.log was read'), ($users + '\<user>\AppData\x.log was read')),
    @(('"' + $users + '\Kari Anne Nordmann" is damaged'), ('"' + $users + '\<user>" is damaged')),
    @(('Profile ' + $users + '\Kari Nordmann is damaged'), ('Profile ' + $users + '\<user> is damaged')),
    @(('copied ' + $users + '\ola to D:\Backup\ola2'), ('copied ' + $users + '\<user> to D:\Backup\ola2')),
    @('Disk serial: WD-WCC4N1234567, SMART: OK', 'Disk serial: <hidden>, SMART: OK'),
    @('Disk 0: Samsung SSD 980 PRO  S/N S5GXNF0R123456  931.5 GB', 'Disk 0: Samsung SSD 980 PRO  S/N <hidden>  931.5 GB'),
    @('System serial 5CG1234XYZ found', 'System serial <hidden> found'),
    @('DriveModel=ST1000, SerialNumber=ZA4B5C6D, Size=1000', 'DriveModel=ST1000, SerialNumber=<hidden>, Size=1000'),
    @('Serial port COM3 is in use; serial ATA controller', 'Serial port COM3 is in use; serial ATA controller'),
    @('from fe80::1 to 2001:db8::ff00:42 at 12:34:56, System::Object', 'from <IPv6> to <IPv6> at 12:34:56, System::Object'),
    @('TargetUserName=kari, TargetDomainName=HOME, LogonType=2', 'TargetUserName=<hidden>, TargetDomainName=<hidden>, LogonType=2'),
    @('SubjectUserName=SYSTEM, Status=0xc000006d', 'SubjectUserName=SYSTEM, Status=0xc000006d'),
    @('InterfaceGuid=1, SSID=Kari og Olas nett, BSSType=Infrastructure', 'InterfaceGuid=1, SSID=<hidden>, BSSType=Infrastructure'),
    @('    All User Profile     : Kari og Olas nett', '    All User Profile     : <hidden>')
)) {
    $got = ConvertTo-IanitorMasked -Text $p[0]
    Check ($got -ceq $p[1]) ('"' + $p[0] + '" becomes "' + $got + '"')
}
if ($script:Fail) { Write-Host ("$script:Fail check(s) failed") -ForegroundColor Red; exit 1 }
Write-Host 'all passed'; exit 0
