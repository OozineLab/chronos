"""Regles de comptage sur donnees explicites, sans configuration ni stockage."""
from datetime import date


def jours_applicables(jours_classe, arrivee, depart, jours_inscrit, jours_inventories):
    """Renvoie (applicables, absents, presumes), sous forme d'ensembles de dates.

    Un inventaire du jour sans le poste prouve son absence de ce releve.
    Sans inventaire, on presume le poste inscrit dans son intervalle de service.
    Une base ancienne sans inventaire utilise donc tout cet intervalle.
    """
    intervalle = {j for j in jours_classe if arrivee <= j <= depart}
    presumes = intervalle - jours_inventories
    inscrits = intervalle & jours_inscrit
    absents = (intervalle & jours_inventories) - jours_inscrit
    return inscrits | presumes, absents, presumes


def activite_applicable(minutes_par_jour, applicables, minutes_jour, plafonner):
    """Minutes retenues, jours actifs, jours ecretes et minutes hors annuaire.

    L'appelant fournit les jours de classe, deja regroupes par poste et jour,
    apres le seuil. Le plafond ne s'applique qu'aux minutes retenues dans le taux.
    """
    minutes = jours = ecretes = hors = 0
    for jour, valeur in minutes_par_jour.items():
        if jour not in applicables:
            hors += valeur
            continue
        jours += 1
        if plafonner and valeur > minutes_jour:
            ecretes += 1
            valeur = minutes_jour
        minutes += valeur
    return minutes, jours, ecretes, hors


def creneau_deja_compte(creneau, dernier):
    """Un creneau ancien ou deja atteint ne peut pas gonfler le compteur."""
    return dernier is not None and creneau <= dernier


def regrouper_creneaux(lot, derniers):
    """Prepare minutes par jour/poste/salle et nouveaux marqueurs, sans SQLite.

    lot : (poste, creneau) -> (jour ISO, salle). Les creneaux sont traites dans
    l'ordre ; un marqueur depasse exclut aussi une observation arrivee en retard.
    """
    connus = dict(derniers)
    minutes, nouveaux = {}, {}
    for (poste, creneau), (jour, salle) in sorted(lot.items(), key=lambda e: e[0][1]):
        if creneau_deja_compte(creneau, connus.get(poste)):
            continue
        cle = (jour, poste, salle)
        minutes[cle] = minutes.get(cle, 0) + 5
        connus[poste] = nouveaux[poste] = creneau
    return minutes, nouveaux


def lignes_du_rapport(*, parc, minutes_classe, minutes_hors, salles_vues,
                      inventaire, jours_inventories, jours_classe,
                      au_effectif, minutes_jour, plafonner):
    """Construit les lignes a partir de releves deja lus et agreges.

    Dates et jeux de donnees viennent de l'appelant, jamais du systeme.
    minutes_classe est deja regroupe par poste/jour et filtre par seuil.
    Convention actuelle preservee : salle du parc courant et filtrage des
    salles retirees. L'attribution historique est un changement distinct.
    Les collections fournies restent intactes.
    """
    lignes = []
    for poste, fiche in parc.items():
        arrivee = date.fromisoformat(fiche["premiere_vue"])
        depart = (au_effectif if fiche["present"]
                  else date.fromisoformat(fiche["derniere_vue"]))
        applicables, absents, presumes = jours_applicables(
            jours_classe, arrivee, depart, inventaire.get(poste, set()), jours_inventories)
        minutes, jours_actifs, ecretes, minutes_hors_annuaire = activite_applicable(
            minutes_classe.get(poste, {}), applicables, minutes_jour, plafonner)
        if not applicables and not minutes_hors_annuaire:
            continue                    # conserve l'anomalie visible, meme sans potentiel
        potentiel = len(applicables) * minutes_jour
        lignes.append({
            "poste": poste,
            "salle": fiche["salle"],
            "minutes": minutes,
            "jours": minutes / minutes_jour,
            "applicables": len(applicables),
            "taux": round(100.0 * minutes / potentiel, 1) if potentiel else 0.0,
            "jours_presents": jours_actifs,
            "arrivee": arrivee,
            "depart": depart if not fiche["present"] else None,
            "partiel": len(applicables) < len(jours_classe),
            "absences": len(absents),
            "jours_sans_inventaire": len(presumes),
            "heures_hors_annuaire": minutes_hors_annuaire / 60,
            "heures_hors": minutes_hors.get(poste, 0) / 60,
            "ecretes": ecretes,
            "deplace": len(salles_vues.get(poste, ())) > 1,
        })

    # Une salle supprimee de l'annuaire disparait du rapport.
    # Une salle existe tant qu'au moins un de ses postes figurait
    # au dernier export. On filtre ici, a la source, pour que les compteurs de
    # tete, le graphique, le detail et le CSV restent coherents entre eux.
    # Rien n'est efface en base : recreee sous le meme nom, la salle reapparait
    # avec son historique. Un poste retire d'une salle qui existe toujours reste
    # visible, avec sa remarque "present du ... au ...".
    salles_actuelles = {f["salle"] for f in parc.values() if f["present"]}
    if salles_actuelles:        # garde-fou : un parc vide ne masque pas tout
        lignes = [l for l in lignes if l["salle"] in salles_actuelles]

    lignes.sort(key=lambda l: (l["salle"], l["poste"]))
    return lignes
