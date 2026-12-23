"""Lots fictifs : comparaison sans configuration, execution ni ecriture."""
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from types import SimpleNamespace
from unittest.mock import patch

SOURCE = Path(__file__).resolve().parents[1] / "outils" / "verifier-lot.py"
spec = importlib.util.spec_from_file_location("verifier_lot_essai", SOURCE)
lot = importlib.util.module_from_spec(spec)
spec.loader.exec_module(lot)


class LotsCode(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="chronos-lots-")
        self.addCleanup(self.temp.cleanup)
        self.racine = Path(self.temp.name)
        self.reference = self.racine / "copie preparee ' & fictive"
        self.cible = self.racine / "code installe fictif"
        self.reference.mkdir()
        self.cible.mkdir()

    def preparer(self, composant="serveur-windows"):
        for source, cible in lot.LOTS[composant]:
            attendu = self.reference / source
            attendu.parent.mkdir(parents=True, exist_ok=True)
            attendu.write_bytes(b'raise RuntimeError("CE CODE NE DOIT PAS ETRE EXECUTE")\r\n')
            shutil.copyfile(attendu, self.cible / cible)

    def verifier(self, composant="serveur-windows"):
        return lot.verifier(self.reference, self.cible, composant)

    def test_liste_serveur_couvre_tous_les_py_et_json_livres(self):
        serveur = SOURCE.parents[1] / "serveur"
        actuels = {p.name for p in serveur.iterdir() if p.suffix.lower() in {".py", ".json"}}
        self.assertEqual(actuels, set(lot.SERVEUR))
        for paires in lot.LOTS.values():
            self.assertEqual(len(paires), len({p[1] for p in paires}))
            for source, cible in paires:
                self.assertTrue((SOURCE.parents[1] / source).is_file())
                self.assertNotIn("..", Path(cible).parts)

    def test_tous_les_composants_identiques_sans_execution(self):
        for composant in lot.LOTS:
            with self.subTest(composant=composant):
                with tempfile.TemporaryDirectory(dir=self.racine) as dossier:
                    self.cible = Path(dossier)
                    self.preparer(composant)
                    resultat = self.verifier(composant)
                    self.assertEqual(resultat["code"], 0)
                    self.assertTrue(all(f["etat"] == "identique" for f in resultat["fichiers"]))

    def test_mise_a_jour_partielle_signale_module_absent_et_ancien(self):
        self.preparer()
        (self.cible / "regles_comptage.py").unlink()
        (self.cible / "journal.py").write_bytes(b"ANCIEN CODE FICTIF")
        resultat = self.verifier()
        self.assertEqual(resultat["code"], 1)
        etats = {f["cible"]: f["etat"] for f in resultat["fichiers"]}
        self.assertEqual(etats["regles_comptage.py"], "absent")
        self.assertEqual(etats["journal.py"], "different")

    def test_reference_incomplete_ne_peut_pas_valider_une_cible(self):
        self.preparer()
        (self.reference / "serveur/configuration.py").unlink()
        self.assertEqual(self.verifier()["code"], 2)

    def test_nouveau_module_dans_reference_exige_un_inventaire_a_jour(self):
        self.preparer()
        (self.reference / "serveur/nouveau.py").write_text("FICTIF", encoding="ascii")
        resultat = self.verifier()
        self.assertEqual(resultat["code"], 2)
        self.assertTrue(any(f["etat"] == "reference_hors_lot" for f in resultat["fichiers"]))

    def test_dossier_a_la_place_d_un_module_est_refuse(self):
        self.preparer()
        chemin = self.cible / "journal.py"
        chemin.unlink()
        chemin.mkdir()
        self.assertEqual(self.verifier()["code"], 2)

    def test_modification_pendant_la_lecture_est_signalee(self):
        self.preparer()
        chemin = self.cible / "journal.py"
        ouverture, sha256 = Path.open, lot.hashlib.sha256
        courant, modifie = [None], [False]
        def ouvrir(fichier, *args, **kwargs):
            courant[0] = fichier
            return ouverture(fichier, *args, **kwargs)
        def calculer():
            calcul = sha256()
            def update(bloc):
                calcul.update(bloc)
                if courant[0] == chemin and not modifie[0]:
                    modifie[0] = True
                    with ouverture(chemin, "ab") as fichier:
                        fichier.write(b"MODIFICATION FICTIVE")
            return SimpleNamespace(update=update, digest=calcul.digest)
        with patch.object(Path, "open", ouvrir), patch.object(lot.hashlib, "sha256", calculer):
            resultat = self.verifier()
        self.assertTrue(modifie[0])
        self.assertEqual(resultat["code"], 2)

    def test_octets_encodage_et_fins_de_ligne_ne_sont_pas_normalises(self):
        self.preparer("postes")
        (self.reference / "poste/heartbeat.ps1").write_bytes(b"\xef\xbb\xbfFICTIF\r\n")
        (self.cible / "heartbeat.ps1").write_bytes(b"FICTIF\n")
        self.assertEqual(self.verifier("postes")["code"], 1)

    def test_code_supplementaire_signale_sans_en_lire_le_contenu(self):
        self.preparer()
        (self.cible / "obsolete.py").write_text("FICTIF PRIVE", encoding="ascii")
        ouverture = Path.open
        def lire(chemin, *args, **kwargs):
            self.assertNotEqual(chemin.name, "obsolete.py")
            return ouverture(chemin, *args, **kwargs)
        with patch.object(Path, "open", lire):
            resultat = self.verifier()
        self.assertEqual(resultat["code"], 1)
        self.assertIn({"cible": "obsolete.py", "etat": "code_supplementaire"}, resultat["fichiers"])
        self.assertNotIn("FICTIF PRIVE", json.dumps(resultat))

    def test_fiche_reglages_et_donnees_ne_sont_jamais_ouverts(self):
        self.preparer()
        interdits = {"site.psd1", "chronos.env", "occupation.sqlite", "cle.txt"}
        for dossier in (self.reference, self.cible):
            for nom in interdits:
                (dossier / nom).write_text("SECRET FICTIF A NE PAS LIRE", encoding="ascii")
        ouverture = Path.open
        def lire(chemin, *args, **kwargs):
            self.assertNotIn(chemin.name, interdits)
            return ouverture(chemin, *args, **kwargs)
        with patch.object(Path, "open", lire):
            self.assertEqual(self.verifier()["code"], 0)

    def test_comparer_un_fichier_a_lui_meme_est_refuse(self):
        self.preparer()
        resultat = lot.verifier(self.reference, self.reference / "serveur", "serveur-windows")
        self.assertEqual(resultat["code"], 2)
        self.assertEqual(lot.verifier(self.cible, self.cible, "postes")["code"], 2)

    def test_jonction_de_dossier_refusee_sans_lire_sa_cible(self):
        self.preparer()
        lien = self.racine / "redirection"
        if os.name == "nt":
            creation = subprocess.run(["cmd", "/c", "mklink", "/J", str(lien), str(self.cible)],
                                      capture_output=True, text=True, timeout=10)
            self.assertEqual(creation.returncode, 0, creation.stderr)
        else:
            lien.symlink_to(self.cible, target_is_directory=True)
        with patch.object(lot, "empreinte", side_effect=AssertionError("lecture interdite")):
            resultat = lot.verifier(self.reference, lien, "serveur-windows")
        self.assertEqual(resultat["code"], 2)
        self.assertEqual(resultat["erreur"], "lien_refuse")

    def test_erreur_de_lecture_ne_devient_pas_un_fichier_identique(self):
        self.preparer()
        original = lot.empreinte
        def lire(chemin):
            if chemin == self.cible / "journal.py":
                raise PermissionError("DETAIL FICTIF PRIVE")
            return original(chemin)
        with patch.object(lot, "empreinte", side_effect=lire):
            resultat = self.verifier()
        self.assertEqual(resultat["code"], 2)
        self.assertNotIn("DETAIL FICTIF PRIVE", json.dumps(resultat))

    def test_cli_ne_modifie_aucun_fichier_et_ne_cree_pas_de_cache(self):
        self.preparer()
        def instantane():
            return {str(p.relative_to(self.racine)): (p.read_bytes(), p.stat().st_mtime_ns)
                    for p in self.racine.rglob("*") if p.is_file()}
        avant = instantane()
        resultat = subprocess.run([sys.executable, "-B", str(SOURCE), "--composant", "serveur-windows",
                                   "--reference", str(self.reference), "--cible", str(self.cible), "--json"],
                                  capture_output=True, text=True, timeout=10)
        self.assertEqual(resultat.returncode, 0, resultat.stderr)
        self.assertEqual(json.loads(resultat.stdout)["code"], 0)
        self.assertEqual(instantane(), avant)
        self.assertFalse(list(self.racine.rglob("__pycache__")))

    def test_liste_cli_sans_reference_ne_touche_pas_aux_dossiers(self):
        resultat = subprocess.run([sys.executable, "-B", str(SOURCE), "--composant", "postes", "--lister"],
                                  capture_output=True, text=True, timeout=10)
        self.assertEqual(resultat.returncode, 0, resultat.stderr)
        self.assertIn("poste/heartbeat.ps1 -> heartbeat.ps1", resultat.stdout)
