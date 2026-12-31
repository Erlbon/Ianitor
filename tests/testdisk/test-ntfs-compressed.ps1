<#
  test-ntfs-compressed.ps1 - a compressed NTFS file longer than 4 GiB comes back the same through Effigi's ntfscat and
  through TestDisk's copy. Image files only, on this laptop; no disk is touched.

  ntfs-3g from 2026.11.23 to 2026.11.30 read such a file wrong past 4 GiB, with no error, in each compression block that
  is stored uncompressed (data that does not get smaller: video, zip); upstream issue 244.

  Made here: a sparse source file of 4 GiB + 2 MiB with data that does not compress at 1 MiB, across the 4 GiB line and at
  4 GiB + 1 MiB, and text at 4 GiB + 1.5 MiB; then a 64 MiB NTFS volume (mkntfs -C, ntfscp) as partition 1 of an MBR
  image. The test first checks in the raw volume that the data past 4 GiB is stored uncompressed.

  -NtfsBin makes the volume, and must be a fixed build: 2026.11.30 also WRITES compressed files wrong (issue 242). To show
  that an old build fails, give it as -NtfsCat and -TestDisk, and keep the fixed build as -NtfsBin.

  About 8 GB free is needed under -Work (NTFS). Process starts: ntfs-3g tools 3, TestDisk 1.
  Usage: test-ntfs-compressed.ps1 -Work <scratch folder> -NtfsBin <folder with mkntfs.exe, ntfscp.exe, ntfscat.exe>
         -TestDisk <testdisk_win.exe> [-NtfsCat <ntfscat.exe>]
  (no default paths: the repo keeps no private paths). Exit code = number of failures. ASCII only.
#>
param(
    [Parameter(Mandatory = $true)][string]$Work,
    [Parameter(Mandatory = $true)][string]$NtfsBin,
    [Parameter(Mandatory = $true)][string]$TestDisk,
    [string]$NtfsCat = ''
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repo 'owntools\IanitorEffigi.ps1')
. (Join-Path $repo 'owntools\IanitorTestDisk.ps1')
if (-not $NtfsCat) { $NtfsCat = Join-Path $NtfsBin 'ntfscat.exe' }
$script:fails = 0
function Check([string]$What, [bool]$Ok, [string]$Detail = '') {
    if ($Ok) { Write-Host ('PASS ' + $What) } else { Write-Host ('FAIL ' + $What + $(if ($Detail) { '  (' + $Detail + ')' } else { '' })) -ForegroundColor Red; $script:fails++ }
}
function Read-Range([string]$File, [long]$Offset, [int]$Count) {
    $f = [IO.File]::OpenRead($File)
    try { $f.Position = $Offset; $b = New-Object byte[] $Count; $n = 0; while ($n -lt $Count) { $r = $f.Read($b, $n, $Count - $n); if ($r -le 0) { break }; $n += $r }; return , $b } finally { $f.Close() }
}
function Write-Range([string]$File, [long]$Offset, [byte[]]$Bytes) {
    $f = [IO.File]::Open($File, 'Open', 'Write')
    try { $f.Position = $Offset; $f.Write($Bytes, 0, $Bytes.Length) } finally { $f.Close() }
}
function New-Sparse([string]$File, [long]$Size) {
    [IO.File]::Create($File).Close()
    $x = Invoke-EfNative (Join-Path $env:SystemRoot 'System32\fsutil.exe') @('sparse', 'setflag', $File)
    if ($x.Code -ne 0) { throw ('fsutil sparse failed: ' + $x.Text) }
    $f = [IO.File]::Open($File, 'Open', 'Write'); try { $f.SetLength($Size) } finally { $f.Close() }
}
function Test-Copy([string]$Who, [string]$Copy) {
    foreach ($p in $parts) {
        $same = [Linq.Enumerable]::SequenceEqual([byte[]](Read-Range $Copy $p.At $p.Bytes.Length), [byte[]]$p.Bytes)
        Check ($Who + ': ' + $p.What) $same 'other bytes than in the source, and no error from the program'
    }
    Check ($Who + ': the whole file is the same as the source') ((Get-FileHash -LiteralPath $Copy -Algorithm SHA256).Hash -eq $srcHash)
}

$Work = (New-Item -ItemType Directory -Force -Path $Work).FullName
$src = Join-Path $Work 'big.bin'; $vol = Join-Path $Work 'vol.img'; $img = Join-Path $Work 'disk.img'
$cat = Join-Path $Work 'ntfscat.out'; $dest = Join-Path $Work 'copied'; $runs = Join-Path $Work 'runs'
foreach ($p in @($src, $vol, $img, $cat, $dest, $runs)) { if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force } }
New-Item -ItemType Directory -Force -Path $dest, $runs | Out-Null

$rnd = New-Object Random 244
function New-Noise([int]$Count) { $b = New-Object byte[] $Count; $rnd.NextBytes($b); return , $b }
$parts = @(
    @{ At = 1MB; Bytes = (New-Noise 256KB); What = 'uncompressed blocks at 1 MiB' },
    @{ At = 4GB - 128KB; Bytes = (New-Noise 256KB); What = 'uncompressed blocks across the 4 GiB line' },
    @{ At = 4GB + 1MB; Bytes = (New-Noise 256KB); What = 'uncompressed blocks at 4 GiB + 1 MiB' },
    @{ At = 4GB + 1536KB; Bytes = [Text.Encoding]::ASCII.GetBytes('Ianitor reads this text. ' * 8000); What = 'compressed blocks at 4 GiB + 1.5 MiB' })
New-Sparse $src (4GB + 2MB)
foreach ($p in $parts) { Write-Range $src $p.At $p.Bytes }
$srcHash = (Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash

New-Sparse $vol 64MB
$x = Invoke-EfNative (Join-Path $NtfsBin 'mkntfs.exe') @('-F', '-Q', '-q', '-C', '-c', '4096', '-L', 'BIGPACKED', '-p', '2048', 'vol.img') $Work
if ($x.Code -ne 0) { throw ('mkntfs failed: ' + $x.Text) }
$x = Invoke-EfNative (Join-Path $NtfsBin 'ntfscp.exe') @('-f', 'vol.img', 'big.bin', 'big.bin') $Work
if ($x.Code -ne 0) { throw ('ntfscp failed: ' + $x.Text) }

# a block that is stored compressed has a 2-byte header every 4 KiB, so 64 KiB of the source in one piece means "stored
# uncompressed" (Latin-1 keeps every byte as one character, so a string search is a byte search)
$l1 = [Text.Encoding]::GetEncoding(28591)
$raw = $l1.GetString([IO.File]::ReadAllBytes($vol))
$block = $l1.GetString($parts[2].Bytes, 0, 64KB)
Check 'the test volume: the block at 4 GiB + 1 MiB is stored uncompressed' ($raw.IndexOf($block, [StringComparison]::Ordinal) -ge 0)
$text = $l1.GetString($parts[3].Bytes, 0, 64KB)
Check 'the test volume: the text at 4 GiB + 1.5 MiB is stored compressed' ($raw.IndexOf($text, [StringComparison]::Ordinal) -lt 0)

$x = Invoke-EfToFile $NtfsCat @('-f', $vol, 'big.bin') $cat ($cat + '.err')
Check 'ntfscat ended without an error' ($x.Code -eq 0) ('exit ' + $x.Code + ' ' + $x.Err)
Test-Copy 'ntfscat' $cat
Remove-Item -LiteralPath $cat

# the volume as partition 1 (type 07, from sector 2048) of an MBR disk
New-Sparse $img (66MB)
$mbr = New-Object byte[] 512
[Array]::Copy([byte[]](0x80, 0xFE, 0xFF, 0xFF, 0x07, 0xFE, 0xFF, 0xFF), 0, $mbr, 446, 8)
[Array]::Copy([BitConverter]::GetBytes([uint32]2048), 0, $mbr, 454, 4)
[Array]::Copy([BitConverter]::GetBytes([uint32](64MB / 512)), 0, $mbr, 458, 4)
$mbr[510] = 0x55; $mbr[511] = 0xAA
Write-Range $img 0 $mbr
Write-Range $img 1MB ([IO.File]::ReadAllBytes($vol))

$j = Start-TdJob -Exe $TestDisk -Device (Get-TdDevice -Kind image -Source $img) -Job copypart -WorkRoot $runs -Table mbr -Part 1 -CopyDest $dest -CopyPaths @('/big.bin')
$until = (Get-Date).AddMinutes(5)
while ((Test-TdJob $j) -eq 'running' -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 500 }
if ((Test-TdJob $j) -eq 'running') { Stop-TdJob $j }
$c = Read-TdCopyLog -Path $j.Log
Check 'TestDisk says the file was copied' ($c.Done -and $c.Ok -eq 1 -and $c.Failed -eq 0) ('ok ' + $c.Ok + ' failed ' + $c.Failed + ' not found ' + $c.NotFound)
$out = Join-Path $dest 'big.bin'
if (Test-Path -LiteralPath $out) { Test-Copy 'TestDisk' $out } else { Check 'TestDisk wrote the file' $false }

Remove-Item -LiteralPath $src, $vol, $img, $dest -Recurse -Force
Write-Host ('failures: ' + $script:fails)
exit $script:fails
