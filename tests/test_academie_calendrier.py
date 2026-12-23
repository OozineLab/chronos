"""Calendriers d'academies fictives, sans reseau ni configuration de site."""
from datetime import date
import importlib.util
import json
import os
from pathlib import Path
from unittest.mock import patch

from test_comptage import DonneesFictives
import calendrier
import veille


spec = importlib.util.spec_from_file_location(
    "maj_calendrier_essai", Path(calendrier.__file__).with_name("maj-calendrier.py"))
maj = importlib.util.module_from_spec(spec)
spec.loader.exec_module(maj)


class AcademieCalendrier(DonneesFictives):
    def setUp(self):
        super().setUp()
        self.auto = self.dossier / "auto"
        self.auto.mkdir()
        self.code = self.dossier / "code"
        self.code.mkdir()
        reglages = patch.multiple(calendrier, DOSSIER_AUTO=str(self.auto), DOSSIER_CODE=str(self.code))
        reglages.start()
        self.addCleanup(reglages.stop)
        journal = patch.object(maj, "JOURNAL", str(self.dossier / "calendrier.log"))
        journal.start()
        self.addCleanup(journal.stop)
        environnement = patch.dict(os.environ, {"OCC_ACADEMIE": "Academie Fictive B"})
        environnement.start()
        self.addCleanup(environnement.stop)

    def ancien(self, academie="Academie Fictive A", nom="calendrier-zone-a-2026-2027.json"):
        cible = self.auto / nom
        contenu = {"zone": "Zone A", "annee_scolaire": "2026-2027",
                   "rentree": "2026-09-01", "fin_annee": "2027-07-02", "vacances": [],
                   "source": "data.education.gouv.fr, fr-en-calendrier-scolaire, academie de "
                             + academie + ", releve le 2026-09-01 par maj-calendrier.py --auto"}
        cible.write_text(json.dumps(contenu), encoding="utf-8")
        return cible

    def source(self, annee, academie, proxy=None):
        debut = int(annee[:4])
        return [{"description": "Vacances d'ete", "population": "Eleves", "zones": "Zone B",
                 "start_date": "%d-07-03T22:00:00Z" % (debut + 1),
                 "end_date": "%d-08-31T22:00:00Z" % (debut + 1)},
                {"description": "Vacances d'hiver", "zones": "Zone B",
                 "start_date": "%d-02-12T23:00:00Z" % (debut + 1),
                 "end_date": "%d-02-28T23:00:00Z" % (debut + 1)}]

    def lancer(self, source=None, academie="Academie Fictive B"):
        with patch.object(maj, "recuperer", side_effect=source or self.source) as requetes:
            resultat = maj.auto(academie, str(self.auto), jour=date(2026, 11, 10))
        return resultat, requetes

    def test_changement_academie_retente_l_annee_deja_presente(self):
        ancien = self.ancien()
        avant = ancien.read_bytes()
        code, requetes = self.lancer()
        self.assertEqual(code, 0)
        choisi = calendrier.calendrier_courant(jour=date(2026, 11, 10))
        self.assertEqual(calendrier.Calendrier(choisi).zone, "Zone B")
        self.assertIn(("2026-2027", "Academie Fictive B", None),
                      [appel.args for appel in requetes.call_args_list])
        self.assertEqual(ancien.read_bytes(), avant)

    def test_academie_identique_ne_refait_pas_les_fichiers_corriges(self):
        cible = self.ancien(academie="Academie Fictive B")
        donnees = json.loads(cible.read_text())
        donnees["commentaire"] = "Correction manuelle fictive"
        cible.write_text(json.dumps(donnees), encoding="utf-8")
        self.lancer()
        avant = {p.name: p.read_bytes() for p in self.auto.glob("*.json")}
        code, requetes = self.lancer()
        self.assertEqual(code, 0)
        requetes.assert_not_called()
        self.assertEqual(avant, {p.name: p.read_bytes() for p in self.auto.glob("*.json")})

    def test_ancien_fichier_non_identifie_reste_un_choix_manuel(self):
        cible = self.ancien()
        donnees = json.loads(cible.read_text())
        donnees.pop("source")
        cible.write_text(json.dumps(donnees), encoding="utf-8")
        avant = cible.read_bytes()
        self.lancer()
        self.assertEqual(cible.read_bytes(), avant)
        self.assertEqual(calendrier.calendrier_courant(jour=date(2026, 11, 10)), str(cible))

    def test_academie_nouvelle_non_publiee_ne_reprend_pas_l_ancienne(self):
        ancien = self.ancien()
        # Le generique livre ne peut pas masquer l'academie manquante.
        generique = json.loads(ancien.read_text())
        generique.pop("source")
        (self.code / "calendrier-generique.json").write_text(json.dumps(generique), encoding="utf-8")
        self.assertEqual(self.lancer(source=lambda *a: [])[0], 1)
        self.assertNotIn("2026-2027", calendrier.annees_disponibles())
        with self.assertRaisesRegex(ValueError, "académie configurée"):
            calendrier.calendrier_courant(jour=date(2026, 11, 10))
        self.assertTrue(ancien.exists())

    def test_erreur_reseau_conserve_l_ancien_et_ne_signale_pas_un_succes(self):
        ancien = self.ancien()
        avant = ancien.read_bytes()
        def echouer(*a):
            raise OSError("reseau fictif indisponible")
        self.assertEqual(self.lancer(source=echouer)[0], 1)
        self.assertEqual(ancien.read_bytes(), avant)

    def test_publication_refuse_une_cible_existante_meme_illisible(self):
        cible = self.auto / maj.nom_fichier("Academie Fictive B", "2026-2027")
        cible.write_bytes(b"CORRECTION MANUELLE FICTIVE NON JSON")
        self.assertEqual(self.lancer()[0], 1)
        self.assertEqual(cible.read_bytes(), b"CORRECTION MANUELLE FICTIVE NON JSON")
        self.assertFalse(list(self.auto.glob("tmp*")))

    def test_echec_publication_ne_laisse_pas_de_json_partiel(self):
        with patch.object(maj.os, "link", side_effect=OSError("publication fictive refusee")):
            self.assertEqual(self.lancer()[0], 1)
        self.assertEqual(list(self.auto.iterdir()), [])

    def test_annee_suivante_non_publiee_n_invalide_pas_l_annee_courante(self):
        def source(annee, *args):
            return [] if annee == "2027-2028" else self.source(annee, *args)
        self.assertEqual(self.lancer(source=source)[0], 0)
        choisi = calendrier.calendrier_courant(jour=date(2026, 11, 10))
        self.assertEqual(json.loads(Path(choisi).read_text())["academie"], "Academie Fictive B")

    def test_donnees_incompletes_ou_invalides_ne_sont_pas_publiees(self):
        for donnees in ([{"description": "Vacances d'ete"}],
                         [{"description": "Vacances d'hiver", "start_date": "invalide", "end_date": "invalide"}],
                         [{"description": "Vacances d'ete", "start_date": "2020-07-03T22:00:00Z",
                           "end_date": "2020-08-31T22:00:00Z"}]):
            with self.subTest(donnees=donnees):
                self.assertEqual(self.lancer(source=lambda *a: donnees)[0], 1)
                self.assertEqual(list(self.auto.iterdir()), [])

    def test_retour_a_l_ancienne_academie_reutilise_son_fichier(self):
        ancien = self.ancien()
        self.lancer()
        with patch.dict(os.environ, {"OCC_ACADEMIE": "Academie Fictive A"}):
            self.assertEqual(calendrier.calendrier_courant(jour=date(2026, 11, 10)), str(ancien))

    def test_sans_academie_configuree_le_generique_reste_disponible(self):
        cible = self.ancien()
        with patch.dict(os.environ, {"OCC_ACADEMIE": ""}):
            self.assertEqual(calendrier.calendrier_courant(jour=date(2026, 11, 10)), str(cible))
            self.assertEqual(maj.auto("", str(self.auto)), 2)

    def test_meme_zone_mais_academie_differente_garde_les_deux_fichiers(self):
        ancien = self.ancien()
        def meme_zone(*args):
            return [dict(ligne, zones="Zone A") for ligne in self.source(*args)]
        self.assertEqual(self.lancer(source=meme_zone)[0], 0)
        choisi = calendrier.calendrier_courant(jour=date(2026, 11, 10))
        self.assertNotEqual(choisi, str(ancien))
        contenu = json.loads(Path(choisi).read_text())
        self.assertEqual(contenu["academie"], "Academie Fictive B")
        self.assertFalse(calendrier.Calendrier(choisi).est_ouvre(date(2027, 2, 15)))
        self.assertTrue(ancien.exists())

    def test_veille_ne_confond_pas_une_autre_academie_avec_l_annee_disponible(self):
        self.ancien()
        self.assertEqual(veille.calendrier_manquant(date(2026, 11, 10)), "2026-2027")
        self.lancer()
        self.assertIsNone(veille.calendrier_manquant(date(2026, 11, 10)))
