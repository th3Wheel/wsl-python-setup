#Requires -Version 5.1
# Unit tests: safe on any machine. state.json lives in TestDrive; prompts are mocked.
Set-StrictMode -Version Latest

BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath 'TestHelpers.ps1')
    . (Get-SetupScriptPath)
    Mock Write-Host {}
    # Save-SetupState and Read-SetupState use $script:StatePath; point it at TestDrive, never Program Files.
    $script:StatePath = Join-Path -Path $TestDrive -ChildPath 'state.json'

    function Write-TestState {
        [CmdletBinding()]
        param([Parameter(Mandatory)] [hashtable] $Data)
        $json = ConvertTo-Json -InputObject $Data -Depth 4
        [IO.File]::WriteAllText($script:StatePath, $json, (New-Object -TypeName System.Text.UTF8Encoding -ArgumentList $false))
    }

    function Get-StateData {
        [CmdletBinding()]
        [OutputType([hashtable])]
        param([hashtable] $Override = @{})
        $data = @{
            Option          = 'B'
            DevDriveLetter  = 'E'
            WslRoot         = 'E:\Dev\WSL'
            DistroName      = 'Debian'
            LinuxUser       = 'saveduser'
            LinuxUserChosen = $true
            PythonVersions  = @('3.13', '3.14')
            DefaultPython   = '3.13'
            GitUserName     = "Tester O'Test"
            GitUserEmail    = 'tester@example.invalid'
            UseDefaults     = $false
        }
        foreach ($key in $Override.Keys) { $data[$key] = $Override[$key] }
        return $data
    }
}

Describe 'Split-PythonVersion' -Tag 'Unit' {
    It 'splits <Label>' -ForEach @(
        @{ Label = 'a comma list (as cmd.exe passes it)'; Value = @('3.14,3.15'); Expected = @('3.14', '3.15') }
        @{ Label = 'a space list'; Value = @('3.14 3.15'); Expected = @('3.14', '3.15') }
        @{ Label = 'an array'; Value = @('3.14', '3.15'); Expected = @('3.14', '3.15') }
        @{ Label = 'mixed separators and duplicates'; Value = @(' 3.14 , ,3.15 3.14', '3.13'); Expected = @('3.14', '3.15', '3.13') }
        @{ Label = 'one version'; Value = @('3.14'); Expected = @('3.14') }
    ) {
        $result = @(Split-PythonVersion -Value $Value)
        $result | Should -Be $Expected
        foreach ($item in $result) { $item | Should -BeOfType [string] }
    }

    It 'returns an empty array for <Label>' -ForEach @(
        @{ Label = 'null'; Value = $null }
        @{ Label = 'an empty string'; Value = @('') }
        @{ Label = 'only separators'; Value = @(' , ') }
    ) {
        @(Split-PythonVersion -Value $Value).Count | Should -Be 0
    }
}

Describe 'Get-DefaultLinuxUser' -Tag 'Unit' {
    BeforeEach { $script:SavedUserName = $env:USERNAME }
    AfterEach { $env:USERNAME = $script:SavedUserName }

    It 'turns Windows user <Windows> into <Linux>' -ForEach @(
        @{ Windows = 'Tester'; Linux = 'tester' }
        @{ Windows = 'Test.User-1'; Linux = 'testuser-1' }
        @{ Windows = '123abc'; Linux = 'abc' }
        @{ Windows = '-_x'; Linux = '_x' }
        @{ Windows = ('A' * 40); Linux = ('a' * 32) }
        @{ Windows = "$([char]0x00C4)$([char]0x00D6)"; Linux = 'user' }
        @{ Windows = ''; Linux = 'user' }
    ) {
        $env:USERNAME = $Windows
        $name = Get-DefaultLinuxUser
        $name | Should -BeExactly $Linux
        $name | Should -MatchExactly $script:UserNamePattern
    }
}

Describe 'Saved state' -Tag 'Unit' {
    BeforeEach {
        if (Test-Path -LiteralPath $script:StatePath) { Remove-Item -LiteralPath $script:StatePath }
    }

    It 'round-trips through Save-SetupState and Read-SetupState' {
        $settings = Get-TestSetting -Override @{ Option = 'B'; DevDriveLetter = 'E'; WslRoot = 'E:\WSL'; GitUserName = "Tester O'Test" }
        Save-SetupState -Settings $settings
        $read = Read-SetupState
        foreach ($name in @('Option', 'DevDriveLetter', 'WslRoot', 'DistroName', 'LinuxUser', 'LinuxUserChosen', 'DefaultPython', 'GitUserName', 'GitUserEmail', 'UseDefaults')) {
            $read.$name | Should -BeExactly $settings.$name -Because $name
        }
        @($read.PythonVersions) | Should -Be @($settings.PythonVersions)
        Test-SetupSetting -Settings $read | Should -BeTrue
    }

    It 'writes UTF-8 without a BOM' {
        Save-SetupState -Settings (Get-TestSetting)
        [IO.File]::ReadAllBytes($script:StatePath)[0] | Should -Be ([byte][char]'{')
    }

    It 'throws when there is no saved state' {
        { Read-SetupState } | Should -Throw -ExpectedMessage '*No saved choices*'
    }

    It 'throws for an empty file' {
        [IO.File]::WriteAllText($script:StatePath, '')
        { Read-SetupState } | Should -Throw
    }

    It 'throws when a key is missing (<Key>)' -ForEach @(@{ Key = 'GitUserEmail' }, @{ Key = 'LinuxUserChosen' }, @{ Key = 'Option' }) {
        $data = Get-StateData
        $data.Remove($Key)
        Write-TestState -Data $data
        { Read-SetupState } | Should -Throw -ExpectedMessage "*lack '$Key'*"
    }

    It 'normalises case and splits a version string' {
        Write-TestState -Data (Get-StateData -Override @{ Option = 'b'; DevDriveLetter = 'e'; PythonVersions = '3.13,3.14' })
        $read = Read-SetupState
        $read.Option | Should -BeExactly 'B'
        $read.DevDriveLetter | Should -BeExactly 'E'
        @($read.PythonVersions) | Should -Be @('3.13', '3.14')
    }

    It 'treats a non-boolean flag as false' {
        Write-TestState -Data (Get-StateData -Override @{ LinuxUserChosen = 'yes'; UseDefaults = 1 })
        $read = Read-SetupState
        $read.LinuxUserChosen | Should -BeFalse
    }

    It 'reads but then rejects tampered <Key> = <Value>' -ForEach @(
        @{ Key = 'LinuxUser'; Value = 'x; rm -rf /' }
        @{ Key = 'LinuxUser'; Value = 'Root' }
        @{ Key = 'GitUserName'; Value = '{{ 7*7 }}' }
        @{ Key = 'GitUserEmail'; Value = '{{ lookup("env","HOME") }}@example.invalid' }
        @{ Key = 'Option'; Value = 'C' }
        @{ Key = 'DefaultPython'; Value = '3.99' }
        @{ Key = 'WslRoot'; Value = 'E:\a"b' }
        @{ Key = 'DistroName'; Value = 'Debian; calc' }
        @{ Key = 'PythonVersions'; Value = '3.13;id' }
        @{ Key = 'DevDriveLetter'; Value = 'EE' }
    ) {
        Write-TestState -Data (Get-StateData -Override @{ $Key = $Value })
        $read = Read-SetupState
        { Test-SetupSetting -Settings $read } | Should -Throw
    }
}

Describe 'Resolve-SetupSetting precedence' -Tag 'Unit' {
    BeforeAll {
        $script:Saved = Get-TestSetting -Override @{
            Option = 'B'; DevDriveLetter = 'E'; WslRoot = 'E:\Dev\WSL'; LinuxUser = 'saveduser'; LinuxUserChosen = $true
            PythonVersions = [string[]]@('3.13'); DefaultPython = '3.13'; GitUserName = "Tester O'Test"; GitUserEmail = 'tester@example.invalid'
        }
    }
    BeforeEach { $script:SavedUserName = $env:USERNAME; $env:USERNAME = 'Tester' }
    AfterEach { $env:USERNAME = $script:SavedUserName }

    It 'uses the built-in defaults without saved state' {
        $s = Resolve-SetupSetting -Bound @{} -Given (Get-GivenParameter) -Ask $false
        $s.Option | Should -BeExactly 'A'
        $s.WslRoot | Should -BeExactly ''
        $s.DistroName | Should -BeExactly 'Debian'
        $s.LinuxUser | Should -BeExactly 'tester'
        $s.LinuxUserChosen | Should -BeFalse
        @($s.PythonVersions) | Should -Be @('3.14', '3.15')
        $s.DefaultPython | Should -BeExactly '3.14'
        $s.UseDefaults | Should -BeTrue
        Test-SetupSetting -Settings $s | Should -BeTrue
    }

    It 'prefers saved choices over defaults' {
        $s = Resolve-SetupSetting -Bound @{} -Given (Get-GivenParameter) -Ask $false -Saved $script:Saved
        $s.Option | Should -BeExactly 'B'
        $s.DevDriveLetter | Should -BeExactly 'E'
        $s.WslRoot | Should -BeExactly 'E:\Dev\WSL'
        $s.LinuxUser | Should -BeExactly 'saveduser'
        $s.LinuxUserChosen | Should -BeTrue
        @($s.PythonVersions) | Should -Be @('3.13')
        $s.GitUserName | Should -BeExactly "Tester O'Test"
    }

    It 'prefers parameters over saved choices' {
        $given = Get-GivenParameter -Override @{ LinuxUser = 'paramuser'; PythonVersions = [string[]]@('3.14,3.15'); GitUserEmail = '' }
        $bound = @{ LinuxUser = $true; PythonVersions = $true; GitUserEmail = $true }
        $s = Resolve-SetupSetting -Bound $bound -Given $given -Ask $false -Saved $script:Saved
        $s.LinuxUser | Should -BeExactly 'paramuser'
        $s.LinuxUserChosen | Should -BeTrue
        @($s.PythonVersions) | Should -Be @('3.14', '3.15')
        $s.GitUserEmail | Should -BeExactly ''
        $s.GitUserName | Should -BeExactly "Tester O'Test"
        $s.Option | Should -BeExactly 'B'
    }

    It 'takes lower-case -Option <Given> like <Expected>, as ValidateSet does' -ForEach @(
        @{ Given = 'b'; Expected = 'B' }
        @{ Given = 'a'; Expected = 'A' }
    ) {
        $given = Get-GivenParameter -Override @{ Option = $Given; DevDriveLetter = 'e' }
        $s = Resolve-SetupSetting -Bound @{ Option = $true; DevDriveLetter = $true } -Given $given -Ask $false
        $s.Option | Should -BeExactly $Expected
        if ($Expected -eq 'B') { $s.WslRoot | Should -BeExactly 'E:\WSL' } else { $s.WslRoot | Should -BeExactly '' }
        Test-SetupSetting -Settings $s | Should -BeTrue
    }

    It 'derives WslRoot again when a new drive letter is given without asking' {
        $s = Resolve-SetupSetting -Bound @{ DevDriveLetter = $true } -Given (Get-GivenParameter -Override @{ DevDriveLetter = 'f' }) -Ask $false -Saved $script:Saved
        $s.DevDriveLetter | Should -BeExactly 'F'
        $s.WslRoot | Should -BeExactly 'F:\WSL'
    }

    It 'normalises WslRoot <Root> to <Expected>' -ForEach @(
        @{ Root = 'D:\WSL\\'; Expected = 'D:\WSL' }
        @{ Root = 'D:'; Expected = 'D:\' }
        @{ Root = 'D:\'; Expected = 'D:\' }
        @{ Root = ''; Expected = 'D:\WSL' }
    ) {
        $given = Get-GivenParameter -Override @{ Option = 'B'; WslRoot = $Root }
        $s = Resolve-SetupSetting -Bound @{ Option = $true; WslRoot = $true } -Given $given -Ask $false
        $s.WslRoot | Should -BeExactly $Expected
    }

    It 'drops DevDriveLetter and WslRoot for Option A, with a warning' {
        $given = Get-GivenParameter -Override @{ Option = 'A'; WslRoot = 'D:\WSL' }
        $s = Resolve-SetupSetting -Bound @{ Option = $true; WslRoot = $true } -Given $given -Ask $false
        $s.WslRoot | Should -BeExactly ''
        Should -Invoke Write-Host -ParameterFilter { [string]$Object -like '*only apply to Option B*' } -Times 1 -Exactly
    }

    Context 'Get-WslRootPattern' {
        It 'accepts paths on the given drive only, in either case' {
            $pattern = Get-WslRootPattern -DriveLetter 'd'
            'D:\WSL' | Should -Match $pattern
            'd:\Dev\WSL' | Should -Match $pattern
            'C:\WSL' | Should -Not -Match $pattern
            'D:WSL' | Should -Not -Match $pattern
            "D:\WSL`n" | Should -Not -Match $pattern
        }

        It 'keeps the rest of WslRootPattern' {
            $pattern = Get-WslRootPattern -DriveLetter 'E'
            $pattern | Should -BeExactly ('^[Ee]:' + $script:WslRootPattern.Substring('^[A-Za-z]:'.Length))
            'E:\a|b' | Should -Not -Match $pattern
        }

        It 'refuses a % path, which Command Prompt would expand in the clean-up commands' {
            $pattern = Get-WslRootPattern -DriveLetter 'D'
            'D:\%USERNAME%\WSL' | Should -Not -Match $pattern
            'D:\WSL%' | Should -Not -Match $pattern
        }
    }

    Context 'interactive answers (Read-Host mocked)' {
        BeforeEach {
            $script:Answers = New-Object -TypeName 'System.Collections.Generic.Queue[string]'
            Mock Read-Host { return $script:Answers.Dequeue() }
        }

        It 'keeps every saved value on Enter, and - clears the git email' {
            $savedA = Get-TestSetting -Override @{ Option = 'A'; LinuxUser = 'saveduser'; GitUserName = "Tester O'Test"; GitUserEmail = 'tester@example.invalid' }
            # Option, distribution, user, versions, default, git name, git email.
            foreach ($answer in @('', '', '', '', '', '', '-')) { $script:Answers.Enqueue($answer) }
            $s = Resolve-SetupSetting -Bound @{} -Given (Get-GivenParameter) -Ask $true -Saved $savedA
            $script:Answers.Count | Should -Be 0
            $s.Option | Should -BeExactly 'A'
            $s.LinuxUser | Should -BeExactly 'saveduser'
            $s.GitUserName | Should -BeExactly "Tester O'Test"
            $s.GitUserEmail | Should -BeExactly ''
            $s.UseDefaults | Should -BeFalse
            Should -Invoke Read-Host -Times 7 -Exactly
        }

        It 'asks again after an invalid answer, and asks the Option B questions' {
            # Option (bad, then b), letter, folder, distribution, user (new), versions, default, git name, git email.
            foreach ($answer in @('X', 'b', 'e', '', '', 'newuser', '3.14,3.15', '3.15', '', '')) { $script:Answers.Enqueue($answer) }
            $s = Resolve-SetupSetting -Bound @{} -Given (Get-GivenParameter) -Ask $true
            $script:Answers.Count | Should -Be 0
            $s.Option | Should -BeExactly 'B'
            $s.DevDriveLetter | Should -BeExactly 'E'
            $s.WslRoot | Should -BeExactly 'E:\WSL'
            $s.LinuxUser | Should -BeExactly 'newuser'
            $s.LinuxUserChosen | Should -BeTrue
            @($s.PythonVersions) | Should -Be @('3.14', '3.15')
            $s.DefaultPython | Should -BeExactly '3.15'
            Test-SetupSetting -Settings $s | Should -BeTrue
        }

        It 'asks again, before the other questions, when the folder for WSL files is on another drive than the Dev Drive' {
            Mock Write-StatusLine {}
            # Option, letter, folder (C:, then d:), distribution, user, versions, default, git name, git email.
            foreach ($answer in @('B', 'D', 'C:\WSL', 'd:\Dev\WSL', '', '', '', '', '', '')) { $script:Answers.Enqueue($answer) }
            $s = Resolve-SetupSetting -Bound @{} -Given (Get-GivenParameter) -Ask $true
            $script:Answers.Count | Should -Be 0
            $s.WslRoot | Should -BeExactly 'd:\Dev\WSL'
            Should -Invoke Write-StatusLine -Times 1 -Exactly -ParameterFilter { $Level -eq 'WARN' -and $Message -like "'C:\WSL' isn't valid. Type a full path on the Dev Drive, such as D:\WSL (no %)." }
            Should -Invoke Read-Host -Times 2 -Exactly -ParameterFilter { $Prompt -like 'Folder for WSL files*' }
            Test-SetupSetting -Settings $s | Should -BeTrue
        }

        It 'asks again when the folder for WSL files holds a %' {
            Mock Write-StatusLine {}
            # Option, letter, folder (with %, then without), distribution, user, versions, default, git name, git email.
            foreach ($answer in @('B', 'D', 'D:\%USERNAME%\WSL', 'D:\WSL', '', '', '', '', '', '')) { $script:Answers.Enqueue($answer) }
            $s = Resolve-SetupSetting -Bound @{} -Given (Get-GivenParameter) -Ask $true
            $script:Answers.Count | Should -Be 0
            $s.WslRoot | Should -BeExactly 'D:\WSL'
            Should -Invoke Write-StatusLine -Times 1 -Exactly -ParameterFilter { $Level -eq 'WARN' -and $Message -eq "'D:\%USERNAME%\WSL' isn't valid. Type a full path on the Dev Drive, such as D:\WSL (no %)." }
            Should -Invoke Read-Host -Times 2 -Exactly -ParameterFilter { $Prompt -like 'Folder for WSL files*' }
            Test-SetupSetting -Settings $s | Should -BeTrue
        }

        It 'does not ask for values given as parameters' {
            foreach ($answer in @('', '', '', '', '')) { $script:Answers.Enqueue($answer) }
            $given = Get-GivenParameter -Override @{ Option = 'A'; LinuxUser = 'paramuser' }
            $s = Resolve-SetupSetting -Bound @{ Option = $true; LinuxUser = $true } -Given $given -Ask $true
            # Asked: distribution, versions, default, git name, git email.
            Should -Invoke Read-Host -Times 5 -Exactly
            $s.LinuxUser | Should -BeExactly 'paramuser'
        }
    }
}
