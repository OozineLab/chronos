"""Lignes du rapport en memoire : aucun import applicatif ni base fictive requis."""
from copy import deepcopy
from datetime import date, timedelta
import importlib.util
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

SOURCE = Path(__file__).resolve().parents[1] / "serveur" / "regles_comptage.py"
sys.path.insert(0, str(SOURCE.parent))
from regles_comptage import lignes_du_rapport


class LignesRapport(unittest.TestCase):
    def setUp(self):
        self.jours = [date(2026, 5, 4) + timedelta(days=n) for n in range(3)]
        self.entrees = dict(
            parc={"PC-FICTIF": dict(salle="Salle-A", premiere_vue="2026-05-04",
                                    derniere_vue="2026-05-06", present=1)},
            minutes_classe={}, minutes_hors={}, salles_vues={}, inventaire={},
            jours_inventories=set(), jours_classe=self.jours,
            au_effectif=self.jours[-1], minutes_jour=480, plafonner=True)

    def calcul(self, **changements):
        return lignes_du_rapport(**(self.entrees | changements))

    def test_ligne_complete_plafond_et_jour_presume(self):
        debut, milieu, fin = self.jours
        resultat = self.calcul(
            minutes_classe={"PC-FICTIF": {debut: 600, milieu: 240}},
            minutes_hors={"PC-FICTIF": 90}, salles_vues={"PC-FICTIF": {"Salle-A", "Salle-B"}},
            inventaire={"PC-FICTIF": {debut, fin}}, jours_inventories={debut, fin})
        self.assertEqual(resultat, [dict(
            poste="PC-FICTIF", salle="Salle-A", minutes=720, jours=1.5,
            applicables=3, taux=50.0, jours_presents=2, arrivee=debut,
            depart=None, partiel=False, absences=0, jours_sans_inventaire=1,
            heures_hors_annuaire=0, heures_hors=1.5, ecretes=1, deplace=True)])

    def test_absence_prouvee_exclut_aussi_les_minutes_du_taux(self):
        debut, milieu, fin = self.jours
        ligne, = self.calcul(
            minutes_classe={"PC-FICTIF": {debut: 240, milieu: 30}},
            inventaire={"PC-FICTIF": {debut, fin}}, jours_inventories=set(self.jours))
        self.assertEqual((ligne["minutes"], ligne["applicables"], ligne["taux"],
                          ligne["heures_hors_annuaire"], ligne["absences"],
                          ligne["jours_sans_inventaire"]), (240, 2, 25.0, .5, 1, 0))

    def test_retrait_borne_le_potentiel_meme_sans_inventaire(self):
        fiche = self.entrees["parc"]["PC-FICTIF"]
        fiche.update(premiere_vue="2026-05-05", derniere_vue="2026-05-05", present=0)
        ligne, = self.calcul(minutes_classe={"PC-FICTIF": {self.jours[1]: 480}})
        self.assertEqual((ligne["arrivee"], ligne["depart"], ligne["applicables"],
                          ligne["partiel"], ligne["taux"]),
                         (self.jours[1], self.jours[1], 1, True, 100.0))

    def test_anomalie_reste_visible_sans_potentiel(self):
        ligne, = self.calcul(minutes_classe={"PC-FICTIF": {self.jours[0]: 60}},
                            jours_inventories=set(self.jours))
        self.assertEqual((ligne["minutes"], ligne["applicables"],
                          ligne["heures_hors_annuaire"]), (0, 0, 1.0))
        self.assertEqual(self.calcul(jours_inventories=set(self.jours)), [])

    def test_option_sans_plafond_reste_effective(self):
        ligne, = self.calcul(minutes_classe={"PC-FICTIF": {self.jours[0]: 600}},
                            plafonner=False)
        self.assertEqual((ligne["minutes"], ligne["ecretes"]), (600, 0))

    def test_filtrage_actuel_des_salles_et_garde_fou_parc_retire(self):
        parc = self.entrees["parc"]
        parc["PC-FICTIF"]["present"] = 0
        parc["PC-TEMOIN"] = dict(parc["PC-FICTIF"], salle="Salle-B", present=1)
        self.assertEqual([l["poste"] for l in self.calcul()], ["PC-TEMOIN"])
        parc["PC-TEMOIN"]["present"] = 0
        self.assertEqual([l["poste"] for l in self.calcul()], ["PC-FICTIF", "PC-TEMOIN"])

    def test_tri_deterministe_et_entrees_preservees(self):
        parc = self.entrees["parc"]
        parc["PC-Z"] = dict(parc["PC-FICTIF"], salle="Salle-B")
        parc["PC-A"] = dict(parc["PC-FICTIF"])
        avant = deepcopy(self.entrees)
        premier = self.calcul()
        self.assertEqual([l["poste"] for l in premier], ["PC-A", "PC-FICTIF", "PC-Z"])
        self.assertEqual(self.entrees, avant)
        premier[0]["minutes"] = -1
        self.assertEqual(self.calcul()[0]["minutes"], 0)

    def test_module_et_calcul_sans_configuration_fichier_sqlite_ou_horloge(self):
        spec = importlib.util.spec_from_file_location("calcul_rapport_isole", SOURCE)
        module = importlib.util.module_from_spec(spec)
        with patch.dict(sys.modules, {"configuration": None, "sqlite3": None}), \
                patch("builtins.open", side_effect=AssertionError("fichier interdit")), \
                patch("io.open", side_effect=AssertionError("fichier interdit")):
            spec.loader.exec_module(module)
            # L'objet date ne peut consulter aucune horloge : seules ses dates
            # ISO sont converties, la date d'arret est toujours un argument.
            class DateExplicite(date):
                @classmethod
                def today(cls):
                    raise AssertionError("horloge interdite")
            with patch.object(module, "date", DateExplicite):
                self.assertEqual(module.lignes_du_rapport(**self.entrees), self.calcul())


if __name__ == "__main__":
    unittest.main(verbosity=2)
