# IanitorQuarantine.ps1 - the shared, reversible quarantine for Ianitor own tools (Virus scan now; Startup doctor's
# "Remove the hard way" later). Decision 78A (Erlend, 1 Dec 2026): the quarantine lives on the TARGET's own disk,
# <root>\IanitorQuarantine\<yyyyMMdd-HHmmss>\, so a move is a rename on the same volume (instant, works on a full disk)
# and the malware never travels on the stick. Nothing is ever deleted here except by Remove-IqItem.
#
# Per item two files in the batch folder:
#   <n>-<name>.quarantined   the file itself, renamed so a double-click cannot start it
#   <n>-<name>.json          OriginalPath, RelPath (inside the Windows root), RootAtMove, Sha256, Size, Threat, Tool,
#                            When, Sddl (its permissions), IsFolder. Written BEFORE the file moves (259).
# Put back rebuilds the place from RelPath and the root the Windows has on THIS boot (260): the PE gives letters per
# boot. An older record with only a full path on another letter is refused, never put back on the wrong disk.
# A FOLDER (e.g. a browser extension <profile>\Extensions\<id>) moves whole the same way: <n>-<name>.quarantined is
# then a folder, Size = total bytes, Sha256 = '' (1 Dec, Startup doctor's request). Records are read only from the
# batch folders' top level; other tools' own files in IanitorQuarantine (e.g. StartupDoctor\*.sdundo) are left alone.
# Dot-source:  . "$PSScriptRoot\IanitorQuarantine.ps1"      ASCII only.

$PSDefaultParameterValues['ConvertFrom-Json:DateKind'] = 'String'   # PowerShell 7 turns ISO times in JSON into DateTime; keep them as text, as 5.1 does (5.1 ignores this)
$IqFolderName = 'IanitorQuarantine'

function Get-IqRoot([string]$TargetRoot) {
    return (Join-Path $TargetRoot $IqFolderName)
}

function Get-IqSafeName([string]$Name) {
    $s = ($Name -replace '[\\/:*?"<>|]', '_')
    if ($s.Length -gt 80) { $s = $s.Substring(0, 80) }
    return $s
}

function Get-IqVolumeId([string]$Path) {
    # 1562A: what tells a volume again after the PE gave it another letter: its volume GUID path (\\?\Volume{...}\).
    # '' when it cannot be read (no Storage module, a network path, a test folder).
    try {
        if ($Path.Length -ge 2 -and $Path[1] -eq ':') {
            $v = @(Get-Volume -DriveLetter $Path.Substring(0, 1) -ErrorAction Stop)[0]
            if ($v -and $v.UniqueId) { return [string]$v.UniqueId }
        }
    } catch { }
    return ''
}

function Find-IqVolumeLetter([string]$VolumeId) {
    # 1562A: the drive letter a volume has on THIS boot, by its volume GUID path; '' when it has none or is not here
    if (-not $VolumeId) { return '' }
    try {
        $v = @(Get-Volume -ErrorAction Stop | Where-Object { $_.UniqueId -eq $VolumeId -and $_.DriveLetter })[0]
        if ($v) { return ([string]$v.DriveLetter).ToUpper() }
    } catch { }
    return ''
}

function New-IqBatch([string]$TargetRoot) {
    # one batch folder per click, so one Undo list per action
    $dir = Join-Path (Get-IqRoot $TargetRoot) (Get-Date -Format 'yyyyMMdd-HHmmss')
    $i = 1
    while (Test-Path -LiteralPath $dir) { $dir = Join-Path (Get-IqRoot $TargetRoot) ((Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + $i); $i++ }
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $readme = Join-Path (Get-IqRoot $TargetRoot) 'README.txt'
    if (-not (Test-Path -LiteralPath $readme)) {
        @('Files moved here by Ianitor (the rescue stick) so they cannot run.',
          'Each .quarantined file has a .json file beside it with the original path, checksum and reason.',
          'To put a file back, use the same Ianitor tool that moved it (button "Put back" or "Undo").',
          'If you delete this folder you also lose the Startup doctor''s backups and Undo list.') |
            Out-File -LiteralPath $readme -Encoding ascii
    }
    return $dir
}

function Get-IqTargetRootOf([string]$Batch) {
    # <root>\IanitorQuarantine\<stamp>  ->  <root> with one trailing backslash ('C:\', or a test folder)
    $q = Split-Path -Parent ($Batch.TrimEnd('\'))
    return ((Split-Path -Parent $q).TrimEnd('\') + '\')
}

function Get-IqNextNumber([string]$Batch) {
    # 259: the next item number from the highest number already used in the batch (not from a count of records, which
    # repeats a number when a record is missing)
    $max = 0
    foreach ($f in @(Get-ChildItem -LiteralPath $Batch -Force -ErrorAction SilentlyContinue)) {
        if ($f.Name -match '^(\d{3,})-') { $v = [int]$Matches[1]; if ($v -gt $max) { $max = $v } }
    }
    return ($max + 1)
}

function Move-IqToQuarantine {
    # moves one file into $Batch; returns @{ Ok; Item; Error }
    # 259: the record is written FIRST; the file moves only when its record is on the disk. A failed move takes the
    # record away again and puts the file's attributes back. Nothing is ever overwritten (no -Force).
    # 260: the record also keeps the path relative to the Windows root (RelPath), so Put back works after the PE has
    # given that Windows another drive letter.
    param([string]$Path, [string]$Batch, [string]$Threat, [string]$Tool = 'Virus scan')
    $r = @{ Ok = $false; Item = $null; Error = '' }
    $fi = $null; $attrsCleared = $false; $jsonPath = $null; $origAttrs = $null
    try {
        $fi = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        $isDir = [bool]$fi.PSIsContainer   # a folder (a browser extension, Startup doctor 1 Dec) moves whole
        $n = Get-IqNextNumber $Batch
        $safe = Get-IqSafeName $fi.Name
        while ($true) {
            $base = ('{0:D3}-{1}' -f $n, $safe)
            $dest = Join-Path $Batch ($base + '.quarantined')
            $jsonPath = Join-Path $Batch ($base + '.json')
            if (-not (Test-Path -LiteralPath $dest) -and -not (Test-Path -LiteralPath $jsonPath)) { break }
            $n++
        }
        $full = $fi.FullName.TrimEnd('\')
        $troot = Get-IqTargetRootOf $Batch
        $rel = ''
        if ($full.StartsWith($troot, [StringComparison]::OrdinalIgnoreCase)) { $rel = $full.Substring($troot.Length) }
        $sddl = ''
        try { $sddl = (Get-Acl -LiteralPath $Path -ErrorAction Stop).Sddl } catch { }
        $hash = ''; $size = [long]0
        if ($isDir) {
            try { $size = [long](@(Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue) | Measure-Object Length -Sum).Sum } catch { }
        } else {
            $size = [long]$fi.Length
            try { $hash = (Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash } catch { }
        }
        $origAttrs = $fi.Attributes
        $attrs = [string]$origAttrs
        $item = [ordered]@{
            OriginalPath = $full; RelPath = $rel; RootAtMove = $troot; Size = $size; Sha256 = $hash; Threat = $Threat; Tool = $Tool
            When = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); Attributes = $attrs; Sddl = $sddl
            File = [IO.Path]::GetFileName($dest); IsFolder = $isDir
            # 1562A: the volumes by identity, so Put back can find them again when the letters change
            OrigVolumeId = (Get-IqVolumeId $full); RootVolumeId = (Get-IqVolumeId $troot)
        }
        # the record first: if it cannot be written (a full disk), the file stays where it is
        $json = ($item | ConvertTo-Json)
        [IO.File]::WriteAllText($jsonPath, $json, (New-Object System.Text.UTF8Encoding($false)))
        if (-not $isDir -and ($origAttrs -band ([IO.FileAttributes]::ReadOnly -bor [IO.FileAttributes]::System -bor [IO.FileAttributes]::Hidden))) {
            $fi.Attributes = [IO.FileAttributes]::Normal; $attrsCleared = $true
        }
        Move-Item -LiteralPath $Path -Destination $dest -ErrorAction Stop
        $r.Ok = $true; $r.Item = $item
    } catch {
        $r.Error = $_.Exception.Message
        # the file did not move: its attributes back, and no record for a file that is not here
        if ($attrsCleared -and $fi) { try { $fi.Refresh(); if ($fi.Exists) { $fi.Attributes = $origAttrs } } catch { } }
        if ($jsonPath -and $fi -and (Test-Path -LiteralPath $fi.FullName)) {
            try { Remove-Item -LiteralPath $jsonPath -Force -ErrorAction Stop } catch { }
        }
    }
    return $r
}

function Resolve-IqOriginal($o, [string]$TargetRoot) {
    # 260: where a record's file belongs on THIS boot. Returns @{ Path; Moved } - Moved = the record was made when this
    # Windows had another drive letter and the path cannot be rebuilt (Put back then refuses).
    # 1562A: when Moved, also SameFolderPath (the same folder on the letter the file's volume has NOW, found by the
    # volume's identity, else by the quarantine's own place), OldLetter and NewLetter, for the two Put back buttons
    $root = $TargetRoot.TrimEnd('\') + '\'
    $orig = [string]$o.OriginalPath
    $rel = [string]$o.RelPath
    if ($rel) { return @{ Path = (Join-Path $root $rel); Moved = $false; SameFolderPath = ''; OldLetter = ''; NewLetter = '' } }
    $then = [string]$o.RootAtMove
    if ($then) {
        # a new record for a file outside the Windows (Scan a folder on another disk): kept as it was, unless this
        # Windows' own letter changed since, when the other disk's letter may have changed too
        $moved = (-not $then.Substring(0, 1).Equals($root.Substring(0, 1), [StringComparison]::OrdinalIgnoreCase))
        # 2439: the other disk's letter may have changed with the Windows' letter unchanged: the volume that has the
        # file's old letter now must still be the volume the record names, else it counts as moved
        if (-not $moved -and $orig.Length -ge 2 -and $orig[1] -eq ':' -and [string]$o.OrigVolumeId) {
            $curVol = Get-IqVolumeId $orig
            if ($curVol -and $curVol -ne [string]$o.OrigVolumeId) { $moved = $true }
        }
    } else {
        # an older record (before 2 Dec 2026) with only the full path: trusted only when it lies under this root
        $moved = (-not $orig.StartsWith($root, [StringComparison]::OrdinalIgnoreCase))
    }
    $r = @{ Path = $orig; Moved = $moved; SameFolderPath = ''; OldLetter = ''; NewLetter = '' }
    if (-not $moved) { return $r }
    if ($orig.Length -lt 3 -or $orig[1] -ne ':') { return $r }
    $r.OldLetter = $orig.Substring(0, 1).ToUpper()
    $vid = [string]$o.OrigVolumeId
    if ($vid) {
        # by identity: the volume the file came from, wherever it is lettered now
        $r.NewLetter = Find-IqVolumeLetter $vid
    } elseif (-not $then -or $orig.StartsWith($then, [StringComparison]::OrdinalIgnoreCase)) {
        # no identity in the record, but the file lay on the Windows volume, and the quarantine lives on that same
        # volume (78A): its letter now is this root's
        $r.NewLetter = $root.Substring(0, 1).ToUpper()
    }
    # a quarantine folder that was copied to another volume since is not the same Windows: no same-folder put back
    $rv = [string]$o.RootVolumeId
    if ($rv) { $cur = Get-IqVolumeId $root; if ($cur -and $cur -ne $rv) { $r.NewLetter = '' } }
    if ($r.NewLetter) { $r.SameFolderPath = $r.NewLetter + ':' + $orig.Substring(2) }
    return $r
}

function Get-IqMovedText($Item) {
    # 1562A: what the window says when the drive letter changed
    $old = [string]$Item.OldLetter; $new = [string]$Item.NewLetter
    if ($old -and $new) { return ('This Windows had the letter ' + $old + ': when the file was quarantined; it is ' + $new + ': now.') }
    if ($old) { return ('The disk this file came from had the letter ' + $old + ': when it was quarantined; Ianitor cannot tell where that disk is now.') }
    return 'The drive letter changed since the file was quarantined, so Ianitor cannot tell where it belongs.'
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
            $where = Resolve-IqOriginal $o $TargetRoot
            $out += [pscustomobject]@{
                OriginalPath = [string]$where.Path; RecordedPath = [string]$o.OriginalPath; Moved = [bool]$where.Moved
                Size = [long]$o.Size; Sha256 = [string]$o.Sha256
                Threat = [string]$o.Threat; Tool = [string]$o.Tool; When = [string]$o.When; Sddl = [string]$o.Sddl
                Attributes = [string]$o.Attributes; Json = $j.FullName; Stored = $stored; Present = (Test-Path -LiteralPath $stored)
                IsFolder = [bool]$o.IsFolder
                SameFolderPath = [string]$where.SameFolderPath; OldLetter = [string]$where.OldLetter; NewLetter = [string]$where.NewLetter
            }
        } catch { }
    }
    return @($out | Sort-Object When -Descending)   # callers wrap it: @(Get-IqItems $root)
}

function Restore-IqItem($Item, [string]$Mode = '', [string]$ToFolder = '') {
    # Undo: put the file back where it was, with its permissions and attributes. Never overwrites a file that has
    # appeared at the original path since. Returns @{ Ok; Error; NeedsChoice }.
    # 1562A: when the drive letter changed (Item.Moved) nothing is guessed. The caller asks and passes -Mode:
    #   SameFolder  the same folder on the letter the volume has now (Item.SameFolderPath, found by volume identity)
    #   Folder      a folder the user chose (-ToFolder); the file keeps its name, no old permissions are applied
    # With no -Mode the answer is NeedsChoice = $true and an Error that says what changed.
    $r = @{ Ok = $false; Error = ''; NeedsChoice = $false }
    try {
        $dest = [string]$Item.OriginalPath
        $own = $true   # the permissions of the original place go back only to the original place
        if ($Item.Moved) {
            if ($Mode -eq 'SameFolder') {
                if (-not $Item.SameFolderPath) { $r.Error = 'Ianitor cannot tell which drive that folder is on now. Put it back in a folder you choose.'; return $r }
                $dest = [string]$Item.SameFolderPath
            } elseif ($Mode -eq 'Folder') {
                if (-not $ToFolder -or -not (Test-Path -LiteralPath $ToFolder -PathType Container)) { $r.Error = 'Choose an existing folder to put the file in.'; return $r }
                $dest = Join-Path $ToFolder (Split-Path -Leaf ([string]$Item.OriginalPath)); $own = $false
            } else {
                $r.NeedsChoice = $true
                $r.Error = ((Get-IqMovedText $Item) + ' Put it back in the same folder on the new letter, or in a folder you choose.')
                return $r
            }
        }
        if (-not (Test-Path -LiteralPath $Item.Stored)) {
            # a move that never happened (the record is written first) or an earlier half-done Put back: the file is
            # already at its place, so only the record goes
            if ((Test-Path -LiteralPath $dest) -and
                ($Item.IsFolder -or -not $Item.Sha256 -or
                 ((Get-FileHash -LiteralPath $dest -Algorithm SHA256 -ErrorAction SilentlyContinue).Hash -eq $Item.Sha256))) {
                Remove-Item -LiteralPath $Item.Json -Force -ErrorAction SilentlyContinue
                Remove-IqEmptyBatch (Split-Path -Parent $Item.Json)
                $r.Ok = $true; return $r
            }
            $r.Error = 'The quarantined file is not there any more.'; return $r
        }
        if (Test-Path -LiteralPath $dest) { $r.Error = $(if ($own) { 'There is already a file at the original place. Move or rename it, then try again.' } else { 'There is already a file with that name in that folder. Move or rename it, then try again.' }); return $r }
        $dir = Split-Path -Parent $dest
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        Move-Item -LiteralPath $Item.Stored -Destination $dest -ErrorAction Stop
        if ($Item.Sddl -and $own) {
            try { $acl = Get-Acl -LiteralPath $dest; $acl.SetSecurityDescriptorSddlForm($Item.Sddl); Set-Acl -LiteralPath $dest -AclObject $acl } catch { }
        }
        if ($Item.Attributes -and -not $Item.IsFolder) {
            try { (Get-Item -LiteralPath $dest -Force).Attributes = [IO.FileAttributes]$Item.Attributes } catch { }
        }
        $r.Dest = $dest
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
