@echo off
rem Ianitor ISO route test (28 Nov 2026): attach the ISO file on the stick with Windows' own tools (PowerShell
rem Mount-DiskImage first, diskpart second), then run THAT ISO's Setup with our answer file and an $OEM$ folder
rem outside the ISO (/m). Everything is logged to <stick>\ianitor-test\log.txt.
setlocal enabledelayedexpansion
set STICK=
for %%d in (C D E F G H I J K L M N O P Q R S T U V W Y Z) do if exist %%d:\w11ppi\stick.id set STICK=%%d:
if not defined STICK (
  echo Ianitor test: the stick was not found, no drive has \w11ppi\stick.id.
  pause
  goto :eof
)
set LOG=%STICK%\ianitor-test\log.txt
md %STICK%\ianitor-test 2>nul
echo ==== %date% %time% >> %LOG%
ver >> %LOG%
echo stick %STICK% >> %LOG%
set ISO=
for %%f in (%STICK%\iso\*.iso) do set ISO=%%f
if not defined ISO (
  echo no ISO in %STICK%\iso >> %LOG%
  goto showlog
)
set M=
echo [1] PowerShell Mount-DiskImage "!ISO!" >> %LOG%
powershell -NoProfile -Command "try { $v = Mount-DiskImage -ImagePath '!ISO!' -PassThru -ErrorAction Stop | Get-Volume; $v.DriveLetter } catch { 'ERROR ' + $_.Exception.Message }" > X:\iso-letter.txt 2>&1
type X:\iso-letter.txt >> %LOG%
call :findsetup
if defined M goto run
echo [2] diskpart attach vdisk >> %LOG%
(
  echo select vdisk file="!ISO!"
  echo attach vdisk readonly
  echo list volume
) > X:\iso-attach.txt
diskpart /s X:\iso-attach.txt >> %LOG% 2>&1
timeout /t 3 >nul
call :findsetup
if defined M goto run
echo no drive with setup.exe and sources\install.* found after both tries >> %LOG%
goto showlog
:run
echo ISO is %M% >> %LOG%
echo starting %M%\setup.exe /unattend:%STICK%\iso\autounattend.xml /m:%STICK%\iso\oem >> %LOG%
%M%\setup.exe /unattend:%STICK%\iso\autounattend.xml /m:%STICK%\iso\oem
echo setup exit !errorlevel! >> %LOG%
:showlog
type %LOG%
pause
goto :eof
:findsetup
for %%d in (C D E F G H I J K L M N O P Q R S T U V W Y Z) do (
  if /i not "%%d:"=="%STICK%" if exist %%d:\setup.exe (
    if exist %%d:\sources\install.esd set M=%%d:
    if exist %%d:\sources\install.wim set M=%%d:
  )
)
goto :eof
