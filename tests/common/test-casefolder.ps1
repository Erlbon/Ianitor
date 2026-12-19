# test-casefolder.ps1 - unit tests for Task 6 optional per-PC Rescue Case Folder helpers in IanitorCommon.ps1.
$ErrorActionPreference = 'Stop'
$env:IANITOR_TEST_OFFSCREEN = '1'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$script:ok = 0; $script:fail = 0
function Check([bool]$Pass, [string]$Name, [string]$Detail = '') {
    if ($Pass) { $script:ok++; '{0,-4} {1}' -f 'OK', $Name } else { $script:fail++; '{0,-4} {1}  {2}' -f 'FAIL', $Name, $Detail }
}

. (Join-Path $repo 'owntools\IanitorCommon.ps1')

$tmpRoot = Join-Path ([IO.Path]::GetTempPath()) ('ianitor-case-test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $tmpRoot | Out-Null
$origEnv = $env:IANITOR_CASE_DIR
try {
    $env:IANITOR_CASE_DIR = $null

    # 1. Default behavior when no case is active
    Check ($null -eq (Get-IanitorCaseDir -StickRoot $tmpRoot)) '1a Get-IanitorCaseDir returns null when no case is active'
    $defLog = Get-IanitorLogDir -StickRoot $tmpRoot
    Check ($defLog -eq (Join-Path ($tmpRoot + '\') 'ianitorpe\logs')) '1b Get-IanitorLogDir defaults to <stick>\ianitorpe\logs when no case is active' $defLog

    # 2. Start-IanitorCase creates sanitized folder, case-info.txt, active-case.txt, and sets IANITOR_CASE_DIR
    $caseDir = Start-IanitorCase -Name 'Customer PC / #42!' -StickRoot $tmpRoot
    Check (Test-Path -LiteralPath $caseDir) '2a Start-IanitorCase creates the case directory' $caseDir
    Check ((Split-Path -Leaf $caseDir) -match '^Customer-PC-42-\d{8}-\d{6}$') '2b Start-IanitorCase sanitizes the case name and appends a timestamp' (Split-Path -Leaf $caseDir)
    Check (Test-Path -LiteralPath (Join-Path $caseDir 'case-info.txt')) '2c Start-IanitorCase writes case-info.txt'
    Check ($env:IANITOR_CASE_DIR -eq $caseDir) '2d Start-IanitorCase sets IANITOR_CASE_DIR'
    Check ((Get-IanitorLogDir -StickRoot $tmpRoot) -eq $caseDir) '2e Get-IanitorLogDir returns the active case directory'

    # 3. Marker file works even when IANITOR_CASE_DIR env var is cleared (e.g. a sibling process)
    $env:IANITOR_CASE_DIR = $null
    Check ((Get-IanitorCaseDir -StickRoot $tmpRoot) -eq $caseDir) '3a Get-IanitorCaseDir reads <stick>\ianitorpe\active-case.txt when env var is absent'

    # 4. Path traversal and X: RAM disk are rejected in IANITOR_CASE_DIR
    $env:IANITOR_CASE_DIR = 'E:\ianitorpe\cases\..\escape'
    Check ((Get-IanitorCaseDir -StickRoot $tmpRoot) -eq $caseDir) '4a Get-IanitorCaseDir ignores .. traversal in env var'
    $env:IANITOR_CASE_DIR = 'X:\case'
    Check ((Get-IanitorCaseDir -StickRoot $tmpRoot) -eq $caseDir) '4b Get-IanitorCaseDir ignores X: RAM disk in env var'
    $env:IANITOR_CASE_DIR = $caseDir

    # 5. Export-IanitorCaseBundle copies matching files without clobbering existing names and writes INDEX.txt
    $srcLogs = Join-Path $tmpRoot 'ianitorpe\logs'
    New-Item -ItemType Directory -Force -Path $srcLogs | Out-Null
    [IO.File]::WriteAllText((Join-Path $srcLogs 'bootfix.log'), 'bootfix ok')
    [IO.File]::WriteAllText((Join-Path $srcLogs 'case-info.txt'), 'duplicate name')
    $bundle = Export-IanitorCaseBundle -CaseDir $caseDir -SourceDirs @($srcLogs)
    Check ($bundle.CopiedCount -eq 2) '5a Export-IanitorCaseBundle copies both source files' ("copied=$($bundle.CopiedCount)")
    Check (Test-Path -LiteralPath (Join-Path $caseDir 'bootfix.log')) '5b Export-IanitorCaseBundle copies bootfix.log into case folder'
    Check (Test-Path -LiteralPath (Join-Path $caseDir 'case-info-2.txt')) '5c Export-IanitorCaseBundle suffixes duplicate filenames instead of overwriting'
    Check (Test-Path -LiteralPath $bundle.IndexPath) '5d Export-IanitorCaseBundle writes INDEX.txt'
    $idxText = [IO.File]::ReadAllText($bundle.IndexPath)
    Check ($idxText -match 'bootfix\.log' -and $idxText -match 'case-info-2\.txt') '5e INDEX.txt lists exported files'

    # 6. Stop-IanitorCase clears both env var and active-case.txt, restoring default <stick>\ianitorpe\logs
    Stop-IanitorCase -StickRoot $tmpRoot
    Check ([string]::IsNullOrEmpty($env:IANITOR_CASE_DIR)) '6a Stop-IanitorCase clears IANITOR_CASE_DIR'
    Check ($null -eq (Get-IanitorCaseDir -StickRoot $tmpRoot)) '6b Stop-IanitorCase removes active-case.txt'
    Check ((Get-IanitorLogDir -StickRoot $tmpRoot) -eq (Join-Path ($tmpRoot + '\') 'ianitorpe\logs')) '6c Get-IanitorLogDir returns to default logs dir after Stop-IanitorCase'
} finally {
    $env:IANITOR_CASE_DIR = $origEnv
    Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
}

''
'{0} passed, {1} failed' -f $script:ok, $script:fail
if ($script:fail) { exit 1 } else { exit 0 }
