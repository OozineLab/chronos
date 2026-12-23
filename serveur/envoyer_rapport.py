#!/usr/bin/env python3
"""
Rapport mensuel : production, depot sur un partage, envoi par courriel.

Portage de envoyer-rapport.sh et rapport-pdf.sh pour Windows, en Python
et bibliotheque standard pour tourner sous les deux systemes. L'installation Linux garde ses scripts shell tant qu'elle n'a pas
migre.

    python envoyer_rapport.py                  # mois ecoule + cumul, si pas deja fait
    python envoyer_rapport.py --forcer         # refait meme si deja envoye
    python envoyer_rapport.py --du X --au Y    # une periode precise, un seul rapport
    python envoyer_rapport.py --sans-envoi     # produit et depose, n'envoie rien
    python envoyer_rapport.py --sans-depot     # produit et envoie, ne depose rien
    python envoyer_rapport.py --depot-seul     # depose les rapports deja produits

COMPTES. Sous Windows, Edge refuse de demarrer sous le compte systeme : le
rapport tourne donc sous un compte local dedie, avec --sans-depot, car un
compte local n'a aucune identite sur le reseau. Le depot se fait a part, sous
le compte systeme, par --depot-seul : c'est le compte ordinateur de la machine
qui se presente au partage.

CLASSEMENT. Sur le partage, chaque rapport mensuel et chaque cumul est range
dans le dossier de son annee scolaire (2026-2027, d'aout a juillet), et rien
n'est jamais supprime : les annees passees restent consultables. Les rapports
deposes a plat par une version precedente y sont ranges au passage.

RATTRAPAGE. La tache planifiee le lance CHAQUE MATIN. Il ne fait rien si le
rapport du mois ecoule a ete produit et remis sans echec ; sinon il reessaie. Une
machine eteinte le 1er du mois envoie donc son rapport le jour ou elle
redemarre, sans dependre des options de rattrapage du planificateur.
Un mois ecoule SANS DONNEES (aout, hors calendrier) n'envoie rien, pas meme
le cumul : une marque occupation-mois-AAAA-MM.vide evite de recommencer.

Configuration, lue par configuration.py :

    OCC_MAIL_RAPPORT      destinataires du site, separes par des virgules
    OCC_MAIL_HIERARCHIE   destinataire commun a tous les sites (facultatif)
    OCC_MAIL_EXPEDITEUR   expediteur ; son domaine DOIT exister dans le DNS public
    OCC_SMTP_SERVEUR      relais facultatif ; sans lui, remise directe au
                          serveur de messagerie de chaque domaine destinataire
    OCC_SMTP_PORT         25 par defaut
    OCC_PARTAGE           dossier reseau de depot, facultatif
    OCC_NOM_SITE          nom du site dans l'objet du courriel
    OCC_RAPPORTS          dossier des rapports ; defaut : <donnees>/rapports
    OCC_CLASSEMENT_MINI   taille minimale d'une salle dans le classement du
                          courriel ; 5 par defaut, 1 pour garder tous les postes

Pieges evites : Edge n'imprime rien en session 0 avec --headless=new ; le serveur de
messagerie veut le domaine d'expediteur en EHLO, pas le nom de la machine ; un
test STARTTLS mal ecrit continue en clair et le serveur coupe.
"""

import argparse
import email.utils
import filecmp
import logging
import logging.handlers
import os
import re
import shutil
import smtplib
import ssl
import subprocess
import sys
import tempfile
from datetime import date, timedelta
from email.message import EmailMessage

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import configuration  # noqa: E402
from regles_calendrier import annee_scolaire  # noqa: E402
from resume_rapport import classement, invalider_resume  # noqa: E402

ICI = os.path.dirname(os.path.abspath(__file__))
DOSSIER_RAPPORTS = os.getenv("OCC_RAPPORTS", os.path.join(configuration.DOSSIER_DONNEES, "rapports"))
# Textes lus par la direction : accentues, comme le rapport lui-meme.
MOIS_FR = ["", "janvier", "février", "mars", "avril", "mai", "juin", "juillet",
           "août", "septembre", "octobre", "novembre", "décembre"]

log = logging.getLogger("rapport")


def journaliser():
    """Sortie console, et fichier sous Windows : une tache planifiee ne garde rien.

    Le fichier est dans le dossier des rapports, le seul ou le compte dedie au
    rapport a le droit d'ecrire ; la veille, sous le compte systeme, y ecrit
    aussi.
    """
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    chemin = os.getenv("OCC_JOURNAL_RAPPORT",
                       os.path.join(DOSSIER_RAPPORTS, "rapport.log") if os.name == "nt" else "")
    if chemin:
        try:
            os.makedirs(os.path.dirname(chemin) or ".", exist_ok=True)
            fichier = logging.handlers.RotatingFileHandler(chemin, maxBytes=1024 * 1024, backupCount=3,
                                                           encoding="utf-8")
            fichier.setFormatter(logging.Formatter("%(asctime)s %(levelname)s %(message)s"))
            logging.getLogger().addHandler(fichier)
        except OSError as erreur:
            log.warning("journal %s impossible : %s", chemin, erreur)


# ----------------------------------------------------------------- periodes

def periodes_mensuelles(aujourdhui):
    """Le mois ecoule, puis le cumul depuis la rentree."""
    premier = aujourdhui.replace(day=1)
    fin_mois = premier - timedelta(days=1)
    debut_mois = fin_mois.replace(day=1)
    return [
        {"etiquette": "mois-%s" % debut_mois.strftime("%Y-%m"),
         "libelle": "Mois de %s %d" % (MOIS_FR[debut_mois.month], debut_mois.year),
         "du": debut_mois, "au": fin_mois},
        {"etiquette": "annee-au-%s" % aujourdhui.isoformat(),
         "libelle": "Depuis la rentrée", "du": None, "au": None},
    ]


# ------------------------------------------------------------------- PDF

def trouver_edge():
    for base in (os.environ.get("ProgramFiles(x86)"), os.environ.get("ProgramFiles")):
        if base:
            chemin = os.path.join(base, "Microsoft", "Edge", "Application", "msedge.exe")
            if os.path.isfile(chemin):
                return chemin
    return None


def html_vers_pdf(html, pdf):
    """Imprime le HTML en PDF. Renvoie True si le PDF existe et n'est pas vide.

    Sous Windows, par Edge. --headless=old a d'abord contourne l'echec du
    nouveau mode en session 0, celle d'une tache planifiee sous le compte
    systeme. Sur Edge 153, les deux modes echouent en session 0 (code 1002,
    aucun fichier) et reussissent en session interactive : le drapeau ne suffit
    plus, voir le journal. --dump-dom marche dans les deux cas, donc il ne
    revele rien : seule la presence du fichier fait foi. Sous Linux,
    WeasyPrint, comme avant.
    """
    if os.path.exists(pdf):
        os.remove(pdf)
    if os.name == "nt":
        edge = trouver_edge()
        if not edge:
            log.error("Edge introuvable : pas de PDF")
            return False
        profil = os.path.join(DOSSIER_RAPPORTS, ".profil-edge")
        commande = [edge, "--headless=old", "--no-sandbox", "--disable-gpu",
                    "--no-first-run", "--user-data-dir=" + profil,
                    # En-tete et pied d'Edge (date, titre, adresse file:/// du
                    # fichier sur le serveur) : --print-to-pdf-no-header est
                    # ignore depuis au moins Edge 153, --no-pdf-header-footer
                    # le remplace. L'ancien reste pour les versions anterieures.
                    "--no-pdf-header-footer", "--print-to-pdf-no-header",
                    "--print-to-pdf=" + pdf,
                    "file:///" + os.path.abspath(html).replace("\\", "/")]
    else:
        weasy = "/opt/occupation/venv/bin/weasyprint"
        commande = [weasy if os.path.exists(weasy) else "weasyprint", html, pdf]
    try:
        r = subprocess.run(commande, capture_output=True, timeout=180)
    except (OSError, subprocess.TimeoutExpired) as erreur:
        log.error("impression PDF impossible : %s", erreur)
        return False
    if os.path.isfile(pdf) and os.path.getsize(pdf) > 0:
        return True
    # La raison de l'echec est dans ce que le moteur a ecrit : sans elle, le
    # journal ne dit que "PDF non produit" et il faut tout rejouer a la main.
    brut = r.stderr or r.stdout or b""
    try:
        sortie = brut.decode("utf-8").strip()
    except UnicodeDecodeError:              # Edge ecrit ses messages Windows en page de code locale
        sortie = brut.decode("mbcs" if os.name == "nt" else "latin-1", "replace").strip()
    log.error("le moteur PDF a rendu le code %s sans produire de fichier%s", r.returncode,
              " : " + sortie[-800:] if sortie else ", sans rien ecrire")
    return False


# ------------------------------------------------------------- production

def produire(periode):
    """Produit HTML, CSV et PDF d'une periode. Renvoie la liste des fichiers."""
    os.makedirs(DOSSIER_RAPPORTS, exist_ok=True)
    base = os.path.join(DOSSIER_RAPPORTS, "occupation-" + periode["etiquette"])
    commande = [sys.executable, os.path.join(ICI, "rapport.py"),
                "--sortie", base + ".html", "--csv", base + ".csv", "--resume-json"]
    if periode["du"]:
        commande += ["--du", periode["du"].isoformat()]
    if periode["au"]:
        commande += ["--au", periode["au"].isoformat()]
    invalider_resume(base + ".csv")
    r = subprocess.run(commande, capture_output=True, text=True, timeout=600)
    if r.returncode == 3:
        # Periode sans aucune donnee : ce n'est pas une panne. Le mois d'aout,
        # hors calendrier scolaire, est dans ce cas chaque annee.
        periode["vide"] = True
        log.info("%s : aucune donnee sur la periode", periode["libelle"])
        return []
    if r.returncode != 0:
        log.error("rapport %s impossible : %s", periode["libelle"], (r.stderr or r.stdout).strip()[-400:])
        return []
    premiere = r.stdout.strip().splitlines()[0] if r.stdout.strip() else ""
    # rapport.py ecrit "<chemin du HTML> : <resume>" : le chemin reste au
    # journal, le courriel ne garde que le resume.
    periode["resume"] = re.sub(r"^.*?\.html\s*:\s*", "", premiere)
    fichiers = []
    if html_vers_pdf(base + ".html", base + ".pdf"):
        fichiers.append(base + ".pdf")
    else:
        # Le CSV part quand meme, mais le PDF est le format lu par la
        # hierarchie : son absence doit se voir, dans le courriel et dans le
        # code de retour de la tache.
        periode["sans_pdf"] = True
        log.error("PDF non produit pour %s : seul le CSV part", periode["libelle"])
    fichiers.append(base + ".csv")
    log.info("%s : %s", periode["libelle"], premiere)
    return fichiers


# -------------------------------------------------------------------- depot

RE_RAPPORT = re.compile(r"^occupation-(?:mois-(\d{4})-(\d{2})|annee-au-(\d{4})-(\d{2})-(\d{2}))\.")


def annee_du_rapport(nom):
    """Annee scolaire d'un rapport mensuel ou d'un cumul, d'apres son nom.

    Le cumul "annee-au-J" couvre jusqu'a la veille de J : celui du 1er aout
    est le bilan de l'annee qui s'acheve, pas le debut de la suivante.
    None pour tout autre fichier.
    """
    m = RE_RAPPORT.match(nom)
    if not m:
        return None
    if m.group(1):
        return annee_scolaire(date(int(m.group(1)), int(m.group(2)), 1))
    return annee_scolaire(date(int(m.group(3)), int(m.group(4)), int(m.group(5))) - timedelta(days=1))


def cible_partage(partage, nom):
    """Chemin d'un rapport sur le partage, dans le dossier de son annee."""
    annee = annee_du_rapport(nom)
    dossier = os.path.join(partage, annee) if annee else partage
    os.makedirs(dossier, exist_ok=True)
    return os.path.join(dossier, nom)


def ranger_partage(partage):
    """Range dans leur annee les rapports deposes a plat par une version
    precedente. Un doublon identique deja range est retire ; un doublon
    different est laisse en place : on ne detruit jamais un rapport."""
    ranges = 0
    for nom in sorted(os.listdir(partage)):
        source = os.path.join(partage, nom)
        if not os.path.isfile(source) or not annee_du_rapport(nom):
            continue
        cible = cible_partage(partage, nom)
        if not os.path.exists(cible):
            os.replace(source, cible)
            ranges += 1
        elif filecmp.cmp(source, cible, shallow=False):
            os.remove(source)
            ranges += 1
    if ranges:
        log.info("%d rapport(s) range(s) par annee scolaire sur %s", ranges, partage)


def deposer(fichiers, partage):
    """Copie les rapports sur un partage. Un echec n'empeche jamais l'envoi.

    Sous Windows, sous le compte systeme d'une machine du domaine, c'est le
    COMPTE ORDINATEUR qui se presente au partage : il suffit de lui donner le
    droit d'ecriture, sans aucun mot de passe a stocker.
    """
    if not partage:
        return
    try:
        for chemin in fichiers:
            shutil.copy2(chemin, cible_partage(partage, os.path.basename(chemin)))
        log.info("rapports deposes sur %s", partage)
    except OSError as erreur:
        log.warning("depot sur %s impossible, le courriel part quand meme : %s", partage, erreur)


def depot_seul(partage):
    """Recopie sur le partage les rapports mensuels absents ou differents.

    Lance chaque matin sous le compte systeme, apres le rapport : il rattrape
    aussi un partage qui etait injoignable le jour de l'envoi.
    """
    if not partage:
        log.info("aucun partage configure (OCC_PARTAGE) : rien a deposer")
        return 0
    if not os.path.isdir(DOSSIER_RAPPORTS):
        log.info("aucun rapport produit pour l'instant : rien a deposer")
        return 0
    copies = 0
    try:
        ranger_partage(partage)
        for nom in sorted(os.listdir(DOSSIER_RAPPORTS)):
            if not (nom.startswith(("occupation-mois-", "occupation-annee-au-"))
                    and nom.endswith((".pdf", ".csv"))):
                continue
            source = os.path.join(DOSSIER_RAPPORTS, nom)
            cible = cible_partage(partage, nom)
            if os.path.exists(cible) and os.path.getsize(cible) == os.path.getsize(source):
                continue
            shutil.copy2(source, cible)
            copies += 1
    except OSError as erreur:
        log.error("depot sur %s impossible : %s", partage, erreur)
        return 1
    if copies:
        log.info("%d rapport(s) depose(s) sur %s", copies, partage)
    return 0


# ------------------------------------------------------------------ courriel

def destinataires():
    """Liste du site, puis destinataire hierarchique, sans doublon."""
    brut = ",".join(filter(None, [os.getenv("OCC_MAIL_RAPPORT", ""), os.getenv("OCC_MAIL_HIERARCHIE", "")]))
    vus, liste = set(), []
    for adresse in re.split(r"[,;]", brut):
        adresse = adresse.strip()
        if adresse and adresse.lower() not in vus:
            vus.add(adresse.lower())
            liste.append(adresse)
    return liste


def serveur_mx(domaine):
    """Serveur de messagerie d'un domaine, sans bibliotheque DNS.

    La bibliotheque standard de Python ne sait pas lire un enregistrement MX.
    Sous Windows, on le demande a Resolve-DnsName, qui renvoie des OBJETS : rien
    ne depend de la langue du systeme. A defaut de MX, la norme dit d'essayer
    le domaine lui-meme.
    """
    if not re.fullmatch(r"[A-Za-z0-9.-]+", domaine):
        raise ValueError("domaine invalide : %r" % domaine)
    try:
        if os.name == "nt":
            script = ("(Resolve-DnsName -Name '%s' -Type MX -ErrorAction Stop | "
                      "Where-Object { $_.Type -eq 'MX' } | Sort-Object Preference | "
                      "Select-Object -First 1).NameExchange" % domaine)
            r = subprocess.run(["powershell", "-NoProfile", "-NonInteractive", "-Command", script],
                               capture_output=True, text=True, timeout=30)
            nom = r.stdout.strip()
        else:
            r = subprocess.run(["dig", "+short", "MX", domaine], capture_output=True, text=True, timeout=30)
            lignes = sorted(l.split() for l in r.stdout.splitlines() if len(l.split()) == 2)
            nom = lignes[0][1].rstrip(".") if lignes else ""
    except (OSError, subprocess.TimeoutExpired):
        nom = ""
    return nom or domaine


def remettre(message, expediteur, liste):
    """Remet le message, par le relais s'il y en a un, sinon domaine par domaine."""
    domaine_exp = expediteur.rsplit("@", 1)[-1]
    port = int(os.getenv("OCC_SMTP_PORT", "25"))
    relais = os.getenv("OCC_SMTP_SERVEUR", "").strip()
    if relais:
        lots = {relais: liste}
    else:
        lots = {}
        for adresse in liste:
            lots.setdefault(serveur_mx(adresse.rsplit("@", 1)[-1]), []).append(adresse)
    def envoyer(serveur, adresses, verifier):
        # Le domaine d'expediteur en EHLO, jamais le nom de la machine : un
        # nom interne inconnu du DNS public fait rejeter le message.
        with smtplib.SMTP(serveur, port, local_hostname=domaine_exp, timeout=60) as smtp:
            smtp.ehlo()
            if smtp.has_extn("starttls"):
                contexte = ssl.create_default_context()
                if not verifier:
                    contexte.check_hostname = False
                    contexte.verify_mode = ssl.CERT_NONE
                smtp.starttls(context=contexte)
                smtp.ehlo()
            code, reponse = smtp.mail(expediteur)
            if code != 250:
                raise smtplib.SMTPSenderRefused(code, reponse, expediteur)
            refuses = []
            for adresse in adresses:
                code, reponse = smtp.rcpt(adresse)
                if code not in (250, 251):
                    refuses.append(adresse)
                    log.error("destinataire refuse par %s : %s (%d %s)", serveur, adresse, code,
                              reponse.decode(errors="replace"))
            if len(refuses) == len(adresses):
                smtp.rset()
                raise smtplib.SMTPRecipientsRefused({a: (0, b"") for a in adresses})
            code, reponse = smtp.data(message.as_bytes())
            if code != 250:
                raise smtplib.SMTPDataError(code, reponse)
            return reponse.decode(errors="replace").strip(), refuses

    echecs = []
    for serveur, adresses in lots.items():
        try:
            try:
                reponse, refuses = envoyer(serveur, adresses, verifier=True)
            except ssl.SSLCertVerificationError as erreur:
                # Comme Postfix sur l'installation Linux (smtp_tls_security_level
                # = may) : entre serveurs de messagerie, le certificat n'est pas
                # verifie, ce qui n'empeche pas le chiffrement. Certains relais
                # internes presentent un certificat non verifiable (autre nom,
                # autorite inconnue). On chiffre quand meme, sans verifier, et
                # on le dit.
                log.warning("certificat de %s non verifiable (%s) : envoi chiffre sans verification, "
                            "comme le fait Postfix entre serveurs", serveur, erreur.verify_message)
                reponse, refuses = envoyer(serveur, adresses, verifier=False)
            # La reponse du serveur ("250 2.0.0 Ok: queued as ...") est ce qu'on
            # demandera pour retrouver le message chez le destinataire.
            log.info("courriel remis a %s pour %s : %s", serveur,
                     ", ".join(a for a in adresses if a not in refuses), reponse)
            echecs.extend(refuses)
        except (OSError, smtplib.SMTPException) as erreur:
            log.error("remise a %s impossible pour %s : %s", serveur, ", ".join(adresses), erreur)
            echecs.extend(adresses)
    return echecs


def entetes(message):
    """Date et Message-ID : sous Linux, le Postfix local les ajoutait a tout
    message soumis. En remise directe, personne ne les ajoute, et leur absence
    fait retarder ou classer en indesirable (MISSING_DATE, MISSING_MID).
    L'heure est celle de l'envoi, jamais celle de --aujourdhui."""
    domaine = os.getenv("OCC_MAIL_EXPEDITEUR", "").strip().rsplit("@", 1)[-1] or None
    message["Date"] = email.utils.formatdate(localtime=True)
    message["Message-ID"] = email.utils.make_msgid(domain=domaine)


def nom_affichage(role, site):
    """En-tete From avec un nom lisible : "Chronos - <role> (<site>)" <adresse>."""
    nom = "Chronos - %s%s" % (role, " (%s)" % site if site else "")
    return email.utils.formataddr((nom, os.getenv("OCC_MAIL_EXPEDITEUR", "").strip()))


def composer(periodes, fichiers, liste):
    site = os.getenv("OCC_NOM_SITE", "").strip()
    message = EmailMessage()
    # Un nom d'affichage : l'adresse seule, sur un domaine technique, a l'air
    # d'un hameconnage pour qui n'est pas technicien. L'enveloppe, qui compte
    # pour SPF et DMARC, ne change pas.
    message["From"] = nom_affichage("Occupation des salles", site)
    message["To"] = ", ".join(liste)
    message["Subject"] = "Occupation des salles" + (" - " + site if site else "")
    entetes(message)
    corps = ["Rapports d'occupation des salles" + (" du site " + site if site else "") + ".", ""]
    corps += ["%s : %s" % (p["libelle"], p.get("resume", "")) for p in periodes if p.get("resume")]
    mini = int(os.getenv("OCC_CLASSEMENT_MINI", "5"))
    for chemin in fichiers:
        if chemin.endswith(".csv"):
            libelle = next((p["libelle"] for p in periodes if p["etiquette"] in chemin), "")
            try:
                corps += classement(chemin, libelle, mini)
            except Exception as erreur:          # le courriel part quand meme
                corps += ["", "(classement indisponible : %s)" % erreur]
            break
    if any(p.get("sans_pdf") for p in periodes):
        corps += ["", "ATTENTION : au moins un rapport est incomplet. Les fichiers disponibles sont joints ;",
                  "la cause est dans le journal rapport.log du collecteur."]
    else:
        corps += ["", "Chaque rapport est joint en PDF, à lire, et en CSV, à exploiter dans un tableur."]
    corps += ["", "-- ", "Chronos, collecteur d'occupation des salles."]
    # Quoted-printable : accentue, mais en 7 bits, accepte par tout serveur.
    message.set_content("\n".join(corps), cte="quoted-printable")
    for chemin in fichiers:
        sous_type = "pdf" if chemin.endswith(".pdf") else "csv"
        principal = "application" if sous_type == "pdf" else "text"
        with open(chemin, "rb") as f:
            message.add_attachment(f.read(), maintype=principal, subtype=sous_type,
                                   filename=os.path.basename(chemin))
    return message


# ---------------------------------------------------------------------- main

def envoi_confirme(chemin, etiquette):
    """Un CSV ne prouve pas l'envoi : seule notre marque complete le confirme."""
    try:
        with open(chemin, encoding="ascii") as fichier:
            if fichier.read(128) == etiquette + "\n":
                return True
    except FileNotFoundError:
        return False
    except UnicodeError:
        pass
    log.warning("preuve d'envoi illisible : le mois sera retente")
    return False


def poser_marque(chemin, texte):
    """Publie la marque entiere, dans le meme dossier, ou ne publie rien."""
    os.makedirs(os.path.dirname(chemin), exist_ok=True)
    temporaire = None
    try:
        with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", newline="\n",
                                         dir=os.path.dirname(chemin), delete=False) as fichier:
            temporaire = fichier.name
            fichier.write(texte)
            fichier.flush()
            os.fsync(fichier.fileno())
        os.replace(temporaire, chemin)
    finally:
        if temporaire is not None and os.path.exists(temporaire):
            os.remove(temporaire)


def main():
    analyseur = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    analyseur.add_argument("--du", type=date.fromisoformat)
    analyseur.add_argument("--au", type=date.fromisoformat)
    analyseur.add_argument("--forcer", action="store_true", help="refaire meme si deja envoye")
    analyseur.add_argument("--sans-envoi", action="store_true", help="produire et deposer, sans courriel")
    analyseur.add_argument("--sans-depot", action="store_true", help="produire et envoyer, sans depot")
    analyseur.add_argument("--depot-seul", action="store_true",
                           help="deposer sur le partage les rapports deja produits, et rien d'autre")
    analyseur.add_argument("--aujourdhui", type=date.fromisoformat, help=argparse.SUPPRESS)  # pour les essais
    args = analyseur.parse_args()
    journaliser()
    if configuration.FICHIER_LU:
        log.info("configuration lue dans %s", configuration.FICHIER_LU)

    if args.depot_seul:
        return depot_seul(os.getenv("OCC_PARTAGE", "").strip())

    aujourdhui = args.aujourdhui or date.today()
    marque_envoi = None
    if args.du or args.au:
        periodes = [{"etiquette": "periode-%s" % aujourdhui.isoformat(), "libelle": "Période demandée",
                     "du": args.du, "au": args.au}]
    else:
        periodes = periodes_mensuelles(aujourdhui)
        # Rattrapage : lance chaque matin, ne travaille que si le mois ecoule
        # n'a pas encore ete traite. Deux temoins : la preuve d'envoi, ou la
        # marque d'un mois sans donnees. Sans cette marque, un mois vide ne
        # laissait jamais de CSV, et le cumul repartait CHAQUE MATIN, du 1er au
        # 30 septembre de chaque annee (aout est toujours vide).
        marque_envoi = os.path.join(DOSSIER_RAPPORTS, "occupation-%s.envoye" % periodes[0]["etiquette"])
        marque_vide = os.path.join(DOSSIER_RAPPORTS, "occupation-%s.vide" % periodes[0]["etiquette"])
        if not args.forcer and (envoi_confirme(marque_envoi, periodes[0]["etiquette"])
                                or os.path.exists(marque_vide)):
            log.info("mois ecoule deja traite : rien a faire")
            return 0
        # --forcer repart sans ancienne preuve, meme avec --sans-envoi :
        # une tentative echouee ne doit pas rester couverte par un succes passe.
        for marque in (marque_envoi, marque_vide):
            try:
                os.remove(marque)
            except FileNotFoundError:
                pass

    fichiers = []
    incomplet = False
    for periode in periodes:
        produits = produire(periode)
        fichiers += produits
        if periode.get("sans_pdf") or (not produits and not periode.get("vide")):
            incomplet = True
            periode["sans_pdf"] = True
        # Mois ecoule sans donnees : pas de courriel du tout, ni a la
        # hierarchie. Un rapport vide n'apprend rien, et le cumul partira le
        # mois suivant. La marque evite de recommencer demain.
        if periode.get("vide") and not (args.du or args.au) and periode is periodes[0]:
            poser_marque(marque_vide, "%s : aucune donnee, aucun rapport envoye.\n" % periode["libelle"])
            log.info("%s sans donnees : aucun courriel, marque posee (%s)",
                     periode["libelle"], os.path.basename(marque_vide))
            return 0
    if not fichiers:
        log.error("aucun rapport produit : rien n'est envoye")
        return 1

    if not args.sans_depot:
        deposer(fichiers, os.getenv("OCC_PARTAGE", "").strip())
    # Un rapport sans PDF est un echec, meme si le reste part : la tache doit
    # le montrer, sinon la panne se repete chaque mois sans que personne le voie.
    if args.sans_envoi:
        log.info("envoi desactive (--sans-envoi) : %d fichiers produits", len(fichiers))
        return 1 if incomplet else 0
    liste = destinataires()
    expediteur = os.getenv("OCC_MAIL_EXPEDITEUR", "").strip()
    if not liste or "@" not in expediteur:
        log.error("OCC_MAIL_RAPPORT ou OCC_MAIL_EXPEDITEUR manquant : rien n'est envoye")
        return 1
    echecs = remettre(composer(periodes, fichiers, liste), expediteur, liste)
    if echecs or incomplet:
        return 1
    if marque_envoi is not None:
        try:
            poser_marque(marque_envoi, periodes[0]["etiquette"] + "\n")
        except OSError:
            # SMTP peut avoir accepte le message : un prochain essai risque
            # un doublon, mais on ne pretend pas avoir enregistre la preuve.
            log.error("courriel remis mais preuve d'envoi non enregistree : risque de nouvel envoi")
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
