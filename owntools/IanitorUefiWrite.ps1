# PURE LIBRARY - dot-source this (defines functions, runs no UI).
#
# IanitorUefiWrite.ps1 - the ONLY Ianitor file that changes UEFI firmware variables (decision 550C, 2 Dec 2026).
# Kept apart from IanitorUefiVars.ps1 so that Hardware's Secure Boot check, which dot-sources that file, holds no
# write call at all.
#
#   - order, boot next once, delete: Windows' own bcdedit ({fwbootmgr} displayorder / bootsequence, /delete), mapped
#     from Boot#### numbers to bcdedit's ids by position in BootOrder, checked by name; a mismatch writes nothing.
#   - turn off / on: our own write, one bit (LOAD_OPTION_ACTIVE) in an existing entry, written back unchanged otherwise.
#   - restore from a backup: our own write of the saved bytes.
#   - an entry that is not in the boot order (bcdedit cannot see it) is deleted by our own write.
# Every function takes -DryRun (log only) and a -Log scriptblock; the callers ask first and back up first (555B).
# Needs IanitorUefiVars.ps1 (Enable-UvPrivilege) and IanitorEfiBoot.ps1 dot-sourced first.
#
# ASCII only.

$script:UwNative = $null
$script:UwFwBootMgr = '{a5a30fa2-3d06-4e9f-b5f4-a01df9d1fcba}'   # bcdedit's {fwbootmgr}
$script:UwAttr = 7                                                # NON_VOLATILE | BOOTSERVICE_ACCESS | RUNTIME_ACCESS

function Test-UwLiveSystem {
    if (-not (Get-Command Test-IanitorWinLiveSystem -ErrorAction SilentlyContinue)) {
        $liveMod = Join-Path $PSScriptRoot 'IanitorLive.ps1'
        if (Test-Path -LiteralPath $liveMod) { try { . $liveMod } catch { } }
    }
    try { return [bool](Test-IanitorWinLiveSystem) } catch { return $false }
}

function Initialize-UwNative {
    if ($script:UwNative) { return $script:UwNative }
    $asm = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly((New-Object Reflection.AssemblyName 'IanitorUefiWrite'), 'Run')
    $tb = $asm.DefineDynamicModule('IanitorUefiWrite').DefineType('IanitorUefiWriteNative', 'Public, Class, Sealed, Abstract')
    $dllImport = [Runtime.InteropServices.DllImportAttribute]
    $fields = [Reflection.FieldInfo[]]@($dllImport.GetField('SetLastError'), $dllImport.GetField('CharSet'), $dllImport.GetField('EntryPoint'))
    $m = $tb.DefineMethod('SetFirmwareEnvironmentVariableExW', [Reflection.MethodAttributes]'Public, Static, PinvokeImpl, HideBySig',
        [bool], [Type[]]@([string], [string], [byte[]], [uint32], [uint32]))
    $m.SetImplementationFlags('PreserveSig')
    $cab = New-Object Reflection.Emit.CustomAttributeBuilder($dllImport.GetConstructor([Type[]]@([string])), [object[]]@('kernel32.dll'),
        $fields, [object[]]@($true, [Runtime.InteropServices.CharSet]::Unicode, 'SetFirmwareEnvironmentVariableExW'))
    $m.SetCustomAttribute($cab)
    $script:UwNative = $tb.CreateType()
    return $script:UwNative
}

function Write-UwVariable {
    # one firmware variable; -Bytes empty = delete it. Returns 0 or the Windows error.
    param([string]$Name, [byte[]]$Bytes, [string]$Guid = '{8BE4DF61-93CA-11D2-AA0D-00E098032B8C}',
          [uint32]$Attributes = 7, [switch]$DryRun, [scriptblock]$Log = { param($t) })
    $len = 0; if ($Bytes) { $len = $Bytes.Length }
    & $Log ('> firmware write ' + $Name + ' (' + $(if ($len) { "$len bytes" } else { 'delete' }) + ')')
    if ($DryRun) { & $Log '  (dry run: not written)'; return 0 }
    if (-not (Test-UwLiveSystem)) {
        & $Log '  refused: firmware writes only run from a live Ianitor system (use -DryRun on a normal Windows PC)'
        return -1
    }
    $t = Initialize-UwNative
    if (Get-Command Enable-UvPrivilege -ErrorAction SilentlyContinue) { [void](Enable-UvPrivilege) }
    $ok = $t::SetFirmwareEnvironmentVariableExW($Name, $Guid, $Bytes, [uint32]$len, $Attributes)
    $err = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
    if ($ok) { & $Log '  done'; return 0 }
    & $Log ('  failed, Windows error ' + $err)
    if ($err -eq 0) { $err = -1 }
    return $err
}

# MemTest86+ on the LiberNT stick (4435A). LiberNT's boot menu has an entry for it. This variable names the entry that its
# boot manager starts once; the boot manager deletes the variable before it starts it.
$UwMemoryTestFile = Join-Path $env:SystemDrive 'Program Files\MemTest86+\memtest.efi'
$UwMemoryTestEntry = '{b2721d73-1db4-4c62-bf78-c548a880142d}'    # {memdiag}
$UwLiberNtGuid = '{6E0F1B52-3C0D-4B0B-9A35-6C1B7C1D2F40}'

function Test-UwMemoryTest { return (Test-Path -LiteralPath $UwMemoryTestFile) }

function Set-UwMemoryTest {
    # the next start of the stick goes into the memory test, once. Returns '' or why not.
    param([scriptblock]$Log = { param($t) })
    $r = Write-UwVariable -Name 'LiberNTBootOnce' -Guid $UwLiberNtGuid -Bytes ([Text.Encoding]::Unicode.GetBytes($UwMemoryTestEntry + [char]0)) -Log $Log
    if ($r -eq 0) { return '' }
    if ($r -eq 1) { return 'this PC started the stick in the old BIOS mode. The memory test needs the "UEFI:" line for the stick in the boot menu.' }
    return 'the BIOS did not take the request (error ' + $r + '). Restart, and choose "Memory test" in the first menu of the stick.'
}

function Get-EfiBcdMap {
    # bcdedit /enum firmware /v -> @{ Ok; Error; Map (Boot number -> '{guid}') }
    # -Text: bcdedit's output (tests); otherwise bcdedit is run (read only).
    param($State, [string]$Text)
    if (-not $PSBoundParameters.ContainsKey('Text')) {
        $exe = Join-Path $env:SystemRoot 'System32\bcdedit.exe'
        if (-not (Test-Path -LiteralPath $exe)) {
            return [pscustomobject]@{ Ok = $false; Error = 'This live system does not include Windows bcdedit.exe, so UEFI boot entries cannot be changed here.'; Map = @{} }
        }
        $ErrorActionPreference = 'Continue'
        try { $Text = (& $exe /enum firmware /v 2>&1 | ForEach-Object { [string]$_ }) -join "`n" }
        catch { return [pscustomobject]@{ Ok = $false; Error = 'bcdedit could not be run: ' + $_.Exception.Message; Map = @{} } }
    }
    $blocks = New-Object System.Collections.Generic.List[object]
    $cur = $null; $lastKey = ''
    foreach ($ln in ($Text -split "`r?`n")) {
        if ($ln -match '^\s*$' -or $ln -match '^-{3,}') { $cur = $null; $lastKey = ''; continue }
        $m = [regex]::Match($ln, '^(\S+)\s+(.*)$')
        if ($m.Success) {
            if (-not $cur) { $cur = @{ Order = (New-Object System.Collections.Generic.List[string]) }; $blocks.Add($cur) }
            $k = $m.Groups[1].Value.ToLower(); $v = $m.Groups[2].Value.Trim()
            $cur[$k] = $v; $lastKey = $k
            if ($k -eq 'displayorder') { $cur.Order.Add($v.ToLower()) }
            continue
        }
        $c = [regex]::Match($ln, '^\s+(\{[0-9A-Fa-f-]+\})\s*$')
        if ($c.Success -and $cur -and $lastKey -eq 'displayorder') { $cur.Order.Add($c.Groups[1].Value.ToLower()) }
    }
    $fw = @($blocks | Where-Object { $_['identifier'] -and ($_['identifier'].ToLower() -eq $script:UwFwBootMgr -or $_['identifier'] -eq '{fwbootmgr}') })[0]
    if (-not $fw) { return [pscustomobject]@{ Ok = $false; Error = 'bcdedit shows no firmware boot manager ({fwbootmgr}).'; Map = @{} } }
    $desc = @{}
    foreach ($b in $blocks) { if ($b['identifier']) { $desc[$b['identifier'].ToLower()] = [string]$b['description'] } }
    $order = @($State.Order)
    if ($fw.Order.Count -ne $order.Count) {
        return [pscustomobject]@{ Ok = $false; Error = ('Boot repair stopped. Windows reports ' + $fw.Order.Count + $(if ($fw.Order.Count -eq 1) { ' boot entry' } else { ' boot entries' }) + ' but the PC''s firmware reports ' + $order.Count + ', so nothing could be changed safely. Nothing was written.'); Map = @{} }
    }
    $byNum = @{}; foreach ($e in $State.Entries) { $byNum[$e.Number] = $e }
    $map = @{}
    for ($i = 0; $i -lt $order.Count; $i++) {
        $n = $order[$i]; $g = $fw.Order[$i]
        $want = ''; if ($byNum.ContainsKey($n) -and $byNum[$n].Option) { $want = $byNum[$n].Option.Description.Trim() }
        $have = ''; if ($desc.ContainsKey($g)) { $have = $desc[$g].Trim() }
        if ($want -ne $have -and ($want -or $have)) {
            return [pscustomobject]@{ Ok = $false; Error = ('Place ' + ($i + 1) + ': the firmware says "' + $want + '", bcdedit says "' + $have + '": not matched, nothing will be written.'); Map = @{} }
        }
        $map[$n] = $g
    }
    return [pscustomobject]@{ Ok = $true; Error = ''; Map = $map }
}

function Invoke-EfiPlanChanges {
    # carries out Get-EfiPlanChanges' list. -Runner { param($Exe, [string[]]$ArgList) -> exit code } runs bcdedit
    # (Boot repair passes its Invoke-Logged; tests pass a recorder). -Direct writes UEFI variables directly via
    # $Writer (SetFirmwareEnvironmentVariableExW) when bcdedit.exe is absent (LiberNT / 2607A2).
    # Returns the list of what failed ('' list = all done).
    param($State, $Ops, $Map, [scriptblock]$Runner, [switch]$DryRun, [scriptblock]$Log = { param($t) }, [scriptblock]$Writer, [switch]$Direct)
    if (-not $Writer) { $Writer = { param($Name, $Bytes) Write-UwVariable -Name $Name -Bytes $Bytes -DryRun:$DryRun -Log $Log } }
    $bcd = Join-Path $env:SystemRoot 'System32\bcdedit.exe'
    $fail = New-Object System.Collections.Generic.List[string]
    $hasOrderOp = [bool](@($Ops | Where-Object { $_.Op -eq 'order' }).Count)
    $deleted = New-Object System.Collections.Generic.List[int]
    # turn off / on first (our own write, one bit), then deletes, then the order, then the one-time start
    foreach ($op in @($Ops | Where-Object { $_.Op -eq 'active' })) {
        if (-not $op.Value -and $null -ne $State.Current -and $op.Number -eq $State.Current) {
            $fail.Add($op.Text + ': refused (cannot turn off the entry that started this PC)')
            continue
        }
        $name = Format-EbBootName $op.Number
        if (-not $State.Raw.Contains($name)) { $fail.Add($name + ': not read, not changed'); continue }
        $b = [byte[]]$State.Raw[$name].Clone()
        if ($op.Value) { $b[0] = $b[0] -bor 1 } else { $b[0] = $b[0] -band 0xFE }
        $r = & $Writer $name $b
        if ($r -ne 0) { $fail.Add($op.Text + ': Windows error ' + $r) }
    }
    foreach ($op in @($Ops | Where-Object { $_.Op -eq 'delete' })) {
        if ($null -ne $State.Current -and $op.Number -eq $State.Current) {
            $fail.Add($op.Text + ': refused (cannot delete the entry that started this PC)')
            continue
        }
        if ($Direct) {
            $r = & $Writer (Format-EbBootName $op.Number) ([byte[]]@())
            if ($r -ne 0) { $fail.Add($op.Text + ': Windows error ' + $r) } else { $deleted.Add([int]$op.Number) }
        } elseif ($Map.ContainsKey($op.Number)) {
            $r = & $Runner $bcd @('/delete', $Map[$op.Number])
            if ($r -ne 0) { $fail.Add($op.Text + ': bcdedit exit ' + $r) }
        } else {
            & $Log ((Format-EbBootName $op.Number) + ' is not in the boot order, so bcdedit cannot see it: deleted by our own write')
            $r = & $Writer (Format-EbBootName $op.Number) ([byte[]]@())
            if ($r -ne 0) { $fail.Add($op.Text + ': Windows error ' + $r) }
        }
    }
    if ($Direct -and -not $hasOrderOp -and $deleted.Count -gt 0 -and $State.Order) {
        $kept = @($State.Order | Where-Object { $deleted -notcontains [int]$_ })
        if ($kept.Count -ne @($State.Order).Count) {
            $r = & $Writer 'BootOrder' (ConvertTo-EfiBootOrderBytes $kept)
            if ($r -ne 0) { $fail.Add('BootOrder (after delete): Windows error ' + $r) }
        }
    }
    foreach ($op in @($Ops | Where-Object { $_.Op -eq 'order' })) {
        if ($Direct) {
            $r = & $Writer 'BootOrder' (ConvertTo-EfiBootOrderBytes $op.Value)
            if ($r -ne 0) { $fail.Add('New boot order: Windows error ' + $r) }
            continue
        }
        $ids = @()
        foreach ($n in $op.Value) { if ($Map.ContainsKey($n)) { $ids += $Map[$n] } else { $ids = $null; break } }
        if (-not $ids) { $fail.Add('New boot order: an entry has no bcdedit id, order not changed'); continue }
        $r = & $Runner $bcd (@('/set', '{fwbootmgr}', 'displayorder') + $ids)
        if ($r -ne 0) { $fail.Add('New boot order: bcdedit exit ' + $r) }
    }
    foreach ($op in @($Ops | Where-Object { $_.Op -eq 'next' -or $_.Op -eq 'clearnext' })) {
        if ($Direct) {
            $nb = if ($op.Op -eq 'clearnext') { [byte[]]@() } else { [BitConverter]::GetBytes([uint16]$op.Number) }
            $r = & $Writer 'BootNext' $nb
            if ($r -ne 0) { $fail.Add($op.Text + ': Windows error ' + $r) }
            continue
        }
        if ($op.Op -eq 'clearnext') { $r = & $Runner $bcd @('/deletevalue', '{fwbootmgr}', 'bootsequence') }
        elseif ($Map.ContainsKey($op.Number)) { $r = & $Runner $bcd @('/set', '{fwbootmgr}', 'bootsequence', $Map[$op.Number]) }
        else { $fail.Add($op.Text + ': not in the boot order, bcdedit cannot pick it'); continue }
        if ($r -ne 0) { $fail.Add($op.Text + ': bcdedit exit ' + $r) }
    }
    return , $fail
}

function Restore-EfiBackup {
    # writes every saved entry back with its saved bytes, then the saved BootOrder (our own write). Entries made after
    # the backup stay; a one-time start (BootNext) is not restored. Returns the list of what failed.
    param($Backup, [switch]$DryRun, [scriptblock]$Log = { param($t) }, [scriptblock]$Writer)
    if (-not $Writer) { $Writer = { param($Name, $Bytes) Write-UwVariable -Name $Name -Bytes $Bytes -DryRun:$DryRun -Log $Log } }
    $fail = New-Object System.Collections.Generic.List[string]
    foreach ($e in @($Backup.Entries)) {
        if ([string]$e.Name -notmatch '^Boot[0-9A-F]{4}$') { $fail.Add([string]$e.Name + ': not a boot entry name, skipped'); continue }
        $b = ConvertFrom-EbHex ([string]$e.Hex)
        $o = ConvertFrom-EfiLoadOption $b
        if ($o.Error) { $fail.Add($e.Name + ': saved bytes are broken (' + $o.Error + '), skipped'); continue }
        $r = & $Writer ([string]$e.Name) $b
        if ($r -ne 0) { $fail.Add($e.Name + ': Windows error ' + $r) }
    }
    if ($Backup.BootOrder) {
        $r = & $Writer 'BootOrder' (ConvertFrom-EbHex ([string]$Backup.BootOrder))
        if ($r -ne 0) { $fail.Add('BootOrder: Windows error ' + $r) }
    }
    return , $fail
}

# End of IanitorUefiWrite.ps1 library.
