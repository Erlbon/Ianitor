<#
  New-ProbeVhd.ps1 - a 64 MiB FIXED .vhd for the VM round of the file-system probe (530B-535B).

    powershell -NoProfile -ExecutionPolicy Bypass -File tests\probe\New-ProbeVhd.ps1 -Out <file.vhd>

  A real GPT (protective MBR, both headers, CRC32s) with four partitions whose first sectors carry made-up signatures:
    1  8 MiB  Linux file system type   ext4 "home"
    2 16 MiB  FreeBSD ZFS type         ZFS pool "tank"
    3  8 MiB  Linux LUKS type          LUKS2 "vault"
    4  8 MiB  Linux swap type          Linux swap "swap1"
  The rest is free. A fixed VHD is the raw disk plus a 512-byte footer, so this needs no admin and no Hyper-V
  cmdlets; attaching it to the VM is a step by hand (admin). It writes only the -Out file. ASCII only.
#>
param([Parameter(Mandatory)][string]$Out)
$ErrorActionPreference = 'Stop'
$MB = 1048576; $total = 64 * $MB; $sectors = [long]($total / 512)
$d = New-Object byte[] ($total + 512)

function Put-Raw([int]$O, [byte[]]$X) { [Array]::Copy($X, 0, $script:d, $O, $X.Length) }
function Put-Ascii([int]$O, [string]$S) { Put-Raw $O ([System.Text.Encoding]::ASCII.GetBytes($S)) }
function Put-U16([int]$O, $V) { Put-Raw $O ([BitConverter]::GetBytes([uint16]$V)) }
function Put-U32([int]$O, $V) { Put-Raw $O ([BitConverter]::GetBytes([uint32]$V)) }
function Put-U64([int]$O, $V) { Put-Raw $O ([BitConverter]::GetBytes([uint64]$V)) }
function Put-U32BE([int]$O, $V) { $x = [BitConverter]::GetBytes([uint32]$V); [Array]::Reverse($x); Put-Raw $O $x }
function Put-U64BE([int]$O, $V) { $x = [BitConverter]::GetBytes([uint64]$V); [Array]::Reverse($x); Put-Raw $O $x }

$crcTable = New-Object 'uint32[]' 256
for ($n = 0; $n -lt 256; $n++) { $c = [uint32]$n; for ($k = 0; $k -lt 8; $k++) { if ($c -band 1) { $c = [uint32](3988292384 -bxor ($c -shr 1)) } else { $c = [uint32]($c -shr 1) } }; $crcTable[$n] = $c }
function Get-Crc32([int]$O, [int]$Len) {
    $c = [uint32]4294967295
    for ($i = $O; $i -lt $O + $Len; $i++) { $c = [uint32]($crcTable[($c -bxor $script:d[$i]) -band 255] -bxor ($c -shr 8)) }
    return [uint32]($c -bxor 4294967295)
}

# --- the four partitions (LBA = 512-byte sectors) ---
$parts = @(
    @{ Type = '0FC63DAF-8483-4772-8E79-3D69D8477DE4'; Start = 1 * $MB; Size = 8 * $MB; Name = 'home' },
    @{ Type = '516E7CBA-6ECF-11D6-8FF8-00022D09712B'; Start = 9 * $MB; Size = 16 * $MB; Name = 'tank' },
    @{ Type = 'CA7D7CCB-63ED-4C53-861C-1742536059CC'; Start = 25 * $MB; Size = 8 * $MB; Name = 'vault' },
    @{ Type = '0657FD6D-A4AB-43C4-84E5-0933C84B4F4F'; Start = 33 * $MB; Size = 8 * $MB; Name = 'swap' })
$uuid = [byte[]](1..16)

# ext4 "home"
$o = $parts[0].Start; Put-U16 ($o + 1024 + 56) 0xEF53; Put-U32 ($o + 1024 + 92) 4; Put-U32 ($o + 1024 + 96) 0x40; Put-Raw ($o + 1024 + 104) $uuid; Put-Ascii ($o + 1024 + 120) 'home'
# ZFS pool "tank": the label's name/value list at 16 KiB, one uberblock at 128 KiB
$o = $parts[1].Start + 16384; $d[$o] = 1; $d[$o + 1] = 1; $o += 4; Put-U32BE $o 0; Put-U32BE ($o + 4) 1; $o += 8
foreach ($pr in @(@('name', 9, 'tank'), @('pool_guid', 8, [uint64]424242))) {
    $st = $o; $o += 8; $nb = [System.Text.Encoding]::ASCII.GetBytes($pr[0])
    Put-U32BE $o $nb.Length; $o += 4; Put-Raw $o $nb; $o += (($nb.Length + 3) -band (-bnot 3)); Put-U32BE $o $pr[1]; Put-U32BE ($o + 4) 1; $o += 8
    if ($pr[1] -eq 9) { $sb = [System.Text.Encoding]::ASCII.GetBytes($pr[2]); Put-U32BE $o $sb.Length; $o += 4; Put-Raw $o $sb; $o += (($sb.Length + 3) -band (-bnot 3)) }
    else { Put-U64BE $o $pr[2]; $o += 8 }
    Put-U32BE $st ($o - $st); Put-U32BE ($st + 4) ($o - $st)
}
Put-U64 ($parts[1].Start + 131072) ([uint64]0x00bab10c)
# LUKS2 "vault"
$o = $parts[2].Start; Put-Raw $o ([byte[]]@(0x4C, 0x55, 0x4B, 0x53, 0xBA, 0xBE, 0, 2)); Put-Ascii ($o + 24) 'vault'; Put-Ascii ($o + 168) 'c0ffee00-1111-2222-3333-444455556666'
# Linux swap "swap1"
$o = $parts[3].Start; Put-Ascii ($o + 4096 - 10) 'SWAPSPACE2'; Put-U32 ($o + 1024) 1; Put-Raw ($o + 1036) $uuid; Put-Ascii ($o + 1052) 'swap1'

# --- GPT ---
function Get-GuidBytes([string]$G) { return ([guid]$G).ToByteArray() }
function Write-Entries([int]$At) {
    for ($i = 0; $i -lt $parts.Count; $i++) {
        $e = $At + $i * 128; $p = $parts[$i]
        Put-Raw $e (Get-GuidBytes $p.Type); Put-Raw ($e + 16) ([guid]::NewGuid().ToByteArray())
        Put-U64 ($e + 32) ([uint64]($p.Start / 512)); Put-U64 ($e + 40) ([uint64](($p.Start + $p.Size) / 512 - 1))
        Put-Raw ($e + 56) ([System.Text.Encoding]::Unicode.GetBytes($p.Name))
    }
}
Write-Entries 1024
$backupEntries = [int](($sectors - 33) * 512)
[Array]::Copy($d, 1024, $d, $backupEntries, 16384)
$entCrc = Get-Crc32 1024 16384
$diskGuid = [guid]::NewGuid().ToByteArray()
function Write-Header([int]$At, [long]$My, [long]$Other, [long]$EntLba) {
    Put-Ascii $At 'EFI PART'; Put-U32 ($At + 8) 0x00010000; Put-U32 ($At + 12) 92; Put-U32 ($At + 16) 0; Put-U32 ($At + 20) 0
    Put-U64 ($At + 24) ([uint64]$My); Put-U64 ($At + 32) ([uint64]$Other); Put-U64 ($At + 40) ([uint64]34); Put-U64 ($At + 48) ([uint64]($sectors - 34))
    Put-Raw ($At + 56) $diskGuid; Put-U64 ($At + 72) ([uint64]$EntLba); Put-U32 ($At + 80) 128; Put-U32 ($At + 84) 128; Put-U32 ($At + 88) $entCrc
    Put-U32 ($At + 16) (Get-Crc32 $At 92)
}
Write-Header 512 1 ($sectors - 1) 2
Write-Header ([int](($sectors - 1) * 512)) ($sectors - 1) 1 ($sectors - 33)
# protective MBR
$d[446 + 1] = 0; $d[446 + 2] = 2; $d[446 + 3] = 0; $d[446 + 4] = 0xEE; $d[446 + 5] = 0xFF; $d[446 + 6] = 0xFF; $d[446 + 7] = 0xFF
Put-U32 (446 + 8) 1; Put-U32 (446 + 12) ([uint32]($sectors - 1)); $d[510] = 0x55; $d[511] = 0xAA

# --- the fixed-VHD footer (big-endian), at the end ---
$f = $total
Put-Ascii $f 'conectix'; Put-U32BE ($f + 8) 2; Put-U32BE ($f + 12) 0x00010000
Put-Raw ($f + 16) ([byte[]]@(255, 255, 255, 255, 255, 255, 255, 255))
Put-U32BE ($f + 24) ([uint32]([DateTime]::UtcNow - [DateTime]'2000-01-01').TotalSeconds); Put-Ascii ($f + 28) 'ianp'; Put-U32BE ($f + 32) 0x00010000; Put-Ascii ($f + 36) 'Wi2k'
Put-U64BE ($f + 40) ([uint64]$total); Put-U64BE ($f + 48) ([uint64]$total)
# geometry by the VHD spec's algorithm
$spt = 17; $cth = [long][Math]::Floor($sectors / $spt); $heads = [long][Math]::Floor(($cth + 1023) / 1024); if ($heads -lt 4) { $heads = 4 }
if ($cth -ge $heads * 1024 -or $heads -gt 16) { $spt = 31; $heads = 16; $cth = [long][Math]::Floor($sectors / $spt) }
if ($cth -ge $heads * 1024) { $spt = 63; $heads = 16; $cth = [long][Math]::Floor($sectors / $spt) }
$cyl = [long][Math]::Floor($cth / $heads)
$d[$f + 56] = [byte](($cyl -shr 8) -band 255); $d[$f + 57] = [byte]($cyl -band 255); $d[$f + 58] = [byte]$heads; $d[$f + 59] = [byte]$spt
Put-U32BE ($f + 60) 2
Put-Raw ($f + 68) ([guid]::NewGuid().ToByteArray())
$sum = [uint32]0; for ($i = $f; $i -lt $f + 512; $i++) { $sum = [uint32](($sum + $d[$i]) % 4294967296) }
Put-U32BE ($f + 64) ([uint32](4294967295 - $sum))

[System.IO.File]::WriteAllBytes($Out, $d)
'wrote ' + $Out + ' (' + ($d.Length) + ' bytes: 64 MiB GPT disk + VHD footer)'
