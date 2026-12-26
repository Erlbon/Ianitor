# Test-SecureBootCheck.ps1 - host test for Hardware's Secure Boot certificate check (730-737A, 2 Dec 2026).
# Synthetic EFI_SIGNATURE_LISTs with self-signed certificates (made in memory; no files, no fixed paths), plus, when
# this PC has them, Windows' own Secure Boot update payloads (C:\Windows\System32\SecureBootUpdates, read only) for
# the real Microsoft thumbprints. Never reads or writes a firmware variable except one read-only Read-UvVariable call.
# Exit code = number of failures. ASCII only.
$ErrorActionPreference = 'Stop'
$repo = Split-Path (Split-Path $PSScriptRoot)
. (Join-Path $repo 'owntools\IanitorUefiVars.ps1')
. (Join-Path $repo 'owntools\IanitorHardware.ps1')

$script:fail = 0
function Check([string]$Name, [bool]$Ok, [string]$Detail = '') {
    if ($Ok) { Write-Host ('ok   ' + $Name) } else { $script:fail++; Write-Host ('FAIL ' + $Name + $(if ($Detail) { ' - ' + $Detail } else { '' })) }
}

$x509 = [guid]'a5c059a1-94e4-4aa7-87b5-ab155c2bf072'
$sha = [guid]'c1c41626-504c-4092-aca9-41f936934328'
$ms = [guid]'77fa9abd-0359-4d32-bd60-28f4e78f784b'
$svnOwner = [guid]'9d132b6c-59d5-4388-ab1c-185cfcb2eb92'

function New-SigList([guid]$Type, [byte[][]]$Items, [guid]$Owner = $ms) {
    # one EFI_SIGNATURE_LIST; X509 lists hold one certificate each (sizes differ), hash lists many
    $sigSize = 16 + $Items[0].Length
    $ms2 = New-Object IO.MemoryStream
    $w = New-Object IO.BinaryWriter($ms2)
    $w.Write($Type.ToByteArray()); $w.Write([uint32](28 + $sigSize * $Items.Count)); $w.Write([uint32]0); $w.Write([uint32]$sigSize)
    foreach ($i in $Items) { $w.Write($Owner.ToByteArray()); $w.Write($i) }
    $w.Flush(); return $ms2.ToArray()
}
function Join-Bytes([byte[][]]$Parts) { $l = New-Object System.Collections.Generic.List[byte]; foreach ($p in $Parts) { if ($p) { $l.AddRange($p) } }; return , $l.ToArray() }
function New-TestCert([string]$Cn) {
    $rsa = [System.Security.Cryptography.RSA]::Create(2048)
    $req = New-Object System.Security.Cryptography.X509Certificates.CertificateRequest(('CN=' + $Cn), $rsa,
        [System.Security.Cryptography.HashAlgorithmName]::SHA256, [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
    return $req.CreateSelfSigned([DateTimeOffset]::Now.AddDays(-1), [DateTimeOffset]::Now.AddYears(5))
}
function CertList($C) { New-SigList $x509 @(, $C.RawData) }
function Get-Row($V, [string]$Label) { ($V | Where-Object { $_[0] -eq $Label } | Select-Object -First 1) }

# --- synthetic certificates, one per known key; the known table points at THEIR thumbprints ---
$certs = @{}
foreach ($k in $script:HwSbKnown) { $certs[$k.Key] = New-TestCert ($k.Cn + ' (test)') }
$known = @($script:HwSbKnown | ForEach-Object { $h = $_.Clone(); $h.Thumb = $certs[$_.Key].Thumbprint; $h })
$pkCert = New-TestCert 'Test Maker PK'
$other = New-TestCert 'Test Maker UEFI CA'
$one = [byte[]]@(1); $zero = [byte[]]@(0)
$hashes = [byte[][]]@((New-Object byte[] 32), ([byte[]](1..32)), ([byte[]](33..64)))

# 1. parser: two lists, the entries and their types
$blob = Join-Bytes @((CertList $certs['pca2011']), (New-SigList $sha $hashes))
$e = ConvertFrom-UvSignatureList $blob
Check 'parser reads 1 X509 + 3 SHA256' (@($e | Where-Object Type -eq 'X509').Count -eq 1 -and @($e | Where-Object Type -eq 'SHA256').Count -eq 3)
Check 'parser builds the certificate' ($e[0].Cert -and $e[0].Cert.Thumbprint -eq $certs['pca2011'].Thumbprint)
Check 'parser hash as hex' ($e[2].Hash -eq ((1..32 | ForEach-Object { ([byte]$_).ToString('X2') }) -join ''))
# 2. a broken (cut) list keeps what was read before it and does not throw
$cut = $blob[0..($blob.Length - 40)]
$e2 = $null; try { $e2 = ConvertFrom-UvSignatureList ([byte[]]$cut) } catch {}
Check 'cut list: no throw, first list kept' ($null -ne $e2 -and @($e2).Count -eq 1)
$e0 = ConvertFrom-UvSignatureList $null
Check 'empty input gives no entries' ($e0.Count -eq 0)

$base = @{ PK = (CertList $pkCert); KEK = (Join-Bytes @((CertList $certs['kek2011']), (CertList $certs['kek2023'])))
           SecureBoot = $one; SetupMode = $zero; AuditMode = $zero; DeployedMode = $zero }

# 3. a normal PC: both Windows signings and Linux
$v = $base.Clone(); $v.db = Join-Bytes @((CertList $certs['pca2011']), (CertList $certs['win2023']), (CertList $certs['uefi2011']), (CertList $other)); $v.dbx = New-SigList $sha $hashes
$S = ConvertTo-HwSecureBoot -Vars $v -Known $known
$V2 = Get-HwSbVerdict $S
Check 'normal: 2011 yes' ($S.Win2011 -eq $true)
Check 'normal: 2023 yes' ($S.Win2023 -eq $true)
Check 'normal: Linux yes (UEFI CA 2011)' ($S.Linux -eq $true -and (Get-Row $V2 'Linux stick')[1] -like 'Yes - Microsoft UEFI CA 2011 is allowed')
Check 'normal: builder line says either' ((Get-Row $V2 'A stick built by Ianitor')[1] -like 'Either signing*')
Check 'normal: 3 dbx hashes, no SVN' ($S.DbxHashes -eq 3 -and @($S.Svn).Count -eq 0)
Check 'normal: unknown cert listed by name' (@($S.Db | Where-Object { -not $_.Key -and $_.Name -eq 'Test Maker UEFI CA' }).Count -eq 1)
Check 'normal: PK by its name' ($S.Pk[0].Name -eq 'Test Maker PK')
Check 'normal: KEK 2011 and 2023 known' (@($S.Kek | Where-Object Key).Count -eq 2)
Check 'normal: mode User' ((Get-HwSbMode $S)[0] -like 'On, User mode*' -and -not (Get-HwSbMode $S)[1])
Check 'normal: summary words' ((Get-HwSbShort $S) -eq '2011 + 2023 sticks')

# 4. PCA 2011 revoked in dbx (KB5025885)
$v = $base.Clone(); $v.db = Join-Bytes @((CertList $certs['pca2011']), (CertList $certs['win2023']), (CertList $certs['uefi2023'])); $v.dbx = Join-Bytes @((CertList $certs['pca2011']), (New-SigList $sha $hashes))
$S = ConvertTo-HwSecureBoot -Vars $v -Known $known; $V2 = Get-HwSbVerdict $S
Check 'revoked: 2011 no, says dbx' ($S.Win2011 -eq $false -and $S.Pca2011Revoked -and (Get-Row $V2 'Windows, signing 2011')[1] -like 'No - blocked by Microsoft''s revoked list*')
Check 'revoked: builder says only 2023' ((Get-Row $V2 'A stick built by Ianitor')[1] -like 'Only a stick built with signing 2023*')
Check 'revoked: Linux only 2023 warns about old shim' ((Get-Row $V2 'Linux stick')[1] -like '*older shim (2011) will not start')
Check 'revoked: summary words' ((Get-HwSbShort $S) -eq 'only 2023 sticks')

# 5. an old PC: no 2023 certificate, no third-party CA (Linux off)
$v = $base.Clone(); $v.db = CertList $certs['pca2011']; $v.dbx = $null
$S = ConvertTo-HwSecureBoot -Vars $v -Known $known; $V2 = Get-HwSbVerdict $S
Check 'old PC: 2023 no, says not in db' ($S.Win2023 -eq $false -and (Get-Row $V2 'Windows, signing 2023')[1] -like 'No - Windows UEFI CA 2023 is not in db')
Check 'old PC: Linux no with the firmware hint' ($S.Linux -eq $false -and (Get-Row $V2 'Linux stick')[1] -like '*Allow Microsoft 3rd party UEFI CA*')
Check 'old PC: builder says only 2011' ((Get-Row $V2 'A stick built by Ianitor')[1] -like 'Only a stick built with signing 2011*')
Check 'old PC: no dbx = 0 hashes' ($S.DbxHashes -eq 0)

# 6. Secure Boot off / Setup Mode / Audit Mode
$v = $base.Clone(); $v.db = CertList $certs['pca2011']; $v.SecureBoot = $zero
$S = ConvertTo-HwSecureBoot -Vars $v -Known $known
Check 'off: everything starts' ($S.Win2011 -and $S.Win2023 -and $S.Linux -and (Get-HwSbShort $S) -eq 'off, any stick')
Check 'off: mode row' ((Get-HwSbMode $S)[0] -like 'Off*')
$v = $base.Clone(); $v.PK = $null; $v.SetupMode = $one; $v.SecureBoot = $zero; $v.db = $null
$S = ConvertTo-HwSecureBoot -Vars $v -Known $known
Check 'setup mode: warned' ((Get-HwSbMode $S)[1] -and (Get-HwSbMode $S)[0] -like 'Setup Mode*')
$v = $base.Clone(); $v.AuditMode = $one; $v.db = CertList $certs['win2023']
$S = ConvertTo-HwSecureBoot -Vars $v -Known $known
Check 'audit mode: warned' ((Get-HwSbMode $S)[1] -and (Get-HwSbMode $S)[0] -like 'Audit Mode*')
$v = $base.Clone(); $v.DeployedMode = $one; $v.db = CertList $certs['win2023']
Check 'deployed mode: normal' ((Get-HwSbMode (ConvertTo-HwSecureBoot -Vars $v -Known $known))[0] -like 'On, Deployed mode*')

# 7. thumbprint first, name only as fallback
$fake = New-TestCert 'Windows UEFI CA 2023'        # the real CN, a different key
$S = ConvertTo-HwSecureBoot -Vars (@{ db = (CertList $fake); SecureBoot = $one }) -Known $known
Check 'name match counts, marked (by name)' ($S.Db[0].Key -eq 'win2023' -and $S.Db[0].ByName)
$k2 = @($known | ForEach-Object { $h = $_.Clone(); if ($h.Key -eq 'pca2011') { $h.Thumb = $fake.Thumbprint }; $h })
$S = ConvertTo-HwSecureBoot -Vars (@{ db = (CertList $fake); SecureBoot = $one }) -Known $k2
Check 'thumbprint beats name' ($S.Db[0].Key -eq 'pca2011' -and -not $S.Db[0].ByName)

# 8. SVN entries are counted apart from blocked hashes
$svnData = New-Object byte[] 32; $svnData[0] = 1
$app = ([guid]'9d132b61-59d5-4388-ab1c-185c3cb2eb92').ToByteArray(); [Array]::Copy($app, 0, $svnData, 1, 16); $svnData[19] = 12
$v = $base.Clone(); $v.db = CertList $certs['win2023']; $v.dbx = Join-Bytes @((New-SigList $sha $hashes), (New-SigList $sha @(, $svnData) $svnOwner))
$S = ConvertTo-HwSecureBoot -Vars $v -Known $known
Check 'SVN apart: 3 hashes, 1 SVN 12.0' ($S.DbxHashes -eq 3 -and @($S.Svn).Count -eq 1 -and $S.Svn[0].Version -eq '12.0' -and $S.Svn[0].App -eq '9d132b61-59d5-4388-ab1c-185c3cb2eb92')

# 9. not readable (host without elevation / BIOS): no claims
$nr = [pscustomobject]@{ Read = $false; Why = 'test'; On = $true }
$V2 = Get-HwSbVerdict $nr
Check 'unread: Not available, no builder line' ((Get-Row $V2 'Windows, signing 2011')[1] -eq 'Not available' -and -not (Get-Row $V2 'A stick built by Ianitor'))
Check 'unread: mode does not claim User mode' ((Get-HwSbMode $nr)[0] -notlike '*User mode*')
Check 'unread: no summary words' ($null -eq (Get-HwSbShort $nr))
$nr.On = $false
Check 'unread but registry off: any stick' ((Get-HwSbShort $nr) -eq 'off, any stick')

# 10. the report part (737A): thumbprints and valid-until
$v = $base.Clone(); $v.db = Join-Bytes @((CertList $certs['pca2011']), (CertList $certs['win2023'])); $v.dbx = New-SigList $sha $hashes
$rep = (Format-HwSbReport (ConvertTo-HwSecureBoot -Vars $v -Known $known)) -join "`n"
Check 'report: thumbprint of PCA 2011' ($rep -match [regex]::Escape($certs['pca2011'].Thumbprint))
Check 'report: valid until + dbx count' ($rep -match 'valid until' -and $rep -match 'Revoked file hashes \(dbx\): 3')

# 10b. a PC with no keys at all (Gigabyte B450, 26 Dec 2026): PK and db are not there, but SetupMode is 1: Setup Mode, not an error
$S = & {
    function Read-UvVariable([string]$Name) { $b = $(if ($Name -eq 'SetupMode') { , [byte[]](1) } elseif ($Name -eq 'SecureBoot') { , [byte[]](0) }); [pscustomobject]@{ Bytes = $b; Error = $(if ($b) { 0 } else { 203 }) } }
    Get-HwSecureBoot
}
Check 'no keys, SetupMode 1: read, Setup Mode, any stick starts' ($S.Read -and $S.SetupMode -and $S.Win2011 -and $S.Win2023 -and $S.Linux) ([string]$S.Why)
Check 'the board maker''s "Serial number" is not a serial number' ($null -eq (Get-HwClean 'Serial number') -and (Get-HwClean 'S41GNX0K') -eq 'S41GNX0K')

# 11. the reader itself: one read-only call, must not throw (1314 unelevated, 0 elevated, 1 on a BIOS boot)
$r = $null; try { $r = Read-UvVariable 'SecureBoot' } catch {}
Check 'Read-UvVariable answers' ($null -ne $r -and @(0, 1, 203, 1314) -contains [int]$r.Error) $(if ($r) { 'error ' + $r.Error } else { 'threw' })

# 12. real Microsoft certificates from Windows' own update payloads (only when this PC has them)
$sbu = Join-Path $env:windir 'System32\SecureBootUpdates'
function Read-Payload([string]$Name) {
    # an authenticated variable payload: EFI_TIME (16) + WIN_CERTIFICATE (its dwLength), then the signature lists
    $p = Join-Path $sbu $Name; if (-not (Test-Path -LiteralPath $p)) { return $null }
    $b = [IO.File]::ReadAllBytes($p); $off = 16 + [BitConverter]::ToUInt32($b, 16)
    $d = New-Object byte[] ($b.Length - $off); [Array]::Copy($b, $off, $d, 0, $d.Length); return , $d
}
$w23 = Read-Payload 'DBUpdate1P2023.bin'; $u23 = Read-Payload 'DBUpdate3P2023.bin'; $o23 = Read-Payload 'DBUpdateOROM2023.bin'
$pca = Read-Payload 'DBXUpdate2024.bin'; $svnP = Read-Payload 'DBXUpdateSVN.bin'
if ($w23 -and $u23 -and $o23 -and $pca) {
    $S = ConvertTo-HwSecureBoot -Vars (@{ db = (Join-Bytes @($pca, $w23, $u23, $o23)); dbx = (Join-Bytes @($pca, $svnP)); SecureBoot = $one; SetupMode = $zero })
    $keys = @($S.Db | Where-Object { $_.Key -and -not $_.ByName } | ForEach-Object { $_.Key })
    Check 'real: 4 Microsoft certs known by thumbprint' (($keys -join ',') -eq 'pca2011,win2023,uefi2023,orom2023') ($keys -join ',')
    Check 'real: DBXUpdate2024 = PCA 2011 revocation' ($S.Pca2011Revoked -and $S.Win2011 -eq $false -and $S.Win2023)
    if ($svnP) { Check 'real: DBXUpdateSVN entries are all SVN' (@($S.Svn).Count -ge 1 -and $S.DbxHashes -eq 0) ([string]@($S.Svn).Count + ' svn, ' + $S.DbxHashes + ' hashes') }
} else { Write-Host 'skip real-payload checks (no SecureBootUpdates folder on this PC)' }

Write-Host ''
Write-Host ('Secure Boot check: ' + $script:fail + ' failure(s)')
exit $script:fail
