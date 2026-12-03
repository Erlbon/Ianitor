@echo off
rem w11ppi-start.cmd - "Install Windows" from a W11PPI stick: finds the stick by \w11ppi\stick.id and runs the
rem chosen \win\<name>\setup.exe with its own autounattend.xml. Ianitor's copy of the start script that W11PPI's
rem Stick-Lib.ps1 writes (W11PPI by the same author; copied 1 Dec 2026, decision 165B). Part of Ianitor. Licence: MIT.
setlocal enabledelayedexpansion
title Ianitor - install Windows
set STICK=
set FIRST=
set WANT=
if not defined W11PPI_ID set W11PPI_ID=%SYSTEMROOT%\System32\w11ppi-stick.id
if exist "%W11PPI_ID%" set /p WANT=<"%W11PPI_ID%"
for %%d in (C D E F G H I J K L M N O P Q R S T U V W Y Z) do if exist %%d:\w11ppi\stick.id (
  if not defined FIRST set FIRST=%%d:
  set HAVE=
  set /p HAVE=<%%d:\w11ppi\stick.id
  if defined WANT if not defined STICK if "!HAVE!"=="!WANT!" set STICK=%%d:
)
if not defined STICK if defined FIRST (
  set STICK=!FIRST!
  rem 962A: nothing on screen about which stick this PE came from - the first stick found is used
)
if not defined STICK goto nostick
set N=0
for /d %%f in (%STICK%\win\*) do if exist "%%f\setup.exe" (
  set /a N+=1
  set "DIR!N!=%%~nxf"
  set "NAME!N!=%%~nxf"
  if exist "%%f\w11ppi-name.txt" set /p NAME!N!=<"%%f\w11ppi-name.txt"
)
if %N%==0 goto noinstaller
set PICK=1
if %N%==1 goto run
:ask
cls
echo.
echo   Install Windows - choose which Windows to install
echo.
for /l %%i in (1,1,%N%) do echo     %%i   !NAME%%i!
echo.
echo     0   Command Prompt
echo.
set PICK=
set /p PICK=  Number, then Enter: 
if not defined PICK goto ask
set "PICK=!PICK:"=!"
if not defined PICK goto ask
for /f "delims=0123456789" %%x in ("!PICK!") do goto ask
if "%PICK%"=="0" goto prompt
if not defined DIR%PICK% goto ask
:run
set IMG=!DIR%PICK%!
echo Starting Windows Setup from the folder win\!IMG! on the stick
rem 298: quoted, so a folder name with a space (win\Windows 11 Pro) still starts
"%STICK%\win\!IMG!\setup.exe" /unattend:"%STICK%\win\!IMG!\autounattend.xml"
echo.
echo Windows Setup ended without restarting the PC. Press Enter to close this window. To restart the PC, use Restart in the Ianitor menu.
pause >nul
exit /b
:noinstaller
echo.
echo No Windows installer found on the stick %STICK% (no folder with setup.exe in \win).
goto prompt
:nostick
echo.
echo The stick was not found. It may need a driver this PC does not have, or it was pulled out.
:prompt
cmd /k
