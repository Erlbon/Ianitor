@echo off
rem Ianitor's FALLBACK start menu (28 Nov 2026). The real menu is the panel ianitor-menu.ps1 (design B); winpeshl.ini
rem starts this one with "nobg" only when the panel cannot run (the desktop is drawn by then), and starts it again
rem when it is closed. Started without "nobg" it draws the desktop first, as before.
title IanitorPE
if /i "%~1"=="nobg" goto menu
echo Preparing the desktop (reading this PC's facts, up to 20 seconds for the network) ...
powershell -NoProfile -ExecutionPolicy Bypass -File X:\Windows\System32\ianitor-notae.ps1 > X:\ianitor-notae.log 2>&1
:menu
cls
echo.
echo   IanitorPE - the normal menu could not start. Choose:
echo.
echo     1   Start the desktop
echo     2   Install Windows from an ISO file on the stick
echo     3   Install Windows from the folders on the stick
echo     4   Command Prompt
echo     5   Restart the PC
echo.
set C=
set /p C=  Number, then Enter:
if "%C%"=="1" goto roda
if "%C%"=="2" call X:\Windows\System32\ianitor-isotest.cmd
if "%C%"=="3" call X:\Windows\System32\w11ppi-start.cmd
if "%C%"=="4" start "Ianitor prompt" cmd /k
rem 2607A2 rule (no PE assumption): WinPE's wpeutil where it exists, else Windows' shutdown.exe
if "%C%"=="5" if exist "%SystemRoot%\System32\wpeutil.exe" (wpeutil reboot) else (shutdown /r /t 0)
goto menu
:roda
echo Starting the desktop ...
start "" "X:\Program Files\Roda\Roda.exe"
echo Desktop started. This menu stays open behind it.
timeout /t 3 >nul
goto menu
