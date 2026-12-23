@echo off
REM ---------------------------------------------------------------------
REM  Desinstallation de Chronos : ouvre l'assistant sur la desinstallation
REM
REM  Retire le collecteur, ses taches, l'export des salles, le code et
REM  Python de cette machine, et la GPO des postes du domaine. La base de
REM  mesures n'est supprimee que si on le demande. Tout est confirme avant.
REM ---------------------------------------------------------------------
title Chronos - Desinstallation
cd /d "%~dp0"

powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ArgumentList '-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File \"%~dp0outils\assistant-chronos.ps1\" -Desinstaller'"
if errorlevel 1 (
    echo.
    echo   L'autorisation d'administrateur a ete refusee : rien n'a ete modifie.
    echo.
    pause
    exit /b 1
)
