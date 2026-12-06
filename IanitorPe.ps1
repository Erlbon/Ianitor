<#
  IanitorPe.ps1 - PE-image helpers for the Ianitor build, in PowerShell so a build needs nothing but Windows and the ADK
  (Erlend, 1 Dec 2026: "a" = port the Python helpers). Part of Ianitor. Licence: MIT.

  Ports, same results as the originals (compared on real files, see test\compare-python.ps1):
    pe_imports.py          Get-IbPeImports, Get-IbMissingImports
    wim_sys32_list.py      Get-IbWimSystem32Names
    collect_pe_dlls.py     Copy-IbDllClosure
    make_proxy_reg.py      New-IbProxyReg
    find_catalogs.py       Find-IbCatalogs (with Get-IbFileDigests)
    make-offline-wlan-reg.py  New-IbServiceReg
  Host-side only (the build PC), dot-sourced by the engine. Reads images and registry; writes only where told.
  ASCII only.
#>

# ---------------------------------------------------------------- PE import tables (pe_imports.py) -------------------

function ConvertTo-IbFileOffset($Sections, [uint32]$Rva) {
    foreach ($s in $Sections) {
        $span = [Math]::Max([uint64]$s.VSize, [uint64]$s.RSize)
        if ($Rva -ge $s.Va -and [uint64]$Rva -lt ([uint64]$s.Va + $span)) { return [int64]($Rva - $s.Va + $s.Raw) }
    }
    return -1
}

function Read-IbCString([byte[]]$Data, [int64]$Off) {
    $end = [Array]::IndexOf($Data, [byte]0, [int]$Off)
    if ($end -lt 0) { $end = $Data.Length }
    return [Text.Encoding]::ASCII.GetString($Data, [int]$Off, [int]($end - $Off))
}

function Get-IbPeImports([string]$Path) {
    # names of the DLLs a PE file imports, lower case; delay-loaded ones end in " (delay)" (as pe_imports.py)
    $out = New-Object 'System.Collections.Generic.HashSet[string]'
    try { $d = [IO.File]::ReadAllBytes($Path) } catch { return @() }
    if ($d.Length -lt 0x40 -or $d[0] -ne 0x4D -or $d[1] -ne 0x5A) { return @() }
    try {
        $pe = [BitConverter]::ToUInt32($d, 0x3C)
        if ($pe + 24 -gt $d.Length -or $d[$pe] -ne 0x50 -or $d[$pe + 1] -ne 0x45 -or $d[$pe + 2] -ne 0 -or $d[$pe + 3] -ne 0) { return @() }
        $nsec = [BitConverter]::ToUInt16($d, $pe + 6)
        $optSize = [BitConverter]::ToUInt16($d, $pe + 20)
        $opt = $pe + 24
        $magic = [BitConverter]::ToUInt16($d, $opt)
        $dd = $opt + $(if ($magic -eq 0x20B) { 112 } else { 96 })
        $impRva = [BitConverter]::ToUInt32($d, $dd + 8)
        $dlyRva = [BitConverter]::ToUInt32($d, $dd + 13 * 8)
        $sec = $opt + $optSize
        $sections = @(for ($i = 0; $i -lt $nsec; $i++) {
            $s = $sec + $i * 40
            @{ VSize = [BitConverter]::ToUInt32($d, $s + 8); Va = [BitConverter]::ToUInt32($d, $s + 12)
               RSize = [BitConverter]::ToUInt32($d, $s + 16); Raw = [BitConverter]::ToUInt32($d, $s + 20) }
        })
        foreach ($kind in @(@{ Rva = $impRva; Size = 20; NameAt = 12; Tag = '' }, @{ Rva = $dlyRva; Size = 32; NameAt = 4; Tag = ' (delay)' })) {
            if (-not $kind.Rva) { continue }
            $off = ConvertTo-IbFileOffset $sections $kind.Rva
            while ($off -ge 0 -and ($off + $kind.Size) -le $d.Length) {
                $nameRva = [BitConverter]::ToUInt32($d, [int]($off + $kind.NameAt))
                if ($nameRva -eq 0) { break }
                $no = ConvertTo-IbFileOffset $sections $nameRva
                if ($no -ge 0 -and $no -lt $d.Length) { [void]$out.Add((Read-IbCString $d $no).ToLowerInvariant() + $kind.Tag) }
                $off += $kind.Size
            }
        }
    } catch { }
    return @($out)
}

function Sort-IbOrdinal([string[]]$Items) {
    # sorted by character code, as Python's sorted() does (Sort-Object sorts by culture)
    $a = [string[]]@($Items); [Array]::Sort($a, [StringComparer]::Ordinal); return ,$a
}

function Test-IbApiSet([string]$Name) { return ($Name.StartsWith('api-ms-win-') -or $Name.StartsWith('ext-ms-')) }

function Get-IbMissingImports([string]$Folder, [string[]]$PeNames) {
    # pe_imports.py main: every DLL the folder's programs import that the folder does not ship itself and that is not
    # an API set -> objects State (present|MISSING), Dll, Users. Any file starting with MZ counts as a program.
    $inPe = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($n in $PeNames) { if ($n) { [void]$inPe.Add($n.Trim()) } }
    $shipped = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $need = @{}
    foreach ($f in @(Get-ChildItem -LiteralPath $Folder -Recurse -File -Force -ErrorAction SilentlyContinue)) {
        [void]$shipped.Add($f.Name)
        $mz = $false
        try { $fs = [IO.File]::OpenRead($f.FullName); $b = New-Object byte[] 2; $mz = ($fs.Read($b, 0, 2) -eq 2 -and $b[0] -eq 0x4D -and $b[1] -eq 0x5A); $fs.Dispose() } catch { }
        if (-not $mz) { continue }
        $rel = $f.FullName.Substring($Folder.TrimEnd([char]92).Length + 1)
        foreach ($dll in @(Get-IbPeImports $f.FullName)) {
            if (-not $need.ContainsKey($dll)) { $need[$dll] = New-Object System.Collections.Generic.List[string] }
            $need[$dll].Add($rel)
        }
    }
    $out = @()
    foreach ($dll in (Sort-IbOrdinal @($need.Keys))) {
        $base = $dll.Replace(' (delay)', '')
        if ($shipped.Contains($base) -or (Test-IbApiSet $base)) { continue }
        $out += [pscustomobject]@{ State = $(if ($inPe.Contains($base)) { 'present' } else { 'MISSING' }); Dll = $dll; Users = (Sort-IbOrdinal @($need[$dll])) }
    }
    return $out
}

# ---------------------------------------------------------------- what a WIM's System32 holds (wim_sys32_list.py) ---

function Get-IbWimSystem32Names([string]$SevenZip, [string]$Wim) {
    # file names directly in Windows\System32 of a WIM (any image index), read with 7-Zip's technical listing
    $names = New-Object System.Collections.Generic.List[string]
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $lines = & $SevenZip l -ba -slt $Wim 2>$null
    $code = $LASTEXITCODE; $ErrorActionPreference = $eap
    if ($code -ne 0) { throw ('7-Zip could not list ' + $Wim + ' (exit ' + $code + ')') }
    foreach ($line in $lines) {
        if (-not $line.StartsWith('Path = ')) { continue }
        $parts = $line.Substring(7).Trim().Replace('/', [string][char]92).Split([char]92)
        for ($i = 0; $i -lt $parts.Length - 2; $i++) {
            if ($parts[$i] -eq 'windows' -and $parts[$i + 1] -eq 'system32' -and ($i + 3) -eq $parts.Length) { $names.Add($parts[-1]); break }
        }
    }
    return @($names)
}

function Find-IbImageIndex([string]$SevenZip, [string]$Image) {
    # the first image in an install.esd / install.wim that holds a Windows (Windows\System32\ntoskrnl.exe). In Microsoft's
    # own ESD downloads the first images are Setup media, WinPE and WinRE, so index 1 is not always a Windows.
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $lines = & $SevenZip l -ba -slt $Image 2>$null
    $code = $LASTEXITCODE; $ErrorActionPreference = $eap
    if ($code -ne 0) { throw ('7-Zip could not list ' + $Image + ' (exit ' + $code + ')') }
    $bs = [regex]::Escape([string][char]92)
    $best = $null
    foreach ($line in $lines) {
        $m = [regex]::Match($line, ('^Path = (\d+)' + $bs + 'Windows' + $bs + 'System32' + $bs + 'ntoskrnl\.exe$'), 'IgnoreCase')
        if ($m.Success) { $n = [int]$m.Groups[1].Value; if ($null -eq $best -or $n -lt $best) { $best = $n } }
    }
    if ($null -eq $best) {
        # a WIM with one image has no index folder in 7-Zip's paths
        foreach ($line in $lines) { if ($line -match ('^Path = Windows' + $bs + 'System32' + $bs + 'ntoskrnl\.exe$')) { return '' } }
        throw ('no Windows image in ' + $Image)
    }
    return [string]$best
}

# ---------------------------------------------------------------- DLLs a PE lacks, from the image (collect_pe_dlls) --

function Test-IbFolderImage([string]$Image) {
    # job 4 (6 Dec 2026): a Windows source can be a folder that holds Windows\ (this PC's own system drive, read in
    # place) instead of an install.esd / install.wim
    return [bool]($Image -and (Test-Path -LiteralPath $Image -PathType Container))
}

function Copy-IbImageFile([string]$SevenZip, [string]$Image, [string]$Index, [string]$Rel, [string]$DestDir) {
    # one file from the Windows source (Rel like Windows\Fonts\calibri.ttf) into DestDir -> $true when it is there.
    # A folder source is read in place, an image through 7-Zip. Every single-file read of the source goes through here
    # (Roda VM session, 6 Dec 2026: the first real build from this PC's Windows stopped at "calibri.ttf is not in the
    # Windows image", because the engine still asked 7-Zip to open the folder C:\).
    $leaf = Split-Path $Rel -Leaf
    if (-not (Test-Path -LiteralPath $DestDir)) { New-Item -ItemType Directory -Force -Path $DestDir | Out-Null }
    if (Test-IbFolderImage $Image) {
        $p = Join-Path $Image $Rel
        if (Test-Path -LiteralPath $p -PathType Leaf) { Copy-Item -LiteralPath $p -Destination (Join-Path $DestDir $leaf) -Force }
    } else {
        $inner = $(if ($Index) { $Index + [char]92 } else { '' }) + $Rel
        $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        & $SevenZip e -y ('-o' + $DestDir) $Image $inner 2>$null | Out-Null
        $ErrorActionPreference = $eap
    }
    return (Test-Path -LiteralPath (Join-Path $DestDir $leaf))
}

function Copy-IbDllClosure([string]$SevenZip, [string]$Image, [string]$Index, [string[]]$PeNames, [string]$OutDir, [string[]]$Dlls) {
    # extracts each wanted DLL from <index>\Windows\System32 of the image (or copies it from <folder>\Windows\System32
    # when $Image is a folder, job 4), then whatever it imports (normal + delay) that the PE lacks, until nothing new is
    # needed. API sets are skipped. -> @{ Collected; Missing }
    $inPe = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($n in $PeNames) { if ($n) { [void]$inPe.Add($n.Trim()) } }
    New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
    $done = New-Object 'System.Collections.Generic.HashSet[string]'; $missing = New-Object 'System.Collections.Generic.HashSet[string]'
    $queue = New-Object System.Collections.Generic.Queue[string]
    foreach ($w in $Dlls) { $queue.Enqueue($w.ToLowerInvariant()) }
    $bs = [string][char]92
    $folder = Test-IbFolderImage $Image
    while ($queue.Count) {
        $dll = $queue.Dequeue()
        if ($done.Contains($dll) -or $missing.Contains($dll) -or $inPe.Contains($dll)) { continue }
        $target = Join-Path $OutDir $dll
        if ($folder) {
            $from = Join-Path $Image ('Windows' + $bs + 'System32' + $bs + $dll)
            $code = 1
            if (Test-Path -LiteralPath $from -PathType Leaf) { try { Copy-Item -LiteralPath $from -Destination $target -Force; $code = 0 } catch { $code = 1 } }
        } else {
            $inner = $(if ($Index) { $Index + $bs } else { '' }) + 'Windows' + $bs + 'System32' + $bs + $dll
            $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
            & $SevenZip e -y ('-o' + $OutDir) $Image $inner 2>$null | Out-Null
            $code = $LASTEXITCODE; $ErrorActionPreference = $eap
        }
        if ($code -ne 0 -or -not (Test-Path -LiteralPath $target)) { [void]$missing.Add($dll); continue }
        [void]$done.Add($dll)
        foreach ($imp in @(Get-IbPeImports $target)) {
            $name = $imp.Replace(' (delay)', '')
            if (Test-IbApiSet $name) { continue }
            if (-not $inPe.Contains($name) -and -not $done.Contains($name) -and -not $missing.Contains($name)) { $queue.Enqueue($name) }
        }
    }
    return @{ Collected = (Sort-IbOrdinal @($done)); Missing = (Sort-IbOrdinal @($missing)) }
}

# ---------------------------------------------------------------- can a DLL load in the PE? (1846A) ------------------
# Job 4 (6 Dec 2026): a DLL from a newer Windows can ask a PE DLL for a function the PE's older copy does not have
# (dcomp.dll and dxcore.dll from 26100.9818 ask win32u.dll for functions the PE's 26100.1 lacks). Windows then refuses
# to load it. The build checks every DLL it adds, for every source, leaves such a DLL out and names it (Erlend, 1846A).

function Read-IbPeLayout([byte[]]$Data) {
    # -> @{ Pe64; Dd = offset of the data directories; Sections } or $null for a file that is not a PE image
    if ($Data.Length -lt 0x40 -or $Data[0] -ne 0x4D -or $Data[1] -ne 0x5A) { return $null }
    $pe = [BitConverter]::ToUInt32($Data, 0x3C)
    if ($pe + 24 -gt $Data.Length -or $Data[$pe] -ne 0x50 -or $Data[$pe + 1] -ne 0x45 -or $Data[$pe + 2] -ne 0 -or $Data[$pe + 3] -ne 0) { return $null }
    $nsec = [BitConverter]::ToUInt16($Data, $pe + 6)
    $optSize = [BitConverter]::ToUInt16($Data, $pe + 20)
    $opt = $pe + 24
    $magic = [BitConverter]::ToUInt16($Data, $opt)
    $sec = $opt + $optSize
    $sections = @(for ($i = 0; $i -lt $nsec; $i++) {
        $s = $sec + $i * 40
        @{ VSize = [BitConverter]::ToUInt32($Data, $s + 8); Va = [BitConverter]::ToUInt32($Data, $s + 12)
           RSize = [BitConverter]::ToUInt32($Data, $s + 16); Raw = [BitConverter]::ToUInt32($Data, $s + 20) }
    })
    return @{ Pe64 = ($magic -eq 0x20B); Dd = ($opt + $(if ($magic -eq 0x20B) { 112 } else { 96 })); Sections = $sections }
}

function Get-IbPeExports([string]$Path) {
    # the names a DLL exports (forwarded ones too) -> a HashSet (ordinal, case-sensitive like the loader)
    $set = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    try { $d = [IO.File]::ReadAllBytes($Path) } catch { return ,$set }
    $l = Read-IbPeLayout $d
    if (-not $l) { return ,$set }
    try {
        $rva = [BitConverter]::ToUInt32($d, $l.Dd)
        if (-not $rva) { return ,$set }
        $o = ConvertTo-IbFileOffset $l.Sections $rva
        if ($o -lt 0) { return ,$set }
        $n = [BitConverter]::ToUInt32($d, [int]($o + 24))
        $names = ConvertTo-IbFileOffset $l.Sections ([BitConverter]::ToUInt32($d, [int]($o + 32)))
        for ($i = 0; $i -lt $n -and $names -ge 0; $i++) {
            $no = ConvertTo-IbFileOffset $l.Sections ([BitConverter]::ToUInt32($d, [int]($names + 4 * $i)))
            if ($no -ge 0 -and $no -lt $d.Length) { [void]$set.Add((Read-IbCString $d $no)) }
        }
    } catch { }
    return ,$set
}

function Get-IbPeNamedImports([string]$Path) {
    # every imported function -> objects Dll (lower case), Fn ('#<n>' for an import by ordinal), Delay
    $out = New-Object System.Collections.Generic.List[object]
    try { $d = [IO.File]::ReadAllBytes($Path) } catch { return @() }
    $l = Read-IbPeLayout $d
    if (-not $l) { return @() }
    $step = $(if ($l.Pe64) { 8 } else { 4 })
    try {
        foreach ($k in @(@{ Rva = [BitConverter]::ToUInt32($d, $l.Dd + 8); Size = 20; NameAt = 12; Delay = $false },
                         @{ Rva = [BitConverter]::ToUInt32($d, $l.Dd + 13 * 8); Size = 32; NameAt = 4; Delay = $true })) {
            if (-not $k.Rva) { continue }
            $o = ConvertTo-IbFileOffset $l.Sections $k.Rva
            while ($o -ge 0 -and ($o + $k.Size) -le $d.Length) {
                $nr = [BitConverter]::ToUInt32($d, [int]($o + $k.NameAt))
                if (-not $nr) { break }
                $no = ConvertTo-IbFileOffset $l.Sections $nr
                $dll = $(if ($no -ge 0) { (Read-IbCString $d $no).ToLowerInvariant() } else { '' })
                # the name table: OriginalFirstThunk (normal; FirstThunk when it is 0) or ImportNameTableRVA (delay)
                if ($k.Delay) { $th = [BitConverter]::ToUInt32($d, [int]($o + 16)) }
                else { $th = [BitConverter]::ToUInt32($d, [int]$o); if (-not $th) { $th = [BitConverter]::ToUInt32($d, [int]($o + 16)) } }
                $to = $(if ($th) { ConvertTo-IbFileOffset $l.Sections $th } else { -1 })
                while ($dll -and $to -ge 0 -and ($to + $step) -le $d.Length) {
                    $v = $(if ($l.Pe64) { [BitConverter]::ToUInt64($d, [int]$to) } else { [uint64][BitConverter]::ToUInt32($d, [int]$to) })
                    if ($v -eq 0) { break }
                    # the top bit of the entry (its last byte, little-endian) marks an import by ordinal
                    $byOrd = ($d[[int]$to + $step - 1] -band 0x80) -ne 0
                    if ($byOrd) { $fn = '#' + [BitConverter]::ToUInt16($d, [int]$to) }
                    else { $fo = ConvertTo-IbFileOffset $l.Sections ([uint32]([BitConverter]::ToUInt32($d, [int]$to) -band 0x7FFFFFFF)); $fn = $(if ($fo -ge 0) { Read-IbCString $d ($fo + 2) } else { '' }) }
                    if ($fn) { $out.Add([pscustomobject]@{ Dll = $dll; Fn = $fn; Delay = $k.Delay }) }
                    $to += $step
                }
                $o += $k.Size
            }
        }
    } catch { }
    return $out.ToArray()
}

function Test-IbPeLoadable([string]$Folder, [string]$PeSys32) {
    # which DLLs in $Folder cannot load in the PE whose System32 is $PeSys32: a load-time import, by name, of a function
    # that the PE's own copy of that DLL does not export; then every DLL in $Folder that imports such a DLL at load time.
    # A delay-loaded gap does not stop a DLL from loading (only that call fails): those come back apart, for the log.
    # Not checked: API-set imports (api-ms-win-*, ext-ms-*) and imports by ordinal.
    # -> @{ Out = objects Dll, Why, Count, Functions; Delay = strings }
    $mine = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $files = @(Get-ChildItem -LiteralPath $Folder -Filter '*.dll' -File -ErrorAction SilentlyContinue)
    foreach ($f in $files) { [void]$mine.Add($f.Name) }
    $exports = @{}; $loadDeps = @{}; $real = @{}
    $out = [ordered]@{}
    $delay = New-Object System.Collections.Generic.List[string]
    foreach ($f in $files) {
        $name = $f.Name.ToLowerInvariant(); $real[$name] = $f.Name
        $imps = @(Get-IbPeNamedImports $f.FullName)
        $loadDeps[$name] = @($imps | Where-Object { -not $_.Delay } | ForEach-Object { $_.Dll } | Sort-Object -Unique)
        $miss = [ordered]@{}
        foreach ($i in $imps) {
            $t = $i.Dll
            if ((Test-IbApiSet $t) -or $mine.Contains($t) -or $i.Fn.StartsWith('#')) { continue }
            if (-not $exports.ContainsKey($t)) {
                $p = Join-Path $PeSys32 $t
                $exports[$t] = $(if (Test-Path -LiteralPath $p -PathType Leaf) { Get-IbPeExports $p } else { $null })
            }
            if ($null -eq $exports[$t] -or $exports[$t].Contains($i.Fn)) { continue }
            if ($i.Delay) { $delay.Add($f.Name + ' -> ' + $t + '!' + $i.Fn + ' (delay-loaded: only that call fails)'); continue }
            if (-not $miss.Contains($t)) { $miss[$t] = New-Object System.Collections.Generic.List[string] }
            $miss[$t].Add($i.Fn)
        }
        if ($miss.Count) {
            $n = 0; $fns = @(); $parts = @()
            foreach ($t in $miss.Keys) { $n += $miss[$t].Count; $fns += @($miss[$t] | ForEach-Object { $t + '!' + $_ }); $parts += ([string]$miss[$t].Count + ' function' + $(if ($miss[$t].Count -ne 1) { 's' } else { '' }) + ' in ' + $t) }
            $out[$name] = [pscustomobject]@{ Dll = $f.Name; Count = $n; Functions = $fns; Why = ('it needs ' + ($parts -join ' and ') + ' that this Windows PE does not have') }
        }
    }
    do {
        $more = $false
        foreach ($name in @($loadDeps.Keys)) {
            if ($out.Contains($name)) { continue }
            $hit = @($loadDeps[$name] | Where-Object { $out.Contains($_) })
            if ($hit.Count) {
                $out[$name] = [pscustomobject]@{ Dll = $real[$name]; Count = 0; Functions = @(); Why = ('it needs ' + (@($hit | ForEach-Object { $real[$_] }) -join ', ') + ', which cannot load either') }
                $more = $true
            }
        }
    } while ($more)
    return @{ Out = @($out.Values); Delay = $delay.ToArray() }
}

# ---------------------------------------------------------------- COM proxy keys (make_proxy_reg.py) ----------------

$IbProxyClsid = '{95E15D0A-66E6-93D9-C53C-76E6219D3341}'

function New-IbProxyReg([string]$PeHiveFile, [string]$OutReg, [string]$Root, [string]$FromKey = 'HKLM:\SOFTWARE\Classes\Interface') {
    # a .reg that registers OneCoreUAPCommonProxyStub.dll in the PE's offline SOFTWARE hive (loaded at $Root, e.g.
    # HKEY_LOCAL_MACHINE\IANITOR_SW): the CLSID + every Interface under $FromKey whose ProxyStubClsid32 is that CLSID
    # and that the PE hive lacks. $FromKey is this PC's registry by default; the source image's own SOFTWARE hive,
    # loaded, is the better source (same build as the DLLs). Writes UTF-16 with BOM, as regedit does.
    $bs = [string][char]92
    $Root = $Root.TrimEnd([char]92)
    $hive = [Text.Encoding]::GetEncoding(28591).GetString([IO.File]::ReadAllBytes($PeHiveFile)).ToUpperInvariant()
    $iids = New-Object System.Collections.Generic.List[string]; $already = 0
    foreach ($k in @(Get-ChildItem -LiteralPath $FromKey -ErrorAction SilentlyContinue)) {
        $ps = $null
        try { $ps = (Get-Item -LiteralPath ($k.PSPath + $bs + 'ProxyStubClsid32') -ErrorAction Stop).GetValue('') } catch { }
        if (-not $ps -or $ps.ToUpperInvariant() -ne $IbProxyClsid) { continue }
        $name = $k.PSChildName.ToUpperInvariant()
        if ($hive.IndexOf($name, [StringComparison]::Ordinal) -ge 0) { $already++; continue }
        $iids.Add($name)
    }
    $dll = (@('X:', 'Windows', 'System32', 'OneCoreUAPCommonProxyStub.dll') -join ($bs + $bs))
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($l in @('Windows Registry Editor Version 5.00', '',
                     ('[' + (@($Root, 'Classes', 'CLSID', $IbProxyClsid) -join $bs) + ']'), '@="PSFactoryBuffer"', '',
                     ('[' + (@($Root, 'Classes', 'CLSID', $IbProxyClsid, 'InprocServer32') -join $bs) + ']'),
                     ('@="' + $dll + '"'), '"ThreadingModel"="Both"', '')) { $lines.Add($l) }
    foreach ($iid in (Sort-IbOrdinal @($iids))) {
        $lines.Add('[' + (@($Root, 'Classes', 'Interface', $iid, 'ProxyStubClsid32') -join $bs) + ']')
        $lines.Add('@="' + $IbProxyClsid + '"'); $lines.Add('')
    }
    [IO.File]::WriteAllText($OutReg, (($lines -join "`r`n") + "`r`n"), (New-Object System.Text.UnicodeEncoding($false, $true)))
    $must = @('{000214E6-0000-0000-C000-000000000046}', '{000214F2-0000-0000-C000-000000000046}')
    return @{ Written = $iids.Count; Already = $already; Has = @($must | Where-Object { $iids.Contains($_) }) }
}

# ---------------------------------------------------------------- which catalog signs a file (find_catalogs.py) -----

function Get-IbFileDigests([byte[]]$Data) {
    # Authenticode PE hashes (SHA1, SHA256) for PE files, then the flat SHA1 and SHA256 of the whole file
    $list = New-Object System.Collections.Generic.List[byte[]]
    $pe = $null
    if ($Data.Length -gt 0x40 -and $Data[0] -eq 0x4D -and $Data[1] -eq 0x5A) {
        $p = [BitConverter]::ToUInt32($Data, 0x3C)
        if ($p + 24 -lt $Data.Length -and $Data[$p] -eq 0x50 -and $Data[$p + 1] -eq 0x45 -and $Data[$p + 2] -eq 0 -and $Data[$p + 3] -eq 0) {
            $opt = $p + 24
            $magic = [BitConverter]::ToUInt16($Data, $opt)
            $csum = $opt + 64
            $dd = $opt + $(if ($magic -eq 0x10B) { 96 } else { 112 })
            $secdir = $dd + 4 * 8
            $certOff = [BitConverter]::ToUInt32($Data, $secdir); $certLen = [BitConverter]::ToUInt32($Data, $secdir + 4)
            $end = $(if ($certOff -and $certLen) { [int]$certOff } else { $Data.Length })
            $parts = @(@(0, $csum), @(($csum + 4), ($secdir - $csum - 4)), @(($secdir + 8), ($end - $secdir - 8)))
            foreach ($algo in @('SHA1', 'SHA256')) {
                $h = [Security.Cryptography.HashAlgorithm]::Create($algo)
                foreach ($q in $parts) { if ($q[1] -gt 0) { [void]$h.TransformBlock($Data, $q[0], $q[1], $null, 0) } }
                [void]$h.TransformFinalBlock((New-Object byte[] 0), 0, 0)
                $list.Add($h.Hash); $h.Dispose()
            }
        }
    }
    foreach ($algo in @('SHA1', 'SHA256')) { $h = [Security.Cryptography.HashAlgorithm]::Create($algo); $list.Add($h.ComputeHash($Data)); $h.Dispose() }
    return $list
}

function Find-IbCatalogs([string]$CatalogDir, [string[]]$Files) {
    # for each file: the .cat files in $CatalogDir that hold one of its digests (catalogs keep each member's digest as
    # raw bytes) -> objects File, Catalogs (empty = NOT FOUND), catalogs in name order.
    # Job 4 (6 Dec 2026): all catalogs are joined into one string and each digest is looked up once in it (a live
    # CatRoot has about 3,200 catalogs; one pipeline per catalog took 26 s for a dozen files, this takes about 0.15 s
    # a file). A hit that would cross from one catalog into the next does not count.
    $latin = [Text.Encoding]::GetEncoding(28591)
    $names = Sort-IbOrdinal @(Get-ChildItem -LiteralPath $CatalogDir -File | Where-Object { $_.Name.ToLowerInvariant().EndsWith('.cat') } | ForEach-Object { $_.Name })
    $sb = New-Object System.Text.StringBuilder
    $starts = New-Object 'System.Collections.Generic.List[int]'
    foreach ($n in $names) { $starts.Add($sb.Length); [void]$sb.Append($latin.GetString([IO.File]::ReadAllBytes((Join-Path $CatalogDir $n)))) }
    $blob = $sb.ToString(); $sb = $null
    $out = @()
    foreach ($path in $Files) {
        $hit = New-Object 'System.Collections.Generic.SortedSet[int]'
        foreach ($dg in @(Get-IbFileDigests ([IO.File]::ReadAllBytes($path)) | ForEach-Object { $latin.GetString($_) })) {
            $i = $blob.IndexOf($dg, [StringComparison]::Ordinal)
            while ($i -ge 0) {
                $k = $starts.BinarySearch($i); if ($k -lt 0) { $k = (-bnot $k) - 1 }
                $end = $(if ($k + 1 -lt $starts.Count) { $starts[$k + 1] } else { $blob.Length })
                if ($k -ge 0 -and ($i + $dg.Length) -le $end) { [void]$hit.Add($k) }
                $i = $(if ($i + 1 -lt $blob.Length) { $blob.IndexOf($dg, $i + 1, [StringComparison]::Ordinal) } else { -1 })
            }
        }
        $out += [pscustomobject]@{ File = [IO.Path]::GetFileName($path); Catalogs = @($hit | ForEach-Object { $names[$_] }) }
    }
    return $out
}

function Select-IbNewestCatalogs($Result) {
    # for each file, of the catalogs that hold it, only those with the highest version in their name
    # (...~10.0.26100.9974.cat); a file whose catalogs carry no version keeps them all. Stage-WifiInbox.ps1 preferred one
    # hard-coded update level (10.0.26100.6584, the laptop's ESD); the newest fits any source (job 4, 6 Dec 2026).
    # -> @{ Catalogs = names, each once; Missing = files no catalog holds }
    $need = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $missing = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($r in @($Result)) {
        $cats = @($r.Catalogs | Where-Object { $_ })
        if (-not $cats.Count) { [void]$missing.Add([string]$r.File); continue }
        $ver = @{}
        foreach ($c in $cats) { $m = [regex]::Match($c, '(\d+\.\d+\.\d+\.\d+)\.cat$', 'IgnoreCase'); if ($m.Success) { $ver[$c] = [version]$m.Groups[1].Value } }
        $pick = $cats
        if ($ver.Count) { $max = @($ver.Values | Sort-Object -Descending)[0]; $pick = @($ver.Keys | Where-Object { $ver[$_] -eq $max }) }
        foreach ($c in $pick) { [void]$need.Add($c) }
    }
    return @{ Catalogs = (Sort-IbOrdinal @($need)); Missing = (Sort-IbOrdinal @($missing)) }
}

# ---------------------------------------------------------------- the Wi-Fi parts from the source (1849A, 1850A) -----

$IbCatRootGuid = '{F750E6C3-38EE-11D1-85E5-00C04FC295EE}'
# the services the Wi-Fi stack needs, and the blocks of their keys that are one PC's own state, never the PE's: the
# adapters it has seen (NativeWifiP and vwififlt), and every \State key (job 4 check, 6 Dec 2026: erbo2's export had 31
# such blocks that the two old drops let through)
$IbWlanServices = @('WlanSvc', 'Wcmsvc', 'EapHost', 'NativeWifiP', 'Ndisuio', 'vwififlt', 'vwifibus')
$IbWlanDrop = @('\Parameters\Adapters', '\NdisAdapters', '\State]', '\State\')

function Get-IbInfDriverVer([string]$Inf) {
    # the version in an INF's DriverVer line ("DriverVer = 06/21/2006,10.0.26100.1"), or 0.0
    try { foreach ($l in [IO.File]::ReadAllLines($Inf)) { $m = [regex]::Match($l, '^\s*DriverVer\s*=\s*[^,]*,\s*([0-9]+(\.[0-9]+){1,3})', 'IgnoreCase'); if ($m.Success) { return [version]$m.Groups[1].Value } } } catch { }
    return [version]'0.0'
}

function Find-IbRepoPackage([string]$RepoDir, [string]$InfName) {
    # the newest DriverStore folder of one package (netvwifibus.inf_amd64_<hash>); the hash differs between builds
    # (netvwifimp: ...f582fa38c522282e on the laptop's ESD, ...5b4e660dcf69b651 on erbo2), so it is found by pattern.
    # -> the folder's full path, or $null
    $best = $null; $bestV = $null
    foreach ($d in @(Get-ChildItem -LiteralPath $RepoDir -Directory -Filter ($InfName + '_*') -ErrorAction SilentlyContinue)) {
        $inf = Join-Path $d.FullName $InfName
        if (-not (Test-Path -LiteralPath $inf)) { continue }
        $v = Get-IbInfDriverVer $inf
        if ($null -eq $best -or $v -gt $bestV) { $best = $d.FullName; $bestV = $v }
    }
    return $best
}

function Get-IbWifiPackages([string]$RepoDir) {
    # Windows' own Wi-Fi miniport packages in a DriverStore FileRepository: a folder with an INF that says *IfType = 71
    # (IEEE 802.11), not the virtual SoftAP miniport (netvwifimp) or Hyper-V (wnetvsc), and without a .cat of its own: an
    # inbox package is signed by Windows' catalogs, a driver from a maker or from Windows Update brings its own .cat
    # (1850A: Windows' own drivers only). Two versions of one package: the newest (DriverVer).
    # -> objects Name, Path, Version, sorted by name
    $byBase = @{}
    foreach ($d in @(Get-ChildItem -LiteralPath $RepoDir -Directory -ErrorAction SilentlyContinue)) {
        if ($d.Name -match '^(netvwifimp|wnetvsc)\.inf_') { continue }
        $infs = @(Get-ChildItem -LiteralPath $d.FullName -Filter '*.inf' -File -ErrorAction SilentlyContinue | Where-Object { Select-String -LiteralPath $_.FullName -Pattern '^\s*\*IfType\s*=\s*71' -Quiet })
        if (-not $infs.Count) { continue }
        if (@(Get-ChildItem -LiteralPath $d.FullName -Filter '*.cat' -File -ErrorAction SilentlyContinue).Count) { continue }
        $v = Get-IbInfDriverVer $infs[0].FullName
        $base = $d.Name -replace '_[0-9a-fA-F]{16}$', ''
        if (-not $byBase.ContainsKey($base) -or $v -gt $byBase[$base].Version) { $byBase[$base] = [pscustomobject]@{ Name = $d.Name; Path = $d.FullName; Version = $v } }
    }
    return @($byBase.Values | Sort-Object Name)
}

function Save-IbWifiParts([string]$SevenZip, [string]$Image, [string]$Index, [string]$OutDir) {
    # The Wi-Fi parts that come from the Windows source, made at build time for every source (1849A, 1850A, job 4,
    # 6 Dec 2026; until then Stage-WifiInbox.ps1 and find_catalogs.py made them by hand). $Image is an install.esd /
    # install.wim (7-Zip reads it: two passes) or a folder that holds Windows\ (this PC's own system drive, read in place).
    #   <OutDir>\stack\    the Native WiFi drivers, their INFs and, when the source has them, their en-US message files
    #   <OutDir>\drivers\  Windows' own Wi-Fi miniport packages, one folder each, vwifibus.sys beside each (for the stick)
    #   <OutDir>\cat\      the catalogs that sign all of them (for each file the newest that holds it)
    # -> @{ Packages; Bytes (of drivers\); NoMui = the message files the source lacks; NoCatalog = files no catalog holds;
    #       Catalogs = names; Log = lines }
    $bs = [string][char]92
    $folder = Test-IbFolderImage $Image
    $pre = $(if (-not $folder -and $Index) { $Index + $bs } else { '' })
    $fr = 'Windows\System32\DriverStore\FileRepository'
    $stack = Join-Path $OutDir 'stack'; $drv = Join-Path $OutDir 'drivers'; $catOut = Join-Path $OutDir 'cat'; $tmp = Join-Path $OutDir 'tmp'
    foreach ($d in @($stack, $drv, $catOut, $tmp)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
    $log = New-Object System.Collections.Generic.List[string]
    $seven = {
        param([string]$To, [string[]]$Names)
        $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        & $SevenZip x -y ('-o' + $To) $Image @($Names | ForEach-Object { $pre + $_ }) 2>$null | Out-Null
        $c = $LASTEXITCODE; $ErrorActionPreference = $eap
        if ($c -ne 0) { throw ('7-Zip could not read ' + $Image + ' (exit ' + $c + ')') }
    }
    # 1. the package list (an image: one pass for every DriverStore INF and .cat)
    if ($folder) { $root = $Image }
    else { & $seven (Join-Path $tmp 'infs') @(($fr + '\*\*.inf'), ($fr + '\*\*.cat')); $root = (Join-Path $tmp 'infs') + $(if ($pre) { $bs + $pre.TrimEnd([char]92) } else { '' }) }
    $repo = Join-Path $root $fr
    $pk = @(Get-IbWifiPackages $repo)
    $bus = Find-IbRepoPackage $repo 'netvwifibus.inf'; $mp = Find-IbRepoPackage $repo 'netvwifimp.inf'
    if (-not $bus) { throw 'this Windows has no netvwifibus driver package (DriverStore), which every Wi-Fi driver needs' }
    $log.Add('Wi-Fi driver packages: ' + $pk.Count + '; vwifibus from ' + (Split-Path -Leaf $bus) + $(if ($mp) { ', vwifimp from ' + (Split-Path -Leaf $mp) } else { ', no vwifimp (SoftAP) package' }))
    $sysRel = @('Windows\System32\drivers\nwifi.sys', 'Windows\System32\drivers\ndisuio.sys', 'Windows\System32\drivers\vwififlt.sys',
                'Windows\System32\drivers\WdiWiFi.sys', 'Windows\INF\netnwifi.inf', 'Windows\INF\netvwififlt.inf', 'Windows\INF\ndisuio.inf',
                'Windows\INF\netvwifibus.inf', 'Windows\INF\netvwifimp.inf')
    $muiRel = @('Windows\System32\drivers\en-US\nwifi.sys.mui', 'Windows\System32\drivers\en-US\ndisuio.sys.mui')
    $busRel = $fr + $bs + (Split-Path -Leaf $bus) + $bs + 'vwifibus.sys'
    $mpRel = $(if ($mp) { $fr + $bs + (Split-Path -Leaf $mp) + $bs + 'vwifimp.sys' } else { $null })
    $catRel = 'Windows\System32\CatRoot\' + $IbCatRootGuid
    # 2. the files (an image: one more pass for everything else; a folder: read in place)
    if ($folder) { $src = $Image }
    else {
        $names = @($sysRel) + @($muiRel) + @($busRel) + @(@($mpRel) | Where-Object { $_ }) + @($pk | ForEach-Object { $fr + $bs + $_.Name + $bs + '*' }) + @($catRel + $bs + '*.cat')
        & $seven (Join-Path $tmp 'x') $names
        $src = (Join-Path $tmp 'x') + $(if ($pre) { $bs + $pre.TrimEnd([char]92) } else { '' })
    }
    foreach ($rel in @($sysRel) + @($busRel) + @(@($mpRel) | Where-Object { $_ })) {
        $p = Join-Path $src $rel
        if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { throw ('this Windows lacks ' + $rel) }
        Copy-Item -LiteralPath $p -Destination $stack -Force
    }
    $noMui = @()
    foreach ($rel in $muiRel) {
        $p = Join-Path $src $rel
        if (Test-Path -LiteralPath $p -PathType Leaf) { Copy-Item -LiteralPath $p -Destination $stack -Force } else { $noMui += (Split-Path -Leaf $rel) }
    }
    foreach ($p in $pk) {
        $to = Join-Path $drv $p.Name
        Copy-Item -LiteralPath (Join-Path (Join-Path $src $fr) $p.Name) -Destination $to -Recurse -Force
        # every miniport INF does Include=netvwifibus.inf + Needs=VWiFiBus.CopyFiles: the PE has no DriverStore record of
        # that package, so a copy beside each miniport lets the install find the file in the package itself
        Copy-Item -LiteralPath (Join-Path $stack 'vwifibus.sys') -Destination $to -Force
    }
    $bytes = [int64](@(Get-ChildItem -LiteralPath $drv -Recurse -File | ForEach-Object { $_.Length }) | Measure-Object -Sum).Sum
    $log.Add('Wi-Fi driver packages for the stick: ' + $pk.Count + ', ' + [Math]::Round($bytes / 1MB) + ' MB')
    # 3. the catalogs that sign them, from the same source's CatRoot
    $targets = @(Get-ChildItem -LiteralPath $stack -File | Where-Object { $_.Extension -ne '.mui' } | ForEach-Object { $_.FullName }) +
               @(Get-ChildItem -LiteralPath $drv -Recurse -File -Include '*.sys', '*.inf', '*.dll' | ForEach-Object { $_.FullName })
    $catDir = Join-Path $src $catRel
    if (-not (Test-Path -LiteralPath $catDir)) { throw ('this Windows has no catalog folder (' + $catRel + ')') }
    $sel = Select-IbNewestCatalogs @(Find-IbCatalogs $catDir $targets)
    foreach ($c in $sel.Catalogs) { Copy-Item -LiteralPath (Join-Path $catDir $c) -Destination $catOut -Force }
    $log.Add('catalogs that sign them: ' + @($sel.Catalogs).Count + $(if (@($sel.Missing).Count) { '; in no catalog: ' + (@($sel.Missing) -join ', ') } else { '' }))
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    return @{ Packages = $pk.Count; Bytes = $bytes; NoMui = $noMui; NoCatalog = @($sel.Missing); Catalogs = @($sel.Catalogs); Log = $log.ToArray() }
}

function Get-IbWifiDriverSize([string]$WinRoot) {
    # the size Windows' own Wi-Fi drivers would take on the stick, read in place from a folder that holds Windows\ (this
    # PC's, for the builder page before the build: 1850A) -> @{ Packages; Bytes }
    $repo = Join-Path $WinRoot 'Windows\System32\DriverStore\FileRepository'
    $pk = @(Get-IbWifiPackages $repo)
    $bus = Find-IbRepoPackage $repo 'netvwifibus.inf'
    $busLen = $(if ($bus -and (Test-Path -LiteralPath (Join-Path $bus 'vwifibus.sys'))) { (Get-Item -LiteralPath (Join-Path $bus 'vwifibus.sys')).Length } else { 0 })
    $bytes = [int64](@($pk | ForEach-Object { Get-ChildItem -LiteralPath $_.Path -Recurse -File -ErrorAction SilentlyContinue } | ForEach-Object { $_.Length }) | Measure-Object -Sum).Sum
    return @{ Packages = $pk.Count; Bytes = ($bytes + $busLen * $pk.Count) }
}

function New-IbWlanServiceReg([string]$OutDir) {
    # the Wi-Fi services' keys for the PE's SYSTEM hive, from THIS PC's registry (1849A: made at build time, for every
    # source; it was wlan-services.reg, made by hand): reg export of each service, then New-IbServiceReg without each
    # PC's own state. -> @{ Reg = <OutDir>\wlan-services.reg; Report; Failed = services reg export could not read }
    $bs = [string][char]92
    $raw = Join-Path $OutDir 'regraw'
    if (Test-Path -LiteralPath $raw) { Remove-Item -LiteralPath $raw -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $raw | Out-Null
    $failed = @()
    foreach ($s in $IbWlanServices) {
        $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        & reg.exe export ('HKLM\SYSTEM\CurrentControlSet\Services\' + $s) (Join-Path $raw ($s + '.reg')) /y 2>$null | Out-Null
        $c = $LASTEXITCODE; $ErrorActionPreference = $eap
        if ($c -ne 0) { $failed += $s }
    }
    $reg = Join-Path $OutDir 'wlan-services.reg'
    $r = New-IbServiceReg @($IbWlanServices | ForEach-Object { Join-Path $raw ($_ + '.reg') }) $reg ('HKEY_LOCAL_MACHINE' + $bs + 'SYSTEM' + $bs + 'CurrentControlSet') ('HKEY_LOCAL_MACHINE' + $bs + 'IANITOR_SYS' + $bs + 'ControlSet001') $IbWlanDrop
    return @{ Reg = $reg; Report = $r.Report; Failed = $failed }
}

function Format-IbCatalogLines($Result) {
    return @($Result | ForEach-Object { $_.File + "`t" + $(if ($_.Catalogs.Count) { $_.Catalogs -join '|' } else { 'NOT FOUND' }) })
}

# ---------------------------------------------------------------- service keys for an offline hive -------------------

function New-IbServiceReg([string[]]$Exports, [string]$OutReg, [string]$From, [string]$To, [string[]]$Drop) {
    # make-offline-wlan-reg.py: joins reg.exe exports (UTF-16) into one .reg whose key paths start at $To instead of
    # $From (for example HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet -> HKEY_LOCAL_MACHINE\IANITOR_SYS\ControlSet001).
    # Blocks whose header contains one of $Drop (machine-specific state) are left out. Missing exports are skipped.
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('Windows Registry Editor Version 5.00'); $lines.Add('')
    $report = @()
    foreach ($path in $Exports) {
        if (-not (Test-Path -LiteralPath $path)) { $report += ('SKIP (missing export): ' + [IO.Path]::GetFileNameWithoutExtension($path)); continue }
        $text = [IO.File]::ReadAllText($path, [Text.Encoding]::Unicode)
        $dropped = 0; $skipping = $false
        foreach ($line in ($text -split "`r`n|`n|`r")) {
            $s = $line.Trim()
            if ($s.StartsWith('Windows Registry Editor')) { continue }
            if ($s.StartsWith('[')) {
                $skipping = @($Drop | Where-Object { $s.ToLowerInvariant().Contains($_.ToLowerInvariant()) }).Count -gt 0
                if ($skipping) { $dropped++; continue }
            }
            if ($skipping) { continue }
            if ($s -eq '' -and ($lines.Count -eq 0 -or $lines[$lines.Count - 1] -eq '')) { continue }
            $lines.Add($line.Replace($From, $To))
        }
        $lines.Add('')
        $report += ('added: ' + [IO.Path]::GetFileNameWithoutExtension($path) + $(if ($dropped) { ' (dropped ' + $dropped + ' machine-specific block(s))' } else { '' }))
    }
    [IO.File]::WriteAllText($OutReg, (($lines -join "`r`n") + "`r`n"), (New-Object System.Text.UnicodeEncoding($false, $true)))
    return @{ Lines = $lines.Count; Report = $report }
}
