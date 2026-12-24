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
            @{ Root = 'D:\%USERNAME%\WSL' }
            @{ Root = 'D:\WSL%' }
        ) {
            { Test-SetupSetting -Settings (Get-TestSetting -Override @{ Option = 'B'; WslRoot = $Root }) } |
                Should -Throw -ExpectedMessage '*WslRoot*'
        }

        It 'rejects -WslRoot D:\%USERNAME%\WSL, which Command Prompt would expand in the clean-up commands' {
            $settings = Get-TestSetting -Override @{ Option = 'B'; DevDriveLetter = 'D'; WslRoot = 'D:\%USERNAME%\WSL' }
            { Test-SetupSetting -Settings $settings } | Should -Throw -ExpectedMessage "WslRoot 'D:\%USERNAME%\WSL' must be a full path such as D:\WSL, without % *"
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

Describe 'Remove-ResumeTaskOnEarlyExit' -Tag 'Unit' {
    BeforeAll {
        Mock Write-Host {}
        Mock Unregister-ResumeTask {}
    }

    It 'removes the task in a resumed run, and says so' {
        Mock Test-ResumeTaskRegistered { return $true }
        Remove-ResumeTaskOnEarlyExit -Resume $true -DryRun $false | Should -BeLike 'The resume task was removed*Install-WslPython.cmd -Resume.'
        Should -Invoke Unregister-ResumeTask -Times 1 -Exactly
    }

    It 'changes nothing in a dry run, -Resume or not' {
        Mock Test-ResumeTaskRegistered { return $true }
        Remove-ResumeTaskOnEarlyExit -Resume $true -DryRun $true | Should -BeExactly ''
        Should -Invoke Test-ResumeTaskRegistered -Times 0 -Exactly
        Should -Invoke Unregister-ResumeTask -Times 0 -Exactly
    }

    It 'leaves the task alone in a run started without -Resume' {
        Mock Test-ResumeTaskRegistered { return $true }
        Remove-ResumeTaskOnEarlyExit -Resume $false -DryRun $false | Should -BeExactly ''
        Should -Invoke Unregister-ResumeTask -Times 0 -Exactly
    }

    It 'says nothing was removed, and warns with the command to remove it by hand, when it finds no task' {
        Mock Test-ResumeTaskRegistered { return $false }
        Mock Write-StatusLine {}
        Remove-ResumeTaskOnEarlyExit -Resume $true -DryRun $false | Should -BeExactly ''
        Should -Invoke Unregister-ResumeTask -Times 0 -Exactly
        Should -Invoke Write-StatusLine -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'WARN' -and $Message -like "Found no scheduled task 'WslPythonSetup-Resume' to remove, but a window without administrator rights may not see it.*Unregister-ScheduledTask -TaskName WslPythonSetup-Resume -Confirm:`$false"
        }
    }

    It 'prints no hint when it removed the task, in a dry run, or without -Resume' {
        Mock Write-StatusLine {}
        Mock Test-ResumeTaskRegistered { return $true }
        $null = Remove-ResumeTaskOnEarlyExit -Resume $true -DryRun $false
        $null = Remove-ResumeTaskOnEarlyExit -Resume $true -DryRun $true
        Mock Test-ResumeTaskRegistered { return $false }
        $null = Remove-ResumeTaskOnEarlyExit -Resume $false -DryRun $false
        Should -Invoke Write-StatusLine -Times 0 -Exactly -ParameterFilter { $Message -like '*Unregister-ScheduledTask*' }
    }

    It 'warns, with the command to remove it by hand, when the removal fails' {
        Mock Test-ResumeTaskRegistered { return $true }
        Mock Unregister-ResumeTask { throw 'Access is denied' }
        Mock Write-StatusLine {}
        Remove-ResumeTaskOnEarlyExit -Resume $true -DryRun $false | Should -BeExactly ''
        Should -Invoke Write-StatusLine -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'WARN' -and $Message -like "Could not remove the scheduled task 'WslPythonSetup-Resume' (Access is denied)*Unregister-ScheduledTask -TaskName WslPythonSetup-Resume -Confirm:`$false"
        }
    }

    It 'is called on the non-administrator exit and on the account check''s exit, which says what changed' {
        $text = (Get-Content -LiteralPath (Get-SetupScriptPath) -Raw) -replace "`r`n", "`n"
        $call = 'Remove-ResumeTaskOnEarlyExit -Resume $Resume.IsPresent -DryRun $DryRun.IsPresent'
        $admin = $text.IndexOf('if (-not (Test-Administrator)) {')
        $session = $text.IndexOf("try {`n    Assert-SessionUser`n}")
        $given = $text.IndexOf('$given = @{')
        $first = $text.IndexOf($call)
        $second = $text.IndexOf($call, $first + 1)
        $admin | Should -BeGreaterThan -1
        $first | Should -BeGreaterThan $admin
        $first | Should -BeLessThan $session
        $second | Should -BeGreaterThan $session
        $second | Should -BeLessThan $given
        $text.IndexOf($call, $second + 1) | Should -Be -1
        $text.Contains("if (`$taskNote -eq '') { `$message += ' Nothing was changed.' }") | Should -BeTrue
        $text.Contains("else { `$message += ' Nothing else was changed. ' + `$taskNote }") | Should -BeTrue
    }
}

Describe 'Wait-ResumeWindow' -Tag 'Unit' {
    BeforeAll {
        Mock Write-Host {}
    }

    It 'waits for Enter in a run started by the resume task' {
        Mock Read-Host { return '' }
        Wait-ResumeWindow -FromTask $true
        Should -Invoke Read-Host -Times 1 -Exactly -ParameterFilter { $Prompt -eq 'Press Enter to close this window' }
    }

    It 'does not wait in a run started by hand, -Resume included (the launcher pauses itself)' {
        Mock Read-Host { return '' }
        Wait-ResumeWindow -FromTask $false
        Should -Invoke Read-Host -Times 0 -Exactly
    }

    It 'still lets the script exit when there is no console to read from' {
        Mock Read-Host { throw 'no console' }
        { Wait-ResumeWindow -FromTask $true } | Should -Not -Throw
    }

    It 'is called right before the final exit and before each early exit, gated on -FromTask' {
        $text = (Get-Content -LiteralPath (Get-SetupScriptPath) -Raw) -replace "`r`n", "`n"
        $text | Should -Match 'Wait-ResumeWindow -FromTask \$FromTask\.IsPresent\nexit \$exitCode\n'
        ([regex]::Matches($text, '(?m)^\s*Wait-ResumeWindow -FromTask \$FromTask\.IsPresent\n\s*exit 1$')).Count | Should -Be 2
        $text | Should -Not -Match 'Wait-ResumeWindow -\w+ \$Resume'
    }
}

Describe 'Assert-SessionUser (over-the-shoulder elevation)' -Tag 'Unit' {
    BeforeAll {
        $script:Me = 'S-1-5-21-1000000000-2000000000-3000000000-1001'
        $script:Other = 'S-1-5-21-1000000000-2000000000-3000000000-1002'
        $script:Unverified = '*can''t rule out that the administrator prompt was approved with another account*then run Install-WslPython.cmd again.'
        Mock Get-CurrentUserSid { return $script:Me }
        Mock ConvertTo-AccountName { return "TESTPC\$($Sid.Substring($Sid.Length - 4))" }
    }

    Context 'the session''s user can be read' {
        It 'passes when the session belongs to the elevated account, without looking at the desktop shells' {
            Mock Get-SessionSignedInSid { return $script:Me }
            Mock Get-SessionShellOwner { throw 'not reached' }
            { Assert-SessionUser } | Should -Not -Throw
            Should -Invoke Get-SessionShellOwner -Times 0 -Exactly
        }

        It 'refuses, naming both accounts, when the prompt was approved with another account' {
            Mock Get-SessionSignedInSid { return $script:Other }
            Mock Get-SessionShellOwner { return [pscustomobject]@{ ShellCount = 1; OwnerCount = 1; Sids = [string[]]@($script:Me) } }
            { Assert-SessionUser } | Should -Throw -ExpectedMessage '*runs as TESTPC\1001, but TESTPC\1002 is signed in*another account*then run Install-WslPython.cmd again.'
            Should -Invoke Get-SessionShellOwner -Times 0 -Exactly
        }
    }

    Context 'the session''s user can''t be read, so the desktop shells decide' {
        BeforeAll {
            Mock Get-SessionSignedInSid { throw 'WTSQuerySessionInformation failed' }
        }

        It 'passes when the desktop belongs to the elevated account' {
            Mock Get-SessionShellOwner { return [pscustomobject]@{ ShellCount = 1; OwnerCount = 1; Sids = [string[]]@($script:Me) } }
            { Assert-SessionUser } | Should -Not -Throw
        }

        It 'passes when several desktop shells all belong to the elevated account' {
            Mock Get-SessionShellOwner { return [pscustomobject]@{ ShellCount = 2; OwnerCount = 2; Sids = [string[]]@($script:Me) } }
            { Assert-SessionUser } | Should -Not -Throw
        }

        It 'refuses desktop shells of two accounts, even when one of them is the elevated account' {
            Mock Get-SessionShellOwner { return [pscustomobject]@{ ShellCount = 2; OwnerCount = 2; Sids = [string[]]@($script:Other, $script:Me) } }
            { Assert-SessionUser } | Should -Throw -ExpectedMessage "Found desktop shells of more than one account in this session (TESTPC\1002, TESTPC\1001) and can't tell which of them is signed in, $script:Unverified"
        }

        It 'refuses, naming both accounts, when the desktop belongs to another account' {
            Mock Get-SessionShellOwner { return [pscustomobject]@{ ShellCount = 1; OwnerCount = 1; Sids = [string[]]@($script:Other) } }
            { Assert-SessionUser } | Should -Throw -ExpectedMessage '*runs as TESTPC\1001, but TESTPC\1002 is signed in*another account*then run Install-WslPython.cmd again.'
        }

        It 'refuses when it finds desktop shells but can read none of their owners' {
            Mock Get-SessionShellOwner { return [pscustomobject]@{ ShellCount = 2; OwnerCount = 0; Sids = [string[]]@() } }
            { Assert-SessionUser } | Should -Throw -ExpectedMessage "Found 2 desktop shell(s) in this session but could not read who owns them$script:Unverified"
        }

        It 'refuses when one desktop shell''s owner can''t be read, even though the others are the elevated account' {
            Mock Get-SessionShellOwner { return [pscustomobject]@{ ShellCount = 3; OwnerCount = 2; Sids = [string[]]@($script:Me) } }
            { Assert-SessionUser } | Should -Throw -ExpectedMessage "Found 3 desktop shell(s) in this session but could not read who owns 1 of them$script:Unverified"
        }

        It 'refuses when the desktop shells can''t be listed' {
            Mock Get-SessionShellOwner { throw 'WMI is not available' }
            { Assert-SessionUser } | Should -Throw -ExpectedMessage "Could not tell who is signed in to this desktop (WMI is not available)$script:Unverified"
        }

        It 'refuses when it finds no desktop shell, since a signed-in session can run without one' {
            Mock Get-SessionShellOwner { return [pscustomobject]@{ ShellCount = 0; OwnerCount = 0; Sids = [string[]]@() } }
            { Assert-SessionUser } | Should -Throw -ExpectedMessage "Could not read who is signed in to this session (WTSQuerySessionInformation failed), and found no desktop shell to compare with instead$script:Unverified"
            Should -Invoke Get-SessionShellOwner -Times 1 -Exactly
        }
    }

    Context 'Windows confirms that the session has no user (session 0, a CI runner)' {
        BeforeAll {
            Mock Get-SessionSignedInSid { return '' }
        }

        It 'passes only then, when there is no desktop shell either' {
            Mock Get-SessionShellOwner { return [pscustomobject]@{ ShellCount = 0; OwnerCount = 0; Sids = [string[]]@() } }
            { Assert-SessionUser } | Should -Not -Throw
            Should -Invoke Get-SessionShellOwner -Times 1 -Exactly
        }

        It 'still compares the owner of a desktop shell it finds' {
            Mock Get-SessionShellOwner { return [pscustomobject]@{ ShellCount = 1; OwnerCount = 1; Sids = [string[]]@($script:Other) } }
            { Assert-SessionUser } | Should -Throw -ExpectedMessage '*but TESTPC\1002 is signed in*'
        }

        It 'still refuses a desktop shell whose owner can''t be read' {
            Mock Get-SessionShellOwner { return [pscustomobject]@{ ShellCount = 2; OwnerCount = 1; Sids = [string[]]@($script:Me) } }
            { Assert-SessionUser } | Should -Throw -ExpectedMessage "Found 2 desktop shell(s) in this session but could not read who owns 1 of them$script:Unverified"
        }

        It 'refuses when the desktop shells can''t be listed' {
            Mock Get-SessionShellOwner { throw 'access denied' }
            { Assert-SessionUser } | Should -Throw -ExpectedMessage "Could not tell who is signed in*$script:Unverified"
        }
    }
}

Describe 'Get-SessionSignedInSid (session API mocked)' -Tag 'Unit' {
    It 'returns nothing for a session without a user, without asking for the domain' {
        Mock Get-WtsSessionString { return '' }
        Mock ConvertTo-AccountSid { throw 'not reached' }
        Get-SessionSignedInSid | Should -BeExactly ''
        Should -Invoke Get-WtsSessionString -Times 1 -Exactly -ParameterFilter { $InfoClass -eq 5 }
        Should -Invoke Get-WtsSessionString -Times 0 -Exactly -ParameterFilter { $InfoClass -eq 7 }
    }

    It 'translates DOMAIN\name of this session''s user to a SID' {
        Mock Get-WtsSessionString { if ($InfoClass -eq 5) { return 'Alice' } else { return 'TESTPC' } }
        Mock ConvertTo-AccountSid { return 'S-1-5-21-1000000000-2000000000-3000000000-1001' }
        Get-SessionSignedInSid | Should -BeExactly 'S-1-5-21-1000000000-2000000000-3000000000-1001'
        $current = [System.Diagnostics.Process]::GetCurrentProcess().SessionId
        Should -Invoke Get-WtsSessionString -Times 2 -Exactly -ParameterFilter { $SessionId -eq $current }
        Should -Invoke ConvertTo-AccountSid -Times 1 -Exactly -ParameterFilter { $Account -ceq 'TESTPC\Alice' }
    }

    It 'throws when the session can''t be read' {
        Mock Get-WtsSessionString { throw 'The RPC server is unavailable' }
        { Get-SessionSignedInSid } | Should -Throw -ExpectedMessage '*RPC server*'
    }

    It 'throws when the name can''t be translated' {
        Mock Get-WtsSessionString { if ($InfoClass -eq 5) { return 'Alice' } else { return 'TESTPC' } }
        Mock ConvertTo-AccountSid { throw 'Some or all identity references could not be translated.' }
        { Get-SessionSignedInSid } | Should -Throw -ExpectedMessage '*could not be translated*'
    }
}

Describe 'Get-SessionShellOwner (process list mocked)' -Tag 'Unit' {
    BeforeAll {
        $script:Me = 'S-1-5-21-1000000000-2000000000-3000000000-1001'
    }

    It 'counts every shell and every owner it read, and returns each owner once' {
        Mock Get-SessionShellProcess { return @([pscustomobject]@{ ProcessId = 1 }, [pscustomobject]@{ ProcessId = 2 }, [pscustomobject]@{ ProcessId = 3 }) }
        Mock Get-ProcessOwnerSid { if ($Process.ProcessId -eq 3) { return '' } else { return $script:Me } }
        $result = Get-SessionShellOwner
        $result.ShellCount | Should -Be 3
        $result.OwnerCount | Should -Be 2
        @($result.Sids) | Should -Be @($script:Me)
    }

    It 'counts the shells even when no owner can be read' {
        Mock Get-SessionShellProcess { return @([pscustomobject]@{ ProcessId = 1 }, [pscustomobject]@{ ProcessId = 2 }) }
        Mock Get-ProcessOwnerSid { return '' }
        $result = Get-SessionShellOwner
        $result.ShellCount | Should -Be 2
        $result.OwnerCount | Should -Be 0
        @($result.Sids).Count | Should -Be 0
    }

    It 'returns a count of 0 for a session without a desktop shell' {
        Mock Get-SessionShellProcess { return @() }
        Mock Get-ProcessOwnerSid { throw 'not reached' }
        $result = Get-SessionShellOwner
        $result.ShellCount | Should -Be 0
        $result.OwnerCount | Should -Be 0
        @($result.Sids).Count | Should -Be 0
    }

    It 'throws, instead of reporting no desktop, when the shells cannot be listed' {
        Mock Get-SessionShellProcess { throw 'WMI is not available' }
        { Get-SessionShellOwner } | Should -Throw -ExpectedMessage '*WMI is not available*'
    }
}

Describe 'Get-ProcessOwnerSid and Get-SessionShellProcess (CIM mocked)' -Tag 'Unit' {
    BeforeAll {
        $script:Me = 'S-1-5-21-1000000000-2000000000-3000000000-1001'
    }

    It 'returns the owner when GetOwnerSid succeeds' -Skip:(-not (Test-WindowsHost)) {
        Mock Invoke-CimMethod -RemoveParameterType 'InputObject' { return [pscustomobject]@{ ReturnValue = [uint32]0; Sid = $script:Me } }
        Get-ProcessOwnerSid -Process ([pscustomobject]@{ ProcessId = 1 }) | Should -BeExactly $script:Me
    }

    It 'checks ReturnValue before it reads Sid, so a failed call without a Sid returns nothing' -Skip:(-not (Test-WindowsHost)) {
        Mock Invoke-CimMethod -RemoveParameterType 'InputObject' { return [pscustomobject]@{ ReturnValue = [uint32]2 } }
        Get-ProcessOwnerSid -Process ([pscustomobject]@{ ProcessId = 1 }) | Should -BeExactly ''
    }

    It 'returns nothing when GetOwnerSid throws' -Skip:(-not (Test-WindowsHost)) {
        Mock Invoke-CimMethod -RemoveParameterType 'InputObject' { throw 'process has exited' }
        Get-ProcessOwnerSid -Process ([pscustomobject]@{ ProcessId = 1 }) | Should -BeExactly ''
    }

    It 'lists explorer.exe in the given session and lets a failure through' -Skip:(-not (Test-WindowsHost)) {
        Mock Get-CimInstance { throw 'WMI is not available' }
        { Get-SessionShellProcess -SessionId 7 } | Should -Throw -ExpectedMessage '*WMI is not available*'
        Should -Invoke Get-CimInstance -Times 1 -Exactly -ParameterFilter { $ClassName -eq 'Win32_Process' -and $Filter -eq "Name = 'explorer.exe' AND SessionId = 7" }
    }
}

Describe 'Protect-WslRoot refuses a drive root before any change' -Tag 'Unit' {
    BeforeAll {
        Mock Write-Host {}
        Mock Add-CreatedFolderRecord {}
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
        Mock Add-CreatedFolderRecord {}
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
        Mock Add-CreatedFolderRecord {}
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

    It 'reports a reset in a WslRoot with braces in its name, such as <Root>, after the permissions changed' -ForEach @(
        @{ Root = 'Z:\{0}' }
        @{ Root = 'Z:\a}{b' }
    ) {
        Mock Test-InheritedAclCurrent { return $Item.Name -eq 'clean.vhdx' }
        Mock Write-StatusLine {}
        { Protect-WslRoot -Path $Root } | Should -Not -Throw
        $expected = '{0} was locked, but 1 of the 2 entries in it*' -f $Root
        Should -Invoke Write-StatusLine -Times 1 -Exactly -ParameterFilter { $Level -eq 'WARN' -and $Message -like $expected }
    }

    # Set-Acl exists only on Windows, so this one runs in the Windows legs of CI (mocked there too).
    It 'reports the lock of an existing WslRoot with braces in its name, such as <Root>' -Skip:(-not (Test-WindowsHost)) -ForEach @(
        @{ Root = 'Z:\{0}' }
        @{ Root = 'Z:\a}{b' }
    ) {
        Mock Test-WslRootLocked { return $false }
        Mock Get-WslRootAcl { return 'acl' }
        Mock Set-Acl {}
        Mock Test-InheritedAclCurrent { return $true }
        Mock Write-StatusLine {}
        { Protect-WslRoot -Path $Root } | Should -Not -Throw
        Should -Invoke Set-Acl -Times 1 -Exactly
        $expected = 'Changed the permissions of the existing {0} and reset 0 of the 2 entries in it*' -f $Root
        Should -Invoke Write-StatusLine -Times 1 -Exactly -ParameterFilter { $Level -eq 'WARN' -and $Message -like $expected }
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

    It 'names a folder directly on the drive, and the icacls commands that lock the open folder and undo that' {
        $script:Attributes = @{ 'Z:\a' = [IO.FileAttributes]::Directory }
        $script:Open = @('Z:\a')
        $message = ''
        try { Assert-WslRootAncestor -Path 'Z:\a\WSL' } catch { $message = $_.Exception.Message }
        $message | Should -Not -BeNullOrEmpty
        $message.Contains('Nothing was changed.') | Should -BeTrue
        $message.Contains('such as Z:\WSL') | Should -BeTrue
        $lock = 'icacls "Z:\a" /inheritance:r /grant:r *S-1-5-18:(OI)(CI)F *S-1-5-32-544:(OI)(CI)F *{0}:(OI)(CI)F' -f $script:UserSid
        $message.Contains($lock) | Should -BeTrue -Because $message
        $message.Contains('icacls "Z:\a" /inheritance:e, then icacls "Z:\a" /reset') | Should -BeTrue -Because $message
        $message.Contains('keep that lock while WslRoot exists') | Should -BeTrue -Because $message
        $message.Contains('first remove WslRoot: wsl --unregister <DistroName>, then remove the swapFile and crashDumpFolder lines that point into WslRoot from %USERPROFILE%\.wslconfig, then wsl --shutdown, then rmdir /s /q "Z:\a\WSL", and only then run icacls "Z:\a" /inheritance:e, then icacls "Z:\a" /reset') | Should -BeTrue -Because $message
    }
}

Describe 'Protect-WslRoot and the folders on the way (all disk calls mocked)' -Tag 'Unit' {
    BeforeAll {
        Mock Write-Host {}
        Mock Add-CreatedFolderRecord {}
        Mock Get-WslRootAcl { return 'acl' }
        Mock Get-WslRootEntry { return , [System.IO.FileSystemInfo[]]@() }
        Mock Get-AncestorPath { return [string[]]@('Z:\a\b', 'Z:\a') }
        Mock Test-WslRootLocked { return $true }
        $script:Made = New-Object -TypeName 'System.Collections.Generic.List[string]'
        $script:Existing = @()
        $script:Linked = @()
        $script:Open = @()
        Mock New-LockedDirectory { $script:Made.Add($Path) }
        Mock Get-PathAttribute {
            if ($script:Linked -contains $Path) { return [IO.FileAttributes]::Directory -bor [IO.FileAttributes]::ReparsePoint }
            if ($script:Existing -contains $Path -or $script:Made -contains $Path) { return [IO.FileAttributes]::Directory }
            return $null
        }
        Mock Get-CurrentUserSid { return 'S-1-5-21-1000-2000-3000-1001' }
        Mock Test-FolderLocked { return $script:Open -notcontains $Path }
    }

    BeforeEach {
        $script:Made.Clear()
        $script:Existing = @()
        $script:Linked = @()
        $script:Open = @()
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

    It 'says which folders it created on the way, and notes them and WslRoot for the undo' {
        Mock Assert-WslRootAncestor {}
        Mock Write-StatusLine {}
        $script:Existing = @('Z:\a')
        Protect-WslRoot -Path 'Z:\a\b\WSL'
        Should -Invoke Write-StatusLine -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'INFO' -and $Message -like 'Created Z:\a\b on the way to WslRoot. It is locked to you, SYSTEM and Administrators (inheritance off) and listed in *created-folders.txt. Keep that lock while WslRoot exists; give Z:\a\b its inherited permissions back only after removing WslRoot (wsl --unregister <DistroName>, then remove the swapFile and crashDumpFolder lines that point into WslRoot from %USERPROFILE%\.wslconfig, then wsl --shutdown, then rmdir /s /q "*Z:\a\b\WSL"), as the README section Clean up says.'
        }
        Should -Invoke Write-StatusLine -Times 0 -Exactly -ParameterFilter { $Level -eq 'INFO' -and $Message -like 'Created Z:\a *' }
        Should -Invoke Add-CreatedFolderRecord -Times 2 -Exactly
        Should -Invoke Add-CreatedFolderRecord -Times 1 -Exactly -ParameterFilter { $Path -eq 'Z:\a\b' }
        Should -Invoke Add-CreatedFolderRecord -Times 1 -Exactly -ParameterFilter { $Path -eq 'Z:\a\b\WSL' }
    }

    It 'checks a folder on the way that exists by then with the same accounts as the ancestor check' {
        Mock Assert-WslRootAncestor {}
        $script:Existing = @('Z:\a')
        Protect-WslRoot -Path 'Z:\a\b\WSL'
        $expected = @('S-1-3-0', 'S-1-5-18', 'S-1-5-32-544', $script:TrustedInstallerSid, 'S-1-5-21-1000-2000-3000-1001') | Sort-Object
        Should -Invoke Test-FolderLocked -Times 1 -Exactly -ParameterFilter {
            $Path -eq 'Z:\a' -and $null -eq (Compare-Object -ReferenceObject $expected -DifferenceObject @($AllowedSid | Sort-Object))
        }
    }

    It 'stops, naming it, when a missing folder on the way was made by another account in the meantime' {
        # The ancestor check saw neither folder; Z:\a\b appears, open to others, before the setup gets to it.
        Mock Assert-WslRootAncestor {}
        $script:Existing = @('Z:\a\b')
        $script:Open = @('Z:\a\b')
        { Protect-WslRoot -Path 'Z:\a\b\WSL' } | Should -Throw -ExpectedMessage 'Z:\a\b, on the way to WslRoot *, can now be changed by accounts other than you*created-folders.txt*'
        @($script:Made) | Should -Be @('Z:\a')
    }

    It 'stops when a folder on the way is now a link, without reading its permissions' {
        Mock Assert-WslRootAncestor {}
        $script:Linked = @('Z:\a')
        { Protect-WslRoot -Path 'Z:\a\b\WSL' } | Should -Throw -ExpectedMessage 'Z:\a, on the way to WslRoot *, is now a link*'
        $script:Made.Count | Should -Be 0
        Should -Invoke Test-FolderLocked -Times 0 -Exactly
    }

    It 'stops when a folder it created on the way is not locked' {
        Mock Assert-WslRootAncestor {}
        Mock Test-WslRootLocked { return $Path -ne 'Z:\a' }
        { Protect-WslRoot -Path 'Z:\a\b\WSL' } | Should -Throw -ExpectedMessage 'Z:\a was created by someone else*'
        @($script:Made) | Should -Be @('Z:\a')
    }
}

Describe 'Add-CreatedFolderRecord (TestDrive only)' -Tag 'Unit' {
    BeforeAll {
        $script:SavedRecordPath = $script:CreatedFoldersPath
    }

    AfterAll {
        $script:CreatedFoldersPath = $script:SavedRecordPath
    }

    It 'appends one line per folder: time, a tab, the folder' {
        $script:CreatedFoldersPath = Join-Path -Path $TestDrive -ChildPath 'created-folders.txt'
        Add-CreatedFolderRecord -Path 'Z:\a'
        Add-CreatedFolderRecord -Path 'Z:\a\WSL'
        $lines = @(Get-Content -LiteralPath $script:CreatedFoldersPath)
        $lines.Count | Should -Be 2
        $lines[0] | Should -Match '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\tZ:\\a\z'
        $lines[1] | Should -Match '\tZ:\\a\\WSL\z'
    }

    It 'writes nothing when there is no work folder' {
        $script:CreatedFoldersPath = Join-Path -Path (Join-Path -Path $TestDrive -ChildPath 'missing') -ChildPath 'created-folders.txt'
        Add-CreatedFolderRecord -Path 'Z:\a'
        Test-Path -LiteralPath (Join-Path -Path $TestDrive -ChildPath 'missing') | Should -BeFalse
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
