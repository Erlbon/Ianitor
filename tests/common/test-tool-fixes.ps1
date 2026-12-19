param()
# Three bugs found on the LiberNT live CD (16 Dec 2026): PEroxide with no Windows, Logs text colour, PhotoRec "Unknown" health.
# No window is shown. Exit 0 = all passed.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Add-Type -AssemblyName System.Windows.Forms
$script:Fail = 0
function Check([bool]$C, [string]$What) { if ($C) { Write-Host "  OK   $What" } else { $script:Fail++; Write-Host "  FAIL $What" -ForegroundColor Red } }
function Get-FunctionText([string]$File, [string]$Name) {
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $repo $File), [ref]$null, [ref]$null)
    $fn = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $Name }, $true)
    $fn.Extent.Text
}

# 1. PEroxide: no Windows on any disk gives an empty list, not a list holding one empty entry
$f = Get-FunctionText 'owntools\ianitor-peroxide.ps1' 'Find-PxInstalls'; . ([scriptblock]::Create($f))
$Target = ''
function Get-PxLocalLetters { return @() }
Check (@(Find-PxInstalls).Count -eq 0) 'PEroxide: no Windows found -> no targets (so the "No installed Windows" message shows)'

# PEroxide: "Tick all" leaves the community rules as they are; "Untick all" clears everything
. ([scriptblock]::Create((Get-FunctionText 'owntools\ianitor-peroxide.ps1' 'Set-PxAllTicks')))
function Update-PxTicked { }
$script:PxRowChecks = @('system.tmp', 'winapp2_x.cache' | ForEach-Object { [pscustomobject]@{ Checked = $false; Tag = [pscustomobject]@{ Id = $_ } } })
Set-PxAllTicks $true
Check ($script:PxRowChecks[0].Checked -and -not $script:PxRowChecks[1].Checked) 'PEroxide: Tick all leaves the community rules unticked'
$script:PxRowChecks[1].Checked = $true; Set-PxAllTicks $false
Check (-not ($script:PxRowChecks[0].Checked -or $script:PxRowChecks[1].Checked)) 'PEroxide: Untick all clears the community rules too'

# 2. Logs: text with no colour of its own is given the theme text colour in the RTF
$w = New-Object System.Windows.Forms.RichTextBox
$w.Text = 'plain line'
$w.SelectAll(); $w.SelectionColor = [System.Drawing.Color]::FromArgb(255, 0xE6, 0xE9, 0xEF)
Check ($w.Rtf -match 'red230\\green233\\blue239') 'Logs: the RTF carries the light text colour'
$w.Dispose()

# 3. PhotoRec: Unknown health is not a warning; a real bad health is
$f = Get-FunctionText 'owntools\ianitor-photorec.ps1' 'Get-PrHealth'; . ([scriptblock]::Create($f))
$r = Get-PrHealth ([pscustomobject]@{ Health = 'Unknown'; ReadUnc = $null; Wear = $null; Kind = 'disk'; CountersOk = $false })
Check ($r.Level -eq 'unknown') 'PhotoRec: health "Unknown" -> level unknown, no warning'
$r = Get-PrHealth ([pscustomobject]@{ Health = 'Unhealthy'; ReadUnc = $null; Wear = $null; Kind = 'disk'; CountersOk = $false })
Check ($r.Level -eq 'warn') 'PhotoRec: health "Unhealthy" -> warn'
$r = Get-PrHealth ([pscustomobject]@{ Health = 'Healthy'; ReadUnc = 5; Wear = $null; Kind = 'disk'; CountersOk = $true })
Check ($r.Level -eq 'warn') 'PhotoRec: read errors still warn'

exit $(if ($script:Fail) { 1 } else { 0 })
