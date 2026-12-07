<#
  Invoke-IanitorVmOutside.ps1 - drive the test VM from the outside (1836A, 1841C, 1843C, 6 Dec 2026). Part of Ianitor.
  Licence: MIT (see LICENSE in the repo).

  Nothing runs inside the guest for this: the VM program gives the screen picture, the keyboard and the mouse. Each VM
  program has its own adapter in dev\vm-outside\<program>.ps1 with the same functions; Hyper-V is the first (hyperv.ps1).

    -Do info                                   the VM's state, screen size and COM1
    -Do screen [-Out <file.png>]               the VM's screen at its real size (default <Dev.LogRoot>\screens\vm-<time>.png)
    -Do type -Text <text>                      printable ASCII, about 10 characters a second
    -Do key -Key <vk>                          one virtual key (13 Enter, 27 Esc, 9 Tab, 91 Windows)
    -Do keys -Keys 17,67                       a combination (pressed in order, released in reverse)
    -Do move -X <x> -Y <y>
    -Do click [-X -Y] [-Button 1|2|3]          left, right or middle; -Do rightclick and -Do doubleclick for short
    -Do drag -X -Y -ToX -ToY [-Button 1]
    -Do scroll -Delta <n> [-X -Y]              positive = up, 120 = one notch
  The answer is one line of JSON. -Vm defaults to Dev.VmName in dev\ianitor-dev-settings.json, else ianitor-test.
  Needs Hyper-V Administrators (or an elevated shell). ASCII only.
#>
param([Parameter(Mandatory)][ValidateSet('info', 'screen', 'type', 'key', 'keys', 'move', 'click', 'rightclick', 'doubleclick', 'drag', 'scroll')][string]$Do,
      [ValidateSet('hyperv')][string]$Program = 'hyperv', [string]$Vm, [string]$Text, [int]$Key, [int[]]$Keys,
      [int]$X = -1, [int]$Y = -1, [int]$ToX = -1, [int]$ToY = -1, [int]$Button = 1, [int]$Delta, [string]$Out)
$PSDefaultParameterValues['ConvertFrom-Json:DateKind'] = 'String'   # PowerShell 7 turns ISO times in JSON into DateTime; keep them as text, as 5.1 does (5.1 ignores this)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot ('vm-outside\' + $Program + '.ps1'))

$dev = $null
$ds = Join-Path $PSScriptRoot 'ianitor-dev-settings.json'
try { if (Test-Path -LiteralPath $ds) { $dev = (Get-Content -LiteralPath $ds -Raw | ConvertFrom-Json).Dev } } catch { }
if (-not $Vm) { $Vm = $(if ($dev -and $dev.VmName) { [string]$dev.VmName } else { 'ianitor-test' }) }

$res = switch ($Do) {
    'info'        { Get-VoInfo $Vm }
    'screen'      {
        if (-not $Out) {
            if (-not ($dev -and $dev.LogRoot)) { throw '-Do screen needs -Out <file.png> (or Dev.LogRoot in dev\ianitor-dev-settings.json)' }
            $Out = Join-Path ([string]$dev.LogRoot) ('screens\vm-' + (Get-Date -Format 'yyyyMMdd-HHmmss-fff') + '.png')
        }
        Save-VoScreen $Vm $Out
    }
    'type'        { if (-not $Text) { throw '-Do type needs -Text' }; Send-VoText $Vm $Text }
    'key'         { if (-not $Key) { throw '-Do key needs -Key <virtual-key code>' }; Send-VoKey $Vm $Key }
    'keys'        { if (-not $Keys) { throw '-Do keys needs -Keys <vk>,<vk>' }; Send-VoKeys $Vm $Keys }
    'move'        { if ($X -lt 0 -or $Y -lt 0) { throw '-Do move needs -X and -Y' }; Move-VoMouse $Vm $X $Y }
    'click'       { Invoke-VoClick $Vm $X $Y $Button 1 }
    'rightclick'  { Invoke-VoClick $Vm $X $Y 2 1 }
    'doubleclick' { Invoke-VoClick $Vm $X $Y $Button 2 }
    'drag'        { if ($X -lt 0 -or $Y -lt 0 -or $ToX -lt 0 -or $ToY -lt 0) { throw '-Do drag needs -X -Y -ToX -ToY' }; Invoke-VoDrag $Vm $X $Y $ToX $ToY $Button }
    'scroll'      { if (-not $Delta) { throw '-Do scroll needs -Delta' }; Invoke-VoScroll $Vm $Delta $X $Y }
}
ConvertTo-Json -Compress -Depth 4 $res
