#Requires -Version 5.1
# Unit tests: safe on any machine. They only read Install-WslPython.cmd as text; nothing runs.
Set-StrictMode -Version Latest

BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath 'TestHelpers.ps1')
    $script:LauncherPath = Join-Path -Path (Get-RepoRootPath) -ChildPath 'Install-WslPython.cmd'
    # Every line that cmd runs: comments (rem) are left out, everything else counts.
    $script:CommandLines = @(Get-Content -LiteralPath $script:LauncherPath | Where-Object -FilterScript {
            $_ -notmatch '^\s*(@?rem(\s|$)|::)'
        })
}

Describe 'Install-WslPython.cmd calls system tools by full path' -Tag 'Unit' {
    It 'has command lines to check' {
        $script:CommandLines.Count | Should -BeGreaterThan 10
    }

    It 'calls <Tool> only as <Expected>' -ForEach @(
        @{ Tool = 'fltmc'; Expected = '"%SystemRoot%\System32\fltmc.exe"' }
        @{ Tool = 'powershell'; Expected = '"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"' }
    ) {
        # cmd looks in the current folder before PATH, and on a double-click that is the launcher's own folder.
        # Each mention must be the end of the full, quoted path (the tool name, .exe, then the closing quote).
        $found = 0
        foreach ($line in $script:CommandLines) {
            foreach ($match in [regex]::Matches($line, '(?i)\b' + [regex]::Escape($Tool) + '(\.exe)?\b')) {
                $found++
                $start = $match.Index + $match.Length + 1 - $Expected.Length
                $start | Should -BeGreaterOrEqual 0 -Because "a bare call is left: $line"
                $line.Substring($start, $Expected.Length) | Should -BeExactly $Expected -Because "a bare call is left: $line"
            }
        }
        $found | Should -BeGreaterThan 0 -Because "the launcher calls $Tool"
    }

    It 'starts the elevated pass through the system cmd.exe' {
        $line = @($script:CommandLines | Where-Object -FilterScript { $_ -match 'Start-Process' })
        $line.Count | Should -Be 1
        $line[0] | Should -BeLike "*-FilePath (`$env:SystemRoot + '\System32\cmd.exe')*"
    }
}
