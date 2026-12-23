<#
    Controle a lancer avant chaque commit et chaque envoi : rien de reel ne
    doit partir sur GitHub.

        git add ...
        .\outils\verifier-secrets.ps1                      # fiche .\site.psd1
        .\outils\verifier-secrets.ps1 -Config D:\x\site.psd1
        .\outils\verifier-secrets.ps1 -Config D:\x\site.psd1 -Reglages D:\x\chronos.env

    Cherche, sans tenir compte de la casse, dans les fichiers prets a partir
    (index git), dans les fichiers de la copie de travail (suivis ou nouveaux,
    hors .gitignore), dans le contenu ET les messages des commits pas encore
    envoyes. Le contenu compte : une valeur ajoutee dans un commit puis
    retiree dans le suivant partirait quand meme avec l'historique.
    On cherche :

      1. chaque valeur de VOTRE fiche site.psd1 : nom du site, domaine,
         adresses, compte, cle, courriels, jeton. S'y ajoutent le nom court
         du domaine et le reseau (les trois premiers octets) de chaque adresse ;
      2. les formes connues de secrets : jetons GitHub ou Anthropic, cles
         privees, mots de passe ecrits en clair.
      3. avec -Reglages explicite : OCC_TOKEN, OCC_TOKEN_ADMIN,
         OCC_TOKEN_MAPPING et OCC_LDAP_PASSWORD (toutes les occurrences).
         Aucun fichier d'installation n'est recherche automatiquement.

    Une valeur contenue dans celles du lycee fictif (site.exemple.psd1) est
    ignoree : elle figure legitimement partout dans le depot. Si une ligne
    signalee n'est qu'une illustration du tutoriel qui ressemble par hasard a
    votre valeur (lycee.lan, 192.0.2.20...), verifiez-la a la main.

    Pourquoi chercher les valeurs et pas seulement des formes : un jeton
    maison n'a pas de forme reconnaissable, et peut se cacher jusque dans une
    liste de controle.

    Les PDF ne sont pas lus : ils derivent de TUTORIEL.md et de
    exemple\demo.py, qui le sont. Les valeurs trouvees ne sont jamais
    affichees, seulement leur emplacement et leur nature.

    Codes retour :
      0  rien trouve ;
      1  quelque chose est trouve : ne rien envoyer, corriger ;
      2  le controle n'a pas pu se terminer : resultat incomplet, ne rien
         envoyer non plus, et reparer l'outil.
#>

[CmdletBinding()]
param(
    # Vide par defaut : voir plus bas pourquoi le chemin n'est pas calcule ici.
    [string] $Config,
    # Facultatif et explicite : jamais de recherche dans une installation.
    [string] $Reglages
)

$ErrorActionPreference = 'Stop'
$etape = 'preparation'

# Toute panne du controle lui-meme sort en code 2, jamais en 1 : un controle
# casse ne doit pas pouvoir passer pour une detection, ni l'inverse.
trap {
    Write-Host ''
    Write-Host "ERREUR : le controle des secrets n'a pas pu s'executer." -ForegroundColor Red
    # Une erreur de Git ou de lecture peut contenir la valeur recherchee.
    Write-Host "  Etape : $etape. Verifier les entrees et le fonctionnement de Git." -ForegroundColor Red
    Write-Host '  Controle incomplet : aucune validation. Ne rien envoyer.'
    Write-Host ''
    exit 2
}

# Sous Windows PowerShell 5.1 appele par "powershell -File", $PSScriptRoot est
# vide pendant l'evaluation des valeurs par defaut du bloc param : le chemin
# de la fiche se calcule donc ici, dans le corps du script.
$ici = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$depot = Split-Path $ici
# Une fiche nommee EXPLICITEMENT doit exister : avec une faute de frappe dans
# le chemin, le controle sauterait les vraies valeurs du site, sa partie la
# plus utile, et repondrait "rien trouve". C'est une panne, pas un resultat.
$configExplicite = [bool]$Config
if (-not $Config) { $Config = Join-Path $depot 'site.psd1' }
if ($configExplicite -and -not (Test-Path -LiteralPath $Config)) { throw 'Fiche explicite introuvable.' }
if (-not (Get-Command git -ErrorAction SilentlyContinue)) { throw 'git est introuvable sur ce poste.' }

# ------------------------------------------------------------ ce qu'on cherche

$etape = 'lecture des fiches'
$exemple = Import-PowerShellDataFile (Join-Path $depot 'site.exemple.psd1')
$valeursExemple = @($exemple.Values | ForEach-Object { "$_".ToLower() })

$cherches = New-Object System.Collections.Generic.List[object]
function Ajouter([string] $Nature, [string] $Valeur, [bool] $MotEntier = $true) {
    $v = $Valeur.Trim().ToLower()
    if ($v.Length -lt 4) { return }                               # trop court : faux positifs
    if ($valeursExemple | Where-Object { $_.Contains($v) }) { return }   # valeur fictive
    if ($cherches | Where-Object { $_.Valeur -eq $v }) { return }
    $cherches.Add([pscustomobject]@{ Nature = $Nature; Valeur = $v; MotEntier = $MotEntier })
}

# Noms de compte generiques : ils ne trahissent aucun site et apparaissent
# partout dans le code (occupation-admin, cle-admin...).
$comptesGeneriques = 'admin', 'administrateur', 'administrator', 'root', 'debian',
                     'ubuntu', 'user', 'utilisateur', 'technicien'

if (Test-Path -LiteralPath $Config) {
    $site = Import-PowerShellDataFile -LiteralPath $Config
    foreach ($cle in $site.Keys) {
        $v = "$($site[$cle])"
        if ($cle -eq 'CompteSshAdmin' -and $comptesGeneriques -contains $v.ToLower()) { continue }
        Ajouter $cle $v
        # Un prefixe de reseau n'est pas un mot entier : "10.1.2." precede "5".
        if ($v -match '^(\d{1,3}\.\d{1,3}\.\d{1,3}\.)\d{1,3}$') { Ajouter "$cle (reseau)" $Matches[1] $false }
    }
    if ($site.DomaineFqdn) { Ajouter 'DomaineFqdn (nom court)' ($site.DomaineFqdn -split '\.')[0] }
} else {
    Write-Warning "Fiche introuvable : $Config. Seules les formes de secrets sont cherchees."
}

if ($Reglages) {
    $etape = 'lecture des reglages explicites'
    . (Join-Path $ici 'reglages-coeur.ps1')
    # Chaque ligne compte : chercher aussi une ancienne valeur repetee dans
    # le fichier, meme si un lecteur de configuration retient la derniere.
    foreach ($ligne in Get-Content -LiteralPath $Reglages -Encoding UTF8) {
        $entree = Convertir-LignesReglages @($ligne)
        foreach ($cle in 'OCC_TOKEN', 'OCC_TOKEN_ADMIN', 'OCC_TOKEN_MAPPING', 'OCC_LDAP_PASSWORD') {
            if ($entree.ContainsKey($cle)) { Ajouter $cle $entree[$cle] $false }
        }
    }
}

$formes = @(
    [pscustomobject]@{ Nature = 'jeton GitHub';          Motif = 'gh[pousr]_[A-Za-z0-9]{30,}' }
    [pscustomobject]@{ Nature = 'cle Anthropic';         Motif = 'sk-ant-[A-Za-z0-9_-]{20,}' }
    [pscustomobject]@{ Nature = 'cle privee';            Motif = '-----BEGIN [A-Z ]*PRIVATE KEY-----' }
    [pscustomobject]@{ Nature = 'mot de passe en clair'; Motif = '(password|passwd|motdepasse|mot_de_passe) *[=:] *[''"][^''"]{4,}' }
)

# ------------------------------------------------------------------ recherche

$trouves = New-Object System.Collections.Generic.List[object]
# Commits des branches locales qu'aucune branche distante ne contient encore.
$etape = 'liste des commits locaux'
$nonEnvoyes = @(& git -C $depot rev-list --branches --not --remotes 2>$null)
if ($LASTEXITCODE -ne 0) { throw 'Liste des commits impossible.' }

function Chercher([string] $Nature, [string[]] $Options) {
    # Trois passes : l'index (ce qui partira), la copie de travail (ce qui va
    # etre ajoute) et le contenu des commits pas encore envoyes. Un meme
    # emplacement n'est compte qu'une fois.
    $appels = New-Object System.Collections.Generic.List[object]
    $appels.Add(@('--cached') + $Options)
    $appels.Add(@('--untracked') + $Options)
    # Pour les commits, git grep attend les revisions apres le motif et
    # prefixe chaque ligne par "<commit>:".
    if ($nonEnvoyes.Count) { $appels.Add($Options + $nonEnvoyes) }
    foreach ($arguments in $appels) {
        $lignes = & git -C $depot grep -n -I @arguments 2>$null
        # grep : 0 = trouve, 1 = aucune correspondance ; tout autre code
        # signifie que la recherche est incomplete, jamais un resultat sain.
        if ($LASTEXITCODE -notin 0, 1) { throw 'Recherche Git incomplete.' }
        foreach ($l in $lignes) {
            if ($l -match '^(.+?):(\d+):') {
                # Commit abrege a 7 caracteres pour la lisibilite.
                $lieu = ("$($Matches[1]):$($Matches[2])" -replace '^([0-9a-f]{7})[0-9a-f]{33}:', '$1:')
                if (-not ($trouves | Where-Object { $_.Lieu -eq $lieu -and $_.Nature -eq $Nature })) {
                    $trouves.Add([pscustomobject]@{ Lieu = $lieu; Nature = $Nature })
                }
            }
        }
    }
}

$etape = 'recherche dans les fichiers et commits'
foreach ($c in $cherches) {
    $opts = @('-i', '-F')
    if ($c.MotEntier) { $opts += '-w' }
    Chercher $c.Nature ($opts + @('-e', $c.Valeur))
}
foreach ($f in $formes) { Chercher $f.Nature @('-i', '-E', '-e', $f.Motif) }

# Messages des commits locaux pas encore envoyes sur aucune branche distante.
$etape = 'lecture des messages de commit'
$messages = & git -C $depot log --format='%h %B' --branches --not --remotes 2>$null | Out-String
if ($LASTEXITCODE -ne 0) { throw 'Messages de commit impossibles a lire.' }
foreach ($c in $cherches) {
    if ($messages.ToLower().Contains($c.Valeur)) {
        $trouves.Add([pscustomobject]@{ Lieu = 'message de commit non envoye'; Nature = $c.Nature })
    }
}
foreach ($f in $formes) {
    if ($messages -imatch $f.Motif) {
        $trouves.Add([pscustomobject]@{ Lieu = 'message de commit non envoye'; Nature = $f.Nature })
    }
}

# ----------------------------------------------------------------------- bilan

Write-Host ''
Write-Host ("Controle des secrets : {0} valeurs connues, {1} formes de secrets" -f $cherches.Count, $formes.Count)
if ($trouves.Count) {
    Write-Host '  TROUVE - ne rien envoyer avant correction :' -ForegroundColor Red
    $trouves | Sort-Object Lieu | ForEach-Object {
        Write-Host ("    {0,-48} {1}" -f $_.Lieu, $_.Nature) -ForegroundColor Red
    }
    Write-Host ''
    exit 1
}
Write-Host '  Rien trouve.' -ForegroundColor Green
Write-Host ''
exit 0
