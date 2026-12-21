# test-folderpicker.ps1 - host test for Select-IanitorFolder (IanitorCommon.ps1), the folder picker that replaces the
# Windows one (empty in WinPE; finding 6 of the 3 Dec 2026 round). A timer drives the real dialog: type a path, New
# folder + rename, a relative path refused, X: refused with -NoX, Cancel, the drive list. Everything happens in a new
# folder under the system temp folder, removed at the end. Exit 0 = all passed.
$ErrorActionPreference = 'Stop'
# test mode: the pickers this test drives open off screen, fully transparent, out of the taskbar (CLAUDE.md: tests
# never put a window on the screen; the "Pick test" windows were on the desktop on 7 Dec 2026 without it)
$oldOff = $env:IANITOR_TEST_OFFSCREEN; $env:IANITOR_TEST_OFFSCREEN = '1'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repo 'owntools\IanitorCommon.ps1')
$script:ok = 0; $script:fail = 0; $script:OnScreen = @()
function Check([string]$Name, [bool]$Pass, [string]$Detail = '') {
    if ($Pass) { $script:ok++; '{0,-4} {1}' -f 'OK', $Name } else { $script:fail++; '{0,-4} {1}  {2}' -f 'FAIL', $Name, $Detail }
}
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('ianitor-picker-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
[void](New-Item -ItemType Directory -Path $tmp); [void](New-Item -ItemType Directory -Path (Join-Path $tmp 'Existing'))

function Get-Ctl($Form, [string]$Type, [string]$Text = '') {
    foreach ($c in $Form.Controls) { if ($c.GetType().Name -eq $Type -and (-not $Text -or $c.Text -eq $Text)) { return $c } }
    return $null
}
# runs $Steps (one script block per tick, each gets the open picker) and returns what the picker returned
function Invoke-Picker([scriptblock[]]$Steps, [hashtable]$Opts) {
    $script:Steps = $Steps; $script:StepAt = 0; $script:Seen = @()
    $t = New-Object System.Windows.Forms.Timer; $t.Interval = 150
    $t.Add_Tick({
        $f = $null; foreach ($o in [System.Windows.Forms.Application]::OpenForms) { if ($o.Text -like 'Pick test*') { $f = $o } }
        # a MessageBox (the "Make it?" question) is not a WinForms form: answer it with Enter = Yes
        if (-not $f) { return }
        # every picker this test opens must be off screen and invisible, every tick it is open
        if ($f.Opacity -ne 0 -or $f.Left -gt -10000 -or $f.ShowInTaskbar) { $script:OnScreen += ('{0} at {1},{2} opacity {3} taskbar {4}' -f $f.Text, $f.Left, $f.Top, $f.Opacity, $f.ShowInTaskbar) }
        # without WS_EX_NOACTIVATE, Roda moves it onto a screen, but only when its 3 s scan falls inside the run
        if (-not ((Get-IanitorWindowApi)::GetWindowLongW($f.Handle, -20) -band 0x08000000)) { $script:OnScreen += ($f.Text + ' can be moved by Roda (no WS_EX_NOACTIVATE)') }
        if ($script:StepAt -ge $script:Steps.Count) { return }
        $s = $script:Steps[$script:StepAt]; $script:StepAt++
        try { & $s $f } catch { $script:Seen += ('step error: ' + $_.Exception.Message) }
    })
    $t.Start()
    try { $r = Select-IanitorFolder @Opts } finally { $t.Stop(); $t.Dispose() }
    return $r
}

try {
    # 1. a typed path that is there
    $r = Invoke-Picker @(
        { param($f) (Get-Ctl $f 'TextBox').Text = (Join-Path $tmp 'Existing') },
        { param($f) (Get-Ctl $f 'Button' 'Use this folder').PerformClick() }
    ) @{ Title = 'Pick test 1' }
    Check 'typed path: returned' ($r -eq (Join-Path $tmp 'Existing')) ([string]$r)

    # 2. open at -Start, New folder inside it, rename it, use it
    $r = Invoke-Picker @(
        { param($f) $tv = Get-Ctl $f 'TreeView'; $script:Seen += ('selected ' + [string]$tv.SelectedNode.Tag) },
        { param($f) (Get-Ctl $f 'Button' 'New folder').PerformClick() },
        { param($f) $tv = Get-Ctl $f 'TreeView'; $n = $tv.SelectedNode; $n.EndEdit($true)
          # the rename is what AfterLabelEdit does with a typed name: make it the same way
          [System.IO.Directory]::Move([string]$n.Tag, (Join-Path $tmp 'Rescue')); $n.Tag = (Join-Path $tmp 'Rescue'); (Get-Ctl $f 'TextBox').Text = $n.Tag },
        { param($f) (Get-Ctl $f 'Button' 'Use this folder').PerformClick() }
    ) @{ Title = 'Pick test 2'; Start = $tmp }
    Check 'start folder: selected at the start' (@($script:Seen | Where-Object { $_ -eq ('selected ' + $tmp) }).Count -eq 1) ($script:Seen -join '; ')
    Check 'New folder: made, then used' ($r -eq (Join-Path $tmp 'Rescue') -and (Test-Path -LiteralPath (Join-Path $tmp 'Rescue'))) ([string]$r)

    # 3. -NoX: X: is refused with a reason and the picker stays open; then Cancel gives $null
    $script:Msg = ''
    $r = Invoke-Picker @(
        { param($f) (Get-Ctl $f 'TextBox').Text = 'X:\Windows\Temp' },
        { param($f) (Get-Ctl $f 'Button' 'Use this folder').PerformClick() },
        { param($f) foreach ($c in $f.Controls) { if ($c -is [System.Windows.Forms.Label] -and $c.Text -match 'X: is erased when you restart') { $script:Msg = $c.Text } } },
        { param($f) (Get-Ctl $f 'Button' 'Cancel').PerformClick() }
    ) @{ Title = 'Pick test 3'; NoX = $true }
    Check '-NoX: X: refused, with the reason' ($script:Msg -match 'erased when you restart') $script:Msg
    Check 'Cancel: $null' ($null -eq $r)

    # 4. a relative path is refused
    $script:Msg = ''
    $r = Invoke-Picker @(
        { param($f) (Get-Ctl $f 'TextBox').Text = 'Recovered' },
        { param($f) (Get-Ctl $f 'Button' 'Use this folder').PerformClick() },
        { param($f) foreach ($c in $f.Controls) { if ($c -is [System.Windows.Forms.Label] -and $c.Text -match 'whole path') { $script:Msg = $c.Text } } },
        { param($f) (Get-Ctl $f 'Button' 'Cancel').PerformClick() }
    ) @{ Title = 'Pick test 4' }
    Check 'relative path: refused, asks for the drive letter' ($script:Msg -match 'drive letter') $script:Msg

    # 5. the drives are listed (at least the system drive), with free space
    $script:Drives = @()
    $r = Invoke-Picker @(
        { param($f) $tv = Get-Ctl $f 'TreeView'; foreach ($n in $tv.Nodes) { $script:Drives += [string]$n.Text } },
        { param($f) (Get-Ctl $f 'Button' 'Cancel').PerformClick() }
    ) @{ Title = 'Pick test 5' }
    Check 'drives listed with free space' (@($script:Drives | Where-Object { $_ -match '^[A-Z]:.*GB free' }).Count -ge 1) ($script:Drives -join ' | ')
    Check 'no picker on screen: all off screen, opacity 0, not in the taskbar' ($script:OnScreen.Count -eq 0) (@($script:OnScreen | Select-Object -Unique) -join '; ')

    $t = [System.IO.File]::ReadAllText((Join-Path $repo 'owntools\IanitorCommon.ps1')); $e = $null
    [void][System.Management.Automation.Language.Parser]::ParseInput($t, [ref]$null, [ref]$e)
    Check 'IanitorCommon.ps1: parses, ASCII only' ($e.Count -eq 0 -and -not ($t.ToCharArray() | Where-Object { [int]$_ -gt 126 }))
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    if ($null -eq $oldOff) { Remove-Item Env:\IANITOR_TEST_OFFSCREEN -ErrorAction SilentlyContinue } else { $env:IANITOR_TEST_OFFSCREEN = $oldOff }
}
''
('{0} OK, {1} failures' -f $script:ok, $script:fail)
if ($script:fail) { exit 1 } else { exit 0 }
