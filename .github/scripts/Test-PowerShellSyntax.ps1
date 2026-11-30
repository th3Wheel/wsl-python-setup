#Requires -Version 5.1
<#
.SYNOPSIS
    Parses every .ps1 and .psd1 file in the repository with the parser of the running PowerShell,
    and fails on any parse error.

.DESCRIPTION
    Only reads files. CI runs it in Windows PowerShell 5.1 and in PowerShell 7, so a file that only
    one of them can parse fails the build. Errors are printed as GitHub annotations with file and line.

.PARAMETER Path
    Folder to search, recursively, hidden folders such as .github included. Defaults to the repository
    root. .git is skipped.

.EXAMPLE
    .\.github\scripts\Test-PowerShellSyntax.ps1
#>
[CmdletBinding()]
param(
    [ValidateNotNullOrEmpty()]
    [string] $Path = ([IO.Path]::GetFullPath((Join-Path -Path $PSScriptRoot -ChildPath '../..')))
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$root = (Resolve-Path -LiteralPath $Path).ProviderPath.TrimEnd('\', '/')
$files = @(Get-ChildItem -LiteralPath $root -Recurse -File -Force |
        Where-Object -FilterScript { ($_.Extension -in @('.ps1', '.psd1')) -and ($_.FullName -notmatch '[\\/]\.git[\\/]') } |
        Sort-Object -Property FullName)
if ($files.Count -eq 0) {
    throw "No .ps1 or .psd1 file found under $root."
}

$failed = 0
foreach ($file in $files) {
    $tokens = $null
    $parseErrors = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$parseErrors)
    $relative = $file.FullName.Substring($root.Length).TrimStart('\', '/') -replace '\\', '/'
    if ($parseErrors.Count -eq 0) {
        Write-Output "OK  $relative"
        continue
    }
    $failed++
    foreach ($parseError in $parseErrors) {
        $message = $parseError.Message -replace '\r?\n', ' '
        Write-Output ('::error file={0},line={1},col={2}::{3}: {4}' -f $relative, $parseError.Extent.StartLineNumber,
            $parseError.Extent.StartColumnNumber, $parseError.ErrorId, $message)
    }
}

Write-Output ('Parsed {0} files with PowerShell {1}; {2} of them with errors.' -f $files.Count, $PSVersionTable.PSVersion, $failed)
if ($failed -gt 0) { exit 1 }
exit 0
