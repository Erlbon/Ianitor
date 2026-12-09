<#
  Build-VigilFakeTree.ps1 - TEST ONLY: a fake OFFLINE Windows for the Vigil tests, under <Root>\fake\: folders, tiny files
  and real registry hive files (SOFTWARE, SYSTEM, NTUSER.DAT of two users) written by tests\startupdoctor\New-TestHive.ps1.
  Same idea as Spoke-Vigil's own tests (TestData\Build-VigilTree.ps1). Nothing of this PC's registry is touched.
  -Sample: put a keylogger, remote-control programs, an SSH server, Remote Desktop, a share and an added root certificate
  in; without it the tree is a clean one.
  The last line of output is the fake tree's path. Usage: & 'tests\vigil\Build-VigilFakeTree.ps1' -Root <temp folder> [-Sample]
#>
param([Parameter(Mandatory)][string]$Root, [switch]$Sample)
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'startupdoctor\New-TestHive.ps1')
New-Item -ItemType Directory -Force -Path $Root | Out-Null
$T = Join-Path $Root 'fake'
if (Test-Path -LiteralPath $T) { Remove-Item -LiteralPath $T -Recurse -Force }

function New-VfFile([string]$Rel, [string]$Text = 'x') {
    $p = Join-Path $T $Rel
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $p) | Out-Null
    Set-Content -LiteralPath $p -Value $Text -Encoding ASCII
}

function New-VfCert([string]$Subject) {
    # a self-signed root certificate in the registry blob format (property 32 = the certificate): -> @{ Blob; Thumb }
    $key = [System.Security.Cryptography.RSA]::Create(2048)
    $req = New-Object System.Security.Cryptography.X509Certificates.CertificateRequest($Subject, $key, [System.Security.Cryptography.HashAlgorithmName]::SHA256, [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
    $req.CertificateExtensions.Add((New-Object System.Security.Cryptography.X509Certificates.X509BasicConstraintsExtension($true, $false, 0, $true)))
    $cert = $req.CreateSelfSigned([DateTimeOffset]::UtcNow.AddDays(-30), [DateTimeOffset]::UtcNow.AddYears(5))
    $der = $cert.RawData
    $blob = New-Object byte[] (12 + $der.Length)
    [BitConverter]::GetBytes([uint32]32).CopyTo($blob, 0); [BitConverter]::GetBytes([uint32]1).CopyTo($blob, 4)
    [BitConverter]::GetBytes([uint32]$der.Length).CopyTo($blob, 8); $der.CopyTo($blob, 12)
    $r = @{ Blob = $blob; Thumb = $cert.Thumbprint }
    $cert.Dispose(); $key.Dispose()
    return $r
}

$cfg = Join-Path $T 'Windows\System32\config'
New-Item -ItemType Directory -Force -Path $cfg | Out-Null
New-VfFile 'Program Files\Mozilla Firefox\firefox.exe'
New-VfFile 'Windows\System32\notepad.exe'
New-VfFile 'Windows\System32\ntoskrnl.exe'
New-VfFile 'Users\alice\Documents\notes.txt'
New-VfFile 'Users\bob\Documents\notes.txt'

$software = @( @{ K = 'Microsoft\Windows\CurrentVersion\Run'; V = [ordered]@{ Dummy = @('SZ', 'x') } } )
$system = @(
    @{ K = 'Select'; V = [ordered]@{ Current = @('DWORD', 1) } },
    @{ K = 'ControlSet001\Services\Dnscache'; V = [ordered]@{ Start = @('DWORD', 2) } }
)
$alice = @( @{ K = 'Software\Dummy'; V = [ordered]@{ A = @('SZ', 'x') } } )
$bob = $alice

if ($Sample) {
    New-VfFile 'Program Files\AKProg\AKProg.exe'                           # Actual Keylogger (listed)
    New-VfFile 'Windows\winipbin\mrstch.exe'                               # InterGuard (listed)
    New-VfFile 'Users\alice\AppData\Roaming\AnyDesk\ad.trace'              # remote control in a user's AppData
    New-VfFile 'Program Files\RustDesk\rustdesk.exe'                       # remote control
    $system += @{ K = 'ControlSet001\Services\tsvchst'; V = [ordered]@{ Start = @('DWORD', 2) } }       # Teramind (listed)
    $system += @{ K = 'ControlSet001\Services\sshd'; V = [ordered]@{ Start = @('DWORD', 2) } }          # OpenSSH server on
    $system += @{ K = 'ControlSet001\Control\Terminal Server'; V = [ordered]@{ fDenyTSConnections = @('DWORD', 0) } }
    $system += @{ K = 'ControlSet001\Services\LanmanServer\Shares'; V = [ordered]@{ Data = @('MULTI', [string[]]@('CSCFlags=0', 'Path=D:\Data')) } }
    $c = New-VfCert 'CN=Acme Corp Proxy Root'
    $software += @{ K = ('Microsoft\SystemCertificates\ROOT\Certificates\' + $c.Thumb); V = [ordered]@{ Blob = @('BINARY', $c.Blob) } }
    $alice += @{ K = ('Software\Microsoft\SystemCertificates\Root\Certificates\' + $c.Thumb); V = [ordered]@{ Blob = @('BINARY', $c.Blob) } }
}

Write-TestHive -Path (Join-Path $cfg 'SOFTWARE') -Spec $software -FileName 'SOFTWARE'
Write-TestHive -Path (Join-Path $cfg 'SYSTEM') -Spec $system -FileName 'SYSTEM'
Write-TestHive -Path (Join-Path $T 'Users\alice\NTUSER.DAT') -Spec $alice -FileName 'NTUSER.DAT'
Write-TestHive -Path (Join-Path $T 'Users\bob\NTUSER.DAT') -Spec $bob -FileName 'NTUSER.DAT'
$T
