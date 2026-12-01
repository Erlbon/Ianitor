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

function Copy-IbDllClosure([string]$SevenZip, [string]$Image, [string]$Index, [string[]]$PeNames, [string]$OutDir, [string[]]$Dlls) {
    # extracts each wanted DLL from <index>\Windows\System32 of the image, then whatever it imports (normal + delay)
    # that the PE lacks, until nothing new is needed. API sets are skipped. -> @{ Collected; Missing }
    $inPe = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($n in $PeNames) { if ($n) { [void]$inPe.Add($n.Trim()) } }
    New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
    $done = New-Object 'System.Collections.Generic.HashSet[string]'; $missing = New-Object 'System.Collections.Generic.HashSet[string]'
    $queue = New-Object System.Collections.Generic.Queue[string]
    foreach ($w in $Dlls) { $queue.Enqueue($w.ToLowerInvariant()) }
    $bs = [string][char]92
    while ($queue.Count) {
        $dll = $queue.Dequeue()
        if ($done.Contains($dll) -or $missing.Contains($dll) -or $inPe.Contains($dll)) { continue }
        $inner = $(if ($Index) { $Index + $bs } else { '' }) + 'Windows' + $bs + 'System32' + $bs + $dll
        $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        & $SevenZip e -y ('-o' + $OutDir) $Image $inner 2>$null | Out-Null
        $code = $LASTEXITCODE; $ErrorActionPreference = $eap
        $target = Join-Path $OutDir $dll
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
    # raw bytes) -> objects File, Catalogs (empty = NOT FOUND)
    $latin = [Text.Encoding]::GetEncoding(28591)
    $names = Sort-IbOrdinal @(Get-ChildItem -LiteralPath $CatalogDir -File | Where-Object { $_.Name.ToLowerInvariant().EndsWith('.cat') } | ForEach-Object { $_.Name })
    $cats = @(foreach ($n in $names) { @{ Name = $n; Blob = $latin.GetString([IO.File]::ReadAllBytes((Join-Path $CatalogDir $n))) } })
    $out = @()
    foreach ($path in $Files) {
        $digests = @(Get-IbFileDigests ([IO.File]::ReadAllBytes($path)) | ForEach-Object { $latin.GetString($_) })
        $hits = @($cats | Where-Object { $blob = $_.Blob; @($digests | Where-Object { $blob.IndexOf($_, [StringComparison]::Ordinal) -ge 0 }).Count -gt 0 } | ForEach-Object { $_.Name })
        $out += [pscustomobject]@{ File = [IO.Path]::GetFileName($path); Catalogs = $hits }
    }
    return $out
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
