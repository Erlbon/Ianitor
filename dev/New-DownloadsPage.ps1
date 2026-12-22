<#
  New-DownloadsPage.ps1 - writes docs\DOWNLOADS.md ("What the build downloads and how it is checked", 1855B) from
  tools-manifest.json, so the page cannot drift from what the builder really fetches. tests\docs\test-downloads-page.ps1
  fails when the committed page is not what this script writes. Run it after every change to tools-manifest.json.

    powershell -File dev\New-DownloadsPage.ps1 [-Out <file>]
#>
param([string]$Out = '')
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
if (-not $Out) { $Out = Join-Path $repo 'docs\DOWNLOADS.md' }
$m = Get-Content -LiteralPath (Join-Path $repo 'tools-manifest.json') -Raw | ConvertFrom-Json

$L = New-Object System.Collections.Generic.List[string]
$L.Add('# What the build downloads and how it is checked')
$L.Add('')
$L.Add('This page is made from `tools-manifest.json` by `dev\New-DownloadsPage.ps1`. Do not edit it by hand.')
$L.Add('')
$L.Add('Ianitor keeps no other maker''s program in this repository. When you build, the builder fetches each tool below from')
$L.Add('the address in the "From" column and compares the file with the SHA-256 fingerprint in the table. Some addresses are')
$L.Add('the maker''s own release page. Others are a release of this project (Erlbon/Ianitor) that holds our own builds and')
$L.Add('copies of tools; the fingerprint is what ties each file to the one we tested. A file that does not match')
$L.Add('is not used. A tool with no address and fingerprint has no pinned download yet: the builder leaves it out and')
$L.Add('says so at the end of the build. Closed freeware is off until you tick it in the builder, because its licence is')
$L.Add('yours to accept. Windows PE, DISM and the Windows files come from your own ADK and Windows image, not from this list.')
$L.Add('')
$L.Add('| Tool | Licence | Closed freeware | On by default | From | SHA-256 | Size |')
$L.Add('|---|---|---|---|---|---|---|')
foreach ($t in $m.tools) {
    $from = 'not pinned yet'; $sha = '-'; $size = '-'
    if ($t.url) { $from = '[' + ([uri]$t.url).Host + '](' + $t.url + ')' }
    if ($t.sha256) { $sha = '`' + $t.sha256 + '`' }
    if ($t.size) { $size = ('{0:N1} MB' -f ($t.size / 1MB)).Replace(',', '.') }
    $name = ([string]$t.name).Replace('|', '/')
    $lic = ([string]$t.licence).Replace('|', '/')
    $L.Add('| ' + $name + ' | ' + $lic + ' | ' + $(if ($t.closed) { 'yes' } else { 'no' }) + ' | ' + $(if ($t.default) { 'yes' } else { 'no' }) + ' | ' + $from + ' | ' + $sha + ' | ' + $size + ' |')
}
$L.Add('')
[IO.File]::WriteAllText($Out, (($L -join "`n")), (New-Object System.Text.UTF8Encoding($false)))
"wrote $Out ($($m.tools.Count) tools)"
