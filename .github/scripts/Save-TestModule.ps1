#Requires -Version 7.2
<#
.SYNOPSIS
    CI helper: saves the pinned Pester and PSScriptAnalyzer versions from the PowerShell Gallery
    into one folder, and checks their Authenticode signatures.

.DESCRIPTION
    Saves (does not install) the modules, so nothing is added to any module path of the machine.
    The CI jobs put the folder first on PSModulePath for both Windows PowerShell 5.1 and PowerShell 7.
    Uses Save-PSResource (PSResourceGet) and falls back to Save-Module (PowerShellGet).
    Every .ps1, .psd1, .psm1 and .ps1xml file directly in each module's version folder (not in its
    subfolders, and not the DLLs) must have a Valid Authenticode signature from that module's expected
    signer; otherwise the script throws.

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

# Exact versions, and the subject of the certificate that signs each module's code files (as the
# PowerShell Gallery packages of these versions are signed). Bump them on purpose, in their own commit.
# [char]0x0161 is the s with caron in the Pester signer's name, kept out of the file as a literal so it
# stays ASCII.
$modules = [ordered]@{
    'Pester'           = @{
        Version = '5.7.1'
        Signer  = 'CN=Jakub Jare{0}, O=Jakub Jare{0}, L=Praha, C=CZ' -f [char]0x0161
    }
    'PSScriptAnalyzer' = @{
        Version = '1.24.0'
        Signer  = 'CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US'
    }
}
# Code files: every one of them directly in the module's version folder must be validly signed.
# .ps1xml is included because a types file can carry ScriptMethod and ScriptProperty code.
$codeExtensions = @('.ps1', '.psd1', '.psm1', '.ps1xml')

$null = New-Item -ItemType Directory -Path $Path -Force
$usePSResourceGet = $null -ne (Get-Command -Name 'Save-PSResource' -ErrorAction SilentlyContinue)

foreach ($name in $modules.Keys) {
    $version = $modules[$name].Version
    $expectedSigner = $modules[$name].Signer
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
    $codeFiles = @(Get-ChildItem -LiteralPath $moduleRoot -File |
            Where-Object -FilterScript { $_.Extension -in $codeExtensions } | Sort-Object -Property Name)
    if ($codeFiles.Count -eq 0) {
        throw "$name ${version}: no .ps1, .psd1, .psm1 or .ps1xml file in $moduleRoot to check."
    }
    $problems = [System.Collections.Generic.List[string]]::new()
    foreach ($file in $codeFiles) {
        $signature = Get-AuthenticodeSignature -LiteralPath $file.FullName
        $subject = if ($null -ne $signature.SignerCertificate) { [string]$signature.SignerCertificate.Subject } else { '(no certificate)' }
        Write-Output ('{0} {1}: {2} {3}, signed by {4}' -f $name, $version, $file.Name, $signature.Status, $subject)
        if ($signature.Status -ne [System.Management.Automation.SignatureStatus]::Valid) {
            $problems.Add(('{0} has signature status {1}' -f $file.Name, $signature.Status))
        }
        elseif ($subject -cne $expectedSigner) {
            $problems.Add(('{0} is signed by {1}, expected {2}' -f $file.Name, $subject, $expectedSigner))
        }
    }
    if ($problems.Count -gt 0) {
        throw ("$name ${version}: {0} of {1} code files failed the signature check: {2}." -f $problems.Count, $codeFiles.Count, ($problems -join '; '))
    }
}
