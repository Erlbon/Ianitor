<#
  check.ps1 - tests for the Ianitor builder files. Writes only under -Work (a scratch folder you give it).
    powershell -File check.ps1 -Work <scratch folder> -CatalogCab <products.cab> [-ServeFile <file to serve>]
  - parse + ASCII check of every builder file
  - the WHOLE repo (216A, 1 Dec 2026): every .ps1 parses and is ASCII, every .cmd is ASCII, and no file git would
    commit names a private path (a PC's C:\Temp / C:\Dev / C:\Users folder, the home server, a share address)
  - the manifest's stick/web parts are well formed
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
New-Item -ItemType Directory -Force -Path $Work | Out-Null
# a build PC's folders (C:\Temp, C:\Dev, a real C:\Users\<name>), the home server, a share address. Allowed: X: (the
# PE's own drive), another drive's Users folder (a target in examples), Windows' own Default/Public profiles and the
# made-up test users (alice, bob, anna, Oyvind).
$privatePath = '(?i)\b[A-W]:\\(Temp|Dev)\\|\bC:\\Users\\(?!(Default|Public|alice|bob|anna|Oyvind)\\)|homeserver|\\\\\d+\.\d+\.\d+\.\d+'

foreach ($f in @('IanitorBuild.ps1', 'IanitorPe.ps1', 'Build-Ianitor.ps1', 'pe\w11ppi-start.cmd', 'ianitor-builder.ps1', 'tests\builder\fake-tool.ps1', 'tests\builder\check.ps1', 'tests\builder\compare-python.ps1', 'Start-Builder.cmd', 'tools-manifest.json', 'README.md', 'LICENSE', '.gitignore')) {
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

$s = New-IbSettings 'R'; $s.WorkDir = $Work; $s.Tools['dmde'] = $true
$sp = Join-Path $Work 'settings.json'; Save-IbSettings $s $sp
$r = Read-IbSettings $sp 'R2'
Check 'settings round trip' ($r.WorkDir -eq $Work -and $r.Tools['dmde'] -eq $true -and $r.RepoRoot -eq 'R2' -and $r.Source.Kind -eq 'download') ($r | ConvertTo-Json -Depth 4)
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
        Check 'download, wrong hash refused' ($err -match 'hash mismatch' -and -not (Test-Path -LiteralPath $to2) -and -not (Test-Path -LiteralPath ($to2 + '.part'))) $err
        $err = ''
        try { Save-IbDownload $url (Join-Path $Work 'dl\size.bin') $good ($size + 1) } catch { $err = $_.Exception.Message }
        Check 'download, wrong size refused' ($err -match 'expected') $err
    } finally { try { Stop-Process -Id $srv.Id -Force } catch { } }
}

Write-Host ('failures: ' + $fails)
exit $fails
