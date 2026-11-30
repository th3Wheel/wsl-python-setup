#Requires -Version 5.1
<#
.SYNOPSIS
    Shared helpers for the Pester tests. Dot-source it in BeforeDiscovery and BeforeAll.
.DESCRIPTION
    Defines functions only; it changes nothing.
#>
Set-StrictMode -Version Latest

function Get-SetupScriptPath {
    <#
    .SYNOPSIS
        Full path of Install-WslPython.ps1 at the repository root.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()
    return [IO.Path]::GetFullPath((Join-Path -Path $PSScriptRoot -ChildPath '../../Install-WslPython.ps1'))
}

function Get-RepoRootPath {
    <#
    .SYNOPSIS
        Full path of the repository root.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()
    return [IO.Path]::GetFullPath((Join-Path -Path $PSScriptRoot -ChildPath '../..'))
}

function Test-WindowsHost {
    <#
    .SYNOPSIS
        True on Windows (Windows PowerShell 5.1 always is; PowerShell 7 may not be).
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param()
    return ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT)
}

function Test-CiWindowsRunner {
    <#
    .SYNOPSIS
        True only on a GitHub-hosted Windows runner. WindowsIntegration tests skip themselves otherwise.
    .DESCRIPTION
        Those tests change ACLs, create folders under RUNNER_TEMP and register a scheduled
        task. A GitHub-hosted runner is a throwaway VM; your own PC (or a self-hosted runner) is not.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param()
    return ((Test-WindowsHost) -and
        $env:GITHUB_ACTIONS -eq 'true' -and
        $env:RUNNER_ENVIRONMENT -eq 'github-hosted' -and
        -not [string]::IsNullOrEmpty($env:RUNNER_TEMP))
}

function Confirm-CiWindowsRunner {
    <#
    .SYNOPSIS
        Throws unless this is a GitHub-hosted Windows runner. Second guard in each integration BeforeAll.
    #>
    [CmdletBinding()]
    param()
    if (-not (Test-CiWindowsRunner)) {
        throw 'WindowsIntegration tests run only on a GitHub-hosted Windows runner (GITHUB_ACTIONS=true, RUNNER_ENVIRONMENT=github-hosted).'
    }
}

function Initialize-CiScratchFolder {
    <#
    .SYNOPSIS
        Creates a uniquely named folder under RUNNER_TEMP and returns its path.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [string] $Prefix)
    Confirm-CiWindowsRunner
    $path = Join-Path -Path $env:RUNNER_TEMP -ChildPath ('{0}-{1}' -f $Prefix, [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $path
    return $path
}

function Clear-CiScratchFolder {
    <#
    .SYNOPSIS
        Deletes a folder made by Initialize-CiScratchFolder with cmd's rmdir, which never follows junctions.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)] [AllowEmptyString()] [string] $Path)
    if ($Path -eq '' -or [string]::IsNullOrEmpty($env:RUNNER_TEMP)) { return }
    if (-not $Path.StartsWith($env:RUNNER_TEMP, [StringComparison]::OrdinalIgnoreCase)) { return }
    if ((Test-Path -LiteralPath $Path) -and $PSCmdlet.ShouldProcess($Path, 'Delete test folder')) {
        # The runner is elevated, and Administrators keep full control of every locked folder.
        $null = & cmd.exe /d /c ('rmdir /s /q "{0}"' -f $Path) 2>&1
    }
}

function Get-TestSetting {
    <#
    .SYNOPSIS
        Returns a valid settings object (the shape Resolve-SetupSetting builds), with optional overrides.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([hashtable] $Override = @{})
    $settings = [pscustomobject]@{
        Option          = 'A'
        DevDriveLetter  = 'D'
        WslRoot         = ''
        DistroName      = 'Debian'
        LinuxUser       = 'tester'
        LinuxUserChosen = $true
        PythonVersions  = [string[]]@('3.14', '3.15')
        DefaultPython   = '3.14'
        GitUserName     = ''
        GitUserEmail    = ''
        UseDefaults     = $true
    }
    foreach ($key in $Override.Keys) { $settings.$key = $Override[$key] }
    return $settings
}

function Get-GivenParameter {
    <#
    .SYNOPSIS
        Returns the -Given hashtable the main block builds from the script's parameter defaults, with overrides.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([hashtable] $Override = @{})
    $given = @{
        Option         = 'A'
        DevDriveLetter = 'D'
        WslRoot        = ''
        DistroName     = 'Debian'
        LinuxUser      = $null
        PythonVersions = [string[]]@('3.14', '3.15')
        DefaultPython  = '3.14'
        GitUserName    = ''
        GitUserEmail   = ''
    }
    foreach ($key in $Override.Keys) { $given[$key] = $Override[$key] }
    return $given
}

function ConvertTo-LineList {
    <#
    .SYNOPSIS
        Turns strings into the List[string] that Merge-IniSetting edits in place.
    #>
    [CmdletBinding()]
    [OutputType([System.Collections.Generic.List[string]])]
    param([AllowEmptyCollection()] [AllowEmptyString()] [string[]] $Line = @())
    $list = New-Object -TypeName 'System.Collections.Generic.List[string]'
    foreach ($item in $Line) { $list.Add($item) }
    return , $list
}

function Get-AclSummary {
    <#
    .SYNOPSIS
        Returns protected flag, owner SID and the explicit Allow rules (SID and rights) of a path.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory)] [string] $Path)
    $acl = Get-Acl -LiteralPath $Path
    $sidType = [System.Security.Principal.SecurityIdentifier]
    $rules = @($acl.GetAccessRules($true, $true, $sidType) | ForEach-Object -Process {
            [pscustomobject]@{
                Sid       = $_.IdentityReference.Value
                Rights    = $_.FileSystemRights
                Type      = $_.AccessControlType
                Inherited = $_.IsInherited
                Flags     = $_.InheritanceFlags
            }
        })
    return [pscustomobject]@{
        Protected = $acl.AreAccessRulesProtected
        Owner     = $acl.GetOwner($sidType).Value
        Rules     = $rules
        Sddl      = $acl.Sddl
    }
}
