#!/usr/bin/env python3
r"""
Execute un script PowerShell sur un hote Windows via WinRM.

Le mot de passe n'est JAMAIS passe en argument de ligne de commande : il serait
visible dans `ps`. Deux voies, par ordre de preference :

  1. sur l'entree standard (rien n'est ecrit sur le disque)     <- recommande
  2. dans un fichier en mode 600 designe par WPWFILE

Exemple, depuis un poste d'administration :

    ssh chronos "WUSER='DOMAINE\\Administrateur' \
        /opt/occupation-admin/venv/bin/python \
        /opt/occupation-admin/winrm_run.py script.ps1" <<'FIN'
    le-mot-de-passe
    FIN
"""

import os
import sys

import winrm


def main():
    if len(sys.argv) < 2:
        sys.stderr.write("usage: winrm_run.py <script.ps1> [arguments...]\n")
        return 2

    chemin = sys.argv[1]
    hote = os.environ.get("WHOST", "10.10.0.5")
    user = os.environ.get("WUSER")
    pwfile = os.environ.get("WPWFILE")

    if not user:
        sys.stderr.write("WUSER est requis\n")
        return 2

    if pwfile:
        with open(pwfile, encoding="utf-8") as f:
            motdepasse = f.read().strip()
    else:
        motdepasse = sys.stdin.readline().strip()

    if not motdepasse:
        sys.stderr.write("mot de passe vide\n")
        return 2

    with open(chemin, encoding="utf-8-sig") as f:
        code = f.read()

    # Sans cela, les barres de progression PowerShell remontent en CLIXML
    # sur stderr et noient la sortie utile.
    code = "$ProgressPreference = 'SilentlyContinue'\n" + code

    # Les arguments eventuels sont ajoutes comme un appel en fin de script.
    if len(sys.argv) > 2:
        code += "\n" + " ".join(sys.argv[2:]) + "\n"

    session = winrm.Session(
        "http://%s:5985/wsman" % hote,
        auth=(user, motdepasse),
        transport="ntlm",
    )
    resultat = session.run_ps(code)

    sys.stdout.write(resultat.std_out.decode("utf-8", "replace"))
    erreur = resultat.std_err.decode("utf-8", "replace")
    if erreur.strip():
        sys.stderr.write(erreur)
    return resultat.status_code


if __name__ == "__main__":
    sys.exit(main())
