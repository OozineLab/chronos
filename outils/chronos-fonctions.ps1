#Requires -Version 5.1
<#
    Fonctions communes de l'installation guidee de Chronos.

    Chargees par dot-sourcing, par l'assistant graphique
    (outils\assistant-chronos.ps1) et par son executant
    (outils\chronos-action.ps1). Le chargement ne modifie rien : seules les
    fonctions appelees agissent.

    Les fonctions de LECTURE servent a l'assistant, qui montre et fait
    choisir. Celles qui MODIFIENT la machine ou le domaine sont appelees par
    l'executant, lance en arriere-plan, ou par l'assistant pour le reseau,
    apres accord explicite.
#>

# Regles de nommage des salles : celles de l'export nocturne lui-meme, pour que
# l'apercu du choix des unites donne exactement son resultat.
. (Join-Path $PSScriptRoot '..\ad\export-salles-local.ps1') -Bibliotheque
. (Join-Path $PSScriptRoot 'reglages-fichiers.ps1')
. (Join-Path $PSScriptRoot 'processus-coeur.ps1')
. (Join-Path $PSScriptRoot 'sources-copie.ps1')
. (Join-Path $PSScriptRoot 'python-integrite.ps1')
. (Join-Path $PSScriptRoot 'restrictions-gpo.ps1')
. (Join-Path $PSScriptRoot '..\ad\cle-export.ps1')

$DossierChronos  = 'C:\Chronos'
$DossierApp      = 'C:\Chronos\app'
$DossierCopie    = 'C:\Chronos\site'
$Python          = 'C:\Chronos\python\python.exe'
$DossierDonnees  = Join-Path $env:ProgramData 'Chronos'
$Fiche           = Join-Path $DossierDonnees 'site.psd1'
$ReglagesSalles  = Join-Path $DossierDonnees 'salles.json'
$Configuration   = Join-Path $DossierDonnees 'chronos.env'
$TacheCollecteur = 'Chronos - collecteur'
$TacheExport     = 'Chronos - export des salles'
$TacheRapport    = 'Chronos - rapport mensuel'
$TacheDemande    = 'Chronos - rapport a la demande'
$TacheCalendrier = 'Chronos - calendrier'
$TacheSauvegarde = 'Chronos - sauvegarde'
$DemandeRapport  = Join-Path $DossierDonnees 'demande-rapport.json'
# Sauvegardes de la base, faites chaque nuit par serveur\sauvegarde.py.
$DossierSauvegardes = Join-Path $DossierDonnees 'sauvegardes'
$DossierRapports = Join-Path $DossierDonnees 'rapports'
# Icone "Chronos" du bureau commun : la console d'exploitation.
$Raccourci       = Join-Path ([Environment]::GetFolderPath('CommonDesktopDirectory')) 'Chronos.lnk'
$NomGpo          = 'chronos'
$SidSysteme      = 'S-1-5-18'
$SidAdministrateurs = 'S-1-5-32-544'
# Meme distribution que l'installeur du collecteur (installer-collecteur.ps1).
$UrlPython       = (Lire-ReferencePython (Join-Path $PSScriptRoot 'python-reference.json')).Source

# Unites pre-cochees a l'exclusion : leur nom designe autre chose que des
# postes de salle. Le mot est cherche DANS le nom de l'unite, pas a
# l'identique : une comparaison exacte laisserait passer "Serveurs salle info",
# qui peut contenir le serveur Chronos lui-meme.
$MotsExclus = '\b(domain controllers|serveurs?|servers?|srv|nas|tests?)\b'

# ------------------------------------------------------------ configuration

function Lire-Reglages {
    # Adapter le fichier aux regles PowerShell communes.
    param([string] $Chemin)
    return Lire-FichierReglages $Chemin -PermettreAbsent
}

function Ecrire-Reglage {
    # Remplace la ligne CLE= (commentee ou non) de chronos.env, ou l'ajoute.
    # Valeur vide : la ligne est commentee, le reglage revient a son defaut.
    param([string] $Cle, [string] $Valeur)
    Ecrire-FichierReglage $Configuration $Cle $Valeur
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

function New-DossierProtege {
    # Dossier de travail d'un processus eleve : il y ecrit ce qu'il va
    # executer ou lire ensuite (parametres, archive de Python). Dans le
    # dossier temporaire de l'utilisateur, un programme SANS elevation de la
    # meme session pourrait les remplacer entre-temps, et se faire executer
    # avec l'elevation. Ici : sous %ProgramData%, ou un
    # simple utilisateur ne peut ni supprimer ni renommer ce qu'il n'a pas
    # cree, sous un nom tire au hasard, et avec des droits reserves au systeme
    # et aux administrateurs des sa creation.
    param([string] $Prefixe = 'Chronos-travail')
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

function Nouveau-Jeton {
    # Meme tirage que outils\creer-fiche-site.ps1 : 16 octets cryptographiques.
    $octets = New-Object byte[] 16
    $tirage = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $tirage.GetBytes($octets) } finally { $tirage.Dispose() }
    return (($octets | ForEach-Object { $_.ToString('x2') }) -join '')
}

function Nouvelle-CleAdmin {
    # Cle d'administration (API du collecteur) : 24 octets cryptographiques, 48 caracteres hexadecimaux.
    $octets = New-Object byte[] 24
    $tirage = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $tirage.GetBytes($octets) } finally { $tirage.Dispose() }
    return (($octets | ForEach-Object { $_.ToString('x2') }) -join '')
}

function Test-CleAdmin {
    # Meme forme que celle acceptee par l'outil d'administration et par le collecteur
    # (24 caracteres au moins ; ni espace ni #, que le fichier de reglages lirait de travers).
    param([string] $Cle)
    return [bool]($Cle -match '^[A-Za-z0-9._~+=/-]{24,128}$')
}

function Split-IpsAdmin {
    # "10.20.0.30, 10.20.0.0/24" -> les elements, sans controle.
    param([string] $Texte)
    return @(($Texte -split '[,;\s]+') | Where-Object { $_ })
}

function Test-IpsAdmin {
    # Une ou plusieurs adresses IPv4, ou reseaux (10.20.0.0/24), separes par des virgules.
    param([string] $Texte)
    $liste = @(Split-IpsAdmin $Texte)
    if (-not $liste.Count) { return $false }
    foreach ($e in $liste) {
        if ($e -notmatch '^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})(/(\d{1,2}))?$') { return $false }
        foreach ($i in 1..4) { if ([int] $Matches[$i] -gt 255) { return $false } }
        if ($Matches[6] -and [int] $Matches[6] -gt 32) { return $false }
    }
    return $true
}

function Appliquer-RegleAdmin {
    # Regle de pare-feu de l'API d'administration : le port du collecteur, ouvert
    # aux seules adresses de la Console, sur tous les profils (la carte
    # d'administration est souvent classee Public). Sans adresse, la regle est
    # retiree. Meme nom que dans installer-collecteur.ps1. Renvoie $true si la
    # regle existe ensuite.
    param([int] $Port, [string[]] $Ips)
    $nom = 'Chronos-API-Admin'
    if (Get-NetFirewallRule -Name $nom -ErrorAction SilentlyContinue) { Remove-NetFirewallRule -Name $nom }
    if (-not $Ips -or -not @($Ips).Count) { return $false }
    New-NetFirewallRule -Name $nom -DisplayName 'Chronos - API d administration' -Direction Inbound `
        -Protocol TCP -LocalPort $Port -Action Allow -RemoteAddress $Ips -Profile Any | Out-Null
    return $true
}

function Get-Precedents {
    # Reponses d'une installation precedente, pour les reproposer. Pour une
    # reprise (machine refaite), celles de la sauvegarde choisie : l'assistant
    # en extrait la fiche, les reglages et les regles des salles dans
    # $DossierReprise. Ni la fiche ni les reglages n'y portent de jeton.
    $cheminFiche = $Fiche; $cheminReglages = $Configuration; $cheminSalles = $ReglagesSalles
    if ($DossierReprise) {
        $cheminFiche = Join-Path $DossierReprise 'site.psd1'
        $cheminReglages = Join-Path $DossierReprise 'reglages.env'
        $cheminSalles = Join-Path $DossierReprise 'salles.json'
    }
    $lue = if (Test-Path $cheminFiche) { Import-PowerShellDataFile $cheminFiche } else { @{} }
    $salles = if (Test-Path $cheminSalles) { Get-Content $cheminSalles -Raw -Encoding UTF8 | ConvertFrom-Json } else { $null }
    return [pscustomobject]@{ Fiche = $lue; Reglages = (Lire-Reglages $cheminReglages); Salles = $salles }
}

# ---------------------------------------------------------------- machine

function Test-AdminDomaine {
    # Admins du domaine (-512) ou de l'entreprise (-519) : seuls a pouvoir
    # creer une GPO, la lier et ecrire dans NETLOGON sans delegation.
    $sids = [Security.Principal.WindowsIdentity]::GetCurrent().Groups | ForEach-Object { $_.Value }
    return [bool]($sids | Where-Object { $_ -match '-(512|519)$' })
}

function Get-EtatMachine {
    $cs = Get-CimInstance Win32_ComputerSystem
    $admin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()
             ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    return [pscustomobject]@{
        Systeme          = (Get-CimInstance Win32_OperatingSystem).Caption
        Administrateur   = $admin
        Jointe           = [bool]$cs.PartOfDomain
        Domaine          = $cs.Domain
        ModulesManquants = @('ActiveDirectory', 'GroupPolicy' | Where-Object { -not (Get-Module -ListAvailable -Name $_) })
        Installe         = [bool](Get-ScheduledTask -TaskName $TacheCollecteur -ErrorAction SilentlyContinue)
        PythonPresent    = (Test-Path $Python)
    }
}

function Get-InfosDomaine {
    Import-Module ActiveDirectory, GroupPolicy -ErrorAction Stop
    $d = Get-ADDomain
    $dcs = @(Get-ADDomainController -Filter * | Where-Object { $_.IPv4Address })
    $moi = Get-ADComputer $env:COMPUTERNAME
    return [pscustomobject]@{
        Domaine      = $d
        Controleurs  = $dcs
        IpsDc        = @($dcs | ForEach-Object { $_.IPv4Address })
        AdminDomaine = (Test-AdminDomaine)
        UniteMoi     = (Get-Parent $moi.DistinguishedName)
    }
}

function Get-EtatCollecteur {
    $port = (Lire-Reglages $Configuration)['OCC_PORT']
    if (-not $port) { $port = 8080 }
    [System.Net.WebRequest]::DefaultWebProxy = $null
    try { return Invoke-RestMethod "http://127.0.0.1:$port/sante" -TimeoutSec 5 -UseBasicParsing } catch { return $null }
}

function Get-ProcessusSite {
    # Les processus qui tournent depuis la copie du site : d'ordinaire la
    # console Chronos, restee ouverte (derriere une fenetre, ou dans une autre
    # session). Ils y gardent des fichiers ouverts, et une mise a jour, qui
    # remplace ce dossier, echouait en cours de route : "en cours
    # d'utilisation par un autre processus". Le
    # processus courant et ses parents sont ecartes : l'executant, et
    # l'assistant qui l'a lance.
    $tous = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)
    $parents = @{}
    foreach ($p in $tous) { $parents[[int]$p.ProcessId] = [int]$p.ParentProcessId }
    $ecartes = New-Object 'System.Collections.Generic.HashSet[int]'
    $id = $PID
    while ($id -and $ecartes.Add($id)) { $id = $parents[$id] }
    $motif = [regex]::Escape($DossierCopie.TrimEnd('\') + '\')
    foreach ($p in $tous) {
        $ligne = "$($p.CommandLine)"
        if ($ecartes.Contains([int]$p.ProcessId) -or $ligne -notmatch $motif) { continue }
        [pscustomobject]@{
            Id  = [int]$p.ProcessId
            Nom = $(if ($ligne -match 'console-chronos') { 'la console Chronos' } else { $p.Name })
        }
    }
}

function Get-EtatPartage {
    # Le partage des rapports, vu de la session qui installe :
    #   Ok          : il existe et ce compte le lit ;
    #   Droits      : il existe, mais ce compte ne peut pas le lire. Pas
    #                 forcement un defaut : le depot se fait avec le compte
    #                 ordinateur, qui peut seul y avoir droit ;
    #   Serveur     : le serveur ne repond pas sur le port des partages ;
    #   Introuvable : le partage ou le dossier n'existe pas.
    # Un nom mal tape (un tiret bas pour un tiret) ne se voyait qu'au premier
    # depot, un mois plus tard.
    param([string] $Chemin)
    $serveur = ($Chemin.TrimStart('\') -split '\\')[0]
    $tcp = New-Object Net.Sockets.TcpClient
    try {
        # Trois secondes au plus : un nom de serveur faux ne fige pas l'assistant.
        $essai = $tcp.BeginConnect($serveur, 445, $null, $null)
        if (-not $essai.AsyncWaitHandle.WaitOne(3000) -or -not $tcp.Connected) { return 'Serveur' }
    } catch { return 'Serveur' } finally { $tcp.Close() }
    try {
        [void][IO.Directory]::EnumerateFileSystemEntries($Chemin).GetEnumerator().MoveNext()
        return 'Ok'
    } catch {
        # PowerShell enveloppe l'exception .NET : on regarde la premiere.
        $e = $_.Exception
        while ($e.InnerException) { $e = $e.InnerException }
        if ($e -is [UnauthorizedAccessException]) { return 'Droits' }
        return 'Introuvable'
    }
}

function Get-VersionInstallee {
    # Version de la copie en service : VERSION (numero, puis commit), ou, a
    # defaut, version.txt ("numero (commit abc1234)").
    foreach ($nom in 'VERSION', 'version.txt') {
        $chemin = Join-Path $DossierCopie $nom
        if (Test-Path $chemin) {
            $v = ((Get-Content $chemin -TotalCount 2) -join ' ').Trim()
            return ($v -replace '\s*\(commit\s+', ' ' -replace '\)$', '')
        }
    }
    return $null
}

# -------------------------------------------------- fonctionnement continu
# La VM doit tourner jour et nuit : une machine en veille ou eteinte ne
# recoit plus rien, et la collecte s'arrete sans le moindre message.

# GUID plutot qu'alias : ils ne dependent pas de la langue de Windows.
$SousGroupeVeille = '238c9fa8-0aad-41ed-83f4-97be242c8f20'
$ReglageVeille = '29f6c1db-86da-48c5-9fdb-f2b67b1f44da'
$ReglageHibernation = '9d7815a6-7ee4-497e-8888-515a05f02364'

function Get-DelaiVeille {
    # Delai sur secteur, en minutes (0 = jamais ; $null = illisible), et s'il
    # est impose par une GPO : une correction locale serait alors ecrasee.
    param([string] $Reglage)
    $minutes = $null
    try {
        # Les deux dernieres valeurs sont les index actuels : secteur, puis
        # batterie. Lecture par la forme, le texte est traduit.
        $valeurs = @(& powercfg /query SCHEME_CURRENT $SousGroupeVeille $Reglage |
                     Select-String -Pattern ':\s*0x([0-9a-fA-F]{8})\s*$' | ForEach-Object { $_.Matches[0].Groups[1].Value })
        if ($valeurs.Count -ge 2) { $minutes = [int]([Convert]::ToInt64($valeurs[-2], 16) / 60) }
    } catch { }
    $gpo = Get-ItemProperty "HKLM:\SOFTWARE\Policies\Microsoft\Power\PowerSettings\$Reglage" -Name ACSettingIndex -ErrorAction SilentlyContinue
    return [pscustomobject]@{ Minutes = $minutes; ParGpo = [bool]$gpo }
}

function Set-AlimentationContinue {
    # Ni veille ni hibernation sur secteur : le seul cas d'une VM.
    & powercfg /change standby-timeout-ac 0
    if ($LASTEXITCODE -ne 0) { throw 'powercfg a refuse de desactiver la veille.' }
    & powercfg /change hibernate-timeout-ac 0
    if ($LASTEXITCODE -ne 0) { throw 'powercfg a refuse de desactiver l''hibernation.' }
}

function Get-ExtinctionsProgrammees {
    # Taches qui eteignent ou redemarrent la machine, hors celles de Windows
    # (\Microsoft\). Une GPO d'extinction des postes, le soir, peut atteindre la
    # VM par son unite et l'eteindre chaque jour, sans la rallumer.
    $commande = '(^|\\)shutdown(\.exe)?$'
    $motifScript = 'Stop-Computer|Restart-Computer|shutdown(\.exe)?"?\s+.*[/-][srp]\b'
    return @(Get-ScheduledTask -ErrorAction SilentlyContinue |
        Where-Object { $_.TaskPath -notlike '\Microsoft\*' } |
        Where-Object {
            @($_.Actions | Where-Object {
                ("$($_.Execute)".Trim('"') -match $commande) -or ("$($_.Execute) $($_.Arguments)" -match $motifScript)
            }).Count -gt 0
        } | ForEach-Object { $_.TaskName })
}

# ------------------------------------------------------------------- heure
# Le collecteur date chaque battement a l'heure de la VM, et les rapports
# comptent les jours et les heures de classe : une VM a l'heure de Londres,
# ou en retard de dix minutes, fausse les chiffres sans erreur visible.

$FuseauAttendu = 'Romance Standard Time'

function Set-FuseauAttendu { Set-TimeZone -Id $FuseauAttendu }

function Get-EcartHeure {
    # Ecart avec un controleur du domaine, en secondes ; $null si impossible a
    # mesurer (port 123 filtre, service de temps arrete).
    param([string] $Controleur)
    try {
        $m = @(& w32tm /stripchart /computer:$Controleur /samples:1 /dataonly 2>&1) |
             ForEach-Object { "$_" } | Select-String -Pattern '([+-]\d+[.,]\d+)s' | Select-Object -First 1
        if ($m) { return [double]($m.Matches[0].Groups[1].Value -replace ',', '.') }
    } catch { }
    return $null
}

function Sync-Heure {
    # Resynchronise sur la hierarchie du domaine, ce que fait Windows seul
    # d'ordinaire.
    $service = Get-Service w32time
    if ($service.StartType -eq 'Disabled') { throw 'le service de temps Windows (w32time) est desactive : reactivez-le, ou demandez qui l''a desactive.' }
    if ($service.Status -ne 'Running') { Start-Service w32time; Start-Sleep -Seconds 2 }
    $sortie = & w32tm /resync /force 2>&1
    if ($LASTEXITCODE -ne 0) { throw "w32tm /resync a echoue : $sortie" }
}

# ------------------------------------------------------------ installation

function Get-OccupantPort {
    # Programme qui ecoute deja sur le port du collecteur. Le collecteur de
    # Chronos lui-meme (Python dans C:\Chronos) n'est pas un obstacle.
    param([int] $Port = 8080)
    $c = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $c) { return $null }
    $p = Get-Process -Id $c.OwningProcess -ErrorAction SilentlyContinue
    $chemin = if ($p) { try { $p.Path } catch { $null } } else { $null }
    return [pscustomobject]@{
        Nom     = if ($p) { $p.ProcessName } else { "processus $($c.OwningProcess)" }
        Chemin  = $chemin
        Chronos = [bool]($chemin -and $chemin.StartsWith($DossierChronos, [StringComparison]::OrdinalIgnoreCase))
    }
}

function Test-Edge {
    # Edge imprime le rapport PDF (serveur\envoyer_rapport.py).
    return [bool](@("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
                    "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") | Where-Object { Test-Path $_ })
}

function Test-AccesPython {
    # La meme adresse que le telechargement de l'installation.
    try { return (Invoke-WebRequest -Uri $UrlPython -Method Head -TimeoutSec 8 -UseBasicParsing).StatusCode -eq 200 }
    catch { return $false }
}

function Get-VoisinsUnite {
    # Autres comptes ordinateurs actifs dans l'unite de la VM : exclure
    # l'unite de la mesure les exclurait avec elle.
    param([string] $Unite)
    return @(Get-ADComputer -SearchBase $Unite -SearchScope OneLevel -Filter 'Enabled -eq $true' |
             Where-Object { $_.Name -ne $env:COMPUTERNAME }).Count
}

# ------------------------------------------------------------------ reseau

function ConvertTo-Entier {
    param([string] $Ip)
    $o = [Net.IPAddress]::Parse($Ip).GetAddressBytes()
    return [int64]$o[0] * 16777216 + [int64]$o[1] * 65536 + [int64]$o[2] * 256 + [int64]$o[3]
}

function Test-MemeReseau {
    param([string] $A, [string] $B, [int] $Prefixe)
    $bloc = [math]::Pow(2, 32 - $Prefixe)
    return [math]::Floor((ConvertTo-Entier $A) / $bloc) -eq [math]::Floor((ConvertTo-Entier $B) / $bloc)
}

function ConvertTo-Masque {
    param([int] $Prefixe)
    $m = [int64]([math]::Pow(2, 32) - [math]::Pow(2, 32 - $Prefixe))
    return '{0}.{1}.{2}.{3}' -f (($m -shr 24) -band 255), (($m -shr 16) -band 255), (($m -shr 8) -band 255), ($m -band 255)
}

function Test-AdresseLibre {
    # Personne ne doit repondre, ni au ping ni en ARP : un equipement qui
    # filtre le ping se voit quand meme dans la table ARP.
    param([string] $Ip)
    $ping = Test-Connection -ComputerName $Ip -Count 2 -Quiet -ErrorAction SilentlyContinue
    $arp = @(arp -a) -match ('\s' + [regex]::Escape($Ip) + '\s')
    return (-not $ping) -and (-not $arp)
}

function Get-Cartes {
    $liste = @()
    foreach ($c in @(Get-NetIPConfiguration -ErrorAction Stop)) {
        $ip = @($c.IPv4Address | Where-Object { $_.IPAddress -notlike '169.254.*' })[0]
        if (-not $ip -or $c.NetAdapter.Status -ne 'Up') { continue }
        $iface = Get-NetIPInterface -InterfaceIndex $c.InterfaceIndex -AddressFamily IPv4
        $profil = Get-NetConnectionProfile -InterfaceIndex $c.InterfaceIndex -ErrorAction SilentlyContinue
        $liste += [pscustomobject]@{
            Index      = $c.InterfaceIndex
            Alias      = $c.InterfaceAlias
            Adresse    = $ip.IPAddress
            Prefixe    = [int] $ip.PrefixLength
            Passerelle = @($c.IPv4DefaultGateway | ForEach-Object { $_.NextHop }) | Select-Object -First 1
            Dhcp       = ($iface.Dhcp -eq 'Enabled')
            Dns        = @((Get-DnsClientServerAddress -InterfaceIndex $c.InterfaceIndex -AddressFamily IPv4).ServerAddresses)
            Inscrite   = [bool](Get-DnsClient -InterfaceIndex $c.InterfaceIndex).RegisterThisConnectionsAddress
            Profil     = if ($profil) { "$($profil.NetworkCategory)" } else { '?' }
        }
    }
    return $liste
}

function Get-CartePostesProposee {
    # Celle qui est dans le reseau d'un controleur de domaine : c'est le cas
    # quand les postes et le controleur partagent le reseau des salles.
    param([object[]] $Cartes, [string[]] $IpsDc)
    foreach ($c in $Cartes) {
        if ($IpsDc | Where-Object { Test-MemeReseau $_ $c.Adresse $c.Prefixe }) { return $c }
    }
    return $Cartes[0]
}

function Get-PlanReseau {
    # Corrections a apporter, sous forme de donnees : l'assistant les montre,
    # puis Invoke-CorrectionsReseau les applique apres accord.
    param([object[]] $Cartes, [int] $IndexPostes, [string] $AdressePostes, [string[]] $IpsDc)
    $postes = $Cartes | Where-Object { $_.Index -eq $IndexPostes } | Select-Object -First 1
    $autres = @($Cartes | Where-Object { $_.Index -ne $IndexPostes })
    $passerelleAutre = [bool]($autres | Where-Object { $_.Passerelle })
    $retirer = [bool]$postes.Passerelle -and $passerelleAutre
    $corrections = New-Object System.Collections.Generic.List[object]

    # Adresse fixe cote postes : elle sera inscrite dans la GPO. Une adresse
    # distribuee par DHCP peut changer, et tous les postes deviendraient muets.
    # Pas de passerelle sur cette carte si une autre sort deja.
    if ($postes.Dhcp -or $retirer -or $AdressePostes -ne $postes.Adresse) {
        $gw = if ($retirer) { $null } else { $postes.Passerelle }
        $corrections.Add([pscustomobject]@{
            Type = 'Adresse'; Index = $postes.Index; Adresse = $AdressePostes; Prefixe = $postes.Prefixe; Passerelle = $gw
            Texte = ("carte '{0}' : adresse fixe {1}/{2}, passerelle {3}" -f $postes.Alias, $AdressePostes, $postes.Prefixe,
                     $(if ($gw) { "$gw (seule carte qui sort)" } else { 'aucune' }))
        })
    }

    # DNS : les controleurs du domaine, sur toutes les cartes, ceux du reseau
    # des postes en tete. Un resolveur public ne connait pas la zone interne.
    $dnsVoulus = @($IpsDc | Sort-Object { -not (Test-MemeReseau $_ $postes.Adresse $postes.Prefixe) })
    $fixee = [bool]($corrections | Where-Object { $_.Type -eq 'Adresse' })
    foreach ($c in $Cartes) {
        $conforme = $c.Dns.Count -gt 0 -and -not ($c.Dns | Where-Object { $IpsDc -notcontains $_ })
        if (-not $conforme -or ($fixee -and $c.Index -eq $IndexPostes)) {
            $corrections.Add([pscustomobject]@{
                Type = 'Dns'; Index = $c.Index; Serveurs = $dnsVoulus
                Texte = ("carte '{0}' : DNS {1} -> {2}" -f $c.Alias, $(if ($c.Dns) { $c.Dns -join ' ' } else { 'aucun' }), ($dnsVoulus -join ' '))
            })
        }
    }

    # Profil Public sur la carte des postes : la regle de pare-feu du
    # collecteur ne couvre que Domaine et Prive. Inerte tant que le pare-feu
    # est eteint, elle bloquerait les postes le jour ou il sera allume. Un
    # profil Domaine ne se force pas ; Prive, si.
    if ($postes.Profil -eq 'Public') {
        $corrections.Add([pscustomobject]@{
            Type = 'Profil'; Index = $postes.Index
            Texte = ("carte '{0}' : profil reseau Public -> Prive" -f $postes.Alias)
        })
    }

    # Inscription dans le DNS : la seule carte des postes. Sinon le nom du
    # serveur designerait aussi son adresse sur le reseau d'administration.
    foreach ($c in $Cartes) {
        $voulu = ($c.Index -eq $IndexPostes)
        if ($c.Inscrite -ne $voulu) {
            $corrections.Add([pscustomobject]@{
                Type = 'Inscription'; Index = $c.Index; Valeur = $voulu
                Texte = ("carte '{0}' : inscription dans le DNS du domaine {1}" -f $c.Alias, $(if ($voulu) { 'activee' } else { 'desactivee' }))
            })
        }
    }
    return [pscustomobject]@{
        Corrections       = $corrections
        DnsVoulus         = $dnsVoulus
        PasserelleGardee  = ($postes.Passerelle -and -not $passerelleAutre)
    }
}

function Invoke-CorrectionsReseau {
    param([object[]] $Corrections)
    foreach ($c in $Corrections) {
        switch ($c.Type) {
            'Adresse' {
                $gw = if ($c.Passerelle) { $c.Passerelle } else { 'none' }
                $sortie = & netsh interface ipv4 set address name=$($c.Index) source=static address=$($c.Adresse) mask=$(ConvertTo-Masque $c.Prefixe) gateway=$gw
                if ($LASTEXITCODE -ne 0) { throw "netsh a echoue : $sortie" }
            }
            'Dns'         { Set-DnsClientServerAddress -InterfaceIndex $c.Index -ServerAddresses $c.Serveurs }
            'Inscription' { Set-DnsClient -InterfaceIndex $c.Index -RegisterThisConnectionsAddress $c.Valeur }
            'Profil'      { Set-NetConnectionProfile -InterfaceIndex $c.Index -NetworkCategory Private }
        }
        $c.Texte
    }
    & ipconfig /registerdns | Out-Null
}

# ------------------------------------------------------------ courriel

function Find-SortieReseau {
    # Adresse publique de sortie et son nom inverse : le domaine d'expediteur
    # a proposer (chapitre 12.2).
    try {
        $ip = "$(Invoke-RestMethod -Uri 'https://api.ipify.org' -TimeoutSec 10 -UseBasicParsing)".Trim()
    } catch { return $null }
    $nom = Resolve-DnsName -Name $ip -Type PTR -DnsOnly -ErrorAction SilentlyContinue |
           Where-Object { $_.NameHost } | Select-Object -First 1
    return [pscustomobject]@{ Ip = $ip; Nom = $(if ($nom) { "$($nom.NameHost)".TrimEnd('.') } else { $null }) }
}

function Get-AlertesExpediteur {
    # Lecture DNS seulement. -ErrorAction SilentlyContinue et non un
    # try/catch : un domaine sans DMARC est le cas normal, et une erreur
    # rattrapee s'ecrivait quand meme dans le compte rendu, ou elle inquietait.
    param([string] $Domaine, [string] $Destinataires)
    $alertes = @()
    if ($Destinataires -split '\s*,\s*' | Where-Object { ($_ -replace '^.*@', '') -ieq $Domaine }) {
        $alertes += 'c''est le domaine d''un destinataire : ses serveurs refuseront ce courriel (DMARC)'
    }
    $dmarc = (Resolve-DnsName "_dmarc.$Domaine" -Type TXT -DnsOnly -ErrorAction SilentlyContinue).Strings -join ''
    if ($dmarc -match 'p\s*=\s*(reject|quarantine)') { $alertes += "DMARC en '$($Matches[1])' sur ce domaine : rejet probable" }
    return $alertes
}

# ------------------------------------------------------------------ unites

function Get-Parent {
    # Nom distinctif du parent : on coupe au premier separateur non echappe.
    param([string] $Dn)
    $morceaux = $Dn -split '(?<!\\),', 2
    if ($morceaux.Count -lt 2) { return $null }
    return $morceaux[1]
}

function Get-NomCourt {
    param([string] $Dn)
    $premier = ($Dn -split '(?<!\\),', 2)[0]
    return (($premier -split '=', 2)[1]) -replace '\\(.)', '$1'
}

function Get-OuCommune {
    # Plus profond ancetre commun d'une liste de noms distinctifs.
    param([string[]] $Dns)
    $decoupes = @($Dns | ForEach-Object { ,($_ -split '(?<!\\),') })
    if (-not $decoupes.Count) { return $null }
    $profondeur = ($decoupes | ForEach-Object { $_.Count } | Measure-Object -Minimum).Minimum
    $commun = @()
    for ($i = 1; $i -le $profondeur; $i++) {
        $candidat = $decoupes[0][$decoupes[0].Count - $i]
        foreach ($d in $decoupes) { if ($d[$d.Count - $i] -ne $candidat) { return ($commun -join ',') } }
        $commun = , $candidat + $commun
    }
    return ($commun -join ',')
}

function Get-UniteDepartProposee {
    # L'ancetre commun des postes, une fois mis de cote les controleurs, les
    # unites de serveurs et celle de cette machine. Sinon la racine du domaine
    # serait proposee, et la GPO irait jusque sur les controleurs.
    param([object[]] $Postes, [string] $UniteMoi, [string] $DomaineDn)
    $candidats = @($Postes | ForEach-Object {
        $parent = Get-Parent $_.DistinguishedName
        if ($parent -and $parent.StartsWith('OU=', [StringComparison]::OrdinalIgnoreCase) -and
            $parent -ine $UniteMoi -and (Get-NomCourt $parent) -notmatch $MotsExclus) { $parent }
    })
    $base = Get-OuCommune $candidats
    if ($base) { return $base } else { return $DomaineDn }
}

function Get-Unites {
    # Les unites qui contiennent des postes sous l'unite de depart, avec leur
    # nombre de postes. Un poste hors de toute unite (conteneur Computers)
    # n'est jamais mesure : il est compte a part.
    param([string] $Base, [object[]] $Postes)
    $unites = @{}
    $horsUnite = 0
    foreach ($p in $Postes) {
        if (-not $p.DistinguishedName.EndsWith(",$Base", [StringComparison]::OrdinalIgnoreCase)) { continue }
        $parent = Get-Parent $p.DistinguishedName
        if (-not $parent -or -not $parent.StartsWith('OU=', [StringComparison]::OrdinalIgnoreCase)) { $horsUnite++; continue }
        if (-not $unites.ContainsKey($parent)) {
            $unites[$parent] = [pscustomobject]@{ Dn = $parent; Nom = (Get-NomCourt $parent); Postes = 0; Noms = @() }
        }
        $unites[$parent].Postes++
        $unites[$parent].Noms += $p.Name
    }
    return [pscustomobject]@{ Unites = @($unites.Values | Sort-Object Dn); HorsUnite = $horsUnite }
}

function Get-ExclusionsProposees {
    param([object[]] $Unites, [string] $UniteMoi)
    return @($Unites | Where-Object { $_.Nom -match $MotsExclus -or $_.Dn -ieq $UniteMoi } | ForEach-Object { $_.Nom })
}

function Get-Bilan {
    # Salles, postes et regroupements, tels que l'export les produira.
    # Groupes : les regroupements, une salle et ses unites, pour l'interface.
    param([object[]] $Unites, [string[]] $Exclusions, [bool] $Regrouper, [string[]] $Intactes = @())
    $salles = @{}
    $postes = 0
    foreach ($u in $Unites) {
        $salle = Get-NomSalle $u.Nom $Exclusions $Regrouper $Intactes
        if (-not $salle) { continue }
        $postes += $u.Postes
        if (-not $salles.ContainsKey($salle)) { $salles[$salle] = @() }
        $salles[$salle] += $u
    }
    $groupes = @(foreach ($s in ($salles.Keys | Sort-Object)) {
        $membres = @($salles[$s] | Sort-Object Nom)
        if ($membres.Count -gt 1 -or $membres[0].Nom -ne $s) {
            [pscustomobject]@{ Salle = $s; Membres = $membres; Postes = ($membres | Measure-Object Postes -Sum).Sum }
        }
    })
    $regroupements = @($groupes | ForEach-Object {
        '{0}  <=  {1}' -f $_.Salle, (($_.Membres | ForEach-Object { '{0} ({1})' -f $_.Nom, $_.Postes }) -join ' + ') })
    return [pscustomobject]@{ Salles = $salles.Count; Postes = $postes; Regroupements = $regroupements; Groupes = $groupes }
}

# -------------------------------------------------------------------- GPO

function Get-BouclagePostes {
    # La tache du battement est une preference UTILISATEUR, et la GPO est liee
    # aux unites des POSTES : elle ne s'applique que si le bouclage est actif
    # pour ces postes, en mode Fusionner ou Remplacer. On le cherche dans les
    # GPO qui s'appliquent a l'unite de depart, puis, a defaut, dans celles de
    # quelques unites de salle ($Salles, les plus grandes d'abord) : un
    # bouclage pose par une GPO liee aux salles, plus bas, ne serait pas vu
    # autrement. Partiel : trouve sur une partie
    # seulement des salles regardees.
    param([string] $Base, [string[]] $Salles = @())
    $modes = @{}
    $chercher = {
        param([string] $Cible)
        foreach ($lien in (Get-GPInheritance -Target $Cible).InheritedGpoLinks) {
            if (-not $modes.ContainsKey($lien.GpoId)) {
                $modes[$lien.GpoId] = try {
                    (Get-GPRegistryValue -Guid $lien.GpoId -Key 'HKLM\Software\Policies\Microsoft\Windows\System' -ValueName 'UserPolicyMode' -ErrorAction Stop).Value
                } catch { $null }
            }
            if ($modes[$lien.GpoId] -in 1, 2) {
                return [pscustomobject]@{ Mode = $(if ($modes[$lien.GpoId] -eq 1) { 'Fusionner' } else { 'Remplacer' }); Gpo = $lien.DisplayName }
            }
        }
        return $null
    }
    $b = & $chercher $Base
    if ($b) { return [pscustomobject]@{ Mode = $b.Mode; Gpo = $b.Gpo; Partiel = $false; Vues = 0; Avec = 0 } }
    # Cinq salles au plus : la verification reste rapide.
    $vues = @($Salles | Select-Object -First 5)
    $premier = $null
    $avec = 0
    foreach ($s in $vues) {
        $r = & $chercher $s
        if ($r) { $avec++; if (-not $premier) { $premier = $r } }
    }
    if (-not $premier) { return $null }
    return [pscustomobject]@{ Mode = $premier.Mode; Gpo = $premier.Gpo; Partiel = ($avec -lt $vues.Count); Vues = $vues.Count; Avec = $avec }
}

function Get-EcartsSalles {
    # Salles des postes selon un choix d'unites, comparees a une liste
    # poste -> salle anterieure : celle d'une sauvegarde reprise. Un poste qui
    # changerait de nom de salle couperait son historique en deux, l'ancien
    # nom avant la reprise et le nouveau apres : la salle apparaitrait en
    # double dans le bilan de l'annee. Meme regle que l'export des salles.
    # Renommees : "ancien -> nouveau" et son nombre de postes.
    param([object[]] $Postes, [string] $Base, [string[]] $Exclusions, [bool] $Regrouper, [string[]] $Intactes, $Avant)
    $apres = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($p in $Postes) {
        $dn = "$($p.DistinguishedName)"
        if (-not $dn.EndsWith(",$Base", [StringComparison]::OrdinalIgnoreCase)) { continue }
        $unite = Get-UniteDePoste $dn
        if (-not $unite) { continue }
        $salle = Get-NomSalle $unite $Exclusions $Regrouper $Intactes
        if ($salle) { $apres[$p.Name] = $salle }
    }
    $renommees = [ordered]@{}
    $perdus = @()
    foreach ($poste in @($Avant.Keys)) {
        if (-not $apres.ContainsKey($poste)) { $perdus += $poste; continue }
        # A la casse pres : le rapport regroupe les salles par leur nom exact.
        if ($apres[$poste] -cne $Avant[$poste]) {
            $cle = '{0} -> {1}' -f $Avant[$poste], $apres[$poste]
            $renommees[$cle] = 1 + [int]$renommees[$cle]
        }
    }
    $nouveaux = @($apres.Keys | Where-Object { -not $Avant.ContainsKey($_) }).Count
    return [pscustomobject]@{ Renommees = $renommees; Perdus = $perdus; Nouveaux = $nouveaux; Postes = $apres.Count }
}

function Get-UnitesBloquees {
    # Unites mesurees qu'une GPO liee a l'unite de depart n'atteindra pas :
    # elles bloquent l'heritage, elles ou une unite entre elles et la base.
    # Leurs postes seraient muets, et la salle paraitrait vide.
    param([object[]] $Unites, [string] $Base, [string[]] $Exclusions, [bool] $Regrouper)
    $cache = @{}
    $bloquees = @()
    foreach ($u in $Unites) {
        if (-not (Get-NomSalle $u.Nom $Exclusions $Regrouper)) { continue }
        $dn = $u.Dn
        while ($dn -and $dn -ine $Base -and $dn.EndsWith(",$Base", [StringComparison]::OrdinalIgnoreCase)) {
            if (-not $cache.ContainsKey($dn)) { $cache[$dn] = (Get-GPInheritance -Target $dn).GpoInheritanceBlocked }
            if ($cache[$dn]) { $bloquees += $u; break }
            $dn = Get-Parent $dn
        }
    }
    return $bloquees
}

# ------------------------------------------------------ export des salles

function Enregistrer-Salles {
    param([string] $BaseDN, [string[]] $Exclusions, [bool] $Regrouper, [string[]] $Intactes = @())
    $reglages = [ordered]@{
        BaseDN     = $BaseDN
        Exclusions = @($Exclusions)
        Regrouper  = $Regrouper
        Intactes   = @($Intactes | Where-Object { $_ })
        Python     = $Python
        Date       = (Get-Date -Format 's')
    }
    [IO.File]::WriteAllText($ReglagesSalles, ($reglages | ConvertTo-Json), (New-Object Text.UTF8Encoding $false))
    "   OK   regles des salles enregistrees : $ReglagesSalles"
}

function Lancer-Export {
    # L'export tourne sous le compte systeme, comme la nuit : c'est le vrai
    # test, avec l'identite qui servira ensuite.
    $depart = Get-Date
    Start-ScheduledTask -TaskName $TacheExport
    $fin = $depart.AddMinutes(3)
    # Termine quand la tache a tourne depuis le depart et n'est plus en cours.
    do {
        Start-Sleep -Seconds 3
        $info = Get-ScheduledTaskInfo -TaskName $TacheExport
        $etat = (Get-ScheduledTask -TaskName $TacheExport).State
    } while (($etat -in 'Running', 'Queued' -or $info.LastRunTime -lt $depart.AddSeconds(-2)) -and (Get-Date) -lt $fin)
    $journal = Join-Path $DossierDonnees 'export-salles.log'
    if (Test-Path $journal) { Get-Content $journal -Tail 3 -Encoding UTF8 | ForEach-Object { "        $_" } }
    if ($info.LastTaskResult -ne 0) { throw "l'export des salles a echoue (code $($info.LastTaskResult)) : voir $journal" }
    '   OK   export des salles fait, sous le compte systeme'
}

# ----------------------------------------------------------------- rapports

function Get-Calendriers {
    # Calendriers scolaires disponibles : ceux recuperes chaque semaine par
    # maj-calendrier.py --auto (dossier de donnees, prioritaires), puis ceux
    # livres avec le code. Comme serveur\calendrier.py.
    $liste = @()
    foreach ($dossier in (Join-Path $DossierDonnees 'calendriers'), $DossierApp) {
        foreach ($f in @(Get-ChildItem $dossier -Filter 'calendrier*.json' -File -ErrorAction SilentlyContinue)) {
            try {
                $c = Get-Content $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
                $liste += [pscustomobject]@{
                    Annee = "$($c.annee_scolaire)"; Zone = "$($c.zone)"; Rentree = "$($c.rentree)"
                    Recupere = ($dossier -ne $DossierApp); Chemin = $f.FullName
                }
            } catch { }
        }
    }
    return $liste
}

function Get-AnneeCalendrier {
    # Annee dont le calendrier doit etre la : a partir du 15 aout, celle qui
    # commence ; avant, celle en cours. Comme la veille (serveur\veille.py).
    param([datetime] $Jour = (Get-Date))
    $debut = if ($Jour.Month -gt 8 -or ($Jour.Month -eq 8 -and $Jour.Day -ge 15)) { $Jour.Year } else { $Jour.Year - 1 }
    return '{0}-{1}' -f $debut, ($debut + 1)
}

function Get-AnneeScolaire {
    # D'aout a juillet, comme le classement du partage (envoyer_rapport.py).
    param([datetime] $Jour)
    $debut = if ($Jour.Month -ge 8) { $Jour.Year } else { $Jour.Year - 1 }
    return '{0}-{1}' -f $debut, ($debut + 1)
}

function Copier-RapportPourConsultation {
    param([string] $Chemin, [string] $Dossier, [Security.Principal.SecurityIdentifier] $Proprietaire)
    $source = Get-Item -LiteralPath $Chemin -Force
    if ($source.PSIsContainer -or ($source.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        $source.Name -notmatch '^occupation-.+\.(pdf|csv)$') {
        throw "Fichier de rapport non utilisable : $Chemin"
    }

    # Le fichier de destination recoit les droits de consultation, pas ceux
    # de l'archive. Le nom final ne devient visible qu'une fois la copie finie.
    $destination = Join-Path $Dossier $source.Name
    $existant = Get-Item -LiteralPath $destination -Force -ErrorAction SilentlyContinue
    if ($existant -and ($existant.PSIsContainer -or ($existant.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
        throw "Destination de rapport non utilisable : $destination"
    }
    $temporaire = Join-Path $Dossier ('.chronos-rapport-' + [guid]::NewGuid().ToString('N') + '.tmp')
    $entree = [IO.File]::OpenRead($source.FullName)
    try {
        # Poser le proprietaire des la creation : le lecteur ne doit jamais
        # pouvoir s'accorder l'ecriture en tant que proprietaire.
        $droits = [Security.AccessControl.FileSecurity]::new()
        $droits.SetOwner($Proprietaire)
        $droits.SetAccessRuleProtection($true, $false)
        $regles = [IO.Directory]::GetAccessControl($Dossier).GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])
        foreach ($regle in $regles) {
            if ($regle.InheritanceFlags -band [Security.AccessControl.InheritanceFlags]::ObjectInherit) {
                $droits.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new(
                    $regle.IdentityReference, $regle.FileSystemRights, $regle.AccessControlType))
            }
        }
        $sortie = [IO.FileStream]::new($temporaire, 'CreateNew', 'Write', 'None', 4096, 'None', $droits)
        try { $entree.CopyTo($sortie) } finally { $sortie.Dispose() }
        if ($existant) {
            # Un lecteur peut garder le PDF ouvert. Eviter de remplacer une
            # copie identique permet de la rouvrir sans fermer le lecteur.
            if ((Get-FileHash -LiteralPath $temporaire).Hash -eq (Get-FileHash -LiteralPath $destination).Hash) {
                return $destination
            }
            [IO.File]::Replace($temporaire, $destination, [System.Management.Automation.Language.NullString]::Value)
        } else {
            [IO.File]::Move($temporaire, $destination)
        }
        return $destination
    } finally {
        $entree.Dispose()
        Remove-Item -LiteralPath $temporaire -Force -ErrorAction SilentlyContinue
    }
}

function Get-Rapports {
    # Rapports deja produits, un par periode, avec leur type, leurs dates et
    # leur annee scolaire. L'interface compose le titre. Les fichiers
    # techniques (HTML, marques, journal) sont ignores.
    $parBase = @{}
    if (Test-Path -LiteralPath $DossierRapports -PathType Container) {
        foreach ($f in Get-ChildItem -LiteralPath $DossierRapports -File | Where-Object { $_.Name -match '^occupation-.+\.(pdf|csv)$' }) {
            $base = [IO.Path]::GetFileNameWithoutExtension($f.Name)
            if (-not $parBase.ContainsKey($base)) { $parBase[$base] = @{ Pdf = $null; Csv = $null } }
            $parBase[$base][$(if ($f.Extension -ieq '.pdf') { 'Pdf' } else { 'Csv' })] = $f.FullName
        }
    }
    $liste = foreach ($base in $parBase.Keys) {
        $jour = $null; $du = $null; $type = $null
        if ($base -match '^occupation-mois-(\d{4})-(\d{2})$') {
            $type = 'mois'; $jour = Get-Date -Year $Matches[1] -Month $Matches[2] -Day 1
        } elseif ($base -match '^occupation-annee-au-(\d{4})-(\d{2})-(\d{2})$') {
            # Le cumul "au J" couvre jusqu'a la veille de J.
            $type = 'cumul'; $jour = (Get-Date -Year $Matches[1] -Month $Matches[2] -Day $Matches[3]).AddDays(-1)
        } elseif ($base -match '^occupation-demande-(\d{4})-(\d{2})-(\d{2})-au-(\d{4})-(\d{2})-(\d{2})$') {
            $type = 'demande'
            $du = (Get-Date -Year $Matches[1] -Month $Matches[2] -Day $Matches[3]).Date
            $jour = Get-Date -Year $Matches[4] -Month $Matches[5] -Day $Matches[6]
        } elseif ($base -match '^occupation-periode-(\d{4})-(\d{2})-(\d{2})$') {
            $type = 'periode'; $jour = Get-Date -Year $Matches[1] -Month $Matches[2] -Day $Matches[3]
        }
        if (-not $jour) { continue }
        [pscustomobject]@{
            Base = $base; Type = $type; Annee = (Get-AnneeScolaire $jour); Du = $du; Jour = $jour.Date
            Pdf = $parBase[$base].Pdf; Csv = $parBase[$base].Csv
        }
    }
    return @($liste | Sort-Object Jour -Descending)
}

function Convertir-EtatTache {
    # Regle pure : ce que rend le service du planificateur, dans la forme que la
    # console attend, celle de Get-ScheduledTask et Get-ScheduledTaskInfo.
    param([string] $Nom, [int] $Etat, [datetime] $Dernier, [int] $Resultat)
    $etats = 'Unknown', 'Disabled', 'Queued', 'Ready', 'Running'
    [pscustomobject]@{
        Nom      = $Nom
        Etat     = $etats[$Etat]
        Derniere = $(if ($Dernier.Year -gt 2000) { $Dernier } else { $null })
        # Le service rend un entier signe ; la console lit les codes de Windows
        # en non signe, et la conversion directe d'un negatif echouerait.
        Resultat = [BitConverter]::ToUInt32([BitConverter]::GetBytes($Resultat), 0)
    }
}

function Get-EtatTaches {
    # Par le service du planificateur et non par Get-ScheduledTask : une tache
    # apres l'autre, les applets mettaient pres de cinq secondes a chaque
    # affichage de la page Etat, fenetre figee. $Dossier : pour les essais.
    param($Dossier)
    if (-not $Dossier) {
        $service = New-Object -ComObject Schedule.Service
        $service.Connect()
        $Dossier = $service.GetFolder('\')
    }
    foreach ($nom in $TacheCollecteur, $TacheExport, $TacheRapport, 'Chronos - veille', 'Chronos - depot des rapports', $TacheDemande, $TacheCalendrier, $TacheSauvegarde) {
        try { $tache = $Dossier.GetTask($nom) }
        catch [IO.FileNotFoundException] {
            [pscustomobject]@{ Nom = $nom; Etat = 'absente'; Derniere = $null; Resultat = $null }
            continue
        }
        Convertir-EtatTache $nom $tache.State $tache.LastRunTime $tache.LastTaskResult
    }
}

# ------------------------------------------- postes muets et sauvegarde

function Invoke-Python {
    # Lance un script du collecteur (dossier de l'application) et renvoie son
    # code, sa sortie et ses erreurs, lues en UTF-8. Par un processus plutot
    # que par & : sous PowerShell 5.1 en mode Stop, la premiere ligne ecrite
    # sur la sortie d'erreur arreterait tout.
    param([string] $Script, [string[]] $Arguments = @(), [int] $DelaiSecondes = 120)
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $Python
    $psi.Arguments = (@((Join-Path $DossierApp $Script)) + $Arguments | ForEach-Object { '"{0}"' -f $_ }) -join ' '
    $psi.WorkingDirectory = $DossierApp
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = New-Object Text.UTF8Encoding $false
    $psi.StandardErrorEncoding = New-Object Text.UTF8Encoding $false
    $psi.EnvironmentVariables['PYTHONIOENCODING'] = 'utf-8'
    $proc = [Diagnostics.Process]::Start($psi)
    # Les deux flux lus en meme temps : un flux plein bloquerait Python.
    $erreurs = $proc.StandardError.ReadToEndAsync()
    $sortie = $proc.StandardOutput.ReadToEndAsync()
    if (-not $proc.WaitForExit($DelaiSecondes * 1000)) {
        $proc.Kill()
        throw "$Script ne repond pas apres $DelaiSecondes secondes"
    }
    [pscustomobject]@{ Code = $proc.ExitCode; Sortie = $sortie.Result; Erreurs = $erreurs.Result }
}

function Get-EtatPostes {
    # Dernier signal de chaque poste des salles mesurees, lu dans la base par
    # serveur\postes.py, qui compte le silence en jours de classe : un
    # week-end ou des vacances ne font pas de faux muets.
    $r = Invoke-Python 'postes.py' @('--json') 60
    if ($r.Code -ne 0) { throw ("postes.py : {0}" -f "$($r.Erreurs)$($r.Sortie)".Trim()) }
    # Affectation d'abord : sous PowerShell 5.1, ConvertFrom-Json passe
    # directement dans un pipeline le traiterait comme un seul bloc.
    $etat = $r.Sortie | ConvertFrom-Json
    return $etat
}

function Get-EtatSauvegarde {
    # Derniere sauvegarde (sauvegarde.etat.json), derniere ligne de son
    # journal, et les sauvegardes gardees sur cette machine, la plus recente
    # d'abord. Le partage n'est pas parcouru : injoignable, il figerait la
    # console.
    $etat = $null
    $fichier = Join-Path $DossierDonnees 'sauvegarde.etat.json'
    if (Test-Path $fichier) { try { $etat = Get-Content $fichier -Raw -Encoding UTF8 | ConvertFrom-Json } catch { } }
    $journal = Join-Path $DossierDonnees 'sauvegarde.log'
    $derniere = if (Test-Path $journal) { Get-Content $journal -Tail 1 -Encoding UTF8 } else { $null }
    $locales = @(Get-ChildItem $DossierSauvegardes -Filter 'chronos-sauvegarde-*.zip' -File -ErrorAction SilentlyContinue |
                 Sort-Object Name -Descending)
    [pscustomobject]@{ Etat = $etat; DerniereLigne = $derniere; Locales = $locales }
}

function Stop-Collecteur {
    # Arrete le collecteur ET suspend sa tache, qui le relancerait dans les
    # cinq minutes : Start-Collecteur la reactive. Renvoie $true quand il ne
    # repond plus.
    Disable-ScheduledTask -TaskName $TacheCollecteur | Out-Null
    Stop-ScheduledTask -TaskName $TacheCollecteur -ErrorAction SilentlyContinue
    # La tache peut laisser son Python vivant. Identifier l'installation par
    # l'interpreteur ET le script, jamais par le seul nom collecteur.py.
    $scriptCollecteur = Join-Path $DossierApp 'collecteur.py'
    $cibles = @()
    $processus = @(Get-CimInstance Win32_Process -Filter "Name = 'python.exe'" -ErrorAction Stop)
    foreach ($candidat in $processus) {
        $role = Get-RoleProcessusCollecteur $candidat $Python $scriptCollecteur
        if ($role -eq 'Indetermine') {
            throw 'identite d un processus Python incertaine : aucun arret force, verifier le collecteur manuellement'
        }
        if ($role -eq 'Collecteur') { $cibles += $candidat }
    }
    foreach ($candidat in $cibles) {
        # Le PID peut avoir ete reutilise depuis l'inventaire. Relire l'identite
        # et la naissance ; ne jamais arreter sa nouvelle incarnation.
        $actuels = @(Get-CimInstance Win32_Process -Filter ("ProcessId = {0}" -f [int]$candidat.ProcessId) -ErrorAction Stop)
        if (-not $actuels.Count) { continue }
        if ($actuels.Count -ne 1 -or -not $candidat.CreationDate -or
            $actuels[0].CreationDate -ne $candidat.CreationDate -or
            (Get-RoleProcessusCollecteur $actuels[0] $Python $scriptCollecteur) -ne 'Collecteur') {
            throw 'identite du collecteur changee ou incomplete : arret force refuse, verifier manuellement'
        }
        try { Stop-Process -Id $candidat.ProcessId -Force -ErrorAction Stop }
        catch {
            # Le collecteur peut s'etre arrete seul entre la relecture et l'arret :
            # Stop-Process echoue alors (« Impossible de trouver
            # un processus associe a l'identificateur »). Un processus qui n'existe
            # plus est le resultat voulu ; tout autre echec reste une erreur.
            if (Get-Process -Id $candidat.ProcessId -ErrorAction SilentlyContinue) { throw }
        }
    }
    $limite = (Get-Date).AddSeconds(30)
    while ((Get-EtatCollecteur) -and (Get-Date) -lt $limite) { Start-Sleep -Seconds 1 }
    return -not (Get-EtatCollecteur)
}

function Start-Collecteur {
    # Reactive la tache du collecteur et le relance. Renvoie $true quand il
    # repond.
    Enable-ScheduledTask -TaskName $TacheCollecteur | Out-Null
    Start-ScheduledTask -TaskName $TacheCollecteur
    $limite = (Get-Date).AddSeconds(60)
    while (-not (Get-EtatCollecteur) -and (Get-Date) -lt $limite) { Start-Sleep -Seconds 2 }
    return [bool](Get-EtatCollecteur)
}
