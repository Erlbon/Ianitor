<#
  ianitor-agent.ps1 - the developer test agent (1838A, 6 Dec 2026). Part of Ianitor. Licence: MIT (see LICENSE).

  Baked into the PE ONLY by a developer build (Options.DevAgent, the builder's Developer section, 1840A); a user's stick
  never has it, and the engine refuses DevAgent in a release build. It lets a test round on the host talk to IanitorPE
  in a virtual machine over a serial cable (1837B: the VM's COM1 is a pipe on the host).

  Started hidden from winpeshl's background line. It hands itself to a hidden copy and returns at once, so the line goes
  on. The copy:
   1. names COM1. Windows PE has the serial port (ACPI\PNP0501\1, service Serial) but not the ports class installer that
      gives it a COM name, so it writes PortName = COM1 under the port's Device Parameters and restarts the device with
      pnputil. The first open right after the restart can fail ("insufficient system resources"), so it waits and tries
      again (-OpenTries times, -OpenWaitSec apart).
   2. answers one JSON request per line:
        {"id":1,"op":"ping"}  ->  {"id":1,"ok":true,"result":{...}}   or   {"id":1,"ok":false,"error":"..."}
      ops: ping; run (cmd, shell = cmd|powershell, timeoutSec, maxBytes); read (path, offset, max: the bytes as base64);
      windows (the top-level windows); screen (scale, format = png|jpg: this PE's own screen as base64); roda (cmd, args:
      passed to Roda's control channel, 1839D; answers "no channel" while RodaPE has none); again (id, parts: send
      pieces of the last answer again).
      The serial cable loses bytes (6 Dec, Hyper-V: runs of 13-16 bytes, a few per 50 KB), so the answer goes in pieces,
      one line each:   @<id> <piece> <pieces> <md5, first 8 hex> <up to 1024 characters of the answer's JSON>
      The client checks each piece and asks for lost or damaged ones with "again". A request with the id of the last
      answer gets that answer again and is not run twice.
      At start it writes {"id":0,"event":"hello",...} as a plain line; a client skips every line it is not waiting for.
  The host end: dev\Invoke-IanitorAgent.ps1. Log: X:\ianitor-agent.log (or -Log). ASCII only.

  Test mode (tests\builder\check.ps1, on the build machine): -Child -PipeName <name> serves a local named pipe instead of
  COM1 and names nothing, until it is stopped; -TestDamage N damages every Nth piece of a first send, as the cable does.
  -PaceMs: a pause after each piece (0 by default: in the 6 Dec measurements a pause did not make the cable lose less).
#>
param([switch]$Child, [string]$Port = 'COM1', [string]$Device = 'ACPI\PNP0501\1', [int]$OpenTries = 30, [int]$OpenWaitSec = 5,
      [string]$PipeName = '', [string]$RodaPipe = '', [string]$Log = '', [int]$PaceMs = 0, [int]$TestDamage = 0)
$PSDefaultParameterValues['ConvertFrom-Json:DateKind'] = 'String'   # PowerShell 7 turns ISO times in JSON into DateTime; keep them as text, as 5.1 does (5.1 ignores this)
$ErrorActionPreference = 'Continue'
$AgentVersion = '1'
# 2611A: the log goes on the system drive of a live system, else in the temp folder (was: X:\ when there is an X:)
function Test-AgLive {
    # 2607A2: THE live-system test (WinPE or a LiberNT live CD), the one small shared file this script loads
    # (IanitorLive.ps1: Windows\Web\Ianitor on the stick, owntools\ in the repo); without it, not live (fails closed)
    foreach ($lv in @((Join-Path $env:SystemRoot 'Web\Ianitor\IanitorLive.ps1'), (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'owntools\IanitorLive.ps1'))) {
        if ((Get-Command Test-IanitorWinLiveSystem -ErrorAction SilentlyContinue) -or -not (Test-Path -LiteralPath $lv)) { continue }
        try { . $lv } catch { }
    }
    try { return [bool](Test-IanitorWinLiveSystem) } catch { return $false }
}
$AgLive = Test-AgLive
if (-not $Log) { $Log = $(if ($AgLive) { Join-Path $env:SystemDrive 'ianitor-agent.log' } else { Join-Path $env:TEMP 'ianitor-agent.log' }) }

# winpeshl's line runs this in its console and waits: hand over to a hidden copy and return at once
if (-not $Child) {
    try {
        $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, '-Child', '-Port', $Port, '-Device', $Device,
               '-OpenTries', [string]$OpenTries, '-OpenWaitSec', [string]$OpenWaitSec, '-PaceMs', [string]$PaceMs)
        # the running shell (rule of Get-IanitorPsExe, IanitorTheme.ps1; this boot-time script loads no shared file)
        Start-Process -FilePath (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -WindowStyle Hidden -ErrorAction Stop -ArgumentList $a
    } catch { }
    exit 0
}

function Write-AgLog([string]$s) {
    try { [IO.File]::AppendAllText($Log, ((Get-Date -Format 'HH:mm:ss') + ' ' + $s + "`r`n"), [Text.Encoding]::ASCII) } catch { }
}

# ---------------------------------------------------------------- COM1 ------------------------------------------------
function Get-AgComNames {
    # the names the serial driver has given out (HKLM\HARDWARE\DEVICEMAP\SERIALCOMM: \Device\SerialN = COMn)
    $names = @()
    try {
        $k = Get-Item -LiteralPath 'HKLM:\HARDWARE\DEVICEMAP\SERIALCOMM' -ErrorAction Stop
        foreach ($v in $k.GetValueNames()) { $names += [string]$k.GetValue($v) }
    } catch { }
    return $names
}

function Set-AgComName {
    # Windows PE has no ports class installer, so the port has no COM name until PortName is written and the device restarts
    if ((Get-AgComNames) -contains $Port) { Write-AgLog ($Port + ' is named already'); return }
    $key = 'HKLM\SYSTEM\CurrentControlSet\Enum\' + $Device + '\Device Parameters'
    $out = (& reg.exe add $key /v PortName /t REG_SZ /d $Port /f 2>&1 | Out-String).Trim()
    Write-AgLog ('reg add PortName=' + $Port + ' under ' + $key + ': exit ' + $LASTEXITCODE + ' ' + $out)
    $out = (& pnputil.exe /restart-device $Device 2>&1 | Out-String).Trim() -replace '\s+', ' '
    Write-AgLog ('pnputil /restart-device ' + $Device + ': exit ' + $LASTEXITCODE + ' ' + $out)
}

function Open-AgPort {
    for ($i = 1; $i -le $OpenTries; $i++) {
        try {
            $sp = New-Object System.IO.Ports.SerialPort($Port, 115200, ([System.IO.Ports.Parity]::None), 8, ([System.IO.Ports.StopBits]::One))
            $sp.Encoding = New-Object System.Text.UTF8Encoding($false)
            $sp.NewLine = "`n"
            $sp.ReadTimeout = -1
            $sp.WriteTimeout = 30000
            $sp.Open()
            Write-AgLog ($Port + ' open (try ' + $i + ')')
            return $sp
        } catch {
            Write-AgLog ($Port + ' not open yet (try ' + $i + ' of ' + $OpenTries + '): ' + $_.Exception.Message)
            Start-Sleep -Seconds $OpenWaitSec
        }
    }
    return $null
}

# ---------------------------------------------------------------- the ops ---------------------------------------------
function Limit-AgText([string]$s, [int]$Max) {
    if ($null -eq $s) { return '' }
    if ($s.Length -le $Max) { return $s }
    return ($s.Substring(0, $Max) + "`n(cut at " + $Max + ' characters)')
}

function Invoke-AgRun($Rq) {
    $cmd = [string]$Rq.cmd
    if (-not $cmd) { throw 'run needs "cmd"' }
    $timeout = $(if ($Rq.timeoutSec) { [int]$Rq.timeoutSec } else { 60 })
    $max = $(if ($Rq.maxBytes) { [int]$Rq.maxBytes } else { 1000000 })
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    if ([string]$Rq.shell -eq 'powershell') {
        $psi.FileName = Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })
        # no progress records: with stdout redirected they come out on stderr as CLIXML
        $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes('$ProgressPreference = ' + [char]39 + 'SilentlyContinue' + [char]39 + '; ' + $cmd))
        $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand ' + $enc
    } else {
        $psi.FileName = Join-Path $env:SystemRoot 'System32\cmd.exe'
        # 2461: /s with the whole line in one pair of quotes: cmd strips only that outer pair, so a quoted program and
        # quoted arguments with spaces in their paths keep their own quotes
        $psi.Arguments = '/d /s /c "' + $cmd + '"'
    }
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.RedirectStandardInput = $true
    if ($Rq.cwd) { $psi.WorkingDirectory = [string]$Rq.cwd }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $p = [Diagnostics.Process]::Start($psi)
    $p.StandardInput.Close()
    $o = $p.StandardOutput.ReadToEndAsync(); $e = $p.StandardError.ReadToEndAsync()
    $timedOut = -not $p.WaitForExit($timeout * 1000)
    if ($timedOut) { try { & taskkill.exe /T /F /PID $p.Id 2>&1 | Out-Null } catch { }; try { $p.Kill() } catch { } }
    [void]$p.WaitForExit(5000)
    $out = $(if ($o.Wait(5000)) { $o.Result } else { '' }); $err = $(if ($e.Wait(5000)) { $e.Result } else { '' })
    if ($err.StartsWith('#< CLIXML')) {
        # PowerShell's stderr as CLIXML (progress records and errors): keep the error text only
        $err = ((@([regex]::Matches($err, '<S S="Error">(.*?)</S>')) | ForEach-Object { $_.Groups[1].Value }) -join '') -replace '_x000D__x000A_', "`n"
    }
    return [ordered]@{ exitCode = $(if ($timedOut) { $null } else { $p.ExitCode }); timedOut = $timedOut; ms = $sw.ElapsedMilliseconds
                       stdout = (Limit-AgText $out $max); stderr = (Limit-AgText $err $max) }
}

function Invoke-AgRead($Rq) {
    $path = [string]$Rq.path
    if (-not $path) { throw 'read needs "path"' }
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw ('no such file: ' + $path) }
    $offset = $(if ($Rq.offset) { [long]$Rq.offset } else { 0 })
    $max = $(if ($Rq.max) { [int]$Rq.max } else { 4000000 })
    $fs = [IO.File]::Open($path, 'Open', 'Read', 'ReadWrite, Delete')
    try {
        $size = $fs.Length
        if ($offset -gt $size) { $offset = $size }
        [void]$fs.Seek($offset, 'Begin')
        $n = [int][Math]::Min([long]$max, $size - $offset)
        $buf = New-Object byte[] $n
        $got = 0
        while ($got -lt $n) { $r = $fs.Read($buf, $got, $n - $got); if ($r -le 0) { break }; $got += $r }
        if ($got -lt $n) { $buf = $buf[0..($got - 1)] }
    } finally { $fs.Dispose() }
    return [ordered]@{ path = $path; size = $size; offset = $offset; length = $got; more = (($offset + $got) -lt $size)
                       base64 = $(if ($got) { [Convert]::ToBase64String($buf, 0, $got) } else { '' }) }
}

function Initialize-AgWin {
    if ('IanitorAgentWin' -as [type]) { return $true }
    try {
        Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class IanitorAgentWin {
    delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc f, IntPtr l);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr h);
    [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr h, IntPtr dc);
    [DllImport("gdi32.dll")] static extern bool BitBlt(IntPtr d, int x, int y, int w, int h, IntPtr s, int sx, int sy, uint op);
    // the screen with the layered windows in it (SRCCOPY | CAPTUREBLT); CopyFromScreen leaves them out
    public static bool Capture(IntPtr dest, int x, int y, int w, int h) {
        IntPtr src = GetDC(IntPtr.Zero);
        try { return BitBlt(dest, 0, 0, w, h, src, x, y, 0x00CC0020 | 0x40000000); }
        finally { ReleaseDC(IntPtr.Zero, src); }
    }
    public static List<object[]> List() {
        var all = new List<object[]>();
        EnumWindows(delegate (IntPtr h, IntPtr l) {
            if (!IsWindowVisible(h)) return true;
            var t = new StringBuilder(512); GetWindowText(h, t, 512);
            var c = new StringBuilder(256); GetClassName(h, c, 256);
            uint pid; GetWindowThreadProcessId(h, out pid);
            RECT r; GetWindowRect(h, out r);
            all.Add(new object[] { h.ToInt64(), (int)pid, t.ToString(), c.ToString(), r.L, r.T, r.R - r.L, r.B - r.T });
            return true;
        }, IntPtr.Zero);
        return all;
    }
}
'@
        return $true
    } catch { Write-AgLog ('window list helper not compiled: ' + $_.Exception.Message); return $false }
}

function Invoke-AgWindows {
    $names = @{}
    foreach ($p in @(Get-Process -ErrorAction SilentlyContinue)) { $names[[int]$p.Id] = $p.ProcessName }
    $list = @()
    if (Initialize-AgWin) {
        foreach ($w in [IanitorAgentWin]::List()) {
            $list += [ordered]@{ handle = $w[0]; pid = $w[1]; process = $names[[int]$w[1]]; title = $w[2]; class = $w[3]
                                 x = $w[4]; y = $w[5]; width = $w[6]; height = $w[7] }
        }
        return [ordered]@{ how = 'EnumWindows'; windows = $list }
    }
    foreach ($p in @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero })) {
        $list += [ordered]@{ handle = $p.MainWindowHandle.ToInt64(); pid = $p.Id; process = $p.ProcessName; title = $p.MainWindowTitle }
    }
    return [ordered]@{ how = 'Get-Process (main windows only)'; windows = $list }
}

function Invoke-AgScreen($Rq) {
    # this PE's own screen, from inside (the outside adapter has the VM program's picture too)
    Add-Type -AssemblyName System.Drawing, System.Windows.Forms
    $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
    $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    # CAPTUREBLT: without it the layered windows (Roda's bar, the consoles) are left out of the picture (6 Dec, in the VM).
    # CopyFromScreen refuses that flag, so BitBlt does it; CopyFromScreen only when the helper did not compile.
    $how = 'CopyFromScreen'
    try {
        if (Initialize-AgWin) {
            $hdc = $g.GetHdc()
            try { if ([IanitorAgentWin]::Capture($hdc, $b.Left, $b.Top, $b.Width, $b.Height)) { $how = 'BitBlt with CAPTUREBLT' } } finally { $g.ReleaseHdc($hdc) }
        }
        if ($how -eq 'CopyFromScreen') { $g.CopyFromScreen($b.Left, $b.Top, 0, 0, $bmp.Size) }
    } finally { $g.Dispose() }
    $scale = $(if ($Rq.scale) { [double]$Rq.scale } else { 1.0 })
    if ($scale -gt 0 -and $scale -lt 1) {
        $w = [Math]::Max(1, [int]($b.Width * $scale)); $h = [Math]::Max(1, [int]($b.Height * $scale))
        $small = New-Object System.Drawing.Bitmap $bmp, $w, $h
        $bmp.Dispose(); $bmp = $small
    }
    $ms = New-Object IO.MemoryStream
    try {
        $fmt = $(if ([string]$Rq.format -eq 'jpg') { [System.Drawing.Imaging.ImageFormat]::Jpeg } else { [System.Drawing.Imaging.ImageFormat]::Png })
        $bmp.Save($ms, $fmt)
        return [ordered]@{ width = $bmp.Width; height = $bmp.Height; format = $(if ([string]$Rq.format -eq 'jpg') { 'jpg' } else { 'png' }); how = $how
                           bytes = $ms.Length; base64 = [Convert]::ToBase64String($ms.ToArray()) }
    } finally { $ms.Dispose(); $bmp.Dispose() }
}

function Invoke-AgRoda($Rq) {
    # 1839D: Roda's control channel (a named pipe, one JSON line each way). RodaPE has none until 1839D is built and the
    # stick's Roda settings tick Developer tools; then this answers with Roda's own reply.
    $cmd = [string]$Rq.cmd
    if (-not $cmd) { throw 'roda needs "cmd" (status, windows, panel, alert, picture, log, setting, ...)' }
    $pipe = $(if ($RodaPipe) { $RodaPipe } else { 'Roda.Control.' + [Diagnostics.Process]::GetCurrentProcess().SessionId })
    $args2 = [ordered]@{}
    if ($Rq.args) { foreach ($p in $Rq.args.PSObject.Properties) { $args2[$p.Name] = [string]$p.Value } }
    $c = New-Object System.IO.Pipes.NamedPipeClientStream('.', $pipe, [System.IO.Pipes.PipeDirection]::InOut)
    try {
        try { $c.Connect(3000) } catch { return [ordered]@{ channel = $false; pipe = $pipe; error = 'no channel: Roda is not running, or its control channel is off (1839D)' } }
        $w = New-Object IO.StreamWriter($c, (New-Object System.Text.UTF8Encoding($false))); $w.AutoFlush = $true
        $r = New-Object IO.StreamReader($c, [Text.Encoding]::UTF8)
        $w.WriteLine((ConvertTo-Json -Compress -Depth 4 ([ordered]@{ cmd = $cmd; args = $args2 })))
        $line = $r.ReadLine()
        $reply = $null; try { $reply = $line | ConvertFrom-Json } catch { }
        return [ordered]@{ channel = $true; pipe = $pipe; reply = $(if ($null -ne $reply) { $reply } else { $line }) }
    } finally { $c.Dispose() }
}

$script:LastId = $null; $script:LastFrames = @()
$script:Md5 = [System.Security.Cryptography.MD5]::Create()
$script:Utf8 = New-Object System.Text.UTF8Encoding($false)

function ConvertTo-AgFrames($Id, [string]$Json) {
    # the answer in pieces of up to 1024 characters, each with its number and a short md5 (see the head of this file)
    $size = 1024
    $n = [Math]::Max(1, [int][Math]::Ceiling($Json.Length / $size))
    $frames = New-Object string[] $n
    for ($k = 0; $k -lt $n; $k++) {
        $piece = $Json.Substring($k * $size, [Math]::Min($size, $Json.Length - $k * $size))
        $h = $script:Md5.ComputeHash($script:Utf8.GetBytes($piece))
        $hex = (($h[0..3] | ForEach-Object { $_.ToString('x2') }) -join '')
        $frames[$k] = '@' + $Id + ' ' + ($k + 1) + ' ' + $n + ' ' + $hex + ' ' + $piece
    }
    return ,$frames
}

function Send-AgFrames([string[]]$Frames, [int[]]$Only, [switch]$First) {
    for ($k = 0; $k -lt $Frames.Count; $k++) {
        if ($Only -and $Only.Count -and ($Only -notcontains ($k + 1))) { continue }
        if ($First -and $TestDamage -gt 0 -and (($k + 1) % $TestDamage) -eq 0 -and $Frames[$k].Length -gt 30) {
            # test mode (-TestDamage N): every Nth piece of a first send loses 14 characters, as the cable does
            $script:Writer.WriteLine($Frames[$k].Remove(25, 14)); continue
        }
        $script:Writer.WriteLine($Frames[$k])
        # a short pause between pieces: the cable loses fewer bytes when it is not kept full
        if ($script:Pace) { Start-Sleep -Milliseconds $script:Pace }
    }
}

function Invoke-AgLine([string]$Line) {
    # one request line in, the answer's pieces out (or old pieces again)
    $rq = $null
    try { $rq = $Line | ConvertFrom-Json -ErrorAction Stop } catch { }
    if ($rq -and [string]$rq.op -eq 'again') {
        if ($null -ne $script:LastId -and [string]$rq.id -eq [string]$script:LastId) { Send-AgFrames $script:LastFrames @($rq.parts | ForEach-Object { [int]$_ }); return }
        $f = ConvertTo-AgFrames $rq.id (ConvertTo-Json -Compress ([ordered]@{ id = $rq.id; ok = $false; error = 'that answer is gone (only the last one is kept)' }))
        Send-AgFrames $f @(); return
    }
    if ($rq -and $null -ne $rq.id -and $null -ne $script:LastId -and [string]$rq.id -eq [string]$script:LastId) {
        Write-AgLog ('request ' + $rq.id + ' again: the kept answer is sent, nothing is run twice')
        Send-AgFrames $script:LastFrames @(); return
    }
    $ans = Invoke-AgRequest $Line $rq
    $id = $(if ($rq -and $null -ne $rq.id) { $rq.id } else { 0 })
    $script:LastFrames = ConvertTo-AgFrames $id $ans
    $script:LastId = $id
    Write-AgLog ('request ' + $(if ($Line.Length -gt 120) { $Line.Substring(0, 120) + '...' } else { $Line }) + ' -> ' + $ans.Length + ' characters in ' + $script:LastFrames.Count + ' piece(s)')
    Send-AgFrames $script:LastFrames @() -First
}

function Invoke-AgRequest([string]$Line, $Parsed) {
    $id = $null
    try {
        $rq = $(if ($Parsed) { $Parsed } else { $Line | ConvertFrom-Json -ErrorAction Stop })
        $id = $rq.id
        $op = [string]$rq.op
        $res = switch ($op) {
            'ping'    { [ordered]@{ agent = 'ianitor-agent'; version = $AgentVersion; computer = $env:COMPUTERNAME; pe = $AgLive
                                    time = (Get-Date -Format 's'); port = $(if ($PipeName) { 'pipe:' + $PipeName } else { $Port }); pid = $PID } }
            'run'     { Invoke-AgRun $rq }
            'read'    { Invoke-AgRead $rq }
            'windows' { Invoke-AgWindows }
            'screen'  { Invoke-AgScreen $rq }
            'roda'    { Invoke-AgRoda $rq }
            default   { throw ('unknown op "' + $op + '" (ping, run, read, windows, screen, roda, again)') }
        }
        $ans = [ordered]@{ id = $id; ok = $true; result = $res }
    } catch {
        $ans = [ordered]@{ id = $id; ok = $false; error = $_.Exception.Message }
    }
    return (ConvertTo-Json -Compress -Depth 6 $ans)
}

# ---------------------------------------------------------------- the loop --------------------------------------------
Write-AgLog ('ianitor-agent ' + $AgentVersion + ' start, pid ' + $PID)
$hello = ConvertTo-Json -Compress ([ordered]@{ id = 0; ok = $true; event = 'hello'; agent = 'ianitor-agent'; version = $AgentVersion })

if ($PipeName) {
    # test mode: a local pipe server, one client after the other (the host end connects once per request), until stopped
    while ($true) {
        # real buffers: with the default 0 a write waits for the reader, and hello + the client's first request deadlock
        $srv = New-Object System.IO.Pipes.NamedPipeServerStream($PipeName, [System.IO.Pipes.PipeDirection]::InOut, 1,
            [System.IO.Pipes.PipeTransmissionMode]::Byte, [System.IO.Pipes.PipeOptions]::None, 1048576, 1048576)
        try {
            $srv.WaitForConnection()
            $w = New-Object IO.StreamWriter($srv, (New-Object System.Text.UTF8Encoding($false))); $w.AutoFlush = $true; $w.NewLine = "`n"
            $r = New-Object IO.StreamReader($srv, [Text.Encoding]::UTF8)
            $script:Writer = $w; $script:Pace = 0
            $w.WriteLine($hello)
            while ($true) {
                $line = $r.ReadLine()
                if ($null -eq $line) { break }
                if (-not $line.Trim()) { continue }
                Invoke-AgLine $line.Trim()
            }
        } catch { Write-AgLog ('pipe: ' + $_.Exception.Message) } finally { $srv.Dispose() }
    }
}

try { Set-AgComName } catch { Write-AgLog ('naming ' + $Port + ' failed: ' + $_.Exception.Message) }
$sp = Open-AgPort
if (-not $sp) { Write-AgLog ('gave up: ' + $Port + ' did not open'); exit 1 }
$script:Writer = $sp; $script:Pace = $PaceMs
try { $sp.WriteLine($hello) } catch { Write-AgLog ('hello not sent: ' + $_.Exception.Message) }
while ($true) {
    try {
        $line = $sp.ReadLine()
        if (-not $line -or -not $line.Trim()) { continue }
        Invoke-AgLine $line.Trim()
    } catch {
        Write-AgLog ('serial: ' + $_.Exception.Message)
        Start-Sleep -Seconds 1
        if (-not $sp.IsOpen) { try { $sp.Dispose() } catch { }; $sp = Open-AgPort; if (-not $sp) { Write-AgLog 'gave up: the port did not open again'; exit 1 }; $script:Writer = $sp }
    }
}
