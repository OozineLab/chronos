#!/usr/bin/env python3
"""
Rapport a la demande, pour une periode choisie dans la console Chronos
(outils/console-chronos.ps1).

La console et l'API utilisent protocole_rapport pour reserver une demande
dans <donnees>/demande-rapport.json, avec un identifiant unique :

    {"id": "...", "cree": 0, "du": "2026-09-01", "au": "2026-09-30", "envoyer": false}

puis lance la tache "Chronos - rapport a la demande", qui execute ce script
sous le compte du rapport. C'est la seule facon sure d'avoir le PDF : Edge
refuse le compte systeme, et n'imprime rien depuis une console
d'administrateur.

Le resultat correle est publie atomiquement dans le dossier des rapports,
par identifiant, et dans demande-rapport.resultat.json pour le dernier bilan :
{"id": "...", "code": 0, "fichiers": [...], "message": "..."}. Code 0 :
rapport complet ; 2 : rien a mesurer, avec la raison dans le message (aucun
jour de classe entre ces dates, ou aucune activite mesuree) ; 1 : echec,
detail dans rapport.log.

Le rapport porte les dates demandees dans son nom,
occupation-demande-<du>-au-<au>, pour ne jamais en ecraser un autre. Envoye,
il part aux seuls destinataires du site, jamais au destinataire
hierarchique : une demande ponctuelle n'est pas le rapport officiel du mois.
"""

import json
import argparse
import os
import sys
from datetime import date, timedelta

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import configuration  # noqa: E402
import envoyer_rapport as er  # noqa: E402
from calendrier import Calendrier, calendrier_courant, annee_de_periode  # noqa: E402
from protocole_rapport import Protocole, Occupe, Invalide  # noqa: E402

DEMANDE = os.path.join(configuration.DOSSIER_DONNEES, "demande-rapport.json")
RESULTAT = os.path.join(er.DOSSIER_RAPPORTS, "demande-rapport.resultat.json")


def fr(jour):
    return jour.strftime("%d/%m/%Y")


def destinataires_du_site():
    """Les destinataires du site, sans le destinataire hierarchique."""
    ancien = os.environ.pop("OCC_MAIL_HIERARCHIE", None)
    try:
        return er.destinataires()
    finally:
        if ancien is not None:
            os.environ["OCC_MAIL_HIERARCHIE"] = ancien


def traiter(demande):
    du = date.fromisoformat(demande["du"])
    au = date.fromisoformat(demande["au"])
    annee_de_periode(du, au)
    # Le jour en cours n'est jamais compte : la journee n'est pas finie, et
    # rapport.py s'arrete a la veille. Le dire, plutot que de laisser croire a
    # une collecte vide.
    veille = date.today() - timedelta(days=1)
    if du > veille:
        return {"code": 2, "fichiers": [],
                "message": ("la journée en cours n'est pas encore comptée : elle le sera "
                            "dès demain, une fois terminée" if du == date.today()
                            else "cette période n'a pas encore commencé")}
    au_demande = au
    au = min(au, veille)
    # Seuls les jours de classe comptent : une periode faite d'un week-end ou
    # de vacances est vide par construction, et il faut le dire, sinon on
    # croit a une panne de la collecte.
    cal = Calendrier(calendrier_courant(jour=du))
    cal.verifier_periode(du, au)
    jours = cal.jours_ouvres(du, au)
    if not jours:
        return {"code": 2, "fichiers": [],
                "message": "aucun jour de classe entre ces dates : les week-ends, les jours "
                           "fériés et les vacances ne comptent pas dans la mesure"}
    periode = {"etiquette": "demande-%s-au-%s" % (du.isoformat(), au.isoformat()),
               "libelle": "Période du %s au %s" % (fr(du), fr(au)), "du": du, "au": au}
    er.log.info("rapport a la demande : %s", periode["libelle"])
    fichiers = er.produire(periode)
    if periode.get("vide"):
        n = len(jours)
        return {"code": 2, "fichiers": [],
                "message": "aucune activité mesurée sur %s de classe de cette période : "
                           "la mesure n'avait peut-être pas encore commencé, ou la GPO ne "
                           "touchait encore aucune salle" % ("le jour" if n == 1 else "les %d jours" % n)}
    if not fichiers:
        return {"code": 1, "fichiers": [], "message": "rapport impossible : voir rapport.log"}
    resultat = {"code": 0, "fichiers": [os.path.basename(f) for f in fichiers], "message": "rapport produit"}
    if au < au_demande:
        # Dit pourquoi la journee demandee manque.
        resultat["message"] += " ; arrêté au %s : la journée en cours n'est pas encore comptée" % fr(au)
    if periode.get("sans_pdf"):
        resultat.update(code=1, message="PDF non produit, seul le CSV existe : voir rapport.log")
    if demande.get("envoyer"):
        liste = destinataires_du_site()
        expediteur = os.getenv("OCC_MAIL_EXPEDITEUR", "").strip()
        if not liste or "@" not in expediteur:
            resultat.update(code=1, message=resultat["message"] + " ; courriel impossible : destinataire ou expéditeur manquant")
        else:
            echecs = er.remettre(er.composer([periode], fichiers, liste), expediteur, liste)
            if echecs:
                resultat.update(code=1, message=resultat["message"] + " ; courriel NON remis à " + ", ".join(echecs))
            else:
                resultat["message"] += " ; courriel envoyé à " + ", ".join(liste)
    return resultat


def main():
    er.journaliser()
    try:
        return Protocole(DEMANDE, RESULTAT).executer(traiter)
    except Exception as erreur:
        er.log.error("rapport a la demande impossible : %s", erreur)
        return 1


def cli():
    parser = argparse.ArgumentParser(description="Rapport a la demande et suivi correle")
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--demander", nargs=2, metavar=("DU", "AU"))
    modes.add_argument("--etat", nargs="?", const="", metavar="ID")
    modes.add_argument("--liberer", metavar="ID")
    parser.add_argument("--envoyer", action="store_true")
    args = parser.parse_args()
    protocole = Protocole(DEMANDE, RESULTAT)
    try:
        if args.demander:
            import api_admin
            code, res = api_admin.demander({"du": args.demander[0], "au": args.demander[1], "envoyer": args.envoyer})
            print(json.dumps(dict(res, http=code), ensure_ascii=False))
            return 0 if code == 202 else 1
        if args.etat is not None:
            print(json.dumps(protocole.etat(args.etat or None), ensure_ascii=False))
            return 0
        if args.liberer:
            protocole.liberer(args.liberer)
            print(json.dumps({"ok": True, "message": "reservation liberee"}))
            return 0
        return main()
    except (OSError, Occupe, Invalide) as erreur:
        print(json.dumps({"erreur": "suivi", "message": str(erreur)}, ensure_ascii=False))
        return 1


if __name__ == "__main__":
    sys.exit(cli())
