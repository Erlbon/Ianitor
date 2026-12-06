<#
  check.ps1 - tests for the Ianitor builder files. Writes only under -Work (a scratch folder you give it).
    powershell -File check.ps1 -Work <scratch folder> -CatalogCab <products.cab> [-ServeFile <file to serve>]
  - parse + ASCII check of every builder file
  - the WHOLE repo (216A, 1 Dec 2026): every .ps1 parses and is ASCII, every .cmd is ASCII, and no file git would
    commit names a private path (a PC's C:\Temp / C:\Dev / C:\Users folder, the home server, a share address)
  - the manifest's stick/web parts are well formed
  - every GPL/LGPL tool has its source beside it (1317A); Effigi's source entry, SOURCE.txt and BUILD.txt
  - engine protocol parsing, settings round trip, ADK install lines
  - the real Media Creation Tool cab: unpack, read, pick the en-us and nb-no ESDs
  - Save-IbDownload against a local http server: right hash = saved; wrong hash = refused, no file left
  Prints OK/FAIL per case; exit code = number of failures. ASCII only. Lives in <repo>\tests\builder.
#>
param([Parameter(Mandatory)][string]$Work, [string]$CatalogCab, [string]$ServeFile)
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)   # the repo root
. (Join-Path $here 'IanitorBuild.ps1')
$fails = 0
function Check([string]$Name, [bool]$Ok, [string]$Got) {
    if ($Ok) { Write-Host ('OK   ' + $Name) } else { Write-Host ('FAIL ' + $Name + '  got: ' + $Got); $script:fails++ }
}
$Work = (New-Item -ItemType Directory -Force -Path $Work).FullName   # full path: the cases below compare paths with it
# a build PC's folders (C:\Temp, C:\Dev, a real C:\Users\<name>), the home server, a share address. Allowed: X: (the
# PE's own drive), another drive's Users folder (a target in examples), Windows' own Default/Public profiles and the
# made-up test users (alice, bob, anna, Oyvind).
$privatePath = '(?i)\b[A-W]:(?>\\{1,2})(Temp|Dev)\\|\bC:(?>\\{1,2})Users(?>\\{1,2})(?!(Default|Public|alice|bob|anna|Oyvind)\\)|homeserver|\\\\\d+\.\d+\.\d+\.\d+'   # 296: JSON doubles backslashes

foreach ($f in @('IanitorBuild.ps1', 'IanitorPe.ps1', 'Build-Ianitor.ps1', 'pe\w11ppi-start.cmd', 'ianitor-builder.ps1', 'tests\builder\fake-tool.ps1', 'tests\builder\check.ps1', 'tests\builder\compare-python.ps1', 'Start-Builder.cmd', 'Start-Builder.ps1', 'Update-IanitorStick.ps1', 'tools-manifest.json', 'README.md', 'LICENSE', '.gitignore')) {
    $p = Join-Path $here $f
    if (-not (Test-Path -LiteralPath $p)) { Check ('exists ' + $f) $false 'missing'; continue }
    $t = [IO.File]::ReadAllText($p)
    Check ('ASCII ' + $f) (-not ($t -match '[^\x00-\x7F]')) 'non-ASCII characters'
    if ($f -like '*.ps1') { $e = $null; [void][System.Management.Automation.Language.Parser]::ParseInput($t, [ref]$null, [ref]$e); Check ('parses ' + $f) ($e.Count -eq 0) ($(if ($e.Count) { $e[0].Message } else { '' })) }
}

# the whole repo: the files git would commit (tracked + untracked, minus .gitignore), else every file but .git\
$files = @()
if ((Test-Path -LiteralPath (Join-Path $here '.git')) -and (Get-Command git -ErrorAction SilentlyContinue)) {
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $files = @(& git -C $here -c core.quotepath=off ls-files --cached --others --exclude-standard 2>$null | ForEach-Object { $_ -replace '/', '\' })
    $ErrorActionPreference = $eap
}
if (-not $files.Count) { $files = @(Get-ChildItem -LiteralPath $here -Recurse -File | Where-Object { $_.FullName -notmatch '\\\.git\\' } | ForEach-Object { $_.FullName.Substring($here.Length + 1) }) }
$text = '\.(ps1|psm1|cmd|bat|py|md|json|txt|xml|qss|conf|hdb|reg|ini|html|csv)$|^(LICENSE|COPYING|\.gitignore)$|\\(LICENSE|COPYING)$'
$bad = @{ parse = @(); ascii = @(); private = @() }
$nPs = 0
foreach ($f in $files) {
    $p = Join-Path $here $f
    if (-not (Test-Path -LiteralPath $p)) { continue }
    if ($f -notmatch $text) { continue }
    $t = [IO.File]::ReadAllText($p)
    if ($f -match '\.(ps1|cmd)$') {
        if ($t -match '[^\x00-\x7F]') { $bad.ascii += $f }
        if ($f -like '*.ps1') {
            $nPs++
            $e = $null; [void][System.Management.Automation.Language.Parser]::ParseInput($t, [ref]$null, [ref]$e)
            if ($e.Count) { $bad.parse += ($f + ' (' + $e[0].Message + ', line ' + $e[0].Extent.StartLineNumber + ')') }
        }
    }
    # release-ready: no paths of anyone's PC or home server. This file holds the pattern itself, so it is left out.
    if ($f -ne 'tests\builder\check.ps1' -and $t -match $privatePath) { $bad.private += ($f + ' (' + $Matches[0] + ')') }
}
Check ('whole repo: ' + $files.Count + ' files, ' + $nPs + ' .ps1 all parse') ($bad.parse.Count -eq 0) ($bad.parse -join '; ')
Check 'whole repo: every .ps1 and .cmd is ASCII' ($bad.ascii.Count -eq 0) ($bad.ascii -join '; ')
Check 'whole repo: no private paths in any file git would commit' ($bad.private.Count -eq 0) ($bad.private -join '; ')

$p = ConvertFrom-IbLine 'IANITOR-STAGE 3 6 unsafe Adding the Wi-Fi stack'
Check 'protocol stage' ($p.Kind -eq 'stage' -and $p.N -eq 3 -and $p.Of -eq 6 -and -not $p.Safe -and $p.Text -eq 'Adding the Wi-Fi stack') ($p | Out-String)
$p = ConvertFrom-IbLine 'IANITOR-PCT 140'; Check 'protocol pct capped' ($p.Kind -eq 'pct' -and $p.Pct -eq 100) ([string]$p.Pct)
$p = ConvertFrom-IbLine 'IANITOR-RESULT warn left out: x'; Check 'protocol result' ($p.Kind -eq 'result' -and $p.Result -eq 'warn' -and $p.Text -eq 'left out: x') ($p | Out-String)
$p = ConvertFrom-IbLine 'Deployment Image Servicing 50%'; Check 'protocol raw' ($p.Kind -eq 'raw') $p.Kind

$s = New-IbSettings 'R'; $s.WorkDir = $Work; $s.Tools['macrorit'] = $true
$sp = Join-Path $Work 'settings.json'; Save-IbSettings $s $sp
$r = Read-IbSettings $sp 'R2'
Check 'settings round trip' ($r.WorkDir -eq $Work -and $r.Tools['macrorit'] -eq $true -and $r.RepoRoot -eq 'R2' -and $r.Source.Kind -eq 'download') ($r | ConvertTo-Json -Depth 4)
# an older settings file (no Options, Source without Language) still gets every new default
$old = Join-Path $Work 'old.json'
[IO.File]::WriteAllText($old, '{"SchemaVersion":1,"WorkDir":"W","Source":{"Kind":"file","Path":"P"}}', (New-Object System.Text.UTF8Encoding($false)))
$r = Read-IbSettings $old 'R'
Check 'old settings get new defaults' ($r.Source.Kind -eq 'file' -and $r.Source.Language -eq 'en-us' -and $r.Options.Contains('NoWifi') -and $r.ToolPaths -ne $null) ($r | ConvertTo-Json -Depth 4)

$a = Get-IbAdkInstallArgs 'pinget' 'Microsoft.WindowsADK'
Check 'pinget args (no source-agreements flag)' (($a -join ' ') -eq 'install --id Microsoft.WindowsADK --exact --version 10.1.26100.9457 --silent --accept-package-agreements') ($a -join ' ')
$a = Get-IbAdkInstallArgs 'winget' 'Microsoft.WindowsADK.WinPEAddon'
Check 'winget args' (($a -join ' ') -match '--accept-source-agreements' -and ($a -join ' ') -match 'WinPEAddon') ($a -join ' ')

$man = Read-IbManifest (Join-Path $here 'tools-manifest.json')
Check 'manifest read' ($man.Count -ge 5 -and @($man | Where-Object { $_.required }).Count -ge 1) ([string]$man.Count)
Check 'closed tools off by default' (@($man | Where-Object { $_.closed -and $_.default }).Count -eq 0) 'a closed tool is on'
$placed = @($man | Where-Object { -not $_.helper -and ($_.pe -or $_.stick -or $_.web) })
Check 'every tool has one place (pe, stick or web)' ($placed.Count -eq @($man | Where-Object { -not $_.helper }).Count -and @($man | Where-Object { @($_.pe, $_.stick, $_.web | Where-Object { $_ }).Count -gt 1 }).Count -eq 0) 'a tool with no place or two'
Check 'stick parts are relative ianitorpe\ folders' (@($man | Where-Object { $_.stick -and -not ([string]$_.stick -match '^ianitorpe\\[A-Za-z0-9\\.\-]+$') }).Count -eq 0) 'bad stick folder'
Check 'the four 212A parts are in the manifest' (@('peroxide-engine', 'peroxide-source', 'clamav', 'clamav-source', 'lhm' | Where-Object { $i = $_; -not @($man | Where-Object { $_.id -eq $i }).Count }).Count -eq 0) 'missing'
Check 'pinned tools have 64-hex sha256' (@($man | Where-Object { $_.url -and -not ($_.sha256 -match '^[0-9a-f]{64}$') }).Count -eq 0) 'bad hash'
# 1708A / erbo2 job 3 (6 Dec 2026): a user builds from downloads only, so every tool that is on by default (and every
# required one) has a pinned https download. A tool left out here must be named in this list, with why, and is printed
# on every run, so the gap is never silent.
$noUrlKnown = @{}   # 6 Dec 2026: empty; testdisk-source got its zip on tools-2026-12-05
$noUrl = @($man | Where-Object { -not $_.helper -and ($_.required -or $_.default) -and -not ($_.url -and ([string]$_.url).StartsWith('https://') -and $_.sha256 -and [int64]$_.size -gt 0) } | ForEach-Object { $_.id })
$noUrlOpen = @($noUrl | Where-Object { -not $noUrlKnown.ContainsKey($_) })
Check 'every default or required tool has a pinned https download (url, sha256, size)' ($noUrlOpen.Count -eq 0) ($noUrlOpen -join ', ')
foreach ($k in @($noUrl | Where-Object { $noUrlKnown.ContainsKey($_) })) { Write-Host ('KNOWN no download: ' + $k + ' (' + $noUrlKnown[$k] + ')') }

# ---- 1317A (4 Dec 2026): every GPL or LGPL tool that ships has its source with it (or says how it is covered)
$badPin = @(foreach ($t in @($man | Where-Object { $_.pin })) { foreach ($n in @($t.pin.Keys)) { if (-not ([string]$t.pin[$n] -match '^[0-9a-f]{64}$')) { $t.id + ':' + $n } } })
Check 'file pins are 64-hex sha256' ($badPin.Count -eq 0) ($badPin -join ', ')
$orphan = @($man | Where-Object { $s = $_.sourceOf; $s -and -not @($man | Where-Object { $_.id -eq $s }).Count } | ForEach-Object { $_.id })
Check 'every source entry names a tool in the manifest' ($orphan.Count -eq 0) ($orphan -join ', ')
$gaps = @(Get-IbGplGaps $man $null)
$open = @($gaps | Where-Object { -not $_.Known })
Check 'every GPL/LGPL tool has its source (sourceOf entry or gplSource)' ($open.Count -eq 0) (($open | ForEach-Object { $_.Id }) -join ', ')
foreach ($g in @($gaps | Where-Object { $_.Known })) { Write-Host ('KNOWN GPL gap: ' + $g.Id + ' (' + $g.Known + ')') }
$fakeMan = @(
    [ordered]@{ id = 'a'; name = 'A'; licence = 'GPL-2.0' },
    [ordered]@{ id = 'a-src'; name = 'A src'; licence = 'GPL-2.0'; sourceOf = 'a' },
    [ordered]@{ id = 'b'; name = 'B'; licence = 'LGPL-2.1 (+ x)' },
    [ordered]@{ id = 'c'; name = 'C'; licence = 'MPL-2.0 (C), GPL-2.0 (part)'; gplGap = 'later' },
    [ordered]@{ id = 'd'; name = 'D'; licence = 'MIT' },
    [ordered]@{ id = 'e'; name = 'E'; licence = 'GPL-3.0'; gplSource = 'own' },
    [ordered]@{ id = 'h'; name = 'H'; licence = 'GPL-2.0'; helper = $true })
$fg = @(Get-IbGplGaps $fakeMan $null)
Check 'GPL gaps: LGPL and mixed licences count, MIT, own and helpers do not' ((($fg | ForEach-Object { $_.Id }) -join ',') -eq 'b,c' -and @($fg | Where-Object { $_.Known }).Count -eq 1) (($fg | ForEach-Object { $_.Id + '=' + $_.Known }) -join ',')
$fg2 = @(Get-IbGplGaps $fakeMan @('a', 'd'))
Check 'GPL gaps in a build: a tool whose source entry is left out is a gap' ((($fg2 | ForEach-Object { $_.Id }) -join ',') -eq 'a') (($fg2 | ForEach-Object { $_.Id }) -join ',')
Check 'GPL gaps in a build: tool and source both in = no gap' (@(Get-IbGplGaps $fakeMan @('a', 'a-src')).Count -eq 0) 'gap'
# 1358B (4 Dec 2026): the GPL source follows one switch, "Include the GPL source (for a stick you give away)", off by default
$gs = New-IbSettings 'R'; $srcT = [ordered]@{ id = 'a-src'; name = 'A src'; sourceOf = 'a'; default = $true }
$gs.Tools['a-src'] = $true; $gs.ToolPaths['a-src'] = 'C:\x'
Check 'give-away: off by default in new settings' ($gs.Options.Contains('GiveAway') -and -not $gs.Options.GiveAway) 'on or missing'
Check 'give-away off: a source is not wanted, whatever its tick' (-not (Test-IbToolWanted $srcT $gs)) 'wanted'
$gp = @(Get-IbToolPlan @($srcT) $gs)[0]
Check 'give-away off: the plan keeps the source here, even from a local folder' ($gp -and -not $gp.In -and $gp.Why -eq 'source kept here') ($gp | ConvertTo-Json -Compress)
$gt = Format-IbToolPlan @($gp)
Check 'give-away off: the plan says so in one sentence, not as a left-out tool' ($gt -match 'GPL source stays here' -and $gt -notmatch 'Left out') $gt
$gs.Options.GiveAway = $true
Check 'give-away on: the source is wanted' (Test-IbToolWanted $srcT $gs) 'not wanted'
$gp = @(Get-IbToolPlan @($srcT) $gs)[0]
Check 'give-away on: the plan takes the source (local folder)' ($gp -and $gp.In) ($gp | ConvertTo-Json -Compress)
Check 'give-away: an older settings file without the switch = off' (-not (Test-IbGiveAway ([ordered]@{ Options = [ordered]@{ NoWifi = $false } }))) 'on'
$pd = Join-Path $Work 'pins'; New-Item -ItemType Directory -Force -Path $pd | Out-Null
[IO.File]::WriteAllText((Join-Path $pd 'x.txt'), 'x')
$px = (Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $pd 'x.txt')).Hash.ToLowerInvariant()
Check 'pins: right file = no problem' (@(Get-IbPinProblems $pd ([ordered]@{ 'x.txt' = $px })).Count -eq 0) 'problem'
$pp = @(Get-IbPinProblems $pd ([ordered]@{ 'x.txt' = ('0' * 64); 'y.txt' = $px }))
Check 'pins: changed and missing files are named' ($pp.Count -eq 2 -and $pp[0] -match 'another SHA-256' -and $pp[1] -match 'y.txt missing') ($pp -join '; ')
# Effigi (1310A-1316A): the source entry, SOURCE.txt and BUILD.txt, which names every pinned source file
$es = @($man | Where-Object { $_.id -eq 'effigi-source' })[0]
Check 'effigi-source: the source of effigi-tools, on the stick, pinned' ($es -and $es.sourceOf -eq 'effigi-tools' -and $es.stick -eq 'ianitorpe\effigi\source' -and @($es.pin.Keys).Count -ge 6) 'missing or wrong'
$bt = Join-Path $here 'effigi\source\BUILD.txt'
$btText = $(if (Test-Path -LiteralPath $bt) { [IO.File]::ReadAllText($bt) } else { '' })
$unnamed = @($(if ($es) { @($es.pin.Keys) | Where-Object { $btText.IndexOf($_) -lt 0 } }))
Check 'effigi BUILD.txt names every pinned source file' ($btText -and $unnamed.Count -eq 0) ($unnamed -join ', ')
$stx = Join-Path $here 'effigi\licenses\SOURCE.txt'
Check 'effigi licences: SOURCE.txt says where the source is' ((Test-Path -LiteralPath $stx) -and [IO.File]::ReadAllText($stx) -match 'ianitorpe\\effigi\\source') 'missing'
$patches = @(Get-ChildItem -LiteralPath (Join-Path $here 'effigi\source\patches') -Filter *.patch -ErrorAction SilentlyContinue)
Check 'effigi source: our patches are in the repo' ($patches.Count -ge 2) ([string]$patches.Count)

if ($CatalogCab) {
    $xml = Expand-IbCab $CatalogCab (Join-Path $Work 'catalog')
    $cat = @(Read-IbCatalog $xml)
    Check 'catalog read' ($cat.Count -gt 50) ([string]$cat.Count)
    $e = Select-IbEsd $cat 'en-us'
    Check 'en-us consumer x64' ($e -and $e.Kind -eq 'consumer' -and $e.Arch -eq 'x64' -and $e.Sha1 -match '^[0-9a-f]{40}$' -and $e.Url -match '^https?://') ($e | Out-String)
    $nb = Select-IbEsd $cat 'nb-no'
    Check 'nb-no picked' ($nb -and $nb.Language -eq 'nb-no') ($(if ($nb) { $nb.Language } else { 'none' }))
    $zz = Select-IbEsd $cat 'xx-xx'
    Check 'unknown language falls back to en-us' ($zz -and $zz.Language -eq 'en-us') ($(if ($zz) { $zz.Language } else { 'none' }))
    $langs = Get-IbLanguages $cat
    Check 'languages listed' ($langs.Count -ge 30) ([string]$langs.Count)
    Check 'no product keys in the entries' (@($cat | Where-Object { $_.Contains('Key') }).Count -eq 0) 'Key present'
    Write-Host ('     (' + $cat.Count + ' ESDs, ' + $langs.Count + ' languages; en-us = ' + $e.Name + ', ' + (Format-IbSize $e.Size) + ')')
}

# ---- 272 / 287 / 252 / 251 / 302 / 303 / 286: settings checks, stick checks, the tool plan, the keyboard list
$err = ''; try { [void](Read-IbSettings (Join-Path $Work 'no-such-settings.json') 'R' -MustExist) } catch { $err = $_.Exception.Message }
Check 'a missing settings file is refused (-MustExist)' ($err -match 'not there') $err
$noWork = Join-Path $Work 'nowork.json'; [IO.File]::WriteAllText($noWork, '{"SchemaVersion":1}', (New-Object System.Text.UTF8Encoding($false)))
$err = ''; try { [void](Read-IbSettings $noWork 'R' -MustExist) } catch { $err = $_.Exception.Message }
Check 'a settings file with no WorkDir is refused (-MustExist)' ($err -match 'no WorkDir') $err
$s = New-IbSettings 'R'; $s.Output.IsoName = 'x" & calc & ".iso'
Check 'a quote in IsoName is refused' (@(Test-IbSettingsValues $s).Count -eq 1) (@(Test-IbSettingsValues $s) -join '; ')
$s = New-IbSettings 'R'; $s.Output.Stick = [ordered]@{ Number = 2; Letter = 'E: & x' }
Check 'a stick letter that is not one letter is refused' (@(Test-IbSettingsValues $s).Count -eq 1) (@(Test-IbSettingsValues $s) -join '; ')
$s = New-IbSettings 'R'; Check 'the default settings pass the value check' (@(Test-IbSettingsValues $s).Count -eq 0) (@(Test-IbSettingsValues $s) -join '; ')
$s = New-IbSettings 'R'; $s.WorkDir = 'E:\IanitorBuild'; $s.OutputDir = 'D:\out'; $s.Source.Kind = 'file'; $s.Source.Path = 'e:\win\install.esd'
$sp2 = @(Get-IbStickProblems $s 'E')
Check 'work folder and Windows image on the stick letter are refused' ($sp2.Count -eq 2) ($sp2 -join '; ')
Check 'nothing on another letter' (@(Get-IbStickProblems $s 'F').Count -eq 0) 'flagged'
Check 'a share path is never on a letter' (-not (Test-IbPathOnLetter '\\server\share\x' 'E')) 'true'
$now = Test-IbStickNow ([ordered]@{ Number = 987; Serial = ''; Name = 'x'; Size = 1; Letter = 'E' })
Check 'a stick that is gone is refused before writing' (-not $now.Ok -and $now.Why -match 'gone') $now.Why
$s = New-IbSettings 'R'; $s.Tools['macrorit'] = $false; $s.ToolPaths['rodape'] = 'C:\fake'
$tp = @(Get-IbToolPlan $man $s)
$rd = @($tp | Where-Object { $_.Id -eq 'rodape' })[0]; $dm = @($tp | Where-Object { $_.Id -eq 'macrorit' })[0]
Check 'tool plan: a local build is in, an unticked tool is out' ($rd.In -and $rd.Why -eq 'your local build' -and -not $dm.In -and $dm.Why -eq 'not ticked') ((Format-IbToolPlan $tp))
Check 'tool plan line names what is left out' ((Format-IbToolPlan $tp) -match 'Left out: .*Macrorit Partition Expert.*not ticked') (Format-IbToolPlan $tp)
$kb = @(Get-IbKeyboards (Join-Path $here 'pe\panel\ianitor-menu.ps1'))
Check 'the panel keyboard list is read (8 layouts, no first)' ($kb.Count -eq 8 -and $kb[0].Id -eq 'no' -and $kb[0].Code -eq '0414:00000414') ([string]$kb.Count)
$err = ''; try { Save-IbDownload 'http://127.0.0.1:1/x' (Join-Path $Work 'dl\nohash.bin') 'not-a-hash' 0 } catch { $err = $_.Exception.Message }
Check 'a hash that is not 40 or 64 hex is refused' ($err -match 'not a SHA-1 or SHA-256') $err
Check 'host check: https microsoft.com is ok, http or another host is not' ((Test-IbHostOk ([Uri]'https://download.microsoft.com/x.cab') $IbMicrosoftHost) -and -not (Test-IbHostOk ([Uri]'http://download.microsoft.com/x.cab') $IbMicrosoftHost) -and -not (Test-IbHostOk ([Uri]'https://microsoft.com.evil.example/x') $IbMicrosoftHost)) 'wrong'

# ---- 250 / 272: the builder refuses its test switches without a fake engine and a scratch settings file (exits before
# any window; -TestFacts keeps the error box away)
$bld = Join-Path $here 'ianitor-builder.ps1'
$facts = Join-Path $PSScriptRoot 'facts-ready.json'
$eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
$o = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $bld -AutoBuild -TestConfirm -TestFacts $facts -SettingsPath (Join-Path $Work 'b.json') 2>&1 | Out-String
$c1 = $LASTEXITCODE
$o2 = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $bld -TestTool (Join-Path $PSScriptRoot 'fake-tool.ps1') -TestFacts $facts 2>&1 | Out-String
$c2 = $LASTEXITCODE
$ErrorActionPreference = $eap
Check 'builder: -AutoBuild -TestConfirm without -TestTool is refused' ($c1 -ne 0 -and $o -match 'need -TestTool') ($o.Trim())
Check 'builder: -TestTool without -SettingsPath is refused' ($c2 -ne 0 -and $o2 -match 'need -SettingsPath') ($o2.Trim())

# ---- 272 / 296: the engine refuses a missing settings file, and -Plan against a scratch settings file writes only there
$eng = Join-Path $here 'Build-Ianitor.ps1'
$sysBuild = Join-Path $env:SystemDrive 'IanitorBuild'; $hadSysBuild = Test-Path -LiteralPath $sysBuild
$eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
$o = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $eng -Settings (Join-Path $Work 'no-such-settings.json') -Plan 2>&1 | Out-String
$c1 = $LASTEXITCODE; $ErrorActionPreference = $eap
Check 'engine: a missing settings file stops it (no C:\IanitorBuild fallback)' ($c1 -eq 1 -and $o -match 'IANITOR-RESULT fail Not started' -and ((Test-Path -LiteralPath $sysBuild) -eq $hadSysBuild)) ($o.Trim())
if ((Find-IbAdk).PeFound) {
    $pc = Join-Path $Work 'plan-case'
    if (Test-Path -LiteralPath $pc) { Remove-Item -LiteralPath $pc -Recurse -Force }
    foreach ($d in @('rodape', '7zip', 'clamav')) { New-Item -ItemType Directory -Force -Path (Join-Path $pc $d) | Out-Null }
    foreach ($f in @('rodape\Roda.exe', '7zip\7z.exe', 'clamav\freshclam.exe', 'install.wim')) { [IO.File]::WriteAllText((Join-Path $pc $f), '') }
    $ps = New-IbSettings $here
    $ps.WorkDir = Join-Path $pc 'work'; $ps.OutputDir = Join-Path $pc 'out'
    $ps.Source.Kind = 'file'; $ps.Source.Path = Join-Path $pc 'install.wim'
    $ps.Tools['clamav'] = $true
    $ps.ToolPaths['rodape'] = Join-Path $pc 'rodape'; $ps.ToolPaths['7zip'] = Join-Path $pc '7zip'; $ps.ToolPaths['clamav'] = Join-Path $pc 'clamav'
    $ps.Keyboard = 'de'; $ps.TimeZone = 'GMT Standard Time'; $ps.Output.BootSigning = '2023'
    $psFile = Join-Path $pc 'settings.json'; Save-IbSettings $ps $psFile
    $before = @(Get-ChildItem -LiteralPath $here -Recurse -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.FullName -notlike ($Work + '*') -and $_.FullName -notmatch '\\\.git\\' }).Count
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $o = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $eng -Settings $psFile -Plan 2>&1 | Out-String
    $c1 = $LASTEXITCODE; $ErrorActionPreference = $eap
    $after = @(Get-ChildItem -LiteralPath $here -Recurse -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.FullName -notlike ($Work + '*') -and $_.FullName -notmatch '\\\.git\\' }).Count
    $res = @($o -split "`r?`n" | Where-Object { $_ -match '^IANITOR-RESULT' })[-1]
    Check 'engine -Plan with a scratch settings file: exit 0, not failed' ($c1 -eq 0 -and $res -match '^IANITOR-RESULT (ok|warn)') ([string]$res)
    Check 'engine -Plan: nothing written in the repo, nothing in C:\IanitorBuild' ($before -eq $after -and ((Test-Path -LiteralPath $sysBuild) -eq $hadSysBuild)) ('repo files ' + $before + ' -> ' + $after)
    $pl = Join-Path $ps.WorkDir 'plan'
    Check 'engine -Plan: stick.id, keyboard.txt and the contents list are staged' ((Test-Path -LiteralPath (Join-Path $pl 'stick\ianitorpe\stick.id')) -and ([IO.File]::ReadAllText((Join-Path $pl 'stick\ianitorpe\keyboard.txt')) -match '(?m)^de\r?$') -and (Test-Path -LiteralPath (Join-Path $pl 'stick\ianitorpe\whats-on-this-stick.txt'))) 'missing'
    Check 'engine -Plan: no override in a user build, /bootex for 2023 signing, paths only as variables' ((-not ([IO.File]::ReadAllText((Join-Path $pl 'winpeshl.ini')) -match 'override')) -and ([IO.File]::ReadAllText((Join-Path $pl 'makemedia-run.cmd')) -match '/bootex "%IB_PE%" "%IB_ISO%"')) 'wrong'
    Check 'engine -Plan: menu entries start through the windowless launcher' (([IO.File]::ReadAllText((Join-Path $pl 'AppConfig.xml')) -match 'Programs') -and (Test-Path -LiteralPath (Join-Path $pl 'ianitor-run.vbs'))) 'no launcher'
} else { Write-Host 'SKIP engine -Plan case (no Windows ADK with the PE add-on on this PC)' }

# ---- the hash test always runs (296): with no -ServeFile, a small file of this repo is served
if (-not $ServeFile -and (Get-Command python -ErrorAction SilentlyContinue)) { $ServeFile = Join-Path $here 'LICENSE' }
if (-not $ServeFile) { Write-Host 'SKIP download tests (no python for the local http server)' }
if ($ServeFile) {
    $port = 0; foreach ($q in 8771..8790) { if (-not (Get-NetTCPConnection -LocalPort $q -ErrorAction SilentlyContinue)) { $port = $q; break } }
    $dir = Split-Path -Parent $ServeFile; $name = Split-Path -Leaf $ServeFile
    $srv = Start-Process -FilePath 'python' -ArgumentList @('-I', '-m', 'http.server', [string]$port, '--bind', '127.0.0.1', '--directory', ('"' + $dir + '"')) -PassThru -WindowStyle Hidden
    try {
        Start-Sleep -Seconds 2
        $url = 'http://127.0.0.1:' + $port + '/' + $name
        $good = (Get-FileHash -LiteralPath $ServeFile -Algorithm SHA256).Hash.ToLowerInvariant()
        $size = (Get-Item -LiteralPath $ServeFile).Length
        $to = Join-Path $Work ('dl\' + $name)
        Save-IbDownload $url $to $good $size
        Check 'download, right hash' ((Test-Path -LiteralPath $to) -and -not (Test-Path -LiteralPath ($to + '.part'))) 'not saved'
        Save-IbDownload $url $to $good $size
        Check 'second download skipped (hash already right)' (Test-Path -LiteralPath $to) 'gone'
        $to2 = Join-Path $Work ('dl\bad-' + $name); $err = ''
        try { Save-IbDownload $url $to2 ('0' * 64) $size } catch { $err = $_.Exception.Message }
        Check 'download, wrong hash refused' ($err -match 'arrived damaged or changed' -and -not (Test-Path -LiteralPath $to2) -and -not (Test-Path -LiteralPath ($to2 + '.part'))) $err
        $err = ''
        try { Save-IbDownload $url (Join-Path $Work 'dl\size.bin') $good ($size + 1) } catch { $err = $_.Exception.Message }
        Check 'download, wrong size refused' ($err -match 'different size than expected') $err
        $err = ''; $to3 = Join-Path $Work ('dl\host-' + $name)
        try { Save-IbDownload $url $to3 '' 0 $IbMicrosoftHost } catch { $err = $_.Exception.Message }
        Check 'download, not from Microsoft over https: refused, nothing kept' ($err -match 'did not lead to Microsoft' -and -not (Test-Path -LiteralPath $to3)) $err
    } finally { try { Stop-Process -Id $srv.Id -Force } catch { } }
}

# ---- the version (Redactor scheme, Erlend 5 Dec 2026: date + that day's release number; numbers only on releases)
$d5 = [datetime]'2026-12-05'
Check 'version: first one' ((Get-IbNextVersion '' $d5) -eq '2026-12-05#01') (Get-IbNextVersion '' $d5)
Check 'version: same day counts up' ((Get-IbNextVersion '2026-12-05#01' $d5) -eq '2026-12-05#02') (Get-IbNextVersion '2026-12-05#01' $d5)
Check 'version: new day starts at 01' ((Get-IbNextVersion '2026-12-04#07' $d5) -eq '2026-12-05#01') (Get-IbNextVersion '2026-12-04#07' $d5)
Check 'version: never older (clock behind)' ((Get-IbNextVersion '2026-12-06#03' $d5) -eq '2026-12-06#04') (Get-IbNextVersion '2026-12-06#03' $d5)
Check 'version: tag form' ((ConvertTo-IbTag '2026-12-05#01') -eq 'v2026-12-05-01') (ConvertTo-IbTag '2026-12-05#01')
$err = ''; try { ConvertTo-IbTag '2026-12-05' | Out-Null } catch { $err = $_.Exception.Message }
Check 'version: bad form refused' ($err -match 'Not an Ianitor version') $err
$line = Format-IbBuildLine 'Ianitor 2026-12-05#01' ([datetime]'2026-12-05 14:30') '10.1.26100.9457'
Check 'version: build line' ($line -eq ('Ianitor 2026-12-05#01  ' + [char]0x00B7 + '  build 2026-12-05 14:30  ' + [char]0x00B7 + '  WinPE 10.1.26100.9457')) $line
$vr = Join-Path $Work 'version-repo'
if (Test-Path -LiteralPath $vr) { Remove-Item -LiteralPath $vr -Recurse -Force }
New-Item -ItemType Directory -Force -Path $vr | Out-Null
Check 'version: no VERSION file = development build' ((Get-IbVersionLabel $vr) -eq 'development build') (Get-IbVersionLabel $vr)
[IO.File]::WriteAllText((Join-Path $vr 'VERSION'), "2026-12-05#01`n")
Check 'version: VERSION without git (a release zip) = the version' ((Get-IbVersionLabel $vr) -eq 'Ianitor 2026-12-05#01') (Get-IbVersionLabel $vr)
if (Get-Command git -ErrorAction SilentlyContinue) {
    # Under a git hook (pre-push) GIT_DIR and friends are set and would send these commands to the REAL repo
    # (it made core.bare=true and clashed with the real release tag). Clear them for this block only.
    $gitVars = @{}
    foreach ($gv in @('GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE', 'GIT_OBJECT_DIRECTORY', 'GIT_COMMON_DIR', 'GIT_PREFIX')) {
        $gitVars[$gv] = [Environment]::GetEnvironmentVariable($gv)
        [Environment]::SetEnvironmentVariable($gv, $null)
    }
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    & git -C $vr init -q 2>$null; & git -C $vr -c user.name=t -c user.email=t@example.invalid add VERSION 2>$null
    & git -C $vr -c user.name=t -c user.email=t@example.invalid commit -q -m r 2>$null
    $ErrorActionPreference = $eap
    Check 'version: git, no tag = development build' ((Get-IbVersionLabel $vr) -eq 'development build') (Get-IbVersionLabel $vr)
    & git -C $vr tag v2026-12-05-01 2>$null
    Check 'version: git, at the tag = the version' ((Get-IbVersionLabel $vr) -eq 'Ianitor 2026-12-05#01') (Get-IbVersionLabel $vr)
    [IO.File]::WriteAllText((Join-Path $vr 'VERSION'), "2026-12-05#01`nchanged`n")
    Check 'version: git, at the tag but changed = development build' ((Get-IbVersionLabel $vr) -eq 'development build') (Get-IbVersionLabel $vr)
    foreach ($gv in $gitVars.Keys) { [Environment]::SetEnvironmentVariable($gv, $gitVars[$gv]) }
} else { Write-Host 'SKIP version git cases (no git)' }

Write-Host ('failures: ' + $fails)
exit $fails
