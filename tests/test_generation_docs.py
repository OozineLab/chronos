"""Adaptateur Edge simule : aucun navigateur ni document reel dans ces tests."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


RACINE = Path(__file__).resolve().parents[1]
POWERSHELL = shutil.which("powershell.exe") or shutil.which("pwsh")
ANCIEN = b"ANCIEN_DOCUMENT_FICTIF_A_CONSERVER"
NOUVEAU = b"%PDF-1.4\nSORTIE_EDGE_FICTIVE\n%%EOF\n"
WRAPPER = r"""param($Source, $Html, $Pdf, $Bac, $Mode)
$ErrorActionPreference = 'Stop'
$global:ModeEssai = $Mode
$global:TuageEssai = $false
$global:ArgumentsEssai = @()
$edge = 'edge-fictif.exe'
$profil = Join-Path $Bac 'profil fictif'
$erreurs = $null
$arbre = [Management.Automation.Language.Parser]::ParseFile($Source, [ref]$null, [ref]$erreurs)
if ($erreurs) { throw 'Erreur de syntaxe du generateur.' }
$fonction = $arbre.Find({param($n)
    $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Imprimer-Pdf'
}, $true)
if (-not $fonction) { throw 'Fonction Imprimer-Pdf absente.' }
. ([scriptblock]::Create($fonction.Extent.Text))
function Start-Process {
    param($FilePath, [string[]]$ArgumentList, [switch]$PassThru, $WindowStyle)
    if ($WindowStyle -ne 'Hidden') { throw 'Le navigateur doit rester cache.' }
    $global:ArgumentsEssai = $ArgumentList
    $sortie = @($ArgumentList | Where-Object { $_.StartsWith('--print-to-pdf=') })
    if ($sortie.Count -ne 1) { throw 'Sortie PDF indeterminee.' }
    $cible = $sortie[0].Substring('--print-to-pdf='.Length).Trim('"')
    # Garde-fou du test avant toute ecriture sur le disque.
    $limite = [IO.Path]::GetFullPath($Bac).TrimEnd('\') + '\'
    if (-not [IO.Path]::GetFullPath($cible).StartsWith($limite, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Sortie hors du bac fictif interdite.'
    }
    $contenu = switch ($global:ModeEssai) {
        'vide' { '' }
        'invalide' { 'CECI N EST PAS UN PDF' }
        'tronque' { "%PDF-1.4`nSORTIE_INACHEVEE" }
        default { "%PDF-1.4`nSORTIE_EDGE_FICTIVE`n%%EOF`n" }
    }
    if ($global:ModeEssai -notin 'absent', 'delai', 'demarrage') {
        [IO.File]::WriteAllText($cible, $contenu, [Text.Encoding]::ASCII)
    }
    if ($global:ModeEssai -eq 'demarrage') { throw 'Demarrage Edge simule impossible.' }
    $processus = [pscustomobject]@{ ExitCode = $(if ($global:ModeEssai -eq 'code') { 12 } else { 0 }) }
    $processus | Add-Member ScriptMethod WaitForExit {param($delai) return $global:ModeEssai -ne 'delai'}
    $processus | Add-Member ScriptMethod Kill { $global:TuageEssai = $true }
    $processus | Add-Member ScriptMethod Dispose { }
    return $processus
}
$verrou = $null
if ($Mode -eq 'publication') {
    $verrou = [IO.File]::Open($Pdf, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
}
try {
    Imprimer-Pdf $Html $Pdf
    $code = 0
} catch {
    Write-Host ('ECHEC FICTIF : ' + $_.Exception.Message)
    $code = 9
} finally {
    if ($verrou) { $verrou.Dispose() }
    [IO.File]::WriteAllText((Join-Path $Bac 'arguments.txt'), ($global:ArgumentsEssai -join "`n"))
    [IO.File]::WriteAllText((Join-Path $Bac 'tue.txt'), [string]$global:TuageEssai)
}
exit $code
"""


class LiensDesDocumentsLivres(unittest.TestCase):
    def test_aucun_lien_vers_le_poste_de_fabrication(self):
        # Edge resout un lien relatif depuis le HTML temporaire : le PDF livre
        # pointait vers un dossier du poste, avec le nom du compte Windows.
        for nom in ("TUTORIEL.pdf", "GUIDE-SETUP.pdf"):
            with self.subTest(nom):
                contenu = (RACINE / nom).read_bytes().lower()
                self.assertTrue(contenu.startswith(b"%pdf-"))
                self.assertNotIn(b"file:///", contenu)


@unittest.skipUnless(POWERSHELL, "PowerShell requis")
class GenerationDocs(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="chronos-pdf-fictif-")
        self.bac = Path(self.temp.name).resolve()
        self.assertTrue(self.bac.is_relative_to(Path(tempfile.gettempdir()).resolve()))
        self.addCleanup(self.temp.cleanup)
        self.sortie = self.bac / "documents avec espaces"
        self.sortie.mkdir()
        self.pdf = self.sortie / "document fictif.pdf"
        self.pdf.write_bytes(ANCIEN)
        self.html = self.sortie / "source fictive.html"
        self.html.write_text("<p>Document fictif</p>", encoding="ascii")
        self.wrapper = self.bac / "appel.ps1"
        self.wrapper.write_text(WRAPPER, encoding="ascii")

    def appeler(self, mode):
        return subprocess.run(
            [POWERSHELL, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(self.wrapper),
             "-Source", str(RACINE / "outils/regenerer-docs.ps1"), "-Html", str(self.html),
             "-Pdf", str(self.pdf), "-Bac", str(self.bac), "-Mode", mode],
            capture_output=True, timeout=15)

    def verifier_echec(self, mode):
        resultat = self.appeler(mode)
        sortie = (resultat.stdout + resultat.stderr).decode(errors="replace")
        self.assertEqual(resultat.returncode, 9, sortie)
        self.assertNotIn("PDF ecrit", sortie)
        self.assertEqual(self.pdf.read_bytes(), ANCIEN)
        self.assertEqual(set(self.sortie.iterdir()), {self.pdf, self.html})

    def test_absence_de_sortie_ne_valide_pas_ancien_pdf(self):
        self.verifier_echec("absent")

    def test_code_non_nul_conserve_ancien_pdf(self):
        self.verifier_echec("code")

    def test_delai_depasse_conserve_ancien_pdf(self):
        self.verifier_echec("delai")
        self.assertEqual((self.bac / "tue.txt").read_text(), "True")

    def test_demarrage_impossible_conserve_ancien_pdf(self):
        self.verifier_echec("demarrage")

    def test_sortie_vide_refusee(self):
        self.verifier_echec("vide")

    def test_format_invalide_refuse(self):
        self.verifier_echec("invalide")

    def test_sortie_tronquee_refusee(self):
        self.verifier_echec("tronque")

    def test_publication_impossible_conserve_ancien_pdf(self):
        self.verifier_echec("publication")

    def test_succes_remplace_ancien_pdf_apres_validation(self):
        resultat = self.appeler("succes")
        self.assertEqual(resultat.returncode, 0, resultat.stdout + resultat.stderr)
        self.assertEqual(self.pdf.read_bytes(), NOUVEAU)
        self.assertIn(b"PDF ecrit", resultat.stdout)
        self.assertEqual(set(self.sortie.iterdir()), {self.pdf, self.html})
        arguments = (self.bac / "arguments.txt").read_text()
        self.assertIn('--print-to-pdf="', arguments)
        self.assertIn('--user-data-dir="', arguments)

    def test_succes_cree_pdf_absent(self):
        self.pdf.unlink()
        resultat = self.appeler("succes")
        self.assertEqual(resultat.returncode, 0, resultat.stdout + resultat.stderr)
        self.assertEqual(self.pdf.read_bytes(), NOUVEAU)

    def test_chemin_litteral_avec_crochets(self):
        cible = self.sortie / "document [fictif].pdf"
        self.pdf.rename(cible)
        self.pdf = cible
        resultat = self.appeler("succes")
        self.assertEqual(resultat.returncode, 0, resultat.stdout + resultat.stderr)
        self.assertEqual(self.pdf.read_bytes(), NOUVEAU)
