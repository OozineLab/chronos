"""Coeur de calendrier : dates seules, sans configuration ni base."""
from datetime import date
import importlib.util
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

SOURCE = Path(__file__).resolve().parents[1] / "serveur" / "regles_calendrier.py"
sys.path.insert(0, str(SOURCE.parent))
import regles_calendrier as regles


class ReglesCalendrier(unittest.TestCase):
    def test_academie_structuree_normalisee_et_prioritaire(self):
        donnees = {"academie": "  Académie Fictive B  ",
                   "source": "academie de Autre, releve le 2026-01-01"}
        self.assertEqual(regles.academie_du_calendrier(donnees), "academie fictive b")
        self.assertTrue(regles.academie_compatible(donnees, "Academie Fictive B"))
        self.assertFalse(regles.academie_compatible(donnees, "Academie Fictive A"))

    def test_academie_ancienne_provenance_ou_calendrier_manuel(self):
        ancien = {"source": "data.education.gouv.fr, academie de Fictive, releve le 2026-01-01 par maj-calendrier.py --auto"}
        self.assertEqual(regles.academie_du_calendrier(ancien), "fictive")
        self.assertTrue(regles.academie_compatible({}, "Fictive"))
        self.assertFalse(regles.academie_compatible({}, "Fictive", accepter_sans_academie=False))
        self.assertTrue(regles.academie_compatible(ancien, ""))

    def test_annee_change_le_premier_aout(self):
        self.assertEqual(regles.annee_scolaire(date(2026, 7, 31)), "2025-2026")
        self.assertEqual(regles.annee_scolaire(date(2026, 8, 1)), "2026-2027")

    def test_periode_annuelle_inclusive_et_annee_bissextile(self):
        self.assertEqual(regles.annee_de_periode(date(2025, 8, 1), date(2026, 7, 31)),
                         "2025-2026")
        self.assertEqual(regles.annee_de_periode(date(2024, 2, 29), date(2024, 3, 1)),
                         "2023-2024")

    def test_periodes_inverse_et_sur_deux_annees_refusees(self):
        with self.assertRaisesRegex(ValueError, "précède"):
            regles.annee_de_periode(date(2026, 5, 6), date(2026, 5, 4))
        with self.assertRaisesRegex(ValueError, "plusieurs années scolaires"):
            regles.annee_de_periode(date(2026, 7, 31), date(2026, 8, 1))

    def test_bornes_de_l_annee_inclusives(self):
        rentree, fin = date(2025, 9, 1), date(2026, 7, 3)
        for jour, attendu in ((date(2025, 8, 29), False), (rentree, True),
                              (fin, True), (date(2026, 7, 6), False)):
            with self.subTest(jour=jour):
                self.assertEqual(regles.est_jour_classe(jour, rentree, fin, []), attendu)

    def test_week_end_et_ferie_exclus(self):
        for jour, attendu in ((date(2026, 5, 1), False), (date(2026, 5, 2), False),
                              (date(2026, 5, 4), True)):
            with self.subTest(jour=jour):
                self.assertEqual(regles.est_jour_classe(
                    jour, date(2025, 9, 1), date(2026, 7, 3), []), attendu)

    def test_vacances_inclusives_et_nom_conserve(self):
        vacances = [(date(2026, 2, 10), date(2026, 2, 11), "Fictives")]
        for jour in (date(2026, 2, 10), date(2026, 2, 11)):
            self.assertEqual(regles.vacances_du_jour(jour, vacances), "Fictives")
            self.assertFalse(regles.est_jour_classe(
                jour, date(2025, 9, 1), date(2026, 7, 3), vacances))
        self.assertTrue(regles.est_jour_classe(
            date(2026, 2, 12), date(2025, 9, 1), date(2026, 7, 3), vacances))

    def test_chargement_sans_configuration_ni_lecture_de_donnees(self):
        spec = importlib.util.spec_from_file_location("coeur_calendrier_isole", SOURCE)
        module = importlib.util.module_from_spec(spec)
        with patch.dict(sys.modules, {"configuration": None}), \
                patch("builtins.open", side_effect=AssertionError("lecture de donnees interdite")), \
                patch("io.open", side_effect=AssertionError("lecture de donnees interdite")):
            spec.loader.exec_module(module)
            self.assertTrue(module.est_jour_classe(
                date(2026, 5, 4), date(2025, 9, 1), date(2026, 7, 3), []))


if __name__ == "__main__":
    unittest.main(verbosity=2)
