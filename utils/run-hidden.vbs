'
' (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt
' ZAPRET ULTRA :: run-hidden.vbs
' Runs a command with a hidden window. Used for background helpers (watchdog,
' tray) so that powershell.exe does not flash a console window every 5 minutes.
'
' Usage: wscript.exe //B //Nologo run-hidden.vbs "powershell.exe ...args..."
'
Option Explicit
Dim shell, cmd
If WScript.Arguments.Count = 0 Then WScript.Quit 1
cmd = Trim(WScript.Arguments(0))
If Len(cmd) = 0 Then WScript.Quit 1
' Запускаем только собственные помощники сборки. Иначе ярлык на этот файл
' превращается в универсальный "запусти что угодно без окна".
If InStr(1, cmd, "powershell.exe", vbTextCompare) <> 1 And _
   InStr(1, cmd, "wscript.exe", vbTextCompare) <> 1 And _
   InStr(1, cmd, "cmd.exe", vbTextCompare) <> 1 Then
    WScript.Quit 2
End If
Set shell = CreateObject("WScript.Shell")
shell.Run cmd, 0, False
WScript.Quit 0
