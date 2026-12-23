@echo off
REM ---------------------------------------------------------------------
REM  Installation du collecteur
REM
REM  Quatrieme etape, A LANCER DEPUIS LA COPIE DU SITE (etape 3) : installe le
REM  collecteur sur cette machine. Windows demande l'autorisation
REM  d'administrateur : l'installation cree des taches sous le compte systeme.
REM
REM  La fenetre d'administrateur reste ouverte a la fin pour lire le resultat.
REM ---------------------------------------------------------------------
title Chronos - Installation du collecteur
cd /d "%~dp0"

REM Une seule elevation, dans une nouvelle fenetre : -NoExit la garde ouverte,
REM sinon le compte rendu disparaitrait avec elle.
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Process powershell.exe -Verb RunAs -ArgumentList '-NoProfile -ExecutionPolicy Bypass -NoExit -File \"%~dp0outils\installer-collecteur.ps1\"'"
if errorlevel 1 (
    echo.
    echo   L'autorisation d'administrateur a ete refusee : rien n'a ete installe.
    echo.
    pause
    exit /b 1
)
echo   L'installation continue dans la fenetre d'administrateur.

REM Cette fenetre-ci se ferme seule : le resultat est dans l'autre.
timeout /t 5 >nul
