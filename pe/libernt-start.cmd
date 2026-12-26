@echo off
rem libernt-start.cmd - starts Ianitor's panel on a LiberNT live CD (what winpeshl.ini does on the WinPE stick).
rem Its own folder holds pwsh\ (PowerShell 7 x64) and icu\ (LiberNT's ICU MSI); the panel and own tools are already
rem in System32 and Windows\Web\Ianitor. A .cmd because pwsh cannot start before ICU is installed. ASCII only.
set "LOG=%SystemDrive%\ianitor-start.log"
echo libernt-start %date% %time%> "%LOG%"
for %%f in ("%~dp0icu\*.msi") do start "" /wait msiexec /i "%%f" /qn REBOOT=ReallySuppress
>> "%LOG%" echo icu: msiexec exit %errorlevel%
rem LiberNT's registry puts .NET Framework on C:, which here is this PC's own Windows: programs then load that Windows'
rem files (Hardware: "VCRUNTIME140_CLR0400.dll was not found"). Point it at the running system.
reg add "HKLM\SOFTWARE\Microsoft\.NETFramework" /v InstallRoot /d "%SystemRoot%\Microsoft.NET\Framework64\\" /f >nul
reg add "HKLM\SOFTWARE\Wow6432Node\Microsoft\.NETFramework" /v InstallRoot /d "%SystemRoot%\Microsoft.NET\Framework\\" /f >nul
set POWERSHELL_TELEMETRY_OPTOUT=1
set POWERSHELL_UPDATECHECK=Off
rem The menus' shortcuts: made here, because LiberNT's shell cannot read ones made on the build PC. Only when the CD has the list.
rem /wait: Roda, which the panel starts, reads its menu once and leaves out a program whose shortcut is not there yet.
if exist "%~dp0shortcuts.txt" start "" /wait "%~dp0pwsh\pwsh.exe" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0libernt-shortcuts.ps1" "%~dp0shortcuts.txt" "%APPDATA%\Roda\AppConfig.xml" "%ProgramData%\Microsoft\Windows\Start Menu\Programs"
rem The wallpaper with this PC's facts, as on the stick. Before the panel, which draws the same picture behind itself.
"%~dp0pwsh\pwsh.exe" -NoProfile -ExecutionPolicy Bypass -File "%SystemRoot%\System32\ianitor-notae.ps1" -Dir "%SystemRoot%\Web\Ianitor" -BuildFile "%SystemRoot%\System32\ianitor-build.txt" 2>> "%SystemDrive%\ianitor-notae-err.log"
start "" "%~dp0pwsh\pwsh.exe" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%SystemRoot%\System32\ianitor-menu.ps1" -Boot
echo panel started %time%>> "%LOG%"
rem LiberNT's userinit starts Setup on every live CD, minutes after login, as its last act before it exits. Only that
rem one is closed (started when userinit ended); the "Install LiberNT" icon works as before.
start "" "%~dp0pwsh\pwsh.exe" -NoProfile -WindowStyle Hidden -Command "$u = Get-Process userinit -ErrorAction SilentlyContinue; if ($u) { $null = $u.Handle; $u.WaitForExit(); Get-Process libernt -ErrorAction SilentlyContinue | Where-Object { [Math]::Abs(($_.StartTime - $u.ExitTime).TotalSeconds) -lt 10 } | ForEach-Object { Stop-Process -Id $_.Id -Force; Add-Content -LiteralPath $env:LOG ('closed the automatic Setup ' + (Get-Date -Format T)) } }"
