# IanitorTheme.ps1 - the Ianitor palette as .NET colours, for WinForms/GDI+ own-tools
# (ianitor-menu.ps1 and the future own-tools: key-finder, minidump reader, health panel,
# disk GUI). Dot-source it so every own-tool draws from one palette.
#   . X:\Windows\Web\Ianitor\IanitorTheme.ps1 ; $f = New-Object Windows.Forms.Form
#   $f.BackColor = $IanitorTheme.Slate ; $f.ForeColor = $IanitorTheme.Text ; $f.Font = $IanitorTheme.UiFont
# Single source of truth = palette\ianitor-palette.json; keep the two in step.

Add-Type -AssemblyName System.Drawing -ErrorAction SilentlyContinue

function New-IanitorColor([int]$r, [int]$g, [int]$b) {
    [System.Drawing.Color]::FromArgb(255, $r, $g, $b)
}

$IanitorTheme = [ordered]@{
    # surfaces
    Slate     = New-IanitorColor 0x17 0x1C 0x27   # window background
    SlateDark = New-IanitorColor 0x12 0x17 0x22   # panels / gutters / title bars
    SlateRise = New-IanitorColor 0x1E 0x25 0x35   # cards / inputs / current row
    SlateSel  = New-IanitorColor 0x2A 0x33 0x44   # selection / hover
    Line      = New-IanitorColor 0x31 0x3B 0x4F   # borders / separators
    LineSoft  = New-IanitorColor 0x4A 0x56 0x6E
    # accents
    Amber     = New-IanitorColor 0xE8 0xA3 0x3D   # caret / headings / active / focus
    AmberDim  = New-IanitorColor 0xB8 0x81 0x2F   # pressed
    Gold      = New-IanitorColor 0xF6 0xC7 0x6A   # secondary accent / links
    # text
    WhiteWarm = New-IanitorColor 0xFF 0xF6 0xE2   # headings / brightest
    Text      = New-IanitorColor 0xE6 0xE9 0xEF   # default
    TextDim   = New-IanitorColor 0x8A 0x93 0xA3   # muted / line numbers
    TextFaint = New-IanitorColor 0x5A 0x66 0x78
    # status
    Good      = New-IanitorColor 0x7F 0xB9 0x8A
    Info      = New-IanitorColor 0x6A 0xB0 0xC4
    Warn      = New-IanitorColor 0xE8 0xA3 0x3D
    Bad       = New-IanitorColor 0xD9 0x77 0x6B
    # fonts
    UiFont     = (New-Object System.Drawing.Font('Calibri', 11))
    UiFontBold = (New-Object System.Drawing.Font('Calibri', 11, [System.Drawing.FontStyle]::Bold))
    HeadFont   = (New-Object System.Drawing.Font('Calibri', 14, [System.Drawing.FontStyle]::Bold))
    MonoFont   = (New-Object System.Drawing.Font('Consolas', 10))
}
