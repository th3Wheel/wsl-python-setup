# VM test checklist

The last gate before your real PC. GitHub's Windows runners have no WSL 2, so this is the only place where the real install, the reboot and the automatic resume are tested. Run it on a **throwaway Windows 11 VM**, never on your PC.

Do it after CI is green on the branch you test. Tick each box; write down anything unexpected under it.

## 1. Build the VM (Proxmox)

On the Proxmox host (this changes the host's KVM settings, not any Windows machine):

- [ ] Nested virtualization is on: `cat /sys/module/kvm_intel/parameters/nested` (Intel) or `cat /sys/module/kvm_amd/parameters/nested` (AMD) prints `Y` or `1`. If not, add `options kvm-intel nested=Y` (or `options kvm-amd nested=1`) to a file in `/etc/modprobe.d/`, then reboot the host or reload the module with no VMs running.

Create the VM (placeholders: `<vmid>`; use a neutral VM name such as `wsl-test`):

- [ ] OS type **Microsoft Windows 11/2022/2025**, machine **q35**, BIOS **OVMF (UEFI)** with an EFI disk (pre-enrolled keys), and a **TPM v2.0** state disk.
- [ ] CPU type **host** (`qm set <vmid> --cpu host`), 4 cores, 8 GB RAM or more.
- [ ] Disk 1: 80 GB, VirtIO SCSI single. Network: VirtIO. Attach the virtio-win driver ISO for the installer.
- [ ] Disk 2: 64 GB (a Dev Drive needs at least 50 GB). Leave it empty for now.
- [ ] Install Windows 11. Setup normally insists on a Microsoft account; that's fine, it's only used to get through setup. On Windows 11 Pro, if your build still offers **Sign-in options**, then **Domain join instead**, you can create the local account `tester` right there and skip the next box.
- [ ] Create a **local** administrator account named exactly `tester` (Settings, Accounts, Other users, **Add account**, **I don't have this person's sign-in information**, **Add a user without a Microsoft account**; user name `tester`, any password). Then select `tester` under Other users, **Change account type**, **Administrator**, OK. Sign out and sign in as `tester`, and do everything below as `tester`: the default Linux user, the `C:\Users\tester\...` paths and the `<VM name>\tester` ACL entries all assume that Windows user name.
- [ ] As `tester`, install the VirtIO guest drivers and run Windows Update until nothing is left.
- [ ] Back on the Proxmox host, `qm config <vmid> | grep '^cpu'` shows `cpu: host` (if the line is missing or shows another type, run `qm set <vmid> --cpu host` with the VM shut down), and the `nested` check above still prints `Y` or `1`. Don't test this from inside Windows: in a Proxmox guest `systeminfo` always reports that a hypervisor was detected, and Task Manager's **Virtualization** field isn't reliable in a VM. The real proof is the resumed run in section 3.
- [ ] Create the Dev Drive on disk 2 (Settings, System, Storage, Advanced storage settings, Disks & volumes, Create Dev Drive). Note its letter. If `D:` is taken by the CD drive, use another letter and answer the Dev Drive question with it.
- [ ] Eject the ISOs, shut the VM down and take a snapshot named `clean` (include the TPM state).

## 2. Get the branch into the VM

- [ ] In the VM's browser, download the branch as a ZIP from GitHub (Code, Download ZIP), or use the PR's branch.
- [ ] Right-click the ZIP, Properties, tick **Unblock**, then extract it to `C:\Users\tester\Downloads\bootstrap`.

## 3. Option A (no Dev Drive)

Start from the `clean` snapshot.

- [ ] Double-click `Install-WslPython.cmd`, accept the UAC prompt.
- [ ] Answers: Option `A`, Enter for the defaults, git name `Tester O'Test`, git email `tester@example.invalid`.
- [ ] The summary shows exactly those choices, Python `3.14, 3.15`, default `3.14`, Linux user `tester`. Answer `Y` to `Continue?`.
- [ ] It installs WSL and asks `Reboot now? [Y/n]`. Before answering, in an **elevated** PowerShell: `Get-ScheduledTask -TaskName WslPythonSetup-Resume` lists the task. Answer `Y`.
- [ ] **Reboot and auto resume**: after signing in, a PowerShell window opens by itself and carries on without asking the questions again.
- [ ] **Resumed window stays open**: when the resumed run ends (the `Done` block), the window shows `Press Enter to close this window` and stays open until you press Enter. If it stops with an `ERROR` line instead, the window waits for Enter the same way.
- [ ] **Nested virtualization works**: the resumed run installs and starts Debian without error. The sign that nested virtualization isn't reaching the guest is that step failing with `0x80370102` (or a message to enable virtualization in the BIOS). `wsl --status` in a separate normal PowerShell window (leave the resumed run alone) is a quick first look, but it mostly reads settings and can show `Default Version: 2` even when WSL 2 can't start, so it isn't proof. On `0x80370102`: stop, check section 1 on the Proxmox host (CPU type `host`, `nested` = `Y`/`1`) and start again from `clean`.
- [ ] While it runs, `Get-ScheduledTask -TaskName WslPythonSetup-Resume -ErrorAction SilentlyContinue` (elevated) returns nothing: the task removed itself.
- [ ] **Password prompt**: `passwd` asks for the new Linux password twice. Typing doesn't echo; the script continues after it.
- [ ] **Top unknown, Program Files from WSL**: the playbook step reads its files from `C:\Program Files\WslPythonSetup` (only SYSTEM and Administrators may open it) through `/mnt/c`. Did it start, or did it fail with `Permission denied` / `could not be found`? Write down the exact error. To probe it by hand, in an elevated PowerShell:

  ```powershell
  wsl -d Debian -u root -- ls -l "/mnt/c/Program Files/WslPythonSetup/payload"
  ```

  and the same in a **normal** (not elevated) PowerShell, which should fail with `Permission denied`.
- [ ] **Playbook summary**: the `PLAY RECAP` line for `localhost` shows `failed=0` and `unreachable=0`, then an `OK` line `Playbook finished.` and the `Done` block.
- [ ] Open a **new** Windows Terminal tab for Debian (or `wsl -d Debian`) and check:

  ```bash
  whoami                     # tester
  python --version           # Python 3.14.x
  python3 --version          # Python 3.14.x
  python3.15 --version       # Python 3.15.x
  command -v python          # /home/tester/.local/bin/python
  uv --version; ruff --version; ty --version
  echo "${PATH%%:*}"         # /home/tester/.local/bin
  git config --global user.name   # Tester O'Test
  ls -d ~/code
  ```

- [ ] **Second run changes nothing**: run `Install-WslPython.cmd -UseDefaults`. No reboot question, no password prompt, each step says it's already done, and the `PLAY RECAP` shows `changed=0`.
- [ ] **Second run with Debian already open**: keep a normal (not elevated) Debian tab open and run `Install-WslPython.cmd -UseDefaults` again. Does the playbook still read its files from Program Files (see the top unknown above)? Write down what happened.
- [ ] Resume task gone: `Get-ScheduledTask -TaskName WslPythonSetup-Resume -ErrorAction SilentlyContinue` returns nothing.
- [ ] **Manual -Resume waits once**: run `Install-WslPython.cmd -Resume`. It resumes with the saved choices, changes nothing, and at the end shows only the launcher's `Press any key to continue . . .`, not `Press Enter to close this window` first (that wait is for the run the resume task starts, which passes `-FromTask`).
- [ ] **Logs** are where the README says: `C:\Program Files\WslPythonSetup\setup-<timestamp>.log`, one per run, including the resumed run (open them from an elevated window). `%UserProfile%\.wslconfig` has `[wsl2]` with `guiApplications=false`.
- [ ] Copy the logs out (see section 6), then roll back to `clean`.

## 4. Option B (Dev Drive)

Start from the `clean` snapshot. Below, `D:` stands for your Dev Drive letter.

- [ ] Run `Install-WslPython.cmd`, Option `B`, your Dev Drive letter, Enter for `WslRoot` (`D:\WSL`), same git answers as Option A.
- [ ] Everything from Option A again: reboot and resume, password prompt, the Program Files question, playbook summary, the checks in a new terminal, the second run with `changed=0`, task gone, logs.
- [ ] Debian's disk is on the Dev Drive: `D:\WSL\Debian\ext4.vhdx` exists, and `wsl --list --verbose` shows `Debian` with version `2`.
- [ ] `%UserProfile%\.wslconfig` has `swapFile=D:\\WSL\\swap.vhdx` and `crashDumpFolder=D:\\WSL\\crashes`, and no `distributionInstallPath`: the setup doesn't write that key, which would move every later distro (Debian goes to `D:\WSL\Debian` through `wsl --install --location`).
- [ ] **WslRoot ACL**, in an elevated PowerShell:

  ```powershell
  icacls D:\WSL
  icacls D:\WSL\Debian\ext4.vhdx
  (Get-Acl D:\WSL).Owner
  ```

  `D:\WSL` lists only `NT AUTHORITY\SYSTEM`, `BUILTIN\Administrators` and `<VM name>\tester`, none of them marked `(I)` (inheritance is off). `ext4.vhdx` lists only those three, each marked `(I)`. The owner is `<VM name>\tester`.
- [ ] Copy the logs out, then roll back to `clean`.

## 5. Failure drills

Each from the `clean` snapshot. The point is that the script stops with a clear `ERROR` line and leaves nothing half-broken.

- [ ] **No administrator rights**: signed in as `tester`, open a normal (**not elevated**) Command Prompt in `C:\Users\tester\Downloads\bootstrap` and run `Install-WslPython.cmd`. It prints `Asking for administrator rights...` and the UAC prompt appears (it must ask, not start elevated silently). Click **No**. The window prints `ERROR: Could not get administrator rights...` and waits for a key; nothing else runs. Do the same by double-clicking `Install-WslPython.cmd` in Explorer: UAC prompt, **No**, the same `ERROR`, nothing else.
- [ ] **Elevation from a folder with a parenthesis, with quoted arguments**: copy the extracted folder to `C:\Users\tester\Downloads\wsl-python-setup (1)`. In a normal (**not elevated**) Command Prompt in that folder, run `Install-WslPython.cmd -GitUserName "Jane Doe" -PythonVersions 3.14,3.15 -DryRun` and accept the UAC prompt. The elevated window shows the summary with Git user.name `Jane Doe` and Python `3.14, 3.15`, then `Dry run: nothing was changed.`, and waits for a key. Do the same with `Install-WslPython.cmd -GitUserName "Alice & Bob!" -DryRun`: the summary shows exactly `Alice & Bob!`. Then double-click `Install-WslPython.cmd` in that folder in Explorer and accept UAC: the questions start in the elevated window. Press Enter until `Continue? [Y/n]`, answer `n`, and it prints `Cancelled. No setup step ran.` Roll back to `clean` afterwards (that run created the work folder in Program Files).
- [ ] **Refused from a folder with a percent sign**: copy the extracted folder to `C:\Users\tester\Downloads\100% test`. In a normal (**not elevated**) Command Prompt in that folder, run `Install-WslPython.cmd -DryRun`. It prints `ERROR: The path of Install-WslPython.cmd contains a % sign...` and waits for a key; no UAC prompt appears. Delete that folder afterwards.
- [ ] **The .ps1 without administrator rights**: in a normal (**not elevated**) PowerShell in the same folder, run `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install-WslPython.ps1`. It prints the `ERROR` line `Run this as administrator: double-click Install-WslPython.cmd (it asks for the rights), or use an elevated PowerShell.`, and `$LASTEXITCODE` is `1`. No question is asked.
- [ ] **Nothing changed by those refusals**: `Test-Path "$env:ProgramFiles\WslPythonSetup"` and `Test-Path "$env:USERPROFILE\.wslconfig"` are both `False` (as on the `clean` snapshot), and in an elevated PowerShell `Get-ScheduledTask -TaskName WslPythonSetup-Resume -ErrorAction SilentlyContinue` returns nothing. Roll back to `clean` anyway before the next drill.
- [ ] **Over-the-shoulder prompt**: create a **standard** (not administrator) local user `standard` (same way as `tester`, but leave it a standard user) and sign in as `standard`. Get the branch again as in section 2, extracted to `C:\Users\standard\Downloads\bootstrap`, and double-click `Install-WslPython.cmd` there. Approve the UAC prompt with the `tester` account and its password. The elevated window prints an `ERROR` line saying it runs as `<VM name>\tester` while `<VM name>\standard` is signed in, and that nothing was changed; it waits for a key. Then, as `tester` in an elevated PowerShell: `Test-Path "$env:ProgramFiles\WslPythonSetup"` is `False`, `Get-ScheduledTask -TaskName WslPythonSetup-Resume -ErrorAction SilentlyContinue` returns nothing, and `C:\Users\tester\.wslconfig` does not exist. Roll back to `clean` before the next drill.
- [ ] **Cancel the password**: at the `passwd` prompt, type two different passwords. The script says `Try again` (a `WARN` line); mismatch three times and it stops with an `ERROR` line telling you to run `passwd` yourself. Run `Install-WslPython.cmd` again: a `WARN` line says the user has no usable password yet, it asks for the password again, then finishes. Note anything else it asked or redid.
- [ ] **Ctrl+C at the password**: roll back, run again, and press `Ctrl+C` at the `passwd` prompt. Write down what happens (does the window close, is there an `ERROR` line?), then run `Install-WslPython.cmd` again and check it recovers the same way.
- [ ] **Junction inside WslRoot** (Option B): before the first run, in an elevated cmd:

  ```bat
  mkdir D:\WSL\Debian
  mkdir C:\Users\tester\Documents\junction-target
  mklink /J D:\WSL\Debian\link C:\Users\tester\Documents\junction-target
  icacls D:\WSL > %USERPROFILE%\Desktop\acl-before.txt
  icacls C:\Users\tester\Documents\junction-target >> %USERPROFILE%\Desktop\acl-before.txt
  ```

  Run `Install-WslPython.cmd` with Option B. After the reboot and resume, step `[2/9] Dev Drive` stops with an `ERROR` naming `D:\WSL\Debian\link` as a link, before `.wslconfig` or Debian are touched. Run the two `icacls` lines again into `acl-after.txt` and compare: `fc %USERPROFILE%\Desktop\acl-before.txt %USERPROFILE%\Desktop\acl-after.txt` reports no differences. Then delete the junction with `rmdir D:\WSL\Debian\link` and run again: it should now go through.
- [ ] **Junction above WslRoot** (Option B): roll back, then in an elevated cmd:

  ```bat
  mkdir C:\Users\tester\Documents\parent-target
  mklink /J D:\parent C:\Users\tester\Documents\parent-target
  icacls C:\Users\tester\Documents\parent-target > %USERPROFILE%\Desktop\parent-before.txt
  ```

  Run `Install-WslPython.cmd` with Option B and `D:\parent\WSL` for `WslRoot`. Step `[2/9] Dev Drive` stops with an `ERROR` naming `D:\parent` as a link, before `.wslconfig` or Debian are touched. `C:\Users\tester\Documents\parent-target` has no `WSL` folder, and `icacls` into `parent-after.txt` plus `fc` shows no differences. Then `rmdir D:\parent` (removes only the junction) and `mkdir D:\parent`, then run again with the same `WslRoot` and write down what it says. With the drive root's default permissions (Authenticated Users may change new folders), it stops with an `ERROR` naming `D:\parent` as a folder that other accounts can change; run `icacls D:\` and send the output with your notes. Run once more with `D:\WSL`: it goes through.

## 6. What to send back

Copy the logs out of the locked folder first (elevated PowerShell):

```powershell
New-Item -ItemType Directory -Path "$env:USERPROFILE\Desktop\wslpy-results" -Force | Out-Null
Copy-Item "$env:ProgramFiles\WslPythonSetup\setup-*.log" "$env:USERPROFILE\Desktop\wslpy-results\"
Copy-Item "$env:USERPROFILE\.wslconfig" "$env:USERPROFILE\Desktop\wslpy-results\wslconfig.txt"
wsl --version > "$env:USERPROFILE\Desktop\wslpy-results\wsl-version.txt"
wsl --list --verbose > "$env:USERPROFILE\Desktop\wslpy-results\wsl-list.txt"
```

Send back, per option and drill:

- This checklist with the boxes ticked and your notes, especially the Program Files answer.
- The `wslpy-results` folder: every `setup-<timestamp>.log` (the first run, the resumed run and the second run), `.wslconfig`, `wsl --version`, `wsl --list --verbose`.
- For Option B: the `icacls` output. For the junction drill: `acl-before.txt`, `acl-after.txt` and the `fc` result.
- The exact text of any `ERROR` or `WARN` line, or a screenshot.

The logs hold no password (you type it straight into `passwd`). Skim them before sending anyway.
