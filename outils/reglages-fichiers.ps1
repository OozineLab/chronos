#Requires -Version 5.1
# Adaptateurs de fichiers : charger ce script ne lit aucune configuration.
. (Join-Path $PSScriptRoot 'reglages-coeur.ps1')

function Lire-FichierReglages {
    param([string] $Chemin, [switch] $PermettreAbsent)
    if ($PermettreAbsent -and -not (Test-Path $Chemin)) { return @{} }
    $lignes = @(Get-Content $Chemin -Encoding UTF8 -ErrorAction Stop)
    return Convertir-LignesReglages $lignes
}

function Ecrire-FichierReglage {
    param([string] $Chemin, [string] $Cle, [string] $Valeur)
    $lignes = @(Get-Content $Chemin -Encoding UTF8 -ErrorAction Stop)
    $resultat = Modifier-LignesReglage $lignes $Cle $Valeur
    # Conserver l'ecriture historique UTF-8 sans BOM. L'orchestrateur fournit
    # explicitement le chemin ; aucune valeur ProgramData n'est supposee ici.
    [IO.File]::WriteAllLines($Chemin, [string[]] $resultat, (New-Object Text.UTF8Encoding $false))
}
