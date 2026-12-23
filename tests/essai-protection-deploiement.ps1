#Requires -Version 5.1
# Domaine et partage entierement fictifs. Le vrai controle ne recoit que des
# fichiers temporaires ; aucune commande AD ou GPO native n'est appelee.
$ErrorActionPreference = 'Stop'
$depot = Split-Path $PSScriptRoot
. (Join-Path $depot 'ad\protection-deploiement.ps1')
$bac = Join-Path ([IO.Path]::GetTempPath()) ('chronos-precontrole-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($bac)
$script:domaineFictif = [pscustomobject]@{ DNSRoot='fictif.test'; PDCEmulator='pdc.fictif.test'; DistinguishedName='DC=fictif,DC=test' }
$id = [guid]'12345678-9000-4000-8000-123456789012'
$unc = '\\fictif.test\NETLOGON\occupation\lanceur.vbs'
$gpo = [pscustomobject]@{ Id=$id; DisplayName='chronos'; Description='Occupation des salles : heartbeat en contexte utilisateur. Projet Chronos.' }
$racineGpo = Join-Path $bac 'sysvol'
$netlogon = Join-Path $bac 'netlogon'
$occupation = Join-Path $netlogon 'occupation'
$xmlTaches = Join-Path $racineGpo 'User\Preferences\ScheduledTasks\ScheduledTasks.xml'
$script:extensions = '[{00000000-0000-0000-0000-000000000000}{CAB54552-DEEA-4691-817E-ED4A4D1AFC72}][{AADCED64-746C-4633-A97C-D61349046527}{CAB54552-DEEA-4691-817E-ED4A4D1AFC72}]'
$script:gpos = @()
$script:panne = ''
$script:extra = ''
$script:version = 65536
$script:mutations = 0
$sourceGpo = [IO.File]::ReadAllText((Join-Path $depot 'ad\creer-gpo-chronos.ps1'))
$modele = [regex]::Match($sourceGpo, '(?s)\$xml = @"\r?\n(.*?)\r?\n"@').Groups[1].Value
if (-not $modele) { throw 'XML de preference introuvable.' }
$xmlChronos = $modele.Replace('$Unc',$unc).Replace('$horodate','2026-01-01 07:00:00').Replace('$debut','2026-01-01T07:00:00').Replace('$uidTache','{A0000000-0000-4000-8000-000000000000}')

function Get-GPO { param([switch]$All,$Server,$ErrorAction)
    if (-not $All -or $Server -ne 'pdc.fictif.test') { throw 'Appel GPO inattendu.' }
    if ($script:panne -eq 'GPO') { throw 'Lecture GPO refusee.' }
    $script:gpos
}
function Get-ADDomain { param($ErrorAction) $script:domaineFictif }
function Get-ADObject { param($Server,$Identity,$Properties,$ErrorAction)
    if ($Server -ne 'pdc.fictif.test') { throw 'PDC inattendu.' }
    if ($script:panne -eq 'AD') { throw 'Lecture AD refusee.' }
    [pscustomobject]@{ gPCUserExtensionNames=$script:extensions; gPCMachineExtensionNames=$script:extra; versionNumber=$script:version }
}
function Chemin-Fictif([string]$Chemin) {
    if ($Chemin -eq '\\pdc.fictif.test\NETLOGON') {
        if ($script:panne -eq 'NETLOGON') { throw 'Lecture NETLOGON refusee.' }
        return $script:netlogon
    }
    if ($Chemin -eq "\\pdc.fictif.test\SYSVOL\fictif.test\Policies\{$($script:id.ToString().ToUpperInvariant())}") {
        if ($script:panne -eq 'SYSVOL') { throw 'Lecture SYSVOL refusee.' }
        return $script:racineGpo
    }
    if ($Chemin.StartsWith('\\')) { throw 'Acces reseau interdit par le double de test.' }
    $Chemin
}
function Get-Item { param($LiteralPath,[switch]$Force,$ErrorAction)
    Microsoft.PowerShell.Management\Get-Item -LiteralPath (Chemin-Fictif $LiteralPath) -Force -ErrorAction Stop
}
function Get-ChildItem { param($LiteralPath,[switch]$Force,$ErrorAction)
    Microsoft.PowerShell.Management\Get-ChildItem -LiteralPath (Chemin-Fictif $LiteralPath) -Force -ErrorAction Stop
}
function Import-Module {}
function New-GPO { $script:mutations++; throw 'MUTATION-FICTIVE' }
function Set-ADObject { $script:mutations++; throw 'MUTATION-FICTIVE' }
function New-Item { $script:mutations++; throw 'MUTATION-FICTIVE' }
function Copy-Item { $script:mutations++; throw 'MUTATION-FICTIVE' }
function Section {}
function Info {}
function Ok {}
function Verifier([bool]$Condition,[string]$Message) { if (-not $Condition) { throw $Message } }
function Initialiser {
    # Le bac est cree par ce seul essai. Nettoyage de ses deux sous-dossiers.
    foreach ($chemin in $racineGpo,$netlogon) {
        if ([IO.Directory]::Exists($chemin)) { [IO.Directory]::Delete($chemin,$true) }
    }
    [void][IO.Directory]::CreateDirectory($netlogon)
    [void][IO.Directory]::CreateDirectory((Split-Path $xmlTaches))
    [void][IO.Directory]::CreateDirectory((Join-Path $racineGpo 'Machine'))
    [IO.File]::WriteAllText($xmlTaches,$xmlChronos)
    [IO.File]::WriteAllText((Join-Path $racineGpo 'GPT.INI'),"[General]`r`nVersion=65536`r`n")
    # Windows range ici le commentaire pose par New-GPO -Comment : toute GPO
    # creee par Chronos porte ce fichier.
    [IO.File]::WriteAllText((Join-Path $racineGpo 'GPO.cmt'),$gpo.Description,[Text.Encoding]::Unicode)
    $script:gpos=@()
    $script:panne=''
    $script:extra=''
    $script:extensions = '[{00000000-0000-0000-0000-000000000000}{CAB54552-DEEA-4691-817E-ED4A4D1AFC72}][{AADCED64-746C-4633-A97C-D61349046527}{CAB54552-DEEA-4691-817E-ED4A4D1AFC72}]'
    $script:version=65536
    $script:mutations=0
}
function Ajouter-Scripts {
    [void][IO.Directory]::CreateDirectory($occupation)
    foreach ($nom in 'heartbeat.ps1','lanceur.vbs') {
        $texte=[IO.File]::ReadAllText((Join-Path $depot "poste\$nom")).Replace('monlycee.lan','fictif.test').Replace('MONLYCEE','FICTIF').Replace('10.10.0.20','192.0.2.1').Replace('CHANGE-MOI','FICTIF')
        [IO.File]::WriteAllText((Join-Path $occupation $nom),$texte)
    }
}
function Etat-Fichiers {
    $lignes=@(Microsoft.PowerShell.Management\Get-ChildItem -LiteralPath $bac -Recurse -File | Sort-Object FullName | ForEach-Object {
        "$($_.FullName):$((Get-FileHash -LiteralPath $_.FullName).Hash)"
    })
    $lignes -join '|'
}
function Controle { Get-DeploiementChronosControle $script:domaineFictif 'chronos' $depot }
function Refus([string]$Titre,[scriptblock]$Preparation) {
    Initialiser
    & $Preparation
    $avant=Etat-Fichiers
    $refuse=$false
    try { [void](Controle) } catch { $refuse=$true }
    Verifier $refuse "Refus attendu : $Titre"
    Verifier ((Etat-Fichiers) -ceq $avant) 'Fichier modifie pendant le controle.'
    Verifier ($script:mutations -eq 0) 'Mutation domaine inattendue.'
    Write-Host "OK refus $Titre"
}
try {
    Initialiser
    $r=Controle
    Verifier ($null -eq $r.Gpo) 'Creation neuve refusee.'
    Write-Host 'OK domaine vierge'
    Initialiser
    $script:gpos=@($gpo)
    Ajouter-Scripts
    $avant=Etat-Fichiers
    $r=Controle
    Verifier ($r.Gpo.Id -eq $gpo.Id) 'GPO Chronos non reconnue.'
    Verifier ((Etat-Fichiers) -ceq $avant) 'Modification du controle.'
    Write-Host 'OK GPO et scripts personnalises reconnus'
    [IO.File]::Delete((Join-Path $racineGpo 'GPO.cmt'))
    $r=Controle
    Verifier ($r.Gpo.Id -eq $gpo.Id) 'GPO Chronos sans GPO.cmt non reconnue.'
    Write-Host 'OK GPO sans fichier de commentaire reconnue'
    Initialiser
    Ajouter-Scripts
    $r=Controle
    Verifier ($null -eq $r.Gpo) 'Reprise apres retrait de GPO refusee.'
    Write-Host 'OK scripts connus restes apres retrait'
    Initialiser
    $script:gpos=@($gpo)
    $script:extensions=''
    $script:version=0
    [IO.File]::Delete($xmlTaches)
    [IO.File]::WriteAllText((Join-Path $racineGpo 'GPT.INI'),"Version=0")
    $r=Controle
    Verifier ($r.Gpo.Id -eq $gpo.Id) 'Creation interrompue non reconnue.'
    Write-Host 'OK reprise GPO Chronos vide version zero'
    Refus 'homonyme' { $script:gpos=@([pscustomobject]@{Id=$id;DisplayName='chronos';Description='Autre produit'}) }
    Refus 'homonymes multiples' { $script:gpos=@($gpo,$gpo) }
    Refus 'autre preference' {
        $script:gpos=@($gpo)
        [IO.File]::WriteAllText($xmlTaches,$xmlChronos.Replace('</ScheduledTasks>','<TaskV2 name="Autre"/></ScheduledTasks>'))
    }
    Refus 'autre action' {
        $script:gpos=@($gpo)
        [IO.File]::WriteAllText($xmlTaches,$xmlChronos.Replace('</Actions>','<Exec><Command>autre.exe</Command></Exec></Actions>'))
    }
    Refus 'XML illisible' { $script:gpos=@($gpo); [IO.File]::WriteAllText($xmlTaches,'<invalide>') }
    Refus 'fichier GPO tiers' {
        $script:gpos=@($gpo)
        [IO.File]::WriteAllText((Join-Path $racineGpo 'Machine\Registry.pol'),'tiers')
    }
    Refus 'commentaire hors de la racine' {
        $script:gpos=@($gpo)
        [IO.File]::WriteAllText((Join-Path $racineGpo 'User\GPO.cmt'),'tiers')
    }
    Refus 'dossier au nom du commentaire' {
        $script:gpos=@($gpo)
        [IO.File]::Delete((Join-Path $racineGpo 'GPO.cmt'))
        [void][IO.Directory]::CreateDirectory((Join-Path $racineGpo 'GPO.cmt'))
    }
    Refus 'extension machine tierce' { $script:gpos=@($gpo); $script:extra='autre' }
    Refus 'versions desalignees' { $script:gpos=@($gpo); $script:version=0 }
    Refus 'fichier NETLOGON tiers' {
        Ajouter-Scripts
        [IO.File]::WriteAllText((Join-Path $occupation 'heartbeat.ps1'),'Write-Host "autre"')
    }
    Refus 'lanceur autre domaine' {
        Ajouter-Scripts
        $f=Join-Path $occupation 'lanceur.vbs'
        [IO.File]::WriteAllText($f,[IO.File]::ReadAllText($f).Replace('fictif.test','autre.test'))
    }
    Refus 'dossier NETLOGON tiers' {
        Ajouter-Scripts
        [IO.File]::WriteAllText((Join-Path $occupation 'autre.txt'),'tiers')
    }
    Refus 'lecture GPO impossible' { $script:panne='GPO' }
    Refus 'lecture SYSVOL impossible' { $script:gpos=@($gpo); $script:panne='SYSVOL' }
    Refus 'lecture AD impossible' { $script:gpos=@($gpo); $script:panne='AD' }
    Refus 'lecture NETLOGON impossible' { $script:panne='NETLOGON' }

    # Le vrai bloc Gpo de l'assistant doit refuser avant sa premiere ecriture.
    $ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $depot 'outils\chronos-action.ps1'),[ref]$null,[ref]$null)
    $affectation=$ast.Find({param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$actions[''Gpo'']'},$true)
    $actions=@{}
    Invoke-Expression $affectation.Extent.Text
    $DossierCopie=$depot
    $NomGpo='chronos'
    $p=[pscustomobject]@{Lier=$false}
    Initialiser
    $script:gpos=@([pscustomobject]@{Id=$id;DisplayName='chronos';Description='Autre'})
    $refuse=$false
    try { & $actions.Gpo } catch { $refuse=$_.Exception.Message -like '*homonyme*' }
    Verifier ($refuse -and $script:mutations -eq 0) 'Assistant : premiere ecriture non bornee.'
    Write-Host 'OK assistant refuse avant copie et creation'
    Initialiser
    $script:gpos=@($gpo)
    Ajouter-Scripts
    $refuse=$false
    try { & $actions.Gpo } catch { $refuse=$_.Exception.Message -eq 'MUTATION-FICTIVE' }
    Verifier ($refuse -and $script:mutations -eq 1) 'Assistant : mise a jour reconnue bloquee avant la copie.'
    Write-Host 'OK assistant mise a jour reconnue atteint la premiere ecriture fictive'
    Initialiser
    $script:gpos=@([pscustomobject]@{Id=$id;DisplayName='chronos';Description='Autre'})
    $refuse=$false
    try { & { . (Join-Path $depot 'ad\creer-gpo-chronos.ps1') -Nom 'chronos' -Unc $unc } } catch { $refuse=$_.Exception.Message -like '*homonyme*' }
    Verifier ($refuse -and $script:mutations -eq 0) 'Script direct : homonyme non refuse.'
    Write-Host 'OK script direct refuse GPO etrangere'
    Initialiser
    $refuse=$false
    try { & (Join-Path $depot 'ad\creer-gpo-chronos.ps1') -Nom 'chronos' -Unc '\\autre.test\NETLOGON\occupation\lanceur.vbs' } catch { $refuse=$_.Exception.Message -like '*chemin*' }
    Verifier ($refuse -and $script:mutations -eq 0) 'Script direct : mauvais domaine non refuse.'
    Write-Host 'OK script direct refuse un chemin hors domaine'
} finally {
    $temp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')+'\'
    if ([IO.Path]::GetFullPath($bac).StartsWith($temp,[StringComparison]::OrdinalIgnoreCase) -and [IO.Directory]::Exists($bac)) {
        [IO.Directory]::Delete($bac,$true)
    }
}
