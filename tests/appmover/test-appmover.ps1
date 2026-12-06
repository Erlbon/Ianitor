# test-appmover.ps1 - the app mover in Licence mover (Erlend 24C, 6 Dec 2026).
# No window on the screen, no network, no pinget: the engine (owntools\IanitorAppMover.ps1) and the shipped table
# (owntools\ianitor-apps.json) are run on made-up program lists; registry reading uses a scratch key under
# HKCU:\Software that the test makes and removes.
#   1. the table: every rule has a name or msix pattern that is a valid regex; ids are plain; the file is ASCII
#   2. matching: table first, then its leave-out rules, then pinget's guess, then "none"; overrides first of all;
#      {v2} ids; one row per package; app packages listed only when the table knows them
#   3. the w11ppi catalog decides w11ppi ids when given
#   4. programs.json: the shared format (ianitor-programs/1), its keys in order, nulls kept, the file name beside the record
#   5. registry reading: Uninstall keys keep their key name (Key, Kind) and the app-package store gives one row per family
#   6. the window draws with its programs list (-RenderPng, off screen)
# Exit code = number of failures. ASCII only.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repo 'tests\common\TestFunctions.ps1')
$script:fails = 0
function Check([bool]$Ok, [string]$Name, [string]$Got = '') { if ($Ok) { Write-Host ('OK   ' + $Name) } else { Write-Host ('FAIL ' + $Name + '  ' + $Got); $script:fails++ } }

$own = Join-Path $repo 'owntools'
. (Join-Path $own 'IanitorAppMover.ps1')
$tablePath = Join-Path $own 'ianitor-apps.json'
$table = Get-IamTable -Path $tablePath

# ---- 1. the table
Check ($null -ne $table) 'the table loads'
$bytes = [System.IO.File]::ReadAllBytes($tablePath)
Check (-not @($bytes | Where-Object { $_ -gt 127 }).Count) 'the table is ASCII'
$bad = @()
foreach ($r in @($table.programs) + @($table.leave_out)) {
    if (-not $r.name -and -not $r.msix) { $bad += 'no pattern'; continue }
    foreach ($pat in @($r.name, $r.msix, $r.publisher)) { if ($pat) { try { [void]([regex]::new($pat)) } catch { $bad += $pat } } }
    if ($r.pinget -and ($r.pinget -notmatch '^[A-Za-z0-9][A-Za-z0-9.+\-{}]*$')) { $bad += $r.pinget }
}
Check (-not $bad.Count) 'every rule has a valid pattern and a plain id' ($bad -join ', ')

# ---- 2. matching
function P([string]$Name, [string]$Ver = '1.0', [string]$Pub = '', [string]$Key = '') {
    if (-not $Key) { $Key = $Name }
    return [pscustomobject]@{ Name = $Name; Version = $Ver; Publisher = $Pub; Key = $Key; Kind = 'arp' }
}
function M([string]$Name, [string]$Family, [string]$Ver = '1.0.0.0') { return [pscustomobject]@{ Name = $Name; Version = $Ver; Publisher = ''; Key = $Family; Kind = 'msix' } }
$progs = @(
    (P 'Google Chrome' '158.0.8127.108' 'Google LLC' 'Google Chrome'),
    (P 'Python Launcher' '3.15.2150.0' 'Python Software Foundation' '{074ABF02-D68A-4C41-B1F8-D62F04502864}'),
    (P 'Microsoft .NET SDK 10.0.404 (x64)' '10.4.426.53019' 'Microsoft Corporation'),
    (P 'Microsoft .NET Runtime - 10.0.14 (x64)' '10.0.14' 'Microsoft Corporation'),
    (P 'Microsoft Visual C++ v14 Redistributable (x64) - 14.51.36247' '14.51' 'Microsoft Corporation'),
    (P 'AMD Software' '26.11.2' 'Advanced Micro Devices, Inc.'),
    (P 'Microsoft Edge' '158.0' 'Microsoft Corporation'),
    (P 'Mp3tag v3.36.1' '3.36.1' 'Florian Heidenreich' 'Mp3tag'),
    (P 'Some Unknown Tool' '2.0' 'Nobody' '{11111111-2222-3333-4444-555555555555}'),
    (P 'Another Unknown' '1.0' 'Nobody' 'another_is1'),
    (P 'Opera Stable 141.0.6089.33' '141.0' 'Opera Software'),
    (P 'Opera Stable 142.0.1' '142.0' 'Opera Software'),
    (P 'Greenshot 1.3.328' '1.3.328' 'Greenshot'),
    (P 'WordCraft' '0.16.0' 'Learning Machines LLC'),
    (M 'Claude' 'Claude_pzs8sxrjxfjjc'),
    (M 'Microsoft.WindowsTerminal' 'Microsoft.WindowsTerminal_8wekyb3d8bbwe'),
    (M 'Microsoft.SecHealthUI' 'Microsoft.SecHealthUI_8wekyb3d8bbwe'),
    (M 'Some.StoreGame' 'Some.StoreGame_abc123'),
    (M 'Microsoft.MicrosoftEdge.Stable' 'Microsoft.MicrosoftEdge.Stable_8wekyb3d8bbwe')
)
$r = Resolve-IamPrograms -Programs $progs -Table $table
function Row([string]$Name) { return @($r.Rows | Where-Object { $_.name -eq $Name })[0] }
function Left([string]$Name) { return @($r.LeftOut | Where-Object { $_.Name -eq $Name })[0] }
$c = Row 'Google Chrome'
Check ($c.pinget -eq 'Google.Chrome' -and $c.w11ppi -eq 'googlechrome' -and $c.match -eq 'exact') 'Chrome: Google.Chrome (not pinget''s own Google.Chrome.Dev.EXE), exact' ($c | Out-String)
$py = Row 'Python'
Check ($py.pinget -eq 'Python.Python.3.15' -and $py.version -eq '3.15.2150.0') 'Python Launcher 3.15.x -> Python.Python.3.15 ({v2})' ($py | Out-String)
Check ((Row '.NET 10 SDK').pinget -eq 'Microsoft.DotNet.SDK.10') 'the .NET SDK is kept (the table is read before the runtime rule)'
Check ((Left 'Microsoft .NET Runtime - 10.0.14 (x64)').Why -eq 'runtime (.NET)') '.NET runtime left out'
Check ([bool](Left 'Microsoft Visual C++ v14 Redistributable (x64) - 14.51.36247')) 'VC++ redistributable left out'
Check ((Left 'AMD Software').Why -like 'driver*') 'AMD driver left out (by publisher)'
Check ((Left 'Microsoft Edge').Why -eq 'part of Windows') 'Edge left out'
Check ((Row 'Mp3tag').pinget -eq 'FlorianHeidenreich.Mp3tag' -and (Row 'Mp3tag').w11ppi -eq 'mp3tag') 'Mp3tag with its label, pinget and w11ppi ids'
$u = Row 'Some Unknown Tool'
Check ($u.match -eq 'none' -and $null -eq $u.pinget -and $null -eq $u.w11ppi -and (Get-IamOnNewPc $u) -eq 'by hand') 'an unknown program: none, by hand'
Check (@($r.Rows | Where-Object { $_.name -eq 'Opera' }).Count -eq 1) 'two Opera entries: one row (one per package)'
Check ((Row 'Greenshot').pinget -eq 'Greenshot.Greenshot') 'Greenshot is in the table (leaving it out is one PC''s choice)'
Check ((Row 'WordCraft').pinget -eq 'ArtCraft.WordCraft') 'WordCraft has its pinget id in the table'
Check ((Row 'Claude').pinget -eq 'Anthropic.Claude') 'an app package the table knows: Claude'
Check ((Row 'Windows Terminal').w11ppi -eq 'microsoft-windows-terminal') 'Windows Terminal from its app package'
Check (-not (Row 'Microsoft.SecHealthUI') -and -not (Left 'Microsoft.SecHealthUI') -and -not (Row 'Some.StoreGame')) 'unknown and Windows app packages are not listed'
Check ($r.Unlisted -eq 2) 'they are counted (2)' ([string]$r.Unlisted)
Check ([bool](Left 'Microsoft.MicrosoftEdge.Stable')) 'a table "leave" on an app package is listed as left out'
$names = @($r.Rows | ForEach-Object { $_.name })
Check ((($names | Sort-Object) -join '|') -eq ($names -join '|')) 'rows sorted by name'

# overrides come first
$ov = '{ "leave_out": [ { "name": "^Greenshot", "why": "Roda has one" } ], "by_hand": [ { "name": "^WordCraft$", "publisher": "Learning Machines", "note": "later" }, { "name": "^Google Chrome$", "publisher": "Nobody", "note": "never" } ] }' | ConvertFrom-Json
$r2 = Resolve-IamPrograms -Programs $progs -Table $table -Overrides $ov
$g = @($r2.LeftOut | Where-Object { $_.Name -eq 'Greenshot 1.3.328' })[0]
Check ($g.Why -eq 'Roda has one' -and -not @($r2.Rows | Where-Object { $_.name -like 'Greenshot*' }).Count) 'override leave_out wins over the table'
$w = @($r2.Rows | Where-Object { $_.name -eq 'WordCraft' })[0]
Check ($w.match -eq 'none' -and $null -eq $w.pinget -and $w.note -eq 'later') 'override by_hand: no package, its note'
Check (@($r2.Rows | Where-Object { $_.name -eq 'Google Chrome' })[0].pinget -eq 'Google.Chrome') 'an override whose publisher does not match does nothing'

# pinget's own match: only for what the table does not answer, as a guess
$map = @{ '{11111111-2222-3333-4444-555555555555}' = 'Nobody.UnknownTool'; 'google chrome' = 'Google.Chrome.Dev.EXE'; 'some.storegame_abc123' = 'Some.Game' }
$r3 = Resolve-IamPrograms -Programs $progs -Table $table -PingetMap $map
$ut = @($r3.Rows | Where-Object { $_.name -eq 'Some Unknown Tool' })[0]
Check ($ut.pinget -eq 'Nobody.UnknownTool' -and $ut.match -eq 'guess' -and (Get-IamOnNewPc $ut) -eq 'will install (check)') 'pinget''s match fills a gap as a guess'
Check (@($r3.Rows | Where-Object { $_.name -eq 'Google Chrome' })[0].pinget -eq 'Google.Chrome') 'the table beats pinget''s match'
Check (@($r3.Rows | Where-Object { $_.name -eq 'Some.StoreGame' })[0].match -eq 'guess') 'an app package pinget knows is listed as a guess'
Check (@($r3.Rows | Where-Object { $_.name -eq 'Another Unknown' })[0].match -eq 'none') 'a program neither knows stays none'

# ---- 3. the catalog
$cat = @(
    [pscustomobject]@{ Id = 'googlechrome-new'; Winget = 'Google.Chrome'; Name = 'Chrome' },
    [pscustomobject]@{ Id = 'mp3tag'; Winget = $null; Name = 'Mp3tag' }
)
$r4 = Resolve-IamPrograms -Programs $progs -Table $table -Catalog $cat
Check (@($r4.Rows | Where-Object { $_.name -eq 'Google Chrome' })[0].w11ppi -eq 'googlechrome-new') 'catalog: w11ppi id found by the winget id'
Check (@($r4.Rows | Where-Object { $_.name -eq 'Mp3tag' })[0].w11ppi -eq 'mp3tag') 'catalog: the table''s id kept when the catalog has it'
Check ($null -eq @($r4.Rows | Where-Object { $_.name -eq 'Windows Terminal' })[0].w11ppi) 'catalog: an id the catalog lacks becomes null'
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('ianitor-appmover-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp | Out-Null
try {
    '{ "packages": [ { "manager": "choco", "id": "vlc", "sources": { "winget": "VideoLAN.VLC" } }, { "manager": "winget", "id": "riyasy.FlyPhotos" }, { "manager": "pinget", "id": "claude", "sources": { "pinget": "Anthropic.Claude" } } ] }' | Set-Content -LiteralPath (Join-Path $tmp '30-media.json') -Encoding UTF8
    '{ "packages": [ { "manager": "choco", "id": "skipme" } ] }' | Set-Content -LiteralPath (Join-Path $tmp '_example.json') -Encoding UTF8
    $cl = @(Get-IamCatalog -PacksDir $tmp)
    Check ($cl.Count -eq 3 -and ($cl | Where-Object { $_.Id -eq 'vlc' }).Winget -eq 'VideoLAN.VLC' -and ($cl | Where-Object { $_.Id -eq 'riyasy.FlyPhotos' }).Winget -eq 'riyasy.FlyPhotos') 'catalog files read, _ files skipped, winget ids from sources or manager' ($cl | Out-String)
    Check (($cl | Where-Object { $_.Id -eq 'claude' }).Winget -eq 'Anthropic.Claude') 'catalog: manager "pinget", the pinget id from sources.pinget (the key stays the pack id)'
    $rc = Resolve-IamPrograms -Programs @((M 'Claude' 'Claude_pzs8sxrjxfjjc')) -Table $table -Catalog $cl
    Check (@($rc.Rows)[0].w11ppi -eq 'claude') 'and a program matches that key by its pinget id'

    # ---- 4. programs.json
    $json = ConvertTo-IamJson -Computer 'ERBO2' -Windows 'Windows 11 Pro 26200' -ReadFrom 'live' -Rows $r.Rows -Date '2026-12-06'
    $f = Join-Path $tmp 'sub\ERBO2-programs-2026-12-06.json'
    Check (Save-IamJson -Path $f -Text $json) 'programs.json written (folder made)'
    $raw = [System.IO.File]::ReadAllBytes($f)
    Check (-not ($raw[0] -eq 0xEF -and $raw[1] -eq 0xBB)) 'no byte-order mark'
    $back = Get-Content -LiteralPath $f -Raw | ConvertFrom-Json
    Check ($back.format -eq 'ianitor-programs/1') 'format ianitor-programs/1'
    Check ((@($back.source.PSObject.Properties.Name) -join ',') -eq 'computer,windows,read_from,date' -and $back.source.computer -eq 'ERBO2' -and $back.source.date -eq '2026-12-06') 'source: computer, windows, read_from, date'
    Check ((@($back.programs[0].PSObject.Properties.Name) -join ',') -eq 'name,version,publisher,pinget,w11ppi,match,note') 'each program: the seven keys in the agreed order'
    $one = Resolve-IamPrograms -Programs @((P 'Some Unknown Tool')) -Table $table
    $back1 = (ConvertTo-IamJson -Computer 'X' -Windows 'W' -ReadFrom 'live' -Rows $one.Rows) | ConvertFrom-Json
    Check ($back1.programs -is [array] -or @($back1.programs).Count -eq 1) 'one program is still a list'
    Check ($null -eq @($back1.programs)[0].pinget -and @($back1.programs)[0].match -eq 'none') 'null ids stay null'
    Check ((Get-IamProgramsFileName 'ERBO2-rescue-2026-12-06.txt') -eq 'ERBO2-programs-2026-12-06.json') 'file name beside the record'
    Check ((Get-IamProgramsFileName 'mine.txt') -eq 'mine-programs.json') 'file name beside any other record'
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }

# ---- 5. registry reading (a scratch key under HKCU, removed afterwards)
$kf = Join-Path $own 'ianitor-keyfinder.ps1'
. ([scriptblock]::Create((Get-IanitorFunctionText -Path $kf -Name 'Get-InstalledPrograms')))
$base = 'HKCU:\Software\IanitorTest-' + [guid]::NewGuid().ToString('N')
try {
    $un = $base + '\Microsoft\Windows\CurrentVersion\Uninstall'
    New-Item -Path ($un + '\Mp3tag') -Force | Out-Null
    New-ItemProperty -Path ($un + '\Mp3tag') -Name DisplayName -Value 'Mp3tag v3.36.1' | Out-Null
    New-ItemProperty -Path ($un + '\Mp3tag') -Name DisplayVersion -Value '3.36.1' | Out-Null
    New-Item -Path ($un + '\NoName') -Force | Out-Null
    New-Item -Path ($un + '\Hidden') -Force | Out-Null
    New-ItemProperty -Path ($un + '\Hidden') -Name DisplayName -Value 'Hidden part' | Out-Null
    New-ItemProperty -Path ($un + '\Hidden') -Name SystemComponent -Value 1 -PropertyType DWord | Out-Null
    $ip = @(Get-InstalledPrograms -Root $base)
    Check ($ip.Count -eq 1 -and $ip[0].Key -eq 'Mp3tag' -and $ip[0].Kind -eq 'arp' -and $ip[0].Version -eq '3.36.1') 'Uninstall keys: Key and Kind kept, system parts skipped' ($ip | Out-String)
    $st = $base + '\Microsoft\Windows\CurrentVersion\Appx\AppxAllUserStore'
    foreach ($k in @('S-1-5-21-1-2-3-1001\UnityTechnologies.UnityHub_4.0.0.65535_x64__2vrhnee42bhxm',
                     'S-1-5-21-1-2-3-1001\UnityTechnologies.UnityHub_4.0.2.65535_x64__2vrhnee42bhxm',
                     'S-1-5-21-1-2-3-1002\UnityTechnologies.UnityHub_3.22.6.65535_x64__2vrhnee42bhxm',
                     'S-1-5-21-1-2-3-1001\Microsoft.WindowsTerminal_3001.25.3131.0_neutral_~_8wekyb3d8bbwe',
                     'Applications\Should.NotCount_1.0.0.0_x64__zzz')) { New-Item -Path ($st + '\' + $k) -Force | Out-Null }
    $ax = @(Get-IamAppxPrograms -Root $base)
    $hub = @($ax | Where-Object { $_.Name -eq 'UnityTechnologies.UnityHub' })
    Check ($ax.Count -eq 2 -and $hub.Count -eq 1 -and $hub[0].Version -eq '4.0.2.65535' -and $hub[0].Key -eq 'UnityTechnologies.UnityHub_2vrhnee42bhxm' -and $hub[0].Kind -eq 'msix') 'app-package store: one row per family, the newest, users'' keys only' ($ax | Out-String)
    $rx = Resolve-IamPrograms -Programs $ax -Table $table
    Check ((@($rx.Rows | ForEach-Object { $_.pinget }) -join ',') -eq 'Unity.UnityHub,Microsoft.WindowsTerminal') 'and they match the table (sorted by shown name)' ((@($rx.Rows | ForEach-Object { $_.pinget }) -join ','))
} finally { Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue }
Check (-not (Test-Path -LiteralPath $base)) 'the scratch registry key is gone'

Check ((Expand-IamId 'Python.Python.{v2}' '3.12.10') -eq 'Python.Python.3.12') '{v2} from a three-part version'
Check ($null -eq (Expand-IamId 'Python.Python.{v2}' '3')) '{v2} with one part: no id'
Check ((Expand-IamId 'Git.Git' '') -eq 'Git.Git') 'an id without {v2} is left alone'

# ---- 6. the window draws, off screen (DrawToBitmap; New-IanitorForm keeps it off screen in test mode)
$png = Join-Path ([System.IO.Path]::GetTempPath()) ('ianitor-keyfinder-' + [guid]::NewGuid().ToString('N') + '.png')
try {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'powershell.exe'
    $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $kf + '" -RenderPng "' + $png + '"'
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.EnvironmentVariables['IANITOR_TEST_OFFSCREEN'] = '1'
    $pr = [System.Diagnostics.Process]::Start($psi)
    $out = $pr.StandardOutput.ReadToEnd(); $err = $pr.StandardError.ReadToEnd(); $pr.WaitForExit()
    Check ($pr.ExitCode -eq 0 -and (Test-Path -LiteralPath $png)) 'Licence mover draws (-RenderPng)' ($out + $err)
    if (Test-Path -LiteralPath $png) {
        Add-Type -AssemblyName System.Drawing
        $img = [System.Drawing.Image]::FromFile($png); $h = $img.Height; $img.Dispose()
        Check ($h -gt 500) 'its picture is tall enough to hold the programs list' ([string]$h)
        if ($env:IANITOR_KEEP_PNG) { Copy-Item -LiteralPath $png -Destination $env:IANITOR_KEEP_PNG -Force }
    }
} finally { Remove-Item -LiteralPath $png -Force -ErrorAction SilentlyContinue }

Write-Host ''
Write-Host ('{0} failure(s)' -f $script:fails)
exit $script:fails
