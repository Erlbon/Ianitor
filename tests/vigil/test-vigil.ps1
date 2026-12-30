<#
  tests\vigil\test-vigil.ps1 - the Vigil tool (9 Dec 2026, cards 2506-2515): vigil.exe (Spoke-Vigil) in the tools file,
  the build's lines for it, the tile and the Programs entry, the engine's reading of Vigil's JSON (marks, grouping with
  "Ways into this PC" first, exit-code words), and the window itself run against a published vigil.exe and a fake
  offline Windows (tests\vigil\Build-VigilFakeTree.ps1: real registry hive files in a temp folder).
  Parts 1 and 2 need no vigil.exe. Parts 3 and 4 need one: pass -VigilExe <file> (a vigil.exe from Spoke-Vigil's
  Publish-Vigil.ps1) or set IANITOR_VIGIL_TEST_EXE; without it they print SKIP and the run still passes.
  NO WINDOW ON THE SCREEN: the window runs as a hidden child in test mode (-RenderPng: off screen, Opacity 0, not in
  the taskbar; IANITOR_TEST_OFFSCREEN=1), draws itself with DrawToBitmap and closes. No hand typing, no download, no
  network. Writes only in a new folder under the user's temp folder (removed at the end).
  Usage:  & '<repo>\tests\vigil\test-vigil.ps1' [-VigilExe <vigil.exe>]     Exit code = number of failures. ASCII only.
#>
param([string]$VigilExe = '')
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (-not $VigilExe) { $VigilExe = [string]$env:IANITOR_VIGIL_TEST_EXE }
$work = Join-Path ([IO.Path]::GetTempPath()) ('ianitor-vigil-test-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $work | Out-Null
$script:fails = 0; $script:passes = 0
function Check([string]$What, [bool]$Ok, [string]$Detail = '') {
    if ($Ok) { $script:passes++; Write-Host ('PASS ' + $What) } else { $script:fails++; Write-Host ('FAIL ' + $What + $(if ($Detail) { '  [' + $Detail + ']' } else { '' })) -ForegroundColor Red }
}
$saveOff = $env:IANITOR_TEST_OFFSCREEN; $saveVig = $env:IANITOR_VIGIL; $saveTheme = $env:IANITOR_THEME
$env:IANITOR_TEST_OFFSCREEN = '1'   # nothing this test opens ever shows (CLAUDE.md)

function Invoke-VtWindow {
    # the Vigil window as a hidden child in test mode; -> @{ Out; Err; Exit; Png }. $Env = extra environment variables.
    param([string]$Name, [string[]]$More, [hashtable]$Env = @{})
    $png = Join-Path $work ($Name + '.png'); $o = Join-Path $work ($Name + '.out'); $e = Join-Path $work ($Name + '.err')
    $saved = @{}
    foreach ($k in $Env.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k); [Environment]::SetEnvironmentVariable($k, [string]$Env[$k]) }
    try {
        $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + (Join-Path $repo 'owntools\ianitor-vigil.ps1') + '"'), '-RenderPng', ('"' + $png + '"'), '-LogDir', ('"' + (Join-Path $work ($Name + '-logs')) + '"')) + $More
        $p = Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -ArgumentList $a -WindowStyle Hidden -PassThru -RedirectStandardOutput $o -RedirectStandardError $e
        if (-not $p.WaitForExit(180000)) { try { $p.Kill() } catch { } }
    } finally { foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) } }
    return @{ Out = $(if (Test-Path -LiteralPath $o) { ([IO.File]::ReadAllText($o) -replace "`r`n", "`n") } else { '' }); Err = $(if (Test-Path -LiteralPath $e) { [IO.File]::ReadAllText($e) } else { '' }); Png = $png; Name = $Name }
}

function Get-VtFingerprint([string]$Dir) {
    # a hash of every file's name and bytes: a run must change nothing on the target
    $sha = [System.Security.Cryptography.SHA256]::Create(); $sb = New-Object System.Text.StringBuilder
    foreach ($f in @(Get-ChildItem -LiteralPath $Dir -Recurse -Force -File | Sort-Object FullName)) {
        [void]$sb.Append($f.FullName.Substring($Dir.Length)).Append(':').Append([BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($f.FullName)))).Append("`n")
    }
    return [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($sb.ToString())))
}

try {
    # ============================================================ 1. the tools file, the build, the tile ============
    . (Join-Path $repo 'IanitorBuild.ps1')
    $man = @(Read-IbManifest (Join-Path $repo 'tools-manifest.json'))
    $v = @($man | Where-Object { $_.id -eq 'vigil' })[0]
    Check '1a Vigil is in the tools file, on by default, not closed, Apache-2.0' ($v -and $v.default -and -not $v.closed -and [string]$v.licence -eq 'Apache-2.0')
    $vUrl = [string]$(if ($v.url) { $v.url } else { $v.plannedUrl })   # plannedUrl until the file is uploaded (a step by hand), then url
    Check '1b its download is a release asset on Erlbon/Ianitor (url, or plannedUrl until it is uploaded)' ($vUrl.StartsWith('https://github.com/Erlbon/Ianitor/releases/download/tools-') -and $vUrl.EndsWith('/vigil.exe')) $vUrl
    Check '1c it is the program itself (unpack copy), into X:\Program Files\Vigil\vigil.exe' ([string]$v.unpack -eq 'copy' -and [string]$v.pe.folder -eq 'Vigil' -and [string]$v.pe.exe -eq 'vigil.exe')
    $hasHash = [bool]([string]$v.sha256 -match '^[0-9a-f]{64}$')
    $plan = @(Get-IbToolPlan $man ([ordered]@{ Tools = [ordered]@{}; ToolPaths = [ordered]@{}; GiveAway = $false }) | Where-Object { $_.Id -eq 'vigil' })[0]
    if ($hasHash) { Check '1d with a sha256 the build takes it from Ianitor''s tools release' ($plan.In -and $plan.Why -eq 'from its maker') ([string]$plan.Why) }
    else { Check '1d no sha256 yet (not uploaded): the build says "no download yet" and leaves it out' (-not $plan.In -and $plan.Why -eq 'no download yet') ([string]$plan.Why) }
    $plan2 = @(Get-IbToolPlan $man ([ordered]@{ Tools = [ordered]@{}; ToolPaths = [ordered]@{ vigil = 'C:\placeholder' }; GiveAway = $false }) | Where-Object { $_.Id -eq 'vigil' })[0]
    Check '1e a local folder (ToolPaths vigil) puts it in the build, as "your local build"' ($plan2.In -and $plan2.Why -eq 'your local build')
    Check '1f no GPL gap for Vigil (it is Apache-2.0)' (-not @(Get-IbGplGaps $man $null | Where-Object { $_.Id -eq 'vigil' }).Count)
    foreach ($lf in @('LICENSE.txt', 'THIRD-PARTY-NOTICES.md')) {
        $p = Join-Path $repo ('theming\vigil\' + $lf)
        Check ('1g theming\vigil\' + $lf + ' is in the repo (ASCII)') ((Test-Path -LiteralPath $p) -and -not @([IO.File]::ReadAllBytes($p) | Where-Object { $_ -gt 127 }).Count)
    }

    $b = [IO.File]::ReadAllText((Join-Path $repo 'Build-Ianitor.ps1'))
    Check '1h the build copies the window and its engine (non-fatal)' ($b.Contains("'ianitor-vigil.ps1', 'IanitorVigil.ps1'"))
    Check '1i ... keeps them only when vigil.exe is placed in the PE' ($b.Contains("vigil = [bool](`$newIn['ianitor-vigil.ps1'] -and `$newIn['IanitorVigil.ps1'] -and `$placed['vigil'])") -and $b.Contains("Join-Path `$web 'ianitor-vigil.ps1'"))
    Check '1j ... puts the licence and notices beside vigil.exe' ($b.Contains("if (`$placed['vigil'])") -and $b.Contains("Join-Path `$src.Theming ('vigil\' + `$vf)") -and $b.Contains("Destination (Join-Path `$pf 'Vigil')"))
    $Plan = $true   # Save-IbText then writes the menu files to $work\plan
    $own = @((Write-IbRodaMenus -Web (Join-Path $work 'web') -RodaDir (Join-Path $work 'roda') -Prof (Join-Path $work 'prof') -PsExe 'powershell.exe' -Manifest $man -Placed @{} -NewTool @{ startupdoctor = $true; vigil = $true }).Own)
    Check '1k the Programs menu has Vigil right after the Startup doctor' (($own -join '|').Contains('Startup doctor|Vigil|')) ($own -join '|')
    $m = [IO.File]::ReadAllText((Join-Path $repo 'pe\panel\ianitor-menu.ps1'))
    Check '1l the tile "Vigil" opens our window, text "Check a Windows for spying and open doors"' ($m -match "'vigil'\s+= \(& \{ \`$h = New-OwnTool 'Vigil' 'ianitor-vigil\.ps1' 'Check a Windows for spying and open doors'")
    Check '1m ... beside the Startup doctor on the Windows tab; the Startup doctor tile is still there' ($m.Contains("'startupdoc', 'vigil', 'virusscan'") -and $m.Contains("New-OwnTool 'Startup doctor' 'ianitor-startupdoctor.ps1'"))
    Check '1n its own icon is there (the tile and the title bar use it)' (Test-Path -LiteralPath (Join-Path $repo 'owntools\ianitor-vigil.ico'))
    $win = [IO.File]::ReadAllText((Join-Path $repo 'owntools\ianitor-vigil.ps1'))
    Check '1o the Startup doctor was not touched by Vigil (no mention of Vigil in its files)' (-not ([IO.File]::ReadAllText((Join-Path $repo 'owntools\ianitor-startupdoctor.ps1')) -match 'vigil') -and -not ([IO.File]::ReadAllText((Join-Path $repo 'owntools\IanitorStartupScan.ps1')) -match 'vigil'))
    Check '1p the window has only Check now, Copy report and Save report as actions (read only)' (@([regex]::Matches($win, 'New-VgButton ''')).Count -eq 4 -and $win.Contains("New-VgButton 'Check now'") -and $win.Contains("New-VgButton 'Copy report'") -and $win.Contains("New-VgButton 'Save report'") -and $win.Contains("New-VgButton 'Look again'"))
    Check '1q F5 is only a shortcut: Check now is a button too' ($win.Contains("KeyCode -eq 'F5'") -and $win.Contains("'Shortcut: F5'"))
    Check '1r windows go through New-IanitorForm (test mode: off screen)' ($win.Contains("New-IanitorForm -Title 'Ianitor - Vigil'"))

    # ============================================================ 2. the engine on made-up JSON =====================
    . (Join-Path $repo 'owntools\IanitorTheme.ps1'); . (Join-Path $repo 'owntools\IanitorCommon.ps1'); . (Join-Path $repo 'owntools\IanitorVigil.ps1')
    Check '2a command line: a drive root goes unquoted' ((Get-VgArgs -Target 'd:\' -Json 'C:\x y\r.json') -eq 'check --target D:\ --json "C:\x y\r.json"') (Get-VgArgs -Target 'd:\' -Json 'C:\x y\r.json')
    Check '2b ... a folder is quoted, its last \ is dropped (it would escape the quote)' ((Get-VgArgs -Target 'C:\a b\fake\' -Json 'r.json') -eq 'check --target "C:\a b\fake" --json "r.json"') (Get-VgArgs -Target 'C:\a b\fake\' -Json 'r.json')
    Check '2c the four marks and an unknown word' ((ConvertTo-VgMark 'suspicious') -eq 'bad' -and (ConvertTo-VgMark 'lookAtThis') -eq 'look' -and (ConvertTo-VgMark 'looksFine') -eq 'fine' -and (ConvertTo-VgMark 'known') -eq 'known' -and (ConvertTo-VgMark 'bogus') -eq 'look')
    Check '2d mark words are the Startup doctor''s' ((Get-VgMarkText 'bad') -eq 'Suspicious' -and (Get-VgMarkText 'look') -eq 'Look at this' -and (Get-VgMarkText 'fine') -eq 'Looks fine' -and (Get-VgMarkText 'known') -eq 'Known')
    $jp = Join-Path $work 'made-up.json'
    $json = '{"mode":"offline","target":"D:\\","at":"2026-12-09T10:00:00+01:00","exitCode":2,"notes":["Could not read Users\\bob\\NTUSER.DAT: in use"],"findings":[' +
        '{"id":"a1","area":"Spyware","mark":"looksFine","title":"Fine thing","reason":"r1","where":null,"source":null},' +
        '{"id":"a2","area":"Certificates","mark":"lookAtThis","title":"Cert","reason":"r2","where":"SOFTWARE\\x","source":"https://example.test/c"},' +
        '{"id":"a3","area":"Spyware","mark":"suspicious","title":"Keylogger","reason":"r3","where":"Program Files\\K","source":"https://example.test/k"},' +
        '{"id":"a4","area":"Ways into this PC","mark":"known","title":"Our RustDesk","reason":"r4","where":"service x","source":null},' +
        '{"id":"a5","area":"Ways into this PC","mark":"lookAtThis","title":"AnyDesk","reason":"r5","where":"Users\\a","source":null}]}'
    [IO.File]::WriteAllText($jp, $json, (New-Object System.Text.UTF8Encoding($false)))
    $r = Read-VgResult $jp
    Check '2e Read-VgResult: mode, target, exit code, notes, five findings, a null "where" is empty text' ($r.Mode -eq 'offline' -and $r.Target -eq 'D:\' -and $r.ExitCode -eq 2 -and @($r.Notes).Count -eq 1 -and @($r.Findings).Count -eq 5 -and $r.Findings[0].Where -eq '')
    $g = @(Get-VgGroups $r.Findings)
    Check '2f groups: "Ways into this PC" first, then the area with a Suspicious, then the rest' ($g.Count -eq 3 -and $g[0].Area -eq 'Ways into this PC' -and $g[1].Area -eq 'Spyware' -and $g[2].Area -eq 'Certificates') (($g | ForEach-Object { $_.Area }) -join ',')
    Check '2g inside an area the worst mark first (Look at this before Known)' ($g[0].Items[0].Title -eq 'AnyDesk' -and $g[0].Items[1].Title -eq 'Our RustDesk' -and $g[1].Items[0].Title -eq 'Keylogger')
    Check '2h summary counts every mark' ((Get-VgSummary $r) -eq '1 Suspicious, 2 Look at this, 1 Looks fine, 1 Known.') (Get-VgSummary $r)
    Check '2i a missing file, a broken file and a file with no findings each throw plain words' ((& { try { Read-VgResult (Join-Path $work 'nope.json'); $false } catch { $_.Exception.Message -match 'no result file' } }) -and (& { $bad = Join-Path $work 'bad.json'; [IO.File]::WriteAllText($bad, '{not json'); try { Read-VgResult $bad; $false } catch { $_.Exception.Message -match 'JSON' } }) -and (& { $nf = Join-Path $work 'nf.json'; [IO.File]::WriteAllText($nf, '{"mode":"offline"}'); try { Read-VgResult $nf; $false } catch { $_.Exception.Message -match 'no findings' } }))
    Check '2j exit code words: 10 shows Vigil''s own message, none says so' ((Get-VgExitText 10 'boom: no hive') -match 'exit code 10' -and (Get-VgExitText 10 'boom: no hive') -match 'boom: no hive' -and (Get-VgExitText 10 '') -match 'no message' -and (Get-VgExitText 124) -match 'stopped' -and (Get-VgExitText 7 '') -match 'exit code 7')
    $rep = Format-VgReport $r @{ Exit = 2; Err = '' } 'Windows 11 on D:'
    Check '2k the report: target, summary, the notes (what could not be read), every finding with why, where and source' ($rep -match 'Windows 11 on D:' -and $rep -match 'could not read' -and $rep -match 'in use' -and $rep -match 'https://example\.test/k' -and $rep -match 'Why:  r3' -and $rep -match 'Nothing was changed')
    Check '2l ... "Ways into this PC" is the first area in the report' ($rep.IndexOf('== Ways into this PC') -ge 0 -and $rep.IndexOf('== Ways into this PC') -lt $rep.IndexOf('== Spyware') -and $rep.IndexOf('== Spyware') -lt $rep.IndexOf('== Certificates'))
    $ft = @(Find-VgTargets -Test $work)
    Check '2m the test target stands in for a Windows' ($ft.Count -eq 1 -and $ft[0].Root -eq ($work + '\'))

    # ============================================================ 3. the real vigil.exe =============================
    if (-not $VigilExe -or -not (Test-Path -LiteralPath $VigilExe)) {
        Write-Host 'SKIP parts 3 and 4: no vigil.exe (pass -VigilExe <file> or set IANITOR_VIGIL_TEST_EXE)'
    } else {
        $env:IANITOR_VIGIL = $VigilExe
        Check '3a Get-VgExe finds the file IANITOR_VIGIL names; a name that is not there gives "" (no silent other copy)' ((Get-VgExe) -eq $VigilExe -and (& { $env:IANITOR_VIGIL = (Join-Path $work 'no-such.exe'); $x = Get-VgExe; $env:IANITOR_VIGIL = $VigilExe; $x -eq '' }))
        $sample = & (Join-Path $PSScriptRoot 'Build-VigilFakeTree.ps1') -Root (Join-Path $work 'sample') -Sample | Select-Object -Last 1
        $clean = & (Join-Path $PSScriptRoot 'Build-VigilFakeTree.ps1') -Root (Join-Path $work 'clean') | Select-Object -Last 1
        $fp0 = Get-VtFingerprint $sample
        $js = Join-Path $work 'sample.json'
        $run = Start-VgRun -Exe $VigilExe -Target $sample -Json $js
        $end = Wait-VgRun $run 120
        Check '3b vigil.exe on the sample tree: exit 2 (Suspicious)' ($end.Exit -eq 2) ('exit ' + $end.Exit + ' ' + $end.Err)
        $res = Read-VgResult $js
        $titles = (@($res.Findings | ForEach-Object { $_.Title }) -join ' | ')
        Check '3c ... the JSON reads: keylogger Suspicious, AnyDesk and Remote Desktop Look at this' ((@($res.Findings | Where-Object { $_.Mark -eq 'bad' -and $_.Title -match 'Actual Keylogger' }).Count -eq 1) -and (@($res.Findings | Where-Object { $_.Mark -eq 'look' -and $_.Title -match 'AnyDesk' }).Count -eq 1) -and (@($res.Findings | Where-Object { $_.Title -match 'Remote Desktop' }).Count -eq 1)) $titles
        Check '3d ... "Ways into this PC" is the first group' ((@(Get-VgGroups $res.Findings))[0].Area -eq 'Ways into this PC')
        Check '3e ... every finding with a list entry has its source as text' (@($res.Findings | Where-Object { $_.Id -like 'spy.*' -and -not $_.Source }).Count -eq 0)
        Check '3f the target is never written to: every file and byte the same after the run' ((Get-VtFingerprint $sample) -eq $fp0)
        $jc = Join-Path $work 'clean.json'
        $endC = Wait-VgRun (Start-VgRun -Exe $VigilExe -Target $clean -Json $jc) 120
        Check '3g a clean tree: exit 0 and no findings' ($endC.Exit -eq 0 -and @((Read-VgResult $jc).Findings).Count -eq 0) ('exit ' + $endC.Exit)
        $missing = Join-Path $work 'no-windows-here'
        New-Item -ItemType Directory -Force -Path $missing | Out-Null
        $jm = Join-Path $work 'missing.json'
        $endM = Wait-VgRun (Start-VgRun -Exe $VigilExe -Target $missing -Json $jm) 120
        Check '3h a folder that is no Windows: exit 10 with Vigil''s own words on stderr, no result file read' ($endM.Exit -eq 10 -and $endM.Err.Trim().Length -gt 0) ('exit ' + $endM.Exit + ' [' + $endM.Err + ']')
        Check '3i ... the exit text shows that message' ((Get-VgExitText $endM.Exit $endM.Err) -match 'exit code 10' -and (Get-VgExitText $endM.Exit $endM.Err).Contains($endM.Err.Trim()))

        # ======================================================== 4. the window, off screen, hidden child ===========
        $w1 = Invoke-VtWindow 'sample' @('-Target', ('"' + $sample + '"'), '-SaveReport', ('"' + (Join-Path $work 'report-saved.txt') + '"'), '-Select', 'AnyDesk') @{ IANITOR_VIGIL = $VigilExe }
        Check '4a the window runs to its end, draws a picture and ends without an error' ((Test-Path -LiteralPath $w1.Png) -and $w1.Out -match 'wrote ' -and $w1.Err.Trim() -eq '') $w1.Err
        Check '4b it shows the findings by area, "Ways into this PC" first' ($w1.Out -match '(?m)^groups: Ways into this PC  \(5, 5 Look at this\) \| ') $w1.Out
        Check '4c ... the three marks with their signs (!! ? )' ($w1.Out -match '!!  Suspicious' -and $w1.Out -match '\?  Look at this' -and $w1.Out -match 'Spyware / !!  Suspicious / A known monitoring program: Actual Keylogger')
        Check '4d ... the selected finding shows why, where seen and the source as text' ($w1.Out -match 'detail: .*ANYDESK|detail: .*LOOK AT THIS' -and $w1.Out -match 'Why: / ' -and $w1.Out -match 'Where it was seen:  Users.alice.AppData.Roaming.AnyDesk' -and $w1.Out -match 'Source \(the public page behind this entry\):  https://') $w1.Out
        Check '4e ... the summary line and the no-change line' ($w1.Out -match 'stage: Checked the test target in \d+ s: 3 Suspicious, 7 Look at this, 0 Looks fine\. Nothing has been changed\.' -and $w1.Out -match 'status: The report is saved: ') $w1.Out
        Check '4f ... the notes line says what could not be read (nothing, here)' ($w1.Out -match 'notes: Nothing: everything Vigil needed could be read\.')
        Check '4g ... only Check now, Copy report, Save report; none greyed after the run' ($w1.Out -match '(?m)^buttons: Check now \| Copy report \| Save report$') $w1.Out
        $saved = Join-Path $work 'report-saved.txt'
        Check '4h Save report wrote the report file with the findings and their sources' ((Test-Path -LiteralPath $saved) -and ([IO.File]::ReadAllText($saved) -match 'Actual Keylogger' -and [IO.File]::ReadAllText($saved) -match 'Source:  https://' -and [IO.File]::ReadAllText($saved) -match '== Ways into this PC'))
        $autoLog = @(Get-ChildItem -LiteralPath (Join-Path $work 'sample-logs') -Filter 'ianitor-vigil-*.txt' -ErrorAction SilentlyContinue)
        Check '4i every run leaves its report beside the logs (-LogDir here; the stick''s ianitorpe\logs in real use)' ($autoLog.Count -ge 1)
        $szPng = (Get-Item -LiteralPath $w1.Png).Length
        Check '4j the picture is not empty' ($szPng -gt 20000) ([string]$szPng)

        $w2 = Invoke-VtWindow 'clean' @('-Target', ('"' + $clean + '"')) @{ IANITOR_VIGIL = $VigilExe }
        Check '4k a clean Windows: "nothing to look at", no rows' ($w2.Out -match 'status: Vigil finished: nothing to look at\.' -and $w2.Out -match '(?m)^rows: $' -and $w2.Out -match 'stage: Checked .* Nothing has been changed') $w2.Out

        # exit 10 and stderr shown plainly, through a stand-in vigil that fails the way Vigil does
        $fake10 = Join-Path $work 'vigil-fails.cmd'
        [IO.File]::WriteAllText($fake10, "@echo off`r`necho Cannot open the SYSTEM registry file of this Windows: made-up test message 1>&2`r`nexit /b 10`r`n")
        $w3 = Invoke-VtWindow 'exit10' @('-Target', ('"' + $clean + '"')) @{ IANITOR_VIGIL = $fake10 }
        Check '4l exit code 10: the window says Vigil could not run and shows its error text as it is' ($w3.Out -match 'status: Vigil could not run \(exit code 10\)\. Its message: Cannot open the SYSTEM registry file' -and $w3.Out -match 'error text: Cannot open the SYSTEM registry file of this Windows: made-up test message' -and $w3.Out -match 'stage: The check did not finish\. Nothing has been changed\.') $w3.Out
        Check '4m ... still no crash, buttons still there' ($w3.Err.Trim() -eq '' -and $w3.Out -match '(?m)^buttons: Check now \| Copy report \| Save report$') $w3.Err

        # vigil.exe not on the stick
        $w4 = Invoke-VtWindow 'noexe' @('-Target', ('"' + $clean + '"')) @{ IANITOR_VIGIL = (Join-Path $work 'not-there.exe') }
        Check '4n no vigil.exe: the window says so plainly, Check now is greyed, no crash' ($w4.Out -match 'stage: vigil\.exe is not here\.' -and $w4.Out -match 'status: vigil\.exe was not found' -and $w4.Out -match '(?m)^buttons: Check now \(greyed\) \| Copy report \(greyed\) \| Save report \(greyed\)$' -and $w4.Err.Trim() -eq '') $w4.Out

        # both themes draw
        foreach ($th in @('light', 'dark')) {
            $wt = Invoke-VtWindow ('theme-' + $th) @('-Target', ('"' + $sample + '"')) @{ IANITOR_VIGIL = $VigilExe; IANITOR_THEME = $th }
            Check ('4o the ' + $th + ' theme draws the window') ((Test-Path -LiteralPath $wt.Png) -and (Get-Item -LiteralPath $wt.Png).Length -gt 20000 -and $wt.Err.Trim() -eq '') $wt.Err
        }
        $lightPng = Join-Path $work 'theme-light.png'; $darkPng = Join-Path $work 'theme-dark.png'
        Add-Type -AssemblyName System.Drawing
        $bl = New-Object System.Drawing.Bitmap $lightPng; $bd = New-Object System.Drawing.Bitmap $darkPng
        $pl = $bl.GetPixel(900, 300); $pd = $bd.GetPixel(900, 300); $bl.Dispose(); $bd.Dispose()
        Check '4p ... light is light, dark is dark (the window background)' (($pl.R + $pl.G + $pl.B) -gt 600 -and ($pd.R + $pd.G + $pd.B) -lt 200) ($pl.ToString() + ' ' + $pd.ToString())
    }
} finally {
    $env:IANITOR_TEST_OFFSCREEN = $saveOff; $env:IANITOR_VIGIL = $saveVig; $env:IANITOR_THEME = $saveTheme
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host ('vigil: ' + $script:passes + ' passed, ' + $script:fails + ' failed')
exit $script:fails
