@echo off
rem Round 1, R9: switches Roda's "Force software rendering" ON in Roda's saved settings (rsoft.ps1). Nothing to type.
rem Run from the stick: E:\t\rsoft   (E:\t\rsoft-off sets it back)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0rsoft.ps1"
echo.
echo Done. Take a screenshot of this window.
pause
