#Requires -Version 5.1
# WindowsIntegration: CI ONLY. Registers and removes a uniquely named scheduled task on a GitHub-hosted runner.
# It skips itself everywhere else (see Test-CiWindowsRunner). Never run it on your own PC.
Set-StrictMode -Version Latest

BeforeDiscovery {
    . (Join-Path -Path $PSScriptRoot -ChildPath 'TestHelpers.ps1')
    $script:SkipIntegration = -not (Test-CiWindowsRunner)
}

Describe 'Register-ResumeTask and Unregister-ResumeTask' -Tag 'WindowsIntegration' -Skip:$script:SkipIntegration {
    BeforeAll {
        $script:TestTaskName = ''
        . (Join-Path -Path $PSScriptRoot -ChildPath 'TestHelpers.ps1')
        Confirm-CiWindowsRunner
        . (Get-SetupScriptPath)
        $script:TestTaskName = 'WslPySetupTest-{0}' -f [guid]::NewGuid().ToString('N')
        # The task points at a file that doesn't exist; it is never started.
        $script:PayloadScriptPath = Join-Path -Path $env:RUNNER_TEMP -ChildPath ('wslpy-task-{0}\payload\Install-WslPython.ps1' -f [guid]::NewGuid().ToString('N'))
        $script:RealTaskBefore = $null -ne (Get-ScheduledTask -TaskName 'WslPythonSetup-Resume' -ErrorAction SilentlyContinue)
    }

    AfterAll {
        if ($script:TestTaskName -ne '') {
            Unregister-ScheduledTask -TaskName $script:TestTaskName -Confirm:$false -ErrorAction SilentlyContinue
        }
    }

    It 'registers the task with the expected action, trigger, principal and settings' {
        Register-ResumeTask -TaskName $script:TestTaskName
        $task = Get-ScheduledTask -TaskName $script:TestTaskName
        $task | Should -Not -BeNullOrEmpty

        $action = @($task.Actions)[0]
        $action.Execute | Should -Be 'powershell.exe'
        $action.Arguments | Should -BeExactly ('-NoProfile -ExecutionPolicy Bypass -NoExit -File "{0}" -Resume -FromTask' -f $script:PayloadScriptPath)

        $trigger = @($task.Triggers)[0]
        $trigger.CimClass.CimClassName | Should -Be 'MSFT_TaskLogonTrigger'
        $trigger.UserId | Should -BeLike "*$env:USERNAME"

        $task.Principal.RunLevel | Should -Be 'Highest'
        $task.Principal.LogonType | Should -Be 'Interactive'
        $task.Settings.DisallowStartIfOnBatteries | Should -BeFalse
        $task.Settings.StopIfGoingOnBatteries | Should -BeFalse
        $task.Settings.ExecutionTimeLimit | Should -Be 'PT0S'
    }

    It 're-registers over an existing task without an error' {
        { Register-ResumeTask -TaskName $script:TestTaskName } | Should -Not -Throw
        @(Get-ScheduledTask -TaskName $script:TestTaskName).Count | Should -Be 1
    }

    It 'removes the task, and a second removal is a no-op' {
        Unregister-ResumeTask -TaskName $script:TestTaskName
        Get-ScheduledTask -TaskName $script:TestTaskName -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
        { Unregister-ResumeTask -TaskName $script:TestTaskName } | Should -Not -Throw
    }

    It 'never touched the real WslPythonSetup-Resume task' {
        $after = $null -ne (Get-ScheduledTask -TaskName 'WslPythonSetup-Resume' -ErrorAction SilentlyContinue)
        $after | Should -Be $script:RealTaskBefore
    }
}
