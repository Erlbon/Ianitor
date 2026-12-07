# IanitorTheme.ps1 - the Ianitor palette as .NET colours, for WinForms/GDI+ own-tools.
# COPY of theming\palette\IanitorTheme.ps1 in this repo (single source of truth =
# theming\palette\ianitor-palette.json). Ships in the PE at X:\Windows\Web\Ianitor\IanitorTheme.ps1;
# every own-tool dot-sources it so the whole toolkit reads as one system.
#
# Two palettes (858B/859A, Erlend 3 Dec 2026): every Ianitor window follows the theme picked in Roda Settings.
# "Ianitor Light" gives the light palette (Ianitor Light.xaml's colours, gold accent #8A6410, 852A); anything else
# gives the dark one. The pick is read once, when the tool loads this file: there is no live repaint.
# Where the pick is read (the same files Roda uses, CairoDesktop.Common\Settings.cs + RodaStick.cs):
#   1. <stick>\ianitorpe\roda\settings.json  (the PE build's copy that survives a reboot; only looked for in the PE)
#   2. %LOCALAPPDATA%\Roda\settings.json
# $env:IANITOR_THEME = 'light' or 'dark' overrides both (renders and tests).
# Each key means the same job in both palettes (Slate = window background, Text = default text, Amber = the accent
# and the primary button's fill, with Slate as the text on it), so a tool needs no light/dark code of its own.

Add-Type -AssemblyName System.Drawing -ErrorAction SilentlyContinue

$PSDefaultParameterValues['ConvertFrom-Json:DateKind'] = 'String'   # PowerShell 7 turns ISO times in JSON into DateTime; keep them as text, as 5.1 does (5.1 ignores this)
function Get-IanitorPsExe {
    # The PowerShell that runs this script: Windows PowerShell 5.1 (powershell.exe) or PowerShell 7 (pwsh.exe).
    # Every own tool starts its hidden workers and helper windows with this, so they run in the same shell as the
    # tool (PowerShell 7 port, 7 Dec 2026). Scripts that load no shared file (the PE's boot-time panel scripts,
    # Start-Builder) and the tests use the same rule inline.
    Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' })
}

function New-IanitorColor([int]$r, [int]$g, [int]$b) {
    [System.Drawing.Color]::FromArgb(255, $r, $g, $b)
}

function Get-IanitorRodaSettingsFiles {
    # The settings.json files to try, in order. The stick is found by the same rule as Find-IanitorStick and Roda's
    # RodaStick: a ready, non-network, non-CD drive holding \ianitorpe\stick.id or \w11ppi\stick.id, never X: or the
    # system drive, C: last. Only in the PE (system drive X:), where %LOCALAPPDATA% is on the RAM disk.
    $files = @()
    if ($env:SystemDrive -eq 'X:') {
        try {
            $drives = @([System.IO.DriveInfo]::GetDrives())
            $order = @($drives | Where-Object { $_.Name -notlike 'C*' }) + @($drives | Where-Object { $_.Name -like 'C*' })
            foreach ($d in $order) {
                try {
                    $l = $d.Name.Substring(0, 1).ToUpper()
                    if ($l -eq 'X') { continue }
                    if ($d.DriveType -eq [System.IO.DriveType]::Network -or $d.DriveType -eq [System.IO.DriveType]::CDRom -or
                        $d.DriveType -eq [System.IO.DriveType]::NoRootDirectory) { continue }
                    if (-not $d.IsReady) { continue }
                    if ([System.IO.File]::Exists($d.Name + 'ianitorpe\stick.id') -or [System.IO.File]::Exists($d.Name + 'w11ppi\stick.id')) {
                        $files += ($d.Name + 'ianitorpe\roda\settings.json'); break
                    }
                } catch { }
            }
        } catch { }
    }
    if ($env:LOCALAPPDATA) { $files += (Join-Path $env:LOCALAPPDATA 'Roda\settings.json') }
    $files
}

function Get-IanitorThemeName {
    # 'light' or 'dark'. Never throws: a missing or broken settings file means dark (Ianitor's own theme).
    $o = [string]$env:IANITOR_THEME
    if ($o -match '^\s*light\s*$') { return 'light' }
    if ($o -match '^\s*dark\s*$') { return 'dark' }
    foreach ($f in @(Get-IanitorRodaSettingsFiles)) {
        try {
            if (-not [System.IO.File]::Exists($f)) { continue }
            $m = [regex]::Match([System.IO.File]::ReadAllText($f), '"Theme"\s*:\s*"([^"]*)"')
            if (-not $m.Success) { continue }
            if ($m.Groups[1].Value -eq 'Ianitor Light') { return 'light' }
            return 'dark'
        } catch { }
    }
    'dark'
}

$IanitorThemeName = Get-IanitorThemeName

if ($IanitorThemeName -eq 'light') {
    # Ianitor Light (Roda's Themes\Ianitor Light.xaml, from Dossier's light tokens): white window, #F5F6FA cards,
    # #D9DDE7 lines, #1D2330 text, #636B7D dim, #ECDFBD selection, gold #8A6410, danger #B3382C.
    $IanitorTheme = [ordered]@{
        Slate     = New-IanitorColor 0xFF 0xFF 0xFF   # window background
        SlateDark = New-IanitorColor 0xEE 0xF0 0xF5   # panels / gutters / bars
        SlateRise = New-IanitorColor 0xF5 0xF6 0xFA   # cards / inputs / current row
        SlateSel  = New-IanitorColor 0xEC 0xDF 0xBD   # selection / hover
        Line      = New-IanitorColor 0xD9 0xDD 0xE7
        LineSoft  = New-IanitorColor 0xB9 0xBF 0xCC
        Amber     = New-IanitorColor 0x8A 0x64 0x10   # the accent (852A)
        AmberDim  = New-IanitorColor 0x6F 0x50 0x0C   # pressed
        Gold      = New-IanitorColor 0x7A 0x58 0x0E   # secondary accent: codes, keys, sizes (text on white)
        WhiteWarm = New-IanitorColor 0x12 0x16 0x1F   # headings: the strongest text
        Text      = New-IanitorColor 0x1D 0x23 0x30
        TextDim   = New-IanitorColor 0x63 0x6B 0x7D
        TextFaint = New-IanitorColor 0x9A 0xA1 0xB0   # greyed = Ianitor Light's DisabledColor
        TextOff   = New-IanitorColor 0x9A 0xA1 0xB0
        Good      = New-IanitorColor 0x2E 0x7D 0x46
        Info      = New-IanitorColor 0x1F 0x6E 0x86
        Warn      = New-IanitorColor 0x8A 0x64 0x10
        Bad       = New-IanitorColor 0xB3 0x38 0x2C
        UiFont     = (New-Object System.Drawing.Font('Calibri', 11))
        UiFontBold = (New-Object System.Drawing.Font('Calibri', 11, [System.Drawing.FontStyle]::Bold))
        HeadFont   = (New-Object System.Drawing.Font('Calibri', 16, [System.Drawing.FontStyle]::Bold))
        MonoFont   = (New-Object System.Drawing.Font('Consolas', 11))
    }
} else {
    $IanitorTheme = [ordered]@{
        Slate     = New-IanitorColor 0x17 0x1C 0x27
        SlateDark = New-IanitorColor 0x12 0x17 0x22
        SlateRise = New-IanitorColor 0x1E 0x25 0x35
        SlateSel  = New-IanitorColor 0x2A 0x33 0x44
        Line      = New-IanitorColor 0x31 0x3B 0x4F
        LineSoft  = New-IanitorColor 0x4A 0x56 0x6E
        Amber     = New-IanitorColor 0xE8 0xA3 0x3D
        AmberDim  = New-IanitorColor 0xB8 0x81 0x2F
        Gold      = New-IanitorColor 0xF6 0xC7 0x6A
        WhiteWarm = New-IanitorColor 0xFF 0xF6 0xE2
        Text      = New-IanitorColor 0xE6 0xE9 0xEF
        TextDim   = New-IanitorColor 0x8A 0x93 0xA3
        TextFaint = New-IanitorColor 0x5A 0x66 0x78
        TextOff   = New-IanitorColor 0xA5 0xAC 0xBA   # a greyed button's text = the PE's GrayText 165,172,186 (Erlend 2 Dec, A)
        Good      = New-IanitorColor 0x7F 0xB9 0x8A
        Info      = New-IanitorColor 0x6A 0xB0 0xC4
        Warn      = New-IanitorColor 0xE8 0xA3 0x3D
        Bad       = New-IanitorColor 0xD9 0x77 0x6B
        UiFont     = (New-Object System.Drawing.Font('Calibri', 11))
        UiFontBold = (New-Object System.Drawing.Font('Calibri', 11, [System.Drawing.FontStyle]::Bold))
        HeadFont   = (New-Object System.Drawing.Font('Calibri', 16, [System.Drawing.FontStyle]::Bold))
        MonoFont   = (New-Object System.Drawing.Font('Consolas', 11))
    }
}
