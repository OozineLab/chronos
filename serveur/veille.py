#!/usr/bin/env python3
"""
Veille du collecteur : portage de veille-collecteur.sh pour Windows, en Python
et bibliotheque standard.

    python veille.py            # un controle, alerte si besoin
    python veille.py --essai    # affiche le diagnostic, n'envoie rien

Lancee chaque heure par une tache planifiee. Silencieuse tant que tout va
bien. Elle alerte si :

  - le collecteur ne repond plus ;
  - l'annuaire ne lui a transmis aucun poste ;
  - plus aucun poste n'emet en pleine journee de classe ;
  - le calendrier scolaire de l'annee manque (a partir du 15 aout, celui de
    l'annee qui commence) : sans lui, ses vacances compteraient comme des
    jours de classe. Alerte a part, une fois par jour au plus.

Une alerte part a la premiere detection, puis un rappel par jour au plus tant
que la panne dure, et un message de retour a la normale quand elle cesse :
une collecte qui doit durer une annee scolaire ne se surveille pas toute
seule, mais un courriel par heure finit toujours dans un filtre.

Configuration, lue par configuration.py :

    OCC_PORT              port du collecteur, 8080 par defaut
    OCC_MAIL_ALERTES      destinataires des alertes ; a defaut, OCC_MAIL_RAPPORT
                          sans le destinataire hierarchique
    OCC_MINI_POSTES       postes actifs attendus en journee, 1 par defaut
    OCC_HEURE_DEBUT/FIN   plage de controle en heures pleines, 9 et 16
    OCC_ACADEMIE          academie du calendrier, cite dans l'alerte
"""

import argparse
import json
import logging
import os
import sys
import time
import urllib.request
import urllib.error
from datetime import date, datetime

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import configuration  # noqa: E402
import envoyer_rapport  # noqa: E402  (journal, destinataires et remise)

ETAT = os.path.join(configuration.DOSSIER_DONNEES, "veille.etat")
ETAT_CALENDRIER = os.path.join(configuration.DOSSIER_DONNEES, "veille-calendrier.etat")
RAPPEL = 24 * 3600
log = logging.getLogger("veille")


def lire_json(url):
    # Pas de proxy : le collecteur est local, et un proxy academique
    # intercepterait la requete.
    ouvreur = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    with ouvreur.open(url, timeout=10) as reponse:
        return json.load(reponse)


def jour_de_classe(jour):
    """Vrai si c'est un jour de classe ; en cas de doute, on controle quand meme.

    Les grandes vacances sont exclues par la regle commune du calendrier.
    Mieux vaut une alerte de trop qu'une panne muette.
    """
    try:
        from calendrier import Calendrier, calendrier_courant
        cal = Calendrier(calendrier_courant(jour=jour))
        return cal.est_ouvre(jour)
    except Exception:
        return True


def diagnostic(maintenant=None):
    """Renvoie le probleme constate, ou None si tout va bien."""
    maintenant = maintenant or datetime.now()
    base = "http://127.0.0.1:%s" % os.getenv("OCC_PORT", "8080")
    try:
        sante = lire_json(base + "/sante")
    except urllib.error.HTTPError as erreur:
        # 503 est volontaire : les veilles qui ne lisent que le code HTTP
        # detectent aussi la panne. Ne reprendre aucun detail recu dans l'alerte.
        with erreur:
            if erreur.code == 503:
                try:
                    sante = json.load(erreur)
                except (ValueError, OSError):
                    sante = None
                if isinstance(sante, dict) and sante.get("journal") == "erreur_ecriture":
                    return ("Le collecteur répond mais le journal SQLite ne peut plus écrire. "
                            "Les lots restent en mémoire pour réessai ; un arrêt peut les perdre. "
                            "Vérifier l'espace disque, les droits et le verrouillage de la base.")
        return "Le collecteur signale une erreur HTTP %d sur /sante." % erreur.code
    except Exception as erreur:
        return "Le collecteur ne répond pas sur %s (service arrêté ?) : %s" % (base, erreur)
    if int(sante.get("postes_mappes", 0)) <= 0:
        return "Aucun poste dans le mapping : l'export de l'annuaire ne remonte plus rien."
    debut = int(os.getenv("OCC_HEURE_DEBUT", "9"))
    fin = int(os.getenv("OCC_HEURE_FIN", "16"))
    if debut <= maintenant.hour <= fin and jour_de_classe(maintenant.date()):
        try:
            actifs = int(lire_json(base + "/occupation")["global"]["actifs"])
        except Exception as erreur:
            return "Le collecteur répond mais son état par salle est illisible : %s" % erreur
        if actifs < int(os.getenv("OCC_MINI_POSTES", "1")):
            return ("Aucun poste actif à %dh un jour de classe : les postes n'émettent plus "
                    "(GPO, pare-feu, jeton ?)." % maintenant.hour)
    return None


def calendrier_manquant(jour=None):
    """Annee scolaire dont le calendrier manque, ou None.

    A partir du 15 aout, c'est celui de l'annee qui commence qu'il faut ;
    avant, celui de l'annee en cours. maj-calendrier.py --auto l'a d'ordinaire
    recupere bien avant : cette alerte signale qu'il n'a pas pu.
    """
    jour = jour or date.today()
    debut = jour.year if (jour.month, jour.day) >= (8, 15) else jour.year - 1
    annee = "%d-%d" % (debut, debut + 1)
    try:
        from calendrier import annees_disponibles
        return None if annee in annees_disponibles() else annee
    except Exception:
        return None                         # calendrier illisible : la veille principale suffit


def veiller_calendrier(maintenant):
    """Alerte calendrier manquant, avec son propre etat : elle ne se melange
    pas aux pannes du collecteur."""
    annee = calendrier_manquant()
    if not annee:
        if os.path.exists(ETAT_CALENDRIER):
            os.remove(ETAT_CALENDRIER)
            log.info("calendrier scolaire de nouveau present")
        return
    log.warning("calendrier scolaire %s absent", annee)
    try:
        with open(ETAT_CALENDRIER, encoding="utf-8") as f:
            dernier = float(f.read().strip() or 0)
    except (OSError, ValueError):
        dernier = 0
    if maintenant - dernier < RAPPEL:
        return
    academie = os.getenv("OCC_ACADEMIE", "").strip()
    texte = ("Le calendrier scolaire %s est absent. Sans lui, les vacances de cette année seraient "
             "comptées comme des jours de classe, et les taux d'occupation seraient faux.\n\n"
             "Chronos le récupère lui-même chaque semaine sur data.education.gouv.fr, pour l'académie "
             "réglée dans OCC_ACADEMIE (%s). À vérifier : l'académie, puis l'accès du serveur à "
             "Internet. Le détail est dans %s. À défaut, il se produit à la main : chapitre 7 du "
             "tutoriel." % (annee, academie or "non réglée",
                            os.path.join(configuration.DOSSIER_DONNEES, "calendrier.log")))
    if alerter("calendrier scolaire manquant", texte):
        os.makedirs(os.path.dirname(ETAT_CALENDRIER), exist_ok=True)
        with open(ETAT_CALENDRIER, "w", encoding="utf-8") as f:
            f.write(str(maintenant))


def destinataires_alertes():
    brut = os.getenv("OCC_MAIL_ALERTES") or os.getenv("OCC_MAIL_RAPPORT", "")
    ancien = os.environ.pop("OCC_MAIL_HIERARCHIE", None)   # la hierarchie ne recoit pas les alertes
    os.environ["OCC_MAIL_RAPPORT"] = brut
    try:
        return envoyer_rapport.destinataires()
    finally:
        if ancien is not None:
            os.environ["OCC_MAIL_HIERARCHIE"] = ancien


def alerter(objet, texte):
    liste = destinataires_alertes()
    expediteur = os.getenv("OCC_MAIL_EXPEDITEUR", "").strip()
    if not liste or "@" not in expediteur:
        log.error("alerte impossible a envoyer, destinataire ou expediteur manquant : %s", texte)
        return False
    from email.message import EmailMessage
    message = EmailMessage()
    site = os.getenv("OCC_NOM_SITE", "").strip()
    message["From"] = envoyer_rapport.nom_affichage("Veille", site)
    message["To"] = ", ".join(liste)
    message["Subject"] = "Chronos%s : %s" % (" " + site if site else "", objet)
    envoyer_rapport.entetes(message)
    message.set_content("%s\n\nConstaté le %s.\n\n-- \nChronos, veille du collecteur."
                        % (texte, datetime.now().strftime("%d/%m/%Y à %H:%M")), cte="quoted-printable")
    return not envoyer_rapport.remettre(message, expediteur, liste)


def main():
    analyseur = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    analyseur.add_argument("--essai", action="store_true", help="afficher le diagnostic sans rien envoyer")
    args = analyseur.parse_args()
    envoyer_rapport.journaliser()

    probleme = diagnostic()
    if args.essai:
        print(probleme or "Tout va bien.")
        manque = calendrier_manquant()
        print("Calendrier scolaire %s absent." % manque if manque else "Calendrier scolaire présent.")
        return 1 if probleme or manque else 0

    maintenant = time.time()
    veiller_calendrier(maintenant)
    if not probleme:
        if os.path.exists(ETAT):
            os.remove(ETAT)
            log.info("retour a la normale")
            alerter("retour à la normale", "Le collecteur répond de nouveau normalement.")
        return 0

    log.warning(probleme)
    try:
        with open(ETAT, encoding="utf-8") as f:
            dernier = float(f.read().strip() or 0)
    except (OSError, ValueError):
        dernier = 0
    if maintenant - dernier < RAPPEL:
        return 1                                   # deja signale recemment
    if alerter("anomalie", probleme):
        os.makedirs(os.path.dirname(ETAT), exist_ok=True)
        with open(ETAT, "w", encoding="utf-8") as f:
            f.write(str(maintenant))
    return 1


if __name__ == "__main__":
    sys.exit(main())
