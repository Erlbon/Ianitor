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
    [IO.File]::WriteAllText($fc, 'another program'); [IO.File]::WriteAllText((Join-Path (Split-Path $fc) 'version.dll'), 'planted')
    Check ((Get-IbFreshclam $S $t) -eq $fc -and [IO.File]::ReadAllText($fc) -eq 'fake' -and -not (Test-Path (Join-Path (Split-Path $fc) 'version.dll'))) 'a freshclam that was changed on this PC is not run: it is unpacked again from the checked zip, without a download'
    $S.ToolPaths['clamav'] = Join-Path $tmp 'nowhere'
    $err = ''; try { [void](Get-IbFreshclam $S $t) } catch { $err = $_.Exception.Message }
    Check ($err -like 'Your local build of Virus scan has no freshclam.exe*') 'a local build without freshclam.exe: said in words' $err
    $real = @(Read-IbManifest (Join-Path $repo 'tools-manifest.json') | Where-Object { $_.id -eq 'clamav' })[0]
    Check ($real.url -and $real.sha256 -and $real.unpack -eq 'zip') 'the real tools list has a zip of ClamAV with its hash'

    Write-Host '3. Programs in the work folder that were changed after the download'
    . (Join-Path $repo 'tests\common\TestFunctions.ps1')
    . ([scriptblock]::Create((Get-IanitorFunctionText -Path (Join-Path $repo 'Build-Ianitor.ps1') -Name 'Get-IbTool', 'Get-IbToolDir')))
    $S = New-IbSettings $repo $work; $Plan = $false; $giveAway = $false
    $zd = Join-Path $work 'cache\tools\7zr'; [void](New-Item -ItemType Directory -Force -Path $zd); $zf = Join-Path $zd '7zr.exe'; [IO.File]::WriteAllText($zf, 'the real 7zr')
    $manifest = @([ordered]@{ id = '7zr'; name = '7zr'; url = 'https://example.invalid/7zr.exe'; sha256 = (Get-FileHash -LiteralPath $zf -Algorithm SHA256).Hash.ToLowerInvariant(); unpack = 'copy'; required = $true })
    $run = Join-Path (Get-IbToolDir '7zr') '7zr.exe'
    [IO.File]::WriteAllText($run, 'another program')
    Check ([IO.File]::ReadAllText((Join-Path (Get-IbToolDir '7zr') '7zr.exe')) -eq 'the real 7zr') 'the build: a changed 7zr is unpacked again from the checked download'
    [IO.File]::WriteAllText($zf, 'another program')
    $err = ''; try { [void](Get-IbToolDir '7zr') } catch { $err = $_.Exception.Message }
    Check ($err -like '7zr is damaged or not complete*') 'the build: a changed download is refused' $err
    # pinget: a made-up zip with a program that Windows has signed
    $signed = Join-Path $PSHOME 'powershell.exe'; $pd = Get-IbPingetDir $work; [void](New-Item -ItemType Directory -Force -Path $pd)
    $pp = Join-Path $tmp 'pp'; [void](New-Item -ItemType Directory -Path $pp); Copy-Item -LiteralPath $signed -Destination (Join-Path $pp 'pinget.exe')
    $pz = Join-Path $pd 'pinget-windows-x64.zip'; Compress-Archive -Path (Join-Path $pp '*') -DestinationPath $pz
    $IbPinget = @{ Version = $IbPinget.Version; Url = 'https://example.invalid/p.zip'; Sha256 = (Get-FileHash -LiteralPath $pz -Algorithm SHA256).Hash.ToLowerInvariant(); Size = (Get-Item -LiteralPath $pz).Length }
    foreach ($n in 'pinget.exe', 'version.dll') { [IO.File]::WriteAllText((Join-Path $pd $n), 'another program') }
    Invoke-IbFetchPinget $S
    Check ((Get-FileHash -LiteralPath (Join-Path $pd 'pinget.exe')).Hash -eq (Get-FileHash -LiteralPath $signed).Hash -and -not (Test-Path -LiteralPath (Join-Path $pd 'version.dll'))) 'pinget: unpacked again from the checked zip, and nothing else stays beside it'

    Write-Host '4. Only administrators can change the folder the programs are in'
    # the test has no administrator rights: this user stands in for the Administrators group
    $me = [Security.Principal.WindowsIdentity]::GetCurrent().User
    $IbAdminSid = $me.Value
    function Test-IbAdmin { return $true }
    $pf = Join-Path $tmp 'protect\cache'; [void](New-Item -ItemType Directory -Force -Path (Join-Path $pf 'tools')); $exe = Join-Path $pf 'tools\x.exe'; [IO.File]::WriteAllText($exe, 'x')
    $a = Get-Acl -LiteralPath $exe; $a.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule((New-Object Security.Principal.SecurityIdentifier('S-1-1-0')), 'FullControl', 'Allow'))); Set-Acl -LiteralPath $exe -AclObject $a
    $sidType = [Security.Principal.SecurityIdentifier]
    function Get-Rights([string]$P) { return ((@((Get-Acl -LiteralPath $P).GetAccessRules($true, $true, $sidType) | ForEach-Object { $_.IdentityReference.Value + '=' + $_.FileSystemRights }) | Sort-Object) -join '; ') }
    $wantR = ((@(($me.Value + '=FullControl'), 'S-1-5-18=FullControl', 'S-1-5-32-545=ReadAndExecute, Synchronize') | Sort-Object) -join '; ')
    $out = Protect-IbFolder $pf
    foreach ($p in @($pf, (Join-Path $pf 'tools'), $exe)) { Check ((Get-Rights $p) -eq $wantR) ('only administrators and Windows can write, everyone can read: ' + $p.Substring($tmp.Length)) ((Get-Rights $p) + ' ' + $out) }
    [IO.File]::WriteAllText((Join-Path $pf 'new.exe'), 'x'); Check ((Get-Rights (Join-Path $pf 'new.exe')) -eq $wantR) 'a new file in it gets the same rights' (Get-Rights (Join-Path $pf 'new.exe'))
    $other = Join-Path $tmp 'other'; [void](New-Item -ItemType Directory -Path $other); $before = (Get-Acl -LiteralPath $other).Sddl
    [void](New-Item -ItemType Junction -Path (Join-Path $pf 'link') -Target $other)
    $out = Protect-IbFolder $pf
    Check ((Get-Acl -LiteralPath $other).Sddl -eq $before -and $out -match 'is a link to another place') 'a link in it: the folder behind the link is not touched, and it is said' $out
    [IO.Directory]::Delete((Join-Path $pf 'link'))
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
Write-Host ('failures: ' + $script:fails)
exit $script:fails
