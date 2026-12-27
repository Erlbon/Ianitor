# test-bios.ps1 - host test for BIOS settings: which settings may be changed, the saved copy, the command line, and the
# window off screen with a made-up PC. Reads and writes no BIOS. Exit code = number of failures. ASCII only.
$ErrorActionPreference = 'Stop'
$repo = Split-Path (Split-Path $PSScriptRoot)
. (Join-Path $repo 'owntools\IanitorBios.ps1')
$work = Join-Path ([IO.Path]::GetTempPath()) ('ianitor-bios-test-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
[void](New-Item -ItemType Directory -Path $work)

$script:fail = 0
function Check([string]$Name, [bool]$Ok, [string]$Detail = '') {
    if ($Ok) { Write-Host ('ok   ' + $Name) } else { $script:fail++; Write-Host ('FAIL ' + $Name + $(if ($Detail) { ' - ' + $Detail } else { '' })) }
}
function Get-One([string]$Answer, [string]$More = '') {
    # one setting, as uefisettings.exe writes it
    $json = '[{"name":"X","answer":"' + $Answer + '","options":["On","Off <option grayed-out>","Auto"],"help":"","question_id":7,"form_set_guid":"G","form_title":"Main"' + $More + '}]'
    return ConvertFrom-BsList ($json | ConvertFrom-Json)
}

try {
    $s = Get-One 'On' ',"defaults":[{"default_id":0,"value":"Auto"}]'
    Check 'a plain setting can be changed' ($s.Value -eq 'On' -and -not $s.Locked -and $s.Id -eq 'G:7' -and $s.Default -eq 'Auto') ($s | Out-String)
    Check 'a choice that the BIOS greys out is not offered' (($s.Options -join ',') -eq 'On,Auto') ($s.Options -join ',')
    Check 'locked by the BIOS' ((Get-One 'On <grayed-out>').Locked -and (Get-One 'On <grayed-out>').Value -eq 'On')
    Check 'locked: a value that cannot be read, so cannot be put back' ((Get-One '<ValueUnavailable: no VarStore>').Locked -and (Get-One '<ValueUnavailable: x>').Value -eq '')
    Check 'locked: a value outside its choices' ([bool](Get-One '42 (no matching option)').Locked)
    Check 'locked: read only' ([bool](Get-One 'On' ',"flags":["READ_ONLY"]').Locked)
    Check 'locked: an ordered list' ([bool](Get-One 'On' ',"items":["A","B"]').Locked)

    # the argument must arrive unchanged in the program: a wrong value in a BIOS is what this guards
    $echo = Join-Path $work 'echo.ps1'
    [IO.File]::WriteAllText($echo, '[Console]::Out.Write($args[0])')
    foreach ($t in 'Full speed', 'say "hi" now', 'ends with \', 'a\"b') {
        $si = New-Object System.Diagnostics.ProcessStartInfo (Get-Process -Id $PID).Path
        $si.Arguments = '-NoProfile -ExecutionPolicy Bypass -File ' + (ConvertTo-BsArgument $echo) + ' ' + (ConvertTo-BsArgument $t)
        $si.UseShellExecute = $false; $si.CreateNoWindow = $true; $si.RedirectStandardOutput = $true
        $p = [Diagnostics.Process]::Start($si); $got = $p.StandardOutput.ReadToEnd(); $p.WaitForExit()
        Check ('argument arrives unchanged: ' + $t) ($got -ceq $t) $got
    }

    $pc = @{ Name = 'Made-up PC'; Bios = '1.0' }
    $list = @(Get-BsSample)
    $file = Save-BsCopy $list $pc $work
    $ids = @{}; foreach ($x in $list) { $ids[$x.Name] = $x }
    Check 'nothing to put back right after the copy' ((Compare-BsCopy $file $list $pc).Changes.Count -eq 0)
    $ids['SATA mode'].Value = 'AHCI'; $ids['Turbo mode'].Value = 'Disabled'; $ids['C-states'].Name = 'Another setting'
    $r = Compare-BsCopy $file $list $pc
    Check 'the copy gives the old values back' ($r.Changes.Count -eq 2 -and $r.Changes[$ids['SATA mode'].Id] -eq 'RAID' -and $r.Changes[$ids['Turbo mode'].Id] -eq 'Enabled') ($r.Changes | Out-String)
    Check 'a number that now belongs to another setting is left alone' ($r.Missing -eq 1) ([string]$r.Missing)
    Check 'a copy from another PC is refused' ([bool](Compare-BsCopy $file $list @{ Name = 'Other PC'; Bios = '1.0' }).Error)

    Check 'speed and voltage are warned about' ((Get-BsRisk $ids['Memory frequency']) -match 'damage')
    Check 'the disk mode is warned about' ((Get-BsRisk $ids['SATA mode']) -match 'Windows')

    $png = Join-Path $work 'window.png'
    $env:IANITOR_TEST_OFFSCREEN = '1'
    $out = & (Get-Process -Id $PID).Path -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'owntools\ianitor-bios.ps1') -Sample -RenderPng $png 2>&1 | Out-String
    Check 'the window opens and draws' ((Test-Path -LiteralPath $png) -and $out -notmatch 'error') $out
} finally { Remove-Item -LiteralPath $work -Recurse -Force }
if ($script:fail) { Write-Host "$script:fail failed" } else { Write-Host 'all passed' }
exit $script:fail
