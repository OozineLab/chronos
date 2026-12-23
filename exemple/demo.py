"""Génère une base de démonstration réaliste pour valider le rendu du rapport."""
import os
import random
import sqlite3
import sys
from datetime import date, timedelta

# Chemin relatif : le dossier du projet peut etre renomme ou deplace.
SERVEUR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "serveur")
sys.path.insert(0, SERVEUR)
from calendrier import Calendrier
from journal import SCHEMA

SCRATCH = os.path.dirname(os.path.abspath(__file__))
BASE = os.path.join(SCRATCH, "demo.sqlite")
CAL = os.path.join(SCRATCH, "calendrier-demo-2025-2026.json")

random.seed(20260914)

cal = Calendrier(CAL)
jours = cal.jours_ouvres()
print(f"{len(jours)} jours de classe du {jours[0]} au {jours[-1]}")

# salle -> (nb postes, probabilité d'usage quotidien, arrivée de la salle)
SALLES = {
    "Salle 304":    (24, 0.82, None),
    "Salle 305":    (24, 0.74, None),
    "Salle 201":    (18, 0.58, None),
    "Labo Info 1":  (16, 0.88, None),
    "Labo Info 2":  (16, 0.41, None),
    "Salle 108":    (15, 0.29, None),
    "CDI":          (12, 0.63, None),
    "Salle Techno": (14, 0.17, None),
    # salle ouverte en cours d'année : montre la découverte automatique
    "Salle 412":    (20, 0.71, date(2026, 1, 12)),
}

if os.path.exists(BASE):
    os.remove(BASE)
conn = sqlite3.connect(BASE)
conn.executescript(SCHEMA)

debut_annee = jours[0]
fin_annee = jours[-1]
numero = 1
parc, presences = [], []

for salle, (nb, proba, arrivee_salle) in SALLES.items():
    for _ in range(nb):
        poste = f"POSTE-{numero:05d}"
        numero += 1
        arrivee = arrivee_salle or debut_annee
        present, depart = 1, fin_annee

        tirage = random.random()
        if arrivee_salle is None and tirage < 0.04:        # poste ajouté en cours d'année
            arrivee = date(2026, 1, 5) + timedelta(days=random.randint(0, 40))
        elif tirage > 0.94:                                # poste retiré en cours d'année
            depart = date(2026, 3, 2) + timedelta(days=random.randint(0, 30))
            present = 0

        parc.append((poste, salle, arrivee.isoformat(), depart.isoformat(), present))

        # tempérament propre au poste : tous ne servent pas autant dans une salle
        penchant = max(0.04, min(0.98, random.gauss(proba, 0.14)))
        for jour in jours:
            if not (arrivee <= jour <= depart):
                continue
            # creux de fin d'année (examens, stages)
            saison = 0.55 if jour >= date(2026, 6, 8) else 1.0
            # journée découpée en 9 créneaux de 55 min : le poste est pris ou non
            seances = sum(1 for _ in range(9) if random.random() < penchant * saison)
            if seances:
                presences.append((jour.isoformat(), poste, salle, seances * 55))

# un poste déplacé de salle en février
deplace = parc[3][0]
for i, (jour, poste, salle, minutes) in enumerate(presences):
    if poste == deplace and jour >= "2026-02-23":
        presences[i] = (jour, poste, "Salle 201", minutes)

# maintenance pendant les vacances de printemps : ne doit PAS compter
for poste, salle, *_ in parc[:6]:
    for delta in range(3):
        presences.append(((date(2026, 4, 7) + timedelta(days=delta)).isoformat(),
                          poste, salle, 120))

# quelques journées trop courtes pour compter (sous le seuil de 30 min)
for poste, salle, *_ in parc[20:40]:
    presences.append(("2026-03-10", poste, salle, 10))

# Inventaire : jours où chaque poste figurait dans l'annuaire.
# Un poste voit sa machine remplacée en janvier, SOUS LE MÊME NOM : il disparaît
# de l'AD une semaine, puis revient. Son historique doit rester continu et les
# jours d'absence ne doivent pas lui être décomptés.
remplace = parc[30][0]
absence = {j for j in jours if date(2026, 1, 12) <= j <= date(2026, 1, 20)}
inventaire = []
for poste, salle, arrivee, depart, present in parc:
    debut, fin = date.fromisoformat(arrivee), date.fromisoformat(depart)
    for jour in jours:
        if debut <= jour <= fin and not (poste == remplace and jour in absence):
            inventaire.append((jour.isoformat(), poste))
presences = [p for p in presences
             if not (p[1] == remplace and date.fromisoformat(p[0]) in absence)]

# La regle du plein ecran commence en cours d'annee : montre la phrase du rapport.
conn.execute("INSERT INTO plein_ecran_debut VALUES ('2025-11-03')")
conn.executemany("INSERT INTO inventaire VALUES (?,?)", inventaire)
conn.executemany("INSERT INTO parc VALUES (?,?,?,?,?)", parc)
conn.executemany(
    "INSERT INTO presence VALUES (?,?,?,?) "
    "ON CONFLICT(jour,poste,salle) DO UPDATE SET minutes=minutes+excluded.minutes",
    presences)
conn.commit()
conn.close()
print(f"{len(parc)} postes, {len(presences)} journées de présence -> {BASE}")
print(f"poste déplacé en cours d'année : {deplace}")
print(f"poste dont la machine a été remplacée (même nom) : {remplace}")
