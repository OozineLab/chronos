"""Saisie de fiche extraite des sources, sans AD ni carte reseau reelle."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


RACINE = Path(__file__).resolve().parents[1]
POWERSHELL = shutil.which("powershell.exe") or shutil.which("pwsh")
WRAPPER = r"""param($Source, $Sortie, $Mode, $Cle, $Valeur)
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path $Source) 'reglages-coeur.ps1')
$erreurs = $null
$arbre = [Management.Automation.Language.Parser]::ParseFile($Source, [ref]$null, [ref]$erreurs)
if ($erreurs) { throw 'Syntaxe de la fiche invalide.' }
$regles = $arbre.Find({param($n)
    $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -ceq '$Regles'
}, $true)
if (-not $regles) { throw 'Regles de fiche absentes.' }
. ([scriptblock]::Create($regles.Extent.Text))
foreach ($nom in 'Demander', 'Choisir-Adresse') {
    $fonction = $arbre.Find({param($n)
        $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $nom
    }, $true)
    if (-not $fonction) { throw 'Fonction de saisie absente.' }
    . ([scriptblock]::Create($fonction.Extent.Text))
}
$global:ReponsesFictives = New-Object 'System.Collections.Generic.Queue[string]'
if ($Mode -ne 'prepare') {
    $global:ReponsesFictives.Enqueue($Valeur)
    if ($Mode -ne 'carte-valide') { $global:ReponsesFictives.Enqueue('192.0.2.5') }
}
function global:Read-Host {
    if ($global:ReponsesFictives.Count -eq 0) { throw 'Lecture interactive inattendue.' }
    return $global:ReponsesFictives.Dequeue()
}
$Reponses = @{}
if ($Mode -eq 'prepare') { $Reponses[$Cle] = $Valeur }
if ($Mode -in 'prepare', 'interactif') {
    $resultat = Demander $Cle 'Question fictive' '' ''
} else {
    $premiere = if ($Mode -eq 'carte-invalide') { '999.999.999.999' } else { '192.0.2.5' }
    $cartes = @([pscustomobject]@{Adresse=$premiere; Masque=24; Carte='carte fictive A'},
                [pscustomobject]@{Adresse='198.51.100.20'; Masque=24; Carte='carte fictive B'})
    $resultat = Choisir-Adresse $Cle 'Question fictive' '' $cartes
}
[IO.File]::WriteAllText($Sortie, $resultat)
"""


@unittest.skipUnless(POWERSHELL, "PowerShell requis")
class FicheIPv4(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="chronos-fiche-ipv4-")
        self.bac = Path(self.temp.name).resolve()
        self.assertTrue(self.bac.is_relative_to(Path(tempfile.gettempdir()).resolve()))
        self.addCleanup(self.temp.cleanup)
        self.wrapper = self.bac / "appel.ps1"
        self.wrapper.write_text(WRAPPER, encoding="ascii")
        self.sortie = self.bac / "reponse-fictive.txt"

    def appeler(self, mode, cle="IpDc", valeur="999.999.999.999"):
        return subprocess.run([POWERSHELL, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
                               str(self.wrapper), "-Source", str(RACINE / "outils/creer-fiche-site.ps1"),
                               "-Sortie", str(self.sortie), "-Mode", mode, "-Cle", cle, "-Valeur", valeur],
                              capture_output=True, timeout=15)

    def verifier_reponse(self, mode, cle="IpDc", valeur="999.999.999.999"):
        resultat = self.appeler(mode, cle, valeur)
        self.assertEqual(resultat.returncode, 0, resultat.stdout + resultat.stderr)
        self.assertEqual(self.sortie.read_text(), "192.0.2.5")

    def test_reponses_preparees_invalides_refusees(self):
        for cle in ("IpDc", "IpCollecteurPostes", "IpCollecteurAdmin"):
            with self.subTest(cle=cle):
                resultat = self.appeler("prepare", cle)
                self.assertNotEqual(resultat.returncode, 0)
                self.assertFalse(self.sortie.exists())
                self.assertIn(cle.encode("ascii"), resultat.stderr)

    def test_reponses_preparees_valides_acceptees(self):
        for cle in ("IpDc", "IpCollecteurPostes", "IpCollecteurAdmin"):
            with self.subTest(cle=cle):
                self.verifier_reponse("prepare", cle, "192.0.2.5")

    def test_saisie_simple_invalide_redemandee(self):
        self.verifier_reponse("interactif")

    def test_saisie_multicartes_invalide_redemandee(self):
        self.verifier_reponse("cartes", "IpCollecteurPostes")

    def test_selection_carte_invalide_redemandee(self):
        self.verifier_reponse("carte-invalide", "IpCollecteurAdmin", "1")

    def test_selection_carte_valide_acceptee(self):
        self.verifier_reponse("carte-valide", "IpCollecteurPostes", "1")
