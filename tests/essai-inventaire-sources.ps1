#Requires -Version 5.1
# Validation pure de noms et de metadonnees. Aucun fichier de site ni acces Git.
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path $PSScriptRoot) 'outils/sources-copie.ps1')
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
    $refuse = $false
    try { & $Action | Out-Null } catch { $refuse = $true }
    Verifier $refuse 'Inventaire invalide accepte'
}
Essai 'chemins relatifs imbriques et caracteres litteraux' {
    $noms = @('serveur/collecteur.py', 'nom avec espaces.txt', ('donn' + [char]0x00E9 + 'es[essai].txt'))
    $resultat = @(Valider-NomsSources $noms)
    Verifier (($resultat -join '|') -ceq ($noms -join '|')) 'Noms ou ordre modifies'
}
Essai 'modeles publics et cle publique acceptes' {
    $noms = @('site.exemple.psd1', 'serveur/chronos.env.exemple', 'cle.pub', 'id_ed25519.pub')
    Verifier (@(Valider-NomsSources $noms).Count -eq 4) 'Modele public refuse'
}
Essai 'traversees, alias et noms de peripheriques refuses' {
    foreach ($nom in @('../x', 'a/../x', 'C:/x', '/x', 'a\b', 'a//b', 'd/', 'a:b',
        'file.', 'a./x', 'a/.../b', 'LONGNO~1/code.py', 'aux.txt', 'NUL', 'COM1.py', ('a' + [char]0 + 'b'))) {
        Refus { Valider-NomsSources @($nom) }
    }
}
Essai 'doublons Windows refuses sans distinction de casse' {
    Refus { Valider-NomsSources @('un.txt', 'UN.txt') }
}
Essai 'fichiers prives et metadonnees Git non livrables' {
    foreach ($nom in 'site.psd1', 'sous/site.psd1', 'chronos.env', 'occupation.env',
        'identifiants.cred', 'cle.pem', 'cle.key', 'cle.pfx', 'id_rsa', 'id_ed25519',
        '.git', '.git/config', '.chronos-copie.json', '.chronos-sources.json',
        'code.bak', '__pycache__/code.pyc') {
        Refus { Valider-NomsSources @($nom) }
    }
}
Essai 'inventaire de livraison reconnu en memoire' {
    $objet = [pscustomobject]@{ Format=1; Generateur='chronos-paquet'; Commit=('a' * 40); Fichiers=@('code.py') }
    $noms = @(Lire-InventaireSources $objet)
    Verifier ($noms.Count -eq 1 -and $noms[0] -ceq 'code.py') 'Inventaire reconnu mal lu'
}
Essai 'metadonnees de livraison inconnues refusees' {
    foreach ($objet in @(
        [pscustomobject]@{ Format=2; Generateur='chronos-paquet'; Commit=('a' * 40); Fichiers=@('code.py') },
        [pscustomobject]@{ Format=1; Generateur='inconnu'; Commit=('a' * 40); Fichiers=@('code.py') },
        [pscustomobject]@{ Format=1; Generateur='chronos-paquet'; Commit='invalide'; Fichiers=@('code.py') },
        [pscustomobject]@{ Format=1; Generateur='chronos-paquet'; Commit=('a' * 40); Fichiers='code.py' })) {
        Refus { Lire-InventaireSources $objet }
    }
}
Essai 'inventaire vide, noms vides ou non textuels refuses' {
    Refus { Valider-NomsSources @() }
    Refus { Valider-NomsSources @('') }
    Refus { Valider-NomsSources @(12) }
}
Write-Host "$reussis essais reussis, $echecs echec(s). Donnees en memoire uniquement."
if ($echecs) { exit 1 }
