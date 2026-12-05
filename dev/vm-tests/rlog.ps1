# rlog.ps1 - VM round 1 (4 Dec 2026), started by rlog.cmd. Nothing to type.
# Copies every Roda log in the PE to <stick>\t\roda-logs with the time in front of the name (so a later run never
# overwrites an earlier copy: the 22:54 copy from the frozen-taskbar session stays), then shows the lines the round needs
# from ALL copies: R2 search box, R3 Settings steps, warnings and errors. The same text goes to roda-logs\summary.txt.
# WinPE has no findstr.exe; this file replaces rlog.cmd's findstr calls (22:54: "'findstr' is not recognized"). ASCII only.
$ErrorActionPreference = 'Continue'
$stick = Split-Path -Qualifier $PSScriptRoot
$dest = Join-Path $stick 't\roda-logs'
New-Item -ItemType Directory -Force -Path $dest | Out-Null
$stamp = Get-Date -Format 'HHmm'
$found = New-Object System.Collections.Generic.List[string]
foreach ($f in @(Get-ChildItem -LiteralPath 'X:\' -Recurse -File -Filter '*.log' -ErrorAction SilentlyContinue)) {
    if ($f.FullName -match 'roda|cairo') { $found.Add($f.FullName) }
}
foreach ($p in $found) {
    $leaf = Split-Path -Leaf $p
    Copy-Item -LiteralPath $p -Destination (Join-Path $dest ($stamp + '-' + $leaf)) -Force
    Write-Host ('copied ' + $p)
}
if ($found.Count -eq 0) { Write-Host 'No Roda log found on X:.' }

$out = New-Object System.Collections.Generic.List[string]
function Add-Part([string]$Title, [string]$Pattern, [int]$Last) {
    $out.Add('')
    $out.Add('== ' + $Title)
    $hits = @(Get-ChildItem -LiteralPath $dest -File -Filter '*.log' | Sort-Object Name |
              Select-String -Pattern $Pattern -ErrorAction SilentlyContinue)
    if ($hits.Count -eq 0) { $out.Add('   (none)'); return }
    foreach ($h in @($hits | Select-Object -Last $Last)) {
        $line = $h.Filename.Substring(0, [Math]::Min(4, $h.Filename.Length)) + ' ' + $h.Line.Trim()
        if ($line.Length -gt 118) { $line = $line.Substring(0, 118) }
        $out.Add($line)
    }
}
Add-Part 'R2 search box (Programs list)' 'Search box' 6
Add-Part 'R3 Settings steps' 'Settings: |starting |done ' 22
Add-Part 'Warnings and errors (taskbar freeze?)' 'WARN|ERROR|Exception|Unhandled|Fatal|not responding' 14
$out | ForEach-Object { Write-Host $_ }
$out | Set-Content -LiteralPath (Join-Path $dest 'summary.txt') -Encoding ascii
Write-Host ''
Write-Host ('Files in ' + $dest + ':')
Get-ChildItem -LiteralPath $dest -File | ForEach-Object { Write-Host ('  ' + $_.Name) }
