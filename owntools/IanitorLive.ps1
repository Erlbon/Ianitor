<#
  IanitorLive.ps1 - THE live-system test (2607A2, Erlend 10 Dec 2026). PURE LIBRARY: dot-source it; it runs nothing on
  load and changes no setting. PowerShell 5.1 and 7, ASCII only. Its own small file so every user can load it without the
  disk suite: IanitorDiskShared.ps1 loads it from beside itself (and so the wipe worker, through IanitorWipe.ps1), the
  panel and the tools that have no disk suite load it directly. A user that cannot find it counts the system as NOT live.
  Ships at X:\Windows\Web\Ianitor\ beside IanitorDiskShared.ps1 (in the repo: owntools\).
#>

function Test-IanitorWinLiveSystem {
    # 2607A2 (Erlend, 10 Dec 2026): THE one test for "the running system is a live one" (WinPE, or a LiberNT live CD):
    # it is thrown away at restart, so its own disk is not at risk. It replaces the nine copies of the old WinPE test
    # (the MiniNT key). It is a SAFETY GATE: outside a live system the wipe refuses real disks (Get-DmHubWhy), Salvage /
    # TestDisk-I / PhotoRec-I take image files only, and Effigi and Litmus keep to their outside rules.
    # Live = the MiniNT key (WinPE), OR the word MININT in the kernel's start options (HKLM\SYSTEM\CurrentControlSet\
    # Control, SystemStartOptions): LiberNT's live CD boots with "MININT RDRAMSIZE=64M ..." but sets no MiniNT key
    # (measured 10 Dec 2026, LiberNT amd64 47834c28f94 live CD, BIOS and UEFI; an installed LiberNT has no MININT).
    # FAILS CLOSED: anything that cannot be read counts as NOT live.
    # -HasMiniNt / -StartOptions: for the tests only (the values to judge instead of the registry's).
    param([object]$HasMiniNt = $null, [object]$StartOptions = $null)
    $key = $false
    if ($null -ne $HasMiniNt) { $key = [bool]$HasMiniNt }
    else { try { $key = [bool](Test-Path -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT') } catch { $key = $false } }
    if ($key) { return $true }
    $opt = ''
    if ($null -ne $StartOptions) { $opt = [string]$StartOptions }
    else {
        try { $opt = [string](Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control' -Name 'SystemStartOptions' -ErrorAction Stop).SystemStartOptions }
        catch { $opt = '' }
    }
    # a whole word, as the loader writes it (no slash; "/MININT" from a boot.ini-style line counts too)
    return [bool]($opt -match '(?i)(^|[\s/])MININT(\s|$)')
}

function Get-IanitorFirmwareType {
    # 'UEFI', 'BIOS', or '' when the system does not say. kernel32 answers on Windows, WinPE and LiberNT; LiberNT has
    # neither WinPE's PEFirmwareType value nor Windows' firmware_type variable. Bound without a C# compiler (WinPE has none).
    try {
        $tb = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly((New-Object System.Reflection.AssemblyName 'IanitorFirmware'), 'Run').DefineDynamicModule('IanitorFirmware').DefineType('Firmware', 'Public, Class')
        $m = $tb.DefinePInvokeMethod('GetFirmwareType', 'kernel32.dll', [System.Reflection.MethodAttributes]'Public, Static, PinvokeImpl',
            [System.Reflection.CallingConventions]::Standard, [bool], [Type[]]@([int].MakeByRefType()),
            [System.Runtime.InteropServices.CallingConvention]::Winapi, [System.Runtime.InteropServices.CharSet]::Unicode)
        $m.SetImplementationFlags('PreserveSig')
        $type = [object[]]@(0)
        if ($tb.CreateType().GetMethod('GetFirmwareType').Invoke($null, $type)) {
            if ($type[0] -eq 1) { return 'BIOS' }
            if ($type[0] -eq 2) { return 'UEFI' }
        }
    } catch { }
    return ''
}
