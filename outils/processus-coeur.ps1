#Requires -Version 5.1
# Identification sur donnees explicites : aucun inventaire ni arret au chargement.
function Get-RoleProcessusCollecteur {
    param($Processus, [string] $Python, [string] $ScriptCollecteur)
    $executable = [string]$Processus.ExecutablePath
    $ligne = [string]$Processus.CommandLine
    $memePython = [string]::Equals($executable, $Python, [StringComparison]::OrdinalIgnoreCase)

    # La tache installee lance exactement Python et le chemin absolu du script.
    # Un chemin contenant des espaces exige ses guillemets ; une simple mention
    # du script dans un argument de -c ou d'un autre programme ne suffit jamais.
    $arguments = @($Python, $ScriptCollecteur) | ForEach-Object {
        $echappe = [regex]::Escape($_)
        if ($_ -match '\s') { '"' + $echappe + '"' }
        else { '(?:"' + $echappe + '"|' + $echappe + ')' }
    }
    $motif = '^\s*' + $arguments[0] + '\s+' + $arguments[1] + '\s*$'
    if ($Python -and $ScriptCollecteur -and $memePython -and $ligne -match $motif) {
        return 'Collecteur'
    }
    $autreScript = '^\s*' + $arguments[0] + '\s+(?:"(?<script>[^"]+)"|(?<script>[^\s"]+))\s*$'
    if ($memePython -and $ligne -match $autreScript) {
        $chemin = $Matches['script']
        if ($chemin -match '^(?:[a-z]:\\|\\\\)' -and
            -not [string]::Equals($chemin, $ScriptCollecteur, [StringComparison]::OrdinalIgnoreCase)) {
            return 'Autre'
        }
    }

    # Une identite incomplete ou une commande manuelle inhabituelle ne permet
    # pas de forcer l'arret. L'appelant doit demander une verification manuelle.
    if (($memePython -and ([string]::IsNullOrWhiteSpace($ligne) -or $ligne -match 'collecteur\.py')) -or
        ($ScriptCollecteur -and $ligne.IndexOf($ScriptCollecteur, [StringComparison]::OrdinalIgnoreCase) -ge 0) -or
        (-not $executable -and ([string]::IsNullOrWhiteSpace($ligne) -or $ligne -match 'collecteur\.py'))) {
        return 'Indetermine'
    }
    return 'Autre'
}
