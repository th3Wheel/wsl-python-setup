@{
    # Run: Invoke-ScriptAnalyzer -Path .\Install-WslPython.ps1 -Settings .\PSScriptAnalyzerSettings.psd1
    Severity            = @('Error', 'Warning', 'Information')
    IncludeDefaultRules = $true
    Rules               = @{
        # Flags syntax that Windows PowerShell 5.1 or PowerShell 7.0 can't parse.
        PSUseCompatibleSyntax = @{
            Enable         = $true
            TargetVersions = @('5.1', '7.0')
        }
    }
}
