"""Choix du perimetre de retrait : vrais blocs PowerShell sans WinForms ni AD."""
import json
from pathlib import Path
import shutil
import subprocess
import unittest

RACINE = Path(__file__).resolve().parents[1]
POWERSHELL = shutil.which("powershell.exe")

SCRIPT = r"""
param([string] $Racine, [string] $Choix)
$ErrorActionPreference = 'Stop'
if ($Choix -like 'param-*') {
    $arbre = [Management.Automation.Language.Parser]::ParseFile(
        (Join-Path $Racine 'outils\assistant-chronos.ps1'), [ref]$null, [ref]$null)
    $fonction = $arbre.Find({ param($n)
        $n -is [Management.Automation.Language.FunctionDefinitionAst] -and
        $n.Name -eq 'Parametres-Action'
    }, $true)
    if (-not $fonction) { throw 'Parametres introuvables' }
    Invoke-Expression $fonction.Extent.Text
    $script:etat = @{ RetirerPostes = ($Choix -eq 'param-oui'); SupprimerDonnees = $false }
    Parametres-Action 'Desinstaller' | ConvertTo-Json -Compress
    exit 0
}
$arbre = [Management.Automation.Language.Parser]::ParseFile(
    (Join-Path $Racine 'outils\chronos-action.ps1'), [ref]$null, [ref]$null)
$bloc = @($arbre.EndBlock.Statements | Where-Object {
    $_ -is [Management.Automation.Language.AssignmentStatementAst] -and
    $_.Left.Extent.Text -eq '$actions[''Desinstaller'']'
})
if ($bloc.Count -ne 1) { throw 'Action introuvable' }
$actions = @{}
Invoke-Expression $bloc[0].Extent.Text
$script:appels = [Collections.Generic.List[string]]::new()
function Verifier-SiteLibre {}
function Section([string] $Titre) {
    if ($Titre -eq 'Rapport a la demande et icone du bureau') { throw 'FIN-DOMAINE' }
}
function Info {}
function Get-Module { $script:appels.Add('modules'); return 'FICTIF' }
function Test-AdminDomaine { $script:appels.Add('droits'); return $true }
function Import-Module { $script:appels.Add('import') }
function Get-ADDomain { $script:appels.Add('AD'); throw 'DOMAINE-CHOISI' }
$p = [pscustomobject]@{}
if ($Choix -ne 'absent') { $p | Add-Member RetirerPostes ($Choix -eq 'oui') }
try { & $actions.Desinstaller; throw 'Fin de phase non interceptee' }
catch {
    if ($_.Exception.Message -notmatch 'FIN-DOMAINE|DOMAINE-CHOISI') { throw }
}
# Le reste du retrait local n'est jamais execute dans cet essai.
ConvertTo-Json -InputObject @($script:appels) -Compress
"""


@unittest.skipUnless(POWERSHELL, "Windows PowerShell 5.1 requis")
class DesinstallationAction(unittest.TestCase):
    def appels(self, choix):
        # Les arguments sont transmis comme donnees a un scriptblock, sans
        # charger le point d'entree de l'application ni ses fonctions Windows.
        commande = "& {\n" + SCRIPT + "\n} '" + str(RACINE).replace("'", "''") + "' '" + choix + "'"
        resultat = subprocess.run([POWERSHELL, "-NoProfile", "-Command", commande],
                                  capture_output=True, text=True, timeout=20)
        self.assertEqual(resultat.returncode, 0, resultat.stderr)
        return json.loads(resultat.stdout)

    def test_serveur_seul_ne_consulte_pas_le_domaine(self):
        self.assertEqual(self.appels("non"), [])

    def test_ancien_parametrage_sans_choix_reste_local(self):
        self.assertEqual(self.appels("absent"), [])

    def test_retrait_des_postes_doit_etre_explicitement_choisi(self):
        self.assertEqual(self.appels("oui"), ["modules", "modules", "droits", "import", "AD"])

    def test_assistant_transmet_deux_choix_independants(self):
        for choix, attendu in (("param-non", False), ("param-oui", True)):
            with self.subTest(choix=choix):
                self.assertEqual(self.appels(choix),
                                 {"RetirerPostes": attendu, "SupprimerDonnees": False})


if __name__ == "__main__":
    unittest.main(verbosity=2)
