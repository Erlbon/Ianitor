<#
  Test-TableBackup.ps1 - host tests for Disks' partition-table backup (536A-540A) over the shared helper
  owntools\IanitorPartBackup.ps1 (the Copy to a new disk session's module).

    powershell -NoProfile -ExecutionPolicy Bypass -File tests\probe\Test-TableBackup.ps1 [-Keep] [-RenderDir <dir>]

  Works on image files in a fresh folder under the system temp folder only: the VM round's 64 MiB GPT disk
  (New-ProbeVhd.ps1, without its VHD footer) stands in for a disk. No real disk is read or changed: every change goes
  through the -FakeDisks refusal. Prints OK/FAIL per case; exit code = number of failures. ASCII only.
#>
param([switch]$Keep, [string]$RenderDir)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$own = Join-Path $repo 'owntools'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
. (Join-Path $own 'IanitorTheme.ps1'); . (Join-Path $own 'IanitorCommon.ps1'); . (Join-Path $own 'IanitorDisks.ps1')

$fails = 0
function Check([string]$Name, [bool]$Ok, [string]$Got = '') {
    if ($Ok) { Write-Host ('OK   ' + $Name) } else { Write-Host ('FAIL ' + $Name + '  got: ' + $Got); $script:fails++ }
}
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('ianitor-tblbak-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $tmp | Out-Null
if (-not $RenderDir) { $RenderDir = $tmp }
# a -RenderDir that does not exist yet is made here: the renders failed with GDI+'s "generic error" on 5.1 (PowerShell
# 7 names the cause: the folder was missing)
New-Item -ItemType Directory -Force -Path $RenderDir | Out-Null

Check 'the helper is loaded by IanitorDisks.ps1' ([bool](Get-Command Backup-IanitorPartTable -ErrorAction SilentlyContinue)) ''

# the disk: the VM round's GPT image without the 512-byte VHD footer
$vhd = Join-Path $tmp 'disk.vhd'
$null = & (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'New-ProbeVhd.ps1') -Out $vhd
$img = Join-Path $tmp 'disk9.img'
$fs = [System.IO.File]::OpenRead($vhd); $out = [System.IO.File]::Create($img)
$buf = New-Object byte[] (64 * 1048576); $n = $fs.Read($buf, 0, $buf.Length); $out.Write($buf, 0, $n); $out.Close(); $fs.Close()
$hashBefore = (Get-FileHash -LiteralPath $img).Hash

# stubs: no stick, a recorded confirm that answers $script:Answer
function Get-DmStickLetter { return '' }
$script:Asked = @(); $script:Answer = $false
function Show-DmConfirm { param([string]$Title, [string[]]$Lines, [string]$TypeToConfirm, [string]$OkText = 'Proceed', [switch]$CancelDefault)
    $script:Asked += , @{ Title = $Title; Lines = $Lines; Ok = $OkText; CancelDefault = [bool]$CancelDefault }; return $script:Answer }
$script:DmFake = 'test'; $script:Ran = 0
$bak = Join-Path $tmp 'backups'
$disk = [pscustomobject]@{ Number = 9; Name = 'Test disk'; Size = [uint64](64 * 1048576); Serial = 'FAKE'; BusType = 'File'; Partitions = @(); ImagePath = $img }

# 539A: no stick and no folder yet
$script:DmBackupDir = ''
Check 'confirm line, no stick: a folder you pick' ((Get-DmBackupLine) -like '*to a folder you pick*') (Get-DmBackupLine)
$script:DmConfirmPng = 'x'   # makes Select-DmBackupDir answer "none chosen" instead of opening the picker
$r = Invoke-DmTableChange -Action { $script:Ran = 1 } -OkMsg 'done' -Disk $disk -Reason 'Disks: Delete partition 2'
$script:DmConfirmPng = $null
$a = $script:Asked[-1]
Check '538A: no folder -> the dialog' ($a.Title -eq 'No backup of the partition table' -and $a.Lines[0] -like 'Disk 9: the partition table could not be saved (No folder was chosen for it).') ($a.Lines -join ' | ')
Check '538A: Cancel is the default button' ($a.CancelDefault -and $a.Ok -eq 'Continue without backup') ''
Check '538A: Cancel -> nothing done' (-not $r.Ok -and $r.Msg -eq 'Cancelled: nothing was changed.' -and $script:Ran -eq 0) $r.Msg

# 536A: with a folder, always a backup, named in the status line
$script:DmBackupDir = $bak
Check 'confirm line names the folder' ((Get-DmBackupLine) -eq ('The partition table is saved first, to ' + $bak + '.')) (Get-DmBackupLine)
$nAsk = $script:Asked.Count
$r = Invoke-DmTableChange -Action { $script:Ran = 1 } -OkMsg 'done' -Disk $disk -Reason 'Disks: Delete partition 2'
Check '536A: saved without asking' ($script:Asked.Count -eq $nAsk) ''
Check '536A: status names the backup, then the (refused) change' ($r.Msg -match '^Table saved \(\d{8}-\d{6}-disk-1\)\. Test disks: nothing was changed\.$') $r.Msg
Check 'test disks: the change itself never ran' ($script:Ran -eq 0) ''
$folders = @(Get-ChildItem -LiteralPath $bak -Directory)
Check 'one backup folder' ($folders.Count -eq 1) ([string]$folders.Count)
if ($folders.Count) {
    $info = Get-Content -LiteralPath (Join-Path $folders[0].FullName 'info.json') -Raw | ConvertFrom-Json
    Check 'backup: GPT, both table areas, the reason' ($info.Style -eq 'GPT' -and @($info.Restore).Count -eq 2 -and $info.Reason -eq 'Disks: Delete partition 2') ($info.Style + ' ' + @($info.Restore).Count)
    Check 'backup intact' ((Test-IanitorPartBackup -Folder $folders[0].FullName).Ok) ''
}
Check 'the disk image is unchanged' ((Get-FileHash -LiteralPath $img).Hash -eq $hashBefore) ''

# 538A: the helper fails (the image is gone): asked; Go on -> the change goes ahead with "No table backup."
$gone = [pscustomobject]@{ Number = 9; Name = 'Test disk'; Size = [uint64](64 * 1048576); Serial = 'FAKE'; Partitions = @(); ImagePath = (Join-Path $tmp 'missing.img') }
$script:Answer = $true
$r = Invoke-DmTableChange -Action { $script:Ran = 1 } -OkMsg 'done' -Disk $gone -Reason 'Disks: New partition'
$a = $script:Asked[-1]
Check '538A: helper failure -> its message in the dialog' ($a.Lines[0] -like 'Disk 9: the partition table could not be saved (*' -and $a.Lines[0] -notlike '*NOT saved*') $a.Lines[0]
Check '538A: Go on -> "No table backup." in the status' ($r.Msg -eq 'No table backup. Test disks: nothing was changed.') $r.Msg
$script:Answer = $false

# 540A: the restore list
Start-Sleep -Milliseconds 1100   # backup folders are named to the second
$null = Backup-IanitorPartTable -Path $img -OutDir $bak -Reason 'Disks: Resize partition 1'
$list = @(Get-DmRestoreList $disk)
Check '540A: both backups of this disk, newest first' ($list.Count -eq 2 -and $list[0].Reason -eq 'Disks: Resize partition 1') ([string]$list.Count)
Check '540A: a row reads date, reason, style' ((Format-DmBackupItem $list[1]) -match '^\d{1,2} [A-Z][a-z]{2} \d\d:\d\d  before "Delete partition 2"  GPT$') (Format-DmBackupItem $list[1])
$other = [pscustomobject]@{ Number = 3; Name = 'Other'; Size = [uint64](64 * 1048576); Serial = 'S123'; Partitions = @(); ImagePath = '' }
Check '540A: another disk (other serial) sees none of them' (@(Get-DmRestoreList $other).Count -eq 0) ''

# source checks: Format gets no backup (537B), the four table changes do
$src = Get-Content -LiteralPath (Join-Path $own 'IanitorDisks.ps1') -Raw
Check '537B: the four table changes (Initialise x2) go through Invoke-DmTableChange' (([regex]::Matches($src, 'Invoke-DmTableChange -Action')).Count -eq 5) ([string]([regex]::Matches($src, 'Invoke-DmTableChange -Action')).Count)

# 560A: a disk with no serial: only the newest backup of its model and size, confirmed by typing the size
$ns = [pscustomobject]@{ Number = 4; Name = 'image file disk9.img'; Size = [uint64](64 * 1048576); Serial = ''; BusType = 'USB'; Partitions = @(); ImagePath = '' }
$nl = @(Get-DmRestoreList $ns)
Check '560A: no serial -> the newest backup only' ($nl.Count -eq 1 -and $nl[0].Reason -eq 'Disks: Resize partition 1') ([string]$nl.Count)
$ns2 = [pscustomobject]@{ Number = 4; Name = 'Another model'; Size = [uint64](64 * 1048576); Serial = ''; Partitions = @(); ImagePath = '' }
Check '557A: another model sees none' (@(Get-DmRestoreList $ns2).Count -eq 0) ''
$script:DmIsAdmin = $true; $script:StatusSeen = ''
function Set-DmStatus { param([string]$Text, [switch]$Bad, [switch]$Good) $script:StatusSeen = $Text }
$script:DmConfirmPng = (Join-Path $tmp 'ns.png')   # the pick dialog is drawn and answers the newest
Invoke-DmRestoreTable $ns
$script:DmConfirmPng = $null
$a = $script:Asked[-1]
Check '560A: no-serial restore confirm asks for the size' ($a.Title -eq 'Restore partition table' -and @($a.Lines | Where-Object { $_ -like 'This disk reports no serial.*64 MB*' -or $_ -like 'This disk reports no serial.*0.06 GB*' }).Count -eq 1) ($a.Lines -join ' | ')
Check '560A: no Disks backup line before a restore (the helper saves it)' (@($a.Lines | Where-Object { $_ -like 'The partition table is saved first*' }).Count -eq 0 -and @($a.Lines | Where-Object { $_ -like 'The table as it is now is saved first*' }).Count -eq 1) ($a.Lines -join ' | ')
$fmt = $src.Substring($src.IndexOf("-Text 'Format...'"), 2600); $fmt = $fmt.Substring(0, $fmt.IndexOf("-Text 'Resize...'"))
Check '537B: Format has no backup' ($fmt -notmatch 'Get-DmBackupLine|Invoke-DmTableChange') ''
$e = $null; $null = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $own 'IanitorDisks.ps1'), [ref]$null, [ref]$e)
Check 'IanitorDisks.ps1 parses' (@($e).Count -eq 0) ''

# renders through the launcher (its own process, the real dialogs drawn to PNG and answered Cancel)
$fake = @(@{ Number = 9; Name = 'Test disk (image)'; Size = 64 * 1048576; Style = 'GPT'; BusType = 'File'; LargestFree = 20 * 1048576; DiskImage = 'disk9.img'
             Partitions = @(@{ Number = 1; Offset = 1048576; Size = 8 * 1048576; Type = 'Unknown'; GptType = '{0fc63daf-8483-4772-8e79-3d69d8477de4}'; FileSystem = ''; Label = '' },
                            @{ Number = 2; Offset = 9 * 1048576; Size = 16 * 1048576; Type = 'Unknown'; GptType = '{516e7cba-6ecf-11d6-8ff8-00022d09712b}'; FileSystem = ''; Label = '' }) })
$json = Join-Path $tmp 'fake.json'; (ConvertTo-Json -InputObject $fake -Depth 6) | Out-File -FilePath $json -Encoding ASCII
$dm = Join-Path $own 'ianitor-diskman.ps1'
foreach ($c in @(@('delete', '9:1', 'Delete...'), @('format', '9:1', 'Format...'), @('restore', '9:0', 'Restore partition table...'))) {
    $png = Join-Path $RenderDir ('backup-' + $c[0] + '-window.png'); $cpng = Join-Path $RenderDir ('backup-' + $c[0] + '-confirm.png')
    $o = & (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -NoProfile -ExecutionPolicy Bypass -File $dm -FakeDisks $json -RenderPng $png -Select $c[1] -RenderConfirm $cpng -Click $c[2] -BackupDir $bak 2>&1
    $lines = @(); if (Test-Path -LiteralPath ($cpng + '.txt')) { $lines = @(Get-Content -LiteralPath ($cpng + '.txt')); Remove-Item -LiteralPath ($cpng + '.txt') }
    Check ('render ' + $c[0] + ' confirm') (Test-Path -LiteralPath $cpng) ($o -join ' ')
    $has = @($lines | Where-Object { $_ -like 'The partition table is saved first, to *' -or $_ -like 'The table as it is now is saved first*' }).Count -gt 0
    if ($c[0] -eq 'format') { Check '537B: the Format confirm has no backup line' (-not $has) ($lines -join ' | ') }
    else { Check ('536A: the ' + $c[0] + ' confirm has the backup line') $has ($lines -join ' | ') }
    if ($c[0] -eq 'restore') {
        Check '540A: the pick dialog drawn' (Test-Path -LiteralPath ($cpng -replace '\.png$', '-pick.png')) ''
        Check '540A: the pick lists both, newest first' (@($lines | Where-Object { $_ -like 'PICK *' }).Count -eq 2 -and (@($lines | Where-Object { $_ -like 'PICK *' })[0] -like '*Resize partition 1*')) ($lines -join ' | ')
        Check '540A: the restore confirm warns' (@($lines | Where-Object { $_ -like 'WARNING: this writes the partition table only*' }).Count -eq 1) ($lines -join ' | ')
    }
}
Check 'renders changed nothing: still 2 backups, image unchanged' (@(Get-ChildItem -LiteralPath $bak -Directory).Count -eq 2 -and (Get-FileHash -LiteralPath $img).Hash -eq $hashBefore) ''

Write-Host ('failures: ' + $fails)
if ($Keep) { Write-Host ('kept ' + $tmp) } else { Remove-Item -LiteralPath $tmp -Recurse -Force }
exit $fails
