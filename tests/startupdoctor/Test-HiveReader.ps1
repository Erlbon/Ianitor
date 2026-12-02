<#
  Test-HiveReader.ps1 - TEST ONLY: the hive reader against (1) a written hive with an ri subkey list (60 subkeys in lh
  leaves of 7), big values (db, 50 000 bytes) and every value type, read back and compared; (2) a COPY of this PC's
  Default-profile NTUSER.DAT (a real Windows-written hive, never loaded), walked completely. Exit 1 on failure.
  Usage: & 'tests\startupdoctor\Test-HiveReader.ps1'
#>
$ErrorActionPreference = 'Stop'
$d = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'owntools'   # the repo's owntools
. "$d\IanitorHive.ps1"; . "$PSScriptRoot\New-TestHive.ps1"
$work = Join-Path ([IO.Path]::GetTempPath()) ('IanitorSdHive-' + [guid]::NewGuid().ToString('N').Substring(0, 8)); New-Item -ItemType Directory -Force -Path $work | Out-Null
$fail = 0
function Check([bool]$Ok, [string]$What) { if ($Ok) { '  ok   ' + $What } else { '  FAIL ' + $What; $script:fail++ } }

$big = New-Object byte[] 50000; (New-Object Random 7).NextBytes($big)
$longText = ('x' * 9000) + 'END'                       # 18 kB as UTF-16: big data too
$spec = @(@{ K = 'Types'; V = [ordered]@{ s = @('SZ', 'hello'); e = @('EXPAND', '%SystemRoot%\x.exe'); dw = @('DWORD', 4000000000); qw = @('QWORD', 1234567890123)
                                          bin = @('BINARY', [byte[]](1, 2, 3)); multi = @('MULTI', @('one', 'two')); big = @('BINARY', $big); long = @('SZ', $longText); '' = @('SZ', 'default') } })
$names = @(); for ($i = 0; $i -lt 60; $i++) { $n = ('Sub{0:D3}' -f $i); $names += $n; $spec += @{ K = ('Many\' + $n); V = [ordered]@{ Id = @('DWORD', $i) } } }
$p = Join-Path $work 'reader-test.hiv'
Write-TestHive -Path $p -Spec $spec -RiAbove 7
$h = Open-IhHive $p
'written hive:'
Check (-not $h.Dirty) 'clean'
$k = Get-IhKey $h 'Types'
Check ((Get-IhValue $h $k 's') -eq 'hello') 'REG_SZ'
Check ((Get-IhValue $h $k 'e') -eq '%SystemRoot%\x.exe') 'REG_EXPAND_SZ kept unexpanded'
Check ((Get-IhValue $h $k 'dw') -eq 4000000000) 'REG_DWORD above 2^31'
Check ((Get-IhValue $h $k 'qw') -eq 1234567890123) 'REG_QWORD'
Check (((Get-IhValue $h $k 'bin') -join ',') -eq '1,2,3') 'REG_BINARY'
Check (((Get-IhValue $h $k 'multi') -join '|') -eq 'one|two') 'REG_MULTI_SZ'
$bb = Get-IhValue $h $k 'big'
Check ($bb.Length -eq 50000 -and [Convert]::ToBase64String($bb) -eq [Convert]::ToBase64String($big)) 'big binary value (db, 4 segments)'
Check ((Get-IhValue $h $k 'long') -eq $longText) 'big string value (db)'
Check ((Get-IhValue $h $k '') -eq 'default') '(Default) value'
$m = Get-IhKey $h 'Many'
$subs = Get-IhSubkeys $h $m
Check ($subs.Count -eq 60) ('ri list: ' + $subs.Count + ' subkeys')
Check ((($subs | ForEach-Object { $_.Name }) -join ',') -eq ($names -join ',')) 'ri list: names in order'
Check ((Get-IhValue $h (Get-IhKey $h 'Many\Sub047') 'Id') -eq 47) 'ri list: lookup of a key in a later leaf'
Check ($null -eq (Get-IhKey $h 'Many\Nope')) 'missing key -> null'

'real hive (copy of C:\Users\Default\NTUSER.DAT):'
$cp = Join-Path $work 'Default-NTUSER.DAT'
Copy-Item -LiteralPath 'C:\Users\Default\NTUSER.DAT' -Destination $cp -Force
$h = Open-IhHive $cp
$keys = 0; $vals = 0; $st = New-Object System.Collections.Stack; $st.Push($h.Root)
while ($st.Count) { $x = $st.Pop(); $keys++; $vals += (Get-IhValues $h $x).Count; foreach ($s in (Get-IhSubkeys $h $x)) { $st.Push($s.Off) } }
Check ($keys -gt 100 -and $vals -gt 100) ('walked ' + $keys + ' keys and ' + $vals + ' values')
Check ([bool](Get-IhKey $h 'Software\Microsoft\Windows\CurrentVersion\Run')) 'found Software\...\Run'
Remove-Item -LiteralPath $work -Recurse -Force
if ($fail) { "FAILED: $fail"; exit 1 } else { 'ALL PASSED' }
