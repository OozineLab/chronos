"""Suivi reel extrait par AST ; processus, minuterie et interface simules."""
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

RACINE = Path(__file__).resolve().parents[1]
POWERSHELL = shutil.which("powershell.exe") or shutil.which("pwsh")
WRAPPER = r"""param($Source, $Bac, $Scenario)
$ErrorActionPreference = 'Stop'
$erreurs = $null
$arbre = [Management.Automation.Language.Parser]::ParseFile($Source, [ref]$null, [ref]$erreurs)
if ($erreurs) { throw 'Source invalide.' }
foreach ($nom in 'Lancer-Travail', 'Suivre-Travail', 'Terminer-Travail') {
    $fonction = $arbre.Find({param($n)
        $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $nom
    }, $true)
    if ($fonction) { . ([scriptblock]::Create($fonction.Extent.Text)) }
}
$appel = $arbre.Find({param($n)
    $n -is [Management.Automation.Language.InvokeMemberExpressionAst] -and
    $n.Member.Value -eq 'Add_Tick' -and $n.Expression.Extent.Text -eq '$script:minuterie'
}, $true)
if (-not $appel) { throw 'Minuterie absente.' }
$tick = $appel.Arguments[0].ScriptBlock.GetScriptBlock()
$script:Arrets = 0; $script:Maj = 0; $script:Disposes = 0; $script:Creations = 0; $script:Nettoyages = 0
$script:Callbacks = New-Object 'System.Collections.Generic.List[int]'
$script:Erreurs = New-Object 'System.Collections.Generic.List[string]'
$script:Etat = 'vivant'; $script:PanneLecture = $false
$script:minuterie = [pscustomobject]@{}
$script:minuterie | Add-Member ScriptMethod Stop { $script:Arrets++ }
$processus = [pscustomobject]@{}
$processus | Add-Member ScriptProperty HasExited {
    if ($script:Etat -eq 'inconnu') { throw 'Etat inaccessible fictif.' }
    return $script:Etat -in 'fini', 'code-inconnu'
}
$processus | Add-Member ScriptProperty ExitCode {
    if ($script:Etat -eq 'code-inconnu') { throw 'Code inaccessible fictif.' }
    if ($Scenario -eq 'succes') { return 0 }
    return 7
}
$processus | Add-Member ScriptMethod Dispose { $script:Disposes++ }
$dossier = Join-Path $Bac ('Chronos-travail-' + [Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($dossier)
$script:travail = @{ Process=$processus; Sortie=(Join-Path $dossier 'journal-fictif.txt'); Dossier=$dossier;
    Statut=[pscustomobject]@{Text='En cours'}; Reste=''; Fin={param($code)
        $script:Callbacks.Add($code)
        if ($Scenario -eq 'callback') { throw 'Fin fictive impossible.' }
    } }
$script:enCours = $true
function Lire-Sortie { if ($script:PanneLecture) { throw 'Lecture fictive impossible.' } }
function Maj-Duree { param($T) $T.Statut.Text = 'Suivi normal' }
function Journal { param($Texte) }
function Erreur { param($E) $script:Erreurs.Add([string]$E) }
function Maj-Boutons { $script:Maj++ }
function New-DossierProtege { $script:Creations++; throw 'Lancement reel interdit.' }
function Remove-Item { param($LiteralPath, [switch]$Recurse, [switch]$Force, $ErrorAction)
    $script:Nettoyages++
    if ($Scenario -eq 'nettoyage') { throw 'Nettoyage fictif impossible.' }
    if (-not [IO.Path]::GetFullPath($LiteralPath).StartsWith([IO.Path]::GetFullPath($Bac) + '\')) {
        throw 'Suppression hors du bac interdite.'
    }
}
switch ($Scenario) {
    'vivant-panne' { $script:PanneLecture=$true; 1..3 | ForEach-Object { & $tick } }
    'inconnu' { $script:Etat='inconnu'; 1..3 | ForEach-Object { & $tick } }
    'reprise' { $script:PanneLecture=$true; & $tick; $script:PanneLecture=$false; & $tick
        $script:Etat='fini'; & $tick; & $tick }
    'fini-panne' { $script:Etat='fini'; $script:PanneLecture=$true; & $tick; & $tick }
    'succes' { $script:Etat='fini'; & $tick; & $tick }
    'nettoyage' { $script:Etat='fini'; & $tick; & $tick }
    'fini' { $script:Etat='fini'; & $tick; & $tick }
    'code-inconnu' { $script:Etat='code-inconnu'; & $tick }
    'callback' { $script:Etat='fini'; & $tick; & $tick }
    'relancement' { try { Lancer-Travail 'Fictive' @{} $null $null {} } catch { } }
    default { throw 'Scenario inconnu.' }
}
[ordered]@{Occupe=$script:enCours; Travail=($null -ne $script:travail); Arrets=$script:Arrets
    Callbacks=@($script:Callbacks); Erreurs=$script:Erreurs.Count; Maj=$script:Maj; Creations=$script:Creations; Nettoyages=$script:Nettoyages
    Statut=$(if($script:travail) {$script:travail.Statut.Text} else {''}) } |
    ConvertTo-Json | Set-Content -LiteralPath (Join-Path $Bac 'resultat.json') -Encoding UTF8
"""


@unittest.skipUnless(POWERSHELL, "PowerShell requis")
class SuiviTravail(unittest.TestCase):
    def appeler(self, scenario):
        with tempfile.TemporaryDirectory(prefix="chronos-suivi-fictif-") as nom:
            bac = Path(nom).resolve()
            self.assertTrue(bac.is_relative_to(Path(tempfile.gettempdir()).resolve()))
            wrapper = bac / "appel.ps1"
            wrapper.write_text(WRAPPER, encoding="ascii")
            resultat = subprocess.run([POWERSHELL, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
                                       str(wrapper), "-Source", str(RACINE / "outils/chronos-interface.ps1"),
                                       "-Bac", str(bac), "-Scenario", scenario], capture_output=True, timeout=15)
            self.assertEqual(resultat.returncode, 0, resultat.stdout + resultat.stderr)
            return json.loads((bac / "resultat.json").read_text(encoding="utf-8-sig"))

    def verifier_occupe(self, scenario):
        etat = self.appeler(scenario)
        self.assertTrue(etat["Occupe"])
        self.assertTrue(etat["Travail"])
        self.assertEqual(etat["Arrets"], 0)
        self.assertEqual(etat["Callbacks"], [])
        self.assertEqual(etat["Erreurs"], 0)

    def test_panne_journal_ne_libere_pas_action_vivante(self):
        self.verifier_occupe("vivant-panne")

    def test_etat_processus_inconnu_ne_libere_pas_interface(self):
        self.verifier_occupe("inconnu")

    def test_code_sortie_inconnu_reste_surveille(self):
        self.verifier_occupe("code-inconnu")

    def test_reprise_lecture_puis_fin_transmise_une_fois(self):
        etat = self.appeler("reprise")
        self.assertFalse(etat["Occupe"])
        self.assertFalse(etat["Travail"])
        self.assertEqual(etat["Callbacks"], [7])
        self.assertEqual(etat["Erreurs"], 0)

    def test_fin_connue_journal_illisible_transmet_code_et_avertit(self):
        etat = self.appeler("fini-panne")
        self.assertFalse(etat["Occupe"])
        self.assertFalse(etat["Travail"])
        self.assertEqual(etat["Callbacks"], [7])
        self.assertEqual(etat["Erreurs"], 1)
        self.assertEqual(etat["Nettoyages"], 0)

    def test_fin_normale_transmise_une_fois(self):
        self.assertEqual(self.appeler("fini")["Callbacks"], [7])

    def test_erreur_callback_ne_rejoue_pas_la_fin(self):
        etat = self.appeler("callback")
        self.assertFalse(etat["Occupe"])
        self.assertFalse(etat["Travail"])
        self.assertEqual(etat["Callbacks"], [7])
        self.assertEqual(etat["Erreurs"], 1)

    def test_deuxieme_lancement_refuse_avant_creation(self):
        self.assertEqual(self.appeler("relancement")["Creations"], 0)

    def test_succes_transmis_sans_etre_confondu_avec_code_absent(self):
        etat = self.appeler("succes")
        self.assertEqual(etat["Callbacks"], [0])
        self.assertEqual(etat["Nettoyages"], 1)
        self.assertFalse(etat["Occupe"])

    def test_nettoyage_impossible_ne_perd_pas_la_fin(self):
        etat = self.appeler("nettoyage")
        self.assertEqual(etat["Callbacks"], [7])
        self.assertEqual(etat["Nettoyages"], 1)
        self.assertFalse(etat["Occupe"])
