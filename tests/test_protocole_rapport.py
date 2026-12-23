"""Protocole des demandes sur fichiers fictifs et vrais processus locaux."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "serveur"))
from protocole_rapport import Protocole, Occupe, Invalide, LancementRefuse, LancementIncertain, verrou, ecrire, lire


class Demandes(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="chronos-protocole-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.donnees = self.root / "donnees"
        self.donnees.mkdir()
        self.p = Protocole(self.donnees / "demande.json", self.root / "rapports/resultat.json")
        self.corps = {"du": "2026-09-01", "au": "2026-09-02", "envoyer": False}
        self.ok = {"code": 0, "message": "produit", "fichiers": ["rapport.pdf"]}

    def soumettre(self):
        return self.p.soumettre(self.corps, lambda: "")

    def test_resultat_autre_identifiant_meme_plus_recent_est_ignore(self):
        demande = self.soumettre()
        ecrire(self.p.resultat, dict(self.ok, id="b" * 32))
        self.assertEqual(self.p.etat()["etat"], "en_cours")
        self.assertEqual(self.p.etat()["id"], demande["id"])
        with self.assertRaises(Occupe):
            self.soumettre()

    def test_une_demande_reservee_ne_change_jamais_meme_apres_delai(self):
        demande = self.soumettre()
        avant = self.p.demande.read_bytes()
        with patch("protocole_rapport.time.time", return_value=demande["cree"] + 3600):
            self.assertEqual(self.p.etat()["etat"], "expire")
            with self.assertRaises(Occupe):
                self.soumettre()
        self.assertEqual(self.p.demande.read_bytes(), avant)

    def test_resultats_correlent_et_restent_lisibles_apres_demande_suivante(self):
        premiere = self.soumettre()
        self.assertEqual(self.p.executer(lambda d: self.ok), 0)
        resultat = self.p.etat()
        self.assertEqual((resultat["etat"], resultat["id"]), ("termine", premiere["id"]))
        deuxieme = self.soumettre()
        self.assertNotEqual(premiere["id"], deuxieme["id"])
        self.assertEqual(self.p.etat()["etat"], "en_cours")
        self.assertEqual(self.p.etat(premiere["id"])["message"], "produit")

    def test_double_execution_ne_produit_et_n_envoie_qu_une_fois(self):
        self.soumettre()
        traitement = Mock(return_value=self.ok)
        self.assertEqual(self.p.executer(traitement), 0)
        self.assertEqual(self.p.executer(traitement), 0)
        traitement.assert_called_once()

    def test_lancement_en_erreur_ou_exception_reste_reserve(self):
        for lanceur in (Mock(return_value="refus"), Mock(side_effect=TimeoutError)):
            with self.subTest(lanceur=lanceur):
                with self.assertRaises(Exception):
                    self.p.soumettre(self.corps, lanceur)
                demande = lire(self.p.demande)
                self.assertEqual(self.p.etat()["etat"], "expire")
                with self.assertRaises(Occupe):
                    self.soumettre()
                self.p.liberer(demande["id"])

    def test_refus_net_sans_consommateur_annule_et_permet_une_nouvelle_demande(self):
        with self.assertRaises(LancementRefuse):
            self.p.soumettre(self.corps, Mock(side_effect=LancementRefuse("tache desactivee")))
        self.assertEqual(self.p.etat(), {"etat": "aucune"})
        self.assertFalse(self.p.demande.exists())
        self.soumettre()

    def test_refus_net_avec_consommateur_actif_reste_incertain(self):
        execution = verrou(self.p.execution)
        def lancer():
            execution.__enter__()
            raise LancementRefuse("refus pendant un autre depart")
        try:
            with self.assertRaises(LancementIncertain):
                self.p.soumettre(self.corps, lancer)
            self.assertTrue(lire(self.p.demande)["lancement_incertain"])
            self.assertEqual(self.p.etat()["etat"], "expire")
        finally:
            execution.__exit__(None, None, None)

    def test_execution_interrompue_ne_relance_pas_le_traitement(self):
        demande = self.soumettre()
        def interrompre(_):
            raise KeyboardInterrupt()
        with self.assertRaises(KeyboardInterrupt):
            self.p.executer(interrompre)
        traitement = Mock(return_value=self.ok)
        with self.assertRaises(Invalide):
            self.p.executer(traitement)
        traitement.assert_not_called()
        self.p.liberer(demande["id"])
        self.soumettre()

    def test_resultat_invalide_ou_publication_interrompue_bloque_reexecution(self):
        demande = self.soumettre()
        remplacer = os.replace
        def panne_resultat(source, destination):
            if Path(destination) == self.p.archive(demande["id"]):
                raise OSError("simulation publication interrompue apres traitement")
            return remplacer(source, destination)
        with patch("protocole_rapport.os.replace", side_effect=panne_resultat):
            with self.assertRaises(OSError):
                self.p.executer(lambda d: self.ok)
        with self.assertRaises(Invalide):
            self.p.executer(lambda d: self.fail("ne doit pas produire a nouveau"))
        self.assertEqual(list(self.p.resultat.parent.glob(".demande-*")), [])

    def test_resultat_partiel_ne_devient_jamais_termine(self):
        demande = self.soumettre()
        for res in ({"id": demande["id"], "code": 0},
                    dict(self.ok, id=demande["id"], code=True),
                    dict(self.ok, id=demande["id"], fichiers=["../autre.pdf"])):
            with self.subTest(res=res):
                ecrire(self.p.archive(demande["id"]), res)
                self.assertEqual(self.p.etat()["etat"], "expire")
                with self.assertRaises(Occupe):
                    self.soumettre()

    def test_ancien_ou_json_invalide_demande_une_liberation_explicite(self):
        for brut in (json.dumps(self.corps).encode(), b"{", b"[]"):
            self.p.demande.write_bytes(brut)
            etat = self.p.etat()
            self.assertEqual(etat["etat"], "expire")
            with self.assertRaises(Occupe):
                self.soumettre()
            with self.assertRaises(Invalide):
                self.p.liberer("mauvais")
            self.p.liberer(etat["id"])
            self.assertEqual(self.p.etat(), {"etat": "aucune"})

    def test_ancienne_demande_terminee_accepte_la_suivante(self):
        self.p.resultat.parent.mkdir()
        for code in (0, 1, 2):
            with self.subTest(code=code):
                ecrire(self.p.demande, self.corps)
                ecrire(self.p.resultat, dict(self.ok, code=code))
                os.utime(self.p.demande, (1000, 1000))
                os.utime(self.p.resultat, (1000, 1000))
                etat = self.p.etat()
                self.assertEqual((etat["etat"], etat["code"]), ("termine", code))
                self.assertTrue(etat["id"].startswith("ancienne-"))
                nouvelle = self.soumettre()
                self.assertFalse(nouvelle["id"].startswith("ancienne-"))
                self.p.liberer(nouvelle["id"])

    def test_ancien_resultat_douteux_ne_libere_pas_la_demande(self):
        self.p.resultat.parent.mkdir()
        ecrire(self.p.demande, self.corps)
        os.utime(self.p.demande, (1000, 1000))
        for resultat in (dict(self.ok, code=True), dict(self.ok, code=3),
                         dict(self.ok, fichiers=["../autre.pdf"]),
                         dict(self.ok, id="b" * 32), {"code": 0},
                         dict(self.ok, message=123)):
            with self.subTest(resultat=resultat):
                ecrire(self.p.resultat, resultat)
                os.utime(self.p.resultat, (1001, 1001))
                self.assertEqual(self.p.etat()["etat"], "expire")
                with self.assertRaises(Occupe):
                    self.soumettre()
        ecrire(self.p.resultat, self.ok)
        os.utime(self.p.resultat, (999, 999))
        self.assertEqual(self.p.etat()["etat"], "expire")
        with self.assertRaises(Occupe):
            self.soumettre()

    def test_remplacement_temporairement_refuse_reessaie_sans_perdre_ancien(self):
        self.p.resultat.parent.mkdir()
        ecrire(self.p.resultat, self.ok)
        avant = self.p.resultat.read_bytes()
        remplacer = os.replace
        echecs = 0
        def remplacer_apres_refus(source, destination):
            nonlocal echecs
            self.assertEqual(Path(destination).read_bytes(), avant)
            if echecs < 2:
                echecs += 1
                raise PermissionError("lecture concurrente fictive")
            return remplacer(source, destination)
        with patch("protocole_rapport.os.replace", side_effect=remplacer_apres_refus) as appel, \
                patch("protocole_rapport.time.sleep") as attendre:
            ecrire(self.p.resultat, dict(self.ok, message="nouveau"))
        self.assertEqual(appel.call_count, 3)
        self.assertEqual(attendre.call_count, 2)
        self.assertEqual(lire(self.p.resultat)["message"], "nouveau")
        self.assertEqual(list(self.p.resultat.parent.glob(".demande-*")), [])

    def test_refus_persistant_reste_borne_et_preserve_ancien(self):
        self.p.resultat.parent.mkdir()
        ecrire(self.p.resultat, self.ok)
        avant = self.p.resultat.read_bytes()
        with patch("protocole_rapport.os.replace", side_effect=PermissionError) as appel, \
                patch("protocole_rapport.time.sleep") as attendre:
            with self.assertRaises(PermissionError):
                ecrire(self.p.resultat, dict(self.ok, message="non publie"))
        self.assertEqual(appel.call_count, 10)
        self.assertEqual(attendre.call_count, 9)
        self.assertLessEqual(sum(c.args[0] for c in attendre.call_args_list), 1)
        self.assertEqual(self.p.resultat.read_bytes(), avant)
        self.assertEqual(list(self.p.resultat.parent.glob(".demande-*")), [])

    @unittest.skipUnless(os.name == "nt", "partage natif des fichiers Windows")
    def test_publication_apres_vrai_refus_windows_par_un_lecteur(self):
        import ctypes
        from ctypes import wintypes
        self.soumettre()
        kernel = ctypes.WinDLL("kernel32", use_last_error=True)
        kernel.CreateFileW.argtypes = (wintypes.LPCWSTR, wintypes.DWORD, wintypes.DWORD,
                                      ctypes.c_void_p, wintypes.DWORD, wintypes.DWORD, wintypes.HANDLE)
        kernel.CreateFileW.restype = wintypes.HANDLE
        kernel.CloseHandle.argtypes = (wintypes.HANDLE,)
        handle = kernel.CreateFileW(str(self.p.demande), 0x80000000, 3, None, 3, 0x80, None)
        self.assertNotEqual(handle, ctypes.c_void_p(-1).value)
        pret = self.root / "refus-observe"
        enfant = None
        script = """
import os,sys
from pathlib import Path
sys.path.insert(0,sys.argv[1])
from protocole_rapport import ecrire
original=os.replace
def remplacer(source,cible):
    try:
        return original(source,cible)
    except PermissionError:
        Path(sys.argv[4]).write_text('refus Windows observe')
        raise
os.replace=remplacer
ecrire(sys.argv[2],{'nouveau':True})
"""
        try:
            try:
                enfant = self.enfant(script, str(pret))
                limite = time.monotonic() + 10
                while not pret.exists() and enfant.poll() is None and time.monotonic() < limite:
                    time.sleep(.01)
                self.assertTrue(pret.exists(), "le refus natif du remplacement n'a pas ete observe")
            finally:
                kernel.CloseHandle(handle)
            out, err = enfant.communicate(timeout=10)
            self.assertEqual((enfant.returncode, out, err), (0, "", ""))
            self.assertEqual(lire(self.p.demande), {"nouveau": True})
        finally:
            if enfant is not None and enfant.poll() is None:
                enfant.kill()
                enfant.communicate(timeout=10)

    def test_creation_verrou_concurrente_ne_fuit_pas_permissionerror(self):
        chemin = self.root / "verrou-neuf"
        fichier = open(chemin, "a+b", buffering=0)
        class FluxConcurrent:
            def __enter__(self):
                return self
            def __exit__(self, *_):
                fichier.close()
            def fileno(self):
                return fichier.fileno()
            def seek(self, *args):
                return fichier.seek(*args)
            def write(self, _):
                os.write(fichier.fileno(), b"0")
                raise PermissionError("un autre createur a deja initialise l'octet")
            def flush(self):
                return fichier.flush()
        with patch.object(Path, "open", return_value=FluxConcurrent()):
            with verrou(chemin):
                self.assertFalse(fichier.closed)
        self.assertEqual(chemin.read_bytes(), b"0")

    def test_creation_verrou_refusee_sans_octet_reste_une_erreur(self):
        chemin = self.root / "verrou-interdit"
        with open(chemin, "a+b", buffering=0) as fichier:
            flux = Mock(wraps=fichier)
            flux.__enter__ = Mock(return_value=flux)
            flux.__exit__ = Mock(return_value=False)
            flux.write.side_effect = PermissionError("ecriture vraiment interdite")
            with patch.object(Path, "open", return_value=flux):
                with self.assertRaises(PermissionError):
                    with verrou(chemin):
                        self.fail("un verrou sans octet ne doit pas masquer le refus")

    def test_refus_lecture_ne_signifie_pas_absence(self):
        self.soumettre()
        with patch("protocole_rapport.lire", side_effect=PermissionError):
            self.assertEqual(self.p.etat()["etat"], "expire")
            with self.assertRaises(Occupe):
                self.soumettre()

    def test_ecriture_atomique_conserve_ancienne_demande_si_remplacement_echoue(self):
        demande = self.soumettre()
        avant = self.p.demande.read_bytes()
        with patch("protocole_rapport.os.replace", side_effect=OSError):
            with self.assertRaises(OSError):
                ecrire(self.p.demande, dict(demande, du="2026-09-04"))
        self.assertEqual(self.p.demande.read_bytes(), avant)
        self.assertEqual(list(self.donnees.glob(".demande-*")), [])

    def enfant(self, source, *arguments):
        return subprocess.Popen([sys.executable, "-I", "-c", source, str(Path(__file__).resolve().parents[1] / "serveur"),
                                 str(self.p.demande), str(self.p.resultat), *arguments],
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)

    def test_vraies_demandes_concurrentes_entre_processus(self):
        script = """
import sys, time
sys.path.insert(0, sys.argv[1])
from protocole_rapport import Protocole, Occupe
p=Protocole(sys.argv[2],sys.argv[3])
try:
    p.soumettre({'du':'2026-09-01','au':'2026-09-02','envoyer':False},lambda:time.sleep(.2))
    print('acceptee')
except Occupe:
    print('refusee')
"""
        enfants = [self.enfant(script) for _ in range(6)]
        try:
            sorties = []
            for enfant in enfants:
                out, err = enfant.communicate(timeout=15)
                self.assertEqual((enfant.returncode, err), (0, ""))
                sorties.append(out.strip())
            self.assertEqual(sorties.count("acceptee"), 1, sorties)
            self.assertEqual(sorties.count("refusee"), 5, sorties)
        finally:
            for enfant in enfants:
                if enfant.poll() is None:
                    enfant.kill()
                enfant.communicate()

    def test_processus_actif_interdit_double_depart_liberation_et_nouvelle_demande(self):
        demande = self.soumettre()
        script = """
import sys,time
from pathlib import Path
sys.path.insert(0,sys.argv[1])
from protocole_rapport import Protocole
p=Protocole(sys.argv[2],sys.argv[3])
def traiter(d):
    Path(sys.argv[4]).write_text('pret')
    time.sleep(30)
    return {'code':0,'fichiers':[],'message':'fini'}
p.executer(traiter)
"""
        pret = self.root / "pret.txt"
        enfant = self.enfant(script, str(pret))
        try:
            limite = time.monotonic() + 10
            while not pret.exists() and enfant.poll() is None and time.monotonic() < limite:
                time.sleep(0.02)
            self.assertTrue(pret.exists(), "le processus d'essai n'est pas pret")
            with self.assertRaises(Occupe):
                self.p.liberer(demande["id"])
            with self.assertRaises(Occupe):
                self.p.executer(lambda d: self.fail("double traitement"))
            with self.assertRaises(Occupe):
                self.soumettre()
        finally:
            enfant.kill()
            enfant.communicate(timeout=10)
        with self.assertRaises(Invalide):
            self.p.executer(lambda d: self.fail("reprise automatique apres crash"))
        self.p.liberer(demande["id"])
        self.soumettre()

    def test_consommateur_n_ecrit_pas_dans_dossier_donnees(self):
        self.soumettre()
        avant = {p.name: p.read_bytes() for p in self.donnees.iterdir()}
        self.p.executer(lambda d: self.ok)
        self.assertEqual({p.name: p.read_bytes() for p in self.donnees.iterdir()}, avant)


if __name__ == "__main__":
    unittest.main()
