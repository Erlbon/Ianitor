<#
  Push-ClamavTest.ps1 - copy the ClamAV prototype test onto the ianitor-test VM's stick (feature thread, 1 Dec 2026).
  Erlend runs this in his admin shell (it mounts stick.vhdx). It touches NO build file: it only writes
  <stick data partition>\ianitorpe\clamav-test\ (engine, signatures, test signature, fake target, Measure-Scan.ps1,
  run.cmd, freshclam.conf; about 175 MB), then starts the VM again.
  In the PE: open Command Prompt and run  D:\ianitorpe\clamav-test\run.cmd  (the letter may differ: the drive that
  has \ianitor). Afterwards: Run-IanitorVm.ps1 -Logs copies \ianitorpe\logs (with clamav-test.txt) to the host.
  -Remove deletes the test folder from the stick again.
#>
param([switch]$Remove, [switch]$NoStart, [switch]$NoPause)   # -NoStart/-NoPause (main thread, 1 Dec): for Push-FeatureTests.ps1
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'IanitorDev.ps1')   # places: dev\ianitor-dev-settings.json
$name = $IdVmName
$stick = $IdStickVhd
$src = [string]$IdDev.FeatureTests.Clamav   # the feature folder (proto\engine, db, testsig, fake-target, conf)
if (-not (Test-Path $stick)) { Write-Host "no $stick" -ForegroundColor Red; return }
$vm = Get-VM -Name $name -ErrorAction SilentlyContinue
if ($vm -and $vm.State -ne 'Off') { Write-Host 'Turning the VM off to update the stick ...'; Stop-VM -Name $name -TurnOff -Force }
$disk = Mount-VHD -Path $stick -Passthru | Get-Disk
try {
    $data = @(Get-Partition -DiskNumber $disk.Number | Where-Object { $_.DriveLetter } |
              ForEach-Object { "$($_.DriveLetter):\" } | Where-Object { Test-Path (Join-Path $_ 'w11ppi\stick.id') })[0]
    if (-not $data) { throw 'data partition (w11ppi\stick.id) not found on the stick' }
    $to = Join-Path $data 'ianitorpe\clamav-test'
    if (Test-Path $to) { Remove-Item -LiteralPath $to -Recurse -Force }
    if ($Remove) { Write-Host "Removed $to" } else {
        New-Item -ItemType Directory -Force -Path $to | Out-Null
        foreach ($d in 'engine', 'db', 'testsig', 'fake-target', 'conf') {
            & robocopy.exe (Join-Path $src "proto\$d") (Join-Path $to $d) /E /NFL /NDL /NJH /NJS /NP | Out-Null
            if ($LASTEXITCODE -ge 8) { throw "robocopy $d failed (exit $LASTEXITCODE)" }
        }
        Copy-Item (Join-Path $IdRepo 'tests\clamav\Measure-Scan.ps1') $to
        Copy-Item (Join-Path $PSScriptRoot 'run.cmd') $to
        $mb = (Get-ChildItem $to -Recurse -File | Measure-Object Length -Sum).Sum / 1MB
        Write-Host ('ClamAV test pushed to {0} ({1:n1} MB)' -f $to, $mb)
    }
} finally { Dismount-VHD -Path $stick }
if (-not $NoStart -and (Get-VM -Name $name -ErrorAction SilentlyContinue)) {
    Start-VM -Name $name
    Start-Process vmconnect.exe -ArgumentList 'localhost', $name | Out-Null
    Write-Host "VM $name started. In the PE: Command Prompt, then  D:\ianitorpe\clamav-test\run.cmd"
}
if (-not $NoPause) { Write-Host 'Press Enter to close this window.'; [void](Read-Host) }
