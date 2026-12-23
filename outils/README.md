# Index des outils

[Accueil](../README.md) · [Carte du dépôt](../docs/organisation.md) · [Maintenance](../docs/maintenance.md)

Ce dossier contient à la fois des composants installés et des outils de
contribution. Pour installer Chronos, utiliser le setup ou
`Installer Chronos.bat`, avec le [guide court](../GUIDE-SETUP.md).

| Usage | Fichiers | Point d’entrée |
|---|---|---|
| Assistant Windows | `assistant-chronos.ps1`, `demarrer-assistant.ps1` | lanceur racine ou setup |
| Console Windows | `console-chronos.ps1`, `console-chronos.vbs` | raccourci de l’installation |
| Moteur et interface | `chronos-action.ps1`, `chronos-fonctions.ps1`, `chronos-interface.ps1` | chargés par l’assistant et la console |
| Réglages | `reglages-coeur.ps1`, `reglages-fichiers.ps1` | modules chargés par leurs appelants |
| Identification des processus | `processus-coeur.ps1` | décision sans effet système, utilisée par l'arrêt du collecteur |
| Remplacements littéraux | `remplacements-coeur.ps1` | fonction sur texte en mémoire, utilisée par `personnaliser.ps1` |
| Sources de la copie | `sources-copie.ps1` | validation des inventaires et adaptateurs Git/fichiers ; générateur et paquet |
| Parcours manuel | `verifier-prerequis.ps1`, `creer-fiche-site.ps1`, `produire-copie.ps1`, `installer-collecteur.ps1`, `deployer-postes.ps1` | cinq lanceurs numérotés à la racine |
| Préparation de la clé d’export | `preparer-cle-export.ps1` | procédure d’export du tutoriel |
| Construction | `construire-exe.ps1`, `paquet-assistant.ps1`, `exe/` | `construire-exe.ps1` ; voir maintenance |
| Documentation | `regenerer-docs.ps1`, `tutoriel-html.py` | `regenerer-docs.ps1` |
| Contrôle général | `verifier-code.ps1` | Windows PowerShell 5.1, depuis la racine |
| Lots Windows | `verifier-lot.py` | comparaison en lecture seule à une copie personnalisée ; tutoriel 21.9 |
| Confidentialité | `verifier-secrets.ps1` | avant commit et envoi |
| Intégrité de Python | `python-integrite.ps1`, `python-reference.json` | appelés par l’installeur ; référence commune avec l’assistant |
| Référence de version Python | `referencer-python.ps1` | maintenance, archive et empreinte officielles explicites ; aucun téléchargement ni exécution |
| Relais de compatibilité | `essai-reglages.ps1`, `essai-reglages-fichiers.ps1` | transmettent aux essais de `tests/`, sans logique dupliquée |
| Essai de l’API | `essai-api-admin.py` | chemin cité par le tutoriel |
| Autres essais ciblés | [`../tests/`](../tests/) : `essai-*.py`, `essai-*.ps1` | contrôle général ou commande indiquée dans chaque fichier |
| Sonde plein écran | `sonde-plein-ecran.ps1` | diagnostic ciblé ; lire l’en-tête avant usage |

Les modules ne sont pas des lanceurs autonomes. Conserver les fichiers ensemble :
leurs chemins relatifs sont utilisés par l’installation et les essais. Les tests
Python du dossier [tests/](../tests/) complètent les essais de ce dossier.
