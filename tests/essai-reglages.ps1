#Requires -Version 5.1
<#
    Contrats du coeur : seulement des chaines et tableaux en memoire.
    Compatible Windows PowerShell 5.1 et PowerShell sous Linux, sans module.
#>
$ErrorActionPreference = 'Stop'
$reussis = 0
$echecs = 0

function Verifier([bool] $Condition, [string] $Message) {
    if (-not $Condition) { throw $Message }
}
function Essayer([string] $Libelle, [scriptblock] $Action) {
    try { & $Action; $script:reussis++; Write-Host "OK $Libelle" }
    catch { $script:echecs++; Write-Host "ECHEC $Libelle : $($_.Exception.Message)" }
}
function Verifier-Lignes([string[]] $Recues, [string[]] $Attendues) {
    Verifier ($Recues.Count -eq $Attendues.Count) 'Nombre de lignes different'
    for ($i = 0; $i -lt $Attendues.Count; $i++) {
        Verifier ($Recues[$i] -ceq $Attendues[$i]) "Ligne $i differente"
    }
}

# Toute tentative d'acces a ces adaptateurs fait echouer l'essai, y compris
# pendant le chargement. Le coeur ne doit pas avoir besoin de les remplacer.
function Get-Content { throw 'Lecture de fichier interdite dans le coeur' }
function Set-Content { throw 'Ecriture de fichier interdite dans le coeur' }
function Test-Path { throw 'Acces au systeme de fichiers interdit dans le coeur' }
function Import-Module { throw 'Import de module externe interdit dans le coeur' }
function Invoke-RestMethod { throw 'Reseau interdit dans le coeur' }
function Get-ADComputer { throw 'Annuaire interdit dans le coeur' }
function Get-Acl { throw 'ACL interdites dans le coeur' }
function Set-Acl { throw 'ACL interdites dans le coeur' }
function Register-ScheduledTask { throw 'Tache planifiee interdite dans le coeur' }

. (Join-Path (Split-Path $PSScriptRoot) 'outils/reglages-coeur.ps1')

Essayer 'lecture vide sans configuration de poste' {
    Verifier ((Convertir-LignesReglages -Lignes @()).Count -eq 0) 'Lecture vide non vide'
}
Essayer 'commentaires, lignes vides et lignes sans egal ignores' {
    $r = Convertir-LignesReglages @('', ' ', ' # commentaire', 'sans separateur')
    Verifier ($r.Count -eq 0) 'Une ligne ignoree a produit un reglage'
}
Essayer 'espaces et guillemets retires' {
    $r = Convertir-LignesReglages @(' A = "bonjour" ', "B='autre valeur'")
    Verifier ($r.A -ceq 'bonjour' -and $r.B -ceq 'autre valeur') 'Valeur differente'
}
Essayer 'egal et diese dans les valeurs conserves' {
    $r = Convertir-LignesReglages @('URL=https://exemple.invalid/?a=b#fragment', 'VIDE=')
    Verifier ($r.URL -ceq 'https://exemple.invalid/?a=b#fragment') 'Valeur coupee'
    Verifier ($r.ContainsKey('VIDE') -and $r.VIDE -ceq '') 'Valeur vide perdue'
}
Essayer 'doublons PowerShell : derniere valeur, casse ignoree' {
    $r = Convertir-LignesReglages @('CLE=premiere', 'cle=derniere')
    Verifier ($r.Count -eq 1 -and $r.CLE -ceq 'derniere') 'Convention historique modifiee'
}
Essayer 'modification preserve commentaires, ordre et voisins' {
    $avant = @('# commentaire', 'A=avant', '', 'AB=voisin', 'B=autre')
    $apres = Modifier-LignesReglage $avant 'A' 'apres'
    Verifier-Lignes $apres @('# commentaire', 'A=apres', '', 'AB=voisin', 'B=autre')
    Verifier ($avant[1] -ceq 'A=avant') 'Tableau fourni modifie sur place'
}
Essayer 'reactivation d une cle commentee' {
    Verifier-Lignes (Modifier-LignesReglage @('#A=avant', 'B=autre') 'A' 'apres') @('A=apres', 'B=autre')
}
Essayer 'valeur vide desactive un reglage' {
    Verifier-Lignes (Modifier-LignesReglage @('A=avant') 'A' '') @('#A=')
}
Essayer 'cle absente ajoutee et valeur contenant egal conservee' {
    Verifier-Lignes (Modifier-LignesReglage @('B=autre') 'A' 'x=y#z') @('B=autre', 'A=x=y#z')
}
Essayer 'premiere occurrence seule remplacee' {
    Verifier-Lignes (Modifier-LignesReglage @('A=avant', 'A=derniere') 'A' 'apres') @('A=apres', 'A=derniere')
}
Essayer 'cle interpretee litteralement et non comme regex' {
    Verifier-Lignes (Modifier-LignesReglage @('A.B=avant', 'AXB=voisin') 'A.B' 'apres') @('A.B=apres', 'AXB=voisin')
}
Essayer 'conventions du fichier initialement vide conservees' {
    Verifier-Lignes (Modifier-LignesReglage -Lignes @() -Cle 'A' -Valeur 'valeur') @('A=valeur')
}
Essayer 'jetons valides de longueur minimale et usuels' {
    foreach ($jetonEssai in '1234567890abcdef', 'jeton_fictif-0123456789') {
        Verifier (Test-VraiJeton $jetonEssai) 'Jeton valide refuse'
    }
}
Essayer 'jetons absents, courts, caracteres invalides et modele Linux refuses' {
    foreach ($jetonEssai in '', 'court', '1234567890abcde', 'jeton avec espaces', 'remplacer-par-une-chaine-aleatoire') {
        Verifier (-not (Test-VraiJeton $jetonEssai)) 'Jeton invalide accepte'
    }
}

Essayer 'IPv4 canoniques et bornes acceptees' {
    foreach ($adresseEssai in '0.0.0.0', '255.255.255.255', '192.0.2.5', '198.51.100.20', '203.0.113.40') {
        Verifier (Test-AdresseIPv4 $adresseEssai) 'IPv4 valide refusee'
    }
}
Essayer 'IPv4 impossibles, ambigues, espaces et chiffres non ASCII refuses' {
    foreach ($adresseEssai in $null, '', 2130706433, '999.999.999.999', '256.0.2.5', '192.0.2.256',
             '127.1', '192.0.2', '192.0.2.1.5', '01.2.3.4', '192.000.2.5', '0xC0.0.2.5',
             '192.0.2.-1', '+192.0.2.5', ' 192.0.2.5', "192.0.2.5`n", '::1',
             (([char]0x0661) + '92.0.2.5')) {
        Verifier (-not (Test-AdresseIPv4 $adresseEssai)) 'IPv4 invalide acceptee'
    }
}

Write-Host "$reussis essais du coeur reussis, $echecs echec(s). Donnees en memoire uniquement."
if ($echecs) { exit 1 }
exit 0
