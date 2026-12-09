@echo off
rem Round 1, R9: switches Roda's "Force software rendering" back OFF (rsoft.ps1 -Off). Nothing to type.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0rsoft.ps1" -Off
echo.
echo Done. Take a screenshot of this window.
pause
