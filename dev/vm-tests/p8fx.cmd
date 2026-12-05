@echo off
rem Part 8, fake drive check, after the tests: checks keep.txt, copies the reports to the logs, removes the test disk.
setlocal
set "S=%~d0"
set "L=%S%\ianitorpe\logs"
set "D=%TEMP%\p8fx-diskpart.txt"
echo keep.txt says:
type T:\keep.txt
echo.
if exist T:\IanitorFakeCheck (echo NOTE: T:\IanitorFakeCheck is still there.) else (echo T:\IanitorFakeCheck is gone, as it should be.)
copy /y "%S%\ianitorpe\reports\fakecheck-*" "%L%\" >nul 2>&1 && echo Reports copied to %L%.
> "%D%" echo select vdisk file=%S%\fc.vhdx
>> "%D%" echo detach vdisk
diskpart /s "%D%" >nul
del "%S%\fc.vhdx"
if exist "%S%\fc.vhdx" (echo FAILED to remove %S%\fc.vhdx) else (echo Test disk removed.)
pause
