#!/usr/bin/env python3
"""
Chargement de la configuration, pour que le collecteur tourne aussi sous
Windows.

Sous Linux, c'est systemd qui lit /etc/occupation.env (EnvironmentFile) et
place les reglages dans l'environnement : le Python se contente de os.getenv.
Sous Windows, une tache planifiee ne sait pas lire un fichier
d'environnement. Sans ce module, le collecteur retomberait sur ses valeurs par
defaut, qui etaient des chemins Linux, et echouerait sans message clair.

Le choix de lire le fichier ici, en Python, plutot que dans une enveloppe
PowerShell, est volontaire : une enveloppe en $ErrorActionPreference = 'Stop'
tue le collecteur au premier message qu'il ecrit sur sa sortie d'erreur, ce
qu'il fait des son demarrage.

Regles
------
- OCC_CONFIG designe le fichier a lire. A defaut, sous Windows :
  %ProgramData%\\Chronos\\chronos.env. Sous Linux, rien n'est lu sans
  OCC_CONFIG : systemd s'en charge deja, et ce fichier y est reserve a root.
- Une variable deja presente dans l'environnement n'est JAMAIS ecrasee : ce
  qui est regle explicitement l'emporte sur le fichier.
- Format identique a occupation.env.exemple : CLE=valeur, une par ligne. Les
  lignes vides et celles qui commencent par # sont ignorees. Seul le premier
  signe = separe la cle de la valeur, car une expression reguliere peut en
  contenir. Un # au milieu d'une valeur en fait partie : un mot de passe ou une
  expression peuvent en porter. Une paire de guillemets autour de la valeur
  est retiree.

Le module agit des son import : il doit etre importe AVANT tout module qui lit
l'environnement au chargement, comme collecteur.py et journal.py.
"""

import os

if os.name == "nt":
    DOSSIER_DONNEES = os.path.join(os.environ.get("ProgramData", r"C:\ProgramData"), "Chronos")
    FICHIER_DEFAUT = os.path.join(DOSSIER_DONNEES, "chronos.env")
else:
    # Inchange depuis l'origine : l'installation Linux ne doit rien remarquer.
    DOSSIER_DONNEES = "/var/lib/occupation"
    FICHIER_DEFAUT = None

# Ce qui a ete lu, pour que le collecteur puisse le journaliser au demarrage.
FICHIER_LU = None
CLES_CHARGEES = []


def lire(chemin):
    """Renvoie les paires (cle, valeur) d'un fichier au format CLE=valeur."""
    paires = []
    with open(chemin, encoding="utf-8-sig") as fichier:
        for numero, ligne in enumerate(fichier, 1):
            ligne = ligne.strip()
            if not ligne or ligne.startswith("#"):
                continue
            if "=" not in ligne:
                raise ValueError(f"{chemin}, ligne {numero} : pas de signe = ({ligne!r})")
            cle, valeur = ligne.split("=", 1)
            cle, valeur = cle.strip(), valeur.strip()
            if len(valeur) >= 2 and valeur[0] == valeur[-1] and valeur[0] in "\"'":
                valeur = valeur[1:-1]
            paires.append((cle, valeur))
    return paires


def charger(chemin=None):
    """Place dans l'environnement les reglages du fichier, sans rien ecraser.

    Renvoie la liste des cles effectivement chargees.
    """
    global FICHIER_LU, CLES_CHARGEES
    chemin = chemin or os.environ.get("OCC_CONFIG") or FICHIER_DEFAUT
    if not chemin or not os.path.isfile(chemin):
        # Un OCC_CONFIG qui designe un fichier absent est une erreur de
        # configuration, pas un cas normal : le dire plutot que de retomber
        # en silence sur les valeurs par defaut.
        if os.environ.get("OCC_CONFIG") and chemin == os.environ.get("OCC_CONFIG"):
            raise FileNotFoundError(f"OCC_CONFIG designe un fichier introuvable : {chemin}")
        return []
    chargees = []
    for cle, valeur in lire(chemin):
        if cle not in os.environ:
            os.environ[cle] = valeur
            chargees.append(cle)
    FICHIER_LU = chemin
    CLES_CHARGEES = chargees
    return chargees


charger()

# Un poste sans clavier ni souris mais avec une fenetre en plein ecran (video,
# diaporama d'un cours) reste "actif" pendant cette duree au plus, en secondes, a
# partir du moment ou il depasse OCC_IDLE_ACTIF. 0 desactive la regle. Lue ici :
# le collecteur compte avec cette valeur, et le rapport doit ecrire la meme.
VIDEO_MAX = int(os.getenv("OCC_VIDEO_MAX", "10800"))    # 3 h
