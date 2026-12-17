#Requires -Version 5.1
# WindowsIntegration: CI ONLY. Runs Install-WslPython.cmd with -DryRun on a GitHub-hosted runner, which is
# already elevated (so fltmc succeeds and no UAC prompt appears). -DryRun stops before any change.
# It skips itself everywhere else (see Test-CiWindowsRunner). Never run it on your own PC.
Set-StrictMode -Version Latest

BeforeDiscovery {
    . (Join-Path -Path $PSScriptRoot -ChildPath 'TestHelpers.ps1')
    $script:SkipIntegration = -not (Test-CiWindowsRunner)
}

Describe 'Install-WslPython.cmd passes arguments through (-DryRun)' -Tag 'WindowsIntegration' -Skip:$script:SkipIntegration {
    BeforeAll {
        $script:Scratch = ''
        . (Join-Path -Path $PSScriptRoot -ChildPath 'TestHelpers.ps1')
        Confirm-CiWindowsRunner
        $script:Scratch = Initialize-CiScratchFolder -Prefix 'wslpy-cmd'
        $script:Launcher = Join-Path -Path (Get-RepoRootPath) -ChildPath 'Install-WslPython.cmd'

        # Fail fast, before anything runs, if the script lost its -DryRun switch.
        $tokens = $null
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Get-SetupScriptPath), [ref]$tokens, [ref]$errors)
        $names = @($ast.ParamBlock.Parameters | ForEach-Object -Process { $_.Name.VariablePath.UserPath })
        if ($names -notcontains 'DryRun') { throw 'Install-WslPython.ps1 has no -DryRun switch; refusing to run the launcher.' }

        # What a real run would create or change; a dry run must leave all of it alone.
        $script:WorkFolder = Join-Path -Path $env:ProgramFiles -ChildPath 'WslPythonSetup'
        $script:WslConfig = Join-Path -Path $env:USERPROFILE -ChildPath '.wslconfig'
        $script:WorkFolderBefore = Test-Path -LiteralPath $script:WorkFolder
        $script:WslConfigBefore = if (Test-Path -LiteralPath $script:WslConfig) { (Get-FileHash -LiteralPath $script:WslConfig).Hash } else { '' }
        $script:TaskBefore = $null -ne (Get-ScheduledTask -TaskName 'WslPythonSetup-Resume' -ErrorAction SilentlyContinue)

        function Invoke-Launcher {
            [CmdletBinding()]
            [OutputType([pscustomobject])]
            param([Parameter(Mandatory)] [string] $Arguments)
            # A wrapper batch file keeps cmd.exe quoting out of PowerShell's hands.
            # stdin comes from NUL, so the launcher's final pause returns at once.
            $wrapper = Join-Path -Path $script:Scratch -ChildPath ('run-{0}.cmd' -f [guid]::NewGuid().ToString('N'))
            $body = "@echo off`r`ncall `"$script:Launcher`" $Arguments < NUL`r`nexit /b %errorlevel%`r`n"
            [IO.File]::WriteAllText($wrapper, $body, [Text.Encoding]::ASCII)
            $output = @(& cmd.exe /d /c $wrapper 2>&1 | ForEach-Object -Process { [string]$_ })
            $exitCode = $LASTEXITCODE
            Write-Information -MessageData ($output -join [Environment]::NewLine) -InformationAction Continue
            $line = @($output | Where-Object -FilterScript { $_ -like 'DRYRUN-SETTINGS *' } | Select-Object -First 1)
            $settings = $null
            if ($line.Count -gt 0) { $settings = $line[0].Substring('DRYRUN-SETTINGS '.Length) | ConvertFrom-Json }
            return [pscustomobject]@{ ExitCode = $exitCode; Output = $output; Settings = $settings }
        }
    }

    AfterAll {
        Clear-CiScratchFolder -Path $script:Scratch
    }

    It 'splits -PythonVersions 3.14,3.15 and keeps a quoted name with an apostrophe' {
        $result = Invoke-Launcher -Arguments "-PythonVersions 3.14,3.15 -GitUserName `"Tester O'Test`" -DryRun"
        $result.ExitCode | Should -Be 0
        $result.Settings | Should -Not -BeNullOrEmpty
        @($result.Settings.PythonVersions) | Should -Be @('3.14', '3.15')
        $result.Settings.GitUserName | Should -BeExactly "Tester O'Test"
        $result.Settings.Option | Should -BeExactly 'A'
        $result.Settings.LinuxUser | Should -MatchExactly '^[a-z_][a-z0-9_-]{0,31}$'
        $result.Output -join "`n" | Should -Match 'INFO +Dry run: nothing was changed\.'
        $result.Output -join "`n" | Should -Not -Match 'Asking for administrator rights'
    }

    It 'strips the --wslpy-elevated marker and passes the rest through' {
        $result = Invoke-Launcher -Arguments '--wslpy-elevated -PythonVersions 3.14,3.15 -DefaultPython 3.15 -DryRun'
        $result.ExitCode | Should -Be 0
        @($result.Settings.PythonVersions) | Should -Be @('3.14', '3.15')
        $result.Settings.DefaultPython | Should -BeExactly '3.15'
        $result.Output -join "`n" | Should -Not -Match 'Still no administrator rights|Asking for administrator rights'
    }

    It 'keeps a quoted argument with & and ! whole' {
        $result = Invoke-Launcher -Arguments '-GitUserName "Alice & Bob!" -PythonVersions 3.14,3.15 -DryRun'
        $result.ExitCode | Should -Be 0
        $result.Settings | Should -Not -BeNullOrEmpty
        $result.Settings.GitUserName | Should -BeExactly 'Alice & Bob!'
        @($result.Settings.PythonVersions) | Should -Be @('3.14', '3.15')
    }

    It 'keeps a quoted argument with & and ! whole after the --wslpy-elevated marker' {
        $result = Invoke-Launcher -Arguments '--wslpy-elevated -GitUserName "Alice & Bob!" -DryRun'
        $result.ExitCode | Should -Be 0
        $result.Settings | Should -Not -BeNullOrEmpty
        $result.Settings.GitUserName | Should -BeExactly 'Alice & Bob!'
        $result.Output -join "`n" | Should -Not -Match 'Still no administrator rights|Asking for administrator rights'
    }

    It 'passes Option B values through' {
        $result = Invoke-Launcher -Arguments '-Option B -DevDriveLetter e -DryRun'
        $result.ExitCode | Should -Be 0
        $result.Settings.Option | Should -BeExactly 'B'
        $result.Settings.DevDriveLetter | Should -BeExactly 'E'
        $result.Settings.WslRoot | Should -BeExactly 'E:\WSL'
    }

    It 'returns exit code 1 and the error for invalid settings' {
        $result = Invoke-Launcher -Arguments '-PythonVersions 3.14 -DefaultPython 3.15 -DryRun'
        $result.ExitCode | Should -Be 1
        $result.Settings | Should -BeNullOrEmpty
        $result.Output -join "`n" | Should -Match 'ERROR .*must be one of PythonVersions'
    }

    It 'changed nothing: no work folder, no .wslconfig change, no resume task' {
        Test-Path -LiteralPath $script:WorkFolder | Should -Be $script:WorkFolderBefore
        $hash = if (Test-Path -LiteralPath $script:WslConfig) { (Get-FileHash -LiteralPath $script:WslConfig).Hash } else { '' }
        $hash | Should -Be $script:WslConfigBefore
        ($null -ne (Get-ScheduledTask -TaskName 'WslPythonSetup-Resume' -ErrorAction SilentlyContinue)) | Should -Be $script:TaskBefore
    }
}
