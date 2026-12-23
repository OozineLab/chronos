"""Exclusions Git : noms fictifs uniquement, sans lecture de fichier prive."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


RACINE = Path(__file__).resolve().parents[1]


class FichiersLocaux(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="chronos-exclusions-")
        self.bac = Path(self.temp.name).resolve()
        self.assertTrue(self.bac.is_relative_to(Path(tempfile.gettempdir()).resolve()))
        self.addCleanup(self.temp.cleanup)
        self.depot = self.bac / "depot-fictif"
        self.modele = self.bac / "modele-vide"
        self.modele.mkdir()
        subprocess.run(["git", "init", "-q", "--template=" + str(self.modele), str(self.depot)],
                       check=True, capture_output=True)
        shutil.copyfile(RACINE / ".gitignore", self.depot / ".gitignore")
        info = self.depot / ".git/info"
        info.mkdir(exist_ok=True)
        (info / "exclude").write_bytes(b"")
        self.exclusions_vides = self.bac / "exclusions-globales-vides"
        self.exclusions_vides.write_bytes(b"")

    def ignores(self, noms):
        resultat = subprocess.run(
            ["git", "-c", "core.excludesFile=" + str(self.exclusions_vides),
             "-C", str(self.depot), "check-ignore", "--no-index", "--stdin", "-z"],
            input="\0".join(noms).encode("utf-8") + b"\0", capture_output=True, timeout=10)
        self.assertIn(resultat.returncode, (0, 1), resultat.stderr.decode(errors="replace"))
        return {nom for nom in resultat.stdout.decode("utf-8").split("\0") if nom}

    def test_noms_prives_et_livraisons_ignores(self):
        noms = {"site.psd1", "fictif/site.psd1", "chronos-setup-2026-05-04.txt",
                "documents/chronos-console.txt", "chronos-console.log", "chronos-setup-essai.log",
                "serveur/occupation-smb.cred", "fictif/identifiants.cred", "fictif/cle.pem",
                "fictif/cle.key", "fictif/cle.pfx", "fictif/cle.p12", "fictif/cle.ppk",
                "fictif/id_rsa", "fictif/id_ed25519", "cle-chronos", ".env", ".env.local",
                "serveur/chronos.env", "serveur/occupation.env", "occupation.sqlite",
                "occupation.sqlite-wal", "occupation.sqlite-shm", "logo.png",
                "livraison/Chronos-Setup-essai.1.zip", "livraison/Chronos-Setup-essai.1.exe"}
        self.assertEqual(noms - self.ignores(noms), set(), "Des fichiers locaux prives restent visibles")

    def test_sources_et_exemples_publics_restent_visibles(self):
        noms = {"site.exemple.psd1", "serveur/chronos.env.exemple", "serveur/occupation.env.exemple",
                ".env.exemple", ".env.example", "outils/exe/Chronos-Setup.cs",
                "outils/exe/Chronos-Setup.manifest", "outils/exe/chronos.ico", "TUTORIEL.pdf",
                "GUIDE-SETUP.pdf", "exemple/rapport-demo.pdf", "exemple/logo-fictif.png",
                "fictif/id_rsa.pub", "fictif/id_ed25519.pub", "cle-chronos.pub"}
        self.assertEqual(self.ignores(noms), set(), "Une source publique serait masquee")

    def test_aucun_fichier_deja_suivi_masque_par_les_regles(self):
        # Metadonnees de suivi seulement : aucun contenu du depot n'est ouvert.
        suivis = subprocess.check_output(["git", "-C", str(RACINE), "ls-files", "-z"])
        noms = [nom for nom in suivis.decode("utf-8").split("\0") if nom]
        self.assertTrue(noms)
        self.assertEqual(self.ignores(noms), set(), "Un fichier deja suivi requiert une revue manuelle")
