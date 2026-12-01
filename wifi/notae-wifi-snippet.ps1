<#
  notae-wifi-snippet.ps1 - PART F: the Wi-Fi line for the notae facts panel.
  Hand to ianitor-tools to fold into ianitor-notae.ps1 (which already shows IP/gateway/Tailscale). Pure `netsh wlan`,
  so it needs only Part A up; returns $null (draw nothing) when there is no WLAN interface - exactly like the
  Tailscale line only shows when tailscale.exe exists. ASCII-only.

  Get-WifiFacts returns a hashtable or $null:
    Interface  "Intel(R) Wi-Fi 6E AX211 160MHz"
    State      "connected" | "disconnected"
    Ssid       "HomeNet"           (connected only)
    Signal     "82%"               (connected only)
    Radio      "802.11ax"          (connected only)
    Band       "5 GHz"             (connected only; from Channel when present)
  Suggested notae line:  "Wi-Fi: HomeNet  82%  802.11ax"   or   "Wi-Fi: adapter present, not connected"
#>
function Get-WifiFacts {
    $out = & netsh.exe wlan show interfaces 2>$null
    if ($LASTEXITCODE -ne 0) { return $null }                      # no WLAN service / no adapter
    $text = ($out -join "`n")
    if ($text -notmatch '(?m)^\s*Name\s*:') { return $null }       # "There is no wireless interface..."
    function Field($label) {
        $m = [regex]::Match($text, '(?m)^\s*' + [regex]::Escape($label) + '\s*:\s*(.+?)\s*$')
        if ($m.Success) { return $m.Groups[1].Value } else { return $null }
    }
    $f = @{
        Interface = Field 'Name'
        State     = Field 'State'
        Ssid      = Field 'SSID'
        Signal    = Field 'Signal'
        Radio     = Field 'Radio type'
        Channel   = Field 'Channel'
    }
    if ($f.State -match 'connect' -and $f.Channel) {
        $ch = [int]($f.Channel -replace '\D', '')
        $f.Band = if ($ch -ge 36) { '5 GHz' } elseif ($ch -ge 1 -and $ch -le 14) { '2.4 GHz' } else { '' }
    }
    return $f
}

function Format-WifiNotaeLine {
    $f = Get-WifiFacts
    if (-not $f) { return $null }
    if ($f.State -match 'connect' -and $f.Ssid) {
        $bits = @("Wi-Fi: $($f.Ssid)")
        if ($f.Signal) { $bits += $f.Signal }
        if ($f.Radio)  { $bits += $f.Radio }
        return ($bits -join '  ')
    }
    return 'Wi-Fi: adapter present, not connected'
}

# standalone test: print the line
if ($MyInvocation.InvocationName -ne '.') { Format-WifiNotaeLine }
