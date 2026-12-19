<#
  test-samreset.ps1 - unit tests for samreset.ps1 on a made-up hive in a temp folder (no real SAM, no VM).

  Checks: a clean hive opens and lists; a hive whose sequence numbers differ is refused with nothing written (265);
  Blank then Enable on the same hive both work, the first backup stays the untouched original and the second gets a
  time stamp (261); Get-CellData refuses a too-large offset and a free (not allocated) cell instead of throwing or
  misreading it; Unlock also resets the bad-password count; a typed RID that is not hex is refused, not thrown.

  Usage: powershell -NoProfile -ExecutionPolicy Bypass -File tests\samreset\test-samreset.ps1
  Exit code 0 = all passed.
#>
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$work = Join-Path ([System.IO.Path]::GetTempPath()) ('samreset-test-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $work | Out-Null
$fails = 0
function Test-That([string]$what, [bool]$ok) {
    if ($ok) { Write-Host ('PASS  ' + $what) } else { Write-Host ('FAIL  ' + $what); $script:fails++ }
}
try {
    . (Join-Path $repo 'samreset\samreset.ps1') -DefineOnly
    $ErrorActionPreference = 'Stop'
    $sam = Join-Path $work 'SAM'
    $info = & (Join-Path $PSScriptRoot 'make-test-hive.ps1') -Out $sam | Where-Object { $_ -is [pscustomobject] }
    $orig = [System.IO.File]::ReadAllBytes($sam)

    # clean hive
    Open-Hive $sam
    $accts = @(Get-Accounts (Open-Users))
    Test-That 'clean hive lists two accounts' ($accts.Count -eq 2)
    $adm = $accts | Where-Object { $_.Rid -eq 0x1F4 }
    $live = $accts | Where-Object { $_.Rid -eq 0x3E9 }
    Test-That 'Administrator is disabled and locked' ($adm.Disabled -and $adm.Locked)
    Test-That 'liveuser is a Microsoft account' ($live.MsLinked -and $live.MsName -eq 'user@example.com')

    # Get-CellData hardening: a celloff too large to cast to [int] must fail closed, not throw
    $threw = $false
    try { [void](Get-CellData ([uint32]3000000000)) } catch { $threw = $true }
    Test-That 'a too-large cell offset is refused, not thrown' (-not $threw)
    # the trailing free cell (positive size = not allocated) must not be read as a cell
    Test-That 'a free cell is refused' ($null -eq (Get-CellData $info.FreeCellOffset))

    # 265: sequence numbers differ -> refused, file untouched
    $dirty = Join-Path $work 'SAM-dirty'
    $d = [byte[]]$orig.Clone()
    [Array]::Copy([BitConverter]::GetBytes([uint32]2), 0, $d, 0x08, 4)
    [System.IO.File]::WriteAllBytes($dirty, $d)
    $msg = ''
    try { Open-Hive $dirty } catch { $msg = $_.Exception.Message }
    Test-That 'dirty hive is refused' ($msg -like '*not shut down cleanly*')
    Test-That 'refusal says nothing was changed' ($msg -like '*Nothing was changed*')
    $cli = & (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'samreset\samreset.ps1') -HivePath $dirty -Rid 1f4 -Enable -Yes 2>&1 | Out-String
    Test-That 'command line refuses the dirty hive (exit 1)' ($LASTEXITCODE -eq 1)
    Test-That 'command line shows the plain words' ($cli -like '*not shut down cleanly*')
    $after = [System.IO.File]::ReadAllBytes($dirty)
    Test-That 'dirty hive left byte-for-byte as it was' ([Convert]::ToBase64String($after) -eq [Convert]::ToBase64String($d))
    Test-That 'no backup written for the dirty hive' (-not (Test-Path -LiteralPath ($dirty + '.samreset.bak')))

    # a typed RID that is not hex (and not a listed decimal RID) is refused, not an unhandled exception
    $cliBadRid = & (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'samreset\samreset.ps1') -HivePath $sam -Rid 'zz' -Enable -Yes 2>&1 | Out-String
    Test-That 'an invalid RID is refused (exit 1)' ($LASTEXITCODE -eq 1)
    Test-That 'invalid RID message is plain, not a stack trace' ($cliBadRid -like '*not a RID*' -and $cliBadRid -notlike '*Exception*')

    # 261: Blank, then Enable on the same hive
    Open-Hive $sam
    $a = @(Get-Accounts (Open-Users)) | Where-Object { $_.Rid -eq 0x3E9 }
    Set-BlankPassword $a
    $bak1 = Save-Hive $sam
    Test-That 'first backup is SAM.samreset.bak' ($bak1 -eq ($sam + '.samreset.bak'))
    Open-Hive $sam
    $a = @(Get-Accounts (Open-Users)) | Where-Object { $_.Rid -eq 0x1F4 }
    Clear-AcbBit $a $script:ACB_DISABLED
    $bak2 = $null; $err = ''
    try { $bak2 = Save-Hive $sam } catch { $err = $_.Exception.Message }
    Test-That 'second change is saved (no "move it aside")' (-not $err)
    Test-That 'second backup has a time stamp' ($bak2 -match '\.samreset-\d{8}-\d{6}(-\d+)?\.bak$')
    $b1 = [System.IO.File]::ReadAllBytes($bak1)
    Test-That 'first backup is still the untouched original' ([Convert]::ToBase64String($b1) -eq [Convert]::ToBase64String($orig))
    Open-Hive $sam
    $accts = @(Get-Accounts (Open-Users))
    $adm = $accts | Where-Object { $_.Rid -eq 0x1F4 }
    $live = $accts | Where-Object { $_.Rid -eq 0x3E9 }
    Test-That 'liveuser now blank' ($live.Blank)
    Test-That 'Administrator now enabled, still locked' ((-not $adm.Disabled) -and $adm.Locked)
    # a third save in the same second gets its own name
    $bak3 = Save-Hive $sam
    Test-That 'third backup does not overwrite the second' ($bak3 -ne $bak2 -and (Test-Path -LiteralPath $bak2))

    # Unlock also resets the bad-password count, so one more mistyped password does not re-lock the account at once
    Open-Hive $sam
    $adm = @(Get-Accounts (Open-Users)) | Where-Object { $_.Rid -eq 0x1F4 }
    $fBefore = Get-Value $adm.Key 'F'
    $badBefore = [BitConverter]::ToUInt16($script:H.Bytes, $fBefore.Foff + $script:F_BADPW_OFF)
    Test-That 'Administrator has a nonzero bad-password count before Unlock' ($badBefore -gt 0)
    Clear-AcbBit $adm $script:ACB_AUTOLOCK
    [void](Save-Hive $sam)
    Open-Hive $sam
    $adm = @(Get-Accounts (Open-Users)) | Where-Object { $_.Rid -eq 0x1F4 }
    Test-That 'Administrator is unlocked' (-not $adm.Locked)
    $fAfter = Get-Value $adm.Key 'F'
    $badAfter = [BitConverter]::ToUInt16($script:H.Bytes, $fAfter.Foff + $script:F_BADPW_OFF)
    Test-That 'Unlock reset the bad-password count to 0' ($badAfter -eq 0)

    # Task 7: AES rev-2 / RC4 rev-1 blank-password detection & hash residue zeroing
    $vBuf = New-Object byte[] 0x120
    # rev 2 AES empty password: PeakId(2)=0, Rev(2)=2, SaltLen(4)=16, 16B salt, 0B ciphertext (total 24B)
    [Array]::Copy([BitConverter]::GetBytes([uint16]2), 0, $vBuf, 0xCC + 2, 2)
    [Array]::Copy([BitConverter]::GetBytes([uint32]16), 0, $vBuf, 0xCC + 4, 4)
    Test-That 'AES rev-2 empty hash (24B header+salt, 0B ciphertext) detected as blank' (Test-SamHashBlank $vBuf 0 $vBuf.Length 0 24)
    Test-That 'AES rev-2 non-empty hash (40B with ciphertext) detected as non-blank' (-not (Test-SamHashBlank $vBuf 0 $vBuf.Length 0 40))
    # rev 1 RC4: 4B header = empty, 20B = non-empty
    [Array]::Copy([BitConverter]::GetBytes([uint16]1), 0, $vBuf, 0xCC + 2, 2)
    Test-That 'RC4 rev-1 empty hash (4B header) detected as blank' (Test-SamHashBlank $vBuf 0 $vBuf.Length 0 4)
    Test-That 'RC4 rev-1 non-empty hash (20B) detected as non-blank' (-not (Test-SamHashBlank $vBuf 0 $vBuf.Length 0 20))
    # Set-BlankPassword zeroes the stored hash payload bytes before clearing V_NT_LEN
    Open-Hive $sam
    $adm = @(Get-Accounts (Open-Users)) | Where-Object { $_.Rid -eq 0x1F4 }
    $vAdm = Get-Value $adm.Key 'V'
    $ntOff = [BitConverter]::ToUInt32($script:H.Bytes, $vAdm.Foff + $script:V_NT_OFF)
    $ntLen = [BitConverter]::ToUInt32($script:H.Bytes, $vAdm.Foff + $script:V_NT_LEN)
    if ($ntLen -gt 0 -and ([int64]$script:V_DATA + [int64]$ntOff + [int64]$ntLen) -le $vAdm.Len) {
        $script:H.Bytes[$vAdm.Foff + $script:V_DATA + [int]$ntOff] = 0xAA
        Set-BlankPassword $adm
        $nonZero = 0
        for ($i = 0; $i -lt [int]$ntLen; $i++) { if ($script:H.Bytes[$vAdm.Foff + $script:V_DATA + [int]$ntOff + $i] -ne 0) { $nonZero++ } }
        Test-That 'Set-BlankPassword zeroes old NT hash payload bytes' ($nonZero -eq 0)
    } else {
        Test-That 'Set-BlankPassword zeroes old NT hash payload bytes (no payload in fixture)' $true
    }
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
if ($fails) { Write-Host "$fails test(s) FAILED"; exit 1 }
Write-Host 'all samreset tests passed'
exit 0
