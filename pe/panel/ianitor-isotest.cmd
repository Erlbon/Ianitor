@echo off
rem Ianitor ISO route test (28 Nov 2026): attach the ISO file on the stick with Windows' own tools (PowerShell
rem Mount-DiskImage first, diskpart second), then run THAT ISO's Setup with our answer file and an $OEM$ folder
rem outside the ISO (/m). Everything is logged to <stick>\ianitor-test\log.txt.
setlocal enabledelayedexpansion
rem 300: the stick is the drive with \ianitorpe\stick.id (builder sticks) or \w11ppi\stick.id (W11PPI sticks), the
rem same rule as the panel: never X:, C: last (a patient's disk is not taken first), the first match wins.
set STICK=
for %%d in (D E F G H I J K L M N O P Q R S T U V W Y Z C) do (
  if not defined STICK if exist %%d:\ianitorpe\stick.id set STICK=%%d:
  if not defined STICK if exist %%d:\w11ppi\stick.id set STICK=%%d:
)
if not defined STICK (
  echo Ianitor test: the stick was not found, no drive has \ianitorpe\stick.id or \w11ppi\stick.id.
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
rem 285: the drives that are there BEFORE the attach; only a new letter can be the ISO
for %%d in (C D E F G H I J K L M N O P Q R S T U V W Y Z) do if exist %%d:\ set WAS_%%d=1
set M=
set PS_EXE=powershell.exe
if not exist "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" (
  if exist "%SystemDrive%\pwsh\pwsh.exe" (set "PS_EXE=%SystemDrive%\pwsh\pwsh.exe") else (set "PS_EXE=pwsh.exe")
)
echo [1] PowerShell Mount-DiskImage "!ISO!" >> %LOG%
"%PS_EXE%" -NoProfile -Command "try { $v = Mount-DiskImage -ImagePath '!ISO!' -PassThru -ErrorAction Stop | Get-Volume; $v.DriveLetter } catch { 'ERROR ' + $_.Exception.Message }" > "%SystemDrive%\iso-letter.txt" 2>&1
type "%SystemDrive%\iso-letter.txt" >> %LOG%
call :findsetup
if defined M goto run
if not exist "%SystemRoot%\System32\diskpart.exe" (
  echo [2] diskpart.exe not present on this live system; skipped >> %LOG%
) else (
  echo [2] diskpart attach vdisk >> %LOG%
  (
    echo select vdisk file="!ISO!"
    echo attach vdisk readonly
    echo list volume
  ) > "%SystemDrive%\iso-attach.txt"
  "%SystemRoot%\System32\diskpart.exe" /s "%SystemDrive%\iso-attach.txt" >> %LOG% 2>&1
  timeout /t 3 >nul
  call :findsetup
  if defined M goto run
)
echo no NEW drive with setup.exe and sources\install.* found after both tries >> %LOG%
goto showlog
:run
echo ISO is %M% >> %LOG%
echo starting "%M%\setup.exe" /unattend:"%STICK%\iso\autounattend.xml" /m:"%STICK%\iso\oem" >> %LOG%
"%M%\setup.exe" /unattend:"%STICK%\iso\autounattend.xml" /m:"%STICK%\iso\oem"
echo setup exit !errorlevel! >> %LOG%
:showlog
type %LOG%
pause
goto :eof
:findsetup
for %%d in (C D E F G H I J K L M N O P Q R S T U V W Y Z) do (
  if not defined WAS_%%d if not defined M if exist %%d:\setup.exe (
    if exist %%d:\sources\install.esd set M=%%d:
    if exist %%d:\sources\install.wim set M=%%d:
  )
)
goto :eof
