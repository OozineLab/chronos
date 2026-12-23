#!/usr/bin/env python3
"""
Essai de la mise en page du rapport (serveur/rapport.py), sans la production.

    python tests/essai-rapport-mise-en-page.py
        Structure du HTML, avec des salles fictives. Bibliotheque standard
        seulement, rien n'est imprime.

    python tests/essai-rapport-mise-en-page.py --pdf rapport.pdf
        Coupures de pages d'un PDF deja produit : le contenu d'une page ne
        depend que du moteur d'impression, le HTML ne suffit donc pas a le
        prouver. Demande le module pymupdf (python -m pip install pymupdf).

Sur le PDF, cherche : un titre de salle sans poste derriere lui ; une salle qui
n'a qu'une ligne sur une page alors qu'elle en a plusieurs ; une ligne de poste
sans titre de salle ni titres de colonnes au-dessus d'elle ; un poste affiche
deux fois ; une page sans numero ; un titre de salle repete sans la mention
"(suite)", ou un premier titre qui la montre. La mention est jugee sur le rendu
de la page, pas sur son texte : a la premiere occurrence elle est dans le PDF,
mais recouverte.
"""

import os
import re
import sys
import unittest
from datetime import date, timedelta
from html.parser import HTMLParser
from types import SimpleNamespace

RACINE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(RACINE, "serveur"))

import rapport  # noqa: E402

MINUTES_JOUR = 480


def fausses_salles(tailles):
    """Lignes de postes fictives : une salle par taille demandee."""
    jour = date(2025, 9, 1)
    lignes = []
    for s, taille in enumerate(tailles):
        for p in range(taille):
            lignes.append({
                "poste": f"PC-{s:02d}-{p:03d}", "salle": f"Salle {s:02d}",
                "minutes": 240 + p, "jours": (240 + p) / MINUTES_JOUR,
                "applicables": 10, "taux": round(100.0 * (240 + p) / 4800, 1),
                "jours_presents": 5, "arrivee": jour, "depart": None,
                "partiel": False, "absences": 0, "heures_hors": 0.0,
                "jours_sans_inventaire": 0, "heures_hors_annuaire": 0.0,
                "ecretes": 0, "deplace": False,
            })
    return lignes


def html_du_rapport(tailles):
    lignes = fausses_salles(tailles)
    jours = [date(2025, 9, 1) + timedelta(days=i) for i in range(10)]
    donnees = {
        "lignes": lignes, "jours_classe": jours, "du": jours[0], "au": jours[-1],
        "au_effectif": jours[-1], "tronque": False, "arrete_ce_jour": False,
        "jours_annee": 174, "mise_en_service": None, "seuil": 0,
        "minutes_jour": MINUTES_JOUR, "plafonner": True,
    }
    calendrier = SimpleNamespace(zone="Zone A", annee_scolaire="2025-2026")
    return rapport.rendre_html(donnees, rapport.par_salle(lignes, MINUTES_JOUR), calendrier)


class Tableaux(HTMLParser):
    """Releve, pour chaque salle, ses tableaux, son en-tete et ses groupes de lignes."""

    def __init__(self):
        super().__init__()
        self.salles = []
        self.salle = None
        self.groupe = None

    def handle_starttag(self, tag, attrs):
        classe = dict(attrs).get("class", "")
        if tag == "section" and classe == "salle":
            self.salle = {"tables": 0, "titre": 0, "colonnes": 0, "groupes": [],
                          "copies": 0, "copie_avant_tableau": False, "mentions": 0}
            self.salles.append(self.salle)
        elif self.salle is None:
            return
        elif tag == "div" and classe == "titre-debut":
            self.salle["copies"] += 1
            self.salle["copie_avant_tableau"] = self.salle["tables"] == 0
        elif tag == "span" and classe == "suite":
            self.salle["mentions"] += 1
        elif tag == "table":
            self.salle["tables"] += 1
        elif tag == "thead":
            self.groupe = "thead"
        elif tag == "tbody":
            self.groupe = {"classe": classe, "lignes": 0}
            self.salle["groupes"].append(self.groupe)
        elif tag == "tr" and self.groupe == "thead":
            self.salle["titre" if classe == "titre-salle" else "colonnes"] += 1
        elif tag == "tr" and isinstance(self.groupe, dict):
            self.groupe["lignes"] += 1

    def handle_endtag(self, tag):
        if tag == "section":
            self.salle = None
        elif tag in ("thead", "tbody"):
            self.groupe = None


class Decoupage(unittest.TestCase):
    def test_aucune_ligne_perdue_ni_doublee(self):
        for n in (0, 1, 2, 6, 7, 8, 9, 30):
            lignes = list(range(n))
            debut, milieu, fin = rapport.decouper_postes(lignes)
            self.assertEqual(debut + milieu + fin, lignes, f"{n} postes")

    def test_petite_salle_entiere_grande_salle_coupee(self):
        lignes = list(range(rapport.LIGNES_SALLE_INSECABLE))
        self.assertEqual(rapport.decouper_postes(lignes), (lignes, [], []))
        debut, _, fin = rapport.decouper_postes(list(range(rapport.LIGNES_SALLE_INSECABLE + 1)))
        self.assertEqual(len(debut), rapport.LIGNES_AVEC_TITRE)
        self.assertEqual(len(fin), 2, "jamais une ligne seule en haut d'une page")


class Structure(unittest.TestCase):
    def setUp(self):
        self.tailles = [1, 6, 7, 8, 25]
        self.html = html_du_rapport(self.tailles)
        lecteur = Tableaux()
        lecteur.feed(self.html)
        self.salles = lecteur.salles

    def test_un_seul_tableau_avec_titre_et_colonnes_dans_l_en_tete(self):
        # L'en-tete se repete en haut de chaque page ou la salle continue :
        # hors de lui, les chiffres des pages suivantes n'auraient plus de legende.
        self.assertEqual(len(self.salles), len(self.tailles))
        for salle in self.salles:
            self.assertEqual(salle["tables"], 1, salle)
            self.assertEqual((salle["titre"], salle["colonnes"]), (1, 1), salle)

    def test_chaque_poste_a_sa_ligne(self):
        trouves = [sum(g["lignes"] for g in s["groupes"]) for s in self.salles]
        self.assertEqual(trouves, self.tailles)

    def test_groupes_insecables(self):
        for salle, taille in zip(self.salles, self.tailles):
            attendu = ["debut"] if taille <= rapport.LIGNES_SALLE_INSECABLE else ["debut", "", "fin"]
            self.assertEqual([g["classe"] for g in salle["groupes"]], attendu, salle)
            for regle in (".debut", ".fin"):
                self.assertIn(regle, re.search(r"(tr,[^{]*)\{break-inside:avoid", rapport.CSS).group(1))

    def test_l_en_tete_se_repete_et_les_pages_sont_numerotees(self):
        self.assertIn("thead{display:table-header-group}", rapport.CSS)
        self.assertIn("counter(page)", rapport.CSS)
        self.assertIn("counter(pages)", rapport.CSS)

    def test_le_titre_repete_porte_la_mention_suite(self):
        # Le titre de l'en-tete porte la mention ; sa copie, placee avant le
        # tableau, la recouvre a la premiere occurrence. Les deux ont le meme
        # contenu, mention comprise, pour occuper exactement la meme place.
        for salle in self.salles:
            self.assertEqual(salle["copies"], 1, salle)
            self.assertTrue(salle["copie_avant_tableau"], salle)
            self.assertEqual(salle["mentions"], 2, salle)
        titres = re.findall(r'<th colspan="6">(.*?)</th>', self.html, re.S)
        copies = re.findall(r'<div class="titre-debut" aria-hidden="true">(.*?)</div></div>',
                            self.html, re.S)
        self.assertEqual(len(titres), len(self.tailles))
        self.assertEqual([c + "</div>" for c in copies], titres)

    def test_la_mention_n_existe_qu_a_l_impression(self):
        ecran, impression = rapport.CSS.split("@media print{", 1)
        self.assertIn(".suite,.titre-debut{display:none}", ecran)
        self.assertNotIn("position:absolute;top:0", ecran)
        self.assertIn(".suite{display:inline", impression)
        self.assertIn(".titre-debut .suite{visibility:hidden}", impression)
        self.assertIn(".salle{position:relative}", impression)


class Graphique(unittest.TestCase):
    def test_toutes_les_salles_dans_des_tranches_courtes(self):
        for total in (1, 22, 23, 45, 100):
            resume = rapport.par_salle(fausses_salles([1] * total), MINUTES_JOUR)
            svg = rapport.svg_salles(resume)
            tranches = svg.split('<div class="graphe">')[1:]
            for tranche in tranches:
                self.assertLessEqual(tranche.count("<rect"), rapport.MAX_SALLES_PAR_GRAPHE)
            self.assertEqual(svg.count("<rect"), total)

    def test_le_graphique_garde_ses_proportions(self):
        # width="100%" avec une hauteur en pixels reservait 40 % de trop.
        svg = rapport.svg_salles(rapport.par_salle(fausses_salles([1, 1]), MINUTES_JOUR))
        self.assertNotIn('width="100%"', svg)
        self.assertIn(".graphe svg{display:block;width:100%;height:auto}", rapport.CSS)


# ------------------------------------------- lecture geometrique des titres

CAR, ESPACE, HAUTEUR, PAS = 6.0, 4.0, 14.0, 17.0    # points PDF, ordre de grandeur d'Edge
GAUCHE, DROITE = 58.0, 537.0


def mots_de(texte, x0, y0):
    """Les mots d'une ligne, poses l'un apres l'autre a partir de x0."""
    mots, x = [], x0
    for mot in texte.split():
        largeur = CAR * len(mot)
        mots.append((x, y0, x + largeur, y0 + HAUTEUR, mot))
        x += largeur + ESPACE
    return mots


def mots_a_droite(texte, y0, droite=DROITE):
    largeur = sum(CAR * len(m) for m in texte.split()) + ESPACE * (len(texte.split()) - 1)
    return mots_de(texte, droite - largeur, y0)


def titre(nom, resume, y0, suite=True):
    """Nom a gauche et resume a droite, centres l'un sur l'autre (flex, align-items:center)."""
    lignes_nom = nom if isinstance(nom, list) else [nom]
    if suite:
        lignes_nom = lignes_nom[:-1] + [lignes_nom[-1] + " (suite)"]
    lignes_resume = resume if isinstance(resume, list) else [resume]
    hauteur = max(len(lignes_nom), len(lignes_resume)) * PAS
    mots = []
    debut_nom = y0 + (hauteur - len(lignes_nom) * PAS) / 2
    debut_resume = y0 + (hauteur - len(lignes_resume) * PAS) / 2
    for i, ligne in enumerate(lignes_nom):
        mots += mots_de(ligne, GAUCHE, debut_nom + i * PAS)
    for i, ligne in enumerate(lignes_resume):
        mots += mots_a_droite(ligne, debut_resume + i * PAS)
    return mots, y0 + hauteur


def colonnes(y0):
    return mots_de("POSTE UTILISATION HEURES TAUX", GAUCHE + 5, y0)


def ligne_de_poste(nom, y0):
    return mots_de(f"{nom} 2,8 jours sur 26", GAUCHE + 5, y0)


def essai_titres(mots):
    return titres_de_la_page(mots)


class LectureDesTitres(unittest.TestCase):
    # Assez court pour tenir a droite du nom sur une seule ligne, comme a l'impression.
    RESUME = "20 postes · 3,0 jours d'utilisation par poste · 480 h · 10,0%"

    def lire(self, mots):
        return essai_titres(mots)

    def test_titre_simple_sur_une_ligne(self):
        mots, bas = titre("Salle 101", self.RESUME, 49)
        mots += colonnes(bas + 12) + ligne_de_poste("POSTE-00065", bas + 36)
        (t,) = self.lire(mots)
        self.assertEqual((t["salle"], t["postes"], t["copie"], len(t["mentions"])), ("Salle 101", 20, False, 1))

    def test_nom_long_sur_deux_lignes_et_resume_sur_quatre(self):
        # Le nom et le resume tombent dans des blocs differents.
        nom = ["Salle Atelier informatique et sciences appliquees", "batiment des enseignements techniques"]
        resume = ["75 postes · 0,6 jour", "d'utilisation par", "poste sur 10 jours de", "classe · 346 h · 5,8%"]
        mots, bas = titre(nom, resume, 60)
        mots += colonnes(bas + 12)
        (t,) = self.lire(mots)
        self.assertEqual(t["salle"], " ".join(nom))
        self.assertEqual((t["postes"], len(t["mentions"])), (75, 1))

    def test_resume_coupe_avant_le_mot_jour(self):
        nom = ["Salle Laboratoire de conception et de fabrication", "numerique avec une denomination", "volontairement tres longue"]
        resume = ["100 postes · 0,6", "jour d'utilisation par", "poste sur 10 jours de classe", "· 346 h · 5,8%"]
        mots, bas = titre(nom, resume, 60)
        mots += colonnes(bas + 12)
        (t,) = self.lire(mots)
        self.assertEqual((t["salle"], t["postes"]), (" ".join(nom), 100))

    def test_nom_plus_haut_que_le_resume(self):
        nom = ["Salle un nom tres long qui passe", "sur trois lignes dans le titre", "de la salle informatique"]
        mots, bas = titre(nom, "6 postes · 0,6 jour d'utilisation par poste", 60)
        mots += colonnes(bas + 12)
        (t,) = self.lire(mots)
        self.assertEqual((t["salle"], t["postes"]), (" ".join(nom), 6))

    def test_titre_double_a_la_meme_place_est_la_premiere_occurrence(self):
        mots, bas = titre("Salle 101", self.RESUME, 49)
        copie = [(x0 + 0.2, y0 - 0.2, x1 + 0.2, y1 - 0.2, texte) for x0, y0, x1, y1, texte in mots]
        (t,) = self.lire(mots + copie + colonnes(bas + 12))
        self.assertEqual((t["salle"], t["copie"]), ("Salle 101", True))

    def test_deux_titres_et_une_ligne_de_poste_juste_au_dessus(self):
        # Pas de melange : la derniere ligne de la salle d'avant reste a plus de ECART_LIGNES.
        premier, bas1 = titre("Salle 102", self.RESUME, 49)
        mots = premier + colonnes(bas1 + 12) + ligne_de_poste("POSTE-00001", bas1 + 36)
        suivant, bas2 = titre(["Salle 103 au nom long qui passe", "sur deux lignes"], "9 postes · 1,2 jour d'utilisation", bas1 + 36 + 17 + 26)
        mots += suivant + colonnes(bas2 + 12)
        premier_titre, second = self.lire(mots)
        self.assertEqual(premier_titre["salle"], "Salle 102")
        self.assertEqual((second["salle"], second["postes"]), ("Salle 103 au nom long qui passe sur deux lignes", 9))

    def test_une_ligne_de_poste_n_est_pas_un_titre(self):
        self.assertEqual(self.lire(ligne_de_poste("POSTE-00001", 100) + colonnes(80)), [])

    def test_salle_sans_mention_a_la_premiere_occurrence(self):
        mots, bas = titre("Salle 101", self.RESUME, 49, suite=False)
        (t,) = self.lire(mots + colonnes(bas + 12))
        self.assertEqual(t["mentions"], [])


# ------------------------------------------------------------------- PDF

RE_LIGNE = re.compile(r"^(\S+)\s+\d+,\d\s+jours?\s+sur\s+\d+")
RE_COLONNES = re.compile(r"^POSTE\b", re.I)
RE_NUMERO = re.compile(r"^Page (\d+) / (\d+)$")

# Geometrie d'un titre de salle, en points PDF. Un nom long passe sur plusieurs
# lignes et le resume de droite, aligne a droite, sur plusieurs aussi : PyMuPDF
# les range alors dans des blocs differents, ou les melange sur une meme ligne.
# Les blocs ne disent rien de fiable : on lit la position des mots.
ECART_MOTS = 8        # au-dela, deux mots d'une meme ligne n'appartiennent pas au meme texte
ECART_LIGNES = 6      # au-dela, deux lignes ne sont plus le meme titre
TOLERANCE_COPIE = 1.5


def titres_de_la_page(mots):
    """Les titres de salle d'une page, lus sur la position des mots.

    `mots` : (x0, y0, x1, y1, texte) pour chaque mot de la page. Un titre est
    repere par son resume, "N postes" ; le resume est aligne a droite, le nom a
    gauche. Rend, par titre : salle (sans la mention), postes, copie (le titre est
    double a la meme place : premiere occurrence), y, x (haut-gauche), mentions
    (zones des mots "(suite)" du nom).
    """
    uniques = []                     # [mot, nombre de fois vu a la meme place]
    for x0, y0, x1, y1, texte in mots:
        for u in uniques:
            m = u[0]
            if (m[4] == texte and abs(m[0] - x0) <= TOLERANCE_COPIE and abs(m[1] - y0) <= TOLERANCE_COPIE):
                u[1] += 1
                break
        else:
            uniques.append([(x0, y0, x1, y1, texte), 1])

    def centre(m):
        return (m[1] + m[3]) / 2

    def suivant(m, accepte):
        """Le mot de la meme ligne, collé apres m, qui satisfait `accepte`."""
        for q, _ in uniques:
            if accepte(q[4]) and abs(centre(q) - centre(m)) < 3 and 0 <= q[0] - m[2] <= ECART_MOTS:
                return q
        return None

    # "N postes" suivi du separateur "·" : les etiquettes du graphique des salles
    # ("... j/poste · 75 postes") et les noms de postes ne sont pas des titres.
    ancres = []
    for m, fois in uniques:
        if not m[4].isdigit():
            continue
        p = suivant(m, lambda texte: texte in ("poste", "postes"))
        if p and suivant(p, lambda texte: texte == "·"):
            ancres.append((m, fois))

    # Lignes de texte : les mots dont les centres verticaux se tiennent.
    lignes = []
    for m, _ in sorted(uniques, key=lambda u: centre(u[0])):
        if lignes and abs(centre(m) - lignes[-1]["cy"]) <= 3.5:
            ligne = lignes[-1]
            ligne["mots"].append(m)
            ligne["cy"] = sum(centre(w) for w in ligne["mots"]) / len(ligne["mots"])
        else:
            lignes.append({"cy": centre(m), "mots": [m]})
    for ligne in lignes:
        ligne["mots"].sort(key=lambda w: w[0])
        ligne["y0"] = min(w[1] for w in ligne["mots"])
        ligne["y1"] = max(w[3] for w in ligne["mots"])
        ligne["x1"] = max(w[2] for w in ligne["mots"])

    titres = []
    for ancre, fois in ancres:
        k = next(i for i, ligne in enumerate(lignes) if ancre in ligne["mots"])
        haut = bas = k
        while haut > 0 and lignes[haut]["y0"] - lignes[haut - 1]["y1"] < ECART_LIGNES:
            haut -= 1
        while bas + 1 < len(lignes) and lignes[bas + 1]["y0"] - lignes[bas]["y1"] < ECART_LIGNES:
            bas += 1
        bord_droit = lignes[k]["x1"]           # le resume est aligne a droite : meme bord partout
        nom = []
        for ligne in lignes[haut:bas + 1]:
            mots_ligne = ligne["mots"]
            if ligne["x1"] < bord_droit - 3:
                nom += mots_ligne              # une ligne qui n'atteint pas le bord : tout est du nom
                continue
            # Sinon le resume est a droite : la suite de mots rapprochees qui touche
            # le bord. Ce qui est avant un grand ecart est le nom, s'il y en a un.
            debut_resume = len(mots_ligne) - 1
            while debut_resume > 0 and mots_ligne[debut_resume][0] - mots_ligne[debut_resume - 1][2] < ECART_MOTS:
                debut_resume -= 1
            nom += mots_ligne[:debut_resume]
        titres.append({
            "salle": " ".join(w[4] for w in nom if w[4] != "(suite)"),
            "postes": int(ancre[4]),
            "copie": fois >= 2,
            "y": min(ligne["y0"] for ligne in lignes[haut:bas + 1]),
            "x": min(w[0] for ligne in lignes[haut:bas + 1] for w in ligne["mots"]),
            "mentions": [w[:4] for w in nom if w[4] == "(suite)"],
        })
    return titres


def mention_visible(page, zone):
    """De l'encre a l'endroit du mot : il se voit. Une zone blanche : il est recouvert."""
    import pymupdf

    image = page.get_pixmap(clip=zone, dpi=200, colorspace=pymupdf.csGRAY)
    return sum(1 for octet in image.samples if octet < 140) > 12


def lire_pages(chemin):
    """Pour chaque page : (evenements dans l'ordre de lecture, numero imprime).

    Un titre de salle donne ("titre", salle, postes, mention visible, copie).
    A la premiere occurrence, le titre et sa copie sont au meme endroit : ils
    ne font qu'un evenement, marque "copie".
    """
    import pymupdf  # uniquement pour ce controle : le rapport n'en depend pas

    pages = []
    with pymupdf.open(chemin) as document:
        for page in document:
            evenements, numero = [], None
            for titre in titres_de_la_page([w[:5] for w in page.get_text("words")]):
                visible = any(mention_visible(page, pymupdf.Rect(zone)) for zone in titre["mentions"])
                evenements.append(((round(titre["y"]), titre["x"]),
                                   ("titre", titre["salle"], titre["postes"], visible, titre["copie"])))
            for bloc in page.get_text("blocks"):
                texte = " ".join(bloc[4].split())
                cle = (round(bloc[1]), bloc[0])
                m = RE_NUMERO.match(texte)
                if m:
                    numero = (int(m.group(1)), int(m.group(2)))
                elif RE_COLONNES.match(texte):
                    evenements.append((cle, ("colonnes",)))
                else:
                    m = RE_LIGNE.match(texte)
                    if m:
                        evenements.append((cle, ("ligne", m.group(1))))
            pages.append(([e for _, e in sorted(evenements, key=lambda e: e[0])], numero))
    return pages


def defauts_des_pages(pages):
    """La liste des defauts, et les comptes pour le bilan."""
    defauts, deja_vues, postes = [], set(), {}
    repetes = 0
    for numero, (evenements, imprime) in enumerate(pages, 1):
        if imprime != (numero, len(pages)):
            defauts.append(f"page {numero} : numero imprime {imprime}")
        salle, taille, lignes, colonnes = None, 0, 0, False

        def bilan_de_la_salle():
            if salle is None:
                return
            if lignes == 0:
                defauts.append(f"page {numero} : titre de {salle} sans poste derriere lui")
            elif lignes == 1 and taille > 1:
                defauts.append(f"page {numero} : une seule ligne de {salle} ({taille} postes)")

        for evenement in evenements:
            if evenement[0] == "titre":
                bilan_de_la_salle()
                salle, taille, lignes, colonnes = evenement[1], evenement[2], 0, False
                visible, copie = evenement[3], evenement[4]
                if salle in deja_vues:
                    repetes += 1
                    if not visible:
                        defauts.append(f"page {numero} : titre repete de {salle} sans la mention (suite)")
                elif visible or not copie:
                    defauts.append(f"page {numero} : premier titre de {salle} "
                                   + ("avec la mention (suite)" if visible else "sans sa copie"))
                deja_vues.add(salle)
            elif evenement[0] == "colonnes":
                colonnes = True
            else:
                postes[evenement[1]] = postes.get(evenement[1], 0) + 1
                lignes += 1
                if salle is None or not colonnes:
                    defauts.append(f"page {numero} : ligne {evenement[1]} sans titre de "
                                   f"salle ou de colonnes au-dessus d'elle")
        bilan_de_la_salle()
    defauts += [f"poste {poste} affiche {n} fois" for poste, n in postes.items() if n > 1]
    return defauts, {"pages": len(pages), "salles": len(deja_vues),
                     "lignes": sum(postes.values()), "repetes": repetes}


def controler_pdf(chemin):
    try:
        pages = lire_pages(chemin)
    except ImportError:
        print("Module pymupdf absent : python -m pip install pymupdf", file=sys.stderr)
        return 2
    defauts, comptes = defauts_des_pages(pages)
    print("{pages} pages, {salles} salles, {lignes} lignes de poste, "
          "{repetes} titres repetes avec la mention (suite)".format(**comptes))
    if not comptes["lignes"]:
        print("Aucune ligne de poste reconnue : ce n'est pas un rapport lisible ici.")
        return 1
    for defaut in defauts[:40]:
        print(" ", defaut)
    print(f"{len(defauts)} defaut(s)")
    return 1 if defauts else 0


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--pdf":
        sys.exit(controler_pdf(sys.argv[2]))
    unittest.main(verbosity=2)
