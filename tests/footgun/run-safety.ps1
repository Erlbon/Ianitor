# run-safety.ps1 - tests Get-FgDisks' refusals (253) with the storage cmdlets replaced by stand-ins. No real disk is
# read or written: Get-Disk, Get-Partition, Get-Volume, Get-PhysicalDisk and the stick finder are all faked here.
$ErrorActionPreference = 'Stop'
$here = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'footgun'
. (Join-Path $here 'IanitorWipe.ps1')

# --- stand-ins (functions win over cmdlets of the same name) ---
function Test-FgIsPe { return $true }
function Get-FgPeSourceLetter { return '' }
function Get-FgStickLetters { return @('E') }
function Get-PhysicalDisk { return @() }
function Get-Volume { [CmdletBinding()] param([Parameter(ValueFromPipeline = $true)]$InputObject) process { throw 'no volume (test)' } }
function New-TestDisk($N, $Style, $Parts, $Serial = 'SER0000' , $Uid = 'UID') {
    [pscustomobject]@{ Number = $N; PartitionStyle = $Style; NumberOfPartitions = $Parts; IsBoot = $false; IsSystem = $false
        BusType = 'USB'; Size = [uint64]64GB; SerialNumber = $Serial; FriendlyName = ('Test disk ' + $N); LogicalSectorSize = 512
        UniqueId = $Uid; Location = 'test'; OperationalStatus = 'Online'; IsReadOnly = $false }
}
$script:TestDisks = @(
    (New-TestDisk 0 'GPT' 1),             # the stick: its partition list fails to read (the 253 case)
    (New-TestDisk 1 'GPT' 1),             # an ordinary disk
    (New-TestDisk 2 'RAW' 0),             # a blank disk: "none found" is not a failure
    (New-TestDisk 3 'MBR' 2 '' ''),       # partitions fail to read, not the stick: refused all the same; weak id
    (New-TestDisk 4 'GPT' 1)              # the stick by NUMBER only: its letter is not in its own list (stale)
)
function Get-Disk { [CmdletBinding()] param() return $script:TestDisks }
function Get-Partition {
    [CmdletBinding()] param($DiskNumber = $null, $DriveLetter = $null)
    if ($DriveLetter) {
        if ($DriveLetter -eq 'E') { return @([pscustomobject]@{ DiskNumber = 4; PartitionNumber = 1; DriveLetter = 'E'; Size = 1GB; Offset = 1MB; Type = 'Basic' }) }
        throw 'no such letter (test)'
    }
    switch ([int]$DiskNumber) {
        0 { throw 'The device is not ready (test)' }
        1 { return @([pscustomobject]@{ DiskNumber = 1; PartitionNumber = 1; DriveLetter = 'F'; Size = 60GB; Offset = 1MB; Type = 'Basic' }) }
        2 { throw 'No MSFT_Partition objects found (test)' }
        3 { throw 'The device is not ready (test)' }
        4 { return @([pscustomobject]@{ DiskNumber = 4; PartitionNumber = 1; DriveLetter = [char]0; Size = 1GB; Offset = 1MB; Type = 'Basic' }) }
    }
}

$disks = @(Get-FgDisks -NoProbe -NoHive)
$fail = 0
function Check([string]$Name, [bool]$Ok, [string]$Detail = '') {
    if (-not $Ok) { $script:fail++ }
    '{0,-4} {1}  {2}' -f $(if ($Ok) { 'PASS' } else { 'FAIL' }), $Name, $Detail
}
function Refusals($N) { return @(($disks | Where-Object { $_.Number -eq $N }).Refuse) }
Check 'disk 0 (partitions unreadable) is refused' ((Refusals 0).Count -gt 0) ((Refusals 0) -join ' | ')
Check 'disk 0 refusal names the unreadable partitions' (((Refusals 0) -join ' ') -match 'could not be read')
Check 'disk 1 (ordinary) is not refused' ((Refusals 1).Count -eq 0) ((Refusals 1) -join ' | ')
Check 'disk 1 layout has number, offset and size' (($disks | Where-Object { $_.Number -eq 1 }).Layout -eq ('GPT|1@1048576+' + [string][uint64]60GB))
Check 'disk 2 (blank RAW) is not refused' ((Refusals 2).Count -eq 0) ((Refusals 2) -join ' | ')
Check 'disk 3 (unreadable, not the stick) is refused' ((Refusals 3).Count -gt 0) ((Refusals 3) -join ' | ')
Check 'disk 3 (no serial, no unique id) is marked weak' ([bool]($disks | Where-Object { $_.Number -eq 3 }).IdWeak)
Check 'disk 4 (stick found by number only) is refused as the stick' (((Refusals 4) -join ' ') -match 'IanitorPE stick') ((Refusals 4) -join ' | ')
if ($fail) { "$fail FAILED"; exit 1 } else { 'ALL PASS' }
