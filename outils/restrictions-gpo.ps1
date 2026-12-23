# Strategies de groupe qui empechent la mesure sur les postes.
#
# Le battement part de lanceur.vbs (wscript.exe), qui demarre powershell.exe.
# La strategie "Ne pas executer les applications Windows specifiees"
# (DisallowRun) interdit ce lancement : le poste n'envoie rien et sa salle
# parait vide, a 0 %. Une salle entiere peut etre concernee.
#
# Non vus ici : AppLocker, restrictions logicielles et liste des seules
# applications autorisees. Aucun effet au chargement.

$ProgrammesDuBattement = @('powershell.exe', 'wscript.exe')

function Get-ProgrammesInterdits {
    # Regle pure : parmi les programmes voulus, ceux que la liste interdit.
    param($Active, [object[]] $Liste = @(), [string[]] $Programmes = $ProgrammesDuBattement)
    if ($Active -ne 1) { return }
    $interdits = @($Liste | ForEach-Object { "$_".Trim() })
    $Programmes | Where-Object { $interdits -contains $_ }
}

function Get-LiensActifs {
    # Regle pure : les unites ou la GPO est liee et active, d'apres son rapport XML.
    param([xml] $Rapport)
    $Rapport.GPO.LinksTo | Where-Object { $_ -and $_.Enabled -eq 'true' } | ForEach-Object { $_.SOMPath }
}

function Get-GposQuiBloquent {
    # Toutes les GPO LIEES du domaine, cote postes comme cote comptes : une
    # restriction posee sur les comptes des eleves les rend invisibles partout.
    # Le filtrage de securite n'est pas evalue. Lecture seule.
    param([string[]] $Programmes = $ProgrammesDuBattement)
    $cle = 'HKCU\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer'
    foreach ($gpo in (Get-GPO -All -ErrorAction Stop)) {
        if ("$($gpo.GpoStatus)" -in 'UserSettingsDisabled', 'AllSettingsDisabled') { continue }
        # Une GPO sans ce reglage fait echouer la lecture : c'est le cas normal.
        try { $active = (Get-GPRegistryValue -Guid $gpo.Id -Key $cle -ValueName 'DisallowRun' -ErrorAction Stop).Value }
        catch { continue }
        if ($active -ne 1) { continue }
        # La strategie est active : un echec a partir d'ici doit remonter.
        $liste = @(Get-GPRegistryValue -Guid $gpo.Id -Key "$cle\DisallowRun" -ErrorAction Stop | ForEach-Object { $_.Value })
        $interdits = @(Get-ProgrammesInterdits $active $liste $Programmes)
        if (-not $interdits) { continue }
        $liens = @(Get-LiensActifs (Get-GPOReport -Guid $gpo.Id -ReportType Xml -ErrorAction Stop))
        if (-not $liens) { continue }
        [pscustomobject]@{ Gpo = $gpo.DisplayName; Programmes = $interdits; Liens = $liens }
    }
}
