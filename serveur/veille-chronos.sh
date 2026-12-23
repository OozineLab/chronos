#!/bin/bash
# Surveillance EXTERNE de Chronos, a lancer depuis l'hyperviseur.
#
# Raison d'etre : la veille qui tourne SUR Chronos ne peut pas signaler que
# Chronos est morte. Ce script-ci s'execute ailleurs et constate les pannes
# que l'autre ne peut pas voir : VM arretee, systeme plante, service tombe,
# reseau coupe.
#
# Cron conseille sur l'hyperviseur :
#   23 * * * * root /root/veille-chronos.sh
#
# Silencieux tant que tout va bien. En cas de panne : un courriel a la
# premiere detection, puis un rappel par jour seulement (pas un par heure).

set -u

VMID=${CHRONOS_VMID:-100}
IP=${CHRONOS_IP:-10.20.0.40}
PORT=${CHRONOS_PORT:-8080}
DEST=${CHRONOS_MAIL:-technicien@exemple.fr}
ETAT=/var/lib/veille-chronos.etat
RAPPEL=86400          # un rappel par jour tant que la panne dure

probleme=""

# --- 1. la VM tourne-t-elle ? ---------------------------------------------
# Controle propre a Proxmox (commande qm). Ailleurs - autre hyperviseur, ou
# simple machine Linux toujours allumee - on s'en remet aux controles 2 a 4,
# qui detectent aussi une VM arretee (plus de ping).
if command -v qm >/dev/null 2>&1; then
    statut=$(qm status "$VMID" 2>/dev/null | awk '{print $2}')
    if [ "$statut" != "running" ]; then
        probleme="La VM $VMID (Chronos) n'est pas demarree (etat : ${statut:-inconnu})."
    fi
fi

# --- 2. le systeme repond-il ? --------------------------------------------
if [ -z "$probleme" ] && ! ping -c2 -W3 "$IP" >/dev/null 2>&1; then
    probleme="Chronos ($IP) ne repond plus au ping alors que la VM tourne."
fi

# --- 3. le collecteur ecoute-t-il ? ---------------------------------------
if [ -z "$probleme" ]; then
    sante=$(curl -sS --max-time 10 "http://$IP:$PORT/sante" 2>/dev/null)
    if [ -z "$sante" ]; then
        probleme="Le collecteur ne repond plus sur $IP:$PORT (la machine est pourtant joignable)."
    else
        # --- 4. l'annuaire alimente-t-il encore le mapping ? --------------
        postes=$(printf '%s' "$sante" | sed -n 's/.*"postes_mappes": *\([0-9]*\).*/\1/p')
        if [ "${postes:-0}" -eq 0 ]; then
            probleme="Le collecteur repond mais son mapping est vide : l'export Active Directory ne remonte plus rien."
        fi
    fi
fi

# --- retour a la normale ---------------------------------------------------
if [ -z "$probleme" ]; then
    if [ -f "$ETAT" ]; then
        rm -f "$ETAT"
        printf 'Chronos repond de nouveau normalement.\n\nVerifie depuis %s.\n' "$(hostname)" \
            | mail -s "Chronos : retour a la normale" "$DEST"
    fi
    exit 0
fi

# --- anti-repetition -------------------------------------------------------
maintenant=$(date +%s)
if [ -f "$ETAT" ]; then
    dernier=$(cat "$ETAT" 2>/dev/null || echo 0)
    if [ $((maintenant - dernier)) -lt $RAPPEL ]; then
        exit 1      # deja signale recemment : on ne renvoie pas
    fi
fi
mkdir -p "$(dirname "$ETAT")"
echo "$maintenant" > "$ETAT"

printf 'PANNE DETECTEE\n\n%s\n\nConstate depuis %s le %s.\n\nA verifier :\n  qm status %s\n  ssh <compte>@%s\n  curl -s http://%s:%s/sante\n' \
    "$probleme" "$(hostname)" "$(date '+%d/%m/%Y a %H:%M')" "$VMID" "$IP" "$IP" "$PORT" \
    | mail -s "Chronos : PANNE - $(printf '%s' "$probleme" | cut -c1-60)" "$DEST"

echo "veille-chronos : $probleme" >&2
exit 1
