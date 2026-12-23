#Requires -Version 5.1
# Les fenetres affichent le numero de version seul. L'identifiant du commit
# (40 caracteres dans un paquet livre) debordait du bandeau ; il reste dans les
# comptes rendus, pour le depannage.
$ErrorActionPreference = 'Stop'
$outils = Join-Path (Split-Path $PSScriptRoot) 'outils'
function Arbre($Nom) {
    $erreurs = $null
    $a = [Management.Automation.Language.Parser]::ParseFile((Join-Path $outils $Nom), [ref]$null, [ref]$erreurs)
    if ($erreurs) { throw "$Nom illisible" }
    return $a
}
$interface = Arbre 'chronos-interface.ps1'
foreach ($nom in 'Numero-Version', 'Texte-Version') {
    $f = $interface.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $nom }, $true)
    if (-not $f) { throw "ECHEC : fonction absente : $nom" }
    . ([scriptblock]::Create($f.Extent.Text))
}

$script:reussis = 0
function Verifier($Condition, $Message) {
    if (-not $Condition) { throw "ECHEC : $Message" }
    $script:reussis++
}

$commit = 'a' * 40
Verifier ((Numero-Version "1.0.0 $commit") -ceq '1.0.0') 'paquet livre : numero seul'
Verifier ((Numero-Version '0.9.0-beta abc1234') -ceq '0.9.0-beta') 'depot : numero seul'
Verifier ((Numero-Version '1.0.0') -ceq '1.0.0') 'version sans commit'
Verifier ((Numero-Version "  1.0.0   $commit ") -ceq '1.0.0') 'espaces en trop'
foreach ($vide in $null, '', '   ') {
    Verifier ((Numero-Version $vide) -ceq 'inconnue') 'version absente : inconnue'
    Verifier ((Texte-Version $vide) -ceq 'version inconnue') 'bandeau sans version'
}
Verifier ((Texte-Version "1.0.0 $commit") -ceq 'version 1.0.0') 'bandeau : numero seul'

foreach ($nom in 'assistant-chronos.ps1', 'console-chronos.ps1') {
    $a = Arbre $nom
    $commandes = @($a.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true))
    $fenetre = @($commandes | Where-Object { $_.GetCommandName() -eq 'Nouvelle-Fenetre' })
    Verifier ($fenetre.Count -eq 1) "$nom : une fenetre principale"
    $titre = $fenetre[0].CommandElements[1].Extent.Text
    Verifier ($titre -match 'Numero-Version \$Version' -and $titre -notmatch '\(\$Version\)') "$nom : titre avec le numero seul"
    # Le compte rendu garde la version complete : c'est lui qu'on envoie en cas de probleme.
    $journal = @($commandes | Where-Object { $_.GetCommandName() -eq 'Journal' -and $_.Extent.Text -match '-f \$Version,' })
    Verifier ($journal.Count -ge 1) "$nom : version complete dans le compte rendu"
}
Write-Host "$script:reussis verifications reussies : version affichee."
