#!/usr/bin/env bash

set -Eeuo pipefail

if [[ -n "${DOTFILES_DEBUG:-}" ]]; then
  set -x
fi

# shellcheck source=../../../scripts/dotfiles/nanobrew-version.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)/../../../scripts/dotfiles/nanobrew-version.sh"

readonly NANOBREW_INSTALL_URL="${NANOBREW_INSTALL_URL:-https://nanobrew.trilok.ai/install}"
readonly NANOBREW_BIN_DIR="${NANOBREW_BIN_DIR:-/opt/nanobrew/prefix/bin}"
readonly NANOBREW_VERSION="${NANOBREW_VERSION:-${NANOBREW_PINNED_VERSION}}"

log() {
  printf '==> %s\n' "$*" >&2
}

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

installed_nanobrew_version() {
  local nb_cmd=""
  if [[ -x "${NANOBREW_BIN_DIR}/nb" ]]; then
    nb_cmd="${NANOBREW_BIN_DIR}/nb"
  elif command -v nb >/dev/null 2>&1; then
    nb_cmd="$(command -v nb)"
  fi
  [[ -n "${nb_cmd}" ]] || return 0
  nanobrew_installed_version "${nb_cmd}"
}

run_nanobrew_installer() {
  local installer_home installer_script
  installer_home="$(mktemp -d)" || return 1
  installer_script="$(mktemp)" || {
    rm -rf "${installer_home}"
    return 1
  }

  if ! curl -fsSL --retry 3 --retry-delay 1 "${NANOBREW_INSTALL_URL}" -o "${installer_script}"; then
    rm -rf "${installer_home}" "${installer_script}"
    return 1
  fi

  # The installer appends PATH lines to $HOME/.zshrc. Use a temporary HOME so
  # the managed zprofile remains the only place that owns nanobrew PATH setup.
  if ! HOME="${installer_home}" NANOBREW_INSTALL_VERSION="${NANOBREW_VERSION}" \
    bash "${installer_script}"; then
    rm -rf "${installer_home}" "${installer_script}"
    return 1
  fi
  rm -rf "${installer_home}" "${installer_script}"
}

install_nanobrew() {
  export PATH="${NANOBREW_BIN_DIR}:${PATH}"

  local wanted="${NANOBREW_VERSION#v}"
  local current attempt
  current="$(installed_nanobrew_version || true)"

  if [[ -n "${current}" ]] && nanobrew_version_at_least "${current}" "${wanted}"; then
    if [[ "${current}" == "${wanted}" ]]; then
      log "nanobrew ${wanted} already installed"
    else
      log "nanobrew ${current} already installed (minimum ${wanted})"
    fi
    return
  fi
  if [[ -n "${current}" ]]; then
    log "Updating nanobrew ${current} to ${wanted}"
  else
    log "Installing nanobrew ${wanted}"
  fi

  # The upstream installer trusts a stale version endpoint and can fall back to
  # an older release, so pin the release, verify the result, and retry once.
  for attempt in 1 2; do
    if run_nanobrew_installer; then
      current="$(installed_nanobrew_version || true)"
      if [[ -n "${current}" ]] && nanobrew_version_at_least "${current}" "${wanted}"; then
        log "nanobrew ${current} installed"
        return
      fi
      log "nanobrew installer produced version ${current:-unknown}; expected at least ${wanted}"
    fi
    if ((attempt < 2)); then
      log "Retrying nanobrew install"
    fi
  done

  die "failed to install nanobrew ${wanted}"
}

main() {
  [[ "$(uname -s)" == "Darwin" ]] || return 0
  [[ "$(uname -m)" == "arm64" ]] || die "only macOS arm64 is supported today"

  install_nanobrew
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  main
fi
