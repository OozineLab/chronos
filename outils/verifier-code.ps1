#Requires -Version 5.1
<#
    Verification locale et GitHub Actions, sans production ni fiche reelle.
    powershell -NoProfile -ExecutionPolicy Bypass -File outils\verifier-code.ps1
    Python 3.13 et Git requis ; aucune dependance Python supplementaire.
#>
param([string] $Python = 'python')
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSVersion.Major -ne 5 -or $PSVersionTable.PSEdition -ne 'Desktop') {
    throw 'Lancez cet outil avec Windows PowerShell 5.1 (powershell.exe), pas pwsh.'
}
# Le processus appelant peut etre PowerShell 7 : garder les modules natifs 5.1.
$env:PSModulePath = Join-Path $PSHOME 'Modules'
$depot = Split-Path $PSScriptRoot

function Executer-Python([string[]] $Arguments) {
    & $Python -B @Arguments
    if ($LASTEXITCODE -ne 0) { throw "Verification Python en echec (code $LASTEXITCODE)." }
}

Push-Location -LiteralPath $depot
try {
    # Compile en memoire : pas d'import de l'application ni de __pycache__.
    $compilation = @'
import pathlib, subprocess, sys
root = pathlib.Path(sys.argv[1])
names = subprocess.check_output(['git', '-C', str(root), 'ls-files', '-z', '--', '*.py'])
paths = [root / n.decode('utf-8') for n in names.split(b'\0') if n]
if not paths:
    raise SystemExit('Aucune source Python suivie : verification impossible.')
for path in paths:
    compile(path.read_bytes(), str(path), 'exec')
print(f'Syntaxe Python : {len(paths)} fichiers suivis, OK')
'@
    Executer-Python @('-c', $compilation, $depot)

    $fichiers = @(& git -C $depot -c core.quotepath=false ls-files -- '*.ps1' '*.psd1')
    if ($LASTEXITCODE -ne 0) { throw 'Git ne peut pas lister les scripts PowerShell.' }
    # Double protection : seulement les fichiers suivis, jamais une vraie fiche.
    $fichiers = @($fichiers | Where-Object { (Split-Path -Leaf $_) -ine 'site.psd1' })
    if (-not $fichiers.Count) { throw 'Aucun script PowerShell suivi : verification impossible.' }
    foreach ($nom in $fichiers) {
        $erreurs = $null
        [void][Management.Automation.Language.Parser]::ParseFile(
            (Join-Path $depot $nom), [ref]$null, [ref]$erreurs)
        if ($erreurs) { throw ("Syntaxe PowerShell : $nom : " + ($erreurs | Out-String)) }
    }
    Write-Host "Syntaxe Windows PowerShell 5.1 : $($fichiers.Count) fichiers suivis, OK"

    # Le coeur se teste seul, sans fichier de configuration ni appel Windows.
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests/essai-reglages.ps1
    if ($LASTEXITCODE -ne 0) { throw 'Essais du coeur des reglages en echec.' }
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests/essai-reglages-fichiers.ps1
    if ($LASTEXITCODE -ne 0) { throw 'Essais des fichiers de reglages en echec.' }
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests/essai-remplacements.ps1
    if ($LASTEXITCODE -ne 0) { throw 'Essais des remplacements en echec.' }
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests/essai-inventaire-sources.ps1
    if ($LASTEXITCODE -ne 0) { throw 'Essais des inventaires de sources en echec.' }
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests/essai-restrictions-gpo.ps1
    if ($LASTEXITCODE -ne 0) { throw 'Essais des strategies bloquantes en echec.' }

    # Les essais actuels isolent leurs reglages, donnees et services en local.
    foreach ($essai in 'outils/essai-api-admin.py', 'tests/essai-rapport-mise-en-page.py', 'tests/essai-plein-ecran.py') {
        Executer-Python @($essai)
    }
    if (Test-Path -LiteralPath 'tests/essai-personnalisation.py') {
        Executer-Python @('tests/essai-personnalisation.py')
    }
    if (Test-Path -LiteralPath 'tests/essai-droits-code.ps1') {
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests/essai-droits-code.ps1
        if ($LASTEXITCODE -ne 0) { throw 'Essais des droits du code en echec.' }
    }
    if (Test-Path -LiteralPath 'tests/essai-cle-export.ps1') {
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests/essai-cle-export.ps1
        if ($LASTEXITCODE -ne 0) { throw 'Essais de la cle d''export en echec.' }
    }
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests/essai-paquet-assistant.ps1
    if ($LASTEXITCODE -ne 0) { throw 'Essais du paquet assistant en echec.' }
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests/essai-demandes-rapport.ps1
    if ($LASTEXITCODE -ne 0) { throw 'Essais de la console des rapports en echec.' }
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests/essai-restauration-action.ps1
    if ($LASTEXITCODE -ne 0) { throw 'Essais de l action de restauration en echec.' }
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests/essai-arret-collecteur.ps1
    if ($LASTEXITCODE -ne 0) { throw 'Essais de l arret du collecteur en echec.' }
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests/essai-etat-taches.ps1
    if ($LASTEXITCODE -ne 0) { throw 'Essais de l etat des taches en echec.' }
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests/essai-verrouillage.ps1
    if ($LASTEXITCODE -ne 0) { throw 'Essais du verrouillage de session en echec.' }
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests/essai-protection-deploiement.ps1
    if ($LASTEXITCODE -ne 0) { throw 'Essais de protection du deploiement en echec.' }
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests/essai-version-affichee.ps1
    if ($LASTEXITCODE -ne 0) { throw 'Essais de la version affichee en echec.' }
    if (Test-Path -LiteralPath 'tests' -PathType Container) {
        Executer-Python @('-m', 'unittest', 'discover', '-s', 'tests', '-v')
    }
    Write-Host 'Verifications terminees sans erreur.'
} finally { Pop-Location }
