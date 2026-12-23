# Architecture et tests de Chronos

Le découpage suit les responsabilités : une règle reçoit des données et renvoie
un résultat ; un adaptateur parle à un fichier ou à un service ; un orchestrateur
enchaîne les opérations. Les tests d'une règle ne doivent pas demander d'installer
Chronos, d'interroger un annuaire ou d'être administrateur.

Ce document décrit l'état actuel et la direction des prochains changements. Il ne
signifie pas que tous les composants sont déjà isolés.

## Suivi des actions de l'assistant et de la console

`outils/chronos-interface.ps1` distingue la surveillance du processus de la lecture
de son compte rendu. Une lecture ratée ne termine pas l'action ; un état ou un
code de sortie inaccessible maintient la surveillance. La terminaison libère
l'état avant le callback, appelé une seule fois avec le code confirmé, même si
le compte rendu manque. Un dossier dont le journal est illisible est conservé.

`tests/test_suivi_travail.py` extrait les fonctions et le callback de minuterie
par AST, sans charger Windows Forms. Processus, minuterie, lecture, affichage et
nettoyage sont simulés. Ces essais couvrent les erreurs transitoires, la reprise,
la fin et le refus d'un second lancement ; ils ne valident pas le rendu graphique
ni une installation réelle. Le protocole des demandes de rapports entre console
et API reste un chantier distinct.

## Inventaire des sources de la copie

`outils/sources-copie.ps1` sépare la validation des noms et métadonnées des
adaptateurs Git/fichiers. Charger le module ne lit rien. Les chemins doivent être
relatifs, sans traversée, alias Windows, doublon de casse, métadonnées Git ou
fichier privé connu. Les fichiers et leurs parents doivent exister sans
lien/jonction. La sélection est validée avant suppression de l'ancienne copie,
dans `personnaliser.ps1` et `Produire-CopieAssistant`.

Dans un dépôt, la liste Git suivie prime, sans repli sur un inventaire local.
La racine Git est contrôlée ; les chemins sont décodés en UTF-8 et séparés par
NUL. Les variables Git redirigeant dépôt/index sont retirées du processus enfant,
ses erreurs remontent et ses attentes sont bornées. Le paquet ne demande pas
Git : `paquet-assistant.ps1` génère `.chronos-sources.json` depuis l'archive du
commit et le logo préparé ; il en vérifie la correspondance exacte au contenu.
Une source sans dépôt ni inventaire reconnu est refusée, jamais copiée en bloc.

Les huit tests purs des noms/métadonnées font partie des contrôles Windows et Ubuntu. Les
essais de personnalisation utilisent de petits dépôts et inventaires fictifs,
avec absence/erreur de Git, liens, chemins invalides, Unicode et conservation de
l'ancienne copie en cas de refus. L'essai du paquet extrait un vrai ZIP et produit
une copie fictive sans Git. Aucun site réel. L'inventaire ne signe pas le code et
la copie n'est pas rendue atomique après ces vérifications.

## Substitutions de la copie personnalisée

`outils/remplacements-coeur.ps1` reçoit un texte et des paires explicites ; il
renvoie le texte adapté et les occurrences par paire. Aucun fichier ni réglage
n'est lu par ce module. Les motifs sont littéraux, sensibles à la casse et
priorisés du plus long au plus court. Une seule passe sur le texte d'origine
empêche de retraiter une valeur produite ; les valeurs de sortie restent littérales.
`personnaliser.ps1` garde la lecture, les exclusions, le bilan et l'écriture avec
les BOM/fins de ligne existants ; sa comparaison finale respecte aussi la casse.

Douze essais en mémoire (`tests/essai-remplacements.ps1`) sont exécutés sous
PowerShell 5.1 et dans le job Ubuntu. Trois essais supplémentaires de copies
fictives couvrent les adresses qui se recouvrent, domaine/courriel réintroduisant
un motif, changement de casse seul avec BOM/CRLF/LF et documentation inchangée.
Le paquet exige ce module avec `personnaliser.ps1` ; aucune fiche réelle n'est lue.

## Première séparation : les réglages PowerShell

```text
assistant / installeur
    Lire-Reglages / Ecrire-Reglage : chemins et convention du parcours
        reglages-fichiers.ps1 : lecture et écriture du fichier fourni
            reglages-coeur.ps1 : chaînes et tableaux en mémoire
```

| Partie | Responsabilité | Dépendances du test |
|---|---|---|
| `outils/reglages-coeur.ps1` | convertir les lignes, préparer une modification, valider le jeton des postes et les IPv4 de fiche | PowerShell, données en mémoire |
| `outils/reglages-fichiers.ps1` | lire le chemin fourni, transmettre les lignes au cœur, écrire le résultat UTF-8 sans BOM | petits fichiers temporaires |
| `outils/chronos-fonctions.ps1` | fournir le chemin de l'assistant ; autoriser un fichier absent pendant la préparation | orchestration Windows pour le parcours complet |
| `outils/installer-collecteur.ps1` | exiger une configuration dans le parcours d'installation | recette de l'installation sur VM |

Charger les deux premiers scripts ne lit aucune configuration, n'accède ni à AD
ni au réseau et ne démarre aucune tâche. Le cœur ne dépend pas de l'adaptateur.
L'adaptateur reçoit son chemin explicitement et ne choisit pas un site dans
`ProgramData` ou l'environnement.

Les appelants gardent leurs signatures et leurs conventions. Le lecteur
PowerShell conserve la dernière valeur d'une clé répétée, sans distinguer sa
casse. La modification remplace seulement la première occurrence, ou ajoute la
clé si elle manque. Ces conventions historiques sont testées ; cette extraction
ne les aligne pas silencieusement sur le lecteur Python, qui conserve la première
valeur lors du chargement dans l'environnement. Leur harmonisation et la
publication atomique de l'adaptateur général sont des corrections distinctes.

### Lancer seulement ces tests

Windows PowerShell 5.1 :

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests/essai-reglages.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/essai-reglages-fichiers.ps1
```

PowerShell sur Linux, ou PowerShell 7 sur le poste de développement :

```powershell
pwsh -NoProfile -File tests/essai-reglages.ps1
pwsh -NoProfile -File tests/essai-reglages-fichiers.ps1
```

Les 14 cas du cœur n'utilisent aucune configuration de site. Les 5 cas de fichiers
créent un dossier temporaire qu'ils suppriment ensuite. Aucun droit administrateur,
module AD, service Chronos ou module de test supplémentaire n'est nécessaire.
Le contrôle GitHub « Coeur des reglages sans Windows » exécute ces deux essais sur
Ubuntu ; la vérification complète les exécute aussi sous Windows PowerShell 5.1.
Ce contrôle Ubuntu ne valide pas le parcours d'installation Linux de Chronos.

## Académie et publication des calendriers

Les règles pures `academie_du_calendrier` et `academie_compatible` reconnaissent
le champ structuré et la provenance des anciens JSON. Le lecteur et le producteur
automatique utilisent la même décision. Les calendriers incompatibles sont exclus ;
un fichier manuel sans académie dans le dossier de données reste accepté, tandis
que le générique du code sans académie ne masque plus un manque si elle est réglée.

`maj-calendrier.py --auto` publie sous un nom lié à l'académie, sans effacer les
anciens fichiers. Un temporaire complet est relié à la cible par `os.link`, puis
supprimé : la cible ne peut jamais être remplacée, même en cas de concurrence.
Un système sans liens physiques échoue explicitement. Les tests utilisent des
réponses fictives et des dossiers temporaires, sans requête Internet ; ils couvrent
la sélection, les anciennes provenances, les corrections, les échecs et la veille.

## Règles du calendrier isolées

`serveur/regles_calendrier.py` contient les décisions sur des dates seules :
année scolaire août–juillet, validation d'une période, jours fériés, vacances et
jour de classe borné à la rentrée et à la fin d'année. Il n'importe pas la
configuration et ne lit aucun calendrier JSON.

`serveur/calendrier.py` garde le chargement et le choix du JSON, puis délègue les
règles. Les rapports vérifient que le fichier choisi correspond bien à l'année
demandée avant de lire la base. L'API et la tâche du rapport partagent le même
refus des périodes sur deux années ; le classement des rapports utilise la même
définition de l'année scolaire.

```powershell
python -B -m unittest discover -s tests -p test_regles_calendrier.py -v
```

Ces sept cas s'exécutent sur des dates et des listes en mémoire, sans configuration
ou base. Un cas vérifie aussi le chargement du module avec la configuration et la
lecture de données interdites. Le job CI « Regles du rapport sans configuration »
les lance sous Ubuntu, avec les deux cas purs de provenance d'académie. Les tests de `test_periode_calendrier.py` vérifient ensuite
les consommateurs sur calendriers et petites bases fictifs, sans AD ni service réel.

## Décisions du comptage isolées

`serveur/regles_comptage.py` reçoit les jours de classe, l'intervalle de service,
les inscriptions connues et les jours où un inventaire existe. Il distingue les
jours applicables, les absences et les présomptions sans inventaire. Une seconde
fonction retient les minutes sur ces mêmes jours et applique le plafond, sans
masquer l'activité hors annuaire. Aucun import de configuration ou de SQLite.

```powershell
python -B -m unittest discover -s tests -p test_regles_comptage.py -v
```

Les quatorze tests purs sont aussi lancés sous Ubuntu dans le job « Regles du rapport
sans configuration », avec les sept tests du calendrier. Les tests de
`test_inventaires_rapport.py` couvrent ensuite la lecture SQLite et les sorties
HTML/CSV sur données fictives. Le stockage existant ne permet pas de certifier
l'exhaustivité des exports : la convention historique est documentée au chapitre
19.2 du tutoriel et les estimations sont visibles dans le rapport.

`creneau_deja_compte` et `regrouper_creneaux` préparent aussi les minutes d'un lot
et ses derniers marqueurs à partir d'observations explicites. Les cinq tests de
créneaux font partie de ces quatorze cas, sans SQLite ni horloge système.

`lignes_du_rapport` construit les lignes complètes dans ce même module : minutes,
potentiel, taux, présomptions, anomalies, filtrage des salles et tri. Ses arguments
nommés donnent les relevés déjà regroupés par poste/jour, les inventaires, le parc,
les jours de classe et la date d'arrêt. Le calcul ne lit aucun fichier ni aucune
horloge et ne modifie pas ces collections. `rapport.collecter` choisit la période
et lit SQLite, puis lui passe ces données ; le rendu HTML/CSV utilise les lignes
renvoyées comme auparavant.

```powershell
python -B -m unittest discover -s tests -p test_regles_rapport.py -v
```

Huit essais vérifient cette construction sans base, configuration ou services ;
ils tournent aussi dans le job Ubuntu des règles du rapport. Les essais SQLite
et HTML/CSV existants vérifient ensuite l'adaptateur. Cette extraction conserve
les règles actuelles, notamment le rattachement à la salle du parc courant et le
filtrage des salles retirées ; l'attribution historique d'un poste déplacé est une
limite connue. Aucun
changement de schéma, de format de sortie ou de parcours d'installation.

## Journal durable et transactions

`Journal.noter_activite` ne fait que mettre en mémoire les créneaux nouveaux.
L'adaptateur `ecrire` prend le verrou de la connexion, lit les derniers marqueurs
sous `BEGIN IMMEDIATE`, délègue le regroupement à la règle pure et valide minutes
et marqueurs dans une même transaction. Un échec remet les observations en attente ;
un nouvel essai ne recompte pas les créneaux déjà validés. Le même verrou sérialise
la mise à jour du parc ; la fermeture attend le fil d'écriture avant de fermer la connexion.

La table additive `dernier_creneau` contient une seule valeur technique par poste,
pas une ligne par créneau. Les totaux historiques restent inchangés. Les tests
SQLite temporaires couvrent les redémarrages, deux connexions, un export concurrent
échoué, les échecs et réessais, la copie SQLite et de vrais processus interrompus
par `os._exit`, sans installation ni service réel.

`Journal.sante` lit en mémoire le résultat des écritures, sans ouvrir de transaction.
Une erreur SQLite dégrade `/sante` (HTTP 503, `journal: erreur_ecriture`) jusqu'au
prochain commit d'un lot. Les transitions sont journalisées une seule fois, sans
message SQLite ni données des postes ; un échec final ferme la connexion et fait
remonter une erreur générique. `veille.py` reconnaît cette réponse ; les sondes HTTP
existantes détectent le code 503. Les tests utilisent SQLite verrouillé/en lecture
seule, HTTP local, un fil périodique et un sous-processus, sans envoi de courriel.

Limites : cette santé observe les écritures depuis le démarrage, sans sonde active
ni persistance de l'incident. Un journal désactivé est indiqué explicitement et
une interruption avant le commit peut perdre le tampon. Le premier passage depuis une ancienne
version exige une bascule entre deux créneaux, et un recul d'horloge ne rejoue pas
les créneaux anciens (tutoriel 18). Cette extraction ne versionne pas encore le schéma.

## Rattrapage du rapport sous Windows

`envoyer_rapport.main` distingue fichiers produits et remise complète. Le CSV ne
sert plus de preuve. La marque `.envoye` est publiée par fichier temporaire et
remplacement atomique après production complète et remise sans refus ; la marque
`.vide` reste réservée au mois sans données. Une période en erreur rend le lot
incomplet, même si l'autre période a produit des fichiers. `--sans-envoi` ne valide
pas l'envoi et `--forcer` invalide les anciennes marques avant le nouvel essai.

Les tests du parcours utilisent de vrais fichiers temporaires et le vrai composeur
de courriel, avec la production PDF, le dépôt et la remise SMTP substitués. Ils
couvrent échecs, reprises, mois vides, publication atomique et preuves invalides.
Ce n'est pas une transaction distribuée : après refus partiel ou interruption
après acceptation SMTP, un destinataire peut recevoir un doublon. Les anciens CSV
ne deviennent pas des preuves présumées. L'historique des mois d'arrêt, les envois
concurrents et la chaîne shell Linux restent hors de ce correctif.

## Résumé et classement du courriel

`rapport.py` calcule les taux de salles une fois sur les minutes exactes.
`resume_rapport.construire_resume` reprend ces taux et les métadonnées ;
`texte_classement` sélectionne et présente les salles sans calculer un nouveau
taux, sans configuration, fichier ou SMTP. Ses six tests purs sont aussi lancés
dans le job Ubuntu des règles du rapport.

Le même module contient les adaptateurs explicites de résumé : empreinte du CSV,
publication JSON atomique, lecture et validation de version/correspondance/valeurs.
Le producteur invalide l'ancien résumé avant de lancer le rapport ; le rapport
l'invalide aussi avant validation de ses arguments et le publie après ses sorties.
Le courriel Python et le lecteur embarqué dans le shell Linux appellent le même
classement. Leurs tests remplacent SMTP ; ils ne valident pas une messagerie réelle.

Le JSON est un fichier interne, pas une pièce jointe ni une nouvelle base de
mesures. Aucun repli sur l'ancien CSV arrondi n'est permis. Si le résumé manque,
le courriel le dit et conserve les pièces jointes. La correction du rattrapage
mensuel après un échec de PDF ou d'envoi reste un chantier distinct.

## Les trois niveaux de vérification

| Niveau | Ce qu'on vérifie | Exemple actuel | Ce qu'il ne prouve pas |
|---|---|---|---|
| Règles isolées | une décision à partir de données explicites | réglages en mémoire, bornes d'activité plein écran | fonctionnement d'AD ou du système Windows |
| Intégration locale | l'assemblage de composants réels avec des données fictives | SQLite temporaire, vrai serveur HTTP sur la boucle locale, adaptateurs de fichiers | déploiement sur un domaine, GPO, SMTP ou impression sur le site |
| Recette sur VM | comptes, droits et services réels assemblés | installation, mise à jour, exécution sous SYSTEM, tâche planifiée | tous les cas de calcul, qui restent couverts séparément |

Les essais existants ne sont pas tous des tests de règles isolées. Par exemple,
`essai-api-admin.py` démarre un serveur HTTP local ; les essais ACL utilisent les
droits Windows de dossiers temporaires et substituent le rôle Administrateurs.
Ils restent utiles à leur niveau. Une simulation d'AD ou de SYSTEM ne doit pas
être présentée comme une recette complète.

## Poursuivre le découpage

1. **Calculs du rapport** : après les règles de dates isolées, extraire les
   décisions qui demandent encore une lecture SQLite, et leur fournir des
   observations explicites. Garder
   l'adaptateur SQLite pour vérifier les requêtes sur de petites bases temporaires.
2. **Collecteur** : séparer la validation d'un battement et les transitions d'état
   de la réception HTTP. Le serveur doit appeler ces règles ; un test des règles
   n'a pas à ouvrir un port. Conserver quelques tests HTTP d'intégration.
3. **Export AD et installation** : isoler les transformations des noms et la
   préparation d'un plan d'actions. Le lecteur AD, les ACL et le planificateur
   exécutent ce plan via des adaptateurs testables séparément.
4. **Rapports et interface** : fournir des résultats déjà calculés au rendu HTML,
   au courriel et aux écrans ; éviter de recalculer les taux dans chaque sortie.

Une extraction reste une petite demande de fusion : contrats d'entrée/sortie,
tests avant raccordement, puis tests des appelants. Une correction fonctionnelle
distincte reste visible comme telle. Il n'est pas nécessaire d'ajouter un
framework, un conteneur d'injection ou une interface pour chaque fonction.

## Livraison

Le paquet de l'assistant expose un seul lanceur et le guide court à la racine.
Le dépôt archivé est sous `programme/`, avec ses chemins internes inchangés :
l'assistant reste dans `programme/outils`, et calcule sa racine depuis ce dossier.
Les cinq étapes restent disponibles dans ce contenu technique pour compatibilité.

`outils/paquet-assistant.ps1` construit et contrôle cette structure à partir d'un
commit Git, sans compiler ni exécuter le logiciel. `construire-exe.ps1` l'utilise,
compile le C# du même commit et embarque exactement le zip livré à côté. Les
modifications non validées et les fichiers non suivis ne sont pas embarqués.
Le contrôle vérifie aussi les modules indispensables avant compilation.

`tests/essai-paquet-assistant.ps1` crée un dépôt temporaire, construit le zip et
l'exécutable, puis vérifie l'archive embarquée et l'extraction seule. Le lancement
et le refus d'élévation sont simulés : ces essais n'ouvrent pas l'assistant et ne
valident pas une installation sur domaine. Ils font partie de la commande générale.

Conserver la structure du paquet : les scripts d'installation chargent
`reglages-fichiers.ps1`, qui charge `reglages-coeur.ps1`, dans le même dossier
`outils`. Les trois fichiers doivent voyager ensemble. Le paquet construit par
`git archive` et la copie produite par `personnaliser.ps1` incluent les fichiers
suivis ; ne pas mettre à jour un installeur en copiant uniquement son fichier.

`python-integrite.ps1` et `python-reference.json` voyagent aussi avec l’installeur
et l’assistant. La référence centralise la version, l’URL et les empreintes du ZIP
et de ses fichiers. Le module sépare la validation des métadonnées, le hachage en
flux, la lecture du dossier et l’extraction provisoire. Aucun Python n’est lancé
pour le vérifier ; la signature reste un contrôle complémentaire. La publication
se fait seulement après tous les contrôles, et un Python existant non conforme
reste en place sans être adopté. `referencer-python.ps1` prépare les références
futures pour relecture en demande de fusion, sans téléchargement ni installation.

Le nouveau module `serveur/regles_calendrier.py` doit aussi être livré avec les
consommateurs serveur : lecteur du calendrier, API et rapports. Il est copié avec
les autres fichiers Python par l'installeur, qui vérifie sa présence.
Il en va de même pour `serveur/regles_comptage.py`, requis par le rapport.
Le producteur, `serveur/resume_rapport.py` et les lecteurs du classement doivent
également être livrés ensemble ; l'installeur et le paquet vérifient ce module.

## Garde de restauration et santé HTTP

`outils/processus-coeur.ps1` identifie un collecteur sur des données explicites :
chemin de l'exécutable et commande Python/script attendus. Le chargement ne lit
aucun processus et ne modifie rien. Une commande inhabituelle ou des informations
manquantes restent indéterminées ; elles n'autorisent jamais un arrêt forcé.
`Stop-Collecteur` suspend la tâche puis utilise cette décision ; il relit le PID,
la date de création et l'identité avant l'arrêt. Échec CIM ou identité incertaine
font échouer l'opération. Ce contrôle n'est pas un verrou sur les processus.
`tests/essai-arret-collecteur.ps1` teste le cœur et le véritable adaptateur extrait
par AST, avec CIM, tâches et arrêt substitués ; aucun processus réel n'est arrêté.

L'action Windows `Restaurer` ne réussit que si la restauration et le redémarrage
confirmé du collecteur réussissent. Elle tente la relance même après une erreur
d'arrêt ou de restauration ; si la relance échoue aussi, les deux causes sont
conservées. L'absence de réponse après le délai ne devient jamais un succès.
`tests/essai-restauration-action.ps1` extrait par AST le véritable bloc d'action
et son dispatch, sans charger l'installation. Dix cas exécutent ce dispatch dans
des processus PowerShell enfants et vérifient codes de sortie, messages et ordre
des appels ; tâches Windows, Python et présence de l'archive sont simulés.
Aucune base ni tâche réelle n'est modifiée par ces essais.

`sauvegarde.collecteur_repond` considère toute réponse HTTP à la sonde configurée
comme une présence, y compris le 503 de stockage dégradé. Il ne suit pas les
redirections et ferme la réponse sans lire son corps. La restauration refuse
alors avant toute lecture de l'archive, copie ou modification de réglages/base.
Les tests utilisent HTTP sur boucle locale et SQLite temporaire ; aucun site réel.
Un échec réseau n'est pas une preuve d'arrêt et ce garde-fou n'est pas un verrou
partagé avec le collecteur. L'arrêt effectif reste un préalable opérateur.

## Contrat de structure SQLite

`serveur/schema_base.py` porte le DDL partagé et la version `user_version=1`.
La reconnaissance compare colonnes, clés, index et définition des tables ; elle
refuse conservativement les objets ou contraintes inconnus, même à version 0.
Une ancienne base reconnue peut manquer des tables optionnelles. Seul le journal
complète ces tables et numérote la base, dans une transaction atomique avant son
fil d'écriture. Les mesures ne sont ni réécrites ni converties.

`ouvrir_lecture` ouvre une base existante en mode SQLite `ro` et maintient une
transaction de lecture : validation et requêtes portent sur le même instantané.
Rapport, liste des postes et sauvegarde passent par ce point commun. La
restauration valide la base extraite et la cible existante avant remplacement ;
le contrôle d'intégrité SQLite reste appliqué à l'archive. Les 19 tests de
`tests/test_schema_base.py` utilisent des fichiers fictifs : versions 0/1/future,
structures refusées, initialisation annulée, lectures sans écriture, sauvegarde
ZIP et restauration avec conservation de l'ancienne base. Aucun site réel.

## Réservation des rapports à la demande

`serveur/protocole_rapport.py` porte le contrat de fichiers et la réservation
entre processus, sans importer de configuration ni appeler le planificateur,
l'annuaire ou l'interface. Il utilise les fichiers et les verrous du système. L'API et
la commande `demande_rapport.py --demander` utilisent la même admission ; la
console appelle cette commande plutôt que d'écrire elle-même le JSON. Le
consommateur utilise le même module, avec la fonction de production injectée.

| Partie | Responsabilité |
|---|---|
| `protocole_rapport` | Réservation interprocessus, identifiants, écritures atomiques, validation du suivi et reprise explicite |
| `api_admin` | Authentification HTTP, validation de période, adaptateur du planificateur |
| `demande_rapport` | Adaptateur de console et consommation sous le compte du rapport ; production et envoi existants |
| console PowerShell | Saisie et affichage du seul résultat portant son identifiant |

Deux verrous du noyau, dans le dossier des rapports, protègent respectivement
l'admission/publication et l'exécution complète. Leurs fichiers ne sont jamais
supprimés par le protocole. Une demande reste réservée après délai, erreur de
lecture ou lancement incertain. Un marqueur persistant par identifiant interdit
de refaire automatiquement une exécution interrompue, notamment après un envoi
de courriel dont le résultat n'aurait pas pu être publié. Cela ne rend pas
l'envoi SMTP transactionnel : une reprise se décide après vérification.

Le résultat par identifiant reste consultable après la demande suivante ; le
fichier commun du dernier résultat est conservé pour les diagnostics existants.
Une ancienne demande sans identifiant peut être reconnue terminée si son résultat
ancien est lisible, cohérent et au moins aussi récent. Sinon, sa libération reste
explicite. Les erreurs transitoires de remplacement Windows ont dix tentatives
bornées, sur le même fichier temporaire complet ; une erreur persistante conserve
l'ancien fichier et remonte à l'appelant. L'initialisation concurrente du fichier
de verrou est non tamponnée et ne masque un refus que si un octet existe déjà.

Un refus standard du lanceur Windows (code 1) annule la demande sous verrou si
aucun consommateur n'a pris son verrou d'exécution. Une interruption inhabituelle,
un délai ou un consommateur actif conservent la réservation : l'annulation ne
doit pas remplacer un travail qui aurait commencé par un autre déclenchement.
Le compte de production lit la demande et écrit seulement dans le
dossier des rapports, avec les droits existants ; aucune écriture du parent des
données n'est nécessaire. Les scripts de déploiement doivent être mis à jour
ensemble, consoles fermées et tâche à la demande arrêtée (voir tutoriel).

`tests/test_protocole_rapport.py` teste des fichiers fictifs et de vrais processus
locaux : concurrence, arrêt brutal, refus de réexécution, délai, résultat ancien,
publication interrompue et conservation de la demande. `test_demande_rapport`
exerce le vrai consommateur et le CLI avec services substitués ; le test console
extrait par AST ses vrais blocs d'événements sans charger l'interface. Les
essais HTTP utilisent le vrai Handler sur boucle locale. Une recette du
planificateur sous son compte Windows reste nécessaire avant déploiement.

## Contrôle des lots Windows

`outils/verifier-lot.py` définit les correspondances source/destination des quatre
lots serveur Windows, export local, export du contrôleur et scripts des postes.
Il compare les octets par SHA-256, sans importer le code, ouvrir de réglages ou
exécuter un composant. Il refuse liens/jonctions et fichiers non réguliers,
signale les changements pendant lecture et le code supplémentaire sans le lire.
La sortie ne contient ni contenu ni empreinte. Le résultat reste relatif à la
copie personnalisée choisie, sans preuve d'origine ni contrôle des tâches/ACL/base.

`tests/test_lots_code.py` couvre des lots fictifs, erreurs, copie partielle,
encodages, jonction Windows réelle et CLI ; les instantanés vérifient l'absence
d'écriture et de cache. L'inventaire serveur est confronté aux sources Python/JSON
livrées pour rendre visible l'ajout futur d'un module oublié dans le lot.

La commande de vérification générale reste :

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File outils/verifier-code.ps1
```

Elle complète la relecture du code et la recette sur VM. Un contrôle automatique
vert ne dispense pas de ces deux vérifications.


## Refus HTTP des battements et de l'export

Le Handler du collecteur separe la lecture bornee du corps et son decodage JSON.
Pour les POST hors API administrative, le refus est decide sur l'en-tete, puis le
corps est lu une seule fois et jete s'il est refuse, sans le garder en memoire.
Les refus 403/503 ne ferment plus une requete dont le corps valide reste a lire.
Le JSON est decode seulement apres la verification de la cle.
Les limites de taille restent propres aux routes ; une echeance globale de trente
secondes borne aussi un client qui envoie son corps lentement. Les erreurs de
cadrage, taille ou delai imposent une fermeture de connexion explicite.

Les tests du lecteur utilisent des flux et une horloge simules ; les tests mapping
utilisent de vrais HTTP sur boucle locale, avec parc et cles fictifs. Ils couvrent
la position du flux au moment du refus, les bornes, les fragments, les erreurs
et les refus repetes sans retry client. Les routes administratives conservent leur
lecteur et leur contrat propres. Aucun test ne contacte un collecteur reel.
