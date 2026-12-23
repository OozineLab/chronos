#Requires -Version 5.1
# Inventaires et adaptateurs des sources, sans effet au chargement.

function Valider-NomsSources {
    param([object[]] $Noms)
    if (-not $Noms.Count) { throw 'Inventaire de sources vide.' }
    $connus = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($nom in $Noms) {
        if ($nom -isnot [string] -or -not $nom -or
            $nom -match '[\\:\x00-\x1f<>"|?*~]|^/|//|/$|(^|/)\.{1,2}(/|$)|[ .](/|$)' -or
            $nom -match '(^|/)(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.[^/]*)?(/|$)' -or
            $nom -match '(^|/)(\.git|__pycache__|site\.psd1|chronos\.env|occupation\.env|\.chronos-(copie|sources)\.json)(/|$)|\.(cred|pem|key|pfx|bak|pyc)$|(^|/)id_(rsa|dsa|ecdsa|ed25519)$' -or
            -not $connus.Add($nom)) {
            throw 'Chemin de source interdit, ambigu ou repete.'
        }
    }
    return $Noms
}

function Lire-InventaireSources {
    param($Inventaire)
    if ($Inventaire.Format -ne 1 -or $Inventaire.Generateur -cne 'chronos-paquet' -or
        $Inventaire.Commit -cnotmatch '^[0-9a-f]{40}$' -or
        $Inventaire.Fichiers -isnot [Array]) {
        throw 'Inventaire de livraison incompatible.'
    }
    return (Valider-NomsSources $Inventaire.Fichiers)
}

function Lire-SortieGitSources {
    param([string] $Source, [string] $Arguments)
    $git = Get-Command git -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $git) { throw 'Git absent : utiliser un depot avec Git ou le paquet de livraison complet.' }
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = $git.Source
    $info.WorkingDirectory = $Source
    $info.Arguments = $Arguments
    foreach ($cle in 'GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE', 'GIT_COMMON_DIR') {
        $info.EnvironmentVariables.Remove($cle)
    }
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = [Text.Encoding]::UTF8
    $processus = [Diagnostics.Process]::Start($info)
    try {
        $sortie = $processus.StandardOutput.ReadToEndAsync()
        $erreurs = $processus.StandardError.ReadToEndAsync()
        if (-not $processus.WaitForExit(10000)) {
            $processus.Kill()
            throw 'Git ne repond pas : inventaire de sources indisponible.'
        }
        if (-not [Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($sortie, $erreurs), 1000)) {
            throw 'Sortie Git incomplete : copie refusee.'
        }
        $null = $erreurs.Result
        if ($processus.ExitCode -ne 0) { throw 'Git ne peut pas lister les sources : copie refusee.' }
        return $sortie.Result
    } finally { $processus.Dispose() }
}

function Lire-SourcesGit {
    param([string] $Source)
    $racine = (Lire-SortieGitSources $Source '-c core.quotepath=false rev-parse --show-toplevel').Trim()
    if (-not [string]::Equals([IO.Path]::GetFullPath($racine).TrimEnd('\'),
        [IO.Path]::GetFullPath($Source).TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)) {
        throw 'La source doit etre la racine du depot Git.'
    }
    $texte = Lire-SortieGitSources $Source '-c core.quotepath=false ls-files -z --cached --'
    return @($texte.Split([char]0) | Where-Object { $_ })
}

function Verifier-CheminSourceSansLien {
    param([string] $Chemin, [switch] $Fichier)
    $courant = [IO.Path]::GetFullPath($Chemin)
    $premier = $true
    while ($courant) {
        $element = Get-Item -LiteralPath $courant -Force -ErrorAction Stop
        if ($element.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Lien ou jonction interdit dans les sources.' }
        if ($premier -and $Fichier -and $element.PSIsContainer) { throw 'Un fichier source regulier est requis.' }
        $premier = $false
        $parent = [IO.Path]::GetDirectoryName($courant)
        if ($parent -eq $courant) { break }
        $courant = $parent
    }
}

function Verifier-FichierSource {
    param([string] $Source, [string] $Nom)
    $racine = [IO.Path]::GetFullPath($Source).TrimEnd('\')
    $complet = [IO.Path]::GetFullPath((Join-Path $racine $Nom.Replace('/', '\')))
    if (-not $complet.StartsWith($racine + '\', [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Source hors du dossier autorise.'
    }
    Verifier-CheminSourceSansLien $complet -Fichier
}

function Get-FichiersSources {
    param([string] $Source)
    # Le depot prime : un inventaire local parasite ne doit jamais autoriser
    # des fichiers non suivis. Le paquet, lui, n'exige pas Git sur le site.
    Verifier-CheminSourceSansLien $Source
    if (Test-Path -LiteralPath (Join-Path $Source '.git')) {
        $noms = @(Valider-NomsSources @(Lire-SourcesGit $Source))
    } else {
        $nomInventaire = '.chronos-sources.json'
        $chemin = Join-Path $Source $nomInventaire
        if (-not (Test-Path -LiteralPath $chemin -PathType Leaf)) {
            throw 'Sources sans Git ni inventaire reconnu : utiliser le paquet de livraison complet.'
        }
        Verifier-FichierSource $Source $nomInventaire
        $inventaire = [IO.File]::ReadAllText($chemin) | ConvertFrom-Json
        $noms = @(Lire-InventaireSources $inventaire)
    }
    foreach ($requis in 'personnaliser.ps1', 'outils/sources-copie.ps1', 'outils/remplacements-coeur.ps1', 'outils/reglages-coeur.ps1') {
        if ($requis -cnotin $noms) { throw 'Inventaire incomplet : outils de copie absents.' }
    }
    # Tous les controles precedent la suppression de l'ancienne copie.
    foreach ($nom in $noms) { Verifier-FichierSource $Source $nom }
    return $noms
}
