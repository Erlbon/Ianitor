param()
# 1850B: every tile of the IanitorPE menu that starts something carries a READ / CHANGE / OPENS tag; none is named that
# the menu does not have. Reads the menu script's text only: no window, no PE. Exit 0 = all passed.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $repo 'pe\panel\ianitor-menu.ps1'), [ref]$null, [ref]$null)
function Get-Table([string]$Var) {
    $a = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq ('$' + $Var) }, $true)
    $h = $a.Right.Find({ param($n) $n -is [System.Management.Automation.Language.HashtableAst] }, $true)
    $t = [ordered]@{}
    foreach ($kv in $h.KeyValuePairs) { $t[$kv.Item1.Extent.Text.Trim("'")] = $kv.Item2.Extent.Text }
    return $t
}
$script:Fail = 0
function Check([bool]$C, [string]$What) { if ($C) { Write-Host "  OK   $What" } else { $script:Fail++; Write-Host "  FAIL $What" -ForegroundColor Red } }

$tools = Get-Table 'Tools'
$kinds = Get-Table 'ToolKinds'
$planned = @($tools.Keys | Where-Object { $tools[$_] -match 'Planned\s*=\s*\$true' })
$untagged = @($tools.Keys | Where-Object { $_ -notin $planned -and -not $kinds.Contains($_) })
$unknown = @($kinds.Keys | Where-Object { -not $tools.Contains($_) })
$badValue = @($kinds.Keys | Where-Object { $kinds[$_].Trim("'") -notin @('read', 'change', 'opens') })
Check ($tools.Count -gt 20) ('found the menu tools (' + $tools.Count + ')')
Check ($untagged.Count -eq 0) ('every tool that starts something has a kind' + $(if ($untagged) { ': missing ' + ($untagged -join ', ') }))
Check ($unknown.Count -eq 0) ('no kind names a tool the menu does not have' + $(if ($unknown) { ': ' + ($unknown -join ', ') }))
Check ($badValue.Count -eq 0) 'every kind is read, change or opens'
Check (@($planned | Where-Object { $kinds.Contains($_) }).Count -eq 0) 'planned tiles carry no tag'
if ($script:Fail) { Write-Host ("$script:Fail check(s) failed") -ForegroundColor Red; exit 1 }
Write-Host 'all passed'; exit 0
