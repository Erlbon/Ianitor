@echo off
rem Round 1: copies every Roda log in the PE to <stick>\t\roda-logs and shows the R2/R3 lines and errors (rlog.ps1).
rem Nothing to type. Run from the stick: E:\t\rlog  (WinPE has no findstr: the work is in rlog.ps1, 4 Dec 22:5x)
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0rlog.ps1"
echo.
echo Done. Take a screenshot of this window (scroll up for the top part).
pause
