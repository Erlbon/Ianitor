@echo off
rem Start-Builder.cmd - opens the Ianitor builder with administrator rights (one Windows prompt).
rem The build needs them: copype, DISM and MakeWinPEMedia service images and write the stick.
rem Any arguments go on to the window, for example:  Start-Builder.cmd -SettingsPath C:\path\my-settings.json
rem Part of Ianitor. Licence: MIT.
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Process powershell.exe -Verb RunAs -ArgumentList '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"%~dp0ianitor-builder.ps1\" %*'"
