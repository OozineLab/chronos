@echo off
REM ---------------------------------------------------------------------
REM  Fiche du site
REM
REM  Deuxieme etape : pose les questions et ecrit site.psd1 a la racine du
REM  projet, avec les vraies valeurs de l'etablissement.
REM
REM  Un .ps1 double-clique s'ouvre dans un editeur, et un Windows neuf
REM  bloque les scripts : ce lanceur regle les deux, pour cette execution
REM  seulement (-ExecutionPolicy Bypass ne modifie aucun reglage de la
REM  machine). Il se place aussi a la racine du projet.
REM ---------------------------------------------------------------------
title Chronos - Fiche du site
cd /d "%~dp0"

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0outils\creer-fiche-site.ps1" %*

REM La fenetre reste ouverte : le resultat doit pouvoir etre lu, et une
REM erreur ne doit pas disparaitre avec la fenetre.
echo.
pause
