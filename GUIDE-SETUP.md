# Installer Chronos avec Chronos-Setup

**Guide court, pour un domaine sous Windows Server (2012 R2 à 2025)**

Chronos mesure, salle par salle, le temps pendant lequel les postes sont réellement
utilisés, et envoie chaque mois un rapport PDF à l'établissement. Aucune donnée
nominative : le rapport dit qu'un poste a servi, jamais à qui.

Le serveur Chronos est une **machine virtuelle Windows 11**, installée par
`Chronos-Setup.exe`. Le programme vérifie la machine, corrige ce qui peut l'être,
fait choisir les salles à mesurer, puis installe tout. Ce guide dit ce qu'il faut
préparer avant, ce que demande chaque écran, et quoi faire ensuite.

Compter une heure, plus le téléchargement des outils d'annuaire s'ils manquent
(jusqu'à trois quarts d'heure). Le `TUTORIEL` reste la référence pour tout le
détail, l'installation manuelle et le serveur Linux.

## 1. Avant de commencer

**Dans l'annuaire :**

- les postes des salles sont rangés **une unité d'organisation (OU) par salle** :
  Chronos mesure par unité, et le nom de l'unité devient celui de la salle ;
- le **bouclage de stratégie** (loopback, « traitement en boucle de rappel ») est actif, en mode **Fusionner** ou **Remplacer**, dans
  une GPO qui s'applique aux postes. Sans lui, la GPO de Chronos, liée aux unités des
  postes, n'atteint pas les utilisateurs. Le programme le vérifie, sur l'unité de
  départ puis sur les plus grandes salles, et le signale. S'il n'y en a aucun,
  activez-le en mode Fusionner ; un mode Remplacer déjà en place convient tel quel.

**Pour l'installation :** un compte **administrateur du domaine**, et un accès à
Internet depuis la VM (python.org, Windows Update).

## 2. Préparer la VM Chronos

| Élément | À faire |
|---|---|
| Système | Windows 11 Professionnel ou Éducation. Windows 11 exige une puce TPM virtuelle et le démarrage sécurisé : à activer dans l'hyperviseur. |
| Ressources | 2 processeurs, 4 Go de mémoire, 64 Go de disque. |
| Nom | `CHRONOS`, conseillé. |
| Domaine | Jointe au domaine, puis redémarrée. |
| Unité | Rangez son compte ordinateur dans une unité de **serveurs** : ni avec les postes des salles (elle serait mesurée comme eux), ni sous une GPO qui éteint les machines le soir (elle ne mesurerait plus rien). |
| Démarrage | L'hyperviseur la démarre avec l'hôte. Elle tourne jour et nuit. |

**Le réseau**, le point le plus délicat :

- une carte sur le **réseau des postes** (celui des salles), avec une **adresse
  fixe** : réservée dans le DHCP ou prise hors de sa plage. C'est l'adresse que les
  postes appelleront, **à ne plus changer ensuite**. Pas de passerelle sur cette
  carte si une autre carte sort vers Internet ;
- une carte sur le **réseau d'administration**, qui porte la passerelle ;
- comme DNS, sur les deux cartes, **les contrôleurs de domaine**, et eux seuls ;
- si un pare-feu sépare les salles de la VM : laisser passer le **port TCP 8080**
  des postes vers la VM.

Une seule carte suffit si le réseau des postes est aussi celui qui sort. Le
programme vérifie tout cela à l'étape Réseau, et propose de corriger.

## 3. Lancer Chronos-Setup

Sur la VM, **ouvert avec un compte administrateur du domaine**, double-cliquez
`Chronos-Setup.exe`. Tout est noté dans `Documents\chronos-setup-<date>.txt` : c'est
ce fichier qu'on envoie en cas de problème.

C'est le seul programme à ouvrir pour **installer, mettre à jour ou désinstaller**.
Le zip permet les mêmes opérations avec un seul lanceur, `Installer Chronos.bat`.
Les cinq étapes manuelles ne sont pas nécessaires avec cet assistant.

Si Windows supprime ou bloque `Chronos-Setup.exe`, prenez le zip de repli : voir
« Si Windows supprime le `.exe` » plus bas, après la liste des écrans.

1. **Avant d'installer** : la liste des prérequis. Cochez la case si vous êtes bien
   sur la VM Chronos. Le programme refuse de s'installer sur un contrôleur de
   domaine.
2. **Accueil** : la version qui va être installée, et celle déjà en service s'il y
   en a une.
3. **Vérifications** : chaque contrôle a une pastille, et ce qui demande une action
   s'affiche en tête.
    - **Croix rouge, bouton « Corriger »** : corrigé d'un clic (veille, fuseau
      horaire, heure). « Tout corriger » les enchaîne.
    - **Outils d'annuaire manquants** : bouton « Installer ». Téléchargement par
      Windows Update, de quelques minutes à trois quarts d'heure.
    - **Triangle orange** : à vérifier soi-même. Par exemple, une tâche d'extinction
      reçue par GPO : rangez la VM dans une autre unité.
4. **Réseau** : choisissez la carte des postes et son adresse fixe. Les corrections
   proposées s'appliquent en passant à l'étape suivante. En bureau à distance, la
   session peut couper : reconnectez-vous sur la nouvelle adresse.
5. **Établissement** :
    - le nom, tel qu'il apparaîtra dans les rapports ;
    - l'académie : **choisissez celle de votre établissement** dans la liste. Elle
      détermine la zone de vacances ; son calendrier scolaire est récupéré tout de
      suite, puis chaque année, sans intervention ;
    - les destinataires des rapports et des alertes ;
    - un destinataire hiérarchique, facultatif : il reçoit le rapport mensuel,
      jamais les alertes ;
    - le domaine de l'expéditeur : le bouton « Rechercher » le propose. Ce n'est
      jamais le domaine d'un destinataire, sinon les courriels sont refusés ;
    - un partage de dépôt, facultatif : les rapports y sont rangés par année
      scolaire, et les sauvegardes de la base dans son dossier `sauvegardes`.
      Donnez le droit **Modification** (« Lecture/Écriture » sur un NAS) au
      **compte ordinateur** de la VM (*exemple : `MONLYCEE\CHRONOS$`*) : c'est lui
      qui écrit, pas un utilisateur. Un utilisateur local du NAS ne sert donc à
      rien, et le NAS doit être joint au domaine. S'il ne propose pas les comptes
      ordinateur (Synology, par exemple), passez par un groupe du domaine : ajoutez-y
      la VM (onglet **Membres**, type d'objet **Ordinateurs**), donnez les droits au
      groupe, puis redémarrez la VM, qui ne prend ses groupes qu'au démarrage.
      L'assistant vérifie que ce partage existe : un nom mal tapé (un tiret bas
      pour un tiret) est signalé tout de suite, pas au premier dépôt.
6. **Console d'administration** (facultatif) : un outil tiers, s'il sait utiliser
   l'API de Chronos (tutoriel, annexe B), peut demander un rapport à ce serveur et
   ouvrir ceux qu'il a produits, **sans ouvrir de session dessus**.
    - l'adresse de la console (une ou plusieurs, ou un réseau) : le serveur
      Chronos n'acceptera que celle-là ;
    - la **clé d'administration de ce site** : le bouton « Générer une clé » en crée
      une ; saisissez-la aussi dans la console. Une clé distincte par site est
      recommandée.
    L'assistant écrit les deux réglages, ouvre le pare-feu à la seule adresse de la
    console et relance le collecteur : rien à faire à la main. La page de fin donne
    l'adresse à indiquer dans la console. Deux champs vides : la fonction reste
    éteinte. Pour un Chronos déjà installé, relancez l'assistant (« Mettre à jour »).
7. **Unités mesurées** : l'unité de départ, puis les unités à **exclure**, à cocher
   (serveurs, bureaux, portables, tablettes...). Tout le reste est mesuré : **une
   salle créée plus tard sera mesurée d'elle-même**, et un courriel vous le signale.
   Laissez cochée la case qui regroupe les unités d'une même salle séparées par
   modèle de PC. À droite, les **regroupements proposés** : **décochez** ceux qui
   réunissent à tort deux salles distinctes. Leurs unités gardent alors leur nom. Ce choix est gardé pour l'export de chaque nuit
   et les mises à jour, et se refait page « Unités mesurées » de la console.
8. **Récapitulatif**, puis **Installer** : le journal s'affiche en direct. Pour une
   mise à jour, **fermez d'abord la console Chronos** : elle tourne depuis le dossier
   que la mise à jour remplace. L'assistant le rappelle s'il la trouve ouverte.
9. **GPO des postes** : laissez cochée la création de la GPO `chronos`. Laissez-la
   **non liée** pour commencer (voir 4). Un avertissement « **ATTENTION : la GPO …
   interdit powershell.exe** » signale des postes qui ne seront **jamais mesurés** :
   retirez ce programme de la liste de cette stratégie avant de continuer.
   Si le nom de la GPO ou le dossier NETLOGON est déjà utilisé par des éléments
   non reconnus, l'assistant refuse le déploiement des postes avant toute
   écriture dans le domaine. Faites vérifier les éléments existants par
   l'administrateur du domaine. Les liaisons existantes restent en place lors
   d'une mise à jour sans nouvelle liaison (voir 6).
10. **Fin** : le bilan, et un bouton vers la console Chronos.

### Si Windows supprime le `.exe` : le zip de repli

Defender classe parfois `Chronos-Setup.exe` comme `Trojan:Win32/Wacatac!ml`, un
faux positif : l'exécutable n'est pas signé. Prenez alors le **zip** livré avec lui,
`Chronos-Setup-<version>.zip`. C'est le même paquet, avec le même assistant :

```text
Installer Chronos.bat    <- seul lanceur à ouvrir
GUIDE-SETUP.pdf          <- ce guide
programme/              <- fichiers techniques, à laisser ensemble
```

1. Extrayez-le dans un dossier **créé sous `C:\Program Files`**, par exemple
   `C:\Program Files\Chronos-Installation`. Les utilisateurs n'y ont qu'un droit de
   lecture : l'Explorateur demande l'élévation pour y extraire, et personne ne peut y
   glisser un fichier avant l'installation. N'utilisez ni `C:\ProgramData`, où tout
   utilisateur peut créer des fichiers, ni Téléchargements, ni le bureau.
2. Double-cliquez `Installer Chronos.bat`, puis acceptez l'élévation : l'assistant
   s'ouvre, et les écrans sont ceux décrits plus haut.
   Extrayez **tout** le zip : le lanceur a besoin du dossier `programme/` placé à
   côté de lui. Ne lancez pas le `.bat` directement depuis la vue de l'archive.
3. Une fois l'installation terminée, **supprimez le dossier extrait** : contrairement
   à l'exécutable, il reste en place après l'installation.

Si Windows affiche un avertissement au lancement du `.bat` (un zip téléchargé porte la
marque « provenant d'Internet »), faites un clic droit sur le zip, **Propriétés**, puis
cochez **Débloquer** avant d'extraire.

**N'ajoutez pas d'exclusion dans Defender** pour faire passer l'exécutable : le zip
existe pour s'en passer.

## 4. Mettre en service

1. Dans la console **Gestion des stratégies de groupe**, liez la GPO `chronos` à
   l'unité d'**une** salle.
2. Sur un poste de cette salle, fermez puis rouvrez la session.
3. Sur la VM, icône **Chronos** du bureau, page État, bouton **Salles en direct** :
   le poste apparaît dans les cinq minutes.
4. Liez ensuite la GPO aux autres salles, ou à l'unité qui les regroupe.

La mesure commence le jour où les postes émettent. Le premier rapport part au début
du mois suivant.

## 5. Au quotidien : la console Chronos

L'icône **Chronos** du bureau de la VM ouvre la console :

| Page | Contenu |
|---|---|
| État | La collecte, les postes connus, les signaux mémorisés, les tâches, le calendrier, la sauvegarde de la base, le dernier rapport. La ligne sous le titre résume : tout fonctionne, points à vérifier, collecteur arrêté. |
| Postes | Les **postes muets** : sans session depuis quelques jours de classe (3 par défaut), avec leur dernier signal et leur dernière utilisation. Un poste émet pendant une session du domaine où la GPO utilisateur est appliquée (une session locale ne la reçoit pas). Un poste muet est d'abord un poste **que personne n'utilise** ; sinon, il est éteint, débranché, sorti de la salle, sans GPO, ou une stratégie y interdit PowerShell. Une salle où aucune session n'a jamais été vue est inutilisée depuis la mise en service, ou sa GPO n'est pas liée à son unité : pour trancher, ouvrez une session sur un de ses postes, puis `schtasks /query /tn OccupationHeartbeat`. Deux vues : **par poste**, ou **par salle** (postes, muets, jamais utilisés, constat), la plus urgente en tête ; un double-clic sur une salle montre tous ses postes. Bouton **Exporter (CSV)** pour la tournée des salles. |
| Réglages | Nom, destinataires, expéditeur, partage. Pris en compte au rapport suivant. |
| Unités mesurées | Le même choix qu'à l'installation. Enregistrer relance l'export des salles. |
| Rapports | Les rapports déjà faits, par année scolaire ; un **rapport à la demande** sur une période choisie. Seuls les jours de classe comptent : un week-end ou des vacances ne donnent rien. |

Dans **Rapports**, ouvrez le PDF ou le CSV depuis la liste. Chronos ouvre une
copie accessible depuis votre session Windows. Le bouton **Copies de consultation**
permet de retrouver ces fichiers.

**Ce qui tourne tout seul :**

- la liste des salles est relue dans l'annuaire chaque nuit à 23 h 30 ;
- le rapport du mois écoulé part au début du mois : si la VM était éteinte, il
  part dès qu'elle revient ;
- la veille vérifie toutes les heures que la collecte fonctionne, et prévient les
  destinataires si elle décroche ;
- le calendrier scolaire de l'académie est récupéré chaque lundi, celui de l'année
  suivante compris, bien avant la rentrée. S'il manque à partir du 15 août, la
  veille prévient. Page État, ligne « Calendrier » ;
- la base de mesures est sauvegardée chaque nuit à 2 h 30 : les 14 dernières sur
  la VM (`C:\ProgramData\Chronos\sauvegardes`), les 30 dernières sur le partage des
  rapports, dans son dossier `sauvegardes`. Page État, ligne « Dernière
  sauvegarde ».

**Restaurer la base** : page État, ligne « Restaurer une sauvegarde », bouton
**Restaurer…**, puis choisir l'archive `chronos-sauvegarde-<date>.zip`, sur la VM ou
sur le partage. La collecte s'arrête moins d'une minute. La base remplacée est
gardée à côté (`occupation.sqlite.avant-restauration-<date>`) : rien n'est
détruit, mais les rapports ne comptent plus les mesures prises depuis la
sauvegarde.

**La sauvegarde contient aussi les réglages**, sans le jeton ni aucun mot de passe,
et les unités mesurées.

## 6. Mettre à jour, reprendre, désinstaller

Relancez le nouveau `Chronos-Setup.exe` sur la VM. L'accueil propose :

- **Mettre à jour ou réinstaller** : les réglages et la base de mesures sont
  conservés. À l'étape « GPO des postes », laissez cochée « Créer ou mettre à
  jour la GPO » pour que la tâche des postes soit réécrite avec les réglages de
  cette version ; ne cochez pas la liaison si la GPO est déjà liée (les liaisons
  existantes ne sont pas modifiées) ;
- **Modifier seulement les unités mesurées** ;
- **Reprendre une installation sauvegardée**, sur une VM neuve (machine refaite
  ou remplacée) : à l'accueil, choisissez-le, puis l'archive
  `chronos-sauvegarde-<date>.zip` du dossier `sauvegardes` du partage. Les pages
  se remplissent de ses réglages et de ses unités : revoyez-les. L'installation
  reprend ensuite les mesures. Un nouveau jeton est créé : **laissez cochée la
  création de la GPO** à l'étape suivante, qui le dépose pour les postes. Sans
  elle, ils n'émettraient plus ;
- **Désinstaller Chronos** : par défaut, seul le serveur est retiré ; la GPO,
  ses liaisons et le script NETLOGON sont conservés. Les postes continuent de
  tenter leurs envois pendant l'arrêt. Pour retirer également leur déploiement,
  cochez **Retirer aussi le déploiement des postes** : un compte administrateur
  du domaine est nécessaire ; la tâche des postes disparaît à leur prochain
  rafraîchissement. La suppression des mesures, rapports et réglages est un
  choix indépendant, décoché par défaut. Le récapitulatif de confirmation précise
  le périmètre choisi.

## 7. En cas de problème

| Ce que vous voyez | Cause probable | Que faire |
|---|---|---|
| `Chronos-Setup.exe` disparaît, ou Defender signale `Wacatac` | Faux positif sur un exécutable non signé | Prendre le zip `Chronos-Setup-<version>.zip` et lancer `Installer Chronos.bat` (chapitre 3, « Si Windows supprime le `.exe` »). Pas d'exclusion dans Defender. |
| Aucun poste dans « Salles en direct » | GPO non liée, bouclage absent, ou port 8080 filtré entre les salles et la VM | Vérifier le lien et le bouclage ; depuis un poste : `Test-NetConnection <adresse de la VM> -Port 8080` |
| Une salle reste à 0 % alors qu'elle sert ; parfois une erreur « Windows Script Host » à l'ouverture de session | Une stratégie interdit `powershell.exe` dans cette salle | Dans la gestion des stratégies de groupe, retirer `powershell.exe` de « Ne pas exécuter les applications Windows spécifiées », puis rouvrir une session. L'usage passé n'est pas récupérable. |
| « Le collecteur ne répond pas » | Le collecteur s'est arrêté | Page État, bouton **Journal du collecteur**. Il redémarre seul dans les cinq minutes ; sinon, relancer le setup et choisir « Mettre à jour ». |
| Aucun courriel | Domaine d'expéditeur refusé par la messagerie du destinataire | Page Réglages : changer de domaine d'expéditeur (bouton « Rechercher ») |
| Rapport à la demande vide | Période sans jour de classe, ou mesure pas encore commencée | Choisir une période de classe, après la mise en service |
| Heures décalées dans les rapports | Fuseau horaire ou heure de la VM | Relancer le setup : les vérifications le corrigent |
| « Calendrier absent » (page État, ou courriel de la veille) | Académie non réglée, ou pas d'accès à Internet | Page Réglages : l'académie ; sinon `C:\ProgramData\Chronos\calendrier.log` |
| Une tâche marquée « à vérifier » | Tâche suspendue, ou terminée en erreur | Page État : la ligne explique le code de fin et dit quoi faire ; son bouton **Journal** ouvre le journal concerné. La veille « en erreur » a en fait signalé une anomalie : la ligne dit laquelle, et si elle dure. |
| « Sur cette machine seulement » (ligne « Dernière sauvegarde »), ou rien sur le partage | Le compte ordinateur de la VM ne peut pas écrire sur le partage | Ses droits : chapitre 3, étape 5 (NAS compris). Détail dans `C:\ProgramData\Chronos\sauvegarde.log` |

**Pour demander de l'aide**, ouvrez une issue sur le
[dépôt du projet](https://github.com/OozineLab/chronos/issues) et décrivez ce que vous
voyez. Les fichiers utiles au diagnostic :

- `Documents\chronos-setup-<date>.txt` et `Documents\chronos-console.txt` ;
- `C:\ProgramData\Chronos\collecteur.log`.

Ces journaux contiennent les données de votre site (domaine, adresses, noms de
machines et de comptes, courriels). Une issue est publique : **ne joignez pas les
fichiers entiers**, recopiez seulement les lignes utiles, après en avoir retiré ces
données. Ne publiez jamais `chronos.env`, `site.psd1` ni une clé.
