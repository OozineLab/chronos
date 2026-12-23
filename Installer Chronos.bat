@echo off
REM Un seul point d'entree : installation, mise a jour ou desinstallation.
setlocal
title Chronos - Installation
set "chronosDemarrage=%~dp0outils\demarrer-assistant.ps1"
if exist "%~dp0programme\outils\demarrer-assistant.ps1" set "chronosDemarrage=%~dp0programme\outils\demarrer-assistant.ps1"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%chronosDemarrage%"
if errorlevel 1 (
    echo.
    echo   L'assistant n'a pas demarre. Aucune installation n'a ete lancee.
    echo   Verifiez que tout le paquet est extrait, puis acceptez l'elevation.
    echo.
    pause
    exit /b 1
)
endlocal
