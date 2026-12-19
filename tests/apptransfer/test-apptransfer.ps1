# test-apptransfer.ps1 - App Transfer (Erlend 1185A, 4 Dec 2026; hand-off format 1, answers 1370-1387).
# No window on the screen, no network, no pinget: the engine (owntools\IanitorAppTransfer.ps1) and the shipped table
# (owntools\ianitor-apps.json) are run on made-up program lists; registry reading uses a scratch key under
# HKCU:\Software that the test makes and removes; files go to a temp folder that is removed.
#   1. the table: every rule has a name or msix pattern that is a valid regex; ids are plain; the file is ASCII
#   2. matching: overrides first, then the table, its leave-out rules, pinget's guess ("likely"), else not matched;
#      {v2} ids; one row per package; app packages listed only when the table knows them; sure ticked, likely not
#   3. the package written: the pinget id as winget when the catalogue carries it, else the catalogue's own id,
#      switched-off catalogue entries unticked, a pinget catalogue, no catalogue
#   4. the hand-off (format 1): fields, folder and file names, the .cmd byte for byte, the winget import file,
#      a picked installer copied in, UTF-8 without BOM
#   5. registry reading: Uninstall keys with Key, Kind and User; app-package store; managed-PC detection
#   6. W11PPI's own reader (origin/main of a w11ppi checkout beside this repo, or IANITOR_W11PPI) accepts the hand-off
#   7. the window draws (-RenderPng, off screen); Licence transfer is keys and the record again
# Exit code = number of failures. ASCII only.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repo 'tests\common\TestFunctions.ps1')
$script:fails = 0
function Check([bool]$Ok, [string]$Name, [string]$Got = '') { if ($Ok) { Write-Host ('OK   ' + $Name) } else { Write-Host ('FAIL ' + $Name + '  ' + $Got); $script:fails++ } }

$own = Join-Path $repo 'owntools'
. (Join-Path $own 'IanitorAppTransfer.ps1')
$tablePath = Join-Path $own 'ianitor-apps.json'
$table = Get-IatTable -Path $tablePath
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('ianitor-apptransfer-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp | Out-Null

function Invoke-Hidden([string]$Exe, [string]$Arguments, [hashtable]$Env = @{}) {
    # a child process without a console window (CLAUDE.md: tests never show a window)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Exe; $psi.Arguments = $Arguments
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    foreach ($k in $Env.Keys) { $psi.EnvironmentVariables[$k] = [string]$Env[$k] }
    $pr = [System.Diagnostics.Process]::Start($psi)
    $o = $pr.StandardOutput.ReadToEndAsync(); $e = $pr.StandardError.ReadToEndAsync(); $pr.WaitForExit()
    return [pscustomobject]@{ Code = $pr.ExitCode; Out = $o.Result + $e.Result }
}

try {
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
function P([string]$Name, [string]$Ver = '1.0', [string]$Pub = '', [string]$Key = '', [string]$User = $null) {
    if (-not $Key) { $Key = $Name }
    return [pscustomobject]@{ Name = $Name; Version = $Ver; Publisher = $Pub; Key = $Key; Kind = 'arp'; User = $User }
}
function M([string]$Name, [string]$Family, [string]$Ver = '1.0.0.0') { return [pscustomobject]@{ Name = $Name; Version = $Ver; Publisher = ''; Key = $Family; Kind = 'msix'; User = $null } }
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
    (P 'LM Studio 0.4.1' '0.4.1' 'Element Labs' 'lmstudio' 'Kari'),
    (M 'Claude' 'Claude_pzs8sxrjxfjjc'),
    (M 'Microsoft.WindowsTerminal' 'Microsoft.WindowsTerminal_8wekyb3d8bbwe'),
    (M 'Microsoft.SecHealthUI' 'Microsoft.SecHealthUI_8wekyb3d8bbwe'),
    (M 'Some.StoreGame' 'Some.StoreGame_abc123'),
    (M 'Microsoft.MicrosoftEdge.Stable' 'Microsoft.MicrosoftEdge.Stable_8wekyb3d8bbwe')
)
$r = Resolve-IatPrograms -Programs $progs -Table $table
function Row($Res, [string]$Name) { return @($Res.Rows | Where-Object { $_.name -eq $Name })[0] }
function Left([string]$Name) { return @($r.LeftOut | Where-Object { $_.Name -eq $Name })[0] }
$c = Row $r 'Google Chrome'
Check ($c.pinget -eq 'Google.Chrome' -and $c.match -eq 'sure' -and $c.ticked) 'Chrome: Google.Chrome, sure, ticked (1375A)' ($c | Out-String)
$py = Row $r 'Python'
Check ($py.pinget -eq 'Python.Python.3.15' -and $py.was -eq '3.15.2150.0') 'Python Launcher 3.15.x -> Python.Python.3.15 ({v2})' ($py | Out-String)
Check ((Row $r '.NET 10 SDK').pinget -eq 'Microsoft.DotNet.SDK.10') 'the .NET SDK is kept (the table is read before the runtime rule)'
$rt = Left 'Microsoft .NET Runtime - 10.0.14 (x64)'
Check ($rt.Why -eq 'runtime (.NET)' -and $rt.Word -eq 'runtime') '.NET runtime left out, why word "runtime"'
Check ((Left 'AMD Software').Word -eq 'driver') 'AMD driver left out, why word "driver"'
Check ((Left 'Microsoft Edge').Word -eq 'other') 'Edge left out as "other" (part of Windows)'
$u = Row $r 'Some Unknown Tool'
Check ($u.match -eq 'none' -and $null -eq $u.manager -and -not $u.ticked -and (Get-IatOnNewPc $u) -eq 'by hand') 'an unknown program: no package, by hand'
Check (@($r.Rows | Where-Object { $_.name -eq 'Opera' }).Count -eq 1) 'two Opera entries: one row (one per package)'
Check ((Row $r 'Greenshot').pinget -eq 'Greenshot.Greenshot') 'Greenshot is in the table (leaving it out is one PC''s choice)'
Check ((Row $r 'LM Studio').user -eq 'Kari') 'a program from one user''s own list keeps the user (1374A)'
Check ((Row $r 'Claude').pinget -eq 'Anthropic.Claude') 'an app package the table knows: Claude'
Check (-not (Row $r 'Microsoft.SecHealthUI') -and -not (Left 'Microsoft.SecHealthUI') -and -not (Row $r 'Some.StoreGame')) 'unknown and Windows app packages are not listed'
Check ($r.Unlisted -eq 2) 'they are counted (2)' ([string]$r.Unlisted)
$names = @($r.Rows | ForEach-Object { $_.name })
Check ((($names | Sort-Object) -join '|') -eq ($names -join '|')) 'rows sorted by name'

# overrides come first (ERBO2: Greenshot left out, the Learning Machines apps by hand)
$ov = '{ "leave_out": [ { "name": "^Greenshot", "why": "Roda has one" } ], "by_hand": [ { "name": "^WordCraft$", "publisher": "Learning Machines", "note": "later" }, { "name": "^Google Chrome$", "publisher": "Nobody", "note": "never" } ] }' | ConvertFrom-Json
$r2 = Resolve-IatPrograms -Programs $progs -Table $table -Overrides $ov
$g = @($r2.LeftOut | Where-Object { $_.Name -eq 'Greenshot 1.3.328' })[0]
Check ($g.Why -eq 'Roda has one' -and $g.Word -eq 'other' -and -not (Row $r2 'Greenshot')) 'override leave_out wins over the table'
$w = Row $r2 'WordCraft'
Check ($w.match -eq 'none' -and $null -eq $w.manager -and $w.note -eq 'later') 'override by_hand: no package, its note'
Check ((Row $r2 'Google Chrome').pinget -eq 'Google.Chrome') 'an override whose publisher does not match does nothing'

# pinget's own match: only for what the table does not answer, as "likely", unticked
$map = @{ '{11111111-2222-3333-4444-555555555555}' = 'Nobody.UnknownTool'; 'google chrome' = 'Google.Chrome.Dev.EXE'; 'some.storegame_abc123' = 'Some.Game' }
$r3 = Resolve-IatPrograms -Programs $progs -Table $table -PingetMap $map
$ut = Row $r3 'Some Unknown Tool'
Check ($ut.pinget -eq 'Nobody.UnknownTool' -and $ut.match -eq 'likely' -and -not $ut.ticked -and $ut.manager -eq 'winget' -and (Get-IatOnNewPc $ut) -eq 'check it') 'pinget''s match fills a gap as likely, unticked'
Check ((Row $r3 'Google Chrome').pinget -eq 'Google.Chrome') 'the table beats pinget''s match'
Check ((Row $r3 'Some.StoreGame').match -eq 'likely') 'an app package pinget knows is listed as likely'

# ---- 3. the package written
$cat = @(
    [pscustomobject]@{ Id = 'googlechrome'; Manager = 'choco'; Winget = 'Google.Chrome'; Name = 'Google Chrome'; Sources = ('{ "winget": "Google.Chrome" }' | ConvertFrom-Json); Enabled = $true },
    [pscustomobject]@{ Id = 'mp3tag'; Manager = 'choco'; Winget = $null; Name = 'Mp3tag'; Sources = $null; Enabled = $true },
    [pscustomobject]@{ Id = 'python'; Manager = 'choco'; Winget = 'Python.Python.3.12'; Name = 'Python'; Sources = ('{ "winget": "Python.Python.3.12" }' | ConvertFrom-Json); Enabled = $true },
    [pscustomobject]@{ Id = 'microsoft-windows-terminal'; Manager = 'choco'; Winget = $null; Name = 'Terminal'; Sources = $null; Enabled = $false }
)
$r4 = Resolve-IatPrograms -Programs $progs -Table $table -Catalog $cat
$c4 = Row $r4 'Google Chrome'
Check ($c4.manager -eq 'winget' -and $c4.id -eq 'Google.Chrome' -and $c4.sources['choco'] -eq 'googlechrome' -and -not $c4.sources.Contains('winget')) 'catalogue carries the pinget id: winget Google.Chrome, sources.choco' ($c4 | Out-String)
$m4 = Row $r4 'Mp3tag'
Check ($m4.manager -eq 'choco' -and $m4.id -eq 'mp3tag' -and $m4.sources['winget'] -eq 'FlorianHeidenreich.Mp3tag') 'catalogue without a winget id: its own choco id (1372B), the pinget id in sources'
$p4 = Row $r4 'Python'
Check ($p4.manager -eq 'winget' -and $p4.id -eq 'Python.Python.3.15' -and $null -eq $p4.w11ppi -and -not $p4.sources.Contains('choco')) 'another Python line in the catalogue: the line the PC has, as a program of its own (1855A)' ($p4 | Out-String)
$t4 = Row $r4 'Windows Terminal'
Check ($t4.manager -eq 'choco' -and -not $t4.ticked -and $t4.match -eq 'sure' -and (Get-IatOnNewPc $t4) -eq 'not ticked') 'a catalogue entry switched off starts unticked'
$cl4 = Row $r4 'Claude'
Check ($cl4.manager -eq 'winget' -and $cl4.id -eq 'Anthropic.Claude' -and $null -eq $cl4.w11ppi) 'not in the catalogue: winget + the pinget id'
$sam = Resolve-IatPrograms -Programs @((P 'Samsung Magician' '8.0' 'Samsung')) -Table $table -Catalog $cat
Check (@($sam.Rows)[0].match -eq 'none' -and $null -eq @($sam.Rows)[0].manager) 'a W11PPI-only id the catalogue lacks, no pinget id: not matched'
$r5 = Resolve-IatPrograms -Programs @((P 'Mp3tag v3.36.1' '3.36.1' 'Florian Heidenreich'), (P 'uniTerm' '1.0')) -Table $table
Check ((@($r5.Rows | ForEach-Object { $_.manager + ':' + $_.id }) -join ',') -eq 'winget:FlorianHeidenreich.Mp3tag,choco:uniterm') 'no catalogue: pinget id first, else the table''s W11PPI id as choco'
New-Item -ItemType Directory -Path (Join-Path $tmp 'packs') | Out-Null
'{ "packages": [ { "manager": "choco", "id": "vlc", "sources": { "winget": "VideoLAN.VLC" } }, { "manager": "winget", "id": "riyasy.FlyPhotos" }, { "manager": "pinget", "id": "claude", "sources": { "pinget": "Anthropic.Claude", "choco": "claude" } }, { "manager": "choco", "id": "whatsapp", "enabled": false } ] }' | Set-Content -LiteralPath (Join-Path $tmp 'packs\30-media.json') -Encoding UTF8
'{ "packages": [ { "manager": "choco", "id": "skipme" } ] }' | Set-Content -LiteralPath (Join-Path $tmp 'packs\_example.json') -Encoding UTF8
$cl = @(Get-IatCatalog -PacksDir (Join-Path $tmp 'packs'))
Check ($cl.Count -eq 4 -and ($cl | Where-Object { $_.Id -eq 'vlc' }).Winget -eq 'VideoLAN.VLC' -and ($cl | Where-Object { $_.Id -eq 'riyasy.FlyPhotos' }).Winget -eq 'riyasy.FlyPhotos' -and -not ($cl | Where-Object { $_.Id -eq 'whatsapp' }).Enabled) 'catalogue files read, _ files skipped, winget ids, enabled' ($cl | Out-String)
$rc = Resolve-IatPrograms -Programs @((M 'Claude' 'Claude_pzs8sxrjxfjjc')) -Table $table -Catalog $cl
$rcr = @($rc.Rows)[0]
Check ($rcr.manager -eq 'winget' -and $rcr.id -eq 'Anthropic.Claude' -and $rcr.w11ppi -eq 'claude' -and $rcr.sources['choco'] -eq 'claude' -and -not $rcr.sources.Contains('pinget')) 'a pinget catalogue (manager "pinget"): written as winget + the pinget id, which W11PPI reads as pinget'

# ---- 4. the hand-off (format 1)
$when = [datetime]'2026-12-06T23:50:00'
$rows = @($r4.Rows)
$unk = Row $r4 'Some Unknown Tool'
$inst = Join-Path $tmp 'Setup Tool.exe'; [IO.File]::WriteAllText($inst, 'MZ test')
Set-IatPicked -Row $unk -File $inst -SilentArgs ''
Check ($unk.manager -eq 'local' -and $unk.id -eq 'installers\Setup Tool.exe' -and $unk.match -eq 'picked' -and $unk.interactive -and $unk.ticked) 'a picked installer: local, picked, interactive without switches, ticked (1381C)'
# 2442: two picked installers with the same file name from different folders get different names in the hand-off
$dirA = Join-Path $tmp 'fromA'; $dirB = Join-Path $tmp 'fromB'
New-Item -ItemType Directory -Path $dirA, $dirB | Out-Null
[IO.File]::WriteAllText((Join-Path $dirA 'setup.exe'), 'MZ A'); [IO.File]::WriteAllText((Join-Path $dirB 'setup.exe'), 'MZ B')
$rowA = New-IatRow ([pscustomobject]@{ Name = 'Tool A'; Version = '1'; Publisher = ''; User = $null }) $null $null 'none' '' ''
$rowB = New-IatRow ([pscustomobject]@{ Name = 'Tool B'; Version = '1'; Publisher = ''; User = $null }) $null $null 'none' '' ''
Set-IatPicked -Row $rowA -File (Join-Path $dirA 'setup.exe') -SilentArgs '/S' -Rows @($rowA, $rowB)
Set-IatPicked -Row $rowB -File (Join-Path $dirB 'setup.exe') -SilentArgs '/S' -Rows @($rowA, $rowB)
Check ($rowA.args -eq '/S' -and -not $rowA.interactive) 'picked installer keeps silent switches and is not interactive' ($rowA.args + ' / ' + $rowA.interactive)
Check ($rowA.id -eq 'installers\setup.exe' -and $rowB.id -eq 'installers\2-setup.exe') 'two picked setup.exe: the second is installers\2-setup.exe (2442)' ($rowA.id + ' / ' + $rowB.id)
Set-IatPicked -Row $rowB -File (Join-Path $dirB 'setup.exe') -SilentArgs '/S' -Rows @($rowA, $rowB)
Check ($rowB.id -eq 'installers\2-setup.exe') 'picking again for the same row keeps its own name (2442)' $rowB.id
$svD = Save-IatHandoff -Folder (Join-Path $tmp 'dupe-out') -Base 'dupe' -Handoff ([pscustomobject]@{ x = 1 }) -Rows @($rowA, $rowB) -When $when
Check ($svD.Ok -and (Get-Content -LiteralPath (Join-Path $svD.Folder 'installers\setup.exe') -Raw) -eq 'MZ A' -and (Get-Content -LiteralPath (Join-Path $svD.Folder 'installers\2-setup.exe') -Raw) -eq 'MZ B') 'both installers are in the hand-off, neither overwritten (2442)' $svD.Problem
# 2444: a catalogue entry W11PPI switched off is marked, so "Tick all sure" can skip it
Check ($t4.off -eq $true -and (Row $r4 'Google Chrome').off -eq $false) 'a switched-off catalogue row is marked off (2444)'
# 2443: "Ask pinget too" keeps the ticks and the picked installers (Copy-AtChoices from the window script)
. ([scriptblock]::Create((Get-IanitorFunctionText -Path (Join-Path $own 'ianitor-apptransfer.ps1') -Name 'Copy-AtChoices')))
$oldRes = [pscustomobject]@{ Rows = @(
    [pscustomobject]@{ found = 'Google Chrome'; user = ''; manager = 'winget'; ticked = $false; file = $null }
    [pscustomobject]@{ found = 'Some Unknown Tool'; user = ''; manager = 'local'; ticked = $true; file = 'C:\x\setup.exe'; args = '/S'; interactive = $false; id = 'installers\setup.exe'; sources = [ordered]@{}; match = 'picked' }) }
$newRes = [pscustomobject]@{ Rows = @(
    [pscustomobject]@{ found = 'Google Chrome'; user = ''; manager = 'winget'; ticked = $true; file = $null }
    [pscustomobject]@{ found = 'Some Unknown Tool'; user = ''; manager = 'winget'; ticked = $false; file = $null; args = ''; interactive = $false; id = 'X.Y'; sources = $null; match = 'likely' }
    [pscustomobject]@{ found = 'Brand New'; user = ''; manager = 'winget'; ticked = $false; file = $null }) }
$cc = Copy-AtChoices -Old $oldRes -New $newRes
$rr = @($cc.Rows)
Check (-not $rr[0].ticked -and $rr[1].manager -eq 'local' -and $rr[1].id -eq 'installers\setup.exe' -and $rr[1].file -eq 'C:\x\setup.exe' -and $rr[1].ticked -and -not $rr[2].ticked) 'ask pinget again: the hand ticks and the picked installer survive (2443)' ($rr | Out-String)
$h = ConvertTo-IatHandoff -FromPc 'ERBO2' -Windows 'Windows 11 Pro' -Rows $rows -LeftOut $r4.LeftOut -When $when -WrittenBy 'IanitorPE App Transfer test'
Check ((@($h.PSObject.Properties.Name) -join ',') -eq 'format,from_pc,read_on,windows,managed_by,written_by,packages,organisation,not_matched,not_moved,used_on') 'the list''s fields in the spec''s order' ((@($h.PSObject.Properties.Name) -join ','))
Check ($h.format -eq 1 -and $h.read_on -eq '2026-12-06T23:50:00' -and $null -eq $h.managed_by) 'format 1, read_on, managed_by null'
$pk = @($h.packages)
Check (-not @($pk | Where-Object { @('choco', 'winget', 'scoop', 'local') -notcontains $_.manager }).Count) 'every manager is one the reader knows'
Check (-not @($pk | Where-Object { @('sure', 'likely', 'picked') -notcontains $_.match }).Count) 'every match is sure, likely or picked'
$lp = @($pk | Where-Object { $_.manager -eq 'local' })[0]
Check ($lp.id -eq 'installers\Setup Tool.exe' -and $lp.args -eq '' -and $lp.interactive -eq $true -and -not $lp.PSObject.Properties['sources']) 'local: id inside the folder, args, interactive'
Check (@($h.not_matched | Where-Object { $_.name -eq 'Another Unknown' }).Count -eq 1 -and -not @($h.not_matched | Where-Object { $_.name -eq 'Some Unknown Tool' }).Count) 'not_matched: the unmatched, without the picked one'
Check (-not @($h.not_moved | Where-Object { $IatWhyWords -notcontains $_.why }).Count -and @($h.not_moved | Where-Object { $_.detail }).Count -eq @($h.not_moved).Count) 'not_moved: a why word and the detail'
$root = Join-Path $tmp 'stick'
$f1 = Get-IatHandoffFolder -Root $root -Pc 'ERBO 2/old' -When $when
Check ($f1.Base -eq 'ERBO_2_old-2026-12-06' -and $f1.Folder -eq (Join-Path $root 'w11ppi\app-transfer\ERBO_2_old-2026-12-06')) 'folder name: <PC>-<date>, odd characters made _'
$h1 = ConvertTo-IatHandoff -FromPc 'ERBO2' -Windows 'Windows 11 Pro' -Rows $rows -LeftOut $r4.LeftOut -When $when -Organisation @([pscustomobject]@{ name = 'Company VPN client'; publisher = 'Example AS'; was = '4.0'; by = 'Intune' })
$f1 = Get-IatHandoffFolder -Root $root -Pc 'ERBO2' -When $when
$sv = Save-IatHandoff -Folder $f1.Folder -Base $f1.Base -Handoff $h1 -Rows $rows -When $when
Check ($sv.Ok -and (Test-Path -LiteralPath $sv.List) -and (Test-Path -LiteralPath $sv.Winget) -and (Test-Path -LiteralPath $sv.Cmd)) 'the list, the winget file and the .cmd are written' $sv.Problem
Check (Test-Path -LiteralPath (Join-Path $f1.Folder 'installers\Setup Tool.exe')) 'the picked installer is copied into installers\'
$f2 = Get-IatHandoffFolder -Root $root -Pc 'ERBO2' -When $when
Check ($f2.Folder -like '*\ERBO2-2026-12-06-2' -and $f2.Base -eq 'ERBO2-2026-12-06') 'a second read the same day: -2, same file names'
$raw = [IO.File]::ReadAllBytes($sv.List)
Check (-not ($raw[0] -eq 0xEF -and $raw[1] -eq 0xBB) -and -not @($raw | Where-Object { $_ -gt 127 }).Count) 'the list: no byte-order mark (and ASCII here)'
$cmdBytes = [IO.File]::ReadAllBytes($sv.Cmd)
$cmdText = [IO.File]::ReadAllText($sv.Cmd)
Check (-not @($cmdBytes | Where-Object { $_ -gt 127 }).Count -and $cmdText.Contains("`r`n") -and -not ($cmdText -replace "`r`n", '').Contains("`n")) 'the .cmd: ASCII, CRLF'
Check ($cmdText.Contains('-Handoff "%~dp0."') -and $cmdText.StartsWith('@echo off') -and $cmdText.Contains('set "RUNNER=%~dp0..\..\runner\Install-Programs.ps1"')) 'the .cmd starts the runner two folders up with "%~dp0."'
$wj = Get-Content -LiteralPath $sv.Winget -Raw | ConvertFrom-Json
$sd = $wj.Sources[0].SourceDetails
Check ($wj.'$schema' -eq 'https://aka.ms/winget-packages.schema.2.0.json' -and $sd.Name -eq 'winget' -and $sd.Identifier -and $sd.Argument -and $sd.Type) 'winget file: schema 2.0, all four SourceDetails'
$wids = @($wj.Sources[0].Packages | ForEach-Object { $_.PackageIdentifier })
Check (($wids -contains 'Google.Chrome') -and ($wids -contains 'FlorianHeidenreich.Mp3tag') -and -not ($wids -contains 'Nobody.UnknownTool') -and -not @($wj.Sources[0].Packages | Where-Object { $_.PSObject.Properties['Version'] }).Count) 'winget file: ticked winget ids and choco''s winget ids, no Version'
$back = Get-Content -LiteralPath $sv.List -Raw | ConvertFrom-Json
Check ($back.organisation -is [array] -and @($back.organisation).Count -eq 1 -and $back.used_on -is [array] -and @($back.used_on).Count -eq 0) 'organisation a list (one here), used_on an empty list, not null'
Check ($h.organisation -is [array] -and @($h.organisation).Count -eq 0) 'no organisation programs: an empty list'

# ---- 5. registry reading (a scratch key under HKCU, removed afterwards)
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
    $ip = @(Get-IatInstalledPrograms -Root $base -User 'Kari')
    Check ($ip.Count -eq 1 -and $ip[0].Key -eq 'Mp3tag' -and $ip[0].Kind -eq 'arp' -and $ip[0].Version -eq '3.36.1' -and $ip[0].User -eq 'Kari') 'Uninstall keys: Key, Kind and User kept, system parts skipped' ($ip | Out-String)
    Check ($null -eq @(Get-IatInstalledPrograms -Root $base)[0].User) 'the machine''s list: user null'
    $st = $base + '\Microsoft\Windows\CurrentVersion\Appx\AppxAllUserStore'
    foreach ($k in @('S-1-5-21-1-2-3-1001\UnityTechnologies.UnityHub_4.0.0.65535_x64__2vrhnee42bhxm',
                     'S-1-5-21-1-2-3-1001\UnityTechnologies.UnityHub_4.0.2.65535_x64__2vrhnee42bhxm',
                     'S-1-5-21-1-2-3-1002\UnityTechnologies.UnityHub_3.22.6.65535_x64__2vrhnee42bhxm',
                     'S-1-5-21-1-2-3-1001\Microsoft.WindowsTerminal_3001.25.3131.0_neutral_~_8wekyb3d8bbwe',
                     'Applications\Should.NotCount_1.0.0.0_x64__zzz')) { New-Item -Path ($st + '\' + $k) -Force | Out-Null }
    $ax = @(Get-IatAppxPrograms -Root $base)
    $hub = @($ax | Where-Object { $_.Name -eq 'UnityTechnologies.UnityHub' })
    Check ($ax.Count -eq 2 -and $hub.Count -eq 1 -and $hub[0].Version -eq '4.0.2.65535' -and $hub[0].Key -eq 'UnityTechnologies.UnityHub_2vrhnee42bhxm' -and $hub[0].Kind -eq 'msix') 'app-package store: one row per family, the newest, users'' keys only' ($ax | Out-String)
    # managed PC (1383A): Windows' own "Deploy Authority" enrolment is not an organisation; an MDM one with a UPN is
    $en = $base + '\Microsoft\Enrollments'
    New-Item -Path ($en + '\A1') -Force | Out-Null
    New-ItemProperty -Path ($en + '\A1') -Name ProviderID -Value 'Deploy Authority' | Out-Null
    New-ItemProperty -Path ($en + '\A1') -Name EnrollmentState -Value 1 -PropertyType DWord | Out-Null
    Check ($null -eq (Get-IatManagedBy -Root $base)) 'Windows'' own enrolments: not managed'
    New-Item -Path ($en + '\B2') -Force | Out-Null
    New-ItemProperty -Path ($en + '\B2') -Name ProviderID -Value 'MS DM Server' | Out-Null
    New-ItemProperty -Path ($en + '\B2') -Name UPN -Value 'kari@example.no' | Out-Null
    New-ItemProperty -Path ($en + '\B2') -Name EnrollmentState -Value 1 -PropertyType DWord | Out-Null
    Check ((Get-IatManagedBy -Root $base) -eq 'Intune: example.no') 'an Intune enrolment: managed by its organisation'
    # the organisation's programs (1857A): Group Policy's AppMgmt, Intune's MSI list, Intune's Win32 count
    $o0 = Get-IatOrgRecords -Root $base
    Check ($o0.Codes.Count -eq 0 -and $o0.Names.Count -eq 0 -and $o0.Win32 -eq 0) 'no organisation records: nothing'
    $gp = $base + '\Microsoft\Windows\CurrentVersion\Group Policy\AppMgmt\{AAAA0000-0000-0000-0000-000000000001}'
    New-Item -Path $gp -Force | Out-Null
    New-ItemProperty -Path $gp -Name 'Deployment Name' -Value 'Company VPN client' | Out-Null
    New-ItemProperty -Path $gp -Name 'Product ID' -Value '{BBBB0000-0000-0000-0000-00000000000B}' | Out-Null
    New-Item -Path ($base + '\Microsoft\EnterpriseDesktopAppManagement\S-1-5-21-1-2-3-1001\MSI\{CCCC0000-0000-0000-0000-00000000000C}') -Force | Out-Null
    New-Item -Path ($base + '\Microsoft\IntuneManagementExtension\Win32Apps\00000000-0000-0000-0000-000000000000\0a1b2c3d-0000-0000-0000-000000000001_1') -Force | Out-Null
    New-Item -Path ($base + '\Microsoft\IntuneManagementExtension\Win32Apps\00000000-0000-0000-0000-000000000000\GRS') -Force | Out-Null
    $o1 = Get-IatOrgRecords -Root $base
    Check ($o1.Codes['bbbb0000-0000-0000-0000-00000000000b'] -eq 'Group Policy' -and $o1.Codes['cccc0000-0000-0000-0000-00000000000c'] -eq 'Intune' -and $o1.Names['company vpn client'] -eq 'Group Policy' -and $o1.Win32 -eq 1) 'organisation records: codes without braces, names, Win32 counted' ($o1 | Out-String)
    $ro = Resolve-IatPrograms -Programs @((P 'Company VPN client' '4.0' 'Example AS'), (P 'Accounting 2024' '2024.3' 'Example AS' '{CCCC0000-0000-0000-0000-00000000000C}'), (P 'Mp3tag v3.36.1' '3.36.1' 'Florian Heidenreich' 'Mp3tag')) -Table $table -Org $o1
    Check (@($ro.Organisation).Count -eq 2 -and -not @($ro.Rows | Where-Object { $_.name -in @('Company VPN client', 'Accounting 2024') }).Count -and @($ro.Rows | Where-Object { $_.name -like 'Mp3tag*' }).Count -eq 1) 'the organisation''s programs: by name and by code, out of the rows' ($ro.Organisation | Out-String)
    $ho = ConvertTo-IatHandoff -FromPc 'PC1' -Windows 'Windows 11 Pro' -Rows $ro.Rows -LeftOut $ro.LeftOut -When $when -Organisation $ro.Organisation
    $vpn = @($ho.organisation | Where-Object { $_.name -eq 'Company VPN client' })
    Check ($vpn.Count -eq 1 -and $vpn[0].publisher -eq 'Example AS' -and $vpn[0].was -eq '4.0' -and ((@($vpn[0].PSObject.Properties.Name) -join ',') -eq 'name,publisher,was')) 'organisation in the list: name, publisher, was'
} finally { Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue }
Check (-not (Test-Path -LiteralPath $base)) 'the scratch registry key is gone'
Check ((Expand-IatId 'Python.Python.{v2}' '3.12.10') -eq 'Python.Python.3.12') '{v2} from a three-part version'
Check ($null -eq (Expand-IatId 'Python.Python.{v2}' '3')) '{v2} with one part: no id'

# ---- 6. W11PPI's own reader (origin/main of a w11ppi checkout; never changed, only read with git show)
$w11 = $(if ($env:IANITOR_W11PPI) { $env:IANITOR_W11PPI } else { Join-Path (Split-Path -Parent $repo) 'w11ppi' })
$lib = $null
if (Test-Path -LiteralPath (Join-Path $w11 '.git')) {
    $wd = Join-Path $tmp 'w11ppi\Deploy'; New-Item -ItemType Directory -Path $wd -Force | Out-Null
    foreach ($n in @('Common.ps1', 'AppTransfer-Lib.ps1')) {
        $t = & git -C $w11 show ('origin/main:Deploy/' + $n) 2>$null
        if ($LASTEXITCODE -eq 0 -and $t) { [IO.File]::WriteAllText((Join-Path $wd $n), (($t -join "`r`n") + "`r`n"), (New-Object Text.UTF8Encoding $false)) }
    }
    if (Test-Path -LiteralPath (Join-Path $wd 'AppTransfer-Lib.ps1')) { $lib = $wd }
}
if (-not $lib) { Write-Host 'SKIP W11PPI''s reader: no w11ppi checkout with Deploy/AppTransfer-Lib.ps1 on origin/main beside this repo (IANITOR_W11PPI names one)' }
else {
    New-Item -ItemType Directory -Path (Join-Path $root 'ianitorpe') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $root 'ianitorpe\stick.id'), 'test')
    $rd = Join-Path $tmp 'read.ps1'
    $code = @'
param($Lib, $Root)
$ErrorActionPreference = 'Stop'
. (Join-Path $Lib 'Common.ps1'); . (Join-Path $Lib 'AppTransfer-Lib.ps1')
$f = @(Find-AppTransferHandoffs -Roots @($Root))
$s = Select-AppTransferHandoff $f
$p = Get-AppTransferPlan $s.Handoff $null
$cmd = [IO.File]::ReadAllText((Join-Path $s.Handoff.Folder 'Install these programs.cmd'))
'found=' + $f.Count + ';ok=' + $f[0].Ok + ';mode=' + $s.Mode + ';skipped=' + @($p.Skipped).Count + ';extra=' + @($p.Extra).Count + ';problems=' + @($p.Extra | Where-Object { $_.problem }).Count + ';nm=' + @($p.NotMatched).Count + ';org=' + @($p.Organisation).Count + ';cmd=' + ($cmd -ceq (Get-RunnerCmdText))
'@
    [IO.File]::WriteAllText($rd, $code)
    $res = Invoke-Hidden (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) ('-NoProfile -ExecutionPolicy Bypass -File "' + $rd + '" -Lib "' + $lib + '" -Root "' + $root + '"')
    $line = @($res.Out -split "`r?`n" | Where-Object { $_ -like 'found=*' })[0]
    $want = 'found=1;ok=True;mode=apply;skipped=0;extra=' + @($h1.packages).Count + ';problems=0;nm=' + @($h1.not_matched).Count + ';org=1;cmd=True'
    Check ($res.Code -eq 0 -and $line -eq $want) 'W11PPI''s reader (origin/main) accepts the hand-off: found, applied, nothing skipped, the installer found, the .cmd the same' ($line + ' / want ' + $want + ' ' + $res.Out)
}

# ---- 7. the windows draw, off screen (DrawToBitmap; New-IanitorForm keeps them off screen in test mode)
$at = Join-Path $own 'ianitor-apptransfer.ps1'
$png = Join-Path $tmp 'apptransfer.png'
$res = Invoke-Hidden (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) ('-NoProfile -ExecutionPolicy Bypass -File "' + $at + '" -RenderPng "' + $png + '"') @{ IANITOR_TEST_OFFSCREEN = '1' }
Check ($res.Code -eq 0 -and (Test-Path -LiteralPath $png)) 'App Transfer draws (-RenderPng)' $res.Out
if (Test-Path -LiteralPath $png) {
    Add-Type -AssemblyName System.Drawing
    $img = [System.Drawing.Image]::FromFile($png); $ht = $img.Height; $img.Dispose()
    Check ($ht -gt 500) 'its picture is tall enough to hold the list' ([string]$ht)
    if ($env:IANITOR_KEEP_PNG) { Copy-Item -LiteralPath $png -Destination $env:IANITOR_KEEP_PNG -Force }
}
$kf = Join-Path $own 'ianitor-keyfinder.ps1'
$kft = [IO.File]::ReadAllText($kf)
Check (-not ($kft -cmatch 'programs\.json|IanitorAppMover|IanitorAppTransfer|\[string\]\$Programs')) 'Licence transfer is keys and the record again (no programs file, no app mover)'
$png2 = Join-Path $tmp 'keyfinder.png'
$res = Invoke-Hidden (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) ('-NoProfile -ExecutionPolicy Bypass -File "' + $kf + '" -RenderPng "' + $png2 + '"') @{ IANITOR_TEST_OFFSCREEN = '1' }
Check ($res.Code -eq 0 -and (Test-Path -LiteralPath $png2)) 'Licence transfer still draws' $res.Out
$menu = [IO.File]::ReadAllText((Join-Path $repo 'pe\panel\ianitor-menu.ps1'))
Check ($menu -match "'apptransfer'\s*=\s*\(New-OwnTool 'App Transfer' 'ianitor-apptransfer\.ps1'" -and -not ($menu -match "'apptransfer'[^\r\n]*Planned")) 'the menu tile starts App Transfer (not planned any more)'
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
Check (-not (Test-Path -LiteralPath $tmp)) 'the temp folder is gone'

Write-Host ''
Write-Host ('{0} failure(s)' -f $script:fails)
exit $script:fails
