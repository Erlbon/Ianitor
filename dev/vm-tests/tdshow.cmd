@echo off
rem Part 6: shows the 2 GB scratch disk (writes nothing) (td.ps1 -Do show). Nothing to type. Log: <stick>\ianitorpe\logs\td-show-*.txt
X:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0td.ps1" -Do show
echo.
echo Done. Take a screenshot of this window.
pause
