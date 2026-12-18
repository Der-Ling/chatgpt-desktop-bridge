' Launches clawd-with-bridge.ps1 with no console window and no focus steal.
' Used as the login (HKCU Run) entry so Clawd + Bridge start silently.
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh = CreateObject("WScript.Shell")
dir = fso.GetParentFolderName(WScript.ScriptFullName)
sh.Run "powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File """ & dir & "\clawd-with-bridge.ps1""", 0, False
