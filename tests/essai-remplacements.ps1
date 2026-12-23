#Requires -Version 5.1
# Donnees en memoire uniquement : aucun fichier de site ni appel systeme.
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path $PSScriptRoot) 'outils\remplacements-coeur.ps1')
$reussis = 0
$echecs = 0
function Verifier([bool] $Condition, [string] $Message) {
    if (-not $Condition) { throw $Message }
}
function Essai([string] $Nom, [scriptblock] $Action) {
    try { & $Action; $script:reussis++; Write-Host "OK $Nom" }
    catch { $script:echecs++; Write-Host "ECHEC $Nom : $($_.Exception.Message)" }
}
function Refus([scriptblock] $Action) {
    $refus = $false
    try { & $Action | Out-Null } catch { $refus = $true }
    Verifier $refus 'Liste ambigue acceptee'
}
Essai 'les valeurs produites ne sont jamais retraites' {
    $paires = @(,@('a','b'); ,@('b','c'))
    $r = Remplacer-ValeursSimultanees 'a b' $paires
    Verifier ($r.Texte -ceq 'b c') 'Remplacement en chaine'
    Verifier (($r.Occurrences -join ',') -ceq '1,1') 'Compteurs incorrects'
}
Essai 'le motif le plus long gagne, meme liste courte en premier' {
    $paires = @(,@('ab','X'); ,@('abc','Y'))
    $r = Remplacer-ValeursSimultanees 'abc ab' $paires
    Verifier ($r.Texte -ceq 'Y X') 'Prefixe choisi avant le motif long'
    Verifier (($r.Occurrences -join ',') -ceq '1,1') 'Chevauchement compte deux fois'
}
Essai 'motifs de casse distincte' {
    $r = Remplacer-ValeursSimultanees 'MonLycee MONLYCEE monlycee' @(,@('MonLycee','Site'); ,@('MONLYCEE','SITE'))
    Verifier ($r.Texte -ceq 'Site SITE monlycee') 'Casse modifiee'
}
Essai 'motifs litteraux, pas des expressions regulieres' {
    $r = Remplacer-ValeursSimultanees '[site].* | siteX' @(,@('[site].*','fictif'))
    Verifier ($r.Texte -ceq 'fictif | siteX') 'Motif interprete comme regex'
}
Essai 'dollars et antislashs de sortie restent litteraux' {
    $nouveau = '$1${nom}$&\chemin'
    $r = Remplacer-ValeursSimultanees 'SOURCE' @(,@('SOURCE',$nouveau))
    Verifier ($r.Texte -ceq $nouveau) 'Valeur de sortie interpretee'
}
Essai 'permutation de deux valeurs' {
    $r = Remplacer-ValeursSimultanees 'gauche droite gauche' @(,@('gauche','droite'); ,@('droite','gauche'))
    Verifier ($r.Texte -ceq 'droite gauche droite') 'Permutation en chaine'
    Verifier (($r.Occurrences -join ',') -ceq '2,1') 'Occurrences de la sortie recomptees'
}
Essai 'absence de correspondance et conservation des paires' {
    $paires = @(,@('SOURCE','CIBLE'))
    $r = Remplacer-ValeursSimultanees 'sans correspondance' $paires
    Verifier ($r.Texte -ceq 'sans correspondance' -and $r.Occurrences[0] -eq 0) 'Texte sans motif modifie'
    Verifier (($paires[0] -join ',') -ceq 'SOURCE,CIBLE') 'Paires modifiees'
}
Essai 'liste vide et texte vide' {
    $r = Remplacer-ValeursSimultanees 'intact' @()
    Verifier ($r.Texte -ceq 'intact' -and $r.Occurrences.Count -eq 0) 'Liste vide incorrecte'
    $r = Remplacer-ValeursSimultanees '' @(,@('SOURCE','CIBLE'))
    Verifier ($r.Texte -ceq '' -and $r.Occurrences[0] -eq 0) 'Texte vide incorrect'
}
Essai 'valeur identique : occurrence source comptee' {
    $r = Remplacer-ValeursSimultanees 'SOURCE' @(,@('SOURCE','SOURCE'))
    Verifier ($r.Texte -ceq 'SOURCE' -and $r.Occurrences[0] -eq 1) 'Valeur identique mal comptee'
}
Essai 'retours de ligne et caracteres hors ASCII conserves' {
    $avant = [string][char]0xFEFF + "SOURCE`r`n" + [char]0x00E9 + "`n"
    $r = Remplacer-ValeursSimultanees $avant @(,@('SOURCE','CIBLE'))
    Verifier ($r.Texte -ceq ([string][char]0xFEFF + "CIBLE`r`n" + [char]0x00E9 + "`n")) 'Caracteres voisins modifies'
}
Essai 'motif vide refuse' { Refus { Remplacer-ValeursSimultanees 'intact' @(,@('','CIBLE')) } }
Essai 'doublon exact refuse' { Refus { Remplacer-ValeursSimultanees 'intact' @(,@('SOURCE','A'); ,@('SOURCE','B')) } }
Write-Host "$reussis essais reussis, $echecs echec(s). Donnees en memoire uniquement."
if ($echecs) { exit 1 }
