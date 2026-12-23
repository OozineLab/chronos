<#
    Export quotidien du mapping poste -> salle vers le collecteur Chronos.
    Appele par la tache planifiee "Occupation - export AD" (23h30, compte SYSTEM).

    Tous les parametres sont ici plutot que dans les arguments de la tache :
    la regex contient des $ et des espaces qui ne survivent pas proprement au
    passage en ligne de commande.

    Perimetre par defaut (a adapter, TUTORIEL chapitre 8) : toutes les OU telles
    quelles, sauf Serveurs, Domain Controllers et Test.
#>

$ErrorActionPreference = 'Stop'

$journal = Join-Path $PSScriptRoot 'occupation-export.log'
$horodate = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'

try {
    # *>&1 et non 2>&1 : le bilan d'export-salles.ps1 ("N postes retenus,
    # N salles, N hors perimetre") passe par Write-Host, que 2>&1 ne capture
    # pas sous Windows PowerShell 5.1. Or c'est lui qui trahit un filtre qui
    # derive.
    $sortie = & (Join-Path $PSScriptRoot 'export-salles.ps1') `
        -BaseDN     'DC=monlycee,DC=lan' `
        -SalleRegex '^(?!Serveurs$|Domain Controllers$|Test$)(.+)$' `
        -Url        'http://10.10.0.20:8080/mapping' `
        -FichierCle (Join-Path $env:ProgramData 'Chronos-export\cle.txt') *>&1

    # Une ligne par nuit : le bilan, puis ce que le collecteur a enregistre.
    $texte = @($sortie | ForEach-Object {
        if ($_.PSObject.Properties['postes']) { 'collecteur : {0} postes enregistres' -f $_.postes }
        else { "$_".Trim() }
    }) | Where-Object { $_ }
    Add-Content -Path $journal -Value ("[$horodate] OK " + ($texte -join ' ; '))
}
catch {
    Add-Content -Path $journal -Value ("[$horodate] ECHEC " + $_.Exception.Message)
    throw
}

# On ne garde que les 200 dernieres lignes : ce journal doit rester consultable
# a la main apres une annee scolaire, pas grossir indefiniment.
if (Test-Path $journal) {
    $lignes = Get-Content $journal
    if ($lignes.Count -gt 200) {
        $lignes | Select-Object -Last 200 | Set-Content $journal
    }
}
