"""Transactions et redemarrages sur de petites bases fictives."""
import sqlite3
import threading
import os
from pathlib import Path
import subprocess
import sys
from contextlib import closing

from datetime import datetime
from test_comptage import DonneesFictives
import journal


class ConnexionObservee:
    def __init__(self, connexion, intercepter, apres_commit=None):
        self.connexion = connexion
        self.intercepter = intercepter
        self.apres_commit = apres_commit

    def __getattr__(self, nom):
        return getattr(self.connexion, nom)

    def __enter__(self):
        self.connexion.__enter__()
        return self

    def __exit__(self, *args):
        resultat = self.connexion.__exit__(*args)
        if args[0] is None and self.apres_commit:
            self.apres_commit()
        return resultat

    def executemany(self, sql, valeurs):
        return self.intercepter(self.connexion, sql, valeurs)


class TransactionsJournal(DonneesFictives):
    instant = datetime(2026, 5, 4, 10, 0).timestamp()

    def test_export_echoue_ne_peut_pas_annuler_un_lot_de_minutes(self):
        presence_ecrite = threading.Event()
        liberer = threading.Event()
        export_demarre = threading.Event()
        export_termine = threading.Event()
        erreurs_ecriture, erreurs_export = [], []

        def intercepter(connexion, sql, valeurs):
            if "INSERT INTO parc" in sql:
                raise sqlite3.OperationalError("export fictif refuse")
            resultat = connexion.executemany(sql, valeurs)
            if "INSERT INTO presence" in sql:
                presence_ecrite.set()
                if not liberer.wait(3):
                    raise AssertionError("Ecriture de test non liberee")
            return resultat

        with self.journal_ouvert() as j:
            j._conn = ConnexionObservee(j._conn, intercepter)
            j.noter_activite("PC-FICTIF", "SalleFictive", self.instant)
            def ecrire():
                try:
                    j.ecrire()
                except Exception as erreur:
                    erreurs_ecriture.append(erreur)
            def exporter():
                export_demarre.set()
                try:
                    j.maj_parc({"PC-FICTIF": "SalleFictive"})
                except Exception as erreur:
                    erreurs_export.append(erreur)
                finally:
                    export_termine.set()
            fil_ecriture = threading.Thread(target=ecrire)
            fil_export = threading.Thread(target=exporter)
            fil_ecriture.start()
            try:
                self.assertTrue(presence_ecrite.wait(3))
                fil_export.start()
                self.assertTrue(export_demarre.wait(3))
                # Ancien code : l'export annule la transaction encore ouverte.
                # Nouveau code : l'export attend le commit du lot.
                export_termine.wait(0.2)
            finally:
                liberer.set()
                fil_ecriture.join(timeout=3)
                if fil_export.ident is not None:
                    fil_export.join(timeout=3)
            self.assertFalse(fil_ecriture.is_alive())
            self.assertFalse(fil_export.is_alive())
            self.assertEqual(erreurs_ecriture, [])
            self.assertEqual(len(erreurs_export), 1)
            self.assertIsInstance(erreurs_export[0], sqlite3.OperationalError)
        with closing(sqlite3.connect(self.dossier / "journal.sqlite")) as connexion:
            self.assertEqual(connexion.execute("SELECT SUM(minutes) FROM presence").fetchone()[0], 5)
            self.assertEqual(connexion.execute("SELECT COUNT(*) FROM inventaire").fetchone()[0], 0)

    def test_fermeture_attend_le_fil_avant_de_fermer_la_connexion(self):
        presence_ecrite, liberer, terminee = threading.Event(), threading.Event(), threading.Event()
        erreurs = []
        j = journal.Journal(str(self.dossier / "journal.sqlite"), periode_ecriture=0.01)
        def intercepter(connexion, sql, valeurs):
            resultat = connexion.executemany(sql, valeurs)
            if "INSERT INTO presence" in sql:
                presence_ecrite.set()
                if not liberer.wait(3):
                    raise AssertionError("Fil de test non libere")
            return resultat
        j._conn = ConnexionObservee(j._conn, intercepter)
        j.noter_activite("PC-FICTIF", "SalleFictive", self.instant)
        def fermer():
            try:
                j.fermer()
            except Exception as erreur:
                erreurs.append(erreur)
            finally:
                terminee.set()
        fil = threading.Thread(target=fermer)
        try:
            self.assertTrue(presence_ecrite.wait(3))
            fil.start()
            self.assertTrue(j._arret.wait(3))
            self.assertFalse(terminee.is_set())
        finally:
            liberer.set()
            if fil.ident is not None:
                fil.join(timeout=3)
            else:
                j.fermer()
        self.assertFalse(fil.is_alive())
        self.assertFalse(j._fil.is_alive())
        self.assertEqual(erreurs, [])
        with closing(sqlite3.connect(j.chemin)) as connexion:
            self.assertEqual(connexion.execute("SELECT SUM(minutes) FROM presence").fetchone()[0], 5)


class JournalDurable(DonneesFictives):
    instant = datetime(2026, 5, 4, 10, 0).timestamp()

    def lire(self, sql, nom="journal.sqlite"):
        with closing(sqlite3.connect(self.dossier / nom)) as connexion:
            return connexion.execute(sql).fetchall()

    def test_redemarrage_creneau_suivant_compte_encore(self):
        with self.journal_ouvert() as j:
            j.noter_activite("PC-FICTIF", "SalleFictive", self.instant)
        with self.journal_ouvert() as j:
            self.assertFalse(j.noter_activite("PC-FICTIF", "SalleFictive", self.instant + 20))
            self.assertTrue(j.noter_activite("PC-FICTIF", "SalleFictive", self.instant + 300))
        self.assertEqual(self.lire("SELECT SUM(minutes) FROM presence"), [(10,)])

    def test_changement_de_salle_ne_recompte_pas_le_meme_creneau(self):
        with self.journal_ouvert() as j:
            j.noter_activite("PC-FICTIF", "SalleA", self.instant)
        with self.journal_ouvert() as j:
            self.assertFalse(j.noter_activite("PC-FICTIF", "SalleB", self.instant + 10))
        self.assertEqual(self.lire("SELECT salle, minutes FROM presence"), [("SalleA", 5)])

    def test_plusieurs_creneaux_dans_un_lot_un_seul_marqueur(self):
        with self.journal_ouvert() as j:
            for delta in (0, 300, 600):
                self.assertTrue(j.noter_activite("PC-FICTIF", "SalleFictive", self.instant + delta))
            self.assertEqual(j.ecrire(), 1)
        self.assertEqual(self.lire("SELECT SUM(minutes) FROM presence"), [(15,)])
        self.assertEqual(self.lire("SELECT poste, creneau FROM dernier_creneau"),
                         [("PC-FICTIF", int((self.instant + 600) // 300))])

    def test_creneau_ancien_ignore_apres_un_recul_d_horloge(self):
        with self.journal_ouvert() as j:
            j.noter_activite("PC-FICTIF", "SalleFictive", self.instant + 300)
            self.assertFalse(j.noter_activite("PC-FICTIF", "SalleFictive", self.instant))
        self.assertEqual(self.lire("SELECT SUM(minutes) FROM presence"), [(5,)])

    def test_deux_connexions_ne_valident_pas_deux_fois_le_meme_creneau(self):
        with self.journal_ouvert() as premier, self.journal_ouvert() as second:
            premier.noter_activite("PC-FICTIF", "SalleA", self.instant)
            second.noter_activite("PC-FICTIF", "SalleB", self.instant)
            self.assertEqual(premier.ecrire(), 1)
            self.assertEqual(second.ecrire(), 0)
            self.assertFalse(second.noter_activite("PC-FICTIF", "SalleB", self.instant + 10))
        self.assertEqual(self.lire("SELECT salle, minutes FROM presence"), [("SalleA", 5)])

    def test_echec_du_marqueur_annule_les_minutes_et_permet_de_reessayer(self):
        refuser = [True]
        def intercepter(connexion, sql, valeurs):
            if "INSERT INTO dernier_creneau" in sql and refuser[0]:
                refuser[0] = False
                raise sqlite3.OperationalError("ecriture du marqueur refusee")
            return connexion.executemany(sql, valeurs)
        with self.journal_ouvert() as j:
            j._conn = ConnexionObservee(j._conn, intercepter)
            j.noter_activite("PC-FICTIF", "SalleFictive", self.instant)
            j.noter_activite("PC-FICTIF", "SalleFictive", self.instant + 300)
            with self.assertRaises(sqlite3.OperationalError):
                j.ecrire()
            self.assertEqual(self.lire("SELECT COUNT(*) FROM presence"), [(0,)])
            self.assertEqual(self.lire("SELECT COUNT(*) FROM dernier_creneau"), [(0,)])
            self.assertEqual(j.ecrire(), 1)
        self.assertEqual(self.lire("SELECT SUM(minutes) FROM presence"), [(10,)])

    def test_erreur_apres_commit_ne_recompte_pas_au_reessai(self):
        refuser = [True]
        def apres_commit():
            if refuser[0]:
                refuser[0] = False
                raise sqlite3.OperationalError("reponse du commit perdue")
        with self.journal_ouvert() as j:
            j._conn = ConnexionObservee(j._conn, lambda c, s, v: c.executemany(s, v), apres_commit)
            j.noter_activite("PC-FICTIF", "SalleFictive", self.instant)
            with self.assertRaises(sqlite3.OperationalError):
                j.ecrire()
            self.assertEqual(j.ecrire(), 0)
        self.assertEqual(self.lire("SELECT SUM(minutes) FROM presence"), [(5,)])

    def test_base_verrouillee_garde_le_lot_pour_le_prochain_essai(self):
        with self.journal_ouvert() as j:
            j._conn.execute("PRAGMA busy_timeout=30")
            j.noter_activite("PC-FICTIF", "SalleFictive", self.instant)
            with closing(sqlite3.connect(j.chemin)) as autre:
                autre.execute("BEGIN IMMEDIATE")
                with self.assertRaises(sqlite3.OperationalError):
                    j.ecrire()
                autre.rollback()
            j.ecrire()
        self.assertEqual(self.lire("SELECT SUM(minutes) FROM presence"), [(5,)])

    def test_plein_ecran_note_pendant_un_echec_reste_en_attente(self):
        refuser = [True]
        with self.journal_ouvert() as j:
            def intercepter(connexion, sql, valeurs):
                if "INSERT INTO presence" in sql and refuser[0]:
                    refuser[0] = False
                    j.noter_plein_ecran(self.instant)
                    raise sqlite3.OperationalError("ecriture fictive refusee")
                return connexion.executemany(sql, valeurs)
            j._conn = ConnexionObservee(j._conn, intercepter)
            j.noter_activite("PC-FICTIF", "SalleFictive", self.instant)
            with self.assertRaises(sqlite3.OperationalError):
                j.ecrire()
            j.ecrire()
        self.assertEqual(self.lire("SELECT jour FROM plein_ecran_debut"), [("2026-05-04",)])

    def test_ancienne_base_ajout_seul_de_la_table_sans_recrire_les_minutes(self):
        chemin = self.dossier / "journal.sqlite"
        with closing(sqlite3.connect(chemin)) as connexion:
            connexion.executescript(journal.SCHEMA)
            connexion.execute("DROP TABLE dernier_creneau")
            connexion.execute("INSERT INTO presence VALUES ('2026-05-04','PC-FICTIF','SalleFictive',120)")
            connexion.commit()
        with self.journal_ouvert() as j:
            self.assertEqual(self.lire("SELECT SUM(minutes) FROM presence"), [(120,)])
            self.assertEqual(self.lire("SELECT COUNT(*) FROM dernier_creneau"), [(0,)])
            j.noter_activite("PC-FICTIF", "SalleFictive", self.instant)
        with self.journal_ouvert() as j:
            self.assertFalse(j.noter_activite("PC-FICTIF", "SalleFictive", self.instant))
        self.assertEqual(self.lire("SELECT SUM(minutes) FROM presence"), [(125,)])

    def test_copie_sqlite_conserve_minutes_et_marqueur_ensemble(self):
        with self.journal_ouvert() as j:
            j.noter_activite("PC-FICTIF", "SalleFictive", self.instant)
            j.ecrire()
            with closing(sqlite3.connect(j.chemin)) as source, \
                    closing(sqlite3.connect(self.dossier / "copie.sqlite")) as cible:
                source.backup(cible)
        with self.journal_ouvert("copie.sqlite") as j:
            self.assertFalse(j.noter_activite("PC-FICTIF", "SalleFictive", self.instant))
        self.assertEqual(self.lire("SELECT SUM(minutes) FROM presence", "copie.sqlite"), [(5,)])

    def lancer_interruption(self, ecrire):
        configuration = self.dossier / "vide.env"
        configuration.write_text("", encoding="ascii")
        environnement = dict(os.environ, OCC_CONFIG=str(configuration),
                             ProgramData=str(self.dossier / "programdata"))
        code = ("import sys,os; sys.path.insert(0,sys.argv[1]); from journal import Journal; "
                "j=Journal(sys.argv[2],periode_ecriture=3600); "
                "j.noter_activite('PC-FICTIF','SalleFictive',float(sys.argv[3])); "
                + ("j.ecrire(); " if ecrire else "") + "os._exit(0)")
        resultat = subprocess.run([sys.executable, "-B", "-c", code, str(Path(journal.__file__).parent),
                                   str(self.dossier / "journal.sqlite"), str(self.instant)],
                                  env=environnement, capture_output=True, text=True, timeout=15)
        self.assertEqual(resultat.returncode, 0, resultat.stderr)

    def test_interruption_apres_commit_ne_recompte_pas(self):
        self.lancer_interruption(ecrire=True)
        with self.journal_ouvert() as j:
            self.assertFalse(j.noter_activite("PC-FICTIF", "SalleFictive", self.instant))
        self.assertEqual(self.lire("SELECT SUM(minutes) FROM presence"), [(5,)])

    def test_interruption_avant_ecriture_peut_perdre_le_tampon_documente(self):
        self.lancer_interruption(ecrire=False)
        self.assertEqual(self.lire("SELECT COUNT(*) FROM presence"), [(0,)])
        with self.journal_ouvert() as j:
            self.assertTrue(j.noter_activite("PC-FICTIF", "SalleFictive", self.instant))
        self.assertEqual(self.lire("SELECT SUM(minutes) FROM presence"), [(5,)])
