#Requires -Version 5.1
<#
    Executant de l'installation guidee : fait, en arriere-plan et SANS JAMAIS
    POSER DE QUESTION, ce que l'assistant (outils\assistant-chronos.ps1) a fait
    choisir. Tout ce qu'il affiche part dans le fichier -Sortie, que
    l'assistant relit en continu pour le montrer.

        chronos-action.ps1 -Action <action> -Parametres <fichier.json> -Sortie <fichier.txt>

    Actions :
      Rsat          installe les outils d'annuaire et de strategies de groupe
      Installer     fiche du site, copie du site, collecteur, reglages, export
      Unites        enregistre les unites mesurees et relance l'export
      Export        relance l'export des salles, sans rien changer
      Gpo           NETLOGON, GPO des postes, liaisons choisies
      Restaurer     remplace la base par une sauvegarde, collecteur arrete
      Desinstaller  retire le serveur ; postes et donnees seulement si demandes

    Code de sortie : 0 si tout s'est bien passe, 1 sinon. Une ligne qui
    commence par "## " annonce une etape : l'assistant l'affiche en titre.
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)] [ValidateSet('Rsat', 'Installer', 'Unites', 'Export', 'Gpo', 'Restaurer', 'Desinstaller')] [string] $Action,
    [string] $Parametres,
    [Parameter(Mandatory)] [string] $Sortie
)

$ErrorActionPreference = 'Stop'
$ici = $PSScriptRoot
$projet = Split-Path $ici

# Ecriture partagee : l'assistant lit ce fichier pendant qu'on l'ecrit.
$flux = New-Object IO.StreamWriter((New-Object IO.FileStream($Sortie, [IO.FileMode]::Append, [IO.FileAccess]::Write,
                                     [IO.FileShare]::ReadWrite)), (New-Object Text.UTF8Encoding $false))
$flux.AutoFlush = $true

function Ecrire {
    # Tout ce qui sort des scripts appeles passe ici : texte, Write-Host
    # (flux d'information), erreurs non bloquantes, objets mis en forme.
    param($Objet)
    $texte = if ($Objet -is [string]) { $Objet }
             elseif ($Objet -is [Management.Automation.InformationRecord]) { "$Objet" }
             elseif ($Objet -is [Management.Automation.ErrorRecord]) { "   ERREUR  $($Objet.Exception.Message)" }
             else { ($Objet | Out-String).TrimEnd() }
    foreach ($ligne in ($texte -split "`r?`n")) { $flux.WriteLine($ligne) }
}

. (Join-Path $ici 'chronos-fonctions.ps1')

function Section { param([string] $T) "## $T" }
function Ok      { param([string] $T) "   OK   $T" }
function Info    { param([string] $T) "        $T" }
function Note    { param([string] $T) "   NOTE   $T" }

$p = if ($Parametres -and (Test-Path $Parametres)) { Get-Content $Parametres -Raw -Encoding UTF8 | ConvertFrom-Json } else { $null }

# ------------------------------------------------------------------ actions

$actions = @{}

$actions['Rsat'] = {
    $capacites = [ordered]@{
        ActiveDirectory = 'Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0'
        GroupPolicy     = 'Rsat.GroupPolicy.Management.Tools~~~~0.0.1.0'
    }
    # Numerotes : l'assistant montre l'etape, Windows Update ne donne pas
    # de pourcentage.
    $manquants = @($capacites.Keys | Where-Object { -not (Get-Module -ListAvailable -Name $_) })
    $numero = 0
    foreach ($m in $capacites.Keys) {
        if (Get-Module -ListAvailable -Name $m) { Ok "$m deja present"; continue }
        $numero++
        Section ("Outil {0} sur {1} : {2}, telecharge par Windows Update" -f $numero, $manquants.Count, $m)
        try {
            Add-WindowsCapability -Online -Name $capacites[$m] | Out-Null
        } catch {
            throw "installation impossible ($($_.Exception.Message)). Un serveur WSUS bloque souvent ce telechargement : autorisez les 'fonctionnalites a la demande' depuis Windows Update, ou installez les outils RSAT a la main."
        }
        Ok "$m installe"
    }
}

function Verifier-SiteLibre {
    # Le meme controle que l'assistant, juste avant de toucher a quoi que ce
    # soit : une console a pu etre ouverte entre-temps.
    $p = @(Get-ProcessusSite)
    if ($p) {
        throw ("{0} (processus {1}) tourne depuis {2}, que cette action remplace : fermez-la, puis relancez. Rien n'a ete modifie." -f
               $p[0].Nom, (@($p.Id) -join ', '), $DossierCopie)
    }
}

function Produire-CopieAssistant {
    # Seule la copie interne reservee a l'assistant peut etre recreee sans
    # marqueur : un setup s'extrait dans un nouveau dossier a chaque lancement.
    # Installer a deja verifie les processus et protege DossierChronos.
    param([string] $Projet)
    $racine = [IO.Path]::GetFullPath($DossierChronos).TrimEnd('\')
    $copie = [IO.Path]::GetFullPath($DossierCopie).TrimEnd('\')
    $attendue = Join-Path $racine 'site'
    $source = [IO.Path]::GetFullPath($Projet).TrimEnd('\')
    $comparaison = [StringComparison]::OrdinalIgnoreCase
    if (-not $copie.Equals($attendue, $comparaison) -or
        $copie.Equals($source, $comparaison) -or
        $copie.StartsWith($source + '\', $comparaison) -or
        $source.StartsWith($copie + '\', $comparaison)) {
        throw 'Copie de l''assistant inattendue : aucune suppression.'
    }
    $scriptCopie = Join-Path $source 'personnaliser.ps1'
    if (-not (Test-Path -LiteralPath $scriptCopie -PathType Leaf)) {
        throw 'Script de personnalisation introuvable : aucune suppression.'
    }
    $cheminFiche = [IO.Path]::GetFullPath($Fiche)
    if ($cheminFiche.StartsWith($copie + '\', $comparaison)) {
        throw 'La fiche de configuration ne doit pas etre dans la copie a remplacer.'
    }
    if ((Get-Item -LiteralPath $racine -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw 'Le dossier de l''assistant est un lien : aucune suppression.'
    }
    # Une livraison incomplete ne doit pas effacer la copie encore utilisable.
    [void](Get-FichiersSources $source)
    # Meme validation que le parcours manuel avant d'effacer la copie reservee.
    Valider-AdressesFiche (Import-PowerShellDataFile -LiteralPath $cheminFiche)
    if (Test-Path -LiteralPath $copie) {
        if (-not (Test-Path -LiteralPath $copie -PathType Container)) {
            throw 'La copie de l''assistant n''est pas un dossier : aucune suppression.'
        }
        # Recontrole tous les liens avant de supprimer cette seule destination.
        Verrouiller-DossierCode $copie
        Remove-Item -LiteralPath $copie -Recurse -Force
    }
    & $scriptCopie -Config $Fiche -Sortie $copie
}

$actions['Installer'] = {
    Verifier-SiteLibre
    Section 'Dossier du code'
    # Avant la copie du site et Python, qui y seront executes avec l'elevation.
    Verrouiller-DossierCode $DossierChronos
    Ok "$DossierChronos verrouille avant toute ecriture : proprietaire les administrateurs, lecture seule pour les utilisateurs"
    Section 'Dossier de donnees'
    # Protege des le depart : la fiche du site y porte le jeton.
    New-Item -ItemType Directory -Force -Path $DossierDonnees | Out-Null
    & icacls $DossierDonnees /inheritance:r /grant:r "*${SidSysteme}:(OI)(CI)F" "*${SidAdministrateurs}:(OI)(CI)F" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "icacls a echoue sur $DossierDonnees" }
    Ok "$DossierDonnees reserve au compte systeme et aux administrateurs"

    # Le jeton ne change pas d'une installation a l'autre : les postes portent
    # l'ancien jusqu'au rafraichissement de la GPO.
    $avant = Get-Precedents
    $jeton = $avant.Reglages['OCC_TOKEN']
    if ($jeton -notmatch '^[A-Za-z0-9_-]{16,}$') { $jeton = $avant.Fiche.Jeton }
    if ($jeton -notmatch '^[A-Za-z0-9_-]{16,}$') { $jeton = Nouveau-Jeton; Ok 'jeton genere' } else { Ok 'jeton existant conserve' }

    Section 'Fiche du site'
    $reponses = @{
        NomSite            = $p.NomSite
        DomaineFqdn        = $p.DomaineFqdn
        DomaineDn          = $p.DomaineDn
        IpDc               = $p.IpDc
        IpCollecteurPostes = $p.IpPostes
        IpCollecteurAdmin  = $p.IpAdmin
        CompteSshAdmin     = 'administrateur'
        CleSsh             = 'cle-chronos'
        Jeton              = $jeton
        MailDestinataire   = $p.Destinataires
        MailHierarchie     = "$($p.Hierarchie)"
        DomaineExpediteur  = $p.DomaineExpediteur
    }
    & (Join-Path $ici 'creer-fiche-site.ps1') -Sortie $Fiche -Reponses $reponses -Ecraser
    if (-not (Test-Path $Fiche)) { throw 'la fiche du site n''a pas ete ecrite' }

    Section 'Copie du site'
    Produire-CopieAssistant $projet
    if (-not (Test-Path (Join-Path $DossierCopie 'serveur\collecteur.py'))) { throw 'la copie du site n''a pas ete produite' }
    Info '(les deux rappels ci-dessus visent l''installation manuelle : les unites sont reglees par l''assistant)'

    Section 'Python portable'
    $archive = $null
    if (Test-Path $Python) {
        Ok "deja present : $Python"
    } else {
        # Une archive posee a cote du paquet sert pour un site sans Internet.
        $archive = Get-ChildItem $projet -Filter 'python-*-embed-amd64.zip' -File -ErrorAction SilentlyContinue |
                   Sort-Object Name -Descending | Select-Object -First 1 -ExpandProperty FullName
        if ($archive) {
            Ok "archive fournie : $archive"
        } elseif ($p.TelechargerPython) {
            # Dossier protege : l'archive sera extraite et executee sous le
            # compte systeme.
            $archive = Join-Path (New-DossierProtege 'Chronos-python') (Split-Path $UrlPython -Leaf)
            $telechargee = $archive
            Info "telechargement de $UrlPython"
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            Invoke-WebRequest -Uri $UrlPython -OutFile $archive -UseBasicParsing
            Ok 'telecharge ; sa signature sera verifiee par l''installeur'
        } else {
            throw "Python est absent et son telechargement n'a pas ete autorise. Deposez l'archive python-...-embed-amd64.zip de python.org a cote du paquet, ou autorisez le telechargement."
        }
    }

    Section 'Collecteur'
    $argsInstalleur = @{}
    if ($archive) { $argsInstalleur['ArchivePython'] = $archive }
    & (Join-Path $DossierCopie 'outils\installer-collecteur.ps1') @argsInstalleur
    $code = $LASTEXITCODE
    if ($telechargee) { Remove-Item (Split-Path $telechargee) -Recurse -Force -ErrorAction SilentlyContinue }
    if ($code -ne 0) { throw "l'installation du collecteur a echoue (code $code)" }

    if ($p.Reprise) {
        Section 'Reprise de la sauvegarde'
        # Machine refaite : la base, la liste des postes, les calendriers et
        # les reglages de la sauvegarde. Avant les reponses de l'assistant, qui
        # l'emportent : l'installateur les a revues. Le jeton reste le nouveau :
        # l'etape GPO le depose dans NETLOGON pour les postes.
        if (-not (Test-Path -LiteralPath $p.Reprise)) { throw "sauvegarde introuvable : $($p.Reprise)" }
        if (-not (Stop-Collecteur)) { throw 'le collecteur repond encore apres 30 secondes : reprise abandonnee' }
        try {
            $r = Invoke-Python 'sauvegarde.py' @('--restaurer', $p.Reprise, '--reglages')
            foreach ($l in ("$($r.Sortie)`n$($r.Erreurs)" -split "`r?`n")) { if ($l.Trim()) { Info $l.Trim() } }
            if ($r.Code -ne 0) { throw "reprise de la sauvegarde echouee (code $($r.Code)) : voir $DossierDonnees\sauvegarde.log" }
            [void](Initialiser-CleExport $Configuration)
            Ok 'mesures, liste des postes et reglages repris de la sauvegarde'
        } finally {
            if (Start-Collecteur) { Ok 'collecteur relance, il repond' }
            else { Info "le collecteur ne repond pas encore : voir $DossierDonnees\collecteur.log" }
        }
    }

    Section 'Reglages'
    # L'installeur garde une configuration existante : les reponses de ce
    # passage y sont reportees, pour qu'une reinstallation change vraiment les
    # reglages.
    Ecrire-Reglage 'OCC_NOM_SITE' $p.NomSite
    Ecrire-Reglage 'OCC_MAIL_RAPPORT' $p.Destinataires
    Ecrire-Reglage 'OCC_MAIL_EXPEDITEUR' "chronos@$($p.DomaineExpediteur)"
    Ecrire-Reglage 'OCC_MAIL_HIERARCHIE' "$($p.Hierarchie)"
    Ecrire-Reglage 'OCC_PARTAGE' "$($p.Partage)"
    Ecrire-Reglage 'OCC_ACADEMIE' "$($p.Academie)"
    # API d'administration (console tierce facultative) : la cle du site et
    # les adresses autorisees. Vides, elles retirent le reglage.
    Ecrire-Reglage 'OCC_TOKEN_ADMIN' "$($p.CleAdmin)"
    Ecrire-Reglage 'OCC_ADMIN_IPS' "$($p.AdminIps)"
    Ok "reglages reportes dans $Configuration"

    Section "API d'administration"
    # Le collecteur lit ses reglages au demarrage : il est reparti avant que la
    # cle soit ecrite, ou avec l'ancienne. Le relancer, seulement si elle change.
    $cleChangee = ("$($p.CleAdmin)" -ne "$($avant.Reglages['OCC_TOKEN_ADMIN'])") -or ("$($p.AdminIps)" -ne "$($avant.Reglages['OCC_ADMIN_IPS'])")
    $reglagesApi = Lire-Reglages $Configuration
    $portApi = if ($reglagesApi['OCC_PORT']) { [int] $reglagesApi['OCC_PORT'] } else { 8080 }
    $ipsApi = @(Split-IpsAdmin "$($p.AdminIps)")
    if ($p.CleAdmin -and $ipsApi.Count) {
        [void](Appliquer-RegleAdmin $portApi $ipsApi)
        Ok ("regle de pare-feu 'Chronos-API-Admin' : port {0}, depuis {1} seulement" -f $portApi, ($ipsApi -join ', '))
        Ok 'cle d''administration reportee dans chronos.env (jamais affichee ici)'
    } else {
        [void](Appliquer-RegleAdmin $portApi @())
        Info "API d'administration non activee : ni cle ni adresse de la console, aucune regle de pare-feu"
    }
    if ($cleChangee) {
        if (-not (Stop-Collecteur)) { Note 'le collecteur repond encore apres 30 secondes : relancez-le pour qu''il prenne la cle en compte' }
        if (Start-Collecteur) { Ok 'collecteur relance, il repond' }
        else { Note "le collecteur ne repond pas encore : voir $DossierDonnees\collecteur.log" }
    }

    Section 'Calendrier scolaire'
    # La tache lancee par l'installeur est partie avant que l'academie soit
    # reportee : on la relance, puis on attend son resultat pour le montrer.
    if ($p.Academie -and (Get-ScheduledTask -TaskName $TacheCalendrier -ErrorAction SilentlyContinue)) {
        $debut = Get-Date
        while ((Get-ScheduledTask -TaskName $TacheCalendrier).State -eq 'Running' -and ((Get-Date) - $debut).TotalSeconds -lt 30) { Start-Sleep -Seconds 1 }
        Start-ScheduledTask -TaskName $TacheCalendrier
        Start-Sleep -Seconds 2
        $debut = Get-Date
        while ((Get-ScheduledTask -TaskName $TacheCalendrier).State -eq 'Running' -and ((Get-Date) - $debut).TotalSeconds -lt 90) { Start-Sleep -Seconds 2 }
        $recuperes = @(Get-Calendriers | Where-Object { $_.Recupere } | Sort-Object Annee)
        if ($recuperes) {
            Ok ("calendriers de l'academie de {0} : {1}" -f $p.Academie, (($recuperes | ForEach-Object { "$($_.Annee) ($($_.Zone), rentree $($_.Rentree))" }) -join ', '))
        } else {
            Note ("aucun calendrier recupere pour l'academie de {0} : voir {1}. Nouvel essai chaque lundi ; d'ici la, le calendrier livre (zone A) sert." -f $p.Academie, (Join-Path $DossierDonnees 'calendrier.log'))
        }
    } else {
        Note "academie non choisie : pas de calendrier automatique"
    }

    Section 'Export des salles, sur cette machine'
    Enregistrer-Salles $p.BaseDN @($p.Exclusions) ([bool]$p.Regrouper) @($p.Intactes)
    foreach ($nomExport in 'export-salles-local.ps1', 'cle-export.ps1') {
        Copy-Item (Join-Path $DossierCopie ('ad\' + $nomExport)) $DossierApp -Force
    }
    $scriptExport = Join-Path $DossierApp 'export-salles-local.ps1'
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' `
        -Argument ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}"' -f $scriptExport)
    # Chaque nuit, et au demarrage : une machine eteinte a 23 h 30 ne garde pas
    # une liste perimee jusqu'au lendemain soir.
    $auDemarrage = New-ScheduledTaskTrigger -AtStartup
    $auDemarrage.Delay = 'PT5M'
    $principal = New-ScheduledTaskPrincipal -UserId $SidSysteme -LogonType ServiceAccount -RunLevel Highest
    $reglagesTache = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 30) `
        -MultipleInstances IgnoreNew -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    Register-ScheduledTask -TaskName $TacheExport -Action $action `
        -Trigger @((New-ScheduledTaskTrigger -Daily -At '23:30'), $auDemarrage) -Principal $principal `
        -Settings $reglagesTache -Force `
        -Description 'Export des salles (Chronos) : lit l''annuaire et remet la liste poste -> salle au collecteur.' | Out-Null
    Ok "tache '$TacheExport' : chaque nuit a 23 h 30 et au demarrage, compte systeme"
    Lancer-Export

    Section 'Rapport a la demande'
    # Le rapport ne sort en PDF que sous le compte du rapport (Edge refuse le
    # compte systeme et n'imprime rien depuis une console d'administrateur).
    # Personne ne connait son mot de passe, pas meme l'installeur une fois
    # termine : pour inscrire une seconde tache sous ce compte, on lui en
    # donne un nouveau, tire au hasard, et on reinscrit la tache mensuelle
    # avec, pour que les deux restent alignees.
    $compte = 'chronos-rapport'
    $utilisateur = "$env:COMPUTERNAME\$compte"
    if (-not (Get-LocalUser -Name $compte -ErrorAction SilentlyContinue)) { throw "compte $compte absent : l'installation du collecteur n'est pas allee au bout" }
    $octets = New-Object byte[] 24
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($octets)
    $motDePasse = [Convert]::ToBase64String($octets) + '-Aa1'
    Set-LocalUser -Name $compte -Password (ConvertTo-SecureString $motDePasse -AsPlainText -Force)
    $suspendue = (Get-ScheduledTask -TaskName $TacheRapport).State -eq 'Disabled'
    $xml = Export-ScheduledTask -TaskName $TacheRapport
    Register-ScheduledTask -TaskName $TacheRapport -Xml $xml -User $utilisateur -Password $motDePasse -Force | Out-Null
    if ($suspendue) { Disable-ScheduledTask -TaskName $TacheRapport | Out-Null }
    $actionDemande = New-ScheduledTaskAction -Execute $Python `
        -Argument ('"{0}"' -f (Join-Path $DossierApp 'demande_rapport.py')) -WorkingDirectory $DossierApp
    $reglagesDemande = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 30) `
        -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    Register-ScheduledTask -TaskName $TacheDemande -Action $actionDemande -User $utilisateur -Password $motDePasse `
        -RunLevel Limited -Settings $reglagesDemande -Force `
        -Description 'Rapport a la demande (Chronos), lance par la console : periode choisie, sous le compte du rapport.' | Out-Null
    $motDePasse = $null
    foreach ($nom in $TacheRapport, $TacheDemande) {
        if ((Get-ScheduledTask -TaskName $nom).Principal.LogonType -ne 'Password') { throw "tache '$nom' non inscrite avec le mot de passe du compte du rapport" }
    }
    Ok "tache '$TacheDemande' prete, sous '$compte' ; tache mensuelle reinscrite avec le meme mot de passe$(if ($suspendue) { ', et laissee suspendue' })"

    Section 'Icone Chronos sur le bureau'
    # Icone copiee sous un nom qui porte son empreinte : Windows garde les
    # icones en cache par chemin, et une icone changee au meme chemin restait
    # l'ancienne sur le bureau apres une mise a jour.
    $icone = Join-Path $DossierCopie 'outils\exe\chronos.ico'
    $empreinte = (Get-FileHash $icone -Algorithm SHA256).Hash.Substring(0, 8).ToLower()
    Get-ChildItem $DossierApp -Filter 'chronos-*.ico' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    $iconeBureau = Join-Path $DossierApp "chronos-$empreinte.ico"
    Copy-Item $icone $iconeBureau -Force
    $shell = New-Object -ComObject WScript.Shell
    $lien = $shell.CreateShortcut($Raccourci)
    $lien.TargetPath = Join-Path $env:SystemRoot 'System32\wscript.exe'
    $lien.Arguments = '"' + (Join-Path $DossierCopie 'outils\console-chronos.vbs') + '"'
    $lien.WorkingDirectory = Join-Path $DossierCopie 'outils'
    $lien.IconLocation = "$iconeBureau,0"
    $lien.Description = 'Chronos : etat de la collecte, reglages, unites mesurees, rapports'
    $lien.Save()
    # Le bureau est prevenu tout de suite, sans attendre une nouvelle session.
    try {
        Add-Type -Namespace Chronos -Name Coquille -MemberDefinition '[DllImport("shell32.dll")] public static extern void SHChangeNotify(int e, uint f, IntPtr a, IntPtr b);'
        [Chronos.Coquille]::SHChangeNotify(0x08000000, 0, [IntPtr]::Zero, [IntPtr]::Zero)
    } catch { }
    Ok "icone 'Chronos' posee sur le bureau commun : $Raccourci"
}

$actions['Unites'] = {
    Section 'Unites mesurees'
    Enregistrer-Salles $p.BaseDN @($p.Exclusions) ([bool]$p.Regrouper) @($p.Intactes)
    Section 'Export des salles'
    Lancer-Export
}

$actions['Export'] = {
    Section 'Export des salles'
    Lancer-Export
}

$actions['Gpo'] = {
    Import-Module ActiveDirectory, GroupPolicy
    $domaine = Get-ADDomain
    $pdc = $domaine.PDCEmulator

    Section 'Verification du deploiement existant'
    . (Join-Path $DossierCopie 'ad\protection-deploiement.ps1')
    $controle = Get-DeploiementChronosControle $domaine $NomGpo $DossierCopie
    # Preparer toutes les lectures avant la premiere ecriture dans le domaine.
    foreach ($f in 'heartbeat.ps1', 'lanceur.vbs') {
        [void](Get-FileHash -LiteralPath (Join-Path $DossierCopie "poste\$f") -ErrorAction Stop)
    }
    Section 'Scripts des postes dans NETLOGON'
    $netlogon = $controle.Netlogon
    New-Item -ItemType Directory -Force -Path $netlogon | Out-Null
    foreach ($f in 'heartbeat.ps1', 'lanceur.vbs') {
        $source = Join-Path $DossierCopie "poste\$f"
        Copy-Item $source $netlogon -Force
        if ((Get-FileHash (Join-Path $netlogon $f)).Hash -ne (Get-FileHash $source).Hash) { throw "copie de $f vers $netlogon : le fichier relu differe" }
    }
    Ok "heartbeat.ps1 et lanceur.vbs deposes et relus dans $netlogon"

    Section "GPO '$NomGpo'"
    & (Join-Path $DossierCopie 'ad\creer-gpo-chronos.ps1') | ForEach-Object { Info "$_" }
    Ok "GPO '$NomGpo' prete ; la tache des postes se retire d'elle-meme si la GPO disparait"

    if ($p.Lier) {
        Section 'Liaison'
        $deja = (Get-GPInheritance -Target $p.BaseDN).GpoLinks | Where-Object { $_.DisplayName -eq $NomGpo }
        if (-not $deja) { New-GPLink -Name $NomGpo -Target $p.BaseDN -LinkEnabled Yes | Out-Null }
        Ok "GPO liee a $($p.BaseDN)"
        if ($p.LierBloquees) {
            foreach ($dn in @($p.Bloquees)) {
                $deja = (Get-GPInheritance -Target $dn).GpoLinks | Where-Object { $_.DisplayName -eq $NomGpo }
                if (-not $deja) { New-GPLink -Name $NomGpo -Target $dn -LinkEnabled Yes | Out-Null }
                Ok "GPO liee aussi a $dn (heritage bloque)"
            }
        }
    } else {
        Info 'Aucune nouvelle liaison demandee. Les liaisons existantes sont conservees.'
        Info 'Si aucune liaison n''existe, liez la GPO a une seule salle et verifiez un poste avant d''elargir.'
    }
}

$actions['Desinstaller'] = {
    Verifier-SiteLibre
    # --- la GPO et NETLOGON, d'abord : tant que la GPO est la, les postes
    # continuent d'appeler un collecteur qui n'existera plus.
    Section 'GPO des postes'
    if (-not $p.RetirerPostes) {
        Info 'retrait du serveur uniquement : GPO, liaisons et NETLOGON conserves sans consultation du domaine.'
    } elseif (-not (Get-Module -ListAvailable GroupPolicy) -or -not (Get-Module -ListAvailable ActiveDirectory)) {
        Info 'outils d''annuaire absents : la GPO n''est pas retiree (a faire depuis la console GPMC).'
    } elseif (-not (Test-AdminDomaine)) {
        Info "ce compte n'administre pas le domaine : la GPO '$NomGpo' n'est pas retiree (a faire depuis la console GPMC)."
    } else {
        Import-Module ActiveDirectory, GroupPolicy
        $domaine = Get-ADDomain
        $pdc = $domaine.PDCEmulator
        . (Join-Path $ici '..\ad\protection-deploiement.ps1')
        $controle = Get-DeploiementChronosControle $domaine $NomGpo $projet
        $gpo = $controle.Gpo
        if (-not $gpo) {
            Info "pas de GPO '$NomGpo'"
        } else {
            $id = '{' + $gpo.Id.ToString().ToUpper() + '}'
            $racineGpo = '\\{0}\SYSVOL\{1}\Policies\{2}' -f $pdc, $domaine.DNSRoot, $id
            $xmlTaches = Join-Path $racineGpo 'User\Preferences\ScheduledTasks\ScheduledTasks.xml'
            $contenu = if (Test-Path $xmlTaches) { [IO.File]::ReadAllText($xmlTaches) } else { '' }
            if ($contenu -match 'removePolicy="1"' -or -not $contenu) {
                # La preference se retire d'elle-meme des postes quand la GPO
                # cesse de s'appliquer. Remove-GPO retire aussi ses liaisons.
                Remove-GPO -Guid $gpo.Id -Server $pdc -Confirm:$false
                Ok "GPO '$NomGpo' et ses liaisons supprimees : les postes retirent la tache a leur prochain rafraichissement"
            } else {
                # GPO creee avant l'option de retrait : la supprimer laisserait
                # la tache sur tous les postes, pour toujours. La preference
                # passe d'abord en "supprimer" ; la GPO reste, a retirer quand
                # les postes l'auront appliquee.
                $contenu = $contenu -replace 'image="\d"', 'image="3"' -replace 'action="R"', 'action="D"'
                [IO.File]::WriteAllText($xmlTaches, $contenu, (New-Object Text.UTF8Encoding $false))
                $objet = Get-ADObject -Server $pdc -Identity "CN=$id,CN=Policies,CN=System,$($domaine.DistinguishedName)" -Properties versionNumber
                $v = [int]$objet.versionNumber
                $nouvelle = [int](([int][math]::Floor($v / 65536) + 1) * 65536 + ($v -band 0xFFFF))
                Set-ADObject -Server $pdc -Identity $objet.DistinguishedName -Replace @{ versionNumber = $nouvelle }
                $gptIni = Join-Path $racineGpo 'GPT.INI'
                (Get-Content $gptIni) -replace '^Version=.*', "Version=$nouvelle" | Set-Content $gptIni -Encoding ASCII
                Info "ATTENTION : la GPO '$NomGpo' avait ete creee sans l'option de retrait automatique. Elle passe en"
                Info '"supprimer la tache" et reste en place : attendez que les postes l''aient appliquee (une semaine'
                Info 'de cours), puis relancez la desinstallation en cochant'
                Info '"Retirer aussi le deploiement des postes" pour supprimer la GPO.'
            }
        }
        # On retire le script du battement, mais on garde le lanceur tant que
        # des postes peuvent encore porter la tache : sans lui, wscript
        # afficherait une erreur a l'ecran des eleves.
        $netlogon = $controle.Netlogon
        if (Test-Path "$netlogon\heartbeat.ps1") {
            Remove-Item "$netlogon\heartbeat.ps1" -Force
            Ok "$netlogon\heartbeat.ps1 retire"
        }
        if (Test-Path $netlogon) { Info "$netlogon garde (lanceur seul, sans effet) : a supprimer dans une semaine." }
    }

    Section 'Rapport a la demande et icone du bureau'
    # Avant le collecteur : sa desinstallation supprime le compte du rapport,
    # sous lequel la tache a la demande est inscrite.
    if (Get-ScheduledTask -TaskName $TacheDemande -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $TacheDemande -Confirm:$false
        Ok "tache '$TacheDemande' retiree"
    } else { Info "pas de tache '$TacheDemande'" }
    if (Test-Path $Raccourci) { Remove-Item $Raccourci -Force; Ok "icone du bureau retiree" } else { Info 'pas d''icone sur le bureau' }

    Section 'Export des salles'
    if (Get-ScheduledTask -TaskName $TacheExport -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $TacheExport -Confirm:$false
        Ok "tache '$TacheExport' retiree"
    } else { Info "pas de tache '$TacheExport'" }

    Section 'Collecteur'
    $installeur = Join-Path $DossierCopie 'outils\installer-collecteur.ps1'
    if (-not (Test-Path $installeur)) { $installeur = Join-Path $ici 'installer-collecteur.ps1' }
    & $installeur -Desinstaller
    if ($LASTEXITCODE -ne 0) { throw "la desinstallation du collecteur a echoue (code $LASTEXITCODE)" }

    Section 'Code et Python'
    # Le collecteur arrete met un instant a rendre python.exe : sans cela, la
    # suppression echoue sur un fichier en cours d'utilisation.
    Get-Process -Name python* -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -and $_.Path.StartsWith($DossierChronos, [StringComparison]::OrdinalIgnoreCase) } |
        Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
    if (Test-Path $DossierChronos) { Remove-Item $DossierChronos -Recurse -Force; Ok "$DossierChronos supprime" }
    else { Info "pas de dossier $DossierChronos" }

    Section 'Donnees'
    if (-not (Test-Path $DossierDonnees)) {
        Info "pas de dossier $DossierDonnees"
    } elseif ($p.SupprimerDonnees) {
        Remove-Item $DossierDonnees -Recurse -Force
        Ok "$DossierDonnees supprime : base de mesures, rapports et configuration"
    } else {
        Info "$DossierDonnees conserve : base de mesures, rapports et configuration."
    }
    Info 'Restent a votre main : la reservation DHCP de la machine et son compte dans l''annuaire.'
}

$actions['Restaurer'] = {
    # La console a fait choisir l'archive et confirmer. serveur\sauvegarde.py
    # garde la base remplacee a cote : rien n'est detruit.
    $archive = "$($p.Fichier)"
    if (-not (Test-Path -LiteralPath $archive)) { throw "sauvegarde introuvable : $archive" }
    Info "sauvegarde choisie : $archive"
    Section 'Arret du collecteur'
    $erreurRestauration = $null
    $erreurRedemarrage = $null
    try {
        # sauvegarde.py refuse de restaurer tant que le collecteur repond.
        if (-not (Stop-Collecteur)) { throw 'le collecteur repond encore apres 30 secondes : restauration abandonnee, rien n''a change' }
        Ok 'collecteur arrete, sa tache suspendue le temps de la restauration'
        Section 'Restauration de la base'
        $r = Invoke-Python 'sauvegarde.py' @('--restaurer', $archive)
        foreach ($l in ("$($r.Sortie)`n$($r.Erreurs)" -split "`r?`n")) { if ($l.Trim()) { Info $l.Trim() } }
        if ($r.Code -ne 0) { throw "restauration echouee (code $($r.Code)) : voir $DossierDonnees\sauvegarde.log" }
        Ok 'base restauree'
    } catch {
        $erreurRestauration = $_
    } finally {
        # Toujours tenter la relance, mais ne pas laisser son erreur masquer
        # celle de restauration ni annoncer un succes sans reponse.
        Section 'Redemarrage du collecteur'
        try {
            if (-not (Start-Collecteur)) {
                throw "le collecteur ne repond pas apres une minute : voir $DossierDonnees\collecteur.log"
            }
            Ok 'collecteur relance, il repond'
        } catch {
            $erreurRedemarrage = $_
        }
    }
    if ($erreurRestauration) {
        if ($erreurRedemarrage) {
            throw ("{0} ; redemarrage du collecteur egalement en echec : {1}" -f
                $erreurRestauration.Exception.Message, $erreurRedemarrage.Exception.Message)
        }
        throw $erreurRestauration
    }
    if ($erreurRedemarrage) {
        throw ("redemarrage du collecteur non confirme : {0}" -f $erreurRedemarrage.Exception.Message)
    }
}

# ------------------------------------------------------------------ deroule

$code = 0
try {
    Ecrire ("Chronos - {0} ({1})" -f $Action, (Get-Date -Format 'dd/MM/yyyy HH:mm:ss'))
    & $actions[$Action] *>&1 | ForEach-Object { Ecrire $_ }
    Ecrire '## Termine'
} catch {
    Ecrire ("ECHEC : {0}" -f $_.Exception.Message)
    $code = 1
} finally {
    $flux.Close()
    # Les parametres portent les reponses de l'installation : on ne les laisse
    # pas trainer dans le dossier temporaire.
    if ($Parametres -and (Test-Path $Parametres)) { Remove-Item $Parametres -Force -ErrorAction SilentlyContinue }
}
exit $code
