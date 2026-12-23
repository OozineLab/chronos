"""Reconnaissance des schemas et restauration sur bases strictement fictives."""
from contextlib import closing
from datetime import date, datetime
import sqlite3
import zipfile
from unittest.mock import patch

from test_comptage import DonneesFictives
import journal
import postes
import sauvegarde
import schema_base as schema


class SchemaBase(DonneesFictives):
    def version(self, chemin=None):
        with closing(sqlite3.connect(chemin or self.base)) as connexion:
            return connexion.execute("PRAGMA user_version").fetchone()[0]

    def test_collecteur_refuse_version_future_sans_modifier_base(self):
        self.conn.execute("PRAGMA user_version=999")
        self.conn.commit()
        self.conn.close()
        avant = self.base.read_bytes()
        instance = None
        try:
            with self.assertRaisesRegex(ValueError, "version"):
                instance = journal.Journal(str(self.base), periode_ecriture=3600)
        finally:
            if instance is not None:
                instance.fermer()
        self.assertEqual(self.base.read_bytes(), avant)
        self.assertEqual(self.version(), 999)

    def test_lecture_base_ancienne_ne_numerote_pas_et_ne_change_pas_les_mesures(self):
        self.poste()
        self.presence("2026-05-04", 30)
        self.conn.commit()
        self.conn.close()
        avant = self.base.read_bytes()
        with closing(schema.ouvrir_lecture(self.base)) as connexion:
            self.assertEqual(connexion.execute("SELECT SUM(minutes) FROM presence").fetchone()[0], 30)
            self.assertEqual(schema.verifier_schema(connexion), 0)
        self.assertEqual(self.version(), 0)
        self.assertEqual(self.base.read_bytes(), avant)

    def test_collecteur_numerote_ancienne_base_sans_recrire_les_mesures(self):
        self.poste()
        self.presence("2026-05-04", 30)
        self.conn.commit()
        self.conn.close()
        j = journal.Journal(str(self.base), periode_ecriture=3600)
        j.fermer()
        self.assertEqual(self.version(), schema.VERSION)
        with closing(schema.ouvrir_lecture(self.base)) as connexion:
            self.assertEqual(connexion.execute("SELECT SUM(minutes) FROM presence").fetchone()[0], 30)

    def test_base_historique_minimale_reste_lisible_et_completable(self):
        for table in ("inventaire", "signal", "plein_ecran_debut", "dernier_creneau"):
            self.conn.execute("DROP TABLE " + table)
        self.poste()
        self.presence("2026-05-04", 5)
        self.conn.commit()
        self.assertEqual(sauvegarde.verifier_base(str(self.base)), 1)
        self.assertEqual(self.ligne()["minutes"], 5)
        self.conn.close()
        j = journal.Journal(str(self.base), periode_ecriture=3600)
        j.fermer()
        with closing(schema.ouvrir_lecture(self.base)) as connexion:
            self.assertEqual(schema.verifier_schema(connexion), schema.VERSION)
            self.assertEqual(connexion.execute("SELECT SUM(minutes) FROM presence").fetchone()[0], 5)

    def test_nouvelle_base_est_numerotee_et_reouverte(self):
        cible = self.dossier / "nouvelle.sqlite"
        for _ in range(2):
            j = journal.Journal(str(cible), periode_ecriture=3600)
            j.fermer()
        self.assertEqual(self.version(cible), schema.VERSION)

    def test_version_courante_incomplete_n_est_pas_reparee_silencieusement(self):
        self.conn.execute("PRAGMA user_version=1")
        self.conn.execute("DROP TABLE signal")
        self.conn.commit()
        with self.assertRaisesRegex(schema.SchemaIncompatible, "incomplet"):
            schema.verifier_schema(self.conn)

    def test_schemas_inconnus_refuses_avant_ajout_ou_numerotation(self):
        for sql in ("ALTER TABLE presence ADD COLUMN inconnu TEXT",
                    "CREATE TABLE inconnue (valeur TEXT)",
                    "CREATE VIEW vue AS SELECT * FROM presence",
                    "CREATE INDEX inconnu ON presence(minutes)",
                    "CREATE TRIGGER inconnu AFTER INSERT ON presence BEGIN SELECT 1; END"):
            with self.subTest(sql=sql), closing(sqlite3.connect(":memory:")) as connexion:
                connexion.executescript(journal.SCHEMA)
                connexion.execute(sql)
                connexion.commit()
                avant = connexion.execute("SELECT type,name,sql FROM sqlite_master ORDER BY name").fetchall()
                with self.assertRaises(schema.SchemaIncompatible):
                    schema.initialiser_schema(connexion)
                self.assertEqual(connexion.execute("PRAGMA user_version").fetchone()[0], 0)
                self.assertEqual(connexion.execute("SELECT type,name,sql FROM sqlite_master ORDER BY name").fetchall(), avant)

    def test_cles_et_types_faux_refuses(self):
        for remplacement in ("minutes TEXT NOT NULL DEFAULT 0", "minutes INTEGER DEFAULT 0",
                             "minutes INTEGER NOT NULL DEFAULT 0 CHECK(minutes < 10)",
                             "minutes INTEGER NOT NULL DEFAULT 0 REFERENCES parc(poste)",
                             "minutes INTEGER NOT NULL DEFAULT 0 COLLATE NOCASE"):
            with self.subTest(remplacement=remplacement), closing(sqlite3.connect(":memory:")) as connexion:
                connexion.executescript(journal.SCHEMA.replace("minutes INTEGER NOT NULL DEFAULT 0", remplacement))
                with self.assertRaises(schema.SchemaIncompatible):
                    schema.verifier_schema(connexion)

    def test_definition_equivalente_acceptee_sans_ignorer_les_litteraux(self):
        with closing(sqlite3.connect(":memory:")) as connexion:
            connexion.executescript(journal.SCHEMA.replace("TEXT NOT NULL", "text /* fictif */ not\nnull"))
            self.assertEqual(schema.verifier_schema(connexion), 0)
        self.assertNotEqual(schema._definition("DEFAULT 'a b'"), schema._definition("DEFAULT 'ab'"))

    def test_index_equivalent_accepte_mais_unique_ou_partiel_refuse(self):
        for ajout, valide in (("", True), (" WHERE minutes > 0", False)):
            with self.subTest(ajout=ajout), closing(sqlite3.connect(":memory:")) as connexion:
                connexion.executescript(journal.SCHEMA)
                connexion.execute("DROP INDEX idx_presence_jour")
                connexion.execute("CREATE INDEX idx_presence_jour ON presence ( jour )" + ajout)
                if valide:
                    self.assertEqual(schema.verifier_schema(connexion), 0)
                else:
                    with self.assertRaises(schema.SchemaIncompatible):
                        schema.verifier_schema(connexion)
        self.conn.execute("DROP INDEX idx_presence_jour")
        self.conn.execute("CREATE UNIQUE INDEX idx_presence_jour ON presence(jour)")
        with self.assertRaises(schema.SchemaIncompatible):
            schema.verifier_schema(self.conn)

    def test_initialisation_annulee_ne_laisse_ni_tables_ni_version(self):
        with closing(sqlite3.connect(":memory:")) as connexion:
            class RefusNumerotation:
                def __getattr__(self, nom):
                    return getattr(connexion, nom)
                def execute(self, sql):
                    if sql.startswith("PRAGMA user_version ="):
                        raise sqlite3.OperationalError("refus fictif")
                    return connexion.execute(sql)
            with self.assertRaises(sqlite3.OperationalError):
                schema.initialiser_schema(RefusNumerotation())
            self.assertEqual(connexion.execute("SELECT name FROM sqlite_master").fetchall(), [])
            self.assertEqual(connexion.execute("PRAGMA user_version").fetchone()[0], 0)

    def test_lecture_ne_cree_pas_une_base_absente_et_refuse_une_base_vide(self):
        absente = self.dossier / "absente.sqlite"
        with self.assertRaises(sqlite3.OperationalError):
            schema.ouvrir_lecture(absente)
        self.assertFalse(absente.exists())
        with closing(sqlite3.connect(absente)):
            pass
        with self.assertRaises(schema.SchemaIncompatible):
            schema.ouvrir_lecture(absente)

    def test_chemin_avec_caracteres_uri_est_ouvert_en_lecture_seule(self):
        cible = self.dossier / "base # % fictive.sqlite"
        with closing(sqlite3.connect(cible)) as connexion:
            connexion.executescript(journal.SCHEMA)
        with closing(schema.ouvrir_lecture(cible)) as connexion:
            with self.assertRaises(sqlite3.OperationalError):
                connexion.execute("DELETE FROM parc")

    def test_lecteurs_et_validation_sauvegarde_refusent_version_future(self):
        self.conn.execute("PRAGMA user_version=999")
        self.conn.commit()
        for lire in (lambda: self.bilan(),
                     lambda: postes.lire(str(self.base), date(2026, 5, 7)),
                     lambda: sauvegarde.verifier_base(str(self.base))):
            with self.subTest(lire=lire), self.assertRaises(schema.SchemaIncompatible):
                lire()

    def test_copie_sqlite_conserve_la_version(self):
        self.conn.close()
        j = journal.Journal(str(self.base), periode_ecriture=3600)
        j.fermer()
        cible = self.dossier / "copie.sqlite"
        with closing(schema.ouvrir_lecture(self.base)) as source, closing(sqlite3.connect(cible)) as sortie:
            source.backup(sortie)
        self.assertEqual(self.version(cible), schema.VERSION)
        self.assertEqual(sauvegarde.verifier_base(str(cible)), 0)

    def test_archive_future_refusee_avant_modification_de_la_base_courante(self):
        source = self.dossier / "future.sqlite"
        with closing(sqlite3.connect(source)) as connexion:
            connexion.executescript(journal.SCHEMA)
            connexion.execute("PRAGMA user_version=999")
        archive = self.dossier / "future.zip"
        with zipfile.ZipFile(archive, "w") as sortie:
            sortie.write(source, "occupation.sqlite")
        self.conn.close()
        avant = self.base.read_bytes()
        with patch.object(sauvegarde, "collecteur_repond", return_value=False), \
                patch.object(sauvegarde, "poser") as poser:
            with self.assertRaises(schema.SchemaIncompatible):
                sauvegarde.restaurer(str(archive), str(self.base), reglages=True)
            poser.assert_not_called()
        self.assertEqual(self.base.read_bytes(), avant)
        self.assertFalse(list(self.dossier.glob("*.avant-restauration-*")))

    def test_base_courante_future_refusee_avant_remplacement(self):
        archive = self.dossier / "ancienne.zip"
        self.conn.close()
        with zipfile.ZipFile(archive, "w") as sortie:
            sortie.write(self.base, "occupation.sqlite")
        with closing(sqlite3.connect(self.base)) as connexion:
            connexion.execute("PRAGMA user_version=999")
        avant = self.base.read_bytes()
        with patch.object(sauvegarde, "collecteur_repond", return_value=False), \
                patch.object(sauvegarde, "poser") as poser:
            with self.assertRaises(schema.SchemaIncompatible):
                sauvegarde.restaurer(str(archive), str(self.base))
            poser.assert_not_called()
        self.assertEqual(self.base.read_bytes(), avant)
        self.assertFalse(list(self.dossier.glob("*.avant-restauration-*")))

    def test_restauration_versionnee_conserve_version_et_ancienne_base(self):
        self.poste()
        self.presence("2026-05-04", 30)
        self.conn.commit()
        self.conn.close()
        source = self.dossier / "versionnee.sqlite"
        with closing(sqlite3.connect(self.base)) as entree, closing(sqlite3.connect(source)) as sortie:
            entree.backup(sortie)
            sortie.execute("PRAGMA user_version=1")
        archive = self.dossier / "versionnee.zip"
        with zipfile.ZipFile(archive, "w") as sortie:
            sortie.write(source, "occupation.sqlite")
        with patch.object(sauvegarde, "collecteur_repond", return_value=False), patch.object(sauvegarde, "noter"):
            self.assertEqual(sauvegarde.restaurer(str(archive), str(self.base)), 0)
        self.assertEqual(self.version(), 1)
        gardees = list(self.dossier.glob("*.avant-restauration-*"))
        self.assertEqual(len(gardees), 1)
        self.assertEqual(self.version(gardees[0]), 0)
        with closing(schema.ouvrir_lecture(self.base)) as connexion:
            self.assertEqual(connexion.execute("SELECT SUM(minutes) FROM presence").fetchone()[0], 30)

    def test_sauvegarde_complete_conserve_versions_sans_numeroter_la_source(self):
        self.conn.close()
        for version in (0, 1):
            with self.subTest(version=version):
                with closing(sqlite3.connect(self.base)) as connexion:
                    connexion.execute("PRAGMA user_version=%d" % version)
                with patch.multiple(sauvegarde, DONNEES=str(self.dossier),
                                    DOSSIER_LOCAL=str(self.dossier / "sauvegardes"),
                                    ETAT=str(self.dossier / "etat.json"),
                                    MAPPING=str(self.dossier / "mapping-fictif.json"),
                                    CONFIG=str(self.dossier / "configuration-fictive.env"),
                                    FICHE=str(self.dossier / "fiche-fictive.psd1")), \
                        patch.object(sauvegarde, "noter"):
                    self.assertEqual(sauvegarde.sauvegarder(str(self.base), "", datetime(2026, 5, 7 + version)), 0)
                self.assertEqual(self.version(), version)
                archive = self.dossier / "sauvegardes" / ("chronos-sauvegarde-2026-05-%02d.zip" % (7 + version))
                copie = self.dossier / ("extraite-%d.sqlite" % version)
                with zipfile.ZipFile(archive) as entree:
                    copie.write_bytes(entree.read("occupation.sqlite"))
                self.assertEqual(self.version(copie), version)
