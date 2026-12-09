@echo off
rem Part 7, second check: what PhotoRec-I's own runs left, and PhotoRec on \\.\PhysicalDriveN (prtest.ps1 -Round 2). Nothing to type.
X:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0prtest.ps1" -Round 2
echo.
echo Done. Take a screenshot of this window (scroll up for the top part).
pause
