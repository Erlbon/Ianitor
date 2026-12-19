<#
  IanitorAppTransfer.ps1 - the engine of App Transfer (Erlend 1185A, 4 Dec 2026). ASCII only (runs in IanitorPE).

  App Transfer lists the programs of a Windows (live, or a dead install's registry in IanitorPE), matches each one to
  a package, lets the technician change the ticks, and writes a hand-off for W11PPI, which installs the programs on
  the new Windows. The format is W11PPI's spec docs/app-transfer-handoff.md, "format 1" (answers 1370-1387):

    <stick>\w11ppi\app-transfer\<PC>-<yyyy-MM-dd>[-<n>]\
        <PC>-<date>.json            the list (format 1)
        <PC>-<date>.winget.json     the ticked winget ids in winget's import format (schema 2.0)
        installers\<file>           installer files picked by hand (1381C)
        Install these programs.cmd  starts W11PPI's runner (\w11ppi\runner\Install-Programs.ps1)

  Matching, in this order (the first that answers wins):
    1. the overrides file of one PC (-Overrides: "leave_out" and "by_hand", the owner's own choices);
    2. Ianitor's table, ianitor-apps.json beside this script (works offline, in IanitorPE): "programs" first,
       then "leave_out" (drivers, runtimes, redistributables, SDK add-ons, parts of other programs);
    3. pinget's own match ("pinget list"), only when pinget was asked: match "likely", starts unticked;
    4. nothing: the program goes to "not_matched" (W11PPI searches for it online, else "install by hand").
  A program the table knows becomes a package: its pinget (winget) id as manager "winget" whenever it has one (W11PPI
  installs with pinget; the id ticks W11PPI's catalogue box through the entry's sources), else the catalogue's own
  Chocolatey id. Sure matches start ticked, likely ones unticked (1375A).
  App packages (MSIX) are listed only when the table knows a winget package for them; the others are counted.
  Nothing here downloads anything. Invoke-IatPingetList runs pinget, which downloads the winget index when it has
  none; the caller says so before it asks.
#>

$PSDefaultParameterValues['ConvertFrom-Json:DateKind'] = 'String'   # PowerShell 7 turns ISO times in JSON into DateTime; keep them as text, as 5.1 does (5.1 ignores this)
$IatFormat = 1
$IatWhyWords = @('runtime', 'driver', 'maker', 'update', 'other')

function Get-IatTable {
    # the shipped table (ianitor-apps.json beside this script), or $null when it is missing or broken
    param([string]$Path = (Join-Path $PSScriptRoot 'ianitor-apps.json'))
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    try { return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return $null }
}

function Get-IatOverrides {
    # one PC's own choices: { "leave_out": [ { "name": regex, "why": text } ], "by_hand": [ { "name": regex, "note": text } ] }
    param([string]$Path)
    if (-not $Path) { return $null }
    if (-not (Test-Path -LiteralPath $Path)) { throw ('The overrides file is not there: ' + $Path) }
    return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json)
}

function Get-IatCatalog {
    # W11PPI's catalogue (Deploy\Packs\*.json, files starting with _ skipped): a list of
    # @{ Id; Manager; Winget; Name; Sources }. Winget = the winget id it installs (sources.pinget, sources.winget, or the
    # id itself for manager "winget"). Entries switched off ("enabled": false) still count: W11PPI ticks them on request.
    param([string]$PacksDir)
    $out = @()
    if (-not $PacksDir -or -not (Test-Path -LiteralPath $PacksDir)) { return $out }
    foreach ($f in @(Get-ChildItem -LiteralPath $PacksDir -Filter '*.json' | Where-Object { $_.Name -notlike '_*' } | Sort-Object Name)) {
        try { $c = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { continue }
        foreach ($p in @($c.packages)) {
            if (-not $p -or -not $p.id) { continue }
            $wg = $null
            if ($p.sources -and $p.sources.pinget) { $wg = [string]$p.sources.pinget }
            elseif ($p.sources -and $p.sources.winget) { $wg = [string]$p.sources.winget }
            elseif (@('winget', 'pinget') -contains [string]$p.manager) { $wg = [string]$p.id }   # the same ids (pinget switch, 6 Dec)
            $out += [pscustomobject]@{ Id = [string]$p.id; Manager = [string]$p.manager; Winget = $wg; Name = [string]$p.name; Sources = $p.sources
                                       Enabled = (-not ($p.PSObject.Properties['enabled'] -and $p.enabled -eq $false)) }
        }
    }
    return $out
}

function Get-IatInstalledPrograms {
    # the Uninstall registry keys under $Root ('HKLM:\SOFTWARE' live, HKCU:\Software for this user, or a mounted hive).
    # $User: null for the machine's list, else the profile whose own list it is (1374A). Key = the key's name (often
    # the MSI product code), which pinget's own match uses.
    param([string]$Root = 'HKLM:\SOFTWARE', [string]$User = $null)
    $list = @()
    foreach ($p in @(($Root + '\Microsoft\Windows\CurrentVersion\Uninstall'), ($Root + '\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'))) {
        if (-not (Test-Path -LiteralPath $p)) { continue }
        foreach ($k in @(Get-ChildItem -LiteralPath $p -ErrorAction SilentlyContinue)) {
            $v = $null
            try { $v = Get-ItemProperty -LiteralPath $k.PSPath -ErrorAction Stop } catch { continue }
            if (-not $v.DisplayName) { continue }
            if ($v.SystemComponent -eq 1) { continue }
            if ($v.ParentKeyName) { continue }          # updates nested under a parent program
            $list += [pscustomobject]@{ Name = [string]$v.DisplayName; Version = [string]$v.DisplayVersion; Publisher = [string]$v.Publisher
                                        Key = $k.PSChildName; Kind = 'arp'; User = $(if ($User) { $User } else { $null }) }
        }
    }
    return @($list | Sort-Object Name)
}

function Get-IatAppxPrograms {
    # app packages (MSIX / Store) of every user, from SOFTWARE\...\Appx\AppxAllUserStore\<user SID>\<full name>:
    # works on a mounted offline hive too. -Live adds Get-AppxPackage (this user's), which also sees sideloaded apps
    # the store key leaves out. One row per package family, the newest version.
    param([string]$Root = 'HKLM:\SOFTWARE', [switch]$Live)
    $fam = @{}
    $store = $Root + '\Microsoft\Windows\CurrentVersion\Appx\AppxAllUserStore'
    if (Test-Path -LiteralPath $store) {
        foreach ($u in @(Get-ChildItem -LiteralPath $store -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -like 'S-1-5-21-*' })) {
            foreach ($k in @(Get-ChildItem -LiteralPath $u.PSPath -ErrorAction SilentlyContinue)) {
                $parts = $k.PSChildName -split '_'
                if ($parts.Count -lt 5) { continue }
                Add-IatAppxRow $fam $parts[0] $parts[1] ($parts[0] + '_' + $parts[-1])
            }
        }
    }
    if ($Live -and (Get-Command Get-AppxPackage -ErrorAction SilentlyContinue)) {
        try {
            foreach ($a in @(Get-AppxPackage -ErrorAction Stop | Where-Object { -not $_.IsFramework -and -not $_.IsResourcePackage })) {
                Add-IatAppxRow $fam $a.Name ([string]$a.Version) $a.PackageFamilyName
            }
        } catch {}
    }
    return @($fam.Values | Sort-Object Name)
}

function Add-IatAppxRow($Fam, [string]$Name, [string]$Version, [string]$Family) {
    $key = $Family.ToLowerInvariant()
    $v = $null; [void][version]::TryParse($Version, [ref]$v)
    if ($Fam.ContainsKey($key)) {
        $old = $null; [void][version]::TryParse($Fam[$key].Version, [ref]$old)
        if ($old -and $v -and $old -ge $v) { return }
    }
    $Fam[$key] = [pscustomobject]@{ Name = $Name; Version = $Version; Publisher = ''; Key = $Family; Kind = 'msix'; User = $null }
}

function Test-IatRule($Rule, $Program) {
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

function Expand-IatId([string]$Id, [string]$Version) {
    # "Python.Python.{v2}" -> "Python.Python.3.15" (the first two parts of the installed version)
    if (-not $Id -or $Id -notmatch '\{v2\}') { return $Id }
    $p = @(([string]$Version) -split '[^0-9]+' | Where-Object { $_ -ne '' })
    if ($p.Count -lt 2) { return $null }
    return $Id.Replace('{v2}', ($p[0] + '.' + $p[1]))
}

function Get-IatWhyWord([string]$Why) {
    # the spec's word for a program left out (not_moved.why): runtime, driver, maker, update; "other" for the rest
    # (parts of Windows or of another program, SDK add-ons, the owner's own choices); the full text goes in "detail"
    $w = ([string]$Why).Trim().ToLowerInvariant()
    foreach ($k in @('runtime', 'driver', 'update', 'maker')) { if ($w.StartsWith($k)) { return $k } }
    return 'other'
}

function Invoke-IatPingetList {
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

function Resolve-IatPrograms {
    # every program -> a row (a package, or "not matched"), or a "left out" line. Returns @{ Rows; LeftOut; Unlisted }.
    # A row: name, was, publisher, user, pinget, w11ppi, manager, id, sources, match (sure | likely | none), ticked,
    # note; manager/id are $null for "none". LeftOut: @{ Name; Why; Word }. Unlisted: app packages the table does not
    # know (a count). -Catalog: W11PPI's catalogue (Get-IatCatalog); without it the table's W11PPI id is taken as the
    # catalogue's Chocolatey id (as it is in every catalogue entry the table names, 6 Dec 2026).
    param($Programs, $Table, $Overrides = $null, $Catalog = @(), $PingetMap = @{}, $Org = $null)
    $rows = New-Object System.Collections.Generic.List[object]
    $left = New-Object System.Collections.Generic.List[object]
    $orgs = New-Object System.Collections.Generic.List[object]
    $unlisted = 0
    $seen = @{}
    $byWinget = @{}; $byId = @{}
    foreach ($c in @($Catalog)) {
        if (-not $c) { continue }
        if (-not $byId.ContainsKey($c.Id.ToLowerInvariant())) { $byId[$c.Id.ToLowerInvariant()] = $c }
        if ($c.Winget -and -not $byWinget.ContainsKey($c.Winget.ToLowerInvariant())) { $byWinget[$c.Winget.ToLowerInvariant()] = $c }
    }
    foreach ($p in @($Programs)) {
        if (-not $p -or -not $p.Name) { continue }
        # 1383A, 1857A: a program the organisation put there (Get-IatOrgRecords) is listed as theirs, never ticked
        if ($Org) {
            $how = $null
            $code = ConvertTo-IatCode ([string]$p.Key)
            if ($code -and $Org.Codes.ContainsKey($code)) { $how = $Org.Codes[$code] }
            elseif ($Org.Names.ContainsKey(([string]$p.Name).Trim().ToLowerInvariant())) { $how = $Org.Names[([string]$p.Name).Trim().ToLowerInvariant()] }
            if ($how) {
                $nz = { param($s) if ([string]::IsNullOrWhiteSpace([string]$s)) { $null } else { [string]$s } }
                $orgs.Add([pscustomobject][ordered]@{ name = [string]$p.Name; publisher = (& $nz $p.Publisher); was = (& $nz $p.Version); by = $how })
                continue
            }
        }
        $row = $null; $why = $null
        if ($Overrides) {
            foreach ($r in @($Overrides.leave_out)) { if ($r -and (Test-IatRule $r $p)) { $why = [string]$r.why; break } }
            if (-not $why) {
                foreach ($r in @($Overrides.by_hand)) {
                    if ($r -and (Test-IatRule $r $p)) { $row = New-IatRow $p $null $null 'none' ([string]$r.note) ([string]$r.label); break }
                }
            }
        }
        if (-not $why -and -not $row -and $Table) {
            foreach ($r in @($Table.programs)) {
                if (-not (Test-IatRule $r $p)) { continue }
                if ($r.leave) { $why = [string]$r.leave }
                else {
                    $pg = Expand-IatId ([string]$r.pinget) $p.Version
                    $m = $(if ($pg -or $r.w11ppi) { 'sure' } else { 'none' })
                    $row = New-IatRow $p $pg ([string]$r.w11ppi) $m ([string]$r.note) ([string]$r.label)
                }
                break
            }
            if (-not $why -and -not $row) {
                foreach ($r in @($Table.leave_out)) { if (Test-IatRule $r $p) { $why = [string]$r.why; break } }
                # Windows' own app packages and driver apps are many and dull: counted with the unknown ones, not listed
                if ($why -and $p.Kind -eq 'msix') { $unlisted++; continue }
            }
        }
        if (-not $why -and -not $row) {
            $k = ([string]$p.Key).ToLowerInvariant()
            if ($k -and $PingetMap.ContainsKey($k)) {
                $row = New-IatRow $p $PingetMap[$k] $null 'likely' 'pinget''s own match, not in Ianitor''s table: check the package before you tick it.' ''
            } elseif ($p.Kind -eq 'msix') { $unlisted++; continue }
            else { $row = New-IatRow $p $null $null 'none' '' '' }
        }
        if ($why) { $left.Add([pscustomobject]@{ Name = [string]$p.Name; Why = $why; Word = (Get-IatWhyWord $why) }); continue }
        # W11PPI's catalogue entry, found by the winget id first, then by the table's W11PPI id
        $cat = $null
        if (@($Catalog).Count) {
            if ($row.pinget -and $byWinget.ContainsKey($row.pinget.ToLowerInvariant())) { $cat = $byWinget[$row.pinget.ToLowerInvariant()] }
            elseif ($row.w11ppi -and $byId.ContainsKey($row.w11ppi.ToLowerInvariant())) { $cat = $byId[$row.w11ppi.ToLowerInvariant()] }
            # 1855A (Erlend 6 Dec 2026): a catalogue entry with ANOTHER winget id (Python.Python.3.12 when the PC has
            # 3.15) is not this program: the line the PC has is written as a program of its own, the box stays as it is
            if ($cat -and $row.pinget -and $cat.Winget -and $cat.Winget -ne $row.pinget) { $cat = $null }
            $row.w11ppi = $(if ($cat) { $cat.Id } else { $null })
        }
        # Erlend 6 Dec 2026: W11PPI installs with pinget. The spec's manager "winget" means pinget first (1387A), and
        # W11PPI ticks a catalogue box when the id is one of the entry's sources, so a program with a pinget id is
        # written as winget + that id (it matches a Chocolatey catalogue through sources.winget and a pinget catalogue,
        # where winget is read as pinget). Without a pinget id the catalogue's own Chocolatey id is written.
        $src = [ordered]@{}
        if ($cat -and $cat.Sources) { foreach ($sp in $cat.Sources.PSObject.Properties) { if ($sp.Value) { $src[$sp.Name] = [string]$sp.Value } } }
        if ($cat -and $cat.Manager -eq 'choco' -and -not $src.Contains('choco')) { $src['choco'] = $cat.Id }
        if (-not $cat -and $row.w11ppi -and $row.pinget) { $src['choco'] = $row.w11ppi }
        # a catalogue entry with no winget id at all (Everything, Speccy) is written with its own id (1372B), so its
        # box is ticked; the pinget id goes into sources
        $catOwn = ($cat -and @('choco', 'winget', 'scoop') -contains $cat.Manager -and -not ($row.pinget -and $cat.Winget -and $cat.Winget -eq $row.pinget))
        if ($catOwn) {
            $row.manager = $cat.Manager; $row.id = $cat.Id
            if ($src.Contains($cat.Manager)) { $src.Remove($cat.Manager) }
            if ($row.pinget -and $cat.Manager -ne 'winget' -and -not $src.Contains('winget')) { $src['winget'] = $row.pinget }
            $row.sources = $src
        } elseif ($row.pinget) {
            $row.manager = 'winget'; $row.id = $row.pinget
            foreach ($k in @('winget', 'pinget')) { if ($src.Contains($k)) { $src.Remove($k) } }
            $row.sources = $src
        } elseif ($row.w11ppi -and -not $cat -and -not @($Catalog).Count) {
            $row.manager = 'choco'; $row.id = $row.w11ppi; $row.sources = $src
        } else {
            $row.match = 'none'
        }
        $row.ticked = ($row.match -eq 'sure')
        # a catalogue entry W11PPI has switched off (WhatsApp on 6 Dec 2026: no package it can install) starts unticked
        if ($cat -and -not $cat.Enabled -and $row.manager) {
            $row.ticked = $false
            $row.off = $true   # 2444: "Tick all sure" leaves it alone
            $row.note = (($row.note + ' W11PPI has it switched off in its catalogue (no package it can install now): ticked only if you tick it.').Trim())
        }
        # one row per package: x64 and x86 of the same program, its registry entry and its app package, or the same
        # program for two users (the machine's list is read first)
        $dk = $(if ($row.id) { 'p:' + $row.manager + ':' + $row.id.ToLowerInvariant() } else { 'n:' + $row.name.ToLowerInvariant() + ':' + [string]$row.user })
        if ($seen.ContainsKey($dk)) { continue }
        $seen[$dk] = $true
        $rows.Add($row)
    }
    return [pscustomobject]@{ Rows = @($rows | Sort-Object { $_.name }); LeftOut = @($left | Sort-Object Name); Unlisted = $unlisted
                              Organisation = @($orgs | Sort-Object name) }
}

function New-IatRow($P, $Pinget, $W11ppi, [string]$Match, [string]$Note, [string]$Label) {
    $nz = { param($s) if ([string]::IsNullOrWhiteSpace([string]$s)) { $null } else { [string]$s } }
    return [pscustomobject]@{
        name = $(if ($Label) { $Label } else { [string]$P.Name }); found = [string]$P.Name
        was = (& $nz $P.Version); publisher = (& $nz $P.Publisher); user = (& $nz $P.User)
        pinget = (& $nz $Pinget); w11ppi = (& $nz $W11ppi); manager = $null; id = $null; sources = $null
        match = $Match; ticked = $false; note = $(if ($Note) { $Note } else { '' })
        file = $null; args = ''; interactive = $false; off = $false
    }
}

function Set-IatPicked {
    # an installer file picked by hand for a row (1381C): it becomes a "local" package, match "picked", ticked.
    # $SilentArgs: its silent switches; none = interactive (run last, "needs you").
    # $Rows: the other rows of the list (2442): two picked files with the same name (setup.exe from two folders) must
    # not land on one name in the hand-off's installers folder, so the later one becomes installers\2-setup.exe.
    param($Row, [string]$File, [string]$SilentArgs = '', $Rows = @())
    $Row.file = $File
    $Row.args = ([string]$SilentArgs).Trim()
    $Row.interactive = (-not $Row.args)
    $leaf = [System.IO.Path]::GetFileName($File)
    $taken = @{}
    foreach ($o in @($Rows)) { if ($o -and -not [object]::ReferenceEquals($o, $Row) -and $o.manager -eq 'local' -and $o.id) { $taken[([string]$o.id).ToLowerInvariant()] = $true } }
    $id = 'installers\' + $leaf; $n = 1
    while ($taken.ContainsKey($id.ToLowerInvariant())) { $n++; $id = 'installers\' + $n + '-' + $leaf }
    $Row.manager = 'local'; $Row.id = $id
    $Row.sources = [ordered]@{}
    $Row.match = 'picked'; $Row.ticked = $true
}

function Get-IatWindowsName {
    # "Windows 11 Pro 26200": ProductName still says "Windows 10" on Windows 11, so the build number decides
    param([string]$Root = 'HKLM:\SOFTWARE')
    try {
        $cv = Get-ItemProperty -LiteralPath ($Root + '\Microsoft\Windows NT\CurrentVersion') -ErrorAction Stop
        $n = [string]$cv.ProductName; $b = [string]$cv.CurrentBuild
        if ($b -and [int]$b -ge 22000) { $n = $n -replace '^Windows 10', 'Windows 11' }
        $dv = [string]$cv.DisplayVersion
        return ((($n + ' ' + $dv).Trim() + ' (build ' + $b + ')').Trim())
    } catch { return $null }
}

function Get-IatManagedBy {
    # the organisation that manages the PC (1383A), or $null: a device-management enrolment (Intune and other MDM;
    # SOFTWARE\Microsoft\Enrollments, readable offline too) or, live only, the domain the PC is joined to.
    param([string]$Root = 'HKLM:\SOFTWARE', [switch]$Live)
    $en = $Root + '\Microsoft\Enrollments'
    if (Test-Path -LiteralPath $en) {
        foreach ($k in @(Get-ChildItem -LiteralPath $en -ErrorAction SilentlyContinue)) {
            try { $v = Get-ItemProperty -LiteralPath $k.PSPath -ErrorAction Stop } catch { continue }
            $prov = [string]$v.ProviderID; $upn = [string]$v.UPN; $disc = [string]$v.DiscoveryServiceFullURL
            if (-not $prov -or ($v.EnrollmentState -and [int]$v.EnrollmentState -ne 1)) { continue }
            # Windows' own enrolments ("Deploy Authority", "Cloud Authority", "Local Authority" on every PC, erbo2 6 Dec
            # 2026) carry no user and no server: a real one has a UPN or a discovery URL
            if (-not $upn -and -not $disc) { continue }
            $org = $(if ($upn -match '@(.+)$') { $Matches[1] } elseif ($disc -match '^https?://([^/]+)') { $Matches[1] } else { $prov })
            if ($prov -eq 'MS DM Server') { return ('Intune: ' + $org) }
            return ($prov + ': ' + $org)
        }
    }
    if ($Live) {
        try { $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop; if ($cs.PartOfDomain) { return ('domain ' + $cs.Domain) } } catch { }
    }
    return $null
}

function ConvertTo-IatCode([string]$Code) {
    # an installer (product) code made comparable: no braces, lower case
    return ([string]$Code).Trim().Trim('{', '}').ToLowerInvariant()
}

function Get-IatOrgRecords {
    # 1857A (Erlend 6 Dec 2026): what the organisation put on the PC, from records Windows keeps (readable offline too):
    #   Group Policy's managed installs: SOFTWARE\Microsoft\Windows\CurrentVersion\Group Policy\AppMgmt\<id>
    #     ("Deployment Name", "Product ID" = the MSI product code);
    #   Intune's MSI installs: SOFTWARE\Microsoft\EnterpriseDesktopAppManagement\<user SID>\MSI\<product code>.
    # Intune's own Win32 installs (IntuneManagementExtension\Win32Apps) keep no names: they are counted only.
    # Returns @{ Codes = @{ <code> = <how> }; Names = @{ <deployment name, lower> = <how> }; Win32 = <count> }.
    # NOT YET TRIED ON A REAL MANAGED PC (Erlend offers two, 6 Dec 2026).
    param([string]$Root = 'HKLM:\SOFTWARE')
    $res = [pscustomobject]@{ Codes = @{}; Names = @{}; Win32 = 0 }
    $gp = $Root + '\Microsoft\Windows\CurrentVersion\Group Policy\AppMgmt'
    if (Test-Path -LiteralPath $gp) {
        foreach ($k in @(Get-ChildItem -LiteralPath $gp -ErrorAction SilentlyContinue)) {
            try { $v = Get-ItemProperty -LiteralPath $k.PSPath -ErrorAction Stop } catch { continue }
            $pid0 = [string]$v.'Product ID'; $dn = [string]$v.'Deployment Name'
            if ($pid0) { $res.Codes[(ConvertTo-IatCode $pid0)] = 'Group Policy' }
            if ($dn) { $res.Names[$dn.Trim().ToLowerInvariant()] = 'Group Policy' }
        }
    }
    $ed = $Root + '\Microsoft\EnterpriseDesktopAppManagement'
    if (Test-Path -LiteralPath $ed) {
        foreach ($u in @(Get-ChildItem -LiteralPath $ed -ErrorAction SilentlyContinue)) {
            $msi = Join-Path $u.PSPath 'MSI'
            if (-not (Test-Path -LiteralPath $msi)) { continue }
            foreach ($k in @(Get-ChildItem -LiteralPath $msi -ErrorAction SilentlyContinue)) { $res.Codes[(ConvertTo-IatCode $k.PSChildName)] = 'Intune' }
        }
    }
    $w32 = $Root + '\Microsoft\IntuneManagementExtension\Win32Apps'
    if (Test-Path -LiteralPath $w32) {
        foreach ($u in @(Get-ChildItem -LiteralPath $w32 -ErrorAction SilentlyContinue)) {
            $res.Win32 += @(Get-ChildItem -LiteralPath $u.PSPath -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^[0-9a-f]{8}-' }).Count
        }
    }
    return $res
}

function Get-IatPcName([string]$Name) {
    # <PC> in the folder and file names: characters outside [A-Za-z0-9_-] become _
    $n = ([string]$Name) -replace '[^A-Za-z0-9_-]', '_'
    if (-not $n) { $n = 'PC' }
    return $n
}

function Get-IatHandoffFolder {
    # the hand-off folder for a PC on a day: <Root>\w11ppi\app-transfer\<PC>-<date>, with -2, -3 ... when it exists
    # already (a second read of the same PC on the same day). Returns @{ Folder; Base } (Base = <PC>-<date>, the file names).
    param([string]$Root, [string]$Pc, [datetime]$When = (Get-Date))
    $base = (Get-IatPcName $Pc) + '-' + $When.ToString('yyyy-MM-dd')
    $dir = Join-Path $Root 'w11ppi\app-transfer'
    $f = Join-Path $dir $base
    $n = 2
    while (Test-Path -LiteralPath $f) { $f = Join-Path $dir ($base + '-' + $n); $n++ }
    return [pscustomobject]@{ Folder = $f; Base = $base }
}

function Get-IatWrittenBy {
    # "IanitorPE App Transfer <build>": the release in ianitor-version.txt beside this script, else "development build"
    $v = 'development build'
    $f = Join-Path $PSScriptRoot 'ianitor-version.txt'
    if (Test-Path -LiteralPath $f) { try { $t = ([IO.File]::ReadAllText($f)).Trim(); if ($t) { $v = $t } } catch { } }
    return ('IanitorPE App Transfer ' + $v)
}

function ConvertTo-IatHandoff {
    # the list (format 1) as an ordered object, from the rows as the technician left them
    param([string]$FromPc, [string]$Windows, $ManagedBy = $null, $Rows, $LeftOut = @(), [datetime]$When = (Get-Date), [string]$WrittenBy = (Get-IatWrittenBy),
          $Organisation = @())
    $pk = @(); $nm = @()
    foreach ($r in @($Rows)) {
        if (-not $r) { continue }
        if ($r.manager) {
            $o = [ordered]@{ manager = $r.manager; id = $r.id; name = $r.name; was = $r.was; user = $r.user; match = $r.match; ticked = [bool]$r.ticked }
            if ($r.manager -eq 'local') { $o['args'] = [string]$r.args; $o['interactive'] = [bool]$r.interactive }
            else { $o['sources'] = $(if ($r.sources) { $r.sources } else { [ordered]@{} }) }
            if ($r.note) { $o['note'] = $r.note }
            $pk += [pscustomobject]$o
        } else {
            $o = [ordered]@{ name = $r.name; publisher = $r.publisher; was = $r.was; user = $r.user }
            if ($r.note) { $o['note'] = $r.note }
            $nm += [pscustomobject]$o
        }
    }
    $nmv = @($LeftOut | Where-Object { $_ } | ForEach-Object { [pscustomobject][ordered]@{ name = $_.Name; why = $_.Word; detail = $_.Why } })
    # 1857A: the organisation's programs (Resolve-IatPrograms -Org), the three fields of the format
    $org = @($Organisation | Where-Object { $_ } | ForEach-Object { [pscustomobject][ordered]@{ name = $_.name; publisher = $_.publisher; was = $_.was } })
    return [pscustomobject][ordered]@{
        format = $IatFormat; from_pc = $FromPc; read_on = $When.ToString('s'); windows = $Windows
        managed_by = $(if ($ManagedBy) { [string]$ManagedBy } else { $null }); written_by = $WrittenBy
        packages = $pk; organisation = $org; not_matched = $nm; not_moved = $nmv; used_on = @()
    }
}

function ConvertTo-IatJsonText($Object) {
    # JSON text; empty lists stay lists (ConvertTo-Json would write a one-item list as the item itself)
    return (ConvertTo-Json -InputObject $Object -Depth 10)
}

function ConvertTo-IatWingetImport {
    # the ticked winget packages (and the winget id of ticked choco packages) in winget's import format, schema 2.0
    # (spec section 4); no Version, so the newest is installed
    param($Rows, [datetime]$When = (Get-Date))
    $ids = New-Object System.Collections.Generic.List[string]
    foreach ($r in @($Rows | Where-Object { $_ -and $_.ticked })) {
        $id = $null
        if ($r.manager -eq 'winget') { $id = $r.id }
        elseif ($r.manager -eq 'choco' -and $r.sources -and $r.sources['winget']) { $id = [string]$r.sources['winget'] }
        if ($id -and -not $ids.Contains($id)) { $ids.Add($id) }
    }
    $pk = @($ids | ForEach-Object { [pscustomobject]@{ PackageIdentifier = $_ } })
    return [pscustomobject][ordered]@{
        '$schema' = 'https://aka.ms/winget-packages.schema.2.0.json'
        CreationDate = $When.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fff') + '-00:00'
        Sources = @([pscustomobject][ordered]@{
            SourceDetails = [pscustomobject][ordered]@{ Name = 'winget'; Identifier = 'Microsoft.Winget.Source_8wekyb3d8bbwe'
                                                        Argument = 'https://cdn.winget.microsoft.com/cache'; Type = 'Microsoft.PreIndexed.Package' }
            Packages = $pk })
    }
}

function Get-IatRunnerCmdText {
    # "Install these programs.cmd", exactly as the spec (section 5) and W11PPI's Get-RunnerCmdText write it: ASCII, CRLF
    $l = @(
        '@echo off',
        'rem W11PPI runner: installs the programs App Transfer listed in this folder. Written by App Transfer.',
        'set "RUNNER=%~dp0..\..\runner\Install-Programs.ps1"',
        'if not exist "%RUNNER%" (',
        '  echo The W11PPI runner is not on this stick: \w11ppi\runner\Install-Programs.ps1 is missing.',
        '  pause',
        '  exit /b 1',
        ')',
        'powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%RUNNER%" -Handoff "%~dp0."',
        'if errorlevel 1 pause'
    )
    return (($l -join "`r`n") + "`r`n")
}

function Save-IatHandoff {
    # writes one hand-off folder: the list, the winget import file, the picked installers and the .cmd.
    # $Folder from Get-IatHandoffFolder (made here). Returns @{ Ok; Folder; List; Winget; Cmd; Copied; Problem }.
    param([string]$Folder, [string]$Base, $Handoff, $Rows, [datetime]$When = (Get-Date))
    $res = [pscustomobject]@{ Ok = $false; Folder = $Folder; List = (Join-Path $Folder ($Base + '.json')); Winget = (Join-Path $Folder ($Base + '.winget.json'))
                              Cmd = (Join-Path $Folder 'Install these programs.cmd'); Copied = @(); Problem = '' }
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    try {
        New-Item -ItemType Directory -Path $Folder -Force | Out-Null
        foreach ($r in @($Rows | Where-Object { $_ -and $_.manager -eq 'local' -and $_.file })) {
            $to = Join-Path $Folder $r.id
            New-Item -ItemType Directory -Path (Split-Path -Parent $to) -Force | Out-Null
            Copy-Item -LiteralPath $r.file -Destination $to -Force
            $res.Copied += $to
        }
        [System.IO.File]::WriteAllText($res.List, (ConvertTo-IatJsonText $Handoff), $utf8)
        [System.IO.File]::WriteAllText($res.Winget, (ConvertTo-IatJsonText (ConvertTo-IatWingetImport -Rows $Rows -When $When)), $utf8)
        [System.IO.File]::WriteAllText($res.Cmd, (Get-IatRunnerCmdText), [System.Text.Encoding]::ASCII)
        $res.Ok = $true
    } catch { $res.Problem = $_.Exception.Message }
    return $res
}

function Get-IatOnNewPc($Row) {
    # what the window says in its last column
    switch ($Row.match) {
        'sure'   { if ($Row.ticked) { return 'installs' } else { return 'not ticked' } }
        'likely' { return 'check it' }
        'picked' { if ($Row.interactive) { return 'your file (needs you)' } else { return 'your file' } }
        default  { return 'by hand' }
    }
}

function Get-IatPackageText($Row) {
    # the Package column: "choco googlechrome", "winget Zoom.Zoom", "installers\Setup.exe", or "none found"
    if (-not $Row.manager) { return 'none found' }
    if ($Row.manager -eq 'local') { return $Row.id }
    return ($Row.manager + ' ' + $Row.id)
}
