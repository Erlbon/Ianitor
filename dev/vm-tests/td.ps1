<#
  td.ps1 - VM round 1, part 6 (TestDisk-I TD3 TD4 TP4): damages the 2 GB scratch disk td-scratch, so TestDisk-I has
  something to find and mend. Called by tdshow.cmd / tdwipe.cmd / tdboot.cmd / tdmft.cmd; nothing to type.
    -Do show  prints the disk, its table and the NTFS boot sector / first MFT record (writes nothing)
    -Do wipe  TD3: zeroes the GPT (sectors 0-33 and the last 33 sectors)
    -Do boot  TD4/TP4: zeroes bytes 0x28-0x2B (total sectors) of the NTFS boot sector
    -Do mft   TP4 MFT repair: zeroes the "FILE" mark of MFT record 0 ($MFTMirr keeps the good copy), then, with the
              disk still offline, TestDisk's /cmd repairmft dry run, Enter, the real repair (patch 05), and a re-read
  Only the ONE disk of exactly 2 GB is touched, and only when it is not the boot or system disk. The disk is taken
  offline for the write and put online again. Every overwritten byte is saved first to
  <stick>\ianitorpe\logs\td-<do>-<time>-before.bin, with a log td-<do>-<time>.txt. ASCII only.
#>
param([ValidateSet('show', 'wipe', 'boot', 'mft')][string]$Do = 'show', [switch]$CheckOnly)
$ErrorActionPreference = 'Stop'
$stick = Split-Path -Qualifier $PSScriptRoot
$logs = Join-Path $stick 'ianitorpe\logs'
if ($CheckOnly) { $logs = Join-Path $env:TEMP 'td-check' }
New-Item -ItemType Directory -Force -Path $logs | Out-Null
$base = Join-Path $logs ('td-' + $Do + '-' + (Get-Date -Format 'HHmmss'))
$log = $base + '.txt'
function Out-Td([string]$t) { $l = (Get-Date -Format 'HH:mm:ss') + ' ' + $t; Add-Content -LiteralPath $log -Value $l; Write-Host $l }
if ($CheckOnly) { Out-Td 'check only: parsed, nothing read or written'; return }

function Get-TdApi {
    $ab = [AppDomain]::CurrentDomain.DefineDynamicAssembly((New-Object System.Reflection.AssemblyName 'TdNative'), [System.Reflection.Emit.AssemblyBuilderAccess]::Run)
    $tb = $ab.DefineDynamicModule('TdNative').DefineType('TdNative', 'Public, Class, Sealed')
    $ctor = [System.Runtime.InteropServices.DllImportAttribute].GetConstructor([Type[]]@([string]))
    $fs = [System.Runtime.InteropServices.DllImportAttribute]
    $m = $tb.DefineMethod('CreateFileW', [System.Reflection.MethodAttributes]'Public, Static, PinvokeImpl', [Microsoft.Win32.SafeHandles.SafeFileHandle],
        [Type[]]@([string], [uint32], [uint32], [IntPtr], [uint32], [uint32], [IntPtr]))
    $cab = New-Object System.Reflection.Emit.CustomAttributeBuilder($ctor, [object[]]@('kernel32.dll'),
        [System.Reflection.FieldInfo[]]@($fs.GetField('SetLastError'), $fs.GetField('CharSet')), [object[]]@($true, [System.Runtime.InteropServices.CharSet]::Unicode))
    $m.SetCustomAttribute($cab)
    return $tb.CreateType()
}

function Open-TdDisk([int]$Number, [bool]$Write) {
    $api = Get-TdApi
    $acc = [uint32]2147483648; $flags = [uint32]0
    if ($Write) { $acc = [uint32]3221225472; $flags = [uint32]2147483648 }   # read+write, write-through
    $h = $api::CreateFileW(('\\.\PhysicalDrive' + $Number), $acc, [uint32]3, [IntPtr]::Zero, [uint32]3, $flags, [IntPtr]::Zero); $e = [System.Runtime.InteropServices.Marshal]::GetLastWin32Error()
    if ($h.IsInvalid) { throw ('Could not open disk ' + $Number + ' (error ' + $e + ')') }
    $fa = $(if ($Write) { [IO.FileAccess]::ReadWrite } else { [IO.FileAccess]::Read })
    return New-Object IO.FileStream($h, $fa, 1)
}

function Read-TdBytes($S, [long]$At, [int]$Count) {
    $S.Position = $At; $b = New-Object byte[] $Count; $n = 0
    while ($n -lt $Count) { $r = $S.Read($b, $n, $Count - $n); if ($r -le 0) { break }; $n += $r }
    if ($n -ne $Count) { throw ('short read at ' + $At) }
    return , $b
}

function Invoke-TdTestDisk([int]$Number, [string]$Cmd, [string]$Name) {
    # TestDisk's own /cmd (patch 05: repairmft alone only logs; noconfirm,repairmft writes), on the disk while it is
    # still offline (so Windows cannot mend record 0 itself on mount). Prints the MFT lines of its log.
    $exe = 'X:\Program Files\TestDisk\testdisk_win.exe'
    if (-not (Test-Path -LiteralPath $exe)) { Out-Td ('FAIL: ' + $exe + ' not found'); return }
    $wd = $base + '-' + $Name; New-Item -ItemType Directory -Force -Path $wd | Out-Null
    $dev = '/dev/sd' + [char](97 + $Number)
    Out-Td ('TestDisk /cmd ' + $dev + ' ' + $Cmd + '  (log: ' + $wd + '\testdisk.log)')
    $p = Start-Process -FilePath $exe -ArgumentList @('/log', '/cmd', $dev, $Cmd) -WorkingDirectory $wd -WindowStyle Hidden -RedirectStandardOutput (Join-Path $wd 'screen.txt') -PassThru
    if (-not $p.WaitForExit(300000)) { try { $p.Kill() } catch { }; Out-Td 'FAIL: TestDisk did not finish in 5 minutes (stopped)'; return }
    $lg = Join-Path $wd 'testdisk.log'
    if (-not (Test-Path -LiteralPath $lg)) { Out-Td 'FAIL: TestDisk wrote no log'; return }
    $lines = @(Get-Content -LiteralPath $lg | Where-Object { $_ -match 'MFT|mirror|repair|fixed|cannot|differ|identical' })
    if (-not $lines.Count) { Out-Td 'no MFT lines in the log; its last lines:'; $lines = @(Get-Content -LiteralPath $lg | Select-Object -Last 8) }
    foreach ($l in ($lines | Select-Object -Last 14)) { $s = [string]$l; if ($s.Length -gt 110) { $s = $s.Substring(0, 110) }; Out-Td ('  | ' + $s) }
}

function Invoke-TdMftRepair([int]$Number) {
    Invoke-TdTestDisk $Number 'partition_gpt,advanced,1,boot,repairmft' 'dry'
    Write-Host ''
    Write-Host 'That was the dry run (nothing written). Press Enter to let TestDisk make the repair.'
    [void](Read-Host)
    Invoke-TdTestDisk $Number 'partition_gpt,advanced,1,boot,noconfirm,repairmft' 'fix'
}

function Format-TdHex([byte[]]$B, [int]$From, [int]$Count) { return (($B[$From..($From + $Count - 1)] | ForEach-Object { $_.ToString('X2') }) -join ' ') }

try {
    $all = @(Get-Disk | Where-Object { [long]$_.Size -eq 2GB })
    if ($all.Count -ne 1) { Out-Td ('FAIL: expected ONE disk of exactly 2 GB, found ' + $all.Count + '. Nothing written.'); return }
    $d = $all[0]; $n = [int]$d.Number; $ss = [int]$d.LogicalSectorSize; $size = [long]$d.Size
    if ($d.IsBoot -or $d.IsSystem) { Out-Td ('FAIL: disk ' + $n + ' is a boot or system disk. Nothing written.'); return }
    Out-Td ('td-scratch = disk ' + $n + ': ' + $d.FriendlyName + ', ' + $size + ' bytes, ' + $ss + '-byte sectors, table ' + $d.PartitionStyle + ', ' + $d.OperationalStatus)

    # where the NTFS partition starts: from the table, else 16 MiB (where Add-Round1Disks put it)
    $start = [long]16MB
    $parts = @(Get-Partition -DiskNumber $n -ErrorAction SilentlyContinue | Where-Object { [long]$_.Size -gt 100MB })
    if ($parts.Count) { $start = [long]$parts[0].Offset; Out-Td ('partition from the table: offset ' + $start + ', size ' + $parts[0].Size) }
    else { Out-Td ('no partition in the table: the NTFS is looked for at ' + $start) }

    $r = Open-TdDisk $n $false
    try {
        $lba0 = Read-TdBytes $r 0 $ss; $lba1 = Read-TdBytes $r $ss $ss
        Out-Td ('sector 0 ends ' + (Format-TdHex $lba0 510 2) + ' (55 AA = a table); sector 1 starts "' + [Text.Encoding]::ASCII.GetString($lba1, 0, 8) + '" (EFI PART = GPT)')
        $boot = Read-TdBytes $r $start $ss
        $oem = [Text.Encoding]::ASCII.GetString($boot, 3, 8)
        Out-Td ('boot sector at ' + $start + ': OEM "' + $oem + '", bytes 0x28-0x2B = ' + (Format-TdHex $boot 0x28 4))
        $mftAt = -1
        if ($oem -eq 'NTFS    ') {
            $bps = [int][BitConverter]::ToUInt16($boot, 0x0B); $spc = [int]$boot[0x0D]
            $cl = $(if ($spc -gt 128) { [long][Math]::Pow(2, 256 - $spc) } else { [long]$spc * $bps })
            $mftAt = $start + [BitConverter]::ToInt64($boot, 0x30) * $cl
            $rec = Read-TdBytes $r $mftAt $ss
            Out-Td ('MFT record 0 at ' + $mftAt + ': starts "' + [Text.Encoding]::ASCII.GetString($rec, 0, 4) + '" (FILE = good)')
        }
    } finally { $r.Dispose() }
    if ($Do -eq 'show') { Out-Td 'show only: nothing written.'; return }

    # what to write: @(offset, bytes)
    $writes = @()
    if ($Do -eq 'wipe') {
        $writes += , @([long]0, [int](34 * $ss))
        $writes += , @([long]($size - 33 * $ss), [int](33 * $ss))
    } elseif ($Do -eq 'boot') {
        if ($oem -ne 'NTFS    ') { Out-Td 'FAIL: no NTFS boot sector there (run TD3 Write first?). Nothing written.'; return }
        $writes += , @([long]$start, [int]$ss)   # the whole sector is rewritten with 0x28-0x2B zeroed
    } else {
        if ($mftAt -lt 0) { Out-Td 'FAIL: no NTFS boot sector, so no MFT found. Nothing written.'; return }
        $writes += , @([long]$mftAt, [int]$ss)
    }

    Out-Td ('taking disk ' + $n + ' offline for the write')
    Set-Disk -Number $n -IsOffline $true
    try {
        $w = Open-TdDisk $n $true
        try {
            $i = 0
            foreach ($x in $writes) {
                $old = Read-TdBytes $w $x[0] $x[1]
                [IO.File]::WriteAllBytes(($base + '-before' + $i + '.bin'), $old)
                $new = New-Object byte[] $x[1]
                if ($Do -ne 'wipe') { [Array]::Copy($old, $new, $x[1]) }
                if ($Do -eq 'boot') { for ($k = 0x28; $k -le 0x2B; $k++) { $new[$k] = 0 } }
                if ($Do -eq 'mft') { for ($k = 0; $k -le 3; $k++) { $new[$k] = 0 } }
                $w.Position = $x[0]; $w.Write($new, 0, $x[1]); $w.Flush()
                Out-Td ('wrote ' + $x[1] + ' bytes at ' + $x[0] + ' (the old bytes: ' + $base + '-before' + $i + '.bin)')
                $i++
            }
        } finally { $w.Dispose() }
        if ($Do -eq 'mft') { Invoke-TdMftRepair $n }
    } finally {
        Set-Disk -Number $n -IsOffline $false
        Out-Td ('disk ' + $n + ' online again')
    }
    if ($Do -eq 'mft') {
        $r = Open-TdDisk $n $false
        try { $rec = Read-TdBytes $r $mftAt $ss; Out-Td ('after the repair, MFT record 0 starts "' + [Text.Encoding]::ASCII.GetString($rec, 0, 4) + '" (FILE = mended)') } finally { $r.Dispose() }
    }
    try { Update-HostStorageCache } catch { }
    Out-Td ('DONE (' + $Do + '). In TestDisk-I press Look again (or choose the disk again), then Search.')
} catch {
    Out-Td ('FAIL: ' + $_.Exception.Message + ' (line ' + $_.InvocationInfo.ScriptLineNumber + ')')
}
