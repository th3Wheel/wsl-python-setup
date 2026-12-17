#Requires -Version 5.1
# WindowsIntegration: CI ONLY. Reads (changes nothing) the owner of the desktop shell in this session on a
# GitHub-hosted runner, to prove the over-the-shoulder check lets the elevated CI job through.
# It skips itself everywhere else (see Test-CiWindowsRunner). Never run it on your own PC.
Set-StrictMode -Version Latest

BeforeDiscovery {
    . (Join-Path -Path $PSScriptRoot -ChildPath 'TestHelpers.ps1')
    $script:SkipIntegration = -not (Test-CiWindowsRunner)
}

Describe 'Assert-SessionUser on an elevated runner' -Tag 'WindowsIntegration' -Skip:$script:SkipIntegration {
    BeforeAll {
        . (Join-Path -Path $PSScriptRoot -ChildPath 'TestHelpers.ps1')
        Confirm-CiWindowsRunner
        . (Get-SetupScriptPath)
    }

    It 'finds no desktop shell in this session, or only one owned by the job account' {
        $owners = @(Get-SessionShellOwnerSid)
        $shown = '(none)'
        if ($owners.Count -gt 0) { $shown = $owners -join ', ' }
        Write-Information -MessageData "Desktop shell owners in this session: $shown" -InformationAction Continue
        foreach ($owner in $owners) {
            $owner | Should -BeExactly (Get-CurrentUserSid)
        }
    }

    It 'lets the job account through' {
        { Assert-SessionUser } | Should -Not -Throw
    }

    It 'names the job account' {
        ConvertTo-AccountName -Sid (Get-CurrentUserSid) | Should -BeLike "*\$env:USERNAME"
    }
}
