param()
# Bugs found on the LiberNT live CD (Dec 2026): PEroxide with no Windows, Logs text colour, "Unknown" disk health,
# Esc in a tool's window.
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

# PEroxide: pointing at a result row lists the example paths, so a community rule can be judged before it is ticked
foreach ($n in 'Show-PxItems', 'Clear-PxItems', 'Set-PxItemWidth', 'Get-PxOptText', 'Format-PxSize') {
    . ([scriptblock]::Create((Get-FunctionText 'owntools\ianitor-peroxide.ps1' $n)))
}
. (Join-Path $repo 'owntools\IanitorTheme.ps1'); . (Join-Path $repo 'owntools\IanitorCommon.ps1')
function Set-PxLabel { }
function Write-PxLog { }
$script:PxTip = New-Object System.Windows.Forms.ToolTip
$script:PxOptMeta = @{}
$script:PxCards = @([pscustomobject]@{ Width = 800 })
$script:PxJunkItems = New-Object System.Windows.Forms.FlowLayoutPanel
Show-PxItems ('{"options":{"a.cache":{"bytes":2,"files":2,"sample":["D:\\x\\one","D:\\x\\two"]},"b.cache":{"bytes":1,"files":1,"sample":[]}},"blocked":{}}' | ConvertFrom-Json)
Check ($script:PxTip.GetToolTip($script:PxRowChecks[0]) -eq "For example:`r`nD:\x\one`r`nD:\x\two") 'PEroxide: a result row lists its example paths'
Check ($script:PxTip.GetToolTip($script:PxRowChecks[1]) -eq '') 'PEroxide: no example paths -> no tooltip'

# 2. Logs: text with no colour of its own is given the theme text colour in the RTF
$w = New-Object System.Windows.Forms.RichTextBox
$w.Text = 'plain line'
$w.SelectAll(); $w.SelectionColor = [System.Drawing.Color]::FromArgb(255, 0xE6, 0xE9, 0xEF)
Check ($w.Rtf -match 'red230\\green233\\blue239') 'Logs: the RTF carries the light text colour'
$w.Dispose()

# 3. Salvage, TestDisk-I, PhotoRec: Unknown health is not a warning; a real bad health is
foreach ($t in @(@('unformat', 'Get-UfHealth'), @('testdisk', 'Get-TdHealth'), @('photorec', 'Get-PrHealth'))) {
    . ([scriptblock]::Create((Get-FunctionText ('owntools\ianitor-' + $t[0] + '.ps1') $t[1])))
    $r = & $t[1] ([pscustomobject]@{ Health = 'Unknown'; ReadUnc = $null; Wear = $null; Kind = 'disk'; CountersOk = $false })
    Check ($r.Level -eq 'unknown' -and $r.Lines[0] -match 'could not be read') ($t[0] + ': health "Unknown" -> level unknown, no warning')
    $r = & $t[1] ([pscustomobject]@{ Health = 'Unhealthy'; ReadUnc = $null; Wear = $null; Kind = 'disk'; CountersOk = $false })
    Check ($r.Level -eq 'warn') ($t[0] + ': health "Unhealthy" -> warn')
    $r = & $t[1] ([pscustomobject]@{ Health = 'Unknown'; ReadUnc = 5; Wear = $null; Kind = 'disk'; CountersOk = $true })
    Check ($r.Level -eq 'warn') ($t[0] + ': read errors still warn, also when the health is "Unknown"')
}

# Hardware, SMART health: only a disk that reports a bad health is red
$c = @('Healthy', 'Warning', 'Unhealthy', 'Unknown', '' | ForEach-Object { Get-IanitorHealthColor $_ })
$want = @($IanitorTheme.Good, $IanitorTheme.Warn, $IanitorTheme.Bad, $IanitorTheme.TextDim, $IanitorTheme.TextDim)
Check (($c -join '|') -eq ($want -join '|')) 'Health colour: Healthy good, Warning amber, Unhealthy red, Unknown and no answer grey'

# 4. Esc closes a tool's window by its own closing rule: the rule can keep it open, and a name being typed takes Esc first
. (Join-Path $PSScriptRoot 'TestWindow.ps1')
$oldOff = $env:IANITOR_TEST_OFFSCREEN; $oldAns = $env:IANITOR_TEST_CLOSEANSWERS; $env:IANITOR_TEST_OFFSCREEN = '1'
try {
    $form = New-IanitorForm -Title 'Esc test'
    $tree = New-Object System.Windows.Forms.TreeView; $tree.LabelEdit = $true; [void]$tree.Nodes.Add('name'); $form.Controls.Add($tree)
    $script:EscAsked = 0; $script:EscKeep = $true; $script:EscStep = 0; $script:EscSeen = @()
    $form.Add_FormClosing({ param($s, $e) $script:EscAsked++; if ($script:EscKeep) { $e.Cancel = $true } })
    $timer = New-Object System.Windows.Forms.Timer; $timer.Interval = 150
    $timer.Add_Tick({
        $script:EscSeen += $script:EscAsked; $script:EscStep++
        if ($script:EscStep -eq 1) { $tree.Nodes[0].BeginEdit() }
        if ($script:EscStep -eq 2) { [void]$tree.Nodes[0].EndEdit($true) }
        if ($script:EscStep -eq 3) { $script:EscKeep = $false }
        if ($script:EscStep -le 3) { [void][IanitorTest.TestWindow]::PostMessage($tree.Handle, 0x0100, [IntPtr]27, [IntPtr]::Zero) }   # WM_KEYDOWN, Esc
        else { $timer.Stop(); $script:EscKeep = $false; $form.Close() }
    })
    $timer.Start(); [void]$form.ShowDialog(); $timer.Dispose(); $form.Dispose()
    Check (($script:EscSeen -join ',') -eq '0,0,1' -and $script:EscAsked -eq 2) ('Esc: not while a name is typed, then kept open by the closing rule, then closed (' + ($script:EscSeen -join ',') + '; ' + $script:EscAsked + ')')

    $run = [pscustomobject]@{ Letter = 'C'; Repair = $true; Proc = [pscustomobject]@{ HasExited = $false } }
    $env:IANITOR_TEST_CLOSEANSWERS = 'No'
    Check (-not (Confirm-IanitorChkdskClose $run)) 'Check disk repairs: No keeps the window open'
    $run.Proc.HasExited = $true
    Check (Confirm-IanitorChkdskClose $run) 'Check disk has ended: the window closes without a question'
} finally { $env:IANITOR_TEST_OFFSCREEN = $oldOff; $env:IANITOR_TEST_CLOSEANSWERS = $oldAns }

exit $(if ($script:Fail) { 1 } else { 0 })
