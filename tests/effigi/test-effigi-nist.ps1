<#
  tests\effigi\test-effigi-nist.ps1 - Effigi against NIST's Digital Data Acquisition Tool Specification (2004 draft:
  8 requirements every tool must meet, 18 that apply when a tool offers the feature). Our own host test, "proof 1" of
  decision 2526B: ONE named check per requirement that applies, on IMAGE FILES with planted unreadable spots (ddrescue's
  test mode). Nothing needs elevation, no real disk is opened. Requirements Effigi does not offer are listed as NOT OFFERED.
  Also checks the evidence basics (2527B-2532A): hashes of every every-byte copy, the optional second read, the text
  report, the From disk read-only, zeros in the unreadable spots, hidden space.
  Usage:  & '<repo>\tests\effigi\test-effigi-nist.ps1' -Work '<scratch folder>'
                -Bin '<folder with ddrescue.exe, sgdisk64.exe>' -NtfsBin '<folder with the ntfs-3g tools>' [-Qemu '<qemu-img.exe>']
  -Qemu: with it DI-RO-06 (a converted image holds the same data) runs; without it that check is SKIPped.
  Exit code = number of failures. ASCII only. Runs on Windows PowerShell 5.1 and pwsh 7.
  The scratch folder is deleted at the end when everything passed.

  Layout of the test disk (old.img, 32 MiB, random bytes everywhere, then a GPT with one 12 MiB partition at 1 MiB):
  the bytes outside the partition are random too (the "gap", where lost partitions live), so a copy that left the empty
  space out would be caught.
#>
param([Parameter(Mandatory = $true)][string]$Work, [Parameter(Mandatory = $true)][string]$Bin, [Parameter(Mandatory = $true)][string]$NtfsBin, [string]$Qemu = '')
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$worker = Join-Path $repo 'owntools\IanitorEffigiWorker.ps1'
. (Join-Path $repo 'owntools\IanitorEffigi.ps1')
$script:fails = 0
function Check([string]$what, [bool]$ok) { if ($ok) { Write-Host ('PASS ' + $what) } else { Write-Host ('FAIL ' + $what) -ForegroundColor Red; $script:fails++ } }
function Not-Offered([string]$id, [string]$what) { Write-Host ('NOT OFFERED ' + $id + ' ' + $what) }
function New-Img([string]$p, [long]$size, [int]$fill = -1) {
    $fs = [IO.File]::Create($p)
    try {
        if ($fill -lt 0) { $fs.SetLength($size); return }
        $b = Get-FilledBuf (1MB) ([byte]$fill)
        $left = $size; while ($left -gt 0) { $c = [int][math]::Min([long]$b.Length, $left); $fs.Write($b, 0, $c); $left -= $c }
    } finally { $fs.Close() }
}
function New-RandomImg([string]$p, [long]$size, [int]$seed) {
    $rnd = New-Object Random $seed; $fs = [IO.File]::Create($p)
    try { $b = New-Object byte[] (1MB); $left = $size; while ($left -gt 0) { $rnd.NextBytes($b); $c = [int][math]::Min([long]$b.Length, $left); $fs.Write($b, 0, $c); $left -= $c } } finally { $fs.Close() }
}
function Get-RangeHash([string]$p, [long]$off, [long]$len, [string]$alg = 'SHA256') {
    $fs = [IO.File]::Open($p, 'Open', 'Read', 'ReadWrite'); $h = [Security.Cryptography.HashAlgorithm]::Create($alg)
    try {
        $fs.Position = $off; $buf = New-Object byte[] (4MB); $left = $len
        while ($left -gt 0) { $n = $fs.Read($buf, 0, [int][math]::Min([long]$buf.Length, $left)); if ($n -le 0) { break }; [void]$h.TransformBlock($buf, 0, $n, $null, 0); $left -= $n }
        [void]$h.TransformFinalBlock((New-Object byte[] 0), 0, 0)
        return ([BitConverter]::ToString($h.Hash) -replace '-', '')
    } finally { $fs.Close() }
}
function Get-FilledBuf([int]$n, [byte]$v) {
    # a buffer of n bytes all v, made by doubling (a byte-by-byte PowerShell loop over megabytes takes minutes)
    $b = New-Object byte[] $n; if ($v -eq 0 -or $n -eq 0) { return ,$b }
    $b[0] = $v; $f = 1
    while ($f -lt $n) { $c = [math]::Min($f, $n - $f); [Buffer]::BlockCopy($b, 0, $b, $f, $c); $f += $c }
    return ,$b
}
function Test-AllByte([string]$p, [long]$off, [long]$len, [byte]$v) {
    # every byte of the range is v: the range's hash equals the hash of the same number of v bytes
    $ref = [Security.Cryptography.SHA256]::Create(); $buf = Get-FilledBuf (1MB) $v; $left = $len
    while ($left -gt 0) { $c = [int][math]::Min([long]$buf.Length, $left); [void]$ref.TransformBlock($buf, 0, $c, $null, 0); $left -= $c }
    [void]$ref.TransformFinalBlock((New-Object byte[] 0), 0, 0)
    return ((Get-RangeHash $p $off $len) -eq ([BitConverter]::ToString($ref.Hash) -replace '-', ''))
}
function Sg([string[]]$a, [string]$img) { return (Invoke-EfNative (Join-Path $Bin 'sgdisk64.exe') ($a + @(Split-Path -Leaf $img)) (Split-Path -Parent $img)) }
function Start-Worker([hashtable]$job, [string]$name) {
    $jf = Join-Path $w ($name + '.json')
    [IO.File]::WriteAllText($jf, ($job | ConvertTo-Json -Depth 4), (New-Object Text.ASCIIEncoding))
    $p = Start-Process -FilePath (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $worker + '"'), '-Job', ('"' + $jf + '"')) -WindowStyle Hidden -PassThru
    $p.WaitForExit()
    return (Get-St $job.StatusPath)
}
function Get-St([string]$f) { try { return (Get-Content -LiteralPath $f -Raw | ConvertFrom-Json) } catch { return $null } }
function New-Job([hashtable]$more) {
    $j = @{ OldNumber = 1; NewNumber = 2; CopiesRoot = $copies; Bin = $Bin; NtfsBin = $NtfsBin; StatusPath = (Join-Path $w ('st-' + [guid]::NewGuid().ToString('N').Substring(0, 6) + '.json')); StopPath = $stop
            FakeJson = $fake; FakeVolumes = $fakeVol; TimeoutSec = 0; EveryByte = $true }
    foreach ($k in $more.Keys) { $j[$k] = $more[$k] }
    return $j
}
function Write-Map([string]$f, [string[]]$lines) { [IO.File]::WriteAllLines($f, [string[]](@('# test map', '0x0 + 1') + $lines), (New-Object Text.ASCIIEncoding)) }
function Get-Report([string]$folder) { $f = @(Get-ChildItem -LiteralPath $folder -Filter 'effigi-report-*.txt' -ErrorAction SilentlyContinue | Sort-Object Name -Descending)[0]; if ($f) { return [IO.File]::ReadAllText($f.FullName) }; return '' }

$w = Join-Path $Work ('effigi-nist-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Force -Path $w | Out-Null
Write-Host ('work: ' + $w)
$tools = Get-EffigiTools -Bin $Bin -NtfsBin $NtfsBin
Check ('0 tools found') ($tools.Ok)
$MiB = [long]1MB

# ---- the test disks
$old = Join-Path $w 'old.img'; New-RandomImg $old (32 * $MiB) 2004
$x = Sg @('-o', '-n', '1:2048:+12M', '-t', '1:8300') $old
if ($x.Code -ne 0) { throw ('sgdisk could not make old.img: ' + $x.Text) }
$oldSize = (Get-Item $old).Length
$oldSha = Get-RangeHash $old 0 $oldSize; $oldMd5 = Get-RangeHash $old 0 $oldSize 'MD5'
foreach ($n in @('new.img', 'new3.img', 'new4.img', 'new5.img', 'new6.img', 'new7.img', 'new8.img')) { New-Img (Join-Path $w $n) (48 * $MiB) 0x33 }   # 0x33 everywhere: what is not written stays 0x33
New-Img (Join-Path $w 'small.img') (24 * $MiB) 0x33
$fake = Join-Path $w 'disks.json'
@(
    @{ Number = 1; Model = 'Old Disk WD10'; Serial = 'WD-OLD123456'; Image = 'old.img'; Bus = 'SATA' },
    @{ Number = 2; Model = 'New Disk SSD'; Serial = 'S5NEW987654'; Image = 'new.img' },
    @{ Number = 3; Model = 'Third Disk'; Serial = 'S5THR333444'; Image = 'new3.img' },
    @{ Number = 4; Model = 'Fourth Disk'; Serial = 'S5FOU444555'; Image = 'new4.img' },
    @{ Number = 5; Model = 'Fifth Disk'; Serial = 'S5FIV555666'; Image = 'new5.img' },
    @{ Number = 6; Model = 'Sixth Disk'; Serial = 'S5SIX666777'; Image = 'new6.img' },
    @{ Number = 7; Model = 'Seventh Disk'; Serial = 'S5SEV777888'; Image = 'new7.img' },
    @{ Number = 8; Model = 'Eighth Disk'; Serial = 'S5EIG888999'; Image = 'new8.img' },
    @{ Number = 9; Model = 'Small Disk'; Serial = 'S5SML999000'; Image = 'small.img' },
    @{ Number = 11; Model = 'HPA Disk WD10'; Serial = 'WD-HPA000111'; Image = 'old.img'; Bus = 'SATA'; Hpa = @{ User = 65536; Native = 131072 } },
    @{ Number = 12; Model = 'DCO Disk WD10'; Serial = 'WD-DCO000222'; Image = 'old.img'; Bus = 'SATA'; Dco = 262144 },
    @{ Number = 13; Model = 'Healthy Disk WD10'; Serial = 'WD-HEA000333'; Image = 'old.img'; Bus = 'SATA'; Healthy = $true },
    @{ Number = 14; Model = 'USB Box'; Serial = 'USB000444'; Image = 'old.img'; Bus = 'USB' },
    @{ Number = 25; Model = 'Last Numbered Disk'; Serial = 'LAST000555'; Image = 'old.img'; Bus = 'NVMe' }
) | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $fake -Encoding Ascii
$fakeVol = Join-Path $w 'volumes.json'
@(
    @{ Letter = 'E'; Label = 'Backup'; FileSystem = 'NTFS'; Size = 2TB; Free = 1TB; DiskNumbers = @(90); Root = 'vol-e' },
    @{ Letter = 'F'; Label = 'Tiny'; FileSystem = 'NTFS'; Size = 100MB; Free = 1MB; DiskNumbers = @(91); Root = 'vol-f' }
) | ConvertTo-Json | Set-Content -LiteralPath $fakeVol -Encoding Ascii
$volE = Join-Path $w 'vol-e'; $volF = Join-Path $w 'vol-f'
New-Item -ItemType Directory -Force -Path $volE | Out-Null; New-Item -ItemType Directory -Force -Path $volF | Out-Null
$copies = Join-Path $w 'copies'; $stop = Join-Path $w 'stop.flag'
$disks = @(Get-EffigiDisks -FakeJson $fake)
$o = @($disks | Where-Object Number -eq 1)[0]
Check ('0b test disk read: GPT, 1 partition') ($o.Style -eq 'GPT' -and @($o.Partitions).Count -eq 1)

# ============================================================================
# THE 8 REQUIREMENTS EVERY TOOL MUST MEET
# ============================================================================

# ---- DI-RM-01: acquire through every interface the tool can see
$ifaces = @($disks | Where-Object { $_.Number -in @(1, 13, 14, 25) })
$allFrom = (@($ifaces | Where-Object { @(Test-EffigiOldDisk $_).Count -eq 0 }).Count -eq 4)
Check ('DI-RM-01 a SATA, a USB, an NVMe disk and disk number 25 are all offered as the From disk (' + @($ifaces | ForEach-Object { $_.Bus }) -join ',' + ')') $allFrom
Write-Host 'NOTE DI-RM-01: a disk numbered above 25 is refused (a known gap, on the roadmap)'

# ---- the main run: disk to disk, every byte, second read asked for, notes written
$notes = 'Case 4711. Handed in by Ola Nordmann on 9 Dec 2026. Disk came out of a PC that would not start.'
$jA = New-Job @{ NewNumber = 2; Verify = $true; Notes = $notes }
$sA = Start-Worker $jA 'job-A'
$fA = [string]$sA.Folder
$repA = Get-Report $fA
Check ('4 run A (disk to disk, every byte): state ' + $sA.State + ' - ' + $sA.Message) ($sA.State -eq 'done')
$newA = Join-Path $w 'new.img'

# ---- DI-RM-02: make a clone, an image, or either
Check 'DI-RM-02a a clone (disk to disk) was made' ($sA.State -eq 'done' -and (Get-RangeHash $newA 0 $oldSize) -eq $oldSha)

# ---- DI-RM-03: work in at least one environment
$psExe = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
$allOk = $true
foreach ($f in @('owntools\IanitorEffigi.ps1', 'owntools\IanitorEffigiFormats.ps1', 'owntools\IanitorEffigiWorker.ps1', 'owntools\ianitor-effigi.ps1', 'footgun\IanitorWipe.ps1')) {
    $txt = [IO.File]::ReadAllText((Join-Path $repo $f))
    $e = $null; [void][System.Management.Automation.Language.Parser]::ParseInput($txt, [ref]$null, [ref]$e)
    if ($e.Count -or $txt -match '[^\x00-\x7F]') { $allOk = $false }
}
Check 'DI-RM-03 the environment is IanitorPE (Windows PowerShell 5.1): the four scripts are ASCII and parse; the worker just ran' ($allOk -and $sA.State -eq 'done')

# ---- DI-RM-04: all visible sectors acquired (the gap and the empty space too)
Check ('DI-RM-04 every byte of the From disk is on the To disk, also the gap between and after the partitions (' + $oldSize + ' bytes)') ((Get-RangeHash $newA 0 $oldSize) -eq $oldSha)

# ---- DI-RM-05: hidden sectors: found, reported, an HPA unhidden first, a DCO warned about
$d11 = @(Get-EffigiDisks -FakeJson $fake | Where-Object Number -eq 11)[0]; $h11 = Get-EffigiHidden $d11
$d12 = @(Get-EffigiDisks -FakeJson $fake | Where-Object Number -eq 12)[0]; $h12 = Get-EffigiHidden $d12
$d13 = @(Get-EffigiDisks -FakeJson $fake | Where-Object Number -eq 13)[0]; $h13 = Get-EffigiHidden $d13
$d14 = @(Get-EffigiDisks -FakeJson $fake | Where-Object Number -eq 14)[0]; $h14 = Get-EffigiHidden $d14
Check ('DI-RM-05a an HPA is found, sized in bytes: ' + $h11.Hpa) ($h11.Checked -and [uint64]$h11.Hpa -eq (65536 * 512) -and [uint64]$h11.NativeSectors -eq 131072)
$l11 = @(Get-EffigiHiddenLines $h11 $false)
Check 'DI-RM-05b the HPA is said to be NOT in the copy and "Unhide it first" is offered' ($l11.Count -eq 1 -and $l11[0].Kind -eq 'warn' -and $l11[0].Text -match 'NOT in the copy' -and $l11[0].Text -match 'Unhide it first')
$l12 = @(Get-EffigiHiddenLines $h12 $false)
Check ('DI-RM-05c a DCO is found (' + $h12.Dco + ' bytes) and warned about, with no unhide offered') ($h12.Checked -and [uint64]$h12.Dco -eq ((262144 - 65536) * 512) -and $l12[0].Text -match 'DCO' -and $l12[0].Text -match 'cannot unhide' -and $l12[0].Text -notmatch 'Unhide it first')
$l13 = @(Get-EffigiHiddenLines $h13 $false)
Check 'DI-RM-05d a drive with nothing hidden says so' ($h13.Checked -and $l13[0].Kind -eq 'ok' -and $l13[0].Text -match 'No hidden space')
$l14 = @(Get-EffigiHiddenLines $h14 $false)
Check 'DI-RM-05e a drive that cannot be asked is NOT reported as clean' (-not $h14.Checked -and $l14[0].Kind -eq 'warn' -and $l14[0].Text -match 'NOT checked')
$sI = Start-Worker (New-Job @{ OldNumber = 11; NewNumber = 7 }) 'job-hpa'
$repI = Get-Report ([string]$sI.Folder)
Check ('DI-RM-05f the report of a copy of a disk with an HPA says what was not reached (state ' + $sI.State + ')') ($sI.State -eq 'done' -and $repI -match 'HIDDEN SPACE' -and $repI -match '\(HPA\) is NOT in the copy')
Check 'DI-RM-05g the From card, the pick band and the window carry the same words (Unhide it first, Get-EffigiHiddenLines)' (([IO.File]::ReadAllText((Join-Path $repo 'owntools\ianitor-effigi.ps1'))) -match 'Unhide it first' -and ([IO.File]::ReadAllText((Join-Path $repo 'owntools\ianitor-effigi.ps1'))) -match 'Get-EffigiHiddenLines')

# ---- DI-RM-06: every acquired sector is accurate: the copy's hashes are right and the second read agrees
$shaReport = if ($repA -match '(?m)^\s*SHA-256:\s+([0-9A-F]{64})') { $Matches[1] } else { '' }
$md5Report = if ($repA -match '(?m)^\s*MD5:\s+([0-9A-F]{32})') { $Matches[1] } else { '' }
Check ('DI-RM-06a the report holds SHA-256 and MD5 of the copy and both match an independent hash of the copy') ($shaReport -eq $oldSha -and $md5Report -eq $oldMd5 -and $shaReport -eq (Get-RangeHash $newA 0 $oldSize))
$stepNames = @($sA.Steps | ForEach-Object { [string]$_.Step })
$vs = @($sA.Steps | Where-Object { $_.Step -eq 'Second read of the From disk' })[0]
Check ('DI-RM-06b the second read of the From disk was done and agrees: ' + $(if ($vs) { $vs.Message.Substring(0, [Math]::Min(80, $vs.Message.Length)) } else { '-' })) ($vs -and $vs.Ok -and $vs.Message -match '^done: the From disk was read a second time and gives the same')

# ---- DI-RM-07: unreadable spots: tell the user what and where
New-Item -ItemType Directory -Force -Path (Join-Path $w 'x') | Out-Null
$bad1 = 20 * $MiB; $bad2 = 26 * $MiB + 4096
$hm = Join-Path $w 'badtest.map'
Write-Map $hm @(('0x0 0x{0:X} +' -f $bad1), ('0x{0:X} 0x10000 -' -f $bad1), ('0x{0:X} 0x{1:X} +' -f ($bad1 + 65536), ($bad2 - $bad1 - 65536)), ('0x{0:X} 0x200 -' -f $bad2), ('0x{0:X} 0x{1:X} +' -f ($bad2 + 512), ($oldSize - $bad2 - 512)))
$new3 = Join-Path $w 'new3.img'
$jB = New-Job @{ NewNumber = 3; TestBadMap = $hm; Verify = $true }
$sB = Start-Worker $jB 'job-B'
$fB = [string]$sB.Folder; $repB = Get-Report $fB
$uat = ''; if (Test-Path -LiteralPath (Join-Path $fB 'unreadable-areas.txt')) { $uat = [IO.File]::ReadAllText((Join-Path $fB 'unreadable-areas.txt')) }
Check ('DI-RM-07a a copy with unreadable spots ends done with exactly those bytes unreadable: ' + $sB.State + ', ' + $sB.Bad + ' bytes') ($sB.State -eq 'done' -and [long]$sB.Bad -eq (65536 + 512))
Check 'DI-RM-07b unreadable-areas.txt and the report name each spot by its byte position' (($uat -match ('(?m)^' + $bad1 + ' to ' + ($bad1 + 65536) + ' ')) -and ($uat -match ('(?m)^' + $bad2 + ' to ' + ($bad2 + 512) + ' ')) -and ($repB -match ('(?m)^\s+' + $bad1 + ' to ' + ($bad1 + 65536) + ' ')) -and ($repB -match ('(?m)^\s+' + $bad2 + ' to ' + ($bad2 + 512) + ' ')))

# ---- DI-RM-08: unreadable spots get a harmless fill in the copy
Check 'DI-RM-08a the unreadable spots on the To disk hold zeros, though the disk held 0x33 before' ((Test-AllByte $new3 $bad1 65536 0) -and (Test-AllByte $new3 $bad2 512 0))
Check 'DI-RM-08b everything else is identical to the From disk (before, between and after the spots)' (((Get-RangeHash $new3 0 $bad1) -eq (Get-RangeHash $old 0 $bad1)) -and ((Get-RangeHash $new3 ($bad1 + 65536) ($bad2 - $bad1 - 65536)) -eq (Get-RangeHash $old ($bad1 + 65536) ($bad2 - $bad1 - 65536))) -and ((Get-RangeHash $new3 ($bad2 + 512) ($oldSize - $bad2 - 512)) -eq (Get-RangeHash $old ($bad2 + 512) ($oldSize - $bad2 - 512))))
$cm = [IO.File]::ReadAllText((Join-Path $fB 'copy.map'))
Check 'DI-RM-08c the fill left the copy map as the copy made it (the spots are still marked unreadable)' ($cm -match '(?m)^0x[0-9A-F]+\s+0x00010000\s+-' -and -not (Test-Path -LiteralPath (Join-Path $fB 'fill.map')))
Check 'DI-RM-08d the fill is a step and in the report' ((@($sB.Steps | Where-Object { $_.Step -eq 'Unreadable spots filled' -and $_.Ok }).Count -eq 1) -and $repB -match 'filled with zeros')
$vsB = @($sB.Steps | Where-Object { $_.Step -eq 'Second read of the From disk' })[0]
Check ('DI-RM-08e the second read is NOT done on a copy with unreadable spots (513B: a failing disk is never read twice): ' + $(if ($vsB) { $vsB.Message } else { '-' })) ($vsB -and $vsB.Message -match '^not done' -and $vsB.Message -match 'never read twice')
# a later "Go on" that can read the spots overwrites the fill
$sB2 = Start-Worker (New-Job @{ NewNumber = 3 }) 'job-B2'
Check ('DI-RM-08f a later Go on that reads the spots overwrites the fill (state ' + $sB2.State + ', bad ' + $sB2.Bad + ')') ($sB2.State -eq 'done' -and [long]$sB2.Bad -eq 0 -and (Get-RangeHash $new3 0 $oldSize) -eq $oldSha)

# ============================================================================
# THE REQUIREMENTS THAT APPLY BECAUSE EFFIGI OFFERS THE FEATURE
# ============================================================================

# ---- an image file as the destination
$imgC = Join-Path $volE 'ev.img'
$sC = Start-Worker (New-Job @{ NewNumber = -1; NewImage = $imgC; Notes = 'image run' }) 'job-C'
$fC = [string]$sC.Folder
# DI-RO-01: the image holds all acquired data
Check ('DI-RO-01 the image file holds all the acquired data, byte for byte (state ' + $sC.State + ')') ($sC.State -eq 'done' -and (Test-Path -LiteralPath $imgC) -and (Get-Item $imgC).Length -eq $oldSize -and (Get-RangeHash $imgC 0 $oldSize) -eq $oldSha)

# ---- DI-RO-02: tell the user of an error writing the image (the image file cannot be written: read-only)
$imgG = Join-Path $volE 'locked.img'
New-Img $imgG $oldSize 0
Set-ItemProperty -LiteralPath $imgG -Name IsReadOnly -Value $true
$sG = Start-Worker (New-Job @{ NewNumber = -1; NewImage = $imgG }) 'job-G'
Set-ItemProperty -LiteralPath $imgG -Name IsReadOnly -Value $false
Check ('DI-RO-02 an error writing the image is told, with a reason: ' + $sG.State + ' - ' + $sG.Message) ($sG.State -eq 'failed' -and ([string]$sG.Message).Length -gt 20)

# ---- DI-RO-03: tell the user when the image will not fit
$imgF = Join-Path $volF 'toobig.img'
$sF = Start-Worker (New-Job @{ NewNumber = -1; NewImage = $imgF }) 'job-F'
Check ('DI-RO-03 an image that will not fit is refused before anything is written: ' + $sF.Message) ($sF.State -eq 'failed' -and $sF.Message -match 'Too little room' -and -not (Test-Path -LiteralPath $imgF))

# ---- DI-RO-04: split images
Not-Offered 'DI-RO-04' 'split images of a chosen size'

# ---- DI-RO-05: check later that an image has not changed
$repC = Get-Report $fC
$shaC = if ($repC -match '(?m)^\s*SHA-256:\s+([0-9A-F]{64})') { $Matches[1] } else { '' }
$again = (Get-RangeHash $imgC 0 $oldSize)
Check 'DI-RO-05a the image can be checked later: its hash today equals the SHA-256 in the report' ($shaC -and $again -eq $shaC)
$fs = [IO.File]::Open($imgC, 'Open', 'ReadWrite'); $fs.Position = 12345678; $fs.WriteByte(0x5A); $fs.Close()
Check 'DI-RO-05b a changed image is caught (one byte changed: the hash no longer equals the report)' ((Get-RangeHash $imgC 0 $oldSize) -ne $shaC)
Check 'DI-RO-05c the report is also beside the image and in the stick''s logs' ((Test-Path -LiteralPath ($imgC + '.effigi-report.txt')) -and @(Get-ChildItem -LiteralPath (Join-Path $w 'logs') -Filter 'effigi-report-*.txt' -ErrorAction SilentlyContinue).Count -ge 3)
# put the image right again for the clone-from-image run
$fs = [IO.File]::Open($imgC, 'Open', 'ReadWrite'); $fs.Position = 12345678; $b0 = New-Object byte[] 1; $src = [IO.File]::Open($old, 'Open', 'Read', 'ReadWrite'); $src.Position = 12345678; [void]$src.Read($b0, 0, 1); $src.Close(); $fs.WriteByte($b0[0]); $fs.Close()

# ---- DI-RO-06: a converted image holds the same data
if ($Qemu) {
    $qc = Join-Path $volE 'ev.qcow2'
    $sQ = Start-Worker (New-Job @{ OldNumber = -1; NewNumber = -1; OldImage = $imgC; NewImage = $qc; Qemu = $Qemu; EveryByte = $false }) 'job-Q'
    Check ('DI-RO-06 a converted image is compared with its source and holds the same data: ' + $sQ.State + ' - ' + $sQ.Message) ($sQ.State -eq 'done' -and (@($sQ.Steps | Where-Object { $_.Step -eq 'Compared' -and $_.Ok }).Count -eq 1))
} else { Write-Host 'SKIP DI-RO-06 a converted image holds the same data: no -Qemu' }

# ---- DI-RO-07: go on writing on a second destination
Not-Offered 'DI-RO-07' 'a second destination when the first is full'

# ---- DI-RO-08 and 09: clone from a disk, clone from an image
Check 'DI-RO-08 a clone from a disk (run A)' ($sA.State -eq 'done' -and (Get-RangeHash $newA 0 $oldSize) -eq $oldSha)
$new4 = Join-Path $w 'new4.img'
$sD = Start-Worker (New-Job @{ OldNumber = -1; OldImage = $imgC; NewNumber = 4 }) 'job-D'
Check ('DI-RO-09 a clone from an image file (state ' + $sD.State + ')') ($sD.State -eq 'done' -and (Get-RangeHash $new4 0 $oldSize) -eq $oldSha)

# ---- DI-RO-10: clone of a part
Not-Offered 'DI-RO-10' 'a clone of a part of a disk'

# ---- DI-RO-11: unaligned clones: the whole disk at the same positions (run A, sector for sector)
Check 'DI-RO-11 the clone holds every sector at the same position as on the From disk (the partition table, the gap, the backup table)' ((Get-RangeHash $newA 0 $oldSize) -eq $oldSha -and (Get-RangeHash $newA ($oldSize - 20480) 20480) -eq (Get-RangeHash $old ($oldSize - 20480) 20480))

# ---- DI-RO-12: cylinder-aligned clones
Not-Offered 'DI-RO-12' 'cylinder-aligned clones'

# ---- DI-RO-13: left-over sectors on a bigger To disk
Check 'DI-RO-13 the sectors after the copy on a bigger To disk were left as they were (0x33), and the report says so' ((Test-AllByte $newA $oldSize ((48 * $MiB) - $oldSize) 0x33) -and $repA -match 'Left-over:' -and $repA -match 'left as they were')

# ---- DI-RO-14: a To disk that is too small: stated difference (refused, no cut-off clone)
$small = @($disks | Where-Object Number -eq 9)[0]
$why14 = @(Test-EffigiNewDisk -Old $o -New $small)
$sS = Start-Worker (New-Job @{ NewNumber = 9 }) 'job-S'
Check ('DI-RO-14 a To disk that is too small is refused, nothing is written (a stated difference from NIST): ' + ($why14 -join ' ')) ($why14.Count -ge 1 -and ($why14 -join ' ') -match 'Too small' -and $sS.State -eq 'failed' -and (Test-AllByte (Join-Path $w 'small.img') 0 (24 * $MiB) 0x33) -and $repA -match 'DI-RO-14')

# ---- DI-RO-15: tell the user of a write error on the clone (the To disk file cannot be written: read-only)
$new5 = Join-Path $w 'new5.img'
Set-ItemProperty -LiteralPath $new5 -Name IsReadOnly -Value $true
$sW = Start-Worker (New-Job @{ NewNumber = 5 }) 'job-W'
Set-ItemProperty -LiteralPath $new5 -Name IsReadOnly -Value $false
Check ('DI-RO-15 a write error on the clone is told, with a reason: ' + $sW.State + ' - ' + $sW.Message) ($sW.State -eq 'failed' -and ([string]$sW.Message).Length -gt 20)

# ---- DI-RO-16: hashes per block
Not-Offered 'DI-RO-16' 'hashes per block (Effigi hashes the whole copy once)'

# ---- DI-RO-17: the log names tool version, settings, date, sizes, maker, model, serial, partition table, amount, comments
$need = @('Started:', 'Ended:', 'Mode:', 'every byte', 'Model:        Old Disk WD10', 'Serial:       WD-OLD123456', ('Size:         ' + $oldSize + ' bytes'), 'Partitions:   GPT, 1 partition', 'ddrescue: GNU ddrescue', 'sgdisk64:', $notes, 'Model:        New Disk SSD', 'SHA-256:', 'MD5:')
$missing = @($need | Where-Object { -not $repA.Contains($_) })
Check ('DI-RO-17 the report names tool versions, settings, dates, sizes, models, serials, the partition table, the amount and the person''s notes (missing: ' + ($missing -join ' | ') + ')') ($missing.Count -eq 0)
Check 'DI-RO-17b the report is plain ASCII text' (-not ($repA -match '[^\x00-\x7F]'))

# ---- DI-RO-18: a source with no write blocker is not changed
Check 'DI-RO-18a the From side was not changed by any run: old.img hashes the same as before all of them' ((Get-RangeHash $old 0 $oldSize) -eq $oldSha)
$script:RoState = @{ IsReadOnly = $false; FailSet = $false }
function Get-Disk { [CmdletBinding()] param([int]$Number) [pscustomobject]@{ Number = $Number; IsReadOnly = [bool]$script:RoState.IsReadOnly } }
function Set-Disk { [CmdletBinding()] param([int]$Number, [bool]$IsReadOnly) if ($script:RoState.FailSet) { throw 'Access is denied' }; $script:RoState.IsReadOnly = $IsReadOnly }
$real = [pscustomobject]@{ Number = 7; IsImage = $false; ImageFile = '' }
$r1 = Set-EffigiOldReadOnly $real
Check ('DI-RO-18b the From disk is set read-only for the job: ' + $r1.Message) ($r1.Ok -and $r1.Changed -and $script:RoState.IsReadOnly)
$r2 = Restore-EffigiOldReadOnly $r1
Check ('DI-RO-18c ... and set back afterwards: ' + $r2.Message) ($r2.Ok -and -not $script:RoState.IsReadOnly)
$script:RoState.IsReadOnly = $true
$r3 = Set-EffigiOldReadOnly $real; $r4 = Restore-EffigiOldReadOnly $r3
Check 'DI-RO-18d a disk that was already read-only is left read-only' ($r3.Ok -and -not $r3.Changed -and $r4.Ok -and $script:RoState.IsReadOnly)
$script:RoState.IsReadOnly = $false; $script:RoState.FailSet = $true
$r5 = Set-EffigiOldReadOnly $real
Check ('DI-RO-18e a refusal is reported, never hidden: ' + $r5.Message) (-not $r5.Ok -and $r5.Message -match 'could not be set read-only')
$script:RoState.FailSet = $false
$rImg = Set-EffigiOldReadOnly ([pscustomobject]@{ Number = -1; IsImage = $true; ImageFile = $imgC })
Check 'DI-RO-18f an image file is only ever opened for reading' ($rImg.Ok -and -not $rImg.Changed -and $rImg.Message -match 'reading only')
Check 'DI-RO-18g the report says what was done to the From disk' ($repA -match 'THE FROM DISK WAS NOT CHANGED' -and $repA -match 'Read-only in Windows:')
Remove-Item Function:\Get-Disk -ErrorAction SilentlyContinue; Remove-Item Function:\Set-Disk -ErrorAction SilentlyContinue

# ============================================================================
# THE EVIDENCE DECISIONS (2527B 2528B 2529A 2530A)
# ============================================================================

# a repair copy (used space) gets no hashes and no report (2527B), but its unreadable spots are still zero-filled (2529A)
$hm6 = Join-Path $w 'bad6.map'; $b6 = 2 * $MiB
Write-Map $hm6 @(('0x0 0x{0:X} +' -f $b6), ('0x{0:X} 0x1000 -' -f $b6), ('0x{0:X} 0x{1:X} +' -f ($b6 + 4096), ($oldSize - $b6 - 4096)))
$sH = Start-Worker (New-Job @{ NewNumber = 6; EveryByte = $false; TestBadMap = $hm6 }) 'job-H'
$new6 = Join-Path $w 'new6.img'
Check ('2527B a repair copy (used space) gets no hashes and no report (state ' + $sH.State + ')') ($sH.State -eq 'done' -and -not @(Get-ChildItem -LiteralPath ([string]$sH.Folder) -Filter 'effigi-report-*.txt').Count -and -not @($sH.Steps | Where-Object { $_.Step -eq 'Hashes of the copy' }).Count)
Check '2529A a repair copy still gets zeros in its unreadable spots' (Test-AllByte $new6 $b6 4096 0)
# the engine helpers on their own
$hh = Get-EffigiHashes -Target $old -Length $oldSize
Check '2528B Get-EffigiHashes: SHA-256 and MD5 from one read equal the independent hashes' ($hh.Ok -and $hh.Sha256 -eq $oldSha -and $hh.Md5 -eq $oldMd5 -and $hh.Bytes -eq $oldSize)
$stopNow = Get-EffigiHashes -Target $old -Length $oldSize -ShouldStop { $true }
Check '2528B Get-EffigiHashes can be stopped' ($stopNow.Stopped -and -not $stopNow.Ok)
$vo1 = Test-EffigiVerifyOffered -Old $o -BadBytes 0; $vo2 = Test-EffigiVerifyOffered -Old $o -BadBytes 512
Check '2528B the second read is offered only when nothing was unreadable' ($vo1.Ok -and -not $vo2.Ok)
# a second read that disagrees is caught: a worker run whose From disk is changed between the hashes is hard to make, so the compare is checked on the text
Check '2528B a copy that differs from the From disk is a failed step (the text says Do not use this copy as evidence)' (([IO.File]::ReadAllText($worker)) -match 'DIFFERENT result than the copy' -and ([IO.File]::ReadAllText($worker)) -match 'Do not use this copy as evidence')
# the window
$winTxt = [IO.File]::ReadAllText((Join-Path $repo 'owntools\ianitor-effigi.ps1'))
Check '2527B the tick is labelled "Copy every byte (for TestDisk, or as evidence)"' ($winTxt.Contains('Copy every byte (for TestDisk, or as evidence)'))
Check '2528B the window offers "Afterwards, compare the copy with the From disk (reads the From disk a second time)", off by default' ($winTxt.Contains('Afterwards, compare the copy with the From disk (reads the From disk a second time)') -and $winTxt -match 'Verify = \$false')
Check '2530A the confirm step has one box "Notes for the report", before the serial code, never required' ($winTxt.Contains('Notes for the report') -and $winTxt.IndexOf('Add-EfNotesBox $c $W' + "`r`n" + '                $how') -ge 0 -or $winTxt -match 'Add-EfNotesBox \$c \$W\s+\$how')

Write-Host ''
Write-Host ($(if ($script:fails) { [string]$script:fails + ' FAILED' } else { 'ALL PASSED' }))
if (-not $script:fails) { try { Remove-Item -LiteralPath $w -Recurse -Force -ErrorAction Stop } catch { Write-Host ('left behind: ' + $w) } } else { Write-Host ('left behind for a look: ' + $w) }
exit $script:fails
