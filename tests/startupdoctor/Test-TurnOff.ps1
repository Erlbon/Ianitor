<#
  Test-TurnOff.ps1 - TEST ONLY: Turn off and Undo for every kind of entry, against the fake tree and its HKCU mirror
  (HKCU\Software\IanitorStartupDoctorTest). Checks that each change happened and that Undo brings back exactly what
  was there (values compared before / after). Exit code 1 on any failure.
  Usage: & 'tests\startupdoctor\Test-TurnOff.ps1'
#>
$ErrorActionPreference = 'Stop'
$d = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'owntools'   # the repo's owntools
$Work = Join-Path ([IO.Path]::GetTempPath()) ('IanitorSdTest-' + [guid]::NewGuid().ToString('N').Substring(0, 8))   # never inside the repo
& "$PSScriptRoot\Build-FakeTree.ps1" -Root $Work | Out-Null
. "$d\IanitorHive.ps1"; . "$d\IanitorQuarantine.ps1"; . "$d\IanitorStartupScan.ps1"
$T = Join-Path $Work 'fake'
$RegBase = 'Software\IanitorStartupDoctorTest'
$ctx = New-SdContext $T $RegBase
$list = Invoke-SdScan $ctx $null
$fail = 0

function Get-Snap {
    # every value under the test mirror, as "key|name|kind|data" lines, plus every file path in the fake tree
    $out = New-Object System.Collections.Generic.List[string]
    $walk = $null
    $walk = { param($k, $p)
        foreach ($n in $k.GetValueNames()) { $v = $k.GetValue($n, $null, 'DoNotExpandEnvironmentNames'); if ($v -is [array]) { $v = ($v -join ',') }; $out.Add($p + '|' + $n + '|' + $k.GetValueKind($n) + '|' + $v) }
        foreach ($s in $k.GetSubKeyNames()) { $sk = $k.OpenSubKey($s); & $walk $sk ($p + '\' + $s); $sk.Close() } }
    $rk = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($RegBase); & $walk $rk ''; $rk.Close()
    foreach ($f in @(Get-ChildItem -LiteralPath $T -Recurse -Force -File | Where-Object { $_.FullName -notlike '*\IanitorQuarantine\*' })) { $out.Add('FILE ' + $f.FullName.Substring($T.Length)) }
    return , $out.ToArray()
}

function Test-Reg([string]$Hive, [string]$Key, [string]$Value) {
    $k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($RegBase + '\' + $Hive + '\' + $Key)
    if (-not $k) { return $null }
    try { if ($Value) { return $k.GetValue($Value, $null, 'DoNotExpandEnvironmentNames') } else { return 'KEY' } } finally { $k.Close() }
}

function Check([bool]$Ok, [string]$What) { if ($Ok) { '  ok   ' + $What } else { '  FAIL ' + $What; $script:fail++ } }

$before = Get-Snap
$cases = @(
    @{ Name = 'WindowsHost'; Kind = 'regvalue'; Test = { $null -eq (Test-Reg 'Users_alice_NTUSER.DAT' 'Software\Microsoft\Windows\CurrentVersion\Run' 'WindowsHost') } }
    @{ Name = 'Shell'; Where = 'all users'; Kind = 'setvalues'; Test = { (Test-Reg 'Windows_System32_config_SOFTWARE' 'Microsoft\Windows NT\CurrentVersion\Winlogon' 'Shell') -eq 'explorer.exe' } }
    @{ Name = 'Update Service (UpdSvc)'; Kind = 'service'; Test = { (Test-Reg 'Windows_System32_config_SYSTEM' 'ControlSet001\Services\UpdSvc' 'Start') -eq 4 } }
    @{ Name = 'OneSyncUpdater'; Kind = 'task'; Test = { -not (Test-Path (Join-Path $T 'Windows\System32\Tasks\OneSyncUpdater')) -and -not (Test-Reg 'Windows_System32_config_SOFTWARE' 'Microsoft\Windows NT\CurrentVersion\Schedule\TaskCache\Tree\OneSyncUpdater' '') -and -not (Test-Reg 'Windows_System32_config_SOFTWARE' 'Microsoft\Windows NT\CurrentVersion\Schedule\TaskCache\Tasks\{5B3A0C41-9D2E-4F7A-8C11-0A1B2C3D4E5F}' '') -and -not (Test-Reg 'Windows_System32_config_SOFTWARE' 'Microsoft\Windows NT\CurrentVersion\Schedule\TaskCache\Logon\{5B3A0C41-9D2E-4F7A-8C11-0A1B2C3D4E5F}' '') } }
    @{ Name = 'report.pdf.exe'; Kind = 'file'; Test = { -not (Test-Path (Join-Path $T 'ProgramData\Microsoft\Windows\Start Menu\Programs\StartUp\report.pdf.exe')) } }
    @{ Name = 'Shopping Helper Deals'; Kind = 'folder'; Test = { -not (Test-Path (Join-Path $T 'Users\alice\AppData\Local\Google\Chrome\User Data\Default\Extensions\abcdefghijklmnopabcdefghijklmnop')) } }
    @{ Name = 'Coupon Finder'; Kind = 'file'; Test = { -not (Test-Path (Join-Path $T 'Users\alice\AppData\Roaming\Mozilla\Firefox\Profiles\k3j2h1.default-release\extensions\coupons@deals.test.xpi')) } }
    @{ Name = 'Proxy server'; Kind = 'setvalues'; Test = { (Test-Reg 'Users_alice_NTUSER.DAT' 'Software\Microsoft\Windows\CurrentVersion\Internet Settings' 'ProxyEnable') -eq 0 } }
    @{ Name = 'Forced extension abcdefghijklmnopabcdefghijklmnop'; Kind = 'regvalue'; Test = { $null -eq (Test-Reg 'Windows_System32_config_SOFTWARE' 'Policies\Google\Chrome\ExtensionInstallForcelist' '1') } }
    @{ Name = 'AppInit_DLLs'; Kind = 'setvalues'; Test = { (Test-Reg 'Windows_System32_config_SOFTWARE' 'Microsoft\Windows NT\CurrentVersion\Windows' 'AppInit_DLLs') -eq '' -and (Test-Reg 'Windows_System32_config_SOFTWARE' 'Microsoft\Windows NT\CurrentVersion\Windows' 'LoadAppInit_DLLs') -eq 0 } }
    @{ Name = 'sethc.exe'; Kind = 'regvalue'; Test = { $null -eq (Test-Reg 'Windows_System32_config_SOFTWARE' 'Microsoft\Windows NT\CurrentVersion\Image File Execution Options\sethc.exe' 'Debugger') } }
)
'Turn off:'
foreach ($c in $cases) {
    $e = @($list | Where-Object { $_.Name -eq $c.Name -and (-not $c.Where -or $_.Where -like ('*' + $c.Where + '*')) })[0]
    if (-not $e) { Check $false ('entry found: ' + $c.Name); continue }
    Check ($e.Action.Kind -eq $c.Kind) ($c.Name + ': action kind ' + $e.Action.Kind)
    $r = Invoke-SdTurnOff $ctx $e
    Check $r.Ok ($c.Name + ': turned off (' + $r.Text + $r.Error + ')')
    Check (& $c.Test) ($c.Name + ': the change is there')
}
$recs = @(Get-SdUndoItems $T)
Check ($recs.Count -eq $cases.Count) ('undo records: ' + $recs.Count)
$iq = @(Get-IqItems $T)
Check ($iq.Count -eq 4 -and @($iq | Where-Object { $_.Tool -ne 'Startup doctor' }).Count -eq 0) ('quarantine items (task file, startup file, extension folder, xpi): ' + $iq.Count)
$bk = @(Get-ChildItem -LiteralPath (Join-Path $T 'IanitorQuarantine\StartupDoctor\hive-backups') -Directory)
Check ($bk.Count -eq 3) ('hive backups, one per registry file changed: ' + (($bk | ForEach-Object { $_.Name }) -join ', '))
'Undo (newest first):'
foreach ($u in $recs) {
    $r = Invoke-SdUndo $ctx $u
    Check $r.Ok ('undo ' + $u.Title + ' ' + $r.Error)
}
$after = Get-Snap
$diff = @(Compare-Object $before $after)
Check ($diff.Count -eq 0) ('everything is back exactly as before (' + $diff.Count + ' differences)')
foreach ($x in ($diff | Select-Object -First 10)) { '     ' + $x.SideIndicator + ' ' + $x.InputObject }
Check (@(Get-SdUndoItems $T).Count -eq 0) 'no undo records left'
Check (@(Get-IqItems $T).Count -eq 0) 'quarantine empty again'
# a second Undo of a record that is gone, and a Turn off of an entry whose value has gone, must fail cleanly
$e = @($list | Where-Object { $_.Name -eq 'PhotoTool' })[0]
[void](Invoke-SdTurnOff $ctx $e)
$u = @(Get-SdUndoItems $T)[0]
[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($RegBase + '\Users_alice_NTUSER.DAT\Software\Microsoft\Windows\CurrentVersion\Run', $true).SetValue('PhotoTool', 'something new')
$r = Invoke-SdUndo $ctx $u
Check (-not $r.Ok -and $r.Error -match 'exists again') ('Undo refuses to overwrite a value that came back: ' + $r.Error)
$r = Invoke-SdTurnOff $ctx @($list | Where-Object { $_.Name -eq 'OneDrive' })[0]
Check (-not $r.Ok) ('Turn off of a value that is not in the hive copy fails cleanly: ' + $r.Error)
# 257 / 258 / 268: the failure paths (TestFail points act only with -TestRegRoot; no real reg load)
'Failure paths:'
$snapF = Get-Snap
$nRec = @(Get-SdUndoItems $T).Count
$ai = @($list | Where-Object { $_.Name -eq 'AppInit_DLLs' })[0]
$aiKey = 'Microsoft\Windows NT\CurrentVersion\Windows'
$ctx.TestFail = @('op2')
$r = Invoke-SdTurnOff $ctx $ai
Check (-not $r.Ok -and $r.Error -match 'taken back') ('257 step 2 fails: step 1 is taken back (' + $r.Error + ')')
Check ((Test-Reg 'Windows_System32_config_SOFTWARE' $aiKey 'AppInit_DLLs') -eq 'C:\ProgramData\inj.dll') '257 AppInit_DLLs still holds its list'
Check (@(Get-SdUndoItems $T).Count -eq $nRec) '257 no Undo record for a change that was taken back'
$ctx.TestFail = @('op2', 'rollback')
$r = Invoke-SdTurnOff $ctx $ai
Check (-not $r.Ok -and $r.Error -match 'Undo puts it back') ('257 step 2 and the rollback fail: what was done gets a record (' + $r.Error + ')')
$part = @(Get-SdUndoItems $T | Where-Object { $_.Text -like 'PARTLY*' })
Check ($part.Count -eq 1 -and @($part[0].Reg).Count -eq 1) ('257 the record holds the one step done: ' + $part.Count)
Check ((Test-Reg 'Windows_System32_config_SOFTWARE' $aiKey 'AppInit_DLLs') -eq '') '257 (step 1 was done)'
$ctx.TestFail = @()
if ($part.Count) { $r = Invoke-SdUndo $ctx $part[0]; Check $r.Ok ('257 Undo of the partial record: ' + $r.Error) }
Check ((Test-Reg 'Windows_System32_config_SOFTWARE' $aiKey 'AppInit_DLLs') -eq 'C:\ProgramData\inj.dll' -and (Test-Reg 'Windows_System32_config_SOFTWARE' $aiKey 'LoadAppInit_DLLs') -eq 1) '257 the list is back after Undo'
$ctx.TestFail = @('saveundo')
$r = Invoke-SdTurnOff $ctx @($list | Where-Object { $_.Name -eq 'WindowsHost' })[0]
Check (-not $r.Ok -and $r.Error -match 'nothing is changed') ('257 record cannot be written: the change is taken back (' + $r.Error + ')')
Check ($null -ne (Test-Reg 'Users_alice_NTUSER.DAT' 'Software\Microsoft\Windows\CurrentVersion\Run' 'WindowsHost')) '257 the Run value is still there'
$task = @($list | Where-Object { $_.Name -eq 'OneSyncUpdater' })[0]
$taskFile = Join-Path $T 'Windows\System32\Tasks\OneSyncUpdater'
$treeKey = 'Microsoft\Windows NT\CurrentVersion\Schedule\TaskCache\Tree\OneSyncUpdater'
$r = Invoke-SdTurnOff $ctx $task
Check (-not $r.Ok -and (Test-Path -LiteralPath $taskFile) -and (Test-Reg 'Windows_System32_config_SOFTWARE' $treeKey '')) ('257 task: record cannot be written, file and registration are back (' + $r.Error + ')')
Check (@(Get-IqItems $T).Count -eq 0) '257 task: nothing left in the quarantine'
$ctx.TestFail = @()
$r = Invoke-SdTurnOff $ctx $task
Check $r.Ok ('258 task turned off: ' + $r.Error)
$u = @(Get-SdUndoItems $T | Where-Object { $_.Title -like '*OneSyncUpdater' })[0]
[void][Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($RegBase + '\Windows_System32_config_SOFTWARE\' + $treeKey).Close()   # something made it again
$r = Invoke-SdUndo $ctx $u
Check (-not $r.Ok -and $r.Error -match 'exists again') ('258 first Undo fails on the registry: ' + $r.Error)
Check ((Test-Path -LiteralPath $taskFile) -and -not (Test-Reg 'Windows_System32_config_SOFTWARE' 'Microsoft\Windows NT\CurrentVersion\Schedule\TaskCache\Tasks\{5B3A0C41-9D2E-4F7A-8C11-0A1B2C3D4E5F}' '')) '258 the file is back, the registry part done so far is taken out again'
[Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($RegBase + '\Windows_System32_config_SOFTWARE\' + $treeKey)
$r = Invoke-SdUndo $ctx $u
Check $r.Ok ('258 Undo tried again works (file already back): ' + $r.Error)
Check ((Test-Reg 'Windows_System32_config_SOFTWARE' $treeKey 'Id') -eq '{5B3A0C41-9D2E-4F7A-8C11-0A1B2C3D4E5F}') '258 the registration is back'
$ctx.TestFail = @('unload')
$wh = @($list | Where-Object { $_.Name -eq 'WindowsHost' })[0]
$r = Invoke-SdTurnOff $ctx $wh
Check ($r.Ok -and $r.Warn -match 'is still open') ('268 unload fails: done, but the user is told (' + $r.Warn + ')')
$u = @(Get-SdUndoItems $T | Where-Object { $_.Title -like '*WindowsHost' })[0]
$r = Invoke-SdUndo $ctx $u
Check ($r.Ok -and $r.Warn -match 'Restart this rescue system') ('268 the same on Undo (' + $r.Warn + ')')
$ctx.TestFail = @()
$diff = @(Compare-Object $snapF (Get-Snap))
Check ($diff.Count -eq 0) ('failure paths leave everything as before (' + $diff.Count + ' differences)')
foreach ($x in ($diff | Select-Object -First 10)) { '     ' + $x.SideIndicator + ' ' + $x.InputObject }
Check (@(Get-SdUndoItems $T).Count -eq $nRec) 'failure paths leave no extra Undo records'

# a registry file that was not closed cleanly (sequence numbers differ): a warning, and Turn off is refused for it
$sw = Join-Path $T 'Windows\System32\config\SOFTWARE'
$b = [IO.File]::ReadAllBytes($sw); $b[4] = [byte](($b[4] + 1) % 256); [IO.File]::WriteAllBytes($sw, $b)
$ctx2 = New-SdContext $T $RegBase
$list2 = Invoke-SdScan $ctx2 $null
Check (@($ctx2.Notes | Where-Object { $_ -match 'did not close the registry file' }).Count -eq 1) ('dirty hive gives a note: ' + @($ctx2.Notes)[0])
$r = Invoke-SdTurnOff $ctx2 @($list2 | Where-Object { $_.Name -eq 'sethc.exe' })[0]
Check (-not $r.Ok -and $r.Error -match 'did not close the registry file') ('Turn off refused on a dirty hive: ' + $r.Error)
# tidy up: the fake tree (it holds a copy of this PC's Default-profile hive) and the HKCU test key
Remove-Item -LiteralPath $Work -Recurse -Force
[Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($RegBase, $false)
if ($fail) { "FAILED: $fail"; exit 1 } else { 'ALL PASSED' }
