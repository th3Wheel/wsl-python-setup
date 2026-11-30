#Requires -Version 5.1
<#
.SYNOPSIS
    Runs the Pester 5 tests. By default only the Unit tests, which are safe on your PC.

.DESCRIPTION
    Unit tests touch nothing outside Pester's TestDrive: no ACLs, scheduled tasks, WSL or reboots.
    WindowsIntegration tests change ACLs under RUNNER_TEMP and register a throwaway scheduled task,
    so this script refuses them anywhere but a GitHub-hosted Windows runner (and each test file
    skips itself there too).

.PARAMETER Tag
    Unit (default) or WindowsIntegration. Run one tag per call, so each result file has its own count.

.PARAMETER OutputPath
    Optional path of an NUnit XML result file.

.EXAMPLE
    .\tests\pester\Invoke-PesterSuite.ps1 -Tag Unit
#>
[CmdletBinding()]
param(
    [ValidateSet('Unit', 'WindowsIntegration')]
    [string] $Tag = 'Unit',

    [string] $OutputPath = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path -Path $PSScriptRoot -ChildPath 'TestHelpers.ps1')
if ($Tag -eq 'WindowsIntegration' -and -not (Test-CiWindowsRunner)) {
    throw 'WindowsIntegration tests change ACLs and scheduled tasks, so they run only on a GitHub-hosted Windows runner. Use -Tag Unit here.'
}

# Windows PowerShell 5.1 ships Pester 3.4; these tests need Pester 5.
Import-Module -Name Pester -MinimumVersion 5.5.0 -ErrorAction Stop

$config = New-PesterConfiguration
$config.Run.Path = $PSScriptRoot
$config.Run.PassThru = $true
$config.Filter.Tag = @($Tag)
if ($Tag -eq 'Unit') { $config.Filter.ExcludeTag = @('WindowsIntegration') }
$config.Output.Verbosity = 'Detailed'
if ($OutputPath -ne '') {
    $config.TestResult.Enabled = $true
    $config.TestResult.OutputFormat = 'NUnitXml'
    $config.TestResult.OutputPath = $OutputPath
}

$result = Invoke-Pester -Configuration $config
Write-Output ('{0} on PowerShell {1}: {2} passed, {3} failed, {4} skipped.' -f $Tag, $PSVersionTable.PSVersion, $result.PassedCount, $result.FailedCount, $result.SkippedCount)
if ($result.Result -ne 'Passed') { exit 1 }
# A run where everything skipped itself proves nothing.
if ($result.PassedCount -eq 0) {
    Write-Output 'No test passed: they were all skipped or filtered out.'
    exit 1
}
exit 0
