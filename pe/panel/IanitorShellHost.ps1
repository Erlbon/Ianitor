# PURE LIBRARY - dot-source from pe\panel\ianitor-menu.ps1 (defines functions, runs no UI).
#
# IanitorShellHost.ps1 - PE/live-system shell host & desktop watchdog helpers extracted from ianitor-menu.ps1:
#   - Win32 work-area and window-nudge bindings (Reflection.Emit; no C# compiler in live environments)
#   - Light-theme classic system colours
#   - RodaPE launcher, background log copy, and cmd fallback
#
# Uses caller-scoped $Ui, $InPE, $Sys, $Dir, $LogFile, $LogStamp, Write-MenuLog, Find-Stick.
# ASCII only.

function Get-SpiMethod {
    # user32!SystemParametersInfoW(uint action, uint uiParam, IntPtr pvParam, uint fWinIni) -> bool, bound once with
    # Reflection.Emit (no compiler in WinPE). Cached in $Ui so the timer's re-apply does not leak a dynamic assembly on
    # every tick. The RECT is passed as an IntPtr to unmanaged memory, so no struct type is needed. Same method serves
    # SPI_GETWORKAREA (0x30) and SPI_SETWORKAREA (0x2F).
    if ($Ui.SpiWa) { return $Ui.SpiWa }
    $asm = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly((New-Object Reflection.AssemblyName 'IanitorSpiWa'), 'Run')
    $tb = $asm.DefineDynamicModule('IanitorSpiWa').DefineType('SpiWa', 'Public, Class')
    $m = $tb.DefinePInvokeMethod('SystemParametersInfoW', 'user32.dll', [Reflection.MethodAttributes]'Public, Static, PinvokeImpl',
        [Reflection.CallingConventions]::Standard, [bool], [Type[]]@([uint32], [uint32], [IntPtr], [uint32]),
        [Runtime.InteropServices.CallingConvention]::Winapi, [Runtime.InteropServices.CharSet]::Unicode)
    $m.SetImplementationFlags('PreserveSig')
    $Ui.SpiWa = $tb.CreateType().GetMethod('SystemParametersInfoW')
    return $Ui.SpiWa
}

function Set-LightFrameColors {
    # 1532B (Erlend, 4 Dec 2026): in the light theme the WHOLE classic colour set goes light. The build writes the dark set
    # into the DEFAULT hive (Build-Ianitor.ps1, "Setting the Ianitor colours"); here, at boot on the light theme, the same
    # elements are set to Ianitor Light's colours (owntools\IanitorTheme.ps1) with user32!SetSysColors, bound with
    # Reflection.Emit like the work-area call (no compiler in WinPE). Untried in classic mode (30 Nov, with the Aero
    # style still in, it did nothing): the log line tells. NON-FATAL: any failure is logged and the boot goes on.
    # index = COLOR_* number; the values follow the build's element list
    $set = [ordered]@{
        0 = '238 240 245'    # Scrollbar (the track; the thumb is ButtonFace)
        1 = '238 240 245'    # Background
        2 = '238 240 245'    # ActiveTitle
        3 = '245 246 250'    # InactiveTitle
        4 = '255 255 255'    # Menu
        5 = '255 255 255'    # Window
        6 = '185 191 204'    # WindowFrame
        7 = '29 35 48'       # MenuText
        8 = '29 35 48'       # WindowText
        9 = '29 35 48'       # TitleText
        10 = '217 221 231'   # ActiveBorder
        11 = '217 221 231'   # InactiveBorder
        12 = '238 240 245'   # AppWorkspace
        13 = '138 100 16'    # Hilight (gold)
        14 = '255 255 255'   # HilightText
        15 = '245 246 250'   # ButtonFace
        16 = '185 191 204'   # ButtonShadow
        17 = '154 161 176'   # GrayText
        18 = '29 35 48'      # ButtonText
        19 = '154 161 176'   # InactiveTitleText
        20 = '255 255 255'   # ButtonHilight
        21 = '154 161 176'   # ButtonDkShadow
        22 = '238 240 245'   # ButtonLight
        23 = '29 35 48'      # InfoText
        24 = '245 246 250'   # InfoWindow
        26 = '138 100 16'    # HotTrackingColor
        27 = '238 240 245'   # GradientActiveTitle
        28 = '245 246 250'   # GradientInactiveTitle
        29 = '138 100 16'    # MenuHilight
        30 = '245 246 250'   # MenuBar
    }
    $ok = $false
    try {
        $asm = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly((New-Object Reflection.AssemblyName 'IanitorSysCol'), 'Run')
        $tb = $asm.DefineDynamicModule('IanitorSysCol').DefineType('SysCol', 'Public, Class')
        $m = $tb.DefinePInvokeMethod('SetSysColors', 'user32.dll', [Reflection.MethodAttributes]'Public, Static, PinvokeImpl',
            [Reflection.CallingConventions]::Standard, [bool], [Type[]]@([int], [int[]], [int[]]),
            [Runtime.InteropServices.CallingConvention]::Winapi, [Runtime.InteropServices.CharSet]::Unicode)
        $m.SetImplementationFlags('PreserveSig')
        $fn = $tb.CreateType().GetMethod('SetSysColors')
        $idx = New-Object 'System.Collections.Generic.List[int]'; $rgb = New-Object 'System.Collections.Generic.List[int]'
        foreach ($e in $set.GetEnumerator()) {   # not $set[$k]: an int index on an ordered table is the POSITION
            $c = @([string]$e.Value -split ' ' | ForEach-Object { [int]$_ })
            $idx.Add([int]$e.Key); $rgb.Add([int]($c[0] -bor ($c[1] -shl 8) -bor ($c[2] -shl 16)))   # COLORREF = 0x00BBGGRR
        }
        $ok = [bool]$fn.Invoke($null, @([int]$idx.Count, $idx.ToArray(), $rgb.ToArray()))
    } catch { Write-MenuLog ('frame colours: ' + $_.Exception.Message) }
    Write-MenuLog ('frame colours set: ' + $ok + ' (light, ' + $set.Count + ' elements)')
}

function Set-WorkArea([int]$TopBar, [int]$DockBar) {
    # reserve the top menu bar and the bottom dock so a maximised window stops at the bars instead of under them (the
    # clip, VM 28 Nov). Cairo is not the shell here, so nothing reserves the work area. A one-shot at Cairo start did
    # not hold (the window still reached the top, VM 28-29 Nov): Cairo's own bars reset it just after we ran. So the
    # wanted heights are remembered here and Sync-WorkArea re-applies them from the panel timer whenever they are wiped.
    $Ui.WaTop = $TopBar; $Ui.WaDock = $DockBar
    [void](Sync-WorkArea $true)
}

function Sync-WorkArea([bool]$Force = $false) {
    # GET the current work area; SET it only when it is not the reserved rect, so WM_SETTINGCHANGE is not broadcast every
    # tick (that would flicker open apps). Returns $true when it re-applies. The log tells the cause: re-applying again
    # and again means something keeps resetting it (Cairo) and this is the fix; the work area reading correct while a
    # window still clips means that app maximises to the monitor, not the work area (then a window-nudge is the next step).
    if ($null -eq $Ui.WaTop) { return $false }
    try {
        $spi = Get-SpiMethod
        $sw = $Ui.ScreenW; $sh = $Ui.ScreenH
        if (-not $sw -or -not $sh) { $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds; $sw = $b.Width; $sh = $b.Height }
        $wantTop = [int]$Ui.WaTop; $wantBottom = $sh - [int]$Ui.WaDock
        $rect = [Runtime.InteropServices.Marshal]::AllocHGlobal(16)
        try {
            [void]$spi.Invoke($null, @([uint32]0x30, [uint32]0, $rect, [uint32]0))        # SPI_GETWORKAREA
            $curTop = [Runtime.InteropServices.Marshal]::ReadInt32($rect, 4)
            $curBottom = [Runtime.InteropServices.Marshal]::ReadInt32($rect, 12)
            if (-not $Force -and $curTop -eq $wantTop -and $curBottom -eq $wantBottom) { return $false }
            [Runtime.InteropServices.Marshal]::WriteInt32($rect, 0, 0)                    # left
            [Runtime.InteropServices.Marshal]::WriteInt32($rect, 4, $wantTop)             # top
            [Runtime.InteropServices.Marshal]::WriteInt32($rect, 8, $sw)                  # right
            [Runtime.InteropServices.Marshal]::WriteInt32($rect, 12, $wantBottom)         # bottom
            $ok = $spi.Invoke($null, @([uint32]0x2F, [uint32]0, $rect, [uint32]0x02))     # SPI_SETWORKAREA, SPIF_SENDCHANGE
            Write-MenuLog ("work area set 0,$wantTop - $sw,$wantBottom (was top=$curTop bottom=$curBottom, ok=$ok, force=$Force)")
            return $true
        } finally { [Runtime.InteropServices.Marshal]::FreeHGlobal($rect) }
    } catch { Write-MenuLog ('work area: ' + $_.Exception.Message); return $false }
}

function Get-WinMethods {
    # user32 GetWindowRect / IsWindowVisible / SetWindowPos, bound once with Reflection.Emit (no compiler in WinPE), cached
    # in $Ui like the work-area call. The RECT goes as an IntPtr to unmanaged memory, so no struct type is needed.
    if ($Ui.WinM) { return $Ui.WinM }
    $asm = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly((New-Object Reflection.AssemblyName 'IanitorWinPos'), 'Run')
    $tb = $asm.DefineDynamicModule('IanitorWinPos').DefineType('WinPos', 'Public, Class')
    $attr = [Reflection.MethodAttributes]'Public, Static, PinvokeImpl'
    $defs = @(
        @('GetWindowRect', [bool], [Type[]]@([IntPtr], [IntPtr])),
        @('IsWindowVisible', [bool], [Type[]]@([IntPtr])),
        @('SetWindowPos', [bool], [Type[]]@([IntPtr], [IntPtr], [int], [int], [int], [int], [uint32]))
    )
    foreach ($d in $defs) {
        $m = $tb.DefinePInvokeMethod($d[0], 'user32.dll', $attr, [Reflection.CallingConventions]::Standard, $d[1], $d[2],
            [Runtime.InteropServices.CallingConvention]::Winapi, [Runtime.InteropServices.CharSet]::Unicode)
        $m.SetImplementationFlags('PreserveSig')
    }
    $t = $tb.CreateType()
    $Ui.WinM = @{ Rect = $t.GetMethod('GetWindowRect'); Visible = $t.GetMethod('IsWindowVisible'); Pos = $t.GetMethod('SetWindowPos') }
    return $Ui.WinM
}

function Sync-FullScreenWindows {
    # Some programs draw their own window and maximise to the whole monitor, ignoring the reserved work area, so they sit
    # under Cairo's top bar and dock (VM 30 Nov: Partition Expert; Dossier's first launch). Decided A (Erlend, 30 Nov):
    # any program's main window that is full width and reaches under a bar is moved into the work area. Cairo's own
    # windows, the wallpaper and this panel are left alone; a normal maximised window already stops at the work area, so
    # it never matches. Logged once per window.
    if ($null -eq $Ui.WaTop) { return }
    try {
        $w = Get-WinMethods
        $sw = $Ui.ScreenW; $sh = $Ui.ScreenH
        if (-not $sw -or -not $sh) { $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds; $sw = $b.Width; $sh = $b.Height }
        if (-not $Ui.Nudged) { $Ui.Nudged = @{} }
        $rect = [Runtime.InteropServices.Marshal]::AllocHGlobal(16)
        try {
            foreach ($p in [System.Diagnostics.Process]::GetProcesses()) {
                try {
                    $h = $p.MainWindowHandle
                    # left alone: Cairo, this panel, and WallpaperHost (Windows' own wallpaper window, whole-screen on
                    # purpose: moving it left a black strip behind the dock, VM 30 Nov), and dwm (LiberNT's compositor draws
                    # the whole screen in its window)
                    if ($h -eq [IntPtr]::Zero -or $p.Id -eq $PID -or $p.ProcessName -in @('Roda', 'WallpaperHost', 'dwm')) { continue }
                    if (-not $w.Visible.Invoke($null, @($h))) { continue }
                    if (-not $w.Rect.Invoke($null, @($h, $rect))) { continue }
                    $l = [Runtime.InteropServices.Marshal]::ReadInt32($rect, 0); $t = [Runtime.InteropServices.Marshal]::ReadInt32($rect, 4)
                    $r = [Runtime.InteropServices.Marshal]::ReadInt32($rect, 8); $bt = [Runtime.InteropServices.Marshal]::ReadInt32($rect, 12)
                    # full width (maximised-like) AND reaching under the top bar or the dock. Not only "the whole
                    # screen": Dossier's first window (VM 30 Nov) maximised under the top bar only, and was missed.
                    $top = [int]$Ui.WaTop; $hgt = $sh - $top - [int]$Ui.WaDock
                    if ($l -gt 0 -or $r -lt $sw) { continue }
                    # a normal maximised window sticks out by its invisible border (about 8 px) on every side: allow 12
                    if ($t -ge ($top - 12) -and $bt -le ($top + $hgt + 12)) { continue }
                    $ok = $w.Pos.Invoke($null, @($h, [IntPtr]::Zero, 0, $top, $sw, $hgt, [uint32]0x14))   # SWP_NOZORDER | SWP_NOACTIVATE
                    $key = [string]$h
                    if (-not $Ui.Nudged[$key]) {
                        $Ui.Nudged[$key] = $true
                        Write-MenuLog ("full-screen window moved into the work area: {0} ({1},{2}-{3},{4} -> 0,{5} {6}x{7}, ok={8})" -f $p.ProcessName, $l, $t, $r, $bt, $top, $sw, $hgt, $ok)
                    }
                } catch { }
                finally { try { $p.Dispose() } catch { } }
            }
        } finally { [Runtime.InteropServices.Marshal]::FreeHGlobal($rect) }
    } catch { Write-MenuLog ('window check: ' + $_.Exception.Message) }
}

function Test-ShellWindow {
    # user32!GetShellWindow: does a program (Explorer, or Roda with /Shell=true) hold the shell's window?
    if (-not $Ui.ShellWin) {
        $asm = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly((New-Object Reflection.AssemblyName 'IanitorShellWin'), 'Run')
        $tb = $asm.DefineDynamicModule('IanitorShellWin').DefineType('ShellWin', 'Public, Class')
        $m = $tb.DefinePInvokeMethod('GetShellWindow', 'user32.dll', [Reflection.MethodAttributes]'Public, Static, PinvokeImpl',
            [Reflection.CallingConventions]::Standard, [IntPtr], [Type[]]@(),
            [Runtime.InteropServices.CallingConvention]::Winapi, [Runtime.InteropServices.CharSet]::Unicode)
        $m.SetImplementationFlags('PreserveSig')
        $Ui.ShellWin = $tb.CreateType().GetMethod('GetShellWindow')
    }
    return ($Ui.ShellWin.Invoke($null, @()) -ne [IntPtr]::Zero)
}

function Get-ShellFallback([string]$Dir) {
    # the program that is the shell's fallback on the LiberNT CD, where Roda is the shell; $null elsewhere
    $vbs = Join-Path $env:SystemDrive 'Ianitor\libernt-start.vbs'
    if ((Test-Path -LiteralPath (Join-Path $Dir 'ianitor-rodashell.flag')) -and (Test-Path -LiteralPath $vbs)) { return $vbs }
    return $null
}

function Sync-ShellFallback {
    # LiberNT's winlogon starts the shell again a second after it ended, but not after exit code 1 (as Windows), nor when
    # Roda ended before it had the shell's window. So: 5 s after a 1 (a sign-out gives 1 too), else after 20 s with no shell.
    if (-not $Ui.ShellGone) { return }
    if (Test-ShellWindow) { $Ui.ShellGone = $null; return }
    if (([DateTime]::Now - $Ui.ShellGone).TotalSeconds -lt $(if ($Ui.ShellGoneCode -eq 1) { 5 } else { 20 })) { return }
    $Ui.ShellGone = $null
    $vbs = Get-ShellFallback $env:SystemRoot
    if (-not $vbs) { return }
    Write-MenuLog 'no shell: starting Explorer'
    Start-Process -FilePath (Join-Path $Sys 'wscript.exe') -ArgumentList '//B', '//NoLogo', $vbs
}

function Start-Roda {
    $exe = Join-Path $env:SystemDrive 'Program Files\Roda\Roda.exe'     # Roda 439A (2 Dec 2026)
    if (Get-Process -Name Roda -ErrorAction SilentlyContinue) { return }
    if (-not (Test-Path $exe)) { Write-MenuLog "no Roda at $exe"; return }
    # Cairo reads the shell folders (desktop, Places, icons) on a background thread; passing IShellFolder across needs
    # the shell's proxy DLL registered. Plain WinPE has neither (first VM run, 28 Nov: "Unable to cast COM object ...
    # to interface type IShellFolder", empty folders, blank dock icons). The build adds actxprxy.dll; register it here.
    $proxy = Join-Path $Sys 'actxprxy.dll'
    if (Test-Path $proxy) {
        $r = Start-Process -FilePath (Join-Path $Sys 'regsvr32.exe') -ArgumentList '/s', $proxy -Wait -PassThru
        Write-MenuLog "regsvr32 actxprxy.dll: exit $($r.ExitCode)"
    }
    # never turn the screen off: WinPE runs the Balanced plan, and in the Hyper-V VM the picture did not come back after
    # the screen went off (second VM run, 28 Nov: black and frozen after some idle minutes, VM still running)
    # 1 Dec 2026 (Erlend: "the biggest wait now is ... when the desktop background appears and until cairo is loaded"):
    # the five calls took 1 s each, one after the other, BEFORE Cairo (boot log 20:14:01-05). Cairo does not need them,
    # so they now run in ONE hidden cmd that is not waited for; its output goes to X:\ianitor-powercfg.log.
    try {
        $pc = Join-Path $Sys 'powercfg.exe'
        if (Test-Path -LiteralPath $pc) {
            $pcLog = Join-Path $env:SystemDrive 'ianitor-powercfg.log'
            $pcSteps = @(@('/setactive 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c', '/change monitor-timeout-ac 0', '/change standby-timeout-ac 0',
                           '/change monitor-timeout-dc 0', '/change standby-timeout-dc 0') |
                         ForEach-Object { $pc + ' ' + $_ + ' >> ' + $pcLog + ' 2>&1 & echo powercfg ' + $_ + ': exit !errorlevel! >> ' + $pcLog })
            $pcCmd = '/c "' + ($pcSteps -join ' & ') + '"'
            Start-Process -FilePath (Join-Path $Sys 'cmd.exe') -ArgumentList ('/v:on ' + $pcCmd) -WindowStyle Hidden
            Write-MenuLog ('powercfg: 5 settings started in the background (log ' + $pcLog + ')')
        }
    } catch { Write-MenuLog ('powercfg: ' + $_.Exception.Message) }
    # a heartbeat apart from this panel: a hidden cmd loop writes the time to <stick>\ianitorpe\logs\ianitor-heartbeat-<time>.txt every
    # 30 s. Third VM run (28 Nov): the panel's logs stopped reaching the stick 10 min after boot. If the heartbeat goes on
    # after the panel's log stops, only the panel stood still; if both stop, the whole PE (or its disk) did.
    try {
        $hbStick = Find-Stick
        # 293: ONE heartbeat per session. Restart Cairo calls this again; a second endless writer would keep the stick
        # busy (and "safe removal" would fail), so a running heartbeat is kept.
        $hbUp = $false
        if ($Ui.HbProc) { try { $hbUp = -not $Ui.HbProc.HasExited } catch { } }
        if ($hbUp) { Write-MenuLog ('heartbeat: already running (pid ' + $Ui.HbProc.Id + ')') }
        elseif ($hbStick) {
            if ($Ui.HbProc) { try { $Ui.HbProc.Dispose() } catch { }; $Ui.HbProc = $null }
            $hbDir = Join-Path $hbStick 'ianitorpe\logs'
            New-Item -ItemType Directory -Force -Path $hbDir | Out-Null
            $hbFile = Join-Path $hbDir ('ianitor-heartbeat-' + $LogStamp + '.txt')
            $hbCmd = '/v:on /c "for /l %i in (0,0,1) do @(echo !date! !time!>>' + $hbFile + ' & ping -n 31 127.0.0.1 >nul)"'
            $Ui.HbProc = Start-Process -FilePath (Join-Path $Sys 'cmd.exe') -ArgumentList $hbCmd -WindowStyle Hidden -PassThru
            Write-MenuLog "heartbeat: $hbFile"
        } else { Write-MenuLog 'heartbeat: no stick found' }
    } catch { Write-MenuLog ('heartbeat: ' + $_.Exception.Message) }
    # desktop icons: the build writes them to the SYSTEM profile's Desktop, but Cairo showed none (second VM run). Copy
    # them to wherever the shell says this user's Desktop is, and log that place, before Cairo reads it.
    try {
        $dsk = [Environment]::GetFolderPath('Desktop')
        $src = Join-Path $Dir 'Desktop'
        Write-MenuLog "Desktop folder: '$dsk'; icons from $src"
        if ($dsk -and (Test-Path $src)) {
            New-Item -ItemType Directory -Force -Path $dsk | Out-Null
            Copy-Item (Join-Path $src '*.lnk') $dsk -Force
            Write-MenuLog ('Desktop now: ' + ((Get-ChildItem $dsk -Name) -join ', '))
        }
    } catch { Write-MenuLog ('desktop icons: ' + $_.Exception.Message) }
    # -RodaShell experiment build: a marker makes us launch Roda with /Shell=true, so it runs as the PE shell.
    # "Running as shell" = (GetShellWindow()==0 && !NoShell) || Shell; in the VM GetShellWindow() was non-zero, so only
    # the /Shell option forces it. Microsoft.Extensions.Configuration binds it as key=value (Cairo uses /restart=true).
    $cargs = @()
    if (Test-Path (Join-Path $env:SystemRoot 'ianitor-rodashell.flag')) { $cargs = @('/Shell=true'); Write-MenuLog 'Roda: /Shell=true (run as shell)' }
    # crash dump (1 Dec, keyboard list crash): .NET writes a dump with its own createdump.exe when the process dies of
    # a native fault, to the stick's logs folder. Set for Roda only (removed again after the start).
    $script:RodaDumpDir = $null
    if ($hbStick) {
        $script:RodaDumpDir = Join-Path $hbStick 'ianitorpe\logs'
        $env:DOTNET_DbgEnableMiniDump = '1'
        $env:DOTNET_DbgMiniDumpType = '2'
        $env:DOTNET_DbgMiniDumpName = Join-Path $script:RodaDumpDir 'roda-crash-%p.dmp'
        $env:DOTNET_CreateDumpDiagnostics = '1'
    }
    Write-MenuLog 'starting Roda'
    $script:RodaExitLogged = $false
    $Ui.ShellGone = $null
    if ($script:RodaProc) { try { $script:RodaProc.Dispose() } catch { }; $script:RodaProc = $null }
    try {
        if ($cargs) { $script:RodaProc = Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) -ArgumentList $cargs -PassThru }
        else { $script:RodaProc = Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) -PassThru }
        $null = $script:RodaProc.Handle   # keep the handle, so ExitCode can be read after it ends
        Write-MenuLog ('Roda pid {0}; crash dumps to {1}' -f $script:RodaProc.Id, $script:RodaDumpDir)
    } finally {
        foreach ($n in 'DOTNET_DbgEnableMiniDump', 'DOTNET_DbgMiniDumpType', 'DOTNET_DbgMiniDumpName', 'DOTNET_CreateDumpDiagnostics') {
            Remove-Item ('Env:' + $n) -ErrorAction SilentlyContinue
        }
    }
    # wait (up to 20 s) until Cairo has a window, so the panel opens above its desktop
    for ($i = 0; $i -lt 40; $i++) {
        $p = Get-Process -Name Roda -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 }
        if ($p) { break }
        Start-Sleep -Milliseconds 500
    }
    Start-Sleep -Seconds 1
    # reserve the bar heights so maximised windows stop at them (tune if the gap is wrong: Cairo menu bar ~24, dock ~44
    # at 1024x768 / 100% DPI). Set after Cairo's bars exist, so it overrides whatever Cairo set.
    if ($InPE) { Set-WorkArea 24 44 }
}

function Start-LogCopy {
    # 289: the 30 s copy of the boot logs to <stick>\ianitorpe\logs runs in ONE hidden cmd that the panel does not wait
    # for, so a slow or busy stick no longer stops the window. The next copy starts only when the last one has ended.
    # The boot logs keep the one naming (67A): X:\ianitor-menu.log -> ianitor-menu-<session start>.txt; Roda's own
    # logs go to logs\roda under their own names (the Logs viewer lists them too; was logs\cairo before 439A).
    if ($Ui.CopyProc) {
        try { if (-not $Ui.CopyProc.HasExited) { return } } catch { }
        try { $Ui.CopyProc.Dispose() } catch { }
        $Ui.CopyProc = $null
    }
    if (-not $Ui.LogStick) { $Ui.LogStick = Find-Stick }
    if (-not $Ui.LogStick) { return }
    $to = Join-Path $Ui.LogStick 'ianitorpe\logs'
    $steps = New-Object System.Collections.Generic.List[string]
    $steps.Add('md "' + $to + '\roda" 2>nul')
    foreach ($lf in @($LogFile, (Join-Path $env:SystemDrive 'ianitor-notae.log'), (Join-Path $env:SystemDrive 'ianitor-notae-err.log'),
                      (Join-Path $env:SystemDrive 'ianitor-override.log'), (Join-Path $env:SystemDrive 'ianitor-wifi.log'))) {   # Wi-Fi (1 Dec): + the Wi-Fi boot log
        if (Test-Path -LiteralPath $lf) {
            $nm = [IO.Path]::GetFileNameWithoutExtension($lf) + '-' + $LogStamp + '.txt'
            $steps.Add('copy /y "' + $lf + '" "' + (Join-Path $to $nm) + '" >nul 2>&1')
        }
    }
    $rodaLogs = Join-Path $env:SystemRoot 'System32\config\systemprofile\AppData\Local\Roda\Logs'
    if (Test-Path -LiteralPath $rodaLogs) { $steps.Add('copy /y "' + $rodaLogs + '\*" "' + $to + '\roda\" >nul 2>&1') }
    $si = New-Object System.Diagnostics.ProcessStartInfo (Join-Path $Sys 'cmd.exe')
    $si.Arguments = '/c "' + ($steps -join ' & ') + '"'
    $si.UseShellExecute = $false; $si.CreateNoWindow = $true
    $Ui.CopyProc = [System.Diagnostics.Process]::Start($si)
}

function Get-MemoryStatus {
    # kernel32!GlobalMemoryStatusEx(IntPtr lpBuffer) -> bool, bound once with Reflection.Emit (no compiler in live env).
    # Replaces synchronous Get-CimInstance Win32_OperatingSystem on the UI thread (sub-ms, no WMI stalls).
    # MEMORYSTATUSEX is 64 bytes: dwLength at 0, ullTotalPhys at 8, ullAvailPhys at 16.
    if (-not $Ui.MemStat) {
        $asm = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly((New-Object Reflection.AssemblyName 'IanitorMemStat'), 'Run')
        $tb = $asm.DefineDynamicModule('IanitorMemStat').DefineType('MemStat', 'Public, Class')
        $m = $tb.DefinePInvokeMethod('GlobalMemoryStatusEx', 'kernel32.dll', [Reflection.MethodAttributes]'Public, Static, PinvokeImpl',
            [Reflection.CallingConventions]::Standard, [bool], [Type[]]@([IntPtr]),
            [Runtime.InteropServices.CallingConvention]::Winapi, [Runtime.InteropServices.CharSet]::Unicode)
        $m.SetImplementationFlags('PreserveSig')
        $Ui.MemStat = $tb.CreateType().GetMethod('GlobalMemoryStatusEx')
    }
    $buf = [Runtime.InteropServices.Marshal]::AllocHGlobal(64)
    try {
        [Runtime.InteropServices.Marshal]::WriteInt32($buf, 0, 64)
        $ok = [bool]$Ui.MemStat.Invoke($null, @($buf))
        if (-not $ok) { return $null }
        $total = [Runtime.InteropServices.Marshal]::ReadInt64($buf, 8)
        $avail = [Runtime.InteropServices.Marshal]::ReadInt64($buf, 16)
        return @{ TotalMB = ($total / 1MB); FreeMB = ($avail / 1MB) }
    } finally { [Runtime.InteropServices.Marshal]::FreeHGlobal($buf) }
}

function Start-Fallback {
    # the cmd menu, in its own window; when it closes, the panel is tried again
    Write-MenuLog 'fallback: ianitor-menu.cmd'
    $cmdMenu = Join-Path $Sys 'ianitor-menu.cmd'
    if (Test-Path $cmdMenu) { Start-Process -FilePath (Join-Path $Sys 'cmd.exe') -ArgumentList '/c', $cmdMenu, 'nobg' -Wait }
    else { Start-Process -FilePath (Join-Path $Sys 'cmd.exe') -ArgumentList '/k', 'title IanitorPE (menu missing)' -Wait }
}
