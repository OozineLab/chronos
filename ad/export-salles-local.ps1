#Requires -Version 5.1
<#
    Export nocturne des salles, sur le serveur Chronos lui-meme.

    Installe par le setup (outils\assistant-chronos.ps1). Lit l'annuaire avec le
    compte ordinateur de la machine, construit la liste "poste -> salle" et la
    remet au collecteur local. Remplace, pour une installation faite par le
    setup, la tache du controleur de domaine du chapitre 8 : rien n'est pose
    sur le controleur.

    Les regles sont fixees par le setup dans %ProgramData%\Chronos\salles.json :
      - BaseDN     : l'unite de depart. Toute unite qui s'y trouve est mesuree,
                     y compris une salle creee plus tard ;
      - Exclusions : les unites a ne PAS mesurer, par leur nom ;
      - Regrouper  : une salle coupee en plusieurs unites selon le modele de PC
                     ("Salle B12" et "Salle B12 Win10") ne compte qu'une fois ;
      - Intactes   : les unites dont l'installateur a refuse le regroupement
                     propose : elles gardent leur nom.

    Une unite mesuree pour la premiere fois est signalee par courriel : c'est
    la contrepartie de l'inclusion automatique. Une unite qui n'est pas une
    salle se voit ainsi le lendemain, pas au rapport du mois.

        .\export-salles-local.ps1          # export reel
        .\export-salles-local.ps1 -Essai   # affiche le resultat, n'envoie rien
#>

[CmdletBinding()]
param(
    [string] $Config = (Join-Path $env:ProgramData 'Chronos\salles.json'),

    # Affiche ce qui serait envoye, sans rien envoyer ni ecrire.
    [switch] $Essai,

    # Charge seulement les fonctions : le setup s'en sert pour son apercu, et
    # l'apercu donne ainsi exactement le resultat de l'export.
    [switch] $Bibliotheque
)

# Suffixes de modele retires du nom d'une unite quand on regroupe : version
# de Windows, "new", generation du modele, avec ou sans marque ni annee. Sans
# cela, une meme salle serait coupee en plusieurs unites selon ses PC.
# Un "G + chiffre" seul n'en est PAS un : "Salle G1" et "Salle G2" sont deux
# salles, qu'il fusionnerait en "Salle". Il lui faut un
# second marqueur : HP, une annee, ou winXX.
$SuffixesModele = '(?:\s+HP\s+G\d+(?:\s+20\d\d)?|\s+G\d+\s+HP(?:\s+20\d\d)?|\s+G\d+\s+20\d\d|\s+G\d+\s+win\s?1[01]|\s+win\s?1[01]|\s+new)?'
# Les memes sans "G + chiffre + winXX", le seul ambigu : un modele sous cette
# version de Windows, ou une salle "G + chiffre" ? Voir Get-NomSalle.
$SuffixesSurs = '(?:\s+HP\s+G\d+(?:\s+20\d\d)?|\s+G\d+\s+HP(?:\s+20\d\d)?|\s+G\d+\s+20\d\d|\s+win\s?1[01]|\s+new)?'

function Retirer-Suffixe {
    param([string] $Nom, [string] $Suffixes)
    $m = [regex]::Match($Nom, '^(.+?)' + $Suffixes + '$', 'IgnoreCase')
    if ($m.Success -and $m.Groups[1].Value.Trim()) { return $m.Groups[1].Value.Trim() }
    return $Nom
}

function Get-UniteDePoste {
    # CN=PC-01,OU=Salle B12,OU=Postes,... -> "Salle B12" ; $null hors unite
    # (conteneur Computers). Meme regle que ad\export-salles.ps1 : la premiere
    # unite du nom distinctif.
    param([string] $Dn)
    if ($Dn -match '(?:^|,)OU=((?:[^,\\]|\\.)+)') { return ($Matches[1] -replace '\\(.)', '$1') }
    return $null
}

function Get-NomSalle {
    # Nom de salle d'une unite, ou $null si elle est exclue.
    param([string] $Unite, [string[]] $Exclusions, [bool] $Regrouper, [string[]] $Intactes = @())
    $nom = $Unite.Trim()
    foreach ($e in $Exclusions) { if ($nom -ieq "$e".Trim()) { return $null } }
    # La regle ne fait que proposer : un regroupement refuse a l'installation
    # laisse ses unites intactes.
    foreach ($i in $Intactes) { if ($nom -ieq "$i".Trim()) { return $nom } }
    if ($Regrouper) {
        $court = Retirer-Suffixe $nom $SuffixesModele
        # "Salle G12 win11" est la salle G12 sous Windows 11, pas "Salle" : quand
        # le suffixe ambigu emporterait tous les chiffres du nom, et que les
        # suffixes surs en laissent, ce sont eux qui s'appliquent.
        $sur = Retirer-Suffixe $nom $SuffixesSurs
        if ($court -notmatch '\d' -and $sur -match '\d') { $court = $sur }
        $nom = $court
    }
    return $nom
}

if ($Bibliotheque) { return }

# ------------------------------------------------------------------ export

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'cle-export.ps1')
$donnees = Join-Path $env:ProgramData 'Chronos'
$journal = Join-Path $donnees 'export-salles.log'

function Noter {
    param([string] $Texte)
    $ligne = '{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Texte
    Write-Host $ligne
    if (-not $Essai) { Add-Content -Path $journal -Value $ligne -Encoding UTF8 }
}

# Une tache planifiee ne garde rien de ce que le script ecrit : tout passe par
# le journal, y compris l'erreur qui l'arrete.
trap {
    Noter "ECHEC : $($_.Exception.Message)"
    exit 1
}

# Journal borne : une ligne ou deux par nuit, mais il ne doit pas grossir sans fin.
if (-not $Essai -and (Test-Path $journal)) {
    $lignes = @(Get-Content $journal -Encoding UTF8)
    if ($lignes.Count -gt 1000) { $lignes[-500..-1] | Set-Content $journal -Encoding UTF8 }
}

if (-not (Test-Path $Config)) { throw "reglages introuvables : $Config. Relancer le setup du serveur Chronos." }
$regles = Get-Content $Config -Raw -Encoding UTF8 | ConvertFrom-Json
$exclusions = @($regles.Exclusions | Where-Object { $_ })
$regrouper = [bool] $regles.Regrouper
$intactes = @($regles.Intactes | Where-Object { $_ })

# Jeton et port : ceux du collecteur, lus dans sa configuration.
$reglages = @{}
foreach ($ligne in (Get-Content (Join-Path $donnees 'chronos.env') -Encoding UTF8)) {
    $l = $ligne.Trim()
    if (-not $l -or $l.StartsWith('#') -or $l -notmatch '=') { continue }
    $cle, $valeur = $l -split '=', 2
    $reglages[$cle.Trim()] = $valeur.Trim().Trim('"', "'")
}
$port = if ($reglages['OCC_PORT']) { [int] $reglages['OCC_PORT'] } else { 8080 }
if (-not (Test-CleExport $reglages['OCC_TOKEN_MAPPING'] $reglages['OCC_TOKEN'])) { throw 'OCC_TOKEN_MAPPING absent, invalide ou identique au jeton des postes. Relancer le setup.' }

Import-Module ActiveDirectory
$postes = @(Get-ADComputer -SearchBase $regles.BaseDN -SearchScope Subtree -Filter 'Enabled -eq $true')

$mapping = @{}
$unites = @{}
$ignores = 0
foreach ($p in $postes) {
    $unite = Get-UniteDePoste $p.DistinguishedName
    if (-not $unite) { $ignores++; continue }
    $salle = Get-NomSalle $unite $exclusions $regrouper $intactes
    if (-not $salle) { $ignores++; continue }
    $mapping[$p.Name.ToUpper()] = $salle
    if (-not $unites.ContainsKey($unite)) {
        $unites[$unite] = [pscustomobject]@{ unite = $unite; salle = $salle; postes = 0 }
    }
    $unites[$unite].postes++
}
if (-not $mapping.Count) {
    throw 'aucun poste retenu : verifier l''unite de depart et les exclusions en relancant le setup.'
}
$nbSalles = @($mapping.Values | Sort-Object -Unique).Count
$bilan = '{0} postes dans {1} salles, {2} hors perimetre' -f $mapping.Count, $nbSalles, $ignores

if ($Essai) {
    Write-Host $bilan
    $unites.Values | Sort-Object salle, unite | Format-Table salle, unite, postes -AutoSize | Out-Host
    exit 0
}

# Remise au collecteur local. Pas de proxy : un proxy de la machine
# intercepterait l'adresse locale.
[System.Net.WebRequest]::DefaultWebProxy = $null
$octets = [Text.Encoding]::UTF8.GetBytes(($mapping | ConvertTo-Json -Compress))
$reponse = Invoke-RestMethod -Uri "http://127.0.0.1:$port/mapping" -Method Post -Body $octets `
    -ContentType 'application/json; charset=utf-8' -Headers @{ 'X-Token' = $reglages['OCC_TOKEN_MAPPING'] } `
    -TimeoutSec 30 -UseBasicParsing
Noter ('{0} ; le collecteur en connait {1}' -f $bilan, $reponse.postes)

# ------------------------------------------------------ nouvelles unites

$connues = Join-Path $donnees 'unites-connues.json'
$avant = $null
# En deux temps : sous Windows PowerShell 5.1, ConvertFrom-Json rend un tableau
# JSON comme UN seul objet, et @( ... | ConvertFrom-Json) en ferait une liste
# d'un element. Toutes les unites paraitraient alors nouvelles chaque nuit.
if (Test-Path $connues) { $lu = Get-Content $connues -Raw -Encoding UTF8 | ConvertFrom-Json; $avant = @($lu) }
$nouvelles = @()
if ($null -ne $avant) {
    $nouvelles = @($unites.Values | Where-Object { $avant -notcontains $_.unite } | Sort-Object unite)
}

$envoye = $true
if ($nouvelles.Count) {
    Noter ('nouvelle(s) unite(s) mesuree(s) : {0}' -f (($nouvelles | ForEach-Object { $_.unite }) -join ', '))
    $fichier = Join-Path $env:TEMP ('chronos-unites-' + [guid]::NewGuid() + '.json')
    [IO.File]::WriteAllText($fichier, (ConvertTo-Json -InputObject $nouvelles), (New-Object Text.UTF8Encoding $false))
    $app = Split-Path -Parent $MyInvocation.MyCommand.Path
    $python = if ($regles.Python) { $regles.Python } else { 'C:\Chronos\python\python.exe' }
    & $python (Join-Path $app 'signaler_unites.py') $fichier
    $envoye = ($LASTEXITCODE -eq 0)
    Remove-Item $fichier -Force -ErrorAction SilentlyContinue
    if ($envoye) { Noter 'courriel envoye' } else { Noter 'courriel NON envoye : nouvel essai a l''export suivant' }
}

# La liste n'avance que si le courriel est parti : sinon il repartira demain,
# plutot que de laisser passer une unite sans que personne le sache.
if ($envoye) {
    $liste = @($unites.Keys | Sort-Object)
    [IO.File]::WriteAllText($connues, (ConvertTo-Json -InputObject $liste), (New-Object Text.UTF8Encoding $false))
}
exit 0
