#Requires -Version 5.1
# Fonctions seules : aucun secret lu et aucune ecriture au chargement.

function Test-CleExport {
    param([string] $Cle, [string] $JetonPostes = '')
    return $Cle -cmatch '^[A-Za-z0-9_-]{24,128}$' -and $Cle -cne $JetonPostes
}

function Initialiser-CleExport {
    # La cle reste dans chronos.env, jamais dans la copie destinee aux postes.
    # Garder la premiere valeur, comme configuration.py, et retirer les doublons.
    param([string] $Configuration, [string] $CompteLecteur = 'chronos-rapport')
    $Configuration = Get-CheminCleExport $Configuration
    $lecteur = ''
    try {
        $compte = New-Object Security.Principal.NTAccount($env:COMPUTERNAME, $CompteLecteur)
        $lecteur = $compte.Translate([Security.Principal.SecurityIdentifier]).Value
    } catch [Security.Principal.IdentityNotMappedException] { }
    # Refuser une ancienne configuration lisible par des comptes etrangers,
    # plutot que d'y deposer une nouvelle cle privee. Le compte du rapport
    # garde seulement sa lecture, deja necessaire aux autres reglages.
    Verifier-DroitsCleExport (Split-Path -Parent $Configuration) $lecteur -ProprietaireAdministrateur
    Verifier-DroitsCleExport $Configuration $lecteur -ProprietaireAdministrateur
    $lignes = @(Get-Content -LiteralPath $Configuration -Encoding UTF8)
    $postes = ''; $cle = ''; $vue = $false; $postesVus = $false
    foreach ($ligne in $lignes) {
        if (-not $postesVus -and $ligne -match '^\s*OCC_TOKEN\s*=(.*)$') {
            $postes = $Matches[1].Trim().Trim('"', "'")
            $postesVus = $true
        }
        if (-not $vue -and $ligne -match '^\s*OCC_TOKEN_MAPPING\s*=(.*)$') {
            $cle = $Matches[1].Trim().Trim('"', "'"); $vue = $true
        }
    }
    $nouvelle = -not (Test-CleExport $cle $postes)
    if ($nouvelle) {
        $octets = New-Object byte[] 32
        $tirage = [Security.Cryptography.RandomNumberGenerator]::Create()
        try { $tirage.GetBytes($octets) } finally { $tirage.Dispose() }
        $cle = ($octets | ForEach-Object { $_.ToString('x2') }) -join ''
    }
    $inseree = $false
    $resultat = @(foreach ($ligne in $lignes) {
        if ($ligne -match '^\s*#?\s*OCC_TOKEN_MAPPING\s*=') {
            if (-not $inseree) { "OCC_TOKEN_MAPPING=$cle"; $inseree = $true }
        } else { $ligne }
    })
    if (-not $inseree) { $resultat += "OCC_TOKEN_MAPPING=$cle" }
    $temporaire = $Configuration + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
    $sections = [Security.AccessControl.AccessControlSections]'Access,Owner,Group'
    $droitsAvant = [IO.File]::GetAccessControl($Configuration, $sections).GetSecurityDescriptorSddlForm($sections)
    try {
        [IO.File]::WriteAllLines($temporaire, [string[]] $resultat, (New-Object Text.UTF8Encoding $false))
        $droitsTemp = New-Object Security.AccessControl.FileSecurity
        $droitsTemp.SetSecurityDescriptorSddlForm($droitsAvant, $sections)
        [IO.File]::SetAccessControl($temporaire, $droitsTemp)
        [IO.File]::Replace($temporaire, $Configuration, [NullString]::Value)
        # Replace peut donner au fichier le proprietaire par defaut du
        # processus eleve : retablir aussi ce champ, pas seulement sa DACL.
        $droitsFinaux = New-Object Security.AccessControl.FileSecurity
        $droitsFinaux.SetSecurityDescriptorSddlForm($droitsAvant, $sections)
        [IO.File]::SetAccessControl($Configuration, $droitsFinaux)
    } finally {
        if (Test-Path -LiteralPath $temporaire) { Remove-Item -LiteralPath $temporaire -Force }
    }
    return $nouvelle
}

function Get-CheminCleExport {
    param([string] $Chemin)
    $absolu = [IO.Path]::GetFullPath($Chemin)
    if ($absolu -notmatch '^[A-Za-z]:\\') { throw 'La cle d''export doit etre dans un fichier local.' }
    $courant = $absolu
    while ($courant) {
        $objet = Get-Item -LiteralPath $courant -Force -ErrorAction SilentlyContinue
        if ($objet) {
            if ($objet.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                throw 'Lien ou jonction interdit dans le chemin de la cle d''export.'
            }
        }
        $parent = Split-Path -Parent $courant
        if ($parent -eq $courant) { break }
        $courant = $parent
    }
    return $absolu
}

function Get-DroitsCleExport {
    param([switch] $Fichier)
    $admin = New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-544'
    $systeme = New-Object Security.Principal.SecurityIdentifier 'S-1-5-18'
    $droits = if ($Fichier) { New-Object Security.AccessControl.FileSecurity }
              else { New-Object Security.AccessControl.DirectorySecurity }
    $droits.SetOwner($admin)
    $droits.SetAccessRuleProtection($true, $false)
    foreach ($sid in $admin, $systeme) {
        $regle = if ($Fichier) {
            New-Object Security.AccessControl.FileSystemAccessRule($sid, 'FullControl', 'Allow')
        } else {
            New-Object Security.AccessControl.FileSystemAccessRule($sid, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow')
        }
        $droits.AddAccessRule($regle)
    }
    return $droits
}

function Verifier-DroitsCleExport {
    param([string] $Chemin, [string] $SidLecteur = '', [switch] $ProprietaireAdministrateur)
    $attendus = @('S-1-5-32-544', 'S-1-5-18')
    $droits = Get-Acl -LiteralPath $Chemin -ErrorAction Stop
    $proprietaire = $droits.GetOwner([Security.Principal.SecurityIdentifier]).Value
    $courantAdmin = $false
    if ($ProprietaireAdministrateur) {
        $identite = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal $identite
        $courantAdmin = $proprietaire -eq $identite.User.Value -and
            $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    }
    if ($proprietaire -notin $attendus -and -not $courantAdmin) {
        throw 'Proprietaire de la cle d''export ou de son dossier non autorise.'
    }
    $vus = @{}
    foreach ($regle in $droits.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
        $sid = $regle.IdentityReference.Value
        if ($SidLecteur -and $sid -eq $SidLecteur -and $regle.AccessControlType -eq 'Allow') {
            $lecture = [Security.AccessControl.FileSystemRights]::ReadAndExecute -bor
                       [Security.AccessControl.FileSystemRights]::Synchronize
            if (($regle.FileSystemRights -band $lecture) -eq $regle.FileSystemRights) { continue }
        }
        if ($sid -notin $attendus -or $regle.AccessControlType -ne 'Allow' -or
            ($regle.FileSystemRights -band [Security.AccessControl.FileSystemRights]::FullControl) -ne
                [Security.AccessControl.FileSystemRights]::FullControl) {
            throw 'La cle d''export et son dossier doivent etre reserves a SYSTEM et aux administrateurs.'
        }
        $vus[$sid] = $true
    }
    if ($vus.Count -ne 2) { throw 'Droits SYSTEM/Administrateurs incomplets pour la cle d''export.' }
}

function Lire-CleExport {
    param([string] $Chemin)
    $cheminPrive = Get-CheminCleExport $Chemin
    Verifier-DroitsCleExport (Split-Path -Parent $cheminPrive)
    Verifier-DroitsCleExport $cheminPrive
    $cle = [IO.File]::ReadAllText($cheminPrive).Trim()
    if (-not (Test-CleExport $cle)) { throw 'Cle d''export absente ou invalide (24 a 128 caracteres).' }
    return $cle
}

function Ecrire-CleExport {
    param([string] $Chemin, [string] $Cle)
    if (-not (Test-CleExport $Cle)) { throw 'Cle d''export invalide (24 a 128 caracteres).' }
    Ecrire-ContenuPriveExport $Chemin ([Text.Encoding]::UTF8.GetBytes($Cle))
}

function Ecrire-ContenuPriveExport {
    # Cle et scripts du controleur : memes droits, poses avant publication.
    param([string] $Chemin, [byte[]] $Octets)
    $cheminPrive = Get-CheminCleExport $Chemin
    $dossierPrive = Split-Path -Parent $cheminPrive
    # Une creation dotee de sa DACL avant toute ecriture de secret. Un dossier
    # deja present n'est jamais adopte : ses droits doivent etre exacts.
    [void][IO.Directory]::CreateDirectory($dossierPrive, (Get-DroitsCleExport))
    Verifier-DroitsCleExport $dossierPrive
    if (Test-Path -LiteralPath $cheminPrive) { Verifier-DroitsCleExport $cheminPrive }
    $temporaire = Join-Path $dossierPrive ('.cle-export-' + [guid]::NewGuid() + '.tmp')
    try {
        [IO.File]::WriteAllBytes($temporaire, $Octets)
        [IO.File]::SetAccessControl($temporaire, (Get-DroitsCleExport -Fichier))
        Move-Item -LiteralPath $temporaire -Destination $cheminPrive -Force -ErrorAction Stop
    } finally {
        if (Test-Path -LiteralPath $temporaire) { Remove-Item -LiteralPath $temporaire -Force }
    }
}
