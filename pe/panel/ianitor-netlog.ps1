<#
  ianitor-netlog.ps1 - the network log at start-up (main thread, 2 Dec 2026, Erlend A: "I can see this becoming a
  network diagnostic tool").

  Started hidden from winpeshl's second line, after the Wi-Fi start (ianitor-wifi-up.ps1). It waits up to 90 s for an
  adapter to get an IPv4 address (DHCP takes a few seconds), then writes one text file:
    <stick>\ianitorpe\logs\network-<yyyyMMdd-HHmmss>.txt   (and X:\ianitor-network.txt, which is lost at shutdown)
  with: what it waited for, every adapter (Win32_NetworkAdapterConfiguration), ipconfig /all, route print, arp -a,
  netsh wlan show interfaces, a ping of each gateway and a DNS lookup. Every part on its own: a missing tool or an
  error writes one line and the rest goes on. Read only: it changes nothing. ASCII only.
#>
param([int]$WaitSec = 90, [switch]$Child, [string]$OutFile)
# -OutFile: a test run on the laptop (with -Child) writes the log there too
$ErrorActionPreference = 'Continue'
# winpeshl's line runs this in its console and waits; hand the 90 s wait to a hidden copy of ourselves and return at once
# (Start-Process -WindowStyle Hidden: no console flash)
if (-not $Child) {
    try {
        # the running shell (rule of Get-IanitorPsExe, IanitorTheme.ps1; this boot-time script loads no shared file)
        Start-Process -FilePath (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -WindowStyle Hidden -ErrorAction Stop `
            -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, '-Child', '-WaitSec', [string]$WaitSec)
        exit 0
    } catch { exit 0 }   # could not hand over: no network log rather than holding up the panel for 90 s
}
$sys = Join-Path $env:SystemRoot 'System32'
$out = New-Object System.Collections.Generic.List[string]
$started = Get-Date

function Add-NlLine([string]$s) { $out.Add($s) }
function Add-NlHead([string]$s) { $out.Add(''); $out.Add('==== ' + $s + ' ' + ('=' * [Math]::Max(3, 70 - $s.Length))) }

function Invoke-NlTool([string]$Exe, [string[]]$Arg) {
    $p = Join-Path $sys $Exe
    if (-not (Test-Path -LiteralPath $p)) { Add-NlLine ('(' + $Exe + ' is not in this IanitorPE)'); return }
    try {
        $r = & $p @Arg 2>&1 | Out-String
        foreach ($l in ($r -split "`r?`n")) { Add-NlLine $l.TrimEnd() }
    } catch { Add-NlLine ('(' + $Exe + ' failed: ' + $_.Exception.Message + ')') }
}

function Find-NlStick {
    $letters = @(68..90 | ForEach-Object { [string][char]$_ }) + @('C')
    foreach ($l in $letters) {
        if ($l -eq 'X') { continue }
        try {
            if ((Test-Path -LiteralPath ($l + ':\ianitorpe\stick.id')) -or (Test-Path -LiteralPath ($l + ':\w11ppi\stick.id'))) { return ($l + ':') }
        } catch { }
    }
    return $null
}

function Get-NlConfigs {
    try { return @(Get-CimInstance -ClassName Win32_NetworkAdapterConfiguration -Filter 'IPEnabled = TRUE' -ErrorAction Stop -OperationTimeoutSec 10) } catch { return @() }
}

function Test-NlHasIpv4 {
    foreach ($c in (Get-NlConfigs)) {
        foreach ($a in @($c.IPAddress)) { if ([string]$a -match '^\d+\.\d+\.\d+\.\d+$' -and [string]$a -notmatch '^169\.254\.') { return $true } }
    }
    return $false
}

# 1. wait for an address (or give up after $WaitSec)
$got = $false
while (((Get-Date) - $started).TotalSeconds -lt $WaitSec) {
    if (Test-NlHasIpv4) { $got = $true; break }
    Start-Sleep -Seconds 3
}
$waited = [int]((Get-Date) - $started).TotalSeconds

Add-NlLine ('IanitorPE network log, ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ' (PE clock)')
Add-NlLine ('Waited ' + $waited + ' s for an IPv4 address: ' + $(if ($got) { 'found.' } else { 'NONE (no cable, no Wi-Fi, no DHCP answer, or no driver for the card).' }))

# 2. every adapter, in words
Add-NlHead 'Adapters (Win32_NetworkAdapterConfiguration)'
$gws = New-Object System.Collections.Generic.List[string]
$cfgs = Get-NlConfigs
if (-not $cfgs.Count) { Add-NlLine '(no adapter with IP enabled)' }
foreach ($c in $cfgs) {
    Add-NlLine ([string]$c.Description)
    Add-NlLine ('  MAC          ' + [string]$c.MACAddress)
    Add-NlLine ('  Addresses    ' + (@($c.IPAddress) -join ', '))
    Add-NlLine ('  Subnets      ' + (@($c.IPSubnet) -join ', '))
    Add-NlLine ('  Gateway      ' + (@($c.DefaultIPGateway) -join ', '))
    Add-NlLine ('  DNS servers  ' + (@($c.DNSServerSearchOrder) -join ', '))
    Add-NlLine ('  DNS domain   ' + [string]$c.DNSDomain)
    Add-NlLine ('  DHCP         ' + $(if ($c.DHCPEnabled) { 'on, server ' + [string]$c.DHCPServer + ', lease ' + [string]$c.DHCPLeaseObtained + ' to ' + [string]$c.DHCPLeaseExpires } else { 'off (fixed address)' }))
    foreach ($g in @($c.DefaultIPGateway)) { if ($g -and -not $gws.Contains([string]$g)) { $gws.Add([string]$g) } }
}

# 3. the tools' own views
Add-NlHead 'ipconfig /all'; Invoke-NlTool 'ipconfig.exe' @('/all')
Add-NlHead 'route print';   Invoke-NlTool 'route.exe' @('print')
Add-NlHead 'arp -a';        Invoke-NlTool 'arp.exe' @('-a')
Add-NlHead 'netsh wlan show interfaces'; Invoke-NlTool 'netsh.exe' @('wlan', 'show', 'interfaces')
# the Wi-Fi survey: every network in range with each access point's signal, channel, band and security
Add-NlHead 'netsh wlan show networks mode=bssid'; Invoke-NlTool 'netsh.exe' @('wlan', 'show', 'networks', 'mode=bssid')

# 4. can it reach anything?
Add-NlHead 'Reach'
if (-not $gws.Count) { Add-NlLine '(no gateway to ping)' }
foreach ($g in $gws) { Add-NlLine ('ping ' + $g + ':'); Invoke-NlTool 'ping.exe' @('-n', '2', '-w', '1000', $g) }
Add-NlLine 'DNS lookup of www.microsoft.com:'
try {
    $ips = @([System.Net.Dns]::GetHostAddresses('www.microsoft.com') | ForEach-Object { $_.ToString() })
    Add-NlLine ('  ' + $(if ($ips.Count) { $ips -join ', ' } else { '(no answer)' }))
} catch { Add-NlLine ('  failed: ' + $_.Exception.Message) }

# 5. write it: X: always, the stick when it is there
$text = ($out -join "`r`n") + "`r`n"
try { [System.IO.File]::WriteAllText('X:\ianitor-network.txt', $text, [System.Text.Encoding]::ASCII) } catch { }
if ($OutFile) { try { [System.IO.File]::WriteAllText($OutFile, $text, [System.Text.Encoding]::ASCII) } catch { } }
$stick = Find-NlStick
if ($stick) {
    $dir = $stick + '\ianitorpe\logs'
    try {
        New-Item -ItemType Directory -Force -Path $dir -ErrorAction Stop | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $dir ('network-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt')), $text, [System.Text.Encoding]::ASCII)
    } catch { }
}
exit 0
