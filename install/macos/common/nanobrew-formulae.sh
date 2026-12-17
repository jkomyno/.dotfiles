#!/usr/bin/env bash

set -Eeuo pipefail

if [[ -n "${DOTFILES_DEBUG:-}" ]]; then
  set -x
fi

# shellcheck source=../../../scripts/dotfiles/nanobrew-version.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)/../../../scripts/dotfiles/nanobrew-version.sh"

readonly NANOBREW_BIN_DIR="${NANOBREW_BIN_DIR:-/opt/nanobrew/prefix/bin}"
readonly NANOBREW_FORMULAE_BUNDLE_NAME="nanobrew-formulae.Brewfile"

log() {
  printf '==> %s\n' "$*" >&2
}

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

script_dir() {
  cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P
}

nanobrew_command() {
  export PATH="${NANOBREW_BIN_DIR}:${PATH}"

  if command -v nb >/dev/null 2>&1; then
    command -v nb
    return
  fi

  die "nanobrew is not installed; run install/macos/common/nanobrew.sh first"
}

require_supported_nanobrew() {
  local version
  version="$(nanobrew_installed_version "$1")"
  if ! nanobrew_version_at_least "${version}" "${NANOBREW_MINIMUM_VERSION}"; then
    die "nanobrew ${version:-unknown} is older than required ${NANOBREW_MINIMUM_VERSION}; run install/macos/common/nanobrew.sh"
  fi
}

bundle_file() {
  if [[ -n "${NANOBREW_FORMULAE_BUNDLE:-}" ]]; then
    printf '%s\n' "${NANOBREW_FORMULAE_BUNDLE}"
    return
  fi

  printf '%s/%s\n' "$(script_dir)" "${NANOBREW_FORMULAE_BUNDLE_NAME}"
}

install_nanobrew_formulae() {
  local nb_cmd
  local bundle
  nb_cmd="$(nanobrew_command)"
  require_supported_nanobrew "${nb_cmd}"
  bundle="$(bundle_file)"

  [[ -r "${bundle}" ]] || die "nanobrew formula bundle not found: ${bundle}"

  log "Installing nanobrew formula bundle"
  "${nb_cmd}" bundle install "${bundle}"
}

main() {
  [[ "$(uname -s)" == "Darwin" ]] || return 0
  [[ "$(uname -m)" == "arm64" ]] || die "only macOS arm64 is supported today"

  install_nanobrew_formulae
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  main
fi
