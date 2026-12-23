#Requires -Version 5.1
# Construction du contenu commun au zip et a l'executable. Aucun effet au chargement.
. (Join-Path $PSScriptRoot 'sources-copie.ps1')
. (Join-Path $PSScriptRoot 'python-integrite.ps1')

function Test-PaquetAssistant {
    param([Parameter(Mandatory)] [string] $Chemin)
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead($Chemin)
    try {
        $noms = @($zip.Entries | ForEach-Object { $_.FullName })
        $interdits = @($noms | Where-Object {
            $_ -match '(^|/)site\.psd1$|(^|/)\.git/|(^|/)\.\.?(/|$)|\\|^/' -or
            ($_ -notin 'Installer Chronos.bat', 'GUIDE-SETUP.pdf' -and $_ -notlike 'programme/*')
        })
        if ($interdits) { throw "Entrees interdites dans le paquet : $($interdits -join ', ')" }
        if (@($noms | Select-Object -Unique).Count -ne $noms.Count) { throw 'Entrees repetees dans le paquet.' }
        $requis = @('Installer Chronos.bat', 'GUIDE-SETUP.pdf',
            'programme/VERSION', 'programme/personnaliser.ps1', 'programme/site.exemple.psd1',
            'programme/outils/demarrer-assistant.ps1', 'programme/outils/assistant-chronos.ps1',
            'programme/outils/chronos-action.ps1', 'programme/outils/chronos-fonctions.ps1',
            'programme/outils/chronos-interface.ps1', 'programme/outils/console-chronos.ps1',
            'programme/outils/installer-collecteur.ps1', 'programme/outils/reglages-coeur.ps1',
            'programme/outils/python-integrite.ps1', 'programme/outils/python-reference.json',
            'programme/outils/reglages-fichiers.ps1', 'programme/outils/exe/chronos.ico',
            'programme/ad/cle-export.ps1', 'programme/ad/export-salles-local.ps1',
            'programme/ad/protection-deploiement.ps1',
            'programme/serveur/collecteur.py', 'programme/serveur/configuration.py',
            'programme/serveur/api_admin.py', 'programme/serveur/journal.py', 'programme/serveur/protocole_rapport.py',
            'programme/serveur/rapport.py', 'programme/serveur/envoyer_rapport.py',
            'programme/serveur/calendrier.py', 'programme/serveur/regles_calendrier.py',
            'programme/serveur/regles_comptage.py', 'programme/poste/heartbeat.ps1',
            'programme/serveur/resume_rapport.py', 'programme/serveur/schema_base.py',
            'programme/outils/processus-coeur.ps1',
            'programme/outils/restrictions-gpo.ps1',
            'programme/outils/remplacements-coeur.ps1',
            'programme/outils/sources-copie.ps1', 'programme/.chronos-sources.json',
            'programme/poste/lanceur.vbs')
        foreach ($nom in $requis) {
            $entree = $zip.GetEntry($nom)
            if (-not $entree -or $entree.Length -eq 0) { throw "Fichier requis absent ou vide : $nom" }
        }
        $lecteurPython = New-Object IO.StreamReader($zip.GetEntry('programme/outils/python-reference.json').Open())
        try { [void](Valider-ReferencePython ($lecteurPython.ReadToEnd() | ConvertFrom-Json)) }
        finally { $lecteurPython.Dispose() }
        $lecteur = New-Object IO.StreamReader($zip.GetEntry('programme/.chronos-sources.json').Open())
        try { $inventaire = $lecteur.ReadToEnd() | ConvertFrom-Json } finally { $lecteur.Dispose() }
        $prevus = @(Lire-InventaireSources $inventaire)
        $presents = @($noms | Where-Object {
            $_ -like 'programme/*' -and -not $_.EndsWith('/') -and $_ -cne 'programme/.chronos-sources.json'
        } | ForEach-Object { $_.Substring('programme/'.Length) })
        $ensemble = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($nom in $prevus) { [void]$ensemble.Add($nom) }
        if ($prevus.Count -ne $presents.Count -or -not $ensemble.SetEquals([string[]]$presents)) {
            throw 'Inventaire de livraison different du contenu du paquet.'
        }
        return $noms.Count
    } finally { $zip.Dispose() }
}

function Construire-PaquetAssistant {
    param(
        [Parameter(Mandatory)] [string] $Depot,
        [Parameter(Mandatory)] [string] $Chemin,
        [Parameter(Mandatory)] [ValidatePattern('^[0-9A-Za-z.-]+$')] [string] $Version,
        [string] $Logo
    )
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $commit = (& git -C $Depot rev-parse HEAD).Trim()
    if ($LASTEXITCODE -ne 0) { throw 'Impossible de lire le commit du paquet.' }
    & git -C $Depot archive --format=zip --prefix=programme/ -o $Chemin $commit
    if ($LASTEXITCODE -ne 0) { throw 'git archive a echoue.' }
    $zip = [IO.Compression.ZipFile]::Open($Chemin, 'Update')
    try {
        foreach ($nom in 'Installer Chronos.bat', 'GUIDE-SETUP.pdf') {
            $source = $zip.GetEntry("programme/$nom")
            if (-not $source) { throw "Source absente du commit : $nom" }
            $entree = $zip.CreateEntry($nom)
            $lecture = $source.Open()
            $ecriture = $entree.Open()
            try { $lecture.CopyTo($ecriture) } finally { $ecriture.Dispose(); $lecture.Dispose() }
        }
        $ancienne = $zip.GetEntry('programme/VERSION')
        if ($ancienne) { $ancienne.Delete() }
        $entree = $zip.CreateEntry('programme/VERSION')
        $ecrivain = New-Object IO.StreamWriter($entree.Open(), (New-Object Text.UTF8Encoding $false))
        try { $ecrivain.Write("$Version`r`n$commit`r`n") } finally { $ecrivain.Dispose() }
        if ($Logo) {
            $ancienLogo = $zip.GetEntry('programme/logo.png')
            if ($ancienLogo) { $ancienLogo.Delete() }
            [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $Logo, 'programme/logo.png')
        }
        # Le setup n'embarque pas Git. Son inventaire vient des entrees de
        # l'archive du commit, avec VERSION et le logo explicitement prepares.
        $ancienInventaire = $zip.GetEntry('programme/.chronos-sources.json')
        if ($ancienInventaire) { $ancienInventaire.Delete() }
        $fichiers = @($zip.Entries | Where-Object {
            $_.FullName -like 'programme/*' -and -not $_.FullName.EndsWith('/')
        } | ForEach-Object { $_.FullName.Substring('programme/'.Length) })
        $inventaire = [ordered]@{ Format=1; Generateur='chronos-paquet'; Commit=$commit; Fichiers=$fichiers }
        [void](Lire-InventaireSources ([pscustomobject]$inventaire))
        $entree = $zip.CreateEntry('programme/.chronos-sources.json')
        $ecrivain = New-Object IO.StreamWriter($entree.Open(), (New-Object Text.UTF8Encoding $false))
        try { $ecrivain.Write(($inventaire | ConvertTo-Json -Depth 3)) } finally { $ecrivain.Dispose() }
    } finally { $zip.Dispose() }
    return (Test-PaquetAssistant -Chemin $Chemin)
}
