# test-unformat-rebuild.ps1 - 1558A: "Rebuild the file list from the saved scan" in Recover formatted disk.
# No window, no disk, no worker: the window's own functions are cut out of ianitor-unformat.ps1 and run against mocks.
#   - the view text: the button and the dim line are in the window script, and sit where the saved list is unusable
#   - the click: starts the worker's "tree" step (never "scan") with the saved state and tree paths, and only when a
#     usable saved scan exists
#   - the end of the job: a done tree job loads the list; a failed one says so and keeps the button
# Exit code = number of failures. ASCII only.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repo 'tests\common\TestFunctions.ps1')
$script:fails = 0
function Check([bool]$Ok, [string]$Name, [string]$Got = '') { if ($Ok) { Write-Host ('OK   ' + $Name) } else { Write-Host ('FAIL ' + $Name + '  ' + $Got); $script:fails++ } }

$win = Join-Path $repo 'owntools\ianitor-unformat.ps1'
$src = [System.IO.File]::ReadAllText($win)
Check ($src.Contains("'Rebuild the file list from the saved scan'")) 'the button text is in the window'
Check ($src.Contains('Takes about a minute; the disk is not read again.')) 'the dim line is in the window'
Check ($src -match "Start-UfWorkerJob 'tree'") 'the click runs the worker job through Start-UfWorkerJob'

. ([scriptblock]::Create((Get-IanitorFunctionText -Path $win -Name 'Start-UfTreeRebuild', 'Update-UfStatus')))

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('ianitor-ufrebuild-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
[void](New-Item -ItemType Directory -Path $tmp)
try {
    # mocks
    $script:Calls = New-Object System.Collections.Generic.List[string]
    $script:Saved = $true; $script:Gate = ''
    $script:Boom = $false
    function Get-UfScanGate { return $script:Gate }
    function Get-UfStatePaths($P) { return @{ State = (Join-Path $tmp 'a.state'); Tree = (Join-Path $tmp 'a.tree'); Side = (Join-Path $tmp 'a.state.json'); Owner = (Join-Path $tmp 'a.owner') } }
    function Get-UfSaved($P) { if ($script:Saved) { return [pscustomobject]@{ Done = $true; HasTree = $true } } else { return $null } }
    function Start-UfWorkerJob([string]$Mode, [string[]]$Rest) { $script:Calls.Add('job:' + $Mode + ':' + ($Rest -join ' ')) }
    function Show-UfView { $script:Calls.Add('view') }
    function Clear-UfNotes($n) { }
    function Import-UfTree([string]$Path) { if ($script:Boom) { throw 'bad list' }; $script:Calls.Add('import:' + $Path) }
    function Set-UfDefaultTarget { $script:Calls.Add('target') }
    function Show-UfTree { $script:Calls.Add('showtree') }
    $script:TreeView = [pscustomobject]@{ Nodes = [pscustomobject]@{} }
    $script:TreeView.Nodes | Add-Member -MemberType ScriptMethod -Name Clear -Value { }
    $script:Timer = New-Object psobject; $script:Timer | Add-Member -MemberType ScriptMethod -Name Stop -Value { }
    $script:M = @{}
    $script:Uf = @{ Cur = [pscustomobject]@{ Source = 'img'; Size = 1 }; Step = 'idle'; Job = $null; Status = $null; Note = ''; NoteBad = $false
                    Tree = $false; TreeBroken = $true; Restore = $null; Notes = @(); ScanResult = $null }

    # the click
    Start-UfTreeRebuild
    $job = @($script:Calls | Where-Object { $_ -like 'job:*' })
    Check ($job.Count -eq 1) 'click: one worker job started'
    Check ($job[0] -eq ('job:tree:--state ' + (Join-Path $tmp 'a.state') + ' --tree ' + (Join-Path $tmp 'a.tree'))) 'click: the tree step, with the saved state and tree paths' $job[0]
    Check ($script:Uf.Step -eq 'scanning') 'click: the window is busy (Stop works, close asks)'

    $script:Calls.Clear(); $script:Uf.Step = 'idle'; $script:Saved = $false
    Start-UfTreeRebuild
    Check (-not @($script:Calls | Where-Object { $_ -like 'job:*' }).Count) 'no saved scan: no job'
    Check ($script:Uf.NoteBad -and $script:Uf.Note -like '*Start the scan again*') 'no saved scan: says to scan again' $script:Uf.Note

    $script:Calls.Clear(); $script:Saved = $true; $script:Gate = 'The disk is in use.'; $script:Uf.Note = ''
    Start-UfTreeRebuild
    Check (-not @($script:Calls | Where-Object { $_ -like 'job:*' }).Count) 'scan gate closed: no job'

    # the end of the job
    function Set-JobEnd([string]$Json) {
        $st = Join-Path $tmp 'status.json'; [System.IO.File]::WriteAllText($st, $Json)
        $script:Uf.Job = @{ Mode = 'tree'; Status = $st; Log = (Join-Path $tmp 'w.log'); Proc = [pscustomobject]@{ HasExited = $true } }
        $script:Uf.Step = 'scanning'; $script:Uf.Note = ''; $script:Uf.NoteBad = $false; $script:Uf.TreeBroken = $true; $script:Calls.Clear()
    }
    $script:Gate = ''
    Set-JobEnd '{"state":"done","message":"12 files","result":{"files":12,"partitions":[]}}'
    Update-UfStatus
    Check (@($script:Calls | Where-Object { $_ -eq ('import:' + (Join-Path $tmp 'a.tree')) }).Count -eq 1) 'done: the rebuilt list is loaded'
    Check ($script:Calls.Contains('showtree') -and -not $script:Uf.TreeBroken -and -not $script:Uf.Note) 'done: list shown, no error left'
    Check ($script:Uf.Step -eq 'idle' -and -not $script:Uf.Job) 'done: window idle again'

    Set-JobEnd '{"state":"done","message":"12 files","result":{"files":12,"partitions":[]}}'; $script:Boom = $true
    Update-UfStatus; $script:Boom = $false
    Check ($script:Uf.TreeBroken -and $script:Uf.NoteBad -and -not $script:Calls.Contains('showtree')) 'done but list still unreadable: error shown, button stays'

    Set-JobEnd '{"state":"failed","message":"KeyError: x","result":null}'
    Update-UfStatus
    Check ($script:Uf.TreeBroken -and $script:Uf.NoteBad -and $script:Uf.Note -like '*could not be rebuilt*KeyError*Scan this disk again*') 'failed: plain error, button stays' $script:Uf.Note
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
Write-Host ('failures: ' + $script:fails)
exit $script:fails
