#!/usr/bin/env python3
"""
Sauvegarde de la base de mesures. Une annee de mesures tient dans un seul
fichier, et c'est elle qui fonde les chiffres : sans copie, une machine
perdue, c'est une annee perdue.

    python3 sauvegarde.py                     # la sauvegarde du jour
    python3 sauvegarde.py --liste             # les sauvegardes disponibles
    python3 sauvegarde.py --restaurer F.zip   # collecteur ARRETE d'abord
    python3 sauvegarde.py --restaurer F.zip --reglages   # machine refaite

CONTENU (chronos-sauvegarde-AAAA-MM-JJ.zip) :
  - occupation.sqlite, copie coherente faite par l'API de sauvegarde de
    SQLite, collecteur en marche, puis verifiee ;
  - mapping.json (postes et salles) ;
  - reglages.env : la configuration (chronos.env ou occupation.env) SANS ses
    secrets, jeton et mots de passe, qui ne quittent jamais la machine ;
  - s'ils existent : les calendriers recuperes, et sous Windows les regles
    des salles (salles.json) et la fiche du site (site.psd1), sans le jeton.

EMPLACEMENTS :
  - <dossier de donnees>/sauvegardes : les 14 dernieres ;
  - <OCC_PARTAGE>/sauvegardes, les 30 dernieres, si le partage est un dossier
    accessible : un chemin \\\\serveur\\partage sous Windows, ou le compte
    ordinateur ecrit (tache sous le compte systeme). Sous Linux, OCC_PARTAGE
    est une adresse pour smbclient : seule la sauvegarde locale est faite.

RESTAURATION : la base actuelle est gardee a cote
(occupation.sqlite.avant-restauration-<date>), rien n'est detruit. Le
collecteur doit etre arrete : il est interroge, et s'il repond, la
restauration est refusee. Avec --reglages, pour une machine refaite, les
reglages de la sauvegarde remplacent ceux en place, sauf le jeton et ce qui
est propre a la machine (port, chemins) ; l'ancienne configuration est
gardee a cote.

Code de retour : 0 si tout va bien, 1 si la sauvegarde locale a echoue, 2
si seule la copie sur le partage a echoue. Etat de la derniere sauvegarde :
sauvegarde.etat.json (lu par la console Chronos). Journal : sauvegarde.log.
"""

import argparse
from contextlib import closing
import glob
import json
import os
import re
import shutil
import sqlite3
import sys
import tempfile
import urllib.request
import urllib.error
import zipfile
from datetime import datetime

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import configuration  # noqa: E402
from journal import CHEMIN_DEFAUT  # noqa: E402
from schema_base import ouvrir_lecture  # noqa: E402

DONNEES = configuration.DOSSIER_DONNEES
DOSSIER_LOCAL = os.path.join(DONNEES, "sauvegardes")
MAPPING = os.getenv("OCC_MAPPING_FICHIER", os.path.join(DONNEES, "mapping.json"))
ETAT = os.path.join(DONNEES, "sauvegarde.etat.json")
JOURNAL = os.path.join(DONNEES, "sauvegarde.log")
MODELE = re.compile(r"^chronos-sauvegarde-\d{4}-\d{2}-\d{2}\.zip$")
GARDER_LOCAL = 14
GARDER_PARTAGE = 30
# La configuration et la fiche du site sont sauvegardees SANS leurs secrets.
# Le jeton authentifie les postes : copie sur le partage, il permettrait a
# quiconque le lit d'envoyer de fausses mesures.
CONFIG = os.getenv("OCC_CONFIG") or configuration.FICHIER_DEFAUT or "/etc/occupation.env"
FICHE = os.path.join(DONNEES, "site.psd1")
SECRET = re.compile(r"TOKEN|JETON|PASS|SECRET|MOT_DE_PASSE", re.IGNORECASE)
# Propres a cette machine : jamais repris d'une sauvegarde.
PROPRES = {"OCC_PORT", "OCC_BIND", "OCC_BASE", "OCC_MAPPING_FICHIER", "OCC_CONFIG",
           "OCC_RAPPORTS", "OCC_JOURNAL_TEXTE", "OCC_JOURNAL_RAPPORT"}


def propre_a_linux(cle):
    """Le mode LDAP du collecteur ne sert que sous Linux : sous Windows, la
    liste des postes vient de l'export des salles de la machine. Repris d'une
    sauvegarde Linux vers Windows, il ferait interroger l'annuaire en double,
    avec un module absent."""
    return os.name == "nt" and (cle.startswith("OCC_LDAP_") or cle == "OCC_SALLE_REGEX")


def noter(message):
    """Affiche et garde dans sauvegarde.log : la tache planifiee n'a pas
    d'ecran."""
    print(message)
    try:
        os.makedirs(DONNEES, exist_ok=True)
        with open(JOURNAL, "a", encoding="utf-8") as fichier:
            fichier.write("%s  %s\n" % (datetime.now().strftime("%Y-%m-%d %H:%M:%S"), message))
    except OSError:
        pass


def lire_texte(chemin):
    try:
        with open(chemin, encoding="utf-8-sig") as fichier:
            return fichier.read()
    except OSError:
        return None


def cle_de(ligne):
    """La cle d'une ligne CLE=valeur, commentee ou non ; sinon None."""
    trouve = re.match(r"^\s*#?\s*([A-Za-z_][A-Za-z0-9_]*)\s*=", ligne)
    return trouve.group(1) if trouve else None


def sans_secrets(texte):
    """La configuration sans les lignes de ses secrets."""
    return "\n".join(l for l in texte.splitlines() if not (cle_de(l) and SECRET.search(cle_de(l)))) + "\n"


def sans_jeton(texte):
    """La fiche du site sans la ligne du jeton."""
    return "\n".join(l for l in texte.splitlines() if not re.match(r"^\s*Jeton\s*=", l, re.IGNORECASE)) + "\n"


def reprendre_reglages(texte, horodatage):
    """Reporte dans la configuration en place les reglages d'une sauvegarde :
    tout, sauf les secrets et ce qui est propre a cette machine. Pour une
    machine refaite, ou l'installation a pose un nouveau jeton."""
    repris = {}
    for ligne in texte.splitlines():
        ligne = ligne.strip()
        if not ligne or ligne.startswith("#") or "=" not in ligne:
            continue
        cle, valeur = ligne.split("=", 1)
        cle = cle.strip()
        if not SECRET.search(cle) and cle not in PROPRES and not propre_a_linux(cle):
            repris[cle] = valeur.strip()
    if not repris:
        noter("aucun reglage a reprendre dans cette sauvegarde")
        return
    actuel = lire_texte(CONFIG)
    lignes = actuel.splitlines() if actuel is not None else []
    if actuel is not None:
        shutil.copyfile(CONFIG, "%s.avant-restauration-%s" % (CONFIG, horodatage))
    faites = set()
    sortie = []
    for ligne in lignes:
        cle = cle_de(ligne)
        if cle in repris and cle not in faites:
            sortie.append("%s=%s" % (cle, repris[cle]))
            faites.add(cle)
        else:
            sortie.append(ligne)
    sortie += ["%s=%s" % (c, v) for c, v in repris.items() if c not in faites]
    # Ecrit a cote puis renomme : le fichier prend les droits du dossier.
    provisoire = CONFIG + ".tmp"
    with open(provisoire, "w", encoding="utf-8", newline="\r\n" if os.name == "nt" else "\n") as fichier:
        fichier.write("\n".join(sortie) + "\n")
    os.replace(provisoire, CONFIG)
    noter("reglages repris de la sauvegarde : %s" % ", ".join(sorted(repris)))


def verifier_base(chemin):
    """Leve une erreur si la base est illisible ou incomplete."""
    connexion = ouvrir_lecture(chemin)
    try:
        resultat = connexion.execute("PRAGMA integrity_check").fetchone()[0]
        if resultat != "ok":
            raise ValueError("base abimee : %s" % resultat)
        return connexion.execute("SELECT COUNT(*) FROM parc WHERE present = 1").fetchone()[0]
    finally:
        connexion.close()


def elaguer(dossier, garder):
    """Ne garde que les N sauvegardes les plus recentes (les autres fichiers
    du dossier ne sont jamais touches)."""
    noms = sorted(n for n in os.listdir(dossier) if MODELE.match(n))
    for nom in noms[:-garder] if len(noms) > garder else []:
        os.remove(os.path.join(dossier, nom))


def poser(source, cible):
    """Met source a la place de cible, par une COPIE creee dans le dossier
    de destination, puis renommee. Le fichier en herite les droits. Deplace
    depuis le dossier temporaire de l'administrateur qui restaure, il
    garderait les siens, verrouilles : sous Windows, le compte du rapport ne
    pourrait plus lire la base, et le rapport suivant echouerait sans
    bruit."""
    provisoire = cible + ".tmp"
    shutil.copyfile(source, provisoire)
    os.replace(provisoire, cible)


def copier(source, dossier, garder):
    os.makedirs(dossier, exist_ok=True)
    cible = os.path.join(dossier, os.path.basename(source))
    provisoire = cible + ".tmp"
    shutil.copyfile(source, provisoire)
    os.replace(provisoire, cible)
    elaguer(dossier, garder)
    return cible


def sauvegarder(base, partage, jour=None):
    jour = jour or datetime.now()
    nom = "chronos-sauvegarde-%s.zip" % jour.strftime("%Y-%m-%d")
    etat = {"horodatage": jour.isoformat(timespec="seconds"), "local": None,
            "partage": None, "erreur_partage": None, "postes": None}
    travail = tempfile.mkdtemp(prefix="chronos-sauvegarde-")
    try:
        # Copie coherente, collecteur en marche : l'API de sauvegarde de
        # SQLite, pas une copie de fichier (le journal WAL serait perdu).
        copie = os.path.join(travail, "occupation.sqlite")
        with closing(ouvrir_lecture(base)) as source, closing(sqlite3.connect(copie)) as destination:
            source.backup(destination)
        etat["postes"] = verifier_base(copie)

        archive = os.path.join(travail, nom)
        with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as z:
            z.write(copie, "occupation.sqlite")
            if os.path.exists(MAPPING):
                z.write(MAPPING, "mapping.json")
            salles = os.path.join(DONNEES, "salles.json")
            if os.path.exists(salles):
                z.write(salles, "salles.json")
            for cal in sorted(glob.glob(os.path.join(DONNEES, "calendriers", "*.json"))):
                z.write(cal, "calendriers/" + os.path.basename(cal))
            for chemin, nom, filtre in ((CONFIG, "reglages.env", sans_secrets), (FICHE, "site.psd1", sans_jeton)):
                texte = lire_texte(chemin)
                if texte is not None:
                    z.writestr(nom, filtre(texte))
        etat["local"] = copier(archive, DOSSIER_LOCAL, GARDER_LOCAL)
        noter("sauvegarde locale : %s (%d postes, %d Ko)"
              % (etat["local"], etat["postes"], os.path.getsize(archive) // 1024))

        if partage:
            if os.path.isdir(partage):
                try:
                    etat["partage"] = copier(archive, os.path.join(partage, "sauvegardes"), GARDER_PARTAGE)
                    noter("copie sur le partage : %s" % etat["partage"])
                except OSError as erreur:
                    etat["erreur_partage"] = str(erreur)
                    noter("copie sur le partage impossible : %s" % erreur)
            elif os.name == "nt":
                # Sous Windows, le partage est un chemin : s'il n'est pas
                # joignable, c'est une panne a signaler.
                etat["erreur_partage"] = "partage injoignable : %s" % partage
                noter("copie sur le partage impossible : %s injoignable" % partage)
            else:
                noter("partage %s : adresse pour smbclient, pas un dossier ; sauvegarde locale seulement" % partage)
    finally:
        shutil.rmtree(travail, ignore_errors=True)
    with open(ETAT, "w", encoding="utf-8") as fichier:
        json.dump(etat, fichier, ensure_ascii=False)
    return 2 if etat["erreur_partage"] else 0


class SansRedirection(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None     # la premiere reponse prouve deja une presence


def collecteur_repond():
    """Interroge le collecteur la ou il ecoute. Regle sur une adresse precise
    (OCC_BIND), il ne repond pas sur la boucle locale : la restauration le
    croirait arrete, et sous Linux il continuerait d'ecrire dans la base mise
    de cote."""
    port = os.getenv("OCC_PORT", "8080")
    hote = os.getenv("OCC_BIND", "").strip()
    if hote in ("", "0.0.0.0", "::"):
        hote = "127.0.0.1"
    if ":" in hote:
        hote = "[%s]" % hote
    ouvreur = urllib.request.build_opener(urllib.request.ProxyHandler({}), SansRedirection())
    try:
        reponse = ouvreur.open("http://%s:%s/sante" % (hote, port), timeout=3)
    except urllib.error.HTTPError as erreur:
        # Une erreur HTTP reste une reponse, notamment le 503 du journal
        # SQLite en panne. Ne jamais la confondre avec un collecteur arrete.
        reponse = erreur
    except Exception:
        return False
    try:
        reponse.close()
    except OSError:
        pass            # meme si fermer echoue, la reponse prouve une presence
    return True


def restaurer(archive, base, reglages=False):
    if collecteur_repond():
        raise RuntimeError("le collecteur repond : arretez-le avant de restaurer")
    travail = tempfile.mkdtemp(prefix="chronos-restauration-")
    try:
        with zipfile.ZipFile(archive) as z:
            if "occupation.sqlite" not in z.namelist():
                raise ValueError("pas de base dans %s" % archive)
            texte_reglages = None
            if reglages:
                if "reglages.env" in z.namelist():
                    texte_reglages = z.read("reglages.env").decode("utf-8-sig")
                else:
                    noter("pas de reglages dans cette sauvegarde (version anterieure) : a ressaisir")
            z.extract("occupation.sqlite", travail)
            if "mapping.json" in z.namelist():
                z.extract("mapping.json", travail)
            calendriers = [n for n in z.namelist() if n.startswith("calendriers/") and n.endswith(".json")]
            for n in calendriers:
                z.extract(n, travail)
        restauree = os.path.join(travail, "occupation.sqlite")
        postes = verifier_base(restauree)
        horodatage = datetime.now().strftime("%Y%m%d-%H%M%S")

        # La base actuelle est gardee, journal WAL compris : on l'y reverse
        # avant de la mettre de cote.
        if os.path.exists(base):
            controle = ouvrir_lecture(base)
            controle.close()
            connexion = sqlite3.connect(base)
            try:
                connexion.execute("PRAGMA wal_checkpoint(TRUNCATE)")
            finally:
                connexion.close()
            gardee = "%s.avant-restauration-%s" % (base, horodatage)
            os.replace(base, gardee)
            noter("base actuelle gardee : %s" % gardee)
        for suffixe in ("-wal", "-shm"):
            if os.path.exists(base + suffixe):
                os.remove(base + suffixe)
        poser(restauree, base)
        noter("base restauree depuis %s (%d postes)" % (archive, postes))

        extrait = os.path.join(travail, "mapping.json")
        if os.path.exists(extrait):
            if os.path.exists(MAPPING):
                shutil.copyfile(MAPPING, "%s.avant-restauration-%s" % (MAPPING, horodatage))
            poser(extrait, MAPPING)
            noter("liste des postes et des salles restauree")
        # Les calendriers : seulement ceux qui manquent, un calendrier en
        # place n'est jamais remplace.
        for n in calendriers:
            cible = os.path.join(DONNEES, "calendriers", os.path.basename(n))
            if not os.path.exists(cible):
                os.makedirs(os.path.dirname(cible), exist_ok=True)
                poser(os.path.join(travail, n), cible)
                noter("calendrier restaure : %s" % os.path.basename(n))
        if texte_reglages is not None:
            reprendre_reglages(texte_reglages, horodatage)
    finally:
        shutil.rmtree(travail, ignore_errors=True)
    return 0


def lister(partage):
    for titre, dossier in (("Sur cette machine", DOSSIER_LOCAL),
                           ("Sur le partage", os.path.join(partage, "sauvegardes") if partage else None)):
        if not dossier or not os.path.isdir(dossier):
            continue
        print("%s (%s) :" % (titre, dossier))
        for nom in sorted((n for n in os.listdir(dossier) if MODELE.match(n)), reverse=True):
            print("  %s  %6d Ko" % (nom, os.path.getsize(os.path.join(dossier, nom)) // 1024))
    return 0


def main():
    analyseur = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    analyseur.add_argument("--base", default=CHEMIN_DEFAUT)
    analyseur.add_argument("--partage", default=os.getenv("OCC_PARTAGE", "").strip())
    analyseur.add_argument("--liste", action="store_true", help="les sauvegardes disponibles")
    analyseur.add_argument("--restaurer", metavar="ZIP", help="remplacer la base par cette sauvegarde")
    analyseur.add_argument("--reglages", action="store_true",
                           help="avec --restaurer : reprendre aussi les reglages (machine refaite)")
    args = analyseur.parse_args()

    if args.liste:
        return lister(args.partage)
    try:
        if args.restaurer:
            return restaurer(args.restaurer, args.base, args.reglages)
        if not os.path.exists(args.base):
            noter("pas de base a sauvegarder : %s" % args.base)
            return 1
        return sauvegarder(args.base, args.partage)
    except Exception as erreur:
        # Distinct de l'echec d'une sauvegarde : la console ne signale que
        # celui-ci sur la ligne "Derniere sauvegarde".
        noter("%s : %s" % ("ECHEC de la restauration" if args.restaurer else "ECHEC", erreur))
        return 1


if __name__ == "__main__":
    sys.exit(main())
