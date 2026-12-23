#Requires -Version 5.1
<#
    Installe le collecteur sous Windows et ses taches planifiees.

        .\outils\installer-collecteur.ps1
        .\outils\installer-collecteur.ps1 -Desinstaller

    A lancer dans un PowerShell ADMINISTRATEUR, sur la machine du collecteur.
    Rejouable : relance, il remet tout en etat sans rien dupliquer.

    Ce qu'il fait :
      1. installe Python portable s'il manque, signature verifiee, puis le
         code du collecteur depuis la copie du site ;
      2. protege le dossier de donnees : lecture reservee au compte systeme
         et aux administrateurs, puisque la configuration porte le vrai
         jeton ; pose cette configuration depuis la copie si elle manque ;
      3. cree la tache planifiee qui lance le collecteur au demarrage de la
         machine, sous le compte systeme, sans ouverture de session, et qui
         le relance s'il s'arrete ;
      4. ouvre le port du collecteur dans le pare-feu, pour les seuls
         reseaux directement raccordes a la machine ;
      5. cree le compte local du rapport, puis les taches du rapport mensuel
         (sous ce compte), de la veille, de la sauvegarde, du depot sur le
         partage et du calendrier ;
      6. demarre le collecteur et attend qu'il reponde.

    -Desinstaller retire les six taches, la regle de pare-feu et le compte du
    rapport, mais laisse le dossier de donnees : la base de mesures ne se refait
    pas.

    Pieges connus :
      - le Python portable tourne en mode isole ; le collecteur s'en protege
        lui-meme ;
      - une tache planifiee ne garde rien de ce que le programme ecrit : le
        collecteur ecrit donc son propre journal, collecteur.log, dans le
        dossier de donnees ;
      - les noms de comptes et de groupes sont traduits selon la langue de
        Windows : on n'utilise que leurs SID, qui ne changent jamais.
#>

[CmdletBinding()]
param(
    [string] $DossierApp = 'C:\Chronos\app',
    [string] $Python = 'C:\Chronos\python\python.exe',

    # Code a installer : le dossier serveur de la COPIE DU SITE (etape 3), dont
    # ce script fait partie. Depuis le projet lui-meme, les valeurs sont
    # fictives et l'installation est refusee.
    [string] $Source,

    # Python portable : archive officielle "embeddable" 64 bits. Cherchee a
    # cote de la copie, sinon telechargee depuis python.org apres accord.
    # Version : celle de python-reference.json.
    [string] $ArchivePython,
    [string] $UrlPython,
    [string] $DossierDonnees = (Join-Path $env:ProgramData 'Chronos'),
    [string] $NomTache = 'Chronos - collecteur',
    [string] $TacheRapport = 'Chronos - rapport mensuel',
    [string] $TacheVeille = 'Chronos - veille',
    [string] $TacheDepot = 'Chronos - depot des rapports',
    [string] $TacheCalendrier = 'Chronos - calendrier',
    [string] $TacheSauvegarde = 'Chronos - sauvegarde',

    # Compte local qui produit le rapport : Edge refuse le compte systeme.
    [string] $CompteRapport = 'chronos-rapport',
    [int] $AttenteSecondes = 60,

    # Reseaux autorises a joindre le collecteur. LocalSubnet couvre les
    # reseaux directement raccordes a la machine : cela suffit quand tous les
    # postes sont dans le meme sous-reseau que le collecteur. Si les postes
    # sont repartis sur plusieurs sous-reseaux, donnez-les ici, par exemple
    # '10.10.0.0/24','10.20.0.0/24' : sinon une partie du parc serait muette.
    [string[]] $ReseauxPostes = @('LocalSubnet'),

    [switch] $Desinstaller
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'python-integrite.ps1')

# Si l'installation echoue apres avoir arrete le collecteur, on le relance
# avant de sortir : sinon la collecte reste a l'arret jusqu'au filet des cinq
# minutes, ou pour de bon si sa tache est abimee.
$collecteurArrete = $false
trap {
    if ($collecteurArrete) {
        Start-ScheduledTask -TaskName $NomTache -ErrorAction SilentlyContinue
        Write-Host '   NOTE   installation interrompue : le collecteur a ete relance tel qu''il etait.' -ForegroundColor Yellow
    }
    try { Stop-Transcript | Out-Null } catch { }
    break
}
# Version : fichier VERSION a la racine du paquet (numero, puis commit).
# Deux paquets peuvent porter le meme numero, sans qu'on sache lequel a
# tourne : la version et le commit s'affichent en tete.
$Version = 'inconnue'
$fichierVersion = Join-Path (Split-Path $PSScriptRoot) 'VERSION'
if (Test-Path $fichierVersion) { $Version = ((Get-Content $fichierVersion -TotalCount 2) -join ' ').Trim() }
if (($Version -split ' ').Count -lt 2 -and (Test-Path (Join-Path (Split-Path $PSScriptRoot) '.git'))) {
    try { $Version += ' ' + (& git -C (Split-Path $PSScriptRoot) rev-parse --short HEAD 2>$null) } catch { }
}
$NomRegle = 'Chronos-Collecteur'      # nom interne, jamais traduit
$NomRegleAdmin = 'Chronos-API-Admin'    # id. : l'API d'administration (api_admin.py), facultative
$SidSysteme = 'S-1-5-18'
$SidAdministrateurs = 'S-1-5-32-544'
# Le premier est accorde au compte du rapport, les deux suivants lui sont
# refuses : il lance une tache, et n'ouvre jamais de session.
$DroitsCompte = 'SeBatchLogonRight', 'SeDenyInteractiveLogonRight', 'SeDenyRemoteInteractiveLogonRight'

function Etape { param([string] $Texte) Write-Host ''; Write-Host "== $Texte" -ForegroundColor Cyan }
function Ok    { param([string] $Texte) Write-Host "   OK   $Texte" -ForegroundColor Green }
function Info  { param([string] $Texte) Write-Host "        $Texte" }

# Droits d'ouverture de session. SeBatchLogonRight ("en tant que tache") :
# sans lui, la tache du rapport ne demarre jamais, sans aucune erreur. Les
# refus d'ouverture interactive et a distance : ce compte n'en a jamais besoin.
# secedit ecrit un compte local tantot par son nom, tantot par son SID : on
# reconnait les deux.
function New-DossierProtege {
    # Dossier de travail d'un processus eleve : il y ecrit ce qu'il va
    # executer ou lire ensuite (parametres, archive de Python). Dans le
    # dossier temporaire de l'utilisateur, un programme SANS elevation de la
    # meme session pourrait les remplacer entre-temps, et se faire executer
    # avec l'elevation. Ici : sous %ProgramData%, ou un
    # simple utilisateur ne peut ni supprimer ni renommer ce qu'il n'a pas
    # cree, sous un nom tire au hasard, et avec des droits reserves au systeme
    # et aux administrateurs des sa creation.
    param([string] $Prefixe = 'Chronos-installation')
    $admin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()
             ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $admin) {
        # Sans elevation, rien a proteger : le dossier temporaire suffit.
        $chemin = Join-Path $env:TEMP ('{0}-{1}' -f $Prefixe, [guid]::NewGuid().ToString('N'))
        return (New-Item -ItemType Directory -Path $chemin).FullName
    }
    $chemin = Join-Path $env:ProgramData ('{0}-{1}' -f $Prefixe, [guid]::NewGuid().ToString('N'))
    $droits = New-Object Security.AccessControl.DirectorySecurity
    $droits.SetAccessRuleProtection($true, $false)
    foreach ($sid in 'S-1-5-18', 'S-1-5-32-544') {
        $droits.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule(
            (New-Object Security.Principal.SecurityIdentifier $sid), 'FullControl', 'ContainerInherit, ObjectInherit', 'None', 'Allow')))
    }
    [void][IO.Directory]::CreateDirectory($chemin, $droits)
    return $chemin
}

function Verrouiller-DossierCode {
    # Le dossier du code (C:\Chronos), verrouille AVANT d'y ecrire quoi que
    # ce soit : le code et Python y tournent sous le compte
    # systeme, et l'installeur execute avec l'elevation ce qu'il y depose.
    #  - Un dossier cree a la racine de C: herite d'un droit de modification
    #    pour tous les utilisateurs authentifies. Verrouille seulement a la
    #    fin, il laissait le temps de remplacer un script ou un fichier de
    #    Python avant son execution.
    #  - Un dossier cree d'avance par un simple utilisateur lui restait
    #    acquis : son proprietaire peut toujours en reecrire les droits. La
    #    propriete passe aux administrateurs partout dessous, et tout ce qui
    #    est dessous est remis a l'heritage, meme un sous-dossier protege.
    #  - Le parcours se fait niveau par niveau, sans jamais suivre un lien
    #    (jonction, lien symbolique) : un icacls recursif agirait sur sa
    #    cible, peut-etre un dossier du systeme. Un lien trouve arrete tout.
    param([string] $Dossier)
    $estLien = { param($e) [bool]($e.Attributes -band [IO.FileAttributes]::ReparsePoint) }
    if (Test-Path -LiteralPath $Dossier) {
        if (& $estLien (Get-Item -LiteralPath $Dossier -Force)) { throw "$Dossier est un lien : rien n'a ete touche. Supprimez-le, puis relancez." }
    } else {
        New-Item -ItemType Directory -Path $Dossier | Out-Null
    }
    & icacls $Dossier /setowner "*$SidAdministrateurs" /Q | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "icacls /setowner a echoue sur $Dossier (code $LASTEXITCODE)" }
    # /grant:r ne retire que les droits des comptes qu'il nomme. Repartir
    # d'une DACL neuve retire aussi les droits explicites d'un autre compte.
    $droits = New-Object Security.AccessControl.DirectorySecurity
    $droits.SetAccessRuleProtection($true, $false)
    foreach ($regle in @(@($SidSysteme, 'FullControl'),
                        @($SidAdministrateurs, 'FullControl'),
                        @('S-1-5-32-545', 'ReadAndExecute'))) {
        $droits.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule(
            (New-Object Security.Principal.SecurityIdentifier $regle[0]),
            $regle[1], 'ContainerInherit, ObjectInherit', 'None', 'Allow')))
    }
    [IO.Directory]::SetAccessControl($Dossier, $droits)
    $aVoir = New-Object 'System.Collections.Generic.Queue[string]'
    $aVoir.Enqueue($Dossier)
    while ($aVoir.Count) {
        $d = $aVoir.Dequeue()
        $enfants = @(Get-ChildItem -LiteralPath $d -Force -ErrorAction Stop)
        $lien = $enfants | Where-Object { & $estLien $_ } | Select-Object -First 1
        if ($lien) { throw "lien trouve dans ${Dossier} : $($lien.FullName). Verrouillage arrete, sans suivre ce lien : supprimez-le, puis relancez." }
        if (-not $enfants) { continue }
        # Propriete d'abord : elle donne le droit de reecrire les droits,
        # meme d'un sous-dossier ou les administrateurs n'avaient rien.
        & icacls (Join-Path $d '*') /setowner "*$SidAdministrateurs" /C /Q | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "icacls /setowner a echoue dans $d (code $LASTEXITCODE)" }
        & icacls (Join-Path $d '*') /reset /C /Q | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "icacls /reset a echoue dans $d (code $LASTEXITCODE)" }
        foreach ($e in $enfants) { if ($e.PSIsContainer) { $aVoir.Enqueue($e.FullName) } }
    }
}

function Get-Porteurs {
    param([string] $Droit)
    # Protege : secedit applique ce fichier avec les droits d'administrateur.
    $dossier = New-DossierProtege 'Chronos-droits'
    try {
        & secedit /export /cfg "$dossier\droits.inf" /areas USER_RIGHTS /quiet | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "secedit /export a echoue (code $LASTEXITCODE)" }
        $ligne = Select-String -Path "$dossier\droits.inf" -Pattern "^\s*$Droit\s*=" | Select-Object -First 1
        if (-not $ligne) { return @() }
        return @(($ligne.Line -split '=', 2)[1].Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    } finally {
        Remove-Item $dossier -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Set-Porteurs {
    param([string] $Droit, [string[]] $Porteurs)
    # Protege : secedit applique ce fichier avec les droits d'administrateur.
    $dossier = New-DossierProtege 'Chronos-droits'
    try {
        $inf = "[Unicode]`r`nUnicode=yes`r`n[Version]`r`nsignature=`"`$CHICAGO`$`"`r`nRevision=1`r`n" +
               "[Privilege Rights]`r`n$Droit = $($Porteurs -join ',')`r`n"
        Set-Content -Path "$dossier\droits.inf" -Value $inf -Encoding Unicode
        & secedit /configure /db "$dossier\droits.sdb" /cfg "$dossier\droits.inf" /areas USER_RIGHTS /quiet | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "secedit /configure a echoue (code $LASTEXITCODE)" }
    } finally {
        Remove-Item $dossier -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-EstLeCompte {
    param([string] $Porteur, [string] $Sid)
    return $Porteur -eq "*$Sid" -or $Porteur -eq $CompteRapport -or $Porteur -eq "$env:COMPUTERNAME\$CompteRapport"
}

Write-Host ''
Write-Host "Chronos - lancement du collecteur (version $Version)" -ForegroundColor White

$admin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()
         ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) {
    throw 'Ce script doit etre lance dans un PowerShell ADMINISTRATEUR : il cree une tache sous le compte systeme et une regle de pare-feu.'
}

# Journal d'installation : tout ce qui s'affiche, a relire pour un
# depannage. Dans le dossier de donnees, protege plus bas : il nomme la
# machine et ses chemins, jamais le jeton ni le mot de passe du compte.
$dossierJournaux = Join-Path $DossierDonnees 'journaux'
New-Item -ItemType Directory -Force -Path $dossierJournaux | Out-Null
$journalInstallation = Join-Path $dossierJournaux ('installation-' + (Get-Date -Format 'yyyy-MM-dd_HHmmss') + '.log')
Start-Transcript -Path $journalInstallation | Out-Null
Write-Host "version $Version, journal : $journalInstallation"

# ------------------------------------------------------------ desinstallation

if ($Desinstaller) {
    Etape 'Desinstallation'
    foreach ($tache in $NomTache, $TacheRapport, $TacheVeille, $TacheDepot, $TacheCalendrier, $TacheSauvegarde) {
        if (Get-ScheduledTask -TaskName $tache -ErrorAction SilentlyContinue) {
            Stop-ScheduledTask -TaskName $tache -ErrorAction SilentlyContinue
            Unregister-ScheduledTask -TaskName $tache -Confirm:$false
            Ok "tache '$tache' retiree"
        } else {
            Info "pas de tache '$tache'"
        }
    }
    $compte = Get-LocalUser -Name $CompteRapport -ErrorAction SilentlyContinue
    if ($compte) {
        $sid = $compte.SID.Value
        foreach ($droit in $DroitsCompte) {
            $porteurs = @(Get-Porteurs $droit)
            $restants = @($porteurs | Where-Object { -not (Test-EstLeCompte $_ $sid) })
            if ($restants.Count -ne $porteurs.Count) { Set-Porteurs $droit $restants }
        }
        Ok "droits d'ouverture de session de '$CompteRapport' retires"
        if (Test-Path $DossierDonnees) { & icacls $DossierDonnees /remove "*$sid" /t /c /q | Out-Null }
        Get-CimInstance Win32_UserProfile -ErrorAction SilentlyContinue |
            Where-Object { $_.SID -eq $sid } | Remove-CimInstance -ErrorAction SilentlyContinue
        Remove-LocalUser -Name $CompteRapport
        Ok "compte local '$CompteRapport' et son profil supprimes"
    } else {
        Info "pas de compte '$CompteRapport'"
    }
    foreach ($nom in $NomRegle, $NomRegleAdmin) {
        if (Get-NetFirewallRule -Name $nom -ErrorAction SilentlyContinue) {
            Remove-NetFirewallRule -Name $nom
            Ok "regle de pare-feu retiree ($nom)"
        } else {
            Info "pas de regle de pare-feu $nom"
        }
    }
    Info "Le dossier $DossierDonnees est conserve : il contient la base de mesures."
    try { Stop-Transcript | Out-Null } catch { }
    exit 0
}

# ------------------------------------------------------------ 1. python et code

. (Join-Path $PSScriptRoot 'reglages-fichiers.ps1')

function Lire-Reglages {
    # Adapter le fichier aux regles PowerShell communes.
    param([string] $Chemin)
    return Lire-FichierReglages $Chemin
}

. (Join-Path $PSScriptRoot '..\ad\cle-export.ps1')

Etape 'Code'
# $PSScriptRoot est vide dans les valeurs par defaut du bloc param sous
# PowerShell 5.1 lance par -File : le chemin se calcule ici.
if (-not $Source) { $Source = Join-Path (Split-Path $PSScriptRoot) 'serveur' }
# Refus d'installer depuis le projet : son modele de configuration porte le
# jeton fictif, et le code ses valeurs d'exemple. Seule la copie du site,
# produite a l'etape 3, porte les vraies.
$modele = Join-Path $Source 'chronos.env.exemple'
if (-not (Test-Path (Join-Path $Source 'collecteur.py')) -or -not (Test-Path $modele)) {
    throw "Code du collecteur introuvable dans $Source. Lancer ce script depuis la copie du site (etape 3)."
}
if (-not (Test-VraiJeton (Lire-Reglages $modele)['OCC_TOKEN'])) {
    throw "Ce script est lance depuis le projet, dont les valeurs sont fictives. Le relancer depuis la copie du site produite a l'etape 3 (3 - Produire la copie du site.bat)."
}

# Le dossier du code est verrouille avant d'y ecrire quoi que ce soit : voir
# Verrouiller-DossierCode. Il couvre Python s'il est range dessous.
$racineCode = Split-Path $DossierApp
$aVerrouiller = if ($Python.StartsWith($racineCode + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) { $racineCode } else { $DossierApp }
Verrouiller-DossierCode $aVerrouiller
Ok "$aVerrouiller verrouille avant toute ecriture : proprietaire les administrateurs"

$referencePython = Lire-ReferencePython (Join-Path $PSScriptRoot 'python-reference.json')
if (-not $UrlPython) { $UrlPython = $referencePython.Source }
if (Test-Path $Python) {
    Verifier-DossierPython (Split-Path $Python) $referencePython
    Verifier-SignaturePython $Python
    Ok "Python verifie : $Python (reference $($referencePython.Version))"
} else {
    $dossierPython = Split-Path $Python
    $archive = $ArchivePython
    $telechargee = $null
    if (-not $archive) {
        $archive = Get-ChildItem (Split-Path $PSScriptRoot) -Filter 'python-*-embed-amd64.zip' -File -ErrorAction SilentlyContinue |
                   Sort-Object Name -Descending | Select-Object -First 1 -ExpandProperty FullName
    }
    if (-not $archive) {
        Info 'Python portable absent. Distribution officielle a telecharger :'
        Info "  $UrlPython"
        Write-Host '        Telecharger maintenant (environ 11 Mo) ? [O/n] ' -NoNewline -ForegroundColor Yellow
        if ((Read-Host) -match '^[nN]') {
            throw "Sans Python, rien ne peut etre installe. Deposer l'archive python-...-embed-amd64.zip de python.org dans $(Split-Path $PSScriptRoot), puis relancer."
        }
        # Dossier protege : l'archive est extraite puis executee sous le
        # compte systeme.
        $archive = Join-Path (New-DossierProtege 'Chronos-python') (Split-Path $UrlPython -Leaf)
        $telechargee = $archive
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri $UrlPython -OutFile $archive -UseBasicParsing
    }
    Info "archive : $archive"
    try { Installer-PythonVerifie $archive $dossierPython $referencePython }
    finally {
        if ($telechargee) {
            $dossierTelechargement = [IO.Path]::GetFullPath((Split-Path $telechargee))
            $racinesTelechargement = @($env:TEMP, $env:ProgramData) | Where-Object { $_ } |
                ForEach-Object { [IO.Path]::GetFullPath($_).TrimEnd('\') + '\' }
            $dansRacine = @($racinesTelechargement | Where-Object {
                $dossierTelechargement.StartsWith($_, [StringComparison]::OrdinalIgnoreCase)
            }).Count -gt 0
            if ($dansRacine -and (Split-Path -Leaf $dossierTelechargement) -cmatch '\AChronos-python-[0-9a-f]{32}\z') {
                Remove-Item -LiteralPath $dossierTelechargement -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }
    Ok "Python installe dans $dossierPython, archive complete et signature verifiees"
}

# Le code est recopie a chaque passage : relancer l'installation depuis une
# copie plus recente est la facon de mettre a jour.
New-Item -ItemType Directory -Force -Path $DossierApp | Out-Null
Get-ChildItem $Source -File | Where-Object { $_.Extension -in '.py', '.json' } |
    Copy-Item -Destination $DossierApp -Force
$script = Join-Path $DossierApp 'collecteur.py'
foreach ($module in 'collecteur.py', 'api_admin.py', 'configuration.py', 'journal.py', 'rapport.py', 'calendrier.py', 'regles_calendrier.py', 'regles_comptage.py', 'resume_rapport.py', 'schema_base.py', 'envoyer_rapport.py', 'veille.py', 'demande_rapport.py', 'protocole_rapport.py') {
    if (-not (Test-Path (Join-Path $DossierApp $module))) { throw "Module manquant apres la copie : $module" }
}
Ok "code du collecteur copie depuis $Source vers $DossierApp"

# Un dossier cree a la racine de C: herite d'un droit de MODIFICATION pour
# tous les utilisateurs authentifies. Or ce code et ce Python tournent sous le
# compte systeme : n'importe quel compte du domaine ouvrant une session ici
# pourrait les remplacer et obtenir les pleins droits sur la machine. On coupe
# l'heritage : lecture pour les utilisateurs, ecriture pour les seuls
# administrateurs et le compte systeme. Reappliquer la meme protection apres
# copie pour remettre aussi les nouveaux fichiers a l'heritage attendu.
Verrouiller-DossierCode $aVerrouiller
Ok "$aVerrouiller : lecture seule pour les utilisateurs, le code y tourne sous le compte systeme"

# ------------------------------------------- 2. dossier de donnees et configuration

Etape 'Dossier de donnees et configuration'
New-Item -ItemType Directory -Force -Path $DossierDonnees | Out-Null
# Heritage coupe, puis controle total pour le compte systeme et les
# administrateurs seulement. Les SID evitent les noms traduits.
& icacls $DossierDonnees /inheritance:r /grant:r "*${SidSysteme}:(OI)(CI)F" "*${SidAdministrateurs}:(OI)(CI)F" | Out-Null
if ($LASTEXITCODE -ne 0) { throw "icacls a echoue sur $DossierDonnees (code $LASTEXITCODE)" }
Ok "$DossierDonnees reserve au compte systeme et aux administrateurs"

$config = Join-Path $DossierDonnees 'chronos.env'
$jetonCopie = (Lire-Reglages $modele)['OCC_TOKEN']
if (-not (Test-Path $config)) {
    Copy-Item $modele $config
    Ok "configuration posee depuis la copie du site : $config"
    Info 'A relire : destinataires, classement, partage (commentaires dans le fichier).'
} else {
    Ok "configuration existante conservee : $config"
    # Une fiche refaite change le jeton, et les postes recoivent le nouveau par
    # la copie : un collecteur reste sur l'ancien les refuserait tous, en
    # silence. On le remplace, et lui seul.
    if ((Lire-Reglages $config)['OCC_TOKEN'] -ne $jetonCopie) {
        Write-Host '   NOTE   le jeton de la configuration differe de celui de la copie du site.' -ForegroundColor Yellow
        Write-Host '          Le remplacer par celui de la copie, celui que recevront les postes ? [O/n] ' -NoNewline -ForegroundColor Yellow
        if ((Read-Host) -notmatch '^[nN]') {
            $lignes = foreach ($ligne in (Get-Content $config -Encoding UTF8)) {
                if ($ligne -match '^\s*OCC_TOKEN\s*=') { "OCC_TOKEN=$jetonCopie" } else { $ligne }
            }
            # Sans BOM : le collecteur lit de l'UTF-8 simple.
            [IO.File]::WriteAllLines($config, [string[]] $lignes, (New-Object Text.UTF8Encoding $false))
            Ok 'jeton remplace par celui de la copie du site'
        } else {
            Info 'jeton conserve : les postes qui ont recu la copie actuelle seront refuses.'
        }
    }
}

$reglages = Lire-Reglages $config
$port = if ($reglages['OCC_PORT']) { [int] $reglages['OCC_PORT'] } else { 8080 }
if (-not (Test-VraiJeton $reglages['OCC_TOKEN'])) {
    throw "OCC_TOKEN est absent ou encore a une valeur d'exemple dans $config."
}
Ok "port : $port ; jeton present"
if (Initialiser-CleExport $config -CompteLecteur $CompteRapport) { Ok 'cle privee d''export AD creee (jamais distribuee aux postes)' }
else { Ok 'cle privee d''export AD conservee' }

# --------------------------------------------------------- 3. tache planifiee

Etape 'Tache planifiee'
$existante = Get-ScheduledTask -TaskName $NomTache -ErrorAction SilentlyContinue
if ($existante -and $existante.State -eq 'Running') {
    Stop-ScheduledTask -TaskName $NomTache
    $collecteurArrete = $true
    Info 'ancienne instance arretee, pour que les changements s''appliquent'
}

$action = New-ScheduledTaskAction -Execute $Python -Argument "`"$script`"" -WorkingDirectory $DossierApp

# Deux declencheurs. Au demarrage de la machine, sans ouverture de session.
# Puis toutes les cinq minutes : si le collecteur s'est arrete, il repart ;
# s'il tourne, l'instance multiple est ignoree. La relance sur echec de la
# tache ne suffit pas : elle ne voit pas un processus qui meurt en cours de
# route.
$auDemarrage = New-ScheduledTaskTrigger -AtStartup
# Le filet : un declencheur quotidien repete toutes les 5 minutes pendant 24 h,
# donc chaque jour et sans fin. Pas un "-Once" sans duree : selon la version de
# Windows, sa repetition peut s'arreter apres une journee, et le filet mourrait
# en silence. C'est la meme forme que la tache deployee sur les postes.
$filet = New-ScheduledTaskTrigger -Daily -At '00:00'
$filet.Repetition = (New-ScheduledTaskTrigger -Once -At '00:00' `
    -RepetitionInterval (New-TimeSpan -Minutes 5) -RepetitionDuration (New-TimeSpan -Days 1)).Repetition

$principal = New-ScheduledTaskPrincipal -UserId $SidSysteme -LogonType ServiceAccount -RunLevel Highest
$reglagesTache = New-ScheduledTaskSettingsSet `
    -ExecutionTimeLimit (New-TimeSpan -Seconds 0) `
    -MultipleInstances IgnoreNew `
    -StartWhenAvailable `
    -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)

Register-ScheduledTask -TaskName $NomTache -Action $action -Trigger $auDemarrage, $filet `
    -Principal $principal -Settings $reglagesTache -Force `
    -Description 'Collecteur d''occupation des salles (Chronos). Demarre avec la machine, sans session.' | Out-Null
Ok "tache '$NomTache' : au demarrage, compte systeme, relance toutes les 5 minutes si arretee"

# ------------------------------------------------------- 3 bis. compte du rapport

Etape 'Compte du rapport'
# Edge refuse de demarrer sous le compte systeme : aucun PDF, aucune ligne de
# journal. Sous un compte local ordinaire, avec une tache enregistree par mot
# de passe, il produit le PDF complet (le mode
# sans mot de passe, S4U, est refuse pour un compte local). Le mot de passe est
# tire au hasard et remis au seul Planificateur : personne ne le connait, et il
# change a chaque passage de l'installeur.

# Une strategie qui interdit de garder des identifiants empecherait la tache
# de demarrer, sans erreur a l'enregistrement.
$lsa = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -ErrorAction SilentlyContinue
if ($lsa -and $lsa.DisableDomainCreds -eq 1) {
    throw 'La strategie "Acces reseau : ne pas autoriser le stockage de mots de passe" est active : la tache du rapport ne pourrait pas demarrer. La desactiver pour cette machine, puis relancer.'
}

$octets = New-Object byte[] 24
[Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($octets)
# Base64 donne majuscules, minuscules et chiffres ; le suffixe garantit les
# quatre familles qu'exige une strategie de complexite.
$motDePasse = [Convert]::ToBase64String($octets) + '-Aa1'
$secret = ConvertTo-SecureString $motDePasse -AsPlainText -Force

$compte = Get-LocalUser -Name $CompteRapport -ErrorAction SilentlyContinue
if ($compte) {
    Set-LocalUser -Name $CompteRapport -Password $secret -PasswordNeverExpires $true -AccountNeverExpires
    Enable-LocalUser -Name $CompteRapport
    Ok "compte local '$CompteRapport' existant : nouveau mot de passe aleatoire"
} else {
    New-LocalUser -Name $CompteRapport -Password $secret -PasswordNeverExpires -UserMayNotChangePassword `
        -AccountNeverExpires -Description 'Chronos : produit le rapport mensuel' | Out-Null
    Ok "compte local '$CompteRapport' cree, mot de passe aleatoire que personne ne connait"
}
$compte = Get-LocalUser -Name $CompteRapport
$sidCompte = $compte.SID.Value
# Appartenance testee avant l'ajout : un ajout sur un membre existant ecrit une
# "erreur de terminaison" dans la transcription, qui inquiete a la relecture.
$dejaMembre = $false
try {
    $dejaMembre = [bool](Get-LocalGroupMember -SID 'S-1-5-32-545' -ErrorAction Stop |
                         Where-Object { $_.SID.Value -eq $sidCompte })
} catch { }
if (-not $dejaMembre) { Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $CompteRapport -ErrorAction SilentlyContinue }
# Un mot de passe qui expire arrete la tache au bout de quelques semaines, en
# silence : on verifie plutot que de le supposer.
if ($compte.PasswordExpires) { throw "Le mot de passe de '$CompteRapport' expirera le $($compte.PasswordExpires) : la tache s'arreterait." }
Ok 'mot de passe sans expiration'

foreach ($droit in $DroitsCompte) {
    $porteurs = @(Get-Porteurs $droit)
    if (-not ($porteurs | Where-Object { Test-EstLeCompte $_ $sidCompte })) {
        Set-Porteurs $droit (@($porteurs) + "*$sidCompte")
    }
    if (-not (Get-Porteurs $droit | Where-Object { Test-EstLeCompte $_ $sidCompte })) {
        throw "Le droit $droit n'a pas pu etre pose pour '$CompteRapport'."
    }
}
Ok 'ouverture de session en tant que tache : accordee ; interactive et a distance : refusees. Verifie.'
# Une GPO du domaine qui definit ce droit remplace la strategie locale au
# rafraichissement suivant : la tache redeviendrait muette.
try {
    $gpoDroit = Get-CimInstance -Namespace 'root\rsop\computer' -ClassName RSOP_UserPrivilegeRight -ErrorAction Stop |
                Where-Object { $_.UserRight -eq 'SeBatchLogonRight' -and $_.Precedence -eq 1 }
} catch { $gpoDroit = $null }
if ($gpoDroit) {
    Write-Host '   NOTE   une strategie de groupe du domaine definit deja ce droit : elle effacera le reglage local' -ForegroundColor Yellow
    Write-Host '          au prochain rafraichissement, et le rapport ne partira plus. Y ajouter ce compte, ou exclure' -ForegroundColor Yellow
    Write-Host '          cette machine de cette strategie.' -ForegroundColor Yellow
}

# Droits sur les fichiers : lire la base et la configuration, ecrire dans le
# dossier des rapports, ou se trouve aussi le journal du rapport. Rien d'autre.
$dossierRapports = if ($reglages['OCC_RAPPORTS']) { $reglages['OCC_RAPPORTS'] } else { Join-Path $DossierDonnees 'rapports' }
New-Item -ItemType Directory -Force -Path $dossierRapports | Out-Null
& icacls $DossierDonnees /grant "*${sidCompte}:(OI)(CI)RX" | Out-Null
if ($LASTEXITCODE -ne 0) { throw "icacls a echoue sur $DossierDonnees (code $LASTEXITCODE)" }
& icacls $dossierRapports /grant "*${sidCompte}:(OI)(CI)M" | Out-Null
if ($LASTEXITCODE -ne 0) { throw "icacls a echoue sur $dossierRapports (code $LASTEXITCODE)" }
Ok "lecture de $DossierDonnees, ecriture dans $dossierRapports"

# Ce que le rapport lit doit tenir ses droits du dossier. Un fichier DEPLACE
# ici (base remise a la main, restauration par une version qui deplacait)
# garde les siens, souvent verrouilles : le compte du rapport ne le lit plus,
# et le rapport echoue sans bruit. Remettre l'heritage le previent, et repare
# une installation deja touchee.
$aHeriter = @(Get-ChildItem $DossierDonnees -File -Filter 'occupation.sqlite*' -ErrorAction SilentlyContinue) +
            @(Get-ChildItem (Join-Path $DossierDonnees 'calendriers') -File -Filter '*.json' -ErrorAction SilentlyContinue)
foreach ($f in $aHeriter) {
    & icacls $f.FullName /reset /q | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "icacls a echoue sur $($f.FullName) (code $LASTEXITCODE)" }
}
if ($aHeriter) { Ok ("{0} fichier(s) lus par le rapport : droits du dossier retablis" -f $aHeriter.Count) }

# Reglages communs aux taches courtes : duree bornee, rattrapage si la
# machine etait eteinte a l'heure prevue.
$reglagesCourts = New-ScheduledTaskSettingsSet `
    -ExecutionTimeLimit (New-TimeSpan -Hours 1) `
    -MultipleInstances IgnoreNew -StartWhenAvailable `
    -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries

# Rapport mensuel : CHAQUE MATIN a 6 h 05, sous le compte dedie. Le script ne
# travaille que si le rapport du mois ecoule n'existe pas encore : une machine
# eteinte le 1er rattrape le jour ou elle redemarre, sans dependre du
# planificateur. --sans-depot : ce compte n'a pas d'identite sur le reseau, le
# depot est la tache suivante.
# Une tache desactivee a la main le reste : relancer l'installation ne doit
# pas remettre en route un envoi qu'on avait volontairement suspendu.
$avant = Get-ScheduledTask -TaskName $TacheRapport -ErrorAction SilentlyContinue
$suspendue = $avant -and $avant.State -eq 'Disabled'
$actionRapport = New-ScheduledTaskAction -Execute $Python `
    -Argument ('"{0}" --sans-depot' -f (Join-Path $DossierApp 'envoyer_rapport.py')) -WorkingDirectory $DossierApp
Register-ScheduledTask -TaskName $TacheRapport -Action $actionRapport `
    -Trigger (New-ScheduledTaskTrigger -Daily -At '06:05') `
    -User "$env:COMPUTERNAME\$CompteRapport" -Password $motDePasse -RunLevel Limited `
    -Settings $reglagesCourts -Force `
    -Description 'Rapport mensuel d''occupation (Chronos) : produit et envoie le rapport du mois ecoule s''il ne l''a pas encore ete.' | Out-Null
$motDePasse = $null
$secret = $null
$enregistree = Get-ScheduledTask -TaskName $TacheRapport
if ($enregistree.Principal.LogonType -ne 'Password' -or $enregistree.Principal.UserId -notmatch [regex]::Escape($CompteRapport)) {
    throw "La tache '$TacheRapport' n'est pas enregistree sous '$CompteRapport' avec son mot de passe."
}
if ($suspendue) {
    Disable-ScheduledTask -TaskName $TacheRapport | Out-Null
    Write-Host "   NOTE   tache '$TacheRapport' laissee DESACTIVEE, comme avant l'installation." -ForegroundColor Yellow
} else {
    Ok "tache '$TacheRapport' : chaque matin a 6 h 05 sous '$CompteRapport', n'agit qu'une fois par mois"
}

# Veille : chaque heure, a la 17e minute. Silencieuse tant que tout va bien.
$declVeille = New-ScheduledTaskTrigger -Daily -At '00:17'
$declVeille.Repetition = (New-ScheduledTaskTrigger -Once -At '00:17' `
    -RepetitionInterval (New-TimeSpan -Hours 1) -RepetitionDuration (New-TimeSpan -Days 1)).Repetition
$actionVeille = New-ScheduledTaskAction -Execute $Python `
    -Argument ('"{0}"' -f (Join-Path $DossierApp 'veille.py')) -WorkingDirectory $DossierApp
Register-ScheduledTask -TaskName $TacheVeille -Action $actionVeille -Trigger $declVeille `
    -Principal $principal -Settings $reglagesCourts -Force `
    -Description 'Veille du collecteur (Chronos) : alerte si la collecte decroche.' | Out-Null
Ok "tache '$TacheVeille' : toutes les heures"

# Sauvegarde de la base : chaque nuit a 2 h 30, sous le compte systeme, donc
# avec le compte ordinateur pour la copie sur le partage (OCC_PARTAGE). Une
# annee de mesures tient dans un seul fichier : une machine perdue sans
# copie, c'est une annee perdue. 14 copies sur la machine, 30 sur le partage.
$actionSauvegarde = New-ScheduledTaskAction -Execute $Python `
    -Argument ('"{0}"' -f (Join-Path $DossierApp 'sauvegarde.py')) -WorkingDirectory $DossierApp
Register-ScheduledTask -TaskName $TacheSauvegarde -Action $actionSauvegarde `
    -Trigger (New-ScheduledTaskTrigger -Daily -At '02:30') `
    -Principal $principal -Settings $reglagesCourts -Force `
    -Description 'Sauvegarde de la base Chronos, sur la machine et sur le partage (OCC_PARTAGE).' | Out-Null
Ok "tache '$TacheSauvegarde' : chaque nuit a 2 h 30, compte systeme"

# Depot sur le partage : chaque matin a 6 h 35, apres le rapport, sous le
# compte systeme, donc avec le compte ordinateur de la machine, le seul que le
# partage puisse reconnaitre. Ne fait rien sans OCC_PARTAGE, et rattrape un
# partage injoignable le jour de l'envoi.
$actionDepot = New-ScheduledTaskAction -Execute $Python `
    -Argument ('"{0}" --depot-seul' -f (Join-Path $DossierApp 'envoyer_rapport.py')) -WorkingDirectory $DossierApp
Register-ScheduledTask -TaskName $TacheDepot -Action $actionDepot `
    -Trigger (New-ScheduledTaskTrigger -Daily -At '06:35') `
    -Principal $principal -Settings $reglagesCourts -Force `
    -Description 'Depot des rapports Chronos sur le partage (OCC_PARTAGE), sous le compte ordinateur.' | Out-Null
Ok "tache '$TacheDepot' : chaque matin a 6 h 35, compte systeme"

# Calendrier scolaire : chaque lundi a 5 h 50, et une fois tout de suite.
# maj-calendrier.py --auto recupere l'annee en cours et la suivante pour
# l'academie de OCC_ACADEMIE, dans le dossier de donnees, si leur calendrier
# manque. Le jeu de donnees publie une annee plus d'un an a l'avance : le
# passage d'une annee scolaire a l'autre se fait sans intervention. Sans
# academie reglee, il ne fait rien, et la veille alerte a partir du 15 aout.
$actionCalendrier = New-ScheduledTaskAction -Execute $Python `
    -Argument ('"{0}" --auto' -f (Join-Path $DossierApp 'maj-calendrier.py')) -WorkingDirectory $DossierApp
Register-ScheduledTask -TaskName $TacheCalendrier -Action $actionCalendrier `
    -Trigger (New-ScheduledTaskTrigger -Weekly -DaysOfWeek Monday -At '05:50') `
    -Principal $principal -Settings $reglagesCourts -Force `
    -Description 'Calendrier scolaire Chronos : annee en cours et suivante, academie OCC_ACADEMIE.' | Out-Null
Start-ScheduledTask -TaskName $TacheCalendrier
Ok "tache '$TacheCalendrier' : chaque lundi a 5 h 50, compte systeme ; lancee une premiere fois"

# --------------------------------------------------------------- 4. pare-feu

Etape 'Pare-feu'
if (Get-NetFirewallRule -Name $NomRegle -ErrorAction SilentlyContinue) { Remove-NetFirewallRule -Name $NomRegle }
New-NetFirewallRule -Name $NomRegle -DisplayName 'Chronos - collecteur' -Direction Inbound `
    -Protocol TCP -LocalPort $port -Action Allow -RemoteAddress $ReseauxPostes `
    -Profile Domain, Private | Out-Null
Ok ("regle creee : port {0}, depuis {1}, profils Domaine et Prive" -f $port, ($ReseauxPostes -join ', '))

# API d'administration (facultative, voir api_admin.py) : demander un rapport et
# consulter les rapports depuis une console d'administration. Elle ne s'active
# que si chronos.env porte OCC_TOKEN_ADMIN et OCC_ADMIN_IPS. Le collecteur
# refuse de toute facon les autres adresses ; la regle n'ouvre donc le port
# qu'a elles. Tous les profils : la carte d'administration est souvent classee
# Public, ce qui ferait tomber la regle des postes.
if (Get-NetFirewallRule -Name $NomRegleAdmin -ErrorAction SilentlyContinue) { Remove-NetFirewallRule -Name $NomRegleAdmin }
$adminIps = @(([string] $reglages['OCC_ADMIN_IPS']) -split '[,;\s]+' | Where-Object { $_ })
if ($reglages['OCC_TOKEN_ADMIN'] -and $adminIps.Count) {
    New-NetFirewallRule -Name $NomRegleAdmin -DisplayName 'Chronos - API d administration' -Direction Inbound `
        -Protocol TCP -LocalPort $port -Action Allow -RemoteAddress $adminIps -Profile Any | Out-Null
    Ok ("regle creee : API d'administration, port {0}, depuis {1} seulement" -f $port, ($adminIps -join ', '))
} else {
    Info "API d'administration non configuree (OCC_TOKEN_ADMIN et OCC_ADMIN_IPS dans chronos.env) : aucune regle"
}

# Une regle creee ne prouve rien si le pare-feu est eteint : elle est inerte.
# Les trois profils sont parfois desactives. Le dire, pour ne pas croire valide un filtrage qui n'existe pas.
$eteints = @(Get-NetFirewallProfile | Where-Object { $_.Name -in 'Domain', 'Private' -and -not $_.Enabled } |
             ForEach-Object { $_.Name })
if ($eteints.Count) {
    Write-Host ("   NOTE   pare-feu desactive sur le(s) profil(s) {0} : la regle est en place mais inoperante" -f ($eteints -join ', ')) -ForegroundColor Yellow
    Info 'Le collecteur est donc joignable sans filtrage. Le jour ou le pare-feu sera active, la regle prendra le relais.'
}

# La regle ne couvre pas le profil Public. Une carte classee Public, souvent
# celle du reseau d'administration, ne laissera pas passer le collecteur le
# jour ou le pare-feu sera actif. C'est voulu : le collecteur sert les postes,
# et l'administration l'interroge par l'adresse cote postes. On le signale pour
# que personne ne soit surpris sur un autre site, des mois plus tard.
foreach ($carte in (Get-NetConnectionProfile -ErrorAction SilentlyContinue)) {
    if ($carte.NetworkCategory -eq 'Public') {
        Write-Host ("   NOTE   la carte '{0}' est en profil Public : non couverte par la regle." -f $carte.InterfaceAlias) -ForegroundColor Yellow
        Info 'Interrogez le collecteur par son adresse cote postes, pas par celle-ci.'
    }
}

# ------------------------------------------------------------- 5. demarrage

Etape 'Demarrage'
Start-ScheduledTask -TaskName $NomTache
$url = "http://127.0.0.1:$port/sante"
$sante = $null
$fin = (Get-Date).AddSeconds($AttenteSecondes)
while ((Get-Date) -lt $fin) {
    Start-Sleep -Seconds 2
    try { $sante = Invoke-RestMethod $url -TimeoutSec 3; break } catch { }
}
$journal = Join-Path $DossierDonnees 'collecteur.log'
if ($sante) {
    Ok ("le collecteur repond : statut {0}, {1} postes connus" -f $sante.statut, $sante.postes_mappes)
} else {
    Write-Host "   ECHEC  aucune reponse sur $url apres $AttenteSecondes s" -ForegroundColor Red
    if (Test-Path $journal) {
        Info 'Dernieres lignes du journal du collecteur :'
        Get-Content $journal -Tail 15 | ForEach-Object { Info "  $_" }
    } else {
        Info "Aucun journal dans $journal : le collecteur n'a meme pas demarre."
        Info 'Lancez-le a la main pour voir l''erreur :'
        Info "  & '$Python' '$script'"
    }
    try { Stop-Transcript | Out-Null } catch { }
    exit 1
}

Write-Host ''
Write-Host 'Installation du lancement terminee.' -ForegroundColor Green
Info "Journal du collecteur : $journal"

# Ces reglages ne se devinent pas, et une valeur par defaut acceptee sans la
# lire fausse les rapports sans aucun message : le classement a 5 ecarte les
# salles d'un seul poste, sur un site ou ce sont justement elles qu'on veut
# voir. Ils s'affichent donc en clair, a trancher avant de se fier aux chiffres.
$reglages = Lire-Reglages $config
function Valeur { param([string] $Cle, [string] $Absent) if ($reglages[$Cle]) { $reglages[$Cle] } else { $Absent } }
Write-Host ''
Write-Host 'A DECIDER avant de se fier aux rapports, dans :' -ForegroundColor Yellow
Write-Host "  $config" -ForegroundColor Yellow
Write-Host ("  destinataires du rapport  : {0}" -f (Valeur 'OCC_MAIL_RAPPORT' 'AUCUN : aucun rapport ne partira')) -ForegroundColor Yellow
Write-Host ("  destinataire hierarchique : {0}" -f (Valeur 'OCC_MAIL_HIERARCHIE' 'aucun (a ajouter une fois l''installation validee)')) -ForegroundColor Yellow
Write-Host ("  classement du courriel    : salles d'au moins {0} poste(s) ; 1 pour les voir toutes" -f (Valeur 'OCC_CLASSEMENT_MINI' '5')) -ForegroundColor Yellow
Write-Host ("  depot sur un partage      : {0}" -f (Valeur 'OCC_PARTAGE' 'aucun')) -ForegroundColor Yellow
Write-Host ("  academie du calendrier    : {0}" -f (Valeur 'OCC_ACADEMIE' 'NON REGLEE : calendrier automatique inactif (OCC_ACADEMIE=Lille, par exemple)')) -ForegroundColor Yellow
Info 'Ces reglages sont lus a chaque rapport : les modifier ne demande pas de relancer le collecteur.'

Write-Host ''
Info 'Le seul test qui compte se fait DEPUIS UN POSTE DE SALLE :'
Info "  Test-NetConnection <adresse de cette machine> -Port $port"
try { Stop-Transcript | Out-Null } catch { }
exit 0
