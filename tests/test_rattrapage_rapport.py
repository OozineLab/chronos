"""Parcours quotidien sur fichiers fictifs, sans moteur PDF ni messagerie."""
from contextlib import ExitStack
import os
from pathlib import Path
import sys
from unittest.mock import patch

from test_comptage import DonneesFictives
import envoyer_rapport as er


class RattrapageRapport(DonneesFictives):
    def lancer(self, *options, echecs=(), pdf=True, erreur_mois=False, erreur_cumul=False,
               vide=False, destinataires=("essai@exemple.fr",)):
        def produire(periode):
            mensuel = periode["etiquette"].startswith("mois-")
            if mensuel and vide:
                periode["vide"] = True
                return []
            base = self.dossier / ("occupation-" + periode["etiquette"])
            csv = base.with_suffix(".csv")
            csv.write_text("fictif\n", encoding="ascii")
            if (mensuel and erreur_mois) or (not mensuel and erreur_cumul):
                return []
            if not pdf:
                periode["sans_pdf"] = True
                return [str(csv)]
            cible = base.with_suffix(".pdf")
            cible.write_bytes(b"PDF FICTIF POUR ESSAI SANS RENDU")
            return [str(cible), str(csv)]
        with ExitStack() as pile:
            pile.enter_context(patch.object(er, "DOSSIER_RAPPORTS", str(self.dossier)))
            pile.enter_context(patch.object(er, "journaliser"))
            pile.enter_context(patch.object(er, "deposer"))
            pile.enter_context(patch.object(er, "classement", return_value=[]))
            pile.enter_context(patch.object(er, "destinataires", return_value=list(destinataires)))
            pile.enter_context(patch.dict(os.environ, {"OCC_MAIL_EXPEDITEUR": "chronos@exemple.fr"}))
            pile.enter_context(patch.object(sys, "argv", ["envoyer_rapport.py", "--aujourdhui",
                                                         "2026-11-02", *options]))
            production = pile.enter_context(patch.object(er, "produire", side_effect=produire))
            remise = pile.enter_context(patch.object(er, "remettre", return_value=list(echecs)))
            resultat = er.main()
        return resultat, production, remise

    def test_courriel_refuse_est_rattrape_malgre_le_csv_present(self):
        self.assertEqual(self.lancer(echecs=["essai@exemple.fr"])[0], 1)
        self.assertTrue((self.dossier / "occupation-mois-2026-10.csv").exists())
        code, production, remise = self.lancer()
        self.assertEqual(code, 0)
        self.assertEqual(production.call_count, 2)
        remise.assert_called_once()

    @property
    def preuve(self):
        return self.dossier / "occupation-mois-2026-10.envoye"

    def test_succes_pose_la_preuve_et_le_lendemain_ne_renvoie_rien(self):
        self.assertEqual(self.lancer()[0], 0)
        self.assertEqual(self.preuve.read_text(encoding="ascii"), "mois-2026-10\n")
        code, production, remise = self.lancer()
        self.assertEqual(code, 0)
        production.assert_not_called()
        remise.assert_not_called()

    def test_echec_pdf_envoie_le_csv_mais_ne_bloque_pas_le_rattrapage(self):
        code, _, remise = self.lancer(pdf=False)
        self.assertEqual(code, 1)
        self.assertFalse(self.preuve.exists())
        message = remise.call_args.args[0]
        self.assertTrue(all(p.get_filename().endswith(".csv") for p in message.iter_attachments()))
        self.assertIn("ATTENTION", message.get_body(preferencelist=("plain",)).get_content())
        self.assertEqual(self.lancer()[0], 0)
        self.assertTrue(self.preuve.exists())

    def test_sans_envoi_ne_prouve_pas_une_remise(self):
        code, _, remise = self.lancer("--sans-envoi")
        self.assertEqual(code, 0)
        remise.assert_not_called()
        self.assertFalse(self.preuve.exists())
        self.assertEqual(self.lancer()[2].call_count, 1)

    def test_echec_une_periode_ne_peut_pas_etre_marque_complet(self):
        for option in ("erreur_mois", "erreur_cumul"):
            with self.subTest(option=option):
                code, _, remise = self.lancer(**{option: True})
                self.assertEqual(code, 1)
                self.assertFalse(self.preuve.exists())
                self.assertIn("ATTENTION", remise.call_args.args[0].get_body(
                    preferencelist=("plain",)).get_content())
        self.assertEqual(self.lancer()[0], 0)
        self.assertTrue(self.preuve.exists())

    def test_refus_partiel_reste_un_echec_et_peut_renvoyer_aux_autres(self):
        # Le contrat de remettre renvoie la liste des adresses refusees.
        # Sans transaction SMTP + fichier, pas de garantie "exactement une fois".
        liste = ("accepte@exemple.fr", "refuse@exemple.fr")
        code, _, remise = self.lancer(echecs=[liste[1]], destinataires=liste)
        self.assertEqual(code, 1)
        self.assertEqual(remise.call_args.args[2], list(liste))
        self.assertFalse(self.preuve.exists())
        self.lancer()[2].assert_called_once()

    def test_forcer_invalide_la_preuve_avant_une_tentative_echouee(self):
        self.lancer()
        self.assertEqual(self.lancer("--forcer", echecs=["essai@exemple.fr"])[0], 1)
        self.assertFalse(self.preuve.exists())
        self.lancer()[2].assert_called_once()

    def test_forcer_sans_envoi_la_simple_regeneration_ne_prouve_rien(self):
        self.lancer()
        self.assertEqual(self.lancer("--forcer", "--sans-envoi")[0], 0)
        self.assertFalse(self.preuve.exists())
        self.lancer()[2].assert_called_once()

    def test_mois_vide_ne_produit_pas_le_cumul_et_garde_son_temoin(self):
        code, production, remise = self.lancer(vide=True)
        self.assertEqual(code, 0)
        self.assertEqual(production.call_count, 1)
        remise.assert_not_called()
        self.assertTrue((self.dossier / "occupation-mois-2026-10.vide").exists())
        self.assertFalse(self.preuve.exists())
        self.lancer()[1].assert_not_called()
        self.assertEqual(self.lancer("--forcer")[0], 0)
        self.assertTrue(self.preuve.exists())
        self.assertFalse((self.dossier / "occupation-mois-2026-10.vide").exists())

    def test_ancienne_preuve_partielle_ou_d_un_autre_mois_est_ignoree(self):
        for contenu in (b"", b"mois-2026-09\n", b"mois-2026-10\nINCOMPLET", b"\xff"):
            with self.subTest(contenu=contenu):
                self.preuve.write_bytes(contenu)
                self.lancer()[2].assert_called_once()
                self.assertEqual(self.preuve.read_text(encoding="ascii"), "mois-2026-10\n")

    def test_publication_atomique_echouee_ne_laisse_pas_de_fausse_preuve(self):
        with patch.object(er.os, "replace", side_effect=OSError("disque fictif refuse")):
            self.assertEqual(self.lancer()[0], 1)
        self.assertFalse(self.preuve.exists())
        self.assertFalse(list(self.dossier.glob("tmp*")))
        self.lancer()[2].assert_called_once()

    def test_interruption_apres_remise_ne_fabrique_pas_de_succes(self):
        with patch.object(er, "poser_marque", side_effect=KeyboardInterrupt):
            with self.assertRaises(KeyboardInterrupt):
                self.lancer()
        self.assertFalse(self.preuve.exists())
        self.lancer()[2].assert_called_once()

    def test_periode_demandee_ne_marque_pas_le_mois_automatique(self):
        code, production, remise = self.lancer("--du", "2026-10-01", "--au", "2026-10-31")
        self.assertEqual(code, 0)
        self.assertEqual(production.call_count, 1)
        remise.assert_called_once()
        self.assertFalse(self.preuve.exists())
        self.lancer()[2].assert_called_once()

    def test_depot_seul_ne_touche_pas_a_la_preuve_et_ne_remet_rien(self):
        self.lancer()
        avant = self.preuve.read_bytes()
        with patch.object(er, "depot_seul", return_value=0) as depot:
            code, production, remise = self.lancer("--depot-seul")
        self.assertEqual(code, 0)
        depot.assert_called_once()
        production.assert_not_called()
        remise.assert_not_called()
        self.assertEqual(self.preuve.read_bytes(), avant)
