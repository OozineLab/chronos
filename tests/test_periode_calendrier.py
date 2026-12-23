"""Regles sur dates et integrations sur calendriers/bases fictifs."""
import contextlib
import csv
from datetime import date
import io
import sys
import unittest
from unittest.mock import patch

# La fixture isole la configuration AVANT les imports des vrais modules.
from test_comptage import DonneesFictives, JourEditionSuivante
import calendrier
import demande_rapport
import envoyer_rapport
import postes
import rapport
import veille


class JourAout(date):
    @classmethod
    def today(cls):
        return date(2026, 8, 1)


class JourRentreeAout(date):
    @classmethod
    def today(cls):
        return date(2026, 8, 31)


class ReglesPeriode(unittest.TestCase):
    def test_classement_du_cumul_du_premier_aout_conserve(self):
        self.assertEqual(envoyer_rapport.annee_du_rapport("occupation-annee-au-2026-08-01.pdf"),
                         "2025-2026")
        self.assertEqual(envoyer_rapport.annee_du_rapport("occupation-mois-2026-08.pdf"),
                         "2026-2027")


class PeriodeEtCalendrier(DonneesFictives):
    def nouveau_calendrier(self):
        return self.ecrire_calendrier("calendrier-2026-2027.json", annee_scolaire="2026-2027",
                                     rentree="2026-09-01", fin_annee="2027-07-02", vacances=[])

    @contextlib.contextmanager
    def dossiers_fictifs(self):
        with patch.object(calendrier, "DOSSIER_AUTO", str(self.dossier / "auto")), \
                patch.object(calendrier, "DOSSIER_CODE", str(self.dossier)):
            yield

    def cli(self, *options):
        sortie = self.dossier / "rapport.html"
        tableur = self.dossier / "rapport.csv"
        args = ["rapport.py", "--base", str(self.base), "--sortie", str(sortie),
                "--csv", str(tableur), *options]
        self.conn.commit()
        erreurs = io.StringIO()
        with self.dossiers_fictifs(), patch.object(sys, "argv", args), \
                contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(erreurs):
            code = rapport.main()
        return code, erreurs.getvalue(), sortie, tableur

    def test_juillet_borne_et_aout_sans_jour_de_classe(self):
        self.assertEqual(self.cal.jours_ouvres(date(2026, 7, 1), date(2026, 7, 31)),
                         [date(2026, 7, 1), date(2026, 7, 2), date(2026, 7, 3)])
        for annee in (2025, 2026):
            self.assertEqual(self.cal.jours_ouvres(date(annee, 8, 1), date(annee, 8, 31)), [])

    def test_enumeration_bornee_meme_pour_un_intervalle_tres_large(self):
        self.assertEqual(self.cal.jours_ouvres(date.min, date.max), self.cal.jours_ouvres())

    def test_aout_explicite_choisit_le_calendrier_de_la_rentree_a_venir(self):
        nouveau = self.nouveau_calendrier()
        self.assertEqual(calendrier.calendrier_courant(str(self.dossier), date(2026, 8, 1)),
                         str(nouveau))

    def test_priorite_au_calendrier_du_site_de_la_meme_annee(self):
        (self.dossier / "auto").mkdir()
        site = self.ecrire_calendrier("auto/calendrier-site-2025-2026.json", zone="Fictive site")
        self.nouveau_calendrier()
        with self.dossiers_fictifs():
            self.assertEqual(calendrier.calendrier_courant(jour=date(2025, 10, 6)), str(site))

    def test_collecter_refuse_avant_d_ouvrir_la_base(self):
        for du, au in ((date(2026, 7, 31), date(2026, 8, 1)),
                       (date(2026, 9, 1), date(2026, 10, 1))):
            with self.subTest(du=du), patch.object(rapport.sqlite3, "connect") as ouvrir:
                with self.assertRaises(ValueError):
                    rapport.collecter("base-inutilisee.sqlite", self.cal, du, au, 480, 0, True)
                ouvrir.assert_not_called()

    def test_cli_refuse_plusieurs_annees_sans_produire_de_fichier(self):
        code, erreur, sortie, tableur = self.cli("--du", "2025-09-01", "--au", "2026-09-01")
        self.assertEqual(code, 2)
        self.assertIn("plusieurs années scolaires", erreur)
        self.assertNotIn("Traceback", erreur)
        self.assertFalse(sortie.exists())
        self.assertFalse(tableur.exists())

    def test_cli_refuse_un_calendrier_absent_ou_explicite_incorrect(self):
        nouveau = self.nouveau_calendrier()
        self.calendrier_path.unlink()
        for options in ((), ("--calendrier", str(nouveau))):
            with self.subTest(options=options):
                code, erreur, sortie, tableur = self.cli("--du", "2025-10-06", "--au", "2025-10-10", *options)
                self.assertEqual(code, 2)
                self.assertIn("2025-2026", erreur)
                self.assertNotIn("Traceback", erreur)
                self.assertFalse(sortie.exists())
                self.assertFalse(tableur.exists())

    def test_fin_seule_choisit_aussi_le_calendrier_passe(self):
        self.ecrire_calendrier("calendrier-2025-2026.json", vacances=[{
            "nom": "Vacances fictives", "debut": "2025-10-07", "fin": "2025-10-08"}])
        self.nouveau_calendrier()
        self.poste(arrivee="2025-10-06", depart="2025-10-10")
        self.presence("2025-10-06", 480)
        code, erreur, _, tableur = self.cli("--au", "2025-10-10")
        self.assertEqual((code, erreur), (0, ""))
        with tableur.open(encoding="utf-8-sig", newline="") as fichier:
            ligne = next(csv.DictReader(fichier, delimiter=";"))
        self.assertEqual((ligne["jours_applicables"], ligne["taux_pct"]), ("3", "33,3"))

    def test_cumul_sans_dates_en_aout_clot_l_annee_terminee(self):
        self.nouveau_calendrier()
        self.poste()
        self.presence("2026-05-04", 480)
        with patch.object(rapport, "date", JourAout):
            code, erreur, sortie, _ = self.cli()
        self.assertEqual((code, erreur), (0, ""))
        self.assertIn("2025-2026", sortie.read_text(encoding="utf-8"))

    def test_cumul_suit_une_nouvelle_rentree_en_aout(self):
        self.ecrire_calendrier("calendrier-2026-2027.json", annee_scolaire="2026-2027",
                              rentree="2026-08-31", fin_annee="2027-07-02", vacances=[])
        with patch.object(rapport, "date", JourRentreeAout), \
                patch.object(rapport, "collecter", side_effect=AssertionError("base inutilisee")):
            code, erreur, sortie, _ = self.cli()
        self.assertEqual(code, 3)
        self.assertIn("31/08/2026", erreur)
        self.assertFalse(sortie.exists())

    def test_calendrier_explicite_seul_definit_l_annee_du_cumul(self):
        self.nouveau_calendrier()
        self.poste()
        self.presence("2026-05-04", 480)
        with patch.object(rapport, "date", JourEditionSuivante):
            code, erreur, sortie, _ = self.cli("--calendrier", str(self.calendrier_path))
        self.assertEqual((code, erreur), (0, ""))
        self.assertIn("2025-2026", sortie.read_text(encoding="utf-8"))

    def test_borne_seule_hors_classe_donne_un_rapport_vide(self):
        self.nouveau_calendrier()
        for option, valeur in (("--du", "2026-07-31"), ("--au", "2026-08-15")):
            with self.subTest(option=option):
                code, erreur, sortie, tableur = self.cli(option, valeur)
                self.assertEqual(code, 3)
                self.assertIn("Aucun jour de classe", erreur)
                self.assertFalse(sortie.exists())
                self.assertFalse(tableur.exists())

    def test_demande_refuse_les_dates_brutes_avant_troncature_et_production(self):
        with patch.object(demande_rapport.er, "produire") as produire:
            with self.assertRaisesRegex(ValueError, "plusieurs années scolaires"):
                demande_rapport.traiter({"du": "2025-09-01", "au": "2026-09-01"})
            produire.assert_not_called()

    def test_demande_vacances_ete_sans_production(self):
        self.nouveau_calendrier()
        with self.dossiers_fictifs(), patch.object(demande_rapport, "date", JourAout), \
                patch.object(demande_rapport.er, "produire") as produire:
            resultat = demande_rapport.traiter({"du": "2026-07-06", "au": "2026-07-31"})
        self.assertEqual(resultat["code"], 2)
        self.assertIn("aucun jour de classe", resultat["message"])
        produire.assert_not_called()

    def test_postes_et_veille_utilisent_la_regle_commune(self):
        cas = ((date(2025, 8, 29), False), (date(2025, 9, 1), True),
               (date(2026, 2, 10), False), (date(2026, 7, 3), True),
               (date(2026, 7, 6), False))
        with patch.object(postes, "calendrier_courant", return_value=str(self.calendrier_path)), \
                patch.object(calendrier, "calendrier_courant", return_value=str(self.calendrier_path)):
            classe = postes.Classe()
            for jour, attendu in cas:
                with self.subTest(jour=jour):
                    self.assertEqual(classe(jour), attendu)
                    self.assertEqual(veille.jour_de_classe(jour), attendu)


if __name__ == "__main__":
    unittest.main(verbosity=2)
