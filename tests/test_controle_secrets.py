"""Vrai controle sur mini-depots ; toutes les valeurs sont fictives."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


RACINE = Path(__file__).resolve().parents[1]
POWERSHELL = shutil.which("powershell.exe") or shutil.which("pwsh")
WRAPPER = r"""param($Script, $Config, $Mode, $Reglages)
$ErrorActionPreference = 'Stop'
$env:PSModulePath = Join-Path $PSHOME 'Modules'
$global:GitReel = (Get-Command git -CommandType Application | Select-Object -First 1).Source
function global:git {
    if ($Mode -eq 'diagnostic') { Write-Error 'DIAGNOSTIC_FICTIF_CONFIDENTIEL_123456'; return }
    $panne = ($Mode -eq 'rev-list' -and $args -contains 'rev-list') -or
        ($Mode -eq 'log' -and $args -contains 'log') -or
        ($Mode -eq 'index' -and $args -contains 'grep' -and $args -contains '--cached') -or
        ($Mode -eq 'travail' -and $args -contains 'grep' -and $args -contains '--untracked') -or
        ($Mode -eq 'historique' -and $args -contains 'grep' -and
            $args -notcontains '--cached' -and $args -notcontains '--untracked')
    if ($panne) { $global:LASTEXITCODE = 128; return }
    & $global:GitReel @args
    $global:LASTEXITCODE = $LASTEXITCODE
}
$options = @{ Config = $Config }
if ($Reglages) { $options.Reglages = $Reglages }
& $Script @options
exit $LASTEXITCODE
"""


@unittest.skipUnless(POWERSHELL, "PowerShell requis")
class ControleSecrets(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="chronos-secrets-fictifs-")
        self.bac = Path(self.temp.name).resolve()
        self.assertTrue(self.bac.is_relative_to(Path(tempfile.gettempdir()).resolve()))
        self.addCleanup(self.temp.cleanup)
        self.depot = self.bac / "sources"
        self.modele = self.bac / "modele-vide"
        self.modele.mkdir()
        self.env = os.environ.copy()
        for cle in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR"):
            self.env.pop(cle, None)
        self.env["GIT_CONFIG_NOSYSTEM"] = "1"
        self.env["GIT_CONFIG_GLOBAL"] = str(self.bac / "config-globale-absente")
        subprocess.run(["git", "init", "-q", "--template=" + str(self.modele), str(self.depot)],
                       env=self.env, check=True, capture_output=True, timeout=10)
        (self.depot / "outils").mkdir()
        for nom in ("verifier-secrets.ps1", "reglages-coeur.ps1"):
            shutil.copyfile(RACINE / "outils" / nom, self.depot / "outils" / nom)
        shutil.copyfile(RACINE / "site.exemple.psd1", self.depot / "site.exemple.psd1")
        self.config = self.bac / "fiche-fictive.psd1"
        self.config.write_text("@{Jeton='ESSAI_SITE_TOKEN_1234567890'}", encoding="ascii")
        self.wrapper = self.bac / "appel-fictif.ps1"
        self.wrapper.write_text(WRAPPER, encoding="ascii")
        self.git("config", "user.name", "Essai fictif")
        self.git("config", "user.email", "essai@example.test")
        self.git("add", ".")
        self.git("-c", "commit.gpgsign=false", "commit", "-qm", "Base fictive")
        self.git("update-ref", "refs/remotes/origin/main", "HEAD")

    def git(self, *arguments):
        return subprocess.run(["git", "-C", str(self.depot), *arguments],
                              env=self.env, check=True, capture_output=True, timeout=10).stdout

    def controle(self, mode="normal", reglages=None, config=None):
        arguments = [POWERSHELL, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
                     str(self.wrapper), "-Script", str(self.depot / "outils/verifier-secrets.ps1"),
                     "-Config", str(config or self.config), "-Mode", mode]
        if reglages is not None:
            arguments += ["-Reglages", str(reglages)]
        resultat = subprocess.run(arguments, env=self.env, capture_output=True, timeout=30)
        return resultat.returncode, (resultat.stdout + resultat.stderr).decode("utf-8", errors="replace")

    def test_sans_detection_est_un_succes(self):
        code, sortie = self.controle()
        self.assertEqual(code, 0, sortie)
        self.assertIn("Rien trouve", sortie)

    def test_erreurs_git_silencieuses_bloquent_chaque_passe(self):
        # Un commit local force aussi la passe sur le contenu historique.
        self.git("-c", "commit.gpgsign=false", "commit", "--allow-empty", "-qm", "Local fictif")
        for mode in ("rev-list", "index", "travail", "historique", "log"):
            with self.subTest(mode=mode):
                code, sortie = self.controle(mode)
                self.assertEqual(code, 2, sortie)
                self.assertNotIn("Rien trouve", sortie)
                self.assertNotIn("ESSAI_SITE_TOKEN_1234567890", sortie)

    def test_valeur_fictive_detectee_sans_divulgation_dans_chaque_passe(self):
        secret = "ESSAI_SITE_TOKEN_1234567890"
        fichier = self.depot / "fichier-fictif.txt"
        fichier.write_text(secret, encoding="ascii")
        for etape in ("nouveau", "index", "historique"):
            with self.subTest(etape=etape):
                if etape == "index":
                    self.git("add", fichier.name)
                if etape == "historique":
                    self.git("-c", "commit.gpgsign=false", "commit", "-qm", "Ajout fictif")
                    self.git("rm", fichier.name)
                    self.git("-c", "commit.gpgsign=false", "commit", "-qm", "Retrait fictif")
                code, sortie = self.controle()
                self.assertEqual(code, 1, sortie)
                self.assertIn("Jeton", sortie)
                self.assertNotIn(secret, sortie)

    def test_cle_administration_fictive_explicitement_fournie(self):
        secret = "ADMIN_FICTIF_" + "1234567890abcdef" * 2
        reglages = self.bac / "reglages-fictifs.env"
        reglages.write_text("OCC_TOKEN_ADMIN='" + secret + "'\n", encoding="ascii")
        (self.depot / "note-fictive.txt").write_text(secret, encoding="ascii")
        # Sans valeur connue ni forme reconnue, aucun detecteur universel.
        self.assertEqual(self.controle()[0], 0)
        code, sortie = self.controle(reglages=reglages)
        self.assertEqual(code, 1, sortie)
        self.assertIn("OCC_TOKEN_ADMIN", sortie)
        self.assertNotIn(secret, sortie)

    def test_diagnostic_git_potentiellement_confidentiel_masque(self):
        code, sortie = self.controle(mode="diagnostic")
        self.assertEqual(code, 2, sortie)
        self.assertNotIn("DIAGNOSTIC_FICTIF_CONFIDENTIEL_123456", sortie)
        self.assertNotIn("Rien trouve", sortie)

    def test_reglages_jetons_ldap_doublons_et_commentaires(self):
        reglages = self.bac / "reglages-fictifs.env"
        valeurs = ["SECRET_FICTIF_" + str(i) + "_1234567890" for i in range(5)]
        cles = ["OCC_TOKEN", "OCC_TOKEN_ADMIN", "OCC_TOKEN_MAPPING", "OCC_LDAP_PASSWORD", "OCC_TOKEN_ADMIN"]
        reglages.write_text("\n".join(cle + '="' + valeur + '"' for cle, valeur in zip(cles, valeurs))
                            + "\n#OCC_TOKEN_ADMIN=COMMENTAIRE_FICTIF_123456\n", encoding="ascii")
        fichier = self.depot / "valeur-fictive.txt"
        for cle, valeur in zip(cles, valeurs):
            with self.subTest(cle=cle, valeur=valeur):
                fichier.write_text("prefixe_" + valeur + "_suffixe", encoding="ascii")
                code, sortie = self.controle(reglages=reglages)
                self.assertEqual(code, 1, sortie)
                self.assertIn(cle, sortie)
                self.assertNotIn(valeur, sortie)
        fichier.write_text("COMMENTAIRE_FICTIF_123456", encoding="ascii")
        self.assertEqual(self.controle(reglages=reglages)[0], 0)

    def test_valeur_connue_dans_message_commit(self):
        secret = "ESSAI_SITE_TOKEN_1234567890"
        self.git("-c", "commit.gpgsign=false", "commit", "--allow-empty", "-qm", secret)
        code, sortie = self.controle()
        self.assertEqual(code, 1, sortie)
        self.assertIn("message de commit", sortie)
        self.assertNotIn(secret, sortie)

    def test_fiche_explicitement_absente_bloque(self):
        code, sortie = self.controle(config=self.bac / "absente.psd1")
        self.assertEqual(code, 2, sortie)
        self.assertNotIn("Rien trouve", sortie)

    def test_reglages_explicitement_absents_bloquent(self):
        code, sortie = self.controle(reglages=self.bac / "absent.env")
        self.assertEqual(code, 2, sortie)
        self.assertNotIn("Rien trouve", sortie)

    def test_forme_connue_dans_message_commit_est_detectee(self):
        secret = "gh" + "p_" + "A" * 35
        self.git("-c", "commit.gpgsign=false", "commit", "--allow-empty", "-qm", secret)
        code, sortie = self.controle()
        self.assertEqual(code, 1, sortie)
        self.assertIn("message de commit", sortie)
        self.assertIn("jeton GitHub", sortie)
        self.assertNotIn(secret, sortie)

    def test_fiche_corrompue_ne_divulgue_pas_sa_ligne(self):
        secret = "FICTIF_CONFIDENTIEL_1234567890"
        self.config.write_text("@{Jeton = '" + secret + "'\n", encoding="ascii")
        code, sortie = self.controle()
        self.assertEqual(code, 2, sortie)
        self.assertNotIn(secret, sortie)
        self.assertNotIn("Rien trouve", sortie)
