# Test-FreshclamMessage.ps1 - the freshclam failure classifier of ianitor-virusscan.ps1: HTTP 403 and 429 are told
# apart from "no network" by freshclam's own text. Only the two functions are pulled out of the script (AST); no
# window is created. Exit code = number of failures. ASCII only.
$ErrorActionPreference = 'Stop'
$src = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'owntools\ianitor-virusscan.ps1'
$tokens = $null; $errs = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($src, [ref]$tokens, [ref]$errs)
$fns = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -like 'Get-VsFreshFailure*' }, $true)
foreach ($f in $fns) { . ([scriptblock]::Create($f.Extent.Text)) }
$fail = 0
function Test-It([string]$Name, [bool]$Ok) { if (-not $Ok) { $script:fail++ }; ('{0}  {1}' -f $(if ($Ok) { 'OK  ' } else { 'FAIL' }), $Name) }

Test-It 'both functions found' ($fns.Count -eq 2)
$t403 = "ERROR: Update failed. FreshClam received error code 403 from the server. Forbidden"
$t429 = "WARNING: FreshClam received error code 429 (Too Many Requests); retry-after 86400. Cool-down."
$tnet = "ERROR: Can't download daily.cvd from database.clamav.net. Can't connect to host (timed out)"
Test-It '403 -> blocked' ((Get-VsFreshFailure $t403) -eq 'blocked')
Test-It '429 -> ratelimit' ((Get-VsFreshFailure $t429) -eq 'ratelimit')
Test-It 'no network -> other' ((Get-VsFreshFailure $tnet) -eq 'other')
Test-It 'empty -> other' ((Get-VsFreshFailure '') -eq 'other')
Test-It 'a port or size number is not a code' ((Get-VsFreshFailure 'Downloaded 14030 bytes from 10.0.0.4033') -eq 'other')
$mb = Get-VsFreshFailureMessage 'blocked'; $mr = Get-VsFreshFailureMessage 'ratelimit'; $mo = Get-VsFreshFailureMessage 'other'
Test-It '403 message names the refusal and advice' ($mb -match '403' -and $mb -match 'refused' -and $mb -match 'longer' -and $mb -match 'another network')
Test-It '429 message names the cooldown and advice' ($mr -match '429' -and $mr -match 'cooldown' -and $mr -match 'longer' -and $mr -match 'another network')
Test-It 'other keeps the network message' ($mo -match 'Check the network')
Test-It 'messages are ASCII' (-not ($mb + $mr + $mo -match '[^\x00-\x7F]'))
exit $fail
