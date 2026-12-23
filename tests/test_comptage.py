"""Contrats de comptage : donnees fictives, aucune configuration de site."""
import atexit
import contextlib
import csv
from datetime import date, datetime
import io
import json
import os
from pathlib import Path
import sqlite3
import sys
import tempfile
import unittest
from unittest.mock import patch

# configuration agit a l'import : l'isoler AVANT de charger les vrais modules.
_import_temp = tempfile.TemporaryDirectory(prefix="chronos-import-tests-")
atexit.register(_import_temp.cleanup)
_import_root = Path(_import_temp.name)
(_import_root / "vide.env").write_text("", encoding="ascii")
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "serveur"))
with patch.dict(os.environ, {
    "OCC_CONFIG": str(_import_root / "vide.env"),
    "ProgramData": str(_import_root / "programdata"),
    "OCC_BASE": str(_import_root / "inutilisee.sqlite"),
    "OCC_RAPPORTS": str(_import_root / "rapports"),
}):
    import calendrier
    import envoyer_rapport
    import journal
    import rapport


class JourEdition(date):
    @classmethod
    def today(cls):
        return date(2026, 5, 7)


class JourEditionSuivante(date):
    @classmethod
    def today(cls):
        return date(2026, 11, 8)


class DonneesFictives(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="chronos-comptage-")
        self.addCleanup(self.temp.cleanup)
        self.dossier = Path(self.temp.name)
        self.calendrier_path = self.ecrire_calendrier("calendrier-2025-2026.json")
        self.cal = calendrier.Calendrier(self.calendrier_path)
        self.base = self.dossier / "fictive.sqlite"
        self.conn = sqlite3.connect(self.base)
        self.addCleanup(self.conn.close)
        self.conn.executescript(journal.SCHEMA)
        horloge = patch.object(rapport, "date", JourEdition)
        horloge.start()
        self.addCleanup(horloge.stop)

    def ecrire_calendrier(self, nom, **changements):
        donnees = {
            "zone": "Fictive", "annee_scolaire": "2025-2026",
            "rentree": "2025-09-01", "fin_annee": "2026-07-03",
            "vacances": [{"nom": "Fictives", "debut": "2026-02-10", "fin": "2026-02-11"}],
        }
        donnees.update(changements)
        chemin = self.dossier / nom
        chemin.write_text(json.dumps(donnees), encoding="ascii")
        return chemin

    def poste(self, nom="PC-FICTIF", arrivee="2026-05-04", depart="2026-05-06",
              present=1, salle="SalleFictive"):
        self.conn.execute("INSERT INTO parc VALUES (?,?,?,?,?)", (nom, salle, arrivee, depart, present))

    def presence(self, jour, minutes, poste="PC-FICTIF", salle="SalleFictive"):
        self.conn.execute("INSERT INTO presence VALUES (?,?,?,?)", (jour, poste, salle, minutes))

    def export(self, jour, *postes):
        self.conn.executemany("INSERT INTO inventaire VALUES (?,?)", [(jour, p) for p in postes])

    def bilan(self, du="2026-05-04", au="2026-05-06", seuil=0, plafonner=True):
        self.conn.commit()
        return rapport.collecter(str(self.base), self.cal, date.fromisoformat(du),
                                 date.fromisoformat(au), 480, seuil, plafonner)

    def ligne(self, **kwargs):
        lignes = self.bilan(**kwargs)["lignes"]
        self.assertEqual(len(lignes), 1)
        return lignes[0]

    @contextlib.contextmanager
    def journal_ouvert(self, nom="journal.sqlite"):
        instance = journal.Journal(str(self.dossier / nom), periode_ecriture=3600)
        try:
            yield instance
        finally:
            instance.fermer()
            instance._fil.join(timeout=2)
            self.assertFalse(instance._fil.is_alive(), "Fil du journal non arrete")


class CalendrierScolaire(DonneesFictives):
    def test_week_end_et_ferie_exclus(self):
        for jour in (date(2026, 5, 1), date(2026, 5, 2), date(2026, 5, 3)):
            with self.subTest(jour=jour):
                self.assertFalse(self.cal.est_ouvre(jour))
        self.assertTrue(self.cal.est_ouvre(date(2026, 5, 4)))

    def test_fin_des_vacances_incluse(self):
        self.assertFalse(self.cal.est_ouvre(date(2026, 2, 10)))
        self.assertFalse(self.cal.est_ouvre(date(2026, 2, 11)))
        self.assertTrue(self.cal.est_ouvre(date(2026, 2, 12)))

    def test_bornes_de_la_periode_incluses(self):
        self.assertEqual(self.cal.jours_ouvres(date(2026, 5, 4), date(2026, 5, 6)),
                         [date(2026, 5, 4), date(2026, 5, 5), date(2026, 5, 6)])

    def test_rentree_et_fin_annee_ouvrables(self):
        self.assertTrue(self.cal.est_ouvre(date(2025, 9, 1)))
        self.assertTrue(self.cal.est_ouvre(date(2026, 7, 3)))

    def test_calendrier_choisi_selon_la_date_donnee(self):
        self.ecrire_calendrier("calendrier-2026-2027.json", annee_scolaire="2026-2027",
                              rentree="2026-09-01", fin_annee="2027-07-02", vacances=[])
        self.assertEqual(calendrier.calendrier_courant(str(self.dossier), date(2025, 10, 6)),
                         str(self.calendrier_path))

    def test_avant_rentree_exclu(self):
        """Vendredi avant rentree doit etre exclu."""
        self.assertFalse(self.cal.est_ouvre(date(2025, 8, 29)))

    def test_apres_fin_annee_exclu(self):
        """Lundi apres fin scolaire doit etre exclu."""
        self.assertFalse(self.cal.est_ouvre(date(2026, 7, 6)))

    def test_cli_periode_passee_prend_son_calendrier(self):
        """Un rapport passe ne prend pas le calendrier d'edition."""
        self.ecrire_calendrier("calendrier-2025-2026.json", vacances=[{
            "nom": "Vacances fictives", "debut": "2025-10-07", "fin": "2025-10-08"}])
        self.ecrire_calendrier("calendrier-2026-2027.json", annee_scolaire="2026-2027",
                              rentree="2026-09-01", fin_annee="2027-07-02", vacances=[])
        self.poste(arrivee="2025-10-06", depart="2025-10-10")
        self.presence("2025-10-06", 480)
        self.conn.commit()
        choisir = lambda jour=None: calendrier.calendrier_courant(str(self.dossier), jour)
        sortie_csv = self.dossier / "fictif.csv"
        args = ["rapport.py", "--base", str(self.base), "--du", "2025-10-06",
                "--au", "2025-10-10", "--sortie", str(self.dossier / "fictif.html"),
                "--csv", str(sortie_csv)]
        with patch.object(rapport, "date", JourEditionSuivante), \
                patch.object(calendrier, "date", JourEditionSuivante), \
                patch.object(rapport, "calendrier_courant", side_effect=choisir), \
                patch.object(sys, "argv", args), contextlib.redirect_stdout(io.StringIO()), \
                contextlib.redirect_stderr(io.StringIO()):
            resultat = rapport.main()
        self.assertEqual(resultat, 0)
        with sortie_csv.open(encoding="utf-8-sig", newline="") as fichier:
            ligne = next(csv.DictReader(fichier, delimiter=";"))
        self.assertEqual((ligne["jours_applicables"], ligne["taux_pct"]), ("3", "33,3"))


class ComptageRapport(DonneesFictives):
    def test_cinq_minutes_gardent_le_taux_exact(self):
        self.poste()
        self.presence("2026-05-04", 5)
        ligne = self.ligne(au="2026-05-04")
        self.assertEqual(ligne["minutes"], 5)
        self.assertAlmostEqual(ligne["jours"], 1 / 96)
        self.assertEqual(ligne["taux"], 1.0)

    def test_plafond_journalier(self):
        self.poste()
        self.presence("2026-05-04", 600)
        ligne = self.ligne(au="2026-05-04")
        self.assertEqual((ligne["minutes"], ligne["taux"], ligne["ecretes"]), (480, 100.0, 1))

    def test_sans_plafond(self):
        self.poste()
        self.presence("2026-05-04", 600)
        ligne = self.ligne(au="2026-05-04", plafonner=False)
        self.assertEqual((ligne["minutes"], ligne["taux"], ligne["ecretes"]), (600, 125.0, 0))

    def test_seuil_minimal_inclusif(self):
        self.poste()
        self.presence("2026-05-04", 59)
        self.presence("2026-05-05", 60)
        ligne = self.ligne(au="2026-05-05", seuil=60)
        self.assertEqual((ligne["minutes"], ligne["jours_presents"]), (60, 1))

    def test_minutes_hors_calendrier_separees(self):
        self.poste(arrivee="2026-05-02")
        self.presence("2026-05-02", 120)
        self.presence("2026-05-04", 240)
        ligne = self.ligne(du="2026-05-02", au="2026-05-04")
        self.assertEqual((ligne["minutes"], ligne["heures_hors"], ligne["jours_presents"]), (240, 2.0, 1))

    def test_arrivee_en_cours_de_periode(self):
        self.poste(arrivee="2026-05-05")
        self.presence("2026-05-05", 480)
        self.presence("2026-05-06", 480)
        ligne = self.ligne()
        self.assertEqual((ligne["applicables"], ligne["taux"], ligne["partiel"]), (2, 100.0, True))

    def test_retrait_borne_le_denominateur(self):
        self.poste(depart="2026-05-05", present=0)
        self.presence("2026-05-04", 480)
        self.presence("2026-05-05", 480)
        ligne = self.ligne()
        self.assertEqual((ligne["applicables"], ligne["taux"], ligne["depart"]),
                         (2, 100.0, date(2026, 5, 5)))

    def test_export_reussi_sans_le_poste_est_une_absence(self):
        self.poste()
        self.poste("PC-TEMOIN")
        self.export("2026-05-04", "PC-FICTIF", "PC-TEMOIN")
        self.export("2026-05-05", "PC-TEMOIN")
        self.export("2026-05-06", "PC-FICTIF", "PC-TEMOIN")
        self.presence("2026-05-04", 480)
        self.presence("2026-05-06", 480)
        ligne = next(l for l in self.bilan()["lignes"] if l["poste"] == "PC-FICTIF")
        self.assertEqual((ligne["applicables"], ligne["absences"], ligne["taux"]), (2, 1, 100.0))

    def test_jours_apres_le_dernier_export_non_penalises(self):
        self.poste()
        self.export("2026-05-04", "PC-FICTIF")
        for jour in ("2026-05-04", "2026-05-05", "2026-05-06"):
            self.presence(jour, 480)
        ligne = self.ligne()
        self.assertEqual((ligne["applicables"], ligne["absences"], ligne["taux"]), (3, 0, 100.0))

    def test_export_intermediaire_manque(self):
        """Export manque ne doit pas donner un taux de 150 %."""
        self.poste()
        self.export("2026-05-04", "PC-FICTIF")
        self.export("2026-05-06", "PC-FICTIF")
        for jour in ("2026-05-04", "2026-05-05", "2026-05-06"):
            self.presence(jour, 480)
        ligne = self.ligne()
        self.assertEqual((ligne["applicables"], ligne["absences"], ligne["taux"]), (3, 0, 100.0))

    def test_base_ancienne_sans_inventaire(self):
        self.poste()
        self.conn.execute("DROP TABLE inventaire")
        self.presence("2026-05-04", 480)
        ligne = self.ligne()
        self.assertEqual((ligne["applicables"], ligne["minutes"]), (3, 480))

    def test_jour_edition_non_compte(self):
        self.poste(depart="2026-05-07")
        self.presence("2026-05-06", 480)
        self.presence("2026-05-07", 480)
        bilan = self.bilan(du="2026-05-06", au="2026-05-07")
        self.assertEqual(bilan["au_effectif"], date(2026, 5, 6))
        self.assertEqual(bilan["lignes"][0]["minutes"], 480)
        self.assertTrue(bilan["tronque"])

    def test_taux_salle_pondere_par_les_jours_applicables(self):
        self.poste("PC-ANCIEN")
        self.poste("PC-NOUVEAU", arrivee="2026-05-06")
        for jour in ("2026-05-04", "2026-05-05", "2026-05-06"):
            self.presence(jour, 480, poste="PC-ANCIEN")
        salle = rapport.par_salle(self.bilan()["lignes"], 480)[0]
        self.assertEqual((salle["taux"], salle["jours_moyens"], salle["jours_dispo"]), (75.0, 1.5, 2.0))

    def test_deux_salles_le_meme_jour_ne_doublent_pas_le_plafond(self):
        self.poste()
        self.presence("2026-05-04", 300, salle="SalleA")
        self.presence("2026-05-04", 300, salle="SalleB")
        ligne = self.ligne(au="2026-05-04")
        self.assertEqual((ligne["minutes"], ligne["jours_presents"], ligne["ecretes"]), (480, 1, 1))
        self.assertTrue(ligne["deplace"])

    def test_csv_garde_le_taux_exact_malgre_les_heures_arrondies(self):
        self.poste()
        self.presence("2026-05-04", 5)
        chemin = self.dossier / "fictif.csv"
        rapport.ecrire_csv(chemin, self.bilan(au="2026-05-04")["lignes"])
        self.assertTrue(chemin.read_bytes().startswith(b"\xef\xbb\xbf"))
        with chemin.open(encoding="utf-8-sig", newline="") as fichier:
            ligne = next(csv.DictReader(fichier, delimiter=";"))
        self.assertEqual((ligne["heures"], ligne["taux_pct"]), ("0,1", "1,0"))

    def test_courriel_et_rapport_meme_taux(self):
        """Cinq minutes sur un jour doivent donner 1,0 %, pas 1,2 %."""
        self.poste()
        self.presence("2026-05-04", 5)
        chemin = self.dossier / "fictif.csv"
        bilan = self.bilan(au="2026-05-04")
        rapport.ecrire_csv(chemin, bilan["lignes"])
        rapport.ecrire_resume(chemin, bilan, rapport.par_salle(bilan["lignes"], 480))
        lignes = envoyer_rapport.classement(str(chemin), "Fictif", 1)
        salle = next(l for l in lignes if "SalleFictive" in l)
        self.assertIn("1,0 %", salle)


class CreneauxJournal(DonneesFictives):
    instant = datetime(2026, 5, 4, 10, 0).timestamp()

    def minutes_ecrites(self):
        with contextlib.closing(sqlite3.connect(self.dossier / "journal.sqlite")) as conn:
            return conn.execute("SELECT COALESCE(SUM(minutes),0) FROM presence").fetchone()[0]

    def test_deux_battements_meme_creneau_ne_comptent_qu_une_fois(self):
        with self.journal_ouvert() as j:
            self.assertTrue(j.noter_activite("PC-FICTIF", "SalleFictive", self.instant))
            self.assertFalse(j.noter_activite("PC-FICTIF", "SalleFictive", self.instant + 20))
            j.ecrire()
        self.assertEqual(self.minutes_ecrites(), 5)

    def test_creneau_suivant_ajoute_cinq_minutes(self):
        with self.journal_ouvert() as j:
            j.noter_activite("PC-FICTIF", "SalleFictive", self.instant)
            j.noter_activite("PC-FICTIF", "SalleFictive", self.instant + 300)
            j.ecrire()
        self.assertEqual(self.minutes_ecrites(), 10)

    def test_postes_distincts_dans_le_meme_creneau(self):
        with self.journal_ouvert() as j:
            j.noter_activite("PC-FICTIF", "SalleFictive", self.instant)
            j.noter_activite("PC-TEMOIN", "SalleFictive", self.instant)
            j.ecrire()
        self.assertEqual(self.minutes_ecrites(), 10)

    def test_signal_ne_cree_pas_d_activite(self):
        with self.journal_ouvert() as j:
            j.noter_signal("PC-FICTIF", self.instant)
            j.noter_signal("PC-FICTIF", self.instant + 20)
            j.ecrire()
        with contextlib.closing(sqlite3.connect(self.dossier / "journal.sqlite")) as conn:
            self.assertEqual(conn.execute("SELECT COUNT(*) FROM signal").fetchone()[0], 1)
            self.assertEqual(conn.execute("SELECT COUNT(*) FROM dernier_creneau").fetchone()[0], 0)
        self.assertEqual(self.minutes_ecrites(), 0)

    def test_redemarrage_meme_creneau(self):
        """Un redemarrage dans le meme creneau ne recompte pas cinq minutes."""
        with self.journal_ouvert() as j:
            j.noter_activite("PC-FICTIF", "SalleFictive", self.instant)
        with self.journal_ouvert() as j:
            j.noter_activite("PC-FICTIF", "SalleFictive", self.instant + 20)
        self.assertEqual(self.minutes_ecrites(), 5)


if __name__ == "__main__":
    unittest.main(verbosity=2)
