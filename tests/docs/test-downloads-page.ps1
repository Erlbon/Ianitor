param()
# 1855B: docs\DOWNLOADS.md is exactly what dev\New-DownloadsPage.ps1 writes from tools-manifest.json, so the page never
# drifts from what the builder fetches. After changing the manifest, run dev\New-DownloadsPage.ps1. Exit 0 = passed.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('IanitorDl-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.md')
try {
    & (Join-Path $repo 'dev\New-DownloadsPage.ps1') -Out $tmp | Out-Null
    $now = [IO.File]::ReadAllText($tmp)
    # the script writes LF; git checks the page out with CRLF when core.autocrlf is true
    $committed = [IO.File]::ReadAllText((Join-Path $repo 'docs\DOWNLOADS.md')).Replace("`r", '')
    if ($now -ceq $committed) { Write-Host '  OK   docs\DOWNLOADS.md matches tools-manifest.json'; exit 0 }
    Write-Host '  FAIL docs\DOWNLOADS.md is out of date: run dev\New-DownloadsPage.ps1 and commit the page' -ForegroundColor Red; exit 1
} finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
