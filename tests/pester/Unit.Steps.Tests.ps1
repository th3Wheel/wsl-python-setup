#Requires -Version 5.1
# Unit tests: safe on any machine. Every step, wsl.exe call and prompt is mocked; nothing outside TestDrive is touched.
Set-StrictMode -Version Latest

BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath 'TestHelpers.ps1')
    . (Get-SetupScriptPath)
    Mock Write-Host {}
}

Describe 'Get-OsReleaseValue' -Tag 'Unit' {
    It 'reads quoted and unquoted values' {
        $values = Get-OsReleaseValue -Line @(
            'PRETTY_NAME="Debian GNU/Linux 12 (bookworm)"'
            'NAME="Debian GNU/Linux"'
            'VERSION_ID="12"'
            'ID=debian'
            "VERSION_CODENAME='bookworm'"
            ''
            '# a comment'
        )
        $values['PRETTY_NAME'] | Should -BeExactly 'Debian GNU/Linux 12 (bookworm)'
        $values['VERSION_ID'] | Should -BeExactly '12'
        $values['ID'] | Should -BeExactly 'debian'
        $values['VERSION_CODENAME'] | Should -BeExactly 'bookworm'
        $values.ContainsKey('# a comment') | Should -BeFalse
    }

    It 'returns an empty table for no output' {
        (Get-OsReleaseValue -Line @()).Count | Should -Be 0
    }
}

Describe 'Get-AptAnsibleCoreVersion' -Tag 'Unit' {
    It 'reads <Label>' -ForEach @(
        @{ Label = 'the Debian 12 candidate'; Candidate = '2.14.18-0+deb12u1'; Installed = '(none)'; Expected = '2.14' }
        @{ Label = 'the Debian 13 candidate'; Candidate = '2.19.4-1'; Installed = '(none)'; Expected = '2.19' }
        @{ Label = 'a version with an epoch'; Candidate = '1:2.16.3-0ubuntu2'; Installed = '(none)'; Expected = '2.16' }
        @{ Label = 'the candidate over the installed version'; Candidate = '2.19.4-1'; Installed = '2.14.18-0+deb12u1'; Expected = '2.19' }
        @{ Label = 'the installed version when there is no candidate'; Candidate = '(none)'; Installed = '2.14.18-0+deb12u1'; Expected = '2.14' }
    ) {
        $lines = @('ansible-core:', "  Installed: $Installed", "  Candidate: $Candidate", '  Version table:')
        Get-AptAnsibleCoreVersion -Line $lines | Should -Be ([version]$Expected)
    }

    It 'returns $null when apt knows no version' {
        Get-AptAnsibleCoreVersion -Line @('ansible-core:', '  Installed: (none)', '  Candidate: (none)') | Should -BeNullOrEmpty
        Get-AptAnsibleCoreVersion -Line @() | Should -BeNullOrEmpty
    }
}

Describe 'Assert-DistroAnsibleCore' -Tag 'Unit' {
    BeforeAll {
        $script:Bookworm = @('PRETTY_NAME="Debian GNU/Linux 12 (bookworm)"', 'VERSION_ID="12"', 'ID=debian')
        $script:Trixie = @('PRETTY_NAME="Debian GNU/Linux 13 (trixie)"', 'VERSION_ID="13"', 'ID=debian')
        $script:Jammy = @('PRETTY_NAME="Ubuntu 22.04.5 LTS"', 'VERSION_ID="22.04"', 'ID=ubuntu', 'ID_LIKE=debian')
        $script:Sid = @('PRETTY_NAME="Debian GNU/Linux forky/sid"', 'ID=debian')
        $script:Noble = @('PRETTY_NAME="Ubuntu 24.04.1 LTS"', 'VERSION_ID="24.04"', 'ID=ubuntu', 'ID_LIKE=debian')

        function Use-DistroAnswer {
            [CmdletBinding()]
            param([string[]] $OsRelease, [AllowEmptyString()] [string] $Candidate, [int] $OsReleaseExitCode = 0)
            $script:OsRelease = $OsRelease
            $script:OsReleaseExitCode = $OsReleaseExitCode
            $script:Policy = @()
            if ($Candidate -ne '') { $script:Policy = @('ansible-core:', '  Installed: (none)', "  Candidate: $Candidate") }
            Mock Invoke-DistroCommand -ParameterFilter { $Command[0] -eq 'cat' } {
                return [pscustomobject]@{ ExitCode = $script:OsReleaseExitCode; Output = $script:OsRelease }
            }
            Mock Invoke-DistroCommand -ParameterFilter { $Command[0] -eq 'env' } {
                return [pscustomobject]@{ ExitCode = 0; Output = $script:Policy }
            }
        }
    }

    It 'stops Debian 12, naming Debian 13 (trixie) as the fix' {
        Use-DistroAnswer -OsRelease $script:Bookworm -Candidate '2.14.18-0+deb12u1'
        { Assert-DistroAnsibleCore -Settings (Get-TestSetting) } |
            Should -Throw -ExpectedMessage '*Debian GNU/Linux 12 (bookworm), whose apt offers ansible-core 2.14*needs 2.16 or later*Use Debian 13 (trixie)*'
    }

    It 'stops Debian 12 by its release when apt has no package lists yet' {
        Use-DistroAnswer -OsRelease $script:Bookworm -Candidate ''
        { Assert-DistroAnsibleCore -Settings (Get-TestSetting) } | Should -Throw -ExpectedMessage '*Debian GNU/Linux 12 (bookworm)*Use Debian 13 (trixie)*'
    }

    It 'stops another distro whose apt offers an older ansible-core, and suggests Debian' {
        Use-DistroAnswer -OsRelease $script:Jammy -Candidate '2.12.0-1ubuntu0.1'
        { Assert-DistroAnsibleCore -Settings (Get-TestSetting -Override @{ DistroName = 'Ubuntu-22.04' }) } |
            Should -Throw -ExpectedMessage '*ansible-core 2.12*Use Debian 13 (trixie) instead: run Install-WslPython.cmd -DistroName Debian*'
    }

    It 'stops another distro whose apt names no ansible-core version, before any change' {
        Use-DistroAnswer -OsRelease $script:Jammy -Candidate ''
        { Assert-DistroAnsibleCore -Settings (Get-TestSetting -Override @{ DistroName = 'Ubuntu-22.04' }) } |
            Should -Throw -ExpectedMessage "Ubuntu-22.04 is Ubuntu 22.04.5 LTS, and its apt names no ansible-core version*can't tell whether it offers 2.16 or later*run sudo apt update in Ubuntu-22.04*Use Debian 13 (trixie) instead*"
    }

    It 'stops a distro whose /etc/os-release can''t be read, with the exit code, and doesn''t ask apt' {
        Use-DistroAnswer -OsRelease @() -Candidate '' -OsReleaseExitCode -1
        { Assert-DistroAnsibleCore -Settings (Get-TestSetting -Override @{ DistroName = 'Other' }) } |
            Should -Throw -ExpectedMessage "Could not start Other (exit code -1), so the setup can't check which ansible-core it offers*Run wsl -d Other yourself to see the error*"
        Should -Invoke Invoke-DistroCommand -Times 0 -Exactly -ParameterFilter { $Command[0] -eq 'env' }
    }

    It 'defers, with a WARN line and without stopping, a distro that doesn''t start in the check before the WSL platform step' {
        Use-DistroAnswer -OsRelease @() -Candidate '' -OsReleaseExitCode 1
        Assert-DistroAnsibleCore -Settings (Get-TestSetting) -DeferStartFailure | Should -BeFalse
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { [string]$Object -like '*WARN*Could not start Debian (exit code 1)*checking it again after the WSL update*' }
        Should -Invoke Invoke-DistroCommand -Times 0 -Exactly -ParameterFilter { $Command[0] -eq 'env' }
    }

    It 'still checks a distro that starts when the check may be deferred' {
        Use-DistroAnswer -OsRelease $script:Bookworm -Candidate '2.14.18-0+deb12u1'
        { Assert-DistroAnsibleCore -Settings (Get-TestSetting) -DeferStartFailure } | Should -Throw -ExpectedMessage '*Debian GNU/Linux 12 (bookworm)*'
    }

    It 'stops a distro whose /etc/os-release is empty and whose apt names no version' {
        Use-DistroAnswer -OsRelease @() -Candidate ''
        { Assert-DistroAnsibleCore -Settings (Get-TestSetting -Override @{ DistroName = 'Other' }) } |
            Should -Throw -ExpectedMessage "Other is Other, and its apt names no ansible-core version*"
    }

    It 'says that the setup installed a refused distro other than Debian, with the command that undoes it' {
        Use-DistroAnswer -OsRelease $script:Noble -Candidate ''
        $settings = Get-TestSetting -Override @{ DistroName = 'Ubuntu-24.04' }
        { Assert-DistroAnsibleCore -Settings $settings -InstalledByThisRun } |
            Should -Throw -ExpectedMessage '*apt names no ansible-core version*Use Debian 13 (trixie) instead*The setup installed Ubuntu-24.04 in this run; to undo that, run wsl --unregister Ubuntu-24.04, which deletes Ubuntu-24.04 and every file in it.'
        $existing = { Assert-DistroAnsibleCore -Settings $settings } | Should -Throw -PassThru
        $existing.Exception.Message | Should -Not -BeLike '*wsl --unregister*'
    }

    It 'lets Debian testing or sid (no VERSION_ID) through when apt has no package lists yet' {
        Use-DistroAnswer -OsRelease $script:Sid -Candidate ''
        { Assert-DistroAnsibleCore -Settings (Get-TestSetting) } | Should -Not -Throw
    }

    It 'lets Debian 13 through' {
        Use-DistroAnswer -OsRelease $script:Trixie -Candidate '2.19.4-1'
        { Assert-DistroAnsibleCore -Settings (Get-TestSetting) } | Should -Not -Throw
    }

    It 'lets Debian 13 through when apt has no package lists yet' {
        Use-DistroAnswer -OsRelease $script:Trixie -Candidate ''
        { Assert-DistroAnsibleCore -Settings (Get-TestSetting) } | Should -Not -Throw
    }

    It 'asks apt in the C locale, as root, only reads, and says it checked' {
        Use-DistroAnswer -OsRelease $script:Trixie -Candidate '2.19.4-1'
        Assert-DistroAnsibleCore -Settings (Get-TestSetting) | Should -BeTrue
        Should -Invoke Invoke-DistroCommand -Times 1 -Exactly -ParameterFilter {
            $User -eq 'root' -and ($Command -join ' ') -eq 'env LC_ALL=C apt-cache policy ansible-core'
        }
        Should -Invoke Invoke-DistroCommand -Times 2 -Exactly
    }
}

Describe 'Install-WslPlatform' -Tag 'Unit' {
    BeforeEach {
        Mock Test-WslPlatformReady { return $true }
        Mock Invoke-Native { return [pscustomobject]@{ ExitCode = 0; Output = @() } }
    }

    It 'uses the readiness it is given, without checking again' {
        Install-WslPlatform -IsResume $false -PlatformReady $true | Should -BeFalse
        Should -Invoke Test-WslPlatformReady -Times 0 -Exactly
        Should -Invoke Invoke-Native -Times 1 -Exactly -ParameterFilter { $ArgumentList[0] -eq '--update' }
        Should -Invoke Invoke-Native -Times 0 -Exactly -ParameterFilter { $ArgumentList[0] -eq '--install' }
    }

    It 'checks once itself when no readiness is given' {
        Install-WslPlatform -IsResume $false | Should -BeFalse
        Should -Invoke Test-WslPlatformReady -Times 1 -Exactly
    }

    It 'installs WSL when it is given that WSL is not ready' {
        Install-WslPlatform -IsResume $false -PlatformReady $false | Should -BeFalse
        Should -Invoke Invoke-Native -Times 1 -Exactly -ParameterFilter { $ArgumentList[0] -eq '--install' }
        Should -Invoke Test-WslPlatformReady -Times 1 -Exactly
    }
}

Describe 'Install-Distro' -Tag 'Unit' {
    BeforeEach {
        $script:Registered = $false
        Mock Test-DistroInstalled { return $script:Registered }
        Mock Invoke-Native -ParameterFilter { $ArgumentList[0] -eq '--install' } {
            $script:Registered = $true
            return [pscustomobject]@{ ExitCode = 0; Output = @() }
        }
        Mock Invoke-Native -ParameterFilter { $ArgumentList[0] -eq '--list' } {
            return [pscustomobject]@{ ExitCode = 0; Output = @('  NAME      STATE           VERSION', '* Debian    Stopped         2') }
        }
    }

    It 'returns $true when it installs the distro' {
        Install-Distro -Settings (Get-TestSetting) | Should -BeTrue
        Should -Invoke Invoke-Native -Times 1 -Exactly -ParameterFilter { $ArgumentList[0] -eq '--install' }
    }

    It 'returns $false for a distro that was already installed' {
        $script:Registered = $true
        Install-Distro -Settings (Get-TestSetting) | Should -BeFalse
        Should -Invoke Invoke-Native -Times 0 -Exactly -ParameterFilter { $ArgumentList[0] -eq '--install' }
    }
}

Describe 'Invoke-Playbook' -Tag 'Unit' {
    BeforeAll {
        Mock Write-PlaybookVar {}
        Mock Write-StatusLine {}
        Mock Invoke-DistroCommand { return [pscustomobject]@{ ExitCode = 0; Output = @('/mnt/c/work/file') } }
        Mock Invoke-Native { return [pscustomobject]@{ ExitCode = 0; Output = @() } }
    }

    It 'runs apt''s /usr/bin/ansible-playbook as root, not whichever ansible-playbook comes first on PATH' {
        Invoke-Playbook -Settings (Get-TestSetting)
        Should -Invoke Invoke-Native -Times 1 -Exactly -ParameterFilter {
            $FilePath -eq 'wsl.exe' -and $ArgumentList -contains '/usr/bin/ansible-playbook' -and $ArgumentList -notcontains 'ansible-playbook' -and
            ($ArgumentList -join ' ') -like '-d Debian -u root --cd / --exec env * /usr/bin/ansible-playbook /mnt/c/work/file -e @/mnt/c/work/file'
        }
    }
}

Describe 'Invoke-Setup order' -Tag 'Unit' {
    BeforeAll {
        $script:Calls = New-Object -TypeName 'System.Collections.Generic.List[string]'
        foreach ($name in @('Initialize-DevDrive', 'Update-WslConfigFile', 'Install-Distro', 'Install-BootstrapPackage',
                'Initialize-LinuxUser', 'Invoke-Playbook', 'Unregister-ResumeTask', 'Show-Done', 'Register-ResumeTask')) {
            $body = [scriptblock]::Create("`$script:Calls.Add('$name')")
            Mock $name $body
        }
        Mock Assert-DistroAnsibleCore { $script:Calls.Add('Assert-DistroAnsibleCore'); return $true }
        Mock Test-DefaultUser { $script:Calls.Add('Test-DefaultUser'); return $true }
        Mock Install-WslPlatform { $script:Calls.Add('Install-WslPlatform'); return $script:PlatformNeedsReboot }
        Mock Test-WslPlatformReady { return $script:PlatformReady }
        Mock Read-YesNo { throw 'Read-YesNo must not be called with UseDefaults' }
    }

    BeforeEach {
        $script:Calls.Clear()
        $script:PlatformReady = $true
        $script:PlatformNeedsReboot = $false
    }

    It 'checks an existing distro before the WSL platform step, the Dev Drive, .wslconfig or any package' {
        Mock Test-DistroInstalled { return $true }
        Invoke-Setup -Settings (Get-TestSetting -Override @{ Option = 'B'; WslRoot = 'D:\WSL' }) -IsResume $false
        $script:Calls[0] | Should -BeExactly 'Assert-DistroAnsibleCore'
        $script:Calls[1] | Should -BeExactly 'Install-WslPlatform'
        @($script:Calls | Where-Object -FilterScript { $_ -eq 'Assert-DistroAnsibleCore' }).Count | Should -Be 1
        $script:Calls.IndexOf('Initialize-DevDrive') | Should -BeGreaterThan 1
    }

    It 'checks the WSL platform once and passes the result to the platform step' {
        Mock Test-DistroInstalled { return $true }
        Invoke-Setup -Settings (Get-TestSetting) -IsResume $false
        Should -Invoke Test-WslPlatformReady -Times 1 -Exactly
        Should -Invoke Install-WslPlatform -Times 1 -Exactly -ParameterFilter { $PlatformReady -eq $true }
    }

    It 'checks an existing distro right after the WSL platform step when WSL was not ready before it' {
        $script:PlatformReady = $false
        Mock Test-DistroInstalled { return $true }
        Invoke-Setup -Settings (Get-TestSetting) -IsResume $false
        Should -Invoke Test-DistroInstalled -Times 1 -Exactly
        @($script:Calls)[0..1] | Should -Be @('Install-WslPlatform', 'Assert-DistroAnsibleCore')
        @($script:Calls | Where-Object -FilterScript { $_ -eq 'Assert-DistroAnsibleCore' }).Count | Should -Be 1
    }

    It 'checks an existing distro again after the WSL platform step when the first check could not start it' {
        Mock Test-DistroInstalled { return $true }
        Mock Assert-DistroAnsibleCore { $script:Calls.Add('Assert-DistroAnsibleCore'); return (-not $DeferStartFailure) }
        Invoke-Setup -Settings (Get-TestSetting) -IsResume $false
        @($script:Calls)[0..2] | Should -Be @('Assert-DistroAnsibleCore', 'Install-WslPlatform', 'Assert-DistroAnsibleCore')
        @($script:Calls | Where-Object -FilterScript { $_ -eq 'Assert-DistroAnsibleCore' }).Count | Should -Be 2
        Should -Invoke Assert-DistroAnsibleCore -Times 1 -Exactly -ParameterFilter { $DeferStartFailure }
        Should -Invoke Assert-DistroAnsibleCore -Times 1 -Exactly -ParameterFilter { -not $DeferStartFailure -and -not $InstalledByThisRun }
    }

    It 'runs no WSL update when the check stops an existing distro' {
        Mock Test-DistroInstalled { return $true }
        Mock Assert-DistroAnsibleCore { throw 'Debian 12 is too old' }
        { Invoke-Setup -Settings (Get-TestSetting) -IsResume $false } | Should -Throw -ExpectedMessage 'Debian 12 is too old'
        Should -Invoke Install-WslPlatform -Times 0 -Exactly
    }

    It 'checks a new distro right after installing it, before any package or user' {
        Mock Test-DistroInstalled { return $false }
        Invoke-Setup -Settings (Get-TestSetting) -IsResume $false
        @($script:Calls | Where-Object -FilterScript { $_ -eq 'Assert-DistroAnsibleCore' }).Count | Should -Be 1
        $script:Calls.IndexOf('Assert-DistroAnsibleCore') | Should -Be ($script:Calls.IndexOf('Install-Distro') + 1)
        $script:Calls.IndexOf('Install-BootstrapPackage') | Should -BeGreaterThan $script:Calls.IndexOf('Assert-DistroAnsibleCore')
    }

    It 'tells the check that this run installed the distro' {
        Mock Test-DistroInstalled { return $false }
        Mock Install-Distro { $script:Calls.Add('Install-Distro'); return $true }
        Invoke-Setup -Settings (Get-TestSetting) -IsResume $false
        Should -Invoke Assert-DistroAnsibleCore -Times 1 -Exactly -ParameterFilter { $InstalledByThisRun -and -not $DeferStartFailure }
    }

    It 'changes nothing after the check stops the setup' {
        Mock Test-DistroInstalled { return $true }
        Mock Assert-DistroAnsibleCore { throw 'Debian 12 is too old' }
        { Invoke-Setup -Settings (Get-TestSetting -Override @{ Option = 'B'; WslRoot = 'D:\WSL' }) -IsResume $false } | Should -Throw -ExpectedMessage 'Debian 12 is too old'
        $script:Calls.Count | Should -Be 0
    }

    It 'fails, and does not report success, when the distro still starts as another user' {
        Mock Test-DistroInstalled { return $true }
        Mock Test-DefaultUser { $script:Calls.Add('Test-DefaultUser'); return $false }
        { Invoke-Setup -Settings (Get-TestSetting) -IsResume $true } | Should -Throw -ExpectedMessage "Debian still doesn't start as 'tester'*"
        $script:Calls | Should -Contain 'Test-DefaultUser'
        $script:Calls | Should -Not -Contain 'Show-Done'
    }

    It 'finishes when the distro starts as the Linux user' {
        Mock Test-DistroInstalled { return $true }
        Invoke-Setup -Settings (Get-TestSetting) -IsResume $false
        $script:Calls[-1] | Should -BeExactly 'Show-Done'
        $script:Calls.IndexOf('Unregister-ResumeTask') | Should -BeGreaterThan $script:Calls.IndexOf('Test-DefaultUser')
    }

    It 'refuses a distro other than Debian that is not installed, before the WSL platform step, the Dev Drive or .wslconfig' {
        Mock Test-DistroInstalled { return $false }
        $settings = Get-TestSetting -Override @{ Option = 'B'; WslRoot = 'D:\WSL'; DistroName = 'Ubuntu-22.04' }
        { Invoke-Setup -Settings $settings -IsResume $false } |
            Should -Throw -ExpectedMessage "-DistroName Ubuntu-22.04 isn't installed, and the setup only installs Debian (Debian 13, trixie, is the supported target)*Run Install-WslPython.cmd -DistroName Debian instead*"
        Should -Invoke Initialize-DevDrive -Times 0 -Exactly
        Should -Invoke Update-WslConfigFile -Times 0 -Exactly
        Should -Invoke Install-WslPlatform -Times 0 -Exactly
        Should -Invoke Install-Distro -Times 0 -Exactly
        $script:Calls.Count | Should -Be 0
    }

    It 'refuses a distro other than Debian before WSL is ready, without listing the distros' {
        $script:PlatformReady = $false
        Mock Test-DistroInstalled { return $true }
        { Invoke-Setup -Settings (Get-TestSetting -Override @{ DistroName = 'Ubuntu-22.04' }) -IsResume $false } |
            Should -Throw -ExpectedMessage "-DistroName Ubuntu-22.04 can't be checked, because WSL 2 isn't ready to list the installed distros, and the setup only installs Debian*"
        Should -Invoke Test-DistroInstalled -Times 0 -Exactly
        $script:Calls.Count | Should -Be 0
    }

    It 'says to run wsl --update when WSL is not ready, in case the distro is installed on an old inbox WSL' {
        $message = ''
        try { Assert-NewDistroSupported -Settings (Get-TestSetting -Override @{ DistroName = 'Ubuntu-22.04' }) -Installed $false -PlatformReady $false } catch { $message = $_.Exception.Message }
        $message.Contains('before it changes WSL, .wslconfig or the Dev Drive. If Ubuntu-22.04 is already installed, run wsl --update, then run the setup again. Otherwise, run Install-WslPython.cmd -DistroName Debian instead.') | Should -BeTrue -Because $message
    }

    It 'does not mention wsl --update when WSL is ready and the distro is not installed' {
        $message = ''
        try { Assert-NewDistroSupported -Settings (Get-TestSetting -Override @{ DistroName = 'Ubuntu-22.04' }) -Installed $false -PlatformReady $true } catch { $message = $_.Exception.Message }
        $message.Contains("isn't installed, and the setup only installs Debian") | Should -BeTrue -Because $message
        $message.Contains('before it changes WSL, .wslconfig or the Dev Drive. Run Install-WslPython.cmd -DistroName Debian instead.') | Should -BeTrue -Because $message
        $message | Should -Not -BeLike '*wsl --update*'
    }

    It 'lets an installed distro other than Debian through to the ansible-core check' {
        Mock Test-DistroInstalled { return $true }
        Invoke-Setup -Settings (Get-TestSetting -Override @{ DistroName = 'Ubuntu-24.04' }) -IsResume $false
        $script:Calls[0] | Should -BeExactly 'Assert-DistroAnsibleCore'
        $script:Calls | Should -Contain 'Install-Distro'
    }

    It 'lets Debian through when it is not installed yet, and when WSL is not ready' {
        Mock Test-DistroInstalled { return $false }
        { Invoke-Setup -Settings (Get-TestSetting) -IsResume $false } | Should -Not -Throw
        $script:PlatformReady = $false
        { Invoke-Setup -Settings (Get-TestSetting -Override @{ DistroName = 'debian' }) -IsResume $false } | Should -Not -Throw
        $script:Calls | Should -Contain 'Install-Distro'
    }

    It 'does not look at the distro when WSL needs a reboot first' {
        $script:PlatformReady = $false
        $script:PlatformNeedsReboot = $true
        Mock Test-DistroInstalled { return $true }
        Invoke-Setup -Settings (Get-TestSetting) -IsResume $false
        Should -Invoke Test-DistroInstalled -Times 0 -Exactly
        @($script:Calls) | Should -Be @('Install-WslPlatform', 'Register-ResumeTask')
    }
}
