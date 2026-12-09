<#
  Invoke-IanitorAgent.ps1 - the host end of the developer test agent (1838A, 1841C, 6 Dec 2026). Part of Ianitor.
  Licence: MIT (see LICENSE in the repo).

  A developer build (Options.DevAgent) has pe\panel\ianitor-agent.ps1 in its PE; it answers JSON lines on COM1.
  Run-IanitorVm.ps1 sets the test VM's COM1 to the host pipe \\.\pipe\<VmName>-com1 before the VM starts, so this script
  connects to that pipe (the VM program is the pipe server; one client at a time), sends one request and prints the answer.

    powershell -File dev\Invoke-IanitorAgent.ps1 -Op ping
    powershell -File dev\Invoke-IanitorAgent.ps1 -Op run -Command "dir X:\"           (-Shell powershell for PowerShell)
    powershell -File dev\Invoke-IanitorAgent.ps1 -Op read -Path X:\ianitor-agent.log -Out <file>
    powershell -File dev\Invoke-IanitorAgent.ps1 -Op windows
    powershell -File dev\Invoke-IanitorAgent.ps1 -Op screen -Out <file.png> [-Scale 0.5] [-Format jpg]
    powershell -File dev\Invoke-IanitorAgent.ps1 -Op roda -RodaCmd status [-RodaArgs @{ name = 'value' }]
    powershell -File dev\Invoke-IanitorAgent.ps1 -Op wait -TimeoutSec 300            (until the agent answers a ping)

  -Pipe <name> picks another pipe (default <Dev.VmName>-com1 from dev\ianitor-dev-settings.json, else ianitor-test-com1).
  -Raw prints the answer line as it came. Without -Raw: the result as JSON; read and screen write the bytes to -Out and
  print where. Exit code 0 = ok, 1 = the agent answered an error, 2 = no answer, 3 = the command timed out (run),
  4 = the file was cut (read could not fetch the rest). For -Op run the exit code is the command's own exit code
  (so a command that itself exits 1, 2, 3 or 4 is ambiguous: read the printed result). read fetches a long file whole.
  Other VM programs (1843C) need only their own way to put COM1 on a host pipe; this script stays the same. ASCII only.
#>
param([ValidateSet('ping', 'run', 'read', 'windows', 'screen', 'roda', 'wait')][string]$Op = 'ping',
      [string]$Command, [ValidateSet('cmd', 'powershell')][string]$Shell = 'cmd', [string]$Path, [string]$Out,
      [double]$Scale = 1, [ValidateSet('png', 'jpg')][string]$Format = 'png', [string]$RodaCmd, [hashtable]$RodaArgs,
      [string]$Pipe, [int]$TimeoutSec = 120, [switch]$Raw)
$PSDefaultParameterValues['ConvertFrom-Json:DateKind'] = 'String'   # PowerShell 7 turns ISO times in JSON into DateTime; keep them as text, as 5.1 does (5.1 ignores this)
$ErrorActionPreference = 'Stop'

if (-not $Pipe) {
    $Pipe = 'ianitor-test-com1'
    $ds = Join-Path $PSScriptRoot 'ianitor-dev-settings.json'
    try { if (Test-Path -LiteralPath $ds) { $vn = [string](Get-Content -LiteralPath $ds -Raw | ConvertFrom-Json).Dev.VmName; if ($vn) { $Pipe = $vn + '-com1' } } } catch { }
}

function Test-IaFrame([string]$Line, $Id) {
    # a piece of an answer: "@<id> <piece> <pieces> <md5, 8 hex> <text>"; returns $null for another id or a damaged piece
    $m = [regex]::Match($Line, '^@(-?\d+) (\d+) (\d+) ([0-9a-f]{8}) (.*)$')
    if (-not $m.Success -or $m.Groups[1].Value -ne [string]$Id) { return $null }
    $text = $m.Groups[5].Value
    $h = $script:IaMd5.ComputeHash($script:IaUtf8.GetBytes($text))
    if ((($h[0..3] | ForEach-Object { $_.ToString('x2') }) -join '') -ne $m.Groups[4].Value) { return $null }
    return @{ k = [int]$m.Groups[2].Value; n = [int]$m.Groups[3].Value; text = $text }
}
$script:IaAgain = 0   # pieces asked for again (the cable lost or damaged them)
$script:IaMd5 = [System.Security.Cryptography.MD5]::Create()
$script:IaUtf8 = New-Object System.Text.UTF8Encoding($false)

function Send-IaRequest([hashtable]$Rq, [int]$Timeout) {
    # one connection per request: connect, send the request, collect the answer's pieces (Test-IaFrame), ask again for
    # lost or damaged ones, and put the answer line together. Lines that are not pieces of our answer (the agent's hello,
    # anything else the PE wrote to COM1) are skipped. Returns the answer line, or $null when none came in time.
    $c = New-Object System.IO.Pipes.NamedPipeClientStream('.', $Pipe, [System.IO.Pipes.PipeDirection]::InOut, [System.IO.Pipes.PipeOptions]::Asynchronous)
    try {
        try { $c.Connect(5000) } catch { throw ('cannot open the pipe \\.\pipe\' + $Pipe + ' (is the VM running with COM1 on this pipe, and no other client connected?): ' + $_.Exception.Message) }
        $enc = $script:IaUtf8
        # writes go out asynchronously too: a pipe with no buffer makes a plain write wait for the other end to read
        $send = { param($o) $b = $enc.GetBytes((ConvertTo-Json -Compress -Depth 5 $o) + "`n"); $wt = $c.WriteAsync($b, 0, $b.Length); if (-not $wt.Wait(10000)) { throw 'the request could not be sent within 10 s' } }
        $pieces = @{}; $total = 0; $lastPiece = $null; $asked = 0
        $until = (Get-Date).AddSeconds($Timeout)
        # a read is always pending, from before the request goes out: the agent's hello line can come first, and a VM
        # program drops what the VM writes while the pipe is full (Hyper-V, 6 Dec). The next read starts before a chunk is
        # looked at, and line ends are found with Array.IndexOf, not byte by byte.
        $bufs = @((New-Object byte[] 262144), (New-Object byte[] 262144)); $bi = 0
        $ms = New-Object IO.MemoryStream
        $t = $c.ReadAsync($bufs[$bi], 0, $bufs[$bi].Length)
        & $send $Rq
        while ((Get-Date) -lt $until) {
            if (-not $t.Wait(200)) {
                # quiet for 1.5 s with pieces missing: ask for them again (at most 10 times)
                if ($total -and $lastPiece -and ((Get-Date) - $lastPiece).TotalMilliseconds -gt 1500) {
                    if ($asked -ge 10) { break }
                    $missing = @(1..$total | Where-Object { -not $pieces.ContainsKey($_) })
                    & $send @{ id = $Rq.id; op = 'again'; parts = $missing }
                    $asked++; $lastPiece = Get-Date
                    $script:IaAgain += $missing.Count
                }
                continue
            }
            $n = $t.Result
            if ($n -le 0) { break }
            $chunk = $bufs[$bi]; $bi = 1 - $bi
            $t = $c.ReadAsync($bufs[$bi], 0, $bufs[$bi].Length)
            # split the bytes into lines; keep a part line for the next read
            $start = 0
            while ($start -lt $n) {
                $i = [Array]::IndexOf($chunk, [byte]10, $start, $n - $start)
                if ($i -lt 0) { $ms.Write($chunk, $start, $n - $start); break }
                $ms.Write($chunk, $start, $i - $start); $start = $i + 1
                $line = $enc.GetString($ms.ToArray()).Trim([char]13, [char]0)
                $ms.SetLength(0)
                if (-not $line.StartsWith('@' + $Rq.id + ' ')) { continue }
                $hd = [regex]::Match($line, '^@-?\d+ (\d+) (\d+) ')
                if ($hd.Success) { $total = [int]$hd.Groups[2].Value }   # a damaged piece still says how many there are
                $lastPiece = Get-Date
                $f = Test-IaFrame $line $Rq.id
                if (-not $f) { continue }
                $pieces[$f.k] = $f.text
                if ($total -and $pieces.Count -ge $total) { return ((1..$total | ForEach-Object { $pieces[$_] }) -join '') }
            }
        }
        return $null
    } finally { $c.Dispose() }
}

$id = Get-Random -Minimum 1 -Maximum 2000000000
if ($Op -eq 'wait') {
    # the PE takes a minute or two to boot and the agent waits for COM1: ping every 5 s until it answers
    $until = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $until) {
        try { $a = Send-IaRequest @{ id = $id; op = 'ping' } 5; if ($a) { if ($Raw) { $a } else { ($a | ConvertFrom-Json).result | ConvertTo-Json -Compress }; exit 0 } } catch { }
        Start-Sleep -Seconds 5
    }
    Write-Host ('no answer from the agent on \\.\pipe\' + $Pipe + ' within ' + $TimeoutSec + ' s')
    exit 2
}

$rq = @{ id = $id; op = $Op }
switch ($Op) {
    'run'    { if (-not $Command) { throw '-Op run needs -Command' }; $rq.cmd = $Command; $rq.shell = $Shell; $rq.timeoutSec = [Math]::Max(1, $TimeoutSec - 10) }
    'read'   { if (-not $Path) { throw '-Op read needs -Path' }; $rq.path = $Path }
    'screen' { $rq.scale = $Scale; $rq.format = $Format }
    'roda'   { if (-not $RodaCmd) { throw '-Op roda needs -RodaCmd' }; $rq.cmd = $RodaCmd; if ($RodaArgs) { $rq.args = $RodaArgs } }
}
$answer = Send-IaRequest $rq $TimeoutSec
if ($script:IaAgain) { Write-Host ('(' + $script:IaAgain + ' piece(s) asked for again: the cable lost or damaged them)') }
if (-not $answer) { Write-Host ('no answer from the agent on \\.\pipe\' + $Pipe + ' within ' + $TimeoutSec + ' s'); exit 2 }
# 2462: the exit code says what happened to the command: run exits with the command's own code (3 when it timed out),
# read fetches the rest of a long file while the agent says "more" (exit 4 if it cannot get the rest)
function Get-IaRunExit($Result) {
    if ($Op -ne 'run') { return 0 }
    if ($Result.timedOut) { return 3 }
    if ($null -eq $Result.exitCode) { return 3 }
    return [int]$Result.exitCode
}
if ($Raw) {
    $answer
    $jr = $answer | ConvertFrom-Json
    if (-not $jr.ok) { exit 1 }
    exit (Get-IaRunExit $jr.result)
}
$j = $answer | ConvertFrom-Json
if (-not $j.ok) { Write-Host ('agent: ' + $j.error); exit 1 }
$res = $j.result
$readExit = 0
if ($Op -eq 'read') {
    $ms = New-Object IO.MemoryStream
    $first = [Convert]::FromBase64String([string]$res.base64)
    $ms.Write($first, 0, $first.Length)
    $more = [bool]$res.more
    while ($more) {
        $rq2 = @{ id = (Get-Random -Minimum 1 -Maximum 2000000000); op = 'read'; path = $Path; offset = $ms.Length }
        $a2 = $null
        try { $a2 = Send-IaRequest $rq2 $TimeoutSec } catch { }
        $j2 = $null
        if ($a2) { try { $j2 = $a2 | ConvertFrom-Json } catch { } }
        if (-not $j2 -or -not $j2.ok -or -not [int]$j2.result.length) {
            Write-Host ('read stopped at ' + $ms.Length + ' of ' + $res.size + ' bytes: the rest could not be fetched')
            $readExit = 4; break
        }
        $part = [Convert]::FromBase64String([string]$j2.result.base64)
        $ms.Write($part, 0, $part.Length)
        $more = [bool]$j2.result.more
    }
    $res.base64 = [Convert]::ToBase64String($ms.ToArray())
    $res.length = $ms.Length
    $res.more = ($readExit -ne 0)
}
if ($Op -in 'read', 'screen') {
    $data = [Convert]::FromBase64String([string]$res.base64)
    if (-not $Out) {
        if ($Op -eq 'read') { [Text.Encoding]::UTF8.GetString($data); exit $readExit }
        throw '-Op screen needs -Out <file>'
    }
    $full = [IO.Path]::GetFullPath($Out)
    $dir = Split-Path -Parent $full
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    [IO.File]::WriteAllBytes($full, $data)
    $res.PSObject.Properties.Remove('base64')
    $res | Add-Member -NotePropertyName savedTo -NotePropertyValue $full
}
$res | ConvertTo-Json -Depth 6
if ($Op -eq 'read') { exit $readExit }
exit (Get-IaRunExit $res)
