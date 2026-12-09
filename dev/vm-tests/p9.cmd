@echo off
rem Part 9: copies the PE's logs (X:\*.log) and the round's reports to <stick>\ianitorpe\logs, ready for -Logs on the host.
setlocal
set "S=%~d0"
set "L=%S%\ianitorpe\logs"
if not exist "%L%" md "%L%"
copy /y X:\*.log "%L%\" >nul && echo PE logs copied.
copy /y "%S%\ianitorpe\reports\*" "%L%\" >nul 2>&1 && echo Reports copied.
dir /b "%L%"
echo.
echo Done. Now run -Logs on the host.
pause
