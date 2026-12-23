"""Selection et presentation seules : aucune configuration, base ou messagerie."""
import importlib.util
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

SOURCE = Path(__file__).resolve().parents[1] / "serveur" / "resume_rapport.py"
sys.path.insert(0, str(SOURCE.parent))
from resume_rapport import texte_classement


class ClassementPur(unittest.TestCase):
    def test_taux_fourni_affiche_sans_recalcul(self):
        salles = [{"salle": "Fictive", "nb_postes": 1, "taux": 1.0}]
        self.assertIn("1,0 %", "\n".join(texte_classement(salles, "Fictif", 1)))

    def test_aucun_potentiel_exclu_du_classement(self):
        self.assertEqual(texte_classement([{"salle": "Fictive", "nb_postes": 1, "taux": None}], "Fictif", 1), [])

    def test_salles_vides_comptees_sans_les_classer_parmi_les_plus_occupees(self):
        texte = "\n".join(texte_classement([{"salle": "Vide", "nb_postes": 1, "taux": 0.0}], "Fictif", 1))
        self.assertIn("aucune salle n'a encore servi", texte)
        self.assertIn("1 salle n'a pas servi", texte)
        self.assertNotIn("les plus occupées", texte)

    def test_seuil_applique_seulement_avec_cinq_grandes_salles(self):
        salles = [{"salle": "Grande%d" % n, "nb_postes": 5, "taux": n + 1.0} for n in range(5)]
        salles.append({"salle": "Isolee", "nb_postes": 1, "taux": 100.0})
        self.assertNotIn("Isolee", "\n".join(texte_classement(salles, "Fictif", 5)))
        self.assertIn("Isolee", "\n".join(texte_classement(salles[:-2] + salles[-1:], "Fictif", 5)))
        self.assertIn("Isolee", "\n".join(texte_classement(salles, "Fictif", 1)))

    def test_les_moins_occupees_ne_repetent_pas_les_cinq_premieres(self):
        salles = [{"salle": "Salle%d" % n, "nb_postes": 1, "taux": n + 1.0} for n in range(12)]
        texte = "\n".join(texte_classement(salles, "Fictif", 1))
        self.assertIn("les moins occupées", texte)
        for n in range(12):
            self.assertLessEqual(texte.count("Salle%d " % n), 1)

    def test_charge_et_presente_sans_configuration_fichier_ou_smtp(self):
        spec = importlib.util.spec_from_file_location("classement_isole", SOURCE)
        module = importlib.util.module_from_spec(spec)
        with patch.dict(sys.modules, {"configuration": None, "smtplib": None}), \
                patch("builtins.open", side_effect=AssertionError("fichier interdit")), \
                patch("io.open", side_effect=AssertionError("fichier interdit")):
            spec.loader.exec_module(module)
            self.assertEqual(module.texte_classement([], "Fictif", 1), [])
