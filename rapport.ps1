<#
    Genere le rapport d'occupation sur Chronos, le rapatrie et l'ouvre.

        .\rapport.ps1                                  # rentree -> aujourd'hui
        .\rapport.ps1 -Du 2026-09-01 -Au 2026-09-30    # periode precise
        .\rapport.ps1 -Format html                     # HTML au lieu du PDF
        .\rapport.ps1 -Destination D:\rapports         # ailleurs que le Bureau

        .\rapport.ps1 -Lister                          # rapports archives sur Chronos
        .\rapport.ps1 -Mois 2026-09                    # le rapport du mois de septembre
        .\rapport.ps1 -Cumul                           # le cumul depuis la rentree
                                                       #   (archives, SANS regeneration)

    Le CSV est toujours produit a cote, pour Excel.

    Deux familles de rapports, produites chaque 1er du mois par Chronos :
      occupation-mois-AAAA-MM       le mois ecoule seul
      occupation-annee-au-AAAA-MM-JJ  le cumul depuis la rentree

    -Mois / -Cumul RECUPERENT ces fichiers tels qu'ils ont ete edites.
    -Du/-Au REGENERENT a partir de la base, qui contient tout l'historique :
    une edition manquee (serveur eteint le 1er) ne perd aucune donnee, il
    suffit de refaire le rapport sur la periode voulue.
#>

[CmdletBinding()]
param(
    [string] $Du,
    [string] $Au,
    [ValidateSet('pdf', 'html', 'les-deux')]
    [string] $Format = 'pdf',
    [string] $Destination = "$env:USERPROFILE\Desktop",
    [string] $Hote = 'technicien@10.20.0.40',
    [string] $Cle = "$env:USERPROFILE\.ssh\cle-chronos",
    [switch] $NePasOuvrir,
    [switch] $Lister,
    [string] $Mois,
    [switch] $Cumul
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path $Cle)) { throw "Cle SSH introuvable : $Cle" }
if (-not (Test-Path $Destination)) { New-Item -ItemType Directory -Path $Destination -Force | Out-Null }

$archives = '/var/lib/occupation/rapports'

if ($Lister) {
    Write-Host "Rapports archives sur Chronos :" -ForegroundColor Cyan
    & ssh -i $Cle -o BatchMode=yes $Hote `
        "sudo ls -lh $archives 2>/dev/null | awk 'NF>3{print `"  `"`$5, `$9, `$6, `$7}'"
    return
}

if ($Mois -or $Cumul) {
    if ($Mois -and $Mois -notmatch '^\d{4}-\d{2}$') { throw "Format attendu : -Mois 2026-09" }

    if ($Cumul) {
        # Le cumul est date du jour d'edition : on prend le plus recent.
        $nom = & ssh -i $Cle -o BatchMode=yes $Hote `
            "sudo ls -1 $archives 2>/dev/null | grep '^occupation-annee-au-.*\.pdf$' | sort | tail -1"
        if (-not $nom) { Write-Host "  Aucun rapport cumule archive." -ForegroundColor Yellow; return }
        $prefixe = $nom -replace '\.pdf$', ''
        Write-Host "Rapatriement du cumul depuis la rentree ($prefixe)..." -ForegroundColor Cyan
    } else {
        $prefixe = "occupation-mois-$Mois"
        Write-Host "Rapatriement du rapport de $Mois (aucune regeneration)..." -ForegroundColor Cyan
    }

    $trouve = $false
    foreach ($ext in @('pdf', 'csv', 'html')) {
        $distant = "$archives/$prefixe.$ext"
        $existe = & ssh -i $Cle -o BatchMode=yes $Hote "sudo test -f $distant && echo oui"
        if ($existe -ne 'oui') { continue }
        $local = Join-Path $Destination "$prefixe.$ext"
        # Copie intermediaire : le dossier d'archives n'est lisible que par root.
        & ssh -i $Cle -o BatchMode=yes $Hote "sudo cp $distant /tmp/a.$ext && sudo chmod 644 /tmp/a.$ext"
        & scp -i $Cle -q "${Hote}:/tmp/a.$ext" $local
        # sudo obligatoire : la copie appartient a root et /tmp porte le sticky bit.
        & ssh -i $Cle -o BatchMode=yes $Hote "sudo rm -f /tmp/a.$ext"
        if (Test-Path $local) {
            Write-Host ("  {0}  ({1:N0} Ko)" -f $local, ((Get-Item $local).Length / 1KB))
            $trouve = $true
            if ($ext -eq 'pdf' -and -not $NePasOuvrir) { Invoke-Item $local }
        }
    }
    if (-not $trouve) {
        Write-Host "  Aucune archive trouvee ($prefixe)." -ForegroundColor Yellow
        Write-Host "  La base contient tout l'historique : regenere avec" -ForegroundColor Yellow
        Write-Host "    .\rapport.ps1 -Du $Mois-01 -Au <fin de mois>" -ForegroundColor Yellow
    }
    return
}

$horodate = Get-Date -Format 'yyyy-MM-dd'
$base = "/tmp/occupation-$horodate"

$args = @("--sortie", "$base.html", "--csv", "$base.csv")
if ($Du) { $args += @("--du", $Du) }
if ($Au) { $args += @("--au", $Au) }

Write-Host "Generation sur Chronos..." -ForegroundColor Cyan
$cmd = "sudo /opt/occupation/rapport-pdf.sh $($args -join ' ') && sudo chmod 644 $base.*"
$sortie = & ssh -i $Cle -o BatchMode=yes $Hote $cmd 2>&1
$sortie | ForEach-Object { Write-Host "  $_" }

if ($LASTEXITCODE -ne 0) { throw "La generation a echoue sur Chronos." }

$aRapatrier = switch ($Format) {
    'pdf'      { @('pdf', 'csv') }
    'html'     { @('html', 'csv') }
    'les-deux' { @('pdf', 'html', 'csv') }
}

Write-Host "Rapatriement..." -ForegroundColor Cyan
$principal = $null
foreach ($ext in $aRapatrier) {
    $local = Join-Path $Destination "occupation-$horodate.$ext"
    & scp -i $Cle -q "${Hote}:$base.$ext" $local
    if (Test-Path $local) {
        $taille = '{0:N0} Ko' -f ((Get-Item $local).Length / 1KB)
        Write-Host ("  {0}  ({1})" -f $local, $taille)
        if ($ext -in @('pdf', 'html') -and -not $principal) { $principal = $local }
    }
}

# On ne laisse pas trainer les fichiers sur le serveur.
& ssh -i $Cle -o BatchMode=yes $Hote "sudo rm -f $base.*" 2>&1 | Out-Null

if ($principal -and -not $NePasOuvrir) {
    Write-Host "Ouverture..." -ForegroundColor Cyan
    Invoke-Item $principal
}
