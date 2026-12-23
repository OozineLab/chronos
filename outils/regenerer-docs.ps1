<#
    Regenere les documents derives du depot, a lancer apres une modification
    de TUTORIEL.md ou du rendu de serveur\rapport.py :

        .\outils\regenerer-docs.ps1                   # tutoriel + exemples
        .\outils\regenerer-docs.ps1 -Seulement Tutoriel
        .\outils\regenerer-docs.ps1 -Seulement Guide
        .\outils\regenerer-docs.ps1 -Seulement Exemples

    - TUTORIEL.pdf, depuis TUTORIEL.md (module Python markdown requis) ;
    - GUIDE-SETUP.pdf, depuis GUIDE-SETUP.md : le guide court de Chronos-Setup,
      a donner avec l'executable ;
    - exemple\rapport-demo.html, .csv et .pdf, depuis une base fictive
      regeneree par exemple\demo.py (bibliotheque standard seulement).

    Les PDF sont imprimes par Microsoft Edge sans interface, present sur tout
    poste Windows : pas de WeasyPrint a installer sur le poste de travail.
#>

[CmdletBinding()]
param(
    [ValidateSet('Tout', 'Tutoriel', 'Guide', 'Exemples')] [string] $Seulement = 'Tout',
    # Interpreteur Python a utiliser (celui d'un environnement virtuel, par ex.)
    [string] $Python = 'python'
)

$ErrorActionPreference = 'Stop'
$depot = Split-Path $PSScriptRoot

$edge = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
          "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") |
        Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $edge) { throw "Microsoft Edge introuvable : impossible d'imprimer les PDF." }

function Imprimer-Pdf([string] $Html, [string] $Pdf) {
    $Pdf = [IO.Path]::GetFullPath($Pdf)
    $url = ([Uri][IO.Path]::GetFullPath($Html)).AbsoluteUri
    $identifiant = [Guid]::NewGuid().ToString('N')
    $temporaire = Join-Path ([IO.Path]::GetDirectoryName($Pdf)) ".chronos-pdf-$identifiant.pdf"
    # Profil unique : ne pas deleguer a un Edge existant qui rendrait la main
    # avant la fin de l'impression, ni partager le profil d'une autre generation.
    $racineTemp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\'
    $profil = Join-Path $racineTemp "chronos-edge-pdf-$identifiant"
    $p = $null
    try {
        # Start-Process joint les arguments : citer les chemins avec espaces.
        $p = Start-Process -FilePath $edge -PassThru -WindowStyle Hidden -ArgumentList `
            '--headless=new', "--user-data-dir=`"$profil`"", '--no-pdf-header-footer',
            "--print-to-pdf=`"$temporaire`"", "`"$url`""
        if (-not $p.WaitForExit(120000)) { $p.Kill(); throw "Edge ne repond pas pour $Pdf" }
        if ($p.ExitCode -ne 0) { throw "Edge a echoue pour $Pdf" }
        if (-not [IO.File]::Exists($temporaire)) { throw "PDF non produit : $Pdf" }

        # Controles minimaux de format et de fin d'ecriture. Ils ne remplacent
        # ni un lecteur PDF ni la verification visuelle de toutes les pages.
        $flux = [IO.File]::OpenRead($temporaire)
        try {
            if ($flux.Length -lt 16) { throw "PDF vide ou trop court : $Pdf" }
            $debut = New-Object byte[] 5
            if ($flux.Read($debut, 0, 5) -ne 5 -or [Text.Encoding]::ASCII.GetString($debut) -cne '%PDF-') {
                throw "Format PDF absent : $Pdf"
            }
            $fin = New-Object byte[] ([int][Math]::Min(1024, $flux.Length))
            [void]$flux.Seek(-$fin.Length, [IO.SeekOrigin]::End)
            if ($flux.Read($fin, 0, $fin.Length) -ne $fin.Length -or
                [Text.Encoding]::ASCII.GetString($fin) -cnotmatch '%%EOF\s*$') {
                throw "PDF inacheve : $Pdf"
            }
        } finally { $flux.Dispose() }

        # Meme volume : publier d'un seul remplacement, sans detruire l'ancien
        # avant que le nouveau soit termine et valide.
        if ([IO.File]::Exists($Pdf)) { [IO.File]::Replace($temporaire, $Pdf, [System.Management.Automation.Language.NullString]::Value) }
        else { [IO.File]::Move($temporaire, $Pdf) }
        Write-Host ("  PDF ecrit  : {0} ({1:N0} Ko)" -f $Pdf, ((Get-Item -LiteralPath $Pdf).Length / 1KB))
    } finally {
        if ($p) { $p.Dispose() }
        Remove-Item -LiteralPath $temporaire -Force -ErrorAction SilentlyContinue
        # Verifier la cible absolue avant tout nettoyage recursif.
        if ([IO.Path]::GetFullPath($profil).StartsWith($racineTemp, [StringComparison]::OrdinalIgnoreCase)) {
            Remove-Item -LiteralPath $profil -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

if ($Seulement -in 'Tout', 'Tutoriel') {
    Write-Host 'Tutoriel' -ForegroundColor Cyan
    $html = Join-Path $env:TEMP 'chronos-tutoriel.html'
    & $Python (Join-Path $PSScriptRoot 'tutoriel-html.py') (Join-Path $depot 'TUTORIEL.md') $html
    if ($LASTEXITCODE) { throw 'Conversion du tutoriel en HTML echouee.' }
    Imprimer-Pdf $html (Join-Path $depot 'TUTORIEL.pdf')
}

if ($Seulement -in 'Tout', 'Guide') {
    Write-Host 'Guide' -ForegroundColor Cyan
    $html = Join-Path $env:TEMP 'chronos-guide.html'
    & $Python (Join-Path $PSScriptRoot 'tutoriel-html.py') (Join-Path $depot 'GUIDE-SETUP.md') $html
    if ($LASTEXITCODE) { throw 'Conversion du guide en HTML echouee.' }
    Imprimer-Pdf $html (Join-Path $depot 'GUIDE-SETUP.pdf')
}

if ($Seulement -in 'Tout', 'Exemples') {
    Write-Host 'Exemples' -ForegroundColor Cyan
    $ex = Join-Path $depot 'exemple'
    Push-Location $ex
    try {
        & $Python demo.py | Out-Null
        if ($LASTEXITCODE) { throw 'exemple\demo.py a echoue.' }
        & $Python ..\serveur\rapport.py --base demo.sqlite `
            --calendrier calendrier-demo-2025-2026.json --du 2025-09-01 --au 2026-07-03 `
            --sortie rapport-demo.html --csv rapport-demo.csv --resume-json
        if ($LASTEXITCODE) { throw 'serveur\rapport.py a echoue.' }
    } finally {
        # La base de demonstration (5 Mo) n'est pas suivie par git : on la retire.
        Remove-Item -LiteralPath (Join-Path $ex 'demo.sqlite') -ErrorAction SilentlyContinue
        Pop-Location
    }
    Imprimer-Pdf (Join-Path $ex 'rapport-demo.html') (Join-Path $ex 'rapport-demo.pdf')
}

Write-Host ''
Write-Host 'Verifier le rendu des PDF avant de les envoyer (sauts de page, graphiques).'
