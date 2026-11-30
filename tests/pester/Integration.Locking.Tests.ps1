#Requires -Version 5.1
# WindowsIntegration: CI ONLY. Changes ACLs of throwaway folders under RUNNER_TEMP on a GitHub-hosted runner.
# It skips itself everywhere else (see Test-CiWindowsRunner). Never run it on your own PC.
Set-StrictMode -Version Latest

BeforeDiscovery {
    . (Join-Path -Path $PSScriptRoot -ChildPath 'TestHelpers.ps1')
    $script:SkipIntegration = -not (Test-CiWindowsRunner)
}

Describe 'Locked work folders (New-LockedDirectory, Initialize-LockedFolder)' -Tag 'WindowsIntegration' -Skip:$script:SkipIntegration {
    BeforeAll {
        $script:Root = ''
        . (Join-Path -Path $PSScriptRoot -ChildPath 'TestHelpers.ps1')
        Confirm-CiWindowsRunner
        . (Get-SetupScriptPath)
        $script:Root = Initialize-CiScratchFolder -Prefix 'wslpy-lock'
        $script:TrustedSet = @('S-1-5-18', 'S-1-5-32-544')

        function Confirm-LockedAcl {
            [CmdletBinding()]
            param([Parameter(Mandatory)] [string] $Path)
            $summary = Get-AclSummary -Path $Path
            $summary.Protected | Should -BeTrue -Because "$Path must not inherit permissions"
            $summary.Owner | Should -Be 'S-1-5-32-544' -Because "$Path must be owned by Administrators"
            @($summary.Rules | ForEach-Object -Process { $_.Sid } | Sort-Object -Unique) | Should -Be $script:TrustedSet
            foreach ($rule in $summary.Rules) {
                $rule.Type | Should -Be 'Allow'
                $rule.Inherited | Should -BeFalse
                $rule.Rights | Should -Be 'FullControl'
            }
            Test-FolderLocked -Path $Path | Should -BeTrue
        }

        function Grant-UsersModify {
            [CmdletBinding()]
            param([Parameter(Mandatory)] [string] $Path)
            $output = & icacls.exe $Path /grant '*S-1-5-32-545:(OI)(CI)M' 2>&1
            if ($LASTEXITCODE -ne 0) { throw "icacls /grant failed: $output" }
        }
    }

    AfterAll {
        Clear-CiScratchFolder -Path $script:Root
    }

    It 'New-LockedDirectory creates the folder with only SYSTEM and Administrators, owned by Administrators' {
        $path = Join-Path -Path $script:Root -ChildPath 'new-locked'
        New-LockedDirectory -Path $path -Acl (Get-LockedFolderAcl)
        Test-Path -LiteralPath $path -PathType Container | Should -BeTrue
        Confirm-LockedAcl -Path $path
    }

    It 'Initialize-LockedFolder creates a missing folder and moves nothing aside' {
        $path = Join-Path -Path $script:Root -ChildPath 'missing'
        Initialize-LockedFolder -Path $path | Should -BeExactly ''
        Confirm-LockedAcl -Path $path
    }

    It 'Initialize-LockedFolder keeps a folder that is already locked, with its content' {
        $path = Join-Path -Path $script:Root -ChildPath 'already-locked'
        New-LockedDirectory -Path $path -Acl (Get-LockedFolderAcl)
        Set-Content -LiteralPath (Join-Path -Path $path -ChildPath 'state.json') -Value '{}'
        Initialize-LockedFolder -Path $path | Should -BeExactly ''
        Test-Path -LiteralPath (Join-Path -Path $path -ChildPath 'state.json') | Should -BeTrue
        Confirm-LockedAcl -Path $path
    }

    It 'renames aside, unopened, a folder that other users can change' {
        $path = Join-Path -Path $script:Root -ChildPath 'loose'
        $null = New-Item -ItemType Directory -Path $path
        Set-Content -LiteralPath (Join-Path -Path $path -ChildPath 'planted.txt') -Value 'planted'
        Grant-UsersModify -Path $path
        Test-FolderLocked -Path $path | Should -BeFalse

        $aside = Initialize-LockedFolder -Path $path
        $aside | Should -BeLike "$path.untrusted-*"
        Get-Content -LiteralPath (Join-Path -Path $aside -ChildPath 'planted.txt') | Should -Be 'planted'
        @(Get-ChildItem -LiteralPath $path -Force).Count | Should -Be 0
        Confirm-LockedAcl -Path $path
    }

    It 'renames aside a folder owned by another account, even with a locked ACL' {
        $path = Join-Path -Path $script:Root -ChildPath 'foreign-owner'
        New-LockedDirectory -Path $path -Acl (Get-LockedFolderAcl)
        # Needs SeRestorePrivilege, which icacls enables for an elevated administrator.
        $output = & icacls.exe $path /setowner '*S-1-5-32-545' 2>&1
        if ($LASTEXITCODE -ne 0 -or (Get-AclSummary -Path $path).Owner -ne 'S-1-5-32-545') {
            Set-ItResult -Skipped -Because "this runner could not give the folder another owner ($output)"
            return
        }
        Test-FolderLocked -Path $path | Should -BeFalse

        $aside = Initialize-LockedFolder -Path $path
        $aside | Should -BeLike "$path.untrusted-*"
        (Get-AclSummary -Path $aside).Owner | Should -Be 'S-1-5-32-545'
        Confirm-LockedAcl -Path $path
    }

    It 'renames aside a junction, never its target' {
        $target = Join-Path -Path $script:Root -ChildPath 'junction-target'
        $null = New-Item -ItemType Directory -Path $target
        Set-Content -LiteralPath (Join-Path -Path $target -ChildPath 'keep.txt') -Value 'keep'
        $targetSddl = (Get-AclSummary -Path $target).Sddl
        $path = Join-Path -Path $script:Root -ChildPath 'junction'
        $null = New-Item -ItemType Junction -Path $path -Target $target

        $aside = Initialize-LockedFolder -Path $path
        $aside | Should -BeLike "$path.untrusted-*"
        ((Get-PathAttribute -Path $aside) -band [IO.FileAttributes]::ReparsePoint) | Should -Not -Be 0
        Get-Content -LiteralPath (Join-Path -Path $target -ChildPath 'keep.txt') | Should -Be 'keep'
        (Get-AclSummary -Path $target).Sddl | Should -BeExactly $targetSddl
        ((Get-PathAttribute -Path $path) -band [IO.FileAttributes]::ReparsePoint) | Should -Be 0
        Confirm-LockedAcl -Path $path
    }

    It 'Initialize-StateFolder re-applies the ACL, dropping read access added later' {
        $script:StateDir = Join-Path -Path $script:Root -ChildPath 'WslPythonSetup'
        Initialize-StateFolder
        Confirm-LockedAcl -Path $script:StateDir
        $output = & icacls.exe $script:StateDir /grant '*S-1-5-32-545:(OI)(CI)R' 2>&1
        $LASTEXITCODE | Should -Be 0 -Because "$output"
        Test-FolderLocked -Path $script:StateDir | Should -BeTrue -Because 'read access alone does not let others change it'
        Initialize-StateFolder
        Confirm-LockedAcl -Path $script:StateDir
    }

    It 'Copy-SetupPayload copies the script and playbook into locked folders, and again on a re-run' {
        $script:PayloadDir = Join-Path -Path $script:Root -ChildPath 'payload-test\payload'
        $null = New-Item -ItemType Directory -Path (Split-Path -Path $script:PayloadDir -Parent)
        $script:PayloadScriptPath = Join-Path -Path $script:PayloadDir -ChildPath 'Install-WslPython.ps1'
        $script:PlaybookPath = Join-Path -Path $script:PayloadDir -ChildPath 'ansible\wsl-python.yml'
        $sourcePlaybook = Join-Path -Path (Get-RepoRootPath) -ChildPath 'ansible\wsl-python.yml'

        foreach ($run in 1..2) {
            Copy-SetupPayload
            Confirm-LockedAcl -Path $script:PayloadDir
            Confirm-LockedAcl -Path (Join-Path -Path $script:PayloadDir -ChildPath 'ansible')
            (Get-FileHash -LiteralPath $script:PayloadScriptPath).Hash | Should -Be (Get-FileHash -LiteralPath (Get-SetupScriptPath)).Hash
            (Get-FileHash -LiteralPath $script:PlaybookPath).Hash | Should -Be (Get-FileHash -LiteralPath $sourcePlaybook).Hash
        }
    }
}
