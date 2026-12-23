# ---------------------------------------------------------------------------
#  Fiche de site : les valeurs propres a VOTRE etablissement.
#
#  1. Copier ce fichier en "site.psd1".
#  2. Remplacer chaque valeur (celles-ci sont fictives, celles du lycee
#     "MonLycee" des exemples). Voir le TUTORIEL, chapitre 3, pour les trouver.
#  3. Lancer :  .\personnaliser.ps1 -Config .\site.psd1 -Sortie ..\chronos-monsite
#
#  Rien n'est modifie dans ce dossier : le script produit une COPIE adaptee.
# ---------------------------------------------------------------------------
@{
    # Nom affiche dans les titres des rapports et l'objet des courriels.
    NomSite            = 'MonLycee'

    # --- Active Directory ----------------------------------------------------
    # Nom DNS du domaine (ex. : monlycee.lan).
    DomaineFqdn        = 'monlycee.lan'
    # Le meme nom en notation LDAP (ex. : DC=monlycee,DC=lan).
    DomaineDn          = 'DC=monlycee,DC=lan'
    # Controleur de domaine : sert au DNS, au partage des rapports et aux
    # outils d'administration a distance.
    IpDc               = '10.10.0.5'

    # --- Collecteur ------------------------------------------------------------
    # Adresse que les POSTES des salles utilisent pour joindre le collecteur.
    # Doit etre joignable en TCP 8080 depuis leur reseau (voir chapitre 2.2).
    IpCollecteurPostes = '10.10.0.20'
    # Adresse d'administration du collecteur (SSH). Peut etre la meme.
    IpCollecteurAdmin  = '10.20.0.40'
    # Compte SSH utilise pour administrer le collecteur.
    CompteSshAdmin     = 'technicien'
    # Nom du fichier de cle SSH privee, dans %USERPROFILE%\.ssh\
    CleSsh             = 'cle-chronos'

    # Jeton partage entre les postes et le collecteur (pas l'export AD).
    # A generer : sur Linux "openssl rand -hex 16", ou en PowerShell :
    #   $o = New-Object byte[] 16; ([Security.Cryptography.RandomNumberGenerator]::Create()).GetBytes($o); -join ($o | ForEach-Object { $_.ToString('x2') })
    # Surtout pas "(48..57)+(97..102) | Get-Random -Count 32" : Get-Random -Count
    # tire SANS remise dans 16 caracteres et ne rend qu'une permutation de 16.
    Jeton              = 'CHANGE-MOI'

    # --- Courriel --------------------------------------------------------------
    # Destinataire du rapport mensuel et des alertes.
    MailDestinataire   = 'technicien@exemple.fr'
    # Domaine de l'expediteur : il DOIT exister dans le DNS public, sinon le
    # serveur de messagerie destinataire refuse ("Domain not found").
    # Voir chapitre 12 pour le choisir.
    DomaineExpediteur  = 'services.exemple.fr'
}
