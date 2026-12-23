#!/bin/bash
# Genere les rapports d'occupation et les envoie par courriel.
#
# Deux rapports, parce qu'ils ne repondent pas a la meme question :
#   - le MOIS ecoule       : comment ca s'est passe en octobre ?
#   - le CUMUL depuis la rentree : ou en est-on sur l'annee ?
# Le nom des fichiers dit lequel est lequel, pour eviter toute ambiguite.
#
#   envoyer-rapport.sh                 # les deux, mois precedent + cumul
#   envoyer-rapport.sh --du X --au Y   # une periode precise, un seul rapport
#
# Destinataire dans /etc/occupation.env (OCC_MAIL_RAPPORT).

set -u

DOSSIER=${OCC_RAPPORTS:-/var/lib/occupation/rapports}

# shellcheck disable=SC1091
[ -f /etc/occupation.env ] && . /etc/occupation.env

DEST=${OCC_MAIL_RAPPORT:-}
EXP=${OCC_MAIL_EXPEDITEUR:-chronos@services.exemple.fr}

if [ -z "$DEST" ]; then
    echo "envoyer-rapport : OCC_MAIL_RAPPORT non defini dans /etc/occupation.env" >&2
    exit 1
fi

mkdir -p "$DOSSIER"

# Si l'appelant impose une periode, on ne produit que celle-la.
periode_imposee=0
for a in "$@"; do
    case "$a" in --du|--au) periode_imposee=1 ;; esac
done

fichiers=()
resume=""

generer() {   # $1 = etiquette de fichier, $2 = libelle lisible, puis arguments
    local etiquette="$1" libelle="$2"; shift 2
    local base="$DOSSIER/occupation-$etiquette"
    local sortie
    # Ne jamais reutiliser un ancien resume apres un echec de generation.
    rm -f -- "$base.resume.json" || return 1
    if ! sortie=$(/opt/occupation/rapport-pdf.sh --sortie "$base.html" --csv "$base.csv" --resume-json "$@" 2>&1); then
        echo "  echec pour $libelle :" >&2
        echo "$sortie" >&2
        return 1
    fi
    echo "$sortie"
    [ -s "$base.pdf" ] && fichiers+=("$base.pdf|$libelle")
    [ -s "$base.csv" ] && fichiers+=("$base.csv|$libelle")
    # La ligne de resume de rapport.py alimente le corps du message.
    resume+="$libelle : $(printf '%s' "$sortie" | sed -n 's/.*html : //p')"$'\n'
    return 0
}

if [ $periode_imposee -eq 1 ]; then
    generer "periode-$(date +%Y-%m-%d)" "Periode demandee" "$@"
else
    # Le cron tourne le 1er : le mois ecoule est donc le mois precedent.
    debut_mois=$(date -d "$(date +%Y-%m-01) -1 month" +%Y-%m-%d)
    fin_mois=$(date -d "$(date +%Y-%m-01) -1 day" +%Y-%m-%d)
    etiquette_mois=$(date -d "$debut_mois" +%Y-%m)

    # Noms de mois en dur : la locale fr_FR n'est pas forcement generee sur une
    # image Debian minimale, et `date +%B` sortirait "August".
    mois_fr=(x janvier fevrier mars avril mai juin juillet aout \
             septembre octobre novembre decembre)
    num=$(date -d "$debut_mois" +%-m)
    libelle_mois="${mois_fr[$num]} $(date -d "$debut_mois" +%Y)"

    generer "mois-$etiquette_mois" "Mois de $libelle_mois" \
            --du "$debut_mois" --au "$fin_mois" "$@"

    generer "annee-au-$(date +%Y-%m-%d)" "Depuis la rentree" "$@"
fi

if [ ${#fichiers[@]} -eq 0 ]; then
    echo "envoyer-rapport : aucun rapport produit, rien n'est envoye" >&2
    exit 1
fi

# --- depot sur le partage du serveur de fichiers ---------------------------
# Confort : permet de consulter les rapports depuis n'importe quel poste
# d'administration, sans cle SSH ni acces a Chronos. Un echec ici ne doit
# jamais empecher l'envoi du courriel, qui reste le canal principal.

PARTAGE=${OCC_PARTAGE:-//10.10.0.5/Rapports-Occupation$}
CRED=${OCC_PARTAGE_CRED:-/etc/occupation-smb.cred}

if [ -r "$CRED" ] && command -v smbclient >/dev/null 2>&1; then
    commandes=""
    for p in "${fichiers[@]}"; do
        chemin="${p%%|*}"
        commandes+="put \"$chemin\" \"$(basename "$chemin")\"; "
    done
    if smbclient "$PARTAGE" -A "$CRED" -c "$commandes" >/dev/null 2>&1; then
        echo "  rapports deposes sur $PARTAGE"
    else
        echo "  depot sur le partage impossible (le courriel part quand meme)" >&2
    fi
fi

# --- envoi -----------------------------------------------------------------

python3 - "$DEST" "$EXP" "$resume" "${fichiers[@]}" <<'PY'
import sys, smtplib, os
from email.message import EmailMessage

dest, exp, resume = sys.argv[1:4]
pieces = sys.argv[4:]

msg = EmailMessage()
msg["From"] = exp
msg["To"] = dest
msg["Subject"] = "Occupation des salles - MonLycee"

corps = ["Rapports d'occupation des salles du site MonLycee.", ""]
corps += [l for l in resume.strip().splitlines() if l.strip()]


sys.path.insert(0, "/opt/occupation")
from resume_rapport import classement


# Le classement porte sur le premier CSV joint : le mois ecoule s'il a pu etre
# produit, sinon le cumul depuis la rentree.
for p in pieces:
    chemin, libelle = (p.split("|") + [""])[:2]
    if chemin.endswith(".csv") and os.path.exists(chemin):
        try:
            corps += classement(chemin, libelle, int(os.getenv("OCC_CLASSEMENT_MINI", "5")))
        except Exception as erreur:          # le courriel part quand meme
            corps += ["", "(classement indisponible : %s)" % erreur]
        break

corps += ["",
          "Deux rapports sont joints :",
          "  - le mois ecoule, pour suivre l'evolution ;",
          "  - le cumul depuis la rentree, pour le bilan de l'annee.",
          "",
          "Chacun en PDF (a lire) et en CSV (a exploiter dans un tableur).",
          "", "-- ", "Chronos, collecteur d'occupation des salles."]
msg.set_content("\n".join(corps))

for p in pieces:
    chemin = p.split("|")[0]
    if not os.path.exists(chemin):
        continue
    ext = chemin.rsplit(".", 1)[-1]
    typ, sous = ("application", "pdf") if ext == "pdf" else ("text", "csv")
    with open(chemin, "rb") as f:
        msg.add_attachment(f.read(), maintype=typ, subtype=sous,
                           filename=os.path.basename(chemin))

with smtplib.SMTP("127.0.0.1", 25, timeout=30) as s:
    s.send_message(msg)

print("  courriel remis a Postfix pour %s (%d pieces jointes)" % (dest, len(pieces)))
PY
