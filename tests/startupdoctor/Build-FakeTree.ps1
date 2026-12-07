<#
  Build-FakeTree.ps1 - TEST ONLY: builds a fake OFFLINE Windows for the Startup doctor under <Root>\fake\ (hive
  files written by New-TestHive.ps1, copies of a few real
  program files, a made-up unsigned program), and the same registry keys under HKCU\Software\IanitorStartupDoctorTest
  so Turn off / Undo can be tried without reg load. Nothing of this PC's own hives is loaded or changed; the Default
  profile's NTUSER.DAT is COPIED (read only) as a real Windows-written hive.
  -Root: the work folder (default: a new folder in the user's temp folder, never inside the repo). The last line of
  output is the fake tree's path.
  Usage: & 'tests\startupdoctor\Build-FakeTree.ps1' -Root <temp folder>
#>
param([string]$Root)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\New-TestHive.ps1"
if (-not $Root) { $Root = Join-Path ([IO.Path]::GetTempPath()) ('IanitorSdTest-' + [guid]::NewGuid().ToString('N').Substring(0, 8)) }
New-Item -ItemType Directory -Force -Path $Root | Out-Null
$T = Join-Path $Root 'fake'
$RegBase = 'Software\IanitorStartupDoctorTest'
if (Test-Path -LiteralPath $T) { Remove-Item -LiteralPath $T -Recurse -Force }
try { [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($RegBase, $false) } catch { }

function New-Dir([string]$Rel) { $p = Join-Path $T $Rel; New-Item -ItemType Directory -Force -Path $p | Out-Null; return $p }
function Copy-In([string]$From, [string]$Rel) { $d = Join-Path $T $Rel; New-Item -ItemType Directory -Force -Path (Split-Path -Parent $d) | Out-Null; Copy-Item -LiteralPath $From -Destination $d -Force }

# an unsigned program of our own (a real PE file, does nothing). Built as a library: PowerShell 7 cannot write a
# ConsoleApplication, and the Startup doctor only asks whether a file is signed, never whether it is an exe or a dll.
$bin = Join-Path $Root 'bin'; New-Item -ItemType Directory -Force -Path $bin | Out-Null
$unsigned = Join-Path $bin 'unsigned.exe'
if (-not (Test-Path -LiteralPath $unsigned)) {
    Add-Type -TypeDefinition 'public static class P { public static void Main() { } }' -OutputAssembly $unsigned -OutputType Library
}

# --- files ---
foreach ($n in 'notepad.exe', 'cmd.exe', 'defrag.exe', 'dnsrslvr.dll', 'userinit.exe', 'rundll32.exe') { Copy-In "C:\Windows\System32\$n" "Windows\System32\$n" }
Copy-In 'C:\Windows\explorer.exe' 'Windows\explorer.exe'
Copy-In 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe' 'Windows\System32\WindowsPowerShell\v1.0\powershell.exe'
Copy-In 'C:\Program Files\Everything\Everything.exe' 'Program Files\voidtools\Everything.exe'
Copy-In $unsigned 'Users\alice\AppData\Roaming\x7kqzvtw\svchost.exe'             # core name in the wrong place, random folder
Copy-In $unsigned 'Users\alice\AppData\Local\Temp\upd.exe'                     # service from Temp
Copy-In $unsigned 'ProgramData\svc\helper.exe'                                 # added to Winlogon Shell
Copy-In $unsigned 'ProgramData\inj.dll'                                        # AppInit DLL
Copy-In $unsigned 'Windows\System32\drivers\fakedrv.sys'                       # unsigned driver
Copy-In $unsigned 'Users\alice\AppData\Local\Programs\PhotoTool\phototool.exe' # an ordinary unsigned app in AppData
New-Dir 'Windows\System32\config' | Out-Null
New-Dir 'Windows\System32\drivers\etc' | Out-Null
@('# Copyright (c) Microsoft Corp.', '#', '# localhost name resolution is handled within DNS itself.', '93.184.215.14  www.examplebank.test', '0.0.0.0  ads.blocked.test') |
    Out-File -LiteralPath (Join-Path $T 'Windows\System32\drivers\etc\hosts') -Encoding ascii

# startup folders: a script shortcut for alice, a plain .exe copy for all users
$su = New-Dir 'Users\alice\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup'
'WScript.Echo "hi"' | Out-File -LiteralPath (Join-Path $T 'Users\alice\AppData\Local\Temp\run.vbs') -Encoding ascii
$ws = New-Object -ComObject WScript.Shell
$lnk = $ws.CreateShortcut((Join-Path $su 'Windows Update.lnk'))
$lnk.TargetPath = 'C:\Windows\System32\wscript.exe'; $lnk.Arguments = '"C:\Users\alice\AppData\Local\Temp\run.vbs" //B'; $lnk.Save()
$lnk = $ws.CreateShortcut((Join-Path $su 'Everything.lnk'))
$lnk.TargetPath = 'C:\Program Files\voidtools\Everything.exe'; $lnk.Arguments = '-startup'; $lnk.Save()
'[.ShellClassInfo]' | Out-File -LiteralPath (Join-Path $su 'desktop.ini') -Encoding ascii
$cs = New-Dir 'ProgramData\Microsoft\Windows\Start Menu\Programs\StartUp'
Copy-Item -LiteralPath $unsigned -Destination (Join-Path $cs 'report.pdf.exe')

# scheduled tasks (UTF-16 XML, as Windows writes them)
$tdir = New-Dir 'Windows\System32\Tasks'
$enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes('Start-Sleep 1; Write-Output test-only'))
$taskXml = @'
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo><Author>SYSTEM</Author><URI>\{NAME}</URI></RegistrationInfo>
  <Triggers>{TRIG}</Triggers>
  <Settings><Enabled>{EN}</Enabled><Hidden>{HID}</Hidden></Settings>
  <Actions Context="Author"><Exec><Command>{CMD}</Command><Arguments>{ARGS}</Arguments></Exec></Actions>
</Task>
'@
function New-Task([string]$Rel, [string]$Cmd, [string]$TaskArgs, [string]$Trig, [string]$Hid = 'false', [string]$En = 'true') {
    $x = $taskXml.Replace('{NAME}', $Rel).Replace('{CMD}', $Cmd).Replace('{ARGS}', [Security.SecurityElement]::Escape($TaskArgs)).Replace('{TRIG}', $Trig).Replace('{HID}', $Hid).Replace('{EN}', $En)
    $p = Join-Path $tdir $Rel; New-Item -ItemType Directory -Force -Path (Split-Path -Parent $p) | Out-Null
    [IO.File]::WriteAllText($p, $x, [Text.Encoding]::Unicode)
}
New-Task 'OneSyncUpdater' 'powershell.exe' ('-w hidden -enc ' + $enc) '<LogonTrigger><Enabled>true</Enabled><Repetition><Interval>PT5M</Interval></Repetition></LogonTrigger>' 'true'
New-Task 'Microsoft\Windows\Defrag\ScheduledDefrag' '%windir%\system32\defrag.exe' '-c -h -o -$' '<TimeTrigger><StartBoundary>2026-01-01T01:00:00</StartBoundary></TimeTrigger>'
New-Task 'OldBackup' 'C:\Program Files\OldBackup\backup.exe' '' '<BootTrigger><Enabled>true</Enabled></BootTrigger>' 'false' 'false'

# browsers: Chrome profile of alice (a hijacked search engine, one store extension, one side-loaded one)
$cp = New-Dir 'Users\alice\AppData\Local\Google\Chrome\User Data\Default'
$e1 = New-Dir 'Users\alice\AppData\Local\Google\Chrome\User Data\Default\Extensions\aapocclcgogkmnckokdopfmhonfmgoek\1.2_0'
'{"name":"Slides","version":"1.2","manifest_version":3,"update_url":"https://clients2.google.com/service/update2/crx","permissions":["storage"]}' | Out-File -LiteralPath (Join-Path $e1 'manifest.json') -Encoding ascii
$e2 = New-Dir 'Users\alice\AppData\Local\Google\Chrome\User Data\Default\Extensions\abcdefghijklmnopabcdefghijklmnop\3.0_0'
'{"name":"__MSG_appName__","default_locale":"en","version":"3.0","manifest_version":3,"update_url":"https://updates.shopping-helper.test/crx","permissions":["proxy","tabs"],"host_permissions":["<all_urls>"]}' | Out-File -LiteralPath (Join-Path $e2 'manifest.json') -Encoding ascii
New-Dir 'Users\alice\AppData\Local\Google\Chrome\User Data\Default\Extensions\abcdefghijklmnopabcdefghijklmnop\3.0_0\_locales\en' | Out-Null
'{"appName":{"message":"Shopping Helper Deals"}}' | Out-File -LiteralPath (Join-Path $e2 '_locales\en\messages.json') -Encoding ascii
@'
{"homepage":"http://www.start-page-deals.test/","homepage_is_newtabpage":false,
 "session":{"restore_on_startup":4,"startup_urls":["http://www.start-page-deals.test/","https://www.google.com/"]},
 "default_search_provider_data":{"template_url_data":{"short_name":"Search Deals","keyword":"deals","url":"http://search.deals-finder.test/?q={searchTerms}"}},
 "extensions":{"settings":{"aapocclcgogkmnckokdopfmhonfmgoek":{"location":1,"from_webstore":true},"abcdefghijklmnopabcdefghijklmnop":{"location":1,"from_webstore":false},"mhjfbmdgcfjbbpaeojofohoefgiehjai":{"location":5}}}}
'@ | Out-File -LiteralPath (Join-Path $cp 'Preferences') -Encoding ascii
# Firefox profile of alice: one add-on installed from a file
$fp = New-Dir 'Users\alice\AppData\Roaming\Mozilla\Firefox\Profiles\k3j2h1.default-release'
New-Dir 'Users\alice\AppData\Roaming\Mozilla\Firefox\Profiles\k3j2h1.default-release\extensions' | Out-Null
'not a real xpi' | Out-File -LiteralPath (Join-Path $fp 'extensions\coupons@deals.test.xpi') -Encoding ascii
$xpi = 'C:\\Users\\alice\\AppData\\Roaming\\Mozilla\\Firefox\\Profiles\\k3j2h1.default-release\\extensions\\coupons@deals.test.xpi'
$now = [long]([DateTime]::UtcNow - [DateTime]'1970-01-01').TotalMilliseconds
('{"schemaVersion":36,"addons":[' +
 '{"id":"coupons@deals.test","type":"extension","location":"app-profile","active":true,"path":"' + $xpi + '","sourceURI":"file:///C:/Users/alice/Downloads/setup_tmp/coupons.xpi","installDate":' + $now + ',"defaultLocale":{"name":"Coupon Finder"},"userPermissions":{"origins":["<all_urls>"]}},' +
 '{"id":"uBlock0@raymondhill.net","type":"extension","location":"app-profile","active":true,"path":"C:\\Users\\alice\\AppData\\Roaming\\Mozilla\\Firefox\\Profiles\\k3j2h1.default-release\\extensions\\uBlock0@raymondhill.net.xpi","sourceURI":"https://addons.mozilla.org/firefox/downloads/file/1/ublock.xpi","installDate":1700000000000,"defaultLocale":{"name":"uBlock Origin"},"userPermissions":{"origins":["<all_urls>"]}},' +
 '{"id":"formautofill@mozilla.org","type":"extension","location":"app-builtin","active":true}]}') | Out-File -LiteralPath (Join-Path $fp 'extensions.json') -Encoding ascii
'not a real xpi' | Out-File -LiteralPath (Join-Path $fp 'extensions\uBlock0@raymondhill.net.xpi') -Encoding ascii
@('user_pref("browser.startup.homepage", "https://www.duckduckgo.com/");', 'user_pref("network.proxy.type", 1);', 'user_pref("network.proxy.http", "127.0.0.1");', 'user_pref("network.proxy.http_port", 8877);') |
    Out-File -LiteralPath (Join-Path $fp 'prefs.js') -Encoding ascii

# --- hives ---
$guid1 = '{5B3A0C41-9D2E-4F7A-8C11-0A1B2C3D4E5F}'; $guid2 = '{11111111-2222-3333-4444-555555555555}'; $guid3 = '{AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE}'
$software = @(
    @{ K = 'Microsoft\Windows\CurrentVersion'; V = [ordered]@{ ProgramFilesDir = @('SZ', 'C:\Program Files') } }
    @{ K = 'Microsoft\Windows\CurrentVersion\Run'; V = [ordered]@{
        SecurityHealth = @('EXPAND', '%windir%\system32\SecurityHealthSystray.exe')
        Everything = @('SZ', '"C:\Program Files\voidtools\Everything.exe" -startup') } }
    @{ K = 'Microsoft\Windows\CurrentVersion\RunOnce'; V = [ordered]@{ Cleanup = @('SZ', 'rundll32.exe C:\ProgramData\inj.dll,Start') } }
    @{ K = 'Wow6432Node\Microsoft\Windows\CurrentVersion\Run'; V = [ordered]@{ OldTool = @('SZ', 'C:\Program Files (x86)\OldTool\oldtool.exe /tray') } }
    @{ K = 'Microsoft\Windows NT\CurrentVersion\Winlogon'; V = [ordered]@{ Shell = @('SZ', 'explorer.exe, C:\ProgramData\svc\helper.exe'); Userinit = @('SZ', 'C:\Windows\system32\userinit.exe,') } }
    @{ K = 'Microsoft\Windows NT\CurrentVersion\Image File Execution Options\sethc.exe'; V = [ordered]@{ Debugger = @('SZ', 'C:\Windows\System32\cmd.exe') } }
    @{ K = 'Microsoft\Windows NT\CurrentVersion\Image File Execution Options\notepad.exe'; V = [ordered]@{ UseFilter = @('DWORD', 0) } }
    @{ K = 'Microsoft\Windows NT\CurrentVersion\Windows'; V = [ordered]@{ AppInit_DLLs = @('SZ', 'C:\ProgramData\inj.dll'); LoadAppInit_DLLs = @('DWORD', 1) } }
    @{ K = 'Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'; V = [ordered]@{ 'Common Startup' = @('EXPAND', '%ProgramData%\Microsoft\Windows\Start Menu\Programs\StartUp') } }
    @{ K = 'Policies\Google\Chrome'; V = [ordered]@{ HomepageLocation = @('SZ', 'http://www.start-page-deals.test/') } }
    @{ K = 'Policies\Google\Chrome\ExtensionInstallForcelist'; V = [ordered]@{ '1' = @('SZ', 'abcdefghijklmnopabcdefghijklmnop;https://updates.shopping-helper.test/crx') } }
    @{ K = 'Microsoft\Windows NT\CurrentVersion\Schedule\TaskCache\Tree\OneSyncUpdater'; V = [ordered]@{ Id = @('SZ', $guid1); Index = @('DWORD', 3); SD = @('BINARY', [byte[]](1, 0, 4, 128)) } }
    @{ K = ('Microsoft\Windows NT\CurrentVersion\Schedule\TaskCache\Tasks\' + $guid1); V = [ordered]@{ Path = @('SZ', '\OneSyncUpdater'); Actions = @('BINARY', [byte[]](3, 0, 1, 2, 3, 4, 5, 6)) } }
    @{ K = ('Microsoft\Windows NT\CurrentVersion\Schedule\TaskCache\Logon\' + $guid1) }
    @{ K = 'Microsoft\Windows NT\CurrentVersion\Schedule\TaskCache\Tree\Microsoft\Windows\Defrag\ScheduledDefrag'; V = [ordered]@{ Id = @('SZ', $guid2) } }
    @{ K = ('Microsoft\Windows NT\CurrentVersion\Schedule\TaskCache\Tasks\' + $guid2); V = [ordered]@{ Path = @('SZ', '\Microsoft\Windows\Defrag\ScheduledDefrag') } }
    @{ K = ('Microsoft\Windows NT\CurrentVersion\Schedule\TaskCache\Tasks\' + $guid3); V = [ordered]@{ Path = @('SZ', '\GhostTask') } }
)
$system = @(
    @{ K = 'Select'; V = [ordered]@{ Current = @('DWORD', 1); Default = @('DWORD', 1) } }
    @{ K = 'ControlSet001\Services\Dnscache'; V = [ordered]@{ Start = @('DWORD', 2); Type = @('DWORD', 0x20); DisplayName = @('SZ', '@%SystemRoot%\System32\dnsapi.dll,-101'); ImagePath = @('EXPAND', '%SystemRoot%\system32\svchost.exe -k NetworkService -p') } }
    @{ K = 'ControlSet001\Services\Dnscache\Parameters'; V = [ordered]@{ ServiceDll = @('EXPAND', '%SystemRoot%\System32\dnsrslvr.dll') } }
    @{ K = 'ControlSet001\Services\EverythingSvc'; V = [ordered]@{ Start = @('DWORD', 2); Type = @('DWORD', 0x10); DisplayName = @('SZ', 'Everything'); ImagePath = @('SZ', '"C:\Program Files\voidtools\Everything.exe" -svc') } }
    @{ K = 'ControlSet001\Services\UpdSvc'; V = [ordered]@{ Start = @('DWORD', 2); Type = @('DWORD', 0x10); DisplayName = @('SZ', 'Update Service'); ImagePath = @('SZ', 'C:\Users\alice\AppData\Local\Temp\upd.exe') } }
    @{ K = 'ControlSet001\Services\fakedrv'; V = [ordered]@{ Start = @('DWORD', 1); Type = @('DWORD', 1); ImagePath = @('EXPAND', 'System32\drivers\fakedrv.sys') } }
    @{ K = 'ControlSet001\Services\OffSvc'; V = [ordered]@{ Start = @('DWORD', 4); Type = @('DWORD', 0x10); ImagePath = @('SZ', 'C:\x.exe') } }
)
$alice = @(
    @{ K = 'Software\Microsoft\Windows\CurrentVersion\Run'; V = [ordered]@{
        WindowsHost = @('SZ', 'C:\Users\alice\AppData\Roaming\x7kqzvtw\svchost.exe')
        PhotoTool = @('SZ', 'C:\Users\alice\AppData\Local\Programs\PhotoTool\phototool.exe --tray') } }
    @{ K = 'Software\Microsoft\Windows\CurrentVersion\RunOnce'; V = [ordered]@{ Setup = @('SZ', ('powershell.exe -w hidden -enc ' + $enc)) } }
    @{ K = 'Software\Microsoft\Windows\CurrentVersion\Internet Settings'; V = [ordered]@{ ProxyEnable = @('DWORD', 1); ProxyServer = @('SZ', '127.0.0.1:8877') } }
    @{ K = 'Software\Microsoft\Windows NT\CurrentVersion\Winlogon'; V = [ordered]@{ Shell = @('SZ', 'C:\ProgramData\svc\helper.exe') } }
    @{ K = 'Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'; V = [ordered]@{ Startup = @('EXPAND', '%USERPROFILE%\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup') } }
)
Write-TestHive -Path (Join-Path $T 'Windows\System32\config\SOFTWARE') -Spec $software -FileName 'SOFTWARE'
Write-TestHive -Path (Join-Path $T 'Windows\System32\config\SYSTEM') -Spec $system -FileName 'SYSTEM'
Write-TestHive -Path (Join-Path $T 'Users\alice\NTUSER.DAT') -Spec $alice -FileName 'NTUSER.DAT'
New-Dir 'Users\Default' | Out-Null
Copy-Item -LiteralPath 'C:\Users\Default\NTUSER.DAT' -Destination (Join-Path $T 'Users\Default\NTUSER.DAT')   # a copy, read only
Write-TestRegMirror -Base ($RegBase + '\Windows_System32_config_SOFTWARE') -Spec $software
Write-TestRegMirror -Base ($RegBase + '\Windows_System32_config_SYSTEM') -Spec $system
Write-TestRegMirror -Base ($RegBase + '\Users_alice_NTUSER.DAT') -Spec $alice
# dates: everything installed long ago, except the planted newcomers (3 days old)
$old = Get-Date '2025-03-01 10:00'; $new = (Get-Date).AddDays(-3)
foreach ($i in @(Get-ChildItem -LiteralPath $T -Recurse -Force) + @(Get-Item -LiteralPath $T)) { try { $i.CreationTime = $old; $i.LastWriteTime = $old } catch { } }
foreach ($rel in 'Users\alice\AppData\Roaming\x7kqzvtw', 'Users\alice\AppData\Roaming\x7kqzvtw\svchost.exe', 'Users\alice\AppData\Local\Temp\upd.exe',
                 'ProgramData\Microsoft\Windows\Start Menu\Programs\StartUp\report.pdf.exe',
                 'Users\alice\AppData\Local\Google\Chrome\User Data\Default\Extensions\abcdefghijklmnopabcdefghijklmnop') {
    $i = Get-Item -LiteralPath (Join-Path $T $rel) -Force; $i.CreationTime = $new; $i.LastWriteTime = $new
}
$T
