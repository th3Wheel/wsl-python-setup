# Copilot instructions

This repo is a Windows setup script (`Install-WslPython.cmd` / `.ps1`) and an Ansible playbook. Follow [TESTING.md](../TESTING.md) for every test.

## Never on this PC

This PC is the owner's real Windows machine. Never run, or suggest running here:

- `Install-WslPython.cmd` or `Install-WslPython.ps1` in any form, `-DryRun` included.
- `tests\pester\Invoke-PesterSuite.ps1 -Tag WindowsIntegration`, or any `Integration.*.Tests.ps1` file.
- Anything that changes ACLs (`icacls`, `Set-Acl`, `takeown`), scheduled tasks, WSL (`wsl.exe`, `wsl --install`, `wsl --unregister`), Windows features, or that reboots.
- Anything in an elevated (administrator) terminal.
- `tests/ansible/run-in-container.sh` without `--docker`.
- `Set-ExecutionPolicy` at any scope. Where a script won't run under the policy, use `powershell.exe -NoProfile -ExecutionPolicy Bypass -File ...` as TESTING.md shows; that applies to that one process only.
- Editing the registry (`reg.exe`, `Set-ItemProperty`/`New-ItemProperty` on `HKLM:` or `HKCU:`, `regedit`).
- Changing any machine or user setting (environment variables saved with `setx` or `[Environment]::SetEnvironmentVariable` at User or Machine scope, Windows Defender exclusions, policies, services, firewall) to make a test pass.

Those run only on the GitHub Actions runner (push the branch or open a PR) or on the throwaway VM in [docs/vm-test-checklist.md](../docs/vm-test-checklist.md). Don't bypass the guards in `TestHelpers.ps1` or `Invoke-PesterSuite.ps1`. If a step seems to need any of the above, stop and ask.

## Allowed here

Only the commands in TESTING.md, "Run the safe checks on your PC": the parse check, PSScriptAnalyzer, Pester `-Tag Unit`, the container test with `--docker` if Docker already works, and the `uvx` linters (ansible-lint, shellcheck, actionlint) from Linux or WSL if uv is already installed. Don't install software, modules or tools system-wide.

## Code

- PowerShell must work on Windows PowerShell 5.1 and PowerShell 7: `Set-StrictMode -Version Latest`, `[CmdletBinding()]` on every function, approved verbs, no PSScriptAnalyzer `Error` or `Warning` with `PSScriptAnalyzerSettings.psd1`.
- New behaviour gets a Pester test: `Unit` for logic (mock side effects, write only to `TestDrive`), `WindowsIntegration` for real ACLs or tasks (under `RUNNER_TEMP` only, cleaned up in `AfterAll`).
- Bash: `set -euo pipefail`, shellcheck-clean.
- Python: uv for environments and dependencies, ruff for lint and format, ty for type checks. No pip, venv or poetry commands.
  - One CI-only exception: `.github/workflows/ci.yml` installs uv itself with `pip install --require-hashes -r .github/requirements/uv.txt` in a throwaway venv, so uv comes from PyPI checked against pinned hashes. Don't copy that anywhere else.
- No secrets, real host names, MAC addresses, personal names or emails in code, tests or docs; use placeholders such as `tester` and `example.invalid`.

## Commits

Conventional Commits (`feat:`, `fix:`, `refactor:`, `test:`, `ci:`, `docs:`, `chore:`), one logical change per commit.
