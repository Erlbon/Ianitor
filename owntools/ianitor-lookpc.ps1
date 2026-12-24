<#
  ianitor-lookpc.ps1 - "Look at this PC" (1856B, Erlend 22 Dec 2026): a quick read-only look that points at the tools that
  fit what it finds, for a tech who does not know what is wrong. It changes nothing. It looks for a few common problems
  only (a disk that reports trouble, a disk that is offline, a BitLocker drive that is locked, Windows with crash reports,
  a Windows drive marked "not shut down cleanly"), so "nothing found" never means the PC is fine.

  Usage:
    ianitor-lookpc.ps1                # the window; it looks as soon as it opens, and "Look again" repeats it
    ianitor-lookpc.ps1 -Probe         # no window: the findings as text on the console
    ianitor-lookpc.ps1 -RenderPng <f> # draw the window with sample findings to a PNG and exit (test; reads nothing)

  Ships at X:\Windows\Web\Ianitor\ beside IanitorTheme.ps1 + IanitorCommon.ps1. ASCII only.
#>
[CmdletBinding()]
param([switch]$Probe, [string]$RenderPng)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\IanitorTheme.ps1"
. "$PSScriptRoot\IanitorCommon.ps1"

# what a finding can open: the tool's script beside this one; a tool that reads a key or password from a console gets its own
$LpTools = @{
    disks   = @{ Label = 'Open Disk Generalmajor'; Script = 'ianitor-disks-hardware.ps1' }
    bitlock = @{ Label = 'Open Unlock BitLocker'; Script = 'ianitor-bitlocker.ps1'; Console = $true }
    dumps   = @{ Label = 'Open Minidump reader'; Script = 'ianitor-minidump.ps1' }
    boot    = @{ Label = 'Open Boot repair'; Script = 'ianitor-bootfix.ps1' }
    salvage = @{ Label = 'Open Salvage'; Script = 'ianitor-unformat.ps1' }
}

function Get-LpRoots {
    $out = @()
    foreach ($d in [System.IO.DriveInfo]::GetDrives()) {
        try { if ($d.DriveType -eq 'Network' -or -not $d.IsReady) { continue } } catch { continue }
        $l = $d.Name.Substring(0, 1).ToUpperInvariant()
        if ($l -ne 'X' -and $l -ne 'A' -and $l -ne 'B') { $out += ($l + ':\') }
    }
    return $out
}

function New-LpFinding([string]$Text, [string]$Tool) { [pscustomobject]@{ Text = $Text; Tool = $Tool } }

# Each check is one step with a title for the progress line; one that cannot run costs only itself and is named in the result.
function Get-LpSteps {
    @(
        @{ T = 'disk health'; S = {
            foreach ($pd in @(Get-PhysicalDisk)) {
                if ([string]$pd.HealthStatus -in @('Warning', 'Unhealthy')) {
                    New-LpFinding ('Disk ' + $pd.DeviceId + ' (' + $pd.FriendlyName + ') reports "' + $pd.HealthStatus + '". If it holds files you need, copy the disk to a healthy one first (the Effigi tile).') 'disks'
                }
            } } }
        @{ T = 'offline disks'; S = {
            foreach ($d in @(Get-Disk | Where-Object { $_.IsOffline })) {
                New-LpFinding ('Disk ' + $d.Number + ' is offline, so its files are hidden. Disk Generalmajor can bring it online.') 'disks'
            } } }
        @{ T = 'locked BitLocker drives'; S = {
            foreach ($l in @(Get-IanitorLockedDrives)) {
                New-LpFinding ('Drive ' + $l + ': is locked by BitLocker. Its files cannot be read until it is unlocked.') 'bitlock'
            } } }
        @{ T = 'Windows installs'; S = {
            $found = 0
            foreach ($root in @(Get-LpRoots)) {
                if (-not (Test-Path -LiteralPath (Join-Path $root 'Windows\System32\config\SYSTEM'))) { continue }
                $found++
                $drive = $root.TrimEnd('\')
                $n = @(Get-ChildItem -LiteralPath (Join-Path $root 'Windows\Minidump') -Filter '*.dmp' -File -ErrorAction SilentlyContinue).Count
                if (Test-Path -LiteralPath (Join-Path $root 'Windows\MEMORY.DMP')) { $n++ }
                if ($n) { New-LpFinding ('The Windows on ' + $drive + ' has ' + $n + ' crash report(s). The Minidump reader says what stopped it.') 'dumps' }
                if ((& fsutil.exe dirty query $drive | Out-String) -match 'is Dirty') {
                    New-LpFinding ('Drive ' + $drive + ' is marked "not shut down cleanly". Boot repair can check the disk before it rebuilds the boot files.') 'boot'
                }
            }
            if (-not $found) { New-LpFinding 'No Windows was found on any disk. If a disk was formatted by mistake, Salvage can look for what was on it.' 'salvage' } } }
    )
}

function Invoke-LpLook([scriptblock]$Say) {
    $res = New-Object System.Collections.ArrayList; $skipped = New-Object System.Collections.ArrayList
    foreach ($st in (Get-LpSteps)) {
        if ($Say) { & $Say ('Looking at ' + $st.T + ' ...') }
        try { foreach ($f in @(& $st.S)) { if ($f) { [void]$res.Add($f) } } }
        catch { [void]$skipped.Add(('Could not look at ' + $st.T + ': ' + $_.Exception.Message)) }
    }
    return @{ Findings = @($res); Skipped = @($skipped) }
}

function Get-LpSample {
    @{ Findings = @(
        (New-LpFinding 'Disk 1 (Sample SSD) reports "Warning". If it holds files you need, copy the disk to a healthy one first (the Effigi tile).' 'disks'),
        (New-LpFinding 'Drive D: is locked by BitLocker. Its files cannot be read until it is unlocked.' 'bitlock'),
        (New-LpFinding 'The Windows on C: has 3 crash report(s). The Minidump reader says what stopped it.' 'dumps')); Skipped = @() }
}

if ($Probe) {
    $r = Invoke-LpLook $null
    if (-not $r.Findings.Count) { 'Nothing stands out. This looks for a few common problems only.' }
    foreach ($f in $r.Findings) { $f.Tool + ': ' + $f.Text }
    foreach ($s in $r.Skipped) { $s }
    return
}

$form = New-IanitorForm -Title 'Ianitor - Look at this PC' -Width 720 -Height 560
$form.MinimumSize = New-Object System.Drawing.Size(560, 420)
$page = New-IanitorScrollPage -Form $form; $root = $page.Root

$head = New-IanitorHeader -Text 'Look at this PC'
$head.Location = New-Object System.Drawing.Point(22, 16); $root.Controls.Add($head)
$intro = New-IanitorLabel -Text ('A quick look that only reads. It points at the tools that fit what it finds. It checks a few ' +
    'common problems, so "nothing stands out" does not mean the PC is fine.') -Dim
$intro.MaximumSize = New-Object System.Drawing.Size(660, 0); $intro.Location = New-Object System.Drawing.Point(22, 48)
$root.Controls.Add($intro)

$status = New-IanitorLabel -Text ''; $status.Location = New-Object System.Drawing.Point(22, 92); $root.Controls.Add($status)
$again = New-IanitorButton -Text 'Look again' -Width 130 -Height 30
$again.Location = New-Object System.Drawing.Point(22, 122); $root.Controls.Add($again)
$list = New-IanitorCardList -Y 164; $root.Controls.Add($list)

function Start-LpTool([string]$Id) {
    $t = $LpTools[$Id]; $p = Join-Path $PSScriptRoot $t.Script
    if (-not (Test-Path -LiteralPath $p)) { $status.Text = $t.Label.Replace('Open ', '') + ' is not in this build.'; return }
    $ps = Get-IanitorPsExe
    try {
        if ($t.Console) { Start-Process -FilePath 'cmd.exe' -ArgumentList @('/c', 'start', '"Ianitor"', ('"' + $ps + '"'), '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $p + '"')) | Out-Null }
        else { Start-Process -FilePath $ps -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"' + $p + '"')) | Out-Null }
    } catch { $status.Text = 'Could not open ' + $t.Label.Replace('Open ', '') + ': ' + $_.Exception.Message }
}

function Show-LpResult($R) {
    $list.Controls.Clear()
    foreach ($f in $R.Findings) {
        $card = New-IanitorCard -Width 648 -Height 10
        $txt = New-IanitorLabel -Text $f.Text
        $txt.MaximumSize = New-Object System.Drawing.Size(410, 0); $txt.Location = New-Object System.Drawing.Point(14, 12)
        $card.Controls.Add($txt)
        $b = New-IanitorButton -Text $LpTools[$f.Tool].Label -Width 200 -Height 30
        $b.Location = New-Object System.Drawing.Point(432, 10)
        $b.Add_Click({ Start-LpTool $this.Tag })
        $b.Tag = $f.Tool
        $card.Controls.Add($b)
        $card.Height = [Math]::Max(52, 24 + $txt.PreferredHeight)
        $list.Controls.Add($card)
    }
    foreach ($s in $R.Skipped) {
        $l = New-IanitorLabel -Text $s -Dim; $l.MaximumSize = New-Object System.Drawing.Size(640, 0); $list.Controls.Add($l)
    }
    $status.Text = $(if ($R.Findings.Count) { 'Found ' + $R.Findings.Count + ' thing(s) to look at. Nothing was changed.' } else { 'Nothing stands out. This checks a few common problems only. Nothing was changed.' })
}

function Start-LpLook {
    $again.Enabled = $false; $form.Cursor = 'WaitCursor'; $t0 = Get-Date
    $say = { param($t) $status.Text = $t + ' (' + [int]((Get-Date) - $t0).TotalSeconds + ' s)'; $status.Refresh(); [System.Windows.Forms.Application]::DoEvents() }
    try { Show-LpResult (Invoke-LpLook $say) } finally { $form.Cursor = 'Default'; $again.Enabled = $true }
}
$again.Add_Click({ Start-LpLook })

$closeBtn = Add-IanitorPageFoot -Page $page -Form $form -Credit 'Look at this PC reads only. It does not change the PC, its disks or its Windows.'
Register-IanitorErrorCatch -Tool 'lookpc' -Form $form -RenderPng $RenderPng

if ($RenderPng) {
    $form.ShowInTaskbar = $false; $form.Opacity = 0
    Show-LpResult (Get-LpSample)
    $form.Add_Shown({
        $bmp = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
        $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
        $bmp.Save($RenderPng, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose(); $form.Close()
    }.GetNewClosure())
    [void]$form.ShowDialog(); "wrote $RenderPng"; return
}

$form.Add_Shown({ Start-LpLook })
[void]$form.ShowDialog()
