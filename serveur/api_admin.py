#!/usr/bin/env python3
"""
API d'administration du collecteur : demander un rapport, suivre sa production
et consulter les rapports qui existent, depuis un outil d'administration
tiers (facultatif), sans ouvrir de session sur la machine.

Elle ne change rien pour les postes : les routes /occupation, /sante et
/mapping restent celles du collecteur. Tout ce qui est ici commence par
/admin/ et reste INACTIF tant que deux reglages ne sont pas poses :

    OCC_TOKEN_ADMIN   jeton d'administration, d'au moins 24 caracteres. Il est
                      DISTINCT de OCC_TOKEN : celui-ci est lisible par tout le
                      domaine (NETLOGON), il ne doit jamais ouvrir cette API.
    OCC_ADMIN_IPS     adresses (ou reseaux) autorisees, separees par des
                      virgules : 10.20.0.30 ou 10.20.0.0/24. Une machine
                      qui n'y figure pas est refusee, jeton ou non.

Routes (reponses en JSON, sauf le contenu d'un rapport) :

    POST /admin/rapport          {"du": "2026-09-01", "au": "2026-09-30", "envoyer": false}
                                 lance la production (202), ou 409 si une demande est deja en cours
    GET  /admin/rapport/etat     aucune | en_cours | termine | expire, et le resultat
    GET  /admin/rapport/etat?id=... suivi d'une demande precise (id du POST)
    GET  /admin/rapports         les rapports presents sur la machine, du plus recent au plus ancien
    GET  /admin/rapports/<nom>   le PDF ou le CSV d'un rapport
    POST /admin/rapports/<nom>/supprimer
                                 supprime UN fichier de rapport produit a la demande
                                 (occupation-demande-...) ; refuse (403) tout autre rapport,
                                 et (409) tant qu'une demande n'est pas surement terminee

SIGNATURE. Le jeton ne circule jamais : le collecteur parle en HTTP clair.
Chaque requete porte trois en-tetes,

    X-Time        l'heure de l'appelant, en secondes depuis 1970
    X-Nonce       un texte unique par requete : 8 a 64 lettres ou chiffres
    X-Signature   HMAC-SHA256 du jeton, en hexadecimal, sur le texte
                  "METHODE\\nchemin\\nX-Time\\nX-Nonce\\nSHA-256 du corps en hexadecimal"
                  (le chemin est celui de la requete, requete eventuelle comprise ;
                  le corps est vide pour un GET)

L'heure ne doit pas s'ecarter de plus de deux minutes de celle du serveur, et
un nonce deja vu est refuse : une requete interceptee ne peut pas etre
rejouee, par exemple pour relancer un rapport.

Le rapport est produit par la tache planifiee "Chronos - rapport a la demande"
(demande_rapport.py, sous le compte du rapport), exactement comme depuis la
console Chronos : le collecteur ne fait qu'ecrire la demande et lancer la tache.
Windows seulement : Edge n'imprime le PDF que sous ce compte.
"""

import hashlib
import hmac
import ipaddress
import json
import logging
import os
import re
import subprocess
import threading
import time
from datetime import date

import configuration
from regles_calendrier import annee_de_periode
from protocole_rapport import Protocole, Occupe, LancementIncertain, LancementRefuse, verrou

log = logging.getLogger("occupation")

DOSSIER_RAPPORTS = os.getenv("OCC_RAPPORTS", os.path.join(configuration.DOSSIER_DONNEES, "rapports"))
DEMANDE = os.path.join(configuration.DOSSIER_DONNEES, "demande-rapport.json")
RESULTAT = os.path.join(DOSSIER_RAPPORTS, "demande-rapport.resultat.json")
TACHE_DEMANDE = "Chronos - rapport a la demande"

JETON_MINI = 24                 # caracteres
ECART_HORLOGE = 120             # secondes tolerees entre l'appelant et le serveur
CORPS_MAX = 4096
TAILLE_MAX_FICHIER = 60_000_000
PERIODE_MAX = 400               # jours

RE_RAPPORT = re.compile(r"^occupation-(?:(mois)-\d{4}-\d{2}|(annee-au)-\d{4}-\d{2}-\d{2}"
                        r"|(demande)-\d{4}-\d{2}-\d{2}-au-\d{4}-\d{2}-\d{2})\.(pdf|csv)$")
RE_NONCE = re.compile(r"^[A-Za-z0-9]{8,64}$")
RE_FICHIER = re.compile(r"^/admin/rapports/([A-Za-z0-9._-]{1,120})$")
RE_SUPPRESSION = re.compile(r"^/admin/rapports/([A-Za-z0-9._-]{1,120})/supprimer$")
TYPES = {"mois": "mois", "annee-au": "cumul", "demande": "demande"}
MIME = {"pdf": "application/pdf", "csv": "text/csv; charset=utf-8"}

_verrou = threading.Lock()
_nonces_vus = {}                # nonce -> heure d'expiration : une requete ne sert qu'une fois
_reseaux = None                 # reseaux autorises, lus une fois
_jeton = ""


# ----------------------------------------------------------------- reglages
def configurer():
    """Lit OCC_TOKEN_ADMIN et OCC_ADMIN_IPS. Renvoie un texte a journaliser.

    L'API ne s'active que si les deux sont presents et valides. Un reglage
    present mais faux la laisse INACTIVE, avec la raison : refuser vaut mieux
    qu'ouvrir sur une valeur devinee.
    """
    global _reseaux, _jeton
    _reseaux, _jeton = None, ""
    jeton = os.getenv("OCC_TOKEN_ADMIN", "").strip()
    brut = os.getenv("OCC_ADMIN_IPS", "").strip()
    if not jeton and not brut:
        return "API d'administration inactive (ni OCC_TOKEN_ADMIN ni OCC_ADMIN_IPS)"
    if len(jeton) < JETON_MINI:
        return "API d'administration INACTIVE : OCC_TOKEN_ADMIN absent ou de moins de %d caracteres" % JETON_MINI
    reseaux = []
    for morceau in re.split(r"[,;\s]+", brut):
        if not morceau:
            continue
        try:
            reseaux.append(ipaddress.ip_network(morceau, strict=False))
        except ValueError:
            return "API d'administration INACTIVE : adresse invalide dans OCC_ADMIN_IPS (%r)" % morceau
    if not reseaux:
        return "API d'administration INACTIVE : OCC_ADMIN_IPS est vide (aucune machine autorisee)"
    _reseaux, _jeton = reseaux, jeton
    return "API d'administration active, reservee a : %s" % ", ".join(str(r) for r in reseaux)


def actif():
    return bool(_jeton and _reseaux)


# ------------------------------------------------------------- authentification
def signature(jeton, methode, chemin, horodatage, nonce, corps):
    """Signature d'une requete : voir l'en-tete de ce fichier."""
    message = "\n".join((methode.upper(), chemin, str(horodatage), nonce, hashlib.sha256(corps).hexdigest()))
    return hmac.new(jeton.encode("utf-8"), message.encode("utf-8"), hashlib.sha256).hexdigest()


def authentifier(adresse, methode, chemin, en_tetes, corps, maintenant=None):
    """None si la requete est autorisee, sinon (code, charge JSON)."""
    maintenant = time.time() if maintenant is None else maintenant
    if not actif():
        return 404, {"erreur": "inconnu"}                  # rien ne trahit l'existence de l'API
    try:
        ip = ipaddress.ip_address(adresse)
    except ValueError:
        return 403, {"erreur": "adresse"}
    if not any(ip in reseau for reseau in _reseaux):
        return 403, {"erreur": "adresse"}
    try:
        horodatage = int(en_tetes.get("X-Time", ""))
    except ValueError:
        return 403, {"erreur": "signature"}
    if abs(maintenant - horodatage) > ECART_HORLOGE:
        # L'heure du serveur aide a diagnostiquer une horloge qui derive.
        return 403, {"erreur": "horloge", "heure_serveur": int(maintenant)}
    nonce = en_tetes.get("X-Nonce", "")
    if not RE_NONCE.match(nonce):
        return 403, {"erreur": "signature"}
    recue = en_tetes.get("X-Signature", "").strip().lower()
    attendue = signature(_jeton, methode, chemin, horodatage, nonce, corps)
    if not hmac.compare_digest(recue, attendue):
        return 403, {"erreur": "signature"}
    with _verrou:                       # seulement apres la signature : un inconnu ne remplit pas la memoire
        for vieux in [n for n, fin in _nonces_vus.items() if fin < maintenant]:
            del _nonces_vus[vieux]
        if nonce in _nonces_vus:
            return 403, {"erreur": "rejeu"}
        _nonces_vus[nonce] = maintenant + 2 * ECART_HORLOGE
    return None


# --------------------------------------------------------------- les rapports
def liste():
    """Les rapports presents sur la machine, du plus recent au plus ancien."""
    rapports = []
    try:
        noms = os.listdir(DOSSIER_RAPPORTS)
    except OSError:
        noms = []
    for nom in noms:
        m = RE_RAPPORT.match(nom)
        if not m:
            continue
        try:
            info = os.stat(os.path.join(DOSSIER_RAPPORTS, nom))
        except OSError:
            continue
        genre = next(TYPES[g] for g in m.groups()[:3] if g)
        rapports.append({"nom": nom, "type": genre, "ext": m.group(4), "taille": info.st_size, "modifie": int(info.st_mtime)})
    rapports.sort(key=lambda r: (r["modifie"], r["nom"]), reverse=True)
    # "suppression" annonce que ce collecteur sait supprimer un rapport a la demande : une console
    # peut ainsi proposer la suppression sans l'essayer sur un collecteur plus ancien (404)
    return {"rapports": rapports[:500], "demande": etat(), "suppression": True}


def servir(h, nom):
    """Envoie le contenu d'un rapport. Le nom doit etre exactement celui d'un rapport de Chronos."""
    m = RE_RAPPORT.match(nom)
    chemin = os.path.join(DOSSIER_RAPPORTS, nom)
    if not m or not os.path.isfile(chemin):
        h._repondre(404, {"erreur": "inconnu"})
        return
    taille = os.path.getsize(chemin)
    if taille > TAILLE_MAX_FICHIER:
        h._repondre(413, {"erreur": "trop volumineux"})
        return
    h.send_response(200)
    h.send_header("Content-Type", MIME[m.group(4)])
    h.send_header("Content-Length", str(taille))
    h.send_header("Content-Disposition", 'inline; filename="%s"' % nom)
    h.end_headers()
    with open(chemin, "rb") as f:
        while True:
            morceau = f.read(65536)
            if not morceau:
                break
            h.wfile.write(morceau)


def _refus_suppression(suivi):
    """None si la suppression peut avoir lieu, sinon (409, charge) : la derniere demande n'est pas sure d'etre finie.

    "expire" veut seulement dire qu'aucun resultat fiable n'est connu : la tache peut durer
    plus longtemps et ecrire encore. Seuls "aucune" et "termine" sont certains.
    """
    if suivi["etat"] in ("aucune", "termine"):
        return None
    if suivi["etat"] == "en_cours":
        return 409, {"erreur": "en_cours", "message": "un rapport est en cours de production : attendre sa fin", "etat": suivi}
    return 409, {"erreur": "incertain", "message": "on ne peut pas savoir si la dernière demande est finie : voir rapport.log "
                 "sur la machine, puis libérer la réservation après vérification", "etat": suivi}


def supprimer(nom):
    """Supprime UN fichier de rapport produit a la demande. Renvoie (code HTTP, charge JSON).

    Seuls les rapports "occupation-demande-..." peuvent partir : les rapports mensuels et les
    cumuls sont l'historique que le lycee garde et que Chronos reproduit chaque mois, jamais
    supprimes par cette route. Le nom doit etre exactement celui d'un rapport de Chronos (aucun
    separateur de chemin possible).

    La tache ecrit dans ce dossier : le controle du suivi et la suppression se font sous les
    verrous des demandes, communs a la console et a l'API (protocole_rapport). Aucune demande
    ne peut donc etre admise ni produite entre les deux.
    """
    m = RE_RAPPORT.match(nom)
    if not m:
        return 404, {"erreur": "inconnu", "message": "ce n'est pas le nom d'un rapport de Chronos"}
    if not m.group(3):
        return 403, {"erreur": "interdit", "message": "seuls les rapports produits à la demande peuvent être supprimés"}
    chemin = os.path.join(DOSSIER_RAPPORTS, nom)
    absent = 404, {"erreur": "inconnu", "message": "ce rapport n'existe plus"}
    if not os.path.isfile(chemin):      # avant les verrous : ne rien creer pour un nom absent
        return absent
    demandes = protocole()
    try:
        with verrou(demandes.transaction):
            refus = _refus_suppression(demandes.etat())
            if refus:
                return refus
            # Pris seulement quand le suivi est sur : le prendre pendant qu'une demande attend
            # son consommateur le ferait echouer et laisserait la reservation bloquee. Ici il
            # refuse encore un consommateur qui n'a pas fini apres avoir publie son resultat.
            with verrou(demandes.execution):
                os.remove(chemin)
    except Occupe:
        return 409, {"erreur": "en_cours", "message": "une demande de rapport est en cours : réessayer quand elle est finie", "etat": etat()}
    except FileNotFoundError:
        return absent
    except OSError as erreur:
        log.error("suppression du rapport a la demande %s : %s", nom, erreur)
        return 500, {"erreur": "systeme", "message": "suppression impossible : %s (le compte du collecteur a-t-il le droit d'écrire et de supprimer dans le dossier des rapports ?)" % erreur.__class__.__name__}
    log.info("rapport a la demande supprime par l'API d'administration : %s", nom)
    return 200, {"ok": True, "supprime": nom}


# ----------------------------------------------------------- rapport a la demande
def protocole():
    return Protocole(DEMANDE, RESULTAT)


def etat(identifiant=None):
    """Suivi par identifiant, sans jamais attribuer le resultat d'une autre demande."""
    return protocole().etat(identifiant)


def tache_existe():
    r = subprocess.run(["schtasks", "/query", "/tn", TACHE_DEMANDE], capture_output=True, timeout=30,
                       creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
    return r.returncode == 0


def lancer_tache():
    """Renvoie '' si accepte, leve un refus net ou renvoie une fin incertaine."""
    r = subprocess.run(["schtasks", "/run", "/tn", TACHE_DEMANDE], capture_output=True, timeout=30,
                       creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
    if r.returncode == 0:
        return ""
    raison = (r.stderr or r.stdout or b"").decode("utf-8", "replace").strip()[:200] or "code %d" % r.returncode
    if r.returncode == 1:
        raise LancementRefuse(raison)
    # Une terminaison inhabituelle de la commande ne confirme pas un refus.
    return raison


def demander(donnees):
    """Valide une demande, l'ecrit, lance la tache. Renvoie (code HTTP, charge JSON)."""
    if os.name != "nt":
        return 501, {"erreur": "plateforme", "message": "le rapport à la demande n'est pris en charge que sous Windows"}
    try:
        du = date.fromisoformat(str(donnees.get("du", "")))
        au = date.fromisoformat(str(donnees.get("au", "")))
    except ValueError:
        return 422, {"erreur": "dates", "message": "du et au : dates AAAA-MM-JJ attendues"}
    if (au - du).days > PERIODE_MAX:
        return 422, {"erreur": "dates", "message": "période trop longue (%d jours au plus)" % PERIODE_MAX}
    try:
        annee_de_periode(du, au)
    except ValueError as erreur:
        return 422, {"erreur": "dates", "message": str(erreur)}
    envoyer = donnees.get("envoyer", False)
    if not isinstance(envoyer, bool):
        return 422, {"erreur": "envoyer", "message": "envoyer : vrai ou faux attendu"}
    try:
        if not tache_existe():
            return 412, {"erreur": "tache", "message": "la tâche « %s » est absente : relancer l'assistant d'installation (Mettre à jour)" % TACHE_DEMANDE}
        corps = {"du": du.isoformat(), "au": au.isoformat(), "envoyer": envoyer}
        demande = protocole().soumettre(corps, lancer_tache)
    except Occupe:
        return 409, {"erreur": "en_cours", "message": "une demande est déjà réservée ; vérifier son résultat et la tâche", "etat": etat()}
    except LancementRefuse as erreur:
        return 500, {"erreur": "lancement", "message": "lancement refusé, demande annulée : " + str(erreur), "etat": etat()}
    except LancementIncertain as erreur:
        return 500, {"erreur": "lancement", "message": "lancement non confirmé : " + str(erreur), "etat": etat()}
    except (OSError, subprocess.SubprocessError) as erreur:
        log.error("rapport a la demande : %s", erreur)
        return 500, {"erreur": "systeme", "message": "demande impossible : %s ; vérifier le suivi avant une reprise" % erreur.__class__.__name__, "etat": etat()}
    log.info("rapport a la demande lance par l'API d'administration : du %s au %s, envoi %s", du, au, "oui" if envoyer else "non")
    return 202, {"ok": True, "id": demande["id"], "attendu": "occupation-demande-%s-au-%s" % (du.isoformat(), au.isoformat()), "etat": etat(demande["id"])}


# ----------------------------------------------------------------- aiguillage
def traiter(h, methode):
    """Point d'entree du collecteur pour tout chemin /admin/... ; h est son Handler."""
    corps = b""
    if methode == "POST":
        try:
            taille = int(h.headers.get("Content-Length", "0"))
        except ValueError:
            taille = -1
        if taille < 0 or taille > CORPS_MAX:
            h._repondre(400, {"erreur": "corps"})
            return
        corps = h.rfile.read(taille) if taille else b""
    refus = authentifier(h.client_address[0], methode, h.path, h.headers, corps)
    if refus:
        h._repondre(*refus)
        return
    if methode == "POST" and h.path == "/admin/rapport":
        try:
            donnees = json.loads(corps) if corps else None
        except ValueError:
            donnees = None
        if not isinstance(donnees, dict):
            h._repondre(400, {"erreur": "json"})
            return
        h._repondre(*demander(donnees))
    elif methode == "GET" and h.path == "/admin/rapport/etat":
        h._repondre(200, etat())
    elif methode == "GET" and re.fullmatch(r"/admin/rapport/etat\?id=[a-f0-9]{32}", h.path):
        h._repondre(200, etat(h.path.split("=", 1)[1]))
    elif methode == "GET" and h.path == "/admin/rapports":
        h._repondre(200, liste())
    elif methode == "GET" and RE_FICHIER.match(h.path):
        servir(h, RE_FICHIER.match(h.path).group(1))
    elif methode == "POST" and RE_SUPPRESSION.match(h.path):
        h._repondre(*supprimer(RE_SUPPRESSION.match(h.path).group(1)))
    else:
        h._repondre(404, {"erreur": "inconnu"})
