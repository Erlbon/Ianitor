# IanitorBios.ps1 - the engine side of the BIOS settings window (ianitor-bios.ps1): runs uefisettings.exe, turns its list
# into settings, and keeps the copy of the old values. No window here.
#
# How it gets at the settings: the list of the setup screens exists only until the system starts. LiberNT's boot loader
# saves it, and the kernel puts it in the registry (HKLM\HARDWARE\DESCRIPTION\System\MultifunctionAdapter\<n>, Identifier
# "UEFI HII Database"). uefisettings.exe (uefisettings\README.md) reads it there. The values are UEFI variables, read and
# written live. Windows PE saves no such list, so this tool is on the LiberNT stick only.
# Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1 and IanitorCommon.ps1. ASCII only.

$BsAdapters = 'HKLM:\HARDWARE\DESCRIPTION\System\MultifunctionAdapter'

function Get-BsExe {
    # uefisettings.exe ('' = not here). IANITOR_UEFISETTINGS names another file (tests).
    $p = $(if ($env:IANITOR_UEFISETTINGS) { $env:IANITOR_UEFISETTINGS } else { Join-Path $env:SystemDrive 'Program Files\UefiSettings\uefisettings.exe' })
    if (Test-Path -LiteralPath $p) { return $p }
    return ''
}

function Get-BsBlock {
    # why the settings cannot be read on this start ('' = they can)
    if (-not (Get-BsExe)) { return 'uefisettings.exe, the program that reads the BIOS settings, is not on this stick.' }
    $has = @(Get-ChildItem -LiteralPath $BsAdapters -ErrorAction SilentlyContinue | Where-Object { $_.GetValue('Identifier') -eq 'UEFI HII Database' }).Count
    if ($has) { return '' }
    return 'The system on this stick got no list of BIOS settings from this PC. Either the PC started the stick in the old BIOS mode (then choose the "UEFI:" line for the stick in the boot menu), or its BIOS gives no list.'
}

function Get-BsPc {
    # @{ Name; Bios }: what a copy of the values belongs to
    $k = Get-ItemProperty -LiteralPath 'HKLM:\HARDWARE\DESCRIPTION\System\BIOS' -ErrorAction SilentlyContinue
    $n = (([string]$k.SystemManufacturer).Trim() + ' ' + ([string]$k.SystemProductName).Trim()).Trim()
    return @{ Name = $(if ($n) { $n } else { 'unknown PC' }); Bios = ([string]$k.BIOSVersion).Trim() }
}

function ConvertTo-BsArgument([string]$Text) {
    # one argument for a command line: option texts of a BIOS can hold spaces and quotes
    return ('"' + ([regex]::Replace($Text, '(\\*)"', '$1$1\"') -replace '(\\+)$', '$1$1') + '"')
}

function Start-BsTool([string[]]$Arguments) {
    # uefisettings.exe hii <Arguments>, hidden -> @{ Proc; Out; Err }; Receive-BsTool gives the result when it has ended
    $si = New-Object System.Diagnostics.ProcessStartInfo (Get-BsExe)
    $si.Arguments = 'hii ' + ((@($Arguments | ForEach-Object { ConvertTo-BsArgument $_ })) -join ' ')
    $si.UseShellExecute = $false; $si.CreateNoWindow = $true
    $si.RedirectStandardOutput = $true; $si.RedirectStandardError = $true
    $si.StandardOutputEncoding = [System.Text.Encoding]::UTF8; $si.StandardErrorEncoding = [System.Text.Encoding]::UTF8
    $p = [System.Diagnostics.Process]::Start($si)
    return @{ Proc = $p; Out = $p.StandardOutput.ReadToEndAsync(); Err = $p.StandardError.ReadToEndAsync() }
}

function Receive-BsTool($Run) {
    # waits for the end -> @{ Data = the JSON it wrote; Error = its message, '' when it did the job }
    $Run.Proc.WaitForExit()
    $text = $Run.Out.Result.Trim()
    $data = $null
    if ($text) { try { $data = $text | ConvertFrom-Json } catch { } }
    $why = ''
    if ($Run.Proc.ExitCode -ne 0 -or $null -eq $data) {
        $why = [string]$data.error_message
        if (-not $why) { $why = ($Run.Err.Result + ' ' + $text).Trim() }
        if (-not $why) { $why = 'uefisettings.exe stopped with code ' + $Run.Proc.ExitCode }
    }
    # without its references to the UEFI specification: they do not help at the PC
    return @{ Data = $data; Error = ($why -replace '\s*\(UEFI \d[^()]*(\(\))?[^()]*\)', '') }
}

function Get-BsListArguments { return @('list-questions', '--json', '--include', 'grayed-out') }
function Get-BsSetArguments($Setting, [string]$Value) { return @('set', '--json', '--question-id', $Setting.Id, $Value) }

function ConvertFrom-BsList($Data) {
    # the JSON of list-questions -> settings: Id, Menu, Name, Value ('' = cannot be read), Options, Help, Default,
    # Locked (why it cannot be changed here, '' = it can)
    # uefisettings adds marks in <> to a text: " <grayed-out>" and the like after it, "<ValueUnavailable: ...>" for no value
    foreach ($q in $Data) {
        $value = [string]$q.answer
        $locked = ''
        if ($value.StartsWith('<')) { $value = ''; $locked = 'The value cannot be read while a system is running.' }
        while ($value -match '^(.*) <([a-z -]+)>$') {
            $value = $Matches[1]
            if ($Matches[2] -eq 'grayed-out') { $locked = 'The BIOS has locked this setting. Another setting, or a BIOS password, can be the reason.' }
        }
        if ($value.EndsWith(' (no matching option)')) { $locked = 'The value it has now is not one of its choices, so it could not be put back.' }
        if (@($q.flags) -contains 'READ_ONLY') { $locked = 'The BIOS only shows this setting. Nobody can change it.' }
        if ($null -ne $q.items) { $locked = 'This is a list in an order. This window does not change those. For the start order, use Boot repair.' }
        if (-not $q.form_set_guid) { $locked = 'The BIOS gives this setting no number, so it cannot be addressed safely.' }
        $default = [string]@($q.defaults | Where-Object { $_.default_id -eq 0 })[0].value
        [pscustomobject]@{
            Id = [string]$q.form_set_guid + ':' + [string]$q.question_id
            Menu = ([string]$q.form_title).Trim(); Name = ([string]$q.name).Trim(); Value = $value
            Options = [string[]]@($q.options | Where-Object { $_ -and $_ -notmatch ' <[a-z -]+>$' })
            Help = ([string]$q.help).Trim(); Default = $(if ($default.StartsWith('<')) { '' } else { $default }); Locked = $locked
        }
    }
}

function Get-BsRisk($Setting) {
    # what can go wrong with THIS setting ('' = only the general warning)
    $t = $Setting.Menu + ' ' + $Setting.Name
    if ($t -match '(?i)secure boot|\bTPM\b|\bPTT\b|\bfTPM\b|security device|trusted comput') {
        return 'BitLocker can ask for its recovery key at the next start. Have the key ready first.'
    }
    if ($t -match '(?i)\bSATA\b.*(mode|type|config)|\bRAID\b|\bVMD\b|\bRST\b|\bAHCI\b|storage mode|\bCSM\b|compatibility support|legacy|boot mode|\bUEFI\b.*\bonly\b') {
        return 'The Windows installation on this PC may not start after this change. Put the old value back if that happens.'
    }
    if ($t -match '(?i)volt|\bVcore\b|\bVDD|clock|frequenc|ratio|multiplier|\bXMP\b|\bEXPO\b|\bDOCP\b|timing|\bt?CAS\b|\bCL\b|power limit|\bPL[124]\b|\bPBO\b|overclock|curve|load.?line|BCLK|\bFCLK\b|\bIccMax\b') {
        return 'This changes speed, voltage or power. A wrong value can make the PC unstable, stop it from starting, or damage parts. Change one thing at a time.'
    }
    return ''
}

function Save-BsCopy($Settings, $Pc, [string]$Dir) {
    # the values that can be changed, as they are now, in a file -> its path
    [void](New-Item -ItemType Directory -Force -Path $Dir)
    $file = Join-Path $Dir ('bios-' + ($Pc.Name -replace '[^A-Za-z0-9]+', '-').Trim('-') + '-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.json')
    $copy = [ordered]@{ Schema = 1; Pc = $Pc.Name; Bios = $Pc.Bios; Saved = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        Settings = @($Settings | Where-Object { -not $_.Locked } | Select-Object Id, Menu, Name, Value) }
    [IO.File]::WriteAllText($file, ($copy | ConvertTo-Json -Depth 4), (New-Object System.Text.UTF8Encoding $false))
    return $file
}

function Compare-BsCopy([string]$File, $Settings, $Pc) {
    # what must change to get the values of a copy back -> @{ Error; Changes = @{ Id = value }; Missing = count }
    try { $copy = [IO.File]::ReadAllText($File) | ConvertFrom-Json } catch { $copy = $null }
    if ($copy.Schema -ne 1) { return @{ Error = 'This file is not a copy of BIOS settings.' } }
    if ($copy.Pc -ne $Pc.Name) { return @{ Error = ('This copy is from another PC (' + $copy.Pc + '). This PC is ' + $Pc.Name + '.') } }
    $now = @{}; foreach ($s in $Settings) { $now[$s.Id] = $s }
    $r = @{ Error = ''; Changes = @{}; Missing = 0 }
    foreach ($o in $copy.Settings) {
        $s = $now[$o.Id]
        # a BIOS update can give a number to another setting, so the name must fit too
        if (-not $s -or $s.Locked -or $s.Name -cne $o.Name) { $r.Missing++ }
        elseif ($s.Value -cne $o.Value) { $r.Changes[$o.Id] = [string]$o.Value }
    }
    return $r
}

function Get-BsSample {
    # a made-up PC: -Sample, for pictures and tests
    $g = '8C78A505-BAA0-4C4A-869F-000000000001'
    $q = {
        param($Id, $Menu, $Name, $Answer, $Options, $Help, $Default, $Flags)
        [pscustomobject]@{ name = $Name; answer = $Answer; options = @($Options); help = $Help; question_id = $Id; form_set_guid = $g; form_title = $Menu
            flags = $Flags; items = $null; defaults = @([pscustomobject]@{ default_id = 0; value = $Default }) }
    }
    ConvertFrom-BsList @(
        (& $q 1 'Memory' 'Memory profile' 'Disabled' @('Disabled', 'XMP profile 1', 'XMP profile 2') 'Runs the memory at the speed that its maker tested. Disabled uses the standard speed.' 'Disabled'),
        (& $q 2 'Memory' 'Memory frequency' 'Auto' @('Auto', '4800', '5200', '5600', '6000') 'The speed of the memory in MT/s.' 'Auto'),
        (& $q 3 'Processor' 'Turbo mode' 'Enabled' @('Disabled', 'Enabled') 'Lets the processor run faster than its base speed for a short time.' 'Enabled'),
        (& $q 4 'Processor' 'Long power limit (W)' '125' @() 'The power that the processor may use all the time, in watts.' '125'),
        (& $q 5 'Processor' 'Hyper-Threading' 'Enabled' @('Disabled', 'Enabled') 'Two threads on each core.' 'Enabled'),
        (& $q 6 'Processor' 'C-states' 'Enabled' @('Disabled', 'Enabled') 'Lets the cores sleep when they have nothing to do.' 'Enabled'),
        (& $q 7 'Storage' 'SATA mode' 'RAID' @('AHCI', 'RAID') 'How the disk controller shows the disks.' 'AHCI'),
        (& $q 8 'Fans' 'Processor fan' 'Standard' @('Silent', 'Standard', 'Full speed') 'How fast the fan runs when the processor gets warm.' 'Standard'),
        (& $q 9 'Security' 'Secure Boot' 'Disabled <grayed-out>' @('Disabled', 'Enabled') 'Starts only signed systems.' 'Enabled'),
        (& $q 10 'Security' 'TPM device' 'Enabled' @('Disabled', 'Enabled') 'The security chip that BitLocker uses.' 'Enabled'),
        (& $q 11 'Main' 'BIOS date' '03/14/2026' @() 'The date of this BIOS version.' '' @('READ_ONLY')),
        (& $q 12 'Main' 'Asset tag' '<ValueUnavailable: made up>' @() 'A number that the owner can give the PC.' ''))
}
