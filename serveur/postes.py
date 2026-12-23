#!/usr/bin/env python3
"""
Les postes des salles mesurees : dernier signal, derniere utilisation, et
ceux qui se taisent. Lu par la console Chronos (page Postes) ; utilisable en
ligne de commande :

    python3 postes.py              # les postes muets depuis 3 jours de classe
    python3 postes.py --muets 10   # depuis 10 jours de classe
    python3 postes.py --tous       # tous les postes
    python3 postes.py --json       # tout, pour la console

Dernier signal : le dernier jour ou le poste a emis, meme en veille (table
signal, que le collecteur tient a jour). A defaut, le dernier jour
d'utilisation, qui en suppose un.

Le silence se compte en JOURS DE CLASSE, d'apres le calendrier scolaire :
un week-end, un jour ferie ou des vacances ne font pas de faux muets. Un
poste jamais entendu compte a partir de son arrivee dans l'annuaire.

Un poste n'emet QUE pendant une session ouverte : le battement tourne dans
la session de l'utilisateur. Un poste muet est donc d'abord un poste ou
personne ne s'est connecte, un poste inutilise ; sinon, il est eteint,
debranche, sorti de la salle, ou sans GPO. De meme, une salle ou aucune
session n'a jamais ete vue est inutilisee depuis la mise en service, ou sa
GPO n'est pas liee a son unite. Ce n'est pas une panne a priori : c'est la
sous-utilisation que Chronos mesure.

Lecture seule : la base n'est jamais modifiee.
"""

import argparse
import json
import os
import sqlite3
import sys
from datetime import date, timedelta

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import configuration  # noqa: E402,F401  (charge la configuration sous Windows)
from calendrier import Calendrier, calendrier_courant  # noqa: E402
from journal import CHEMIN_DEFAUT  # noqa: E402

# Au-dela, le silence est long de toute facon : inutile de compter plus loin.
PLAFOND_JOURS = 200


class Classe:
    """Dit si un jour est un jour de classe, calendrier par calendrier.

    Chaque jour n'est calcule qu'une fois : les centaines de postes d'un
    site parcourent les memes jours, et calendrier_courant() relit les
    dossiers de calendriers a chaque appel (plusieurs secondes en
    fin d'annee pour un grand parc, sans ce cache)."""

    def __init__(self):
        self._calendriers = {}
        self._jours = {}

    def __call__(self, jour):
        classe = self._jours.get(jour)
        if classe is None:
            chemin = calendrier_courant(jour=jour)
            cal = self._calendriers.get(chemin)
            if cal is None:
                cal = self._calendriers[chemin] = Calendrier(chemin)
            classe = self._jours[jour] = cal.est_ouvre(jour)
        return classe


def jours_de_classe(apres, avant, est_classe):
    """Jours de classe strictement entre deux dates (plafonne)."""
    n, jour = 0, apres + timedelta(days=1)
    while jour < avant and n < PLAFOND_JOURS:
        if est_classe(jour):
            n += 1
        jour += timedelta(days=1)
    return n


def lire(chemin, aujourdhui):
    from schema_base import ouvrir_lecture
    connexion = ouvrir_lecture(chemin)
    try:
        parc = connexion.execute(
            "SELECT poste, salle, premiere_vue FROM parc WHERE present = 1 ORDER BY salle, poste").fetchall()
        utilisation = dict(connexion.execute("SELECT poste, MAX(jour) FROM presence GROUP BY poste"))
        try:
            signal = dict(connexion.execute("SELECT poste, jour FROM signal"))
            suivi = connexion.execute("SELECT MIN(jour) FROM signal").fetchone()[0]
        except sqlite3.OperationalError:      # base d'un collecteur plus ancien
            signal, suivi = {}, None
    finally:
        connexion.close()

    est_classe = Classe()
    postes = []
    for poste, salle, premiere_vue in parc:
        utilise = utilisation.get(poste)
        entendu = max(filter(None, (signal.get(poste), utilise)), default=None)
        depuis = date.fromisoformat(entendu or premiere_vue)
        # Le jour meme ne compte pas : la journee n'est pas finie.
        muet = jours_de_classe(depuis, aujourdhui, est_classe)
        postes.append({"poste": poste, "salle": salle, "premiere_vue": premiere_vue,
                       "dernier_signal": entendu, "derniere_utilisation": utilise,
                       "jamais": entendu is None, "jours_muet": muet})
    return {"aujourdhui": aujourdhui.isoformat(), "suivi_signal_depuis": suivi, "postes": postes}


def salles_muettes(postes):
    """Salles dont aucun poste n'a jamais emis."""
    par_salle = {}
    for p in postes:
        par_salle.setdefault(p["salle"], []).append(p["jamais"])
    return sorted(s for s, jamais in par_salle.items() if all(jamais))


def main():
    analyseur = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    analyseur.add_argument("--base", default=CHEMIN_DEFAUT)
    analyseur.add_argument("--muets", type=int, default=3,
                           help="jours de classe sans session a partir desquels un poste est muet (3)")
    analyseur.add_argument("--tous", action="store_true", help="tous les postes, muets ou non")
    analyseur.add_argument("--json", action="store_true", help="tout, en JSON, pour la console")
    args = analyseur.parse_args()

    if not os.path.exists(args.base):
        print("Base introuvable : %s" % args.base, file=sys.stderr)
        return 1
    etat = lire(args.base, date.today())
    if args.json:
        json.dump(etat, sys.stdout, ensure_ascii=False)
        return 0

    postes = etat["postes"]
    choisis = postes if args.tous else [p for p in postes if p["jours_muet"] >= args.muets]
    print("%d postes dans les salles mesurees ; %d sans session depuis %d jours de classe ou plus :"
          " inutilises, ou bien eteints, debranches, sans GPO."
          % (len(postes), sum(1 for p in postes if p["jours_muet"] >= args.muets), args.muets))
    if etat["suivi_signal_depuis"]:
        print("Dernier signal suivi depuis le %s ; avant, seule l'utilisation etait enregistree."
              % etat["suivi_signal_depuis"])
    muettes = salles_muettes(postes)
    if muettes:
        print("Salles ou aucune session n'a jamais ete vue (inutilisees depuis la mise en service,"
              " ou GPO pas liee) : %s" % ", ".join(muettes))
    print()
    print("%-24s %-16s %-14s %-14s %s" % ("Salle", "Poste", "Dernier signal", "Utilise le", "Muet depuis"))
    for p in choisis:
        print("%-24s %-16s %-14s %-14s %s" % (
            p["salle"][:24], p["poste"][:16], p["dernier_signal"] or "jamais",
            p["derniere_utilisation"] or "jamais", "%d j de classe" % p["jours_muet"]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
