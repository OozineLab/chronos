"""Regles du calendrier : dates et provenance, sans fichier ni service externe."""
from datetime import date, timedelta
import re
import unicodedata


def normaliser_libelle(texte):
    """Compare des libelles sans tenir compte des accents et de la casse."""
    decompose = unicodedata.normalize("NFD", texte or "")
    return "".join(c for c in decompose if unicodedata.category(c) != "Mn").lower().strip()


def academie_du_calendrier(donnees):
    """Champ structure, ou provenance des anciens JSON de maj-calendrier."""
    if isinstance(donnees.get("academie"), str) and donnees["academie"].strip():
        return normaliser_libelle(donnees["academie"])
    source = donnees.get("source")
    ancien = re.search(r"academie de (.+?), releve le \d{4}-\d{2}-\d{2}", source) if isinstance(source, str) else None
    return normaliser_libelle(ancien.group(1)) if ancien else None


def academie_compatible(donnees, academie, accepter_sans_academie=True):
    """Un calendrier manuel sans provenance peut etre explicitement conserve."""
    if not academie:
        return True
    connue = academie_du_calendrier(donnees)
    return connue == normaliser_libelle(academie) if connue else accepter_sans_academie


def annee_scolaire(jour):
    """Annee scolaire d'un jour, d'aout a juillet : '2026-2027'."""
    debut = jour.year if jour.month >= 8 else jour.year - 1
    return "%d-%d" % (debut, debut + 1)


def annee_de_periode(du, au):
    """Valide les dates sans fichier ni base et renvoie leur annee scolaire."""
    if au < du:
        raise ValueError("la fin de la période précède son début")
    annee = annee_scolaire(du)
    if annee_scolaire(au) != annee:
        raise ValueError("la période couvre plusieurs années scolaires (août à juillet) : "
                         "demander un rapport par année")
    return annee


def paques(annee):
    """Dimanche de Paques (algorithme de Butcher, calendrier gregorien)."""
    a = annee % 19
    b, c = divmod(annee, 100)
    d, e = divmod(b, 4)
    f = (b + 8) // 25
    g = (b - f + 1) // 3
    h = (19 * a + b - d - g + 15) % 30
    i, k = divmod(c, 4)
    lune = (32 + 2 * e + 2 * i - h - k) % 7
    m = (a + 11 * h + 22 * lune) // 451
    mois, jour = divmod(h + lune - 7 * m + 114, 31)
    return date(annee, mois, jour + 1)


def feries(annee):
    """Jours feries francais (metropole) de l'annee civile."""
    dimanche_paques = paques(annee)
    return {
        date(annee, 1, 1),                          # Jour de l'an
        dimanche_paques + timedelta(days=1),        # Lundi de Paques
        date(annee, 5, 1),                          # Fete du travail
        date(annee, 5, 8),                          # Victoire 1945
        dimanche_paques + timedelta(days=39),       # Ascension
        dimanche_paques + timedelta(days=50),       # Lundi de Pentecote
        date(annee, 7, 14),                         # Fete nationale
        date(annee, 8, 15),                         # Assomption
        date(annee, 11, 1),                         # Toussaint
        date(annee, 11, 11),                        # Armistice 1918
        date(annee, 12, 25),                        # Noel
    }


def vacances_du_jour(jour, vacances):
    """Nom des vacances qui couvrent ce jour (bornes incluses)."""
    for debut, fin, nom in vacances:
        if debut <= jour <= fin:
            return nom
    return None


def est_jour_classe(jour, rentree, fin_annee, vacances):
    """Regle unique, sur dates uniquement : aucun fichier ni environnement."""
    if not rentree <= jour <= fin_annee or jour.weekday() >= 5:
        return False
    return jour not in feries(jour.year) and vacances_du_jour(jour, vacances) is None
