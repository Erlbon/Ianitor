# Check-Scripts.ps1 - parse check + ASCII check of every Startup doctor script (run before handing anything over)
$bad = 0
foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'owntools') -Filter '*Startup*.ps1') + @(Get-ChildItem -LiteralPath (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'owntools') -Filter 'IanitorHive.ps1') + @(Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.ps1')) {
    $errs = $null
    [void][Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$errs)
    $na = ([regex]::Matches([IO.File]::ReadAllText($f.FullName), '[^\x00-\x7F]')).Count
    '{0,-28} parse errors {1}, non-ASCII {2}' -f $f.Name, $errs.Count, $na
    foreach ($x in @($errs | Select-Object -First 3)) { '   line ' + $x.Extent.StartLineNumber + ': ' + $x.Message }
    if ($errs.Count -or $na) { $bad++ }
}
if ($bad) { 'FAILED: ' + $bad + ' file(s)'; exit 1 } else { 'all clean' }
