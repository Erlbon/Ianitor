# ianitor-dllprobe.ps1 - Ianitor test PE, menu choice 5 (28 Nov 2026): why does Dossier's Qt window plugin not load?
# 1. loads every DLL in qwindows.dll's static chain, deepest first (list: ianitor-dllprobe.txt, made on the build PC),
#    with Dossier's Qt folders as DLL directories, and logs each one that fails with its Windows error
# 2. runs Dossier once with Qt's plugin logging into the same log
# Log: <stick>\ianitor-test\dllprobe.txt (also shown at the end).
$ErrorActionPreference = 'Continue'
$stick = $null
# 300: the panel's rule (Find-Stick in ianitor-menu.ps1): \ianitorpe\stick.id or \w11ppi\stick.id; never X: or a
# network drive; C: last
$drives = @(); try { $drives = @([System.IO.DriveInfo]::GetDrives()) } catch { }
foreach ($d in (@($drives | Where-Object { $_.Name -notlike 'C*' }) + @($drives | Where-Object { $_.Name -like 'C*' }))) {
    try {
        $l = $d.Name.Substring(0, 1).ToUpper()
        if ($l -eq 'X' -or $d.DriveType -eq [System.IO.DriveType]::Network -or -not $d.IsReady) { continue }
        if ([System.IO.File]::Exists($d.Name + 'ianitorpe\stick.id') -or [System.IO.File]::Exists($d.Name + 'w11ppi\stick.id')) { $stick = $l + ':'; break }
    } catch { }
}
$logDir = if ($stick) { "$stick\ianitor-test" } else { $env:SystemDrive + '\' }
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$log = Join-Path $logDir 'dllprobe.txt'
function Write-Probe([string]$t) { Add-Content -Path $log -Value $t; Write-Host $t }

Add-Type -Namespace Ianitor -Name Native -MemberDefinition @'
[DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
public static extern IntPtr LoadLibraryExW(string path, IntPtr file, uint flags);
[DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
public static extern IntPtr AddDllDirectory(string path);
[DllImport("kernel32.dll", SetLastError = true)]
public static extern bool SetDefaultDllDirectories(uint flags);
'@

Write-Probe ("==== " + (Get-Date -Format s) + "  " + [Environment]::OSVersion.VersionString)
$qt = 'X:\Program Files\Dossier\_internal'
# the same directories Dossier's loader sees: System32 + its own folders
[void][Ianitor.Native]::SetDefaultDllDirectories(0x1000)   # LOAD_LIBRARY_SEARCH_DEFAULT_DIRS
foreach ($d in @($qt, "$qt\PyQt6\Qt6\bin", "$qt\PyQt6\Qt6\plugins\platforms")) { [void][Ianitor.Native]::AddDllDirectory($d) }

$bad = 0
foreach ($p in @(Get-Content 'X:\Windows\System32\ianitor-dllprobe.txt')) {
    if (-not $p) { continue }
    $full = $p -replace '/', '\'
    if (-not (Test-Path -LiteralPath $full)) { Write-Probe "NO FILE   $full"; $bad++; continue }
    $h = [Ianitor.Native]::LoadLibraryExW($full, [IntPtr]::Zero, 0x1100)   # DEFAULT_DIRS | DLL_LOAD_DIR
    if ($h -eq [IntPtr]::Zero) {
        $e = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        Write-Probe ("FAILS     {0}   error {1}: {2}" -f $full, $e, (New-Object ComponentModel.Win32Exception $e).Message)
        $bad++
    }
}
Write-Probe "probe: $bad of the listed DLLs failed (the FIRST failure in the list is the deepest, i.e. the cause)"

Write-Probe '---- Dossier with Qt plugin logging'
$env:QT_DEBUG_PLUGINS = '1'
$env:QT_FORCE_STDERR_LOGGING = '1'
$err = Join-Path $logDir 'dossier-qt.txt'
Start-Process -FilePath 'X:\Program Files\Dossier\dossier.exe' -RedirectStandardError $err -Wait -WindowStyle Normal
Get-Content $err -Tail 12 | ForEach-Object { Write-Probe $_ }
Write-Probe "full Qt log: $err"
Read-Host 'Press Enter to return to the menu'
