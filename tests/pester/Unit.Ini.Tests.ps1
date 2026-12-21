#Requires -Version 5.1
# Unit tests: safe on any machine. Merge-IniSetting only edits an in-memory list; Update-WslConfigFile writes
# only under TestDrive (USERPROFILE points there) and every wsl.exe call is mocked.
Set-StrictMode -Version Latest

BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath 'TestHelpers.ps1')
    . (Get-SetupScriptPath)
}

Describe 'Merge-IniSetting' -Tag 'Unit' {
    It 'adds the section and key to an empty file' {
        $lines = ConvertTo-LineList
        Merge-IniSetting -Lines $lines -Section 'wsl2' -Key 'guiApplications' -Value 'false' | Should -BeTrue
        @($lines) | Should -Be @('[wsl2]', 'guiApplications=false')
    }

    It 'adds a new section after a blank line, keeping the other section' {
        $lines = ConvertTo-LineList -Line @('[general]', 'instanceIdleTimeout=60000')
        Merge-IniSetting -Lines $lines -Section 'wsl2' -Key 'guiApplications' -Value 'false' | Should -BeTrue
        @($lines) | Should -Be @('[general]', 'instanceIdleTimeout=60000', '', '[wsl2]', 'guiApplications=false')
    }

    It 'returns false and changes nothing when the value is already set (any key case, spaces)' {
        $original = @('# my settings', '[WSL2]', 'GuiApplications = false', 'memory=8GB')
        $lines = ConvertTo-LineList -Line $original
        Merge-IniSetting -Lines $lines -Section 'wsl2' -Key 'guiApplications' -Value 'false' | Should -BeFalse
        @($lines) | Should -Be $original
    }

    It 'replaces a different value in place, keeping the key spelling and spacing' {
        $lines = ConvertTo-LineList -Line @('[wsl2]', 'memory=8GB', 'GUIApplications = true', 'swap=0')
        Merge-IniSetting -Lines $lines -Section 'wsl2' -Key 'guiApplications' -Value 'false' | Should -BeTrue
        @($lines) | Should -Be @('[wsl2]', 'memory=8GB', 'GUIApplications = false', 'swap=0')
    }

    It 'inserts a missing key after the last line of its section, before blank lines and the next section' {
        $lines = ConvertTo-LineList -Line @('[wsl2]', 'memory=8GB', '', '[general]', 'a=b')
        Merge-IniSetting -Lines $lines -Section 'wsl2' -Key 'guiApplications' -Value 'false' | Should -BeTrue
        @($lines) | Should -Be @('[wsl2]', 'memory=8GB', 'guiApplications=false', '', '[general]', 'a=b')
    }

    It 'matches a section header with spaces and another case' {
        $lines = ConvertTo-LineList -Line @(' [ Wsl2 ] ', 'memory=4GB')
        Merge-IniSetting -Lines $lines -Section 'wsl2' -Key 'guiApplications' -Value 'false' | Should -BeTrue
        @($lines) | Should -Be @(' [ Wsl2 ] ', 'memory=4GB', 'guiApplications=false')
    }

    It 'leaves the same key in another section alone' {
        $lines = ConvertTo-LineList -Line @('[general]', 'guiApplications=true')
        Merge-IniSetting -Lines $lines -Section 'wsl2' -Key 'guiApplications' -Value 'false' | Should -BeTrue
        @($lines) | Should -Be @('[general]', 'guiApplications=true', '', '[wsl2]', 'guiApplications=false')
    }

    It 'keeps comments in the section' {
        $lines = ConvertTo-LineList -Line @('# top', '[wsl2]', '# keep me', 'memory=4GB', '; and me')
        Merge-IniSetting -Lines $lines -Section 'wsl2' -Key 'swapFile' -Value 'D:\\WSL\\swap.vhdx' | Should -BeTrue
        @($lines) | Should -Be @('# top', '[wsl2]', '# keep me', 'memory=4GB', '; and me', 'swapFile=D:\\WSL\\swap.vhdx')
    }

    It 'adds to an empty section at the end of the file' {
        $lines = ConvertTo-LineList -Line @('[wsl2]')
        Merge-IniSetting -Lines $lines -Section 'wsl2' -Key 'guiApplications' -Value 'false' | Should -BeTrue
        @($lines) | Should -Be @('[wsl2]', 'guiApplications=false')
    }

    It 'is idempotent for the Option B keys (doubled backslashes)' {
        $lines = ConvertTo-LineList
        $wanted = @(
            @('wsl2', 'guiApplications', 'false'),
            @('wsl2', 'swapFile', 'D:\\WSL\\swap.vhdx'),
            @('wsl2', 'crashDumpFolder', 'D:\\WSL\\crashes')
        )
        foreach ($item in $wanted) { $null = Merge-IniSetting -Lines $lines -Section $item[0] -Key $item[1] -Value $item[2] }
        $first = @($lines)
        foreach ($item in $wanted) {
            Merge-IniSetting -Lines $lines -Section $item[0] -Key $item[1] -Value $item[2] | Should -BeFalse
        }
        @($lines) | Should -Be $first
        $first | Should -Be @('[wsl2]', 'guiApplications=false', 'swapFile=D:\\WSL\\swap.vhdx', 'crashDumpFolder=D:\\WSL\\crashes')
    }
}

Describe 'Update-WslConfigFile' -Tag 'Unit' {
    BeforeAll {
        $script:SavedProfile = $env:USERPROFILE
        $script:ConfigPath = Join-Path -Path $TestDrive -ChildPath '.wslconfig'
        # A folder on a drive that exists here: Join-Path refuses a drive letter that this machine lacks.
        $script:OptionB = Get-TestSetting -Override @{ Option = 'B'; WslRoot = (Join-Path -Path $TestDrive -ChildPath 'WSL') }
        Mock Write-Host {}
    }

    BeforeEach {
        $env:USERPROFILE = $TestDrive
        Get-ChildItem -LiteralPath $TestDrive -Force | Remove-Item -Force
        Mock Invoke-Native { return [pscustomobject]@{ ExitCode = 0; Output = @() } }
    }

    AfterAll {
        $env:USERPROFILE = $script:SavedProfile
    }

    It 'does not add distributionInstallPath for Option B' {
        Update-WslConfigFile -Settings $script:OptionB
        $text = [IO.File]::ReadAllText($script:ConfigPath)
        $text | Should -Match '(?m)^swapFile='
        $text | Should -Match '(?m)^crashDumpFolder='
        $text | Should -Not -Match 'distributionInstallPath'
        $text | Should -Not -Match '\[general\]'
    }

    It 'leaves a distributionInstallPath of your own as it was' {
        [IO.File]::WriteAllText($script:ConfigPath, "[general]`r`ndistributionInstallPath=E:\\Distros`r`n")
        Update-WslConfigFile -Settings $script:OptionB
        $lines = @([IO.File]::ReadAllLines($script:ConfigPath))
        @($lines | Where-Object -FilterScript { $_ -match 'distributionInstallPath' }) | Should -Be @('distributionInstallPath=E:\\Distros')
        $lines[0] | Should -BeExactly '[general]'
    }

    Context 'shutting WSL down' {
        BeforeEach {
            $script:RunningOutput = @()
            $script:ListExit = 0
            $script:ShutdownExit = 0
            Mock Invoke-Native -ParameterFilter { $ArgumentList[0] -eq '--list' } {
                return [pscustomobject]@{ ExitCode = $script:ListExit; Output = $script:RunningOutput }
            }
            Mock Invoke-Native -ParameterFilter { $ArgumentList[0] -eq '--shutdown' } {
                return [pscustomobject]@{ ExitCode = $script:ShutdownExit; Output = @() }
            }
        }

        It 'shuts WSL down after a change even when no distro runs, without the warning' {
            Update-WslConfigFile -Settings (Get-TestSetting)
            Should -Invoke Invoke-Native -Times 1 -Exactly -ParameterFilter { $ArgumentList[0] -eq '--shutdown' -and $AllowFailure }
            Should -Invoke Write-Host -Times 0 -Exactly -ParameterFilter { [string]$Object -like '*WARN*' }
        }

        It 'warns, then shuts WSL down, when a distro runs' {
            $script:RunningOutput = @('Debian', '')
            Update-WslConfigFile -Settings (Get-TestSetting)
            Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { [string]$Object -like '*WARN*WSL is running; shutting it down*' }
            Should -Invoke Invoke-Native -Times 1 -Exactly -ParameterFilter { $ArgumentList[0] -eq '--shutdown' }
        }

        It 'warns that open WSL windows may close, then shuts WSL down, when the running distros can''t be listed' {
            $script:ListExit = 1
            Update-WslConfigFile -Settings (Get-TestSetting)
            Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { [string]$Object -like '*WARN*Could not list the running WSL distros (exit code 1)*may close*' }
            Should -Invoke Invoke-Native -Times 1 -Exactly -ParameterFilter { $ArgumentList[0] -eq '--shutdown' }
        }

        It 'warns, and carries on, when wsl --shutdown fails' {
            $script:ShutdownExit = 1
            { Update-WslConfigFile -Settings (Get-TestSetting) } | Should -Not -Throw
            Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { [string]$Object -like '*WARN*wsl --shutdown failed (exit code 1)*Debian*' }
        }

        It 'leaves WSL running when the file already has the settings' {
            Update-WslConfigFile -Settings (Get-TestSetting)
            Update-WslConfigFile -Settings (Get-TestSetting)
            Should -Invoke Invoke-Native -Times 1 -Exactly -ParameterFilter { $ArgumentList[0] -eq '--shutdown' }
            Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { [string]$Object -like '*OK*already has the needed settings*' }
        }
    }
}
