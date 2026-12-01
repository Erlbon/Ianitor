@echo off
rem Ianitor's FALLBACK start menu (28 Nov 2026). The real menu is the panel ianitor-menu.ps1 (design B); winpeshl.ini
rem starts this one with "nobg" only when the panel cannot run (the desktop is drawn by then), and starts it again
rem when it is closed. Started without "nobg" it draws the desktop first, as before.
title Ianitor test
if /i "%~1"=="nobg" goto menu
echo Preparing the desktop (reading this PC's facts, up to 20 seconds for the network) ...
powershell -NoProfile -ExecutionPolicy Bypass -File X:\Windows\System32\ianitor-notae.ps1 > X:\ianitor-notae.log 2>&1
:menu
cls
echo.
echo   Ianitor test PE
echo.
echo     1   Cairo desktop
echo     2   Install Windows from an ISO FILE on the stick  (ISO route test)
echo     3   W11PPI install from the stick folders  (w11ppi-start)
echo     4   command prompt
echo     5   diagnose Dossier (DLL probe + Qt log to the stick)
echo     9   restart
echo.
set C=
set /p C=  Number, then Enter:
if "%C%"=="1" goto cairo
if "%C%"=="2" call X:\Windows\System32\ianitor-isotest.cmd
if "%C%"=="3" call X:\Windows\System32\w11ppi-start.cmd
if "%C%"=="4" start "Ianitor prompt" cmd /k
if "%C%"=="5" powershell -NoProfile -ExecutionPolicy Bypass -File X:\Windows\System32\ianitor-dllprobe.ps1
if "%C%"=="9" wpeutil reboot
goto menu
:cairo
echo Starting Cairo ...
start "" "X:\Program Files\Cairo\CairoDesktop.exe"
echo Cairo started (this menu stays open behind it).
timeout /t 3 >nul
goto menu
