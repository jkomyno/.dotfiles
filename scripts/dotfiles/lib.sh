#!/usr/bin/env bash

if [[ -n "${DOTFILES_LIB_LOADED:-}" ]]; then
  return 0
fi
readonly DOTFILES_LIB_LOADED=1

set -Eeuo pipefail

if ! locale >/dev/null 2>&1; then
  export LC_ALL=C
  export LANG=C
fi

# shellcheck source=scripts/dotfiles/nanobrew-version.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)/nanobrew-version.sh"

dotfiles_repo_root() {
  local script_dir
  script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
  cd -- "${script_dir}/../.." && pwd -P
}

readonly DOTFILES_ROOT="${DOTFILES:-$(dotfiles_repo_root)}"
readonly DOTFILES_MISE_DIR="${DOTFILES_ROOT}/target/home/.config/mise"
readonly DOTFILES_MISE_CONFIG="${DOTFILES_MISE_DIR}/config.toml"
readonly DOTFILES_MISE_PLATFORMS="${DOTFILES_MISE_PLATFORMS:-linux-x64,linux-arm64,macos-arm64}"
readonly DOTFILES_MISE_LINUX_PLATFORMS="${DOTFILES_MISE_LINUX_PLATFORMS:-linux-x64,linux-arm64}"
readonly DOTFILES_MISE_MINIMUM_RELEASE_AGE="${DOTFILES_MISE_MINIMUM_RELEASE_AGE:-0s}"

source "${DOTFILES_MISE_DIR}/dotfiles-profile.sh"

log() {
  printf '==> %s\n' "$*" >&2
}

info() {
  printf 'info: %s\n' "$*" >&2
}

warn() {
  printf 'warn: %s\n' "$*" >&2
}

error() {
  printf 'error: %s\n' "$*" >&2
}

have() {
  command -v "$1" >/dev/null 2>&1
}

# Record a command the user has to run themselves. Setup lists these at the end,
# so a step that needs a person, such as a Touch ID prompt, never fails setup.
followup() {
  warn "left for you: $1 ($2)"
  if [[ -n "${DOTFILES_FOLLOWUPS:-}" ]]; then printf '%s\t%s\n' "$1" "$2" >>"${DOTFILES_FOLLOWUPS}"; fi
}

followup_count() {
  if [[ -s "${DOTFILES_FOLLOWUPS:-}" ]]; then wc -l <"${DOTFILES_FOLLOWUPS}" | tr -d ' '; else echo 0; fi
}

# setup.sh prints the same list; keep the two in step.
followups_report() {
  [[ -s "${DOTFILES_FOLLOWUPS:-}" ]] || return 0
  log "Setup finished, but these steps need you. Open a new terminal, so it loads the new shell setup, and run:"
  awk -F '\t' '!seen[$0]++ { printf "    %s\n      # %s\n", $1, $2 }' "${DOTFILES_FOLLOWUPS}" >&2
}

# Only the full profile deploys the Git config that sends GitHub HTTPS
# credentials through gh, so scripts that read private GitHub repositories add
# that helper for their own git calls.
use_gh_git_credentials() {
  local n="${GIT_CONFIG_COUNT:-0}"
  export "GIT_CONFIG_KEY_${n}=credential.https://github.com.helper" "GIT_CONFIG_VALUE_${n}="
  export "GIT_CONFIG_KEY_$((n + 1))=credential.https://github.com.helper" "GIT_CONFIG_VALUE_$((n + 1))=!gh auth git-credential"
  export GIT_CONFIG_COUNT=$((n + 2))
}

os_name() {
  uname -s
}

is_macos() {
  [[ "$(os_name)" == "Darwin" ]]
}

is_linux() {
  [[ "$(os_name)" == "Linux" ]]
}

mise_bin() {
  if [[ -n "${MISE_INSTALL_PATH:-}" && -x "${MISE_INSTALL_PATH}" ]]; then
    printf '%s\n' "${MISE_INSTALL_PATH}"
  elif have mise; then
    command -v mise
  elif [[ -x "${HOME}/.local/bin/mise" ]]; then
    printf '%s\n' "${HOME}/.local/bin/mise"
  else
    return 1
  fi
}

run_source_mise() {
  local mise_cmd
  mise_cmd="$(mise_bin)" || return 127

  env \
    MISE_AUTO_ENV="${MISE_AUTO_ENV:-true}" \
    MISE_CEILING_PATHS="${DOTFILES_ROOT}" \
    MISE_GLOBAL_CONFIG_FILE="${DOTFILES_MISE_CONFIG}" \
    MISE_DEFAULT_CONFIG_FILENAME="config.toml" \
    MISE_TRUSTED_CONFIG_PATHS="${DOTFILES_MISE_DIR}${MISE_TRUSTED_CONFIG_PATHS:+:${MISE_TRUSTED_CONFIG_PATHS}}" \
    MISE_IGNORED_CONFIG_PATHS="${DOTFILES_ROOT}/mise.toml:${DOTFILES_ROOT}/mise.linux.toml:${DOTFILES_ROOT}/mise.macos.toml${MISE_IGNORED_CONFIG_PATHS:+:${MISE_IGNORED_CONFIG_PATHS}}" \
    NPM_CONFIG_UPDATE_NOTIFIER="false" \
    "${mise_cmd}" -C "${DOTFILES_MISE_DIR}" "$@"
}

run_source_mise_base() {
  MISE_AUTO_ENV=false run_source_mise "$@"
}

require_file() {
  local path="$1"
  [[ -e "${path}" ]] || {
    error "missing required file: ${path#"${DOTFILES_ROOT}"/}"
    return 1
  }
}

profile_identity() { [[ "${DOTFILES_PROFILE}" == full || "${DOTFILES_MIGRATE_IDENTITY:-0}" == 1 ]]; }

# Install each selected Pi package for the coding-agent hosts.
sync_selected_pi_packages() {
  local packages package failed=0
  packages="$(bash "${DOTFILES_ROOT}/scripts/dotfiles/claude-skill-links.sh" --pi-packages)" || return 1
  while IFS= read -r package; do
    [[ -n "${package}" ]] || continue
    run_source_mise exec github:earendil-works/pi -- pi update --extension "${package}" || failed=1
  done <<<"${packages}"
  return "${failed}"
}
