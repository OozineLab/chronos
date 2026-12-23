@echo off
REM ---------------------------------------------------------------------
REM  Deploiement sur les postes
REM
REM  Cinquieme etape, A LANCER DEPUIS LA COPIE DU SITE, avec un compte
REM  administrateur du domaine : depose le battement dans NETLOGON et cree
REM  la GPO chronos. Elle n'est liee a aucune unite : choisir les salles
REM  reste une decision humaine.
REM
REM  Aucune elevation : les ecritures passent par le reseau, avec les droits
REM  du compte du domaine.
REM ---------------------------------------------------------------------
title Chronos - Deploiement sur les postes
cd /d "%~dp0"

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0outils\deployer-postes.ps1" %*

REM La fenetre reste ouverte : le resultat doit pouvoir etre lu, et une
REM erreur ne doit pas disparaitre avec la fenetre.
echo.
pause
