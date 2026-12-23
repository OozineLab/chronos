<#
    Enregistrement DNS du collecteur (10.10.0.20) dans le domaine monlycee.lan.

    Fait trois choses :
      1. retire un eventuel PTR orphelin sur cette adresse (ancienne machine
         demantelee dont l'enregistrement inverse a survecu) ; refuse si le PTR
         designe une machine qui existe encore
      2. cree l'enregistrement A chronos.monlycee.lan -> 10.10.0.20
      3. recree le PTR correspondant vers chronos

    A lancer SUR LE DC (RDP) dans un PowerShell administrateur, ou a distance
    avec le module DnsServer. Affiche l'etat avant et apres, et n'ecrit rien
    sans avoir montre ce qu'il va changer.

        .\dns-chronos.ps1              # montre ce qui serait fait, n'ecrit RIEN
        .\dns-chronos.ps1 -Appliquer   # applique reellement
#>

[CmdletBinding()]
param(
    [string] $Zone        = 'monlycee.lan',
    [string] $Nom         = 'chronos',
    [string] $Ip          = '10.10.0.20',
    # Par defaut, deduits de l'adresse IP : zone inverse du /24 et dernier
    # octet. A preciser seulement si la zone inverse du domaine est decoupee
    # autrement (voir Get-DnsServerZone).
    [string] $ZoneInverse,
    [string] $NomInverse,
    [switch] $Appliquer
)

$ErrorActionPreference = 'Stop'
Import-Module DnsServer

$octets = $Ip.Split('.')
if (-not $ZoneInverse) { $ZoneInverse = "$($octets[2]).$($octets[1]).$($octets[0]).in-addr.arpa" }
if (-not $NomInverse)  { $NomInverse  = $octets[3] }

function Titre($t) { Write-Host ""; Write-Host "=== $t ===" -ForegroundColor Cyan }

# ---------------------------------------------------------------- etat avant

Titre "Etat actuel"

$ptrAvant = Get-DnsServerResourceRecord -ZoneName $ZoneInverse -Name $NomInverse `
              -RRType Ptr -ErrorAction SilentlyContinue
if ($ptrAvant) {
    foreach ($p in $ptrAvant) {
        Write-Host ("  PTR {0}.{1} -> {2}" -f $NomInverse, $ZoneInverse, $p.RecordData.PtrDomainName)
    }
} else {
    Write-Host "  aucun PTR pour $Ip"
}

$aAvant = Get-DnsServerResourceRecord -ZoneName $Zone -Name $Nom `
            -RRType A -ErrorAction SilentlyContinue
if ($aAvant) {
    foreach ($a in $aAvant) {
        Write-Host ("  A   {0}.{1} -> {2}" -f $Nom, $Zone, $a.RecordData.IPv4Address)
    }
} else {
    Write-Host "  aucun A pour $Nom.$Zone"
}

# Garde-fou : ne jamais toucher a un PTR qui pointe vers une machine vivante.
foreach ($p in $ptrAvant) {
    $cible = $p.RecordData.PtrDomainName.TrimEnd('.')
    $aCible = Resolve-DnsName $cible -Type A -ErrorAction SilentlyContinue
    if ($aCible) {
        Write-Host ""
        Write-Host "  ARRET : le PTR pointe vers $cible qui resout encore vers" -ForegroundColor Red
        Write-Host "  $($aCible.IPAddress -join ', '). Ce n'est pas un orphelin." -ForegroundColor Red
        Write-Host "  Verifier manuellement avant toute suppression." -ForegroundColor Red
        exit 1
    }
}

# ------------------------------------------------------------------- actions

Titre "Modifications prevues"
if ($ptrAvant) { Write-Host "  - SUPPRIMER le PTR $NomInverse.$ZoneInverse (orphelin)" }
Write-Host "  - CREER  A   $Nom.$Zone -> $Ip"
Write-Host "  - CREER  PTR $Ip -> $Nom.$Zone"

if (-not $Appliquer) {
    Write-Host ""
    Write-Host "  Essai a blanc : rien n'a ete modifie." -ForegroundColor Yellow
    Write-Host "  Relancer avec -Appliquer pour executer." -ForegroundColor Yellow
    exit 0
}

Titre "Application"

if ($ptrAvant) {
    Remove-DnsServerResourceRecord -ZoneName $ZoneInverse -Name $NomInverse `
        -RRType Ptr -Force -Confirm:$false
    Write-Host "  PTR orphelin supprime"
}

if ($aAvant) {
    Write-Host "  A deja present, non recree"
} else {
    # -CreatePtr genere aussi l'enregistrement inverse dans la zone adequate.
    Add-DnsServerResourceRecordA -ZoneName $Zone -Name $Nom `
        -IPv4Address $Ip -CreatePtr
    Write-Host "  A + PTR crees"
}

# ---------------------------------------------------------------- validation

Titre "Verification"
Start-Sleep -Seconds 2
Clear-DnsClientCache

$direct = Resolve-DnsName "$Nom.$Zone" -Type A -ErrorAction SilentlyContinue
if ($direct) {
    Write-Host ("  {0}.{1} -> {2}" -f $Nom, $Zone, ($direct.IPAddress -join ', '))
} else {
    Write-Host "  ECHEC : $Nom.$Zone ne resout pas" -ForegroundColor Red
}

$inverse = Resolve-DnsName $Ip -Type PTR -ErrorAction SilentlyContinue
if ($inverse) {
    Write-Host ("  {0} -> {1}" -f $Ip, ($inverse.NameHost -join ', '))
} else {
    Write-Host "  ECHEC : pas de resolution inverse pour $Ip" -ForegroundColor Red
}

Write-Host ""
Write-Host "  Termine. Pour revenir en arriere :" -ForegroundColor DarkGray
Write-Host "    Remove-DnsServerResourceRecord -ZoneName $Zone -Name $Nom -RRType A -Force" -ForegroundColor DarkGray
Write-Host ""
