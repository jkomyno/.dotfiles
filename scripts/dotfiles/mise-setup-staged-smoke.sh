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
touching the real HOME.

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
}

main "$@"
