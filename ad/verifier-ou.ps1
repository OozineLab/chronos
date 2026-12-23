<#
    Reconnaissance avant installation : quelles OU contiennent des postes, combien,
    et quel nom de salle en sortirait. LECTURE SEULE, rien n'est envoye ni modifie.

        .\verifier-ou.ps1

    Donne les deux seuls parametres dont l'export a besoin : -BaseDN et -SalleRegex.

    Hors domaine, on peut rejouer une liste de DN deja extraite :
        .\verifier-ou.ps1 -DepuisFichier .\dn.txt
#>

[CmdletBinding()]
param(
    # Restreint la recherche ; par defaut tout le domaine est balaye.
    [string] $BaseDN,

    # Expression testee pour extraire le nom court de la salle.
    [string] $SalleRegex = '^Salle\s+(.+)$',

    # Fichier de DN (un par ligne) au lieu d'interroger l'annuaire.
    [string] $DepuisFichier
)

$ErrorActionPreference = 'Stop'

function Get-OuParente {
    param([string] $Dn)
    if ($Dn -match '(?:^|,)OU=([^,]+)') { return $Matches[1] -replace '\\,', ',' }
    return $null
}

function Get-SuffixeCommun {
    param([string[]] $Dns)
    if (-not $Dns) { return $null }
    # On compare les composants depuis la fin (DC=lan, DC=exemple, OU=Postes...)
    $decoupes = $Dns | ForEach-Object { ,($_ -split '(?<!\\),') }
    $commun = @()
    $profondeur = ($decoupes | ForEach-Object { $_.Count } | Measure-Object -Minimum).Minimum
    for ($i = 1; $i -lt $profondeur; $i++) {
        $candidat = $decoupes[0][$decoupes[0].Count - $i]
        $tous = $true
        foreach ($d in $decoupes) {
            if ($d[$d.Count - $i] -ne $candidat) { $tous = $false; break }
        }
        if (-not $tous) { break }
        $commun = ,$candidat + $commun
    }
    if ($commun.Count) { return ($commun -join ',') }
    return $null
}

# --- collecte -------------------------------------------------------------

if ($DepuisFichier) {
    $dns = Get-Content $DepuisFichier | Where-Object { $_.Trim() }
} else {
    Import-Module ActiveDirectory
    $params = @{ Filter = 'Enabled -eq $true'; Properties = 'DistinguishedName' }
    if ($BaseDN) { $params['SearchBase'] = $BaseDN; $params['SearchScope'] = 'Subtree' }
    $dns = (Get-ADComputer @params).DistinguishedName
}

if (-not $dns) { throw "Aucun compte ordinateur trouve. Verifier -BaseDN." }

# --- analyse --------------------------------------------------------------

$lignes = foreach ($dn in $dns) {
    $ou = Get-OuParente $dn
    [pscustomobject]@{ Dn = $dn; Ou = $ou }
}

$groupes = $lignes | Where-Object Ou | Group-Object Ou | Sort-Object Name
$sansOu  = ($lignes | Where-Object { -not $_.Ou }).Count

Write-Host ""
Write-Host ("Postes actifs analyses : {0}" -f $dns.Count)
Write-Host ("OU contenant des postes : {0}" -f $groupes.Count)
if ($sansOu) { Write-Host ("  dont {0} hors de toute OU (conteneur Computers ?)" -f $sansOu) -ForegroundColor Yellow }
Write-Host ""
Write-Host ("{0,-34} {1,7}   {2}" -f 'OU', 'postes', "nom de salle retenu")
Write-Host ("{0,-34} {1,7}   {2}" -f ('-' * 34), '-------', ('-' * 24))

$retenus = 0
$ignores = 0
foreach ($g in $groupes) {
    if ($SalleRegex -and $g.Name -notmatch $SalleRegex) {
        Write-Host ("{0,-34} {1,7}   {2}" -f $g.Name, $g.Count, '(ignoree)') -ForegroundColor DarkGray
        $ignores += $g.Count
        continue
    }
    $salle = if ($SalleRegex -and $Matches.Count -gt 1) { $Matches[1].Trim() } else { $g.Name.Trim() }
    Write-Host ("{0,-34} {1,7}   {2}" -f $g.Name, $g.Count, $salle)
    $retenus += $g.Count
}

Write-Host ""
Write-Host ("Retenus : {0} postes / Ignores : {1}" -f $retenus, $ignores)

$suffixe = Get-SuffixeCommun ($lignes | Where-Object Ou | Select-Object -ExpandProperty Dn)
Write-Host ""
if ($suffixe) {
    Write-Host "A utiliser pour l'export :"
    Write-Host ("  -BaseDN '{0}'" -f $suffixe)
} else {
    Write-Host "Pas de racine commune : passer le -BaseDN a la main." -ForegroundColor Yellow
}
Write-Host ("  -SalleRegex '{0}'" -f $SalleRegex)
if ($ignores -gt 0) {
    Write-Host ""
    Write-Host "Des OU sont ignorees par l'expression ci-dessus." -ForegroundColor Yellow
    Write-Host "Si ce sont bien des salles, relancer avec -SalleRegex '^(.+)$' (toutes les OU)."
}
Write-Host ""
