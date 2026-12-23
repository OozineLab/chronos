# Maintenance et livraison

[Accueil](../README.md) · [Carte du dépôt](organisation.md) · [Index des outils](../outils/README.md)

Toutes les commandes ci-dessous partent de la racine du dépôt. Elles ne sont
pas des commandes d’installation sur un site. Les règles de contribution sont
dans [CONTRIBUTING.md](../CONTRIBUTING.md).

## Préparer une modification

1. Lire les issues et demandes de fusion ouvertes.
2. Créer une branche depuis `main` à jour.
3. Garder une correction indépendante par demande de fusion. Préserver l’encodage et les fins
   de ligne des fichiers existants.
4. Décrire séparément les tests automatisés, les simulations et les essais réels.

## Déploiement des postes

Lors d'une modification de heartbeat.ps1 ou lanceur.vbs, conserver dans
ad/protection-deploiement.ps1 l'empreinte normalisée de la version précédente
livrée, obtenue avec Get-EmpreinteScriptPoste sur sa source générique. Le
contrôle reconnaît le code courant et les anciennes versions recensées,
indépendamment des valeurs de personnalisation usuelles. Ne jamais ajouter
une empreinte d'un fichier de site non vérifié. Rejouer
tests/essai-protection-deploiement.ps1 et la recette de mise à jour.

## Vérifier

Avec Windows PowerShell 5.1, Git et Python 3.13 :

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File outils/verifier-code.ps1
```

Le contrôle analyse les sources suivies et exécute les essais locaux. Il ne
prouve pas une installation sur domaine, le fonctionnement d’une GPO, la remise
SMTP ni le rendu PDF. Voir les [niveaux de tests](../ARCHITECTURE.md).

Avant chaque commit et chaque envoi :

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File outils/verifier-secrets.ps1
```

Le contrôle recherche les formes connues de secrets et, lorsqu’une fiche locale
existe, ses valeurs. Sans fiche réelle dans cette copie, il ne peut pas rechercher
ces valeurs propres au site. Un contrôle incomplet ou en erreur ne vaut pas une
validation. Ne jamais recopier une fiche réelle dans une issue ou une demande de fusion.

Pour rechercher aussi la clé d’administration créée après installation, fournir
explicitement un fichier de réglages conservé hors du dépôt :

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File outils/verifier-secrets.ps1 -Config D:\prive\site.psd1 -Reglages D:\prive\chronos.env
```

`-Reglages` lit uniquement ce fichier : `OCC_TOKEN`, `OCC_TOKEN_ADMIN`,
`OCC_TOKEN_MAPPING` et `OCC_LDAP_PASSWORD`, y compris les occurrences répétées.
Il réutilise les conventions du lecteur PowerShell (commentaires ignorés,
guillemets de bord retirés). Aucun fichier en service n’est découvert ou lu
automatiquement. Les valeurs de moins de quatre caractères et celles des
exemples fictifs restent exclues pour limiter les faux positifs.

Le contrôle examine l’index, les fichiers locaux non ignorés, le contenu et les
messages des commits locaux non envoyés. Les formes reconnues sont aussi
cherchées dans les messages. Code 0 : recherche terminée sans résultat ; code 1 :
détection ; code 2 : contrôle incomplet, à réparer avant envoi. Une erreur Git
bloque le contrôle ; seuls les codes 0 et 1 de `git grep` sont normaux. Les erreurs
affichent une étape, sans détail natif susceptible de révéler une valeur.

Un jeton arbitraire absent de la fiche et des réglages fournis ne peut pas être
reconnu universellement. Les PDF binaires ne sont pas analysés ; contrôler leurs
sources et leur rendu. « Rien trouvé » ne vaut que pour ces entrées et ce périmètre.

Les exclusions Git gardent locaux les journaux de l'assistant/console, identifiants,
clés privées usuelles, configurations en service, base Chronos et archives/EXE.
Les modèles publics, clés `.pub`, sources, PDF et icônes restent disponibles.
Un fichier déjà suivi ne devient pas privé par l'ajout d'une règle : examiner
le suivi et chaque diff, puis traiter explicitement toute anomalie. Ces exclusions
ne remplacent pas le contrôle des secrets et ne retirent rien de l'historique.

## Mettre à jour les documents

Modifier les sources Markdown, puis régénérer seulement les documents concernés :

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File outils/regenerer-docs.ps1 -Seulement Tutoriel
powershell -NoProfile -ExecutionPolicy Bypass -File outils/regenerer-docs.ps1 -Seulement Guide
powershell -NoProfile -ExecutionPolicy Bypass -File outils/regenerer-docs.ps1 -Seulement Exemples
```

La génération utilise Edge ; les guides demandent aussi le module Python
`markdown`. Ouvrir et vérifier les PDF produits avant de les proposer. Un changement
de navigation dans les README ou `docs/` ne nécessite pas de régénérer les guides
si leurs sources et leur rendu ne changent pas.

L’impression utilise une sortie temporaire unique dans le dossier cible et un
profil Edge isolé. Un démarrage impossible, un délai dépassé (120 secondes), un
code de sortie non nul ou une sortie absente/vide/inachevée font échouer la
commande. L’ancien PDF est conservé ; il n’est jamais annoncé comme nouveau.
Après succès, le nouveau PDF remplace l’ancien en une seule opération. Un échec
de publication conserve également l’ancien et les fichiers temporaires sont
nettoyés autant que possible.

Les contrôles de format portent sur l’en-tête `%PDF-` et la fin `%%EOF` : ils ne
valident pas toute la structure ni la mise en page. La lecture et l’inspection
visuelle restent nécessaires. Cette protection concerne le PDF ; les HTML/CSV
intermédiaires peuvent déjà avoir été régénérés avant un échec d’impression.

## Construire une livraison

Le numéro par défaut vient de `VERSION` **dans le commit courant**. Une évolution
de version se prépare dans une demande de fusion ; une version d’essai peut être fournie avec
`-Version`. Choisir un dossier de sortie hors du dépôt, réservé aux livraisons.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File outils/construire-exe.ps1 -Sortie ..\livraisons-chronos
```

La construction requiert Windows, Git et le compilateur C# du .NET Framework.
Elle archive uniquement les fichiers suivis du commit courant : ni modifications
non commitées, ni fichiers locaux ignorés. Le C#, le manifeste et l’icône sont
également pris dans ce commit. Pour un essai local, commiter la branche avant
construction ; une livraison destinée aux sites part de `main` après relecture
et fusion.

Le script produit `Chronos-Setup-<version>.exe` et
`Chronos-Setup-<version>.zip`, puis affiche leurs empreintes SHA-256. Conserver
les deux : le ZIP est le repli prévu si Defender bloque l’exécutable non signé.

La construction ajoute `programme/.chronos-sources.json`, inventaire des fichiers
archivés du commit et du logo éventuellement fourni avec `-Logo`. Le contrôle du
paquet exige une correspondance exacte avec son contenu. Le setup utilise cet
inventaire pour produire la copie du site sans Git ; les fichiers locaux ajoutés
après extraction sont ignorés. Ne pas éditer cet inventaire : il ne certifie pas
l'origine cryptographique du code et ne remplace pas les contrôles de livraison.

Depuis un dépôt Git, `personnaliser.ps1` copie les fichiers suivis de la copie de
travail : ajouter explicitement les nouvelles sources à Git avant un essai, puis
valider et commiter avant livraison. Une archive sans Git ni inventaire reconnu
est refusée ; utiliser le ZIP de l'assistant ou un dépôt Git. Les sources et
l'inventaire sont vérifiés avant de supprimer une ancienne copie, dans le
générateur et dans l'assistant. Un échec ultérieur d'écriture peut encore laisser
une copie partielle sans marqueur : ce contrôle n'est pas une publication atomique.
L’exécutable n’est pas signé ; aucun contournement par exclusion Defender
n’est demandé.

## Contrôler un lot Windows préparé

`outils/verifier-lot.py` compare les fichiers d'un composant à une **copie
personnalisée de référence**, jamais à une fiche de site. Il ne modifie pas les
dossiers et n'exécute aucun fichier comparé. Le [tutoriel, 21.9](../TUTORIEL.md)
décrit les quatre lots, leurs destinations et le parcours de mise à jour.

```powershell
python outils/verifier-lot.py --composant serveur-windows --lister
python outils/verifier-lot.py --composant serveur-windows --reference C:\copies\chronos-site --cible C:\Chronos\app --json
```

Codes : 0 identique, 1 différences ou code supplémentaire, 2 contrôle impossible.
Ne pas supprimer automatiquement les fichiers supplémentaires. Préserver dans la
référence les adaptations locales voulues, notamment les filtres d'export.
L'outil ne certifie ni l'origine de la référence, ni une installation complète :
console, tâches, ACL, données et dépendances restent à vérifier séparément.

## Avant une publication

Le lot serveur inclut `serveur/schema_base.py`, avec journal, rapport, liste des
postes et sauvegarde. Les bases anciennes reconnues (version 0) sont numérotées 1
par le collecteur au démarrage ; les lecteurs et sauvegardes ne les modifient pas.
Une version ou structure inconnue bloque l'utilisation et la restauration.
Ne pas forcer le numéro : conserver base et sauvegardes, puis vérifier la
compatibilité du code. Voir [l'annexe D du tutoriel](../TUTORIEL.md).

- Vérifier le commit, la version, le contenu du paquet et les empreintes.
- Éprouver installation, mise à jour avec historique et retour arrière sur VM.
- Vérifier les PDF et consigner les limites restantes dans les notes de version.
- Publier ensemble EXE et ZIP avec des instructions correspondant à cette version.

Cette page décrit la préparation ; elle ne publie rien automatiquement. Une
construction réussie et une CI verte ne remplacent pas la relecture du diff
ni une recette réelle sur VM. Ne pas déduire que les sites installés possèdent les
correctifs simplement parce qu’ils sont fusionnés dans `main`.

## Référence du Python portable

L’installeur et l’assistant prennent l’URL par défaut dans
`outils/python-reference.json`. Cette référence contient l’empreinte SHA-256 du
ZIP complet et celles de tous ses fichiers. L’archive est ouverte sans partage
d’écriture/suppression, hachée et extraite depuis le même flux. Les fichiers et la
signature Authenticode de `python.exe` sont vérifiés dans un dossier provisoire
protégé, avant publication du nouveau dossier. Aucune extraction n’a lieu si le
SHA-256 du ZIP diffère. Une URL miroir fournie explicitement doit livrer les
mêmes octets ; une empreinte jointe à une archive inconnue ne suffit pas.

Un Python existant doit avoir exactement les fichiers de cette référence, avec
leurs tailles et empreintes, et une signature valide. Aucun fichier manquant,
supplémentaire, répertoire ou lien n’est adopté. Un dossier incomplet sans
exécutable est aussi conservé et refusé, sans écrasement. Une version différente
ou personnalisée exige une migration préparée et testée ; le contrôle ne tente
pas de réparer, mettre à jour ni supprimer silencieusement Python.

Pour changer de version, relever sur la publication officielle Python.org le
SHA-256 du **ZIP embeddable amd64**, télécharger cette archive hors du dépôt,
puis préparer une nouvelle référence dans un fichier encore inexistant :

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File outils/referencer-python.ps1 -Archive D:\archives\python-VERSION-embed-amd64.zip -Sha256 EMPREINTE_OFFICIELLE_64_HEX -Version VERSION -Sortie D:\brouillons\python-reference-nouvelle.json
```

Cet outil ne télécharge, n’installe ni n’exécute Python et refuse d’écraser une
référence. Relire la provenance officielle, la version et chaque entrée ; proposer
le remplacement du JSON livré et la documentation dans une demande de fusion. Vérifier la
signature réelle et préparer installation, reprise d’une version antérieure et
retour arrière sur VM. Une nouvelle référence ne migre pas un ancien dossier.

La référence actuelle 3.13.15 a été comparée au ZIP de la
[publication officielle](https://www.python.org/downloads/release/python-31315/).
Cette page indique une 3.13.18 plus récente : le contrôle d’intégrité ne prouve pas
que la version possède tous les derniers correctifs. Sa mise à jour doit être
suivie explicitement, avec nouvelle référence et recette ; elle n’est pas incluse
silencieusement dans ce correctif.
La [3.13.18](https://www.python.org/downloads/release/python-31318/) est publiée
uniquement en sources : aucun ZIP Windows ne peut être substitué directement.
Le choix d’une nouvelle cible binaire Windows et sa migration font donc partie
de cette recette distincte.
