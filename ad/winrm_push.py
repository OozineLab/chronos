#!/usr/bin/env python3
r"""
Depose un fichier local sur un hote Windows via WinRM, par blocs.

Pourquoi : `run_ps` encode tout le script en base64 UTF-16LE et le passe a
`powershell -EncodedCommand`. Au-dela d'environ 3 Ko de source, on depasse la
limite de 8191 caracteres de la ligne de commande Windows ("La ligne de
commande est trop longue"). On transfere donc le contenu par morceaux, puis on
le reconstitue cote Windows.

L'integrite est verifiee par SHA256 des deux cotes : si les empreintes
different, le fichier distant est supprime et la commande echoue.

    ssh chronos "WUSER='DOMAINE\\Administrateur' venv/bin/python winrm_push.py \
        source.ps1 C:\Windows\Temp\cible.ps1" <<'FIN'
    le-mot-de-passe
    FIN
"""

import base64
import hashlib
import os
import sys

import winrm

# Taille d'un bloc de base64 par aller-retour. La commande PowerShell
# enveloppante est elle-meme encodee, ce qui multiplie la taille par ~2,7 :
# 2000 caracteres restent confortablement sous la limite de 8191.
TAILLE_BLOC = 2000


def executer(session, code):
    r = session.run_ps(code)
    if r.status_code != 0:
        erreur = r.std_err.decode("utf-8", "replace").strip()
        raise RuntimeError(erreur or "echec PowerShell")
    return r.std_out.decode("utf-8", "replace")


def main():
    if len(sys.argv) < 3:
        sys.stderr.write("usage: winrm_push.py <source locale> <cible windows>\n")
        return 2

    source, cible = sys.argv[1], sys.argv[2]
    hote = os.environ.get("WHOST", "10.10.0.5")
    user = os.environ.get("WUSER")
    if not user:
        sys.stderr.write("WUSER est requis\n")
        return 2

    pwfile = os.environ.get("WPWFILE")
    if pwfile:
        with open(pwfile, encoding="utf-8") as f:
            motdepasse = f.read().strip()
    else:
        motdepasse = sys.stdin.readline().strip()
    if not motdepasse:
        sys.stderr.write("mot de passe vide\n")
        return 2

    with open(source, "rb") as f:
        donnees = f.read()

    empreinte = hashlib.sha256(donnees).hexdigest()
    encode = base64.b64encode(donnees).decode("ascii")
    blocs = [encode[i:i + TAILLE_BLOC] for i in range(0, len(encode), TAILLE_BLOC)]

    session = winrm.Session(
        "http://%s:5985/wsman" % hote,
        auth=(user, motdepasse),
        transport="ntlm",
    )

    temporaire = cible + ".b64"
    for indice, bloc in enumerate(blocs):
        verbe = "Set-Content" if indice == 0 else "Add-Content"
        executer(session, "%s -LiteralPath '%s' -Value '%s' -Encoding Ascii -NoNewline"
                          % (verbe, temporaire, bloc))
        sys.stderr.write("\r  bloc %d/%d" % (indice + 1, len(blocs)))
    sys.stderr.write("\n")

    # Reconstitution et controle d'integrite cote Windows.
    sortie = executer(session, (
        "$b = Get-Content -LiteralPath '{t}' -Raw; "
        "[IO.File]::WriteAllBytes('{c}', [Convert]::FromBase64String($b)); "
        "Remove-Item -LiteralPath '{t}' -Force; "
        "(Get-FileHash -LiteralPath '{c}' -Algorithm SHA256).Hash"
    ).format(t=temporaire, c=cible))

    distant = sortie.strip().lower()
    if distant != empreinte:
        executer(session, "Remove-Item -LiteralPath '%s' -Force -EA SilentlyContinue" % cible)
        sys.stderr.write("empreinte differente, fichier distant supprime\n")
        sys.stderr.write("  local  : %s\n  distant: %s\n" % (empreinte, distant))
        return 1

    print("  %s depose (%d octets, SHA256 concordant)" % (cible, len(donnees)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
