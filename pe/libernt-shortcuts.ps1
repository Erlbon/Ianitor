# libernt-shortcuts.ps1 - makes the shortcuts the Roda menus point to, on the live LiberNT system. LiberNT's shell cannot read
# a shortcut made on a PC that has no X: drive (it asks which program opens "X:\,"), but it starts one made here.
# -List is the file the CD overlay wrote, one shortcut per line: path|target|arguments|folder|icon|window style|description.
# -Menu and -Programs: Roda hides LiberNT's Start button, so the programs in LiberNT's Start menu folder (-Programs) and its
# Control Panel become a LiberNT column in Roda's Programs menu (-Menu is Roda's AppConfig.xml). ASCII only.
param([Parameter(Mandatory)][string]$List, [string]$Menu, [string]$Programs)
$sh = New-Object -ComObject WScript.Shell
foreach ($line in [IO.File]::ReadAllLines($List)) {
    $f = $line.Split('|')
    New-Item -ItemType Directory -Force -Path (Split-Path $f[0]) | Out-Null
    $l = $sh.CreateShortcut($f[0])
    $l.TargetPath = $f[1]; $l.Arguments = $f[2]; $l.WorkingDirectory = $f[3]; $l.IconLocation = $f[4]
    $l.WindowStyle = [int]$f[5]; $l.Description = $f[6]
    $l.Save()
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
