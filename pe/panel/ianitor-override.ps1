<#
  ianitor-override.ps1 - boot overlay for the dev loop. Runs after wpeinit, first in the splash's winpeshl line (output to
  nul, so no console of its own flashes; 30 Nov), BEFORE ianitor-notae.ps1 and the panel. It copies panel/notae scripts and the Cairo menu config from the stick's \ianitorpe\override\ OVER the baked copies,
  so panel and menu tweaks can be tested with `Run-IanitorVm.ps1 -Override` + a reboot instead of a full PE rebuild.
  No \ianitorpe\override folder on the STICK (256: no other drive counts) => the baked files are used unchanged. A .ps1 that does not parse is SKIPPED, so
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

# find the override folder (256): ONLY on the stick, the drive with \ianitorpe\stick.id or \w11ppi\stick.id (the panel's
# Find-Stick rule: never X: or a network drive, C: last). A customer's disk or another drive with an \ianitorpe\override
# folder is never used. Run-IanitorVm.ps1 -Override drops the files in the stick's \ianitorpe\override.
$stick = $null
$drives = @(); try { $drives = @([System.IO.DriveInfo]::GetDrives()) } catch { }
foreach ($d in (@($drives | Where-Object { $_.Name -notlike 'C*' }) + @($drives | Where-Object { $_.Name -like 'C*' }))) {
    try {
        $l = $d.Name.Substring(0, 1).ToUpper()
        if ($l -eq 'X' -or $d.DriveType -eq [System.IO.DriveType]::Network -or -not $d.IsReady) { continue }
        if ([System.IO.File]::Exists($d.Name + 'ianitorpe\stick.id') -or [System.IO.File]::Exists($d.Name + 'w11ppi\stick.id')) { $stick = $l + ':'; break }
    } catch { }
}
if (-not $stick) { Write-Ov 'no stick found (no \ianitorpe\stick.id or \w11ppi\stick.id); using the baked files'; return }
$over = "$stick\ianitorpe\override"
if (-not (Test-Path -LiteralPath $over)) { Write-Ov "no $over on the stick; using the baked files"; return }
Write-Ov "override folder: $over"
$copied = New-Object System.Collections.Generic.List[string]

$sys = Join-Path $env:SystemRoot 'System32'
# scripts (.ps1/.cmd) -> System32, over the baked copies. Parse-check each .ps1 first.
foreach ($f in @(Get-ChildItem -LiteralPath $over -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.ps1', '.cmd' })) {
    try {
        if ($f.Extension -eq '.ps1') {
            $perr = $null
            [void][System.Management.Automation.Language.Parser]::ParseInput([IO.File]::ReadAllText($f.FullName), [ref]$null, [ref]$perr)
            if ($perr.Count) { Write-Ov ("SKIP {0}: does not parse ({1})" -f $f.Name, $perr[0].Message); continue }
        }
        Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $sys $f.Name) -Force -ErrorAction Stop
        Write-Ov ("copied {0} -> System32" -f $f.Name); $copied.Add($f.Name)
    } catch { Write-Ov ("FAILED {0}: {1}" -f $f.Name, $_.Exception.Message) }
}

# Roda menu config + settings -> the SYSTEM profile (Roda reads them there, 439A), if present in the override folder.
# The old name CairoAppConfig.xml in the override folder still counts.
$prof = Join-Path $sys 'config\systemprofile'
foreach ($pair in @(
        @('CairoAppConfig.xml', (Join-Path $prof 'AppData\Roaming\Roda\AppConfig.xml')),
        @('AppConfig.xml', (Join-Path $prof 'AppData\Roaming\Roda\AppConfig.xml')),
        @('settings.json', (Join-Path $prof 'AppData\Local\Roda\settings.json')))) {
    $src = Join-Path $over $pair[0]
    if (Test-Path -LiteralPath $src) {
        try {
            New-Item -ItemType Directory -Force -Path (Split-Path $pair[1]) -ErrorAction Stop | Out-Null
            Copy-Item -LiteralPath $src -Destination $pair[1] -Force -ErrorAction Stop
            Write-Ov ("copied {0} -> profile" -f $pair[0]); $copied.Add($pair[0])
        } catch { Write-Ov ("FAILED {0}: {1}" -f $pair[0], $_.Exception.Message) }
    }
}
# 256: tell the desktop. ianitor-notae.ps1 (it runs next) shows an "Override" line while this file exists:
# line 1 the folder, then one copied file per line.
if ($copied.Count) {
    try { [IO.File]::WriteAllLines('X:\ianitor-override.txt', [string[]](@($over) + $copied), [Text.Encoding]::ASCII) } catch { Write-Ov ('could not write X:\ianitor-override.txt: ' + $_.Exception.Message) }
}
Write-Ov 'ianitor-override: done'
