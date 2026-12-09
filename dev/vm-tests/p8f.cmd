@echo off
rem Part 8, fake drive check: makes a 256 MB test disk T: (a VHDX file on the stick) with one file on it.
rem Writes only <stick>\fc.vhdx. Undo with p8fx.
setlocal
set "S=%~d0"
set "D=%TEMP%\p8f-diskpart.txt"
if exist "%S%\fc.vhdx" (echo %S%\fc.vhdx is already there: run p8fx first. & pause & exit /b 1)
> "%D%" echo create vdisk file=%S%\fc.vhdx maximum=256 type=expandable
>> "%D%" echo attach vdisk
>> "%D%" echo create partition primary
>> "%D%" echo format fs=fat32 quick label=FCTEST
>> "%D%" echo assign letter=T
diskpart /s "%D%"
echo hello> T:\keep.txt
echo.
if exist T:\keep.txt (echo READY: test disk T: with keep.txt. Now open Fake drive check and press Look again.) else (echo FAILED: T: was not made. Screenshot this window.)
pause
