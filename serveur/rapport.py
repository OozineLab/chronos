#!/usr/bin/env python3
"""
Bilan d'occupation sur l'annee scolaire : tableau + graphiques, poste par poste,
classes par salle, hors vacances / week-ends / jours feries.

    python3 rapport.py --du 2026-09-01 --au 2027-07-02 --sortie /tmp/rapport.html

Unite de compte
---------------
Le collecteur additionne l'activite reelle par tranches de 5 minutes. Une
JOURNEE D'UTILISATION vaut 8 heures cumulees (--heures-jour). Un poste allume
4 h par jour pendant 20 jours totalise donc 10 jours d'utilisation, pas 20.

Le total d'un poste est plafonne a 8 h par journee (--sans-plafond pour lever
le plafond) : une salle occupee 10 h reste a une journee pleine, et le taux ne
depasse jamais 100 %. Les journees ecretees sont signalees dans le rapport.

Le denominateur est propre a chaque poste : uniquement les jours de classe
compris entre son arrivee et son retrait du parc. Un PC installe en fevrier
n'est donc pas penalise pour les mois ou il n'existait pas.
"""

import argparse
import csv
import html
import math
import os
import sqlite3
import sys
import unicodedata
from collections import defaultdict
from datetime import date, datetime, timedelta

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import configuration                                       # noqa: E402
from calendrier import Calendrier, calendrier_courant, annee_de_periode  # noqa: E402
from journal import CHEMIN_DEFAUT                          # noqa: E402
from regles_comptage import lignes_du_rapport               # noqa: E402
from resume_rapport import ecrire_resume, invalider_resume  # noqa: E402


def fr(valeur, decimales=1):
    """Nombre a la francaise : 68,3"""
    return f"{valeur:.{decimales}f}".replace(".", ",")


def nb(valeur, mot, decimales=1, compacter=False):
    """Nombre et unite accordes : '0,42 jour', '1,6 jour', '3 jours', '1 poste'.

    En francais le pluriel commence a 2. On teste la valeur telle qu'elle est
    affichee, sinon 1,96 s'ecrirait '2,0 jour'.

    compacter : ecrire '4 jours' plutot que '4,0 jours' quand la valeur est
    ronde. A reserver aux denombrements (jours de classe) ; pour une moyenne,
    '0,0 jour' dit qu'il y a eu un peu d'usage, '0 jour' dirait qu'il n'y en a
    eu aucun.
    """
    arrondi = round(valeur, decimales)
    if decimales == 0 or (compacter and arrondi == int(arrondi)):
        texte = str(int(arrondi))
    else:
        texte = fr(arrondi, decimales)
    return f"{texte} {mot}{'s' if arrondi >= 2 else ''}"


# --------------------------------------------------------------------- calculs

def collecter(base, cal, du, au, minutes_jour, seuil, plafonner):
    cal.verifier_periode(du, au)
    from schema_base import ouvrir_lecture
    conn = ouvrir_lecture(base)
    try:
        conn.row_factory = sqlite3.Row

        # Un rapport en cours d'annee s'arrete au dernier jour REVOLU : la veille.
        # Le jour d'edition n'a encore rien pu mesurer (le rapport mensuel part a
        # 6 h 05, avant l'arrivee de quiconque) ; le compter comme jour de classe
        # baissait tous les taux du cumul, surtout en debut de collecte : avec 4 jours
        # applicables au lieu de 3, le taux est un quart trop bas.
        aujourdhui = date.today()
        veille = aujourdhui - timedelta(days=1)
        au_effectif = min(au, veille)
        jours_classe = cal.jours_ouvres(du, au_effectif)
        jours_classe_set = {j.isoformat() for j in jours_classe}

        parc = {}
        for ligne in conn.execute("SELECT poste, salle, premiere_vue, derniere_vue, "
                                  "present FROM parc"):
            parc[ligne["poste"]] = dict(ligne)

        minutes_classe = defaultdict(dict)    # poste -> jour -> minutes avant plafond
        minutes_hors = defaultdict(int)       # poste -> minutes hors calendrier

        # Regroupe par (jour, poste) : un poste deplace en cours d'annee a plusieurs
        # lignes le meme jour, elles forment une seule journee d'utilisation.
        for ligne in conn.execute(
                "SELECT jour, poste, SUM(minutes) AS minutes FROM presence "
                "WHERE jour BETWEEN ? AND ? GROUP BY jour, poste",
                (du.isoformat(), au_effectif.isoformat())):
            minutes = ligne["minutes"]
            if minutes < seuil:
                continue
            if ligne["jour"] not in jours_classe_set:
                minutes_hors[ligne["poste"]] += minutes
                continue
            minutes_classe[ligne["poste"]][date.fromisoformat(ligne["jour"])] = minutes

        salles_vues = defaultdict(set)
        for ligne in conn.execute(
                "SELECT DISTINCT poste, salle FROM presence WHERE jour BETWEEN ? AND ?",
                (du.isoformat(), au_effectif.isoformat())):
            salles_vues[ligne["poste"]].add(ligne["salle"])

        # La presence d'au moins un poste prouve qu'un inventaire existe ce jour-la.
        # Sans aucune ligne, impossible de distinguer panne et ancien historique
        # incomplet : la convention de presence presumee est explicite dans le rendu.
        inventaire = defaultdict(set)
        jours_inventories = set()
        mise_en_service = None
        try:
            for ligne in conn.execute(
                    "SELECT jour, poste FROM inventaire WHERE jour BETWEEN ? AND ?",
                    (du.isoformat(), au_effectif.isoformat())):
                jour = date.fromisoformat(ligne["jour"])
                inventaire[ligne["poste"]].add(jour)
                jours_inventories.add(jour)
            mise_en_service = conn.execute("SELECT MIN(jour) FROM inventaire").fetchone()[0]
        except sqlite3.OperationalError:
            pass
        # Premier jour ou un plein ecran a compte. Table absente (base anterieure) ou
        # vide : la regle n'a encore joue pour aucun poste.
        plein_ecran_depuis = None
        try:
            plein_ecran_depuis = conn.execute(
                "SELECT MIN(jour) FROM plein_ecran_debut").fetchone()[0]
        except sqlite3.OperationalError:
            pass
    finally:
        conn.close()

    lignes = lignes_du_rapport(
        parc=parc, minutes_classe=minutes_classe, minutes_hors=minutes_hors,
        salles_vues=salles_vues, inventaire=inventaire,
        jours_inventories=jours_inventories, jours_classe=jours_classe,
        au_effectif=au_effectif, minutes_jour=minutes_jour, plafonner=plafonner)
    return {
        "lignes": lignes,
        "jours_classe": jours_classe,
        "du": du,
        "au": au,
        "au_effectif": au_effectif,
        "tronque": au_effectif < au,
        "arrete_ce_jour": au_effectif == veille < au,
        "jours_annee": len(cal.jours_ouvres()),   # annee scolaire complete
        # Premier jour d'inventaire = mise en service de la collecte. Les postes
        # vus ce jour-la n'ont pas ete "ajoutes" : ils etaient deja la.
        "mise_en_service": (date.fromisoformat(mise_en_service)
                            if mise_en_service else None),
        "plein_ecran_depuis": (date.fromisoformat(plein_ecran_depuis)
                               if plein_ecran_depuis else None),
        "seuil": seuil,
        "minutes_jour": minutes_jour,
        "plafonner": plafonner,
    }


def par_salle(lignes, minutes_jour):
    salles = defaultdict(list)
    for ligne in lignes:
        salles[ligne["salle"]].append(ligne)
    resume = []
    for salle, postes in sorted(salles.items()):
        minutes = sum(p["minutes"] for p in postes)
        potentiel = sum(p["applicables"] for p in postes) * minutes_jour
        resume.append({
            "salle": salle,
            "postes": postes,
            "nb_postes": len(postes),
            "taux": round(100.0 * minutes / potentiel, 1) if potentiel else 0.0,
            "jours_moyens": (minutes / minutes_jour / len(postes)) if postes else 0.0,
            # Jours de classe ou les postes de la salle pouvaient servir, en
            # moyenne : c'est le "sur combien" de jours_moyens.
            "jours_dispo": (sum(p["applicables"] for p in postes) / len(postes)
                            if postes else 0.0),
            "heures": minutes / 60,
        })
    return resume


# ----------------------------------------------------------------------- rendu

CSS = """
:root{--encre:#1a1d21;--doux:#6b7280;--trait:#e2e5ea;--fond:#f7f8fa;
--bon:#2e7d5b;--moyen:#b8860b;--faible:#b3453a;--accent:#2f5fa8}
*{box-sizing:border-box}
body{margin:0;background:var(--fond);color:var(--encre);
font:14px/1.5 -apple-system,Segoe UI,Roboto,Helvetica,Arial,sans-serif}
.page{max-width:1080px;margin:0 auto;padding:24px 16px 64px}
h1{font-size:22px;margin:0 0 4px}
h2{font-size:16px;margin:32px 0 12px;padding-bottom:6px;border-bottom:1px solid var(--trait)}
.sous{color:var(--doux);margin:0 0 24px}
.cartes{display:flex;flex-wrap:wrap;gap:12px;margin-bottom:8px}
.carte{flex:1 1 150px;background:#fff;border:1px solid var(--trait);
border-radius:8px;padding:12px 14px}
.carte .v{font-size:24px;font-weight:600;letter-spacing:-.02em}
.carte .l{color:var(--doux);font-size:12px;text-transform:uppercase;letter-spacing:.04em}
.bloc{background:#fff;border:1px solid var(--trait);border-radius:8px;padding:16px;overflow-x:auto}
table{border-collapse:collapse;width:100%;font-variant-numeric:tabular-nums}
th,td{text-align:left;padding:6px 10px;border-bottom:1px solid var(--trait);white-space:nowrap}
/* Les remarques sont le seul texte de longueur variable : elles passent a la
   ligne, sinon le tableau deborde du cadre a l'impression (le defilement
   horizontal de l'ecran n'existe pas sur papier). */
td.rq{white-space:normal;min-width:9em}
th{font-size:12px;color:var(--doux);text-transform:uppercase;letter-spacing:.04em;font-weight:600}
td.n,th.n{text-align:right}
tr:last-child td{border-bottom:none}
.jauge{position:relative;width:110px;height:8px;background:var(--trait);border-radius:4px;overflow:hidden}
.jauge span{position:absolute;inset:0 auto 0 0;border-radius:4px}
.bon{background:var(--bon)}.moyen{background:var(--moyen)}.faible{background:var(--faible)}
.t-bon{color:var(--bon)}.t-moyen{color:var(--moyen)}.t-faible{color:var(--faible)}
.meta{color:var(--doux);font-size:13px}
/* Une salle est un seul tableau. Son en-tete porte le titre de la salle et les
   titres des colonnes : a l'impression, il se repete en haut de chaque page ou
   la salle continue, pour que les chiffres ne restent jamais sans legende. */
.salle{background:#fff;border:1px solid var(--trait);border-radius:8px;
margin-bottom:10px;padding:0 16px 12px}
.titre-salle th,.titre-debut{font-size:14px;color:var(--encre);text-transform:none;
letter-spacing:normal;white-space:normal;padding:12px 0}
.titre-salle div,.titre-debut div{display:flex;justify-content:space-between;gap:16px;align-items:center}
.titre-salle .meta,.titre-debut .meta{font-weight:400;text-align:right}
/* A l'ecran la salle n'est jamais coupee : ni mention "(suite)", ni cache. */
.suite,.titre-debut{display:none}
/* Plusieurs groupes de lignes : seul le dernier n'a pas de trait sous sa
   derniere ligne. */
.salle tbody:not(:last-child) tr:last-child td{border-bottom:1px solid var(--trait)}
/* Le graphique garde ses proportions : avec une hauteur fixe en pixels et une
   largeur a 100 %, le dessin etait reduit a la largeur mais la hauteur restait
   reservee, d'ou du blanc au-dessus et au-dessous de chaque tranche. */
.graphe svg{display:block;width:100%;height:auto}
.note{color:var(--doux);font-size:11px;margin-top:2px}
.methode{background:#fff;border:1px solid var(--trait);border-radius:8px;
padding:4px 20px 16px;margin-top:8px}
.methode ol{padding-left:20px;margin:12px 0}
.methode li{margin-bottom:7px}
.methode .calcul{font-family:ui-monospace,Consolas,monospace;font-size:13px;
background:var(--fond);border-left:3px solid var(--accent);border-radius:0 4px 4px 0;
padding:10px 14px;margin:14px 0;line-height:1.8;overflow-x:auto}
.methode .exclu{font-size:13px;color:var(--doux);margin:0}
.methode .lecture{margin:-4px 0 14px;font-size:13px}
/* Rouge franc, distinct du rouge brique des taux faibles : c'est une mise en
   garde sur la periode, pas une valeur. */
.alerte{color:#c62828}
.lecture-graphe{font-size:13px;margin:0 0 12px}
.lecture-graphe p{margin:0 0 6px}
.lecture-graphe ul{margin:0 0 8px;padding-left:20px}
.lecture-graphe li{margin-bottom:4px}
.lecture-graphe .calcul{font-family:ui-monospace,Consolas,monospace;font-size:12px;
background:#fff;border-left:3px solid var(--accent);border-radius:0 4px 4px 0;
padding:8px 12px;line-height:1.7;break-inside:avoid}
footer{margin-top:40px;color:var(--doux);font-size:12px;line-height:1.7}
@media print{body{background:#fff}
.salle{border-color:#ccc}
/* Un bloc trop grand pour une page doit pouvoir se couper : sinon il est
   reporte entier et laisse une page aux trois quarts blanche. */
.salle,.methode,.bloc{break-inside:auto}
/* En revanche on ne coupe jamais au milieu d'une ligne de tableau, d'une
   carte ni d'un graphique, et un titre ne reste pas seul en bas de page.
   Le titre d'une salle reste avec ses premiers postes (.debut), et ses deux
   derniers postes restent ensemble (.fin) : jamais une ligne seule en haut
   d'une page. */
tr,.carte,.calcul,.graphe,.debut,.fin{break-inside:avoid}
/* Le pied du rapport ne part pas seul sur une derniere page presque blanche :
   il emmene avec lui les derniers postes du tableau qui le precede. */
footer{break-inside:avoid;break-before:avoid}
/* Chaque tranche de graphique tient sur une page : elle peut donc commencer
   sur une page entamee sans laisser de blanc derriere elle. */
.graphe+.graphe{margin-top:18px}
h1,h2,h3{break-after:avoid}
/* L'en-tete du tableau se repete en haut de chaque page : sans cela, passe
   la premiere page on ne sait plus quelle colonne est quoi. */
thead{display:table-header-group}
tfoot{display:table-footer-group}
/* Le titre repete d'une salle porte "(suite)" : on voit qu'elle continue, et
   non qu'une autre salle commence. Un en-tete repete est le meme sur toutes
   les pages : la mention y figure donc toujours, et une copie du titre, sans
   elle, la recouvre a la premiere occurrence seulement. Cette copie est
   ancree en haut de la salle, la ou commence le tableau ; elle garde la
   mention, invisible, pour occuper exactement la meme place que le titre. */
.salle{position:relative}
.suite{display:inline;font-weight:400;color:var(--doux)}
.titre-debut{display:block;position:absolute;top:0;left:16px;right:16px;
background:#fff;font-weight:600;font-variant-numeric:tabular-nums}
.titre-debut .suite{visibility:hidden}
/* Nom long : la mention ne passe pas seule a la ligne sous le nom, c'est le
   resume de droite qui se replie. */
.titre-salle div>span:first-child,.titre-debut div>span:first-child{flex:none;max-width:75%}
.titre-salle .meta,.titre-debut .meta{text-wrap:balance}
/* Format explicite : WeasyPrint prend l'A4 par defaut, mais un navigateur
   prend le Letter americain. Le numero de page est dans la marge du bas :
   Edge l'imprime depuis sa version 131 (cases de marge), WeasyPrint aussi. */
@page{size:A4;margin:14mm 12mm;
@bottom-right{content:"Page " counter(page) " / " counter(pages);
font:9px Segoe UI,Arial,sans-serif;color:#6b7280}}
/* Sur A4, six colonnes a la taille ecran ne tiennent pas : on resserre. */
table{font-size:11px}
th{font-size:9px}
/* La classe .meta impose 13 px : dans un tableau reduit, les remarques
   ressortaient plus grosses que les chiffres. */
td.meta{font-size:inherit}
th,td{padding:4px 6px}
.jauge{width:70px}
}
"""


def classe(taux):
    return "bon" if taux >= 60 else ("moyen" if taux >= 30 else "faible")


def jauge(taux):
    return (f'<div class="jauge"><span class="{classe(taux)}" '
            f'style="width:{min(max(taux, 1.5), 100):.1f}%"></span></div>')


# Detail par salle, a l'impression. Jusqu'a LIGNES_SALLE_INSECABLE postes, la
# salle entiere tient d'un bloc (au plus un quart de page). Au-dela, seul son
# titre part avec ses LIGNES_AVEC_TITRE premiers postes ; le reste se coupe
# entre deux lignes, sauf entre les deux dernieres.
LIGNES_SALLE_INSECABLE = 6
LIGNES_AVEC_TITRE = 3


def decouper_postes(lignes):
    """Les trois groupes de lignes du tableau d'une salle : debut, milieu, fin.

    Un titre seul en bas de page, avec ses postes sur la suivante, se lisait
    comme une salle vide ; une ligne seule en haut d'une page se perdait."""
    if len(lignes) <= LIGNES_SALLE_INSECABLE:
        return lignes, [], []
    return lignes[:LIGNES_AVEC_TITRE], lignes[LIGNES_AVEC_TITRE:-2], lignes[-2:]


# Un SVG est insecable a l'impression : s'il est plus haut qu'une page, il est
# reporte en bloc et laisse une page blanche derriere lui. Avec 100 salles a
# 26 px, le graphique ferait environ 2600 px, soit deux pages et demie. On le decoupe
# donc en tranches qui tiennent chacune sur une page.
#
# Calcul de la limite : page A4 moins les marges = 763 pts utiles ; le SVG est
# rendu a l'echelle 0,51 environ (477 pts pour un viewBox de 940), une salle
# fait donc 13,2 pts, et une tranche 13,2 pts par salle plus 46 pts (axe,
# titre). Des tranches de 22 salles au plus tiennent a deux par page, et la
# premiere trouve sa place sous le texte qui presente le graphique : des
# tranches d'une page entiere laissaient le bas de chaque page blanc, faute de
# place pour la suivante.
MAX_SALLES_PAR_GRAPHE = 22


def svg_salles(resume):
    """Barres horizontales : taux moyen par salle, decoupees par page."""
    if not resume:
        return ""
    ordre = sorted(resume, key=lambda s: s["taux"], reverse=True)
    total = len(ordre)

    # Tranches equilibrees plutot que des pages pleines suivies d'un reliquat :
    # 100 salles donnent 5 tranches de 20, pas 4 de 22 et une de 12.
    nb_tranches = math.ceil(total / MAX_SALLES_PAR_GRAPHE)
    par_tranche = math.ceil(total / nb_tranches)

    blocs = []
    for debut in range(0, total, par_tranche):
        tranche = ordre[debut:debut + par_tranche]
        corps = _svg_tranche(tranche)
        if nb_tranches > 1:
            corps = (f'<p class="sous">Salles {debut + 1} à '
                     f'{debut + len(tranche)} sur {total}, de la plus occupée '
                     f'à la moins occupée.</p>') + corps
        blocs.append(f'<div class="graphe">{corps}</div>')
    return "".join(blocs)


# Largeur des caracteres, en fraction de la taille de la police. La place
# prise par un nom depend de ses lettres, pas de leur nombre : 36 majuscules
# debordaient d'une colonne ou tiennent 45 minuscules. Le libelle est aligne a
# droite, donc c'est le debut du nom, souvent le code de la salle, qui sortait
# du graphique. Valeurs : la plus large d'Arial (et de Liberation Sans, de memes
# mesures), de Segoe UI et de DejaVu Sans, les polices que prennent Edge et
# WeasyPrint, arrondie au vingtieme superieur. Un caractere absent de la table
# compte pour sa lettre de base (E pour une majuscule accentuee), sinon pour
# un cadratin.
LARGEURS = {}
for _largeur, _caracteres in (
        (0.30, "ijlI'"), (0.35, " .,:;!|"), (0.40, "ft-()/[]{}\""),
        (0.45, "r*"), (0.50, "J"), (0.55, "csz?"), (0.60, "kvxyL_"),
        (0.65, "abdeghnopquFT0123456789$"), (0.70, "ABEKPSVXYZ"),
        (0.75, "CNRU"), (0.80, "DGHOQ&"), (0.85, "w+#=<>~"), (0.95, "M%"),
        (1.00, "mW@…")):
    for _c in _caracteres:
        LARGEURS[_c] = _largeur


def largeur(texte, taille=12):
    """Largeur estimee d'un texte, en unites du SVG, pour une police de
    `taille`. Plutot trop que pas assez : un nom abrege pour rien vaut mieux
    qu'un nom coupe."""
    total = 0.0
    for c in texte:
        if c not in LARGEURS:
            c = unicodedata.normalize("NFD", c)[:1]
        total += LARGEURS.get(c, 1.0)
    return total * taille


# Place d'un nom de salle dans le graphique : la marge gauche (250), moins
# l'ecart avec la barre (8) et un peu de securite. Au-dela, le nom est abrege
# par le milieu. Coupes par la fin, « Atelier Multimedia 1 » et « Atelier
# Multimedia 2 » s'afficheraient pareil, comme deux salles en double. La fin du nom, souvent ce qui distingue deux salles,
# est toujours gardee.
PLACE_NOM_SALLE = 238


def noms_courts(noms, place=PLACE_NOM_SALLE):
    """Un libelle par nom, qui tient dans `place` (police de 12), tous
    differents."""
    def abreger(nom, fin):
        if largeur(nom) <= place:
            return nom
        queue = nom[-fin:].lstrip()
        while queue and largeur("…" + queue) > place:
            queue = queue[1:]
        debut = len(nom) - fin
        while debut > 0 and largeur(nom[:debut].rstrip() + "…" + queue) > place:
            debut -= 1
        return nom[:debut].rstrip() + "…" + queue

    fin, plus_long = 12, max((len(n) for n in noms), default=0)
    while True:
        courts = [abreger(n, fin) for n in noms]
        if len(set(courts)) == len(set(noms)) or fin >= plus_long:
            return dict(zip(noms, courts))
        fin += 4


def _svg_tranche(ordre):
    """Le graphique d'une tranche de salles, en un seul SVG.

    Trois colonnes : le nom, la barre du taux, puis les valeurs dans une colonne
    fixe. Colles au bout de la barre, les chiffres sortaient du cadre des qu'une
    salle approchait 100 %.
    """
    hauteur_ligne, largeur = 26, 940
    marge_g = 250                      # noms de salle, voir PLACE_NOM_SALLE
    zone = 420                         # barres, de 0 a 100 %
    col_valeurs = marge_g + zone + 14  # chiffres, alignes en colonne
    hauteur = len(ordre) * hauteur_ligne + 24
    # Taille naturelle en attributs, mise a la largeur de la page par le CSS
    # (.graphe svg) en gardant les proportions.
    out = [f'<svg viewBox="0 0 {largeur} {hauteur}" width="{largeur}" '
           f'height="{hauteur}" role="img">']
    for i in range(0, 101, 25):
        x = marge_g + zone * i / 100
        out.append(f'<line x1="{x:.0f}" y1="14" x2="{x:.0f}" y2="{hauteur - 14}" '
                   f'stroke="#e2e5ea"/>')
        out.append(f'<text x="{x:.0f}" y="{hauteur - 2}" font-size="10" '
                   f'fill="#6b7280" text-anchor="middle">{i}%</text>')
    couleurs = {"bon": "#2e7d5b", "moyen": "#b8860b", "faible": "#b3453a"}
    libelles = noms_courts([s["salle"] for s in ordre])
    for i, salle in enumerate(ordre):
        y = 14 + i * hauteur_ligne
        larg = max(zone * min(salle["taux"], 100) / 100, 2)
        out.append(f'<text x="{marge_g - 8}" y="{y + 13}" font-size="12" '
                   f'text-anchor="end" fill="#1a1d21">'
                   f'{html.escape(libelles[salle["salle"]])}</text>')
        out.append(f'<rect x="{marge_g}" y="{y + 3}" width="{larg:.1f}" height="14" '
                   f'rx="3" fill="{couleurs[classe(salle["taux"])]}"/>')
        out.append(f'<text x="{col_valeurs}" y="{y + 14}" font-size="11" fill="#1a1d21">'
                   f'<tspan font-weight="600">'
                   f'{fr(salle["taux"]) + " %" if salle["jours_dispo"] else "n. c."}</tspan>'
                   f'<tspan fill="#6b7280"> &#183; {fr(salle["jours_moyens"])} j/poste'
                   f' &#183; {nb(salle["nb_postes"], "poste", 0)}</tspan></text>')
    out.append("</svg>")
    return "".join(out)


def duree_lisible(secondes):
    """'3 heures', '1 heure', '90 minutes' : la duree telle qu'on l'ecrit."""
    if secondes % 3600 == 0:
        return nb(secondes // 3600, "heure", 0)
    return nb(max(round(secondes / 60), 1), "minute", 0)


def textes_plein_ecran(donnees):
    """Ce que le rapport dit du plein ecran, selon ce qui s'est passe sur la periode.

    La regle n'est decrite que si elle a joue pendant la periode : un rapport de
    septembre regenere en decembre ne doit pas annoncer une regle qui n'existait
    pas encore en septembre. Si elle a commence en cours de periode, le rapport
    donne la date : un cumul annuel melange alors les deux regles, et chaque
    chiffre doit resister a une contestation. Renvoie (regle, exclusion, date, pied).
    """
    depuis = donnees.get("plein_ecran_depuis")
    if (configuration.VIDEO_MAX <= 0 or depuis is None
            or depuis > donnees["au_effectif"]):
        return "", "", "", ""
    duree = duree_lisible(configuration.VIDEO_MAX)
    regle = (f", ou qu'une fenêtre occupe tout l'écran (vidéo ou diaporama d'un "
             f"cours), pendant {duree} au plus sans action")
    exclusion = f" (sauf plein écran, vidéo ou diaporama, pendant {duree} au plus)"
    date_debut = ""
    if depuis > donnees["du"]:
        date_debut = (f"<br>Le plein écran n'est compté que depuis le "
                      f"{depuis.strftime('%d/%m/%Y')} : avant cette date, un poste "
                      f"qui diffusait sans action au clavier ou à la souris "
                      f"passait en veille.")
    pied = f", ou plein écran pendant {duree} au plus"
    return regle, exclusion, date_debut, pied


def bloc_methode(donnees, lignes):
    """Explique le calcul, avec un exemple chiffre pris dans ce rapport meme."""
    minutes_jour = donnees["minutes_jour"]
    heures_jour = fr(minutes_jour / 60, 0)

    # un poste representatif : le plus proche de la mediane des taux
    disponibles = [l for l in lignes if l["applicables"] > 0]
    candidats = [l for l in disponibles if l["minutes"] > 0] or disponibles or lignes
    ordonnes = sorted(candidats, key=lambda l: l["taux"])
    ex = ordonnes[len(ordonnes) // 2]

    # Le taux se lit sur les heures (3,33 h sur 24 h) : c'est concret, et avec
    # deux decimales l'arrondi d'affichage retombe sur le taux calcule sur les
    # minutes exactes. Diviser les jours arrondis (0,42 / 3) donnerait 14,0 %
    # au lecteur qui refait le calcul, pour un taux affiche de 13,9 %.
    heures = ex["minutes"] / 60
    dispo = ex["applicables"]
    heures_dispo = dispo * minutes_jour / 60
    exemple = (
        f'<div class="calcul">'
        f'<strong>{html.escape(ex["poste"])}</strong> '
        f'({html.escape(ex["salle"])})<br>'
        f'{ex["minutes"] // 5} tranches de 5 min = {ex["minutes"]} min '
        f'= <strong>{fr(heures, 2)} h</strong> d\'utilisation<br>'
        f'soit {fr(heures, 2)} h &divide; {heures_jour} h '
        f'= {nb(ex["jours"], "jour", 2)} d\'utilisation<br>'
        f'Poste disponible {nb(dispo, "jour", 0)} de classe : '
        f'{dispo} &times; {heures_jour} h = <strong>{fr(heures_dispo, 0)} h possibles</strong><br>'
        f'Taux : {fr(heures, 2)} h &divide; {fr(heures_dispo, 0)} h '
        f'= <strong>{fr(ex["taux"])} %</strong>'
        f'</div>'
        f'<p class="lecture">En clair : sur les {nb(dispo, "jour", 0)} de classe '
        f'où il pouvait servir, ce poste a été utilisé {fr(heures, 1)} h sur '
        f'{fr(heures_dispo, 0)} h possibles &mdash; l\'équivalent de '
        f'{nb(ex["jours"], "journée", 2)} complète{"s" if round(ex["jours"], 2) >= 2 else ""} '
        f'de {heures_jour} h.</p>')
    if not disponibles:
        exemple = ('<p class="lecture">Aucun jour applicable pour les postes de ce '
                   'rapport : aucun taux ne peut être calculé. L\'activité hors '
                   'annuaire reste indiquée dans le détail.</p>')

    plafond = (f'<li>Le total d\'une journée est <strong>plafonné à '
               f'{heures_jour} h</strong> : une salle occupée plus longtemps '
               f'reste à une journée pleine, et le taux ne dépasse jamais '
               f'100 %. Ces journées sont signalées dans la colonne Remarque.</li>'
               if donnees["plafonner"] else
               '<li>Aucun plafond journalier : un poste utilisé plus de '
               f'{heures_jour} h dans la journée peut faire monter le taux '
               'au-dessus de 100 %.</li>')

    regle, exclusion, date_debut, _ = textes_plein_ecran(donnees)

    return f"""<h2>Comment ce taux est calculé</h2><div class="methode"><ol>
<li>Chaque poste signale son activité <strong>toutes les 5 minutes</strong>,
tant qu'une session est ouverte, non verrouillée, et qu'il y a eu une action
au clavier ou à la souris dans les 10 dernières minutes{regle}.
Chaque signal vaut <strong>5 minutes d'utilisation</strong>.</li>
<li>Ces tranches de 5 minutes sont additionnées jour par jour, pour chaque poste.</li>
{plafond}
<li>Une <strong>journée d'utilisation vaut {heures_jour} heures</strong> cumulées :
<em>jours d'utilisation = heures &divide; {heures_jour}</em>. Un poste allumé
4 h par jour pendant 20 jours compte donc 10 jours, pas 20.</li>
<li>Le dénominateur est le nombre de <strong>jours de classe</strong> de la
période pendant lesquels ce poste était inscrit dans l'annuaire : un PC installé
en cours d'année, retiré, ou remplacé n'est noté que sur les jours où il
existait. Un poste est identifié par <strong>son nom</strong> : changer la
machine en gardant le nom prolonge le même historique.</li>
<li>Sans inventaire un jour de classe, le poste est <strong>présumé inscrit</strong>
entre sa première et sa dernière présence connue (ou jusqu'à la veille s'il est
encore présent). Ces jours sont signalés. Un inventaire où le poste manque exclut
ce jour du taux ; son éventuelle activité est indiquée à part, hors annuaire.</li>
<li>Le <strong>taux</strong> compare ce temps d'utilisation au temps pendant
lequel le poste aurait pu servir :
<em>taux = jours d'utilisation &divide; jours de classe où le poste était
disponible</em>. Autrement dit, « 0,5 jour sur 2 jours de classe » donne 25 % :
le poste a servi un quart du temps qui lui était offert.</li>
</ol>{exemple}
<p class="exclu"><strong>Ne comptent pas :</strong> les week-ends, les jours
fériés et les vacances scolaires ; un poste allumé sans session ouverte ;
une session verrouillée, ou inactive depuis plus de 10 minutes{exclusion}. L'activité
constatée en dehors des jours de classe est comptée à part, en colonne
&laquo;&nbsp;hors calendrier&nbsp;&raquo;.{date_debut}<br>
Les valeurs des tableaux sont arrondies à l'affichage ; les taux sont calculés
sur les minutes exactes.</p></div>"""


def bloc_lecture_salles(resume, jours_mesures, heures_jour):
    """Explique les trois chiffres du graphique, avec une vraie salle du rapport.

    L'exemple est tire des donnees, comme celui du calcul par poste : un exemple
    fictif ("1,6 j/poste") deviendrait absurde sur une periode courte (1,6 jour
    d'utilisation sur 1 jour de classe = 160 %).
    """
    h = fr(heures_jour, 0)
    texte = (
        f'<div class="lecture-graphe">'
        f'<p>Chaque barre est une salle, de la plus occupée à la moins occupée. '
        f'Trois chiffres l\'accompagnent :</p><ul>'
        f'<li><strong>le pourcentage</strong> est le taux d\'occupation de la salle : '
        f'le temps d\'utilisation cumulé de tous ses postes, divisé par le temps '
        f'pendant lequel ils auraient pu servir (nombre de postes &times; jours de '
        f'classe &times; {h} h) ;</li>'
        f'<li><strong>« j/poste »</strong> est le nombre moyen de journées '
        f'd\'utilisation par poste, sur les {nb(jours_mesures, "jour", 0)} de classe '
        f'mesurés depuis le début de la collecte. « 1,5 j/poste » veut dire que chaque poste de la salle a servi, '
        f'en moyenne, l\'équivalent d\'une journée et demie de {h} h ;</li>'
        f'<li><strong>le nombre de postes</strong> de la salle.</li></ul>')

    # Salle d'exemple : une vraie salle de classe (5 postes ou plus, sinon un
    # portable isole sort au milieu du classement), de preference avec le meme
    # nombre de jours disponibles pour tous ses postes afin que
    # "postes x jours x 8 h" tombe juste ; puis la mediane des taux.
    avec_usage = [s for s in resume if s["heures"] > 0]
    if avec_usage:
        candidates = [s for s in avec_usage if s["nb_postes"] >= 5] or avec_usage
        candidates = [s for s in candidates
                      if abs(s["jours_dispo"] - round(s["jours_dispo"])) < 1e-9] or candidates
        ordonnees = sorted(candidates, key=lambda s: s["taux"])
        s = ordonnees[len(ordonnees) // 2]
        possibles = s["nb_postes"] * s["jours_dispo"] * heures_jour
        # Deux decimales sur les heures : avec une seule, 4,83 h s'affiche 4,8 h
        # et le lecteur qui divise trouve 15,0 % pour un taux affiche de 15,1 %.
        texte += (
            f'<div class="calcul">Exemple &mdash; <strong>{html.escape(s["salle"])}</strong> '
            f'({nb(s["nb_postes"], "poste", 0)})<br>'
            f'{s["nb_postes"]} postes &times; {nb(s["jours_dispo"], "jour", 1, compacter=True)} de classe '
            f'&times; {h} h = <strong>{fr(possibles, 0)} h possibles</strong><br>'
            f'temps réellement utilisé : {fr(s["heures"], 2)} h<br>'
            f'taux : {fr(s["heures"], 2)} h &divide; {fr(possibles, 0)} h '
            f'= <strong>{fr(s["taux"])} %</strong><br>'
            f'par poste : {fr(s["heures"], 2)} h &divide; {s["nb_postes"]} postes &divide; {h} h '
            f'= <strong>{fr(s["jours_moyens"])} j/poste</strong>, '
            f'sur {nb(s["jours_dispo"], "jour", 1, compacter=True)} de classe</div>')
    return texte + '</div>'


def rendre_html(donnees, resume, cal):
    lignes = donnees["lignes"]
    nb_jours = len(donnees["jours_classe"])
    minutes_jour = donnees["minutes_jour"]
    heures_jour = minutes_jour / 60
    total_minutes = sum(l["minutes"] for l in lignes)
    potentiel = sum(l["applicables"] for l in lignes) * minutes_jour
    taux_global = round(100.0 * total_minutes / potentiel, 1) if potentiel else 0.0
    # Un poste vu des la mise en service n'est pas une "arrivee" : il etait deja
    # la, c'est la collecte qui a commence.
    service = donnees.get("mise_en_service")
    # Jours de classe ou la collecte tournait. Les "jours de classe" de la
    # periode comptent depuis la rentree : s'en servir pour expliquer j/poste
    # faisait croire a 14 jours mesures quand il n'y en avait que 3.
    jours_mesures = sum(1 for j in donnees["jours_classe"]
                        if not service or j >= service)

    periode = (f'{donnees["du"].strftime("%d/%m/%Y")} au '
               f'{donnees["au_effectif"].strftime("%d/%m/%Y")}')
    if donnees["arrete_ce_jour"]:
        note_tronquee = " &#183; année en cours, arrêté à la veille de l'édition"
    elif donnees["tronque"]:
        note_tronquee = (f' &#183; arrêté au '
                         f'{donnees["au_effectif"].strftime("%d/%m/%Y")} '
                         f'({donnees["au"].strftime("%d/%m/%Y")} demandé)')
    else:
        note_tronquee = ""
    reste_annee = ("" if nb_jours >= donnees["jours_annee"] else
                   f'<div class="note">sur {donnees["jours_annee"]} '
                   f'dans l\'année</div>')

    out = [f"""<!doctype html><html lang="fr"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Occupation des salles - {html.escape(periode)}</title>
<style>{CSS}</style></head><body><div class="page">
<h1>Taux d'occupation des salles &mdash; MonLycee</h1>
<p class="sous">Du {periode}{note_tronquee} &middot;
{cal.zone}, année scolaire {cal.annee_scolaire} &middot;
hors week-ends, jours fériés et vacances scolaires &middot;
1 journée d'utilisation = {fr(heures_jour, 0)} h d'activité cumulée</p>

<div class="cartes">
  <div class="carte"><div class="v">{len(resume)}</div><div class="l">salles</div></div>
  <div class="carte"><div class="v">{len(lignes)}</div><div class="l">postes</div></div>
  <div class="carte"><div class="v">{nb_jours}</div><div class="l">jours de classe</div>
    {reste_annee}</div>
  <div class="carte"><div class="v">{fr(total_minutes / 60, 0)}</div>
    <div class="l">heures d'usage</div></div>
  <div class="carte"><div class="v t-{classe(taux_global)}">{fr(taux_global) + "%" if potentiel else "n. c."}</div>
    <div class="l">occupation moyenne</div></div>
</div>"""]

    if service and service > donnees["du"]:
        out.append(f'<p class="sous"><strong class="alerte">Collecte démarrée le '
                   f'{service.strftime("%d/%m/%Y")}</strong> : les jours de classe '
                   f'antérieurs ne sont pas comptés, et chaque poste n\'est noté '
                   f'qu\'à partir de cette date.</p>')

    out.append(bloc_methode(donnees, lignes))

    out.append('<h2>Occupation moyenne par salle</h2>'
               + bloc_lecture_salles(resume, jours_mesures, heures_jour)
               + '<div class="bloc">' + svg_salles(resume) + '</div>')

    out.append('<h2>Détail par salle</h2>')

    for salle in resume:
        n = salle["nb_postes"]
        lignes_salle = []
        for poste in salle["postes"]:
            notes = []
            if poste["partiel"]:
                debut = poste["arrivee"].strftime("%d/%m/%y")
                if poste["depart"]:
                    notes.append(f'présent du {debut} au '
                                 f'{poste["depart"].strftime("%d/%m/%y")}')
                elif not (service and poste["arrivee"] <= service):
                    # Seuls les vrais ajouts sont signales : un poste deja la a la
                    # mise en service est couvert par la note generale en tete.
                    notes.append(f'ajouté le {debut}')
            if poste["deplace"]:
                notes.append("a changé de salle")
            if poste["absences"]:
                notes.append(f'{poste["absences"]} j. hors annuaire '
                             f'(non décomptés)')
            if poste["jours_sans_inventaire"]:
                notes.append(f'{poste["jours_sans_inventaire"]} j. présumés sans inventaire')
            if poste["heures_hors_annuaire"]:
                notes.append(f'{fr(poste["heures_hors_annuaire"], 2)} h hors annuaire '
                             f'(exclues du taux)')
            if not poste["applicables"]:
                notes.append('aucun jour applicable, taux non calculable')
            if poste["ecretes"]:
                notes.append(f'{poste["ecretes"]} j. au-delà de {fr(heures_jour, 0)} h')
            if poste["heures_hors"]:
                notes.append(f'{fr(poste["heures_hors"], 0)} h hors calendrier')
            lignes_salle.append(
                f'<tr><td>{html.escape(poste["poste"])}</td>'
                f'<td><strong>{fr(poste["jours"])}</strong> '
                f'{"jours" if round(poste["jours"], 1) >= 2 else "jour"} sur '
                f'{poste["applicables"]}</td>'
                f'<td class="n">{fr(poste["minutes"] / 60, 0)} h</td>'
                f'<td class="n t-{classe(poste["taux"])}">'
                f'{fr(poste["taux"]) + "%" if poste["applicables"] else "n. c."}</td>'
                f'<td>{jauge(poste["taux"])}</td>'
                # chaque note est echappee separement : le separateur est du HTML
                f'<td class="meta rq">'
                f'{" &#183; ".join(html.escape(n) for n in notes)}</td></tr>')

        debut, milieu, fin = decouper_postes(lignes_salle)
        # Le titre figure deux fois : dans l'en-tete repete du tableau, et dans
        # la copie qui le recouvre a l'impression (voir .titre-debut).
        titre = (
            f'<div><span>{html.escape(salle["salle"])}'
            f'<span class="suite"> (suite)</span></span>'
            f'<span class="meta">{nb(n, "poste", 0)} &middot; '
            f'{nb(salle["jours_moyens"], "jour", 1)} d\'utilisation par poste '
            f'sur {nb(salle["jours_dispo"], "jour", 1, compacter=True)} de classe &middot; '
            f'{fr(salle["heures"], 0)} h &middot; '
            f'<strong class="t-{classe(salle["taux"])}">'
            f'{fr(salle["taux"]) + "%" if salle["jours_dispo"] else "n. c."}'
            f'</strong></span></div>')
        out.append(
            f'<section class="salle">'
            f'<div class="titre-debut" aria-hidden="true">{titre}</div>'
            f'<table><thead>'
            f'<tr class="titre-salle"><th colspan="6">{titre}</th></tr>'
            f'<tr><th>Poste</th><th>Utilisation</th><th class="n">Heures</th>'
            f'<th class="n">Taux</th><th>Repère</th><th>Remarque</th></tr></thead>'
            f'<tbody class="debut">{"".join(debut)}</tbody>'
            + (f'<tbody>{"".join(milieu)}</tbody>' if milieu else '')
            + (f'<tbody class="fin">{"".join(fin)}</tbody>' if fin else '')
            + '</table></section>')

    plafond = (f"plafonnées à {fr(heures_jour, 0)} h par journée"
               if donnees["plafonner"] else "sans plafond journalier")
    pied_plein_ecran = textes_plein_ecran(donnees)[3]
    out.append(f"""<footer>
Généré le {datetime.now().strftime("%d/%m/%Y à %H:%M")}.<br>
Le temps d'utilisation est additionné par tranches de 5 minutes d'activité
réelle (session ouverte, non verrouillée, avec activité clavier ou souris{pied_plein_ecran}),
{plafond}. Une journée d'utilisation vaut {fr(heures_jour, 0)} h : un poste
allumé 4 h par jour pendant 20 jours compte 10 jours, pas 20.<br>
Le dénominateur est propre à chaque poste : seuls les jours de classe où le
poste était inscrit ou présumé inscrit sans inventaire sont comptés.<br>
Aucune donnée nominative n'est collectée : ce rapport dit qu'un poste a servi,
jamais à qui.
</footer></div></body></html>""")
    return "".join(out)


def ecrire_csv(chemin, lignes):
    with open(chemin, "w", newline="", encoding="utf-8-sig") as fichier:
        plume = csv.writer(fichier, delimiter=";")
        plume.writerow(["salle", "poste", "jours_utilises", "jours_applicables",
                        "heures", "taux_pct", "jours_avec_activite",
                        "arrivee", "depart", "jours_hors_annuaire",
                        "heures_hors_calendrier", "jours_sans_inventaire",
                        "heures_hors_annuaire"])
        for ligne in lignes:
            plume.writerow([
                ligne["salle"], ligne["poste"], fr(ligne["jours"]),
                ligne["applicables"], fr(ligne["minutes"] / 60),
                fr(ligne["taux"]) if ligne["applicables"] else "", ligne["jours_presents"],
                ligne["arrivee"].isoformat(),
                ligne["depart"].isoformat() if ligne["depart"] else "",
                ligne["absences"], fr(ligne["heures_hors"]),
                ligne["jours_sans_inventaire"], fr(ligne["heures_hors_annuaire"], 2)])


def main():
    sorties = argparse.ArgumentParser(add_help=False)
    sorties.add_argument("--csv")
    sorties.add_argument("--resume-json", action="store_true",
                         help="ecrire aussi le resume exact a cote du CSV")
    # Invalide avant la validation des dates et des autres arguments : meme une
    # erreur de saisie ne laisse pas croire qu'un ancien resume vient d'etre produit.
    if not any(a in ("-h", "--help") for a in sys.argv[1:]):
        fichiers, _ = sorties.parse_known_args()
        if fichiers.csv:
            invalider_resume(fichiers.csv)
    analyseur = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter, parents=[sorties])
    analyseur.add_argument("--base", default=CHEMIN_DEFAUT)
    analyseur.add_argument("--calendrier",
                           help="fichier de calendrier ; par defaut celui de "
                                "la periode demandee")
    analyseur.add_argument("--du", type=date.fromisoformat,
                           help="debut ; par defaut la rentree")
    analyseur.add_argument("--au", type=date.fromisoformat,
                           help="fin ; par defaut la veille du jour d'edition")
    analyseur.add_argument("--heures-jour", type=float, default=8.0,
                           help="duree d'une journee d'utilisation (8 h)")
    analyseur.add_argument("--seuil", type=int, default=0,
                           help="minutes minimales pour qu'une journee compte (0)")
    analyseur.add_argument("--sans-plafond", action="store_true",
                           help="ne pas ramener une journee a 8 h maximum")
    analyseur.add_argument("--sortie", default="rapport-occupation.html")
    args = analyseur.parse_args()
    if args.resume_json:
        if not args.csv:
            analyseur.error("--resume-json exige --csv")

    # Une date explicite choisit son annee. En aout, le cumul implicite clot
    # encore l'annee terminee tant que la nouvelle rentree n'a pas eu lieu.
    reference = args.du or args.au or date.today()
    try:
        if args.du is not None and args.au is not None:
            annee_de_periode(args.du, args.au)
        cal = Calendrier(args.calendrier or calendrier_courant(jour=reference))
        if args.du is None and args.au is None and args.calendrier is not None:
            reference = cal.rentree   # le fichier explicite definit le cumul
        elif (args.du is None and args.au is None
                and reference.month == 8
                and not cal.rentree <= reference <= cal.fin_annee):
            reference = date(reference.year, 7, 31)
            cal = Calendrier(calendrier_courant(jour=reference))
        cal.verifier_periode(reference, reference)
        # Sans bornes : de la rentree a la fin de l'annee ; collecter()
        # limite ensuite le resultat au dernier jour revolu.
        du = args.du or cal.rentree
        au = args.au or cal.fin_annee
        # Une seule borne hors classe ne doit pas devenir une erreur de
        # dates du fait de la borne implicite (rentree ou fin du calendrier).
        if du > au and ((args.du is None) != (args.au is None)):
            print("Aucun jour de classe sur cette période : elle est hors des "
                  "bornes du calendrier.", file=sys.stderr)
            return 3
        cal.verifier_periode(du, au)
    except (OSError, ValueError, KeyError) as erreur:
        print("Calendrier ou période invalide : %s" % erreur, file=sys.stderr)
        return 2
    minutes_jour = int(round(args.heures_jour * 60))

    # Un rapport s'arrete a la veille : une periode qui commence aujourd'hui
    # (le cumul edite le jour de la rentree) n'a encore aucun jour revolu. Le
    # dire, plutot que "aucun poste", qui ferait chercher une panne.
    if du >= date.today():
        print("La periode commence le %s : aucun jour revolu, rien a mesurer."
              % du.strftime("%d/%m/%Y"), file=sys.stderr)
        return 3

    donnees = collecter(args.base, cal, du, au, minutes_jour, args.seuil,
                        not args.sans_plafond)
    if not donnees["lignes"]:
        print("Aucun poste sur la periode : verifier la base et les dates.",
              file=sys.stderr)
        # Code dedie, distinct d'une panne (1) : une periode vide est un cas
        # normal (aout, hors calendrier), que envoyer_rapport.py doit
        # reconnaitre sans dependre du texte du message. Sous Linux,
        # rapport-pdf.sh teste "code non nul" : rien n'y change.
        return 3

    resume = par_salle(donnees["lignes"], minutes_jour)
    with open(args.sortie, "w", encoding="utf-8") as fichier:
        fichier.write(rendre_html(donnees, resume, cal))
    heures = sum(l["minutes"] for l in donnees["lignes"]) / 60
    print(f"{args.sortie} : {len(donnees['lignes'])} postes, {len(resume)} salles, "
          f"{len(donnees['jours_classe'])} jours de classe, {heures:.0f} h d'usage")

    if args.csv:
        ecrire_csv(args.csv, donnees["lignes"])
        print(f"{args.csv} : export tableur")
    if args.resume_json:
        ecrire_resume(args.csv, donnees, resume)
    return 0


if __name__ == "__main__":
    sys.exit(main())
