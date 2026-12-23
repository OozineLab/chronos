# <img src="docs/chronos.png" width="36" alt=""> Chronos

**Mesure de l’occupation réelle des salles informatiques.**

Chronos mesure le temps pendant lequel les postes d’un établissement sont
réellement utilisés, et en tire chaque mois un rapport PDF et CSV par salle et par
poste. Il fonctionne sur un domaine Active Directory.

[Installation](GUIDE-SETUP.md) · [Documentation](TUTORIEL.md) · [Versions](https://github.com/OozineLab/chronos/releases) · [Contribuer](CONTRIBUTING.md)

## Ce que fait Chronos

- Une GPO lance sur chaque poste un script qui signale, toutes les 5 minutes, si la
  session est utilisée : clavier ou souris actifs, ou plein écran.
- Un serveur Chronos reçoit ces signaux et les rattache aux salles, d’après les
  unités d’organisation (OU) de l’annuaire.
- Le rapport mensuel ne compte que les jours de classe. Il part par courriel et peut
  être déposé sur un partage. Un rapport peut aussi être demandé pour une période.

**Aucune donnée nominative.** Un poste n’envoie que son nom, sa durée d’inactivité,
l’état de verrouillage et la présence d’un plein écran. Ni compte, ni adresse IP, ni
application ouverte. Voir [Sécurité et vie privée](TUTORIEL.md#24-sécurité-et-vie-privée).

**Exemple de rapport**, avec des données entièrement fictives :
[PDF](exemple/rapport-demo.pdf) · [CSV](exemple/rapport-demo.csv).

## Prérequis

- Un domaine Active Directory sous Windows Server (2012 R2 à 2025).
- Dans l’annuaire, **une unité d’organisation (OU) par salle**, qui contient les
  postes de cette salle : c’est ainsi que Chronos sait où se trouve chaque poste.
- Le **bouclage de stratégie** (« loopback », mode Fusionner ou Remplacer) actif sur
  les postes des salles : il permet à une GPO liée aux postes d’agir sur la session
  de l’utilisateur. L’assistant vérifie sa présence.
- Des postes sous Windows 10 ou 11, avec Windows PowerShell 5.1.
- Une machine virtuelle Windows 11 jointe au domaine, allumée en permanence, que les
  postes peuvent joindre sur le port TCP 8080.
- Un compte administrateur du domaine pour l’installation.

Le calendrier scolaire se règle à l’installation : choisissez **votre académie** dans
la liste, et Chronos récupère les vacances correspondantes sur les données ouvertes de
l’Éducation nationale. Sans ce réglage, c’est le calendrier de la
zone A livré avec le code qui s’applique.

## Installation

1. Télécharger `Chronos-Setup` depuis les
   [versions publiées](https://github.com/OozineLab/chronos/releases).
2. Le lancer sur la machine virtuelle et suivre l’assistant.
3. Lier la GPO « chronos », créée par l’assistant, à une seule salle, vérifier la collecte, puis élargir.

Le [guide d’installation](GUIDE-SETUP.md) ([PDF](GUIDE-SETUP.pdf)) décrit chaque écran.
Le [tutoriel](TUTORIEL.md) ([PDF](TUTORIEL.pdf)) couvre l’exploitation, le dépannage
et l’installation manuelle.

## Limites connues

- **L’exécutable n’est pas signé.** Windows ou Defender peut le bloquer ; le ZIP
  livré à côté contient le même assistant.
- **Un poste changé de salle emporte ses heures** : tout son historique de l’année
  est compté dans sa nouvelle salle.
- **Les postes ont besoin de VBScript**, que Microsoft retire progressivement de
  Windows : il sert à lancer la mesure sans afficher de fenêtre.
- `/occupation` et `/sante` répondent sans authentification : limiter par pare-feu les
  réseaux qui joignent le port 8080.
- Le serveur Linux est un parcours historique, qui n’est plus testé actuellement.

## Le projet

Chronos est développé sur du temps libre, d’abord pour les besoins de ses auteurs, et
partagé parce qu’il peut servir à d’autres établissements. Les retours et les
contributions sont bienvenus : voir [CONTRIBUTING.md](CONTRIBUTING.md). Il est fourni
sans garantie ni délai de réponse.

## Développement

[Contribuer](CONTRIBUTING.md) · [Organisation du dépôt](docs/organisation.md) · [Architecture et tests](ARCHITECTURE.md) · [Maintenance et construction](docs/maintenance.md)

## Licence

Chronos est distribué sous la [licence GNU GPL v3](LICENSE).
