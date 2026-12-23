"""Garde de restauration : HTTP local et bases fictives, aucun site reel."""
from contextlib import contextmanager
import http.server
import io
import os
import sqlite3
import threading
import urllib.error
import zipfile
from unittest.mock import MagicMock, patch

from test_comptage import DonneesFictives
import sauvegarde


class RestaurationSante(DonneesFictives):
    @contextmanager
    def service(self, code, location=None):
        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                self.server.appels += 1
                self.send_response(code)
                self.send_header("Content-Length", "0")
                if location is not None:
                    self.send_header("Location", location)
                self.end_headers()

            def log_message(self, *args):
                pass
        serveur = http.server.HTTPServer(("127.0.0.1", 0), Handler)
        serveur.appels = 0
        fil = threading.Thread(target=serveur.serve_forever, kwargs={"poll_interval": 0.01})
        fil.start()
        try:
            with patch.dict(os.environ, {"OCC_BIND": "127.0.0.1", "OCC_PORT": str(serveur.server_port)}):
                yield serveur
        finally:
            serveur.shutdown()
            serveur.server_close()
            fil.join(timeout=3)
            self.assertFalse(fil.is_alive())

    def test_sante_503_est_un_collecteur_encore_actif(self):
        with self.service(503):
            self.assertTrue(sauvegarde.collecteur_repond())

    def test_autres_reponses_http_ne_permettent_pas_de_restaurer(self):
        for code in (200, 204, 403, 404, 500):
            with self.subTest(code=code), self.service(code):
                self.assertTrue(sauvegarde.collecteur_repond())

    def test_redirection_est_une_presence_sans_contacter_sa_destination(self):
        with self.service(200) as destination:
            url = "http://127.0.0.1:%d/ailleurs" % destination.server_port
            with self.service(302, url):
                self.assertTrue(sauvegarde.collecteur_repond())
            self.assertEqual(destination.appels, 0)

    def test_refus_503_avant_toute_lecture_archive_ou_modification(self):
        avant = self.base.read_bytes()
        with self.service(503), patch.object(sauvegarde.zipfile, "ZipFile") as archive, \
                patch.object(sauvegarde, "poser") as poser, \
                patch.object(sauvegarde, "reprendre_reglages") as reglages, \
                patch.object(sauvegarde.tempfile, "mkdtemp") as temporaire:
            for reprendre in (False, True):
                with self.assertRaisesRegex(RuntimeError, "arretez-le"):
                    sauvegarde.restaurer(str(self.dossier / "inexistante.zip"), str(self.base), reprendre)
            archive.assert_not_called()
            poser.assert_not_called()
            reglages.assert_not_called()
            temporaire.assert_not_called()
        self.assertEqual(self.base.read_bytes(), avant)
        self.assertFalse(list(self.dossier.glob("*.avant-restauration-*")))

    def test_reponse_normale_fermee_sans_lecture_du_corps(self):
        ouvreur = MagicMock()
        reponse = ouvreur.open.return_value
        reponse.read.side_effect = AssertionError("corps prive interdit")
        with patch.object(sauvegarde.urllib.request, "build_opener", return_value=ouvreur):
            self.assertTrue(sauvegarde.collecteur_repond())
        reponse.close.assert_called_once()
        reponse.read.assert_not_called()

    def test_erreur_de_fermeture_ne_nie_pas_la_reponse_recue(self):
        ouvreur = MagicMock()
        ouvreur.open.return_value.close.side_effect = OSError("fermeture fictive refusee")
        with patch.object(sauvegarde.urllib.request, "build_opener", return_value=ouvreur):
            self.assertTrue(sauvegarde.collecteur_repond())

    def test_reponse_erreur_fermee_sans_lecture_du_corps(self):
        class CorpsPrive(io.BytesIO):
            def read(self, *args):
                raise AssertionError("lecture de corps prive interdite")
        corps = CorpsPrive(b"FICTIF PRIVE")
        erreur = urllib.error.HTTPError("http://127.0.0.1/sante", 503, "FICTIF", {}, corps)
        ouvreur = MagicMock()
        ouvreur.open.side_effect = erreur
        with patch.object(sauvegarde.urllib.request, "build_opener", return_value=ouvreur):
            self.assertTrue(sauvegarde.collecteur_repond())
        self.assertTrue(corps.closed)

    def test_erreurs_de_transport_restant_sans_reponse(self):
        for erreur in (urllib.error.URLError("reseau fictif"), TimeoutError("delai fictif"),
                       ConnectionRefusedError("refus fictif")):
            with self.subTest(erreur=type(erreur).__name__):
                ouvreur = MagicMock()
                ouvreur.open.side_effect = erreur
                with patch.object(sauvegarde.urllib.request, "build_opener", return_value=ouvreur):
                    self.assertFalse(sauvegarde.collecteur_repond())

    def test_adresse_configuree_et_proxy_desactive_sont_conserves(self):
        for hote, attendu in (("0.0.0.0", "127.0.0.1"), ("::", "127.0.0.1"),
                              ("::1", "[::1]"), ("10.10.0.20", "10.10.0.20")):
            with self.subTest(hote=hote):
                ouvreur = MagicMock()
                with patch.dict(os.environ, {"OCC_BIND": hote, "OCC_PORT": "32123"}), \
                        patch.object(sauvegarde.urllib.request, "build_opener", return_value=ouvreur) as construire:
                    self.assertTrue(sauvegarde.collecteur_repond())
                ouvreur.open.assert_called_once_with("http://%s:32123/sante" % attendu, timeout=3)
                self.assertEqual(construire.call_args.args[0].proxies, {})

    def test_port_local_ferme_ne_repond_pas(self):
        serveur = http.server.HTTPServer(("127.0.0.1", 0), http.server.BaseHTTPRequestHandler)
        port = serveur.server_port
        serveur.server_close()
        with patch.dict(os.environ, {"OCC_BIND": "127.0.0.1", "OCC_PORT": str(port)}):
            self.assertFalse(sauvegarde.collecteur_repond())

    def test_restauration_base_fictive_collecteur_arrete_reste_possible(self):
        self.poste()
        self.conn.commit()
        self.conn.close()
        archive = self.dossier / "fictive.zip"
        with zipfile.ZipFile(archive, "w") as sortie:
            sortie.write(self.base, "occupation.sqlite")
        cible = self.dossier / "courante.sqlite"
        connexion = sqlite3.connect(cible)
        # La base courante doit elle aussi avoir un schema Chronos reconnu.
        import journal
        connexion.executescript(journal.SCHEMA)
        connexion.execute("INSERT INTO parc VALUES ('PC-ANCIEN','SalleFictive','2026-05-01','2026-05-01',1)")
        connexion.commit()
        connexion.close()
        with patch.object(sauvegarde, "collecteur_repond", return_value=False), \
                patch.object(sauvegarde, "DONNEES", str(self.dossier)), \
                patch.object(sauvegarde, "noter"):
            self.assertEqual(sauvegarde.restaurer(str(archive), str(cible)), 0)
        connexion = sqlite3.connect(cible)
        try:
            self.assertEqual(connexion.execute("SELECT poste FROM parc").fetchall(), [("PC-FICTIF",)])
        finally:
            connexion.close()
        self.assertEqual(len(list(self.dossier.glob("courante.sqlite.avant-restauration-*"))), 1)
        ancienne = next(self.dossier.glob("courante.sqlite.avant-restauration-*"))
        connexion = sqlite3.connect(ancienne)
        try:
            self.assertEqual(connexion.execute("SELECT poste FROM parc").fetchall(), [("PC-ANCIEN",)])
        finally:
            connexion.close()
