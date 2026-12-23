#Requires -Version 5.1
<#
    Sur le controleur, dans PowerShell administrateur : prepare la cle privee
    de l'export AD. Copier OCC_TOKEN_MAPPING depuis le chronos.env du collecteur
    par un canal d'administration, puis la coller dans la saisie masquee.
    Ne jamais la mettre dans NETLOGON, la fiche du site ou un argument de tache.
#>
[CmdletBinding()]
param(
    [string] $Sortie = (Join-Path $env:ProgramData 'Chronos-export\cle.txt'),
    [Security.SecureString] $Cle,
    # Premiere installation ou migration : copie aussi les trois scripts du
    # paquet courant. Revoir ensuite le filtre dans occupation-export.ps1.
    [switch] $InstallerScripts
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\ad\cle-export.ps1')
if (-not $Cle) { $Cle = Read-Host 'Cle OCC_TOKEN_MAPPING du collecteur' -AsSecureString }
$pointeur = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Cle)
try {
    Ecrire-CleExport $Sortie ([Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointeur))
} finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointeur) }
if ($InstallerScripts) {
    $dossierExport = Split-Path -Parent ([IO.Path]::GetFullPath($Sortie))
    foreach ($nomExport in 'export-salles.ps1', 'occupation-export.ps1', 'cle-export.ps1') {
        $scriptSource = Join-Path $PSScriptRoot ('..\ad\' + $nomExport)
        Ecrire-ContenuPriveExport (Join-Path $dossierExport $nomExport) ([IO.File]::ReadAllBytes($scriptSource))
    }
    Write-Host 'Trois scripts poses avec leurs droits prives. Reporter le filtre dans occupation-export.ps1.'
}
Write-Host "Cle d'export enregistree dans $Sortie, reservee a SYSTEM et aux administrateurs."
