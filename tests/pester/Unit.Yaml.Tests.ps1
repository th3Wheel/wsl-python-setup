#Requires -Version 5.1
# Unit tests: safe on any machine. vars.yml is written to TestDrive only.
Set-StrictMode -Version Latest

BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath 'TestHelpers.ps1')
    . (Get-SetupScriptPath)
    Mock Write-Host {}
    # Write-PlaybookVar writes to $script:VarsPath; point it at TestDrive, never Program Files.
    $script:VarsPath = Join-Path -Path $TestDrive -ChildPath 'vars.yml'
    $script:FixturePath = Join-Path -Path (Get-RepoRootPath) -ChildPath 'tests/fixtures/vars.tester.yml'
}

Describe 'ConvertTo-YamlString' -Tag 'Unit' {
    It 'quotes <Label>' -ForEach @(
        @{ Label = 'a plain value'; Value = 'tester'; Expected = "'tester'" }
        @{ Label = 'an empty value'; Value = ''; Expected = "''" }
        @{ Label = 'an apostrophe'; Value = "Tester O'Test"; Expected = "'Tester O''Test'" }
        @{ Label = 'two apostrophes'; Value = "''"; Expected = "''''''" }
        @{ Label = 'a Jinja template (kept as text)'; Value = '{{ 7*7 }}'; Expected = "'{{ 7*7 }}'" }
        @{ Label = 'YAML specials'; Value = 'a: b # c'; Expected = "'a: b # c'" }
        @{ Label = 'a version that YAML would read as a number'; Value = '3.14'; Expected = "'3.14'" }
    ) {
        ConvertTo-YamlString -Value $Value | Should -BeExactly $Expected
    }
}

Describe 'Write-PlaybookVar' -Tag 'Unit' {
    BeforeEach {
        if (Test-Path -LiteralPath $script:VarsPath) { Remove-Item -LiteralPath $script:VarsPath }
    }

    It 'writes exactly the golden fixture that the playbook test also uses' {
        # $HOME must reach git as typed: the playbook's git tasks turn off the command module's $VAR expansion.
        $settings = Get-TestSetting -Override @{ GitUserName = 'Tester O''Test $HOME'; GitUserEmail = 'tester@example.invalid' }
        Write-PlaybookVar -Settings $settings
        $actual = [IO.File]::ReadAllBytes($script:VarsPath)
        $expected = [IO.File]::ReadAllBytes($script:FixturePath)
        [Convert]::ToBase64String($actual) | Should -BeExactly ([Convert]::ToBase64String($expected))
    }

    It 'writes UTF-8 without a BOM and with LF line ends only' {
        Write-PlaybookVar -Settings (Get-TestSetting)
        $bytes = [IO.File]::ReadAllBytes($script:VarsPath)
        $bytes[0] | Should -Be ([byte][char]'-')
        $bytes -contains [byte]13 | Should -BeFalse
        $bytes[$bytes.Length - 1] | Should -Be ([byte]10)
    }

    It 'tags both git values !unsafe, also when they are empty' {
        Write-PlaybookVar -Settings (Get-TestSetting)
        $lines = [IO.File]::ReadAllLines($script:VarsPath)
        $lines | Should -Contain "git_user_name: !unsafe ''"
        $lines | Should -Contain "git_user_email: !unsafe ''"
    }

    It 'keeps a template-like value inert text under !unsafe' {
        # Test-SetupSetting refuses braces; this proves the second layer still holds if one got through.
        Write-PlaybookVar -Settings (Get-TestSetting -Override @{ GitUserName = '{{ 7*7 }}' })
        [IO.File]::ReadAllLines($script:VarsPath) | Should -Contain "git_user_name: !unsafe '{{ 7*7 }}'"
    }

    It 'lists every Python version as a quoted string' {
        Write-PlaybookVar -Settings (Get-TestSetting -Override @{ PythonVersions = [string[]]@('3.13', '3.14', '3.15'); DefaultPython = '3.15' })
        $text = [IO.File]::ReadAllText($script:VarsPath)
        $text | Should -Match "(?m)^python_versions:\n  - '3\.13'\n  - '3\.14'\n  - '3\.15'\n"
        $text | Should -Match "(?m)^python_default: '3\.15'$"
        $text | Should -Match "(?m)^target_user: 'tester'$"
        $text | Should -Match '(?m)^wsl_default_user: true$'
    }
}
