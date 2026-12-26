<#
  ianitor-accountunlock.ps1 - "Account unlock" front end over samreset (Erlend, 30 Nov 2026).

  Finds installed Windows on the attached disks, lists the local accounts in each SAM hive, and lets you blank a
  password, unlock a locked account or enable a disabled one. Type-the-account-name confirms every change. It drives
  samreset.ps1's own functions (loaded with -DefineOnly) - no password is ever read, decrypted or set.

  A Windows with a saved session (Fast startup or Hibernate) gets a red banner, and the first change asks to discard
  that session (310). A SAM that Windows did not close cleanly is refused by samreset (265). A Microsoft account is
  never offered Blank: the card says what to do instead, and the built-in Administrator is listed first (311).

  Usage:
    ianitor-accountunlock.ps1                    # the window
    ianitor-accountunlock.ps1 -RenderPng <f>     # draw the window to a PNG and exit (test)
    ianitor-accountunlock.ps1 -TestRoot <dir>    # treat <dir> as a Windows (<dir>\Windows\System32\config\SAM); tests

  Ships at X:\Windows\Web\Ianitor\ beside samreset.ps1, IanitorTheme.ps1 + IanitorCommon.ps1.
#>
[CmdletBinding()]
param([string]$RenderPng, [string]$TestRoot, [int]$SelectRid = 0)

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
$script:AuRoot = $null      # the Windows it belongs to ('C:'), for the saved-session check
$script:AuAccts = @()       # accounts in it
$script:AuSelRid = $null    # selected account RID
$script:AuBanner = $null    # the saved-session banner shown now, or $null

function Find-WindowsInstalls {
    $out = @()
    if ($TestRoot) {
        $sam = Join-Path $TestRoot 'Windows\System32\config\SAM'
        if (Test-Path -LiteralPath $sam) { $out += [pscustomobject]@{ Drive = $TestRoot.TrimEnd('\'); Sam = $sam } }
        return , $out
    }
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
    if (-not $srLoaded) { throw 'This tool is incomplete: samreset.ps1 is missing. Make the stick again.' }
    Open-Hive $samPath
    $users = Open-Users
    if ($users -eq 0) { throw ('Windows on ' + $script:AuRoot + ' has no readable account file (SAM). The file is missing or damaged. Nothing was changed.') }
    # 311: the built-in Administrator (RID 500) first: it is the way in when the owner has a Microsoft account
    $all = @(Get-Accounts $users)
    return @(@($all | Where-Object { $_.Rid -eq 500 }) + @($all | Where-Object { $_.Rid -ne 500 } | Sort-Object { [uint32]$_.Rid }))
}

function Format-AcctState($a) {
    $st = @()
    if ($a.Blank) { $st += 'blank password' }
    if ($a.Disabled) { $st += 'disabled' }
    if ($a.Locked) { $st += 'locked' }
    if ($a.MsLinked) {
        if ($a.MsName) { $st += ('Microsoft account (' + $a.MsName + ')') } else { $st += 'Microsoft account' }
    }
    if ($st.Count -eq 0) { $st += 'normal' }
    return ($st -join ', ')
}

$AuMsText = 'This is a Microsoft account. A blank password does not let you in. Reset the password online at account.live.com, or enable the built-in Administrator above and sign in with that.'
$AuBlankWarn = 'If you blank the password of ''{0}'', you lose its encrypted (EFS) files and its saved passwords (browser, Wi-Fi, Outlook). This tool cannot bring the old password back.'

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
$script:AuDisks.Visible = $false
$root.Controls.Add($script:AuDisks)

# account list
$script:AuList = New-Object System.Windows.Forms.FlowLayoutPanel
$script:AuList.Location = New-Object System.Drawing.Point(18, 112); $script:AuList.Size = New-Object System.Drawing.Size(720, 330)
$script:AuList.FlowDirection = 'TopDown'; $script:AuList.WrapContents = $false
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
$warn = New-IanitorCredit -Text 'If the disk uses BitLocker, unlock it first. This tool only clears a password; it cannot read or set one. Every change saves a copy of the account file first.'
$warn.MaximumSize = New-Object System.Drawing.Size(720, 0); $warn.Location = New-Object System.Drawing.Point(22, 92)
$bottom.Controls.Add($warn)

function Set-AuLayout {
    # the rows under the heading: where, the saved-session banner (if any), the disk picker (if any), then the list
    $y = $script:AuWhere.Bottom + 8
    if ($script:AuBanner) { $script:AuBanner.Location = New-Object System.Drawing.Point(22, $y); $y = $script:AuBanner.Bottom + 8 }
    if ($script:AuDisks.Visible) { $script:AuDisks.Location = New-Object System.Drawing.Point(18, $y); $y = $script:AuDisks.Bottom + 6 }
    $h = [Math]::Max(80, $root.ClientSize.Height - $bottom.Height - $y - 8)
    $script:AuList.Location = New-Object System.Drawing.Point(18, $y)
    $script:AuList.Size = New-Object System.Drawing.Size(([Math]::Max(300, $root.ClientSize.Width - 36)), $h)
}
$root.Add_Resize({ Set-AuLayout })

function Set-AuStatus([string]$t, [string]$kind) {
    $script:AuStatus.Text = $t
    $script:AuStatus.ForeColor = switch ($kind) { 'good' { $IanitorTheme.Good } 'bad' { $IanitorTheme.Warn } default { $IanitorTheme.TextDim } }
}

function Confirm-Type([string]$prompt, [string]$want, [string]$warning) {
    $dlg = New-Object System.Windows.Forms.Form; Set-IanitorOffscreen $dlg   # tests: never on screen
    $dlg.Text = 'Confirm'; $dlg.FormBorderStyle = 'FixedDialog'; $dlg.StartPosition = 'CenterParent'
    $dlg.BackColor = $IanitorTheme.Slate; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.ForeColor = $IanitorTheme.Text; $dlg.Font = $IanitorTheme.UiFont; Set-IanitorIcon $dlg
    $y = 14
    if ($warning) {
        # 261: the EFS / saved-passwords warning the command line gives, in the Blank confirm
        $w = New-IanitorLabel -Text $warning; $w.ForeColor = $IanitorTheme.Warn; $w.Font = $IanitorTheme.UiFontBold
        $w.MaximumSize = New-Object System.Drawing.Size(448, 0); $w.Location = New-Object System.Drawing.Point(16, $y); $dlg.Controls.Add($w)
        $y = $w.Bottom + 12
    }
    $l = New-IanitorLabel -Text $prompt; $l.MaximumSize = New-Object System.Drawing.Size(448, 0)
    $l.Location = New-Object System.Drawing.Point(16, $y); $dlg.Controls.Add($l)
    $y = $l.Bottom + 10
    $tb = New-Object System.Windows.Forms.TextBox
    $tb.BackColor = $IanitorTheme.SlateRise; $tb.ForeColor = $IanitorTheme.Text; $tb.BorderStyle = 'FixedSingle'
    $tb.Location = New-Object System.Drawing.Point(16, $y); $tb.Size = New-Object System.Drawing.Size(260, 24); $dlg.Controls.Add($tb)
    $y = $tb.Bottom + 14
    $ok = New-IanitorButton -Text 'Confirm' -Width 100 -Height 30; $ok.Location = New-Object System.Drawing.Point(364, $y)
    $cancel = New-IanitorButton -Text 'Cancel' -Width 90 -Height 30; $cancel.Location = New-Object System.Drawing.Point(266, $y)
    $ok.Add_Click({ $dlg.DialogResult = 'OK'; $dlg.Close() }.GetNewClosure())
    $cancel.Add_Click({ $dlg.DialogResult = 'Cancel'; $dlg.Close() }.GetNewClosure())
    $dlg.Controls.Add($ok); $dlg.Controls.Add($cancel); $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    $dlg.ClientSize = New-Object System.Drawing.Size(480, ($y + 44))
    $r = $dlg.ShowDialog($form)
    return ($r -eq 'OK' -and $tb.Text.Trim() -eq $want)
}

function Invoke-AuAction([string]$action, $acct) {
    if ($action -eq 'blank' -and $acct.MsLinked) { Set-AuStatus $AuMsText 'bad'; return }   # 311: never for a Microsoft account
    $here = 'This changes the Windows installation on ' + $script:AuRoot + '.'
    $nm = $acct.Name
    if ($action -eq 'blank') {
        $w = $here + ' ' + ($AuBlankWarn -f $nm)
        $q = 'Type the account name to confirm:'
    } else {
        $w = ''
        $what = $(if ($action -eq 'unlock') { "Unlock the account '$nm' so it can sign in again." } else { "Enable the account '$nm' so it can be used to sign in." })
        $q = $here + ' ' + $what + ' A copy of the account file is saved first. Type the account name to confirm:'
    }
    if (-not (Confirm-Type $q $acct.Name $w)) {
        Set-AuStatus 'Cancelled. Nothing was changed.' 'dim'; return
    }
    # 310: then, before the write, a saved session (Fast startup / Hibernate) is discarded, or nothing is written.
    # Asked after the typed confirm, so the session is never thrown away for a change that is then cancelled.
    if (-not (Confirm-IanitorSavedSession -Root $script:AuRoot -Owner $form)) {
        Set-AuStatus 'Cancelled. This Windows still has a saved session (Fast startup or hibernation), so nothing was changed.' 'dim'; Update-AuBanner; return
    }
    try {
        Open-Hive $script:AuSam
        $users = Open-Users; $live = @(Get-Accounts $users) | Where-Object { $_.Rid -eq $acct.Rid } | Select-Object -First 1
        if ($null -eq $live) { throw 'That account is gone. Look at the list again.' }
        switch ($action) {
            'blank'  { Set-BlankPassword $live }
            'unlock' { Clear-AcbBit $live $ACB_AUTOLOCK }
            'enable' { Clear-AcbBit $live $ACB_DISABLED }
        }
        $bak = Save-Hive $script:AuSam
        $done = switch ($action) {
            'blank'  { "Done. The password of '" + $acct.Name + "' is now blank. A copy of the old account file is saved as " + (Split-Path -Leaf $bak) + " in the same folder." }
            'unlock' { "Done. '" + $acct.Name + "' is unlocked." }
            'enable' { "Done. '" + $acct.Name + "' is enabled." }
        }
        Set-AuStatus $done 'good'
    } catch { Set-AuStatus ('Failed: ' + $_.Exception.Message) 'bad' }
    Load-Accounts $script:AuSam
    Update-AuBanner
}

function Update-AuSelection {
    $script:AuActions.Controls.Clear()
    $a = $script:AuAccts | Where-Object { $_.Rid -eq $script:AuSelRid } | Select-Object -First 1
    if ($null -eq $a) { $script:AuDetail.Text = 'Select an account above.'; return }
    $script:AuDetail.Text = ('{0}  -  {1}' -f $a.Name, (Format-AcctState $a))
    $mk = {
        param($text, $act, $a)   # $a too: GetNewClosure keeps only this block's own variables
        $b = New-IanitorButton -Text $text -Width 150 -Height 30; $b.Margin = New-Object System.Windows.Forms.Padding(2, 2, 6, 2)
        $b.Add_Click({ Invoke-AuAction $act $a }.GetNewClosure()); return $b
    }
    if ($a.MsLinked) {
        # 311: no Blank for a Microsoft account; the card says why. Offer the way in instead.
        $adm = $script:AuAccts | Where-Object { $_.Rid -eq 500 } | Select-Object -First 1
        if ($adm) {
            $g = New-IanitorButton -Text 'Go to Administrator' -Width 170 -Height 30; $g.Margin = New-Object System.Windows.Forms.Padding(2, 2, 6, 2)
            $g.Add_Click({ $script:AuSelRid = [uint32]500; Update-AuSelection })
            $script:AuActions.Controls.Add($g)
        }
    } else {
        $script:AuActions.Controls.Add((& $mk 'Blank password' 'blank' $a))
    }
    if ($a.Locked) { $script:AuActions.Controls.Add((& $mk 'Unlock' 'unlock' $a)) }
    if ($a.Disabled) { $script:AuActions.Controls.Add((& $mk 'Enable' 'enable' $a)) }
}

function Load-Accounts([string]$samPath) {
    $script:AuList.Controls.Clear(); $script:AuAccts = @()
    try { $script:AuAccts = Get-AuAccounts $samPath; $script:AuSam = $samPath }
    catch {
        $script:AuWhere.Text = $_.Exception.Message; $script:AuWhere.ForeColor = $IanitorTheme.Warn
        Set-AuLayout; Update-AuSelection; return
    }
    if (@($script:AuAccts).Count -eq 0) { $script:AuList.Controls.Add((New-IanitorLabel -Text 'No local accounts found in this Windows.' -Dim)); return }
    $hasMs = [bool](@($script:AuAccts | Where-Object { $_.MsLinked }).Count)
    $cw = [Math]::Max(280, $script:AuList.ClientSize.Width - 28)
    foreach ($a in $script:AuAccts) {
        $isMs = [bool]$a.MsLinked
        $card = New-IanitorCard -Width $cw -Height $(if ($isMs) { 104 } else { 58 })
        $nm = New-IanitorLabel -Text $a.Name -Heading
        $nm.Location = New-Object System.Drawing.Point(14, 8); $card.Controls.Add($nm)
        $st = New-IanitorLabel -Text (Format-AcctState $a) -Dim
        if ($a.Disabled -or $a.Locked -or $a.Blank) { $st.ForeColor = $IanitorTheme.Amber }
        $st.Location = New-Object System.Drawing.Point(14, 32); $card.Controls.Add($st)
        # VM 1 Dec 14:45: a GetNewClosure() block set $script:AuSelRid in ITS OWN module scope, so a click selected
        # nothing. The RID rides on each control's Tag and a plain block (script scope) reads it from $this.
        $card.Tag = $a.Rid; $nm.Tag = $a.Rid; $st.Tag = $a.Rid
        $onClick = { $script:AuSelRid = $this.Tag; Update-AuSelection }
        $card.Add_Click($onClick); $nm.Add_Click($onClick); $st.Add_Click($onClick)
        if ($isMs) {
            # 311: plain words instead of Blank
            $ms = New-IanitorLabel -Text $AuMsText; $ms.ForeColor = $IanitorTheme.Amber
            $ms.MaximumSize = New-Object System.Drawing.Size(($cw - 30), 0); $ms.Location = New-Object System.Drawing.Point(14, 56)
            $ms.Tag = $a.Rid; $ms.Add_Click($onClick); $card.Controls.Add($ms)
            $card.Height = [Math]::Max(58, $ms.Bottom + 10)
        }
        if ($a.Rid -eq 500 -and $a.Disabled -and $hasMs) {
            # 311: the way in for a Microsoft-account PC, one press away
            $en = New-IanitorButton -Text 'Enable' -Width 110 -Height 30
            $en.Location = New-Object System.Drawing.Point(($cw - 126), 14); $en.Tag = $a.Rid
            $en.Add_Click({ $script:AuSelRid = $this.Tag; Update-AuSelection
                $x = $script:AuAccts | Where-Object { $_.Rid -eq 500 } | Select-Object -First 1
                if ($x) { Invoke-AuAction 'enable' $x } })
            $card.Controls.Add($en)
        }
        $card.Cursor = 'Hand'
        $script:AuList.Controls.Add($card)
    }
    Update-AuSelection
}

function Update-AuBanner {
    # 310: the red saved-session banner for the chosen Windows (gone once the session is discarded)
    if ($script:AuBanner) { $root.Controls.Remove($script:AuBanner); $script:AuBanner.Dispose(); $script:AuBanner = $null }
    if ($script:AuRoot) {
        $b = New-IanitorSavedSessionBanner -Root $script:AuRoot -Width 700
        if ($b) { $script:AuBanner = $b; $root.Controls.Add($b) }
    }
    Set-AuLayout
}

function Load-Install($inst) {
    $script:AuWhere.Text = 'Windows on ' + $inst.Drive + ' - ' + $inst.Sam; $script:AuWhere.ForeColor = $IanitorTheme.TextDim
    $script:AuRoot = $inst.Drive; $script:AuSelRid = $null
    Update-AuBanner
    Load-Accounts $inst.Sam
}

$installs = Find-WindowsInstalls
if (@($installs).Count -eq 0) {
    $script:AuWhere.Text = 'No installed Windows found on the disks. If a disk is locked by BitLocker, unlock it first: open Unlock BitLocker in the IanitorPE menu. Then open this tool again.'
} else {
    if (@($installs).Count -gt 1) {
        foreach ($inst in $installs) {
            $b = New-IanitorButton -Text ('Windows on ' + $inst.Drive) -Width 170 -Height 28
            $b.Margin = New-Object System.Windows.Forms.Padding(0, 0, 8, 0)
            $b.Add_Click({ Load-Install $inst }.GetNewClosure()); $script:AuDisks.Controls.Add($b)
        }
        $script:AuDisks.Visible = $true
    }
    Set-AuLayout
    Load-Install $installs[0]
}

$closeBtn = New-IanitorButton -Text 'Close' -Width 100 -Height 30
$closeBtn.Location = New-Object System.Drawing.Point(632, 10); $closeBtn.Anchor = 'Top,Right'
$closeBtn.Add_Click({ $form.Close() }.GetNewClosure()); $root.Controls.Add($closeBtn); $closeBtn.BringToFront()

if ($SelectRid) { $script:AuSelRid = [uint32]$SelectRid; Update-AuSelection }

# an error in the window is logged and shown in the status line, never in .NET's own box (IanitorCommon.ps1)
Register-IanitorErrorCatch -Tool 'accountunlock' -Form $form -RenderPng $RenderPng -OnError { param($t) Set-AuStatus $t 'bad' }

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
