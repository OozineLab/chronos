#Requires -Version 5.1
<#
    Bloc Restaurer et dispatch reels, extraits par AST sans charger le script
    d'installation. Appels Windows/Python simules, fichiers strictement fictifs.
#>
param([string] $RacineSources = (Split-Path $PSScriptRoot))
$ErrorActionPreference = 'Stop'
$env:PSModulePath = Join-Path $PSHOME 'Modules'
$racineTemp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$bac = Join-Path $racineTemp ('chronos-restauration-action-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($bac)
$reussis = 0
$echecs = 0

function Verifier([bool] $Condition, [string] $Message) {
    if (-not $Condition) { throw $Message }
}
function Essai([string] $Nom, [scriptblock] $Action) {
    try { & $Action; $script:reussis++; Write-Host "OK $Nom" }
    catch { $script:echecs++; Write-Host "ECHEC $Nom : $($_.Exception.Message)" }
}

try {
    $erreurs = $null
    $arbre = [Management.Automation.Language.Parser]::ParseFile(
        (Join-Path $RacineSources 'outils\chronos-action.ps1'), [ref]$null, [ref]$erreurs)
    if ($erreurs) { throw 'Erreur syntaxique dans les sources.' }
    $bloc = @($arbre.EndBlock.Statements | Where-Object {
        $_ -is [Management.Automation.Language.AssignmentStatementAst] -and
        $_.Left.Extent.Text -eq '$actions[''Restaurer'']'
    })
    $dispatch = @($arbre.EndBlock.Statements | Where-Object {
        $_ -is [Management.Automation.Language.TryStatementAst]
    })
    Verifier ($bloc.Count -eq 1 -and $dispatch.Count -eq 1) 'Action ou dispatch introuvable.'
    $ecrire = $arbre.Find({ param($n)
        $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Ecrire'
    }, $true).Extent.Text
    $aides = @($arbre.EndBlock.Statements | Where-Object {
        $_ -is [Management.Automation.Language.FunctionDefinitionAst] -and
        $_.Name -in 'Section', 'Ok', 'Info', 'Note'
    } | ForEach-Object { $_.Extent.Text }) -join "`n"

    # Chaque cas execute le vrai dispatch dans un processus enfant pour verifier
    # son code de sortie, sans charger chronos-fonctions ni toucher aux taches.
    $prelude = @'
param([string] $Cas, [string] $Sortie)
$ErrorActionPreference = 'Stop'
$DossierDonnees = 'DONNEES-FICTIVES'
$Parametres = $null
$Action = 'Restaurer'
$p = [pscustomobject]@{ Fichier = 'ARCHIVE-FICTIVE.zip' }
$flux = New-Object IO.StreamWriter($Sortie, $false, (New-Object Text.UTF8Encoding $false))
$flux.AutoFlush = $true
$actions = @{}
function Test-Path { param($LiteralPath)
    if ($LiteralPath -cne 'ARCHIVE-FICTIVE.zip') { throw 'Lecture inattendue' }
    return $Cas -ne 'absente'
}
function Stop-Collecteur {
    $flux.WriteLine('APPEL arret')
    if ($Cas -eq 'arret-erreur') { throw 'ARRET-FICTIF' }
    return $Cas -ne 'arret-refuse'
}
function Invoke-Python { param($Script, $Arguments)
    if ($Script -cne 'sauvegarde.py' -or $Arguments.Count -ne 2 -or
        $Arguments[0] -cne '--restaurer' -or $Arguments[1] -cne 'ARCHIVE-FICTIVE.zip') {
        throw 'Commande Python inattendue'
    }
    $flux.WriteLine('APPEL restauration')
    if ($Cas -in 'python-erreur', 'python-erreur-demarrage-erreur') { throw 'PYTHON-FICTIF' }
    $codePython = if ($Cas -in 'restauration-echec', 'double-echec') { 7 } else { 0 }
    return [pscustomobject]@{ Code = $codePython; Sortie = 'SORTIE-FICTIVE'; Erreurs = '' }
}
function Start-Collecteur {
    $flux.WriteLine('APPEL demarrage')
    if ($Cas -in 'demarrage-erreur', 'python-erreur-demarrage-erreur') { throw 'DEMARRAGE-FICTIF' }
    return $Cas -notin 'demarrage-absent', 'double-echec'
}
'@
    $pilote = Join-Path $bac 'pilote.ps1'
    [IO.File]::WriteAllText($pilote, ($prelude, $ecrire, $aides, $bloc[0].Extent.Text,
        '$code = 0', $dispatch[0].Extent.Text, 'exit $code') -join "`n")

    function Executer([string] $Cas) {
        $sortie = Join-Path $bac ($Cas + '.txt')
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $pilote -Cas $Cas -Sortie $sortie
        $code = $LASTEXITCODE
        [pscustomobject]@{ Code = $code; Texte = [IO.File]::ReadAllText($sortie) }
    }
    function Verifier-Fin($Resultat, [int] $Code) {
        Verifier ($Resultat.Code -eq $Code) "Code attendu $Code, obtenu $($Resultat.Code)"
        Verifier ($Resultat.Texte.Contains('## Termine') -eq ($Code -eq 0)) 'Fin de succes incoherente'
        Verifier ($Resultat.Texte.Contains('ECHEC :') -eq ($Code -ne 0)) 'Erreur non annoncee'
    }
    Essai 'copie reussie mais collecteur absent : action en echec' {
        $r = Executer 'demarrage-absent'
        Verifier-Fin $r 1
        Verifier ($r.Texte.Contains('base restauree')) 'Copie reussie non annoncee'
        Verifier (-not $r.Texte.Contains('OK   collecteur relance')) 'Relance annoncee a tort'
        Verifier ($r.Texte.Contains('collecteur.log')) 'Diagnostic manquant'
    }
    Essai 'succes seulement apres copie et relance confirmees' {
        $r = Executer 'succes'
        Verifier-Fin $r 0
        Verifier ($r.Texte.Contains('OK   collecteur relance')) 'Relance non annoncee'
        $appels = @($r.Texte -split "`r?`n" | Where-Object { $_ -like 'APPEL *' })
        Verifier (($appels -join ',') -ceq 'APPEL arret,APPEL restauration,APPEL demarrage') 'Ordre ou nombre des appels incorrect'
    }
    Essai 'erreur de redemarrage apres copie reussie : action en echec' {
        $r = Executer 'demarrage-erreur'
        Verifier-Fin $r 1
        Verifier ($r.Texte.Contains('DEMARRAGE-FICTIF')) 'Erreur de relance perdue'
    }
    Essai 'echec de restauration : redemarrage tente, erreur conservee' {
        $r = Executer 'restauration-echec'
        Verifier-Fin $r 1
        Verifier ($r.Texte.Contains('code 7') -and $r.Texte.Contains('OK   collecteur relance')) 'Erreur de restauration ou relance perdue'
    }
    Essai 'double echec : copie et redemarrage signales' {
        $r = Executer 'double-echec'
        Verifier-Fin $r 1
        Verifier ($r.Texte.Contains('code 7') -and $r.Texte.Contains('redemarrage')) 'Un des deux echecs est masque'
    }
    Essai 'exception Python : redemarrage tente, exception conservee' {
        $r = Executer 'python-erreur'
        Verifier-Fin $r 1
        Verifier ($r.Texte.Contains('PYTHON-FICTIF') -and $r.Texte.Contains('APPEL demarrage')) 'Exception ou relance perdue'
    }
    Essai 'exceptions Python et redemarrage : les deux causes restent visibles' {
        $r = Executer 'python-erreur-demarrage-erreur'
        Verifier-Fin $r 1
        Verifier ($r.Texte.Contains('PYTHON-FICTIF') -and $r.Texte.Contains('DEMARRAGE-FICTIF')) 'Exception masquee par finally'
    }
    foreach ($cas in 'arret-refuse', 'arret-erreur') {
        Essai "$cas : pas de copie, redemarrage tente" {
            $r = Executer $cas
            Verifier-Fin $r 1
            Verifier (-not $r.Texte.Contains('APPEL restauration')) 'Copie apres arret en echec'
            Verifier ($r.Texte.Contains('APPEL demarrage')) 'Reactivation non tentee'
        }
    }
    Essai 'archive absente : aucune action sur le collecteur' {
        $r = Executer 'absente'
        Verifier-Fin $r 1
        Verifier (-not $r.Texte.Contains('APPEL ')) 'Action avant verification de l archive'
    }
    Write-Host "$reussis essais reussis, $echecs echec(s). Windows et Python simules, aucune restauration reelle."
} finally {
    $cible = [IO.Path]::GetFullPath($bac)
    if ([IO.Path]::GetDirectoryName($cible) -ne $racineTemp -or
        [IO.Path]::GetFileName($cible) -notlike 'chronos-restauration-action-*') {
        throw 'Nettoyage refuse hors du bac temporaire.'
    }
    Remove-Item -LiteralPath $cible -Recurse -Force
}
if ($echecs) { exit 1 }
