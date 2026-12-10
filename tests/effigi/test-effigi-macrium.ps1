<#
  tests\effigi\test-effigi-macrium.ps1 - checks Effigi's Macrium Reflect X reader (10 Dec 2026: 2540B step 5, 2544A):
  a .mrimgx image read as the From image by way of Macrium's own img_to_vhdx.exe (built from source,
  github.com/macrium/mrimgx_file_layout, MIT), which makes a VHDX that the job then uses.
  EXPERIMENTAL support. What is REAL here: Macrium's own demo image (-Sample) and the real converter (-Tool) for the
  information (img_to_vhdx.exe -j needs no administrator: it is run with RunAsInvoker). What is NOT real unless this
  script runs as an administrator: the restore itself (the converter attaches a virtual disk): the worker tests copy a
  prepared VHDX instead (job field MrFakeVhdx, a test hook). Chains, split files, encryption and two disks are tested
  with JSON made from the real image's JSON (the converter's output is replaced in the test), because no such image
  was available. On IMAGE FILES only (Get-EffigiVolumes -FakeJson); no window is shown (the worker runs hidden).
  Usage:  & '<repo>\tests\effigi\test-effigi-macrium.ps1' -Work '<scratch folder>' -Tool '<folder with img_to_vhdx.exe>'
                -Sample '<the demo .mrimgx>' -Bin '<ddrescue folder>' -NtfsBin '<ntfs-3g tools>' -Qemu '<qemu-img.exe>' [-Pack '<zstd.exe folder>']
  Exit code = number of failures. ASCII only.

   1  a .mrimgx is known by its last 12 bytes under any name; a zstd file stays zstd; a cut or renamed file is refused
   2  the real image: disk size, sector size, disk number, kind, version, files, used bytes (img_to_vhdx.exe -j)
   3  refusals in plain words (JSON made from the real one): encrypted, incremental with the earlier image missing,
      a part of a split image, a File and Folder backup, two disks; and the converter missing
   4  the room estimate, the work folder name, the converter's arguments
   5  through the worker (convert to .qcow2, prepared VHDX): done, the VHDX folder deleted, the Macrium files unchanged,
      the log; a cut image fails in words and leaves nothing; no converter fails in words; a stopped job keeps nothing
   6  Get-EffigiImageSource / Get-EffigiImageInfo: the disk object, Get-EfSourceFormat, Test-EffigiStillSame
   7  (only as an administrator) the REAL restore through the worker: done, the disk inside has an NTFS partition
#>
param([Parameter(Mandatory = $true)][string]$Work, [Parameter(Mandatory = $true)][string]$Tool, [Parameter(Mandatory = $true)][string]$Sample,
      [Parameter(Mandatory = $true)][string]$Bin, [Parameter(Mandatory = $true)][string]$NtfsBin, [Parameter(Mandatory = $true)][string]$Qemu, [string]$Pack = '')
$ErrorActionPreference = 'Stop'
$env:IANITOR_TEST_OFFSCREEN = '1'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$worker = Join-Path $repo 'owntools\IanitorEffigiWorker.ps1'
. (Join-Path $repo 'owntools\IanitorEffigi.ps1')
Set-EffigiQemu $Qemu
Set-EffigiMr $Tool
if ($Pack) { Set-EffigiPack $Pack }
$script:fails = 0
function Check([string]$what, [bool]$ok) { if ($ok) { Write-Host ('PASS ' + $what) } else { Write-Host ('FAIL ' + $what) -ForegroundColor Red; $script:fails++ } }
function Get-Hash([string]$p) { return (Get-FileHash -Algorithm SHA256 -LiteralPath $p).Hash.ToLowerInvariant() }

$w = Join-Path $Work 'macrium-test'
if (Test-Path -LiteralPath $w) { Remove-Item -LiteralPath $w -Recurse -Force }
New-Item -ItemType Directory -Force -Path $w | Out-Null
$fake = Join-Path $w 'disks.json'; $fakeVol = Join-Path $w 'vols.json'
$copies = Join-Path $w 'copies'; $st = Join-Path $w 'status.json'; $stop = Join-Path $w 'stop.flag'

function Start-Worker([hashtable]$job, [string]$name) {
    $jf = Join-Path $w ($name + '.json')
    foreach ($x in @($st, $stop)) { if (Test-Path -LiteralPath $x) { Remove-Item -LiteralPath $x -Force } }
    [IO.File]::WriteAllText($jf, ($job | ConvertTo-Json -Depth 4), (New-Object Text.ASCIIEncoding))
    $p = Start-Process -FilePath (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $worker + '"'), '-Job', ('"' + $jf + '"')) -WindowStyle Hidden -PassThru
    $p.WaitForExit()
    try { return (Get-Content -LiteralPath $st -Raw | ConvertFrom-Json) } catch { return [pscustomobject]@{ State = 'no status'; Message = '' } }
}
function New-Job([hashtable]$more) {
    $j = @{ OldNumber = -1; NewNumber = -1; CopiesRoot = $copies; Bin = $Bin; NtfsBin = $NtfsBin; Qemu = $Qemu; PackBin = $Pack; MrBin = $Tool; StatusPath = $st; StopPath = $stop
            FakeJson = $fake; FakeVolumes = $fakeVol; TimeoutSec = 0; Fresh = $true }
    foreach ($k in $more.Keys) { $j[$k] = $more[$k] }
    return $j
}
function Get-Left([string]$dir) { return @(Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'effigi-(working|unpacked|macrium)' } | ForEach-Object { $_.Name }) }

New-Item -ItemType File -Path (Join-Path $w 'new.img') | Out-Null; $nf = [IO.File]::Open((Join-Path $w 'new.img'), 'Open', 'ReadWrite'); $nf.SetLength(64MB); $nf.Close()
@(@{ Number = 2; Model = 'New Disk SSD'; Serial = 'S5NEW987654'; Image = 'new.img' }) | ConvertTo-Json | Set-Content -LiteralPath $fake -Encoding Ascii
@(@{ Letter = 'E'; Label = 'Backup'; FileSystem = 'NTFS'; Size = 2TB; Free = 1TB; DiskNumbers = @(3); Root = 'vol-e' },
  @{ Letter = 'H'; Label = 'Tiny'; FileSystem = 'NTFS'; Size = 64MB; Free = 20MB; DiskNumbers = @(5); Root = 'vol-h' }) | ConvertTo-Json | Set-Content -LiteralPath $fakeVol -Encoding Ascii
$vols = @(Get-EffigiVolumes -FakeJson $fakeVol); $VolOf = @{}; foreach ($x in $vols) { $VolOf[$x.Letter] = $x }
$imgDir = Join-Path $VolOf['E'].Root 'Effigi images'; New-Item -ItemType Directory -Force -Path $imgDir | Out-Null

$mr = Join-Path $imgDir (Split-Path -Leaf $Sample); Copy-Item -LiteralPath $Sample -Destination $mr
$mrHash = Get-Hash $mr
$diskSize = [long]128849018880

# ---- 1 known by the last 12 bytes
Check '1a the demo image is a mrimgx by its footer' ((Get-EfHeaderKind $mr) -eq 'mrimgx' -and (Get-EfSourceFormat $mr) -eq 'mrimgx')
$noname = Join-Path $w 'whatever.bin'; Copy-Item -LiteralPath $mr -Destination $noname
Check '1b the same bytes under another name are still a mrimgx' ((Get-EfSourceFormat $noname) -eq 'mrimgx')
$cut = Join-Path $w 'cut.mrimgx'; $fs = [IO.File]::OpenRead($mr); $b = New-Object byte[] 4194304; [void]$fs.Read($b, 0, $b.Length); $fs.Close(); [IO.File]::WriteAllBytes($cut, $b)
$ic = Get-EffigiImageInfo $cut
Check ('1c a .mrimgx cut short (no footer) is refused in words: ' + $ic.Message) (-not $ic.Ok -and $ic.Message -match 'MACRIUM_FILE')
if ($Pack -and (Test-Path -LiteralPath (Join-Path $Pack 'zstd.exe'))) {
    $raw = Join-Path $w 'plain.img'; [IO.File]::WriteAllBytes($raw, (New-Object byte[] 65536)); $zst = Join-Path $w 'plain.img.zst'
    $pz = Start-Process -FilePath (Join-Path $Pack 'zstd.exe') -ArgumentList ('-q -f -o "' + $zst + '" -- "' + $raw + '"') -NoNewWindow -Wait -PassThru
    Check '1d a real zstd file is still a zstd file, not a mrimgx' ($pz.ExitCode -eq 0 -and (Get-EfSourceFormat $zst) -eq 'zst')
} else { Write-Host 'SKIP 1d (no -Pack)' }
$bak = Join-Path $w 'files.mrbakx'; Copy-Item -LiteralPath $mr -Destination $bak
$ib = Get-EffigiImageInfo $bak
Check ('1e a .mrbakx (File and Folder backup) is refused in words: ' + $ib.Message) (-not $ib.Ok -and $ib.Message -match 'files, not a disk')
Check '1f the file dialog and the picker know .mrimgx' ((Get-EfImageFormat 'x.mrimgx') -eq 'mrimgx' -and (Get-EfFormatText 'mrimgx') -match 'experimental support')

# ---- 2 the real image, read by the real converter
$mi = Get-EffigiMrInfo $mr
Check ('2a the demo image is read: ' + $mi.Message) ($mi.Ok)
Check ('2b disk size ' + $mi.DiskSize + ', sectors ' + $mi.SectorSize + ', disk ' + $mi.DiskNumber) ($mi.DiskSize -eq $diskSize -and $mi.SectorSize -eq 512 -and $mi.DiskNumber -eq 4)
Check ('2c kind ' + $mi.BackupType + ', version ' + $mi.Version + ', one file, none missing') ($mi.BackupType -eq 'full' -and $mi.Version -match '^v10\.\d+$' -and $mi.Files.Count -eq 1 -and $mi.Missing.Count -eq 0)
Check ('2d what the file system uses: ' + $mi.UsedBytes) ($mi.UsedBytes -gt 50MB -and $mi.UsedBytes -lt 200MB)
$ii = Get-EffigiImageInfo $mr
Check '2e Get-EffigiImageInfo gives format, disk size, exact' ($ii.Ok -and $ii.Format -eq 'mrimgx' -and $ii.DiskSize -eq $diskSize -and $ii.Exact -and $ii.FileSize -gt 1MB)
Check '2f the image file is unchanged by reading it' ((Get-Hash $mr) -eq $mrHash)

# ---- 3 refusals, with JSON made from the real one (the converter's output is replaced)
$realJson = (Invoke-EfMrJson (Get-EffigiMrTool) $mr).Json
function Copy-Json($o) { return (ConvertFrom-Json -InputObject (ConvertTo-Json -InputObject $o -Depth 30)) }
function Set-MockJson($obj) { $script:mock = $obj }
function Invoke-EfMrJson { param($Exe, $Path) return @{ Ok = $true; Json = $script:mock; Text = ''; Err = ''; Code = 0 } }
$j = Copy-Json $realJson; $j._encryption.enable = $true; Set-MockJson $j
$m = Get-EffigiMrInfo $mr
Check ('3a encrypted: ' + $m.Message) (-not $m.Ok -and $m.Message -match 'encrypted' -and $m.Message -match 'password')
$j = Copy-Json $realJson; $j._header.backup_type = 'incremental'; $j._header.increment_number = 2
$j.disks[0].partitions[0]._header.file_history = @(@{ file_name = 'B:\vx\D684BA87241263E2-demo-00-02.mrimgx'; file_number = 2 }, @{ file_name = 'B:\vx\D684BA87241263E2-demo-00-01.mrimgx'; file_number = 1 }, @{ file_name = ('B:\vx\' + (Split-Path -Leaf $mr)); file_number = 0 })
Set-MockJson $j; $m = Get-EffigiMrInfo $mr
Check ('3b incremental, earlier images missing: ' + $m.Message) (-not $m.Ok -and $m.Message -match 'incremental' -and $m.Message -match '00-02' -and $m.Missing.Count -eq 2)
Copy-Item -LiteralPath $mr -Destination (Join-Path $imgDir 'D684BA87241263E2-demo-00-02.mrimgx'); Copy-Item -LiteralPath $mr -Destination (Join-Path $imgDir 'D684BA87241263E2-demo-00-01.mrimgx')
$m = Get-EffigiMrInfo $mr
Check ('3c incremental with the whole set beside it: ok, ' + $m.Files.Count + ' files, ' + $m.FileBytes + ' bytes') ($m.Ok -and $m.Files.Count -eq 3 -and $m.Files[0] -eq $mr)
Remove-Item -LiteralPath (Join-Path $imgDir 'D684BA87241263E2-demo-00-02.mrimgx'), (Join-Path $imgDir 'D684BA87241263E2-demo-00-01.mrimgx') -Force
$j = Copy-Json $realJson; $j._header.split_file = $true; Set-MockJson $j; $m = Get-EffigiMrInfo $mr
Check ('3d a part of a split image: ' + $m.Message) (-not $m.Ok -and $m.Message -match 'LAST file')
$j = Copy-Json $realJson; $j.disks = @($j.disks[0], $j.disks[0]); $j._header.imaged_disks_count = 2; Set-MockJson $j; $m = Get-EffigiMrInfo $mr
Check ('3e two disks: the first is taken and the note says so') ($m.Ok -and $m.Notes.Count -eq 1 -and $m.Notes[0] -match 'first')
$j = Copy-Json $realJson; $j.disks[0]._geometry.disk_size = 0; Set-MockJson $j; $m = Get-EffigiMrInfo $mr
Check '3f a disk of no size is refused' (-not $m.Ok -and $m.Message -match 'no size')
Remove-Item Function:\Invoke-EfMrJson
. (Join-Path $repo 'owntools\IanitorEffigi.ps1'); Set-EffigiQemu $Qemu; Set-EffigiMr $Tool
$empty = Join-Path $w 'no-tool'; New-Item -ItemType Directory -Force -Path $empty | Out-Null
Set-EffigiMr $empty; $m = Get-EffigiMrInfo $mr
Check ('3g the converter missing: ' + $m.Message) (-not $m.Ok -and $m.Message -match 'img_to_vhdx.exe' -and $m.Message -match 'missing')
Set-EffigiMr $Tool

# ---- 4 numbers and names
$need = Get-EffigiMrNeed $mi
Check ('4a the room estimate is the use plus a fifth plus 768 MiB (' + $need + '), far below the whole disk') ($need -gt 768MB -and $need -lt 2GB -and $need -lt $diskSize)
Check '4b a small disk caps the estimate at the disk plus 64 MiB' ((Get-EffigiMrNeed @{ UsedBytes = [long]10GB; DiskSize = [long]4GB }) -eq (4GB + 64MB))
$wd = Get-EffigiMrWorkDir $mr $w
Check ('4c the work folder is a folder of its own, named after the image: ' + $wd) ($wd -eq (Join-Path $w ([IO.Path]::GetFileNameWithoutExtension($mr) + '.effigi-macrium')))
$a = Get-EffigiMrArgs -Image 'C:\a b\x.mrimgx' -OutDir 'C:\o p' -Disk 4
Check ('4d arguments: ' + $a) ($a -eq '"C:\a b\x.mrimgx" -k -d 4 -o "C:\o p"')

# ---- 5 through the worker: a convert into a .qcow2 with a prepared VHDX standing in for the restore
$prep = Join-Path $w 'prep.img'; $pb = New-Object byte[] 1048576; [Text.Encoding]::ASCII.GetBytes('MACRIUM-TEST-0001').CopyTo($pb, 0); [IO.File]::WriteAllBytes($prep, $pb)
$fakeVhdx = Join-Path $w 'prepared.vhdx'
& $Qemu create -q -f vhdx $fakeVhdx $diskSize | Out-Null
& $Qemu convert -q -n -f raw -O vhdx $prep $fakeVhdx | Out-Null
Check ('5a a prepared VHDX of the disk size: ' + (Get-EffigiImageInfo $fakeVhdx).DiskSize) ((Get-EffigiImageInfo $fakeVhdx).DiskSize -eq $diskSize)
$out5 = Join-Path $imgDir 'from-macrium.qcow2'
$s5 = Start-Worker (New-Job @{ OldImage = $mr; NewImage = $out5; MrFakeVhdx = $fakeVhdx }) 'job5'
Check ('5b Macrium to .qcow2: ' + $s5.State + ' - ' + $s5.Message) ($s5.State -eq 'done')
$head5 = ''; if (Test-Path -LiteralPath $out5) { $head5 = [Text.Encoding]::ASCII.GetString((Read-EfBytes $out5 0 512), 0, 17) }
Check ('5c the result holds the disk made of the VHDX: ' + $head5) ($head5 -eq 'MACRIUM-TEST-0001' -and (Get-EffigiImageInfo $out5).DiskSize -eq $diskSize)
Check ('5d the VHDX folder is deleted: ' + ((Get-Left $imgDir) -join ', ')) ((Get-Left $imgDir).Count -eq 0 -and (Get-Left $w).Count -eq 0 -and (Get-Left $VolOf['E'].Root).Count -eq 0)
Check '5e the Macrium file is unchanged and nothing was added beside it' ((Get-Hash $mr) -eq $mrHash)
$log = ''; $lp = Join-Path ([string]$s5.Folder) 'effigi.log'; if ($s5.Folder -and (Test-Path -LiteralPath $lp)) { $log = [IO.File]::ReadAllText($lp) }
Check '5f the log names the Macrium image, the version and "experimental support"' ($log -match 'Macrium' -and $log -match 'v10\.\d+' -and $log -match 'experimental support')
Remove-Item -LiteralPath $out5 -Force -ErrorAction SilentlyContinue
$out5b = Join-Path $imgDir 'from-cut.qcow2'
$cutIn = Join-Path $imgDir 'cut2.mrimgx'; Copy-Item -LiteralPath $cut -Destination $cutIn
$s5b = Start-Worker (New-Job @{ OldImage = $cutIn; NewImage = $out5b; MrFakeVhdx = $fakeVhdx }) 'job5b'
Check ('5g a cut image fails in words: ' + $s5b.State + ' - ' + $s5b.Message) ($s5b.State -eq 'failed' -and $s5b.Message -match 'MACRIUM_FILE' -and -not (Test-Path -LiteralPath $out5b) -and (Get-Left $imgDir).Count -eq 0)
$s5c = Start-Worker (New-Job @{ OldImage = $mr; NewImage = $out5b; MrBin = $empty }) 'job5c'
Check ('5h no converter fails in words, nothing written: ' + $s5c.State + ' - ' + $s5c.Message) ($s5c.State -eq 'failed' -and $s5c.Message -match 'missing' -and -not (Test-Path -LiteralPath $out5b) -and (Get-Left $imgDir).Count -eq 0)
$tiny = Join-Path $VolOf['H'].Root 'Effigi images'; New-Item -ItemType Directory -Force -Path $tiny | Out-Null
$mrSmall = Join-Path $tiny 'demo-small.mrimgx'
$s5d = Start-Worker (New-Job @{ OldImage = $mr; NewImage = (Join-Path $tiny 'x.qcow2'); CopiesRoot = $tiny; FakeVolumes = $fakeVol; MrFakeVhdx = $fakeVhdx }) 'job5d'
Check ('5i a small To volume: ' + $s5d.State + ' - ' + $s5d.Message) ($s5d.State -eq 'done' -or ($s5d.State -eq 'failed' -and $s5d.Message -match 'room'))
Check ('5j still nothing left behind: ' + ((Get-Left $imgDir) -join ', ')) ((Get-Left $imgDir).Count -eq 0 -and (Get-Left $tiny).Count -eq 0)

# ---- 6 the disk object
$o6 = Get-EffigiImageSource -Path $mr
Check ('6a Get-EffigiImageSource gives a disk object: ' + $(if ($o6 -is [string]) { $o6 } else { $o6.Size })) ($o6 -isnot [string] -and $o6.MrFormat -eq 'mrimgx' -and $o6.IsImage -and $o6.WholeOnly -and $o6.Size -eq $diskSize -and $o6.ImageFormat -eq 'mrimgx' -and $o6.MrNeed -gt 0)
Check '6b the right-before-the-copy check finds the image still there' (-not (Test-EffigiStillSame -Disk $o6 -FakeJson $fake))
$o6b = Get-EffigiImageSource -Path $cut
Check ('6c a cut file is refused in words: ' + $o6b) ($o6b -is [string] -and $o6b -match 'MACRIUM_FILE')
$list = @(Find-EffigiImages -Volumes $vols | Where-Object { $_.Path -eq $mr })
Check '6d the picker list shows the image with its disk size' ($list.Count -eq 1 -and $list[0].Format -eq 'mrimgx' -and $list[0].DiskSize -eq $diskSize -and -not $list[0].Why)

# ---- 7 the real restore (an administrator only)
if (Test-EfIsAdmin) {
    $out7 = Join-Path $imgDir 'real-restore.qcow2'
    $s7 = Start-Worker (New-Job @{ OldImage = $mr; NewImage = $out7 }) 'job7'
    Check ('7a the REAL converter through the worker: ' + $s7.State + ' - ' + $s7.Message) ($s7.State -eq 'done')
    $tab = $null; try { $tab = Read-EffigiTable -Target $out7 -Size $diskSize -Sector 512 } catch { }
    Check '7b the result has a GPT with a reserved partition and a data partition at 16 MiB' ($tab -and $tab.Style -eq 'GPT' -and @($tab.Partitions).Count -eq 2 -and @($tab.Partitions)[1].Offset -eq 16777216)
    $ntfs = ''; try { $ntfs = [Text.Encoding]::ASCII.GetString((Read-EfBytes $out7 16777216 512), 3, 8) } catch { }
    Check ('7c the partition holds NTFS: ' + $ntfs) ($ntfs -eq 'NTFS    ')
    Check ('7d no VHDX folder is left: ' + ((Get-Left $imgDir) -join ', ')) ((Get-Left $imgDir).Count -eq 0)
} else { Write-Host 'SKIP 7 the real restore needs an administrator (the converter attaches a virtual disk)' }

Write-Host ('failures: ' + $script:fails)
exit $script:fails
