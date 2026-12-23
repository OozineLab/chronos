#!/usr/bin/env python3
"""
Calendrier scolaire : quels jours comptent dans le taux d'occupation.

Un jour est retenu s'il n'est ni un week-end, ni un jour ferie, ni une journee
de vacances scolaires de la zone. Le fichier de vacances est tenu a jour par
maj-calendrier.py (source officielle data.education.gouv.fr).

Deux dossiers de calendriers, dans cet ordre :
  - celui des calendriers recuperes par maj-calendrier.py --auto, dans le
    dossier de donnees : ce sont ceux de l'academie du site, et une mise a
    jour du code n'y touche pas ;
  - celui du code, avec le calendrier livre (zone A) : un simple depannage.

Utilisable en ligne de commande pour verifier le decompte :
    python3 calendrier.py --du 2026-09-01 --au 2027-07-02
"""

import argparse
import json
import os
import sys
from datetime import date, timedelta

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import configuration  # noqa: E402
from regles_calendrier import (  # noqa: E402
    annee_scolaire, annee_de_periode, est_jour_classe, vacances_du_jour,
    paques, feries,
    academie_compatible,
)

DOSSIER_CODE = os.path.dirname(os.path.abspath(__file__))
DOSSIER_AUTO = os.path.join(configuration.DOSSIER_DONNEES, "calendriers")
FICHIER_DEFAUT = os.path.join(DOSSIER_CODE, "calendrier-zone-a-2026-2027.json")


class Calendrier:
    def __init__(self, chemin=FICHIER_DEFAUT):
        with open(chemin, encoding="utf-8") as fichier:
            self.donnees = json.load(fichier)
        self.zone = self.donnees.get("zone", "?")
        self.annee_scolaire = self.donnees.get("annee_scolaire", "?")
        self.rentree = date.fromisoformat(self.donnees["rentree"])
        self.fin_annee = date.fromisoformat(self.donnees["fin_annee"])
        self._vacances = [
            (date.fromisoformat(p["debut"]), date.fromisoformat(p["fin"]), p["nom"])
            for p in self.donnees.get("vacances", [])
        ]

    def en_vacances(self, jour):
        return vacances_du_jour(jour, self._vacances)

    def est_ouvre(self, jour):
        """Jour de classe : dans l'annee, ni week-end, ni ferie, ni vacances."""
        return est_jour_classe(jour, self.rentree, self.fin_annee, self._vacances)

    def verifier_periode(self, du, au):
        """Refuse un rapport sur plusieurs annees ou avec un autre calendrier."""
        attendue = annee_de_periode(du, au)
        if self.annee_scolaire != attendue:
            raise ValueError("calendrier de l'année %s indisponible ou incorrect "
                             "(calendrier choisi : %s)" % (attendue, self.annee_scolaire))

    def jours_ouvres(self, du=None, au=None):
        """Liste des jours de classe de la periode (bornes incluses)."""
        du = max(du or self.rentree, self.rentree)
        au = min(au or self.fin_annee, self.fin_annee)
        jours = []
        jour = du
        while jour <= au:
            if self.est_ouvre(jour):
                jours.append(jour)
            jour += timedelta(days=1)
        return jours


def calendriers(dossier, academie=None, accepter_sans_academie=True):
    """Les calendriers lisibles d'un dossier : (rentree, fin, chemin, annee)."""
    trouves = []
    if not os.path.isdir(dossier):
        return trouves
    for nom in sorted(os.listdir(dossier)):
        if not (nom.startswith("calendrier") and nom.endswith(".json")):
            continue
        chemin = os.path.join(dossier, nom)
        try:
            cal = Calendrier(chemin)
        except (OSError, ValueError, KeyError):
            continue
        if not academie_compatible(cal.donnees, academie, accepter_sans_academie):
            continue
        trouves.append((cal.rentree, cal.fin_annee, chemin, cal.annee_scolaire))
    return trouves


def annees_disponibles(dossiers=None):
    """Annees scolaires qui ont un calendrier, tous dossiers confondus."""
    explicites = dossiers is not None
    dossiers = dossiers or [DOSSIER_AUTO, DOSSIER_CODE]
    academie = os.getenv("OCC_ACADEMIE", "").strip()
    return {c[3] for d in dossiers for c in calendriers(
        d, academie, accepter_sans_academie=explicites or d == DOSSIER_AUTO)}


def calendrier_courant(dossier=None, jour=None):
    """Choisit le fichier calendrier correspondant a l'annee scolaire en cours.

    Avec une date explicite, prefere son annee scolaire (aout-juillet), meme
    avant la rentree. Sans date, garde le choix de la derniere annee commencee.
    A defaut de correspondance, retient la derniere annee commencee ; les
    producteurs de rapport verifient ensuite strictement l'annee obtenue.

    Sans dossier impose, les calendriers recuperes (DOSSIER_AUTO) passent
    avant ceux du code : a annee egale, c'est celui de l'academie du site.
    Avec OCC_ACADEMIE, les provenances incompatibles sont exclues. Un fichier
    manuel sans academie du dossier de donnees reste un choix de l'operateur ;
    le generique du code sans academie ne masque pas un calendrier manquant.
    """
    dossiers = [dossier] if dossier else [DOSSIER_AUTO, DOSSIER_CODE]
    academie = os.getenv("OCC_ACADEMIE", "").strip()
    demandee = annee_scolaire(jour) if jour is not None else None
    jour = jour or date.today()

    # Une date explicite peut etre en aout, avant la rentree de son annee :
    # choisir d'abord cette annee, plutot que la precedente deja commencee.
    candidats = [(rang, c[0], c[1], c[2], c[3])
                 for rang, d in enumerate(dossiers) for c in calendriers(
                     d, academie, accepter_sans_academie=bool(dossier) or d == DOSSIER_AUTO)]
    if not candidats:
        if academie:
            raise ValueError("calendrier de l'académie configurée indisponible")
        return FICHIER_DEFAUT
    correspondants = [c for c in candidats if c[4] == demandee]
    if correspondants:
        return min(correspondants)[3]
    couvrants = [c for c in candidats if c[1] <= jour <= c[2]]
    if couvrants:
        return min(couvrants)[3]
    commencees = [c for c in candidats if c[1] <= jour]
    if commencees:
        # La derniere annee commencee ; a rentree egale, le premier dossier.
        return max(commencees, key=lambda c: (c[1], -c[0]))[3]
    return min(candidats, key=lambda c: (c[1], c[0]))[3]   # rien n'a commence : la plus proche


def main():
    analyseur = argparse.ArgumentParser(description=__doc__)
    analyseur.add_argument("--calendrier", default=FICHIER_DEFAUT)
    analyseur.add_argument("--du", type=date.fromisoformat)
    analyseur.add_argument("--au", type=date.fromisoformat)
    analyseur.add_argument("--detail", action="store_true",
                           help="detaille le decompte mois par mois")
    args = analyseur.parse_args()

    cal = Calendrier(args.calendrier)
    jours = cal.jours_ouvres(args.du, args.au)
    debut = args.du or cal.rentree
    fin = args.au or cal.fin_annee

    print(f"{cal.zone} - annee scolaire {cal.annee_scolaire}")
    print(f"Periode  : {debut} -> {fin}")
    print(f"Jours de classe : {len(jours)}")
    if jours:
        print(f"Premier  : {jours[0]}   Dernier : {jours[-1]}")
    for d, f, nom in cal._vacances:
        print(f"  vacances {nom:<20} {d} -> {f}")

    if args.detail:
        print()
        mois_courant, compte = None, 0
        for jour in jours:
            cle = (jour.year, jour.month)
            if cle != mois_courant:
                if mois_courant:
                    print(f"  {mois_courant[0]}-{mois_courant[1]:02d} : {compte} jours")
                mois_courant, compte = cle, 0
            compte += 1
        if mois_courant:
            print(f"  {mois_courant[0]}-{mois_courant[1]:02d} : {compte} jours")


if __name__ == "__main__":
    main()
