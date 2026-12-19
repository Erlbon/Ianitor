# PURE LIBRARY - dot-source from pe\panel\ianitor-menu.ps1 (defines functions, runs no UI).
#
# IanitorKeyboard.ps1 - keyboard layout and time-zone helpers extracted from ianitor-menu.ps1.
# $Keyboards stays declared in ianitor-menu.ps1 so Build-Ianitor.ps1, ianitor-builder.ps1, and check.ps1
# continue reading it unchanged.
#
# Uses caller-scoped $Keyboards, $Ui, $InPE, $DryRun, $Sys, Write-MenuLog, Find-Stick, Get-SpiMethod.
# ASCII only.

function Set-ZoneForKeyboard([string]$Code) {
    $k = @($Keyboards | Where-Object { $_.Code -eq $Code })[0]
    if (-not $k -or -not $k.Tz) { Write-MenuLog "time zone: left as is for keyboard $Code"; return }
    if ($DryRun -or -not $InPE) { Write-Host "DRYRUN/not in a live system: would run Set-TimeZone -Id '$($k.Tz)'"; return }
    # The PC's clock chip holds LOCAL time and WinPE read it in the old zone at boot. Changing the zone alone keeps that
    # wrong UTC and shifts the shown clock (30 Nov VM: 01:44 became 10:44). So keep the local time as read: change the
    # zone, then set the local clock back to what it showed. Skip when the zone is already right.
    try {
        if ((Get-TimeZone).Id -eq $k.Tz) { Write-MenuLog ('time zone: already ' + $k.Tz); return }
        $before = Get-Date
        Set-TimeZone -Id $k.Tz -ErrorAction Stop
        [void](Set-Date -Date $before -ErrorAction Stop)
        Write-MenuLog ('time zone: ' + $k.Tz + ', local time kept at ' + $before.ToString('HH:mm:ss'))
    } catch { Write-MenuLog ('time zone ' + $k.Tz + ' failed: ' + $_.Exception.Message) }
}

function Get-KeyboardName([string]$Code) {
    foreach ($k in $Keyboards) { if ($k.Code -eq $Code) { return $k.Name } }
    return $Code
}

function Get-StickKeyboard {
    # the stick's setting: the first line that is not empty and not a # comment; a name from $Keyboards or a raw code
    $code = '0414:00000414'
    $st = Find-Stick
    $f = if ($st) { Join-Path $st 'ianitorpe\keyboard.txt' } else { $null }
    if ($f -and (Test-Path -LiteralPath $f)) {
        try {
            $line = @(Get-Content -LiteralPath $f | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -notmatch '^#' })[0]
            if ($line) {
                $hit = @($Keyboards | Where-Object { $_.Id -eq $line.ToLowerInvariant() -or $_.Name -eq $line })[0]
                if ($hit) { $code = $hit.Code }
                elseif ($line -match '^[0-9a-fA-F]{4}:[0-9a-fA-F]{8}$') { $code = $line.ToLowerInvariant() }
                else { Write-MenuLog "keyboard.txt: '$line' is not a known layout; using Norwegian" }
            }
        } catch { Write-MenuLog ('keyboard.txt: ' + $_.Exception.Message) }
    }
    return $code
}

function Set-Keyboard([string]$Code) {
    Write-MenuLog "keyboard: $Code ($(Get-KeyboardName $Code))"
    if ($DryRun -or -not $InPE) { Write-Host "DRYRUN/not in a live system: would set the keyboard layout $Code"; $Ui.Kbd = $Code; return $true }
    if (-not (Test-Path -LiteralPath (Join-Path $Sys 'wpeutil.exe'))) {
        # 2607A2 rule (no PE assumption): a live system without WinPE's wpeutil (LiberNT) - the Windows call that sets the
        # default layout for the programs started after it, plus this panel's own switch. Untried on LiberNT (no keyboard
        # check in the VM yet); a failure is shown and logged.
        $hkl = Set-ProcessKeyboard $Code
        if (Set-DefaultKeyboard $hkl) { $Ui.Kbd = $Code; return $true }
        $Ui.Message = 'Could not set the keyboard on this system (no wpeutil, and the Windows call failed).'
        return $false
    }
    $ErrorActionPreference = 'Continue'
    $out = & (Join-Path $Sys 'wpeutil.exe') SetKeyboardLayout $Code 2>&1 | Out-String
    if ($LASTEXITCODE -eq 0) { $Ui.Kbd = $Code; [void](Set-ProcessKeyboard $Code); return $true }
    Write-MenuLog ("wpeutil SetKeyboardLayout $Code failed: " + $out.Trim())
    $Ui.Message = 'Could not set the keyboard: ' + $out.Trim()
    return $false
}

function Set-ProcessKeyboard([string]$Code) {
    # 1 Dec 2026 (VM 19:59: "still starts up with US, but switches to NO when you click"): wpeutil only reaches programs
    # started AFTER it, and this panel started before it, so the panel's own window - the one in front at boot, which the
    # top bar's keyboard item reads - stayed US. Activate the layout for this whole process too:
    # user32!LoadKeyboardLayoutW(klid, KLF_ACTIVATE 0x1 | KLF_SUBSTITUTE_OK 0x2 | KLF_SETFORPROCESS 0x100), bound with
    # Reflection.Emit like Get-SpiMethod (no compiler in WinPE). Failure is only logged.
    try {
        $klid = ($Code -split ':')[-1]
        if (-not $Ui.LoadKl) {
            $asm = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly((New-Object Reflection.AssemblyName 'IanitorKl'), 'Run')
            $tb = $asm.DefineDynamicModule('IanitorKl').DefineType('Kl', 'Public, Class')
            $m = $tb.DefinePInvokeMethod('LoadKeyboardLayoutW', 'user32.dll', [Reflection.MethodAttributes]'Public, Static, PinvokeImpl',
                [Reflection.CallingConventions]::Standard, [IntPtr], [Type[]]@([string], [uint32]),
                [Runtime.InteropServices.CallingConvention]::Winapi, [Runtime.InteropServices.CharSet]::Unicode)
            $m.SetImplementationFlags('PreserveSig')
            $Ui.LoadKl = $tb.CreateType().GetMethod('LoadKeyboardLayoutW')
        }
        $hkl = [IntPtr]$Ui.LoadKl.Invoke($null, @([string]$klid, [uint32]0x103))
        Write-MenuLog ('keyboard: this panel now uses ' + $klid + ' (HKL ' + $hkl.ToInt64().ToString('X8') + ')')
        return $hkl
    } catch { Write-MenuLog ('keyboard: could not switch the panel itself: ' + $_.Exception.Message) }
    return [IntPtr]::Zero
}

function Set-DefaultKeyboard([IntPtr]$Hkl) {
    # 2607A2, a live system without wpeutil: user32!SystemParametersInfoW(SPI_SETDEFAULTINPUTLANG 0x5A, 0, &hkl,
    # SPIF_SENDCHANGE 2): the default layout for programs started after this. -> $true / $false
    # No SPIF_UPDATEINIFILE: LiberNT refuses the whole call with it, and a live system keeps nothing anyway.
    if ($Hkl -eq [IntPtr]::Zero) { return $false }
    $mem = [IntPtr]::Zero
    try {
        $mem = [Runtime.InteropServices.Marshal]::AllocHGlobal([IntPtr]::Size)
        [Runtime.InteropServices.Marshal]::WriteIntPtr($mem, $Hkl)
        $ok = [bool]((Get-SpiMethod).Invoke($null, @([uint32]0x5A, [uint32]0, $mem, [uint32]2)))
        Write-MenuLog ('keyboard: default layout for new programs set: ' + $ok)
        return $ok
    } catch { Write-MenuLog ('keyboard: the default layout could not be set: ' + $_.Exception.Message); return $false }
    finally { if ($mem -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::FreeHGlobal($mem) } }
}

function Save-StickKeyboard([string]$Code) {
    $st = Find-Stick
    if (-not $st) { $Ui.Message = 'The stick was not found: the default was not saved.'; return }
    $id = @($Keyboards | Where-Object { $_.Code -eq $Code })[0]
    $val = if ($id) { $id.Id } else { $Code }
    $f = Join-Path $st 'ianitorpe\keyboard.txt'
    if ($DryRun) { Write-Host "DRYRUN: would write '$val' to $f"; $Ui.Message = "Saved: $(Get-KeyboardName $Code) is the stick's default."; return }
    try {
        New-Item -ItemType Directory -Force -Path (Split-Path $f) | Out-Null
        [IO.File]::WriteAllText($f, ("# Ianitor keyboard layout: no, us, uk, se, dk, fi, de, fr, or a code like 0414:00000414`r`n" + $val + "`r`n"), [Text.Encoding]::ASCII)
        $Ui.Message = "Saved: $(Get-KeyboardName $Code) is the stick's default."
        Write-MenuLog "keyboard.txt written: $val"
        Set-ZoneForKeyboard $Code
    } catch { $Ui.Message = 'Could not save on the stick: ' + $_.Exception.Message }
}
