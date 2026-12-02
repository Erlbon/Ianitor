<#
  fake-tool.ps1 - stands in for every builder job in tests (ianitor-builder.ps1 -TestTool). Nothing is downloaded,
  installed or built. First argument = the job's name (esd, tools, engine, catalog, pinget, signatures, install-<id>).
  Set IANITOR_FAKE=fail to make the engine fail at its DISM stage. ASCII only.
#>
param([string]$Job)
function Say([string]$s) { [Console]::Out.WriteLine($s) }
function Steps([int]$From, [int]$To, [int]$Ms) { if ($env:IANITOR_FAKE_SLOW) { $Ms = $Ms * [int]$env:IANITOR_FAKE_SLOW }; for ($p = $From; $p -le $To; $p += 10) { Say ('IANITOR-PCT ' + $p); Start-Sleep -Milliseconds $Ms } }
switch -Wildcard ($Job) {
    'esd' {
        Say "IANITOR-STAGE 1 2 safe Reading Microsoft's list of Windows downloads"; Say 'Catalog already here (fake)'
        Say 'IANITOR-STAGE 2 2 safe Downloading Windows 26100.4349 (English (United States), 4.4 GB) from Microsoft'
        Steps 0 100 40; Say 'Saved and hash checked (fake)'; Say 'IANITOR-RESULT ok Windows 26100.4349 downloaded and checked.'
    }
    'tools' {
        $t = @('RodaPE desktop', 'Dossier', '7-Zip', 'Notepad++')
        for ($i = 0; $i -lt $t.Count; $i++) { Say ('IANITOR-STAGE ' + ($i + 1) + ' ' + $t.Count + ' safe Fetching ' + $t[$i] + ' from its maker'); Steps 0 100 15 }
        Say 'IANITOR-RESULT warn Fetched; left out (no pinned link yet): SumatraPDF, TestDisk and PhotoRec, CrystalDiskInfo.'
    }
    'engine' {
        $st = @(@('safe', 'Copying Windows PE from the ADK (copype)'), @('unsafe', 'Adding PowerShell, WMI and storage parts (DISM)'),
                @('unsafe', 'Adding the Wi-Fi stack from the Windows image'), @('unsafe', 'Adding RodaPE, the panel and the tools'),
                @('unsafe', 'Saving the image (DISM unmount, commit)'), @('safe', 'Making the ISO (MakeWinPEMedia)'))
        for ($i = 0; $i -lt $st.Count; $i++) {
            Say ('IANITOR-STAGE ' + ($i + 1) + ' ' + $st.Count + ' ' + $st[$i][0] + ' ' + $st[$i][1])
            Say ('Deployment Image Servicing and Management tool (fake line ' + ($i + 1) + ')')
            if ($env:IANITOR_FAKE -eq 'fail' -and $i -eq 1) { Say 'Error: 87'; Say 'IANITOR-RESULT fail DISM could not add WinPE-PowerShell (error 87). The image was discarded.'; exit 1 }
            Steps 0 100 15
        }
        Say 'IANITOR-OUTPUT output\Ianitor.iso'
        Say 'IANITOR-RESULT ok Ianitor.iso is ready (612 MB).'
    }
    'catalog' { Say "IANITOR-STAGE 1 1 safe Reading Microsoft's list"; Say 'IANITOR-RESULT ok Catalog ready.' }
    'pinget' { Say 'IANITOR-STAGE 1 1 safe Fetching pinget 0.14.1'; Steps 0 100 20; Say 'IANITOR-RESULT ok pinget is ready.' }
    'signatures' { Say 'IANITOR-STAGE 1 1 safe Fetching the virus signatures (fake)'; Steps 0 100 20; Say 'IANITOR-RESULT ok Virus signatures ready (fake).' }
    'install-*' { for ($p = 0; $p -le 100; $p += 20) { Say ('  Installing ... ' + $p + '%'); Start-Sleep -Milliseconds 40 }; Say 'Successfully installed (fake)' }
    default { Say ('fake-tool: unknown job ' + $Job); exit 2 }
}
exit 0
