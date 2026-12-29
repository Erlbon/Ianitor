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
$script:PxOptMeta = @{ 'peroxide.recycle_bin' = @{ default = $true; note = 'bin' }; 'system.tmp' = @{ default = $true; note = 'tmp' } }
$script:PxRowChecks = @()
Show-PxItems ('{"options":{"peroxide.recycle_bin":{"bytes":2,"files":1,"sample":[]},"system.tmp":{"bytes":1,"files":1,"sample":[]}},"blocked":{}}' | ConvertFrom-Json)
Check ((@($script:PxRowChecks | ForEach-Object { $_.Tag.Id + '=' + $_.Checked }) -join ',') -eq 'peroxide.recycle_bin=False,system.tmp=True') 'PEroxide: the Recycle Bin is never ticked, also when the engine asks for it'

# Account unlock: the buttons act on the chosen account (the account was lost, so the typed name never matched)
. ([scriptblock]::Create((Get-FunctionText 'owntools\ianitor-accountunlock.ps1' 'Update-AuSelection')))
function Format-AcctState($a) { 'disabled' }
function Invoke-AuAction([string]$action, $acct) { $script:AuGot += ($action + ':' + $acct.Name) }
$script:AuGot = @(); $script:AuDetail = New-Object System.Windows.Forms.Label; $script:AuActions = New-Object System.Windows.Forms.FlowLayoutPanel
$script:AuAccts = @([pscustomobject]@{ Rid = 1001; Name = 'Kari'; MsLinked = $false; Locked = $true; Disabled = $true }); $script:AuSelRid = 1001
$form = New-Object System.Windows.Forms.Form   # never shown; PerformClick needs a parent with a handle
$form.Controls.Add($script:AuActions); [void]$form.Handle; Update-AuSelection
foreach ($b in @($script:AuActions.Controls)) { [System.Windows.Forms.Button].GetMethod('OnClick', [Reflection.BindingFlags]'Instance,NonPublic').Invoke($b, @([EventArgs]::Empty)) }
$form.Dispose()
Check (($script:AuGot -join ',') -eq 'blank:Kari,unlock:Kari,enable:Kari') ('Account unlock: each button knows its account (' + ($script:AuGot -join ',') + ')')

# Licence transfer: a Windows with no key stored (all zeros) has none, not BBBBB-BBBBB-...
. ([scriptblock]::Create((Get-FunctionText 'owntools\ianitor-keyfinder.ps1' 'ConvertFrom-DigitalProductId')))
$id = New-Object byte[] 164
Check ($null -eq (ConvertFrom-DigitalProductId -Id $id)) 'Licence transfer: no key stored -> no key shown'
$id[52] = 1
Check ((ConvertFrom-DigitalProductId -Id $id) -eq 'BBBBB-BBBBB-BBBBB-BBBBB-BBBBC') 'Licence transfer: a stored key is still read'

# Windows repair: LiberNT's chkdsk exits 0 also when it found problems
. ([scriptblock]::Create((Get-FunctionText 'owntools\ianitor-winrepair.ps1' 'Get-WrJudgement')))
function Write-WrLog { }
$btnDisks = [pscustomobject]@{ Visible = $false }; $script:WrTarget = @{ Letter = 'C' }
$kinds = 'Problems were found on the volume.', 'No problems were found on the volume.' | ForEach-Object { (Get-WrJudgement @{ Kind = 'disk' } 0 ("Checking...`r`n" + $_)).Kind }
Check (($kinds -join ',') -eq 'bad,good') ('Windows repair: "Problems were found" is never shown as good (' + ($kinds -join ',') + ')')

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

# the Storage stand-in: health, temperature, hours and wear from the disk itself; a disk that gives nothing stays Unknown
$img = Join-Path ([IO.Path]::GetTempPath()) ('ianitor-health-' + [Guid]::NewGuid().ToString('N') + '.img')
[IO.File]::WriteAllBytes($img, (New-Object byte[] 1MB))
$env:IANITOR_STORAGE_STANDIN = '1'; $env:IANITOR_STORAGE_STANDIN_DISKS = $img
try {
    $ps = [powershell]::Create()   # a session of its own: the stand-in loads once per session, and this one has it already
    $got = @($ps.AddScript({
        param($File)
        . $File
        function Get-IssBus { $script:BusNow }
        function Invoke-IssIoctl($Dev, [uint32]$Code, [int]$OutSize, [byte[]]$InBytes) { if ($script:Answer -and $Code -eq $script:AnswerTo) { return , $script:Answer } }
        function Read-Disk { $script:IssCache = $null; $d = Get-PhysicalDisk; $c = $d | Get-StorageReliabilityCounter; '{0},{1},{2},{3}' -f $d.HealthStatus, $c.Temperature, $c.PowerOnHours, $c.Wear }
        $script:BusNow = 'NVMe'; $script:AnswerTo = 0x002D1400
        $script:Answer = New-Object byte[] 560
        $script:Answer[49] = 0x34; $script:Answer[50] = 1; $script:Answer[53] = 2; $script:Answer[176] = 0x93; $script:Answer[177] = 4
        Read-Disk
        $script:Answer[48] = 1; Read-Disk
        $script:Answer[48] = 4; Read-Disk
        $script:BusNow = 'SATA'; $script:AnswerTo = 0x002D1100
        $script:Answer = New-Object byte[] 516
        $script:Answer[6] = 9; $script:Answer[11] = 0x10; $script:Answer[12] = 0x27; $script:Answer[18] = 194; $script:Answer[23] = 31
        Read-Disk
        $script:Answer[0] = 1; Read-Disk
        $script:Answer = $null; Read-Disk
    }.ToString()).AddArgument((Join-Path $repo 'owntools\IanitorStorageStandIn.ps1')).Invoke())
    $ps.Dispose()
} finally { $env:IANITOR_STORAGE_STANDIN = ''; $env:IANITOR_STORAGE_STANDIN_DISKS = ''; Remove-Item -LiteralPath $img }
Check (($got[0..2] -join ' ') -eq 'Healthy,35,1171,2 Warning,35,1171,2 Unhealthy,35,1171,2') ('NVMe health log: good, a warning, unreliable (' + ($got[0..2] -join ' ') + ')')
Check (($got[3..4] -join ' ') -eq 'Healthy,31,10000, Unhealthy,31,10000,') ('SMART: good, and a disk that predicts its own failure (' + ($got[3..4] -join ' ') + ')')
Check ($got[5] -eq 'Unknown,,,') ('a disk with no health answer: Unknown, not guessed (' + $got[5] + ')')

# the desktop's facts: drawn again when the PC's addresses change, once per change, and never twice at the same time
. ([scriptblock]::Create((Get-FunctionText 'pe\panel\ianitor-menu.ps1' 'Update-DesktopFacts')))
$Sys = [Environment]::SystemDirectory; $Dir = $repo; $PsExe = Join-Path $Sys 'where.exe'   # any program that ends by itself
function Get-Ipv4Text { $script:IpNow }
function Write-MenuLog { $script:Redraws++ }
function Get-Wall { New-Object System.Drawing.Bitmap 1, 1 }
$script:Redraws = 0; $seen = @()
$Ui = @{ FactsIp = ''; Wall = (Get-Wall); Form = (New-Object System.Windows.Forms.Panel) }
foreach ($ip in '', '192.168.1.220', '192.168.1.220', '10.0.0.5') {
    $script:IpNow = $ip; if ($Ui.FactsProc) { [void]$Ui.FactsProc.WaitForExit(10000) }
    Update-DesktopFacts; $seen += $script:Redraws
}
Check (($seen -join ',') -eq '0,1,1,2') ('desktop facts: drawn again for each new address (' + ($seen -join ',') + ')')

# Logs: a log Get-WinEvent cannot open is read from its bytes instead (Get-LgPyEvents); only when that also finds
# nothing is it "could not read" (LiberNT: a filter says "nothing matched", a bare read errors).
. ([scriptblock]::Create((Get-FunctionText 'owntools\ianitor-logs.ps1' 'Read-LgEvents')))
. ([scriptblock]::Create((Get-FunctionText 'owntools\ianitor-logs.ps1' 'Get-LgEventVerdict')))
function Get-WinEvent { [CmdletBinding()] param($FilterHashtable, $Path, $MaxEvents)
    if ($FilterHashtable -or $script:CanOpen) { Write-Error 'nothing matched' -ErrorId 'NoMatchingEventsFound' } else { Write-Error 'Unknown error (0x1a9)' -ErrorId 'Other' } }
function Get-LgPyEvents { $script:LgPyErr = 'no .evtx reader in this test'; return @() }   # the reader finds nothing here
$kinds = foreach ($c in $false, $true) { $script:CanOpen = $c; (Get-LgEventVerdict (Read-LgEvents 'X:\none.evtx' 'err7')).Kind }
Remove-Item function:Get-WinEvent; Remove-Item function:Get-LgPyEvents
Check (($kinds -join ',') -eq 'bad,good') ('Logs: an unreadable event log says so, an empty one is fine (' + ($kinds -join ',') + ')')

# A registry file that Windows did not close, on LiberNT: its load would empty the log Windows repairs the file with.
# Loading is refused; reading loads a copy with the log applied. Header 4096 bytes, one page 'old'; the log has 'new'.
$ps = [powershell]::Create()
try {
    $got = @($ps.AddScript({
        param($Lib, $Dir)
        . $Lib
        function Test-IrlLiberNt { $true }
        function Test-IrlKeyThere { $false }
        function Invoke-IrlReg([string[]]$ArgList) { $script:Loaded = $ArgList[2]; if ($script:Loaded) { $script:Copy = [IO.File]::ReadAllBytes($script:Loaded) }; return @{ Code = 0; Text = '' } }
        function Set-U32([byte[]]$B, [int]$At, [uint32]$V) { [BitConverter]::GetBytes($V).CopyTo($B, $At) }
        $file = Join-Path $Dir 'HIVE'; $log = $file + '.LOG1'
        $h = New-Object byte[] 8192; Set-U32 $h 4 8; Set-U32 $h 8 7; Set-U32 $h 40 4096; $h[4096] = 1; [IO.File]::WriteAllBytes($file, $h)
        $l = New-Object byte[] 8192; Set-U32 $l 4 7
        Set-U32 $l 512 0x454c7648; Set-U32 $l 516 4608; Set-U32 $l 524 7; Set-U32 $l 528 4096; Set-U32 $l 532 1; Set-U32 $l 552 0; Set-U32 $l 556 4096; $l[560] = 2
        [IO.File]::WriteAllBytes($log, $l)
        $r = Invoke-IanitorRegLoad -Key 'HKLM\T' -File $file
        "$($r.Ok) $($r.Way) $([bool]$script:Loaded)"
        $r = Invoke-IanitorRegLoad -Key 'HKLM\T' -File $file -ReadOnly
        $c = $script:Copy; [uint32]$sum = 0; for ($i = 0; $i -lt 508; $i += 4) { $sum = $sum -bxor [BitConverter]::ToUInt32($c, $i) }
        "$($r.Ok) $($script:Loaded -ne $file) $($c[4096]) $([BitConverter]::ToUInt32($c, 4)) $([BitConverter]::ToUInt32($c, 8)) $($sum -eq [BitConverter]::ToUInt32($c, 508))"
        $copyPath = $script:Loaded; [void](Invoke-IanitorRegUnload -Key 'HKLM\T')
        "$(Test-Path -LiteralPath $copyPath) $((Get-Item -LiteralPath $log).Length) $([IO.File]::ReadAllBytes($file)[4096])"
    }.ToString()).AddArgument((Join-Path $repo 'owntools\IanitorRegLoad.ps1')).AddArgument((New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ('irl-' + [guid]::NewGuid().ToString('N'))) -OutVariable irlDir).FullName).Invoke())
    if ($ps.HadErrors) { $got += [string]$ps.Streams.Error[0] }
} finally { $ps.Dispose(); Remove-Item -LiteralPath $irlDir[0].FullName -Recurse -Force }
Check ($got[0] -eq 'False none False') ('a registry file left open, on LiberNT: not loaded (' + $got[0] + ')')
Check ($got[1] -eq 'True True 2 8 8 True') ('... to read it: a copy with the log applied is loaded (' + $got[1] + ')')
Check ($got[2] -eq 'False 8192 1' -and $got.Count -eq 3) ('... the copy is deleted; the file and its log are as they were (' + ($got[2..9] -join ' ') + ')')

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

# 5. Hardware: after a sensor driver restart the tool opens again in a new process, and that window must be visible.
# The real restart code starts a stand-in for the tool: a window off the screen that reports whether it is visible
$hwDir = (New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ('ihw-' + [guid]::NewGuid().ToString('N')))).FullName
try {
    $hwOut = Join-Path $hwDir 'seen.txt'
    [IO.File]::WriteAllText((Join-Path $hwDir 'ianitor-hardware.ps1'), @"
param([string]`$Page)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -Namespace T -Name U -MemberDefinition '[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool IsWindowVisible(System.IntPtr h);'
`$f = New-Object System.Windows.Forms.Form
`$f.StartPosition = 'Manual'; `$f.Location = New-Object System.Drawing.Point(-30000, -30000)
`$t = New-Object System.Windows.Forms.Timer; `$t.Interval = 100
`$t.Add_Tick({ `$t.Stop(); [IO.File]::WriteAllText('$hwOut.tmp', (`$Page + ' ' + [T.U]::IsWindowVisible(`$f.Handle))); [IO.File]::Move('$hwOut.tmp', '$hwOut'); `$f.Close() })
`$f.Add_Load({ `$t.Start() })
[void]`$f.ShowDialog()
"@)
    [IO.File]::WriteAllText((Join-Path $hwDir 'action.ps1'), (Get-FunctionText 'owntools\ianitor-hardware.ps1' 'Invoke-HwDriverAction'))
    . (Join-Path $hwDir 'action.ps1')
    function Get-HwDriverState { [pscustomobject]@{ Code = 'Restart' } }
    function Set-HwStatus { $script:HwErr = $args -join ' ' }
    $script:HwSample = $false; $script:HwRender = $false; $script:HwErr = ''; $script:HwForm = New-Object System.Windows.Forms.Form
    Invoke-HwDriverAction
    $until = (Get-Date).AddSeconds(60); while (-not (Test-Path -LiteralPath $hwOut) -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 100 }
    $seen = $(if (Test-Path -LiteralPath $hwOut) { [IO.File]::ReadAllText($hwOut) } else { 'no answer ' + $script:HwErr })
    Check ($seen -eq 'Sensors True') ('Hardware: the window that opens after a driver restart is visible (' + $seen + ')')
} finally { Remove-Item -LiteralPath $hwDir -Recurse -Force -ErrorAction SilentlyContinue }
. ([scriptblock]::Create((Get-FunctionText 'owntools\ianitor-unformat.ps1' 'Get-UfSaveText')))
Check ((Get-UfSaveText $true) -like '*gone when the PC restarts*' -and (Get-UfSaveText $false) -like '*saved on the stick*') 'Salvage: without a stick it does not promise that the scan survives a restart'

# 6. Hardware, disk temperatures (seen on a real PC, 29 Dec 2026): a Kingston at 25 C gave 65 C on the Summary, its limits
# were red, and every lowest value was 0
foreach ($n in 'Test-HwTempIsReading', 'Get-HwHottest') { if ($f = Get-FunctionText 'owntools\IanitorHardware.ps1' $n) { . ([scriptblock]::Create($f)) } }
foreach ($n in 'Get-LhmKind', 'Get-LhmSnapshot', 'Format-LhmValue') { . ([scriptblock]::Create((Get-FunctionText 'owntools\IanitorLhm.ps1' $n))) }
foreach ($n in 'Get-HwTempColor', 'ConvertTo-HwSensorRow', 'Update-HwStrips') { . ([scriptblock]::Create((Get-FunctionText 'owntools\ianitor-hardware.ps1' $n))) }
$script:LhmShownTypes = @('Temperature', 'Fan', 'Voltage', 'Current', 'Power', 'Clock', 'Load', 'Control', 'Level', 'Flow')
function New-FakeSensor([string]$Name, [string]$Type, $Value) {
    $s = [pscustomobject]@{ Identifier = $Name; Name = $Name; SensorType = $Type; Value = $Value; Min = 0; Max = $Value }
    $s | Add-Member ScriptMethod ResetMin { $this.Min = $null } -PassThru
}
$disk = [pscustomobject]@{ Identifier = '/nvme/0'; Name = 'KINGSTON'; HardwareType = 'Storage'; SubHardware = @()
                           Sensors = @((New-FakeSensor 'Composite Temperature' 'Temperature' 25), (New-FakeSensor 'Temperature #2' 'Temperature' 64.9),
                                       (New-FakeSensor 'Warning Temperature' 'Temperature' 83), (New-FakeSensor 'Read Activity' 'Load' 1)) }
$disk | Add-Member ScriptMethod Update { }
$script:LhmComputer = [pscustomobject]@{ Hardware = @($disk) }
$snap = @(Get-LhmSnapshot); $by = @{}; foreach ($s in $snap[0].Sensors) { $by[$s.Name] = $s }
Check ((Get-HwHottest $snap @([pscustomobject]@{ Temp = 23 }))['storage'] -eq 25) 'Hardware: the Summary shows the disk''s own temperature, not an extra sensor inside it'
$c = @('Composite Temperature', 'Temperature #2', 'Warning Temperature' | ForEach-Object { (ConvertTo-HwSensorRow $by[$_] 'storage').Cells })
Check ($c[1].C -eq $IanitorTheme.Good -and $c[5].C -eq $IanitorTheme.Text -and $c[9].C -eq $IanitorTheme.Text -and $c[11].C -eq $IanitorTheme.TextDim) 'Hardware: only the disk''s own temperature is coloured, not its limits or extra sensors'
Check ($by['Composite Temperature'].Min -eq 25 -and $by['Read Activity'].Min -eq 0) 'Hardware: a disk''s lowest temperature is a real reading, and an idle load stays 0'
$script:LhmComputer = $null

# the stress test's box says whether there is a CPU temperature, so it is drawn again when the sensor driver is ready
$script:Drawn = 0
$graph = [pscustomobject]@{}; $graph | Add-Member ScriptMethod Invalidate { $script:Drawn++ }
$script:HwStrips = @(); $script:HwPages = @{ Sensors = [pscustomobject]@{ Card = [pscustomobject]@{ Tag = @{ Graph = $graph } } } }
function Get-HwDriverState { @{ Code = 'Ready'; Color = $IanitorTheme.Good; Text = ''; B1 = ''; Why = $false } }
Update-HwStrips
Check ($script:Drawn -eq 1) 'Hardware: the stress test''s box is drawn again when the sensor driver is ready'

exit $(if ($script:Fail) { 1 } else { 0 })
