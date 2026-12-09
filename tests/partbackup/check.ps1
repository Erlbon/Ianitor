<#
  tests\partbackup\check.ps1 - checks owntools\IanitorPartBackup.ps1 on IMAGE FILES only (no disk is opened).
  Usage:  & '<repo>\tests\partbackup\check.ps1' -Work '<scratch folder>' -Sgdisk '<folder>\sgdisk64.exe'
  Exit code = number of failures. ASCII only.
  1 GPT image (sgdisk64): backup leaves the image unchanged; both tables wiped; raw restore -> sgdisk -p identical, -v clean
  2 GPT: the same with -UseSgdisk (sgdisk --load-backup)
  3 MBR image with 1 primary + extended with 2 logicals, first partition at sector 63: backup finds both EBRs; MBR and
    EBRs wiped; marker data written at sector 63..; restore puts back exactly the table sectors, marker survives
  4 refusals: wrong size, changed backup file, disk-kind mismatch
#>
param([Parameter(Mandatory = $true)][string]$Work, [Parameter(Mandatory = $true)][string]$Sgdisk)
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'owntools\IanitorPartBackup.ps1')
$script:fails = 0
function Check([string]$what, [bool]$ok) { if ($ok) { Write-Host ('PASS ' + $what) } else { Write-Host ('FAIL ' + $what) -ForegroundColor Red; $script:fails++ } }
function Sha([string]$f) { (Get-FileHash -Algorithm SHA256 -LiteralPath $f).Hash }
function New-Img([string]$p, [long]$size) { $fs = [IO.File]::Create($p); $fs.SetLength($size); $fs.Close() }
function Zero([string]$p, [long]$off, [int]$len) { $fs = [IO.File]::Open($p, 'Open', 'ReadWrite'); $fs.Position = $off; $fs.Write((New-Object byte[] $len), 0, $len); $fs.Close() }
function Sg([string[]]$a) {
    # sgdisk64 reads "C:\x.img" as disk C: - pass the image by its bare name from its folder
    $ErrorActionPreference = 'Continue'
    $img = $a[-1]; $rest = @(); if ($a.Count -gt 1) { $rest = $a[0..($a.Count - 2)] }
    Push-Location -LiteralPath (Split-Path -Parent $img)
    try { $o = @(& $Sgdisk @($rest + @(Split-Path -Leaf $img)) 2>&1 | ForEach-Object { [string]$_ }) } finally { Pop-Location }
    return ,$o
}

$run = Join-Path $Work (Get-Date -Format 'yyyyMMdd-HHmmss')
New-Item -ItemType Directory -Force -Path $run | Out-Null
$bk = Join-Path $run 'backups'
Write-Host ('work: ' + $run)

# ---- 1 + 2 GPT
$gpt = Join-Path $run 'gpt.img'
New-Img $gpt (64MB)
[void](Sg @('-o', '-n', '1:2048:+8M', '-t', '1:EF00', '-n', '2:0:+20M', '-t', '2:0700', '-n', '3:0:0', '-t', '3:2700', $gpt))
$p0 = (Sg @('-p', $gpt)) -join "`n"
$h0 = Sha $gpt
$b = Backup-IanitorPartTable -Path $gpt -OutDir $bk -Reason 'test GPT' -Sgdisk $Sgdisk
Check ('1 GPT backup made: ' + $b.Message) ($b.Ok -and $b.Style -eq 'GPT')
Check '1 GPT backup left the image unchanged' ((Sha $gpt) -eq $h0)
Check '1 GPT backup has sgdisk.gpt' (Test-Path (Join-Path $b.Folder 'sgdisk.gpt'))
$info = Get-Content (Join-Path $b.Folder 'info.json') -Raw | ConvertFrom-Json
Check ('1 GPT restore ranges: ' + (@($info.Restore | ForEach-Object { [string]$_.DiskOffset + '+' + $_.Length }) -join ', ')) (@($info.Restore).Count -eq 2)
Zero $gpt 0 (1MB); Zero $gpt (63MB) (1MB)
Check '1 GPT wiped (sgdisk finds no table)' (((Sg @('-p', $gpt)) -join ' ') -match 'Creating new GPT entries')
$r = Restore-IanitorPartTable -Folder $b.Folder -Path $gpt
Check ('1 GPT raw restore: ' + $r.Message) $r.Ok
Check '1 GPT table identical after restore' (((Sg @('-p', $gpt)) -join "`n") -eq $p0)
Check '1 GPT sgdisk -v clean' (((Sg @('-v', $gpt)) -join ' ') -match 'No problems found')
Check '1 GPT image byte-identical to before' ((Sha $gpt) -eq $h0)
Zero $gpt 0 (1MB); Zero $gpt (63MB) (1MB)
$r = Restore-IanitorPartTable -Folder $b.Folder -Path $gpt -UseSgdisk -Sgdisk $Sgdisk
Check ('2 GPT restore with sgdisk: ' + $r.Message) $r.Ok
Check '2 GPT table identical after sgdisk restore' (((Sg @('-p', $gpt)) -join "`n") -eq $p0)

# ---- 3 MBR with extended partition, first partition at sector 63
$mbr = Join-Path $run 'mbr.img'
New-Img $mbr (64MB)
function Set-Entry([byte[]]$s, [int]$i, [byte]$type, [uint32]$lba, [uint32]$cnt) {
    $o = 446 + 16 * $i; $s[$o + 4] = $type
    [Array]::Copy([BitConverter]::GetBytes($lba), 0, $s, $o + 8, 4); [Array]::Copy([BitConverter]::GetBytes($cnt), 0, $s, $o + 12, 4)
}
function Put([string]$p, [long]$off, [byte[]]$d) { $fs = [IO.File]::Open($p, 'Open', 'ReadWrite'); $fs.Position = $off; $fs.Write($d, 0, $d.Length); $fs.Close() }
$m = New-Object byte[] 512; $m[510] = 0x55; $m[511] = 0xAA; [Array]::Copy([BitConverter]::GetBytes([uint32]0x1234ABCD), 0, $m, 440, 4)
Set-Entry $m 0 0x07 63 40000          # primary NTFS at sector 63 (old style)
Set-Entry $m 1 0x0F 40960 80000       # extended
$e1 = New-Object byte[] 512; $e1[510] = 0x55; $e1[511] = 0xAA
Set-Entry $e1 0 0x07 63 30000; Set-Entry $e1 1 0x05 40000 40000   # logical 1, link to the next EBR (relative to the extended start)
$e2 = New-Object byte[] 512; $e2[510] = 0x55; $e2[511] = 0xAA
Set-Entry $e2 0 0x0B 63 30000
Put $mbr 0 $m; Put $mbr (40960 * 512) $e1; Put $mbr ((40960 + 40000) * 512) $e2
$b = Backup-IanitorPartTable -Path $mbr -OutDir $bk -Reason 'test MBR'
Check ('3 MBR backup made: ' + $b.Message) ($b.Ok -and $b.Style -eq 'MBR')
$info = Get-Content (Join-Path $b.Folder 'info.json') -Raw | ConvertFrom-Json
Check ('3 MBR restore ranges: ' + (@($info.Restore | ForEach-Object { [string]$_.DiskOffset + '+' + $_.Length }) -join ', ')) (@($info.Restore).Count -eq 3)
Zero $mbr 0 512; Zero $mbr (40960 * 512) 512; Zero $mbr ((40960 + 40000) * 512) 512
$marker = New-Object byte[] 4096; for ($i = 0; $i -lt 4096; $i++) { $marker[$i] = [byte](($i * 7) % 251) }
Put $mbr (63 * 512) $marker   # data of the first partition, changed after the backup: a restore must not touch it
$r = Restore-IanitorPartTable -Folder $b.Folder -Path $mbr
Check ('3 MBR restore: ' + $r.Message) $r.Ok
$fs = [IO.File]::OpenRead($mbr)
$got0 = New-Object byte[] 512; $fs.Position = 0; [void]$fs.Read($got0, 0, 512)
$gotE1 = New-Object byte[] 512; $fs.Position = 40960 * 512; [void]$fs.Read($gotE1, 0, 512)
$gotE2 = New-Object byte[] 512; $fs.Position = (40960 + 40000) * 512; [void]$fs.Read($gotE2, 0, 512)
$gotM = New-Object byte[] 4096; $fs.Position = 63 * 512; [void]$fs.Read($gotM, 0, 4096)
$fs.Close()
Check '3 MBR sector 0 back' ([BitConverter]::ToString($got0) -eq [BitConverter]::ToString($m))
Check '3 both EBRs back' (([BitConverter]::ToString($gotE1) -eq [BitConverter]::ToString($e1)) -and ([BitConverter]::ToString($gotE2) -eq [BitConverter]::ToString($e2)))
Check '3 partition data at sector 63 untouched by the restore' ([BitConverter]::ToString($gotM) -eq [BitConverter]::ToString($marker))

# ---- 4 refusals
$other = Join-Path $run 'other.img'; New-Img $other (32MB)
$r = Restore-IanitorPartTable -Folder $b.Folder -Path $other
Check ('4 wrong size refused: ' + $r.Message) ((-not $r.Ok) -and $r.Message -match 'Nothing written')
Check '4 wrong-size image still all zero' ((Sha $other) -eq (Get-FileHash -InputStream ([IO.MemoryStream]::new((New-Object byte[] (32MB)))) -Algorithm SHA256).Hash)
$h = Sha $mbr
Add-Content -LiteralPath (Join-Path $b.Folder 'head.bin') -Value 'x'
$r = Restore-IanitorPartTable -Folder $b.Folder -Path $mbr
Check ('4 changed backup refused: ' + $r.Message) ((-not $r.Ok) -and ((Sha $mbr) -eq $h))
$l = @(Get-IanitorPartBackups -OutDir $bk)
Check ('4 listing finds ' + $l.Count + ' backups') ($l.Count -eq 2)

# ---- 5 protective MBR + damaged primary GPT: saved from the backup GPT, primary rebuilt (review fix 5)
$g5 = Join-Path $run 'gpt5.img'
New-Img $g5 (64MB)
[void](Sg @('-o', '-n', '1:2048:+8M', '-t', '1:EF00', '-n', '2:0:0', '-t', '2:0700', $g5))
$p5 = (Sg @('-p', $g5)) -join "`n"
Zero $g5 512 512                                  # primary header gone, entries and backup intact
$b = Backup-IanitorPartTable -Path $g5 -OutDir $bk -Reason 'test damaged primary'
$info = Read-PbInfo $b.Folder
Check ('5 damaged primary saved as GPT: ' + $b.Message) ($b.Ok -and $b.Style -eq 'GPT' -and (Test-Path (Join-Path $b.Folder 'gpt-primary-rebuilt.bin')))
Zero $g5 0 (1MB); Zero $g5 (63MB) (1MB)
$r = Restore-IanitorPartTable -Folder $b.Folder -Path $g5
Check ('5 restore with the rebuilt primary: ' + $r.Message) $r.Ok
Check '5 table identical to the original' (((Sg @('-p', $g5)) -join "`n") -eq $p5)
Check '5 sgdisk -v clean (both headers good again)' (((Sg @('-v', $g5)) -join ' ') -match 'No problems found')

# ---- 6 4096-byte sectors, MBR with one EBR: whole-sector areas (review fix 3)
$k4 = Join-Path $run 'mbr4k.img'
New-Img $k4 (64MB)
$m4 = New-Object byte[] 4096; $m4[510] = 0x55; $m4[511] = 0xAA
Set-Entry $m4 0 0x07 256 2000; Set-Entry $m4 1 0x0F 4096 8000
$x4 = New-Object byte[] 4096; $x4[510] = 0x55; $x4[511] = 0xAA; Set-Entry $x4 0 0x07 8 4000
for ($i = 1000; $i -lt 1010; $i++) { $m4[$i] = 0x5A; $x4[$i] = 0xA5 }   # bytes beyond 512 inside the sector
Put $k4 0 $m4; Put $k4 (4096 * 4096) $x4
$b = Backup-IanitorPartTable -Path $k4 -OutDir $bk -Reason 'test 4Kn' -SectorSize 4096
$info = Read-PbInfo $b.Folder
Check ('6 4Kn MBR backup: ' + (@($info.Restore | ForEach-Object { [string]$_.DiskOffset + '+' + $_.Length }) -join ', ')) ($b.Ok -and @($info.Restore).Count -eq 2 -and [int]$info.Restore[0].Length -eq 4096)
Zero $k4 0 4096; Zero $k4 (4096 * 4096) 4096
$r = Restore-IanitorPartTable -Folder $b.Folder -Path $k4
$fs = [IO.File]::OpenRead($k4); $g0 = New-Object byte[] 4096; [void]$fs.Read($g0, 0, 4096); $fs.Position = 4096 * 4096; $g1 = New-Object byte[] 4096; [void]$fs.Read($g1, 0, 4096); $fs.Close()
Check ('6 4Kn restore: ' + $r.Message) ($r.Ok -and [BitConverter]::ToString($g0) -eq [BitConverter]::ToString($m4) -and [BitConverter]::ToString($g1) -eq [BitConverter]::ToString($x4))

# ---- 7 EBR chain that loops back to itself (review fix 7)
$lp = Join-Path $run 'loop.img'
New-Img $lp (64MB)
$ml = New-Object byte[] 512; $ml[510] = 0x55; $ml[511] = 0xAA; Set-Entry $ml 0 0x0F 2048 60000
$el = New-Object byte[] 512; $el[510] = 0x55; $el[511] = 0xAA; Set-Entry $el 0 0x07 63 1000; Set-Entry $el 1 0x05 0 60000   # link to itself
Put $lp 0 $ml; Put $lp (2048 * 512) $el
$b = Backup-IanitorPartTable -Path $lp -OutDir $bk -Reason 'test loop'
$info = Read-PbInfo $b.Folder
Check ('7 looping EBR chain stopped: ' + ($info.Notes -join ' / ')) ($b.Ok -and @($info.Restore).Count -eq 2 -and (($info.Notes -join ' ') -match 'loops back'))

# ---- 8 info.json edited to steer a write elsewhere: refused before writing (review fixes 1 + 2)
$b = Backup-IanitorPartTable -Path $mbr -OutDir $bk -Reason 'test tamper'
$ij = Join-Path $b.Folder 'info.json'
$txt = [IO.File]::ReadAllText($ij)
$bad = $txt -replace '("DiskOffset":\s+)20971520\b', '${1}31457280'   # in Files and in Restore, so the two still agree
[IO.File]::WriteAllText($ij, $bad, (New-Object Text.UTF8Encoding($true)))
$h = Sha $mbr
$r = Restore-IanitorPartTable -Folder $b.Folder -Path $mbr
Check ('8 moved area refused: ' + $r.Message) ((-not $r.Ok) -and $r.Message -match 'Nothing written' -and (Sha $mbr) -eq $h -and $bad -ne $txt)
# (edit the parsed object, not the text: pwsh 7 randomises the key order of a hashtable, so a text pattern on
# "File" followed by "FileOffset" only matched on some runs)
$o2 = $txt | ConvertFrom-Json
foreach ($rr in @($o2.Restore)) { if ([string]$rr.File -eq 'ebr-20971520.bin') { $rr.File = '..\x.bin' } }
$bad2 = $o2 | ConvertTo-Json -Depth 6
[IO.File]::WriteAllText($ij, $bad2, (New-Object Text.UTF8Encoding($true)))
$r = Restore-IanitorPartTable -Folder $b.Folder -Path $mbr
Check ('8 area from an unlisted file refused: ' + $r.Message) ((-not $r.Ok) -and (Sha $mbr) -eq $h -and $bad2 -ne $txt)

# ---- 9 dynamic disk (MBR type 0x42): saved, never restored, not listed (561A)
$dy = Join-Path $run 'dyn.img'
New-Img $dy (32MB)
$md = New-Object byte[] 512; $md[510] = 0x55; $md[511] = 0xAA; Set-Entry $md 0 0x42 63 60000
Put $dy 0 $md
$b = Backup-IanitorPartTable -Path $dy -OutDir $bk -Reason 'test dynamic'
$r = Restore-IanitorPartTable -Folder $b.Folder -Path $dy
Check ('9 dynamic disk refused: ' + $r.Message) ($b.Ok -and (-not $r.Ok) -and $r.Message -match 'dynamic')

# ---- 10 a disk with no table: kept, but not in the Restore list (559A)
$raw = Join-Path $run 'raw.img'
New-Img $raw (16MB)
$b = Backup-IanitorPartTable -Path $raw -OutDir $bk -Reason 'test raw'
$def = @(Get-IanitorPartBackups -OutDir $bk | Where-Object { $_.Folder -eq $b.Folder })
$all = @(Get-IanitorPartBackups -OutDir $bk -All | Where-Object { $_.Folder -eq $b.Folder })
Check '10 no-table backup hidden, listed with -All' ($b.Ok -and $b.Style -eq 'RAW' -and $def.Count -eq 0 -and $all.Count -eq 1)
$dyn = @(Get-IanitorPartBackups -OutDir $bk | Where-Object { $_.Reason -eq 'test dynamic' })
Check '10 dynamic backup not in the Restore list' ($dyn.Count -eq 0)

# ---- 11 GPT damaged in both copies: nothing to restore
$g11 = Join-Path $run 'gpt11.img'
New-Img $g11 (64MB)
[void](Sg @('-o', '-n', '1:2048:0', '-t', '1:0700', $g11))
Zero $g11 512 512; Zero $g11 (64MB - 512) 512
$b = Backup-IanitorPartTable -Path $g11 -OutDir $bk -Reason 'test both damaged'
$r = Restore-IanitorPartTable -Folder $b.Folder -Path $g11
Check ('11 both GPT copies damaged: ' + $b.Style + ', ' + $r.Message) ($b.Ok -and $b.Style -eq 'GPT-damaged' -and -not $r.Ok)

Write-Host ('failures: ' + $script:fails)
exit $script:fails
