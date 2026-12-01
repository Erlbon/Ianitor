@echo off
rem PEroxide prototype test inside the IanitorPE (feature thread, 1 Dec 2026). PREVIEW ONLY: nothing is deleted.
rem Builds a fake offline Windows under this folder, previews every BleachBit option against it, and writes the
rem result to \ianitorpe\logs\peroxide-test.txt on the stick (Run-IanitorVm.ps1 -Logs copies it to the host).
setlocal
set "HERE=%~dp0"
set "LOGS=%~dp0..\logs"
if not exist "%LOGS%" mkdir "%LOGS%"
echo PEroxide PE test %DATE% %TIME% > "%LOGS%\peroxide-test.txt"
"%HERE%engine\python.exe" -I -c "import sys, struct; print(sys.version); print(struct.calcsize('P') * 8, 'bit')" >> "%LOGS%\peroxide-test.txt" 2>&1
"%HERE%engine\python.exe" -I "%HERE%fake_target_test.py" "%HERE%." >> "%LOGS%\peroxide-test.txt" 2>&1
echo exit code %ERRORLEVEL% >> "%LOGS%\peroxide-test.txt"
copy /y "%HERE%preview.txt" "%LOGS%\peroxide-preview.txt" > nul 2>&1
copy /y "%HERE%preview.err" "%LOGS%\peroxide-preview-err.txt" > nul 2>&1
type "%LOGS%\peroxide-test.txt"
echo.
echo Done. Result: %LOGS%\peroxide-test.txt
endlocal
