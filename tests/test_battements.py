"""Battements HTTP sur boucle locale, sans configuration ni base de site."""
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


_temp = tempfile.TemporaryDirectory(prefix="chronos-battements-")
atexit.register(_temp.cleanup)
_racine = Path(_temp.name)
(_racine / "vide.env").write_text("", encoding="ascii")
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "serveur"))
with patch.dict(os.environ, {
    "OCC_CONFIG": str(_racine / "vide.env"),
    "OCC_JOURNAL_TEXTE": "",
    "OCC_BASE": "",
    "OCC_MAPPING_FICHIER": str(_racine / "mapping.json"),
    "OCC_TOKEN": "jeton-essai-battements",
}):
    import collecteur


class ServeurEssai(collecteur.Serveur):
    def __init__(self):
        self.termine = threading.Event()
        super().__init__(("127.0.0.1", 0), collecteur.Handler)

    def process_request_thread(self, request, client_address):
        try:
            super().process_request_thread(request, client_address)
        finally:
            # La reception du corps ne garantit pas la fin du gestionnaire.
            self.termine.set()


class Battements(unittest.TestCase):
    def setUp(self):
        self.journal = Mock()
        self.reglages = patch.multiple(
            collecteur, TOKEN="jeton-essai-battements", _journal=self.journal,
            _mapping={"PC-ESSAI": "Salle essai"},
            _battements={"PC-ESSAI": (0, 42, False, False)},
            _plein_ecran_depuis={"PC-ESSAI": 0})
        self.reglages.start()
        self.addCleanup(self.reglages.stop)
        self.serveur = ServeurEssai()
        self.fil = threading.Thread(
            target=self.serveur.serve_forever, kwargs={"poll_interval": 0.01})
        self.fil.start()
        self.addCleanup(self.arreter)

    def arreter(self):
        self.serveur.shutdown()
        self.serveur.server_close()
        self.fil.join(timeout=5)
        self.assertFalse(self.fil.is_alive(), "Serveur d'essai encore actif")

    def appeler(self, valeur):
        # Corps brut : 1e309 est du JSON valide, contrairement au mot Infinity.
        corps = ('{"poste":"PC-ESSAI","idle":' + valeur + '}').encode("ascii")
        client = http.client.HTTPConnection(
            "127.0.0.1", self.serveur.server_port, timeout=5)
        self.serveur.termine.clear()
        erreurs = io.StringIO()
        code, reponse = None, b""
        with contextlib.redirect_stderr(erreurs):
            try:
                client.request("POST", "/occupation", body=corps, headers={
                    "X-Token": "jeton-essai-battements",
                    "Content-Type": "application/json", "Connection": "close"})
                try:
                    resultat = client.getresponse()
                    code, reponse = resultat.status, resultat.read()
                except http.client.RemoteDisconnected:
                    pass  # Le code non corrige ferme sans reponse : assertion plus bas.
            finally:
                client.close()
                self.assertTrue(self.serveur.termine.wait(timeout=5),
                                "Gestionnaire HTTP encore actif")
        return code, reponse, erreurs.getvalue()

    def test_debordement_refuse_sans_trace_et_sans_modifier_le_poste(self):
        avant = dict(collecteur._battements)
        serie = dict(collecteur._plein_ecran_depuis)
        for valeur in ("1e309", "-1e309", "Infinity", "-Infinity"):
            with self.subTest(valeur=valeur):
                code, reponse, erreurs = self.appeler(valeur)
                self.assertEqual(erreurs, "", "Trace du serveur sur stderr")
                self.assertEqual(code, 400)
                self.assertEqual(json.loads(reponse), {"erreur": "idle"})
                self.assertEqual(collecteur._battements, avant)
                self.assertEqual(collecteur._plein_ecran_depuis, serie)
                self.assertEqual(self.journal.mock_calls, [])
        # Une requete refusee ne doit pas empecher la suivante d'etre traitee.
        code, reponse, erreurs = self.appeler("42")
        self.assertEqual((code, json.loads(reponse), erreurs), (200, {"ok": True}, ""))
        self.journal.noter_activite.assert_called_once_with("PC-ESSAI", "Salle essai")

    def test_battement_valide_compte_et_ne_journalise_pas_l_ip(self):
        code, reponse, erreurs = self.appeler("42")
        self.assertEqual((code, json.loads(reponse), erreurs), (200, {"ok": True}, ""))
        self.assertEqual(collecteur._battements["PC-ESSAI"][1:], (42, False, False))
        self.journal.noter_signal.assert_called_once_with("PC-ESSAI")
        self.journal.noter_activite.assert_called_once_with("PC-ESSAI", "Salle essai")
        self.journal.noter_plein_ecran.assert_not_called()

    def test_grand_nombre_fini_reste_borne_et_ne_compte_pas(self):
        for valeur in ("1e308", "1" + "0" * 400):
            with self.subTest(valeur=valeur):
                code, reponse, erreurs = self.appeler(valeur)
                self.assertEqual((code, json.loads(reponse), erreurs),
                                 (200, {"ok": True}, ""))
                self.assertEqual(collecteur._battements["PC-ESSAI"][1], 10000000)
                self.journal.noter_activite.assert_not_called()


if __name__ == "__main__":
    unittest.main(verbosity=2)
