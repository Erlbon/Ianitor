Rem libernt-start.vbs - the shell of the LiberNT live CD's user: runs libernt-start.cmd without a console window. ASCII only.
CreateObject("WScript.Shell").Run "cmd.exe /c """ & Replace(WScript.ScriptFullName, ".vbs", ".cmd") & """", 0, False
