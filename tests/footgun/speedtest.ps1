# speedtest.ps1 - how fast can Windows PowerShell 5.1 (the PE's) feed a disk? Writes a file target only.
# Measures: (1) random-data generation alone (AES-ECB over a counter = CTR keystream; and RNGCryptoServiceProvider),
# (2) unbuffered write-through of 4 MB blocks to a file, zeros and AES-CTR random.
param([string]$Target = (Join-Path $PSScriptRoot 'speedtest.bin'), [int]$SizeMB = 2048, [int]$BlockMB = 4)
$ErrorActionPreference = 'Stop'
$block = $BlockMB * 1MB
$n = [int]($SizeMB / $BlockMB)

function New-CtrGen {
    $aes = New-Object System.Security.Cryptography.AesCryptoServiceProvider
    $aes.Mode = 'ECB'; $aes.Padding = 'None'; $aes.KeySize = 256; $aes.GenerateKey()
    return @{ Enc = $aes.CreateEncryptor(); Ctr = (New-Object byte[] $block); Base = [uint64]0 }
}
function Fill-Ctr($g, [byte[]]$buf) {
    # counter blocks: 16 bytes each, the 64-bit block index in the first 8 bytes
    $c = $g.Ctr
    for ($i = 0; $i -lt $c.Length; $i += 4096) {
        # write a counter only every 16 bytes would be a PowerShell loop of 262144 steps per 4 MB - too slow.
        # Instead: fill the counter buffer once with indices via BitConverter in 4 KB chunks.
        [void]0
    }
    [void]$g.Enc.TransformBlock($c, 0, $c.Length, $buf, 0)
}

# counter buffer prepared ONCE: block index i at offset 16*i (bytes 0-7), bytes 8-15 hold a per-chunk number we bump
$g = New-CtrGen
$c = $g.Ctr
for ($i = 0; $i -lt ($block / 16); $i++) { [Array]::Copy([BitConverter]::GetBytes([uint64]$i), 0, $c, $i * 16, 8) }
$buf = New-Object byte[] $block

$sw = [Diagnostics.Stopwatch]::StartNew()
for ($k = 0; $k -lt 64; $k++) {
    [Array]::Copy([BitConverter]::GetBytes([uint64]$k), 0, $c, 8, 8)   # only lane 0 changes here; enough for timing
    [void]$g.Enc.TransformBlock($c, 0, $c.Length, $buf, 0)
}
$sw.Stop(); $aesMBs = (64 * $BlockMB) / $sw.Elapsed.TotalSeconds
$rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
$sw = [Diagnostics.Stopwatch]::StartNew()
for ($k = 0; $k -lt 32; $k++) { $rng.GetBytes($buf) }
$sw.Stop(); $rngMBs = (32 * $BlockMB) / $sw.Elapsed.TotalSeconds
'generate AES-CTR : {0:N0} MB/s' -f $aesMBs
'generate RNG     : {0:N0} MB/s' -f $rngMBs

$opts = [System.IO.FileOptions]::WriteThrough -bor [System.IO.FileOptions]0x20000000   # FILE_FLAG_NO_BUFFERING
foreach ($mode in 'zeros', 'aes') {
    if (Test-Path $Target) { Remove-Item $Target -Force }
    $fs = New-Object System.IO.FileStream($Target, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None, 4096, [System.IO.FileOptions]$opts)
    $zero = New-Object byte[] $block
    $sw = [Diagnostics.Stopwatch]::StartNew()
    for ($k = 0; $k -lt $n; $k++) {
        if ($mode -eq 'zeros') { $fs.Write($zero, 0, $block) }
        else {
            [Array]::Copy([BitConverter]::GetBytes([uint64]$k), 0, $c, 8, 8)
            [void]$g.Enc.TransformBlock($c, 0, $c.Length, $buf, 0); $fs.Write($buf, 0, $block)
        }
    }
    $fs.Dispose(); $sw.Stop()
    'write {0,-5}      : {1:N0} MB/s ({2} MB in {3:N1} s)' -f $mode, ($SizeMB / $sw.Elapsed.TotalSeconds), $SizeMB, $sw.Elapsed.TotalSeconds
}
Remove-Item $Target -Force
