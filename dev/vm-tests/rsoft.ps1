# rsoft.ps1 - VM round 1 (4 Dec 2026), started by rsoft.cmd / rsoft-off.cmd. Nothing to type.
# R9 test: Roda's windows stop painting after a vmconnect reconnect (a display change). This sets Roda's own
# "Force software rendering" (settings key ForceSoftwareRendering) in BOTH copies of Roda's settings.json: the stick's
# <stick>\ianitorpe\roda\settings.json (read first, kept across reboots) and X:'s %LOCALAPPDATA%\Roda\settings.json.
# A copy of each file is kept beside it as settings.json.before-rsoft (first run only). Only that one key changes:
# the text is edited in place, never re-serialized. -Off sets it back to false. ASCII only.
param([switch]$Off)
$ErrorActionPreference = 'Stop'
$value = $(if ($Off) { 'false' } else { 'true' })
$stick = Split-Path -Qualifier $PSScriptRoot
$files = @((Join-Path $stick 'ianitorpe\roda\settings.json'), (Join-Path $env:LOCALAPPDATA 'Roda\settings.json'))
foreach ($f in $files) {
    if (-not (Test-Path -LiteralPath $f)) { Write-Host ('not there (skipped): ' + $f); continue }
    $text = [IO.File]::ReadAllText($f)
    $keep = $f + '.before-rsoft'
    if (-not (Test-Path -LiteralPath $keep)) { [IO.File]::WriteAllText($keep, $text) }
    if ($text -match '"ForceSoftwareRendering"\s*:\s*(true|false)') {
        $new = [regex]::Replace($text, '"ForceSoftwareRendering"\s*:\s*(true|false)', ('"ForceSoftwareRendering":' + $value))
    } else {
        $i = $text.IndexOf('{')
        if ($i -lt 0) { Write-Host ('not a JSON object (skipped): ' + $f); continue }
        $rest = $text.Substring($i + 1).TrimStart()
        $sep = $(if ($rest.StartsWith('}')) { '' } else { ',' })
        $new = $text.Substring(0, $i + 1) + '"ForceSoftwareRendering":' + $value + $sep + $text.Substring($i + 1)
    }
    try { $null = $new | ConvertFrom-Json } catch { Write-Host ('the edit would break the file, nothing written: ' + $f); continue }
    [IO.File]::WriteAllText($f, $new)
    Write-Host ('ForceSoftwareRendering = ' + $value + ' in ' + $f)
}
Write-Host ''
Write-Host 'Now use the panel''s Restart desktop, so Roda starts again with this setting.'
