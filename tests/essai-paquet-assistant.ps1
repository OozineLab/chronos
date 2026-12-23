#Requires -Version 5.1
# Archive reelle depuis un depot fictif et lancement simule : aucune installation.
$ErrorActionPreference = 'Stop'
$env:PSModulePath = Join-Path $PSHOME 'Modules'
. (Join-Path (Split-Path $PSScriptRoot) 'outils/paquet-assistant.ps1')
. (Join-Path (Split-Path $PSScriptRoot) 'outils/demarrer-assistant.ps1') -Bibliotheque
$depot = Split-Path $PSScriptRoot
$tempRacine = [IO.Path]::GetFullPath($env:TEMP).TrimEnd('\')
$bac = Join-Path $tempRacine ('chronos-paquet-essai-' + [guid]::NewGuid())
$fixture = Join-Path $bac "sources d'essai & paquet"
New-Item -ItemType Directory -Path $fixture -Force | Out-Null
$script:nombre = 0

function Verifier([bool] $Condition, [string] $Message) {
    if (-not $Condition) { throw $Message }
}
function Refuse([scriptblock] $Action) {
    $refuse = $false
    try { & $Action | Out-Null } catch { $refuse = $true }
    Verifier $refuse 'Action invalide acceptee.'
}
function Essai([string] $Nom, [scriptblock] $Action) {
    & $Action
    $script:nombre++
    Write-Host "OK $Nom"
}
function Lire-Entree([IO.Compression.ZipArchive] $Zip, [string] $Nom) {
    $lecteur = New-Object IO.StreamReader($Zip.GetEntry($Nom).Open())
    try { return $lecteur.ReadToEnd() } finally { $lecteur.Dispose() }
}
function Alterer([string] $Nom, [scriptblock] $Action) {
    $copie = Join-Path $bac ($Nom + '.zip')
    Copy-Item -LiteralPath $paquet -Destination $copie
    $archive = [IO.Compression.ZipFile]::Open($copie, 'Update')
    try { & $Action $archive } finally { $archive.Dispose() }
    Refuse { Test-PaquetAssistant $copie }
}

try {
    # Seulement les sources suivies. Jamais une vraie fiche, meme ajoutee par erreur.
    $fichiers = @(& git -C $depot -c core.quotepath=false ls-files)
    if ($LASTEXITCODE -ne 0) { throw 'Lecture des sources impossible.' }
    foreach ($nom in $fichiers) {
        if ((Split-Path -Leaf $nom) -ieq 'site.psd1') { throw 'Fiche reelle interdite.' }
        $cible = Join-Path $fixture $nom
        New-Item -ItemType Directory -Force -Path (Split-Path $cible) | Out-Null
        Copy-Item -LiteralPath (Join-Path $depot $nom) -Destination $cible
    }
    & git -C $fixture init -q
    if ($LASTEXITCODE) { throw 'Initialisation du depot fictif impossible.' }
    & git -C $fixture add .
    if ($LASTEXITCODE) { throw 'Ajout des sources fictives impossible.' }
    & git -C $fixture -c user.name=Essai -c user.email=essai@exemple.fr -c commit.gpgsign=false commit -qm 'Sources de test'
    if ($LASTEXITCODE) { throw 'Commit fictif impossible.' }
    $commit = (& git -C $fixture rev-parse HEAD).Trim()
    $sourceAvant = [IO.File]::ReadAllText((Join-Path $fixture 'outils\assistant-chronos.ps1'))
    Add-Content -LiteralPath (Join-Path $fixture 'outils\assistant-chronos.ps1') -Value 'MODIFICATION_NON_VALIDEE'
    [IO.File]::WriteAllText((Join-Path $fixture 'site.psd1'), 'FICHE_FICTIVE_NON_SECRETE')
    [IO.File]::WriteAllText((Join-Path $fixture 'non-suivi.txt'), 'NON_SUIVI')
    $paquet = Join-Path $bac 'paquet.zip'
    Construire-PaquetAssistant -Depot $fixture -Chemin $paquet -Version essai.69 | Out-Null

    Essai 'Un seul lanceur visible, contenu technique et compatibilite conserves' {
        $zip = [IO.Compression.ZipFile]::OpenRead($paquet)
        try {
            $racine = @($zip.Entries | Where-Object { $_.FullName -notmatch '/' } | ForEach-Object { $_.FullName })
            Verifier ($racine.Count -eq 2 -and 'Installer Chronos.bat' -in $racine -and 'GUIDE-SETUP.pdf' -in $racine) 'Racine ambigue.'
            Verifier (@($zip.Entries | Where-Object { $_.FullName -match '^programme/[1-5] - .*\.bat$' }).Count -eq 5) 'Compatibilite manuelle perdue.'
            Verifier ((Lire-Entree $zip 'Installer Chronos.bat') -ceq (Lire-Entree $zip 'programme/Installer Chronos.bat')) 'Lanceurs differents.'
        } finally { $zip.Dispose() }
    }
    Essai 'Le commit fournit les sources, les fichiers locaux ne partent pas' {
        $zip = [IO.Compression.ZipFile]::OpenRead($paquet)
        try {
            Verifier ((Lire-Entree $zip 'programme/outils/assistant-chronos.ps1') -ceq $sourceAvant) 'Modification locale embarquee.'
            Verifier (-not $zip.GetEntry('programme/site.psd1') -and -not $zip.GetEntry('programme/non-suivi.txt')) 'Fichier local embarque.'
            Verifier ((Lire-Entree $zip 'programme/VERSION') -ceq "essai.69`r`n$commit`r`n") 'Version ou commit incorrect.'
        } finally { $zip.Dispose() }
    }
    Essai 'Refus des fichiers sensibles, chemins de sortie et lanceurs parasites' {
        foreach ($nom in 'programme/site.psd1', 'programme/../intrus', '/absolu', 'Autre.bat') {
            Alterer ([guid]::NewGuid().ToString()) { param($z) $e=$z.CreateEntry($nom); $f=$e.Open(); $f.WriteByte(1); $f.Dispose() }
        }
    }
    Essai 'Refus des modules manquants et entrees repetees' {
        Alterer 'module-manquant' { param($z) $z.GetEntry('programme/serveur/regles_comptage.py').Delete() }
        Alterer 'schema-manquant' { param($z) $z.GetEntry('programme/serveur/schema_base.py').Delete() }
        Alterer 'python-integrite-manquante' { param($z) $z.GetEntry('programme/outils/python-integrite.ps1').Delete() }
        Alterer 'python-reference-manquante' { param($z) $z.GetEntry('programme/outils/python-reference.json').Delete() }
        Alterer 'python-reference-inconnue' { param($z)
            $document = (Lire-Entree $z 'programme/outils/python-reference.json') | ConvertFrom-Json
            $document.Format = 999
            $z.GetEntry('programme/outils/python-reference.json').Delete()
            $ecrivain = New-Object IO.StreamWriter($z.CreateEntry('programme/outils/python-reference.json').Open())
            try { $ecrivain.Write(($document | ConvertTo-Json -Depth 5)) } finally { $ecrivain.Dispose() }
        }
        Alterer 'processus-manquant' { param($z) $z.GetEntry('programme/outils/processus-coeur.ps1').Delete() }
        Alterer 'remplacements-manquant' { param($z) $z.GetEntry('programme/outils/remplacements-coeur.ps1').Delete() }
        Alterer 'validation-manquante' { param($z) $z.GetEntry('programme/outils/reglages-coeur.ps1').Delete() }
        Alterer 'sources-manquantes' { param($z) $z.GetEntry('programme/outils/sources-copie.ps1').Delete() }
        Alterer 'inventaire-manquant' { param($z) $z.GetEntry('programme/.chronos-sources.json').Delete() }
        Alterer 'inventaire-incomplet' { param($z)
            $document = (Lire-Entree $z 'programme/.chronos-sources.json') | ConvertFrom-Json
            $document.Fichiers = @($document.Fichiers | Where-Object { $_ -cne 'personnaliser.ps1' })
            $z.GetEntry('programme/.chronos-sources.json').Delete()
            $ecrivain = New-Object IO.StreamWriter($z.CreateEntry('programme/.chronos-sources.json').Open())
            try { $ecrivain.Write(($document | ConvertTo-Json -Depth 3)) } finally { $ecrivain.Dispose() }
        }
        Alterer 'fichier-non-inventorie' { param($z) [void]$z.CreateEntry('programme/extra-fictif.txt') }
        Alterer 'doublon' { param($z) [void]$z.CreateEntry('Installer Chronos.bat') }
    }
    Essai 'Logo ajoute sans changer les sources du depot' {
        $logo = Join-Path $bac 'logo.png'
        [IO.File]::WriteAllBytes($logo, [Convert]::FromBase64String('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+j3ioAAAAASUVORK5CYII='))
        $avecLogo = Join-Path $bac 'logo.zip'
        Construire-PaquetAssistant -Depot $fixture -Chemin $avecLogo -Version essai.69 -Logo $logo | Out-Null
        $zip = [IO.Compression.ZipFile]::OpenRead($avecLogo)
        try { Verifier ($zip.GetEntry('programme/logo.png').Length -eq (Get-Item $logo).Length) 'Logo absent.' }
        finally { $zip.Dispose() }
    }
    Essai 'Vrai paquet extrait : copie personnalisee sans Git ni fichiers locaux' {
        $extraction = Join-Path $bac 'sources extraites'
        [IO.Compression.ZipFile]::ExtractToDirectory($paquet, $extraction)
        $programme = Join-Path $extraction 'programme'
        Verifier (-not (Test-Path -LiteralPath (Join-Path $programme '.git'))) 'Git embarque dans le paquet'
        $fiche = Join-Path $bac 'fiche-fictive-paquet.psd1'
        $modele = [IO.File]::ReadAllText((Join-Path $programme 'site.exemple.psd1'))
        [IO.File]::WriteAllText($fiche, $modele.Replace('CHANGE-MOI', 'FICTIF-PAQUET-0123456789'), (New-Object Text.UTF8Encoding $false))
        [IO.File]::WriteAllText((Join-Path $programme 'journal-local.log'), 'FICTIF NON LIVRABLE')
        $copie = Join-Path $bac 'copie personnalisee du paquet'
        $ancienPath = $env:PATH
        try {
            $env:PATH = ''
            & (Join-Path $programme 'personnaliser.ps1') -Config $fiche -Sortie $copie
        } finally { $env:PATH = $ancienPath }
        Verifier (Test-Path -LiteralPath (Join-Path $copie 'serveur\collecteur.py')) 'Collecteur absent de la copie sans Git'
        Verifier (Test-Path -LiteralPath (Join-Path $copie '.chronos-copie.json')) 'Copie non terminee'
        Verifier (-not (Test-Path -LiteralPath (Join-Path $copie 'journal-local.log'))) 'Journal local copie'
        Verifier (-not (Test-Path -LiteralPath (Join-Path $copie '.chronos-sources.json'))) 'Inventaire reutilise dans la copie du site'
    }
    Essai 'Compilation du vrai executable depuis les sources validees' {
        # Un fichier local invalide ne doit pas remplacer le C# du commit.
        Add-Content -LiteralPath (Join-Path $fixture 'outils\exe\Chronos-Setup.cs') -Value 'C_SHARP_LOCAL_INVALIDE'
        $sortie = Join-Path $bac 'livraison'
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $fixture 'outils\construire-exe.ps1') -Version essai.69 -Sortie $sortie
        Verifier ($LASTEXITCODE -eq 0) 'Construction complete echouee.'
        $script:exeEssai = Join-Path $sortie 'Chronos-Setup-essai.69.exe'
        $script:zipEssai = Join-Path $sortie 'Chronos-Setup-essai.69.zip'
        Verifier ((Test-Path $script:exeEssai) -and (Test-Path $script:zipEssai)) 'Livraison incomplete.'
    }
    Essai 'Meme archive dans le zip et executable, extraction seule sans installation' {
        # Charge des octets : pas de lancement de l'exe, pas d'UAC ni de WinForms.
        $assembly = [Reflection.Assembly]::Load([IO.File]::ReadAllBytes($script:exeEssai))
        $ressource = $assembly.GetManifestResourceStream('paquet.zip')
        $embarque = Join-Path $bac 'embarque.zip'
        $flux = [IO.File]::Create($embarque)
        try { $ressource.CopyTo($flux) } finally { $flux.Dispose(); $ressource.Dispose() }
        Verifier ((Get-FileHash $embarque).Hash -eq (Get-FileHash $script:zipEssai).Hash) 'Zip et executable differents.'
        $extraire = $assembly.GetType('Programme').GetMethod('Extraire', [Reflection.BindingFlags]'NonPublic,Static')
        $destination = Join-Path $bac 'extraction seule'
        $argumentsExtraction = New-Object object[] 2
        $argumentsExtraction[0] = $assembly
        $argumentsExtraction[1] = [string]$destination
        [void]$extraire.Invoke($null, $argumentsExtraction)
        Verifier (Test-Path (Join-Path $destination 'programme\outils\assistant-chronos.ps1')) 'Assistant absent apres extraction.'
        Verifier (Test-Path (Join-Path $destination 'Installer Chronos.bat')) 'Lanceur absent apres extraction.'
        Verifier (-not (Test-Path (Join-Path $destination '1 - Verifier les prerequis.bat'))) 'Cinq etapes exposees a la racine.'
    }
    Essai 'Le vrai bat trouve son script depuis les sources et le paquet' {
        foreach ($sousDossier in 'sources', 'paquet') {
            $racine = Join-Path $bac ("lanceur d'essai & " + $sousDossier)
            $relatif = if ($sousDossier -eq 'paquet') { 'programme\outils' } else { 'outils' }
            $outils = Join-Path $racine $relatif
            New-Item -ItemType Directory -Path $outils -Force | Out-Null
            Copy-Item -LiteralPath (Join-Path $depot 'Installer Chronos.bat') -Destination $racine
            # Remplace seulement l'executant par un temoin inoffensif : aucun UAC.
            [IO.File]::WriteAllText((Join-Path $outils 'demarrer-assistant.ps1'),
                '[IO.File]::WriteAllText((Join-Path $PSScriptRoot "temoin.txt"), $PSScriptRoot); exit 0')
            $info = New-Object Diagnostics.ProcessStartInfo
            $info.FileName = Join-Path $env:SystemRoot 'System32\cmd.exe'
            $info.Arguments = '/d /c ""' + (Join-Path $racine 'Installer Chronos.bat') + '""'
            $info.WorkingDirectory = $bac
            $info.UseShellExecute = $false
            $info.CreateNoWindow = $true
            $info.RedirectStandardInput = $true
            $processus = [Diagnostics.Process]::Start($info)
            try {
                $processus.StandardInput.Close()
                if (-not $processus.WaitForExit(15000)) { $processus.Kill(); throw 'Lanceur bloque.' }
                Verifier ($processus.ExitCode -eq 0) 'Echec du vrai lanceur.'
                Verifier ([IO.File]::ReadAllText((Join-Path $outils 'temoin.txt')) -ceq $outils) 'Mauvais script lance.'
            } finally { $processus.Dispose() }
        }
    }
    # Ne jamais appeler le vrai Start-Process dans les essais d'elevation.
    $script:appel = $null
    function Start-Process {
        param($FilePath, $Verb, $WindowStyle, $ArgumentList, $ErrorAction)
        $script:appel = @{ Fichier=$FilePath; Verbe=$Verb; Fenetre=$WindowStyle; Arguments=$ArgumentList }
    }
    Essai 'Chemin avec espaces, apostrophe et esperluette transmis a -File' {
        Verifier ((Demarrer-AssistantChronos -Dossier (Join-Path $fixture 'outils')) -eq 0) 'Lancement simule echoue.'
        Verifier ($script:appel.Verbe -eq 'RunAs' -and $script:appel.Fenetre -eq 'Hidden') 'Elevation incorrecte.'
        Verifier ('-STA' -in $script:appel.Arguments -and '-Command' -notin $script:appel.Arguments) 'Commande interpretee.'
        Verifier ($script:appel.Arguments[-1] -ceq ('"{0}"' -f (Join-Path $fixture 'outils\assistant-chronos.ps1'))) 'Chemin abime.'
    }
    Essai 'Assistant absent refuse avant elevation' {
        $script:appel = $null
        Verifier ((Demarrer-AssistantChronos -Dossier $bac) -eq 1 -and $null -eq $script:appel) 'Paquet incomplet lance.'
    }
    function Start-Process { throw 'Elevation refusee pour cet essai' }
    Essai 'Refus elevation retourne un echec' {
        Verifier ((Demarrer-AssistantChronos -Dossier (Join-Path $fixture 'outils')) -eq 1) 'Refus masque.'
    }
    Write-Host "$script:nombre essais reussis, aucune installation lancee."
} finally {
    $bacComplet = [IO.Path]::GetFullPath($bac)
    if ([IO.Path]::GetDirectoryName($bacComplet) -ne $tempRacine -or
        [IO.Path]::GetFileName($bacComplet) -notlike 'chronos-paquet-essai-*') {
        throw 'Nettoyage refuse hors du bac temporaire.'
    }
    Remove-Item -LiteralPath $bacComplet -Recurse -Force
}
