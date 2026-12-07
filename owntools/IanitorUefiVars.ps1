# PURE LIBRARY - dot-source this (defines functions, runs no UI).
#
# IanitorUefiVars.ps1 - READ-ONLY access to UEFI firmware variables (Secure Boot check in Hardware, 730-737A,
# 2 Dec 2026; shared with the firmware boot-entries tool, which keeps its writer in its own file,
# IanitorUefiWrite.ps1, so that this file never holds a write call). Linux equivalents: mokutil --db/--dbx,
# sbctl status, efivar -p.
#
# How: kernel32!GetFirmwareEnvironmentVariableExW after ntdll!RtlAdjustPrivilege(SeSystemEnvironmentPrivilege).
# The PE runs as SYSTEM, which holds the privilege; an unelevated host session does not (error 1314).
# Bound with Reflection.Emit, NOT Add-Type with C# source: that needs a C# compiler WinPE-NetFX may not have
# (same as ianitor-notae.ps1). SetFirmwareEnvironmentVariable is deliberately not declared here.
#
# ASCII only.

$script:UvGlobalGuid = '{8BE4DF61-93CA-11D2-AA0D-00E098032B8C}'   # EFI_GLOBAL_VARIABLE: PK, KEK, SecureBoot, SetupMode, Boot####
$script:UvImageGuid  = '{D719B2CB-3D3A-4596-A3BC-DAD00E67656F}'   # EFI_IMAGE_SECURITY_DATABASE_GUID: db, dbx
$script:UvX509Guid   = [guid]'a5c059a1-94e4-4aa7-87b5-ab155c2bf072'   # EFI_CERT_X509_GUID
$script:UvSha256Guid = [guid]'c1c41626-504c-4092-aca9-41f936934328'   # EFI_CERT_SHA256_GUID
$script:UvNative = $null
$script:UvPrivilege = $null

function Initialize-UvNative {
    if ($script:UvNative) { return $script:UvNative }
    $asm = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly((New-Object Reflection.AssemblyName 'IanitorUefiVars'), 'Run')
    $tb = $asm.DefineDynamicModule('IanitorUefiVars').DefineType('IanitorUefiVarsNative', 'Public, Class, Sealed, Abstract')
    $dllImport = [Runtime.InteropServices.DllImportAttribute]
    $fields = [Reflection.FieldInfo[]]@($dllImport.GetField('SetLastError'), $dllImport.GetField('CharSet'), $dllImport.GetField('EntryPoint'))
    $defs = @(
        @('kernel32.dll', 'GetFirmwareEnvironmentVariableExW', [uint32], [Type[]]@([string], [string], [byte[]], [uint32], [IntPtr])),
        @('ntdll.dll', 'RtlAdjustPrivilege', [int], [Type[]]@([int], [bool], [bool], [bool].MakeByRefType())))
    foreach ($d in $defs) {
        $m = $tb.DefineMethod($d[1], [Reflection.MethodAttributes]'Public, Static, PinvokeImpl, HideBySig', $d[2], $d[3])
        $m.SetImplementationFlags('PreserveSig')
        $cab = New-Object Reflection.Emit.CustomAttributeBuilder($dllImport.GetConstructor([Type[]]@([string])), [object[]]@($d[0]),
            $fields, [object[]]@($true, [Runtime.InteropServices.CharSet]::Unicode, $d[1]))
        $m.SetCustomAttribute($cab)
    }
    $script:UvNative = $tb.CreateType()
    return $script:UvNative
}

function Enable-UvPrivilege {
    # $true when SeSystemEnvironmentPrivilege is on for this process. Asked again on every call: other code in the
    # same process can switch it off again (Get-SecureBootUEFI enables it and restores the old state after each read;
    # Erlend's elevated capture of 3 Dec 2026 got 1314 on every read here while this was cached).
    $t = Initialize-UvNative
    $was = $false
    $st = 1
    try { $st = $t::RtlAdjustPrivilege(22, $true, $false, [ref]$was) } catch {}   # 22 = SE_SYSTEM_ENVIRONMENT_PRIVILEGE
    $script:UvPrivilege = ($st -eq 0)
    return $script:UvPrivilege
}

function Read-UvVariable {
    # one variable: @{ Name; Guid; Bytes ($null when not read); Error }
    # Error: 0 read, 203 not there, 1 not a UEFI boot (BIOS / CSM), 1314 no privilege (not SYSTEM / not elevated)
    param([string]$Name, [string]$Guid = $script:UvGlobalGuid)
    $t = Initialize-UvNative
    [void](Enable-UvPrivilege)
    $size = 8192; $err = 0; $bytes = $null
    for ($i = 0; $i -lt 6; $i++) {
        $buf = New-Object byte[] $size
        $n = $t::GetFirmwareEnvironmentVariableExW($Name, $Guid, $buf, [uint32]$size, [IntPtr]::Zero)
        $err = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        if ($n -gt 0) { $bytes = New-Object byte[] $n; [Array]::Copy($buf, $bytes, [int]$n); $err = 0; break }
        if ($err -ne 122) { break }   # 122 = buffer too small: grow and try again
        $size = $size * 4
    }
    return [pscustomobject]@{ Name = $Name; Guid = $Guid; Bytes = $bytes; Error = $err }
}

function ConvertFrom-UvSignatureList {
    # an EFI_SIGNATURE_LIST chain (PK, KEK, db, dbx) -> entries
    # @{ Type = 'X509' | 'SHA256' | <type guid>; Owner = <guid>; Cert = X509Certificate2 or $null; Hash = hex or $null; Size }
    # A broken list stops the parse; the entries read before it are kept.
    param([byte[]]$Bytes)
    $out = New-Object System.Collections.Generic.List[object]
    if (-not $Bytes) { return , $out.ToArray() }
    $p = 0
    while ($p + 28 -le $Bytes.Length) {
        $g = New-Object byte[] 16; [Array]::Copy($Bytes, $p, $g, 0, 16); $type = New-Object guid (, $g)
        $listSize = [BitConverter]::ToUInt32($Bytes, $p + 16)
        $hdrSize = [BitConverter]::ToUInt32($Bytes, $p + 20)
        $sigSize = [BitConverter]::ToUInt32($Bytes, $p + 24)
        if ($listSize -lt 28 -or ($p + $listSize) -gt $Bytes.Length -or $sigSize -lt 16) { break }
        $q = $p + 28 + $hdrSize
        while (($q + $sigSize) -le ($p + $listSize)) {
            $og = New-Object byte[] 16; [Array]::Copy($Bytes, $q, $og, 0, 16); $owner = New-Object guid (, $og)
            $data = New-Object byte[] ($sigSize - 16); [Array]::Copy($Bytes, $q + 16, $data, 0, $data.Length)
            $e = [ordered]@{ Type = [string]$type; Owner = [string]$owner; Cert = $null; Hash = $null; Size = $data.Length }
            if ($type -eq $script:UvX509Guid) {
                $e.Type = 'X509'
                try { $e.Cert = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2 (, $data) } catch {}
            } elseif ($type -eq $script:UvSha256Guid) {
                $e.Type = 'SHA256'; $e.Hash = [BitConverter]::ToString($data).Replace('-', '')
            }
            $out.Add([pscustomobject]$e)
            $q += $sigSize
        }
        $p += $listSize
    }
    # a plain array: @() around a generic List[object] throws "argument types do not match" in PowerShell 5.1
    return , $out.ToArray()
}

# End of IanitorUefiVars.ps1 library.
