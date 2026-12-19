<#
  IanitorPartBackup.ps1 - save and restore a disk's partition table (2 Dec 2026; Erlend "a": built by the
  "Copy to a new disk" thread, used by the copy tool and by Disks before create / delete / resize / initialise).
  3 Dec 2026: critical review fixed (answers 557A-561A, see the end of this block).

  PURE LIBRARY - dot-source it; no window code, runs nothing on load. PowerShell 5.1, ASCII only.

  Backup-IanitorPartTable -DiskNumber <n> | -Path <image file>  -OutDir <folder>  [-Reason <text>] [-Sgdisk <exe>]
      READ ONLY on the disk (opened with GENERIC_READ only; sgdisk --backup only reads). Writes a new folder
      <OutDir>\<yyyyMMdd-HHmmss>-disk<n>-<serial>\ with:
        head.bin   the first 1 MiB (MBR / protective MBR, GPT header and entries, boot code)
        tail.bin   the last 1 MiB (GPT backup entries and header)
        ebr-<byte offset>.bin   one per extended boot record (MBR logical partitions), one whole sector each
        gpt-primary-rebuilt.bin   only when the primary GPT was damaged and the backup GPT was good: the primary
                   header and entries rebuilt from the backup copy
        sgdisk.gpt sgdisk64 --backup (GPT disks, when sgdisk64.exe is found)
        sgdisk-p.txt, partitions.txt   the table as text, for people
        info.json  disk identity, the files with SHA256, and the exact byte ranges a restore writes back (UTF-8)
      Returns @{ Ok; Folder; Style; Message }.
  Restore-IanitorPartTable -Folder <backup> -DiskNumber <n> | -Path <image file> [-UseSgdisk] [-NoSerialConfirmed]
      WRITES the disk. Before anything is written it checks: the backup's hashes; size, sector size and model (557A);
      serial (an empty serial only with -NoSerialConfirmed, which the caller passes after the user typed the size,
      and only for the newest backup of that model and size, 560A); not a dynamic disk (561A); not the disk Windows
      runs from, not read-only, not the disk that holds the backup folder; every area inside its file, inside the
      disk, sector-aligned and exactly where that file was read from. It then saves the disk's current table next to
      the backup (Reason "before restore"), takes the disk offline (558A), writes ONLY the table sectors recorded in
      info.json (never the rest of head.bin / tail.bin), reads them back and compares, and brings the disk online
      again. -UseSgdisk (GPT only) writes with sgdisk64 --load-backup instead; the same read-back check follows.
      The CALLER confirms with the user. Returns @{ Ok; Message }.
  Test-IanitorPartBackup -Folder <backup>    -> @{ Ok; Message; Info }  (files present, SHA256 as recorded)
  Get-IanitorPartBackups -OutDir <folder> [-Serial <s>] [-DiskNumber <n>] [-All]  -> backups, newest first; without
      -All only those with something to restore (a disk that had no table is left out, 559A)
  Get-IanitorPartBackupDir -StickRoot <X:\>  -> <stick>\ianitorpe\partbackups (where Ianitor keeps them)
#>

$PSDefaultParameterValues['ConvertFrom-Json:DateKind'] = 'String'   # PowerShell 7 turns ISO times in JSON into DateTime; keep them as text, as 5.1 does (5.1 ignores this)
$script:PbApi = $null
$script:PbMiB = 1048576
$script:PbCrcTable = $null
$script:PbLogPath = $null

function Get-PbLogPath {
    # where the expert detail goes (card 1007B): <stick>\ianitorpe\logs, else the Windows temp folder
    if ($script:PbLogPath) { return $script:PbLogPath }
    $dir = $null
    if (Get-Command Get-IanitorCaseDir -ErrorAction SilentlyContinue) {
        try { $dir = Get-IanitorCaseDir } catch { }
    }
    if (-not $dir -and (Get-Command Find-IanitorStick -ErrorAction SilentlyContinue)) {
        try { $st = Find-IanitorStick; if ($st) { $dir = $st + '\ianitorpe\logs' } } catch { }
    }
    if (-not $dir) { $dir = Join-Path $env:SystemRoot 'Temp' }
    $script:PbLogPath = Join-Path $dir 'ianitor-partbackup.log'
    return $script:PbLogPath
}

function Write-PbLog([string]$Text) {
    # appends one line of detail; returns the log file's path (for "Details in <path>")
    $p = Get-PbLogPath
    try {
        $d = Split-Path -Parent $p
        if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
        Add-Content -LiteralPath $p -Value ((Get-Date -Format 's') + '  ' + $Text) -Encoding ASCII
    } catch { }
    return $p
}

function Initialize-PbNative {
    if ($script:PbApi) { return $script:PbApi }
    $existing = [AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq 'IanitorPartBackupNative' } | Select-Object -First 1
    if ($existing) { $script:PbApi = $existing.GetType('IanitorPartBackupNative'); return $script:PbApi }
    $ab = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly((New-Object System.Reflection.AssemblyName 'IanitorPartBackupNative'), [System.Reflection.Emit.AssemblyBuilderAccess]::Run)
    $tb = $ab.DefineDynamicModule('IanitorPartBackupNative').DefineType('IanitorPartBackupNative', 'Public, Class, Sealed')
    $dllCtor = [System.Runtime.InteropServices.DllImportAttribute].GetConstructor([Type[]]@([string]))
    $fSle = [System.Runtime.InteropServices.DllImportAttribute].GetField('SetLastError')
    $fCs = [System.Runtime.InteropServices.DllImportAttribute].GetField('CharSet')
    $fEp = [System.Runtime.InteropServices.DllImportAttribute].GetField('EntryPoint')
    $sfh = [Microsoft.Win32.SafeHandles.SafeFileHandle]
    $defs = @(
        @('CreateFileW', $sfh, [Type[]]@([string], [uint32], [uint32], [IntPtr], [uint32], [uint32], [IntPtr])),
        @('DeviceIoControl', [bool], [Type[]]@($sfh, [uint32], [byte[]], [uint32], [byte[]], [uint32], [uint32].MakeByRefType(), [IntPtr])))
    foreach ($d in $defs) {
        $m = $tb.DefineMethod($d[0], [System.Reflection.MethodAttributes]'Public, Static, PinvokeImpl', $d[1], $d[2])
        $cab = New-Object System.Reflection.Emit.CustomAttributeBuilder($dllCtor, [object[]]@('kernel32.dll'),
            [System.Reflection.FieldInfo[]]@($fSle, $fCs, $fEp), [object[]]@($true, [System.Runtime.InteropServices.CharSet]::Unicode, $d[0]))
        $m.SetCustomAttribute($cab)
        if ($d[0] -eq 'DeviceIoControl') { [void]$m.DefineParameter(7, [System.Reflection.ParameterAttributes]::Out, 'ret') }
    }
    $script:PbApi = $tb.CreateType()
    return $script:PbApi
}

function Open-PbStream {
    # a disk (\\.\PhysicalDriveN) or an image file; read-only unless -Write. No buffering in .NET (bufferSize 1).
    param([string]$Target, [switch]$Write)
    if ($Target -notmatch '^\\\\[.?]\\') {
        $acc = [IO.FileAccess]::Read; if ($Write) { $acc = [IO.FileAccess]::ReadWrite }
        return [IO.File]::Open($Target, [IO.FileMode]::Open, $acc, [IO.FileShare]::ReadWrite)
    }
    $api = Initialize-PbNative
    $access = [uint32]2147483648; $flags = [uint32]0             # GENERIC_READ
    if ($Write) { $access = [uint32]3221225472; $flags = [uint32]2147483648 }   # + GENERIC_WRITE, FILE_FLAG_WRITE_THROUGH
    # the error code is read in the same statement as the call, before PowerShell runs anything else
    $h = $api::CreateFileW($Target, $access, [uint32]3, [IntPtr]::Zero, [uint32]3, $flags, [IntPtr]::Zero); $e = [System.Runtime.InteropServices.Marshal]::GetLastWin32Error()
    if ($h.IsInvalid) {
        $t = 'error ' + $e; try { $t = (New-Object System.ComponentModel.Win32Exception($e)).Message } catch { }
        throw ('Could not open ' + $Target + ': ' + $t + ' (' + $e + ')')
    }
    $fa = [IO.FileAccess]::Read; if ($Write) { $fa = [IO.FileAccess]::ReadWrite }
    return New-Object IO.FileStream($h, $fa, 1)
}

function Read-PbBytes($Stream, [long]$Offset, [int]$Count) {
    $Stream.Position = $Offset
    $b = New-Object byte[] $Count
    $n = 0
    while ($n -lt $Count) { $r = $Stream.Read($b, $n, $Count - $n); if ($r -le 0) { break }; $n += $r }
    if ($n -ne $Count) { throw ('short read at ' + $Offset + ': ' + $n + ' of ' + $Count + ' bytes') }
    return ,$b
}

function Get-PbSha([string]$File) { return (Get-FileHash -Algorithm SHA256 -LiteralPath $File).Hash }

function Get-PbCrc32([byte[]]$Bytes, [int]$Offset, [int]$Count) {
    # CRC-32 (IEEE, as in the GPT header and entry-array checksums)
    if (-not $script:PbCrcTable) {
        $tab = New-Object 'uint32[]' 256
        for ($n = 0; $n -lt 256; $n++) {
            $c = [uint32]$n
            for ($k = 0; $k -lt 8; $k++) { if ($c -band 1) { $c = [uint32]([uint32]3988292384 -bxor ($c -shr 1)) } else { $c = [uint32]($c -shr 1) } }
            $tab[$n] = $c
        }
        $script:PbCrcTable = $tab
    }
    $tab = $script:PbCrcTable
    $c = [uint32]4294967295
    $end = $Offset + $Count
    for ($i = $Offset; $i -lt $end; $i++) { $c = [uint32]($tab[[int](($c -bxor $Bytes[$i]) -band 255)] -bxor ($c -shr 8)) }
    return [uint32]($c -bxor [uint32]4294967295)
}

function Get-PbSgdisk([string]$Sgdisk) {
    if ($Sgdisk -and (Test-Path -LiteralPath $Sgdisk)) { return $Sgdisk }
    foreach ($c in @((Join-Path $PSScriptRoot 'sgdisk64.exe'), (Join-Path $PSScriptRoot 'disktools\sgdisk64.exe'))) { if (Test-Path -LiteralPath $c) { return $c } }
    $g = Get-Command sgdisk64.exe -ErrorAction SilentlyContinue
    if ($g) { return $g.Source }
    return $null
}

function Invoke-PbSgdisk([string]$Exe, [string[]]$Opts, $T, [string]$WorkDir) {
    # sgdisk64 reads ANY "C:\..." argument as disk C: (the image and also --backup=C:\...; it then fails with exit 0).
    # So it runs in $WorkDir (the backup folder): files there go by bare name, an image file by its \\?\ path.
    # Returns @{ Code; Out }. Native stderr must not become a terminating error under the caller's 'Stop'.
    $ErrorActionPreference = 'Continue'
    Push-Location -LiteralPath $WorkDir
    try {
        $arg = $T.Target
        # an image file as a \\?\ path: sgdisk64 opens that as it is, from any folder and any drive (Effigi, 4 Dec)
        if (-not $T.IsDisk) { $arg = '\\?\' + [IO.Path]::GetFullPath([string]$T.Target) }
        $o = @(& $Exe @($Opts + @($arg)) 2>&1 | ForEach-Object { [string]$_ }); $c = $LASTEXITCODE
    } finally { Pop-Location }
    return @{ Code = $c; Out = $o }
}

function Get-PbTarget {
    # identity of what is being backed up / restored: a disk by number, or an image file
    param([int]$DiskNumber = -1, [string]$Path, [int]$SectorSize = 512)
    if ($Path) {
        $fi = Get-Item -LiteralPath $Path
        return @{ Target = $fi.FullName; IsDisk = $false; Number = -1; Size = [long]$fi.Length; Sector = $SectorSize
                  Serial = ''; Model = 'image file ' + $fi.Name; Style = ''; Guid = ''; Signature = ''
                  IsBoot = $false; IsSystem = $false; IsReadOnly = $false; IsOffline = $false }
    }
    $d = Get-Disk -Number $DiskNumber -ErrorAction Stop
    $ss = [int]$d.LogicalSectorSize; if ($ss -le 0) { $ss = 512 }
    return @{ Target = '\\.\PhysicalDrive' + $DiskNumber; IsDisk = $true; Number = $DiskNumber; Size = [long]$d.Size; Sector = $ss
              Serial = ([string]$d.SerialNumber).Trim(); Model = ([string]$d.FriendlyName).Trim(); Style = [string]$d.PartitionStyle
              Guid = [string]$d.Guid; Signature = [string]$d.Signature
              IsBoot = [bool]$d.IsBoot; IsSystem = [bool]$d.IsSystem; IsReadOnly = [bool]$d.IsReadOnly; IsOffline = [bool]$d.IsOffline }
}

function Get-PbGptTableBytes([byte[]]$Header, [int]$Sector) {
    # bytes from the header's PartitionEntryLBA to the end of the entry array, rounded up to whole sectors
    $lba = [BitConverter]::ToUInt64($Header, 72)
    $n = [BitConverter]::ToUInt32($Header, 80)
    $sz = [BitConverter]::ToUInt32($Header, 84)
    $len = [long][math]::Ceiling(([double]$n * $sz) / $Sector) * $Sector
    return @{ EntriesOffset = [long]$lba * $Sector; EntriesLength = $len; ArrayBytes = [long]$n * $sz }
}

function Test-PbGptHeader([byte[]]$Buf, [int]$HdrOff, [long]$BufDiskOffset, [int]$Sector) {
    # checks one GPT header in $Buf (at $HdrOff) and its entry array, which must also lie in $Buf
    # ($Buf starts at disk byte $BufDiskOffset). Returns @{ Ok; Why; Header; EntriesOffset; EntriesLength }.
    $r = @{ Ok = $false; Why = ''; Header = $null; EntriesOffset = 0; EntriesLength = 0 }
    if ($HdrOff -lt 0 -or $HdrOff + 92 -gt $Buf.Length) { $r.Why = 'header outside the saved area'; return $r }
    if ([Text.Encoding]::ASCII.GetString($Buf, $HdrOff, 8) -ne 'EFI PART') { $r.Why = 'no EFI PART signature'; return $r }
    $hs = [int][BitConverter]::ToUInt32($Buf, $HdrOff + 12)
    if ($hs -lt 92 -or $hs -gt $Sector -or $HdrOff + $hs -gt $Buf.Length) { $r.Why = 'header size ' + $hs + ' is not valid'; return $r }
    $h = New-Object byte[] $hs; [Array]::Copy($Buf, $HdrOff, $h, 0, $hs)
    $want = [BitConverter]::ToUInt32($h, 16)
    $z = New-Object byte[] $hs; [Array]::Copy($h, $z, $hs); $z[16] = 0; $z[17] = 0; $z[18] = 0; $z[19] = 0
    if ((Get-PbCrc32 $z 0 $hs) -ne $want) { $r.Why = 'header checksum wrong'; return $r }
    $p = Get-PbGptTableBytes $h $Sector
    if ($p.ArrayBytes -le 0 -or $p.ArrayBytes -gt $script:PbMiB) { $r.Why = 'entry array size ' + $p.ArrayBytes + ' is not valid'; return $r }
    $rel = $p.EntriesOffset - $BufDiskOffset
    if ($rel -lt 0 -or $rel + $p.EntriesLength -gt $Buf.Length) { $r.Why = 'entry array outside the saved area'; return $r }
    if ((Get-PbCrc32 $Buf ([int]$rel) ([int]$p.ArrayBytes)) -ne [BitConverter]::ToUInt32($h, 88)) { $r.Why = 'entry array checksum wrong'; return $r }
    $r.Ok = $true; $r.Header = $h; $r.EntriesOffset = $p.EntriesOffset; $r.EntriesLength = $p.EntriesLength
    $r.ArrayBytes = $p.ArrayBytes; $r.EntriesRel = [int]$rel
    return $r
}

function Test-PbDynamicGpt([byte[]]$Buf, [int]$Rel, [byte[]]$Header) {
    # 561A: an LDM (dynamic disk) partition type in the GPT entries
    $n = [int][BitConverter]::ToUInt32($Header, 80); $sz = [int][BitConverter]::ToUInt32($Header, 84)
    $ldm = @('5808c8aa-7e8f-42e0-85d2-e1e90434cfb3', 'af9b60a0-1431-4f62-bc68-3311714a69ad')
    $g = New-Object byte[] 16
    for ($i = 0; $i -lt $n; $i++) {
        [Array]::Copy($Buf, $Rel + $i * $sz, $g, 0, 16)
        if ($ldm -contains ([Guid]::new($g)).ToString()) { return $true }
    }
    return $false
}

function Backup-IanitorPartTable {
    param([int]$DiskNumber = -1, [string]$Path, [Parameter(Mandatory = $true)][string]$OutDir, [string]$Reason = '',
          [string]$Sgdisk, [int]$SectorSize = 512)
    $t = $null; $s = $null
    try {
        $t = Get-PbTarget -DiskNumber $DiskNumber -Path $Path -SectorSize $SectorSize
        $ss = $t.Sector
        if ($t.Size -lt (2 * $ss)) { return @{ Ok = $false; Message = 'The disk is too small to hold a partition table.' } }
        $ser = ($t.Serial -replace '[^A-Za-z0-9_-]', ''); if ($ser.Length -gt 24) { $ser = $ser.Substring($ser.Length - 24) }
        $name = (Get-Date -Format 'yyyyMMdd-HHmmss') + '-disk' + $t.Number + $(if ($ser) { '-' + $ser } else { '' })
        $folder = Join-Path $OutDir $name
        $i = 2; while (Test-Path -LiteralPath $folder) { $folder = Join-Path $OutDir ($name + '-' + $i); $i++ }
        New-Item -ItemType Directory -Force -Path $folder | Out-Null

        $s = Open-PbStream -Target $t.Target
        $headLen = [int][math]::Min([long]$script:PbMiB, $t.Size)
        $head = Read-PbBytes $s 0 $headLen
        $tailOff = [long]($t.Size - [math]::Min([long]$script:PbMiB, $t.Size))
        $tail = Read-PbBytes $s $tailOff ([int]($t.Size - $tailOff))
        [IO.File]::WriteAllBytes((Join-Path $folder 'head.bin'), $head)
        [IO.File]::WriteAllBytes((Join-Path $folder 'tail.bin'), $tail)
        $files = New-Object System.Collections.Generic.List[object]
        $ranges = New-Object System.Collections.Generic.List[object]
        $files.Add(@{ File = 'head.bin'; DiskOffset = 0; Length = $head.Length })
        $files.Add(@{ File = 'tail.bin'; DiskOffset = $tailOff; Length = $tail.Length })
        $notes = New-Object System.Collections.Generic.List[string]
        $dynamic = $false

        $mbrOk = ($head.Length -ge 512 -and $head[510] -eq 0x55 -and $head[511] -eq 0xAA)
        $protective = $false; $ldmMbr = $false
        if ($mbrOk) { for ($e = 0; $e -lt 4; $e++) { $ty = $head[446 + 16 * $e + 4]; if ($ty -eq 0xEE) { $protective = $true }; if ($ty -eq 0x42) { $ldmMbr = $true } } }
        $lastOff = [long]($t.Size - $ss)
        $pri = Test-PbGptHeader $head $ss 0 $ss
        $bak = Test-PbGptHeader $tail ([int]($lastOff - $tailOff)) $tailOff $ss
        $gptSeen = ($protective -or [Text.Encoding]::ASCII.GetString($head, $ss, 8) -eq 'EFI PART')
        $style = 'RAW'
        if ($pri.Ok) {
            $style = 'GPT'
            if ($pri.EntriesOffset -lt (2 * $ss)) { throw ('primary GPT entries start inside the header (' + $pri.EntriesOffset + ')') }
            $ranges.Add(@{ File = 'head.bin'; FileOffset = 0; DiskOffset = 0; Length = [long]($pri.EntriesOffset + $pri.EntriesLength) })
            if ($bak.Ok) {
                $ranges.Add(@{ File = 'tail.bin'; FileOffset = [long]($bak.EntriesOffset - $tailOff); DiskOffset = $bak.EntriesOffset; Length = [long]($t.Size - $bak.EntriesOffset) })
            } else { $notes.Add('Backup GPT at the end of the disk not usable (' + $bak.Why + '): only the primary table is saved for restore.') }
            $dynamic = Test-PbDynamicGpt $head $pri.EntriesRel $pri.Header
        } elseif ($gptSeen -and $bak.Ok) {
            # protective MBR or a primary header, but the primary GPT is damaged: rebuild it from the good backup copy
            $style = 'GPT'
            $notes.Add('Primary GPT damaged when saved (' + $pri.Why + '): it was rebuilt from the backup GPT at the end of the disk.')
            $bh = $bak.Header
            $nh = New-Object byte[] $bh.Length; [Array]::Copy($bh, $nh, $bh.Length)
            [Array]::Copy([BitConverter]::GetBytes([uint64]1), 0, $nh, 24, 8)                     # MyLBA
            [Array]::Copy([BitConverter]::GetBytes([uint64]($lastOff / $ss)), 0, $nh, 32, 8)      # AlternateLBA
            [Array]::Copy([BitConverter]::GetBytes([uint64]2), 0, $nh, 72, 8)                     # PartitionEntryLBA
            $nh[16] = 0; $nh[17] = 0; $nh[18] = 0; $nh[19] = 0
            [Array]::Copy([BitConverter]::GetBytes((Get-PbCrc32 $nh 0 $nh.Length)), 0, $nh, 16, 4)
            $rb = New-Object byte[] ([int]($ss + $bak.EntriesLength))
            [Array]::Copy($nh, 0, $rb, 0, $nh.Length)
            [Array]::Copy($tail, $bak.EntriesRel, $rb, $ss, [int]$bak.EntriesLength)
            if ((2 * $ss + $bak.EntriesLength) -gt $script:PbMiB) { throw 'rebuilt primary GPT would not fit in the first MiB' }
            [IO.File]::WriteAllBytes((Join-Path $folder 'gpt-primary-rebuilt.bin'), $rb)
            $files.Add(@{ File = 'gpt-primary-rebuilt.bin'; DiskOffset = [long]$ss; Length = $rb.Length })
            if ($protective) { $ranges.Add(@{ File = 'head.bin'; FileOffset = 0; DiskOffset = 0; Length = [long]$ss }) }
            else { $notes.Add('No protective MBR in sector 0: sector 0 is not part of the restore.') }
            $ranges.Add(@{ File = 'gpt-primary-rebuilt.bin'; FileOffset = 0; DiskOffset = [long]$ss; Length = [long]$rb.Length })
            $ranges.Add(@{ File = 'tail.bin'; FileOffset = [long]($bak.EntriesOffset - $tailOff); DiskOffset = $bak.EntriesOffset; Length = [long]($t.Size - $bak.EntriesOffset) })
            $dynamic = Test-PbDynamicGpt $tail $bak.EntriesRel $bak.Header
        } elseif ($gptSeen) {
            $style = 'GPT-damaged'
            $notes.Add('GPT damaged in both copies (primary: ' + $pri.Why + '; backup: ' + $bak.Why + '). The raw first and last MiB are saved; there is nothing safe to restore.')
        } elseif ($mbrOk) {
            $style = 'MBR'
            $dynamic = $ldmMbr
            $ranges.Add(@{ File = 'head.bin'; FileOffset = 0; DiskOffset = 0; Length = [long]$ss })   # one whole sector (4Kn too)
            $ext = [long]0
            for ($e = 0; $e -lt 4; $e++) {
                $o = 446 + 16 * $e
                if (@(0x05, 0x0F, 0x85) -contains $head[$o + 4]) { $ext = [long][BitConverter]::ToUInt32($head, $o + 8); break }
            }
            $ebr = $ext; $seen = 0
            $visited = New-Object 'System.Collections.Generic.HashSet[long]'
            while ($ebr -gt 0) {
                if ($seen -ge 256) { $notes.Add('More than 256 extended boot records: chain stopped there'); break }
                $off = $ebr * $ss
                if (-not $visited.Add($off)) { $notes.Add('EBR chain loops back to ' + $off + ': chain stopped there'); break }
                if ($off + $ss -gt $t.Size) { $notes.Add('EBR chain points outside the disk at ' + $off); break }
                $b = Read-PbBytes $s $off $ss
                if ($b[510] -ne 0x55 -or $b[511] -ne 0xAA) { $notes.Add('EBR at ' + $off + ' has no 55AA signature; chain stopped there'); break }
                if ($b[446 + 4] -eq 0x42) { $dynamic = $true }
                $f = 'ebr-' + $off + '.bin'
                [IO.File]::WriteAllBytes((Join-Path $folder $f), $b)
                $files.Add(@{ File = $f; DiskOffset = $off; Length = $ss })
                $ranges.Add(@{ File = $f; FileOffset = 0; DiskOffset = $off; Length = [long]$ss })
                $seen++
                $nt = $b[446 + 16 + 4]
                if (@(0x05, 0x0F, 0x85) -contains $nt) { $ebr = $ext + [long][BitConverter]::ToUInt32($b, 446 + 16 + 8) } else { $ebr = 0 }
            }
            if ($seen) { $notes.Add($seen.ToString() + $(if ($seen -eq 1) { ' extended boot record saved' } else { ' extended boot records saved' })) }
        } else { $notes.Add('No MBR signature and no GPT header: the disk has no partition table. The raw first and last MiB are saved.') }
        if ($dynamic) { $notes.Add('Dynamic disk (LDM): saved for the record; Restore refuses it.') }
        $s.Close(); $s = $null

        $sg = $null
        if ($style -eq 'GPT') {
            $sg = Get-PbSgdisk $Sgdisk
            if ($sg) {
                $x = Invoke-PbSgdisk $sg @('--backup=sgdisk.gpt') $t $folder
                if ($x.Code -eq 0 -and (Test-Path -LiteralPath (Join-Path $folder 'sgdisk.gpt'))) {
                    $files.Add(@{ File = 'sgdisk.gpt'; DiskOffset = -1; Length = (Get-Item -LiteralPath (Join-Path $folder 'sgdisk.gpt')).Length })
                } else { $notes.Add('sgdisk64 --backup failed (exit ' + $x.Code + '): ' + ($x.Out -join ' ')) }
                $x = Invoke-PbSgdisk $sg @('-p') $t $folder
                [IO.File]::WriteAllLines((Join-Path $folder 'sgdisk-p.txt'), [string[]]$x.Out, [Text.Encoding]::ASCII)
            } else { $notes.Add('sgdisk64.exe not found: raw sectors only') }
        }
        if ($t.IsDisk) {
            $pt = @(Get-Partition -DiskNumber $t.Number -ErrorAction SilentlyContinue | Sort-Object Offset | ForEach-Object {
                'partition ' + $_.PartitionNumber + '  offset ' + $_.Offset + '  size ' + $_.Size + '  type ' + $_.Type + '  gpt ' + $_.GptType + '  mbr ' + $_.MbrType + '  letter ' + $_.DriveLetter })
            [IO.File]::WriteAllLines((Join-Path $folder 'partitions.txt'), [string[]]$pt, [Text.Encoding]::ASCII)
        }

        foreach ($f in $files) { $f.Sha256 = Get-PbSha (Join-Path $folder $f.File) }
        $info = [ordered]@{
            Tool = 'IanitorPartBackup 2'; Made = (Get-Date -Format 's'); Reason = $Reason
            Disk = [ordered]@{ Number = $t.Number; Model = $t.Model; Serial = $t.Serial; Size = $t.Size; SectorSize = $ss
                               WindowsStyle = $t.Style; Guid = $t.Guid; Signature = $t.Signature; IsDisk = $t.IsDisk }
            Style = $style; Dynamic = $dynamic
            Files = $files.ToArray(); Restore = $ranges.ToArray(); Notes = $notes.ToArray()   # not @(list): PS 5.1 "argument types do not match"
        }
        # UTF-8 with BOM: a serial with non-English letters survives, and Get-Content reads it back right in PS 5.1
        [IO.File]::WriteAllText((Join-Path $folder 'info.json'), ($info | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding($true)))
        return @{ Ok = $true; Folder = $folder; Style = $style; Message = ('Partition table saved (' + $style + ') to ' + $folder) }
    } catch {
        $err = $_
        $lp = Write-PbLog ('Partition table NOT saved: ' + $err.Exception.Message + ' (line ' + $err.InvocationInfo.ScriptLineNumber + ')')
        return @{ Ok = $false; Folder = $null; Style = $null; Message = ('Partition table NOT saved: the disk could not be read as expected. Details in ' + $lp + '.') }
    } finally { if ($s) { $s.Close() } }
}

function Read-PbInfo([string]$Folder) {
    return (Get-Content -LiteralPath (Join-Path $Folder 'info.json') -Raw -Encoding UTF8 | ConvertFrom-Json)
}

function New-PbBadBackup([string]$Detail, $Info, [string]$Why = '') {
    # one plain sentence for the user; the expert text goes to the log file only (card 1007B)
    $lp = Write-PbLog ($Detail)
    $m = 'This backup is damaged and cannot be used'
    if ($Why) { $m += ' (' + $Why + ')' }
    return @{ Ok = $false; Message = ($m + '. Details in ' + $lp + '.'); Info = $Info }
}

function Test-IanitorPartBackup {
    param([Parameter(Mandatory = $true)][string]$Folder)
    $ij = Join-Path $Folder 'info.json'
    if (-not (Test-Path -LiteralPath $ij)) { return (New-PbBadBackup ('No info.json in ' + $Folder) $null 'it is incomplete') }
    $info = $null
    try { $info = Read-PbInfo $Folder } catch { return (New-PbBadBackup ('info.json cannot be read: ' + $_.Exception.Message) $null) }
    foreach ($f in @($info.Files)) {
        if ([string]$f.File -notmatch '^[A-Za-z0-9._-]+$') { return (New-PbBadBackup ('Bad file name in info.json: ' + $f.File) $info) }
        $p = Join-Path $Folder $f.File
        if (-not (Test-Path -LiteralPath $p)) { return (New-PbBadBackup ('Missing: ' + $f.File) $info 'a file is missing') }
        if ((Get-PbSha $p) -ne $f.Sha256) { return (New-PbBadBackup ('Changed since the backup: ' + $f.File) $info 'a checksum does not match') }
    }
    return @{ Ok = $true; Message = 'Backup intact (' + @($info.Files).Count + ' files)'; Info = $info }
}

function Get-PbRestorePlan($Info, $T, [string]$Folder) {
    # Fix 1 + 2: every area checked BEFORE the first write. An area may only come from a file listed (with its hash)
    # in Files, and must lie exactly where that file was read from; the file's place on the disk follows from its name
    # (head.bin = start, tail.bin = end, ebr-<offset>.bin, gpt-primary-rebuilt.bin = sector 1), not from info.json.
    # Returns the list of @{ DiskOffset; Length; Bytes; Label } or throws.
    $plan = New-Object System.Collections.Generic.List[object]
    $ss = [long]$T.Sector
    foreach ($r in @($Info.Restore)) {
        $name = [string]$r.File
        $fe = @(@($Info.Files) | Where-Object { [string]$_.File -eq $name })
        if ($fe.Count -ne 1) { throw ('restore area names a file that is not listed with a hash: ' + $name) }
        $fe = $fe[0]
        $p = Join-Path $Folder $name
        $flen = [long](Get-Item -LiteralPath $p).Length
        if ($flen -ne [long]$fe.Length) { throw ($name + ' is ' + $flen + ' bytes, info.json says ' + $fe.Length) }
        if ($name -eq 'head.bin') { $at = [long]0 }
        elseif ($name -eq 'tail.bin') { $at = [long]($T.Size - $flen) }
        elseif ($name -eq 'gpt-primary-rebuilt.bin') { $at = $ss }
        elseif ($name -match '^ebr-(\d+)\.bin$') { $at = [long]$matches[1] }
        else { throw ('restore area from an unknown kind of file: ' + $name) }
        if ([long]$fe.DiskOffset -ne $at) { throw ($name + ' was read at ' + $at + ', info.json says ' + $fe.DiskOffset) }
        $fo = [long]$r.FileOffset; $do = [long]$r.DiskOffset; $len = [long]$r.Length
        if ($len -le 0 -or $fo -lt 0 -or ($fo + $len) -gt $flen) { throw ('area ' + $do + '+' + $len + ' lies outside ' + $name) }
        if (($do - $at) -ne $fo) { throw ('area ' + $do + '+' + $len + ' is not where ' + $name + ' was read from') }
        if ($do -lt 0 -or ($do + $len) -gt $T.Size) { throw ('area ' + $do + '+' + $len + ' lies outside the disk') }
        if (($do % $ss) -or ($len % $ss)) { throw ('area not sector aligned: ' + $do + '+' + $len) }
        $all = [IO.File]::ReadAllBytes($p)
        $bytes = New-Object byte[] ([int]$len); [Array]::Copy($all, [int]$fo, $bytes, 0, [int]$len)
        $plan.Add(@{ DiskOffset = $do; Length = $len; Bytes = $bytes; Label = ($name + ' -> ' + $do + '+' + $len) })
    }
    for ($i = 0; $i -lt $plan.Count; $i++) {
        for ($j = $i + 1; $j -lt $plan.Count; $j++) {
            $a = $plan[$i]; $b = $plan[$j]
            if ($a.DiskOffset -lt ($b.DiskOffset + $b.Length) -and $b.DiskOffset -lt ($a.DiskOffset + $a.Length)) { throw ('restore areas overlap: ' + $a.Label + ' and ' + $b.Label) }
        }
    }
    return ,$plan
}

function Compare-PbWritten($T, $Plan) {
    # Fix 6: read every written area back and compare. Returns '' when all match, else what differs.
    $s = Open-PbStream -Target $T.Target
    try {
        foreach ($p in $Plan) {
            $got = Read-PbBytes $s $p.DiskOffset ([int]$p.Length)
            for ($k = 0; $k -lt $got.Length; $k++) { if ($got[$k] -ne $p.Bytes[$k]) { return ('read-back differs in ' + $p.Label + ' at byte ' + ($p.DiskOffset + $k)) } }
        }
    } finally { $s.Close() }
    return ''
}

function Restore-IanitorPartTable {
    param([Parameter(Mandatory = $true)][string]$Folder, [int]$DiskNumber = -1, [string]$Path, [switch]$UseSgdisk, [string]$Sgdisk,
          [switch]$NoSerialConfirmed)
    $s = $null; $t = $null; $wentOffline = $false; $written = New-Object System.Collections.Generic.List[string]; $pre = $null
    try {
        $chk = Test-IanitorPartBackup -Folder $Folder
        if (-not $chk.Ok) { return @{ Ok = $false; Message = 'Not restored: ' + $chk.Message } }
        $info = $chk.Info
        $t = Get-PbTarget -DiskNumber $DiskNumber -Path $Path -SectorSize ([int]$info.Disk.SectorSize)
        $no = ' Nothing written.'
        if ([long]$info.Disk.Size -ne $t.Size) { return @{ Ok = $false; Message = ('Not restored: the backup is of a disk of ' + $info.Disk.Size + ' bytes, this one has ' + $t.Size + '.' + $no) } }
        if ([bool]$info.Disk.IsDisk -ne $t.IsDisk) { return @{ Ok = $false; Message = 'Not restored: the backup is of a ' + $(if ($info.Disk.IsDisk) { 'disk' } else { 'image file' }) + '.' + $no } }
        if ([int]$info.Disk.SectorSize -ne $t.Sector) { return @{ Ok = $false; Message = 'Not restored: sector size differs.' + $no } }
        if ($info.Dynamic) { return @{ Ok = $false; Message = 'Not restored: this is a dynamic disk. Its layout is kept elsewhere and cannot be restored here.' + $no } }
        if ($t.IsDisk) {
            if ([string]$info.Disk.Model -ne $t.Model) { return @{ Ok = $false; Message = ('Not restored: the backup is of a "' + $info.Disk.Model + '", this disk is a "' + $t.Model + '".' + $no) } }
            $bs = [string]$info.Disk.Serial
            if ($bs -or $t.Serial) {
                if ($bs -ne $t.Serial) { return @{ Ok = $false; Message = ('Not restored: serial "' + $t.Serial + '" is not the backup''s "' + $bs + '".' + $no) } }
            } else {
                # 560A: no serial on either side. Only after the user confirmed by typing the size, and only the newest
                # backup of this model and size in this folder.
                if (-not $NoSerialConfirmed) { return @{ Ok = $false; Message = 'Not restored: this disk reports no serial; the size must be confirmed first.' + $no } }
                $newest = @(Get-IanitorPartBackups -OutDir (Split-Path -Parent $Folder) | Where-Object { -not [string]$_.Serial -and [string]$_.Model -eq $t.Model -and [long]$_.Size -eq $t.Size } | Select-Object -First 1)
                if (-not $newest.Count -or (Resolve-Path -LiteralPath $newest[0].Folder).Path -ne (Resolve-Path -LiteralPath $Folder).Path) { return @{ Ok = $false; Message = 'Not restored: for a disk without a serial only the newest backup of that model and size can be used.' + $no } }
            }
            if ($t.IsBoot -or $t.IsSystem) { return @{ Ok = $false; Message = 'Not restored: Windows is running from this disk.' + $no } }
            if ($t.IsReadOnly) { return @{ Ok = $false; Message = 'Not restored: the disk is read-only. Switch read-only off first.' + $no } }
            $full = [IO.Path]::GetFullPath($Folder)
            if ($full -match '^[A-Za-z]:') {
                $pp = Get-Partition -DriveLetter $full.Substring(0, 1) -ErrorAction SilentlyContinue
                if ($pp -and [int]$pp.DiskNumber -eq $t.Number) { return @{ Ok = $false; Message = 'Not restored: the backup itself is on this disk.' + $no } }
            }
        }
        $plan = $null
        if ($UseSgdisk) {
            if ($info.Style -ne 'GPT') { return @{ Ok = $false; Message = 'Not restored: this backup is not for a GPT disk, so this restore method cannot be used.' + $no } }
            $sg = Get-PbSgdisk $Sgdisk
            if (-not $sg -or -not (@(@($info.Files) | Where-Object { [string]$_.File -eq 'sgdisk.gpt' }).Count)) { return @{ Ok = $false; Message = 'Not restored: a file needed for this restore is missing from the stick or the backup.' + $no } }
        }
        if (-not @($info.Restore).Count) { return @{ Ok = $false; Message = ('Not restored: the backup holds no partition table that can be put back (' + $info.Style + ').' + $no) } }
        try { $plan = Get-PbRestorePlan $info $t $Folder } catch { $lp = Write-PbLog ('Not restored (restore plan refused): ' + $_.Exception.Message); return @{ Ok = $false; Message = ('Not restored: this backup cannot be used safely on this disk. Details in ' + $lp + '.' + $no) } }

        # the disk as it is now, so this restore can be undone
        $pre = Backup-IanitorPartTable -DiskNumber $DiskNumber -Path $Path -OutDir (Split-Path -Parent $Folder) -Reason ('before restore of ' + (Split-Path -Leaf $Folder)) -Sgdisk $Sgdisk -SectorSize $t.Sector
        if (-not $pre.Ok) { return @{ Ok = $false; Message = ('Not restored: the current table could not be saved first (' + (([string]$pre.Message -replace '^Partition table NOT saved:\s*', '').TrimEnd('.')) + ').' + $no) } }

        # 558A: offline while writing, so Windows lets go of every volume on the disk
        if ($t.IsDisk -and -not $t.IsOffline) {
            try { Set-Disk -Number $t.Number -IsOffline $true -ErrorAction Stop; $wentOffline = $true }
            catch { return @{ Ok = $false; Message = ('Not restored: the disk could not be taken offline (' + $_.Exception.Message + ').' + $no) } }
        }
        if ($UseSgdisk) {
            $x = Invoke-PbSgdisk $sg @('--load-backup=sgdisk.gpt') $t $Folder
            $written.Add('sgdisk64 --load-backup')
            if ($x.Code -ne 0) { throw ('sgdisk64 --load-backup failed (exit ' + $x.Code + '): ' + ($x.Out -join ' ')) }
        } else {
            $s = Open-PbStream -Target $t.Target -Write
            foreach ($p in $plan) {
                $s.Position = $p.DiskOffset
                $s.Write($p.Bytes, 0, [int]$p.Length)
                $written.Add($p.Label)
            }
            $s.Flush(); $s.Close(); $s = $null
        }
        $diff = Compare-PbWritten $t $plan
        if ($diff) { throw $diff }
        $how = $(if ($UseSgdisk) { 'with sgdisk64' } else { '(' + $plan.Count + $(if ($plan.Count -eq 1) { ' area)' } else { ' areas)' }) })
        return @{ Ok = $true; Message = ('Partition table restored ' + $how + ' and read back OK (' + $info.Style + ') from ' + $Folder + '. The table as it was before: ' + $pre.Folder) }
    } catch {
        $err = $_
        $lp = Write-PbLog ('Restore stopped: ' + $err.Exception.Message + $(if ($written.Count) { ' | already written: ' + ($written -join '; ') } else { ' | nothing written' }))
        $m = 'Restore stopped: the disk could not be written or read back as expected.'
        if ($written.Count) { $m += ' Part of the table was already written.' } else { $m += ' Nothing was written.' }
        $m += ' Details in ' + $lp + '.'
        if ($pre -and $pre.Ok) { $m += ' The table as it was before this restore: ' + $pre.Folder }
        return @{ Ok = $false; Message = $m }
    } finally {
        if ($s) { $s.Close() }
        if ($t -and $t.IsDisk -and ($wentOffline -or $written.Count)) {
            if ($wentOffline) { try { Set-Disk -Number $t.Number -IsOffline $false -ErrorAction Stop } catch { } }
            $h = $null
            try {
                $api = Initialize-PbNative
                $h = Open-PbStream -Target $t.Target
                $ret = [uint32]0
                $ok = $api::DeviceIoControl($h.SafeFileHandle, [uint32]0x00070140, $null, 0, $null, 0, [ref]$ret, [IntPtr]::Zero); $e = [System.Runtime.InteropServices.Marshal]::GetLastWin32Error()   # IOCTL_DISK_UPDATE_PROPERTIES
                if (-not $ok) { Write-Warning ('Windows was not told to reread disk ' + $t.Number + ' (error ' + $e + '); a rescan will.') }
            } catch { Write-Warning ('Windows was not told to reread disk ' + $t.Number + ': ' + $_.Exception.Message) }
            finally { if ($h) { $h.Close() } }
            try { Update-HostStorageCache -ErrorAction SilentlyContinue } catch { }
        }
    }
}

function Get-IanitorPartBackups {
    param([Parameter(Mandatory = $true)][string]$OutDir, [string]$Serial, [int]$DiskNumber = -1, [switch]$All)
    if (-not (Test-Path -LiteralPath $OutDir)) { return @() }
    $list = foreach ($d in @(Get-ChildItem -LiteralPath $OutDir -Directory | Sort-Object Name -Descending)) {
        if (-not (Test-Path -LiteralPath (Join-Path $d.FullName 'info.json'))) { continue }
        try { $i = Read-PbInfo $d.FullName } catch { continue }
        if ($Serial -and $i.Disk.Serial -ne $Serial) { continue }
        if ($DiskNumber -ge 0 -and [int]$i.Disk.Number -ne $DiskNumber) { continue }
        $can = (@($i.Restore).Count -gt 0) -and -not $i.Dynamic
        if (-not $All -and -not $can) { continue }   # 559A: nothing to restore (no table, damaged, dynamic)
        [pscustomobject]@{ Folder = $d.FullName; Made = $i.Made; Reason = $i.Reason; Style = $i.Style; Model = $i.Disk.Model; Serial = $i.Disk.Serial; Size = $i.Disk.Size; Restorable = $can }
    }
    return @($list)
}

function Get-IanitorPartBackupDir([string]$StickRoot) { return (Join-Path $StickRoot 'ianitorpe\partbackups') }
