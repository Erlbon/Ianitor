# test-testdisk-backup.ps1 - TestDisk-I saves the old sector before TestDisk writes, never on the disk being changed, and does
# not write when the save fails. The window's own functions run on mocks and a scratch file; no TestDisk, no disk, no window.
# Exit code = number of failures. ASCII only.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$script:fails = 0
function Check([bool]$Ok, [string]$Name, [string]$Got = '') { if ($Ok) { Write-Host ('OK   ' + $Name) } else { Write-Host ('FAIL ' + $Name + '  ' + $Got); $script:fails++ } }
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('ianitor-t-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
[void](New-Item -ItemType Directory -Path $tmp)
. (Join-Path $repo 'tests\common\TestFunctions.ps1')
$win = Join-Path $repo 'owntools\ianitor-testdisk.ps1'
. ([scriptblock]::Create((Get-IanitorFunctionText -Path $win -Name 'Get-TdBackupDirWhy', 'Get-TdBackupDir', 'Start-TdMend')))
. ([scriptblock]::Create((Get-IanitorFunctionText -Path (Join-Path $repo 'owntools\IanitorTestDisk.ps1') -Name 'Read-TdSector')))
try {
    $script:Test = $false; $script:Auto = $true; $form = $null; $script:BackupDir = ''
    $script:DiskOf = @{ 'E:\same' = 3; 'F:\other' = 4; 'Z:\odd' = -1; '\\srv\share' = $null }
    function Get-TdDiskOfFolder { param([string]$Folder) return $script:DiskOf[$Folder] }
    function Get-TdStick { return $null }
    $script:Td = @{ Cur = [pscustomobject]@{ Kind = 'disk'; Number = 3 } }
    Write-Host '1. The folder'
    Check ((Get-TdBackupDirWhy 'E:\same') -like '*on the disk being changed*') 'a folder on the disk being changed is refused'
    Check ((Get-TdBackupDirWhy 'Z:\odd') -like '*cannot tell which disk*') 'a folder whose disk is unknown is refused'
    Check ((Get-TdBackupDirWhy 'F:\other') -eq '' -and (Get-TdBackupDirWhy '\\srv\share') -eq '') 'another disk and a network folder are fine'
    $script:Picks = 0
    function Select-IanitorFolder { param($Owner, $Title, $Note, [switch]$NoX) $script:Picks++; return '' }
    $script:BackupDir = 'F:\other'
    Check ((Get-TdBackupDir) -eq 'F:\other' -and $script:Picks -eq 0) 'the folder picked before is used again'
    $script:Td.Cur.Number = 4
    Check ((Get-TdBackupDir) -eq '' -and $script:Picks -eq 1) 'but not for a disk that it is on: the picker opens again'

    Write-Host '2. Mend the boot sector on an MBR disk'
    $img = Join-Path $tmp 'disk.img'; $b = New-Object byte[] 5120; for ($n = 1024; $n -lt 1536; $n++) { $b[$n] = 0x41 }; [System.IO.File]::WriteAllBytes($img, $b)
    function Open-PbStream { param($Target) return [System.IO.File]::OpenRead($Target) }
    function Get-TdWriteBusy($P) { return '' }
    function Get-TdCurrentNo($P) { return 1 }
    function Format-IanitorDiskSize($N) { return [string]$N }
    function Show-TdView { }
    function Start-TdRun($Job, $Part) { $script:Runs += $Job }
    function Get-TdBackupDir { return $script:Dir }
    $part = [pscustomobject]@{ Label = ''; Start = [int64]2; Size = [int64]4 }
    $script:Runs = @(); $script:Dir = Join-Path $tmp 'bk'
    $script:Td = @{ Cur = [pscustomobject]@{ Kind = 'image'; Number = 1; Source = $img; Sector = 512 }; Table = 'mbr'; Note = ''; NoteBad = $false; Pending = $null; WentOffline = $false }
    Start-TdMend $part
    $f = [string]$script:Td.Pending.Save
    Check (($script:Runs -join ',') -eq 'mendmbr') 'TestDisk is started' ($script:Runs -join ',')
    Check ((Test-Path -LiteralPath $f -PathType Leaf) -and ([System.IO.File]::ReadAllBytes($f) | Where-Object { $_ -eq 0x41 }).Count -eq 512) 'the old sector is in the file that the result names' $f
    $script:Runs = @(); $script:Td.Pending = $null
    $script:Dir = Join-Path $tmp 'a-file'; [System.IO.File]::WriteAllText($script:Dir, 'x')   # a folder that cannot be made
    Start-TdMend $part
    Check ($script:Runs.Count -eq 0 -and $script:Td.NoteBad -and $script:Td.Note -like 'Nothing was written: the old boot sector could not be saved first*') 'the save failed: TestDisk is not started, and the window says why' $script:Td.Note
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
Write-Host ('failures: ' + $script:fails)
exit $script:fails
