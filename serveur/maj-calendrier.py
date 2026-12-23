#!/usr/bin/env python3
"""
Met a jour le fichier de vacances scolaires depuis la source officielle
(data.education.gouv.fr, jeu de donnees fr-en-calendrier-scolaire).

A la main, pour une annee :

    python3 maj-calendrier.py --annee 2027-2028 --academie Dijon --rentree 2027-09-01

Automatiquement, pour l'annee en cours et la suivante :

    python3 maj-calendrier.py --auto

Le filtre porte sur l'ACADEMIE (ex. Lille) et non sur la zone : le jeu de donnees
publie une ligne par groupe d'academies, et une zone peut y apparaitre plusieurs
fois. Filtrer sur l'academie evite toute ambiguite.

MODE AUTOMATIQUE. L'academie vient de OCC_ACADEMIE (ou --academie). Pour
l'annee scolaire en cours et la suivante, s'il n'y a pas deja de calendrier
dans le dossier des calendriers recuperes (calendrier.DOSSIER_AUTO, dans le
dossier de donnees) pour cette academie, le script le telecharge et l'y ecrit. Il ne remplace
jamais un fichier existant : un calendrier corrige a la main y reste.
  - La rentree n'est pas publiee comme telle, mais elle se deduit : c'est la
    fin des vacances d'ete des eleves de l'annee precedente, publiee avec
    elle.
  - Le jeu de donnees publie une annee plus d'un an a l'avance : lance chaque
    semaine, le script a l'annee suivante bien avant la rentree.
  - Une annee pas encore publiee n'est pas une erreur : il reessaiera.
Code de retour : 0 si l'annee en cours a son calendrier, 1 sinon, 2 si
l'academie n'est pas reglee. Journal : calendrier.log, dans le dossier de
donnees.

A defaut d'acces Internet depuis le serveur, lancer ce script depuis un poste
qui l'a et deposer le JSON resultant a cote du collecteur : le format est
volontairement simple a ecrire a la main.
"""

import argparse
import json
import os
import sys
import re
import tempfile
import urllib.parse
import urllib.request
from datetime import date, datetime, timedelta, timezone

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import configuration  # noqa: E402
from regles_calendrier import normaliser_libelle as simplifier  # noqa: E402

API = ("https://data.education.gouv.fr/api/explore/v2.1/catalog/datasets/"
       "fr-en-calendrier-scolaire/records")
JOURNAL = os.path.join(configuration.DOSSIER_DONNEES, "calendrier.log")


def dernier_dimanche(annee, mois):
    jour = date(annee, mois, 31)            # mars et octobre font 31 jours
    return jour - timedelta(days=(jour.weekday() + 1) % 7)


def vers_heure_locale(horodatage_iso):
    """UTC -> heure de Paris, sans dependre de la base tzdata du systeme.

    Regle europeenne : heure d'ete du dernier dimanche de mars 01:00 UTC au
    dernier dimanche d'octobre 01:00 UTC.
    """
    instant = datetime.fromisoformat(horodatage_iso.replace("Z", "+00:00"))
    instant = instant.astimezone(timezone.utc)
    debut_ete = datetime.combine(dernier_dimanche(instant.year, 3),
                                 datetime.min.time(), timezone.utc) + timedelta(hours=1)
    fin_ete = datetime.combine(dernier_dimanche(instant.year, 10),
                               datetime.min.time(), timezone.utc) + timedelta(hours=1)
    decalage = 2 if debut_ete <= instant < fin_ete else 1
    return (instant + timedelta(hours=decalage)).date()


def recuperer(annee_scolaire, academie, proxy=None):
    parametres = urllib.parse.urlencode({
        "where": f'location="{academie}" and annee_scolaire="{annee_scolaire}"',
        "limit": 60,
        "select": "description,start_date,end_date,population,zones",
        "order_by": "start_date",
    })
    url = f"{API}?{parametres}"
    if proxy:
        ouvreur = urllib.request.build_opener(
            urllib.request.ProxyHandler({"http": proxy, "https": proxy}))
    else:
        ouvreur = urllib.request.build_opener()
    with ouvreur.open(url, timeout=30) as reponse:
        return json.load(reponse).get("results", [])


def convertir(enregistrements):
    vacances, fin_annee = [], None
    for enr in enregistrements:
        nom = (enr.get("description") or "").strip()
        premier = vers_heure_locale(enr["start_date"])
        reprise = vers_heure_locale(enr["end_date"])
        # start == end : journee isolee (pont), sinon 'end' est le jour de reprise
        dernier = premier if reprise <= premier else reprise - timedelta(days=1)

        if "vacances d'ete" in simplifier(nom):
            # "Debut des Vacances d'Ete" borne la fin de l'annee scolaire
            fin_annee = premier - timedelta(days=1)
            continue
        periode = {"nom": nom.replace("Vacances de la ", "").replace("Vacances de ", "")
                               .replace("Vacances d'", "").strip(),
                   "debut": premier.isoformat(), "fin": dernier.isoformat()}
        # Toussaint, Noel... sont publies une fois par population : un seul
        # suffit.
        if periode not in vacances:
            vacances.append(periode)
    return vacances, fin_annee


def rentree_publiee(enregistrements_precedents):
    """Rentree des eleves d'une annee : la fin des vacances d'ete des eleves
    de l'annee precedente ('end' est le jour de reprise). None si elle n'est
    pas encore publiee."""
    for enr in enregistrements_precedents:
        if "vacances d'ete" not in simplifier(enr.get("description")):
            continue
        if "enseignant" in simplifier(enr.get("population")):
            continue                        # la pre-rentree, la veille
        if not enr.get("end_date"):
            continue
        debut = vers_heure_locale(enr["start_date"])
        reprise = vers_heure_locale(enr["end_date"])
        if reprise > debut:
            return reprise
    return None


def annee_scolaire(jour):
    """Annee scolaire d'un jour, d'aout a juillet : "2026-2027"."""
    debut = jour.year if jour.month >= 8 else jour.year - 1
    return "%d-%d" % (debut, debut + 1)


def decaler(annee, pas):
    debut = int(annee[:4]) + pas
    return "%d-%d" % (debut, debut + 1)


def nom_fichier(zone, annee):
    libelle = re.sub(r"[^a-z0-9]+", "-", simplifier(zone)).strip("-")
    if not libelle:
        raise ValueError("libelle de calendrier vide")
    return "calendrier-%s-%s.json" % (libelle, annee)


def ecrire(chemin, zone, annee, academie, rentree, fin_annee, vacances, auto=False):
    contenu = {
        "zone": zone,
        "annee_scolaire": annee,
        "academie": academie,
        "source": (f"data.education.gouv.fr, fr-en-calendrier-scolaire, "
                   f"academie de {academie}, releve le {date.today().isoformat()}"
                   + (" par maj-calendrier.py --auto" if auto else "")),
        "commentaire": ("Bornes INCLUSIVES : 'fin' est le dernier jour de vacances. "
                        + ("La rentree est la fin des vacances d'ete des eleves de l'annee precedente."
                           if auto else "La date de rentree n'est pas publiee dans ce jeu de donnees.")),
        "rentree": rentree.isoformat(),
        "fin_annee": fin_annee.isoformat(),
        "vacances": vacances,
    }
    if auto:
        # Le lien publie le fichier complet sans jamais remplacer une cible,
        # meme si un calendrier manuel vient d'etre pose par un autre processus.
        temporaire = None
        try:
            with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=os.path.dirname(chemin),
                                             delete=False) as fichier:
                temporaire = fichier.name
                json.dump(contenu, fichier, ensure_ascii=False, indent=2)
                fichier.write("\n")
                fichier.flush()
                os.fsync(fichier.fileno())
            os.link(temporaire, chemin)
        finally:
            if temporaire is not None and os.path.exists(temporaire):
                os.remove(temporaire)
    else:
        with open(chemin, "w", encoding="utf-8") as fichier:
            json.dump(contenu, fichier, ensure_ascii=False, indent=2)
            fichier.write("\n")
    return contenu


def noter(message):
    """Affiche et garde dans calendrier.log : la tache planifiee n'a pas
    d'ecran."""
    print(message)
    try:
        os.makedirs(os.path.dirname(JOURNAL), exist_ok=True)
        with open(JOURNAL, "a", encoding="utf-8") as fichier:
            fichier.write("%s  %s\n" % (datetime.now().strftime("%Y-%m-%d %H:%M:%S"), message))
    except OSError:
        pass


def auto(academie, dossier, proxy=None, jour=None):
    from calendrier import calendriers
    jour = jour or date.today()
    if not academie:
        noter("academie non reglee (OCC_ACADEMIE) : calendrier automatique inactif")
        return 2
    os.makedirs(dossier, exist_ok=True)
    presentes = {c[3] for c in calendriers(dossier, academie=academie)}
    en_cours = annee_scolaire(jour)
    for annee in (en_cours, decaler(en_cours, 1)):
        if annee in presentes:
            continue
        try:
            enregistrements = recuperer(annee, academie, proxy)
            precedents = recuperer(decaler(annee, -1), academie, proxy) if enregistrements else []
        except Exception as erreur:          # reseau, proxy, source indisponible
            noter("%s : source injoignable (%s), nouvel essai la prochaine fois" % (annee, erreur))
            continue
        if not enregistrements:
            noter("%s : pas encore publie pour l'academie de %s" % (annee, academie))
            continue
        try:
            vacances, fin_annee = convertir(enregistrements)
            rentree = rentree_publiee(precedents)
        except (ValueError, KeyError, TypeError):
            noter("%s : donnees du calendrier invalides, aucun fichier ecrit" % annee)
            continue
        if not (rentree and fin_annee):
            noter("%s : rentree ou fin d'annee pas encore publiee, nouvel essai la prochaine fois" % annee)
            continue
        if fin_annee < rentree or annee_scolaire(rentree) != annee or annee_scolaire(fin_annee) != annee:
            noter("%s : bornes du calendrier incoherentes, aucun fichier ecrit" % annee)
            continue
        zone = next((e.get("zones") for e in enregistrements if e.get("zones")), "Zone ?")
        chemin = os.path.join(dossier, nom_fichier(academie, annee))
        try:
            ecrire(chemin, zone, annee, academie, rentree, fin_annee, vacances, auto=True)
        except OSError:
            noter("%s : publication impossible ou cible existante, aucun fichier remplace" % annee)
            continue
        presentes.add(annee)
        noter("%s : calendrier ecrit (%s, rentree %s, fin %s, %d periodes de vacances) : %s"
              % (annee, zone, rentree.isoformat(), fin_annee.isoformat(), len(vacances), chemin))
    return 0 if en_cours in presentes else 1


def main():
    from calendrier import DOSSIER_AUTO
    analyseur = argparse.ArgumentParser(description=__doc__,
                                        formatter_class=argparse.RawDescriptionHelpFormatter)
    analyseur.add_argument("--auto", action="store_true",
                           help="annee en cours et suivante, si leur calendrier manque")
    analyseur.add_argument("--annee", help='ex. "2027-2028"')
    analyseur.add_argument("--academie", default=os.getenv("OCC_ACADEMIE", "").strip(),
                           help='nom tel que dans le jeu de donnees, ex. "Lille" ; par defaut OCC_ACADEMIE')
    analyseur.add_argument("--zone", default="Zone A")
    analyseur.add_argument("--rentree", type=date.fromisoformat,
                           help="date de rentree des eleves (absente du jeu de donnees)")
    analyseur.add_argument("--fin", type=date.fromisoformat,
                           help="fin d'annee si le jeu de donnees ne la donne pas")
    analyseur.add_argument("--proxy", default=os.getenv("OCC_PROXY", "").strip() or None,
                           help="ex. http://proxy.exemple.fr:3128 ; par defaut OCC_PROXY")
    analyseur.add_argument("--dossier", default=DOSSIER_AUTO,
                           help="--auto : dossier des calendriers recuperes")
    analyseur.add_argument("--sortie")
    args = analyseur.parse_args()

    if args.auto:
        return auto(args.academie, args.dossier, args.proxy)
    if not (args.annee and args.academie and args.rentree):
        analyseur.error("a la main, --annee, --academie et --rentree sont obligatoires (ou --auto)")

    enregistrements = recuperer(args.annee, args.academie, args.proxy)
    if not enregistrements:
        print(f"Aucune periode pour {args.academie} en {args.annee}.", file=sys.stderr)
        return 1

    vacances, fin_annee = convertir(enregistrements)
    fin_annee = args.fin or fin_annee
    if fin_annee is None:
        print("Fin d'annee introuvable : la preciser avec --fin.", file=sys.stderr)
        return 1

    sortie = args.sortie or f"calendrier-{args.zone.lower().replace(' ', '-')}-{args.annee}.json"
    contenu = ecrire(sortie, args.zone, args.annee, args.academie, args.rentree, fin_annee, vacances)

    print(f"{sortie}")
    print(f"  rentree    : {contenu['rentree']}")
    print(f"  fin annee  : {contenu['fin_annee']}")
    for periode in vacances:
        print(f"  {periode['nom']:<20} {periode['debut']} -> {periode['fin']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
