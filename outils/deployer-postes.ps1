#Requires -Version 5.1
<#
    Cinquieme etape de l'installation, A LANCER DEPUIS LA COPIE DU SITE, avec
    un compte administrateur du domaine : prepare le deploiement sur les postes.

        .\outils\deployer-postes.ps1
        .\outils\deployer-postes.ps1 -Essai     # controles et constat, aucune ecriture

      1. depose heartbeat.ps1 et lanceur.vbs dans NETLOGON\occupation ;
      2. cree ou remet a niveau la GPO "chronos", par ad\creer-gpo-chronos.ps1,
         avec les reglages de la tache decrits au chapitre 10.2 du tutoriel.

    Il ne LIE la GPO a AUCUNE unite : tant qu'elle n'est pas liee, elle ne
    s'applique a personne. Choisir les salles mesurees reste une decision
    humaine, et le lien se fait sur l'unite des ORDINATEURS (bouclage, voir le
    controle des prerequis et le chapitre 10.4).

    Aucune elevation n'est necessaire : les ecritures passent par le reseau,
    avec les droits du compte du domaine qui lance le script.
#>

[CmdletBinding()]
param(
    [string] $Nom = 'chronos',

    # Controles et constat seulement : rien n'est ecrit, ni dans NETLOGON, ni
    # dans l'annuaire.
    [switch] $Essai
)

$ErrorActionPreference = 'Stop'
$Version = '0.1.0'
$copie = Split-Path $PSScriptRoot

function Etape { param([string] $Texte) Write-Host ''; Write-Host "== $Texte" -ForegroundColor Cyan }
function Ok    { param([string] $Texte) Write-Host "   OK   $Texte" -ForegroundColor Green }
function Info  { param([string] $Texte) Write-Host "        $Texte" }
function Confirmer {
    param([string] $Question)
    Write-Host "   $Question [o/N] " -NoNewline -ForegroundColor Yellow
    return ((Read-Host) -match '^[oOyY]')
}

Write-Host ''
Write-Host "Chronos - deploiement sur les postes (version $Version)" -ForegroundColor White

# ------------------------------------------------------------------ controles

Etape 'Controles'
foreach ($module in 'ActiveDirectory', 'GroupPolicy') {
    if (-not (Get-Module -ListAvailable -Name $module)) {
        throw "Module $module absent : lancer d'abord le controle des prerequis (1 - Verifier les prerequis.bat), qui donne la commande pour l'installer."
    }
    Import-Module $module
}
Ok 'modules ActiveDirectory et GroupPolicy'

# Depuis la copie du site seulement : les fichiers du projet portent des
# valeurs fictives. On reconnait un vrai jeton a sa forme, jamais au jeton
# fictif, que personnaliser.ps1 remplacerait ici aussi.
$heartbeat = Join-Path $copie 'poste\heartbeat.ps1'
$lanceur = Join-Path $copie 'poste\lanceur.vbs'
$scriptGpo = Join-Path $copie 'ad\creer-gpo-chronos.ps1'
foreach ($f in $heartbeat, $lanceur, $scriptGpo) {
    if (-not (Test-Path $f)) { throw "Fichier introuvable : $f. Lancer ce script depuis la copie du site (etape 3)." }
}
$ligneJeton = Select-String -Path $heartbeat -Pattern "^\`$Token\s*=\s*'([^']*)'" | Select-Object -First 1
if (-not $ligneJeton -or $ligneJeton.Matches[0].Groups[1].Value -notmatch '^[A-Za-z0-9_-]{16,}$') {
    throw "Ce script est lance depuis le projet, dont les valeurs sont fictives. Le relancer depuis la copie du site produite a l'etape 3."
}
Ok 'copie du site : jeton present'

$annuaire = Get-ADDomain -ErrorAction Stop
$domaine = $annuaire.DNSRoot
$pdc = $annuaire.PDCEmulator
$unc = "\\$domaine\NETLOGON\occupation\lanceur.vbs"
# Le chemin ecrit dans lanceur.vbs vient de la fiche du site : il doit designer
# ce domaine, par son nom et jamais par celui d'un controleur (chapitre 10.2).
if (-not (Select-String -Path $lanceur -SimpleMatch "\\$domaine\NETLOGON\occupation\heartbeat.ps1" -Quiet)) {
    throw "lanceur.vbs ne pointe pas vers \\$domaine\NETLOGON\occupation\heartbeat.ps1 : verifier DomaineFqdn dans la fiche du site, puis refaire la copie."
}
Ok "domaine $domaine, emulateur PDC $pdc"

# -------------------------------------------------------------------- NETLOGON

Etape 'NETLOGON'
# Sur l'emulateur PDC : la replication SYSVOL porte ensuite les fichiers sur
# tous les controleurs, et \\<domaine>\NETLOGON les sert de partout.
. (Join-Path $copie 'ad\protection-deploiement.ps1')
$controle = Get-DeploiementChronosControle $annuaire $Nom $copie
$destination = $controle.Netlogon
$aCopier = @()
foreach ($source in $heartbeat, $lanceur) {
    $cible = Join-Path $destination (Split-Path $source -Leaf)
    if (-not (Test-Path $cible)) { $aCopier += $source; continue }
    if ((Get-FileHash $cible).Hash -ne (Get-FileHash $source).Hash) { $aCopier += $source }
}
if (-not $aCopier) {
    Ok "$destination deja a jour"
} elseif ($Essai) {
    Info ("ESSAI : a deposer ou remplacer dans $destination : " + (($aCopier | ForEach-Object { Split-Path $_ -Leaf }) -join ', '))
} else {
    $existants = @($aCopier | Where-Object { Test-Path (Join-Path $destination (Split-Path $_ -Leaf)) })
    if ($existants) {
        # Ces fichiers tournent deja sur les postes : les remplacer change le
        # battement de tout le parc mesure, a la prochaine ouverture de session.
        Info ("differents de la copie : " + (($existants | ForEach-Object { Split-Path $_ -Leaf }) -join ', '))
        if (-not (Confirmer 'Ils servent deja aux postes. Les remplacer (l''ancienne version est sauvegardee dans la copie) ?')) {
            throw 'Abandon : NETLOGON inchange, GPO non traitee.'
        }
        $sauvegarde = Join-Path $copie ('sauvegardes-netlogon\' + (Get-Date -Format 'yyyy-MM-dd_HHmmss'))
        New-Item -ItemType Directory -Force -Path $sauvegarde | Out-Null
        foreach ($f in $existants) { Copy-Item (Join-Path $destination (Split-Path $f -Leaf)) $sauvegarde }
        Info "ancienne version sauvegardee dans $sauvegarde"
    }
    # Relire apres la confirmation interactive avant d'ecrire dans le domaine.
    [void](Get-DeploiementChronosControle $annuaire $Nom $copie)
    New-Item -ItemType Directory -Force -Path $destination | Out-Null
    # Copie binaire : lanceur.vbs doit garder ses fins de ligne Windows.
    foreach ($f in $aCopier) { Copy-Item $f $destination -Force }
    foreach ($f in $aCopier) {
        if ((Get-FileHash (Join-Path $destination (Split-Path $f -Leaf))).Hash -ne (Get-FileHash $f).Hash) {
            throw "Copie de $(Split-Path $f -Leaf) vers $destination : le fichier relu differe."
        }
    }
    Ok ("depose et relu dans $destination : " + (($aCopier | ForEach-Object { Split-Path $_ -Leaf }) -join ', '))
}

# ------------------------------------------------------------------------- GPO

Etape "GPO '$Nom'"
$gpo = (Get-DeploiementChronosControle $annuaire $Nom $copie).Gpo
if ($gpo) {
    $liens = @(Get-ADOrganizationalUnit -Filter * -Server $pdc | Where-Object {
        (Get-GPInheritance -Target $_.DistinguishedName -Server $pdc).GpoLinks.GpoId -contains $gpo.Id })
    Info ("existe deja, liee a : " + $(if ($liens) { ($liens.Name -join ', ') } else { 'aucune unite' }))
    if ($Essai) { Info 'ESSAI : elle serait remise aux reglages de reference apres confirmation.'; exit 0 }
    if (-not (Confirmer 'La remettre aux reglages de reference (tache recreee a l''identique sur les postes concernes) ?')) {
        Write-Host ''
        Write-Host 'GPO laissee telle quelle. NETLOGON est a jour.' -ForegroundColor Yellow
        exit 0
    }
}
if ($Essai) { Info "ESSAI : la GPO '$Nom' serait creee, non liee."; exit 0 }
& $scriptGpo -Nom $Nom -Unc $unc | ForEach-Object { Info $_ }
Ok "GPO '$Nom' aux reglages de reference, programme : wscript.exe `"$unc`""

Write-Host ''
Write-Host 'Deploiement prepare. La GPO n''est liee a aucune NOUVELLE unite.' -ForegroundColor Green
Write-Host ''
Write-Host 'SI AUCUNE LIAISON EXISTANTE, A FAIRE A LA MAIN :' -ForegroundColor Yellow
Write-Host '  Gestion des strategies de groupe > clic droit sur l''unite des ORDINATEURS des salles' -ForegroundColor Yellow
Write-Host "  > Lier un objet de strategie de groupe existant > $Nom" -ForegroundColor Yellow
Info 'Commencer par une seule salle, et verifier un poste (chapitre 10.5) avant d''elargir.'
Info 'Les ordinateurs, pas les utilisateurs : voir "OU LIER LA GPO" dans le controle des prerequis.'
exit 0
