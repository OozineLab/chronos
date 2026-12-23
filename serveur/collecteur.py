#!/usr/bin/env python3
"""
Collecteur d'occupation des salles - site MONLYCEE.

Recoit les battements des postes (nom + inactivite + verrouillage), les croise
avec le mapping poste -> salle issu d'Active Directory, et expose un agregat
par salle consomme par Zabbix.

Aucune donnee nominative n'est recue, ni stockee, ni journalisee.
L'etat vit uniquement en memoire : un redemarrage repart de zero en 5 minutes.

Bibliotheque standard uniquement (ldap3 requis seulement en mode LDAP direct).
"""

import hmac
import json
import logging
import os
import re
import signal
import sys
import threading
import time
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

# Les modules voisins (configuration, journal) doivent etre trouvables quel que
# soit l'interprete. Le Python portable embarque dans le paquet Windows tourne
# en mode isole : il n'ajoute PAS le dossier du script a son chemin de
# recherche, et l'import echouerait au demarrage, avant la moindre ligne de
# journal, donc sans trace dans une tache planifiee. rapport.py se protege
# de la meme facon.
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

# A importer AVANT toute lecture de l'environnement : sous Windows, c'est lui
# qui charge le fichier de configuration (voir configuration.py). Sous Linux,
# systemd le fait deja et ce module ne change rien.
import configuration  # noqa: E402
import api_admin  # noqa: E402  (routes /admin/..., inactives sans OCC_TOKEN_ADMIN)

# ----------------------------- Configuration -------------------------------

ECOUTE_IP = os.getenv("OCC_BIND", "0.0.0.0")
ECOUTE_PORT = int(os.getenv("OCC_PORT", "8080"))
# Pas de valeur de repli : personnaliser.ps1 remplacerait une valeur fictive
# par le vrai jeton dans la copie du site, et un collecteur sans configuration
# accepterait alors les postes comme si tout allait bien. Sans jeton, il
# refuse de demarrer (voir main).
TOKEN = os.getenv("OCC_TOKEN", "").strip()
# Cle privee de l'export AD, jamais distribuee dans NETLOGON.
TOKEN_MAPPING = os.getenv("OCC_TOKEN_MAPPING", "").strip()


def cle_mapping_valide():
    return (re.fullmatch(r"[A-Za-z0-9_-]{24,128}", TOKEN_MAPPING) is not None
            and TOKEN_MAPPING != TOKEN)

# Un poste sans battement depuis TTL secondes est considere hors session.
TTL = int(os.getenv("OCC_TTL", "900"))                  # 15 min = 3 battements manques
# Au-dela de cette inactivite, la session compte comme "en veille", pas "active".
IDLE_ACTIF = int(os.getenv("OCC_IDLE_ACTIF", "600"))    # 10 min
# Duree de la regle du plein ecran : voir configuration.py. Au-dela, un plein
# ecran oublie ne compte plus.
VIDEO_MAX = configuration.VIDEO_MAX

# Mapping AD : soit interroge en LDAP, soit pousse par POST /mapping.
LDAP_URL = os.getenv("OCC_LDAP_URL", "")                # ex. ldap://10.10.0.5
LDAP_BIND_DN = os.getenv("OCC_LDAP_BIND_DN", "")
LDAP_PASSWORD = os.getenv("OCC_LDAP_PASSWORD", "")
LDAP_BASE_DN = os.getenv("OCC_LDAP_BASE_DN", "")        # ex. OU=Postes,DC=monlycee,DC=lan
LDAP_PERIODE = int(os.getenv("OCC_LDAP_PERIODE", "3600"))

# Ne retient que les OU dont le nom correspond. Le premier groupe capturant,
# s'il existe, donne le nom court de la salle. Vide = toutes les OU.
SALLE_REGEX = os.getenv("OCC_SALLE_REGEX", "")

MAPPING_FICHIER = os.getenv("OCC_MAPPING_FICHIER",
                            os.path.join(configuration.DOSSIER_DONNEES, "mapping.json"))

# Journal d'utilisation quotidien, base du bilan annuel. Vide = desactive.
BASE_JOURNAL = os.getenv("OCC_BASE",
                         os.path.join(configuration.DOSSIER_DONNEES, "occupation.sqlite"))
# Intervalle d'ecriture du tampon sur disque (secondes).
FLUSH_JOURNAL = int(os.getenv("OCC_FLUSH", "30"))

RE_POSTE = re.compile(r"^[A-Za-z0-9._-]{1,63}$")

FORMAT_JOURNAL = "%(asctime)s %(levelname)s %(message)s"
logging.basicConfig(level=logging.INFO, format=FORMAT_JOURNAL)
log = logging.getLogger("occupation")

# Journal de fonctionnement dans un fichier. Sous Linux, journald capte deja la
# sortie d'erreur du service : rien a faire. Sous Windows, une tache planifiee
# ne garde RIEN de ce que le programme ecrit : sans fichier, un collecteur qui
# echoue au demarrage ne laisse aucune trace. D'ou un fichier par defaut sous
# Windows, a rotation pour ne jamais remplir le disque. OCC_JOURNAL_TEXTE
# designe un autre emplacement ; vide, il desactive le fichier.
JOURNAL_TEXTE = os.getenv(
    "OCC_JOURNAL_TEXTE",
    os.path.join(configuration.DOSSIER_DONNEES, "collecteur.log") if os.name == "nt" else "")
if JOURNAL_TEXTE:
    import logging.handlers
    try:
        os.makedirs(os.path.dirname(JOURNAL_TEXTE) or ".", exist_ok=True)
        _fichier = logging.handlers.RotatingFileHandler(
            JOURNAL_TEXTE, maxBytes=2 * 1024 * 1024, backupCount=3, encoding="utf-8")
        _fichier.setFormatter(logging.Formatter(FORMAT_JOURNAL))
        logging.getLogger().addHandler(_fichier)
    except OSError as erreur:
        # On continue sans fichier plutot que de refuser de collecter.
        log.warning("journal texte %s impossible : %s", JOURNAL_TEXTE, erreur)

# ------------------------------- Etat --------------------------------------

_verrou = threading.Lock()
# poste (majuscules) -> (horodatage monotone, inactivite en s, verrouille,
# plein ecran retenu). Le dernier champ vaut vrai quand un plein ecran sans
# action de l'utilisateur est encore dans la limite VIDEO_MAX.
_battements = {}
# poste (majuscules) -> horodatage monotone du debut du plein ecran sans action
_plein_ecran_depuis = {}
# poste (majuscules) -> salle
_mapping = {}
# journal SQLite (None si desactive)
_journal = None


def salle_depuis_dn(dn):
    """Extrait le nom de salle de l'OU parente du compte ordinateur.

    CN=PC-B12-03,OU=Salle B12,OU=Postes,DC=monlycee,DC=lan -> "Salle B12"
    """
    composants = re.findall(r"OU=([^,]+)", dn)
    if not composants:
        return None
    ou = composants[0].replace("\\,", ",").strip()
    if not SALLE_REGEX:
        return ou
    trouve = re.match(SALLE_REGEX, ou, re.IGNORECASE)
    if not trouve:
        return None
    return (trouve.group(1) if trouve.groups() else ou).strip()


def appliquer_mapping(donnees, source, dater_parc=True):
    propre = {}
    for poste, salle in donnees.items():
        poste = str(poste).upper()
        salle = str(salle).strip()
        if RE_POSTE.match(poste) and salle:
            propre[poste] = salle
    if not propre:
        log.warning("mapping %s vide, l'ancien est conserve", source)
        return
    with _verrou:
        _mapping.clear()
        _mapping.update(propre)
    # Un mapping rejoue depuis le disque au demarrage ne dit rien de l'etat
    # actuel de l'AD : il ne doit pas redater la presence des postes.
    if _journal is not None and dater_parc:
        try:
            _journal.maj_parc(propre)
        except Exception as erreur:                  # pragma: no cover
            log.warning("parc non enregistre : %s", erreur)
    log.info("mapping %s : %d postes, %d salles",
             source, len(propre), len(set(propre.values())))


def charger_mapping_disque():
    try:
        with open(MAPPING_FICHIER, encoding="utf-8") as fichier:
            donnees = json.load(fichier)
    except FileNotFoundError:
        return
    except (OSError, ValueError) as erreur:
        log.warning("mapping illisible (%s)", erreur)
        return
    appliquer_mapping(donnees, source="disque", dater_parc=False)


def sauver_mapping():
    try:
        dossier = os.path.dirname(MAPPING_FICHIER)
        if dossier:
            os.makedirs(dossier, exist_ok=True)
        provisoire = MAPPING_FICHIER + ".tmp"
        with _verrou:
            copie = dict(_mapping)
        with open(provisoire, "w", encoding="utf-8") as fichier:
            json.dump(copie, fichier, ensure_ascii=False)
        os.replace(provisoire, MAPPING_FICHIER)
    except OSError as erreur:
        log.warning("mapping non sauvegarde (%s)", erreur)


def rafraichir_ldap():
    """Interroge l'AD et reconstruit le mapping poste -> salle."""
    from ldap3 import Connection, Server, SUBTREE   # import tardif : mode optionnel

    serveur = Server(LDAP_URL, get_info=None)
    trouve = {}
    with Connection(serveur, user=LDAP_BIND_DN, password=LDAP_PASSWORD,
                    auto_bind=True, receive_timeout=30) as conn:
        entrees = conn.extend.standard.paged_search(
            search_base=LDAP_BASE_DN,
            # comptes ordinateurs actifs seulement (bit 2 = ACCOUNTDISABLE)
            search_filter=("(&(objectCategory=computer)"
                           "(!(userAccountControl:1.2.840.113556.1.4.803:=2)))"),
            search_scope=SUBTREE,
            attributes=["cn"],
            paged_size=500,
            generator=True,
        )
        for entree in entrees:
            if entree.get("type") != "searchResEntry":
                continue
            nom = str(entree["attributes"]["cn"]).upper()
            salle = salle_depuis_dn(entree["dn"])
            if salle and RE_POSTE.match(nom):
                trouve[nom] = salle
    appliquer_mapping(trouve, source="LDAP")
    sauver_mapping()


def boucle_ldap():
    while True:
        try:
            rafraichir_ldap()
        except Exception as erreur:                  # pragma: no cover
            log.warning("rafraichissement LDAP echoue : %s", erreur)
        time.sleep(LDAP_PERIODE)


# ----------------------------- Agregation ----------------------------------

def etat_poste(poste, maintenant):
    battement = _battements.get(poste)
    if battement is None:
        return "hors_session"
    horodatage, inactivite, verrouille, plein_ecran = battement
    if maintenant - horodatage > TTL:
        return "hors_session"
    if not activite_reelle(inactivite, verrouille, plein_ecran):
        return "veille"
    return "actif"


def activite_reelle(inactivite, verrouille, plein_ecran):
    """Un poste compte comme utilise : session ouverte et, soit une action
    recente au clavier ou a la souris, soit un plein ecran retenu (video,
    diaporama)."""
    if verrouille or inactivite < 0:
        return False
    return inactivite <= IDLE_ACTIF or plein_ecran


def retenir_plein_ecran(poste, inactivite, verrouille, plein_ecran, maintenant):
    """Dit si le plein ecran de ce battement compte, et tient la serie a jour.

    A appeler sous _verrou. La serie commence au premier battement qui cumule
    plein ecran et inactivite au-dela de IDLE_ACTIF ; toute action, tout
    verrouillage, la fin du plein ecran ou un silence du poste la remettent a
    zero. Elle vaut VIDEO_MAX au plus : un plein ecran oublie ne compte pas
    indefiniment.
    """
    if (VIDEO_MAX <= 0 or not plein_ecran or verrouille
            or inactivite <= IDLE_ACTIF):
        _plein_ecran_depuis.pop(poste, None)
        return False
    precedent = _battements.get(poste)
    if precedent is not None and maintenant - precedent[0] > TTL:
        _plein_ecran_depuis.pop(poste, None)
    debut = _plein_ecran_depuis.setdefault(poste, maintenant)
    return maintenant - debut <= VIDEO_MAX


CHAMP = {"actif": "actifs", "veille": "veille", "hors_session": "hors_session"}


def agreger():
    maintenant = time.monotonic()
    with _verrou:
        mapping = dict(_mapping)
        # purge opportuniste des battements largement perimes
        perimes = [p for p, b in _battements.items()
                   if maintenant - b[0] > TTL * 4]
        for poste in perimes:
            del _battements[poste]
            _plein_ecran_depuis.pop(poste, None)

        orphelins = set(_battements) - set(mapping)
        salles = {}
        for poste, salle in mapping.items():
            case = salles.setdefault(salle, {"salle": salle, "total": 0,
                                             "actifs": 0, "veille": 0,
                                             "hors_session": 0, "taux": 0.0})
            case["total"] += 1
            case[CHAMP[etat_poste(poste, maintenant)]] += 1

        actifs_orphelins = sum(1 for p in orphelins
                               if etat_poste(p, maintenant) == "actif")

    for case in salles.values():
        case["taux"] = round(100.0 * case["actifs"] / case["total"], 1)

    liste = sorted(salles.values(), key=lambda case: case["salle"])
    total = sum(case["total"] for case in liste)
    actifs = sum(case["actifs"] for case in liste)
    return {
        "maj": datetime.now(timezone.utc).astimezone().isoformat(timespec="seconds"),
        "salles": liste,
        "global": {
            "salles": len(liste),
            "total": total,
            "actifs": actifs,
            "veille": sum(case["veille"] for case in liste),
            "hors_session": sum(case["hors_session"] for case in liste),
            "taux": round(100.0 * actifs / total, 1) if total else 0.0,
        },
        # postes qui emettent sans figurer dans le perimetre AD retenu :
        # signale un poste hors OU de salle, ou un mapping a rafraichir
        "hors_perimetre": len(orphelins),
        "hors_perimetre_actifs": actifs_orphelins,
    }


# ------------------------------- HTTP --------------------------------------

class Serveur(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def handle_error(self, request, client_address):
        erreur = sys.exc_info()[1]
        if isinstance(erreur, (ConnectionResetError, ConnectionAbortedError,
                               BrokenPipeError, TimeoutError)):
            return            # poste eteint ou reseau coupe en cours d'envoi
        super().handle_error(request, client_address)


class Handler(BaseHTTPRequestHandler):
    server_version = "occupation/1.0"
    protocol_version = "HTTP/1.1"
    timeout = 30                    # libere le thread si le client se tait

    def log_message(self, format, *args):
        pass                        # pas de journal d'acces : rien a tracer

    def _repondre(self, code, charge):
        corps = json.dumps(charge, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(corps)))
        if self.close_connection:
            self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(corps)

    def _lire_corps(self, taille_max, conserver=True):
        # Lire avant un refus d'authentification : fermer une socket dont le
        # corps reste non lu peut perdre la reponse HTTP sous Windows.
        longueurs = self.headers.get_all("Content-Length", [])
        if self.headers.get("Transfer-Encoding") is not None or len(longueurs) > 1:
            self.close_connection = True
            self._repondre(400, {"erreur": "corps"})
            return None
        try:
            brut = longueurs[0].strip() if longueurs else "0"
            if not re.fullmatch(r"[0-9]+", brut):
                raise ValueError()
            taille = int(brut)
        except ValueError:
            taille = -1
        if taille < 0 or taille > taille_max:
            self.close_connection = True
            self._repondre(413 if taille > taille_max else 400, {"erreur": "corps"})
            return None
        morceaux = []
        reste = taille
        fin = time.monotonic() + self.timeout
        ancien_delai = self.connection.gettimeout()
        try:
            while reste:
                delai = fin - time.monotonic()
                if delai <= 0:
                    raise TimeoutError()
                self.connection.settimeout(delai)
                morceau = self.rfile.read1(min(reste, 65536))
                if not morceau:
                    self.close_connection = True
                    self._repondre(400, {"erreur": "corps"})
                    return None
                if conserver:
                    morceaux.append(morceau)
                reste -= len(morceau)
        except TimeoutError:
            self.close_connection = True
            self._repondre(408, {"erreur": "corps"})
            return None
        finally:
            self.connection.settimeout(ancien_delai)
        return b"".join(morceaux)

    def _lire_json(self, corps):
        try:
            donnees = json.loads(corps)
        except ValueError:
            return None
        return donnees if isinstance(donnees, dict) else None

    def do_GET(self):
        if self.path.startswith("/admin/"):
            api_admin.traiter(self, "GET")
        elif self.path.rstrip("/") == "/occupation":
            self._repondre(200, agreger())
        elif self.path == "/sante":
            with _verrou:
                etat = {"statut": "ok", "postes_mappes": len(_mapping),
                        "battements": len(_battements)}
            etat["journal"] = _journal.sante() if _journal is not None else "desactive"
            if etat["journal"] == "erreur_ecriture":
                etat["statut"] = "degrade"
            self._repondre(503 if etat["statut"] == "degrade" else 200, etat)
        else:
            self._repondre(404, {"erreur": "inconnu"})

    def do_POST(self):
        if self.path.startswith("/admin/"):         # leur propre authentification : jamais le jeton des postes
            api_admin.traiter(self, "POST")
            return
        # Decider sur l'en-tete, puis vider sans stocker un corps refuse :
        # aucun client sans cle ne fait reserver les 4 Mo permis a l'export.
        refus = None
        if self.path == "/mapping":
            if not cle_mapping_valide():
                refus = (503, {"erreur": "mapping_inactif"})
            else:
                recu = self.headers.get("X-Token", "").encode("utf-8")
                if not hmac.compare_digest(recu, TOKEN_MAPPING.encode("ascii")):
                    refus = (403, {"erreur": "token"})
        elif self.headers.get("X-Token", "") != TOKEN:
            refus = (403, {"erreur": "token"})
        corps = self._lire_corps(4000000 if self.path == "/mapping" else 1024,
                                conserver=refus is None)
        if corps is None:
            return
        if refus is not None:
            self._repondre(*refus)
            return

        if self.path == "/occupation":
            donnees = self._lire_json(corps)
            if donnees is None:
                self._repondre(400, {"erreur": "json"})
                return
            poste = str(donnees.get("poste", "")).upper()
            if not RE_POSTE.match(poste):
                self._repondre(400, {"erreur": "poste"})
                return
            try:
                inactivite = int(donnees.get("idle", -1))
            except OverflowError:
                # Un exposant JSON comme 1e309 devient infini : le refuser ici
                # evite le traceback standard du serveur, qui contient l'IP.
                self._repondre(400, {"erreur": "idle"})
                return
            except (TypeError, ValueError):
                inactivite = -1
            inactivite = max(-1, min(inactivite, 10000000))
            verrouille = bool(donnees.get("locked", False))
            # Absent chez un poste qui n'a pas encore le nouveau battement :
            # il garde l'ancien comportement.
            plein_ecran = bool(donnees.get("plein_ecran", False))
            maintenant = time.monotonic()
            with _verrou:
                plein_ecran = retenir_plein_ecran(poste, inactivite, verrouille,
                                                  plein_ecran, maintenant)
                _battements[poste] = (maintenant, inactivite, verrouille,
                                      plein_ecran)
                salle = _mapping.get(poste)
            # Le dernier signal de chaque poste des salles, meme en veille :
            # c'est ce qui permet de reperer un poste muet (postes.py). Une
            # date par poste, ecrasee chaque jour : pas un journal.
            if _journal is not None and salle:
                _journal.noter_signal(poste)
            # Seule une activite reelle alimente le bilan annuel.
            if (_journal is not None and salle
                    and activite_reelle(inactivite, verrouille, plein_ecran)):
                _journal.noter_activite(poste, salle)
                # plein_ecran n'est vrai que s'il compte vraiment : au-dela de
                # IDLE_ACTIF, dans la limite VIDEO_MAX.
                if plein_ecran:
                    _journal.noter_plein_ecran()
            self._repondre(200, {"ok": True})

        elif self.path == "/mapping":
            donnees = self._lire_json(corps)
            if donnees is None:
                self._repondre(400, {"erreur": "json"})
                return
            appliquer_mapping(donnees, source="push")
            sauver_mapping()
            with _verrou:
                nombre = len(_mapping)
            self._repondre(200, {"ok": True, "postes": nombre})
        else:
            self._repondre(404, {"erreur": "inconnu"})


def main():
    global _journal

    # Dire d'ou vient la configuration : sous Windows, un fichier non trouve
    # fait retomber le collecteur sur ses valeurs par defaut, et c'est la
    # premiere chose a verifier quand rien ne marche.
    if configuration.FICHIER_LU:
        log.info("configuration lue dans %s (%d reglages)",
                 configuration.FICHIER_LU, len(configuration.CLES_CHARGEES))
    else:
        log.info("aucun fichier de configuration lu : environnement seul")

    if not TOKEN:
        log.error("OCC_TOKEN absent : ni dans l'environnement, ni dans le fichier de "
                  "configuration. Le collecteur refuse de demarrer plutot que "
                  "d'accepter ou de refuser les postes sur une valeur supposee.")
        sys.exit(2)

    if not cle_mapping_valide():
        log.warning("export AD par HTTP inactif : OCC_TOKEN_MAPPING absent, invalide "
                    "ou identique a OCC_TOKEN ; ancien mapping conserve")
    log.info(api_admin.configurer())

    if BASE_JOURNAL:
        from journal import Journal
        _journal = Journal(BASE_JOURNAL, periode_ecriture=FLUSH_JOURNAL)
        log.info("journal d'utilisation : %s", BASE_JOURNAL)

    charger_mapping_disque()
    if LDAP_URL:
        threading.Thread(target=boucle_ldap, daemon=True).start()

    serveur = Serveur((ECOUTE_IP, ECOUTE_PORT), Handler)

    # systemd arrete le service par SIGTERM : on veut vider le tampon avant.
    def arreter(signum, frame):
        threading.Thread(target=serveur.shutdown, daemon=True).start()

    for signal_arret in (signal.SIGTERM, signal.SIGINT):
        signal.signal(signal_arret, arreter)

    log.info("collecteur a l'ecoute sur %s:%d (ttl=%ds, idle_actif=%ds)",
             ECOUTE_IP, ECOUTE_PORT, TTL, IDLE_ACTIF)
    try:
        serveur.serve_forever()
    finally:
        if _journal is not None:
            _journal.fermer()       # tente le dernier lot ; un echec est signale


if __name__ == "__main__":
    main()
