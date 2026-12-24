# WSL Python bootstrap

One command that does what the WSL Python setup guide walks through by hand: WSL 2, Debian, uv, ruff, ty and Python, ready for VS Code.

## What it does

- Installs or updates WSL 2 (with no Ubuntu), and sets the GUI layer off in `%UserProfile%\.wslconfig` without touching your other settings.
- Option B: keeps Debian's disk, swap file and crash dumps on your Dev Drive (under `-WslRoot`, `D:\WSL` by default). That folder is locked so only you, SYSTEM and Administrators can open it. If it already exists, the script first checks everything in it without following links: a junction or symbolic link anywhere inside, or anything owned by another user, stops the setup with the path to move or delete. Otherwise it locks the folder, makes everything inside inherit that, and prints a `WARN` line. Every run checks the entries inside again, also when the folder is already locked, so a run that stopped halfway through is finished by the next one. The folders between the drive root and `-WslRoot` (none for `D:\WSL`) must be real folders, not junctions or symbolic links, that only you, SYSTEM, Administrators and TrustedInstaller can change; otherwise the setup stops before it changes anything and names the folder. Missing ones are created locked like `-WslRoot`, each with an `INFO` line, and listed in `created-folders.txt` in the work folder so you can undo them (see [Clean up](#clean-up)).
- Installs Debian and creates your Linux user (you type its password yourself; the script never sees it).
- Runs an Ansible playbook inside Debian, with the `ansible-playbook` that apt installed (`/usr/bin/ansible-playbook`, never another copy earlier on `PATH`): package upgrade and base packages, `~/code`, uv (through pipx), ruff and ty, Python 3.14 and 3.15, `~/.local/bin` first on `PATH`, bash completion, and your git name and email if you give them. If `~/.local/bin` already holds a `python` or `python3` that uv didn't make, uv won't replace it: the playbook stops, names the file to move aside, and never deletes it.
- Makes your user Debian's default user, so `wsl -d Debian` no longer opens as root.

```mermaid
flowchart TD
  A["Install-WslPython.cmd<br/>(asks for admin rights)"] --> B["Install-WslPython.ps1<br/>locked work folder in Program Files, your choices"]
  B --> C{"WSL 2 ready?"}
  C -->|"No"| D["wsl --install --no-distribution<br/>+ resume task"]
  D --> E["Reboot, then sign in"]
  E -->|"resumes by itself"| B
  C -->|"Yes"| F[".wslconfig<br/>(+ Dev Drive folders for Option B)"]
  F --> G["Debian installed<br/>+ your Linux user"]
  G --> H["Ansible playbook as root<br/>(locked copy of ansible/wsl-python.yml)"]
  H --> I["Done: open a new terminal,<br/>cd ~/code"]
```

## Before you start

- Windows 11, signed in with an account that can run things as administrator. Sign in as the account you want WSL for: if a standard user's admin prompt is approved with another administrator's account, the setup stops before it changes anything, because WSL, `.wslconfig` and the resume task would belong to that other account. It compares the elevated account with the user Windows records for the same session, and, if that can't be read, with the owner of the desktop (`explorer.exe`), where every desktop shell must have an owner it can read and all must be the same account. If neither can be read, it stops too, rather than guess. Only a session that Windows confirms has no user, and that has no desktop either, such as a CI runner, has nobody to compare with, and there the check lets the run through.
- Debian 13 (trixie), or no Debian yet (the setup installs the current one). The playbook needs ansible-core 2.16 or later, and Debian 12 (bookworm) only offers 2.14, so on an existing distro the setup asks apt which ansible-core it would install before it changes anything, and stops with the fix if that is too old. On a distro other than Debian it also stops when apt can't tell (no package lists yet): run `sudo apt update` in it first if it does offer 2.16 or later. If the setup installed that distro itself in the same run, the message gives the command that undoes it, `wsl --unregister <DistroName>` (it deletes that distro and every file in it). A distro that doesn't start is checked again after `wsl --update`, and the setup stops with the exit code if it still doesn't start. The setup only installs Debian: in its first step, before it changes WSL, `.wslconfig` or the Dev Drive, it refuses any other `-DistroName` that isn't installed yet (or, before WSL 2 is ready, any other name at all, since it can't list the installed distros then).
- For Option B: a Dev Drive that already exists. Create it as in step 1.2 of the guide; the script won't make one.
- Internet access (Debian packages, PyPI and the uv Python downloads on GitHub).
- A distro you trust. UAC isn't a security boundary: the setup runs commands inside your own distro as root, so only run it on a distro you trust.

## Run it

Double-click `Install-WslPython.cmd`. It asks for admin rights, then asks a few questions. Press Enter to take the value in brackets; for the git questions, type `-` to clear a saved value. It shows a summary and asks `Continue? [Y/n]` before it changes anything.

- **Option A**: no Dev Drive. Debian goes in WSL's default place on `C:`.
- **Option B**: Dev Drive. Debian goes in `<WslRoot>\<DistroName>`; the swap file and crash dumps go under `<WslRoot>` too.

For an unattended run, use an elevated PowerShell in this folder (or pass the same arguments to the `.cmd`):

```powershell
.\Install-WslPython.ps1 -Option B -DevDriveLetter D -UseDefaults
```

| Parameter | Default | Meaning |
| --- | --- | --- |
| `-Option A\|B` | last run's choice, else asked (A with `-UseDefaults`) | A = no Dev Drive, B = Dev Drive |
| `-DevDriveLetter` | `D` | Dev Drive letter (Option B only) |
| `-WslRoot` | `<Letter>:\WSL` | Folder for WSL files (Option B only), on the Dev Drive and not its root; Debian goes in `<WslRoot>\<DistroName>`; no `%`, because the [Clean up](#clean-up) commands are for Command Prompt, which expands `%NAME%` even inside quotes |
| `-DistroName` | `Debian` | WSL distro to install (Debian only) or reuse |
| `-LinuxUser` | the distro's existing UID 1000 user, else your Windows user name, lowercased | Linux user to create or reuse (lower case only) |
| `-PythonVersions` | `3.14`, `3.15` | Python versions uv installs; `3.14,3.15` works from the `.cmd` too |
| `-DefaultPython` | `3.14` | Version behind `python` and `python3`; must be one of `-PythonVersions` |
| `-GitUserName` | empty (skip) | `git config --global user.name`; no `{ } %` |
| `-GitUserEmail` | empty (skip) | `git config --global user.email`; no `{ } %` |
| `-UseDefaults` | off | Don't ask; use your parameters, then last run's choices, then the defaults |
| `-Resume` | off | Carry on with the saved choices (the reboot task uses it) |
| `-FromTask` | off | Set by the reboot task only: the window waits for Enter before it closes (the `.cmd` pauses by itself) |
| `-DryRun` | off | Print the settings from your parameters and the defaults, then stop before changing anything (CI uses it; see [TESTING.md](TESTING.md)) |

Every run saves your choices; the next run offers them as its defaults (parameters you pass still win).

`-UseDefaults` still stops for your new Linux password (typed straight into `passwd`). If Debian only registers on its first launch, the script stops and tells you to open Debian once from the Start menu, create your user, then run it again.

### Arguments with special characters

`Install-WslPython.cmd` hands its arguments to `cmd.exe` more than once (once when you start it, again in the administrator window), so:

- Put every argument that holds a space or any of `& | < > ^ ( ) !` in double quotes, for example `Install-WslPython.cmd -GitUserName "Alice & Bob!"`. Unquoted, `cmd.exe` takes `&`, `|`, `<` and `>` as commands or redirections and `^` as an escape before the script sees them.
- Avoid `%` in arguments and in the path of the folder you run it from. On the way to the administrator window `cmd.exe` replaces `%NAME%` with the value of the environment variable `NAME`, quoted or not, and there is no way to escape that on its command line. The launcher refuses to ask for administrator rights from a folder whose path holds a `%`: move or rename the folder. If an argument really needs a `%` (git names and emails can't hold one anyway), run `Install-WslPython.ps1` from an elevated PowerShell instead.

## The reboot

A machine without WSL 2 needs one reboot. The script installs WSL, registers a scheduled task named `WslPythonSetup-Resume`, and asks `Reboot now? [Y/n]`. With `-UseDefaults` it never reboots for you: it tells you to reboot when it suits you.

After the reboot, sign in. A PowerShell window opens by itself and carries on with the same choices (also on battery, with no time limit). The task removes itself as the very first thing it does, so it runs only once; if the resumed run already stops at the administrator or account check, before that, it removes the task there (or prints a `WARN` line with the command to remove it yourself). When the resumed run ends, its window waits for Enter, so you can read the result (or the error) first. If Windows won't restart when you answer yes (for example, because another user is signed in), restart it yourself: the task stays registered and the setup carries on at your next sign-in. If the resumed run stops, it says why; fix that, then run `Install-WslPython.cmd -Resume`, or run `Install-WslPython.cmd` again. If WSL still needs a reboot after the reboot, it stops with an error instead of rebooting in a loop.

## Run it again

Safe at any time. Each step checks first and skips what's already done: WSL already installed, folders already there, `.wslconfig` already set, Debian already registered, your user already there (if an earlier run stopped before its password was set, it asks for the password again), packages and tools already installed. The playbook then reports `changed=0`.

Three steps can close open WSL windows, and each prints a `WARN` line first: `wsl --update` may close open distros, changing `.wslconfig` shuts WSL down, and Debian is restarted if it doesn't already start as your user.

It doesn't upgrade tools that are already installed. For that, inside Debian: `pipx upgrade uv` and `uv tool upgrade --all`.

## Run only the Linux part

Inside Debian, from this folder (Windows drives are under `/mnt`, for example `/mnt/c/Users/<you>/Downloads/bootstrap`):

```bash
sudo apt install -y ansible-core
cd ansible
cp vars.example.yml ~/wsl-python-vars.yml   # set target_user, and git name/email if you want
sudo ANSIBLE_PIPELINING=1 /usr/bin/ansible-playbook wsl-python.yml -e @"$HOME/wsl-python-vars.yml"
```

The vars file is YAML. Keep the `!unsafe` tags on the git values: they stop Ansible from treating the text as a template, and they are the real protection. The playbook's check for `{ }` in the git values runs after Ansible has already read them, so it can't stop a template in an untagged value; it only catches stray braces. Or skip the file and pass only your user name:

```bash
sudo /usr/bin/ansible-playbook wsl-python.yml -e target_user="$USER"
```

The playbook checks for ansible-core 2.16 or later (Debian 12's 2.14 is too old) and only uses its built-in modules. It also checks that `python_versions` and `python_default` are in X.Y form, such as `3.14` (uv installs the newest patch release; `3.14.2` is refused before anything changes), and written in quotes, as in `vars.example.yml` (`'3.14'`, or `"3.14"` in JSON with `-e`): YAML reads an unquoted `3.14` as a number and `3.10` as `3.1`, so the playbook refuses them before anything changes.

## Logs and saved files

Everything lives in `%ProgramFiles%\WslPythonSetup` (usually `C:\Program Files\WslPythonSetup`), which only SYSTEM and Administrators can open (use an elevated window to read it). Program Files is used because other users can't create anything there, so nobody can plant the folder or swap it for a link beforehand. Every folder in it is created with these permissions in the same step. If `WslPythonSetup` (or a folder inside it) already existed with looser permissions, or was a link, the script doesn't open or delete it: it renames it aside to `<name>.untrusted-<timestamp>`, prints a `WARN` line with that path, and starts a fresh folder.

- `setup-<timestamp>.log`: a log of every run.
- `state.json`: your saved choices. `vars.yml`: the Ansible vars file (git values tagged `!unsafe`).
- `payload\`: a copy of the script and playbook, refreshed on every run. The resume task and Ansible use this copy, never your Downloads folder.
- `created-folders.txt`: Option B only, the folders the setup created on the way to `-WslRoot` and `-WslRoot` itself, one line each (time, a tab, the folder). See [Clean up](#clean-up).

## Clean up

When you're done, first look at what is there, from an elevated PowerShell (Option B: also read `created-folders.txt`, see below, before you delete the work folder):

```powershell
Get-ChildItem "$env:ProgramFiles\WslPythonSetup"                  # logs, saved choices, script copy, and any folder moved aside inside it
Get-Item "$env:ProgramFiles\WslPythonSetup.untrusted-*"           # folders moved aside (see WARN lines), if any
Get-ChildItem "$env:USERPROFILE\.wslconfig.bak-*"                # old .wslconfig backups; delete the ones you don't need
```

Delete the work folder and each folder moved aside from an elevated cmd, not with `Remove-Item -Recurse`. A folder moved aside, such as `payload.untrusted-<timestamp>` inside the work folder, can hold a junction, and Windows PowerShell 5.1 can follow it and delete what it points to; `rmdir /s` removes the junction itself and never what it points to:

```bat
rmdir /s /q "%ProgramFiles%\WslPythonSetup"
rmdir /s /q "<path>"
```

`<path>` is the full path from the `WARN` line, for example `C:\Program Files\WslPythonSetup.untrusted-20261130105554`.

### Folders created on the way to WslRoot (Option B)

If `-WslRoot` was below folders that didn't exist yet (for example `D:\Dev\WSL` without `D:\Dev`), the setup created them with the same lock as `-WslRoot`: inheritance off, and only you, SYSTEM and Administrators can open them. Each got an `INFO` line, and `created-folders.txt` in the work folder lists them together with `-WslRoot` itself if the setup created it. Read that file before you delete the work folder (elevated PowerShell):

```powershell
Get-Content "$env:ProgramFiles\WslPythonSetup\created-folders.txt"
```

Then, from an elevated Command Prompt, for each folder on the way to `-WslRoot` (not `-WslRoot` itself), deepest first:

- If you removed WSL's files and the folder is empty, delete it. `rmdir` without `/s` only deletes an empty folder:

  ```bat
  rmdir "D:\Dev"
  ```

- To keep the folder but give it back the permissions of the folder above it, first remove `-WslRoot` (the four steps below), then turn inheritance back on and drop the entries the setup set:

  ```bat
  icacls "D:\Dev" /inheritance:e
  icacls "D:\Dev" /reset
  ```

  Don't do this while `-WslRoot` is still there: keep the lock. `-WslRoot`'s own lock doesn't help then: on a drive with default permissions, the reopened folder gives Authenticated Users Modify, which includes renaming it, so another account could rename it while WSL is stopped and put a different folder, with a different disk image, at the `-WslRoot` path.

`-WslRoot` itself holds Debian's disk, swap file and crash dumps. Remove it in this order, from an elevated Command Prompt:

1. `wsl --unregister <DistroName>`, which deletes Debian and everything in it.
2. Remove the `swapFile` and `crashDumpFolder` lines that point into `-WslRoot` from `%USERPROFILE%\.wslconfig`, so WSL doesn't write there again.
3. `wsl --shutdown`, so WSL lets go of the swap file and reads the changed `.wslconfig` when it next starts.
4. `rmdir /s /q "<WslRoot>"`.

Only then run the two `icacls` commands above (`/inheritance:e`, then `/reset`) on a folder on the way that you keep.

If the setup stopped because a folder on the way could be changed by other accounts, its `ERROR` line names the folder and gives the `icacls` command that locks it like `-WslRoot`. Keep that lock while `-WslRoot` exists; the two commands above undo it, and the same order applies: `wsl --unregister <DistroName>`, then remove the `swapFile` and `crashDumpFolder` lines from `.wslconfig`, then `wsl --shutdown`, then `rmdir /s /q "<WslRoot>"`, and only then the two `icacls` commands. Using a folder directly on the drive, such as `D:\WSL`, avoids the question.

## Testing

> [!WARNING]
> Don't run the setup on a real PC until CI is green and the [VM checklist](docs/vm-test-checklist.md) has passed on a throwaway VM.

[TESTING.md](TESTING.md) explains what is tested where: static checks and Pester unit tests (safe on any PC), Windows integration tests and a Debian container run of the playbook (GitHub Actions only), and the real WSL install, reboot and resume (the VM checklist). It also lists the exact commands that are safe to run on your own PC.

## What it doesn't do

- VS Code and its extensions on Windows: guide section 4.
- Per-project ruff and ty pins (`uv add --dev ruff "ty==..."`): guide section 3.1.
- Moving a distro you already have: it keeps it where it is and prints the `wsl --manage <DistroName> --move <path>` command from guide step 1.4.

Next step when it's done: open a **new** terminal (so PATH and completion load), then `cd ~/code` and follow guide section 3.1, then `code .`.
