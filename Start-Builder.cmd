@echo off
rem Start-Builder.cmd - opens the Ianitor builder with administrator rights (one Windows prompt).
rem The build needs them: copype, DISM and MakeWinPEMedia service images and write the stick.
rem Any arguments go on to the window, for example:  Start-Builder.cmd -SettingsPath C:\path\my-settings.json
rem Start-Builder.ps1 does the work (298: the folder no longer sits inside a quoted PowerShell string).
rem Part of Ianitor. Licence: MIT.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Start-Builder.ps1" %*
