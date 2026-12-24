# test-journal-place.ps1 - where Litmus keeps the journal of a quick probe on a live system without an IanitorPE stick:
# on a drive the user picks, never in memory and never on the drive under test, and found there again after a restart.
# Takes the functions out of ianitor-fakecheck.ps1 and gives them folders as drives: no window, no real drive.
# Exit 0 = all passed.
$ErrorActionPreference = 'Stop'
$tool = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'owntools/ianitor-fakecheck.ps1'
$ast = [System.Management.Automation.Language.Parser]::ParseFile($tool, [ref]$null, [ref]$null)
$want = 'Get-FcJournalDir', 'Test-FcNeedsJournalDrive', 'Select-FcJournalDir', 'Get-FcJournalFile'
foreach ($f in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)) {
    if ($want -contains $f.Name) { . ([scriptblock]::Create($f.Extent.Text)) }
}
$script:fail = 0; $script:ok = 0
function Check([string]$Name, [bool]$Pass, [string]$Detail = '') {
    if ($Pass) { $script:ok++; '{0,-4} {1}' -f 'OK', $Name } else { $script:fail++; '{0,-4} {1}  {2}' -f 'FAIL', $Name, $Detail }
}

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('ianitor-fakecheck-place-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$one = Join-Path $tmp 'one'; $two = Join-Path $tmp 'two'; $tested = Join-Path $tmp 'tested'
foreach ($d in $one, $two, $tested, (Join-Path $tmp 'memory')) { [void](New-Item -ItemType Directory -Path $d -Force) }
$script:Work = Join-Path $tmp 'memory'; $script:JournalFolder = 'ianitor-litmus'; $script:JournalDir = ''
$script:IsPe = $true; $script:Fake = $false; $form = $null
$script:stick = $null; $script:roots = @($one, $two); $script:pick = $null
function Get-FcStickRoot { return $script:stick }
function Get-FcOtherDrives($D) { return $script:roots }
function Select-IanitorFolder { param($Owner, $Title, $Note, [switch]$NoX) return $script:pick }
$disk = [pscustomobject]@{ Number = 3; Serial = 'AB-12'; Letter = 'F' }
$name = 'fakecheck-journal-AB12.bin'
try {
    Check 'a live system without a stick needs another drive' (Test-FcNeedsJournalDrive)
    $script:stick = Join-Path $tmp 'stick'
    Check 'with a stick it does not' (-not (Test-FcNeedsJournalDrive))
    $script:stick = $null; $script:IsPe = $false
    Check 'in the installed Windows it does not' (-not (Test-FcNeedsJournalDrive))
    $script:IsPe = $true

    Check 'Cancel: not started, and it says so' ((Select-FcJournalDir $disk) -match 'no drive was chosen' -and -not $script:JournalDir)
    $script:pick = $tested
    Check 'the drive under test is refused' ((Select-FcJournalDir $disk) -match 'cannot be kept in' -and -not $script:JournalDir)
    $script:roots = @()
    Check 'no other drive: not started' ((Select-FcJournalDir $disk) -match 'needs another drive')
    $script:roots = @($one, $two); $script:pick = Join-Path $two 'some folder'
    $why = Select-FcJournalDir $disk
    $file = Get-FcJournalFile $disk
    Check 'a folder on another drive: the journal goes to the fixed folder there' (-not $why -and $file -eq (Join-Path (Join-Path $two 'ianitor-litmus') $name)) ($why + ' ' + $file)
    Check 'the write test leaves nothing behind' (-not @(Get-ChildItem -LiteralPath (Split-Path -Parent $file)).Count)

    # the power cut: the tool starts again and knows nothing about the choice
    [System.IO.File]::WriteAllText($file, 'journal'); $script:JournalDir = ''
    Check 'after a restart the journal is found on that drive' ((Get-FcJournalFile $disk) -eq $file) (Get-FcJournalFile $disk)
    $other = [pscustomobject]@{ Number = 4; Serial = 'CD34'; Letter = 'G' }
    Check 'another drive does not get that journal' ((Get-FcJournalFile $other) -notmatch 'AB12' -and -not (Test-Path -LiteralPath (Get-FcJournalFile $other)))
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
''
'{0} passed, {1} failed' -f $script:ok, $script:fail
if ($script:fail) { exit 1 } else { exit 0 }
