#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/dotfiles/lib.sh
source "${SCRIPT_DIR}/lib.sh"

keep_temp="false"
smoke_home=""

usage() {
  cat <<'USAGE'
Usage: scripts/dotfiles/mise-setup-staged-smoke.sh [options]

Run the safe staged setup subset against a temporary HOME. This applies the
mise bootstrap dotfiles slice and runs the post-apply Git/Git-signing/GitHub steps without
touching the real HOME. It then runs the portless trust step without a terminal
against a fake portless and a fake sudo.

Options:
  --keep-temp   Keep the temporary HOME for inspection.
  -h, --help    Show this help.
USAGE
}

cleanup() {
  if [[ "${keep_temp}" == "true" ]]; then
    printf 'smoke HOME: %s\n' "${smoke_home}" >&2
    return
  fi

  [[ -z "${smoke_home}" ]] || rm -rf "${smoke_home}"
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --keep-temp)
        keep_temp="true"
        ;;
      -h | --help)
        usage
        exit 0
        ;;
      *)
        error "unknown option: $1"
        usage >&2
        exit 2
        ;;
    esac
    shift
  done
}

assert_exists() {
  local path="$1"

  if [[ ! -e "${path}" && ! -L "${path}" ]]; then
    error "expected staged setup output is missing: ${path}"
    return 1
  fi
}

assert_empty_file() {
  local path="$1"

  if [[ ! -f "${path}" ]]; then
    error "expected staged setup file is missing: ${path}"
    return 1
  fi

  if [[ -s "${path}" ]]; then
    error "expected staged setup file to be empty: ${path}"
    return 1
  fi
}

assert_absent() {
  local path="$1"

  if [[ -e "${path}" || -L "${path}" ]]; then
    error "unexpected staged setup output exists: ${path}"
    return 1
  fi
}

run_safe_staged_subset() (
  # This fixture can inherit mise shims and a signed-in gh from the workstation.
  # Test the staged GH invocation without installing tools or contacting GitHub.
  gh() {
    case "$*" in
      'config set git_protocol ssh --host github.com') touch "${HOME}/gh-configured" ;;
      'auth status --hostname github.com') return 1 ;;
      *) printf 'unexpected gh command in smoke test\n' >&2; return 1 ;;
    esac
  }
  export -f gh
  DOTFILES_SKIP_GH_LOGIN=1 DOTFILES_SELECTION=full MISE_LOCKED=1 MISE_AUTO_INSTALL=0 MISE_NOT_FOUND_AUTO_INSTALL=0 MISE_EXEC_AUTO_INSTALL=0 \
    HOME="${smoke_home}" \
    DOTFILES_CONTEXTS_FILE="${smoke_home}/.config/dotfiles/contexts.toml" \
    XDG_CACHE_HOME="${smoke_home}/.cache" \
    XDG_CONFIG_HOME="${smoke_home}/.config" \
    XDG_DATA_HOME="${smoke_home}/.local/share" \
    XDG_STATE_HOME="${smoke_home}/.local/state" \
    "${SCRIPT_DIR}/mise-setup-staged.sh" \
      --force-dotfiles \
      --only mise:bootstrap:dotfiles:apply \
      --only install:common:git \
      --only install:common:git-signing \
      --only install:common:gh \
      >/dev/null
)

verify_smoke_home() {
  assert_exists "${smoke_home}/.zprofile"
  assert_exists "${smoke_home}/.ssh/config"
  assert_exists "${smoke_home}/.config/gh/config.yml"
  assert_exists "${smoke_home}/gh-configured"
  assert_exists "${smoke_home}/.config/mise/config.toml"
  assert_exists "${smoke_home}/.config/git/config"
  assert_exists "${smoke_home}/.config/git/config-composio"
  assert_exists "${smoke_home}/.config/git/ignore"
  assert_empty_file "${smoke_home}/.config/git/config-composio-signing"
  assert_empty_file "${smoke_home}/.config/git/allowed_signers"
  if is_linux; then
    assert_exists "${smoke_home}/.config/mise/config.linux.toml"
    assert_absent "${smoke_home}/Library"
    assert_absent "${smoke_home}/.handy"
    assert_absent "${smoke_home}/.local/bin/coffee"
    assert_absent "${smoke_home}/.local/bin/keychain-run"
    assert_absent "${smoke_home}/.config/fish/conf.d/nanobrew.fish"
  else
    assert_exists "${smoke_home}/Library/Application Support/com.pais.handy/settings_store.json"
  fi
  assert_absent "${smoke_home}/.gitconfig"
}

# Run only the portless trust step in a new session, so it has no terminal, with
# a PATH that holds only the fakes in ${fake_bin} and the system tools.
run_portless_trust_step() {
  local fake_bin="$1"
  shift
  env -u MISE_DATA_DIR -u MISE_CACHE_DIR -u MISE_STATE_DIR -u MISE_CONFIG_DIR \
    "$@" \
    DOTFILES_SELECTION=essentials MISE_LOCKED=1 MISE_AUTO_INSTALL=0 MISE_NOT_FOUND_AUTO_INSTALL=0 MISE_EXEC_AUTO_INSTALL=0 \
    MISE_INSTALL_PATH="$(mise_bin)" \
    PATH="${fake_bin}:/usr/bin:/bin:/usr/sbin:/sbin" \
    HOME="${smoke_home}/portless" \
    XDG_CACHE_HOME="${smoke_home}/portless/.cache" \
    XDG_CONFIG_HOME="${smoke_home}/portless/.config" \
    XDG_DATA_HOME="${smoke_home}/portless/.local/share" \
    XDG_STATE_HOME="${smoke_home}/portless/.local/state" \
    python3 -c 'import os, sys
pid = os.fork()
if pid == 0:
    os.setsid()
    os.execvp(sys.argv[1], sys.argv[1:])
status = os.waitpid(pid, 0)[1]
sys.exit(os.WEXITSTATUS(status) if os.WIFEXITED(status) else 1)' \
    "${SCRIPT_DIR}/mise-setup-staged.sh" --only install:common:portless-trust </dev/null 2>&1
}

write_fake() {
  local path="$1"
  local body="$2"
  printf '#!/bin/sh\n%s\n' "${body}" >"${path}"
  chmod +x "${path}"
}

expect_portless_calls() {
  local scenario="$1"
  local expected="$2"
  local calls="${smoke_home}/portless/calls"
  local actual=""

  [[ ! -f "${calls}" ]] || actual="$(cat "${calls}")"
  rm -f "${calls}"
  if [[ "${actual}" != "${expected}" ]]; then
    error "portless trust step ${scenario}: expected portless calls '${expected}', got '${actual}'"
    return 1
  fi
}

expect_output() {
  local scenario="$1"
  local expected="$2"
  local output="$3"

  if ! grep -Fq "${expected}" <<<"${output}"; then
    printf '%s\n' "${output}" >&2
    error "portless trust step ${scenario}: expected output '${expected}'"
    return 1
  fi
}

check_portless_trust_step() {
  local bin="${smoke_home}/portless/bin"
  local no_portless="${smoke_home}/portless/no-portless-bin"
  local output

  mkdir -p "${bin}" "${no_portless}"
  write_fake "${bin}/portless" "printf '%s\\n' \"\$*\" >>'${smoke_home}/portless/calls'"
  write_fake "${bin}/sudo" 'exit 1'
  write_fake "${no_portless}/sudo" 'exit 1'

  output="$(run_portless_trust_step "${bin}")" || {
    printf '%s\n' "${output}" >&2
    error "portless trust step failed without a terminal"
    return 1
  }
  expect_portless_calls "without a terminal or sudo" ""
  expect_output "without a terminal or sudo" "Skipping portless trust: no terminal for sudo" "${output}"

  output="$(run_portless_trust_step "${no_portless}")"
  expect_portless_calls "without portless" ""
  expect_output "without portless" "Skipping portless trust: portless is not installed yet" "${output}"

  write_fake "${bin}/sudo" 'exit 0'
  output="$(run_portless_trust_step "${bin}" DOTFILES_SKIP_PORTLESS_TRUST=1)"
  expect_portless_calls "with DOTFILES_SKIP_PORTLESS_TRUST=1" ""

  output="$(run_portless_trust_step "${bin}")"
  expect_portless_calls "with passwordless sudo" "trust"

  write_fake "${bin}/portless" 'exit 1'
  output="$(run_portless_trust_step "${bin}")" || {
    printf '%s\n' "${output}" >&2
    error "a failed portless trust stopped setup"
    return 1
  }
  expect_output "when portless fails" "Run 'portless trust' in a terminal" "${output}"
  expect_output "when portless fails" "optional step failed: install:common:portless-trust" "${output}"
  expect_output "when portless fails" "these steps need you" "${output}"
  if grep -Fq -- "--only install:common:portless-trust" <<<"${output}"; then
    printf '%s\n' "${output}" >&2
    error "portless trust step: the failed step listed a retry on top of its own follow-up"
    return 1
  fi
  info "portless trust step skips without a terminal or portless and never stops setup"
}

main() {
  parse_args "$@"
  trap cleanup EXIT

  if ! mise_bin >/dev/null 2>&1; then
    error "mise is missing"
    return 127
  fi

  smoke_home="$(mktemp -d)"
  log "Running staged setup smoke test against temporary HOME"
  run_safe_staged_subset
  verify_smoke_home
  check_portless_trust_step
}

main "$@"
