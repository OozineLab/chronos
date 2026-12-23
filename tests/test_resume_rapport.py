"""Resume exact et courriel : fichiers fictifs, aucun SMTP ni PDF reel."""
import contextlib
from datetime import date
import io
import json
import os
from pathlib import Path
import subprocess
import sys
from unittest.mock import patch

from test_comptage import DonneesFictives
import envoyer_rapport as er
import rapport
import resume_rapport as rr


class ResumeRapport(DonneesFictives):
    def preparer(self, minutes=5, minutes_jour=480):
        self.poste()
        self.presence("2026-05-04", minutes)
        self.conn.commit()
        donnees = rapport.collecter(str(self.base), self.cal, date(2026, 5, 4),
                                   date(2026, 5, 4), minutes_jour, 0, True)
        salles = rapport.par_salle(donnees["lignes"], minutes_jour)
        chemin = self.dossier / "fictif.csv"
        rapport.ecrire_csv(chemin, donnees["lignes"])
        rr.ecrire_resume(chemin, donnees, salles)
        return chemin, donnees, salles

    def test_resume_reprend_le_taux_du_rapport_et_sa_journee(self):
        chemin, donnees, salles = self.preparer(minutes_jour=300)
        contenu = json.loads(Path(rr.chemin_resume(chemin)).read_text(encoding="utf-8"))
        self.assertEqual((contenu["minutes_jour"], contenu["salles"][0]["taux"]), (300, 1.7))
        self.assertEqual(contenu["salles"][0]["taux"], salles[0]["taux"])
        self.assertIn("1,7 %", "\n".join(er.classement(chemin, "Fictif", 1)))

    def test_taux_de_salle_pondere_reprend_celui_du_rapport(self):
        self.poste()
        self.poste("PC-AJOUTE", arrivee="2026-05-05")
        self.presence("2026-05-04", 480)
        donnees = self.bilan()
        salles = rapport.par_salle(donnees["lignes"], 480)
        chemin = self.dossier / "pondere.csv"
        rapport.ecrire_csv(chemin, donnees["lignes"])
        rr.ecrire_resume(chemin, donnees, salles)
        self.assertEqual(rr.lire_resume(chemin)[0]["taux"], 20.0)
        self.assertIn("20,0 %", "\n".join(er.classement(chemin, "Fictif", 1)))

    def test_courriel_partage_les_taux_du_html_et_ne_joint_pas_le_json(self):
        chemin, donnees, salles = self.preparer()
        html = rapport.rendre_html(donnees, salles, self.cal)
        self.assertIn("1,0%", html)
        message = er.composer([], [str(chemin)], ["technicien@exemple.fr"])
        self.assertIn("1,0 %", message.get_body().get_content())
        self.assertNotIn("1,2 %", message.get_body().get_content())
        self.assertEqual([p.get_filename() for p in message.iter_attachments()], [chemin.name])

    def test_csv_arrondi_ou_resume_manquant_ne_declenche_aucun_recalcul(self):
        chemin, _, _ = self.preparer()
        Path(rr.chemin_resume(chemin)).unlink()
        with self.assertRaises(FileNotFoundError):
            er.classement(chemin, "Fictif", 1)
        message = er.composer([], [str(chemin)], ["technicien@exemple.fr"])
        self.assertIn("classement indisponible", message.get_body().get_content())
        self.assertNotIn("1,2 %", message.get_body().get_content())

    def test_csv_change_refuse_le_resume_precedent(self):
        chemin, _, _ = self.preparer()
        with chemin.open("a", encoding="utf-8") as fichier:
            fichier.write("\n")
        with self.assertRaisesRegex(ValueError, "différent du CSV"):
            er.classement(chemin, "Fictif", 1)

    def test_formats_et_valeurs_invalides_refuses(self):
        chemin, _, _ = self.preparer()
        cible = Path(rr.chemin_resume(chemin))
        original = json.loads(cible.read_text(encoding="utf-8"))
        cas = [[], {**original, "version": 2}, {**original, "version": True},
               {**original, "salles": None}]
        for cle, valeur in (("taux", float("nan")), ("taux", -1), ("taux", True),
                            ("nb_postes", 0), ("jours_applicables", -1), ("salle", "")):
            cas.append({**original, "salles": [{**original["salles"][0], cle: valeur}]})
        cas.append({**original, "salles": original["salles"] * 2})
        for contenu in cas:
            with self.subTest(contenu=contenu):
                cible.write_text(json.dumps(contenu), encoding="utf-8")
                with self.assertRaises(ValueError):
                    rr.lire_resume(chemin)

    def test_ecriture_atomique_et_nettoyage_si_remplacement_echoue(self):
        chemin, donnees, salles = self.preparer()
        rr.invalider_resume(chemin)
        with patch.object(rr.os, "replace", side_effect=OSError("remplacement simule")):
            with self.assertRaises(OSError):
                rr.ecrire_resume(chemin, donnees, salles)
        self.assertFalse(Path(rr.chemin_resume(chemin)).exists())

    def test_date_invalide_invalide_aussi_un_ancien_resume(self):
        chemin, _, _ = self.preparer()
        cible = Path(rr.chemin_resume(chemin))
        precedent = cible.read_bytes()
        for options in ([], ["--resume-json"]):
            cible.write_bytes(precedent)
            args = ["rapport.py", "--du", "date-invalide", "--csv", str(chemin), *options]
            with patch.object(sys, "argv", args), contextlib.redirect_stderr(io.StringIO()):
                with self.assertRaises(SystemExit) as erreur:
                    rapport.main()
            self.assertEqual(erreur.exception.code, 2)
            self.assertFalse(cible.exists())
        self.assertEqual(list(self.dossier.glob(".resume-*.tmp")), [])

    def test_cli_publie_apres_le_csv_et_invalide_sur_periode_refusee(self):
        chemin, _, _ = self.preparer()
        args = ["rapport.py", "--base", str(self.base), "--calendrier", str(self.calendrier_path),
                "--du", "2026-05-04", "--au", "2026-05-04", "--csv", str(chemin),
                "--sortie", str(self.dossier / "rapport.html"), "--resume-json"]
        with patch.object(sys, "argv", args), contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(rapport.main(), 0)
        self.assertEqual(rr.lire_resume(chemin)[0]["taux"], 1.0)
        args[args.index("--au") + 1] = "2026-09-01"
        with patch.object(sys, "argv", args), contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(rapport.main(), 2)
        self.assertFalse(Path(rr.chemin_resume(chemin)).exists())

    def test_cli_periode_vide_ne_garde_pas_un_resume(self):
        chemin, _, _ = self.preparer()
        args = ["rapport.py", "--base", str(self.base), "--calendrier", str(self.calendrier_path),
                "--du", "2026-07-06", "--au", "2026-07-07", "--csv", str(chemin),
                "--sortie", str(self.dossier / "rapport.html"), "--resume-json"]
        with patch.object(sys, "argv", args), contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(rapport.main(), 3)
        self.assertFalse(Path(rr.chemin_resume(chemin)).exists())

    def test_echec_du_csv_ne_garde_pas_le_resume_precedent(self):
        chemin, _, _ = self.preparer()
        args = ["rapport.py", "--base", str(self.base), "--calendrier", str(self.calendrier_path),
                "--du", "2026-05-04", "--au", "2026-05-04", "--csv", str(chemin),
                "--sortie", str(self.dossier / "rapport.html"), "--resume-json"]
        with patch.object(sys, "argv", args), patch.object(rapport, "ecrire_csv", side_effect=OSError("disque simule")), \
                contextlib.redirect_stdout(io.StringIO()):
            with self.assertRaises(OSError):
                rapport.main()
        self.assertFalse(Path(rr.chemin_resume(chemin)).exists())

    def test_vrai_processus_rapport_publie_un_resume_lisible(self):
        chemin, _, _ = self.preparer()
        configuration = self.dossier / "vide.env"
        configuration.write_text("", encoding="ascii")
        environnement = dict(os.environ, OCC_CONFIG=str(configuration), OCC_BASE=str(self.base),
                             ProgramData=str(self.dossier / "programdata"))
        commande = [sys.executable, "-B", rapport.__file__, "--base", str(self.base),
                    "--calendrier", str(self.calendrier_path), "--du", "2026-05-04", "--au", "2026-05-04",
                    "--sortie", str(self.dossier / "rapport.html"), "--csv", str(chemin), "--resume-json"]
        resultat = subprocess.run(commande, env=environnement, capture_output=True, text=True, timeout=20)
        self.assertEqual(resultat.returncode, 0, resultat.stderr)
        self.assertEqual(rr.lire_resume(chemin)[0]["taux"], 1.0)

    def test_python_du_script_linux_utilise_le_resume_commun(self):
        chemin, _, _ = self.preparer()
        source = Path(er.__file__).with_name("envoyer-rapport.sh").read_text(encoding="utf-8")
        code = source.split("<<'PY'\n", 1)[1].rsplit("\nPY", 1)[0]
        for absent in (False, True):
            if absent:
                Path(rr.chemin_resume(chemin)).unlink()
            with patch("smtplib.SMTP") as smtp, patch.object(sys, "path", list(sys.path)), \
                    patch.object(sys, "argv", ["-", "technicien@exemple.fr", "chronos@services.exemple.fr", "", str(chemin) + "|Fictif"]), \
                    contextlib.redirect_stdout(io.StringIO()):
                exec(compile(code, "envoyer-rapport.sh:<python>", "exec"), {"__name__": "__main__"})
                message = smtp.return_value.__enter__.return_value.send_message.call_args.args[0]
            self.assertIn("classement indisponible" if absent else "1,0 %", message.get_body().get_content())
            self.assertNotIn("1,2 %", message.get_body().get_content())

    def test_producteur_invalide_avant_un_echec_ou_delai(self):
        chemin, _, _ = self.preparer()
        cible = self.dossier / "occupation-fictive.resume.json"
        periode = {"etiquette": "fictive", "libelle": "Fictif", "du": None, "au": None}
        for resultat in (subprocess.CompletedProcess([], 2, "", "dates invalides"),
                         subprocess.CompletedProcess([], 3, "", ""),
                         subprocess.TimeoutExpired([], 600)):
            cible.write_text("ANCIEN_RESUME", encoding="ascii")
            with patch.object(er, "DOSSIER_RAPPORTS", str(self.dossier)), \
                    patch.object(er.subprocess, "run") as executer:
                if isinstance(resultat, Exception):
                    executer.side_effect = resultat
                    with self.assertRaises(subprocess.TimeoutExpired):
                        er.produire(dict(periode))
                else:
                    executer.return_value = resultat
                    self.assertEqual(er.produire(dict(periode)), [])
                self.assertIn("--resume-json", executer.call_args.args[0])
            self.assertFalse(cible.exists())

    def test_producteur_ne_joint_que_pdf_csv_et_relit_un_resume_frais(self):
        self.preparer()
        periode = {"etiquette": "fictive", "libelle": "Fictif", "du": date(2026, 5, 4), "au": date(2026, 5, 4)}
        def executer(commande, **kwargs):
            commande += ["--base", str(self.base), "--calendrier", str(self.calendrier_path)]
            sortie = io.StringIO()
            with patch.object(sys, "argv", commande[1:]), contextlib.redirect_stdout(sortie):
                code = rapport.main()
            return subprocess.CompletedProcess(commande, code, sortie.getvalue(), "")
        with patch.object(er, "DOSSIER_RAPPORTS", str(self.dossier)), \
                patch.object(er.subprocess, "run", side_effect=executer), \
                patch.object(er, "html_vers_pdf", return_value=True):
            fichiers = er.produire(periode)
        self.assertEqual([Path(f).suffix for f in fichiers], [".pdf", ".csv"])
        self.assertEqual(rr.lire_resume(fichiers[1])[0]["taux"], 1.0)
