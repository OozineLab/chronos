#!/usr/bin/env python3
"""Protections de personnaliser.ps1, sur des dossiers fictifs et PowerShell 5.1.

    python tests/essai-personnalisation.py

Aucune fiche reelle n'est lue. Chaque essai utilise sa propre arborescence
temporaire. Un garde-fou externe bloque toute suppression hors de celle-ci,
meme si le script teste regresse. Bibliotheque standard uniquement.
"""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

RACINE = Path(__file__).resolve().parents[1]
SCRIPT = RACINE / "personnaliser.ps1"
POWERSHELL = shutil.which("powershell.exe")
CONFIG = """@{
NomSite = 'SiteFictif'
DomaineFqdn = 'fictif.test'
DomaineDn = 'DC=fictif,DC=test'
IpDc = '192.0.2.5'
IpCollecteurPostes = '192.0.2.20'
IpCollecteurAdmin = '192.0.2.40'
CompteSshAdmin = 'technicien'
CleSsh = 'cle-fictive'
Jeton = 'FICTIF-UNIQUEMENT-123456'
MailDestinataire = 'technicien@example.test'
DomaineExpediteur = 'services.example.test'
}
"""
WRAPPER = r"""param($Script, $Config, $Sortie, $Bac, $Actions, $Fonctions,
    [switch]$Ecraser, [switch]$EchecCopie, [switch]$Assistant, [switch]$Lanceur)
$ErrorActionPreference = 'Stop'
# Ne pas charger les modules PowerShell 7 herites du processus appelant.
$env:PSModulePath = Join-Path $PSHOME 'Modules'
function global:Remove-Item {
    param([string]$LiteralPath, [string]$Path, [switch]$Recurse, [switch]$Force)
    $cible = if ($LiteralPath) { $LiteralPath } else { $Path }
    $cible = [IO.Path]::GetFullPath($cible)
    $limite = [IO.Path]::GetFullPath($Bac).TrimEnd('\') + '\'
    if (-not $cible.StartsWith($limite, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'GARDE-FOU ESSAI : suppression hors du bac interdite.'
    }
    Microsoft.PowerShell.Management\Remove-Item -LiteralPath $cible -Recurse:$Recurse -Force:$Force
}
if ($EchecCopie) {
    function global:Copy-Item { throw 'Echec de copie simule.' }
}
if ($Assistant) {
    . (Join-Path (Split-Path $Script) 'outils\sources-copie.ps1')
    . (Join-Path (Split-Path $Script) 'outils\reglages-coeur.ps1')
    foreach ($definition in @(@($Actions, 'Produire-CopieAssistant'), @($Fonctions, 'Verrouiller-DossierCode'))) {
        $erreurs = $null
        $arbre = [Management.Automation.Language.Parser]::ParseFile($definition[0], [ref]$null, [ref]$erreurs)
        if ($erreurs) { throw 'Erreur syntaxique dans les sources du test.' }
        $nom = $definition[1]
        $fonction = $arbre.Find({ param($n)
            $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $nom
        }, $true)
        if (-not $fonction) { throw "Fonction absente : $nom" }
        . ([scriptblock]::Create($fonction.Extent.Text))
    }
    $DossierChronos = Join-Path $Bac 'Chronos'
    $DossierCopie = $Sortie
    $Fiche = $Config
    # Meme substitution de role que l'essai ACL : aucune elevation ni vrai site.
    $SidAdministrateurs = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $SidSysteme = 'S-1-5-18'
    Produire-CopieAssistant (Split-Path $Script)
} elseif ($Lanceur) {
    function global:Read-Host { return 'o' }
    function global:Invoke-Item { }
    & (Join-Path (Split-Path $Script) 'outils\produire-copie.ps1') -Config $Config -Sortie $Sortie
} else {
    & $Script -Config $Config -Sortie $Sortie -Ecraser:$Ecraser
}
"""


@unittest.skipUnless(POWERSHELL, "Windows PowerShell 5.1 requis")
class Protection(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="chronos-personnalisation-")
        self.addCleanup(self.temp.cleanup)
        self.bac = Path(self.temp.name).resolve()
        self.parent = self.bac / "conteneur"
        self.source = self.parent / "projet"
        self.source.mkdir(parents=True)
        shutil.copyfile(SCRIPT, self.source / "personnaliser.ps1")
        (self.source / "outils").mkdir()
        shutil.copyfile(RACINE / "outils/produire-copie.ps1", self.source / "outils/produire-copie.ps1")
        shutil.copyfile(RACINE / "outils/remplacements-coeur.ps1", self.source / "outils/remplacements-coeur.ps1")
        shutil.copyfile(RACINE / "outils/sources-copie.ps1", self.source / "outils/sources-copie.ps1")
        shutil.copyfile(RACINE / "outils/reglages-coeur.ps1", self.source / "outils/reglages-coeur.ps1")
        (self.bac / "Chronos").mkdir()
        self.config = self.bac / "fiche-fictive.psd1"
        self.config.write_text(CONFIG, encoding="ascii")
        self.wrapper = self.bac / "essai.ps1"
        self.wrapper.write_text(WRAPPER, encoding="ascii")
        self.sentinelle = self.parent / "sentinelle.txt"
        self.sentinelle.write_text("conserver", encoding="ascii")
        (self.source / "exemple.ps1").write_bytes(b"# MonLycee\r\n# CHANGE-MOI\r\n")
        subprocess.run(["git", "-C", str(self.source), "init", "-q"], check=True, capture_output=True)
        self.suivre(".")
        self.sortie = self.bac / "copie"

    def suivre(self, *noms):
        subprocess.run(["git", "-C", str(self.source), "add", "--", *noms], check=True, capture_output=True)

    def lancer(self, sortie=None, ecraser=True, config=None, echec_copie=False, mode=None, sans_git=False):
        args = [POWERSHELL, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
                str(self.wrapper), "-Script", str(self.source / "personnaliser.ps1"),
                "-Config", str(config or self.config), "-Sortie", str(sortie or self.sortie),
                "-Bac", str(self.bac)]
        if ecraser:
            args.append("-Ecraser")
        if echec_copie:
            args.append("-EchecCopie")
        if mode == "assistant":
            args += ["-Assistant", "-Actions", str(RACINE / "outils/chronos-action.ps1"),
                     "-Fonctions", str(RACINE / "outils/chronos-fonctions.ps1")]
        elif mode == "lanceur":
            args.append("-Lanceur")
        environnement = os.environ.copy()
        if sans_git:
            environnement["PATH"] = ""
        return subprocess.run(args, cwd=self.bac, capture_output=True, timeout=25, env=environnement)

    def refus(self, sortie=None, config=None, message=None):
        result = self.lancer(sortie, config=config)
        self.assertTrue(self.sentinelle.exists(), "La sentinelle voisine a ete supprimee")
        self.assertTrue((self.source / "personnaliser.ps1").is_file())
        self.assertNotEqual(result.returncode, 0, result.stdout.decode(errors="replace"))
        self.assertEqual(self.sentinelle.read_text(encoding="ascii"), "conserver")
        if message:
            self.assertIn(message.encode("ascii"), result.stderr)

    def creer(self):
        result = self.lancer(ecraser=False)
        self.assertEqual(result.returncode, 0, result.stderr.decode(errors="replace"))
        self.assertIn(b"Aucune valeur d'exemple ne subsiste", result.stdout)
        return self.sortie / ".chronos-copie.json"

    def test_fichiers_locaux_non_suivis_absents_de_la_copie(self):
        for nom in ("journal-operateur.log", "ancienne-livraison.zip", "note-locale.txt"):
            (self.source / nom).write_bytes(b"CONTENU STRICTEMENT FICTIF A NE PAS COPIER")
        resultat = self.lancer()
        self.assertEqual(resultat.returncode, 0, resultat.stderr.decode(errors="replace"))
        self.assertTrue((self.sortie / "exemple.ps1").is_file())
        for nom in ("journal-operateur.log", "ancienne-livraison.zip", "note-locale.txt"):
            self.assertFalse((self.sortie / nom).exists(), nom)

    def test_ipv4_impossible_refusee_avant_remplacement_de_la_copie(self):
        self.creer()
        temoin = self.sortie / "temoin-fictif.txt"
        temoin.write_text("conserver", encoding="ascii")
        for cle, adresse in (("IpDc", "192.0.2.5"),
                             ("IpCollecteurPostes", "192.0.2.20"),
                             ("IpCollecteurAdmin", "192.0.2.40")):
            with self.subTest(cle=cle):
                self.config.write_text(CONFIG.replace(adresse, "999.999.999.999"), encoding="ascii")
                resultat = self.lancer()
                self.assertNotEqual(resultat.returncode, 0, resultat.stdout)
                self.assertIn(cle.encode("ascii"), resultat.stderr)
                self.assertEqual(temoin.read_text(encoding="ascii"), "conserver")

    def test_assistant_preserve_sa_copie_si_ipv4_invalide(self):
        cible = self.bac / "Chronos/site"
        cible.mkdir()
        temoin = cible / "ancienne.txt"
        temoin.write_bytes(b"CONSERVER")
        self.config.write_text(CONFIG.replace("192.0.2.20", "999.999.999.999"), encoding="ascii")
        resultat = self.lancer(cible, mode="assistant")
        self.assertNotEqual(resultat.returncode, 0)
        self.assertIn(b"IpCollecteurPostes", resultat.stderr)
        self.assertEqual(temoin.read_bytes(), b"CONSERVER")

    def test_assistant_preserve_sa_copie_si_module_validation_absent_de_inventaire(self):
        cible = self.bac / "Chronos/site"
        cible.mkdir()
        temoin = cible / "ancienne.txt"
        temoin.write_bytes(b"CONSERVER")
        inventaire = self.preparer_inventaire()
        inventaire["Fichiers"].remove("outils/reglages-coeur.ps1")
        self.ecrire_inventaire(inventaire)
        resultat = self.lancer(cible, mode="assistant")
        self.assertNotEqual(resultat.returncode, 0)
        self.assertIn(b"Inventaire incomplet", resultat.stderr)
        self.assertEqual(temoin.read_bytes(), b"CONSERVER")

    def preparer_inventaire(self):
        fichiers = subprocess.check_output(["git", "-C", str(self.source), "ls-files", "-z"]).decode("utf-8").split("\0")
        inventaire = {"Format": 1, "Generateur": "chronos-paquet", "Commit": "a" * 40,
                      "Fichiers": [nom for nom in fichiers if nom]}
        origine = self.source / ".git"
        destination = self.source / ".git-garde-fictive"
        self.assertTrue(origine.resolve().is_relative_to(self.bac))
        self.assertTrue(destination.resolve().is_relative_to(self.bac))
        origine.rename(destination)
        self.ecrire_inventaire(inventaire)
        return inventaire

    def ecrire_inventaire(self, inventaire):
        (self.source / ".chronos-sources.json").write_text(json.dumps(inventaire), encoding="utf-8")

    def test_inventaire_livraison_sans_git_et_fichiers_locaux_exclus(self):
        self.preparer_inventaire()
        (self.source / "local.log").write_bytes(b"FICTIF")
        resultat = self.lancer(sans_git=True)
        self.assertEqual(resultat.returncode, 0, resultat.stderr.decode(errors="replace"))
        self.assertTrue((self.sortie / "exemple.ps1").is_file())
        self.assertFalse((self.sortie / "local.log").exists())
        self.assertFalse((self.sortie / ".chronos-sources.json").exists())

    def test_git_prime_sur_un_inventaire_local_parasite(self):
        self.ecrire_inventaire({"Format": 999, "Fichiers": ["local.log"]})
        (self.source / "local.log").write_bytes(b"FICTIF")
        resultat = self.lancer()
        self.assertEqual(resultat.returncode, 0, resultat.stderr.decode(errors="replace"))
        self.assertFalse((self.sortie / "local.log").exists())
        self.assertTrue((self.sortie / "exemple.ps1").is_file())

    def test_git_absent_ne_remplace_pas_une_copie_existante(self):
        marqueur = self.creer()
        avant = marqueur.read_bytes()
        resultat = self.lancer(sans_git=True)
        self.assertNotEqual(resultat.returncode, 0)
        self.assertIn(b"Git absent", resultat.stderr)
        self.assertEqual(marqueur.read_bytes(), avant)
        self.assertTrue((self.sortie / "exemple.ps1").is_file())

    def test_git_en_erreur_ne_remplace_pas_une_copie_existante(self):
        marqueur = self.creer()
        avant = marqueur.read_bytes()
        self.preparer_inventaire()
        # Un marqueur Git invalide interdit aussi le repli sur l'inventaire.
        (self.source / ".git").write_text("gitdir: dossier-inexistant", encoding="ascii")
        resultat = self.lancer()
        self.assertNotEqual(resultat.returncode, 0)
        self.assertEqual(marqueur.read_bytes(), avant)
        self.assertTrue((self.sortie / "exemple.ps1").is_file())

    def test_source_sans_git_ni_inventaire_refusee(self):
        marqueur = self.creer()
        self.preparer_inventaire()
        (self.source / ".chronos-sources.json").unlink()
        resultat = self.lancer()
        self.assertNotEqual(resultat.returncode, 0)
        self.assertIn(b"sans Git ni inventaire", resultat.stderr)
        self.assertTrue(marqueur.is_file())

    def test_fichier_suivi_manquant_preserve_ancienne_copie(self):
        marqueur = self.creer()
        (self.source / "exemple.ps1").unlink()
        resultat = self.lancer()
        self.assertNotEqual(resultat.returncode, 0)
        self.assertTrue(marqueur.is_file())
        self.assertTrue((self.sortie / "exemple.ps1").is_file())

    def test_inventaires_invalides_preservent_ancienne_copie(self):
        marqueur = self.creer()
        avant = marqueur.read_bytes()
        inventaire = self.preparer_inventaire()
        variantes = [dict(inventaire, Format=999), dict(inventaire, Commit="inconnu"),
                     dict(inventaire, Fichiers=[]), dict(inventaire, Fichiers=["exemple.ps1"]),
                     dict(inventaire, Fichiers=inventaire["Fichiers"] + ["../sentinelle.txt"]),
                     dict(inventaire, Fichiers=inventaire["Fichiers"] + ["EXEMPLE.ps1"]),
                     dict(inventaire, Fichiers=inventaire["Fichiers"] + ["absent.txt"]),
                     dict(inventaire, Fichiers=inventaire["Fichiers"] + ["site.psd1"])]
        for variante in variantes:
            with self.subTest(variante=variante):
                self.ecrire_inventaire(variante)
                resultat = self.lancer()
                self.assertNotEqual(resultat.returncode, 0)
                self.assertEqual(marqueur.read_bytes(), avant)
                self.assertEqual(self.sentinelle.read_bytes(), b"conserver")

    def test_inventaire_json_corrompu_preserve_ancienne_copie(self):
        marqueur = self.creer()
        self.preparer_inventaire()
        (self.source / ".chronos-sources.json").write_text("JSON FICTIF INVALIDE", encoding="ascii")
        resultat = self.lancer()
        self.assertNotEqual(resultat.returncode, 0)
        self.assertTrue(marqueur.is_file())

    def test_source_privee_suivie_refusee_avant_copie(self):
        (self.source / "site.psd1").write_text("FICHE STRICTEMENT FICTIVE", encoding="ascii")
        self.suivre("site.psd1")
        resultat = self.lancer()
        self.assertNotEqual(resultat.returncode, 0)
        self.assertFalse(self.sortie.exists())

    def test_source_unicode_et_crochets_litteraux(self):
        nom = "donn\u00e9es[essai].txt"
        (self.source / nom).write_bytes(b"OCTETS FICTIFS")
        self.suivre(nom)
        nouvelle = self.parent / "projet d'essai & [\u00e9]"
        self.assertTrue(nouvelle.resolve().is_relative_to(self.bac))
        self.assertTrue(self.source.resolve().is_relative_to(self.bac))
        self.source.rename(nouvelle)
        self.source = nouvelle
        resultat = self.lancer()
        self.assertEqual(resultat.returncode, 0, resultat.stderr.decode(errors="replace"))
        self.assertEqual((self.sortie / nom).read_bytes(), b"OCTETS FICTIFS")

    def test_source_suivie_sous_jonction_refusee(self):
        dossier = self.source / "lie"
        dossier.mkdir()
        (dossier / "fictif.txt").write_bytes(b"ORIGINAL FICTIF")
        self.suivre("lie/fictif.txt")
        cible = self.bac / "autre-source-fictive"
        cible.mkdir()
        (cible / "fictif.txt").write_bytes(b"NE PAS COPIER")
        garde = self.source / "lie-garde"
        self.assertTrue(garde.resolve().is_relative_to(self.bac))
        self.assertTrue(dossier.resolve().is_relative_to(self.bac))
        dossier.rename(garde)
        self.jonction(dossier, cible)
        resultat = self.lancer()
        self.assertNotEqual(resultat.returncode, 0)
        self.assertIn(b"Lien ou jonction", resultat.stderr)
        self.assertFalse(self.sortie.exists())

    def test_assistant_preserve_sa_copie_si_inventaire_invalide(self):
        cible = self.bac / "Chronos/site"
        cible.mkdir()
        sentinelle = cible / "ancienne.txt"
        sentinelle.write_bytes(b"CONSERVER")
        self.preparer_inventaire()
        self.ecrire_inventaire({"Format": 999})
        resultat = self.lancer(cible, mode="assistant")
        self.assertNotEqual(resultat.returncode, 0)
        self.assertEqual(sentinelle.read_bytes(), b"CONSERVER")

    def test_adresses_produites_ne_sont_pas_remplacees_une_seconde_fois(self):
        configuration = CONFIG.replace("192.0.2.20", "10.10.0.53").replace(
            "192.0.2.5", "10.10.0.1").replace("192.0.2.40", "10.10.0.20")
        self.config.write_text(configuration, encoding="ascii")
        avant = b"10.10.0.20|10.10.0.5|technicien@10.20.0.40|10.20.0.40\r\n"
        source = self.source / "adresses.ps1"
        source.write_bytes(avant)
        self.suivre(source.name)
        resultat = self.lancer()
        self.assertEqual(resultat.returncode, 0, resultat.stderr.decode(errors="replace"))
        self.assertNotIn(b"FICTIF-UNIQUEMENT-123456", resultat.stdout + resultat.stderr)
        self.assertEqual((self.sortie / source.name).read_bytes(),
                         b"10.10.0.53|10.10.0.1|technicien@10.10.0.20|10.10.0.20\r\n")
        self.assertEqual(source.read_bytes(), avant)

    def test_domaine_et_courriel_produits_ne_sont_pas_retraites(self):
        self.config.write_text(CONFIG.replace("fictif.test", "services.exemple.fr").replace(
            "technicien@example.test", "MonLycee@example.test"), encoding="ascii")
        source = self.source / "domaines.sh"
        source.write_bytes(b"monlycee.lan|technicien@exemple.fr|MonLycee|MONLYCEE\n")
        self.suivre(source.name)
        resultat = self.lancer()
        self.assertEqual(resultat.returncode, 0, resultat.stderr.decode(errors="replace"))
        self.assertEqual((self.sortie / source.name).read_bytes(),
                         b"services.exemple.fr|MonLycee@example.test|SiteFictif|SITEFICTIF\n")

    def test_changement_de_casse_seul_preserve_bom_et_fins_de_ligne(self):
        self.config.write_text(CONFIG.replace("SiteFictif", "MONLYCEE"), encoding="ascii")
        sources = {"accent.ps1": b"\xef\xbb\xbf# MonLycee \xc3\xa9\r\n",
                   "simple.sh": b"# MonLycee\n"}
        for nom, contenu in sources.items():
            (self.source / nom).write_bytes(contenu)
        (self.source / "document.md").write_bytes(b"MonLycee\n")
        self.suivre(*sources, "document.md")
        resultat = self.lancer()
        self.assertEqual(resultat.returncode, 0, resultat.stderr.decode(errors="replace"))
        for nom, contenu in sources.items():
            self.assertEqual((self.sortie / nom).read_bytes(), contenu.replace(b"MonLycee", b"MONLYCEE"))
            self.assertEqual((self.source / nom).read_bytes(), contenu)
        self.assertEqual((self.sortie / "document.md").read_bytes(), b"MonLycee\n")

    def test_parent_refuse_sans_perte(self):
        self.refus(self.parent, message="Sortie interdite")

    def test_projet_et_descendant_refuses(self):
        for cible in (self.source, self.source / "sortie", self.source / ".." / "projet"):
            with self.subTest(cible=cible):
                self.refus(cible, message="Sortie interdite")

    def test_racine_refusee_avant_garde_fou_externe(self):
        self.refus(Path(self.source.anchor), message="Sortie interdite")

    def test_parent_normalise_et_casse_refuses(self):
        self.refus(str(self.source / ".."), message="Sortie interdite")
        self.refus(str(self.parent).upper(), message="Sortie interdite")

    def test_dossier_etranger_meme_cache_refuse(self):
        self.sortie.mkdir()
        fichier = self.sortie / ".a-conserver"
        fichier.write_text("etranger", encoding="ascii")
        self.refus(message="Dossier non reconnu")
        self.assertEqual(fichier.read_text(), "etranger")

    def test_fichier_sortie_refuse(self):
        self.sortie.write_text("conserver", encoding="ascii")
        self.refus(message="pas un dossier")
        self.assertEqual(self.sortie.read_text(), "conserver")

    def test_creation_et_fins_de_ligne(self):
        marqueur = self.creer()
        data = json.loads(marqueur.read_text(encoding="utf-8-sig"))
        self.assertEqual(data["Format"], 1)
        self.assertEqual(data["Generateur"], "chronos-personnaliser")
        self.assertEqual((self.sortie / "exemple.ps1").read_bytes(),
                         b"# SiteFictif\r\n# FICTIF-UNIQUEMENT-123456\r\n")

    def test_copie_reconnue_regeneree(self):
        self.creer()
        obsolete = self.sortie / "obsolete.txt"
        obsolete.write_text("obsolete", encoding="ascii")
        result = self.lancer()
        self.assertEqual(result.returncode, 0, result.stderr.decode(errors="replace"))
        self.assertFalse(obsolete.exists())
        self.assertTrue((self.sortie / ".chronos-copie.json").is_file())

    def test_generation_ratee_sans_marqueur(self):
        result = self.lancer(echec_copie=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"Echec de copie simule", result.stderr)
        self.assertFalse((self.sortie / ".chronos-copie.json").exists())

    def test_dossier_vide_et_nom_voisin_autorises(self):
        cible = self.parent / "projet-copie"
        cible.mkdir()
        result = self.lancer(cible)
        self.assertEqual(result.returncode, 0, result.stderr.decode(errors="replace"))
        self.assertTrue((cible / ".chronos-copie.json").is_file())

    def test_sans_ecraser_ne_remplace_pas(self):
        self.creer()
        result = self.lancer(ecraser=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue((self.sortie / ".chronos-copie.json").is_file())

    def test_marqueur_corrompu_refuse(self):
        marqueur = self.creer()
        marqueur.write_text("ceci n'est pas du JSON", encoding="ascii")
        self.refus(message="Marqueur de copie Chronos illisible")
        self.assertTrue(marqueur.exists())

    def test_marqueur_incompatible_refuse(self):
        marqueur = self.creer()
        for cle, valeur in (("Format", 99), ("Generateur", "autre"),
                            ("Source", str(self.parent)), ("Sortie", str(self.parent))):
            data = json.loads(marqueur.read_text(encoding="utf-8-sig"))
            initial = data[cle]
            data[cle] = valeur
            marqueur.write_text(json.dumps(data), encoding="ascii")
            with self.subTest(cle=cle):
                self.refus(message="Marqueur de copie Chronos incompatible")
            data[cle] = initial
            marqueur.write_text(json.dumps(data), encoding="ascii")

    def test_copie_deplacee_refusee(self):
        self.creer()
        cible = self.bac / "deplacee"
        self.sortie.rename(cible)
        self.refus(cible, message="Marqueur de copie Chronos incompatible")
        self.assertTrue((cible / ".chronos-copie.json").exists())

    def test_fiche_dans_sortie_refusee(self):
        self.creer()
        fiche = self.sortie / "fiche.psd1"
        shutil.copyfile(self.config, fiche)
        self.refus(config=fiche, message="fiche de configuration")
        self.assertTrue(fiche.exists())

    def jonction(self, lien, cible):
        # Ces deux chemins sont construits par le test dans son propre bac.
        for path in (lien, cible):
            self.assertTrue(path.resolve().is_relative_to(self.bac))
        env = dict(os.environ, CHRONOS_LIEN=str(lien), CHRONOS_CIBLE=str(cible))
        result = subprocess.run([POWERSHELL, "-NoProfile", "-Command",
            "New-Item -ItemType Junction -Path $env:CHRONOS_LIEN -Target $env:CHRONOS_CIBLE | Out-Null"],
            capture_output=True, env=env, timeout=10)
        self.assertEqual(result.returncode, 0, result.stderr.decode(errors="replace"))
        # Retirer la jonction seule avant le nettoyage du bac, sans suivre sa cible.
        self.addCleanup(lambda: os.rmdir(lien) if os.path.lexists(lien) else None)

    def test_jonction_sortie_et_ancetre_refuses(self):
        lien = self.bac / "alias"
        self.jonction(lien, self.parent)
        self.refus(lien, message="Lien ou jonction")
        self.refus(lien / "sortie", message="Lien ou jonction")

    def test_jonction_dans_copie_refusee(self):
        self.creer()
        lien = self.sortie / "lien"
        self.jonction(lien, self.parent)
        self.refus(message="Lien ou jonction")
        self.assertTrue((self.sortie / ".chronos-copie.json").exists())

    def test_alias_ambigus_refuses(self):
        # GetFullPath normalise certains points/espaces : ils doivent encore
        # designer le projet protege et non permettre de contourner le refus.
        for cible in (str(self.source) + ".", str(self.source) + " "):
            with self.subTest(cible=cible):
                self.refus(cible, message="Sortie interdite")
        self.refus(str(self.bac / "ALIAS~1"), message="chemin long")

    def test_assistant_reprend_ancienne_copie_sans_marqueur(self):
        cible = self.bac / "Chronos/site"
        cible.mkdir()
        ancien = cible / "ancien.txt"
        ancien.write_text("ancienne copie fictive", encoding="ascii")
        result = self.lancer(cible, mode="assistant")
        self.assertEqual(result.returncode, 0, result.stderr.decode(errors="replace"))
        self.assertFalse(ancien.exists())
        self.assertTrue((cible / ".chronos-copie.json").is_file())
        self.assertEqual(self.sentinelle.read_text(), "conserver")

    def test_assistant_mise_a_jour_depuis_nouvelle_extraction(self):
        cible = self.bac / "Chronos/site"
        result = self.lancer(cible, mode="assistant")
        self.assertEqual(result.returncode, 0, result.stderr.decode(errors="replace"))
        nouvelle_source = self.parent / "autre-extraction"
        self.source.rename(nouvelle_source)
        self.source = nouvelle_source
        result = self.lancer(cible, mode="assistant")
        self.assertEqual(result.returncode, 0, result.stderr.decode(errors="replace"))
        origine = json.loads((cible / ".chronos-copie.json").read_text(encoding="utf-8-sig"))
        self.assertEqual(Path(origine["Source"]), self.source)
        self.assertEqual(self.sentinelle.read_text(), "conserver")

    def test_assistant_refuse_destination_etrangere(self):
        cible = self.bac / "etrangere"
        cible.mkdir()
        sentinelle = cible / "conserver.txt"
        sentinelle.write_text("intact", encoding="ascii")
        result = self.lancer(cible, mode="assistant")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"Copie de l'assistant inattendue", result.stderr)
        self.assertEqual(sentinelle.read_text(), "intact")

    def test_assistant_refuse_jonction_copie(self):
        lien = self.bac / "Chronos/site"
        self.jonction(lien, self.parent)
        result = self.lancer(lien, mode="assistant")
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue(os.path.lexists(lien))
        self.assertEqual(self.sentinelle.read_text(), "conserver")

    def test_assistant_ne_supprime_pas_sa_source(self):
        cible = self.bac / "Chronos/site"
        self.source.rename(cible)
        self.source = cible
        result = self.lancer(cible, mode="assistant")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"Copie de l'assistant inattendue", result.stderr)
        self.assertTrue((cible / "personnaliser.ps1").is_file())

    def test_assistant_refuse_racine_en_jonction(self):
        racine = self.bac / "Chronos"
        racine.rmdir()
        self.jonction(racine, self.parent)
        result = self.lancer(racine / "site", mode="assistant")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"dossier de l'assistant est un lien", result.stderr)
        self.assertEqual(self.sentinelle.read_text(), "conserver")

    def test_assistant_preserve_fiche_dans_copie(self):
        cible = self.bac / "Chronos/site"
        cible.mkdir()
        fiche = cible / "fiche-fictive.psd1"
        shutil.copyfile(self.config, fiche)
        result = self.lancer(cible, config=fiche, mode="assistant")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"fiche de configuration", result.stderr)
        self.assertTrue(fiche.exists())

    def test_lanceur_ancienne_copie_donne_la_marche_a_suivre(self):
        self.sortie.mkdir()
        sentinelle = self.sortie / "ancien.txt"
        sentinelle.write_text("intact", encoding="ascii")
        result = self.lancer(mode="lanceur")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"-Sortie <nouveau-dossier>", result.stdout)
        self.assertEqual(sentinelle.read_text(), "intact")

    def test_lanceur_accepte_nouvelle_sortie_explicite(self):
        result = self.lancer(mode="lanceur")
        self.assertEqual(result.returncode, 0, result.stderr.decode(errors="replace"))
        self.assertTrue((self.sortie / ".chronos-copie.json").is_file())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(add_help=False)
    parser.add_argument("--script", type=Path)
    args, rest = parser.parse_known_args()
    if args.script:
        SCRIPT = args.script.resolve(strict=True)
    unittest.main(argv=[__file__, *rest], verbosity=2)
