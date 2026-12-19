<#
  samreset.ps1 - Ianitor offline password-reset (blank only), PowerShell build.

  Lists local accounts in an offline SAM hive and offers blank / unlock /
  enable. It clears a local account's stored password-hash LENGTH in the SAM
  'V' structure; it does NOT read, decrypt or crack any hash, and never sets a
  chosen password. For machines the owner controls. Defensive rescue use.

  Same spec as the C build (see ..\DESIGN.md). In-place, same-length byte edits
  only - no registry cell is resized, so hive structure and the base-block
  checksum are untouched.

  Usage:
    .\samreset.ps1 -HivePath <SAM> [-List]
    .\samreset.ps1 -HivePath <SAM> -Rid <hex> -Blank  [-Yes]
    .\samreset.ps1 -HivePath <SAM> -Rid <hex> -Unlock [-Yes]
    .\samreset.ps1 -HivePath <SAM> -Rid <hex> -Enable [-Yes]
    .\samreset.ps1 -DefineOnly       # just load functions (for tests)
#>
[CmdletBinding()]
param(
    [string]$HivePath,
    [string]$Rid,
    [switch]$List,
    [switch]$Blank,
    [switch]$Unlock,
    [switch]$Enable,
    [switch]$Yes,
    [switch]$DefineOnly
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

# ACB account-control flag bits (word at F+0x38)
$script:ACB_DISABLED = 0x0001
$script:ACB_AUTOLOCK = 0x0400
# V-structure descriptor field offsets (see DESIGN.md)
$script:V_NAME_OFF = 0x0c
$script:V_NAME_LEN = 0x10
$script:V_LM_OFF   = 0x9c
$script:V_LM_LEN   = 0xa0
$script:V_NT_OFF   = 0xa8
$script:V_NT_LEN   = 0xac
$script:V_DATA     = 0xcc
$script:F_ACB_OFF   = 0x38
$script:F_BADPW_OFF = 0x40   # bad-password count, 2 bytes (winreg-kb: F offset 0x40)

# ---- hive state ------------------------------------------------------------
# $script:H = @{ Bytes = [byte[]]; Len = int; Root = uint32 }

function Rd16([int]$o) { return [BitConverter]::ToUInt16($script:H.Bytes, $o) }
function Rd32([int]$o) { return [BitConverter]::ToUInt32($script:H.Bytes, $o) }
function Wr16([int]$o, [uint16]$v) {
    $bs = [BitConverter]::GetBytes([uint16]$v); [Array]::Copy($bs, 0, $script:H.Bytes, $o, 2)
}
function Wr32([int]$o, [uint32]$v) {
    $bs = [BitConverter]::GetBytes([uint32]$v); [Array]::Copy($bs, 0, $script:H.Bytes, $o, 4)
}

# Resolve a cell offset to @{ Foff; Len } (data after the 4-byte size), bounds-checked.
function Get-CellData([uint32]$celloff) {
    if ($celloff -eq 0 -or $celloff -eq [uint32]::MaxValue) { return $null }
    # 64-bit math: a uint32 celloff cast straight to [int] throws when it is above Int32.MaxValue.
    [int64]$foff64 = 0x1000 + [int64]$celloff
    if ($foff64 + 4 -gt $script:H.Len) { return $null }
    [int]$foff = [int]$foff64
    [int]$sz = [BitConverter]::ToInt32($script:H.Bytes, $foff)
    # a cell's size is negative when allocated, positive (or 0) when free; [int]::MinValue has no positive Abs.
    if ($sz -ge 0 -or $sz -eq [int]::MinValue) { return $null }
    [int]$asz = -$sz
    if ($asz -lt 4 -or ($foff64 + $asz) -gt $script:H.Len) { return $null }
    return @{ Foff = $foff + 4; Len = $asz - 4 }
}

# File offset of an nk signature. $null on failure.
function Get-NkFoff([uint32]$ref) {
    $c = Get-CellData $ref
    if ($null -eq $c -or $c.Len -lt 0x4c) { return $null }
    $b = $script:H.Bytes
    if ($b[$c.Foff] -ne 0x6e -or $b[$c.Foff + 1] -ne 0x6b) { return $null }  # 'nk'
    return $c.Foff
}

# Number of child nk in a subkey list (recurses ri).
function Get-SlCount([uint32]$sloff, [int]$depth) {
    if ($depth -gt 8) { return 0 }
    $c = Get-CellData $sloff
    if ($null -eq $c -or $c.Len -lt 4) { return 0 }
    $b = $script:H.Bytes; $f = $c.Foff
    [int]$count = [BitConverter]::ToUInt16($b, $f + 2)
    $s0 = $b[$f]; $s1 = $b[$f + 1]
    if ($s0 -eq 0x72 -and $s1 -eq 0x69) {        # 'ri'
        if (4 + $count * 4 -gt $c.Len) { return 0 }
        [int]$tot = 0
        for ($i = 0; $i -lt $count; $i++) { $tot += Get-SlCount ([BitConverter]::ToUInt32($b, $f + 4 + $i * 4)) ($depth + 1) }
        return $tot
    }
    if ($s0 -eq 0x6c -and ($s1 -eq 0x66 -or $s1 -eq 0x68)) {   # 'lf' / 'lh'
        if (4 + $count * 8 -gt $c.Len) { return 0 }; return $count
    }
    if ($s0 -eq 0x6c -and $s1 -eq 0x69) {        # 'li'
        if (4 + $count * 4 -gt $c.Len) { return 0 }; return $count
    }
    return 0
}

# The index-th child nk offset in a subkey list (recurses ri). 0 on failure.
function Get-SlChild([uint32]$sloff, [int]$index, [int]$depth) {
    if ($depth -gt 8) { return 0 }
    $c = Get-CellData $sloff
    if ($null -eq $c -or $c.Len -lt 4) { return 0 }
    $b = $script:H.Bytes; $f = $c.Foff
    [int]$count = [BitConverter]::ToUInt16($b, $f + 2)
    $s0 = $b[$f]; $s1 = $b[$f + 1]
    if ($s0 -eq 0x72 -and $s1 -eq 0x69) {        # 'ri'
        if (4 + $count * 4 -gt $c.Len) { return 0 }
        for ($i = 0; $i -lt $count; $i++) {
            $sub = [BitConverter]::ToUInt32($b, $f + 4 + $i * 4)
            $cc = Get-SlCount $sub ($depth + 1)
            if ($index -lt $cc) { return Get-SlChild $sub $index ($depth + 1) }
            $index -= $cc
        }
        return 0
    }
    if ($s0 -eq 0x6c -and ($s1 -eq 0x66 -or $s1 -eq 0x68)) {   # 'lf'/'lh' {off,hash}
        if ($index -ge $count -or 4 + $count * 8 -gt $c.Len) { return 0 }
        return [BitConverter]::ToUInt32($b, $f + 4 + $index * 8)
    }
    if ($s0 -eq 0x6c -and $s1 -eq 0x69) {        # 'li' {off}
        if ($index -ge $count -or 4 + $count * 4 -gt $c.Len) { return 0 }
        return [BitConverter]::ToUInt32($b, $f + 4 + $index * 4)
    }
    return 0
}

function Get-NkName([int]$foff) {
    $b = $script:H.Bytes
    [int]$flags = [BitConverter]::ToUInt16($b, $foff + 0x02)
    [int]$nlen  = [BitConverter]::ToUInt16($b, $foff + 0x48)
    [int]$nf = $foff + 0x4c
    if ($nf + $nlen -gt $script:H.Len) { $nlen = 0 }
    if ($flags -band 0x0020) {
        return [System.Text.Encoding]::ASCII.GetString($b, $nf, $nlen)
    } else {
        return [System.Text.Encoding]::Unicode.GetString($b, $nf, $nlen)
    }
}

# Enumerate children; returns array of @{ Ref; Name }.
function Get-Subkeys([uint32]$parent) {
    $pf = Get-NkFoff $parent
    if ($null -eq $pf) { return @() }
    $sloff = Rd32 ($pf + 0x1c)
    [int]$total = Get-SlCount $sloff 0
    $out = @()
    for ($i = 0; $i -lt $total; $i++) {
        $ch = Get-SlChild $sloff $i 0
        $cf = Get-NkFoff $ch
        $nm = if ($null -ne $cf) { Get-NkName $cf } else { '' }
        $out += @{ Ref = $ch; Name = $nm }
    }
    return $out
}

function Find-Subkey([uint32]$parent, [string]$name) {
    foreach ($k in Get-Subkeys $parent) {
        if ($k.Name -ieq $name) { return [uint32]$k.Ref }
    }
    return 0
}

# Locate a value's data: returns @{ Foff; Len } (pointer into the buffer) or $null.
function Get-Value([uint32]$key, [string]$name) {
    $kf = Get-NkFoff $key
    if ($null -eq $kf) { return $null }
    $b = $script:H.Bytes
    [uint32]$vcount = Rd32 ($kf + 0x24)
    $vlistoff = Rd32 ($kf + 0x28)
    if ($vcount -eq 0 -or $vcount -gt 0x10000) { return $null }
    $vl = Get-CellData $vlistoff
    if ($null -eq $vl -or ([int64]$vcount * 4) -gt $vl.Len) { return $null }
    for ($i = 0; $i -lt $vcount; $i++) {
        $vkoff = [BitConverter]::ToUInt32($b, $vl.Foff + $i * 4)
        $vc = Get-CellData $vkoff
        if ($null -eq $vc -or $vc.Len -lt 0x14) { continue }
        $vf = $vc.Foff
        if ($b[$vf] -ne 0x76 -or $b[$vf + 1] -ne 0x6b) { continue }   # 'vk'
        [int]$nlen = [BitConverter]::ToUInt16($b, $vf + 0x02)
        [uint32]$dlen = [BitConverter]::ToUInt32($b, $vf + 0x04)
        $doff = [BitConverter]::ToUInt32($b, $vf + 0x08)
        [int]$flags = [BitConverter]::ToUInt16($b, $vf + 0x10)
        $inln = (($dlen -band 0x80000000) -ne 0)
        [int]$dl = [int]($dlen -band 0x7fffffff)
        if ($vf + 0x14 + $nlen -gt $script:H.Len) { $nlen = 0 }
        $vn = if ($flags -band 0x0001) {
            [System.Text.Encoding]::ASCII.GetString($b, $vf + 0x14, $nlen)
        } else {
            [System.Text.Encoding]::Unicode.GetString($b, $vf + 0x14, $nlen)
        }
        if ($vn -ine $name) { continue }
        if ($inln) {
            if ($dl -gt 4) { return $null }
            return @{ Foff = $vf + 0x08; Len = $dl }
        }
        if ($dl -gt 16344) { return $null }   # out-of-scope "big data"
        $dc = Get-CellData $doff
        if ($null -eq $dc -or $dl -gt $dc.Len) { return $null }
        return @{ Foff = $dc.Foff; Len = $dl }
    }
    return $null
}

# ---- load / write ----------------------------------------------------------
function Open-Hive([string]$path) {
    $bytes = [System.IO.File]::ReadAllBytes($path)
    if ($bytes.Length -lt 0x1000) { throw "The account file (SAM) of this Windows cannot be read. It may be damaged. Nothing was changed." }
    if ($bytes[0] -ne 0x72 -or $bytes[1] -ne 0x65 -or $bytes[2] -ne 0x67 -or $bytes[3] -ne 0x66) {
        throw "The account file (SAM) of this Windows cannot be read. It may be damaged. Nothing was changed."
    }
    # 265: the two sequence numbers in the header (0x04, 0x08) differ when Windows did not close the hive cleanly:
    # its newest changes still wait in SAM.LOG1 / SAM.LOG2. Patching the file then edits old data, and Windows may
    # replay the logs over it. Refuse; nothing is written.
    [uint32]$seq1 = [BitConverter]::ToUInt32($bytes, 0x04)
    [uint32]$seq2 = [BitConverter]::ToUInt32($bytes, 0x08)
    if ($seq1 -ne $seq2) {
        throw ("This Windows was not shut down cleanly, so its account file is not up to date. A change made now could be lost or could damage it. " +
               "Start this Windows once and shut it down fully (not Fast startup), then try again. Nothing was changed.")
    }
    $script:H = @{ Bytes = $bytes; Len = $bytes.Length; Root = [BitConverter]::ToUInt32($bytes, 0x24) }
    if ($null -eq (Get-NkFoff $script:H.Root)) { throw "The account file (SAM) of this Windows cannot be read. It may be damaged. Nothing was changed." }
}

function Save-Hive([string]$path) {
    # Backs up the hive on disk, then writes the patched bytes. Returns the backup's path.
    # 261: the FIRST backup (SAM.samreset.bak, the untouched original) is never overwritten; every later change gets
    # its own time-stamped copy (SAM.samreset-20261202-143005.bak), so Blank then Enable on the same Windows works.
    $bak = "$path.samreset.bak"
    if (Test-Path -LiteralPath $bak) {
        $stamp = (Get-Date).ToString('yyyyMMdd-HHmmss')
        $bak = "$path.samreset-$stamp.bak"
        $n = 2
        while (Test-Path -LiteralPath $bak) { $bak = "$path.samreset-$stamp-$n.bak"; $n++ }
    }
    Copy-Item -LiteralPath $path -Destination $bak      # backup the file as it is on disk now
    $tmp = "$path.samreset.tmp"
    $fs = $null
    try {
        $fs = [System.IO.File]::Open($tmp, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        $fs.Write($script:H.Bytes, 0, $script:H.Bytes.Length)
        $fs.Flush($true)
        $fs.Dispose(); $fs = $null
        [System.IO.File]::Replace($tmp, $path, [System.Management.Automation.Language.NullString]::Value)
    } catch {
        if ($fs) { try { $fs.Dispose() } catch { } }
        if (Test-Path -LiteralPath $tmp) { try { Remove-Item -LiteralPath $tmp -Force } catch { } }
        throw
    }
    return $bak
}

# ---- SAM logic -------------------------------------------------------------
function Open-Users {
    $k = Find-Subkey $script:H.Root 'SAM';     if ($k -eq 0) { return 0 }
    $k = Find-Subkey $k 'Domains';             if ($k -eq 0) { return 0 }
    $k = Find-Subkey $k 'Account';             if ($k -eq 0) { return 0 }
    $k = Find-Subkey $k 'Users';               return $k
}

function Test-HexRid([string]$name) {
    return ($name -match '^[0-9A-Fa-f]{8}$')
}

function Test-SamHashBlank([byte[]]$Bytes, [int]$Voff, [int]$Vlen, [uint32]$HashOff, [uint32]$HashLen) {
    # Windows SAM V-value NT hash entries:
    # - length 0: blanked (e.g. by samreset or chntpw)
    # - revision 1 (legacy RC4): 4-byte header + 16-byte hash; length <= 4 means empty password
    # - revision 2 (Win10 1607+ / Win11 AES): 8-byte header (PeakId, Rev=2, DataOffset/SaltLen) + Salt + ciphertext;
    #   when the password is empty, length == 8 + SaltLen (typically 24 bytes, 0 ciphertext bytes).
    if ($HashLen -eq 0) { return $true }
    if (([int64]$script:V_DATA + [int64]$HashOff + [int64]$HashLen) -gt $Vlen) { return $false }
    $hStart = $Voff + $script:V_DATA + [int]$HashOff
    if ($HashLen -ge 4) {
        [uint16]$rev = [BitConverter]::ToUInt16($Bytes, $hStart + 2)
        if ($rev -eq 1) { return ($HashLen -le 4) }
        if ($rev -eq 2 -and $HashLen -ge 8) {
            [uint32]$saltLen = [BitConverter]::ToUInt32($Bytes, $hStart + 4)
            return ([int64]$HashLen -le (8L + [int64]$saltLen))
        }
    }
    return $false
}

function Get-Accounts([uint32]$users) {
    $accts = @()
    foreach ($k in Get-Subkeys $users) {
        if (-not (Test-HexRid $k.Name)) { continue }   # skips 'Names' and anything odd
        [uint32]$rid = [Convert]::ToUInt32($k.Name, 16)
        $a = @{ Rid = $rid; Key = [uint32]$k.Ref; Name = '<V unreadable>'; Disabled = $false; Locked = $false; Blank = $false; FlagsOk = $false; MsLinked = $false; MsName = '' }
        $v = Get-Value $k.Ref 'V'
        if ($null -ne $v -and $v.Len -ge 0xb0) {
            $b = $script:H.Bytes; $vf = $v.Foff
            [uint32]$noff = [BitConverter]::ToUInt32($b, $vf + $script:V_NAME_OFF)
            [uint32]$nlen = [BitConverter]::ToUInt32($b, $vf + $script:V_NAME_LEN)
            [uint32]$ntoff = [BitConverter]::ToUInt32($b, $vf + $script:V_NT_OFF)
            [uint32]$ntlen = [BitConverter]::ToUInt32($b, $vf + $script:V_NT_LEN)
            if (([int64]$script:V_DATA + [int64]$noff + [int64]$nlen) -le $v.Len) {
                $a.Name = [System.Text.Encoding]::Unicode.GetString($b, $vf + $script:V_DATA + [int]$noff, [int]$nlen)
            }
            $a.Blank = Test-SamHashBlank $b $vf $v.Len $ntoff $ntlen
        }
        # Microsoft/Azure-linked accounts carry an InternetUserName value (the email).
        $iu = Get-Value $k.Ref 'InternetUserName'
        if ($null -ne $iu -and $iu.Len -ge 2) {
            $a.MsLinked = $true
            $s = [System.Text.Encoding]::Unicode.GetString($script:H.Bytes, $iu.Foff, $iu.Len)
            $a.MsName = $s.TrimEnd([char]0)
        }
        $f = Get-Value $k.Ref 'F'
        if ($null -ne $f -and $f.Len -ge ($script:F_ACB_OFF + 2)) {
            [int]$acb = [BitConverter]::ToUInt16($script:H.Bytes, $f.Foff + $script:F_ACB_OFF)
            $a.Disabled = (($acb -band $script:ACB_DISABLED) -ne 0)
            $a.Locked   = (($acb -band $script:ACB_AUTOLOCK) -ne 0)
            $a.FlagsOk  = $true
        }
        $accts += $a
    }
    return $accts
}

function Set-BlankPassword($acct) {
    $v = Get-Value $acct.Key 'V'
    if ($null -eq $v) { throw "The account file (SAM) of this Windows cannot be read. It may be damaged. Nothing was changed." }
    if ($v.Len -lt 0xb0) { throw "The account file (SAM) of this Windows cannot be read. It may be damaged. Nothing was changed." }
    # Zero the old stored LM/NT hash payload bytes before clearing their lengths, so old encrypted hash bytes are not left as residue.
    foreach ($pair in @(@($script:V_LM_OFF, $script:V_LM_LEN), @($script:V_NT_OFF, $script:V_NT_LEN))) {
        [uint32]$hoff = Rd32 ($v.Foff + $pair[0])
        [uint32]$hlen = Rd32 ($v.Foff + $pair[1])
        if ($hlen -gt 0 -and ([int64]$script:V_DATA + [int64]$hoff + [int64]$hlen) -le $v.Len) {
            [Array]::Clear($script:H.Bytes, $v.Foff + $script:V_DATA + [int]$hoff, [int]$hlen)
        }
    }
    Wr32 ($v.Foff + $script:V_LM_LEN) 0      # clear LM and NT stored-hash lengths
    Wr32 ($v.Foff + $script:V_NT_LEN) 0
}

function Clear-AcbBit($acct, [int]$bit) {
    $f = Get-Value $acct.Key 'F'
    if ($null -eq $f) { throw "F value not found for RID $($acct.Rid)" }
    if ($f.Len -lt ($script:F_ACB_OFF + 2)) { throw "F value too short ($($f.Len) bytes)" }
    [int]$acb = [BitConverter]::ToUInt16($script:H.Bytes, $f.Foff + $script:F_ACB_OFF)
    $acb = $acb -band (-bnot $bit)
    Wr16 ($f.Foff + $script:F_ACB_OFF) ([uint16]($acb -band 0xffff))
    # unlocking also clears the bad-password count, so one more mistyped password does not re-lock it at once
    if ($bit -eq $script:ACB_AUTOLOCK -and $f.Len -ge ($script:F_BADPW_OFF + 2)) {
        Wr16 ($f.Foff + $script:F_BADPW_OFF) 0
    }
}

function Format-Account($a) {
    $st = if ($a.Disabled) { 'disabled' } else { 'enabled' }
    if ($a.Locked) { $st += ' LOCKED' }
    if ($a.Blank)  { $st += ' blank-pw' }
    if (-not $a.FlagsOk) { $st += ' F?' }
    $line = ("  RID {0,-8} {1,-24} [{2}]" -f $a.Rid, $a.Name, $st)
    if ($a.MsLinked) {
        $who = if ($a.MsName) { $a.MsName } else { 'linked' }
        $line += "`n            * Microsoft/online account ($who) - blanking will NOT give a"
        $line += "`n              local login; enable a local admin instead."
    }
    return $line
}

# ---- front end -------------------------------------------------------------
function Invoke-Main {
    Write-Host "samreset - Ianitor offline account reset"
    Write-Host "  Clears a local account's stored hash length; does not read, decrypt or"
    Write-Host "  crack any hash. For machines you own. Use on a FULLY shut-down system"
    Write-Host "  (no fast startup/hibernation), BitLocker unlocked first.`n"

    if (-not $HivePath) {
        Write-Host "usage: .\samreset.ps1 -HivePath <SAM> [-List]"
        Write-Host "       .\samreset.ps1 -HivePath <SAM> -Rid <hex> -Blank|-Unlock|-Enable [-Yes]"
        return 2
    }
    try { Open-Hive $HivePath } catch { Write-Host ("  " + $_.Exception.Message); return 1 }
    $users = Open-Users
    if ($users -eq 0) { Write-Error "not a SAM hive (no SAM\Domains\Account\Users)"; return 1 }

    Write-Host "Local accounts in ${HivePath}:"
    $accts = @(Get-Accounts $users)
    foreach ($a in $accts) { Write-Host (Format-Account $a) }
    if ($accts.Count -eq 0) { Write-Host "  (none found)"; return 1 }

    if ($List -and -not $Rid) { return 0 }

    if (-not $Rid) {
        # VM 1 Dec 2026: the list shows RIDs in decimal but this prompt took hex, so a typed "1002" was "not found".
        # A typed answer is read as listed (decimal); a hex value (3ea, 0x3ea) still works when no decimal RID matches.
        # The -Rid parameter stays hex (tests and the docs use it).
        $typed = Read-Host "`nEnter the RID as listed above (for example 1002), or blank to quit"
        if ([string]::IsNullOrWhiteSpace($typed)) { return 0 }
        $typed = $typed.Trim()
        [uint32]$dec = 0
        if ([uint32]::TryParse($typed, [ref]$dec) -and ($accts | Where-Object { $_.Rid -eq $dec })) { $Rid = '{0:x}' -f $dec }
        else { $Rid = $typed -replace '^0[xX]', '' }
    }
    try {
        [uint32]$ridv = [Convert]::ToUInt32($Rid, 16)
    } catch {
        Write-Host "  '$Rid' is not a RID from the list above."
        return 1
    }
    $acct = $accts | Where-Object { $_.Rid -eq $ridv } | Select-Object -First 1
    if ($null -eq $acct) { Write-Error "RID $Rid not found"; return 1 }

    $actions = @()
    if ($Blank)  { $actions += 'blank' }
    if ($Unlock) { $actions += 'unlock' }
    if ($Enable) { $actions += 'enable' }
    if ($actions.Count -eq 0) {
        Write-Host ("Account:" + (Format-Account $acct))
        $c = Read-Host "Action - [b]lank password, [u]nlock, [e]nable, [q]uit"
        switch -Regex ($c) { '^[bB]' { $actions += 'blank' } '^[uU]' { $actions += 'unlock' } '^[eE]' { $actions += 'enable' } default { return 0 } }
    }

    if ($actions -contains 'blank') {
        Write-Host "`n  WARNING: blanking the password permanently loses this account's"
        Write-Host "  EFS-encrypted files and DPAPI secrets (saved browser/Wi-Fi passwords)."
        Write-Host "  Microsoft and domain accounts cannot be reset offline - enable a local admin."
        if ($acct.MsLinked) {
            $who = if ($acct.MsName) { $acct.MsName } else { 'linked' }
            Write-Host "`n  NOTE: RID $($acct.Rid) is a Microsoft/online account ($who). Blanking its"
            Write-Host "  local hash will NOT let you sign in locally - enable a local admin instead."
        }
    }
    if (-not $Yes) {
        $c = Read-Host "`nProceed and write the hive? [y/N]"
        if ($c -notmatch '^[yY]') { Write-Host "aborted; nothing written."; return 0 }
    }

    foreach ($act in $actions) {
        switch ($act) {
            'blank'  { Set-BlankPassword $acct }
            'unlock' { Clear-AcbBit $acct $script:ACB_AUTOLOCK }
            'enable' { Clear-AcbBit $acct $script:ACB_DISABLED }
        }
    }
    $bak = Save-Hive $HivePath
    Write-Host "done. Backup written to $bak"
    Write-Host "  Note: $bak holds the original account file; delete it once you confirm Windows signs in."
    return 0
}

if (-not $DefineOnly) { exit (Invoke-Main) }
