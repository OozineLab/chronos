#Requires -Version 3
<#
    Heartbeat d'occupation de salle - site MONLYCEE
    --------------------------------------------------------------
    S'execute dans le CONTEXTE DE L'UTILISATEUR CONNECTE (obligatoire :
    GetLastInputInfo ne voit l'inactivite que depuis la session interactive).

    Ne transmet QUE : nom du poste + inactivite en secondes + session verrouillee
    + la fenetre au premier plan occupe tout un ecran (oui/non).
    Aucun login, aucune adresse IP, aucune donnee nominative, et jamais le nom
    de l'application : un professeur qui diffuse une video ou un diaporama ne
    touche ni clavier ni souris, le oui/non evite de le compter en veille.
#>

# ------------------------- Configuration ----------------------------------
$Url     = 'http://10.10.0.20:8080/occupation'   # collecteur
$Token   = 'CHANGE-MOI'                             # cf. README (anti-bruit, pas un secret)
$Periode = 300                                      # secondes entre deux battements
# --------------------------------------------------------------------------

$ErrorActionPreference = 'Stop'

# Une seule instance par session utilisateur
$neuf  = $false
$mutex = New-Object System.Threading.Mutex($true, 'Local\OccupationHeartbeat', [ref]$neuf)
if (-not $neuf) { exit 0 }

Add-Type @"
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class Inactivite
{
    [StructLayout(LayoutKind.Sequential)]
    private struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }

    [StructLayout(LayoutKind.Sequential)]
    private struct RECT { public int Gauche, Haut, Droite, Bas; }

    [StructLayout(LayoutKind.Sequential)]
    private struct MONITORINFO { public int cbSize; public RECT Ecran; public RECT Travail; public int dwFlags; }

    [DllImport("user32.dll")]
    private static extern bool GetLastInputInfo(ref LASTINPUTINFO plii);

    [DllImport("user32.dll")]
    private static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    private static extern bool GetWindowRect(IntPtr fenetre, out RECT rect);

    [DllImport("user32.dll")]
    private static extern IntPtr MonitorFromWindow(IntPtr fenetre, uint option);

    [DllImport("user32.dll")]
    private static extern bool GetMonitorInfo(IntPtr ecran, ref MONITORINFO info);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetClassName(IntPtr fenetre, StringBuilder classe, int taille);

    [DllImport("user32.dll")]
    private static extern bool SystemParametersInfo(uint action, uint param, out bool valeur, uint winIni);

    private const uint MONITOR_DEFAULTTONEAREST = 2;
    private const uint SPI_GETSCREENSAVERRUNNING = 0x0072;

    // Un point d'ecart au plus : l'arrondi quand Windows met a l'echelle les
    // coordonnees (ecran a 150 %). Une fenetre agrandie deborde de plusieurs points
    // et s'arrete a la barre des taches : elle ne passe pas ce test.
    private static bool Pareil(int a, int b) { return Math.Abs(a - b) <= 1; }

    // La fenetre au premier plan occupe exactement tout un ecran : video, diaporama,
    // jeu. Sans droits d'administrateur. SHQueryUserNotificationState ne convient
    // pas : mesure sur Windows 11, il ne voit rien sur un second ecran (videoprojecteur
    // en ecran etendu), et il repond "plein ecran" pour un ecran de veille lance a la
    // main. Le nom de la classe de fenetre ne sert qu'ici et ne quitte pas le poste.
    public static bool PleinEcran()
    {
        bool veille;
        if (SystemParametersInfo(SPI_GETSCREENSAVERRUNNING, 0, out veille, 0) && veille) { return false; }

        IntPtr fenetre = GetForegroundWindow();
        if (fenetre == IntPtr.Zero) { return false; }

        // Le bureau lui-meme couvre tous les ecrans.
        StringBuilder classe = new StringBuilder(32);
        GetClassName(fenetre, classe, classe.Capacity);
        string nom = classe.ToString();
        if (nom == "Progman" || nom == "WorkerW") { return false; }

        RECT f;
        MONITORINFO info = new MONITORINFO();
        info.cbSize = Marshal.SizeOf(info);
        if (!GetWindowRect(fenetre, out f)) { return false; }
        if (!GetMonitorInfo(MonitorFromWindow(fenetre, MONITOR_DEFAULTTONEAREST), ref info)) { return false; }
        return Pareil(f.Gauche, info.Ecran.Gauche) && Pareil(f.Haut, info.Ecran.Haut)
            && Pareil(f.Droite, info.Ecran.Droite) && Pareil(f.Bas, info.Ecran.Bas);
    }

    public static long Secondes()
    {
        LASTINPUTINFO lii = new LASTINPUTINFO();
        lii.cbSize = (uint)Marshal.SizeOf(lii);
        if (!GetLastInputInfo(ref lii)) { return -1; }
        // arithmetique non signee : gere le rebouclage de GetTickCount a 49,7 jours
        uint ecart = unchecked((uint)Environment.TickCount - lii.dwTime);
        return (long)(ecart / 1000);
    }
}
"@

# Les postes portent souvent un proxy academique : le collecteur est sur le LAN,
# il ne doit surtout pas etre joint a travers lui.
$OptionsWeb = @{}
if ($PSVersionTable.PSVersion.Major -ge 6) {
    $OptionsWeb['NoProxy'] = $true
} else {
    [System.Net.WebRequest]::DefaultWebProxy = $null
}

# Numero de la session de ce battement. Un poste peut en porter plusieurs : apres un
# changement d'utilisateur, la session quittee reste a l'ecran de verrouillage et son
# LogonUI continue d'exister. Constate sur Windows 11 : l'autre session etait alors
# declaree verrouillee, et son activite n'etait pas comptee.
$MaSession = (Get-Process -Id $PID).SessionId

function Test-Verrouille {
    # Regle pure : la session est verrouillee seulement si SON ecran de verrouillage existe.
    param([int[]] $SessionsLogonUI, [int] $MaSession)
    return [bool]($SessionsLogonUI -contains $MaSession)
}

function Test-EnRetrait {
    # Regle pure : une session verrouillee se tait quand quelqu'un utilise le poste
    # dans une AUTRE session, ouverte (elle a un Bureau) et non verrouillee. Le
    # collecteur ne tient qu'un etat par poste : sinon son "verrouille" remettait a
    # zero le delai du plein ecran de la session active. Sans autre session
    # deverrouillee, elle continue d'envoyer (poste verrouille = en veille).
    param([int[]] $SessionsLogonUI, [int[]] $SessionsBureau, [int] $MaSession)
    if (-not (Test-Verrouille $SessionsLogonUI $MaSession)) { return $false }
    return [bool]($SessionsBureau | Where-Object { $_ -ne $MaSession -and $SessionsLogonUI -notcontains $_ })
}

function Get-SessionsDe([string] $Processus) {
    # Numeros de session seulement : ni compte, ni nom, ni fenetre.
    return @(Get-Process -Name $Processus -ErrorAction SilentlyContinue | ForEach-Object { $_.SessionId })
}

function Send-Battement {
    $logon = Get-SessionsDe 'LogonUI'
    if (Test-EnRetrait $logon (Get-SessionsDe 'explorer') $MaSession) { return }

    $corps = @{
        poste  = $env:COMPUTERNAME
        idle   = [Inactivite]::Secondes()
        locked = (Test-Verrouille $logon $MaSession)
        plein_ecran = [Inactivite]::PleinEcran()
    } | ConvertTo-Json -Compress

    Invoke-RestMethod @OptionsWeb -Uri $Url -Method Post -Body $corps `
        -ContentType 'application/json' `
        -Headers @{ 'X-Token' = $Token } `
        -TimeoutSec 5 | Out-Null
}

# Boucle jusqu'a la fermeture de session (le processus meurt avec elle)
while ($true) {
    try { Send-Battement } catch { }   # collecteur injoignable = on reessaie au tour suivant
    Start-Sleep -Seconds $Periode
}
