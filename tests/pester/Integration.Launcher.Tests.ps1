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

    It 'passes Option B values through, lower case included' {
        $result = Invoke-Launcher -Arguments '-Option b -DevDriveLetter e -DryRun'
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

    It 'runs the launcher''s own elevation command from a folder named "x (1)" and keeps "Alice & Bob!" whole' {
        # The runner is already elevated, so the launcher never reaches that command by itself. The test takes
        # the PowerShell command from the .cmd as it stands, so it runs the very same cmd.exe command line,
        # and swaps only -Verb RunAs for waiting on the window and capturing what it prints.
        $folder = Join-Path -Path $script:Scratch -ChildPath 'x (1)'
        $null = New-Item -ItemType Directory -Path $folder
        Copy-Item -LiteralPath $script:Launcher -Destination $folder
        Copy-Item -LiteralPath (Get-SetupScriptPath) -Destination $folder
        $copy = Join-Path -Path $folder -ChildPath 'Install-WslPython.cmd'

        $lines = @(Get-Content -LiteralPath $script:Launcher | Where-Object -FilterScript { $_ -match 'Start-Process' })
        $lines.Count | Should -Be 1 -Because 'the launcher elevates with one Start-Process line'
        $match = [regex]::Match($lines[0], '^"%SystemRoot%\\System32\\WindowsPowerShell\\v1\.0\\powershell\.exe" -NoProfile -Command "(?<command>[^"]+)"$')
        $match.Success | Should -BeTrue -Because "the elevation line must keep its shape: $($lines[0])"
        $command = $match.Groups['command'].Value
        $command | Should -BeLike "*-ArgumentList ('/d /v:off /s /c ' + *"
        $command | Should -BeLike '* -Verb RunAs'
        $command = $command.Replace('Start-Process ', '$p = Start-Process ')
        $command = $command.Substring(0, $command.Length - ' -Verb RunAs'.Length) +
        ' -Wait -PassThru -NoNewWindow -RedirectStandardInput $env:WSLPY_TEST_IN -RedirectStandardOutput $env:WSLPY_TEST_OUT -RedirectStandardError $env:WSLPY_TEST_ERR; exit [int]$p.ExitCode'

        $inFile = Join-Path -Path $script:Scratch -ChildPath 'elevated-in.txt'
        $outFile = Join-Path -Path $script:Scratch -ChildPath 'elevated-out.txt'
        $errFile = Join-Path -Path $script:Scratch -ChildPath 'elevated-err.txt'
        # Empty stdin, so the launcher's final pause returns at once.
        [IO.File]::WriteAllText($inFile, '')

        $start = New-Object -TypeName System.Diagnostics.ProcessStartInfo
        $start.FileName = Join-Path -Path $env:SystemRoot -ChildPath 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $start.Arguments = '-NoProfile -NonInteractive -EncodedCommand ' + [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
        $start.UseShellExecute = $false
        # What the first, unelevated pass of the launcher stores before it elevates.
        $start.EnvironmentVariables['WSLPY_SELF'] = $copy
        $start.EnvironmentVariables['WSLPY_ARGS'] = '-GitUserName "Alice & Bob!" -PythonVersions 3.14,3.15 -DryRun'
        $start.EnvironmentVariables['WSLPY_TEST_IN'] = $inFile
        $start.EnvironmentVariables['WSLPY_TEST_OUT'] = $outFile
        $start.EnvironmentVariables['WSLPY_TEST_ERR'] = $errFile
        $process = [System.Diagnostics.Process]::Start($start)
        if (-not $process.WaitForExit(300000)) {
            $process.Kill()
            throw 'The elevation command did not finish within 5 minutes.'
        }
        $exitCode = $process.ExitCode

        $output = @()
        if (Test-Path -LiteralPath $outFile) { $output = @(Get-Content -LiteralPath $outFile) }
        $errors = ''
        if (Test-Path -LiteralPath $errFile) { $errors = (Get-Content -LiteralPath $errFile) -join [Environment]::NewLine }
        Write-Information -MessageData (($output -join [Environment]::NewLine) + [Environment]::NewLine + $errors) -InformationAction Continue

        $exitCode | Should -Be 0 -Because $errors
        $line = @($output | Where-Object -FilterScript { $_ -like 'DRYRUN-SETTINGS *' } | Select-Object -First 1)
        $line.Count | Should -Be 1 -Because 'the elevated pass must reach the dry run'
        $settings = $line[0].Substring('DRYRUN-SETTINGS '.Length) | ConvertFrom-Json
        $settings.GitUserName | Should -BeExactly 'Alice & Bob!'
        @($settings.PythonVersions) | Should -Be @('3.14', '3.15')
        $output -join "`n" | Should -Not -Match 'Still no administrator rights|Asking for administrator rights'
    }

    It 'changed nothing: no work folder, no .wslconfig change, no resume task' {
        Test-Path -LiteralPath $script:WorkFolder | Should -Be $script:WorkFolderBefore
        $hash = if (Test-Path -LiteralPath $script:WslConfig) { (Get-FileHash -LiteralPath $script:WslConfig).Hash } else { '' }
        $hash | Should -Be $script:WslConfigBefore
        ($null -ne (Get-ScheduledTask -TaskName 'WslPythonSetup-Resume' -ErrorAction SilentlyContinue)) | Should -Be $script:TaskBefore
    }
}
