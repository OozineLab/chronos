#Requires -Version 5.1
<#
    ACL reelles sur fichiers fictifs. SID Administrateurs substitue par celui
    de l'operateur dans la copie de test uniquement. AD et HTTP sont simules.
    Aucun script d'installation ni aucune tache planifiee n'est execute.
#>
$ErrorActionPreference = 'Stop'
$env:PSModulePath = Join-Path $PSHOME 'Modules'
$source = Split-Path $PSScriptRoot
$operateur = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$bac = Join-Path ([IO.Path]::GetTempPath()) ('chronos-cle-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($bac)
$reussis = 0
$echecs = 0
$cle = 'cle-export-fictive-0123456789abcdef'
$postes = 'jeton-postes-fictif-0123456789'

function Verifier([bool] $Condition, [string] $Message) {
    if (-not $Condition) { throw $Message }
}
function Refuse([scriptblock] $Action) {
    $refus = $false
    try { & $Action | Out-Null } catch { $refus = $true }
    Verifier $refus 'Un refus etait attendu'
}
function Essayer([string] $Libelle, [scriptblock] $Action) {
    try { & $Action; $script:reussis++; Write-Host "OK $Libelle" }
    catch { $script:echecs++; Write-Host "ECHEC $Libelle : $($_.Exception.Message)" }
}

try {
    $ad = Join-Path $bac 'ad'
    [void][IO.Directory]::CreateDirectory($ad)
    $bibliotheque = (Get-Content (Join-Path $source 'ad\cle-export.ps1') -Raw).Replace('S-1-5-32-544', $operateur)
    [IO.File]::WriteAllText((Join-Path $ad 'cle-export.ps1'), $bibliotheque)
    . (Join-Path $ad 'cle-export.ps1')
    [IO.Directory]::SetAccessControl($bac, (Get-DroitsCleExport))
    # Un processus eleve cree sinon les fixtures avec Administrateurs comme
    # proprietaire (runner GitHub), alors que ce SID est substitue dans l'essai.
    [IO.Directory]::SetAccessControl($ad, (Get-DroitsCleExport))
    [IO.File]::SetAccessControl((Join-Path $ad 'cle-export.ps1'), (Get-DroitsCleExport -Fichier))
    $config = Join-Path $bac 'chronos.env'

    Essayer 'creation aleatoire, configuration conservee et sans doublon' {
        [IO.File]::WriteAllText($config, "OCC_TOKEN=$postes`nAUTRE=conserver`n#OCC_TOKEN_MAPPING=`n")
        [IO.File]::SetAccessControl($config, (Get-DroitsCleExport -Fichier))
        $sectionsTest = [Security.AccessControl.AccessControlSections]'Access,Owner,Group'
        $avantSddl = [IO.File]::GetAccessControl($config, $sectionsTest).GetSecurityDescriptorSddlForm($sectionsTest)
        Verifier (Initialiser-CleExport $config) 'Une nouvelle cle devait etre creee'
        $apresSddl = [IO.File]::GetAccessControl($config, $sectionsTest).GetSecurityDescriptorSddlForm($sectionsTest)
        Verifier ($apresSddl -ceq $avantSddl) 'Proprietaire, groupe ou DACL modifies au remplacement'
        $texte = [IO.File]::ReadAllText($config)
        $script:generee = [regex]::Match($texte, '(?m)^OCC_TOKEN_MAPPING=(.+)$').Groups[1].Value.Trim()
        Verifier ($generee -cmatch '^[0-9a-f]{64}$') '64 caracteres hexadecimaux attendus'
        Verifier ($texte.Contains('AUTRE=conserver')) 'Autre reglage perdu'
        Verifier ($generee -cne $postes) 'Cle identique au jeton des postes'
    }
    Essayer 'reinstallation conserve la cle' {
        Verifier (-not (Initialiser-CleExport $config)) 'Une cle valide a ete remplacee'
        Verifier ([IO.File]::ReadAllText($config).Contains($generee)) 'Cle perdue'
    }
    Essayer 'premiere cle et guillemets comme Python, doublons retires' {
        [IO.File]::WriteAllText($config, "OCC_TOKEN=$postes`nOCC_TOKEN_MAPPING='$cle'`nOCC_TOKEN_MAPPING=$postes`n")
        Verifier (-not (Initialiser-CleExport $config)) 'La premiere cle devait etre gardee'
        $texte = [IO.File]::ReadAllText($config)
        Verifier ($texte.Contains("OCC_TOKEN_MAPPING=$cle")) 'Premiere cle perdue'
        Verifier (([regex]::Matches($texte, 'OCC_TOKEN_MAPPING=')).Count -eq 1) 'Doublon conserve'
    }
    Essayer 'cle absente, courte ou identique remplacee' {
        foreach ($mauvaise in '', 'court', $postes) {
            [IO.File]::WriteAllText($config, "OCC_TOKEN=$postes`nOCC_TOKEN_MAPPING=$mauvaise`n")
            Verifier (Initialiser-CleExport $config) 'Cle invalide conservee'
        }
    }
    $privee = Join-Path $bac 'prive\cle.txt'
    Essayer 'fichier prive cree et relu avec ACL exactes' {
        Ecrire-CleExport $privee $cle
        Verifier ((Lire-CleExport $privee) -ceq $cle) 'Cle differente apres lecture'
        # Controle independant du validateur de production et du constructeur.
        $droitsLus = [IO.File]::GetAccessControl($privee)
        Verifier ($droitsLus.GetOwner([Security.Principal.SecurityIdentifier]).Value -eq $operateur) 'Proprietaire inattendu'
        $reglesLues = @($droitsLus.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]))
        Verifier ($reglesLues.Count -eq 2) 'Deux regles privees attendues'
        foreach ($regleLue in $reglesLues) {
            Verifier ($regleLue.IdentityReference.Value -in @($operateur, 'S-1-5-18')) 'Compte etranger dans la DACL'
            Verifier (-not $regleLue.IsInherited) 'Droit prive attendu explicite'
            Verifier ($regleLue.FileSystemRights -eq [Security.AccessControl.FileSystemRights]::FullControl) 'Controle total attendu'
        }
    }
    Essayer 'rotation du fichier prive' {
        Ecrire-CleExport $privee $generee
        Verifier ((Lire-CleExport $privee) -ceq $generee) 'Rotation non appliquee'
        Ecrire-CleExport $privee $cle
    }
    Essayer 'cle invalide refusee sans ecraser la precedente' {
        Refuse { Ecrire-CleExport $privee 'court' }
        Verifier ((Lire-CleExport $privee) -ceq $cle) 'Ancienne cle modifiee'
    }
    Essayer 'dossier public non adopte' {
        $public = Join-Path $bac 'public'
        [void][IO.Directory]::CreateDirectory($public)
        $aclPublic = [IO.Directory]::GetAccessControl($public, [Security.AccessControl.AccessControlSections]::Access)
        $aclPublic.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule(
            (New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-545'), 'Read', 'Allow')))
        [IO.Directory]::SetAccessControl($public, $aclPublic)
        Refuse { Ecrire-CleExport (Join-Path $public 'cle.txt') $cle }
        Verifier (-not (Test-Path (Join-Path $public 'cle.txt'))) 'Secret ecrit dans dossier public'
        $configPublique = Join-Path $public 'chronos.env'
        [IO.File]::WriteAllText($configPublique, "OCC_TOKEN=$postes`n")
        Refuse { Initialiser-CleExport $configPublique }
        Verifier (-not ([IO.File]::ReadAllText($configPublique).Contains('OCC_TOKEN_MAPPING='))) 'Cle creee dans une configuration publique'
    }
    Essayer 'droit explicite etranger refuse' {
        $acl = [IO.File]::GetAccessControl($privee, [Security.AccessControl.AccessControlSections]::Access)
        $etranger = New-Object Security.Principal.SecurityIdentifier 'S-1-5-21-111111111-222222222-333333333-1234'
        $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($etranger, 'Read', 'Allow')))
        [IO.File]::SetAccessControl($privee, $acl)
        Refuse { Lire-CleExport $privee }
        Refuse { Ecrire-CleExport $privee $generee }
        [IO.File]::SetAccessControl($privee, (Get-DroitsCleExport -Fichier))
    }
    Essayer 'jonction refusee sans toucher sa cible' {
        $lien = Join-Path $bac 'lien'
        New-Item -ItemType Junction -Path $lien -Target (Split-Path $privee) | Out-Null
        try {
            Refuse { Lire-CleExport (Join-Path $lien 'cle.txt') }
            Refuse { Ecrire-CleExport (Join-Path $lien 'cle.txt') $generee }
            Verifier ((Lire-CleExport $privee) -ceq $cle) 'Cible modifiee'
        } finally { [IO.Directory]::Delete($lien) }
    }
    Essayer 'compte lecteur autorise en lecture, jamais en ecriture' {
        $acl = [IO.File]::GetAccessControl($config, [Security.AccessControl.AccessControlSections]::Access)
        $sidLecteur = 'S-1-5-21-111111111-222222222-333333333-1235'
        $identiteLecteur = New-Object Security.Principal.SecurityIdentifier $sidLecteur
        $regleLecture = New-Object Security.AccessControl.FileSystemAccessRule($identiteLecteur, 'ReadAndExecute', 'Allow')
        $acl.AddAccessRule($regleLecture)
        [IO.File]::SetAccessControl($config, $acl)
        Verifier-DroitsCleExport $config $sidLecteur
        $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($identiteLecteur, 'Write', 'Allow')))
        [IO.File]::SetAccessControl($config, $acl)
        Refuse { Verifier-DroitsCleExport $config $sidLecteur }
        [IO.File]::SetAccessControl($config, (Get-DroitsCleExport -Fichier))
    }
    Essayer 'outil de saisie masquee sans secret affiche' {
        $outilsFictifs = Join-Path $bac 'outils'
        [void][IO.Directory]::CreateDirectory($outilsFictifs)
        $outilFictif = Join-Path $outilsFictifs 'preparer-cle-export.ps1'
        Copy-Item (Join-Path $source 'outils\preparer-cle-export.ps1') $outilFictif
        $sortiePrivee = Join-Path $bac 'prive-cli\cle.txt'
        $masquee = ConvertTo-SecureString $cle -AsPlainText -Force
        $sortie = (& $outilFictif -Sortie $sortiePrivee -Cle $masquee *>&1 | Out-String)
        Verifier (-not $sortie.Contains($cle)) 'Cle affichee par l''outil'
        Verifier ((Lire-CleExport $sortiePrivee) -ceq $cle) 'Cle saisie perdue'
    }

    # Vrais scripts copies, seul #Requires RSAT est retire : l'annuaire est fictif.
    foreach ($nom in 'export-salles.ps1', 'export-salles-local.ps1', 'occupation-export.ps1') {
        $texte = Get-Content (Join-Path $source ('ad\' + $nom)) -Raw
        $texte = $texte -replace '(?m)^#Requires -Modules ActiveDirectory\r?\n', ''
        [IO.File]::WriteAllText((Join-Path $ad $nom), $texte)
        [IO.File]::SetAccessControl((Join-Path $ad $nom), (Get-DroitsCleExport -Fichier))
    }
    Essayer 'installation privee des trois scripts, rotation sans les remplacer' {
        $outilFictif = Join-Path $bac 'outils\preparer-cle-export.ps1'
        $sortiePrivee = Join-Path $bac 'prive-cli\cle.txt'
        $masquee = ConvertTo-SecureString $cle -AsPlainText -Force
        & $outilFictif -Sortie $sortiePrivee -Cle $masquee -InstallerScripts | Out-Null
        foreach ($nomFichier in 'export-salles.ps1', 'occupation-export.ps1', 'cle-export.ps1') {
            Verifier-DroitsCleExport (Join-Path (Split-Path $sortiePrivee) $nomFichier)
        }
        $wrapperPrive = Join-Path (Split-Path $sortiePrivee) 'occupation-export.ps1'
        [IO.File]::AppendAllText($wrapperPrive, "`n# filtre a conserver`n")
        & $outilFictif -Sortie $sortiePrivee -Cle $masquee | Out-Null
        Verifier ([IO.File]::ReadAllText($wrapperPrive).Contains('# filtre a conserver')) 'Filtre ecrase a la rotation'
    }
    $programData = Join-Path $bac 'programdata'
    $donnees = Join-Path $programData 'Chronos'
    [void][IO.Directory]::CreateDirectory($donnees)
    Ecrire-CleExport (Join-Path $programData 'Chronos-export\cle.txt') $cle
    [IO.File]::WriteAllText((Join-Path $donnees 'chronos.env'), "OCC_TOKEN=$postes`nOCC_TOKEN_MAPPING=$cle`n")
    [IO.File]::WriteAllText((Join-Path $donnees 'salles.json'), '{"BaseDN":"DC=exemple,DC=lan","Exclusions":[],"Regrouper":false,"Intactes":[]}')
    $capture = Join-Path $bac 'requete.json'
    $lanceur = Join-Path $bac 'export-fictif.ps1'
    $prefixe = @'
param([string] $Script, [string] $ProgramDataFictif, [string] $Capture, [string] $ClePrivee)
$ErrorActionPreference = 'Stop'
$env:ProgramData = $ProgramDataFictif
function Import-Module { param($Name) }
function Get-ADComputer {
    [IO.File]::WriteAllText(($Capture + '.ad'), 'annuaire consulte')
    [pscustomobject]@{Name='PC-ESSAI'; DistinguishedName='CN=PC-ESSAI,OU=Salle Essai,DC=exemple,DC=lan'}
}
function Invoke-RestMethod {
    param($Uri, $Method, $Body, $ContentType, $Headers, $TimeoutSec, [switch] $UseBasicParsing)
    [IO.File]::WriteAllText($Capture, (@{cle=$Headers['X-Token']; uri="$Uri"; corps=[Text.Encoding]::UTF8.GetString($Body)} | ConvertTo-Json))
    [pscustomobject]@{postes=1}
}
if ((Split-Path -Leaf $Script) -eq 'export-salles.ps1') { & $Script -FichierCle $ClePrivee }
else { & $Script }
if ($LASTEXITCODE) { exit $LASTEXITCODE }
'@
    [IO.File]::WriteAllText($lanceur, $prefixe)
    foreach ($nom in 'export-salles.ps1', 'export-salles-local.ps1', 'occupation-export.ps1') {
        Essayer "exporteur $nom envoie la cle privee et le mapping" {
            if (Test-Path $capture) { Remove-Item -LiteralPath $capture }
            & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $lanceur -Script (Join-Path $ad $nom) -ProgramDataFictif $programData -Capture $capture -ClePrivee $privee
            Verifier ($LASTEXITCODE -eq 0) 'Echec du script exporteur'
            $requete = Get-Content -LiteralPath $capture -Raw | ConvertFrom-Json
            Verifier ($requete.cle -ceq $cle) 'Jeton des postes envoye au lieu de la cle privee'
            Verifier ($requete.uri -match '/mapping$') 'Mauvaise route'
            Verifier (($requete.corps | ConvertFrom-Json).'PC-ESSAI' -match 'Essai') 'Mapping fictif perdu'
        }
    }
    foreach ($nom in 'export-salles.ps1', 'export-salles-local.ps1') {
        Essayer "exporteur $nom refuse sans cle avant AD et HTTP" {
            foreach ($f in $capture, ($capture + '.ad')) {
                if (Test-Path $f) { Remove-Item -LiteralPath $f }
            }
            [IO.File]::WriteAllText((Join-Path $donnees 'chronos.env'), "OCC_TOKEN=$postes`nOCC_TOKEN_MAPPING=$postes`n")
            $fichierErreurs = Join-Path $bac 'erreurs-export.txt'
            try {
                $ErrorActionPreference = 'Continue'
                & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $lanceur -Script (Join-Path $ad $nom) -ProgramDataFictif $programData -Capture $capture -ClePrivee (Join-Path $bac 'absente.txt') 2>$fichierErreurs
                $codeErreur = $LASTEXITCODE
            } finally { $ErrorActionPreference = 'Stop' }
            $erreurs = Get-Content -LiteralPath $fichierErreurs -Raw
            Verifier ($codeErreur -ne 0) 'Export sans cle accepte'
            Verifier (-not (Test-Path $capture)) 'Requete envoyee sans cle'
            Verifier (-not (Test-Path ($capture + '.ad'))) 'Annuaire consulte avant controle de la cle'
            Verifier (-not (($erreurs | Out-String).Contains($cle))) 'Cle divulguee dans une erreur'
        }
    }
} finally {
    # Bac GUID cree par ce test ; aucun chemin de l'installation n'est utilise.
    $absolu = [IO.Path]::GetFullPath($bac)
    $racineTemp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\'
    if (-not $absolu.StartsWith($racineTemp, [StringComparison]::OrdinalIgnoreCase) -or
        (Split-Path -Leaf $absolu) -notlike 'chronos-cle-*') { throw 'Nettoyage hors du bac refuse' }
    Remove-Item -LiteralPath $absolu -Recurse -Force
}
Write-Host "$reussis essais reussis, $echecs echec(s). SID administrateur substitue, AD et HTTP simules."
if ($echecs) { exit 1 }
