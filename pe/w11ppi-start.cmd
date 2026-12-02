@echo off
rem w11ppi-start.cmd - "Install Windows" from a W11PPI stick: finds the stick by \w11ppi\stick.id and runs the
rem chosen \win\<name>\setup.exe with its own autounattend.xml. Ianitor's copy of the start script that W11PPI's
rem Stick-Lib.ps1 writes (W11PPI by the same author; copied 1 Dec 2026, decision 165B). Part of Ianitor. Licence: MIT.
setlocal enabledelayedexpansion
title W11PPI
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
  if defined WANT echo W11PPI: no drive holds the stick this WinPE came from; using the first W11PPI stick, !FIRST!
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
echo   W11PPI - which Windows to install
echo.
for /l %%i in (1,1,%N%) do echo     %%i   !NAME%%i!
echo.
echo     0   command prompt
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
echo W11PPI: starting Windows Setup from %STICK%\win\!IMG!
rem 298: quoted, so a folder name with a space (win\Windows 11 Pro) still starts
"%STICK%\win\!IMG!\setup.exe" /unattend:"%STICK%\win\!IMG!\autounattend.xml"
echo.
echo Windows Setup ended without restarting. Type  wpeutil reboot  to restart.
goto prompt
:noinstaller
echo.
echo W11PPI: the stick %STICK% has no installer in \win\ (no folder with a setup.exe).
goto prompt
:nostick
echo.
echo W11PPI: the install stick was not found (no drive has \w11ppi\stick.id).
echo The stick may need a driver this PC lacks, or it was pulled out. Type  wpeutil reboot  to restart.
:prompt
cmd /k
