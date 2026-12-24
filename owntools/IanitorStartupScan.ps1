# IanitorStartupScan.ps1 - the engine of the Ianitor Startup doctor: what starts automatically on an OFFLINE Windows,
# with plain-words reasons and one of three marks, plus a reversible "Turn off" with Undo. No window here.
#
# Decisions (Erlend, 1 Dec 2026): 181A places = Run/RunOnce (machine + every user), startup folders, services,
# scheduled tasks, Winlogon, IFEO, AppInit, browsers (Chrome, Edge, Firefox: extensions, search engine, home page,
# policies, proxy); 182A three marks (Looks fine / Look at this / Suspicious), reasons in plain words, no score shown,
# "unknown" never reads as bad; 183A our own list of places from Microsoft's and MITRE's pages (Autoruns' list read
# only, no code or tables copied from Autoruns or HiJackThis+); 184A generic facts only, no adware-name list.
# Never deletes: Turn off moves a registry value out (kept for Undo), sets a service to Disabled, or moves a file to
# the shared quarantine (IanitorQuarantine.ps1, decision 78A).
#
# Reading never mounts anything (IanitorHive.ps1 reads the hive files). Writing uses Windows' own reg load on the
# target hive (PE only, needs admin), after a one-time backup copy of that hive per session.
# Dot-source after IanitorHive.ps1 and IanitorQuarantine.ps1. ASCII only.

$PSDefaultParameterValues['ConvertFrom-Json:DateKind'] = 'String'   # PowerShell 7 turns ISO times in JSON into DateTime; keep them as text, as 5.1 does (5.1 ignores this)
$SdUndoFolder = 'StartupDoctor'
$SdNewDays = 14

# ---------------------------------------------------------------- the places (our own list) --------------------------
# Run-type keys, MITRE ATT&CK T1547.001 (https://attack.mitre.org/techniques/T1547/001/). Paths inside SOFTWARE /
# NTUSER.DAT. The Wow6432Node copies are the 32-bit view (our addition).
$SdRunKeys = @(
    @{ Key = 'Microsoft\Windows\CurrentVersion\Run'; Label = 'Run' }
    @{ Key = 'Microsoft\Windows\CurrentVersion\RunOnce'; Label = 'RunOnce' }
    @{ Key = 'Microsoft\Windows\CurrentVersion\RunServices'; Label = 'RunServices' }
    @{ Key = 'Microsoft\Windows\CurrentVersion\RunServicesOnce'; Label = 'RunServicesOnce' }
    @{ Key = 'Microsoft\Windows\CurrentVersion\Policies\Explorer\Run'; Label = 'Policies Run' }
    @{ Key = 'Wow6432Node\Microsoft\Windows\CurrentVersion\Run'; Label = 'Run (32-bit)' }
    @{ Key = 'Wow6432Node\Microsoft\Windows\CurrentVersion\RunOnce'; Label = 'RunOnce (32-bit)' }
)
$SdRunOnceEx = 'Microsoft\Windows\CurrentVersion\RunOnceEx'
# Winlogon, MITRE T1547.004 (https://attack.mitre.org/techniques/T1547/004/)
$SdWinlogon = 'Microsoft\Windows NT\CurrentVersion\Winlogon'
# IFEO and SilentProcessExit, MITRE T1546.012 (https://attack.mitre.org/techniques/T1546/012/)
$SdIfeo = @('Microsoft\Windows NT\CurrentVersion\Image File Execution Options', 'Wow6432Node\Microsoft\Windows NT\CurrentVersion\Image File Execution Options')
$SdSilentExit = 'Microsoft\Windows NT\CurrentVersion\SilentProcessExit'
# AppInit DLLs, MITRE T1546.010 (https://attack.mitre.org/techniques/T1546/010/)
$SdAppInit = @('Microsoft\Windows NT\CurrentVersion\Windows', 'Wow6432Node\Microsoft\Windows NT\CurrentVersion\Windows')
# Scheduled tasks: the task files and the Task Scheduler's registry copy
$SdTaskCache = 'Microsoft\Windows NT\CurrentVersion\Schedule\TaskCache'
# Browser policies (Edge policy list, Firefox policy templates) and the per-user proxy
$SdPolicyRoots = @(@{ Key = 'Policies\Google\Chrome'; Browser = 'Chrome' }, @{ Key = 'Policies\Microsoft\Edge'; Browser = 'Edge' }, @{ Key = 'Policies\Mozilla\Firefox'; Browser = 'Firefox' })
$SdInetSettings = 'Microsoft\Windows\CurrentVersion\Internet Settings'

# generic facts (184A): programs that run other code, the names of core Windows programs, Ease of Access programs
# reachable from the sign-in screen, well-known search engines (a short known-GOOD list, not an adware list)
$SdHostExe = @('rundll32.exe', 'regsvr32.exe', 'cmd.exe', 'powershell.exe', 'pwsh.exe', 'wscript.exe', 'cscript.exe', 'mshta.exe')
$SdCoreNames = @('svchost.exe', 'explorer.exe', 'lsass.exe', 'csrss.exe', 'winlogon.exe', 'services.exe', 'smss.exe', 'wininit.exe',
                 'rundll32.exe', 'conhost.exe', 'dllhost.exe', 'taskhostw.exe', 'spoolsv.exe', 'ctfmon.exe', 'dwm.exe', 'lsm.exe', 'userinit.exe')
$SdEaseExe = @('sethc.exe', 'utilman.exe', 'osk.exe', 'narrator.exe', 'magnify.exe', 'displayswitch.exe', 'atbroker.exe')
$SdScriptExt = @('.vbs', '.vbe', '.js', '.jse', '.wsf', '.wsh', '.hta', '.ps1', '.bat', '.cmd', '.scr', '.pif')
$SdKnownSearch = @('google.', 'bing.com', 'duckduckgo.com', 'yahoo.', 'ecosia.org', 'startpage.com', 'yandex.', 'baidu.com', 'qwant.com', 'brave.com', 'naver.com', 'seznam.cz')
$SdStoreUrls = @('clients2.google.com/service/update2/crx', 'edge.microsoft.com/extensionwebstorebase/v1/crx')

# ---------------------------------------------------------------- context --------------------------------------------

function New-SdContext([string]$Root, [string]$TestRegRoot) {
    # one per target Windows. $TestRegRoot (test only): writes go to that HKCU key instead of reg load
    $r = $Root.TrimEnd('\') + '\'
    return @{
        Root = $r; Hives = @{}; Facts = @{}; SysLetter = 'C'; Notes = New-Object System.Collections.ArrayList
        TestRegRoot = $TestRegRoot; Backed = @{}; Users = @(); Cs = 1; Texts = @{}; Com = @{}
        Software = (Join-Path $r 'Windows\System32\config\SOFTWARE'); System = (Join-Path $r 'Windows\System32\config\SYSTEM')
    }
}

function Step-SdTick($Ctx) {
    # 289: lets the window breathe during a scan: calls the scan's progress block with $null (no new text) at most
    # every 100 ms. Every reader loop calls it; without a progress block (tests) it does nothing.
    if (-not $Ctx.Progress) { return }
    $now = [Environment]::TickCount
    if ([Math]::Abs($now - [int]$Ctx.TickAt) -lt 100) { return }
    $Ctx.TickAt = $now
    & $Ctx.Progress $null
}

function Get-SdHive($Ctx, [string]$File) {
    # a hive read once per scan (cached); $null when missing or unreadable (the reason goes to Notes)
    if ($Ctx.Hives.ContainsKey($File)) { return $Ctx.Hives[$File] }
    $h = $null
    if (Test-Path -LiteralPath $File) {
        try {
            $h = Open-IhHive $File
            if ($h.Dirty) { [void]$Ctx.Notes.Add(('Windows did not close the registry file ' + (Get-SdRel $Ctx $File) + ' properly (crash, power loss or Fast startup). It is possible that this list misses its newest changes, and Turn off is blocked for it. Start Windows once, shut it down completely, then press Read again.')) }
        } catch { [void]$Ctx.Notes.Add(('Could not read ' + (Get-SdRel $Ctx $File) + ': ' + $_.Exception.Message)) }
    }
    $Ctx.Hives[$File] = $h
    return $h
}

function Get-SdRel($Ctx, [string]$Path) {
    if ($Path.StartsWith($Ctx.Root, [StringComparison]::OrdinalIgnoreCase)) { return $Path.Substring($Ctx.Root.Length) }
    return $Path
}

function Get-SdUsers($Ctx) {
    # every profile folder with an NTUSER.DAT (Default included: it is copied to new users); links and Public skipped
    $out = @()
    foreach ($u in @(Get-ChildItem -LiteralPath (Join-Path $Ctx.Root 'Users') -Directory -Force -ErrorAction SilentlyContinue)) {
        if ($u.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        if ($u.Name -in 'Public', 'All Users', 'Default User') { continue }
        $nt = Join-Path $u.FullName 'NTUSER.DAT'
        if (-not (Test-Path -LiteralPath $nt)) { continue }
        $label = $(if ($u.Name -eq 'Default') { 'Default profile (copied to new users)' } else { 'user ' + $u.Name })
        $out += [pscustomobject]@{ Name = $u.Name; Home = $u.FullName; Hive = $nt; Label = $label }
    }
    return , $out
}

# ---------------------------------------------------------------- paths and command lines ----------------------------

function Expand-SdPath($Ctx, [string]$Text, $User) {
    # a path as the target Windows wrote it -> the same file on the target disk as we see it now
    if (-not $Text) { return '' }
    $t = $Text.Trim().Trim('"')
    if ($t.StartsWith($Ctx.Root, [StringComparison]::OrdinalIgnoreCase)) { return $t }   # already on the target disk
    if ($t -match '^\\\?\?\\') { $t = $t.Substring(4) }
    # the drive letter Windows used for itself (C: in its own registry) -> the target as we see it; done first, so
    # the paths made below from the target root are never mapped twice
    $m = [regex]::Match($t, '^([A-Za-z]):\\')
    if ($m.Success -and $m.Groups[1].Value -ieq $Ctx.SysLetter) { return (Join-Path $Ctx.Root $t.Substring(3)) }
    $win = Join-Path $Ctx.Root 'Windows'
    $home_ = $null; if ($User) { $home_ = $User.Home }
    $vars = [ordered]@{
        'SystemRoot' = $win; 'windir' = $win; 'SystemDrive' = $Ctx.Root.TrimEnd('\')
        'ProgramFiles' = (Join-Path $Ctx.Root 'Program Files'); 'ProgramW6432' = (Join-Path $Ctx.Root 'Program Files')
        'ProgramFiles(x86)' = (Join-Path $Ctx.Root 'Program Files (x86)'); 'CommonProgramFiles' = (Join-Path $Ctx.Root 'Program Files\Common Files')
        'CommonProgramFiles(x86)' = (Join-Path $Ctx.Root 'Program Files (x86)\Common Files'); 'ProgramData' = (Join-Path $Ctx.Root 'ProgramData')
        'ALLUSERSPROFILE' = (Join-Path $Ctx.Root 'ProgramData'); 'PUBLIC' = (Join-Path $Ctx.Root 'Users\Public')
    }
    if ($home_) {
        $vars['USERPROFILE'] = $home_; $vars['APPDATA'] = (Join-Path $home_ 'AppData\Roaming'); $vars['LOCALAPPDATA'] = (Join-Path $home_ 'AppData\Local')
        $vars['TEMP'] = (Join-Path $home_ 'AppData\Local\Temp'); $vars['TMP'] = $vars['TEMP']
    } else { $vars['TEMP'] = (Join-Path $win 'Temp'); $vars['TMP'] = $vars['TEMP'] }
    $t = [regex]::Replace($t, '%([^%]+)%', { param($m) $k = $m.Groups[1].Value; foreach ($n in $vars.Keys) { if ($n -ieq $k) { return $vars[$n] } }; return $m.Value })
    if ($t -match '^(?i)\\SystemRoot\\') { $t = Join-Path $win $t.Substring(12) }
    elseif ($t -match '^(?i)system32\\') { $t = Join-Path $win $t }
    return $t
}

function Resolve-SdExe($Ctx, [string]$Exe, $User) {
    # a bare program name ("rundll32", "cmd.exe") -> the Windows copy of it; else the expanded path
    $p = Expand-SdPath $Ctx $Exe $User
    if ($p -and $p -notmatch '[\\/]') {
        $n = $p; if (-not [IO.Path]::GetExtension($n)) { $n += '.exe' }
        foreach ($d in @('Windows\System32', 'Windows', 'Windows\System32\WindowsPowerShell\v1.0', 'Windows\SysWOW64')) {
            $c = Join-Path (Join-Path $Ctx.Root $d) $n
            if (Test-Path -LiteralPath $c) { return $c }
        }
        return $n
    }
    return $p
}

function Split-SdCommand($Ctx, [string]$Cmd, $User) {
    # a command line -> @{ Exe (target path); Args; File (the file that really runs: the payload of rundll32 etc.) }
    $c = $Cmd.Trim()
    $exe = ''; $rest = ''
    if ($c.StartsWith('"')) {
        $e = $c.IndexOf('"', 1)
        if ($e -gt 0) { $exe = $c.Substring(1, $e - 1); $rest = $c.Substring($e + 1).Trim() } else { $exe = $c.Trim('"') }
    } else {
        # unquoted: take the shortest run of words that ends in a program extension, else the first word
        $words = $c -split ' '
        $exe = $words[0]; $rest = (($words | Select-Object -Skip 1) -join ' ')
        for ($i = 0; $i -lt $words.Count; $i++) {
            $cand = ($words[0..$i] -join ' ')
            if ($cand -match '(?i)\.(exe|com|bat|cmd|dll|sys|scr|vbs|js|ps1|hta|cpl|lnk|pif|msi)$') {
                $exe = $cand; $rest = (($words | Select-Object -Skip ($i + 1)) -join ' '); break
            }
        }
    }
    $exePath = Resolve-SdExe $Ctx $exe $User
    $file = $exePath
    $leaf = ''; try { $leaf = [IO.Path]::GetFileName($exePath).ToLowerInvariant() } catch { }
    if ($leaf -in $SdHostExe -and $rest) {
        $payload = ''
        switch ($leaf) {
            { $_ -in 'rundll32.exe' } { $payload = ($rest -split ',')[0] }
            { $_ -in 'regsvr32.exe' } { $payload = @($rest -split ' ' | Where-Object { $_ -and $_ -notmatch '^[/-]' })[0] }
            { $_ -in 'powershell.exe', 'pwsh.exe' } { $m = [regex]::Match($rest, '(?i)-f(ile)?\s+("[^"]+"|\S+)'); if ($m.Success) { $payload = $m.Groups[2].Value } }
            { $_ -in 'wscript.exe', 'cscript.exe', 'mshta.exe' } { $payload = @($rest -split ' ' | Where-Object { $_ -and $_ -notmatch '^[/-]' })[0] }
            { $_ -in 'cmd.exe' } { $m = [regex]::Match($rest, '(?i)/[ck]\s+("[^"]+"|\S+)'); if ($m.Success) { $payload = $m.Groups[1].Value } }
        }
        if ($payload) {
            $payload = $payload.Trim().Trim('"')
            if ($payload -notmatch '^(?i)(https?|javascript|vbscript):') {
                $pp = Resolve-SdExe $Ctx $payload $User
                if ($pp -match '[\\/]' -or (Test-Path -LiteralPath $pp)) { $file = $pp }
            }
        }
    }
    return @{ Exe = $exePath; Args = $rest; File = $file }
}

# ---------------------------------------------------------------- shortcuts (.lnk) -----------------------------------

function Read-SdLnk([string]$Path) {
    # target, arguments and working folder of a shortcut (Microsoft's [MS-SHLLINK] file format); $null on failure
    try {
        $b = [IO.File]::ReadAllBytes($Path)
        if ($b.Length -lt 0x4c -or [BitConverter]::ToUInt32($b, 0) -ne 0x4c) { return $null }
        $flags = [BitConverter]::ToUInt32($b, 0x14)
        $uni = ($flags -band 0x80) -ne 0
        $o = 0x4c
        if ($flags -band 0x1) { $o += 2 + [BitConverter]::ToUInt16($b, $o) }
        $target = ''
        if ($flags -band 0x2) {
            $li = $o; $liSize = [BitConverter]::ToUInt32($b, $li); $liHead = [BitConverter]::ToUInt32($b, $li + 4)
            $baseOff = [BitConverter]::ToUInt32($b, $li + 16); $sufOff = [BitConverter]::ToUInt32($b, $li + 24)
            $rdA = { param($at) $e = $at; while ($e -lt $b.Length -and $b[$e] -ne 0) { $e++ }; [Text.Encoding]::Default.GetString($b, $at, $e - $at) }
            $rdW = { param($at) $e = $at; while ($e + 1 -lt $b.Length -and ($b[$e] -ne 0 -or $b[$e + 1] -ne 0)) { $e += 2 }; [Text.Encoding]::Unicode.GetString($b, $at, $e - $at) }
            if ($liHead -ge 0x24) {
                $bu = [BitConverter]::ToUInt32($b, $li + 28); $su = [BitConverter]::ToUInt32($b, $li + 32)
                if ($bu) { $target = (& $rdW ($li + $bu)) + $(if ($su) { & $rdW ($li + $su) } else { '' }) }
            }
            if (-not $target -and $baseOff) { $target = (& $rdA ($li + $baseOff)) + $(if ($sufOff) { & $rdA ($li + $sufOff) } else { '' }) }
            $o += $liSize
        }
        $strs = @{}
        foreach ($pair in @(@(0x4, 'Name'), @(0x8, 'Rel'), @(0x10, 'Dir'), @(0x20, 'Args'), @(0x40, 'Icon'))) {
            if (-not ($flags -band $pair[0])) { continue }
            $n = [BitConverter]::ToUInt16($b, $o); $o += 2
            if ($uni) { $strs[$pair[1]] = [Text.Encoding]::Unicode.GetString($b, $o, $n * 2); $o += $n * 2 }
            else { $strs[$pair[1]] = [Text.Encoding]::Default.GetString($b, $o, $n); $o += $n }
        }
        # extra data: the environment-variable block holds the target with %vars% when there is no LinkInfo
        if (-not $target) {
            while ($o + 8 -le $b.Length) {
                $sz = [BitConverter]::ToUInt32($b, $o); if ($sz -lt 8) { break }
                if ([BitConverter]::ToUInt32($b, $o + 4) -eq 0xA0000001 -and $o + 788 -le $b.Length) {
                    $w = [Text.Encoding]::Unicode.GetString($b, $o + 268, 520); $target = ($w -split "`0")[0]
                    if (-not $target) { $target = ([Text.Encoding]::Default.GetString($b, $o + 8, 260) -split "`0")[0] }
                    break
                }
                $o += $sz
            }
        }
        if (-not $target -and $strs['Rel']) { $target = [IO.Path]::GetFullPath((Join-Path (Split-Path -Parent $Path) $strs['Rel'])) }
        return @{ Target = $target; Args = [string]$strs['Args']; Dir = [string]$strs['Dir'] }
    } catch { return $null }
}

# ---------------------------------------------------------------- facts about one file -------------------------------

function Test-SdRandomName([string]$Name) {
    # looks machine-made: a GUID, a long hex run, or letters with almost no vowels (generic, 184A)
    $b = [IO.Path]::GetFileNameWithoutExtension($Name)
    if ($b -match '^\{?[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\}?$') { return $true }
    if ($b -match '^[0-9a-fA-F]{12,}$') { return $true }
    $letters = ($b -replace '[^A-Za-z]', '')
    if ($letters.Length -ge 7) {
        $vow = ($letters -replace '[^AEIOUYaeiouy]', '').Length
        if ($vow / $letters.Length -lt 0.15) { return $true }
        if ($letters -match '[^AEIOUYaeiouy]{6,}') { return $true }
    }
    if ($b.Length -ge 8 -and $b -match '^[A-Za-z0-9]+$' -and ([regex]::Matches($b, '(?<=[A-Za-z])(?=[0-9])|(?<=[0-9])(?=[A-Za-z])')).Count -ge 4) { return $true }
    return $false
}

function Get-SdPlace($Ctx, [string]$Path) {
    # 'windows' (Windows folder, not Temp), 'programs' (Program Files), 'user' (AppData, Temp, ProgramData, Public,
    # Downloads, Desktop), 'other' (elsewhere on the disk), 'away' (another drive we cannot see)
    $r = $Ctx.Root
    $p = $Path
    if (-not $p.StartsWith($r, [StringComparison]::OrdinalIgnoreCase)) { return 'away' }
    $rel = $p.Substring($r.Length)
    if ($rel -match '^(?i)Windows\\Temp\\') { return 'user' }
    if ($rel -match '^(?i)Windows\\') { return 'windows' }
    if ($rel -match '^(?i)Program Files( \(x86\))?\\') { return 'programs' }
    if ($rel -match '^(?i)(ProgramData\\|Users\\Public\\|Users\\[^\\]+\\(AppData|Downloads|Desktop|Documents)\\|\$Recycle\.Bin\\|Temp\\|Tmp\\)') { return 'user' }
    return 'other'
}

function Get-SdSigner([string]$Path) {
    # the embedded Authenticode signature (176B). Windows' catalog-signed files cannot be checked from the PE: those
    # come back 'unknown', never 'not signed' as a fault
    try {
        $s = Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop
        $subj = ''; if ($s.SignerCertificate) { $subj = [string]$s.SignerCertificate.Subject }
        $cn = ''; $m = [regex]::Match($subj, 'CN=("[^"]+"|[^,]+)'); if ($m.Success) { $cn = $m.Groups[1].Value.Trim('"') }
        switch ([string]$s.Status) {
            'Valid' { if ($subj -match 'O=Microsoft Corporation') { return @{ Kind = 'ms'; Who = 'Microsoft' } }; return @{ Kind = 'signed'; Who = $cn } }
            'NotSigned' { return @{ Kind = 'none'; Who = '' } }
            'HashMismatch' { return @{ Kind = 'broken'; Who = $cn } }
            default { return @{ Kind = 'unknown'; Who = '' } }
        }
    } catch { return @{ Kind = 'unknown'; Who = '' } }
}

function Get-SdFileFacts($Ctx, [string]$Path) {
    # cached per path: Exists, Place, Created, Company, Sig (Kind/Who), FolderNew
    if (-not $Path) { return @{ Exists = $false; Place = 'other'; Path = '' } }
    if ($Ctx.Facts.ContainsKey($Path)) { return $Ctx.Facts[$Path] }
    Step-SdTick $Ctx   # 289: a signature check can take a second
    $f = @{ Path = $Path; Exists = $false; Place = (Get-SdPlace $Ctx $Path); Created = $null; Company = ''; Sig = @{ Kind = 'unknown'; Who = '' }; FolderCreated = $null; IsDir = $false }
    if ($f.Place -ne 'away') {
        try {
            $it = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
            $f.Exists = $true; $f.IsDir = $it.PSIsContainer
            $f.Created = $it.CreationTime
            if (-not $f.IsDir) {
                try { $f.Company = [string]$it.VersionInfo.CompanyName } catch { }
                # Windows' own files are catalog-signed (not checkable here): skip the slow check for them
                if (-not ($f.Place -eq 'windows' -and $f.Company -match 'Microsoft')) { $f.Sig = Get-SdSigner $Path }
                # 277: a catalog-signed file (Microsoft's in Program Files, WHQL drivers from Intel, Realtek, NVIDIA)
                # reads NotSigned from the PE. Under Windows or Program Files with a company name: 'unknown', no point
                if ($f.Sig.Kind -eq 'none' -and $f.Company.Trim() -and ($f.Place -eq 'windows' -or $f.Place -eq 'programs')) { $f.Sig = @{ Kind = 'unknown'; Who = '' } }
            }
            try { $f.FolderCreated = (Get-Item -LiteralPath (Split-Path -Parent $Path) -Force).CreationTime } catch { }
        } catch { }
    }
    $Ctx.Facts[$Path] = $f
    return $f
}

# 228A: who counts as an ordinary user (by SID): Everyone, Authenticated Users, Users, Interactive
$SdUserSids = @('S-1-1-0', 'S-1-5-11', 'S-1-5-32-545', 'S-1-5-4')

function Test-SdAclGrants($Acl, [int64]$Mask) {
    # an Allow entry for an ordinary user that applies to this object itself and holds any right in $Mask
    foreach ($r in $Acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
        if ([string]$r.AccessControlType -ne 'Allow') { continue }
        if ($r.PropagationFlags -band [Security.AccessControl.PropagationFlags]::InheritOnly) { continue }
        if ([string]$r.IdentityReference.Value -notin $SdUserSids) { continue }
        if (([int64][int]$r.FileSystemRights -band $Mask) -ne 0) { return $true }
    }
    return $false
}

function Test-SdUserCanChange($Ctx, [string]$File) {
    # 228A: can an ordinary user change or replace this file? From the NTFS access lists on the target disk: write,
    # append, delete, change-permissions or take-ownership on the file (or generic write/all), or delete-children on
    # its folder. Creating NEW files in the folder does not count: ProgramData lets Users do that in every folder, and
    # it does not touch the file that starts. $null when the lists cannot be read.
    $f = Get-SdFileFacts $Ctx $File
    if ($f.ContainsKey('UserCanChange')) { return $f.UserCanChange }
    $res = $null
    try {
        $fa = Get-Acl -LiteralPath $File -ErrorAction Stop
        $da = Get-Acl -LiteralPath (Split-Path -Parent $File) -ErrorAction Stop
        # file: WriteData 0x2, AppendData 0x4, Delete 0x10000, WriteDAC 0x40000, WriteOwner 0x80000, GENERIC_ALL, GENERIC_WRITE
        # folder: DeleteSubdirectoriesAndFiles 0x40, GENERIC_ALL, GENERIC_WRITE
        $res = (Test-SdAclGrants $fa 0x500D0006) -or (Test-SdAclGrants $da 0x50000040)
    } catch { $res = $null }
    $f.UserCanChange = $res
    return $res
}

function Get-SdInstallDate($Ctx) {
    # 229A: when this Windows was installed (SOFTWARE ...\Windows NT\CurrentVersion InstallTime, else InstallDate)
    if ($Ctx.ContainsKey('InstallDate')) { return $Ctx.InstallDate }
    $d = $null
    $sw = Get-SdHive $Ctx $Ctx.Software
    if ($sw) {
        $k = Get-IhKey $sw 'Microsoft\Windows NT\CurrentVersion'
        if ($k) {
            $it = Get-IhValue $sw $k 'InstallTime'
            if ($it) { try { $d = [DateTime]::FromFileTimeUtc([int64]$it).ToLocalTime() } catch { } }
            if (-not $d) { $id = Get-IhValue $sw $k 'InstallDate'; if ($id) { try { $d = [DateTime]::new(1970, 1, 1, 0, 0, 0, 'Utc').AddSeconds([double]$id).ToLocalTime() } catch { } } }
        }
    }
    $Ctx.InstallDate = $d
    return $d
}

function Add-SdNewReason($Ctx, $E, [datetime]$When, [string]$Text) {
    # 229A: "New" (1 point) unless it was made within 2 days of this Windows' install: then a 0-point note
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $inst = Get-SdInstallDate $Ctx
    if ($inst -and [Math]::Abs(($When - $inst).TotalDays) -le 2) { Add-SdReason $E 0 ('Made when this Windows was installed (' + $inst.ToString('d MMM yyyy', $inv) + ').') }
    else { Add-SdReason $E 1 ($Text + $When.ToString('d MMM yyyy', $inv) + '.') }
}

$script:SdNative = $null
function Get-SdResourceText([string]$File, [int]$Id) {
    # 242A: a text from a Windows file's string table (its .mui beside it is found by Windows), via SHLoadIndirectString.
    # Reflection emit, no C# compiler (the PE has none). '' when it fails.
    try {
        if (-not $script:SdNative) {
            $ex = [AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq 'IanitorSdNative' } | Select-Object -First 1
            if ($ex) { $script:SdNative = $ex.GetType('IanitorSdNative') }
            else {
                $ab = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly((New-Object System.Reflection.AssemblyName 'IanitorSdNative'), [System.Reflection.Emit.AssemblyBuilderAccess]::Run)
                $tb = $ab.DefineDynamicModule('IanitorSdNative').DefineType('IanitorSdNative', 'Public, Class, Sealed')
                $ctor = [System.Runtime.InteropServices.DllImportAttribute].GetConstructor([Type[]]@([string]))
                $fCs = [System.Runtime.InteropServices.DllImportAttribute].GetField('CharSet')
                $m = $tb.DefineMethod('SHLoadIndirectString', [System.Reflection.MethodAttributes]'Public, Static, PinvokeImpl', [int], [Type[]]@([string], [Text.StringBuilder], [uint32], [IntPtr]))
                $m.SetCustomAttribute((New-Object System.Reflection.Emit.CustomAttributeBuilder($ctor, [object[]]@('shlwapi.dll'), [System.Reflection.FieldInfo[]]@($fCs), [object[]]@([System.Runtime.InteropServices.CharSet]::Unicode))))
                $script:SdNative = $tb.CreateType()
            }
        }
        $sb = New-Object Text.StringBuilder 512
        $hr = $script:SdNative::SHLoadIndirectString(('@' + $File + ',' + $Id), $sb, [uint32]512, [IntPtr]::Zero)
        if ($hr -eq 0) { return $sb.ToString().Trim() }
    } catch { }
    return ''
}

function Get-SdIndirectText($Ctx, [string]$Text) {
    # 242A: '$(@%SystemRoot%\system32\x.dll,-600)' or '@x.dll,-600' -> that text, read from the file on the target
    # Windows (never the PE's own copy); fallback 'a Windows file (x.dll)'. Plain text comes back as it is.
    $t = $Text.Trim()
    $m = [regex]::Match($t, '^(?:\$\()?@([^,]+),\s*(-?\d+)\)?$')
    if (-not $m.Success) { return $Text }
    if ($Ctx.Texts.ContainsKey($t)) { return $Ctx.Texts[$t] }
    $out = ''
    $file = Resolve-SdExe $Ctx $m.Groups[1].Value $null
    if ($file -and $file.StartsWith($Ctx.Root, [StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $file -PathType Leaf)) {
        $out = Get-SdResourceText $file ([int]$m.Groups[2].Value)
    }
    if (-not $out) { $leaf = ''; try { $leaf = [IO.Path]::GetFileName($m.Groups[1].Value) } catch { }; $out = 'a Windows file (' + $leaf + ')' }
    $Ctx.Texts[$t] = $out
    return $out
}

function Get-SdComFile($Ctx, [string]$ClassId) {
    # 240A: a COM handler's file: SOFTWARE Classes\CLSID\{id}\InprocServer32 (then LocalServer32, then the 32-bit
    # view), as a path on the target disk; '' when the class is not registered
    $id = $ClassId.Trim()
    if (-not $id) { return '' }
    if ($Ctx.Com.ContainsKey($id)) { return $Ctx.Com[$id] }
    $out = ''
    $sw = Get-SdHive $Ctx $Ctx.Software
    if ($sw) {
        # the two CLSID keys hold thousands of classes: list each ONCE per scan into a name -> key index
        if (-not $Ctx.ContainsKey('ClsidIdx')) {
            $Ctx.ClsidIdx = @()
            foreach ($base in @('Classes\CLSID', 'Wow6432Node\Classes\CLSID')) {
                $idx = @{}
                $bk = Get-IhKey $sw $base
                if ($bk) { foreach ($sk in (Get-IhSubkeys $sw $bk)) { $idx[$sk.Name.ToLowerInvariant()] = $sk.Off; Step-SdTick $Ctx } }
                $Ctx.ClsidIdx += , $idx
            }
        }
        foreach ($idx in $Ctx.ClsidIdx) {
            $ck = $idx[$id.ToLowerInvariant()]
            if (-not $ck) { continue }
            foreach ($srv in @('InprocServer32', 'LocalServer32')) {
                $k = Get-IhKey $sw $srv $ck
                if (-not $k) { continue }
                $v = [string](Get-IhValue $sw $k '')
                if ($v) { $out = (Split-SdCommand $Ctx $v $null).Exe; break }
            }
            if ($out) { break }
        }
    }
    $Ctx.Com[$id] = $out
    return $out
}

# ---------------------------------------------------------------- reasons and the mark -------------------------------

function New-SdEntry([string]$Cat, [string]$Where, [string]$Name, [string]$Command) {
    return [pscustomobject]@{
        Id = 0; Cat = $Cat; Where = $Where; Name = $Name; Command = $Command; File = ''; Mark = 'fine'; Score = 0
        Reasons = New-Object System.Collections.ArrayList; Notes = New-Object System.Collections.ArrayList
        Action = @{ Kind = 'none' }; Done = ''; Advice = ''
    }
}

function Add-SdReason($E, [int]$Points, [string]$Text) {
    # Points 0 = a neutral fact (shown, not counted); the score itself is never shown (182A)
    $E.Score += $Points
    if ($Points -gt 0) { [void]$E.Reasons.Add($Text) } else { [void]$E.Notes.Add($Text) }
}

function Add-SdFileReasons($Ctx, $E, [string]$File, [string]$CmdArgs) {
    # the generic facts of 184A about the file an entry starts
    $E.File = $File
    $leaf = ''; try { $leaf = [IO.Path]::GetFileName($File) } catch { }
    $f = Get-SdFileFacts $Ctx $File
    if ($f.Place -eq 'away') { Add-SdReason $E 0 ('On another drive (' + $File.Substring(0, [Math]::Min(3, $File.Length)) + '), not checked from here.'); return }
    if (-not $f.Exists) {
        Add-SdReason $E 1 'The file it starts is not there (perhaps left over from an uninstall). Turning it off is harmless.'
    } else {
        switch ($f.Place) {
            'user' {
                # 228A: ProgramData and Public are shared folders; the point only when ordinary users can change the file
                $relU = Get-SdRel $Ctx $File
                if ($relU -match '^(?i)(ProgramData|Users\\Public)\\') {
                    $inU = $(if ($relU -match '^(?i)ProgramData\\') { 'ProgramData' } else { 'the Public folder' })
                    $canU = Test-SdUserCanChange $Ctx $File
                    if ($canU -eq $false) { Add-SdReason $E 0 ('In ' + $inU + ', where only admins can change or replace it.') }
                    elseif ($canU) { Add-SdReason $E 1 ('In ' + $inU + ', where ordinary users can change or replace it.') }
                    else { Add-SdReason $E 1 ('In ' + $inU + ', a shared folder. Ianitor could not read who can change the file.') }
                } else {
                    Add-SdReason $E 1 'In a folder that any program can write to (AppData, Temp, Downloads), without admin rights.'
                }
            }
            'windows' { Add-SdReason $E 0 'In the Windows folder.' }
            'programs' { Add-SdReason $E 0 'In Program Files.' }
        }
        $dateNew = $null
        if ($f.Created -and $f.Created -gt (Get-Date).AddDays(-$SdNewDays)) { $dateNew = $f.Created }
        elseif ($f.FolderCreated -and $f.Place -eq 'user' -and $f.FolderCreated -gt (Get-Date).AddDays(-$SdNewDays)) { $dateNew = $f.FolderCreated }
        if ($dateNew) { Add-SdNewReason $Ctx $E $dateNew 'New: the file or its folder appeared on ' }
        $sig = $f.Sig
        switch ($sig.Kind) {
            'ms' { Add-SdReason $E -2 'Signed by Microsoft.' }
            'signed' { Add-SdReason $E -1 ('Signed by ' + $sig.Who + '.') }
            'broken' { Add-SdReason $E 3 'Its signature is broken: the file was changed after it was signed.' }
            'none' {
                if ($f.Place -eq 'windows') { Add-SdReason $E 0 'Not signed inside the file. Windows keeps most of its signatures in a separate list that this tool cannot read here.' }
                else { Add-SdReason $E 1 'Not signed: the maker is not proven.' }
            }
            default {
                if ($f.Place -eq 'windows' -and $f.Company -match 'Microsoft') { Add-SdReason $E 0 'A Windows file by its details (its signature is in a catalog that cannot be checked from here).' }
                else { Add-SdReason $E 0 'The signature could not be checked from here (this is not a fault).' }
            }
        }
        if ($f.Company -and $f.Sig.Kind -ne 'ms' -and -not ($f.Place -eq 'windows' -and $f.Company -match 'Microsoft')) { Add-SdReason $E 0 ('Made by (from the file details): ' + $f.Company + '.') }
        # 241A: scripts never carry file details, so "no maker" is not held against them
        $isScript = $false; try { $isScript = ([IO.Path]::GetExtension($File).ToLowerInvariant() -in $SdScriptExt) } catch { }
        # 277: a maker in the file details plus a signature we cannot check (catalog) is a normal driver, no point
        if ($f.Place -eq 'windows' -and -not $isScript -and -not ([string]$f.Company).Trim() -and $f.Sig.Kind -in 'none', 'unknown') {
            Add-SdReason $E 1 'In the Windows folder, with no maker in its file details and no signature.'
        }
    }
    if ($leaf) {
        $low = $leaf.ToLowerInvariant()
        if ($low -in $SdCoreNames -and $f.Place -ne 'windows') { Add-SdReason $E 3 ('Has the name of a core Windows program (' + $leaf + ') but is not in the Windows folder.') }
        if ($low -match '\.(pdf|doc|docx|xls|xlsx|jpg|jpeg|png|txt|mp3|mp4|zip)\.(exe|scr|com|pif|bat|cmd|vbs|js)$') { Add-SdReason $E 3 'Has a double extension (looks like a document, is a program).' }
        # Windows' and installed programs' own short names (dnsrslvr.dll) are not "random"
        if ($f.Place -notin 'windows', 'programs') {
            $dirLeaf = ''; try { $dirLeaf = Split-Path -Leaf (Split-Path -Parent $File) } catch { }
            if (Test-SdRandomName $leaf) { Add-SdReason $E 1 'Its name looks random or machine-made.' }
            elseif ($dirLeaf -and (Test-SdRandomName $dirLeaf)) { Add-SdReason $E 1 ('Its folder name (' + $dirLeaf + ') looks random or machine-made.') }
        }
        $ext = [IO.Path]::GetExtension($low)
        if ($ext -in $SdScriptExt) { Add-SdReason $E 1 ('A script (' + $ext + '), not a program.') }
    }
    Add-SdArgReasons $E $CmdArgs
}

function Add-SdArgReasons($E, [string]$CmdArgs) {
    if (-not $CmdArgs) { return }
    $a = $CmdArgs
    if ($a -match '(?i)(^|\s)-(e|en|enc|enco|encod|encode|encoded|encodedc|encodedcommand)\s+[A-Za-z0-9+/=]{16,}') { Add-SdReason $E 3 'Runs a hidden (encoded) PowerShell command.' }
    elseif ($a -match '(?i)(iex|invoke-expression|downloadstring|downloadfile|invoke-webrequest|frombase64string)') { Add-SdReason $E 2 'Downloads or builds code while it starts.' }
    if ($a -match '(?i)(^|\s)-w(indowstyle)?\s+hidden') { Add-SdReason $E 1 'Asks for a hidden window.' }
    if ($a -match '(?i)(https?|ftp)://') { Add-SdReason $E 2 'Has a web address in its command line.' }
    if ($a -match '(?i)(javascript|vbscript):') { Add-SdReason $E 3 'Runs script code given in its command line.' }
    if ($a -match '(?i)scrobj\.dll|/i:') { Add-SdReason $E 2 'Uses regsvr32 to run a script.' }
}

function Set-SdMark($E) {
    # 182A: three marks; the number stays hidden
    if ($E.Score -ge 3) { $E.Mark = 'bad' } elseif ($E.Score -ge 1) { $E.Mark = 'look' } else { $E.Mark = 'fine' }
    if ($E.Mark -eq 'fine' -and -not $E.Reasons.Count -and -not $E.Notes.Count) { [void]$E.Notes.Add('Nothing unusual found.') }
}

function Get-SdMarkText([string]$Mark) {
    switch ($Mark) { 'bad' { 'Suspicious' } 'look' { 'Look at this' } default { 'Looks fine' } }
}

# ---------------------------------------------------------------- the readers ----------------------------------------

function Add-SdCommandEntry($Ctx, $List, [string]$Cat, [string]$Where, [string]$Name, [string]$Cmd, $User, $Action) {
    $e = New-SdEntry $Cat $Where $Name $Cmd
    if ($Cmd) {
        $sc = Split-SdCommand $Ctx $Cmd $User
        Add-SdFileReasons $Ctx $e $sc.File $sc.Args
    } else { Add-SdReason $e 1 'Empty command.' }
    $e.Action = $Action
    Set-SdMark $e
    [void]$List.Add($e)
    return $e
}

function Read-SdRunKeys($Ctx, $List) {
    $hives = @(@{ File = $Ctx.Software; Prefix = ''; User = $null; Who = 'all users' })
    foreach ($u in $Ctx.Users) { $hives += @{ File = $u.Hive; Prefix = 'Software\'; User = $u; Who = $u.Label } }
    foreach ($hv in $hives) {
        $h = Get-SdHive $Ctx $hv.File; if (-not $h) { continue }
        foreach ($rk in $SdRunKeys) {
            if ($hv.User -and $rk.Key -like 'Wow6432Node*') { continue }
            $kp = $hv.Prefix + $rk.Key
            $k = Get-IhKey $h $kp; if (-not $k) { continue }
            foreach ($v in (Get-IhValues $h $k)) {
                Step-SdTick $Ctx
                if ($v.Type -notin 1, 2) { continue }
                $cmd = ConvertFrom-IhData $v.Type $v.Data
                $nm = $(if ($v.Name) { $v.Name } else { '(Default)' })
                $act = @{ Kind = 'regvalue'; Hive = $hv.File; Key = $kp; Value = $v.Name; Text = ('switch this ' + $rk.Label + ' entry off (a copy is kept so Undo can put it back)') }
                $e = Add-SdCommandEntry $Ctx $List 'Run keys (programs started at sign-in)' ($rk.Label + ', ' + $hv.Who) $nm $cmd $hv.User $act
                if ($nm.StartsWith('!') -or $nm.StartsWith('*')) { Add-SdReason $e 0 'The name starts with ! or *, so it also runs in Safe mode.' }
            }
        }
        # RunOnceEx: one subkey per step, values are the commands
        $kp = $hv.Prefix + $SdRunOnceEx
        $k = Get-IhKey $h $kp
        if ($k) {
            foreach ($s in (Get-IhSubkeys $h $k)) {
                Step-SdTick $Ctx
                foreach ($v in (Get-IhValues $h $s.Off)) {
                    if ($v.Type -notin 1, 2 -or -not $v.Name) { continue }
                    $act = @{ Kind = 'regvalue'; Hive = $hv.File; Key = ($kp + '\' + $s.Name); Value = $v.Name; Text = 'switch this RunOnceEx entry off (a copy is kept so Undo can put it back)' }
                    [void](Add-SdCommandEntry $Ctx $List 'Run keys (programs started at sign-in)' ('RunOnceEx ' + $s.Name + ', ' + $hv.Who) $v.Name (ConvertFrom-IhData $v.Type $v.Data) $hv.User $act)
                }
            }
        }
    }
}

function Read-SdStartupFolders($Ctx, $List) {
    $folders = @()
    $common = Join-Path $Ctx.Root 'ProgramData\Microsoft\Windows\Start Menu\Programs\StartUp'
    $sw = Get-SdHive $Ctx $Ctx.Software
    if ($sw) {
        foreach ($kp in @('Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders', 'Microsoft\Windows\CurrentVersion\Explorer\Shell Folders')) {
            $k = Get-IhKey $sw $kp
            if ($k) { $v = Get-IhValue $sw $k 'Common Startup'; if ($v) { $p = Expand-SdPath $Ctx $v $null; if ($p -and $p -ne $common) { $folders += @{ Dir = $p; Who = 'all users'; User = $null; Moved = $true } } } }
        }
    }
    $folders += @{ Dir = $common; Who = 'all users'; User = $null; Moved = $false }
    foreach ($u in $Ctx.Users) {
        $def = Join-Path $u.Home 'AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup'
        $h = Get-SdHive $Ctx $u.Hive
        if ($h) {
            $k = Get-IhKey $h 'Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'
            if ($k) { $v = Get-IhValue $h $k 'Startup'; if ($v) { $p = Expand-SdPath $Ctx $v $u; if ($p -and $p -ne $def) { $folders += @{ Dir = $p; Who = $u.Label; User = $u; Moved = $true } } } }
        }
        $folders += @{ Dir = $def; Who = $u.Label; User = $u; Moved = $false }
    }
    $seen = @{}
    foreach ($fd in $folders) {
        if ($seen.ContainsKey($fd.Dir.ToLowerInvariant())) { continue }; $seen[$fd.Dir.ToLowerInvariant()] = 1
        if (-not (Test-Path -LiteralPath $fd.Dir)) { continue }
        foreach ($fi in @(Get-ChildItem -LiteralPath $fd.Dir -File -Force -ErrorAction SilentlyContinue)) {
            Step-SdTick $Ctx
            if ($fi.Name -ieq 'desktop.ini') { continue }
            $e = New-SdEntry 'Startup folders' ('Startup folder, ' + $fd.Who) $fi.Name $fi.FullName
            if ($fd.Moved) { Add-SdReason $e 1 'The startup folder was moved to another place in the registry.' }
            if ($fi.Extension -ieq '.lnk') {
                $l = Read-SdLnk $fi.FullName
                if ($l -and $l.Target) {
                    $e.Command = $l.Target + $(if ($l.Args) { ' ' + $l.Args } else { '' })
                    $sc = Split-SdCommand $Ctx ('"' + $l.Target + '" ' + $l.Args) $fd.User
                    Add-SdFileReasons $Ctx $e $sc.File $sc.Args
                    Add-SdReason $e 0 ('A shortcut: ' + $fi.FullName)
                } else { Add-SdReason $e 1 'A shortcut whose target could not be read.' }
            } else {
                Add-SdFileReasons $Ctx $e $fi.FullName ''
            }
            $e.Action = @{ Kind = 'file'; Path = $fi.FullName; Text = 'move this file from the startup folder to the quarantine (Undo puts it back)' }
            Set-SdMark $e; [void]$List.Add($e)
        }
    }
}

function Read-SdServices($Ctx, $List, [scriptblock]$Progress) {
    $h = Get-SdHive $Ctx $Ctx.System; if (-not $h) { return }
    $sel = Get-IhKey $h 'Select'
    $cs = 1; if ($sel) { $c = Get-IhValue $h $sel 'Current'; if ($c) { $cs = [int]$c } }
    $Ctx.Cs = $cs
    $csName = ('ControlSet{0:D3}' -f $cs)
    $sk = Get-IhKey $h ($csName + '\Services'); if (-not $sk) { [void]$Ctx.Notes.Add('No services list found in the SYSTEM registry.'); return }
    $subs = Get-IhSubkeys $h $sk
    $i = 0
    foreach ($s in $subs) {
        $i++; if ($Progress -and ($i % 40) -eq 0) { & $Progress ('Services and drivers: ' + $i + ' of ' + $subs.Count) } else { Step-SdTick $Ctx }
        $vm = Get-IhValueMap $h $s.Off
        if (-not $vm.Contains('Start') -or -not $vm.Contains('Type')) { continue }
        $start = [int]$vm['Start']; $type = [int]$vm['Type']
        if ($start -gt 2) { continue }                                   # only what starts by itself
        $drv = ($type -band 0x3) -ne 0
        $img = [string]$vm['ImagePath']
        if (-not $img -and $drv) { $img = 'System32\drivers\' + $s.Name + '.sys' }
        if (-not $img) { continue }
        $file = ''; $argv = ''
        if ($drv) { $file = Expand-SdPath $Ctx $img $null }
        else { $sc = Split-SdCommand $Ctx $img $null; $file = $sc.File; $argv = $sc.Args }
        # svchost services: the real code is the ServiceDll
        if ([IO.Path]::GetFileName($file) -ieq 'svchost.exe') {
            $dll = $null
            $pk = Get-IhKey $h 'Parameters' $s.Off
            if ($pk) { $dll = Get-IhValue $h $pk 'ServiceDll' }
            if (-not $dll -and $vm.Contains('ServiceDll')) { $dll = $vm['ServiceDll'] }
            if ($dll) { $file = Expand-SdPath $Ctx ([string]$dll) $null; $argv = '' }
        }
        $dn = [string]$vm['DisplayName']; if (-not $dn -or $dn.StartsWith('@')) { $dn = $s.Name } else { $dn = $dn + ' (' + $s.Name + ')' }
        $startText = switch ($start) { 0 { 'at boot (driver)' } 1 { 'with the system (driver)' } default { $(if ($vm['DelayedAutostart'] -eq 1) { 'automatic, delayed' } else { 'automatic' }) } }
        $kindText = $(if ($drv) { 'Driver' } else { 'Service' })
        $e = New-SdEntry 'Services and drivers' ($kindText + ', starts ' + $startText) $dn $img
        Add-SdFileReasons $Ctx $e $file $argv
        $kt = Get-IhKeyTime $h $s.Off
        if ($kt -and $kt -gt (Get-Date).AddDays(-$SdNewDays) -and (($e.Reasons + $e.Notes) -join ' ') -notmatch 'New:|Made when this Windows was installed') { Add-SdReason $e 0 ('Its settings changed on ' + $kt.ToString('d MMM yyyy', [Globalization.CultureInfo]::InvariantCulture) + '.') }
        $e.Action = @{ Kind = 'service'; Hive = $Ctx.System; Key = ($csName + '\Services\' + $s.Name); Old = $start; Boot = ($start -le 1)
                       Text = $(if ($start -le 1) { 'set this driver to Disabled. You can undo it' } else { 'set this service to Disabled. You can undo it' }) }
        Set-SdMark $e; [void]$List.Add($e)
    }
}

function Read-SdTasks($Ctx, $List, [scriptblock]$Progress) {
    $dir = Join-Path $Ctx.Root 'Windows\System32\Tasks'
    if (-not (Test-Path -LiteralPath $dir)) { return }
    $sw = Get-SdHive $Ctx $Ctx.Software
    $tree = $null; if ($sw) { $tree = Get-IhKey $sw ($SdTaskCache + '\Tree') }
    $files = @(Get-ChildItem -LiteralPath $dir -File -Recurse -Force -ErrorAction SilentlyContinue)
    $i = 0; $seenPaths = @{}
    foreach ($fi in $files) {
        $i++; if ($Progress -and ($i % 25) -eq 0) { & $Progress ('Scheduled tasks: ' + $i + ' of ' + $files.Count) } else { Step-SdTick $Ctx }
        $rel = $fi.FullName.Substring($dir.Length).TrimStart('\')
        $seenPaths[('\' + $rel).ToLowerInvariant()] = 1
        $x = $null
        try { $x = [xml]([IO.File]::ReadAllText($fi.FullName)) } catch { }
        $e = New-SdEntry 'Scheduled tasks' ('Task \' + $rel) $fi.Name ''
        $guid = $null
        if ($tree) { $tk = Get-IhKey $sw $rel $tree; if ($tk) { $guid = Get-IhValue $sw $tk 'Id' } }
        $e.Action = @{ Kind = 'task'; Path = $fi.FullName; Rel = $rel; Guid = $guid; Hive = $Ctx.Software
                       Text = 'move the task file to the quarantine and take the task out of the Task Scheduler''s registry (Undo puts both back)' }
        if (-not $x) { Add-SdReason $e 1 'The task file could not be read as a task.'; Set-SdMark $e; [void]$List.Add($e); continue }
        $enabled = $x.SelectSingleNode("//*[local-name()='Settings']/*[local-name()='Enabled']")
        if ($enabled -and $enabled.InnerText -eq 'false') { continue }   # already off
        $execs = @($x.SelectNodes("//*[local-name()='Actions']/*[local-name()='Exec']"))
        $com = @($x.SelectNodes("//*[local-name()='Actions']/*[local-name()='ComHandler']"))
        if (-not $execs.Count) {
            if ($com.Count) {
                $e.Command = 'COM handler ' + $com[0].InnerText.Trim()
                # 240A: the handler's file from the offline registry, checked like any other file
                $cid = $com[0].SelectSingleNode("*[local-name()='ClassId']")
                $comFile = $(if ($cid) { Get-SdComFile $Ctx ([string]$cid.InnerText) } else { '' })
                if ($comFile) { Add-SdReason $e 0 'Runs a COM handler (a component, not a program); the file below is the one it loads.'; Add-SdFileReasons $Ctx $e $comFile '' }
                else { Add-SdReason $e 0 'Runs a COM handler (a component, not a program); its file is not registered in this Windows.' }
            }
            else { continue }
        } else {
            $ex = $execs[0]
            $cmd = [string]$ex.SelectSingleNode("*[local-name()='Command']").InnerText
            $an = $ex.SelectSingleNode("*[local-name()='Arguments']"); $argv = $(if ($an) { [string]$an.InnerText } else { '' })
            $e.Command = ($cmd + ' ' + $argv).Trim()
            $sc = Split-SdCommand $Ctx ('"' + $cmd.Trim('"') + '" ' + $argv) $null
            Add-SdFileReasons $Ctx $e $sc.File $sc.Args
            if ($execs.Count -gt 1) { Add-SdReason $e 0 ('Has ' + $execs.Count + ' actions; the first is shown.') }
        }
        $trig = @()
        if ($x.SelectSingleNode("//*[local-name()='Triggers']/*[local-name()='LogonTrigger']")) { $trig += 'at sign-in' }
        if ($x.SelectSingleNode("//*[local-name()='Triggers']/*[local-name()='BootTrigger']")) { $trig += 'at start-up' }
        $rep = $x.SelectSingleNode("//*[local-name()='Triggers']//*[local-name()='Repetition']/*[local-name()='Interval']")
        if ($rep) {
            $mins = $null; $m = [regex]::Match($rep.InnerText, '^PT?(?:(\d+)H)?(?:(\d+)M)?')
            if ($m.Success) { $mins = 0; if ($m.Groups[1].Value) { $mins += 60 * [int]$m.Groups[1].Value }; if ($m.Groups[2].Value) { $mins += [int]$m.Groups[2].Value } }
            if ($mins -and $mins -le 15) { Add-SdReason $e 1 ('Repeats every ' + $mins + ' minutes.') } elseif ($mins) { $trig += ('every ' + $mins + ' minutes') }
        }
        if ($trig.Count) { Add-SdReason $e 0 ('Runs ' + ($trig -join ', ') + '.') }
        $hid = $x.SelectSingleNode("//*[local-name()='Settings']/*[local-name()='Hidden']")
        if ($hid -and $hid.InnerText -eq 'true') {
            # 240A: hidden counts only when the file it starts is not a Windows file by its details in the Windows folder
            $hf = $(if ($e.File) { Get-SdFileFacts $Ctx $e.File } else { $null })
            # a host program (powershell, cmd, rundll32 ...) left as "the file" means the real payload is a command line:
            # that is not a Windows component, so hidden still counts
            $hostRun = ($e.File -and ([IO.Path]::GetFileName($e.File).ToLowerInvariant() -in $SdHostExe))
            if ($hf -and $hf.Exists -and -not $hf.IsDir -and -not $hostRun -and $hf.Place -eq 'windows' -and $hf.Company -match 'Microsoft') { Add-SdReason $e 0 'Marked hidden in the Task Scheduler (common for Windows'' own tasks).' }
            else { Add-SdReason $e 1 'Marked hidden in the Task Scheduler.' }
        }
        $au = $x.SelectSingleNode("//*[local-name()='RegistrationInfo']/*[local-name()='Author']")
        if ($au -and $au.InnerText) { Add-SdReason $e 0 ('Author: ' + (Get-SdIndirectText $Ctx ([string]$au.InnerText)) + '.') }
        if ($tree -and -not $guid) { Add-SdReason $e 0 'Not registered in the Task Scheduler''s registry (it is possible that it does not run).' }
        Set-SdMark $e; [void]$List.Add($e)
    }
    # tasks the registry knows but whose file is gone
    if ($sw) {
        $tk = Get-IhKey $sw ($SdTaskCache + '\Tasks')
        if ($tk) {
            foreach ($g in (Get-IhSubkeys $sw $tk)) {
                Step-SdTick $Ctx
                $p = [string](Get-IhValue $sw $g.Off 'Path')
                if (-not $p -or $seenPaths.ContainsKey($p.ToLowerInvariant())) { continue }
                $e = New-SdEntry 'Scheduled tasks' ('Task ' + $p) ([IO.Path]::GetFileName($p)) ('registry only: ' + $g.Name)
                Add-SdReason $e 1 'Listed in the Task Scheduler''s registry, but its task file is missing (left over, or hidden on purpose).'
                $e.Action = @{ Kind = 'none' }
                Set-SdMark $e; [void]$List.Add($e)
            }
        }
    }
}

function Test-SdDefaultWinlogon($Ctx, [string]$Name, [string]$Val) {
    $v = $Val.Trim().TrimEnd(',').Trim().ToLowerInvariant()
    $sys = ($Ctx.SysLetter + ':\windows\system32\').ToLowerInvariant()
    if ($Name -eq 'Shell') { return $v -in 'explorer.exe', ($Ctx.SysLetter.ToLowerInvariant() + ':\windows\explorer.exe'), '%systemroot%\explorer.exe', '%windir%\explorer.exe' }
    return $v -in 'userinit.exe', ($sys + 'userinit.exe'), '%systemroot%\system32\userinit.exe', '%windir%\system32\userinit.exe'
}

function Read-SdWinlogon($Ctx, $List) {
    $sw = Get-SdHive $Ctx $Ctx.Software
    if ($sw) {
        $k = Get-IhKey $sw $SdWinlogon
        if ($k) {
            foreach ($n in @('Shell', 'Userinit')) {
                $val = Get-IhValue $sw $k $n
                if ($null -eq $val) { continue }
                $def = $(if ($n -eq 'Shell') { 'explorer.exe' } else { $Ctx.SysLetter + ':\Windows\system32\userinit.exe,' })
                $e = New-SdEntry 'Sign-in settings (Winlogon)' ('Winlogon ' + $n + ', all users') $n ([string]$val)
                if (Test-SdDefaultWinlogon $Ctx $n ([string]$val)) { Add-SdReason $e 0 ('Windows'' normal value (' + $def + ').') }
                else {
                    Add-SdReason $e 3 ('Not Windows'' normal value. Normal is: ' + $def + '. Anything added here starts at every sign-in.')
                    foreach ($part in @(([string]$val) -split ',' | Where-Object { $_.Trim() })) {
                        if (Test-SdDefaultWinlogon $Ctx $n $part) { continue }
                        $sc = Split-SdCommand $Ctx $part $null
                        $f = Get-SdFileFacts $Ctx $sc.File
                        Add-SdReason $e 0 ('Also starts: ' + $sc.File + $(if (-not $f.Exists) { ' (not there)' } else { '' }))
                        if ($f.Exists -and $f.Place -eq 'user') { Add-SdReason $e 1 'That file lives in a user or temporary folder.' }
                    }
                    $e.Action = @{ Kind = 'setvalues'; Hive = $Ctx.Software; Ops = @(@{ Key = $SdWinlogon; Value = $n; Type = 'String'; Data = $def }); Text = ('set ' + $n + ' back to Windows'' normal value ' + $def + ' (Undo sets the old one back)') }
                }
                Set-SdMark $e; [void]$List.Add($e)
            }
            $nk = Get-IhKey $sw 'Notify' $k
            if ($nk) {
                foreach ($s in (Get-IhSubkeys $sw $nk)) {
                    Step-SdTick $Ctx
                    $dll = [string](Get-IhValue $sw $s.Off 'DllName')
                    $e = New-SdEntry 'Sign-in settings (Winlogon)' 'Winlogon Notify, all users' $s.Name $dll
                    Add-SdReason $e 1 'An old type of sign-in add-on. Windows 10 and 11 ignore it.'
                    if ($dll) { Add-SdFileReasons $Ctx $e (Expand-SdPath $Ctx $dll $null) '' }
                    Set-SdMark $e; [void]$List.Add($e)
                }
            }
        }
    }
    foreach ($u in $Ctx.Users) {
        $h = Get-SdHive $Ctx $u.Hive; if (-not $h) { continue }
        $kp = 'Software\' + $SdWinlogon
        $k = Get-IhKey $h $kp; if (-not $k) { continue }
        foreach ($n in @('Shell', 'Userinit')) {
            $val = Get-IhValue $h $k $n
            if (-not $val) { continue }
            $act = @{ Kind = 'regvalue'; Hive = $u.Hive; Key = $kp; Value = $n; Text = ('switch this per-user ' + $n + ' off (a copy is kept so Undo can put it back); the normal all-users value is used again') }
            $e = Add-SdCommandEntry $Ctx $List 'Sign-in settings (Winlogon)' ('Winlogon ' + $n + ', ' + $u.Label) $n ([string]$val) $u $act
            Add-SdReason $e 3 ('A per-user ' + $n + ' replaces Windows'' own ' + $n + ' at this user''s sign-in; Windows does not set one.')
            Set-SdMark $e
        }
    }
}

function Read-SdIfeo($Ctx, $List) {
    $sw = Get-SdHive $Ctx $Ctx.Software; if (-not $sw) { return }
    foreach ($base in $SdIfeo) {
        $k = Get-IhKey $sw $base; if (-not $k) { continue }
        foreach ($s in (Get-IhSubkeys $sw $k)) {
            Step-SdTick $Ctx
            $dbg = Get-IhValue $sw $s.Off 'Debugger'
            if (-not $dbg) { continue }
            $act = @{ Kind = 'regvalue'; Hive = $Ctx.Software; Key = ($base + '\' + $s.Name); Value = 'Debugger'; Text = 'switch this Debugger value off (a copy is kept so Undo can put it back); the program then starts normally' }
            $e = Add-SdCommandEntry $Ctx $List 'Program hijacks (IFEO: a program replaced by another)' ('Starting ' + $s.Name + ' runs this instead') $s.Name ([string]$dbg) $null $act
            Add-SdReason $e 2 ('Whenever ' + $s.Name + ' is started, Windows starts this program instead (a "Debugger" setting).')
            if ($s.Name.ToLowerInvariant() -in $SdEaseExe) { Add-SdReason $e 2 ($s.Name + ' is an Ease of Access program that can be started from the sign-in screen, without a password.') }
            Set-SdMark $e
        }
    }
    $k = Get-IhKey $sw $SdSilentExit
    if ($k) {
        foreach ($s in (Get-IhSubkeys $sw $k)) {
            Step-SdTick $Ctx
            $mp = Get-IhValue $sw $s.Off 'MonitorProcess'
            if (-not $mp) { continue }
            $act = @{ Kind = 'regvalue'; Hive = $Ctx.Software; Key = ($SdSilentExit + '\' + $s.Name); Value = 'MonitorProcess'; Text = 'switch this MonitorProcess value off (a copy is kept so Undo can put it back)' }
            $e = Add-SdCommandEntry $Ctx $List 'Program hijacks (IFEO: a program replaced by another)' ('When ' + $s.Name + ' closes, this starts') $s.Name ([string]$mp) $null $act
            Add-SdReason $e 2 ('Starts this program whenever ' + $s.Name + ' closes (SilentProcessExit).')
            Set-SdMark $e
        }
    }
}

function Read-SdAppInit($Ctx, $List) {
    $sw = Get-SdHive $Ctx $Ctx.Software; if (-not $sw) { return }
    foreach ($kp in $SdAppInit) {
        $k = Get-IhKey $sw $kp; if (-not $k) { continue }
        $dlls = [string](Get-IhValue $sw $k 'AppInit_DLLs')
        if (-not $dlls.Trim()) { continue }
        $load = Get-IhValue $sw $k 'LoadAppInit_DLLs'
        $e = New-SdEntry 'AppInit DLLs (code loaded into other programs)' $(if ($kp -like 'Wow*') { 'AppInit_DLLs (32-bit programs)' } else { 'AppInit_DLLs' }) 'AppInit_DLLs' $dlls
        if ($load -eq 1) { Add-SdReason $e 2 'Switched on: these DLLs are loaded into every program that shows a window.' }
        else { Add-SdReason $e 1 'Set, but switched off (LoadAppInit_DLLs is 0).' }
        Add-SdReason $e 0 'Windows 8 and later do not load AppInit DLLs when Secure Boot is on.'
        foreach ($d in @($dlls -split '[ ,]' | Where-Object { $_ })) {
            Step-SdTick $Ctx
            $p = Expand-SdPath $Ctx $d $null
            if ($p -notmatch '\\') { $p = Join-Path $Ctx.Root ('Windows\System32\' + $p) }
            $sub = New-SdEntry 'x' '' '' ''
            Add-SdFileReasons $Ctx $sub $p ''
            foreach ($r in $sub.Reasons) { Add-SdReason $e 1 ([IO.Path]::GetFileName($p) + ': ' + $r) }
            if (-not $e.File) { $e.File = $p }
        }
        $e.Action = @{ Kind = 'setvalues'; Hive = $Ctx.Software; Ops = @(@{ Key = $kp; Value = 'AppInit_DLLs'; Type = 'String'; Data = '' }, @{ Key = $kp; Value = 'LoadAppInit_DLLs'; Type = 'DWord'; Data = 0 })
                       Text = 'empty AppInit_DLLs and switch it off (Undo sets both back)' }
        Set-SdMark $e; [void]$List.Add($e)
    }
}

# ---------------------------------------------------------------- browsers -------------------------------------------

function Read-SdJson([string]$Path) {
    try { return ([IO.File]::ReadAllText($Path) | ConvertFrom-Json) } catch { return $null }
}

function Get-SdProp($Obj, [string]$Name) {
    if ($null -eq $Obj) { return $null }
    $p = $Obj.PSObject.Properties[$Name]; if ($p) { return $p.Value }; return $null
}

function Test-SdKnownSearch([string]$Url) {
    if (-not $Url) { return $true }
    $m = [regex]::Match($Url, '^(?i)[a-z]+://([^/:]+)'); if (-not $m.Success) { return $false }
    $host_ = $m.Groups[1].Value.ToLowerInvariant()
    foreach ($k in $SdKnownSearch) { if ($host_.Contains($k)) { return $true } }
    return $false
}

function Get-SdExtName([string]$Dir, $Manifest) {
    $n = [string](Get-SdProp $Manifest 'name')
    $m = [regex]::Match($n, '^__MSG_(.+)__$')
    if ($m.Success) {
        $loc = [string](Get-SdProp $Manifest 'default_locale'); if (-not $loc) { $loc = 'en' }
        foreach ($l in @($loc, 'en', 'en_US')) {
            $mf = Join-Path $Dir ('_locales\' + $l + '\messages.json')
            if (-not (Test-Path -LiteralPath $mf)) { continue }
            $j = Read-SdJson $mf
            if ($j) { foreach ($p in $j.PSObject.Properties) { if ($p.Name -ieq $m.Groups[1].Value) { return [string]$p.Value.message } } }
        }
    }
    return $n
}

function Read-SdChromium($Ctx, $List, $Forced) {
    $kinds = @(@{ Name = 'Chrome'; Rel = 'AppData\Local\Google\Chrome\User Data' }, @{ Name = 'Edge'; Rel = 'AppData\Local\Microsoft\Edge\User Data' })
    foreach ($u in $Ctx.Users) {
        foreach ($br in $kinds) {
            $ud = Join-Path $u.Home $br.Rel
            if (-not (Test-Path -LiteralPath $ud)) { continue }
            foreach ($pd in @(Get-ChildItem -LiteralPath $ud -Directory -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq 'Default' -or $_.Name -like 'Profile *' })) {
                Step-SdTick $Ctx
                $who = $br.Name + ', ' + $u.Label + ', profile ' + $pd.Name
                $prefs = Read-SdJson (Join-Path $pd.FullName 'Preferences')
                $sec = Read-SdJson (Join-Path $pd.FullName 'Secure Preferences')
                $settings = @{}
                foreach ($src in @($prefs, $sec)) {
                    $s = Get-SdProp (Get-SdProp $src 'extensions') 'settings'
                    if ($s) { foreach ($p in $s.PSObject.Properties) { $settings[$p.Name] = $p.Value } }
                }
                # extensions: the folders on disk, with what the preferences say about each
                $ed = Join-Path $pd.FullName 'Extensions'
                $ids = @{}
                foreach ($x in @(Get-ChildItem -LiteralPath $ed -Directory -Force -ErrorAction SilentlyContinue)) { $ids[$x.Name] = $x.FullName }
                foreach ($id in $settings.Keys) {
                    $st = $settings[$id]; $loc = Get-SdProp $st 'location'
                    if ($loc -in 5, 10) { continue }                               # built into the browser
                    if (-not $ids.ContainsKey($id)) { $pth = [string](Get-SdProp $st 'path'); if ($pth -and [IO.Path]::IsPathRooted($pth)) { $ids[$id] = (Expand-SdPath $Ctx $pth $u) } }
                }
                foreach ($id in $ids.Keys) {
                    Step-SdTick $Ctx
                    $dir = $ids[$id]
                    $verDir = $dir
                    $vers = @(Get-ChildItem -LiteralPath $dir -Directory -Force -ErrorAction SilentlyContinue | Sort-Object Name)
                    if ($vers.Count) { $verDir = $vers[-1].FullName }
                    $man = Read-SdJson (Join-Path $verDir 'manifest.json')
                    $st = $null; if ($settings.ContainsKey($id)) { $st = $settings[$id] }
                    if (-not $man) { $man = Get-SdProp $st 'manifest' }
                    $loc = Get-SdProp $st 'location'
                    if ($loc -in 5, 10) { continue }
                    $name = Get-SdExtName $verDir $man; if (-not $name) { $name = $id }
                    $e = New-SdEntry 'Browsers (add-ons and settings)' ($who + ', extension') $name ('extension ' + $id)
                    $e.File = $dir
                    $upd = [string](Get-SdProp $man 'update_url')
                    $store = $false; foreach ($su in $SdStoreUrls) { if ($upd -like ('*' + $su + '*')) { $store = $true } }
                    if ((Get-SdProp $st 'from_webstore') -eq $true) { $store = $true }
                    if ($loc -eq 4) { Add-SdReason $e 2 'Loaded unpacked from a folder (developer mode), not installed from a store.' }
                    elseif (-not $store) { Add-SdReason $e 2 'Not from the Chrome Web Store or Edge Add-ons (its update address points elsewhere, or it has none).' }
                    else { Add-SdReason $e 0 'From the browser''s own store.' }
                    $perms = @()
                    foreach ($pn in @('permissions', 'host_permissions', 'optional_permissions')) { $pv = Get-SdProp $man $pn; if ($pv) { $perms += @($pv | ForEach-Object { [string]$_ }) } }
                    $cs = Get-SdProp $man 'content_scripts'; if ($cs) { foreach ($c in @($cs)) { $mm = Get-SdProp $c 'matches'; if ($mm) { $perms += @($mm | ForEach-Object { [string]$_ }) } } }
                    if ($perms | Where-Object { $_ -in '<all_urls>', '*://*/*', 'http://*/*', 'https://*/*' }) { Add-SdReason $e 1 'Can read and change every website you visit.' }
                    if ($perms -contains 'proxy') { Add-SdReason $e 1 'Can change the browser''s proxy (where your web traffic goes).' }
                    if ($perms -contains 'management') { Add-SdReason $e 1 'Can manage (turn off or remove) other extensions.' }
                    if ($Forced.ContainsKey($id)) { Add-SdReason $e 2 ('Forced on by a policy (' + $Forced[$id] + '); it cannot be removed in the browser.') }
                    if ((Get-SdProp $st 'state') -eq 0 -or (Get-SdProp $st 'disable_reasons')) { Add-SdReason $e 0 'Turned off in the browser.' }
                    try { $ct = (Get-Item -LiteralPath $dir -Force).CreationTime; if ($ct -gt (Get-Date).AddDays(-$SdNewDays)) { Add-SdNewReason $Ctx $e $ct 'New: installed on ' } } catch { }
                    $e.Action = @{ Kind = 'folder'; Path = $dir; Text = 'move this extension''s folder to the quarantine (Undo puts it back); the browser then drops it' }
                    $e.Advice = 'If a policy forces it on, turn off the policy entry too, or the browser installs it again.'
                    Set-SdMark $e; [void]$List.Add($e)
                }
                # search engine and start pages
                $dsp = Get-SdProp (Get-SdProp $prefs 'default_search_provider_data') 'template_url_data'
                if ($dsp) {
                    $url = [string](Get-SdProp $dsp 'url'); $sn = [string](Get-SdProp $dsp 'short_name')
                    $e = New-SdEntry 'Browsers (add-ons and settings)' ($who + ', search engine') $(if ($sn) { $sn } else { 'Search engine' }) $url
                    if (Test-SdKnownSearch $url) { Add-SdReason $e 0 'A well-known search engine.' } else { Add-SdReason $e 2 'Not one of the well-known search engines.' }
                    $e.Advice = 'Change it in the browser: Settings, Search engine (or Settings, Reset settings).'
                    Set-SdMark $e; [void]$List.Add($e)
                }
                $hp = [string](Get-SdProp $prefs 'homepage')
                $urls = @(); $ses = Get-SdProp $prefs 'session'
                if ((Get-SdProp $ses 'restore_on_startup') -eq 4) { $urls = @(Get-SdProp $ses 'startup_urls' | ForEach-Object { [string]$_ }) }
                if ($hp -and (Get-SdProp $prefs 'homepage_is_newtabpage') -ne $true) { $urls = @($hp) + $urls }
                foreach ($su in @($urls | Where-Object { $_ } | Select-Object -Unique)) {
                    $e = New-SdEntry 'Browsers (add-ons and settings)' ($who + ', start page') $su $su
                    if (Test-SdKnownSearch $su) { Add-SdReason $e 0 'A well-known search site.' } else { Add-SdReason $e 1 'Opens when the browser starts. Check that you chose it.' }
                    $e.Advice = 'Change it in the browser: Settings, On start-up (or Settings, Reset settings).'
                    Set-SdMark $e; [void]$List.Add($e)
                }
            }
        }
    }
}

function Read-SdFirefoxPrefs([string]$File) {
    $m = @{}
    if (-not (Test-Path -LiteralPath $File)) { return $m }
    foreach ($ln in [IO.File]::ReadAllLines($File)) {
        $r = [regex]::Match($ln, '^\s*user_pref\("([^"]+)",\s*(.+)\);\s*$')
        if ($r.Success) { $m[$r.Groups[1].Value] = $r.Groups[2].Value.Trim().Trim('"') }
    }
    return $m
}

function Read-SdFirefox($Ctx, $List) {
    foreach ($u in $Ctx.Users) {
        $pr = Join-Path $u.Home 'AppData\Roaming\Mozilla\Firefox\Profiles'
        foreach ($pd in @(Get-ChildItem -LiteralPath $pr -Directory -Force -ErrorAction SilentlyContinue)) {
            $who = 'Firefox, ' + $u.Label + ', profile ' + $pd.Name
            $j = Read-SdJson (Join-Path $pd.FullName 'extensions.json')
            foreach ($a in @(Get-SdProp $j 'addons')) {
                Step-SdTick $Ctx
                if (-not $a -or (Get-SdProp $a 'type') -ne 'extension') { continue }
                $loc = [string](Get-SdProp $a 'location')
                if ($loc -like 'app-system*' -or $loc -eq 'app-builtin') { continue }
                $name = [string](Get-SdProp (Get-SdProp $a 'defaultLocale') 'name'); $id = [string](Get-SdProp $a 'id')
                if (-not $name) { $name = $id }
                $e = New-SdEntry 'Browsers (add-ons and settings)' ($who + ', extension') $name ('extension ' + $id)
                $path = Expand-SdPath $Ctx ([string](Get-SdProp $a 'path')) $u
                $e.File = $path
                $src = [string](Get-SdProp $a 'sourceURI')
                if ($src -match '^https://(addons\.mozilla\.org|addons\.cdn\.mozilla\.net)/') { Add-SdReason $e 0 'From addons.mozilla.org.' }
                else { Add-SdReason $e 1 'Not installed from addons.mozilla.org (installed by a program, or from a file).' }
                if ($loc -ne 'app-profile') { Add-SdReason $e 1 ('Installed from outside the profile (' + $loc + '), usually by another program.') }
                $origins = @(Get-SdProp (Get-SdProp $a 'userPermissions') 'origins') + @(Get-SdProp (Get-SdProp $a 'optionalPermissions') 'origins')
                if ($origins | Where-Object { $_ -in '<all_urls>', '*://*/*' }) { Add-SdReason $e 1 'Can read and change every website you visit.' }
                if ((Get-SdProp $a 'active') -eq $false) { Add-SdReason $e 0 'Turned off in Firefox.' }
                $it = Get-SdProp $a 'installDate'
                if ($it) { try { $d = [DateTime]::new(1970, 1, 1, 0, 0, 0, 'Utc').AddMilliseconds([double]$it).ToLocalTime(); if ($d -gt (Get-Date).AddDays(-$SdNewDays)) { Add-SdNewReason $Ctx $e $d 'New: installed on ' } } catch { } }
                if ($path -and (Test-Path -LiteralPath $path -PathType Leaf)) { $e.Action = @{ Kind = 'file'; Path = $path; Text = 'move this extension file to the quarantine (Undo puts it back); Firefox then drops it' } }
                elseif ($path -and (Test-Path -LiteralPath $path)) { $e.Action = @{ Kind = 'folder'; Path = $path; Text = 'move this extension''s folder to the quarantine (Undo puts it back)' } }
                Set-SdMark $e; [void]$List.Add($e)
            }
            $p = Read-SdFirefoxPrefs (Join-Path $pd.FullName 'prefs.js')
            $hp = $p['browser.startup.homepage']
            if ($hp -and $hp -notmatch '^(about:|chrome://|moz-extension://)') {
                foreach ($su in ($hp -split '\|')) {
                    $e = New-SdEntry 'Browsers (add-ons and settings)' ($who + ', start page') $su $su
                    if (Test-SdKnownSearch $su) { Add-SdReason $e 0 'A well-known search site.' } else { Add-SdReason $e 1 'Opens when Firefox starts. Check that you chose it.' }
                    $e.Advice = 'Change it in Firefox: Settings, Home (or Help, More troubleshooting information, Refresh Firefox).'
                    Set-SdMark $e; [void]$List.Add($e)
                }
            }
            $pt = $p['network.proxy.type']
            if ($pt -in '1', '2') {
                $val = $(if ($pt -eq '2') { 'PAC file ' + $p['network.proxy.autoconfig_url'] } else { [string]$p['network.proxy.http'] + ':' + [string]$p['network.proxy.http_port'] })
                $e = New-SdEntry 'Proxy and hosts' ($who + ', proxy') 'Firefox proxy' $val
                Add-SdReason $e 2 'Firefox sends web traffic through a proxy set in its own settings. Fine in some companies; adware uses this to watch or change pages.'
                $e.Advice = 'Change it in Firefox: Settings, Network settings.'
                Set-SdMark $e; [void]$List.Add($e)
            }
        }
    }
    foreach ($pf in @('Program Files\Mozilla Firefox\distribution\policies.json', 'Program Files (x86)\Mozilla Firefox\distribution\policies.json')) {
        $f = Join-Path $Ctx.Root $pf
        if (-not (Test-Path -LiteralPath $f)) { continue }
        $j = Read-SdJson $f
        $names = @(); $pol = Get-SdProp $j 'policies'; if ($pol) { $names = @($pol.PSObject.Properties | ForEach-Object { $_.Name }) }
        $e = New-SdEntry 'Browsers (add-ons and settings)' 'Firefox policies file, all users' 'policies.json' $f
        Add-SdReason $e 1 ('A policies file sets Firefox settings that cannot be changed in Firefox: ' + $(if ($names.Count) { $names -join ', ' } else { 'not readable' }) + '. Normal in a company, unusual on a home PC.')
        $es = Get-SdProp $pol 'ExtensionSettings'
        if ($es) { foreach ($p in $es.PSObject.Properties) { $iu = [string](Get-SdProp $p.Value 'install_url'); if ($iu -and $iu -notmatch '^https://addons\.mozilla\.org/') { Add-SdReason $e 2 ('Installs an extension from outside addons.mozilla.org: ' + $iu) } } }
        $e.File = $f
        $e.Action = @{ Kind = 'file'; Path = $f; Text = 'move policies.json to the quarantine (Undo puts it back); Firefox then follows its own settings' }
        Set-SdMark $e; [void]$List.Add($e)
    }
}

function Read-SdPolicies($Ctx, $List) {
    # browser policies under Software\Policies (machine and every user); returns forced extension ids -> where
    $forced = @{}
    $hives = @(@{ File = $Ctx.Software; Prefix = ''; Who = 'all users' })
    foreach ($u in $Ctx.Users) { $hives += @{ File = $u.Hive; Prefix = 'Software\'; Who = $u.Label } }
    foreach ($hv in $hives) {
        $h = Get-SdHive $Ctx $hv.File; if (-not $h) { continue }
        foreach ($pr in $SdPolicyRoots) {
            $kp = $hv.Prefix + $pr.Key
            $k = Get-IhKey $h $kp; if (-not $k) { continue }
            $who = $pr.Browser + ' policy, ' + $hv.Who
            foreach ($v in (Get-IhValues $h $k)) {
                Step-SdTick $Ctx
                $val = ConvertFrom-IhData $v.Type $v.Data
                $e = New-SdEntry 'Browsers (add-ons and settings)' $who $v.Name ([string]$val)
                if ($v.Name -match '(?i)^(Proxy|ProxyServer|ProxyPacUrl|ProxyMode|ProxySettings)$') { Add-SdReason $e 2 'A policy sets the browser''s proxy (where web traffic goes).' }
                elseif ($v.Name -match '(?i)(Homepage|NewTabPage|RestoreOnStartup|DefaultSearchProvider|SearchEngines)') {
                    if ($v.Name -match '(?i)URL$' -and -not (Test-SdKnownSearch ([string]$val))) { Add-SdReason $e 2 'A policy sets the start page or search engine to a site that is not a well-known search engine.' }
                    else { Add-SdReason $e 1 'A policy sets the start page or search engine; it cannot be changed in the browser.' }
                } else { Add-SdReason $e 1 'A browser policy: normal in a company, unusual on a home PC.' }
                $e.Action = @{ Kind = 'regvalue'; Hive = $hv.File; Key = $kp; Value = $v.Name; Text = 'switch this policy value off (a copy is kept so Undo can put it back)' }
                Set-SdMark $e; [void]$List.Add($e)
            }
            foreach ($s in (Get-IhSubkeys $h $k)) {
                $isForce = $s.Name -in 'ExtensionInstallForcelist', 'ExtensionInstallAllowlist', 'ExtensionInstallWhitelist'
                foreach ($v in (Get-IhValues $h $s.Off)) {
                    Step-SdTick $Ctx
                    $val = [string](ConvertFrom-IhData $v.Type $v.Data)
                    $e = New-SdEntry 'Browsers (add-ons and settings)' ($who + ', ' + $s.Name) ($s.Name + ' ' + $v.Name) $val
                    if ($s.Name -eq 'ExtensionInstallForcelist') {
                        $parts = $val -split ';', 2; $id = $parts[0].Trim()
                        $e.Name = 'Forced extension ' + $id
                        if ($id) { $forced[$id] = $who }
                        $store = $true; if ($parts.Count -gt 1 -and $parts[1]) { $store = $false; foreach ($su in $SdStoreUrls) { if ($parts[1] -like ('*' + $su + '*')) { $store = $true } } }
                        Add-SdReason $e 2 'Forces an extension on; it cannot be removed in the browser.'
                        if (-not $store) { Add-SdReason $e 2 'From outside the browser''s store.' }
                    } elseif (-not $isForce -and $s.Name -match '(?i)(RestoreOnStartupURLs|NewTabPage)') {
                        if (Test-SdKnownSearch $val) { Add-SdReason $e 1 'A policy sets a start page.' } else { Add-SdReason $e 2 'A policy sets a start page that is not a well-known search site.' }
                    } else { Add-SdReason $e 1 'A browser policy list: normal in a company, unusual on a home PC.' }
                    $e.Action = @{ Kind = 'regvalue'; Hive = $hv.File; Key = ($kp + '\' + $s.Name); Value = $v.Name; Text = 'switch this policy value off (a copy is kept so Undo can put it back)' }
                    Set-SdMark $e; [void]$List.Add($e)
                }
            }
        }
    }
    return $forced
}

function Read-SdProxyHosts($Ctx, $List) {
    foreach ($u in $Ctx.Users) {
        Step-SdTick $Ctx
        $h = Get-SdHive $Ctx $u.Hive; if (-not $h) { continue }
        $kp = 'Software\' + $SdInetSettings
        $k = Get-IhKey $h $kp; if (-not $k) { continue }
        $en = Get-IhValue $h $k 'ProxyEnable'; $srv = [string](Get-IhValue $h $k 'ProxyServer'); $pac = [string](Get-IhValue $h $k 'AutoConfigURL')
        if ($en -eq 1 -and $srv) {
            $e = New-SdEntry 'Proxy and hosts' ('Windows proxy, ' + $u.Label) 'Proxy server' $srv
            Add-SdReason $e 2 'Web traffic goes through a proxy. Fine in some companies; adware uses this to watch or change pages.'
            if ($srv -match '^(?i)(127\.|localhost|\[?::1)') { Add-SdReason $e 0 'The proxy is a program on this PC itself (some security and developer tools do this too).' }
            $e.Action = @{ Kind = 'setvalues'; Hive = $u.Hive; Ops = @(@{ Key = $kp; Value = 'ProxyEnable'; Type = 'DWord'; Data = 0 }); Text = 'switch the proxy off (Undo switches it on again)' }
            Set-SdMark $e; [void]$List.Add($e)
        }
        if ($pac) {
            $e = New-SdEntry 'Proxy and hosts' ('Windows proxy script, ' + $u.Label) 'Proxy script (PAC)' $pac
            Add-SdReason $e 2 'A proxy script decides where web traffic goes. Fine in some companies; adware uses this.'
            $e.Action = @{ Kind = 'regvalue'; Hive = $u.Hive; Key = $kp; Value = 'AutoConfigURL'; Text = 'switch the proxy script setting off (a copy is kept so Undo can put it back)' }
            Set-SdMark $e; [void]$List.Add($e)
        }
    }
    $hf = Join-Path $Ctx.Root 'Windows\System32\drivers\etc\hosts'
    if (Test-Path -LiteralPath $hf) {
        $lines = @(); try { $lines = @([IO.File]::ReadAllLines($hf) | ForEach-Object { ($_ -replace '#.*$', '').Trim() } | Where-Object { $_ }) } catch { }
        $extra = @($lines | Where-Object { $_ -notmatch '^(127\.0\.0\.1|::1)\s+localhost\s*$' })
        if ($extra.Count) {
            $redir = @($extra | Where-Object { $_ -notmatch '^(0\.0\.0\.0|127\.0\.0\.1|::1|::)\s' })
            $e = New-SdEntry 'Proxy and hosts' 'hosts file' 'hosts' ($extra.Count.ToString() + ' line(s): ' + (($extra | Select-Object -First 3) -join '; ') + $(if ($extra.Count -gt 3) { '; ...' } else { '' }))
            $e.File = $hf
            if ($redir.Count) { Add-SdReason $e 2 ('Sends ' + $redir.Count + ' web name(s) to another address than the real one.') }
            else { Add-SdReason $e 0 'Only blocks names (sends them nowhere), as ad blockers do.' }
            $e.Advice = 'Open the hosts file to check the lines (Show in folder). A clean hosts file has no active lines.'
            Set-SdMark $e; [void]$List.Add($e)
        }
    }
}

# ---------------------------------------------------------------- the whole scan -------------------------------------

function Invoke-SdScan($Ctx, [scriptblock]$Progress) {
    # returns the entry list (each with a running Id); notes about the reading are in $Ctx.Notes
    $list = New-Object System.Collections.ArrayList
    $Ctx.Progress = $Progress; $Ctx.TickAt = [Environment]::TickCount   # 289: Step-SdTick in every reader loop
    $Ctx.Hives = @{}; $Ctx.Facts = @{}; $Ctx.Notes.Clear(); $Ctx.Com = @{}; $Ctx.Texts = @{}; $Ctx.Remove('InstallDate'); $Ctx.Remove('ClsidIdx')
    $Ctx.Users = Get-SdUsers $Ctx
    $sw = Get-SdHive $Ctx $Ctx.Software
    if ($sw) {
        # the drive letter Windows itself used (paths in the registry say C:\...); on this disk it may be another one
        $k = Get-IhKey $sw 'Microsoft\Windows\CurrentVersion'
        if ($k) { $pf = [string](Get-IhValue $sw $k 'ProgramFilesDir'); if ($pf -match '^([A-Za-z]):') { $Ctx.SysLetter = $Matches[1].ToUpperInvariant() } }
    }
    $steps = @(
        @{ T = 'Run keys (programs started at sign-in)'; S = { Read-SdRunKeys $Ctx $list } }
        @{ T = 'Startup folders'; S = { Read-SdStartupFolders $Ctx $list } }
        @{ T = 'Sign-in settings (Winlogon)'; S = { Read-SdWinlogon $Ctx $list } }
        @{ T = 'Program hijacks (IFEO: a program replaced by another)'; S = { Read-SdIfeo $Ctx $list } }
        @{ T = 'AppInit DLLs (code loaded into other programs)'; S = { Read-SdAppInit $Ctx $list } }
        @{ T = 'Services and drivers'; S = { Read-SdServices $Ctx $list $Progress } }
        @{ T = 'Scheduled tasks'; S = { Read-SdTasks $Ctx $list $Progress } }
        @{ T = 'Browsers (add-ons and settings)'; S = { $f = Read-SdPolicies $Ctx $list; Read-SdChromium $Ctx $list $f; Read-SdFirefox $Ctx $list } }
        @{ T = 'Proxy and hosts'; S = { Read-SdProxyHosts $Ctx $list } }
    )
    foreach ($st in $steps) {
        if ($Progress) { & $Progress ('Reading: ' + $st.T + '...') }
        try { & $st.S } catch { [void]$Ctx.Notes.Add(($st.T + ': could not be read completely (' + $_.Exception.Message + ').')) }
    }
    $i = 0; foreach ($e in $list) { $i++; $e.Id = $i }
    # free the hive bytes (a SOFTWARE hive can be 100 MB)
    $Ctx.Hives = @{}; $Ctx.Progress = $null; [gc]::Collect()
    return , $list
}

function Format-SdEntryText($E) {
    $t = @(('[' + (Get-SdMarkText $E.Mark) + '] ' + $E.Cat + ' | ' + $E.Where + ' | ' + $E.Name))
    if ($E.Command) { $t += ('    Starts: ' + $E.Command) }
    if ($E.File -and $E.File -ne $E.Command) { $t += ('    File:   ' + $E.File) }
    foreach ($r in $E.Reasons) { $t += ('    - ' + $r) }
    foreach ($n in $E.Notes) { $t += ('    . ' + $n) }
    if ($E.Done) { $t += ('    Done: ' + $E.Done) }
    return $t
}

# ---------------------------------------------------------------- Turn off and Undo ----------------------------------

function Get-SdUndoRoot([string]$Root) { return (Join-Path (Get-IqRoot $Root) $SdUndoFolder) }

function Open-SdHiveWrite($Ctx, [string]$HiveFile) {
    # mounts the target hive with Windows' own reg load (PE, admin) and returns @{ Base = RegistryKey; Name; Test }.
    # Test mode: a key under HKCU instead (the fake tree's copy of that hive). Backs the hive up once per session first.
    $rel = Get-SdRel $Ctx $HiveFile
    $h = $null; try { $h = Open-IhHive $HiveFile } catch { }
    if ($h -and $h.Dirty) { throw ('Windows did not close the registry file ' + $rel + ' properly (crash, power loss or Fast startup), so Turn off is blocked for it. Start Windows once, shut it down completely, then press Read again.') }
    if (-not $Ctx.Backed.ContainsKey($HiveFile)) {
        $bdir = Join-Path (Get-SdUndoRoot $Ctx.Root) ('hive-backups\' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + ($rel -replace '[\\:]', '_'))
        New-Item -ItemType Directory -Force -Path $bdir | Out-Null
        foreach ($ext in @('', '.LOG1', '.LOG2')) { if (Test-Path -LiteralPath ($HiveFile + $ext)) { Copy-Item -LiteralPath ($HiveFile + $ext) -Destination $bdir -Force -ErrorAction Stop } }
        $Ctx.Backed[$HiveFile] = $bdir
    }
    if ($Ctx.TestRegRoot) {
        $sub = $Ctx.TestRegRoot + '\' + ($rel -replace '[\\:]', '_')
        $k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($sub)
        return @{ Base = $k; Name = $sub; Test = $true }
    }
    # 268: the shared helpers (IanitorCommon.ps1): a stale HKLM\IanitorSD from a killed run is unloaded first
    $name = 'IanitorSD'
    Mount-IanitorHive -Name $name -File $HiveFile
    $base = $null
    try { $base = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($name, $true) } catch { }
    if (-not $base) {
        $null = Dismount-IanitorHive $name
        throw 'The registry file could not be opened for changes. Nothing was changed.'
    }
    return @{ Base = $base; Name = $name; Test = $false }
}

$SdStuckText = 'A registry file of this Windows is still open. Do not remove the disk yet. Restart this rescue system (IanitorPE) first.'

function Close-SdHiveWrite($Ctx, $M) {
    # 268: when the unload fails, $Ctx.HiveStuck is set; the caller tells the user and does not report plain success
    try { $M.Base.Close() } catch { }
    if ($M.Test) {
        if ($Ctx.TestFail -contains 'unload') { $Ctx.HiveStuck = $true }   # test only: act as if the unload failed
        return
    }
    if (-not (Dismount-IanitorHive $M.Name)) { $Ctx.HiveStuck = $true }
}

function ConvertTo-SdSaved($Kind, $Data) {
    # a registry value as JSON-safe data (binary as base64)
    if ($Kind -eq 'Binary' -or $Kind -eq 'None' -or $Kind -eq 'Unknown') { return [Convert]::ToBase64String([byte[]]$Data) }
    if ($Kind -eq 'MultiString') { return @($Data) }
    return $Data
}

function ConvertFrom-SdSaved($Kind, $Data) {
    switch ([string]$Kind) {
        'Binary' { return , [Convert]::FromBase64String([string]$Data) }
        'None' { return , [Convert]::FromBase64String([string]$Data) }
        'MultiString' { return , [string[]]@($Data) }
        'DWord' { return [int]$Data }
        'QWord' { return [long]$Data }
        default { return [string]$Data }
    }
}

function Save-SdKeyTree($Key) {
    # a registry key with its values and subkeys as plain data (for Undo of a deleted task registration)
    $vals = @()
    foreach ($n in $Key.GetValueNames()) {
        $kind = [string]$Key.GetValueKind($n)
        $vals += [ordered]@{ Name = $n; Kind = $kind; Data = (ConvertTo-SdSaved $kind $Key.GetValue($n, $null, 'DoNotExpandEnvironmentNames')) }
    }
    $subs = @()
    foreach ($s in $Key.GetSubKeyNames()) { $sk = $Key.OpenSubKey($s); try { $subs += [ordered]@{ Name = $s; Tree = (Save-SdKeyTree $sk) } } finally { $sk.Close() } }
    return [ordered]@{ Vals = $vals; Subs = $subs }
}

function Restore-SdKeyTree($Parent, [string]$Name, $Tree) {
    $k = $Parent.CreateSubKey($Name)
    try {
        foreach ($v in @($Tree.Vals)) { if ($v) { $k.SetValue([string]$v.Name, (ConvertFrom-SdSaved $v.Kind $v.Data), [Microsoft.Win32.RegistryValueKind]([string]$v.Kind)) } }
        foreach ($s in @($Tree.Subs)) { if ($s) { Restore-SdKeyTree $k ([string]$s.Name) $s.Tree } }
    } finally { $k.Close() }
}

function Restore-SdRegPrior($Base, $Recs, [switch]$Force, $Prior) {
    # puts each record's old state back, in the order given. Records: 'delkey' (the key existed: Tree), 'addkey' (the
    # key was not there), 'del' / 'set' (a value: Had, Kind, Data). Without -Force it refuses to overwrite what came
    # back since (Undo); -Force is the rollback of our own half-done step. $Prior (a List): gets the state each step
    # replaced, so a half-done restore can itself be taken back.
    foreach ($o in @($Recs)) {
        if (-not $o) { continue }
        $leaf = Split-Path -Leaf $o.Key
        if ($o.Op -eq 'delkey' -or $o.Op -eq 'addkey') {
            $pk = $Base.CreateSubKey((Split-Path -Parent $o.Key))
            try {
                $chk = $pk.OpenSubKey($leaf)
                if ($chk) {
                    if ($o.Op -eq 'delkey' -and -not $Force) { $chk.Close(); throw ('the key exists again: ' + $o.Key) }
                    $tree = $null; try { $tree = Save-SdKeyTree $chk } finally { $chk.Close() }
                    $pk.DeleteSubKeyTree($leaf)
                    if ($null -ne $Prior) { $Prior.Add([ordered]@{ Op = 'delkey'; Key = $o.Key; Tree = $tree }) }
                } elseif ($null -ne $Prior -and $o.Op -eq 'delkey') { $Prior.Add([ordered]@{ Op = 'addkey'; Key = $o.Key }) }
                if ($o.Op -eq 'delkey') { Restore-SdKeyTree $pk $leaf $o.Tree }
            } finally { $pk.Close() }
            continue
        }
        $k = $Base.CreateSubKey($o.Key)
        try {
            $has = $k.GetValueNames() -contains $o.Value
            if ($null -ne $Prior) {
                $p = [ordered]@{ Op = 'set'; Key = $o.Key; Value = $o.Value; Had = $has; Kind = ''; Data = $null }
                if ($has) { $p.Kind = [string]$k.GetValueKind($o.Value); $p.Data = ConvertTo-SdSaved $p.Kind $k.GetValue($o.Value, $null, 'DoNotExpandEnvironmentNames') }
            }
            if ($o.Had) {
                if ($o.Op -eq 'del' -and $has -and -not $Force) { throw ('a value with this name exists again: ' + $o.Value) }
                $k.SetValue($o.Value, (ConvertFrom-SdSaved $o.Kind $o.Data), [Microsoft.Win32.RegistryValueKind]([string]$o.Kind))
            } elseif ($has) { $k.DeleteValue($o.Value) }
            if ($null -ne $Prior) { $Prior.Add($p) }
        } finally { $k.Close() }
    }
}

function Invoke-SdRegChange($Ctx, [string]$HiveFile, $Ops) {
    # $Ops: @{ Op = 'del' | 'set' | 'delkey'; Key; Value; Type; Data }. Returns the old state of each, for Undo.
    # 257: all or nothing. When a step fails, the steps already done are taken back before the error is thrown; when
    # even that fails, their old state is left in $Ctx.PartialReg so the caller can still write an Undo record.
    $Ctx.PartialReg = $null
    $m = Open-SdHiveWrite $Ctx $HiveFile
    $old = New-Object System.Collections.Generic.List[object]
    try {
        try {
            $n = 0
            foreach ($o in $Ops) {
                $n++
                if ($Ctx.TestRegRoot -and $Ctx.TestFail -contains ('op' + $n)) { throw ('test: step ' + $n + ' failed') }
                if ($o.Op -eq 'delkey') {
                    $parentPath = Split-Path -Parent $o.Key; $leaf = Split-Path -Leaf $o.Key
                    $pk = $m.Base.OpenSubKey($parentPath, $true); if (-not $pk) { continue }
                    try {
                        $k = $pk.OpenSubKey($leaf); if (-not $k) { continue }
                        $tree = $null; try { $tree = Save-SdKeyTree $k } finally { $k.Close() }
                        $pk.DeleteSubKeyTree($leaf)
                        $old.Add([ordered]@{ Op = 'delkey'; Key = $o.Key; Tree = $tree })
                    } finally { $pk.Close() }
                    continue
                }
                $k = $m.Base.OpenSubKey($o.Key, $true)
                if (-not $k) { if ($o.Op -eq 'del') { throw ('the key is not there any more: ' + $o.Key) }; $k = $m.Base.CreateSubKey($o.Key) }
                try {
                    $had = $k.GetValueNames() -contains $o.Value
                    $rec = [ordered]@{ Op = $o.Op; Key = $o.Key; Value = $o.Value; Had = $had; Kind = ''; Data = $null }
                    if ($had) { $rec.Kind = [string]$k.GetValueKind($o.Value); $rec.Data = ConvertTo-SdSaved $rec.Kind $k.GetValue($o.Value, $null, 'DoNotExpandEnvironmentNames') }
                    if ($o.Op -eq 'del') { if (-not $had) { throw ('the value is not there any more: ' + $o.Value) }; $k.DeleteValue($o.Value) }
                    else { $k.SetValue($o.Value, (ConvertFrom-SdSaved $o.Type $o.Data), [Microsoft.Win32.RegistryValueKind]$o.Type) }
                    $old.Add($rec)
                } finally { $k.Close() }
            }
        } catch {
            $err = $_.Exception.Message
            if ($old.Count) {
                $back = $old.ToArray(); [array]::Reverse($back)
                try {
                    if ($Ctx.TestRegRoot -and $Ctx.TestFail -contains 'rollback') { throw 'test: rollback failed' }
                    Restore-SdRegPrior $m.Base $back -Force
                    $err += ' (the steps already done were taken back: nothing is changed)'
                } catch {
                    $Ctx.PartialReg = $old.ToArray()
                    $err += ' (the steps already done could not be taken back: ' + $_.Exception.Message + ')'
                }
            }
            throw $err
        }
    } finally { Close-SdHiveWrite $Ctx $m }
    return , $old.ToArray()
}

function Undo-SdRegChange($Ctx, [string]$HiveFile, $Old) {
    # all or nothing as well: a half-done Undo is taken back, so it can be tried again later
    $m = Open-SdHiveWrite $Ctx $HiveFile
    try {
        $arr = @($Old); [array]::Reverse($arr)
        $prior = New-Object System.Collections.Generic.List[object]
        try { Restore-SdRegPrior $m.Base $arr -Prior $prior }
        catch {
            $err = $_.Exception.Message
            if ($prior.Count) {
                $back = $prior.ToArray(); [array]::Reverse($back)
                try { Restore-SdRegPrior $m.Base $back -Force; $err += ' (the steps already put back were taken out again, so Undo can be tried again)' }
                catch { $err += ' (the steps already put back could not be taken out again: ' + $_.Exception.Message + ')' }
            }
            throw $err
        }
    } finally { Close-SdHiveWrite $Ctx $m }
}

function Save-SdUndo($Ctx, $Rec) {
    $dir = Get-SdUndoRoot $Ctx.Root
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $base = (Get-Date -Format 'yyyyMMdd-HHmmss')
    $p = Join-Path $dir ($base + '.sdundo'); $i = 1
    while (Test-Path -LiteralPath $p) { $p = Join-Path $dir ($base + '-' + $i + '.sdundo'); $i++ }
    $Rec.When = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    if ($Ctx.TestRegRoot -and $Ctx.TestFail -contains 'saveundo') { throw 'test: the record could not be written' }
    ($Rec | ConvertTo-Json -Depth 30) | Out-File -LiteralPath $p -Encoding utf8
    return $p
}

function Restore-SdQuarantined($Ctx, [string]$OriginalPath) {
    # puts a file this tool quarantined back; '' when done (or not in the quarantine), else the error
    # 260: OriginalPath is rebuilt from this boot's root; RecordedPath is the path as it was at Turn off (in .sdundo)
    $it = @(Get-IqItems $Ctx.Root | Where-Object { ($_.RecordedPath -eq $OriginalPath -or $_.OriginalPath -eq $OriginalPath) -and $_.Tool -eq 'Startup doctor' })[0]
    if (-not $it) { return '' }
    $q = Restore-IqItem $it
    if ($q.Ok) { return '' }
    return [string]$q.Error
}

function Invoke-SdTurnOff($Ctx, $E) {
    # returns @{ Ok; Error; Text; Warn }. Never deletes: everything it changes is recorded for Undo.
    # 257: a change is all or nothing. When a half-done change cannot be taken back, what was done still gets an Undo
    # record. 268: Warn holds the "could not be closed" text when a registry file stayed loaded.
    $r = @{ Ok = $false; Error = ''; Text = ''; Warn = '' }
    $Ctx.HiveStuck = $false; $Ctx.PartialReg = $null
    $a = $E.Action
    $rec = [ordered]@{ Title = ($E.Cat + ': ' + $E.Name); Where = $E.Where; Kind = $a.Kind; Hive = ''; Reg = @(); Iq = @(); When = '' }
    $batch = $null
    $moved = $null   # a file this Turn off moved to the quarantine that is still there
    try {
        switch ($a.Kind) {
            'regvalue' {
                $rec.Hive = Get-SdRel $Ctx $a.Hive
                $rec.Reg = Invoke-SdRegChange $Ctx $a.Hive @(@{ Op = 'del'; Key = $a.Key; Value = $a.Value })
                $r.Text = 'switched off (a copy is kept so Undo can put it back)'
            }
            'setvalues' {
                $rec.Hive = Get-SdRel $Ctx $a.Hive
                $ops = @(); foreach ($o in $a.Ops) { $ops += @{ Op = 'set'; Key = $o.Key; Value = $o.Value; Type = $o.Type; Data = $o.Data } }
                $rec.Reg = Invoke-SdRegChange $Ctx $a.Hive $ops
                $r.Text = 'set back (Undo restores the old value)'
            }
            'service' {
                $rec.Hive = Get-SdRel $Ctx $a.Hive
                $rec.Reg = Invoke-SdRegChange $Ctx $a.Hive @(@{ Op = 'set'; Key = $a.Key; Value = 'Start'; Type = 'DWord'; Data = 4 })
                $r.Text = 'set to Disabled'
            }
            { $_ -in 'file', 'folder' } {
                $batch = New-IqBatch $Ctx.Root
                $q = Move-IqToQuarantine -Path $a.Path -Batch $batch -Threat ('Startup doctor: ' + (Get-SdMarkText $E.Mark) + ', ' + $E.Cat) -Tool 'Startup doctor'
                if (-not $q.Ok) { throw $(if ($q.Error -eq 'is a folder') { 'moving a whole folder to the quarantine is not possible yet (shared quarantine); use Show in folder' } else { $q.Error }) }
                $rec.Iq = @($q.Item.OriginalPath); $moved = $q.Item.OriginalPath
                $r.Text = 'moved to the quarantine'
            }
            'task' {
                $batch = New-IqBatch $Ctx.Root
                $q = Move-IqToQuarantine -Path $a.Path -Batch $batch -Threat ('Startup doctor: scheduled task ' + $a.Rel) -Tool 'Startup doctor'
                if (-not $q.Ok) { throw $q.Error }
                $rec.Iq = @($q.Item.OriginalPath); $moved = $q.Item.OriginalPath
                $rec.Hive = Get-SdRel $Ctx $a.Hive
                $ops = @(@{ Op = 'delkey'; Key = ($SdTaskCache + '\Tree\' + $a.Rel) })
                if ($a.Guid) { foreach ($sub in @('Tasks', 'Boot', 'Logon', 'Plain', 'Maintenance')) { $ops += @{ Op = 'delkey'; Key = ($SdTaskCache + '\' + $sub + '\' + $a.Guid) } } }
                try { $rec.Reg = Invoke-SdRegChange $Ctx $a.Hive $ops }
                catch {
                    # the file move is undone when the registry part fails, so a task is never half off
                    $msg = $_.Exception.Message
                    $fe = Restore-SdQuarantined $Ctx $moved
                    if ($fe) { $msg += ' The task file could not be put back either: ' + $fe } else { $moved = $null }
                    throw $msg
                }
                $r.Text = 'task file quarantined and taken out of the Task Scheduler'
            }
            default { throw 'this entry cannot be turned off from here' }
        }
        $rec.Text = $r.Text
        try { [void](Save-SdUndo $Ctx $rec) }
        catch {
            # 257: no record, no Undo: take the change back instead of leaving it
            $err = 'the Undo record could not be written (' + $_.Exception.Message + ')'
            $back = @()
            if (@($rec.Reg).Count) {
                try { Undo-SdRegChange $Ctx (Join-Path $Ctx.Root $rec.Hive) $rec.Reg }
                catch { $back += ('registry: ' + $_.Exception.Message); $Ctx.PartialReg = @($rec.Reg) }
            }
            if ($moved) { $fe = Restore-SdQuarantined $Ctx $moved; if ($fe) { $back += ('file: ' + $fe) } else { $moved = $null } }
            if ($back.Count) {
                $bk = @($Ctx.Backed.Values) -join ', '
                throw ($err + '; the change could NOT be taken back: ' + ($back -join '; ') + $(if ($bk) { '. The registry backup is in ' + $bk } else { '' }))
            }
            throw ($err + '; the change was taken back: nothing is changed')
        }
        $r.Ok = $true
    } catch {
        $r.Error = $_.Exception.Message
        # 257: a half-done change that could not be taken back still gets a record, so Undo can put it back
        if ($Ctx.PartialReg -or $moved) {
            $rec.Reg = @($Ctx.PartialReg | Where-Object { $_ })
            $rec.Iq = @($moved | Where-Object { $_ })
            $rec.Text = 'PARTLY turned off (an error stopped it); Undo puts back what was done'
            try { [void](Save-SdUndo $Ctx $rec); $r.Error += ' What was done is in the Turned off list: Undo puts it back.' }
            catch { $r.Error += ' The Undo record could not be written either (' + $_.Exception.Message + ').' }
        }
    }
    if ($batch) { Remove-IqEmptyBatch $batch }
    if ($Ctx.HiveStuck) { $r.Warn = $SdStuckText }
    return $r
}

function Get-SdUndoItems([string]$Root) {
    $out = @()
    $dir = Get-SdUndoRoot $Root
    foreach ($f in @(Get-ChildItem -LiteralPath $dir -Filter '*.sdundo' -File -ErrorAction SilentlyContinue)) {
        try { $o = [IO.File]::ReadAllText($f.FullName) | ConvertFrom-Json; $o | Add-Member -NotePropertyName File -NotePropertyValue $f.FullName -Force; $out += $o } catch { }
    }
    return @($out | Sort-Object When, File -Descending)   # callers wrap it: @(Get-SdUndoItems $root)
}

function Invoke-SdUndo($Ctx, $Rec) {
    # returns @{ Ok; Error; Warn }. Files first, then the registry; both steps can be tried again (258)
    $r = @{ Ok = $false; Error = ''; Warn = '' }
    $Ctx.HiveStuck = $false
    try {
        foreach ($p in @($Rec.Iq)) {
            if (-not $p) { continue }
            $it = @(Get-IqItems $Ctx.Root | Where-Object { ($_.RecordedPath -eq $p -or $_.OriginalPath -eq $p) -and $_.Tool -eq 'Startup doctor' })[0]
            if (-not $it) {
                # 258: an earlier Undo put the file back and then failed on the registry: the file is at its place
                if (Test-Path -LiteralPath $p) { continue }
                throw ('the quarantined file is not in the quarantine any more (put back or deleted in Virus scan?): ' + $p)
            }
            $q = Restore-IqItem $it
            if (-not $q.Ok) { throw $q.Error }
        }
        if (@($Rec.Reg).Count) { Undo-SdRegChange $Ctx (Join-Path $Ctx.Root $Rec.Hive) $Rec.Reg }
        Remove-Item -LiteralPath $Rec.File -Force
        $r.Ok = $true
    } catch { $r.Error = $_.Exception.Message }
    if ($Ctx.HiveStuck) { $r.Warn = $SdStuckText }
    return $r
}
