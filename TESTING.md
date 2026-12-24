# Testing

How Install-WslPython is tested, what each layer proves, and which commands are safe on your own PC.

> [!WARNING]
> Don't run `Install-WslPython.cmd` or `Install-WslPython.ps1` on your real PC until CI is green **and** the [VM checklist](docs/vm-test-checklist.md) has passed on a throwaway VM. The setup installs WSL, changes folder permissions, registers a scheduled task and can reboot.

## The layers

```mermaid
flowchart TD
  S["Static checks<br/>ParseFile, PSScriptAnalyzer,<br/>ansible-lint, shellcheck, actionlint"]
  U["Pester Unit<br/>pure functions, TestDrive only"]
  W["Pester WindowsIntegration<br/>ACLs, scheduled task, .cmd launcher<br/>(GitHub Windows runner)"]
  D["Playbook in a Debian container<br/>two runs, tools, PATH, template check<br/>(debian:trixie, pinned by digest)"]
  V["VM checklist<br/>real WSL install, reboot, resume<br/>(throwaway Windows 11 VM)"]
  P["Your PC"]
  S --> U --> W --> V
  S --> D --> V
  V --> P
  classDef local fill:#1f3d2b,stroke:#5fbf7f,color:#e8f5ec
  classDef ci fill:#1f2f4d,stroke:#6f9fe8,color:#e8eef9
  classDef vm fill:#4d3a1f,stroke:#e8b46f,color:#f9f1e8
  class S,U local
  class W,D ci
  class V vm
```

Green: safe on your PC. Blue: CI only (or a throwaway container). Amber: a throwaway VM only.

| Layer | Proves | Can't prove |
| --- | --- | --- |
| Static checks | Every `.ps1` and `.psd1` parses on Windows PowerShell 5.1 and PowerShell 7 (`Test-PowerShellSyntax.ps1`, run in both Pester legs); no PSScriptAnalyzer `Error`/`Warning` with the repo settings; the playbook passes `ansible-lint --profile production`; shellcheck passes on every tracked `.sh` file; actionlint passes on `.github/workflows`, with the same shellcheck on its `run:` blocks | Anything about behaviour |
| Pester `Unit` | Settings validation (user, versions, git name/email, `WslRoot` (no `%`, also in the interactive question's pattern), `WslRoot` on another drive than the Dev Drive, drive roots, links and open folders on the way to `WslRoot` (attributes and permissions mocked) and the order in which missing parents are created (a folder on the way that turns up meanwhile is checked again for a link, a file or other accounts, never trusted), each with an `INFO` line and a note in `created-folders.txt`, the `icacls` commands in the refusal of an open parent, drive-relative paths such as `Z:` or `Z:foo` refused before any filesystem call, trailing line breaks), command-line quoting (round-tripped through the real Windows parser on Windows), `.wslconfig` merging (no `distributionInstallPath`, and `wsl --shutdown` after every change, also with no distro running, with a `WARN` line when the running distros can't be listed), the YAML vars file byte for byte (`!unsafe`, apostrophes), the playbook run with apt's `/usr/bin/ansible-playbook` rather than whichever comes first on `PATH`, Python version parsing, the ansible-core check that turns Debian 12 away before any change, a `-DistroName` other than Debian that isn't installed (or any such name before WSL 2 is ready, with the `wsl --update` hint for one that an old WSL can't list) refused before the WSL platform step, the Dev Drive or `.wslconfig`, any distro other than Debian whose apt names no ansible-core version (with the `wsl --unregister` command that undoes it when this run installed it), and a distro that doesn't start, checked again after the WSL platform step and then refused with its exit code (apt and `/etc/os-release` output mocked, and the step order of `Invoke-Setup`), saved-state checks (tampered `state.json` rejected), the resume task removed when a resumed run stops at the administrator or account check (never in a dry run, with a `WARN` line and the command to remove it by hand if that fails or no task is found, since a window without administrator rights may not see it), settings precedence (parameter > saved > default > prompt), the interactive `WslRoot` question asking again for a path on another drive than the Dev Drive, the over-the-shoulder check (elevated account vs. the session's user, then the desktop owner; on that fallback every shell's owner must be readable and all the same account; it refuses when the shells can't be listed, and passes without a comparison only when the session lookup confirmed no user and no shell was found, never after a failed lookup; all lookups mocked), and that the `.cmd` launcher calls `fltmc` and `powershell.exe` only by their full `%SystemRoot%\System32` paths (read as text) | Real ACLs, tasks or WSL: every side effect is mocked or redirected to Pester's `TestDrive` |
| Pester `WindowsIntegration` | On a real Windows runner, with Windows PowerShell 5.1 and PowerShell 7: locked folders get only SYSTEM and Administrators with inheritance off and the right owner; a loose, foreign-owned or junction folder is renamed aside, not trusted; `Protect-WslRoot` locks a clean folder and creates missing parents locked, finishes the reset inside a folder an interrupted run already locked, refuses a junction inside or a foreign owner and changes no permission then, and refuses a junction on the way to `WslRoot` or a parent that Users can change, before it creates anything; on a `subst` drive with nothing mocked, it creates `WslRoot` below a parent made by `New-LockedDirectory`, creates and notes a missing parent, the README's undo (`icacls /inheritance:e`, then `/reset`) gives that parent inherited permissions back without touching `WslRoot`, and the `icacls` command in the refusal of an open parent lets the setup through; the resume task is registered with the right action (`-Resume -FromTask`), trigger, run level and settings, and removed; the session API call (WTSQuerySessionInformation through Add-Type) works and reports nobody or the job account, and the over-the-shoulder check lets the elevated job through (no desktop in its session, or one it owns); the `.cmd` launcher passes `-PythonVersions 3.14,3.15`, a quoted argument holding `&` and `!`, and its `--wslpy-elevated` marker through intact, and the elevation command it builds (taken from the `.cmd`, with only `-Verb RunAs` swapped for waiting on the window) runs a copy from a folder named `x (1)` through `cmd.exe /d /v:off /s /c` with `"Alice & Bob!"` intact | WSL itself: GitHub's Windows runners have no WSL 2, so nothing installs WSL, Debian, or reboots |
| Debian container | The playbook, run as root against localhost exactly as the script runs it: run 1 changes things, run 2 reports `changed=0`; `uv`, `uvx`, `ruff`, `ty`, `python3.14`, `python3.15` exist and run; `~/.local/bin` is first on `PATH` in a non-login shell and `python3` is 3.14; a `python3` planted in `~/.local/bin` (one uv didn't make) stops a run at the version check, which names it, and is left as it was; git identity with an apostrophe and a literal `$HOME` (stored as typed, so run 2 still reports `changed=0`); `/etc/wsl.conf` default user; a `{{ 7*7 }}` git name is rejected, tagged `!unsafe` or not; a Python version not in X.Y form (`3.14.2` as `python_default` or in `python_versions`) or not quoted (the number `3.14`, as `python_default` and in the list, or one number in the list) stops a run at the variable check, before any change | WSL specifics: `/mnt/c`, systemd, `wsl.conf` taking effect, the Windows side |
| VM checklist | The whole thing end to end: WSL install, reboot, automatic resume, your password prompt, Option B on a Dev Drive, a second run changing nothing | Your PC's own quirks (other distros, antivirus, policies). That's why the VM is the last gate, not your PC |

### Two switches the tests rely on

- **Import mode.** Dot-sourcing the script (`. .\Install-WslPython.ps1`) or setting `WSLPY_TEST_IMPORT=1` defines the functions and constants and returns before anything runs. It doesn't need admin rights and changes nothing, not even `WSL_UTF8` or `PSModulePath`. Every Pester file loads the script this way.
- **`-DryRun`.** Resolves and validates the settings from your parameters and the defaults (it doesn't read saved choices), prints them plus a `DRYRUN-SETTINGS {json}` line, and stops before any change. It still needs an elevated window (the admin check comes first), so the launcher test only runs it on the CI runner, where the job is already elevated.

### Known gap: untagged templates and older Ansible

The container test also checks that an **untagged** `git_user_name: '{{ 7*7 }}'` is stopped by the playbook's assert. That holds with ansible-core 2.19 or later. Older versions render the template before the assert sees it, and the check fails with a message naming the version. Install-WslPython always writes the git values tagged `!unsafe` and refuses `{ } %` in them, so the setup itself isn't exposed; it only matters if you hand-write a vars file without the tags (see the README).

## What is safe where

| Command | Your PC | CI runner | Throwaway VM |
| --- | --- | --- | --- |
| `Test-PowerShellSyntax.ps1` (ParseFile check), PSScriptAnalyzer | Safe | Runs | Optional |
| Pester `-Tag Unit` | Safe | Runs | Optional |
| Container test `run-in-container.sh --docker` | Safe if you already have Docker (it only starts a container that is removed afterwards) | Runs (job container) | Optional |
| `ansible-lint` | Safe from Linux, WSL or a container (it doesn't run on Windows itself) | Runs | Optional |
| `shellcheck`, `actionlint` through `uvx` | Safe from Linux, WSL or a container (uvx keeps them in uv's cache, not system-wide) | Runs | Optional |
| Pester `-Tag WindowsIntegration` | **Never**: changes ACLs and registers a scheduled task | Runs | Allowed |
| `Install-WslPython.cmd -DryRun` | **Never** (needs admin rights; not worth the risk of a typo dropping `-DryRun`) | Runs (launcher test) | Allowed |
| `Install-WslPython.cmd` / `.ps1` for real | **Never** until CI and the VM checklist pass | Never (no WSL 2 there) | That's what the VM is for |

`Invoke-PesterSuite.ps1` refuses `-Tag WindowsIntegration` unless it runs on a GitHub-hosted Windows runner, and each integration test file skips itself elsewhere. Don't work around either guard.

## Run the safe checks on your PC

These need **PowerShell 7** (`pwsh`). If it isn't installed, install it yourself first; nothing below installs software for you. Run everything from the repo folder in a normal, **not elevated**, terminal.

1. Download the pinned test modules into a temporary folder (outside the repo, so the analyzer doesn't scan them; nothing is installed system-wide). It stops unless every `.ps1`, `.psd1`, `.psm1` and `.ps1xml` file directly in each module's version folder has a valid Authenticode signature from that module's expected publisher. Subfolders and DLLs aren't checked:

   ```powershell
   pwsh -NoProfile -File .\.github\scripts\Save-TestModule.ps1 -Path "$env:TEMP\wslpy-test-modules"
   ```

2. In the same `pwsh` window, use them for this session only:

   ```powershell
   $env:PSModulePath = "$env:TEMP\wslpy-test-modules;$env:PSModulePath"
   ```

3. Parse every `.ps1` and `.psd1` file, as CI does (it only reads files and exits 1 on any parse error):

   ```powershell
   .\.github\scripts\Test-PowerShellSyntax.ps1
   ```

   CI also runs it on Windows PowerShell 5.1. To do the same (`-ExecutionPolicy Bypass` applies to this one process only):

   ```powershell
   powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\.github\scripts\Test-PowerShellSyntax.ps1
   ```

4. PSScriptAnalyzer, as CI runs it (CI fails on any `Error` or `Warning`; `Information` is shown but doesn't fail):

   ```powershell
   Import-Module PSScriptAnalyzer -RequiredVersion 1.24.0
   Invoke-ScriptAnalyzer -Path . -Recurse -Settings .\PSScriptAnalyzerSettings.psd1
   ```

5. Pester unit tests only:

   ```powershell
   .\tests\pester\Invoke-PesterSuite.ps1 -Tag Unit
   ```

   To try them on Windows PowerShell 5.1 as well, run this from the same `pwsh` window as step 2 (still unelevated). `powershell.exe` inherits the modules folder from it, and `-ExecutionPolicy Bypass` applies to that one process only, so it works under the default `Restricted` policy without changing any setting:

   ```powershell
   powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\pester\Invoke-PesterSuite.ps1 -Tag Unit
   ```

   Never run `Set-ExecutionPolicy` for this, at any scope.

6. Optional, only if Docker already works on your PC (Docker Desktop, or Docker inside an existing WSL distro): the playbook in a throwaway Debian container. From bash (Git Bash or WSL) in the repo folder:

   ```bash
   bash tests/ansible/run-in-container.sh --docker
   ```

   It starts `debian:trixie`, pinned by the same digest as CI, with the repo mounted read-only and removes the container afterwards. From Git Bash, the script turns off MSYS path conversion for the `docker` call (`MSYS_NO_PATHCONV=1`, `MSYS2_ARG_CONV_EXCL='*'`) and mounts the repo by its `C:/...` path, so Git Bash's rewriting of `/src` and `/` can't break the arguments; from WSL it runs as is. Without Docker, leave this to CI. Never run the script without `--docker` outside a container: it refuses, because inside it installs packages and creates a user.

7. Optional, from Linux, WSL or a container with [uv](https://docs.astral.sh/uv/): the pinned ansible-lint CI uses.

   ```bash
   uvx --from 'ansible-lint==26.11.1' --with 'ansible-core==2.19.15' ansible-lint --offline --profile production ansible/
   ```

   `--offline` is ansible-lint's own flag, not uv's: it tells ansible-lint not to install a `requirements.yml` (this playbook has none) and not to refresh its schemas online. uvx still downloads ansible-lint and ansible-core on the first run.

8. Optional, same place: the pinned shellcheck and actionlint CI uses.

   ```bash
   git ls-files -z -- '*.sh' | xargs -0 uvx --from 'shellcheck-py==0.11.0.1' shellcheck
   uvx --from 'actionlint-py==1.7.12.25' --with 'shellcheck-py==0.11.0.1' actionlint
   ```

   `actionlint-py` is published only as a source package: uvx builds it, and its build step downloads the actionlint release from GitHub and checks it against a sha256 that the package carries.

## Run CI from VS Code

CI is [.github/workflows/ci.yml](.github/workflows/ci.yml). It runs on every pull request (to any branch, so stacked PRs are covered), on pushes to `main`, and on demand.

| Job | Runner | What it runs |
| --- | --- | --- |
| `PSScriptAnalyzer` | `windows-latest` | Repo settings; fails on `Error` or `Warning` and annotates the line |
| `Pester (Windows PowerShell 5.1)`, `Pester (PowerShell 7)` | `windows-latest` | `Test-PowerShellSyntax.ps1` in that PowerShell, then `-Tag Unit`, then `-Tag WindowsIntegration`; NUnit XML uploaded as artifacts |
| `Playbook on Debian trixie` | `debian:trixie` job container, pinned by digest | A check that the default image in `tests/ansible/run-in-container.sh` has the same digest, then that script |
| `ansible-lint (production profile)` | `ubuntu-latest` | ansible-lint 26.11.1 with ansible-core 2.19.15, through uv 0.13.9 (hash-checked; the one place pip is used: CI installs uv itself with `pip install --require-hashes -r .github/requirements/uv.txt` in a throwaway venv) |
| `shellcheck and actionlint` | `ubuntu-latest` | shellcheck 0.11.0 (`shellcheck-py==0.11.0.1`) on every tracked `.sh` file, then actionlint 1.7.12 (`actionlint-py==1.7.12.25`) on `.github/workflows` with that shellcheck, through the same uv |

To start it:

- **Push the branch** (Source Control view, or `git push -u origin <branch>`), then open a pull request. Every push to the PR runs CI again.
- **Or start it by hand** once `ci.yml` is on `main` (GitHub only offers manual runs for workflows on the default branch):

  ```bash
  gh workflow run ci.yml --ref <branch>
  gh run watch
  ```

To follow it, use the **GitHub Actions** extension's sidebar, the PR's Checks tab, or `gh run list --workflow ci.yml`.

## Read a failure

1. Find the red job: `gh run view <run-id>` lists them, `gh run view <run-id> --log-failed` prints only the failed steps.
2. By job:
   - **PSScriptAnalyzer**: each finding is an `::error` annotation with file, line and rule; the table above it lists everything, `Information` included.
   - **Pester**: the log is in Pester's detailed format, with `[-]` before each failed test and the `Because` text. The summary line reads `Unit on PowerShell 5.1.x: N passed, N failed, N skipped`. A suite where everything was skipped counts as a failure. For the full result files: `gh run download <run-id> -n pester-windows-powershell` (or `-n pester-powershell-7`) and open `unit.xml` / `windows-integration.xml`. The launcher test also logs the `.cmd` output it parsed.
   - **Playbook on Debian trixie**: `Using ansible-core x.y.z`, then one `PASS:` or `FAIL:` line per check. On a `FAIL`, the playbook log of that run is printed just above it.
   - **Parse check** (first step of each Pester job): one `::error` annotation per parse error with file, line and column; the last line counts the files.
   - **ansible-lint**: rule id, file and line per finding.
   - **shellcheck and actionlint**: shellcheck prints `SCxxxx` with file and line; actionlint prints `file:line:col: message [rule]`, and shellcheck findings inside a `run:` block show up there as `[shellcheck]`.
3. Fix it on the branch and push again. Don't "fix" a WindowsIntegration failure by running that tag on your PC.

## When something changes

- New pure function: add `Unit` tests; they must pass on both PowerShell versions.
- New side effect on Windows (ACL, task, registry, file outside `TestDrive`): mock it in `Unit` tests, and cover the real thing in a `WindowsIntegration` test that works only under `RUNNER_TEMP` and cleans up in `AfterAll`.
- Anything about WSL, reboots or resuming: add a step to the [VM checklist](docs/vm-test-checklist.md).
- Pinned versions (actions by commit SHA, the `debian:trixie` digest in `ci.yml` and `run-in-container.sh`, uv and its hashes in `.github/requirements/uv.txt`, Pester, PSScriptAnalyzer, ansible-lint, ansible-core) are bumped on purpose, in their own commit.
