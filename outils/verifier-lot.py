#!/usr/bin/env python3
"""Compare un composant Windows avec sa copie de reference, sans rien modifier.

Utiliser la copie personnalisee du meme site comme reference, pas les sources
generiques. Cette verification ne lit que les fichiers de code listes, jamais
site.psd1, les reglages ou les donnees. Aucun code compare n'est execute.
"""
import sys
sys.dont_write_bytecode = True

import argparse
import hashlib
import json
import os
from pathlib import Path
import stat


SERVEUR = (
    "api_admin.py", "calendrier.py", "collecteur.py", "configuration.py",
    "demande_rapport.py", "envoyer_rapport.py", "journal.py", "maj-calendrier.py", "protocole_rapport.py",
    "postes.py", "rapport.py", "regles_calendrier.py", "regles_comptage.py",
    "resume_rapport.py", "sauvegarde.py", "schema_base.py", "signaler_unites.py", "veille.py",
    "calendrier-zone-a-2026-2027.json",
)
# (chemin dans la copie preparee, chemin relatif au dossier installe).
LOTS = {
    "serveur-windows": tuple(("serveur/" + nom, nom) for nom in SERVEUR),
    "export-local": tuple(("ad/" + nom, nom) for nom in ("export-salles-local.ps1", "cle-export.ps1")),
    "export-dc": tuple(("ad/" + nom, nom) for nom in
                       ("export-salles.ps1", "cle-export.ps1", "occupation-export.ps1")),
    "postes": tuple(("poste/" + nom, nom) for nom in ("heartbeat.ps1", "lanceur.vbs")),
}
EXTENSIONS_CODE = {"serveur-windows": {".py", ".json"}, "export-local": {".ps1"},
                   "export-dc": {".ps1"}, "postes": {".ps1", ".vbs"}}


class LectureImpossible(Exception):
    pass


def sans_lien(chemin):
    """Refuse symlinks, jonctions et autres reparse points, meme dans les parents."""
    for partie in reversed((chemin, *chemin.parents)):
        attributs = partie.lstat()
        if stat.S_ISLNK(attributs.st_mode) or getattr(attributs, "st_file_attributes", 0) & 0x400:
            raise LectureImpossible("lien_refuse")


def empreinte(chemin):
    sans_lien(chemin)
    if not stat.S_ISREG(chemin.lstat().st_mode):
        raise LectureImpossible("pas_un_fichier")
    calcul = hashlib.sha256()
    with chemin.open("rb") as fichier:
        avant = os.fstat(fichier.fileno())
        for bloc in iter(lambda: fichier.read(1024 * 1024), b""):
            calcul.update(bloc)
        apres = os.fstat(fichier.fileno())
    sans_lien(chemin)
    courant = chemin.stat()
    def identite(info):
        return info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns
    if identite(avant) != identite(apres) or identite(apres) != identite(courant):
        raise LectureImpossible("modifie_pendant_lecture")
    return calcul.digest()


def verifier(reference, cible, composant):
    """Resultat sans contenu, empreinte ni chemin absolu des fichiers controles."""
    reference = Path(os.path.abspath(reference))
    cible = Path(os.path.abspath(cible))
    resultats, code = [], 0
    try:
        sans_lien(reference)
        sans_lien(cible)
        if not reference.is_dir() or not cible.is_dir():
            raise LectureImpossible("dossier_invalide")
        if reference.samefile(cible):
            raise LectureImpossible("reference_identique_a_la_cible")
    except (OSError, LectureImpossible) as erreur:
        etat = str(erreur) if isinstance(erreur, LectureImpossible) else "dossier_inaccessible"
        return {"composant": composant, "code": 2, "fichiers": [], "erreur": etat}
    # Ces deux dossiers sont des lots entiers : un nouveau module inconnu
    # dans la reference ne doit pas etre silencieusement oublie par un ancien outil.
    if composant in {"serveur-windows", "postes"}:
        sous_dossier = "serveur" if composant == "serveur-windows" else "poste"
        try:
            dossier_source = reference / sous_dossier
            sans_lien(dossier_source)
            connus = {source.casefold() for source, _ in LOTS[composant]}
            for enfant in sorted(dossier_source.iterdir()):
                source = sous_dossier + "/" + enfant.name
                if enfant.suffix.lower() in EXTENSIONS_CODE[composant] and source.casefold() not in connus:
                    resultats.append({"source": source, "cible": enfant.name, "etat": "reference_hors_lot"})
                    code = 2
        except (OSError, LectureImpossible):
            code = 2
    for source, destination in LOTS[composant]:
        try:
            attendu = empreinte(reference / source)
        except (OSError, LectureImpossible):
            resultats.append({"source": source, "cible": destination, "etat": "reference_invalide"})
            code = 2
            continue
        try:
            if (cible / destination).exists() and (reference / source).samefile(cible / destination):
                raise LectureImpossible("meme_fichier")
            trouve = empreinte(cible / destination)
            etat = "identique" if attendu == trouve else "different"
        except FileNotFoundError:
            etat = "absent"
        except (OSError, LectureImpossible):
            etat = "lecture_refusee"
            code = 2
        resultats.append({"source": source, "cible": destination, "etat": etat})
        if etat != "identique":
            code = max(code, 1)
    try:
        attendus = {destination.casefold() for _, destination in LOTS[composant]}
        for enfant in sorted(cible.iterdir()):
            if enfant.suffix.lower() in EXTENSIONS_CODE[composant] and enfant.name.casefold() not in attendus:
                # Le nom suffit : ne jamais ouvrir un fichier supplementaire.
                resultats.append({"cible": enfant.name, "etat": "code_supplementaire"})
                code = max(code, 1)
    except OSError:
        code = 2
    return {"composant": composant, "code": code, "fichiers": resultats}


def main():
    analyseur = argparse.ArgumentParser(description=__doc__)
    analyseur.add_argument("--composant", choices=LOTS, required=True)
    analyseur.add_argument("--reference", help="racine de la copie personnalisee preparee")
    analyseur.add_argument("--cible", help="dossier installe du composant")
    analyseur.add_argument("--lister", action="store_true", help="afficher le lot, sans lire de dossier")
    analyseur.add_argument("--json", action="store_true", help="resultat structure, sans contenu des fichiers")
    args = analyseur.parse_args()
    if args.lister:
        for source, destination in LOTS[args.composant]:
            print("%s -> %s" % (source, destination))
        return 0
    if not args.reference or not args.cible:
        analyseur.error("--reference et --cible sont obligatoires sans --lister")
    resultat = verifier(args.reference, args.cible, args.composant)
    if args.json:
        print(json.dumps(resultat, ensure_ascii=True))
    else:
        print("Lot %s : %s" % (args.composant, "identique a la reference" if resultat["code"] == 0 else "a verifier"))
        if "erreur" in resultat:
            print(resultat["erreur"])
        for fichier in resultat["fichiers"]:
            print("%s : %s" % (json.dumps(fichier["cible"], ensure_ascii=True), fichier["etat"]))
    return resultat["code"]


if __name__ == "__main__":
    sys.exit(main())
