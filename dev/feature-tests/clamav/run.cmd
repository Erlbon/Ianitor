@echo off
rem ClamAV prototype test inside the IanitorPE (feature thread, 1 Dec 2026). READ ONLY: nothing is moved or deleted.
rem 1) our harmless marker file found by our own test signature (also under a folder with a Norwegian letter);
rem 2) the same with PUA signatures on; 3) a timing scan of X:\Windows\System32; 4) freshclam without network.
rem Result: \ianitorpe\logs\clamav-test.txt on the stick (Run-IanitorVm.ps1 -Logs copies it to the host).
setlocal
set "HERE=%~dp0"
set "LOGS=%~dp0..\logs"
set "OUT=%LOGS%\clamav-test.txt"
set "PS=X:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%PS%" set "PS=powershell.exe"
set "M=%HERE%Measure-Scan.ps1"
if not exist "%LOGS%" mkdir "%LOGS%"
echo ClamAV PE test %DATE% %TIME% > "%OUT%"
echo. >> "%OUT%"
echo === 1. marker test, PUA off >> "%OUT%"
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%M%" -Engine "%HERE%engine" -Database "%HERE%db" -ExtraDb "%HERE%testsig\ianitor-test.hdb" -Target "%HERE%fake-target" >> "%OUT%" 2>&1
echo. >> "%OUT%"
echo === 2. marker test, PUA on >> "%OUT%"
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%M%" -Engine "%HERE%engine" -Database "%HERE%db" -ExtraDb "%HERE%testsig\ianitor-test.hdb" -Target "%HERE%fake-target" -Pua >> "%OUT%" 2>&1
echo. >> "%OUT%"
echo === 3. timing scan of X:\Windows\System32, PUA on >> "%OUT%"
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%M%" -Engine "%HERE%engine" -Database "%HERE%db" -Target "X:\Windows\System32" -Pua >> "%OUT%" 2>&1
echo. >> "%OUT%"
echo === 4. freshclam with no network (expect a clean failure, no hang) >> "%OUT%"
"%HERE%engine\freshclam.exe" --config-file="%HERE%conf\freshclam.conf" --datadir="%HERE%db" >> "%OUT%" 2>&1
echo freshclam exit code %ERRORLEVEL% >> "%OUT%"
type "%OUT%"
echo.
echo Done. Result: %OUT%
endlocal
