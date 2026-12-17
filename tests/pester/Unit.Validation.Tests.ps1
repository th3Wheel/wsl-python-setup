#Requires -Version 5.1
# Unit tests: safe on any machine. Nothing here touches files outside TestDrive, ACLs, tasks or WSL.
Set-StrictMode -Version Latest

BeforeDiscovery {
    # -Skip below calls Test-WindowsHost while Pester discovers the tests, before any BeforeAll runs.
    . (Join-Path -Path $PSScriptRoot -ChildPath 'TestHelpers.ps1')
}

BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath 'TestHelpers.ps1')
    . (Get-SetupScriptPath)
}

Describe 'Test-SetupSetting' -Tag 'Unit' {
    It 'accepts a valid Option A setting' {
        Test-SetupSetting -Settings (Get-TestSetting) | Should -BeTrue
    }

    It 'accepts a valid Option B setting' {
        $settings = Get-TestSetting -Override @{ Option = 'B'; WslRoot = 'D:\WSL' }
        Test-SetupSetting -Settings $settings | Should -BeTrue
    }

    Context 'Linux user name' {
        It 'accepts <Name>' -ForEach @(
            @{ Name = 'tester' }
            @{ Name = '_svc' }
            @{ Name = 'a' }
            @{ Name = 'a-b_c1' }
            @{ Name = ('a' * 32) }
        ) {
            Test-SetupSetting -Settings (Get-TestSetting -Override @{ LinuxUser = $Name }) | Should -BeTrue
        }

        It 'rejects <Name>' -ForEach @(
            @{ Name = 'Tester' }
            @{ Name = '1tester' }
            @{ Name = '-tester' }
            @{ Name = 'te ster' }
            @{ Name = 'te;ster' }
            @{ Name = 'x$(id)' }
            @{ Name = '' }
            @{ Name = ('a' * 33) }
            @{ Name = "tester`n" }
        ) {
            { Test-SetupSetting -Settings (Get-TestSetting -Override @{ LinuxUser = $Name }) } |
                Should -Throw -ExpectedMessage '*Linux user name*'
        }
    }

    Context 'Python versions' {
        It 'accepts <Versions> with default <Default>' -ForEach @(
            @{ Versions = @('3.14'); Default = '3.14' }
            @{ Versions = @('3.14', '3.15'); Default = '3.15' }
            @{ Versions = @('3.9', '3.13'); Default = '3.9' }
        ) {
            $settings = Get-TestSetting -Override @{ PythonVersions = [string[]]$Versions; DefaultPython = $Default }
            Test-SetupSetting -Settings $settings | Should -BeTrue
        }

        It 'rejects version <Bad>' -ForEach @(
            @{ Bad = '3' }
            @{ Bad = '3.' }
            @{ Bad = '3.100' }
            @{ Bad = '3.14.1' }
            @{ Bad = '2.7' }
            @{ Bad = '4.0' }
            @{ Bad = '3.x' }
            @{ Bad = '3.14;id' }
        ) {
            $settings = Get-TestSetting -Override @{ PythonVersions = [string[]]@('3.14', $Bad) }
            { Test-SetupSetting -Settings $settings } | Should -Throw -ExpectedMessage "*Python version '$Bad'*"
        }

        It 'rejects an empty version list' {
            $settings = Get-TestSetting -Override @{ PythonVersions = [string[]]@() }
            { Test-SetupSetting -Settings $settings } | Should -Throw -ExpectedMessage '*at least one*'
        }

        It 'rejects a default that is not in the list' {
            $settings = Get-TestSetting -Override @{ PythonVersions = [string[]]@('3.14'); DefaultPython = '3.15' }
            { Test-SetupSetting -Settings $settings } | Should -Throw -ExpectedMessage '*must be one of PythonVersions*'
        }
    }

    Context 'git fields' {
        It 'accepts git user.name <Value>' -ForEach @(
            @{ Value = '' }
            @{ Value = "Tester O'Test" }
            @{ Value = 'Tester O''Test $HOME' }
            @{ Value = "T$([char]0x00EB)ster $([char]0x00DC)nicode" }
        ) {
            Test-SetupSetting -Settings (Get-TestSetting -Override @{ GitUserName = $Value }) | Should -BeTrue
        }

        It 'rejects git user.name <Label>' -ForEach @(
            @{ Label = 'with a Jinja template'; Value = '{{ 7*7 }}' }
            @{ Label = 'with a brace'; Value = 'a}b' }
            @{ Label = 'with a percent sign'; Value = '50%' }
            @{ Label = 'with a line break'; Value = "line`nbreak" }
            @{ Label = 'with a tab'; Value = "tab`there" }
        ) {
            { Test-SetupSetting -Settings (Get-TestSetting -Override @{ GitUserName = $Value }) } |
                Should -Throw -ExpectedMessage '*Git user name*'
        }

        It 'accepts git user.email <Value>' -ForEach @(
            @{ Value = '' }
            @{ Value = 'tester@example.invalid' }
            @{ Value = 'te.st+ci@sub.example.invalid' }
        ) {
            Test-SetupSetting -Settings (Get-TestSetting -Override @{ GitUserEmail = $Value }) | Should -BeTrue
        }

        It 'rejects git user.email <Value>' -ForEach @(
            @{ Value = 'tester' }
            @{ Value = 'a@b@c' }
            @{ Value = 'te ster@example.invalid' }
            @{ Value = '{{x}}@example.invalid' }
            @{ Value = 'a%b@example.invalid' }
            @{ Value = "tester@example.invalid`n" }
        ) {
            { Test-SetupSetting -Settings (Get-TestSetting -Override @{ GitUserEmail = $Value }) } |
                Should -Throw -ExpectedMessage '*email*'
        }
    }

    Context 'WslRoot (Option B)' {
        It 'accepts <Root> on Dev Drive <Letter>' -ForEach @(
            @{ Root = 'D:\WSL'; Letter = 'D' }
            @{ Root = 'e:\Dev Drive\WSL'; Letter = 'E' }
            @{ Root = 'E:\WSL'; Letter = 'e' }
            @{ Root = 'D:\'; Letter = 'D' }
        ) {
            Test-SetupSetting -Settings (Get-TestSetting -Override @{ Option = 'B'; DevDriveLetter = $Letter; WslRoot = $Root }) | Should -BeTrue
        }

        It 'rejects <Root> when the Dev Drive is <Letter>:' -ForEach @(
            @{ Root = 'C:\WSL'; Letter = 'D' }
            @{ Root = 'd:\WSL'; Letter = 'E' }
            @{ Root = 'E:\'; Letter = 'D' }
        ) {
            $settings = Get-TestSetting -Override @{ Option = 'B'; DevDriveLetter = $Letter; WslRoot = $Root }
            { Test-SetupSetting -Settings $settings } | Should -Throw -ExpectedMessage "*WslRoot '$Root' is on drive*but the Dev Drive is $($Letter.ToUpperInvariant()):*"
        }

        It 'rejects -DevDriveLetter D -WslRoot C:\WSL -UseDefaults once resolved' {
            Mock Write-Host {}
            $given = Get-GivenParameter -Override @{ Option = 'B'; DevDriveLetter = 'D'; WslRoot = 'C:\WSL' }
            $s = Resolve-SetupSetting -Bound @{ Option = $true; DevDriveLetter = $true; WslRoot = $true } -Given $given -Ask $false
            $s.WslRoot | Should -BeExactly 'C:\WSL'
            { Test-SetupSetting -Settings $s } | Should -Throw -ExpectedMessage '*is on drive C:, but the Dev Drive is D:*'
        }

        It 'ignores the Dev Drive letter for Option A' {
            Test-SetupSetting -Settings (Get-TestSetting -Override @{ Option = 'A'; DevDriveLetter = 'E'; WslRoot = '' }) | Should -BeTrue
        }

        It 'rejects <Root>' -ForEach @(
            @{ Root = '' }
            @{ Root = 'WSL' }
            @{ Root = 'D:WSL' }
            @{ Root = '\\server\share\WSL' }
            @{ Root = 'D:\a"b' }
            @{ Root = 'D:\a*b' }
            @{ Root = 'D:\a:b' }
            @{ Root = 'D:\a|b' }
            @{ Root = "D:\a`tb" }
        ) {
            { Test-SetupSetting -Settings (Get-TestSetting -Override @{ Option = 'B'; WslRoot = $Root }) } |
                Should -Throw -ExpectedMessage '*WslRoot*'
        }

        It 'ignores WslRoot for Option A' {
            Test-SetupSetting -Settings (Get-TestSetting -Override @{ Option = 'A'; WslRoot = 'not a path' }) | Should -BeTrue
        }
    }

    Context 'a trailing line break (regex $ would let it through)' {
        It 'rejects <Key> with a trailing line break' -ForEach @(
            @{ Key = 'Option'; Value = "A`n" }
            @{ Key = 'DevDriveLetter'; Value = "D`n" }
            @{ Key = 'DistroName'; Value = "Debian`n" }
            @{ Key = 'LinuxUser'; Value = "tester`n" }
            @{ Key = 'DefaultPython'; Value = "3.14`n" }
            @{ Key = 'PythonVersions'; Value = [string[]]@('3.14', "3.15`n") }
            @{ Key = 'GitUserEmail'; Value = "tester@example.invalid`n" }
        ) {
            { Test-SetupSetting -Settings (Get-TestSetting -Override @{ $Key = $Value }) } | Should -Throw
        }

        It 'rejects a WslRoot with a trailing line break' {
            { Test-SetupSetting -Settings (Get-TestSetting -Override @{ Option = 'B'; WslRoot = "D:\WSL`n" }) } | Should -Throw
        }
    }

    Context 'option, drive letter and distribution' {
        It 'rejects option <Value>' -ForEach @(@{ Value = 'C' }, @{ Value = 'a' }, @{ Value = '' }) {
            { Test-SetupSetting -Settings (Get-TestSetting -Override @{ Option = $Value }) } | Should -Throw -ExpectedMessage '*Option*'
        }

        It 'rejects drive letter <Value>' -ForEach @(@{ Value = 'DD' }, @{ Value = '1' }, @{ Value = '' }) {
            { Test-SetupSetting -Settings (Get-TestSetting -Override @{ DevDriveLetter = $Value }) } | Should -Throw -ExpectedMessage '*Dev Drive letter*'
        }

        It 'accepts distribution <Value>' -ForEach @(@{ Value = 'Debian' }, @{ Value = 'Ubuntu-24.04' }, @{ Value = 'my.distro_1' }) {
            Test-SetupSetting -Settings (Get-TestSetting -Override @{ DistroName = $Value }) | Should -BeTrue
        }

        It 'rejects distribution <Value>' -ForEach @(@{ Value = '' }, @{ Value = '-x' }, @{ Value = 'De bian' }, @{ Value = 'a/b' }, @{ Value = 'Debian;calc' }) {
            { Test-SetupSetting -Settings (Get-TestSetting -Override @{ DistroName = $Value }) } | Should -Throw -ExpectedMessage '*Distribution name*'
        }
    }
}

Describe 'Parameter validation matches the runtime checks' -Tag 'Unit' {
    BeforeAll {
        $tokens = $null
        $errors = $null
        $script:Ast = [System.Management.Automation.Language.Parser]::ParseFile((Get-SetupScriptPath), [ref]$tokens, [ref]$errors)
        $script:ParseErrors = $errors

        function Get-ParameterPattern {
            [CmdletBinding()]
            [OutputType([string])]
            param([Parameter(Mandatory)] [string] $Name)
            $parameter = $script:Ast.ParamBlock.Parameters | Where-Object -FilterScript { $_.Name.VariablePath.UserPath -eq $Name }
            $attribute = $parameter.Attributes | Where-Object -FilterScript { $_.TypeName.Name -eq 'ValidatePattern' }
            return [string]$attribute.PositionalArguments[0].Value
        }

        function Get-ScriptConstant {
            [CmdletBinding()]
            [OutputType([string])]
            param([Parameter(Mandatory)] [string] $Name)
            $target = '$script:' + $Name
            $assignment = $script:Ast.FindAll({
                    param($node)
                    $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                    $node.Left.Extent.Text -eq $target
                }, $false) | Select-Object -First 1
            return [string]$assignment.Right.Expression.Value
        }
    }

    It 'parses without errors' {
        $script:ParseErrors.Count | Should -Be 0
    }

    It '<Parameter> uses the same pattern as $script:<Constant>' -ForEach @(
        @{ Parameter = 'LinuxUser'; Constant = 'UserNamePattern' }
        @{ Parameter = 'DistroName'; Constant = 'DistroPattern' }
        @{ Parameter = 'DefaultPython'; Constant = 'PythonPattern' }
    ) {
        $expected = Get-ScriptConstant -Name $Constant
        $expected | Should -Not -BeNullOrEmpty
        Get-ParameterPattern -Name $Parameter | Should -BeExactly $expected
    }

    It 'anchors every ValidatePattern with \z, not $' {
        $patterns = @($script:Ast.ParamBlock.Parameters.Attributes |
                Where-Object -FilterScript { $_.TypeName.Name -eq 'ValidatePattern' } |
                ForEach-Object -Process { [string]$_.PositionalArguments[0].Value })
        $patterns.Count | Should -BeGreaterThan 0
        foreach ($pattern in $patterns) { $pattern | Should -BeLike '*\z' }
    }

    It 'no longer needs #Requires -RunAsAdministrator, but checks elevation at run time' {
        $script:Ast.ScriptRequirements.IsElevationRequired | Should -BeFalse
        $script:Ast.EndBlock.Extent.Text | Should -Match 'if \(-not \(Test-Administrator\)\)'
    }

    It 'checks the signed-in user after elevation and before the dry run returns' {
        $text = $script:Ast.EndBlock.Extent.Text
        $admin = $text.IndexOf('if (-not (Test-Administrator))')
        $call = [regex]::Match($text, '(?m)^\s*Assert-SessionUser\s*$')
        $call.Success | Should -BeTrue
        $session = $call.Index
        $dryRun = $text.IndexOf('if ($DryRun)')
        $admin | Should -BeGreaterThan -1
        $session | Should -BeGreaterThan $admin
        $dryRun | Should -BeGreaterThan $session
    }
}

Describe 'Wait-ResumeWindow' -Tag 'Unit' {
    BeforeAll {
        Mock Write-Host {}
    }

    It 'waits for Enter in a resumed run' {
        Mock Read-Host { return '' }
        Wait-ResumeWindow -IsResume $true
        Should -Invoke Read-Host -Times 1 -Exactly -ParameterFilter { $Prompt -eq 'Press Enter to close this window' }
    }

    It 'does not wait in a normal run (the launcher pauses itself)' {
        Mock Read-Host { return '' }
        Wait-ResumeWindow -IsResume $false
        Should -Invoke Read-Host -Times 0 -Exactly
    }

    It 'still lets the script exit when there is no console to read from' {
        Mock Read-Host { throw 'no console' }
        { Wait-ResumeWindow -IsResume $true } | Should -Not -Throw
    }

    It 'is called right before the final exit and before each early exit' {
        $text = (Get-Content -LiteralPath (Get-SetupScriptPath) -Raw) -replace "`r`n", "`n"
        $text | Should -Match 'Wait-ResumeWindow -IsResume \$Resume\.IsPresent\nexit \$exitCode\n'
        ([regex]::Matches($text, '(?m)^\s*Wait-ResumeWindow -IsResume \$Resume\.IsPresent\n\s*exit 1$')).Count | Should -Be 2
    }
}

Describe 'Assert-SessionUser (over-the-shoulder elevation)' -Tag 'Unit' {
    BeforeAll {
        $script:Me = 'S-1-5-21-1000000000-2000000000-3000000000-1001'
        $script:Other = 'S-1-5-21-1000000000-2000000000-3000000000-1002'
        Mock Get-CurrentUserSid { return $script:Me }
        Mock ConvertTo-AccountName { return "TESTPC\$($Sid.Substring($Sid.Length - 4))" }
    }

    It 'passes when the desktop belongs to the elevated account' {
        Mock Get-SessionShellOwnerSid { return [string[]]@($script:Me) }
        { Assert-SessionUser } | Should -Not -Throw
    }

    It 'passes when one of several desktop shells belongs to the elevated account' {
        Mock Get-SessionShellOwnerSid { return [string[]]@($script:Other, $script:Me) }
        { Assert-SessionUser } | Should -Not -Throw
    }

    It 'passes when the session has no desktop shell (CI runner, desktop not started yet)' {
        Mock Get-SessionShellOwnerSid { return [string[]]@() }
        { Assert-SessionUser } | Should -Not -Throw
        Should -Invoke Get-CurrentUserSid -Times 0 -Exactly
    }

    It 'refuses, naming both accounts, when the prompt was approved with another account' {
        Mock Get-SessionShellOwnerSid { return [string[]]@($script:Other) }
        { Assert-SessionUser } | Should -Throw -ExpectedMessage '*runs as TESTPC\1001, but TESTPC\1002 is signed in*another account*Nothing was changed.'
    }
}

Describe 'Get-SessionShellOwnerSid (CIM mocked)' -Tag 'Unit' {
    BeforeAll {
        $script:Me = 'S-1-5-21-1000000000-2000000000-3000000000-1001'
    }

    It 'returns each owner once and skips shells whose owner it cannot read' -Skip:(-not (Test-WindowsHost)) {
        Mock Get-CimInstance { return @([pscustomobject]@{ ProcessId = 1 }, [pscustomobject]@{ ProcessId = 2 }, [pscustomobject]@{ ProcessId = 3 }) }
        Mock Invoke-CimMethod -RemoveParameterType 'InputObject' {
            if ($InputObject.ProcessId -eq 3) { return [pscustomobject]@{ ReturnValue = [uint32]2; Sid = $null } }
            return [pscustomobject]@{ ReturnValue = [uint32]0; Sid = $script:Me }
        }
        $result = @(Get-SessionShellOwnerSid)
        $result | Should -Be @($script:Me)
        Should -Invoke Get-CimInstance -Times 1 -Exactly -ParameterFilter { $ClassName -eq 'Win32_Process' -and $Filter -like "Name = 'explorer.exe' AND SessionId = *" }
    }

    It 'returns nothing when the shells cannot be listed' -Skip:(-not (Test-WindowsHost)) {
        Mock Get-CimInstance { throw 'WMI is not available' }
        Mock Invoke-CimMethod -RemoveParameterType 'InputObject' { throw 'not reached' }
        @(Get-SessionShellOwnerSid).Count | Should -Be 0
        Should -Invoke Invoke-CimMethod -Times 0 -Exactly
    }
}

Describe 'Protect-WslRoot refuses a drive root before any change' -Tag 'Unit' {
    BeforeAll {
        Mock Write-Host {}
        # Every call that could change something is mocked, so a regression can't touch a real drive.
        Mock Set-Acl {}
        Mock New-Item {}
        Mock New-LockedDirectory {}
        Mock Reset-InheritedAcl {}
        Mock Get-WslRootEntry { return , [System.IO.FileSystemInfo[]]@() }
        Mock Get-PathAttribute { return $null }
        Mock Test-WslRootLocked { return $true }
    }

    It 'throws for the drive root <Root>' -Skip:(-not (Test-WindowsHost)) -ForEach @(@{ Root = 'Z:\' }) {
        { Protect-WslRoot -Path $Root } | Should -Throw -ExpectedMessage '*is a drive root*'
        Should -Invoke New-LockedDirectory -Times 0 -Exactly
        Should -Invoke Set-Acl -Times 0 -Exactly
        Should -Invoke New-Item -Times 0 -Exactly
    }

    It 'sees -WslRoot D: as the drive root D:\ once Resolve-SetupSetting has normalised it' -Skip:(-not (Test-WindowsHost)) {
        $given = Get-GivenParameter -Override @{ Option = 'B'; WslRoot = 'D:' }
        $s = Resolve-SetupSetting -Bound @{ Option = $true; WslRoot = $true } -Given $given -Ask $false
        $s.WslRoot | Should -BeExactly 'D:\'
        { Protect-WslRoot -Path $s.WslRoot } | Should -Throw -ExpectedMessage '*is a drive root*'
        Should -Invoke New-LockedDirectory -Times 0 -Exactly
        Should -Invoke Set-Acl -Times 0 -Exactly
        Should -Invoke New-Item -Times 0 -Exactly
    }
}

# No Set-Acl mock here (it exists only on Windows): the path is refused by pattern before
# Get-PathAttribute, the first call that looks at the drive, so this runs on any host, Z: or no Z:.
Describe 'Protect-WslRoot refuses a drive-relative path before any change' -Tag 'Unit' {
    BeforeAll {
        Mock Write-Host {}
        Mock New-Item {}
        Mock New-LockedDirectory {}
        Mock Get-WslRootEntry { return , [System.IO.FileSystemInfo[]]@() }
        Mock Get-PathAttribute { return $null }
        Mock Test-WslRootLocked { return $true }
    }

    It 'throws for <Root>' -ForEach @(@{ Root = 'Z:' }, @{ Root = 'Z:foo' }, @{ Root = 'z:WSL\Debian' }) {
        { Protect-WslRoot -Path $Root } | Should -Throw -ExpectedMessage '*is relative to the current folder of drive*'
        Should -Invoke Get-PathAttribute -Times 0 -Exactly
        Should -Invoke New-Item -Times 0 -Exactly
        Should -Invoke New-LockedDirectory -Times 0 -Exactly
    }
}

Describe 'Protect-WslRoot checks the entries also when WslRoot is already locked' -Tag 'Unit' {
    BeforeAll {
        Mock Write-Host {}
        Mock New-Item {}
        Mock New-LockedDirectory {}
        Mock Reset-InheritedAcl {}
        Mock Assert-WslRootAncestor {}
        Mock Get-PathAttribute { return [IO.FileAttributes]::Directory }
        Mock Test-WslRootLocked { return $true }
        # FileInfo objects only: nothing on disk is read or changed.
        Mock Get-WslRootEntry {
            $base = [IO.Path]::GetTempPath()
            return , [System.IO.FileSystemInfo[]]@(
                (New-Object -TypeName System.IO.FileInfo -ArgumentList ([IO.Path]::Combine($base, 'clean.vhdx'))),
                (New-Object -TypeName System.IO.FileInfo -ArgumentList ([IO.Path]::Combine($base, 'stale.vhdx'))))
        }
    }

    It 'resets only the entry that an interrupted run left with its own permissions' {
        Mock Test-InheritedAclCurrent { return $Item.Name -eq 'clean.vhdx' }
        Protect-WslRoot -Path 'Z:\WSL'
        Should -Invoke Test-InheritedAclCurrent -Times 2 -Exactly
        Should -Invoke Reset-InheritedAcl -Times 1 -Exactly -ParameterFilter { $Item.Name -eq 'stale.vhdx' }
        Should -Invoke Reset-InheritedAcl -Times 0 -Exactly -ParameterFilter { $Item.Name -eq 'clean.vhdx' }
        Should -Invoke Get-WslRootEntry -Times 1 -Exactly
    }

    It 'resets nothing when every entry already inherits from WslRoot' {
        Mock Test-InheritedAclCurrent { return $true }
        Protect-WslRoot -Path 'Z:\WSL'
        Should -Invoke Test-InheritedAclCurrent -Times 2 -Exactly
        Should -Invoke Reset-InheritedAcl -Times 0 -Exactly
    }
}

Describe 'Get-AncestorPath' -Tag 'Unit' {
    It 'lists the folders on the way, nearest first, without the drive root' {
        @(Get-AncestorPath -Path 'D:\a\b\WSL') | Should -Be @('D:\a\b', 'D:\a')
        @(Get-AncestorPath -Path 'D:\a\WSL\') | Should -Be @('D:\a')
    }

    It 'returns nothing for a folder directly on the drive' {
        @(Get-AncestorPath -Path 'D:\WSL').Count | Should -Be 0
    }
}

Describe 'Assert-WslRootAncestor (attributes and permissions mocked)' -Tag 'Unit' {
    BeforeAll {
        $script:UserSid = 'S-1-5-21-1000-2000-3000-1001'
        Mock Get-CurrentUserSid { return $script:UserSid }
        $script:Attributes = @{}
        Mock Get-PathAttribute {
            if ($script:Attributes.ContainsKey($Path)) { return $script:Attributes[$Path] }
            return $null
        }
        $script:Open = @()
        Mock Test-FolderLocked { return $script:Open -notcontains $Path }
    }

    BeforeEach {
        $script:Attributes = @{}
        $script:Open = @()
    }

    It 'passes and reads nothing for a WslRoot directly on the drive' {
        Assert-WslRootAncestor -Path 'Z:\WSL'
        Should -Invoke Get-PathAttribute -Times 0 -Exactly
        Should -Invoke Test-FolderLocked -Times 0 -Exactly
    }

    It 'skips folders that do not exist yet' {
        Assert-WslRootAncestor -Path 'Z:\a\b\WSL'
        Should -Invoke Get-PathAttribute -Times 2 -Exactly
        Should -Invoke Test-FolderLocked -Times 0 -Exactly
    }

    It 'passes when every folder on the way is locked, checking each with the accounts that may change it' {
        $script:Attributes = @{ 'Z:\a' = [IO.FileAttributes]::Directory; 'Z:\a\b' = [IO.FileAttributes]::Directory }
        Assert-WslRootAncestor -Path 'Z:\a\b\WSL'
        Should -Invoke Test-FolderLocked -Times 2 -Exactly
        $expected = @('S-1-3-0', 'S-1-5-18', 'S-1-5-32-544', $script:TrustedInstallerSid, $script:UserSid) | Sort-Object
        Should -Invoke Test-FolderLocked -Times 2 -Exactly -ParameterFilter {
            $null -eq (Compare-Object -ReferenceObject $expected -DifferenceObject @($AllowedSid | Sort-Object))
        }
    }

    It 'refuses a link on the way, naming it, before any permission is read' {
        $script:Attributes = @{
            'Z:\a'   = [IO.FileAttributes]::Directory
            'Z:\a\b' = [IO.FileAttributes]::Directory -bor [IO.FileAttributes]::ReparsePoint
        }
        { Assert-WslRootAncestor -Path 'Z:\a\b\WSL' } | Should -Throw -ExpectedMessage '*inside Z:\a\b, which is a link*'
        Should -Invoke Test-FolderLocked -Times 0 -Exactly
    }

    It 'refuses a link further up even when a nearer folder is open' {
        $script:Attributes = @{
            'Z:\a'   = [IO.FileAttributes]::Directory -bor [IO.FileAttributes]::ReparsePoint
            'Z:\a\b' = [IO.FileAttributes]::Directory
        }
        $script:Open = @('Z:\a\b')
        { Assert-WslRootAncestor -Path 'Z:\a\b\WSL' } | Should -Throw -ExpectedMessage '*inside Z:\a, which is a link*'
    }

    It 'refuses a file on the way' {
        $script:Attributes = @{ 'Z:\a' = [IO.FileAttributes]::Archive }
        { Assert-WslRootAncestor -Path 'Z:\a\WSL' } | Should -Throw -ExpectedMessage '*inside Z:\a, which is a file*'
    }

    It 'refuses a folder on the way that other accounts can change, naming it' {
        $script:Attributes = @{ 'Z:\a' = [IO.FileAttributes]::Directory; 'Z:\a\b' = [IO.FileAttributes]::Directory }
        $script:Open = @('Z:\a')
        { Assert-WslRootAncestor -Path 'Z:\a\b\WSL' } | Should -Throw -ExpectedMessage '*inside Z:\a, which accounts other than you*'
    }
}

Describe 'Protect-WslRoot and the folders on the way (all disk calls mocked)' -Tag 'Unit' {
    BeforeAll {
        Mock Write-Host {}
        Mock Get-WslRootAcl { return 'acl' }
        Mock Get-WslRootEntry { return , [System.IO.FileSystemInfo[]]@() }
        Mock Get-AncestorPath { return [string[]]@('Z:\a\b', 'Z:\a') }
        Mock Test-WslRootLocked { return $true }
        $script:Made = New-Object -TypeName 'System.Collections.Generic.List[string]'
        $script:Existing = @()
        Mock New-LockedDirectory { $script:Made.Add($Path) }
        Mock Get-PathAttribute {
            if ($script:Existing -contains $Path -or $script:Made -contains $Path) { return [IO.FileAttributes]::Directory }
            return $null
        }
    }

    BeforeEach {
        $script:Made.Clear()
        $script:Existing = @()
    }

    It 'stops before it reads or changes anything when a folder on the way is refused' {
        Mock Assert-WslRootAncestor { throw 'refused' }
        { Protect-WslRoot -Path 'Z:\a\b\WSL' } | Should -Throw -ExpectedMessage 'refused'
        Should -Invoke Get-PathAttribute -Times 0 -Exactly
        Should -Invoke New-LockedDirectory -Times 0 -Exactly
        Should -Invoke Get-WslRootEntry -Times 0 -Exactly
    }

    It 'creates the missing folders on the way top down, locked, before WslRoot' {
        Mock Assert-WslRootAncestor {}
        Protect-WslRoot -Path 'Z:\a\b\WSL'
        @($script:Made) | Should -Be @('Z:\a', 'Z:\a\b', 'Z:\a\b\WSL')
        Should -Invoke Test-WslRootLocked -ParameterFilter { $Path -eq 'Z:\a' } -Times 1 -Exactly
        Should -Invoke Test-WslRootLocked -ParameterFilter { $Path -eq 'Z:\a\b' } -Times 1 -Exactly
    }

    It 'leaves folders on the way that already exist as they are' {
        Mock Assert-WslRootAncestor {}
        $script:Existing = @('Z:\a')
        Protect-WslRoot -Path 'Z:\a\b\WSL'
        @($script:Made) | Should -Be @('Z:\a\b', 'Z:\a\b\WSL')
        Should -Invoke Test-WslRootLocked -ParameterFilter { $Path -eq 'Z:\a' } -Times 0 -Exactly
    }

    It 'stops when a folder it created on the way is not locked' {
        Mock Assert-WslRootAncestor {}
        Mock Test-WslRootLocked { return $Path -ne 'Z:\a' }
        { Protect-WslRoot -Path 'Z:\a\b\WSL' } | Should -Throw -ExpectedMessage 'Z:\a was created by someone else*'
        @($script:Made) | Should -Be @('Z:\a')
    }
}

Describe 'Get-ProtectedFolderAcl (in memory only)' -Tag 'Unit' {
    It 'builds a protected ACL with full control for the given SIDs and the given owner' -Skip:(-not (Test-WindowsHost)) {
        $acl = Get-LockedFolderAcl
        $acl.AreAccessRulesProtected | Should -BeTrue
        $acl.GetOwner([System.Security.Principal.SecurityIdentifier]).Value | Should -Be 'S-1-5-32-544'
        $rules = @($acl.GetAccessRules($true, $true, [System.Security.Principal.SecurityIdentifier]))
        @($rules | ForEach-Object -Process { $_.IdentityReference.Value } | Sort-Object) | Should -Be @('S-1-5-18', 'S-1-5-32-544')
        foreach ($rule in $rules) {
            $rule.AccessControlType | Should -Be 'Allow'
            $rule.FileSystemRights | Should -Be 'FullControl'
            $rule.InheritanceFlags | Should -Be 'ContainerInherit, ObjectInherit'
        }
    }
}
