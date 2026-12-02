# Test-QuarantineFolder.ps1 - folder quarantine (a fake browser extension with its own manifest.json), Undo,
# then quarantine again + delete for good. On a COPY of fake-target in a temp folder (296). Exit code = failures.
# Fake tree only; ASCII only.
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'owntools\IanitorQuarantine.ps1')
$tmpBase = Join-Path ([IO.Path]::GetTempPath()) ('ianitor-qftest-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $tmpBase | Out-Null
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'fake-target') -Destination (Join-Path $tmpBase 'target') -Recurse
$root = (Join-Path $tmpBase 'target') + [IO.Path]::DirectorySeparatorChar
Remove-Item -LiteralPath (Join-Path $root 'IanitorQuarantine') -Recurse -Force -ErrorAction SilentlyContinue
$ext = Join-Path $root 'Users\Oyvind\AppData\Local\Google\Chrome\User Data\Default\Extensions\abcdefghijklmnop'
New-Item -ItemType Directory -Force (Join-Path $ext '1.0_0\js') | Out-Null
'{ "name": "Test toolbar", "version": "1.0" }' | Out-File -LiteralPath (Join-Path $ext '1.0_0\manifest.json') -Encoding ascii
'// harmless' | Out-File -LiteralPath (Join-Path $ext '1.0_0\js\bg.js') -Encoding ascii
$before = @(Get-ChildItem -LiteralPath $ext -Recurse -File | ForEach-Object { $_.FullName.Substring($ext.Length) + '=' + (Get-FileHash $_.FullName).Hash }) -join ';'
$sddl = (Get-Acl -LiteralPath $ext).Sddl
$fail = 0
function Test-It([string]$Name, [bool]$Ok) { if (-not $Ok) { $script:fail++ }; ('{0}  {1}' -f $(if ($Ok) { 'OK  ' } else { 'FAIL' }), $Name) }

$b = New-IqBatch $root
$m = Move-IqToQuarantine -Path $ext -Batch $b -Threat 'PUA.Test.Extension' -Tool 'Startup doctor'
Test-It ('moved: ' + $m.Error) $m.Ok
Test-It 'original folder gone' (-not (Test-Path -LiteralPath $ext))
$items = @(Get-IqItems $root)
Test-It ('exactly one record (manifest.json inside not read): ' + $items.Count) ($items.Count -eq 1)
$q = $items[0]
Test-It ('IsFolder=' + $q.IsFolder + ' Size=' + $q.Size + ' Sha256 empty') ($q.IsFolder -and $q.Size -gt 0 -and -not $q.Sha256)
$r = Restore-IqItem $q
Test-It ('put back: ' + $r.Error) $r.Ok
$after = @(Get-ChildItem -LiteralPath $ext -Recurse -File | ForEach-Object { $_.FullName.Substring($ext.Length) + '=' + (Get-FileHash $_.FullName).Hash }) -join ';'
Test-It 'same files and hashes after Undo' ($after -eq $before)
Test-It 'same permissions after Undo' ((Get-Acl -LiteralPath $ext).Sddl -eq $sddl)
Test-It 'quarantine empty again' (@(Get-IqItems $root).Count -eq 0)
$b2 = New-IqBatch $root
$m2 = Move-IqToQuarantine -Path $ext -Batch $b2 -Threat 'PUA.Test.Extension' -Tool 'Startup doctor'
$d = Remove-IqItem (@(Get-IqItems $root))[0]
Test-It ('delete for good: ' + $d.Error) ($m2.Ok -and $d.Ok -and -not (Test-Path -LiteralPath $b2))
Remove-Item -LiteralPath $tmpBase -Recurse -Force -ErrorAction SilentlyContinue
'FAILURES: ' + $fail
exit $fail
