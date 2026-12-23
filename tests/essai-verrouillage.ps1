#Requires -Version 5.1
# Verrouillage d'une session, d'apres la liste des sessions qui portent un LogonUI.
# Les cas viennent de la recette sur Windows 11 (deux comptes, changement d'utilisateur).
# Aucun processus lu, aucun appel a Windows pour les regles.
$ErrorActionPreference = 'Stop'
$source = Join-Path (Split-Path $PSScriptRoot) 'poste\heartbeat.ps1'
$erreurs = $null
$arbre = [Management.Automation.Language.Parser]::ParseFile($source, [ref]$null, [ref]$erreurs)
if ($erreurs) { throw 'heartbeat.ps1 illisible' }
function Fonction($nom) {
    $f = $arbre.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $nom }, $true)
    if (-not $f) { throw "fonction absente : $nom" }
    return $f
}
. ([scriptblock]::Create((Fonction 'Test-Verrouille').Extent.Text))
. ([scriptblock]::Create((Fonction 'Test-EnRetrait').Extent.Text))
. ([scriptblock]::Create((Fonction 'Get-SessionsDe').Extent.Text))
. ([scriptblock]::Create((Fonction 'Send-Battement').Extent.Text))

$script:reussis = 0
function Verifier($Condition, $Message) {
    if (-not $Condition) { throw "ECHEC : $Message" }
    $script:reussis++
}

# Cas releves pendant la recette (session A = 2, session B = 3, ecran de connexion = 4)
Verifier (-not (Test-Verrouille @() 2)) 'aucune session verrouillee'
Verifier (Test-Verrouille @(2) 2) 'ma session verrouillee'
Verifier (-not (Test-Verrouille @(2) 3)) 'B active, A a l ecran de verrouillage apres un changement d utilisateur'
Verifier (-not (Test-Verrouille @(3) 2)) 'A active, B a l ecran de verrouillage'
Verifier (Test-Verrouille @(2, 3) 3) 'B verrouillee, A aussi'
Verifier (Test-Verrouille @(2, 3, 4) 4) 'ecran de connexion : chacune est verrouillee'
Verifier (-not (Test-Verrouille @(2, 3, 4) 5)) 'une session sans ecran de verrouillage'
Verifier ((Test-Verrouille @(2) 2) -is [bool]) 'le resultat est un booleen'

# Session en arriere-plan. Arguments : LogonUI, Bureaux, moi.
Verifier (Test-EnRetrait @(2) @(2, 3) 2) 'A verrouillee en arriere-plan, B active : A se tait'
Verifier (-not (Test-EnRetrait @(2) @(2, 3) 3)) 'B active : B envoie'
Verifier (-not (Test-EnRetrait @(2) @(2) 2)) 'session unique verrouillee : elle envoie'
Verifier (-not (Test-EnRetrait @(2, 4) @(2) 2)) 'changement d utilisateur sans nouvelle session : elle envoie encore'
Verifier (-not (Test-EnRetrait @(2, 3) @(2, 3) 2)) 'tout est verrouille : A envoie'
Verifier (-not (Test-EnRetrait @(2, 3) @(2, 3) 3)) 'tout est verrouille : B envoie'
Verifier (-not (Test-EnRetrait @() @(2, 3) 2)) 'deux sessions deverrouillees : personne ne se tait'
Verifier (-not (Test-EnRetrait @(2) @() 2)) 'aucun Bureau lisible : on envoie (ancien comportement)'
Verifier (Test-EnRetrait @(2, 3) @(2, 3, 5) 3) 'une troisieme session active suffit'
Verifier ((Test-EnRetrait @(2) @(2, 3) 2) -is [bool]) 'le resultat est un booleen'

# Send-Battement : envoie ou se tait. Aucun processus lu, rien sur le reseau.
Add-Type 'public static class Inactivite { public static long Secondes() { return 30; } public static bool PleinEcran() { return false; } }'
$script:envois = @()
function Invoke-RestMethod { param($Uri, $Method, $Body, $ContentType, $Headers, $TimeoutSec, [switch] $NoProxy) $script:envois += $Body }
$script:faux = @{}
function Get-Process { param($Name, $ErrorAction) $script:faux[$Name] | ForEach-Object { [pscustomobject]@{ SessionId = $_ } } }
$OptionsWeb = @{}; $Url = 'http://127.0.0.1:1/'; $Token = 'essai'
function Envoyer($logon, $bureaux, $moi) {
    $script:faux = @{ LogonUI = $logon; explorer = $bureaux }
    $MaSession = $moi
    $script:envois = @()
    Send-Battement
    return $script:envois
}
Verifier (@(Envoyer @(2) @(2, 3) 2).Count -eq 0) 'session en arriere-plan : aucun envoi'
$corps = @(Envoyer @(2) @(2) 2)
Verifier ($corps.Count -eq 1 -and ($corps[0] | ConvertFrom-Json).locked) 'session unique verrouillee : envoi "verrouille"'
$corps = @(Envoyer @(2) @(2, 3) 3)
Verifier ($corps.Count -eq 1 -and -not ($corps[0] | ConvertFrom-Json).locked) 'session active : envoi "deverrouille"'
$corps = @(Envoyer $null $null 2)
Verifier ($corps.Count -eq 1 -and -not ($corps[0] | ConvertFrom-Json).locked) 'aucun processus trouve : envoi'
Remove-Item function:\Get-Process, function:\Invoke-RestMethod

# Le battement ne doit plus regarder les LogonUI de toutes les sessions
$envoi = (Fonction 'Send-Battement').Extent.Text
Verifier ($envoi -match 'Test-Verrouille') 'Send-Battement utilise la regle'
Verifier ($envoi -notmatch '\[bool\]\(Get-Process') 'plus de verrou calcule sur toutes les sessions'
Verifier ($arbre.Extent.Text -match '\$MaSession\s*=\s*\(Get-Process -Id \$PID\)\.SessionId') 'la session du battement est celle du processus'

# Aucune donnee nominative n'est ajoutee : le corps garde ses quatre champs
$corps = $envoi.Substring($envoi.IndexOf('@{'), $envoi.IndexOf('} | ConvertTo-Json') - $envoi.IndexOf('@{'))
Verifier ((@([regex]::Matches($corps, '(?m)^\s*(\w+)\s*=') | ForEach-Object { $_.Groups[1].Value }) -join ',') -ceq 'poste,idle,locked,plein_ecran') 'les quatre champs du corps'

# Fichier : ASCII, sans accents (PowerShell 5.1)
Verifier (-not ([IO.File]::ReadAllBytes($source) | Where-Object { $_ -gt 127 })) 'heartbeat.ps1 reste en ASCII'

Write-Host "$script:reussis essais reussis, 0 echec(s). Aucun poste lu."
