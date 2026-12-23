#!/bin/bash
# Surveillance minimale du dispositif, pour qui n'utilise pas Zabbix.
# A lancer par cron toutes les heures :
#   17 * * * * root /opt/occupation/veille-collecteur.sh
#
# Alerte si le collecteur ne repond plus, si l'annuaire n'a rien remonte, ou si
# plus personne n'emet en pleine journee de classe. Silencieux le reste du temps.
# Une collecte qui doit durer une annee scolaire ne se surveille pas toute seule.

URL="${OCC_URL:-http://127.0.0.1:8080}"
DESTINATAIRE="${OCC_MAIL:-root}"
MINI_POSTES="${OCC_MINI_POSTES:-1}"     # postes actifs attendus en journee
HEURE_DEBUT="${OCC_HEURE_DEBUT:-9}"     # plage de controle, en heures pleines
HEURE_FIN="${OCC_HEURE_FIN:-16}"

alerter() {
    echo "occupation : $1" >&2
    command -v logger >/dev/null && echo "$1" | logger -t occupation -p daemon.err
    command -v mail >/dev/null && echo "$1" | mail -s "Occupation salles : anomalie" "$DESTINATAIRE"
    exit 1
}

sante=$(curl -sf --max-time 10 "$URL/sante") \
    || alerter "Le collecteur ne repond pas sur $URL (service arrete ?)."

mappes=$(printf '%s' "$sante" \
         | python3 -c 'import json,sys; print(json.load(sys.stdin)["postes_mappes"])')
[ "${mappes:-0}" -gt 0 ] \
    || alerter "Aucun poste dans le mapping : l'export Active Directory ne remonte plus rien."

# En journee de classe, quelqu'un devrait travailler quelque part.
# "Journee de classe" au sens du calendrier scolaire : sans ce test, la veille
# alertait toutes les heures pendant les vacances et les jours feries.
# Les grandes vacances ne figurent pas dans la liste des vacances du fichier,
# seules les bornes rentree / fin d'annee les excluent : on teste les deux.
# Code 0 = jour de classe, 1 = pas de classe, autre = calendrier illisible ;
# dans ce dernier cas on controle quand meme (mieux vaut une alerte de trop
# qu'une panne muette).
jour_de_classe() {
    python3 - "${OCC_DOSSIER:-/opt/occupation}" <<'PY' 2>/dev/null
import sys, datetime
sys.path.insert(0, sys.argv[1])
from calendrier import Calendrier, calendrier_courant
cal = Calendrier(calendrier_courant())
j = datetime.date.today()
sys.exit(0 if cal.rentree <= j <= cal.fin_annee and cal.est_ouvre(j) else 1)
PY
    [ $? -ne 1 ]
}

heure=$(date +%H)
if jour_de_classe && [ "$heure" -ge "$HEURE_DEBUT" ] && [ "$heure" -le "$HEURE_FIN" ]; then
    actifs=$(curl -sf --max-time 10 "$URL/occupation" \
             | python3 -c 'import json,sys; print(json.load(sys.stdin)["global"]["actifs"])')
    [ "${actifs:-0}" -ge "$MINI_POSTES" ] \
        || alerter "Aucun poste actif a ${heure}h un jour de classe : les postes n'emettent plus (GPO ou pare-feu ?)."
fi

exit 0
