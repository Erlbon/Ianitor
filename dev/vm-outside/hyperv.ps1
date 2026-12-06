<#
  hyperv.ps1 - the Hyper-V outside adapter (1836A, 1843C, 6 Dec 2026). Part of Ianitor. Licence: MIT (see LICENSE).

  Dot-sourced by dev\Invoke-IanitorVmOutside.ps1. Drives a running VM from the host with nothing inside the guest:
  the screen picture, the keyboard and the mouse, through Hyper-V's WMI classes (root\virtualization\v2). Every other VM
  program gets its own file beside this one with the same functions (VirtualBox next, 1843C):
    Get-VoInfo, Save-VoScreen, Send-VoText, Send-VoKey, Send-VoKeys, Move-VoMouse, Invoke-VoClick, Invoke-VoDrag,
    Invoke-VoScroll, Set-VoCom1Pipe
  Mouse positions are screen pixels of the VM (Msvm_SyntheticMouse.SetAbsolutePosition). Buttons: 1 left, 2 right,
  3 middle. Needs Hyper-V Administrators (or an elevated shell). ASCII only.
#>
$VoNs = 'root\virtualization\v2'

function Get-VoSystem([string]$Vm) {
    $cs = Get-CimInstance -Namespace $VoNs -ClassName Msvm_ComputerSystem -Filter ("ElementName='" + ($Vm -replace "'", "''") + "'")
    if (-not $cs) { throw ('no Hyper-V VM called ' + $Vm) }
    return @($cs)[0]
}
function Get-VoHead($cs) {
    $h = @(Get-CimInstance -Namespace $VoNs -ClassName Msvm_VideoHead | Where-Object { $_.SystemName -eq $cs.Name })[0]
    if (-not $h) { throw 'the VM has no video head (is it running?)' }
    return $h
}
function Assert-VoResult($r, [string]$What) {
    $rv = [int]$r.ReturnValue
    if ($rv -ne 0) { throw ($What + ' returned ' + $rv) }
}
function Get-VoMouse($cs) {
    $m = Get-CimAssociatedInstance -InputObject $cs -ResultClassName Msvm_SyntheticMouse
    if (-not $m) { throw 'the VM has no synthetic mouse (is it running?)' }
    return @($m)[0]
}
function Get-VoKeyboard($cs) {
    $k = Get-CimAssociatedInstance -InputObject $cs -ResultClassName Msvm_Keyboard
    if (-not $k) { throw 'the VM has no keyboard (is it running?)' }
    return @($k)[0]
}

function Get-VoInfo([string]$Vm) {
    $cs = Get-VoSystem $Vm
    $o = [ordered]@{ program = 'hyperv'; vm = $Vm; state = [int]$cs.EnabledState; running = ([int]$cs.EnabledState -eq 2) }
    if ($o.running) {
        $h = Get-VoHead $cs
        $o.width = [int]$h.CurrentHorizontalResolution; $o.height = [int]$h.CurrentVerticalResolution; $o.bits = [int]$h.CurrentBitsPerPixel
    }
    try { $o.com1 = [string](Get-VMComPort -VMName $Vm -Number 1 -ErrorAction Stop).Path } catch { }
    return $o
}

function Save-VoScreen([string]$Vm, [string]$File) {
    # the VM's screen at its real size: GetVirtualSystemThumbnailImage gives 16-bit RGB565 rows (about 0.1 s at 1024x768)
    $cs = Get-VoSystem $Vm
    $h = Get-VoHead $cs
    $w = [int]$h.CurrentHorizontalResolution; $hh = [int]$h.CurrentVerticalResolution
    $sd = Get-CimAssociatedInstance -InputObject $cs -ResultClassName Msvm_VirtualSystemSettingData |
          Where-Object { $_.VirtualSystemType -eq 'Microsoft:Hyper-V:System:Realized' }
    $svc = Get-CimInstance -Namespace $VoNs -ClassName Msvm_VirtualSystemManagementService
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $r = Invoke-CimMethod -InputObject $svc -MethodName GetVirtualSystemThumbnailImage -Arguments @{ TargetSystem = $sd; WidthPixels = [uint16]$w; HeightPixels = [uint16]$hh }
    $callMs = $sw.ElapsedMilliseconds
    Assert-VoResult $r 'GetVirtualSystemThumbnailImage'
    Add-Type -AssemblyName System.Drawing
    $bytes = [byte[]]$r.ImageData
    if ($bytes.Length -lt ($w * $hh * 2)) { throw ('the picture is smaller than the screen (' + $bytes.Length + ' bytes for ' + $w + 'x' + $hh + ')') }
    $bmp = New-Object System.Drawing.Bitmap $w, $hh, ([System.Drawing.Imaging.PixelFormat]::Format16bppRgb565)
    try {
        $bd = $bmp.LockBits((New-Object System.Drawing.Rectangle 0, 0, $w, $hh), 'WriteOnly', $bmp.PixelFormat)
        for ($row = 0; $row -lt $hh; $row++) { [Runtime.InteropServices.Marshal]::Copy($bytes, $row * $w * 2, [IntPtr]($bd.Scan0.ToInt64() + $row * $bd.Stride), $w * 2) }
        $bmp.UnlockBits($bd)
        $full = [IO.Path]::GetFullPath($File)
        $dir = Split-Path -Parent $full
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        $bmp.Save($full, [System.Drawing.Imaging.ImageFormat]::Png)
    } finally { $bmp.Dispose() }
    return [ordered]@{ file = $full; width = $w; height = $hh; callMs = $callMs; totalMs = $sw.ElapsedMilliseconds }
}

function Send-VoText([string]$Vm, [string]$Text) {
    # TypeText returns at once; the keys arrive at about 10 characters a second (probe, 6 Dec). ASCII only.
    if ($Text -match '[^\x20-\x7E]') { throw 'TypeText takes printable ASCII only (use Send-VoKey for Enter, Tab and the like)' }
    $r = Invoke-CimMethod -InputObject (Get-VoKeyboard (Get-VoSystem $Vm)) -MethodName TypeText -Arguments @{ AsciiText = $Text }
    Assert-VoResult $r 'TypeText'
    return [ordered]@{ typed = $Text.Length; note = 'the keys arrive at about 10 a second' }
}

function Send-VoKey([string]$Vm, [int]$Key) {
    # a Windows virtual-key code: 13 Enter, 27 Esc, 9 Tab, 8 Backspace, 91 Windows, 37-40 arrows, 112-123 F1-F12
    $r = Invoke-CimMethod -InputObject (Get-VoKeyboard (Get-VoSystem $Vm)) -MethodName TypeKey -Arguments @{ KeyCode = [uint32]$Key }
    Assert-VoResult $r 'TypeKey'
    return [ordered]@{ key = $Key }
}

function Send-VoKeys([string]$Vm, [int[]]$Keys) {
    # a key combination: press each in order, release them in reverse (17,67 = Ctrl+C; 18,115 = Alt+F4; 17,16,27 = Ctrl+Shift+Esc)
    $kb = Get-VoKeyboard (Get-VoSystem $Vm)
    $down = New-Object System.Collections.Generic.List[int]
    try {
        foreach ($k in $Keys) {
            $r = Invoke-CimMethod -InputObject $kb -MethodName PressKey -Arguments @{ KeyCode = [uint32]$k }
            Assert-VoResult $r ('PressKey ' + $k)
            $down.Add($k)
        }
    } finally {
        for ($i = $down.Count - 1; $i -ge 0; $i--) { [void](Invoke-CimMethod -InputObject $kb -MethodName ReleaseKey -Arguments @{ KeyCode = [uint32]$down[$i] }) }
    }
    return [ordered]@{ keys = $Keys }
}

function Move-VoMouse([string]$Vm, [int]$X, [int]$Y, $Mouse = $null) {
    $m = $(if ($Mouse) { $Mouse } else { Get-VoMouse (Get-VoSystem $Vm) })
    $r = Invoke-CimMethod -InputObject $m -MethodName SetAbsolutePosition -Arguments @{ HorizontalPosition = [int]$X; VerticalPosition = [int]$Y }
    Assert-VoResult $r 'SetAbsolutePosition'
    return [ordered]@{ x = $X; y = $Y }
}

function Invoke-VoClick([string]$Vm, [int]$X = -1, [int]$Y = -1, [int]$Button = 1, [int]$Count = 1) {
    # move (when X and Y are given), then click Count times (2 = a double click)
    $m = Get-VoMouse (Get-VoSystem $Vm)
    if ($X -ge 0 -and $Y -ge 0) { [void](Move-VoMouse $Vm $X $Y $m) }
    for ($i = 0; $i -lt $Count; $i++) {
        $r = Invoke-CimMethod -InputObject $m -MethodName ClickButton -Arguments @{ ButtonIndex = [uint32]$Button }
        Assert-VoResult $r 'ClickButton'
    }
    return [ordered]@{ x = $X; y = $Y; button = $Button; count = $Count }
}

function Invoke-VoDrag([string]$Vm, [int]$X, [int]$Y, [int]$ToX, [int]$ToY, [int]$Button = 1, [int]$Steps = 10) {
    # press at (X,Y), move in Steps to (ToX,ToY), release: SetButtonState holds the button down
    $m = Get-VoMouse (Get-VoSystem $Vm)
    [void](Move-VoMouse $Vm $X $Y $m)
    $r = Invoke-CimMethod -InputObject $m -MethodName SetButtonState -Arguments @{ ButtonIndex = [uint32]$Button; IsDown = $true }
    Assert-VoResult $r 'SetButtonState (down)'
    try {
        $Steps = [Math]::Max(1, $Steps)
        for ($i = 1; $i -le $Steps; $i++) {
            Start-Sleep -Milliseconds 30
            [void](Move-VoMouse $Vm ([int]($X + ($ToX - $X) * $i / $Steps)) ([int]($Y + ($ToY - $Y) * $i / $Steps)) $m)
        }
        Start-Sleep -Milliseconds 50
    } finally {
        $r = Invoke-CimMethod -InputObject $m -MethodName SetButtonState -Arguments @{ ButtonIndex = [uint32]$Button; IsDown = $false }
    }
    Assert-VoResult $r 'SetButtonState (up)'
    return [ordered]@{ from = @($X, $Y); to = @($ToX, $ToY); button = $Button }
}

function Invoke-VoScroll([string]$Vm, [int]$Delta, [int]$X = -1, [int]$Y = -1) {
    # the wheel: a positive Delta scrolls up (away from the user), negative down; 120 = one notch on a real wheel
    $m = Get-VoMouse (Get-VoSystem $Vm)
    if ($X -ge 0 -and $Y -ge 0) { [void](Move-VoMouse $Vm $X $Y $m) }
    $r = Invoke-CimMethod -InputObject $m -MethodName SetScrollPosition -Arguments @{ ScrollPositionDelta = [int]$Delta }
    Assert-VoResult $r 'SetScrollPosition'
    return [ordered]@{ delta = $Delta }
}

function Set-VoCom1Pipe([string]$Vm, [string]$Pipe) {
    # 1837B: COM1 on a host pipe (\\.\pipe\<Pipe>); the VM program is the pipe server. Hyper-V takes it only while the VM is off.
    Set-VMComPort -VMName $Vm -Number 1 -Path ('\\.\pipe\' + $Pipe)
    return [ordered]@{ vm = $Vm; com1 = ('\\.\pipe\' + $Pipe) }
}
