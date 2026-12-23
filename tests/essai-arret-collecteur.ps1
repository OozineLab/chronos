#Requires -Version 5.1
<#
    Donnees de processus fictives. Le vrai Stop-Collecteur est extrait par AST,
    sans charger l'installation. Aucun processus ni aucune tache reels modifies.
#>
param([string] $RacineSources = (Split-Path $PSScriptRoot))
$ErrorActionPreference = 'Stop'
$env:PSModulePath = Join-Path $PSHOME 'Modules'
$reussis = 0
$echecs = 0
$Python = 'C:\Chronos\python\python.exe'
$DossierApp = 'C:\Chronos\app'
$scriptCollecteur = Join-Path $DossierApp 'collecteur.py'
$TacheCollecteur = 'TACHE-FICTIVE'

function Verifier([bool] $Condition, [string] $Message) {
    if (-not $Condition) { throw $Message }
}
function Essai([string] $Nom, [scriptblock] $Action) {
    try { & $Action; $script:reussis++; Write-Host "OK $Nom" }
    catch { $script:echecs++; Write-Host "ECHEC $Nom : $($_.Exception.Message)" }
}
function Processus([int] $Identifiant = 11, [string] $Executable = $Python,
                   [string] $Ligne = ('"{0}" "{1}"' -f $Python, $scriptCollecteur)) {
    [pscustomobject]@{ ProcessId=$Identifiant; ExecutablePath=$Executable; CommandLine=$Ligne;
        CreationDate=[datetime]'2026-05-04T10:00:00' }
}

# Ces substituts sont presents AVANT tout chargement de code teste.
function Disable-ScheduledTask { param($TaskName)
    Verifier ($TaskName -ceq $TacheCollecteur) 'Mauvaise tache suspendue'
    $script:appels.Add('suspendre')
}
function Stop-ScheduledTask { param($TaskName, $ErrorAction)
    Verifier ($TaskName -ceq $TacheCollecteur) 'Mauvaise tache arretee'
    $script:appels.Add('tache')
}
function Get-CimInstance { param($ClassName, $Filter, $ErrorAction)
    Verifier ($ClassName -ceq 'Win32_Process') 'Classe CIM inattendue'
    if ($script:erreurInventaire) { throw 'CIM-FICTIF' }
    if ($Filter -ceq "Name = 'python.exe'") { return $script:inventaire }
    Verifier ($Filter -match '^ProcessId = ([1-9][0-9]*)$') 'Filtre CIM inattendu'
    $script:appels.Add('relire')
    if ($script:erreurRelecture) { throw 'CIM-RELECTURE-FICTIF' }
    $identifiant = [int]$Matches[1]
    if ($script:disparu) { return }
    if ($script:remplace) { return $script:remplace }
    return $script:inventaire | Where-Object { $_.ProcessId -eq $identifiant }
}
function Get-Process { param($Id, $ErrorAction)
    # Un processus qui a disparu avant l'arret n'existe plus pour Windows non plus.
    if ($script:disparuAvantArret) { return }
    return [pscustomobject]@{ Id = $Id }
}
function Stop-Process { param($Id, [switch] $Force, $ErrorAction)
    Verifier ([bool]$Force) 'Arret force attendu dans cet adaptateur'
    if ($script:disparuAvantArret) { throw 'PROCESSUS-INTROUVABLE-FICTIF' }
    if ($script:erreurArret) { throw 'ARRET-FICTIF' }
    $script:appels.Add('processus')
    $script:arretes.Add([int]$Id)
}
function Get-EtatCollecteur { return $null }
function Start-Sleep { throw 'Attente non prevue dans cet essai' }
function Initialiser {
    $script:inventaire = @()
    $script:remplace = $null
    $script:disparu = $false
    $script:erreurInventaire = $false
    $script:erreurRelecture = $false
    $script:erreurArret = $false
    $script:disparuAvantArret = $false
    $script:arretes = New-Object 'Collections.Generic.List[int]'
    $script:appels = New-Object 'Collections.Generic.List[string]'
}
function Refus([scriptblock] $Action) {
    $refuse = $false
    try { & $Action | Out-Null } catch { $refuse = $true }
    Verifier $refuse 'Operation ambigue non refusee'
    Verifier ($script:arretes.Count -eq 0) 'Processus arrete avant le refus'
}

$erreurs = $null
$arbre = [Management.Automation.Language.Parser]::ParseFile(
    (Join-Path $RacineSources 'outils\chronos-fonctions.ps1'), [ref]$null, [ref]$erreurs)
if ($erreurs) { throw 'Erreur syntaxique dans les sources' }
$fonction = $arbre.Find({ param($n)
    $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Stop-Collecteur'
}, $true)
if (-not $fonction) { throw 'Stop-Collecteur absent' }
. ([scriptblock]::Create($fonction.Extent.Text))
$module = Join-Path $RacineSources 'outils\processus-coeur.ps1'
if (Test-Path -LiteralPath $module) { . $module }

# Ce premier cas reproduit le defaut meme sur la source anterieure au module.
Essai 'seul le collecteur cible est arrete, pas les homonymes' {
    Initialiser
    $script:inventaire = @(Processus; Processus 22 'C:\Autre\python.exe' 'C:\Autre\python.exe C:\Autre\collecteur.py';
        Processus 33 $Python ('"{0}" "C:\Chronos-autre\app\collecteur.py"' -f $Python);
        Processus 44 $Python ('"{0}" "C:\Chronos\app\rapport.py"' -f $Python))
    Verifier (Stop-Collecteur) 'Arret cible non confirme'
    Verifier (($script:arretes -join ',') -ceq '11') 'Un processus etranger a ete arrete'
}

if (Test-Path -LiteralPath $module) {
    Essai 'chemins cibles quotidiens, espaces et casse' {
        foreach ($paire in @(@($Python,$scriptCollecteur), @('C:\Chronos essai\python\python.exe','C:\Chronos essai\app\collecteur.py'))) {
            $objet = Processus 11 $paire[0].ToUpperInvariant() ('"{0}" "{1}"' -f $paire[0], $paire[1])
            Verifier ((Get-RoleProcessusCollecteur $objet $paire[0] $paire[1]) -ceq 'Collecteur') 'Chemin connu non reconnu'
        }
        $objet = Processus 11 $Python ($Python + ' ' + $scriptCollecteur)
        Verifier ((Get-RoleProcessusCollecteur $objet $Python $scriptCollecteur) -ceq 'Collecteur') 'Arguments sans espaces non reconnus'
    }
    Essai 'commande trompeuse, relative ou inhabituelle : jamais une cible' {
        foreach ($commande in @('"{0}" -c "print(''collecteur.py'')"',
            '"{0}" -u "{1}"', '"{0}" collecteur.py', '"{0}" "{1}".bak',
            '"{0}" "C:\Autre\collecteur.py" "{1}"', '"{0}" "{1}" --inconnu')) {
            $objet = Processus 11 $Python ($commande -f $Python, $scriptCollecteur)
            Verifier ((Get-RoleProcessusCollecteur $objet $Python $scriptCollecteur) -cne 'Collecteur') 'Commande ambigue acceptee'
        }
    }
    Essai 'mauvais interpreteur et script cible : refus conservateur' {
        $objet = Processus 11 'C:\Autre\python.exe'
        Verifier ((Get-RoleProcessusCollecteur $objet $Python $scriptCollecteur) -ceq 'Indetermine') 'Interpreteur different accepte'
    }
    Essai 'metadonnees manquantes : pas d arret force' {
        foreach ($objet in @((Processus 11 ''), (Processus 11 $Python ''), (Processus 11 '' ''))) {
            Initialiser
            $script:inventaire = @($objet)
            Refus { Stop-Collecteur }
        }
    }
    Essai 'inventaire ambigu refuse avant tout arret force' {
        Initialiser
        $script:inventaire = @(Processus; Processus 22 $Python ('"{0}" -u "{1}"' -f $Python, $scriptCollecteur))
        Refus { Stop-Collecteur }
    }
    Essai 'identite relue avant arret, ordre conserve' {
        Initialiser
        $script:inventaire = @(Processus)
        Verifier (Stop-Collecteur) 'Arret non confirme'
        Verifier (($script:appels -join ',') -ceq 'suspendre,tache,relire,processus') 'Identite non relue avant arret'
    }
    Essai 'PID remplace par un autre programme : refus' {
        Initialiser
        $script:inventaire = @(Processus)
        $script:remplace = Processus 11 'C:\Autre\python.exe' 'C:\Autre\python.exe C:\Autre\collecteur.py'
        Refus { Stop-Collecteur }
    }
    Essai 'PID remplace par un nouveau collecteur : refus' {
        Initialiser
        $script:inventaire = @(Processus)
        $script:remplace = Processus
        $script:remplace.CreationDate = [datetime]'2026-05-04T11:00:00'
        Refus { Stop-Collecteur }
    }
    Essai 'date de creation absente : refus' {
        Initialiser
        $objet = Processus
        $objet.CreationDate = $null
        $script:inventaire = @($objet)
        Refus { Stop-Collecteur }
    }
    Essai 'processus termine pendant la relecture : pas d arret' {
        Initialiser
        $script:inventaire = @(Processus)
        $script:disparu = $true
        Verifier (Stop-Collecteur) 'Processus termine traite comme erreur'
        Verifier ($script:arretes.Count -eq 0) 'Arret d un processus disparu'
    }
    Essai 'processus disparu entre la relecture et l arret : succes, pas d echec d installation' {
        Initialiser
        $script:inventaire = @(Processus)
        $script:disparuAvantArret = $true
        Verifier (Stop-Collecteur) 'Processus deja absent traite comme erreur'
        Verifier (($script:appels -join ',') -ceq 'suspendre,tache,relire') 'Arret tente a tort ou relecture manquante'
    }
    Essai 'echec CIM : operation refusee' {
        Initialiser
        $script:erreurInventaire = $true
        Refus { Stop-Collecteur }
    }
    Essai 'echec de relecture CIM : aucun arret' {
        Initialiser
        $script:inventaire = @(Processus)
        $script:erreurRelecture = $true
        Refus { Stop-Collecteur }
    }
    Essai 'arret refuse par Windows : pas de succes silencieux' {
        Initialiser
        $script:inventaire = @(Processus)
        $script:erreurArret = $true
        Refus { Stop-Collecteur }
    }
} else {
    Write-Host 'Module de decision absent de cette ancienne source : seul le cas de regression a ete lance.'
}
Write-Host "$reussis essais reussis, $echecs echec(s). Aucun processus ou tache reels modifies."
if ($echecs) { exit 1 }
