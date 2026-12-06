<#
  IanitorAppMover.ps1 - the app mover inside Licence mover (Erlend 24C, 6 Dec 2026). ASCII only (runs in IanitorPE).

  Turns the installed-programs list of a Windows (live, or a dead install's registry in IanitorPE) into
  programs.json, the list a new Windows installs from (w11ppi opens it as a profile). Each program is matched to a
  pinget id (the winget id) and, where there is one, a w11ppi catalog id.

  Matching, in this order (the first that answers wins):
    1. the overrides file of one PC (-Overrides: "leave_out" and "by_hand", the owner's own choices);
    2. Ianitor's table, ianitor-apps.json beside this script (works offline, in IanitorPE): "programs" first,
       then "leave_out" (drivers, runtimes, redistributables, SDK add-ons, parts of other programs);
    3. pinget's own match ("pinget list"), only when pinget was asked: match "guess", the row says to check it;
    4. nothing: match "none", the new Windows gets it by hand.
  App packages (MSIX / Store) are listed only when the table knows them; the others are counted, not listed.

  The programs.json format is shared with w11ppi (change it only by agreement):
    { "format": "ianitor-programs/1",
      "source": { "computer", "windows", "read_from", "date" },
      "programs": [ { "name", "version", "publisher", "pinget", "w11ppi", "match": exact|guess|none, "note" } ] }
  Nothing here downloads anything. Invoke-IamPingetList runs pinget, which downloads the winget index when it has
  none; the caller says so before it asks.
#>

$IamFormat = 'ianitor-programs/1'

function Get-IamTable {
    # the shipped table (ianitor-apps.json beside this script), or $null when it is missing or broken
    param([string]$Path = (Join-Path $PSScriptRoot 'ianitor-apps.json'))
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    try { return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return $null }
}

function Get-IamOverrides {
    # one PC's own choices: { "leave_out": [ { "name": regex, "why": text } ], "by_hand": [ { "name": regex, "note": text } ] }
    param([string]$Path)
    if (-not $Path) { return $null }
    if (-not (Test-Path -LiteralPath $Path)) { throw ('The overrides file is not there: ' + $Path) }
    return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json)
}

function Get-IamCatalog {
    # w11ppi's catalog (Deploy\Packs\*.json, files starting with _ skipped): a list of @{ Id; Winget; Name }
    param([string]$PacksDir)
    $out = @()
    if (-not $PacksDir -or -not (Test-Path -LiteralPath $PacksDir)) { return $out }
    foreach ($f in @(Get-ChildItem -LiteralPath $PacksDir -Filter '*.json' | Where-Object { $_.Name -notlike '_*' } | Sort-Object Name)) {
        try { $c = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { continue }
        foreach ($p in @($c.packages)) {
            if (-not $p.id) { continue }
            # the pinget (winget) id: sources.pinget (w11ppi's "pinget first", 6 Dec 2026; then manager "pinget" and id
            # is the pack key), else sources.winget, else the id itself for manager "winget"
            $wg = $null
            if ($p.sources -and $p.sources.pinget) { $wg = $p.sources.pinget }
            elseif ($p.sources -and $p.sources.winget) { $wg = $p.sources.winget }
            elseif ($p.manager -eq 'winget') { $wg = $p.id }
            $out += [pscustomobject]@{ Id = [string]$p.id; Winget = $wg; Name = [string]$p.name }
        }
    }
    return $out
}

function Get-IamAppxPrograms {
    # app packages (MSIX / Store) of every user, from SOFTWARE\...\Appx\AppxAllUserStore\<user SID>\<full name>:
    # works on a mounted offline hive too. -Live adds Get-AppxPackage (this user's), which also sees sideloaded apps
    # the store key leaves out (Claude, WinDbg on erbo2). One row per package family, the newest version.
    param([string]$Root = 'HKLM:\SOFTWARE', [switch]$Live)
    $fam = @{}
    $store = $Root + '\Microsoft\Windows\CurrentVersion\Appx\AppxAllUserStore'
    if (Test-Path -LiteralPath $store) {
        foreach ($u in @(Get-ChildItem -LiteralPath $store -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -like 'S-1-5-21-*' })) {
            foreach ($k in @(Get-ChildItem -LiteralPath $u.PSPath -ErrorAction SilentlyContinue)) {
                $parts = $k.PSChildName -split '_'
                if ($parts.Count -lt 5) { continue }
                Add-IamAppxRow $fam $parts[0] $parts[1] ($parts[0] + '_' + $parts[-1])
            }
        }
    }
    if ($Live -and (Get-Command Get-AppxPackage -ErrorAction SilentlyContinue)) {
        try {
            foreach ($a in @(Get-AppxPackage -ErrorAction Stop | Where-Object { -not $_.IsFramework -and -not $_.IsResourcePackage })) {
                Add-IamAppxRow $fam $a.Name ([string]$a.Version) $a.PackageFamilyName
            }
        } catch {}
    }
    return @($fam.Values | Sort-Object Name)
}

function Add-IamAppxRow($Fam, [string]$Name, [string]$Version, [string]$Family) {
    $key = $Family.ToLowerInvariant()
    $v = $null; [void][version]::TryParse($Version, [ref]$v)
    if ($Fam.ContainsKey($key)) {
        $old = $null; [void][version]::TryParse($Fam[$key].Version, [ref]$old)
        if ($old -and $v -and $old -ge $v) { return }
    }
    $Fam[$key] = [pscustomobject]@{ Name = $Name; Version = $Version; Publisher = ''; Key = $Family; Kind = 'msix' }
}

function Test-IamRule($Rule, $Program) {
    # one table or overrides rule against one program: "name" (regex on the shown name, ARP programs),
    # "msix" (regex on the package family, app packages), "publisher" (regex, optional). Case-insensitive.
    if ($Program.Kind -eq 'msix') {
        if (-not $Rule.msix) { return $false }
        if ($Program.Key -notmatch $Rule.msix) { return $false }
    } else {
        if (-not $Rule.name) { return $false }
        if ([string]$Program.Name -notmatch $Rule.name) { return $false }
    }
    if ($Rule.publisher -and ([string]$Program.Publisher -notmatch $Rule.publisher)) { return $false }
    return $true
}

function Expand-IamId([string]$Id, [string]$Version) {
    # "Python.Python.{v2}" -> "Python.Python.3.15" (the first two parts of the installed version)
    if (-not $Id -or $Id -notmatch '\{v2\}') { return $Id }
    $p = @(([string]$Version) -split '[^0-9]+' | Where-Object { $_ -ne '' })
    if ($p.Count -lt 2) { return $null }
    return $Id.Replace('{v2}', ($p[0] + '.' + $p[1]))
}

function Invoke-IamPingetList {
    # pinget's own match of this PC's programs to packages: @{ <product code or package family, lower case> = <id> }.
    # ONLY the live Windows (pinget reads the running registry). Downloads the winget index when pinget has none.
    param([string]$Exe, [string]$AppRoot)
    $map = @{}
    if (-not $Exe -or -not (Test-Path -LiteralPath $Exe)) { return $map }
    $oldRoot = $env:PINGET_APPROOT
    try {
        if ($AppRoot) { $env:PINGET_APPROOT = $AppRoot }
        $txt = & $Exe list -o json --disable-interactivity 2>$null
        if ($LASTEXITCODE -ne 0 -or -not $txt) { return $map }
        $j = ($txt -join "`n") | ConvertFrom-Json
    } catch { return $map } finally { $env:PINGET_APPROOT = $oldRoot }
    foreach ($m in @($j.Matches)) {
        $id = [string]$m.Id
        if (-not $id -or $id -like 'ARP\*' -or $id -like 'MSIX\*') { continue }
        foreach ($pc in @($m.ProductCodes)) { if ($pc) { $map[([string]$pc).ToLowerInvariant()] = $id } }
        foreach ($pf in @($m.PackageFamilyNames)) { if ($pf) { $map[([string]$pf).ToLowerInvariant()] = $id } }
    }
    return $map
}

function Resolve-IamPrograms {
    # every program -> a row of programs.json, or a "left out" line. Returns @{ Rows; LeftOut; Unlisted }:
    # Rows in the shared format, LeftOut = @{ Name; Why }, Unlisted = app packages the table does not know (a count).
    param($Programs, $Table, $Overrides = $null, $Catalog = @(), $PingetMap = @{})
    $rows = New-Object System.Collections.Generic.List[object]
    $left = New-Object System.Collections.Generic.List[object]
    $unlisted = 0
    $seen = @{}
    $byWinget = @{}; $catIds = @{}
    foreach ($c in @($Catalog)) {
        $catIds[$c.Id.ToLowerInvariant()] = $c.Id
        if ($c.Winget -and -not $byWinget.ContainsKey($c.Winget.ToLowerInvariant())) { $byWinget[$c.Winget.ToLowerInvariant()] = $c.Id }
    }
    foreach ($p in @($Programs)) {
        if (-not $p -or -not $p.Name) { continue }
        $row = $null; $why = $null
        if ($Overrides) {
            foreach ($r in @($Overrides.leave_out)) { if ($r -and (Test-IamRule $r $p)) { $why = [string]$r.why; break } }
            if (-not $why) {
                foreach ($r in @($Overrides.by_hand)) {
                    if ($r -and (Test-IamRule $r $p)) { $row = New-IamRow $p $null $null 'none' ([string]$r.note) ([string]$r.label); break }
                }
            }
        }
        if (-not $why -and -not $row -and $Table) {
            foreach ($r in @($Table.programs)) {
                if (-not (Test-IamRule $r $p)) { continue }
                if ($r.leave) { $why = [string]$r.leave }
                else {
                    $pg = Expand-IamId ([string]$r.pinget) $p.Version
                    $m = $(if ($pg -or $r.w11ppi) { 'exact' } else { 'none' })
                    $row = New-IamRow $p $pg ([string]$r.w11ppi) $m ([string]$r.note) ([string]$r.label)
                }
                break
            }
            if (-not $why -and -not $row) {
                foreach ($r in @($Table.leave_out)) { if (Test-IamRule $r $p) { $why = [string]$r.why; break } }
                # Windows' own app packages and driver apps are many and dull: counted with the unknown ones, not listed
                if ($why -and $p.Kind -eq 'msix') { $unlisted++; continue }
            }
        }
        if (-not $why -and -not $row) {
            $k = ([string]$p.Key).ToLowerInvariant()
            if ($k -and $PingetMap.ContainsKey($k)) {
                $row = New-IamRow $p $PingetMap[$k] $null 'guess' ('pinget''s own match, not in Ianitor''s table: check the package before it installs.') ''
            } elseif ($p.Kind -eq 'msix') { $unlisted++; continue }
            else { $row = New-IamRow $p $null $null 'none' 'No package found: install it by hand.' '' }
        }
        if ($why) { $left.Add([pscustomobject]@{ Name = $p.Name; Why = $why }); continue }
        # the w11ppi catalog, when given, decides the w11ppi id: by the winget id first, else the table's id if it exists
        if (@($Catalog).Count) {
            $w = $null
            if ($row.pinget -and $byWinget.ContainsKey($row.pinget.ToLowerInvariant())) { $w = $byWinget[$row.pinget.ToLowerInvariant()] }
            elseif ($row.w11ppi -and $catIds.ContainsKey($row.w11ppi.ToLowerInvariant())) { $w = $catIds[$row.w11ppi.ToLowerInvariant()] }
            $row.w11ppi = $w
        }
        # one row per package: x64 and x86 of the same program, or its registry entry and its app package
        $dk = $(if ($row.pinget) { 'p:' + $row.pinget.ToLowerInvariant() } elseif ($row.w11ppi) { 'w:' + $row.w11ppi.ToLowerInvariant() } else { 'n:' + $row.name.ToLowerInvariant() })
        if ($seen.ContainsKey($dk)) { continue }
        $seen[$dk] = $true
        $rows.Add($row)
    }
    return [pscustomobject]@{ Rows = @($rows | Sort-Object { $_.name }); LeftOut = @($left | Sort-Object Name); Unlisted = $unlisted }
}

function New-IamRow($P, $Pinget, $W11ppi, [string]$Match, [string]$Note, [string]$Label) {
    $name = $(if ($Label) { $Label } else { [string]$P.Name })
    $nz = { param($s) if ([string]::IsNullOrWhiteSpace([string]$s)) { $null } else { [string]$s } }
    return [pscustomobject][ordered]@{
        name = $name; version = (& $nz $P.Version); publisher = (& $nz $P.Publisher)
        pinget = (& $nz $Pinget); w11ppi = (& $nz $W11ppi); match = $Match; note = $(if ($Note) { $Note } else { '' })
    }
}

function Get-IamWindowsName {
    # "Windows 11 Pro 26200": ProductName still says "Windows 10" on Windows 11, so the build number decides
    param([string]$Root = 'HKLM:\SOFTWARE')
    try {
        $cv = Get-ItemProperty -LiteralPath ($Root + '\Microsoft\Windows NT\CurrentVersion') -ErrorAction Stop
        $n = [string]$cv.ProductName; $b = [string]$cv.CurrentBuild
        if ($b -and [int]$b -ge 22000) { $n = $n -replace '^Windows 10', 'Windows 11' }
        return (($n + ' ' + $b).Trim())
    } catch { return $null }
}

function ConvertTo-IamJson {
    # the programs.json text (format ianitor-programs/1)
    param([string]$Computer, [string]$Windows, [string]$ReadFrom, $Rows, [string]$Date = (Get-Date -Format 'yyyy-MM-dd'))
    $doc = [ordered]@{
        format   = $IamFormat
        source   = [ordered]@{ computer = $Computer; windows = $Windows; read_from = $ReadFrom; date = $Date }
        programs = @($Rows)
    }
    return (ConvertTo-Json -InputObject $doc -Depth 5)
}

function Save-IamJson {
    # UTF-8 without a byte-order mark; $true when written
    param([string]$Path, [string]$Text)
    try {
        $dir = Split-Path -Parent $Path
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        [System.IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding($false)))
        return $true
    } catch { return $false }
}

function Get-IamProgramsFileName([string]$RecordName) {
    # beside the record: ERBO2-rescue-2026-12-06.txt -> ERBO2-programs-2026-12-06.json
    $b = [System.IO.Path]::GetFileNameWithoutExtension($RecordName)
    if ($b -match '-rescue-') { $b = $b -replace '-rescue-', '-programs-' } else { $b = $b + '-programs' }
    return ($b + '.json')
}

function Get-IamOnNewPc($Row) {
    # what the window says in its third column
    if ($Row.pinget -or $Row.w11ppi) { if ($Row.match -eq 'guess') { return 'will install (check)' } else { return 'will install' } }
    return 'by hand'
}
