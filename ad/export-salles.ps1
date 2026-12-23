#Requires -Modules ActiveDirectory
<#
    Export du mapping poste -> salle depuis Active Directory, puis envoi au
    collecteur. A planifier une fois par nuit sur un serveur membre du domaine
    disposant du module RSAT ActiveDirectory (compte de service en LECTURE SEULE).

    Mode B du collecteur : evite d'ouvrir un flux LDAP depuis le serveur Linux.

    Ne remonte que des noms de machines et des noms d'OU.
#>

[CmdletBinding()]
param(
    # Racine de recherche des comptes ordinateurs
    [string] $BaseDN = 'DC=monlycee,DC=lan',

    [string] $Url    = 'http://10.10.0.20:8080/mapping',

    # Cle privee, preparee avec outils/preparer-cle-export.ps1. Aucun secret
    # dans les scripts ni dans les arguments de la tache planifiee.
    [string] $FichierCle = (Join-Path $env:ProgramData 'Chronos-export\cle.txt'),

    # Ne conserve que les OU correspondantes ; le groupe capturant donne le nom
    # court de la salle. Mettre $null pour prendre toutes les OU telles quelles.
    [string] $SalleRegex = '^Salle\s+(.+)$',

    # Ecrit le mapping sur disque au lieu de l'envoyer (verification a blanc)
    [string] $SortieFichier
)

$ErrorActionPreference = 'Stop'
# Avant d'interroger l'annuaire : sans jeton, l'envoi echouerait de toute facon.
. (Join-Path $PSScriptRoot 'cle-export.ps1')
$cleExport = $null
if (-not $SortieFichier) {
    Verifier-DroitsCleExport $PSScriptRoot
    foreach ($nomScript in 'export-salles.ps1', 'cle-export.ps1', 'occupation-export.ps1') {
        $scriptPrive = Join-Path $PSScriptRoot $nomScript
        if (Test-Path -LiteralPath $scriptPrive) {
            [void](Get-CheminCleExport $scriptPrive)
            Verifier-DroitsCleExport $scriptPrive
        }
    }
    $cleExport = Lire-CleExport $FichierCle
}
Import-Module ActiveDirectory

$postes = Get-ADComputer -SearchBase $BaseDN -SearchScope Subtree `
                         -Filter 'Enabled -eq $true' -Properties DistinguishedName

$mapping  = @{}
$ignores  = 0

foreach ($poste in $postes) {
    # CN=PC-B12-03,OU=Salle B12,OU=Postes,... -> on prend la premiere OU
    if ($poste.DistinguishedName -notmatch '(?:^|,)OU=([^,]+)') { $ignores++; continue }
    $ou = $Matches[1] -replace '\\,', ','

    if ($SalleRegex) {
        if ($ou -notmatch $SalleRegex) { $ignores++; continue }
        $salle = if ($Matches.Count -gt 1) { $Matches[1].Trim() } else { $ou.Trim() }
    } else {
        $salle = $ou.Trim()
    }

    $mapping[$poste.Name.ToUpper()] = $salle
}

Write-Host ("{0} postes retenus, {1} salles, {2} hors perimetre" -f `
    $mapping.Count, ($mapping.Values | Sort-Object -Unique).Count, $ignores)

if (-not $mapping.Count) { throw 'Mapping vide : verifier -BaseDN et -SalleRegex.' }

$json = $mapping | ConvertTo-Json -Compress

if ($SortieFichier) {
    $json | Set-Content -Path $SortieFichier -Encoding UTF8
    Write-Host "Ecrit dans $SortieFichier (aucun envoi)."
    return
}

# ConvertTo-Json produit de l'UTF-8 : le passer en octets evite les accents casses
$octets = [System.Text.Encoding]::UTF8.GetBytes($json)
Invoke-RestMethod -Uri $Url -Method Post -Body $octets `
    -ContentType 'application/json; charset=utf-8' `
    -Headers @{ 'X-Token' = $cleExport } -TimeoutSec 30
