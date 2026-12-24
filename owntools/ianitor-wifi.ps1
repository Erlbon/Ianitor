<#
  ianitor-wifi.ps1 - Ianitor Connect-to-Wi-Fi panel (own-tool; our UI on Windows' netsh wlan).

  Wi-Fi is a PREREQUISITE for Ianitor ("everything is built on internet access"). The WLAN stack
  (service + driver) is injected/bound by the build + W11DI (parts A/B of the spec); THIS tool is
  part D - the themed connect panel that drives it, entirely through netsh wlan:
    - scan:    netsh wlan show interfaces / netsh wlan show networks mode=bssid
    - connect: build a WLANProfile XML (SSID + WPA2-Personal key, or open) -> netsh wlan add
               profile -> netsh wlan connect name=<ssid>
    - show link state + IPv4 after connect; disconnect / forget buttons.

  Scope: WPA2-Personal, open, and (1561A, 5 Dec 2026) WPA3-Personal (SAE, profile authentication WPA3SAE / AES) and
    hidden networks: "Join a hidden network..." asks for the network's name, its security and the password and writes
    the profile with <nonBroadcast>true</nonBroadcast>; a hidden entry in the list opens the same box. Shown but not
    connectable (flagged on the card): enterprise/802.1X company networks ("cannot connect (company network)").
    Not supported: old WPA (WPA1) and TKIP-only networks, and names with a double quote (netsh cannot take them safely).
    Whether a WPA3SAE profile is accepted by netsh / wlanapi in Windows 11's WinPE can only be shown on the VM.

  No upstream credit needed (our UI; netsh is Windows'). The user types their own key into their
  own connect panel, so there is no secret-handling issue.

  Usage:
    ianitor-wifi.ps1                 # themed window
    ianitor-wifi.ps1 -Probe          # no UI: adapter/state + network counts (testing)
    ianitor-wifi.ps1 -RenderPng <f>  # draw the window to a PNG and exit (review)
    ianitor-wifi.ps1 -RenderPng <f> -Mock   # ...with a fake network list (no real SSIDs leaked)
    ianitor-wifi.ps1 -Mock           # window with the fake list (demo without a radio)

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1 + IanitorCommon.ps1.
  Menu: Internet category / Temp Work tab, shown when a WLAN interface exists.
#>
[CmdletBinding()]
param(
    [switch]$Probe,
    [string]$RenderPng,
    [switch]$Mock
)

$ErrorActionPreference = 'Stop'

# ----------------------------------------------------------------------------- netsh plumbing ---

function Invoke-Netsh {
    # run netsh and return its stdout lines (array). Never throws; empty array on failure.
    # NOTE: the parameter must NOT be named $Args - that collides with PowerShell's automatic
    # $args variable and the splat silently passes nothing (netsh then prints its own help).
    # $script:NetshExit holds netsh's exit code afterwards (-1 when it could not be run).
    param([string[]]$NetshArgs)
    $ErrorActionPreference = 'Continue'   # with Stop, 2>&1 on a native exe throws on its first stderr line (5.1)
    $script:NetshExit = -1
    try {
        $out = & netsh @NetshArgs 2>&1
        $script:NetshExit = $LASTEXITCODE
        if ($null -eq $out) { return @() }
        return @($out | ForEach-Object { [string]$_ })
    } catch { return @() }
}

function Get-WlanInterface {
    # Parse `netsh wlan show interfaces`. Returns an object describing the WLAN adapter + its state,
    # or a NotPresent/ServiceDown object the UI turns into a "stack not up" card.
    $lines = Invoke-Netsh @('wlan', 'show', 'interfaces')
    $joined = ($lines -join "`n")

    # Match as SUBSTRINGS (per the backend contract): exact wording/punctuation can shift by build.
    if ($joined -match 'not running') {
        return [pscustomobject]@{ Present = $false; ServiceDown = $true; Reason = 'Wi-Fi is switched off in Windows (service stopped).'; State = $null }
    }
    if ($joined -match 'no wireless interface') {
        return [pscustomobject]@{ Present = $false; ServiceDown = $false; Reason = 'This PC has no Wi-Fi card, or its driver is not loaded. Plug in a USB Wi-Fi adapter, or use a cable, then press Rescan.'; State = $null }
    }

    $o = [ordered]@{
        Present = $false; ServiceDown = $false; Reason = $null
        Name = $null; Description = $null; State = $null; Ssid = $null
        Signal = $null; Auth = $null; Radio = $null; GuidSeen = $false
    }
    foreach ($ln in $lines) {
        if     ($ln -match '^\s*Name\s*:\s*(.+?)\s*$')               { $o.Name = $matches[1]; $o.Present = $true }
        elseif ($ln -match '^\s*Description\s*:\s*(.+?)\s*$')        { $o.Description = $matches[1] }
        elseif ($ln -match '^\s*GUID\s*:\s*(.+?)\s*$')              { $o.GuidSeen = $true; $o.Present = $true }
        elseif ($ln -match '^\s*State\s*:\s*(.+?)\s*$')             { $o.State = $matches[1] }
        elseif ($ln -match '^\s*SSID\s*:\s?(.*)$')                 { $o.Ssid = $matches[1] }   # 280: a name may start or end with a space
        elseif ($ln -match '^\s*Signal\s*:\s*(\d+)%')              { $o.Signal = [int]$matches[1] }
        elseif ($ln -match '^\s*Authentication\s*:\s*(.+?)\s*$')    { $o.Auth = $matches[1] }
        elseif ($ln -match '^\s*Radio type\s*:\s*(.+?)\s*$')       { $o.Radio = $matches[1] }
    }
    if (-not $o.Present) {
        # no Name/GUID line at all - treat as no adapter (covers unexpected empty output)
        return [pscustomobject]@{ Present = $false; ServiceDown = $false; Reason = 'This PC has no Wi-Fi card, or its driver is not loaded. Plug in a USB Wi-Fi adapter, or use a cable, then press Rescan.'; State = $null }
    }
if (-not $o.State) { $o.State = 'disconnected' }
    return [pscustomobject]$o
}

function Get-WlanKind {
    # classify an Authentication string into: Open / Personal (connectable v1) / WPA3 / Enterprise / Old.
    # Old (280): WPA1 ("WPA-Personal") or TKIP-only encryption; the profile here is WPA2PSK/AES, so those fail.
    param([string]$Auth, [string]$Encryption)
    $a = ($Auth + '')
    $e = ($Encryption + '')
    if ($a -match 'Open' -or $a -eq '' ) { return 'Open' }
    # 1561A: company networks first: "WPA3-Enterprise 192-bit" must not be taken for WPA3-Personal
    if ($a -match 'Enterprise' -or $a -match '802\.1X') { return 'Enterprise' }
    if ($a -match 'WPA3' -or $a -match 'SAE') { return 'WPA3' }
    if ($a -match '^\s*WPA-' -or $a -match '^\s*WPAPSK' -or ($e -match 'TKIP' -and $e -notmatch 'CCMP|AES')) { return 'Old' }
    if ($a -match 'WPA2' -or $a -match 'WPA-' -or $a -match 'WPA ' -or $a -match 'Personal' -or $a -match 'PSK') { return 'Personal' }
    return 'Personal'
}

function Get-WlanNetworks {
    # Parse `netsh wlan show networks mode=bssid` -> one entry per SSID (best signal kept).
    $lines = Invoke-Netsh @('wlan', 'show', 'networks', 'mode=bssid')
    $nets = @()
    $cur = $null
    foreach ($ln in $lines) {
        if ($ln -match '^\s*SSID\s+\d+\s*:\s?(.*)$') {
            if ($cur) { $nets += $cur }
            $name = $matches[1]   # 280: kept as broadcast (leading / trailing spaces are part of the name); trimmed only for display
            $cur = [ordered]@{ Ssid = $name; Hidden = [string]::IsNullOrEmpty($name); Auth = ''; Encryption = ''; Signal = 0 }
        }
        elseif ($cur) {
            if     ($ln -match '^\s*Authentication\s*:\s*(.+?)\s*$') { $cur.Auth = $matches[1] }
            elseif ($ln -match '^\s*Encryption\s*:\s*(.+?)\s*$')    { $cur.Encryption = $matches[1] }
            elseif ($ln -match '^\s*Signal\s*:\s*(\d+)%')           { $s = [int]$matches[1]; if ($s -gt $cur.Signal) { $cur.Signal = $s } }
        }
    }
    if ($cur) { $nets += $cur }

    $out = @()
    foreach ($n in $nets) {
        $kind = Get-WlanKind $n.Auth $n.Encryption
        $disp = $n.Ssid.Trim()
        if ($n.Hidden -or -not $disp) { $disp = '(hidden network)' }
        $out += [pscustomobject]@{
            Ssid = $n.Ssid; Display = $disp; Hidden = $n.Hidden
            Auth = $n.Auth; Encryption = $n.Encryption; Signal = $n.Signal
            Kind = $kind; Quote = $n.Ssid.Contains('"')
            Connectable = ((-not $n.Hidden) -and ($kind -eq 'Open' -or $kind -eq 'Personal' -or $kind -eq 'WPA3') -and -not $n.Ssid.Contains('"'))
            # 1561A: a hidden entry can be joined once the user types its name
            CanHidden = ($n.Hidden -and ($kind -eq 'Open' -or $kind -eq 'Personal' -or $kind -eq 'WPA3'))
        }
    }
    return ($out | Sort-Object -Property @{ Expression = 'Signal'; Descending = $true }, @{ Expression = 'Display'; Descending = $false })
}

function Get-WlanIPv4 {
    # best-effort IPv4 for the WLAN adapter, by interface alias/description. Works live + in PE.
    param([string]$Name)
    try {
        if (Get-Command Get-NetIPAddress -ErrorAction SilentlyContinue) {
            $a = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                 Where-Object { $_.InterfaceAlias -eq $Name -and $_.IPAddress -notmatch '^169\.254\.' } |
                 Select-Object -First 1
            if ($a) { return $a.IPAddress }
        }
    } catch {}
    # fallback: parse ipconfig for the adapter block named like the interface
    try {
        $cfg = & ipconfig 2>$null
        $inBlock = $false
        foreach ($ln in $cfg) {
            if ($ln -match 'adapter .*Wi-?Fi' -or ($Name -and $ln -match [regex]::Escape($Name))) { $inBlock = $true; continue }
            if ($ln -match '^\S' -and $ln -match 'adapter') { $inBlock = $false }
            if ($inBlock -and $ln -match 'IPv4 Address.*:\s*([0-9\.]+)') { return $matches[1] }
        }
    } catch {}
    return $null
}

# -------------------------------------------------------------------------- profile + connect ---

function New-WlanProfileXml {
    # Build a WLANProfile XML string. Kind: Open, Personal (WPA2PSK/AES) or WPA3 (WPA3SAE/AES, 1561A). SSID + key are
    # escaped. -Hidden (1561A): the network does not broadcast its name, so the profile says <nonBroadcast>true.
    param([string]$Ssid, [string]$Kind, [string]$Key, [switch]$Hidden)
    $ssidEsc = [System.Security.SecurityElement]::Escape($Ssid)
    $nb = ''; if ($Hidden) { $nb = '<nonBroadcast>true</nonBroadcast>' }
    $head = '<?xml version="1.0"?>' + "`r`n" +
            '<WLANProfile xmlns="http://www.microsoft.com/networking/WLAN/profile/v1">' + "`r`n" +
            '  <name>' + $ssidEsc + '</name>' + "`r`n" +
            '  <SSIDConfig><SSID><name>' + $ssidEsc + '</name></SSID>' + $nb + '</SSIDConfig>' + "`r`n" +
            '  <connectionType>ESS</connectionType>' + "`r`n" +
            '  <connectionMode>manual</connectionMode>' + "`r`n"
    if ($Kind -eq 'Open') {
        $sec = '  <MSM><security>' + "`r`n" +
               '    <authEncryption><authentication>open</authentication><encryption>none</encryption><useOneX>false</useOneX></authEncryption>' + "`r`n" +
               '  </security></MSM>' + "`r`n"
    } else {
        $keyEsc = [System.Security.SecurityElement]::Escape($Key)
        $auth = 'WPA2PSK'; if ($Kind -eq 'WPA3') { $auth = 'WPA3SAE' }
        $sec = '  <MSM><security>' + "`r`n" +
               '    <authEncryption><authentication>' + $auth + '</authentication><encryption>AES</encryption><useOneX>false</useOneX></authEncryption>' + "`r`n" +
               '    <sharedKey><keyType>passPhrase</keyType><protected>false</protected><keyMaterial>' + $keyEsc + '</keyMaterial></sharedKey>' + "`r`n" +
               '  </security></MSM>' + "`r`n"
    }
    return $head + $sec + '</WLANProfile>' + "`r`n"
}

function Connect-WlanNetwork {
    # add the profile, then connect. Returns @{ Ok; Message }.
    param([string]$Ssid, [string]$Kind, [string]$Key, [switch]$Hidden)
    # 280: a double quote in the name would add netsh parameters (PowerShell 5.1 does not escape it)
    if ($Ssid.Contains('"')) { return @{ Ok = $false; Message = (Get-WlanQuoteText) } }
    $xml = New-WlanProfileXml -Ssid $Ssid -Kind $Kind -Key $Key -Hidden:$Hidden
    $tmp = [System.IO.Path]::Combine($env:TEMP, ('ianitor-wifi-' + [guid]::NewGuid().ToString('N') + '.xml'))
    try {
        [System.IO.File]::WriteAllText($tmp, $xml, (New-Object System.Text.UTF8Encoding($false)))
        # 280: an earlier try (wrong password) left a profile; take it away quietly so the new key is used
        $null = Invoke-Netsh @('wlan', 'delete', 'profile', ('name=' + $Ssid))
        $addOut = (Invoke-Netsh @('wlan', 'add', 'profile', ('filename=' + $tmp), 'user=all')) -join "`n"
        if ($script:NetshExit -ne 0 -and $addOut -notmatch 'added on interface' -and $addOut -notmatch 'is added' -and $addOut -notmatch 'is updated') {
            return @{ Ok = $false; Message = ('Could not add the Wi-Fi profile. ' + $addOut.Trim()) }
        }
        $conOut = (Invoke-Netsh @('wlan', 'connect', ('name=' + $Ssid), ('ssid=' + $Ssid))) -join "`n"
        if ($conOut -match 'completed successfully' -or $conOut -match 'request was completed') {
            return @{ Ok = $true; Message = 'Connecting...' }
        }
        return @{ Ok = $false; Message = ('Connect request failed. ' + $conOut.Trim()) }
    } catch {
        return @{ Ok = $false; Message = ('Connect error: ' + $_.Exception.Message) }
    } finally {
        try { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue } } catch {}
    }
}

function Get-WlanProfileKind {
    # 1561A: the list's Kind -> the profile Kind (Open / Personal = WPA2PSK / WPA3 = WPA3SAE)
    param([string]$Kind)
    if ($Kind -eq 'Open') { return 'Open' }
    if ($Kind -eq 'WPA3') { return 'WPA3' }
    return 'Personal'
}

function Test-WlanSsidOk {
    # 1561A: the typed name of a hidden network: 1 to 32 bytes, no double quote (netsh cannot take it safely)
    param([string]$Ssid)
    if ([string]::IsNullOrWhiteSpace($Ssid)) { return 'Type the name of the network.' }
    if ($Ssid.Contains('"')) { return (Get-WlanQuoteText) }
    if ([System.Text.Encoding]::UTF8.GetByteCount($Ssid) -gt 32) { return 'A Wi-Fi name is at most 32 characters long.' }
    return ''
}

function Get-WlanWhyNot {
    # the words on a card whose network cannot be joined from here
    param($Net)
    if ($Net.Kind -eq 'Enterprise') { return 'cannot connect (company network)' }
    if ($Net.Hidden)                { return 'cannot connect (hidden)' }
    if ($Net.Kind -eq 'Old')        { return 'cannot connect (old security)' }
    if ($Net.Quote)                 { return 'cannot connect (name has a quote mark)' }
    return 'cannot connect'
}

function Disconnect-Wlan {
    $out = (Invoke-Netsh @('wlan', 'disconnect')) -join "`n"
    return @{ Ok = ($out -match 'completed successfully' -or $out -match 'request was completed'); Message = $out.Trim() }
}

function Get-WlanQuoteText {
    return 'This network''s name has a double quote (") in it. Windows'' netsh cannot take such a name safely, so this window cannot connect to it.'
}

function Remove-WlanProfile {
    param([string]$Ssid)
    if ($Ssid.Contains('"')) { return @{ Ok = $false; Message = (Get-WlanQuoteText) } }
    $out = (Invoke-Netsh @('wlan', 'delete', 'profile', ('name=' + $Ssid))) -join "`n"
    return @{ Ok = ($out -match 'is deleted' -or $out -match 'deleted from'); Message = $out.Trim() }
}

function Wait-ForConnect {
    # poll the interface up to $Seconds for State=connected to $Ssid; return the interface object.
    param([string]$Ssid, [int]$Seconds = 8)
    $deadline = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $deadline) {
        $i = Get-WlanInterface
        if ($i.Present -and $i.State -match '^connected' -and ($i.Ssid -eq $Ssid -or -not $Ssid)) { return $i }
        Start-Sleep -Milliseconds 600
        try { [System.Windows.Forms.Application]::DoEvents() } catch {}
    }
    return (Get-WlanInterface)
}

# ------------------------------------------------------------------------------- mock dataset ---

function Get-MockInterface {
    [pscustomobject]@{ Present = $true; ServiceDown = $false; Reason = $null
        Name = 'Wi-Fi'; Description = 'Ianitor Demo WLAN Adapter'; State = 'disconnected'
        Ssid = $null; Signal = $null; Auth = $null; Radio = $null; GuidSeen = $true }
}
function Get-MockNetworks {
    $raw = @(
        @{ S = 'Workshop-5G';    A = 'WPA2-Personal';   E = 'CCMP'; Sig = 92; K = 'Personal' },
        @{ S = 'Lobby Guest';    A = 'Open';             E = 'None'; Sig = 78; K = 'Open' },
        @{ S = 'MeetingRoom-AX'; A = 'WPA3-Personal';    E = 'CCMP'; Sig = 64; K = 'WPA3' },
        @{ S = 'Corp-Secure';    A = 'WPA2-Enterprise';  E = 'CCMP'; Sig = 55; K = 'Enterprise' },
        @{ S = 'BackOffice';     A = 'WPA2-Personal';    E = 'CCMP'; Sig = 41; K = 'Personal' },
        @{ S = 'OldRouter';      A = 'WPA-Personal';     E = 'TKIP'; Sig = 37; K = 'Old' },
        @{ S = '';               A = 'WPA2-Personal';    E = 'CCMP'; Sig = 33; K = 'Personal' }
    )
    $out = @()
    foreach ($r in $raw) {
        $hidden = [string]::IsNullOrEmpty($r.S)
        $disp = $r.S; if ($hidden) { $disp = '(hidden network)' }
        $out += [pscustomobject]@{
            Ssid = $r.S; Display = $disp; Hidden = $hidden; Auth = $r.A; Encryption = $r.E
            Signal = $r.Sig; Kind = $r.K; Quote = $r.S.Contains('"')
            Connectable = ((-not $hidden) -and ($r.K -eq 'Open' -or $r.K -eq 'Personal' -or $r.K -eq 'WPA3') -and -not $r.S.Contains('"'))
            CanHidden = ($hidden -and ($r.K -eq 'Open' -or $r.K -eq 'Personal' -or $r.K -eq 'WPA3'))
        }
    }
    return $out
}

# ----------------------------------------------------------------------------------- Probe UI ---

if ($Probe) {
    if ($Mock) { $iface = Get-MockInterface; $nets = Get-MockNetworks }
    else       { $iface = Get-WlanInterface; if ($iface.Present) { $nets = Get-WlanNetworks } else { $nets = @() } }

    if (-not $iface.Present) {
        if ($iface.ServiceDown) { 'WLAN interface: service not running (wlansvc down)' }
        else { 'WLAN interface: none present' }
        ('  ' + $iface.Reason)
        return
    }
    'WLAN interface: {0} ({1})' -f $iface.Name, $iface.Description
    'State: {0}' -f $iface.State
    if ($iface.State -match '^connected') {
        $ip = $null; if (-not $Mock) { $ip = Get-WlanIPv4 -Name $iface.Name }
        '  SSID: {0}   Signal: {1}%   IPv4: {2}' -f $iface.Ssid, $iface.Signal, ($(if ($ip) { $ip } else { '(none)' }))
    }
    $all = @($nets)
    $open = @($all | Where-Object { $_.Kind -eq 'Open' }).Count
    $pers = @($all | Where-Object { $_.Kind -eq 'Personal' }).Count
    $wpa3 = @($all | Where-Object { $_.Kind -eq 'WPA3' }).Count
    $ent  = @($all | Where-Object { $_.Kind -eq 'Enterprise' }).Count
    $hid  = @($all | Where-Object { $_.Hidden }).Count
    'Networks visible: {0}  (open {1}, WPA2-personal {2}, WPA3 {3}, enterprise {4}, hidden {5})' -f $all.Count, $open, $pers, $wpa3, $ent, $hid
    'Connectable: {0}' -f (@($all | Where-Object { $_.Connectable }).Count)
    return
}

# ----------------------------------------------------------------------------------- Window UI ---

. "$PSScriptRoot\IanitorTheme.ps1"
. "$PSScriptRoot\IanitorCommon.ps1"

function Show-IanitorKeyPrompt {
    # themed modal: ask for a Wi-Fi passphrase. Returns the key string, or $null if cancelled.
    param([string]$Ssid)
    $dlg = New-IanitorForm -Title 'Ianitor - Wi-Fi password' -Width 420 -Height 210
    $dlg.MinimumSize = New-Object System.Drawing.Size(420, 210)
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.StartPosition = 'CenterParent'

    $h = New-IanitorHeader -Text 'Password'
    $h.Location = New-Object System.Drawing.Point(18, 14)
    $dlg.Controls.Add($h)

    $sub = New-IanitorLabel -Text ('Network: ' + $Ssid) -Dim
    $sub.MaximumSize = New-Object System.Drawing.Size(384, 0)
    $sub.Location = New-Object System.Drawing.Point(20, 48)
    $dlg.Controls.Add($sub)

    $box = New-Object System.Windows.Forms.TextBox
    $box.Size = New-Object System.Drawing.Size(384, 26)
    $box.Location = New-Object System.Drawing.Point(20, 76)
    $box.BackColor = $IanitorTheme.SlateDark
    $box.ForeColor = $IanitorTheme.Text
    $box.BorderStyle = 'FixedSingle'
    $box.Font = $IanitorTheme.UiFont
    $box.UseSystemPasswordChar = $true
    $dlg.Controls.Add($box)

    $show = New-Object System.Windows.Forms.CheckBox
    $show.Text = 'Show password'
    $show.AutoSize = $true
    $show.ForeColor = $IanitorTheme.TextDim
    $show.BackColor = [System.Drawing.Color]::Transparent
    $show.Location = New-Object System.Drawing.Point(20, 110)
    $show.Add_CheckedChanged({ $box.UseSystemPasswordChar = -not $show.Checked }.GetNewClosure())
    $dlg.Controls.Add($show)

    $ok = New-IanitorButton -Text 'Connect' -Width 110 -Height 30
    $ok.Location = New-Object System.Drawing.Point(184, 140)
    $ok.BackColor = $IanitorTheme.AmberDim
    $ok.ForeColor = $IanitorTheme.Slate
    $ok.FlatAppearance.BorderColor = $IanitorTheme.Amber
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $dlg.Controls.Add($ok)
    $dlg.AcceptButton = $ok

    $cancel = New-IanitorButton -Text 'Cancel' -Width 100 -Height 30
    $cancel.Location = New-Object System.Drawing.Point(300, 140)
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($cancel)
    $dlg.CancelButton = $cancel

    $dlg.Add_Shown({ $box.Focus() }.GetNewClosure())
    $res = $dlg.ShowDialog()
    $val = $box.Text
    $dlg.Dispose()
    if ($res -eq [System.Windows.Forms.DialogResult]::OK -and $val.Length -gt 0) { return $val }
    return $null
}

function Show-IanitorHiddenPrompt {
    # 1561A: themed modal for a hidden network: its name, its security, its password. Returns
    # @{ Ssid; Kind = Open|Personal|WPA3; Key } or $null if cancelled. -Ssid / -Kind pre-fill (a hidden entry of the list).
    param([string]$Kind = 'Personal')
    $dlg = New-IanitorForm -Title 'Ianitor - Hidden Wi-Fi network' -Width 440 -Height 330
    $dlg.MinimumSize = New-Object System.Drawing.Size(440, 330)
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.StartPosition = 'CenterParent'
    $h = New-IanitorHeader -Text 'Hidden network'
    $h.Location = New-Object System.Drawing.Point(18, 14)
    $dlg.Controls.Add($h)
    $sub = New-IanitorLabel -Text 'A hidden network does not announce its name. Type the name exactly as the router has it (capital letters count).' -Dim
    $sub.MaximumSize = New-Object System.Drawing.Size(396, 0)
    $sub.Location = New-Object System.Drawing.Point(20, 48)
    $dlg.Controls.Add($sub)

    $l1 = New-IanitorLabel -Text 'Network name'
    $l1.Location = New-Object System.Drawing.Point(20, 96); $dlg.Controls.Add($l1)
    $name = New-Object System.Windows.Forms.TextBox
    $name.Size = New-Object System.Drawing.Size(396, 26); $name.Location = New-Object System.Drawing.Point(20, 118)
    $name.BackColor = $IanitorTheme.SlateDark; $name.ForeColor = $IanitorTheme.Text; $name.BorderStyle = 'FixedSingle'; $name.Font = $IanitorTheme.UiFont
    $dlg.Controls.Add($name)

    $l2 = New-IanitorLabel -Text 'Security'
    $l2.Location = New-Object System.Drawing.Point(20, 152); $dlg.Controls.Add($l2)
    $sec = New-Object System.Windows.Forms.ComboBox
    $sec.DropDownStyle = 'DropDownList'; $sec.Size = New-Object System.Drawing.Size(396, 26); $sec.Location = New-Object System.Drawing.Point(20, 174)
    $sec.BackColor = $IanitorTheme.SlateDark; $sec.ForeColor = $IanitorTheme.Text; $sec.Font = $IanitorTheme.UiFont
    [void]$sec.Items.Add('WPA2-Personal (most home and shop networks)')
    [void]$sec.Items.Add('WPA3-Personal')
    [void]$sec.Items.Add('Open (no password)')
    $sec.SelectedIndex = $(if ($Kind -eq 'WPA3') { 1 } elseif ($Kind -eq 'Open') { 2 } else { 0 })
    $dlg.Controls.Add($sec)

    $l3 = New-IanitorLabel -Text 'Password'
    $l3.Location = New-Object System.Drawing.Point(20, 208); $dlg.Controls.Add($l3)
    $box = New-Object System.Windows.Forms.TextBox
    $box.Size = New-Object System.Drawing.Size(396, 26); $box.Location = New-Object System.Drawing.Point(20, 230)
    $box.BackColor = $IanitorTheme.SlateDark; $box.ForeColor = $IanitorTheme.Text; $box.BorderStyle = 'FixedSingle'; $box.Font = $IanitorTheme.UiFont
    $box.UseSystemPasswordChar = $true
    $dlg.Controls.Add($box)
    $sec.Add_SelectedIndexChanged({ $box.Enabled = ($sec.SelectedIndex -ne 2) }.GetNewClosure())
    $box.Enabled = ($sec.SelectedIndex -ne 2)

    $warn = New-IanitorLabel -Text '' -Dim
    $warn.ForeColor = $IanitorTheme.Bad; $warn.MaximumSize = New-Object System.Drawing.Size(396, 0)
    $warn.Location = New-Object System.Drawing.Point(20, 262); $dlg.Controls.Add($warn)

    $ok = New-IanitorButton -Text 'Connect' -Width 110 -Height 30
    $ok.Location = New-Object System.Drawing.Point(206, 252)
    $ok.BackColor = $IanitorTheme.AmberDim; $ok.ForeColor = $IanitorTheme.Slate; $ok.FlatAppearance.BorderColor = $IanitorTheme.Amber
    $dlg.Controls.Add($ok)
    $dlg.AcceptButton = $ok
    $cancel = New-IanitorButton -Text 'Cancel' -Width 100 -Height 30
    $cancel.Location = New-Object System.Drawing.Point(322, 252)
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($cancel)
    $dlg.CancelButton = $cancel
    $ok.Add_Click({
        $w = Test-WlanSsidOk $name.Text
        if (-not $w -and $sec.SelectedIndex -ne 2 -and $box.Text.Length -eq 0) { $w = 'Type the password.' }
        if ($w) { $warn.Text = $w; return }
        $dlg.DialogResult = [System.Windows.Forms.DialogResult]::OK
    }.GetNewClosure())
    $dlg.Add_Shown({ $name.Focus() }.GetNewClosure())
    $res = $dlg.ShowDialog()
    $out = $null
    if ($res -eq [System.Windows.Forms.DialogResult]::OK) {
        $k = 'Personal'; if ($sec.SelectedIndex -eq 1) { $k = 'WPA3' } elseif ($sec.SelectedIndex -eq 2) { $k = 'Open' }
        $out = @{ Ssid = $name.Text; Kind = $k; Key = $(if ($k -eq 'Open') { '' } else { $box.Text }) }
    }
    $dlg.Dispose()
    return $out
}

# ---- state the UI reads/refreshes ----
$script:iface = $null
$script:nets = @()

function Update-State {
    if ($Mock) { $script:iface = Get-MockInterface; $script:nets = Get-MockNetworks; return }
    $script:iface = Get-WlanInterface
    if ($script:iface.Present) { $script:nets = Get-WlanNetworks } else { $script:nets = @() }
}

Update-State

$form = New-IanitorForm -Title 'Ianitor - Wi-Fi' -Width 680 -Height 600   # 318: the tile's name

$header = New-IanitorHeader -Text 'Connect to Wi-Fi'
$header.Location = New-Object System.Drawing.Point(20, 16)
$form.Controls.Add($header)

$sub = New-IanitorLabel -Text 'Connect to Wi-Fi first. Other tools that need the internet will then work.' -Dim
$sub.Location = New-Object System.Drawing.Point(22, 48)
$form.Controls.Add($sub)

# status strip (interface state / current connection), re-rendered by Render-Status
$statusCard = New-IanitorCard -Width 636 -Height 64
$statusCard.Location = New-Object System.Drawing.Point(20, 76)
$form.Controls.Add($statusCard)

$refreshBtn = New-IanitorButton -Text 'Rescan' -Width 100 -Height 28
$refreshBtn.Location = New-Object System.Drawing.Point(20, 150)
$form.Controls.Add($refreshBtn)

$disconnectBtn = New-IanitorButton -Text 'Disconnect' -Width 110 -Height 28
$disconnectBtn.Location = New-Object System.Drawing.Point(128, 150)
$form.Controls.Add($disconnectBtn)

$hiddenBtn = New-IanitorButton -Text 'Join a hidden network...' -Width 190 -Height 28
$hiddenBtn.Location = New-Object System.Drawing.Point(246, 150)
$hiddenBtn.Add_Click({ Do-ConnectHidden 'Personal' }.GetNewClosure())
$form.Controls.Add($hiddenBtn)

$msg = New-IanitorLabel -Text '' -Dim
$msg.MaximumSize = New-Object System.Drawing.Size(210, 0)
$msg.Location = New-Object System.Drawing.Point(446, 154)
$form.Controls.Add($msg)

# scrollable network list
$panel = New-Object System.Windows.Forms.FlowLayoutPanel
$panel.Location = New-Object System.Drawing.Point(18, 190)
$panel.Size = New-Object System.Drawing.Size(640, 300)
$panel.FlowDirection = 'TopDown'
$panel.WrapContents = $false
$panel.AutoScroll = $true
$panel.BackColor = $IanitorTheme.Slate
$form.Controls.Add($panel)

$credit = New-IanitorCredit -Text 'Connects to open, WPA2 and WPA3 networks, and to hidden ones. Company (802.1X) networks cannot be joined from here.'
$credit.MaximumSize = New-Object System.Drawing.Size(636, 0)
$credit.Location = New-Object System.Drawing.Point(22, 540)
$form.Controls.Add($credit)

function Set-Msg {
    param([string]$Text, [string]$Kind = 'dim')
    $msg.Text = $Text
    if     ($Kind -eq 'good') { $msg.ForeColor = $IanitorTheme.Good }
    elseif ($Kind -eq 'bad')  { $msg.ForeColor = $IanitorTheme.Bad }
    else                      { $msg.ForeColor = $IanitorTheme.TextDim }
    try { [System.Windows.Forms.Application]::DoEvents() } catch {}
}

function Render-Status {
    $statusCard.Controls.Clear()
    $i = $script:iface
    if (-not $i.Present) {
        $t = New-IanitorLabel -Text 'Wi-Fi is not working yet' -Heading
        $t.ForeColor = $IanitorTheme.Warn
        $t.Location = New-Object System.Drawing.Point(14, 8)
        $statusCard.Controls.Add($t)
        $r = New-IanitorLabel -Text $i.Reason -Dim
        $r.MaximumSize = New-Object System.Drawing.Size(600, 0)
        $r.Location = New-Object System.Drawing.Point(14, 34)
        $statusCard.Controls.Add($r)
        $disconnectBtn.Enabled = $false
        return
    }
    if ($i.State -match '^connected') {
        $ip = $null; if (-not $Mock) { $ip = Get-WlanIPv4 -Name $i.Name }
        $t = New-IanitorLabel -Text ('Connected: ' + $i.Ssid) -Heading
        $t.ForeColor = $IanitorTheme.Good
        $t.Location = New-Object System.Drawing.Point(14, 8)
        $statusCard.Controls.Add($t)
        $detTxt = 'Signal ' + ($(if ($null -ne $i.Signal) { [string]$i.Signal + '%' } else { '-' })) + '. Address: ' + ($(if ($ip) { $ip } else { 'getting one...' }))
        $det = New-IanitorLabel -Text $detTxt -Dim
        $det.Location = New-Object System.Drawing.Point(14, 36)
        $statusCard.Controls.Add($det)
        $disconnectBtn.Enabled = $true
    } else {
        $t = New-IanitorLabel -Text ('Wi-Fi card ready: ' + $i.Name) -Heading
        $t.Location = New-Object System.Drawing.Point(14, 8)
        $statusCard.Controls.Add($t)
        $det = New-IanitorLabel -Text 'Not connected. Pick a network below.' -Dim
        $det.Location = New-Object System.Drawing.Point(14, 36)
        $statusCard.Controls.Add($det)
        $disconnectBtn.Enabled = $false
    }
}

function Get-KindBadge {
    param($Net)
    if ($Net.Hidden)                 { return @{ Text = 'hidden';     Color = $IanitorTheme.TextFaint } }
    if ($Net.Kind -eq 'Open')        { return @{ Text = 'open';       Color = $IanitorTheme.Info } }
    if ($Net.Kind -eq 'WPA3')        { return @{ Text = 'WPA3';       Color = $IanitorTheme.Good } }
    if ($Net.Kind -eq 'Enterprise')  { return @{ Text = 'enterprise'; Color = $IanitorTheme.TextFaint } }
    if ($Net.Kind -eq 'Old')         { return @{ Text = 'old WPA / TKIP'; Color = $IanitorTheme.TextFaint } }
    return @{ Text = 'WPA2';         Color = $IanitorTheme.Good }
}

function Do-Connect {
    param($Net)
    if ($Net.Ssid.Contains('"')) { Set-Msg (Get-WlanQuoteText) 'bad'; return }
    if ($Net.Kind -eq 'Old') { Set-Msg 'This network uses old security (WPA or TKIP) that Ianitor cannot connect to. Change the router to WPA2 (AES) and try again.' 'bad'; return }
    $key = ''
    if ($Net.Kind -ne 'Open') {
        $key = Show-IanitorKeyPrompt -Ssid $Net.Ssid
        if ($null -eq $key) { Set-Msg 'Cancelled.' 'dim'; return }
    }
    Set-Msg ('Connecting to ' + $Net.Ssid + '...') 'dim'
    if ($Mock) { Start-Sleep -Milliseconds 300; Set-Msg 'Mock mode: no radio - connect not performed.' 'dim'; return }
    $kind = Get-WlanProfileKind $Net.Kind
    $res = Connect-WlanNetwork -Ssid $Net.Ssid -Kind $kind -Key $key
    if (-not $res.Ok) { Set-Msg $res.Message 'bad'; return }
    $i = Wait-ForConnect -Ssid $Net.Ssid -Seconds 15
    Update-State
    Render-Status
    if ($i.Present -and $i.State -match '^connected' -and $i.Ssid -eq $Net.Ssid) {
        Set-Msg ('Connected to ' + $Net.Ssid + '.') 'good'
    } else {
        Set-Msg ('Could not connect to ' + $Net.Ssid + '. The password is wrong, or the signal is too weak. Check the password and try again nearer to the router.') 'bad'
    }
}

function Do-ConnectHidden {
    # 1561A: join a network that does not announce its name; the user types the name (and security, password)
    param([string]$Kind = 'Personal')
    $in = Show-IanitorHiddenPrompt -Kind $Kind
    if ($null -eq $in) { Set-Msg 'Cancelled.' 'dim'; return }
    $bad = Test-WlanSsidOk $in.Ssid
    if ($bad) { Set-Msg $bad 'bad'; return }
    Set-Msg ('Connecting to ' + $in.Ssid + '...') 'dim'
    if ($Mock) { Start-Sleep -Milliseconds 300; Set-Msg 'Mock mode: no radio - connect not performed.' 'dim'; return }
    $res = Connect-WlanNetwork -Ssid $in.Ssid -Kind $in.Kind -Key $in.Key -Hidden
    if (-not $res.Ok) { Set-Msg $res.Message 'bad'; return }
    $i = Wait-ForConnect -Ssid $in.Ssid -Seconds 20
    Update-State
    Render-Status
    Render-Networks
    if ($i.Present -and $i.State -match '^connected' -and $i.Ssid -eq $in.Ssid) {
        Set-Msg ('Connected to ' + $in.Ssid + '.') 'good'
    } else {
        Set-Msg ('Could not connect to ' + $in.Ssid + '. The name or the password is wrong, or the signal is too weak. Capital and small letters in the name count.') 'bad'
    }
}

function Do-Forget {
    param($Net)
    if ($Mock) { Set-Msg 'Mock mode: forget not performed.' 'dim'; return }
    $res = Remove-WlanProfile -Ssid $Net.Ssid
    if ($Net.Ssid.Contains('"')) { Set-Msg $res.Message 'bad'; return }
    if ($res.Ok) { Set-Msg ($Net.Ssid + ' was removed from this PC.') 'dim' } else { Set-Msg ($Net.Ssid + ' was not saved on this PC.') 'dim' }
}

function Render-Networks {
    $panel.Controls.Clear()
    if (-not $script:iface.Present) {
        $e = New-IanitorLabel -Text 'No networks to show yet.' -Dim
        $e.MaximumSize = New-Object System.Drawing.Size(600, 0)
        $panel.Controls.Add($e)
        return
    }
    if (@($script:nets).Count -eq 0) {
        $e = New-IanitorLabel -Text 'No networks found. Press Rescan, or move closer to an access point.' -Dim
        $e.MaximumSize = New-Object System.Drawing.Size(600, 0)
        $panel.Controls.Add($e)
        return
    }
    foreach ($n in $script:nets) {
        $card = New-IanitorCard -Width 612 -Height 60
        $connectedHere = ($script:iface.State -match '^connected' -and $script:iface.Ssid -eq $n.Ssid -and -not $n.Hidden)

        $name = New-IanitorLabel -Text $n.Display -Heading
        if ($connectedHere) { $name.ForeColor = $IanitorTheme.Good }
        $name.Location = New-Object System.Drawing.Point(14, 9)
        $card.Controls.Add($name)

        $badge = Get-KindBadge $n
        $meta = New-IanitorLabel -Text ($badge.Text + '   signal ' + $n.Signal + '%') -Dim
        $meta.ForeColor = $badge.Color
        $meta.Font = (New-Object System.Drawing.Font('Calibri', 9))
        $meta.Location = New-Object System.Drawing.Point(14, 35)
        $card.Controls.Add($meta)

        if ($n.Connectable) {
            $btn = New-IanitorButton -Text $(if ($connectedHere) { 'Reconnect' } else { 'Connect' }) -Width 96 -Height 28
            $btn.Location = New-Object System.Drawing.Point(388, 16)
            $thisNet = $n
            $btn.Add_Click({ Do-Connect $thisNet }.GetNewClosure())
            $card.Controls.Add($btn)

            $forget = New-IanitorButton -Text 'Forget' -Width 86 -Height 28
            $forget.Location = New-Object System.Drawing.Point(492, 16)
            $thisNet2 = $n
            $forget.Add_Click({ Do-Forget $thisNet2 }.GetNewClosure())
            $card.Controls.Add($forget)
        } else {
            $why = Get-WlanWhyNot $n
            if ($n.CanHidden) {
                # 1561A: a hidden network is joined by typing its name
                $hb = New-IanitorButton -Text 'Type its name...' -Width 150 -Height 28
                $hb.Location = New-Object System.Drawing.Point(428, 16)
                $hk = $n.Kind
                $hb.Add_Click({ Do-ConnectHidden $hk }.GetNewClosure())
                $card.Controls.Add($hb)
            } else {
                $na = New-IanitorLabel -Text $why -Dim
                $na.ForeColor = $IanitorTheme.TextFaint
                # right-aligned in the card: the longer words must not run out of it
                $na.Location = New-Object System.Drawing.Point([Math]::Max(300, (598 - $na.PreferredSize.Width)), 20)
                $card.Controls.Add($na)
            }
        }
        $panel.Controls.Add($card)
    }
}

function Refresh-All {
    Set-Msg 'Scanning...' 'dim'
    Update-State
    Render-Status
    Render-Networks
    Set-Msg '' 'dim'
}

$refreshBtn.Add_Click({ Refresh-All }.GetNewClosure())
$disconnectBtn.Add_Click({
    if ($Mock) { Set-Msg 'Mock mode: disconnect not performed.' 'dim'; return }
    $r = Disconnect-Wlan
    Start-Sleep -Milliseconds 400
    Update-State; Render-Status; Render-Networks
    Set-Msg $(if ($r.Ok) { 'Disconnected.' } else { 'Could not disconnect. Try again.' }) 'dim'
}.GetNewClosure())

Render-Status
Render-Networks

# an error in the window is logged and shown in the message line, never in .NET's own box (IanitorCommon.ps1)
Register-IanitorErrorCatch -Tool 'wifi' -Form $form -RenderPng $RenderPng -OnError { param($t) Set-Msg $t 'bad' }

if ($RenderPng) {
    $form.ShowInTaskbar = $false
    $form.Opacity = 0
    $form.Add_Shown({
        $w = $form.ClientSize.Width
        $h = $form.ClientSize.Height
        $bmp = New-Object System.Drawing.Bitmap($w, $h)
        $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $w, $h)))
        $bmp.Save($RenderPng, [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
        $form.Close()
    }.GetNewClosure())
    [void]$form.ShowDialog()
    "wrote $RenderPng"
    return
}

[void]$form.ShowDialog()
