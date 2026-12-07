# render-all.ps1 - draws the Viper window in each state from the test disks (files, never real disks)
$here = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'footgun'   # the repo's footgun folder
$tool = Join-Path $here 'ianitor-footgun.ps1'
$fake = Join-Path $PSScriptRoot 'fake-disks.json'
$out = Join-Path $PSScriptRoot 'renders'; New-Item -ItemType Directory -Force -Path $out | Out-Null
$cases = @(
    @('list', -1, 900, 760, 'fg-list.png'),
    @('list', -1, 640, 600, 'fg-list-narrow.png'),
    @('list', 2, 900, 760, 'fg-hdd-hidden.png'),
    @('confirm', 0, 900, 760, 'fg-confirm.png'),
    @('countdown', 0, 900, 760, 'fg-countdown.png'),
    @('running', 2, 900, 760, 'fg-running.png'),
    @('done', 0, 900, 760, 'fg-done.png'),
    @('refused', 5, 900, 760, 'fg-refused.png')
)
foreach ($c in $cases) {
    $png = Join-Path $out $c[4]
    & (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })) -NoProfile -ExecutionPolicy Bypass -File $tool -FakeDisks $fake -RenderPng $png -RenderState $c[0] -RenderDisk $c[1] -TestWidth $c[2] -TestHeight $c[3]
}
