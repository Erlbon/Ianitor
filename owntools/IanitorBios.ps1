# IanitorBios.ps1 - the engine side of the BIOS settings window (ianitor-bios.ps1): runs uefisettings.exe, turns its list
# into settings, explains and suggests values, and keeps the copy of the old ones. No window here.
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
    # @{ Name; Bios; Key }: what a copy of the values belongs to; Key = this very PC, not only its model
    $k = Get-ItemProperty -LiteralPath 'HKLM:\HARDWARE\DESCRIPTION\System\BIOS' -ErrorAction SilentlyContinue
    $n = (([string]$k.SystemManufacturer).Trim() + ' ' + ([string]$k.SystemProductName).Trim()).Trim()
    return @{ Name = $(if ($n) { $n } else { 'unknown PC' }); Bios = ([string]$k.BIOSVersion).Trim(); Key = Get-BsPcKey }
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
        # the program gives the value trimmed, but a choice as the BIOS stores it ("Enabled "); when it writes, it matches without those spaces too
        $options = [string[]]@($q.options | Where-Object { $_ -and $_ -notmatch ' <[a-z -]+>$' } | ForEach-Object { $_.Trim() })
        if (-not $locked -and $options.Count -and $options -cnotcontains $value) { $locked = 'The value it has now is not one of its choices, so it could not be put back.' }
        [pscustomobject]@{
            Id = [string]$q.form_set_guid + ':' + [string]$q.question_id
            Menu = ([string]$q.form_title).Trim(); Name = ([string]$q.name).Trim(); Value = $value
            Options = $options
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
    if ($t -match '(?i)volt|\bVcore\b|\bVDD|clock|frequenc|ratio|multiplier|\bXMP\b|\bEXPO\b|\bDOCP\b|memory profile|timing|\bt?CAS\b|\bCL\b|power limit|\bPL[124]\b|\bPBO\b|overclock|curve|load.?line|BCLK|\bFCLK\b|\bIccMax\b') {
        return 'This changes speed, voltage or power. A wrong value can make the PC unstable, stop it from starting, or damage parts. Change one thing at a time.'
    }
    return ''
}

function Save-BsCopy($Settings, $Pc, [string]$Dir) {
    # the values that can be changed, as they are now, in a file -> its path
    [void](New-Item -ItemType Directory -Force -Path $Dir)
    $file = Join-Path $Dir ('bios-' + ($Pc.Name -replace '[^A-Za-z0-9]+', '-').Trim('-') + '-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.json')
    $copy = [ordered]@{ Schema = 1; Pc = $Pc.Name; Code = $Pc.Key; Bios = $Pc.Bios; Saved = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        Settings = @($Settings | Where-Object { -not $_.Locked } | Select-Object Id, Menu, Name, Value) }
    [IO.File]::WriteAllText($file, ($copy | ConvertTo-Json -Depth 4), (New-Object System.Text.UTF8Encoding $false))
    return $file
}

function Compare-BsCopy([string]$File, $Settings, $Pc) {
    # what must change to get the values of a copy back -> @{ Error; Ask; Changes = @{ Id = value }; Missing = count; OtherBios }
    # Ask = the user must say first that the copy is from this very PC ('' = its code proves it)
    try { $copy = [IO.File]::ReadAllText($File) | ConvertFrom-Json } catch { $copy = $null }
    if ($copy.Schema -ne 1) { return @{ Error = 'This file is not a copy of BIOS settings.' } }
    if ($copy.Pc -ne $Pc.Name) { return @{ Error = ('This copy is from another PC (' + $copy.Pc + '). This PC is ' + $Pc.Name + '.') } }
    if ($copy.Code -and $Pc.Key -and $copy.Code -ne $Pc.Key) { return @{ Error = 'This copy is from another PC of the same model. Its values can stop this PC from starting, so they are not used.' } }
    $now = @{}; foreach ($s in $Settings) { $now[$s.Id] = $s }
    $r = @{ Error = ''; Ask = ''; Changes = @{}; Missing = 0; OtherBios = $(if ([string]$copy.Bios -cne $Pc.Bios) { [string]$copy.Bios } else { '' }) }
    if (-not $copy.Code) { $r.Ask = 'This copy does not say which PC it is from, only the model: ' + $copy.Pc + ', saved ' + $copy.Saved + '. An older Ianitor made it, or that PC has no number of its own.' }
    elseif (-not $Pc.Key) { $r.Ask = 'This PC has no number of its own, so Ianitor cannot see if the copy is from this PC or from another ' + $copy.Pc + '.' }
    foreach ($o in $copy.Settings) {
        $s = $now[$o.Id]
        # a BIOS update can give a number to another setting, so the name must fit too
        if (-not $s -or $s.Locked -or $s.Name -cne $o.Name) { $r.Missing++ }
        elseif ($s.Value -cne $o.Value) { $r.Changes[$o.Id] = [string]$o.Value }
    }
    return $r
}

# ---------------------------------------------------------------- what a setting means (4432A) -----------------------

# Match = the name in the BIOS, first hit wins; Key = the tuning below uses it. Every maker has its own names.
$BsKnown = @(
    @{ Key = 'memprofile'; Match = '\bXMP\b|X\.M\.P|\bEXPO\b|\bDOCP\b|D\.O\.C\.P|(extreme )?memory profile|Ai Overclock Tuner'; Text = 'The speed that the maker of the memory sells it at. The BIOS leaves it off until someone turns it on.' }
    @{ Key = 'memfreq'; Match = '(memory|DRAM|DDR\d?) (frequency|speed|clock)'; Text = 'How fast the memory runs. Auto follows the memory profile.' }
    @{ Key = 'rebar'; Match = 'Re-?siz(e|able) ?BAR|Smart Access Memory'; Text = 'The processor reaches all the memory of the graphics card at once. Some games run faster.' }
    @{ Key = 'above4g'; Match = 'Above 4 ?GB?\b'; Text = 'Gives a graphics card or another large card more room. "Resizable BAR" needs it.' }
    @{ Key = 'csm'; Match = '\bCSM\b|Compatibility Support'; Text = 'Starts systems that were made for the old BIOS. A Windows installation on an old-style (MBR) disk needs it. "Resizable BAR" needs it off.' }
    @{ Key = 'turbo'; Match = 'Turbo (Boost|Mode)(?!.*(3\.0|ratio|power|time))|Core Performance Boost'; Text = 'The processor runs faster than its base speed while it is cool enough.' }
    @{ Key = ''; Match = 'Hyper-?Threading|\bSMT\b|Simultaneous Multi'; Text = 'Each core of the processor works on two things at once. Most work is faster with it.' }
    @{ Key = 'fan'; Match = '(CPU|processor|smart|system|chassis|case).?fan(?!.*(temp|duty|step|stop|low|limit))|\bQ-Fan\b'; Text = 'How fast the fan runs when the PC gets warm. A faster fan keeps the PC cooler and makes more noise.' }
    @{ Key = ''; Match = '\bC-?States?\b|\bC1E\b'; Text = 'Parts of the processor sleep when they have nothing to do. This saves power. If a PC freezes only when nobody uses it, try it off.' }
    @{ Key = ''; Match = 'SpeedStep|\bEIST\b|Speed Shift|Cool.?.?n.?.?Quiet|\bCPPC\b'; Text = 'The processor slows down when there is little to do. This saves power.' }
    @{ Key = ''; Match = 'VT-d|\bIOMMU\b'; Text = 'Keeps devices away from memory that is not theirs. Virtual machines and some protections of Windows use it.' }
    @{ Key = ''; Match = '\bVT-x\b|\bSVM\b|\bVMX\b|virtuali[sz]ation'; Text = 'Lets this PC run virtual machines. Hyper-V, WSL and some phone emulators need it.' }
    @{ Key = ''; Match = 'Secure Boot'; Text = 'The PC starts only systems that are signed. Some rescue sticks need it off.' }
    @{ Key = ''; Match = '\bf?TPM\b|\bPTT\b|Security Device|Trusted Comput'; Text = 'The security chip. Windows 11 needs it, and BitLocker keeps its key in it.' }
    @{ Key = ''; Match = '\bVMD\b|\bRST\b'; Text = 'Intel''s own way to reach fast disks. Windows is installed for one way. If you change it, Windows may not start.' }
    @{ Key = ''; Match = 'SATA.*(mode|type|config)|storage mode'; Text = 'How the PC reaches its disks. Windows is installed for one way. If you change it, Windows may not start.' }
    @{ Key = ''; Match = '(memory|MRC|training).*fast|memory context restore'; Text = 'The PC does not measure the memory again at each start, so it starts faster. If the PC became unstable after a memory change, turn it off.' }
    @{ Key = ''; Match = '(fast|quick) boot'; Text = 'The PC skips some checks and starts faster. A USB stick or the keyboard can then be too late for the start menu.' }
    @{ Key = ''; Match = 'wake.?on.?LAN|wake.*PCI|power on by PCI'; Text = 'Another PC on the network can turn this PC on.' }
    @{ Key = ''; Match = '\bErP\b|\bEuP\b|deep sleep'; Text = 'The PC uses almost no power when it is off. It can then not be turned on over the network.' }
    @{ Key = ''; Match = 'AC (power )?(loss|back|recovery)|after power (loss|fail)|restore.*AC'; Text = 'What the PC does when the power comes back after a power cut.' }
    @{ Key = 'power'; Match = '\bPL1\b|long.*power limit|power limit 1'; Text = 'The power that the processor may use all the time. More power gives more speed and more heat.' }
    @{ Key = 'power'; Match = '\bPL2\b|short.*power limit|power limit 2'; Text = 'The power that the processor may use for a short time. More power gives more speed and more heat.' }
    @{ Key = 'power'; Match = 'Precision Boost Overdrive|\bPBO\b'; Text = 'The processor may use more power than AMD planned. It gets warmer.' }
    @{ Key = 'power'; Match = 'Curve Optimizer'; Text = 'Gives the processor more or less voltage than AMD chose. How much it can take is different for each processor.' }
    @{ Key = 'power'; Match = '\bFCLK\b|Infinity Fabric'; Text = 'The speed of the connection inside an AMD processor.' }
    @{ Key = 'power'; Match = '\bGear\b.*\bmode\b|Gear (1|2)'; Text = 'How fast the processor talks to the memory. A higher gear is slower, but it lets fast memory work.' }
    @{ Key = ''; Match = '\bASPM\b|Active State Power'; Text = 'Cards and fast disks save power when nobody uses them. If a device disappears now and then, try it off.' }
    @{ Key = ''; Match = 'PCI-?E.*(speed|gen)|max link speed'; Text = 'The speed of a slot for a card. Auto is correct for almost every PC.' }
    @{ Key = ''; Match = 'DVMT|UMA Frame|iGPU.*memory|(share|shared) memory'; Text = 'How much of the PC''s memory the built-in graphics gets.' }
    @{ Key = ''; Match = 'legacy USB|USB legacy'; Text = 'The USB keyboard and mouse work before the system has started.' }
)

function Get-BsKnown($Setting) {
    # its line in $BsKnown, or nothing
    foreach ($k in $BsKnown) { if ($Setting.Name -match $k.Match) { return $k } }
}

function Get-BsHelp($Setting) {
    # our explanation, then the BIOS's own text
    $known = Get-BsKnown $Setting
    $own = $Setting.Help
    if ($own -and $known) { $own = 'The BIOS says: "' + $own.TrimEnd('.') + '."' }
    # seen on an AMD PC (soustric/bios-settings): the setup keeps these a second time, in the APCB, and uses that copy
    $amd = $(if ($Setting.Menu -match '\bCommon Options\b|\bAMD (CBS|PBS)\b') { 'Some BIOSes for AMD accept a new value here but do not use it.' })
    return (@($known.Text, $own, $amd) | Where-Object { $_ }) -join ' '
}

# ---------------------------------------------------------------- tuning (4433A, 4434A) -------------------------------

# On/off choices and ready-made profiles only: no voltage and no clock speed is ever suggested (4434A).

function Find-BsOption($Setting, [string[]]$Want) {
    # its first choice that fits, the best pattern first ('' = none)
    foreach ($w in $Want) { foreach ($o in $Setting.Options) { if ($o -match $w) { return $o } } }
    return ''
}

function New-BsSuggestion([string]$Title, [string]$Why, [string]$Risk, $Pairs) {
    # Pairs = @(@(setting, new value), ...)
    $c = @{}; foreach ($p in $Pairs) { $c[$p[0].Id] = $p[1] }
    $s = $Pairs[0]
    return [pscustomobject]@{ Title = $Title; Why = $Why; Risk = $Risk; Changes = $c; Now = $s[0].Value; New = $s[1] + $(if ($Pairs.Count -gt 1) { ' (and {0} more)' -f ($Pairs.Count - 1) }) }
}

function Get-BsSuggestions($Settings, [string]$Goal, $OldDisk) {
    # Goal = Speed or Stability. OldDisk (Test-BsOldDisk) = $true: Windows may need CSM; $null: nobody knows, so CSM stays too.
    $by = @{}
    foreach ($s in $Settings) {
        if ($s.Locked) { continue }
        $k = (Get-BsKnown $s).Key
        if (-not $k) { if ($Goal -ne 'Stability' -or (Get-BsRisk $s) -notmatch '^This changes speed') { continue } }
        elseif (-not $by.ContainsKey($k)) { $by[$k] = $s }
        if ($Goal -ne 'Stability' -or $k -in 'rebar', 'above4g', 'csm') { continue }
        if (-not $s.Default -or $s.Value -ceq $s.Default -or ($s.Options.Count -and $s.Options -cnotcontains $s.Default)) { continue }
        New-BsSuggestion ($s.Name + ': back to the default') 'Someone changed this setting. The default of the BIOS maker is the safest value when a PC is not stable.' '' @(, @($s, $s.Default))
    }
    if ($Goal -ne 'Speed') { return }

    $on = '^(enabled?|on)$'
    $m = $by['memprofile']
    $profiles = 'XMP|X\.M\.P|EXPO|DOCP|D\.O\.C\.P', '^profile ?1', $on
    if ($m -and -not ($m.Value -match ($profiles -join '|')) -and ($o = Find-BsOption $m $profiles)) {
        New-BsSuggestion 'Run the memory at the speed it was sold at' 'The memory runs at the standard speed now.' 'Some PCs become unstable. AMD and Intel can refuse the warranty on a processor when the memory runs above their limits. Test the memory after the restart.' @(, @($m, $o))
    }

    $bar = $by['rebar']; $room = $by['above4g']; $csm = $by['csm']
    $pairs = @()
    if ($bar -and $bar.Value -notmatch 'auto|enabled|^on$' -and ($o = Find-BsOption $bar $on, 'auto')) { $pairs += , @($bar, $o) }
    if ($room -and $room.Value -match 'disabled|^off$' -and ($o = Find-BsOption $room $on)) { $pairs += , @($room, $o) }
    if ($bar -and $csm -and $csm.Value -match $on -and ($o = Find-BsOption $csm '^(disabled?|off)$')) { $pairs += , @($csm, $o) }
    if ($pairs.Count) {
        $r = New-BsSuggestion 'Let the processor reach all the graphics memory at once' $(if ($bar) { 'Some games run faster. Only for a PC with a separate graphics card that supports "Resizable BAR".' } else { 'This is the first of two steps. After the restart, look here again: the BIOS may then show "Resizable BAR" too.' }) 'If the screen stays black after the restart, reset the BIOS on the motherboard.' $pairs
        $r | Add-Member Blocked $(if (-not $csm -or -not $r.Changes.ContainsKey($csm.Id) -or $OldDisk -eq $false) { '' }
            elseif ($OldDisk) { 'Not possible yet: this PC has an old-style (MBR) disk. If Windows is on it, Windows would no longer start.' }
            else { 'Not possible now: Ianitor cannot see how every disk in this PC is set up. If Windows is on an old-style (MBR) disk, it would no longer start.' })
        $r
    }

    $t = $by['turbo']
    if ($t -and $t.Value -match '^(disabled?|off)$' -and ($o = Find-BsOption $t $on, 'auto')) {
        New-BsSuggestion 'Let the processor use its full speed' 'Someone turned the turbo off. The processor stays at its base speed now.' 'The processor gets warmer. If the PC became unstable or too warm before, this can be why the turbo is off.' @(, @($t, $o))
    }
    $f = $by['fan']
    if ($f -and $f.Value -notmatch 'performance|turbo|high|full' -and ($o = Find-BsOption $f 'performance', 'turbo', 'high', 'full')) {
        New-BsSuggestion 'Let the fan run faster' 'A processor that stays cool keeps its full speed longer.' 'The fan makes more noise.' @(, @($f, $o))
    }
}

function Test-BsOldDisk {
    # is a disk with an old-style (MBR) table inside the PC? $null = not known: no disk is seen (the list failed, or the
    # BIOS hides the disks behind RAID), or a disk's table could not be read (it then counts as RAW)
    $styles = @(Get-IanitorWinDisks | Where-Object { [string]$_.BusType -ne 'USB' } | ForEach-Object { [string]$_.PartitionStyle })
    if ($styles -contains 'MBR') { return $true }
    if (-not $styles.Count -or @($styles | Where-Object { $_ -ne 'GPT' }).Count) { return $null }
    return $false
}

# ---------------------------------------------------------------- after the restart (4435A) ---------------------------

# A write leaves check-bios-<PC>.json in \ianitorpe\backups on the drive that has the copy. The next start on the same PC
# finds it, on whatever letter the drive has then. The file goes away when the user keeps the values or puts them back.

function Get-BsPcKey {
    # a short code for this very PC: two PCs of the same model differ. From the UUID in the SMBIOS table ('' = none).
    # It is a hash, so the number itself is in no file
    $mod = [Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly((New-Object Reflection.AssemblyName 'IanitorSmbios'), 'Run').DefineDynamicModule('IanitorSmbios')
    $tb = $mod.DefineType('Smbios', 'Public, Class')
    $m = $tb.DefinePInvokeMethod('GetSystemFirmwareTable', 'kernel32.dll', [Reflection.MethodAttributes]'Public, Static, PinvokeImpl',
        [Reflection.CallingConventions]::Standard, [uint32], [Type[]]@([uint32], [uint32], [byte[]], [uint32]),
        [Runtime.InteropServices.CallingConvention]::Winapi, [Runtime.InteropServices.CharSet]::Unicode)
    $m.SetImplementationFlags('PreserveSig')
    $api = $tb.CreateType()
    $rsmb = [uint32]0x52534D42
    $size = $api::GetSystemFirmwareTable($rsmb, 0, $null, 0)
    if (-not $size) { return '' }
    $b = New-Object byte[] $size
    [void]$api::GetSystemFirmwareTable($rsmb, 0, $b, $size)
    return (Get-BsKeyFromSmbios $b)
}

function Get-BsKeyFromSmbios([byte[]]$Table) {
    # 8 bytes of Windows' own, then the structures: type, length, handle, data, texts, an empty text
    $p = 8
    while ($p + 24 -le $Table.Length -and $Table[$p + 1] -ge 4) {
        if ($Table[$p] -eq 1 -and $Table[$p + 1] -ge 24) {
            # a maker that sets no UUID leaves it all 00 or all FF (SMBIOS), or at the example 00020003000400050006...: many PCs share those
            if ([BitConverter]::ToString($Table, $p + 8, 16) -match '^(00-){15}00$|^(FF-){15}FF$|^00-02-00-03-00-04-00-05-00-06-00-07-00-08-00-09$') { return '' }
            $sha = [Security.Cryptography.SHA256]::Create()
            return ([BitConverter]::ToString($sha.ComputeHash($Table, $p + 8, 16), 0, 6) -replace '-', '').ToLowerInvariant()
        }
        $p += $Table[$p + 1]
        while ($p + 1 -lt $Table.Length -and ($Table[$p] -or $Table[$p + 1])) { $p++ }
        $p += 2
    }
    return ''
}

function Get-BsCheckName($Pc) { return 'check-bios-' + (($Pc.Name -replace '[^A-Za-z0-9]+', '-').Trim('-') + '-' + $Pc.Key).TrimEnd('-') + '.json' }

function Find-BsCheck($Pc, [string[]]$Roots) {
    # the file that waits for this PC ('' = none). Roots: for tests; else every local drive except the running system's
    if (-not $Roots) {
        $Roots = @([IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -in 'Fixed', 'Removable' -and $_.Name -ne ($env:SystemDrive + '\') -and $_.IsReady } | ForEach-Object { $_.Name })
    }
    foreach ($r in $Roots) {
        $f = Join-Path $r ('ianitorpe\backups\' + (Get-BsCheckName $Pc))
        if (Test-Path -LiteralPath $f) { return $f }
    }
    return ''
}

function Save-BsCheck([string]$Root, $Pc, $Old, $Settings) {
    # Old = @{ Id = the value before the write }. Several writes before one restart count as one: the oldest value stays,
    # and a setting that has it back drops out. No setting left = no file.
    $dir = Join-Path $Root 'ianitorpe\backups'
    $file = Join-Path $dir (Get-BsCheckName $Pc)
    $before = @{}; foreach ($id in $Old.Keys) { $before[$id] = $Old[$id] }
    if (Test-Path -LiteralPath $file) { foreach ($c in (Read-BsCheck $file).Settings) { $before[$c.Id] = $c.Old } }
    $rows = @(foreach ($s in $Settings) {
        if ($before.ContainsKey($s.Id) -and $before[$s.Id] -cne $s.Value) { [ordered]@{ Id = $s.Id; Menu = $s.Menu; Name = $s.Name; Old = $before[$s.Id]; New = $s.Value } }
    })
    if (-not $rows.Count) { if (Test-Path -LiteralPath $file) { Remove-BsCheck $file }; return }
    [void](New-Item -ItemType Directory -Force -Path $dir)
    $data = [ordered]@{ Schema = 1; Pc = $Pc.Name; Saved = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Settings = $rows }
    [IO.File]::WriteAllText($file, ($data | ConvertTo-Json -Depth 4), (New-Object System.Text.UTF8Encoding $false))
}

function Remove-BsCheck([string]$File) {
    # with its folder when nothing else is in it: on a PC without a stick that is a disk of the user
    Remove-Item -LiteralPath $File
    $d = Split-Path $File
    if (-not @(Get-ChildItem -LiteralPath $d -Force).Count) { Remove-Item -LiteralPath $d }
}

function Read-BsCheck([string]$File) { return ([IO.File]::ReadAllText($File) | ConvertFrom-Json) }

function Compare-BsCheck($Check, $Settings) {
    # one row for each changed setting: Name, Menu, Old, New, Now ('' = no longer there), Kept
    $now = @{}; foreach ($s in $Settings) { $now[$s.Id] = $s }
    foreach ($c in $Check.Settings) {
        $s = $now[$c.Id]
        $v = $(if ($s -and $s.Name -ceq $c.Name) { $s.Value } else { '' })
        [pscustomobject]@{ Id = $c.Id; Name = $c.Name; Menu = $c.Menu; Old = $c.Old; New = $c.New; Now = $v; Kept = ($v -ceq $c.New) }
    }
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
        (& $q 13 'Expansion cards' 'Above 4G Decoding' 'Disabled' @('Disabled', 'Enabled') 'Enable/Disable above 4G memory mapped IO decoding' 'Disabled'),
        (& $q 14 'Expansion cards' 'Re-Size BAR Support' 'Disabled' @('Disabled', 'Auto') 'Enable/Disable Re-Size BAR Support' 'Disabled'),
        (& $q 12 'Main' 'Asset tag' '<ValueUnavailable: made up>' @() 'A number that the owner can give the PC.' ''))
}
