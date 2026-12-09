@echo off
rem Part 6: TD3: wipes the GPT of the 2 GB scratch disk (td.ps1 -Do wipe). Nothing to type. Log: <stick>\ianitorpe\logs\td-wipe-*.txt
X:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0td.ps1" -Do wipe
echo.
echo Done. Take a screenshot of this window.
pause
