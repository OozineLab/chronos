#!/usr/bin/env python3
"""
Journal d'utilisation : combien de minutes chaque poste a-t-il ete utilise,
jour par jour. Alimente par le collecteur, lu par rapport.py.

Les tables :

  parc      : etat du parc vu par Active Directory, avec la date de premiere et
              de derniere apparition de chaque poste. C'est ce qui permet de ne
              pas penaliser un PC installe en cours d'annee, ni de faire
              disparaitre l'historique d'un PC retire.

  presence  : une ligne par (jour, poste, salle) avec le cumul de minutes
              d'activite reelle. La salle est figee dans la ligne : un poste
              deplace en cours d'annee garde son historique dans chaque salle.

  inventaire : les postes de l'annuaire, jour par jour (denominateur).

  signal    : le dernier jour ou chaque poste a emis, quel que soit son etat
              (utilise, en veille, verrouille). Une seule date par poste,
              ecrasee : ce n'est pas un journal des connexions. Elle sert a
              reperer les postes muets (personne ne s'y connecte, ou poste
              eteint, debranche, sans GPO).

  plein_ecran_debut : le premier jour ou un plein ecran sans action a compte comme
              une utilisation, tous postes confondus. Une seule ligne, jamais
              ecrasee : le rapport dit ainsi a partir de quand la regle
              s'applique, et un cumul annuel ne melange pas deux regles sans le dire.

  dernier_creneau : le dernier creneau valide par poste, remplace a chaque lot.
              Marqueur technique de deduplication, pas un historique des creneaux.

Toujours aucune donnee nominative : on sait qu'un poste a servi, jamais a qui.
"""

import os
import logging
import sqlite3
import threading
import time
from datetime import date

# Charge la configuration si besoin, et donne le dossier de donnees propre au
# systeme : /var/lib/occupation sous Linux, comme a l'origine, et
# %ProgramData%\Chronos sous Windows.
from configuration import DOSSIER_DONNEES
from regles_comptage import creneau_deja_compte, regrouper_creneaux
from schema_base import SCHEMA, initialiser_schema

log = logging.getLogger("journal")

CHEMIN_DEFAUT = os.getenv("OCC_BASE", os.path.join(DOSSIER_DONNEES, "occupation.sqlite"))



class Journal:
    """Accumule en memoire et ecrit par lots : un battement ne touche pas le disque."""

    def __init__(self, chemin=CHEMIN_DEFAUT, periode_ecriture=30):
        self.chemin = chemin
        dossier = os.path.dirname(chemin)
        if dossier:
            os.makedirs(dossier, exist_ok=True)
        self._conn = sqlite3.connect(chemin, check_same_thread=False)
        try:
            initialiser_schema(self._conn)
            self._conn.execute("PRAGMA journal_mode=WAL")
            self._conn.execute("PRAGMA synchronous=NORMAL")
        except Exception:
            self._conn.close()
            raise

        self._verrou = threading.Lock()
        self._erreur_ecriture = False
        self._verrou_sqlite = threading.Lock()  # toutes les transactions de cette connexion
        self._en_attente = {}        # (poste, creneau) -> (jour, salle), en memoire seulement
        self._creneaux = dict(self._conn.execute("SELECT poste, creneau FROM dernier_creneau"))
        self._signaux = {}           # poste -> jour du signal, a ecrire
        self._signaux_ecrits = {}    # poste -> jour deja ecrit : une ecriture par jour
        self._plein_ecran_debut = self._conn.execute(   # deja connu : rien a ecrire
            "SELECT MIN(jour) FROM plein_ecran_debut").fetchone()[0]
        self._plein_ecran_a_ecrire = None
        self._periode = periode_ecriture
        self._arret = threading.Event()
        self._fil = threading.Thread(target=self._boucle, daemon=True)
        self._fil.start()

    # ------------------------------------------------------------------ ecriture

    def noter_activite(self, poste, salle, horodatage=None):
        """Compte un creneau de 5 min pour ce poste, au plus une fois par creneau.

        L'ancrage sur l'horloge et le marqueur valide avec les minutes evitent
        un double compte apres redemarrage. Un creneau plus ancien est ignore
        aussi : une horloge qui recule ne doit pas rejouer des creneaux passes.
        Avant validation du lot, l'observation reste seulement en memoire.
        """
        horodatage = horodatage if horodatage is not None else time.time()
        creneau = int(horodatage // 300)
        with self._verrou:
            if creneau_deja_compte(creneau, self._creneaux.get(poste)):
                return False
            self._creneaux[poste] = creneau
            jour = date.fromtimestamp(horodatage).isoformat()
            self._en_attente[(poste, creneau)] = (jour, salle)
        return True

    def noter_signal(self, poste, horodatage=None):
        """Retient que ce poste a emis aujourd'hui, quel que soit son etat.

        Une ecriture par poste et par jour au plus : le battement toutes les
        5 minutes ne se traduit pas en ecritures.
        """
        horodatage = horodatage if horodatage is not None else time.time()
        jour = date.fromtimestamp(horodatage).isoformat()
        with self._verrou:
            if self._signaux_ecrits.get(poste) != jour:
                self._signaux[poste] = jour

    def noter_plein_ecran(self, horodatage=None):
        """Retient le premier jour ou un plein ecran a compte comme une utilisation."""
        horodatage = horodatage if horodatage is not None else time.time()
        with self._verrou:
            if self._plein_ecran_debut is None:
                self._plein_ecran_debut = date.fromtimestamp(horodatage).isoformat()
                self._plein_ecran_a_ecrire = self._plein_ecran_debut

    def _boucle(self):
        while not self._arret.wait(self._periode):
            try:
                self.ecrire()
            except sqlite3.Error:
                pass          # ecrire a signale l'echec ; le lot sera retente

    def sante(self):
        """Etat de la derniere ecriture, sans SQLite ni detail des donnees."""
        with self._verrou:
            return "erreur_ecriture" if self._erreur_ecriture else "ok"

    def _signaler_ecriture(self, echec):
        # Une trace par transition, jamais le message SQLite (chemin ou donnees).
        with self._verrou:
            changement = self._erreur_ecriture != echec
            self._erreur_ecriture = echec
        if changement:
            if echec:
                log.error("journal SQLite : ecriture impossible, lot conserve en memoire pour reessai")
            else:
                log.info("journal SQLite : ecriture retablie")

    def ecrire(self):
        """Valide minutes et dernier creneau ensemble, ou remet le lot en attente."""
        # Le verrou couvre aussi le prelevement du lot : deux ecrivains ne
        # doivent pas inverser leurs lots, ni partager la transaction d'un export.
        with self._verrou_sqlite:
            with self._verrou:
                lot, self._en_attente = self._en_attente, {}
                signaux, self._signaux = self._signaux, {}
                plein_ecran, self._plein_ecran_a_ecrire = self._plein_ecran_a_ecrire, None
            if not lot and not signaux and not plein_ecran:
                return 0
            try:
                with self._conn:
                    # Verrou d'ecriture avant lecture des marqueurs : meme deux
                    # connexions ne valident pas deux fois le meme creneau.
                    self._conn.execute("BEGIN IMMEDIATE")
                    derniers = {}
                    for poste in {cle[0] for cle in lot}:
                        ligne = self._conn.execute(
                            "SELECT creneau FROM dernier_creneau WHERE poste = ?", (poste,)).fetchone()
                        if ligne is not None:
                            derniers[poste] = ligne[0]
                    ajouts, nouveaux = regrouper_creneaux(lot, derniers)
                    if ajouts:
                        self._conn.executemany(
                            "INSERT INTO presence (jour, poste, salle, minutes) "
                            "VALUES (?, ?, ?, ?) "
                            "ON CONFLICT(jour, poste, salle) DO UPDATE SET "
                            "minutes = minutes + excluded.minutes",
                            [(j, p, s, m) for (j, p, s), m in ajouts.items()],
                        )
                    if nouveaux:
                        self._conn.executemany(
                            "INSERT INTO dernier_creneau (poste, creneau) VALUES (?, ?) "
                            "ON CONFLICT(poste) DO UPDATE SET creneau = excluded.creneau",
                            list(nouveaux.items()),
                        )
                    if signaux:
                        self._conn.executemany(
                            "INSERT INTO signal (poste, jour) VALUES (?, ?) "
                            "ON CONFLICT(poste) DO UPDATE SET jour = excluded.jour",
                            list(signaux.items()),
                        )
                    if plein_ecran:
                        self._conn.execute(
                            "INSERT OR IGNORE INTO plein_ecran_debut (jour) VALUES (?)",
                            (plein_ecran,))
            except sqlite3.Error:
                with self._verrou:
                    for cle, observation in lot.items():
                        self._en_attente.setdefault(cle, observation)
                    for poste, jour in signaux.items():
                        self._signaux.setdefault(poste, jour)
                    if plein_ecran is not None:
                        self._plein_ecran_a_ecrire = plein_ecran
                self._signaler_ecriture(True)
                raise
            self._signaler_ecriture(False)
            with self._verrou:
                self._signaux_ecrits.update(signaux)
                for poste, creneau in (derniers | nouveaux).items():
                    self._creneaux[poste] = max(self._creneaux.get(poste, creneau), creneau)
            return len(ajouts)

    # ---------------------------------------------------------------------- parc

    def maj_parc(self, mapping, aujourdhui=None):
        """Enregistre l'etat du parc issu d'Active Directory.

        Un poste qui apparait est date du jour : son taux ne sera calcule que
        sur les jours de classe posterieurs. Un poste qui disparait garde sa
        derniere date de presence et cesse de compter ensuite.

        L'identite d'un poste est son NOM. Changer la machine en gardant le nom
        prolonge donc le meme historique, ce qui est le comportement voulu : on
        suit un poste de travail, pas un numero de serie.
        """
        jour = (aujourdhui or date.today()).isoformat()
        with self._verrou_sqlite, self._conn:
            self._conn.executemany(
                "INSERT OR IGNORE INTO inventaire (jour, poste) VALUES (?, ?)",
                [(jour, poste) for poste in mapping])
            self._conn.executemany(
                "INSERT INTO parc (poste, salle, premiere_vue, derniere_vue, present) "
                "VALUES (?, ?, ?, ?, 1) "
                "ON CONFLICT(poste) DO UPDATE SET "
                "salle = excluded.salle, derniere_vue = excluded.derniere_vue, present = 1",
                [(poste, salle, jour, jour) for poste, salle in mapping.items()],
            )
            if mapping:
                marques = ",".join("?" * len(mapping))
                self._conn.execute(
                    f"UPDATE parc SET present = 0 WHERE poste NOT IN ({marques})",
                    list(mapping),
                )

    def fermer(self):
        self._arret.set()
        self._fil.join(timeout=10)
        if self._fil.is_alive():
            raise RuntimeError("le fil du journal ne s'est pas arrete : connexion conservee")
        try:
            self.ecrire()
        except sqlite3.Error:
            log.error("journal SQLite : ecriture finale impossible, tampon non enregistre")
            raise RuntimeError("journal SQLite : ecriture finale impossible, tampon non enregistre") from None
        finally:
            with self._verrou_sqlite:
                self._conn.close()
