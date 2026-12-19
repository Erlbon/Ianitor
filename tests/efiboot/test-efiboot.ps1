<#
  test-efiboot.ps1 - host tests for the firmware boot entries (owntools\IanitorEfiBoot.ps1 + IanitorUefiWrite.ps1).
  Made-up Boot#### entries only; NOTHING is written to this PC's firmware (the writer is replaced by a recorder).
  A real read of this PC's own entries is tried at the end, read-only (needs an elevated window; skipped otherwise).
  Files only in a fresh folder under the system temp folder, removed at the end.
  Prints OK/FAIL per case; exit code = number of failures. ASCII only.
  Run: & '<repo>\tests\efiboot\test-efiboot.ps1'
#>
$ErrorActionPreference = 'Stop'
$repo = Split-Path (Split-Path $PSScriptRoot)
$own = Join-Path $repo 'owntools'
. (Join-Path $own 'IanitorUefiVars.ps1')
. (Join-Path $own 'IanitorEfiBoot.ps1')
. (Join-Path $own 'IanitorUefiWrite.ps1')

$script:fails = 0
function Check([string]$Name, [bool]$Ok, [string]$Got = '') {
    if ($Ok) { Write-Host ('OK   ' + $Name) }
    else { Write-Host ('FAIL ' + $Name + $(if ($Got) { '  (got: ' + $Got + ')' } else { '' })); $script:fails++ }
}

$tmp = Join-Path ([IO.Path]::GetTempPath()) ('ianitor-efiboot-test-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $tmp | Out-Null
try {
    # ---- files parse and are ASCII
    foreach ($f in @('owntools\IanitorEfiBoot.ps1', 'owntools\IanitorUefiWrite.ps1', 'owntools\ianitor-bootfix.ps1', 'tests\efiboot\test-efiboot.ps1')) {
        $p = Join-Path $repo $f
        $errs = $null; [void][System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$null, [ref]$errs)
        Check ('parses: ' + $f) ($errs.Count -eq 0) (($errs | ForEach-Object { $_.Message }) -join '; ')
        $bytes = [IO.File]::ReadAllBytes($p)
        Check ('ASCII: ' + $f) (-not ($bytes | Where-Object { $_ -gt 127 } | Select-Object -First 1))
    }
    # the read-only files must never declare a write call (Hardware's promise, 730A); a mention in a comment is fine,
    # a quoted name (what a P/Invoke definition needs) is not
    $uv = [IO.File]::ReadAllText((Join-Path $own 'IanitorUefiVars.ps1'))
    $eb = [IO.File]::ReadAllText((Join-Path $own 'IanitorEfiBoot.ps1'))
    Check 'IanitorUefiVars.ps1 declares no SetFirmwareEnvironmentVariable' ($uv -notmatch '[''"]SetFirmwareEnvironmentVariable')
    Check 'IanitorEfiBoot.ps1 never mentions SetFirmwareEnvironmentVariable' ($eb -notmatch 'SetFirmwareEnvironmentVariable')
    # a function that returns its list whole ("return , $list") hands it on as ONE object: wrapped in @(...) or piped on
    # it stays one item (VM round 3 Dec: the false read-back warning and the restore crash). Callers keep it in a variable.
    $whole = New-Object System.Collections.Generic.List[string]
    foreach ($f in @('IanitorEfiBoot.ps1', 'IanitorUefiWrite.ps1')) {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $own $f), [ref]$null, [ref]$null)
        foreach ($fd in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)) {
            if ($fd.Body.Extent.Text -match 'return\s*,') { $whole.Add($fd.Name) }
        }
    }
    $bad = New-Object System.Collections.Generic.List[string]
    foreach ($f in @('owntools\IanitorEfiBoot.ps1', 'owntools\IanitorUefiWrite.ps1', 'owntools\ianitor-bootfix.ps1')) {
        $n = 0
        foreach ($line in [IO.File]::ReadAllLines((Join-Path $repo $f))) {
            $n++
            if ($line -match '^\s*#') { continue }
            foreach ($w in $whole) {
                $q = [regex]::Escape($w)
                if ($line -match ('@\(\s*' + $q + '\b') -or $line -match ('(^|[^(\w-])' + $q + '\b[^|;)]*\|')) { $bad.Add($f + ':' + $n + ' ' + $w) }
            }
        }
    }
    Check ('list-returning functions (' + $whole.Count + ') never wrapped in @() or piped on') ($whole.Count -gt 5 -and $bad.Count -eq 0) ($bad -join '; ')

    # ---- the made-up PC
    $s = New-EfiSampleState
    $st = $s.State
    Check 'state read' ($st.Ok)
    Check 'BootOrder 0,1,3,4' ((@($st.Order) -join ',') -eq '0,1,3,4') (@($st.Order) -join ',')
    Check 'BootCurrent 3' ($st.Current -eq 3)
    Check 'Timeout 2' ($st.Timeout -eq 2)
    Check 'BootNext none' ($null -eq $st.Next)
    Check 'five entries' ($st.Entries.Count -eq 5) ([string]$st.Entries.Count)

    $e0 = @($st.Entries | Where-Object { $_.Number -eq 0 })[0]
    Check 'Boot0000 name' ($e0.Option.Description -eq 'Windows Boot Manager')
    Check 'Boot0000 active' ($e0.Option.Active)
    Check 'Boot0000 is Windows (optional data)' ($e0.Option.IsWindows)
    Check 'Boot0000 path text' ($e0.Option.PathText -eq 'HD(1,GPT,6f1c2b4a-0d3e-4c55-9a77-1b2c3d4e5f60)/\EFI\Microsoft\Boot\bootmgfw.efi') $e0.Option.PathText
    $e3 = @($st.Entries | Where-Object { $_.Number -eq 3 })[0]
    Check 'Boot0003 USB path text' ($e3.Option.PathText -eq 'PciRoot(0x0)/Pci(0x14,0x0)/USB(3,0)/HD(1,GPT,0b1a2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d)/\EFI\Boot\bootx64.efi') $e3.Option.PathText
    $e5 = @($st.Entries | Where-Object { $_.Number -eq 5 })[0]
    Check 'Boot0005 off' (-not $e5.Option.Active)
    Check 'Boot0005 network path' ($e5.Option.PathText -eq 'PciRoot(0x0)/MAC(00-15-5D-01-02-03)/IPv4()') $e5.Option.PathText

    # ---- judging
    $list = Resolve-EfiBootEntries $st $s.Partitions $s.StickDisk
    $f = @{}; foreach ($e in $list) { $f[$e.Number] = (@($e.Flags) -join ',') }
    Check 'order of the list: in BootOrder first, the rest after' ((($list | ForEach-Object { $_.Number }) -join ',') -eq '0,1,3,4,5') (($list | ForEach-Object { $_.Number }) -join ',')
    Check 'Windows entry: no flags' ($f[0] -eq '') $f[0]
    Check 'Windows entry: where' ($e0.Where -eq 'Disk 0, partition 1 (EFI, 260 MB)') $e0.Where
    Check 'ubuntu: stale' ($f[1] -eq 'stale') $f[1]
    Check 'stick: this start + this stick' ($f[3] -eq 'this start,this stick') $f[3]
    Check 'stick: where says USB' ($e3.Where -eq 'Disk 1, partition 1 (USB, 2,048 MB)' -or $e3.Where -eq 'Disk 1, partition 1 (USB, 2 048 MB)' -or $e3.Where -like 'Disk 1, partition 1 (USB, 2*048 MB)') $e3.Where
    Check 'old Windows: stale + same name' ($f[4] -eq 'stale,same name') $f[4]
    Check 'network: off + not in order' ($f[5] -eq 'off,not in order') $f[5]
    Check 'network: where' ($e5.Where -like 'Network start (IPv4), network card 00-15-5D-01-02-03') $e5.Where
    $noParts = Resolve-EfiBootEntries $st (New-Object System.Collections.Generic.List[object]) $null
    Check 'no disk list: nothing called stale' (-not (@($noParts | Where-Object { $_.Flags -contains 'stale' }).Count))

    # duplicate: same path twice
    $dupRaw = [ordered]@{}
    $dupRaw['Boot0000'] = $s.Raw['Boot0000']; $dupRaw['Boot0002'] = $s.Raw['Boot0000']
    $dupRaw['BootOrder'] = ConvertTo-EfiBootOrderBytes @(0, 2)
    $dr = { param($Name) if ($dupRaw.Contains($Name)) { @{ Bytes = $dupRaw[$Name]; Error = 0 } } else { @{ Bytes = $null; Error = 203 } } }.GetNewClosure()
    $dst = Get-EfiBootState -Reader $dr -Numbers @(0, 2)
    $dl = Resolve-EfiBootEntries $dst $s.Partitions $null
    Check 'duplicate path flagged on the second' ((@($dl[1].Flags) -join ',') -eq 'duplicate') (@($dl[1].Flags) -join ',')

    # missing entry named in BootOrder; BIOS-mode error; no privilege
    $mr = { param($Name) if ($Name -eq 'BootOrder') { @{ Bytes = (ConvertTo-EfiBootOrderBytes @(9)); Error = 0 } } else { @{ Bytes = $null; Error = 203 } } }
    $mst = Get-EfiBootState -Reader $mr -Numbers @()
    $ml = Resolve-EfiBootEntries $mst $s.Partitions $null
    Check 'entry in BootOrder but gone: missing' ($ml.Count -eq 1 -and $ml[0].Flags -contains 'missing')
    $bst = Get-EfiBootState -Reader { param($Name) @{ Bytes = $null; Error = 1 } } -Numbers @()
    Check 'BIOS mode: not Ok, says so' (-not $bst.Ok -and $bst.ErrorText -like '*BIOS (legacy) mode*')
    $pst = Get-EfiBootState -Reader { param($Name) @{ Bytes = $null; Error = 1314 } } -Numbers @()
    Check 'no privilege: not Ok, says so' (-not $pst.Ok -and $pst.ErrorText -like '*needs administrator rights*')

    # broken blobs never throw
    $bad = ConvertFrom-EfiLoadOption ([byte[]]@(1, 0, 0, 0, 200, 0, 65, 0, 0, 0))
    Check 'device path past the end: error, no throw' ($bad.Error -ne '') $bad.Error
    $bad2 = ConvertFrom-EfiLoadOption ([byte[]]@(1, 0))
    Check 'too short: error' ($bad2.Error -eq 'too short')
    $nodes = ConvertFrom-EfiDevicePath ([byte[]]@(4, 4, 2, 0))
    Check 'node length 2: broken, stops' ($nodes.Count -eq 1 -and $nodes[0].Kind -eq 'broken')

    # other targets: built-in app, BBS, whole SCSI disk (Hyper-V style)
    $fv = ConvertFrom-EfiLoadOption (New-EfiLoadOptionBytes 'UEFI Shell' @(@{ Kind = 'fvfile'; Guid = '7c04a583-9e3e-4f1c-ad65-e05268d0b4d1' }))
    $sc = ConvertFrom-EfiLoadOption (New-EfiLoadOptionBytes 'EFI SCSI Device' @(@{ Kind = 'vendorhw'; Guid = '9b17e5c2-0891-42dd-b653-80b5c22809ba' }, @{ Kind = 'scsi' }))
    $bb = ConvertFrom-EfiLoadOption (New-EfiLoadOptionBytes 'Hard Drive' @(@{ Kind = 'bbs'; Desc = 'SATA0' }))
    $xr = [ordered]@{ 'Boot0010' = (New-EfiLoadOptionBytes 'UEFI Shell' @(@{ Kind = 'fvfile'; Guid = '7c04a583-9e3e-4f1c-ad65-e05268d0b4d1' }))
                      'Boot0011' = (New-EfiLoadOptionBytes 'EFI SCSI Device' @(@{ Kind = 'vendorhw'; Guid = '9b17e5c2-0891-42dd-b653-80b5c22809ba' }, @{ Kind = 'scsi' }))
                      'Boot0012' = (New-EfiLoadOptionBytes 'Hard Drive' @(@{ Kind = 'bbs'; Desc = 'SATA0' }))
                      'BootOrder' = (ConvertTo-EfiBootOrderBytes @(16, 17, 18)) }
    $xrd = { param($Name) if ($xr.Contains($Name)) { @{ Bytes = $xr[$Name]; Error = 0 } } else { @{ Bytes = $null; Error = 203 } } }.GetNewClosure()
    $xl = Resolve-EfiBootEntries (Get-EfiBootState -Reader $xrd -Numbers @(16, 17, 18)) $s.Partitions $null
    Check 'shell path text' ($fv.PathText -eq 'FvFile(7c04a583-9e3e-4f1c-ad65-e05268d0b4d1)') $fv.PathText
    Check 'built-in app: where' ($xl[0].Where -like 'Built into the firmware*') $xl[0].Where
    Check 'Hyper-V SCSI: path text' ($sc.PathText -eq 'VenHw(9b17e5c2-0891-42dd-b653-80b5c22809ba)/Scsi(0,0)') $sc.PathText
    Check 'Hyper-V SCSI: whole disk' ($xl[1].Where -like 'A whole disk*') $xl[1].Where
    Check 'BBS: path text' ($bb.PathText -eq 'BBS(2,SATA0)') $bb.PathText
    Check 'BBS: where' ($xl[2].Where -like 'Old BIOS-style*') $xl[2].Where

    # ---- name list from NtEnumerateSystemEnvironmentValuesEx
    $nl = New-Object System.Collections.Generic.List[byte]
    $addName = {
        param([string]$Guid, [string]$Name, [bool]$Last)
        $nm = [Text.Encoding]::Unicode.GetBytes($Name + [char]0)
        $len = 20 + $nm.Length; if ($len % 4) { $len += 4 - ($len % 4) }
        $rec = New-Object byte[] $len
        [Array]::Copy([BitConverter]::GetBytes([uint32]$(if ($Last) { 0 } else { $len })), 0, $rec, 0, 4)
        [Array]::Copy((New-Object guid $Guid).ToByteArray(), 0, $rec, 4, 16)
        [Array]::Copy($nm, 0, $rec, 20, $nm.Length)
        $nl.AddRange($rec)
    }
    & $addName '8be4df61-93ca-11d2-aa0d-00e098032b8c' 'Boot0001' $false
    & $addName '8be4df61-93ca-11d2-aa0d-00e098032b8c' 'BootOrder' $false
    & $addName '11111111-2222-3333-4444-555555555555' 'Boot0007' $false
    & $addName '8be4df61-93ca-11d2-aa0d-00e098032b8c' 'Boot2001' $true
    $nums = Get-EfiBootNumbersFromNameList $nl.ToArray()
    Check 'name list: Boot0001 + Boot2001 only' ((@($nums) -join ',') -eq '1,8193') (@($nums) -join ',')

    # ---- planning (554B) and guard rails (556A)
    Check 'guard: the start entry cannot be deleted' ((Test-EfiGuard $st 3 'delete') -ne '')
    Check 'guard: the start entry cannot be turned off' ((Test-EfiGuard $st 3 'off') -ne '')
    Check 'guard: the start entry can be moved' ((Test-EfiGuard $st 3 'move') -eq '')
    Check 'guard: another entry can be deleted' ((Test-EfiGuard $st 4 'delete') -eq '')
    $plan = New-EfiPlan $st
    Check 'fresh plan: no changes' ((Get-EfiPlanChanges $st $plan).Count -eq 0)
    Check 'move ubuntu down' (Move-EfiPlanEntry $plan 1 1)
    Check 'cannot move the last one further down' (-not (Move-EfiPlanEntry $plan 4 1))
    $plan.Delete.Add(4); $plan.Active[1] = $false; $plan.Next = 0
    $ops = Get-EfiPlanChanges $st $plan
    Check 'four changes' ($ops.Count -eq 4) (($ops | ForEach-Object { $_.Op }) -join ',')
    $ord = @($ops | Where-Object { $_.Op -eq 'order' })[0]
    Check 'new order 0,3,1 (deleted one left out)' ((@($ord.Value) -join ',') -eq '0,3,1') (@($ord.Value) -join ',')
    $txt = Format-EfiPlanText $st $plan
    Check 'Apply text: Now, After, Deleted, next start' ($txt -like 'Now:*After:*Deleted:*Next start only:*')
    Check 'Apply text: ubuntu shown off after' ($txt -like '*After:*3. ubuntu  (off)*')

    # ---- bcdedit map
    $g = @{ 0 = '{10000000-0000-4000-8000-000000000000}'; 1 = '{10000000-0000-4000-8000-000000000001}'
            3 = '{10000000-0000-4000-8000-000000000003}'; 4 = '{10000000-0000-4000-8000-000000000004}' }
    $bcdText = @"
Firmware Boot Manager
---------------------
identifier              {a5a30fa2-3d06-4e9f-b5f4-a01df9d1fcba}
displayorder            $($g[0])
                        $($g[1])
                        $($g[3])
                        $($g[4])
timeout                 2

Windows Boot Manager
--------------------
identifier              $($g[0])
device                  partition=\Device\HarddiskVolume1
path                    \EFI\Microsoft\Boot\bootmgfw.efi
description             Windows Boot Manager

Firmware Application (101fffff)
-------------------------------
identifier              $($g[1])
description             ubuntu

Firmware Application (101fffff)
-------------------------------
identifier              $($g[3])
description             UEFI: SanDisk 1.00

Firmware Application (101fffff)
-------------------------------
identifier              $($g[4])
description             Windows Boot Manager
"@
    $map = Get-EfiBcdMap -State $st -Text $bcdText
    Check 'bcdedit map ok' ($map.Ok) $map.Error
    Check 'bcdedit map: Boot0003 -> its id' ($map.Map[3] -eq $g[3]) ([string]$map.Map[3])
    $bad3 = Get-EfiBcdMap -State $st -Text ($bcdText -replace 'description             ubuntu', 'description             debian')
    Check 'bcdedit map: name mismatch refuses' (-not $bad3.Ok -and $bad3.Error -like '*not matched*') $bad3.Error
    $bad4 = Get-EfiBcdMap -State $st -Text ($bcdText -replace ('                        ' + [regex]::Escape($g[4])), '')
    Check 'bcdedit map: count mismatch refuses' (-not $bad4.Ok) $bad4.Error
    $bad5 = Get-EfiBcdMap -State $st -Text 'The boot configuration data store could not be opened.'
    Check 'bcdedit map: no fwbootmgr refuses' (-not $bad5.Ok)

    # ---- carrying out the plan (recorder: nothing reaches the firmware)
    $rec = New-Object System.Collections.Generic.List[string]
    $runner = { param($Exe, [string[]]$ArgList) $rec.Add('bcdedit ' + ($ArgList -join ' ')); 0 }.GetNewClosure()
    $writes = @{}
    $writer = { param($Name, $Bytes) $rec.Add('write ' + $Name); $writes[$Name] = $Bytes; 0 }.GetNewClosure()
    $fail = Invoke-EfiPlanChanges -State $st -Ops $ops -Map $map.Map -Runner $runner -Writer $writer
    Check 'plan carried out without failures' ($fail.Count -eq 0) ($fail -join '; ')
    $want = @('write Boot0001', ('bcdedit /delete ' + $g[4]), ('bcdedit /set {fwbootmgr} displayorder ' + $g[0] + ' ' + $g[3] + ' ' + $g[1]), ('bcdedit /set {fwbootmgr} bootsequence ' + $g[0]))
    Check 'commands in order: bit write, delete, order, next' (($rec -join ' | ') -eq ($want -join ' | ')) ($rec -join ' | ')
    $wb = $writes['Boot0001']
    Check 'turn off: only bit 0 of the first byte changed' ($wb[0] -eq 0 -and (ConvertTo-EbHex $wb).Substring(2) -eq (ConvertTo-EbHex $s.Raw['Boot0001']).Substring(2))
    Check 'turn off: the state''s own bytes untouched' ($s.Raw['Boot0001'][0] -eq 1)
    $rec.Clear()
    $p2 = New-EfiPlan $st; $p2.Delete.Add(5)
    $fail2 = Invoke-EfiPlanChanges -State $st -Ops (Get-EfiPlanChanges $st $p2) -Map $map.Map -Runner $runner -Writer $writer
    Check 'not-in-order entry deleted by our own write' ($fail2.Count -eq 0 -and ($rec -join '|') -eq 'write Boot0005' -and $writes['Boot0005'].Length -eq 0) ($rec -join '|')
    $rec.Clear()
    $p3 = New-EfiPlan $st; [void](Move-EfiPlanEntry $p3 0 1)
    $fail3 = Invoke-EfiPlanChanges -State $st -Ops (Get-EfiPlanChanges $st $p3) -Map @{} -Runner $runner -Writer $writer
    Check 'no bcdedit ids: order refused, nothing run' ($fail3.Count -eq 1 -and $rec.Count -eq 0)

    # ---- direct UEFI NVRAM path (no bcdedit.exe, LiberNT / 2607A2)
    $rec.Clear(); $writes.Clear()
    $failDir = Invoke-EfiPlanChanges -State $st -Ops $ops -Map @{} -Runner $runner -Writer $writer -Direct
    Check 'direct NVRAM: plan carried out without failures and without bcdedit' ($failDir.Count -eq 0 -and ($rec -join ' | ') -eq 'write Boot0001 | write Boot0004 | write BootOrder | write BootNext') (($failDir -join '; ') + ' :: ' + ($rec -join ' | '))
    Check 'direct NVRAM: delete writes empty bytes to Boot0004' ($writes['Boot0004'].Length -eq 0)
    Check 'direct NVRAM: BootOrder matches expected 0,3,1' ((ConvertTo-EbHex $writes['BootOrder']) -eq (ConvertTo-EbHex (ConvertTo-EfiBootOrderBytes @(0, 3, 1))))
    Check 'direct NVRAM: BootNext matches expected Boot0000' ((ConvertTo-EbHex $writes['BootNext']) -eq (ConvertTo-EbHex ([BitConverter]::GetBytes([uint16]0))))
    $rec.Clear(); $writes.Clear()
    $clrOps = @([pscustomobject]@{ Op = 'clearnext'; Number = $null; Value = $null; Text = 'Clear one-time start' })
    $failClr = Invoke-EfiPlanChanges -State $st -Ops $clrOps -Map @{} -Runner $runner -Writer $writer -Direct
    Check 'direct NVRAM: clearnext writes empty bytes to BootNext' ($failClr.Count -eq 0 -and ($rec -join '|') -eq 'write BootNext' -and $writes['BootNext'].Length -eq 0) ($rec -join '|')
    $rec.Clear(); $writes.Clear()
    $guardOps = @(
        [pscustomobject]@{ Op = 'active'; Number = 3; Value = $false; Text = 'Turn off Boot0003' },
        [pscustomobject]@{ Op = 'delete'; Number = 3; Value = $null; Text = 'Delete Boot0003' }
    )
    $failGuard = Invoke-EfiPlanChanges -State $st -Ops $guardOps -Map @{} -Runner $runner -Writer $writer -Direct
    Check 'direct NVRAM: BootCurrent (3) cannot be turned off or deleted' ($failGuard.Count -eq 2 -and $rec.Count -eq 0) (($failGuard -join '; ') + ' :: ' + ($rec -join '|'))

    # read-back check
    $after = [ordered]@{}
    foreach ($k in $s.Raw.Keys) { $after[$k] = $s.Raw[$k] }
    $after.Remove('Boot0004'); $after['Boot0001'] = $writes['Boot0001']
    $after['BootOrder'] = ConvertTo-EfiBootOrderBytes @(0, 3, 1); $after['BootNext'] = [BitConverter]::GetBytes([uint16]0)
    $ar = { param($Name) if ($after.Contains($Name)) { @{ Bytes = $after[$Name]; Error = 0 } } else { @{ Bytes = $null; Error = 203 } } }.GetNewClosure()
    $ast = Get-EfiBootState -Reader $ar -Numbers @(0, 1, 3, 5)
    $cmp = Compare-EfiPlanResult $plan $ast
    Check 'read-back matches the plan' ($cmp.Count -eq 0) ($cmp -join '; ')
    $after['BootOrder'] = ConvertTo-EfiBootOrderBytes @(0, 1, 3)
    $cmp2 = Compare-EfiPlanResult $plan (Get-EfiBootState -Reader $ar -Numbers @(0, 1, 3, 5))
    Check 'read-back: firmware ignored the order -> said' ($cmp2.Count -eq 1 -and $cmp2[0] -like 'Boot order is*') ($cmp2 -join '; ')

    # ---- backups (555B) and restore
    $bf = Join-Path $tmp 'backups'
    Check 'no full backup yet' (-not (Test-EfiFullBackupExists $bf 'TESTPC1'))
    $full = ConvertTo-EfiBackup $st 'full' 'TESTPC1'
    $path = Save-EfiBackup $full $bf
    Check 'full backup written' (Test-Path -LiteralPath $path)
    Check 'full backup found again' (Test-EfiFullBackupExists $bf 'TESTPC1')
    $before = ConvertTo-EfiBackup $st 'before-change' 'TESTPC1' @('Boot0001', 'Boot0004')
    Check 'before-change backup: only the touched entries' ($before.Entries.Count -eq 2)
    [void](Save-EfiBackup $before $bf)
    $all = Get-EfiBackups $bf
    Check 'two backups listed' ($all.Count -eq 2) ([string]$all.Count)
    $fb = @($all | Where-Object { $_.Kind -eq 'full' })[0]
    Check 'full backup holds five entries' ($fb.Count -eq 5) ([string]$fb.Count)
    $rec.Clear(); $writes.Clear()
    $rf = Restore-EfiBackup -Backup $fb.Data -Writer $writer
    Check 'restore: no failures' ($rf.Count -eq 0) ($rf -join '; ')
    $same = $true
    foreach ($k in @('Boot0000', 'Boot0001', 'Boot0003', 'Boot0004', 'Boot0005', 'BootOrder')) {
        if ((ConvertTo-EbHex $writes[$k]) -ne (ConvertTo-EbHex $s.Raw[$k])) { $same = $false }
    }
    Check 'restore writes back the exact saved bytes' $same
    Check 'restore: BootOrder written last' ($rec[$rec.Count - 1] -eq 'write BootOrder')
    $broken = [pscustomobject]@{ Entries = @([pscustomobject]@{ Name = 'Boot0009'; Hex = '0100' }, [pscustomobject]@{ Name = 'PK'; Hex = '00' }); BootOrder = '' }
    $rec.Clear()
    $rb = Restore-EfiBackup -Backup $broken -Writer $writer
    Check 'restore: broken entry and non-boot name skipped, nothing written' ($rb.Count -eq 2 -and $rec.Count -eq 0) ($rb -join '; ')

    # ---- dry run of the real writer: logs, writes nothing
    $lg = New-Object System.Collections.Generic.List[string]
    $r = Write-UwVariable -Name 'Boot0001' -Bytes $s.Raw['Boot0001'] -DryRun -Log { param($t) $lg.Add($t) }.GetNewClosure()
    Check 'dry run: 0 and logged, not written' ($r -eq 0 -and ($lg -join '|') -like '*dry run: not written*')

    # ---- this PC, read only
    $live = Get-EfiBootState
    if ($live.Ok) {
        $ll = Resolve-EfiBootEntries $live (Get-EfiPartitionTable) $null
        Write-Host ('INFO this PC: ' + $ll.Count + ' entries, BootCurrent ' + $live.Current + ', order ' + ((@($live.Order) | ForEach-Object { Format-EbBootName $_ }) -join ','))
        foreach ($e in $ll) { Write-Host ('INFO   ' + $e.Name + '  ' + (Get-EfiEntryTitle $e) + '  |  ' + $e.Where + '  |  ' + (@($e.Flags) -join ',')) }
        Check 'this PC: every entry decoded' (-not (@($ll | Where-Object { $_.Flags -contains 'unreadable' }).Count))
    } else {
        Write-Host ('SKIP this PC (read only): ' + $live.ErrorText)
    }
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host ('{0} failure(s)' -f $script:fails)
exit $script:fails
