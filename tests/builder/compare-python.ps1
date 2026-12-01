<#
  compare-python.ps1 - runs each Python helper and its PowerShell port (IanitorPe.ps1) on the same real files and
  compares the results. Reads images and registry only; writes only under -Work. ASCII only.
    powershell -File compare-python.ps1 -Work <scratch> -PyTools <folder with the .py helpers> -SevenZip <7z.exe>
      -PeWim <a stock winpe.wim> -Esd <install.esd> -CatDir <folder of .cat> -CatFiles <folder of files to look up>
      -RegRaw <folder of reg.exe exports> -WlanReg <the .reg the Python made> [-SkipClosure]
#>
param([Parameter(Mandatory)][string]$Work, [string]$PyTools, [string]$PyWifi, [string]$SevenZip, [string]$PeWim, [string]$Esd,
      [string]$CatDir, [string]$CatFiles, [string]$RegRaw, [string]$WlanReg, [switch]$SkipClosure)
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'IanitorPe.ps1')   # tests\builder -> repo root
New-Item -ItemType Directory -Force -Path $Work | Out-Null
$fails = 0
function Same([string]$Name, [string[]]$A, [string[]]$B) {
    $d = @(Compare-Object -ReferenceObject @($A) -DifferenceObject @($B) -CaseSensitive -SyncWindow 0)
    $order = (@($A) -join "`n") -ceq (@($B) -join "`n")
    if (-not $d.Count -and $order) { Write-Host ('SAME  ' + $Name + ' (' + @($A).Count + ' lines)') }
    else {
        Write-Host ('DIFF  ' + $Name + ': python ' + @($A).Count + ' lines, powershell ' + @($B).Count + ' lines, ' + $d.Count + ' differ' + $(if (-not $d.Count) { ' (order only)' } else { '' }))
        $d | Select-Object -First 8 | ForEach-Object { Write-Host ('      ' + $_.SideIndicator + ' ' + $_.InputObject) }
        $script:fails++
    }
}
function Invoke-Python([string[]]$A) { $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'; $o = & py.exe -3 -I @A 2>&1; $ErrorActionPreference = $eap; return @($o | ForEach-Object { [string]$_ }) }

# 1. the PE's System32 list from a WIM
$pyList = @(& $SevenZip l -ba -slt $PeWim | py.exe -3 -I (Join-Path $PyTools 'wim_sys32_list.py'))
$psList = @(Get-IbWimSystem32Names $SevenZip $PeWim)
Same 'System32 names in the WIM' $pyList $psList
$peTxt = Join-Path $Work 'pe-system32.txt'
[IO.File]::WriteAllLines($peTxt, [string[]]$pyList)

# 2. imports of every program file in each folder, against that list (pe_imports.py's own report format)
foreach ($folder in @($CatFiles)) {
    if (-not $folder) { continue }
    $pyRep = Invoke-Python @((Join-Path $PyTools 'pe_imports.py'), $folder, $peTxt)
    $psRep = @(Get-IbMissingImports $folder $pyList | ForEach-Object {
        $u = @($_.Users); $more = $(if ($u.Count -gt 4) { ' ...' } else { '' })
        $_.State.PadRight(8) + ' ' + $_.Dll.PadRight(40) + ' <- ' + (@($u | Select-Object -First 4) -join ', ') + $more })
    Same ('imports of ' + $folder) $pyRep $psRep
}

# 3. COM proxy keys, against the stock PE's SOFTWARE hive (taken out of the WIM read-only)
$hiveDir = Join-Path $Work 'hive'
$inner = 'Windows' + [char]92 + 'System32' + [char]92 + 'config' + [char]92 + 'SOFTWARE'
& $SevenZip e -y ('-o' + $hiveDir) $PeWim ('1' + [char]92 + $inner) | Out-Null   # a WIM with several images
$hive = Join-Path $hiveDir 'SOFTWARE'
if (-not (Test-Path -LiteralPath $hive)) { & $SevenZip e -y ('-o' + $hiveDir) $PeWim $inner | Out-Null }   # one image: no index folder
$root = 'HKEY_LOCAL_MACHINE' + [char]92 + 'IANITOR_SW'
$pyReg = Join-Path $Work 'proxy-py.reg'; $psReg = Join-Path $Work 'proxy-ps.reg'
$pyOut = Invoke-Python @((Join-Path $PyTools 'make_proxy_reg.py'), $hive, $pyReg, $root)
$r = New-IbProxyReg $hive $psReg $root
Write-Host ('      python: ' + ($pyOut -join ' / '))
Write-Host ('      powershell: ' + $r.Written + ' interfaces written (' + $r.Already + ' already in the PE hive); must-haves in it: ' + $r.Has.Count + ' of 2')
Same 'proxy .reg text' ([IO.File]::ReadAllLines($pyReg, [Text.Encoding]::Unicode)) ([IO.File]::ReadAllLines($psReg, [Text.Encoding]::Unicode))
$pyB = [IO.File]::ReadAllBytes($pyReg); $psB = [IO.File]::ReadAllBytes($psReg)
if ($pyB.Length -eq $psB.Length -and -not @(for ($i = 0; $i -lt $pyB.Length; $i++) { if ($pyB[$i] -ne $psB[$i]) { 1; break } }).Count) { Write-Host 'SAME  proxy .reg bytes' } else { Write-Host ('DIFF  proxy .reg bytes (' + $pyB.Length + ' vs ' + $psB.Length + ')'); $fails++ }

# 4. which catalogs sign which files
if ($CatDir -and $CatFiles) {
    $files = @(Get-ChildItem -LiteralPath $CatFiles -File | Sort-Object Name | ForEach-Object { $_.FullName })
    $lst = Join-Path $Work 'catfiles.txt'; [IO.File]::WriteAllLines($lst, [string[]]$files)
    $pyCat = Join-Path $Work 'cat-py.txt'
    $null = Invoke-Python @((Join-Path $PyWifi 'find_catalogs.py'), $CatDir, $pyCat, ('@' + $lst))
    $psCat = @(Format-IbCatalogLines (Find-IbCatalogs $CatDir $files))
    Same ('catalogs for ' + $files.Count + ' files') ([IO.File]::ReadAllLines($pyCat)) $psCat
}

# 5. the offline service .reg, against the one the Python made from the same exports
if ($RegRaw -and $WlanReg) {
    $svc = @('WlanSvc', 'Wcmsvc', 'EapHost', 'NativeWifiP', 'Ndisuio', 'vwififlt', 'vwifibus')
    $bs = [string][char]92
    $from = 'HKEY_LOCAL_MACHINE' + $bs + 'SYSTEM' + $bs + 'CurrentControlSet'; $to = 'HKEY_LOCAL_MACHINE' + $bs + 'IANITOR_SYS' + $bs + 'ControlSet001'
    $drop = @(($bs + 'NativeWifiP' + $bs + 'Parameters' + $bs + 'Adapters'), ($bs + 'NativeWifiP' + $bs + 'Parameters' + $bs + 'NdisAdapters'))
    $psW = Join-Path $Work 'wlan-ps.reg'
    $r = New-IbServiceReg @($svc | ForEach-Object { Join-Path $RegRaw ($_ + '.reg') }) $psW $from $to $drop
    $norm = { param($p) ([IO.File]::ReadAllText($p, [Text.Encoding]::Unicode) -replace "`r+`n", "`n").TrimEnd("`n").Split("`n") }
    Same 'WLAN service .reg (line ends normalised)' (& $norm $WlanReg) (& $norm $psW)
    $raw = [IO.File]::ReadAllText($WlanReg, [Text.Encoding]::Unicode)
    Write-Host ('      the Python file has ' + ([regex]::Matches($raw, "`r`r`n")).Count + ' CR-CR-LF line ends (Python text mode adds a CR to "\r\n")')
}

# 6. the DLL closure out of install.esd (slow: one 7-Zip run per DLL)
if (-not $SkipClosure -and $Esd) {
    $seed = @('d3d11.dll', 'd3d12.dll', 'dxgi.dll', 'd3d9.dll', 'pdh.dll', 'oledlg.dll', 'onecoreuapcommonproxystub.dll')
    $pyOut = Join-Path $Work 'closure-py'; $psOut = Join-Path $Work 'closure-ps'
    $pyRep = Invoke-Python (@((Join-Path $PyTools 'collect_pe_dlls.py'), $SevenZip, $Esd, '1', $peTxt, $pyOut) + $seed)
    $c = Copy-IbDllClosure $SevenZip $Esd '1' $pyList $psOut $seed
    $pyNames = @($pyRep | Where-Object { $_ -match '^collected ' } | ForEach-Object { ($_ -split '\s+')[1] })
    $pyMiss = @($pyRep | Where-Object { $_ -match '^NOT IN IMAGE ' } | ForEach-Object { $_.Substring(13) })
    Same 'DLLs collected' $pyNames $c.Collected
    Same 'DLLs not in the image' $pyMiss $c.Missing
    $h1 = @(Get-ChildItem $pyOut -File | Sort-Object Name | ForEach-Object { $_.Name + ' ' + (Get-FileHash $_.FullName).Hash })
    $h2 = @(Get-ChildItem $psOut -File | Sort-Object Name | ForEach-Object { $_.Name + ' ' + (Get-FileHash $_.FullName).Hash })
    Same 'collected files, by hash' $h1 $h2
}
Write-Host ('differences: ' + $fails)
exit $fails
