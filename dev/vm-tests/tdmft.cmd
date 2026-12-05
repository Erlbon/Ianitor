@echo off
rem Part 6, TP4: damages MFT record 0 of the 2 GB scratch disk, then TestDisk repairmft: dry run, Enter, repair (td.ps1 -Do mft).
rem Only Enter to press. Log: <stick>\ianitorpe\logs\td-mft-*
X:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0td.ps1" -Do mft
echo.
echo Done. Take a screenshot of this window.
pause
