# Test-FreshclamMessage.ps1 - the freshclam failure classifier of ianitor-virusscan.ps1: HTTP 403 and 429 are told
# apart from "no network" by freshclam's own text. Only the two functions are pulled out of the script (AST); no
# window is created. Exit code = number of failures. ASCII only.
$ErrorActionPreference = 'Stop'
$src = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'owntools\ianitor-virusscan.ps1'
$tokens = $null; $errs = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($src, [ref]$tokens, [ref]$errs)
$fns = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -like 'Get-VsFresh*' }, $true)
foreach ($f in $fns) { . ([scriptblock]::Create($f.Extent.Text)) }
$fail = 0
function Test-It([string]$Name, [bool]$Ok) { if (-not $Ok) { $script:fail++ }; ('{0}  {1}' -f $(if ($Ok) { 'OK  ' } else { 'FAIL' }), $Name) }

Test-It 'all three functions found' ($fns.Count -eq 3)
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
# 2457: only the lines this run wrote are read from the log
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('ianitor-fresh-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
[void](New-Item -ItemType Directory -Path $tmp)
try {
    $lg = Join-Path $tmp 'ianitor-freshclam.txt'
    [System.IO.File]::WriteAllText($lg, "old run: received error code 403 Forbidden`r`n")
    $pos = (Get-Item -LiteralPath $lg).Length
    [System.IO.File]::AppendAllText($lg, "this run: Can't connect to host (timed out)`r`n")
    $since = Get-VsFreshLogSince $lg ([long]$pos)
    Test-It 'the log read starts after the old run' ($since -match 'this run' -and $since -notmatch '403')
    Test-It 'an old 403 is not blamed on this run' ((Get-VsFreshFailure $since) -eq 'other')
    Test-It 'a log shorter than the saved position is read whole' ((Get-VsFreshLogSince $lg 100000) -match 'old run')
    Test-It 'no log file reads as empty' ((Get-VsFreshLogSince (Join-Path $tmp 'none.txt') 0) -eq '')
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
exit $fail
