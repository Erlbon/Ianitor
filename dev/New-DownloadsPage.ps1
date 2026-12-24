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
$L.Add('This table lists the tools that the builder downloads for the stick.')
$L.Add('')
$L.Add('**How the builder checks a file.** It compares each file with the SHA-256 fingerprint in the table. It does not use a file')
$L.Add('that does not match.')
$L.Add('')
$L.Add('**Where the files come from.** The column "From" has the address. Some addresses are the release page of the maker.')
$L.Add('Others are a release of this project (Erlbon/Ianitor), which holds our own builds and copies of tools. The fingerprint')
$L.Add('proves that the file is the one that we tested.')
$L.Add('')
$L.Add('**What "not pinned yet" means.** The tool has no address and no fingerprint yet. The builder leaves it out, and says so at')
$L.Add('the end of the build.')
$L.Add('')
$L.Add('**Closed freeware** is off until you tick it in the builder, because you must accept its licence yourself.')
$L.Add('')
$L.Add('Windows PE, DISM and the Windows files are not in this list. They come from your own ADK and your own Windows image.')
$L.Add('The builder also downloads pinget from its maker, Devolutions, if it must install the ADK. It checks that file too.')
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
