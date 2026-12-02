# IanitorTheme.ps1 - the Ianitor palette as .NET colours, for WinForms/GDI+ own-tools.
# COPY of theming\palette\IanitorTheme.ps1 in this repo (single source of truth =
# theming\palette\ianitor-palette.json). Ships in the PE at X:\Windows\Web\Ianitor\IanitorTheme.ps1;
# every own-tool dot-sources it so the whole toolkit reads as one system.

Add-Type -AssemblyName System.Drawing -ErrorAction SilentlyContinue

function New-IanitorColor([int]$r, [int]$g, [int]$b) {
    [System.Drawing.Color]::FromArgb(255, $r, $g, $b)
}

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
