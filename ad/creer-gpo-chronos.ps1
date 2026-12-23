<#
    Cree la GPO "chronos" et y injecte la preference "Tache planifiee" qui
    deploie le heartbeat d'occupation dans le contexte de l'utilisateur.

    La GPO est creee dans le conteneur "Objets de strategie de groupe" et
    N'EST DELIBEREMENT LIEE A AUCUNE OU : tant qu'elle n'est pas liee, elle ne
    s'applique a personne. La liaison reste une decision humaine.

    Le contexte utilisateur n'est pas negociable : lancee en SYSTEM, la mesure
    d'inactivite renverrait celle de la session 0 et non celle de la personne
    devant l'ecran : des chiffres faux, sans aucune erreur visible.
#>

[CmdletBinding()]
param(
    [string] $Nom  = 'chronos',
    [string] $Unc  = '\\monlycee.lan\NETLOGON\occupation\lanceur.vbs'
)

$ErrorActionPreference = 'Stop'
Import-Module GroupPolicy
Import-Module ActiveDirectory

# ------------------------------------------------------- creation de la GPO

# Tout se fait sur l'emulateur PDC, par le reseau : le script tourne aussi bien
# sur le controleur que depuis une autre machine du domaine (lanceur 5). Sur un
# autre controleur, le dossier SYSVOL d'une GPO toute neuve peut ne pas etre
# encore replique, et l'objet AD pas encore a jour.
$annuaire = Get-ADDomain -ErrorAction Stop
$domaine = $annuaire.DNSRoot
$pdc = $annuaire.PDCEmulator
if ($Unc -ine "\\$domaine\NETLOGON\occupation\lanceur.vbs") {
    throw 'Le chemin du lanceur doit designer NETLOGON du domaine courant.'
}
. (Join-Path $PSScriptRoot 'protection-deploiement.ps1')
$controle = Get-DeploiementChronosControle $annuaire $Nom (Split-Path $PSScriptRoot)
$gpo = $controle.Gpo
if ($gpo) {
    "  GPO '$Nom' deja presente (id $($gpo.Id)) - reutilisee"
} else {
    $gpo = New-GPO -Name $Nom -Server $pdc -Comment 'Occupation des salles : heartbeat en contexte utilisateur. Projet Chronos.'
    "  GPO '$Nom' creee (id $($gpo.Id))"
}

$id = '{' + $gpo.Id.ToString().ToUpper() + '}'
$racine = "\\$pdc\SYSVOL\$domaine\Policies\$id"
$dossier = "$racine\User\Preferences\ScheduledTasks"
New-Item -ItemType Directory -Path $dossier -Force | Out-Null

# --------------------------------------------- preference "tache planifiee"

$horodate = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
$debut = (Get-Date -Hour 7 -Minute 0 -Second 0).ToString('yyyy-MM-ddTHH:mm:ss')
$uidTache = '{' + [guid]::NewGuid().ToString().ToUpper() + '}'

# CLSID de TaskV2 : {D8896631-B747-47a7-84A6-C155337F3BC8}, recopie sur une GPO
# du domaine qui fonctionne. NE JAMAIS ecrire un GUID de memoire : un CLSID faux
# fait ignorer la preference par les postes, sans la moindre erreur visible.
# image=1 correspond a action=R (0=C, 1=R, 2=U, 3=D).
# removePolicy="1" : "Supprimer cet element lorsqu'il n'est plus applique".
# Sans lui, supprimer ou delier la GPO laissait la tache sur tous les postes,
# pour toujours, a appeler une adresse morte.
# Repetition toutes les 5 minutes, pas toutes les heures : avec l'action R la
# tache est recreee APRES l'ouverture de session, donc le declencheur d'ouverture
# de session ne joue pas et c'est la repetition qui demarre le battement. A
# l'heure, un poste n'etait mesure qu'a partir de l'heure pile suivante (jusqu'a
# 59 minutes perdues). Le battement a son propre
# verrou (une instance par session) et la tache IgnoreNew : les declenchements
# suivants, pendant qu'il tourne, ne font rien. Verifie : une tache enregistree
# apres son heure de debut recale son prochain lancement sur la grille de 5 minutes.
$xml = @"
<?xml version="1.0" encoding="utf-8"?>
<ScheduledTasks clsid="{CC63F200-7309-4ba0-B154-A71CD118DBCC}">
  <TaskV2 clsid="{D8896631-B747-47a7-84A6-C155337F3BC8}" name="OccupationHeartbeat" image="1" changed="$horodate" uid="$uidTache" userContext="0" removePolicy="1">
    <Properties action="R" name="OccupationHeartbeat" runAs="%LogonDomain%\%LogonUser%" logonType="InteractiveToken">
      <Task version="1.2">
        <RegistrationInfo>
          <Author>Projet Chronos</Author>
          <Description>Signale toutes les 5 minutes que la session est active. Ne transmet ni login ni donnee nominative.</Description>
        </RegistrationInfo>
        <Principals>
          <Principal id="Author">
            <UserId>%LogonDomain%\%LogonUser%</UserId>
            <LogonType>InteractiveToken</LogonType>
            <RunLevel>LeastPrivilege</RunLevel>
          </Principal>
        </Principals>
        <Settings>
          <IdleSettings>
            <StopOnIdleEnd>false</StopOnIdleEnd>
            <RestartOnIdle>false</RestartOnIdle>
          </IdleSettings>
          <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
          <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
          <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
          <AllowHardTerminate>false</AllowHardTerminate>
          <StartWhenAvailable>true</StartWhenAvailable>
          <AllowStartOnDemand>true</AllowStartOnDemand>
          <Enabled>true</Enabled>
          <Hidden>false</Hidden>
          <ExecutionTimeLimit>PT0S</ExecutionTimeLimit>
          <Priority>7</Priority>
        </Settings>
        <Triggers>
          <LogonTrigger>
            <Enabled>true</Enabled>
            <Delay>PT1M</Delay>
          </LogonTrigger>
          <CalendarTrigger>
            <StartBoundary>$debut</StartBoundary>
            <Enabled>true</Enabled>
            <ScheduleByDay>
              <DaysInterval>1</DaysInterval>
            </ScheduleByDay>
            <Repetition>
              <Interval>PT5M</Interval>
              <Duration>P1D</Duration>
              <StopAtDurationEnd>false</StopAtDurationEnd>
            </Repetition>
          </CalendarTrigger>
        </Triggers>
        <Actions Context="Author">
          <Exec>
            <Command>wscript.exe</Command>
            <Arguments>"$Unc"</Arguments>
          </Exec>
        </Actions>
      </Task>
    </Properties>
  </TaskV2>
</ScheduledTasks>
"@

[IO.File]::WriteAllText("$dossier\ScheduledTasks.xml", $xml, (New-Object Text.UTF8Encoding $false))
"  preference deposee : $dossier\ScheduledTasks.xml"

# ------------------------------------------- declaration de l'extension GPP

# Sans ces GUID, les postes ne savent pas qu'il faut traiter la preference.
# ATTENTION : la paire au GUID nul en tete est INDISPENSABLE. Sans elle, la GPO
# est bien "appliquee" (gpresult la liste) mais la tache n'est jamais creee sur
# les postes - sans aucune erreur visible. Format recopie
# sur une GPO creee a la console, qui fonctionne.
#   {00000000-...}  moteur de strategie (ajoute par la console GPMC)
#   {AADCED64-...}  Client Side Extension "Scheduled Tasks"
#   {CAB54552-...}  outil d'edition cote console
$extensions = '[{00000000-0000-0000-0000-000000000000}{CAB54552-DEEA-4691-817E-ED4A4D1AFC72}]' +
              '[{AADCED64-746C-4633-A97C-D61349046527}{CAB54552-DEEA-4691-817E-ED4A4D1AFC72}]'
$objet = Get-ADObject -Server $pdc -Identity "CN=$id,CN=Policies,CN=System,$((Get-ADDomain).DistinguishedName)" `
           -Properties gPCUserExtensionNames, versionNumber

Set-ADObject -Server $pdc -Identity $objet.DistinguishedName -Replace @{ gPCUserExtensionNames = $extensions }
"  extension utilisateur declaree"

# ------------------------------------------------- increment de la version
# La version utilisateur occupe les 16 bits de poids fort ; les postes ne
# rechargent la GPO que si ce compteur bouge, et GPT.ini doit rester aligne
# sur l'attribut AD sous peine d'incoherence silencieuse.

# Transtypages explicites : [math]::Floor renvoie un double, et le produit
# devient un Decimal que Set-ADObject refuse ("Type non valide System.Decimal").
# Pire : l'echec survient APRES l'ecriture de GPT.INI si l'ordre est inverse,
# ce qui desaligne les deux versions.
$version = [int]$objet.versionNumber
$vUser = [int][math]::Floor($version / 65536)
$vMachine = [int]($version -band 0xFFFF)
$nouvelle = [int](($vUser + 1) * 65536 + $vMachine)

Set-ADObject -Server $pdc -Identity $objet.DistinguishedName -Replace @{ versionNumber = $nouvelle }

$gptIni = "$racine\GPT.INI"
if (Test-Path $gptIni) {
    (Get-Content $gptIni) -replace '^Version=.*', "Version=$nouvelle" | Set-Content $gptIni -Encoding ASCII
} else {
    "[General]`r`nVersion=$nouvelle" | Set-Content $gptIni -Encoding ASCII
}
"  version $version -> $nouvelle (AD et GPT.INI alignes)"

# ------------------------------------------------------------- verification

"--- verification ---"
$rapport = Get-GPOReport -Name $Nom -ReportType Xml -Server $pdc
if ($rapport -match 'OccupationHeartbeat') {
    "  la console relit bien la preference : OccupationHeartbeat present dans le rapport"
} else {
    "  ATTENTION : la preference n'apparait pas dans le rapport GPMC"
}
# Le rapport GPMC expose aussi les liens hors OU (domaine et sites).
[xml]$rapportXml = $rapport
$liens = @($rapportXml.SelectNodes("/*[local-name()='GPO']/*[local-name()='LinksTo']"))
if ($liens.Count) {
    "  Liaisons existantes : $($liens.Count). Aucune liaison modifiee par ce script."
} else {
    "  Aucune liaison signalee par le rapport GPMC."
}
