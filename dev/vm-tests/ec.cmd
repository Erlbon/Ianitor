@echo off
rem Round 1, part 9 (error catch, 8f897aa): forces one error in a second panel and one in About PE.
rem Nothing to type. Results and copies of the logs go to <stick>\t\ec. Run from the stick: E:\t\ec
setlocal
set "S=%~d0"
set "R=%S%\t\ec"
set "W=X:\Windows\Web\Ianitor"
if not exist "%R%" md "%R%"
if not exist X:\t md X:\t

echo === A: second panel with a forced error (closes by itself after 15 s) ===
echo Watch it: there must be NO .NET error box; the message line says "Unexpected error ... vm1".
set "IANITOR_TEST_THROW=vm1"
rem the panel lives in System32 (pe\panel), not in Web\Ianitor (round 1, 5 Dec 22:49: "-File ... does not exist")
powershell -NoProfile -ExecutionPolicy Bypass -File X:\Windows\System32\ianitor-menu.ps1 -AutoCloseSeconds 15
set "IANITOR_TEST_THROW="
copy /y X:\ianitor-menu.log "%R%\ianitor-menu.log" >nul 2>&1
findstr /c:"vm1" "%R%\ianitor-menu.log" >nul 2>&1 && (echo A: PASS - vm1 is in ianitor-menu.log) || (echo A: NOT FOUND - vm1 is not in ianitor-menu.log. The panel runs one copy only, ianitor-menu.ps1 Local\IanitorMenu mutex: a second start just brings the first back, so A is "not testable this way")

echo.
echo === B: About PE with a forced error (ends by itself, no window expected) ===
set "IANITOR_TEST_THROW=vm2"
powershell -NoProfile -ExecutionPolicy Bypass -File "%W%\ianitor-aboutpe.ps1" -RenderPng X:\t\a.png
set "IANITOR_TEST_THROW="
copy /y X:\t\a.png.error.txt "%R%\" >nul 2>&1
copy /y X:\t\ianitor-aboutpe-*.txt "%R%\" >nul 2>&1
rem the check is done by PowerShell: the findstr version said FAIL on 5 Dec 22:52 while the file held both texts
for /f %%v in ('powershell -NoProfile -Command "$t = ''; try { $t = [IO.File]::ReadAllText('%R%\a.png.error.txt') } catch { }; if ($t -match 'vm2' -and $t -match 'You can keep working') { 'PASS' } else { 'FAIL' }"') do set "B=%%v"
echo B: %B% (a.png.error.txt must hold "vm2" and "You can keep working"). The file says:
type "%R%\a.png.error.txt"

echo.
dir /b "%R%"
echo Done. Take a screenshot of this window.
pause
