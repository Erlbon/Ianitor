<#
  make-test-hive.ps1 - build a minimal, structurally valid registry hive shaped
  like a SAM hive, for testing samreset WITHOUT touching a real (locked) SAM.

  Layout: ROOT -> SAM -> Domains -> Account -> Users -> 000001F4, with values
  V (name "Administrator", NT-hash length 0x14 = not blank) and F (ACB flags =
  disabled + locked). Exercises the nk/lf/vk walk and the V/F byte edits.

  Usage: .\make-test-hive.ps1 -Out <path>
#>
param([Parameter(Mandatory)][string]$Out)
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$NONE = [uint32]::MaxValue                                # subkey-list "none" sentinel
$cells = [System.Collections.Generic.List[byte]]::new()   # hbin cell region (starts at rel 0x20)
function Add-Cell([byte[]]$data) {
    [int]$rel = 0x20 + $cells.Count                       # cell offset relative to 0x1000
    [int]$size = 4 + $data.Length
    if ($size % 8 -ne 0) { $size += (8 - ($size % 8)) }
    $cells.AddRange([BitConverter]::GetBytes([int32](-$size)))   # negative = allocated
    $cells.AddRange($data)
    for ($i = 4 + $data.Length; $i -lt $size; $i++) { $cells.Add(0) }
    return [uint32]$rel
}
function U16($v) { return [BitConverter]::GetBytes([uint16]$v) }
function U32($v) { return [BitConverter]::GetBytes([uint32]$v) }

function New-Nk([string]$name, [int]$flags, [int]$subcount, [uint32]$subloff, [int]$valcount, [uint32]$valloff) {
    $nm = [System.Text.Encoding]::ASCII.GetBytes($name)
    $d = New-Object byte[] (0x4c + $nm.Length)
    $d[0] = 0x6e; $d[1] = 0x6b                                  # 'nk'
    [Array]::Copy((U16 $flags), 0, $d, 0x02, 2)
    [Array]::Copy((U32 $subcount), 0, $d, 0x14, 4)
    [Array]::Copy((U32 $subloff),  0, $d, 0x1c, 4)
    [Array]::Copy((U32 $valcount), 0, $d, 0x24, 4)
    [Array]::Copy((U32 $valloff),  0, $d, 0x28, 4)
    [Array]::Copy((U16 $nm.Length),0, $d, 0x48, 2)
    [Array]::Copy($nm, 0, $d, 0x4c, $nm.Length)
    return (Add-Cell $d)
}
function New-Lf([uint32[]]$children) {
    $d = New-Object byte[] (4 + $children.Length * 8)
    $d[0] = 0x6c; $d[1] = 0x66                                  # 'lf'
    [Array]::Copy((U16 $children.Length), 0, $d, 2, 2)
    for ($i = 0; $i -lt $children.Length; $i++) {
        [Array]::Copy((U32 $children[$i]), 0, $d, 4 + $i * 8, 4)   # offset; hash left 0
    }
    return (Add-Cell $d)
}
function New-ValueList([uint32[]]$vks) {
    $d = New-Object byte[] ($vks.Length * 4)
    for ($i = 0; $i -lt $vks.Length; $i++) { [Array]::Copy((U32 $vks[$i]), 0, $d, $i * 4, 4) }
    return (Add-Cell $d)
}
function New-Vk([string]$name, [int]$datalen, [uint32]$dataoff) {
    $nm = [System.Text.Encoding]::ASCII.GetBytes($name)
    $d = New-Object byte[] (0x14 + $nm.Length)
    $d[0] = 0x76; $d[1] = 0x6b                                  # 'vk'
    [Array]::Copy((U16 $nm.Length), 0, $d, 0x02, 2)
    [Array]::Copy((U32 $datalen),   0, $d, 0x04, 4)
    [Array]::Copy((U32 $dataoff),   0, $d, 0x08, 4)
    [Array]::Copy((U32 3),          0, $d, 0x0c, 4)             # type REG_BINARY
    [Array]::Copy((U16 1),          0, $d, 0x10, 2)             # flags: ASCII name
    [Array]::Copy($nm, 0, $d, 0x14, $nm.Length)
    return (Add-Cell $d)
}

# ---- build V and F data ----
$V = New-Object byte[] 0x100
$nameU = [System.Text.Encoding]::Unicode.GetBytes('Administrator')   # 26 bytes
[Array]::Copy((U32 0),            0, $V, 0x0c, 4)   # name offset = 0
[Array]::Copy((U32 $nameU.Length),0, $V, 0x10, 4)   # name length
[Array]::Copy((U32 0),            0, $V, 0x9c, 4)   # LM offset
[Array]::Copy((U32 0),            0, $V, 0xa0, 4)   # LM length = 0
[Array]::Copy((U32 $nameU.Length),0, $V, 0xa8, 4)   # NT offset = after name
[Array]::Copy((U32 0x14),         0, $V, 0xac, 4)   # NT length = 0x14 (not blank)
[Array]::Copy($nameU, 0, $V, 0xcc, $nameU.Length)
for ($i = 0; $i -lt 0x14; $i++) { $V[0xcc + $nameU.Length + $i] = 0xAA }   # fake NT hash bytes

$F = New-Object byte[] 0x50
[Array]::Copy((U16 (0x0001 -bor 0x0400)), 0, $F, 0x38, 2)   # ACB: disabled + locked
[Array]::Copy((U16 5), 0, $F, 0x40, 2)                      # bad-password count (nonzero: Unlock should reset it)

# ---- second account: a Microsoft-linked, enabled user (RID 000003E9) ----
$V2 = New-Object byte[] 0x100
$name2 = [System.Text.Encoding]::Unicode.GetBytes('liveuser')
[Array]::Copy((U32 0),             0, $V2, 0x0c, 4)
[Array]::Copy((U32 $name2.Length), 0, $V2, 0x10, 4)
[Array]::Copy((U32 0),             0, $V2, 0x9c, 4)
[Array]::Copy((U32 0),             0, $V2, 0xa0, 4)
[Array]::Copy((U32 $name2.Length), 0, $V2, 0xa8, 4)
[Array]::Copy((U32 0x14),          0, $V2, 0xac, 4)
[Array]::Copy($name2, 0, $V2, 0xcc, $name2.Length)
for ($i = 0; $i -lt 0x14; $i++) { $V2[0xcc + $name2.Length + $i] = 0xBB }
$F2 = New-Object byte[] 0x50                                 # ACB 0: enabled, not locked
$IU = [System.Text.Encoding]::Unicode.GetBytes("user@example.com`0")   # InternetUserName

# ---- cells, bottom-up (so every offset is known when referenced) ----
$voff   = Add-Cell $V
$foff   = Add-Cell $F
$vkV    = New-Vk 'V' 0x100 $voff
$vkF    = New-Vk 'F' 0x50  $foff
$vlist  = New-ValueList @($vkV, $vkF)
$nkRid  = New-Nk '000001F4' 0x20 0 $NONE 2 $vlist
$v2off  = Add-Cell $V2
$f2off  = Add-Cell $F2
$iuoff  = Add-Cell $IU
$vkV2   = New-Vk 'V' 0x100 $v2off
$vkF2   = New-Vk 'F' 0x50  $f2off
$vkIU   = New-Vk 'InternetUserName' $IU.Length $iuoff
$vlist2 = New-ValueList @($vkV2, $vkF2, $vkIU)
$nkRid2 = New-Nk '000003E9' 0x20 0 $NONE 3 $vlist2
$lfUsr  = New-Lf @($nkRid, $nkRid2)
$nkUsr  = New-Nk 'Users'   0x20 2 $lfUsr 0 $NONE
$lfAcc  = New-Lf @($nkUsr)
$nkAcc  = New-Nk 'Account' 0x20 1 $lfAcc 0 $NONE
$lfDom  = New-Lf @($nkAcc)
$nkDom  = New-Nk 'Domains' 0x20 1 $lfDom 0 $NONE
$lfSam  = New-Lf @($nkDom)
$nkSam  = New-Nk 'SAM'     0x20 1 $lfSam 0 $NONE
$lfRoot = New-Lf @($nkSam)
$nkRoot = New-Nk 'ROOT'    0x20 1 $lfRoot 0 $NONE

# trailing free cell to fill the bin (positive size = free)
[int]$used = 0x20 + $cells.Count
[int]$binSize = 0x1000
[int]$free = $binSize - $used
[uint32]$freeCellOff = $NONE   # the "none" sentinel also means "no free cell was written"
if ($free -ge 8) {
    $freeCellOff = [uint32]$used
    $cells.AddRange([BitConverter]::GetBytes([int32]$free))
    for ($i = 4; $i -lt $free; $i++) { $cells.Add(0) }
}

# ---- assemble file: base block (0x1000) + hbin (0x1000) ----
$file = New-Object byte[] 0x2000
[Array]::Copy([System.Text.Encoding]::ASCII.GetBytes('regf'), 0, $file, 0x00, 4)
[Array]::Copy((U32 1), 0, $file, 0x04, 4)   # seq1
[Array]::Copy((U32 1), 0, $file, 0x08, 4)   # seq2
[Array]::Copy((U32 1), 0, $file, 0x14, 4)   # major
[Array]::Copy((U32 5), 0, $file, 0x18, 4)   # minor
[Array]::Copy((U32 1), 0, $file, 0x20, 4)   # file format = direct memory load
[Array]::Copy((U32 $nkRoot), 0, $file, 0x24, 4)      # root cell offset
[Array]::Copy((U32 0x1000),  0, $file, 0x28, 4)      # hive-bins data size
[Array]::Copy((U32 1), 0, $file, 0x2c, 4)   # clustering
# base-block checksum: XOR of the 127 dwords before 0x1fc
[uint32]$sum = 0
for ($o = 0; $o -lt 0x1fc; $o += 4) { $sum = $sum -bxor [BitConverter]::ToUInt32($file, $o) }
if ($sum -eq 0) { $sum = 1 } elseif ($sum -eq 0xffffffff) { $sum = 0xfffffffe }
[Array]::Copy((U32 $sum), 0, $file, 0x1fc, 4)

# hbin header at 0x1000
[Array]::Copy([System.Text.Encoding]::ASCII.GetBytes('hbin'), 0, $file, 0x1000, 4)
[Array]::Copy((U32 0),      0, $file, 0x1004, 4)   # this bin's offset
[Array]::Copy((U32 0x1000), 0, $file, 0x1008, 4)   # bin size
[Array]::Copy($cells.ToArray(), 0, $file, 0x1020, $cells.Count)

[System.IO.File]::WriteAllBytes($Out, $file)
Write-Host "wrote $Out ($($file.Length) bytes); root nk at 0x$('{0:x}' -f $nkRoot), RID 000001F4"
[pscustomobject]@{ RootNk = $nkRoot; FreeCellOffset = $freeCellOff }
