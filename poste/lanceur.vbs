' Lance heartbeat.ps1 sans aucune fenetre visible (0 = masque, False = ne pas attendre).
' Sans ce lanceur, powershell.exe fait clignoter une console a chaque ouverture de session.
Dim sh, chemin
Set sh = CreateObject("WScript.Shell")
chemin = "\\monlycee.lan\NETLOGON\occupation\heartbeat.ps1"
sh.Run "powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File """ & chemin & """", 0, False
