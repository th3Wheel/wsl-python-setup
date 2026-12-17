#Requires -Version 5.1
# WindowsIntegration: CI ONLY. Changes ACLs of throwaway folders under RUNNER_TEMP on a GitHub-hosted runner.
# It skips itself everywhere else (see Test-CiWindowsRunner). Never run it on your own PC.
Set-StrictMode -Version Latest

BeforeDiscovery {
    . (Join-Path -Path $PSScriptRoot -ChildPath 'TestHelpers.ps1')
    $script:SkipIntegration = -not (Test-CiWindowsRunner)
}

Describe 'Protect-WslRoot (Option B folder)' -Tag 'WindowsIntegration' -Skip:$script:SkipIntegration {
    BeforeAll {
        $script:Root = ''
        . (Join-Path -Path $PSScriptRoot -ChildPath 'TestHelpers.ps1')
        Confirm-CiWindowsRunner
        . (Get-SetupScriptPath)
        $script:Root = Initialize-CiScratchFolder -Prefix 'wslpy-root'
        $script:UserSid = Get-CurrentUserSid
        $script:Allowed = @('S-1-5-18', 'S-1-5-32-544', $script:UserSid) | Sort-Object
        # The runner's own folders above RUNNER_TEMP may be open to other accounts; the next Describe checks that part.
        Mock Assert-WslRootAncestor {}

        function Get-TreeSddl {
            [CmdletBinding()]
            [OutputType([string[]])]
            param([Parameter(Mandatory)] [string[]] $Path)
            return [string[]]@($Path | ForEach-Object -Process { '{0}={1}' -f $_, (Get-AclSummary -Path $_).Sddl })
        }

        function Build-PlainTree {
            [CmdletBinding()]
            [OutputType([string])]
            param([Parameter(Mandatory)] [string] $Name)
            $path = Join-Path -Path $script:Root -ChildPath $Name
            $null = New-Item -ItemType Directory -Path (Join-Path -Path $path -ChildPath 'Debian')
            $null = New-Item -ItemType Directory -Path (Join-Path -Path $path -ChildPath 'crashes')
            Set-Content -LiteralPath (Join-Path -Path $path -ChildPath 'Debian\ext4.vhdx') -Value 'placeholder'
            Set-Content -LiteralPath (Join-Path -Path $path -ChildPath 'swap.vhdx') -Value 'placeholder'
            return $path
        }
    }

    AfterAll {
        Clear-CiScratchFolder -Path $script:Root
    }

    It 'creates a new WslRoot and its missing parents, all open only to you, SYSTEM and Administrators' {
        $path = Join-Path -Path $script:Root -ChildPath 'new-parent\inner\WSL'
        Protect-WslRoot -Path $path
        Should -Invoke Assert-WslRootAncestor -Times 1 -Exactly
        $summary = Get-AclSummary -Path $path
        $summary.Protected | Should -BeTrue
        $summary.Owner | Should -Be $script:UserSid
        @($summary.Rules | ForEach-Object -Process { $_.Sid } | Sort-Object -Unique) | Should -Be $script:Allowed
        Test-WslRootLocked -Path $path | Should -BeTrue
        Test-WslRootLocked -Path (Join-Path -Path $script:Root -ChildPath 'new-parent') | Should -BeTrue
        Test-WslRootLocked -Path (Join-Path -Path $script:Root -ChildPath 'new-parent\inner') | Should -BeTrue
    }

    It 'leaves an already locked WslRoot exactly as it is' {
        $path = Join-Path -Path $script:Root -ChildPath 'locked\WSL'
        Protect-WslRoot -Path $path
        $before = (Get-AclSummary -Path $path).Sddl
        Protect-WslRoot -Path $path
        (Get-AclSummary -Path $path).Sddl | Should -BeExactly $before
    }

    It 'locks a clean existing WslRoot and makes every entry inherit from it' {
        $path = Build-PlainTree -Name 'clean'
        # An explicit extra rule and inheritance off on Debian, as a stray tool might leave them.
        $output = & icacls.exe (Join-Path -Path $path -ChildPath 'Debian') /inheritance:d /grant '*S-1-5-32-545:(OI)(CI)R' 2>&1
        $LASTEXITCODE | Should -Be 0 -Because "$output"
        Test-WslRootLocked -Path $path | Should -BeFalse

        Protect-WslRoot -Path $path
        Test-WslRootLocked -Path $path | Should -BeTrue
        foreach ($entry in @(Get-ChildItem -LiteralPath $path -Recurse -Force)) {
            $summary = Get-AclSummary -Path $entry.FullName
            $summary.Protected | Should -BeFalse -Because "$($entry.FullName) must inherit from WslRoot"
            foreach ($rule in $summary.Rules) {
                $script:Allowed | Should -Contain $rule.Sid -Because "$($entry.FullName) has a rule for $($rule.Sid)"
            }
        }
        Get-Content -LiteralPath (Join-Path -Path $path -ChildPath 'Debian\ext4.vhdx') | Should -Be 'placeholder'
    }

    It 'finishes the reset inside a WslRoot that an interrupted run already locked' {
        $path = Build-PlainTree -Name 'half-reset'
        Protect-WslRoot -Path $path
        $debian = Join-Path -Path $path -ChildPath 'Debian'
        $disk = Join-Path -Path $path -ChildPath 'Debian\ext4.vhdx'
        # As if an earlier run had locked WslRoot and stopped before it reset these entries.
        $output = & icacls.exe $debian /inheritance:d /grant '*S-1-5-32-545:(OI)(CI)R' 2>&1
        $LASTEXITCODE | Should -Be 0 -Because "$output"
        $output = & icacls.exe $disk /grant '*S-1-5-32-545:R' 2>&1
        $LASTEXITCODE | Should -Be 0 -Because "$output"
        Test-WslRootLocked -Path $path | Should -BeTrue
        $untouched = @((Join-Path -Path $path -ChildPath 'crashes'), (Join-Path -Path $path -ChildPath 'swap.vhdx'))
        $before = Get-TreeSddl -Path $untouched

        Protect-WslRoot -Path $path
        foreach ($entry in @(Get-ChildItem -LiteralPath $path -Recurse -Force)) {
            $summary = Get-AclSummary -Path $entry.FullName
            $summary.Protected | Should -BeFalse -Because "$($entry.FullName) must inherit from WslRoot"
            foreach ($rule in $summary.Rules) {
                $script:Allowed | Should -Contain $rule.Sid -Because "$($entry.FullName) has a rule for $($rule.Sid)"
            }
        }
        Get-TreeSddl -Path $untouched | Should -Be $before -Because 'entries that already inherit cleanly are left alone'
    }

    It 'refuses a WslRoot with a junction inside and changes no permission' {
        $path = Build-PlainTree -Name 'with-junction'
        $victim = Join-Path -Path $script:Root -ChildPath 'victim'
        $null = New-Item -ItemType Directory -Path $victim
        Set-Content -LiteralPath (Join-Path -Path $victim -ChildPath 'keep.txt') -Value 'keep'
        $link = Join-Path -Path $path -ChildPath 'Debian\link'
        $null = New-Item -ItemType Junction -Path $link -Target $victim
        $watched = @($path, (Join-Path -Path $path -ChildPath 'Debian'), (Join-Path -Path $path -ChildPath 'crashes'),
            (Join-Path -Path $path -ChildPath 'swap.vhdx'), $victim, (Join-Path -Path $victim -ChildPath 'keep.txt'))
        $before = Get-TreeSddl -Path $watched

        { Protect-WslRoot -Path $path } | Should -Throw -ExpectedMessage '*is a link*'
        Get-TreeSddl -Path $watched | Should -Be $before
        Get-Content -LiteralPath (Join-Path -Path $victim -ChildPath 'keep.txt') | Should -Be 'keep'
    }

    It 'refuses a WslRoot that is itself a junction' {
        $target = Join-Path -Path $script:Root -ChildPath 'root-target'
        $null = New-Item -ItemType Directory -Path $target
        $before = (Get-AclSummary -Path $target).Sddl
        $path = Join-Path -Path $script:Root -ChildPath 'root-junction'
        $null = New-Item -ItemType Junction -Path $path -Target $target
        { Protect-WslRoot -Path $path } | Should -Throw -ExpectedMessage '*is a link or a file*'
        (Get-AclSummary -Path $target).Sddl | Should -BeExactly $before
    }

    It 'refuses an entry owned by another account and changes no permission' {
        $path = Build-PlainTree -Name 'foreign-entry'
        $crashes = Join-Path -Path $path -ChildPath 'crashes'
        $output = & icacls.exe $crashes /setowner '*S-1-5-32-545' 2>&1
        if ($LASTEXITCODE -ne 0 -or (Get-AclSummary -Path $crashes).Owner -ne 'S-1-5-32-545') {
            Set-ItResult -Skipped -Because "this runner could not give the folder another owner ($output)"
            return
        }
        $before = Get-TreeSddl -Path @($path, $crashes)
        { Protect-WslRoot -Path $path } | Should -Throw -ExpectedMessage '*owned by someone else*'
        Get-TreeSddl -Path @($path, $crashes) | Should -Be $before
    }
}

Describe 'Assert-WslRootAncestor (folders on the way to WslRoot)' -Tag 'WindowsIntegration' -Skip:$script:SkipIntegration {
    BeforeAll {
        $script:Root = ''
        . (Join-Path -Path $PSScriptRoot -ChildPath 'TestHelpers.ps1')
        Confirm-CiWindowsRunner
        . (Get-SetupScriptPath)
        # Full path, so the folder names in the messages match exactly.
        $script:Root = [IO.Path]::GetFullPath((Initialize-CiScratchFolder -Prefix 'wslpy-ancestor'))
        $script:UserSid = Get-CurrentUserSid
    }

    AfterAll {
        Clear-CiScratchFolder -Path $script:Root
    }

    It 'refuses a WslRoot below a junction, before anything is created or changed' {
        $target = Join-Path -Path $script:Root -ChildPath 'link-target'
        $null = New-Item -ItemType Directory -Path $target
        $before = (Get-AclSummary -Path $target).Sddl
        $link = Join-Path -Path $script:Root -ChildPath 'link'
        $null = New-Item -ItemType Junction -Path $link -Target $target
        $path = Join-Path -Path $link -ChildPath 'WSL'

        { Protect-WslRoot -Path $path } | Should -Throw -ExpectedMessage "*inside $link, which is a link*"
        Test-Path -LiteralPath (Join-Path -Path $target -ChildPath 'WSL') | Should -BeFalse
        (Get-AclSummary -Path $target).Sddl | Should -BeExactly $before
    }

    It 'refuses a WslRoot below a junction further up, even when the folders in between exist' {
        $target = Join-Path -Path $script:Root -ChildPath 'deep-target'
        $null = New-Item -ItemType Directory -Path (Join-Path -Path $target -ChildPath 'inner')
        $link = Join-Path -Path $script:Root -ChildPath 'deep-link'
        $null = New-Item -ItemType Junction -Path $link -Target $target
        $path = Join-Path -Path $link -ChildPath 'inner\WSL'

        { Protect-WslRoot -Path $path } | Should -Throw -ExpectedMessage "*inside $link, which is a link*"
        Test-Path -LiteralPath (Join-Path -Path $target -ChildPath 'inner\WSL') | Should -BeFalse
    }

    It 'refuses a WslRoot inside a folder that Users can change, naming that folder' {
        $open = Join-Path -Path $script:Root -ChildPath 'open-parent'
        $null = New-Item -ItemType Directory -Path $open
        $output = & icacls.exe $open /grant '*S-1-5-32-545:(OI)(CI)M' 2>&1
        $LASTEXITCODE | Should -Be 0 -Because "$output"
        $before = (Get-AclSummary -Path $open).Sddl
        $path = Join-Path -Path $open -ChildPath 'WSL'

        { Protect-WslRoot -Path $path } | Should -Throw -ExpectedMessage "*inside $open, which accounts other than you*"
        Test-Path -LiteralPath $path | Should -BeFalse
        (Get-AclSummary -Path $open).Sddl | Should -BeExactly $before
    }

    It 'accepts a parent that only you, SYSTEM and Administrators can change' {
        $locked = Join-Path -Path $script:Root -ChildPath 'locked-parent'
        New-LockedDirectory -Path $locked -Acl (Get-WslRootAcl)
        $allowed = @('S-1-5-18', 'S-1-5-32-544', $script:UserSid)
        Test-FolderLocked -Path $locked -AllowedSid $allowed | Should -BeTrue
        Test-FolderLocked -Path $locked | Should -BeFalse -Because 'without -AllowedSid only SYSTEM and Administrators count'

        $output = & icacls.exe $locked /grant '*S-1-5-32-545:(OI)(CI)M' 2>&1
        $LASTEXITCODE | Should -Be 0 -Because "$output"
        Test-FolderLocked -Path $locked -AllowedSid $allowed | Should -BeFalse
    }
}
