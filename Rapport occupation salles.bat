@echo off
REM ---------------------------------------------------------------------
REM  Rapport d'occupation des salles
REM
REM  Genere le rapport sur le collecteur, le depose sur le Bureau en PDF
REM  et en CSV, puis ouvre le PDF.
REM
REM  Il cherche rapport.ps1 a cote de lui. Pour l'ouvrir depuis le Bureau,
REM  y creer un RACCOURCI vers ce fichier ; si on le copie seul, indiquer
REM  ci-dessous le dossier du projet : set "PROJET=C:\dossier\du\projet"
REM ---------------------------------------------------------------------
title Rapport d'occupation des salles

set "PROJET=%~dp0."

if not exist "%PROJET%\rapport.ps1" (
    echo.
    echo   Script introuvable : %PROJET%\rapport.ps1
    echo   Corriger la ligne "set PROJET=" en tete de ce fichier.
    echo.
    pause
    exit /b 1
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PROJET%\rapport.ps1" -Destination "%USERPROFILE%\Desktop" %*

if errorlevel 1 (
    echo.
    echo   La generation a echoue. Le collecteur est-il joignable en SSH ?
    echo.
)

echo.
pause
