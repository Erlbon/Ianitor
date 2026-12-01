# Test-QuarantineUndo.ps1 - puts back everything in the fake target's quarantine with the module's Undo, and checks
# each file came back to its place with the same SHA-256 and permissions. Then quarantines one file again and deletes
# it for good, on a COPY. Test tool, fake tree only; ASCII only.
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'owntools\IanitorQuarantine.ps1')
$root = (Join-Path $PSScriptRoot 'fake-target') + [IO.Path]::DirectorySeparatorChar
$items = @(Get-IqItems $root)
'items in quarantine: ' + $items.Count
$fail = 0
foreach ($q in $items) {
    $r = Restore-IqItem $q
    $back = Test-Path -LiteralPath $q.OriginalPath
    $same = $false; $acl = $false
    if ($back) {
        $same = (Get-FileHash -LiteralPath $q.OriginalPath -Algorithm SHA256).Hash -eq $q.Sha256
        $acl = (Get-Acl -LiteralPath $q.OriginalPath).Sddl -eq $q.Sddl
    }
    $ok = $r.Ok -and $back -and $same -and $acl
    if (-not $ok) { $fail++ }
    ('{0}  {1}  hash={2} acl={3} {4}' -f $(if ($ok) { 'OK  ' } else { 'FAIL' }), $q.OriginalPath.Substring($root.Length), $same, $acl, $r.Error)
}
'left in quarantine: ' + @(Get-IqItems $root).Count
# delete-for-good on a throwaway copy
$tmp = Join-Path $root 'ProgramData\OldApp\delete-me.txt'
'throwaway' | Out-File -LiteralPath $tmp -Encoding ascii
$b = New-IqBatch $root
$m = Move-IqToQuarantine -Path $tmp -Batch $b -Threat 'Test.Delete' -Tool 'test'
$d = Remove-IqItem (@(Get-IqItems $root) | Where-Object { $_.OriginalPath -eq $tmp })[0]
'delete test: moved=' + $m.Ok + ' deleted=' + $d.Ok + ' gone=' + (-not (Test-Path -LiteralPath $tmp)) + ' batch removed=' + (-not (Test-Path -LiteralPath $b))
# Undo must refuse to overwrite a file that appeared at the original place
$tmp2 = Join-Path $root 'ProgramData\OldApp\refuse.txt'
'one' | Out-File -LiteralPath $tmp2 -Encoding ascii
$b2 = New-IqBatch $root
$null = Move-IqToQuarantine -Path $tmp2 -Batch $b2 -Threat 'Test.Refuse' -Tool 'test'
'two' | Out-File -LiteralPath $tmp2 -Encoding ascii
$q2 = (@(Get-IqItems $root) | Where-Object { $_.OriginalPath -eq $tmp2 })[0]
$r2 = Restore-IqItem $q2
'refuse test: ok=' + $r2.Ok + ' error="' + $r2.Error + '" kept new file=' + ((Get-Content -LiteralPath $tmp2) -eq 'two')
$null = Remove-IqItem $q2; Remove-Item -LiteralPath $tmp2 -Force
'FAILURES: ' + $fail
