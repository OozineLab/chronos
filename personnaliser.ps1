<#
    Produit une copie du projet adaptee a un autre etablissement.

        Copy-Item site.exemple.psd1 site.psd1     # puis editer site.psd1
        .\personnaliser.ps1 -Config .\site.psd1 -Sortie ..\chronos-monsite

    Le projet d'origine n'est JAMAIS modifie : tout est ecrit dans -Sortie.
    Sources inventoriees : depot avec Git, ou paquet de livraison complet.

    Les scripts contiennent les valeurs fictives du lycee "MonLycee" (adresses,
    domaine, jeton, courriel...), les memes que dans site.exemple.psd1 et le
    TUTORIEL. Ce script les remplace par celles de site.psd1, dans les
    fichiers de code uniquement. La documentation (*.md) et le dossier
    exemple\ sont copies tels quels.

    A la fin, il cherche toute valeur d'exemple restante et la signale.
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $Config,
    [Parameter(Mandatory)] [string] $Sortie,
    [switch] $Ecraser
)

$ErrorActionPreference = 'Stop'
$source = $PSScriptRoot
. (Join-Path $source 'outils\remplacements-coeur.ps1')
. (Join-Path $source 'outils\sources-copie.ps1')
. (Join-Path $source 'outils\reglages-coeur.ps1')

# ------------------------------------------------------------------- lecture

if (-not (Test-Path $Config)) { throw "Fichier de configuration introuvable : $Config" }
$site = Import-PowerShellDataFile -Path $Config

$obligatoires = 'NomSite', 'DomaineFqdn', 'DomaineDn', 'IpDc', 'IpCollecteurPostes',
                'IpCollecteurAdmin', 'CompteSshAdmin', 'CleSsh', 'Jeton',
                'MailDestinataire', 'DomaineExpediteur'
$manquants = $obligatoires | Where-Object { -not $site[$_] }
if ($manquants) { throw "Valeurs manquantes dans $Config : $($manquants -join ', ')" }

if ($site.Jeton -eq 'CHANGE-MOI') {
    throw "Le jeton vaut encore 'CHANGE-MOI' : generez-en un (voir site.exemple.psd1)."
}
if ($site.Jeton -notmatch '^[A-Za-z0-9_-]{16,}$') {
    throw "Jeton invalide : au moins 16 caracteres, lettres, chiffres, - ou _ uniquement."
}
Valider-AdressesFiche $site
if ($site.DomaineDn -notmatch '^DC=[^,]+(,DC=[^,]+)+$') {
    throw "DomaineDn doit ressembler a 'DC=monlycee,DC=lan' : $($site.DomaineDn)"
}

# ---------------------------------------------------------------------- copie

function Chemin-Complet([string] $Chemin) {
    # La resolution PowerShell respecte le dossier courant et les lecteurs PS.
    # Un chemin du registre ne doit jamais devenir un dossier a effacer.
    $fournisseur = $null
    $lecteur = $null
    $complet = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath(
        $Chemin, [ref]$fournisseur, [ref]$lecteur)
    if ($fournisseur.Name -ne 'FileSystem') { throw 'Un chemin de fichiers est requis.' }
    $complet = [IO.Path]::GetFullPath($complet)
    # Les alias Windows (noms courts, point final, chemins de peripherique)
    # rendent les comparaisons textuelles ambigues : demander le chemin long.
    if ($complet -match '^\\\\[?.]\\' -or $complet -match '~' -or
        $complet -match '[ .]([\\/]|$)') {
        throw 'Utilisez un chemin long, sans alias ni point ou espace final.'
    }
    return $complet.TrimEnd([char[]]'\/')
}

$source = Chemin-Complet $source
$Sortie = Chemin-Complet $Sortie
$comparaison = [StringComparison]::OrdinalIgnoreCase
$racine = [IO.Path]::GetPathRoot($Sortie).TrimEnd([char[]]'\/')
if ($Sortie.Equals($racine, $comparaison) -or
    $Sortie.Equals($source, $comparaison) -or
    $Sortie.StartsWith($source + '\', $comparaison) -or
    $source.StartsWith($Sortie + '\', $comparaison)) {
    throw "Sortie interdite : racine, projet, parent ou sous-dossier du projet : $Sortie"
}

# Un lien dans le chemin pourrait viser le projet sous un autre nom. Ne pas
# suivre non plus une jonction placee dans une ancienne copie a remplacer.
$courant = $Sortie
while ($courant) {
    if (Test-Path -LiteralPath $courant) {
        $element = Get-Item -LiteralPath $courant -Force
        if ($element.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw "Lien ou jonction interdit dans le chemin de sortie : $courant"
        }
    }
    $parent = Split-Path -Parent $courant
    if ($parent -eq $courant) { break }
    $courant = $parent
}

# Inventorier et verifier toutes les sources AVANT de remplacer la sortie.
$fichiersSources = @(Get-FichiersSources $source)

$nomMarqueur = '.chronos-copie.json'
if (Test-Path -LiteralPath $Sortie) {
    if (-not $Ecraser) { throw "Le dossier $Sortie existe deja (ajouter -Ecraser pour le remplacer)." }
    if (-not (Test-Path -LiteralPath $Sortie -PathType Container)) {
        throw "La sortie existe mais n'est pas un dossier : $Sortie"
    }
    # Parcours sans -Recurse : on refuse les liens AVANT d'en visiter le contenu.
    $aVisiter = New-Object 'System.Collections.Generic.Queue[string]'
    $aVisiter.Enqueue($Sortie)
    $nonVide = $false
    while ($aVisiter.Count) {
        foreach ($element in Get-ChildItem -LiteralPath $aVisiter.Dequeue() -Force) {
            $nonVide = $true
            if ($element.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                throw "Lien ou jonction interdit dans la copie a remplacer : $($element.FullName)"
            }
            if ($element.PSIsContainer) { $aVisiter.Enqueue($element.FullName) }
        }
    }
    if ($nonVide) {
        $marqueur = Join-Path $Sortie $nomMarqueur
        if (-not (Test-Path -LiteralPath $marqueur -PathType Leaf)) {
            throw "Dossier non reconnu comme une copie Chronos : choisissez une nouvelle sortie."
        }
        try { $origine = Get-Content -LiteralPath $marqueur -Raw | ConvertFrom-Json }
        catch { throw 'Marqueur de copie Chronos illisible : aucune suppression.' }
        if ($origine.Format -ne 1 -or $origine.Generateur -cne 'chronos-personnaliser' -or
            -not [string]::Equals($origine.Source, $source, $comparaison) -or
            -not [string]::Equals($origine.Sortie, $Sortie, $comparaison)) {
            throw 'Marqueur de copie Chronos incompatible : aucune suppression.'
        }
    }
    $cheminConfig = Chemin-Complet $Config
    if ($cheminConfig.StartsWith($Sortie + '\', $comparaison)) {
        throw 'La fiche de configuration ne doit pas etre dans la copie a remplacer.'
    }
    # Toutes les protections precedent cette unique suppression recursive.
    Remove-Item -LiteralPath $Sortie -Recurse -Force
}
[IO.Directory]::CreateDirectory($Sortie) | Out-Null

foreach ($nom in $fichiersSources) {
    $relatif = $nom.Replace('/', '\')
    $cible = Join-Path $Sortie $relatif
    [IO.Directory]::CreateDirectory((Split-Path $cible)) | Out-Null
    Copy-Item -LiteralPath (Join-Path $source $relatif) -Destination $cible
}

# -------------------------------------------------------------- remplacements
# Une seule passe sur le texte d'origine : les valeurs produites ne doivent
# jamais etre retraites par un autre remplacement. Le coeur choisit le motif
# le plus long lorsque plusieurs valeurs d'exemple se recouvrent.

# Liste de paires et non table de hachage : les tables PowerShell ignorent la
# casse, et 'MONLYCEE' / 'MonLycee' y seraient la meme cle. Les remplacements
# eux-memes sont sensibles a la casse (comparaison ordinale).
$remplacements = @(
    ,@('DC=monlycee,DC=lan',    $site.DomaineDn)
    ,@('monlycee.lan',          $site.DomaineFqdn)
    ,@('technicien@10.20.0.40', "$($site.CompteSshAdmin)@$($site.IpCollecteurAdmin)")
    ,@('10.20.0.40',            $site.IpCollecteurAdmin)
    ,@('10.10.0.20',            $site.IpCollecteurPostes)
    ,@('10.10.0.5',             $site.IpDc)
    ,@('cle-chronos',           $site.CleSsh)
    ,@('technicien@exemple.fr', $site.MailDestinataire)
    ,@('services.exemple.fr',   $site.DomaineExpediteur)
    ,@('CHANGE-MOI',            $site.Jeton)
    ,@('MONLYCEE',              $site.NomSite.ToUpper())
    ,@('MonLycee',              $site.NomSite)
)

# Fichiers de code seulement : la documentation decrit l'installation de
# reference et doit rester lisible comme telle.
$code = Get-ChildItem $Sortie -Recurse -File -Include *.py, *.ps1, *.psm1, *.vbs, *.sh,
                                                     *.service, *.bat, *.yaml, *.exemple |
        Where-Object { $_.FullName -notmatch '\\exemple\\' -and $_.Name -ne 'personnaliser.ps1' }

$bilan = New-Object int[] $remplacements.Count
foreach ($f in $code) {
    $octets = [IO.File]::ReadAllBytes($f.FullName)
    # BOM UTF-8 conserve s'il existait : PowerShell 5.1 lit un fichier UTF-8
    # SANS BOM comme de l'ANSI, et les accents seraient corrompus.
    $bom = $octets.Length -ge 3 -and $octets[0] -eq 0xEF -and $octets[1] -eq 0xBB -and $octets[2] -eq 0xBF
    $enc = New-Object Text.UTF8Encoding ($bom)
    $texte = $enc.GetString($octets, $(if ($bom) { 3 } else { 0 }), $octets.Length - $(if ($bom) { 3 } else { 0 }))
    $avant = $texte
    $resultat = Remplacer-ValeursSimultanees $texte $remplacements
    $texte = $resultat.Texte
    for ($i = 0; $i -lt $remplacements.Count; $i++) {
        $bilan[$i] += $resultat.Occurrences[$i]
    }
    # Les fins de ligne ne sont pas touchees : LF pour les scripts shell,
    # CRLF pour les .bat et .vbs, comme a l'origine.
    if ($texte -cne $avant) { [IO.File]::WriteAllText($f.FullName, $texte, $enc) }
}

# ---------------------------------------------------------------------- bilan

Write-Host ""
Write-Host "Copie adaptee : $Sortie" -ForegroundColor Cyan
Write-Host ""
Write-Host ("  {0,-44} {1,-40} {2}" -f "Valeur d'exemple", 'remplacee par', 'occurrences')
for ($i = 0; $i -lt $remplacements.Count; $i++) {
    $ancien, $nouveau = $remplacements[$i]
    # Le vrai jeton n'est jamais affiche : cet ecran finit souvent en capture
    # jointe a une demande de depannage.
    if ($ancien -eq 'CHANGE-MOI') { $nouveau = "(jeton masque, $($nouveau.Length) caracteres)" }
    $couleur = if ($bilan[$i]) { 'Gray' } else { 'DarkGray' }
    Write-Host ("  {0,-44} {1,-40} {2}" -f $ancien, $nouveau, $bilan[$i]) -ForegroundColor $couleur
}

# Controle : il ne doit rester aucune valeur d'exemple dans le code.
$temoins = 'monlycee', 'MonLycee', 'MONLYCEE', '10.10.0.', '10.20.0.', 'technicien@',
           'services.exemple.fr', 'cle-chronos', 'CHANGE-MOI'
# Exemple dans un texte d'aide : sans effet.
$exemples = 'proxy.exemple.fr'
$restes = foreach ($f in $code) {
    $t = [IO.File]::ReadAllText($f.FullName)
    foreach ($e in $exemples) { $t = $t.Replace($e, '') }
    foreach ($m in $temoins) {
        # Une valeur d'exemple identique a celle du nouveau site n'est pas un reste.
        if ($t.Contains($m) -and -not ($site.Values | Where-Object { "$_".Contains($m) })) {
            [pscustomobject]@{ Fichier = $f.FullName.Substring($Sortie.Length + 1); Valeur = $m }
        }
    }
}

Write-Host ""
if ($restes) {
    Write-Host "  A VERIFIER A LA MAIN - valeurs d'exemple encore presentes :" -ForegroundColor Yellow
    $restes | Sort-Object Fichier, Valeur -Unique | ForEach-Object {
        Write-Host ("    {0,-40} {1}" -f $_.Fichier, $_.Valeur) -ForegroundColor Yellow
    }
    Write-Host "  (normal pour dns-chronos.ps1 : sa zone inverse se passe en parametre, voir chapitre 9)"
} else {
    Write-Host "  Aucune valeur d'exemple ne subsiste dans le code." -ForegroundColor Green
}

Write-Host ""
Write-Host "  Restent a regler a la main, voir le TUTORIEL :"
Write-Host "    - le calendrier scolaire de votre academie   (chapitre 7)"
Write-Host "    - le filtre des OU dans ad\occupation-export.ps1   (chapitre 8)"
Write-Host ""

# Ecrit seulement apres generation : un dossier partiellement produit n'est
# pas reconnu comme une copie regenerable. Ce marqueur n'est pas une sauvegarde.
$origine = [ordered]@{
    Format = 1
    Generateur = 'chronos-personnaliser'
    Source = $source
    Sortie = $Sortie
}
$json = $origine | ConvertTo-Json
[IO.File]::WriteAllText((Join-Path $Sortie $nomMarqueur), $json, (New-Object Text.UTF8Encoding $false))
