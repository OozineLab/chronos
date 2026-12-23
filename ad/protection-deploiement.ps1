#Requires -Version 5.1
# Lecture seule. Les deux points d'entree verifient le domaine avant toute
# ecriture ; le script GPO seul et le retrait des postes reutilisent ce controle.

function Get-EmpreinteScriptPoste([string] $Texte, [string] $Nom) {
    $texteNormal = $Texte.Replace("`r`n", "`n")
    if ($Nom -eq 'heartbeat.ps1') {
        $texteNormal = $texteNormal -creplace "(?m)^(    Heartbeat d'occupation de salle - site )[^\n]+$", '$1<SITE>'
        $texteNormal = $texteNormal -creplace '(?m)^(\$(?:Url|Token)\s*=\s*)''[^''\r\n]*''', '$1''<VALEUR>'''
    } elseif ($Nom -eq 'lanceur.vbs') {
        $texteNormal = $texteNormal -creplace '(?m)^chemin = "\\\\[^\\\r\n"]+\\NETLOGON\\occupation\\heartbeat\.ps1"$', 'chemin = "<CHEMIN>"'
    } else { throw 'Nom de script de poste inconnu.' }
    $sha = [Security.Cryptography.SHA256]::Create()
    try { [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($texteNormal))).Replace('-', '') }
    finally { $sha.Dispose() }
}

function Assert-ElementDeploiement($Element, [bool] $Dossier) {
    if ($null -eq $Element -or [bool]$Element.PSIsContainer -ne $Dossier -or
        ($Element.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Type de fichier ou lien inattendu dans le deploiement Chronos. Aucune ecriture.'
    }
}

function Assert-ScriptPosteChronos($Element, [string] $RacineSources, [string] $Domaine) {
    Assert-ElementDeploiement $Element $false
    $nom = $Element.Name
    if ($nom -notin 'heartbeat.ps1', 'lanceur.vbs') { throw 'Fichier etranger dans NETLOGON\occupation.' }
    $texte = [IO.File]::ReadAllText($Element.FullName)
    if ($nom -eq 'lanceur.vbs') {
        $chemin = "\\$Domaine\NETLOGON\occupation\heartbeat.ps1"
        if ($texte -notmatch ('(?m)^chemin = "' + [regex]::Escape($chemin) + '"\r?$')) {
            throw 'Le lanceur NETLOGON ne designe pas le battement de ce domaine.'
        }
    }
    # Empreintes du code livre par les versions anterieures,
    # apres neutralisation des seules valeurs personnalisees.
    # Les futurs paquets reconnaissent aussi leur propre version.
    $connues = if ($nom -eq 'heartbeat.ps1') {
        'AF5165457879828F7A0065AD54FF1C14A4EBF8018568B4B8C28CFA7DC10B0285'
        'A108BC3ED71905E8D84E83D16B93C3120B59E163DD30A3EC1D78970CDBFD0D5E'
        'B0C441E12351B8AFEA88C3CA414E3C53DC47F7AA3FED5605CD7B6448268FE7E2'
        '63B43E42FC4C337B7BA37556A3369664A113F01276A8574E615CB732BE108F2B'
    } else {
        'EF7A12F98A84BD0AF7319F36E9637B34EC70B08ABFE6A255B159CFA644B8CEEB'
    }
    $source = [IO.File]::ReadAllText((Join-Path $RacineSources "poste\$nom"))
    $connues = @($connues) + @(Get-EmpreinteScriptPoste $source $nom)
    if ((Get-EmpreinteScriptPoste $texte $nom) -notin $connues) {
        throw "Script NETLOGON $nom non reconnu. Aucune ecriture : verifier la version existante et sauvegarder avant intervention manuelle."
    }
}

function Get-GpoChronosControlee($Gpo, $Domaine, [string] $Unc) {
    if ($Gpo.Description -cne 'Occupation des salles : heartbeat en contexte utilisateur. Projet Chronos.') {
        throw 'GPO homonyme non reconnue (description). Aucune ecriture.'
    }
    $id = '{' + $Gpo.Id.ToString().ToUpperInvariant() + '}'
    $pdc = $Domaine.PDCEmulator
    $racine = "\\$pdc\SYSVOL\$($Domaine.DNSRoot)\Policies\$id"
    $racineObjet = Get-Item -LiteralPath $racine -Force -ErrorAction Stop
    Assert-ElementDeploiement $racineObjet $true
    $racine = $racineObjet.FullName
    # Une GPO dediee ne contient que son GPT.INI, sa preference utilisateur et
    # GPO.cmt, ou Windows range le commentaire pose par New-GPO -Comment.
    # Refus des fichiers ou repertoires etrangers (y compris les liens).
    $arbre = @{
        '' = @('GPT.INI', 'GPO.cmt', 'Machine', 'User')
        'Machine' = @()
        'User' = @('Preferences')
        'User\Preferences' = @('ScheduledTasks')
        'User\Preferences\ScheduledTasks' = @('ScheduledTasks.xml')
    }
    $presents = @{ '' = $true }
    foreach ($relatif in @('', 'Machine', 'User', 'User\Preferences', 'User\Preferences\ScheduledTasks')) {
        if (-not $presents.ContainsKey($relatif)) { continue }
        $chemin = if ($relatif) { Join-Path $racine $relatif } else { $racine }
        foreach ($element in @(Get-ChildItem -LiteralPath $chemin -Force -ErrorAction Stop)) {
            if ($element.Name -notin $arbre[$relatif]) { throw 'GPO non dediee : element etranger dans SYSVOL. Aucune ecriture.' }
            Assert-ElementDeploiement $element ($element.Name -notin 'GPT.INI', 'GPO.cmt', 'ScheduledTasks.xml')
            $nom = if ($relatif) { "$relatif\$($element.Name)" } else { $element.Name }
            $presents[$nom] = $true
        }
    }
    $objet = Get-ADObject -Server $pdc -Identity "CN=$id,CN=Policies,CN=System,$($Domaine.DistinguishedName)" -Properties gPCUserExtensionNames,gPCMachineExtensionNames,versionNumber -ErrorAction Stop
    if (-not $objet -or $null -eq $objet.versionNumber) { throw 'Version AD illisible. Aucune ecriture.' }
    $extensions = '[{00000000-0000-0000-0000-000000000000}{CAB54552-DEEA-4691-817E-ED4A4D1AFC72}][{AADCED64-746C-4633-A97C-D61349046527}{CAB54552-DEEA-4691-817E-ED4A4D1AFC72}]'
    # Un GPT.INI absent ou desaligne est un etat a reparer avant de reecrire.
    $versions = @(Get-Content -LiteralPath (Join-Path $racine 'GPT.INI') -ErrorAction Stop | Where-Object { $_ -match '^Version=\d+$' })
    if ($versions.Count -ne 1 -or [long]($versions[0].Substring(8)) -ne [long]$objet.versionNumber) {
        throw 'Versions de GPO incoherentes (AD/SYSVOL). Aucune ecriture.'
    }
    # Reprise d'une creation interrompue juste apres New-GPO : la description
    # Chronos, l'arbre vide et la version zero doivent tous etre concordants.
    if (-not $presents.ContainsKey('User\Preferences\ScheduledTasks\ScheduledTasks.xml') -and
        [long]$objet.versionNumber -eq 0 -and -not $objet.gPCUserExtensionNames -and -not $objet.gPCMachineExtensionNames) {
        return $Gpo
    }
    if ($objet.gPCUserExtensionNames -ine $extensions -or $objet.gPCMachineExtensionNames) {
        throw 'GPO non dediee : extensions AD differentes de Chronos. Aucune ecriture.'
    }
    $xmlTaches = Join-Path $racine 'User\Preferences\ScheduledTasks\ScheduledTasks.xml'
    $reglages = New-Object Xml.XmlReaderSettings
    $reglages.DtdProcessing = [Xml.DtdProcessing]::Prohibit
    $reglages.XmlResolver = $null
    $lecteur = [Xml.XmlReader]::Create($xmlTaches, $reglages)
    try {
        $xml = New-Object Xml.XmlDocument
        $xml.XmlResolver = $null
        $xml.Load($lecteur)
    } finally { $lecteur.Dispose() }
    $taches = @($xml.SelectNodes('/ScheduledTasks/*'))
    $tache = $taches | Select-Object -First 1
    if ($taches.Count -ne 1 -or $tache.LocalName -cne 'TaskV2' -or
        $tache.GetAttribute('name') -cne 'OccupationHeartbeat' -or
        @($tache.SelectNodes('*')).Count -ne 1 -or
        $tache.Properties.name -cne 'OccupationHeartbeat' -or
        $tache.Properties.action -notin 'R', 'D' -or
        $tache.Properties.Task.RegistrationInfo.Author -cne 'Projet Chronos' -or
        @($tache.SelectNodes('Properties/Task/Actions/*')).Count -ne 1 -or
        $tache.Properties.Task.Actions.Exec.Command -ine 'wscript.exe' -or
        $tache.Properties.Task.Actions.Exec.Arguments -ine ('"' + $Unc + '"')) {
        throw 'GPO non reconnue : preference Chronos unique attendue. Aucune ecriture.'
    }
    return $Gpo
}

function Get-DeploiementChronosControle($Domaine, [string] $Nom, [string] $RacineSources) {
    $pdc = $Domaine.PDCEmulator
    $unc = "\\$($Domaine.DNSRoot)\NETLOGON\occupation\lanceur.vbs"
    # La liste complete permet de distinguer l'absence d'une erreur de lecture.
    $gpos = @(Get-GPO -All -Server $pdc -ErrorAction Stop | Where-Object { $_.DisplayName -ieq $Nom })
    if ($gpos.Count -gt 1) { throw 'Plusieurs GPO homonymes. Aucune ecriture.' }
    $gpo = if ($gpos.Count -eq 1) { Get-GpoChronosControlee $gpos[0] $Domaine $unc }
    # Lire le partage parent, jamais interpreter une erreur d'acces comme une
    # absence du dossier. Les fichiers d'une ancienne version sont reconnus
    # meme apres le retrait de sa GPO.
    $partage = "\\$pdc\NETLOGON"
    $dossiers = @(Get-ChildItem -LiteralPath $partage -Force -ErrorAction Stop | Where-Object { $_.Name -ieq 'occupation' })
    if ($dossiers.Count -gt 1) { throw 'Plusieurs dossiers NETLOGON homonymes.' }
    if ($dossiers.Count -eq 1) {
        Assert-ElementDeploiement $dossiers[0] $true
        foreach ($element in @(Get-ChildItem -LiteralPath $dossiers[0].FullName -Force -ErrorAction Stop)) {
            Assert-ScriptPosteChronos $element $RacineSources $Domaine.DNSRoot
        }
    }
    [pscustomobject]@{ Gpo = $gpo; Netlogon = (Join-Path $partage 'occupation') }
}
