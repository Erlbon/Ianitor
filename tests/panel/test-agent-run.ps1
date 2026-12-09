# test-agent-run.ps1 - host test for 2461: the test agent's "run" (cmd shell) must work with a quoted program path and a
# quoted argument that both contain spaces. cmd strips the first and last quote of a /c line unless /s is used, so the
# agent passes '/d /s /c "<cmd>"'. The function Invoke-AgRun is cut out of pe\panel\ianitor-agent.ps1 and run in this
# process; the child cmd.exe has no window (CreateNoWindow). Works in a new folder under the system temp folder,
# removed at the end. Exit 0 = all passed.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$script:fails = 0
function Check([string]$Name, [bool]$Pass, [string]$Detail = '') {
    if ($Pass) { Write-Host ('ok    ' + $Name) } else { $script:fails++; Write-Host ('FAIL  ' + $Name + '  ' + $Detail) }
}
$agent = Join-Path $repo 'pe\panel\ianitor-agent.ps1'
$tok = $null; $err = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($agent, [ref]$tok, [ref]$err)
Check 'agent parses' ($err.Count -eq 0)
foreach ($n in 'Limit-AgText', 'Invoke-AgRun') {
    $fn = $ast.Find({ param($a) $a -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq $n }, $true)
    Check ('found ' + $n) ($null -ne $fn)
    if ($fn) { . ([scriptblock]::Create($fn.Extent.Text)) }
}
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('ianitor-agent-run-' + [guid]::NewGuid().ToString('N'))
try {
    $dir = Join-Path $tmp 'my program dir'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $bat = Join-Path $dir 'show arg.cmd'
    [IO.File]::WriteAllText($bat, "@echo off`r`necho GOT[%~1]`r`nexit /b 7`r`n", (New-Object System.Text.ASCIIEncoding))
    $arg = Join-Path $dir 'a b.txt'
    $r = Invoke-AgRun ([pscustomobject]@{ cmd = ('"' + $bat + '" "' + $arg + '"'); shell = 'cmd'; timeoutSec = 30 })
    Check 'quoted program and quoted argument with spaces: the program ran' ($r.stdout -match [regex]::Escape('GOT[' + $arg + ']')) ([string]$r.stdout + [string]$r.stderr)
    Check 'the command exit code comes back' ($r.exitCode -eq 7 -and -not $r.timedOut) ([string]$r.exitCode)
    $r2 = Invoke-AgRun ([pscustomobject]@{ cmd = 'echo plain'; shell = 'cmd'; timeoutSec = 30 })
    Check 'a plain command still works' ($r2.stdout -match 'plain' -and $r2.exitCode -eq 0) ([string]$r2.stdout)
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
Check 'the temp folder is gone' (-not (Test-Path -LiteralPath $tmp))
Write-Host ('{0} failure(s)' -f $script:fails)
exit $script:fails
