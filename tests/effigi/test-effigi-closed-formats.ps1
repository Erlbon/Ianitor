<#
  tests\effigi\test-effigi-closed-formats.ps1 - checks the named messages for closed backup formats (decision 2546C,
  10 Dec 2026): Ghost, Acronis, Macrium .mrimg, Veeam, AOMEI, EaseUS, Paragon, Drive Snapshot, ShadowProtect.
  Effigi cannot read them; it says what the file is, why, and the way out. No image is read: small files made here
  under the names. No window is shown.
  Usage:  & '<repo>\tests\effigi\test-effigi-closed-formats.ps1' -Work '<scratch folder>'
  Exit code = number of failures. ASCII only.
#>
param([Parameter(Mandatory = $true)][string]$Work)
$ErrorActionPreference = 'Stop'
$env:IANITOR_TEST_OFFSCREEN = '1'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repo 'owntools\IanitorEffigi.ps1')
$script:fails = 0
function Check([string]$what, [bool]$ok) { if ($ok) { Write-Host ('PASS ' + $what) } else { Write-Host ('FAIL ' + $what) -ForegroundColor Red; $script:fails++ } }

$w = Join-Path $Work 'closed-formats-test'
if (Test-Path -LiteralPath $w) { Remove-Item -LiteralPath $w -Recurse -Force }
New-Item -ItemType Directory -Force -Path $w | Out-Null

$names = @{ 'a.gho' = 'Ghost'; 'a.GHS' = 'Ghost'; 'a.v2i' = 'Ghost'; 'a.sv2i' = 'Ghost'; 'a.tib' = 'Acronis'; 'a.tibx' = 'Acronis'
            'a.mrimg' = 'Macrium Reflect'; 'a.vbk' = 'Veeam'; 'a.vib' = 'Veeam'; 'a.adi' = 'AOMEI'; 'a.pbd' = 'EaseUS'
            'a.pfi' = 'Paragon'; 'a.sna' = 'Drive Snapshot'; 'a.spf' = 'ShadowProtect'; 'a.spi' = 'ShadowProtect' }
$bad = @(foreach ($n in $names.Keys) {
    $m = Get-EffigiClosedFormat $n
    if (-not $m -or $m -notmatch [regex]::Escape($names[$n]) -or $m -notmatch 'cannot read' -or $m -notmatch 'way out') { $n }
})
Check ('1a every closed format has a named message with the way out: ' + ($bad -join ', ')) ($bad.Count -eq 0)
Check '1b the Ghost message names the file ending' ((Get-EffigiClosedFormat 'x.gho') -match '\(\.gho\)')
Check '1c formats Effigi reads, and unknown names, get no closed-format message' (-not (Get-EffigiClosedFormat 'a.vhdx') -and -not (Get-EffigiClosedFormat 'a.mrimgx') -and -not (Get-EffigiClosedFormat 'a.E01') -and -not (Get-EffigiClosedFormat 'a.txt') -and -not (Get-EffigiClosedFormat 'noending'))
Check '1d every message is ASCII' (@($names.Keys | Where-Object { (Get-EffigiClosedFormat $_) -match '[^\x20-\x7E]' }).Count -eq 0)

foreach ($n in @('disk.gho', 'disk.tib', 'disk.tibx')) {
    $p = Join-Path $w $n; [IO.File]::WriteAllBytes($p, [byte[]](1..64))
    $s = Get-EffigiImageSource -Path $p
    Check ('2 ' + $n + ' as the From image: a string with the named message') ($s -is [string] -and $s -eq (Get-EffigiClosedFormat $p) -and $s -notmatch 'This is not one of them')
    $i = Get-EffigiImageInfo $p
    Check ('2 ' + $n + ' Get-EffigiImageInfo: refused with the same message') (-not $i.Ok -and $i.Message -eq (Get-EffigiClosedFormat $p))
}
$p = Join-Path $w 'what.xyz'; [IO.File]::WriteAllBytes($p, [byte[]](1..64))
Check '3 an unknown file still gets the general list of what Effigi reads' ((Get-EffigiImageSource -Path $p) -match 'This is not one of them')

Remove-Item -LiteralPath $w -Recurse -Force
Write-Host ('failures: ' + $script:fails)
exit $script:fails
