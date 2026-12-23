#Requires -Version 5.1
# Reference livree avec le code relu ; aucun fichier lu au chargement.

function Valider-ReferencePython {
    param([object] $Reference)
    if ($null -eq $Reference -or $Reference.Format -ne 1 -or
        $Reference.Architecture -cne 'amd64' -or $Reference.Version -cnotmatch '\A[0-9]+\.[0-9]+\.[0-9]+\z' -or
        $Reference.Sha256 -cnotmatch '\A[0-9a-fA-F]{64}\z' -or
        $Reference.Fichiers -isnot [array] -or $Reference.Fichiers.Count -lt 1 -or $Reference.Fichiers.Count -gt 100) {
        throw 'Reference Python inconnue ou incomplete.'
    }
    $sourceAttendue = "https://www.python.org/ftp/python/$($Reference.Version)/python-$($Reference.Version)-embed-amd64.zip"
    if ($Reference.Source -cne $sourceAttendue) { throw 'Provenance de la reference Python inconnue.' }
    $noms = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($fichier in $Reference.Fichiers) {
        if ($fichier.Nom -isnot [string] -or $fichier.Nom -cnotmatch '\A[A-Za-z0-9_][A-Za-z0-9_.-]*[A-Za-z0-9_]\z' -or
            $fichier.Nom -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|$)' -or
            -not $noms.Add($fichier.Nom) -or
            ($fichier.Taille -isnot [int] -and $fichier.Taille -isnot [long]) -or $fichier.Taille -lt 0 -or
            $fichier.Sha256 -cnotmatch '\A[0-9a-fA-F]{64}\z') {
            throw 'Entree de reference Python invalide.'
        }
    }
    if (-not $noms.Contains('python.exe')) { throw 'Executable absent de la reference Python.' }
    return $Reference
}

function Nouvelle-ReferencePython {
    # Outil de maintenance : le hash ATTENDU vient de la publication officielle,
    # jamais d'une valeur trouvee automatiquement a cote du ZIP a controler.
    param([string] $Archive, [string] $Sha256, [string] $Version)
    if ($Sha256 -cnotmatch '\A[0-9a-fA-F]{64}\z' -or $Version -cnotmatch '\A[0-9]+\.[0-9]+\.[0-9]+\z') {
        throw 'Version ou empreinte attendue invalide.'
    }
    Verifier-CheminPythonSansLien $Archive
    $flux = [IO.File]::OpenRead($Archive)
    $zip = $null
    try {
        if ((Get-EmpreinteFluxPython $flux) -ine $Sha256) { throw 'Archive differente de l empreinte officielle attendue.' }
        $flux.Position = 0
        Add-Type -AssemblyName System.IO.Compression
        $zip = [IO.Compression.ZipArchive]::new($flux, [IO.Compression.ZipArchiveMode]::Read, $true)
        if ($zip.Entries.Count -gt 100 -or ($zip.Entries | Measure-Object Length -Sum).Sum -gt 200MB) {
            throw 'Archive Python hors des limites de reference.'
        }
        $fichiers = @(foreach ($entree in $zip.Entries) {
            $lecture = $entree.Open()
            try { [pscustomobject]@{ Nom=$entree.FullName; Taille=$entree.Length; Sha256=(Get-EmpreinteFluxPython $lecture) } }
            finally { $lecture.Dispose() }
        })
        return Valider-ReferencePython ([pscustomobject][ordered]@{
            Format=1; Version=$Version; Architecture='amd64'
            Source="https://www.python.org/ftp/python/$Version/python-$Version-embed-amd64.zip"
            Sha256=$Sha256.ToLowerInvariant(); Fichiers=$fichiers
        })
    } finally { if ($zip) { $zip.Dispose() }; $flux.Dispose() }
}

function Lire-ReferencePython {
    param([string] $Chemin)
    return Valider-ReferencePython (Get-Content -LiteralPath $Chemin -Raw -Encoding UTF8 | ConvertFrom-Json)
}

function Verifier-CheminPythonSansLien {
    param([string] $Chemin)
    $courant = [IO.Path]::GetFullPath($Chemin)
    while ($courant) {
        if (Test-Path -LiteralPath $courant) {
            if ((Get-Item -LiteralPath $courant -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
                throw 'Lien ou jonction interdit pour Python.'
            }
        }
        $parent = Split-Path -Parent $courant
        if ($parent -eq $courant) { break }
        $courant = $parent
    }
}

function Get-EmpreinteFluxPython {
    param([IO.Stream] $Flux)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash($Flux)).Replace('-', '').ToLowerInvariant() }
    finally { $sha.Dispose() }
}

function Verifier-DossierPython {
    param([string] $Dossier, [object] $Reference)
    [void](Valider-ReferencePython $Reference)
    Verifier-CheminPythonSansLien $Dossier
    if (-not [IO.Directory]::Exists($Dossier)) { throw 'Dossier Python absent.' }
    $entrees = @(Get-ChildItem -LiteralPath $Dossier -Force)
    if ($entrees.Count -ne $Reference.Fichiers.Count) { throw 'Python incomplet ou fichiers supplementaires : verification requise.' }
    foreach ($entree in $entrees) {
        if ($entree.PSIsContainer -or ($entree.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            $entree.Name -cnotin $Reference.Fichiers.Nom) { throw 'Entree Python inattendue.' }
    }
    foreach ($fichier in $Reference.Fichiers) {
        $chemin = Join-Path $Dossier $fichier.Nom
        $flux = [IO.File]::OpenRead($chemin)
        try {
            if ($flux.Length -ne $fichier.Taille -or (Get-EmpreinteFluxPython $flux) -ine $fichier.Sha256) {
                throw "Fichier Python different de la reference : $($fichier.Nom). Rien ne sera execute."
            }
        } finally { $flux.Dispose() }
    }
}

function Verifier-SignaturePython {
    param([string] $Executable)
    if ([IO.Path]::GetFileName($Executable) -ine 'python.exe') { throw 'Le chemin Python doit viser python.exe.' }
    $signature = Get-AuthenticodeSignature -FilePath $Executable
    if ($signature.Status -ne 'Valid' -or -not $signature.SignerCertificate -or
        $signature.SignerCertificate.Subject -notmatch 'Python Software Foundation') {
        throw 'Signature Python invalide ou editeur inattendu. Rien ne sera execute.'
    }
}

function Installer-PythonVerifie {
    param([string] $Archive, [string] $Dossier, [object] $Reference)
    [void](Valider-ReferencePython $Reference)
    $Dossier = [IO.Path]::GetFullPath($Dossier)
    Verifier-CheminPythonSansLien $Archive
    Verifier-CheminPythonSansLien $Dossier
    if (Test-Path -LiteralPath $Dossier) { throw 'Dossier Python deja present mais incomplet : aucun remplacement automatique.' }
    $parent = [IO.Path]::GetDirectoryName($Dossier)
    if (-not [IO.Directory]::Exists($parent)) { throw 'Parent du dossier Python absent.' }
    $stage = Join-Path $parent ('python-verifie-' + [Guid]::NewGuid().ToString('N'))
    $flux = $null
    $zip = $null
    try {
        # Garder le meme flux ouvert sans partage d'ecriture/suppression : ne
        # pas extraire un autre fichier remplace apres la verification du hash.
        $flux = [IO.File]::OpenRead($Archive)
        if ((Get-EmpreinteFluxPython $flux) -ine $Reference.Sha256) { throw 'Archive Python inconnue ou alteree : aucune extraction.' }
        $flux.Position = 0
        Add-Type -AssemblyName System.IO.Compression
        $zip = [IO.Compression.ZipArchive]::new($flux, [IO.Compression.ZipArchiveMode]::Read, $true)
        if ($zip.Entries.Count -ne $Reference.Fichiers.Count) { throw 'Inventaire de l archive Python incompatible.' }
        $vus = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        foreach ($entree in $zip.Entries) {
            if ($entree.FullName -cnotin $Reference.Fichiers.Nom -or -not $vus.Add($entree.FullName)) {
                throw 'Entree de l archive Python inattendue.'
            }
        }
        [void][IO.Directory]::CreateDirectory($stage)
        # Adaptateur deja utilise par l'installeur ; aucun nouveau compte ou
        # droit invente ici. Les tests le remplacent, sans toucher aux ACL reelles.
        Verrouiller-DossierCode $stage
        foreach ($entree in $zip.Entries) {
            $sortie = [IO.File]::Open((Join-Path $stage $entree.FullName), [IO.FileMode]::CreateNew)
            $lecture = $null
            try { $lecture = $entree.Open(); $lecture.CopyTo($sortie) }
            finally { if ($lecture) { $lecture.Dispose() }; $sortie.Dispose() }
        }
        Verifier-DossierPython $stage $Reference
        Verifier-SignaturePython (Join-Path $stage 'python.exe')
        [IO.Directory]::Move($stage, $Dossier)
    } finally {
        if ($zip) { $zip.Dispose() }
        if ($flux) { $flux.Dispose() }
        # Chemin unique construit sous le parent choisi, verifie avant recursion.
        $limite = $parent.TrimEnd('\') + '\'
        if ([IO.Path]::GetFullPath($stage).StartsWith($limite, [StringComparison]::OrdinalIgnoreCase)) {
            Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}
