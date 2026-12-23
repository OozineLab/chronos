#Requires -Version 5.1
<# Prepare une reference a proposer en PR ; ne telecharge, n'installe ni n'execute Python. #>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $Archive,
    [Parameter(Mandatory)][string] $Sha256,
    [Parameter(Mandatory)][string] $Version,
    [Parameter(Mandatory)][string] $Sortie
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'python-integrite.ps1')
$Archive = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Archive)
$Sortie = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Sortie)
$reference = Nouvelle-ReferencePython $Archive $Sha256 $Version
$json = ($reference | ConvertTo-Json -Depth 5).Replace("`r`n", "`n") + "`n"
$octets = (New-Object Text.UTF8Encoding $false).GetBytes($json)
# Creation exclusive : aucune reference existante n'est ecrasee par cet outil.
$flux = [IO.File]::Open($Sortie, [IO.FileMode]::CreateNew)
try { $flux.Write($octets, 0, $octets.Length) } finally { $flux.Dispose() }
Write-Host 'Reference preparee : relire la provenance, les empreintes et les URL en PR avant utilisation.'
