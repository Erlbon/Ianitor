<#
  ianitor-accountunlock.ps1 - "Account unlock" front end over samreset (Erlend, 30 Nov 2026).

  Finds installed Windows on the attached disks, lists the local accounts in each SAM hive, and lets you blank a
  password, unlock a locked account or enable a disabled one. Type-the-account-name confirms every change. It drives
  samreset.ps1's own functions (loaded with -DefineOnly) - no password is ever read, decrypted or set.

  Use on a FULLY shut-down Windows (no fast startup / hibernation), BitLocker unlocked first.

  Usage:
    ianitor-accountunlock.ps1                # the window
    ianitor-accountunlock.ps1 -RenderPng <f> # draw the window to a PNG and exit (test)

  Ships at X:\Windows\Web\Ianitor\ beside samreset.ps1, IanitorTheme.ps1 + IanitorCommon.ps1.
#>
[CmdletBinding()]
param([string]$RenderPng)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\IanitorTheme.ps1"
. "$PSScriptRoot\IanitorCommon.ps1"

# ACB flag bits (same as samreset)
$ACB_DISABLED = 0x0001
$ACB_AUTOLOCK = 0x0400

# load samreset's functions (not its CLI): try beside this script, the repo (owntools\..\samreset), then Web\Ianitor
$srLoaded = $false
foreach ($p in @((Join-Path $PSScriptRoot 'samreset.ps1'),
                 (Join-Path (Split-Path -Parent $PSScriptRoot) 'samreset\samreset.ps1'),
                 'X:\Windows\Web\Ianitor\samreset.ps1')) {
    if (Test-Path -LiteralPath $p) { . $p -DefineOnly; $srLoaded = $true; break }
}
$ErrorActionPreference = 'Stop'   # samreset sets StrictMode/EAP in our scope; keep EAP Stop, relax StrictMode
Set-StrictMode -Off

$script:AuSam = $null       # the SAM path currently open
$script:AuAccts = @()       # accounts in it
$script:AuSelRid = $null    # selected account RID

function Find-WindowsInstalls {
    $out = @()
    foreach ($d in [System.IO.DriveInfo]::GetDrives()) {
        try { if (-not $d.IsReady) { continue } } catch { continue }
        $root = $d.RootDirectory.FullName
        if ($root -match '^[Xx]:') { continue }   # the PE RAM disk
        $sam = Join-Path $root 'Windows\System32\config\SAM'
        $exists = $false
        try { $exists = Test-Path -LiteralPath $sam -ErrorAction Stop } catch { $exists = $false }   # access-denied on a live SAM
        if ($exists) { $out += [pscustomobject]@{ Drive = $root.TrimEnd('\'); Sam = $sam } }
    }
    return , $out
}

function Get-AuAccounts([string]$samPath) {
    if (-not $srLoaded) { throw 'samreset.ps1 not found' }
    Open-Hive $samPath
    $users = Open-Users
    if ($users -eq 0) { throw 'SAM\Domains\Account\Users not found in this hive' }
    return @(Get-Accounts $users)
}

function Format-AcctState($a) {
    $st = @()
    if ($a.Blank) { $st += 'blank password' }
    if ($a.Disabled) { $st += 'disabled' }
    if ($a.Locked) { $st += 'locked' }
    if ($a.MsLinked) { $st += 'Microsoft account' }
    if ($st.Count -eq 0) { $st += 'normal' }
    return ($st -join ', ')
}

# --- build the window ---
$form = New-IanitorForm -Title 'Ianitor - Account unlock' -Width 760 -Height 620
$form.MinimumSize = New-Object System.Drawing.Size(620, 500)
$root = New-Object System.Windows.Forms.Panel; $root.Dock = 'Fill'; $root.BackColor = $IanitorTheme.Slate
$form.Controls.Add($root)

$head = New-IanitorHeader -Text 'Account unlock'
$head.Location = New-Object System.Drawing.Point(22, 16); $root.Controls.Add($head)
$script:AuWhere = New-IanitorLabel -Text 'Looking for installed Windows...' -Dim
$script:AuWhere.MaximumSize = New-Object System.Drawing.Size(700, 0)
$script:AuWhere.Location = New-Object System.Drawing.Point(22, 46); $root.Controls.Add($script:AuWhere)

# disk picker row (shown only if more than one Windows is found)
$script:AuDisks = New-Object System.Windows.Forms.FlowLayoutPanel
$script:AuDisks.Location = New-Object System.Drawing.Point(18, 72); $script:AuDisks.Size = New-Object System.Drawing.Size(720, 34)
$script:AuDisks.FlowDirection = 'LeftToRight'; $script:AuDisks.WrapContents = $false; $script:AuDisks.BackColor = $IanitorTheme.Slate
$root.Controls.Add($script:AuDisks)

# account list
$script:AuList = New-Object System.Windows.Forms.FlowLayoutPanel
$script:AuList.Location = New-Object System.Drawing.Point(18, 112); $script:AuList.Size = New-Object System.Drawing.Size(720, 330)
$script:AuList.Anchor = 'Top,Left,Right,Bottom'; $script:AuList.FlowDirection = 'TopDown'; $script:AuList.WrapContents = $false
$script:AuList.AutoScroll = $true; $script:AuList.BackColor = $IanitorTheme.Slate
$root.Controls.Add($script:AuList)

# bottom bar: selected-account detail + actions + status + warning
$bottom = New-Object System.Windows.Forms.Panel
$bottom.Dock = 'Bottom'; $bottom.Height = 118; $bottom.BackColor = $IanitorTheme.Slate
$root.Controls.Add($bottom)
$script:AuDetail = New-IanitorLabel -Text 'Select an account above.' -Dim
$script:AuDetail.MaximumSize = New-Object System.Drawing.Size(720, 0); $script:AuDetail.Location = New-Object System.Drawing.Point(22, 6)
$bottom.Controls.Add($script:AuDetail)
$script:AuActions = New-Object System.Windows.Forms.FlowLayoutPanel
$script:AuActions.Location = New-Object System.Drawing.Point(18, 30); $script:AuActions.Size = New-Object System.Drawing.Size(724, 38)
$script:AuActions.BackColor = $IanitorTheme.Slate; $bottom.Controls.Add($script:AuActions)
$script:AuStatus = New-IanitorLabel -Text '' -Dim
$script:AuStatus.MaximumSize = New-Object System.Drawing.Size(720, 0); $script:AuStatus.Location = New-Object System.Drawing.Point(22, 70)
$bottom.Controls.Add($script:AuStatus)
$warn = New-IanitorCredit -Text 'Use on a fully shut-down Windows (no fast startup or hibernation), BitLocker unlocked first. Blank clears the stored password; it never reads or sets one. A backup (SAM.samreset.bak) is written beside the hive. Based on samreset.'
$warn.MaximumSize = New-Object System.Drawing.Size(720, 0); $warn.Location = New-Object System.Drawing.Point(22, 92)
$bottom.Controls.Add($warn)

function Set-AuStatus([string]$t, [string]$kind) {
    $script:AuStatus.Text = $t
    $script:AuStatus.ForeColor = switch ($kind) { 'good' { $IanitorTheme.Good } 'bad' { $IanitorTheme.Warn } default { $IanitorTheme.TextDim } }
}

function Confirm-Type([string]$prompt, [string]$want) {
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = 'Confirm'; $dlg.FormBorderStyle = 'FixedDialog'; $dlg.StartPosition = 'CenterParent'
    $dlg.ClientSize = New-Object System.Drawing.Size(440, 170); $dlg.BackColor = $IanitorTheme.Slate
    $dlg.ForeColor = $IanitorTheme.Text; $dlg.Font = $IanitorTheme.UiFont; Set-IanitorIcon $dlg
    $l = New-IanitorLabel -Text $prompt; $l.MaximumSize = New-Object System.Drawing.Size(408, 0)
    $l.Location = New-Object System.Drawing.Point(16, 14); $dlg.Controls.Add($l)
    $tb = New-Object System.Windows.Forms.TextBox
    $tb.BackColor = $IanitorTheme.SlateRise; $tb.ForeColor = $IanitorTheme.Text; $tb.BorderStyle = 'FixedSingle'
    $tb.Location = New-Object System.Drawing.Point(16, 96); $tb.Size = New-Object System.Drawing.Size(260, 24); $dlg.Controls.Add($tb)
    $ok = New-IanitorButton -Text 'Confirm' -Width 100 -Height 30; $ok.Location = New-Object System.Drawing.Point(292, 128)
    $cancel = New-IanitorButton -Text 'Cancel' -Width 90 -Height 30; $cancel.Location = New-Object System.Drawing.Point(196, 128)
    $ok.Add_Click({ $dlg.DialogResult = 'OK'; $dlg.Close() }.GetNewClosure())
    $cancel.Add_Click({ $dlg.DialogResult = 'Cancel'; $dlg.Close() }.GetNewClosure())
    $dlg.Controls.Add($ok); $dlg.Controls.Add($cancel); $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    $r = $dlg.ShowDialog($form)
    return ($r -eq 'OK' -and $tb.Text.Trim() -eq $want)
}

function Invoke-AuAction([string]$action, $acct) {
    $verb = switch ($action) { 'blank' { 'blank the password of' } 'unlock' { 'unlock' } 'enable' { 'enable' } }
    if (-not (Confirm-Type ("To $verb account '" + $acct.Name + "', type its name to confirm:") $acct.Name)) {
        Set-AuStatus 'Cancelled (name did not match).' 'dim'; return
    }
    try {
        Open-Hive $script:AuSam
        $users = Open-Users; $live = @(Get-Accounts $users) | Where-Object { $_.Rid -eq $acct.Rid } | Select-Object -First 1
        if ($null -eq $live) { throw 'account no longer found' }
        switch ($action) {
            'blank'  { Set-BlankPassword $live }
            'unlock' { Clear-AcbBit $live $ACB_AUTOLOCK }
            'enable' { Clear-AcbBit $live $ACB_DISABLED }
        }
        Save-Hive $script:AuSam
        Set-AuStatus ("Done: " + $verb + " '" + $acct.Name + "'. Backup written beside the hive.") 'good'
    } catch { Set-AuStatus ('Failed: ' + $_.Exception.Message) 'bad' }
    Load-Accounts $script:AuSam
}

function Update-AuSelection {
    $script:AuActions.Controls.Clear()
    $a = $script:AuAccts | Where-Object { $_.Rid -eq $script:AuSelRid } | Select-Object -First 1
    if ($null -eq $a) { $script:AuDetail.Text = 'Select an account above.'; return }
    $script:AuDetail.Text = ('{0}  (RID {1})  -  {2}' -f $a.Name, $a.Rid, (Format-AcctState $a))
    $mk = {
        param($text, $act)
        $b = New-IanitorButton -Text $text -Width 150 -Height 30; $b.Margin = New-Object System.Windows.Forms.Padding(2, 2, 6, 2)
        $b.Add_Click({ Invoke-AuAction $act $a }.GetNewClosure()); return $b
    }
    $script:AuActions.Controls.Add((& $mk 'Blank password' 'blank'))
    if ($a.Locked) { $script:AuActions.Controls.Add((& $mk 'Unlock' 'unlock')) }
    if ($a.Disabled) { $script:AuActions.Controls.Add((& $mk 'Enable' 'enable')) }
}

function Load-Accounts([string]$samPath) {
    $script:AuList.Controls.Clear(); $script:AuAccts = @()
    try { $script:AuAccts = Get-AuAccounts $samPath; $script:AuSam = $samPath }
    catch { $script:AuWhere.Text = 'Could not read this SAM: ' + $_.Exception.Message; return }
    if (@($script:AuAccts).Count -eq 0) { $script:AuList.Controls.Add((New-IanitorLabel -Text 'No local accounts in this hive.' -Dim)); return }
    foreach ($a in $script:AuAccts) {
        $card = New-IanitorCard -Width 692 -Height 58
        $nm = New-IanitorLabel -Text ($a.Name + '   (RID ' + $a.Rid + ')') -Heading
        $nm.Location = New-Object System.Drawing.Point(14, 8); $card.Controls.Add($nm)
        $st = New-IanitorLabel -Text (Format-AcctState $a) -Dim
        if ($a.Disabled -or $a.Locked -or $a.Blank) { $st.ForeColor = $IanitorTheme.Amber }
        $st.Location = New-Object System.Drawing.Point(14, 32); $card.Controls.Add($st)
        # VM 1 Dec 14:45: a GetNewClosure() block set $script:AuSelRid in ITS OWN module scope, so a click selected
        # nothing. The RID rides on each control's Tag and a plain block (script scope) reads it from $this.
        $card.Tag = $a.Rid; $nm.Tag = $a.Rid; $st.Tag = $a.Rid
        $onClick = { $script:AuSelRid = $this.Tag; Update-AuSelection }
        $card.Add_Click($onClick); $nm.Add_Click($onClick); $st.Add_Click($onClick)
        $card.Cursor = 'Hand'
        $script:AuList.Controls.Add($card)
    }
    Update-AuSelection
}

function Load-Install($inst) { $script:AuWhere.Text = 'Windows on ' + $inst.Drive + ' - ' + $inst.Sam; $script:AuSelRid = $null; Load-Accounts $inst.Sam }

$installs = Find-WindowsInstalls
if (@($installs).Count -eq 0) {
    $script:AuWhere.Text = 'No installed Windows found on the attached disks. (Looking for <drive>:\Windows\System32\config\SAM.)'
} else {
    if (@($installs).Count -gt 1) {
        foreach ($inst in $installs) {
            $b = New-IanitorButton -Text ('Windows on ' + $inst.Drive) -Width 170 -Height 28
            $b.Margin = New-Object System.Windows.Forms.Padding(0, 0, 8, 0)
            $b.Add_Click({ Load-Install $inst }.GetNewClosure()); $script:AuDisks.Controls.Add($b)
        }
    }
    Load-Install $installs[0]
}

$closeBtn = New-IanitorButton -Text 'Close' -Width 100 -Height 30
$closeBtn.Location = New-Object System.Drawing.Point(632, 10); $closeBtn.Anchor = 'Top,Right'
$closeBtn.Add_Click({ $form.Close() }.GetNewClosure()); $root.Controls.Add($closeBtn); $closeBtn.BringToFront()

if ($RenderPng) {
    $form.ShowInTaskbar = $false; $form.Opacity = 0
    $form.Add_Shown({
        $wd = $form.ClientSize.Width; $ht = $form.ClientSize.Height
        $bmp = New-Object System.Drawing.Bitmap($wd, $ht)
        $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $wd, $ht)))
        $bmp.Save($RenderPng, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose(); $form.Close()
    }.GetNewClosure())
    [void]$form.ShowDialog(); "wrote $RenderPng"; return
}

[void]$form.ShowDialog()
