#!/usr/bin/env python3
"""
Essai de l'API d'administration (serveur/api_admin.py), sans la production.

Demarre le VRAI collecteur (collecteur.Handler) sur 127.0.0.1, avec des dossiers
temporaires, et l'interroge comme le ferait une console d'administration : meme
signature, memes routes. Seuls le planificateur Windows (schtasks) et le dossier
des rapports sont remplaces.

    python outils/essai-api-admin.py

Bibliotheque standard uniquement. Ne touche ni a %ProgramData%\\Chronos, ni a
un collecteur en service : les chemins et les reglages sont poses AVANT l'import.
"""

import hashlib
import hmac
import http.client
import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import uuid
from unittest.mock import patch

RACINE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TMP = tempfile.mkdtemp(prefix="chronos-essai-")
CONFIG_FICTIVE = os.path.join(TMP, "configuration-vide.env")
with open(CONFIG_FICTIVE, "w", encoding="ascii"):
    pass
JETON_POSTES = "jeton-des-postes"
JETON = "x" * 8 + "Jeton-Admin-Essai-0123456789"          # 36 caracteres
os.environ.update(OCC_CONFIG=CONFIG_FICTIVE, OCC_TOKEN=JETON_POSTES, OCC_TOKEN_ADMIN=JETON, OCC_ADMIN_IPS="127.0.0.1",
                  OCC_RAPPORTS=os.path.join(TMP, "rapports"), OCC_BASE="", OCC_PORT="0", OCC_BIND="127.0.0.1",
                  OCC_MAPPING_FICHIER=os.path.join(TMP, "mapping.json"))
sys.path.insert(0, os.path.join(RACINE, "serveur"))

import api_admin  # noqa: E402
import collecteur  # noqa: E402
from protocole_rapport import ecrire, verrou  # noqa: E402

DONNEES = os.path.join(TMP, "donnees")
api_admin.DOSSIER_RAPPORTS = os.environ["OCC_RAPPORTS"]
api_admin.DEMANDE = os.path.join(DONNEES, "demande-rapport.json")
api_admin.RESULTAT = os.path.join(api_admin.DOSSIER_RAPPORTS, "demande-rapport.resultat.json")
PDF = b"%PDF-1.4\n" + b"0" * 5000 + b"\n%%EOF\n"
CSV = "salle;poste\r\nSalle 101;POSTE-00001\r\n".encode("utf-8")


class ServeurEssai(collecteur.Serveur):
    """Attend la fin reelle des gestionnaires, pas seulement la reception HTTP."""

    def __init__(self, *args):
        self._condition = threading.Condition()
        self._actives = 0
        super().__init__(*args)

    def process_request_thread(self, request, client_address):
        with self._condition:
            self._actives += 1
        try:
            super().process_request_thread(request, client_address)
        finally:
            with self._condition:
                self._actives -= 1
                self._condition.notify_all()

    def attendre(self):
        with self._condition:
            if not self._condition.wait_for(lambda: self._actives == 0, timeout=5):
                raise TimeoutError("Un gestionnaire de l'essai HTTP ne s'est pas termine.")


def appeler(methode, chemin, corps=None, jeton=JETON, horodatage=None, signature=None, extra=None, nonce=None):
    """Une requete signee, comme le ferait la Console. Renvoie (code, en-tetes, octets)."""
    octets = b"" if corps is None else json.dumps(corps).encode("utf-8")
    t = int(time.time()) if horodatage is None else horodatage
    n = nonce or uuid.uuid4().hex
    en_tetes = dict(extra or {})
    if jeton is not None:
        en_tetes["X-Time"] = str(t)
        en_tetes["X-Nonce"] = n
        en_tetes["X-Signature"] = signature or api_admin.signature(jeton, methode, chemin, t, n, octets)
    if octets:
        en_tetes["Content-Type"] = "application/json"
    c = http.client.HTTPConnection("127.0.0.1", PORT, timeout=10)
    try:
        c.request(methode, chemin, body=octets or None, headers=en_tetes)
        r = c.getresponse()
        return r.status, dict(r.getheaders()), r.read()
    finally:
        c.close()
        # Content-Length peut etre recu avant la fermeture du fichier serveur.
        Essai.serveur.attendre()


def json_de(reponse):
    return json.loads(reponse[2])


class Essai(unittest.TestCase):
    taches = []

    @classmethod
    def setUpClass(cls):
        global PORT
        os.makedirs(api_admin.DOSSIER_RAPPORTS, exist_ok=True)
        os.makedirs(DONNEES, exist_ok=True)
        api_admin.configurer()
        cls.serveur = ServeurEssai(("127.0.0.1", 0), collecteur.Handler)
        PORT = cls.serveur.server_address[1]
        threading.Thread(target=cls.serveur.serve_forever, daemon=True).start()

    @classmethod
    def tearDownClass(cls):
        cls.serveur.attendre()
        cls.serveur.shutdown()
        cls.serveur.server_close()
        shutil.rmtree(TMP)

    def setUp(self):
        self.serveur.attendre()
        self.taches.clear()
        api_admin.configurer()
        api_admin._nonces_vus.clear()
        api_admin.tache_existe = lambda: True
        api_admin.lancer_tache = lambda: (self.taches.append(time.time()) or "")
        for f in (api_admin.DEMANDE, api_admin.RESULTAT):
            if os.path.exists(f):
                os.remove(f)
        for nom in os.listdir(api_admin.DOSSIER_RAPPORTS):
            os.remove(os.path.join(api_admin.DOSSIER_RAPPORTS, nom))

    def poser(self, nom, octets, age=0):
        chemin = os.path.join(api_admin.DOSSIER_RAPPORTS, nom)
        with open(chemin, "wb") as f:
            f.write(octets)
        if age:
            os.utime(chemin, (time.time() - age, time.time() - age))

    def rapports(self):
        """Le dossier des rapports sans les fichiers de verrou, qui y restent."""
        return sorted(n for n in os.listdir(api_admin.DOSSIER_RAPPORTS) if not n.endswith(".verrou"))

    # ------------------------------------------------------------ activation
    def test_inactive_par_defaut_et_refuse_les_reglages_faux(self):
        for env, attendu in (({}, "inactive"), ({"OCC_TOKEN_ADMIN": "court", "OCC_ADMIN_IPS": "127.0.0.1"}, "moins de 24"),
                             ({"OCC_TOKEN_ADMIN": JETON, "OCC_ADMIN_IPS": ""}, "OCC_ADMIN_IPS est vide"),
                             ({"OCC_TOKEN_ADMIN": JETON, "OCC_ADMIN_IPS": "pas-une-ip"}, "adresse invalide"),
                             ({"OCC_TOKEN_ADMIN": "", "OCC_ADMIN_IPS": "127.0.0.1"}, "moins de 24")):
            vieux = {k: os.environ.get(k) for k in ("OCC_TOKEN_ADMIN", "OCC_ADMIN_IPS")}
            for k in vieux:
                os.environ.pop(k, None)
            os.environ.update(env)
            try:
                message = api_admin.configurer()
                self.assertIn(attendu, message)
                self.assertFalse(api_admin.actif(), message)
                self.assertEqual(appeler("GET", "/admin/rapports")[0], 404, "inactive : l'API n'existe pas")
            finally:
                for k, v in vieux.items():
                    if v is None:
                        os.environ.pop(k, None)
                    else:
                        os.environ[k] = v
        self.assertIn("active, reservee a : 127.0.0.1/32", api_admin.configurer())
        os.environ["OCC_ADMIN_IPS"] = "10.20.0.30, 10.20.0.0/24"
        self.assertIn("10.20.0.0/24", api_admin.configurer())
        os.environ["OCC_ADMIN_IPS"] = "127.0.0.1"
        api_admin.configurer()

    # ------------------------------------------------------- authentification
    def test_refus_sans_signature_valide(self):
        self.assertEqual(appeler("GET", "/admin/rapports", jeton=None)[0], 403, "sans en-tetes")
        self.assertEqual(appeler("GET", "/admin/rapports", extra={"X-Token": JETON_POSTES}, jeton=None)[0], 403, "le jeton des postes n'ouvre pas l'API")
        r = appeler("GET", "/admin/rapports", signature="0" * 64)
        self.assertEqual((r[0], json_de(r)["erreur"]), (403, "signature"))
        r = appeler("GET", "/admin/rapports", jeton="un-autre-jeton-de-plus-de-24-caracteres")
        self.assertEqual((r[0], json_de(r)["erreur"]), (403, "signature"))
        r = appeler("GET", "/admin/rapports", horodatage=int(time.time()) - 600)
        self.assertEqual((r[0], json_de(r)["erreur"]), (403, "horloge"))
        self.assertIn("heure_serveur", json_de(r), "l'heure du serveur aide a diagnostiquer une horloge qui derive")
        r = appeler("GET", "/admin/rapports", extra={"X-Time": "abc", "X-Signature": "00"}, jeton=None)
        self.assertEqual((r[0], json_de(r)["erreur"]), (403, "signature"))
        t = int(time.time())
        for mauvais in ("", "court", "a" * 65, "abcd efgh12", "abcdefgh;ls"):                   # nonce absent ou mal forme
            n = mauvais or "abcdefgh12345678"
            r = appeler("GET", "/admin/rapports", horodatage=t, nonce=mauvais or None, extra=None if mauvais else {"X-Nonce": ""}, signature=api_admin.signature(JETON, "GET", "/admin/rapports", t, n, b""))
            self.assertEqual(r[0], 403, repr(mauvais))

    def test_un_nonce_ne_sert_qu_une_fois(self):
        t = int(time.time())
        s = api_admin.signature(JETON, "GET", "/admin/rapports", t, "nonce0001abcd", b"")
        self.assertEqual(appeler("GET", "/admin/rapports", horodatage=t, nonce="nonce0001abcd", signature=s)[0], 200)
        r = appeler("GET", "/admin/rapports", horodatage=t, nonce="nonce0001abcd", signature=s)
        self.assertEqual((r[0], json_de(r)["erreur"]), (403, "rejeu"))
        for _ in range(3):                                         # deux appels identiques dans la meme seconde restent possibles : le nonce change
            self.assertEqual(appeler("GET", "/admin/rapport/etat", horodatage=t)[0], 200)

    def test_la_signature_couvre_le_chemin_et_le_corps(self):
        t = int(time.time())
        s = api_admin.signature(JETON, "GET", "/admin/rapports", t, "nonceA0001", b"")
        self.assertEqual(appeler("GET", "/admin/rapport/etat", horodatage=t, nonce="nonceA0001", signature=s)[0], 403, "signature d'un autre chemin")
        self.assertEqual(appeler("GET", "/admin/rapports", horodatage=t, nonce="nonceB0001", signature=s)[0], 403, "signature d'un autre nonce")
        corps = {"du": "2026-09-01", "au": "2026-09-30"}
        s = api_admin.signature(JETON, "POST", "/admin/rapport", t, "nonceC0001", json.dumps({"du": "2026-09-01", "au": "2026-09-02"}).encode())
        self.assertEqual(appeler("POST", "/admin/rapport", corps, horodatage=t, nonce="nonceC0001", signature=s)[0], 403, "corps modifie en route")
        self.assertEqual(self.taches, [])
        # le vecteur de reference, pour qui ecrit un autre client
        attendu = hmac.new(JETON.encode(), b"GET\n/admin/rapports\n1700000000\nabcdefgh12345678\n" + hashlib.sha256(b"").hexdigest().encode(), hashlib.sha256).hexdigest()
        self.assertEqual(api_admin.signature(JETON, "get", "/admin/rapports", 1700000000, "abcdefgh12345678", b""), attendu)

    def test_adresse_non_autorisee(self):
        os.environ["OCC_ADMIN_IPS"] = "10.9.9.9"
        try:
            api_admin.configurer()
            r = appeler("GET", "/admin/rapports")
            self.assertEqual((r[0], json_de(r)["erreur"]), (403, "adresse"))
        finally:
            os.environ["OCC_ADMIN_IPS"] = "127.0.0.1"
            api_admin.configurer()

    # --------------------------------------------------------------- rapports
    def test_client_attend_fermeture_du_fichier_serveur(self):
        nom = "occupation-mois-2026-09.csv"
        self.poser(nom, CSV)
        client_termine = threading.Event()
        serveur_termine = threading.Event()
        observation = {}
        servir = api_admin.servir

        def servir_avec_ressource(h, fichier):
            with open(os.path.join(api_admin.DOSSIER_RAPPORTS, fichier), "rb"):
                servir(h, fichier)
                # Si appeler rend trop tot, ce signal arrive avant fermeture.
                observation["client_avant_fermeture"] = client_termine.wait(timeout=0.5)
            serveur_termine.set()

        def client():
            try:
                observation["reponse"] = appeler("GET", "/admin/rapports/" + nom)
            except BaseException as erreur:
                observation["erreur"] = erreur
            finally:
                client_termine.set()

        with patch.object(api_admin, "servir", side_effect=servir_avec_ressource):
            fil = threading.Thread(target=client)
            fil.start()
            try:
                self.assertTrue(client_termine.wait(timeout=5), "Client bloque")
                self.assertTrue(serveur_termine.wait(timeout=5), "Gestionnaire bloque")
                if "erreur" in observation:
                    raise observation["erreur"]
                self.assertFalse(observation["client_avant_fermeture"])
                self.assertEqual(observation["reponse"][2], CSV)
            finally:
                fil.join(timeout=5)
                self.assertFalse(fil.is_alive())

    def test_liste_et_contenu_des_rapports(self):
        self.poser("occupation-mois-2026-09.pdf", PDF, age=3000)
        self.poser("occupation-mois-2026-09.csv", CSV, age=3000)
        self.poser("occupation-annee-au-2026-10-01.pdf", PDF, age=2000)
        self.poser("occupation-demande-2026-10-01-au-2026-10-09.pdf", PDF, age=100)
        for bruit in ("rapport.log", "occupation-mois-2026-09.pdf.tmp", "occupation-mois-2026-9.pdf", "occupation-demande-x.pdf", "demande-rapport.resultat.json", "notes.txt"):
            self.poser(bruit, b"x")
        r = appeler("GET", "/admin/rapports")
        self.assertEqual(r[0], 200)
        d = json_de(r)
        self.assertEqual([x["nom"] for x in d["rapports"]], ["occupation-demande-2026-10-01-au-2026-10-09.pdf", "occupation-annee-au-2026-10-01.pdf",
                                                              "occupation-mois-2026-09.csv", "occupation-mois-2026-09.pdf"][:2] + sorted(["occupation-mois-2026-09.csv", "occupation-mois-2026-09.pdf"], reverse=True))
        self.assertEqual([x["type"] for x in d["rapports"]][:2], ["demande", "cumul"])
        self.assertEqual({x["nom"]: x["taille"] for x in d["rapports"]}["occupation-mois-2026-09.pdf"], len(PDF))
        self.assertEqual(d["demande"], {"etat": "aucune"})
        pdf = appeler("GET", "/admin/rapports/occupation-mois-2026-09.pdf")
        self.assertEqual((pdf[0], pdf[1]["Content-Type"], pdf[2]), (200, "application/pdf", PDF))
        self.assertIn("inline", pdf[1]["Content-Disposition"])
        csv = appeler("GET", "/admin/rapports/occupation-mois-2026-09.csv")
        self.assertEqual((csv[0], csv[1]["Content-Type"].split(";")[0], csv[2]), (200, "text/csv", CSV))

    def test_aucun_chemin_libre(self):
        self.poser("occupation-mois-2026-09.pdf", PDF)
        for chemin in ("/admin/rapports/rapport.log", "/admin/rapports/..", "/admin/rapports/occupation-mois-2026-10.pdf",
                       "/admin/rapports/..%2f..%2fchronos.env", "/admin/rapports/occupation-mois-2026-09.pdf%00.txt",
                       "/admin/rapports/sous/occupation-mois-2026-09.pdf", "/admin/inconnu", "/admin/"):
            self.assertEqual(appeler("GET", chemin)[0], 404, chemin)

    # ------------------------------------------------- suppression d'un rapport a la demande
    def test_suppression_d_un_rapport_a_la_demande(self):
        self.poser("occupation-demande-2026-10-01-au-2026-10-09.pdf", PDF)
        self.poser("occupation-demande-2026-10-01-au-2026-10-09.csv", CSV)
        self.poser("occupation-mois-2026-09.pdf", PDF)
        self.assertTrue(json_de(appeler("GET", "/admin/rapports"))["suppression"], "le collecteur annonce qu'il sait supprimer")
        r = appeler("POST", "/admin/rapports/occupation-demande-2026-10-01-au-2026-10-09.pdf/supprimer")
        self.assertEqual((r[0], json_de(r)), (200, {"ok": True, "supprime": "occupation-demande-2026-10-01-au-2026-10-09.pdf"}))
        restants = self.rapports()
        self.assertEqual(restants, ["occupation-demande-2026-10-01-au-2026-10-09.csv", "occupation-mois-2026-09.pdf"],
                         "un seul fichier part : l'autre format du meme rapport et l'historique restent")
        r = appeler("POST", "/admin/rapports/occupation-demande-2026-10-01-au-2026-10-09.pdf/supprimer")
        self.assertEqual((r[0], json_de(r)["erreur"]), (404, "inconnu"), "deja supprime : on le dit, rien d'autre ne part")
        self.assertEqual(len(self.rapports()), 2)
        self.assertEqual(appeler("POST", "/admin/rapports/occupation-demande-2026-10-01-au-2026-10-09.csv/supprimer")[0], 200)
        self.assertEqual(self.rapports(), ["occupation-mois-2026-09.pdf"])

    def test_seuls_les_rapports_a_la_demande_se_suppriment(self):
        for nom in ("occupation-mois-2026-09.pdf", "occupation-mois-2026-09.csv", "occupation-annee-au-2026-10-01.pdf", "occupation-annee-au-2026-10-01.csv"):
            self.poser(nom, PDF)
            r = appeler("POST", "/admin/rapports/%s/supprimer" % nom)
            self.assertEqual((r[0], json_de(r)["erreur"]), (403, "interdit"), nom)
            self.assertTrue(os.path.exists(os.path.join(api_admin.DOSSIER_RAPPORTS, nom)), "l'historique n'est jamais supprime : " + nom)

    def test_suppression_sans_chemin_libre_ni_effet_ailleurs(self):
        hors = os.path.join(TMP, "hors-dossier.txt")
        with open(hors, "w") as f:
            f.write("a ne pas toucher")
        self.poser("rapport.log", b"journal")
        self.poser("demande-rapport.resultat.json", b"{}")
        for chemin in ("/admin/rapports/rapport.log/supprimer", "/admin/rapports/demande-rapport.resultat.json/supprimer", "/admin/rapports/../hors-dossier.txt/supprimer",
                       "/admin/rapports/..%2fhors-dossier.txt/supprimer", "/admin/rapports/sous/occupation-demande-2026-10-01-au-2026-10-09.pdf/supprimer",
                       "/admin/rapports/occupation-demande-2026-10-01-au-2026-10-09.pdf%00.txt/supprimer", "/admin/rapports//supprimer", "/admin/rapports/supprimer",
                       "/admin/rapports/occupation-demande-2026-10-01-au-2026-10-09.pdf/supprimer/"):
            self.assertEqual(appeler("POST", chemin)[0], 404, chemin)
        self.assertEqual(sorted(os.listdir(api_admin.DOSSIER_RAPPORTS)), ["demande-rapport.resultat.json", "rapport.log"])
        self.assertTrue(os.path.exists(hors))
        self.poser("occupation-demande-2026-10-01-au-2026-10-09.pdf", PDF)
        self.assertEqual(appeler("GET", "/admin/rapports/occupation-demande-2026-10-01-au-2026-10-09.pdf/supprimer")[0], 404, "la route n'existe qu'en POST")
        self.assertTrue(os.path.exists(os.path.join(api_admin.DOSSIER_RAPPORTS, "occupation-demande-2026-10-01-au-2026-10-09.pdf")), "un GET ne supprime jamais")

    def test_suppression_refusee_sans_signature_et_avec_une_autre_adresse_de_route(self):
        self.poser("occupation-demande-2026-10-01-au-2026-10-09.pdf", PDF)
        nom = "occupation-demande-2026-10-01-au-2026-10-09.pdf"
        self.assertEqual(appeler("POST", "/admin/rapports/%s/supprimer" % nom, jeton=None)[0], 403, "sans signature")
        self.assertEqual(appeler("POST", "/admin/rapports/%s/supprimer" % nom, jeton=None, extra={"X-Token": JETON_POSTES})[0], 403, "le jeton des postes n'ouvre pas la suppression")
        t = int(time.time())
        signe_pour_lecture = api_admin.signature(JETON, "GET", "/admin/rapports/" + nom, t, "nonce0002abcd", b"")
        r = appeler("POST", "/admin/rapports/%s/supprimer" % nom, horodatage=t, nonce="nonce0002abcd", signature=signe_pour_lecture)
        self.assertEqual((r[0], json_de(r)["erreur"]), (403, "signature"), "une signature de lecture ne sert pas a supprimer")
        self.assertTrue(os.path.exists(os.path.join(api_admin.DOSSIER_RAPPORTS, nom)))

    def reserver(self):
        """Une demande admise par l'API, dont le consommateur n'a encore rien publie."""
        r = appeler("POST", "/admin/rapport", {"du": "2026-10-01", "au": "2026-10-09"})
        self.assertEqual(r[0], 202, r[2])
        return json_de(r)["id"]

    def terminer(self, code=0):
        api_admin.protocole().executer(lambda demande: {"code": code, "fichiers": [], "message": "fin fictive"})

    def supprimer_a_la_demande(self, nom):
        """(code HTTP, erreur, le fichier est-il encore la)."""
        r = appeler("POST", "/admin/rapports/%s/supprimer" % nom)
        return r[0], json_de(r).get("erreur"), os.path.exists(os.path.join(api_admin.DOSSIER_RAPPORTS, nom))

    def console(self, du="2026-10-01", au="2026-10-09"):
        """La console Chronos, dans un AUTRE processus : demande_rapport.py --demander."""
        script = (
            "import sys; sys.path.insert(0, sys.argv[1]); import api_admin, demande_rapport\n"
            "chemins = sys.argv[2:5]\n"
            "api_admin.DOSSIER_RAPPORTS, api_admin.DEMANDE, api_admin.RESULTAT = chemins\n"
            "api_admin.os.name = 'nt'; api_admin.tache_existe = lambda: True; api_admin.lancer_tache = lambda: ''\n"
            "sys.argv = ['demande_rapport.py', '--demander', sys.argv[5], sys.argv[6]]\n"
            "sys.exit(demande_rapport.cli())\n")
        r = subprocess.run([sys.executable, "-c", script, os.path.join(RACINE, "serveur"), api_admin.DOSSIER_RAPPORTS,
                            api_admin.DEMANDE, api_admin.RESULTAT, du, au],
                           capture_output=True, encoding="utf-8", errors="replace", timeout=60,
                           env=dict(os.environ, PYTHONIOENCODING="utf-8"))
        lignes = r.stdout.strip().splitlines()
        self.assertTrue(lignes, r.stderr)
        return json.loads(lignes[-1])

    def test_demande_de_la_console_pendant_la_suppression(self):
        nom = "occupation-demande-2026-09-01-au-2026-09-30.pdf"
        self.poser(nom, PDF)
        vraie_suppression, vu = os.remove, {}

        def supprimer_pendant_une_demande(chemin, *a, **k):
            if os.path.basename(chemin) == nom:            # le controle est passe, le fichier est encore la
                vu["console"] = self.console()
                vu["demande_ecrite"] = os.path.exists(api_admin.DEMANDE)
            return vraie_suppression(chemin, *a, **k)
        with patch("api_admin.os.remove", supprimer_pendant_une_demande):
            self.assertEqual(self.supprimer_a_la_demande(nom), (200, None, False))
        self.assertEqual((vu["console"]["http"], vu["console"]["erreur"]), (409, "en_cours"),
                         "la console ne reserve rien entre le controle et la suppression")
        self.assertFalse(vu["demande_ecrite"])
        self.assertEqual(self.console()["http"], 202, "les verrous sont rendus : la demande suivante passe")

    def test_suppression_pendant_une_demande_de_la_console(self):
        nom = "occupation-demande-2026-09-01-au-2026-09-30.pdf"
        self.poser(nom, PDF)
        self.assertEqual(self.console()["http"], 202)
        self.assertEqual(self.supprimer_a_la_demande(nom), (409, "en_cours", True))
        self.terminer()
        self.assertEqual(self.supprimer_a_la_demande(nom), (200, None, False), "la demande est finie : la suppression est possible")

    def test_suppression_refusee_tant_que_le_consommateur_tourne(self):
        nom = "occupation-demande-2026-09-01-au-2026-09-02.pdf"
        self.poser(nom, PDF)
        self.reserver()
        pendant = []

        def produire(demande):
            pendant.append(self.supprimer_a_la_demande(nom))
            return {"code": 0, "fichiers": [], "message": "rapport produit"}
        self.assertEqual(api_admin.protocole().executer(produire), 0)
        self.assertEqual(pendant, [(409, "en_cours", True)])
        # Resultat deja publie, mais le processus n'a pas encore rendu son verrou.
        with verrou(api_admin.protocole().execution):
            self.assertEqual(self.supprimer_a_la_demande(nom), (409, "en_cours", True))
        self.assertEqual(self.supprimer_a_la_demande(nom), (200, None, False))

    def test_suppression_ne_gene_pas_un_consommateur_qui_demarre(self):
        # Refuser ne doit jamais prendre le verrou d'execution : un consommateur qui
        # demarrerait a cet instant echouerait et la demande resterait reservee.
        nom = "occupation-demande-2026-09-01-au-2026-09-02.pdf"
        self.poser(nom, PDF)
        self.reserver()
        vrai_refus, libres = api_admin._refus_suppression, []

        def refus_observe(suivi):
            with verrou(api_admin.protocole().execution):
                libres.append(suivi["etat"])
            return vrai_refus(suivi)
        with patch("api_admin._refus_suppression", refus_observe):
            self.assertEqual(self.supprimer_a_la_demande(nom), (409, "en_cours", True))
        self.assertEqual(libres, ["en_cours"])

    def test_suppression_refusee_quand_la_demande_a_expire(self):
        # "expire" = aucun resultat fiable, pas "finie".
        # La tache peut durer trente minutes : le fichier doit rester.
        nom = "occupation-demande-2026-09-01-au-2026-09-02.pdf"
        self.poser(nom, PDF)
        identifiant = self.reserver()
        with open(api_admin.DEMANDE, encoding="utf-8") as f:
            demande = json.load(f)
        demande["cree"] = time.time() - 20 * 60
        ecrire(api_admin.DEMANDE, demande)
        r = appeler("POST", "/admin/rapports/%s/supprimer" % nom)
        self.assertEqual((r[0], json_de(r)["erreur"]), (409, "incertain"))
        self.assertEqual(json_de(r)["etat"]["etat"], "expire", "la reponse dit pourquoi")
        self.assertTrue(os.path.exists(os.path.join(api_admin.DOSSIER_RAPPORTS, nom)), "rien ne part tant que la fin est incertaine")
        api_admin.protocole().liberer(identifiant)           # decision explicite, apres verification
        self.assertEqual(self.supprimer_a_la_demande(nom), (200, None, False))

    def test_suppression_refusee_quand_le_resultat_est_illisible(self):
        nom = "occupation-demande-2026-09-01-au-2026-09-02.pdf"
        self.poser(nom, PDF)
        identifiant = self.reserver()
        self.poser(os.path.basename(api_admin.protocole().archive(identifiant)), b'{"code": 0, "fichiers": [')
        self.assertEqual(self.supprimer_a_la_demande(nom), (409, "incertain", True))

    def test_suppression_apres_une_demande_en_echec(self):
        nom = "occupation-demande-2026-09-01-au-2026-09-02.pdf"
        self.poser(nom, PDF)
        self.reserver()
        self.terminer(code=1)
        self.assertEqual(self.supprimer_a_la_demande(nom), (200, None, False), "un echec publie est une fin connue")

    def test_suppression_d_un_nom_absent_ne_cree_rien(self):
        r = appeler("POST", "/admin/rapports/occupation-demande-2026-10-01-au-2026-10-09.pdf/supprimer")
        self.assertEqual(r[0], 404)
        self.assertEqual(os.listdir(api_admin.DOSSIER_RAPPORTS), [])

    def test_suppression_impossible_est_dite_sans_rien_perdre(self):
        nom = "occupation-demande-2026-10-01-au-2026-10-09.pdf"
        self.poser(nom, PDF)

        def refuse(chemin, *a, **k):
            raise PermissionError(13, "Acces refuse", chemin)
        with patch("api_admin.os.remove", refuse):
            r = appeler("POST", "/admin/rapports/%s/supprimer" % nom)
        self.assertEqual((r[0], json_de(r)["erreur"]), (500, "systeme"))
        self.assertIn("PermissionError", json_de(r)["message"], "la cause est dite")
        self.assertNotIn(api_admin.DOSSIER_RAPPORTS, json_de(r)["message"], "aucun chemin du serveur dans la reponse")
        self.assertTrue(os.path.exists(os.path.join(api_admin.DOSSIER_RAPPORTS, nom)))

    # ------------------------------------------------------ rapport a la demande
    def test_demande_suivi_et_resultat(self):
        r = appeler("POST", "/admin/rapport", {"du": "2026-10-01", "au": "2026-10-09", "envoyer": False})
        self.assertEqual(r[0], 202, r[2])
        d = json_de(r)
        self.assertEqual(d["attendu"], "occupation-demande-2026-10-01-au-2026-10-09")
        self.assertEqual(d["etat"]["etat"], "en_cours")
        with open(api_admin.DEMANDE, "rb") as f:
            brut = f.read()
        self.assertFalse(brut.startswith(b"\xef\xbb\xbf"), "UTF-8 sans BOM, comme la console")
        demande = json.loads(brut)
        self.assertEqual(demande.pop("id"), d["id"])
        self.assertGreater(demande.pop("cree"), 0)
        self.assertEqual(demande, {"du": "2026-10-01", "au": "2026-10-09", "envoyer": False})
        self.assertEqual(len(self.taches), 1, "la tache est lancee une fois")
        self.assertEqual(json_de(appeler("GET", "/admin/rapport/etat"))["etat"], "en_cours")
        r = appeler("POST", "/admin/rapport", {"du": "2026-10-01", "au": "2026-10-02"})
        self.assertEqual((r[0], json_de(r)["erreur"]), (409, "en_cours"))
        self.assertEqual(len(self.taches), 1)
        api_admin.protocole().executer(lambda demande: {
            "code": 0, "fichiers": ["occupation-demande-2026-10-01-au-2026-10-09.pdf", "occupation-demande-2026-10-01-au-2026-10-09.csv"], "message": "rapport produit"})
        e = json_de(appeler("GET", "/admin/rapport/etat"))
        self.assertEqual((e["etat"], e["code"], e["message"], len(e["fichiers"])), ("termine", 0, "rapport produit", 2))
        self.assertEqual(e["demande"], {"du": "2026-10-01", "au": "2026-10-09", "envoyer": False})
        self.assertEqual(appeler("POST", "/admin/rapport", {"du": "2026-10-05", "au": "2026-10-06", "envoyer": True})[0], 202, "une demande terminee n'empeche pas la suivante")
        ancien = json_de(appeler("GET", "/admin/rapport/etat?id=" + d["id"]))
        self.assertEqual((ancien["etat"], ancien["id"]), ("termine", d["id"]))
        self.assertEqual(json_de(appeler("GET", "/admin/rapport/etat"))["demande"]["envoyer"], True)

    def test_un_resultat_de_la_demande_precedente_ne_compte_pas(self):
        appeler("POST", "/admin/rapport", {"du": "2026-10-01", "au": "2026-10-02"})
        with open(api_admin.RESULTAT, "w", encoding="utf-8") as f:
            json.dump({"id": "b" * 32, "code": 2, "fichiers": [], "message": "aucun jour de classe"}, f)
        old = time.time() - 3600
        os.utime(api_admin.RESULTAT, (old, old))                  # resultat plus ancien que la demande
        self.assertEqual(json_de(appeler("GET", "/admin/rapport/etat"))["etat"], "en_cours")
        os.utime(api_admin.DEMANDE, (old - 10, old - 10))
        os.utime(api_admin.RESULTAT, (old, old))
        self.assertEqual(json_de(appeler("GET", "/admin/rapport/etat"))["etat"], "en_cours",
                         "l'ordre des dates de fichier n'attribue jamais un ancien resultat")
        api_admin.protocole().executer(lambda demande: {"code": 2, "fichiers": [], "message": "aucun jour de classe"})
        e = json_de(appeler("GET", "/admin/rapport/etat"))
        self.assertEqual((e["etat"], e["code"]), ("termine", 2))

    def test_demande_sans_reponse_expire(self):
        appeler("POST", "/admin/rapport", {"du": "2026-10-01", "au": "2026-10-02"})
        vieux = time.time() - 20 * 60
        with open(api_admin.DEMANDE, encoding="utf-8") as f:
            demande = json.load(f)
        demande["cree"] = vieux
        from protocole_rapport import ecrire
        ecrire(api_admin.DEMANDE, demande)
        e = json_de(appeler("GET", "/admin/rapport/etat"))
        self.assertEqual(e["etat"], "expire")
        self.assertIn("rapport.log", e["message"])
        self.assertEqual(appeler("POST", "/admin/rapport", {"du": "2026-10-01", "au": "2026-10-02"})[0], 409, "le delai ne libere pas une demande")

    def test_demandes_invalides(self):
        cas = [({"du": "2026-10-09", "au": "2026-10-01"}, "précède"), ({"du": "demain", "au": "2026-10-01"}, "AAAA-MM-JJ"), ({"au": "2026-10-01"}, "AAAA-MM-JJ"),
               ({"du": "2025-01-01", "au": "2026-12-31"}, "trop longue"), ({"du": "2026-10-01", "au": "2026-10-02", "envoyer": "oui"}, "vrai ou faux"),
               ({"du": "2026-02-30", "au": "2026-03-01"}, "AAAA-MM-JJ"),
               ({"du": "2026-07-31", "au": "2026-08-01"}, "plusieurs années scolaires")]
        for corps, mot in cas:
            r = appeler("POST", "/admin/rapport", corps)
            self.assertEqual(r[0], 422, corps)
            self.assertIn(mot, json_de(r)["message"], corps)
        self.assertEqual(self.taches, [], "rien n'est lance pour une demande invalide")
        self.assertFalse(os.path.exists(api_admin.DEMANDE))
        self.assertEqual(appeler("POST", "/admin/rapport", None)[0], 400, "corps absent")
        t = int(time.time())
        gros = b'{"du":"' + b"x" * 5000 + b'"}'
        c = http.client.HTTPConnection("127.0.0.1", PORT, timeout=10)
        c.request("POST", "/admin/rapport", body=gros, headers={"X-Time": str(t), "X-Nonce": "gros0001abcd", "X-Signature": api_admin.signature(JETON, "POST", "/admin/rapport", t, "gros0001abcd", gros)})
        self.assertEqual(c.getresponse().status, 400, "corps trop gros")
        c.close()

    def test_tache_absente_ou_qui_ne_part_pas(self):
        api_admin.tache_existe = lambda: False
        r = appeler("POST", "/admin/rapport", {"du": "2026-10-01", "au": "2026-10-02"})
        self.assertEqual((r[0], json_de(r)["erreur"]), (412, "tache"))
        self.assertFalse(os.path.exists(api_admin.DEMANDE))
        api_admin.tache_existe = lambda: True
        def refuser():
            raise api_admin.LancementRefuse("Acces refuse")
        api_admin.lancer_tache = refuser
        r = appeler("POST", "/admin/rapport", {"du": "2026-10-01", "au": "2026-10-02"})
        self.assertEqual((r[0], json_de(r)["erreur"]), (500, "lancement"))
        self.assertIn("Acces refuse", json_de(r)["message"])
        self.assertFalse(os.path.exists(api_admin.DEMANDE), "un refus net sans consommateur libere la demande")
        self.assertEqual(json_de(appeler("GET", "/admin/rapport/etat"))["etat"], "aucune")
        api_admin.lancer_tache = lambda: ""
        self.assertEqual(appeler("POST", "/admin/rapport", {"du": "2026-10-01", "au": "2026-10-02"})[0], 202)

    def test_lancement_non_confirme_reste_reserve(self):
        api_admin.lancer_tache = lambda: "Retour de lancement incertain"
        r = appeler("POST", "/admin/rapport", {"du": "2026-10-01", "au": "2026-10-02"})
        self.assertEqual((r[0], json_de(r)["erreur"]), (500, "lancement"))
        self.assertTrue(os.path.exists(api_admin.DEMANDE))
        self.assertEqual(json_de(appeler("GET", "/admin/rapport/etat"))["etat"], "expire")
        self.assertEqual(appeler("POST", "/admin/rapport", {"du": "2026-10-01", "au": "2026-10-02"})[0], 409)

    # ----------------------------------------------- le collecteur reste le meme
    def test_les_routes_des_postes_ne_changent_pas(self):
        c = http.client.HTTPConnection("127.0.0.1", PORT, timeout=10)
        c.request("GET", "/sante")
        r = c.getresponse()
        self.assertEqual((r.status, json.loads(r.read())["statut"]), (200, "ok"))
        c.request("GET", "/occupation")
        r = c.getresponse()
        r.read()
        self.assertEqual(r.status, 200)
        c.request("POST", "/occupation", body=json.dumps({"poste": "POSTE-00001", "idle": 5, "locked": False}), headers={"X-Token": JETON_POSTES, "Content-Type": "application/json"})
        r = c.getresponse()
        self.assertEqual((r.status, json.loads(r.read())), (200, {"ok": True}))
        c.request("POST", "/occupation", body=json.dumps({"poste": "POSTE-00001", "idle": 5}), headers={"X-Token": JETON, "Content-Type": "application/json"})
        r = c.getresponse()
        r.read()
        self.assertEqual(r.status, 403, "le jeton d'administration n'ouvre pas non plus les routes des postes")
        c.close()


if __name__ == "__main__":
    unittest.main(verbosity=2)
