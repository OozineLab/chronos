#Requires -Version 5.1
<#
    Console Chronos : ce qu'ouvre l'icône « Chronos » du bureau de la VM,
    posée par l'installation (outils\console-chronos.vbs la lance en
    administrateur, sans fenêtre de console).

    Cinq pages :
      - État : collecte, postes, tâches, calendrier, sauvegarde de la base
        (et sa restauration), rapports ;
      - Postes : les postes muets, qui n'émettent plus depuis quelques jours
        de classe, par poste ou par salle ;
      - Réglages : établissement, destinataires, expéditeur, partage,
        classement ; pris en compte au rapport suivant, sans redémarrer ;
      - Unités mesurées : le même choix que l'installation, puis l'export ;
      - Rapports : ceux déjà faits, classés par année scolaire, et un
        rapport à la demande sur une période choisie.

    Tourne depuis la copie du site (C:\Chronos\site\outils). Tout ce qui
    modifie la machine passe par outils\chronos-action.ps1, en arrière-plan.

    Fichier en UTF-8 AVEC BOM, comme l'assistant : ses textes sont accentués.
#>

[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$ici = $PSScriptRoot
$projet = Split-Path $ici
. (Join-Path $ici 'chronos-fonctions.ps1')
$executant = Join-Path $ici 'chronos-action.ps1'

# Version : fichier VERSION à la racine du paquet (numéro, puis commit), lu
# comme par les autres outils. Depuis le dépôt, le commit vient de git.
$Version = 'inconnue'
$fichierVersion = Join-Path $projet 'VERSION'
if (Test-Path $fichierVersion) { $Version = ((Get-Content $fichierVersion -TotalCount 2) -join ' ').Trim() }
if (($Version -split ' ').Count -lt 2 -and (Test-Path (Join-Path $projet '.git'))) {
    try { $Version += ' ' + (& git -C $projet rev-parse --short HEAD 2>$null) } catch { }
}

# Un seul compte rendu pour la console, complété à chaque ouverture.
$script:compteRendu = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'chronos-console.txt'
. (Join-Path $ici 'chronos-interface.ps1')
Journal ("--- console Chronos, {0}, sur {1} par {2}" -f $Version, $env:COMPUTERNAME, [Security.Principal.WindowsIdentity]::GetCurrent().Name)

trap {
    Erreur $_
    exit 1
}

$admin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()
         ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) {
    [void][Windows.Forms.MessageBox]::Show("La console Chronos demande les droits d'administrateur : ouvrez-la par l'icône « Chronos » du bureau.", 'Chronos', 'OK', 'Warning')
    exit 1
}
if (-not (Test-Path $Configuration)) {
    [void][Windows.Forms.MessageBox]::Show("Chronos n'est pas installé sur cette machine ($Configuration introuvable).", 'Chronos', 'OK', 'Warning')
    exit 1
}

$script:etat = @{ Domaine = $null; Postes = $null; Unites = $null; Base = $null; Deja = @{} }
$reglages0 = Lire-Reglages $Configuration
# Le producteur lit le même réglage et ses chemins relatifs partent du dossier de l'application.
$rapportsConfigures = if (Test-Path Env:OCC_RAPPORTS) { $env:OCC_RAPPORTS } else { $reglages0['OCC_RAPPORTS'] }
if ($rapportsConfigures) {
    $DossierRapports = if ([IO.Path]::IsPathRooted($rapportsConfigures)) { [IO.Path]::GetFullPath($rapportsConfigures) }
                      else { [IO.Path]::GetFullPath((Join-Path $DossierApp $rapportsConfigures)) }
}
$nomSite = if ($reglages0['OCC_NOM_SITE']) { $reglages0['OCC_NOM_SITE'] } else { 'console' }

$fenetre = Nouvelle-Fenetre "Chronos - console ($(Numero-Version $Version))" $nomSite $Version
$form = $fenetre.Fenetre
# Plus haute que l'assistant : l'en-tête de page s'ajoute au-dessus des pages.
$form.ClientSize = Taille 1000 760
$form.MinimumSize = $form.Size
# Conteneur des pages : de simples panneaux, un seul visible, choisis depuis
# le bandeau (Choisir-Page). Un contrôle d'onglets garderait un cadre clair,
# impossible à assombrir.
$onglets = New-Object Windows.Forms.Panel
# Taille de conception avant les pages : les ancres s'y mesurent.
$onglets.Dock = 'Fill'; $onglets.Size = Taille 770 680
$script:pageActive = $null
# En-tête de page : titre, et une ligne qui résume (en couleur pour l'état).
$entete = New-Object Windows.Forms.Panel
$entete.Dock = 'Top'; $entete.Size = Taille 770 78; $entete.BackColor = $fond
$lblTitrePage = Etiquette $entete '' 24 14 720 34
$lblTitrePage.Font = $policeTitre; $lblTitrePage.ForeColor = $texteClair
$lblResumePage = Etiquette $entete '' 26 50 720 22
$lblResumePage.Anchor = 'Top, Left, Right'
# Ordre d'ajout : ce qui remplit d'abord, les bords ensuite.
$form.Controls.Add($onglets)
$form.Controls.Add($entete)
$form.Controls.Add($fenetre.Bandeau)

function Nouvel-Onglet {
    param([string] $Titre)
    $o = New-Object Windows.Forms.Panel
    $o.Dock = 'Fill'; $o.Visible = $false; $o.AutoScroll = $true
    $o.Size = Taille 770 680
    $o.BackColor = $fond
    $onglets.Controls.Add($o)
    return $o
}

function Maj-Boutons {
    foreach ($b in $btnExport, $btnUniEnregistrer, $btnGenerer, $btnFermerJournal) { if ($b) { $b.Enabled = -not $script:enCours -and -not $script:demandeEnCours } }
}

# ====================================================================== état

$oEtat = Nouvel-Onglet 'État'
$lstEtat = Nouvelle-ListeControles $oEtat 16 12 730 552
$btnActualiser = Bouton $oEtat 'Actualiser' 16 576 120 34
$btnExport = Bouton $oEtat 'Relancer l''export des salles' 146 576 220 34
$btnDirect = Bouton $oEtat 'Salles en direct' 376 576 170 34
$btnJournalCollecteur = Bouton $oEtat 'Journal du collecteur' 556 576 190 34
$lblEtatStatut = Etiquette $oEtat '' 16 616 730 24 -Gras
# Journal d'une opération (export relancé, restauration) : une carte sous la
# liste, qui se raccourcit le temps de la lire. Posé par-dessus, il masquait
# le bas de la liste.
$journalEtat = Nouveau-Cadre $oEtat 'Journal de l''opération' 16 392 730 172
$journalEtat.Cadre.Visible = $false
$txtEtat = Zone-Texte $journalEtat.Contenu 10 8 710 130 -Mono
$txtEtat.BorderStyle = 'None'; $txtEtat.BackColor = $fondCarte
$txtEtat.Anchor = 'Top, Bottom, Left, Right'
$btnFermerJournal = Bouton $journalEtat.Cadre 'Fermer' 640 0 90 24
$btnFermerJournal.Anchor = 'Top, Right'
$btnFermerJournal.BringToFront()
$script:resumeEtat = @{ Texte = ''; Couleur = $texteGris }

# Noms des tâches : ceux de Windows, sans accents ; ceux affichés, avec.
$nomsTaches = @{
    'collecteur' = 'collecteur'; 'export des salles' = 'export des salles'; 'rapport mensuel' = 'rapport mensuel'
    'veille' = 'veille'; 'depot des rapports' = 'dépôt des rapports'; 'rapport a la demande' = 'rapport à la demande'
    'calendrier' = 'calendrier'; 'sauvegarde' = 'sauvegarde'
}

function Ligne-Etat {
    param([string] $Nom, [string] $Etat, [string] $Detail, [string] $Bouton, [scriptblock] $Action, [object] $Donnee)
    $script:bilanEtat[$Etat]++
    [void](Ajouter-Controle $lstEtat $Nom $Etat $Detail $Bouton $Action $Donnee)
}

function Derniere-Ligne {
    # Dernière ligne d'un journal qui répond au motif, sans son horodatage.
    param([string] $Fichier, [string] $Motif = '\S')
    if (-not (Test-Path $Fichier)) { return $null }
    $l = @(Get-Content $Fichier -Tail 300 -Encoding UTF8 | Where-Object { $_ -match $Motif }) | Select-Object -Last 1
    if (-not $l) { return $null }
    return ($l -replace '^\d{4}-\d{2}-\d{2}[ T][\d:,.]+\s+((INFO|WARNING|ERROR)\s+)?', '').Trim()
}

function Expliquer-Code {
    # Le code de fin d'une tâche, en clair, avec ce qu'il faut faire. Renvoie
    # l'état de la ligne, le texte, et le journal où lire la suite (ou rien).
    param($Tache)
    $code = [uint32]$Tache.Resultat
    $journalRapport = Join-Path $DossierRapports 'rapport.log'
    # Codes de Windows, communs à toutes les tâches.
    switch ($code) {
        { $_ -in 2147942402, 2147942403 } {
            return @{ Etat = 'ECHEC'; Texte = 'Python ou le script de la tâche est introuvable. Relancez l''assistant d''installation (« Mettre à jour »).' } }
        2147943785 {
            return @{ Etat = 'ECHEC'; Texte = ('Windows a refusé d''ouvrir la session du compte de la tâche : une GPO lui retire sans doute le droit ' +
                '« Ouvrir une session en tant que tâche ». Rendez-lui ce droit, puis relancez l''assistant (« Mettre à jour »).') } }
        2147942405 {
            return @{ Etat = 'ECHEC'; Texte = 'Accès refusé au compte de la tâche. Relancez l''assistant d''installation (« Mettre à jour »).' } }
        { $_ -in 267014, 3221225786 } {
            return @{ Etat = 'INFO'; Texte = 'Arrêtée avant la fin (à la main, ou par un arrêt de la machine) : elle repartira à son heure.' } }
    }
    switch ($Tache.Nom) {
        'Chronos - veille' {
            # Code 1 : la veille a vu une anomalie, et prévenu les destinataires.
            # Son diagnostic, relancé ici sans rien envoyer, dit si elle dure.
            $diag = $null
            try {
                $r = Invoke-Python 'veille.py' @('--essai') 60
                $diag = @("$($r.Sortie)" -split "`r?`n" | Where-Object { $_.Trim() })[0]
            } catch { }
            if ($diag -match '^Tout va bien') {
                return @{ Etat = 'OK'; Texte = 'Elle avait signalé une anomalie ; tout va bien maintenant.'; Journal = $journalRapport } }
            $conseil = if ($diag -match 'Aucun poste actif') {
                    ('Tant que la GPO n''est liée qu''à quelques salles, c''est attendu : il suffit qu''elles soient vides. ' +
                     'Une fois la GPO étendue, cette alerte signalera une vraie panne (postes éteints, GPO, pare-feu).') }
                elseif ($diag -match 'ne répond pas') { 'Il redémarre seul dans les cinq minutes ; sinon, bouton « Journal du collecteur ».' }
                elseif ($diag -match 'mapping') { 'Relancez l''export des salles.' }
                else { '' }
            $texte = if ($diag) { "Anomalie signalée par courriel : $diag $conseil" } else { 'Anomalie signalée par courriel : voir le journal.' }
            return @{ Etat = 'ATTENTION'; Texte = $texte.Trim(); Journal = $journalRapport }
        }
        { $_ -in $TacheRapport, 'Chronos - depot des rapports' } {
            # Code 1 : un envoi ou un dépôt n'a pas abouti.
            $l = Derniere-Ligne $journalRapport '(ERROR|WARNING)'
            $conseil = if ($l -match 'partage|d[ée]p[ôo]t|smbclient|\\\\') { 'Partage : le compte ordinateur de la VM doit pouvoir y écrire.' }
                elseif ($l -match 'courriel|SMTP|smtp|expéditeur|destinataire') { 'Courriel : vérifiez le domaine de l''expéditeur (page Réglages).' }
                else { '' }
            return @{ Etat = 'ATTENTION'; Texte = ('Envoi ou dépôt incomplet : {0} {1}' -f $(if ($l) { $l } else { 'voir le journal.' }), $conseil).Trim(); Journal = $journalRapport }
        }
        $TacheDemande {
            $message = $null
            $fichier = Join-Path $DossierRapports 'demande-rapport.resultat.json'
            if (Test-Path $fichier) { try { $message = (Get-Content $fichier -Raw -Encoding UTF8 | ConvertFrom-Json).message } catch { } }
            return @{ Etat = 'ATTENTION'; Texte = ('Le dernier rapport demandé a échoué : {0}' -f $(if ($message) { $message } else { 'voir le journal.' })); Journal = $journalRapport }
        }
        $TacheCalendrier {
            if ($code -eq 2) { return @{ Etat = 'ATTENTION'; Texte = 'Académie non réglée : choisissez-la page Réglages, pour que le calendrier se récupère seul.' } }
            $l = Derniere-Ligne (Join-Path $DossierDonnees 'calendrier.log')
            return @{ Etat = 'ATTENTION'; Texte = ('Calendrier de l''année en cours non récupéré : {0} Vérifiez l''accès à Internet de la VM (proxy ?).' -f $(if ($l) { "$l." } else { '' })).Trim()
                      Journal = (Join-Path $DossierDonnees 'calendrier.log') }
        }
        $TacheExport {
            $l = Derniere-Ligne (Join-Path $DossierDonnees 'export-salles.log')
            return @{ Etat = 'ECHEC'; Texte = ('Export en échec : {0} Relancez l''export des salles ; s''il échoue encore, voir son journal.' -f $(if ($l) { "$l." } else { '' })).Trim()
                      Journal = (Join-Path $DossierDonnees 'export-salles.log') }
        }
        $TacheSauvegarde {
            if ($code -eq 2) { return @{ Etat = 'ATTENTION'; Texte = 'Sauvegarde faite sur cette machine, mais pas sur le partage : le compte ordinateur de la VM doit pouvoir y écrire.'; Journal = (Join-Path $DossierDonnees 'sauvegarde.log') } }
            $l = Derniere-Ligne (Join-Path $DossierDonnees 'sauvegarde.log') 'ECHEC'
            return @{ Etat = 'ECHEC'; Texte = ('Sauvegarde en échec : {0}' -f $(if ($l) { $l } else { 'voir le journal.' })); Journal = (Join-Path $DossierDonnees 'sauvegarde.log') }
        }
        $TacheCollecteur {
            return @{ Etat = 'ECHEC'; Texte = 'Le collecteur s''est arrêté en erreur. Il redémarre seul dans les cinq minutes ; sinon, voir son journal.'; Journal = (Join-Path $DossierDonnees 'collecteur.log') }
        }
    }
    return @{ Etat = 'ATTENTION'; Texte = ('Terminée avec le code {0} (0x{0:X8}).' -f $code) }
}

function Date-Courte {
    # 'AAAA-MM-JJ' (base, JSON) vers 'JJ/MM/AAAA' ; rien : « jamais ».
    param([string] $Iso)
    if (-not $Iso) { return 'jamais' }
    try { return ([datetime]::ParseExact($Iso.Substring(0, 10), 'yyyy-MM-dd', $null)).ToString('dd/MM/yyyy') } catch { return $Iso }
}

function Get-SallesMuettes {
    # Salles où aucune session n'a jamais été vue : inutilisées depuis la mise
    # en service, ou GPO pas liée à leur unité. Comme serveur\postes.py.
    param($Postes)
    @($Postes | Group-Object salle | Where-Object { -not ($_.Group | Where-Object { -not $_.jamais }) } |
      ForEach-Object { $_.Name } | Sort-Object)
}

function Maj-Etat {
    $script:bilanEtat = @{ OK = 0; CORRIGER = 0; ATTENTION = 0; ECHEC = 0; INFO = 0 }
    $s = $null
    $lstEtat.SuspendLayout()
    try {
        Vider-ListeControles $lstEtat
        $r = Lire-Reglages $Configuration
        $s = Get-EtatCollecteur
        Ajouter-Groupe $lstEtat 'Collecte'
        if ($s) {
            Ligne-Etat 'Collecteur' 'OK' 'répond'
            if ([int]$s.postes_mappes -gt 0) { Ligne-Etat 'Postes connus' 'INFO' "$($s.postes_mappes) postes des unités mesurées, d'après le dernier export" }
            else { Ligne-Etat 'Postes connus' 'ATTENTION' 'aucun : relancez l''export des salles' }
            Ligne-Etat 'Signaux mémorisés' 'INFO' ('{0} poste(s) en mémoire ; voir Salles en direct pour l''état courant' -f $s.battements)
        } else {
            Ligne-Etat 'Collecteur' 'ECHEC' 'ne répond pas : voir son journal'
        }
        $journalExport = Join-Path $DossierDonnees 'export-salles.log'
        if (Test-Path $journalExport) {
            $derniere = Get-Content $journalExport -Tail 1 -Encoding UTF8
            Ligne-Etat 'Dernier export des salles' $(if ($derniere -match 'ECHEC') { 'ECHEC' } else { 'OK' }) $derniere
        } else {
            Ligne-Etat 'Dernier export des salles' 'ATTENTION' 'jamais fait : relancez l''export des salles'
        }
        # Postes muets : une salle entière muette est à régler (GPO non
        # liée ?) ; quelques postes éteints, eux, sont le quotidien.
        try {
            $script:postesLus = Get-EtatPostes
            $tous = @($script:postesLus.postes)
            $seuil = [int]$nbMuets.Value
            $muets = @($tous | Where-Object { [int]$_.jours_muet -ge $seuil })
            $sallesMuettes = @(Get-SallesMuettes $tous)
            $voir = { try { $script:filtreSalle = $null; Choisir-Page $oPostes } catch { Erreur $_ } }
            $voirSalles = { try { $radParSalle.Checked = $true; Choisir-Page $oPostes } catch { Erreur $_ } }
            if (-not $tous.Count) {
                Ligne-Etat 'Postes muets' 'INFO' 'aucun poste connu pour l''instant'
            } elseif ($sallesMuettes.Count) {
                # Les cinq premières seulement : la liste complète est page Postes.
                $noms = ($sallesMuettes | Select-Object -First 5) -join ', '
                if ($sallesMuettes.Count -gt 5) { $noms += ' et {0} autre(s)' -f ($sallesMuettes.Count - 5) }
                Ligne-Etat 'Postes muets' 'ATTENTION' ('{0} salle(s) où aucune session n''a jamais été vue ({1}) : inutilisées depuis la mise en service, ou GPO pas liée à leur unité' -f
                    $sallesMuettes.Count, $noms) 'Voir' $voirSalles
            } elseif ($muets.Count) {
                Ligne-Etat 'Postes muets' 'INFO' ('{0} poste(s) sur {1} sans session depuis au moins {2} jour(s) de classe : inutilisés, ou éteints, débranchés, sans GPO' -f $muets.Count, $tous.Count, $seuil) 'Voir' $voir
            } else {
                Ligne-Etat 'Postes muets' 'OK' ('aucun sur {0} : tous ont émis dans les {1} dernier(s) jour(s) de classe' -f $tous.Count, $seuil)
            }
        } catch {
            Ligne-Etat 'Postes muets' 'ATTENTION' ('lecture impossible : {0}' -f $_.Exception.Message)
        }

        Ajouter-Groupe $lstEtat 'Tâches planifiées'
        foreach ($t in Get-EtatTaches) {
            $court = $t.Nom -replace '^Chronos - ', ''
            $nom = 'Tâche « {0} »' -f $(if ($nomsTaches[$court]) { $nomsTaches[$court] } else { $court })
            $quand = if ($t.Derniere) { 'dernier lancement {0:dd/MM/yyyy HH:mm}' -f $t.Derniere } else { 'jamais lancée' }
            # Codes de fin : 0 réussite, 267009 en cours, 267011 jamais lancée ;
            # 2 pour le rapport à la demande : période sans mesure, pas une panne.
            if ($t.Etat -eq 'absente') { Ligne-Etat $nom 'ECHEC' 'absente : relancez l''assistant d''installation (« Mettre à jour »)' }
            elseif ($t.Etat -eq 'Disabled') { Ligne-Etat $nom 'ATTENTION' "suspendue ; $quand" }
            elseif ($t.Etat -eq 'Running') { Ligne-Etat $nom 'OK' "en cours ; $quand" }
            elseif (-not $t.Derniere -or $t.Resultat -in 0, 267009, 267011) { Ligne-Etat $nom 'OK' "prête ; $quand" }
            elseif ($t.Nom -eq $TacheDemande -and $t.Resultat -eq 2) { Ligne-Etat $nom 'OK' "prête ; $quand, sur une période sans mesure" }
            else {
                # Un code de fin brut ne dit rien : son explication, et le
                # journal qui en dit plus.
                $x = Expliquer-Code $t
                $ouvrir = { param($s) try { Start-Process notepad.exe $s.Tag } catch { Erreur $_ } }
                if ($x.Journal) { Ligne-Etat $nom $x.Etat ('{0}. {1}' -f $quand, $x.Texte) 'Journal' $ouvrir $x.Journal }
                else { Ligne-Etat $nom $x.Etat ('{0}. {1}' -f $quand, $x.Texte) }
            }
        }

        Ajouter-Groupe $lstEtat 'Calendrier scolaire'
        $academie = "$($r['OCC_ACADEMIE'])"
        $voulue = Get-AnneeCalendrier
        $calendriers = @(Get-Calendriers)
        $annees = @($calendriers | ForEach-Object { $_.Annee } | Sort-Object -Unique)
        $cal = $calendriers | Where-Object { $_.Annee -eq $voulue } | Sort-Object { -not $_.Recupere } | Select-Object -First 1
        if (-not $cal) {
            Ligne-Etat "Calendrier $voulue" 'ECHEC' "absent : ses vacances compteraient comme des jours de classe. Voir $DossierDonnees\calendrier.log."
        } else {
            $origine = if ($cal.Recupere) { "récupéré pour l'académie de $academie" } else { 'livré avec Chronos (zone A)' }
            $rentree = try { ([datetime]$cal.Rentree).ToString('dd/MM/yyyy') } catch { $cal.Rentree }
            Ligne-Etat "Calendrier $voulue" 'OK' ('{0}, rentrée le {1} ; {2}. Disponibles : {3}.' -f $cal.Zone, $rentree, $origine, ($annees -join ', '))
        }
        if (-not $academie) {
            Ligne-Etat 'Académie' 'ATTENTION' 'non réglée (page Réglages) : le calendrier de l''année suivante ne sera pas récupéré'
        }

        Ajouter-Groupe $lstEtat 'Sauvegarde de la base'
        $sv = Get-EtatSauvegarde
        $e = $sv.Etat
        $sauvegarder = { try { Lancer-Sauvegarde } catch { Erreur $_ } }
        if ($sv.DerniereLigne -match '^\S+ \S+\s+ECHEC : (.*)$') {
            Ligne-Etat 'Dernière sauvegarde' 'ECHEC' ("échec : {0} (journal : $DossierDonnees\sauvegarde.log)" -f $Matches[1]) 'Sauvegarder' $sauvegarder
        } elseif (-not $e) {
            Ligne-Etat 'Dernière sauvegarde' 'ATTENTION' 'aucune pour l''instant : la première a lieu cette nuit à 2 h 30' 'Sauvegarder' $sauvegarder
        } else {
            $quand = [datetime]::Parse("$($e.horodatage)", [Globalization.CultureInfo]::InvariantCulture)
            $texte = 'le {0}, {1} postes' -f $quand.ToString('dd/MM/yyyy à HH:mm'), $e.postes
            if ($e.erreur_partage) {
                Ligne-Etat 'Dernière sauvegarde' 'ATTENTION' ('{0}, sur cette machine seulement : {1}' -f $texte, $e.erreur_partage) 'Sauvegarder' $sauvegarder
            } elseif (((Get-Date) - $quand).TotalHours -gt 48) {
                Ligne-Etat 'Dernière sauvegarde' 'ATTENTION' ('{0} : plus rien depuis, la tâche de sauvegarde tourne-t-elle ?' -f $texte) 'Sauvegarder' $sauvegarder
            } else {
                $ou = if ($e.partage) { 'sur cette machine et sur le partage' } else { 'sur cette machine (pas de partage réglé)' }
                Ligne-Etat 'Dernière sauvegarde' 'OK' ('{0} ; {1}' -f $texte, $ou) 'Sauvegarder' $sauvegarder
            }
        }
        $detail = if ($sv.Locales.Count) {
            '{0} sauvegarde(s) sur cette machine, la plus récente du {1}' -f $sv.Locales.Count, (Date-Courte ($sv.Locales[0].Name -replace '^chronos-sauvegarde-|\.zip$', ''))
        } else { 'aucune sauvegarde sur cette machine pour l''instant' }
        if ($r['OCC_PARTAGE']) { $detail += ' ; celles du partage : ' + (Join-Path $r['OCC_PARTAGE'] 'sauvegardes') }
        Ligne-Etat 'Restaurer une sauvegarde' 'INFO' $detail 'Restaurer…' { try { Choisir-Restauration } catch { Erreur $_ } }

        Ajouter-Groupe $lstEtat 'Rapports'
        $rapports = @(Get-Rapports | Where-Object { $_.Type -eq 'mois' })
        if ($rapports) { Ligne-Etat 'Dernier rapport du mois' 'INFO' (Titre-Rapport $rapports[0]) }
        else { Ligne-Etat 'Dernier rapport du mois' 'INFO' 'aucun pour l''instant : le premier part au début du mois prochain' }
        Ligne-Etat 'Destinataires' 'INFO' "$($r['OCC_MAIL_RAPPORT'])"
        Ligne-Etat 'Partage des rapports' 'INFO' $(if ($r['OCC_PARTAGE']) { $r['OCC_PARTAGE'] } else { 'aucun' })
    } finally {
        $lstEtat.ResumeLayout()
        Finir-ListeControles $lstEtat
    }
    $b = $script:bilanEtat
    $script:resumeEtat = if (-not $s) { @{ Texte = 'Le collecteur ne répond pas : la mesure est arrêtée.'; Couleur = $rouge } }
        elseif ($b.ECHEC) { @{ Texte = ('{0} problème(s) à régler : voir les lignes marquées d''une croix rouge.' -f $b.ECHEC); Couleur = $rouge } }
        elseif ($b.ATTENTION) { @{ Texte = ('La collecte fonctionne ; {0} point(s) à vérifier.' -f $b.ATTENTION); Couleur = $ambre } }
        else { @{ Texte = ('Collecteur disponible : {0} postes connus, {1} en mémoire.' -f $s.postes_mappes, $s.battements); Couleur = $vert } }
    Maj-Navigation
}

$btnActualiser.Add_Click({ try { $form.Cursor = 'WaitCursor'; Maj-Etat } catch { Erreur $_ } finally { $form.Cursor = 'Default' } })

function Montrer-JournalEtat {
    $txtEtat.Clear()
    if ($journalEtat.Cadre.Visible) { return }
    $journalEtat.Cadre.Visible = $true
    # La liste s'arrête au-dessus du journal : rien n'est masqué.
    $lstEtat.Height = $journalEtat.Cadre.Top - $lstEtat.Top - 8
}

function Cacher-JournalEtat {
    if (-not $journalEtat.Cadre.Visible) { return }
    $journalEtat.Cadre.Visible = $false
    $lstEtat.Height = $journalEtat.Cadre.Bottom - $lstEtat.Top
}
$btnFermerJournal.Add_Click({ try { Cacher-JournalEtat } catch { Erreur $_ } })
$btnDirect.Add_Click({ try { Ouvrir-SallesEnDirect } catch { Erreur $_ } })

# ------------------------------------------------------------- salles en direct

function Get-Occupation {
    # L'état instantané du collecteur, celui que lit aussi la supervision.
    $r = Lire-Reglages $Configuration
    $port = if ($r['OCC_PORT']) { $r['OCC_PORT'] } else { 8080 }
    [System.Net.WebRequest]::DefaultWebProxy = $null
    try { return Invoke-RestMethod "http://127.0.0.1:$port/occupation" -TimeoutSec 5 -UseBasicParsing } catch { return $null }
}

function Remplir-Direct {
    $d = $script:direct
    $occ = Get-Occupation
    $d.Liste.BeginUpdate()
    $d.Liste.Items.Clear()
    if (-not $occ) {
        $d.Liste.EndUpdate()
        $d.Bilan.Text = 'Le collecteur ne répond pas : voir son journal (onglet État).'
        $d.Bilan.ForeColor = $rouge
        return
    }
    # Les salles occupées en haut, puis par nom.
    $salles = @($occ.salles | Sort-Object @{ Expression = { [double]$_.taux }; Descending = $true },
                                        @{ Expression = { [int]$_.actifs }; Descending = $true }, salle)
    foreach ($s in $salles) {
        $couleur = if ([int]$s.actifs -gt 0) { $vert } elseif ([int]$s.veille -gt 0) { $orange } else { $texteDiscret }
        Ligne-Liste $d.Liste @($s.salle, "$($s.total)", "$($s.actifs)", "$($s.veille)", "$($s.hors_session)",
                               ('{0:N1} %' -f [double]$s.taux)) $couleur
    }
    $d.Liste.EndUpdate()
    $g = $occ.global
    $texte = '{0} poste(s) utilisé(s) sur {1}, soit {2:N1} % ; {3} en veille ; {4} salles.' -f $g.actifs, $g.total, [double]$g.taux, $g.veille, $g.salles
    if ([int]$occ.hors_perimetre -gt 0) {
        $texte += "`r`n{0} poste(s) émettent hors des salles mesurées (unités exclues, ou poste ajouté depuis le dernier export)." -f $occ.hors_perimetre
    }
    $d.Bilan.Text = $texte
    $d.Bilan.ForeColor = $texteBandeau
    $d.Maj.Text = 'Mis à jour à {0:HH:mm:ss}, puis toutes les 30 secondes.' -f (Get-Date)
}

function Ouvrir-SallesEnDirect {
    # Fenêtre non modale : la console reste utilisable pendant qu'elle se
    # met à jour.
    if ($script:direct -and -not $script:direct.Fenetre.IsDisposed) { $script:direct.Fenetre.Activate(); return }
    $f = New-Object Windows.Forms.Form
    $f.Text = "Chronos - salles en direct ($nomSite)"
    $f.FormBorderStyle = 'Sizable'; $f.MaximizeBox = $true
    $f.ClientSize = Taille 820 640
    $f.MinimumSize = $f.Size
    $f.StartPosition = 'Manual'
    $f.Location = Point ($form.Left + 90) ($form.Top + 30)
    $f.Font = $police
    Fenetre-Sombre $f
    $f.Icon = $form.Icon
    $f.Owner = $form
    $titre = Etiquette $f 'Occupation des salles en ce moment' 16 12 600 32
    $titre.Font = $policeTitre; $titre.ForeColor = $texteClair
    $liste = Liste $f 16 56 788 430 @(@('Salle', 290), @('Postes', 70), @('Utilisés', 80), @('En veille', 85), @('Sans session', 105), @('Occupation', 130))
    $bilan = Etiquette $f '' 16 496 788 44 -Gras
    Etiquette $f ("Utilisé : session ouverte, clavier ou souris actifs (10 dernières minutes) ou plein écran (3 h au plus par défaut).  En veille : session " +
        "ouverte mais verrouillée, ou inactive depuis plus de 10 minutes.  Sans session : aucun signal depuis 15 minutes " +
        "(poste éteint ou personne connecté).") 16 544 788 48 -Discret | Out-Null
    $maj = Etiquette $f '' 16 600 420 22 -Discret
    $actualiser = Bouton $f 'Actualiser' 546 596 120 32
    $fermer = Bouton $f 'Fermer' 684 596 120 32
    Rendre-Extensible $f $liste
    $script:direct = @{ Fenetre = $f; Liste = $liste; Bilan = $bilan; Maj = $maj }
    $script:minuterieDirect = New-Object Windows.Forms.Timer
    $script:minuterieDirect.Interval = 30000
    $script:minuterieDirect.Add_Tick({ try { Remplir-Direct } catch { $script:minuterieDirect.Stop(); Erreur $_ } })
    $actualiser.Add_Click({ try { Remplir-Direct } catch { Erreur $_ } })
    $fermer.Add_Click({ $script:direct.Fenetre.Close() })
    $f.Add_FormClosed({ $script:minuterieDirect.Stop(); $script:minuterieDirect.Dispose() })
    Remplir-Direct
    $f.Show()
    $script:minuterieDirect.Start()
}
$btnJournalCollecteur.Add_Click({ try { Start-Process notepad.exe (Join-Path $DossierDonnees 'collecteur.log') } catch { Erreur $_ } })
$btnExport.Add_Click({
    try {
        Montrer-JournalEtat
        Lancer-Travail 'Export' @{} $txtEtat $lblEtatStatut {
            param($code)
            $lblEtatStatut.Text = if ($code -eq 0) { 'Export fait.' } else { 'Échec de l''export : voir ci-dessous.' }
            $lblEtatStatut.ForeColor = if ($code -eq 0) { $vert } else { $rouge }
            Maj-Etat
        }
    } catch { Erreur $_ }
})

# ------------------------------------------------------ sauvegarde de la base

function Lancer-Sauvegarde {
    # La tâche de la nuit, lancée tout de suite : même compte (système), donc
    # même droit d'écriture sur le partage.
    if (-not (Get-ScheduledTask -TaskName $TacheSauvegarde -ErrorAction SilentlyContinue)) {
        throw "La tâche « $TacheSauvegarde » est absente : relancez l'assistant d'installation (« Mettre à jour »)."
    }
    Start-ScheduledTask -TaskName $TacheSauvegarde
    Journal 'sauvegarde lancee a la demande'
    $lblEtatStatut.Text = 'Sauvegarde lancée : quelques secondes, puis « Actualiser ».'
    $lblEtatStatut.ForeColor = $texteClair
}

function Choisir-Restauration {
    if ($script:enCours) { return }
    $d = New-Object Windows.Forms.OpenFileDialog
    $d.Title = 'Chronos : sauvegarde à restaurer'
    $d.Filter = 'Sauvegardes Chronos (chronos-sauvegarde-*.zip)|chronos-sauvegarde-*.zip|Archives (*.zip)|*.zip'
    # Le dossier de la machine ; celui du partage est indiqué sur la page.
    $d.InitialDirectory = if (Test-Path $DossierSauvegardes) { $DossierSauvegardes } else { $DossierDonnees }
    if ($d.ShowDialog($form) -ne 'OK') { return }
    Restaurer-Sauvegarde $d.FileName
}

function Restaurer-Sauvegarde {
    param([string] $Fichier)
    $nom = [IO.Path]::GetFileName($Fichier)
    $quand = if ($nom -match '(\d{4})-(\d{2})-(\d{2})') { 'du {0}/{1}/{2}' -f $Matches[3], $Matches[2], $Matches[1] } else { "« $nom »" }
    $r = [Windows.Forms.MessageBox]::Show(("Remplacer la base de mesures par la sauvegarde $quand ?`r`n`r`n" +
        "La collecte s'arrête le temps de l'opération, moins d'une minute. La base actuelle est gardée à côté " +
        "(occupation.sqlite.avant-restauration-...) : rien n'est détruit. Mais les rapports ne compteront plus " +
        "les mesures prises depuis cette sauvegarde."), 'Chronos', 'YesNo', 'Warning', 'Button2')
    if ($r -ne 'Yes') { return }
    Journal "restauration demandee : $Fichier"
    Montrer-JournalEtat
    Lancer-Travail 'Restaurer' @{ Fichier = $Fichier } $txtEtat $lblEtatStatut {
        param($code)
        $lblEtatStatut.Text = if ($code -eq 0) { 'Base restaurée, collecte relancée.' } else { 'Échec de la restauration : voir ci-dessous.' }
        $lblEtatStatut.ForeColor = if ($code -eq 0) { $vert } else { $rouge }
        Maj-Etat
    }
}

# ==================================================================== postes

$oPostes = Nouvel-Onglet 'Postes'
Etiquette $oPostes 'Muets depuis au moins' 16 18 166 22 -Gras | Out-Null
$nbMuets = New-Object Windows.Forms.NumericUpDown
$nbMuets.Location = Point 184 15; $nbMuets.Size = Taille 56 26; $nbMuets.Minimum = 1; $nbMuets.Maximum = 60; $nbMuets.Value = 3
$oPostes.Controls.Add($nbMuets)
Etiquette $oPostes 'jour(s) de classe' 248 18 124 22 | Out-Null
$chkTous = Case $oPostes 'Tous les postes' 378 16 136 $false
$btnPostesActualiser = Bouton $oPostes 'Actualiser' 520 12 100 32
$btnPostesExporter = Bouton $oPostes 'Exporter (CSV)' 630 12 116 32
# Deux vues : un poste par ligne, ou une salle par ligne pour voir d'un coup
# d'oeil où aller. Un double-clic sur une salle montre tous ses postes.
$radParPoste = New-Object Windows.Forms.RadioButton
$radParPoste.Text = 'Par poste'; $radParPoste.Location = Point 16 52; $radParPoste.Size = Taille 100 24; $radParPoste.Checked = $true
$radParSalle = New-Object Windows.Forms.RadioButton
$radParSalle.Text = 'Par salle'; $radParSalle.Location = Point 120 52; $radParSalle.Size = Taille 100 24
$oPostes.Controls.Add($radParPoste)
$oPostes.Controls.Add($radParSalle)
$lblFiltre = Etiquette $oPostes '' 230 55 380 22
$lblFiltre.ForeColor = $texteGris
$btnToutesSalles = Bouton $oPostes 'Toutes les salles' 616 48 130 30
$btnToutesSalles.Visible = $false
$colonnesPostes = @(@('Salle', 190), @('Poste', 150), @('Dernier signal', 120), @('Dernière utilisation', 150), @('Silence', 110))
$colonnesSalles = @(@('Salle', 220), @('Postes', 70), @('Muets', 70), @('Jamais utilisés', 130), @('Dernier signal', 120), @('Constat', 110))
$lstPostes = Liste $oPostes 16 88 730 436 $colonnesPostes
$lblPostesSalles = Etiquette $oPostes '' 16 532 730 22 -Gras
$lblPostesSalles.ForeColor = $orange
$lblPostesSuivi = Etiquette $oPostes '' 16 554 730 22
$lblPostesSuivi.ForeColor = $texteGris
# Un poste n'émet que pendant une session ouverte : un poste muet est
# d'abord un poste inutilisé, pas une panne.
Etiquette $oPostes ("Un poste muet peut être inutilisé, éteint, débranché ou sans GPO. Une session avec un compte local ne reçoit pas " +
    "la GPO utilisateur du domaine. Dernier signal : dernier jour où une session a émis, même verrouillée. Le silence se compte en jours de classe.") 16 582 730 56 -Discret | Out-Null
$script:postesLus = $null
$script:filtreSalle = $null
$script:resumePostes = @{ Texte = ''; Couleur = $texteGris }

function Poser-Colonnes {
    # Les colonnes changent avec la vue ; la dernière prend la place libre,
    # comme à la création de la liste.
    param([object[]] $Colonnes)
    if ($lstPostes.Columns.Count -eq $Colonnes.Count -and $lstPostes.Columns[1].Text -eq $Colonnes[1][0]) { return }
    $lstPostes.Columns.Clear()
    foreach ($c in $Colonnes) { [void]$lstPostes.Columns.Add($c[0], $c[1]) }
    $autres = 0
    for ($i = 0; $i -lt $lstPostes.Columns.Count - 1; $i++) { $autres += $lstPostes.Columns[$i].Width }
    $lstPostes.Columns[$lstPostes.Columns.Count - 1].Width = [Math]::Max(80, $lstPostes.ClientSize.Width - $autres - 4)
}

function Get-BilanSalles {
    # Une ligne par salle : ses postes, ses muets, ceux jamais utilisés, son
    # dernier signal, et un constat. Rang : l'ordre d'urgence de la tournée.
    param($Postes, [int] $Seuil)
    foreach ($g in @($Postes | Group-Object salle)) {
        $p = @($g.Group)
        $muets = @($p | Where-Object { [int]$_.jours_muet -ge $Seuil }).Count
        $jamais = @($p | Where-Object { $_.jamais }).Count
        $signaux = @($p | Where-Object { $_.dernier_signal } | ForEach-Object { "$($_.dernier_signal)" } | Sort-Object)
        $silence = ($p | ForEach-Object { [int]$_.jours_muet } | Measure-Object -Minimum).Minimum
        if ($jamais -eq $p.Count) {
            $constat = 'aucune session jamais vue : inutilisée, ou GPO non liée'; $couleur = $orange; $rang = 0
        } elseif ($muets -eq $p.Count) {
            $constat = 'aucune session depuis {0} jour(s) de classe' -f $silence; $couleur = $orange; $rang = 1
        } elseif ($muets) {
            $constat = '{0} poste(s) muet(s)' -f $muets; $couleur = $ambre; $rang = 2
        } else {
            $constat = 'sessions récentes partout'; $couleur = $texteClair; $rang = 3
        }
        [pscustomobject]@{
            Salle = $g.Name; Postes = $p.Count; Muets = $muets; Jamais = $jamais
            DernierSignal = $(if ($signaux) { $signaux[-1] } else { $null })
            Constat = $constat; Couleur = $couleur; Rang = $rang
        }
    }
}

function Maj-Postes {
    # -Relire : interroge de nouveau la base ; sinon, refiltre ce qui est lu.
    param([switch] $Relire)
    $parSalle = $radParSalle.Checked
    $lstPostes.BeginUpdate()
    try {
        $lstPostes.Items.Clear()
        Poser-Colonnes $(if ($parSalle) { $colonnesSalles } else { $colonnesPostes })
        $chkTous.Text = if ($parSalle) { 'Toutes les salles' } else { 'Tous les postes' }
        $lblPostesSalles.Text = ''
        $lblPostesSuivi.Text = ''
        if ($Relire -or -not $script:postesLus) {
            try { $script:postesLus = Get-EtatPostes }
            catch {
                $script:postesLus = $null
                $script:resumePostes = @{ Texte = 'Lecture impossible : ' + $_.Exception.Message; Couleur = $rouge }
                return
            }
        }
        $tous = @($script:postesLus.postes)
        $seuil = [int]$nbMuets.Value
        $muets = @($tous | Where-Object { [int]$_.jours_muet -ge $seuil })
        $bilan = @(Get-BilanSalles $tous $seuil)
        if ($parSalle) {
            $salles = @($bilan | Where-Object { $chkTous.Checked -or $_.Muets } |
                        Sort-Object Rang, @{ Expression = 'Muets'; Descending = $true }, Salle)
            foreach ($s in $salles) {
                Ligne-Liste $lstPostes @($s.Salle, "$($s.Postes)", "$($s.Muets)", "$($s.Jamais)", (Date-Courte $s.DernierSignal), $s.Constat) $s.Couleur
                $lstPostes.Items[$lstPostes.Items.Count - 1].Tag = $s
            }
            $lblFiltre.Text = if ($salles) { 'Double-clic sur une salle : tous ses postes.' } else { '' }
            $btnToutesSalles.Visible = $false
        } else {
            # Une salle choisie : tous ses postes, muets ou non, pour la tournée.
            $filtre = $script:filtreSalle
            $choisis = if ($filtre) { @($tous | Where-Object { $_.salle -eq $filtre }) } elseif ($chkTous.Checked) { $tous } else { $muets }
            foreach ($p in $choisis) {
                $n = [int]$p.jours_muet
                $couleur = if ($p.jamais) { $orange } elseif ($n -ge $seuil) { $ambre } else { $texteClair }
                $silence = if ($n -eq 0) { 'à jour' } else { '{0} jour(s) de classe' -f $n }
                Ligne-Liste $lstPostes @($p.salle, $p.poste, (Date-Courte $p.dernier_signal), (Date-Courte $p.derniere_utilisation), $silence) $couleur
                $lstPostes.Items[$lstPostes.Items.Count - 1].Tag = $p
            }
            $lblFiltre.Text = if ($filtre) { "Salle « $filtre » : tous ses postes." } else { '' }
            $btnToutesSalles.Visible = [bool]$filtre
        }
        $sallesMuettes = @(Get-SallesMuettes $tous)
        if ($sallesMuettes.Count) {
            $lblPostesSalles.Text = "Salle(s) où aucune session n'a jamais été vue : {0}. Inutilisées depuis la mise en service, ou GPO pas liée à leur unité." -f ($sallesMuettes -join ', ')
        }
        $lblPostesSuivi.Text = if ($script:postesLus.suivi_signal_depuis) {
            "Dernier signal suivi depuis le {0} ; avant, seule l'utilisation était enregistrée." -f (Date-Courte $script:postesLus.suivi_signal_depuis)
        } else { "Le dernier signal n'est pas encore suivi : il le sera dès qu'un poste émettra." }
        $jamais = @($muets | Where-Object { $_.jamais }).Count
        $avecMuets = @($bilan | Where-Object { $_.Muets }).Count
        $entieres = @($bilan | Where-Object { $_.Muets -and $_.Muets -eq $_.Postes }).Count
        $script:resumePostes = if (-not $tous.Count) {
            @{ Texte = 'Aucun poste connu : relancez l''export des salles (page État).'; Couleur = $ambre }
        } elseif (-not $muets.Count) {
            @{ Texte = ('Aucun poste muet : les {0} postes ont eu une session dans les {1} dernier(s) jour(s) de classe.' -f $tous.Count, $seuil); Couleur = $vert }
        } elseif ($parSalle) {
            $texte = '{0} salle(s) sur {1} ont au moins un poste sans session depuis {2} jour(s) de classe' -f $avecMuets, $bilan.Count, $seuil
            if ($entieres) { $texte += (', dont {0} sans aucune session' -f $entieres) }
            @{ Texte = $texte + '.'; Couleur = $ambre }
        } else {
            $texte = '{0} poste(s) sur {1} sans session depuis au moins {2} jour(s) de classe' -f $muets.Count, $tous.Count, $seuil
            if ($jamais) { $texte += (', dont {0} jamais utilisé(s) depuis la mise en service' -f $jamais) }
            @{ Texte = $texte + '.'; Couleur = $ambre }
        }
    } finally {
        $lstPostes.EndUpdate()
        Maj-Navigation
    }
}

function Ouvrir-SalleChoisie {
    # Vue par salle : la salle choisie passe en vue par poste, avec tous ses
    # postes.
    if (-not $radParSalle.Checked -or -not $lstPostes.SelectedItems.Count) { return }
    $script:filtreSalle = $lstPostes.SelectedItems[0].Tag.Salle
    $radParPoste.Checked = $true
}

function Exporter-Postes {
    if (-not $lstPostes.Items.Count) {
        [void][Windows.Forms.MessageBox]::Show('La liste est vide : rien à exporter.', 'Chronos', 'OK', 'Information')
        return
    }
    # Point-virgule et UTF-8 avec BOM : ce qu'ouvre directement un tableur
    # réglé en français. Les durées en nombres, pour pouvoir trier.
    $champ = { param($v) '"' + ("$v" -replace '"', '""') + '"' }
    if ($radParSalle.Checked) {
        $nom = 'chronos-salles'
        $lignes = @('Salle;Postes;Postes sans session (au moins {0} jour(s) de classe);Jamais utilisés;Dernier signal;Constat' -f [int]$nbMuets.Value)
        foreach ($i in $lstPostes.Items) {
            $s = $i.Tag
            $lignes += (@($s.Salle, $s.Postes, $s.Muets, $s.Jamais, (Date-Courte $s.DernierSignal), $s.Constat) |
                        ForEach-Object { & $champ $_ }) -join ';'
        }
    } else {
        $nom = 'chronos-postes'
        $lignes = @('Salle;Poste;Dernier signal;Dernière utilisation;Jours de classe sans session')
        foreach ($i in $lstPostes.Items) {
            $p = $i.Tag
            $lignes += (@($p.salle, $p.poste, (Date-Courte $p.dernier_signal), (Date-Courte $p.derniere_utilisation), $p.jours_muet) |
                        ForEach-Object { & $champ $_ }) -join ';'
        }
    }
    $fichier = Join-Path ([Environment]::GetFolderPath('MyDocuments')) ('{0}-{1}.csv' -f $nom, (Get-Date -Format 'yyyy-MM-dd'))
    [IO.File]::WriteAllLines($fichier, [string[]] $lignes, (New-Object Text.UTF8Encoding $true))
    Journal "postes exportes : $fichier"
    Start-Process explorer.exe ('/select,"{0}"' -f $fichier)
}

$btnPostesActualiser.Add_Click({ try { $form.Cursor = 'WaitCursor'; Maj-Postes -Relire } catch { Erreur $_ } finally { $form.Cursor = 'Default' } })
$btnPostesExporter.Add_Click({ try { Exporter-Postes } catch { Erreur $_ } })
$nbMuets.Add_ValueChanged({ try { if ($script:pageActive -eq $oPostes) { Maj-Postes } } catch { Erreur $_ } })
$chkTous.Add_CheckedChanged({ try { Maj-Postes } catch { Erreur $_ } })
# Un seul des deux boutons suffit : il change d'état dans les deux sens.
$radParSalle.Add_CheckedChanged({
    try {
        if ($radParSalle.Checked) { $script:filtreSalle = $null }
        if ($script:pageActive -eq $oPostes) { Maj-Postes }
    } catch { Erreur $_ }
})
$lstPostes.Add_ItemActivate({ try { Ouvrir-SalleChoisie } catch { Erreur $_ } })
$btnToutesSalles.Add_Click({ try { $script:filtreSalle = $null; Maj-Postes } catch { Erreur $_ } })

# ================================================================== réglages

$oReg = Nouvel-Onglet 'Réglages'
Etiquette $oReg "Nom de l'établissement, tel qu'il apparaît dans les rapports" 16 16 470 22 -Gras | Out-Null
$txtNom = Champ $oReg 16 40 460
Etiquette $oReg 'Académie (calendrier scolaire)' 500 16 246 22 -Gras | Out-Null
$cbAcademie = Liste-Academies $oReg 500 40 246
Etiquette $oReg 'Adresse(s) de courriel qui reçoivent les rapports et les alertes' 16 78 700 22 -Gras | Out-Null
$txtDest = Champ $oReg 16 102 460
Etiquette $oReg 'plusieurs adresses possibles, séparées par des virgules' 16 130 700 18 -Discret | Out-Null
Etiquette $oReg 'Destinataire hiérarchique (facultatif) : rapport mensuel seulement, jamais les alertes' 16 156 700 22 -Gras | Out-Null
$txtHier = Champ $oReg 16 180 460
Etiquette $oReg "Domaine de l'expéditeur des courriels" 16 218 700 22 -Gras | Out-Null
$txtExp = Champ $oReg 16 242 460
$btnExp = Bouton $oReg 'Rechercher' 488 240 120 30
$lblExpAide = Etiquette $oReg "Le nom inverse de l'adresse publique de sortie ; jamais le domaine du destinataire (chapitre 12.2)." 16 272 720 18 -Discret
Etiquette $oReg 'Partage où déposer les rapports chaque mois (facultatif), classés par année scolaire' 16 298 720 22 -Gras | Out-Null
$txtPartage = Champ $oReg 16 322 460
$lblPartAide = Etiquette $oReg '' 16 350 720 36 -Discret
Etiquette $oReg 'Classement du courriel : salles d''au moins' 16 394 300 22 -Gras | Out-Null
$nbClassement = New-Object Windows.Forms.NumericUpDown
$nbClassement.Location = Point 320 392; $nbClassement.Size = Taille 60 26; $nbClassement.Minimum = 1; $nbClassement.Maximum = 50
$oReg.Controls.Add($nbClassement)
Etiquette $oReg 'poste(s) ; 1 pour voir aussi les salles d''un seul poste' 388 394 360 22 | Out-Null
$btnRegEnregistrer = Bouton $oReg 'Enregistrer' 16 440 170 34 -Principal
$lblRegStatut = Etiquette $oReg '' 200 446 546 44
Etiquette $oReg ("Pris en compte au rapport suivant, sans redémarrer. L'adresse du serveur côté postes et le réseau " +
    "se changent en relançant l'assistant d'installation (« Mettre à jour »).") 16 500 730 40 -Discret | Out-Null

function Charger-Reglages {
    $r = Lire-Reglages $Configuration
    $txtNom.Text = "$($r['OCC_NOM_SITE'])"
    $txtDest.Text = "$($r['OCC_MAIL_RAPPORT'])"
    $txtHier.Text = "$($r['OCC_MAIL_HIERARCHIE'])"
    $txtExp.Text = ("$($r['OCC_MAIL_EXPEDITEUR'])" -replace '^.*@', '')
    $txtPartage.Text = "$($r['OCC_PARTAGE'])"
    Choisir-Academie $cbAcademie "$($r['OCC_ACADEMIE'])"
    $nbClassement.Value = [math]::Max(1, [math]::Min(50, [int]$(if ($r['OCC_CLASSEMENT_MINI']) { $r['OCC_CLASSEMENT_MINI'] } else { 5 })))
    $lblRegStatut.Text = ''
}
$txtPartage.Add_TextChanged({
    $t = $txtPartage.Text.Trim()
    $aide = @()
    if ($t) { $aide += ("Le dépôt se fait avec le compte ordinateur {0}$ : il doit avoir le droit d'écriture sur ce partage." -f $env:COMPUTERNAME) }
    if ($t -match '^\\\\\d{1,3}(\.\d{1,3}){3}\\') { $aide += "Adresse IP : pas de Kerberos, le compte ordinateur passera en NTLM. Le nom du serveur est plus sûr." }
    $lblPartAide.Text = $aide -join "`r`n"
})
$btnExp.Add_Click({
    try {
        $form.Cursor = 'WaitCursor'
        $s = Find-SortieReseau
        if ($s -and $s.Nom) { $txtExp.Text = $s.Nom; $lblExpAide.Text = "Sortie par $($s.Ip), nom inverse $($s.Nom)." }
        else { $lblExpAide.Text = 'Adresse de sortie ou nom inverse introuvable.' }
    } catch { Erreur $_ } finally { $form.Cursor = 'Default' }
})
$btnRegEnregistrer.Add_Click({
    try {
        $erreurs = @()
        $nom = $txtNom.Text.Trim(); $dest = $txtDest.Text.Trim(); $hier = $txtHier.Text.Trim()
        $exp = $txtExp.Text.Trim(); $part = $txtPartage.Text.Trim()
        $adresse = '[^@\s,;]+@[^@\s,;]+\.[^@\s,;]+'
        if ($nom -notmatch '^[\w .''-]{2,40}$') { $erreurs += 'Nom : 2 à 40 caractères, lettres, chiffres, espaces, apostrophe ou tiret.' }
        if ($dest -notmatch "^$adresse(\s*,\s*$adresse)*$") { $erreurs += 'Destinataires : une ou plusieurs adresses, séparées par des virgules.' }
        if ($hier -and $hier -notmatch "^$adresse$") { $erreurs += 'Destinataire hiérarchique : une seule adresse, ou rien.' }
        if ($exp -notmatch '^[a-zA-Z0-9.-]+\.[a-zA-Z]+$') { $erreurs += "Domaine de l'expéditeur : un nom de domaine." }
        if ($part -and $part -notmatch '^\\\\[^\\]+\\.+') { $erreurs += 'Partage : un chemin réseau, par exemple \\serveur\partage$\chronos.' }
        if ($cbAcademie.SelectedIndex -lt 0) { $erreurs += "Académie : celle de l'établissement, pour le calendrier scolaire." }
        if ($erreurs) { $lblRegStatut.Text = $erreurs -join "`r`n"; $lblRegStatut.ForeColor = $rouge; return }
        $alertes = @(Get-AlertesExpediteur $exp $dest)
        if ($alertes) {
            $r = [Windows.Forms.MessageBox]::Show(("Attention : " + ($alertes -join ' ; ') + "`r`n`r`nEnregistrer quand même ?"), 'Chronos', 'YesNo', 'Warning')
            if ($r -ne 'Yes') { return }
        }
        Ecrire-Reglage 'OCC_NOM_SITE' $nom
        Ecrire-Reglage 'OCC_MAIL_RAPPORT' $dest
        Ecrire-Reglage 'OCC_MAIL_HIERARCHIE' $hier
        Ecrire-Reglage 'OCC_MAIL_EXPEDITEUR' "chronos@$exp"
        Ecrire-Reglage 'OCC_PARTAGE' $part
        Ecrire-Reglage 'OCC_CLASSEMENT_MINI' ([string][int]$nbClassement.Value)
        $academie = "$($cbAcademie.SelectedItem)"
        $avant = (Lire-Reglages $Configuration)['OCC_ACADEMIE']
        Ecrire-Reglage 'OCC_ACADEMIE' $academie
        Journal ("reglages : nom '{0}', expediteur {1}, hierarchie {2}, partage {3}, classement {4}, academie {5}" -f $nom, $exp,
                 $(if ($hier) { 'oui' } else { 'non' }), $(if ($part) { $part } else { 'aucun' }), $nbClassement.Value, $academie)
        $lblRegStatut.Text = 'Enregistré.'
        # Nouvelle académie : son calendrier tout de suite, sans attendre lundi.
        if ($academie -ne $avant -and (Get-ScheduledTask -TaskName $TacheCalendrier -ErrorAction SilentlyContinue)) {
            Start-ScheduledTask -TaskName $TacheCalendrier
            $lblRegStatut.Text = "Enregistré. Le calendrier de l'académie de $academie est en cours de récupération (page État)."
        }
        $lblRegStatut.ForeColor = $vert
    } catch { Erreur $_ }
})

# ============================================================ unités mesurées

$oUni = Nouvel-Onglet 'Unités mesurées'
Nouveau-ChoixUnites $oUni 10
$btnUniEnregistrer = Bouton $oUni 'Enregistrer et relancer l''export' 16 536 260 34 -Principal
$lblUniStatut = Etiquette $oUni '' 290 542 456 24 -Gras
$txtUni = Zone-Texte $oUni 16 576 730 60 -Mono

function Charger-OngletUnites {
    if ($script:etat.Deja.Unites) { return }
    $form.Cursor = 'WaitCursor'
    try {
        $script:etat.Domaine = Get-InfosDomaine
        $script:etat.Postes = @(Get-ADComputer -Filter 'Enabled -eq $true')
        $prec = (Get-Precedents).Salles
        $base = if ($prec -and $prec.BaseDN) { $prec.BaseDN } else {
            Get-UniteDepartProposee $script:etat.Postes $script:etat.Domaine.UniteMoi $script:etat.Domaine.Domaine.DistinguishedName }
        $script:uni.Base.Text = $base
        Charger-Unites $base $prec
        $script:etat.Deja.Unites = $true
    } finally { $form.Cursor = 'Default' }
}
$btnUniEnregistrer.Add_Click({
    try {
        $c = Valider-ChoixUnites
        if (-not $c) { return }
        $txtUni.Clear()
        Lancer-Travail 'Unites' @{ BaseDN = $c.Base; Exclusions = @($c.Exclusions); Regrouper = $c.Regrouper; Intactes = @($c.Intactes) } $txtUni $lblUniStatut {
            param($code)
            $lblUniStatut.Text = if ($code -eq 0) { 'Enregistré, export fait : la mesure suit les nouvelles unités.' } else { 'Échec : voir ci-dessous et le compte rendu.' }
            $lblUniStatut.ForeColor = if ($code -eq 0) { $vert } else { $rouge }
        }
    } catch { Erreur $_ }
})

# ================================================================== rapports

$oRap = Nouvel-Onglet 'Rapports'
Etiquette $oRap 'Rapports déjà faits, classés par année scolaire (double-clic pour ouvrir le PDF)' 16 12 730 22 -Gras | Out-Null
$arbreRap = New-Object Windows.Forms.TreeView
$arbreRap.Location = Point 16 38; $arbreRap.Size = Taille 480 390; $arbreRap.HideSelection = $false
$oRap.Controls.Add($arbreRap)
$btnPdf = Bouton $oRap 'Ouvrir le PDF' 510 38 236 32
$btnCsv = Bouton $oRap 'Ouvrir le CSV (tableur)' 510 76 236 32
$btnDossier = Bouton $oRap 'Copies de consultation' 510 114 236 32
$btnPartage = Bouton $oRap 'Ouvrir le partage' 510 152 236 32
$btnRafraichir = Bouton $oRap 'Actualiser la liste' 510 190 236 32
Etiquette $oRap ("Sur le partage, chaque année scolaire a son dossier, et les années passées sont gardées.") 510 232 236 60 -Discret | Out-Null

$grpDemande = (Nouveau-Cadre $oRap 'Rapport à la demande' 16 438 730 196).Contenu
Etiquette $grpDemande 'Du' 16 10 30 24 | Out-Null
$dateDu = New-Object Windows.Forms.DateTimePicker
$dateDu.Format = 'Short'; $dateDu.Location = Point 50 6; $dateDu.Size = Taille 130 26
$grpDemande.Controls.Add($dateDu)
Etiquette $grpDemande 'au' 196 10 30 24 | Out-Null
$dateAu = New-Object Windows.Forms.DateTimePicker
$dateAu.Format = 'Short'; $dateAu.Location = Point 230 6; $dateAu.Size = Taille 130 26
$grpDemande.Controls.Add($dateAu)
$dateDu.Value = (Get-Date -Day 1).Date
$dateAu.Value = (Get-Date).Date
$chkEnvoyer = Case $grpDemande 'L''envoyer aussi par courriel aux destinataires du site (jamais à la hiérarchie)' 16 42 700 $false
$btnGenerer = Bouton $grpDemande 'Générer le rapport' 16 78 200 34 -Principal
$lblDemande = Etiquette $grpDemande '' 230 84 490 80

function Titre-Rapport {
    param($R)
    switch ($R.Type) {
        'mois'    { $m = $R.Jour.ToString('MMMM yyyy', [Globalization.CultureInfo]::GetCultureInfo('fr-FR')); return ($m.Substring(0, 1).ToUpper() + $m.Substring(1) + ' : rapport du mois') }
        'cumul'   { return ('Cumul depuis la rentrée, au {0:dd/MM/yyyy}' -f $R.Jour) }
        'demande' { return ('À la demande : du {0:dd/MM/yyyy} au {1:dd/MM/yyyy}' -f $R.Du, $R.Jour) }
        default   { return ('Période demandée le {0:dd/MM/yyyy}' -f $R.Jour) }
    }
}

function Maj-Rapports {
    param([string] $Selection)
    $arbreRap.BeginUpdate()
    $arbreRap.Nodes.Clear()
    $rapports = @(Get-Rapports)
    foreach ($annee in ($rapports | ForEach-Object { $_.Annee } | Sort-Object -Unique -Descending)) {
        $n = New-Object Windows.Forms.TreeNode("Année scolaire $annee")
        $n.NodeFont = $policeGras
        foreach ($r in ($rapports | Where-Object { $_.Annee -eq $annee })) {
            $f = New-Object Windows.Forms.TreeNode((Titre-Rapport $r) + $(if (-not $r.Pdf) { '  (CSV seulement)' } else { '' }))
            $f.Tag = $r
            [void]$n.Nodes.Add($f)
            if ($Selection -and $r.Base -eq $Selection) { $arbreRap.SelectedNode = $f }
        }
        [void]$arbreRap.Nodes.Add($n)
    }
    if (-not $rapports) { [void]$arbreRap.Nodes.Add('(aucun rapport pour l''instant : le premier part au début du mois prochain)') }
    # L'année en cours ouverte, les autres repliées.
    if ($arbreRap.Nodes.Count) { $arbreRap.Nodes[0].Expand() }
    if ($arbreRap.SelectedNode) { $arbreRap.SelectedNode.EnsureVisible() }
    $arbreRap.EndUpdate()
    $partage = (Lire-Reglages $Configuration)['OCC_PARTAGE']
    $btnPartage.Enabled = [bool]$partage
}

function Get-DossierConsultationRapports {
    # Explorer et les lecteurs sont dans la session interactive, qui peut
    # appartenir à un autre compte après une élévation par identifiants.
    $session = (Get-Process -Id $PID).SessionId
    $comptes = @(Get-Process -Name explorer -IncludeUserName -ErrorAction SilentlyContinue |
        Where-Object { $_.SessionId -eq $session -and $_.UserName } |
        Select-Object -ExpandProperty UserName -Unique)
    if ($comptes.Count -ne 1) {
        throw "Impossible d'identifier le compte du Bureau Windows pour ouvrir une copie du rapport."
    }
    $lecteur = [Security.Principal.NTAccount]::new($comptes[0]).Translate([Security.Principal.SecurityIdentifier])
    if ($lecteur -ne [Security.Principal.WindowsIdentity]::GetCurrent().User) {
        $texte = "La console est ouverte sous un autre compte Windows. Donner accès à la copie de consultation à $($comptes[0]) ?"
        if ([Windows.Forms.MessageBox]::Show($texte, 'Chronos', 'YesNo', 'Question') -ne 'Yes') { return }
    }

    # Les copies n'héritent pas des droits de l'archive. Un opérateur qui
    # peut lire le rapport ne peut pas le remplacer avant son ouverture.
    $racine = Join-Path $env:ProgramData 'Chronos-Consultation'
    $dossier = Join-Path $racine $lecteur.Value
    $administrateurs = [Security.Principal.SecurityIdentifier]::new($SidAdministrateurs)
    $systeme = [Security.Principal.SecurityIdentifier]::new($SidSysteme)
    foreach ($chemin in $racine, $dossier) {
        $droits = [Security.AccessControl.DirectorySecurity]::new()
        $droits.SetAccessRuleProtection($true, $false)
        $droits.SetOwner($administrateurs)
        foreach ($sid in $systeme, $administrateurs) {
            $droits.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new(
                $sid, 'FullControl', 'ContainerInherit, ObjectInherit', 'None', 'Allow'))
        }
        if ($chemin -eq $dossier) {
            $droits.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new(
                $lecteur, 'ReadAndExecute', 'ContainerInherit, ObjectInherit', 'None', 'Allow'))
        }
        if (-not (Get-Item -LiteralPath $chemin -Force -ErrorAction SilentlyContinue)) {
            [void][IO.Directory]::CreateDirectory($chemin, $droits)
        }
        # CreateDirectory accepte aussi un dossier qui vient d'être créé par
        # un autre processus. Contrôler la cible dans les deux cas.
        $entree = Get-Item -LiteralPath $chemin -Force
        if (-not $entree.PSIsContainer -or ($entree.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Dossier de consultation non utilisable : $chemin"
        }
        $proprietaire = [IO.Directory]::GetAccessControl($chemin).GetOwner([Security.Principal.SecurityIdentifier])
        if ($proprietaire -ne $administrateurs) { throw "Propriétaire inattendu du dossier de consultation : $chemin" }
        [IO.Directory]::SetAccessControl($chemin, $droits)
    }
    return $dossier
}

function Ouvrir-CopieRapport {
    param([string] $Chemin)
    $dossier = Get-DossierConsultationRapports
    if ($dossier) {
        $proprietaire = [Security.Principal.SecurityIdentifier]::new($SidAdministrateurs)
        Start-Process -FilePath (Copier-RapportPourConsultation $Chemin $dossier $proprietaire)
    }
}

function Ouvrir-Rapport {
    param([string] $Genre)
    $n = $arbreRap.SelectedNode
    if (-not $n -or -not $n.Tag) { [void][Windows.Forms.MessageBox]::Show('Choisissez d''abord un rapport dans la liste.', 'Chronos', 'OK', 'Information'); return }
    $chemin = if ($Genre -eq 'Csv') { $n.Tag.Csv } else { $n.Tag.Pdf }
    if (-not $chemin) { [void][Windows.Forms.MessageBox]::Show("Ce rapport n'a pas de fichier $Genre.", 'Chronos', 'OK', 'Information'); return }
    Ouvrir-CopieRapport $chemin
}

$btnPdf.Add_Click({ try { Ouvrir-Rapport 'Pdf' } catch { Erreur $_ } })
$btnCsv.Add_Click({ try { Ouvrir-Rapport 'Csv' } catch { Erreur $_ } })
$arbreRap.Add_NodeMouseDoubleClick({ param($s, $e) try { if ($e.Node.Tag) { Ouvrir-Rapport 'Pdf' } } catch { Erreur $_ } })
$btnDossier.Add_Click({
    try {
        $dossier = Get-DossierConsultationRapports
        if ($dossier) { Start-Process explorer.exe ('"{0}"' -f $dossier) }
    } catch { Erreur $_ }
})
$btnPartage.Add_Click({ try { Start-Process explorer.exe (Lire-Reglages $Configuration)['OCC_PARTAGE'] } catch { Erreur $_ } })
$btnRafraichir.Add_Click({ try { Maj-Rapports } catch { Erreur $_ } })

# Le rapport à la demande passe par sa tâche, sous le compte du rapport :
# c'est la seule façon sûre d'avoir le PDF.
$script:demandeEnCours = $false
$minuterieDemande = New-Object Windows.Forms.Timer
$minuterieDemande.Interval = 2000
$resultatDemande = Join-Path $DossierRapports 'demande-rapport.resultat.json'

$btnGenerer.Add_Click({
    try {
        $du = $dateDu.Value.Date; $au = $dateAu.Value.Date
        if ($au -lt $du) { $lblDemande.Text = 'La fin de la période précède son début.'; $lblDemande.ForeColor = $rouge; return }
        # Un week-end seul ne contient aucun jour de classe : inutile de lancer
        # la tâche pour l'apprendre. Les vacances et jours fériés, eux, sont
        # vérifiés par la tâche, qui connaît le calendrier.
        $semaine = $false
        for ($j = $du; $j -le $au -and -not $semaine; $j = $j.AddDays(1)) {
            if ($j.DayOfWeek -ne 'Saturday' -and $j.DayOfWeek -ne 'Sunday') { $semaine = $true }
        }
        if (-not $semaine) {
            $lblDemande.Text = 'Cette période ne contient qu''un week-end : seuls les jours de classe comptent dans la mesure. Choisissez des jours de semaine.'
            $lblDemande.ForeColor = $orange
            return
        }
        if (-not (Get-ScheduledTask -TaskName $TacheDemande -ErrorAction SilentlyContinue)) {
            throw "La tâche « $TacheDemande » est absente : relancez l'assistant d'installation (« Mettre à jour »)."
        }
        if ($chkEnvoyer.Checked) {
            $r = [Windows.Forms.MessageBox]::Show("Le rapport sera aussi envoyé par courriel aux destinataires du site. Continuer ?", 'Chronos', 'YesNo', 'Question')
            if ($r -ne 'Yes') { return }
        }
        # Le même protocole que l'API réserve les paramètres entre processus.
        $arguments = @('--demander', $du.ToString('yyyy-MM-dd'), $au.ToString('yyyy-MM-dd'))
        if ($chkEnvoyer.Checked) { $arguments += '--envoyer' }
        $r = Invoke-Python 'demande_rapport.py' $arguments 75
        $prise = $r.Sortie | ConvertFrom-Json
        if ($r.Code -ne 0 -or $prise.http -ne 202) { throw $prise.message }
        if ($prise.id -cnotmatch '^[a-f0-9]{32}$') { throw 'Identifiant de demande absent : vérifier la tâche avant de réessayer.' }
        $script:demandeId = $prise.id
        Journal ("rapport a la demande : {0}, du {1} au {2}" -f $script:demandeId, $du.ToString('yyyy-MM-dd'), $au.ToString('yyyy-MM-dd'))
        $script:depart = Get-Date
        $script:attendu = $prise.attendu
        $script:demandeEnCours = $true
        $lblDemande.Text = 'Production en cours (une à deux minutes)...'
        $lblDemande.ForeColor = $texteClair
        Maj-Boutons
        $minuterieDemande.Start()
    } catch { Erreur $_ }
})
$minuterieDemande.Add_Tick({
    try {
        $r = Invoke-Python 'demande_rapport.py' @('--etat', $script:demandeId) 10
        $res = $r.Sortie | ConvertFrom-Json
        if ($r.Code -ne 0) { throw $res.message }
        if ($res.id -cne $script:demandeId) { throw 'Résultat non corrélé à cette demande : vérifier le suivi.' }
        $fini = $res.etat -eq 'termine'
        $tropLong = ((Get-Date) - $script:depart).TotalMinutes -gt 10
        if (-not $fini -and -not $tropLong -and $res.etat -ne 'expire') { return }
        $minuterieDemande.Stop()
        $script:demandeEnCours = $false
        Maj-Boutons
        if (-not $fini) {
            $lblDemande.Text = "Production non confirmée : la demande reste réservée. Vérifiez la tâche et $DossierRapports\rapport.log avant une reprise."
            $lblDemande.ForeColor = $rouge
            return
        }
        Journal "rapport a la demande : code $($res.code), $($res.message)"
        $lblDemande.Text = switch ([int]$res.code) {
            0 { 'Rapport produit : ' + $res.message }
            2 { 'Pas de rapport : ' + $res.message + '.' }
            default { 'Échec : ' + $res.message }
        }
        $lblDemande.ForeColor = if ($res.code -eq 0) { $vert } elseif ($res.code -eq 2) { $orange } else { $rouge }
        Maj-Rapports $script:attendu
        $pdf = Join-Path $DossierRapports ($script:attendu + '.pdf')
        if ($res.code -eq 0 -and (Test-Path -LiteralPath $pdf -PathType Leaf)) { Ouvrir-CopieRapport $pdf }
    } catch { $minuterieDemande.Stop(); $script:demandeEnCours = $false; Maj-Boutons; Erreur $_ }
})

# ============================================================ redimensionnement

# Chaque onglet suit l'agrandissement de la fenêtre ; son contrôle élastique
# prend la place gagnée.
Rendre-Extensible $oEtat $lstEtat
$journalEtat.Cadre.Anchor = 'Bottom, Left, Right'
Rendre-Extensible $oPostes $lstPostes
Rendre-Extensible $oReg $null
$cbAcademie.Anchor = 'Top, Left'
Rendre-Extensible $oUni $script:uni.Arbre
$script:uni.Base.Anchor = 'Top, Left, Right'
Rendre-Extensible $oRap $arbreRap

# ================================================================ navigation

# Une entrée par page dans le bandeau, à la place des languettes : l'entrée
# active est éclairée et marquée d'un trait.
$pages = @(
    @{ Onglet = $oEtat; Libelle = 'État'; Titre = 'État de la collecte'; Resume = $null }
    @{ Onglet = $oPostes; Libelle = 'Postes'; Titre = 'Postes muets'; Resume = $null }
    @{ Onglet = $oReg; Libelle = 'Réglages'; Titre = 'Réglages'; Resume = 'Pris en compte au rapport suivant, sans redémarrer.' }
    @{ Onglet = $oUni; Libelle = 'Unités mesurées'; Titre = 'Unités mesurées'; Resume = 'Tout ce que contient l''unité de départ est mesuré, sauf les unités cochées.' }
    @{ Onglet = $oRap; Libelle = 'Rapports'; Titre = 'Rapports'; Resume = 'Classés par année scolaire ; un rapport à la demande sur la période de votre choix.' }
)
$bleuActif = Couleur 12 52 100
$bleuSurvol = Couleur 8 43 84
$script:navigation = @()
$y = 132
foreach ($pg in $pages) {
    $b = New-Object Windows.Forms.Button
    $b.Text = $pg.Libelle; $b.Tag = $pg.Onglet
    $b.Location = Point 0 $y; $b.Size = Taille 230 44
    $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderSize = 0; $b.UseVisualStyleBackColor = $false
    $b.TextAlign = 'MiddleLeft'; $b.Padding = New-Object Windows.Forms.Padding(26, 0, 0, 0)
    $b.Cursor = [Windows.Forms.Cursors]::Hand; $b.TabStop = $false
    $b.Add_Click({ param($s) try { Choisir-Page $s.Tag } catch { Erreur $_ } })
    $b.Add_Paint({
        param($s, $e)
        if ($s.Tag -eq $script:pageActive) {
            $trait = New-Object Drawing.SolidBrush($texteBandeau)
            $e.Graphics.FillRectangle($trait, 0, 8, 4, ($s.Height - 16))
            $trait.Dispose()
        }
    })
    $fenetre.Bandeau.Controls.Add($b)
    $script:navigation += $b
    $y += 46
}

function Maj-Navigation {
    foreach ($b in $script:navigation) {
        $actif = $b.Tag -eq $script:pageActive
        $b.BackColor = if ($actif) { $bleuActif } else { $bleu }
        $b.ForeColor = if ($actif) { $texteClair } else { $texteBandeau }
        $b.Font = if ($actif) { $policeGras } else { $police }
        $b.FlatAppearance.MouseOverBackColor = if ($actif) { $bleuActif } else { $bleuSurvol }
        $b.FlatAppearance.MouseDownBackColor = $bleuActif
        $b.Invalidate()
    }
    $pg = $pages | Where-Object { $_.Onglet -eq $script:pageActive } | Select-Object -First 1
    if (-not $pg) { return }
    $lblTitrePage.Text = $pg.Titre
    # Sans résumé fixe : celui que la page a calculé, en couleur.
    $resume = if ($pg.Resume) { @{ Texte = $pg.Resume; Couleur = $texteGris } }
              elseif ($pg.Onglet -eq $oPostes) { $script:resumePostes } else { $script:resumeEtat }
    $lblResumePage.Text = $resume.Texte; $lblResumePage.ForeColor = $resume.Couleur
}

# ==================================================================== départ

function Choisir-Page {
    param($Page)
    foreach ($c in @($onglets.Controls)) { $c.Visible = ($c -eq $Page) }
    $script:pageActive = $Page
    Maj-Navigation
    switch ($Page) {
        $oEtat { Maj-Etat }
        $oPostes { Maj-Postes -Relire }
        $oReg  { Charger-Reglages }
        $oUni  { Charger-OngletUnites }
        $oRap  { Maj-Rapports }
    }
}
$form.Add_FormClosing({
    param($s, $e)
    if ($script:enCours -or $script:demandeEnCours) {
        [void][Windows.Forms.MessageBox]::Show('Une opération est en cours : attendez sa fin avant de fermer.', 'Chronos', 'OK', 'Information')
        $e.Cancel = $true
    }
})
# Plus grande par défaut que la taille de conception, qui reste le minimum,
# dans la limite de l'écran. Après les ancres : elles se mesurent sur la
# taille de conception.
$ecran = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$form.MinimumSize = Taille ([Math]::Min($form.MinimumSize.Width, $ecran.Width)) ([Math]::Min($form.MinimumSize.Height, $ecran.Height))
$form.Size = Taille ([Math]::Min(1400, [int]($ecran.Width * 0.94))) ([Math]::Min(960, [int]($ecran.Height * 0.94)))
Assombrir $form
$form.Add_Shown({ try { $form.Cursor = 'WaitCursor'; Choisir-Page $oEtat; Charger-Reglages } catch { Erreur $_ } finally { $form.Cursor = 'Default' }; $form.Activate() })
[void]$form.ShowDialog()
exit 0
