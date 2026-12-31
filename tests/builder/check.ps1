<#
  check.ps1 - tests for the Ianitor builder files. Writes only under -Work (a scratch folder you give it).
    powershell -File check.ps1 -Work <scratch folder> -CatalogCab <products.cab> [-ServeFile <file to serve>]
  - parse + ASCII check of every builder file
  - the WHOLE repo (216A, 1 Dec 2026): every .ps1 parses and is ASCII, every .cmd is ASCII, and no file git would
    commit names a private path (a PC's C:\Temp / C:\Dev / C:\Users folder, the home server, a share address)
  - the manifest's stick/web parts are well formed
  - every GPL/LGPL tool has its source beside it (1317A); Effigi's source entry, SOURCE.txt and BUILD.txt
  - engine protocol parsing, settings round trip, ADK install lines, pinget's folders
  - ONLINE once per pinget + ADK version (kept in -Work after that): the builder's FetchPinget, then both ADK
    installers through pinget, name and hash checked (test PC job 2)
  - a greyed builder button's text fits in it
  - the real Media Creation Tool cab: unpack, read, pick the en-us and nb-no ESDs
  - Save-IbDownload against a local http server: right hash = saved; wrong hash = refused, no file left
  Prints OK/FAIL per case; exit code = number of failures. ASCII only. Lives in <repo>\tests\builder.
#>
param([Parameter(Mandatory)][string]$Work, [string]$CatalogCab, [string]$ServeFile, [switch]$RequireAll)
# -RequireAll (2466): a group that is skipped (no ADK, no python, no git) counts as a failure. The main PC's pre-push hook
# uses it (git config ianitor.requireAll true); without it a skipped group is only counted and printed.
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)   # the repo root
. (Join-Path $here 'IanitorBuild.ps1')
$fails = 0
$skipped = @()
function Check([string]$Name, [bool]$Ok, [string]$Got) {
    if ($Ok) { Write-Host ('OK   ' + $Name) } else { Write-Host ('FAIL ' + $Name + '  got: ' + $Got); $script:fails++ }
}
function Skip-Group([string]$Name) {
    # 2466: a group of checks that did not run is counted and listed in the summary, never silent
    Write-Host ('SKIP ' + $Name)
    $script:skipped += $Name
}
function Get-Head([string]$Text, [int]$Max = 300) {
    # 2470: squeeze the white space FIRST, then cut: the length of the squeezed text is what Substring needs
    $s = ($Text -replace '\s+', ' ')
    if ($s.Length -gt $Max) { return $s.Substring(0, $Max) }
    return $s
}
function Get-IbParseErrors([string[]]$Paths) {
    # 2467: the stick's tools run on Windows PowerShell 5.1, so the syntax is checked with 5.1's parser. Under pwsh 7 the
    # parse step goes through powershell.exe (a hidden child). -> hashtable path -> 'message, line N' for each that fails
    $res = @{}
    if ($PSVersionTable.PSEdition -ne 'Core') {
        foreach ($p in $Paths) {
            $e = $null; [void][System.Management.Automation.Language.Parser]::ParseInput([IO.File]::ReadAllText($p), [ref]$null, [ref]$e)
            if ($e.Count) { $res[$p] = ($e[0].Message + ', line ' + $e[0].Extent.StartLineNumber) }
        }
        return $res
    }
    $tmp = Join-Path $script:Work 'parse51'
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null
    $list = Join-Path $tmp 'files.txt'; [IO.File]::WriteAllLines($list, [string[]]$Paths)
    $scr = Join-Path $tmp 'parse51.ps1'
    [IO.File]::WriteAllLines($scr, [string[]]@(
        'param([string]$ListFile)',
        'foreach ($p in [IO.File]::ReadAllLines($ListFile)) {',
        '    $e = $null; [void][System.Management.Automation.Language.Parser]::ParseInput([IO.File]::ReadAllText($p), [ref]$null, [ref]$e)',
        '    if ($e.Count) { $p + [char]9 + $e[0].Message.Replace([char]9, [char]32) + [char]9 + $e[0].Extent.StartLineNumber }',
        '}'))
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe')
    $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $scr + '" -ListFile "' + $list + '"'
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $pr = [Diagnostics.Process]::Start($psi)
    $o = $pr.StandardOutput.ReadToEndAsync(); $er = $pr.StandardError.ReadToEndAsync()
    if (-not $pr.WaitForExit(300000)) { try { $pr.Kill() } catch { } }
    foreach ($l in @($o.Result -split "`r?`n" | Where-Object { $_ })) {
        $f = $l -split "`t"
        if ($f.Count -ge 3) { $res[$f[0]] = ($f[1] + ', line ' + $f[2]) }
    }
    if ($pr.ExitCode -ne 0 -or $er.Result.Trim()) { $res['(powershell.exe parse step)'] = ('exit ' + $pr.ExitCode + ' ' + (Get-Head $er.Result 200)) }
    return $res
}
$Work = (New-Item -ItemType Directory -Force -Path $Work).FullName   # full path: the cases below compare paths with it
# a build PC's folders (C:\Temp, C:\Dev, a real C:\Users\<name>), the home server, a share address. Allowed: X: (the
# PE's own drive), another drive's Users folder (a target in examples), Windows' own Default/Public profiles and the
# made-up test users (alice, bob, anna, Oyvind).
$privatePath = '(?i)\b[A-W]:(?>\\{1,2})(Temp|Dev)\\|\bC:(?>\\{1,2})Users(?>\\{1,2})(?!(Default|Public|alice|bob|anna|Oyvind)\\)|homeserver|\\\\\d+\.\d+\.\d+\.\d+'   # 296: JSON doubles backslashes

foreach ($f in @('IanitorBuild.ps1', 'IanitorPe.ps1', 'Build-Ianitor.ps1', 'pe\w11ppi-start.cmd', 'ianitor-builder.ps1', 'tests\builder\fake-tool.ps1', 'tests\builder\check.ps1', 'tests\builder\compare-python.ps1', 'tests\run-all.ps1', 'Start-Builder.cmd', 'Start-Builder.ps1', 'Update-IanitorStick.ps1', 'tools-manifest.json', 'README.md', 'LICENSE', '.gitignore')) {
    $p = Join-Path $here $f
    if (-not (Test-Path -LiteralPath $p)) { Check ('exists ' + $f) $false 'missing'; continue }
    $t = [IO.File]::ReadAllText($p)
    Check ('ASCII ' + $f) (-not ($t -match '[^\x00-\x7F]')) 'non-ASCII characters'
    if ($f -like '*.ps1') { $pe1 = Get-IbParseErrors @($p); Check ('parses ' + $f) ($pe1.Count -eq 0) (($pe1.Values) -join '; ') }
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
$nPs = 0; $psPaths = @()
foreach ($f in $files) {
    $p = Join-Path $here $f
    if (-not (Test-Path -LiteralPath $p)) { continue }
    if ($f -notmatch $text) { continue }
    $t = [IO.File]::ReadAllText($p)
    if ($f -match '\.(ps1|cmd)$') {
        if ($t -match '[^\x00-\x7F]') { $bad.ascii += $f }
        if ($f -like '*.ps1') { $nPs++; $psPaths += $p }
    }
    # release-ready: no paths of anyone's PC or home server. This file holds the pattern itself, so it is left out.
    if ($f -ne 'tests\builder\check.ps1' -and $t -match $privatePath) { $bad.private += ($f + ' (' + $Matches[0] + ')') }
}
$parseBad = Get-IbParseErrors $psPaths   # 2467: with 5.1's parser, also when this runs under pwsh 7
foreach ($k in @($parseBad.Keys)) { $bad.parse += ($k.Replace($here + '\', '') + ' (' + $parseBad[$k] + ')') }
Check ('whole repo: ' + $files.Count + ' files, ' + $nPs + ' .ps1 all parse') ($bad.parse.Count -eq 0) ($bad.parse -join '; ')
Check 'whole repo: every .ps1 and .cmd is ASCII' ($bad.ascii.Count -eq 0) ($bad.ascii -join '; ')
Check 'whole repo: no private paths in any file git would commit' ($bad.private.Count -eq 0) ($bad.private -join '; ')

$p = ConvertFrom-IbLine 'IANITOR-STAGE 3 6 unsafe Adding the Wi-Fi stack'
Check 'protocol stage' ($p.Kind -eq 'stage' -and $p.N -eq 3 -and $p.Of -eq 6 -and -not $p.Safe -and $p.Text -eq 'Adding the Wi-Fi stack') ($p | Out-String)
$p = ConvertFrom-IbLine 'IANITOR-PCT 140'; Check 'protocol pct capped' ($p.Kind -eq 'pct' -and $p.Pct -eq 100) ([string]$p.Pct)
$p = ConvertFrom-IbLine 'IANITOR-RESULT warn left out: x'; Check 'protocol result' ($p.Kind -eq 'result' -and $p.Result -eq 'warn' -and $p.Text -eq 'left out: x') ($p | Out-String)
$p = ConvertFrom-IbLine 'Deployment Image Servicing 50%'; Check 'protocol raw' ($p.Kind -eq 'raw') $p.Kind

$s = New-IbSettings 'R'; $s.WorkDir = $Work; $s.Tools['crystaldiskinfo'] = $true
$sp = Join-Path $Work 'settings.json'; Save-IbSettings $s $sp
$r = Read-IbSettings $sp 'R2'
Check 'settings round trip; this PC''s Windows is the default source (1844A)' ($r.WorkDir -eq $Work -and $r.Tools['crystaldiskinfo'] -eq $true -and $r.RepoRoot -eq 'R2' -and $r.Source.Kind -eq 'thispc') ($r | ConvertTo-Json -Depth 4)
# an older settings file (no Options, Source without Language) still gets every new default
$old = Join-Path $Work 'old.json'
[IO.File]::WriteAllText($old, '{"SchemaVersion":1,"WorkDir":"W","Source":{"Kind":"file","Path":"P"}}', (New-Object System.Text.UTF8Encoding($false)))
$r = Read-IbSettings $old 'R'
Check 'old settings get new defaults' ($r.Source.Kind -eq 'file' -and $r.Source.Language -eq 'en-us' -and $r.Options.Contains('NoWifi') -and $r.ToolPaths -ne $null) ($r | ConvertTo-Json -Depth 4)
# 1844A (6 Dec 2026): a file saved before job 4 says "download" only because
# that was the default then; on a PC that fits it moves to this PC's Windows once. A newer file keeps "download".
$fitsHere = (Test-IbThisPc (Get-IbThisPcFacts)).Fits; $wantOld = $(if ($fitsHere) { 'thispc' } else { 'download' })
$oldDl = Join-Path $Work 'old-download.json'
[IO.File]::WriteAllText($oldDl, '{"SchemaVersion":1,"WorkDir":"W","Source":{"Kind":"download","Path":""}}', (New-Object System.Text.UTF8Encoding($false)))
$r = Read-IbSettings $oldDl 'R'
Check ('a pre-job-4 "download" becomes ' + $wantOld + ' on this PC (fits: ' + $fitsHere + '), schema 2') ($r.Source.Kind -eq $wantOld -and $r.SchemaVersion -eq 2) ($r.Source.Kind + ' / ' + $r.SchemaVersion)
$newDl = New-IbSettings 'R' 'W'; $newDl.Source.Kind = 'download'; $newDlFile = Join-Path $Work 'new-download.json'; Save-IbSettings $newDl $newDlFile
Check 'a "download" chosen after job 4 stays download' ((Read-IbSettings $newDlFile 'R').Source.Kind -eq 'download') (Read-IbSettings $newDlFile 'R').Source.Kind

# ---- job 4 (1844A-1850A, 6 Dec 2026): this PC's own Windows as the source, the load check, the Wi-Fi parts
. (Join-Path $here 'IanitorPe.ps1')
$fit = ConvertTo-IbOrdered (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'facts-ready.json') -Raw | ConvertFrom-Json).ThisPc
$t4 = Test-IbThisPc $fit
Check 'this PC: Windows 11 25H2 with 26100 files fits; its name comes from the build, not ProductName' ($t4.Fits -and $t4.Name -eq 'Windows 11 25H2 (Professional), build 26200.9974' -and $t4.Stamp -eq '26200.9974') ($t4 | ConvertTo-Json -Compress)
$w10 = ConvertTo-IbOrdered (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'facts-missing.json') -Raw | ConvertFrom-Json).ThisPc
$t4 = Test-IbThisPc $w10
Check 'this PC: Windows 10 does not fit, and says why and what to do (1845A)' (-not $t4.Fits -and $t4.Why -match 'Windows 10, build 19045' -and $t4.Why -match 'build 26100' -and $t4.Why -match 'download or your own ISO') $t4.Why
$x = ConvertTo-IbOrdered (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'facts-ready.json') -Raw | ConvertFrom-Json).ThisPc
$x.Machine = 'arm64'; $t4 = Test-IbThisPc $x
Check 'this PC: an ARM PC does not fit' (-not $t4.Fits -and $t4.Why -match 'ARM64') $t4.Why
$x.Machine = 'x64'; $x.InstallationType = 'Server'; $t4 = Test-IbThisPc $x
Check 'this PC: Windows Server does not fit' (-not $t4.Fits -and $t4.Why -match 'Windows Server') $t4.Why
$x.InstallationType = 'Client'; $x.Is64Process = $false; $t4 = Test-IbThisPc $x
Check 'this PC: a 32-bit builder cannot read System32 and says so' (-not $t4.Fits -and $t4.Why -match '32-bit') $t4.Why
$live = Get-IbThisPcFacts
Check 'this PC: its facts are read from the files (kernel build, machine)' ([int]$live.FileBuild -gt 0 -and $live.Machine -and $live.CurrentBuild) ($live | ConvertTo-Json -Compress)
# the load check (1846A): dxcore.dll asks win32u.dll for functions; a "PE" whose win32u.dll lacks them refuses it
$lc = Join-Path $Work 'loadcheck'; Remove-Item -LiteralPath $lc -Recurse -Force -ErrorAction SilentlyContinue
foreach ($d in @('add', 'pe-old', 'pe-new')) { New-Item -ItemType Directory -Force -Path (Join-Path $lc $d) | Out-Null }
$sys = Join-Path $env:SystemRoot 'System32'
Copy-Item -LiteralPath (Join-Path $sys 'dxcore.dll') -Destination (Join-Path $lc 'add')
Copy-Item -LiteralPath (Join-Path $sys 'shfolder.dll') -Destination (Join-Path $lc 'pe-old\win32u.dll')   # exports none of win32u's names
Copy-Item -LiteralPath (Join-Path $sys 'win32u.dll') -Destination (Join-Path $lc 'pe-new\win32u.dll')
$need = @(Get-IbPeNamedImports (Join-Path $lc 'add\dxcore.dll') | Where-Object { $_.Dll -eq 'win32u.dll' -and -not $_.Delay })
$lo = Test-IbPeLoadable (Join-Path $lc 'add') (Join-Path $lc 'pe-old')
Check 'load check: a DLL whose load-time imports the PE lacks is out, with the count' ($need.Count -gt 0 -and @($lo.Out).Count -eq 1 -and $lo.Out[0].Dll -eq 'dxcore.dll' -and $lo.Out[0].Count -eq $need.Count -and $lo.Out[0].Why -match 'in win32u.dll that this Windows PE does not have') ($lo.Out | ConvertTo-Json -Compress)
$ln = Test-IbPeLoadable (Join-Path $lc 'add') (Join-Path $lc 'pe-new')
Check 'load check: the same DLL against its own win32u.dll loads' (@($ln.Out).Count -eq 0) ($ln.Out | ConvertTo-Json -Compress)
$ex = Get-IbPeExports (Join-Path $sys 'kernel32.dll')
Check 'exports: kernel32.dll exports CreateFileW (forwarders count)' ($ex.Contains('CreateFileW') -and $ex.Contains('HeapAlloc')) ([string]$ex.Count)
# the catalogs: one joined search, a hit across two catalogs does not count, the newest per file is kept
$ct = Join-Path $Work 'catcheck'; Remove-Item -LiteralPath $ct -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path (Join-Path $ct 'cat'), (Join-Path $ct 'files') | Out-Null
$fa = Join-Path $ct 'files\a.bin'; $fb = Join-Path $ct 'files\b.bin'
[IO.File]::WriteAllBytes($fa, [byte[]](1..200)); [IO.File]::WriteAllBytes($fb, [byte[]](50..250))
$ha = (New-Object Security.Cryptography.SHA256Managed).ComputeHash([IO.File]::ReadAllBytes($fa))
$hb = (New-Object Security.Cryptography.SHA256Managed).ComputeHash([IO.File]::ReadAllBytes($fb))
[IO.File]::WriteAllBytes((Join-Path $ct 'cat\P~10.0.26100.1.cat'), [byte[]](@(7, 7) + $ha + @(7)))
[IO.File]::WriteAllBytes((Join-Path $ct 'cat\P~10.0.26100.9974.cat'), [byte[]](@(9) + $ha + @(9)))
[IO.File]::WriteAllBytes((Join-Path $ct 'cat\x1.cat'), [byte[]](@(1) + $hb[0..15]))   # b's digest split over two catalogs
[IO.File]::WriteAllBytes((Join-Path $ct 'cat\x2.cat'), [byte[]]($hb[16..31] + @(1)))
$fc = @(Find-IbCatalogs (Join-Path $ct 'cat') @($fa, $fb))
Check 'catalogs: a file is found in each catalog that holds it' ((@($fc[0].Catalogs) -join ',') -eq 'P~10.0.26100.1.cat,P~10.0.26100.9974.cat') (@($fc[0].Catalogs) -join ',')
Check 'catalogs: a digest split across two catalogs is no hit' (@($fc[1].Catalogs).Count -eq 0) (@($fc[1].Catalogs) -join ',')
$nw = Select-IbNewestCatalogs $fc
Check 'catalogs: only the newest that holds each file; the file in none is named' ((@($nw.Catalogs) -join ',') -eq 'P~10.0.26100.9974.cat' -and (@($nw.Missing) -join ',') -eq 'b.bin') ($nw | ConvertTo-Json -Compress)
# Windows' own Wi-Fi packages (1850A): 802.11 INFs only, not SoftAP or Hyper-V, not a package with its own .cat, the newest
$rp = Join-Path $Work 'repocheck'; Remove-Item -LiteralPath $rp -Recurse -Force -ErrorAction SilentlyContinue
$pkgs = [ordered]@{ 'netwtw08.inf_amd64_1111111111111111' = '10.0.1.0'; 'netwtw08.inf_amd64_2222222222222222' = '23.1.0.0'; 'oemwifi.inf_amd64_3333333333333333' = '24.70.0.3'
                    'netvwifimp.inf_amd64_4444444444444444' = '10.0.1.0'; 'netlan.inf_amd64_5555555555555555' = '1.0.0.0'; 'netvwifibus.inf_amd64_6666666666666666' = '10.0.26100.1'; 'netvwifibus.inf_amd64_7777777777777777' = '10.0.26100.2' }
foreach ($k in $pkgs.Keys) {
    $d = Join-Path $rp $k; New-Item -ItemType Directory -Force -Path $d | Out-Null
    $inf = ($k -replace '_amd64_.*$', '')
    $if = $(if ($k -match '^(netwtw08|oemwifi|netvwifimp)') { '*IfType = 71' } else { '*IfType = 6' })
    [IO.File]::WriteAllText((Join-Path $d $inf), ("[Version]`r`nDriverVer = 01/01/2026," + $pkgs[$k] + "`r`n[Ndi]`r`nHKR, Ndi, x`r`n" + $if + "`r`n"))
    if ($k -like 'oemwifi*') { [IO.File]::WriteAllText((Join-Path $d 'oemwifi.cat'), 'x') }
}
$wp = @(Get-IbWifiPackages $rp)
Check 'Wi-Fi packages: Windows'' own 802.11 ones, the newest of each, no maker''s .cat, no SoftAP' ((@($wp | ForEach-Object { $_.Name }) -join ',') -eq 'netwtw08.inf_amd64_2222222222222222') (@($wp | ForEach-Object { $_.Name }) -join ',')
# one file from a folder source (Roda VM session, 6 Dec 2026: the first real build from this PC's Windows stopped at
# Calibri, the engine still asked 7-Zip to open C:\), and no 7-Zip read of the source left in the engine outside the helpers
$fsrc = Join-Path $Work 'folder-source'; $fdst = Join-Path $Work 'folder-source-out'
foreach ($p in @($fsrc, $fdst)) { if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force } }
New-Item -ItemType Directory -Force -Path (Join-Path $fsrc 'Windows\Fonts') | Out-Null
[IO.File]::WriteAllText((Join-Path $fsrc 'Windows\Fonts\calibri.ttf'), 'font')
Check 'folder source: a file is copied in place, a missing one says so' ((Copy-IbImageFile 'no-7zip-needed.exe' $fsrc '' 'Windows\Fonts\calibri.ttf' $fdst) -and ([IO.File]::ReadAllText((Join-Path $fdst 'calibri.ttf')) -eq 'font') -and -not (Copy-IbImageFile 'no-7zip-needed.exe' $fsrc '' 'Windows\Fonts\calibrib.ttf' $fdst)) 'wrong'
$engTxt = [IO.File]::ReadAllText((Join-Path $here 'Build-Ianitor.ps1'))
$rawReads = @([regex]::Matches($engTxt, '(?m)^.*&\s*\$seven\b.*\$image\b.*$') | ForEach-Object { $_.Value.Trim() })
Check 'engine: no 7-Zip read of the Windows source outside the helpers that know a folder source' ($rawReads.Count -eq 0) ($rawReads -join ' | ')
# the engine copies own scripts by name: one the panel starts or loads and the list misses is a dead tile on the stick
$panelTxt = [IO.File]::ReadAllText((Join-Path $here 'pe\panel\ianitor-menu.ps1'))
$notCopied = @([regex]::Matches($panelTxt, '(?i)ianitor[-a-z0-9]*\.ps1') | ForEach-Object { $_.Value } | Sort-Object -Unique |
    Where-Object { (Test-Path -LiteralPath (Join-Path $here ('owntools\' + $_))) -and $engTxt -notmatch [regex]::Escape($_) })
# BIOS settings works on LiberNT only: the overlay puts it there, and Windows PE must not get it (27 Dec 2026)
Check 'engine: every own script the panel names goes into the build, but not the two of BIOS settings' ((@($notCopied | Sort-Object Length) -join ',') -eq 'IanitorBios.ps1,ianitor-bios.ps1') ($notCopied -join ', ')
Check 'Wi-Fi packages: vwifibus found by pattern, the newest'((Split-Path -Leaf (Find-IbRepoPackage $rp 'netvwifibus.inf')) -eq 'netvwifibus.inf_amd64_7777777777777777' -and -not (Find-IbRepoPackage $rp 'netvwifimpx.inf')) ([string](Find-IbRepoPackage $rp 'netvwifibus.inf'))
# the services' keys without one PC's own state (rule fix, job 4 check: 31 blocks slipped through the old two drops)
$rg = Join-Path $Work 'regcheck'; New-Item -ItemType Directory -Force -Path $rg | Out-Null
$h = 'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\'
$exp = "Windows Registry Editor Version 5.00`r`n`r`n[" + $h + "NativeWifiP]`r`n`"Start`"=dword:00000003`r`n`r`n[" + $h + "NativeWifiP\Parameters\Adapters\{A}]`r`n`"x`"=dword:1`r`n`r`n[" + $h +
       "NativeWifiP\State]`r`n`r`n[" + $h + "NativeWifiP\State\Parameters\Adapters\{A}\ExtSTA]`r`n`"y`"=dword:1`r`n`r`n[" + $h + "vwififlt\Parameters\NdisAdapters\{B}]`r`n`r`n[" + $h + "vwififlt\Parameters]`r`n`"z`"=dword:1`r`n"
[IO.File]::WriteAllText((Join-Path $rg 'NativeWifiP.reg'), $exp, [Text.Encoding]::Unicode)
$sr = New-IbServiceReg @((Join-Path $rg 'NativeWifiP.reg')) (Join-Path $rg 'out.reg') ($h.TrimEnd('\') -replace '\\Services$', '') 'HKEY_LOCAL_MACHINE\IANITOR_SYS\ControlSet001' $IbWlanDrop
$ot = [IO.File]::ReadAllText((Join-Path $rg 'out.reg'), [Text.Encoding]::Unicode)
Check 'service keys: every \State and adapter block dropped, the rest kept' (([regex]::Matches($ot, '(?m)^\[').Count -eq 2) -and $ot -match 'IANITOR_SYS\\ControlSet001\\Services\\vwififlt\\Parameters\]' -and $ot -notmatch 'State|Adapters') $ot

# the Windows drive must not fill up (6 Dec 2026): the work folder goes on the internal drive with the most free
# space that is not the Windows drive; the Windows drive only when the PC has no other
function New-TestDrive($L, $FreeGB, $Fs = 'NTFS', $Bus = 'NVMe') { [pscustomobject]@{ Letter = $L; Free = [int64]($FreeGB * 1GB); Size = [int64](($FreeGB + 100) * 1GB); FileSystem = $Fs; Bus = $Bus } }
$wd1 = Select-IbWorkDrive @((New-TestDrive 'C' 300)) 'C:'
Check 'work drive: one internal drive -> C:, and the page says why' ($wd1.Letter -eq 'C' -and $wd1.Why -match 'no other internal') ($wd1 | ConvertTo-Json -Compress)
$wd2 = Select-IbWorkDrive @((New-TestDrive 'C' 326), (New-TestDrive 'D' 432 'NTFS' 'SATA'), (New-TestDrive 'E' 210)) 'C:'
Check 'work drive: three drives -> the non-system one with the most free space (D:)' ($wd2.Letter -eq 'D' -and $wd2.Why -match '^D: .*most free space') ($wd2 | ConvertTo-Json -Compress)
$wd3 = Select-IbWorkDrive @((New-TestDrive 'C' 50), (New-TestDrive 'D' 20)) 'C:'
Check 'work drive: the other drive wins even when C: has more free space' ($wd3.Letter -eq 'D') ($wd3 | ConvertTo-Json -Compress)
$wd4 = Select-IbWorkDrive @((New-TestDrive 'C' 300), (New-TestDrive 'F' 900 'NTFS' 'USB'), (New-TestDrive 'G' 800 'NTFS' 'File Backed Virtual'), (New-TestDrive 'H' 700 'exFAT' 'SATA'), (New-TestDrive 'I' 600 'NTFS' 'SD')) 'C:'
Check 'work drive: USB, SD, mounted images and non-NTFS drives never count -> C:' ($wd4.Letter -eq 'C') ($wd4 | ConvertTo-Json -Compress)
$wd5 = Select-IbWorkDrive @((New-TestDrive 'C' 300), (New-TestDrive 'F' 900 'NTFS' 'USB'), (New-TestDrive 'E' 10 'NTFS' '')) 'C:'
Check 'work drive: a drive whose bus Windows cannot name still counts (E:)' ($wd5.Letter -eq 'E') ($wd5 | ConvertTo-Json -Compress)
$dw = Get-IbDefaultWork
Check 'work drive on this PC: a folder IanitorBuild at a drive root, with a reason' ($dw.Dir -match '^[A-Z]:\\IanitorBuild$' -and $dw.Why) ($dw | ConvertTo-Json -Compress)
Check 'new settings use the suggested work folder; a given one wins' ((New-IbSettings 'R').WorkDir -eq $dw.Dir -and (New-IbSettings 'R' 'Q:\W').OutputDir -eq 'Q:\W\output') ((New-IbSettings 'R').WorkDir)
# the ADK goes onto the work folder's drive (/installpath) unless that is the Windows drive or a Windows Kits folder exists
Check 'ADK install path: D: work folder, no kit yet -> D:\Windows Kits\10' ((Select-IbAdkInstallPath 'D:\IanitorBuild' '' 'C:') -eq 'D:\Windows Kits\10') (Select-IbAdkInstallPath 'D:\IanitorBuild' '' 'C:')
Check 'ADK install path: none on C:, none with a Windows Kits folder already, none for a share' (-not (Select-IbAdkInstallPath 'C:\IanitorBuild' '' 'C:') -and -not (Select-IbAdkInstallPath 'D:\IanitorBuild' 'C:\Program Files (x86)\Windows Kits\10\' 'C:') -and -not (Select-IbAdkInstallPath '\\srv\share\w' '' 'C:')) 'a path was given'

$sw = Join-Path $Work 'a work folder'   # a space in the path, as a user's folder may have
$a = Get-IbAdkInstallArgs 'pinget' 'Microsoft.WindowsADK' $sw ''
Check 'pinget args (never waits on a question, no source-agreements flag)' (($a[0..8] -join ' ') -eq 'install --id Microsoft.WindowsADK --exact --version 10.1.26100.9457 --silent --accept-package-agreements --disable-interactivity' -and $a[9] -eq '--override' -and $a.Count -eq 11) ($a -join ' ')
$a = Get-IbAdkInstallArgs 'winget' 'Microsoft.WindowsADK.WinPEAddon' $sw ''
Check 'winget args' (($a -join ' ') -match '--accept-source-agreements' -and ($a -join ' ') -match 'WinPEAddon') ($a -join ' ')
# 2A (6 Dec 2026): Microsoft's installers get only the one feature each that the build uses, telemetry off, no
# restart, their log in <work>\logs. The joined line is read the way Windows reads a command line
# (CommandLineToArgvW), and so is the --override value, which pinget 0.16.0 passes to the installer unchanged; the
# installer must get exactly these arguments, the log path with its space whole.
Add-Type -Namespace IbTest -Name Argv -MemberDefinition @'
[DllImport("shell32.dll", SetLastError = true)] static extern System.IntPtr CommandLineToArgvW([MarshalAs(UnmanagedType.LPWStr)] string cmd, out int n);
[DllImport("kernel32.dll")] static extern System.IntPtr LocalFree(System.IntPtr p);
public static string[] Split(string cmd) {
    int n; System.IntPtr p = CommandLineToArgvW(cmd, out n); string[] r = new string[n];
    for (int i = 0; i < n; i++) { r[i] = Marshal.PtrToStringUni(Marshal.ReadIntPtr(p, i * System.IntPtr.Size)); }
    LocalFree(p); return r;
}
'@
foreach ($id in $IbAdkIds) {
    $argv = [IbTest.Argv]::Split('pinget.exe ' + ((Get-IbAdkInstallArgs 'pinget' $id $sw '') -join ' '))
    $got = @([IbTest.Argv]::Split('setup.exe ' + $argv[[array]::IndexOf($argv, '--override') + 1]) | Select-Object -Skip 1)
    $want = @('/quiet', '/norestart', '/ceip', 'off', '/features', $IbAdkFeatures[$id].Feature, '/log', (Join-Path $sw ('logs\' + $IbAdkFeatures[$id].Log)))
    Check ('the ' + $id + ' installer gets ' + ($want -join ' ')) ((($got -join '|') -eq ($want -join '|')) -and $argv.Count -eq 12) (($got -join ' | ') + '   (argv ' + $argv.Count + ')')
    # with an install path (a space in it, as "Windows Kits" has), the path reaches the installer whole
    $argv = [IbTest.Argv]::Split('pinget.exe ' + ((Get-IbAdkInstallArgs 'pinget' $id $sw 'D:\Windows Kits\10') -join ' '))
    $got = @([IbTest.Argv]::Split('setup.exe ' + $argv[[array]::IndexOf($argv, '--override') + 1]) | Select-Object -Skip 1)
    $want = @('/quiet', '/norestart', '/ceip', 'off', '/features', $IbAdkFeatures[$id].Feature, '/installpath', 'D:\Windows Kits\10', '/log', (Join-Path $sw ('logs\' + $IbAdkFeatures[$id].Log)))
    Check ('the ' + $id + ' installer gets /installpath D:\Windows Kits\10 whole') ((($got -join '|') -eq ($want -join '|')) -and $argv.Count -eq 12) (($got -join ' | ') + '   (argv ' + $argv.Count + ')')
}
# test PC job 2 (6 Dec 2026): pinget, its index and the installers it downloads all stay in the work folder; an older
# pinget left in cache\pinget (0.14.1 could not name the ADK's fwlink download) is never used
$pe = Get-IbPingetEnv $Work
Check 'pinget folders: cache\pinget\<version>, its index in cache\pinget\state, installers in cache\adk' ((Get-IbPingetDir $Work) -eq ($Work + '\cache\pinget\' + $IbPinget.Version) -and $pe.PINGET_APPROOT -eq ($Work + '\cache\pinget\state') -and $pe.TEMP -eq ($Work + '\cache\adk') -and $pe.TMP -eq $pe.TEMP) ($pe | ConvertTo-Json -Compress)
$ow = Join-Path $Work 'old-pinget'; New-Item -ItemType Directory -Force -Path (Join-Path $ow 'cache\pinget') | Out-Null
[IO.File]::WriteAllText((Join-Path $ow 'cache\pinget\pinget.exe'), 'an older pinget')
Check 'an older pinget in cache\pinget is not used' ((Find-IbPackageManager $ow).Kind -eq 'none') ((Find-IbPackageManager $ow) | ConvertTo-Json -Compress)

# ---- test PC job 2: the ADK installers through the pinned pinget, the way "Install the ADK" fetches them. ONLINE, once
# per pinget + ADK version: the builder's own FetchPinget step, then "pinget download" of both packages with the
# builder's folders (file name, hash, nothing left in the admin's AppData). A stamp keeps the result; later runs
# re-hash the kept installers and need no network. Every download is named with where it goes.
$dw = Join-Path $Work 'adk-dry'
$denv = Get-IbPingetEnv $dw
$stamp = Join-Path $dw ('passed-pinget-' + $IbPinget.Version + '-adk-' + $IbAdkTested + '.txt')
$inst = @{}; foreach ($id in $IbAdkIds) { $inst[$id] = Join-Path $denv.TEMP ($id + '.' + $IbAdkTested + '.exe') }
function Test-AdkInstaller([string]$Id) { (Test-Path -LiteralPath $inst[$Id]) -and ((Get-FileHash -LiteralPath $inst[$Id] -Algorithm SHA256).Hash -eq $IbAdkInstallers[$Id].Sha256) }
$kept = (Test-Path -LiteralPath $stamp) -and @($IbAdkIds | Where-Object { -not (Test-AdkInstaller $_) }).Count -eq 0
if ($kept) {
    Check ('ADK installers through pinget ' + $IbPinget.Version + ': kept from an earlier online run, hashes still right') $true ''
} else {
    $mb = { param($n) ('{0:N1} MB' -f ($n / 1MB)) }
    Write-Host ('     ONLINE, once for pinget ' + $IbPinget.Version + ' + ADK ' + $IbAdkTested + ': pinget (' + (& $mb $IbPinget.Size) + ', github.com/Devolutions) into ' + (Get-IbPingetDir $dw) +
        '; winget''s index (about 4 MB, cdn.winget.microsoft.com) into ' + $denv.PINGET_APPROOT + '; the two ADK installers (' +
        (& $mb ($IbAdkInstallers[$IbAdkIds[0]].Size + $IbAdkInstallers[$IbAdkIds[1]].Size)) + ', download.microsoft.com) into ' + $denv.TEMP)
    $set = New-IbSettings $here; $set.WorkDir = $dw; $set.OutputDir = Join-Path $dw 'output'
    $sp = Join-Path $dw 'settings.json'; Save-IbSettings $set $sp
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $o = & (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here 'IanitorBuild.ps1') -Do FetchPinget -Settings $sp 2>&1 | Out-String
    $c = $LASTEXITCODE; $ErrorActionPreference = $eap
    $pm = Find-IbPackageManager $dw
    Check ('FetchPinget: pinget ' + $IbPinget.Version + ' fetched into its own folder, hash and signature checked') ($c -eq 0 -and $pm.Kind -eq 'pinget') ($o.Trim())
    if ($pm.Kind -eq 'pinget') {
        New-Item -ItemType Directory -Force -Path $denv.TEMP | Out-Null
        $hidden = Join-Path $env:LOCALAPPDATA 'Devolutions\Pinget'
        $start = Get-Date
        $keepEnv = @{}; foreach ($k in $denv.Keys) { $keepEnv[$k] = [Environment]::GetEnvironmentVariable($k); [Environment]::SetEnvironmentVariable($k, $denv[$k]) }
        try {
            foreach ($id in $IbAdkIds) {
                $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
                $o = & $pm.Exe download --id $id --exact --version $IbAdkTested --disable-interactivity -d $denv.TEMP 2>&1 | Out-String
                $c = $LASTEXITCODE; $ErrorActionPreference = $eap
                Check ('pinget downloads ' + $id + ' as ' + (Split-Path -Leaf $inst[$id]) + ', hash as winget pins it') ($c -eq 0 -and (Test-AdkInstaller $id)) ('exit ' + $c + ': ' + $o.Trim())
            }
        } finally {
            # not there before = removed again (PowerShell 7 keeps an empty variable when it is set to $null or '')
            foreach ($k in $keepEnv.Keys) {
                if ($null -eq $keepEnv[$k]) { Remove-Item -LiteralPath ('Env:' + $k) -ErrorAction SilentlyContinue }
                else { [Environment]::SetEnvironmentVariable($k, $keepEnv[$k]) }
            }
        }
        $leak = @(); if (Test-Path -LiteralPath $hidden) { $leak = @(Get-ChildItem -LiteralPath $hidden -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $start }) }
        Check 'pinget kept its index in the work folder (PINGET_APPROOT), nothing new in AppData\Local\Devolutions\Pinget' ((@(Get-ChildItem -LiteralPath $denv.PINGET_APPROOT -Recurse -File -ErrorAction SilentlyContinue).Count -gt 0) -and $leak.Count -eq 0) (($leak | ForEach-Object { $_.FullName }) -join ', ')
        if (@($IbAdkIds | Where-Object { -not (Test-AdkInstaller $_) }).Count -eq 0) { [IO.File]::WriteAllText($stamp, ('passed ' + (Get-Date -Format 's'))) }
    }
}

# ---- the greyed button's text fits (test PC first run, 6 Dec 2026: "Install the A..."): a builder-style AutoSize
# button with an icon, measured where Show-IanitorGreyedButton paints its text
. (Join-Path $here 'owntools\IanitorCommon.ps1')
Add-Type -AssemblyName System.Windows.Forms
foreach ($bt in @('Install the ADK and PE add-on', 'Get virus signatures now', "Get Microsoft's list")) {
    $b = New-IanitorButton -Text $bt -Width 10 -Height 30
    $b.AutoSize = $true; $b.AutoSizeMode = 'GrowOnly'; $b.MinimumSize = New-Object System.Drawing.Size(90, 30)
    $b.Padding = New-Object System.Windows.Forms.Padding(4, 0, 6, 0)
    $b.Image = New-Object System.Drawing.Bitmap(16, 16); $b.ImageAlign = 'MiddleLeft'; $b.TextImageRelation = 'ImageBeforeText'
    $b.Size = $b.GetPreferredSize([System.Drawing.Size]::Empty)
    $need = [System.Windows.Forms.TextRenderer]::MeasureText($bt, $b.Font).Width
    $room = (Get-IanitorGreyedRect $b -Text).Width
    Check ('greyed button text fits: ' + $bt) ($need -le $room) ('needs ' + $need + ' px, has ' + $room + ' px (button ' + $b.Width + ' px)')
    $b.Dispose()
}

$man = Read-IbManifest (Join-Path $here 'tools-manifest.json')
Check 'manifest read' ($man.Count -ge 5 -and @($man | Where-Object { $_.required }).Count -ge 1) ([string]$man.Count)
Check 'closed tools off by default' (@($man | Where-Object { $_.closed -and $_.default }).Count -eq 0) 'a closed tool is on'
$placed = @($man | Where-Object { -not $_.helper -and ($_.pe -or $_.stick -or $_.web) })
Check 'every tool has one place (pe, stick or web)' ($placed.Count -eq @($man | Where-Object { -not $_.helper }).Count -and @($man | Where-Object { @($_.pe, $_.stick, $_.web | Where-Object { $_ }).Count -gt 1 }).Count -eq 0) 'a tool with no place or two'
Check 'stick parts are relative ianitorpe\ folders' (@($man | Where-Object { $_.stick -and -not ([string]$_.stick -match '^ianitorpe\\[A-Za-z0-9\\.\-]+$') }).Count -eq 0) 'bad stick folder'
Check 'the four 212A parts are in the manifest' (@('peroxide-engine', 'peroxide-source', 'clamav', 'clamav-source', 'lhm' | Where-Object { $i = $_; -not @($man | Where-Object { $_.id -eq $i }).Count }).Count -eq 0) 'missing'
$p7 = @($man | Where-Object { $_.id -eq 'pwsh7' })[0]
Check 'PowerShell 7 (2390B 2392A): on the stick in ianitorpe\pwsh7, unticked, not required, a pinned https download' ($p7 -and [string]$p7.stick -eq 'ianitorpe\pwsh7' -and -not $p7.pe -and -not $p7.default -and -not $p7.required -and ([string]$p7.url).StartsWith('https://github.com/PowerShell/PowerShell/releases/download/') -and [int64]$p7.size -gt 0) 'wrong or missing'
Check 'pinned tools have 64-hex sha256' (@($man | Where-Object { $_.url -and -not ($_.sha256 -match '^[0-9a-f]{64}$') }).Count -eq 0) 'bad hash'
# 1708A / test PC job 3 (6 Dec 2026): a user builds from downloads only, so every tool that is on by default (and every
# required one) has a pinned https download. A tool left out here must be named in this list, with why, and is printed
# on every run, so the gap is never silent.
$noUrlKnown = @{ 'effigi-pack' = 'zstd.exe and xz.exe are not uploaded yet (2549B, 9 Dec 2026): plannedUrl in the tools file; a local build (ToolPaths effigi-pack) works'; 'effigi-macrium' = 'img_to_vhdx.exe (Macrium) is not uploaded yet (10 Dec 2026, same rule as 2549B): plannedUrl in the tools file; a local build (ToolPaths effigi-macrium) works'; 'testdisk' = 'the rebuilt zip is not uploaded yet (31 Dec 2026): plannedUrl in the tools file; a local build (ToolPaths testdisk) works'; 'testdisk-source' = 'the rebuilt zip is not uploaded yet (31 Dec 2026): plannedUrl in the tools file; a local build (ToolPaths testdisk-source) works'; 'effigi-tools' = 'the rebuilt zip is not uploaded yet (31 Dec 2026): plannedUrl in the tools file; a local build (ToolPaths effigi-tools) works'; 'effigi-source' = 'the rebuilt zip is not uploaded yet (31 Dec 2026): plannedUrl in the tools file; a local build (ToolPaths effigi-source) works'; 'peroxide-engine' = 'the rebuilt zip is not uploaded yet (31 Dec 2026): plannedUrl in the tools file; a local build (ToolPaths peroxide-engine) works' }   # 6 Dec 2026: empty; testdisk-source got its zip on tools-2026-12-05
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
Check 'give-away off: the plan says so in one sentence, not as a left-out tool' ($gt -match 'GPL source is not downloaded and not on the stick' -and $gt -notmatch 'Left out') $gt

# sizes and origins before anything is pressed (6 Dec 2026: a user must see the size of
# the downloads)
$man = @(Read-IbManifest (Join-Path $here 'tools-manifest.json'))
$bs = New-IbSettings $here; $bs.WorkDir = Join-Path $Work 'size-check'; $bs.Source.Kind = 'download'
$bdl = Get-IbBuildDownload $man $bs $null
$wantTools = [int64](@($man | Where-Object { ($(if ($_.helper) { $true } else { $_.required -or (Test-IbToolWanted $_ $bs $man) })) -and $_.url -and $_.sha256 } | ForEach-Object { [int64]$_.size }) | Measure-Object -Sum).Sum
Check 'build download: the tools wanted, the source left out with give-away off' ($bdl.Tools -eq $wantTools -and $bdl.Tools -gt 0) ('' + $bdl.Tools + ' vs ' + $wantTools)
Check 'build download: Windows counted as about 4.4 GB before the list is read' ($bdl.WindowsGuess -and $bdl.Windows -eq $IbEsdGuess -and $bdl.Bytes -eq ($bdl.Tools + $IbEsdGuess)) ($bdl | ConvertTo-Json -Compress)
$bs.Options['GiveAway'] = $true
$bdg = Get-IbBuildDownload $man $bs @{ Name = 'x.esd'; Size = [int64]123 }
$srcB = [int64](@($man | Where-Object { $_.sourceOf -and $_.url -and (Test-IbToolWanted $_ $bs $man) } | ForEach-Object { [int64]$_.size }) | Measure-Object -Sum).Sum
Check 'build download: give-away adds the GPL source; a listed ESD counts its exact size' ($bdg.Tools -eq ($wantTools + $srcB) -and $bdg.Windows -eq 123 -and -not $bdg.WindowsGuess) ($bdg | ConvertTo-Json -Compress)
$td = @($man | Where-Object { $_.id -eq 'testdisk' })[0]; $cdi = @($man | Where-Object { $_.id -eq 'crystaldiskinfo' })[0]; $dsr = @($man | Where-Object { $_.id -eq 'dossier' })[0]; $bde = @($man | Where-Object { $_.id -eq 'bdeexport' })[0]
Check 'TestDisk and PhotoRec is flagged as an Ianitor build' ([string]$td.ianitorBuild -match 'not the standard program') ([string]$td.ianitorBuild)
Check 'our own build on the tools release says so' ((Get-IbToolOrigin $bde) -eq 'Ianitor''s tools release (our own build)') (Get-IbToolOrigin $bde)
Check 'a tools-release copy never says "its maker"; a maker URL does' ((Get-IbToolOrigin $cdi) -eq 'Ianitor''s tools release' -and (Get-IbToolOrigin $dsr) -eq 'its maker') ((Get-IbToolOrigin $cdi) + ' / ' + (Get-IbToolOrigin $dsr))
Check 'SumatraPDF is gone from the tools file (1402B)' (-not @($man | Where-Object { $_.id -eq 'sumatra' }).Count) ''
# Get-IbAdkActivity: a fake package cache and installer logs under $Work, old files not counted
$pc = Join-Path $Work 'adk-activity\Package Cache'; $lg = Join-Path $Work 'adk-activity\logs'
Remove-Item -LiteralPath (Join-Path $Work 'adk-activity') -Recurse -Force -ErrorAction SilentlyContinue
foreach ($d in @((Join-Path $pc '{OLD}v1'), (Join-Path $pc '{NEW}v1'), (Join-Path $pc '.unverified'), $lg)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
$t0 = Get-Date
[IO.File]::WriteAllBytes((Join-Path $pc '{OLD}v1\old.cab'), (New-Object byte[] 5000)); (Get-Item (Join-Path $pc '{OLD}v1\old.cab')).LastWriteTime = $t0.AddHours(-2); (Get-Item (Join-Path $pc '{OLD}v1')).LastWriteTime = $t0.AddHours(-2)
[IO.File]::WriteAllBytes((Join-Path $pc '{NEW}v1\a.cab'), (New-Object byte[] 3000)); [IO.File]::WriteAllBytes((Join-Path $pc '.unverified\b'), (New-Object byte[] 1000))
Set-Content -LiteralPath (Join-Path $lg 'adk-winpe-setup_000_package_WindowsPEScripts_x86_en_us.log') 'x'
Set-Content -LiteralPath (Join-Path $lg 'adk-setup_003_package_OtherKit_x86_en_us.log') 'x'
$aa = Get-IbAdkActivity $t0 $lg 'adk-winpe-setup' $pc
Check 'ADK activity: counts only new files in the package cache, .unverified included' ($aa.Bytes -eq 4000 -and $aa.Files -eq 2) ($aa | ConvertTo-Json -Compress)
Check 'ADK activity: names the package from its own installer log, not the other one' ($aa.Package -eq 'Windows PE Scripts') $aa.Package
Check 'ADK activity line says how much and where' ((Format-IbAdkActivity $aa) -eq ('4 KB fetched into ' + $pc + '; installing: Windows PE Scripts')) (Format-IbAdkActivity $aa)
Remove-Item -LiteralPath (Join-Path $Work 'adk-activity') -Recurse -Force -ErrorAction SilentlyContinue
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
Check 'effigi licences: SOURCE.txt says where the source is' ((Test-Path -LiteralPath $stx) -and [IO.File]::ReadAllText($stx) -match 'docs/SOURCES\.md') 'missing'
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
$s = New-IbSettings 'R'; $s.Tools['crystaldiskinfo'] = $false; $s.ToolPaths['rodape'] = 'C:\fake'
$tp = @(Get-IbToolPlan $man $s)
$rd = @($tp | Where-Object { $_.Id -eq 'rodape' })[0]; $dm = @($tp | Where-Object { $_.Id -eq 'crystaldiskinfo' })[0]
Check 'tool plan: a local build is in, an unticked tool is out' ($rd.In -and $rd.Why -eq 'your local build' -and -not $dm.In -and $dm.Why -eq 'not ticked') ((Format-IbToolPlan $tp))
Check 'tool plan line names what is left out' ((Format-IbToolPlan $tp) -match 'Left out: .*CrystalDiskInfo.*not ticked') (Format-IbToolPlan $tp)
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
$o = & (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -NoProfile -ExecutionPolicy Bypass -File $bld -AutoBuild -TestConfirm -TestFacts $facts -SettingsPath (Join-Path $Work 'b.json') 2>&1 | Out-String
$c1 = $LASTEXITCODE
$o2 = & (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -NoProfile -ExecutionPolicy Bypass -File $bld -TestTool (Join-Path $PSScriptRoot 'fake-tool.ps1') -TestFacts $facts 2>&1 | Out-String
$c2 = $LASTEXITCODE
$ErrorActionPreference = $eap
Check 'builder: -AutoBuild -TestConfirm without -TestTool is refused' ($c1 -ne 0 -and $o -match 'need -TestTool') ($o.Trim())
Check 'builder: -TestTool without -SettingsPath is refused' ($c2 -ne 0 -and $o2 -match 'need -SettingsPath') ($o2.Trim())

# ---- 272 / 296: the engine refuses a missing settings file, and -Plan against a scratch settings file writes only there
$eng = Join-Path $here 'Build-Ianitor.ps1'
$sysBuild = Join-Path $env:SystemDrive 'IanitorBuild'; $hadSysBuild = Test-Path -LiteralPath $sysBuild
$defBuild = (Get-IbDefaultWork).Dir; $hadDefBuild = Test-Path -LiteralPath $defBuild
$eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
$o = & (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -NoProfile -ExecutionPolicy Bypass -File $eng -Settings (Join-Path $Work 'no-such-settings.json') -Plan 2>&1 | Out-String
$c1 = $LASTEXITCODE; $ErrorActionPreference = $eap
Check 'engine: a missing settings file stops it (no C:\IanitorBuild fallback)' ($c1 -eq 1 -and $o -match 'IANITOR-RESULT fail Not started' -and ((Test-Path -LiteralPath $sysBuild) -eq $hadSysBuild)) ($o.Trim())
$adkHere = Find-IbAdk   # the engine needs both: Deployment Tools (dism.exe) and the PE add-on (Build-Ianitor.ps1)
if ($adkHere.Found -and $adkHere.PeFound) {
    $pc = Join-Path $Work 'plan-case'
    if (Test-Path -LiteralPath $pc) { Remove-Item -LiteralPath $pc -Recurse -Force }
    foreach ($d in @('rodape', '7zip', 'clamav', 'pwsh7')) { New-Item -ItemType Directory -Force -Path (Join-Path $pc $d) | Out-Null }
    foreach ($f in @('rodape\Roda.exe', '7zip\7z.exe', 'clamav\freshclam.exe', 'pwsh7\pwsh.exe', 'install.wim')) { [IO.File]::WriteAllText((Join-Path $pc $f), '') }
    # a RodaPE from 0.4.560 on (Roda 1883B): Roda's own themes, Dark among them, and no Ianitor.xaml
    New-Item -ItemType Directory -Force -Path (Join-Path $pc 'rodape\Themes') | Out-Null; [IO.File]::WriteAllText((Join-Path $pc 'rodape\Themes\Dark.xaml'), '')
    $ps = New-IbSettings $here
    $ps.WorkDir = Join-Path $pc 'work'; $ps.OutputDir = Join-Path $pc 'out'
    $ps.Source.Kind = 'file'; $ps.Source.Path = Join-Path $pc 'install.wim'
    $ps.Tools['clamav'] = $true
    $ps.ToolPaths['rodape'] = Join-Path $pc 'rodape'; $ps.ToolPaths['7zip'] = Join-Path $pc '7zip'; $ps.ToolPaths['clamav'] = Join-Path $pc 'clamav'
    $ps.Tools['pwsh7'] = $true; $ps.ToolPaths['pwsh7'] = Join-Path $pc 'pwsh7'   # PowerShell 7 ticked (2392A)
    $ps.Keyboard = 'de'; $ps.TimeZone = 'GMT Standard Time'; $ps.Output.BootSigning = '2023'
    $psFile = Join-Path $pc 'settings.json'; Save-IbSettings $ps $psFile
    $before = @(Get-ChildItem -LiteralPath $here -Recurse -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.FullName -notlike ($Work + '*') -and $_.FullName -notmatch '\\\.git\\' }).Count
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $o = & (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -NoProfile -ExecutionPolicy Bypass -File $eng -Settings $psFile -Plan 2>&1 | Out-String
    $c1 = $LASTEXITCODE; $ErrorActionPreference = $eap
    $after = @(Get-ChildItem -LiteralPath $here -Recurse -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.FullName -notlike ($Work + '*') -and $_.FullName -notmatch '\\\.git\\' }).Count
    $res = @($o -split "`r?`n" | Where-Object { $_ -match '^IANITOR-RESULT' })[-1]
    Check 'engine -Plan with a scratch settings file: exit 0, not failed' ($c1 -eq 0 -and $res -match '^IANITOR-RESULT (ok|warn)') ([string]$res)
    Check 'engine -Plan: nothing written in the repo, nothing in C:\IanitorBuild or the suggested work folder' ($before -eq $after -and ((Test-Path -LiteralPath $sysBuild) -eq $hadSysBuild) -and ((Test-Path -LiteralPath $defBuild) -eq $hadDefBuild)) ('repo files ' + $before + ' -> ' + $after)
    $pl = Join-Path $ps.WorkDir 'plan'
    $plog = @(Get-ChildItem -LiteralPath (Join-Path $ps.WorkDir 'logs') -Filter 'ianitor-build-*.log' | Sort-Object LastWriteTime)[-1]
    $plt = $(if ($plog) { [IO.File]::ReadAllText($plog.FullName) } else { '' })
    $tmpW = Join-Path $ps.WorkDir 'temp'
    $pst = $(if (Test-Path -LiteralPath (Join-Path $pl 'settings.json')) { [IO.File]::ReadAllText((Join-Path $pl 'settings.json')) } else { '' })
    Check 'engine -Plan: a RodaPE with its own Dark theme keeps Theme = Ianitor (the IanitorPE menu name), no missing-colours note' ($plt.Contains('RodaPE''s own Dark') -and $pst -match '"Theme":\s*"Ianitor"' -and $o -notmatch 'Ianitor colours for RodaPE were not found') ($pst)
    Check 'engine -Plan: temporary files and DISM scratch in <work>\temp, not the Windows drive' ((Test-Path -LiteralPath $tmpW) -and $plt.Contains('Temporary files (DISM scratch, unpacking): ' + $tmpW) -and $plt -match ('/Mount-Image .*/ScratchDir:' + [regex]::Escape($tmpW))) 'no temp folder or no /ScratchDir'
    Check 'engine -Plan: stick.id, keyboard.txt and the contents list are staged' ((Test-Path -LiteralPath (Join-Path $pl 'stick\ianitorpe\stick.id')) -and ([IO.File]::ReadAllText((Join-Path $pl 'stick\ianitorpe\keyboard.txt')) -match '(?m)^de\r?$') -and (Test-Path -LiteralPath (Join-Path $pl 'stick\ianitorpe\whats-on-this-stick.txt'))) 'missing'
    Check 'engine -Plan: no override in a user build, /bootex for 2023 signing, paths only as variables' ((-not ([IO.File]::ReadAllText((Join-Path $pl 'winpeshl.ini')) -match 'override')) -and ([IO.File]::ReadAllText((Join-Path $pl 'makemedia-run.cmd')) -match '/bootex "%IB_PE%" "%IB_ISO%"')) 'wrong'
    Check 'engine -Plan: menu entries start through the windowless launcher' (([IO.File]::ReadAllText((Join-Path $pl 'AppConfig.xml')) -match 'Programs') -and (Test-Path -LiteralPath (Join-Path $pl 'ianitor-run.vbs'))) 'no launcher'
    Check 'engine -Plan: the Wi-Fi drivers folder on the stick has its README (1850A)' (Test-Path -LiteralPath (Join-Path $pl 'stick\ianitorpe\drivers\wifi\README.txt')) 'missing'
    # PowerShell 7 ticked (2390B 2393A): a stick part, "PowerShell 7" in More: Consoles, listed as another maker's program
    $pcons = [regex]::Match([IO.File]::ReadAllText((Join-Path $pl 'AppConfig.xml')), '(?s)<Category Name="More: Consoles".*?</Category>').Value
    $pwhats = [IO.File]::ReadAllText((Join-Path $pl 'stick\ianitorpe\whats-on-this-stick.txt'))
    $pown = [string]@($pwhats -split "`r?`n" | Where-Object { $_ -match "Ianitor's own tools:" })[0]
    Check 'engine -Plan: PowerShell 7 ticked = on the stick, in More: Consoles, among the other makers'' programs' ($plt.Contains('-> <stick>\ianitorpe\pwsh7') -and $plt.Contains('PowerShell 7: launcher ianitor-pwsh7.ps1') -and $pcons.Contains('<Name>PowerShell 7</Name>') -and $pwhats -match 'Programs from other makers: .*PowerShell 7\.7' -and $pown -notmatch 'PowerShell 7') ($pown)
    # job 4: the same plan with this PC's own Windows as the source (a PC that does not fit gets a note, not a failure)
    $ps.Source.Kind = 'thispc'; $ps.Source.Path = ''; $ps.WorkDir = Join-Path $pc 'work-thispc'
    $psFile2 = Join-Path $pc 'settings-thispc.json'; Save-IbSettings $ps $psFile2
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $o = & (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -NoProfile -ExecutionPolicy Bypass -File $eng -Settings $psFile2 -Plan 2>&1 | Out-String
    $c1 = $LASTEXITCODE; $ErrorActionPreference = $eap
    $res = @($o -split "`r?`n" | Where-Object { $_ -match '^IANITOR-RESULT' })[-1]
    $fitsHere = (Test-IbThisPc (Get-IbThisPcFacts)).Fits
    Check ('engine -Plan with this PC''s Windows: exit 0, ' + $(if ($fitsHere) { 'named as the source, its Wi-Fi drivers counted' } else { 'a note says why it does not fit' })) ($c1 -eq 0 -and $res -match '^IANITOR-RESULT (ok|warn)' -and $(if ($fitsHere) { $o -match 'Windows source: this PC.s own Windows' -and $o -match 'Wi-Fi drivers for the stick: \d+ packages' } else { $o -match 'cannot be the Windows source' })) ([string]$res)
} else { Skip-Group 'engine -Plan case (no Windows ADK Deployment Tools plus the PE add-on on this PC)' }

# ---- the hash test always runs (296): with no -ServeFile, a small file of this repo is served
if (-not $ServeFile -and (Get-Command python -ErrorAction SilentlyContinue)) { $ServeFile = Join-Path $here 'LICENSE' }
if (-not $ServeFile) { Skip-Group 'download tests (no python for the local http server)' }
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

# ---- the version (Redactor scheme, 5 Dec 2026: date + that day's release number; numbers only on releases)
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
        # Remove-Item, not SetEnvironmentVariable($gv, $null): on PowerShell 7 that leaves GIT_DIR='' behind, and git
        # then refuses every command ("The empty string is not a valid path")
        Remove-Item -LiteralPath ('Env:' + $gv) -ErrorAction SilentlyContinue
    }
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    & git -C $vr init -q 2>$null; & git -C $vr add VERSION 2>$null
    & git -C $vr commit -q -m r 2>$null
    $ErrorActionPreference = $eap
    Check 'version: git, no tag = development build' ((Get-IbVersionLabel $vr) -eq 'development build') (Get-IbVersionLabel $vr)
    & git -C $vr tag v2026-12-05-01 2>$null
    Check 'version: git, at the tag = the version' ((Get-IbVersionLabel $vr) -eq 'Ianitor 2026-12-05#01') (Get-IbVersionLabel $vr)
    [IO.File]::WriteAllText((Join-Path $vr 'VERSION'), "2026-12-05#01`nchanged`n")
    Check 'version: git, at the tag but changed = development build' ((Get-IbVersionLabel $vr) -eq 'development build') (Get-IbVersionLabel $vr)
    foreach ($gv in $gitVars.Keys) { if ($null -ne $gitVars[$gv]) { [Environment]::SetEnvironmentVariable($gv, $gitVars[$gv]) } }
} else { Skip-Group 'version git cases (no git)' }

# ---- the test agent on COM1 and the VM scripts (1838A, 1840A, 1841C, 1843C; 6 Dec 2026)
# 1840A: off by default, refused in a release build, allowed in a development build
$sa = New-IbSettings 'R' 'W'
Check 'DevAgent: off in new settings' ($sa.Options.Contains('DevAgent') -and -not $sa.Options.DevAgent) ($sa.Options | ConvertTo-Json -Compress)
$sa.Options.DevAgent = $true
Check 'DevAgent: a release build refuses it' ((@(Test-IbReleaseSwitches $sa 'Ianitor 2026-12-05#01')) -contains 'DevAgent') (@(Test-IbReleaseSwitches $sa 'Ianitor 2026-12-05#01') -join ',')
Check 'DevAgent: a development build takes it' (@(Test-IbReleaseSwitches $sa 'development build').Count -eq 0) (@(Test-IbReleaseSwitches $sa 'development build') -join ',')
$sa.Options.DevAgent = $false
Check 'DevAgent: a release build without it is fine' (@(Test-IbReleaseSwitches $sa 'Ianitor 2026-12-05#01').Count -eq 0) 'refused'
$oldA = Join-Path $Work 'old-noagent.json'
[IO.File]::WriteAllText($oldA, '{"SchemaVersion":2,"WorkDir":"W","Options":{"DevOverride":true}}', (New-Object System.Text.UTF8Encoding($false)))
Check 'DevAgent: an older settings file gets it off' ((Read-IbSettings $oldA 'R').Options.DevAgent -eq $false) ((Read-IbSettings $oldA 'R').Options | ConvertTo-Json -Compress)
$man0 = @(Read-IbManifest (Join-Path $here 'tools-manifest.json'))
# 2430: DevOverride and ShowPlanned are refused like DevAgent, and a give-away build refuses all three whatever its label
foreach ($sw in @('DevAgent', 'DevOverride', 'ShowPlanned')) {
    $sx = New-IbSettings 'R' 'W'; $sx.Options[$sw] = $true
    Check ($sw + ': a release build refuses it') ((@(Test-IbReleaseSwitches $sx 'Ianitor 2026-12-05#01')) -contains $sw) (@(Test-IbReleaseSwitches $sx 'Ianitor 2026-12-05#01') -join ',')
    Check ($sw + ': a development build for your own use takes it') (@(Test-IbReleaseSwitches $sx 'development build').Count -eq 0) (@(Test-IbReleaseSwitches $sx 'development build') -join ',')
    $sx.Options.GiveAway = $true
    Check ($sw + ': a give-away build refuses it, even labelled development build') ((@(Test-IbReleaseSwitches $sx 'development build')) -contains $sw) (@(Test-IbReleaseSwitches $sx 'development build') -join ',')
    Check ($sw + ': a give-away build refuses it with no label') ((@(Test-IbReleaseSwitches $sx '')) -contains $sw) (@(Test-IbReleaseSwitches $sx '') -join ',')
    $sx.Options[$sw] = $false
    Check ($sw + ': a give-away build without it is fine') (@(Test-IbReleaseSwitches $sx 'development build').Count -eq 0) (@(Test-IbReleaseSwitches $sx 'development build') -join ',')
}
# 2471: the option is RodaShell; an older file's CairoShell is read once into it and the old key is gone
$oldC = Join-Path $Work 'old-cairo.json'
[IO.File]::WriteAllText($oldC, '{"SchemaVersion":2,"WorkDir":"W","Options":{"CairoShell":true}}', (New-Object System.Text.UTF8Encoding($false)))
$rc2 = Read-IbSettings $oldC 'R'
Check 'RodaShell: new settings have it off, and no CairoShell key' ((New-IbSettings 'R').Options.Contains('RodaShell') -and -not (New-IbSettings 'R').Options.Contains('CairoShell')) ((New-IbSettings 'R').Options | ConvertTo-Json -Compress)
Check 'RodaShell: an older file with CairoShell = true is read once into RodaShell' ($rc2.Options.RodaShell -eq $true -and -not $rc2.Options.Contains('CairoShell')) ($rc2.Options | ConvertTo-Json -Compress)
[IO.File]::WriteAllText($oldC, '{"SchemaVersion":2,"WorkDir":"W","Options":{"CairoShell":true,"RodaShell":false}}', (New-Object System.Text.UTF8Encoding($false)))
Check 'RodaShell: when both keys are there, RodaShell wins' ((Read-IbSettings $oldC 'R').Options.RodaShell -eq $false) ((Read-IbSettings $oldC 'R').Options | ConvertTo-Json -Compress)
# 2431: a folder on ANOTHER partition of the stick's disk is on the stick too (the engine's disk lookup is replaced here)
$origDisk = ${function:Get-IbDiskNumberOfPath}
function Get-IbDiskNumberOfPath([string]$Path) { if ($Path -like 'G:*') { return 7 }; if ($Path -like 'E:*') { return 7 }; return 3 }
$s = New-IbSettings 'R'; $s.WorkDir = 'G:\work'; $s.OutputDir = 'D:\out'
Check 'stick disk: a work folder on a second partition of the stick disk is refused' (@(Get-IbStickProblems $s 'E' -DiskNumber 7).Count -eq 1 -and (@(Get-IbStickProblems $s 'E' -DiskNumber 7))[0] -match 'work folder') (@(Get-IbStickProblems $s 'E' -DiskNumber 7) -join '; ')
Check 'stick disk: without the disk number only the letter counts (as before)' (@(Get-IbStickProblems $s 'E').Count -eq 0) (@(Get-IbStickProblems $s 'E') -join '; ')
Check 'stick disk: another disk is fine' (@(Get-IbStickProblems $s 'E' -DiskNumber 9).Count -eq 0) (@(Get-IbStickProblems $s 'E' -DiskNumber 9) -join '; ')
${function:Get-IbDiskNumberOfPath} = $origDisk
Check 'stick disk: a share path has no disk' ((Get-IbDiskNumberOfPath '\\server\share\x') -eq -1) ([string](Get-IbDiskNumberOfPath '\\server\share\x'))
# 2432: the stick in a settings file counts only with a fresh confirmation
$nowT = [datetime]'2026-12-09T12:00:00'
Check 'stick confirmed: a fresh confirmation is fine' ((Test-IbStickConfirmed ([ordered]@{ Number = 2; Confirmed = '2026-12-09T11:30:00' }) $nowT).Ok) 'refused'
Check 'stick confirmed: one from days ago is refused' (-not (Test-IbStickConfirmed ([ordered]@{ Number = 2; Confirmed = '2026-12-05T11:30:00' }) $nowT).Ok) 'accepted'
Check 'stick confirmed: none at all is refused' (-not (Test-IbStickConfirmed ([ordered]@{ Number = 2 }) $nowT).Ok) 'accepted'
Check 'stick confirmed: rubbish is refused' (-not (Test-IbStickConfirmed ([ordered]@{ Number = 2; Confirmed = 'yesterday-ish' }) $nowT).Ok) 'accepted'
# 2433: a cached download is used only when it is there and its hash fits
$cf = Join-Path $Work 'cached.zip'; [IO.File]::WriteAllText($cf, 'cached')
$cfh = (Get-FileHash -LiteralPath $cf -Algorithm SHA256).Hash.ToLowerInvariant()
Check 'cached download: the right hash is used' (Test-IbCachedFileOk $cf $cfh) 'refused'
Check 'cached download: a file that is not the pinned one is refused' (-not (Test-IbCachedFileOk $cf ('0' * 64))) 'accepted'
Check 'cached download: a missing file is refused' (-not (Test-IbCachedFileOk (Join-Path $Work 'no-such.zip') $cfh)) 'accepted'
Check 'cached download: no pinned hash = the file is enough' (Test-IbCachedFileOk $cf '') 'refused'
# 2452: a GPL source is wanted only when give-away is on AND its tool is wanted
$m2 = @([ordered]@{ id = 'a'; name = 'A'; default = $true }, [ordered]@{ id = 'a-src'; name = 'A src'; sourceOf = 'a' },
        [ordered]@{ id = 'r'; name = 'R'; required = $true }, [ordered]@{ id = 'r-src'; name = 'R src'; sourceOf = 'r' })
$s2 = New-IbSettings 'R'; $s2.Options.GiveAway = $true
Check 'source wanted: give-away on and its tool ticked (default)' (Test-IbToolWanted $m2[1] $s2 $m2) 'not wanted'
$s2.Tools['a'] = $false
Check 'source wanted: give-away on but its tool unticked = not wanted' (-not (Test-IbToolWanted $m2[1] $s2 $m2)) 'wanted'
$s2.ToolPaths['a'] = 'local-build-folder'
Check 'source wanted: its tool unticked but a local build is in = wanted' (Test-IbToolWanted $m2[1] $s2 $m2) 'not wanted'
Check 'source wanted: the source of a required tool follows give-away' (Test-IbToolWanted $m2[3] $s2 $m2) 'not wanted'
$s2.Options.GiveAway = $false
Check 'source wanted: give-away off = never' (-not (Test-IbToolWanted $m2[3] $s2 $m2)) 'wanted'
$s3 = New-IbSettings 'R'; $s3.Options.GiveAway = $true; $s3.Tools['clamav'] = $false
$cl = @(Get-IbToolPlan $man0 $s3 | Where-Object { $_.Id -eq 'clamav-source' })[0]
Check 'source wanted: the real manifest leaves the ClamAV source out when Virus scan is unticked' ($cl -and -not $cl.In) ($cl | ConvertTo-Json -Compress)
# 2456: the work folder DISM needs (a fixed NTFS drive of this PC, not a share)
Check 'work folder: a share is refused' ((Get-IbWorkFolderProblem '\\server\share\build') -match 'network share') (Get-IbWorkFolderProblem '\\server\share\build')
Check 'work folder: the folder of this check (a fixed NTFS drive in test PCs) is fine, or says why not' ($(if ((New-Object System.IO.DriveInfo([IO.Path]::GetPathRoot($Work))).DriveFormat -eq 'NTFS' -and (New-Object System.IO.DriveInfo([IO.Path]::GetPathRoot($Work))).DriveType -eq 'Fixed') { (Get-IbWorkFolderProblem $Work) -eq '' } else { [bool](Get-IbWorkFolderProblem $Work) })) (Get-IbWorkFolderProblem $Work)
Check 'work folder: an empty name is not judged' ((Get-IbWorkFolderProblem '') -eq '') 'judged'
# each build deletes <output>\stick: only one that a build made, or an empty one, may go
$sf = Join-Path $Work 'stickfolder'; if (Test-Path -LiteralPath $sf) { Remove-Item -LiteralPath $sf -Recurse -Force }
New-Item -ItemType Directory -Force -Path $sf | Out-Null
Check 'stick folder: none yet is fine' (-not (Test-IbForeignStickFolder $sf)) 'refused'
New-Item -ItemType Directory -Force -Path (Join-Path $sf 'stick') | Out-Null
Check 'stick folder: an empty one is fine' (-not (Test-IbForeignStickFolder $sf)) 'refused'
[IO.File]::WriteAllText((Join-Path (Join-Path $sf 'stick') 'holiday.txt'), 'mine')
Check 'stick folder: with files of the user it is refused' (Test-IbForeignStickFolder $sf) 'accepted'
New-Item -ItemType Directory -Force -Path (Join-Path (Join-Path $sf 'stick') 'ianitorpe') | Out-Null
Check 'stick folder: one that a build made is fine' (-not (Test-IbForeignStickFolder $sf)) 'refused'
# 2453: PowerShell 7's name no longer says nothing uses it
$pw7 = @($man0 | Where-Object { $_.id -eq 'pwsh7' })[0]
Check 'PowerShell 7: its name in the tools file is plain' ($pw7 -and [string]$pw7.name -eq 'PowerShell 7.7') ([string]$pw7.name)
# 2454: the left-out file's version is read from FileVersion, which 5.1 has (FileVersionRaw is .NET Core only)
$engSrc = [IO.File]::ReadAllText((Join-Path $here 'Build-Ianitor.ps1'))
Check 'left-out version: read from FileVersion, never FileVersionRaw' ($engSrc -match 'VersionInfo\.FileVersion\b' -and $engSrc -notmatch 'FileVersionRaw') 'wrong property'
Check 'left-out version: FileVersion is filled for a Windows file on this PC' (-not [string]::IsNullOrEmpty([string](Get-Item -LiteralPath (Join-Path $env:SystemRoot 'System32\kernel32.dll')).VersionInfo.FileVersion)) 'empty'
# 2477: the two copies of the shared theme file are the same bytes
$th1 = Join-Path $here 'owntools\IanitorTheme.ps1'; $th2 = Join-Path $here 'theming\palette\IanitorTheme.ps1'
Check 'the two IanitorTheme.ps1 copies (owntools, theming\palette) are byte for byte equal' ((Test-Path -LiteralPath $th1) -and (Test-Path -LiteralPath $th2) -and (Get-FileHash -LiteralPath $th1 -Algorithm SHA256).Hash -eq (Get-FileHash -LiteralPath $th2 -Algorithm SHA256).Hash) 'differ or missing'
# the engine itself, in plan mode, from a copy of the engine that looks like a release's source zip (VERSION, no .git)
$rel = Join-Path $Work 'release-copy'
if (Test-Path -LiteralPath $rel) { Remove-Item -LiteralPath $rel -Recurse -Force }
New-Item -ItemType Directory -Force -Path $rel | Out-Null
foreach ($f in @('Build-Ianitor.ps1', 'IanitorBuild.ps1', 'IanitorPe.ps1', 'tools-manifest.json')) { Copy-Item -LiteralPath (Join-Path $here $f) -Destination $rel }
[IO.File]::WriteAllText((Join-Path $rel 'VERSION'), "2026-12-05#01`n")
function Invoke-CheckPlan([bool]$Agent) {
    $sp = New-IbSettings $rel (Join-Path $Work 'release-work'); $sp.Options.DevAgent = $Agent
    $spf = Join-Path $Work ('release-plan-' + $Agent + '.json'); Save-IbSettings $sp $spf
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' }))
    $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $rel 'Build-Ianitor.ps1') + '" -Settings "' + $spf + '" -Plan'
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [Diagnostics.Process]::Start($psi)
    $o = $p.StandardOutput.ReadToEndAsync(); $e = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit(300000)) { try { $p.Kill() } catch { } }
    return @{ Code = $p.ExitCode; Text = ($o.Result + $e.Result) }
}
$pr = Invoke-CheckPlan $true
Check 'DevAgent: the engine refuses it in a release (plan mode)' ($pr.Code -ne 0 -and $pr.Text -match 'never built with DevAgent') ($pr.Code.ToString() + ' ' + (Get-Head $pr.Text))
$pr = Invoke-CheckPlan $false
Check 'DevAgent: the engine goes on in a release without it (plan mode)' ($pr.Text -notmatch 'never built with') (Get-Head $pr.Text)
$eng = [IO.File]::ReadAllText((Join-Path $here 'Build-Ianitor.ps1'))
# every code line that names the agent sits inside "if ($devAgent) { ... }", and the boot line takes it after the overlay
$engL = $eng -split "`r?`n"
$agFrom = [Array]::FindIndex($engL, [Predicate[string]]{ param($l) $l -match '^\s+if \(\$devAgent\) \{\s*$' })
$agTo = [Array]::FindIndex($engL, [Predicate[string]]{ param($l) $l -match 'test agent \(COM1\): off' })
$agOut = @(for ($i = 0; $i -lt $engL.Count; $i++) { if ($engL[$i] -match 'ianitor-agent\.ps1' -and $engL[$i] -notmatch '^\s*#' -and ($i -le $agFrom -or $i -ge $agTo)) { $i + 1 } })
Check 'DevAgent: the engine bakes the agent in only under DevAgent' ($agFrom -gt 0 -and $agTo -gt $agFrom -and $agOut.Count -eq 0 -and $engL[$agFrom - 1] -match '\$agStep = ''''' -and $eng -match '\$ovStep \+ \$agStep \+ \$wifiStep') ('lines outside the DevAgent block: ' + ($agOut -join ', '))

# 1838A: the agent itself, serving a local pipe (its test mode), driven by the host end dev\Invoke-IanitorAgent.ps1
$agent = Join-Path $here 'pe\panel\ianitor-agent.ps1'
$client = Join-Path $here 'dev\Invoke-IanitorAgent.ps1'
$agentPipe = 'ianitor-check-agent-' + $PID
$rodaPipe = 'ianitor-check-roda-' + $PID
$agentLog = Join-Path $Work 'agent.log'
Remove-Item -LiteralPath $agentLog -ErrorAction SilentlyContinue
$ps = (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' }))
$agentP = Start-Process -FilePath $ps -WindowStyle Hidden -PassThru -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $agent, '-Child', '-PipeName', $agentPipe, '-RodaPipe', $rodaPipe, '-Log', $agentLog, '-TestDamage', '3')
# a stand-in for Roda's control channel (1839D): answers one line, then stops
$fakeRoda = Join-Path $Work 'fake-roda.ps1'
[IO.File]::WriteAllText($fakeRoda, ('param([string]$Pipe)' + "`r`n" +
    '$s = New-Object System.IO.Pipes.NamedPipeServerStream($Pipe, [System.IO.Pipes.PipeDirection]::InOut, 1, [System.IO.Pipes.PipeTransmissionMode]::Byte, [System.IO.Pipes.PipeOptions]::None, 65536, 65536)' + "`r`n" +
    '$s.WaitForConnection(); $r = New-Object IO.StreamReader($s); $w = New-Object IO.StreamWriter($s); $w.AutoFlush = $true' + "`r`n" +
    '$q = $r.ReadLine() | ConvertFrom-Json; $w.WriteLine((ConvertTo-Json -Compress @{ ok = $true; result = @{ heard = $q.cmd; name = $q.args.name } })); Start-Sleep -Milliseconds 300; $s.Dispose()' + "`r`n"), [Text.Encoding]::ASCII)
try {
    $ag = { param([hashtable]$A)
        try { $o = & $client -Pipe $agentPipe -TimeoutSec 30 @A 6>$null; return @{ Code = $LASTEXITCODE; Out = ($o | Out-String) } }
        catch { return @{ Code = 99; Out = ('the host end threw: ' + $_.Exception.Message) } } }
    $r = & $ag @{ Op = 'wait' }
    Check 'agent: answers ping (wait)' ($r.Code -eq 0 -and $r.Out -match '"agent":"ianitor-agent"') ($r.Code.ToString() + ' ' + $r.Out)
    $r = & $ag @{ Op = 'run'; Command = 'echo agent-run-ok' }
    Check 'agent: run (cmd)' ($r.Code -eq 0 -and ($r.Out | ConvertFrom-Json).stdout -match 'agent-run-ok' -and ($r.Out | ConvertFrom-Json).exitCode -eq 0) $r.Out
    $r = & $ag @{ Op = 'run'; Shell = 'powershell'; Command = 'Write-Output (6 * 7); exit 3' }
    $j = $r.Out | ConvertFrom-Json
    Check 'agent: run (PowerShell), exit code and no progress noise' ($r.Code -eq 3 -and $j.stdout.Trim() -eq '42' -and $j.exitCode -eq 3 -and -not $j.stderr) $r.Out
    # a long answer: every third piece is damaged on the first send (-TestDamage 3), so the host end must ask again
    $r = & $ag @{ Op = 'run'; Shell = 'powershell'; Command = '1..400 | ForEach-Object { ''L'' + $_.ToString(''D5'') + ''abcdefghijklmnopqrstuvwxyz'' }' }
    $lines = @((($r.Out | ConvertFrom-Json).stdout -split "`r`n") | Where-Object { $_ })
    $okLines = @(for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -eq ('L' + ($i + 1).ToString('D5') + 'abcdefghijklmnopqrstuvwxyz')) { 1 } }).Count
    Check 'agent: damaged pieces are asked for again and the answer is whole' ($r.Code -eq 0 -and $lines.Count -eq 400 -and $okLines -eq 400) ('lines ' + $lines.Count + ', right ' + $okLines)
    $rt = Join-Path $Work 'agent-read.bin'
    $bytes = New-Object byte[] 70000; (New-Object Random 7).NextBytes($bytes); [IO.File]::WriteAllBytes($rt, $bytes)
    $got = Join-Path $Work 'agent-read-got.bin'; Remove-Item -LiteralPath $got -ErrorAction SilentlyContinue
    $r = & $ag @{ Op = 'read'; Path = $rt; Out = $got }
    Check 'agent: read gives the file byte for byte' ($r.Code -eq 0 -and (Test-Path -LiteralPath $got) -and ((Get-FileHash -LiteralPath $got).Hash -eq (Get-FileHash -LiteralPath $rt).Hash)) $r.Out
    $r = & $ag @{ Op = 'read'; Path = (Join-Path $Work 'no-such-file.txt') }
    Check 'agent: read of a missing file is an error, not a hang' ($r.Code -eq 1) ($r.Code.ToString() + ' ' + $r.Out)
    $r = & $ag @{ Op = 'windows' }
    Check 'agent: windows answers' ($r.Code -eq 0 -and $r.Out -match '"how"') $r.Out
    $r = & $ag @{ Op = 'roda'; RodaCmd = 'status' }
    Check 'agent: roda without a channel says so' ($r.Code -eq 0 -and ($r.Out | ConvertFrom-Json).channel -eq $false) $r.Out
    $rodaP = Start-Process -FilePath $ps -WindowStyle Hidden -PassThru -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $fakeRoda, '-Pipe', $rodaPipe)
    Start-Sleep -Seconds 2
    $r = & $ag @{ Op = 'roda'; RodaCmd = 'panel'; RodaArgs = @{ name = 'tools' } }
    Check 'agent: roda passes the question to the channel and brings the answer' ($r.Code -eq 0 -and $r.Out -match '"heard":\s*"panel"' -and $r.Out -match '"name":\s*"tools"') $r.Out
    try { Stop-Process -Id $rodaP.Id -Force -ErrorAction SilentlyContinue } catch { }
    # the same request id twice runs once (the kept answer is sent again); "again" sends kept pieces
    $once = Join-Path $Work 'agent-once.txt'; Remove-Item -LiteralPath $once -ErrorAction SilentlyContinue
    $c = New-Object System.IO.Pipes.NamedPipeClientStream('.', $agentPipe, [System.IO.Pipes.PipeDirection]::InOut)
    $c.Connect(5000)
    $cr = New-Object IO.StreamReader($c); $cw = New-Object IO.StreamWriter($c); $cw.AutoFlush = $true
    [void]$cr.ReadLine()   # hello
    $rq = ConvertTo-Json -Compress @{ id = 4242; op = 'run'; cmd = ('echo x>>"' + $once + '"') }
    $cw.WriteLine($rq); $a1 = $cr.ReadLine()
    $cw.WriteLine($rq); $a2 = $cr.ReadLine()
    $cw.WriteLine('{"id":4242,"op":"again","parts":[1]}'); $a3 = $cr.ReadLine()
    $c.Dispose()
    $nOnce = @(Get-Content -LiteralPath $once -ErrorAction SilentlyContinue).Count
    Check 'agent: the same id twice runs once; again sends the kept piece' ($nOnce -eq 1 -and $a1 -like '@4242 1 1 *' -and $a2 -eq $a1 -and $a3 -eq $a1) ('runs ' + $nOnce + '; ' + $a1 + ' | ' + $a2 + ' | ' + $a3)
} finally {
    try { Stop-Process -Id $agentP.Id -Force -ErrorAction SilentlyContinue } catch { }
}
$at = [IO.File]::ReadAllText($agent)
Check 'agent: names COM1 the way the probe found works' ($at -match 'Enum\\'' \+ \$Device \+ ''\\Device Parameters' -and $at -match 'ACPI\\PNP0501\\1' -and $at -match "pnputil\.exe /restart-device" -and $at -match 'OpenTries') 'PortName / pnputil / retries not found'

# 1843C: every outside adapter (dev\vm-outside\<program>.ps1) has the whole set of functions
$voNeed = @('Get-VoInfo', 'Save-VoScreen', 'Send-VoText', 'Send-VoKey', 'Send-VoKeys', 'Move-VoMouse', 'Invoke-VoClick', 'Invoke-VoDrag', 'Invoke-VoScroll', 'Set-VoCom1Pipe')
foreach ($ad in @(Get-ChildItem -LiteralPath (Join-Path $here 'dev\vm-outside') -Filter '*.ps1' -File)) {
    $tk = $null; $pe2 = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($ad.FullName, [ref]$tk, [ref]$pe2)
    $have = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Name })
    $miss = @($voNeed | Where-Object { $have -notcontains $_ })
    Check ('outside adapter ' + $ad.Name + ' has every function') ($miss.Count -eq 0) ($miss -join ', ')
}
$rv = [IO.File]::ReadAllText((Join-Path $here 'dev\Run-IanitorVm.ps1'))
Check 'Run-IanitorVm: COM1 on the pipe before each Start-VM' (([regex]::Matches($rv, 'Set-TestVmCom1\s+Start-VM')).Count -eq 2 -and ([regex]::Matches($rv, 'Start-VM -Name')).Count -eq 3) 'Set-TestVmCom1 is not right before Start-VM'

# 2466: skipped groups are never silent; with -RequireAll each one is a failure
Write-Host ('skipped groups: ' + $skipped.Count + $(if ($skipped.Count) { ' (' + ($skipped -join '; ') + ')' } else { '' }))
if ($RequireAll -and $skipped.Count) { Write-Host ('FAIL -RequireAll: ' + $skipped.Count + ' group(s) did not run'); $fails += $skipped.Count }
Write-Host ('failures: ' + $fails)
exit $fails
