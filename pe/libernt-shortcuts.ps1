# libernt-shortcuts.ps1 - makes the shortcuts the Roda menus point to, on the live LiberNT system. LiberNT's shell cannot read
# a shortcut made on a PC that has no X: drive (it asks which program opens "X:\,"), but it starts one made here.
# -List is the file the CD overlay wrote, one shortcut per line: path|target|arguments|folder|icon|window style|description.
# ASCII only.
param([Parameter(Mandatory)][string]$List)
$sh = New-Object -ComObject WScript.Shell
foreach ($line in [IO.File]::ReadAllLines($List)) {
    $f = $line.Split('|')
    New-Item -ItemType Directory -Force -Path (Split-Path $f[0]) | Out-Null
    $l = $sh.CreateShortcut($f[0])
    $l.TargetPath = $f[1]; $l.Arguments = $f[2]; $l.WorkingDirectory = $f[3]; $l.IconLocation = $f[4]
    $l.WindowStyle = [int]$f[5]; $l.Description = $f[6]
    $l.Save()
}
