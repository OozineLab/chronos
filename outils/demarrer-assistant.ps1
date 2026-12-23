#Requires -Version 5.1
[CmdletBinding()]
param([switch] $Bibliotheque)

function Demarrer-AssistantChronos {
    param([string] $Dossier = $PSScriptRoot)
    $assistant = Join-Path $Dossier 'assistant-chronos.ps1'
    if (-not (Test-Path -LiteralPath $assistant -PathType Leaf)) {
        Write-Host 'Assistant introuvable : extrayez tout le paquet avant de le lancer.'
        return 1
    }
    # -File transmet le chemin comme argument, jamais comme du code PowerShell.
    # Les espaces, apostrophes et caracteres & du chemin restent donc litteraux.
    $powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    try {
        Start-Process -FilePath $powershell -Verb RunAs -WindowStyle Hidden -ArgumentList @(
            '-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden',
            '-File', ('"{0}"' -f $assistant)) -ErrorAction Stop
    } catch {
        Write-Host "L'assistant n'a pas pu demarrer : $($_.Exception.Message)"
        return 1
    }
    return 0
}

if (-not $Bibliotheque) { exit (Demarrer-AssistantChronos) }
