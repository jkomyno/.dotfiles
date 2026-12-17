#!/usr/bin/env bash

set -Eeuo pipefail

if [[ -n "${DOTFILES_DEBUG:-}" ]]; then
  set -x
fi

# shellcheck source=../../../scripts/dotfiles/nanobrew-version.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)/../../../scripts/dotfiles/nanobrew-version.sh"

readonly NANOBREW_BIN_DIR="${NANOBREW_BIN_DIR:-/opt/nanobrew/prefix/bin}"
readonly NANOBREW_PREFIX="${NANOBREW_PREFIX:-/opt/nanobrew/prefix}"
readonly NANOBREW_CACHE_DIR="${NANOBREW_CACHE_DIR:-/opt/nanobrew/cache}"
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

bundle_formula_names() {
  sed -nE 's/^[[:space:]]*brew[[:space:]]+"([^"]+)".*/\1/p' "$1"
}

all_formula_roots_installed() {
  local name
  while IFS= read -r name; do
    [[ -n "${name}" ]] || continue
    [[ -d "${NANOBREW_PREFIX}/Cellar/${name}" ]] || return 1
  done < <(bundle_formula_names "$1")
  return 0
}

prefetch_formula_metadata() {
  local bundle="$1"
  local cache_dir="${NANOBREW_CACHE_DIR}/api"
  local api_base="${NANOBREW_API_DOMAIN:-${HOMEBREW_API_DOMAIN:-https://formulae.brew.sh/api}}"
  local name tmp deps fetched=0 index=0
  local -a queue=()
  local visited=$'\n'

  if ! command -v python3 >/dev/null 2>&1; then
    log "python3 unavailable; skipping formula metadata prefetch"
    return 0
  fi
  if ! mkdir -p "${cache_dir}"; then
    log "could not create formula metadata cache ${cache_dir}; letting nanobrew fetch online"
    return 0
  fi

  api_base="${api_base%/}"
  if [[ "${api_base}" != */formula ]]; then
    api_base="${api_base}/formula"
  fi
  api_base="${api_base}/"

  while IFS= read -r name; do
    [[ -n "${name}" ]] && queue+=("${name}")
  done < <(bundle_formula_names "${bundle}")

  # Seed nanobrew's live metadata cache through curl so a flaky Zig HTTP
  # fetch for one formula does not abort the whole dependency resolution.
  while ((index < ${#queue[@]})); do
    name="${queue[${index}]}"
    index=$((index + 1))
    [[ -n "${name}" && "${name}" != */* && "${name}" != *..* ]] || continue
    if [[ "${visited}" == *$'\n'"${name}"$'\n'* ]]; then
      continue
    fi
    visited="${visited}${name}"$'\n'

    tmp="$(mktemp "${cache_dir}/.${name}.XXXXXX")" || {
      log "could not create formula metadata temp file; skipping prefetch"
      return 0
    }
    if ! curl -fsSL --connect-timeout 30 --max-time 60 --retry 5 --retry-delay 1 --compressed \
      -o "${tmp}" "${api_base}${name}.json"; then
      rm -f "${tmp}"
      log "Could not prefetch formula metadata for ${name}; letting nanobrew try"
      continue
    fi
    if ! deps="$(python3 - "${name}" "${tmp}" <<'PY'
import json
import sys

name, path = sys.argv[1], sys.argv[2]
try:
    with open(path, encoding="utf-8") as handle:
        data = json.load(handle)
except Exception:
    raise SystemExit(1)
if data.get("name") != name or not data.get("versions", {}).get("stable"):
    raise SystemExit(1)
deps = []
for key in ("dependencies", "uses_from_macos"):
    value = data.get(key) or []
    if not isinstance(value, list):
        continue
    for item in value:
        if isinstance(item, str):
            deps.append(item)
        elif isinstance(item, dict):
            dep = item.get("name") or item.get("formula")
            if isinstance(dep, str):
                deps.append(dep)
for dep in deps:
    if dep and "\n" not in dep:
        print(dep)
PY
    )"; then
      rm -f "${tmp}"
      log "Could not parse formula metadata for ${name}; letting nanobrew try"
      continue
    fi
    if ! mv -f "${tmp}" "${cache_dir}/${name}.json"; then
      rm -f "${tmp}"
      continue
    fi
    fetched=$((fetched + 1))
    while IFS= read -r dep; do
      [[ -n "${dep}" ]] && queue+=("${dep}")
    done <<<"${deps}"
  done

  log "Prefetched metadata for ${fetched} formula(e)"
}

install_nanobrew_formulae() {
  local nb_cmd
  local bundle
  local attempt delay
  nb_cmd="$(nanobrew_command)"
  require_supported_nanobrew "${nb_cmd}"
  bundle="$(bundle_file)"

  [[ -r "${bundle}" ]] || die "nanobrew formula bundle not found: ${bundle}"

  log "Installing nanobrew formula bundle"
  delay="${NANOBREW_FORMULAE_RETRY_DELAY:-2}"
  for attempt in 1 2 3; do
    if ! all_formula_roots_installed "${bundle}"; then
      prefetch_formula_metadata "${bundle}"
    fi
    if NANOBREW_DISABLE_UPSTREAM=1 "${nb_cmd}" bundle install "${bundle}"; then
      return 0
    fi
    if ((attempt < 3)); then
      log "Bundle install failed; retrying nanobrew formula bundle (attempt $((attempt + 1))/3)"
      sleep $((delay * attempt))
    fi
  done
  die "failed to install nanobrew formula bundle"
}

main() {
  [[ "$(uname -s)" == "Darwin" ]] || return 0
  [[ "$(uname -m)" == "arm64" ]] || die "only macOS arm64 is supported today"

  install_nanobrew_formulae
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  main
fi
