"""Adaptateurs de demande : vrai point d'entree, services remplaces."""
import contextlib
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

from test_comptage import DonneesFictives  # fixture avant imports de configuration
import demande_rapport as dr
import api_admin
from protocole_rapport import Protocole, Occupe


class Adaptateurs(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="chronos-demande-adaptateurs-")
        self.addCleanup(self.temp.cleanup)
        self.racine = Path(self.temp.name)
        self.d = self.racine / "demande.json"
        self.r = self.racine / "rapports/resultat.json"
        for module in (dr, api_admin):
            for nom, valeur in (("DEMANDE", str(self.d)), ("RESULTAT", str(self.r))):
                p = patch.object(module, nom, valeur)
                p.start()
                self.addCleanup(p.stop)
        self.p = Protocole(self.d, self.r)
        self.corps = {"du": "2026-09-01", "au": "2026-09-02", "envoyer": False}

    def cli(self, *args):
        sortie = io.StringIO()
        with patch.object(sys, "argv", ["demande_rapport.py", *args]), contextlib.redirect_stdout(sortie):
            code = dr.cli()
        return code, json.loads(sortie.getvalue())

    def test_consommateur_reel_publie_id_et_ne_recommence_pas(self):
        demande = self.p.soumettre(self.corps, lambda: "")
        with patch.object(dr.er, "journaliser"), patch.object(dr, "traiter", return_value={
                "code": 0, "fichiers": ["rapport.pdf"], "message": "produit"}) as traiter:
            self.assertEqual(dr.main(), 0)
            self.assertEqual(dr.main(), 0)
        traiter.assert_called_once_with(demande)
        code, etat = self.cli("--etat", demande["id"])
        self.assertEqual((code, etat["etat"], etat["id"]), (0, "termine", demande["id"]))

    def test_cli_console_et_api_partagent_la_reservation(self):
        if os.name != "nt":
            self.skipTest("adaptateur du planificateur Windows")
        with patch.object(api_admin, "tache_existe", return_value=True), \
                patch.object(api_admin, "lancer_tache", return_value="") as lancer:
            code, reponse = self.cli("--demander", "2026-09-01", "2026-09-02")
            self.assertEqual((code, reponse["http"]), (0, 202))
            self.assertEqual(api_admin.demander(self.corps)[0], 409)
            self.assertEqual(lancer.call_count, 1)
        self.assertEqual(self.cli("--etat", reponse["id"])[1]["etat"], "en_cours")

    def test_cli_liberation_n_accepte_pas_un_id_etranger(self):
        demande = self.p.soumettre(self.corps, lambda: "")
        self.assertEqual(self.cli("--liberer", "b" * 32)[0], 1)
        self.assertTrue(self.d.exists())
        self.assertEqual(self.cli("--liberer", demande["id"])[0], 0)
        self.assertFalse(self.d.exists())

    @unittest.skipUnless(os.name == "nt", "adaptateur du planificateur Windows")
    def test_refus_schtasks_annule_puis_reactivation_permet_nouvelle_demande(self):
        refus = subprocess.CompletedProcess([], 1, b"", b"tache fictive desactivee")
        succes = subprocess.CompletedProcess([], 0, b"", b"")
        with patch.object(api_admin, "tache_existe", return_value=True), \
                patch.object(api_admin.subprocess, "run", side_effect=[refus, succes]):
            code, reponse = api_admin.demander(self.corps)
            self.assertEqual((code, reponse["erreur"], reponse["etat"]["etat"]), (500, "lancement", "aucune"))
            self.assertFalse(self.d.exists())
            self.assertEqual(api_admin.demander(self.corps)[0], 202)

    @unittest.skipUnless(os.name == "nt", "adaptateur du planificateur Windows")
    def test_fin_inhabituelle_schtasks_reste_reservee(self):
        interruption = subprocess.CompletedProcess([], 0xC000013A, b"", b"interruption fictive")
        with patch.object(api_admin, "tache_existe", return_value=True), \
                patch.object(api_admin.subprocess, "run", return_value=interruption):
            code, reponse = api_admin.demander(self.corps)
            self.assertEqual((code, reponse["etat"]["etat"]), (500, "expire"))
            self.assertEqual(api_admin.demander(self.corps)[0], 409)

    def test_cli_identifiant_chemin_refuse_sans_lecture_exterieure(self):
        self.assertEqual(self.cli("--etat", "../interdit")[0], 1)

    @unittest.skipUnless(os.name == "nt", "console Windows PowerShell")
    def test_blocs_reels_console_sans_interface(self):
        script = Path(__file__).with_name("essai-demandes-rapport.ps1")
        r = subprocess.run(["powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(script)],
                           capture_output=True, text=True, timeout=30)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)


if __name__ == "__main__":
    unittest.main()
