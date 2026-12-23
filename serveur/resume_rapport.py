"""Resume versionne et classement : aucune configuration ou action au chargement."""
import hashlib
import json
import math
import os
import tempfile


def chemin_resume(csv_chemin):
    return os.path.splitext(os.fspath(csv_chemin))[0] + ".resume.json"


def invalider_resume(csv_chemin):
    try:
        os.remove(chemin_resume(csv_chemin))
    except FileNotFoundError:
        pass


def empreinte_csv(csv_chemin):
    empreinte = hashlib.sha256()
    with open(csv_chemin, "rb") as fichier:
        for bloc in iter(lambda: fichier.read(65536), b""):
            empreinte.update(bloc)
    return empreinte.hexdigest()


def construire_resume(donnees, salles, empreinte):
    """Reprend les taux deja calcules pour le rapport, sans les recalculer."""
    return {
        "version": 1, "csv_sha256": empreinte,
        "du": donnees["du"].isoformat(), "au": donnees["au_effectif"].isoformat(),
        "minutes_jour": donnees["minutes_jour"],
        "salles": [{"salle": s["salle"], "nb_postes": s["nb_postes"],
                    "jours_applicables": sum(p["applicables"] for p in s["postes"]),
                    "taux": s["taux"] if s["jours_dispo"] else None}
                   for s in salles],
    }


def ecrire_resume(csv_chemin, donnees, salles):
    """Publie un resume atomique, apres le CSV, dans le meme dossier."""
    cible = chemin_resume(csv_chemin)
    contenu = construire_resume(donnees, salles, empreinte_csv(csv_chemin))
    fd, temporaire = tempfile.mkstemp(prefix=".resume-", suffix=".tmp",
                                      dir=os.path.dirname(os.path.abspath(cible)))
    try:
        with os.fdopen(fd, "w", encoding="utf-8", newline="\n") as fichier:
            json.dump(contenu, fichier, ensure_ascii=False, allow_nan=False, indent=2)
            fichier.write("\n")
        os.replace(temporaire, cible)
    finally:
        if os.path.exists(temporaire):
            os.remove(temporaire)


def lire_resume(csv_chemin):
    """Refuse un ancien format ou un resume qui ne correspond pas au CSV."""
    with open(chemin_resume(csv_chemin), encoding="utf-8") as fichier:
        contenu = json.load(fichier)
    if not isinstance(contenu, dict) or type(contenu.get("version")) is not int or contenu["version"] != 1:
        raise ValueError("format du résumé de rapport inconnu")
    if contenu.get("csv_sha256") != empreinte_csv(csv_chemin):
        raise ValueError("résumé différent du CSV : régénérer le rapport")
    salles = contenu.get("salles")
    if not isinstance(salles, list):
        raise ValueError("liste des salles du résumé invalide")
    noms = set()
    for salle in salles:
        if not isinstance(salle, dict):
            raise ValueError("salle du résumé invalide")
        nom, postes, jours, taux = (salle.get(c) for c in ("salle", "nb_postes", "jours_applicables", "taux"))
        if (not isinstance(nom, str) or not nom or nom in noms
                or type(postes) is not int or postes < 1 or type(jours) is not int or jours < 0
                or (jours == 0 and taux is not None)
                or (jours > 0 and (type(taux) not in (int, float) or not math.isfinite(taux) or taux < 0))):
            raise ValueError("valeurs de salle du résumé invalides")
        noms.add(nom)
    return salles


def texte_classement(salles, libelle, mini):
    """Presentation des taux fournis : aucun fichier, calcul de taux ou SMTP."""
    postes = {s["salle"]: s["nb_postes"] for s in salles}
    taux = {s["salle"]: s["taux"] for s in salles if s["taux"] is not None}
    if not taux:
        return []
    grandes = {s: t for s, t in taux.items() if postes[s] >= mini}
    if mini > 1 and len(grandes) >= 5:
        taux, portee = grandes, "salles de %d postes et plus" % mini
    else:
        portee = "toutes salles"
    ordre = sorted(taux.items(), key=lambda x: -x[1])
    servies = [(s, t) for s, t in ordre if t > 0]
    vides = len(ordre) - len(servies)

    def fmt(s, t):
        return "  %-24s %5s %%   (%d poste%s)" % (s, ("%.1f" % t).replace(".", ","),
                                                  postes[s], "s" if postes[s] > 1 else "")
    # Une salle a 0 % n'a pas sa place parmi les plus occupees : cas de toute
    # rentree et de tout petit site. Les moins occupees se choisissent parmi
    # celles qui ont servi, les autres sont comptees a part.
    if not servies:
        lignes = ["", "%s : aucune salle n'a encore servi (%s)." % (libelle, portee)]
    else:
        lignes = ["", "%s - les plus occupées (%s) :" % (libelle, portee)]
        lignes += [fmt(s, t) for s, t in servies[:5]]
        if len(servies) > 5:
            lignes += ["", "%s - les moins occupées, parmi celles qui ont servi :" % libelle]
            lignes += [fmt(s, t) for s, t in servies[max(5, len(servies) - 5):]]
    if vides:
        lignes.append("  (%d salle%s n'%s pas servi du tout)"
                      % (vides, "s" if vides > 1 else "", "ont" if vides > 1 else "a"))
    return lignes


def classement(csv_chemin, libelle, mini):
    return texte_classement(lire_resume(csv_chemin), libelle, mini)
