"""Contrat du stockage SQLite, sans configuration ni donnees de site."""
from functools import lru_cache
from pathlib import Path
import re
import sqlite3

VERSION = 1

SCHEMA = """
CREATE TABLE IF NOT EXISTS parc (
    poste        TEXT PRIMARY KEY,
    salle        TEXT NOT NULL,
    premiere_vue TEXT NOT NULL,
    derniere_vue TEXT NOT NULL,
    present      INTEGER NOT NULL DEFAULT 1
);

CREATE TABLE IF NOT EXISTS presence (
    jour    TEXT NOT NULL,
    poste   TEXT NOT NULL,
    salle   TEXT NOT NULL,
    minutes INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (jour, poste, salle)
);

-- Un poste par jour ou il figurait dans l'annuaire. Sert de denominateur :
-- une machine retiree puis remplacee sous le meme nom n'est pas notee sur les
-- jours ou elle n'existait pas, et une panne du collecteur ne penalise personne.
CREATE TABLE IF NOT EXISTS inventaire (
    jour  TEXT NOT NULL,
    poste TEXT NOT NULL,
    PRIMARY KEY (jour, poste)
);

-- Dernier jour ou chaque poste a emis. Une date par poste, ecrasee.
CREATE TABLE IF NOT EXISTS signal (
    poste TEXT PRIMARY KEY,
    jour  TEXT NOT NULL
);

-- Premier jour ou un plein ecran a compte. Une seule ligne, jamais ecrasee.
CREATE TABLE IF NOT EXISTS plein_ecran_debut (
    jour TEXT PRIMARY KEY
);

-- Un seul marqueur par poste, remplace au prochain creneau : pas d'historique.
-- Il est valide dans la meme transaction que les minutes correspondantes.
CREATE TABLE IF NOT EXISTS dernier_creneau (
    poste   TEXT PRIMARY KEY,
    creneau INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_presence_jour  ON presence(jour);
CREATE INDEX IF NOT EXISTS idx_presence_poste ON presence(poste);
CREATE INDEX IF NOT EXISTS idx_inventaire_poste ON inventaire(poste);
"""


class SchemaIncompatible(ValueError):
    """Aucune utilisation ou mise a niveau implicite d'un schema inconnu."""


def _identifiant(nom):
    return '"' + nom.replace('"', '""') + '"'


def _definition(sql):
    # Les PRAGMA ne decrivent pas CHECK, FOREIGN KEY, STRICT ou les collations
    # hors index. Comparer aussi le DDL connu, sans confondre les espaces des
    # chaines litterales avec ceux entre mots SQL. Refus conservateur voulu.
    jetons = re.findall(r"'(?s:(?:''|[^'])*)'|\"(?s:(?:\"\"|[^\"])*)\"|"
                        r"`[^`]*`|\[[^\]]*\]|--[^\n]*|/\*(?s:.*?)\*/|\w+|[^\s]", sql)
    return tuple(j if j[0] in "'\"`[" else j.lower() for j in jetons
                 if not j.startswith(("--", "/*")))


def _structure(connexion):
    objets = {}
    for genre, nom in connexion.execute(
            "SELECT type, name FROM sqlite_master WHERE name NOT GLOB 'sqlite_*'"):
        if genre == "table":
            colonnes = tuple(tuple(r) for r in connexion.execute("PRAGMA table_xinfo(%s)" % _identifiant(nom)))
            cles = []
            for index in connexion.execute("PRAGMA index_list(%s)" % _identifiant(nom)):
                if index[3] in ("pk", "u"):
                    champs = tuple(tuple(r) for r in connexion.execute(
                        "PRAGMA index_xinfo(%s)" % _identifiant(index[1])))
                    cles.append((index[1], index[2], index[3], index[4], champs))
            sql = connexion.execute("SELECT sql FROM sqlite_master WHERE type='table' AND name=?", (nom,)).fetchone()[0]
            objets[genre, nom] = colonnes, tuple(sorted(cles)), _definition(sql)
        elif genre == "index":
            champs = tuple(tuple(r) for r in connexion.execute("PRAGMA index_xinfo(%s)" % _identifiant(nom)))
            table = connexion.execute("SELECT tbl_name FROM sqlite_master WHERE type='index' AND name=?", (nom,)).fetchone()[0]
            index = next(r for r in connexion.execute("PRAGMA index_list(%s)" % _identifiant(table)) if r[1] == nom)
            objets[genre, nom] = table, index[2], index[3], index[4], champs
        else:
            objets[genre, nom] = None   # vues et triggers ne font pas partie du contrat
    return objets


@lru_cache(maxsize=1)
def _reference():
    connexion = sqlite3.connect(":memory:")
    try:
        connexion.executescript(SCHEMA)
        return _structure(connexion)
    finally:
        connexion.close()


def verifier_schema(connexion, permettre_vide=False):
    """Lecture seule : 0 reconnu ancien, 1 courant, sinon refus explicite."""
    version = connexion.execute("PRAGMA user_version").fetchone()[0]
    if version not in (0, VERSION):
        raise SchemaIncompatible("version du schema SQLite non prise en charge")
    structure = _structure(connexion)
    if not structure and version == 0 and permettre_vide:
        return 0
    reference = _reference()
    requises = {("table", "parc"), ("table", "presence")}
    if not requises <= structure.keys() or not structure.keys() <= reference.keys():
        raise SchemaIncompatible("structure SQLite inconnue ou incomplete")
    if version == VERSION and structure.keys() != reference.keys():
        raise SchemaIncompatible("schema SQLite versionne incomplet")
    if any(valeur != reference[cle] for cle, valeur in structure.items()):
        raise SchemaIncompatible("colonnes, cles ou index SQLite incompatibles")
    return version


def initialiser_schema(connexion):
    """Le seul ecrivain reconnait, complete comme auparavant et numerote."""
    connexion.execute("BEGIN IMMEDIATE")
    try:
        verifier_schema(connexion, permettre_vide=True)
        for instruction in SCHEMA.split(";"):
            if instruction.strip():
                connexion.execute(instruction)
        connexion.execute("PRAGMA user_version = %d" % VERSION)
        connexion.commit()
    except Exception:
        connexion.rollback()
        raise


def ouvrir_lecture(chemin):
    """Ouvre une base existante et valide le meme instantane que le lecteur."""
    uri = Path(chemin).absolute().as_uri() + "?mode=ro"
    connexion = sqlite3.connect(uri, uri=True)
    try:
        connexion.execute("BEGIN")
        verifier_schema(connexion)
        return connexion
    except Exception:
        connexion.close()
        raise
