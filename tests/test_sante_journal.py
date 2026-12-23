"""Sante du stockage : SQLite temporaire et HTTP sur boucle locale."""
from contextlib import closing, contextmanager
from datetime import datetime
import http.client
import json
import io
import os
import sqlite3
import subprocess
import sys
import threading
import urllib.error
from unittest.mock import patch

from test_comptage import DonneesFictives
from test_battements import ServeurEssai, collecteur
from test_journal_durable import ConnexionObservee
import journal
import veille


class SanteJournal(DonneesFictives):
    instant = datetime(2026, 5, 4, 10, 0).timestamp()

    def test_panne_sqlite_reelle_degrade_sante_http_puis_commit_retablit(self):
        with self.journal_ouvert() as j:
            j._conn.execute("PRAGMA busy_timeout=20")
            j.noter_activite("PC-FICTIF", "SalleFictive", self.instant)
            with closing(sqlite3.connect(j.chemin)) as autre:
                autre.execute("BEGIN IMMEDIATE")
                with self.assertRaises(sqlite3.OperationalError):
                    j.ecrire()
                code, sante = self.appeler(j)
                self.assertEqual(code, 503)
                self.assertEqual(sante, {"statut": "degrade", "journal": "erreur_ecriture",
                                         "postes_mappes": 1, "battements": 0})
                autre.rollback()
            j.ecrire()
            self.assertEqual(self.appeler(j), (200, {"statut": "ok", "journal": "ok",
                                                    "postes_mappes": 1, "battements": 0}))

    @contextmanager
    def serveur_local(self, stockage):
        with patch.multiple(collecteur, _journal=stockage,
                            _mapping={"PC-FICTIF": "SalleFictive"}, _battements={}):
            serveur = ServeurEssai()
            fil = threading.Thread(target=serveur.serve_forever, kwargs={"poll_interval": 0.01})
            fil.start()
            try:
                yield serveur.server_port
            finally:
                serveur.shutdown()
                serveur.server_close()
                fil.join(timeout=3)
                self.assertFalse(fil.is_alive())

    def appeler(self, stockage):
        with self.serveur_local(stockage) as port:
            client = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
            try:
                client.request("GET", "/sante", headers={"Connection": "close"})
                reponse = client.getresponse()
                return reponse.status, json.loads(reponse.read())
            finally:
                client.close()

    def test_sante_initiale_et_journal_desactive_restent_compatibles(self):
        with self.journal_ouvert() as j:
            self.assertEqual(self.appeler(j), (200, {"statut": "ok", "journal": "ok",
                                                    "postes_mappes": 1, "battements": 0}))
        self.assertEqual(self.appeler(None), (200, {"statut": "ok", "journal": "desactive",
                                                  "postes_mappes": 1, "battements": 0}))

    def test_transitions_journalisees_une_fois_sans_detail_sqlite(self):
        refuser = [True]
        def intercepter(connexion, sql, valeurs):
            if refuser[0]:
                raise sqlite3.OperationalError("DETAIL-PRIVE-FICTIF")
            return connexion.executemany(sql, valeurs)
        with self.journal_ouvert() as j, self.assertLogs("journal", level="INFO") as traces:
            j._conn = ConnexionObservee(j._conn, intercepter)
            j.noter_activite("PC-FICTIF", "SalleFictive", self.instant)
            for _ in range(2):
                with self.assertRaises(sqlite3.OperationalError):
                    j.ecrire()
                self.assertEqual(j.sante(), "erreur_ecriture")
            # Un battement recu n'est pas une preuve d'ecriture retablie.
            self.assertFalse(j.noter_activite("PC-FICTIF", "SalleFictive", self.instant))
            self.assertEqual(j.sante(), "erreur_ecriture")
            refuser[0] = False
            j.ecrire()
            self.assertEqual(j.sante(), "ok")
        self.assertEqual(len(traces.records), 2)
        self.assertEqual([r.levelname for r in traces.records], ["ERROR", "INFO"])
        texte = "\n".join(traces.output)
        for interdit in ("DETAIL-PRIVE-FICTIF", "PC-FICTIF", "SalleFictive", j.chemin):
            self.assertNotIn(interdit, texte)

    def test_un_tour_sans_travail_ne_fait_pas_de_test_disque(self):
        with self.journal_ouvert() as j:
            # La sante observe les ecritures, ce n'est pas une sonde active.
            with patch.object(j, "_conn") as connexion:
                self.assertEqual(j.ecrire(), 0)
                self.assertEqual(j.sante(), "ok")
                self.assertEqual(connexion.mock_calls, [])

    def test_fil_periodique_signale_la_panne_et_le_retablissement(self):
        panne, retabli = threading.Event(), threading.Event()
        j = journal.Journal(str(self.dossier / "periodique.sqlite"), periode_ecriture=0.01)
        j._conn.execute("PRAGMA busy_timeout=20")
        signaler = j._signaler_ecriture
        def observer(echec):
            signaler(echec)
            (panne if echec else retabli).set()
        try:
            with patch.object(j, "_signaler_ecriture", side_effect=observer):
                with closing(sqlite3.connect(j.chemin)) as autre:
                    autre.execute("BEGIN IMMEDIATE")
                    j.noter_activite("PC-FICTIF", "SalleFictive", self.instant)
                    self.assertTrue(panne.wait(3))
                    self.assertEqual(j.sante(), "erreur_ecriture")
                    autre.rollback()
                self.assertTrue(retabli.wait(3))
                self.assertEqual(j.sante(), "ok")
        finally:
            j.fermer()

    def test_veille_lit_le_503_local_sans_envoi_et_reconnait_le_retablissement(self):
        with self.journal_ouvert() as j:
            j._conn.execute("PRAGMA query_only=ON")
            j.noter_activite("PC-FICTIF", "SalleFictive", self.instant)
            with self.assertRaises(sqlite3.OperationalError):
                j.ecrire()
            try:
                with self.serveur_local(j) as port, patch.dict(os.environ, {"OCC_PORT": str(port)}):
                    probleme = veille.diagnostic(datetime(2026, 5, 4, 8))
                    self.assertIn("journal SQLite", probleme)
                    self.assertIn("mémoire", probleme)
                    self.assertNotIn(j.chemin, probleme)
                    j._conn.execute("PRAGMA query_only=OFF")
                    j.ecrire()
                    self.assertIsNone(veille.diagnostic(datetime(2026, 5, 4, 8)))
            finally:
                j._conn.execute("PRAGMA query_only=OFF")

    def test_veille_refuse_un_503_malforme_sans_en_reprendre_le_contenu(self):
        for corps, code in [(b"DETAIL-PRIVE-FICTIF", 503), (b"[]", 503),
                            (b'{"journal":"autre"}', 503), (b"DETAIL-PRIVE-FICTIF", 500)]:
            with self.subTest(corps=corps, code=code):
                erreur = urllib.error.HTTPError("http://127.0.0.1/sante", code,
                                               "DETAIL-PRIVE-FICTIF", {}, io.BytesIO(corps))
                with patch.object(veille, "lire_json", side_effect=erreur):
                    probleme = veille.diagnostic()
                self.assertIn(str(code), probleme)
                self.assertNotIn("DETAIL-PRIVE-FICTIF", probleme)
                self.assertTrue(erreur.closed)

    def test_echec_final_ferme_la_connexion_et_signale_le_tampon_non_enregistre(self):
        j = journal.Journal(str(self.dossier / "final.sqlite"), periode_ecriture=3600)
        j.noter_activite("PC-FICTIF", "SalleFictive", self.instant)
        j._conn.execute("PRAGMA query_only=ON")
        with self.assertLogs("journal", level="ERROR") as traces:
            with self.assertRaisesRegex(RuntimeError, "tampon non enregistre"):
                j.fermer()
        self.assertFalse(j._fil.is_alive())
        with self.assertRaises(sqlite3.ProgrammingError):
            j._conn.execute("SELECT 1")
        self.assertIn("ecriture finale impossible", traces.output[-1])

    def test_echec_final_dans_un_processus_retourne_un_code_non_nul(self):
        configuration = self.dossier / "vide.env"
        configuration.write_text("", encoding="ascii")
        environnement = dict(os.environ, OCC_CONFIG=str(configuration),
                             ProgramData=str(self.dossier / "programdata"))
        code = ("import sys; sys.path.insert(0,sys.argv[1]); from journal import Journal; "
                "j=Journal(sys.argv[2],periode_ecriture=3600); "
                "j.noter_activite(sys.argv[4],sys.argv[5],float(sys.argv[3])); "
                "j._conn.execute('PRAGMA query_only=ON'); j.fermer()")
        resultat = subprocess.run([sys.executable, "-B", "-c", code,
                                   os.path.dirname(journal.__file__),
                                   str(self.dossier / "processus.sqlite"), str(self.instant),
                                   "PC-FICTIF", "SalleFictive"],
                                  env=environnement, capture_output=True, text=True, timeout=10)
        self.assertNotEqual(resultat.returncode, 0)
        self.assertIn("tampon non enregistre", resultat.stderr)
        self.assertNotIn("readonly", resultat.stderr)
        self.assertNotIn("PC-FICTIF", resultat.stderr)
        self.assertNotIn(str(self.dossier), resultat.stderr)
