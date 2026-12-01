# check.ps1 - parse check + ASCII check of every Footgun PE script (the Ianitor rule for PE scripts)
$files = Get-ChildItem -LiteralPath (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'footgun') -Filter '*.ps1' | Where-Object { $_.Name -match '^(ianitor-footgun|IanitorWipe)' }
$bad = 0
foreach ($f in $files) {
    $text = [System.IO.File]::ReadAllText($f.FullName)
    $errs = $null; $tok = $null
    [void][System.Management.Automation.Language.Parser]::ParseInput($text, [ref]$tok, [ref]$errs)
    $non = 0; foreach ($ch in $text.ToCharArray()) { if ([int]$ch -gt 126 -or ([int]$ch -lt 32 -and $ch -ne "`r" -and $ch -ne "`n" -and $ch -ne "`t")) { $non++ } }
    $state = 'OK'; if ($errs.Count -or $non) { $state = 'BAD'; $bad++ }
    '{0,-28} parse errors {1}, non-ASCII {2}  {3}' -f $f.Name, $errs.Count, $non, $state
    foreach ($e in $errs) { '   line {0}: {1}' -f $e.Extent.StartLineNumber, $e.Message }
}
if ($bad) { 'FAILED'; exit 1 } else { 'ALL OK' }
