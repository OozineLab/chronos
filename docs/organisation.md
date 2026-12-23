# Organisation du dépôt

[Accueil](../README.md) · [Maintenance](maintenance.md) · [Index des outils](../outils/README.md)

## Trois usages distincts

- **Installer Chronos** : utiliser le setup ou le lanceur du paquet, avec le
  [guide court](../GUIDE-SETUP.md). Les scripts internes ne sont pas des points
  d’entrée pour l’utilisateur.
- **Maintenir une installation existante** : suivre le
  [tutoriel](../TUTORIEL.md) correspondant à son parcours. Les cinq lanceurs
  numérotés sont conservés pour la compatibilité.
- **Développer et livrer** : lire [CONTRIBUTING.md](../CONTRIBUTING.md), puis le
  [guide de maintenance](maintenance.md).

## Carte des composants

| Sources | Destination ou usage | Appelant principal |
|---|---|---|
| `serveur/` | collecteur, rapports, calendrier, veille ; code Windows sous `C:\Chronos` | assistant et installeur Windows ; tâches planifiées |
| `poste/heartbeat.ps1`, `poste/lanceur.vbs` | `NETLOGON\occupation`, puis session utilisateur des postes | GPO Chronos |
| `ad/export-salles-local.ps1` | export des salles depuis la machine Chronos | assistant Windows |
| `ad/export-salles.ps1`, `ad/cle-export.ps1` | export depuis le contrôleur ; fichiers sous `%ProgramData%\Chronos-export` | parcours manuel et tâche « Occupation - export AD » |
| autres scripts `ad/` | préparation et contrôle de l’annuaire, du DNS et de la GPO | administration manuelle ou outils de déploiement |
| scripts graphiques `outils/` | assistant et console Windows | `Installer Chronos.bat`, setup et raccourcis installés |
| `outils/exe/` | sources C#, manifeste et icône du setup ; icône aussi utilisée à l’exécution | `outils/construire-exe.ps1` et interface Windows |
| `tests/`, `outils/essai-api-admin.py` | vérifications avec des données fictives | `outils/verifier-code.ps1` et GitHub Actions |
| `exemple/` | démonstration fictive et sorties de référence | `exemple/demo.py`, régénération des documents |
| `zabbix/` | modèle de supervision facultatif | import par l’administrateur |
| `docs/` | documentation du dépôt et de sa maintenance | contributeurs |

Les réglages et données Windows sont distincts du code, notamment sous
`%ProgramData%\Chronos`. Ce tableau est une carte d’orientation, pas une
procédure de copie manuelle ou un manifeste exhaustif de livraison.

## Pourquoi conserver des fichiers à la racine ?

Les lanceurs, `personnaliser.ps1`, `site.exemple.psd1`, les guides et leurs PDF
sont déjà référencés par les installations, le setup ou la documentation.
Les déplacer demande d’adapter et de vérifier ces consommateurs ensemble.
La fiche réelle `site.psd1` reste locale et ignorée par Git.

Les chemins de production, noms de tâches, GPO, base et scripts NETLOGON restent
stables. Les essais de développement sont regroupés dans `tests/` ; leurs appels dans
le contrôle général suivent ce chemin. Deux relais pour les essais des réglages
conservent les commandes utilisées par le workflow GitHub existant. Seul l’essai API reste
dans `outils/`, car son chemin est cité par le tutoriel. Les
composants installés restent à leurs chemins actuels.

## Sources et paquet livré

Le dépôt Git contient tout le projet. Le paquet de l’assistant présente seulement
`Installer Chronos.bat` et `GUIDE-SETUP.pdf` à sa racine ; ses fichiers techniques
restent ensemble sous `programme/`. Le ZIP livré et le ZIP embarqué dans le setup
sont identiques. Ne déplacer ni extraire séparément leurs composants.

## Parcours historique Linux

Les scripts shell, le service systemd et les instructions Linux sont conservés,
mais ce parcours n’est plus testé actuellement. Les correctifs de sécurité du
code commun restent concernés. `rapport.ps1` et `Rapport occupation salles.bat`
sont des outils du parcours historique par SSH, pas les lanceurs de la console
Windows. Aucun fichier Linux n’est supprimé par ce rangement.
