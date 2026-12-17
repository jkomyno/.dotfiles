#!/usr/bin/env bash

set -Eeuo pipefail

if [[ -n "${DOTFILES_DEBUG:-}" ]]; then
  set -x
fi

# shellcheck source=../../../scripts/dotfiles/nanobrew-version.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)/../../../scripts/dotfiles/nanobrew-version.sh"

readonly NANOBREW_BIN_DIR="${NANOBREW_BIN_DIR:-/opt/nanobrew/prefix/bin}"
readonly NANOBREW_CACHE_DIR="${NANOBREW_CACHE_DIR:-/opt/nanobrew/cache}"
readonly NANOBREW_CASKS_BUNDLE_NAME="nanobrew-casks.Brewfile"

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
  if [[ -n "${NANOBREW_CASKS_BUNDLE:-}" ]]; then
    printf '%s\n' "${NANOBREW_CASKS_BUNDLE}"
    return
  fi

  printf '%s/%s\n' "$(script_dir)" "${NANOBREW_CASKS_BUNDLE_NAME}"
}

bundle_cask_names() {
  # Extract cask names from a Brewfile-style bundle, preserving order.
  sed -nE 's/^[[:space:]]*cask[[:space:]]+"([^"]+)".*/\1/p' "$1"
}

sha256_file() {
  local file="$1"
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "${file}" | awk '{print $1}'
  elif command -v sha256sum >/dev/null 2>&1; then
    sha256sum "${file}" | awk '{print $1}'
  else
    return 1
  fi
}

seed_verified_cask_blob() {
  local nb_cmd="$1"
  local cask="$2"
  local metadata url sha cache_dir download actual

  metadata="$("${nb_cmd}" info --cask "${cask}" 2>/dev/null)" || return 1
  url="$(printf '%s\n' "${metadata}" | sed -nE 's/^[[:space:]]*url: (https?:\/\/[^[:space:]]+).*/\1/p' | head -n 1)"
  sha="$(printf '%s\n' "${metadata}" | sed -nE 's/^[[:space:]]*sha256: ([0-9a-f]{64}).*/\1/p' | head -n 1)"
  [[ -n "${url}" && -n "${sha}" ]] || return 1

  # nanobrew's native downloader advertises Accept-Encoding: gzip but hashes
  # the raw response without decompressing it. Mirrors that gzip DMG payloads
  # (VLC's sooftware mirror) then fail SHA-256 even though the file is intact.
  # Fetch with curl and seed nanobrew's verified blob cache so install proceeds.
  cache_dir="${NANOBREW_CACHE_DIR}/blobs"
  mkdir -p "${cache_dir}" || return 1
  download="$(mktemp "${cache_dir}/.${sha}.XXXXXX")" || return 1
  if ! curl -fsSL --connect-timeout 30 --max-time 900 --retry 2 \
    -H 'Accept-Encoding: identity' -o "${download}" "${url}"; then
    rm -f "${download}"
    return 1
  fi
  actual="$(sha256_file "${download}")" || {
    rm -f "${download}"
    return 1
  }
  if [[ "${actual}" != "${sha}" ]]; then
    rm -f "${download}"
    return 1
  fi
  mv -f "${download}" "${cache_dir}/${sha}" || {
    rm -f "${download}"
    return 1
  }
}

install_nanobrew_casks() {
  local nb_cmd
  local bundle
  nb_cmd="$(nanobrew_command)"
  require_supported_nanobrew "${nb_cmd}"
  bundle="$(bundle_file)"

  [[ -r "${bundle}" ]] || die "nanobrew cask bundle not found: ${bundle}"

  log "Installing nanobrew cask bundle"
  if "${nb_cmd}" bundle install "${bundle}"; then
    return 0
  fi

  # A single failing cask aborts the whole bundle, which blocks every later
  # staged-setup step. Retry casks individually so one bad entry only affects
  # itself. Font casks are tolerated with a warning: nanobrew currently cannot
  # install variable-font releases whose filenames contain axis tags (for
  # example JetBrainsMono[wght].ttf) because it rejects '[' as a glob character
  # (error.UnsafePath). Existing destinations managed outside nanobrew are
  # skipped so a manually installed app does not block setup; other app
  # failures stay fatal.
  log "Bundle install failed; retrying casks individually"
  local cask cask_output
  local -a failures=()
  while IFS= read -r cask; do
    [[ -n "${cask}" ]] || continue
    if cask_output="$("${nb_cmd}" install --cask "${cask}" 2>&1)"; then
      [[ -z "${cask_output}" ]] || printf '%s\n' "${cask_output}"
      continue
    fi
    printf '%s\n' "${cask_output}" >&2
    if [[ "${cask_output}" == *"refusing to overwrite existing "* ]]; then
      log "Skipping ${cask}: existing destination is managed outside nanobrew"
    elif [[ "${cask_output}" == *"error.ChecksumMismatch"* ]]; then
      if seed_verified_cask_blob "${nb_cmd}" "${cask}"; then
        log "Retrying ${cask} with a curl-verified download"
        if cask_output="$("${nb_cmd}" install --cask "${cask}" 2>&1)"; then
          [[ -z "${cask_output}" ]] || printf '%s\n' "${cask_output}"
        else
          printf '%s\n' "${cask_output}" >&2
          failures+=("${cask}")
        fi
      else
        failures+=("${cask}")
      fi
    elif [[ "${cask}" == font-* ]]; then
      log "Skipping ${cask}: nanobrew could not install this font"
    else
      failures+=("${cask}")
    fi
  done < <(bundle_cask_names "${bundle}")

  if ((${#failures[@]} > 0)); then
    die "failed to install casks: ${failures[*]}"
  fi
}

main() {
  [[ "$(uname -s)" == "Darwin" ]] || return 0
  [[ "$(uname -m)" == "arm64" ]] || die "only macOS arm64 is supported today"

  install_nanobrew_casks
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  main
fi
