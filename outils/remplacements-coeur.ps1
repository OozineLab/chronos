#Requires -Version 5.1
# Substitutions litterales sur le texte d'origine, sans lecture ni ecriture.
function Remplacer-ValeursSimultanees {
    param([AllowEmptyString()] [string] $Texte, [AllowEmptyCollection()] [object[]] $Remplacements)
    $occurrences = New-Object int[] $Remplacements.Count
    if (-not $Remplacements.Count) {
        return [pscustomobject]@{ Texte=$Texte; Occurrences=$occurrences }
    }
    # Comparaison ordinale sensible a la casse, contrairement aux hashtables PS.
    $indices = [Collections.Generic.Dictionary[string,int]]::new([StringComparer]::Ordinal)
    for ($i = 0; $i -lt $Remplacements.Count; $i++) {
        $paire = $Remplacements[$i]
        if (@($paire).Count -ne 2 -or [string]::IsNullOrEmpty([string]$paire[0])) {
            throw 'Une paire avec un motif non vide est requise.'
        }
        if ($indices.ContainsKey([string]$paire[0])) { throw 'Motif duplique : remplacement ambigu.' }
        $indices.Add([string]$paire[0], $i)
    }
    # Un motif long doit gagner sur son prefixe, quelle que soit la liste.
    $ordre = 0..($Remplacements.Count - 1) | Sort-Object @{Expression={ ([string]$Remplacements[$_][0]).Length }; Descending=$true}, @{Expression={ $_ }}
    $motif = ($ordre | ForEach-Object { [regex]::Escape([string]$Remplacements[$_][0]) }) -join '|'
    $appliquer = [Text.RegularExpressions.MatchEvaluator]{
        param($correspondance)
        $indice = $indices[$correspondance.Value]
        $occurrences[$indice]++
        # MatchEvaluator renvoie la valeur telle quelle : pas d'interpretation
        # des dollars ou antislashs du site, et aucun second passage dessus.
        return [string]$Remplacements[$indice][1]
    }
    $resultat = [regex]::Replace($Texte, $motif, $appliquer, [Text.RegularExpressions.RegexOptions]::CultureInvariant)
    return [pscustomobject]@{ Texte=$resultat; Occurrences=$occurrences }
}
