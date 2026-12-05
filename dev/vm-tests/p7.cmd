@echo off
rem Part 7, boot repair round 2: list the firmware boot entries after the cold start, so they can be compared with the
rem list before it. Writes nothing to the firmware. Result: <stick>\ianitorpe\logs\p7-firmware-<time>.txt
setlocal
set "S=%~d0"
set "L=%S%\ianitorpe\logs"
if not exist "%L%" md "%L%"
for /f "tokens=1-3 delims=:.," %%a in ("%time: =0%") do set "T=%%a%%b%%c"
set "F=%L%\p7-firmware-%T%.txt"
echo Part 7: firmware boot entries after the cold start > "%F%"
echo. >> "%F%"
bcdedit /enum firmware >> "%F%" 2>&1
type "%F%"
echo.
echo Saved to %F%
echo Look for: is "EFI Network" back? Is the stick still first in the order?
pause
