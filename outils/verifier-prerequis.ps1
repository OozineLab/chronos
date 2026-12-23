#Requires -Version 5.1
<#
    Verification des prerequis avant d'installer Chronos dans un etablissement.

    LECTURE SEULE : ce script n'ecrit rien dans l'annuaire, n'envoie rien, et ne
    modifie aucune machine. Il repond a une seule question : peut-on installer
    ici, et avec quels reglages ?

        .\verifier-prerequis.ps1
        .\verifier-prerequis.ps1 -IpCollecteur 10.10.0.20
        .\verifier-prerequis.ps1 -Sortie C:\Temp\prerequis.txt

    Sur un Windows neuf, les scripts sont bloques ("l'execution de scripts est
    desactivee") : c'est la toute premiere chose que l'on rencontre. Le
    reglage le plus etroit, qui ne vaut que pour la fenetre ouverte et ne
    laisse rien derriere lui :

        Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass

    A lancer sur le controleur de domaine, ou sur la machine qui recevra le
    collecteur, avec un compte qui lit l'annuaire.

    Sur un Windows client, les outils d'administration d'annuaire ne sont
    jamais la d'origine : ce sont des fonctionnalites a la demande. Le cas
    normal au premier lancement est donc "module absent", et le script donne
    alors la commande exacte a passer.

    Hors domaine, on peut rejouer une liste de noms distinctifs deja extraite :

        # sur le controleur de domaine
        Get-ADComputer -Filter 'Enabled -eq $true' |
            Select-Object -ExpandProperty DistinguishedName |
            Set-Content C:\Temp\postes.txt -Encoding UTF8

        # ailleurs
        .\verifier-prerequis.ps1 -DepuisFichier C:\Temp\postes.txt

    Le compte rendu est affiche et ecrit dans un fichier, a joindre a une
    demande d'aide. ATTENTION : ce fichier contient les vraies valeurs de
    l'etablissement (noms d'unites, domaine). Il ne doit jamais etre publie.

    Code retour 0 si l'installation peut commencer, 1 s'il reste a corriger.
#>

[CmdletBinding()]
param(
    # Racine de recherche des comptes ordinateurs. Par defaut, tout le domaine.
    [string] $BaseDN,

    # Liste de noms distinctifs, un par ligne, au lieu d'interroger l'annuaire.
    [string] $DepuisFichier,

    # Adresse prevue pour le collecteur : teste son port depuis ici.
    [string] $IpCollecteur,

    # Port du collecteur : 8080, celui du battement des postes, sauf essai sur
    # un autre port (OCC_PORT).
    [int] $Port = 8080,

    # Fichier de compte rendu. Par defaut, a cote de ce script.
    [string] $Sortie,

    # Part des postes concentree dans une seule unite au-dela de laquelle le
    # domaine n'est pas range par salle. Entre les deux seuils : avertissement.
    [int] $SeuilEchec = 60,
    [int] $SeuilAvertissement = 35,

    # Une unite au nom evocateur mais qui contient au moins ce nombre de postes
    # n'est PAS proposee a l'exclusion : "Reserve" ou "Stock" sont parfois de
    # vraies salles. Le technicien tranche, le script ne tranche pas pour lui.
    [int] $TaillePourDouter = 5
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

# Unites qui ne contiennent pas de postes de travail. Deux listes, parce que
# tous les noms ne se valent pas. La comparaison ignore la casse et les
# accents ("Obsoletes" = "Obsoletes" accentue).
#
# Toujours exclues, quelle que soit leur taille : ces noms designent a coup
# sur autre chose que des postes de salle. Le garde-fou de taille garderait une
# unite "Serveurs" de quelques comptes, et les serveurs seraient mesures
# comme une salle.
$ExclusionsToujours = @('Domain Controllers', 'Serveurs', 'Servers', 'Server')
# ... et tout nom qui CONTIENT l'un de ces mots, en mot entier :
# "Serveurs <autre mot>" peut porter le serveur Chronos lui-meme, et un nom
# exact ne le reconnaitrait pas.
$MotifToujours = '(^|[^a-z])(serveurs?|servers?|nas|controleurs?|domain controllers)([^a-z]|$)'

# Exclues si petites : noms ambigus, qui sont parfois de vraies salles
# ("Reserve", "Stock"). Au-dela de $TaillePourDouter postes, gardees et
# signalees. La liste est une PROPOSITION : chaque site verifie la sienne.
$ExclusionsSiPetites = @(
    'Test', 'Tests',
    'Recette', 'EnAttente', 'En attente', 'Attente', 'Autres', 'Divers',
    'Quarantaine', 'Deploiement', 'Deployment', 'Obsoletes', 'Hors service',
    'Stock', 'Pret', 'Reserve', 'Imprimantes'
)

# Nombre de postes en dessous duquel une unite merite un coup d'oeil : souvent
# un poste de bureau range seul, parfois une unite oubliee.
$SeuilPetiteUnite = 1

# ------------------------------------------------------------------ affichage

$lignes = New-Object System.Collections.Generic.List[string]
$controles = New-Object System.Collections.Generic.List[object]

function Ecrire {
    param([string] $Texte = '', [string] $Couleur = 'Gray')
    $lignes.Add($Texte)
    Write-Host $Texte -ForegroundColor $Couleur
}

function Titre {
    param([string] $Texte)
    Ecrire ''
    Ecrire "=== $Texte ===" 'Cyan'
}

function Controle {
    param(
        [string] $Nom,
        [ValidateSet('OK', 'ATTENTION', 'ECHEC', 'INFO')] [string] $Etat,
        [string] $Detail
    )
    $controles.Add([pscustomobject]@{ Nom = $Nom; Etat = $Etat; Detail = $Detail })
    $couleur = switch ($Etat) {
        'OK'        { 'Green' }
        'ATTENTION' { 'Yellow' }
        'ECHEC'     { 'Red' }
        default     { 'Gray' }
    }
    Ecrire ("  {0,-9} {1,-34} {2}" -f $Etat, $Nom, $Detail) $couleur
}

# ------------------------------------------------------------------ fonctions

function Get-OuParente {
    param([string] $Dn)
    if ($Dn -match '(?:^|,)OU=([^,]+)') { return $Matches[1] -replace '\\,', ',' }
    return $null
}

function Get-NomCommun {
    param([string] $Dn)
    if ($Dn -match '^CN=([^,]+)') { return $Matches[1] -replace '\\,', ',' }
    return $null
}

function Get-Normalise {
    # Minuscules, sans accents : "Obsoletes", "obsoletes" et "Obsoletes" avec
    # accent doivent se reconnaitre. La decomposition separe la lettre de son
    # accent, qu'il ne reste qu'a jeter.
    param([string] $Texte)
    $decompose = $Texte.Normalize([Text.NormalizationForm]::FormD).ToCharArray() |
        Where-Object { [Globalization.CharUnicodeInfo]::GetUnicodeCategory($_) -ne 'NonSpacingMark' }
    return (-join $decompose).ToLower().Trim()
}

function Get-CodeSite {
    # Convention attendue : un code d'etablissement en fin de nom de poste,
    # par exemple PC-00123-ABC. Renvoie le code le plus frequent.
    param([string[]] $Noms)
    $codes = @{}
    foreach ($nom in $Noms) {
        if ($nom -match '-([A-Za-z]{2,5})$') {
            $code = $Matches[1].ToUpper()
            $codes[$code] = 1 + $(if ($codes.ContainsKey($code)) { $codes[$code] } else { 0 })
        }
    }
    if (-not $codes.Count) { return $null }
    $principal = $codes.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 1
    return [pscustomobject]@{
        Code    = $principal.Key
        Nombre  = $principal.Value
        Autres  = ($codes.Count - 1)
    }
}

function Get-RegexExclusion {
    param([string[]] $Noms)
    if (-not $Noms) { return '^(.+)$' }
    # L'echappement protege le point et la parenthese, mais transforme aussi
    # l'espace en "\ ", illisible dans un fichier de configuration : on le remet.
    $echappes = $Noms | ForEach-Object { ([regex]::Escape($_) -replace '\\ ', ' ') + '$' }
    return '^(?!' + ($echappes -join '|') + ')(.+)$'
}

# --------------------------------------------------------------- introduction

Ecrire ''
Ecrire "Chronos - verification des prerequis (version $Version)" 'White'
Ecrire ("Lance le {0} sur {1}" -f (Get-Date -Format 'dd/MM/yyyy HH:mm'), $env:COMPUTERNAME)
Ecrire 'Lecture seule : rien n''est modifie ni envoye.'

# ------------------------------------------------------------ 1. environnement

Titre 'Environnement'

Controle 'Version de PowerShell' 'INFO' $PSVersionTable.PSVersion.ToString()
try {
    $os = (Get-CimInstance Win32_OperatingSystem).Caption
    Controle 'Systeme de cette machine' 'INFO' $os
} catch {
    Controle 'Systeme de cette machine' 'INFO' 'inconnu'
}

# Machine jointe au domaine : condition d'installation assumee, pas un confort.
# Sous le compte systeme, c'est le compte ordinateur qui se presente au
# partage des rapports et qui lit l'annuaire ; hors domaine, il n'a aucune
# identite.
$membreDomaine = $false
try { $membreDomaine = (Get-CimInstance Win32_ComputerSystem).PartOfDomain } catch { }
if ($membreDomaine) {
    Controle 'Machine jointe au domaine' 'OK' ((Get-CimInstance Win32_ComputerSystem).Domain)
} elseif ($DepuisFichier) {
    Controle 'Machine jointe au domaine' 'ATTENTION' 'non : acceptable pour ce controle sur liste, mais le collecteur devra etre installe sur une machine jointe'
} else {
    Controle 'Machine jointe au domaine' 'ECHEC' 'non : le collecteur doit etre installe sur une machine jointe au domaine (depot des rapports, lecture de l''annuaire)'
}

# Si ce script tourne, la politique le permet deja. Ce qui reste utile : voir
# si quelqu'un l'a elargie durablement pour y arriver, et savoir la remettre.
$politiqueDurable = @('CurrentUser', 'LocalMachine') | Where-Object {
    (Get-ExecutionPolicy -Scope $_) -in 'Unrestricted', 'Bypass' }
if ($politiqueDurable) {
    # INFO et non ATTENTION : c'est de l'hygiene du poste, pas un obstacle a
    # l'installation, et le verdict ne doit pas en dependre.
    Controle 'Politique d''execution' 'INFO' ("elargie durablement ({0}) ; la fenetre suffisait : -Scope Process" -f ($politiqueDurable -join ', '))
    foreach ($portee in $politiqueDurable) {
        Ecrire ("    pour revenir en arriere : Set-ExecutionPolicy -Scope {0} -ExecutionPolicy Undefined" -f $portee) 'Yellow'
    }
} else {
    Controle 'Politique d''execution' 'OK' (Get-ExecutionPolicy).ToString()
}

$modeFichier = [bool] $DepuisFichier
$domaine = $null

if ($modeFichier) {
    Controle 'Mode' 'INFO' "liste fournie ($DepuisFichier)"
} else {
    $adDisponible = [bool] (Get-Module -ListAvailable -Name ActiveDirectory)
    if ($adDisponible) {
        Import-Module ActiveDirectory
        Controle 'Module ActiveDirectory' 'OK' 'present'
    } else {
        # Sur un Windows client, ce module n'est jamais present d'origine :
        # c'est donc le cas normal au premier lancement, et le technicien doit
        # trouver la commande ici, pas dans le tutoriel.
        Controle 'Module ActiveDirectory' 'ECHEC' 'absent : voir la commande ci-dessous'
        Ecrire ''
        Ecrire '  Pour l''installer, dans un PowerShell administrateur :' 'Yellow'
        Ecrire '      Add-WindowsCapability -Online -Name Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0' 'Yellow'
        Ecrire '      Add-WindowsCapability -Online -Name Rsat.GroupPolicy.Management.Tools~~~~0.0.1.0' 'Yellow'
        # Duree possible sur une liaison lente : trois quarts d'heure pour les
        # deux capacites lancees ensemble, sans redemarrage demande.
        # Le dire, sinon le technicien croit que c'est plante et interrompt.
        Ecrire '  Windows va chercher ces outils en ligne : comptez trois quarts d''heure' 'Yellow'
        Ecrire '  sur une liaison lente,' 'Yellow'
        Ecrire '  sans aucun affichage pendant ce temps. Ne l''interrompez pas.' 'Yellow'
        # Piege : les deux capacites n'aboutissent pas ensemble. Voir
        # ActiveDirectory repondre ne veut pas dire que l'autre a echoue.
        Ecrire '  Les deux n''arrivent pas en meme temps : ActiveDirectory apparait bien avant' 'Yellow'
        Ecrire '  GroupPolicy. Attendez les deux avant de relancer ce script.' 'Yellow'
        Ecrire '  Sans acces, relancez ce script avec -DepuisFichier (voir l''en-tete).' 'Yellow'
    }
    if (Get-Module -ListAvailable -Name GroupPolicy) {
        Controle 'Module GroupPolicy' 'OK' 'present'
    } else {
        # Pas un manque : la strategie de groupe se cree sur le controleur de
        # domaine, volontairement a la main. Le module ne sert ici qu'a lister
        # les unites qui bloquent l'heritage. Ce controle n'est pas decoratif :
        # les comptes de ces unites ne seraient jamais mesures.
        Controle 'Module GroupPolicy' 'ATTENTION' 'absent : il faut l''installer, il sert a detecter le bouclage, donc a savoir ou lier la GPO'
        if ($adDisponible) {
            # Si le module d'annuaire manquait aussi, les deux commandes ont
            # deja ete affichees plus haut : inutile de les repeter.
            Ecrire ''
            Ecrire '  Ce controle liste les unites dont les comptes ne recevraient pas la GPO,' 'Yellow'
            Ecrire '  et dont les postes paraitraient donc inutilises. Pour l''obtenir :' 'Yellow'
            Ecrire '      Add-WindowsCapability -Online -Name Rsat.GroupPolicy.Management.Tools~~~~0.0.1.0' 'Yellow'
        }
    }
    # Sans le module, interroger l'annuaire ne peut qu'echouer : on ne repete
    # pas trois fois la meme panne, le premier controle suffit.
    if ($adDisponible) {
        try {
            $domaine = Get-ADDomain
            Controle 'Domaine' 'OK' ("{0} ({1})" -f $domaine.DNSRoot, $domaine.DistinguishedName)
        } catch {
            Controle 'Domaine' 'ECHEC' "annuaire injoignable : $($_.Exception.Message)"
        }
    }
    if ($domaine) {
        $netlogon = "\\{0}\NETLOGON" -f $domaine.DNSRoot
        if (Test-Path $netlogon) {
            Controle 'Partage NETLOGON' 'OK' $netlogon
        } else {
            Controle 'Partage NETLOGON' 'ECHEC' "$netlogon inaccessible depuis cette machine"
        }
    }
}

# ------------------------------------------------------------------ 2. postes

Titre 'Postes et unites d''organisation'

$dns = @()
if ($modeFichier) {
    if (-not (Test-Path $DepuisFichier)) { throw "Fichier introuvable : $DepuisFichier" }
    # -Encoding UTF8 n'est pas un luxe : PowerShell 5.1 lit en ANSI par defaut,
    # et les noms d'unites accentues ressortiraient abimes.
    $dns = Get-Content $DepuisFichier -Encoding UTF8 | Where-Object { $_.Trim() }
} elseif ($domaine) {
    $params = @{ Filter = 'Enabled -eq $true' }
    if ($BaseDN) { $params['SearchBase'] = $BaseDN; $params['SearchScope'] = 'Subtree' }
    $dns = (Get-ADComputer @params).DistinguishedName
}

if (-not $dns) {
    if ($modeFichier -or $domaine) {
        Controle 'Comptes ordinateurs' 'ECHEC' 'aucun poste actif trouve'
    } else {
        Controle 'Comptes ordinateurs' 'INFO' 'non verifie : annuaire hors de portee depuis cette machine'
    }
} else {
    Controle 'Comptes ordinateurs actifs' 'INFO' ("{0}" -f $dns.Count)

    $postes = foreach ($dn in $dns) {
        [pscustomobject]@{ Dn = $dn; Nom = (Get-NomCommun $dn); Ou = (Get-OuParente $dn) }
    }

    $horsOu = @($postes | Where-Object { -not $_.Ou })
    if ($horsOu.Count -eq 0) {
        Controle 'Postes ranges dans une unite' 'OK' 'tous'
    } else {
        $part = [math]::Round(100.0 * $horsOu.Count / $postes.Count, 1)
        $etat = if ($part -ge 10) { 'ECHEC' } else { 'ATTENTION' }
        Controle 'Postes hors unite' $etat ("{0} postes ({1} %) : ils ne seront pas mesures" -f $horsOu.Count, $part)
    }

    $groupes = $postes | Where-Object Ou | Group-Object Ou | Sort-Object Name

    # Ou est rangee la machine qui execute ce controle, normalement le futur
    # serveur Chronos ? Seule dans son unite, elle est exclue ; rangee dans
    # une salle, elle se mesurerait comme un poste : on le dit.
    $cetteMachine = $postes | Where-Object { $_.Nom -eq $env:COMPUTERNAME } | Select-Object -First 1
    $uniteDeCetteMachine = if ($cetteMachine) { $cetteMachine.Ou } else { $null }
    if ($uniteDeCetteMachine) {
        $voisins = @($postes | Where-Object { $_.Ou -eq $uniteDeCetteMachine }).Count - 1
        if ($voisins -gt 0 -and (Get-Normalise $uniteDeCetteMachine) -notmatch $MotifToujours) {
            Controle 'Unite de cette machine' 'ATTENTION' ("'{0}' contient aussi {1} poste(s) : ranger le serveur Chronos dans une unite exclue (serveurs), sinon il se mesure comme un poste" -f $uniteDeCetteMachine, $voisins)
        } else {
            Controle 'Unite de cette machine' 'OK' ("'{0}', exclue de la mesure" -f $uniteDeCetteMachine)
        }
    }
    Controle 'Unites contenant des postes' 'INFO' ("{0}" -f $groupes.Count)

    # Le rangement par salle est le prerequis central : sans lui, Chronos ne
    # sait pas ou se trouve un poste. Une seule unite pour tout le parc est le
    # signe le plus net que le domaine n'est pas range par salle. Un petit
    # etablissement de trois salles peut en revanche avoir une unite qui pese
    # 40 % du parc sans que rien ne soit mal range : d'ou les deux seuils.
    $plusGrosse = ($groupes | Sort-Object Count -Descending | Select-Object -First 1)
    $partPlusGrosse = [math]::Round(100.0 * $plusGrosse.Count / $postes.Count, 1)
    if ($groupes.Count -lt 2 -or $partPlusGrosse -ge $SeuilEchec) {
        Controle 'Rangement par salle' 'ECHEC' ("l'unite '{0}' contient {1} % des postes : ranger le domaine par salle d'abord" -f $plusGrosse.Name, $partPlusGrosse)
    } elseif ($groupes.Count -eq 2 -or $partPlusGrosse -ge $SeuilAvertissement) {
        Controle 'Rangement par salle' 'ATTENTION' ("{0} unites, la plus grosse en contient {1} % : verifier que c'est bien une salle" -f $groupes.Count, $partPlusGrosse)
    } else {
        Controle 'Rangement par salle' 'OK' ("{0} unites, la plus grosse en contient {1} %" -f $groupes.Count, $partPlusGrosse)
    }

    # Une unite au nom evocateur qui contient beaucoup de postes n'est pas
    # exclue en silence : "Reserve" ou "Stock" sont parfois de vraies salles,
    # et une exclusion a tort prive la mesure de tout un groupe sans bruit.
    $toujoursNormalisees = @($ExclusionsToujours | ForEach-Object { Get-Normalise $_ })
    $siPetitesNormalisees = @($ExclusionsSiPetites | ForEach-Object { Get-Normalise $_ })
    $aExclure = @()
    $aTrancher = @()
    $retenus = @()
    foreach ($g in $groupes) {
        $nom = Get-Normalise $g.Name
        if ($toujoursNormalisees -contains $nom -or $nom -match $MotifToujours) {
            $aExclure += $g
        } elseif ($uniteDeCetteMachine -and $g.Name -eq $uniteDeCetteMachine -and $g.Count -eq 1) {
            # L'unite de la machine qui execute ce controle, s'il n'y a qu'elle :
            # c'est normalement le serveur Chronos, qui ne se mesure pas.
            $aExclure += $g
        } elseif ($siPetitesNormalisees -contains $nom) {
            if ($g.Count -ge $TaillePourDouter) { $aTrancher += $g } else { $aExclure += $g }
        } else {
            $retenus += $g
        }
    }
    $retenus += $aTrancher      # dans le doute, on mesure : le technicien tranchera
    $retenus = @($retenus | Sort-Object Name)
    $postesRetenus = ($retenus | Measure-Object Count -Sum).Sum

    if ($aExclure.Count) {
        $detail = ($aExclure | ForEach-Object { "{0} ({1})" -f $_.Name, $_.Count }) -join ', '
        $perdus = ($aExclure | Measure-Object Count -Sum).Sum
        Controle 'Unites a exclure (proposition)' 'ATTENTION' ("{0} postes ecartes : {1}" -f $perdus, $detail)
    } else {
        Controle 'Unites a exclure (proposition)' 'INFO' 'aucune reconnue : verifier la liste ci-dessous'
    }
    foreach ($g in $aTrancher) {
        Controle 'Nom evocateur, mais peuplee' 'ATTENTION' ("'{0}' contient {1} postes : gardee dans la mesure, a trancher" -f $g.Name, $g.Count)
    }
    Controle 'Salles retenues' 'INFO' ("{0} salles, {1} postes" -f $retenus.Count, $postesRetenus)

    # Noms distinctifs des seuls postes de salles : c'est sur eux qu'on
    # cherchera l'unite qui porte les postes. Calculee sur TOUS les comptes
    # ordinateurs, elle remonterait jusqu'a la racine du domaine, puisque les
    # controleurs de domaine et les serveurs vivent hors de cet arbre.
    $nomsRetenus = @($retenus | ForEach-Object { $_.Name })
    $dnSalles = @($postes | Where-Object { $nomsRetenus -contains $_.Ou } | ForEach-Object { $_.Dn })

    $petites = @($retenus | Where-Object { $_.Count -le $SeuilPetiteUnite })
    if ($petites.Count) {
        # Dire quoi en faire, sinon le chiffre ne sert a rien : ces unites
        # sont souvent nombreuses.
        Controle 'Unites d''un seul poste' 'INFO' ("{0} : mesurees comme des salles a part entiere" -f $petites.Count)
        Ecrire '    Rien a faire si ce sont de vrais postes de travail, bureaux ou postes de'
        Ecrire '    professeur : ils comptent. Regroupez-les dans l''annuaire si vous preferez'
        Ecrire '    les voir ensemble dans le rapport plutot qu''une ligne chacun.'
    }

    # Locaux techniques : un onduleur ou un poste d'affichage n'est pas une
    # salle, mais son unite porte rarement un nom de la liste d'exclusion.
    # On ne tranche pas a sa place, on le signale : un local de climatisation
    # serait sinon mesure comme une salle.
    $motsTechniques = 'local', 'technique', 'clim', 'chaufferie', 'onduleur', 'ascenseur',
                      'affichage', 'borne', 'tgbt', 'alarme', 'video', 'sono'
    $techniques = @($retenus | Where-Object {
        $nom = Get-Normalise $_.Name
        $_.Count -lt $TaillePourDouter -and ($motsTechniques | Where-Object { $nom -like "*$_*" })
    })
    if ($techniques.Count) {
        $detail = ($techniques | ForEach-Object { "{0} ({1})" -f $_.Name, $_.Count }) -join ', '
        Controle 'Locaux techniques possibles' 'ATTENTION' ("a trancher : {0}" -f $detail)
    }

    $code = Get-CodeSite ($postes | ForEach-Object { $_.Nom })
    if (-not $code) {
        Controle 'Code du site dans les noms' 'ATTENTION' 'non detecte : le code sera demande a l''installation'
    } else {
        $part = [math]::Round(100.0 * $code.Nombre / $postes.Count, 1)
        $etat = if ($part -ge 80) { 'OK' } else { 'ATTENTION' }
        $detail = "{0} sur {1} % des postes" -f $code.Code, $part
        if ($code.Autres -gt 0) { $detail += ", {0} autres codes presents" -f $code.Autres }
        Controle 'Code du site dans les noms' $etat $detail
    }

    Titre 'Detail des unites'
    Ecrire ("  {0,-38} {1,7}  {2}" -f 'Unite', 'postes', 'retenue')
    Ecrire ("  {0,-38} {1,7}  {2}" -f ('-' * 38), '-------', '-------')
    $nomsExclus = @($aExclure | ForEach-Object { $_.Name })
    $nomsATrancher = @($aTrancher | ForEach-Object { $_.Name })
    foreach ($g in $groupes) {
        if ($nomsExclus -contains $g.Name) {
            Ecrire ("  {0,-38} {1,7}  {2}" -f $g.Name, $g.Count, 'exclue') 'DarkGray'
        } elseif ($nomsATrancher -contains $g.Name) {
            Ecrire ("  {0,-38} {1,7}  {2}" -f $g.Name, $g.Count, 'oui, a trancher') 'Yellow'
        } else {
            Ecrire ("  {0,-38} {1,7}  {2}" -f $g.Name, $g.Count, 'oui')
        }
    }

    Titre 'Reglages a reporter dans l''installation'
    if ($BaseDN) {
        Ecrire ("  -BaseDN     '{0}'" -f $BaseDN)
    } elseif ($domaine) {
        Ecrire ("  -BaseDN     '{0}'" -f $domaine.DistinguishedName)
    }
    Ecrire ("  -SalleRegex '{0}'" -f (Get-RegexExclusion ($aExclure | ForEach-Object { $_.Name })))
    Ecrire ''
    Ecrire '  Verifiez la liste des unites exclues avant de vous en servir :'
    Ecrire '  une unite oubliee fausse la mesure, une unite exclue a tort la prive de postes.'
}

# ----------------------------------------------------------------- 3. reseau

Titre 'Reseau'

if ($IpCollecteur) {
    try {
        $t = Test-NetConnection -ComputerName $IpCollecteur -Port $Port -WarningAction SilentlyContinue
        if ($t.TcpTestSucceeded) {
            Controle 'Collecteur joignable depuis ici' 'OK' ("{0}:{1}" -f $IpCollecteur, $Port)
        } else {
            Controle 'Collecteur joignable depuis ici' 'ATTENTION' ("{0}:{1} ne repond pas (normal s'il n'est pas encore installe)" -f $IpCollecteur, $Port)
        }
    } catch {
        Controle 'Collecteur joignable depuis ici' 'ATTENTION' $_.Exception.Message
    }
}
# Une machine a deux cartes, l'une vers les postes, l'autre vers le reseau
# d'administration. Regarder PAR OU on sort ne suffit pas : si les deux cartes
# portent une passerelle avec la meme metrique, le choix se joue sur l'index de
# carte, c'est-a-dire sur rien. Il tombe juste aujourd'hui et faux apres un
# redemarrage, l'ajout d'une carte ou une reinstallation de pilotes.
try {
    $routes = @(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction Stop)
    if ($routes.Count -le 1) {
        $ou = if ($routes.Count -eq 1) { $routes[0].InterfaceAlias } else { 'aucune' }
        Controle 'Passerelle par defaut' 'OK' ("une seule, par {0}" -f $ou)
    } else {
        $poids = $routes | ForEach-Object { $_.RouteMetric + (Get-NetIPInterface -InterfaceIndex $_.ifIndex -AddressFamily IPv4).InterfaceMetric }
        $depart = ($poids | Sort-Object -Unique).Count -gt 1
        $liste = ($routes | ForEach-Object { "{0} via {1}" -f $_.InterfaceAlias, $_.NextHop }) -join ', '
        if ($depart) {
            Controle 'Passerelles par defaut' 'ATTENTION' ("{0} passerelles, departagees par la metrique : {1}" -f $routes.Count, $liste)
        } else {
            Controle 'Passerelles par defaut' 'ATTENTION' ("{0} passerelles de metrique EGALE : la sortie se joue sur l'index de carte, pas sur un choix. {1}" -f $routes.Count, $liste)
            Ecrire ''
            Ecrire '  Fixez la metrique pour que le choix soit voulu, la carte d''administration en premier :' 'Yellow'
            Ecrire '      Set-NetIPInterface -InterfaceAlias ''<carte admin>'' -InterfaceMetric 10' 'Yellow'
            Ecrire '      Set-NetIPInterface -InterfaceAlias ''<carte postes>'' -InterfaceMetric 50' 'Yellow'
            Ecrire '  Mieux encore : pas de passerelle du tout sur la carte des postes.' 'Yellow'
        }
    }
} catch {
    Controle 'Passerelles par defaut' 'INFO' "non verifie : $($_.Exception.Message)"
}

# Sur une machine du domaine, un resolveur public sur une carte donne des
# pannes intermittentes : la requete part vers un serveur qui ne connait pas la
# zone interne, et la resolution echoue sans raison apparente.
# Le controle vaut des que la machine est dans un domaine, meme si le module
# d'annuaire manque : c'est justement la machine qui heberge le collecteur.
$dansDomaine = $false
try { $dansDomaine = (Get-CimInstance Win32_ComputerSystem).PartOfDomain } catch { }
if ($dansDomaine) {
    try {
        # Surtout pas $dns : ce nom porte deja les noms distinctifs des postes,
        # plus haut. L'ecraser ici empoisonnait la section des strategies de
        # groupe, qui recevait des serveurs DNS a la place des postes.
        $serveursDns = @(Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction Stop |
                         Where-Object { $_.ServerAddresses.Count -gt 0 })
        $cartesAvecDns = @($serveursDns | Where-Object { $_.InterfaceAlias -notlike 'Loopback*' })
        $detail = ($cartesAvecDns | ForEach-Object { "{0} : {1}" -f $_.InterfaceAlias, ($_.ServerAddresses -join ' ') }) -join ' | '
        # On regarde le CONTENU, pas le nombre de cartes : toutes peuvent porter
        # des resolveurs, pourvu que ce soient des controleurs du domaine.
        # Sinon, fausse alerte quand les deux cartes pointent deja le controleur,
        # exactement ce que conseille le message.
        $nomDomaine = (Get-CimInstance Win32_ComputerSystem).Domain
        $ipsControleurs = @()
        try {
            $ipsControleurs = @(Resolve-DnsName -Name "_ldap._tcp.dc._msdcs.$nomDomaine" -Type SRV -DnsOnly -ErrorAction Stop |
                                Where-Object { $_.Type -eq 'A' } | ForEach-Object { $_.IPAddress })
            if (-not $ipsControleurs) {
                $ipsControleurs = @(Resolve-DnsName -Name $nomDomaine -Type A -DnsOnly -ErrorAction Stop | ForEach-Object { $_.IPAddress })
            }
        } catch { }
        $etrangers = @($cartesAvecDns | ForEach-Object {
            $carte = $_
            $_.ServerAddresses | Where-Object { $ipsControleurs -notcontains $_ } |
                ForEach-Object { "{0} : {1}" -f $carte.InterfaceAlias, $_ }
        })
        if (-not $ipsControleurs) {
            Controle 'Serveurs DNS' 'INFO' ("controleurs du domaine introuvables, non verifie : {0}" -f $detail)
        } elseif ($etrangers) {
            Controle 'Serveurs DNS' 'ATTENTION' ("resolveur(s) qui ne sont pas des controleurs du domaine : {0}" -f ($etrangers -join ' | '))
            Ecrire ''
            Ecrire '  Sur une machine du domaine, toutes les cartes doivent pointer un controleur de domaine.' 'Yellow'
            Ecrire '  Un resolveur public ne connait pas la zone interne : la resolution echoue par intermittence.' 'Yellow'
            Ecrire ("  Pour corriger, carte par carte :  Set-DnsClientServerAddress -InterfaceAlias '<carte>' -ServerAddresses {0}" -f ($ipsControleurs -join ',')) 'Yellow'
        } else {
            Controle 'Serveurs DNS' 'OK' $detail
        }
    } catch {
        Controle 'Serveurs DNS' 'INFO' "non verifie : $($_.Exception.Message)"
    }
}

Ecrire ''
Ecrire '  Le montage qui fonctionne sur les sites installes :'
Ecrire '    - carte des postes : adresse FIXE, reservee dans le DHCP, SANS passerelle ; c''est cette'
Ecrire '      adresse que la GPO fera appeler aux postes, et que demande la fiche du site ;'
Ecrire '    - carte d''administration, s''il y en a une : la seule passerelle ;'
Ecrire '    - DNS : un controleur du domaine, sur toutes les cartes.'
Ecrire ''
Ecrire '  Le seul test qui compte se fait DEPUIS UN POSTE DE SALLE, pas depuis ce serveur :'
Ecrire "      Test-NetConnection <adresse du collecteur> -Port $Port"
Ecrire '  Un ping qui repond ne prouve rien.'

# ---------------------------------------------------- 4. heritage des GPO

function Get-OuCommune {
    # Unite la plus profonde qui contient tous les postes : c'est l'arbre des
    # ORDINATEURS, celui qui compte quand le bouclage est actif.
    param([string[]] $Dns)
    $decoupes = @($Dns | ForEach-Object { ,($_ -split '(?<!\\),') })
    if (-not $decoupes.Count) { return $null }
    $profondeur = ($decoupes | ForEach-Object { $_.Count } | Measure-Object -Minimum).Minimum
    $commun = @()
    for ($i = 1; $i -lt $profondeur; $i++) {
        $candidat = $decoupes[0][$decoupes[0].Count - $i]
        foreach ($d in $decoupes) { if ($d[$d.Count - $i] -ne $candidat) { return ($commun -join ',') } }
        $commun = , $candidat + $commun
    }
    return ($commun -join ',')
}

function Get-ModeBouclage {
    # Lit le mode de bouclage applique a une unite d'ordinateurs.
    # 0 = non configure, 1 = Fusionner, 2 = Remplacer.
    #
    # Correspondance MESUREE, pas deduite d'une
    # documentation : deux GPO portant chacune un mode, confrontees au libelle
    # de leur rapport. Celle affichee "Fusionner" porte 1, celle affichee
    # "Remplacer" porte 2. Le libelle sert a comprendre, la valeur a decider.
    #
    # On lit la VALEUR DE REGISTRE portee par la GPO, jamais le libelle du
    # rapport : ces rapports sortent dans la langue du controleur de domaine,
    # et chercher un mot anglais dans un rapport francais donne une reponse
    # fausse avec l'assurance d'une reponse juste.
    param([string] $Dn)
    $resultat = [pscustomobject]@{ Mode = 0; Gpo = $null; Porteurs = @() }
    if (-not $Dn) { return $resultat }

    # On remonte l'arbre depuis l'unite des postes jusqu'a la racine, en ne
    # regardant que les liens DIRECTS de chaque niveau.
    #
    # Surtout pas InheritedGpoLinks trie par Order : ce numero classe les liens
    # D'UN conteneur, pas la precedence globale. Deux conteneurs ont chacun
    # leur lien numero 1, et les melanger revient a comparer deux echelles
    # differentes : ce tri peut repondre "Fusionner" la ou la reponse est
    # "Remplacer".
    $niveaux = @()
    $courant = $Dn
    while ($courant) {
        $niveaux += $courant
        if ($courant -notmatch '^OU=') { break }        # racine du domaine
        $courant = ($courant -split '(?<!\\),', 2)[1]
    }

    $porteurs = @()
    $herite = $true
    for ($i = 0; $i -lt $niveaux.Count; $i++) {
        try { $h = Get-GPInheritance -Target $niveaux[$i] -ErrorAction Stop } catch { continue }
        foreach ($lien in $h.GpoLinks) {
            if (-not $lien.Enabled) { continue }
            # Au-dessus d'un blocage d'heritage, seuls les liens forces portent.
            if ($i -gt 0 -and -not $herite -and -not $lien.Enforced) { continue }
            try {
                $valeur = Get-GPRegistryValue -Guid $lien.GpoId `
                    -Key 'HKLM\Software\Policies\Microsoft\Windows\System' `
                    -ValueName 'UserPolicyMode' -ErrorAction Stop
            } catch { continue }
            if ($null -eq $valeur -or $null -eq $valeur.Value) { continue }
            $porteurs += [pscustomobject]@{
                Niveau = $i; Force = [bool] $lien.Enforced; Ordre = [int] $lien.Order
                Mode = [int] $valeur.Value; Nom = $lien.DisplayName
            }
        }
        if ($h.GpoInheritanceBlocked) { $herite = $false }
    }

    if (-not $porteurs.Count) { return $resultat }
    $forces = @($porteurs | Where-Object Force)
    if ($forces.Count) {
        # Un lien applique de force l'emporte, et le plus haut gagne quand
        # plusieurs forcent.
        $gagnant = $forces | Sort-Object @{ Expression = 'Niveau'; Descending = $true }, Ordre | Select-Object -First 1
    } else {
        # Sinon le lien le plus proche des postes l'emporte, et a niveau egal,
        # le premier dans l'ordre des liens de ce conteneur.
        $gagnant = $porteurs | Sort-Object Niveau, Ordre | Select-Object -First 1
    }
    $resultat.Mode = $gagnant.Mode
    $resultat.Gpo = $gagnant.Nom
    $resultat.Porteurs = $porteurs
    return $resultat
}

if (-not $modeFichier -and $domaine -and (Get-Module -ListAvailable -Name GroupPolicy) -and $dnSalles) {
    Titre 'Strategies de groupe : ou lier la GPO'
    try {
        Import-Module GroupPolicy
        $ouPostes = if ($BaseDN) { $BaseDN } else { Get-OuCommune $dnSalles }
        $bouclage = if ($ouPostes) { Get-ModeBouclage $ouPostes } else { [pscustomobject]@{ Mode = 0; Gpo = $null; Porteurs = @() } }

        if ($ouPostes) { Controle 'Unite des postes' 'INFO' $ouPostes }
        # Si les salles ne partagent que la racine, lier la GPO "a l'unite des
        # postes" voudrait dire la lier au domaine entier, controleurs et
        # serveurs compris. Une unite de serveurs retenue par erreur suffit a
        # tirer l'unite commune jusqu'a la racine.
        $racineDuDomaine = $ouPostes -and $ouPostes -notmatch '^OU='
        if ($racineDuDomaine) {
            Controle 'Unite commune aux salles' 'ATTENTION' 'c''est la racine du domaine : ne pas y lier la GPO. Verifier les unites retenues, puis lier salle par salle, ou a l''unite qui regroupe les salles'
        }

        # Le bouclage change l'arbre a examiner, et il est frequent en
        # etablissement scolaire, sur les postes a usage partage.
        switch ($bouclage.Mode) {
            2 { Controle 'Bouclage (loopback)' 'INFO' ("mode Remplacer, par la GPO '{0}'" -f $bouclage.Gpo) }
            1 { Controle 'Bouclage (loopback)' 'INFO' ("mode Fusionner, par la GPO '{0}'" -f $bouclage.Gpo) }
            default { Controle 'Bouclage (loopback)' 'INFO' 'non configure' }
        }
        # Plusieurs GPO peuvent porter un mode, avec des modes differents :
        # montrer lesquelles, pour que le technicien puisse verifier le choix.
        if ($bouclage.Porteurs.Count -gt 1) {
            $modes = @{ 1 = 'Fusionner'; 2 = 'Remplacer' }
            foreach ($p in ($bouclage.Porteurs | Sort-Object Niveau, Ordre)) {
                $portee = if ($p.Niveau -eq 0) { 'sur l''unite des postes' } else { "{0} niveau(x) au-dessus" -f $p.Niveau }
                $force = if ($p.Force) { ', applique de force' } else { '' }
                Ecrire ("    {0,-34} {1}, {2}{3}" -f $p.Nom, $modes[$p.Mode], $portee, $force)
            }
        }

        # Quel arbre porte le risque : sous Remplacer, les GPO liees aux
        # unites d'UTILISATEURS sont entierement ignorees a l'ouverture de
        # session. Verifier leur heritage n'apprendrait rien.
        $racines = @()
        if ($bouclage.Mode -eq 2) {
            $racines += [pscustomobject]@{ Nom = 'ordinateurs'; Dn = $ouPostes }
        } elseif ($bouclage.Mode -eq 1) {
            $racines += [pscustomobject]@{ Nom = 'ordinateurs'; Dn = $ouPostes }
            $racines += [pscustomobject]@{ Nom = 'utilisateurs'; Dn = $domaine.DistinguishedName }
        } else {
            $racines += [pscustomobject]@{ Nom = 'utilisateurs'; Dn = $domaine.DistinguishedName }
        }

        foreach ($racine in $racines) {
            $bloquees = @()
            foreach ($ou in (Get-ADOrganizationalUnit -SearchBase $racine.Dn -SearchScope Subtree -Filter * -ErrorAction Stop)) {
                try {
                    if ((Get-GPInheritance -Target $ou.DistinguishedName).GpoInheritanceBlocked) { $bloquees += $ou.Name }
                } catch { }
            }
            $intitule = "Heritage bloque, cote $($racine.Nom)"
            if ($bloquees.Count) {
                Controle $intitule 'ATTENTION' ("{0} unites : {1}" -f $bloquees.Count, (($bloquees | Select-Object -First 8) -join ', '))
                Ecrire ''
                if ($racine.Nom -eq 'ordinateurs') {
                    Ecrire '  Les postes de ces unites ne recevront pas la GPO : la tache ne sera jamais' 'Yellow'
                    Ecrire '  creee chez eux, et ces salles paraitront vides. Liez la GPO directement a' 'Yellow'
                    Ecrire '  ces unites, ou retirez le blocage.' 'Yellow'
                } else {
                    Ecrire '  Les comptes de ces unites ne recevront pas la GPO : leur usage sera invisible,' 'Yellow'
                    Ecrire '  et une salle qu''ils occupent paraitra vide. Regardez qui sont ces comptes' 'Yellow'
                    Ecrire '  avant de decider : liez la GPO a ces unites, ou assumez un chiffre' 'Yellow'
                    Ecrire '  sous-estime et ecrivez-le a cote du rapport.' 'Yellow'
                }
            } else {
                Controle $intitule 'OK' 'aucune'
            }
        }

        # Une GPO qui interdit PowerShell laisse les salles a 0 % sans le
        # moindre signal : le chercher avant d'installer.
        # Son propre bloc : un echec ici ne doit pas faire perdre le conseil de liaison.
        try {
            . (Join-Path $PSScriptRoot 'restrictions-gpo.ps1')
            $restrictions = @(Get-GposQuiBloquent)
            if ($restrictions.Count) {
                Controle 'Programmes interdits' 'ATTENTION' ("{0} GPO empechent la mesure" -f $restrictions.Count)
                foreach ($r in $restrictions) {
                    Ecrire ("    '{0}' interdit {1}" -f $r.Gpo, ($r.Programmes -join ', ')) 'Yellow'
                    foreach ($lien in $r.Liens) { Ecrire "        liee a $lien" 'Yellow' }
                }
                Ecrire '  Les postes ou comptes concernes ne seront jamais mesures : leur salle paraitra' 'Yellow'
                Ecrire '  vide. Retirez le programme de la liste de la GPO, ou la liaison.' 'Yellow'
            } else {
                Controle 'Programmes interdits' 'OK' 'ni powershell.exe ni wscript.exe (AppLocker et restrictions logicielles non verifies)'
            }
        } catch {
            Controle 'Programmes interdits' 'INFO' "non verifie : $($_.Exception.Message)"
        }

        # Le dire explicitement : c'est la question que le technicien se pose,
        # et une GPO liee du mauvais cote echoue en silence, comme le piege du
        # CLSID decrit au chapitre 10.3 du tutoriel.
        Ecrire ''
        if ($racineDuDomaine) {
            Ecrire '  OU LIER LA GPO : PAS a la racine du domaine, qui porte aussi les controleurs et les serveurs.' 'Yellow'
            Ecrire '  Liez-la aux unites des salles, ou a l''unite qui les regroupe.' 'Yellow'
        }
        if ($bouclage.Mode -eq 2) {
            Ecrire '  OU LIER LA GPO : a l''unite des ORDINATEURS des salles.' 'Cyan'
            Ecrire '  Le bouclage est en mode Remplacer : une GPO liee a une unite d''utilisateurs' 'Cyan'
            Ecrire '  serait purement ignoree, sans le moindre message d''erreur.' 'Cyan'
        } elseif ($bouclage.Mode -eq 1) {
            Ecrire '  OU LIER LA GPO : les deux cotes fonctionnent, le bouclage est en mode Fusionner.' 'Cyan'
            Ecrire '  Cote ordinateurs, la mesure couvre tout utilisateur de ces postes.' 'Cyan'
        } else {
            Ecrire '  OU LIER LA GPO : a l''unite des UTILISATEURS, eleves et professeurs.' 'Cyan'
            Ecrire '  Sans bouclage, une GPO liee aux ordinateurs n''appliquerait pas ses parametres' 'Cyan'
            Ecrire '  utilisateur. L''autre voie est d''activer le bouclage en mode Fusionner.' 'Cyan'
        }
    } catch {
        Controle 'Strategies de groupe' 'INFO' "non verifie : $($_.Exception.Message)"
    }
}

# ----------------------------------------------------------------- 5. verdict

Titre 'Verdict'

$echecs = @($controles | Where-Object Etat -eq 'ECHEC')
$avertissements = @($controles | Where-Object Etat -eq 'ATTENTION')

if ($echecs.Count) {
    Ecrire ("  {0} point(s) bloquant(s) : l'installation ne peut pas commencer." -f $echecs.Count) 'Red'
    foreach ($e in $echecs) { Ecrire ("    - {0} : {1}" -f $e.Nom, $e.Detail) 'Red' }
} elseif ($avertissements.Count) {
    # Un feu vert net suivi d'une liste de points a verifier ne sera jamais lu
    # jusqu'au bout : on lit la premiere ligne et on passe a la suite. Or l'un
    # de ces points peut fausser la mesure.
    Ecrire ("  Rien ne bloque l'installation, MAIS {0} point(s) sont a regler avant" -f $avertissements.Count) 'Yellow'
    Ecrire '  de se fier aux chiffres mesures. Lisez-les avant de continuer.' 'Yellow'
} else {
    Ecrire '  Aucun point bloquant : l''installation peut commencer.' 'Green'
}
if ($avertissements.Count) {
    Ecrire ("  {0} point(s) a verifier :" -f $avertissements.Count) 'Yellow'
    foreach ($a in $avertissements) { Ecrire ("    - {0} : {1}" -f $a.Nom, $a.Detail) 'Yellow' }
}

# ------------------------------------------------------------- compte rendu

# Ni dans le dossier temporaire, ou il se perd, ni a cote du script, qui est
# dans le depot : ce fichier porte le domaine, toutes les unites et les
# adresses des cartes, et un "git add -A" l'emporterait. Les documents de la
# personne connectee : facile a retrouver, hors de toute arborescence suivie.
if (-not $Sortie) {
    $dossier = [Environment]::GetFolderPath('MyDocuments')
    if (-not $dossier) { $dossier = $env:USERPROFILE }
    $Sortie = Join-Path $dossier ("chronos-prerequis-{0}.txt" -f (Get-Date -Format 'yyyy-MM-dd-HHmm'))
}
try {
    $lignes | Set-Content -Path $Sortie -Encoding UTF8
    Write-Host ''
    Write-Host '  Ce compte rendu contient les vraies valeurs du site : a transmettre en prive, jamais a publier.' -ForegroundColor Gray
    Write-Host ("  Compte rendu : {0}" -f $Sortie) -ForegroundColor Cyan
} catch {
    Write-Warning "Compte rendu non ecrit : $($_.Exception.Message)"
}

exit $(if ($echecs.Count) { 1 } else { 0 })
