<#
  New-IanitorRelease.ps1 - make an Ianitor release: the next version number, a commit that writes it to VERSION, and
  the git tag. Part of Ianitor. Licence: MIT (see LICENSE in the repo).

  The scheme is Redactor's (Erlend, 5 Dec 2026): the date + that day's release number, "2026-12-05#01" in the app,
  "v2026-12-05-01" as the tag. Only releases get a number; every other build says "development build".

    powershell -File dev\New-IanitorRelease.ps1 [-Push] [-GitHubRelease [-Prerelease]] [-Notes <text>] [-WhatIf]

  - Refuses when anything is staged, when HEAD is not on main, or when the tag already exists.
  - Commits only VERSION (other changed files in the folder are left alone and are not part of the release).
  - -Push sends main and the tag to origin; -GitHubRelease (with -Push) also makes the GitHub release with gh.
  ASCII only.
#>
param([switch]$Push, [switch]$GitHubRelease, [switch]$Prerelease, [string]$Notes = '', [switch]$WhatIf)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'IanitorBuild.ps1')

function Invoke-Git {
    $out = & git -C $root @args
    if ($LASTEXITCODE -ne 0) { throw ('git ' + ($args -join ' ') + ' failed (' + $LASTEXITCODE + ')') }
    return $out
}

$branch = [string](Invoke-Git rev-parse --abbrev-ref HEAD)
if ($branch -ne 'main') { throw ('Releases are made from main; this folder is on ' + $branch + '.') }
& git -C $root diff --cached --quiet
if ($LASTEXITCODE -ne 0) { throw 'Something is staged already. Commit or unstage it first; a release commit holds only VERSION.' }

$old = Read-IbVersion $root
$new = Get-IbNextVersion $old
$tag = ConvertTo-IbTag $new
if (@(Invoke-Git tag --list $tag).Count) { throw ('The tag ' + $tag + ' exists already.') }
$dirty = @(Invoke-Git status --porcelain --untracked-files=no)

Write-Host ('Release: ' + $new + '  (tag ' + $tag + ', after ' + $(if ($old) { $old } else { 'none' }) + ')')
if ($dirty.Count) { Write-Host ('Note: ' + $dirty.Count + ' changed file(s) in this folder are NOT part of the release.') }
if ($WhatIf) { Write-Host 'WhatIf: nothing written.'; exit 0 }

[IO.File]::WriteAllText((Join-Path $root 'VERSION'), ($new + "`n"), (New-Object Text.UTF8Encoding $false))
Invoke-Git add -- VERSION | Out-Null
$msgFile = Join-Path $root '.git\IANITOR_RELEASE_MSG'
[IO.File]::WriteAllText($msgFile, ('Release Ianitor ' + $new + ' (tag ' + $tag + ')' + "`n"), (New-Object Text.UTF8Encoding $false))
try { Invoke-Git commit -q -F $msgFile -- VERSION | Out-Null } finally { Remove-Item -LiteralPath $msgFile -ErrorAction SilentlyContinue }
Invoke-Git tag -a $tag -m ('Ianitor ' + $new) | Out-Null
Write-Host ('Committed and tagged ' + $tag + '.')

if ($Push) {
    Invoke-Git push origin main | Out-Null
    Invoke-Git push origin $tag | Out-Null
    Write-Host 'Pushed main and the tag.'
    if ($GitHubRelease) {
        $ghArgs = @('release', 'create', $tag, '--repo', 'Erlbon/Ianitor', '--title', ('Ianitor ' + $new), '--verify-tag')
        if ($Prerelease) { $ghArgs += '--prerelease' }
        if ($Notes) { $ghArgs += @('--notes', $Notes) } else { $ghArgs += @('--notes', ('Ianitor ' + $new)) }
        & gh @ghArgs
        if ($LASTEXITCODE -ne 0) { throw 'gh release create failed; the tag is pushed, make the release by hand.' }
    }
}
