'
' ZAPRET ULTRA :: run-hidden.vbs
' Runs a command with a hidden window. Used for background helpers (watchdog,
' tray) so that powershell.exe does not flash a console window every 5 minutes.
'
' Usage: wscript.exe //B //Nologo run-hidden.vbs "powershell.exe ...args..."
'
Option Explicit
Dim shell, cmd
If WScript.Arguments.Count = 0 Then WScript.Quit 1
cmd = WScript.Arguments(0)
Set shell = CreateObject("WScript.Shell")
shell.Run cmd, 0, False
WScript.Quit 0
