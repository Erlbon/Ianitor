<#
  tests\diskspace\test-diskspace.ps1 - the disk space map (Erlend's answers 2480-2486, 9 Dec 2026): WinDirStat in the
  tools file with its pinned download, licence and GPL source (1806A), the build's pe.from (only the x64 folder goes in)
  and its settings file beside it (portable, dark, every delete question on); gdu, the engine (2486A), pinned with its
  MIT licence; the "Disk space" tile right after Disk Generalmajor (2483A), now our GUI (2480 mockup B/D), and its
  Programs menu entries; Viper's bar text and Notae's disk lines with the free space (2485A); the Disk space GUI's
  reader of gdu's JSON (lean tree, lumps, three layouts), its treemap layout, gdu's command line, and the GUI itself
  drawn off screen from test files; the answers 2516-2521 (chains of single folders, Colour by kind, Find, Back, a kind's
  files, the CSV list), on the engine side and in the GUI. Disk Generalmajor's Disk content button (2484B) is tested in
  tests\diskgeneral\test-diskgeneral.ps1.
  No window on the screen (the GUI runs hidden, -RenderPng, off screen), no download, no disk is read, gdu never runs.
  Writes only in a new folder under the user's temp folder (removed at the end).
  Usage:  & '<repo>\tests\diskspace\test-diskspace.ps1'    Exit code = number of failures. ASCII only.
#>
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$work = Join-Path ([IO.Path]::GetTempPath()) ('ianitor-diskspace-test-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $work | Out-Null
$script:fails = 0; $script:passes = 0
function Check([string]$What, [bool]$Ok, [string]$Detail = '') {
    if ($Ok) { $script:passes++; Write-Host ('PASS ' + $What) } else { $script:fails++; Write-Host ('FAIL ' + $What + $(if ($Detail) { '  [' + $Detail + ']' } else { '' })) -ForegroundColor Red }
}

try {
    . (Join-Path $repo 'IanitorBuild.ps1')
    $man = @(Read-IbManifest (Join-Path $repo 'tools-manifest.json'))
    $w = @($man | Where-Object { $_.id -eq 'windirstat' })[0]
    $ws = @($man | Where-Object { $_.id -eq 'windirstat-source' })[0]

    # 1. the tools file (1806A 2480A)
    Check '1a WinDirStat is in the tools file, on by default, not closed' ($w -and $w.default -and -not $w.closed)
    Check '1b a pinned https download from the WinDirStat release, with a 64-hex sha256 and a size' (([string]$w.url).StartsWith('https://github.com/windirstat/windirstat/releases/download/') -and ([string]$w.sha256 -match '^[0-9a-f]{64}$') -and [int64]$w.size -gt 0) ([string]$w.url)
    Check '1c the licence is GPL-3.0-or-later (the source files say so)' ([string]$w.licence -eq 'GPL-3.0-or-later')
    Check '1d it goes into the PE: X:\Program Files\WinDirStat\WinDirStat.exe, from the 7z''s x64 folder' ([string]$w.unpack -eq '7z' -and [string]$w.pe.folder -eq 'WinDirStat' -and [string]$w.pe.exe -eq 'WinDirStat.exe' -and [string]$w.pe.from -eq 'x64')
    Check '1e its GPL source is beside it on the stick (1317A)' ($ws -and [string]$ws.sourceOf -eq 'windirstat' -and [string]$ws.stick -like 'ianitorpe\windirstat\*' -and -not $ws.pe -and ([string]$ws.sha256 -match '^[0-9a-f]{64}$') -and ([string]$ws.url).StartsWith('https://github.com/windirstat/windirstat/'))
    Check '1f no GPL gap for WinDirStat' (-not @(Get-IbGplGaps $man $null | Where-Object { $_.Id -eq 'windirstat' }).Count)

    # 2. pe.from: only the named subfolder is copied; a local folder without it is used as it is
    $dl = Join-Path $work 'unpacked'; New-Item -ItemType Directory -Force -Path (Join-Path $dl 'x64') | Out-Null
    Check '2a a download with an x64 folder: that folder' ((Get-IbPeFrom $w $dl) -eq (Join-Path $dl 'x64'))
    $flat = Join-Path $work 'flat'; New-Item -ItemType Directory -Force -Path $flat | Out-Null
    Check '2b a local folder without it: the folder itself' ((Get-IbPeFrom $w $flat) -eq $flat)
    $cdi = @($man | Where-Object { $_.id -eq 'crystaldiskinfo' })[0]
    Check '2c a tool without pe.from: the folder itself' ((Get-IbPeFrom $cdi $dl) -eq $dl)
    $b = [IO.File]::ReadAllText((Join-Path $repo 'Build-Ianitor.ps1'))
    Check '2d the build copies from Get-IbPeFrom and checks the program there' ($b.Contains('$from = Get-IbPeFrom $t $tools[$id]') -and $b.Contains('Copy-IbTree $from (Join-Path $pf $t.pe.folder) @()') -and $b.Contains('(Join-Path (Get-IbPeFrom $t $d) $t.pe.exe)'))

    # 3. the settings file beside it (portable; every delete question on; no elevation prompt in the PE)
    $ini = Join-Path $repo 'theming\windirstat\WinDirStat.ini'
    Check '3a theming\windirstat\WinDirStat.ini is there' (Test-Path -LiteralPath $ini)
    $t = [IO.File]::ReadAllText($ini)
    Check '3b ... it is ASCII' (-not ($t -match '[^\x00-\x7F]'))
    Check '3c ... section [Options], every delete question on' ($t -match '(?m)^\[Options\]' -and $t -match '(?m)^ShowDeletePermanentlyWarning=1' -and $t -match '(?m)^ShowDeleteToRecycleBinWarning=1' -and $t -match '(?m)^ShowEmptyRecycleBinPrompt=1')
    Check '3d ... no elevation prompt, no auto-elevate, dark' ($t -match '(?m)^ShowElevationPrompt=0' -and $t -match '(?m)^AutoElevate=0' -and $t -match '(?m)^DarkMode=1')
    Check '3e the build copies it beside WinDirStat when WinDirStat is placed (non-fatal)' ($b.Contains("if (`$placed['windirstat'])") -and $b.Contains("Join-Path `$src.Theming 'windirstat\WinDirStat.ini'") -and $b.Contains("Destination (Join-Path `$pf 'WinDirStat')"))

    # 4. the tile (2483A) and the Programs menu: our Disk space GUI (2480 mockup B/D), WinDirStat beside it
    $m = [IO.File]::ReadAllText((Join-Path $repo 'pe\panel\ianitor-menu.ps1'))
    Check '4a the "Disk space" tile opens our GUI (ianitor-diskspace.ps1)' ($m -match "'diskspace'\s+= \(New-OwnTool 'Disk space' 'ianitor-diskspace\.ps1' 'What fills a disk: a map of every folder and file'\)")
    Check '4b ... the tile no longer starts WinDirStat itself' (-not $m.Contains("Join-Path `$Pf 'WinDirStat\WinDirStat.exe'"))
    Check '4c ... right after Disk Generalmajor in "Check or change the disk"' ($m.Contains("Tools = @('diskshw', 'diskspace', 'cdi', 'testdisk', 'footgun')"))
    $ib = [IO.File]::ReadAllText((Join-Path $repo 'IanitorBuild.ps1'))
    Check '4d the Programs menu: Disk space after Disk Generalmajor, then WinDirStat' ($ib -match "\(Own 'Disk Generalmajor' 'ianitor-disks-hardware\.ps1'\),[\s\S]{0,200}\`$\(if \(\`$newTool\.diskspace\) \{ \(Own 'Disk space' 'ianitor-diskspace\.ps1'\) \}\),\s+\(Prog 'windirstat' 'WinDirStat' ''\)")
    Check '4e the build copies the GUI and its engine (non-fatal) and keeps it only with gdu or WinDirStat' ($b.Contains("'ianitor-diskspace.ps1', 'IanitorDiskSpace.ps1'") -and $b.Contains("diskspace = [bool](`$newIn['ianitor-diskspace.ps1'] -and `$newIn['IanitorDiskSpace.ps1'] -and `$newIn['IanitorFakeCheck.ps1'] -and (`$placed['gdu'] -or `$placed['windirstat']))"))
    Check '4f its own icon is there (the tile and the title bar use it)' (Test-Path -LiteralPath (Join-Path $repo 'owntools\ianitor-diskspace.ico'))

    # 4g. gdu, the engine (2486A): pinned, MIT, its licence beside it
    $gd = @($man | Where-Object { $_.id -eq 'gdu' })[0]
    Check '4g gdu is in the tools file, on by default, MIT' ($gd -and $gd.default -and -not $gd.closed -and [string]$gd.licence -eq 'MIT')
    Check '4h ... a pinned https download from Erlbon/gdu''s ianitor release (the $MFT read, --ianitor), 64-hex sha256, a size' (([string]$gd.url).StartsWith('https://github.com/Erlbon/gdu/releases/download/ianitor-') -and ([string]$gd.sha256 -match '^[0-9a-f]{64}$') -and [int64]$gd.size -gt 0) ([string]$gd.url)
    Check '4i ... the program itself, into X:\Program Files\gdu\gdu.exe (where Get-DspGduExe looks first)' ([string]$gd.unpack -eq 'copy' -and [string]$gd.pe.folder -eq 'gdu' -and [string]$gd.pe.exe -eq 'gdu.exe')
    $lic = Join-Path $repo 'theming\gdu\LICENSE.md'
    Check '4j its MIT licence is in the repo (ASCII) and the build puts it beside gdu (non-fatal)' ((Test-Path -LiteralPath $lic) -and ([IO.File]::ReadAllText($lic) -match 'Permission is hereby granted, free of charge') -and -not @([IO.File]::ReadAllBytes($lic) | Where-Object { $_ -gt 127 }).Count -and $b.Contains("if (`$placed['gdu'])") -and $b.Contains("Join-Path `$src.Theming 'gdu\LICENSE.md'"))

    # 5. the free space (2485A): Viper's bar, its data, Notae
    $fg = [IO.File]::ReadAllText((Join-Path $repo 'footgun\ianitor-footgun.ps1'))
    Check '5a Viper''s bar text adds the shared free text' ($fg -match 'function Get-FgStripText[\s\S]{0,400}Get-IanitorFreeText \$P')
    $wp = [IO.File]::ReadAllText((Join-Path $repo 'footgun\IanitorWipe.ps1'))
    Check '5b Viper reads FreeSpace from the volume' ($wp.Contains('$free = @($v)[0].SizeRemaining') -and $wp.Contains('FreeSpace = $free }'))
    $nt = [IO.File]::ReadAllText((Join-Path $repo 'pe\panel\ianitor-notae.ps1'))
    Check '5c Notae: each disk line says how much is free' ($nt.Contains("(Format-Size `$d.FreeSpace) + ' free'") -and $nt.Contains('@($letter, $size, $fs, $free, $bl[$letter])'))

    # 7. the reader (IanitorDiskSpace.ps1): gdu's JSON into the lean tree. Test trees written here, in gdu 6's layout (one
    # entry a line, folder totals as gdu_dsize), in ncdu's (no folder totals) and Erlbon/gdu's (lumps already summed).
    Add-Type -AssemblyName System.Drawing
    . (Join-Path $repo 'owntools\IanitorDiskShared.ps1')
    . (Join-Path $repo 'owntools\IanitorDiskSpace.ps1')
    $GB = [double]1GB; $MB = [double]1MB
    function New-TFile([string]$N, [double]$S) { @{ N = $N; S = $S; D = $false } }
    function New-TDir([string]$N, [object[]]$K) { @{ N = $N; D = $true; K = $K } }
    function Get-Tot($E) { if (-not $E.D) { return @([double]$E.S, 1) }; $s = 0.0; $c = 0; foreach ($k in $E.K) { $t = Get-Tot $k; $s += $t[0]; $c += $t[1] }; return @($s, $c) }
    function ConvertTo-Js([string]$S) { return ($S.Replace('\', '\\').Replace('"', '\"')) }
    function Write-GduJson([string]$Path, $Tree, [bool]$Totals, [string]$Meta = '{"progname":"gdu","progver":"v6.0.0","timestamp":1}') {
        $sb = New-Object System.Text.StringBuilder
        [void]$sb.Append('[1,2,' + $Meta + ",`n")
        $emit = $null
        $emit = {
            param($E, [bool]$Last)
            if ($E.D) {
                $t = Get-Tot $E
                $o = '{"name":"' + (ConvertTo-Js $E.N) + '"'
                if ($Totals) { $o += (',"gdu_asize":' + [int64]$t[0] + ',"gdu_dsize":' + [int64]$t[0] + ',"items":' + $t[1]) }
                [void]$sb.Append('[' + $o + ',"mtime":1}')
                if ($E.K.Count) { [void]$sb.Append(",`n") }
                for ($i = 0; $i -lt $E.K.Count; $i++) { & $emit $E.K[$i] ($i -eq $E.K.Count - 1) }
                [void]$sb.Append(']')
            } elseif ($E.Lump) {
                [void]$sb.Append('{"name":"<small files>","asize":' + [int64]$E.S + ',"dsize":' + [int64]$E.S + ',"ianitor_lump":true,"count":' + $E.Count + '}')
            } else {
                [void]$sb.Append('{"name":"' + (ConvertTo-Js $E.N) + '","asize":' + [int64]$E.S + ',"dsize":' + [int64]$E.S + ',"mtime":1}')
            }
            if (-not $Last) { [void]$sb.Append(",`n") }
        }
        & $emit $Tree $true
        [void]$sb.Append("]`n")
        [IO.File]::WriteAllText($Path, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))
    }
    $tree = New-TDir 'C:\' @(
        (New-TFile 'pagefile.sys' (4 * $GB)), (New-TFile 'tiny.txt' 4096),
        (New-TDir 'Users' @(
            (New-TDir 'anna' @(
                (New-TDir 'Videos' @((New-TFile 'film {1}.mp4' (3 * $GB)), (New-TFile 'clip.mkv' (2 * $GB)), (New-TFile 'small.mp4' 500000))),
                (New-TDir 'Pictures' @((New-TFile 'a.jpg' (2 * $MB)), (New-TFile 'b.JPG' (3 * $MB)), (New-TFile 'c.png' 20000))),
                (New-TFile 'note "x".txt' 10))),
            (New-TDir 'bob' @((New-TFile 'big.iso' (1 * $GB)))),
            (New-TDir 'Public' @((New-TFile 'x.ini' 8192))))),
        (New-TDir 'Windows' @((New-TFile 'System32.dll' (1.5 * $GB)), (New-TDir 'Empty' @()))))
    $j1 = Join-Path $work 'gdu6.json'; Write-GduJson $j1 $tree $true
    $j2 = Join-Path $work 'ncdu.json'; Write-GduJson $j2 $tree $false
    $want = (Get-Tot $tree)[0]
    $r1 = Read-DspJson $j1
    function Get-Kid($N, [string]$Name) { foreach ($k in $N.K) { if ([string]$k.N -eq $Name) { return $k } }; return $null }
    Check '7a gdu 6 layout: the drive''s total is gdu''s' ($r1 -and [double]$r1.S -eq $want) ([string]$r1.S + ' vs ' + $want)
    $u = Get-Kid $r1 'Users'; $anna = Get-Kid $u 'anna'; $vid = Get-Kid $anna 'Videos'
    Check '7b ... biggest first, all the way down' ((@($r1.K | ForEach-Object { $_.N }) -join ',') -eq 'Users,pagefile.sys,Windows' -and (@($vid.K | ForEach-Object { $_.N }) -join ',') -eq 'film {1}.mp4,clip.mkv') (@($r1.K | ForEach-Object { $_.N }) -join ',')
    Check '7c ... a name with braces, and the drive''s escaped backslash, are read whole' ((Get-Kid $vid 'film {1}.mp4') -and $r1.N -eq 'C:\') ([string]$r1.N)
    Check '7d ... a file under 1 MB is in its folder''s lump, not kept' (-not (Get-Kid $vid 'small.mp4') -and [double]$vid.Lump -eq 500000 -and [double]$vid.LumpCount -eq 1) ([string]$vid.Lump)
    Check '7e ... a folder under 1 MB goes into its folder''s lump (Public, 8 KB), with its files counted' (-not (Get-Kid $u 'Public') -and [double]$u.Lump -eq 8192 -and [double]$u.LumpCount -eq 1) ([string]$u.Lump + ' / ' + $u.LumpCount)
    Check '7f ... the map''s items: kept children, then the lump as its own block, by size' ((@((Get-DspItems $vid) | ForEach-Object { if ($_.IsLump) { 'LUMP' } else { $_.N } }) -join ',') -eq 'film {1}.mp4,clip.mkv,LUMP') (@((Get-DspItems $vid) | ForEach-Object { $_.N }) -join ',')
    Check '7g ... paths: a drive root and a folder' ((Get-DspPath $r1) -eq 'C:\' -and (Get-DspPath $vid) -eq 'C:\Users\anna\Videos' -and (Get-DspShowName $r1) -eq 'C:') (Get-DspPath $vid)
    $r2 = Read-DspJson $j2
    $u2 = Get-Kid $r2 'Users'
    Check '7h ncdu layout (no folder totals): the same totals, summed while reading' ([double]$r2.S -eq $want -and [double]$u2.S -eq [double]$u.S -and [double]$u2.Lump -eq [double]$u.Lump) ([string]$r2.S + ' / ' + $u2.S + ' / ' + $u2.Lump)
    Check '7i ... and the same folders kept' ((@($r2.K | ForEach-Object { $_.N }) -join ',') -eq (@($r1.K | ForEach-Object { $_.N }) -join ','))
    $rd = Open-DspReader $j1; while (-not (Step-DspReader $rd 5)) { }
    Check '7j read a few lines a step (as the GUI does): the same tree, and gdu''s layout is thinned' ([double]$rd.Root.S -eq $want -and $rd.Thin -and (@($rd.Root.K | ForEach-Object { $_.N }) -join ',') -eq 'Users,pagefile.sys,Windows') ([string]$rd.Thin)
    $types = @(Get-DspTypes $r1)
    # (b.JPG counts as .jpg; c.png, 20 KB, was thinned out before it was read, so it is in "Small files", not Pictures)
    Check '7k file types: kinds, biggest first, with their extensions (lower case)' ($types[0].Text -eq 'Videos (.mp4 .mkv)' -and [double]$types[0].Size -eq (5 * $GB) -and @($types | Where-Object { $_.Text -eq 'Pictures (.jpg)' }).Count) (@($types | ForEach-Object { $_.Text }) -join ' | ')
    $big = @(Get-DspBiggest $u)
    Check '7l "Biggest in Users": a child folder shown by its own folders (anna\Videos), biggest first' ($big[0].Text -eq 'anna\Videos' -and $big[0].Size -eq [double]$vid.S -and @($big | Where-Object { $_.Text -eq 'bob\big.iso' }).Count) (@($big | ForEach-Object { $_.Text }) -join ' | ')
    $list = Format-DspList $u
    Check '7m Save list: size, share and path of every kept folder and file, biggest first' ($list -match '(?m)^\s+5\.0 GB\s+\d+\.\d%\s+C:\\Users\\anna\\Videos\\\r?$' -and $list.IndexOf('Users\anna\Videos\') -lt $list.IndexOf('Users\bob\big.iso')) (($list -split "`n") | Select-Object -First 5) -join ' / '
    # Erlbon/gdu's lean JSON: lumps already summed (no folder totals on that folder), types in the meta
    $lean = New-TDir 'D:\' @((New-TFile 'movie.mkv' (2 * $GB)), (New-TDir 'Docs' @((New-TFile 'a.pdf' (3 * $MB)), @{ D = $false; Lump = $true; S = 900000; Count = 40 }, (New-TDir 'Old' @((New-TFile 'z.docx' (2 * $MB)))))))
    $j3 = Join-Path $work 'lean.json'; Write-GduJson $j3 $lean $false '{"progname":"gdu","progver":"ianitor","ianitor_source":"walk","ianitor_types":{".mkv":[2147483648,1],".pdf":[4000000,30],".docx":[2097152,1],"":[5000,3],"*":[300,1]}}'
    $top = New-DspNode 'This PC' $true $null; $top.Virtual = $true
    $r3 = Open-DspReader -Path $j3 -Parent $top -Name 'D:\'; while (-not (Step-DspReader $r3)) { }
    $docs = Get-Kid $r3.Root 'Docs'
    Check '7n Erlbon/gdu''s lump ("ianitor_lump": true) is the folder''s lump, with its count' ([double]$docs.Lump -eq 900000 -and [double]$docs.LumpCount -eq 40 -and [double]$docs.S -eq (5 * $MB + 900000)) ([string]$docs.Lump + ' / ' + $docs.S)
    # (the meta has "" for files with no dot and "*" for the rest: 5.1's ConvertFrom-Json throws on "", so it is read by hand)
    Check '7o ... the drive goes under This PC; its types come from the meta' ($top.K.Count -eq 1 -and [double]$top.S -eq [double]$r3.Root.S -and (@(Get-DspTypes $r3.Root $r3.Meta)[0].Text) -eq 'Videos (.mkv)') (@(Get-DspTypes $r3.Root $r3.Meta | ForEach-Object { $_.Text }) -join ' | ')
    $cut = Join-Path $work 'cut.json'; $t1 = [IO.File]::ReadAllText($j1); [IO.File]::WriteAllText($cut, $t1.Substring(0, [int]($t1.Length * 0.6)))
    $r4 = Read-DspJson $cut
    Check '7p a cut-off file (gdu stopped): what was read stays, no error box' ($r4 -and $r4.N -eq 'C:\' -and $r4.K.Count -ge 1)

    # 11. Erlend's answers 2516-2521 (9 Dec 2026), the engine side (IanitorDiskSpace.ps1, no window code: 2522A)
    $chainT = New-TDir 'E:\' @(
        (New-TDir 'Games' @((New-TDir 'Steam' @((New-TDir 'steamapps' @((New-TFile 'world.pak' (3 * $GB)), (New-TFile 'model.safetensors' (2 * $GB)), (New-TFile 'README' (5 * $MB)))))))),
        (New-TDir 'Data' @((New-TFile 'old.iso' (1 * $GB)), (New-TFile 'lib.pdb' (40 * $MB)), (New-TFile 'page.html' (2 * $MB)), (New-TFile 'odd.qqq' (3 * $MB)))))
    $j5 = Join-Path $work 'chain.json'; Write-GduJson $j5 $chainT $true
    $r5 = Read-DspJson $j5
    $games = Get-Kid $r5 'Games'; $apps = Get-Kid (Get-Kid $games 'Steam') 'steamapps'; $data = Get-Kid $r5 'Data'
    Check '11a 2516A a chain of single folders ends at its last one (Games > Steam > steamapps)' ([object]::ReferenceEquals((Get-DspChainEnd $games), $apps) -and [object]::ReferenceEquals((Get-DspChainEnd $data), $data))
    Check '11b ... and its block is named by them all' ((Get-DspChainName $games) -eq 'Games \ Steam \ steamapps' -and (Get-DspChainName $data) -eq 'Data') (Get-DspChainName $games)
    Check '11c ... a folder with small files in it is not passed through (Users holds anna, bob and a lump)' ([object]::ReferenceEquals((Get-DspChainEnd $u), $u))
    Check '11d the new kinds: AI models, Code, Web, No extension; an unknown one is Other' ((Get-DspKind '.safetensors') -eq 'AI models' -and (Get-DspKind '.pdb') -eq 'Code' -and (Get-DspKind '.html') -eq 'Web' -and (Get-DspKind '') -eq 'No extension' -and (Get-DspKind '.qqq') -eq 'Other')
    Check '11d2 a long extension is read whole (.safetensors, 11 letters; it was cut at 7 before)' ((Get-DspExt 'm.safetensors') -eq '.safetensors' -and $apps.T.ContainsKey('.safetensors') -and (Get-DspExt 'README') -eq '')
    $t5 = @(Get-DspTypes $data)
    Check '11e File types: "Other" shows its extensions like the other kinds' (@($t5 | Where-Object { $_.Text -eq 'Other (.qqq)' }).Count -and @($t5 | Where-Object { $_.Text -eq 'Code (.pdb)' }).Count) (@($t5 | ForEach-Object { $_.Text }) -join ' | ')
    Check '11f 2517B a block''s main kind: the kind that fills most of it; a file by its own; a lump is Small' ((Get-DspMainKind $apps) -eq 'Programs' -and (Get-DspMainKind $data) -eq 'Disk images' -and (Get-DspMainKind (Get-Kid $apps 'model.safetensors')) -eq 'AI models' -and (Get-DspMainKind @{ IsLump = $true }) -eq 'Small')
    $f5 = Find-DspNames $r5 'STEAM'
    $fd = Find-DspNames $r5 'a'
    Check '11g 2518A Find: any case, folders and files, biggest first' ($f5.Count -eq 2 -and ((@($f5 | ForEach-Object { $_.N }) | Sort-Object) -join ',') -eq 'Steam,steamapps' -and [double]$fd[0].S -eq [double]$games.S -and $fd[$fd.Count - 1].N -eq 'page.html') (@($fd | ForEach-Object { $_.N }) -join ',')
    Check '11h ... small files are never found (they were only counted): tiny.txt is not' ((Find-DspNames $r1 'tiny').Count -eq 0 -and (Find-DspNames $r1 'film').Count -eq 1)
    $hl = Get-DspHighlight $f5
    Check '11i ... the blocks on the way to a hit are marked (Games), the others not (Data)' ($hl.Contains($games) -and $hl.Contains($apps) -and -not $hl.Contains($data))
    $k5 = Get-DspKindFiles $r1 'Videos'
    Check '11j 2520A one kind''s files under a folder, biggest first' ($k5.Count -eq 2 -and $k5[0].N -eq 'film {1}.mp4' -and $k5[1].N -eq 'clip.mkv') (@($k5 | ForEach-Object { $_.N }) -join ',')
    $csv = Format-DspCsv $u
    $cl = @($csv -split "`r?`n" | Where-Object { $_ })
    Check '11k 2521A the CSV: a header, semicolons, bytes, share, the path quoted, the kind' ($cl[0] -eq 'size_bytes;share_percent;path;kind' -and $cl[1] -match '^\d+;\d+\.\d\d;"C:\\Users\\anna\\";Folder$' -and @($cl | Where-Object { $_ -match ';"C:\\Users\\bob\\big\.iso";Disk images$' }).Count) ($cl[0..2] -join ' / ')
    $qT = New-TDir 'Q:\' @((New-TFile 'say "hi".mkv' (2 * $MB)))
    $j6 = Join-Path $work 'quote.json'; Write-GduJson $j6 $qT $true
    Check '11m ... a quote in a kept name is doubled in the CSV' ((Format-DspCsv (Read-DspJson $j6)) -match ';"Q:\\say ""hi""\.mkv";Videos')

    # 8. the treemap layout (squarified): every block inside, the area shared out by size
    $sz = [double[]]@(6, 6, 4, 3, 2, 2, 1)
    $rs = Get-DspLayout -Sizes $sz -X 10 -Y 20 -W 600 -H 400
    $area = 0.0; $inside = $true; $prop = $true
    for ($i = 0; $i -lt $rs.Count; $i++) {
        $q = $rs[$i]; $area += $q.Width * $q.Height
        if ($q.X -lt 9.9 -or $q.Y -lt 19.9 -or $q.Right -gt 610.1 -or $q.Bottom -gt 420.1) { $inside = $false }
        if ([Math]::Abs(($q.Width * $q.Height) / (600 * 400) - $sz[$i] / 24) -gt 0.001) { $prop = $false }
    }
    Check '8a one block per size' ($rs.Count -eq $sz.Count) ([string]$rs.Count)
    Check '8b every block inside the area, the whole area used' ($inside -and [Math]::Abs($area - 240000) -lt 1) ([string]$area)
    Check '8c each block''s area in proportion to its size' $prop
    $one = Get-DspLayout -Sizes ([double[]]@(5)) -X 0 -Y 0 -W 100 -H 50
    Check '8d one size fills the area; sizes over 2 GB (Max(int) once threw) are fine' ($one.Count -eq 1 -and $one[0].Width -eq 100 -and $one[0].Height -eq 50 -and (Get-DspLayout -Sizes ([double[]]@(300e9, 100e9)) -X 0 -Y 0 -W 100 -H 100).Count -eq 2)

    # 9. gdu's command line, the drives
    Check '9a gdu: no TUI, no progress, the JSON to a file; a root bare' ((Get-DspGduArgs -Root 'C:' -Out 'T:\o.json') -eq '-n -p -o "T:\o.json" C:\') (Get-DspGduArgs -Root 'C:' -Out 'T:\o.json')
    Check '9b ... a path with a space quoted without its last backslash; --ianitor for Erlbon/gdu' ((Get-DspGduArgs -Root 'D:\My Files\' -Out 'T:\o.json' -Lean $true) -eq '-n --ianitor -l "T:\o.json.log" -o "T:\o.json" "D:\My Files"') (Get-DspGduArgs -Root 'D:\My Files\' -Out 'T:\o.json' -Lean $true)
    $said = New-Object System.IO.StreamReader((New-Object System.IO.MemoryStream(, [Text.Encoding]::ASCII.GetBytes("{`"counted`":5000}`n{`"counted`":7000000000}`n"))))
    $job = @{ Proc = @{ StandardOutput = $said } }; $n = 0
    while ((Get-DspGduCounted $job) -lt 7e9 -and $n++ -lt 100) { Start-Sleep -Milliseconds 20 }
    Check '9e how much gdu has counted while it walks the folders: the last line it wrote' ((Get-DspGduCounted $job) -eq 7e9) ([string]$job.Counted)
    $silent = New-Object System.IO.StreamReader((New-Object System.IO.MemoryStream(, [byte[]]@())))
    Check '9f ... nothing said, as while it reads the file table: -1' ((Get-DspGduCounted @{ Proc = @{ StandardOutput = $silent } }) -eq -1)
    $lg = Join-Path $work 'gdu.log'
    [IO.File]::WriteAllText($lg, ('time=x level=INFO msg="file table not read, walking the folders" reason="opening the volume C:\\: Access is denied. (unsupported operation)"' + "`n" + 'time=x level=INFO msg="lean scan done" source=walk'))
    Check '9g why gdu walked the folders, from its log' ((Get-DspWalkReason $lg) -eq 'opening the volume C:\: Access is denied.') (Get-DspWalkReason $lg)
    [IO.File]::WriteAllText($lg, 'time=x level=INFO msg="lean scan done" source=mft')
    Check '9h ... and nothing when it read the file table' ((Get-DspWalkReason $lg) -eq '')
    Check '9c the drives asked for, as roots' ((@(Get-DspRoots @('c:', 'D:\')) -join ' ') -eq 'C:\ D:\')
    $old = $env:IANITOR_GDU; $env:IANITOR_GDU = Join-Path $work 'no-gdu.exe'
    Check '9d gdu not here: Get-DspGduExe says so' ((Get-DspGduExe) -eq '')
    $env:IANITOR_GDU = $old

    # 10. the GUI itself, from the test files (no disk is read, gdu does not run). Each run is its own hidden process
    # with a timeout; its window is off screen (-RenderPng) and only drawn to a PNG.
    function Invoke-Ds([string[]]$More, [int]$Seconds = 120) {
        $n = [guid]::NewGuid().ToString('N').Substring(0, 8); $so = Join-Path $work ('out-' + $n + '.txt'); $se = Join-Path $work ('err-' + $n + '.txt')
        $q = @($More | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } })
        $p = Start-Process -FilePath (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -WindowStyle Hidden -PassThru -RedirectStandardOutput $so -RedirectStandardError $se `
            -ArgumentList (@('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + (Join-Path $repo 'owntools\ianitor-diskspace.ps1') + '"')) + $q)
        if (-not $p.WaitForExit($Seconds * 1000)) { try { $p.Kill() } catch { }; return @('HUNG') }
        $lines = @(); foreach ($f in @($so, $se)) { if (Test-Path -LiteralPath $f) { $lines += @(Get-Content -LiteralPath $f | ForEach-Object { [string]$_ }) } }
        return $lines
    }
    function Get-Line($Out, [string]$Head) { $l = @($Out | Where-Object { $_ -like ($Head + ': *') } | Select-Object -First 1); if ($l.Count) { return $l[0].Substring($Head.Length + 2) }; return '' }
    $oldW = $env:IANITOR_WINDIRSTAT; $oldD = $env:IANITOR_DOSSIER
    $env:IANITOR_WINDIRSTAT = Join-Path $work 'no-windirstat.exe'; $env:IANITOR_DOSSIER = Join-Path $work 'no-dossier.exe'
    $png = Join-Path $work 'top.png'
    $o = Invoke-Ds @('-FromJson', $j1, '-RenderPng', $png)
    Check '10a the GUI draws the drive' ((Test-Path -LiteralPath $png) -and (Get-Item -LiteralPath $png).Length -gt 8000) ($o -join ' / ')
    Check '10b the path: the drive and what it holds' ((Get-Line $o 'path') -eq ('C: (' + (Format-IanitorDiskSize $want) + ' used)')) (Get-Line $o 'path')
    Check '10c the blocks: the drive''s folders and big files, biggest first, names and sizes' ((Get-Line $o 'blocks') -like 'Users 6.0 GB | pagefile.sys 4.0 GB | Windows 1.5 GB*') (Get-Line $o 'blocks')
    Check '10d the biggest folders'' own folders are drawn inside them' ((Get-Line $o 'inner') -like '*anna*') (Get-Line $o 'inner')
    $bt = Get-Line $o 'buttons'
    Check '10e Back, the four buttons of mockup B, Colour and Find, each with an icon; at the start Back and Up are greyed; without Dossier and WinDirStat theirs are' ($bt -eq 'Back (greyed) | Up (greyed) | Open in Dossier (greyed) | Save list | Open in WinDirStat (greyed) | Colour: folders | Find') $bt
    Check '10f the foot says it only reads' ((Get-Line $o 'foot') -like 'Reads only: nothing in this window can delete.*') (Get-Line $o 'foot')
    Check '10g no error caught' (-not @($o | Where-Object { $_ -like '*Unexpected error*' -or $_ -like '*Exception*' }).Count) ($o -join ' / ')
    $standW = Join-Path $work 'WinDirStat.exe'; [IO.File]::WriteAllText($standW, 'not a program'); $env:IANITOR_WINDIRSTAT = $standW
    $standD = Join-Path $work 'dossier.exe'; [IO.File]::WriteAllText($standD, 'not a program'); $env:IANITOR_DOSSIER = $standD
    $saved = Join-Path $work 'users list.txt'
    $o = Invoke-Ds @('-FromJson', $j1, '-Open', 'C:\Users', '-RenderPng', (Join-Path $work 'users.png'), '-SaveList', $saved)
    Check '10h -Open C:\Users: the path goes on with Users' ((Get-Line $o 'path') -like 'C: (*) > Users') (Get-Line $o 'path')
    Check '10i ... Up, Dossier and WinDirStat lit (both found, never started in a test); Back greyed (nowhere before)' ((Get-Line $o 'buttons') -eq 'Back (greyed) | Up | Open in Dossier | Save list | Open in WinDirStat | Colour: folders | Find') (Get-Line $o 'buttons')
    Check '10j ... the lists beside the map' ((Get-Line $o 'biggest') -like 'anna\Videos 5.0 GB | bob\big.iso 1.0 GB*' -and (Get-Line $o 'types') -like 'Videos (.mp4 .mkv) 5.0 GB*') ((Get-Line $o 'biggest') + ' / ' + (Get-Line $o 'types'))
    Check '10k ... Save list wrote the list of Users' ((Test-Path -LiteralPath $saved) -and ([IO.File]::ReadAllText($saved) -match 'C:\\Users\\anna\\Videos\\') -and (Get-Line $o 'foot') -like '*The list is saved:*') (Get-Line $o 'foot')
    $o = Invoke-Ds @('-FromJson', ($j1 + ',' + $j3), '-RenderPng', (Join-Path $work 'two.png'))
    Check '10l two drives: This PC holds both' ((Get-Line $o 'path') -eq 'This PC' -and (Get-Line $o 'blocks') -like 'C: * | D: *') ((Get-Line $o 'path') + ' / ' + (Get-Line $o 'blocks'))
    Check '10l2 ... and the foot says the reading is done' ((Get-Line $o 'foot') -like '*Read from a saved gdu list.*') (Get-Line $o 'foot')
    $o = Invoke-Ds @('-FromJson', $j1, '-Probe', '-Open', 'C:\Users\anna\Videos')
    Check '10m -Probe: no window, the biggest and the kinds as text' (($o -join "`n") -match 'Disk space: C:\\Users\\anna\\Videos, 5\.0 GB' -and ($o -join "`n") -match 'Videos \(\.mp4 \.mkv\)') ($o -join ' / ')
    # 2516A-2521A in the GUI
    $o = Invoke-Ds @('-FromJson', $j5, '-RenderPng', (Join-Path $work 'chain.png'))
    Check '10p 2516A the chain is one block named by them all' ((Get-Line $o 'blocks') -like 'Games \ Steam \ steamapps 5.0 GB | Data *') (Get-Line $o 'blocks')
    Check '10q ... and the block holds the last folder''s files' ((Get-Line $o 'inner') -like 'world.pak | model.safetensors*') (Get-Line $o 'inner')
    $o = Invoke-Ds @('-FromJson', $j5, '-Open', 'E:\Games', '-RenderPng', (Join-Path $work 'chain2.png'))
    Check '10r ... going into the chain lands in its last folder; Up from there goes past the chain to the drive' ((Get-Line $o 'path') -like 'E: (*) > Games > Steam > steamapps' -and (Get-Line $o 'buttons') -like 'Back (greyed) | Up | *') ((Get-Line $o 'path') + ' / ' + (Get-Line $o 'buttons'))
    $o = Invoke-Ds @('-FromJson', $j5, '-Colour', 'kinds', '-RenderPng', (Join-Path $work 'kinds.png'))
    Check '10s 2517B Colour: kinds colours each block by its main kind; the button says so' ((Get-Line $o 'colours') -eq 'kinds: Games \ Steam \ steamapps=Programs | Data=Disk images' -and (Get-Line $o 'buttons') -like '*| Colour: kinds | Find') ((Get-Line $o 'colours') + ' / ' + (Get-Line $o 'buttons'))
    $o = Invoke-Ds @('-FromJson', $j1, '-Find', 'clip', '-RenderPng', (Join-Path $work 'find.png'))
    Check '10t 2518A Find: the hit listed beside the map with its path from here' ((Get-Line $o 'pick') -like 'Found 1: "clip" in C:: Users\anna\Videos\clip.mkv 2.0 GB') (Get-Line $o 'pick')
    Check '10u ... the blocks on the way to it marked (Users), the others not' ((Get-Line $o 'marked') -like 'Users*' -and (Get-Line $o 'marked') -notlike '*pagefile*') (Get-Line $o 'marked')
    $o = Invoke-Ds @('-FromJson', $j1, '-Kind', 'Videos', '-RenderPng', (Join-Path $work 'kind.png'))
    Check '10v 2520A a kind clicked: its biggest files beside the map' ((Get-Line $o 'pick') -like 'Videos in C:: Users\anna\Videos\film {1}.mp4 3.0 GB | Users\anna\Videos\clip.mkv 2.0 GB') (Get-Line $o 'pick')
    $savedCsv = Join-Path $work 'users list.csv'
    $o = Invoke-Ds @('-FromJson', $j1, '-Open', 'C:\Users', '-RenderPng', (Join-Path $work 'csv.png'), '-SaveList', $savedCsv)
    Check '10w 2521A Save list with a .csv name writes the CSV (with a byte order mark for Excel)' ((Test-Path -LiteralPath $savedCsv) -and ([IO.File]::ReadAllText($savedCsv)).StartsWith('size_bytes;share_percent;path;kind') -and ([IO.File]::ReadAllBytes($savedCsv)[0] -eq 0xEF)) (Get-Line $o 'foot')
    Check '10x no error caught in these runs' (-not @($o | Where-Object { $_ -like '*Unexpected error*' -or $_ -like '*Exception*' }).Count) ($o -join ' / ')
    $env:IANITOR_WINDIRSTAT = $oldW; $env:IANITOR_DOSSIER = $oldD
    $ds = [IO.File]::ReadAllText((Join-Path $repo 'owntools\ianitor-diskspace.ps1'))
    Check '10n nothing in the GUI deletes, moves or writes on a disk (no Remove-Item outside its own temp folder)' (-not ($ds -match 'Remove-Item -LiteralPath \$(?!script:DsTmp|j\.Out|tmp)') -and -not ($ds -match '\bMove-Item\b|\.Delete\(|DeleteFile'))
    Check '10o every action has a button: Backspace = Back, Alt+Up = Up, Ctrl+S = Save list, Enter = Find (keys are shortcuts only)' ($ds.Contains('$script:DsBack.PerformClick()') -and $ds.Contains('$script:DsUp.PerformClick()') -and $ds.Contains("`$e.KeyCode -eq 'S'") -and $ds.Contains('$script:DsFind = New-DsBarButton'))

    # 6. ASCII and parse of the files this part changed
    foreach ($f in @('IanitorBuild.ps1', 'Build-Ianitor.ps1', 'owntools\IanitorDisks.ps1', 'owntools\IanitorDiskCard.ps1', 'footgun\ianitor-footgun.ps1',
                     'footgun\IanitorWipe.ps1', 'pe\panel\ianitor-menu.ps1', 'pe\panel\ianitor-notae.ps1', 'tests\diskspace\test-diskspace.ps1', 'tools-manifest.json',
                     'owntools\ianitor-diskspace.ps1', 'owntools\IanitorDiskSpace.ps1', 'art\Make-FamilyIcons.ps1', 'theming\gdu\LICENSE.md')) {
        $p = Join-Path $repo $f
        $bytes = [IO.File]::ReadAllBytes($p)
        Check ('6 ' + $f + ' is ASCII') (-not @($bytes | Where-Object { $_ -gt 127 }).Count)
        if ($f -like '*.ps1') { $err = $null; [void][System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$null, [ref]$err); Check ('6 ' + $f + ' parses') (-not @($err).Count) }
    }
} finally {
    try { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction Stop } catch { }
}
Write-Host ('{0} passed, {1} failed' -f $script:passes, $script:fails)
exit $script:fails
