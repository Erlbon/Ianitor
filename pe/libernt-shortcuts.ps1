# libernt-shortcuts.ps1 - makes the shortcuts the Roda menus point to, on the live LiberNT system. LiberNT's shell cannot read
# a shortcut made on a PC that has no X: drive (it asks which program opens "X:\,"), but it starts one made here.
# -List is the file the CD overlay wrote, one shortcut per line: path|target|arguments|folder|icon|window style|description.
# -Menu and -Programs: Roda hides LiberNT's Start button, so the programs in LiberNT's Start menu folder (-Programs) and its
# Control Panel become a LiberNT column in Roda's Programs menu (-Menu is Roda's AppConfig.xml).
# -DesktopIcons: also This PC, Network and the browser on this user's desktop. ASCII only.
param([Parameter(Mandatory)][string]$List, [string]$Menu, [string]$Programs, [switch]$DesktopIcons)
$sh = New-Object -ComObject WScript.Shell
foreach ($line in [IO.File]::ReadAllLines($List)) {
    $f = $line.Split('|')
    New-Item -ItemType Directory -Force -Path (Split-Path $f[0]) | Out-Null
    $l = $sh.CreateShortcut($f[0])
    $l.TargetPath = $f[1]; $l.Arguments = $f[2]; $l.WorkingDirectory = $f[3]; $l.IconLocation = $f[4]
    $l.WindowStyle = [int]$f[5]; $l.Description = $f[6]
    $l.Save()
}
if ($DesktopIcons) {
    # Roda's desktop shows files and the Recycle Bin. Explorer's own icons for these are off, so that there are not two of
    # each when it takes over.
    $desk = [Environment]::GetFolderPath('Desktop')
    New-Item -ItemType Directory -Force -Path $desk | Out-Null
    $shell32 = Join-Path $env:SystemRoot 'System32\shell32.dll'
    foreach ($i in @(
            @('This PC', '{20D04FE0-3AEA-1069-A2D8-08002B30309D}', "$shell32,15"),
            @('Network', '{208D2C60-3AEA-1069-A2D7-08002B30309D}', "$shell32,17"),
            @('Simple Web Browser', '{871C5380-42A0-1069-A2EA-08002B30309D}', "$shell32,-512"))) {
        $l = $sh.CreateShortcut((Join-Path $desk ($i[0] + '.lnk')))
        $l.TargetPath = Join-Path $env:SystemRoot 'explorer.exe'; $l.Arguments = '::' + $i[1]
        if ($i[0] -eq 'Simple Web Browser') { $l.TargetPath = Join-Path $env:ProgramFiles 'Internet Explorer\iexplore.exe'; $l.Arguments = '' }
        $l.IconLocation = $i[2]
        $l.Save()
        foreach ($k in 'NewStartPanel', 'ClassicStartMenu') {
            $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\' + $k
            if (-not (Test-Path $key)) { New-Item -Path $key -Force | Out-Null }
            Set-ItemProperty -Path $key -Name $i[1] -Value 1 -Type DWord
        }
    }
}
if (-not $Menu) { return }
$xml = New-Object System.Xml.XmlDocument
$xml.Load($Menu)
$known = @($xml.SelectNodes('//Application/Name') | ForEach-Object { $_.InnerText })
$groups = [ordered]@{ 'LiberNT: Programs' = @(, @('Control Panel', (Join-Path $env:SystemRoot 'System32\control.exe'))) }
foreach ($f in @(Get-ChildItem -LiteralPath $Programs -Recurse -Filter '*.lnk' | Sort-Object DirectoryName, Name)) {
    if ($known -contains $f.BaseName) { continue }
    $c = 'LiberNT: ' + $(if ($f.DirectoryName -eq $Programs) { 'Programs' } else { $f.Directory.Name })
    $l = $sh.CreateShortcut($f.FullName)   # Roda shows a blank page for a LiberNT shortcut, and the icon for a program
    $groups[$c] = @($groups[$c] | Where-Object { $_ }) + , @($f.BaseName, $(if ($l.TargetPath -and -not $l.Arguments) { $l.TargetPath } else { $f.FullName }))
}
foreach ($c in $groups.Keys) {
    $cat = $xml.DocumentElement.InsertBefore($xml.CreateElement('Category'), $xml.SelectSingleNode('/CategoryList/Category[@Type="2"]'))
    $cat.SetAttribute('Name', $c); $cat.SetAttribute('ShowInMenu', 'True'); $cat.SetAttribute('Type', '0')
    foreach ($a in $groups[$c]) {
        $app = $cat.AppendChild($xml.CreateElement('Application'))
        foreach ($n in 'AskAlwaysAdmin', 'AlwaysAdmin', 'AllowRunAsAdmin') { $app.SetAttribute($n, 'False') }
        $app.AppendChild($xml.CreateElement('Name')).InnerText = $a[0]
        $app.AppendChild($xml.CreateElement('Path')).InnerText = $a[1]
        [void]$app.AppendChild($xml.CreateElement('Target'))
    }
}
$xml.Save($Menu)
