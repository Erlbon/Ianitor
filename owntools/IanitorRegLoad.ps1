<#
  IanitorRegLoad.ps1 - mounting an offline registry hive where reg.exe has no "load" (2603A, Erlend 10 Dec 2026).

  LiberNT's reg.exe answers "reg load ..." and "reg unload ..." with "reg: Invalid option [load]. Type "REG /?" for
  help." and exit 1 (measured 10 Dec 2026 on its amd64 live CD), while Windows' own RegLoadKeyW and RegUnLoadKeyW work
  there (rc 0, same run). So:
    Invoke-IanitorRegLoad -Key 'HKLM\<Name>' -File <hive file> [-ReadOnly]   -> @{ Ok; Text; Way = 'reg' | 'api' | 'none' }
    Invoke-IanitorRegUnload -Key 'HKLM\<Name>'                    -> @{ Ok; Text; Way }
  A hive file that is not there is refused before either way (Way 'none'): loading it would make a new, empty one.
  LiberNT and a hive that Windows did not close (crash, power loss): its load fails and empties the hive's .LOG1, which
  Windows needs to repair the hive (measured 26 Dec 2026 on a copy). So on LiberNT such a hive is refused, and with
  -ReadOnly a temporary copy with the log applied is loaded instead; the unload deletes the copy.
  Each runs reg.exe first. Only when reg.exe says it has no such command (or is not there) does it
  call RegLoadKeyW / RegUnLoadKeyW itself, after turning on the two privileges they need (SeBackupPrivilege,
  SeRestorePrivilege; an administrator holds both, they are only off by default). The answer is kept, so the next call
  goes the same way at once. On Windows and WinPE nothing changes: reg.exe load works there.
  Keys: HKLM\<name> or HKU\<name> (as reg.exe takes them). IANITOR_REGLOAD_API=1 skips reg.exe (tests).
  PURE LIBRARY: dot-source it at the top level of a script. PowerShell 5.1 and 7, ASCII only. P/Invoke through
  Reflection.Emit (WinPE has no C# compiler). IanitorCommon.ps1 and IanitorDiskShared.ps1 load it from beside themselves.
  Ships at X:\Windows\Web\Ianitor\ beside IanitorDiskShared.ps1 (in the repo: owntools\).
#>

if (Get-Command Invoke-IanitorRegLoad -ErrorAction SilentlyContinue) { return }   # loaded already

$script:IrlHasLoad = $null     # $null = not known yet; $false = this reg.exe has no load/unload
$script:IrlApi = $null
$script:IrlCopies = @{}            # key -> the temporary copy that is loaded there

function Initialize-IrlNative {
    if ($script:IrlApi) { return $script:IrlApi }
    $have = [AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq 'IanitorRegLoadNative' } | Select-Object -First 1
    if ($have) { $script:IrlApi = $have.GetType('IrlNative'); return $script:IrlApi }
    $ab = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly((New-Object System.Reflection.AssemblyName 'IanitorRegLoadNative'), [System.Reflection.Emit.AssemblyBuilderAccess]::Run)
    $tb = $ab.DefineDynamicModule('IanitorRegLoadNative').DefineType('IrlNative', 'Public, Class, Sealed')
    $def = {
        param([string]$Name, [string]$Dll, [type]$Ret, [type[]]$ArgTypes)
        $m = $tb.DefinePInvokeMethod($Name, $Dll, [Reflection.MethodAttributes]'Public, Static, PinvokeImpl',
            [Reflection.CallingConventions]::Standard, $Ret, $ArgTypes,
            [Runtime.InteropServices.CallingConvention]::Winapi, [Runtime.InteropServices.CharSet]::Unicode)
        $m.SetImplementationFlags('PreserveSig')
    }
    & $def 'RegLoadKeyW' 'advapi32.dll' ([int]) @([IntPtr], [string], [string])
    & $def 'RegUnLoadKeyW' 'advapi32.dll' ([int]) @([IntPtr], [string])
    & $def 'OpenProcessToken' 'advapi32.dll' ([bool]) @([IntPtr], [uint32], [IntPtr[]])
    & $def 'LookupPrivilegeValueW' 'advapi32.dll' ([bool]) @([string], [string], [long[]])
    & $def 'AdjustTokenPrivileges' 'advapi32.dll' ([bool]) @([IntPtr], [bool], [byte[]], [uint32], [IntPtr], [IntPtr])
    & $def 'CloseHandle' 'kernel32.dll' ([bool]) @([IntPtr])
    $script:IrlApi = $tb.CreateType()
    return $script:IrlApi
}

function Enable-IrlPrivileges {
    # SeBackupPrivilege + SeRestorePrivilege on this process's token; $true when both calls went through
    $api = Initialize-IrlNative
    $tok = [IntPtr[]]@([IntPtr]::Zero)
    # the current process (pseudo handle -1); TOKEN_ADJUST_PRIVILEGES 0x20 | TOKEN_QUERY 0x08
    if (-not $api::OpenProcessToken([IntPtr](-1), [uint32]0x28, $tok)) { return $false }
    $ok = $true
    try {
        foreach ($p in @('SeBackupPrivilege', 'SeRestorePrivilege')) {
            $luid = [long[]]@(0)
            if (-not $api::LookupPrivilegeValueW($null, $p, $luid)) { $ok = $false; continue }
            # TOKEN_PRIVILEGES: DWORD count = 1, LUID (8 bytes), DWORD attributes = SE_PRIVILEGE_ENABLED (2)
            $tp = New-Object byte[] 16
            [Array]::Copy([BitConverter]::GetBytes([int]1), 0, $tp, 0, 4)
            [Array]::Copy([BitConverter]::GetBytes([long]$luid[0]), 0, $tp, 4, 8)
            [Array]::Copy([BitConverter]::GetBytes([int]2), 0, $tp, 12, 4)
            if (-not $api::AdjustTokenPrivileges($tok[0], $false, $tp, [uint32]0, [IntPtr]::Zero, [IntPtr]::Zero)) { $ok = $false }
        }
    } finally { [void]$api::CloseHandle($tok[0]) }
    return $ok
}

function Split-IrlKey([string]$Key) {
    # 'HKLM\Name' -> @{ Root = <HKEY>; Sub = 'Name' }; $null for any other root
    $m = [regex]::Match($Key, '^(?i)(HKLM|HKEY_LOCAL_MACHINE|HKU|HKEY_USERS)\\(.+)$')
    if (-not $m.Success) { return $null }
    $root = [IntPtr]([int]-2147483646)                                    # HKEY_LOCAL_MACHINE (0x80000002, sign-extended)
    if ($m.Groups[1].Value -match '^(?i)HKU|HKEY_USERS$') { $root = [IntPtr]([int]-2147483645) }   # HKEY_USERS
    return @{ Root = $root; Sub = $m.Groups[2].Value }
}

function Test-IrlKeyThere($K) {
    # the top key of a loaded hive, under HKLM or HKU (opened read-only and closed at once)
    $base = [Microsoft.Win32.Registry]::LocalMachine
    if ($K.Root -eq [IntPtr]([int]-2147483645)) { $base = [Microsoft.Win32.Registry]::Users }
    $s = $null
    try { $s = $base.OpenSubKey($K.Sub, $false); return [bool]$s } catch { return $true } finally { if ($s) { $s.Close() } }
}

function Get-IrlErrorText([int]$Rc) {
    try { return ((New-Object System.ComponentModel.Win32Exception $Rc).Message + ' (' + $Rc + ')') } catch { return ('error ' + $Rc) }
}

function Test-IrlNoSuchCommand([string]$Out) {
    return [bool]($Out -match '(?i)Invalid option \[(load|unload)\]')
}

function Invoke-IrlReg([string[]]$ArgList) {
    # -> @{ Code; Text }; Code 9009 when reg.exe is not there
    $ErrorActionPreference = 'Continue'
    try {
        $out = ((& reg.exe @ArgList 2>&1 | ForEach-Object { [string]$_ }) -join "`r`n")
        return @{ Code = [int]$LASTEXITCODE; Text = $out.Trim() }
    } catch { return @{ Code = 9009; Text = $_.Exception.Message } }
}

function Test-IrlLiberNt {
    return ([string](Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue).ProductName -like 'LiberNT*')
}

function Test-IrlHiveDirty([string]$File) {
    # the two sequence numbers in the header differ when Windows did not finish writing the hive
    $fs = New-Object IO.FileStream($File, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    try { $b = New-Object byte[] 12; $n = $fs.Read($b, 0, 12) } finally { $fs.Close() }
    return ($n -eq 12 -and [BitConverter]::ToUInt32($b, 4) -ne [BitConverter]::ToUInt32($b, 8))
}

function Get-IrlLogEntries([string]$Log, [uint32]$From) {
    # the entries of a .LOG1/.LOG2 file (Windows 8.1 and later: 'HvLE'), in order, when they start at $From or later
    $out = @()
    if (-not [IO.File]::Exists($Log)) { return $out }
    $l = [IO.File]::ReadAllBytes($Log)
    if ($l.Length -lt 552) { return $out }
    $seq = [BitConverter]::ToUInt32($l, 4); $o = 512
    if ($seq -lt $From) { return $out }
    while ($o + 40 -le $l.Length -and [BitConverter]::ToUInt32($l, $o) -eq 0x454c7648 -and [BitConverter]::ToUInt32($l, $o + 12) -eq $seq) {
        $len = [BitConverter]::ToUInt32($l, $o + 4)
        if ($len -lt 40 -or $o + $len -gt $l.Length) { break }
        $out += @{ Seq = $seq; Bytes = $l; At = $o; Size = [BitConverter]::ToUInt32($l, $o + 16); Pages = [BitConverter]::ToUInt32($l, $o + 20) }
        $o += $len; $seq++
    }
    return $out
}

function Copy-IrlHive([string]$File, [string]$To) {
    # a copy of the hive at $To with the changes from its log files applied, as Windows does at its next start
    $b = [IO.File]::ReadAllBytes($File)
    $next = [BitConverter]::ToUInt32($b, 8)
    if ([BitConverter]::ToUInt32($b, 4) -ne $next) {
        $size = [BitConverter]::ToUInt32($b, 40); $first = $true
        foreach ($e in @(@(Get-IrlLogEntries ($File + '.LOG1') $next) + @(Get-IrlLogEntries ($File + '.LOG2') $next) | Sort-Object { $_.Seq })) {
            if (-not $first -and $e.Seq -ne $next) { break }
            $first = $false; $size = $e.Size
            if ($b.Length -lt 4096 + $size) { [Array]::Resize([ref]$b, [int](4096 + $size)) }
            $from = $e.At + 40 + 8 * $e.Pages
            for ($i = 0; $i -lt $e.Pages; $i++) {
                $ref = $e.At + 40 + 8 * $i
                $n = [BitConverter]::ToUInt32($e.Bytes, $ref + 4)
                [Array]::Copy($e.Bytes, $from, $b, 4096 + [BitConverter]::ToUInt32($e.Bytes, $ref), $n)
                $from += $n
            }
            $next = $e.Seq + 1
        }
        foreach ($f in @(@(4, $next), @(8, $next), @(40, $size))) { [BitConverter]::GetBytes([uint32]$f[1]).CopyTo($b, $f[0]) }
        [uint32]$sum = 0
        for ($i = 0; $i -lt 508; $i += 4) { $sum = $sum -bxor [BitConverter]::ToUInt32($b, $i) }
        [BitConverter]::GetBytes($sum).CopyTo($b, 508)
    }
    [IO.File]::WriteAllBytes($To, $b)
}

function Remove-IrlCopy([string]$Key) {
    $c = $script:IrlCopies[$Key]
    if (-not $c) { return }
    $script:IrlCopies.Remove($Key)
    Remove-Item -Path ($c + '*') -Force -ErrorAction SilentlyContinue   # with the .LOG files made beside it
}

function Invoke-IanitorRegLoad {
    param([Parameter(Mandatory)][string]$Key, [Parameter(Mandatory)][string]$File, [switch]$ReadOnly)
    # Loading a hive file that is NOT there succeeds and makes a new, empty hive file and key: Windows 11's reg load
    # and LiberNT's RegLoadKeyW both do this (measured 10 Dec 2026), and so does LiberNT's reg load (25 Dec 2026).
    # Not Test-Path: it also says no to a file that is there but closed to this account, which loading can still open.
    try { [void][IO.File]::GetAttributes($File) }
    catch [IO.FileNotFoundException], [IO.DirectoryNotFoundException] { return @{ Ok = $false; Text = ('The registry file is not there: ' + $File); Way = 'none' } }
    catch { }
    if (Test-IrlLiberNt) {
        try {
            if ($ReadOnly) {
                $copy = Join-Path ([IO.Path]::GetTempPath()) ('ianitor-hive-' + [guid]::NewGuid().ToString('N'))
                $script:IrlCopies[$Key] = $copy
                Copy-IrlHive $File $copy
                $File = $copy
            } elseif (Test-IrlHiveDirty $File) {
                return @{ Ok = $false; Text = 'Windows did not close this registry file properly. Ianitor changed nothing. Start Windows, shut it down, then try again.'; Way = 'none' }
            }
        } catch { Remove-IrlCopy $Key; return @{ Ok = $false; Text = ('The registry file could not be read: ' + $_.Exception.Message); Way = 'none' } }
    }
    $r = Invoke-IrlLoad $Key $File
    if (-not $r.Ok) { Remove-IrlCopy $Key }
    return $r
}

function Invoke-IrlLoad([string]$Key, [string]$File) {
    $text = ''
    if ($env:IANITOR_REGLOAD_API -ne '1' -and $script:IrlHasLoad -ne $false) {
        $r = Invoke-IrlReg @('load', $Key, $File)
        if ($r.Code -eq 0) { $script:IrlHasLoad = $true; return @{ Ok = $true; Text = $r.Text; Way = 'reg' } }
        if (-not (Test-IrlNoSuchCommand $r.Text) -and $r.Code -ne 9009) { return @{ Ok = $false; Text = $r.Text; Way = 'reg' } }
        $script:IrlHasLoad = $false
        $text = $r.Text
    }
    $k = Split-IrlKey $Key
    if (-not $k) { return @{ Ok = $false; Text = ('Ianitor can only load a hive under HKLM or HKU, not ' + $Key); Way = 'api' } }
    if (Test-IrlKeyThere $k) { return @{ Ok = $false; Text = ($Key + ' is in use already; nothing was loaded over it.'); Way = 'api' } }
    try {
        $api = Initialize-IrlNative
        [void](Enable-IrlPrivileges)
        $rc = [int]$api::RegLoadKeyW($k.Root, $k.Sub, $File)
        if ($rc -eq 0 -and (Test-IrlKeyThere $k)) { return @{ Ok = $true; Text = 'loaded with RegLoadKeyW (this reg.exe has no load)'; Way = 'api' } }
        if ($rc -eq 0) { return @{ Ok = $false; Text = 'RegLoadKeyW said yes, but the key is not there.'; Way = 'api' } }
        return @{ Ok = $false; Text = ('RegLoadKeyW: ' + (Get-IrlErrorText $rc)); Way = 'api' }
    } catch { return @{ Ok = $false; Text = ('RegLoadKeyW could not be called: ' + $_.Exception.Message + $(if ($text) { ' (reg.exe: ' + $text + ')' } else { '' })); Way = 'api' } }
}

function Invoke-IanitorRegUnload {
    param([Parameter(Mandatory)][string]$Key)
    $r = Invoke-IrlUnload $Key
    if ($r.Ok) { Remove-IrlCopy $Key }
    return $r
}

function Invoke-IrlUnload([string]$Key) {
    if ($env:IANITOR_REGLOAD_API -ne '1' -and $script:IrlHasLoad -ne $false) {
        $r = Invoke-IrlReg @('unload', $Key)
        if ($r.Code -eq 0) { $script:IrlHasLoad = $true; return @{ Ok = $true; Text = $r.Text; Way = 'reg' } }
        if (-not (Test-IrlNoSuchCommand $r.Text) -and $r.Code -ne 9009) { return @{ Ok = $false; Text = $r.Text; Way = 'reg' } }
        $script:IrlHasLoad = $false
    }
    $k = Split-IrlKey $Key
    if (-not $k) { return @{ Ok = $false; Text = ('Ianitor can only unload a hive under HKLM or HKU, not ' + $Key); Way = 'api' } }
    # RegUnLoadKeyW refuses a key that is not loaded with error 87, "The parameter is incorrect", on Windows 11 and
    # LiberNT alike (measured 10 Dec 2026): Ianitor looks first, so it can say what is wrong in plain words
    if (-not (Test-IrlKeyThere $k)) { return @{ Ok = $false; Text = ($Key + ' is not loaded.'); Way = 'api' } }
    try {
        $api = Initialize-IrlNative
        [void](Enable-IrlPrivileges)
        $rc = [int]$api::RegUnLoadKeyW($k.Root, $k.Sub)
        if (Test-IrlKeyThere $k) { return @{ Ok = $false; Text = ('RegUnLoadKeyW: ' + $(if ($rc -eq 0) { 'said yes, but the key is still there' } else { Get-IrlErrorText $rc })); Way = 'api' } }
        if ($rc -eq 0) { return @{ Ok = $true; Text = 'unloaded with RegUnLoadKeyW'; Way = 'api' } }
        return @{ Ok = $false; Text = ('RegUnLoadKeyW: ' + (Get-IrlErrorText $rc)); Way = 'api' }
    } catch { return @{ Ok = $false; Text = ('RegUnLoadKeyW could not be called: ' + $_.Exception.Message); Way = 'api' } }
}
