@echo off
rem Part 7: does PhotoRec run at all in the PE? Lists partitions only, recovers nothing (prtest.ps1). Nothing to type.
X:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0prtest.ps1"
echo.
echo Done. Take a screenshot of this window (scroll up for the top part).
pause
