#Requires -Version 5.1
# Strategies qui empechent la mesure : regles pures, puis parcours du domaine
# avec un annuaire simule. Aucun appel au domaine, aucune GPO reelle.
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path $PSScriptRoot) 'outils\restrictions-gpo.ps1')

$script:reussis = 0
function Verifier($Condition, $Message) {
    if (-not $Condition) { throw "ECHEC : $Message" }
    $script:reussis++
}

Verifier ((@(Get-ProgrammesInterdits 1 @('PowerShell.EXE ', 'maps.exe')) -join ',') -ceq 'powershell.exe') 'casse et espaces ignores'
Verifier ((@(Get-ProgrammesInterdits 1 @('wscript.exe', 'powershell.exe')) -join ',') -ceq 'powershell.exe,wscript.exe') 'les deux programmes du battement'
Verifier (-not (Get-ProgrammesInterdits 0 @('powershell.exe'))) 'strategie desactivee'
Verifier (-not (Get-ProgrammesInterdits $null @('powershell.exe'))) 'strategie absente'
Verifier (-not (Get-ProgrammesInterdits 1 @('powershell_ise.exe', 'pwsh.exe', 'wt.exe'))) 'des noms voisins ne comptent pas'
Verifier ((@(Get-ProgrammesInterdits 1 @('pwsh.exe') @('pwsh.exe')) -join ',') -ceq 'pwsh.exe') 'liste de programmes choisie'

function Rapport($Liens) {
    $corps = ($Liens | ForEach-Object { "<LinksTo><SOMName>x</SOMName><SOMPath>$($_[0])</SOMPath><Enabled>$($_[1])</Enabled></LinksTo>" }) -join ''
    return "<?xml version=`"1.0`"?><GPO xmlns=`"http://www.microsoft.com/GroupPolicy/Settings`"><Name>g</Name>$corps</GPO>"
}
Verifier ((@(Get-LiensActifs (Rapport @(@('monlycee.lan/Postes/A', 'true'), @('monlycee.lan/Postes/B', 'false')))) -join ',') -ceq 'monlycee.lan/Postes/A') 'un lien desactive ne compte pas'
Verifier (-not (Get-LiensActifs (Rapport @()))) 'GPO non liee'

# ------------------------------------------------------------ domaine simule
$script:domaine = @{
    bloque     = @{ Etat = 'AllSettingsEnabled'; Active = 1; Liste = @('maps.exe', 'powershell.exe'); Liens = @(, @('monlycee.lan/Postes/Salle A', 'true')) }
    sansLien   = @{ Etat = 'AllSettingsEnabled'; Active = 1; Liste = @('powershell.exe'); Liens = @() }
    coupee     = @{ Etat = 'UserSettingsDisabled'; Active = 1; Liste = @('powershell.exe'); Liens = @(, @('monlycee.lan/Postes', 'true')) }
    autres     = @{ Etat = 'AllSettingsEnabled'; Active = 1; Liste = @('maps.exe'); Liens = @(, @('monlycee.lan/Postes', 'true')) }
    sansReglage = @{ Etat = 'AllSettingsEnabled'; Active = $null }
}
function Get-GPO { param([switch]$All, $ErrorAction)
    $script:domaine.Keys | Sort-Object | ForEach-Object { [pscustomobject]@{ Id = $_; DisplayName = "GPO $_"; GpoStatus = $script:domaine[$_].Etat } }
}
function Get-GPRegistryValue { param($Guid, $Key, $ValueName, $ErrorAction)
    $g = $script:domaine[$Guid]
    if ($ValueName) {
        if ($null -eq $g.Active) { throw 'reglage absent' }
        return [pscustomobject]@{ Value = $g.Active }
    }
    if ($g.Illisible) { throw 'liste illisible' }
    $g.Liste | ForEach-Object { [pscustomobject]@{ Value = $_ } }
}
function Get-GPOReport { param($Guid, $ReportType, $ErrorAction) Rapport $script:domaine[$Guid].Liens }

$trouvees = @(Get-GposQuiBloquent)
Verifier ($trouvees.Count -eq 1 -and $trouvees[0].Gpo -ceq 'GPO bloque') 'seule la GPO liee, active et bloquante'
Verifier ((@($trouvees[0].Programmes) -join ',') -ceq 'powershell.exe') 'programme interdit nomme'
Verifier ((@($trouvees[0].Liens) -join ',') -ceq 'monlycee.lan/Postes/Salle A') 'unite nommee'

$script:domaine.bloque.Illisible = $true
$refus = $false
try { Get-GposQuiBloquent | Out-Null } catch { $refus = $true }
Verifier $refus 'une liste illisible ne passe pas pour une absence de blocage'

Write-Host "$script:reussis essais reussis, 0 echec(s). Annuaire simule."
