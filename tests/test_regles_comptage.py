"""Decisions de comptage en memoire, sans annuaire, fichiers ni SQLite."""
from datetime import date, timedelta
import importlib.util
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

SOURCE = Path(__file__).resolve().parents[1] / "serveur" / "regles_comptage.py"
sys.path.insert(0, str(SOURCE.parent))
import regles_comptage as regles


class Denominateur(unittest.TestCase):
    jours = tuple(date(2026, 5, 4) + timedelta(days=n) for n in range(3))

    def calcul(self, inscrits=(), inventories=(), arrivee=None, depart=None):
        return regles.jours_applicables(self.jours, arrivee or self.jours[0],
                                       depart or self.jours[-1], set(inscrits), set(inventories))

    def test_export_intermediaire_manque_est_presume_present(self):
        debut, milieu, fin = self.jours
        self.assertEqual(self.calcul([debut, fin], [debut, fin]),
                         (set(self.jours), set(), {milieu}))

    def test_inventaire_sans_le_poste_est_une_absence(self):
        debut, milieu, fin = self.jours
        self.assertEqual(self.calcul([debut, fin], self.jours),
                         ({debut, fin}, {milieu}, set()))

    def test_jamais_inscrit_avec_inventaires_ne_retombe_pas_sur_intervalle(self):
        self.assertEqual(self.calcul([], self.jours), (set(), set(self.jours), set()))

    def test_ancien_historique_sans_inventaire(self):
        self.assertEqual(self.calcul(), (set(self.jours), set(), set(self.jours)))

    def test_arrivee_retrait_bornent_toujours_la_presomption(self):
        debut, milieu, fin = self.jours
        self.assertEqual(self.calcul(arrivee=milieu, depart=milieu), ({milieu}, set(), {milieu}))
        self.assertEqual(self.calcul(self.jours, self.jours, milieu, milieu),
                         ({milieu}, set(), set()))

    def test_aucune_mutation_des_entrees(self):
        inscrits, inventories = {self.jours[0]}, {self.jours[0]}
        regles.jours_applicables(self.jours, self.jours[0], self.jours[-1], inscrits, inventories)
        self.assertEqual((inscrits, inventories), ({self.jours[0]}, {self.jours[0]}))

    def test_minutes_et_jours_sur_la_meme_base(self):
        debut, milieu, fin = self.jours
        self.assertEqual(regles.activite_applicable(
            {debut: 600, milieu: 480, fin: 240}, {debut, fin}, 480, True),
            (720, 2, 1, 480))

    def test_option_sans_plafond_preservee(self):
        self.assertEqual(regles.activite_applicable({self.jours[0]: 600},
                         {self.jours[0]}, 480, False), (600, 1, 0, 0))

    def test_charge_sans_configuration_fichier_ou_sqlite(self):
        spec = importlib.util.spec_from_file_location("comptage_isole", SOURCE)
        module = importlib.util.module_from_spec(spec)
        with patch.dict(sys.modules, {"configuration": None, "sqlite3": None}), \
                patch("builtins.open", side_effect=AssertionError("fichier interdit")), \
                patch("io.open", side_effect=AssertionError("fichier interdit")):
            spec.loader.exec_module(module)
            self.assertEqual(module.activite_applicable({}, set(), 480, True), (0, 0, 0, 0))

    def test_creneau_deja_atteint_ou_ancien_refuse(self):
        self.assertFalse(regles.creneau_deja_compte(10, None))
        self.assertFalse(regles.creneau_deja_compte(11, 10))
        self.assertTrue(regles.creneau_deja_compte(10, 10))
        self.assertTrue(regles.creneau_deja_compte(9, 10))

    def test_lot_groupe_les_minutes_et_garde_un_marqueur(self):
        lot = {("PC-FICTIF", 12): ("2026-05-04", "SalleB"),
               ("PC-FICTIF", 10): ("2026-05-04", "SalleA"),
               ("PC-FICTIF", 11): ("2026-05-04", "SalleA")}
        self.assertEqual(regles.regrouper_creneaux(lot, {}),
                         ({("2026-05-04", "PC-FICTIF", "SalleA"): 10,
                           ("2026-05-04", "PC-FICTIF", "SalleB"): 5}, {"PC-FICTIF": 12}))

    def test_lot_ignore_les_creneaux_deja_valides_sans_effacer_autres_postes(self):
        lot = {("PC-FICTIF", 10): ("2026-05-04", "SalleA"),
               ("PC-TEMOIN", 10): ("2026-05-04", "SalleA")}
        self.assertEqual(regles.regrouper_creneaux(lot, {"PC-FICTIF": 11}),
                         ({("2026-05-04", "PC-TEMOIN", "SalleA"): 5}, {"PC-TEMOIN": 10}))

    def test_lot_vide_ou_deja_valide_ne_fabrique_pas_de_minutes(self):
        self.assertEqual(regles.regrouper_creneaux({}, {"PC-FICTIF": 10}), ({}, {}))
        self.assertEqual(regles.regrouper_creneaux(
            {("PC-FICTIF", 10): ("2026-05-04", "SalleA")}, {"PC-FICTIF": 10}), ({}, {}))

    def test_regroupement_ne_modifie_pas_les_observations_fournies(self):
        lot = {("PC-FICTIF", 10): ("2026-05-04", "SalleA")}
        derniers = {"PC-FICTIF": 9}
        regles.regrouper_creneaux(lot, derniers)
        self.assertEqual(lot, {("PC-FICTIF", 10): ("2026-05-04", "SalleA")})
        self.assertEqual(derniers, {"PC-FICTIF": 9})


if __name__ == "__main__":
    unittest.main(verbosity=2)
