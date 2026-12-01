# IanitorQuarantine.ps1 - the shared, reversible quarantine for Ianitor own tools (Virus scan now; Startup doctor's
# "Remove the hard way" later). Decision 78A (Erlend, 1 Dec 2026): the quarantine lives on the TARGET's own disk,
# <root>\IanitorQuarantine\<yyyyMMdd-HHmmss>\, so a move is a rename on the same volume (instant, works on a full disk)
# and the malware never travels on the stick. Nothing is ever deleted here except by Remove-IqItem.
#
# Per item two files in the batch folder:
#   <n>-<name>.quarantined   the file itself, renamed so a double-click cannot start it
#   <n>-<name>.json          OriginalPath, Sha256, Size, Threat, Tool, When, Sddl (its permissions), IsFolder
# A FOLDER (e.g. a browser extension <profile>\Extensions\<id>) moves whole the same way: <n>-<name>.quarantined is
# then a folder, Size = total bytes, Sha256 = '' (1 Dec, Startup doctor's request). Records are read only from the
# batch folders' top level; other tools' own files in IanitorQuarantine (e.g. StartupDoctor\*.sdundo) are left alone.
# Dot-source:  . "$PSScriptRoot\IanitorQuarantine.ps1"      ASCII only.

$IqFolderName = 'IanitorQuarantine'

function Get-IqRoot([string]$TargetRoot) {
    return (Join-Path $TargetRoot $IqFolderName)
}

function Get-IqSafeName([string]$Name) {
    $s = ($Name -replace '[\\/:*?"<>|]', '_')
    if ($s.Length -gt 80) { $s = $s.Substring(0, 80) }
    return $s
}

function New-IqBatch([string]$TargetRoot) {
    # one batch folder per click, so one Undo list per action
    $dir = Join-Path (Get-IqRoot $TargetRoot) (Get-Date -Format 'yyyyMMdd-HHmmss')
    $i = 1
    while (Test-Path -LiteralPath $dir) { $dir = Join-Path (Get-IqRoot $TargetRoot) ((Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + $i); $i++ }
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $readme = Join-Path (Get-IqRoot $TargetRoot) 'README.txt'
    if (-not (Test-Path -LiteralPath $readme)) {
        @('Files moved here by Ianitor (rescue stick) so they cannot run.',
          'Each .quarantined file has a .json beside it with its original path, checksum and the reason.',
          'Put them back with the Ianitor tool that moved them (Undo), or delete this folder when you are sure.') |
            Out-File -LiteralPath $readme -Encoding ascii
    }
    return $dir
}

function Move-IqToQuarantine {
    # moves one file into $Batch; returns @{ Ok; Item; Error }
    param([string]$Path, [string]$Batch, [string]$Threat, [string]$Tool = 'Virus scan')
    $r = @{ Ok = $false; Item = $null; Error = '' }
    try {
        $fi = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        $isDir = [bool]$fi.PSIsContainer   # a folder (a browser extension, Startup doctor 1 Dec) moves whole
        $n = @(Get-ChildItem -LiteralPath $Batch -Filter '*.json' -File -ErrorAction SilentlyContinue).Count + 1
        $base = ('{0:D3}-{1}' -f $n, (Get-IqSafeName $fi.Name))
        $dest = Join-Path $Batch ($base + '.quarantined')
        $sddl = ''
        try { $sddl = (Get-Acl -LiteralPath $Path -ErrorAction Stop).Sddl } catch { }
        $hash = ''; $size = [long]0
        if ($isDir) {
            try { $size = [long](@(Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue) | Measure-Object Length -Sum).Sum } catch { }
        } else {
            $size = [long]$fi.Length
            try { $hash = (Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash } catch { }
        }
        $attrs = [string]$fi.Attributes
        if (-not $isDir -and ($fi.Attributes -band ([IO.FileAttributes]::ReadOnly -bor [IO.FileAttributes]::System -bor [IO.FileAttributes]::Hidden))) {
            $fi.Attributes = [IO.FileAttributes]::Normal
        }
        Move-Item -LiteralPath $Path -Destination $dest -Force -ErrorAction Stop
        $item = [ordered]@{
            OriginalPath = $fi.FullName.TrimEnd('\'); Size = $size; Sha256 = $hash; Threat = $Threat; Tool = $Tool
            When = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); Attributes = $attrs; Sddl = $sddl
            File = [IO.Path]::GetFileName($dest); IsFolder = $isDir
        }
        ($item | ConvertTo-Json) | Out-File -LiteralPath (Join-Path $Batch ($base + '.json')) -Encoding utf8
        $r.Ok = $true; $r.Item = $item
    } catch { $r.Error = $_.Exception.Message }
    return $r
}

function Get-IqItems([string]$TargetRoot) {
    # every quarantined item on this target, newest first; each with .Json and .Stored (full paths)
    $out = @()
    $root = Get-IqRoot $TargetRoot
    if (-not (Test-Path -LiteralPath $root)) { return $out }
    # only the .json files directly in each batch folder: a quarantined FOLDER (an extension) has its own
    # manifest.json files inside, which must never be read as quarantine records
    $records = @()
    foreach ($b in @(Get-ChildItem -LiteralPath $root -Directory -Force -ErrorAction SilentlyContinue)) {
        $records += @(Get-ChildItem -LiteralPath $b.FullName -Filter '*.json' -File -Force -ErrorAction SilentlyContinue)
    }
    foreach ($j in $records) {
        try {
            $raw = [IO.File]::ReadAllText($j.FullName)
            $o = $raw | ConvertFrom-Json
            if (-not $o.OriginalPath -or -not $o.File) { continue }
            $stored = Join-Path $j.DirectoryName ([string]$o.File)
            $out += [pscustomobject]@{
                OriginalPath = [string]$o.OriginalPath; Size = [long]$o.Size; Sha256 = [string]$o.Sha256
                Threat = [string]$o.Threat; Tool = [string]$o.Tool; When = [string]$o.When; Sddl = [string]$o.Sddl
                Attributes = [string]$o.Attributes; Json = $j.FullName; Stored = $stored; Present = (Test-Path -LiteralPath $stored)
                IsFolder = [bool]$o.IsFolder
            }
        } catch { }
    }
    return @($out | Sort-Object When -Descending)   # callers wrap it: @(Get-IqItems $root)
}

function Restore-IqItem($Item) {
    # Undo: put the file back where it was, with its permissions and attributes. Never overwrites a file that has
    # appeared at the original path since. Returns @{ Ok; Error }
    $r = @{ Ok = $false; Error = '' }
    try {
        if (-not (Test-Path -LiteralPath $Item.Stored)) { $r.Error = 'the quarantined file is missing'; return $r }
        if (Test-Path -LiteralPath $Item.OriginalPath) { $r.Error = 'a file already exists at the original place'; return $r }
        $dir = Split-Path -Parent $Item.OriginalPath
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        Move-Item -LiteralPath $Item.Stored -Destination $Item.OriginalPath -ErrorAction Stop
        if ($Item.Sddl) {
            try { $acl = Get-Acl -LiteralPath $Item.OriginalPath; $acl.SetSecurityDescriptorSddlForm($Item.Sddl); Set-Acl -LiteralPath $Item.OriginalPath -AclObject $acl } catch { }
        }
        if ($Item.Attributes -and -not $Item.IsFolder) {
            try { (Get-Item -LiteralPath $Item.OriginalPath -Force).Attributes = [IO.FileAttributes]$Item.Attributes } catch { }
        }
        Remove-Item -LiteralPath $Item.Json -Force -ErrorAction SilentlyContinue
        Remove-IqEmptyBatch (Split-Path -Parent $Item.Json)
        $r.Ok = $true
    } catch { $r.Error = $_.Exception.Message }
    return $r
}

function Remove-IqItem($Item) {
    # delete for good (the tool asks first). Returns @{ Ok; Error }
    $r = @{ Ok = $false; Error = '' }
    try {
        if (Test-Path -LiteralPath $Item.Stored) { Remove-Item -LiteralPath $Item.Stored -Recurse -Force -ErrorAction Stop }
        Remove-Item -LiteralPath $Item.Json -Force -ErrorAction Stop
        Remove-IqEmptyBatch (Split-Path -Parent $Item.Json)
        $r.Ok = $true
    } catch { $r.Error = $_.Exception.Message }
    return $r
}

function Remove-IqEmptyBatch([string]$Batch) {
    try {
        if (-not @(Get-ChildItem -LiteralPath $Batch -Force -ErrorAction Stop).Count) { Remove-Item -LiteralPath $Batch -Force -ErrorAction Stop }
    } catch { }
}
