#Requires -Version 5.1
# Unit tests: safe on any machine. The Windows round-trip compiles a P/Invoke helper in memory only.
Set-StrictMode -Version Latest

BeforeDiscovery {
    # -Skip below calls Test-WindowsHost while Pester discovers the tests, before any BeforeAll runs.
    . (Join-Path -Path $PSScriptRoot -ChildPath 'TestHelpers.ps1')
}

BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath 'TestHelpers.ps1')
    . (Get-SetupScriptPath)

    if ((Test-WindowsHost) -and -not ('WslPyTest.ArgvParser' -as [type])) {
        # The real Windows parser (CommandLineToArgvW follows the same rules as the C runtime).
        Add-Type -Namespace 'WslPyTest' -Name 'ArgvParser' -MemberDefinition @'
[DllImport("shell32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
private static extern IntPtr CommandLineToArgvW(string lpCmdLine, out int pNumArgs);
[DllImport("kernel32.dll")]
private static extern IntPtr LocalFree(IntPtr hMem);
public static string[] Split(string commandLine) {
    int count;
    IntPtr argv = CommandLineToArgvW(commandLine, out count);
    if (argv == IntPtr.Zero) { throw new System.ComponentModel.Win32Exception(); }
    try {
        string[] result = new string[count];
        for (int i = 0; i < count; i++) {
            result[i] = Marshal.PtrToStringUni(Marshal.ReadIntPtr(argv, i * IntPtr.Size));
        }
        return result;
    }
    finally { LocalFree(argv); }
}
'@
    }
}

Describe 'ConvertTo-CommandLineArgument' -Tag 'Unit' {
    It 'encodes <Label> as <Expected>' -ForEach @(
        @{ Label = 'a plain word'; Value = 'plain'; Expected = 'plain' }
        @{ Label = 'an empty string'; Value = ''; Expected = '""' }
        @{ Label = 'a space'; Value = 'a b'; Expected = '"a b"' }
        @{ Label = 'a tab'; Value = "a`tb"; Expected = "`"a`tb`"" }
        @{ Label = 'quotes'; Value = 'say "hi"'; Expected = '"say \"hi\""' }
        @{ Label = 'backslashes without spaces'; Value = 'back\slash\'; Expected = 'back\slash\' }
        @{ Label = 'a trailing backslash with a space'; Value = 'C:\Program Files\x\'; Expected = '"C:\Program Files\x\\"' }
        @{ Label = 'a backslash before a quote'; Value = 'q\"x'; Expected = '"q\\\"x"' }
        @{ Label = 'a UNC path'; Value = '\\server\share'; Expected = '\\server\share' }
    ) {
        ConvertTo-CommandLineArgument -Argument $Value | Should -BeExactly $Expected
    }

    It 'round-trips every argument through the Windows parser' -Skip:(-not (Test-WindowsHost)) {
        $arguments = @('plain', '', 'a b', "a`tb", 'say "hi"', 'back\slash\', 'trail\\', 'q\"x', 'C:\Program Files\x\',
            '\\server\share\', '"', '\', '\"', 'a\\"b c', "Tester O'Test", '-d', 'Debian', '--exec', 'passwd', 'tester')
        $line = 'prog.exe ' + (@($arguments | ForEach-Object -Process { ConvertTo-CommandLineArgument -Argument $_ }) -join ' ')
        $parsed = [WslPyTest.ArgvParser]::Split($line)
        $parsed.Count | Should -Be ($arguments.Count + 1)
        for ($i = 0; $i -lt $arguments.Count; $i++) {
            $parsed[$i + 1] | Should -BeExactly $arguments[$i] -Because "argument $i is $($arguments[$i])"
        }
    }
}
