# Test-QuarantineMoved.ps1 - 1562A: Put back after the Windows drive letter changed gets two buttons instead of a refusal:
# "Put it back on <new letter> (same folder)" (the same Windows found by its volume identity, not just its letter) and
# "Put it back in a folder I choose...".
# Volumes are MOCKED (Get-Volume is replaced by a table), and every file written lives in a temp folder: no real drive
# letter is used for a write. Exit code = number of failures. ASCII only.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repo 'owntools\IanitorQuarantine.ps1')
. (Join-Path $repo 'tests\common\TestFunctions.ps1')
$vs = Join-Path $repo 'owntools\ianitor-virusscan.ps1'
. ([scriptblock]::Create((Get-IanitorFunctionText -Path $vs -Name 'Format-VsCount', 'Get-VsMovedChoiceText')))
$fail = 0
function Test-It([string]$Name, [bool]$Ok, [string]$Got = '') { if (-not $Ok) { $script:fail++ }; ('{0}  {1}{2}' -f $(if ($Ok) { 'OK  ' } else { 'FAIL' }), $Name, $(if (-not $Ok -and $Got) { '  [' + $Got + ']' } else { '' })) }

# the mocked volumes of "this boot": letter -> volume id
$script:Vols = @{ 'E' = '\\?\Volume{WIN}\'; 'G' = '\\?\Volume{DATA}\'; 'C' = '\\?\Volume{HOST}\' }
function Get-Volume {
    param([string]$DriveLetter, $ErrorAction)
    $out = @()
    foreach ($k in $script:Vols.Keys) { if (-not $DriveLetter -or $DriveLetter -ieq $k) { $out += [pscustomobject]@{ DriveLetter = $k; UniqueId = $script:Vols[$k] } } }
    if ($DriveLetter -and -not $out.Count) { throw 'no such volume' }
    return $out
}

$tmpBase = Join-Path ([IO.Path]::GetTempPath()) ('ianitor-qmoved-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $tmpBase | Out-Null
try {
    'A. the same Windows, found by identity'
    # made when this Windows was D:, now it is E: (volume WIN)
    $o = [pscustomobject]@{ OriginalPath = 'D:\Users\x\evil.exe'; RelPath = ''; RootAtMove = 'D:\'; OrigVolumeId = '\\?\Volume{WIN}\'; RootVolumeId = '\\?\Volume{WIN}\' }
    $r = Resolve-IqOriginal $o 'E:\'
    Test-It 'moved, old D, new E, same folder on E:' ($r.Moved -and $r.OldLetter -eq 'D' -and $r.NewLetter -eq 'E' -and $r.SameFolderPath -eq 'E:\Users\x\evil.exe') ($r | Out-String)
    # a file that lay on ANOTHER disk (volume DATA, was F:, is G: now): found by its own identity, not by the Windows' letter
    $o2 = [pscustomobject]@{ OriginalPath = 'F:\Data\a.doc'; RelPath = ''; RootAtMove = 'D:\'; OrigVolumeId = '\\?\Volume{DATA}\'; RootVolumeId = '\\?\Volume{WIN}\' }
    $r = Resolve-IqOriginal $o2 'E:\'
    Test-It 'a file from another disk: the letter of THAT disk now (G:), not the Windows letter' ($r.Moved -and $r.NewLetter -eq 'G' -and $r.SameFolderPath -eq 'G:\Data\a.doc') ($r | Out-String)
    # the volume is not here any more
    $o3 = [pscustomobject]@{ OriginalPath = 'F:\Gone\b.doc'; RelPath = ''; RootAtMove = 'D:\'; OrigVolumeId = '\\?\Volume{GONE}\'; RootVolumeId = '\\?\Volume{WIN}\' }
    $r = Resolve-IqOriginal $o3 'E:\'
    Test-It 'that disk is not plugged in: no same-folder way, only the folder choice' ($r.Moved -and -not $r.NewLetter -and -not $r.SameFolderPath)
    # a quarantine folder that sits on another volume than the one it was made on is not the same Windows
    $o4 = [pscustomobject]@{ OriginalPath = 'D:\Users\x\evil.exe'; RelPath = ''; RootAtMove = 'D:\'; OrigVolumeId = '\\?\Volume{WIN}\'; RootVolumeId = '\\?\Volume{OTHER}\' }
    $r = Resolve-IqOriginal $o4 'E:\'
    Test-It 'the quarantine now sits on a different volume: no same-folder way' ($r.Moved -and -not $r.SameFolderPath)
    # an older record with no identity: the file lay on the Windows volume, and the quarantine lives on that volume
    $o5 = [pscustomobject]@{ OriginalPath = 'Q:\Users\Somebody\old.txt'; RelPath = ''; RootAtMove = ''; OrigVolumeId = ''; RootVolumeId = '' }
    $r = Resolve-IqOriginal $o5 'E:\'
    Test-It 'an older record (full path only): the same folder on the Windows volume''s letter now' ($r.Moved -and $r.OldLetter -eq 'Q' -and $r.NewLetter -eq 'E' -and $r.SameFolderPath -eq 'E:\Users\Somebody\old.txt') ($r | Out-String)
    # a new record for a file on another disk but no identity: nothing is guessed
    $o6 = [pscustomobject]@{ OriginalPath = 'F:\Data\a.doc'; RelPath = ''; RootAtMove = 'D:\'; OrigVolumeId = ''; RootVolumeId = '' }
    $r = Resolve-IqOriginal $o6 'E:\'
    Test-It 'another disk, no identity in the record: no same-folder way' ($r.Moved -and -not $r.SameFolderPath)
    # not moved: a record with a relative path follows the root as before
    $o7 = [pscustomobject]@{ OriginalPath = 'D:\Users\x\ok.exe'; RelPath = 'Users\x\ok.exe'; RootAtMove = 'D:\' }
    $r = Resolve-IqOriginal $o7 ($tmpBase + '\')
    Test-It 'a record with a relative path: not moved, rebuilt on the new root' (-not $r.Moved -and $r.Path -eq (Join-Path $tmpBase 'Users\x\ok.exe')) $r.Path

    # 2439: the Windows' letter is the same (E:), only the OTHER disk's letter changed: it was F:, volume DATA is G: now,
    # and F: is another volume (OTHER) or nothing: that is "moved", never put onto whatever F: is today
    $script:Vols['F'] = '\\?\Volume{OTHER}\'
    $o8 = [pscustomobject]@{ OriginalPath = 'F:\Data\a.doc'; RelPath = ''; RootAtMove = 'E:\'; OrigVolumeId = '\\?\Volume{DATA}\'; RootVolumeId = '\\?\Volume{WIN}\' }
    $r = Resolve-IqOriginal $o8 'E:\'
    Test-It 'same Windows letter, the other disk''s letter now holds another volume: moved, found on G:' ($r.Moved -and $r.OldLetter -eq 'F' -and $r.NewLetter -eq 'G' -and $r.SameFolderPath -eq 'G:\Data\a.doc') ($r | Out-String)
    $o9 = [pscustomobject]@{ OriginalPath = 'F:\Data\a.doc'; RelPath = ''; RootAtMove = 'E:\'; OrigVolumeId = '\\?\Volume{OTHER}\'; RootVolumeId = '\\?\Volume{WIN}\' }
    $r = Resolve-IqOriginal $o9 'E:\'
    Test-It 'same Windows letter, the other disk still has its letter: not moved' (-not $r.Moved -and $r.Path -eq 'F:\Data\a.doc') ($r | Out-String)
    $script:Vols.Remove('F')

    'B. new records carry the identity'
    $t = Join-Path $tmpBase 'target'; New-Item -ItemType Directory -Force -Path (Join-Path $t 'Users\x') | Out-Null
    $f = Join-Path $t 'Users\x\evil.exe'; 'bad' | Out-File -LiteralPath $f -Encoding ascii
    $b = New-IqBatch ($t + '\')
    $m = Move-IqToQuarantine -Path $f -Batch $b -Threat 'Test.Moved' -Tool 'test'
    Test-It 'a move writes OrigVolumeId and RootVolumeId' ($m.Ok -and $m.Item.OrigVolumeId -eq '\\?\Volume{HOST}\' -and $m.Item.RootVolumeId -eq '\\?\Volume{HOST}\') ($m.Error + ($m.Item | Out-String))

    'C. Put back with no choice made'
    $item = [pscustomobject]@{ Moved = $true; OriginalPath = 'D:\Users\x\evil.exe'; OldLetter = 'D'; NewLetter = 'E'; SameFolderPath = 'E:\Users\x\evil.exe'
                               Stored = (Join-Path $b '001-evil.exe.quarantined'); Json = (Join-Path $b '001-evil.exe.json'); IsFolder = $false; Sha256 = ''; Sddl = ''; Attributes = '' }
    $r = Restore-IqItem $item
    Test-It 'no choice: NeedsChoice, says D: and E:, no "copy it back yourself"' ((-not $r.Ok) -and $r.NeedsChoice -and $r.Error -like '*had the letter D: when the file was quarantined; it is E: now.*' -and $r.Error -notlike '*Copy it back yourself*') $r.Error
    Test-It 'the file is still in quarantine' (Test-Path -LiteralPath $item.Stored)

    'D. Put it back on the new letter (same folder)'
    $item.SameFolderPath = Join-Path $t 'Users\x\again\evil.exe'   # stands for E:\Users\x\evil.exe: a place inside the temp folder
    $r = Restore-IqItem $item 'SameFolder'
    Test-It 'same folder: the file is back, the record is gone' ($r.Ok -and (Test-Path -LiteralPath $item.SameFolderPath) -and -not (Test-Path -LiteralPath $item.Json) -and -not (Test-Path -LiteralPath $item.Stored)) $r.Error
    Test-It 'same folder: the missing folders were made' (Test-Path -LiteralPath (Join-Path $t 'Users\x\again'))
    $nf = [pscustomobject]@{ Moved = $true; OriginalPath = 'F:\Gone\b.doc'; OldLetter = 'F'; NewLetter = ''; SameFolderPath = ''; Stored = 'x'; Json = 'y'; IsFolder = $false; Sha256 = ''; Sddl = ''; Attributes = '' }
    $r = Restore-IqItem $nf 'SameFolder'
    Test-It 'same folder with no known letter: refused in words' ((-not $r.Ok) -and $r.Error -like '*cannot tell which drive*') $r.Error

    'E. Put it back in a folder I choose'
    $f2 = Join-Path $t 'Users\x\evil2.exe'; 'bad2' | Out-File -LiteralPath $f2 -Encoding ascii
    $b = New-IqBatch ($t + '\')   # the first batch was removed with its last item
    $m2 = Move-IqToQuarantine -Path $f2 -Batch $b -Threat 'Test.Moved' -Tool 'test'
    $q = [pscustomobject]@{ Moved = $true; OriginalPath = 'D:\Users\x\evil2.exe'; OldLetter = 'D'; NewLetter = 'E'; SameFolderPath = ''
                            Stored = (Join-Path $b $m2.Item.File); Json = (Join-Path $b ($m2.Item.File -replace '\.quarantined$', '.json')); IsFolder = $false; Sha256 = $m2.Item.Sha256
                            Sddl = $m2.Item.Sddl; Attributes = $m2.Item.Attributes }
    $chosen = Join-Path $tmpBase 'chosen'
    $r = Restore-IqItem $q 'Folder' (Join-Path $tmpBase 'no-such-folder')
    Test-It 'a folder that does not exist: refused, file stays in quarantine' ((-not $r.Ok) -and $r.Error -like 'Choose an existing folder*' -and (Test-Path -LiteralPath $q.Stored)) $r.Error
    New-Item -ItemType Directory -Force -Path $chosen | Out-Null
    'in the way' | Out-File -LiteralPath (Join-Path $chosen 'evil2.exe') -Encoding ascii
    $r = Restore-IqItem $q 'Folder' $chosen
    Test-It 'a file of that name already there: never overwritten' ((-not $r.Ok) -and $r.Error -like '*already a file with that name*' -and (Get-Content -LiteralPath (Join-Path $chosen 'evil2.exe')) -eq 'in the way' -and (Test-Path -LiteralPath $q.Stored)) $r.Error
    Remove-Item -LiteralPath (Join-Path $chosen 'evil2.exe') -Force
    $r = Restore-IqItem $q 'Folder' $chosen
    Test-It 'the chosen folder: the file is there under its own name, the record is gone' ($r.Ok -and (Test-Path -LiteralPath (Join-Path $chosen 'evil2.exe')) -and -not (Test-Path -LiteralPath $q.Json)) $r.Error
    Test-It 'the same SHA-256 as when it was quarantined' ((Get-FileHash -LiteralPath (Join-Path $chosen 'evil2.exe')).Hash -eq $m2.Item.Sha256)

    'F. The window: what the two buttons say'
    $a = [pscustomobject]@{ Moved = $true; OldLetter = 'D'; NewLetter = 'E'; SameFolderPath = 'E:\a' }
    $c = Get-VsMovedChoiceText @($a)
    Test-It 'button texts as decided' ($c.SameText -eq 'Put it back on E: (same folder)' -and $c.FolderText -eq 'Put it back in a folder I choose...' -and $c.SameOk) ($c | Out-String)
    Test-It 'the box says which letters' ($c.Lines[0] -eq 'This Windows had the letter D: when the file was quarantined; it is E: now.')
    $c2 = Get-VsMovedChoiceText @($a, [pscustomobject]@{ Moved = $true; OldLetter = 'F'; NewLetter = 'G'; SameFolderPath = 'G:\b' })
    Test-It 'files that need different letters: same-folder button off, folder choice stays' (-not $c2.SameOk -and ($c2.Lines -join ' ') -like '*2 files*')
    $c3 = Get-VsMovedChoiceText @([pscustomobject]@{ Moved = $true; OldLetter = 'F'; NewLetter = ''; SameFolderPath = '' })
    Test-It 'no known letter: same-folder button off' (-not $c3.SameOk)
    $src = [System.IO.File]::ReadAllText($vs)
    Test-It 'Undo asks (Show-VsMovedChoice) before it puts back, and passes the choice on' ($src.Contains('Show-VsMovedChoice $moved') -and $src.Contains('Restore-IqItem $q $mode $toFolder'))
    Test-It 'the old refusal text is gone from the library' (-not ([System.IO.File]::ReadAllText((Join-Path $repo 'owntools\IanitorQuarantine.ps1'))).Contains('Copy it back yourself'))
} catch {
    $fail++; 'FAIL  unexpected: ' + $_.Exception.Message + ' at line ' + $_.InvocationInfo.ScriptLineNumber
} finally {
    Remove-Item -LiteralPath $tmpBase -Recurse -Force -ErrorAction SilentlyContinue
}
'FAILURES: ' + $fail
exit $fail
