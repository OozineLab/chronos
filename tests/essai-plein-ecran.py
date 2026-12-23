#!/usr/bin/env python3
"""
Essai de la regle du plein ecran, sans la production : comptage dans le
collecteur, date de debut dans le journal, phrases du rapport.

    python tests/essai-plein-ecran.py

Bibliotheque standard uniquement. Ne touche ni a %ProgramData%\\Chronos, ni a un
collecteur en service : les reglages sont poses AVANT l'import. La detection sur
le poste, elle, se verifie avec outils/sonde-plein-ecran.ps1.
"""

import os
import shutil
import sqlite3
import sys
import tempfile
import unittest
from datetime import date, datetime

RACINE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TMP = tempfile.mkdtemp(prefix="chronos-essai-")
# Un fichier vide plutot qu'aucun : sans OCC_CONFIG, configuration.py lirait le
# vrai chronos.env d'une machine ou Chronos est installe.
CONFIG_FICTIVE = os.path.join(TMP, "configuration-vide.env")
with open(CONFIG_FICTIVE, "w", encoding="ascii"):
    pass
os.environ.update(OCC_CONFIG=CONFIG_FICTIVE, OCC_JOURNAL_TEXTE="",
                  OCC_TOKEN="jeton-essai", OCC_BASE="", OCC_PORT="0", OCC_BIND="127.0.0.1",
                  OCC_MAPPING_FICHIER=os.path.join(TMP, "mapping.json"),
                  OCC_VIDEO_MAX="10800", OCC_IDLE_ACTIF="600", OCC_TTL="900")
sys.path.insert(0, os.path.join(RACINE, "serveur"))

import collecteur  # noqa: E402
import configuration  # noqa: E402
import rapport  # noqa: E402
from calendrier import Calendrier  # noqa: E402
from journal import Journal  # noqa: E402

CALENDRIER = os.path.join(RACINE, "exemple", "calendrier-demo-2025-2026.json")
HEURE = 3600


def tearDownModule():
    shutil.rmtree(TMP, ignore_errors=True)


class Comptage(unittest.TestCase):
    """retenir_plein_ecran : la serie d'un poste, battement apres battement."""

    def setUp(self):
        collecteur._plein_ecran_depuis.clear()
        collecteur._battements.clear()
        self.ancien_max = collecteur.VIDEO_MAX

    def tearDown(self):
        collecteur.VIDEO_MAX = self.ancien_max

    def battement(self, t, inactivite, plein_ecran, verrouille=False):
        """Comme do_POST : met la serie a jour, dit si le poste compte."""
        retenu = collecteur.retenir_plein_ecran("P", inactivite, verrouille, plein_ecran, t)
        collecteur._battements["P"] = (t, inactivite, verrouille, retenu)
        return collecteur.activite_reelle(inactivite, verrouille, retenu)

    def test_action_recente_compte_sans_plein_ecran(self):
        self.assertTrue(self.battement(0, 30, False))

    def test_inactif_sans_plein_ecran_ne_compte_pas(self):
        self.assertFalse(self.battement(0, 601, False))

    def test_poste_sans_le_champ_garde_l_ancien_comportement(self):
        # do_POST lit donnees.get("plein_ecran", False) : un ancien battement vaut non.
        self.assertFalse(self.battement(0, 601, bool({}.get("plein_ecran", False))))

    def diffuser(self, debut, fin, inactif_depuis=-601):
        """Battements toutes les 5 minutes, en plein ecran, sans action. Tous comptent."""
        for t in range(debut, fin + 1, 300):
            self.assertTrue(self.battement(t, t - inactif_depuis, True), f"t={t}")

    def test_plein_ecran_inactif_compte_jusqu_a_la_limite(self):
        self.diffuser(0, 3 * HEURE)
        t = 3 * HEURE + 300
        self.assertFalse(self.battement(t, t + 601, True), "au-dela de la limite")

    def test_une_action_remet_la_serie_a_zero(self):
        self.diffuser(0, 2 * HEURE)
        action = 2 * HEURE + 300
        self.assertTrue(self.battement(action, 10, True), "action recente")
        self.diffuser(action + 900, action + 900 + 3 * HEURE, inactif_depuis=action)
        t = action + 900 + 3 * HEURE + 300
        self.assertFalse(self.battement(t, t - action, True), "nouvelle limite")

    def test_le_verrouillage_ne_compte_pas_et_remet_a_zero(self):
        self.diffuser(0, HEURE)
        t = HEURE + 300
        self.assertFalse(self.battement(t, t + 601, True, verrouille=True))
        self.assertNotIn("P", collecteur._plein_ecran_depuis)

    def test_la_fin_du_plein_ecran_remet_a_zero(self):
        self.diffuser(0, HEURE)
        t = HEURE + 300
        self.assertFalse(self.battement(t, t + 601, False))
        self.assertNotIn("P", collecteur._plein_ecran_depuis)
        self.assertTrue(self.battement(t + 300, t + 901, True))
        self.assertEqual(collecteur._plein_ecran_depuis["P"], t + 300, "nouvelle serie")

    def test_un_silence_plus_long_que_le_ttl_remet_a_zero(self):
        self.diffuser(0, 2 * HEURE)
        t = 2 * HEURE + collecteur.TTL + 1
        self.assertTrue(self.battement(t, t + 601, True))
        self.assertEqual(collecteur._plein_ecran_depuis["P"], t, "le poste s'est tu : nouvelle serie")

    def test_un_silence_dans_le_ttl_ne_remet_pas_a_zero(self):
        self.diffuser(0, HEURE)
        t = HEURE + collecteur.TTL
        self.assertTrue(self.battement(t, t + 601, True))
        self.assertEqual(collecteur._plein_ecran_depuis["P"], 0)

    def test_zero_desactive_la_regle(self):
        collecteur.VIDEO_MAX = 0
        self.assertFalse(self.battement(0, 601, True))


class DateDeDebut(unittest.TestCase):
    def setUp(self):
        self.base = os.path.join(tempfile.mkdtemp(dir=TMP), "essai.sqlite")

    def lire(self):
        conn = sqlite3.connect(self.base)
        try:
            return [ligne[0] for ligne in conn.execute("SELECT jour FROM plein_ecran_debut")]
        finally:
            conn.close()

    def test_le_premier_jour_est_retenu_et_jamais_ecrase(self):
        j = Journal(self.base, periode_ecriture=3600)
        j.noter_plein_ecran(datetime(2026, 3, 2, 10).timestamp())
        j.noter_plein_ecran(datetime(2026, 3, 3, 10).timestamp())
        j.ecrire()
        j.fermer()
        self.assertEqual(self.lire(), ["2026-03-02"])

        # Apres un redemarrage du collecteur non plus.
        j = Journal(self.base, periode_ecriture=3600)
        j.noter_plein_ecran(datetime(2026, 3, 9, 10).timestamp())
        j.fermer()
        self.assertEqual(self.lire(), ["2026-03-02"])

    def test_rien_d_ecrit_sans_plein_ecran(self):
        j = Journal(self.base, periode_ecriture=3600)
        j.fermer()
        self.assertEqual(self.lire(), [])

    def test_une_ecriture_ratee_est_retentee(self):
        j = Journal(self.base, periode_ecriture=3600)
        j.noter_plein_ecran(datetime(2026, 3, 2, 10).timestamp())
        conn = sqlite3.connect(self.base)
        conn.execute("BEGIN EXCLUSIVE")
        j._conn.execute("PRAGMA busy_timeout=50")
        with self.assertRaises(sqlite3.Error):
            j.ecrire()
        conn.rollback()
        conn.close()
        j.ecrire()
        j.fermer()
        self.assertEqual(self.lire(), ["2026-03-02"])


class Rapport(unittest.TestCase):
    """Les phrases du rapport, sur une petite base reelle."""

    def setUp(self):
        self.ancien_max = configuration.VIDEO_MAX
        self.base = os.path.join(tempfile.mkdtemp(dir=TMP), "essai.sqlite")
        j = Journal(self.base, periode_ecriture=3600)
        j.maj_parc({"PC-1": "Salle 1"}, date(2025, 9, 1))
        j.noter_activite("PC-1", "Salle 1", datetime(2025, 9, 2, 10).timestamp())
        j.ecrire()
        j.fermer()

    def tearDown(self):
        configuration.VIDEO_MAX = self.ancien_max

    def rendre(self, debut, du=date(2025, 9, 1), au=date(2025, 12, 19), retirer_table=False):
        conn = sqlite3.connect(self.base)
        if retirer_table:
            # Une ancienne base n'etait pas encore numerotee.
            conn.execute("PRAGMA user_version=0")
            conn.execute("DROP TABLE plein_ecran_debut")
        elif debut:
            conn.execute("INSERT OR IGNORE INTO plein_ecran_debut VALUES (?)", (debut,))
        conn.commit()
        conn.close()
        cal = Calendrier(CALENDRIER)
        donnees = rapport.collecter(self.base, cal, du, au, 480, 0, True)
        return rapport.rendre_html(donnees, rapport.par_salle(donnees["lignes"], 480), cal)

    def test_periode_a_cheval_la_regle_et_la_date_sont_dites(self):
        page = self.rendre("2025-11-03")
        self.assertIn("pendant 3 heures au plus", page)
        self.assertIn("compté que depuis le 03/11/2025", page)

    def test_periode_apres_le_debut_la_regle_sans_la_date(self):
        page = self.rendre("2025-11-03", du=date(2025, 11, 3))
        self.assertIn("pendant 3 heures au plus", page)
        self.assertNotIn("compté que depuis", page)

    def test_periode_avant_le_debut_pas_un_mot(self):
        page = self.rendre("2025-11-03", au=date(2025, 10, 10))
        self.assertNotIn("plein écran", page)

    def test_regle_jamais_utilisee_pas_un_mot(self):
        self.assertNotIn("plein écran", self.rendre(None))

    def test_base_anterieure_sans_la_table(self):
        self.assertNotIn("plein écran", self.rendre(None, retirer_table=True))

    def test_regle_desactivee_pas_un_mot(self):
        configuration.VIDEO_MAX = 0
        self.assertNotIn("plein écran", self.rendre("2025-11-03"))

    def test_la_duree_ecrite_est_la_duree_reglee(self):
        configuration.VIDEO_MAX = 5400
        page = self.rendre("2025-11-03")
        self.assertIn("pendant 90 minutes au plus", page)
        self.assertNotIn("3 heures", page)

    def test_durees_lisibles(self):
        attendu = {3600: "1 heure", 7200: "2 heures", 10800: "3 heures", 5400: "90 minutes",
                   60: "1 minute", 30: "1 minute"}
        for secondes, texte in attendu.items():
            self.assertEqual(rapport.duree_lisible(secondes), texte)


if __name__ == "__main__":
    unittest.main(verbosity=2)
