# TestFunctions.ps1 - helper for host tests that must exercise a few functions of an own tool's window script without
# opening the window (the script itself builds a form at load time). Dot-source this file, then:
#   $text = Get-IanitorFunctionText -Path <script> -Name 'Fn1','Fn2'
#   . ([scriptblock]::Create($text))        # in the test's own scope: the functions are now defined there
# Nothing here touches a disk, a window or the network. ASCII only.
function Get-IanitorFunctionText {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string[]]$Name)
    $tok = $null; $err = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tok, [ref]$err)
    if ($err.Count) { throw ('parse error in ' + $Path + ': ' + $err[0].Message) }
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($n in $Name) {
        $f = @($ast.FindAll({ param($a) $a -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq $n }, $true))
        if (-not $f.Count) { throw ('function ' + $n + ' not found in ' + $Path) }
        $out.Add($f[0].Extent.Text)
    }
    return ($out -join "`r`n`r`n")
}
