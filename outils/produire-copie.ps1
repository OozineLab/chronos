#Requires -Version 5.1
<#
    Troisieme etape de l'installation : produit la copie du projet adaptee au
    site, a partir de la fiche site.psd1. C'est personnaliser.ps1, avec la
    fiche et le dossier de sortie choisis a la place du technicien.

        .\outils\produire-copie.ps1
        .\outils\produire-copie.ps1 -Config D:\fiches\site.psd1 -Sortie D:\chronos-site

    La copie porte les VRAIES valeurs du site, jeton compris : elle ne doit
    jamais etre publiee. Elle se refait entiere a chaque changement de fiche,
    et rien ne doit y etre modifie a la main : une copie ancienne garderait
    l'ancien jeton ou une ancienne adresse, sans que rien le signale.
#>

[CmdletBinding()]
param(
    # Fiche du site. Par defaut, site.psd1 a la racine du projet.
    [string] $Config,

    # Dossier de la copie. Par defaut, chronos-<site> a cote du projet.
    [string] $Sortie
)

$ErrorActionPreference = 'Stop'
$depot = Split-Path $PSScriptRoot
if (-not $Config) { $Config = Join-Path $depot 'site.psd1' }
if (-not (Test-Path $Config)) {
    Write-Host ''
    Write-Host "  Fiche de site introuvable : $Config" -ForegroundColor Yellow
    Write-Host '  La creer d''abord : double-clic sur "2 - Creer la fiche du site.bat".'
    exit 1
}
$site = Import-PowerShellDataFile $Config
if (-not $Sortie) {
    $Sortie = Join-Path (Split-Path $depot) ('chronos-' + ($site.NomSite -replace '[^\w-]', ''))
}
$Sortie = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Sortie)

Write-Host ''
Write-Host 'Chronos - copie du site' -ForegroundColor White
Write-Host "  Fiche : $Config"
Write-Host "  Copie : $Sortie"
if (Test-Path $Sortie) {
    Write-Host ''
    Write-Host '  Une copie existe deja : elle sera remplacee ENTIEREMENT, rien de ce qu''elle contient n''est garde.' -ForegroundColor Yellow
    Write-Host '  Continuer ? [o/N] ' -NoNewline -ForegroundColor Yellow
    if ((Read-Host) -notmatch '^[oOyY]') { Write-Host '  Abandon, rien n''a ete modifie.'; exit 1 }
}

try {
    & (Join-Path $depot 'personnaliser.ps1') -Config $Config -Sortie $Sortie -Ecraser
} catch {
    Write-Host ''
    Write-Host '  Production interrompue. Si le dossier est refuse faute de marqueur ou apres un deplacement :' -ForegroundColor Yellow
    Write-Host '  - choisir une nouvelle sortie avec outils\produire-copie.ps1 -Config <fiche> -Sortie <nouveau-dossier> ;'
    Write-Host '  - ou recuperer les fichiers utiles et supprimer soi-meme l''ancienne copie avant de relancer.'
    Write-Host '  Ne pas fabriquer ou recopier un marqueur pour contourner ce refus.'
    throw
}

# La copie n'emporte pas git : on y inscrit le commit dont elle vient, pour
# que l'installation dise exactement ce qui a tourne.
$versionCopie = Join-Path $Sortie 'VERSION'
if ((Test-Path $versionCopie) -and (Test-Path (Join-Path $depot '.git'))) {
    $numero = (Get-Content $versionCopie -TotalCount 1).Trim()
    $commit = (& git -C $depot rev-parse --short HEAD 2>$null)
    if ($commit) { Set-Content -Path $versionCopie -Value @($numero, $commit) -Encoding ASCII }
}

Write-Host '  ATTENTION : ce dossier contient le vrai jeton du site. Ne jamais le publier ni l''envoyer.' -ForegroundColor Yellow
Write-Host ''
Write-Host '  Etape suivante :' -ForegroundColor Cyan
Write-Host "    dans le dossier $Sortie,"
Write-Host '    double-clic sur "4 - Installer le collecteur.bat".'
Write-Host ''
# Le dossier s'ouvre : l'etape suivante se lance depuis la copie, jamais depuis
# le projet, dont les valeurs sont fictives. Sans bureau (session a distance),
# l'ouverture echoue : la copie est faite, ce n'est pas une erreur.
try { Invoke-Item $Sortie } catch { }
exit 0
