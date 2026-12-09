@echo off
rem Part 6: TD4/TP4: damages the NTFS boot sector of the 2 GB scratch disk (td.ps1 -Do boot). Nothing to type. Log: <stick>\ianitorpe\logs\td-boot-*.txt
X:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0td.ps1" -Do boot
echo.
echo Done. Take a screenshot of this window.
pause
