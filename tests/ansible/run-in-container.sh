#!/usr/bin/env bash
# Runs ansible/wsl-python.yml the way Install-WslPython.ps1 does (as root, against localhost,
# from /, with the same environment), inside a THROWAWAY Debian container, then checks the result.
#
#   tests/ansible/run-in-container.sh --docker   # from a machine with Docker: starts the container itself
#   tests/ansible/run-in-container.sh            # already inside the throwaway container (CI job container)
#
# Inside, it installs packages and creates the user "tester", so it refuses to run outside a container.
# WSLPY_TEST_IMAGE picks another image for --docker (default: debian:trixie pinned by digest, as in CI).
set -euo pipefail

readonly TEST_USER=tester
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(cd -- "${script_dir}/../.." && pwd)
readonly script_dir repo_root

pass() { printf 'PASS: %s\n' "$*"; }
fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

# Same image and digest as the playbook-debian job in .github/workflows/ci.yml; bump both together
# (that job fails if they differ).
readonly DEFAULT_TEST_IMAGE=debian:trixie@sha256:3cda3ca472ce45507a5109c6a3907093e24d9ae67d55954c9a07a45665dafba2

run_with_docker() {
  local image=${WSLPY_TEST_IMAGE:-${DEFAULT_TEST_IMAGE}}
  local mount_source=${repo_root}
  command -v docker >/dev/null 2>&1 || fail "docker not found"
  # Git Bash (MSYS2) and Cygwin know /c/... paths that docker.exe doesn't: hand it C:/... instead.
  if command -v cygpath >/dev/null 2>&1; then
    mount_source=$(cygpath -m "${repo_root}")
  fi
  printf 'Starting a throwaway %s container (removed afterwards)...\n' "${image}"
  # MSYS2 would otherwise rewrite the container-side paths (/src, /) into Windows paths.
  # Both variables mean nothing outside Git Bash and MSYS2, so this is the same call on Linux and WSL.
  MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' \
    docker run --rm --volume "${mount_source}:/src:ro" --workdir / "${image}" \
    bash /src/tests/ansible/run-in-container.sh
}

check_inside_container() {
  local uid
  uid=$(id -u)
  [[ ${uid} -eq 0 ]] || fail "run as root inside the container"
  if [[ ! -f /.dockerenv && ! -f /run/.containerenv ]]; then
    fail "refusing to run outside a throwaway container: it installs packages and creates a user. Use --docker."
  fi
  [[ -f /etc/debian_version ]] || fail "needs a Debian-based image"
}

# Same packages and command as Install-BootstrapPackage in Install-WslPython.ps1.
install_bootstrap_packages() {
  export DEBIAN_FRONTEND=noninteractive
  apt-get update
  apt-get install -y --no-install-recommends ansible-core sudo acl ca-certificates
}

# Same as Initialize-LinuxUser (no password: the playbook doesn't need one when run as root).
create_test_user() {
  if ! id "${TEST_USER}" >/dev/null 2>&1; then
    useradd --create-home --shell /bin/bash --groups sudo "${TEST_USER}"
  fi
}

# Same environment and arguments as Invoke-Playbook; any further arguments (extra -e) go last.
run_playbook() {
  local vars_file=$1
  shift
  (
    cd /
    env ANSIBLE_NOCOLOR=1 ANSIBLE_LOCALHOST_WARNING=False ANSIBLE_INVENTORY_UNPARSED_WARNING=False \
      ANSIBLE_PIPELINING=1 /usr/bin/ansible-playbook "${work_dir}/wsl-python.yml" -e "@${vars_file}" "$@"
  )
}

expect_rejected() {
  local label=$1 vars_file=$2 log_file rc=0
  log_file="${work_dir}/${label}.log"
  # shellcheck disable=SC2310 # the failure is the expected result, so set -e must not stop here
  run_playbook "${vars_file}" >"${log_file}" 2>&1 || rc=$?
  if [[ ${rc} -eq 0 ]]; then
    cat "${log_file}"
    fail "${label}: the playbook accepted a git_user_name of {{ 7*7 }} with ${core_version}" \
      "(before ansible-core 2.19, an untagged template is rendered before the assert sees it)"
  fi
  if ! grep -q 'TASK \[Check the git identity\]' "${log_file}" ||
    ! grep -q 'git_user_name and git_user_email must be plain text' "${log_file}"; then
    cat "${log_file}"
    fail "${label}: the playbook failed, but not at the git identity assert"
  fi
  if grep -q 'TASK \[Install base packages\]' "${log_file}"; then
    cat "${log_file}"
    fail "${label}: the playbook went on past the assert"
  fi
  pass "${label}: rejected by the git identity assert"
}

# A Python version that isn't a quoted X.Y (uv reports X.Y) must stop the run at the variable check, before any change.
expect_version_rejected() {
  local label=$1 log_file rc=0
  shift
  log_file="${work_dir}/${label}.log"
  # shellcheck disable=SC2310 # the failure is the expected result, so set -e must not stop here
  run_playbook "${work_dir}/vars.yml" "$@" >"${log_file}" 2>&1 || rc=$?
  if [[ ${rc} -eq 0 ]]; then
    cat "${log_file}"
    fail "${label}: the playbook accepted a Python version that isn't a quoted X.Y ($*)"
  fi
  if ! grep -q 'TASK \[Check the variables\]' "${log_file}" ||
    ! grep -q 'must be a Python version in X.Y form' "${log_file}"; then
    cat "${log_file}"
    fail "${label}: the playbook failed, but not at the variable check"
  fi
  if grep -q 'TASK \[Install base packages\]' "${log_file}"; then
    cat "${log_file}"
    fail "${label}: the playbook went on past the variable check"
  fi
  pass "${label}: rejected by the variable check"
}

ansible_core_version() {
  /usr/bin/ansible-playbook --version | sed -n '1s/.*\[core \([^]]*\)\].*/ansible-core \1/p'
}

recap_changed() {
  # Prints the changed= count of the localhost line in the PLAY RECAP.
  sed -n 's/^localhost[[:space:]]*:.*changed=\([0-9][0-9]*\).*/\1/p' "$1" | tail -n 1
}

as_user() {
  # A non-login, interactive bash, like a new terminal tab (reads ~/.bashrc, not ~/.profile).
  sudo -u "${TEST_USER}" -H bash -ic "$1" 2>/dev/null
}

user_value() {
  # Last line only: some images' /etc/bash.bashrc print a hint (for example about sudo) first.
  as_user "$1" | tail -n 1
}

run_inside() {
  check_inside_container
  install_bootstrap_packages
  create_test_user
  core_version=$(ansible_core_version)
  printf 'Using %s\n' "${core_version}"

  work_dir=$(mktemp -d)
  # The Windows script runs a copy of the playbook too (payload\), never the download folder.
  cp "${repo_root}/ansible/wsl-python.yml" "${work_dir}/wsl-python.yml"
  # The vars file Write-PlaybookVar writes (the Pester unit test checks it byte for byte).
  cp "${repo_root}/tests/fixtures/vars.tester.yml" "${work_dir}/vars.yml"

  # Untagged: Ansible renders the template before the assert sees it.
  cat >"${work_dir}/vars.untagged.yml" <<'YAML'
---
target_user: 'tester'
git_user_name: '{{ 7*7 }}'
git_user_email: 'tester@example.invalid'
YAML
  # Tagged !unsafe: Ansible keeps the braces as text, and the assert sees them.
  cat >"${work_dir}/vars.unsafe.yml" <<'YAML'
---
target_user: 'tester'
git_user_name: !unsafe '{{ 7*7 }}'
git_user_email: !unsafe 'tester@example.invalid'
YAML

  echo "===== Template in git_user_name"
  expect_rejected "untagged" "${work_dir}/vars.untagged.yml"
  expect_rejected "tagged-unsafe" "${work_dir}/vars.unsafe.yml"

  echo "===== Python versions not a quoted X.Y"
  expect_version_rejected "exact-default" -e python_default=3.14.2 -e '{"python_versions": ["3.14.2"]}'
  expect_version_rejected "exact-in-list" -e '{"python_versions": ["3.14", "3.15.1"]}'
  # Unquoted, YAML and JSON read them as numbers (3.10 as 3.1): refused, not cast to text.
  expect_version_rejected "unquoted" -e '{"python_versions": [3.14], "python_default": 3.14}'
  expect_version_rejected "unquoted-in-list" -e '{"python_versions": ["3.14", 3.15]}'

  local run changed
  for run in 1 2; do
    echo "===== Run ${run}"
    run_playbook "${work_dir}/vars.yml" 2>&1 | tee "${work_dir}/run${run}.log"
    changed=$(recap_changed "${work_dir}/run${run}.log")
    [[ -n ${changed} ]] || fail "run ${run}: no PLAY RECAP line"
    printf 'run %s: changed=%s\n' "${run}" "${changed}"
  done
  local changed1 changed2
  changed1=$(recap_changed "${work_dir}/run1.log")
  changed2=$(recap_changed "${work_dir}/run2.log")
  [[ ${changed1} -gt 0 ]] || fail "run 1 changed nothing on a fresh container"
  [[ ${changed2} -eq 0 ]] || fail "run 2 is not idempotent (changed=${changed2})"
  pass "second run: changed=0"

  echo "===== Checks as ${TEST_USER}"
  local home bin tool first_path python_path version output
  home=$(getent passwd "${TEST_USER}" | cut -d: -f6)
  bin="${home}/.local/bin"
  for tool in uv uvx ruff ty python3.14 python3.15 python python3; do
    [[ -x "${bin}/${tool}" ]] || fail "${bin}/${tool} is missing"
    pass "${bin}/${tool} exists"
  done
  output=$(as_user 'uv --version && ruff --version && ty --version')
  printf '%s\n' "${output}"
  pass "uv, ruff and ty run"

  version=$(user_value 'python3.15 --version')
  [[ ${version} == "Python 3.15"* ]] || fail "python3.15 reports '${version}'"
  pass "python3.15 runs (${version})"

  # shellcheck disable=SC2016 # expanded by the user's shell, not this one
  first_path=$(user_value 'printf "%s" "${PATH%%:*}"')
  [[ ${first_path} == "${bin}" ]] || fail "${bin} is not first on PATH in a non-login shell (first: ${first_path})"
  pass "${bin} is first on PATH in a non-login shell"

  python_path=$(user_value 'command -v python3')
  [[ ${python_path} == "${bin}/python3" ]] || fail "python3 resolves to ${python_path}"
  version=$(user_value 'python3 --version')
  [[ ${version} == "Python 3.14"* ]] || fail "python3 reports '${version}', expected 3.14"
  version=$(user_value 'python --version')
  [[ ${version} == "Python 3.14"* ]] || fail "python reports '${version}', expected 3.14"
  pass "python and python3 are ${bin}/python3 (${version})"

  output=$(user_value 'git config --global --get user.name')
  [[ ${output} == "Tester O'Test \$HOME" ]] || fail "git user.name is '${output}', not the value from vars.yml"
  output=$(user_value 'git config --global --get user.email')
  [[ ${output} == "tester@example.invalid" ]] || fail "git user.email is '${output}', not the value from vars.yml"
  pass "git identity set, apostrophe and \$HOME intact"

  grep -qx "default=${TEST_USER}" /etc/wsl.conf || fail "/etc/wsl.conf has no default=${TEST_USER}"
  pass "/etc/wsl.conf makes ${TEST_USER} the default user"

  [[ -d "${home}/code" ]] || fail "${home}/code is missing"
  pass "${home}/code exists"

  # uv leaves a python3 that it didn't make and still exits 0; the playbook must stop and name it,
  # and must not delete it (uv's --force would).
  echo "===== A python3 in ${bin} that uv didn't make"
  local planted_log="${work_dir}/planted.log" rc=0
  mv "${bin}/python3" "${work_dir}/python3.uv"
  printf '#!/bin/sh\necho planted\n' >"${bin}/python3"
  chown "${TEST_USER}:" "${bin}/python3"
  chmod 0755 "${bin}/python3"
  # shellcheck disable=SC2310 # the failure is the expected result, so set -e must not stop here
  run_playbook "${work_dir}/vars.yml" >"${planted_log}" 2>&1 || rc=$?
  if [[ ${rc} -eq 0 ]]; then
    cat "${planted_log}"
    fail "the playbook reported success with a python3 in ${bin} that uv didn't make"
  fi
  if ! grep -q 'TASK \[Check that python and python3 in ~/.local/bin are the default version\]' "${planted_log}" ||
    ! grep -q "${bin}/python3 did not report Python 3.14" "${planted_log}" ||
    grep -q "${bin}/python and" "${planted_log}"; then
    cat "${planted_log}"
    fail "the playbook failed, but not at the python check naming only ${bin}/python3"
  fi
  local planted
  planted=$(cat "${bin}/python3")
  [[ ${planted} == $'#!/bin/sh\necho planted' ]] || fail "the playbook changed or removed the planted ${bin}/python3"
  pass "a python3 that uv didn't make stops the run, is named, and stays as it was"
  mv -f "${work_dir}/python3.uv" "${bin}/python3"

  echo "ALL CHECKS PASSED"
}

case "${1:-}" in
  --docker) run_with_docker ;;
  "") run_inside ;;
  *)
    printf 'Usage: %s [--docker]\n' "$0" >&2
    exit 2
    ;;
esac
