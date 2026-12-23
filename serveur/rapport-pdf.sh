#!/bin/bash
# Genere le rapport d'occupation en HTML *et* en PDF.
#
# Le PDF est produit par WeasyPrint (pur Python, pas de navigateur) a partir du
# HTML : une seule source de verite, donc les deux formats ne peuvent pas
# diverger. Tous les arguments sont transmis tels quels a rapport.py.
#
#   rapport-pdf.sh                        # de la rentree a aujourd'hui
#   rapport-pdf.sh --du 2026-09-01 --au 2026-09-30
#
# Sortie dans /var/lib/occupation/rapports/ sauf si --sortie est fourni.

set -u

VENV=/opt/occupation/venv/bin/weasyprint
RAPPORT=/opt/occupation/rapport.py
DOSSIER=${OCC_RAPPORTS:-/var/lib/occupation/rapports}

# Si l'appelant impose une destination, on la respecte ; sinon on date le fichier.
sortie=""
suivant=0
for a in "$@"; do
    if [ $suivant -eq 1 ]; then sortie="$a"; suivant=0; continue; fi
    [ "$a" = "--sortie" ] && suivant=1
done

if [ -z "$sortie" ]; then
    mkdir -p "$DOSSIER"
    sortie="$DOSSIER/occupation-$(date +%Y-%m-%d).html"
    set -- "$@" --sortie "$sortie"
fi

pdf="${sortie%.html}.pdf"

if ! python3 "$RAPPORT" "$@"; then
    echo "rapport-pdf : la generation HTML a echoue, pas de PDF produit" >&2
    exit 1
fi

if [ ! -x "$VENV" ]; then
    echo "rapport-pdf : WeasyPrint absent ($VENV) - le HTML reste disponible" >&2
    exit 1
fi

# Les avertissements CSS de WeasyPrint sont bruyants et sans consequence ici
# (proprietes non gerees a l'impression) : on ne garde que les vraies erreurs.
if ! "$VENV" "$sortie" "$pdf" 2>&1 | grep -iE "^(ERROR|CRITICAL)" >&2; then
    :
fi

if [ ! -s "$pdf" ]; then
    echo "rapport-pdf : PDF non genere" >&2
    exit 1
fi

pages=$(pdfinfo "$pdf" 2>/dev/null | awk '/^Pages:/{print $2}')
printf '%s : %s, %s pages\n' "$pdf" "$(du -h "$pdf" | cut -f1)" "${pages:-?}"
