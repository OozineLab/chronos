#Requires -Version 5.1
# Etat des taches lu par la console : conversion pure, parcours avec un
# planificateur simule, et le refus reel du service pour une tache absente.
# Aucune tache creee ni modifiee.
$ErrorActionPreference = 'Stop'
$source = Join-Path (Split-Path $PSScriptRoot) 'outils\chronos-fonctions.ps1'
$arbre = [Management.Automation.Language.Parser]::ParseFile($source, [ref]$null, [ref]$null)
foreach ($nom in 'Convertir-EtatTache', 'Get-EtatTaches') {
    $f = $arbre.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $nom }, $true)
    . ([scriptblock]::Create($f.Extent.Text))
}
$TacheCollecteur = 'T collecteur'; $TacheExport = 'T export'; $TacheRapport = 'T rapport'
$TacheDemande = 'T demande'; $TacheCalendrier = 'T calendrier'; $TacheSauvegarde = 'T sauvegarde'

$script:reussis = 0
function Verifier($Condition, $Message) {
    if (-not $Condition) { throw "ECHEC : $Message" }
    $script:reussis++
}

$x = Convertir-EtatTache 'a' 3 (Get-Date '2026-12-01 06:05') 0
Verifier ($x.Etat -ceq 'Ready' -and $x.Resultat -eq 0 -and $x.Derniere.Hour -eq 6) 'tache prete, reussie'
Verifier ((Convertir-EtatTache 'a' 1 (Get-Date) 0).Etat -ceq 'Disabled') 'tache suspendue'
Verifier ((Convertir-EtatTache 'a' 4 (Get-Date) 267009).Etat -ceq 'Running') 'tache en cours'
Verifier ($null -eq (Convertir-EtatTache 'a' 3 (Get-Date '1899-12-30') 267011).Derniere) 'jamais lancee : pas de date'
$x = Convertir-EtatTache 'a' 3 (Get-Date) -2147020576
Verifier ($x.Resultat -eq 2147946720) 'code negatif rendu en non signe'
Verifier (([uint32]$x.Resultat) -eq 2147946720) 'la console peut le convertir'

# Une vraie methode .NET : PowerShell emballe ses erreurs comme celles du
# service (une methode ecrite en script les emballe autrement).
Add-Type -TypeDefinition @"
public class FauxPlanificateur {
    public bool Refuse;
    public class Tache { public int State; public System.DateTime LastRunTime; public int LastTaskResult; }
    public Tache GetTask(string nom) {
        if (Refuse) { throw new System.UnauthorizedAccessException("refus"); }
        if (nom == "T calendrier") { throw new System.IO.FileNotFoundException("absente"); }
        return new Tache { State = 3, LastRunTime = new System.DateTime(2026, 12, 1), LastTaskResult = nom == "T demande" ? 2 : 0 };
    }
}
"@
$planificateur = New-Object FauxPlanificateur
$taches = @(Get-EtatTaches $planificateur)
Verifier ($taches.Count -eq 8) 'les huit taches sont rendues'
Verifier ((($taches | Where-Object Nom -eq 'T calendrier').Etat) -ceq 'absente') 'tache absente signalee'
Verifier ((($taches | Where-Object Nom -eq 'T demande').Resultat) -eq 2) 'code de la demande conserve'
Verifier ((($taches | Where-Object Nom -eq 'Chronos - veille').Etat) -ceq 'Ready') 'les autres suivent'

$planificateur.Refuse = $true
$refus = $false
try { Get-EtatTaches $planificateur | Out-Null } catch { $refus = $true }
Verifier $refus 'un refus ne passe pas pour une tache absente'

# Le vrai service : des noms qui n'existent pas doivent rendre "absente".
$TacheCollecteur = 'essai-absente-' + [guid]::NewGuid().ToString('N')
Verifier (@(Get-EtatTaches)[0].Etat -ceq 'absente') 'le vrai planificateur signale une tache absente'

Write-Host "$script:reussis essais reussis, 0 echec(s). Aucune tache modifiee."
