# Contribuer à Chronos

Les issues et les demandes de fusion sont bienvenues. Tout le projet est en
français : code, commentaires, messages de commit et documentation.

Pour une évolution importante, ouvrez d’abord une issue. Gardez une seule correction
par demande de fusion, et indiquez ce qui a été testé et comment.

## Données et confidentialité

- **Aucune donnée nominative.** Les postes n’envoient que leur nom, leur inactivité,
  leur verrouillage et la présence d’un plein écran. Ce principe ne se négocie pas.
- **Aucune valeur réelle d’un établissement** dans le code, les tests, un commit, une
  issue ou une demande de fusion : ni nom, ni domaine, ni adresse, ni courriel, ni
  clé. Les exemples utilisent le lycée fictif MonLycee, décrit dans
  `site.exemple.psd1`.
- Une nouvelle valeur propre à un site s’ajoute à la fois dans la liste de
  remplacement et la liste de contrôle (`$temoins`) de `personnaliser.ps1`, dans
  `site.exemple.psd1` et au chapitre 3 du tutoriel.
- Avant chaque envoi : `outils\verifier-secrets.ps1`.

## Encodage et fins de ligne

- Les `.ps1`, `.psd1`, `.bat` et `.vbs` sont en **ASCII, sans accents** : PowerShell
  5.1 lit l’UTF-8 sans BOM comme de l’ANSI. Trois exceptions, en **UTF-8 avec BOM**, à
  conserver : `outils/assistant-chronos.ps1`, `outils/chronos-interface.ps1` et
  `outils/console-chronos.ps1`.
- Les commentaires Python du serveur sont sans accents ; les textes affichés et les
  `.md` en portent.
- **Chaque fichier garde ses fins de ligne.** Ce qui part sous Linux (`.sh`, `.py`,
  `.service`) est en LF, les `.bat` et `.vbs` en CRLF. Vérifier avec
  `git ls-files --eol`.

## Code

- Python côté serveur : **bibliothèque standard uniquement**. Exceptions : WeasyPrint
  pour le PDF sous Linux, et `ldap3` pour le mode LDAP facultatif.
- Isoler les règles des accès aux fichiers, à l’annuaire et au système : voir
  [ARCHITECTURE.md](ARCHITECTURE.md).
- Les commentaires expliquent le pourquoi.
- Avant de modifier un script de `poste/`, lire
  [la maintenance](docs/maintenance.md#déploiement-des-postes) : son empreinte est
  contrôlée au déploiement.

## Tests

Avec Windows PowerShell 5.1, Git et Python 3.13 :

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File outils/verifier-code.ps1
```

Ces essais n’utilisent que des données fictives. Ne pointez jamais un test vers un
collecteur ou une base en service. Une installation, une GPO ou un envoi de courriel
se vérifient en plus sur une machine de test.

## Documentation

Un changement de comportement met à jour `TUTORIEL.md`, et `GUIDE-SETUP.md` si
l’assistant est concerné, puis leurs PDF avec `outils\regenerer-docs.ps1`. Si le rendu
du rapport change, régénérer aussi les exemples. Voir
[la maintenance](docs/maintenance.md#mettre-à-jour-les-documents).

En contribuant, vous acceptez que votre code soit distribué sous la
[licence GPL v3](LICENSE) du projet.
