#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/dotfiles/lib.sh
source "${SCRIPT_DIR}/lib.sh"

fixture_root=""
fixture_home=""
fixture_bin=""
fixture_log=""

cleanup() {
  [[ -z "${fixture_root}" ]] || rm -rf "${fixture_root}"
}

write_executable() {
  local path="$1"
  shift
  printf '%s\n' "$@" >"${path}"
  chmod +x "${path}"
}

prepare_fixture() {
  fixture_root="$(mktemp -d)"
  fixture_home="${fixture_root}/home"
  fixture_bin="${fixture_root}/bin"
  fixture_log="${fixture_root}/calls.log"

  mkdir -p \
    "${fixture_home}" \
    "${fixture_bin}" \
    "${fixture_root}/repo/scripts/dotfiles" \
    "${fixture_root}/repo/install/common"

  mkdir -p "${fixture_root}/repo/tasks/install/macos"
  cp "${DOTFILES_ROOT}/tasks/install/macos/grok-build.sh" "${fixture_root}/repo/tasks/install/macos/"
  write_executable "${fixture_root}/repo/tasks/install/macos/fairy-cursor" '#!/usr/bin/env bash' \
    'printf "fairy-cursor:%s\n" "$*" >>"${UPDATE_CHECK_LOG}"'
  mkdir -p "${fixture_root}/repo/target/home/.config/mise"
  cp "${DOTFILES_MISE_DIR}/dotfiles-profile.sh" "${fixture_root}/repo/target/home/.config/mise/"
  mkdir -p "${fixture_root}/repo/target/home/.local/bin"
  write_executable "${fixture_root}/repo/target/home/.local/bin/pstack-skill" '#!/usr/bin/env bash' '[[ "$*" == check ]]'
  cp "${SCRIPT_DIR}/dotfiles.sh" "${fixture_root}/repo/scripts/dotfiles/"
  write_executable "${fixture_root}/repo/scripts/dotfiles/claude-skill-links.sh" '#!/usr/bin/env bash' 'exit 0'
  cp "${SCRIPT_DIR}/update.sh" "${fixture_root}/repo/scripts/dotfiles/update.sh"
  write_executable "${fixture_root}/repo/scripts/dotfiles/contexts.py" 'import os, sys' \
    'open(os.environ["UPDATE_CHECK_LOG"], "a").write("contexts:%s\n" % (" ".join(sys.argv[1:]) or "apply"))'
  write_executable "${fixture_root}/repo/scripts/dotfiles/private.sh" '#!/usr/bin/env bash' \
    'printf "private:%s\n" "${*:-sync}" >>"${UPDATE_CHECK_LOG}"'
  cp "${SCRIPT_DIR}/lib.sh" "${fixture_root}/repo/scripts/dotfiles/lib.sh"
  cp "${SCRIPT_DIR}/nanobrew-version.sh" "${fixture_root}/repo/scripts/dotfiles/nanobrew-version.sh"

  write_executable "${fixture_bin}/git" \
    '#!/usr/bin/env bash' \
    'printf "git:%s\n" "$*" >>"${UPDATE_CHECK_LOG}"'
  write_executable "${fixture_bin}/mise" \
    '#!/usr/bin/env bash' \
    'printf "mise:%s\n" "$*" >>"${UPDATE_CHECK_LOG}"' \
    '[[ "$*" != *"pi update --extensions"* || "${PI_STUB_FAIL:-0}" != 1 ]]'
  write_executable "${fixture_root}/repo/scripts/dotfiles/versions.sh" \
    '#!/usr/bin/env bash' \
    'printf "versions:%s\n" "$*" >>"${UPDATE_CHECK_LOG}"'
  write_executable "${fixture_root}/repo/install/common/agents.sh" \
    '#!/usr/bin/env bash' \
    'printf "agents:%s\n" "${*:-install}" >>"${UPDATE_CHECK_LOG}"' \
    '[[ "${AGENT_STUB_FAIL:-0}" != 1 ]]'
}

run_update() {
  env \
    HOME="${fixture_home}" \
    DOTFILES="${fixture_root}/repo" \
    PATH="${fixture_bin}:/usr/bin:/bin" \
    NANOBREW_BIN_DIR="${fixture_bin}" \
    NANOBREW_PREFIX="${fixture_root}/prefix" \
    UPDATE_CHECK_LOG="${fixture_log}" \
    /bin/bash "${fixture_root}/repo/scripts/dotfiles/update.sh" "$@"
}

line_number() {
  local pattern="$1"
  grep -nF "${pattern}" "${fixture_log}" | head -n 1 | cut -d: -f1
}

assert_before() {
  local first="$1" second="$2" first_line second_line
  first_line="$(line_number "${first}")"
  second_line="$(line_number "${second}")"
  if [[ -z "${first_line}" || -z "${second_line}" || "${first_line}" -ge "${second_line}" ]]; then
    error "update flow order mismatch: expected '${first}' before '${second}'"
    return 1
  fi
}

check_standalone_self() {
  : >"${fixture_log}"
  run_update self
  assert_before "private:sync" "mise:-C ${fixture_root}/repo bootstrap dotfiles apply --yes"
  assert_before "mise:-C ${fixture_root}/repo bootstrap dotfiles apply --yes" "contexts:apply"
  assert_before "contexts:apply" "agents:install"

  : >"${fixture_log}"
  run_update --check self
  assert_before "private:--check" "mise:-C ${fixture_root}/repo bootstrap dotfiles apply --dry-run"
  assert_before "mise:-C ${fixture_root}/repo bootstrap dotfiles apply --dry-run" "contexts:--plan"
  assert_before "contexts:--plan" "agents:--check"
}

check_all_order() {
  : >"${fixture_log}"
  run_update all
  assert_before "private:sync" "contexts:apply"
  assert_before "versions:--sync" "mise:-C ${fixture_root}/repo bootstrap dotfiles apply --yes"
  assert_before "mise:-C ${fixture_root}/repo bootstrap dotfiles apply --yes" "contexts:apply"
  assert_before "contexts:apply" "agents:--update"
}

check_failure_status() {
  : >"${fixture_log}"
  if AGENT_STUB_FAIL=1 run_update self >"${fixture_root}/failure.out" 2>&1; then
    error "standalone self update hid an adapter failure"
    return 1
  fi
  grep -qF "update completed with 1 failed component(s)" "${fixture_root}/failure.out"
}

check_pi_models() {
  : >"${fixture_log}"
  run_update pi
  grep -qF 'exec github:earendil-works/pi -- pi update --models' "${fixture_log}"

  : >"${fixture_log}"
  run_update --check pi
  if grep -qF 'pi update' "${fixture_log}"; then
    error "pi preview refreshed model catalogs"
    return 1
  fi
}

check_pi_extensions() {
  : >"${fixture_log}"
  run_update plugins
  grep -qF 'exec github:earendil-works/pi -- pi update --extensions' "${fixture_log}"

  : >"${fixture_log}"
  run_update --check plugins
  if grep -qF 'pi update' "${fixture_log}"; then
    error "plugin preview updated Pi extensions"
    return 1
  fi

  if PI_STUB_FAIL=1 run_update plugins >"${fixture_root}/pi-failure.out" 2>&1; then
    error "plugin update hid a Pi extension update failure"
    return 1
  fi
  grep -qF 'update completed with 1 failed component(s)' "${fixture_root}/pi-failure.out"
}

check_missing_jq_status() {
  local agent_root="${fixture_root}/agent-root"
  mkdir -p "${agent_root}/scripts/dotfiles"
  printf '{}\n' >"${agent_root}/scripts/dotfiles/agent-plugins.json"
  write_executable "${agent_root}/scripts/dotfiles/claude-skill-links.sh" \
    '#!/usr/bin/env bash' \
    'exit 1'

  if env \
    HOME="${fixture_home}" \
    DOTFILES="${agent_root}" \
    PATH="/usr/bin:/bin" \
    /bin/bash "${DOTFILES_ROOT}/install/common/agents.sh" >"${fixture_root}/missing-jq.out" 2>&1; then
    error "agent installer hid a skill-link failure when jq was unavailable"
    return 1
  fi
  grep -qF "declared agent state not fully reproduced" "${fixture_root}/missing-jq.out"
}

check_bundle_upgrades() {
  mkdir -p "${fixture_root}/repo/install/macos/common" "${fixture_root}/prefix/Caskroom/handy"
  cp "${DOTFILES_ROOT}/install/macos/common/nanobrew-casks.sh" "${fixture_root}/repo/install/macos/common/"
  printf 'cask "handy"\ncask "google-chrome"\n' >"${fixture_root}/repo/install/macos/common/nanobrew-casks.Brewfile"
  printf 'brew "example"\n' >"${fixture_root}/repo/install/macos/common/nanobrew-formulae.Brewfile"
  write_executable "${fixture_bin}/uname" '#!/usr/bin/env bash' 'if [[ "${1:-}" == -m ]]; then echo arm64; else echo Darwin; fi'
  write_executable "${fixture_bin}/nb" \
    '#!/usr/bin/env bash' \
    'if [[ "$1" == --version ]]; then echo "${NB_STUB_VERSION:-0.1.216}"; exit 0; fi' \
    'printf "nb:%s\n" "$*" >>"${UPDATE_CHECK_LOG}"' \
    'if [[ "$1" == upgrade && "${NB_STUB_FAIL:-0}" == 1 ]]; then echo "upgrade failed" >&2; exit 1; fi'

  : >"${fixture_log}"
  run_update casks formulae
  grep -qxF "mise:-C ${fixture_root}/repo -E macos bootstrap packages apply --yes brew-cask:grok-build-app" "${fixture_log}"
  if ! grep -qxF 'nb:upgrade --cask handy' "${fixture_log}"; then
    error "GUI app update did not use nanobrew's cask upgrade mode"
    return 1
  fi
  grep -qxF 'nb:upgrade example' "${fixture_log}"

  : >"${fixture_log}"
  run_update --check casks
  grep -qxF "mise:-C ${fixture_root}/repo -E macos bootstrap packages apply --yes --dry-run brew-cask:grok-build-app" "${fixture_log}"
  grep -qxF 'nb:outdated --cask handy' "${fixture_log}"
  if grep -qF 'nb:upgrade' "${fixture_log}"; then
    error "cask update preview performed an upgrade"
    return 1
  fi

  : >"${fixture_log}"
  DOTFILES_SELECTION=essentials run_update --check casks
  grep -qxF 'fairy-cursor:--check' "${fixture_log}"
  if grep -qE '^nb:|brew-cask:grok-build-app' "${fixture_log}"; then
    error "essentials selected full-profile casks"
    return 1
  fi

  local component
  for component in casks all; do
    if NB_STUB_FAIL=1 run_update "${component}" >"${fixture_root}/cask-failure.out" 2>&1; then
      error "${component} update hid a GUI app upgrade failure"
      return 1
    fi
    grep -qF 'upgrade failed' "${fixture_root}/cask-failure.out"
    grep -qF 'update completed with' "${fixture_root}/cask-failure.out"
  done

  : >"${fixture_log}"
  if NB_STUB_VERSION=0.1.215 run_update casks >"${fixture_root}/cask-old-nb.out" 2>&1; then
    error "cask update accepted an outdated nanobrew"
    return 1
  fi
  grep -qF 'nanobrew 0.1.215 is older than required 0.1.216' "${fixture_root}/cask-old-nb.out"
}

check_cask_conflicts() {
  write_executable "${fixture_bin}/uname" '#!/usr/bin/env bash' 'if [[ "${1:-}" == -m ]]; then echo arm64; else echo Darwin; fi'
  write_executable "${fixture_bin}/nb" \
    '#!/usr/bin/env bash' \
    'if [[ "$1" == --version ]]; then echo "${NB_STUB_VERSION:-0.1.216}"; exit 0; fi' \
    'if [[ "$1" == info && "$2" == --cask && "$3" == checksum ]]; then' \
    '  printf "Checksum Fixture 1.0\n  url: https://example.invalid/checksum.dmg\n  sha256: c0b1b17806c8db5dde2f98737f0fa3f61be3e10ba87a1292d9dd6d18ff558b24\n"' \
    '  exit 0' \
    'fi' \
    'if [[ "$1" == bundle ]]; then' \
    '  if grep -qE '\''cask "checksum"'\'' "${3:-}" 2>/dev/null; then' \
    '    printf "nb: error: SHA256 verification failed for checksum\n" >&2' \
    '    printf "nb: failed to install cask checksum: error.ChecksumMismatch\n" >&2' \
    '    exit 1' \
    '  fi' \
    '  if grep -qE '\''cask "(raycast|broken)"'\'' "${3:-}" 2>/dev/null; then' \
    '    printf '\''nb: refusing to overwrite existing app at /Applications/Raycast.app\n'\'' >&2' \
    '    exit 1' \
    '  fi' \
    '  exit 0' \
    'fi' \
    'if [[ "$1" == install && "$2" == --cask ]]; then' \
    '  case "$3" in' \
    '    raycast) printf '\''nb: refusing to overwrite existing app at /Applications/Raycast.app\n'\'' >&2; exit 1 ;;' \
    '    broken) printf '\''nb: error: download failed\n'\'' >&2; exit 1 ;;' \
    '    checksum)' \
    '      if [[ -f "${NANOBREW_CACHE_DIR:-}/blobs/c0b1b17806c8db5dde2f98737f0fa3f61be3e10ba87a1292d9dd6d18ff558b24" ]]; then exit 0; fi' \
    '      printf "nb: error: SHA256 verification failed for checksum\n" >&2' \
    '      printf "nb: failed to install cask checksum: error.ChecksumMismatch\n" >&2' \
    '      exit 1 ;;' \
    '    *) exit 0 ;;' \
    '  esac' \
    'fi' \
    'exit 0'

  printf 'cask "raycast"\ncask "handy"\n' >"${fixture_root}/conflict.Brewfile"
  if ! env PATH="${fixture_bin}:/usr/bin:/bin" \
    NANOBREW_BIN_DIR="${fixture_bin}" \
    NANOBREW_CASKS_BUNDLE="${fixture_root}/conflict.Brewfile" \
    /bin/bash "${DOTFILES_ROOT}/install/macos/common/nanobrew-casks.sh" >"${fixture_root}/cask-conflict.out" 2>&1; then
    error "cask install failed on an app installed outside nanobrew"
    return 1
  fi
  grep -qxF '==> Skipping raycast: existing destination is managed outside nanobrew' "${fixture_root}/cask-conflict.out"

  printf 'cask "raycast"\ncask "broken"\n' >"${fixture_root}/broken.Brewfile"
  if env PATH="${fixture_bin}:/usr/bin:/bin" \
    NANOBREW_BIN_DIR="${fixture_bin}" \
    NANOBREW_CASKS_BUNDLE="${fixture_root}/broken.Brewfile" \
    /bin/bash "${DOTFILES_ROOT}/install/macos/common/nanobrew-casks.sh" >"${fixture_root}/cask-broken.out" 2>&1; then
    error "cask install hid a real cask failure"
    return 1
  fi
  grep -qxF 'error: failed to install casks: broken' "${fixture_root}/cask-broken.out"

  printf 'cask "handy"\n' >"${fixture_root}/old-nb.Brewfile"
  if env PATH="${fixture_bin}:/usr/bin:/bin" \
    NANOBREW_BIN_DIR="${fixture_bin}" \
    NB_STUB_VERSION=0.1.215 \
    NANOBREW_CASKS_BUNDLE="${fixture_root}/old-nb.Brewfile" \
    /bin/bash "${DOTFILES_ROOT}/install/macos/common/nanobrew-casks.sh" >"${fixture_root}/cask-old-nb.out" 2>&1; then
    error "cask install accepted an outdated nanobrew"
    return 1
  fi
  grep -qF 'nanobrew 0.1.215 is older than required 0.1.216' "${fixture_root}/cask-old-nb.out"

  write_executable "${fixture_bin}/curl" \
    '#!/usr/bin/env bash' \
    'out=""' \
    'while [[ $# -gt 0 ]]; do' \
    '  case "$1" in' \
    '    -o) out="$2"; shift 2 ;;' \
    '    *) shift ;;' \
    '  esac' \
    'done' \
    'printf "verified blob\n" >"${out}"'
  printf 'cask "checksum"\ncask "handy"\n' >"${fixture_root}/checksum.Brewfile"
  if ! env PATH="${fixture_bin}:/usr/bin:/bin" \
    NANOBREW_BIN_DIR="${fixture_bin}" \
    NANOBREW_CACHE_DIR="${fixture_root}/cache" \
    NANOBREW_CASKS_BUNDLE="${fixture_root}/checksum.Brewfile" \
    /bin/bash "${DOTFILES_ROOT}/install/macos/common/nanobrew-casks.sh" >"${fixture_root}/cask-checksum.out" 2>&1; then
    error "cask install failed to recover from a checksum mismatch"
    return 1
  fi
  grep -qxF '==> Retrying checksum with a curl-verified download' "${fixture_root}/cask-checksum.out"
  [[ -f "${fixture_root}/cache/blobs/c0b1b17806c8db5dde2f98737f0fa3f61be3e10ba87a1292d9dd6d18ff558b24" ]]
  rm -f "${fixture_bin}/curl"
}

run_nanobrew_install() {
  env PATH="${fixture_bin}:/usr/bin:/bin" \
    NANOBREW_BIN_DIR="${nb_bin}" \
    NANOBREW_PREFIX="${nb_prefix}" \
    NANOBREW_SHORT_PREFIX="${nb_short}" \
    NANOBREW_VERSION=v0.1.216 \
    NANOBREW_INSTALL_URL=https://example.invalid/install \
    FAKE_INSTALLER_SCRIPT="${installer}" \
    FAKE_NANOBREW_BIN_DIR="${nb_bin}" \
    FAKE_INSTALLER_LOG="${installer_log}" \
    FAKE_SUDO_LOG="${sudo_log}" \
    "$@" \
    /bin/bash "${DOTFILES_ROOT}/install/macos/common/nanobrew.sh" >"${out}" 2>&1
}

check_nanobrew_update() {
  local nb_bin="${fixture_root}/nanobrew-bin"
  local nb_prefix="${fixture_root}/nanobrew-prefix"
  local nb_short="${fixture_root}/nb-short"
  local installer="${fixture_root}/nb-installer.sh"
  local installer_log="${fixture_root}/nb-installer.log"
  local sudo_log="${fixture_root}/nb-sudo.log"
  local out="${fixture_root}/nanobrew.out"

  mkdir -p "${nb_bin}"
  write_executable "${fixture_bin}/uname" '#!/usr/bin/env bash' 'if [[ "${1:-}" == -m ]]; then echo arm64; else echo Darwin; fi'
  write_executable "${fixture_bin}/curl" \
    '#!/usr/bin/env bash' \
    'out=""' \
    'while [[ $# -gt 0 ]]; do' \
    '  case "$1" in' \
    '    -o) out="$2"; shift 2 ;;' \
    '    *) shift ;;' \
    '  esac' \
    'done' \
    'cp "${FAKE_INSTALLER_SCRIPT}" "${out}"'
  write_executable "${installer}" \
    '#!/usr/bin/env bash' \
    'set -Eeuo pipefail' \
    'printf "%s\n" "${NANOBREW_INSTALL_VERSION:-missing}" >>"${FAKE_INSTALLER_LOG}"' \
    'mkdir -p "${FAKE_NANOBREW_BIN_DIR}"' \
    'version="${FAKE_INSTALLER_FORCE_VERSION:-${NANOBREW_INSTALL_VERSION:-0.0.0}}"' \
    'version="${version#v}"' \
    'printf "%s\n" "${version}" >"${FAKE_NANOBREW_BIN_DIR}/version"'
  write_executable "${nb_bin}/nb" \
    '#!/usr/bin/env bash' \
    'if [[ "${1:-}" == --version ]]; then cat "${FAKE_NANOBREW_BIN_DIR}/version"; fi' \
    'if [[ "${1:-}" == init ]]; then ln -s "${NANOBREW_PREFIX}" "${NANOBREW_SHORT_PREFIX}"; fi'
  write_executable "${fixture_bin}/sudo" \
    '#!/usr/bin/env bash' \
    '[[ "${FAKE_SUDO_FAIL:-0}" != 1 ]] || exit 1' \
    'printf "%s\n" "$*" >>"${FAKE_SUDO_LOG}"' \
    'exec "$@"'
  printf '0.1.215\n' >"${nb_bin}/version"

  : >"${installer_log}"
  : >"${sudo_log}"
  run_nanobrew_install
  [[ "$(cat "${nb_bin}/version")" == '0.1.216' ]]
  grep -qxF 'v0.1.216' "${installer_log}"
  grep -qF 'Updating nanobrew 0.1.215 to 0.1.216' "${out}"
  if [[ "$(readlink "${nb_short}" 2>/dev/null)" != "${nb_prefix}" ]]; then
    error "nanobrew install left the short-prefix symlink missing"
    return 1
  fi
  [[ "$(cat "${sudo_log}")" == "${nb_bin}/nb init" ]]

  : >"${installer_log}"
  : >"${sudo_log}"
  run_nanobrew_install
  [[ ! -s "${installer_log}" ]]
  [[ ! -s "${sudo_log}" ]]
  grep -qF 'nanobrew 0.1.216 already installed' "${out}"

  rm -f "${nb_short}"
  run_nanobrew_install
  [[ ! -s "${installer_log}" ]]
  if [[ "$(readlink "${nb_short}" 2>/dev/null)" != "${nb_prefix}" ]]; then
    error "an already installed nanobrew kept a missing short-prefix symlink"
    return 1
  fi

  rm -f "${nb_short}"
  if run_nanobrew_install FAKE_SUDO_FAIL=1; then
    error "nanobrew install passed without the short-prefix symlink"
    return 1
  fi
  grep -qF "nb init' failed" "${out}"
  run_nanobrew_install

  : >"${installer_log}"
  printf '0.1.217\n' >"${nb_bin}/version"
  run_nanobrew_install
  [[ ! -s "${installer_log}" ]]
  grep -qF 'nanobrew 0.1.217 already installed (minimum 0.1.216)' "${out}"

  : >"${installer_log}"
  printf '0.1.215\n' >"${nb_bin}/version"
  if run_nanobrew_install FAKE_INSTALLER_FORCE_VERSION=0.1.215; then
    error "nanobrew installer accepted a stale fallback version"
    return 1
  fi
  [[ "$(wc -l <"${installer_log}" | tr -d ' ')" == 2 ]]
  grep -qF 'nanobrew installer produced version 0.1.215; expected at least 0.1.216' "${out}"
  grep -qF 'error: failed to install nanobrew 0.1.216' "${out}"
  rm -f "${fixture_bin}/curl" "${fixture_bin}/sudo"
}

check_formula_install() {
  local formula_bin="${fixture_root}/formula-bin"
  local formula_log="${fixture_root}/formula-nb.log"
  local out="${fixture_root}/formulae.out"
  local attempt_count

  mkdir -p "${formula_bin}"
  write_executable "${fixture_bin}/uname" '#!/usr/bin/env bash' 'if [[ "${1:-}" == -m ]]; then echo arm64; else echo Darwin; fi'
  write_executable "${fixture_bin}/curl" \
    '#!/usr/bin/env bash' \
    'out=""' \
    'url=""' \
    'while [[ $# -gt 0 ]]; do' \
    '  case "$1" in' \
    '    -o) out="$2"; shift 2 ;;' \
    '    http://*|https://*) url="$1"; shift ;;' \
    '    *) shift ;;' \
    '  esac' \
    'done' \
    'name="${url##*/}"' \
    'name="${name%.json}"' \
    'printf "{\"name\":\"%s\",\"versions\":{\"stable\":\"1.0\"},\"dependencies\":[],\"uses_from_macos\":[]}\n" "${name}" >"${out}"'
  write_executable "${formula_bin}/nb" \
    '#!/usr/bin/env bash' \
    'if [[ "$1" == --version ]]; then echo "${NB_STUB_VERSION:-0.1.216}"; exit 0; fi' \
    'printf "nb:%s\n" "$*" >>"${FORMULA_NB_LOG}"' \
    'if [[ "$1" == bundle && "${FORMULA_NB_FAIL:-none}" != none ]]; then' \
    '  mode="${FORMULA_NB_FAIL:-none}"' \
    '  if [[ "${mode}" == always ]]; then exit 1; fi' \
    '  if [[ "${mode}" == twice ]]; then' \
    '    count_file="${FORMULA_NB_LOG}.count"' \
    '    count="$(cat "${count_file}" 2>/dev/null || echo 0)"' \
    '    count=$((count + 1))' \
    '    printf "%s\n" "${count}" >"${count_file}"' \
    '    if ((count <= 2)); then exit 1; fi' \
    '  fi' \
    'fi' \
    'exit 0'
  printf 'brew "fish"\nbrew "ttyd"\n' >"${fixture_root}/formulae.Brewfile"

  : >"${formula_log}"
  env PATH="${fixture_bin}:/usr/bin:/bin" \
    NANOBREW_BIN_DIR="${formula_bin}" \
    NANOBREW_PREFIX="${fixture_root}/prefix" \
    NANOBREW_CACHE_DIR="${fixture_root}/cache" \
    NANOBREW_FORMULAE_BUNDLE="${fixture_root}/formulae.Brewfile" \
    NANOBREW_FORMULAE_RETRY_DELAY=0 \
    FORMULA_NB_LOG="${formula_log}" \
    /bin/bash "${DOTFILES_ROOT}/install/macos/common/nanobrew-formulae.sh" >"${out}" 2>&1
  grep -qxF "nb:bundle install ${fixture_root}/formulae.Brewfile" "${formula_log}"
  [[ -f "${fixture_root}/cache/api/fish.json" && -f "${fixture_root}/cache/api/ttyd.json" ]]

  : >"${formula_log}"
  rm -f "${formula_log}.count"
  env PATH="${fixture_bin}:/usr/bin:/bin" \
    NANOBREW_BIN_DIR="${formula_bin}" \
    NANOBREW_PREFIX="${fixture_root}/prefix" \
    NANOBREW_CACHE_DIR="${fixture_root}/cache" \
    NANOBREW_FORMULAE_BUNDLE="${fixture_root}/formulae.Brewfile" \
    NANOBREW_FORMULAE_RETRY_DELAY=0 \
    FORMULA_NB_LOG="${formula_log}" \
    FORMULA_NB_FAIL=twice \
    /bin/bash "${DOTFILES_ROOT}/install/macos/common/nanobrew-formulae.sh" >"${out}" 2>&1
  attempt_count="$(grep -c '^nb:bundle install' "${formula_log}")"
  [[ "${attempt_count}" == 3 ]]
  grep -qF 'Bundle install failed; retrying nanobrew formula bundle' "${out}"

  : >"${formula_log}"
  if env PATH="${fixture_bin}:/usr/bin:/bin" \
    NANOBREW_BIN_DIR="${formula_bin}" \
    NANOBREW_PREFIX="${fixture_root}/prefix" \
    NANOBREW_CACHE_DIR="${fixture_root}/cache" \
    NANOBREW_FORMULAE_BUNDLE="${fixture_root}/formulae.Brewfile" \
    NANOBREW_FORMULAE_RETRY_DELAY=0 \
    FORMULA_NB_LOG="${formula_log}" \
    FORMULA_NB_FAIL=always \
    /bin/bash "${DOTFILES_ROOT}/install/macos/common/nanobrew-formulae.sh" >"${out}" 2>&1; then
    error "formula install hid a persisted failure"
    return 1
  fi
  attempt_count="$(grep -c '^nb:bundle install' "${formula_log}")"
  [[ "${attempt_count}" == 3 ]]
  grep -qF 'error: failed to install nanobrew formula bundle' "${out}"

  : >"${formula_log}"
  if env PATH="${fixture_bin}:/usr/bin:/bin" \
    NANOBREW_BIN_DIR="${formula_bin}" \
    NANOBREW_FORMULAE_BUNDLE="${fixture_root}/formulae.Brewfile" \
    FORMULA_NB_LOG="${formula_log}" \
    NB_STUB_VERSION=0.1.215 \
    /bin/bash "${DOTFILES_ROOT}/install/macos/common/nanobrew-formulae.sh" >"${out}" 2>&1; then
    error "formula install accepted an outdated nanobrew"
    return 1
  fi
  grep -qF 'nanobrew 0.1.215 is older than required 0.1.216' "${out}"
  [[ ! -s "${formula_log}" ]]
  rm -f "${fixture_bin}/curl"
}

check_staged_mise_env() {
  local staged_mise="${fixture_root}/staged-mise"
  local staged_log="${fixture_root}/staged-mise.log"
  local out="${fixture_root}/staged-mise.out"

  write_executable "${staged_mise}" \
    '#!/usr/bin/env bash' \
    'printf "MISE_AUTO_ENV=%s ARGS=%s\n" "${MISE_AUTO_ENV:-}" "$*" >>"${STAGED_MISE_LOG}"'
  : >"${staged_log}"

  if ! (
    unset MISE_AUTO_ENV
    env HOME="${fixture_home}" DOTFILES="${DOTFILES_ROOT}" DOTFILES_SELECTION=full \
      MISE_INSTALL_PATH="${staged_mise}" STAGED_MISE_LOG="${staged_log}" \
      /bin/bash "${DOTFILES_ROOT}/scripts/dotfiles/mise-setup-staged.sh" --only install:common:ssh
  ) >"${out}" 2>&1; then
    error "staged setup failed to run its selected task"
    return 1
  fi
  grep -qF 'MISE_AUTO_ENV=true' "${staged_log}"
  grep -qF 'install:common:ssh' "${staged_log}"
}

check_skill_pins() (
  local repo="${fixture_root}/repo" skills_remote="${fixture_root}/skills-remote"
  local dotfiles_remote="${fixture_root}/dotfiles-remote" publisher="${fixture_root}/publisher"
  local skills="${repo}/vendor/skills" private="${repo}/vendor/skills-private"
  local first_pin second_pin upstream first_checkout first_dotfiles expected_dotfiles fetch_head tracking
  local skills_git_dir first_skills_fetch_head

  export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_ALLOW_PROTOCOL=file
  export GIT_AUTHOR_NAME='Update fixture' GIT_AUTHOR_EMAIL='fixture@example.invalid'
  export GIT_COMMITTER_NAME="${GIT_AUTHOR_NAME}" GIT_COMMITTER_EMAIL="${GIT_AUTHOR_EMAIL}"
  rm -- "${fixture_bin}/git"
  git init --quiet --initial-branch=main "${skills_remote}"
  git -C "${skills_remote}" commit --quiet --allow-empty -m 'First skills revision'
  first_pin="$(git -C "${skills_remote}" rev-parse HEAD)"

  git init --quiet --initial-branch=main "${repo}"
  git -C "${repo}" submodule add --quiet "${skills_remote}" vendor/skills
  git -C "${repo}" submodule add --quiet "${skills_remote}" vendor/skills-private
  git -C "${repo}" config -f .gitmodules submodule.vendor/skills-private.update none
  git -C "${repo}" add --all
  git -C "${repo}" commit --quiet -m 'Pin initial skills revisions'
  git -C "${repo}" submodule deinit --quiet vendor/skills-private
  git clone --quiet --bare "${repo}" "${dotfiles_remote}"
  git -C "${repo}" remote add origin "${dotfiles_remote}"
  git -C "${repo}" push --quiet -u origin main
  git clone --quiet "${dotfiles_remote}" "${publisher}"
  git -C "${skills}" fetch --quiet origin main
  skills_git_dir="$(git -C "${skills}" rev-parse --absolute-git-dir)"
  first_skills_fetch_head="$(cat "${skills_git_dir}/FETCH_HEAD")"

  git -C "${skills_remote}" commit --quiet --allow-empty -m 'Second skills revision'
  second_pin="$(git -C "${skills_remote}" rev-parse HEAD)"
  run_update
  first_checkout="$(git -C "${skills}" rev-parse HEAD)"
  first_dotfiles="$(git -C "${repo}" rev-parse HEAD)"
  fetch_head="$(cat "${repo}/.git/FETCH_HEAD")"

  git -C "${publisher}" update-index --cacheinfo "160000,${second_pin},vendor/skills"
  git -C "${publisher}" commit --quiet -m 'Advance the public skills pin'
  git -C "${publisher}" push --quiet origin main
  expected_dotfiles="$(git -C "${publisher}" rev-parse HEAD)"
  run_update --check
  if [[ "$(git -C "${repo}" rev-parse origin/main)" != "${first_dotfiles}" ||
        "$(cat "${repo}/.git/FETCH_HEAD")" != "${fetch_head}" ||
        "$(git -C "${skills}" rev-parse origin/main)" != "${first_pin}" ||
        "$(cat "${skills_git_dir}/FETCH_HEAD")" != "${first_skills_fetch_head}" ]]; then
    error "default preview changed a remote-tracking branch or FETCH_HEAD"
    return 1
  fi
  run_update
  if [[ "${first_checkout}" != "${first_pin}" ||
        "$(git -C "${repo}" rev-parse HEAD)" != "${expected_dotfiles}" ||
        "$(git -C "${skills}" rev-parse HEAD)" != "${second_pin}" ||
        -e "${private}/.git" || -n "$(git -C "${repo}" status --porcelain --ignore-submodules=none)" ]]; then
    error "two default updates must leave pinned skills and a clean checkout, with the private overlay still uninitialized"
    return 1
  fi

  git -C "${repo}" submodule update --quiet --init --checkout vendor/skills-private
  git -C "${skills}" fetch --quiet origin main
  tracking="$(git -C "${skills}" rev-parse origin/main)"
  fetch_head="$(cat "${skills_git_dir}/FETCH_HEAD")"
  git -C "${skills_remote}" commit --quiet --allow-empty -m 'Third skills revision'
  upstream="$(git -C "${skills_remote}" rev-parse HEAD)"
  run_update --check skills >"${fixture_root}/skills-preview.out" 2>&1
  grep -qF "origin/main is ${upstream}" "${fixture_root}/skills-preview.out"
  if [[ "$(git -C "${skills}" rev-parse HEAD)" != "${second_pin}" ||
        "$(git -C "${skills}" rev-parse origin/main)" != "${tracking}" ||
        "$(cat "${skills_git_dir}/FETCH_HEAD")" != "${fetch_head}" ||
        "$(git -C "${private}" rev-parse HEAD)" != "${first_pin}" ]]; then
    error "skills preview changed the checkout, remote-tracking branch, or FETCH_HEAD"
    return 1
  fi

  run_update skills
  if [[ "$(git -C "${skills}" rev-parse HEAD)" != "${upstream}" ||
        "$(git -C "${private}" rev-parse HEAD)" != "${upstream}" ||
        -n "$(git -C "${repo}" diff --cached)" ]]; then
    error "explicit skills update must advance initialized submodules and leave the new pins unstaged"
    return 1
  fi

  printf 'local work\n' >"${repo}/local-edit"
  run_update
  if [[ "$(git -C "${skills}" rev-parse HEAD)" != "${upstream}" ||
        "$(git -C "${private}" rev-parse HEAD)" != "${upstream}" ||
        "$(cat "${repo}/local-edit")" != 'local work' ]]; then
    error "default update overwrote work in a dirty checkout"
    return 1
  fi

  local local_commit
  git -C "${skills}" commit --quiet --allow-empty -m 'Unpublished detached skills work'
  local_commit="$(git -C "${skills}" rev-parse HEAD)"
  printf 'local overlay edit\n' >"${private}/local-edit"
  git -C "${private}" config status.showUntrackedFiles no
  git -C "${skills_remote}" commit --quiet --allow-empty -m 'Fourth skills revision'
  if run_update skills >"${fixture_root}/skills-conflict.out" 2>&1; then
    error "explicit skills update accepted local work in the skill checkouts"
    return 1
  fi
  [[ "$(git -C "${skills}" rev-parse HEAD)" == "${local_commit}" ]]
  [[ "$(git -C "${private}" rev-parse HEAD)" == "${upstream}" ]]
  grep -Fxq 'local overlay edit' "${private}/local-edit"
)

# Private checkouts: a readable remote is checked out, an unreadable one is
# skipped, and the contexts checkout follows origin/main without losing work.
check_private_checkouts() (
  local root="${fixture_root}/private" out="${fixture_root}/private.out"
  local repo="${root}/repo" contexts_remote="${root}/contexts.git" skills_remote="${root}/skills"
  local editor="${root}/editor" contexts="${root}/repo/vendor/dotfiles-private"
  local skills="${root}/repo/vendor/skills-private" pin tip edited

  export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_ALLOW_PROTOCOL=file
  export GIT_AUTHOR_NAME='Private fixture' GIT_AUTHOR_EMAIL='fixture@example.invalid'
  export GIT_COMMITTER_NAME="${GIT_AUTHOR_NAME}" GIT_COMMITTER_EMAIL="${GIT_AUTHOR_EMAIL}"
  publish() {
    printf '%s\n' "$1" >"${editor}/contexts.toml"
    git -C "${editor}" commit --quiet -am "$1"
    git -C "${editor}" push --quiet origin main
    git -C "${editor}" rev-parse HEAD
  }
  run_private() {
    env -u MISE_INSTALL_PATH -u DOTFILES_CONTEXTS_FILE HOME="${fixture_home}" DOTFILES="${repo}" PATH=/usr/bin:/bin \
      /bin/bash "${repo}/scripts/dotfiles/private.sh" "$@" >"${out}" 2>&1 || {
      cat "${out}" >&2
      error "private.sh failed"
      return 1
    }
  }
  expect_head() {
    [[ "$(git -C "$1" rev-parse HEAD)" == "$2" ]] || {
      cat "${out}" >&2
      error "private: $3"
      return 1
    }
  }

  mkdir -p "${root}"
  git init --quiet --bare --initial-branch=main "${contexts_remote}"
  git clone --quiet "${contexts_remote}" "${editor}" 2>/dev/null
  git -C "${editor}" checkout --quiet -b main
  printf 'first\n' >"${editor}/contexts.toml"
  git -C "${editor}" add contexts.toml
  git -C "${editor}" commit --quiet -m first
  git -C "${editor}" push --quiet origin main
  git init --quiet --initial-branch=main "${skills_remote}"
  git -C "${skills_remote}" commit --quiet --allow-empty -m 'Pinned skills'
  pin="$(git -C "${skills_remote}" rev-parse HEAD)"

  git init --quiet --initial-branch=main "${repo}"
  mkdir -p "${repo}/scripts/dotfiles" "${repo}/target/home/.config/mise"
  cp "${SCRIPT_DIR}"/{private,lib,nanobrew-version}.sh "${repo}/scripts/dotfiles/"
  cp "${DOTFILES_MISE_DIR}/dotfiles-profile.sh" "${repo}/target/home/.config/mise/"
  git -C "${repo}" submodule add --quiet "${contexts_remote}" vendor/dotfiles-private
  git -C "${repo}" submodule add --quiet "${skills_remote}" vendor/skills-private
  git -C "${repo}" config -f .gitmodules submodule.vendor/dotfiles-private.branch main
  git -C "${repo}" config -f .gitmodules submodule.vendor/dotfiles-private.update none
  git -C "${repo}" config -f .gitmodules submodule.vendor/dotfiles-private.ignore all
  git -C "${repo}" config -f .gitmodules submodule.vendor/skills-private.update none
  git -C "${repo}" config -f .gitmodules submodule.vendor/skills-private.url "${root}/missing.git"
  git -C "${repo}" add --all
  git -C "${repo}" commit --quiet -m 'Pin the private checkouts'
  git -C "${repo}" submodule deinit --quiet --all
  rm -rf "${repo}/.git/modules"
  git -C "${skills_remote}" commit --quiet --allow-empty -m 'Unpinned skills'

  tip="$(publish second)"
  run_private
  grep -qF "info: private: ${root}/missing.git is not readable without a prompt; skipping vendor/skills-private" "${out}"
  [[ ! -e "${skills}/.git" ]]
  expect_head "${contexts}" "${tip}" "a first checkout follows origin/main, not the pinned pointer"
  [[ "$(git -C "${contexts}" symbolic-ref --short HEAD)" == main ]]

  git -C "${repo}" config -f .gitmodules submodule.vendor/skills-private.url "${skills_remote}"
  run_private
  expect_head "${skills}" "${pin}" "the skills overlay checks out its pinned pointer"
  git -C "${repo}" checkout --quiet .gitmodules

  tip="$(publish third)"
  run_private
  expect_head "${contexts}" "${tip}" "a clean checkout fast-forwards to origin/main"
  [[ -z "$(git -C "${repo}" status --porcelain)" ]]

  publish fourth >/dev/null
  run_private --check
  expect_head "${contexts}" "${tip}" "the preview moved the checkout"
  [[ "$(git -C "${contexts}" rev-parse origin/main)" == "${tip}" ]]
  grep -qF "vendor/dotfiles-private would follow origin/main" "${out}"

  printf 'local edit\n' >"${contexts}/contexts.toml"
  run_private
  grep -qF "warn: private: vendor/dotfiles-private has uncommitted changes" "${out}"
  expect_head "${contexts}" "${tip}" "a dirty checkout moved"
  grep -Fxq 'local edit' "${contexts}/contexts.toml"

  git -C "${contexts}" commit --quiet -am 'Unpublished context'
  edited="$(git -C "${contexts}" rev-parse HEAD)"
  run_private
  grep -qF "warn: private: vendor/dotfiles-private has commits origin/main lacks" "${out}"
  expect_head "${contexts}" "${edited}" "an unpublished commit was dropped"
)

check_agent_homes() {
  local agent_root="${fixture_root}/homes-root" jq_dir
  jq_dir="$(dirname -- "$(command -v jq)")"
  mkdir -p "${agent_root}/scripts/dotfiles" "${agent_root}/target/home/.config/mise"
  cp "${DOTFILES_MISE_DIR}/dotfiles-profile.sh" "${agent_root}/target/home/.config/mise/"
  printf '{}\n' >"${agent_root}/scripts/dotfiles/agent-plugins.json"
  write_executable "${agent_root}/scripts/dotfiles/contexts.py" \
    'import os' \
    'home = os.environ["HOME"]' \
    'print(f"personal\t{home}/.claude\t{home}/.codex\nacme\t{home}/.claude-acme\t{home}/.codex-acme")'
  write_executable "${agent_root}/scripts/dotfiles/claude-skill-links.sh" '#!/usr/bin/env bash' \
    'printf "links:%s:%s\n" "$*" "${CLAUDE_CONFIG_DIR:-default}" >>"${UPDATE_CHECK_LOG}"' \
    '[[ "$1" != --plugins ]] || printf "%s\n" "{\"marketplaces\":[],\"plugins\":[\"p@m\"],\"codex\":{\"plugins\":[\"c@m\"]}}"'
  write_executable "${fixture_bin}/claude" '#!/usr/bin/env bash' \
    'printf "claude:%s:%s\n" "$*" "${CLAUDE_CONFIG_DIR:-default}" >>"${UPDATE_CHECK_LOG}"' \
    'case "$*" in *"list --json"*) echo "[]" ;; "mcp get"*) exit 1 ;; esac'
  write_executable "${fixture_bin}/codex" '#!/usr/bin/env bash' \
    'printf "codex:%s:%s\n" "$*" "${CODEX_HOME:-default}" >>"${UPDATE_CHECK_LOG}"' \
    'case "$*" in "plugin list --json") echo "{\"installed\":[]}" ;; esac'

  : >"${fixture_log}"
  env \
    HOME="${fixture_home}" \
    DOTFILES="${agent_root}" \
    DOTFILES_SELECTION=essentials \
    PATH="${fixture_bin}:${jq_dir}:/usr/bin:/bin" \
    UPDATE_CHECK_LOG="${fixture_log}" \
    /bin/bash "${DOTFILES_ROOT}/install/common/agents.sh" >/dev/null 2>&1
  grep -qxF "links:--plugins --context acme:${fixture_home}/.claude-acme" "${fixture_log}"
  grep -qxF "claude:plugin install p@m:default" "${fixture_log}"
  grep -qxF "claude:plugin install p@m:${fixture_home}/.claude-acme" "${fixture_log}"
  grep -qxF "codex:plugin add c@m:default" "${fixture_log}"
  grep -qxF "codex:plugin add c@m:${fixture_home}/.codex-acme" "${fixture_log}"
}

main() {
  trap cleanup EXIT
  prepare_fixture
  check_standalone_self
  check_all_order
  check_failure_status
  check_pi_extensions
  check_pi_models
  check_missing_jq_status
  check_agent_homes
  check_bundle_upgrades
  check_cask_conflicts
  check_nanobrew_update
  check_formula_install
  check_staged_mise_env
  check_skill_pins
  check_private_checkouts
  info "update flow preserves adapter ordering and skill pins and propagates failures"
}

main "$@"
