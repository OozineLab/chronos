#!/usr/bin/env python3
"""
Courriel "nouvelle unite mesuree", envoye par l'export des salles du serveur
Chronos (ad/export-salles-local.ps1) quand une unite de l'annuaire est
mesuree pour la premiere fois.

    python signaler_unites.py nouvelles.json

nouvelles.json : liste de {"unite": ..., "salle": ..., "postes": n}.

Une salle creee plus tard dans l'annuaire est mesuree sans rien toucher.
Ce courriel en est la contrepartie : une unite qui n'est pas une salle (un
nouveau groupe de serveurs, une unite de test) se voit le lendemain, pas au
rapport du mois. Il part aux destinataires des alertes, jamais a la
hierarchie.
"""

import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import configuration  # noqa: E402,F401  (charge chronos.env)
import veille  # noqa: E402  (destinataires des alertes et remise)


def texte_et_objet(nouvelles):
    lignes = []
    for n in nouvelles:
        postes = int(n.get("postes", 0))
        s = "s" if postes > 1 else ""
        lignes.append("  - %s : %d poste%s, compté%s dans la salle « %s »"
                      % (n["unite"], postes, s, s, n["salle"]))
    plusieurs = len(nouvelles) > 1
    s = "s" if plusieurs else ""
    objet = "nouvelle%s unité%s mesurée%s" % (s, s, s)
    if plusieurs:
        suite = ("Rien à faire si ce sont de vraies salles.\n\n"
                 "Sinon, relancez le setup du serveur Chronos, choix « modifier les unités "
                 "mesurées », et cochez-les parmi les unités à exclure : elles ne seront plus "
                 "mesurées dès l'export suivant.")
    else:
        suite = ("Rien à faire si c'est une vraie salle.\n\n"
                 "Sinon, relancez le setup du serveur Chronos, choix « modifier les unités "
                 "mesurées », et cochez-la parmi les unités à exclure : elle ne sera plus "
                 "mesurée dès l'export suivant.")
    texte = ("%s dans l'annuaire, mesurée%s depuis l'export de cette nuit :\n\n%s\n\n%s"
             % ("Nouvelles unités" if plusieurs else "Nouvelle unité", s, "\n".join(lignes), suite))
    return objet, texte


def main():
    if len(sys.argv) != 2:
        print(__doc__)
        return 2
    with open(sys.argv[1], encoding="utf-8-sig") as fichier:
        nouvelles = json.load(fichier)
    if isinstance(nouvelles, dict):
        nouvelles = [nouvelles]
    if not nouvelles:
        return 0
    objet, texte = texte_et_objet(nouvelles)
    return 0 if veille.alerter(objet, texte) else 1


if __name__ == "__main__":
    sys.exit(main())
