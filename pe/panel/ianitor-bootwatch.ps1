<#
  ianitor-bootwatch.ps1 - runs Windows PE's own start-up (wpeinit.exe) under a watch (main thread, 1 Dec 2026).

  Why: on 1 Dec from ~15:00 the PE stopped at a solid blue screen, CPU 0 %, no console, no logs - in old and new VMs,
  old and new sticks, with and without the Windows disk and the network. The boot path says it never got past wpeinit,
  but nothing could show it. This step:
    - is winpeshl's FIRST line (in a visible console titled "Windows PE - Launching IanitorPE");
    - starts wpeinit hidden and waits for it, logging a timestamped line every 15 s with the running processes (963B:
      the console itself shows only "Starting IanitorPE ...", one "Still starting up" line and the time-out line);
    - copies its own log, wpeinit.log and the setupapi logs to <stick>\ianitorpe\logs\boot\ every 15 s while it waits
      and once at the end, so a hang leaves evidence on the stick;
    - after 180 s goes on WITHOUT wpeinit (which keeps running), so the splash and the panel still come up;
    - then loads the stick's extra drivers with drvload (308): <stick>\ianitorpe\drivers\storage and \drivers\net.
  Exit 0 = wpeinit finished or timed out; exit 1 = wpeinit could not be started (winpeshl's line then runs plain
  wpeinit as the fallback). Log: X:\ianitor-boot.log. ASCII only.
#>
param([int]$TimeoutSec = 180, [string]$Unattend = 'X:\Unattend.xml')
# -Unattend (1 Dec, 174B: "switch the firewall off - so we can do the other tests"): the answer file with
# EnableFirewall=false that Build-TestPe writes; passed to wpeinit when it exists. The firewall hang is its own open point.
$ErrorActionPreference = 'Continue'
$log = 'X:\ianitor-boot.log'

function Write-Bw([string]$m) {
    # 963B (3 Dec 2026): the technical lines go to the log file only; the console shows plain lines (Write-BwShow)
    $line = (Get-Date -Format 'HH:mm:ss') + '  ' + $m
    try { Add-Content -Path $log -Value $line -Encoding ascii } catch { }
}
function Write-BwShow([string]$m) {
    # a plain line for the person watching the console, also written to the log
    Write-Bw $m
    try { Write-Host ((Get-Date -Format 'HH:mm:ss') + '  ' + $m) } catch { }
}

function Find-BwStick {
    # 300: the panel's rule (Find-Stick in ianitor-menu.ps1): \ianitorpe\stick.id or \w11ppi\stick.id; never X: or a
    # network drive; C: last. Not cached: it runs once every 15 s, and the stick may only appear during wpeinit.
    $drives = @()
    try { $drives = @([System.IO.DriveInfo]::GetDrives()) } catch { }
    $order = @($drives | Where-Object { $_.Name -notlike 'C*' }) + @($drives | Where-Object { $_.Name -like 'C*' })
    foreach ($d in $order) {
        try {
            $l = $d.Name.Substring(0, 1).ToUpper()
            if ($l -eq 'X' -or $d.DriveType -eq [System.IO.DriveType]::Network -or -not $d.IsReady) { continue }
            foreach ($m in @('ianitorpe\stick.id', 'w11ppi\stick.id')) { if ([System.IO.File]::Exists($d.Name + $m)) { return $l + ':' } }
        } catch { }
    }
    return $null
}

function Save-BwToStick {
    $s = Find-BwStick
    if (-not $s) { return 'no stick found yet' }
    $to = "$s\ianitorpe\logs\boot"
    try { New-Item -ItemType Directory -Force -Path $to -ErrorAction Stop | Out-Null } catch { return "cannot write to $to" }
    foreach ($f in @($log, (Join-Path $env:SystemRoot 'System32\wpeinit.log'), (Join-Path $env:SystemRoot 'INF\setupapi.dev.log'),
                     (Join-Path $env:SystemRoot 'INF\setupapi.offline.log'))) {
        if (Test-Path -LiteralPath $f) { try { Copy-Item -LiteralPath $f -Destination $to -Force -ErrorAction Stop } catch { } }
    }
    return $to
}

function Install-BwDrivers {
    # 308: extra drivers the tech put on the stick, loaded with drvload once wpeinit is done (or timed out), BEFORE the
    # desktop and the tools look for disks: <stick>\ianitorpe\drivers\storage (Intel RST / VMD, RAID, NVMe) and
    # \drivers\net (wired network cards). Every .inf below each folder, one drvload each, 60 s at most per INF.
    # Non-fatal: a failing INF is logged and the next one is tried. (Wi-Fi drivers stay with ianitor-wifi-up.ps1.)
    $s = Find-BwStick
    if (-not $s) { Write-Bw 'drivers: no stick found; no extra drivers loaded'; return }
    $drv = Join-Path $env:SystemRoot 'System32\drvload.exe'
    if (-not (Test-Path -LiteralPath $drv)) { Write-Bw 'drivers: drvload.exe is not in this PE; skipped'; return }
    foreach ($kind in @('storage', 'net')) {
        $dir = Join-Path $s ('ianitorpe\drivers\' + $kind)
        if (-not (Test-Path -LiteralPath $dir)) { Write-Bw ("drivers: no {0} folder ({1})" -f $kind, $dir); continue }
        $infs = @(Get-ChildItem -LiteralPath $dir -Recurse -File -Filter *.inf -ErrorAction SilentlyContinue)
        Write-Bw ("drivers: {0} INF {1} in {2}" -f $infs.Count, $(if ($infs.Count -eq 1) { 'file' } else { 'files' }), $dir)
        foreach ($inf in $infs) {
            try {
                $p = Start-Process -FilePath $drv -ArgumentList ('"' + $inf.FullName + '"') -PassThru -WindowStyle Hidden -ErrorAction Stop
                if (-not $p.WaitForExit(60000)) { Write-Bw ("   {0}: drvload still running after 60 s; going on" -f $inf.FullName); continue }
                Write-Bw ("   {0}: drvload exit {1}{2}" -f $inf.FullName, $p.ExitCode, $(if ($p.ExitCode -eq 0) { ' (loaded)' } else { ' (not loaded)' }))
            } catch { Write-Bw ("   {0}: drvload failed: {1}" -f $inf.FullName, $_.Exception.Message) }
        }
    }
}

function Get-BwProcs {
    try { return ((Get-Process -ErrorAction Stop | Sort-Object Name | ForEach-Object { $_.Name }) -join ' ') } catch { return '(no process list)' }
}

try { $host.UI.RawUI.WindowTitle = 'Windows PE - Launching IanitorPE' } catch { }     # Erlend 2 Dec 2026
Write-Bw 'IanitorPE boot watch: starting wpeinit (Windows PE start-up: devices, drives, network)'
Write-BwShow 'Starting IanitorPE ...'
$wpe = Join-Path $env:SystemRoot 'System32\wpeinit.exe'
$p = $null
$wpeArgs = $null
if ($Unattend -and (Test-Path -LiteralPath $Unattend)) { $wpeArgs = '-unattend:' + $Unattend; Write-Bw ('   answer file: ' + $Unattend + ' (firewall off)') }
try {
    if ($wpeArgs) { $p = Start-Process -FilePath $wpe -ArgumentList $wpeArgs -PassThru -WindowStyle Hidden -ErrorAction Stop }
    else { $p = Start-Process -FilePath $wpe -PassThru -WindowStyle Hidden -ErrorAction Stop }
}
catch { Write-Bw ('could not start wpeinit: ' + $_.Exception.Message + ' - the plain wpeinit runs instead'); exit 1 }

$start = Get-Date
$last = 0
$shown = $false
while (-not $p.WaitForExit(5000)) {
    $sec = [int]((Get-Date) - $start).TotalSeconds
    if (-not $shown -and $sec -ge 45) { $shown = $true; Write-BwShow 'Still starting up after 45 s ...' }
    if ($sec - $last -ge 15) {
        $last = $sec
        Write-Bw ('wpeinit still running after {0} s. Logs: {1}' -f $sec, (Save-BwToStick))
        Write-Bw ('   running: ' + (Get-BwProcs))
    }
    if ($sec -ge $TimeoutSec) {
        Write-Bw ('wpeinit did not finish in {0} s - going on without waiting for it (it keeps running).' -f $TimeoutSec)
        Write-BwShow ('Start-up did not finish in {0} s. Going on without waiting for it.' -f $TimeoutSec)
        Write-Bw ('   running: ' + (Get-BwProcs))
        try { Install-BwDrivers } catch { Write-Bw ('drivers: ' + $_.Exception.Message) }
        [void](Save-BwToStick)
        exit 0
    }
}
Write-Bw ('wpeinit finished in {0:n0} s, exit code {1}' -f ((Get-Date) - $start).TotalSeconds, $p.ExitCode)
try { Install-BwDrivers } catch { Write-Bw ('drivers: ' + $_.Exception.Message) }
Write-Bw ('Logs: ' + (Save-BwToStick))
exit 0
