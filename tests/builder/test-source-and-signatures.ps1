# test-source-and-signatures.ps1 - two things of the builder that a new user meets first:
#   1. the version of a zip from GitHub: the zip of a release is that release, the zip of main is a development build
#   2. "Get virus signatures now" before the first build: ClamAV is unpacked where the build looks for it
# Local files only, no network. Exit code = number of failures. ASCII only.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$script:fails = 0
function Check([bool]$Ok, [string]$Name, [string]$Got = '') { if ($Ok) { Write-Host ('OK   ' + $Name) } else { Write-Host ('FAIL ' + $Name + '  ' + $Got); $script:fails++ } }
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('ianitor-t-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
[void](New-Item -ItemType Directory -Path $tmp)
. (Join-Path $repo 'IanitorBuild.ps1')
try {
    Write-Host '1. The version of a zip'
    $z = Join-Path $tmp 'zip'; [void](New-Item -ItemType Directory -Path $z)
    [IO.File]::WriteAllText((Join-Path $z 'VERSION'), "2026-12-05#01`n")
    $src = Join-Path $z 'VERSION.source'
    foreach ($c in @(@('HEAD -> main', 'development build'), @('', 'development build'), @('tag: tools-2026-12-05', 'development build'), @('tag: v2026-12-05-012', 'development build'),
                     @('v2026-12-05-01', 'development build'), @('tag: v2026-12-05-01', 'Ianitor 2026-12-05#01'), @('HEAD -> main, tag: v2026-12-05-01, origin/main', 'Ianitor 2026-12-05#01'))) {
        foreach ($nl in @("`n", "`r`n")) { [IO.File]::WriteAllText($src, ('commit: abc' + $nl + 'names: ' + $c[0] + $nl)); Check ((Get-IbVersionLabel $z) -eq $c[1]) ('names "' + $c[0] + '" = ' + $c[1]) (Get-IbVersionLabel $z) }
    }
    Copy-Item -LiteralPath (Join-Path $repo 'VERSION.source') -Destination $src -Force
    Check ((Get-IbVersionLabel $z) -eq 'development build') 'a copy of the repository folder without .git is a development build' (Get-IbVersionLabel $z)
    Check (([IO.File]::ReadAllText((Join-Path $repo '.gitattributes'))) -match '(?m)^VERSION\.source export-subst\s*$') '.gitattributes lets git fill in VERSION.source'

    Write-Host '2. ClamAV before the first build'
    $pay = Join-Path $tmp 'pay'; [void](New-Item -ItemType Directory -Path $pay); [IO.File]::WriteAllText((Join-Path $pay 'freshclam.exe'), 'fake')
    $work = Join-Path $tmp 'work'; $dir = Join-Path $work 'cache\tools\clamav'; [void](New-Item -ItemType Directory -Force -Path $dir)
    $zip = Join-Path $dir 'clamav.zip'; Compress-Archive -Path (Join-Path $pay '*') -DestinationPath $zip
    $t = [ordered]@{ id = 'clamav'; name = 'Virus scan'; url = 'https://example.invalid/clamav.zip'; sha256 = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant(); size = (Get-Item -LiteralPath $zip).Length; unpack = 'zip' }
    $S = New-IbSettings $repo $work
    $fc = Get-IbFreshclam $S $t
    Check ($fc -is [string] -and (Test-Path -LiteralPath $fc) -and $fc -eq (Join-Path $dir (Join-Path 'unpacked' 'freshclam.exe'))) 'unpacked where the build looks for it' ([string]$fc)
    Check ([IO.File]::ReadAllText((Join-Path $dir 'unpacked-from.txt')) -eq ($t.sha256 + '|clamav.zip')) 'with the stamp of the build, so the build does not unpack it again'
    Remove-Item -LiteralPath $zip -Force
    Check ((Get-IbFreshclam $S $t) -eq $fc) 'already there: nothing is downloaded'
    $S.ToolPaths['clamav'] = Join-Path $tmp 'nowhere'
    $err = ''; try { [void](Get-IbFreshclam $S $t) } catch { $err = $_.Exception.Message }
    Check ($err -like 'Your local build of Virus scan has no freshclam.exe*') 'a local build without freshclam.exe: said in words' $err
    $real = @(Read-IbManifest (Join-Path $repo 'tools-manifest.json') | Where-Object { $_.id -eq 'clamav' })[0]
    Check ($real.url -and $real.sha256 -and $real.unpack -eq 'zip') 'the real tools list has a zip of ClamAV with its hash'
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
Write-Host ('failures: ' + $script:fails)
exit $script:fails
