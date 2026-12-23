"""ZIP et executables fictifs : aucun Python embarque n'est execute."""
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
import zipfile


RACINE = Path(__file__).resolve().parents[1]
POWERSHELL = shutil.which("powershell.exe") or shutil.which("pwsh")
WRAPPER = r"""param($Source, $Bac, $Archive, $Reference, $Mode)
$ErrorActionPreference = 'Stop'
$env:PSModulePath = Join-Path $PSHOME 'Modules'
$Python = Join-Path $Bac 'python\python.exe'
if ($Mode -eq 'cible-inattendue') { $Python = Join-Path $Bac 'python\_ssl.pyd' }
$ArchivePython = $Archive
$telechargee = $null
$UrlPython = 'https://python-fictif.invalid/archive.zip'
function Info { param($Message) Write-Host $Message }
function Ok { param($Message) Write-Host $Message }
function Verrouiller-DossierCode { param($Chemin) }
function Read-Host { throw 'Interaction interdite dans ce test.' }
function Invoke-WebRequest { throw 'Reseau interdit dans ce test.' }
function Get-AuthenticodeSignature {
    param($FilePath)
    if ($Mode -eq 'signature') { return [pscustomobject]@{Status='NotSigned'; SignerCertificate=$null} }
    if ($Mode -eq 'archive-verrouillee') {
        $refus = $false
        try { [IO.File]::WriteAllText($Archive, 'ALTERATION FICTIVE') } catch { $refus = $true }
        [IO.File]::WriteAllText((Join-Path $Bac 'archive-verrouillee.txt'), [string]$refus)
        if (-not $refus) { throw 'Archive modifiable pendant la verification.' }
    }
    return [pscustomobject]@{Status='Valid'; SignerCertificate=[pscustomobject]@{Subject='CN=Python Software Foundation'}}
}
function Remove-Item {
    param($LiteralPath, $Path, [switch]$Recurse, [switch]$Force, $ErrorAction)
    $cible = if ($LiteralPath) { $LiteralPath } else { $Path }
    $limite = [IO.Path]::GetFullPath($Bac).TrimEnd('\') + '\'
    if (-not [IO.Path]::GetFullPath($cible).StartsWith($limite, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Suppression hors du bac interdite.'
    }
    Microsoft.PowerShell.Management\Remove-Item -LiteralPath $cible -Recurse:$Recurse -Force:$Force -ErrorAction SilentlyContinue
}
$module = Join-Path (Split-Path $Source) 'python-integrite.ps1'
if (Test-Path -LiteralPath $module) {
    . $module
    $referencePython = Lire-ReferencePython $Reference
}
$erreurs = $null
$arbre = [Management.Automation.Language.Parser]::ParseFile($Source, [ref]$null, [ref]$erreurs)
if ($erreurs) { throw 'Source installeur invalide.' }
$bloc = @($arbre.EndBlock.Statements | Where-Object {
    $_ -is [Management.Automation.Language.IfStatementAst] -and
    $_.Clauses[0].Item1.Extent.Text -ceq 'Test-Path $Python'
})
if ($bloc.Count -ne 1) { throw 'Bloc Python de l installeur indetermine.' }
. ([scriptblock]::Create($bloc[0].Extent.Text))
"""


@unittest.skipUnless(POWERSHELL, "PowerShell requis")
class PythonIntegrite(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="chronos-python-fictif-")
        self.bac = Path(self.temp.name).resolve()
        self.assertTrue(self.bac.is_relative_to(Path(tempfile.gettempdir()).resolve()))
        self.addCleanup(self.temp.cleanup)
        self.archive = self.bac / "python-fictif.zip"
        self.contenus = {"python.exe": b"EXE FICTIF JAMAIS EXECUTE",
                         "python313.zip": b"BIBLIOTHEQUE FICTIVE",
                         "_ssl.pyd": b"MODULE FICTIF ORIGINAL"}
        self.ecrire_zip(self.contenus)
        self.reference = self.bac / "reference-fictive.json"
        self.document = {"Format": 1, "Version": "3.13.15", "Architecture": "amd64",
                         "Source": "https://www.python.org/ftp/python/3.13.15/python-3.13.15-embed-amd64.zip",
                         "Sha256": hashlib.sha256(self.archive.read_bytes()).hexdigest(),
                         "Fichiers": [{"Nom": nom, "Taille": len(contenu),
                                       "Sha256": hashlib.sha256(contenu).hexdigest()}
                                      for nom, contenu in self.contenus.items()]}
        self.reference.write_text(json.dumps(self.document), encoding="ascii")
        self.wrapper = self.bac / "appel.ps1"
        self.wrapper.write_text(WRAPPER, encoding="ascii")
        self.destination = self.bac / "python"

    def ecrire_zip(self, contenus):
        with zipfile.ZipFile(self.archive, "w") as archive:
            for nom, contenu in contenus.items():
                archive.writestr(nom, contenu)

    def appeler(self, mode="normal"):
        return subprocess.run([POWERSHELL, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
                               str(self.wrapper), "-Source", str(RACINE / "outils/installer-collecteur.ps1"),
                               "-Bac", str(self.bac), "-Archive", str(self.archive),
                               "-Reference", str(self.reference), "-Mode", mode],
                              capture_output=True, timeout=20)

    def installer_fixture(self):
        self.destination.mkdir()
        for nom, contenu in self.contenus.items():
            (self.destination / nom).write_bytes(contenu)

    def test_archive_alteree_refusee_avant_extraction(self):
        self.ecrire_zip(dict(self.contenus, **{"_ssl.pyd": b"ALTERATION FICTIVE"}))
        resultat = self.appeler()
        self.assertNotEqual(resultat.returncode, 0, resultat.stdout)
        self.assertFalse(self.destination.exists())

    def test_module_installe_altere_refuse_sans_suppression(self):
        self.installer_fixture()
        module = self.destination / "_ssl.pyd"
        module.write_bytes(b"ALTERATION FICTIVE")
        resultat = self.appeler()
        self.assertNotEqual(resultat.returncode, 0, resultat.stdout)
        self.assertEqual(module.read_bytes(), b"ALTERATION FICTIVE")
        self.assertEqual((self.destination / "python.exe").read_bytes(), self.contenus["python.exe"])

    def test_installation_fictive_verifie_tous_les_fichiers(self):
        resultat = self.appeler()
        self.assertEqual(resultat.returncode, 0, resultat.stdout + resultat.stderr)
        for nom, contenu in self.contenus.items():
            self.assertEqual((self.destination / nom).read_bytes(), contenu)
        self.assertEqual(list(self.bac.glob("python-verifie-*")), [])

    def test_python_present_conforme_est_reutilise(self):
        self.installer_fixture()
        resultat = self.appeler()
        self.assertEqual(resultat.returncode, 0, resultat.stdout + resultat.stderr)
        self.assertIn(b"Python verifie", resultat.stdout)

    def test_signature_invalide_ne_publie_pas_le_dossier(self):
        resultat = self.appeler("signature")
        self.assertNotEqual(resultat.returncode, 0, resultat.stdout)
        self.assertFalse(self.destination.exists())
        self.assertEqual(list(self.bac.glob("python-verifie-*")), [])

    def test_python_present_signature_invalide_conserve(self):
        self.installer_fixture()
        resultat = self.appeler("signature")
        self.assertNotEqual(resultat.returncode, 0)
        self.assertEqual((self.destination / "python.exe").read_bytes(), self.contenus["python.exe"])

    def test_cible_autre_que_python_exe_refusee(self):
        self.installer_fixture()
        resultat = self.appeler("cible-inattendue")
        self.assertNotEqual(resultat.returncode, 0)
        self.assertTrue((self.destination / "python.exe").exists())

    def test_dossier_incomplet_sans_executable_n_est_pas_ecrase(self):
        self.destination.mkdir()
        temoin = self.destination / "note-fictive.txt"
        temoin.write_bytes(b"CONSERVER")
        resultat = self.appeler()
        self.assertNotEqual(resultat.returncode, 0)
        self.assertEqual(temoin.read_bytes(), b"CONSERVER")
        self.assertEqual(list(self.destination.iterdir()), [temoin])

    def test_fichier_manquant_dans_python_present_refuse(self):
        self.installer_fixture()
        (self.destination / "_ssl.pyd").unlink()
        resultat = self.appeler()
        self.assertNotEqual(resultat.returncode, 0)
        self.assertTrue((self.destination / "python.exe").exists())

    def test_fichier_supplementaire_refuse(self):
        self.installer_fixture()
        (self.destination / "intrus-fictif.pyd").write_bytes(b"FICTIF")
        resultat = self.appeler()
        self.assertNotEqual(resultat.returncode, 0)
        self.assertTrue((self.destination / "intrus-fictif.pyd").exists())

    def test_reference_chemin_dangereux_ou_doublon_refusee(self):
        for nom in ("../sentinelle", "C:/absolu", "python.exe:flux", "NUL.txt", "PYTHON.EXE"):
            with self.subTest(nom=nom):
                document = json.loads(json.dumps(self.document))
                document["Fichiers"][1]["Nom"] = nom
                self.reference.write_text(json.dumps(document), encoding="ascii")
                resultat = self.appeler()
                self.assertNotEqual(resultat.returncode, 0)
                self.assertFalse(self.destination.exists())

    def test_empreinte_de_fichier_inexacte_refusee_avant_publication(self):
        self.document["Fichiers"][1]["Sha256"] = "0" * 64
        self.reference.write_text(json.dumps(self.document), encoding="ascii")
        resultat = self.appeler()
        self.assertNotEqual(resultat.returncode, 0)
        self.assertFalse(self.destination.exists())
        self.assertEqual(list(self.bac.glob("python-verifie-*")), [])

    def test_entree_zip_inattendue_refusee_meme_si_reference_archive_coherente(self):
        self.ecrire_zip(dict(self.contenus, **{"../intrus": b"FICTIF"}))
        self.document["Sha256"] = hashlib.sha256(self.archive.read_bytes()).hexdigest()
        self.reference.write_text(json.dumps(self.document), encoding="ascii")
        resultat = self.appeler()
        self.assertNotEqual(resultat.returncode, 0)
        self.assertFalse(self.destination.exists())
        self.assertFalse((self.bac / "intrus").exists())

    def generer_reference(self, sha):
        return subprocess.run([POWERSHELL, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
                               str(RACINE / "outils/referencer-python.ps1"), "-Archive", str(self.archive),
                               "-Sha256", sha, "-Version", "3.13.15", "-Sortie", str(self.bac / "nouvelle.json")],
                              capture_output=True, timeout=20)

    def test_maintenance_genere_reference_sans_execution_et_sans_ecrasement(self):
        resultat = self.generer_reference(self.document["Sha256"])
        self.assertEqual(resultat.returncode, 0, resultat.stdout + resultat.stderr)
        cible = self.bac / "nouvelle.json"
        avant = cible.read_bytes()
        document = json.loads(avant)
        self.assertEqual(document["Sha256"], self.document["Sha256"])
        self.assertEqual(document["Fichiers"], self.document["Fichiers"])
        self.assertNotIn(b"\r", avant)
        self.assertNotEqual(self.generer_reference(self.document["Sha256"]).returncode, 0)
        self.assertEqual(cible.read_bytes(), avant)
        self.assertFalse(self.destination.exists())

    def test_maintenance_refuse_hash_inexact_sans_ecriture(self):
        resultat = self.generer_reference("0" * 64)
        self.assertNotEqual(resultat.returncode, 0)
        self.assertFalse((self.bac / "nouvelle.json").exists())

    def test_archive_non_modifiable_entre_hachage_et_publication(self):
        avant = self.archive.read_bytes()
        resultat = self.appeler("archive-verrouillee")
        self.assertEqual(resultat.returncode, 0, resultat.stdout + resultat.stderr)
        self.assertEqual((self.bac / "archive-verrouillee.txt").read_text(), "True")
        self.assertEqual(self.archive.read_bytes(), avant)

    def test_jonction_python_refusee_sans_toucher_sa_cible(self):
        self.installer_fixture()
        cible = self.bac / "cible-fictive"
        self.destination.rename(cible)
        self.assertTrue(cible.resolve().is_relative_to(self.bac))
        subprocess.run(["cmd", "/c", "mklink", "/J", str(self.destination), str(cible)],
                       capture_output=True, check=True, timeout=10)
        self.assertTrue(self.destination.resolve().is_relative_to(self.bac))
        resultat = self.appeler()
        self.assertNotEqual(resultat.returncode, 0)
        self.assertEqual((cible / "python.exe").read_bytes(), self.contenus["python.exe"])
