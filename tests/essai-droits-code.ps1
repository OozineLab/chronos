<#
    ACL reelles sur dossiers fictifs, sans installation ni elevation requise.
    powershell -NoProfile -ExecutionPolicy Bypass -File tests\essai-droits-code.ps1

    Seule la fonction Verrouiller-DossierCode est chargee par analyse syntaxique.
    Le SID Administrateurs est remplace, POUR CE TEST, par celui de l'operateur :
    aucun droit hors du bac n'est modifie, et son nettoyage reste possible.
    Une recette administrateur sur VM reste necessaire pour les vrais comptes.
#>
param([string] $RacineSources)
$ErrorActionPreference = 'Stop'
$env:PSModulePath = Join-Path $PSHOME 'Modules'
if (-not $RacineSources) { $RacineSources = Split-Path $PSScriptRoot }
$SidAdministrateurs = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$SidSysteme = 'S-1-5-18'
# SID fictif sans compte cree : aucune permission n'est accordee a un autre utilisateur.
$sidEtranger = 'S-1-5-21-111111111-222222222-333333333-1234'
$bac = Join-Path ([IO.Path]::GetTempPath()) ('chronos-acl-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($bac)
$reussis = 0
$echecs = 0

function Verifier([bool] $Condition, [string] $Message) {
    if (-not $Condition) { throw $Message }
}

function Regles([string] $Chemin) {
    return (Get-Acl -LiteralPath $Chemin).GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])
}

function Ajouter-Etranger([string] $Chemin) {
    $acl = [IO.Directory]::GetAccessControl($Chemin, [Security.AccessControl.AccessControlSections]::Access)
    $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule(
        (New-Object Security.Principal.SecurityIdentifier $sidEtranger),
        'FullControl', 'ContainerInherit, ObjectInherit', 'None', 'Allow')))
    [IO.Directory]::SetAccessControl($Chemin, $acl)
}

function Verifier-Droits([string] $Chemin, [bool] $Racine) {
    $acl = Get-Acl -LiteralPath $Chemin
    $regles = @(Regles $Chemin)
    Verifier ($regles.Count -eq 3) "Trois regles attendues sur $Chemin, recu : $($regles.Count)"
    foreach ($sid in $SidSysteme, $SidAdministrateurs, 'S-1-5-32-545') {
        $regle = @($regles | Where-Object { $_.IdentityReference.Value -eq $sid })
        Verifier ($regle.Count -eq 1) "Regle absente ou dupliquee : $sid"
        Verifier ($regle[0].AccessControlType -eq 'Allow') "Type de regle inattendu : $sid"
        $attendu = if ($sid -eq 'S-1-5-32-545') {
            [Security.AccessControl.FileSystemRights]::ReadAndExecute -bor
                [Security.AccessControl.FileSystemRights]::Synchronize
        } else { [Security.AccessControl.FileSystemRights]::FullControl }
        Verifier ([int]$regle[0].FileSystemRights -eq $attendu) "Droits inattendus : $sid sur $Chemin"
        Verifier ($regle[0].IsInherited -eq (-not $Racine)) "Heritage inattendu : $Chemin"
    }
    if ($Racine) { Verifier $acl.AreAccessRulesProtected 'Heritage du parent non coupe' }
    else { Verifier (-not $acl.AreAccessRulesProtected) 'Descendant reste protege' }
    $proprietaire = $acl.GetOwner([Security.Principal.SecurityIdentifier]).Value
    Verifier ($proprietaire -eq $SidAdministrateurs) "Proprietaire inattendu : $Chemin"
}

function Essai([string] $Nom, [scriptblock] $Action) {
    try {
        & $Action
        Write-Host "OK : $Nom"
        $script:reussis++
    } catch {
        Write-Host "ECHEC : $Nom : $($_.Exception.Message)"
        Write-Host $_.ScriptStackTrace
        $script:echecs++
    }
}

try {
    $definitions = @()
    foreach ($fichier in 'installer-collecteur.ps1', 'chronos-fonctions.ps1') {
        $cheminSource = Join-Path $RacineSources ('outils\' + $fichier)
        $erreurs = $null
        $arbre = [Management.Automation.Language.Parser]::ParseFile($cheminSource, [ref]$null, [ref]$erreurs)
        if ($erreurs) { throw 'Erreur syntaxique dans les sources.' }
        $fonction = $arbre.Find({ param($n)
            $n -is [Management.Automation.Language.FunctionDefinitionAst] -and
            $n.Name -eq 'Verrouiller-DossierCode'
        }, $true)
        if (-not $fonction) { throw "Fonction absente : $fichier" }
        $definitions += $fonction.Extent.Text
        . ([scriptblock]::Create($fonction.Extent.Text))
        $cas = Join-Path $bac $fichier
        [void][IO.Directory]::CreateDirectory($cas)
        Essai "$fichier : droits explicites et descendants" {
            $cible = Join-Path $cas 'existant'
            [void][IO.Directory]::CreateDirectory($cible)
            Ajouter-Etranger $cible
            $enfant = Join-Path $cible 'protege'
            [void][IO.Directory]::CreateDirectory($enfant)
            $acl = [IO.Directory]::GetAccessControl($enfant, [Security.AccessControl.AccessControlSections]::Access)
            $acl.SetAccessRuleProtection($true, $true)
            [IO.Directory]::SetAccessControl($enfant, $acl)
            Ajouter-Etranger $enfant
            $fichierTest = Join-Path $enfant 'fictif.txt'
            [IO.File]::WriteAllText($fichierTest, 'conserver')
            Verrouiller-DossierCode $cible
            Verifier-Droits $cible $true
            Verifier-Droits $enfant $false
            Verifier-Droits $fichierTest $false
            Verifier ([IO.File]::ReadAllText($fichierTest) -eq 'conserver') 'Contenu du fichier modifie'
            $sddl = (Get-Acl -LiteralPath $cible).Sddl
            Verrouiller-DossierCode $cible
            Verifier ((Get-Acl -LiteralPath $cible).Sddl -eq $sddl) 'Deuxieme passage non idempotent'
        }
        Essai "$fichier : dossier neuf et heritage etranger" {
            $parent = Join-Path $cas 'parent'
            [void][IO.Directory]::CreateDirectory($parent)
            Ajouter-Etranger $parent
            $cible = Join-Path $parent 'neuf'
            Verrouiller-DossierCode $cible
            Verifier-Droits $cible $true
            Verifier (@(Regles $parent | Where-Object { $_.IdentityReference.Value -eq $sidEtranger }).Count -eq 1) 'Parent modifie'
        }
        Essai "$fichier : jonction en racine refusee" {
            $externe = Join-Path $cas 'externe'
            [void][IO.Directory]::CreateDirectory($externe)
            $avant = (Get-Acl -LiteralPath $externe).Sddl
            $lien = Join-Path $cas 'lien-racine'
            [void](New-Item -ItemType Junction -Path $lien -Target $externe)
            try {
                $refus = $false
                try { Verrouiller-DossierCode $lien } catch { $refus = $true }
                Verifier $refus 'Jonction acceptee'
                Verifier ((Get-Acl -LiteralPath $externe).Sddl -eq $avant) 'Cible de la jonction modifiee'
            } finally { [IO.Directory]::Delete($lien) }
        }
        Essai "$fichier : jonction enfant non suivie" {
            $cible = Join-Path $cas 'avec-lien'
            $externe = Join-Path $cas 'externe-enfant'
            [void][IO.Directory]::CreateDirectory($cible)
            [void][IO.Directory]::CreateDirectory($externe)
            $avant = (Get-Acl -LiteralPath $externe).Sddl
            $lien = Join-Path $cible 'lien'
            [void](New-Item -ItemType Junction -Path $lien -Target $externe)
            try {
                $refus = $false
                try { Verrouiller-DossierCode $cible } catch { $refus = $true }
                Verifier $refus 'Jonction enfant acceptee'
                Verifier ((Get-Acl -LiteralPath $externe).Sddl -eq $avant) 'Cible enfant modifiee'
            } finally { [IO.Directory]::Delete($lien) }
        }
    }
    Essai 'Meme protection dans les deux parcours' {
        Verifier ($definitions[0] -ceq $definitions[1]) 'Les deux fonctions divergent'
    }
} finally {
    # Cible creee par cet essai uniquement ; les jonctions ont ete retirees seules.
    $cibleNettoyage = [IO.Path]::GetFullPath($bac)
    $parentTemp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\'
    if (-not $cibleNettoyage.StartsWith($parentTemp, [StringComparison]::OrdinalIgnoreCase) -or
        (Split-Path -Leaf $cibleNettoyage) -notmatch '^chronos-acl-[a-f0-9]{32}$') {
        throw 'Nettoyage refuse : bac inattendu.'
    }
    Remove-Item -LiteralPath $cibleNettoyage -Recurse -Force
}
Write-Host "$reussis essais reussis, $echecs echec(s). SID administrateur substitue pour ce test uniquement."
if ($echecs) { exit 1 }
