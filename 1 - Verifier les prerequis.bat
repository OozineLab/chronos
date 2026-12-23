@echo off
REM ---------------------------------------------------------------------
REM  Verification des prerequis
REM
REM  Premiere etape d'une installation, en lecture seule : peut-on installer
REM  ici, et avec quels reglages ?
REM
REM  Un .ps1 double-clique s'ouvre dans un editeur, et un Windows neuf
REM  bloque les scripts : ce lanceur regle les deux, pour cette execution
REM  seulement (-ExecutionPolicy Bypass ne modifie aucun reglage de la
REM  machine). Il se place aussi a la racine du projet.
REM ---------------------------------------------------------------------
title Chronos - Verification des prerequis
cd /d "%~dp0"

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0outils\verifier-prerequis.ps1" %*

REM La fenetre reste ouverte : le resultat doit pouvoir etre lu, et une
REM erreur ne doit pas disparaitre avec la fenetre.
echo.
pause
