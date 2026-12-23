"""Authentification d'export : vrai HTTP, fichiers et parc fictifs."""
import atexit
import contextlib
import http.client
import io
import json
import os
from pathlib import Path
import sys
import tempfile
import threading
import unittest
from unittest.mock import Mock, patch

_import_temp = tempfile.TemporaryDirectory(prefix="chronos-mapping-import-")
atexit.register(_import_temp.cleanup)
_config = Path(_import_temp.name) / "vide.env"
_config.write_text("", encoding="ascii")
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "serveur"))
with patch.dict(os.environ, {"OCC_CONFIG": str(_config), "OCC_BASE": "",
                            "OCC_JOURNAL_TEXTE": ""}):
    import collecteur

POSTES = "jeton-postes-fictif-0123456789"
EXPORT = "cle-export-fictive-0123456789abcdef"


class ServeurEssai(collecteur.Serveur):
    def __init__(self):
        self.termine = threading.Event()
        super().__init__(("127.0.0.1", 0), collecteur.Handler)

    def process_request_thread(self, request, client_address):
        try:
            super().process_request_thread(request, client_address)
        finally:
            self.termine.set()


class MappingPrive(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="chronos-mapping-http-")
        self.addCleanup(self.temp.cleanup)
        self.fichier = Path(self.temp.name) / "mapping.json"
        self.ancien = {"PC-LEGITIME": "Salle legitime"}
        self.fichier.write_text(json.dumps(self.ancien), encoding="utf-8")
        self.journal = Mock()
        reglages = patch.multiple(collecteur, TOKEN=POSTES, TOKEN_MAPPING=EXPORT,
                                  MAPPING_FICHIER=str(self.fichier),
                                  _mapping=dict(self.ancien), _journal=self.journal,
                                  _battements={}, _plein_ecran_depuis={})
        reglages.start()
        self.addCleanup(reglages.stop)
        self.serveur = ServeurEssai()
        self.fil = threading.Thread(target=self.serveur.serve_forever,
                                    kwargs={"poll_interval": 0.01})
        self.fil.start()
        self.addCleanup(self.arreter)

    def arreter(self):
        self.serveur.shutdown()
        self.serveur.server_close()
        self.fil.join(timeout=5)
        self.assertFalse(self.fil.is_alive())

    def appeler(self, chemin, corps, cle):
        client = http.client.HTTPConnection("127.0.0.1", self.serveur.server_port, timeout=5)
        entetes = {"Connection": "close", "Content-Type": "application/json"}
        if cle is not None:
            entetes["X-Token"] = cle
        self.serveur.termine.clear()
        erreurs = io.StringIO()
        with contextlib.redirect_stderr(erreurs):
            try:
                client.request("POST", chemin, body=json.dumps(corps).encode(), headers=entetes)
                reponse = client.getresponse()
                resultat = reponse.status, json.loads(reponse.read())
            finally:
                client.close()
                self.assertTrue(self.serveur.termine.wait(timeout=5))
        self.assertEqual(erreurs.getvalue(), "")
        return resultat

    def verifier_parc_intact(self):
        self.assertEqual(collecteur._mapping, self.ancien)
        self.assertEqual(json.loads(self.fichier.read_text(encoding="utf-8")), self.ancien)
        self.assertEqual(self.journal.mock_calls, [])

    def test_jeton_postes_absent_et_faux_refuses_sans_effet(self):
        for cle in (POSTES, None, "", "fausse-cle", "\u00e9" * 32):
            with self.subTest(cle=cle):
                self.assertEqual(self.appeler("/mapping", {"PC-FAUX": "Fausse salle"}, cle),
                                 (403, {"erreur": "token"}))
                self.verifier_parc_intact()

    def test_cle_absente_invalide_ou_identique_ferme_mapping(self):
        for cle in ("", "court", POSTES, "\u00e9" * 32):
            with self.subTest(configuration=cle), patch.object(collecteur, "TOKEN_MAPPING", cle):
                for jeton in (POSTES, EXPORT, cle):
                    self.assertEqual(self.appeler("/mapping", {"PC-FAUX": "Salle"}, jeton),
                                     (503, {"erreur": "mapping_inactif"}))
                self.verifier_parc_intact()

    def test_cle_export_met_a_jour_memoire_disque_et_inventaire(self):
        attendu = {"PC-NOUVEAU": "Salle exportee"}
        self.assertEqual(self.appeler("/mapping", attendu, EXPORT), (200, {"ok": True, "postes": 1}))
        self.assertEqual(collecteur._mapping, attendu)
        self.assertEqual(json.loads(self.fichier.read_text(encoding="utf-8")), attendu)
        self.journal.maj_parc.assert_called_once_with(attendu)

    def test_cle_export_ne_permet_pas_les_battements(self):
        self.assertEqual(self.appeler("/occupation", {"poste": "PC-LEGITIME", "idle": 5}, EXPORT),
                         (403, {"erreur": "token"}))
        self.assertEqual(collecteur._battements, {})
        self.verifier_parc_intact()

    def test_battements_restent_disponibles_sans_cle_export(self):
        with patch.object(collecteur, "TOKEN_MAPPING", ""):
            self.assertEqual(self.appeler("/occupation", {"poste": "PC-LEGITIME", "idle": 5}, POSTES),
                             (200, {"ok": True}))
        self.journal.noter_activite.assert_called_once_with("PC-LEGITIME", "Salle legitime")

    def test_relecture_disque_ne_redate_pas_l_inventaire_sans_cle_export(self):
        with patch.object(collecteur, "TOKEN_MAPPING", ""):
            collecteur.charger_mapping_disque()
        self.verifier_parc_intact()

    def test_refus_repetes_rendent_le_statut_sans_couper_la_reponse(self):
        # De vraies sockets bouclees, sans masquer une coupure par un retry.
        for passage in range(30):
            with self.subTest(passage=passage):
                self.assertEqual(self.appeler("/mapping", {"PC-FAUX": "Salle"}, "fausse-cle")[0], 403)
                with patch.object(collecteur, "TOKEN_MAPPING", ""):
                    self.assertEqual(self.appeler("/mapping", {"PC-FAUX": "Salle"}, EXPORT)[0], 503)
        self.verifier_parc_intact()

    def test_requete_apres_un_refus_sur_la_meme_connexion(self):
        client = http.client.HTTPConnection("127.0.0.1", self.serveur.server_port, timeout=5)
        corps = json.dumps({"PC-NOUVEAU": "Salle exportee"}).encode()
        self.serveur.termine.clear()
        try:
            client.request("POST", "/mapping", body=corps, headers={"X-Token": "fausse-cle"})
            reponse = client.getresponse()
            self.assertEqual((reponse.status, json.loads(reponse.read())), (403, {"erreur": "token"}))
            self.verifier_parc_intact()
            # Le corps precedent ne doit pas devenir une fausse requete HTTP.
            client.request("POST", "/mapping", body=corps, headers={"X-Token": EXPORT})
            reponse = client.getresponse()
            self.assertEqual((reponse.status, json.loads(reponse.read())), (200, {"ok": True, "postes": 1}))
        finally:
            client.close()
            self.assertTrue(self.serveur.termine.wait(timeout=5))


if __name__ == "__main__":
    unittest.main(verbosity=2)
