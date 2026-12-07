# Run-UiTest.ps1 - host test of ianitor-virusscan.ps1 against the fake target (test tool; ASCII only).
# Copies the tool + theme from the repo's owntools into tests\clamav\tool, runs one auto-scan with a render, kills it
# after -TimeoutSec. -Engine = a ClamAV engine folder (clamscan.exe); -Db = a signature folder (default tests\clamav\db).
param([Parameter(Mandatory)][string]$Engine, [string]$Kind = 'quick', [string]$Png = 'quick.png', [int]$TimeoutSec = 180,
      [string]$Db = '', [int]$Height = 0, [switch]$Quarantine)
$t = $PSScriptRoot
$src = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'owntools'
New-Item -ItemType Directory -Force (Join-Path $t 'tool'), (Join-Path $t 'logs'), (Join-Path $t 'render') | Out-Null
foreach ($f in 'ianitor-virusscan.ps1', 'IanitorQuarantine.ps1', 'IanitorTheme.ps1', 'IanitorCommon.ps1') { Copy-Item (Join-Path $src $f) (Join-Path $t 'tool') -Force }
if (-not $Db) { $Db = Join-Path $t 'db' }
$out = Join-Path $t ('logs\ui-' + $Kind + '.out')
# 296: -Quarantine moves files, so it works on a copy of fake-target in a temp folder, never on the repo's own tree
$fake = Join-Path $t 'fake-target'
$tmpTarget = $null
if ($Quarantine) {
    $tmpTarget = Join-Path ([IO.Path]::GetTempPath()) ('ianitor-uitest-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    Copy-Item -LiteralPath $fake -Destination $tmpTarget -Recurse
    $fake = $tmpTarget
}
$a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + (Join-Path $t 'tool\ianitor-virusscan.ps1') + '"'),
       '-Engine', ('"' + $Engine + '"'), '-Database', ('"' + $Db + '"'),
       '-Target', ('"' + $fake + '"'), '-LogDir', ('"' + (Join-Path $t 'logs') + '"'),
       '-RenderPng', ('"' + (Join-Path $t ('render\' + $Png)) + '"'))
if ($Kind -ne 'none') { $a += @('-AutoScan', $Kind) }
if ($Height) { $a += @('-TestHeight', $Height) }
if ($Quarantine) { $a += '-TestQuarantine' }
$p = Start-Process -FilePath (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -ArgumentList $a -PassThru -RedirectStandardOutput $out -RedirectStandardError ($out + '.err')
if (-not $p.WaitForExit($TimeoutSec * 1000)) { Stop-Process -Id $p.Id -Force; 'TIMEOUT' }
'exit ' + $p.ExitCode
Get-Content $out, ($out + '.err') -ErrorAction SilentlyContinue
if ($tmpTarget) { Remove-Item -LiteralPath $tmpTarget -Recurse -Force -ErrorAction SilentlyContinue }
