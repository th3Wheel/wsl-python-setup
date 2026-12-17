#Requires -Version 5.1
# WindowsIntegration: CI ONLY. Reads (changes nothing) the user of this Windows session and the owner of its
# desktop shell on a GitHub-hosted runner, to prove that the session API call works in both PowerShell versions
# and that the over-the-shoulder check lets the elevated CI job through.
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

    It 'reads the session''s user through the session API, and it is nobody or the job account' {
        $sessionId = [System.Diagnostics.Process]::GetCurrentProcess().SessionId
        $name = Get-WtsSessionString -SessionId $sessionId -InfoClass 5
        $domain = Get-WtsSessionString -SessionId $sessionId -InfoClass 7
        Write-Information -MessageData "Session $sessionId user: '$domain\$name'" -InformationAction Continue
        $sid = Get-SessionSignedInSid
        if ($name -eq '') {
            $sid | Should -BeExactly ''
        }
        else {
            $sid | Should -BeExactly (Get-CurrentUserSid)
        }
    }

    It 'counts the desktop shells in this session, and any it finds belong to the job account' {
        $shells = Get-SessionShellOwner
        $shown = '(none)'
        if ($shells.Sids.Count -gt 0) { $shown = $shells.Sids -join ', ' }
        Write-Information -MessageData "Desktop shells in this session: $($shells.ShellCount); owners: $shown" -InformationAction Continue
        $shells.Sids.Count | Should -BeLessOrEqual $shells.ShellCount
        if ($shells.ShellCount -gt 0) { $shells.Sids.Count | Should -BeGreaterThan 0 -Because 'the elevated job can read the owner of its own desktop' }
        foreach ($owner in $shells.Sids) {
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
