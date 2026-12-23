"""Refus POST : lire le corps borne avant de fermer, sans effet sur le parc."""
import io
import tracemalloc
import unittest
from email.message import Message
from unittest.mock import Mock, patch

from test_mapping import collecteur, POSTES, EXPORT


class RefusHTTP(unittest.TestCase):
    def handler(self, chemin, corps=b'{"poste":"PC-FICTIF","idle":5}',
                cle="fausse-cle", longueur=None):
        h = collecteur.Handler.__new__(collecteur.Handler)
        h.path = chemin
        h.headers = Message()
        h.headers["Content-Length"] = str(len(corps)) if longueur is None else longueur
        h.headers["X-Token"] = cle
        h.rfile = io.BytesIO(corps)
        h.connection = Mock()
        h.connection.gettimeout.return_value = 30
        h.close_connection = False
        h.reponses = []
        h._repondre = lambda code, charge: h.reponses.append((code, charge, h.rfile.tell()))
        return h

    def test_refus_lisent_le_corps_avant_la_reponse(self):
        for chemin, cle_mapping, attendu in (("/mapping", EXPORT, 403),
                                               ("/mapping", "", 503),
                                               ("/occupation", EXPORT, 403),
                                               ("/inconnu", EXPORT, 403)):
            with self.subTest(chemin=chemin, attendu=attendu):
                h = self.handler(chemin)
                with patch.multiple(collecteur, TOKEN=POSTES, TOKEN_MAPPING=cle_mapping):
                    h.do_POST()
                self.assertEqual(h.reponses[0][0], attendu)
                self.assertEqual(h.reponses[0][2], len(h.rfile.getvalue()))

    def test_json_invalide_ne_change_pas_un_refus_d_authentification(self):
        h = self.handler("/mapping", corps=b'pas du json')
        with patch.multiple(collecteur, TOKEN=POSTES, TOKEN_MAPPING=EXPORT):
            h.do_POST()
        self.assertEqual(h.reponses, [(403, {"erreur": "token"}, 11)])

    def test_refus_mapping_vide_le_corps_sans_le_garder_en_memoire(self):
        class Flux:
            # Produire les octets a la demande : le flux ne les garde pas non plus.
            def __init__(self, total):
                self.reste, self.lu = total, 0

            def read1(self, nombre):
                nombre = min(nombre, self.reste)
                self.reste -= nombre
                self.lu += nombre
                return b"x" * nombre

            def tell(self):
                return self.lu

        for cle_mapping, attendu in ((EXPORT, 403), ("", 503)):
            with self.subTest(attendu=attendu):
                h = self.handler("/mapping", corps=b"", longueur="4000000")
                h.rfile = Flux(4000000)
                tracemalloc.start()
                try:
                    with patch.multiple(collecteur, TOKEN=POSTES,
                                        TOKEN_MAPPING=cle_mapping):
                        h.do_POST()
                    _, pic = tracemalloc.get_traced_memory()
                finally:
                    tracemalloc.stop()
                self.assertEqual(h.reponses[0][:2],
                                 (attendu, {"erreur": "token" if attendu == 403
                                            else "mapping_inactif"}))
                self.assertEqual(h.rfile.lu, 4000000)
                self.assertLess(pic, 1000000,
                                "le refus ne doit pas garder les 4 Mo du corps")

    def test_tailles_limites_lues_mais_depassement_non_lu(self):
        for chemin, maximum in (("/occupation", 1024), ("/mapping", 4000000)):
            with self.subTest(chemin=chemin):
                h = self.handler(chemin, corps=b"x" * maximum)
                with patch.multiple(collecteur, TOKEN=POSTES, TOKEN_MAPPING=EXPORT):
                    h.do_POST()
                self.assertEqual(h.reponses[0][0], 403)
                self.assertEqual(h.reponses[0][2], maximum)
                h = self.handler(chemin, longueur=str(maximum + 1))
                h.do_POST()
                self.assertEqual(h.reponses, [(413, {"erreur": "corps"}, 0)])
                self.assertTrue(h.close_connection)

    def test_longueur_invalide_ne_lit_rien_et_ferme(self):
        for longueur in ("-1", "pas-un-nombre", "+30", "3_0", "\u0663\u0660"):
            h = self.handler("/mapping", longueur=longueur)
            h.do_POST()
            self.assertEqual(h.reponses, [(400, {"erreur": "corps"}, 0)])
            self.assertTrue(h.close_connection)

    def test_corps_incomplet_ne_devient_pas_un_refus_de_cle(self):
        h = self.handler("/mapping", corps=b"x", longueur="2")
        h.do_POST()
        self.assertEqual(h.reponses, [(400, {"erreur": "corps"}, 1)])
        self.assertTrue(h.close_connection)

    def test_delai_global_expire_avant_lecture(self):
        h = self.handler("/mapping")
        with patch.object(collecteur.time, "monotonic", side_effect=[0, 31]):
            h.do_POST()
        self.assertEqual(h.reponses, [(408, {"erreur": "corps"}, 0)])
        self.assertTrue(h.close_connection)
        h.connection.settimeout.assert_called_with(30)

    def test_lecture_fragmentee_et_delai_restaure(self):
        class Lent(io.BytesIO):
            def read1(self, n):
                return super().read1(min(n, 3))
        h = self.handler("/mapping")
        corps = h.rfile.getvalue()
        h.rfile = Lent(corps)
        with patch.multiple(collecteur, TOKEN=POSTES, TOKEN_MAPPING=EXPORT):
            h.do_POST()
        self.assertEqual(h.reponses, [(403, {"erreur": "token"}, len(corps))])
        self.assertGreater(h.connection.settimeout.call_count, 2)
        h.connection.settimeout.assert_called_with(30)

    def test_timeout_socket_devient_408(self):
        h = self.handler("/mapping")
        h.rfile = Mock()
        h.rfile.read1.side_effect = TimeoutError()
        h.rfile.tell.return_value = 0
        h.do_POST()
        self.assertEqual(h.reponses, [(408, {"erreur": "corps"}, 0)])
        self.assertTrue(h.close_connection)

    def test_cadrage_ambigu_refuse_sans_lecture(self):
        for nom, valeur in (("Content-Length", "30"), ("Transfer-Encoding", "chunked")):
            h = self.handler("/mapping")
            h.headers[nom] = valeur
            h.do_POST()
            self.assertEqual(h.reponses, [(400, {"erreur": "corps"}, 0)])
            self.assertTrue(h.close_connection)

    def test_json_invalide_avec_cle_valide_reste_400(self):
        h = self.handler("/mapping", corps=b"pas du json", cle=EXPORT)
        with patch.multiple(collecteur, TOKEN=POSTES, TOKEN_MAPPING=EXPORT):
            h.do_POST()
        self.assertEqual(h.reponses, [(400, {"erreur": "json"}, 11)])


if __name__ == "__main__":
    unittest.main(verbosity=2)
