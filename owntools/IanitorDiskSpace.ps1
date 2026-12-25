# IanitorDiskSpace.ps1 - the engine side of the Disk space GUI (ianitor-diskspace.ps1; Erlend 9 Dec 2026, 2480 mockup
# B/D, 2486A). No window here: finding gdu, starting it, reading its JSON into a lean tree, the treemap layout
# (squarified), the lists beside the map and the saved list. ASCII only (it ships in the PE).
#
# The engine is gdu (MIT, Go): Erlbon/gdu's release ianitor-2026-12-23 ($MFT read, lean tree, --ianitor). Stock gdu 6's
# full JSON (no --ianitor) is still read, more slowly.
# Its JSON is the ncdu export format: [1,2,{meta},[{dir},{file},[{subdir},...],...]]. gdu writes one entry per line,
# which keeps reading cheap; the reader below does not depend on it (it walks the tokens of each line).
#
# The tree is lean as it is read (the PE has no C# compiler, so every entry costs a PowerShell step and a little memory):
# a file below the threshold, and a folder whose total is below it, is not kept as its own entry; its size goes into
# its folder's "small files" lump (Lump, LumpCount). The threshold is one part in 250,000 of the drive, at least 1 MB:
# smaller than one pixel of the map on any screen. Erlbon/gdu's lean JSON comes lumped already ("ianitor_lump": true).
#
# A node is a hashtable: N name, S size on disk (dsize), A apparent size, C files below it, D folder?, K kept children
# (List), Lump / LumpCount, T own file types (ext -> size, also of what was lumped into it), P parent.

if (-not (Get-Command Format-IanitorDiskSize -ErrorAction SilentlyContinue) -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'IanitorDiskShared.ps1'))) { . (Join-Path $PSScriptRoot 'IanitorDiskShared.ps1') }

Add-Type -AssemblyName System.Drawing -ErrorAction SilentlyContinue   # the layout's RectangleF (also without the GUI: tests, -Probe)
$script:DspMinKeep = [double]1MB
# one JSON object of an ncdu/gdu entry: braces outside strings (a name may hold { or })
$script:DspObjRx = New-Object System.Text.RegularExpressions.Regex('\G\{(?:[^{}"]|"(?:[^"\\]|\\.)*")*\}', 'Compiled')
# the fields, one match per entry (lookaheads: the order of the keys does not matter)
$script:DspFieldRx = New-Object System.Text.RegularExpressions.Regex(('^\{(?=(?:[^"]|"(?:[^"\\]|\\.)*")*?"name":"(?<n>(?:[^"\\]|\\.)*)")?' +
    '(?=.*?"dsize":(?<d>\d+))?(?=.*?"asize":(?<a>\d+))?(?=.*?"gdu_dsize":(?<gd>\d+))?(?=.*?"gdu_asize":(?<ga>\d+))?' +
    '(?=.*?"(?:items|count)":(?<c>\d+))?(?=.*?"(?<l>ianitor_lump)":true)?'), 'Compiled, Singleline')

function New-DspNode([string]$Name, [bool]$Dir, $Parent = $null) {
    # (the reader makes its nodes inline, the same keys: a function call costs 40 us in PowerShell 5.1, New-Object 150)
    return @{ N = $Name; S = [double]0; A = [double]0; C = [double]0; D = $Dir; K = [System.Collections.Generic.List[object]]::new()
              Lump = [double]0; LumpCount = [double]0; T = @{}; P = $Parent; Given = $false }
}

# Speed (measured 9 Dec 2026 on stock gdu's 238 MB JSON of an 800 GB C:, 2.8 million lines): a PowerShell step costs
# about 5 us a line even doing nothing, far too slow for every file. So each chunk of the file is first thinned by .NET's
# own regex engine, which drops what can never be kept (about 15 ms a MB): a file line under 1,000,000 bytes, then a
# folder under that size with nothing left in it, repeated until nothing changes. Only when gdu gives each folder's
# totals (gdu_dsize): the lump of a folder is then its total less what was kept. Anything the patterns do not match
# is read the slow way, so another layout of the same format is still read right.
$script:DspSmallFileRx = New-Object System.Text.RegularExpressions.Regex('(?m)^\{"name":"(?:[^"\\\r\n]|\\.)*","asize":\d+,"dsize":\d{1,6}(?:,[^{}\r\n]*)?\}(?=[,\]])', 'Compiled')
$script:DspSmallDirRx = New-Object System.Text.RegularExpressions.Regex('\[\{"name":"(?:[^"\\\r\n]|\\.)*","gdu_asize":\d+,"gdu_dsize":\d{1,6}(?:,[^{}\r\n]*)?\}[,\s]*\]', 'Compiled')
$script:DspChunk = 8MB

function Get-DspThinned([string]$Text) {
    # the chunk without the files and folders that are too small to keep (see above); the brackets stay balanced
    $t = $script:DspSmallFileRx.Replace($Text, '')
    for ($i = 0; $i -lt 40; $i++) {
        $u = $script:DspSmallDirRx.Replace($t, '')
        if ($u.Length -eq $t.Length) { break }
        $t = $u
    }
    return $t
}

function Open-DspReader {
    # a reader over one gdu JSON file, read in steps (Step-DspReader) so the GUI keeps drawing. -Parent: the node the
    # file's root goes under (several drives under one "This PC"); -Name: the name the root gets (default: gdu's).
    param([string]$Path, $Parent = $null, [string]$Name = '')
    $fs = New-Object System.IO.FileStream($Path, 'Open', 'Read', 'ReadWrite', 65536)
    $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8, $true, 65536)
    return @{ Sr = $sr; Len = [double]$fs.Length; Fs = $fs; Stack = [System.Collections.Generic.List[object]]::new(); Parent = $Parent; Name = $Name
              Root = $null; Meta = $null; Head = ''; InHead = $true; OpenNext = $false; Done = $false; Thr = $script:DspMinKeep; Lines = 0; Error = ''
              Buf = (New-Object char[] ($script:DspChunk)); Carry = ''; Queue = [string[]]@(); Qi = 0; Eof = $false; Closed = $false; Thin = $null }
}

function Read-DspChunk($R) {
    # the next lines to read, thinned when the file gives folder totals; $false at the end of the file
    if ($R.Eof) {
        # a cut-off file (gdu stopped): close what is still open, once, so what was read stays
        if ($R.Stack.Count -and -not $R.Closed) { $R.Closed = $true; $R.Queue = [string[]]@(']' * $R.Stack.Count); $R.Qi = 0; return $true }
        return $false
    }
    $got = $R.Sr.Read($R.Buf, 0, $R.Buf.Length)
    if ($got -le 0) {
        $R.Eof = $true
        if (-not $R.Carry) { return (Read-DspChunk $R) }
        $text = $R.Carry; $R.Carry = ''
    } else {
        $text = $R.Carry + (New-Object string($R.Buf, 0, $got))
        $cut = $text.LastIndexOf([char]10)
        if ($cut -lt 0) { $R.Carry = $text; $R.Queue = [string[]]@(); $R.Qi = 0; return $true }
        $R.Carry = $text.Substring($cut + 1); $text = $text.Substring(0, $cut + 1)
    }
    if ($null -eq $R.Thin) {
        # decided on the first chunk: gdu 6 and Erlbon/gdu give every folder its totals
        $h = $text.Substring(0, [Math]::Min(4000, $text.Length))
        $R.Thin = ($h -match '\[\{"name":"(?:[^"\\]|\\.)*","gdu_asize":\d+,"gdu_dsize":\d+')
    }
    if ($R.Thin) { $text = Get-DspThinned $text }
    $R.Queue = $text.Split([char]10); $R.Qi = 0
    return $true
}

function Get-DspReaderShare($R) {
    # how far the reader has come, 0..1
    if (-not $R -or $R.Len -le 0) { return 1 }
    try { return [Math]::Min(1, [double]$R.Fs.Position / $R.Len) } catch { return 1 }
}

function Close-DspReader($R) { if ($R -and $R.Sr) { try { $R.Sr.Dispose() } catch { } ; $R.Sr = $null } }

function Step-DspReader {
    # reads up to $Lines lines (one chunk of the file at most); $true when the file is read to its end.
    # Everything per entry is inline on purpose: a function call costs 40 us in PowerShell 5.1, New-Object 150 us.
    param($R, [int]$Lines = 20000)
    if ($R.Done) { return $true }
    $st = $R.Stack; $thr = $R.Thr; $objRx = $script:DspObjRx; $fieldRx = $script:DspFieldRx
    for ($i = 0; $i -lt $Lines; $i++) {
        if ($R.Qi -ge $R.Queue.Length) {
            if (-not (Read-DspChunk $R)) { $R.Done = $true; break }
            if ($i -gt 0) { break }   # one chunk a step at most: the GUI draws in between
            continue
        }
        $line = $R.Queue[$R.Qi]; $R.Qi++
        if ($line.Length -lt 2) { if ($line.IndexOf(']') -lt 0) { continue } }
        $R.Lines++
        $pos = 0
        if ($R.InHead) {
            # the head: [1,2,{meta}, up to the root's "[{"
            $j = $line.IndexOf('[{')
            if ($j -lt 0) { $R.Head += $line; continue }
            $R.Head += $line.Substring(0, $j); $R.InHead = $false; $pos = $j
            $h = $R.Head; $ha = $h.IndexOf('{'); $hb = $h.LastIndexOf('}')
            if ($ha -ge 0 -and $hb -gt $ha) { $R.Meta = ConvertFrom-DspMeta $h.Substring($ha, $hb - $ha + 1) }
        }
        $len = $line.Length
        while ($pos -lt $len) {
            $ch = $line[$pos]
            if ($ch -eq '[') { $R.OpenNext = $true; $pos++; continue }
            if ($ch -eq ']') {
                # ---- a folder ends ----
                $pos++
                if (-not $st.Count) { continue }
                $n = $st[$st.Count - 1]; $st.RemoveAt($st.Count - 1)
                if ($n.Given) {
                    # gdu gave the folder's totals: its lump is what is not kept, the thinned lines included
                    $ks = 0.0; $kc = 0.0; foreach ($k in $n.K) { $ks += $k.S; $kc += $k.C }
                    $n.Lump = [Math]::Max([double]0, [double]($n.S - $ks)); $n.LumpCount = [Math]::Max([double]0, [double]($n.C - $kc))
                }
                $p = $n.P
                if (-not $p) { continue }
                if (-not $st.Count) { continue }   # the file's root: it goes under -Parent at the end
                if (-not $p.Given) { $p.S += $n.S; $p.A += $n.A; $p.C += $n.C }
                if ($n.S -lt $thr) {
                    # too small to see on the map: into its folder's lump, its file types too
                    $p.Lump += $n.S; $p.LumpCount += $n.C
                    $pt = $p.T; foreach ($k in $n.T.Keys) { if ($pt.ContainsKey($k)) { $pt[$k] += $n.T[$k] } else { $pt[$k] = $n.T[$k] } }
                } else { $p.K.Add($n) }
                continue
            }
            if ($ch -ne '{') { $pos++; continue }
            $m = $objRx.Match($line, $pos)
            if (-not $m.Success) { $R.Error = ('line ' + $R.Lines + ' is not a gdu entry'); break }
            $pos += $m.Length
            $isDir = $R.OpenNext; $R.OpenNext = $false
            # ---- an entry: its fields ----
            $f = $fieldRx.Match($m.Value); $g = $f.Groups
            $name = $g['n'].Value
            if ($name.IndexOf('\') -ge 0) { try { $name = [regex]::Unescape($name) } catch { } }
            $gd = $g['gd'].Success; $ga = $g['ga'].Success
            $d = $(if ($gd) { [double]$g['gd'].Value } elseif ($g['d'].Success) { [double]$g['d'].Value } elseif ($g['a'].Success) { [double]$g['a'].Value } else { 0.0 })
            $a = $(if ($ga) { [double]$g['ga'].Value } elseif ($g['a'].Success) { [double]$g['a'].Value } else { $d })
            $top = $(if ($st.Count) { $st[$st.Count - 1] } else { $null })
            if ($isDir) {
                $parent = $(if ($top) { $top } else { $R.Parent })
                if (-not $top -and $R.Name) { $name = $R.Name }
                $n = @{ N = $name; S = 0.0; A = 0.0; C = 0.0; D = $true; K = [System.Collections.Generic.List[object]]::new(); Lump = 0.0; LumpCount = 0.0; T = @{}; P = $parent; Given = $false }
                if ($gd -or $ga) { $n.S = $d; $n.A = $a; $n.Given = $true; if ($g['c'].Success) { $n.C = [double]$g['c'].Value } }
                if (-not $top) {
                    $R.Root = $n
                    # the threshold from the drive's size when gdu gives it (one part in 250,000, at least 1 MB)
                    if ($n.Given) { $R.Thr = [Math]::Max([double]$script:DspMinKeep, [double]($n.S / 250000)); $thr = $R.Thr }
                }
                $st.Add($n)
                continue
            }
            if (-not $top) { continue }
            if ($g['l'].Success) {
                # Erlbon/gdu's lump: small files (and small folders) of this folder, already summed
                $cnt = $(if ($g['c'].Success) { [double]$g['c'].Value } else { 1.0 })
                $top.Lump += $d; $top.LumpCount += $cnt
                if (-not $top.Given) { $top.S += $d; $top.A += $a; $top.C += $cnt }
                continue
            }
            # the file's type (its extension, at most 12 letters after the dot: '.safetensors' has 11)
            $x = $name.LastIndexOf('.')
            $e = $(if ($x -le 0 -or $x -ge $name.Length - 1 -or ($name.Length - $x) -gt 13) { '' } else { $name.Substring($x).ToLowerInvariant() })
            $tt = $top.T; if ($tt.ContainsKey($e)) { $tt[$e] += $d } else { $tt[$e] = $d }
            if ($d -ge $thr) { $top.K.Add(@{ N = $name; S = $d; A = $a; C = 1.0; D = $false; K = $null; T = $null; P = $top }) }
            else { $top.Lump += $d; $top.LumpCount += 1 }
            if (-not $top.Given) { $top.S += $d; $top.A += $a; $top.C += 1 }
        }
    }
    if ($R.Done) {
        Close-DspReader $R
        if ($R.Root -and $R.Parent) { $R.Parent.K.Add($R.Root); $R.Parent.S += $R.Root.S; $R.Parent.A += $R.Root.A; $R.Parent.C += $R.Root.C }
        if ($R.Root) { Sort-DspTree $R.Root }
    }
    return $R.Done
}

function Read-DspJson {
    # the whole file at once (tests, -Probe): the root node
    param([string]$Path, $Parent = $null, [string]$Name = '')
    $r = Open-DspReader -Path $Path -Parent $Parent -Name $Name
    try { while (-not (Step-DspReader $r 200000)) { } } finally { Close-DspReader $r }
    return $r.Root
}

function Sort-DspTree($Node) {
    # biggest first, all the way down (the map and the lists both want that order)
    # (a loop, not a pipeline or a call per folder: tens of thousands of folders)
    if (-not $Node -or -not $Node.D) { return }
    $todo = [System.Collections.Generic.Stack[object]]::new(); $todo.Push($Node)
    while ($todo.Count) {
        $n = $todo.Pop(); $kk = $n.K
        if ($kk.Count -gt 1) {
            $a = $kk.ToArray(); $keys = New-Object double[] ($a.Length)
            for ($i = 0; $i -lt $a.Length; $i++) { $keys[$i] = - $a[$i].S }
            [Array]::Sort([Array]$keys, [Array]$a); $kk.Clear(); $kk.AddRange($a)   # [Array] both: else PowerShell binds another overload and the items stay put
        }
        foreach ($k in $kk) { if ($k.D) { $todo.Push($k) } }
    }
}

function Get-DspPath($Node) {
    # the full path of a node, 'C:\Users\anna\Videos'; a drive's root is 'C:\'
    $parts = New-Object System.Collections.Generic.List[string]
    $n = $Node
    while ($n -and -not $n.Virtual) { $parts.Insert(0, [string]$n.N); $n = $n.P }
    if (-not $parts.Count) { return '' }
    $root = $parts[0]; if (-not $root.EndsWith('\')) { $root += '\' }
    if ($parts.Count -eq 1) { return $root }
    return ($root + ((@($parts) | Select-Object -Skip 1) -join '\'))
}

function Get-DspShowName($Node) {
    # the name on the map and in the lists: a drive as 'C:', a folder or file by its name
    $n = [string]$Node.N
    if ($n -match '^[A-Za-z]:\\?$') { return $n.Substring(0, 2).ToUpper() }
    return $n
}

function Get-DspItems($Node) {
    # what the map draws for a folder: its kept children, then one block for its small files (when there are any)
    $out = New-Object System.Collections.Generic.List[object]
    if (-not $Node -or -not $Node.D) { return , $out }
    foreach ($k in $Node.K) { if ($k.S -gt 0) { $out.Add($k) } }
    if ($Node.Lump -gt 0) {
        $l = @{ N = (Get-DspLumpName $Node); S = $Node.Lump; A = $Node.Lump; C = $Node.LumpCount; D = $false; K = $null; P = $Node; IsLump = $true }
        $i = 0; while ($i -lt $out.Count -and $out[$i].S -ge $l.S) { $i++ }
        $out.Insert($i, $l)
    }
    return , $out
}

function Get-DspLumpName($Node) {
    $c = [double]$Node.LumpCount
    $inv = [Globalization.CultureInfo]::InvariantCulture
    if ($c -gt 0) { return ('Small files (' + $c.ToString('N0', $inv) + ')') }
    return 'Small files'
}

# ---- the treemap layout: squarified (Bruls, Huizing, van Wijk 2000) ----

function Get-DspWorst([double[]]$Row, [double]$Side) {
    # the worst aspect ratio of a row of areas laid along a side
    $s = 0.0; $mx = 0.0; $mn = [double]::MaxValue
    foreach ($a in $Row) { $s += $a; if ($a -gt $mx) { $mx = $a }; if ($a -lt $mn) { $mn = $a } }
    if ($s -le 0 -or $mn -le 0) { return [double]::MaxValue }
    $s2 = $s * $s; $w2 = $Side * $Side
    return [Math]::Max(($w2 * $mx) / $s2, $s2 / ($w2 * $mn))
}

function Get-DspLayout {
    # rectangles for $Sizes (biggest first) inside x, y, w, h: a list of RectangleF in the same order
    param([double[]]$Sizes, [double]$X, [double]$Y, [double]$W, [double]$H)
    $out = [System.Collections.Generic.List[System.Drawing.RectangleF]]::new()
    # ([double]0 in Max: with a bare 0 PowerShell picks Max(int, int) and a size over 2 GB throws)
    $total = 0.0; foreach ($s in $Sizes) { $total += [Math]::Max([double]0, [double]$s) }
    if ($total -le 0 -or $W -le 0 -or $H -le 0) { foreach ($s in $Sizes) { $out.Add((New-Object System.Drawing.RectangleF([single]$X, [single]$Y, 0, 0))) }; return , $out }
    $scale = ($W * $H) / $total
    $areas = @($Sizes | ForEach-Object { [Math]::Max([double]0, [double]$_) * $scale })
    $i = 0; $n = $areas.Count
    while ($i -lt $n) {
        $side = [Math]::Min($W, $H)
        $row = [System.Collections.Generic.List[double]]::new()
        $row.Add($areas[$i]); $j = $i + 1
        while ($j -lt $n) {
            # (::new, not New-Object: New-Object took a one-item row for a capacity and lost the blocks)
            $try = [System.Collections.Generic.List[double]]::new([System.Collections.Generic.IEnumerable[double]]$row); $try.Add($areas[$j])
            if ((Get-DspWorst $try.ToArray() $side) -le (Get-DspWorst $row.ToArray() $side)) { $row = $try; $j++ } else { break }
        }
        $rs = 0.0; foreach ($a in $row) { $rs += $a }
        if ($W -ge $H) {
            # a column at the left, as wide as the row's area over the height
            $cw = $(if ($H -gt 0) { $rs / $H } else { 0 }); $cy = $Y
            foreach ($a in $row) { $ch = $(if ($cw -gt 0) { $a / $cw } else { 0 }); $out.Add((New-Object System.Drawing.RectangleF([single]$X, [single]$cy, [single]$cw, [single]$ch))); $cy += $ch }
            $X += $cw; $W -= $cw
        } else {
            $rh = $(if ($W -gt 0) { $rs / $W } else { 0 }); $cx = $X
            foreach ($a in $row) { $cw2 = $(if ($rh -gt 0) { $a / $rh } else { 0 }); $out.Add((New-Object System.Drawing.RectangleF([single]$cx, [single]$Y, [single]$cw2, [single]$rh))); $cx += $cw2 }
            $Y += $rh; $H -= $rh
        }
        $i = $j
    }
    return , $out
}

# ---- the lists beside the map ----

function Get-DspBiggest {
    # "Biggest in Users": the folder's children, a child folder that has children of its own shown by them instead
    # ('Ola\Videos'), biggest first. Rows: @{ Text; Node; Size }.
    param($Node, [int]$Top = 8)
    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($k in (Get-DspItems $Node)) {
        if ($k.D -and $k.K.Count) {
            foreach ($g in (Get-DspItems $k)) { $rows.Add(@{ Text = ((Get-DspShowName $k) + '\' + (Get-DspShowName $g)); Node = $g; Size = [double]$g.S }) }
        } else { $rows.Add(@{ Text = (Get-DspShowName $k); Node = $k; Size = [double]$k.S }) }
    }
    $a = $rows.ToArray()
    if ($a.Count -gt 1) { $keys = [double[]]@($a | ForEach-Object { - $_.Size }); [Array]::Sort([Array]$keys, [Array]$a) }
    return @($a | Select-Object -First $Top)
}

$script:DspKinds = [ordered]@{
    'Videos'      = @('.mp4', '.mkv', '.avi', '.mov', '.wmv', '.m4v', '.mpg', '.mpeg', '.ts', '.webm', '.flv', '.3gp', '.vob', '.m2ts')
    'Pictures'    = @('.jpg', '.jpeg', '.png', '.gif', '.bmp', '.heic', '.tif', '.tiff', '.raw', '.cr2', '.nef', '.arw', '.dng', '.webp', '.psd')
    'Music'       = @('.mp3', '.flac', '.wav', '.m4a', '.aac', '.ogg', '.wma', '.opus', '.aiff')
    'Documents'   = @('.pdf', '.doc', '.docx', '.xls', '.xlsx', '.ppt', '.pptx', '.txt', '.odt', '.rtf', '.epub', '.pst', '.ost', '.msg', '.eml', '.csv')
    'Disk images' = @('.iso', '.vhd', '.vhdx', '.vmdk', '.vdi', '.img', '.wim', '.esd', '.qcow2')
    'Archives'    = @('.zip', '.7z', '.rar', '.cab', '.gz', '.tar', '.xz', '.bz2', '.msi', '.msu', '.appx', '.msix')
    'Programs'    = @('.exe', '.dll', '.mui', '.ocx', '.drv', '.so', '.pak', '.bin', '.node', '.jar', '.pyd', '.dylib', '.asar', '.rll', '.pri', '.msp')
    'System'      = @('.sys', '.dat', '.log', '.etl', '.evtx', '.db', '.edb', '.mdb', '.sdf', '.tmp', '.cache', '.pf', '.blf', '.regtrans-ms')
    # (9 Dec 2026: on a real Program Files these were 37 of 87 GB under "Other")
    'AI models'   = @('.safetensors', '.gguf', '.onnx', '.pt', '.pth', '.ckpt', '.h5', '.tflite', '.npz', '.npy')
    'Code'        = @('.lib', '.a', '.pdb', '.obj', '.o', '.h', '.hpp', '.c', '.cpp', '.cs', '.py', '.pyc', '.js', '.mjs', '.go', '.java', '.class', '.rs', '.rb', '.php', '.lua', '.ipynb', '.map', '.ps1', '.psm1')
    'Web'         = @('.html', '.htm', '.css', '.json', '.xml', '.yaml', '.yml', '.svg', '.woff', '.woff2')
    'Fonts'       = @('.ttf', '.otf', '.ttc', '.fon')
}

function Get-DspKind([string]$Ext) {
    # a file's kind from its extension ('.mp4' -> 'Videos'); '' (no dot in the name) -> 'No extension'
    if ($Ext -eq '') { return 'No extension' }
    foreach ($k in $script:DspKinds.Keys) { if ($script:DspKinds[$k] -contains $Ext) { return $k } }
    return 'Other'
}

function Get-DspExt([string]$Name) {
    # a file's extension as the reader takes it: lower case, at most 12 letters after the dot; '' when none
    $x = $Name.LastIndexOf('.')
    if ($x -le 0 -or $x -ge $Name.Length - 1 -or ($Name.Length - $x) -gt 13) { return '' }
    return $Name.Substring($x).ToLowerInvariant()
}

# ---- 2516A: a chain of folders that each hold only one folder is one block ----

function Get-DspChainEnd($Node) {
    # the last folder of a chain of single folders (ModelMgr > Plugins > Image: Image); the node itself when it holds
    # more than one thing, files, or small files
    $n = $Node
    while ($n -and $n.D -and $n.K -and $n.K.Count -eq 1 -and $n.K[0].D -and [double]$n.Lump -le 0) { $n = $n.K[0] }
    return $n
}

function Get-DspChainName($Node) {
    # the block's name: 'ModelMgr \ Plugins \ Image' for a chain, else the folder's own name
    $parts = New-Object System.Collections.Generic.List[string]
    $parts.Add((Get-DspShowName $Node))
    $n = $Node
    while ($n -and $n.D -and $n.K -and $n.K.Count -eq 1 -and $n.K[0].D -and [double]$n.Lump -le 0) { $n = $n.K[0]; $parts.Add((Get-DspShowName $n)) }
    return ($parts -join ' \ ')
}

# ---- 2517B: the colour of a block by the kind of file that fills most of it ----

function Get-DspMainKind($Node) {
    # 'Videos', 'Programs', ...; 'Small' for a lump or a folder whose files were all too small to be named.
    # Kept on the node (MK): the tree does not change once it is read.
    if ($Node.IsLump) { return 'Small' }
    if (-not $Node.D) { return (Get-DspKind (Get-DspExt ([string]$Node.N))) }
    if ($Node.ContainsKey('MK')) { return $Node.MK }
    $kinds = @{}
    $t = Get-DspTypeTotals $Node
    foreach ($e in $t.Keys) { if ($e -eq '*') { continue }; $k = Get-DspKind $e; if ($kinds.ContainsKey($k)) { $kinds[$k] += $t[$e] } else { $kinds[$k] = $t[$e] } }
    $best = 'Small'; $bs = 0.0
    foreach ($k in $kinds.Keys) { if ($kinds[$k] -gt $bs) { $best = $k; $bs = $kinds[$k] } }
    $Node.MK = $best
    return $best
}

# ---- 2518A Find, 2520A the files of one kind ----

function Find-DspNames {
    # folders and named files under $Node whose name holds $Text (any case), biggest first. Small files were only
    # counted, never named, so they are not found.
    param($Node, [string]$Text, [int]$Max = 200)
    $out = New-Object System.Collections.Generic.List[object]
    if (-not $Node -or -not $Text) { return , $out }
    $todo = New-Object System.Collections.Generic.Stack[object]; $todo.Push($Node)
    while ($todo.Count) {
        $n = $todo.Pop()
        if (-not $n.D) { continue }
        foreach ($k in $n.K) {
            if (([string]$k.N).IndexOf($Text, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $out.Add($k) }
            if ($k.D) { $todo.Push($k) }
        }
    }
    return , (Select-DspBiggestNodes $out $Max)
}

function Get-DspKindFiles {
    # the named files of one kind ('Videos', 'Other', 'No extension') under $Node, biggest first
    param($Node, [string]$Kind, [int]$Max = 200)
    $out = New-Object System.Collections.Generic.List[object]
    if (-not $Node) { return , $out }
    $todo = New-Object System.Collections.Generic.Stack[object]; $todo.Push($Node)
    while ($todo.Count) {
        $n = $todo.Pop()
        if (-not $n.D) { continue }
        foreach ($k in $n.K) {
            if ($k.D) { $todo.Push($k) }
            elseif ((Get-DspKind (Get-DspExt ([string]$k.N))) -eq $Kind) { $out.Add($k) }
        }
    }
    return , (Select-DspBiggestNodes $out $Max)
}

function Select-DspBiggestNodes($List, [int]$Max) {
    $a = $List.ToArray()
    if ($a.Count -gt 1) { $keys = New-Object double[] ($a.Length); for ($i = 0; $i -lt $a.Length; $i++) { $keys[$i] = - [double]$a[$i].S }; [Array]::Sort([Array]$keys, [Array]$a) }
    $r = New-Object System.Collections.Generic.List[object]
    foreach ($x in ($a | Select-Object -First $Max)) { $r.Add($x) }
    return , $r
}

function Get-DspHighlight($Nodes) {
    # every node on the way down to the given ones (themselves included): the map puts an amber edge on those blocks
    $set = New-Object 'System.Collections.Generic.HashSet[object]'
    foreach ($x in $Nodes) { $n = $x; while ($n -and -not $n.Virtual) { if (-not $set.Add($n)) { break }; $n = $n.P } }
    return , $set
}

function Get-DspTypeTotals($Node) {
    # ext -> size over the folder and everything below it that was read (lumped folders' types went to their folder)
    $t = @{}
    $todo = New-Object System.Collections.Generic.Stack[object]; $todo.Push($Node)
    while ($todo.Count) {
        $n = $todo.Pop()
        if (-not $n.D) { continue }
        foreach ($e in $n.T.Keys) { if ($t.ContainsKey($e)) { $t[$e] += $n.T[$e] } else { $t[$e] = $n.T[$e] } }
        foreach ($k in $n.K) { if ($k.D) { $todo.Push($k) } }
    }
    return $t
}

function ConvertFrom-DspMeta([string]$Text) {
    # gdu's meta object. Erlbon/gdu's "ianitor_types" (ext -> [dsize, count], "" for no dot, "*" for the rest) is read
    # here into a hashtable ext -> dsize: Windows PowerShell 5.1's ConvertFrom-Json throws on the "" key.
    $types = $null
    $m = [regex]::Match($Text, '"ianitor_types"\s*:\s*\{([^{}]*)\}')
    if ($m.Success) {
        $types = @{}
        foreach ($x in [regex]::Matches($m.Groups[1].Value, '"((?:[^"\\]|\\.)*)"\s*:\s*\[\s*(\d+)')) {
            $types[$x.Groups[1].Value.ToLowerInvariant()] = [double]$x.Groups[2].Value
        }
        $Text = $Text.Remove($m.Index, $m.Length).Replace(',,', ',').Replace('{,', '{').Replace(',}', '}')
    }
    $meta = $null
    try { $meta = ($Text | ConvertFrom-Json) } catch { }
    if (-not $meta) { $meta = New-Object PSObject }
    if ($types) { $meta | Add-Member -NotePropertyName 'ianitor_types' -NotePropertyValue $types -Force }
    return $meta
}

function Get-DspTypes {
    # "File types": kinds of file, biggest first, with the two biggest extensions of each: 'Videos (.mp4 .mkv)'.
    # Erlbon/gdu's lean JSON lumps small files before they are read: the drive's own totals then come from its meta
    # (ianitor_types, ext -> [size, count]) at the top, and what was lumped below shows as 'Small files'.
    param($Node, $Meta = $null, [int]$Top = 6)
    $t = Get-DspTypeTotals $Node
    $isRoot = ($Node -and $Node.P -and $Node.P.Virtual) -or ($Node -and -not $Node.P)
    if ($isRoot -and $Meta -and $Meta.PSObject.Properties['ianitor_types']) {
        $t = @{}
        foreach ($e in $Meta.ianitor_types.Keys) { $t[$e] = [double]$Meta.ianitor_types[$e] }
    }
    $kinds = @{}; $exts = @{}
    $known = 0.0
    foreach ($e in $t.Keys) {
        $k = Get-DspKind $e; $known += $t[$e]
        if (-not $kinds.ContainsKey($k)) { $kinds[$k] = 0.0; $exts[$k] = @{} }
        $kinds[$k] += $t[$e]; $exts[$k][$e] = $t[$e]
    }
    $rows = @()
    foreach ($k in $kinds.Keys) {
        # ("Other" too shows its two biggest: '*' is Erlbon/gdu's sum of the rarest extensions, not one)
        $top2 = @($exts[$k].GetEnumerator() | Where-Object { $_.Key -and $_.Key -ne '*' } | Sort-Object Value -Descending | Select-Object -First 2 | ForEach-Object { $_.Key })
        $txt = $k; if ($top2.Count) { $txt += (' (' + ($top2 -join ' ') + ')') }
        $rows += @{ Text = $txt; Size = [double]$kinds[$k]; Kind = $k }
    }
    $rest = [double]$Node.S - $known
    if ($rest -gt [Math]::Max([double]1MB, [double]$Node.S * 0.01)) { $rows += @{ Text = 'Small files'; Size = $rest; Kind = 'Small' } }
    return @($rows | Sort-Object { - $_.Size } | Select-Object -First $Top)
}

# ---- the saved list ----

function Format-DspList {
    # "Save list": every folder and big file that was read under $Node, biggest first, as text (size, share, path)
    param($Node, [int]$Max = 5000)
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $all = New-Object System.Collections.Generic.List[object]
    $todo = New-Object System.Collections.Generic.Stack[object]; $todo.Push($Node)
    while ($todo.Count) {
        $n = $todo.Pop()
        foreach ($k in (Get-DspItems $n)) { if ($k.IsLump) { continue }; $all.Add($k); if ($k.D) { $todo.Push($k) } }
    }
    $a = $all.ToArray()
    if ($a.Count -gt 1) { $keys = New-Object double[] ($a.Length); for ($i = 0; $i -lt $a.Length; $i++) { $keys[$i] = - $a[$i].S }; [Array]::Sort([Array]$keys, [Array]$a) }
    $sb = New-Object System.Text.StringBuilder
    $tot = [double]$Node.S
    [void]$sb.AppendLine('Ianitor - Disk space: ' + $(if ($Node.Virtual) { $Node.N } else { Get-DspPath $Node }) + ', ' + (Format-IanitorDiskSize $tot) + ', ' + ([double]$Node.C).ToString('N0', $inv) + ' files')
    [void]$sb.AppendLine('Written ' + (Get-Date).ToString('yyyy-MM-dd HH:mm', $inv) + '. Size on disk, share of the whole, path. Folders and files under ' + (Format-IanitorDiskSize $script:DspListThr) + ' are counted in their folder.')
    [void]$sb.AppendLine('')
    $i = 0
    foreach ($k in $a) {
        if ($i -ge $Max) { [void]$sb.AppendLine('... and ' + ($a.Count - $Max) + ' more'); break }
        $share = $(if ($tot -gt 0) { (100.0 * $k.S / $tot).ToString('0.0', $inv) + '%' } else { '' })
        [void]$sb.AppendLine(((Format-IanitorDiskSize $k.S).PadLeft(10) + '  ' + $share.PadLeft(6) + '  ' + (Get-DspPath $k) + $(if ($k.D) { '\' } else { '' })))
        $i++
    }
    return $sb.ToString()
}
$script:DspListThr = [double]1MB

function Format-DspCsv {
    # 2521A: the same list for a spreadsheet. Semicolons between the columns (a Norwegian or German Excel splits on
    # them when the file is opened; an English one asks), size in whole bytes, share in per cent with a point.
    param($Node, [int]$Max = 50000)
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $all = New-Object System.Collections.Generic.List[object]
    $todo = New-Object System.Collections.Generic.Stack[object]; $todo.Push($Node)
    while ($todo.Count) {
        $n = $todo.Pop()
        foreach ($k in (Get-DspItems $n)) { if ($k.IsLump) { continue }; $all.Add($k); if ($k.D) { $todo.Push($k) } }
    }
    $a = (Select-DspBiggestNodes $all $Max).ToArray()
    $sb = New-Object System.Text.StringBuilder
    $tot = [double]$Node.S
    [void]$sb.AppendLine('size_bytes;share_percent;path;kind')
    foreach ($k in $a) {
        $share = $(if ($tot -gt 0) { (100.0 * $k.S / $tot).ToString('0.00', $inv) } else { '' })
        $p = (Get-DspPath $k) + $(if ($k.D) { '\' } else { '' })
        $kind = $(if ($k.D) { 'Folder' } else { Get-DspKind (Get-DspExt ([string]$k.N)) })
        [void]$sb.AppendLine(([int64]$k.S).ToString($inv) + ';' + $share + ';"' + $p.Replace('"', '""') + '";' + $kind)
    }
    return $sb.ToString()
}

# ---- gdu ----

function Get-DspGduExe {
    # gdu's program ('' = not here). In the PE: X:\Program Files\gdu\gdu.exe (tools-manifest.json, id gdu), or stock
    # gdu's own name gdu_windows_amd64.exe. IANITOR_GDU names another file (tests, or a gdu built on this PC).
    $e = [string]$env:IANITOR_GDU
    if ($e) { if (Test-Path -LiteralPath $e) { return $e }; return '' }
    $dir = Join-Path $env:SystemDrive 'Program Files\gdu'
    foreach ($n in @('gdu.exe', 'gdu_windows_amd64.exe')) { $p = Join-Path $dir $n; if (Test-Path -LiteralPath $p) { return $p } }
    return ''
}

function Get-DspWinDirStatExe {
    # WinDirStat, behind the "Open in WinDirStat" button (2480 mockup B/D: the fallback); as Disk Generalmajor finds it
    $e = [string]$env:IANITOR_WINDIRSTAT
    $p = $(if ($e) { $e } else { Join-Path $env:SystemDrive 'Program Files\WinDirStat\WinDirStat.exe' })
    if ($p -and (Test-Path -LiteralPath $p)) { return $p }
    return ''
}

function Get-DspGduArgs {
    # gdu's command line for one root: no TUI (-n), no progress (-p), the JSON to a file (-o). Erlbon/gdu's lean mode
    # (--ianitor: the $MFT read, small files lumped, file types in the meta) when this gdu has it: that one says how much
    # it has counted while it walks the folders, and its log (-l) why it walks them.
    param([string]$Root, [string]$Out, [bool]$Lean = $false)
    $r = $Root; if ($r -match '^[A-Za-z]:$') { $r += '\' }
    $a = $(if ($Lean) { '-n --ianitor -l "' + $Out + '.log"' } else { '-n -p' })
    # a path ending in \ before the closing quote would escape it: 'C:\' goes as C:\ without quotes (a root has no space)
    $q = $(if ($r -match '\s') { '"' + $r.TrimEnd('\') + '"' } else { $r })
    return ($a + ' -o "' + $Out + '" ' + $q)
}

function Test-DspGduLean([string]$Exe) {
    # does this gdu know --ianitor (Erlbon/gdu)? Read from its help text, no window
    try {
        $si = New-Object System.Diagnostics.ProcessStartInfo $Exe
        $si.Arguments = '--help'; $si.UseShellExecute = $false; $si.CreateNoWindow = $true
        $si.RedirectStandardOutput = $true; $si.RedirectStandardError = $true
        $p = [System.Diagnostics.Process]::Start($si)
        $o = $p.StandardOutput.ReadToEnd(); [void]$p.WaitForExit(5000)
        return ($o -match '--ianitor')
    } catch { return $false }
}

function Sync-DspVolume([string]$Root) {
    # gdu reads the file table from the disk itself: what Windows has not written there yet would be missing. LiberNT took
    # up to 20 s to write new files (25 Dec 2026). A drive that cannot be opened for writing has nothing waiting.
    if ($Root -notmatch '^[A-Za-z]:\\?$') { return }
    $api = Initialize-FcNative
    $h = $api::CreateFileW('\\.\' + $Root.Substring(0, 2), [uint32]3221225472, [uint32]3, [IntPtr]::Zero, [uint32]3, [uint32]0, [IntPtr]::Zero)
    try { if (-not $h.IsInvalid) { [void]$api::FlushFileBuffers($h) } } finally { $h.Dispose() }
}

function Start-DspGdu {
    # gdu on one root, no window; returns the Process (its JSON goes to $Out). The caller must read its standard output.
    param([string]$Exe, [string]$Root, [string]$Out, [bool]$Lean = $false)
    Sync-DspVolume $Root
    $si = New-Object System.Diagnostics.ProcessStartInfo $Exe
    $si.Arguments = (Get-DspGduArgs -Root $Root -Out $Out -Lean $Lean)
    $si.UseShellExecute = $false; $si.CreateNoWindow = $true
    $si.RedirectStandardError = $true; $si.RedirectStandardOutput = $true
    $si.WorkingDirectory = (Split-Path -Parent $Exe)
    $p = [System.Diagnostics.Process]::Start($si)
    # its error text is read as it comes (a full pipe would stop it)
    $p.BeginErrorReadLine()
    return $p
}

function Get-DspGduCounted($Job) {
    # the bytes gdu has counted so far; -1 while it has said nothing, as when it reads the file table
    if (-not $Job.Line) { $Job.Line = $Job.Proc.StandardOutput.ReadLineAsync(); $Job.Counted = -1.0 }
    while ($Job.Line.IsCompleted -and $null -ne $Job.Line.Result) {
        if ($Job.Line.Result -match '"counted":(\d+)') { $Job.Counted = [double]$Matches[1] }
        $Job.Line = $Job.Proc.StandardOutput.ReadLineAsync()
    }
    return $Job.Counted
}

function Get-DspWalkReason([string]$Log) {
    # why gdu walked the folders and did not read the file table, from its log ('' = it read the table)
    if (-not (Test-Path -LiteralPath $Log)) { return '' }
    $fs = New-Object System.IO.FileStream($Log, 'Open', 'Read', 'ReadWrite')
    $sr = New-Object System.IO.StreamReader($fs)
    try { $t = $sr.ReadToEnd() } finally { $sr.Dispose() }
    if ($t -notmatch 'msg="file table not read[^"]*" reason="((?:[^"\\]|\\.)*)"') { return '' }
    return ($Matches[1] -replace '\\(.)', '$1' -replace ':? \(?unsupported operation\)?$', '')
}

function Get-DspRoots {
    # 2484B: the roots to read: the drives asked for ('C:', 'D:\'), else every lettered local drive with a file system,
    # less the PE's own X: and CD drives. 'C:\' form.
    param([string[]]$Drive = @())
    $want = @($Drive | Where-Object { $_ } | ForEach-Object { ([string]$_).Trim().TrimEnd('\') } | Where-Object { $_ })
    if ($want.Count) { return @($want | ForEach-Object { if ($_ -match '^[A-Za-z]:$') { $_.ToUpper() + '\' } else { $_ } }) }
    $out = @()
    try {
        foreach ($d in [System.IO.DriveInfo]::GetDrives()) {
            if ([string]$d.DriveType -notin @('Fixed', 'Removable')) { continue }
            $n = $d.Name.ToUpper()
            if ($n -eq 'X:\' -and $env:SystemDrive -eq 'X:') { continue }
            try { if (-not $d.IsReady) { continue } } catch { continue }
            $out += $n
        }
    } catch { }
    return $out
}

function Get-DspDriveText([string]$Root) {
    # 'C: (460 GB, 31 GB free)' for the path line; '' sizes when the drive cannot be asked
    $l = $Root.Substring(0, [Math]::Min(2, $Root.Length)).ToUpper()
    try {
        $d = New-Object System.IO.DriveInfo($l)
        if ($d.IsReady) { return ($l + ' (' + (Format-IanitorDiskSize ([double]$d.TotalSize)) + ', ' + (Format-IanitorDiskSize ([double]$d.AvailableFreeSpace)) + ' free)') }
    } catch { }
    return $l
}
