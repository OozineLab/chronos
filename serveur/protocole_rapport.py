"""Reservations des rapports, partagees entre processus, sans configuration.

Les verrous restent dans le dossier des rapports : le compte du rapport n'a
jamais besoin d'ecrire dans le dossier parent des donnees. Ne pas supprimer
les fichiers de verrou : seul le verrou du noyau fait foi, jamais leur age.
"""
from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import re
import tempfile
import time
import uuid


ID = re.compile(r"[a-f0-9]{32}\Z")
ATTENTE_MAX = 15 * 60


class Occupe(Exception):
    pass


class Invalide(ValueError):
    pass


class LancementIncertain(Exception):
    pass


class LancementRefuse(Exception):
    pass


@contextmanager
def verrou(chemin, attente=0):
    """Verrou interprocessus libere aussi par le noyau en cas d'arret brutal."""
    chemin = Path(chemin)
    chemin.parent.mkdir(parents=True, exist_ok=True)
    # Sans tampon : un refus pendant l'initialisation ne laisse pas un octet
    # a reecrire automatiquement a la fermeture du fichier.
    with chemin.open("a+b", buffering=0) as fichier:
        if os.fstat(fichier.fileno()).st_size == 0:
            try:
                fichier.write(b"0")
                fichier.flush()
            except PermissionError:
                # Un autre createur peut deja avoir ecrit puis verrouille
                # l'octet. Sans cet octet, conserver l'erreur d'ecriture.
                if os.fstat(fichier.fileno()).st_size == 0:
                    raise
        limite = time.monotonic() + attente
        while True:
            fichier.seek(0)
            try:
                if os.name == "nt":
                    import msvcrt
                    msvcrt.locking(fichier.fileno(), msvcrt.LK_NBLCK, 1)
                else:
                    import fcntl
                    fcntl.flock(fichier.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except (BlockingIOError, PermissionError):
                if time.monotonic() >= limite:
                    raise Occupe("un rapport ou une reservation est deja en cours") from None
                time.sleep(0.05)
        try:
            yield
        finally:
            fichier.seek(0)
            if os.name == "nt":
                msvcrt.locking(fichier.fileno(), msvcrt.LK_UNLCK, 1)
            else:
                fcntl.flock(fichier.fileno(), fcntl.LOCK_UN)


def lire(chemin):
    with open(chemin, "rb") as fichier:
        brut = fichier.read(65537)
    if len(brut) > 65536:
        raise Invalide("fichier de suivi trop volumineux")
    try:
        valeur = json.loads(brut.decode("utf-8-sig"))
    except (ValueError, UnicodeError) as erreur:
        raise Invalide("fichier de suivi illisible") from erreur
    if not isinstance(valeur, dict):
        raise Invalide("objet JSON attendu")
    return valeur


def ecrire(chemin, valeur):
    """Une lecture voit soit l'ancien objet complet, soit le nouveau."""
    chemin = Path(chemin)
    fd, temporaire = tempfile.mkstemp(prefix=".demande-", dir=chemin.parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8", newline="\n") as fichier:
            json.dump(valeur, fichier, ensure_ascii=False, allow_nan=False)
            fichier.flush()
            os.fsync(fichier.fileno())
        for essai in range(10):
            try:
                os.replace(temporaire, chemin)
                break
            except PermissionError:
                # Windows refuse le remplacement pendant certaines lectures.
                # Garder le meme fichier complet et une attente totale bornee.
                if essai == 9:
                    raise
                time.sleep(0.02 * (essai + 1))
    finally:
        if os.path.exists(temporaire):
            os.unlink(temporaire)


def demande_valide(demande):
    return (isinstance(demande.get("id"), str) and ID.fullmatch(demande["id"])
            and all(isinstance(demande.get(k), str) for k in ("du", "au"))
            and type(demande.get("envoyer")) is bool
            and type(demande.get("cree")) in (int, float)
            and 0 < demande["cree"] < float("inf"))


def resultat_valide(resultat, identifiant):
    return (resultat.get("id") == identifiant
            and type(resultat.get("code")) is int and resultat["code"] in (0, 1, 2)
            and isinstance(resultat.get("fichiers"), list)
            and len(resultat["fichiers"]) <= 16
            and all(isinstance(nom, str) and 0 < len(nom) <= 120
                    and not any(c in nom for c in "/\\\x00") for nom in resultat["fichiers"])
            and isinstance(resultat.get("message"), str) and len(resultat["message"]) <= 10000)


class Protocole:
    def __init__(self, demande, resultat):
        self.demande, self.resultat = Path(demande), Path(resultat)
        self.transaction = self.resultat.parent / "demande-rapport.verrou"
        self.execution = self.resultat.parent / "demande-rapport.execution.verrou"

    def archive(self, identifiant):
        if not isinstance(identifiant, str) or not ID.fullmatch(identifiant):
            raise Invalide("identifiant de demande invalide")
        return self.resultat.parent / ("demande-rapport.%s.resultat.json" % identifiant)

    def identite(self):
        """Une ancienne demande a une empreinte pour une liberation explicite."""
        try:
            demande = lire(self.demande)
        except Invalide:
            demande = {}
        if demande_valide(demande):
            return demande["id"], demande
        with self.demande.open("rb") as fichier:
            brut = fichier.read(65537)
        if len(brut) > 65536:
            raise Invalide("ancienne demande trop volumineuse : intervention manuelle")
        return "ancienne-" + hashlib.sha256(brut).hexdigest(), demande

    def etat(self, identifiant=None, maintenant=None):
        maintenant = time.time() if maintenant is None else maintenant
        try:
            courant, demande = self.identite()
        except FileNotFoundError:
            courant, demande = None, {}
        except (OSError, Invalide):
            return {"etat": "expire", "message": "suivi illisible : reservation conservee, verifier la tache"}
        if identifiant is not None and not ID.fullmatch(identifiant):
            raise Invalide("identifiant de demande invalide")
        identifiant = identifiant or courant
        if identifiant is None:
            return {"etat": "aucune"}
        if not ID.fullmatch(identifiant):
            # L'ancien producteur ne donnait pas d'identifiant. Son resultat
            # termine reste reconnaissable par la regle de date historique,
            # seulement si les deux objets sont lisibles et coherents.
            ancienne = ("id" not in demande
                        and all(isinstance(demande.get(k), str) for k in ("du", "au"))
                        and type(demande.get("envoyer")) is bool)
            if ancienne:
                try:
                    if self.resultat.stat().st_mtime_ns >= self.demande.stat().st_mtime_ns:
                        res = lire(self.resultat)
                        if "id" not in res:
                            res = dict(res, id=identifiant, message=res.get("message", ""))
                            if resultat_valide(res, identifiant):
                                return dict(res, etat="termine",
                                            demande={k: demande[k] for k in ("du", "au", "envoyer")})
                except (OSError, Invalide):
                    pass
            return {"etat": "expire", "id": identifiant,
                    "message": "ancienne demande sans identifiant : liberation explicite necessaire"}
        try:
            res = lire(self.archive(identifiant))
            if not resultat_valide(res, identifiant):
                raise Invalide("resultat incoherent")
            return dict(res, etat="termine")
        except FileNotFoundError:
            pass
        except (OSError, Invalide):
            return {"etat": "expire", "id": identifiant,
                    "message": "resultat illisible : reservation conservee, voir rapport.log"}
        if courant != identifiant:
            return {"etat": "expire", "id": identifiant, "message": "resultat indisponible pour cette demande"}
        depuis = max(0, int(maintenant - demande["cree"]))
        expire = depuis > ATTENTE_MAX or demande.get("lancement_incertain", False)
        return {"etat": "expire" if expire else "en_cours", "id": identifiant,
                "demande": {k: demande[k] for k in ("du", "au", "envoyer")}, "depuis_s": depuis,
                "message": ("pas de reponse confirmee : reservation conservee, voir rapport.log et verifier la tache"
                            if expire else "production en cours")}

    def soumettre(self, donnees, lancer):
        with verrou(self.transaction):
            # Un resultat peut deja etre publie alors que le processus termine
            # encore son travail : il ne faut pas remplacer sa demande.
            with verrou(self.execution):
                if self.etat()["etat"] not in ("aucune", "termine"):
                    raise Occupe("une demande reste reservee ; verifier la tache et son resultat")
                demande = dict(donnees, id=uuid.uuid4().hex, cree=time.time())
                if not demande_valide(demande):
                    raise Invalide("demande invalide")
                self.demande.parent.mkdir(parents=True, exist_ok=True)
                ecrire(self.demande, demande)
            # Le consommateur peut demarrer avant le retour du planificateur.
            # Il attend alors ce court verrou, mais garde son verrou execution.
            try:
                raison = lancer()
                if raison:
                    raise LancementIncertain(str(raison))
            except LancementRefuse as erreur:
                try:
                    # Un autre declenchement a pu prendre le consommateur
                    # pendant l'appel du planificateur : ne pas le remplacer.
                    with verrou(self.execution):
                        if self.identite()[0] != demande["id"]:
                            raise Invalide("demande modifiee : annulation refusee")
                        self.demande.unlink()
                except Occupe:
                    demande["lancement_incertain"] = True
                    ecrire(self.demande, demande)
                    raise LancementIncertain("refus du lancement mais consommateur actif : reservation conservee") from erreur
                raise
            except Exception:
                demande["lancement_incertain"] = True
                ecrire(self.demande, demande)
                raise
            return demande

    def executer(self, traiter):
        with verrou(self.execution):
            with verrou(self.transaction, attente=40):
                identifiant, demande = self.identite()
                if not demande_valide(demande):
                    raise Invalide("ancienne demande : reprise explicite requise")
                if self.etat(identifiant)["etat"] == "termine":
                    return 0             # double lancement : aucun nouvel envoi
                commence = self.archive(identifiant).with_suffix(".execution.json")
                if commence.exists() or self.archive(identifiant).exists():
                    raise Invalide("execution interrompue ou resultat illisible : reprise explicite requise")
                # Un crash apres un envoi mais avant publication ne doit pas
                # relancer ce courriel automatiquement au prochain demarrage.
                ecrire(commence, {"id": identifiant})
            try:
                res = traiter(demande)
            except Exception as erreur:
                res = {"code": 1, "fichiers": [], "message": str(erreur)[:10000]}
            res = dict(res, id=identifiant,
                       demande={k: demande[k] for k in ("du", "au", "envoyer")})
            if not resultat_valide(res, identifiant):
                raise Invalide("resultat invalide : reservation conservee")
            with verrou(self.transaction, attente=40):
                if self.identite()[0] != identifiant:
                    raise Invalide("demande modifiee pendant la production")
                ecrire(self.archive(identifiant), res)
                ecrire(self.resultat, res)
            return res["code"]

    def liberer(self, identifiant):
        """Action manuelle : ne passe jamais si un consommateur tourne encore."""
        with verrou(self.execution), verrou(self.transaction):
            if self.identite()[0] != identifiant:
                raise Invalide("la demande a change : liberation refusee")
            self.demande.unlink()
