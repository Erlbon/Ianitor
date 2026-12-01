<#
  ianitor-override.ps1 - boot overlay for the dev loop. Runs after wpeinit, first in the splash's winpeshl line (output to
  nul, so no console of its own flashes; 30 Nov), BEFORE ianitor-notae.ps1 and the panel. It copies panel/notae scripts and the Cairo menu config from the stick's \ianitorpe\override\ OVER the baked copies,
  so panel and menu tweaks can be tested with `Run-IanitorVm.ps1 -Override` + a reboot instead of a full PE rebuild.
  No \ianitorpe\override folder on any drive => the baked files are used unchanged. A .ps1 that does not parse is SKIPPED, so
  a broken stick script cannot brick boot (the winpeshl cmd-menu fallback is a last resort, not a licence to ship one).
  Log: X:\ianitor-override.log. Must EXIT (not loop): winpeshl runs it to the end, then runs notae, then the panel.
#>
$ErrorActionPreference = 'Continue'
$log = 'X:\ianitor-override.log'
function Write-Ov([string]$m) {
    try { Add-Content -Path $log -Value ((Get-Date -Format 'HH:mm:ss') + ' ' + $m) } catch { }
    try { Write-Host $m } catch { }
}
Write-Ov 'ianitor-override: start'

# find the override folder: \ianitorpe\override on any drive C..Z except X (the RAM disk). The stick's data partition carries
# \w11ppi\stick.id and \ianitorpe\, so \ianitorpe\override there is where Run-IanitorVm.ps1 -Override drops the files.
$over = $null
foreach ($n in 67..90) {
    $dl = [char]$n
    if ($dl -eq 'X') { continue }
    $p = "${dl}:\ianitorpe\override"
    try { if (Test-Path -LiteralPath $p) { $over = $p; break } } catch { }
}
if (-not $over) { Write-Ov 'no \ianitorpe\override on any drive; using the baked files'; return }
Write-Ov "override folder: $over"

$sys = Join-Path $env:SystemRoot 'System32'
# scripts (.ps1/.cmd) -> System32, over the baked copies. Parse-check each .ps1 first.
foreach ($f in @(Get-ChildItem -LiteralPath $over -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.ps1', '.cmd' })) {
    try {
        if ($f.Extension -eq '.ps1') {
            $perr = $null
            [void][System.Management.Automation.Language.Parser]::ParseInput([IO.File]::ReadAllText($f.FullName), [ref]$null, [ref]$perr)
            if ($perr.Count) { Write-Ov ("SKIP {0}: does not parse ({1})" -f $f.Name, $perr[0].Message); continue }
        }
        Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $sys $f.Name) -Force
        Write-Ov ("copied {0} -> System32" -f $f.Name)
    } catch { Write-Ov ("FAILED {0}: {1}" -f $f.Name, $_.Exception.Message) }
}

# Cairo menu config + settings -> the SYSTEM profile (Cairo reads them there), if present in the override folder
$prof = Join-Path $sys 'config\systemprofile'
foreach ($pair in @(
        @('CairoAppConfig.xml', (Join-Path $prof 'AppData\Roaming\CairoAppConfig.xml')),
        @('settings.json', (Join-Path $prof 'AppData\Local\Cairo Desktop\settings.json')))) {
    $src = Join-Path $over $pair[0]
    if (Test-Path -LiteralPath $src) {
        try {
            New-Item -ItemType Directory -Force -Path (Split-Path $pair[1]) | Out-Null
            Copy-Item -LiteralPath $src -Destination $pair[1] -Force
            Write-Ov ("copied {0} -> profile" -f $pair[0])
        } catch { Write-Ov ("FAILED {0}: {1}" -f $pair[0], $_.Exception.Message) }
    }
}
Write-Ov 'ianitor-override: done'
