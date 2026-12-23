@echo off
REM ---------------------------------------------------------------------
REM  Copie du site
REM
REM  Troisieme etape : produit, a cote du projet, la copie adaptee au site a
REM  partir de site.psd1, puis ouvre son dossier. L'etape 4 se lance depuis
REM  cette copie.
REM
REM  -ExecutionPolicy Bypass vaut pour cette execution seulement : aucun
REM  reglage de la machine n'est modifie.
REM ---------------------------------------------------------------------
title Chronos - Copie du site
cd /d "%~dp0"

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0outils\produire-copie.ps1" %*

REM La fenetre reste ouverte : le resultat doit pouvoir etre lu, et une
REM erreur ne doit pas disparaitre avec la fenetre.
echo.
pause
