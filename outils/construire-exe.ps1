#Requires -Version 5.1
<#
    Construit Chronos-Setup.exe : l'assistant d'installation et tout le
    paquet, en un seul fichier a donner aux etablissements.

        .\outils\construire-exe.ps1
        .\outils\construire-exe.ps1 -Sortie D:\diffusion -Logo D:\logos\organisation.png
        .\outils\construire-exe.ps1 -Version 0.9.0-essai.1     # un essai, sans toucher VERSION

    Le paquet embarque est une archive git du commit courant (git archive) :
    seuls des fichiers suivis, donc jamais site.psd1, jamais une copie de site,
    jamais une modification non validee. Il ne porte que les valeurs fictives
    du projet ; les vraies sont demandees par l'assistant, sur place.

    Compilation par le compilateur C# 5 du .NET Framework 4.8, present sur
    tout Windows 10 et 11 : rien a telecharger ni a installer.

    L'executable n'est PAS signe. Recupere par un telechargement, Windows peut
    afficher "Windows a protege votre ordinateur" ; un antivirus peut aussi
    se mefier d'un executable qui lance PowerShell. Pour une diffusion large,
    le signer avec un certificat de signature de code.

    Le script produit donc aussi Chronos-Setup-<version>.zip, le meme paquet,
    a livrer avec l'executable : sans signature, c'est le repli quand Defender
    supprime le .exe (voir GUIDE-SETUP.md).
#>

[CmdletBinding()]
param(
    # Numero porte par le nom du fichier et affiche par l'assistant. Par
    # defaut, celui du fichier VERSION du depot.
    [ValidatePattern('^[0-9A-Za-z.-]+$')] [string] $Version,

    # Dossier ou deposer l'executable. Par defaut, a cote du projet, jamais
    # dedans : un .exe n'a rien a faire dans le depot.
    [string] $Sortie,

    # Logo de l'organisation (PNG), affiche par l'assistant et la console.
    # Il n'entre pas dans le depot, qui reste generique : il est ajoute au
    # paquet au moment de construire, sous le nom logo.png.
    [string] $Logo
)

$ErrorActionPreference = 'Stop'
$depot = Split-Path $PSScriptRoot
. (Join-Path $PSScriptRoot 'paquet-assistant.ps1')
if (-not $Sortie) { $Sortie = Split-Path $depot }
$Sortie = [IO.Path]::GetFullPath($Sortie)

$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $csc)) { throw "Compilateur C# introuvable : $csc (.NET Framework 4.8)." }
if (-not (Get-Command git -ErrorAction SilentlyContinue)) { throw 'git est introuvable sur ce poste.' }
if ($Logo) {
    $Logo = [IO.Path]::GetFullPath($Logo)
    if (-not (Test-Path $Logo) -or [IO.Path]::GetExtension($Logo) -ine '.png') { throw "logo introuvable ou pas en PNG : $Logo" }
}

Push-Location $depot
try {
    $commit = (& git rev-parse --short HEAD).Trim()
    if ($LASTEXITCODE -ne 0) { throw "ce dossier n'est pas un depot git : $depot" }
    if (-not $Version) {
        $fichierVersion = Join-Path $depot 'VERSION'
        if (-not (Test-Path $fichierVersion)) { throw "fichier VERSION absent : donner -Version." }
        $Version = ((& git show HEAD:VERSION) | Select-Object -First 1).Trim()
        if ($LASTEXITCODE -ne 0) { throw 'VERSION absent du commit.' }
    }
    # Ce qui n'est pas valide ne part pas : on le dit, pour ne pas croire
    # livrer une modification qui n'y est pas.
    $enCours = @(& git status --porcelain --untracked-files=no)
    if ($enCours) {
        Write-Host "   NOTE   modifications non validees, ABSENTES de l'executable :" -ForegroundColor Yellow
        $enCours | ForEach-Object { Write-Host "          $_" -ForegroundColor Yellow }
    }

    $travail = Join-Path $env:TEMP ('chronos-exe-' + [guid]::NewGuid())
    New-Item -ItemType Directory -Path $travail | Out-Null
    try {
        $paquet = Join-Path $travail 'paquet.zip'
        $nombre = Construire-PaquetAssistant -Depot $depot -Chemin $paquet -Version $Version -Logo $Logo
        $texteVersion = "$Version $commit"
        # Le compilateur lit lui aussi les sources du commit archive, pas une
        # modification locale qui ne correspondrait pas au paquet embarque.
        $contenu = Join-Path $travail 'contenu'
        [IO.Compression.ZipFile]::ExtractToDirectory($paquet, $contenu)

        New-Item -ItemType Directory -Force -Path $Sortie | Out-Null
        $exe = Join-Path $Sortie "Chronos-Setup-$Version.exe"
        $sources = Join-Path $contenu 'programme\outils\exe'
        $exeTravail = Join-Path $travail 'Chronos-Setup.exe'
        $arguments = @(
            '/nologo', '/target:winexe', '/optimize+', '/platform:anycpu',
            "/out:$exeTravail",
            "/win32manifest:$(Join-Path $sources 'Chronos-Setup.manifest')",
            "/win32icon:$(Join-Path $sources 'chronos.ico')",
            "/resource:$paquet,paquet.zip",
            '/r:System.IO.Compression.dll', '/r:System.IO.Compression.FileSystem.dll', '/r:System.Windows.Forms.dll',
            (Join-Path $sources 'Chronos-Setup.cs')
        )
        & $csc @arguments
        if ($LASTEXITCODE -ne 0) { throw "la compilation a echoue (code $LASTEXITCODE)" }

        # Le meme paquet, en zip, a livrer aussi : Defender peut supprimer
        # l'executable non signe (detection Wacatac!ml), alors que le
        # zip, lance par "Installer Chronos.bat", ouvre le meme assistant sans
        # alerte. Meme contenu octet pour octet que celui embarque dans l'exe.
        $zipSortie = Join-Path $Sortie "Chronos-Setup-$Version.zip"
        Copy-Item -LiteralPath $exeTravail -Destination $exe -Force
        Copy-Item -LiteralPath $paquet -Destination $zipSortie -Force
    } finally {
        $tempComplet = [IO.Path]::GetFullPath($env:TEMP).TrimEnd('\')
        $travailComplet = [IO.Path]::GetFullPath($travail)
        if ([IO.Path]::GetDirectoryName($travailComplet) -ne $tempComplet -or
            [IO.Path]::GetFileName($travailComplet) -notlike 'chronos-exe-*') {
            throw "Nettoyage refuse hors du dossier temporaire : $travailComplet"
        }
        Remove-Item -LiteralPath $travailComplet -Recurse -Force -ErrorAction SilentlyContinue
    }
} finally {
    Pop-Location
}

$empreinte = (Get-FileHash $exe -Algorithm SHA256).Hash
Write-Host ''
Write-Host "Chronos-Setup-$Version.exe construit." -ForegroundColor Green
Write-Host "  $exe"
Write-Host ("  {0:N0} octets, {1} fichiers du paquet, version '{2}'" -f (Get-Item $exe).Length, $nombre, $texteVersion)
Write-Host ("  logo : {0}" -f $(if ($Logo) { $Logo } else { 'aucun' }))
Write-Host "  SHA-256 : $empreinte"
Write-Host "Zip de repli construit : $zipSortie" -ForegroundColor Green
Write-Host "  SHA-256 : $((Get-FileHash $zipSortie -Algorithm SHA256).Hash)"
Write-Host '  A livrer avec l''exe : si Windows supprime l''exe, prendre le zip (voir GUIDE-SETUP.md).'
Write-Host '  Non signe : voir l''aide de ce script avant une diffusion large.' -ForegroundColor Yellow
