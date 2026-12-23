# Tests du comptage

Depuis la racine du dépôt, avec Python 3.13 et sa bibliothèque standard :

```powershell
python -B -m unittest discover -s tests -v
```

Les calendriers et les petites bases SQLite sont entièrement fictifs. Les
variables de configuration sont isolées avant l'import des modules ; aucune
fiche ni configuration réelle n'est lue. Les dates d'édition sont figées et les
fils des journaux sont arrêtés avant le nettoyage des dossiers temporaires.
Aucun collecteur, courriel, navigateur, installation ou PDF n'est lancé.

Les tests vérifient le résultat métier : jours retenus, minutes, plafonds,
seuils, arrivée et retrait, inventaires, taux pondérés des salles, CSV et créneaux.
Ils ne fixent pas une décision encore à discuter sur l'attribution historique
d'un poste déplacé ; ils vérifient seulement le plafond commun à sa journée.

## Organisation

- `test_*.py` : tests Python découverts par `unittest`.
- `essai-*.ps1` : réglages, droits Windows, clé d’export, paquet assistant et contrôle du déploiement AD/NETLOGON (doubles locaux).
- `essai-*.py` : personnalisation, plein écran et structure du rapport.

Les essais ciblés sont lancés explicitement par `outils/verifier-code.ps1` :
`unittest discover` seul ne les exécute pas. Le contrôle général doit donc rester
le point d’entrée pour une validation complète. L’essai API conserve son chemin
`outils/essai-api-admin.py`, cité par le tutoriel.

Exemples depuis la racine :

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests/essai-reglages.ps1
python -B tests/essai-rapport-mise-en-page.py
```

La commande `outils/verifier-code.ps1` et le workflow GitHub découvrent ce
dossier automatiquement. Cette couverture ne remplace ni les essais de
concurrence SQLite, ni les tests complets d'installation ou d'impression PDF.
