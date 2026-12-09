@echo off
rem Part 10, Vigil: runs p10.ps1 from the stick with no typing. Results: <stick>\ianitorpe\logs\p10-<time>.txt (+ pictures).
rem Reads the installed Windows only; writes only to the stick's logs folder. See p10.ps1 for what it checks.
setlocal
set "P=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
rem Stick staged by hand on an older PE (no Vigil in it): the files sit beside this script in t\Vigil and t\web.
if exist "%~dp0Vigil\vigil.exe" (
  "%P%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0p10.ps1" -Web "%~dp0web" -Exe "%~dp0Vigil\vigil.exe"
) else (
  "%P%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0p10.ps1"
)
echo.
echo Part 10 finished. Open the newest p10-*.txt in %~d0\ianitorpe\logs
