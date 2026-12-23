#Requires -Version 5.1
<#
    Pièces d'interface communes à l'assistant d'installation
    (outils\assistant-chronos.ps1) et à la console Chronos
    (outils\console-chronos.ps1) : apparence, contrôles, bandeau avec le logo,
    choix des unités à exclure, travail en arrière-plan.

    Chargé par dot-sourcing, APRÈS outils\chronos-fonctions.ps1. L'hôte définit
    avant : $script:compteRendu (fichier du compte rendu) et $executant
    (outils\chronos-action.ps1). Il peut définir Maj-Boutons, appelée quand un
    travail commence ou s'achève.

    Fichier en UTF-8 AVEC BOM, comme l'assistant : ses textes sont accentués.
#>

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()

# --------------------------------------------------------------- compte rendu

function Journal {
    param([string] $Texte)
    try { Add-Content -LiteralPath $script:compteRendu -Value ('{0}  {1}' -f (Get-Date -Format 'HH:mm:ss'), $Texte) -Encoding UTF8 } catch { }
}

function Erreur {
    param($E)
    $m = if ($E -is [Management.Automation.ErrorRecord]) { $E.Exception.Message } else { "$E" }
    Journal "ERREUR : $m"
    [void][Windows.Forms.MessageBox]::Show($m, 'Chronos - erreur', 'OK', 'Error')
}

# ------------------------------------------------------------------ apparence
# Thème sombre : bandeau bleu nuit, contenu anthracite, groupes en cartes à bord fin, pastilles au
# trait, un seul bouton plein par page.

$police       = New-Object Drawing.Font('Segoe UI', 10)
$policeGras   = New-Object Drawing.Font('Segoe UI', 10, [Drawing.FontStyle]::Bold)
$policeTitre  = New-Object Drawing.Font('Segoe UI', 16, [Drawing.FontStyle]::Bold)
$policePetite = New-Object Drawing.Font('Segoe UI', 8.5)
$policeDetail = New-Object Drawing.Font('Segoe UI', 9)
$policeMono   = New-Object Drawing.Font('Consolas', 9)
function Couleur { param([int] $R, [int] $V, [int] $B) [Drawing.Color]::FromArgb($R, $V, $B) }
# Bandeau
$bleu          = Couleur 3 32 66
$texteBandeau  = Couleur 109 167 236
$texteBandeau2 = Couleur 83 133 194
# Contenu
$fond          = Couleur 26 26 25
$fondCarte     = Couleur 31 31 30
$fondChamp     = Couleur 38 38 37
$fondSurvol    = Couleur 46 46 45
$fondBleute    = Couleur 20 36 58
$fondClair     = $fond
$couleurTrait  = Couleur 54 54 52
$bordBouton    = Couleur 88 88 85
$texteClair    = Couleur 240 239 236
$texteGris     = Couleur 195 194 183
$texteDiscret  = Couleur 150 148 140
# États
$vert          = Couleur 78 186 98
$rouge         = Couleur 238 100 74
$orange        = Couleur 238 140 56
$ambre         = Couleur 224 160 24
$bleuInfo      = $texteBandeau
# Bouton principal
$accent        = Couleur 42 120 214
$accentClair   = Couleur 60 138 230

function Point  { param([int] $X, [int] $Y) New-Object Drawing.Point($X, $Y) }
function Taille { param([int] $L, [int] $H) New-Object Drawing.Size($L, $H) }

# ------------------------------------------------------------ fenêtres sombres

try {
    Add-Type -Namespace Chronos -Name Fenetres -MemberDefinition @'
[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr h, int a, ref int v, int t);
[DllImport("uxtheme.dll", CharSet = CharSet.Unicode)] public static extern int SetWindowTheme(IntPtr h, string app, string id);
[DllImport("uxtheme.dll", EntryPoint = "#135")] public static extern int SetPreferredAppMode(int mode);
[DllImport("uxtheme.dll", EntryPoint = "#133")] public static extern bool AllowDarkModeForWindow(IntPtr h, bool allow);
[DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, int msg, IntPtr w, IntPtr l);
[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string id);
'@
} catch { }
# Les barres de défilement ne passent au sombre que si l'application le
# demande d'abord, avant toute fenêtre (fonction de Windows 10 1903 et
# suivants, sans nom public). Le thème seul les laissait blanches.
try { [void][Chronos.Fenetres]::SetPreferredAppMode(2) } catch { }
# Identité propre dans la barre des tâches. Sans elle, Windows range nos
# fenêtres avec celles de PowerShell, qui les fait tourner, et affiche son
# icône au lieu de celle de Chronos. Avant toute fenêtre, elle aussi.
try { [void][Chronos.Fenetres]::SetCurrentProcessExplicitAppUserModelID('Chronos.OccupationSalles') } catch { }

function Appliquer-Sombre {
    # Barre de titre sombre (fenêtres) ou barres de défilement sombres (le
    # reste). Sans effet sur un Windows trop ancien : rien ne casse.
    param($C)
    try {
        if ($C -is [Windows.Forms.Form]) { $v = 1; [void][Chronos.Fenetres]::DwmSetWindowAttribute($C.Handle, 20, [ref]$v, 4) }
        else {
            try { [void][Chronos.Fenetres]::AllowDarkModeForWindow($C.Handle, $true) } catch { }
            # [NullString] : PowerShell passerait $null comme chaîne vide, et une
            # liste de classes vide coupe le thème (barres blanches, à l'ancienne).
            [void][Chronos.Fenetres]::SetWindowTheme($C.Handle, 'DarkMode_Explorer', [NullString]::Value)
            # WM_THEMECHANGED : le contrôle redessine ses barres tout de suite.
            [void][Chronos.Fenetres]::SendMessage($C.Handle, 0x031A, [IntPtr]::Zero, [IntPtr]::Zero)
        }
    } catch { }
}

function Theme-Sombre {
    param($C)
    if ($C.IsHandleCreated) { Appliquer-Sombre $C } else { $C.Add_HandleCreated({ param($s) Appliquer-Sombre $s }) }
}

function Double-Tampon {
    # Dessin sans scintillement, pour les contrôles repeints à la main.
    param($C)
    $C.GetType().GetProperty('DoubleBuffered', [Reflection.BindingFlags]'Instance, NonPublic').SetValue($C, $true, $null)
}

function Assombrir {
    # Contrôles créés hors des fonctions ci-dessous : arbres, listes
    # déroulantes, compteurs, cadres, pages défilantes.
    param($Racine)
    foreach ($c in @($Racine.Controls)) {
        if ($c -is [Windows.Forms.TreeView]) {
            $c.BackColor = $fondChamp; $c.ForeColor = $texteClair; $c.LineColor = $texteDiscret; $c.BorderStyle = 'FixedSingle'; Theme-Sombre $c
        } elseif ($c -is [Windows.Forms.ComboBox]) {
            $c.BackColor = $fondChamp; $c.ForeColor = $texteClair; $c.FlatStyle = 'Flat'; Theme-Sombre $c
        } elseif ($c -is [Windows.Forms.NumericUpDown]) {
            $c.BackColor = $fondChamp; $c.ForeColor = $texteClair; $c.BorderStyle = 'FixedSingle'
        } elseif ($c -is [Windows.Forms.GroupBox]) {
            $c.ForeColor = $texteClair
        } elseif ($c -is [Windows.Forms.Panel] -and $c.AutoScroll) {
            Theme-Sombre $c
        }
        if ($c.Controls.Count) { Assombrir $c }
    }
}

function Etiquette {
    param($Parent, [string] $Texte, [int] $X, [int] $Y, [int] $L = 700, [int] $H = 22, [switch] $Gras, [switch] $Discret)
    $e = New-Object Windows.Forms.Label
    $e.Text = $Texte; $e.Location = Point $X $Y; $e.Size = Taille $L $H; $e.AutoSize = $false
    if ($Gras) { $e.Font = $policeGras }
    if ($Discret) { $e.Font = $policePetite; $e.ForeColor = $texteDiscret }
    $Parent.Controls.Add($e)
    return $e
}

function Champ {
    param($Parent, [int] $X, [int] $Y, [int] $L = 460)
    $t = New-Object Windows.Forms.TextBox
    $t.Location = Point $X $Y; $t.Size = Taille $L 26
    $t.BackColor = $fondChamp; $t.ForeColor = $texteClair; $t.BorderStyle = 'FixedSingle'
    $Parent.Controls.Add($t)
    return $t
}

# ------------------------------------------------------------------ boutons

$script:survol = New-Object 'System.Collections.Generic.HashSet[object]'

function Chemin-Arrondi {
    param([Drawing.RectangleF] $R, [single] $Rayon)
    $d = 2 * $Rayon
    $c = New-Object Drawing.Drawing2D.GraphicsPath
    $c.AddArc($R.X, $R.Y, $d, $d, 180, 90)
    $c.AddArc($R.Right - $d, $R.Y, $d, $d, 270, 90)
    $c.AddArc($R.Right - $d, $R.Bottom - $d, $d, $d, 0, 90)
    $c.AddArc($R.X, $R.Bottom - $d, $d, $d, 90, 90)
    $c.CloseFigure()
    return $c
}

function Bouton {
    param($Parent, [string] $Texte, [int] $X, [int] $Y, [int] $L = 170, [int] $H = 32, [switch] $Principal)
    $b = New-Object Windows.Forms.Button
    $b.Text = $Texte; $b.Location = Point $X $Y; $b.Size = Taille $L $H
    Styler-Bouton $b -Principal:$Principal
    $Parent.Controls.Add($b)
    return $b
}

function Styler-Bouton {
    # Boutons arrondis, dessinés à la main : WinForms ne sait pas arrondir un
    # bouton. Le principal est plein ; les autres, au trait.
    param($B, [switch] $Principal)
    $B.FlatStyle = 'Flat'
    $B.FlatAppearance.BorderSize = 0
    $B.UseVisualStyleBackColor = $false
    $B.Cursor = [Windows.Forms.Cursors]::Hand
    if ($Principal) { $B.Name = 'principal'; $B.Font = $policeGras }
    $B.Add_MouseEnter({ param($s) [void]$script:survol.Add($s); $s.Invalidate() })
    $B.Add_MouseLeave({ param($s) [void]$script:survol.Remove($s); $s.Invalidate() })
    $B.Add_EnabledChanged({ param($s) $s.Invalidate() })
    $B.Add_Paint({ param($s, $e) try { Dessiner-Bouton $s $e.Graphics } catch { } })
}

function Dessiner-Bouton {
    param($B, [Drawing.Graphics] $G)
    $G.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $fondParent = $B.Parent.BackColor
    $G.Clear($fondParent)
    $survol = $B.Enabled -and $script:survol.Contains($B)
    if ($B.Name -eq 'principal') {
        $plein = if (-not $B.Enabled) { $fondSurvol } elseif ($survol) { $accentClair } else { $accent }
        $bord = $plein
        $couleurTexte = if ($B.Enabled) { [Drawing.Color]::White } else { $texteDiscret }
    } else {
        $plein = if ($survol) { $fondSurvol } else { $fondParent }
        $bord = $bordBouton
        $couleurTexte = if ($B.Enabled) { $texteClair } else { $texteDiscret }
    }
    $chemin = Chemin-Arrondi (New-Object Drawing.RectangleF(0.5, 0.5, ($B.Width - 1.5), ($B.Height - 1.5))) 7
    $p = New-Object Drawing.SolidBrush($plein); $G.FillPath($p, $chemin); $p.Dispose()
    $c = New-Object Drawing.Pen($bord, 1); $G.DrawPath($c, $chemin); $c.Dispose()
    $chemin.Dispose()
    $drapeaux = [Windows.Forms.TextFormatFlags]'HorizontalCenter, VerticalCenter, SingleLine, EndEllipsis'
    [Windows.Forms.TextRenderer]::DrawText($G, $B.Text, $B.Font, $B.ClientRectangle, $couleurTexte, $drapeaux)
}

function Case {
    param($Parent, [string] $Texte, [int] $X, [int] $Y, [int] $L = 700, [bool] $Coche = $false)
    $c = New-Object Windows.Forms.CheckBox
    $c.Text = $Texte; $c.Location = Point $X $Y; $c.Size = Taille $L 26; $c.Checked = $Coche
    $Parent.Controls.Add($c)
    return $c
}

function Zone-Texte {
    param($Parent, [int] $X, [int] $Y, [int] $L, [int] $H, [switch] $Mono)
    $t = New-Object Windows.Forms.TextBox
    $t.Multiline = $true; $t.ReadOnly = $true; $t.ScrollBars = 'Vertical'; $t.WordWrap = $true
    $t.Location = Point $X $Y; $t.Size = Taille $L $H
    $t.BackColor = $fondChamp; $t.ForeColor = $texteClair; $t.BorderStyle = 'FixedSingle'
    if ($Mono) { $t.Font = $policeMono }
    Theme-Sombre $t
    $Parent.Controls.Add($t)
    return $t
}

function Liste {
    param($Parent, [int] $X, [int] $Y, [int] $L, [int] $H, [object[]] $Colonnes)
    $lv = New-Object Windows.Forms.ListView
    $lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.GridLines = $false; $lv.HeaderStyle = 'Nonclickable'
    $lv.BorderStyle = 'FixedSingle'
    $lv.BackColor = $fondChamp; $lv.ForeColor = $texteClair
    $lv.Location = Point $X $Y; $lv.Size = Taille $L $H
    foreach ($c in $Colonnes) { [void]$lv.Columns.Add($c[0], $c[1]) }
    # En-têtes dessinés : ceux de Windows restent clairs sur fond sombre.
    $lv.OwnerDraw = $true
    $lv.Add_DrawColumnHeader({
        param($s, $e)
        $p = New-Object Drawing.SolidBrush($fondCarte); $e.Graphics.FillRectangle($p, $e.Bounds); $p.Dispose()
        $c = New-Object Drawing.Pen($couleurTrait)
        $e.Graphics.DrawLine($c, $e.Bounds.Left, ($e.Bounds.Bottom - 1), $e.Bounds.Right, ($e.Bounds.Bottom - 1)); $c.Dispose()
        $zone = New-Object Drawing.Rectangle(($e.Bounds.X + 6), $e.Bounds.Y, ($e.Bounds.Width - 6), $e.Bounds.Height)
        [Windows.Forms.TextRenderer]::DrawText($e.Graphics, $e.Header.Text, $policeGras, $zone, $texteGris,
            [Windows.Forms.TextFormatFlags]'Left, VerticalCenter, SingleLine, EndEllipsis')
    })
    $lv.Add_DrawItem({ param($s, $e) $e.DrawDefault = $true })
    $lv.Add_DrawSubItem({ param($s, $e) $e.DrawDefault = $true })
    # La derniere colonne prend la place laissee libre quand la fenetre
    # s'agrandit.
    $lv.Add_SizeChanged({
        param($s)
        $n = $s.Columns.Count
        if ($n -lt 2) { return }
        $autres = 0
        for ($i = 0; $i -lt $n - 1; $i++) { $autres += $s.Columns[$i].Width }
        $s.Columns[$n - 1].Width = [Math]::Max(80, $s.ClientSize.Width - $autres - 4)
    })
    Theme-Sombre $lv
    $Parent.Controls.Add($lv)
    return $lv
}

function Ligne-Liste {
    param($Liste, [string[]] $Valeurs, [Drawing.Color] $Couleur = $texteClair)
    $i = New-Object Windows.Forms.ListViewItem($Valeurs[0])
    foreach ($v in $Valeurs[1..($Valeurs.Count - 1)]) { [void]$i.SubItems.Add("$v") }
    $i.ForeColor = $Couleur
    [void]$Liste.Items.Add($i)
}

function Rendre-Extensible {
    # Ancre les contrôles d'un conteneur pour qu'il suive l'agrandissement de
    # la fenêtre. À appeler quand le conteneur a encore sa taille de
    # conception : les ancres retiennent les distances aux bords à cet
    # instant.
    #   - $Elastique (liste, arbre, journal) grandit dans les deux sens ;
    #   - ce qui est dessous reste collé en bas, ce qui est à côté suit le
    #     bord droit ;
    #   - un contrôle qui touche le bord droit s'élargit, sauf un bouton ou
    #     une image, qui se déplace ;
    #   - un texte à côté de l'élastique garde sa hauteur : dans une fenêtre
    #     plus basse que prévu (l'écran d'une VM), il perdait ses dernières
    #     lignes.
    param($Conteneur, $Elastique)
    $largeur = $Conteneur.ClientSize.Width
    foreach ($c in @($Conteneur.Controls)) {
        if ($Elastique -and $c -eq $Elastique) { $c.Anchor = 'Top, Bottom, Left, Right'; continue }
        $fixe = $c -is [Windows.Forms.Button] -or $c -is [Windows.Forms.PictureBox] -or $c -is [Windows.Forms.Label] -or $c.Height -lt 40
        $aDroite = $c.Right -ge ($largeur - 60)
        $aCote = $Elastique -and $c.Left -ge $Elastique.Right -and $c.Top -ge ($Elastique.Top - 2) -and $c.Bottom -le ($Elastique.Bottom + 2)
        $dessous = $Elastique -and $c.Top -ge $Elastique.Bottom
        if ($aCote) {
            $c.Anchor = if ($fixe) { 'Top, Right' } else { 'Top, Bottom, Right' }
        } else {
            $vertical = if ($dessous) { 'Bottom' } else { 'Top' }
            $horizontal = if ($aDroite -and ($c -is [Windows.Forms.Button] -or $c -is [Windows.Forms.PictureBox]) -and $c.Left -gt $largeur / 2) { 'Right' }
                          elseif ($aDroite) { 'Left, Right' } else { 'Left' }
            $c.Anchor = "$vertical, $horizontal"
        }
    }
}

function Get-Logo {
    # Logo de l'organisation, posé à la racine du paquet par
    # outils\construire-exe.ps1 -Logo : il n'est pas dans le dépôt, qui reste
    # générique. Absent, rien ne s'affiche.
    $chemin = Join-Path $projet 'logo.png'
    if (-not (Test-Path $chemin)) { return $null }
    try {
        # Copie en mémoire : le fichier n'est pas verrouillé pendant que la
        # fenêtre est ouverte (la désinstallation doit pouvoir le supprimer).
        $octets = [IO.File]::ReadAllBytes($chemin)
        return [Drawing.Image]::FromStream((New-Object IO.MemoryStream(, $octets)))
    } catch { return $null }
}

function Numero-Version {
    # "1.0.0 <commit>" -> "1.0.0". Le commit ne s'affiche pas : il déborde du
    # bandeau et ne dit rien à l'utilisateur. Il reste dans les comptes rendus.
    param([string] $Version)
    $morceaux = @("$Version".Trim() -split '\s+' | Where-Object { $_ })
    if (-not $morceaux) { return 'inconnue' }
    return $morceaux[0]
}

function Texte-Version {
    param([string] $Version)
    return 'version ' + (Numero-Version $Version)
}

function Fenetre-Sombre {
    # Fond, texte et barre de titre sombres : les contrôles enfants héritent
    # du fond et de la couleur du texte.
    param($F)
    $F.BackColor = $fond
    $F.ForeColor = $texteClair
    Theme-Sombre $F
}

function Nouvelle-Fenetre {
    # Fenêtre à bandeau bleu nuit : nom, sous-titre, version, logo en bas du
    # bandeau.
    param([string] $Titre, [string] $SousTitre, [string] $Version)
    $f = New-Object Windows.Forms.Form
    $f.Text = $Titre
    # Redimensionnable, pas en dessous de la taille de conception.
    $f.FormBorderStyle = 'Sizable'
    $f.MaximizeBox = $true
    $f.ClientSize = Taille 1000 680
    $f.MinimumSize = $f.Size
    $f.StartPosition = 'CenterScreen'
    $f.Font = $police
    Fenetre-Sombre $f
    $icone = Join-Path $ici 'exe\chronos.ico'
    if (Test-Path $icone) { try { $f.Icon = New-Object Drawing.Icon($icone) } catch { } }
    $gauche = New-Object Windows.Forms.Panel
    $gauche.Dock = 'Left'; $gauche.Size = Taille 230 620; $gauche.BackColor = $bleu
    $marque = Etiquette $gauche 'Chronos' 22 22 190 40
    $marque.Font = New-Object Drawing.Font('Segoe UI', 20, [Drawing.FontStyle]::Bold)
    $marque.ForeColor = $texteBandeau
    $sous = Etiquette $gauche $SousTitre 24 62 190 20
    $sous.ForeColor = $texteBandeau
    if ($Version) {
        # La version, toujours sous les yeux : c'est elle qu'on donne quand
        # on demande de l'aide.
        $badge = New-Object Windows.Forms.Label
        $badge.Text = Texte-Version $Version
        $badge.AutoSize = $true
        $badge.Location = Point 24 88
        $badge.Padding = New-Object Windows.Forms.Padding(7, 4, 7, 4)
        $badge.Font = $policePetite
        $badge.BackColor = $bleu
        $badge.ForeColor = $texteBandeau
        $badge.Add_Paint({
            param($s, $e)
            $e.Graphics.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
            $ch = Chemin-Arrondi (New-Object Drawing.RectangleF(0.5, 0.5, ($s.Width - 1.5), ($s.Height - 1.5))) 7
            $c = New-Object Drawing.Pen($texteBandeau2); $e.Graphics.DrawPath($c, $ch); $c.Dispose(); $ch.Dispose()
        })
        $gauche.Controls.Add($badge)
    }
    $logo = Get-Logo
    if ($logo) {
        $cadre = New-Object Windows.Forms.Panel
        $cadre.BackColor = [Drawing.Color]::White
        $cadre.Location = Point 14 506; $cadre.Size = Taille 202 104
        # Le logo reste en bas du bandeau quand la fenêtre grandit.
        $cadre.Anchor = 'Bottom, Left'
        $image = New-Object Windows.Forms.PictureBox
        $image.Image = $logo; $image.SizeMode = 'Zoom'
        $image.Location = Point 6 4; $image.Size = Taille 190 96
        $cadre.Controls.Add($image)
        $gauche.Controls.Add($cadre)
    }
    return [pscustomobject]@{ Fenetre = $f; Bandeau = $gauche }
}

# ------------------------------------------------------------- académies

# Les académies telles que les publie data.education.gouv.fr : le calendrier
# scolaire se récupère sous ce nom exact (maj-calendrier.py --auto).
$Academies = @('Aix-Marseille', 'Amiens', 'Besançon', 'Bordeaux', 'Clermont-Ferrand', 'Corse', 'Créteil',
    'Dijon', 'Grenoble', 'Guadeloupe', 'Guyane', 'Lille', 'Limoges', 'Lyon', 'Martinique', 'Mayotte',
    'Montpellier', 'Nancy-Metz', 'Nantes', 'Nice', 'Normandie', 'Orléans-Tours', 'Paris', 'Poitiers',
    'Polynésie', 'Reims', 'Rennes', 'Réunion', 'Saint Pierre et Miquelon', 'Strasbourg', 'Toulouse', 'Versailles')

function Liste-Academies {
    param($Parent, [int] $X, [int] $Y, [int] $L)
    $c = New-Object Windows.Forms.ComboBox
    $c.DropDownStyle = 'DropDownList'; $c.Location = Point $X $Y; $c.Size = Taille $L 26
    $c.MaxDropDownItems = 16
    foreach ($a in $Academies) { [void]$c.Items.Add($a) }
    $Parent.Controls.Add($c)
    return $c
}

function Choisir-Academie {
    param($Liste, [string] $Academie)
    $Liste.SelectedIndex = [array]::IndexOf($Academies, $Academie)
}

# ------------------------------------------------------- pastilles d'état

function Dessiner-Pastille {
    # Pastilles au trait, dessinées plutôt qu'écrites : les caractères ✓ ou ✕
    # dépendent des polices présentes sur la machine.
    #   OK : coche verte ; CORRIGER : croix rouge ; ECHEC : rond rouge plein ;
    #   ATTENTION : triangle ambre ; INFO : i bleu.
    param([Drawing.Graphics] $G, [int] $Cx, [int] $Cy, [string] $Etat, [int] $R = 9)
    $G.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $couleur = switch ($Etat) { 'OK' { $vert } 'CORRIGER' { $rouge } 'ECHEC' { $rouge } 'ATTENTION' { $ambre } default { $bleuInfo } }
    $stylo = New-Object Drawing.Pen($couleur, 1.7)
    $stylo.StartCap = 'Round'; $stylo.EndCap = 'Round'; $stylo.LineJoin = 'Round'
    $pinceau = New-Object Drawing.SolidBrush($couleur)
    switch ($Etat) {
        'OK' {
            $G.DrawEllipse($stylo, ($Cx - $R), ($Cy - $R), (2 * $R), (2 * $R))
            $G.DrawLines($stylo, [Drawing.Point[]] @((Point ($Cx - 4) $Cy), (Point ($Cx - 1) ($Cy + 3)), (Point ($Cx + 4) ($Cy - 3))))
        }
        'CORRIGER' {
            $G.DrawEllipse($stylo, ($Cx - $R), ($Cy - $R), (2 * $R), (2 * $R))
            $G.DrawLine($stylo, ($Cx - 3), ($Cy - 3), ($Cx + 3), ($Cy + 3))
            $G.DrawLine($stylo, ($Cx + 3), ($Cy - 3), ($Cx - 3), ($Cy + 3))
        }
        'ECHEC' {
            $G.FillEllipse($pinceau, ($Cx - $R), ($Cy - $R), (2 * $R), (2 * $R))
            $creux = New-Object Drawing.Pen($fondCarte, 1.9); $creux.StartCap = 'Round'; $creux.EndCap = 'Round'
            $G.DrawLine($creux, ($Cx - 3), ($Cy - 3), ($Cx + 3), ($Cy + 3))
            $G.DrawLine($creux, ($Cx + 3), ($Cy - 3), ($Cx - 3), ($Cy + 3))
            $creux.Dispose()
        }
        'ATTENTION' {
            $G.DrawPolygon($stylo, [Drawing.Point[]] @((Point $Cx ($Cy - $R)), (Point ($Cx + $R + 1) ($Cy + $R - 1)), (Point ($Cx - $R - 1) ($Cy + $R - 1))))
            $G.DrawLine($stylo, $Cx, ($Cy - 3), $Cx, ($Cy + 2))
            $G.FillEllipse($pinceau, [single]($Cx - 1.2), [single]($Cy + 4), [single]2.4, [single]2.4)
        }
        default {
            $G.DrawEllipse($stylo, ($Cx - $R), ($Cy - $R), (2 * $R), (2 * $R))
            $G.FillEllipse($pinceau, [single]($Cx - 1.2), [single]($Cy - 5.5), [single]2.4, [single]2.4)
            $G.DrawLine($stylo, $Cx, ($Cy - 1), $Cx, ($Cy + 4))
        }
    }
    $stylo.Dispose(); $pinceau.Dispose()
}

# -------------------------------------------------------- liste de contrôles
# Une ligne par contrôle ; les lignes d'un même groupe forment une carte à
# bord fin et coins arrondis, sous le titre du groupe.

function Nouvelle-ListeControles {
    param($Parent, [int] $X, [int] $Y, [int] $L, [int] $H)
    $p = New-Object Windows.Forms.Panel
    $p.Location = Point $X $Y; $p.Size = Taille $L $H
    $p.AutoScroll = $true; $p.BackColor = $fond
    Theme-Sombre $p
    $Parent.Controls.Add($p)
    return $p
}

function Vider-ListeControles {
    param($Liste)
    foreach ($c in @($Liste.Controls)) { $Liste.Controls.Remove($c); $c.Dispose() }
}

function Ajouter-Groupe {
    param($Liste, [string] $Titre)
    $e = New-Object Windows.Forms.Label
    $e.Text = $Titre; $e.Dock = 'Top'; $e.Height = 32
    $e.Padding = New-Object Windows.Forms.Padding(2, 12, 0, 0)
    $e.ForeColor = $texteGris; $e.BackColor = $fond
    $Liste.Controls.Add($e)
    # Ancré en haut, le dernier ajouté passerait devant : on le renvoie en
    # bas de la pile pour garder l'ordre d'ajout.
    $e.BringToFront()
}

function Nouvelle-LigneCarte {
    # Panneau d'une ligne de carte ; Finir-ListeControles lui dit s'il ouvre
    # ou ferme sa carte.
    param($Liste, [int] $Haut)
    $ligne = New-Object Windows.Forms.Panel
    $ligne.Name = 'ligne'
    $ligne.Width = $Liste.ClientSize.Width; $ligne.Height = $Haut
    $ligne.BackColor = $fondCarte
    Double-Tampon $ligne
    $ligne.Add_Resize({ param($s) $s.Invalidate() })
    return $ligne
}

function Dessiner-Carte {
    param($S, [Drawing.Graphics] $G)
    $G.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $G.Clear($fond)
    $forme = "$($S.AccessibleDescription)"
    $haut = if ($forme -match 'premier') { [single]0.5 } else { [single]-12 }
    $bas = if ($forme -match 'dernier') { [single]($S.Height - 1.5) } else { [single]($S.Height + 12) }
    $ch = Chemin-Arrondi (New-Object Drawing.RectangleF(0.5, $haut, ($S.Width - 1.5), ($bas - $haut))) 8
    $p = New-Object Drawing.SolidBrush($fondCarte); $G.FillPath($p, $ch); $p.Dispose()
    $c = New-Object Drawing.Pen($couleurTrait); $G.DrawPath($c, $ch)
    if ($forme -notmatch 'dernier') { $G.DrawLine($c, 12, ($S.Height - 1), ($S.Width - 12), ($S.Height - 1)) }
    $c.Dispose(); $ch.Dispose()
}

function Finir-ListeControles {
    # Après la mise en page : chaque ligne apprend si elle ouvre ou ferme sa
    # carte (première ou dernière de son groupe).
    param($Liste)
    $ordre = @($Liste.Controls | Sort-Object Top)
    for ($i = 0; $i -lt $ordre.Count; $i++) {
        $c = $ordre[$i]
        if ($c.Name -ne 'ligne') { continue }
        $avant = if ($i -gt 0) { $ordre[$i - 1] } else { $null }
        $apres = if ($i -lt $ordre.Count - 1) { $ordre[$i + 1] } else { $null }
        $forme = @()
        if (-not $avant -or $avant.Name -ne 'ligne') { $forme += 'premier' }
        if (-not $apres -or $apres.Name -ne 'ligne') { $forme += 'dernier' }
        $c.AccessibleDescription = $forme -join ' '
        $c.Invalidate()
    }
}

function Ajouter-Controle {
    # Une ligne. $Action : ce que fait son bouton ($Bouton : son texte) ; elle
    # reçoit le bouton, qui porte $Donnee dans son Tag.
    param($Liste, [string] $Nom, [string] $Etat, [string] $Detail, [string] $Bouton, [scriptblock] $Action, [object] $Donnee)
    # Hauteur selon le texte, mesuré à la largeur disponible : une
    # explication longue s'affiche en entier au lieu d'être coupée.
    $reserve = if ($Bouton) { 150 } else { 16 }
    $largeur = [Math]::Max(200, $Liste.ClientSize.Width - 48 - $reserve)
    $hTexte = [Windows.Forms.TextRenderer]::MeasureText($Detail, $policeDetail, (New-Object Drawing.Size($largeur, 2000)),
        [Windows.Forms.TextFormatFlags]'WordBreak').Height
    $haut = [Math]::Max(52, 34 + $hTexte)
    $ligne = Nouvelle-LigneCarte $Liste $haut
    $ligne.Tag = $Etat
    $ligne.Add_Paint({
        param($s, $e)
        Dessiner-Carte $s $e.Graphics
        Dessiner-Pastille $e.Graphics 26 ([int]($s.Height / 2)) $s.Tag
    })
    $titre = Etiquette $ligne $Nom 48 7 ($ligne.Width - 48 - $reserve) 20 -Gras
    $titre.Anchor = 'Top, Left, Right'; $titre.AutoEllipsis = $true
    $detailEtiq = Etiquette $ligne $Detail 48 27 ($ligne.Width - 48 - $reserve) ($haut - 30)
    $detailEtiq.Font = $policeDetail
    $detailEtiq.ForeColor = $texteGris
    $detailEtiq.Anchor = 'Top, Left, Right'; $detailEtiq.AutoEllipsis = $true
    if ($Bouton) {
        $b = Bouton $ligne $Bouton ($ligne.Width - 136) ([int](($haut - 32) / 2)) 120 32
        $b.Anchor = 'Top, Right'
        $b.Tag = $Donnee
        if ($Action) { $b.Add_Click($Action) }
    }
    $ligne.Dock = 'Top'
    $Liste.Controls.Add($ligne)
    $ligne.BringToFront()
    return $ligne
}

function Nouveau-Cadre {
    # Cadre de section : un titre discret au-dessus d'une carte arrondie. Les
    # cadres de Windows (GroupBox) laissaient des traits sur le fond sombre
    # quand la fenêtre changeait de taille : ils n'effacent pas tout leur
    # fond. Renvoie l'ensemble (Cadre, à montrer ou cacher) et la carte
    # (Contenu, où poser les contrôles).
    param($Parent, [string] $Titre, [int] $X, [int] $Y, [int] $L, [int] $H, [Drawing.Color] $Fond = $fondCarte)
    $cadre = New-Object Windows.Forms.Panel
    $cadre.Location = Point $X $Y; $cadre.Size = Taille $L $H
    $haut = 0
    if ($Titre) {
        $t = Etiquette $cadre $Titre 2 0 ($L - 4) 22
        $t.ForeColor = $texteGris
        $t.Anchor = 'Top, Left, Right'
        $haut = 26
    }
    $carte = New-Object Windows.Forms.Panel
    $carte.Location = Point 0 $haut; $carte.Size = Taille $L ($H - $haut)
    $carte.BackColor = $Fond
    $carte.Anchor = 'Top, Bottom, Left, Right'
    Double-Tampon $carte
    $carte.Add_Resize({ param($s) $s.Invalidate() })
    $carte.Add_Paint({
        param($s, $e)
        $g = $e.Graphics
        $g.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $g.Clear($s.Parent.BackColor)
        $ch = Chemin-Arrondi (New-Object Drawing.RectangleF(0.5, 0.5, ($s.Width - 1.5), ($s.Height - 1.5))) 8
        $p = New-Object Drawing.SolidBrush($s.BackColor); $g.FillPath($p, $ch); $p.Dispose()
        $c = New-Object Drawing.Pen($couleurTrait); $g.DrawPath($c, $ch); $c.Dispose(); $ch.Dispose()
    })
    $cadre.Controls.Add($carte)
    $Parent.Controls.Add($cadre)
    return [pscustomobject]@{ Cadre = $cadre; Contenu = $carte }
}

function Ajouter-Valeur {
    # Une ligne « clé : valeur » (récapitulatif).
    param($Liste, [string] $Cle, [string] $Valeur)
    $ligne = Nouvelle-LigneCarte $Liste 34
    $ligne.Add_Paint({ param($s, $e) Dessiner-Carte $s $e.Graphics })
    $c = Etiquette $ligne $Cle 16 7 210 20
    $c.ForeColor = $texteGris
    $v = Etiquette $ligne $Valeur 230 7 ($ligne.Width - 246) 20 -Gras
    $v.Anchor = 'Top, Left, Right'; $v.AutoEllipsis = $true
    $ligne.Dock = 'Top'
    $Liste.Controls.Add($ligne)
    $ligne.BringToFront()
}

# ------------------------------------------------------ choix des unités

function Nouveau-ChoixUnites {
    # Crée, dans $Parent, le choix des unités à EXCLURE : unité de départ,
    # arbre à cocher, aperçu des regroupements et bilan en direct. Les
    # contrôles sont rangés dans $script:uni. S'appuie sur $script:etat
    # (Domaine, Postes, Unites, Base).
    param($Parent, [int] $Y)
    $u = @{}
    Etiquette $Parent 'Unité de départ : tout ce qu''elle contient est mesuré, sauf les unités cochées.' 24 $Y 700 22 -Gras | Out-Null
    $u.Base = Champ $Parent 24 ($Y + 24) 560
    $u.Recharger = Bouton $Parent 'Recharger' 596 ($Y + 22) 138 30
    $u.Moi = Etiquette $Parent '' 24 ($Y + 54) 710 18 -Discret
    $u.Arbre = New-Object Windows.Forms.TreeView
    $u.Arbre.CheckBoxes = $true; $u.Arbre.HideSelection = $false; $u.Arbre.ShowNodeToolTips = $true
    $u.Arbre.Location = Point 24 ($Y + 76); $u.Arbre.Size = Taille 370 380
    $Parent.Controls.Add($u.Arbre)
    # Les regroupements que la règle propose : l'installateur décoche ceux qui
    # réunissent à tort deux salles, et leurs unités gardent leur nom. La
    # règle ne fait que proposer.
    $u.TitreGroupes = Etiquette $Parent 'Regroupements proposés : décochez ceux qui sont faux' 402 ($Y + 76) 332 20 -Discret
    $u.Groupes = New-Object Windows.Forms.TreeView
    $u.Groupes.CheckBoxes = $true; $u.Groupes.ShowNodeToolTips = $true
    $u.Groupes.Location = Point 402 ($Y + 98); $u.Groupes.Size = Taille 332 358
    $Parent.Controls.Add($u.Groupes)
    $u.Bilan = Etiquette $Parent '' 24 ($Y + 462) 710 24
    $u.Bilan.Font = New-Object Drawing.Font('Segoe UI', 11, [Drawing.FontStyle]::Bold)
    $u.Regrouper = Case $Parent 'Regrouper les unités d''une même salle séparées par modèle de PC (version de Windows, modèle, année...)' 24 ($Y + 488) 710 $true
    $u.Base.Anchor = 'Top, Left, Right'
    $script:uni = $u
    $script:cochees = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    # Unités dont le regroupement est refusé, par leur nom.
    $script:intactes = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)

    $u.Arbre.Add_AfterCheck({
        param($s, $e)
        try {
            if ($e.Node.Tag) {
                if ($e.Node.Checked) { [void]$script:cochees.Add($e.Node.Tag.Dn) } else { [void]$script:cochees.Remove($e.Node.Tag.Dn) }
            }
            # Action "Unknown" : case cochée par le code, pas par la souris.
            if ($e.Action -ne [Windows.Forms.TreeViewAction]::Unknown) {
                Cocher-Enfants $e.Node $e.Node.Checked
                Maj-BilanUnites
            }
        } catch { Erreur $_ }
    })
    $u.Regrouper.Add_CheckedChanged({ try { Maj-BilanUnites } catch { Erreur $_ } })
    $u.Groupes.Add_AfterCheck({
        param($s, $e)
        try {
            # Action "Unknown" : case cochée par le code, pas par la souris.
            if ($e.Action -ne [Windows.Forms.TreeViewAction]::Unknown) { Basculer-Groupe $e.Node }
        } catch { Erreur $_ }
    })
    $u.Recharger.Add_Click({
        try {
            $script:uni.Recharger.FindForm().Cursor = 'WaitCursor'
            $base = $script:uni.Base.Text.Trim()
            $dom = $script:etat.Domaine.Domaine.DistinguishedName
            try { $base = if ($base -ieq $dom) { $dom } else { (Get-ADOrganizationalUnit -Identity $base).DistinguishedName } }
            catch { throw "Unité introuvable dans l'annuaire : $base" }
            $script:uni.Base.Text = $base
            Charger-Unites $base $null
        } catch { Erreur $_ } finally { $script:uni.Recharger.FindForm().Cursor = 'Default' }
    })
}

function Cocher-Enfants {
    param($Noeud, [bool] $Etat)
    foreach ($e in $Noeud.Nodes) { $e.Checked = $Etat; Cocher-Enfants $e $Etat }
}

function Maj-BilanUnites {
    # -SansGroupes : seulement le bilan, après une case de regroupement ; la
    # liste des regroupements, elle, est déjà à jour.
    param([switch] $SansGroupes)
    $unites = $script:etat.Unites
    if (-not $unites) { return }
    $excl = @($unites | Where-Object { $script:cochees.Contains($_.Dn) } | ForEach-Object { $_.Nom })
    $c = Get-ChoixUnites
    $b = $c.Bilan
    $texte = '{0} salles, {1} postes mesurés ; {2} unité(s) exclue(s)' -f $b.Salles, $b.Postes, $excl.Count
    if ($c.Regrouper -and $c.Intactes.Count) { $texte += ' ; {0} laissée(s) à part' -f $c.Intactes.Count }
    $script:uni.Bilan.Text = $texte
    $script:uni.Bilan.ForeColor = if ($b.Salles) { $texteBandeau } else { $rouge }
    if (-not $SansGroupes) { Maj-Groupes $unites $excl $script:uni.Regrouper.Checked }
}

function Basculer-Groupe {
    # Case d'un regroupement, ou d'une de ses unités, qui vaut pour tout le
    # regroupement : décochée, ses unités gardent leur nom.
    param($Noeud)
    $groupe = if ($Noeud.Parent) { $Noeud.Parent } else { $Noeud }
    if (-not $groupe.Tag) { $Noeud.Checked = $false; return }
    $accepte = $Noeud.Checked
    foreach ($m in $groupe.Tag.Membres) {
        if ($accepte) { [void]$script:intactes.Remove($m.Nom) } else { [void]$script:intactes.Add($m.Nom) }
    }
    Marquer-Groupe $groupe $accepte
    Maj-BilanUnites -SansGroupes
}

function Marquer-Groupe {
    # Un regroupement et ses unités, cochés ensemble ; refusé, il passe en gris.
    param($Groupe, [bool] $Accepte)
    $couleur = if ($Accepte) { $texteClair } else { $texteDiscret }
    $Groupe.Checked = $Accepte; $Groupe.ForeColor = $couleur
    foreach ($n in $Groupe.Nodes) { $n.Checked = $Accepte; $n.ForeColor = $couleur }
}

function Maj-Groupes {
    # Tous les regroupements que la règle propose, acceptés ou non : un
    # regroupement refusé reste affiché, décoché, pour pouvoir le reprendre.
    param([object[]] $Unites, [string[]] $Exclusions, [bool] $Regrouper)
    $g = $script:uni.Groupes
    $haut = if ($g.TopNode) { $g.TopNode.Text } else { $null }
    $g.BeginUpdate()
    try {
        $g.Nodes.Clear()
        $g.Enabled = $Regrouper
        $proposes = @((Get-Bilan $Unites $Exclusions $true).Groupes)
        foreach ($p in $proposes) {
            $n = New-Object Windows.Forms.TreeNode(('{0}   ({1} poste{2})' -f $p.Salle, $p.Postes, $(if ($p.Postes -gt 1) { 's' } else { '' })))
            $n.Tag = $p
            $n.ToolTipText = 'Décocher : ses unités gardent leur nom et comptent comme des salles distinctes.'
            foreach ($m in $p.Membres) { [void]$n.Nodes.Add(('{0}   ({1})' -f $m.Nom, $m.Postes)) }
            Marquer-Groupe $n (-not ($p.Membres | Where-Object { $script:intactes.Contains($_.Nom) }))
            [void]$g.Nodes.Add($n)
        }
        if (-not $proposes) { [void]$g.Nodes.Add('(aucun regroupement proposé)'); $g.Enabled = $false }
        $g.ExpandAll()
        # La liste reste où elle était quand elle est refaite.
        $retour = if ($haut) { @($g.Nodes | ForEach-Object { $_; $_.Nodes } | Where-Object { $_.Text -eq $haut })[0] }
        if ($retour) { $g.TopNode = $retour } elseif ($g.Nodes.Count) { $g.TopNode = $g.Nodes[0] }
    } finally { $g.EndUpdate() }
}

function Charger-Unites {
    # Remplit l'arbre pour l'unité de départ $Base. $Precedent : les règles
    # enregistrées (salles.json), reprises si la base est la même.
    param([string] $Base, $Precedent)
    $inv = Get-Unites $Base $script:etat.Postes
    $unites = $inv.Unites
    $script:etat.Unites = $unites
    $script:etat.Base = $Base
    $script:cochees.Clear()
    $script:intactes.Clear()
    if ($Precedent -and $Precedent.BaseDN -ieq $Base) {
        foreach ($i in @($Precedent.Intactes | Where-Object { $_ })) { [void]$script:intactes.Add("$i") }
    }
    $initiales = if ($Precedent -and $Precedent.BaseDN -ieq $Base) { @($Precedent.Exclusions) }
                 else { Get-ExclusionsProposees $unites $script:etat.Domaine.UniteMoi }
    foreach ($u in $unites) { if ($initiales | Where-Object { $_ -ieq $u.Nom }) { [void]$script:cochees.Add($u.Dn) } }
    if ($Precedent -and $null -ne $Precedent.Regrouper) { $script:uni.Regrouper.Checked = [bool]$Precedent.Regrouper }
    $script:uni.Moi.Text = "Cette machine est rangée dans : $($script:etat.Domaine.UniteMoi)"
    if ($inv.HorsUnite) { $script:uni.Moi.Text += ("   {0} poste(s) hors de toute unité : jamais mesurés." -f $inv.HorsUnite) }

    $arbre = $script:uni.Arbre
    $arbre.BeginUpdate()
    $arbre.Nodes.Clear()
    $noeuds = @{}
    $racine = New-Object Windows.Forms.TreeNode((Get-NomCourt $Base))
    [void]$arbre.Nodes.Add($racine)
    $noeuds[$Base.ToLower()] = $racine
    foreach ($u in $unites) {
        if ($u.Dn -ieq $Base) {
            # Les postes posés directement dans l'unité de départ ont leur
            # propre case : cocher la racine exclurait tout.
            $n = New-Object Windows.Forms.TreeNode(('(postes posés directement dans {0})' -f $u.Nom))
            [void]$racine.Nodes.Add($n)
            $libelle = $n.Text
        } else {
            $chemin = @()
            $dn = $u.Dn
            while ($dn -and -not $noeuds.ContainsKey($dn.ToLower())) { $chemin = , $dn + $chemin; $dn = Get-Parent $dn }
            $parent = if ($dn) { $noeuds[$dn.ToLower()] } else { $racine }
            foreach ($d in $chemin) {
                $n = New-Object Windows.Forms.TreeNode((Get-NomCourt $d))
                [void]$parent.Nodes.Add($n)
                $noeuds[$d.ToLower()] = $n
                $parent = $n
            }
            $n = $noeuds[$u.Dn.ToLower()]
            $libelle = $u.Nom
        }
        $n.Text = '{0}   ({1} poste{2})' -f $libelle, $u.Postes, $(if ($u.Postes -gt 1) { 's' } else { '' })
        $n.Tag = $u
        $n.Checked = $script:cochees.Contains($u.Dn)
        $n.ToolTipText = ($u.Noms | Select-Object -First 12) -join ', '
    }
    $arbre.Sort()
    $arbre.ExpandAll()
    $arbre.EndUpdate()
    if ($arbre.Nodes.Count) { $arbre.Nodes[0].EnsureVisible() }
    Maj-BilanUnites
}

function Get-ChoixUnites {
    $unites = $script:etat.Unites
    $excl = @($unites | Where-Object { $script:cochees.Contains($_.Dn) } | ForEach-Object { $_.Nom } | Sort-Object -Unique)
    $regrouper = $script:uni.Regrouper.Checked
    # Seules comptent les unités d'un regroupement encore proposé : le nom
    # d'une unité disparue ou exclue depuis ne sert plus à rien.
    $proposes = @((Get-Bilan $unites $excl $true).Groupes)
    $intactes = @($proposes | ForEach-Object { $_.Membres } | Where-Object { $script:intactes.Contains($_.Nom) } |
                  ForEach-Object { $_.Nom } | Sort-Object -Unique)
    $b = Get-Bilan $unites $excl $regrouper $intactes
    return [pscustomobject]@{ Base = $script:etat.Base; Exclusions = $excl; Regrouper = $regrouper; Intactes = $intactes; Bilan = $b }
}

function Valider-ChoixUnites {
    # Contrôles communs avant d'enregistrer un choix : au moins une salle,
    # confirmation si l'unité de départ est la racine du domaine.
    $c = Get-ChoixUnites
    if (-not $c.Bilan.Salles) { [void][Windows.Forms.MessageBox]::Show('Aucune salle ne serait mesurée.', 'Chronos', 'OK', 'Warning'); return $null }
    if ($c.Base -ieq $script:etat.Domaine.Domaine.DistinguishedName) {
        $r = [Windows.Forms.MessageBox]::Show("L'unité de départ est la RACINE du domaine : la GPO des postes s'appliquerait aussi aux contrôleurs et aux serveurs. Continuer quand même ?", 'Chronos', 'YesNo', 'Warning')
        if ($r -ne 'Yes') { return $null }
    }
    Journal ("unites : base {0} ; {1} salles, {2} postes ; exclues : {3} ; regroupement {4}" -f $c.Base, $c.Bilan.Salles, $c.Bilan.Postes,
             $(if ($c.Exclusions) { $c.Exclusions -join ', ' } else { 'aucune' }), $c.Regrouper)
    foreach ($r in $c.Bilan.Regroupements) { Journal "unites : $r" }
    if ($c.Regrouper -and $c.Intactes.Count) { Journal ("unites laissees a part (regroupement refuse) : {0}" -f ($c.Intactes -join ', ')) }
    return $c
}

# ------------------------------------------------------- travail en arrière-plan

$script:minuterie = New-Object Windows.Forms.Timer
$script:minuterie.Interval = 400
$script:enCours = $false
$script:travail = $null

function Lancer-Travail {
    # Lance l'exécutant en arrière-plan et affiche sa sortie dans $Journal
    # (zone de texte) ; les lignes "## " vont dans $Statut. $Fin reçoit le
    # code de sortie.
    param([string] $Action, [hashtable] $Parametres, $Journal, $Statut, [scriptblock] $Fin)
    if ($script:enCours -or $script:travail) { throw 'Une action est déjà en cours ou reste à surveiller.' }
    # Paramètres et journal dans un dossier protégé : l'exécutant, élevé, lit
    # ces paramètres. Dans le dossier temporaire de l'utilisateur, un programme
    # sans élévation pourrait les changer entre-temps.
    $dossier = New-DossierProtege
    $racine = Join-Path $dossier ('chronos-{0}' -f $Action)
    $fParams = "$racine.json"
    $fSortie = "$racine.txt"
    $sansBom = New-Object Text.UTF8Encoding $false
    [IO.File]::WriteAllText($fParams, ($Parametres | ConvertTo-Json -Depth 5), $sansBom)
    [IO.File]::WriteAllText($fSortie, '', $sansBom)
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -Action {1} -Parametres "{2}" -Sortie "{3}"' -f $executant, $Action, $fParams, $fSortie
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    # Entrée fermée : si un script appelé posait malgré tout une question,
    # il lirait une réponse vide au lieu d'attendre indéfiniment.
    $psi.RedirectStandardInput = $true
    $proc = [Diagnostics.Process]::Start($psi)
    $proc.StandardInput.Close()
    Journal "--- debut : $Action"
    $script:travail = @{ Process = $proc; Sortie = $fSortie; Dossier = $dossier; Position = [int64]0; Journal = $Journal; Statut = $Statut; Fin = $Fin; Reste = ''
                         Debut = Get-Date; Etape = 'En cours'; Secondes = -1 }
    $script:enCours = $true
    $Statut.Text = 'En cours…'
    if (Get-Command Maj-Boutons -ErrorAction SilentlyContinue) { Maj-Boutons }
    $script:minuterie.Start()
}

function Afficher-Ligne {
    param([string] $Ligne)
    $t = $script:travail
    Journal $Ligne
    if ($Ligne.StartsWith('## ')) { $t.Etape = $Ligne.Substring(3); $t.Secondes = -1; Maj-Duree $t; return }
    $t.Journal.AppendText($Ligne + "`r`n")
}

function Maj-Duree {
    # L'étape en cours et le temps écoulé depuis le début : une opération
    # longue (téléchargement par Windows Update) montre ainsi qu'elle avance.
    param($T)
    $s = [int]((Get-Date) - $T.Debut).TotalSeconds
    if ($s -eq $T.Secondes) { return }
    $T.Secondes = $s
    $duree = if ($s -ge 60) { '{0} min {1:00} s' -f [Math]::Floor($s / 60), ($s % 60) } else { "$s s" }
    $T.Statut.Text = '{0}   ·   depuis {1}' -f $T.Etape, $duree
}

function Lire-Sortie {
    $t = $script:travail
    $flux = New-Object IO.FileStream($t.Sortie, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    try {
        [void]$flux.Seek($t.Position, [IO.SeekOrigin]::Begin)
        $octets = New-Object byte[] ($flux.Length - $t.Position)
        $lus = $flux.Read($octets, 0, $octets.Length)
        $t.Position += $lus
    } finally { $flux.Close() }
    if (-not $lus) { return }
    $texte = $t.Reste + [Text.Encoding]::UTF8.GetString($octets, 0, $lus)
    $lignes = $texte -split "`n"
    $t.Reste = $lignes[-1]
    if ($lignes.Count -gt 1) { foreach ($l in $lignes[0..($lignes.Count - 2)]) { Afficher-Ligne $l.TrimEnd("`r") } }
}

function Terminer-Travail {
    # Appelé seulement après fin et code de sortie confirmés. Libérer l'état
    # avant le callback, qui peut lui-même lancer l'action suivante.
    param($T, [int] $Code, [bool] $JournalLisible)
    $script:minuterie.Stop()
    $script:travail = $null
    $script:enCours = $false
    try {
        Journal "--- fin (code $Code)"
        if ($JournalLisible) {
            try {
                $dossier = [IO.Path]::GetFullPath($T.Dossier)
                $racines = @($env:TEMP, $env:ProgramData) | Where-Object { $_ } |
                    ForEach-Object { [IO.Path]::GetFullPath($_).TrimEnd('\') + '\' }
                $dedans = @($racines | Where-Object {
                    $dossier.StartsWith($_, [StringComparison]::OrdinalIgnoreCase)
                }).Count -gt 0
                if (-not $dedans -or (Split-Path -Leaf $dossier) -cnotmatch '\AChronos-travail-[0-9a-f]{32}\z') {
                    throw 'Dossier de travail non reconnu : conservé.'
                }
                Remove-Item -LiteralPath $dossier -Recurse -Force -ErrorAction Stop
            } catch { Journal "Nettoyage du dossier de travail impossible : dossier conservé." }
        }
        & $T.Fin $Code
    } catch { Erreur $_ }
    finally {
        try { $T.Process.Dispose() } catch { }
        if (Get-Command Maj-Boutons -ErrorAction SilentlyContinue) { Maj-Boutons }
    }
    if (-not $JournalLisible) {
        Erreur "L'action est terminée (code $Code), mais son compte rendu est illisible. Le dossier de travail a été conservé pour diagnostic."
    }
}

function Suivre-Travail {
    $t = $script:travail
    if (-not $t) { $script:minuterie.Stop(); return }
    try {
        $fini = $t.Process.HasExited
        if ($fini -isnot [bool]) { throw 'Etat du processus inaccessible.' }
    }
    catch {
        $t.Statut.Text = 'État du processus indisponible ; surveillance maintenue.'
        return
    }
    $lisible = $true
    try {
        Lire-Sortie
        if ($fini) {
            Lire-Sortie
            if ($t.Reste) { Afficher-Ligne $t.Reste; $t.Reste = '' }
        }
    } catch { $lisible = $false }
    if (-not $fini) {
        if (-not $lisible) { $t.Statut.Text = 'Compte rendu indisponible ; action toujours en cours.' }
        else {
            try { Maj-Duree $t }
            catch { $t.Statut.Text = 'Affichage indisponible ; action toujours surveillée.' }
        }
        return
    }
    try {
        $code = $t.Process.ExitCode
        if ($code -isnot [int]) { throw 'Code de sortie inaccessible.' }
    }
    catch {
        $t.Statut.Text = 'Action terminée, code de sortie indisponible ; surveillance maintenue.'
        return
    }
    Terminer-Travail $t $code $lisible
}

$script:minuterie.Add_Tick({ Suivre-Travail })
