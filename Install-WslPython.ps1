#Requires -Version 5.1

<#
.SYNOPSIS
    Sets up Python in WSL 2 (Debian, uv, CPython, ruff, ty) with one command.

.DESCRIPTION
    Windows side of the WSL Python setup guide (wsl-python-setup.md).

    It installs or updates WSL 2, optionally prepares a Dev Drive for Debian's
    disk, swap file and crash dumps, merges the needed keys into
    %UserProfile%\.wslconfig, installs Debian, bootstraps ansible-core inside it,
    creates your Linux user, then runs ansible\wsl-python.yml inside Debian to
    install uv, Python, ruff and ty.

    Every step is safe to re-run: finished steps are detected and skipped.
    If WSL itself has to be installed, Windows needs a reboot. The script then
    registers a scheduled task that resumes the setup at your next sign-in.

    Its work folder is %ProgramFiles%\WslPythonSetup, which only SYSTEM and
    Administrators can read or change (other users can't create anything under
    Program Files, so nobody can plant or swap it beforehand). It holds your saved choices
    (state.json), the Ansible vars file (vars.yml), a log of every run
    (setup-<timestamp>.log), the folders Option B created on the way to
    WslRoot (created-folders.txt) and a copy of this script and the playbook
    (payload\). The resume task and Ansible use that copy, never the folder you
    downloaded. A later run offers the saved choices as its defaults.
    No password ever passes through this script: you type your Linux password
    straight into passwd when asked.

    Run it as the account you want WSL for. If the administrator prompt is
    approved with another account (a standard user asking an administrator to
    type their password), the script stops before it changes anything: WSL,
    .wslconfig and the resume task would belong to that other account. The
    check compares the elevated account with the user Windows records for the
    same session (or, if that can't be read, with the owner of the desktop,
    explorer.exe: every desktop shell's owner must be readable, and all the
    same account). If neither can be read, the script stops too. Only a session
    that Windows confirms has no user, and that has no desktop either, such as
    a CI runner, has nobody to compare with and is let through.

.PARAMETER Option
    A = no Dev Drive (Debian goes to WSL's default place on C:).
    B = Dev Drive (Debian's disk, swap file and crash dumps go on the Dev Drive).
    Default: the choice saved by the last run, else asked (A with -UseDefaults).

.PARAMETER DevDriveLetter
    Option B only. Drive letter of an existing Dev Drive. Default: D.

.PARAMETER WslRoot
    Option B only. Folder for WSL files on the Dev Drive (it must be on the
    drive DevDriveLetter names). Default: <Letter>:\WSL.
    Debian's disk goes to <WslRoot>\<DistroName>, swap and crash dumps under
    <WslRoot> too. The script locks WslRoot so only you, SYSTEM and
    Administrators can open it (inheritance off), also when it already exists.
    The folders between the drive root and WslRoot must be real folders (not
    junctions or symbolic links) that only you, SYSTEM, Administrators and
    TrustedInstaller can change; missing ones are created locked like WslRoot,
    with an INFO line each, and listed with WslRoot in created-folders.txt in
    the work folder (README, Clean up, says how to undo them).
    Must not contain % or control characters: the clean-up commands for it
    are for Command Prompt, which expands %NAME% even inside quotes.

.PARAMETER DistroName
    WSL distribution to install and set up. Default: Debian.

.PARAMETER LinuxUser
    Linux user name to create or reuse. Default: the distro's existing user with
    UID 1000 if there is one, else your Windows user name in lower case with
    characters Linux doesn't allow removed.

.PARAMETER PythonVersions
    CPython versions for uv to install. Default: 3.14 and 3.15. Separate them
    with commas or spaces (3.14,3.15 also works from Install-WslPython.cmd).

.PARAMETER DefaultPython
    Version that the plain python and python3 commands point at. Must be one of
    PythonVersions. Default: 3.14.

.PARAMETER GitUserName
    Optional. Sets git's global user.name inside Debian. Empty skips it.
    Must not contain { } % or control characters.

.PARAMETER GitUserEmail
    Optional. Sets git's global user.email inside Debian. Empty skips it.
    Must not contain { } % or control characters.

.PARAMETER UseDefaults
    Don't prompt: use the parameters given, then the choices saved by the last
    run, then the defaults.

.PARAMETER Resume
    Continues with the saved choices. The scheduled task uses it after the
    reboot; you can also use it to retry a resumed run that stopped.

.PARAMETER FromTask
    Set by the resume task only. The window waits for Enter before it closes,
    on success and on failure, so the result of the resumed run can be read.
    Install-WslPython.cmd pauses by itself, so a run started by hand doesn't
    need it.

.PARAMETER DryRun
    Prints the settings this run would use (your parameters, then the
    defaults; saved choices are not read) and stops before it changes
    anything: no work folder, log, scheduled task, .wslconfig or WSL call.
    It never prompts. CI uses it to test Install-WslPython.cmd.

.NOTES
    Tests load the functions without running the setup: dot-source the script
    (. .\Install-WslPython.ps1), or set WSLPY_TEST_IMPORT=1. Then only the
    functions and constants are defined; nothing else runs. See TESTING.md.

.EXAMPLE
    .\Install-WslPython.ps1

    Asks for each choice, shows a summary, then runs the setup.

.EXAMPLE
    .\Install-WslPython.ps1 -Option B -DevDriveLetter D -UseDefaults

    Unattended run with Debian on the Dev Drive D: and all other defaults.

.EXAMPLE
    .\Install-WslPython.ps1 -Option A -LinuxUser alex -PythonVersions 3.14 -DefaultPython 3.14 -UseDefaults

    Unattended run without a Dev Drive, for Linux user alex, with only Python 3.14.
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '',
    Justification = 'Interactive installer: console output is its user interface.')]
[CmdletBinding()]
param(
    [ValidateSet('A', 'B')]
    [string] $Option = 'A',

    [ValidatePattern('^[A-Za-z]\z')]
    [string] $DevDriveLetter = 'D',

    [string] $WslRoot = '',

    [ValidatePattern('^[A-Za-z0-9][A-Za-z0-9._-]*\z')]
    [string] $DistroName = 'Debian',

    [ValidatePattern('(?-i)^[a-z_][a-z0-9_-]{0,31}\z')]
    [string] $LinuxUser,

    # Strings, split on commas and spaces in the script, so "3.14,3.15" works from cmd.exe too.
    [ValidateNotNullOrEmpty()]
    [string[]] $PythonVersions = @('3.14', '3.15'),

    [ValidatePattern('^3\.\d{1,2}\z')]
    [string] $DefaultPython = '3.14',

    [string] $GitUserName = '',

    [string] $GitUserEmail = '',

    [switch] $UseDefaults,

    [switch] $Resume,

    [switch] $FromTask,

    [switch] $DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Test import: dot-sourced, or WSLPY_TEST_IMPORT=1. Only the functions and constants
# are defined; the environment is left alone and the main block below doesn't run.
$script:ImportOnly = ($MyInvocation.InvocationName -eq '.') -or ($env:WSLPY_TEST_IMPORT -eq '1')

if (-not $script:ImportOnly) {
    # Documented WSL switch: wsl.exe prints UTF-8 instead of UTF-16, so its output parses.
    $env:WSL_UTF8 = '1'

    # The elevated run loads modules (ScheduledTasks, Dism, Storage...) only from the
    # system folders, never from your Documents or a user-set path that others can change.
    $systemModulePaths = @(Join-Path -Path $PSHOME -ChildPath 'Modules')
    if ($env:ProgramFiles) {
        $systemModulePaths += Join-Path -Path $env:ProgramFiles -ChildPath 'PowerShell\Modules'
        $systemModulePaths += Join-Path -Path $env:ProgramFiles -ChildPath 'WindowsPowerShell\Modules'
    }
    if ($env:SystemRoot) {
        $systemModulePaths += Join-Path -Path $env:SystemRoot -ChildPath 'System32\WindowsPowerShell\v1.0\Modules'
    }
    $env:PSModulePath = ($systemModulePaths | Select-Object -Unique) -join [IO.Path]::PathSeparator
}

$script:ScriptPath = $PSCommandPath
$script:SourceDir = $PSScriptRoot
# Under Program Files, where only administrators can create entries.
$script:StateDir = Join-Path -Path ([Environment]::GetFolderPath('ProgramFiles')) -ChildPath 'WslPythonSetup'
$script:StatePath = Join-Path -Path $script:StateDir -ChildPath 'state.json'
$script:VarsPath = Join-Path -Path $script:StateDir -ChildPath 'vars.yml'
$script:PayloadDir = Join-Path -Path $script:StateDir -ChildPath 'payload'
$script:PayloadScriptPath = Join-Path -Path $script:PayloadDir -ChildPath 'Install-WslPython.ps1'
$script:PlaybookPath = Join-Path -Path $script:PayloadDir -ChildPath 'ansible\wsl-python.yml'
$script:TaskName = 'WslPythonSetup-Resume'
# Folders that Option B created on the way to WslRoot (and WslRoot itself), one per line, so they can be undone.
$script:CreatedFoldersPath = Join-Path -Path $script:StateDir -ChildPath 'created-folders.txt'
# \z, not $: in .NET, $ also matches before a final line break, so 'tester`n' would pass.
$script:UserNamePattern = '(?-i)^[a-z_][a-z0-9_-]{0,31}\z'
$script:PythonPattern = '^3\.\d{1,2}\z'
$script:DistroPattern = '^[A-Za-z0-9][A-Za-z0-9._-]*\z'
$script:WslRootPattern = '^[A-Za-z]:\\[^"*?<>|:%\p{Cc}]*\z'
$script:GitNamePattern = '^[^{}%\p{Cc}]*\z'
$script:GitEmailPattern = '^[^@\s{}%\p{Cc}]+@[^@\s{}%\p{Cc}]+\z'
$script:GitForbiddenPattern = '[{}%\p{Cc}]'
# SYSTEM and BUILTIN\Administrators, by SID so it works in every Windows language.
$script:TrustedSids = @('S-1-5-18', 'S-1-5-32-544')
# NT SERVICE\TrustedInstaller, which owns some Windows-made files.
$script:TrustedInstallerSid = 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464'
# CREATOR OWNER, which stands for whoever creates an entry inside a folder.
$script:CreatorOwnerSid = 'S-1-3-0'
# Rights that let someone change a folder or what's in it: write/append data,
# write attributes, delete, change permissions, take ownership, GENERIC_ALL, GENERIC_WRITE.
$script:WriteRightsMask = 0x500D0156
# The playbook needs ansible-core 2.16 or later (Debian 12 ships 2.14, Debian 13 ships 2.19).
$script:MinAnsibleCore = [version]'2.16'

#region Output helpers

function Write-Step {
    <#
    .SYNOPSIS
        Prints a step header such as "==> [1/9] WSL platform".
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string] $Message)
    Write-Host ''
    Write-Host "==> $Message" -ForegroundColor Cyan
}

function Write-StatusLine {
    <#
    .SYNOPSIS
        Prints a status line with a plain-text marker, so meaning doesn't depend on colour.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [ValidateSet('OK', 'INFO', 'WARN', 'ERROR')] [string] $Level,
        [Parameter(Mandatory)] [string] $Message
    )
    $colour = switch ($Level) {
        'OK' { 'Green' }
        'WARN' { 'Yellow' }
        'ERROR' { 'Red' }
        default { 'White' }
    }
    Write-Host ('    {0,-5} {1}' -f $Level, $Message) -ForegroundColor $colour
}

#endregion

#region Prompt helpers

function Read-Choice {
    <#
    .SYNOPSIS
        Asks for a value, showing the default in brackets. Enter accepts the default.
    .DESCRIPTION
        With -AllowClear, typing a single - clears a non-empty default.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)] [string] $Prompt,
        [AllowEmptyString()] [string] $Default = '',
        [string] $Pattern = '',
        [string] $Hint = '',
        [switch] $AllowClear
    )
    $shown = $Default
    if ($shown -eq '') { $shown = 'none' }
    $suffix = ''
    if ($AllowClear -and $Default -ne '') { $suffix = ' (type - to clear)' }
    while ($true) {
        $answer = Read-Host -Prompt ('{0}{1} [{2}]' -f $Prompt, $suffix, $shown)
        $answer = $answer.Trim()
        if ($answer -eq '') { return $Default }
        if ($AllowClear -and $answer -eq '-') { return '' }
        if ($Pattern -eq '' -or $answer -match $Pattern) { return $answer }
        Write-StatusLine -Level WARN -Message ("'{0}' isn't valid. {1}" -f $answer, $Hint)
    }
}

function Read-YesNo {
    <#
    .SYNOPSIS
        Asks a yes/no question. Enter means yes.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)] [string] $Prompt)
    while ($true) {
        $answer = (Read-Host -Prompt ('{0} [Y/n]' -f $Prompt)).Trim()
        if ($answer -eq '' -or $answer -match '^(y|yes)$') { return $true }
        if ($answer -match '^(n|no)$') { return $false }
        Write-StatusLine -Level WARN -Message 'Please answer y or n.'
    }
}

#endregion

#region Native commands

function Invoke-Native {
    <#
    .SYNOPSIS
        Runs a native command and throws, naming the command and exit code, if it fails.
    .DESCRIPTION
        With -CaptureOutput or -AllowFailure it returns an object with ExitCode and
        Output (lines, NUL characters stripped). Without -CaptureOutput the output
        goes to the console and the log.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)] [string] $FilePath,
        [string[]] $ArgumentList = @(),
        [switch] $CaptureOutput,
        [switch] $AllowFailure
    )
    $display = (@($FilePath) + $ArgumentList) -join ' '
    Write-Verbose -Message "Running: $display"

    # Windows PowerShell 5.1 turns native stderr into terminating errors under 'Stop'.
    $ErrorActionPreference = 'Continue'
    $lines = @()
    if ($CaptureOutput) {
        $raw = & $FilePath @ArgumentList 2>&1
        $lines = @($raw | ForEach-Object -Process { ([string]$_) -replace "`0", '' })
    }
    else {
        # Out-Host keeps the output in the transcript.
        & $FilePath @ArgumentList 2>&1 | ForEach-Object -Process { ([string]$_) -replace "`0", '' } | Out-Host
    }
    $exitCode = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'

    if ($exitCode -ne 0 -and -not $AllowFailure) {
        $detail = ''
        if ($CaptureOutput -and $lines.Count -gt 0) {
            $detail = [Environment]::NewLine + (($lines | Select-Object -Last 15) -join [Environment]::NewLine)
        }
        throw ('Command failed with exit code {0}: {1}{2}' -f $exitCode, $display, $detail)
    }
    if ($CaptureOutput -or $AllowFailure) {
        return [pscustomobject]@{ ExitCode = $exitCode; Output = $lines }
    }
}

function ConvertTo-CommandLineArgument {
    <#
    .SYNOPSIS
        Quotes one argument for a Windows command line (the CommandLineToArgvW rules).
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [AllowEmptyString()] [string] $Argument)
    if ($Argument -ne '' -and $Argument -notmatch '[\s"]') { return $Argument }
    $builder = New-Object -TypeName System.Text.StringBuilder
    $null = $builder.Append('"')
    $backslashes = 0
    foreach ($char in $Argument.ToCharArray()) {
        if ($char -eq [char]'\') {
            $backslashes++
            continue
        }
        if ($char -eq [char]'"') {
            # Backslashes before a quote are doubled, and the quote itself is escaped.
            $null = $builder.Append([char]'\', (2 * $backslashes + 1)).Append([char]'"')
        }
        else {
            $null = $builder.Append([char]'\', $backslashes).Append($char)
        }
        $backslashes = 0
    }
    # Backslashes before the closing quote are doubled too.
    $null = $builder.Append([char]'\', (2 * $backslashes)).Append([char]'"')
    return $builder.ToString()
}

function Invoke-InteractiveNative {
    <#
    .SYNOPSIS
        Runs a native command attached to this console (for passwd) and returns its exit code.
    .DESCRIPTION
        Start-Process -NoNewWindow hands the console straight to the command, so it
        gets a real terminal and nothing it prints is captured. Its output is not
        in the log. It waits for that process only (WaitForExit), not for any
        child process it leaves running, as Start-Process -Wait would.
    #>
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory)] [string] $FilePath,
        [string[]] $ArgumentList = @()
    )
    $line = @($ArgumentList | ForEach-Object -Process { ConvertTo-CommandLineArgument -Argument $_ }) -join ' '
    Write-Verbose -Message "Running interactively: $FilePath $line"
    $startArgs = @{
        FilePath    = $FilePath
        NoNewWindow = $true
        PassThru    = $true
    }
    if ($line -ne '') { $startArgs['ArgumentList'] = $line }
    $process = Start-Process @startArgs
    # Holding the handle keeps ExitCode readable after the exit on Windows PowerShell 5.1.
    $null = $process.Handle
    $process.WaitForExit()
    return [int]$process.ExitCode
}

function Invoke-DistroCommand {
    <#
    .SYNOPSIS
        Runs a command inside the distro with wsl.exe --exec (no shell in between).
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)] [string] $Distro,
        [Parameter(Mandatory)] [string[]] $Command,
        [string] $User = '',
        [switch] $CaptureOutput,
        [switch] $AllowFailure
    )
    $wslArgs = @('-d', $Distro)
    if ($User -ne '') { $wslArgs += @('-u', $User) }
    $wslArgs += '--exec'
    $wslArgs += $Command
    $splat = @{
        FilePath      = 'wsl.exe'
        ArgumentList  = $wslArgs
        CaptureOutput = $CaptureOutput
        AllowFailure  = $AllowFailure
    }
    return Invoke-Native @splat
}

function Get-InstalledDistro {
    <#
    .SYNOPSIS
        Returns the names of installed WSL distributions (empty when there are none).
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param()
    $result = Invoke-Native -FilePath 'wsl.exe' -ArgumentList @('--list', '--quiet') -CaptureOutput -AllowFailure
    if ($result.ExitCode -ne 0) { return [string[]]@() }
    return [string[]]@($result.Output | ForEach-Object -Process { $_.Trim() } | Where-Object -FilterScript { $_ -ne '' })
}

function Test-DistroInstalled {
    <#
    .SYNOPSIS
        True when the named distro is registered with WSL.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)] [string] $Name)
    $match = @(Get-InstalledDistro | Where-Object -FilterScript { $_ -eq $Name })
    return ($match.Count -gt 0)
}

#endregion

#region Work folder

function Get-LockedFolderAcl {
    <#
    .SYNOPSIS
        Builds the folder permissions: no inheritance, full control for SYSTEM and Administrators only.
    #>
    [CmdletBinding()]
    [OutputType([System.Security.AccessControl.DirectorySecurity])]
    param()
    return (Get-ProtectedFolderAcl -Sid $script:TrustedSids -Owner 'S-1-5-32-544')
}

function Get-ProtectedFolderAcl {
    <#
    .SYNOPSIS
        Builds folder permissions with inheritance off and full control for the given SIDs only.
    #>
    [CmdletBinding()]
    [OutputType([System.Security.AccessControl.DirectorySecurity])]
    param(
        [Parameter(Mandatory)] [string[]] $Sid,
        [Parameter(Mandatory)] [string] $Owner
    )
    $acl = New-Object -TypeName System.Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($true, $false)
    $inherit = [System.Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [System.Security.AccessControl.InheritanceFlags]::ObjectInherit
    foreach ($sidText in $Sid) {
        $identity = New-Object -TypeName System.Security.Principal.SecurityIdentifier -ArgumentList $sidText
        $ruleArgs = @($identity, [System.Security.AccessControl.FileSystemRights]::FullControl, $inherit,
            [System.Security.AccessControl.PropagationFlags]::None, [System.Security.AccessControl.AccessControlType]::Allow)
        $rule = New-Object -TypeName System.Security.AccessControl.FileSystemAccessRule -ArgumentList $ruleArgs
        $acl.AddAccessRule($rule)
    }
    $acl.SetOwner((New-Object -TypeName System.Security.Principal.SecurityIdentifier -ArgumentList $Owner))
    return $acl
}

function New-LockedDirectory {
    <#
    .SYNOPSIS
        Creates a folder with its permissions applied in the same call, so nobody can get in between.
    .DESCRIPTION
        If the folder already exists, nothing happens: callers check the result afterwards.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)] [string] $Path,
        [Parameter(Mandatory)] [object] $Acl
    )
    if (-not $PSCmdlet.ShouldProcess($Path, 'Create folder')) { return }
    if ($PSVersionTable.PSEdition -eq 'Desktop') {
        # Windows PowerShell 5.1 (.NET Framework).
        $null = [System.IO.Directory]::CreateDirectory($Path, [System.Security.AccessControl.DirectorySecurity]$Acl)
    }
    else {
        # PowerShell 7 (.NET 5 and later).
        $info = New-Object -TypeName System.IO.DirectoryInfo -ArgumentList $Path
        [System.IO.FileSystemAclExtensions]::Create($info, [System.Security.AccessControl.DirectorySecurity]$Acl)
    }
}

function Get-PathAttribute {
    <#
    .SYNOPSIS
        Returns the attributes of a path without following links, or $null when nothing is there.
    #>
    [CmdletBinding()]
    [OutputType([System.IO.FileAttributes])]
    param([Parameter(Mandatory)] [string] $Path)
    try {
        return [System.IO.File]::GetAttributes($Path)
    }
    catch [System.IO.FileNotFoundException], [System.IO.DirectoryNotFoundException] {
        return $null
    }
}

function Test-FolderLocked {
    <#
    .SYNOPSIS
        True when SYSTEM or Administrators own the folder and nobody else may change it.
    .DESCRIPTION
        With -AllowedSid, those accounts take the place of SYSTEM and Administrators, both as
        owner and as accounts that may change the folder.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)] [string] $Path,
        [string[]] $AllowedSid = @()
    )
    $trusted = $script:TrustedSids
    if ($AllowedSid.Count -gt 0) { $trusted = $AllowedSid }
    try {
        $acl = Get-Acl -LiteralPath $Path
        $owner = $acl.GetOwner([System.Security.Principal.SecurityIdentifier])
        $rules = @($acl.GetAccessRules($true, $true, [System.Security.Principal.SecurityIdentifier]))
    }
    catch {
        Write-Verbose -Message "Could not read the permissions of ${Path}: $_"
        return $false
    }
    if ($null -eq $owner -or $trusted -notcontains $owner.Value) { return $false }
    foreach ($rule in $rules) {
        if ($rule.AccessControlType -ne [System.Security.AccessControl.AccessControlType]::Allow) { continue }
        if ($trusted -contains $rule.IdentityReference.Value) { continue }
        if (([int]$rule.FileSystemRights -band $script:WriteRightsMask) -ne 0) { return $false }
    }
    return $true
}

function Initialize-LockedFolder {
    <#
    .SYNOPSIS
        Makes sure a folder exists that only SYSTEM and Administrators can change.
    .DESCRIPTION
        A new folder is created with its permissions in one step. An existing folder
        that others could change, or a link, is never opened or emptied: it is
        renamed aside in one move (the folder itself, not its contents) and a fresh
        folder is created. Returns the aside path, or '' when nothing was moved.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [string] $Path)
    $aside = ''
    $attributes = Get-PathAttribute -Path $Path
    if ($null -ne $attributes) {
        $isFolder = (($attributes -band [IO.FileAttributes]::Directory) -ne 0)
        $isLink = (($attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0)
        if ($isFolder -and -not $isLink -and (Test-FolderLocked -Path $Path)) { return '' }

        $aside = '{0}.untrusted-{1}' -f $Path, (Get-Date -Format 'yyyyMMddHHmmss')
        $suffix = 1
        while ($null -ne (Get-PathAttribute -Path $aside)) {
            $suffix++
            $aside = '{0}.untrusted-{1}-{2}' -f $Path, (Get-Date -Format 'yyyyMMddHHmmss'), $suffix
        }
        try {
            # One rename of the entry itself: for a link this moves the link, never its target.
            if ($isFolder) { [System.IO.Directory]::Move($Path, $aside) } else { [System.IO.File]::Move($Path, $aside) }
        }
        catch {
            throw "$Path could be changed by other users, and it could not be moved aside ($($_.Exception.Message)). Restart Windows, delete it as an administrator, then run Install-WslPython.cmd again."
        }
        Write-StatusLine -Level WARN -Message "$Path could be changed by other users, so it was moved aside unused to $aside. Delete that as an administrator when you like."
    }
    New-LockedDirectory -Path $Path -Acl (Get-LockedFolderAcl)
    $attributes = Get-PathAttribute -Path $Path
    $ok = ($null -ne $attributes) -and (($attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0) -and (Test-FolderLocked -Path $Path)
    if (-not $ok) {
        throw "$Path was created by someone else at the same moment. Run Install-WslPython.cmd again: it moves that folder aside."
    }
    return $aside
}

function Initialize-StateFolder {
    <#
    .SYNOPSIS
        Sets up %ProgramFiles%\WslPythonSetup so that only SYSTEM and Administrators can use it.
    #>
    [CmdletBinding()]
    param()
    $path = $script:StateDir
    $aside = Initialize-LockedFolder -Path $path
    if ($aside -eq '') {
        # Nobody else can change it; re-applying the permissions also drops any read access added since.
        try {
            Set-Acl -LiteralPath $path -AclObject (Get-LockedFolderAcl)
        }
        catch {
            throw "Could not re-apply the permissions of $path ($($_.Exception.Message))."
        }
    }
    Write-StatusLine -Level OK -Message "$path is locked to SYSTEM and Administrators."
}

function Copy-LockedFile {
    <#
    .SYNOPSIS
        Copies one file into a locked folder, replacing a plain file of the same name (never a link).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Source,
        [Parameter(Mandatory)] [string] $Destination
    )
    $attributes = Get-PathAttribute -Path $Destination
    if ($null -ne $attributes) {
        if (($attributes -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Directory)) -ne 0) {
            throw "$Destination is a folder or a link, not a file. Delete it as an administrator, then run Install-WslPython.cmd again."
        }
        Remove-Item -LiteralPath $Destination -Force
    }
    Copy-Item -LiteralPath $Source -Destination $Destination
}

function Copy-SetupPayload {
    <#
    .SYNOPSIS
        Copies this script and the playbook into the locked folder (payload\).
    .DESCRIPTION
        The resume task and Ansible use that copy, so nobody can swap the files in
        a user-writable folder such as Downloads in between. Each folder is created
        with its permissions; files are replaced one by one, nothing is wiped.
    #>
    [CmdletBinding()]
    param()
    $source = [IO.Path]::GetFullPath($script:SourceDir).TrimEnd('\', '/')
    $target = [IO.Path]::GetFullPath($script:PayloadDir).TrimEnd('\', '/')
    if ($source -ieq $target) {
        if ($null -eq (Get-PathAttribute -Path $script:PlaybookPath)) {
            throw "The copy in $target is incomplete. Run Install-WslPython.cmd from the folder you downloaded."
        }
        Write-StatusLine -Level OK -Message "Running from the locked copy in $target."
        return
    }
    $sourcePlaybook = Join-Path -Path $script:SourceDir -ChildPath 'ansible\wsl-python.yml'
    if (-not (Test-Path -LiteralPath $sourcePlaybook)) {
        throw "Playbook not found at $sourcePlaybook. Keep the ansible folder next to this script."
    }
    $null = Initialize-LockedFolder -Path $target
    $null = Initialize-LockedFolder -Path (Join-Path -Path $target -ChildPath 'ansible')
    Copy-LockedFile -Source $script:ScriptPath -Destination $script:PayloadScriptPath
    Copy-LockedFile -Source $sourcePlaybook -Destination $script:PlaybookPath
    Write-StatusLine -Level OK -Message "Copied the script and playbook to $target; the resume task and Ansible use this copy."
}

function Get-CurrentUserSid {
    <#
    .SYNOPSIS
        Returns the SID of the account this script runs as.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()
    return [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
}

function Get-WslRootAcl {
    <#
    .SYNOPSIS
        Builds the WslRoot permissions: inheritance off, full control (inherited by everything inside) for SYSTEM, Administrators and you.
    #>
    [CmdletBinding()]
    [OutputType([System.Security.AccessControl.DirectorySecurity])]
    param()
    $userSid = Get-CurrentUserSid
    return (Get-ProtectedFolderAcl -Sid (@($script:TrustedSids) + $userSid) -Owner $userSid)
}

function Test-WslRootLocked {
    <#
    .SYNOPSIS
        True when WslRoot already has exactly the permissions Get-WslRootAcl builds.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)] [string] $Path)
    $allowed = @($script:TrustedSids) + (Get-CurrentUserSid)
    try {
        $acl = Get-Acl -LiteralPath $Path
        $owner = $acl.GetOwner([System.Security.Principal.SecurityIdentifier])
        $rules = @($acl.GetAccessRules($true, $true, [System.Security.Principal.SecurityIdentifier]))
    }
    catch {
        Write-Verbose -Message "Could not read the permissions of ${Path}: $_"
        return $false
    }
    if (-not $acl.AreAccessRulesProtected) { return $false }
    if ($null -eq $owner -or $allowed -notcontains $owner.Value) { return $false }
    foreach ($rule in $rules) {
        if ($allowed -notcontains $rule.IdentityReference.Value) { return $false }
    }
    return $true
}

function Get-PathOwnerSid {
    <#
    .SYNOPSIS
        Returns the owner SID of a file or folder that the caller has checked is not a link.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [string] $Path)
    $owner = (Get-Acl -LiteralPath $Path).GetOwner([System.Security.Principal.SecurityIdentifier])
    if ($null -eq $owner) { return '' }
    return $owner.Value
}

function Get-WslRootEntry {
    <#
    .SYNOPSIS
        Lists everything under WslRoot without following links, and stops at the first link or foreign owner.
    .DESCRIPTION
        Returns the entries, deepest last. Throws, naming the path, when an entry is a
        link (junction, symbolic link or other reparse point) or is owned by anyone
        other than you, Administrators, SYSTEM or TrustedInstaller.
    #>
    [CmdletBinding()]
    [OutputType([System.IO.FileSystemInfo[]])]
    param([Parameter(Mandatory)] [string] $Path)
    $allowedOwners = @($script:TrustedSids) + $script:TrustedInstallerSid + (Get-CurrentUserSid)
    $found = New-Object -TypeName 'System.Collections.Generic.List[System.IO.FileSystemInfo]'
    $pending = New-Object -TypeName 'System.Collections.Generic.Queue[string]'
    $pending.Enqueue($Path)
    $first = $true
    while ($pending.Count -gt 0) {
        $folder = $pending.Dequeue()
        if ($first) {
            $first = $false
            $owner = Get-PathOwnerSid -Path $folder
            if ($allowedOwners -notcontains $owner) {
                throw "WslRoot $folder is owned by someone else ($owner). Move it or delete it first (as an administrator: rmdir /s /q `"$folder`"), or choose another -WslRoot."
            }
        }
        foreach ($entry in (New-Object -TypeName System.IO.DirectoryInfo -ArgumentList $folder).EnumerateFileSystemInfos()) {
            if (($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw "$($entry.FullName) is a link (junction or symbolic link) inside WslRoot. Move it or delete it first, then run Install-WslPython.cmd again."
            }
            $owner = Get-PathOwnerSid -Path $entry.FullName
            if ($allowedOwners -notcontains $owner) {
                throw "$($entry.FullName) inside WslRoot is owned by someone else ($owner). Move it or delete it first, then run Install-WslPython.cmd again."
            }
            $found.Add($entry)
            if (($entry.Attributes -band [IO.FileAttributes]::Directory) -ne 0) { $pending.Enqueue($entry.FullName) }
        }
    }
    return , $found.ToArray()
}

function Reset-InheritedAcl {
    <#
    .SYNOPSIS
        Makes one entry under WslRoot take its permissions from WslRoot again.
    .DESCRIPTION
        Turns inheritance back on and removes explicit entries for anyone except you,
        SYSTEM, Administrators and WSL's virtual machine (S-1-5-83-*, which Windows
        grants on the disk file and which WSL needs).
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)] [System.IO.FileSystemInfo] $Item)
    if (-not $PSCmdlet.ShouldProcess($Item.FullName, 'Reset permissions to inherit')) { return }
    $keep = @($script:TrustedSids) + (Get-CurrentUserSid)
    # Checked again just before the change: never act through a link.
    $attributes = Get-PathAttribute -Path $Item.FullName
    if ($null -eq $attributes -or ($attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "$($Item.FullName) changed while the setup was working on it. Check WslRoot, then run Install-WslPython.cmd again."
    }
    $acl = Get-Acl -LiteralPath $Item.FullName
    $acl.SetAccessRuleProtection($false, $false)
    foreach ($rule in @($acl.GetAccessRules($true, $false, [System.Security.Principal.SecurityIdentifier]))) {
        $sid = $rule.IdentityReference.Value
        if ($keep -contains $sid -or $sid -like 'S-1-5-83-*') { continue }
        $null = $acl.RemoveAccessRuleSpecific($rule)
    }
    Set-Acl -LiteralPath $Item.FullName -AclObject $acl
}

function Get-AncestorPath {
    <#
    .SYNOPSIS
        Returns the folders on the way to a full path such as D:\a\b\WSL, nearest first, without the drive root (D:\a\b, D:\a).
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param([Parameter(Mandatory)] [string] $Path)
    $parts = @($Path -split '[\\/]' | Where-Object -FilterScript { $_ -ne '' })
    $list = New-Object -TypeName 'System.Collections.Generic.List[string]'
    for ($i = $parts.Count - 2; $i -ge 1; $i--) {
        $list.Add(($parts[0..$i] -join '\'))
    }
    return [string[]]$list.ToArray()
}

function Get-WslRootAncestorSid {
    <#
    .SYNOPSIS
        Returns the accounts that may own or change a folder on the way to WslRoot: SYSTEM, Administrators, TrustedInstaller, CREATOR OWNER and you.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param()
    return [string[]](@($script:TrustedSids) + $script:TrustedInstallerSid + $script:CreatorOwnerSid + (Get-CurrentUserSid))
}

function Assert-WslRootAncestor {
    <#
    .SYNOPSIS
        Throws when a folder on the way to WslRoot (below the drive root) is a link, or others can change it.
    .DESCRIPTION
        The scan and the permission reset under WslRoot open folders by path, so a folder on
        the way that someone else could swap for a junction could send them outside the tree.
        Every existing folder between the drive root and WslRoot must be a real folder, owned
        by you, SYSTEM, Administrators or TrustedInstaller, that nobody else (CREATOR OWNER
        aside) may change. Links are looked for on the whole way first. Folders that don't
        exist yet are skipped: Protect-WslRoot creates them locked. The drive root itself is
        allowed, so the default D:\WSL always passes this check.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string] $Path)
    $drive = $Path.Substring(0, [Math]::Min(2, $Path.Length))
    $existing = New-Object -TypeName 'System.Collections.Generic.List[string]'
    foreach ($folder in (Get-AncestorPath -Path $Path)) {
        $attributes = Get-PathAttribute -Path $folder
        if ($null -eq $attributes) { continue }
        if (($attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "WslRoot $Path is inside $folder, which is a link (junction or symbolic link), so the setup could end up working somewhere else. Use a WslRoot whose folders are all real folders, such as $drive\WSL."
        }
        if (($attributes -band [IO.FileAttributes]::Directory) -eq 0) {
            throw "WslRoot $Path can't be inside $folder, which is a file. Choose another -WslRoot, such as $drive\WSL."
        }
        $existing.Add($folder)
    }
    if ($existing.Count -eq 0) { return }
    $allowed = Get-WslRootAncestorSid
    foreach ($folder in $existing) {
        if (-not (Test-FolderLocked -Path $folder -AllowedSid $allowed)) {
            $userSid = Get-CurrentUserSid
            throw ("WslRoot $Path is inside $folder, which accounts other than you, SYSTEM and Administrators can change (or which another account owns), so they could swap the folders on the way to WslRoot for links. Nothing was changed. " +
                "Easiest fix: use a folder directly on the drive, such as $drive\WSL. " +
                "Or, if only you use $folder, lock it the way the setup locks WslRoot (other accounts lose access to everything in it) from an elevated Command Prompt: " +
                "icacls `"$folder`" /inheritance:r /grant:r *S-1-5-18:(OI)(CI)F *S-1-5-32-544:(OI)(CI)F *${userSid}:(OI)(CI)F " +
                "(keep that lock while WslRoot exists, because other accounts could rename an open $folder, and WslRoot with it; " +
                "to undo it, first remove WslRoot: wsl --unregister <DistroName>, then remove the swapFile and crashDumpFolder lines that point into WslRoot from %USERPROFILE%\.wslconfig, then wsl --shutdown, then rmdir /s /q `"$Path`", and only then run icacls `"$folder`" /inheritance:e, then icacls `"$folder`" /reset). " +
                "If the setup still refuses it after you lock it, another account owns it or has its own entry on it: use $drive\WSL.")
        }
    }
}

function Assert-WslRootAncestorFolder {
    <#
    .SYNOPSIS
        Throws when a folder on the way to WslRoot, found while the missing ones are created, is a link, a file or open to other accounts.
    .DESCRIPTION
        Assert-WslRootAncestor skips the folders that don't exist yet. Another account could create
        one of them before Protect-WslRoot gets to it, so every folder on the way that exists at
        that point gets the same checks again instead of being trusted.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Path,
        [Parameter(Mandatory)] [string] $Folder,
        [Parameter(Mandatory)] [System.IO.FileAttributes] $Attributes
    )
    $problem = ''
    if (($Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        $problem = 'is now a link (junction or symbolic link)'
    }
    elseif (($Attributes -band [IO.FileAttributes]::Directory) -eq 0) {
        $problem = 'is now a file'
    }
    elseif (-not (Test-FolderLocked -Path $Folder -AllowedSid (Get-WslRootAncestorSid))) {
        $problem = 'can now be changed by accounts other than you, SYSTEM and Administrators, or another account owns it'
    }
    if ($problem -eq '') { return }
    throw ("$Folder, on the way to WslRoot $Path, $problem. It was made or changed while the setup was creating the missing folders on the way, so the setup stops instead of using it. " +
        "Find out who made it, then run Install-WslPython.cmd again. Folders the setup created before it are listed in $script:CreatedFoldersPath (the README section Clean up says how to undo them).")
}

function Test-InheritedAclCurrent {
    <#
    .SYNOPSIS
        True when an entry under WslRoot already takes its permissions from WslRoot and grants nobody else anything.
    .DESCRIPTION
        False when inheritance is off, when an explicit entry names anyone except you, SYSTEM,
        Administrators or WSL's virtual machine (S-1-5-83-*), or when an inherited entry names
        anyone except you, SYSTEM and Administrators (left over from before WslRoot was locked).
        Reset-InheritedAcl fixes all three.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)] [System.IO.FileSystemInfo] $Item)
    $keep = @($script:TrustedSids) + (Get-CurrentUserSid)
    $acl = Get-Acl -LiteralPath $Item.FullName
    if ($acl.AreAccessRulesProtected) { return $false }
    foreach ($rule in @($acl.GetAccessRules($true, $true, [System.Security.Principal.SecurityIdentifier]))) {
        $sid = $rule.IdentityReference.Value
        if ($keep -contains $sid) { continue }
        if (-not $rule.IsInherited -and $sid -like 'S-1-5-83-*') { continue }
        return $false
    }
    return $true
}

function Add-CreatedFolderRecord {
    <#
    .SYNOPSIS
        Notes a folder that Option B created (time, tab, path) in created-folders.txt in the work folder, so it can be found and undone.
    .DESCRIPTION
        Does nothing when the work folder doesn't exist (tests). A note that can't be written is a warning,
        not a reason to stop: the INFO line in the log names the folder too.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string] $Path)
    $folder = Split-Path -Path $script:CreatedFoldersPath -Parent
    if (-not (Test-Path -LiteralPath $folder -PathType Container)) {
        Write-Verbose -Message "No work folder at $folder, so $Path is not noted."
        return
    }
    $line = '{0}{1}{2}{3}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), "`t", $Path, "`r`n"
    try {
        [IO.File]::AppendAllText($script:CreatedFoldersPath, $line, (New-Object -TypeName System.Text.UTF8Encoding -ArgumentList $false))
    }
    catch {
        Write-StatusLine -Level WARN -Message "Could not note $Path in $($script:CreatedFoldersPath) ($($_.Exception.Message)); the log names it too."
    }
}

function Protect-WslRoot {
    <#
    .SYNOPSIS
        Option B: creates WslRoot, or locks an existing one, to SYSTEM, Administrators and you.
    .DESCRIPTION
        Debian's disk, the swap file and crash dumps live there: other local users
        must not read or replace them. The folders on the way to WslRoot must not be
        links or open to other accounts (Assert-WslRootAncestor); missing ones are
        created locked like WslRoot. An existing WslRoot is checked first, without
        following links: a link anywhere inside it, or an entry owned by someone
        else, stops the setup. Then WslRoot gets the protected permissions, and every
        entry inside that doesn't inherit them cleanly is reset. The entries are checked
        on every run, also when WslRoot is already locked, so a run that stopped halfway
        through the reset is finished by the next one.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string] $Path)
    # X: or X:foo means "the current folder on drive X", whatever that is right now: refuse it before
    # GetFullPath or any other path call resolves it to a folder nobody chose.
    if ($Path -match '^[A-Za-z]:(?![\\/])') {
        throw "WslRoot $Path is relative to the current folder of drive $($Path.Substring(0, 2)). Use a full path such as $($Path.Substring(0, 2))\WSL."
    }
    $full = [IO.Path]::GetFullPath($Path).TrimEnd('\', '/')
    if ($full -eq ([string][IO.Path]::GetPathRoot($Path)).TrimEnd('\', '/')) {
        throw "WslRoot $Path is a drive root. Use a folder such as ${Path}WSL, so the setup doesn't change the permissions of the whole drive."
    }
    Assert-WslRootAncestor -Path $full
    $attributes = Get-PathAttribute -Path $Path
    if ($null -eq $attributes) {
        # Missing folders on the way are created top down, locked like WslRoot, and checked after each step.
        $ancestors = @(Get-AncestorPath -Path $full)
        for ($i = $ancestors.Count - 1; $i -ge 0; $i--) {
            $folder = $ancestors[$i]
            $existing = Get-PathAttribute -Path $folder
            if ($null -ne $existing) {
                # It may not have been there at the check above: checked again, never trusted as it is.
                Assert-WslRootAncestorFolder -Path $full -Folder $folder -Attributes $existing
                continue
            }
            New-LockedDirectory -Path $folder -Acl (Get-WslRootAcl)
            $created = Get-PathAttribute -Path $folder
            if ($null -eq $created -or ($created -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or -not (Test-WslRootLocked -Path $folder)) {
                throw "$folder was created by someone else at the same moment. Run Install-WslPython.cmd again."
            }
            Add-CreatedFolderRecord -Path $folder
            Write-StatusLine -Level INFO -Message "Created $folder on the way to WslRoot. It is locked to you, SYSTEM and Administrators (inheritance off) and listed in $script:CreatedFoldersPath. Keep that lock while WslRoot exists; give $folder its inherited permissions back only after removing WslRoot (wsl --unregister <DistroName>, then remove the swapFile and crashDumpFolder lines that point into WslRoot from %USERPROFILE%\.wslconfig, then wsl --shutdown, then rmdir /s /q `"$full`"), as the README section Clean up says."
        }
        New-LockedDirectory -Path $Path -Acl (Get-WslRootAcl)
        if (-not (Test-WslRootLocked -Path $Path)) {
            throw "$Path was created by someone else at the same moment. Run Install-WslPython.cmd again."
        }
        Add-CreatedFolderRecord -Path $Path
        Write-StatusLine -Level OK -Message "Created $Path; only you, SYSTEM and Administrators can open it."
        return
    }
    if (($attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or ($attributes -band [IO.FileAttributes]::Directory) -eq 0) {
        throw "WslRoot $Path is a link or a file. Move it or delete it first, or use a real folder for -WslRoot."
    }
    # Checks the whole tree (Debian and crashes included, if they exist) before anything changes.
    $entries = Get-WslRootEntry -Path $Path
    $rootLocked = Test-WslRootLocked -Path $Path
    $resetCount = 0
    try {
        if (-not $rootLocked) {
            Set-Acl -LiteralPath $Path -AclObject (Get-WslRootAcl)
            # Re-listed after the lock: from now on only you, SYSTEM and Administrators can add entries.
            $entries = Get-WslRootEntry -Path $Path
        }
        foreach ($entry in $entries) {
            if (Test-InheritedAclCurrent -Item $entry) { continue }
            Reset-InheritedAcl -Item $entry
            $resetCount++
        }
    }
    catch {
        throw "Could not lock $Path ($($_.Exception.Message)). Fix its permissions, or choose another -WslRoot."
    }
    # The path goes in as a format argument: a { or } in it (the path check allows them) would break the format string.
    if (-not $rootLocked) {
        Write-StatusLine -Level WARN -Message ("Changed the permissions of the existing {2} and reset {0} of the {1} entries in it: now only you, SYSTEM and Administrators can open them (other local users could read or replace Debian's disk before)." -f $resetCount, $entries.Count, $Path)
    }
    elseif ($resetCount -gt 0) {
        Write-StatusLine -Level WARN -Message ("{2} was locked, but {0} of the {1} entries in it didn't take their permissions from it (an earlier run may have stopped halfway): reset them, so only you, SYSTEM and Administrators can open them." -f $resetCount, $entries.Count, $Path)
    }
    else {
        Write-StatusLine -Level OK -Message "$Path is open only to you, SYSTEM and Administrators."
    }
}

#endregion

#region State

function Get-DefaultLinuxUser {
    <#
    .SYNOPSIS
        Builds a valid Linux user name from the Windows user name.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()
    $name = ([string]$env:USERNAME).ToLowerInvariant() -replace '[^a-z0-9_-]', ''
    $name = $name -replace '^[^a-z_]+', ''
    if ($name.Length -gt 32) { $name = $name.Substring(0, 32) }
    if ($name -eq '') { $name = 'user' }
    return $name
}

function Split-PythonVersion {
    <#
    .SYNOPSIS
        Splits "3.14,3.15" or "3.14 3.15" into separate versions (duplicates dropped).
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param([AllowEmptyCollection()] [AllowNull()] [string[]] $Value)
    $list = New-Object -TypeName 'System.Collections.Generic.List[string]'
    foreach ($item in @($Value)) {
        foreach ($part in ([string]$item -split '[\s,]+')) {
            if ($part -ne '' -and -not $list.Contains($part)) { $list.Add($part) }
        }
    }
    return [string[]]$list.ToArray()
}

function Save-SetupState {
    <#
    .SYNOPSIS
        Writes the settings to state.json (UTF-8, no BOM).
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [pscustomobject] $Settings)
    $json = $Settings | ConvertTo-Json -Depth 4
    [IO.File]::WriteAllText($script:StatePath, $json, (New-Object -TypeName System.Text.UTF8Encoding -ArgumentList $false))
}

function Read-SetupState {
    <#
    .SYNOPSIS
        Loads the settings saved by an earlier run. Test-SetupSetting checks them.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param()
    if (-not (Test-Path -LiteralPath $script:StatePath)) {
        throw "No saved choices at $script:StatePath. Run Install-WslPython.cmd without -Resume."
    }
    $data = Get-Content -LiteralPath $script:StatePath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($null -eq $data) { throw "$script:StatePath is empty." }
    $names = @($data.PSObject.Properties | ForEach-Object -Process { $_.Name })
    $required = @('Option', 'DevDriveLetter', 'WslRoot', 'DistroName', 'LinuxUser', 'LinuxUserChosen',
        'PythonVersions', 'DefaultPython', 'GitUserName', 'GitUserEmail', 'UseDefaults')
    foreach ($key in $required) {
        if ($names -notcontains $key) { throw "Saved choices in $script:StatePath lack '$key'." }
    }
    return [pscustomobject]@{
        Option          = ([string]$data.Option).ToUpperInvariant()
        DevDriveLetter  = ([string]$data.DevDriveLetter).ToUpperInvariant()
        WslRoot         = [string]$data.WslRoot
        DistroName      = [string]$data.DistroName
        LinuxUser       = [string]$data.LinuxUser
        LinuxUserChosen = ($data.LinuxUserChosen -eq $true)
        PythonVersions  = [string[]]@(Split-PythonVersion -Value @($data.PythonVersions))
        DefaultPython   = [string]$data.DefaultPython
        GitUserName     = [string]$data.GitUserName
        GitUserEmail    = [string]$data.GitUserEmail
        UseDefaults     = ($data.UseDefaults -eq $true)
    }
}

function Test-SetupSetting {
    <#
    .SYNOPSIS
        Throws a clear error when a setting is invalid. Used for parameters, answers and saved choices alike.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)] [pscustomobject] $Settings)
    if ($Settings.Option -cnotmatch '^[AB]\z') {
        throw "Option '$($Settings.Option)' isn't valid: use A or B."
    }
    if ($Settings.DevDriveLetter -notmatch '^[A-Za-z]\z') {
        throw "Dev Drive letter '$($Settings.DevDriveLetter)' isn't valid: use one letter, such as D."
    }
    if ($Settings.DistroName -notmatch $script:DistroPattern) {
        throw "Distribution name '$($Settings.DistroName)' isn't valid: use letters, digits, dot, _ or -."
    }
    if ($Settings.LinuxUser -cnotmatch $script:UserNamePattern) {
        throw "Linux user name '$($Settings.LinuxUser)' isn't valid: use lower-case letters, digits, _ or -, starting with a letter or _, at most 32 characters."
    }
    if ($Settings.PythonVersions.Count -eq 0) { throw 'Give at least one Python version.' }
    foreach ($version in $Settings.PythonVersions) {
        if ($version -notmatch $script:PythonPattern) { throw "Python version '$version' isn't valid (expected e.g. 3.14)." }
    }
    if ($Settings.DefaultPython -notmatch $script:PythonPattern -or $Settings.PythonVersions -notcontains $Settings.DefaultPython) {
        throw ("DefaultPython {0} must be one of PythonVersions ({1})." -f $Settings.DefaultPython, ($Settings.PythonVersions -join ', '))
    }
    if ($Settings.GitUserName -match $script:GitForbiddenPattern) {
        throw 'Git user name must not contain { } % or control characters such as line breaks.'
    }
    if ($Settings.GitUserEmail -match $script:GitForbiddenPattern) {
        throw 'Git email must not contain { } % or control characters such as line breaks.'
    }
    if ($Settings.GitUserEmail -ne '' -and $Settings.GitUserEmail -notmatch $script:GitEmailPattern) {
        throw "Git email '$($Settings.GitUserEmail)' doesn't look like an email address."
    }
    if ($Settings.Option -eq 'B' -and $Settings.WslRoot -notmatch $script:WslRootPattern) {
        throw "WslRoot '$($Settings.WslRoot)' must be a full path such as D:\WSL, without % (Command Prompt, where its clean-up commands run, expands %NAME%), control characters or any of `" * ? < > | : after the drive."
    }
    if ($Settings.Option -eq 'B' -and $Settings.WslRoot.Substring(0, 1) -ine $Settings.DevDriveLetter) {
        $rootDrive = $Settings.WslRoot.Substring(0, 1).ToUpperInvariant()
        $devDrive = ([string]$Settings.DevDriveLetter).ToUpperInvariant()
        throw ("WslRoot '{0}' is on drive {1}:, but the Dev Drive is {2}:. Put WslRoot on the Dev Drive (such as {2}:\WSL), or give Dev Drive letter {1} if {1}: is your Dev Drive." -f $Settings.WslRoot, $rootDrive, $devDrive)
    }
    return $true
}

function Get-WslRootPattern {
    <#
    .SYNOPSIS
        Returns the WslRoot pattern narrowed to one drive letter, for the interactive question.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [ValidatePattern('^[A-Za-z]\z')] [string] $DriveLetter)
    $prefix = '^[A-Za-z]:'
    if (-not $script:WslRootPattern.StartsWith($prefix)) { throw "WslRootPattern no longer starts with $prefix." }
    return ('^[{0}{1}]:' -f $DriveLetter.ToUpperInvariant(), $DriveLetter.ToLowerInvariant()) + $script:WslRootPattern.Substring($prefix.Length)
}

function Resolve-SetupSetting {
    <#
    .SYNOPSIS
        Builds the settings from parameters, then saved choices, then defaults, and asks in interactive mode.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)] [hashtable] $Bound,
        [Parameter(Mandatory)] [hashtable] $Given,
        [Parameter(Mandatory)] [bool] $Ask,
        [AllowNull()] [object] $Saved = $null
    )
    $s = [pscustomobject]@{
        Option          = [string]$Given.Option
        DevDriveLetter  = [string]$Given.DevDriveLetter
        WslRoot         = [string]$Given.WslRoot
        DistroName      = [string]$Given.DistroName
        LinuxUser       = [string]$Given.LinuxUser
        LinuxUserChosen = $Bound.ContainsKey('LinuxUser')
        PythonVersions  = [string[]]@(Split-PythonVersion -Value @($Given.PythonVersions))
        DefaultPython   = [string]$Given.DefaultPython
        GitUserName     = [string]$Given.GitUserName
        GitUserEmail    = [string]$Given.GitUserEmail
        UseDefaults     = -not $Ask
    }
    if ($null -ne $Saved) {
        # Saved choices from the last run stand in for the built-in defaults.
        foreach ($key in @('Option', 'DevDriveLetter', 'WslRoot', 'DistroName', 'LinuxUser', 'PythonVersions', 'DefaultPython', 'GitUserName', 'GitUserEmail')) {
            if (-not $Bound.ContainsKey($key)) { $s.$key = $Saved.$key }
        }
        if (-not $Bound.ContainsKey('LinuxUser')) { $s.LinuxUserChosen = [bool]$Saved.LinuxUserChosen }
    }
    elseif (-not $s.LinuxUserChosen) {
        $s.LinuxUser = Get-DefaultLinuxUser
    }
    # ValidateSet takes -Option b, but the checks after this compare case-sensitively.
    $s.Option = $s.Option.ToUpperInvariant()
    $s.DevDriveLetter = $s.DevDriveLetter.ToUpperInvariant()

    if ($Ask) {
        Write-Host ''
        Write-Host 'Answer each question, or press Enter to accept the value in brackets.'
        if (-not $Bound.ContainsKey('Option')) {
            Write-Host ''
            Write-Host '  A = no Dev Drive: Debian goes in WSL''s default place on C:.'
            Write-Host '  B = Dev Drive: Debian''s disk, swap and crash dumps go on your Dev Drive (create it first: guide step 1.2).'
            $s.Option = (Read-Choice -Prompt 'Option (A or B)' -Default $s.Option -Pattern '^[AaBb]$' -Hint 'Type A or B.').ToUpperInvariant()
        }
        if ($s.Option -eq 'B') {
            if (-not $Bound.ContainsKey('DevDriveLetter')) {
                $s.DevDriveLetter = (Read-Choice -Prompt 'Dev Drive letter' -Default $s.DevDriveLetter -Pattern '^[A-Za-z]$' -Hint 'Type one letter, e.g. D.').ToUpperInvariant()
            }
            if (-not $Bound.ContainsKey('WslRoot')) {
                $rootDefault = '{0}:\WSL' -f $s.DevDriveLetter
                if ($s.WslRoot -ne '' -and $s.WslRoot -like ('{0}:*' -f $s.DevDriveLetter)) { $rootDefault = $s.WslRoot }
                # Only paths on the Dev Drive pass, so another drive is asked again here instead of failing after the last question.
                $s.WslRoot = Read-Choice -Prompt 'Folder for WSL files' -Default $rootDefault -Pattern (Get-WslRootPattern -DriveLetter $s.DevDriveLetter) -Hint ('Type a full path on the Dev Drive, such as {0}:\WSL (no %).' -f $s.DevDriveLetter)
            }
        }
        if (-not $Bound.ContainsKey('DistroName')) {
            $s.DistroName = Read-Choice -Prompt 'WSL distribution' -Default $s.DistroName -Pattern $script:DistroPattern -Hint 'Use letters, digits, dot, _ or -.'
        }
        if (-not $Bound.ContainsKey('LinuxUser')) {
            $answer = Read-Choice -Prompt 'Linux user name' -Default $s.LinuxUser -Pattern $script:UserNamePattern -Hint 'Use lower-case letters, digits, _ or -, starting with a letter or _.'
            if ($answer -cne $s.LinuxUser) { $s.LinuxUserChosen = $true }
            $s.LinuxUser = $answer
        }
        if (-not $Bound.ContainsKey('PythonVersions')) {
            $list = Read-Choice -Prompt 'Python versions, separated by spaces' -Default ($s.PythonVersions -join ' ') -Pattern '^3\.\d{1,2}([\s,]+3\.\d{1,2})*$' -Hint 'Example: 3.14 3.15'
            $s.PythonVersions = [string[]]@(Split-PythonVersion -Value @($list))
        }
        if (-not $Bound.ContainsKey('DefaultPython')) {
            $suggested = $s.DefaultPython
            if ($s.PythonVersions -notcontains $suggested) { $suggested = $s.PythonVersions[0] }
            $pattern = '^(' + (($s.PythonVersions | ForEach-Object -Process { [regex]::Escape($_) }) -join '|') + ')$'
            $s.DefaultPython = Read-Choice -Prompt 'Default python version' -Default $suggested -Pattern $pattern -Hint ('Pick one of: {0}' -f ($s.PythonVersions -join ', '))
        }
        if (-not $Bound.ContainsKey('GitUserName')) {
            $s.GitUserName = Read-Choice -Prompt 'Git user.name (none = skip)' -Default $s.GitUserName -Pattern $script:GitNamePattern -Hint 'Don''t use { } or %.' -AllowClear
        }
        if (-not $Bound.ContainsKey('GitUserEmail')) {
            $s.GitUserEmail = Read-Choice -Prompt 'Git user.email (none = skip)' -Default $s.GitUserEmail -Pattern $script:GitEmailPattern -Hint 'Type an email address (no { } or %), or - to skip.' -AllowClear
        }
    }

    if ($s.Option -eq 'B') {
        # A saved folder on another drive doesn't fit a new Dev Drive letter: derive it again.
        if (-not $Ask -and -not $Bound.ContainsKey('WslRoot') -and $s.WslRoot -notlike ('{0}:*' -f $s.DevDriveLetter)) { $s.WslRoot = '' }
        if ($s.WslRoot -eq '') { $s.WslRoot = '{0}:\WSL' -f $s.DevDriveLetter }
        $s.WslRoot = $s.WslRoot.TrimEnd('\')
        # Keep the backslash of a drive root such as D:\.
        if ($s.WslRoot -match '^[A-Za-z]:$') { $s.WslRoot += '\' }
    }
    else {
        if ($Bound.ContainsKey('DevDriveLetter') -or $Bound.ContainsKey('WslRoot')) {
            Write-StatusLine -Level WARN -Message 'DevDriveLetter and WslRoot only apply to Option B; ignoring them.'
        }
        $s.WslRoot = ''
    }
    return $s
}

function Show-SetupSetting {
    <#
    .SYNOPSIS
        Prints a summary of the choices.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [pscustomobject] $Settings)
    $optionText = 'A (no Dev Drive)'
    if ($Settings.Option -eq 'B') { $optionText = 'B (Dev Drive {0}:, WSL files in {1})' -f $Settings.DevDriveLetter, $Settings.WslRoot }
    $gitName = $Settings.GitUserName
    if ($gitName -eq '') { $gitName = '(skip)' }
    $gitEmail = $Settings.GitUserEmail
    if ($gitEmail -eq '') { $gitEmail = '(skip)' }
    Write-Host ''
    Write-Host 'Summary'
    Write-Host ('  Option          : {0}' -f $optionText)
    Write-Host ('  Distribution    : {0}' -f $Settings.DistroName)
    Write-Host ('  Linux user      : {0}' -f $Settings.LinuxUser)
    Write-Host ('  Python versions : {0}' -f ($Settings.PythonVersions -join ', '))
    Write-Host ('  Default python  : {0}' -f $Settings.DefaultPython)
    Write-Host ('  Git user.name   : {0}' -f $gitName)
    Write-Host ('  Git user.email  : {0}' -f $gitEmail)
}

#endregion

#region Resume task

function Register-ResumeTask {
    <#
    .SYNOPSIS
        Registers the scheduled task that resumes the setup at the next sign-in.
    .DESCRIPTION
        It runs the copy in the locked folder, also on battery, with no time limit.
        TaskName is a parameter only so tests can use a throwaway task.
    #>
    [CmdletBinding()]
    param([ValidateNotNullOrEmpty()] [string] $TaskName = $script:TaskName)
    $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $argument = '-NoProfile -ExecutionPolicy Bypass -NoExit -File "{0}" -Resume -FromTask' -f $script:PayloadScriptPath
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $argument
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
    $taskSettings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Seconds 0)
    $null = Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal -Settings $taskSettings -Force
    Write-StatusLine -Level OK -Message "Scheduled task '$TaskName' will resume the setup when $user signs in."
}

function Unregister-ResumeTask {
    <#
    .SYNOPSIS
        Removes the resume task if it exists.
    #>
    [CmdletBinding()]
    param([ValidateNotNullOrEmpty()] [string] $TaskName = $script:TaskName)
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($null -ne $task) {
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
        Write-StatusLine -Level OK -Message "Removed scheduled task '$TaskName'."
    }
}

function Test-ResumeTaskRegistered {
    <#
    .SYNOPSIS
        True when the resume task exists.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([ValidateNotNullOrEmpty()] [string] $TaskName = $script:TaskName)
    return ($null -ne (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue))
}

function Remove-ResumeTaskOnEarlyExit {
    <#
    .SYNOPSIS
        Removes the resume task when a resumed run stops before its main part, so the same failing run doesn't start at every sign-in.
    .DESCRIPTION
        The main part of a resumed run removes the task first thing, but the elevation and account
        checks come before it. Returns a sentence saying that the task was removed, or '' when
        nothing was removed: no -Resume, a dry run (which changes nothing), no task found, or the
        removal failed. In a resumed run, the last two print a WARN line that says how to remove it
        by hand: a window without administrator rights may not see the task at all.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)] [bool] $Resume,
        [Parameter(Mandatory)] [bool] $DryRun
    )
    if (-not $Resume -or $DryRun) { return '' }
    if (-not $PSCmdlet.ShouldProcess($script:TaskName, 'Remove the resume task')) { return '' }
    $byHand = "Remove it from an elevated PowerShell: Unregister-ScheduledTask -TaskName {0} -Confirm:`$false" -f $script:TaskName
    try {
        if (-not (Test-ResumeTaskRegistered)) {
            # Get-ScheduledTask can't tell a missing task from one this window may not read (no administrator rights).
            Write-StatusLine -Level WARN -Message (("Found no scheduled task '{0}' to remove, but a window without administrator rights may not see it. If it exists, this run starts again at your next sign-in. " -f $script:TaskName) + $byHand)
            return ''
        }
        Unregister-ResumeTask
    }
    catch {
        Write-StatusLine -Level WARN -Message (("Could not remove the scheduled task '{0}' ({1}), so this run starts again at your next sign-in. " -f $script:TaskName, $_.Exception.Message) + $byHand)
        return ''
    }
    return "The resume task was removed, so this run doesn't start again at your next sign-in. To retry, run Install-WslPython.cmd -Resume."
}

#endregion

#region Steps

function Get-VirtualMachinePlatformState {
    <#
    .SYNOPSIS
        Returns the state of the VirtualMachinePlatform feature (Enabled, Disabled, EnablePending, ...) or Unknown.
    .DESCRIPTION
        Tries Get-WindowsOptionalFeature first. Under PowerShell 7 the Dism module can
        fail ("Class not registered"), so it falls back to dism.exe in English.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()
    try {
        $feature = Get-WindowsOptionalFeature -Online -FeatureName 'VirtualMachinePlatform' -ErrorAction Stop
        if ($null -ne $feature) { return (([string]$feature.State) -replace '\s', '') }
    }
    catch {
        Write-Verbose -Message "Get-WindowsOptionalFeature failed: $_"
    }
    try {
        $dism = Invoke-Native -FilePath 'dism.exe' -ArgumentList @('/online', '/get-featureinfo', '/featurename:VirtualMachinePlatform', '/English') -CaptureOutput -AllowFailure
        foreach ($line in $dism.Output) {
            if ($line -match '^\s*State\s*:\s*(.+?)\s*$') { return ($Matches[1] -replace '\s', '') }
        }
    }
    catch {
        Write-Verbose -Message "dism.exe failed: $_"
    }
    return 'Unknown'
}

function Test-WslCommand {
    <#
    .SYNOPSIS
        True when wsl.exe --version works (the Store WSL is installed, not just the inbox stub).
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param()
    try {
        $version = Invoke-Native -FilePath 'wsl.exe' -ArgumentList @('--version') -CaptureOutput -AllowFailure
        return ($version.ExitCode -eq 0)
    }
    catch {
        Write-Verbose -Message "wsl.exe --version failed: $_"
        return $false
    }
}

function Test-WslPlatformReady {
    <#
    .SYNOPSIS
        True when the VirtualMachinePlatform feature is on and wsl.exe --version works.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param()
    $state = Get-VirtualMachinePlatformState
    $works = Test-WslCommand
    Write-Verbose -Message "VirtualMachinePlatform: $state; wsl --version works: $works"
    if ($state -eq 'Unknown' -and $works) {
        Write-StatusLine -Level WARN -Message 'Could not read the Virtual Machine Platform feature state; wsl.exe works, so carrying on.'
        return $true
    }
    return ($state -eq 'Enabled' -and $works)
}

function Install-WslPlatform {
    <#
    .SYNOPSIS
        Step 1: installs WSL 2 if needed. Returns $true when a reboot is needed first.
    .DESCRIPTION
        On a resumed run (after the reboot) a reboot that is still needed is an error,
        so the setup never loops through reboots. -PlatformReady passes on what the caller's
        own Test-WslPlatformReady found, so wsl --version (and its WARN line) runs once.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)] [bool] $IsResume,
        [bool] $PlatformReady
    )
    if (-not $PSBoundParameters.ContainsKey('PlatformReady')) { $PlatformReady = Test-WslPlatformReady }
    if (-not $PlatformReady) {
        Write-StatusLine -Level INFO -Message 'WSL 2 is not ready yet. Installing it (no distribution yet).'
        $install = Invoke-Native -FilePath 'wsl.exe' -ArgumentList @('--install', '--no-distribution') -AllowFailure
        # 3010 = success, reboot required.
        if ($install.ExitCode -ne 0 -and $install.ExitCode -ne 3010) {
            throw ('wsl --install --no-distribution failed with exit code {0}.' -f $install.ExitCode)
        }
        $needsReboot = ($install.ExitCode -eq 3010) -or -not (Test-WslPlatformReady)
        if ($needsReboot) {
            if ($IsResume) {
                $message = ('WSL still needs a reboot, even after the one the setup asked for (Virtual Machine Platform: {0}). ' +
                    'If you have not rebooted since, reboot now. Otherwise check that virtualization is turned on in your PC''s UEFI/BIOS settings. ' +
                    'Then run Install-WslPython.cmd -Resume.') -f (Get-VirtualMachinePlatformState)
                throw $message
            }
            return $true
        }
        Write-StatusLine -Level OK -Message 'WSL 2 is installed; no reboot needed.'
    }

    Write-StatusLine -Level OK -Message 'WSL is installed. Checking for updates.'
    Write-StatusLine -Level WARN -Message 'wsl --update may close open WSL windows (Debian, other distros): save your work in them now.'
    $update = Invoke-Native -FilePath 'wsl.exe' -ArgumentList @('--update') -AllowFailure
    if ($update.ExitCode -ne 0) {
        Write-StatusLine -Level WARN -Message ('wsl --update failed (exit code {0}); carrying on with the installed version.' -f $update.ExitCode)
    }
    $null = Invoke-Native -FilePath 'wsl.exe' -ArgumentList @('--set-default-version', '2')
    Write-StatusLine -Level OK -Message 'WSL 2 is the default version.'
    return $false
}

function Initialize-DevDrive {
    <#
    .SYNOPSIS
        Step 3 (Option B): checks the Dev Drive and creates the WSL folders on it.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [pscustomobject] $Settings)
    $letter = $Settings.DevDriveLetter
    if (-not (Test-Path -LiteralPath ('{0}:\' -f $letter))) {
        throw ('Drive {0}: was not found. Create the Dev Drive first (guide step 1.2), or run again with -Option A.' -f $letter)
    }
    try {
        $volume = Get-Volume -DriveLetter $letter
        if ([string]$volume.FileSystemType -ne 'ReFS') {
            Write-StatusLine -Level WARN -Message ('{0}: is {1}, not ReFS, so it does not look like a Dev Drive. Continuing anyway.' -f $letter, $volume.FileSystemType)
        }
        else {
            Write-StatusLine -Level OK -Message ('{0}: is ReFS (Dev Drive).' -f $letter)
        }
    }
    catch {
        Write-StatusLine -Level WARN -Message ('Could not read the file system of {0}: ({1}). Continuing anyway.' -f $letter, $_.Exception.Message)
    }
    Protect-WslRoot -Path $Settings.WslRoot
    # The subfolders inherit WslRoot's permissions.
    $folders = @((Join-Path -Path $Settings.WslRoot -ChildPath $Settings.DistroName), (Join-Path -Path $Settings.WslRoot -ChildPath 'crashes'))
    foreach ($folder in $folders) {
        $null = New-Item -ItemType Directory -Force -Path $folder
        Write-StatusLine -Level OK -Message "Folder ready: $folder"
    }
}

function Merge-IniSetting {
    <#
    .SYNOPSIS
        Sets one key in an in-memory INI line list, keeping every other line.
        Returns $true when the list changed.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)] [AllowEmptyCollection()] [AllowEmptyString()] [System.Collections.Generic.List[string]] $Lines,
        [Parameter(Mandatory)] [string] $Section,
        [Parameter(Mandatory)] [string] $Key,
        [Parameter(Mandatory)] [string] $Value
    )
    $headerPattern = '^\s*\[\s*' + [regex]::Escape($Section) + '\s*\]\s*$'
    $keyPattern = '^(\s*' + [regex]::Escape($Key) + '\s*=\s*)(.*)$'
    $anyHeader = '^\s*\[.*\]\s*$'

    $start = -1
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        if ($Lines[$i] -imatch $headerPattern) { $start = $i; break }
    }
    if ($start -lt 0) {
        if ($Lines.Count -gt 0 -and $Lines[$Lines.Count - 1].Trim() -ne '') { $Lines.Add('') }
        $Lines.Add("[$Section]")
        $Lines.Add("$Key=$Value")
        return $true
    }

    $end = $Lines.Count
    for ($i = $start + 1; $i -lt $Lines.Count; $i++) {
        if ($Lines[$i] -match $anyHeader) { $end = $i; break }
    }
    $lastContent = $start
    for ($i = $start + 1; $i -lt $end; $i++) {
        $match = [regex]::Match($Lines[$i], $keyPattern, [Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if ($match.Success) {
            if ($match.Groups[2].Value.Trim() -eq $Value) { return $false }
            $Lines[$i] = $match.Groups[1].Value + $Value
            return $true
        }
        if ($Lines[$i].Trim() -ne '') { $lastContent = $i }
    }
    $Lines.Insert($lastContent + 1, "$Key=$Value")
    return $true
}

function Update-WslConfigFile {
    <#
    .SYNOPSIS
        Step 4: merges the needed keys into %UserProfile%\.wslconfig.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)] [pscustomobject] $Settings)
    $path = Join-Path -Path $env:USERPROFILE -ChildPath '.wslconfig'
    $original = ''
    $newline = "`r`n"
    if (Test-Path -LiteralPath $path) {
        $original = [IO.File]::ReadAllText($path)
        if ($original -notmatch "`r`n" -and $original -match "`n") { $newline = "`n" }
    }
    $lines = New-Object -TypeName 'System.Collections.Generic.List[string]'
    if ($original -ne '') {
        foreach ($line in ($original -split "`r?`n")) { $lines.Add($line) }
        # Drop the empty entry that a final newline leaves behind.
        if ($lines.Count -gt 0 -and $lines[$lines.Count - 1] -eq '') { $lines.RemoveAt($lines.Count - 1) }
    }

    $wanted = New-Object -TypeName 'System.Collections.Generic.List[object]'
    $wanted.Add(@('wsl2', 'guiApplications', 'false'))
    # No [general] distributionInstallPath: it would move every future distro, and Install-Distro
    # already passes --location for this one.
    if ($Settings.Option -eq 'B') {
        $root = $Settings.WslRoot
        $wanted.Add(@('wsl2', 'swapFile', ((Join-Path -Path $root -ChildPath 'swap.vhdx').Replace('\', '\\'))))
        $wanted.Add(@('wsl2', 'crashDumpFolder', ((Join-Path -Path $root -ChildPath 'crashes').Replace('\', '\\'))))
    }
    $changed = $false
    foreach ($item in $wanted) {
        if (Merge-IniSetting -Lines $lines -Section $item[0] -Key $item[1] -Value $item[2]) { $changed = $true }
    }

    if (-not $changed) {
        Write-StatusLine -Level OK -Message "$path already has the needed settings."
        return
    }
    if (-not $PSCmdlet.ShouldProcess($path, 'Update WSL settings')) { return }

    if (Test-Path -LiteralPath $path) {
        $backup = '{0}.bak-{1}' -f $path, (Get-Date -Format 'yyyyMMddHHmmss')
        Copy-Item -LiteralPath $path -Destination $backup
        Write-StatusLine -Level OK -Message "Backed up the old file to $backup"
    }
    $text = ($lines -join $newline) + $newline
    [IO.File]::WriteAllText($path, $text, (New-Object -TypeName System.Text.UTF8Encoding -ArgumentList $false))
    Write-StatusLine -Level OK -Message "Updated $path"

    $running = Invoke-Native -FilePath 'wsl.exe' -ArgumentList @('--list', '--running', '--quiet') -CaptureOutput -AllowFailure
    $runningNames = @($running.Output | Where-Object -FilterScript { $_.Trim() -ne '' })
    if ($running.ExitCode -ne 0) {
        Write-StatusLine -Level WARN -Message ('Could not list the running WSL distros (exit code {0}); shutting WSL down anyway so the new settings apply. Open WSL shells and VS Code windows connected to WSL may close.' -f $running.ExitCode)
    }
    elseif ($runningNames.Count -gt 0) {
        Write-StatusLine -Level WARN -Message 'WSL is running; shutting it down so the new settings apply. Open WSL shells and VS Code windows connected to WSL will close.'
    }
    # Shut down even when no distro runs: the WSL 2 VM stays up for a while after its last distro stops,
    # and a distro started in it would miss the new settings.
    $shutdown = Invoke-Native -FilePath 'wsl.exe' -ArgumentList @('--shutdown') -AllowFailure
    if ($shutdown.ExitCode -ne 0) {
        Write-StatusLine -Level WARN -Message ('wsl --shutdown failed (exit code {0}), so the new settings may not apply yet. If {1} later lacks them, run wsl --shutdown yourself, then start {1} again.' -f $shutdown.ExitCode, $Settings.DistroName)
    }
}

function Install-Distro {
    <#
    .SYNOPSIS
        Step 5: installs the distribution (on the Dev Drive for Option B) and makes sure it runs on WSL 2.
        Returns $true when this run installed it, $false when it was already there.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)] [pscustomobject] $Settings)
    $name = $Settings.DistroName
    $installed = $false
    if (Test-DistroInstalled -Name $name) {
        Write-StatusLine -Level OK -Message "$name is already installed; keeping it."
        if ($Settings.Option -eq 'B') {
            $target = Join-Path -Path $Settings.WslRoot -ChildPath $name
            Write-StatusLine -Level INFO -Message "The existing $name stays where it is. To move its disk to the Dev Drive later (WSL 2.5 or later), run:"
            Write-Host '        wsl --shutdown'
            Write-Host ('        wsl --manage {0} --move {1}' -f $name, $target)
        }
    }
    else {
        $installArgs = @('--install', '--distribution', $name, '--no-launch')
        if ($Settings.Option -eq 'B') {
            $installArgs += @('--location', (Join-Path -Path $Settings.WslRoot -ChildPath $name))
        }
        Write-StatusLine -Level INFO -Message "Installing $name. This downloads it and can take a few minutes."
        $null = Invoke-Native -FilePath 'wsl.exe' -ArgumentList $installArgs

        if (-not (Test-DistroInstalled -Name $name)) {
            # Older app packages only register on their first launch, from the Start menu.
            throw ("$name was installed but isn't registered with WSL yet. Open $name once from the Start menu " +
                'and create your Linux user when it asks. Then run Install-WslPython.cmd again (give the same Linux user name).')
        }
        Write-StatusLine -Level OK -Message "$name is installed."
        $installed = $true
    }

    $verbose = Invoke-Native -FilePath 'wsl.exe' -ArgumentList @('--list', '--verbose') -CaptureOutput
    $wslVersion = ''
    foreach ($line in $verbose.Output) {
        $fields = @(($line -replace '^\s*\*?\s*', '').Trim() -split '\s+')
        if ($fields.Count -ge 3 -and $fields[0] -eq $name) { $wslVersion = $fields[$fields.Count - 1] }
    }
    if ($wslVersion -eq '2') {
        Write-StatusLine -Level OK -Message "$name runs on WSL 2."
    }
    else {
        Write-StatusLine -Level INFO -Message "$name reports WSL version '$wslVersion'; converting it to WSL 2."
        $null = Invoke-Native -FilePath 'wsl.exe' -ArgumentList @('--set-version', $name, '2')
        Write-StatusLine -Level OK -Message "$name now runs on WSL 2."
    }
    return $installed
}

function Get-OsReleaseValue {
    <#
    .SYNOPSIS
        Parses the lines of /etc/os-release into a hashtable (ID, VERSION_ID, PRETTY_NAME, ...), quotes removed.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([AllowEmptyCollection()] [AllowNull()] [string[]] $Line)
    $values = @{}
    foreach ($item in @($Line)) {
        if ([string]$item -match '^\s*([A-Z0-9_]+)=(.*?)\s*$') {
            $key = $Matches[1]
            $value = $Matches[2]
            if ($value -match '^"(.*)"$' -or $value -match "^'(.*)'$") { $value = $Matches[1] }
            $values[$key] = $value
        }
    }
    return $values
}

function Get-AptAnsibleCoreVersion {
    <#
    .SYNOPSIS
        Reads the ansible-core version apt would install (major.minor) from 'apt-cache policy ansible-core', or $null.
    .DESCRIPTION
        Takes the candidate, else the installed version; ignores an epoch and the Debian revision.
        $null when apt knows no version (no package lists yet, or no such package).
    #>
    [CmdletBinding()]
    [OutputType([version])]
    param([AllowEmptyCollection()] [AllowNull()] [string[]] $Line)
    foreach ($label in @('Candidate', 'Installed')) {
        foreach ($item in @($Line)) {
            if ([string]$item -match ('^\s*{0}:\s*(?:\d+:)?(\d+)\.(\d+)' -f $label)) {
                return [version]('{0}.{1}' -f $Matches[1], $Matches[2])
            }
        }
    }
    return $null
}

function Assert-DistroAnsibleCore {
    <#
    .SYNOPSIS
        Stops the setup when the distro's apt would install an ansible-core older than the playbook needs.
    .DESCRIPTION
        Runs before anything is changed for an existing distro (and right after a new one is
        installed), so Debian 12 is turned away before .wslconfig, the packages, the Linux
        user or the password prompt. It asks apt which ansible-core it would install; when
        apt has no package lists yet, it falls back to the Debian release in /etc/os-release.
        Only reads: nothing inside the distro is changed.

        When the distro doesn't start (reading /etc/os-release fails), the check before the WSL
        platform step (-DeferStartFailure) returns $false instead of stopping, so the check after
        wsl --update, which may fix the start, decides; any other check stops with the exit code.
        -InstalledByThisRun adds the command that undoes the install to a refusal of a distro other
        than Debian. Returns $true when the distro was checked.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)] [pscustomobject] $Settings,
        [switch] $DeferStartFailure,
        [switch] $InstalledByThisRun
    )
    $distro = $Settings.DistroName
    $undo = ''
    if ($InstalledByThisRun) {
        $undo = ' The setup installed {0} in this run; to undo that, run wsl --unregister {0}, which deletes {0} and every file in it.' -f $distro
    }
    $release = Invoke-DistroCommand -Distro $distro -User 'root' -Command @('cat', '/etc/os-release') -CaptureOutput -AllowFailure
    if ($release.ExitCode -ne 0) {
        if ($DeferStartFailure) {
            Write-StatusLine -Level WARN -Message ('Could not start {0} (exit code {1}) to check its ansible-core; checking it again after the WSL update.' -f $distro, $release.ExitCode)
            return $false
        }
        throw ('Could not start {0} (exit code {1}), so the setup can''t check which ansible-core it offers and stops here, before it installs packages or creates your Linux user. ' +
            'Run wsl -d {0} yourself to see the error, fix it, then run Install-WslPython.cmd again.{2}') -f $distro, $release.ExitCode, $undo
    }
    $os = Get-OsReleaseValue -Line @($release.Output)
    $name = [string]$os['PRETTY_NAME']
    if ($name -eq '') { $name = $distro }
    $policy = Invoke-DistroCommand -Distro $distro -User 'root' -Command @('env', 'LC_ALL=C', 'apt-cache', 'policy', 'ansible-core') -CaptureOutput -AllowFailure
    $version = $null
    if ($policy.ExitCode -eq 0) { $version = Get-AptAnsibleCoreVersion -Line @($policy.Output) }

    if ([string]$os['ID'] -eq 'debian') {
        $fix = ('Use Debian 13 (trixie): upgrade {0} to trixie, or back it up (wsl --export {0} <file>.tar), remove it (wsl --unregister {0}, which deletes everything in it) ' +
            'and let the setup install Debian 13. Then run Install-WslPython.cmd again.') -f $distro
    }
    else {
        $fix = 'Use Debian 13 (trixie) instead: run Install-WslPython.cmd -DistroName Debian, and the setup installs it.' + $undo
    }
    $required = '{0}.{1}' -f $script:MinAnsibleCore.Major, $script:MinAnsibleCore.Minor
    if ($null -ne $version) {
        if ($version -ge $script:MinAnsibleCore) {
            Write-StatusLine -Level OK -Message ('{0} ({1}) offers ansible-core {2}.{3}; the playbook needs {4} or later.' -f $distro, $name, $version.Major, $version.Minor, $required)
            return $true
        }
        throw ('{0} is {1}, whose apt offers ansible-core {2}.{3}, but the playbook needs {4} or later, so the setup stops here, before it installs packages or creates your Linux user. {5}' -f
            $distro, $name, $version.Major, $version.Minor, $required, $fix)
    }
    if ([string]$os['ID'] -ne 'debian') {
        # Only Debian's release says which ansible-core it ships; any other distro could carry an older one
        # (Ubuntu 22.04 has 2.12) and would fail in the playbook, after packages and the Linux user changed.
        throw ('{0} is {1}, and its apt names no ansible-core version (no package lists yet, or no such package), so the setup can''t tell whether it offers {2} or later and stops here, before it installs packages or creates your Linux user. ' +
            'If {0} does offer it, run sudo apt update in {0}, then run Install-WslPython.cmd again. Otherwise: {3}') -f $distro, $name, $required, $fix
    }
    $debianMajor = 0
    if ([int]::TryParse([string]$os['VERSION_ID'], [ref]$debianMajor) -and $debianMajor -lt 13) {
        throw ('{0} is {1}, whose ansible-core is older than the {2} the playbook needs, so the setup stops here, before it installs packages or creates your Linux user. {3}' -f
            $distro, $name, $required, $fix)
    }
    # Debian 13 or later, or testing/sid (no VERSION_ID): all ship ansible-core 2.16 or later.
    Write-StatusLine -Level INFO -Message ("Could not tell which ansible-core apt will install in {0} ({1}); the playbook checks that it is {2} or later." -f $distro, $name, $required)
    return $true
}

function Assert-NewDistroSupported {
    <#
    .SYNOPSIS
        Stops the setup, before it changes anything, when it would have to install a distro other than Debian.
    .DESCRIPTION
        The setup only installs Debian (Debian 13, trixie, is the supported target). A distro other
        than Debian that is already installed is checked later by Assert-DistroAnsibleCore. One that
        isn't would otherwise get the Dev Drive lock, the .wslconfig change, a WSL shutdown and the
        install before that check could refuse it. Before WSL 2 is ready (-PlatformReady $false) the
        installed distros can't be listed, so any name other than Debian is refused then too.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [pscustomobject] $Settings,
        [Parameter(Mandatory)] [bool] $Installed,
        [Parameter(Mandatory)] [bool] $PlatformReady
    )
    $distro = [string]$Settings.DistroName
    if ($Installed -or $distro -eq 'Debian') { return }
    $state = "isn't installed"
    $next = 'Run'
    if (-not $PlatformReady) {
        # An old inbox WSL, where wsl --version fails, lands here too, so the distro may well be installed.
        $state = "can't be checked, because WSL 2 isn't ready to list the installed distros"
        $next = ('If {0} is already installed, run wsl --update, then run the setup again. Otherwise, run' -f $distro)
    }
    throw ('-DistroName {0} {1}, and the setup only installs Debian (Debian 13, trixie, is the supported target), so it stops here, before it changes WSL, .wslconfig or the Dev Drive. ' +
        '{2} Install-WslPython.cmd -DistroName Debian instead. To use {0} anyway, install it yourself once WSL 2 works, then run the setup again: it checks whether {0} offers a new enough ansible-core.') -f $distro, $state, $next
}

function Install-BootstrapPackage {
    <#
    .SYNOPSIS
        Step 6: installs ansible-core, sudo, acl and ca-certificates inside the distro as root.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [pscustomobject] $Settings)
    $shellCommand = 'export DEBIAN_FRONTEND=noninteractive; apt-get update && apt-get install -y --no-install-recommends ansible-core sudo acl ca-certificates'
    $null = Invoke-DistroCommand -Distro $Settings.DistroName -User 'root' -Command @('sh', '-c', $shellCommand)
    Write-StatusLine -Level OK -Message 'ansible-core, sudo, acl and ca-certificates are installed.'
}

function Initialize-LinuxUser {
    <#
    .SYNOPSIS
        Step 7: creates the Linux user (you type its password into passwd) or reuses an existing one.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [pscustomobject] $Settings)
    $distro = $Settings.DistroName

    if (-not $Settings.LinuxUserChosen) {
        $uid1000 = Invoke-DistroCommand -Distro $distro -User 'root' -Command @('getent', 'passwd', '1000') -CaptureOutput -AllowFailure
        if ($uid1000.ExitCode -eq 0 -and $uid1000.Output.Count -gt 0) {
            $existing = ([string]$uid1000.Output[0]).Split(':')[0]
            if ($existing -ne '' -and $existing -cne $Settings.LinuxUser -and $existing -cmatch $script:UserNamePattern) {
                $useExisting = $true
                if (-not $Settings.UseDefaults) {
                    $useExisting = Read-YesNo -Prompt ("$distro already has the user '$existing'. Use '$existing' instead of creating '$($Settings.LinuxUser)'?")
                }
                if ($useExisting) {
                    $Settings.LinuxUser = $existing
                    Write-StatusLine -Level INFO -Message "Using the existing user '$existing'."
                }
                $Settings.LinuxUserChosen = $true
                Save-SetupState -Settings $Settings
            }
        }
    }

    $user = $Settings.LinuxUser
    $lookup = Invoke-DistroCommand -Distro $distro -User 'root' -Command @('getent', 'passwd', $user) -CaptureOutput -AllowFailure
    if ($lookup.ExitCode -eq 0) {
        $null = Invoke-DistroCommand -Distro $distro -User 'root' -Command @('usermod', '-aG', 'sudo', $user)
        Write-StatusLine -Level OK -Message "User '$user' exists and is in the sudo group."
        # A run that stopped at the password prompt leaves the user without a password.
        $status = Get-LinuxPasswordStatus -Distro $distro -User $user
        if ($status -eq 'P') { return }
        if ($status -eq 'L' -or $status -eq 'NP') {
            Write-StatusLine -Level WARN -Message "'$user' has no usable password yet (passwd -S: $status), so sudo would not work. Set it now."
            Request-LinuxPassword -Distro $distro -User $user
            return
        }
        Write-StatusLine -Level WARN -Message "Could not read the password status of '$user'. If sudo does not accept a password, run 'wsl -d $distro -u root passwd $user'."
        return
    }

    $null = Invoke-DistroCommand -Distro $distro -User 'root' -Command @('useradd', '--create-home', '--shell', '/bin/bash', '--groups', 'sudo', $user)
    Write-StatusLine -Level OK -Message "Created user '$user' (member of sudo)."
    Request-LinuxPassword -Distro $distro -User $user
}

function Get-LinuxPasswordStatus {
    <#
    .SYNOPSIS
        Returns the second field of 'passwd -S' (P = usable, L = locked, NP = none), or '' if unreadable.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)] [string] $Distro,
        [Parameter(Mandatory)] [string] $User
    )
    $result = Invoke-DistroCommand -Distro $Distro -User 'root' -Command @('passwd', '-S', $User) -CaptureOutput -AllowFailure
    if ($result.ExitCode -ne 0 -or $result.Output.Count -eq 0) { return '' }
    $fields = @(([string]$result.Output[0]).Trim() -split '\s+')
    if ($fields.Count -lt 2 -or $fields[0] -cne $User) { return '' }
    return [string]$fields[1]
}

function Request-LinuxPassword {
    <#
    .SYNOPSIS
        Runs passwd for the user (you type the password), up to three tries; throws if it is still not set.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Distro,
        [Parameter(Mandatory)] [string] $User
    )
    Write-Host ''
    Write-StatusLine -Level INFO -Message "Now set the Linux password for '$User'. sudo will ask for it."
    Write-StatusLine -Level INFO -Message 'Type it and press Enter, then type it again. Nothing shows while you type.'
    $attempt = 0
    while ($true) {
        $attempt++
        $passwdExit = Invoke-InteractiveNative -FilePath 'wsl.exe' -ArgumentList @('-d', $Distro, '-u', 'root', '--exec', 'passwd', $User)
        if ($passwdExit -eq 0) { break }
        if ($attempt -ge 3) {
            throw "The password wasn't set. Run 'wsl -d $Distro -u root passwd $User' yourself, then run Install-WslPython.cmd again."
        }
        Write-StatusLine -Level WARN -Message 'The password was not set (the two entries may not match). Try again.'
    }
    Write-StatusLine -Level OK -Message "Password set for '$User'."
}

function ConvertTo-YamlString {
    <#
    .SYNOPSIS
        Writes a value as a single-quoted YAML string (a ' becomes '').
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [AllowEmptyString()] [string] $Value)
    return "'" + $Value.Replace("'", "''") + "'"
}

function Write-PlaybookVar {
    <#
    .SYNOPSIS
        Writes vars.yml for the playbook. The git values are tagged !unsafe, so Ansible never templates them.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [pscustomobject] $Settings)
    $lines = New-Object -TypeName 'System.Collections.Generic.List[string]'
    $lines.Add('---')
    $lines.Add('# Written by Install-WslPython.ps1 on every run, for ansible/wsl-python.yml.')
    $lines.Add('# The git values are tagged !unsafe so Ansible never treats them as templates.')
    $lines.Add('target_user: ' + (ConvertTo-YamlString -Value $Settings.LinuxUser))
    $lines.Add('python_versions:')
    foreach ($version in $Settings.PythonVersions) { $lines.Add('  - ' + (ConvertTo-YamlString -Value $version)) }
    $lines.Add('python_default: ' + (ConvertTo-YamlString -Value $Settings.DefaultPython))
    $lines.Add('wsl_default_user: true')
    $lines.Add('git_user_name: !unsafe ' + (ConvertTo-YamlString -Value $Settings.GitUserName))
    $lines.Add('git_user_email: !unsafe ' + (ConvertTo-YamlString -Value $Settings.GitUserEmail))
    $text = ($lines -join "`n") + "`n"
    [IO.File]::WriteAllText($script:VarsPath, $text, (New-Object -TypeName System.Text.UTF8Encoding -ArgumentList $false))
    Write-StatusLine -Level OK -Message "Wrote $script:VarsPath"
}

function Invoke-Playbook {
    <#
    .SYNOPSIS
        Step 8: writes vars.yml and runs the locked copy of ansible\wsl-python.yml inside the distro as root,
        with apt's /usr/bin/ansible-playbook.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [pscustomobject] $Settings)
    Write-PlaybookVar -Settings $Settings

    $distro = $Settings.DistroName
    $linuxPaths = @()
    foreach ($windowsPath in @($script:PlaybookPath, $script:VarsPath)) {
        $converted = Invoke-DistroCommand -Distro $distro -User 'root' -Command @('wslpath', '-a', $windowsPath) -CaptureOutput
        $linuxPath = @($converted.Output | Where-Object -FilterScript { $_.Trim() -ne '' } | Select-Object -First 1)
        if ($linuxPath.Count -eq 0) { throw "wslpath returned nothing for $windowsPath" }
        $linuxPaths += $linuxPath[0].Trim()
    }

    Write-StatusLine -Level INFO -Message 'Running the Ansible playbook inside the distro. The first run downloads uv, Python, ruff and ty.'
    # No colour at all (so no dark blue or grey), and no warnings about the implicit localhost.
    # apt's copy by full path, the one whose version Assert-DistroAnsibleCore checked, never another one earlier on PATH.
    $playArgs = @('-d', $distro, '-u', 'root', '--cd', '/', '--exec', 'env',
        'ANSIBLE_NOCOLOR=1', 'ANSIBLE_LOCALHOST_WARNING=False', 'ANSIBLE_INVENTORY_UNPARSED_WARNING=False', 'ANSIBLE_PIPELINING=1',
        '/usr/bin/ansible-playbook', $linuxPaths[0], '-e', ('@' + $linuxPaths[1]))
    $null = Invoke-Native -FilePath 'wsl.exe' -ArgumentList $playArgs
    Write-StatusLine -Level OK -Message 'Playbook finished.'
}

function Get-DistroDefaultUser {
    <#
    .SYNOPSIS
        Returns the user the distro starts as (whoami without -u).
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [string] $Distro)
    $who = Invoke-DistroCommand -Distro $Distro -Command @('whoami') -CaptureOutput -AllowFailure
    if ($who.Output.Count -gt 0) { return ([string]$who.Output[0]).Trim() }
    return ''
}

function Test-DefaultUser {
    <#
    .SYNOPSIS
        Step 9: checks that the distro starts as the Linux user, restarting it only when that's needed.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)] [pscustomobject] $Settings)
    $distro = $Settings.DistroName
    $name = Get-DistroDefaultUser -Distro $distro
    if ($name -ceq $Settings.LinuxUser) {
        Write-StatusLine -Level OK -Message "$distro starts as '$name'."
        return $true
    }
    Write-StatusLine -Level WARN -Message "Restarting $distro so its new default user applies. Open $distro shells and VS Code windows connected to it will close."
    $null = Invoke-Native -FilePath 'wsl.exe' -ArgumentList @('--terminate', $distro)
    $name = Get-DistroDefaultUser -Distro $distro
    if ($name -ceq $Settings.LinuxUser) {
        Write-StatusLine -Level OK -Message "$distro starts as '$name'."
        return $true
    }
    Write-StatusLine -Level WARN -Message "$distro starts as '$name', not '$($Settings.LinuxUser)'."
    Write-StatusLine -Level WARN -Message "Fix: in $distro, make /etc/wsl.conf contain a [user] section with default=$($Settings.LinuxUser), then run: wsl --terminate $distro"
    return $false
}

function Show-Done {
    <#
    .SYNOPSIS
        Step 10: prints the summary and next steps.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [pscustomobject] $Settings)
    Write-Host ''
    Write-Host 'Done' -ForegroundColor Green
    Write-Host ('  {0} on WSL 2, with Linux user {1} (sudo) as its default user.' -f $Settings.DistroName, $Settings.LinuxUser)
    Write-Host ('  uv (via pipx), Python {0} (python = {1}), ruff and ty in ~/.local/bin.' -f ($Settings.PythonVersions -join ', '), $Settings.DefaultPython)
    Write-Host '  ~/code created; ~/.local/bin first on PATH and uv/uvx completion in ~/.bashrc.'
    if ($Settings.Option -eq 'B') {
        Write-Host ('  Disk, swap and crash dumps on the Dev Drive under {0}.' -f $Settings.WslRoot)
    }
    Write-Host ''
    Write-Host 'Next steps'
    Write-Host ('  1. Open a NEW {0} terminal, so PATH and completion load (Windows Terminal, or: wsl -d {0}).' -f $Settings.DistroName)
    Write-Host '  2. cd ~/code, create a project (guide section 3.1), then run: code .'
    Write-Host '  3. Install VS Code and its extensions as in guide section 4.'
}

#endregion

#region Main

function Test-Administrator {
    <#
    .SYNOPSIS
        True when this process runs with administrator rights (elevated).
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param()
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object -TypeName Security.Principal.WindowsPrincipal -ArgumentList $identity
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-WtsSessionString {
    <#
    .SYNOPSIS
        Reads one text value of a Windows session from the Remote Desktop Services API (WTSQuerySessionInformation).
    .DESCRIPTION
        InfoClass 5 is WTSUserName, 7 is WTSDomainName. Returns '' when the session has no such
        value (session 0 has no user). Throws when the API call fails or can't be loaded.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)] [int] $SessionId,
        [Parameter(Mandatory)] [ValidateSet(5, 7)] [int] $InfoClass
    )
    if (-not ('WslPythonSetup.WtsSession' -as [type])) {
        # C# 5 syntax, so Windows PowerShell 5.1's compiler takes it too.
        Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;

namespace WslPythonSetup
{
    public static class WtsSession
    {
        [DllImport("wtsapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool WTSQuerySessionInformationW(IntPtr server, int sessionId, int infoClass, out IntPtr buffer, out int bytesReturned);

        [DllImport("wtsapi32.dll")]
        private static extern void WTSFreeMemory(IntPtr memory);

        public static string Query(int sessionId, int infoClass)
        {
            IntPtr buffer;
            int bytesReturned;
            if (!WTSQuerySessionInformationW(IntPtr.Zero, sessionId, infoClass, out buffer, out bytesReturned))
            {
                throw new Win32Exception(Marshal.GetLastWin32Error());
            }
            try
            {
                return Marshal.PtrToStringUni(buffer) ?? string.Empty;
            }
            finally
            {
                WTSFreeMemory(buffer);
            }
        }
    }
}
'@
    }
    return [string][WslPythonSetup.WtsSession]::Query($SessionId, $InfoClass)
}

function ConvertTo-AccountSid {
    <#
    .SYNOPSIS
        Returns the SID of an account given as DOMAIN\name. Throws when Windows can't translate it.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [string] $Account)
    $identity = New-Object -TypeName System.Security.Principal.NTAccount -ArgumentList $Account
    return $identity.Translate([System.Security.Principal.SecurityIdentifier]).Value
}

function Get-SessionSignedInSid {
    <#
    .SYNOPSIS
        Returns the SID of the user signed in to this process's Windows session, or '' when the session has no user.
    .DESCRIPTION
        Windows records the user of each session when they sign in, before the desktop starts,
        and this doesn't depend on any process. With over-the-shoulder elevation the elevated
        window runs as the approving administrator, but the session still belongs to the user
        who signed in. Throws when the name can't be read or translated to a SID.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()
    $sessionId = [System.Diagnostics.Process]::GetCurrentProcess().SessionId
    $name = Get-WtsSessionString -SessionId $sessionId -InfoClass 5
    if ($name -eq '') { return '' }
    $domain = Get-WtsSessionString -SessionId $sessionId -InfoClass 7
    $account = $name
    if ($domain -ne '') { $account = '{0}\{1}' -f $domain, $name }
    return (ConvertTo-AccountSid -Account $account)
}

function Get-SessionShellProcess {
    <#
    .SYNOPSIS
        Lists the desktop shells (explorer.exe) running in a Windows session. Throws when the list can't be read.
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param([Parameter(Mandatory)] [int] $SessionId)
    $filter = "Name = 'explorer.exe' AND SessionId = {0}" -f $SessionId
    return @(Get-CimInstance -ClassName 'Win32_Process' -Filter $filter -ErrorAction Stop)
}

function Get-ProcessOwnerSid {
    <#
    .SYNOPSIS
        Returns the owner SID of a Win32_Process instance, or '' when it can't be read.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [object] $Process)
    try {
        $owner = Invoke-CimMethod -InputObject $Process -MethodName 'GetOwnerSid' -ErrorAction Stop
    }
    catch {
        Write-Verbose -Message "Could not read the owner of a desktop shell: $_"
        return ''
    }
    # ReturnValue first: a failed call may carry no Sid at all.
    if ($null -eq $owner -or $null -eq $owner.PSObject.Properties['ReturnValue'] -or $owner.ReturnValue -ne 0) { return '' }
    if ($null -eq $owner.PSObject.Properties['Sid']) { return '' }
    return [string]$owner.Sid
}

function Get-SessionShellOwner {
    <#
    .SYNOPSIS
        Counts the desktop shells (explorer.exe) in this process's session and returns the owners it could read.
    .DESCRIPTION
        Returns ShellCount (every shell found, also those whose owner couldn't be read),
        OwnerCount (the shells whose owner could be read) and Sids (each owner once).
        ShellCount 0 means the session has no desktop (a CI runner or a service). Throws when
        the shells can't be listed at all.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param()
    $sessionId = [System.Diagnostics.Process]::GetCurrentProcess().SessionId
    $shells = @(Get-SessionShellProcess -SessionId $sessionId)
    $sids = New-Object -TypeName 'System.Collections.Generic.List[string]'
    $ownerCount = 0
    foreach ($shell in $shells) {
        $sid = Get-ProcessOwnerSid -Process $shell
        if ($sid -eq '') { continue }
        $ownerCount++
        if (-not $sids.Contains($sid)) { $sids.Add($sid) }
    }
    return [pscustomobject]@{
        ShellCount = $shells.Count
        OwnerCount = $ownerCount
        Sids       = [string[]]$sids.ToArray()
    }
}

function ConvertTo-AccountName {
    <#
    .SYNOPSIS
        Returns DOMAIN\name for a SID, or the SID itself when it can't be translated.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [string] $Sid)
    try {
        $identity = New-Object -TypeName System.Security.Principal.SecurityIdentifier -ArgumentList $Sid
        return $identity.Translate([System.Security.Principal.NTAccount]).Value
    }
    catch {
        return $Sid
    }
}

function Assert-SessionUser {
    <#
    .SYNOPSIS
        Throws when this elevated run belongs to another account than the one signed in to this session, or when that can't be checked.
    .DESCRIPTION
        With over-the-shoulder elevation a standard user approves the administrator prompt
        with another account, and the run would set up WSL, .wslconfig and the resume task
        for that account instead. The run's account is compared with the user Windows
        records for this session (Get-SessionSignedInSid). When that can't be read, or the
        session has no user, the owners of this session's desktop shells are compared
        instead: every shell's owner must be readable, and all must be the same account.
        The run is let through without a comparison only when Windows confirmed that the
        session has no user and no desktop shell was found (a CI runner or a service).
        A failed lookup with no desktop shell, a shell whose owner can't be read, shells of
        more than one account, or shells that can't be listed stop the run: the check fails closed.
    #>
    [CmdletBinding()]
    param()
    # The caller adds whether anything was changed (a resumed run removes its task here too).
    $nextStep = 'Sign in to Windows with the account you want WSL for (it must be an administrator), then run Install-WslPython.cmd again.'
    $unverified = "so the setup can't rule out that the administrator prompt was approved with another account. "
    $current = Get-CurrentUserSid
    $signedIn = ''
    $lookupError = ''
    try {
        $signedIn = [string](Get-SessionSignedInSid)
    }
    catch {
        $lookupError = $_.Exception.Message
        if ($lookupError -eq '') { $lookupError = 'unknown error' }
        Write-Verbose -Message "Could not read the session's user, so the desktop shells are checked instead: $lookupError"
    }
    $candidates = [string[]]@()
    if ($lookupError -eq '' -and $signedIn -ne '') {
        $candidates = [string[]]@($signedIn)
    }
    else {
        try {
            $shells = Get-SessionShellOwner
        }
        catch {
            throw ("Could not tell who is signed in to this desktop ($($_.Exception.Message)), " + $unverified + $nextStep)
        }
        if ($shells.ShellCount -eq 0) {
            if ($lookupError -ne '') {
                # A signed-in session can run without explorer.exe, so no shell proves nothing here.
                throw ("Could not read who is signed in to this session ($lookupError), and found no desktop shell to compare with instead, " + $unverified + $nextStep)
            }
            Write-Verbose -Message 'Windows reports no user for this session, and it has no desktop shell, so there is nobody to compare with.'
            return
        }
        if ($shells.OwnerCount -ne $shells.ShellCount) {
            $unread = $shells.ShellCount - $shells.OwnerCount
            $which = 'them'
            if ($shells.OwnerCount -gt 0) { $which = '{0} of them' -f $unread }
            throw (("Found {0} desktop shell(s) in this session but could not read who owns {1}, " -f $shells.ShellCount, $which) + $unverified + $nextStep)
        }
        if ($shells.Sids.Count -ne 1) {
            $owners = @($shells.Sids | ForEach-Object -Process { ConvertTo-AccountName -Sid $_ }) -join ', '
            throw ("Found desktop shells of more than one account in this session ($owners) and can't tell which of them is signed in, " + $unverified + $nextStep)
        }
        $candidates = [string[]]$shells.Sids
    }
    if ($candidates -contains $current) { return }
    $signedInNames = @($candidates | ForEach-Object -Process { ConvertTo-AccountName -Sid $_ }) -join ', '
    $elevated = ConvertTo-AccountName -Sid $current
    throw ("This window runs as $elevated, but $signedInNames is signed in to this desktop: the administrator prompt was approved with another account. " +
        "The setup would install WSL, change .wslconfig and register the resume task for $elevated, not for $signedInNames. " +
        $nextStep)
}

function Wait-ResumeWindow {
    <#
    .SYNOPSIS
        In a run started by the resume task (-FromTask), waits for Enter before the script exits, so its window can be read.
    .DESCRIPTION
        The resume task starts powershell.exe -NoExit -File, but exit ends that process
        anyway, and the window would close on success and on failure alike. A run started
        by hand, Install-WslPython.cmd -Resume included, doesn't wait: the launcher pauses itself.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [bool] $FromTask)
    if (-not $FromTask) { return }
    Write-Host ''
    try {
        $null = Read-Host -Prompt 'Press Enter to close this window'
    }
    catch {
        Write-Verbose -Message "Could not wait for Enter: $_"
    }
}

function Invoke-Setup {
    <#
    .SYNOPSIS
        Runs all the steps in order.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [pscustomobject] $Settings,
        [Parameter(Mandatory)] [bool] $IsResume
    )
    $total = 9
    Write-Step "[1/$total] WSL platform"
    # An existing distro is checked before anything changes: before wsl --update (which can close open
    # WSL windows) when WSL is ready, else right after WSL is installed. A new one right after step 4 installs it.
    # A distro that doesn't start before wsl --update is checked again after it, which may have fixed the start.
    $ansibleChecked = $false
    $platformReady = [bool](Test-WslPlatformReady)
    # Before WSL is ready no distro can be listed, so only Debian, which the setup installs itself, goes on then.
    $distroInstalled = $platformReady -and [bool](Test-DistroInstalled -Name $Settings.DistroName)
    Assert-NewDistroSupported -Settings $Settings -Installed $distroInstalled -PlatformReady $platformReady
    if ($distroInstalled) {
        $ansibleChecked = [bool](Assert-DistroAnsibleCore -Settings $Settings -DeferStartFailure)
    }
    $platformNeedsReboot = Install-WslPlatform -IsResume $IsResume -PlatformReady $platformReady
    if (-not $platformNeedsReboot -and -not $ansibleChecked -and (Test-DistroInstalled -Name $Settings.DistroName)) {
        $null = Assert-DistroAnsibleCore -Settings $Settings
        $ansibleChecked = $true
    }
    if ($platformNeedsReboot) {
        Write-Step "[2/$total] Resume after reboot"
        Register-ResumeTask
        Write-Host ''
        Write-StatusLine -Level INFO -Message 'Windows needs a reboot to finish installing WSL. The setup continues by itself after you sign in again.'
        if (-not $Settings.UseDefaults) {
            if (Read-YesNo -Prompt 'Reboot now?') {
                try {
                    # No -Force: Windows refuses while another user is signed in, and that is right.
                    Restart-Computer -ErrorAction Stop
                    return
                }
                catch {
                    Write-StatusLine -Level WARN -Message ('Windows did not restart ({0}). Restart Windows yourself; the setup carries on at your next sign-in (the resume task is registered).' -f $_.Exception.Message)
                    return
                }
            }
        }
        Write-StatusLine -Level INFO -Message 'Reboot when you are ready.'
        return
    }

    Write-Step "[2/$total] Dev Drive"
    if ($Settings.Option -eq 'B') {
        Initialize-DevDrive -Settings $Settings
    }
    else {
        Write-StatusLine -Level OK -Message 'Option A: no Dev Drive, skipped.'
    }

    Write-Step "[3/$total] .wslconfig"
    Update-WslConfigFile -Settings $Settings

    Write-Step "[4/$total] $($Settings.DistroName)"
    $distroIsNew = [bool](Install-Distro -Settings $Settings)
    if (-not $ansibleChecked) { $null = Assert-DistroAnsibleCore -Settings $Settings -InstalledByThisRun:$distroIsNew }

    Write-Step "[5/$total] Bootstrap packages (as root)"
    Install-BootstrapPackage -Settings $Settings

    Write-Step "[6/$total] Linux user"
    Initialize-LinuxUser -Settings $Settings

    Write-Step "[7/$total] Ansible playbook"
    Invoke-Playbook -Settings $Settings

    Write-Step "[8/$total] Default user"
    if (-not (Test-DefaultUser -Settings $Settings)) {
        throw ("{0} still doesn't start as '{1}', so the setup isn't finished. Apply the fix above, then run Install-WslPython.cmd again." -f $Settings.DistroName, $Settings.LinuxUser)
    }

    Write-Step "[9/$total] Finish"
    Unregister-ResumeTask
    Show-Done -Settings $Settings
}

if ($script:ImportOnly) {
    if ($MyInvocation.InvocationName -ne '.') {
        Write-Host 'WSLPY_TEST_IMPORT=1 is set: functions loaded, nothing ran. Remove that variable to run the setup.'
    }
    return
}

if (-not (Test-Administrator)) {
    Write-StatusLine -Level ERROR -Message 'Run this as administrator: double-click Install-WslPython.cmd (it asks for the rights), or use an elevated PowerShell.'
    # A resumed run that stops here never reaches the removal below, so the task would start it at every sign-in.
    $taskNote = Remove-ResumeTaskOnEarlyExit -Resume $Resume.IsPresent -DryRun $DryRun.IsPresent
    if ($taskNote -ne '') { Write-StatusLine -Level INFO -Message $taskNote }
    Wait-ResumeWindow -FromTask $FromTask.IsPresent
    exit 1
}

# Read-only, so a dry run makes it too: it refuses what the real run would refuse.
try {
    Assert-SessionUser
}
catch {
    $message = $_.Exception.Message
    $taskNote = Remove-ResumeTaskOnEarlyExit -Resume $Resume.IsPresent -DryRun $DryRun.IsPresent
    if ($taskNote -eq '') { $message += ' Nothing was changed.' }
    else { $message += ' Nothing else was changed. ' + $taskNote }
    Write-StatusLine -Level ERROR -Message $message
    Wait-ResumeWindow -FromTask $FromTask.IsPresent
    exit 1
}

$given = @{
    Option         = $Option
    DevDriveLetter = $DevDriveLetter
    WslRoot        = $WslRoot
    DistroName     = $DistroName
    LinuxUser      = $LinuxUser
    PythonVersions = $PythonVersions
    DefaultPython  = $DefaultPython
    GitUserName    = $GitUserName
    GitUserEmail   = $GitUserEmail
}
$bound = @{}
foreach ($key in $PSBoundParameters.Keys) { $bound[$key] = $true }

if ($DryRun) {
    # Parameters and defaults only: no saved choices, no prompts, and it stops before any change.
    try {
        $settings = Resolve-SetupSetting -Bound $bound -Given $given -Ask $false
        $null = Test-SetupSetting -Settings $settings
    }
    catch {
        Write-StatusLine -Level ERROR -Message $_.Exception.Message
        exit 1
    }
    Show-SetupSetting -Settings $settings
    Write-Host ('DRYRUN-SETTINGS ' + ($settings | ConvertTo-Json -Depth 4 -Compress))
    Write-StatusLine -Level INFO -Message 'Dry run: nothing was changed.'
    exit 0
}

$logPath = $null
$transcribing = $false
$previousEncoding = $null
$exitCode = 0
try {
    # First action of a resumed run: remove the task, so it never starts again at the next
    # sign-in, whatever fails below. A retry is a manual run, which offers the saved choices.
    if ($Resume) { Unregister-ResumeTask }
    try {
        $previousEncoding = [Console]::OutputEncoding
        [Console]::OutputEncoding = New-Object -TypeName System.Text.UTF8Encoding -ArgumentList $false
    }
    catch {
        Write-Verbose -Message "Could not set the console encoding to UTF-8: $_"
    }

    Write-Host 'WSL Python setup' -ForegroundColor Cyan
    Write-Step 'Work folder'
    # Locked before anything is read from it or written to it, the log included.
    Initialize-StateFolder
    $logPath = Join-Path -Path $script:StateDir -ChildPath ('setup-{0}.log' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    $null = Start-Transcript -LiteralPath $logPath
    $transcribing = $true
    Write-StatusLine -Level INFO -Message "Log: $logPath"
    Copy-SetupPayload

    $saved = $null
    if (Test-Path -LiteralPath $script:StatePath) {
        try {
            $saved = Read-SetupState
            $null = Test-SetupSetting -Settings $saved
        }
        catch {
            Write-StatusLine -Level WARN -Message "Ignoring the saved choices in ${script:StatePath}: $($_.Exception.Message)"
            $saved = $null
        }
    }

    if ($Resume) {
        if ($null -eq $saved) {
            throw "No valid saved choices in $script:StatePath. Run Install-WslPython.cmd without -Resume."
        }
        $settings = $saved
        Write-StatusLine -Level INFO -Message 'Resuming with the saved choices.'
        Show-SetupSetting -Settings $settings
    }
    else {
        if ($null -ne $saved) {
            Write-StatusLine -Level INFO -Message 'Using the choices saved by the last run as defaults.'
        }
        $settings = Resolve-SetupSetting -Bound $bound -Given $given -Ask (-not $UseDefaults) -Saved $saved
        $null = Test-SetupSetting -Settings $settings
        Show-SetupSetting -Settings $settings
        if (-not $UseDefaults) {
            Write-Host ''
            if (-not (Read-YesNo -Prompt 'Continue?')) {
                Write-StatusLine -Level INFO -Message 'Cancelled. No setup step ran.'
                return
            }
        }
        Save-SetupState -Settings $settings
    }

    Invoke-Setup -Settings $settings -IsResume $Resume.IsPresent
}
catch {
    $exitCode = 1
    Write-Host ''
    Write-StatusLine -Level ERROR -Message $_.Exception.Message
    if ($Resume) {
        Write-StatusLine -Level INFO -Message "The resumed setup stopped. Your choices stay saved in $script:StatePath; the resume task was removed, so nothing starts at the next sign-in."
        Write-StatusLine -Level INFO -Message 'To retry, fix the problem above, then run Install-WslPython.cmd -Resume, or run Install-WslPython.cmd again (it offers your saved choices as defaults).'
    }
    else {
        Write-StatusLine -Level INFO -Message 'Fix the problem above, then run Install-WslPython.cmd again: it offers your saved choices as defaults and skips finished steps.'
    }
    if ($null -ne $logPath) { Write-StatusLine -Level INFO -Message "Log: $logPath" }
}
finally {
    if ($null -ne $previousEncoding) {
        try {
            [Console]::OutputEncoding = $previousEncoding
        }
        catch {
            Write-Verbose -Message "Could not restore the console encoding: $_"
        }
    }
    if ($transcribing) { $null = Stop-Transcript }
}
Wait-ResumeWindow -FromTask $FromTask.IsPresent
exit $exitCode

#endregion
