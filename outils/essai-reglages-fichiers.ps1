#Requires -Version 5.1
# Relais conserve pour les commandes existantes et le workflow GitHub.
& (Join-Path (Split-Path $PSScriptRoot) 'tests/essai-reglages-fichiers.ps1') @args
exit $LASTEXITCODE
