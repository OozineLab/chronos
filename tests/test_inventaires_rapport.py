"""Convention d'inventaire, SQLite et sorties sur donnees fictives."""
import csv
from datetime import date

from test_comptage import DonneesFictives
import rapport


class InventairesRapport(DonneesFictives):
    def preparer(self):
        self.poste()
        self.poste("PC-TEMOIN")
        self.export("2026-05-04", "PC-FICTIF", "PC-TEMOIN")
        self.export("2026-05-06", "PC-FICTIF", "PC-TEMOIN")

    def fictif(self):
        return next(l for l in self.bilan()["lignes"] if l["poste"] == "PC-FICTIF")

    def test_activite_exclue_sur_absence_confirmee(self):
        self.preparer()
        self.export("2026-05-05", "PC-TEMOIN")
        for jour in ("2026-05-04", "2026-05-05", "2026-05-06"):
            self.presence(jour, 480)
        ligne = self.fictif()
        self.assertEqual((ligne["minutes"], ligne["applicables"], ligne["taux"],
                          ligne["jours_presents"], ligne["heures_hors_annuaire"],
                          ligne["absences"], ligne["jours_sans_inventaire"]),
                         (960, 2, 100.0, 2, 8.0, 1, 0))

    def test_export_manque_sans_activite_nefface_pas_le_potentiel(self):
        self.preparer()
        self.presence("2026-05-04", 480)
        ligne = self.fictif()
        self.assertEqual((ligne["applicables"], ligne["taux"], ligne["jours_sans_inventaire"]),
                         (3, 33.3, 1))

    def test_poste_retire_garde_le_trou_entre_ses_exports(self):
        self.preparer()
        self.conn.execute("UPDATE parc SET present=0 WHERE poste='PC-FICTIF'")
        for jour in ("2026-05-04", "2026-05-05", "2026-05-06"):
            self.presence(jour, 480)
        ligne = self.fictif()
        self.assertEqual((ligne["applicables"], ligne["taux"], ligne["jours_sans_inventaire"]),
                         (3, 100.0, 1))

    def test_aucun_export_du_poste_sur_la_periode_nest_pas_un_mode_ancien(self):
        self.poste()
        self.poste("PC-TEMOIN")
        for jour in ("2026-05-04", "2026-05-05", "2026-05-06"):
            self.export(jour, "PC-TEMOIN")
        self.presence("2026-05-05", 480)
        ligne = self.fictif()
        self.assertEqual((ligne["applicables"], ligne["minutes"], ligne["taux"],
                          ligne["heures_hors_annuaire"], ligne["absences"]), (0, 0, 0.0, 8.0, 3))

    def test_rapport_avec_seulement_activite_hors_annuaire(self):
        self.poste()
        for jour in ("2026-05-04", "2026-05-05", "2026-05-06"):
            self.export(jour, "PC-INVENTAIRE")
        self.presence("2026-05-05", 480)
        bilan = self.bilan()
        html = rapport.rendre_html(bilan, rapport.par_salle(bilan["lignes"], 480), self.cal)
        self.assertIn("aucun taux ne peut être calculé", html)
        self.assertNotIn("0,00 h &divide; 0 h", html)
        self.assertIn("8,00 h hors annuaire", html)
        self.assertIn("taux non calculable", html)
        self.assertIn("n. c.", html)
        chemin = self.dossier / "sans-potentiel.csv"
        rapport.ecrire_csv(chemin, bilan["lignes"])
        with chemin.open(encoding="utf-8-sig", newline="") as fichier:
            self.assertEqual(next(csv.DictReader(fichier, delimiter=";"))["taux_pct"], "")

    def test_presomption_bornee_par_arrivee_et_retrait(self):
        self.poste(arrivee="2026-05-05", depart="2026-05-05", present=0)
        self.presence("2026-05-05", 480)
        ligne = self.ligne()
        self.assertEqual((ligne["applicables"], ligne["jours_sans_inventaire"], ligne["taux"]),
                         (1, 1, 100.0))

    def test_jours_de_panne_restent_signales_dans_base_ancienne(self):
        self.poste()
        for supprimer in (False, True):
            if supprimer:
                self.conn.execute("DROP TABLE inventaire")
            ligne = self.ligne()
            self.assertEqual((ligne["applicables"], ligne["jours_sans_inventaire"], ligne["absences"]),
                             (3, 3, 0))

    def test_html_csv_et_salle_sur_le_meme_calcul(self):
        self.preparer()
        self.export("2026-05-05", "PC-TEMOIN")
        self.presence("2026-05-04", 480)
        self.presence("2026-05-05", 5)
        bilan = self.bilan()
        resume = rapport.par_salle(bilan["lignes"], 480)
        self.assertEqual((resume[0]["heures"], resume[0]["taux"]), (8.0, 20.0))
        html = rapport.rendre_html(bilan, resume, self.cal)
        self.assertIn("0,08 h hors annuaire (exclues du taux)", html)
        chemin = self.dossier / "rapport.csv"
        rapport.ecrire_csv(chemin, bilan["lignes"])
        with chemin.open(encoding="utf-8-sig", newline="") as fichier:
            ligne = next(csv.DictReader(fichier, delimiter=";"))
        self.assertEqual((ligne["heures"], ligne["heures_hors_annuaire"], ligne["taux_pct"]),
                         ("8,0", "0,08", "50,0"))

    def test_html_csv_signalent_les_jours_presumes(self):
        self.preparer()
        bilan = self.bilan()
        html = rapport.rendre_html(bilan, rapport.par_salle(bilan["lignes"], 480), self.cal)
        self.assertIn("1 j. présumés sans inventaire", html)
        chemin = self.dossier / "rapport.csv"
        rapport.ecrire_csv(chemin, bilan["lignes"])
        with chemin.open(encoding="utf-8-sig", newline="") as fichier:
            self.assertEqual(next(csv.DictReader(fichier, delimiter=";"))["jours_sans_inventaire"], "1")

    def test_pas_de_presomption_les_weekends_et_vacances(self):
        self.poste(arrivee="2026-05-01")
        ligne = self.ligne(du="2026-05-01")
        self.assertEqual((ligne["applicables"], ligne["jours_sans_inventaire"]), (3, 3))

    def test_seuil_et_plafond_apres_regroupement_preserves(self):
        self.preparer()
        self.presence("2026-05-04", 10)
        self.presence("2026-05-05", 300, salle="SalleA")
        self.presence("2026-05-05", 300, salle="SalleB")
        ligne = next(l for l in self.bilan(seuil=30)["lignes"] if l["poste"] == "PC-FICTIF")
        self.assertEqual((ligne["minutes"], ligne["jours_presents"], ligne["ecretes"],
                          ligne["taux"], ligne["jours_sans_inventaire"]), (480, 1, 1, 33.3, 1))
