#Requires -Version 5.1
<# Blocs reels de la console, extraits sans interface ni service Windows. #>
$ErrorActionPreference = 'Stop'
$erreurs = $null
$ast = [Management.Automation.Language.Parser]::ParseFile(
    (Join-Path (Split-Path $PSScriptRoot) 'outils\console-chronos.ps1'), [ref]$null, [ref]$erreurs)
if ($erreurs) { throw 'Console invalide' }
function Bloc([string] $Variable, [string] $Methode) {
    $n = @($ast.FindAll({ param($a)
        $a -is [Management.Automation.Language.InvokeMemberExpressionAst] -and
        $a.Expression.Extent.Text -eq $Variable -and $a.Member.Value -eq $Methode
    }, $true))
    if ($n.Count -ne 1) { throw 'Bloc console introuvable' }
    return $n[0].Arguments[0].ScriptBlock.GetScriptBlock()
}
function Verifier([bool] $Condition, [string] $Message) { if (-not $Condition) { throw $Message } }
function Journal { param($Texte) }
function Maj-Boutons { }
function Maj-Rapports { param($Attendu) $script:affiche = $Attendu }
function Erreur { param($E) $script:erreurRecue = $E.ToString() }
function Get-ScheduledTask { param($TaskName, $ErrorAction) return [pscustomobject]@{ State='Ready' } }
function Start-ScheduledTask { throw 'La console ne doit pas lancer une tache elle-meme' }
function Start-Process { throw 'Aucune application reelle ne doit etre ouverte' }
function Ouvrir-CopieRapport { param($Chemin) $script:copieOuverte = $Chemin }
function Test-Path { param($Path, $LiteralPath, $PathType)
    return $LiteralPath -eq 'C:\RAPPORTS-FICTIFS\rapport-fictif.pdf'
}
function Invoke-Python {
    param($Script, $Arguments, $DelaiSecondes)
    Verifier ($Script -ceq 'demande_rapport.py') 'Mauvais adaptateur Python'
    if ($Arguments[0] -eq '--demander') {
        Verifier ($Arguments[1] -ceq '2026-09-01' -and $Arguments[2] -ceq '2026-09-02') 'Dates perdues'
        $script:appels++
        return [pscustomobject]@{ Code=0; Sortie=('{"http":202,"id":"' + ('a'*32) + '","attendu":"rapport-fictif"}') }
    }
    Verifier ($Arguments[0] -ceq '--etat' -and $Arguments[1] -ceq ('a'*32)) 'Suivi sans identifiant'
    return [pscustomobject]@{ Code=0; Sortie=($script:suivi | ConvertTo-Json -Compress) }
}
$dateDu = [pscustomobject]@{ Value=[datetime]'2026-09-01' }
$dateAu = [pscustomobject]@{ Value=[datetime]'2026-09-02' }
$chkEnvoyer = [pscustomobject]@{ Checked=$false }
$lblDemande = [pscustomobject]@{ Text=''; ForeColor='' }
$DossierRapports = 'C:\RAPPORTS-FICTIFS'
$TacheDemande = 'TACHE-FICTIVE'
$vert='vert'; $rouge='rouge'; $orange='orange'; $texteClair='clair'
$minuterieDemande = New-Object psobject
$minuterieDemande | Add-Member ScriptMethod Start { $script:timerActif=$true }
$minuterieDemande | Add-Member ScriptMethod Stop { $script:timerActif=$false }
$depart = Bloc '$btnGenerer' 'Add_Click'
$tick = Bloc '$minuterieDemande' 'Add_Tick'
$appels=0; $erreurRecue=''; $timerActif=$false; $affiche=''
& $depart
Verifier ($appels -eq 1 -and $demandeId -ceq ('a'*32) -and $timerActif) 'Demande non correlee'
$suivi=@{ id=('b'*32); etat='termine'; code=0; fichiers=@('autre.pdf'); message='autre demande' }
& $tick
Verifier ($erreurRecue -like '*corr*' -and -not $timerActif -and $affiche -eq '') 'Resultat etranger accepte'
$erreurRecue=''; $timerActif=$true; $script:demandeEnCours=$true
$suivi=@{ id=('a'*32); etat='termine'; code=2; fichiers=@(); message='aucun jour de classe' }
& $tick
Verifier ($erreurRecue -eq '' -and $lblDemande.ForeColor -eq 'orange' -and $affiche -eq 'rapport-fictif') 'Resultat correle non presente'
$timerActif=$true; $script:demandeEnCours=$true; $affiche=''
$suivi=@{ id=('a'*32); etat='expire'; message='verification necessaire' }
& $tick
Verifier (-not $timerActif -and $affiche -eq '' -and $lblDemande.ForeColor -eq 'rouge') 'Expiration presentee comme resultat'
$suivi=@{ id=('a'*32); etat='termine'; code=0; fichiers=@('rapport-fictif.pdf'); message='rapport produit' }
& $tick
Verifier ($copieOuverte -ceq 'C:\RAPPORTS-FICTIFS\rapport-fictif.pdf') 'Le nouveau PDF ne passe pas par la consultation'
Write-Host 'Console : reservation Python partagee, correlation, resultat et expiration, ouverture, OK'

# Tester la vraie publication sur disque, sans interface, elevation ou session de test.
$erreursFonctions = $null
$fonctions = [Management.Automation.Language.Parser]::ParseFile(
    (Join-Path (Split-Path $PSScriptRoot) 'outils\chronos-fonctions.ps1'), [ref]$null, [ref]$erreursFonctions)
Verifier (-not $erreursFonctions) 'Fonctions de console invalides'
$copier = $fonctions.Find({ param($n)
    $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Copier-RapportPourConsultation'
}, $true)
. ([scriptblock]::Create($copier.Extent.Text))
$bac = Join-Path $env:TEMP ('chronos-consultation-' + [guid]::NewGuid().ToString('N'))
$lecture = Join-Path $bac 'lecture'
$proprietaire = [Security.Principal.WindowsIdentity]::GetCurrent().User
$pdf = Join-Path $bac 'occupation-rapport-fictif.pdf'
$csv = Join-Path $bac 'occupation-rapport-fictif.csv'
$prive = Join-Path $bac 'rapport.log'
$pdfLu = Join-Path $lecture ([IO.Path]::GetFileName($pdf))
$csvLu = Join-Path $lecture ([IO.Path]::GetFileName($csv))
try {
    [void][IO.Directory]::CreateDirectory($lecture)
    [IO.File]::WriteAllText($pdf, 'ancien PDF')
    [IO.File]::WriteAllText($csv, 'CSV fictif')
    [IO.File]::WriteAllText($prive, 'journal fictif')
    Verifier ((Copier-RapportPourConsultation $pdf $lecture $proprietaire) -ceq $pdfLu) 'Mauvais chemin PDF'
    Verifier ((Copier-RapportPourConsultation $csv $lecture $proprietaire) -ceq $csvLu) 'Mauvais chemin CSV'
    $droits = [IO.File]::GetAccessControl($csvLu)
    Verifier ($droits.GetOwner([Security.Principal.SecurityIdentifier]) -eq $proprietaire) 'Proprietaire incorrect'
    Verifier ($droits.AreAccessRulesProtected -and $droits.Access.Count -gt 0) 'Droits de consultation absents'
    $refus = $false
    try { Copier-RapportPourConsultation $prive $lecture $proprietaire | Out-Null } catch { $refus = $true }
    Verifier $refus 'Journal accepte en consultation'
    $lecteur = [IO.File]::OpenRead($pdfLu)
    try {
        Verifier ((Copier-RapportPourConsultation $pdf $lecture $proprietaire) -ceq $pdfLu) 'PDF identique deja ouvert non reutilise'
        [IO.File]::WriteAllText($pdf, 'nouveau PDF')
        $refus = $false
        try { Copier-RapportPourConsultation $pdf $lecture $proprietaire | Out-Null } catch { $refus = $true }
        Verifier ($refus -and [IO.File]::ReadAllText($pdfLu) -ceq 'ancien PDF') 'Ancien PDF perdu pendant un refus de remplacement'
    } finally { $lecteur.Dispose() }
    Copier-RapportPourConsultation $pdf $lecture $proprietaire | Out-Null
    Verifier ([IO.File]::ReadAllText($pdfLu) -ceq 'nouveau PDF') 'Mise a jour de la copie absente'
    Verifier (@(Get-ChildItem -LiteralPath $lecture -Force).Count -eq 2) 'Fichier de travail encore present'
} finally {
    foreach ($fichier in $pdfLu, $csvLu, $pdf, $csv, $prive) { [IO.File]::Delete($fichier) }
    [IO.Directory]::Delete($lecture)
    [IO.Directory]::Delete($bac)
}
Write-Host 'Consultation : copie PDF et CSV, remplacement protege, refus du journal, OK'
