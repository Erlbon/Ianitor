# test-wifi-wpa3-hidden.ps1 - 1561A: the Wi-Fi tool joins WPA3 (SAE) networks and hidden networks.
# No radio, no netsh, no window: the tool's functions are cut out of ianitor-wifi.ps1 and run with netsh replaced by a
# recorder that returns canned `netsh wlan show networks` text.
#   1. the list: WPA3 is connectable; company (802.1X) networks stay "cannot connect (company network)"; a hidden entry
#      gets a "type its name" way in (CanHidden); old WPA / TKIP stay refused
#   2. the profile XML: WPA3SAE + AES for WPA3, WPA2PSK for WPA2 (unchanged), <nonBroadcast> only for hidden; well-formed
#      XML even with an ampersand in the name or key
#   3. connecting: the profile handed to `netsh wlan add profile` is the right one, then `netsh wlan connect name= ssid=`
#   4. the typed name of a hidden network is checked (empty, double quote, longer than 32 bytes)
# Whether Windows 11's WinPE accepts a WPA3SAE profile cannot be known without the VM; not tested here.
# Exit code = number of failures. ASCII only.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repo 'tests\common\TestFunctions.ps1')
$script:fails = 0
function Check([bool]$Ok, [string]$Name, [string]$Got = '') { if ($Ok) { Write-Host ('OK   ' + $Name) } else { Write-Host ('FAIL ' + $Name + '  ' + $Got); $script:fails++ } }

$win = Join-Path $repo 'owntools\ianitor-wifi.ps1'
. ([scriptblock]::Create((Get-IanitorFunctionText -Path $win -Name 'Get-WlanKind', 'Get-WlanNetworks', 'New-WlanProfileXml', 'Connect-WlanNetwork', 'Get-WlanProfileKind', 'Test-WlanSsidOk', 'Get-WlanQuoteText', 'Get-WlanWhyNot', 'Get-MockNetworks')))

$script:NetshText = @()
$script:NetshCalls = New-Object System.Collections.Generic.List[string]
$script:ProfileSeen = ''
$script:NetshExit = 0
function Invoke-Netsh {
    param([string[]]$NetshArgs)
    $script:NetshCalls.Add($NetshArgs -join ' ')
    $script:NetshExit = 0
    if ($NetshArgs[1] -eq 'add') {
        $f = ($NetshArgs | Where-Object { $_ -like 'filename=*' }) -replace '^filename=', ''
        $script:ProfileSeen = [System.IO.File]::ReadAllText($f)
        return @('Profile is added on interface Wi-Fi.')
    }
    if ($NetshArgs[1] -eq 'connect') { return @('Connection request was completed successfully.') }
    if ($NetshArgs[1] -eq 'show') { return $script:NetshText }
    return @()
}

# 1. the list
$script:NetshText = @(
    'SSID 1 : Home-WPA3', '    Network type            : Infrastructure', '    Authentication          : WPA3-Personal', '    Encryption              : CCMP', '    BSSID 1                 : aa:bb:cc:dd:ee:01', '         Signal             : 80%',
    'SSID 2 : Home-WPA2', '    Authentication          : WPA2-Personal', '    Encryption              : CCMP', '    BSSID 1                 : aa:bb:cc:dd:ee:02', '         Signal             : 70%',
    'SSID 3 : Corp', '    Authentication          : WPA2-Enterprise', '    Encryption              : CCMP', '    BSSID 1                 : aa:bb:cc:dd:ee:03', '         Signal             : 60%',
    'SSID 4 : ', '    Authentication          : WPA3-Personal', '    Encryption              : CCMP', '    BSSID 1                 : aa:bb:cc:dd:ee:04', '         Signal             : 50%',
    'SSID 5 : Old', '    Authentication          : WPA-Personal', '    Encryption              : TKIP', '    BSSID 1                 : aa:bb:cc:dd:ee:05', '         Signal             : 40%',
    'SSID 6 : Corp3', '    Authentication          : WPA3-Enterprise 192-bit', '    Encryption              : GCMP-256', '    BSSID 1                 : aa:bb:cc:dd:ee:06', '         Signal             : 30%',
    'SSID 7 : Quote"d', '    Authentication          : WPA3-Personal', '    Encryption              : CCMP', '    BSSID 1                 : aa:bb:cc:dd:ee:07', '         Signal             : 20%')
$nets = @(Get-WlanNetworks)
function By([string]$S) { return @($nets | Where-Object { $_.Ssid -eq $S })[0] }
Check ((By 'Home-WPA3').Kind -eq 'WPA3' -and (By 'Home-WPA3').Connectable) 'a WPA3-Personal network is connectable'
Check ((By 'Home-WPA2').Kind -eq 'Personal' -and (By 'Home-WPA2').Connectable) 'WPA2 still connectable'
$corp = By 'Corp'
Check ($corp.Kind -eq 'Enterprise' -and -not $corp.Connectable -and -not $corp.CanHidden -and (Get-WlanWhyNot $corp) -eq 'cannot connect (company network)') 'a company (802.1X) network stays "cannot connect (company network)"'
Check ((By 'Corp3').Kind -eq 'Enterprise' -and -not (By 'Corp3').Connectable) 'WPA3-Enterprise is a company network too: not connectable'
$hid = @($nets | Where-Object { $_.Hidden })[0]
Check ($hid.Hidden -and -not $hid.Connectable -and $hid.CanHidden -and $hid.Kind -eq 'WPA3') 'a hidden entry: not listed as connectable, but can be joined by typing its name'
Check ((By 'Old').Kind -eq 'Old' -and -not (By 'Old').Connectable -and -not (By 'Old').CanHidden) 'old WPA / TKIP stays refused'
Check (-not (By 'Quote"d').Connectable) 'a name with a double quote stays refused'
Check ((Get-WlanProfileKind 'WPA3') -eq 'WPA3' -and (Get-WlanProfileKind 'Open') -eq 'Open' -and (Get-WlanProfileKind 'Personal') -eq 'Personal') 'list kind to profile kind'
$mock = @(Get-MockNetworks)
Check ((@($mock | Where-Object { $_.Kind -eq 'WPA3' })[0]).Connectable -and (@($mock | Where-Object { $_.Hidden })[0]).CanHidden) 'the mock list shows the same'

# 2. the profile XML
$x = [xml](New-WlanProfileXml -Ssid 'Home-WPA3' -Kind 'WPA3' -Key 'secret pass')
$ns = New-Object System.Xml.XmlNamespaceManager($x.NameTable); $ns.AddNamespace('p', 'http://www.microsoft.com/networking/WLAN/profile/v1')
Check ($x.SelectSingleNode('//p:authEncryption/p:authentication', $ns).InnerText -eq 'WPA3SAE' -and $x.SelectSingleNode('//p:authEncryption/p:encryption', $ns).InnerText -eq 'AES') 'WPA3 profile: WPA3SAE + AES'
Check ($x.SelectSingleNode('//p:keyMaterial', $ns).InnerText -eq 'secret pass' -and $x.SelectSingleNode('//p:keyType', $ns).InnerText -eq 'passPhrase') 'WPA3 profile: the passphrase'
Check ($null -eq $x.SelectSingleNode('//p:nonBroadcast', $ns)) 'a visible network: no nonBroadcast'
$x2 = [xml](New-WlanProfileXml -Ssid 'Home-WPA2' -Kind 'Personal' -Key 'k')
Check ($x2.SelectSingleNode('//p:authEncryption/p:authentication', $ns).InnerText -eq 'WPA2PSK') 'WPA2 profile unchanged: WPA2PSK'
$x3 = [xml](New-WlanProfileXml -Ssid 'Sneaky & Co' -Kind 'WPA3' -Key 'a&b<c>' -Hidden)
Check ($x3.SelectSingleNode('//p:SSIDConfig/p:nonBroadcast', $ns).InnerText -eq 'true' -and $x3.SelectSingleNode('//p:SSID/p:name', $ns).InnerText -eq 'Sneaky & Co' -and $x3.SelectSingleNode('//p:keyMaterial', $ns).InnerText -eq 'a&b<c>') 'hidden: nonBroadcast true; & and < survive in the name and key (well-formed)'
$x4 = [xml](New-WlanProfileXml -Ssid 'Open one' -Kind 'Open' -Key '' -Hidden)
Check ($x4.SelectSingleNode('//p:authentication', $ns).InnerText -eq 'open' -and $x4.SelectSingleNode('//p:nonBroadcast', $ns).InnerText -eq 'true' -and $null -eq $x4.SelectSingleNode('//p:sharedKey', $ns)) 'hidden open network: open, no key'

# 3. connecting
$script:NetshCalls.Clear()
$r = Connect-WlanNetwork -Ssid 'Hidden WPA3' -Kind 'WPA3' -Key 'pw123456' -Hidden
Check ($r.Ok) 'connect a hidden WPA3 network: ok' $r.Message
Check ($script:ProfileSeen -match 'WPA3SAE' -and $script:ProfileSeen -match '<nonBroadcast>true</nonBroadcast>') 'netsh add profile got the WPA3SAE + nonBroadcast profile'
$calls = @($script:NetshCalls)
Check ($calls[-1] -eq 'wlan connect name=Hidden WPA3 ssid=Hidden WPA3') 'then netsh wlan connect name= ssid=' $calls[-1]
Check (@($calls | Where-Object { $_ -like 'wlan add profile*user=all' }).Count -eq 1) 'the profile is added for all users, as before'
$r = Connect-WlanNetwork -Ssid 'Bad"Name' -Kind 'WPA3' -Key 'x' -Hidden
Check (-not $r.Ok -and $r.Message -like '*double quote*') 'a quote in the name is refused before netsh'

# 4. the typed name
Check ((Test-WlanSsidOk '') -like 'Type the name*' -and (Test-WlanSsidOk '   ') -like 'Type the name*') 'empty name: asked for'
Check ((Test-WlanSsidOk 'a"b') -like '*double quote*') 'double quote: refused'
Check ((Test-WlanSsidOk ('x' * 33)) -like '*at most 32*') '33 characters: refused'
Check ((Test-WlanSsidOk ('x' * 32)) -eq '' -and (Test-WlanSsidOk 'My Net') -eq '') 'a normal name is fine (spaces allowed)'

# the window script itself: the hidden button, the prompt, no old "cannot connect (WPA3)" text
$src = [System.IO.File]::ReadAllText($win)
Check ($src.Contains("'Join a hidden network...'") -and $src.Contains('Show-IanitorHiddenPrompt') -and $src.Contains("'Type its name...'")) 'the window has the hidden-network button, the prompt and the per-card way in'
Check (-not $src.Contains('cannot connect (WPA3)')) 'the old "cannot connect (WPA3)" text is gone'
Write-Host ('failures: ' + $script:fails)
exit $script:fails
