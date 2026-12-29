# test-bios.ps1 - host test for BIOS settings: which settings may be changed, the saved copy, the command line, and the
# window off screen with a made-up PC. Reads and writes no BIOS. Exit code = number of failures. ASCII only.
$ErrorActionPreference = 'Stop'
$repo = Split-Path (Split-Path $PSScriptRoot)
. (Join-Path $repo 'owntools\IanitorBios.ps1')
. (Join-Path $repo 'tests\common\TestFunctions.ps1')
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
    # Gigabyte B450 I AORUS PRO WIFI, 28 Dec 2026: the BIOS stores the choice as "Enabled ", the program gives the value trimmed
    $s = ConvertFrom-BsList ('[{"name":"LAN Power Enable","answer":"Enabled","options":["Disabled","Enabled "],"question_id":8,"form_set_guid":"G"}]' | ConvertFrom-Json)
    Check 'a choice stored with a space after it is the value it has now' ($s.Options -ccontains $s.Value -and -not $s.Locked) ('[' + ($s.Options -join '][') + ']')
    Check 'locked: its value now is a choice that the BIOS greys out' ([bool](Get-One 'Off <option grayed-out>').Locked)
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

    $pc = @{ Name = 'Made-up PC'; Bios = '1.0'; Key = 'aaaaaaaaaaaa' }
    $list = @(Get-BsSample)
    $file = Save-BsCopy $list $pc $work
    $ids = @{}; foreach ($x in $list) { $ids[$x.Name] = $x }
    Check 'nothing to put back right after the copy' ((Compare-BsCopy $file $list $pc).Changes.Count -eq 0)
    $ids['SATA mode'].Value = 'AHCI'; $ids['Turbo mode'].Value = 'Disabled'; $ids['C-states'].Name = 'Another setting'
    $r = Compare-BsCopy $file $list $pc
    Check 'the copy gives the old values back' ($r.Changes.Count -eq 2 -and $r.Changes[$ids['SATA mode'].Id] -eq 'RAID' -and $r.Changes[$ids['Turbo mode'].Id] -eq 'Enabled') ($r.Changes | Out-String)
    Check 'a number that now belongs to another setting is left alone' ($r.Missing -eq 1) ([string]$r.Missing)
    Check 'a copy from another PC is refused' ([bool](Compare-BsCopy $file $list @{ Name = 'Other PC'; Bios = '1.0' }).Error)

    # a copy of another PC of the same model can stop this one from starting (RAID and AHCI)
    $r = Compare-BsCopy $file $list $pc
    Check 'a copy of this very PC needs no question' (-not $r.Error -and -not $r.Ask -and -not $r.OtherBios) ($r | Out-String)
    $r = Compare-BsCopy $file $list @{ Name = 'Made-up PC'; Bios = '1.0'; Key = 'bbbbbbbbbbbb' }
    Check 'a copy from another PC of the same model is refused' ($r.Error -match 'another PC of the same model' -and -not $r.Changes) ($r | Out-String)
    Check 'the code of this PC is missing: the user is asked first' ([bool](Compare-BsCopy $file $list @{ Name = 'Made-up PC'; Bios = '1.0'; Key = '' }).Ask)
    Check 'another BIOS version is named' ((Compare-BsCopy $file $list @{ Name = 'Made-up PC'; Bios = '2.0'; Key = 'aaaaaaaaaaaa' }).OtherBios -eq '1.0')
    $old = [IO.File]::ReadAllText($file) | ConvertFrom-Json; $old.PSObject.Properties.Remove('Code')
    $oldFile = Join-Path $work 'bios-old.json'; [IO.File]::WriteAllText($oldFile, ($old | ConvertTo-Json -Depth 4))
    $r = Compare-BsCopy $oldFile $list $pc
    Check 'a copy from before the code: the user is asked first' ($r.Ask -match 'does not say which PC' -and $r.Changes.Count -eq 2) ($r | Out-String)

    Check 'speed and voltage are warned about' ((Get-BsRisk $ids['Memory frequency']) -match 'damage')
    Check 'the disk mode is warned about' ((Get-BsRisk $ids['SATA mode']) -match 'Windows')

    # tuning: profiles and switches only, and never a step that stops Windows
    $list = @(Get-BsSample)
    $ids = @{}; foreach ($x in $list) { $ids[$x.Name] = $x }
    $csm = [pscustomobject]@{ Id = 'G:90'; Menu = 'Boot'; Name = 'CSM Support'; Value = 'Enabled'; Options = @('Enabled', 'Disabled'); Help = ''; Default = 'Enabled'; Locked = '' }
    $volt = [pscustomobject]@{ Id = 'G:91'; Menu = 'Memory'; Name = 'DRAM Voltage'; Value = '1.45'; Options = @(); Help = ''; Default = '1.20'; Locked = '' }
    $fast = @(Get-BsSuggestions ($list + $csm + $volt) 'Speed' $false)
    $all = @{}; foreach ($g in $fast) { foreach ($id in $g.Changes.Keys) { $all[$id] = $g.Changes[$id] } }
    Check 'speed: the memory profile, the graphics memory with all it needs, and the fan' ($all[$ids['Memory profile'].Id] -eq 'XMP profile 1' -and
        $all[$ids['Re-Size BAR Support'].Id] -eq 'Auto' -and $all[$ids['Above 4G Decoding'].Id] -eq 'Enabled' -and $all['G:90'] -eq 'Disabled' -and $all[$ids['Processor fan'].Id] -eq 'Full speed') ($all | Out-String)
    Check 'speed: no voltage, clock speed or power limit' ($all.Count -eq 5) ($all | Out-String)
    Check 'speed: CSM stays on when an old-style disk is in the PC' (@(Get-BsSuggestions ($list + $csm) 'Speed' $true | Where-Object { $_.Changes.ContainsKey('G:90') -and -not $_.Blocked }).Count -eq 0)
    # "no disk seen" and "the list failed" say nothing about Windows: CSM must stay then too
    $gpt = [pscustomobject]@{ PartitionStyle = 'GPT'; BusType = 'NVMe' }; $stick = [pscustomobject]@{ PartitionStyle = 'MBR'; BusType = 'USB' }
    foreach ($c in @(
        @{ Name = 'the disks could not be listed, or none is seen'; Disks = @(); Free = $false }
        @{ Name = 'only the stick is seen'; Disks = @($stick); Free = $false }
        @{ Name = 'a disk whose table cannot be read'; Disks = @($gpt, [pscustomobject]@{ PartitionStyle = 'RAW'; BusType = 'SATA' }); Free = $false }
        @{ Name = 'an old-style disk'; Disks = @($gpt, [pscustomobject]@{ PartitionStyle = 'MBR'; BusType = 'SATA' }); Free = $false }
        @{ Name = 'only new-style disks'; Disks = @($gpt, $stick); Free = $true })) {
        function Get-IanitorWinDisks { return $c.Disks }
        $g = @(Get-BsSuggestions ($list + $csm) 'Speed' (Test-BsOldDisk) | Where-Object { $_.Changes.ContainsKey('G:90') })
        Check ('speed: CSM off is ' + $(if ($c.Free) { 'offered: ' } else { 'blocked: ' }) + $c.Name) ($g.Count -eq 1 -and [bool]$g[0].Blocked -ne $c.Free) ($g | Out-String)
    }
    Check 'speed: a locked setting is not suggested' (@(Get-BsSuggestions @(Get-BsSample | ForEach-Object { $_.Locked = 'locked'; $_ }) 'Speed' $false).Count -eq 0)
    $ids['Memory profile'].Value = 'XMP profile 1'
    Check 'speed: what is on already is not suggested' (@(Get-BsSuggestions $list 'Speed' $false | Where-Object { $_.Changes.ContainsKey($ids['Memory profile'].Id) }).Count -eq 0)
    $calm = @(Get-BsSuggestions ($list + $volt) 'Stability' $false)
    Check 'stability: what was changed goes back to the default' ($calm.Count -eq 2 -and $calm[0].Changes[$ids['Memory profile'].Id] -eq 'Disabled' -and $calm[1].Changes['G:91'] -eq '1.20') ($calm | Out-String)

    # after the restart: the check must find this PC, and only this PC
    $bytes = New-Object byte[] 8                                        # Windows' own part of the SMBIOS table
    $bytes += [byte[]](0, 6, 0, 0, 1, 0, 65, 0, 0)                      # a structure before it, with one text
    $bytes += [byte[]](1, 27, 1, 0, 0, 0, 0, 0) + [byte[]](1..16) + [byte[]](0, 0, 0, 0, 0)
    $key = Get-BsKeyFromSmbios $bytes
    $sha = [Security.Cryptography.SHA256]::Create()
    $want = ([BitConverter]::ToString($sha.ComputeHash([byte[]](1..16)), 0, 6) -replace '-', '').ToLowerInvariant()
    Check 'the code of a PC comes from its UUID' ($key -eq $want) $key
    $none = $bytes.Clone(); foreach ($i in 25..40) { $none[$i] = 255 }
    Check 'a PC without a UUID of its own gets no code' ($key -and (Get-BsKeyFromSmbios $none) -eq '') (Get-BsKeyFromSmbios $none)
    $mine = @{ Name = 'Made-up PC'; Bios = '1.0'; Key = $key }
    $list = @(Get-BsSample); $m = $list[0]; $f = $list[7]
    $m.Value = 'XMP profile 1'; Save-BsCheck $work $mine @{ $m.Id = 'Disabled' } $list
    $f.Value = 'Full speed'; Save-BsCheck $work $mine @{ $f.Id = 'Standard' } $list
    $check = Find-BsCheck $mine @($work)
    Check 'a second write before the restart is added to the first' (@((Read-BsCheck $check).Settings).Count -eq 2)
    Check 'another PC of the same model does not get this check' (-not (Find-BsCheck @{ Name = 'Made-up PC'; Bios = '1.0'; Key = 'ffffffffffff' } @($work)))
    $f.Value = 'Standard'
    $rows = @(Compare-BsCheck (Read-BsCheck $check) $list)
    Check 'it shows which value the BIOS did not keep' ($rows.Count -eq 2 -and $rows[0].Kept -and -not $rows[1].Kept -and $rows[1].Now -eq 'Standard') ($rows | Out-String)
    $m.Value = 'Disabled'; Save-BsCheck $work $mine @{ $m.Id = 'XMP profile 1' } $list
    Check 'with every old value back there is nothing left to ask' (-not (Find-BsCheck $mine @($work)))

    # a write that worked, and then a read that fails: the window's own steps, with a made-up program
    . ([scriptblock]::Create((Get-IanitorFunctionText -Path (Join-Path $repo 'owntools\ianitor-bios.ps1') -Name 'Start-BsRead', 'Start-BsQueue', 'Step-BsWrite', 'Complete-BsWrite')))
    try { . ([scriptblock]::Create((Get-IanitorFunctionText -Path (Join-Path $repo 'owntools\ianitor-bios.ps1') -Name 'Stop-BsWriteUnread'))) } catch { }
    function Write-BsLog { }
    function Set-BsStatus([string]$Text) { $script:Said = $Text }
    function Start-BsJob([string]$What, [string[]]$Arguments, [scriptblock]$Done) {
        if ($Arguments[0] -eq 'set') { & $Done @{ Error = ''; Data = ([pscustomobject]@{ responses = @([pscustomobject]@{ question = [pscustomobject]@{ answer = $Arguments[-1] } }) }) } }
        else { & $Done @{ Error = 'made-up reason'; Data = $null } }
    }
    $Sample = $false; $Pc = $mine; $WroteMark = Join-Path $work 'wrote.txt'
    $script:Settings = @(Get-BsSample); $m = $script:Settings[0]
    $script:New = @{ $m.Id = 'XMP profile 1' }; $script:Before = @{ $m.Id = 'Disabled' }; $script:Wrote = @{}
    $script:Copy = 'the-copy.json'; $script:CheckRoot = $work; $script:Todo = New-Object System.Collections.Generic.Queue[object]
    Start-BsQueue
    Check 'written but not read back: the window says so and names the copy' ($script:Said -match '1 change was written, but' -and $script:Said -match 'the-copy\.json' -and $script:Said -match 'made-up reason') $script:Said
    $check = Find-BsCheck $mine @($work)
    $rows = @(if ($check) { (Read-BsCheck $check).Settings })
    Check 'written but not read back: the next start still asks' ($rows.Count -eq 1 -and $rows[0].Old -eq 'Disabled' -and $rows[0].New -eq 'XMP profile 1' -and (Test-Path -LiteralPath $WroteMark)) ($rows | Out-String)

    $env:IANITOR_TEST_OFFSCREEN = '1'
    foreach ($v in 'Tuning', 'Settings', 'After') {
        $png = Join-Path $work ($v + '.png')
        $out = & (Get-Process -Id $PID).Path -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'owntools\ianitor-bios.ps1') -Sample -View $v -RenderPng $png 2>&1 | Out-String
        Check ('the window opens and draws: ' + $v) ((Test-Path -LiteralPath $png) -and $out -notmatch 'error') $out
    }
} finally { Remove-Item -LiteralPath $work -Recurse -Force }
if ($script:fail) { Write-Host "$script:fail failed" } else { Write-Host 'all passed' }
exit $script:fail
