#Requires -Version 5.1
# Integration des adaptateurs sur fichiers temporaires, sans installation.
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path $PSScriptRoot) 'outils/reglages-fichiers.ps1')
$bac = Join-Path ([IO.Path]::GetTempPath()) ('chronos-reglages-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($bac)
$fichier = Join-Path $bac 'fictif.env'
$absent = Join-Path $bac 'absent.env'
$reussis = 0
$echecs = 0
function Verifier([bool] $Condition, [string] $Message) {
    if (-not $Condition) { throw $Message }
}
function Essayer([string] $Libelle, [scriptblock] $Action) {
    try { & $Action; $script:reussis++; Write-Host "OK $Libelle" }
    catch { $script:echecs++; Write-Host "ECHEC $Libelle : $($_.Exception.Message)" }
}
function Refuse([scriptblock] $Action) {
    $refus = $false
    try { & $Action | Out-Null } catch { $refus = $true }
    Verifier $refus 'Une erreur de fichier etait attendue'
}
try {
    Essayer 'lecture du fichier fourni et de ses valeurs completes' {
        [IO.File]::WriteAllText($fichier, "# commentaire`nA=valeur`nURL=a=b#c`n")
        $lu = Lire-FichierReglages $fichier
        Verifier ($lu.Count -eq 2 -and $lu.A -ceq 'valeur' -and $lu.URL -ceq 'a=b#c') 'Reglages differents'
    }
    Essayer 'fichier absent facultatif ou obligatoire selon l appelant' {
        Verifier ((Lire-FichierReglages $absent -PermettreAbsent).Count -eq 0) 'Reglages supposes dans un fichier absent'
        Refuse { Lire-FichierReglages $absent }
    }
    Essayer 'modification UTF8 sans BOM, commentaires et voisin conserves' {
        [IO.File]::WriteAllLines($fichier, [string[]] @('# commentaire', 'A=avant', 'B=voisin'))
        $accentuee = [string][char]0x00e9 + 'cole'
        Ecrire-FichierReglage $fichier 'A' $accentuee
        $lu = Lire-FichierReglages $fichier
        Verifier ($lu.A -ceq $accentuee -and $lu.B -ceq 'voisin') 'Valeur ou voisin perdu'
        $octets = [IO.File]::ReadAllBytes($fichier)
        Verifier (-not ($octets.Length -ge 3 -and $octets[0] -eq 239 -and $octets[1] -eq 187 -and $octets[2] -eq 191)) 'BOM ajoute'
        Verifier ([IO.File]::ReadAllText($fichier).StartsWith('# commentaire')) 'Commentaire perdu'
    }
    Essayer 'fichier vide complete avec une seule ligne' {
        [IO.File]::WriteAllText($fichier, '')
        Ecrire-FichierReglage $fichier 'A' 'valeur'
        $lignes = [IO.File]::ReadAllLines($fichier)
        Verifier ($lignes.Count -eq 1 -and $lignes[0] -ceq 'A=valeur') 'Fichier vide mal initialise'
    }
    Essayer 'echec de lecture sans creation ni modification du voisin' {
        $avant = [IO.File]::ReadAllText($fichier)
        Refuse { Ecrire-FichierReglage $absent 'A' 'valeur' }
        Verifier (-not (Test-Path -LiteralPath $absent)) 'Fichier absent cree apres une erreur'
        Verifier ([IO.File]::ReadAllText($fichier) -ceq $avant) 'Voisin modifie'
    }
} finally {
    $absolu = [IO.Path]::GetFullPath($bac)
    $racineTemp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd([char[]] '\/') + [IO.Path]::DirectorySeparatorChar
    if (-not $absolu.StartsWith($racineTemp, [StringComparison]::Ordinal) -or
        (Split-Path -Leaf $absolu) -notlike 'chronos-reglages-*') { throw 'Nettoyage hors bac refuse' }
    Remove-Item -LiteralPath $absolu -Recurse -Force
}
Write-Host "$reussis essais fichiers reussis, $echecs echec(s). Fichiers temporaires uniquement."
if ($echecs) { exit 1 }
exit 0
