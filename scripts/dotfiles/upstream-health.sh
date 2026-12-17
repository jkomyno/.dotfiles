#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/dotfiles/lib.sh
source "${SCRIPT_DIR}/lib.sh"

readonly API_BASE="https://formulae.brew.sh/api"
failures=0

fail() {
  error "$*"
  failures=$((failures + 1))
}

bundle_names() {
  local file="$1"
  local kind="$2"
  sed -nE "s/^[[:space:]]*${kind}[[:space:]]+\"([^\"]+)\".*/\\1/p" "${file}"
}

check_release_asset() {
  local url="$1"
  if ! curl -fsSIL --max-time 30 --retry 2 "${url}" >/dev/null; then
    fail "pinned nanobrew asset unavailable: ${url}"
    return
  fi
  info "pinned nanobrew asset available: ${url##*/}"
}

check_release_checksum() {
  local url="$1"
  local body first
  if ! body="$(curl -fsSL --max-time 30 --retry 2 "${url}")"; then
    fail "pinned nanobrew checksum unavailable: ${url}"
    return
  fi
  first="$(printf '%s\n' "${body}" | awk 'NF {print $1; exit}')"
  if [[ ! "${first}" =~ ^[0-9a-fA-F]{64}$ ]]; then
    fail "pinned nanobrew checksum is malformed: ${url}"
    return
  fi
  info "pinned nanobrew checksum available: ${url##*/}"
}

check_metadata() {
  local kind="$1"
  local name="$2"
  local url="${API_BASE}/${kind}/${name}.json"
  local body
  if ! body="$(curl -fsSL --max-time 30 --retry 5 --retry-delay 1 --compressed "${url}")"; then
    fail "${kind} metadata unavailable for ${name}: ${url}"
    return
  fi
  if ! printf '%s' "${body}" | python3 -c '
import json
import sys

kind, name = sys.argv[1], sys.argv[2]
data = json.load(sys.stdin)
if kind == "formula":
    ok = data.get("name") == name and bool(data.get("versions", {}).get("stable"))
else:
    sha = data.get("sha256")
    ok = data.get("token") == name and bool(data.get("url")) and isinstance(sha, str) and bool(sha)
raise SystemExit(0 if ok else 1)
' "${kind}" "${name}"; then
    fail "${kind} metadata invalid for ${name}: ${url}"
    return
  fi
  info "${kind} metadata ok: ${name}"
}

check_nanobrew_pin() {
  local release_base="https://github.com/justrach/nanobrew/releases/download/${NANOBREW_PINNED_VERSION}"
  check_release_asset "${release_base}/nb-arm64-apple-darwin.tar.gz"
  check_release_checksum "${release_base}/nb-arm64-apple-darwin.tar.gz.sha256"

  local latest_url latest_tag
  latest_url="$(curl -fsSLI --max-time 30 -o /dev/null -w '%{url_effective}' 'https://github.com/justrach/nanobrew/releases/latest' || true)"
  latest_tag="${latest_url##*/}"
  if [[ -n "${latest_tag}" ]]; then
    if ! nanobrew_version_at_least "${NANOBREW_PINNED_VERSION}" "${latest_tag}"; then
      fail "nanobrew pin ${NANOBREW_PINNED_VERSION} is older than latest stable ${latest_tag}; update scripts/dotfiles/nanobrew-version.sh"
    else
      info "nanobrew pin ${NANOBREW_PINNED_VERSION} is at least latest stable ${latest_tag}"
    fi
  fi
}

main() {
  local formulae_bundle="${DOTFILES_ROOT}/install/macos/common/nanobrew-formulae.Brewfile"
  local casks_bundle="${DOTFILES_ROOT}/install/macos/common/nanobrew-casks.Brewfile"
  local name

  check_nanobrew_pin

  while IFS= read -r name; do
    [[ -n "${name}" ]] || continue
    check_metadata formula "${name}"
  done < <(bundle_names "${formulae_bundle}" brew)

  while IFS= read -r name; do
    [[ -n "${name}" ]] || continue
    check_metadata cask "${name}"
  done < <(bundle_names "${casks_bundle}" cask)

  if ((failures > 0)); then
    error "upstream health check failed with ${failures} issue(s)"
    return 1
  fi
  info "upstream health check passed"
}

main "$@"
