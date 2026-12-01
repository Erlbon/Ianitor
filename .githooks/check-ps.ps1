# check-ps.ps1 - used by .githooks/pre-commit: every staged .ps1 must parse and be ASCII, every staged .cmd ASCII
# (Ianitor's rule for PE scripts; a broken panel script leaves the PE without its menu). Exit code = files that fail.
param([string[]]$Files)
$bad = 0
foreach ($f in $Files) {
    if (-not (Test-Path -LiteralPath $f)) { continue }
    $t = [IO.File]::ReadAllText((Resolve-Path -LiteralPath $f).Path)
    if ($t -match '[^\x00-\x7F]') { Write-Host ('pre-commit: non-ASCII characters in ' + $f); $bad++ }
    if ($f -like '*.ps1') {
        $e = $null; [void][System.Management.Automation.Language.Parser]::ParseInput($t, [ref]$null, [ref]$e)
        if ($e.Count) { Write-Host ('pre-commit: ' + $f + ' does not parse: ' + $e[0].Message + ' (line ' + $e[0].Extent.StartLineNumber + ')'); $bad++ }
    }
}
exit $bad
