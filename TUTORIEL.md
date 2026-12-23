# Chronos — mesurer l'occupation des salles informatiques

**Guide d'installation et d'exploitation**

Ce guide permet d'installer Chronos dans un établissement, sans aide extérieure,
puis de le faire vivre au fil de l'année scolaire. Chaque étape se
termine par un contrôle, et les pièges les plus trompeurs sont signalés au passage.

> **Domaine sous Windows Server ?** Le chemin le plus court est `Chronos-Setup.exe`
> sur une VM Windows 11 : il vérifie, corrige et installe tout. Voir le guide court
> **`GUIDE-SETUP.pdf`**. Ce tutoriel reste la référence pour le détail, l'installation
> manuelle et le serveur Linux.

Pour installer, mettre à jour ou désinstaller avec l'assistant, il n'y a qu'un
point d'entrée : l'exécutable, ou `Installer Chronos.bat` dans son zip. Ce zip
présente le lanceur et `GUIDE-SETUP.pdf` à la racine, et les fichiers techniques
dans `programme/`. Extrayez **tout** dans un dossier protégé sous `C:\Program Files`
(voir le guide court), puis ouvrez le lanceur ; ne l'exécutez pas depuis l'archive.
Les cinq étapes du chapitre 3 bis sont le parcours manuel de compatibilité.

Dans l'assistant et la console, une action reste occupée jusqu'à confirmation de
sa fin et de son code de sortie. Si son compte rendu devient illisible, le suivi
continue : attendez la fin, sans lancer une seconde opération. Une fois l'action
terminée, son résultat est traité et un avertissement signale le compte rendu
manquant ; son dossier de travail est conservé pour diagnostic. Si l'état du
processus reste inaccessible, la surveillance reste active : vérifiez le
processus avant de fermer puis relancer l'application.

Les exemples utilisent un lycée fictif, **MonLycee** (domaine `monlycee.lan`),
avec les mêmes valeurs que les scripts du projet et `site.exemple.psd1`. Elles
sont signalées ainsi : *exemple : `10.10.0.20`*.

Pour régénérer les documents du dépôt, voir [la maintenance](docs/maintenance.md#mettre-à-jour-les-documents).
Si l'impression échoue, la commande signale une erreur et conserve l'ancien PDF.

---

## Sommaire

**Partie 1 — Comprendre**

1. Ce que fait Chronos
2. Les prérequis, et les vérifications à faire avant tout

**Partie 2 — Installer**

3. Préparer le dossier du projet pour votre site
3 bis. Installer sous Windows : le parcours manuel de compatibilité
4. Créer le serveur
5. Donner au serveur une adresse sur le réseau des postes
6. Installer le collecteur
7. Le calendrier scolaire
8. Brancher l'annuaire Active Directory
9. Le nom DNS du collecteur (facultatif)
10. Déployer sur les postes : SYSVOL et GPO
11. Les rapports PDF
12. Le courriel
13. L'envoi mensuel et le dépôt sur un partage
14. La surveillance
15. Le raccourci sur le poste d'administration
16. Zabbix (facultatif)
17. Recette : la liste de contrôle finale

**Partie 3 — Exploiter**

18. Ce qui se passe tout seul, jour après jour
19. Lire le rapport
20. Quand l'annuaire change
21. Les tâches courantes
22. Chaque année : le nouveau calendrier
23. Dépannage
24. Sécurité et vie privée
25. Désinstaller

**Annexes** — A. Les fichiers · B. L'interface du collecteur · C. Le CSV ·
D. La base de données · E. Les paramètres

---

# Partie 1 — Comprendre

## 1. Ce que fait Chronos

### 1.1 La question, et la réponse

Chronos répond à une question simple : **les salles informatiques servent-elles ?**
Pour chaque poste et pour chaque salle, il calcule un taux d'occupation sur
l'année scolaire — hors week-ends, jours fériés et vacances — et l'envoie chaque
mois par courriel sous forme de rapport PDF.

Il ne mesure pas qu'un poste est **allumé**, ni même qu'une session y est
**ouverte** : il mesure qu'**une personne l'utilise**. Une session ouverte mais
laissée sans clavier ni souris depuis plus de 10 minutes, ou verrouillée, ne compte
pas. Exception : une fenêtre en **plein écran** (vidéo ou diaporama d'un cours)
compte encore pendant 3 heures au plus sans action (durée réglable), puisque
l'enseignant qui diffuse ne touche ni clavier ni souris.

### 1.2 Ce qui est collecté — et ce qui ne l'est pas

Toutes les 5 minutes, chaque poste en session envoie quatre informations :

| Information | Exemple |
|---|---|
| Le nom du poste | `POSTE-00184` |
| Le temps écoulé depuis la dernière action au clavier ou à la souris | `42` secondes |
| La session est-elle verrouillée ? | non |
| La fenêtre au premier plan occupe-t-elle tout un écran ? | non |

**Aucune donnée nominative** ne quitte le poste : ni identifiant, ni nom
d'utilisateur, ni adresse IP, ni application ouverte. Le rapport dit qu'un poste
a servi, jamais à qui. Quand plusieurs sessions sont ouvertes sur un même poste
(changement d'utilisateur), chacune est jugée seule : le verrouillage d'une session
ne rend pas les autres « verrouillées ». Et une session verrouillée se tait tant
qu'une autre session, déverrouillée, est ouverte sur le poste : seule la personne
qui l'utilise est prise en compte. La quatrième information est un simple oui ou non : le poste
regarde si la fenêtre au premier plan a exactement la taille d'un écran, celui du
poste ou un vidéoprojecteur. Le nom de l'application n'est jamais envoyé.

**Pourquoi le plein écran.** Un enseignant qui diffuse une vidéo ou un diaporama
ne touche ni clavier ni souris : sans cette information, son poste passerait « en
veille » au bout de 10 minutes alors qu'il sert. Le collecteur compte donc le poste
comme actif tant qu'il est en plein écran, déverrouillé, **pendant 3 heures au plus**
à partir du moment où l'inactivité dépasse 10 minutes. Toute action au clavier ou à
la souris, un verrouillage ou la fin du plein écran remet ce délai à zéro. Un plein
écran oublié ne compte donc pas indéfiniment.

Ne comptent pas : une application en fenêtre, même agrandie, le bureau et l'écran
de veille. Limites connues : tous les pleins écrans se valent (vidéo, diaporama,
jeu, visioconférence), et une vidéo en fenêtre n'est pas détectée.

**Dans le rapport.** La durée écrite est celle de `OCC_VIDEO_MAX`. Le collecteur
retient le premier jour où un plein écran a compté : un rapport qui couvre ce jour
le dit, car ses chiffres mélangent alors les deux règles. Un rapport qui s'arrête
avant ce jour ne parle pas du plein écran.

**Pour l'essayer sur un poste**, sans rien envoyer : `outils/sonde-plein-ecran.ps1`
affiche toutes les 3 secondes ce que le poste enverrait.

### 1.3 Le schéma d'ensemble

```
   POSTES DES SALLES                    SERVEUR "CHRONOS" (Linux)
   ------------------                   --------------------------
   GPO "chronos"                        collecteur (service systemd, port 8080)
     -> tâche planifiée                   |  etat temps reel en memoire
        (contexte utilisateur)            |  journal SQLite : 5 min par creneau actif
     -> lanceur.vbs                       |
     -> heartbeat.ps1  --- HTTP POST -->  +-- /occupation   <- battements des postes
        toutes les 5 min                  +-- /mapping      <- liste poste -> salle
                                          +-- /sante        -> etat du service
   CONTROLEUR DE DOMAINE                  |
   ---------------------                  |  rapport.py -> HTML + PDF + CSV
   tâche "Occupation - export AD"         |    (1er du mois : courriel + depot
     23h30 chaque nuit                    |     sur un partage du DC)
     export-salles.ps1 --- HTTP POST -->  |
       (OU du poste = salle)              |  veille-collecteur.sh (toutes les heures)
                                          |
   HYPERVISEUR                            |
   -----------                            |
   veille-chronos.sh ---- surveille ----> +  (VM arretee ? service tombe ?)
     toutes les heures
```

### 1.4 Les composants

| Composant | Où il tourne | Rôle |
|---|---|---|
| `heartbeat.ps1` | chaque poste, dans la session de l'utilisateur | envoie le battement toutes les 5 minutes |
| `lanceur.vbs` | chaque poste | lance `heartbeat.ps1` sans fenêtre visible |
| GPO `chronos` | Active Directory | crée la tâche planifiée qui lance `lanceur.vbs` |
| `export-salles.ps1` | contrôleur de domaine, chaque nuit | envoie au collecteur la liste « poste → salle » |
| `collecteur.py` | serveur Linux, en service | reçoit tout, tient l'état, écrit le journal |
| `rapport.py` + `rapport-pdf.sh` | serveur Linux | produit le rapport HTML, PDF et CSV |
| `envoyer-rapport.sh` | serveur Linux, le 1er du mois | envoie le rapport par courriel, le dépose sur un partage |
| `veille-collecteur.sh` | serveur Linux, toutes les heures | alerte si la collecte décroche |
| `veille-chronos.sh` | hyperviseur, toutes les heures | alerte si le serveur lui-même est tombé |
| `rapport.ps1` + `.bat` | poste d'administration | rapport à la demande, déposé sur le Bureau |

### 1.5 D'où vient la salle d'un poste ?

**De son unité d'organisation (OU) dans Active Directory.** Un poste rangé dans
`OU=S304` appartient à la salle `S304`. Chronos ne demande rien d'autre : ni
inventaire, ni plan des salles. C'est pourquoi l'annuaire doit être organisé en
OU par salle (chapitre 2.3).

---

## 2. Les prérequis, et les vérifications à faire avant tout

### 2.1 Un serveur Linux

| | Recommandé | Remarque |
|---|---|---|
| Système | **Debian 13** (trixie) | C'est la version testée. Ubuntu 24.04 doit convenir. |
| Processeur | 2 vCPU | Le collecteur en consomme très peu. |
| Mémoire | 4 Go | Le collecteur est plafonné à 128 Mo ; la marge sert aux rapports. |
| Disque | 32 Go | La base grossit d'environ **10 Mo par année scolaire** pour 300 postes. |
| Accès Internet | oui, pour l'installation | paquets, calendrier officiel, envoi de courriel |

Une VM suffit largement. Elle doit rester allumée en permanence.

### 2.2 Le réseau — le point le plus important

**Les postes des salles doivent pouvoir joindre le serveur en TCP sur le port 8080.**
C'est la condition la plus souvent non remplie, et la plus trompeuse.

> ⚠️ **Un ping qui répond ne prouve rien.** Un pare-feu entre le réseau des
> serveurs et celui des postes peut laisser passer le ping et bloquer le TCP : le
> collecteur est alors injoignable pour les postes, sans aucun message d'erreur.

**Le test à faire**, depuis un poste d'une salle, une fois le serveur installé :

```powershell
Test-NetConnection <adresse du serveur> -Port 8080
```

`TcpTestSucceeded : True` est la seule réponse qui compte.

**La solution recommandée** : donner au serveur une **seconde carte réseau
directement sur le VLAN des postes** (chapitre 5). Les postes le joignent alors
sur leur propre réseau, sans traverser le moindre pare-feu, et il n'y a aucune
règle à faire ouvrir.

*Exemple :*

| Réseau | Plage | Rôle |
|---|---|---|
| VLAN des serveurs | `10.20.0.0/24`, passerelle `.254` | administration, SSH, Zabbix |
| VLAN des postes | `10.10.0.0/24` | postes des salles et contrôleur de domaine |

### 2.3 Active Directory

- **Les postes rangés en OU par salle.** Vérification au chapitre 8.1, avec un
  script qui ne modifie rien.
- Les postes situés hors de toute OU (conteneur `CN=Computers`) sont ignorés.
- Un **compte administrateur du domaine** pour l'installation : création de la GPO,
  du partage, de la tâche planifiée.
- Sur la machine d'où vous administrez le domaine (le plus simple : le contrôleur
  de domaine), les modules PowerShell **ActiveDirectory**, **GroupPolicy** et
  **DnsServer**. Ils sont présents d'office sur un contrôleur de domaine.

### 2.4 Les postes

- Windows 10 ou 11, membres du domaine. PowerShell 5.1 est présent d'office.
- Les utilisateurs ouvrent une **session interactive** (élèves, professeurs).

### 2.5 Le courriel

Deux vérifications, détaillées au chapitre 12 :

- le serveur peut-il joindre Internet sur le **port 25** ? Si oui, pas
  besoin de relais authentifié ;
- quel **domaine d'expéditeur** utiliser ? Il doit exister dans le DNS public.

### 2.6 Durée et compétences

Comptez **une journée**, dont une bonne part à attendre et à vérifier. Il faut
être à l'aise avec Active Directory et les GPO, et savoir se connecter en SSH à un
serveur Linux pour y taper des commandes.

---

# Partie 2 — Installer

> **L'ordre compte.** Le collecteur d'abord, parce qu'il doit écouter avant que
> quiconque lui parle. Puis l'annuaire, pour qu'il connaisse les postes. Les postes
> en dernier. Chaque étape se termine par un **contrôle** : ne passez pas à la
> suivante tant qu'il n'est pas bon.

## 3. Préparer le dossier du projet pour votre site

Le dossier du projet contient les scripts avec les adresses, le domaine et le
courriel du lycée fictif MonLycee. Plutôt que de les modifier à la main
dans une dizaine de fichiers, un script le fait pour vous, dans une **copie**.

### 3.1 La fiche de site

Sur un poste Windows, dans le dossier du projet :

```powershell
Copy-Item site.exemple.psd1 site.psd1
notepad site.psd1
```

Git exclut cette fiche, les journaux locaux de l'assistant et de la console,
les clés privées usuelles et les fichiers d'identifiants. Les modèles publics
restent suivis. Ces règles ne retirent pas un fichier déjà suivi : vérifier
chaque diff et lancer le contrôle des secrets avant tout envoi.
Une erreur Git bloque le contrôle. Pour vérifier aussi les clés créées après
installation, voir `-Reglages` dans [la maintenance](docs/maintenance.md#vérifier).

Remplissez chaque valeur :

| Paramètre | Ce que c'est | Où le trouver | Exemple |
|---|---|---|---|
| `NomSite` | nom affiché dans les rapports et les courriels | — | `MonLycee` |
| `DomaineFqdn` | nom DNS du domaine | `(Get-ADDomain).DNSRoot` | `monlycee.lan` |
| `DomaineDn` | le même nom en notation LDAP | `(Get-ADDomain).DistinguishedName` | `DC=monlycee,DC=lan` |
| `IpDc` | adresse du contrôleur de domaine | `nslookup <domaine>` | `10.10.0.5` |
| `IpCollecteurPostes` | adresse **que les postes utiliseront** | vous la choisissez (chap. 5) | `10.10.0.20` |
| `IpCollecteurAdmin` | adresse de la seconde carte, pour joindre la machine : réseau des serveurs (SSH) sous Linux, réseau d'administration sous Windows | vous la choisissez (chap. 4) | `10.20.0.40` |
| `CompteSshAdmin` | compte SSH sur le serveur | vous le choisissez (chap. 4) | `technicien` |
| `CleSsh` | nom du fichier de clé SSH privée | vous le choisissez (chap. 15) | `cle-chronos` |
| `Jeton` | chaîne partagée par tous les composants | à générer, voir ci-dessous | *(non publié)* |
| `MailDestinataire` | qui reçoit rapports et alertes | — | un courriel professionnel |
| `DomaineExpediteur` | domaine de l'expéditeur des courriels | chapitre 12.2 | `services.exemple.fr` |

Les trois adresses IPv4 doivent avoir quatre octets décimaux de 0 à 255, sans
zéro initial. La fiche et la personnalisation les vérifient avant écriture ;
ce contrôle de format ne prouve pas que la machine est joignable.

<div style="break-before: page"></div>

Pour générer le jeton, dans PowerShell (32 caractères hexadécimaux tirés par le
générateur cryptographique de Windows, l'équivalent de `openssl rand -hex 16`) :

```powershell
$o = New-Object byte[] 16; ([Security.Cryptography.RandomNumberGenerator]::Create()).GetBytes($o); -join ($o | ForEach-Object { $_.ToString('x2') })
```

> ⚠️ Une commande qui circule, `(48..57)+(97..102) | Get-Random -Count 32`, est
> **fausse** : `Get-Random -Count` tire sans remise dans un vivier de 16
> caractères, et ne rend qu'une permutation de `0123456789abcdef`, 16 caractères
> au lieu de 32.

> Le jeton **n'est pas un secret** : il est distribué aux postes par SYSVOL, donc
> lisible par tout utilisateur du domaine. Il sert seulement à écarter les requêtes
> parasites. La vraie protection, c'est le réseau (chapitre 24).

Si vous ne connaissez pas encore les adresses, choisissez-les maintenant en
lisant les chapitres 4 et 5 : elles figurent dans les scripts des postes.

### 3.2 Produire la copie adaptée

La copie utilise les fichiers suivis du dépôt (Git requis), ou l'inventaire du
setup/ZIP livré (sans Git sur la VM). Les fichiers locaux ajoutés sont ignorés.
Sans inventaire reconnu, l'ancienne copie n'est pas remplacée : utilisez le dépôt
ou le paquet complet, sans inventaire fabriqué à la main.

```powershell
.\personnaliser.ps1 -Config .\site.psd1 -Sortie ..\chronos-monsite
```

Le script copie le projet dans `..\chronos-monsite`, remplace toutes les valeurs
d'exemple par les vôtres, puis vérifie qu'il n'en reste aucune :

Les valeurs de la fiche restent telles que saisies : une adresse ou un courriel
produit n'est pas altéré par le remplacement d'une autre valeur. Le bilan compte
les correspondances dans les fichiers d'origine, sans recompter les valeurs
produites. La documentation reste celle du site fictif.

```
  Valeur d'exemple                             remplacee par              occurrences
  DC=monlycee,DC=lan                           DC=lycee,DC=lan            6
  monlycee.lan                                 lycee.lan                  5
  10.10.0.20                                   192.0.2.20                 6
  ...
  Aucune valeur d'exemple ne subsiste dans le code.
```

Le dossier d'origine n'est jamais modifié. **Travaillez désormais dans la copie**
`chronos-monsite` : c'est elle que ce guide appelle « le dossier du projet ».

Pour régénérer, repartez du dépôt ou du paquet d'origine avec `-Ecraser` :
la copie personnalisée n'est pas une nouvelle source. Cette option efface la copie
précédente : n'y conservez ni ajouts manuels, ni fiche, ni sauvegarde. La fiche
passée à `-Config` doit rester hors du dossier remplacé.

Le script refuse la racine d'un disque, le dépôt lui-même, ses parents et ses
sous-dossiers. Un dossier non vide ne peut être remplacé que si son fichier
`.chronos-copie.json` le reconnaît comme une copie produite par ce même dépôt,
au même emplacement. Ce marqueur est créé à la fin de la génération ; ne le
modifiez pas et ne le copiez pas pour autoriser l'effacement d'un autre dossier.
Les liens symboliques et jonctions sont refusés dans le chemin de sortie et
dans une copie à remplacer. Utilisez les chemins longs, sans noms courts Windows.

**Ancienne copie manuelle sans marqueur, copie déplacée ou dépôt déplacé** : choisissez
un nouveau dossier de sortie vide ou inexistant. Après avoir vérifié la nouvelle
copie et récupéré vos éventuels fichiers utiles, vous pourrez supprimer
l'ancienne vous-même. Le script ne l'adopte jamais automatiquement.

Le lanceur de l'étape 3 accepte une autre destination :
`outils\produire-copie.ps1 -Config <fiche> -Sortie <nouveau-dossier>`.
En cas de refus, il rappelle cette possibilité et celle de supprimer vous-même
l'ancienne copie après récupération des fichiers utiles.

> **L'assistant gère sa copie interne réservée** : il recrée lui-même
> `C:\Chronos\site`, après contrôle des processus et protection du dossier du code,
> puis lance la personnalisation dans ce dossier désormais absent. Une copie
> installée sans marqueur et une nouvelle extraction du setup restent donc prises
> en charge. Cette exception ne permet pas à l'assistant d'effacer une autre
> destination et ne change pas les protections de l'usage manuel. Lancez le setup
> depuis son paquet, en dehors de sa copie interne.

Deux réglages restent à faire à la main, parce qu'ils dépendent de choix et pas
seulement de valeurs : le calendrier de votre académie (chapitre 7) et le filtre
des OU (chapitre 8).

---

## 3 bis. Installer sous Windows : le parcours manuel de compatibilité

**Pour une nouvelle installation, préférez l'assistant décrit dans
`GUIDE-SETUP.pdf`.** Ce chapitre garde les cinq étapes pour la maintenance. Dans
les sources, elles sont à la racine du projet ; dans le paquet de l'assistant,
elles sont dans `programme/`. Si vous choisissez ce parcours manuel, travaillez
depuis ce dossier technique, dont les chemins internes n'ont pas changé.

Le collecteur tourne aussi sur une **machine Windows 11 jointe au domaine**, sans
licence serveur. L'installation se fait alors **au double-clic**, par cinq lanceurs
numérotés, sans ouvrir PowerShell. Ce chapitre remplace les chapitres 4 à 6, 11
à 14 et 15 pour une telle installation ; les chapitres 7 (calendrier), 8
(annuaire), 10 (postes) et 19 à 23 restent valables.

### Ce qu'il faut avant de commencer

| Élément | Pourquoi |
|---|---|
| Une VM **Windows 11**, **jointe au domaine**, jamais mise en veille | c'est le compte de la machine qui lit l'annuaire et dépose les rapports sur le partage ; hors domaine, il n'a aucune identité |
| **Deux cartes réseau** : une sur le réseau des salles, une sur le réseau d'administration | les postes envoient leurs battements côté salles ; la machine sort, et vous l'administrez, côté administration |
| Une adresse **fixe ou réservée** côté salles | les postes la reçoivent une fois pour toutes, par la GPO |
| Un compte **administrateur du domaine** | pour l'installation et le dépôt dans NETLOGON |
| Un accès à Internet, ou l'archive de Python | l'installeur télécharge Python portable depuis python.org ; sans Internet, déposez l'archive `python-…-embed-amd64.zip` à côté de la copie du site |
| Le **nom inverse de l'adresse IP publique** du lycée | c'est le domaine d'expéditeur des courriels (12.2) ; la fiche le cherche elle-même |

Rangez la machine de collecte dans une unité **exclue** de la mesure (par exemple
`Serveurs`) : sinon elle se compterait comme une salle.

### Les cinq lanceurs

Décompressez ou clonez le projet dans un dossier, puis, **dans l'ordre** :

1. **`1 - Verifier les prerequis.bat`** (dans le projet), en lecture seule. Lisez le
   verdict, et surtout la ligne **« OÙ LIER LA GPO »** : sur un domaine en
   bouclage « Remplacer », la GPO se lie aux **ordinateurs** des salles, jamais aux
   utilisateurs. Le compte rendu est écrit dans vos Documents.
2. **`2 - Creer la fiche du site.bat`** (dans le projet). Entrée accepte la valeur
   proposée ; les deux cartes réseau se **choisissent par leur numéro**, sans valeur
   préremplie. Plusieurs destinataires se séparent par des virgules ; le
   destinataire hiérarchique est facultatif. Pour l'expéditeur, la fiche propose le
   nom inverse de l'adresse publique et **vous prévient** si le domaine saisi fera
   rejeter les courriels (DMARC, SPF). Le jeton est tiré au hasard, jamais affiché.
3. **`3 - Produire la copie du site.bat`** (dans le projet). La copie, à côté du
   projet, porte les **vraies valeurs, jeton compris** : ne la publiez jamais, n'y
   modifiez rien, et **refaites-la** après toute modification de la fiche.
4. **`4 - Installer le collecteur.bat`**, **depuis la copie**. Windows demande
   l'autorisation d'administrateur. L'installeur installe Python portable (signature
   vérifiée), le code, la configuration, un compte local `chronos-rapport` pour le
   PDF (voir plus bas), six tâches planifiées et la règle de pare-feu, puis
   démarre le collecteur. Avant d'écrire quoi que ce soit dans `C:\Chronos`, il le
   verrouille : propriété aux administrateurs, lecture seule pour les utilisateurs.
   Les deux parcours d'installation reconstruisent la liste des droits du dossier
   du code : contrôle total pour SYSTEM et Administrateurs, lecture/exécution pour
   Utilisateurs. Les droits explicites d'autres comptes sont retirés, y compris
   si le dossier avait été créé à l'avance ; les descendants sont remis à l'héritage.
   Le code y tourne sous le compte système. Un `C:\Chronos` préparé d'avance par un
   autre compte est repris ; s'il contient un lien (jonction), l'installation
   s'arrête sans suivre ce lien. **Lisez l'encadré jaune « À DÉCIDER » de la fin** :
   destinataires, destinataire hiérarchique, seuil du classement (1 pour voir aussi
   les salles d'un seul poste), partage, académie.

   Ce verrouillage est appliqué par l'installeur et l'assistant lorsqu'ils
   préparent le dossier du code. Copier seulement le script corrigé sur une
   installation existante ne remet pas automatiquement ses droits en état :
   cette opération doit faire partie de sa mise à jour contrôlée.

   Les deux parcours exigent le Python portable amd64 de la référence livrée
   (`outils/python-reference.json`, 3.13.15), hors ligne aussi. L’archive et tous
   les fichiers sont vérifiés. Un dossier existant différent bloque la reprise
   sans être supprimé : préparer la migration sur VM, avec sauvegarde
   (voir [la maintenance](docs/maintenance.md#référence-du-python-portable)).

   **L'académie** (`OCC_ACADEMIE`, 7.2) se règle après l'installation, dans
   `chronos.env`. Or l'installeur lance la tâche « Chronos - calendrier » une
   première fois avant : elle note « académie non réglée » dans `calendrier.log`.
   Une fois l'académie écrite, **relancez cette tâche** (Planificateur de tâches,
   clic droit, Exécuter), puis vérifiez que `calendrier.log` annonce les deux années
   récupérées. Sinon, elle ne le fera que le lundi suivant.

5. **`5 - Deployer sur les postes.bat`**, **depuis la copie**, sans élévation. Il
   dépose le battement dans NETLOGON et crée la GPO `chronos`, **sans la lier**.
   `-Essai` montre ce qu'il ferait sans rien écrire.

Lancé depuis le projet au lieu de la copie, les lanceurs 4 et 5 refusent : les
valeurs du projet sont fictives.

### Ensuite, à la main

1. **L'export de l'annuaire** : la tâche nocturne du chapitre 8.4, sur le
   contrôleur de domaine, avec l'adresse côté salles de la VM. Sans export
   quotidien, un poste ajouté, déplacé ou renommé disparaît des mesures sans un
   mot.
2. **Le lien de la GPO**, sur l'unité des **ordinateurs d'une seule salle** d'abord.
3. **Le test depuis un poste de cette salle** (10.5), puis
   `Test-NetConnection <adresse côté salles> -Port 8080` depuis une salle
   **éloignée** dans le plan d'adressage : un poste voisin qui passe ne prouve rien
   pour les autres.
4. **Élargir** le lien aux autres salles.

<div style="break-before: page"></div>

### Ce qui tourne ensuite

| Tâche | Compte | Quand |
|---|---|---|
| Chronos - collecteur | système | au démarrage, sans session ; relance toutes les 5 minutes s'il s'arrête |
| Chronos - rapport mensuel | `chronos-rapport` | chaque matin à 6 h 05, réessaie jusqu'à l'envoi complet du mois précédent |
| Chronos - depot des rapports | système | chaque matin à 6 h 35, si un partage est configuré |
| Chronos - veille | système | toutes les heures, alerte si la collecte décroche |
| Chronos - calendrier | système | chaque lundi à 5 h 50, récupère le calendrier scolaire de l'année en cours et de la suivante (7.2) |
| Chronos - sauvegarde | système | chaque nuit à 2 h 30, copie de la base sur la machine et sur le partage (21.5) |

Dans le Planificateur de tâches, « Chronos - collecteur » affiche souvent le
**dernier résultat 0x800710E0** (2147946720) : **ce n'est pas une panne.** Le
filet de sécurité redemande un lancement toutes les 5 minutes, et Windows le refuse
parce que le collecteur tourne déjà. L'état de la tâche est « En cours d'exécution »,
et c'est ce qui compte.

**Pourquoi un compte `chronos-rapport`** : Edge, qui imprime le PDF, refuse de
démarrer sous le compte système, sans un message. Ce compte local, sans droits
d'administration, avec un mot de passe aléatoire que personne ne connaît et qui
n'expire pas, ne sert qu'à cela ; il ne peut pas ouvrir de session. Il n'a aucune
identité sur le réseau : le dépôt sur le partage se fait donc à part, sous le
compte système.

Journaux : `%ProgramData%\Chronos\collecteur.log` et
`%ProgramData%\Chronos\rapports\rapport.log`. Réglages :
`%ProgramData%\Chronos\chronos.env`, modifiable en administrateur ; réinstaller ne
le change pas (21.9).

### Au premier courriel

- **Regardez aussi les indésirables** : le domaine d'expéditeur peut hériter d'une
  politique DMARC qui y classe les messages.
- Microsoft 365 affiche un bandeau « **expéditeur externe** » : normal, le message
  ne vient pas du domaine du destinataire. Pour l'éviter, demandez au service de
  messagerie de déclarer l'expéditeur.
- Un **mois sans données** (août, hors calendrier) n'envoie rien : le premier
  rapport de l'année part début octobre.

### Pièges connus

- **Ne lancez pas le rapport « pour voir » depuis une console d'administrateur** :
  Edge peut n'y produire aucun PDF. Passez par la tâche.
- **Remplacer la base de mesures** (migration, restauration) : collecteur arrêté,
  supprimez `occupation.sqlite`, `occupation.sqlite-wal` et `occupation.sqlite-shm`
  **ensemble**, puis **copiez** (ne déplacez pas) la nouvelle base. Un `-wal`
  ancien resté en place la vide en silence ; un fichier déplacé garde des droits
  qui la rendent illisible au compte du rapport.

---

<div style="break-before: page"></div>

## 4. Créer le serveur

### 4.1 Sur Proxmox, par image cloud

Une image cloud Debian se configure au premier démarrage par cloud-init : pas
d'installateur à dérouler, la VM est prête en quelques secondes. Sur l'hyperviseur,
en root :

**Télécharger et vérifier l'image.**

```bash
cd /var/lib/vz/template/iso
BASE=https://cdimage.debian.org/images/cloud/trixie/latest
IMG=debian-13-genericcloud-amd64.qcow2
curl -fsSL -o SHA512SUMS.cloud "$BASE/SHA512SUMS"
curl -fsSL -o "$IMG" "$BASE/$IMG"
grep " $IMG\$" SHA512SUMS.cloud | sha512sum -c -
```

> ⚠️ **Erreur de certificat au téléchargement ?** `cdimage.debian.org` redirige
> vers un miroir, dont le certificat peut être expiré.
> Ne désactivez jamais la vérification (`-k`) : récupérez `SHA512SUMS` sur
> `cdimage.debian.org` (certificat valide), l'image sur un autre miroir
> officiel de Debian,
> puis vérifiez l'empreinte. C'est elle qui garantit l'intégrité, pas le transport.

**Créer la VM.** Adaptez le numéro (`100`), les adresses et le stockage :

```bash
VMID=100
qm create $VMID --name Chronos --memory 4096 --cores 2 --sockets 1 --cpu host \
  --net0 virtio,bridge=vmbr0 --scsihw virtio-scsi-single --ostype l26 \
  --agent enabled=1 --onboot 1
qm importdisk $VMID /var/lib/vz/template/iso/$IMG local-lvm
qm set $VMID --scsi0 local-lvm:vm-$VMID-disk-0,discard=on,ssd=1
qm set $VMID --ide2 local-lvm:cloudinit
qm set $VMID --boot order=scsi0
qm set $VMID --serial0 socket --vga serial0
```

**Le compte d'administration et sa clé SSH.** Déposez votre clé publique dans un
fichier (voir chapitre 15.1 pour la créer), puis :

```bash
qm set $VMID --ciuser <compte> --sshkeys /root/cle-admin.pub
```

**L'adresse d'administration**, sur le réseau des serveurs :

```bash
qm set $VMID --ipconfig0 ip=10.20.0.40/24,gw=10.20.0.254
qm set $VMID --nameserver 8.8.8.8 --searchdomain <votre domaine de recherche>
qm disk resize $VMID scsi0 32G
qm start $VMID
```

Dix secondes plus tard, la VM répond en SSH :

```bash
ssh -i <cle privee> <compte>@10.20.0.40
```

Le compte créé par cloud-init peut utiliser `sudo` **sans mot de passe** : c'est
nécessaire pour le raccourci du chapitre 15.

**L'agent QEMU**, dans la VM (arrêts propres, adresse visible dans Proxmox) :

```bash
sudo apt update && sudo apt install -y qemu-guest-agent
sudo systemctl enable --now qemu-guest-agent
```

Puis, sur l'hyperviseur : `qm agent 100 ping` ne doit rien afficher (succès).

### 4.2 Sur un autre hyperviseur, ou un serveur existant

Installez une Debian 13 minimale avec un serveur SSH, créez un compte
d'administration autorisé à utiliser `sudo`. Pour le raccourci du chapitre 15, ce
compte doit pouvoir le faire sans mot de passe :

```bash
echo "<compte> ALL=(ALL) NOPASSWD: ALL" | sudo tee /etc/sudoers.d/<compte>
sudo chmod 440 /etc/sudoers.d/<compte>
```

### Contrôle

```bash
hostname; . /etc/os-release; echo $PRETTY_NAME; ip -br addr
```

Le nom, la version Debian et l'adresse d'administration doivent être les bons.

---

## 5. Donner au serveur une adresse sur le réseau des postes

Si les postes joignent déjà le serveur en TCP 8080 depuis leur réseau (testez-le,
chapitre 2.2), passez au chapitre 6. Sinon, ajoutez-lui une seconde carte sur le
VLAN des postes.

### 5.1 Ajouter la carte

Sur Proxmox, repérez le pont qui porte le VLAN des postes (exemple : `vmbr1`, qui
porte déjà le contrôleur de domaine) :

```bash
grep -E "^(auto|iface)|bridge-ports" /etc/network/interfaces
qm set 100 --net1 virtio,bridge=vmbr1
```

La carte apparaît à chaud dans la VM. Relevez son nom et son adresse MAC :

```bash
ip -br link
```

*Exemple : `ens19`, MAC `bc:24:11:00:00:01`.*

### 5.2 Choisir une adresse libre — vraiment libre

> ⚠️ **Le ping ne suffit pas à prouver qu'une adresse est libre** : un poste
> Windows dont le pare-feu bloque le ping ne répond pas, et son
> adresse paraît « libre ». **Testez en ARP**,
> depuis la nouvelle carte, qui est sur le même segment :

```bash
sudo apt install -y iputils-arping
sudo ip link set ens19 up
sudo arping -I ens19 -c 3 -w 4 10.10.0.20
```

**Aucune réponse = adresse libre.** Choisissez-la hors de la plage distribuée par
le DHCP, et **réservez-la quand même** dans le DHCP (exemple : plage dynamique
commençant à `.100`) : le serveur DHCP ne la distribuera jamais à un autre.

### 5.3 Configurer la carte — sans passerelle

Créez `/etc/netplan/60-vlan-postes.yaml` (remplacez MAC, nom et adresse) :

```yaml
# Carte sur le VLAN des postes. PAS de passerelle ni de DNS ici :
# la route par defaut doit rester sur la carte du reseau des serveurs.
network:
  version: 2
  ethernets:
    ens19:
      match:
        macaddress: "bc:24:11:00:00:01"
      dhcp4: false
      addresses:
        - 10.10.0.20/24
```

```bash
sudo chmod 600 /etc/netplan/60-vlan-postes.yaml
sudo netplan apply
```

> ⚠️ **Ne mettez surtout pas de passerelle sur cette carte.** Deux routes par
> défaut casseraient le routage du serveur, et vous perdriez l'accès SSH.

### Contrôle

```bash
ip -br addr                 # les deux adresses
ip route | grep default     # UNE seule route par defaut, sur la carte du reseau des serveurs
sudo reboot                 # puis reconnectez-vous : la configuration doit tenir
```

Et depuis cette carte, le contrôleur de domaine doit répondre en TCP :

```bash
for p in 389 445; do timeout 3 bash -c "echo > /dev/tcp/10.10.0.5/$p" && echo "$p ouvert"; done
```

---

## 6. Installer le collecteur

### 6.1 Transférer les fichiers

Depuis le poste Windows, dans le dossier du projet personnalisé :

```powershell
scp -i $env:USERPROFILE\.ssh\<cle> -r serveur <compte>@<IpCollecteurAdmin>:/tmp/
```

(WinSCP fait aussi l'affaire.)

### 6.2 Installer

Sur le serveur :

```bash
sudo apt update
sudo apt install -y python3 sqlite3 curl cron
systemctl is-active cron          # doit répondre : active

sudo mkdir -p /opt/occupation
cd /tmp/serveur
sudo cp collecteur.py api_admin.py protocole_rapport.py configuration.py \
        journal.py schema_base.py calendrier.py maj-calendrier.py \
        regles_calendrier.py regles_comptage.py resume_rapport.py \
        rapport.py postes.py rapport-pdf.sh envoyer-rapport.sh veille-collecteur.sh \
        calendrier-*.json /opt/occupation/
sudo chmod 755 /opt/occupation/*.py /opt/occupation/*.sh
sudo chown -R root:root /opt/occupation
```

> **`cron` manque sur les images Debian minimales** (images « cloud », modèles de VM
> allégés). Sans lui, les fichiers posés dans `/etc/cron.d` aux chapitres 7, 13, 14 et
> 21 ne sont **jamais lus**, et rien ne le signale : ni rapport mensuel, ni veille,
> alors que les contrôles lancés à la main réussissent. D'où son installation ici, et le contrôle
> ci-dessus.

Deux fichiers du dossier `serveur` ne vont **pas** dans `/opt/occupation` :
`veille-chronos.sh` tourne sur l'hyperviseur (chapitre 14.2), et
`occupation-collecteur.service` va dans systemd (ci-dessous).

### 6.3 La configuration

```bash
sudo cp occupation.env.exemple /etc/occupation.env
sudo chmod 600 /etc/occupation.env
sudo nano /etc/occupation.env
```

À régler (le script de personnalisation a déjà rempli le courriel) :

- `OCC_TOKEN` : **votre jeton** (le même que dans `site.psd1`) ;
- `OCC_MAIL_RAPPORT` et `OCC_MAIL_EXPEDITEUR` : vérifiez-les.

Laissez `OCC_LDAP_URL` vide : l'annuaire est poussé par le contrôleur de domaine
(chapitre 8). L'annexe E détaille chaque paramètre.

### 6.4 Le service

```bash
sudo cp occupation-collecteur.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now occupation-collecteur
```

Le service tourne sous un utilisateur éphémère sans privilège, avec un système de
fichiers en lecture seule hormis `/var/lib/occupation`, et 128 Mo de mémoire au
maximum.

### Contrôle

```bash
systemctl is-active occupation-collecteur           # active
sudo ss -tlnp | grep 8080                           # 0.0.0.0:8080
curl -s http://127.0.0.1:8080/sante
```

Réponse attendue :

```json
{"statut": "ok", "postes_mappes": 0, "battements": 0}
```

**Depuis un poste d'une salle**, c'est le test décisif du chapitre 2.2 :

```powershell
Test-NetConnection <IpCollecteurPostes> -Port 8080
```

### 6.5 Tester la chaîne complète, puis tout effacer

Les deux jetons doivent être ceux de `/etc/occupation.env` : `OCC_TOKEN` pour les
postes, `OCC_TOKEN_MAPPING` pour l’export (clé privée distincte, à créer sous Linux).

```bash
J=<votre jeton des postes>
M=<votre clé privée d’export>
U=http://127.0.0.1:8080
curl -s -X POST -H "X-Token: $M" -H "Content-Type: application/json" \
     -d '{"PC-TEST-01":"S1","PC-TEST-02":"S1"}' $U/mapping
curl -s -X POST -H "X-Token: $J" -H "Content-Type: application/json" \
     -d '{"poste":"PC-TEST-01","idle":10,"locked":false}' $U/occupation
curl -s -X POST -H "X-Token: $J" -H "Content-Type: application/json" \
     -d '{"poste":"PC-TEST-02","idle":5,"locked":true}' $U/occupation
curl -s $U/occupation
curl -s -o /dev/null -w "%{http_code}\n" -X POST -H "X-Token: faux" -d '{}' $U/occupation
```

Attendu : la salle `S1` avec 2 postes, 1 actif, 1 en veille, taux 50 % ; et `403`
pour le jeton faux.

> ⚠️ **Effacez ensuite ces données de test — c'est impératif.** Le jour du premier
> envoi de liste de postes devient la **date de début de la collecte**. Si vous
> laissez ce test en base, tous vos taux seront calculés à partir d'aujourd'hui,
> y compris les jours où rien n'était encore déployé.

```bash
sudo systemctl stop occupation-collecteur
sudo rm -f /var/lib/occupation/occupation.sqlite /var/lib/occupation/mapping.json
sudo systemctl start occupation-collecteur
curl -s http://127.0.0.1:8080/sante      # de nouveau a zero
```

---

## 7. Le calendrier scolaire

Le rapport ne compte que les **jours de classe**. Il lui faut donc les vacances de
votre académie et la date de rentrée.

### 7.1 Générer le fichier depuis la source officielle

`maj-calendrier.py` interroge data.education.gouv.fr (jeu de données
`fr-en-calendrier-scolaire`). Remplacez l'académie et la zone de cet exemple par
**celles de votre établissement** :

```bash
cd /opt/occupation
sudo python3 maj-calendrier.py --annee 2026-2027 --academie Dijon \
     --zone "Zone A" --rentree 2026-09-01
```

- `--academie` : le nom tel qu'il figure dans le jeu de données (`Dijon`,
  `Lille`, `Rennes`...). Le filtre porte sur l'académie, pas sur la zone : le
  jeu publie plusieurs lignes par zone, l'académie lève l'ambiguïté.
- `--rentree` : **obligatoire**, elle n'est pas publiée dans le jeu de données.
- `--fin` : à ajouter seulement si le script signale qu'il ne trouve pas la fin
  d'année.
- `--proxy http://proxy:3128` si le serveur sort par un proxy.

Le fichier `calendrier-zone-a-2026-2027.json` est écrit dans le dossier courant.
Sans accès à Internet, lancez le script sur un poste qui en a, puis copiez le
fichier dans `/opt/occupation`. Il peut aussi s'écrire à la main :

```json
{
  "zone": "Zone A",
  "annee_scolaire": "2026-2027",
  "rentree": "2026-09-01",
  "fin_annee": "2027-07-02",
  "vacances": [
    { "nom": "Toussaint", "debut": "2026-10-17", "fin": "2026-11-01" },
    { "nom": "Noel",      "debut": "2026-12-19", "fin": "2027-01-03" }
  ]
}
```

Les bornes des vacances sont **incluses** : `fin` est le dernier jour de vacances.
Les jours fériés sont calculés par le programme, y compris le lundi de Pâques,
l'Ascension et le lundi de Pentecôte.
Les grandes vacances n'ont pas besoin de figurer dans la liste : tout ce qui sort
de l'intervalle rentrée → fin d'année est exclu. Ces deux bornes sont incluses,
si elles ne sont ni un week-end, ni un jour férié, ni un jour de vacances.

Pour un rapport daté, le calendrier est celui de la période demandée, y compris
si le rapport est édité l'année suivante. Le calendrier du site reste prioritaire
sur celui livré avec le code. Si le calendrier de l'année demandée manque, ou si
un fichier imposé avec `--calendrier` porte une autre année, le rapport est refusé
avec une erreur explicite : il ne calcule pas avec les vacances d'une autre année.

Supprimez de `/opt/occupation` le calendrier fourni s'il ne correspond pas à
votre académie.

### 7.2 L'année suivante, automatiquement

`maj-calendrier.py --auto` récupère lui-même le calendrier de l'année scolaire en
cours et celui de la suivante, pour l'académie réglée dans `OCC_ACADEMIE`.

- **La rentrée se déduit** : c'est la fin des vacances d'été des élèves de l'année
  précédente, publiée avec elle. Plus besoin de `--rentree`.
- Le jeu de données publie une année **plus d'un an à l'avance** : lancé chaque
  semaine, le script a la nouvelle année bien avant la rentrée. Une année pas encore
  publiée n'est pas une erreur, il réessaiera.
- Les calendriers récupérés vont dans le dossier `calendriers` du dossier de
  données : `/var/lib/occupation/calendriers`, ou `%ProgramData%\Chronos\calendriers`
  sous Windows. Une mise à jour du code n'y touche pas.
- Ils **passent avant** ceux de `/opt/occupation`. Sans académie configurée, le
  calendrier générique livré (zone A) reste un dépannage. Avec `OCC_ACADEMIE`, il
  ne masque plus une récupération manquante : un calendrier d'une autre académie
  est exclu, et les rapports refusent de continuer sans calendrier compatible.
- Il ne **remplace jamais** un fichier existant : un calendrier corrigé à la main se
  dépose dans ce même dossier, et y reste.
- Son journal est `calendrier.log`, dans le dossier de données.

**Changement d'académie :** après modification de `OCC_ACADEMIE`, relancez
`maj-calendrier.py --auto`. Les nouveaux JSON indiquent leur académie et portent
son nom dans le fichier. Les anciens fichiers restent conservés ; leur provenance
textuelle est reconnue lorsqu'ils viennent des anciennes versions du script.
Une panne réseau ou une année non publiée ne rend pas l'ancienne académie compatible.

Un calendrier **manuel sans académie identifiable**, placé dans le dossier de
données, reste accepté : il est sous votre responsabilité. Renseignez son
champ `"academie"` si vous voulez que le changement soit détecté. Les corrections
manuelles ne sont jamais écrasées. Une cible existante illisible bloque sa nouvelle
publication : vérifiez-la et déplacez-la hors des fichiers `calendrier*.json` après
sauvegarde. La publication complète sans remplacement exige un disque prenant en
charge les liens physiques (NTFS sous Windows) ; sinon le script signale un échec.

**Sous Windows**, la tâche « Chronos - calendrier » le lance chaque lundi à 5 h 50, et
une fois à l'installation. Réglez l'académie dans `%ProgramData%\Chronos\chronos.env` :
`OCC_ACADEMIE=Lille`. À partir du 15 août, la veille alerte, une fois par jour au
plus, si le calendrier de l'année qui commence manque.

**Sous Linux**, ajoutez la tâche :

```bash
sudo tee /etc/cron.d/occupation-calendrier >/dev/null <<'EOF'
50 5 * * 1 root python3 /opt/occupation/maj-calendrier.py --auto --academie Lille >> /var/log/occupation-calendrier.log 2>&1
EOF
sudo python3 /opt/occupation/maj-calendrier.py --auto --academie Lille
```

La veille Linux (`veille-collecteur.sh`) ne surveille pas encore le calendrier :
vérifiez `/var/lib/occupation/calendriers` avant la rentrée.

### Contrôle

```bash
python3 /opt/occupation/calendrier.py --detail
```

Vérifiez la rentrée, les périodes de vacances et le nombre de jours de classe
(174 en zone A en 2026-2027).

---

## 8. Brancher l'annuaire Active Directory

Chaque nuit, une tâche planifiée du contrôleur de domaine envoie au collecteur la
liste « poste → salle ». Tout ce chapitre se fait **sur le contrôleur de domaine**,
dans un PowerShell administrateur, avec les fichiers du dossier `ad` du projet.

La machine qui fait l'export doit joindre le collecteur en TCP 8080. Si le
contrôleur de domaine est sur le VLAN des postes : il utilise la même adresse
qu'eux.

### 8.1 Relever vos OU — lecture seule

```powershell
.\verifier-ou.ps1
```

Le script ne modifie rien et n'envoie rien. Il liste chaque OU contenant des
postes, le nombre de machines, le nom de salle qui en sortirait, et propose le
`-BaseDN` :

```
Postes actifs analyses : 159
OU contenant des postes : 9

OU                                  postes   nom de salle retenu
Salle 304                               24   304
Labo Info 1                             16   (ignoree)
...
A utiliser pour l'export :
  -BaseDN 'DC=monlycee,DC=lan'
  -SalleRegex '^Salle\s+(.+)$'
```

Par défaut, le script ne retient que les OU nommées « Salle quelque chose ». Les
autres sont marquées « ignorée » : relancez avec
`-SalleRegex '^(.+)$'` pour voir toutes les OU retenues.

### 8.2 Choisir le filtre des OU

Le filtre est une expression régulière. Son premier groupe entre parenthèses donne
le nom de la salle. Trois cas usuels :

**Vos OU s'appellent « Salle B12 »** — la salle retenue est `B12` :

```
^Salle\s+(.+)$
```

**Tout garder, sauf quelques OU** — chaque OU devient une salle, sauf celles
listées entre `(?!` et `)` :

```
^(?!Serveurs$|Domain Controllers$|Test$)(.+)$
```

**Vos OU portent un code suivi d'un suffixe** (`S304-Portables`, `S304-Prof`) —
les deux fusionnent en une seule salle `S304` :

```
^(S\d{2,4})
```

Le filtre livré garde tout tel quel, sauf `Serveurs`, `Domain Controllers` et
`Test`. Conséquence à connaître : `S304` et `S304-Prof` y sont deux salles
distinctes.

> **Ce choix a des conséquences durables** (chapitre 20). Avec « tout garder », une
> OU créée plus tard pour autre chose (`Stock`, `Prêt`...) devient
> automatiquement une salle du rapport, tant qu'elle n'est pas ajoutée aux
> exclusions.

### 8.3 Essai à blanc

```powershell
.\export-salles.ps1 -BaseDN 'DC=monlycee,DC=lan' `
    -SalleRegex '^(?!Serveurs$|Domain Controllers$|Test$)(.+)$' `
    -SortieFichier .\test.json
Get-Content .\test.json
```

Rien n'est envoyé : la liste est écrite dans `test.json`. Vérifiez le nombre de
postes et le libellé des salles.

### 8.4 Installer l'export nocturne

Les scripts et la clé de l'export doivent être réservés à SYSTEM et aux
administrateurs, car la tâche s'exécute sous SYSTEM. La clé n'est plus dans le
script. Sur le collecteur, ouvrez `chronos.env` en
administrateur et relevez seulement la valeur de `OCC_TOKEN_MAPPING`. Sur le
contrôleur, depuis la racine de la copie du site, dans PowerShell administrateur :

```powershell
.\outils\preparer-cle-export.ps1 -InstallerScripts
```

Collez cette valeur dans la saisie masquée. L'outil crée
`%ProgramData%\Chronos-export\cle.txt`, avec son dossier réservés à SYSTEM et aux
administrateurs. Il refuse un dossier préexistant trop ouvert, un fichier portant
un droit étranger ou une jonction ; ne contournez pas ce refus. La valeur ne doit
jamais être mise dans NETLOGON, une issue, un journal ou un argument de tâche.
Le script `occupation-export.ps1` passe seulement le chemin avec `-FichierCle` ;
le jeton des postes ne permet plus cet envoi. Avec `-InstallerScripts`, l'outil
pose aussi les trois scripts personnalisés du paquet dans ce dossier, avec des
droits explicites SYSTEM/Administrateurs. Cette option remplace les scripts :
**reportez ensuite votre filtre** (`SalleRegex`) dans `occupation-export.ps1` ;
`BaseDN` et URL sont déjà personnalisés. Sans cette option, une rotation de clé
conserve les scripts et leur filtre. L'exporteur vérifie aussi leurs droits avant
de lire la clé.

```powershell
$dossierExport = Join-Path $env:ProgramData 'Chronos-export'
notepad (Join-Path $dossierExport 'occupation-export.ps1')
```

Les paramètres sont dans ce fichier plutôt que dans la tâche
planifiée parce qu'une expression régulière contenant des `$` et des espaces ne
survit pas proprement à la ligne de commande d'une tâche.

```powershell
# Tache nocturne d'export
$a = New-ScheduledTaskAction -Execute 'powershell.exe' `
     -Argument ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}"' -f (Join-Path $dossierExport 'occupation-export.ps1'))
$t = New-ScheduledTaskTrigger -Daily -At '23:30'
$s = New-ScheduledTaskSettingsSet -StartWhenAvailable -DontStopOnIdleEnd `
     -ExecutionTimeLimit (New-TimeSpan -Minutes 30)
Register-ScheduledTask -TaskName 'Occupation - export AD' -Action $a -Trigger $t `
     -Settings $s -User 'SYSTEM' -RunLevel Highest `
     -Description "Envoie chaque nuit la liste poste -> salle au collecteur."
```

> ⚠️ **Ne lancez pas encore l'envoi réel.** Le jour du premier envoi devient la date
> de début de la collecte (chapitre 6.5). Lancez-le le jour où vous liez la GPO
> (chapitre 10.4) : les deux doivent coïncider.

### Contrôle (le jour de la mise en service)

```powershell
Start-ScheduledTask 'Occupation - export AD'
Start-Sleep 20
Get-ScheduledTaskInfo 'Occupation - export AD'   # LastTaskResult : 0
Get-Content (Join-Path $env:ProgramData 'Chronos-export\occupation-export.log') -Tail 3
```

Une ligne par nuit : le bilan de l'export, puis ce que le collecteur a enregistré.

```text
[2026-11-03 23:30:02] OK 159 postes retenus, 9 salles, 3 hors perimetre ; collecteur : 159 postes enregistres
```

Un nombre de salles ou de postes hors périmètre qui change sans raison signale
une OU créée ou renommée, que le filtre prend ou écarte à tort (chapitre 20).

Sur le serveur, `curl -s http://127.0.0.1:8080/sante` doit afficher le bon
`postes_mappes`.

---

## 9. Le nom DNS du collecteur (facultatif)

Un enregistrement `chronos.<domaine>` rend l'adresse lisible dans les journaux et
les diagnostics. Sur le contrôleur de domaine :

```powershell
.\dns-chronos.ps1 -Zone monlycee.lan -Ip 10.10.0.20             # montre, n'ecrit rien
.\dns-chronos.ps1 -Zone monlycee.lan -Ip 10.10.0.20 -Appliquer  # applique
```

Le script crée l'enregistrement A et son inverse. Il supprime auparavant un
éventuel enregistrement inverse **orphelin** sur cette adresse (celui d'une machine
retirée, par exemple), mais refuse de toucher un
enregistrement qui désigne une machine encore existante. La zone inverse est
déduite de l'adresse ; précisez `-ZoneInverse` si la vôtre est découpée autrement
(`Get-DnsServerZone` pour la liste).

---

## 10. Déployer sur les postes : SYSVOL et GPO

> **Le plus simple : `5 - Deployer sur les postes.bat`**, lancé depuis la copie du
> site avec un compte administrateur du domaine, sans élévation. Il fait les étapes
> 10.1 à 10.3 : il dépose les deux scripts dans NETLOGON, relus après copie, et
> crée la GPO `chronos` avec les réglages de la tâche décrits en 10.2, par
> la méthode B. Si les scripts ou la GPO existent déjà, il demande avant de les
> remplacer, et sauvegarde l'ancienne version des scripts dans la copie.
> `-Essai` montre ce qu'il ferait sans rien écrire. **Il ne lie la GPO à aucune
> unité** : le lien (10.4) reste une décision humaine, salle par salle.

### 10.1 Déposer les deux scripts dans NETLOGON

Sur le contrôleur de domaine, copiez les deux fichiers du dossier `poste` :

```powershell
$d = "C:\Windows\SYSVOL\sysvol\$((Get-ADDomain).DNSRoot)\scripts\occupation"
New-Item -ItemType Directory $d -Force
Copy-Item .\heartbeat.ps1, .\lanceur.vbs $d
```

Ils sont alors visibles depuis tous les postes à l'adresse
`\\<domaine>\NETLOGON\occupation\`, et répliqués sur tous les contrôleurs.

Contrôlez les deux valeurs qui comptent :

```powershell
Select-String -Path "$d\heartbeat.ps1" -Pattern '^\$Url|^\$Token'
Select-String -Path "$d\lanceur.vbs"  -Pattern 'chemin ='
```

- `heartbeat.ps1` : l'adresse **que les postes utilisent** et le **jeton** ;
- `lanceur.vbs` : un chemin UNC qui commence par **deux** barres obliques inverses,
  `\\monlycee.lan\NETLOGON\...`.

> ⚠️ `lanceur.vbs` doit garder des **fins de ligne Windows** (CRLF). C'est le cas
> dans le projet ; ne l'éditez pas avec un outil qui les convertirait.

### 10.2 Créer la GPO — méthode A, avec la console (recommandée)

Dans la **Gestion des stratégies de groupe** :

1. *Objets de stratégie de groupe* → clic droit → **Nouveau** → nom : `chronos`.
2. Clic droit sur `chronos` → **Modifier**.
3. **Configuration utilisateur** → Préférences → Paramètres du Panneau de
   configuration → **Tâches planifiées**.
4. Clic droit → Nouveau → **Tâche planifiée (au moins Windows 7)**.

Réglez **chaque onglet**, sans en sauter : les valeurs par défaut de la
console ne conviennent pas toutes, et une tâche mal réglée n'affiche aucune
erreur, elle ne tourne simplement jamais. Les libellés sont ceux d'une console
en français ; ils peuvent légèrement varier selon la version de Windows Server.

**Général**

| Réglage | Valeur |
|---|---|
| Action | **Remplacer** |
| Nom | `OccupationHeartbeat` |
| Auteur | `Projet Chronos` |
| Description | `Signale toutes les 5 minutes que la session est active. Ne transmet ni login ni donnee nominative.` : c'est ce que lira, dans le Planificateur du poste, celui qui se demandera ce qu'est cette tâche |
| Compte | `%LogonDomain%\%LogonUser%`, tapé directement |
| Option de sécurité | **N'exécuter que si l'utilisateur est connecté** |
| « Exécuter avec les autorisations maximales » | **décoché** |
| « Masquer » | décoché |
| Configurer pour | la version proposée convient (« Windows Vista ou Windows Server 2008 », par exemple) |

**Déclencheurs : DEUX déclencheurs, tous deux obligatoires**

| Déclencheur | Réglages |
|---|---|
| 1) **À l'ouverture de session** | Tout utilisateur · Reporter la tâche de **1 minute** · « Répéter la tâche » **DÉCOCHÉ** · Activé |
| 2) **À l'heure programmée** | **Tous les jours**, à 07:00:00 · « Répéter la tâche toutes les **5 minutes** pendant **1 jour** » · Expiration décochée · Activé |

> ⚠️ **C'est le déclencheur 2 qui fait partir le battement, pas le 1.** Avec
> l'action « Remplacer », la préférence recrée la tâche à chaque application de
> la stratégie utilisateur, donc *après* l'ouverture de session : le
> déclencheur 1 arrive trop tard et ne part jamais, pas plus qu'une répétition
> posée sur lui. Ne fusionnez donc pas les deux en un seul déclencheur
> d'ouverture de session répété toutes les heures : c'est l'erreur la plus
> naturelle, et elle donne une installation muette :
> tâche présente sur le poste, statut « Prêt », **dernier résultat 267011**,
> dernière exécution au 30/11/1999, aucun battement au collecteur, et **aucune
> erreur nulle part**, ni dans l'application de la stratégie, ni dans le
> journal du Planificateur. Le déclencheur 1 reste utile quand la tâche existe
> déjà ; le déclencheur 2 démarre le battement, le relance s'il a été
> interrompu et rattrape les sessions ouvertes avant le déploiement.
>
> **Pourquoi toutes les 5 minutes, et non toutes les heures.** C'est la
> répétition qui démarre le battement après l'ouverture de session : avec une
> répétition d'une heure, un poste n'était mesuré qu'à partir de l'heure pile
> suivante, soit jusqu'à 59 minutes perdues par ouverture de session. Toutes les 5 minutes, la perte est d'au plus 5 minutes. Les
> déclenchements qui tombent pendant que le battement tourne ne font rien : la
> tâche refuse un second lancement (« Ne pas démarrer une nouvelle instance »)
> et le script a son propre verrou, une instance par session.
> **Une GPO déjà déployée avec « 1 heure » se corrige depuis l'assistant** :
> relancez le nouveau `Chronos-Setup.exe` sur la VM, choisissez « Mettre à jour
> ou réinstaller », et à l'étape « GPO des postes » laissez cochée « Créer ou
> mettre à jour la GPO » **sans cocher la liaison** (les liaisons existantes ne
> sont pas touchées). La préférence est réécrite avec les réglages de la
> version ; les postes la reprennent à leur prochaine application de la
> stratégie, et la tâche est recréée à leur ouverture de session suivante. À la
> main dans GPMC, il suffit de passer « Répéter la tâche toutes les » du
> déclencheur 2 à 5 minutes.

**Actions**

| Réglage | Valeur |
|---|---|
| Action | Démarrer un programme |
| Programme | `wscript.exe` |
| Arguments | `"\\monlycee.lan\NETLOGON\occupation\lanceur.vbs"`, guillemets compris |
| Commencer dans | **vide** |

> ⚠️ **Le NOM DU DOMAINE, jamais celui d'un contrôleur.** En parcourant le
> partage dans l'Explorateur, on obtient `\\nom-du-controleur\NETLOGON\…` : ça
> marche, mais tous les postes dépendent alors de ce seul serveur. Avec
> `\\monlycee.lan\NETLOGON\…`, n'importe quel contrôleur répond.

**Conditions** : **décocher** « Ne démarrer la tâche que si l'ordinateur est
relié au secteur ».

**Paramètres**

| Réglage | Valeur |
|---|---|
| « Autoriser l'exécution de la tâche à la demande » | **COCHÉ** : sans lui, `schtasks /run` est refusé et le test du 10.5 devient impossible |
| « Exécuter la tâche dès que possible si un démarrage planifié est manqué » | **COCHÉ** |
| « Si la tâche échoue, recommencer toutes les » | décoché |
| « Arrêter la tâche si elle s'exécute plus de » | **décoché** |
| « Si la tâche en cours ne se termine pas sur demande, forcer son arrêt » | décoché |
| « Si la tâche n'est pas replanifiée, la supprimer après » | décoché |
| Si la tâche est déjà en cours d'exécution | **Ne pas démarrer une nouvelle instance** |

**Commun** : cocher **seulement** « Supprimer cet élément lorsqu'il n'est plus
appliqué ». Laisser tout le reste décoché, y compris « Exécuter dans le contexte
de sécurité de l'utilisateur connecté ».

> Sans cette case, supprimer ou délier la GPO laisse la tâche sur tous les
> postes, pour toujours, à appeler une adresse qui ne répond plus (chapitre 25).

La méthode B (10.3) produit ces réglages d'elle-même.

**Protection d'un déploiement existant.** L'assistant, le lanceur 5 et le
script de création vérifient la GPO et NETLOGON avant de modifier le domaine.
La GPO doit être dédiée à Chronos (description, préférence unique
OccupationHeartbeat, fichiers SYSVOL et extensions AD attendus ; `GPO.cmt`,
où Windows range le commentaire de la GPO, est normal). Les deux
scripts NETLOGON doivent correspondre à une version reconnue de Chronos,
après neutralisation des valeurs propres au site. Une GPO homonyme, une
préférence ou un fichier étranger, une version AD/SYSVOL incohérente ou une
lecture impossible provoquent un refus avant écriture. Une ancienne GPO
créée manuellement ou un script personnalisé hors des réglages habituels
peuvent aussi être refusés. Sauvegardez-les et faites vérifier leur contenu
par l'administrateur du domaine avant une reprise manuelle. Ne renommez pas
une GPO étrangère ni ne modifiez ses marqueurs pour contourner ce contrôle.
Le retrait facultatif du déploiement des postes utilise le même contrôle.
Évitez les modifications GPMC concurrentes pendant ce déploiement.
L'assistant conserve les liaisons existantes quand aucune nouvelle liaison
n'est demandée.

> ⚠️ **Le compte `%LogonDomain%\%LogonUser%` n'est pas négociable.** Lancée en
> SYSTEM, la tâche mesurerait l'inactivité de la session système, jamais celle de
> la personne devant l'écran. Les chiffres seraient faux, sans aucune erreur visible.

### 10.3 Créer la GPO — méthode B, par script

`ad/creer-gpo-chronos.ps1` crée la même GPO sans ajouter de liaison, ou actualise la GPO Chronos reconnue :

```powershell
.\creer-gpo-chronos.ps1 -Nom chronos -Unc '\\monlycee.lan\NETLOGON\occupation\lanceur.vbs'
```

Il finit par relire la GPO avec `Get-GPOReport` et indique les liaisons existantes.

> Si vous écrivez vous-même une préférence GPO par script, trois éléments sont
> indispensables. S'il en manque un, la GPO apparaît comme **appliquée** mais la
> tâche n'est **jamais créée**, sans aucune erreur.
>
> 1. **Le bon CLSID** de l'élément `TaskV2` : `{D8896631-B747-47a7-84A6-C155337F3BC8}`.
>    Recopiez-le depuis une GPO qui fonctionne, ne l'écrivez jamais de mémoire.
> 2. **La déclaration d'extension complète** dans l'attribut `gPCUserExtensionNames`,
>    avec la paire au GUID nul en tête :
>    `[{00000000-0000-0000-0000-000000000000}{CAB54552-DEEA-4691-817E-ED4A4D1AFC72}][{AADCED64-746C-4633-A97C-D61349046527}{CAB54552-DEEA-4691-817E-ED4A4D1AFC72}]`
> 3. **Le numéro de version incrémenté**, identique dans l'annuaire (`versionNumber`)
>    et dans `GPT.INI`, sinon les postes ne rechargent pas la GPO.
>
> En cas de panne, le bon réflexe : **comparer, attribut par attribut,
> avec une GPO du domaine qui crée déjà une tâche planifiée et qui fonctionne.**

### 10.4 Lier la GPO

Liez `chronos` à l'**OU qui contient les comptes des utilisateurs** — élèves et
professeurs. *Exemple : `OU=Utilisateurs`.*

Vérifiez les OU qui **bloquent l'héritage** : la GPO ne les atteint pas.

```powershell
$racine = 'OU=Utilisateurs,DC=monlycee,DC=lan'
Get-ADOrganizationalUnit -SearchBase $racine -Filter * |
  Where-Object { (Get-GPInheritance $_.DistinguishedName).GpoInheritanceBlocked } |
  Select-Object Name
```

Pour ces OU, liez aussi `chronos` directement, ou acceptez qu'elles ne soient pas
mesurées.

**Vérifiez aussi qu'aucune stratégie n'interdit PowerShell.** La stratégie
« Ne pas exécuter les applications Windows spécifiées » (*Configuration utilisateur →
Modèles d'administration → Système*), avec `powershell.exe` ou `wscript.exe` dans sa
liste, empêche le battement de démarrer. Le poste n'envoie alors **rien** : la salle
apparaît à 0 % alors qu'elle sert, et cet usage ne se rattrape pas. L'assistant (page
« GPO des postes ») et `1 - Verifier les prerequis.bat` la signalent. Retirez le
programme de sa liste, ou la liaison. AppLocker, les restrictions logicielles et la
liste des seules applications autorisées ne sont pas contrôlés.

**Autre possibilité** : lier la GPO à l'OU des **ordinateurs** des salles, en
activant le **traitement en boucle de rappel, mode Fusion**. On mesure alors ce qui
se passe sur les postes des salles, quel que soit l'utilisateur. C'est plus
rigoureux, mais le mode de bouclage modifie le traitement de toutes les stratégies
utilisateur de ces postes : à évaluer dans un domaine qui compte beaucoup de GPO.

**C'est le moment de lancer le premier export réel** (chapitre 8.4, contrôle).

### 10.5 Tester sur un poste témoin

Sur un poste d'une salle, avec une session d'élève, ouvrez une invite de commande
**normale** — surtout pas « en tant qu'administrateur » :

```bash
whoami
```

> ⚠️ `whoami` doit afficher le compte de l'élève. Une invite lancée en
> administrateur montre les stratégies du compte administrateur, et le diagnostic
> est faux. Indice : une invite qui s'ouvre dans `C:\Windows\System32` a
> probablement été lancée en administrateur.

Puis :

```bash
gpupdate /force
```

Répondez **N** si la commande propose de fermer la session.

```bash
gpresult /r /scope user
schtasks /query /tn OccupationHeartbeat
schtasks /run /tn OccupationHeartbeat
powershell Test-NetConnection <IpCollecteurPostes> -Port 8080
```

| Ce que vous voyez | Ce que ça veut dire |
|---|---|
| `chronos` absente de `gpresult` | GPO non liée à l'OU de ce compte, héritage bloqué, ou filtrage |
| `chronos` présente, mais tâche **introuvable** | la GPO arrive mais sa préférence n'est pas traitée → voir l'encadré du 10.3 |
| Tâche présente (« Prêt ») | le déploiement fonctionne |
| `TcpTestSucceeded : False` | le poste n'atteint pas le collecteur → chapitre 2.2 |

Sur le serveur, quelques secondes après `schtasks /run` :

```bash
curl -s http://127.0.0.1:8080/sante      # "battements" >= 1
```

### 10.6 La montée en charge

Les autres postes rechargent leurs stratégies toutes les 90 minutes (avec un
décalage aléatoire allant jusqu'à 30 minutes), puis la répétition de cinq minutes lance la tâche. Comptez **deux à trois heures** pour voir la majorité des sessions ouvertes
remonter, et le lendemain matin pour l'ensemble du parc.

---

## 11. Les rapports PDF

Le rapport est produit en HTML par `rapport.py`, puis converti en PDF par
WeasyPrint. Le rapport ne contient ni JavaScript ni ressource externe : pas besoin
de navigateur.

> ⚠️ `python3-weasyprint` **n'existe plus dans Debian 13.** Il s'installe par pip,
> dans un environnement dédié, pour ne pas toucher au Python du système.

```bash
sudo apt install -y python3-venv poppler-utils fonts-dejavu-core \
     libpango-1.0-0 libpangoft2-1.0-0 libharfbuzz0b libffi8 libgdk-pixbuf-2.0-0
sudo python3 -m venv /opt/occupation/venv
sudo /opt/occupation/venv/bin/pip install weasyprint
```

`rapport-pdf.sh` attend WeasyPrint à cet emplacement précis :
`/opt/occupation/venv/bin/weasyprint`.

<div style="break-before: page"></div>

### Contrôle

```bash
sudo /opt/occupation/rapport-pdf.sh
sudo ls -lh /var/lib/occupation/rapports/
```

Trois fichiers : `.html`, `.pdf`, `.csv`. Avant la mise en service, le rapport est
vide (« 0 h d'usage ») : c'est normal.

---

## 12. Le courriel

### 12.1 Le serveur peut-il envoyer ?

```bash
DEST=votre-domaine-de-messagerie.fr
dig +short MX $DEST
MX=$(dig +short MX $DEST | sort -n | head -1 | awk '{print $2}')
timeout 8 bash -c "echo > /dev/tcp/$MX/25" && echo "port 25 ouvert"
```

Si le port 25 sortant est bloqué, il vous faudra un relais SMTP fourni par votre
structure (`relayhost` de Postfix) : cette installation n'est pas couverte ici.

### 12.2 Choisir le domaine de l'expéditeur

Le serveur de messagerie du destinataire vérifie que le domaine de l'expéditeur
**existe dans le DNS public**. Un domaine interne comme `monlycee.lan` est refusé :

```
450 4.1.8 <chronos@monlycee.lan>: Sender address rejected: Domain not found
```

N'utilisez pas non plus le domaine du destinataire s'il publie un SPF strict
(`-all`) qui n'inclut pas votre adresse de sortie : le message serait rejeté.

**La bonne piste** : le nom inverse de votre adresse IP publique de sortie.

```bash
IP=$(curl -s https://api.ipify.org); echo $IP; dig +short -x $IP
```

*Exemple : `203.0.113.10` → `services.exemple.fr`. Si ce nom existe, pointe vers
l'adresse de sortie et ne publie pas de SPF restrictif, les messages sont acceptés.*

### 12.3 Installer Postfix

```bash
echo "postfix postfix/main_mailer_type select Internet Site" | sudo debconf-set-selections
echo "postfix postfix/mailname string $(hostname -f)" | sudo debconf-set-selections
sudo DEBIAN_FRONTEND=noninteractive apt install -y postfix mailutils

EXP=services.exemple.fr       # votre domaine d'expediteur
sudo postconf -e 'inet_interfaces = loopback-only'  # jamais de relais ouvert sur le reseau
sudo postconf -e 'mydestination = localhost'
sudo postconf -e "myorigin = $EXP"
sudo postconf -e "smtp_helo_name = $EXP"
sudo postconf -e 'smtp_tls_security_level = may'
sudo postconf -e 'smtp_tls_CAfile = /etc/ssl/certs/ca-certificates.crt'
```

Tout message partant de ce serveur doit porter cet expéditeur. `mail` utilise sinon
le nom complet de la machine (`root@chronos.monlycee.lan`), qui serait refusé. Une
réécriture s'en charge :

```bash
sudo tee /etc/postfix/sender_canonical <<EOF
/^root@/      chronos@$EXP
/\.lan\$/     chronos@$EXP
EOF
sudo postconf -e 'sender_canonical_maps = regexp:/etc/postfix/sender_canonical'
sudo systemctl restart postfix
```

Adaptez la seconde ligne si votre domaine interne n'est pas en `.lan`.

`smtp_tls_security_level = may` chiffre la connexion dès que le serveur distant le
propose. C'est le réglage normal entre serveurs de messagerie : on ne vérifie pas
son certificat, ce qui n'empêche pas le chiffrement.

### Contrôle

```bash
echo "Test depuis Chronos" | mail -s "Chronos - test" <destinataire>
sleep 15; mailq
sudo journalctl -t postfix/smtp -n 5 --no-pager
```

> Debian 13 n'a **pas** de `/var/log/mail.log` : les journaux de Postfix sont dans
> `journalctl`.

| Ligne du journal | Signification |
|---|---|
| `status=sent (250 ... Ok)` | remis |
| `450 4.7.1 ... Greylisted` | **normal au premier envoi** : le destinataire refuse temporairement tout expéditeur inconnu. Postfix réessaie seul ; forcez avec `sudo postqueue -f` après 3 minutes |
| `450 4.1.8 ... Domain not found` | domaine d'expéditeur inexistant → chapitre 12.2 |
| `Connection timed out` sur le port 25 | port 25 sortant bloqué → relais nécessaire |

> ⚠️ **N'envoyez jamais d'alerte vers `root`.** Avec un domaine d'expédition public,
> une adresse sans domaine est complétée par ce domaine : `root` devient
> `root@<domaine public>` et le message reste bloqué en file. Les scripts de
> Chronos reçoivent toujours un destinataire explicite.

---

## 13. L'envoi mensuel et le dépôt sur un partage

### 13.1 L'envoi mensuel

`envoyer-rapport.sh` produit **deux rapports** et les envoie dans le même courriel,
chacun en PDF et en CSV :

| Fichier | Couvre |
|---|---|
| `occupation-mois-2026-10.pdf` | le **mois écoulé** seul (octobre) |
| `occupation-annee-au-2026-11-01.pdf` | le **cumul depuis la rentrée**, jusqu'à la veille de l'envoi |

Le corps du message résume chaque rapport (postes, salles, jours de classe, heures
d'usage) et classe les cinq salles les plus et les moins occupées du mois. Le
classement ne retient que les salles de **5 postes et plus** : sinon, les postes
isolés — un poste de professeur rangé dans sa propre OU — l'occuperaient tout
entier. Si l'un des deux rapports échoue (un mois entièrement hors année scolaire,
par exemple), l'autre part quand même.

Le classement relit les **taux de salles déjà calculés par le rapport**, sans
recalcul depuis le CSV arrondi. Les salles sans jour applicable sont exclues.
Le fichier interne `occupation-….resume.json` porte ces taux et l'empreinte du CSV ;
il n'est ni joint ni déposé sur le partage. Invalidé avant chaque génération,
il est publié atomiquement après le HTML et le CSV. S'il manque ou ne correspond
plus, le courriel indique **« classement indisponible »** et garde ses pièces
jointes, sans reprendre d'ancien résultat. Pour un rapport historique,
régénérez-le avec la nouvelle version si vous avez besoin de son classement.

**Rattrapage Windows :** chaque matin, `envoyer_rapport.py` reprend le mois
précédent tant que la production et la remise du courriel ne sont pas complètes.
Le CSV seul ne prouve plus l'envoi. La marque interne `occupation-mois-AAAA-MM.envoye`
est publiée atomiquement après succès, sans être jointe ni déposée. Un mois vide
garde sa marque `.vide` et n'envoie pas le cumul. Le dépôt reste indépendant.

`--sans-envoi` ne crée pas de preuve d'envoi. `--forcer` retire l'ancienne preuve
avant de recommencer, même avec `--sans-envoi`. Après un échec, les fichiers
disponibles peuvent partir avec un avertissement ; le prochain matin réessaie.
Un refus partiel, ou une interruption après acceptation SMTP mais avant la preuve,
peut donc renvoyer le message aux destinataires déjà servis. L'acceptation SMTP
ne garantit pas la livraison dans leur boîte. Ne lancez pas deux copies en parallèle.

**Premier passage :** un ancien CSV ne permet pas de savoir si le courriel est
parti. Sans preuve, le mois précédent sera réexpédié, même s'il avait déjà été reçu.
Ce rattrapage vise le mois précédent ; il ne parcourt pas tous les mois d'arrêt.
La chaîne shell Linux conserve son fonctionnement antérieur.

La tâche planifiée Linux :

```bash
sudo tee /etc/cron.d/occupation-rapport <<'EOF'
# Rapport mensuel : HTML + PDF + CSV, envoye par courriel et depose sur le partage.
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
MAILTO=""
5 6 1 * * root /opt/occupation/envoyer-rapport.sh >> /var/log/occupation-rapport.log 2>&1
EOF
sudo chmod 644 /etc/cron.d/occupation-rapport
```

> Ne passez **pas** d'option `--calendrier` : sans elle, le rapport choisit tout
> seul le calendrier de l'année scolaire en cours parmi les fichiers
> `calendrier-*.json`. Avec, il resterait sur l'ancien à la rentrée suivante.

**Contrôle** : `sudo /opt/occupation/envoyer-rapport.sh`, puis vérifiez votre
messagerie.

Ce contrôle lance le script **à la main** : il ne prouve pas que la tâche planifiée
tournera. Vérifiez aussi que `cron` tourne (`systemctl is-active cron` doit répondre
`active`, voir 6.2). Le 1er du mois, la tâche laisse sa trace dans
`/var/log/occupation-rapport.log`.

### 13.2 Le dépôt sur un partage (facultatif)

Les rapports sont en plus déposés sur un partage du contrôleur de domaine, pour
les consulter depuis n'importe quel poste d'administration sans clé SSH.

**Sur le contrôleur de domaine**, un partage caché et un compte de service **sans
aucun privilège** :

```powershell
$dossier = 'C:\Rapports-Occupation'
$partage = 'Rapports-Occupation$'
New-Item -ItemType Directory $dossier -Force
New-SmbShare -Name $partage -Path $dossier -FullAccess "$env:USERDOMAIN\Admins du domaine" `
  -Description "Rapports d'occupation des salles"

Add-Type -AssemblyName System.Web
$mdp = [System.Web.Security.Membership]::GeneratePassword(24, 6)
New-ADUser -Name svc-chronos -SamAccountName svc-chronos `
  -Description "Depose les rapports d'occupation. Aucun privilege." `
  -AccountPassword (ConvertTo-SecureString $mdp -AsPlainText -Force) `
  -Enabled $true -PasswordNeverExpires $true -CannotChangePassword $true
Grant-SmbShareAccess -Name $partage -AccountName "$env:USERDOMAIN\svc-chronos" -AccessRight Change -Force
$acl = Get-Acl $dossier
$acl.SetAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule(
  "$env:USERDOMAIN\svc-chronos", "Modify", "ContainerInherit,ObjectInherit", "None", "Allow")))
Set-Acl $dossier $acl
$mdp          # a reporter sur le serveur, puis a effacer de l'ecran
```

Le nom « Admins du domaine » est celui d'un Windows en français ; adaptez-le sur un
système dans une autre langue.

**Sur le serveur** :

```bash
sudo apt install -y smbclient
sudo tee /etc/occupation-smb.cred >/dev/null <<'EOF'
username=svc-chronos
password=<le mot de passe>
domain=<NOM NETBIOS DU DOMAINE>
EOF
sudo chmod 600 /etc/occupation-smb.cred
```

`envoyer-rapport.sh` dépose sur `//<IpDc>/Rapports-Occupation$` par défaut. Pour un
autre emplacement, ajoutez `OCC_PARTAGE=//serveur/partage$` dans
`/etc/occupation.env`. Un dépôt impossible n'empêche jamais l'envoi du courriel.

**Sous Windows**, chaque rapport mensuel et chaque cumul est rangé sur le partage
dans le dossier de son année scolaire, d'août à juillet : `2026-2027`. Rien n'y
est jamais supprimé, les années passées restent consultables. Le cumul du
1ᵉʳ août va dans l'année qui s'achève, dont il est le bilan. Les rapports déposés
à plat par une version précédente sont rangés au dépôt suivant. Un rapport déjà
rangé à l'identique est retiré du dessus. Un rapport différent est laissé en place :
on ne détruit jamais un rapport. Sous Linux, `envoyer-rapport.sh` dépose encore à
plat.

**Contrôle** :

```bash
sudo smbclient '//<IpDc>/Rapports-Occupation$' -A /etc/occupation-smb.cred -c ls
```

---

## 14. La surveillance

Une collecte qui doit durer une année scolaire se surveille : trois semaines de
panne ne se rattrapent pas. Il y a deux veilles, et il faut les deux.

### 14.1 La veille interne, sur le serveur

`veille-collecteur.sh` alerte par courriel si :

- le collecteur ne répond plus ;
- la liste des postes est vide (l'export de l'annuaire ne remonte plus rien) ;
- aucun poste n'est actif entre 9 h et 16 h **un jour de classe**.

Elle consulte le calendrier scolaire : pas d'alerte le week-end, les jours fériés
ni pendant les vacances. Elle ne dit rien tant que tout va bien.

```bash
sudo tee /etc/cron.d/occupation-veille <<'EOF'
# Veille du collecteur : silencieuse tant que tout va bien.
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
MAILTO=""
17 * * * * root . /etc/occupation.env; OCC_MAIL="$OCC_MAIL_RAPPORT" /opt/occupation/veille-collecteur.sh
EOF
sudo chmod 644 /etc/cron.d/occupation-veille
```

**Contrôle** — forcer une alerte, un jour de classe :

```bash
sudo bash -c '. /etc/occupation.env; OCC_MAIL="$OCC_MAIL_RAPPORT" OCC_MINI_POSTES=99999 \
  OCC_HEURE_DEBUT=0 OCC_HEURE_FIN=23 /opt/occupation/veille-collecteur.sh'
```

Vous devez recevoir le courriel « aucun poste actif ».

Ce contrôle aussi lance le script à la main. Pour vérifier que `cron` la lance bien
chaque heure, attendez la minute 17, puis :

```bash
journalctl -u cron --since "-2 hours" | grep veille-collecteur
```

Une ligne par heure écoulée. Aucune ligne : `cron` ne tourne pas (chapitre 6.2).

### 14.2 La veille externe, sur l'hyperviseur

**Une veille qui tourne sur le serveur ne peut pas signaler que le serveur est
tombé.** `veille-chronos.sh` tourne donc ailleurs — idéalement sur l'hyperviseur —
et contrôle, toutes les heures :

1. que la VM tourne (sur Proxmox uniquement, contrôle ignoré ailleurs) ;
2. qu'elle répond au ping ;
3. que le collecteur répond ;
4. que sa liste de postes n'est pas vide.

En cas de panne : un courriel à la détection, puis **un rappel par jour au
maximum**, et un message quand le service revient.

L'hyperviseur doit savoir envoyer un courriel : Proxmox embarque Postfix,
appliquez-lui la même réécriture d'expéditeur (chapitre 12.3). Puis :

```bash
cp veille-chronos.sh /root/ && chmod 700 /root/veille-chronos.sh
nano /root/veille-chronos.sh      # VMID, adresse, destinataire en tete de fichier
cat > /etc/cron.d/veille-chronos <<'EOF'
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
MAILTO=""
23 * * * * root /root/veille-chronos.sh
EOF
```

Les valeurs peuvent aussi passer par l'environnement : `CHRONOS_VMID`,
`CHRONOS_IP`, `CHRONOS_PORT`, `CHRONOS_MAIL`.

**Contrôle** — simuler un collecteur muet :

```bash
CHRONOS_PORT=9999 /root/veille-chronos.sh      # courriel "PANNE"
rm -f /var/lib/veille-chronos.etat
/root/veille-chronos.sh                        # silencieux
```

---

## 15. Le raccourci sur le poste d'administration

Un double-clic génère le rapport, le dépose sur le Bureau en PDF et en CSV, et
ouvre le PDF.

### 15.1 La clé SSH

Sur le poste d'administration :

```powershell
ssh-keygen -t ed25519 -f "$env:USERPROFILE\.ssh\cle-chronos"
```

Déposez la partie publique (`cle-chronos.pub`) sur le serveur, dans
`~/.ssh/authorized_keys` du compte d'administration, ou par cloud-init (chapitre 4).
Puis **connectez-vous une première fois à la main**, pour accepter l'empreinte du
serveur :

```powershell
ssh -i "$env:USERPROFILE\.ssh\cle-chronos" <compte>@<IpCollecteurAdmin>
```

Sans cette première connexion, le raccourci échoue : il travaille en mode non
interactif et ne peut pas répondre à la question de l'empreinte.

Le compte doit pouvoir utiliser `sudo` sans mot de passe (chapitre 4).

### 15.2 Le raccourci

Créez sur le Bureau un **raccourci** vers `Rapport occupation salles.bat`, laissé dans
le dossier du projet : il utilise le `rapport.ps1` placé à côté de lui. Si vous copiez
plutôt le fichier seul, **adaptez** sa ligne `set "PROJET=..."` à l'emplacement du
dossier du projet.

Autres usages de `rapport.ps1`, depuis le dossier du projet :

```powershell
.\rapport.ps1 -Du 2026-09-01 -Au 2026-09-30   # une periode precise
.\rapport.ps1 -Lister                         # les rapports archives sur le serveur
.\rapport.ps1 -Mois 2026-10                   # le rapport d'octobre, tel qu'envoye
.\rapport.ps1 -Cumul                          # le dernier cumul depuis la rentree
.\rapport.ps1 -Format les-deux                # PDF et HTML
```

`-Mois` et `-Cumul` **récupèrent** les fichiers produits le 1er du mois ; les
autres usages **recalculent** à partir de la base.

---

<div style="break-before: page"></div>

## 16. Zabbix (facultatif)

Le modèle `zabbix/template-occupation-salles.yaml` interroge le collecteur toutes
les 5 minutes et crée un élément par salle (taux, postes actifs), plus des éléments
globaux.

1. Zabbix → *Collecte de données* → *Modèles* → **Importer** le fichier.
2. Créez un hôte (sans agent), associez le modèle `Occupation salles by HTTP`.
3. Réglez la macro `{$OCCUPATION.URL}` sur `http://<adresse>:8080/occupation`.

Le serveur Zabbix doit joindre le collecteur en TCP 8080. *Si Zabbix est
sur le réseau des serveurs, il utilise l'adresse d'administration.*

> Ce modèle n'a **pas** été éprouvé en exploitation : le suivi courant se fait
> par les rapports et les courriels. Vérifiez son fonctionnement avant de vous y fier.

---

<div style="break-before: page"></div>

## 17. Recette : la liste de contrôle finale

| | Contrôle | Commande |
|---|---|---|
| ☐ | le service tourne et survit à un redémarrage | `sudo reboot`, puis `systemctl is-active occupation-collecteur` |
| ☐ | les postes joignent le collecteur | `Test-NetConnection <IP> -Port 8080` depuis une salle |
| ☐ | les données de test ont été effacées | `sudo sqlite3 /var/lib/occupation/occupation.sqlite "SELECT MIN(jour) FROM inventaire"` = jour de mise en service |
| ☐ | le calendrier est celui de votre académie | `python3 /opt/occupation/calendrier.py --detail` |
| ☐ | l'export nocturne fonctionne | `Get-ScheduledTaskInfo 'Occupation - export AD'` → 0 |
| ☐ | le bon nombre de postes | `curl -s http://127.0.0.1:8080/sante` |
| ☐ | la tâche existe sur un poste témoin | `schtasks /query /tn OccupationHeartbeat` |
| ☐ | des battements arrivent | `"battements"` > 0 dans `/sante` |
| ☐ | le rapport PDF se génère | `sudo /opt/occupation/rapport-pdf.sh` |
| ☐ | le courriel arrive | `sudo /opt/occupation/envoyer-rapport.sh` |
| ☐ | le dépôt sur le partage fonctionne | fichiers visibles dans `\\<DC>\Rapports-Occupation$` |
| ☐ | la veille interne alerte | test forcé du chapitre 14.1 |
| ☐ | la veille externe alerte | test du chapitre 14.2 |
| ☐ | le raccourci du Bureau fonctionne | double-clic |
| ☐ | la file de courriel est vide | `mailq` → `Mail queue is empty` |

Ensuite, laissez tourner **une journée de classe complète** avant de lire un
rapport.

---

# Partie 3 — Exploiter

## 18. Ce qui se passe tout seul, jour après jour

### Une journée

| Quand | Où | Quoi |
|---|---|---|
| ouverture de session | poste | la tâche `OccupationHeartbeat` démarre au plus tard 5 minutes après (la répétition de 5 minutes la lance ; le déclencheur d'ouverture de session arrive trop tôt, voir 10.2) |
| toutes les 5 minutes | poste → collecteur | battement : nom du poste, secondes d'inactivité, verrouillage, plein écran (oui/non) |
| à chaque battement | collecteur | poste **actif** (action depuis moins de 10 minutes, ou plein écran depuis moins de 3 heures sans action ; non verrouillé), **en veille**, ou **hors session** (aucun battement depuis 15 minutes) |
| à chaque créneau actif | collecteur | 5 minutes ajoutées au poste pour la journée, dans la base |
| toutes les heures, à :17 | serveur | veille interne |
| toutes les heures, à :23 | hyperviseur | veille externe |
| 23 h 30 | contrôleur de domaine | export de la liste « poste → salle » ; le parc du jour est enregistré |
| fermeture de session | poste | le script s'arrête avec la session |

Un même créneau de 5 minutes n'est compté qu'une fois : un poste qui enverrait
plus souvent, ou un redémarrage du collecteur, ne gonflent pas le temps mesuré.
Minutes et dernier créneau sont validés ensemble, sans interférence des exports.
Ce marqueur est remplacé à chaque créneau : aucun historique détaillé n'est créé.

L'état temps réel vit en mémoire. Si le collecteur redémarre, il se reconstitue en
5 minutes. **Les lots validés sont sur disque** ; une interruption avant écriture
ou un échec de l'écriture finale peut perdre le tampon. Tant que le processus tourne,
une erreur SQLite conserve le lot pour réessayer. La fermeture attend le fil d'écriture.

**Écriture en panne :** `/sante` répond HTTP **503**, avec `statut: degrade` et
`journal: erreur_ecriture`, jusqu'au prochain lot validé. La veille Windows
(`veille.py`) explique le problème ; la veille Linux détecte le code HTTP en erreur.
Vérifiez l'espace disque, les droits et le verrouillage de la base. Le journal de
fonctionnement trace la panne et le rétablissement sans détails SQLite. Un échec
final fait terminer le collecteur en erreur ; il ne sauvegarde pas le tampon.
Cette santé observe les écritures depuis le démarrage : elle ne teste pas le
disque à chaque requête. Sans stockage configuré, `journal: desactive` reste HTTP 200.

**Premier passage depuis une version sans marqueur :** les anciens totaux ne
permettent pas de retrouver le dernier créneau. Suspendez les déclenchements de
collecte, arrêtez l'ancien processus, puis attendez le créneau suivant (minute
00, 05, 10, etc.) avant d'installer et de démarrer la nouvelle version. Ne relancez
pas l'ancienne entre les deux. Cette précaution vaut aussi après un retour à une
ancienne version qui ignore le marqueur. Aucun total historique n'est corrigé.
Livrez `serveur/journal.py` et `serveur/regles_comptage.py` ensemble, dans le lot
serveur complet (21.9). La table technique est ajoutée si elle manque ; une copie
SQLite cohérente conserve les minutes et les marqueurs ensemble.

**Horloge :** seuls les créneaux strictement postérieurs au dernier marqueur sont
acceptés. En cas de recul de l'heure, les créneaux anciens sont ignorés jusqu'à ce
que l'horloge le dépasse à nouveau. Vérifiez l'heure avant la mise en service ;
le logiciel ne reconstitue pas automatiquement des mesures datées avec une heure fausse.

### Chaque mois

Le 1er à 6 h 05 : les deux rapports (mois écoulé et cumul) partent par courriel et
sont déposés sur le partage.

### Chaque année

Un nouveau fichier de calendrier avant la rentrée (chapitre 22). C'est tout.

---

## 19. Lire le rapport

### 19.1 L'en-tête

- **Les cartes** : nombre de salles, de postes, jours de classe **depuis la
  rentrée** (« 30 sur 174 dans l'année »), heures d'usage cumulées, occupation
  moyenne.
- **La note en rouge** « Collecte démarrée le … » : les jours de classe antérieurs
  ne sont pas comptés. La carte « jours de classe » compte depuis la rentrée ; les
  taux, eux, ne portent que sur les jours mesurés.

### 19.2 Comment le taux est calculé

1. Chaque signal d'activité vaut **5 minutes**.
2. Les minutes sont additionnées jour par jour et par poste.
3. Une journée est **plafonnée à 8 heures** : le taux ne dépasse jamais 100 %.
4. **Une journée d'utilisation vaut 8 heures cumulées.** Un poste utilisé 4 heures
   par jour pendant 20 jours compte 10 jours d'utilisation, pas 20.
5. Le dénominateur est le nombre de **jours de classe où le poste était inscrit dans
   l'annuaire**. Un poste installé en février n'est pas pénalisé pour l'automne.
   **Le jour d'édition n'en fait jamais partie** : un rapport s'arrête à la veille,
   dernier jour terminé. Le rapport mensuel part à 6 h 05, avant l'arrivée de
   quiconque : compter ce jour vide baissait tous les taux du cumul.
6. **Taux = heures utilisées ÷ heures possibles.**

**Un jour sans inventaire n'est pas une absence du poste.** Dans l'intervalle
entre sa première et sa dernière présence connue (ou jusqu'à la veille s'il est
encore présent), le poste est alors présumé inscrit : le jour reste au
dénominateur, avec son activité éventuelle. La remarque « N j. présumés sans
inventaire » permet de repérer cette estimation. Cela couvre un export manqué
entre deux exports réussis, après le dernier export et les anciennes bases sans
inventaire. Un jour sans activité garde son potentiel : il ne disparaît pas du taux.

Si un inventaire existe ce jour-là sans le poste, ce jour est exclu du
dénominateur **et du temps utilisé pour le taux**. L'activité éventuellement
enregistrée ce jour-là reste visible à part : « N h hors annuaire (exclues du
taux) ». Elle peut signaler un export incomplet ou une incohérence à examiner.
Un retrait borne la présomption à la dernière présence connue, même si une panne
d'export a duré plus longtemps ; aucune date de retrait n'est inventée.

**Limite de l'historique :** la base conserve les postes des inventaires, sans
journal distinct des exports réussis. Au moins un poste ce jour-là prouve
l'existence d'un relevé, pas son exhaustivité. Aucune ligne ne permet pas de
distinguer un export manqué d'un ancien historique incomplet. Le collecteur
conserve l'ancien mapping si le nouveau est vide. Cette correction ne réécrit
aucune donnée ancienne et ne remplace pas la surveillance des exports.

Le rapport contient un exemple chiffré, tiré de ses propres données (ici, le
rapport de démonstration du dossier `exemple/`) :

```
POSTE-00035 (Salle 305)
10108 tranches de 5 min = 50540 min = 842,33 h d'utilisation
soit 842,33 h ÷ 8 h = 105,29 jours d'utilisation
Poste disponible 174 jours de classe : 174 × 8 h = 1392 h possibles
Taux : 842,33 h ÷ 1392 h = 60,5 %
```

### 19.3 L'occupation moyenne par salle

Une barre par salle, de la plus occupée à la moins occupée, avec trois chiffres :
`57,4 % · 99,8 j/poste · 12 postes`.

- **Le pourcentage** : temps cumulé de tous les postes de la salle ÷ (postes ×
  jours de classe × 8 h).
- **j/poste** : journées d'utilisation par poste, en moyenne. « 1,5 j/poste » veut
  dire que chaque poste a servi l'équivalent d'une journée et demie de 8 h.
- **Le nombre de postes.**

Couleurs : **vert** à partir de 60 %, **orange** de 30 à 60 %, **rouge** en dessous.

### 19.4 Le détail par salle

Pour chaque salle : « 12 postes · 99,8 jours d'utilisation par poste sur 174 jours de
classe · 9585 h · 57,4 % », puis une ligne par poste.

Sur le PDF, quand une salle se poursuit sur la page suivante, son titre et les
titres des colonnes sont répétés en haut de page. Le titre répété porte la mention
**« (suite) »** : c'est la même salle qui continue, pas une nouvelle.

La colonne **Remarque** n'est remplie qu'en cas d'événement :

| Remarque | Signification |
|---|---|
| `ajouté le …` | poste apparu dans l'annuaire après le début de la collecte |
| `présent du … au …` | poste retiré de l'annuaire depuis |
| `a changé de salle` | poste vu dans deux salles sur la période (voir chapitre 20) |
| `N j. hors annuaire` | jours où un export a eu lieu sans ce poste (remplacement, retrait temporaire) |
| `N j. présumés sans inventaire` | jours de classe sans relevé, comptés par convention dans l'intervalle de service |
| `N h hors annuaire (exclues du taux)` | activité sur un jour non applicable ; conservée à part, à examiner |
| `N j. au-delà de 8 h` | journées plafonnées |
| `N h hors calendrier` | activité un jour sans classe, comptée à part |

### 19.5 Les pièges de lecture

- **Le début de la collecte.** Si des jours de classe sans aucun battement ont été
  comptés (données de test laissées en base, GPO déployée après le premier
  export), tous les taux sont sous-estimés. Correction au chapitre 21.6.
- **Les utilisateurs non couverts** : les comptes des OU qui bloquent l'héritage ne
  sont pas mesurés. Les postes qu'ils utilisent paraissent sous-occupés.
- **Les salles non fusionnées** : avec le filtre « tout garder », `S304` et
  `S304-Prof` sont deux salles. Une salle d'un seul poste a un taux peu
  parlant.

---

## 20. Quand l'annuaire change

Toutes les modifications sont prises en compte **à l'export de 23 h 30**. Pour les
appliquer tout de suite :

```powershell
Start-ScheduledTask 'Occupation - export AD'
```

| Vous… | Effet dans les rapports |
|---|---|
| **créez une salle** (une OU avec des postes) | elle apparaît ; ses postes ne sont notés que sur leurs jours de présence. Avec le filtre « tout garder », **toute** nouvelle OU devient une salle : ajoutez aux exclusions celles qui n'en sont pas. |
| **supprimez une salle** | elle **disparaît** des rapports (graphique, détail, CSV, compteurs). Rien n'est effacé de la base : recréée sous le même nom, elle réapparaît avec son historique. |
| **renommez une salle** | l'historique suit : la salle apparaît sous son nouveau nom avec toutes ses heures. Les postes utilisés avant et après portent la remarque « a changé de salle ». |
| **déplacez un poste** vers une autre salle | **tout** son historique de l'année part avec lui dans la nouvelle salle : l'une est gonflée, l'autre vidée. Pour un bilan juste, éditez un rapport juste avant le déplacement. |
| **retirez un poste** d'une salle qui existe encore | il reste visible, avec « présent du … au … » ; son taux porte sur ses seuls jours de présence |
| **ajoutez un poste** | il est compté à partir de son premier export |
| **remplacez une machine en gardant son nom** | l'historique continue : un poste est identifié par son nom |
| **renommez un poste** | l'historique repart de zéro sous le nouveau nom |

---

## 21. Les tâches courantes

### 21.1 Voir l'état

```bash
curl -s http://127.0.0.1:8080/sante
curl -s http://127.0.0.1:8080/occupation | python3 -m json.tool
```

### 21.2 Un rapport à la demande

Sur la console Windows, choisissez un rapport dans la liste puis **Ouvrir le
PDF** ou **Ouvrir le CSV (tableur)**. Chronos place le document dans un dossier
de consultation sous `%ProgramData%\Chronos-Consultation`, en lecture seule pour le compte
du Bureau Windows. Le bouton **Copies de consultation** ouvre ce dossier.
Si la console a été élevée avec les identifiants d'un autre compte, elle vous
demande de confirmer à quel compte du Bureau rendre la copie accessible.
Le dossier d'origine, défini par `OCC_RAPPORTS`, reste celui de la génération.
Il contient toujours les rapports d'origine et les fichiers techniques.
Les copies de consultation sont des exports et sont conservées après désinstallation.

Depuis le poste d'administration : le raccourci, ou `rapport.ps1` (chapitre 15).
Sur le serveur :

```bash
sudo /opt/occupation/rapport-pdf.sh --du 2026-09-01 --au 2026-09-30 \
     --sortie /tmp/septembre.html --csv /tmp/septembre.csv
```

Une période doit tenir dans **une seule année scolaire, du 1er août au 31
juillet suivant**, convention déjà utilisée pour ranger les rapports. Par exemple,
du 1er août 2025 au 31 juillet 2026 est accepté ; du 1er septembre 2025 au 1er
septembre 2026 est refusé : faites un rapport pour chaque année. L'API refuse cette
demande avant de lancer la tâche ; le rapport local et le rapport à la demande
appliquent la même règle, avant de limiter la période à la veille.

Le calendrier est choisi d'après `--du`, ou `--au` si seule la fin est fournie.
Avec `--calendrier` seul, le cumul porte sur l'année de ce fichier.
Sans dates ni calendrier explicites, il porte sur l'année en cours ; **en août,
avant la nouvelle rentrée, il clôt encore l'année qui vient de se terminer**. Les jours avant la rentrée et après
la fin de l'année ne sont jamais des jours de classe : avec le calendrier livré
2026-2027, juillet 2027 en a deux, et août 2026 aucun. Un calendrier de l'année
correspondante reste nécessaire pour une demande datée.

Options utiles de `rapport.py` : `--heures-jour 7` (journée de référence),
`--sans-plafond`, `--seuil 10` (ignorer les journées de moins de 10 minutes).

**Depuis un outil d'administration (Windows).** Le collecteur sait aussi produire
un rapport à la demande et rendre les rapports qu'il a produits, par une petite
API signée (annexe B), pour qu'une console d'administration tierce,
facultative, n'ait pas besoin d'ouvrir une session sur la machine. Elle est
**inactive** tant que `OCC_TOKEN_ADMIN` et `OCC_ADMIN_IPS` ne sont pas réglés
dans `chronos.env` (annexe E, et chapitre 24 pour la sécurité). L'assistant
d'installation les règle à sa page « Console d'administration » : l'adresse de la console et
la **clé du site**, à saisir aussi dans la console. Utilisez une clé distincte par site.
Le rapport est produit par la même tâche planifiée que depuis la console Chronos
(« Chronos - rapport a la demande », sous le compte du rapport) : le collecteur
réserve la demande et lance la tâche. La console locale utilise le même protocole :
deux demandes simultanées ne remplacent jamais leurs paramètres. Chaque demande
et son résultat portent un identifiant ; un ancien résultat n'est pas attribué à
une nouvelle demande. Les résultats par identifiant restent consultables après
la demande suivante.

**Une attente trop longue ne libère pas la demande.** Après 10 minutes, la console
arrête son attente ; l'API signale `expire` après 15 minutes, ou dès qu'un lancement
est incertain. Le rapport peut encore tourner : vérifier la tâche et `rapport.log`
avant toute reprise. Une lecture impossible ou un résultat invalide conserve aussi
la réservation. Un double démarrage ne refait pas un rapport terminé ; une
exécution interrompue n'est jamais relancée automatiquement, pour éviter notamment
de renvoyer un courriel déjà parti sans résultat enregistré.

Un refus standard de `schtasks /run` (code 1, par exemple une tâche désactivée)
annule la demande si aucun consommateur n'a commencé : après correction de la
tâche, une nouvelle demande est possible sans libération manuelle. Un délai,
une fin inhabituelle de la commande ou un consommateur déjà actif restent des
cas incertains et conservent la réservation.

**Après interruption, reprise explicite en PowerShell administrateur :**

1. Suspendre la tâche « Chronos - rapport a la demande » et vérifier qu'aucune
   de ses exécutions ne tourne encore. Une installation ancienne ne porte pas
   les nouveaux verrous : contrôler aussi les processus avant de la mettre à jour.
2. Lire le suivi :
   `C:\Chronos\python\python.exe C:\Chronos\app\demande_rapport.py --etat`.
   Vérifier les fichiers produits et le journal d'envoi ; libérer n'annule ni un
   rapport déjà produit ni un courriel déjà envoyé.
3. Si la reprise est nécessaire, exécuter la même commande avec
   `--liberer IDENTIFIANT`, en recopiant exactement l'identifiant du suivi.
   La commande refuse si l'identité a changé ou si le nouveau consommateur est
   encore actif. Une ancienne demande reçoit un identifiant d'empreinte `ancienne-...`.
   Si elle a un résultat ancien lisible et cohérent, au moins aussi récent que
   la demande, elle est reconnue terminée automatiquement. Sans cette preuve,
   sa libération reste une décision explicite.
4. Réactiver la tâche puis faire une nouvelle demande depuis la console. Le suivi
   et les résultats précédents sont conservés ; ne jamais effacer les fichiers de
   verrou pour forcer un passage.

Lors de la mise à jour vers ce protocole, fermer les anciennes consoles et
mettre à jour ensemble `api_admin.py`, `demande_rapport.py`, `protocole_rapport.py`
et la console, avec le collecteur et la tâche à la demande arrêtés. Traiter les
anciennes demandes avec la procédure ci-dessus ; le seul âge d'une demande ne
prouve pas qu'une exécution est terminée. Le compte du rapport garde lecture seule
sur le dossier des données et modification sur le seul dossier des rapports :
aucun élargissement de droits n'est demandé.

### 21.3 Les journaux

| Quoi | Où |
|---|---|
| collecteur | `sudo journalctl -u occupation-collecteur` |
| rapports mensuels | `/var/log/occupation-rapport.log` |
| courriel | `sudo journalctl -t postfix/smtp`, `mailq` |
| export de l'annuaire | `%ProgramData%\Chronos-export\occupation-export.log` sur le contrôleur de domaine (200 dernières lignes) |
| veilles | `sudo journalctl -t occupation` |

### 21.4 Redémarrer le collecteur

```bash
sudo systemctl restart occupation-collecteur
```

Sans risque : l'état temps réel se reconstitue en 5 minutes, le journal est sur
disque.

### 21.5 Sauvegarder la base

La base porte désormais une version de structure (annexe D). La sauvegarde et la
restauration refusent une version inconnue ; la restauration contrôle aussi la
structure de la base actuelle avant de la mettre de côté. Ne changez pas ce numéro
à la main pour contourner un refus : conservez les fichiers et vérifiez quel lot
de code et quelle sauvegarde sont compatibles.

Une année de mesures tient dans un seul fichier, et c'est lui qui fonde les
chiffres. `sauvegarde.py` en fait une copie cohérente, collecteur en marche, par
l'outil de sauvegarde de SQLite, puis la vérifie. Il la range dans une archive
`chronos-sauvegarde-AAAA-MM-JJ.zip`, avec la liste des postes et des salles, les
**réglages** (`reglages.env`) et, s'ils existent, les calendriers récupérés, les
règles des salles et la fiche du site. Réglages et fiche y sont **sans leurs
secrets** : ni le jeton, ni aucun mot de passe. Le jeton authentifie les postes ;
copié sur le partage, il permettrait à quiconque le lit d'envoyer de fausses
mesures.

- Sur la machine, dans le dossier `sauvegardes` du dossier de données : les 14
  dernières.
- Sur le partage des rapports (`OCC_PARTAGE`), dans son dossier `sauvegardes` : les
  30 dernières. **Sous Windows seulement** : la tâche tourne sous le compte système,
  et c'est le compte ordinateur qui écrit, comme pour les rapports. Sous Linux,
  `OCC_PARTAGE` est une adresse pour `smbclient` : seule la copie locale est faite.

**Sous Windows**, la tâche « Chronos - sauvegarde » s'en charge chaque nuit à
2 h 30. Son état est dans `sauvegarde.etat.json`, et son journal dans
`sauvegarde.log`, tous deux dans le dossier de données. La console Chronos les
montre, page État, ligne « Dernière sauvegarde » ; son bouton **Sauvegarder** lance
la tâche tout de suite.

**Sous Linux**, copiez d'abord `serveur/sauvegarde.py` dans `/opt/occupation`, puis :

```bash
sudo tee /etc/cron.d/occupation-sauvegarde >/dev/null <<'EOF'
30 2 * * * root python3 /opt/occupation/sauvegarde.py >> /var/log/occupation-sauvegarde.log 2>&1
EOF
python3 /opt/occupation/sauvegarde.py --liste
```

Copiez de temps en temps une sauvegarde hors de la machine. Et incluez aussi la VM
dans les sauvegardes de l'hyperviseur.

**Restaurer sous Windows** : console Chronos, page État, ligne « Restaurer une
sauvegarde », bouton **Restaurer…**. Elle suspend la tâche du collecteur, l'arrête,
restaure, puis le relance, même en cas d'échec. Sur une machine neuve, installez
d'abord Chronos, puis restaurez.

> L'arrêt forcé vise uniquement les chemins Python et script de cette installation,
> après relecture de l'identité du processus. Une cible ambiguë est refusée,
> notamment pour un lancement manuel inhabituel. Vérifiez alors le collecteur
> et sa tâche avant de recommencer.

> L'action n'annonce un succès que si la restauration réussit **et** si le collecteur
> répond après sa relance. Sans réponse après une minute, ou si la relance échoue,
> la console signale un échec même si la base a été restaurée. Consultez les étapes
> du journal et `collecteur.log` avant de recommencer : une erreur de relance ne
> signifie pas que la copie de la base a échoué. Si les deux étapes échouent, leurs
> deux erreurs restent visibles.

**Restaurer à la main** : arrêtez d'abord le collecteur. `sauvegarde.py` refuse de
restaurer tant qu'il répond, et la tâche Windows le relancerait dans les cinq
minutes : désactivez-la le temps de l'opération.

> Toute réponse HTTP à `/sante`, même **503** (journal en panne), **403**, **404**
> ou **500**, bloque la restauration : une réponse en erreur ne signifie pas que
> le collecteur est arrêté. Une redirection bloque aussi, sans être suivie. Le
> contrôle utilise l'adresse et le port configurés, sans proxy ni lecture du corps.
> En revanche, une absence de réponse ou un délai dépassé **ne prouve pas l'arrêt** :
> vérifiez réellement l'arrêt et la suspension des déclenchements avant de restaurer.
> Ce garde-fou ne remplace pas un verrou du processus et ne change pas le schéma.

```bash
sudo systemctl stop occupation-collecteur
sudo python3 /opt/occupation/sauvegarde.py --restaurer /var/lib/occupation/sauvegardes/chronos-sauvegarde-2026-11-02.zip
sudo systemctl start occupation-collecteur
```

La base remplacée est gardée à côté (`occupation.sqlite.avant-restauration-<date>`) :
rien n'est détruit. Les mesures prises depuis la sauvegarde restent dans cette
base gardée.

**Machine refaite** : ajoutez `--reglages`. Les réglages de la sauvegarde
remplacent alors ceux de la nouvelle installation, sauf le jeton et ce qui est
propre à la machine (port, chemins). L'ancienne configuration est gardée à côté
(`.avant-restauration-<date>`). Sous Windows, le setup le fait pour vous : voir
`GUIDE-SETUP.md`, « Reprendre une installation sauvegardée ». Le jeton est nouveau :
il doit parvenir aux postes, par le dépôt NETLOGON (chapitre 10). Un mot de passe
LDAP éventuel (`OCC_LDAP_PASSWORD`, mode LDAP facultatif) n'est jamais sauvegardé :
il est à ressaisir.

**Les droits de la base restaurée.** `sauvegarde.py` **copie** les fichiers
restaurés : créés dans le dossier de données, ils en prennent les droits. Un
fichier **déplacé** garderait les siens, souvent verrouillés : sous Windows, le
compte `chronos-rapport` ne lirait plus la base, et le rapport suivant échouerait
sans bruit. Une base remise à la main se copie donc, elle ne se déplace pas. Sous
Windows, relancer l'installation remet de toute façon la base et les calendriers
aux droits du dossier.

### 21.6 Corriger la date de début de la collecte

Si des jours sans aucune collecte ont été comptés (chapitre 19.5), décalez le
début. **Sauvegardez d'abord la base** (21.5), puis vérifiez qu'aucune activité
n'a été enregistrée avant la nouvelle date :

```bash
sudo sqlite3 /var/lib/occupation/occupation.sqlite \
  "SELECT MIN(jour) FROM presence; SELECT jour, COUNT(*) FROM inventaire GROUP BY jour LIMIT 5;"
```

<div style="break-before: page"></div>

Puis, avec la nouvelle date (ici le 07/09/2026) :

```bash
sudo python3 - <<'PY'
import sqlite3
D = '2026-09-07'
c = sqlite3.connect('/var/lib/occupation/occupation.sqlite', timeout=30)
with c:
    c.execute("DELETE FROM inventaire WHERE jour < ?", (D,))
    c.execute("UPDATE parc SET premiere_vue = ? WHERE premiere_vue < ? AND present = 1", (D, D))
    c.execute("DELETE FROM parc WHERE derniere_vue < ? AND present = 0", (D,))
PY
```

Si des postes ont **déjà émis avant la nouvelle date** (une salle d'essai, par
exemple), `MIN(jour)` de `presence` est antérieur à D. Supprimez aussi leurs
lignes, dans le même bloc : `c.execute("DELETE FROM presence WHERE jour < ?", (D,))`.
Sinon, le rapport compte leurs minutes d'avant D sur des jours qui ne sont plus
applicables, et leur taux est surestimé.

La dernière ligne supprime les postes vus uniquement avant la nouvelle date et
retirés depuis : ils n'appartiennent à aucune période mesurée. Le collecteur peut
rester en marche pendant l'opération.

Un seul jour compté sans aucune mesure suffit à baisser nettement tous les taux en
début de collecte.

### 21.7 Changer le destinataire des courriels

Sur le serveur, `OCC_MAIL_RAPPORT` dans `/etc/occupation.env`. Sur l'hyperviseur,
`CHRONOS_MAIL` en tête de `/root/veille-chronos.sh`. Aucun redémarrage nécessaire.

### 21.8 Exclure une nouvelle OU

Ajoutez-la au filtre de `%ProgramData%\Chronos-export\occupation-export.ps1`, sur le contrôleur de
domaine :

```
-SalleRegex '^(?!Serveurs$|Domain Controllers$|Test$|Stock$)(.+)$'
```

### 21.9 Mettre à jour le code

**Sous Linux**, produisez la copie du site depuis la nouvelle version (chapitre 3.2), puis
copiez dans `/opt/occupation` les fichiers qui ont changé, et redémarrez le service.
En cas de doute, recopiez toute la liste du chapitre 6.2 : ces fichiers s'importent
entre eux.

> ⚠️ **À partir de la version qui apporte le collecteur Windows, copiez aussi
> `serveur/configuration.py`.** `collecteur.py`, `journal.py` et `rapport.py`
> l'importent : sans lui, `ModuleNotFoundError`, le collecteur redémarre en
> boucle et le rapport mensuel échoue le 1er du mois.

> ⚠️ **Copiez aussi `serveur/api_admin.py`** : `collecteur.py` l'importe depuis
> l'ajout de l'API d'administration (annexe B). Sans lui, `ModuleNotFoundError` au
> démarrage du collecteur. Sous Windows, l'installeur le copie avec le reste.
> L'API importe maintenant aussi `serveur/protocole_rapport.py`, même lorsqu'elle
> est inactive : livrer ce module avec elle sous Windows comme sous Linux.

> **Pour les corrections du rapport, livrez aussi `serveur/regles_calendrier.py`,
> `serveur/regles_comptage.py` et `serveur/resume_rapport.py` avec les scripts serveur
> modifiés.** Ces modules sont nécessaires au calendrier, au calcul et au classement.
> L'installeur Windows copie le lot complet et vérifie leur présence. Ne remplacez
> pas seulement `calendrier.py`, `api_admin.py` ou le script du rapport.

**Calcul et classement :** livrez `rapport.py`, `regles_comptage.py`,
`resume_rapport.py` et `envoyer_rapport.py` ensemble (`envoyer-rapport.sh` aussi sous Linux, parcours toujours non testé).
Pour un appel manuel, `rapport.py --csv <fichier.csv> --resume-json` produit à côté
`<fichier>.resume.json`. Un simple export tableur n'en a pas besoin.

**Sous Windows**, privilégiez l'assistant et une copie préparée depuis une
version publiée. Pour le parcours manuel, refaites la copie du site (`3 - Produire la copie du site.bat`,
depuis le projet à jour), puis lancez `4 - Installer le collecteur.bat` **depuis
la copie**. L'installeur recopie tout le code, garde `chronos.env` et laisse
suspendue une tâche qu'on avait suspendue. Il conserve les réglages de
`%ProgramData%\Chronos\chronos.env`, propose de changer le jeton des postes s'il
diffère de celui de la copie, et crée une clé d'export privée si elle manque ou
est invalide. Une clé d'export valide est conservée. Un réglage se change dans ce
fichier, en administrateur.

> ⚠️ **Deux précautions avant de mettre à jour un site déjà en service.** Elles
> concernent un site installé avant l'arrivée de la preuve d'envoi (`.envoye`) et
> du contrôle de la base.

**1. Le rapport du mois écoulé ne doit pas repartir.** Chaque matin, le rapport
mensuel reprend le mois précédent tant qu'il ne trouve pas sa preuve d'envoi
(chapitre 13). Une version antérieure n'en laissait pas : au premier matin après
la mise à jour, le rapport du mois écoulé **repart par courriel**, hiérarchie
comprise. Pour l'éviter, **avant** la mise à jour :

Vérifiez d'abord dans `%ProgramData%\Chronos\rapports\rapport.log` que ce rapport
est bien parti : une ligne `courriel remis a …` à la date de l'envoi. Sans cette
ligne, ne faites rien : le renvoi est alors justement ce qu'il faut.

Créez ensuite la preuve, dans une console PowerShell d'administrateur :

```powershell
$mois = '2026-10'    # le mois écoulé, déjà envoyé
[IO.File]::WriteAllText("$env:ProgramData\Chronos\rapports\occupation-mois-$mois.envoye", "mois-$mois`n", [Text.Encoding]::ASCII)
```

Après la mise à jour, contrôlez sans rien envoyer ni déposer :

```powershell
C:\Chronos\python\python.exe C:\Chronos\app\envoyer_rapport.py --sans-depot --sans-envoi
```

Réponse attendue : « mois ecoule deja traite : rien a faire ». Toute autre réponse
veut dire que la preuve n'est pas reconnue : le rapport repartira au matin suivant.

**2. La base doit être reconnue par le nouveau code.** Le collecteur, le rapport et
la sauvegarde refusent désormais une base dont ils ne reconnaissent pas la
structure (annexe D). Un refus après la mise à jour arrêterait la collecte.
Vérifiez-le **avant**, sur une copie, jamais sur la base en service :

Prenez la sauvegarde la plus récente (21.5) et extrayez-en `occupation.sqlite` sur
le poste de travail. Puis, depuis la copie du site préparée pour la mise à jour,
avec Python 3.13 :

```powershell
python -c "import sys; sys.path.insert(0, 'serveur'); import schema_base; schema_base.ouvrir_lecture(sys.argv[1]).close(); print('base reconnue')" D:\essai\occupation.sqlite
```

« base reconnue » : la mise à jour peut avoir lieu. Une erreur `SchemaIncompatible` :
**ne mettez pas à jour**, ne changez pas le numéro de version de la base, gardez la
base et ses sauvegardes, et faites examiner la différence.

Pour aller plus loin, produisez le même rapport sur cette copie avec l'ancien code
et avec le nouveau, et comparez les deux CSV : les chiffres ne doivent pas changer.

**Contrôler le lot de code Windows.** Le vérificateur ne copie rien, n'importe
aucun module comparé et ne lit ni `site.psd1`, ni configuration, ni base, ni clé.
La référence doit être la **copie personnalisée préparée pour ce site**, conservée
séparément du code installé ; comparer aux sources génériques signalerait les
personnalisations comme des différences. Préparez cette référence avant toute
remise en état, en reprenant aussi les filtres d'export corrigés localement.

| Composant | `--composant` | Dossier cible par défaut |
|---|---|---|
| Python serveur et calendrier livré | `serveur-windows` | `C:\Chronos\app` |
| Export depuis Chronos | `export-local` | `C:\Chronos\app` |
| Export depuis le contrôleur | `export-dc` | `%ProgramData%\Chronos-export` |
| Scripts des postes | `postes` | `NETLOGON\occupation` du contrôleur choisi |

Sur une machine disposant de Python 3.13, avec des chemins adaptés :

```powershell
python outils/verifier-lot.py --composant serveur-windows --lister
python outils/verifier-lot.py --composant serveur-windows --reference C:\copies\chronos-site --cible C:\Chronos\app
```

Le code de sortie vaut **0** si le lot est identique, **1** si du code manque,
diffère ou est supplémentaire, **2** si le contrôle est impossible (référence
incomplète, lien/jonction, accès refusé, fichier modifié pendant lecture…).
`--json` fournit le résultat sans contenu ni empreintes des fichiers. Le code
supplémentaire est signalé par son nom, jamais ouvert ni supprimé : faites-le
examiner avant toute décision. Calendriers manuels : dossier de données, chapitre 7.2.

Pour une mise à jour : notez les tâches actives ; suspendez leurs déclenchements
et ceux de l'export concerné, puis arrêtez les processus concernés et attendez
leur fin. L'arrêt peut perdre un tampon non écrit (18). Sauvegardez le code,
les réglages et une copie SQLite cohérente (21.5). Remplacez le lot complet via
l'assistant ou le parcours manuel ; contrôlez chaque composant modifié avant de
rétablir les déclenchements. Vérifiez ensuite `/sante`, l'export et un rapport
sur données connues. En cas d'échec, suspendez à nouveau, remettez le lot de code
et les réglages sauvegardés ; ne restaurez pas une ancienne base au prix des
mesures nouvelles sans décision explicite. Vérifiez avant de réactiver les tâches.

Ce premier contrôle couvre ces quatre lots, pas la console graphique, Python,
les tâches, les ACL, la configuration ni la compatibilité du schéma SQLite.
Il prouve l'égalité à la référence choisie, pas la qualité ou la provenance de
cette référence. Un résultat identique ne remplace pas la recette sur VM.

**Si vous aviez corrigé le calendrier livré** (un jour de fermeture, par exemple),
déplacez votre fichier dans le dossier `calendriers` du dossier de données
(`/var/lib/occupation/calendriers`, ou `%ProgramData%\Chronos\calendriers`), à la
place du fichier récupéré pour la même année s'il y en a un. Depuis le calendrier
automatique (7.2), un calendrier de ce dossier passe avant celui du code : votre
correction, laissée dans le code, serait ignorée sans un mot. Un calendrier présent
dans ce dossier n'est jamais récupéré de nouveau : votre fichier y reste.

### Migration de la clé d'export sur une installation existante

Cette migration concerne les deux parcours. Elle ne met rien à jour sur les postes :
leur jeton et les battements ne changent pas. Il n'y a pas de période pendant laquelle
`/mapping` accepterait encore leur jeton.

1. Sauvegardez le code et la configuration en service. Désactivez temporairement
   la tâche d'export concernée : `Chronos - export AD` sur le serveur de l'assistant,
   ou `Occupation - export AD` sur le contrôleur ; attendez la fin d'un export déjà
   lancé. Effectuez la migration avant l'export nocturne suivant.
2. **Parcours assistant** : relancez la nouvelle copie de l'assistant (« Mettre à
   jour »). L'installeur crée `OCC_TOKEN_MAPPING` s'il manque, conserve une clé valide,
   met à jour le collecteur, et l'assistant copie ensemble `export-salles-local.ps1`
   et `cle-export.ps1`. Il réenregistre puis lance la tâche d'export avec ce nouveau
   lot pour la vérifier. Une reprise de sauvegarde réinitialise aussi la clé avant
   de relancer le collecteur. Le code et la configuration doivent venir du même lot.
3. **Parcours contrôleur et lanceurs** : relancez l'installeur du collecteur depuis
   la nouvelle copie du site. Sur le contrôleur, préparez la clé avec l'outil de
   8.4 avec `-InstallerScripts`, puis remplacez l'action de la tâche existante pour viser `occupation-export.ps1` dans ce
   dossier privé (conservez son nom et sa planification).
   Conservez le `BaseDN`, l'URL et le filtre de votre ancien script, mais pas son
   ancien argument `-Token`. Ne recopiez jamais la clé dans un script public.
4. L'installeur refuse de créer la clé si la configuration ou son dossier sont
   accessibles à des comptes étrangers : SYSTEM et Administrateurs ont le contrôle
   total ; le compte local du rapport peut garder sa lecture. Un ancien droit
   explicite trop large doit être corrigé par l'administrateur avant de reprendre,
   sans retirer l'accès du compte du rapport à sa base et à ses réglages.
5. Le collecteur doit être relancé après tout changement de clé (l'installeur le
   fait). Sur le contrôleur, lancer `& "$env:ProgramData\Chronos-export\occupation-export.ps1"` ; avec
   l'assistant, vérifier le résultat de son essai d'export et `export-salles.log`.
   Vérifiez un résultat réussi, un nombre de postes cohérent et l'absence de
   `403`/`503`, puis réactivez la tâche si elle est encore suspendue. Une clé de test ou un refus
   d'authentification ne doit jamais remplacer le mapping en service.

À l'étape 3, sur le contrôleur, cette commande remplace uniquement l'action de
la tâche existante, en conservant son compte et sa planification :

```powershell
$dossierExport = Join-Path $env:ProgramData 'Chronos-export'
$a = New-ScheduledTaskAction -Execute 'powershell.exe' `
     -Argument ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}"' -f (Join-Path $dossierExport 'occupation-export.ps1'))
Set-ScheduledTask -TaskName 'Occupation - export AD' -Action $a | Out-Null
```

Si un export est refusé pendant cette opération, le dernier mapping sauvegardé reste
utilisé et les battements continuent. Un export manqué peut toutefois laisser
l'inventaire du jour incomplet : terminez et vérifiez l'export dans la même journée.
En cas d'échec, gardez l'export suspendu et terminez la correction de clé. Un retour
au lot précédent exige de restaurer ensemble code, scripts et configuration ; il
réintroduit l'acceptation du jeton des postes sur `/mapping` et doit rester une
décision explicite de l'administrateur.

### 21.10 Repérer les postes muets

Le collecteur retient, pour chaque poste des salles mesurées, le **dernier jour où
il a émis**, même en veille : une seule date par poste, écrasée chaque jour.
`postes.py` en tire les postes muets. Le silence se compte en **jours de classe** :
un week-end ou des vacances ne font pas de faux muets.

```bash
python3 /opt/occupation/postes.py              # muets depuis 3 jours de classe ou plus
python3 /opt/occupation/postes.py --muets 10
python3 /opt/occupation/postes.py --tous
```

Sous Windows, la console Chronos les montre, page **Postes**, avec un seuil réglable
et un export CSV, par poste ou par salle ; la page État signale une salle où aucune
session n'a jamais été vue. En ligne de commande :
`C:\Chronos\python\python.exe C:\Chronos\app\postes.py`.

Un poste émet pendant une session où la GPO utilisateur du domaine est appliquée.
Une ouverture avec un compte local ne déclenche pas ce déploiement (chapitre 10).
Le compteur « Signaux mémorisés » de la page État contient les postes dont le
collecteur conserve un battement en mémoire, parfois après la fin de la session.
Consultez « Salles en direct » pour l'état courant. Un poste muet est d'abord un poste
**que personne n'utilise** ; sinon, il est éteint, débranché, sorti de la salle, ou
ne reçoit pas la GPO. L'inutilisation n'est pas une panne : c'est ce que Chronos
mesure.

Une **salle où aucune session n'a jamais été vue** est inutilisée depuis la mise en
service, ou sa GPO n'est pas liée à son unité (10.4). Pour trancher, ouvrez une
session sur un de ses postes, puis `schtasks /query /tn OccupationHeartbeat` :
une tâche absente signale une GPO qui ne s'applique pas.

Le dernier signal n'est suivi que depuis la mise à jour qui l'a apporté : avant,
seule l'utilisation était enregistrée, et elle sert de repli.

---

## 22. Chaque année : le nouveau calendrier

**Avec le calendrier automatique (7.2)**, il n'y a rien à faire : vérifiez seulement,
avant la rentrée, que le fichier de la nouvelle année est dans le dossier
`calendriers` du dossier de données. Sous Windows, la veille vous le rappelle à partir
du 15 août s'il manque.

**Sans lui**, en juin ou juillet, dès la publication des dates officielles :

```bash
cd /opt/occupation
sudo python3 maj-calendrier.py --annee 2027-2028 --academie Dijon \
     --zone "Zone A" --rentree 2027-09-01
python3 calendrier.py --calendrier calendrier-zone-a-2027-2028.json --detail
```

Laissez l'ancien fichier en place : il reste nécessaire pour éditer un rapport
sur l'année écoulée. Le rapport choisit celui de sa période, pas celui de sa date
d'édition.

Sans calendrier de l'année demandée, le rapport refuse de calculer avec celui
d'une autre année. Vérifiez le nouveau fichier avant la rentrée et consultez
`calendrier.log` si la récupération automatique a échoué.

---

## 23. Dépannage

### Aucun poste n'émet

Commencez **toujours** par le poste témoin (chapitre 10.5) : trois commandes
départagent tous les cas.

| Constat | Cause | Solution |
|---|---|---|
| à l'ouverture de session, fenêtre « Windows Script Host » sur `lanceur.vbs` (erreur `FFFFFFFF`), et PowerShell ne s'ouvre pas | une stratégie interdit `powershell.exe` à ce poste ou à ce compte : souvent **une seule salle** reste à 0 % | dans la session, `reg query HKCU\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer\DisallowRun` liste les programmes interdits ; retirer `powershell.exe` de la GPO (10.4), puis rouvrir la session |
| `chronos` absente de `gpresult /r /scope user` | GPO non liée à l'OU du compte, héritage bloqué, filtrage de sécurité | lier la GPO, vérifier l'héritage (10.4) ; « Utilisateurs authentifiés » doit avoir le droit *Appliquer* |
| `gpresult` testé dans une invite administrateur | on regarde le mauvais compte | invite normale, `whoami` (10.5) |
| `chronos` présente, tâche **introuvable** | préférence non traitée : CLSID faux, déclaration d'extension incomplète, versions désalignées | recréer la GPO à la console (10.2) ou avec le script du projet (10.3) |
| tâche présente, `Test-NetConnection` **False** | le réseau bloque le TCP 8080 | carte sur le VLAN des postes (chap. 5) ou règle de pare-feu |
| tâche présente, réseau OK, rien n'arrive | jeton différent entre `heartbeat.ps1` et `/etc/occupation.env` | comparer ; tester avec `curl` (6.5) : `403` = jeton refusé |
| même chose | `lanceur.vbs` : chemin UNC à une seule barre, ou fins de ligne Unix | chapitre 10.1 |
| postes comptés « hors périmètre » | le poste émet mais n'est pas dans la liste : conteneur `Computers`, OU exclue par le filtre | ranger le poste dans une OU de salle, revoir le filtre |

### Le collecteur et l'annuaire

| Constat | Cause | Solution |
|---|---|---|
| `postes_mappes : 0` | l'export n'a jamais tourné ou échoue | `Get-ScheduledTaskInfo`, `%ProgramData%\Chronos-export\occupation-export.log` ; la machine qui exporte joint-elle le port 8080 ? |
| export en `403` | clé d’export différente | vérifier la clé privée `OCC_TOKEN_MAPPING` du collecteur et refaire la saisie avec `preparer-cle-export.ps1` sur le contrôleur ; ne pas reprendre le jeton des postes |
| export en `503` (`mapping_inactif`) | clé d’export absente, invalide ou identique au jeton des postes | terminer la migration (21.9) et relancer le collecteur ; l’ancien mapping reste chargé |
| aucune salle retenue | filtre inadapté | `verifier-ou.ps1 -SalleRegex '^(.+)$'` (8.1) |
| le service ne démarre pas | fichier de configuration, fins de ligne | `sudo journalctl -u occupation-collecteur -n 30` |

### Les rapports

| Constat | Cause | Solution |
|---|---|---|
| « 0 h d'usage » | aucun battement enregistré | voir « Aucun poste n'émet » |
| « Aucun poste sur la période » | période hors collecte ou hors année scolaire | vérifier `--du` / `--au` et le calendrier |
| « Calendrier ou période invalide » | calendrier de l'année absent ou incorrect, ou demande sur deux années scolaires | fournir le calendrier de la période et demander un rapport par année (août–juillet) |
| taux anormalement bas au début | jours sans collecte comptés | chapitre 21.6 |
| pas de PDF | WeasyPrint absent de `/opt/occupation/venv` | chapitre 11 |
| `bad interpreter: /bin/bash^M` | script shell avec des fins de ligne Windows | `sudo sed -i 's/\r$//' /opt/occupation/*.sh` |

### Le courriel

| Constat | Cause | Solution |
|---|---|---|
| `Domain not found` | domaine d'expéditeur inexistant | chapitre 12.2 |
| `Greylisted` | premier envoi, normal | patienter, `sudo postqueue -f` |
| message resté en file vers `root@…` | alerte sans destinataire explicite | toujours renseigner `OCC_MAIL` ; `sudo postsuper -d ALL` pour purger |
| rien dans `/var/log/mail.log` | normal sous Debian 13 | `journalctl -t postfix/smtp` |
| courriel introuvable | filtre anti-spam | regarder dans les indésirables, ajouter l'expéditeur aux contacts |

### La veille

| Constat | Cause | Solution |
|---|---|---|
| alertes pendant les vacances | calendrier de l'année absent ou faux | chapitre 22 |
| alerte « VM non démarrée » hors Proxmox | ancienne version du script | version du projet : le contrôle `qm` est ignoré hors Proxmox |

### Le raccourci

| Constat | Cause | Solution |
|---|---|---|
| « Clé SSH introuvable » | nom ou emplacement de la clé | paramètre `-Cle`, ou `CleSsh` de `site.psd1` |
| `Host key verification failed` | première connexion jamais faite | chapitre 15.1 |
| la commande attend un mot de passe | `sudo` exige un mot de passe | `NOPASSWD` (chapitre 4.2) |
| « Script introuvable » | ligne `PROJET` du `.bat` | chapitre 15.2 |

---

## 24. Sécurité et vie privée

- **Aucune donnée nominative** n'est collectée : nom du poste, secondes
  d'inactivité, verrouillage, plein écran oui ou non. Ni compte, ni adresse IP,
  ni application.
  Si vos plannings de salle permettent de relier un poste à une personne à une
  heure donnée, informez-en votre délégué à la protection des données.
- **Le dernier signal** de chaque poste, le dernier jour où il a émis, est gardé :
  une date par poste, écrasée chaque jour. Ce n'est pas un journal des connexions ;
  il sert à repérer les postes muets (21.10).
- **Le jeton n'est pas un secret** : il est lisible dans SYSVOL par tout
  utilisateur du domaine. Il filtre les requêtes parasites, rien de plus.
- **L'export de l'annuaire a une clé privée distincte**, `OCC_TOKEN_MAPPING`
  (24 à 128 caractères : lettres, chiffres, `-`, `_`). L'installation Windows la
  crée avec le générateur cryptographique et la conserve ensuite dans
  `chronos.env`. L'export local de l'assistant la lit à cet endroit ; l'export
  depuis le contrôleur la lit dans son fichier privé (8.4). Aucune de ces clés
  n'entre dans la copie distribuée aux postes. Le compte local du rapport conserve
  sa lecture de `chronos.env`, nécessaire à ses réglages ; ce compte fait donc
  partie des comptes de confiance sur le collecteur.
  `/mapping` ne se replie jamais sur le jeton des postes. Sans clé valide, il
  refuse les envois ; l'ancien mapping sur disque et les battements continuent.
  Le transport reste HTTP : la clé circule dans `X-Token`, sans chiffrement ni
  protection contre le rejeu. Réserver ce flux au réseau d'administration ou à
  la boucle locale ; la séparation des clés ne remplace pas le filtrage réseau.
- **La vraie protection est le réseau.** Le port 8080 ne doit être joignable que
  depuis le réseau des postes et celui de la seconde carte (réseau d'administration, ou
  VLAN des serveurs). `GET /occupation` et `GET /sante` répondent **sans
  authentification** : toute machine qui joint ce port lit l'état des salles.
  Limitez donc par pare-feu les réseaux autorisés à le joindre.
- **L'API d'administration n'utilise jamais le jeton des postes** (annexe B). Elle
  demande sa propre clé, `OCC_TOKEN_ADMIN`, d'au moins 24 caractères, qui n'est
  écrite que dans `chronos.env` (jamais dans NETLOGON) ; elle n'accepte que les
  adresses de `OCC_ADMIN_IPS` ; chaque requête est signée avec cette clé, qui ne
  circule donc pas, et ne sert qu'une fois (nonce) dans une fenêtre de deux
  minutes. Sans ces deux réglages, elle n'existe pas : les routes `/admin/`
  répondent comme n'importe quel chemin inconnu. Les noms de fichiers sont
  validés un à un : aucun chemin libre.
- **Une clé d'administration distincte par site** est recommandée. Chaque serveur
  Chronos ne connaît que la sienne : qui lit `chronos.env` sur une VM (un
  administrateur de cette machine) n'apprend alors que la clé de ce site. Si votre
  console n'accepte qu'une clé pour tous, la même valeur peut être saisie partout,
  mais une seule machine compromise la révèle pour tous les sites. La clé ne suffit
  pas à elle seule : un serveur Chronos ne répond à cette API qu'aux adresses de
  `OCC_ADMIN_IPS`. Ce qu'elle ouvre se limite à demander un rapport, lire les
  rapports et supprimer ceux produits à la demande. Pour la changer, la remplacer
  dans la console puis relancer l'assistant (« Mettre à jour ») de ce Chronos.
- **Le collecteur** tourne sous un utilisateur éphémère sans privilège, avec un
  système de fichiers en lecture seule hormis son dossier de données, et 128 Mo de
  mémoire au maximum.
- **Postfix n'écoute qu'en local** (`loopback-only`) : le serveur ne peut pas
  servir de relais de courriel.
- **Le compte `svc-chronos`** n'a aucun privilège : il n'écrit que dans le dossier
  des rapports.
- **Le mot de passe du compte de service** vit dans un fichier en mode 600 sur le
  serveur, lisible par root seulement.

---

<div style="break-before: page"></div>

## 25. Désinstaller

**Assistant Windows :** relancez Chronos-Setup et choisissez « Désinstaller ».
Par défaut, le serveur seul est retiré : GPO, liaisons et NETLOGON restent en
place, sans consultation du domaine par l'action de retrait. Les postes continuent
de tenter leurs envois pendant l'arrêt. Cochez « Retirer aussi le déploiement des
postes » pour demander également le retrait de la GPO et du script NETLOGON,
avec un compte qui administre le domaine. La conservation des mesures et réglages
reste un choix séparé ; ils sont conservés par défaut.

**Parcours manuel historique :**

Dans l'ordre inverse de l'installation :

1. **La GPO** : supprimez le lien, puis la GPO `chronos`. Au rafraîchissement
   suivant, la tâche disparaît des postes, grâce à l'option « Supprimer cet
   élément lorsqu'il n'est plus appliqué » (10.2).

    Une GPO créée sans cette option laisserait la tâche en place. Dans ce cas,
    passez d'abord l'action de la tâche à **Supprimer**, attendez que les postes
    l'aient appliquée (un redémarrage, ou 90 minutes), et seulement ensuite
    supprimez la GPO.

2. **SYSVOL** : supprimez `\\<domaine>\NETLOGON\occupation`.
3. **Le contrôleur de domaine** : `Unregister-ScheduledTask 'Occupation - export AD'`,
   supprimez les scripts d'export et la clé dans `%ProgramData%\Chronos-export`
   (ainsi que les éventuelles anciennes copies dans `C:\Scripts`), le partage
   `Rapports-Occupation$`, le dossier et le compte `svc-chronos`, l'enregistrement
   DNS `chronos`.
4. **L'hyperviseur** : `/etc/cron.d/veille-chronos` et `/root/veille-chronos.sh`.
5. **Le serveur** : après avoir sauvegardé la base si vous voulez garder
   l'historique, supprimez la VM.

---

# Annexes

## A. Les fichiers du projet

| Fichier | Où il va | Rôle |
|---|---|---|
| `TUTORIEL.md` | — | ce guide |
| `site.exemple.psd1` | — | fiche de site à copier en `site.psd1` |
| `personnaliser.ps1` | — | produit la copie adaptée à votre site |
| `rapport.ps1` | poste d'administration | rapport à la demande |
| `Rapport occupation salles.bat` | Bureau du poste d'administration | raccourci |
| `poste/heartbeat.ps1` | `NETLOGON\occupation` | battement toutes les 5 minutes |
| `poste/lanceur.vbs` | `NETLOGON\occupation` | lance le battement sans fenêtre |
| `ad/verifier-ou.ps1` | contrôleur de domaine | relevé des OU, lecture seule |
| `ad/export-salles.ps1` | `%ProgramData%\Chronos-export` | construit et envoie la liste poste → salle |
| `ad/occupation-export.ps1` | `%ProgramData%\Chronos-export` | porte les paramètres de l'export, sans clé ; appelé par la tâche |
| `ad/cle-export.ps1` | `%ProgramData%\Chronos-export` pour l’export du contrôleur ; dossier du collecteur pour l’export local | validation de la clé et des droits du fichier privé |
| `ad/creer-gpo-chronos.ps1` | contrôleur de domaine | crée la GPO par script |
| `ad/dns-chronos.ps1` | contrôleur de domaine | enregistrement DNS du collecteur |
| `ad/winrm_run.py`, `ad/winrm_push.py` | serveur Linux (facultatif) | administrer le contrôleur de domaine à distance par WinRM ; non nécessaires à l'installation |
| `serveur/collecteur.py` | `/opt/occupation` | le service |
| `serveur/api_admin.py` | `/opt/occupation` | l'API d'administration : demander un rapport, consulter les rapports (annexe B) ; inactive sans `OCC_TOKEN_ADMIN` |
| `serveur/configuration.py` | `/opt/occupation` | lecture des réglages, importée par le collecteur, le calendrier et les rapports |
| `serveur/protocole_rapport.py` | `/opt/occupation` ; `C:\Chronos\app` sous Windows | réservation et suivi corrélé des rapports à la demande ; chargé par l'API et le consommateur |
| `serveur/journal.py` | `/opt/occupation` | écriture de la base |
| `serveur/schema_base.py` | `/opt/occupation` | contrat et version de la structure SQLite ; à livrer avec les lecteurs et le journal |
| `serveur/calendrier.py` | `/opt/occupation` | lecteur et choix des calendriers ; contrôle de la période |
| `serveur/regles_calendrier.py` | `/opt/occupation` | règle commune du jour de classe et de l'année scolaire, sans accès à un fichier |
| `serveur/regles_comptage.py` | `/opt/occupation` | jours applicables et activité retenue, sans configuration ni base |
| `serveur/resume_rapport.py` | `/opt/occupation` | publication et lecture du résumé exact, présentation commune du classement |
| `serveur/maj-calendrier.py` | `/opt/occupation` | génère le calendrier officiel ; `--auto` chaque semaine (7.2) |
| `serveur/calendrier-*.json` | `/opt/occupation` | calendrier d'une année |
| `serveur/rapport.py` | `/opt/occupation` | rapport HTML et CSV |
| `serveur/postes.py` | `/opt/occupation` | les postes muets (21.10) |
| `serveur/sauvegarde.py` | `/opt/occupation` | sauvegarde et restauration de la base (21.5) |
| `serveur/rapport-pdf.sh` | `/opt/occupation` | ajoute le PDF |
| `serveur/envoyer-rapport.sh` | `/opt/occupation` | rapport mensuel, courriel, partage |
| `serveur/veille-collecteur.sh` | `/opt/occupation` | veille interne |
| `serveur/veille-chronos.sh` | hyperviseur, `/root` | veille externe |
| `serveur/occupation-collecteur.service` | `/etc/systemd/system` | définition du service |
| `serveur/occupation.env.exemple` | `/etc/occupation.env` | configuration |
| `zabbix/template-occupation-salles.yaml` | Zabbix | modèle de supervision (facultatif) |
| `exemple/` | — | rapports de démonstration |

## B. L'interface du collecteur

| Requête | Jeton | Rôle |
|---|---|---|
| `GET /sante` | non | HTTP 200 : `{"statut":"ok","journal":"ok","postes_mappes":159,"battements":120}` ; HTTP 503 si l'écriture SQLite est en panne (18) |
| `GET /occupation` | non | état temps réel par salle et global |
| `POST /occupation` | `OCC_TOKEN` | un battement : `{"poste":"PC-01","idle":42,"locked":false}` |
| `POST /mapping` | `OCC_TOKEN_MAPPING` | la liste : `{"PC-01":"S304","PC-02":"S304"}` |

Pour un battement, une valeur `idle` dont la conversion numérique déborde
(par exemple `1e309`) reçoit `400` avec `{"erreur":"idle"}`. Ce battement
ne modifie ni l'état du poste ni son journal d'utilisation ; le refus ne produit
pas de trace d'exception contenant l'adresse IP du client.

Le jeton propre à la route passe dans l'en-tête `X-Token`. Réponse `403` s'il
est faux. `/mapping` répond `503` (`mapping_inactif`) si sa clé est absente,
invalide ou identique au jeton des postes. Les routes `/admin/` restent séparées.

Pour `POST /occupation` et `POST /mapping`, le collecteur lit le corps annoncé
avant de répondre à un refus de clé : cela évite qu'un client Windows reçoive
une coupure à la place du `403` ou du `503`. La lecture est limitée à 1 024 octets
pour un battement, 4 000 000 pour un export et 30 secondes au total. Un corps trop
grand reçoit `413`, un corps incomplet ou un cadrage invalide `400`, et une lecture
qui dépasse le délai `408` ; la connexion est alors fermée. Le transfert par
morceaux HTTP (`Transfer-Encoding`) n'est pas accepté sur ces deux routes.

### L'API d'administration (`/admin/...`)

Réservée à un outil d'administration. **Inactive** (les chemins répondent `404`)
tant que `OCC_TOKEN_ADMIN` (24 caractères au moins) et `OCC_ADMIN_IPS` ne sont pas
réglés. Elle n'accepte **jamais** le jeton des postes.

| Requête | Rôle |
|---|---|
| `POST /admin/rapport` | `{"du":"2026-09-01","au":"2026-09-30","envoyer":false}` : réserve la demande et lance la production (`202`, avec son `id`), ou `409` si une demande reste réservée, `412` si la tâche « Chronos - rapport a la demande » est absente, `422` si les dates sont invalides ou couvrent deux années scolaires. `envoyer` : courriel aux seuls destinataires du site. Windows seulement (`501` ailleurs) |
| `GET /admin/rapport/etat` | `{"etat":"aucune"}`, `en_cours`, `termine` (avec `id`, `code`, `fichiers`, `message`) ou `expire` (attente dépassée ou suivi incertain, réservation conservée) |
| `GET /admin/rapport/etat?id=IDENTIFIANT` | suivi du seul identifiant renvoyé par le `202` de la demande, même si une autre demande a commencé ; inclure la requête complète avec `?id=...` dans la signature |
| `GET /admin/rapports` | les rapports présents sur la machine (`nom`, `type` : mois, cumul ou demande, `ext`, `taille`, `modifie`), du plus récent au plus ancien, et l'état de la dernière demande |
| `GET /admin/rapports/<nom>` | le PDF ou le CSV ; le nom doit être exactement celui d'un rapport de Chronos |
| `POST /admin/rapports/<nom>/supprimer` | supprime UN fichier (PDF ou CSV) d'un rapport **produit à la demande** (`occupation-demande-…`) : `200`, ou `404` s'il n'existe plus, `403` pour tout autre rapport (les rapports mensuels et les cumuls ne sont jamais supprimés par cette route), `409` pendant qu'une demande s'enregistre ou se produit (`en_cours`) **ou quand on ne sait pas si la dernière est finie** (`incertain` : demande expirée, résultat illisible ; la tâche peut durer plus longtemps, et le fichier reste jusqu'à la libération décrite plus haut), `500` si le compte du collecteur n'a pas le droit d'écrire et de supprimer dans le dossier des rapports. Le contrôle et la suppression se font sous les verrous des demandes, communs à la console et à l'API. Corps vide. `GET /admin/rapports` annonce `"suppression": true` quand le collecteur sait le faire : une console plus ancienne que ce collecteur n'a rien à changer, et un collecteur plus ancien que la console ne la propose pas |

**Signature.** Chaque requête porte trois en-têtes : `X-Time` (secondes depuis
1970, à deux minutes près de l'heure du serveur), `X-Nonce` (8 à 64 lettres ou
chiffres, unique) et `X-Signature`, le HMAC-SHA256 en hexadécimal du jeton sur le
texte `MÉTHODE`, saut de ligne, chemin, saut de ligne, `X-Time`, saut de ligne,
`X-Nonce`, saut de ligne, SHA-256 du corps en hexadécimal (corps vide pour un
`GET`). Le jeton ne circule jamais. Réponses de refus, toutes en `403` :
`adresse` (hors `OCC_ADMIN_IPS`), `signature`, `horloge` (avec `heure_serveur`),
`rejeu` (nonce déjà vu).

```python
import hashlib, hmac, http.client, secrets, time

def appeler(hote, port, jeton, methode, chemin, corps=b""):
    t, n = str(int(time.time())), secrets.token_hex(12)
    texte = "\n".join((methode, chemin, t, n, hashlib.sha256(corps).hexdigest()))
    sig = hmac.new(jeton.encode(), texte.encode(), hashlib.sha256).hexdigest()
    en_tetes = {"X-Time": t, "X-Nonce": n, "X-Signature": sig}
    c = http.client.HTTPConnection(hote, port, timeout=10)
    c.request(methode, chemin, body=corps or None, headers=en_tetes)
    return c.getresponse()
```

`outils/essai-api-admin.py` essaie tout cela contre le vrai collecteur, sans la
production : `python outils/essai-api-admin.py`.

Extrait de `GET /occupation` :

```json
{
  "maj": "2026-11-03T08:25:00+00:00",
  "salles": [
    {"salle": "Salle 201", "total": 18, "actifs": 4, "veille": 0,
     "hors_session": 14, "taux": 22.2}
  ],
  "global": {"salles": 9, "total": 159, "actifs": 12, "veille": 0,
             "hors_session": 147, "taux": 7.5},
  "hors_perimetre": 0,
  "hors_perimetre_actifs": 0
}
```

Ici, le taux est **instantané** : la part des postes actifs à cet instant. Il n'a
rien à voir avec le taux d'occupation du rapport, qui porte sur la durée.

## C. Le CSV

Séparateur `;`, décimales à la virgule, encodage UTF-8 avec BOM : il s'ouvre
directement dans Excel.

| Colonne | Contenu |
|---|---|
| `salle` | salle du poste |
| `poste` | nom du poste |
| `jours_utilises` | journées d'utilisation (heures ÷ 8) |
| `jours_applicables` | jours de classe où le poste était inscrit ou présumé inscrit sans inventaire |
| `heures` | heures d'utilisation |
| `taux_pct` | taux d'occupation |
| `jours_avec_activite` | jours avec au moins un créneau actif |
| `arrivee` | premier jour dans l'annuaire |
| `depart` | dernier jour, si le poste a été retiré |
| `jours_hors_annuaire` | jours d'absence de l'annuaire, non décomptés |
| `heures_hors_calendrier` | activité un jour sans classe |
| `jours_sans_inventaire` | jours applicables présumés, sans inventaire disponible |
| `heures_hors_annuaire` | activité sur les jours non applicables, exclue du taux (deux décimales) |

Les deux dernières colonnes sont ajoutées en fin de CSV ; les noms et l'ordre des
colonnes précédentes sont conservés. Les lecteurs personnalisés doivent choisir
les colonnes par leur nom. Les taux et heures d'utilisation excluent l'activité
hors annuaire ; la base reste intacte.
Un poste sans aucun jour applicable mais avec une activité hors annuaire reste
visible pour examen : son taux est « n. c. » (non calculable), et `taux_pct` est
vide dans le CSV. Une salle sans potentiel suit la même convention dans le rapport.

## D. La base de données

`/var/lib/occupation/occupation.sqlite`, ou la base du dossier de données Windows :

| Table | Une ligne par | Contenu |
|---|---|---|
| `presence` | jour × poste × salle | minutes d'activité |
| `inventaire` | jour × poste | le poste figurait dans l'export de ce jour |
| `parc` | poste | salle actuelle, premier et dernier jour vu, présent ou retiré |
| `signal` | poste | dernier jour où le poste a émis, quel que soit son état |
| `plein_ecran_debut` | premier jour | début de la règle de comptage du plein écran |
| `dernier_creneau` | poste | dernier créneau validé, remplacé avec les minutes ; pas d'historique des créneaux |

La date de début de la collecte est le premier jour de la table `inventaire`.

**Version de structure.** `serveur/schema_base.py` centralise le contrat SQLite.
La version courante est 1 (`PRAGMA user_version`). Une ancienne base non numérotée
(0) reste acceptée si sa structure est reconnue : `parc` et `presence` sont
obligatoires, les autres tables connues peuvent manquer. Au démarrage, le
collecteur complète ces tables comme auparavant et inscrit 1, dans une seule
transaction, sans réécrire les mesures. Une base déjà numérotée doit être complète.

Rapports, liste des postes et sauvegardes ouvrent la base en lecture seule et ne
la numérotent pas ; les sauvegardes conservent sa version. Une structure modifiée
ou une version inconnue est refusée. Livrez le nouveau module avec tout le lot
serveur (21.9). Ce contrôle ne rend pas un ancien code compatible avec une future
base : avant un retour de version, vérifier la compatibilité et conserver une
sauvegarde cohérente. Aucune conversion destructive n'est prévue.

<div style="break-before: page"></div>

## E. Les paramètres

**`/etc/occupation.env`**, ou sous Windows **`%ProgramData%\Chronos\chronos.env`**

Sous Linux, systemd charge ce fichier au démarrage du service. Sous Windows, aucune tâche planifiée ne sait lire un fichier d'environnement : c'est le collecteur qui le lit lui-même, au même format. Une variable déjà présente dans l'environnement l'emporte toujours sur le fichier.

Sous Windows, ce fichier n'est pas à écrire à la main : son modèle, `serveur/chronos.env.exemple`, reçoit les valeurs du site dans la copie produite à l'étape 3, et `4 - Installer le collecteur.bat` le pose s'il manque. S'il existe déjà, il est conservé, sauf le jeton : si la fiche a été refaite, l'installeur propose de reprendre celui de la copie, que recevront les postes. Ne pas partir de `occupation.env.exemple` : ses chemins Linux remplaceraient ceux de Windows.

| Paramètre | Défaut | Rôle |
|---|---|---|
| `OCC_CONFIG` | Windows : `%ProgramData%\Chronos\chronos.env` ; Linux : aucun | fichier de configuration à lire. S'il désigne un fichier absent, le collecteur refuse de démarrer plutôt que de retomber sur ses valeurs par défaut |
| `OCC_BIND` | `0.0.0.0` | adresse d'écoute |
| `OCC_PORT` | `8080` | port |
| `OCC_TOKEN` | — (obligatoire) | jeton attendu. Sans lui, le collecteur refuse de démarrer : aucune valeur de repli, qui deviendrait le vrai jeton dans la copie du site |
| `OCC_TOKEN_MAPPING` | vide | clé privée de l’export AD, 24 à 128 caractères (`A-Z`, `a-z`, chiffres, `-`, `_`), distincte de `OCC_TOKEN`. Créée et conservée par l’installation Windows ; sous Linux, à créer explicitement. Jamais dans NETLOGON. Sans clé valide, `/mapping` refuse tout envoi (`503`), sans empêcher les battements ni la lecture du mapping sauvegardé |
| `OCC_TOKEN_ADMIN` | vide | clé de l'API d'administration (annexe B), **distincte de `OCC_TOKEN`** et, de préférence, propre à chaque site, de 24 à 128 caractères (une clé plus courte la laisse inactive). Jamais dans NETLOGON. Posée par l'assistant (page « Console d'administration »), qui reçoit celle de la console ou en génère une de 48 caractères hexadécimaux avec le générateur cryptographique de Windows |
| `OCC_ADMIN_IPS` | vide | adresses ou réseaux autorisés à appeler l'API d'administration, séparés par des virgules (`10.20.0.30`, `10.20.0.0/24`) : celle de la console. Vide : l'API reste inactive. Posée par l'assistant, qui ouvre le port à ces seules adresses (règle « Chronos-API-Admin ») et relance le collecteur |
| `OCC_TTL` | `900` | secondes sans battement avant « hors session » |
| `OCC_IDLE_ACTIF` | `600` | secondes d'inactivité avant « en veille » |
| `OCC_VIDEO_MAX` | `10800` | secondes pendant lesquelles un plein écran sans action (vidéo, diaporama) compte encore comme actif, à partir de `OCC_IDLE_ACTIF` ; `0` désactive la règle. Le rapport écrit la durée réglée |
| `OCC_BASE` | Linux : `/var/lib/occupation/occupation.sqlite` ; Windows : `%ProgramData%\Chronos\occupation.sqlite` | la base ; vide = pas de bilan annuel |
| `OCC_MAPPING_FICHIER` | Linux : `/var/lib/occupation/mapping.json` ; Windows : `%ProgramData%\Chronos\mapping.json` | dernière liste reçue, relue au démarrage |
| `OCC_JOURNAL_TEXTE` | Windows : `%ProgramData%\Chronos\collecteur.log` ; Linux : aucun | journal de fonctionnement du collecteur, à rotation. Sous Windows, une tâche planifiée ne garde rien de ce que le programme écrit : sans ce fichier, un démarrage raté ne laisse aucune trace. Vide = pas de fichier |
| `OCC_LDAP_URL` et suivants | vide | mode alternatif où le collecteur interroge lui-même l'annuaire ; non utilisé par défaut |
| `OCC_SALLE_REGEX` | vide | filtre des OU pour le mode LDAP ; en mode export, le filtre est dans `occupation-export.ps1` |
| `OCC_MAIL_RAPPORT` | — | destinataires des rapports du site : une ou plusieurs adresses séparées par des virgules. Reçoivent aussi les alertes, sauf si `OCC_MAIL_ALERTES` est défini |
| `OCC_MAIL_EXPEDITEUR` | — | expéditeur des rapports |
| `OCC_MAIL_HIERARCHIE` | vide | destinataire commun à tous les sites, qui reçoit en plus le rapport de chaque site. Ne reçoit jamais les alertes |
| `OCC_MAIL_ALERTES` | `OCC_MAIL_RAPPORT` | destinataires des alertes de la veille, si ce ne sont pas ceux des rapports |
| `OCC_SMTP_SERVEUR` | vide | Windows : relais de messagerie facultatif. Vide = remise directe au serveur de messagerie de chaque domaine destinataire |
| `OCC_SMTP_PORT` | `25` | Windows : port du relais ou des serveurs de messagerie |
| `OCC_NOM_SITE` | vide | nom du site dans l'objet des courriels |
| `OCC_CLASSEMENT_MINI` | `5` | taille minimale d'une salle pour figurer dans le classement du courriel. `1` garde les unités d'un seul poste |
| `OCC_RAPPORTS` | Linux : `/var/lib/occupation/rapports` ; Windows : `%ProgramData%\Chronos\rapports` | dossier des rapports produits. Sous Windows, il contient aussi `rapport.log`, le journal du rapport et de la veille : c'est le seul dossier où le compte local `chronos-rapport` peut écrire. Edge refuse de démarrer sous le compte système ; le rapport tourne donc sous ce compte, créé par l'installeur avec un mot de passe aléatoire qui n'expire pas, et le dépôt sur le partage, qui demande l'identité de la machine, se fait à part sous le compte système |
| `OCC_PARTAGE` | `//<IpDc>/Rapports-Occupation$` | partage de dépôt. Sous Windows, un dossier par année scolaire (13.2) |
| `OCC_ACADEMIE` | vide | académie du calendrier scolaire, telle que la publie data.education.gouv.fr (7.2). Vide : pas de calendrier automatique |
| `OCC_PROXY` | vide | proxy de sortie de `maj-calendrier.py`, si le serveur en a besoin pour joindre data.education.gouv.fr |
| `OCC_PARTAGE_CRED` | `/etc/occupation-smb.cred` | Linux : identifiants du partage. Sous Windows, inutile : sous le compte système, c'est le compte ordinateur de la machine qui se présente au partage, il suffit de lui donner le droit d'écriture |

**Veille interne** (`veille-collecteur.sh`, par l'environnement) : `OCC_MAIL`,
`OCC_MINI_POSTES` (1), `OCC_HEURE_DEBUT` (9), `OCC_HEURE_FIN` (16), `OCC_URL`.

**Veille externe** (`veille-chronos.sh`) : `CHRONOS_VMID`, `CHRONOS_IP`,
`CHRONOS_PORT`, `CHRONOS_MAIL`.

**Postes** (`heartbeat.ps1`) : `$Url`, `$Token`, `$Periode` (300 secondes).
