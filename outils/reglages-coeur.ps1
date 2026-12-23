#Requires -Version 5.1
<#
    Regles de configuration : donnees en entree, donnees en sortie.
    Aucun fichier, environnement, reseau ou composant Windows n'est consulte.
    Les appelants gardent la responsabilite de lire et publier leurs fichiers.
    Conserve les conventions PowerShell existantes (pas celles du lecteur Python).
#>

function Convertir-LignesReglages {
    param([AllowEmptyCollection()][string[]] $Lignes)
    $reglages = @{}
    foreach ($ligne in $Lignes) {
        $texte = $ligne.Trim()
        if (-not $texte -or $texte.StartsWith('#') -or $texte -notmatch '=') { continue }
        $cle, $valeur = $texte -split '=', 2
        $reglages[$cle.Trim()] = $valeur.Trim().Trim('"', "'")
    }
    return $reglages
}

function Modifier-LignesReglage {
    param(
        [AllowEmptyCollection()][string[]] $Lignes,
        [string] $Cle,
        [AllowEmptyString()][string] $Valeur
    )
    # Garder les commentaires et l'ordre ; remplacer seulement la premiere
    # occurrence, comme l'adaptateur historique. Une valeur vide commente la cle.
    $nouvelle = if ($Valeur) { "$Cle=$Valeur" } else { "#$Cle=" }
    $trouve = $false
    $resultat = foreach ($ligne in $Lignes) {
        if (-not $trouve -and $ligne -match "^\s*#?\s*$([regex]::Escape($Cle))\s*=") {
            $trouve = $true
            $nouvelle
        } else { $ligne }
    }
    if (-not $trouve) { $resultat = @($resultat) + $nouvelle }
    # Ne pas perdre les lignes vides ni transformer une ligne seule en scalaire.
    return ,([string[]] $resultat)
}

function Test-VraiJeton {
    # Ne citer aucune valeur personnalisee ici : le remplacement dans la copie
    # du site transformerait sinon un refus de valeur fictive en refus du vrai.
    param([string] $Jeton)
    return $Jeton -match '^[A-Za-z0-9_-]{16,}$' -and $Jeton -ne 'remplacer-par-une-chaine-aleatoire'
}

function Test-AdresseIPv4 {
    # Quatre octets decimaux canoniques ; ne pas accepter les formes courtes,
    # hexadecimales ou avec zeros initiaux que certains parseurs reinterpretent.
    param([AllowNull()][object] $Adresse)
    if ($Adresse -isnot [string] -or $Adresse -cnotmatch '\A(0|[1-9][0-9]{0,2})(\.(0|[1-9][0-9]{0,2})){3}\z') { return $false }
    foreach ($octet in $Adresse.Split('.')) {
        if ([int]$octet -gt 255) { return $false }
    }
    return $true
}

function Valider-AdressesFiche {
    param([System.Collections.IDictionary] $Site)
    foreach ($cle in 'IpDc', 'IpCollecteurPostes', 'IpCollecteurAdmin') {
        if (-not (Test-AdresseIPv4 $Site[$cle])) {
            throw "$cle n'est pas une adresse IPv4 a quatre octets decimaux de 0 a 255, sans zero initial."
        }
    }
}
