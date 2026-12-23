<#
    Sonde du plein ecran, pour un essai sur un vrai poste de classe.

    Affiche toutes les 3 secondes ce que le battement enverrait dans le champ
    plein_ecran, avec le vrai code de poste\heartbeat.ps1. N'envoie rien, n'ecrit
    rien, et ne demande aucun droit d'administrateur. Ctrl+C pour arreter.

        powershell -NoProfile -ExecutionPolicy Bypass -File sonde-plein-ecran.ps1
        ... -Battement \\serveur\NETLOGON\occupation\heartbeat.ps1

    Dans chaque cas, attendre deux lignes apres avoir change de fenetre :

        Attendu OUI : video en plein ecran (VLC, lecteur de Windows, navigateur),
                      diaporama PowerPoint, sur l'ecran du poste comme sur un
                      videoprojecteur en ecran etendu.
        Attendu NON : application du Store en fenetre (Photos, Calculatrice,
                      Parametres), fenetre agrandie, bureau, ecran de veille.
#>
param([string] $Battement = (Join-Path $PSScriptRoot '..\poste\heartbeat.ps1'))

$ErrorActionPreference = 'Stop'

# Seule la partie C# est reprise : le reste du script enverrait des battements.
$source = Get-Content -LiteralPath $Battement -Raw
$bloc = [regex]::Match($source, 'Add-Type @"(.*?)"@', 'Singleline')
if (-not $bloc.Success) { throw "Pas de bloc Add-Type dans $Battement" }
Add-Type -TypeDefinition $bloc.Groups[1].Value
if (-not ([Inactivite].GetMethod('PleinEcran'))) { throw "$Battement ne detecte pas le plein ecran : version trop ancienne." }

Write-Host "Sonde lancee (Ctrl+C pour arreter). Passez sur la fenetre a essayer."
while ($true) {
    Start-Sleep -Seconds 3
    $reponse = if ([Inactivite]::PleinEcran()) { 'OUI' } else { 'non' }
    Write-Host ("{0:HH:mm:ss}  plein ecran : {1}" -f (Get-Date), $reponse)
}
