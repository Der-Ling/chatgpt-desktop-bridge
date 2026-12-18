' Launches supervisor.ps1 with no console window and no focus steal.
' Used as the scheduled-task action so the per-minute run is fully silent.
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh = CreateObject("WScript.Shell")
dir = fso.GetParentFolderName(WScript.ScriptFullName)
sh.Run "powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File """ & dir & "\supervisor.ps1""", 0, False
