#Requires -Version 5.1
<#
    Assistant graphique d'installation de Chronos.

    Lancé par Chronos-Setup.exe, ou par "Installer Chronos.bat" depuis le
    paquet. Montre, fait choisir, puis confie tout ce qui modifie la machine
    ou le domaine à outils\chronos-action.ps1, lancé en arrière-plan : la
    fenêtre reste vivante et affiche son journal en direct.

    Fichier en UTF-8 AVEC BOM, par exception à la règle des scripts en ASCII :
    ses textes sont lus par des techniciens et des non-techniciens, et
    Windows PowerShell 5.1 lit correctement un script UTF-8 qui porte le BOM.

    Tout ce qui se passe est gardé dans Documents\chronos-setup-<date>.txt :
    c'est ce fichier qu'on envoie en cas de problème. Le jeton n'y figure pas.
#>

[CmdletBinding()]
param(
    # Ouvre directement sur la désinstallation.
    [switch] $Desinstaller
)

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

# ------------------------------------------------------------- compte rendu

$script:compteRendu = Join-Path ([Environment]::GetFolderPath('MyDocuments')) ('chronos-setup-{0}.txt' -f (Get-Date -Format 'yyyy-MM-dd-HHmm'))
# Apparence, contrôles, choix des unités, travail en arrière-plan : communs
# avec la console Chronos.
. (Join-Path $ici 'chronos-interface.ps1')
Journal ("Chronos - assistant d'installation, {0}, sur {1} par {2}" -f $Version, $env:COMPUTERNAME,
         [Security.Principal.WindowsIdentity]::GetCurrent().Name)

trap {
    Erreur $_
    exit 1
}

# ----------------------------------------------------------------- état

$script:etat = @{
    Mode = 'Installer'; Machine = $null; Domaine = $null; Deja = @{}
    Resultats = @{}; GpoCreer = $false; GpoLier = $false
}
$script:sequence = @()
$script:position = 0
$script:enCours = $false
$script:travail = $null
$script:pages = @{}

# ----------------------------------------------------------------- fenêtre

$fenetre = Nouvelle-Fenetre "Chronos - installation ($(Numero-Version $Version))" 'occupation des salles' $Version
$form = $fenetre.Fenetre
$gauche = $fenetre.Bandeau
# Tailles de conception posées avant les contrôles : les ancres qui font
# suivre l'agrandissement de la fenêtre s'y mesurent.
$zone = New-Object Windows.Forms.Panel
$zone.Dock = 'Fill'; $zone.Size = Taille 770 620
$bas = New-Object Windows.Forms.Panel
$bas.Dock = 'Bottom'; $bas.Size = Taille 1000 60; $bas.BackColor = $fondClair
$trait = New-Object Windows.Forms.Label
$trait.Dock = 'Top'; $trait.Height = 1; $trait.BackColor = $couleurTrait
$bas.Controls.Add($trait)
# Ordre d'ajout : ce qui remplit d'abord, les bords ensuite.
$form.Controls.Add($zone)
$form.Controls.Add($gauche)
$form.Controls.Add($bas)

# Étapes du bandeau, dessinées : faites, en cours, à venir (Dessiner-Etapes).
$etapes = New-Object Windows.Forms.Panel
$etapes.Location = Point 0 124; $etapes.Size = Taille 230 372; $etapes.BackColor = $bleu
# Double tampon : sans lui, le bandeau clignote à chaque changement de page.
$etapes.GetType().GetProperty('DoubleBuffered', [Reflection.BindingFlags]'Instance, NonPublic').SetValue($etapes, $true, $null)
$gauche.Controls.Add($etapes)
$etapes.Add_Paint({ param($s, $e) try { Dessiner-Etapes $e.Graphics } catch { } })

$btnPrec = Bouton $bas '< Précédent' 560 14 130 34
$btnSuiv = Bouton $bas 'Suivant >' 700 14 130 34 -Principal
$btnAnnuler = Bouton $bas 'Annuler' 858 14 120 34
foreach ($b in $btnPrec, $btnSuiv, $btnAnnuler) { $b.Anchor = 'Top, Right' }
$form.AcceptButton = $null

function Nouvelle-Page {
    param([string] $Nom, [string] $Titre)
    $p = New-Object Windows.Forms.Panel
    $p.Dock = 'Fill'; $p.Visible = $false; $p.AutoScroll = $true
    $p.Size = Taille 770 620
    $zone.Controls.Add($p)
    $t = Etiquette $p $Titre 24 16 720 36
    $t.Font = $policeTitre; $t.ForeColor = $texteClair
    $script:pages[$Nom] = @{ Panel = $p; Titre = $t; Entrer = $null; Valider = $null }
    return $p
}

# ================================================================ pages

# ------------------------------------------------------------------ accueil
$pAcc = Nouvelle-Page 'Accueil' 'Installer Chronos'
Etiquette $pAcc ("Chronos mesure le temps pendant lequel les postes des salles sont réellement utilisés, " +
    "et envoie chaque mois un rapport PDF à l'établissement.`r`n`r`n" +
    "Cet assistant installe le serveur Chronos sur cette machine : il vérifie la machine et son réseau, " +
    "vous fait choisir les unités de l'annuaire à mesurer, puis installe tout. Rien n'est modifié " +
    "avant votre accord, et chaque étape s'affiche.") 24 64 710 110 | Out-Null
# La version qu'on installe, et celle qui tourne déjà s'il y en a une.
$carteVersion = (Nouveau-Cadre $pAcc '' 24 184 710 94 -Fond $fondBleute).Contenu
Etiquette $carteVersion 'Version à installer' 16 10 330 18 -Discret | Out-Null
$lblVersionNouvelle = Etiquette $carteVersion '' 16 30 330 28
$lblVersionNouvelle.Font = New-Object Drawing.Font('Segoe UI', 12, [Drawing.FontStyle]::Bold)
$lblVersionNouvelle.ForeColor = $texteBandeau
$lblVersionTitreInstallee = Etiquette $carteVersion 'Version en service sur cette machine' 360 10 330 18 -Discret
$lblVersionInstallee = Etiquette $carteVersion '' 360 30 330 28
$lblVersionInstallee.Font = New-Object Drawing.Font('Segoe UI', 12, [Drawing.FontStyle]::Bold)
$lblVersionInstallee.ForeColor = $texteGris
$lblVersionNote = Etiquette $carteVersion '' 16 64 680 22
$lblVersionNote.ForeColor = $texteGris
$cadreMode = Nouveau-Cadre $pAcc 'Chronos est déjà installé sur cette machine' 24 294 710 204
$grpMode = $cadreMode.Contenu
$rbInstaller = New-Object Windows.Forms.RadioButton
$rbInstaller.Text = 'Mettre à jour ou réinstaller (les réglages et la base de mesures sont conservés)'
$rbInstaller.Location = Point 16 12; $rbInstaller.Size = Taille 680 24; $rbInstaller.Checked = $true
$rbUnites = New-Object Windows.Forms.RadioButton
$rbUnites.Text = 'Modifier seulement les unités mesurées'
$rbUnites.Location = Point 16 42; $rbUnites.Size = Taille 680 24
$rbDesinst = New-Object Windows.Forms.RadioButton
$rbDesinst.Text = 'Désinstaller Chronos'
$rbDesinst.Location = Point 16 72; $rbDesinst.Size = Taille 680 24
# Reprendre une sauvegarde sur une machine déjà installée (un essai
# précédent, une migration) : la base et les réglages de cette machine sont
# remplacés, et gardés à côté.
$rbRepriseInst = New-Object Windows.Forms.RadioButton
$rbRepriseInst.Text = 'Reprendre une installation sauvegardée (base et réglages d''ici remplacés, gardés à côté)'
$rbRepriseInst.Location = Point 16 102; $rbRepriseInst.Size = Taille 680 24
$grpMode.Controls.AddRange(@($rbInstaller, $rbUnites, $rbDesinst, $rbRepriseInst))
$btnRepriseInst = Bouton $grpMode 'Choisir la sauvegarde…' 36 132 190 30
$btnRepriseInst.Enabled = $false
$lblRepriseInst = Etiquette $grpMode 'Une archive chronos-sauvegarde-<date>.zip, dans le dossier « sauvegardes » du partage des rapports.' 238 130 460 40 -Discret
$rbRepriseInst.Add_CheckedChanged({ $btnRepriseInst.Enabled = $rbRepriseInst.Checked })
$btnRepriseInst.Add_Click({ try { Choisir-Reprise } catch { Erreur $_ } })
# Machine neuve : une nouvelle installation, ou la reprise d'une installation
# sauvegardée (machine refaite ou remplacée), depuis une archive
# chronos-sauvegarde du partage.
$cadreReprise = Nouveau-Cadre $pAcc 'Type d''installation' 24 294 710 134
$grpReprise = $cadreReprise.Contenu
$rbNouvelle = New-Object Windows.Forms.RadioButton
$rbNouvelle.Text = 'Nouvelle installation'
$rbNouvelle.Location = Point 16 10; $rbNouvelle.Size = Taille 680 24; $rbNouvelle.Checked = $true
$rbReprise = New-Object Windows.Forms.RadioButton
$rbReprise.Text = 'Reprendre une installation sauvegardée (machine refaite ou remplacée)'
$rbReprise.Location = Point 16 36; $rbReprise.Size = Taille 680 24
$grpReprise.Controls.AddRange(@($rbNouvelle, $rbReprise))
$btnReprise = Bouton $grpReprise 'Choisir la sauvegarde…' 36 66 190 30
$btnReprise.Enabled = $false
$lblReprise = Etiquette $grpReprise 'Une archive chronos-sauvegarde-<date>.zip, dans le dossier « sauvegardes » du partage des rapports.' 238 64 460 40 -Discret
$rbReprise.Add_CheckedChanged({ $btnReprise.Enabled = $rbReprise.Checked })
$btnReprise.Add_Click({ try { Choisir-Reprise } catch { Erreur $_ } })
$script:DossierReprise = $null

function Choisir-Reprise {
    $d = New-Object Windows.Forms.OpenFileDialog
    $d.Title = 'Chronos : sauvegarde à reprendre'
    $d.Filter = 'Sauvegardes Chronos (chronos-sauvegarde-*.zip)|chronos-sauvegarde-*.zip|Archives (*.zip)|*.zip'
    if ($d.ShowDialog($form) -ne 'OK') { return }
    Charger-Reprise $d.FileName
}

function Charger-Reprise {
    # La sauvegarde est copiée dans un dossier protégé : l'exécutant, élevé, la
    # restaurera depuis là. Sa fiche, ses réglages et ses règles des salles y
    # sont extraits : les pages suivantes s'en remplissent, comme pour une mise
    # à jour, et l'installateur les revoit.
    param([string] $Fichier)
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $dossier = New-DossierProtege 'Chronos-reprise'
    $copie = Join-Path $dossier 'sauvegarde.zip'
    Copy-Item -LiteralPath $Fichier $copie
    $zip = [IO.Compression.ZipFile]::OpenRead($copie)
    try {
        if (-not $zip.GetEntry('occupation.sqlite')) {
            $zip.Dispose(); $zip = $null
            Remove-Item $dossier -Recurse -Force -ErrorAction SilentlyContinue
            throw "« $(Split-Path $Fichier -Leaf) » n'est pas une sauvegarde Chronos : elle ne contient pas de base de mesures."
        }
        foreach ($nom in 'reglages.env', 'site.psd1', 'salles.json', 'mapping.json') {
            $entree = $zip.GetEntry($nom)
            if ($entree) { [IO.Compression.ZipFileExtensions]::ExtractToFile($entree, (Join-Path $dossier $nom), $true) }
        }
    } finally { if ($zip) { $zip.Dispose() } }
    # Les salles de la sauvegarde : la page des unités s'y comparera.
    $script:MappingReprise = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::OrdinalIgnoreCase)
    $fichierMapping = Join-Path $dossier 'mapping.json'
    if (Test-Path $fichierMapping) {
        $lu = Get-Content $fichierMapping -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($pr in $lu.PSObject.Properties) { $script:MappingReprise[$pr.Name] = "$($pr.Value)" }
    }
    if ($script:DossierReprise) { Remove-Item $script:DossierReprise -Recurse -Force -ErrorAction SilentlyContinue }
    $script:DossierReprise = $dossier
    $script:etat.Reprise = $copie
    $script:etat.RepriseNom = Split-Path $Fichier -Leaf
    $r = Lire-Reglages (Join-Path $dossier 'reglages.env')
    $quand = if ($script:etat.RepriseNom -match '(\d{4})-(\d{2})-(\d{2})') { 'du {0}/{1}/{2}' -f $Matches[3], $Matches[2], $Matches[1] } else { '' }
    $texteReprise = if ($r['OCC_NOM_SITE']) { "Sauvegarde $quand, « $($r['OCC_NOM_SITE']) » : réglages, unités et mesures repris ; vous les revoyez à chaque étape." }
                    else { "Sauvegarde $quand : les mesures et les réglages sont repris ; vous les revoyez à chaque étape." }
    foreach ($l in $lblReprise, $lblRepriseInst) { $l.Text = $texteReprise; $l.ForeColor = $texteClair }
    Journal "reprise : $Fichier"
}
$lblAccVersion = Etiquette $pAcc '' 24 560 710 40 -Discret

$script:pages.Accueil.Entrer = {
    $m = Get-EtatMachine
    $script:etat.Machine = $m
    $cadreMode.Cadre.Visible = $m.Installe
    $cadreReprise.Cadre.Visible = -not $m.Installe
    if ($Desinstaller -and $m.Installe) { $rbDesinst.Checked = $true }
    $lblVersionNouvelle.Text = Numero-Version $Version
    $installee = Get-VersionInstallee
    $deja = $m.Installe -or [bool]$installee
    $lblVersionTitreInstallee.Visible = $deja; $lblVersionInstallee.Visible = $deja
    if ($deja) {
        $lblVersionInstallee.Text = if ($installee) { Numero-Version $installee } else { 'inconnue' }
        $lblVersionNote.Text = if ($installee -eq $Version) { 'Même version : l''installation sera refaite à l''identique. Réglages et mesures conservés.' }
                               else { 'Mise à jour : les réglages et la base de mesures sont conservés.' }
    } else {
        $lblVersionNote.Text = 'Première installation sur cette machine.'
    }
    Journal ("versions : a installer {0} ; en service {1}" -f $Version, $(if ($installee) { $installee } else { 'aucune' }))
    $lblAccVersion.Text = "Compte rendu : $script:compteRendu"
}
$script:pages.Accueil.Valider = {
    $mode = 'Installer'
    if ($script:etat.Machine.Installe) {
        if ($rbUnites.Checked) { $mode = 'Unites' } elseif ($rbDesinst.Checked) { $mode = 'Desinstaller' }
    }
    $reprise = if ($script:etat.Machine.Installe) { $rbRepriseInst.Checked } else { $rbReprise.Checked }
    if ($reprise -and -not $script:etat.Reprise) {
        [void][Windows.Forms.MessageBox]::Show('Choisissez d''abord la sauvegarde à reprendre.', 'Chronos', 'OK', 'Information')
        return $false
    }
    if (-not $reprise -and $script:DossierReprise) {
        Remove-Item $script:DossierReprise -Recurse -Force -ErrorAction SilentlyContinue
        $script:DossierReprise = $null; $script:etat.Reprise = $null
    }
    # Les pages se rempliront de nouveau, depuis la sauvegarde ou non.
    $script:etat.Deja.Etablissement = $false
    $script:etat.Deja.Unites = $false
    $script:etat.Mode = $mode
    Journal "mode : $mode"
    Construire-Sequence $mode
    $true
}

# -------------------------------------------------------------- vérifications
$pVer = Nouvelle-Page 'Verifications' 'Vérification de la machine'
$lblVerResume = Etiquette $pVer '' 24 54 710 22 -Gras
$lstVer = Nouvelle-ListeControles $pVer 24 82 710 470
$btnReverifier = Bouton $pVer 'Vérifier à nouveau' 24 564 170 34
$btnToutCorriger = Bouton $pVer 'Tout corriger' 204 564 190 34
# Deux lignes : l'étape en cours peut être longue.
$lblRsat = Etiquette $pVer '' 408 562 326 40
$lblRsat.AutoEllipsis = $true
# Journal de l'installation des outils d'annuaire : une carte sous la liste,
# qui se raccourcit le temps du téléchargement. Posé par-dessus, il restait
# caché derrière la liste.
$journalRsat = Nouveau-Cadre $pVer 'Installation des outils d''annuaire' 24 392 710 160
$journalRsat.Cadre.Visible = $false
# Windows Update ne donne pas de pourcentage : une barre qui défile, l'étape
# et le temps écoulé montrent que ça avance.
$barreRsat = New-Object Windows.Forms.ProgressBar
$barreRsat.Location = Point 10 10; $barreRsat.Size = Taille 690 10; $barreRsat.Style = 'Marquee'; $barreRsat.MarqueeAnimationSpeed = 30
$barreRsat.Anchor = 'Top, Left, Right'
$journalRsat.Contenu.Controls.Add($barreRsat)
$txtRsat = Zone-Texte $journalRsat.Contenu 10 28 690 98 -Mono
$txtRsat.BorderStyle = 'None'; $txtRsat.BackColor = $fondCarte
$txtRsat.Anchor = 'Top, Bottom, Left, Right'

# Corrections sûres et immédiates, proposées d'un clic : chacune a son bouton
# « Corriger », et « Tout corriger » les enchaîne. Ce qui dépend d'un choix
# (déplacer la VM dans l'annuaire, retirer une GPO) est seulement expliqué.
$script:correctionsSures = @{
    Veille = @{ Texte = 'veille et hibernation désactivées sur secteur'; Faire = { Set-AlimentationContinue } }
    Fuseau = @{ Texte = 'fuseau horaire réglé sur Paris'; Faire = { Set-FuseauAttendu } }
    Heure  = @{ Texte = 'heure resynchronisée sur le domaine'; Faire = { Sync-Heure } }
}
$script:aCorriger = @()
$script:bilanVer = @{}
$script:lignesVer = @()
$script:groupeVer = ''
$actionCorriger = { param($s) try { Corriger @($s.Tag) } catch { Erreur $_ } }

function Ligne-Verif {
    # Un contrôle : noté dans le bilan et le compte rendu, puis affiché par
    # Afficher-Verifs. $Correction : le nom d'une correction sûre.
    param([string] $Nom, [string] $Etat, [string] $Detail, [string] $Bouton, [scriptblock] $Action, [string] $Correction)
    $script:bilanVer[$Etat]++
    if ($Correction) {
        $script:aCorriger += $Correction
        $Bouton = 'Corriger'; $Action = $actionCorriger
    }
    Journal ("verification : {0} | {1} | {2}" -f $Nom, $Etat, $Detail)
    $script:lignesVer += [pscustomobject]@{ Groupe = $script:groupeVer; Nom = $Nom; Etat = $Etat; Detail = $Detail
                                            Bouton = $Bouton; Action = $Action; Correction = $Correction }
}

function Afficher-Verifs {
    # Ce qui demande une action d'abord, du plus grave au moins grave ; puis
    # ce qui est conforme, par thème.
    $afficher = { param($l) [void](Ajouter-Controle $lstVer $l.Nom $l.Etat $l.Detail $l.Bouton $l.Action $l.Correction) }
    $aTraiter = @($script:lignesVer | Where-Object { $_.Etat -in 'ECHEC', 'CORRIGER', 'ATTENTION' })
    if ($aTraiter) {
        Ajouter-Groupe $lstVer 'À traiter'
        foreach ($etat in 'ECHEC', 'CORRIGER', 'ATTENTION') { foreach ($l in @($aTraiter | Where-Object { $_.Etat -eq $etat })) { & $afficher $l } }
    }
    $groupes = @($script:lignesVer | ForEach-Object { $_.Groupe } | Select-Object -Unique)
    foreach ($g in $groupes) {
        $lignes = @($script:lignesVer | Where-Object { $_.Groupe -eq $g -and $_.Etat -in 'OK', 'INFO' })
        if (-not $lignes) { continue }
        Ajouter-Groupe $lstVer $g
        foreach ($l in $lignes) { & $afficher $l }
    }
}

function Corriger {
    param([string[]] $Noms)
    $form.Cursor = 'WaitCursor'
    try {
        foreach ($n in $Noms) {
            $c = $script:correctionsSures[$n]
            try {
                & $c.Faire
                Journal "correction : $($c.Texte)"
            } catch {
                Journal "correction impossible ($n) : $($_.Exception.Message)"
                [void][Windows.Forms.MessageBox]::Show("Correction impossible : $($_.Exception.Message)", 'Chronos', 'OK', 'Warning')
            }
        }
    } finally { $form.Cursor = 'Default' }
    Verifier
}

function Activer-Boutons {
    # Les boutons d'un conteneur, et de ce qu'il contient. On ne désactive
    # pas le conteneur lui-même : ses textes s'afficheraient en relief,
    # illisibles sur fond sombre.
    param($Conteneur, [bool] $Actif)
    foreach ($c in @($Conteneur.Controls)) {
        if ($c -is [Windows.Forms.Button]) { $c.Enabled = $Actif }
        if ($c.Controls.Count) { Activer-Boutons $c $Actif }
    }
}

function Montrer-JournalRsat {
    $txtRsat.Clear()
    $barreRsat.Style = 'Marquee'
    if ($journalRsat.Cadre.Visible) { return }
    $journalRsat.Cadre.Visible = $true
    $lstVer.Height = $journalRsat.Cadre.Top - $lstVer.Top - 8
}

function Cacher-JournalRsat {
    if (-not $journalRsat.Cadre.Visible) { return }
    $journalRsat.Cadre.Visible = $false
    $lstVer.Height = $journalRsat.Cadre.Bottom - $lstVer.Top
}

function Installer-Rsat {
    Activer-Boutons $lstVer $false; $btnToutCorriger.Enabled = $false; $btnReverifier.Enabled = $false
    $lblRsat.ForeColor = $texteClair
    Montrer-JournalRsat
    Lancer-Travail 'Rsat' @{} $txtRsat $lblRsat {
        param($code)
        Activer-Boutons $lstVer $true; $btnToutCorriger.Enabled = $true; $btnReverifier.Enabled = $true
        if ($code -eq 0) { $lblRsat.Text = 'Outils installés.'; $lblRsat.ForeColor = $vert; Cacher-JournalRsat; Verifier }
        else {
            $barreRsat.Style = 'Blocks'; $barreRsat.Value = 0
            $lblRsat.Text = 'Échec : voir le journal ci-dessus.'; $lblRsat.ForeColor = $rouge
        }
    }
}

function Verifier {
    $form.Cursor = 'WaitCursor'
    $lstVer.SuspendLayout()
    $script:aCorriger = @()
    $script:bilanVer = @{ OK = 0; CORRIGER = 0; ATTENTION = 0; ECHEC = 0; INFO = 0 }
    $script:lignesVer = @()
    $ok = $false
    try {
        Vider-ListeControles $lstVer
        $m = Get-EtatMachine
        $script:etat.Machine = $m

        $script:groupeVer = 'Machine'
        if ($m.Systeme -match 'Windows 11') { Ligne-Verif 'Système' 'OK' $m.Systeme }
        else { Ligne-Verif 'Système' 'ATTENTION' "$($m.Systeme) : le serveur Chronos est prévu et éprouvé sur Windows 11." }
        if ($m.Administrateur) { Ligne-Verif 'Admin. local' 'OK' 'droits administrateur sur cette machine' }
        else { Ligne-Verif 'Admin. local' 'ECHEC' 'relancez l''assistant en administrateur de cette machine' }
        if ($m.Jointe) { Ligne-Verif 'Jointe au domaine' 'OK' $m.Domaine }
        else {
            Ligne-Verif 'Jointe au domaine' 'ECHEC' 'joignez la machine au domaine, redémarrez-la, puis relancez l''assistant' 'Ouvrir' {
                try { Start-Process 'SystemPropertiesComputerName.exe' } catch { Erreur $_ } }
        }
        $outils = "Outils d'annuaire (RSAT)"
        if (-not $m.ModulesManquants) { Ligne-Verif $outils 'OK' 'ActiveDirectory et GroupPolicy présents' }
        elseif ($m.Jointe -and $m.Administrateur) {
            Ligne-Verif $outils 'ECHEC' ("manquants : {0}. Téléchargés par Windows Update : de quelques minutes à trois quarts d'heure, sans autre affichage que le journal ci-dessous." -f ($m.ModulesManquants -join ', ')) 'Installer' {
                try { Installer-Rsat } catch { Erreur $_ } }
        } else { Ligne-Verif $outils 'ECHEC' ("manquants : {0}" -f ($m.ModulesManquants -join ', ')) }
        $libre = [math]::Round((Get-PSDrive C).Free / 1GB, 1)
        if ($libre -ge 2) { Ligne-Verif 'Espace disque' 'OK' ('{0:N1} Go libres sur C:' -f $libre) }
        else { Ligne-Verif 'Espace disque' 'ATTENTION' ('{0:N1} Go libres sur C: : la base de mesures et les rapports grossissent chaque mois, prévoyez au moins 2 Go.' -f $libre) }
        if (Test-Edge) { Ligne-Verif 'Microsoft Edge' 'OK' 'présent : il imprime les rapports en PDF' }
        else { Ligne-Verif 'Microsoft Edge' 'ATTENTION' 'absent : les rapports partiront sans PDF, en CSV seulement' }

        $ok = $m.Administrateur -and $m.Jointe -and -not $m.ModulesManquants
        $d = $null
        if ($ok) {
            $script:groupeVer = 'Domaine'
            $d = Get-InfosDomaine
            $script:etat.Domaine = $d
            Ligne-Verif 'Domaine' 'OK' $d.Domaine.DNSRoot
            foreach ($c in $d.Controleurs) {
                Ligne-Verif 'Contrôleur de domaine' 'INFO' ('{0} ({1}, {2})' -f $c.HostName, $c.IPv4Address, $c.OperatingSystem)
            }
            if ($d.AdminDomaine) { Ligne-Verif 'Admin. domaine' 'OK' 'administrateur du domaine : la GPO des postes pourra être créée' }
            else { Ligne-Verif 'Admin. domaine' 'ATTENTION' 'pas administrateur du domaine : la GPO des postes sera à créer plus tard, avec un tel compte' }
            $voisins = Get-VoisinsUnite $d.UniteMoi
            if ($voisins) {
                Ligne-Verif 'Unité de cette machine' 'ATTENTION' ("rangée dans « {0} », avec {1} autre(s) poste(s) : exclure cette unité de la mesure les exclurait aussi. Rangez plutôt la VM dans une unité de serveurs." -f (Get-NomCourt $d.UniteMoi), $voisins)
            } else {
                Ligne-Verif 'Unité de cette machine' 'OK' ("rangée dans « {0} », sans autre poste" -f (Get-NomCourt $d.UniteMoi))
            }
        }

        $script:groupeVer = 'Fonctionnement jour et nuit'
        $veille = Get-DelaiVeille $ReglageVeille
        $hiber = Get-DelaiVeille $ReglageHibernation
        if ($null -eq $veille.Minutes) {
            Ligne-Verif 'Veille' 'INFO' 'réglage illisible : vérifiez que la machine ne se met jamais en veille'
        } elseif (-not $veille.Minutes -and -not $hiber.Minutes) {
            Ligne-Verif 'Veille' 'OK' 'jamais de veille ni d''hibernation sur secteur'
        } else {
            $delais = @()
            if ($veille.Minutes) { $delais += "veille après $($veille.Minutes) min" }
            if ($hiber.Minutes) { $delais += "hibernation après $($hiber.Minutes) min" }
            $detail = ($delais -join ', ') + ' : endormie, la VM ne reçoit plus aucun battement.'
            if ($veille.ParGpo -or $hiber.ParGpo) {
                Ligne-Verif 'Veille' 'ATTENTION' ($detail + ' Réglage imposé par une GPO : à retirer de la GPO, une correction ici serait écrasée.')
            } else {
                Ligne-Verif 'Veille' 'CORRIGER' $detail -Correction 'Veille'
            }
        }
        $extinctions = @(Get-ExtinctionsProgrammees)
        if ($extinctions) {
            Ligne-Verif 'Extinction programmée' 'ATTENTION' ("{0} : sans doute une GPO d'extinction des postes, reçue par l'unité de la VM. Éteinte, elle ne mesure plus rien : rangez-la dans une unité que cette GPO n'atteint pas." -f (($extinctions | ForEach-Object { "« $_ »" }) -join ', '))
        } else {
            Ligne-Verif 'Extinction programmée' 'OK' 'aucune tâche d''extinction ni de redémarrage'
        }

        $script:groupeVer = 'Heure'
        $fuseau = Get-TimeZone
        if ($fuseau.Id -eq $FuseauAttendu) { Ligne-Verif 'Fuseau horaire' 'OK' $fuseau.DisplayName }
        else { Ligne-Verif 'Fuseau horaire' 'CORRIGER' ("{0} : les heures des rapports seraient décalées. Correction : Paris, pour un établissement de métropole." -f $fuseau.DisplayName) -Correction 'Fuseau' }
        if ($d -and $d.Controleurs) {
            $dc = $d.Controleurs[0].HostName
            $ecart = Get-EcartHeure $dc
            if ($null -eq $ecart) { Ligne-Verif 'Heure' 'INFO' ("écart avec {0} non mesurable (port 123 filtré ?) : Windows se règle seul sur le domaine" -f $dc) }
            elseif ([math]::Abs($ecart) -le 60) { Ligne-Verif 'Heure' 'OK' ('écart de {0:N1} s avec {1}' -f [math]::Abs($ecart), $dc) }
            else { Ligne-Verif 'Heure' 'CORRIGER' ("{0:N0} s d'écart avec {1} : les battements seraient mal datés, et au-delà de 5 minutes l'annuaire refuse la machine." -f [math]::Abs($ecart), $dc) -Correction 'Heure' }
        }

        $script:groupeVer = 'Installation'
        $occupant = Get-OccupantPort 8080
        if (-not $occupant) { Ligne-Verif 'Port 8080' 'OK' 'libre pour le collecteur' }
        elseif ($occupant.Chronos) { Ligne-Verif 'Port 8080' 'OK' 'occupé par le collecteur de Chronos, déjà installé' }
        else {
            Ligne-Verif 'Port 8080' 'ECHEC' ("déjà pris par {0}{1} : arrêtez ce programme, le collecteur ne pourrait pas démarrer." -f $occupant.Nom, $(if ($occupant.Chemin) { " ($($occupant.Chemin))" } else { '' }))
        }
        $archive = Get-ChildItem $projet -Filter 'python-*-embed-amd64.zip' -File -ErrorAction SilentlyContinue | Select-Object -First 1
        if (Test-Path $Python) { Ligne-Verif 'Python' 'OK' 'Python portable déjà installé' }
        elseif ($archive) { Ligne-Verif 'Python' 'OK' "archive fournie : $($archive.Name)" }
        elseif (Test-AccesPython) { Ligne-Verif 'Python' 'OK' 'python.org joignable : Python sera téléchargé à l''installation (11 Mo)' }
        else { Ligne-Verif 'Python' 'ATTENTION' 'python.org injoignable : ouvrez l''accès, ou déposez l''archive python-...-embed-amd64.zip de python.org à côté du paquet' }
        if ($m.Installe) {
            $v = Get-VersionInstallee
            Ligne-Verif 'Chronos' 'INFO' ('déjà installé ({0}) : réglages et mesures seront conservés' -f $(if ($v) { Numero-Version $v } else { 'version inconnue' }))
        }
    } finally {
        Afficher-Verifs
        $lstVer.ResumeLayout()
        Finir-ListeControles $lstVer
        $form.Cursor = 'Default'
    }
    $script:etat.VerifOk = $ok -and -not $script:bilanVer.ECHEC
    Maj-ResumeVer
    Maj-Boutons
}

function Maj-ResumeVer {
    $b = $script:bilanVer
    $morceaux = @('{0} conforme(s)' -f $b.OK)
    if ($b.CORRIGER) { $morceaux += '{0} à corriger' -f $b.CORRIGER }
    if ($b.ATTENTION) { $morceaux += '{0} à vérifier' -f $b.ATTENTION }
    if ($b.ECHEC) { $morceaux += '{0} bloquant(s)' -f $b.ECHEC }
    $lblVerResume.Text = $morceaux -join '  ·  '
    $lblVerResume.ForeColor = if ($b.ECHEC) { $rouge } elseif ($b.CORRIGER) { $orange } elseif ($b.ATTENTION) { $ambre } else { $vert }
    $btnToutCorriger.Visible = $script:aCorriger.Count -gt 0
    $btnToutCorriger.Text = 'Tout corriger ({0})' -f $script:aCorriger.Count
}

$script:pages.Verifications.Entrer = { Verifier }
$script:pages.Verifications.Valider = {
    if (-not $script:etat.VerifOk) {
        [void][Windows.Forms.MessageBox]::Show('La machine ne remplit pas encore les conditions : voir les lignes marquées d''une croix rouge.', 'Chronos', 'OK', 'Warning')
        return $false
    }
    if ($script:aCorriger.Count) {
        $r = [Windows.Forms.MessageBox]::Show(("{0} point(s) peuvent encore être corrigés d'un clic (« Tout corriger »). Continuer sans les corriger ?" -f $script:aCorriger.Count), 'Chronos', 'YesNo', 'Warning')
        if ($r -ne 'Yes') { return $false }
        Journal 'verification : corrections non appliquees, on continue'
    }
    $true
}
$btnToutCorriger.Add_Click({ try { Corriger $script:aCorriger } catch { Erreur $_ } })
$btnReverifier.Add_Click({ try { Verifier } catch { Erreur $_ } })

# -------------------------------------------------------------------- réseau
$pRes = Nouvelle-Page 'Reseau' 'Réseau de la machine'
$lvRes = Liste $pRes 24 64 710 110 @(@('Carte', 110), @('Adresse', 130), @('Mode', 80), @('Passerelle', 110), @('DNS', 170), @('Profil', 105))
Etiquette $pRes 'Carte du réseau des POSTES (celui des salles) :' 24 186 330 24 -Gras | Out-Null
$cbCarte = New-Object Windows.Forms.ComboBox
$cbCarte.DropDownStyle = 'DropDownList'; $cbCarte.Location = Point 360 183; $cbCarte.Size = Taille 374 26
$pRes.Controls.Add($cbCarte)
Etiquette $pRes 'Adresse fixe du serveur Chronos côté postes :' 24 222 330 24 -Gras | Out-Null
$txtAdresse = Champ $pRes 360 219 180
$lblAdresseAide = Etiquette $pRes ("Réservée dans le DHCP, ou hors de sa plage. Elle sera inscrite dans la GPO des postes : " +
    "ne plus la changer ensuite.") 24 250 710 20 -Discret
Etiquette $pRes 'Corrections proposées :' 24 282 700 24 -Gras | Out-Null
$txtCorr = Zone-Texte $pRes 24 308 710 130
$chkAppliquer = Case $pRes 'Appliquer ces corrections en passant à l''étape suivante' 24 446 700 $true
$lblResNote = Etiquette $pRes '' 24 478 710 80
$lblResNote.ForeColor = $orange

function Texte-Profil {
    param([string] $Profil)
    switch ($Profil) { 'DomainAuthenticated' { 'Domaine' } 'Private' { 'Privé' } 'Public' { 'Public' } default { $Profil } }
}

function Texte-Correction {
    # Les corrections sont des données (Get-PlanReseau) ; leur texte affiché
    # est ici, accentué.
    param($C)
    $carte = $script:etat.Cartes | Where-Object { $_.Index -eq $C.Index } | Select-Object -First 1
    $nom = "carte « $($carte.Alias) »"
    switch ($C.Type) {
        'Adresse' { '{0} : adresse fixe {1}/{2}, {3}' -f $nom, $C.Adresse, $C.Prefixe, $(if ($C.Passerelle) { "passerelle $($C.Passerelle) gardée (seule carte qui sort)" } else { 'sans passerelle' }) }
        'Dns' { '{0} : DNS {1} → {2}' -f $nom, $(if ($carte.Dns) { $carte.Dns -join ' ' } else { 'aucun' }), ($C.Serveurs -join ' ') }
        'Inscription' { '{0} : inscription dans le DNS du domaine {1}' -f $nom, $(if ($C.Valeur) { 'activée' } else { 'désactivée' }) }
        'Profil' { '{0} : profil réseau Public → Privé, pour que le pare-feu laisse passer les postes' -f $nom }
        default { $C.Texte }
    }
}

function Recalculer-Reseau {
    $cartes = $script:etat.Cartes
    if (-not $cartes -or $cbCarte.SelectedIndex -lt 0) { return }
    $c = $cartes[$cbCarte.SelectedIndex]
    $adr = $txtAdresse.Text.Trim()
    $notes = @()
    if ($c.Dhcp) { $notes += "La carte des postes prend son adresse automatiquement ($($c.Adresse)) : elle peut changer, et tous les postes deviendraient muets. Choisissez l'adresse fixe ci-dessus." }
    if ($adr -notmatch '^\d{1,3}(\.\d{1,3}){3}$' -or -not (Test-MemeReseau $adr $c.Adresse $c.Prefixe)) {
        $txtCorr.Text = "Adresse invalide ou hors du réseau de la carte ($($c.Adresse)/$($c.Prefixe))."
        $script:etat.Plan = $null
    } else {
        $plan = Get-PlanReseau $cartes $c.Index $adr $script:etat.Domaine.IpsDc
        $script:etat.Plan = $plan
        $txtCorr.Text = if ($plan.Corrections.Count) { ($plan.Corrections | ForEach-Object { '•  ' + (Texte-Correction $_) }) -join "`r`n" }
                        else { 'Aucune : adresse fixe côté postes, DNS du domaine partout, inscription et profil réseau corrects.' }
        if ($plan.PasserelleGardee -and $cartes.Count -gt 1) { $notes += "La carte des postes porte la seule passerelle : elle est gardée, la machine doit pouvoir sortir." }
        if ($adr -ne $c.Adresse) { $notes += "Si vous êtes connecté en bureau à distance sur $($c.Adresse), la session coupera : reconnectez-vous sur $adr." }
    }
    $lblResNote.Text = $notes -join "`r`n"
}

$script:pages.Reseau.Entrer = {
    $cartes = @(Get-Cartes)
    if (-not $cartes) { throw 'Aucune carte réseau active avec une adresse IPv4.' }
    $script:etat.Cartes = $cartes
    $lvRes.Items.Clear()
    $cbCarte.Items.Clear()
    foreach ($c in $cartes) {
        Ligne-Liste $lvRes @($c.Alias, "$($c.Adresse)/$($c.Prefixe)", $(if ($c.Dhcp) { 'DHCP' } else { 'fixe' }),
                             $(if ($c.Passerelle) { $c.Passerelle } else { 'aucune' }), $(if ($c.Dns) { $c.Dns -join ' ' } else { 'aucun' }), (Texte-Profil $c.Profil))
        [void]$cbCarte.Items.Add(('{0}  ({1})' -f $c.Alias, $c.Adresse))
        Journal ("reseau : {0} {1}/{2} dhcp={3} passerelle={4} dns={5} profil={6}" -f $c.Alias, $c.Adresse, $c.Prefixe, $c.Dhcp, $c.Passerelle, ($c.Dns -join ' '), $c.Profil)
    }
    $proposee = Get-CartePostesProposee $cartes $script:etat.Domaine.IpsDc
    $cbCarte.SelectedIndex = [array]::IndexOf(@($cartes | ForEach-Object { $_.Index }), $proposee.Index)
    $txtAdresse.Text = $proposee.Adresse
    Recalculer-Reseau
}
$cbCarte.Add_SelectedIndexChanged({ try { if ($script:etat.Cartes) { $txtAdresse.Text = $script:etat.Cartes[$cbCarte.SelectedIndex].Adresse; Recalculer-Reseau } } catch { Erreur $_ } })
$txtAdresse.Add_TextChanged({ try { Recalculer-Reseau } catch { } })

$script:pages.Reseau.Valider = {
    $cartes = $script:etat.Cartes
    $c = $cartes[$cbCarte.SelectedIndex]
    $adr = $txtAdresse.Text.Trim()
    if (-not $script:etat.Plan) { [void][Windows.Forms.MessageBox]::Show('Adresse invalide ou hors du réseau de la carte.', 'Chronos', 'OK', 'Warning'); return $false }
    if ($adr -ne $c.Adresse -and -not (Test-AdresseLibre $adr)) {
        [void][Windows.Forms.MessageBox]::Show("$adr répond déjà : un équipement l'utilise. Choisissez-en une autre.", 'Chronos', 'OK', 'Warning')
        return $false
    }
    $plan = $script:etat.Plan
    if ($plan.Corrections.Count) {
        if ($chkAppliquer.Checked) {
            Invoke-CorrectionsReseau $plan.Corrections | ForEach-Object { Journal "reseau corrige : $_" }
            Start-Sleep -Seconds 3
        } else {
            $r = [Windows.Forms.MessageBox]::Show("Continuer sans corriger le réseau ? Les postes risquent de ne pas joindre le serveur.", 'Chronos', 'YesNo', 'Warning')
            if ($r -ne 'Yes') { return $false }
            Journal 'reseau : corrections refusees'
        }
    }
    $script:etat.IpPostes = $adr
    $autres = @($cartes | Where-Object { $_.Index -ne $c.Index })
    $script:etat.IpAdmin = if ($autres) { $autres[0].Adresse } else { $adr }
    $script:etat.IpDc = $plan.DnsVoulus[0]
    $true
}

# ------------------------------------------------------------ établissement
$pEta = Nouvelle-Page 'Etablissement' "Informations de l'établissement"
Etiquette $pEta "Nom de l'établissement, tel qu'il apparaîtra dans les rapports" 24 60 460 22 -Gras | Out-Null
$txtNom = Champ $pEta 24 84 460
Etiquette $pEta 'Académie (calendrier scolaire)' 500 60 234 22 -Gras | Out-Null
$cbAcademie = Liste-Academies $pEta 500 84 234
Etiquette $pEta 'son calendrier se met à jour tout seul' 500 110 234 18 -Discret | Out-Null
Etiquette $pEta 'Adresse(s) de courriel qui recevront les rapports et les alertes' 24 122 700 22 -Gras | Out-Null
$txtDest = Champ $pEta 24 146 460
Etiquette $pEta 'plusieurs adresses possibles, séparées par des virgules' 24 174 700 18 -Discret | Out-Null
Etiquette $pEta 'Destinataire hiérarchique (facultatif) : rapport mensuel seulement, jamais les alertes' 24 200 700 22 -Gras | Out-Null
$txtHier = Champ $pEta 24 224 460
Etiquette $pEta "Domaine de l'expéditeur des courriels" 24 262 700 22 -Gras | Out-Null
$txtExp = Champ $pEta 24 286 460
$btnExp = Bouton $pEta 'Rechercher' 496 284 120 30
$lblExpAide = Etiquette $pEta "Le nom inverse de l'adresse publique de sortie ; jamais le domaine du destinataire (chapitre 12.2)." 24 316 710 18 -Discret
$lblExpAlerte = Etiquette $pEta '' 24 336 710 40
$lblExpAlerte.ForeColor = $orange
$chkExpGarder = Case $pEta 'Garder ce domaine malgré l''avertissement' 24 376 700 $false
$chkExpGarder.Visible = $false
Etiquette $pEta 'Partage où déposer les rapports chaque mois (facultatif)' 24 410 700 22 -Gras | Out-Null
$txtPartage = Champ $pEta 24 434 460
$lblPartAide = Etiquette $pEta '' 24 462 710 40 -Discret
$lblEtaErreur = Etiquette $pEta '' 24 520 710 44
$lblEtaErreur.ForeColor = $rouge

function Chercher-Expediteur {
    $lblExpAide.Text = "Recherche de l'adresse publique de sortie..."
    $form.Refresh()
    $s = Find-SortieReseau
    if ($s -and $s.Nom) {
        $txtExp.Text = $s.Nom
        $lblExpAide.Text = "Sortie par $($s.Ip), nom inverse $($s.Nom). Jamais le domaine du destinataire (chapitre 12.2)."
        Journal "expediteur : sortie $($s.Ip), nom inverse $($s.Nom)"
    } else {
        $lblExpAide.Text = "Adresse de sortie ou nom inverse introuvable : saisissez le domaine (chapitre 12.2)."
    }
}
$btnExp.Add_Click({ try { $form.Cursor = 'WaitCursor'; Chercher-Expediteur } catch { Erreur $_ } finally { $form.Cursor = 'Default' } })
$txtExp.Add_TextChanged({ $chkExpGarder.Visible = $false; $chkExpGarder.Checked = $false; $lblExpAlerte.Text = '' })
$txtPartage.Add_TextChanged({
    $t = $txtPartage.Text.Trim()
    $aide = @()
    if ($t) { $aide += ("Le dépôt se fait avec le compte ordinateur {0}\{1}$ : donnez-lui le droit d'écriture sur ce partage." -f $script:etat.Domaine.Domaine.NetBIOSName, $env:COMPUTERNAME) }
    if ($t -match '^\\\\\d{1,3}(\.\d{1,3}){3}\\') { $aide += "Adresse IP : pas de Kerberos, le compte ordinateur passera en NTLM. Le nom du serveur est plus sûr." }
    $lblPartAide.Text = $aide -join "`r`n"
})

$script:pages.Etablissement.Entrer = {
    if ($script:etat.Deja.Etablissement) { return }
    $script:etat.Deja.Etablissement = $true
    $prec = Get-Precedents
    $txtNom.Text = if ($prec.Reglages['OCC_NOM_SITE']) { $prec.Reglages['OCC_NOM_SITE'] } elseif ($prec.Fiche.NomSite) { $prec.Fiche.NomSite } else { '' }
    $txtDest.Text = if ($prec.Reglages['OCC_MAIL_RAPPORT']) { $prec.Reglages['OCC_MAIL_RAPPORT'] } else { "$($prec.Fiche.MailDestinataire)" }
    $txtHier.Text = "$($prec.Reglages['OCC_MAIL_HIERARCHIE'])"
    $txtPartage.Text = "$($prec.Reglages['OCC_PARTAGE'])"
    Choisir-Academie $cbAcademie "$($prec.Reglages['OCC_ACADEMIE'])"
    if ($prec.Fiche.DomaineExpediteur) { $txtExp.Text = $prec.Fiche.DomaineExpediteur }
    elseif ("$($prec.Reglages['OCC_MAIL_EXPEDITEUR'])" -match '@(.+)$') { $txtExp.Text = $Matches[1] }
    else { Chercher-Expediteur }
}
$script:pages.Etablissement.Valider = {
    $erreurs = @()
    $nom = $txtNom.Text.Trim(); $dest = $txtDest.Text.Trim(); $hier = $txtHier.Text.Trim()
    $exp = $txtExp.Text.Trim(); $part = $txtPartage.Text.Trim()
    $adresse = '[^@\s,;]+@[^@\s,;]+\.[^@\s,;]+'
    if ($nom -notmatch '^[\w .''-]{2,40}$') { $erreurs += "Nom : 2 à 40 caractères, lettres, chiffres, espaces, apostrophe ou tiret." }
    if ($dest -notmatch "^$adresse(\s*,\s*$adresse)*$") { $erreurs += 'Destinataires : une ou plusieurs adresses de courriel, séparées par des virgules.' }
    if ($hier -and $hier -notmatch "^$adresse$") { $erreurs += 'Destinataire hiérarchique : une seule adresse, ou rien.' }
    if ($exp -notmatch '^[a-zA-Z0-9.-]+\.[a-zA-Z]+$') { $erreurs += "Domaine de l'expéditeur : un nom de domaine, par exemple sortie.exemple.fr." }
    if ($part -and $part -notmatch '^\\\\[^\\]+\\.+') { $erreurs += 'Partage : un chemin réseau, par exemple \\serveur\partage$\chronos.' }
    if ($cbAcademie.SelectedIndex -lt 0) { $erreurs += "Académie : celle de l'établissement, pour le calendrier scolaire." }
    $lblEtaErreur.Text = $erreurs -join "`r`n"
    if ($erreurs) { return $false }
    if (-not $chkExpGarder.Checked) {
        $alertes = @(Get-AlertesExpediteur $exp $dest)
        if ($alertes) {
            $lblExpAlerte.Text = 'Attention : ' + ($alertes -join ' ; ')
            $chkExpGarder.Visible = $true
            return $false
        }
    }
    if ($part -and $part -ne $script:etat.PartageVerifie) {
        $form.Cursor = 'WaitCursor'
        try { $etatPart = Get-EtatPartage $part } finally { $form.Cursor = 'Default' }
        Journal "partage $part : $etatPart"
        $raison = switch ($etatPart) {
            'Serveur'     { 'le serveur ne répond pas sur le port des partages Windows (445)' }
            'Introuvable' { "ce partage, ou ce dossier, n'existe pas sur le serveur" }
            default       { '' }
        }
        if ($raison) {
            $texte = ("Partage des rapports : {0}`r`n`r`nIntrouvable : {1}. Vérifiez l'orthographe : un tiret bas n'est pas un tiret.`r`n`r`n" +
                      "Tel quel, le dépôt des rapports et des sauvegardes échouerait chaque mois, sans autre signe que leur absence " +
                      "(le courriel part quand même). Continuer quand même ?") -f $part, $raison
            $r = [Windows.Forms.MessageBox]::Show($texte, 'Chronos', 'YesNo', 'Warning', 'Button2')
            if ($r -ne 'Yes') { [void]$txtPartage.Focus(); return $false }
        }
        $script:etat.PartageVerifie = $part
    }
    $script:etat.NomSite = $nom; $script:etat.Destinataires = $dest; $script:etat.Hierarchie = $hier
    $script:etat.Expediteur = $exp; $script:etat.Partage = $part
    $script:etat.Academie = "$($cbAcademie.SelectedItem)"
    Journal ("etablissement : nom '{0}', expediteur {1}, hierarchie {2}, partage {3}, academie {4}" -f $nom, $exp, $(if ($hier) { 'oui' } else { 'non' }),
             $(if ($part) { $part } else { 'aucun' }), $script:etat.Academie)
    $true
}

# ------------------------------------------------- console d'administration
$pCon = Nouvelle-Page 'Console' "Console d'administration (facultatif)"
Etiquette $pCon ("Une console d'administration, outil tiers facultatif, peut demander un rapport à Chronos et ouvrir ceux qu'il a produits, par le réseau d'administration, " +
    "sans ouvrir de session sur cette machine. Les demandes sont signées avec une clé propre à ce site : elle ne circule jamais sur " +
    "le réseau, et ce serveur n'accepte que l'adresse de la console. Laissez les deux champs vides pour ne pas activer cette fonction.") 24 60 710 84 | Out-Null
Etiquette $pCon 'Adresse(s) de la console d''administration' 24 156 700 22 -Gras | Out-Null
$txtConIps = Champ $pCon 24 180 460
Etiquette $pCon "L'adresse de la console sur le réseau d'administration (celui de la seconde carte de cette machine). Plusieurs adresses, ou un réseau (10.20.0.0/24), séparés par des virgules." 24 210 710 36 -Discret | Out-Null
Etiquette $pCon "Clé d'administration de ce site" 24 256 700 22 -Gras | Out-Null
$txtConCle = Champ $pCon 24 280 460
$txtConCle.UseSystemPasswordChar = $true
$chkConVoir = Case $pCon 'Afficher la clé' 496 278 200 $false
$chkConVoir.Add_CheckedChanged({ $txtConCle.UseSystemPasswordChar = -not $chkConVoir.Checked })
Etiquette $pCon "La même valeur doit être saisie dans la console d'administration. Une clé distincte par site est recommandée : si l'une est connue, les autres sites restent protégés." 24 310 710 36 -Discret | Out-Null
$btnConGen = Bouton $pCon 'Générer une clé' 24 358 170 32
$lblConGen = Etiquette $pCon '' 206 358 530 44 -Discret
$lblConErreur = Etiquette $pCon '' 24 520 710 60
$lblConErreur.ForeColor = $rouge

$btnConGen.Add_Click({
    try {
        if ($txtConCle.Text.Trim()) {
            $r = [Windows.Forms.MessageBox]::Show("Une clé est déjà saisie. En générer une autre coupe la console de ce serveur, et de tout autre serveur Chronos qui porte l'ancienne. Remplacer quand même ?", 'Chronos', 'YesNo', 'Warning', 'Button2')
            if ($r -ne 'Yes') { return }
        }
        $txtConCle.Text = Nouvelle-CleAdmin
        $chkConVoir.Checked = $true
        $lblConGen.Text = "Clé générée. Copiez-la maintenant dans la console d'administration, pour ce site."
        Journal 'console : cle d''administration generee'
    } catch { Erreur $_ }
})

$script:pages.Console.Entrer = {
    if ($script:etat.Deja.Console) { return }
    $script:etat.Deja.Console = $true
    $prec = Get-Precedents
    $txtConIps.Text = "$($prec.Reglages['OCC_ADMIN_IPS'])"
    $txtConCle.Text = "$($prec.Reglages['OCC_TOKEN_ADMIN'])"
}
$script:pages.Console.Valider = {
    $ips = $txtConIps.Text.Trim(); $cle = $txtConCle.Text.Trim()
    $erreurs = @()
    if ($ips -or $cle) {
        if (-not $ips) { $erreurs += "Adresse de la console : indiquez-la, ou videz aussi la clé pour ne pas activer cette fonction." }
        elseif (-not (Test-IpsAdmin $ips)) { $erreurs += "Adresse(s) de la console : des adresses IPv4 ou des réseaux (10.20.0.30, 10.20.0.0/24), séparés par des virgules." }
        if (-not $cle) { $erreurs += "Clé : collez la clé de ce site saisie dans la console d'administration, ou générez-en une." }
        elseif (-not (Test-CleAdmin $cle)) { $erreurs += "Clé : de 24 à 128 caractères, lettres, chiffres et . _ ~ + = / - (ni espace ni #)." }
    }
    $lblConErreur.Text = $erreurs -join "`r`n"
    if ($erreurs) { return $false }
    $script:etat.AdminIps = (@(Split-IpsAdmin $ips) -join ', ')
    $script:etat.CleAdmin = $cle
    # La clé n'est jamais écrite dans le compte rendu.
    Journal ("console : adresses {0}, cle {1}" -f $(if ($ips) { $script:etat.AdminIps } else { 'aucune' }), $(if ($cle) { 'definie' } else { 'aucune' }))
    $true
}

# -------------------------------------------------------------------- unités
$pUni = Nouvelle-Page 'Unites' 'Unités à exclure de la mesure'
Nouveau-ChoixUnites $pUni 58

$script:pages.Unites.Entrer = {
    if ($script:etat.Deja.Unites) { return }
    $script:etat.Deja.Unites = $true
    $script:etat.Postes = @(Get-ADComputer -Filter 'Enabled -eq $true')
    $prec = (Get-Precedents).Salles
    $dom = $script:etat.Domaine.Domaine.DistinguishedName
    $base = if ($prec -and $prec.BaseDN) { $prec.BaseDN } else { Get-UniteDepartProposee $script:etat.Postes $script:etat.Domaine.UniteMoi $dom }
    $script:uni.Base.Text = $base
    Journal ("unites : {0} comptes ordinateurs actifs, unite de depart proposee {1}" -f $script:etat.Postes.Count, $base)
    Charger-Unites $base $prec
}
$script:pages.Unites.Valider = {
    $c = Valider-ChoixUnites
    if (-not $c) { return $false }
    # Reprise : les noms de salle doivent rester ceux de la sauvegarde, sinon
    # l'historique d'une salle serait coupé en deux dans le bilan de l'année.
    if ($script:etat.Reprise -and $script:MappingReprise -and $script:MappingReprise.Count) {
        $e = Get-EcartsSalles $script:etat.Postes $c.Base @($c.Exclusions) $c.Regrouper @($c.Intactes) $script:MappingReprise
        foreach ($k in $e.Renommees.Keys) { Journal ("reprise, salle renommee : {0} ({1} poste(s))" -f $k, $e.Renommees[$k]) }
        if ($e.Perdus) { Journal ("reprise, postes plus mesures : " + ($e.Perdus -join ', ')) }
        Journal ("reprise : {0} postes mesures, {1} nouveaux depuis la sauvegarde" -f $e.Postes, $e.Nouveaux)
        if ($e.Renommees.Count -or $e.Perdus.Count) {
            $texte = @()
            if ($e.Renommees.Count) {
                $texte += "Par rapport à la sauvegarde, $($e.Renommees.Count) nom(s) de salle changerai(en)t :"
                $texte += @($e.Renommees.Keys | Select-Object -First 12 | ForEach-Object { '    {0}   ({1} poste(s))' -f ($_ -replace ' -> ', '  →  '), $e.Renommees[$_] })
                if ($e.Renommees.Count -gt 12) { $texte += '    …' }
                $texte += '', "Les mesures déjà faites gardent l'ancien nom : ces salles apparaîtraient en double dans le bilan de l'année. Ajustez les unités exclues et les regroupements pour retrouver les mêmes noms."
            }
            if ($e.Perdus.Count) {
                $texte += '', ("{0} poste(s) de la sauvegarde ne seraient plus mesurés (exclus, ou retirés de l'annuaire depuis)." -f $e.Perdus.Count)
            }
            $texte += '', 'Le détail est dans le compte rendu. Continuer quand même ?'
            $r = [Windows.Forms.MessageBox]::Show(($texte -join "`r`n"), 'Chronos', 'YesNo', 'Warning', 'Button2')
            if ($r -ne 'Yes') { return $false }
        }
    }
    $script:etat.Exclusions = $c.Exclusions
    $script:etat.Regrouper = $c.Regrouper
    $script:etat.Intactes = $c.Intactes
    $true
}

# ------------------------------------------------------------- récapitulatif
$pRec = Nouvelle-Page 'Recapitulatif' 'Récapitulatif'
$lstRec = Nouvelle-ListeControles $pRec 24 64 710 380
$lblRecInstalle = Etiquette $pRec ("Seront installés sur cette machine : Python portable, le collecteur et ses tâches, un compte local " +
    "pour le PDF, la règle de pare-feu, l'export nocturne des salles, et l'icône « Chronos » sur le bureau " +
    "(état, réglages, unités mesurées, rapports). La GPO des postes vient après, avec votre accord.") 24 454 710 56
$chkPython = Case $pRec 'Télécharger Python portable depuis python.org (environ 11 Mo, signature vérifiée)' 24 516 710 $true
Etiquette $pRec ("Les courriels seront réels : alertes de la veille dès aujourd'hui si la collecte décroche, " +
    "et le premier rapport au début du mois prochain.") 24 550 710 40 -Discret | Out-Null

$script:pages.Recapitulatif.Entrer = {
    $archive = Get-ChildItem $projet -Filter 'python-*-embed-amd64.zip' -File -ErrorAction SilentlyContinue | Select-Object -First 1
    $chkPython.Visible = -not (Test-Path $Python) -and -not $archive
    $b = Get-Bilan $script:etat.Unites $script:etat.Exclusions $script:etat.Regrouper @($script:etat.Intactes)
    $lstRec.SuspendLayout()
    Vider-ListeControles $lstRec
    Ajouter-Valeur $lstRec 'Version à installer' (Numero-Version $Version)
    if ($script:etat.Reprise) {
        Ajouter-Valeur $lstRec 'Reprise' ("$($script:etat.RepriseNom) : mesures, postes et réglages")
    }
    Ajouter-Valeur $lstRec 'Établissement' $script:etat.NomSite
    Ajouter-Valeur $lstRec 'Domaine' $script:etat.Domaine.Domaine.DNSRoot
    Ajouter-Valeur $lstRec 'Adresse côté postes' "$($script:etat.IpPostes):8080"
    Ajouter-Valeur $lstRec 'Destinataires' $script:etat.Destinataires
    Ajouter-Valeur $lstRec 'Destinataire hiérarchique' $(if ($script:etat.Hierarchie) { $script:etat.Hierarchie } else { 'aucun' })
    Ajouter-Valeur $lstRec 'Expéditeur' "chronos@$($script:etat.Expediteur)"
    Ajouter-Valeur $lstRec 'Partage des rapports' $(if ($script:etat.Partage) { $script:etat.Partage } else { 'aucun' })
    Ajouter-Valeur $lstRec 'Console d''administration' $(if ($script:etat.CleAdmin) { "adresse(s) $($script:etat.AdminIps), clé saisie" } else { 'non activée' })
    Ajouter-Valeur $lstRec 'Académie (calendrier)' $script:etat.Academie
    Ajouter-Valeur $lstRec 'Unité de départ' $script:etat.Base
    Ajouter-Valeur $lstRec 'Mesure' "$($b.Salles) salles, $($b.Postes) postes"
    if (@($script:etat.Intactes).Count) {
        Ajouter-Valeur $lstRec 'Unités laissées à part' (@($script:etat.Intactes) -join ', ')
    }
    $lstRec.ResumeLayout()
    Finir-ListeControles $lstRec
}
$script:pages.Recapitulatif.Valider = {
    $script:etat.TelechargerPython = $chkPython.Visible -and $chkPython.Checked
    if ($chkPython.Visible -and -not $chkPython.Checked) {
        [void][Windows.Forms.MessageBox]::Show("Sans Python, rien ne peut être installé. Autorisez le téléchargement, ou déposez l'archive python-...-embed-amd64.zip de python.org à côté du paquet.", 'Chronos', 'OK', 'Warning')
        return $false
    }
    Attendre-SiteLibre
}

function Attendre-SiteLibre {
    # L'installation remplace la copie du site, d'où tourne la console
    # Chronos. Ouverte, elle y garde des fichiers, et l'installation échouait
    # en cours de route : on le dit avant de commencer.
    while ($true) {
        $p = @(Get-ProcessusSite)
        if (-not $p) { return $true }
        Journal ('copie du site occupee : ' + (($p | ForEach-Object { '{0} ({1})' -f $_.Nom, $_.Id }) -join ', '))
        $qui = $p[0].Nom
        $qui = $qui.Substring(0, 1).ToUpper() + $qui.Substring(1)
        $texte = ("{0} tourne depuis {1}, que l'installation doit remplacer.`r`n`r`n" +
                  "Fermez-la, puis cliquez sur « Réessayer ». Si vous ne la trouvez pas, elle est peut-être ouverte " +
                  "dans une autre session : Gestionnaire des tâches, onglet Utilisateurs.") -f $qui, $DossierCopie
        $r = [Windows.Forms.MessageBox]::Show($texte, 'Chronos', 'RetryCancel', 'Warning')
        if ($r -ne 'Retry') { return $false }
    }
}

# ----------------------------------------------------------------- travail
$pTra = Nouvelle-Page 'Travail' 'Installation'
$lblTraStatut = Etiquette $pTra '' 24 60 710 24 -Gras
$barre = New-Object Windows.Forms.ProgressBar
$barre.Location = Point 24 90; $barre.Size = Taille 710 16; $barre.Style = 'Marquee'; $barre.MarqueeAnimationSpeed = 30
$pTra.Controls.Add($barre)
$txtTra = Zone-Texte $pTra 24 116 710 430 -Mono
$lblTraFin = Etiquette $pTra '' 24 552 710 44
$titresTravail = @{
    Installer    = 'Installation'
    Unites       = 'Mise à jour des unités mesurées'
    Gpo          = 'Déploiement sur les postes'
    Desinstaller = 'Désinstallation'
}

function Parametres-Action {
    param([string] $Action)
    switch ($Action) {
        'Installer' {
            return @{
                NomSite = $script:etat.NomSite; DomaineFqdn = $script:etat.Domaine.Domaine.DNSRoot
                DomaineDn = $script:etat.Domaine.Domaine.DistinguishedName; IpDc = $script:etat.IpDc
                IpPostes = $script:etat.IpPostes; IpAdmin = $script:etat.IpAdmin
                Destinataires = $script:etat.Destinataires; Hierarchie = $script:etat.Hierarchie
                DomaineExpediteur = $script:etat.Expediteur; Partage = $script:etat.Partage
                BaseDN = $script:etat.Base; Exclusions = @($script:etat.Exclusions); Regrouper = $script:etat.Regrouper
                Intactes = @($script:etat.Intactes)
                Reprise = $script:etat.Reprise
                TelechargerPython = [bool]$script:etat.TelechargerPython
                Academie = $script:etat.Academie
                AdminIps = "$($script:etat.AdminIps)"; CleAdmin = "$($script:etat.CleAdmin)"
            }
        }
        'Unites' { return @{ BaseDN = $script:etat.Base; Exclusions = @($script:etat.Exclusions); Regrouper = $script:etat.Regrouper; Intactes = @($script:etat.Intactes) } }
        'Gpo' {
            return @{ BaseDN = $script:etat.Base; Lier = $script:etat.GpoLier; LierBloquees = $script:etat.GpoLierBloquees
                      Bloquees = @($script:etat.Bloquees | ForEach-Object { $_.Dn }) }
        }
        'Desinstaller' { return @{ SupprimerDonnees = [bool]$script:etat.SupprimerDonnees; RetirerPostes = [bool]$script:etat.RetirerPostes } }
    }
}

$script:pages.Travail.Entrer = {
    param($elt)
    $action = $elt.Action
    $script:pages.Travail.Titre.Text = $titresTravail[$action]
    if ($script:etat.Resultats[$action] -eq 0) { return }   # déjà fait avec succès : on ne refait pas
    $txtTra.Clear()
    $lblTraFin.Text = ''
    $barre.Style = 'Marquee'
    $lblTraStatut.ForeColor = $texteClair
    $script:etat.ActionCourante = $action
    Lancer-Travail $action (Parametres-Action $action) $txtTra $lblTraStatut {
        param($code)
        $action = $script:etat.ActionCourante
        $script:etat.Resultats[$action] = $code
        $barre.Style = 'Blocks'
        if ($code -eq 0) {
            $barre.Value = 100
            $lblTraStatut.Text = 'Terminé.'
            $lblTraStatut.ForeColor = $vert
            $lblTraFin.Text = 'Cliquez sur « Suivant ».'
        } else {
            $barre.Value = 0
            $lblTraStatut.Text = 'Échec : voir le journal ci-dessus.'
            $lblTraStatut.ForeColor = $rouge
            $lblTraFin.Text = if ($action -in 'Installer', 'Unites') {
                "Vous pouvez revenir en arrière, corriger, puis relancer : les étapes déjà faites seront reprises sans dommage. Le compte rendu complet : $script:compteRendu"
            } else { "Le compte rendu complet : $script:compteRendu" }
        }
    }
}
$script:pages.Travail.Valider = { param($elt) $script:etat.Resultats[$elt.Action] -eq 0 }

# ---------------------------------------------------------------------- GPO
$pGpo = Nouvelle-Page 'Gpo' 'GPO des postes'
$lblGpoEtat = Etiquette $pGpo '' 24 60 710 120
$chkGpoCreer = Case $pGpo 'Créer ou mettre à jour la GPO « chronos » et déposer les scripts des postes dans NETLOGON' 24 190 710 $true
$chkGpoLier = Case $pGpo '' 24 222 710 $false
$chkGpoBloq = Case $pGpo '' 48 254 686 $false
$lblGpoConseil = Etiquette $pGpo ("Conseil : laissez la GPO non liée pour commencer. Liez-la ensuite, dans la console de gestion " +
    "des stratégies de groupe, à l'unité d'UNE salle ; vérifiez un poste (chapitre 10.5) ; puis élargissez. " +
    "La tâche des postes se retire d'elle-même si la GPO est un jour supprimée.") 24 292 710 80 -Discret
$lblGpoBloq = Etiquette $pGpo '' 24 380 710 170
$chkGpoLier.Add_CheckedChanged({ $chkGpoBloq.Enabled = $chkGpoLier.Checked -and [bool]$script:etat.Bloquees; if (-not $chkGpoLier.Checked) { $chkGpoBloq.Checked = $false } })
$chkGpoCreer.Add_CheckedChanged({ $chkGpoLier.Enabled = $chkGpoCreer.Checked; if (-not $chkGpoCreer.Checked) { $chkGpoLier.Checked = $false } })

$script:pages.Gpo.Entrer = {
    if ($script:etat.Deja.Gpo) { return }
    $script:etat.Deja.Gpo = $true
    $chkGpoLier.Text = "Lier la GPO à $($script:etat.Base) : TOUTES les salles mesurées la reçoivent"
    if (-not $script:etat.Domaine.AdminDomaine) {
        $lblGpoEtat.Text = "Ce compte n'administre pas le domaine : la GPO ne peut pas être créée ici. Relancez l'assistant plus tard avec un compte d'administration du domaine (« Mettre à jour ») : le reste sera simplement vérifié."
        $lblGpoEtat.ForeColor = $orange
        foreach ($c in $chkGpoCreer, $chkGpoLier, $chkGpoBloq) { $c.Checked = $false; $c.Enabled = $false }
        return
    }
    # Les plus grandes salles mesurées : là où un bouclage posé plus bas se verrait.
    $sallesDn = @($script:etat.Unites | Where-Object { Get-NomSalle $_.Nom $script:etat.Exclusions $script:etat.Regrouper } |
                  Sort-Object Postes -Descending | ForEach-Object { $_.Dn })
    $bouclage = Get-BouclagePostes $script:etat.Base $sallesDn
    $script:etat.Bouclage = $bouclage
    $script:etat.Bloquees = @(Get-UnitesBloquees $script:etat.Unites $script:etat.Base $script:etat.Exclusions $script:etat.Regrouper)
    $texte = @()
    if ($bouclage -and $bouclage.Partiel) {
        $texte += ("Bouclage en mode $($bouclage.Mode), par la GPO « $($bouclage.Gpo) », trouvé sur $($bouclage.Avec) des $($bouclage.Vues) plus grandes salles seulement : " +
                   "vérifiez qu'il couvre toutes les salles mesurées, sinon la tâche n'atteindra pas les utilisateurs des autres.")
        $lblGpoEtat.ForeColor = $orange
    } elseif ($bouclage) {
        $texte += "Bouclage en mode $($bouclage.Mode), par la GPO « $($bouclage.Gpo) » : liée aux unités des postes, la tâche atteindra tout utilisateur de ces postes."
        $lblGpoEtat.ForeColor = $texteClair
    } else {
        $texte += ("Aucun bouclage (loopback) trouvé pour ces postes, ni sur l'unité de départ ni sur les plus grandes salles : liée à leurs unités, la GPO n'atteindra pas les utilisateurs. " +
                   "Activez le bouclage dans une GPO des postes avant de la lier : en mode Fusionner s'il n'y en a aucun ; un mode Remplacer déjà en place convient aussi.")
        $lblGpoEtat.ForeColor = $orange
    }
    # Une GPO qui interdit PowerShell laisse les salles à 0 % sans le moindre signal.
    $lblGpoEtat.Text = 'Lecture des stratégies de groupe...'
    [Windows.Forms.Application]::DoEvents()
    $script:etat.Restrictions = @()
    try {
        $script:etat.Restrictions = @(Get-GposQuiBloquent)
        foreach ($r in $script:etat.Restrictions) {
            Journal ("gpo : '{0}' interdit {1} ; liee a {2}" -f $r.Gpo, ($r.Programmes -join ', '), (@($r.Liens) -join ', '))
        }
        if ($script:etat.Restrictions) {
            # Un seul exemple à l'écran : la place est comptée, le compte rendu dit tout.
            $r = $script:etat.Restrictions[0]
            $unites = (@($r.Liens) | Select-Object -First 2) -join ', '
            if (@($r.Liens).Count -gt 2) { $unites += " et $(@($r.Liens).Count - 2) autre(s)" }
            $autres = if ($script:etat.Restrictions.Count -gt 1) { " $($script:etat.Restrictions.Count - 1) autre(s) GPO aussi : voir le compte rendu." } else { '' }
            $texte += ("ATTENTION : la GPO « $($r.Gpo) » interdit $($r.Programmes -join ', ') (liée à $unites). " +
                       "Ces postes ou comptes ne seront jamais mesurés : retirez ce programme de sa liste, ou la liaison.$autres")
            $lblGpoEtat.ForeColor = $orange
        }
        if (-not $script:etat.Restrictions) { Journal 'gpo : aucune strategie n''interdit powershell.exe ni wscript.exe' }
    } catch {
        $texte += "Les stratégies qui interdiraient PowerShell n'ont pas pu être vérifiées : $($_.Exception.Message)"
        $lblGpoEtat.ForeColor = $orange
        Journal "gpo : restrictions non verifiees : $($_.Exception.Message)"
    }
    $lblGpoEtat.Text = $texte -join "`r`n"
    if ($script:etat.Bloquees) {
        $chkGpoBloq.Text = "Lier aussi directement aux $($script:etat.Bloquees.Count) unité(s) mesurée(s) qui bloquent l'héritage"
        $lblGpoBloq.Text = "Unités mesurées qui bloquent l'héritage (une GPO liée plus haut ne les atteint pas) :`r`n" +
            (($script:etat.Bloquees | ForEach-Object { '  - ' + $_.Nom }) -join "`r`n")
    } else {
        $chkGpoBloq.Visible = $false
        $lblGpoBloq.Text = "Aucune unité mesurée ne bloque l'héritage."
    }
    $chkGpoBloq.Enabled = $false
    Journal ("gpo : bouclage {0} ; unites a heritage bloque : {1}" -f $(if ($bouclage) { "$($bouclage.Mode) ($($bouclage.Gpo))" + $(if ($bouclage.Partiel) { ", sur $($bouclage.Avec) salle(s) sur $($bouclage.Vues)" } else { '' }) } else { 'aucun' }),
             $(if ($script:etat.Bloquees) { ($script:etat.Bloquees | ForEach-Object { $_.Nom }) -join ', ' } else { 'aucune' }))
}
$script:pages.Gpo.Valider = {
    $script:etat.GpoCreer = $chkGpoCreer.Checked
    $script:etat.GpoLier = $chkGpoCreer.Checked -and $chkGpoLier.Checked
    $script:etat.GpoLierBloquees = $script:etat.GpoLier -and $chkGpoBloq.Checked
    if ($script:etat.GpoLier) {
        $message = "La GPO sera liée à $($script:etat.Base) : tous les postes des salles mesurées recevront la tâche à leur prochaine ouverture de session."
        if (-not $script:etat.Bouclage) { $message += "`r`n`r`nAucun bouclage n'a été trouvé : la tâche risque de n'atteindre personne." }
        if ($script:etat.Restrictions) { $message += "`r`n`r`nUne GPO interdit PowerShell ou l'hôte de scripts : les salles concernées resteront à 0 %." }
        $r = [Windows.Forms.MessageBox]::Show("$message`r`n`r`nConfirmer ?", 'Chronos', 'YesNo', 'Warning')
        if ($r -ne 'Yes') { return $false }
    }
    Journal ("gpo : creer {0}, lier {1}, lier les bloquees {2}" -f $script:etat.GpoCreer, $script:etat.GpoLier, $script:etat.GpoLierBloquees)
    $true
}

# -------------------------------------------------------------- désinstallation
$pDes = Nouvelle-Page 'Desinstallation' 'Désinstaller Chronos'
Etiquette $pDes ("Seront retirés de cette machine : le collecteur, ses tâches, son compte local, sa règle de pare-feu, " +
    "l'export des salles, le code et Python.`r`n`r`nPar défaut, le déploiement des postes reste en place : " +
    "vous pourrez réinstaller le serveur sans refaire la GPO. Les postes continueront de tenter leurs envois pendant l'arrêt.`r`n`r`n" +
    "Le réseau de la machine n'est pas modifié.") 24 64 710 142 | Out-Null
$chkDesPostes = Case $pDes 'Retirer aussi le déploiement des postes (GPO et script NETLOGON)' 24 212 710 $false
$lblDesDomaine = Etiquette $pDes '' 48 244 686 44
$majDesDomaine = {
    if (-not $chkDesPostes.Checked) {
        $lblDesDomaine.Text = 'Serveur uniquement : aucune modification du domaine, de la GPO ou de NETLOGON.'
        return
    }
    $modules = -not @('ActiveDirectory', 'GroupPolicy' | Where-Object { -not (Get-Module -ListAvailable -Name $_) })
    $lblDesDomaine.Text = if ($modules -and (Test-AdminDomaine)) { 'La GPO et le script NETLOGON seront retirés ; les postes retireront leur tâche au rafraîchissement.' }
                          else { 'Ce compte ne peut pas retirer le déploiement : il restera à traiter depuis un compte qui administre le domaine.' }
}
$chkDesPostes.Add_CheckedChanged($majDesDomaine)
$chkDesDonnees = Case $pDes 'Supprimer aussi la base de mesures, les rapports et la configuration (définitif)' 24 296 710 $false
$lblDesDonnees = Etiquette $pDes '' 48 324 686 40
$lblDesDonnees.ForeColor = $rouge
$chkDesDonnees.Add_CheckedChanged({ $lblDesDonnees.Text = if ($chkDesDonnees.Checked) { 'Les mesures seront perdues définitivement, sans possibilité de retour.' } else { '' } })
$script:pages.Desinstallation.Entrer = $majDesDomaine
$script:pages.Desinstallation.Valider = {
    $perimetre = if ($chkDesPostes.Checked) { 'le serveur Chronos et le déploiement des postes' } else { 'le serveur Chronos uniquement (déploiement des postes conservé)' }
    $r = [Windows.Forms.MessageBox]::Show("Désinstaller $perimetre maintenant ?", 'Chronos', 'YesNo', 'Warning')
    if ($r -ne 'Yes') { return $false }
    if (-not (Attendre-SiteLibre)) { return $false }
    $script:etat.RetirerPostes = $chkDesPostes.Checked
    $script:etat.SupprimerDonnees = $chkDesDonnees.Checked
    Journal "desinstallation : retrait des postes $($chkDesPostes.Checked), suppression des donnees $($chkDesDonnees.Checked)"
    $true
}

# ---------------------------------------------------------------------- fin
$pFin = Nouvelle-Page 'Fin' 'Terminé'
$txtFin = Zone-Texte $pFin 24 64 710 330
$txtFin.Font = $police; $txtFin.WordWrap = $true; $txtFin.ScrollBars = 'Vertical'
$btnAttendre = Bouton $pFin 'Attendre le premier battement' 24 404 260 34
$lblAttendre = Etiquette $pFin '' 296 410 440 24 -Gras
$btnCompte = Bouton $pFin 'Ouvrir le compte rendu' 24 448 260 34
$btnEtat = Bouton $pFin 'Ouvrir la console Chronos' 296 448 260 34
$minuterieAttente = New-Object Windows.Forms.Timer
$minuterieAttente.Interval = 15000

$btnCompte.Add_Click({ try { Start-Process notepad.exe $script:compteRendu } catch { Erreur $_ } })
# La console installée : état, salles en direct, réglages, rapports.
$btnEtat.Add_Click({ try { Start-Process wscript.exe ('"{0}"' -f (Join-Path $DossierCopie 'outils\console-chronos.vbs')) } catch { Erreur $_ } })
$btnAttendre.Add_Click({
    try {
        $s = Get-EtatCollecteur
        $script:etat.Depart = if ($s) { [int]$s.battements } else { 0 }
        $script:etat.FinAttente = (Get-Date).AddMinutes(15)
        $lblAttendre.Text = 'En attente... (ouvrez une session sur un poste d''une salle liée)'
        $lblAttendre.ForeColor = $texteClair
        $btnAttendre.Enabled = $false
        $minuterieAttente.Start()
    } catch { Erreur $_ }
})
$minuterieAttente.Add_Tick({
    try {
        $s = Get-EtatCollecteur
        if ($s -and [int]$s.battements -gt $script:etat.Depart) {
            $minuterieAttente.Stop()
            $lblAttendre.Text = "Nouveau poste observé : $($s.battements) poste(s) en mémoire."
            $lblAttendre.ForeColor = $vert
            Journal "fin : premier battement recu, $($s.battements) poste(s)"
            $btnAttendre.Enabled = $true
        } elseif ((Get-Date) -gt $script:etat.FinAttente) {
            $minuterieAttente.Stop()
            $lblAttendre.Text = 'Aucun battement en 15 minutes : voir le chapitre 10.5 sur le poste.'
            $lblAttendre.ForeColor = $orange
            $btnAttendre.Enabled = $true
        } else {
            $lblAttendre.Text = 'En attente... ' + ('{0:mm\:ss}' -f ($script:etat.FinAttente - (Get-Date)))
        }
    } catch { $minuterieAttente.Stop(); Erreur $_ }
})

$script:pages.Fin.Entrer = {
    $lignes = @()
    $installe = $script:etat.Mode -ne 'Desinstaller'
    $btnAttendre.Visible = $installe; $btnEtat.Visible = $installe
    switch ($script:etat.Mode) {
        'Desinstaller' {
            $lignes += 'Chronos a été désinstallé de cette machine.'
            if (-not $script:etat.RetirerPostes) { $lignes += 'Le déploiement des postes (GPO et NETLOGON) a été conservé.' }
            if (-not $script:etat.SupprimerDonnees) { $lignes += "La base de mesures, les rapports et la configuration sont conservés dans $DossierDonnees." }
            $lignes += '', 'Restent à votre main : la réservation DHCP de la machine et son compte dans l''annuaire.'
        }
        default {
            $s = Get-EtatCollecteur
            if ($s) { $lignes += "Le collecteur fonctionne : $($s.postes_mappes) postes connus, signaux mémorisés pour $($s.battements) poste(s)." }
            else { $lignes += "Le collecteur ne répond pas : voir $DossierDonnees\collecteur.log." }
            if ($script:etat.Mode -eq 'Installer') {
                $lignes += ''
                if ($script:etat.Resultats['Gpo'] -eq 0) {
                    if ($script:etat.GpoLier) { $lignes += "La GPO « chronos » est liée à $($script:etat.Base) : les postes la recevront à leur prochaine ouverture de session." }
                    else {
                        $lignes += 'La GPO « chronos » est prête. Aucune nouvelle liaison demandée ; les liens existants sont conservés.'
                        $lignes += "Si elle n’est liée à aucune unité, commencez par une seule salle."
                        $lignes += "  1. console de gestion des stratégies de groupe : liez « chronos » à l'unité d'une salle ;"
                        $lignes += '  2. sur un poste de cette salle : gpupdate /force, puis fermer et rouvrir la session ;'
                        $lignes += '  3. ici, « Attendre le premier battement » ; puis liez les autres salles.'
                    }
                } elseif ($script:etat.GpoCreer) {
                    $lignes += "La GPO n'a pas pu être créée : voir le compte rendu."
                } else {
                    $lignes += "Le déploiement des postes n'a pas été modifié. Si la GPO n'existe pas, relancez l'assistant (« Mettre à jour ») pour la créer."
                }
            }
            if ($script:etat.Mode -eq 'Installer' -and $script:etat.CleAdmin) {
                $lignes += '', "Console d'administration : y déclarer ce serveur Chronos à l'adresse $($script:etat.IpAdmin) (port 8080)."
                $lignes += "La clé est déjà posée ici : rien d'autre à saisir sur ce serveur."
            }
            $lignes += '', "L'icône « Chronos » du bureau ouvre la console : état de la collecte, réglages,"
            $lignes += 'unités mesurées, rapport à la demande et rapports déjà faits, classés par année scolaire.'
            $lignes += 'Pour mettre à jour ou désinstaller : relancez cet assistant.'
        }
    }
    $lignes += '', "Compte rendu complet : $script:compteRendu"
    $txtFin.Lines = [string[]] $lignes
    foreach ($l in $lignes) { if ($l) { Journal "fin : $l" } }
}

# ============================================================== mécanique

function Construire-Sequence {
    param([string] $Mode)
    $s = @(@{ Page = 'Accueil'; Libelle = 'Accueil' })
    switch ($Mode) {
        'Installer' {
            $s += @{ Page = 'Verifications'; Libelle = 'Vérifications' }
            $s += @{ Page = 'Reseau'; Libelle = 'Réseau' }
            $s += @{ Page = 'Etablissement'; Libelle = 'Établissement' }
            $s += @{ Page = 'Console'; Libelle = 'Console d''administration' }
            $s += @{ Page = 'Unites'; Libelle = 'Unités mesurées' }
            $s += @{ Page = 'Recapitulatif'; Libelle = 'Récapitulatif'; Bouton = 'Installer' }
            $s += @{ Page = 'Travail'; Action = 'Installer'; Libelle = 'Installation' }
            $s += @{ Page = 'Gpo'; Libelle = 'GPO des postes'; SansRetour = $true }
            $s += @{ Page = 'Travail'; Action = 'Gpo'; Libelle = 'Déploiement'; SansRetour = $true; Si = { $script:etat.GpoCreer } }
            $s += @{ Page = 'Fin'; Libelle = 'Fin'; Bouton = 'Terminer'; SansRetour = $true }
        }
        'Unites' {
            $s += @{ Page = 'Verifications'; Libelle = 'Vérifications' }
            $s += @{ Page = 'Unites'; Libelle = 'Unités mesurées'; Bouton = 'Appliquer' }
            $s += @{ Page = 'Travail'; Action = 'Unites'; Libelle = 'Mise à jour' }
            $s += @{ Page = 'Fin'; Libelle = 'Fin'; Bouton = 'Terminer'; SansRetour = $true }
        }
        'Desinstaller' {
            $s += @{ Page = 'Desinstallation'; Libelle = 'Désinstallation'; Bouton = 'Désinstaller' }
            $s += @{ Page = 'Travail'; Action = 'Desinstaller'; Libelle = 'Retrait'; SansRetour = $true }
            $s += @{ Page = 'Fin'; Libelle = 'Fin'; Bouton = 'Terminer'; SansRetour = $true }
        }
    }
    $script:sequence = $s
    Maj-Bandeau
}

function Maj-Bandeau { $etapes.Invalidate() }

function Dessiner-Etapes {
    # Un rond par étape, reliés par un trait : coche pour ce qui est fait,
    # rond plein pour l'étape en cours, numéro pour celles à venir.
    param([Drawing.Graphics] $G)
    $G.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $G.TextRenderingHint = [Drawing.Text.TextRenderingHint]::ClearTypeGridFit
    $pas = 34; $cx = 36; $haut = 16
    $n = $script:sequence.Count
    $lien = New-Object Drawing.Pen((Couleur 22 58 104), 2)
    for ($i = 0; $i -lt $n - 1; $i++) { $G.DrawLine($lien, $cx, ($haut + $i * $pas + 11), $cx, ($haut + ($i + 1) * $pas - 11)) }
    $lien.Dispose()
    $centre = New-Object Drawing.StringFormat
    $centre.Alignment = 'Center'; $centre.LineAlignment = 'Center'
    $chiffre = New-Object Drawing.Font('Segoe UI', 8, [Drawing.FontStyle]::Bold)
    for ($i = 0; $i -lt $n; $i++) {
        $cy = $haut + $i * $pas
        $cercle = New-Object Drawing.RectangleF(($cx - 9), ($cy - 9), 18, 18)
        if ($i -lt $script:position) {
            $trait = New-Object Drawing.Pen($texteBandeau, 1.6)
            $trait.StartCap = 'Round'; $trait.EndCap = 'Round'; $trait.LineJoin = 'Round'
            $G.DrawEllipse($trait, $cercle)
            $G.DrawLines($trait, [Drawing.Point[]] @((Point ($cx - 4) $cy), (Point ($cx - 1) ($cy + 3)), (Point ($cx + 4) ($cy - 3))))
            $trait.Dispose()
            $couleurTexte = $texteBandeau; $policeEtape = $police
        } elseif ($i -eq $script:position) {
            $p = New-Object Drawing.SolidBrush($texteBandeau); $G.FillEllipse($p, $cercle); $p.Dispose()
            $p = New-Object Drawing.SolidBrush($bleu); $G.DrawString("$($i + 1)", $chiffre, $p, $cercle, $centre); $p.Dispose()
            $couleurTexte = $texteClair; $policeEtape = $policeGras
        } else {
            $contour = New-Object Drawing.Pen($texteBandeau2, 1.4); $G.DrawEllipse($contour, $cercle); $contour.Dispose()
            $p = New-Object Drawing.SolidBrush($texteBandeau2); $G.DrawString("$($i + 1)", $chiffre, $p, $cercle, $centre); $p.Dispose()
            $couleurTexte = $texteBandeau2; $policeEtape = $police
        }
        $p = New-Object Drawing.SolidBrush($couleurTexte)
        $G.DrawString($script:sequence[$i].Libelle, $policeEtape, $p, [float]56, [float]($cy - 10))
        $p.Dispose()
    }
    $chiffre.Dispose(); $centre.Dispose()
}

function Maj-Boutons {
    $elt = $script:sequence[$script:position]
    $btnSuiv.Text = if ($elt.Bouton) { $elt.Bouton } else { 'Suivant >' }
    $btnSuiv.Enabled = -not $script:enCours
    if ($elt.Page -eq 'Travail') { $btnSuiv.Enabled = $btnSuiv.Enabled -and ($script:etat.Resultats[$elt.Action] -eq 0) }
    $precedent = if ($script:position -gt 0) { $script:sequence[$script:position - 1] } else { $null }
    $retourPossible = $precedent -and -not $elt.SansRetour -and -not $script:enCours
    # Après une action réussie, on ne revient pas en arrière : elle est faite.
    if ($elt.Page -eq 'Travail' -and $script:etat.Resultats[$elt.Action] -eq 0) { $retourPossible = $false }
    $btnPrec.Enabled = [bool]$retourPossible
    $btnAnnuler.Enabled = -not $script:enCours
    # Sur la derniere page, "Terminer" suffit.
    $btnAnnuler.Visible = $elt.Page -ne 'Fin'
}

function Afficher {
    param([int] $Index)
    $script:position = $Index
    $elt = $script:sequence[$Index]
    $page = $script:pages[$elt.Page]
    foreach ($p in $script:pages.Values) { if ($p.Panel -ne $page.Panel) { $p.Panel.Visible = $false } }
    $page.Panel.Visible = $true
    Maj-Bandeau
    Maj-Boutons
    $form.Cursor = 'WaitCursor'
    try {
        if ($page.Entrer) { & $page.Entrer $elt }
    } catch { Erreur $_ } finally { $form.Cursor = 'Default' }
    Maj-Boutons
}

function Aller {
    param([int] $Pas)
    $i = $script:position + $Pas
    while ($i -gt 0 -and $i -lt $script:sequence.Count -and $script:sequence[$i].Si -and -not (& $script:sequence[$i].Si)) { $i += $Pas }
    if ($i -lt 0 -or $i -ge $script:sequence.Count) { return }
    Afficher $i
}

# ------------------------------------------------------------------ boutons

$btnSuiv.Add_Click({
    try {
        $elt = $script:sequence[$script:position]
        $page = $script:pages[$elt.Page]
        $form.Cursor = 'WaitCursor'
        $resultat = if ($page.Valider) { & $page.Valider $elt } else { $true }
        $form.Cursor = 'Default'
        if (($resultat | Select-Object -Last 1) -eq $true) {
            if ($script:position -ge $script:sequence.Count - 1) { $form.Close() } else { Aller 1 }
        }
    } catch { $form.Cursor = 'Default'; Erreur $_ }
})
$btnPrec.Add_Click({ try { Aller -1 } catch { Erreur $_ } })
$btnAnnuler.Add_Click({ $form.Close() })
$form.Add_FormClosing({
    param($s, $e)
    if ($script:enCours) {
        [void][Windows.Forms.MessageBox]::Show('Une opération est en cours : attendez sa fin avant de fermer.', 'Chronos', 'OK', 'Information')
        $e.Cancel = $true
        return
    }
    # La copie de la sauvegarde reprise n'a plus d'usage.
    if ($script:DossierReprise) { Remove-Item $script:DossierReprise -Recurse -Force -ErrorAction SilentlyContinue }
    Journal 'fermeture de l''assistant'
})

# ------------------------------------------------------------ redimensionnement

# Chaque page suit l'agrandissement de la fenêtre ; son contrôle élastique
# (liste, arbre, journal) prend la place gagnée.
foreach ($p in @(
        @('Accueil', $null), @('Verifications', $lstVer), @('Reseau', $txtCorr), @('Etablissement', $null), @('Console', $null),
        @('Unites', $script:uni.Arbre), @('Recapitulatif', $lstRec), @('Travail', $txtTra), @('Gpo', $lblGpoBloq),
        @('Desinstallation', $null), @('Fin', $txtFin))) {
    Rendre-Extensible $script:pages[$p[0]].Panel $p[1]
}
$journalRsat.Cadre.Anchor = 'Bottom, Left, Right'
$cbAcademie.Anchor = 'Top, Left'
# Le champ de la base s'élargit, le bouton "Recharger" suit le bord droit.
$script:uni.Base.Anchor = 'Top, Left, Right'

# ---------------------------------------------------------------- prérequis

function Afficher-Prerequis {
    # Avant toute installation : ce qu'il faut, et l'endroit où lancer le
    # setup. Un contrôleur de domaine est refusé d'office.
    $cs = Get-CimInstance Win32_ComputerSystem
    $os = (Get-CimInstance Win32_OperatingSystem).Caption
    $f = New-Object Windows.Forms.Form
    $f.Text = 'Chronos - avant d''installer'
    $f.FormBorderStyle = 'Sizable'; $f.MaximizeBox = $true; $f.MinimizeBox = $false
    $f.ClientSize = Taille 760 640
    $f.MinimumSize = $f.Size
    $f.StartPosition = 'CenterScreen'
    $f.Font = $police
    Fenetre-Sombre $f
    $icone = Join-Path $ici 'exe\chronos.ico'
    if (Test-Path $icone) { try { $f.Icon = New-Object Drawing.Icon($icone) } catch { } }
    $titre = Etiquette $f 'Avant d''installer Chronos' 24 18 480 36
    $titre.Font = $policeTitre; $titre.ForeColor = $texteClair
    $logo = Get-Logo
    if ($logo) {
        $image = New-Object Windows.Forms.PictureBox
        $image.Image = $logo; $image.SizeMode = 'Zoom'; $image.Location = Point 560 10; $image.Size = Taille 180 92
        $f.Controls.Add($image)
    }
    $versionSetup = Etiquette $f (Texte-Version $Version) 520 104 216 20 -Discret
    $versionSetup.TextAlign = 'MiddleRight'
    $avert = Etiquette $f ("Ce programme installe le SERVEUR Chronos. Lancez-le sur la machine virtuelle qui deviendra " +
        "le serveur Chronos : jamais sur votre poste, ni sur un contrôleur de domaine.") 24 62 490 60 -Gras
    $avert.ForeColor = $rouge
    $texte = @(
        'La VM Chronos doit être :'
        '   •  sous Windows 11 (Professionnel ou Éducation), jointe au domaine ;'
        '   •  allumée en permanence, jamais mise en veille ;'
        '   •  rangée dans une unité de l''annuaire sans GPO d''extinction, en dehors des unités des postes.'
        ''
        'Son réseau :'
        '   •  une carte sur le réseau des SALLES, avec une adresse fixe réservée dans le DHCP, SANS passerelle ;'
        '   •  une carte sur le réseau D''ADMINISTRATION, qui porte la passerelle ;'
        '   •  le contrôleur de domaine comme seul DNS, sur les deux cartes ;'
        '   •  le port TCP 8080 joignable depuis les salles.'
        ''
        'Pour l''installation :'
        '   •  un compte administrateur du domaine (pour la GPO des postes) ;'
        '   •  un accès à Internet (python.org, Windows Update), ou l''archive de Python à côté du programme.'
        ''
        'L''assistant vérifie tout cela, et propose de corriger le réseau avant d''installer.'
    )
    $corps = Etiquette $f ($texte -join "`r`n") 24 132 712 330
    $machine = Etiquette $f '' 24 470 712 60
    $bloque = $false
    $role = [int]$cs.DomainRole
    $lignes = @(("Vous êtes sur : {0}, {1}{2}." -f $cs.Name, $os, $(if ($cs.PartOfDomain) { ", domaine $($cs.Domain)" } else { ', HORS domaine' })))
    if ($role -ge 4) {
        $lignes += 'Cette machine est un CONTRÔLEUR DE DOMAINE : n''installez pas Chronos ici.'
        $bloque = $true
    } elseif ($os -notmatch 'Windows 11') {
        $lignes += 'Ce n''est pas Windows 11 : le serveur Chronos est prévu et éprouvé sur une VM Windows 11.'
    }
    if (-not $cs.PartOfDomain) { $lignes += 'Elle n''est pas jointe au domaine : joignez-la d''abord, puis redémarrez.' }
    $machine.Text = $lignes -join "`r`n"
    $machine.ForeColor = if ($bloque -or -not $cs.PartOfDomain) { $rouge } else { $texteClair }
    $confirmation = Case $f 'Je suis bien sur la VM Chronos, et elle remplit ces conditions.' 24 540 712 $false
    $confirmation.Enabled = -not $bloque
    $continuer = Bouton $f 'Continuer' 486 588 130 34 -Principal
    $quitter = Bouton $f 'Quitter' 626 588 110 34
    # Le guide court, livré dans le paquet : ce qu'il faut préparer avant.
    $guide = Join-Path $projet 'GUIDE-SETUP.pdf'
    if (Test-Path $guide) {
        $lire = Bouton $f 'Lire le guide (PDF)' 24 588 180 34
        $lire.Add_Click({ try { Start-Process (Join-Path $projet 'GUIDE-SETUP.pdf') } catch { Erreur $_ } })
    }
    $continuer.Enabled = $false
    $continuer.DialogResult = 'OK'
    $quitter.DialogResult = 'Cancel'
    $f.CancelButton = $quitter
    $confirmation.Add_CheckedChanged({ $continuer.Enabled = $confirmation.Checked })
    Rendre-Extensible $f $corps
    Assombrir $f
    Journal ("prerequis : {0}, {1}, role {2}, domaine {3}" -f $cs.Name, $os, $role, $(if ($cs.PartOfDomain) { $cs.Domain } else { 'aucun' }))
    $r = $f.ShowDialog()
    Journal ("prerequis : {0}" -f $(if ($r -eq 'OK') { 'confirmes' } else { 'abandon' }))
    return ($r -eq 'OK')
}

# -------------------------------------------------------------------- départ

# La fenêtre des prérequis ne s'affiche qu'avant une première installation :
# sur une machine où Chronos tourne déjà, c'est bien la VM Chronos.
if (-not $Desinstaller -and -not (Get-EtatMachine).Installe) {
    if (-not (Afficher-Prerequis)) { exit 0 }
}
Construire-Sequence 'Installer'
Assombrir $form
$form.Add_Shown({ Afficher 0; $form.Activate() })
[void]$form.ShowDialog()
exit 0
