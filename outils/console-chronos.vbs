' Ouvre la console Chronos en administrateur, sans fenetre de console.
' Lance par l'icone "Chronos" du bureau commun, posee par l'installation.
' "runas" : Windows demande l'autorisation d'administrateur ; 0 : fenetre masquee.
Dim application, fichiers, dossier
Set application = CreateObject("Shell.Application")
Set fichiers = CreateObject("Scripting.FileSystemObject")
dossier = fichiers.GetParentFolderName(WScript.ScriptFullName)
application.ShellExecute "powershell.exe", "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File """ & dossier & "\console-chronos.ps1""", dossier, "runas", 0
