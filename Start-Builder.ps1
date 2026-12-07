<#
  Start-Builder.ps1 - opens the Ianitor builder with administrator rights (one Windows prompt). Start-Builder.cmd runs
  this; any arguments go on to the window, for example:  Start-Builder.cmd -SettingsPath C:\path\my-settings.json
  The build needs the rights: copype, DISM and MakeWinPEMedia service images and write the stick.
  298: the folder and the arguments go to the window as an argument list, each one quoted, so a folder name with an
  apostrophe (O'Brien) or a space no longer stops the builder before any error can show.
  Part of Ianitor. Licence: MIT. ASCII only.
#>
param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Rest)

function Format-SbArg([string]$A) {
    # one Windows command-line argument: quoted, an inner quote escaped, trailing backslashes doubled before the quote
    $q = [string][char]34; $b = [string][char]92
    $s = $A -replace '"', ($b + $q)
    $m = [regex]::Match($s, '(' + [regex]::Escape($b) + '+)$')
    if ($m.Success) { $s = $s + $m.Groups[1].Value }
    return ($q + $s + $q)
}

$builder = Join-Path $PSScriptRoot 'ianitor-builder.ps1'
# -WindowStyle Hidden on BOTH (2 Dec 2026): Start-Process -WindowStyle Hidden alone made Windows keep the builder's
# first window (the form) hidden too - the window never showed. PowerShell's own -WindowStyle Hidden hides the console
# first, which uses up that "first window" rule, so the form shows (same pair as the PE tools' viewers).
$list = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', (Format-SbArg $builder))
foreach ($r in @($Rest)) { if ($null -ne $r -and $r -ne '') { $list += (Format-SbArg $r) } }
try {
    # Start-Process -WindowStyle Hidden: the window's own PowerShell never shows a console (powershell -WindowStyle
    # Hidden alone draws one first)
    Start-Process -FilePath (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -Verb RunAs -WindowStyle Hidden -ArgumentList ($list -join ' ') -ErrorAction Stop | Out-Null
} catch {
    $msg = 'The Ianitor builder could not start.' + [Environment]::NewLine + [Environment]::NewLine + $_.Exception.Message
    $msg += [Environment]::NewLine + [Environment]::NewLine + 'The builder needs administrator rights. When Windows asks, answer Yes.'
    try {
        Add-Type -AssemblyName System.Windows.Forms
        [void][System.Windows.Forms.MessageBox]::Show($msg, 'Ianitor builder', 'OK', 'Error')
    } catch { Write-Host $msg }
    exit 1
}
exit 0
