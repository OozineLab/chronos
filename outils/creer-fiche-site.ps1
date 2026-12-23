#Requires -Version 5.1
<#
    Cree la fiche de site (site.psd1) en posant les questions, plutot qu'en
    editant un fichier a la main.

        .\outils\creer-fiche-site.ps1

    Sur un Windows neuf, les scripts sont bloques ("l'execution de scripts est
    desactivee"). Le reglage le plus etroit, qui ne vaut que pour la fenetre
    ouverte et ne laisse rien derriere lui :

        Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass

    Chaque question arrive avec une valeur deja trouvee quand c'est possible :
    domaine, nom LDAP, controleur, adresse de cette machine, code du site
    deduit du nom des postes. Repondre par Entree accepte la proposition.

    Le jeton n'est pas demande : il est genere. Personne n'a a l'inventer.

    Rien n'est ecrit avant le recapitulatif final. Le fichier produit contient
    les VRAIES valeurs de l'etablissement : il est ignore par git et ne doit
    jamais quitter le poste.

    Ensuite : .\personnaliser.ps1 -Config .\site.psd1 -Sortie ..\chronos-<site>

    Pour rejouer sans interaction, par exemple pour un essai ou une
    reinstallation a l'identique :

        .\outils\creer-fiche-site.ps1 -Reponses @{
            NomSite = 'MonLycee'; DomaineFqdn = 'monlycee.lan'
            ...
        }
#>

[CmdletBinding()]
param(
    # Fichier a produire. Par defaut, site.psd1 a la racine du projet.
    [string] $Sortie,

    # Reponses fournies d'avance : aucune question n'est posee pour ces cles.
    [hashtable] $Reponses,

    # Ecrase une fiche existante sans demander.
    [switch] $Ecraser
)

$ErrorActionPreference = 'Stop'
# Version : fichier VERSION a la racine du paquet (numero, puis commit).
# Deux paquets peuvent porter le meme numero, sans qu'on sache lequel a
# tourne : la version et le commit s'affichent en tete.
$Version = 'inconnue'
$fichierVersion = Join-Path (Split-Path $PSScriptRoot) 'VERSION'
if (Test-Path $fichierVersion) { $Version = ((Get-Content $fichierVersion -TotalCount 2) -join ' ').Trim() }
if (($Version -split ' ').Count -lt 2 -and (Test-Path (Join-Path (Split-Path $PSScriptRoot) '.git'))) {
    try { $Version += ' ' + (& git -C (Split-Path $PSScriptRoot) rev-parse --short HEAD 2>$null) } catch { }
}
$depot = Split-Path $PSScriptRoot
. (Join-Path $PSScriptRoot 'reglages-coeur.ps1')
if (-not $Sortie) { $Sortie = Join-Path $depot 'site.psd1' }
# Chemin complet : l'ecriture passe par .NET, dont le dossier courant n'est pas
# celui de PowerShell, et la commande affichee a la fin doit marcher d'ou l'on est.
$Sortie = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Sortie)
$interactif = -not $Reponses

# ------------------------------------------------------------- verifications

$Regles = @{
    NomSite            = @{ Motif = '^[\w .''-]{2,40}$';           Erreur = '2 a 40 caracteres' }
    DomaineFqdn        = @{ Motif = '^[a-zA-Z0-9.-]+\.[a-zA-Z]+$'; Erreur = 'exemple : monlycee.lan' }
    DomaineDn          = @{ Motif = '^DC=[^,]+(,DC=[^,]+)+$';      Erreur = 'exemple : DC=monlycee,DC=lan' }
    IpDc               = @{ Erreur = 'IPv4 : quatre octets decimaux de 0 a 255, sans zero initial' }
    IpCollecteurPostes = @{ Erreur = 'IPv4 : quatre octets decimaux de 0 a 255, sans zero initial' }
    IpCollecteurAdmin  = @{ Erreur = 'IPv4 : quatre octets decimaux de 0 a 255, sans zero initial' }
    CompteSshAdmin     = @{ Motif = '^[\w.-]{2,32}$';              Erreur = 'nom de compte' }
    CleSsh             = @{ Motif = '^[\w.-]{2,64}$';              Erreur = 'nom de fichier de cle' }
    MailDestinataire   = @{ Motif = '^[^@\s,;]+@[^@\s,;]+\.[^@\s,;]+(\s*,\s*[^@\s,;]+@[^@\s,;]+\.[^@\s,;]+)*$'
                            Erreur = 'une ou plusieurs adresses de courriel, separees par des virgules' }
    MailHierarchie     = @{ Motif = '^([^@\s,;]+@[^@\s,;]+\.[^@\s,;]+)?$';  Erreur = 'une adresse de courriel, ou rien' }
    DomaineExpediteur  = @{ Motif = '^[a-zA-Z0-9.-]+\.[a-zA-Z]+$'; Erreur = 'nom de domaine public' }
}

function Demander {
    param(
        [string] $Cle,
        [string] $Question,
        [string] $Defaut,
        [string] $Aide
    )
    $motif = $Regles[$Cle].Motif
    if ($Reponses -and $Reponses.ContainsKey($Cle)) {
        $valeur = "$($Reponses[$Cle])".Trim()
        if (($motif -and $valeur -notmatch $motif) -or
            ($Cle -in 'IpDc', 'IpCollecteurPostes', 'IpCollecteurAdmin' -and -not (Test-AdresseIPv4 $valeur))) {
            throw "$Cle : valeur invalide ('$valeur'), attendu : $($Regles[$Cle].Erreur)"
        }
        return $valeur
    }
    while ($true) {
        Write-Host ''
        Write-Host "  $Question" -ForegroundColor White
        if ($Aide) { Write-Host "    $Aide" -ForegroundColor DarkGray }
        $invite = if ($Defaut) { "    [$Defaut] > " } else { '    > ' }
        Write-Host $invite -NoNewline -ForegroundColor Cyan
        $saisie = Read-Host
        if (-not $saisie -and $Defaut) { $saisie = $Defaut }
        $saisie = "$saisie".Trim()
        if (-not $saisie) { Write-Host '    Une reponse est necessaire.' -ForegroundColor Yellow; continue }
        if (($motif -and $saisie -notmatch $motif) -or
            ($Cle -in 'IpDc', 'IpCollecteurPostes', 'IpCollecteurAdmin' -and -not (Test-AdresseIPv4 $saisie))) {
            Write-Host "    Format attendu : $($Regles[$Cle].Erreur)" -ForegroundColor Yellow
            continue
        }
        return $saisie
    }
}

function Nouveau-Jeton {
    # 16 octets tires par le generateur cryptographique, ecrits en hexadecimal :
    # 32 caracteres, l'equivalent de "openssl rand -hex 16".
    #
    # NE PAS utiliser la commande courante "(48..57)+(97..102) | Get-Random
    # -Count 32" : elle pioche SANS REMISE dans un vivier de 16 caracteres, et
    # rend donc toujours 16 caracteres, chacun present une seule fois. C'est une
    # simple permutation de "0123456789abcdef", et non un tirage de 32.
    $octets = New-Object byte[] 16
    $tirage = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $tirage.GetBytes($octets) } finally { $tirage.Dispose() }
    return (($octets | ForEach-Object { $_.ToString('x2') }) -join '')
}

# ----------------------------------------------------------------- detection

function Trouver-Domaine {
    $trouve = [pscustomobject]@{ Fqdn = $null; Dn = $null; IpDc = $null; Code = $null }
    try {
        if (Get-Module -ListAvailable -Name ActiveDirectory) {
            Import-Module ActiveDirectory
            $d = Get-ADDomain
            $trouve.Fqdn = $d.DNSRoot
            $trouve.Dn = $d.DistinguishedName
            try {
                $dc = Get-ADDomainController -Discover -ErrorAction Stop
                $trouve.IpDc = ($dc.IPv4Address | Select-Object -First 1)
            } catch { }
            try {
                $noms = (Get-ADComputer -Filter 'Enabled -eq $true' -ResultSetSize 400).Name
                $codes = @{}
                foreach ($n in $noms) {
                    if ($n -match '-([A-Za-z]{2,5})$') {
                        $c = $Matches[1].ToUpper()
                        $codes[$c] = 1 + $(if ($codes.ContainsKey($c)) { $codes[$c] } else { 0 })
                    }
                }
                if ($codes.Count) {
                    $trouve.Code = ($codes.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 1).Key
                }
            } catch { }
        }
    } catch { }
    if (-not $trouve.Fqdn -and $env:USERDNSDOMAIN) { $trouve.Fqdn = $env:USERDNSDOMAIN.ToLower() }
    if ($trouve.Fqdn -and -not $trouve.Dn) {
        $trouve.Dn = ($trouve.Fqdn.Split('.') | ForEach-Object { "DC=$_" }) -join ','
    }
    if ($trouve.Fqdn -and -not $trouve.IpDc) {
        try {
            $trouve.IpDc = (Resolve-DnsName $trouve.Fqdn -Type A -ErrorAction Stop |
                            Select-Object -First 1).IPAddress
        } catch { }
    }
    return $trouve
}

function Trouver-Cartes {
    try {
        return @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction Stop |
                 Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } |
                 Sort-Object InterfaceMetric, InterfaceAlias |
                 ForEach-Object { [pscustomobject]@{ Carte = $_.InterfaceAlias; Adresse = $_.IPAddress; Masque = $_.PrefixLength } })
    } catch { return @() }
}

function Choisir-Adresse {
    # Une VM de collecte a normalement deux cartes, une par reseau. Proposer
    # une valeur par defaut invite a valider sans regarder : c'est ainsi qu'une
    # fiche d'essai a recu la meme adresse pour les deux roles. Avec plusieurs
    # cartes, on les montre et on fait choisir, sans valeur preremplie.
    param([string] $Cle, [string] $Question, [string] $Aide, [object[]] $Cartes)
    if (($Reponses -and $Reponses.ContainsKey($Cle)) -or $Cartes.Count -lt 2) {
        $defaut = if ($Cartes.Count -eq 1) { $Cartes[0].Adresse } else { '' }
        return Demander $Cle $Question $defaut $Aide
    }
    while ($true) {
        Write-Host ''
        Write-Host "  $Question" -ForegroundColor White
        if ($Aide) { Write-Host "    $Aide" -ForegroundColor DarkGray }
        for ($i = 0; $i -lt $Cartes.Count; $i++) {
            Write-Host ("    {0}. {1}/{2}   carte '{3}'" -f ($i + 1), $Cartes[$i].Adresse, $Cartes[$i].Masque, $Cartes[$i].Carte)
        }
        Write-Host "    Numero de la carte (1 a $($Cartes.Count)), ou une autre adresse > " -NoNewline -ForegroundColor Cyan
        $saisie = "$(Read-Host)".Trim()
        if ($saisie -match '^\d+$' -and [int] $saisie -ge 1 -and [int] $saisie -le $Cartes.Count) {
            $saisie = $Cartes[[int] $saisie - 1].Adresse
        }
        if (Test-AdresseIPv4 $saisie) { return $saisie }
        Write-Host "    Repondre par un numero de 1 a $($Cartes.Count), ou par une adresse IPv4." -ForegroundColor Yellow
    }
}

# ------------------------------------------------------------------ deroule

Write-Host ''
Write-Host "Chronos - fiche de site (version $Version)" -ForegroundColor White
Write-Host '  Entree accepte la valeur proposee entre crochets.'
Write-Host '  Rien n''est ecrit avant votre confirmation.'

if ((Test-Path $Sortie) -and -not $Ecraser) {
    if (-not $interactif) { throw "$Sortie existe deja (ajouter -Ecraser)." }
    Write-Host ''
    Write-Host "  $Sortie existe deja. Le remplacer ? [o/N] " -NoNewline -ForegroundColor Yellow
    if ((Read-Host) -notmatch '^[oOyY]') { Write-Host '  Abandon.'; exit 1 }
}

$ad = Trouver-Domaine
$cartes = Trouver-Cartes

$fiche = [ordered] @{}
$fiche.NomSite = Demander 'NomSite' 'Nom de l''etablissement, tel qu''il apparaitra dans les rapports' `
    $(if ($ad.Code) { $ad.Code } elseif ($ad.Fqdn) { ($ad.Fqdn.Split('.')[0]) })
$fiche.DomaineFqdn = Demander 'DomaineFqdn' 'Nom DNS du domaine' $ad.Fqdn 'exemple : monlycee.lan'
$fiche.DomaineDn = Demander 'DomaineDn' 'Le meme domaine en notation LDAP' `
    $(if ($ad.Dn) { $ad.Dn } else { ($fiche.DomaineFqdn.Split('.') | ForEach-Object { "DC=$_" }) -join ',' })
$fiche.IpDc = Demander 'IpDc' 'Adresse du controleur de domaine' $ad.IpDc

$fiche.IpCollecteurPostes = Choisir-Adresse 'IpCollecteurPostes' `
    'Adresse du collecteur cote POSTES' `
    'celle du reseau des salles : les postes y enverront leurs battements' $cartes
$fiche.IpCollecteurAdmin = Choisir-Adresse 'IpCollecteurAdmin' `
    'Adresse du collecteur cote ADMINISTRATION' `
    'celle de l''autre carte, sur le reseau d''administration (pas celui des salles) : pour joindre la machine depuis votre poste' $cartes

# Deux cartes et une seule adresse retenue : sans doute une erreur de numero.
# Les postes n'emettraient pas, et rien ne le montrerait avant le deploiement.
if ($interactif -and $cartes.Count -ge 2 -and $fiche.IpCollecteurPostes -eq $fiche.IpCollecteurAdmin) {
    Write-Host ''
    Write-Host "  La meme adresse ($($fiche.IpCollecteurPostes)) cote postes et cote administration," -ForegroundColor Yellow
    Write-Host '  alors que cette machine a plusieurs cartes. C''est voulu ? [o/N] ' -NoNewline -ForegroundColor Yellow
    if ((Read-Host) -notmatch '^[oOyY]') { Write-Host '  Abandon : relancer pour choisir.'; exit 1 }
}

$fiche.CompteSshAdmin = Demander 'CompteSshAdmin' 'Compte d''administration du collecteur' 'administrateur' `
    'sans effet sur une installation Windows, conserve pour la compatibilite'
$fiche.CleSsh = Demander 'CleSsh' 'Nom du fichier de cle SSH' 'cle-chronos' `
    'sans effet sur une installation Windows'

$fiche.Jeton = if ($Reponses -and $Reponses.ContainsKey('Jeton')) { "$($Reponses.Jeton)" } else { Nouveau-Jeton }

$fiche.MailDestinataire = Demander 'MailDestinataire' 'Adresse(s) de COURRIEL qui recevront les rapports et les alertes' `
    $null 'plusieurs adresses possibles, separees par des virgules'

# Destinataire hierarchique commun a tous les sites : il recoit le
# rapport mensuel, jamais les alertes. Facultatif : on l'ajoute souvent une
# fois l'installation validee.
if ($Reponses -and $Reponses.ContainsKey('MailHierarchie')) {
    $fiche.MailHierarchie = "$($Reponses.MailHierarchie)".Trim()
    if ($fiche.MailHierarchie -notmatch $Regles.MailHierarchie.Motif) {
        throw "MailHierarchie : valeur invalide ('$($fiche.MailHierarchie)'), attendu : $($Regles.MailHierarchie.Erreur)"
    }
} elseif ($interactif) {
    while ($true) {
        Write-Host ''
        Write-Host '  Adresse de COURRIEL du destinataire hierarchique commun' -ForegroundColor White
        Write-Host '    facultatif : Entree pour aucun (a ajouter une fois l''installation validee)' -ForegroundColor DarkGray
        Write-Host '    [aucun] > ' -NoNewline -ForegroundColor Cyan
        $fiche.MailHierarchie = "$(Read-Host)".Trim()
        if ($fiche.MailHierarchie -match $Regles.MailHierarchie.Motif) { break }
        Write-Host "    Format attendu : $($Regles.MailHierarchie.Erreur)" -ForegroundColor Yellow
    }
} else {
    $fiche.MailHierarchie = ''
}

# Domaine d'expediteur : le nom inverse de l'adresse IP publique de sortie
# (chapitre 12.2), JAMAIS celui du destinataire par defaut. Une messagerie
# d'academie publie un DMARC strict : un courriel qui s'en reclame depuis le
# lycee est rejete partout ("550 5.7.26").
$sortieReseau = $null
if ($interactif) {
    Write-Host ''
    Write-Host '  Recherche de l''adresse publique de sortie et de son nom inverse...' -ForegroundColor DarkGray
    try {
        $ipPublique = "$(Invoke-RestMethod -Uri 'https://api.ipify.org' -TimeoutSec 10 -UseBasicParsing)".Trim()
        $nomInverse = (Resolve-DnsName -Name $ipPublique -Type PTR -DnsOnly -ErrorAction Stop |
                       Where-Object { $_.NameHost } | Select-Object -First 1).NameHost
        $sortieReseau = [pscustomobject]@{ Ip = $ipPublique; Nom = "$nomInverse".TrimEnd('.') }
    } catch { }
}
$defautExp = if ($sortieReseau -and $sortieReseau.Nom) { $sortieReseau.Nom } else { $null }
$aideExp = if ($defautExp) { "nom inverse de l'adresse de sortie $($sortieReseau.Ip) ; jamais le domaine du destinataire (chapitre 12.2)" }
           else { 'le nom inverse de l''adresse IP publique de sortie, jamais le domaine du destinataire (chapitre 12.2)' }

function Alertes-Expediteur {
    # Lecture DNS seulement : une politique qui ferait rejeter nos courriels
    # se voit ici, pas au premier rapport mensuel.
    param([string] $Domaine)
    $alertes = @()
    $domainesDestinataires = @($fiche.MailDestinataire -split '\s*,\s*' | ForEach-Object { $_ -replace '^.*@', '' })
    if ($domainesDestinataires -contains $Domaine.ToLower() -or ($domainesDestinataires | Where-Object { $_ -ieq $Domaine })) {
        $alertes += 'c''est le domaine du destinataire : a eviter (chapitre 12.2)'
    }
    try {
        $dmarc = (Resolve-DnsName "_dmarc.$Domaine" -Type TXT -DnsOnly -ErrorAction Stop).Strings -join ''
        if ($dmarc -match 'p\s*=\s*(reject|quarantine)') {
            $alertes += "DMARC en '$($Matches[1])' : un courriel envoye depuis le lycee au nom de ce domaine sera rejete ou classe indesirable"
        }
    } catch { }
    try {
        $spf = @((Resolve-DnsName $Domaine -Type TXT -DnsOnly -ErrorAction Stop).Strings | Where-Object { $_ -like 'v=spf1*' }) -join ' '
        if ($spf -match '-all' -and -not ($sortieReseau -and $spf.Contains($sortieReseau.Ip))) {
            $alertes += 'SPF strict (-all) qui ne cite pas l''adresse de sortie du lycee : rejet probable'
        }
    } catch { }
    return $alertes
}

while ($true) {
    $fiche.DomaineExpediteur = Demander 'DomaineExpediteur' 'Domaine de l''expediteur des courriels' $defautExp $aideExp
    if (-not $interactif) { break }
    $alertes = @(Alertes-Expediteur $fiche.DomaineExpediteur)
    if (-not $alertes) { break }
    foreach ($a in $alertes) { Write-Host "    ATTENTION : $a" -ForegroundColor Yellow }
    Write-Host '    Garder ce domaine quand meme ? [o/N] ' -NoNewline -ForegroundColor Yellow
    if ((Read-Host) -match '^[oOyY]') { break }
}

# ------------------------------------------------------------ recapitulatif

Write-Host ''
Write-Host '  Recapitulatif' -ForegroundColor Cyan
foreach ($cle in $fiche.Keys) {
    # Le jeton n'est pas affiche : il n'a pas a trainer dans un historique de
    # console, ni dans une capture d'ecran envoyee pour depannage.
    $valeur = if ($cle -eq 'Jeton') { '(genere, 32 caracteres)' } else { $fiche[$cle] }
    Write-Host ("    {0,-20} {1}" -f $cle, $valeur)
}

if ($interactif) {
    Write-Host ''
    Write-Host "  Ecrire $Sortie ? [O/n] " -NoNewline -ForegroundColor Yellow
    if ((Read-Host) -match '^[nN]') { Write-Host '  Abandon, rien n''a ete ecrit.'; exit 1 }
}

# --------------------------------------------------------------- ecriture

$entete = @"
# ---------------------------------------------------------------------------
#  Fiche de site, produite par outils\creer-fiche-site.ps1 le $(Get-Date -Format 'dd/MM/yyyy HH:mm').
#
#  Ce fichier contient les VRAIES valeurs de l'etablissement, jeton compris.
#  Il est ignore par git : il ne doit jamais etre envoye ni publie.
#
#  Pour produire la copie du site :
#    .\personnaliser.ps1 -Config .\site.psd1 -Sortie ..\chronos-<site>
# ---------------------------------------------------------------------------
@{
"@

$corps = foreach ($cle in $fiche.Keys) { "    {0,-18} = '{1}'" -f $cle, ($fiche[$cle] -replace "'", "''") }
$contenu = ($entete, ($corps -join "`r`n"), '}') -join "`r`n"
# UTF-8 AVEC BOM : un nom d'etablissement accentue perdrait ses accents
# en ASCII (remplaces par "?"), sans avertissement, et ce nom titre chaque rapport. PowerShell 5.1
# lit correctement un .psd1 UTF-8 s'il porte le BOM.
[IO.File]::WriteAllText($Sortie, $contenu + "`r`n", (New-Object Text.UTF8Encoding $true))

Write-Host ''
Write-Host "  Fiche ecrite : $Sortie" -ForegroundColor Green
Write-Host ''
Write-Host '  Etape suivante :' -ForegroundColor Cyan
# Chemins complets : la commande doit marcher recopiee telle quelle, quel que
# soit le dossier d'ou le script a ete lance.
Write-Host ("    & '{0}' -Config '{1}' -Sortie '{2}'" -f (Join-Path $depot 'personnaliser.ps1'), $Sortie,
    (Join-Path (Split-Path $depot) ('chronos-' + ($fiche.NomSite -replace '[^\w-]', ''))))
Write-Host ''
exit 0
