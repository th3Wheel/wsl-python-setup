#Requires -Version 7.2
<#
.SYNOPSIS
    CI helper: saves the pinned Pester and PSScriptAnalyzer versions from the PowerShell Gallery
    into one folder, and checks their Authenticode signatures.

.DESCRIPTION
    Saves (does not install) the modules, so nothing is added to any module path of the machine.
    The CI jobs put the folder first on PSModulePath for both Windows PowerShell 5.1 and PowerShell 7.
    Uses Save-PSResource (PSResourceGet) and falls back to Save-Module (PowerShellGet).

.PARAMETER Path
    Folder to save the modules into. Created if missing.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string] $Path
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Exact versions. Bump them on purpose, in their own commit.
$modules = [ordered]@{
    'Pester'           = '5.7.1'
    'PSScriptAnalyzer' = '1.24.0'
}

$null = New-Item -ItemType Directory -Path $Path -Force
$usePSResourceGet = $null -ne (Get-Command -Name 'Save-PSResource' -ErrorAction SilentlyContinue)

foreach ($name in $modules.Keys) {
    $version = $modules[$name]
    if ($usePSResourceGet) {
        Save-PSResource -Name $name -Version $version -Repository 'PSGallery' -TrustRepository -Path $Path
    }
    else {
        Save-Module -Name $name -RequiredVersion $version -Repository 'PSGallery' -Path $Path
    }

    $moduleRoot = Join-Path -Path $Path -ChildPath (Join-Path -Path $name -ChildPath $version)
    $manifest = Join-Path -Path $moduleRoot -ChildPath "$name.psd1"
    if (-not (Test-Path -LiteralPath $manifest -PathType Leaf)) {
        throw "$name $version was not saved to $moduleRoot."
    }
    $signatures = @(Get-ChildItem -LiteralPath $moduleRoot -File | Where-Object -FilterScript { $_.Extension -in '.psd1', '.psm1' } |
            ForEach-Object -Process { Get-AuthenticodeSignature -LiteralPath $_.FullName })
    $valid = @($signatures | Where-Object -FilterScript { $_.Status -eq 'Valid' })
    if ($valid.Count -eq 0) {
        throw "$name ${version}: no valid Authenticode signature on its .psd1 or .psm1 files."
    }
    foreach ($signature in $valid) {
        Write-Output ('{0} {1}: {2} signed by {3}' -f $name, $version, (Split-Path -Path $signature.Path -Leaf), $signature.SignerCertificate.Subject)
    }
}
